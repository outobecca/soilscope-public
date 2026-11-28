import 'dart:math' as math;
import '../models/biophysical_state.dart';
import '../models/scenario.dart';
import '../models/sustainability_score.dart';

class ScoringSolver {
  /// Calculates real-time sustainability scores based on the entire SPAC state.
  static SustainabilityScore solve(
    BiophysicalState state,
    double dt, {
    double nitrateLeachedGm2 = 0.0,
  }) {
    final layers = state.profile.layers;
    final double totalThickness = layers.fold(
      0.0,
      (sum, l) => sum + l.thickness,
    );

    // 1. Yield Score (Normalized against 0.8 MPa full turgor + biomass progress)
    final double healthScore = state.plants.isEmpty
        ? 0.0
        : (state.plants.fold(
                    0.0,
                    (sum, p) =>
                        sum +
                        ((p.turgorPressure / 0.8).clamp(0.0, 1.0) * 0.7 +
                            (p.totalBiomass / 2000.0).clamp(0.0, 1.0) * 0.3),
                  ) /
                  state.plants.length)
              .clamp(0.0, 1.0);

    // 2. Carbon Score (Thickness-weighted SOC stock [kg C/m²] + plant biomass)
    final double biomass = state.plants.fold(
      0.0,
      (sum, p) => sum + p.totalBiomass,
    );
    final double socStockKgM2 = layers.fold(
      0.0,
      (sum, l) => sum + l.organicCarbon * l.thickness,
    );
    final double carbonScore = (biomass / 2000.0 + socStockKgM2 / 25.0).clamp(
      0.0,
      1.0,
    );

    // 3. Soil Health Score (Thickness-weighted structure, biology, and stress penalties)
    double soilHealthWeighted = 0.0;
    double biodiversityWeighted = 0.0;
    double ghgRisk = 0.0;
    for (final layer in layers) {
      final double w = totalThickness > 0
          ? layer.thickness / totalThickness
          : 1.0 / layers.length;
      final double stability = layer.aggregateStability.clamp(0.0, 1.0);
      final double bioActivity = (layer.microbialBiomass / 500.0).clamp(
        0.0,
        1.0,
      );
      final double fungalNorm = layer.fungalHyphaeDensity.clamp(0.0, 1.0);

      // Physical/chemical stress penalties only fire under degraded conditions
      final double compactionPenalty =
          ((layer.bulkDensity - 1550.0) / 500.0).clamp(0.0, 0.45);
      final double hypoxiaPenalty =
          ((100.0 - layer.redoxPotential) / 400.0).clamp(0.0, 0.35);
      final double phPenalty = layer.ph < 5.0
          ? ((5.0 - layer.ph) * 0.15).clamp(0.0, 0.3)
          : (layer.ph > 8.2 ? ((layer.ph - 8.2) * 0.15).clamp(0.0, 0.3) : 0.0);

      final double layerHealth =
          ((stability + bioActivity) / 2.0 -
                  compactionPenalty -
                  hypoxiaPenalty -
                  phPenalty)
              .clamp(0.0, 1.0);

      soilHealthWeighted += layerHealth * w;
      biodiversityWeighted += ((bioActivity + fungalNorm) / 2.0) * w;

      // Greenhouse gas impact (N2O and CH4 accumulation in soil air)
      ghgRisk +=
          ((layer.nitrousOxideContent / 0.05).clamp(0.0, 1.0) * 0.6 +
              (layer.methaneContent / 0.2).clamp(0.0, 1.0) * 0.4) *
          w;
    }
    final double soilHealthScore = layers.isEmpty
        ? 0.0
        : soilHealthWeighted.clamp(0.0, 1.0);
    final double biodiversityScore = layers.isEmpty
        ? 0.0
        : biodiversityWeighted.clamp(0.0, 1.0);

    // 4. Environmental Impact [0..1] (0 = clean, 1 = high leaching + GHG pressure)
    final double cumulativeLeached =
        (state.score.cumulativeNitrateLeached + math.max(0.0, nitrateLeachedGm2))
            .clamp(0.0, 1e6);
    final double deepNo3 = layers.isEmpty ? 0.0 : layers.last.nitrateContent;
    final double deepConcRisk = (deepNo3 / 50.0).clamp(0.0, 1.0);
    final double cumulativeLeachRisk = (cumulativeLeached / 25.0).clamp(
      0.0,
      1.0,
    );
    final double leachingRisk = math.max(deepConcRisk, cumulativeLeachRisk);
    final double envImpact = (leachingRisk * 0.6 + ghgRisk * 0.4).clamp(
      0.0,
      1.0,
    );

    final metrics = _ObjectiveMetrics.fromState(
      state,
      soilHealthScore: soilHealthScore,
      cumulativeNitrateLeached: cumulativeLeached,
    );

    return state.score.copyWith(
      yieldScore: healthScore,
      totalSoilHealth: soilHealthScore,
      carbonScore: carbonScore,
      biodiversityScore: biodiversityScore,
      environmentalImpact: envImpact,
      cumulativeNitrateLeached: cumulativeLeached,
      metObjectiveIds: _evaluateObjectives(state, metrics),
    );
  }

  /// Evaluates the active scenario's objectives and keeps previously achieved
  /// objectives completed. Keeping them sticky avoids a level oscillating
  /// backwards when a transient sensor value dips for one tick.
  static List<String> _evaluateObjectives(
    BiophysicalState state,
    _ObjectiveMetrics metrics,
  ) {
    final scenario = state.currentScenario;
    if (scenario == null || scenario.objectives.isEmpty) {
      return state.score.metObjectiveIds;
    }

    final met = state.score.metObjectiveIds.toSet();
    for (final objective in scenario.objectives) {
      if (met.contains(objective.id)) continue;
      if (_isObjectiveMet(objective, metrics)) {
        met.add(objective.id);
      }
    }
    return met.toList(growable: false);
  }

  static bool _isObjectiveMet(
    MissionObjective objective,
    _ObjectiveMetrics metrics,
  ) {
    switch (objective.type) {
      case 'yield':
        return metrics.totalBiomass >= objective.targetValue;
      case 'carbon':
        return metrics.totalStableCarbon >= objective.targetValue;
      case 'pollution':
        // Leaching-protection scenario objectives require surviving at least
        // 24 simulated hours while keeping cumulative bottom-boundary NO3-N
        // loss below the target budget [g N/m²] and avoiding a deep plume.
        if (objective.id.toLowerCase().contains('protect')) {
          return metrics.timeElapsed >= 86400.0 &&
              metrics.cumulativeNitrateLeached <= objective.targetValue &&
              metrics.deepestNitrate < 35.0;
        }
        // Generic pollution upper bound on deepest-layer nitrate [mg/kg]
        return metrics.deepestNitrate < objective.targetValue &&
            metrics.cumulativeNitrateLeached <= objective.targetValue;
      case 'structure':
        final id = objective.id.toLowerCase();
        if (id.contains('eh') ||
            id.contains('redox') ||
            id.contains('aerobic')) {
          return metrics.meanRedoxPotential >= objective.targetValue;
        }
        return metrics.soilHealthPercent >= objective.targetValue;
      default:
        return false;
    }
  }
}

class _ObjectiveMetrics {
  final double totalBiomass;
  final double totalStableCarbon;
  final double deepestNitrate;
  final double cumulativeNitrateLeached;
  final double timeElapsed;
  final double meanRedoxPotential;
  final double soilHealthPercent;

  const _ObjectiveMetrics({
    required this.totalBiomass,
    required this.totalStableCarbon,
    required this.deepestNitrate,
    required this.cumulativeNitrateLeached,
    required this.timeElapsed,
    required this.meanRedoxPotential,
    required this.soilHealthPercent,
  });

  factory _ObjectiveMetrics.fromState(
    BiophysicalState state, {
    required double soilHealthScore,
    required double cumulativeNitrateLeached,
  }) {
    final layers = state.profile.layers;
    final totalBiomass = state.plants.fold<double>(
      0,
      (sum, plant) => sum + plant.totalBiomass,
    );
    // Thickness-weighted stable carbon stock [kg C/m²] in MAOM, consistent
    // with carbonScore's areal SOC stock basis.
    final totalStableCarbon = layers.fold<double>(
      0,
      (sum, layer) => sum + layer.mineralAssociatedOrganicMatter * layer.thickness,
    );
    final deepestNitrate = layers.isEmpty ? 0.0 : layers.last.nitrateContent;
    final meanRedox = layers.isEmpty
        ? 0.0
        : layers.fold<double>(0, (sum, layer) => sum + layer.redoxPotential) /
              layers.length;

    return _ObjectiveMetrics(
      totalBiomass: totalBiomass,
      totalStableCarbon: totalStableCarbon,
      deepestNitrate: deepestNitrate,
      cumulativeNitrateLeached: cumulativeNitrateLeached,
      timeElapsed: state.timeElapsed,
      meanRedoxPotential: meanRedox,
      soilHealthPercent: soilHealthScore * 100.0,
    );
  }
}
