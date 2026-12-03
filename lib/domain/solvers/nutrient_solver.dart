import 'dart:math' as math;
import '../models/soil_layer.dart';
import '../models/soil_profile.dart';
import 'nitrogen_cycle_model.dart';
import '../../core/model_config.dart';
import '../../core/simulation_constants.dart';

class NutrientSolver {
  /// Solves 1D Nutrient transport (Diffusion + Advection) and biological transformations.
  ///
  /// Transport uses pore-water concentrations C_w = (rho_b * C_bulk) / theta [mg/m³ water]
  /// and divides net flux by (rho_b * dz) so total solute mass is strictly conserved
  /// across horizons with different bulk densities.
  static SoilProfile solve(
    SoilProfile profile,
    double dt, {
    List<double>? waterFluxes,
  }) => solveWithLeaching(profile, dt, waterFluxes: waterFluxes).profile;

  /// Solves 1D nutrient transformations & transport and returns bottom-boundary
  /// nitrate leaching loss in [mg N / m²].
  static ({SoilProfile profile, double nitrateLeachedMgM2}) solveWithLeaching(
    SoilProfile profile,
    double dt, {
    List<double>? waterFluxes,
  }) {
    final double maxSubStep = SimulationConstants.maxSubStep;
    double safeDt = maxSubStep;

    // Advective CFL stability check: dt <= 0.4 * theta * dz / |qw|
    if (waterFluxes != null && profile.layers.isNotEmpty) {
      for (int i = 0; i < profile.layers.length; i++) {
        final l = profile.layers[i];
        final theta = l.waterContent.clamp(0.02, 1.0);
        final qIn = i < waterFluxes.length ? waterFluxes[i].abs() : 0.0;
        final qOut = (i + 1) < waterFluxes.length
            ? waterFluxes[i + 1].abs()
            : 0.0;
        final qMax = math.max(qIn, qOut);
        if (qMax > 1e-12) {
          final cflDt = 0.4 * theta * l.thickness / qMax;
          safeDt = math.min(safeDt, cflDt);
        }
      }
    }

    final int steps = (dt / math.max(1.0, safeDt)).ceil().clamp(1, 200);
    final double actualDt = dt / steps;

    SoilProfile currentProfile = profile;
    double totalNitrateLeachedMgM2 = 0.0;
    for (int s = 0; s < steps; s++) {
      final stepResult = _solveStep(
        currentProfile,
        actualDt,
        waterFluxes: waterFluxes,
      );
      currentProfile = stepResult.profile;
      totalNitrateLeachedMgM2 += stepResult.nitrateLeachedMgM2;
    }
    return (
      profile: currentProfile,
      nitrateLeachedMgM2: totalNitrateLeachedMgM2,
    );
  }

  static ({SoilProfile profile, double nitrateLeachedMgM2}) _solveStep(
    SoilProfile profile,
    double dt, {
    List<double>? waterFluxes,
  }) {
    final updatedLayers = List<SoilLayer>.from(profile.layers);
    final n = updatedLayers.length;

    // 1. Biological Transformations (Using NitrogenCycleModel)
    for (int i = 0; i < n; i++) {
      updatedLayers[i] = NitrogenCycleModel.tick(dt, updatedLayers[i]);
    }

    // 2. Transport (Diffusion + Advection)
    return _solveTransport(updatedLayers, dt, profile, waterFluxes);
  }

  static ({SoilProfile profile, double nitrateLeachedMgM2}) _solveTransport(
    List<SoilLayer> layers,
    double dt,
    SoilProfile originalProfile,
    List<double>? waterFluxes,
  ) {
    final n = layers.length;
    // Fluxes are areal mass fluxes [mg / (m²·s)]
    final nitrateFluxes = List<double>.filled(n + 1, 0.0);
    final ammoniumFluxes = List<double>.filled(n + 1, 0.0);
    final potassiumFluxes = List<double>.filled(n + 1, 0.0);
    final phosphateFluxes = List<double>.filled(n + 1, 0.0);

    final double dLNitrate = ModelConfig.of('nutrient.dLNitrate');
    final double dLAmmonium = ModelConfig.of('nutrient.dLAmmonium');
    final double dLPotassium = ModelConfig.of('nutrient.dLPotassium');
    final double dLPhosphate = ModelConfig.of('nutrient.dLPhosphate');

    // Precompute pore-water concentrations C_w = (C_bulk * rho_b) / theta [mg/m³ water]
    final cwNit = List<double>.filled(n, 0.0);
    final cwAmm = List<double>.filled(n, 0.0);
    final cwPot = List<double>.filled(n, 0.0);
    final cwPho = List<double>.filled(n, 0.0);
    for (int i = 0; i < n; i++) {
      final l = layers[i];
      final scale = l.bulkDensity / l.waterContent.clamp(0.02, 1.0);
      cwNit[i] = l.nitrateContent * scale;
      cwAmm[i] = l.ammoniumContent * scale;
      cwPot[i] = l.potassiumContent * scale;
      cwPho[i] = l.phosphateContent * scale;
    }

    for (int i = 0; i < n - 1; i++) {
      final l1 = layers[i];
      final l2 = layers[i + 1];

      final dz = (l1.thickness + l2.thickness) / 2.0;
      final avgTheta = (l1.waterContent + l2.waterContent) / 2.0;
      final tortuosity = (avgTheta / 0.5).clamp(0.01, 1.0);
      final diffScale = avgTheta * tortuosity / dz;

      nitrateFluxes[i + 1] = dLNitrate * diffScale * (cwNit[i] - cwNit[i + 1]);
      ammoniumFluxes[i + 1] =
          dLAmmonium * diffScale * (cwAmm[i] - cwAmm[i + 1]);
      potassiumFluxes[i + 1] =
          dLPotassium * diffScale * (cwPot[i] - cwPot[i + 1]);
      phosphateFluxes[i + 1] =
          dLPhosphate * diffScale * (cwPho[i] - cwPho[i + 1]);

      if (waterFluxes != null && i + 1 < waterFluxes.length) {
        final qw = waterFluxes[i + 1];
        final upwind = qw > 0 ? i : i + 1;

        nitrateFluxes[i + 1] += qw * cwNit[upwind];
        ammoniumFluxes[i + 1] += qw * cwAmm[upwind];
        potassiumFluxes[i + 1] += qw * cwPot[upwind];
        phosphateFluxes[i + 1] += qw * cwPho[upwind];
      }
    }

    if (waterFluxes != null && waterFluxes.length > n) {
      final qwBottom = waterFluxes[n];
      if (qwBottom > 0) {
        final lastIdx = n - 1;
        nitrateFluxes[n] = qwBottom * cwNit[lastIdx];
        ammoniumFluxes[n] = qwBottom * cwAmm[lastIdx];
        potassiumFluxes[n] = qwBottom * cwPot[lastIdx];
        phosphateFluxes[n] = qwBottom * cwPho[lastIdx];
      }
    }

    final double nitrateMax = ModelConfig.of('nitrateMax');
    final double ammoniumMax = ModelConfig.of('ammoniumMax');
    final double potassiumMax = ModelConfig.of('potassiumMax');
    final double phosphateMax = ModelConfig.of('phosphateMax');
    final finalLayers = List<SoilLayer>.from(layers);
    for (int i = 0; i < n; i++) {
      final layer = finalLayers[i];
      // Convert areal mass flux [mg/(m²·s)] back to [mg/kg] via 1 / (rho_b * dz).
      final soilMassPerM2 = math.max(1.0, layer.bulkDensity * layer.thickness);
      final netNit =
          (nitrateFluxes[i] - nitrateFluxes[i + 1]) * dt / soilMassPerM2;
      final netAmm =
          (ammoniumFluxes[i] - ammoniumFluxes[i + 1]) * dt / soilMassPerM2;
      final netPot =
          (potassiumFluxes[i] - potassiumFluxes[i + 1]) * dt / soilMassPerM2;
      final netPho =
          (phosphateFluxes[i] - phosphateFluxes[i + 1]) * dt / soilMassPerM2;

      final newNit = (layer.nitrateContent + netNit).clamp(0.0, nitrateMax);
      final newAmm = (layer.ammoniumContent + netAmm).clamp(0.0, ammoniumMax);

      finalLayers[i] = layer.copyWith(
        nitrateContent: newNit,
        ammoniumContent: newAmm,
        nitrogenContent: newNit + newAmm,
        potassiumContent: (layer.potassiumContent + netPot).clamp(
          0.0,
          potassiumMax,
        ),
        phosphateContent: (layer.phosphateContent + netPho).clamp(
          0.0,
          phosphateMax,
        ),
      );
    }

    final double nitrateLeachedMgM2 = n > 0
        ? math.max(0.0, nitrateFluxes[n] * dt)
        : 0.0;
    return (
      profile: originalProfile.copyWith(layers: finalLayers),
      nitrateLeachedMgM2: nitrateLeachedMgM2,
    );
  }
}
