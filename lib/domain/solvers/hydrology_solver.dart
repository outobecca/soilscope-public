import 'dart:developer' as developer;
import 'dart:math' as math;
import '../models/soil_layer.dart';
import '../models/soil_profile.dart';
import '../models/plant.dart';
import 'plant/root_architecture_solver.dart';
import '../models/hydrology_result.dart';
import '../../core/biophysics_utils.dart';
import '../../core/simulation_constants.dart';
import '../../core/model_config.dart';

class HydrologySolver {
  /// Solves 1D Richards equation flux between layers for a time step [dt]
  /// accounts for Bypass Flow, Hysteresis, Macro-porosity feedbacks and Evaporation.
  ///
  /// The profile is the 1 m² plot described by `SimulationPlot`. Fluxes are
  /// depth rates per unit area, so a unit area is the physical integration
  /// basis; plant sinks are distributed across the same plot.
  ///
  /// Integrates with multiple plants in the SPAC continuum.
  static HydrologyResult solve(
    SoilProfile profile,
    double dt, {
    double precipitation = 0.0,
    double airTemperature = 293.15,
    double relativeHumidity = 0.5,
    double? solarRadiation,
    List<Plant> plants = const [],
    bool hasCoverCrop = false,
  }) {
    if (profile.layers.isEmpty) {
      return HydrologyResult(
        profile: profile,
        averageFluxes: const [],
        latentHeat: 0.0,
      );
    }

    // 1. Calculate Adaptive Sub-steps (diffusivity-based CFL stability)
    double minThickness = profile.layers.fold(
      1.0,
      (min, l) => math.min(min, l.thickness),
    );
    double maxDiffusivity = profile.layers.fold(1e-9, (max, l) {
      final deltaTheta = (l.porosity - l.thetaR).clamp(0.05, 1.0);
      final alpha = math.max(0.1, l.vgAlpha);
      // Characteristic Richards diffusivity D ~ Ksat / (alpha * deltaTheta)
      final estD = math.max(l.kSat, l.kSat / (alpha * deltaTheta));
      return math.max(max, estD);
    });

    // Stability criteria for explicit diffusion: dt < 0.25 * dx^2 / D
    final double safeDt =
        0.25 * (minThickness * minThickness) / (maxDiffusivity + 1e-10);
    // Never round a genuinely stiff step up to a larger, unstable one.
    double subStep = math.min(safeDt, 30.0);
    if (precipitation > 1e-4) {
      subStep = math.min(subStep, 1.0);
    }

    final int requiredSteps = (dt / subStep).ceil();
    final int maxSteps = ModelConfig.of('hydrology.maxSteps').toInt();
    final int steps = requiredSteps.clamp(1, maxSteps);
    final double actualDt = dt / steps;

    if (requiredSteps > maxSteps) {
      // The cap protects against pathological inputs; report it rather than
      // silently integrating above the stability criterion computed above.
      developer.log(
        'Stability cap reached: $requiredSteps steps required, using '
        '$maxSteps (actual dt=${actualDt.toStringAsFixed(3)} s, '
        'safe dt=${subStep.toStringAsExponential(3)} s).',
        name: 'HydrologySolver',
      );
    }

    SoilProfile currentProfile = profile;
    final List<double> totalFluxes = List.filled(
      currentProfile.layers.length + 1,
      0.0,
    );

    // Bare Soil Potential Evaporation coupled to VPD, solar radiation, and canopy shading.
    // Calibrated so a sunny 20°C, 50% RH bare soil evaporates ~3-4 mm/day (LE ~ 85-115 W/m²),
    // while humid waterlogged air (RH 90%) cannot over-cool soil below air temperature.
    final double airTempC = airTemperature - 273.15;
    final double vpdKpa = BiophysicsUtils.getVPD(
      airTemperature,
      relativeHumidity.clamp(0.0, 1.0),
    );
    final double vpdFactor = (vpdKpa / 1.2).clamp(0.0, 3.0);
    final double totalLai =
        plants.fold(0.0, (sum, p) => sum + p.lai) +
        (hasCoverCrop ? 1.5 : 0.0);
    final double canopyTransmittance = math.exp(-0.5 * totalLai);
    final double radFactor = solarRadiation != null
        ? (0.35 + 0.65 * (solarRadiation / 600.0).clamp(0.0, 1.5))
        : 1.0;
    final double potentialEvap =
        0.25 *
        SimulationConstants.evapBaseRate *
        math.max(0.0, airTempC) *
        vpdFactor *
        radFactor *
        canopyTransmittance;

    // Aggregate root water sinks from all plants
    final List<double> aggregatedSinks = List.filled(
      currentProfile.layers.length,
      0.0,
    );
    for (final plant in plants) {
      final (layerWeights, totalRootWeight) =
          RootArchitectureSolver.calculateLayerWeights(plant, currentProfile);
      final actualTrans = plant.actualTranspiration;
      if (totalRootWeight > 0 && actualTrans > 0) {
        for (int i = 0; i < currentProfile.layers.length; i++) {
          final weight = layerWeights[i] / totalRootWeight;
          final uptakeVelocity = weight * actualTrans;
          aggregatedSinks[i] +=
              uptakeVelocity / currentProfile.layers[i].thickness;
        }
      }
    }

    // Cover-crop transpiration sink (~1.5 mm/day distributed across upper root zone)
    if (hasCoverCrop && airTempC > 5.0 && vpdFactor > 0.05) {
      final double coverCropTrans =
          1.8e-8 * vpdFactor * radFactor; // m/s (~1.5 mm/day at reference VPD)
      final int ccLayers = math.min(2, currentProfile.layers.length);
      for (int i = 0; i < ccLayers; i++) {
        final l = currentProfile.layers[i];
        final double w = ccLayers == 1 ? 1.0 : (i == 0 ? 0.65 : 0.35);
        final double waterSpan = math.max(1e-6, l.porosity - l.thetaR);
        final double avail = ((l.waterContent - l.thetaR) / waterSpan).clamp(
          0.0,
          1.0,
        );
        aggregatedSinks[i] += (coverCropTrans * w * avail) / l.thickness;
      }
    }

    double totalActualEvap = 0.0;
    for (int s = 0; s < steps; s++) {
      final double stepPrecip = precipitation;
      final topLayer = currentProfile.layers.first;

      // Reconcile soil evaporation with available water above residual water content
      // so dry soil never extracts phantom latent heat.
      final double topWaterSpan = math.max(
        1e-6,
        topLayer.porosity - topLayer.thetaR,
      );
      final double surfaceSe =
          ((topLayer.waterContent - topLayer.thetaR) / topWaterSpan).clamp(
            0.0,
            1.0,
          );
      final double minTheta = math.min(
        topLayer.porosity,
        topLayer.thetaR + SimulationConstants.thetaMinBuffer,
      );
      final double maxEvapRate = math.max(
        0.0,
        (topLayer.waterContent - minTheta) * topLayer.thickness / actualDt,
      );
      final double stepEvap = math.min(
        potentialEvap * surfaceSe * surfaceSe,
        maxEvapRate,
      );
      totalActualEvap += stepEvap;

      final double dzTop = math.max(1e-3, topLayer.thickness / 2.0);
      final double topAdjAlpha =
          topLayer.vgAlpha * (1.0 + topLayer.effectiveMacroPorosity * 2.0);
      final double topAdjN =
          (topLayer.vgN * (1.0 - topLayer.effectiveMacroPorosity * 0.2)).clamp(
            1.05,
            10.0,
          );
      // Cap wetting-front matric suction to physical Green-Ampt range [-10, 0] m
      // so very dry clay cannot produce astronomical infiltration capacities.
      final double psiTop = BiophysicsUtils.thetaToPsi(
        topLayer.waterContent,
        topLayer.thetaR,
        topLayer.porosity,
        topAdjAlpha,
        topAdjN,
        previousTheta: topLayer.previousWaterContent,
      ).clamp(-10.0, 0.0);
      final double infiltrationCapacity =
          topLayer.kSat * (1.0 - psiTop / dzTop);

      final double matrixInfiltration = math.min(
        stepPrecip,
        infiltrationCapacity,
      );
      final double bypassInfiltration = math.max(
        0.0,
        stepPrecip - infiltrationCapacity,
      );

      final result = _solveStepWithFluxes(
        currentProfile,
        actualDt,
        surfaceFlux: matrixInfiltration - stepEvap,
        sinks: aggregatedSinks,
      );

      currentProfile = result.profile;

      for (int i = 0; i < totalFluxes.length; i++) {
        totalFluxes[i] += result.averageFluxes[i];
      }

      if (bypassInfiltration > 0) {
        final bypass = _applyBypass(
          currentProfile,
          bypassInfiltration * actualDt,
          actualDt,
        );
        currentProfile = bypass.profile;
        for (int i = 0; i < totalFluxes.length; i++) {
          totalFluxes[i] += bypass.addedFluxes[i];
        }
      }
    }

    final double meanActualEvap = totalActualEvap / steps;
    return HydrologyResult(
      profile: currentProfile,
      averageFluxes: totalFluxes.map((f) => f / steps).toList(),
      latentHeat: meanActualEvap * 1000.0 * 2.45e6, // W/m^2
      actualEvaporation: meanActualEvap,
    );
  }

  static ({SoilProfile profile, List<double> addedFluxes}) _applyBypass(
    SoilProfile profile,
    double waterVolume,
    double dt,
  ) {
    final n = profile.layers.length;
    final addedFluxes = List<double>.filled(n + 1, 0.0);
    if (waterVolume <= 0 || dt <= 0) {
      return (profile: profile, addedFluxes: addedFluxes);
    }

    final updatedLayers = List<SoilLayer>.from(profile.layers);
    final acceptedByLayer = List<double>.filled(n, 0.0);

    // Calculate total macro-porosity capacity across the profile
    double totalMacroCapacity = 0.0;
    for (final layer in updatedLayers) {
      totalMacroCapacity += layer.effectiveMacroPorosity * layer.thickness;
    }

    // Without macropores (e.g., compacted clay), excess rain above matrix
    // infiltration capacity becomes surface runoff rather than teleporting
    // into impermeable deep horizons.
    if (totalMacroCapacity > 1e-9) {
      for (int i = 0; i < n; i++) {
        final layer = updatedLayers[i];
        final fraction =
            (layer.effectiveMacroPorosity * layer.thickness) /
            totalMacroCapacity;
        final desired = waterVolume * fraction;
        final capacity =
            math.max(0.0, layer.porosity - layer.waterContent) *
            layer.thickness;
        final accepted = math.min(desired, capacity);
        acceptedByLayer[i] = accepted;

        updatedLayers[i] = layer.copyWith(
          waterContent: (layer.waterContent + accepted / layer.thickness).clamp(
            layer.thetaR,
            layer.porosity,
          ),
        );
      }
    }

    // Reconstruct cumulative downward bypass flux through each interface [m/s]
    double cumulativeBelow = 0.0;
    for (int i = n - 1; i >= 0; i--) {
      cumulativeBelow += acceptedByLayer[i];
      addedFluxes[i] = cumulativeBelow / dt;
    }

    return (
      profile: profile.copyWith(layers: updatedLayers),
      addedFluxes: addedFluxes,
    );
  }

  static HydrologyResult _solveStepWithFluxes(
    SoilProfile profile,
    double dt, {
    double surfaceFlux = 0.0,
    List<double>? sinks,
  }) {
    final n = profile.layers.length;
    final updatedLayers = List<SoilLayer>.from(profile.layers);
    final fluxes = List<double>.filled(n + 1, 0.0);

    final psis = List<double>.filled(n, 0.0);
    final ks = List<double>.filled(n, 0.0);

    for (int i = 0; i < n; i++) {
      final l = profile.layers[i];
      final double adjAlpha =
          l.vgAlpha * (1.0 + l.effectiveMacroPorosity * 2.0);
      final double adjN = (l.vgN * (1.0 - l.effectiveMacroPorosity * 0.2))
          .clamp(1.05, 10.0);

      psis[i] = BiophysicsUtils.thetaToPsi(
        l.waterContent,
        l.thetaR,
        l.porosity,
        adjAlpha,
        adjN,
        previousTheta: l.previousWaterContent,
      );
      final double waterSpan = math.max(1e-6, l.porosity - l.thetaR);
      final double se = ((l.waterContent - l.thetaR) / waterSpan).clamp(
        0.0,
        1.0,
      );
      ks[i] = BiophysicsUtils.calculateK(se, l.kSat, adjN, l: l.vgL);
    }

    fluxes[0] = surfaceFlux;

    for (int i = 0; i < n - 1; i++) {
      final l1 = profile.layers[i];
      final l2 = profile.layers[i + 1];
      final kInterface = (2 * ks[i] * ks[i + 1]) / (ks[i] + ks[i + 1] + 1e-20);
      // Center-to-center vertical distance between adjacent horizons.
      final dz = (l1.thickness + l2.thickness) / 2.0;
      final dPsi = psis[i + 1] - psis[i];
      fluxes[i + 1] = kInterface * (1.0 - dPsi / dz);
    }

    fluxes[n] = ks[n - 1];

    for (int i = 0; i < n; i++) {
      final layer = updatedLayers[i];
      final netFlux = (fluxes[i] - fluxes[i + 1]);
      final sinkTerm = (sinks != null) ? sinks[i] : 0.0;
      final deltaTheta = (netFlux / layer.thickness - sinkTerm) * dt;

      final double minTheta = math.min(
        layer.porosity,
        layer.thetaR + SimulationConstants.thetaMinBuffer,
      );
      final double newTheta = (layer.waterContent + deltaTheta).clamp(
        minTheta,
        layer.porosity,
      );

      updatedLayers[i] = layer.copyWith(
        previousWaterContent: layer.waterContent,
        waterContent: newTheta,
      );
    }

    return HydrologyResult(
      profile: profile.copyWith(layers: updatedLayers),
      averageFluxes: fluxes,
      latentHeat: 0.0,
    );
  }
}
