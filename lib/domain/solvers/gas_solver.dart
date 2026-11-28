import 'dart:math' as math;
import '../models/soil_layer.dart';
import '../models/soil_profile.dart';
import '../models/plant.dart';
import '../../core/simulation_constants.dart';
import '../../core/biophysics_utils.dart';
import '../../core/model_config.dart';
import 'plant/root_architecture_solver.dart';

class GasSolver {
  // Diffusion constants in air (m^2/s)
  static double get d0O2 => ModelConfig.of('gas.d0O2');
  static double get d0CO2 => ModelConfig.of('gas.d0CO2');

  // Atmospheric O2 saturation concentration delegated to shared constant.
  // See BiophysicsUtils.atmO2Saturation.

  /// Solves 1D Gas diffusion and respiration for O2 and CO2.
  /// Accounts for respiration from multiple plants in the SPAC continuum.
  static SoilProfile solve(
    SoilProfile profile,
    double dt, {
    List<Plant> plants = const [],
    double? atmCO2,
  }) {
    final double co2 = atmCO2 ?? SimulationConstants.atmCO2Default;
    final n = profile.layers.length;

    // Calculate stability-based sub-step (Millington-Quirk 1961 + air-filled porosity)
    double minSafeDt = dt;
    final double dzSurf = ModelConfig.of('gas.dzSurf');
    for (int i = 0; i < n; i++) {
      final l = profile.layers[i];
      final eps = (l.porosity - l.waterContent).clamp(0.005, 1.0);
      final factor = math.pow(eps, 10.0 / 3.0) / math.pow(l.porosity, 2.0);
      final deO2Val = d0O2 * factor;

      if (i == 0) {
        final safeDtSurf =
            0.25 * eps * dzSurf * l.thickness / (deO2Val + 1e-12);
        minSafeDt = math.min(minSafeDt, safeDtSurf);
      }
      final safeDtInternal =
          0.25 * eps * l.thickness * l.thickness / (deO2Val + 1e-12);
      minSafeDt = math.min(minSafeDt, safeDtInternal);
    }

    double subStep = minSafeDt.clamp(0.5, 60.0);
    int steps = (dt / subStep).ceil().clamp(1, 2000);
    double actualDt = dt / steps;

    SoilProfile currentProfile = profile;
    for (int s = 0; s < steps; s++) {
      final stepLayers = List<SoilLayer>.from(currentProfile.layers);

      // 1. Respiration and anaerobic trace-gas step
      for (int i = 0; i < n; i++) {
        stepLayers[i] = _solveRespiration(
          stepLayers[i],
          actualDt,
          plants,
          isLastLayer: i == n - 1,
        );
      }

      // 2. Diffusion step (O2, CO2, N2O, CH4)
      currentProfile = _solveDiffusion(
        stepLayers,
        actualDt,
        currentProfile,
        atmCO2: co2,
      );
    }

    return currentProfile;
  }

  static SoilLayer _solveRespiration(
    SoilLayer layer,
    double dt,
    List<Plant> plants, {
    required bool isLastLayer,
  }) {
    // Environmental factors
    final double fTemp = BiophysicsUtils.q10Factor(layer.temperature);
    final double airFilledPorosity = (layer.porosity - layer.waterContent)
        .clamp(0.0, 1.0);
    final double epsGas = airFilledPorosity.clamp(0.01, 1.0);
    final double rho = math.max(1.0, layer.bulkDensity);
    // fWater: substrate diffusion is severely limited only in near-saturated soils
    // (air-filled porosity < 2%); uses AFP threshold rather than full WFPS curve
    // because the O2-limitation term separately captures waterlogging effects.
    // Threshold of 2% AFP follows Renault & Stengel (1994) Soil Biol. Biochem.
    final double fWater = airFilledPorosity > 0.02
        ? 1.0
        : (airFilledPorosity / 0.02);

    // a. Basal Microbial Maintenance Respiration (strictly carbon-conserving).
    // Growth respiration from POM decomposition is handled separately in
    // MicrobialEnzymesSolver; here basal maintenance consumes biomass/POM C
    // stoichiometrically (1 mol C = 12.011 g C) and caps at available C & O2.
    final double kMic = ModelConfig.of('gas.kMic');
    final double micMin = ModelConfig.of('microbialBiomassMin');
    final double micActivity =
        fTemp *
        fWater *
        (layer.oxygenContent / BiophysicsUtils.atmO2Saturation).clamp(0.0, 1.0);
    final double desiredMicMolBulk = kMic * layer.microbialBiomass * micActivity * dt;
    // Available respirable C from microbial biomass above floor [mol C / m³ bulk]
    final double availMicCMgKg = math.max(0.0, layer.microbialBiomass - micMin);
    final double availMicMolBulk = (availMicCMgKg * rho * 1e-3) / 12.011;
    final double actualMicMolBulk = math.min(
      desiredMicMolBulk,
      math.min(availMicMolBulk, layer.oxygenContent * epsGas * 0.5),
    );
    final double respMicAir = actualMicMolBulk / epsGas;
    final double micCLossMgKg = (actualMicMolBulk * 12.011 * 1e3) / rho;
    final double newMicrobialBiomass = (layer.microbialBiomass - micCLossMgKg)
        .clamp(micMin, ModelConfig.of('microbialBiomassMax'));

    // b. Combined Root Respiration from all plants (mol / m² -> divided by thickness * epsGas)
    double totalRespRootM2 = 0.0;
    final double kRoot = ModelConfig.of('gas.kRoot'); // mol / (node * s)

    for (final plant in plants) {
      int rootNodes = plant.rootSystem
          .where(
            (n) => RootArchitectureSolver.isNodeInLayer(
              n.z,
              layer,
              isLastLayer: isLastLayer,
            ),
          )
          .length;

      totalRespRootM2 +=
          kRoot *
          rootNodes *
          fTemp *
          (layer.oxygenContent / BiophysicsUtils.atmO2Saturation).clamp(
            0.1,
            1.0,
          ) *
          dt;
    }
    final double respRootAir = totalRespRootM2 / (layer.thickness * epsGas);
    final double totalResp = respMicAir + respRootAir;

    double o2AfterResp = (layer.oxygenContent - totalResp).clamp(0.0, 10.0);
    double co2AfterResp = layer.co2Content + totalResp;
    final double pomStart = layer.particulateOrganicMatter > 0.0
        ? layer.particulateOrganicMatter
        : layer.labileCarbon;
    double newPom = pomStart;

    // c. Anaerobic Methanogenesis (2 CH2O -> CH4 + CO2 below Eh < -150 mV)
    //    & Aerobic Methanotrophy (CH4 + 2 O2 -> CO2 + 2 H2O)
    double ch4 = layer.methaneContent;
    if (layer.redoxPotential < -150.0 && pomStart > 0.0) {
      final double methanogenesisIntensity =
          ((-150.0 - layer.redoxPotential) / 150.0).clamp(0.0, 1.0);
      final double cFactor = (pomStart / (1.0 + pomStart)).clamp(0.05, 1.0);
      final double desiredCh4Air =
          (2.0e-7 * fTemp * methanogenesisIntensity * cFactor * dt) / epsGas;
      // 2 mol C consumed per 1 mol CH4 + 1 mol CO2 produced
      final double cNeededKgM3 = desiredCh4Air * epsGas * 2.0 * 12.011e-3;
      final double cUsedKgM3 = cNeededKgM3.clamp(0.0, pomStart * 0.5);
      final double actualCh4Air = cUsedKgM3 / (epsGas * 2.0 * 12.011e-3);
      ch4 += actualCh4Air;
      co2AfterResp += actualCh4Air;
      newPom = (pomStart - cUsedKgM3).clamp(
        0.0,
        ModelConfig.of('particulateOrganicMatterMax'),
      );
    } else if (ch4 > 0.0 && o2AfterResp > 1.0) {
      // Aerobic methanotrophy: CH4 + 2 O2 -> CO2 + 2 H2O
      final double oxFrac =
          (o2AfterResp / BiophysicsUtils.atmO2Saturation).clamp(0.0, 1.0);
      final double desiredOx =
          ch4 * (1.0 - math.exp(-5.0e-5 * fTemp * oxFrac * dt));
      final double ch4Oxidized = math.min(desiredOx, o2AfterResp * 0.5);
      ch4 -= ch4Oxidized;
      o2AfterResp = (o2AfterResp - 2.0 * ch4Oxidized).clamp(0.0, 10.0);
      co2AfterResp += ch4Oxidized;
    }

    return layer.copyWith(
      microbialBiomass: newMicrobialBiomass,
      particulateOrganicMatter: newPom,
      labileCarbon: newPom,
      organicCarbon: newPom + layer.mineralAssociatedOrganicMatter,
      oxygenContent: o2AfterResp.clamp(0.0, 10.0),
      co2Content: co2AfterResp.clamp(0.0, 5.0),
      methaneContent: ch4.clamp(0.0, 5.0),
    );
  }

  static SoilProfile _solveDiffusion(
    List<SoilLayer> layers,
    double dt,
    SoilProfile originalProfile, {
    double? atmCO2,
  }) {
    final double co2 = atmCO2 ?? SimulationConstants.atmCO2Default;
    final n = layers.length;
    final o2Fluxes = List<double>.filled(n + 1, 0.0);
    final co2Fluxes = List<double>.filled(n + 1, 0.0);
    final n2oFluxes = List<double>.filled(n + 1, 0.0);
    final ch4Fluxes = List<double>.filled(n + 1, 0.0);

    // Millington-Quirk (1961) effective diffusion: D_e = D_0 * eps^(10/3) / phi^2
    final List<double> deO2 = List.filled(n, 0.0);
    final List<double> deCO2 = List.filled(n, 0.0);
    final List<double> deN2O = List.filled(n, 0.0);
    final List<double> deCH4 = List.filled(n, 0.0);
    final List<double> epsList = List.filled(n, 0.01);

    for (int i = 0; i < n; i++) {
      final l = layers[i];
      final eps = (l.porosity - l.waterContent).clamp(0.005, 1.0);
      epsList[i] = eps;
      final factor = math.pow(eps, 10.0 / 3.0) / math.pow(l.porosity, 2.0);
      deO2[i] = d0O2 * factor;
      deCO2[i] = d0CO2 * factor;
      // N2O free-air diffusivity ≈ 0.90 * D0_CO2; CH4 ≈ 1.05 * D0_O2
      deN2O[i] = d0CO2 * 0.90 * factor;
      deCH4[i] = d0O2 * 1.05 * factor;
    }

    // 1. Surface Boundary (Exchange with Atmosphere)
    final double dzSurf = ModelConfig.of('gas.dzSurf');
    o2Fluxes[0] =
        deO2[0] *
        (BiophysicsUtils.atmO2Saturation - layers[0].oxygenContent) /
        dzSurf;
    co2Fluxes[0] = deCO2[0] * (co2 - layers[0].co2Content) / dzSurf;
    n2oFluxes[0] = deN2O[0] * (0.0 - layers[0].nitrousOxideContent) / dzSurf;
    ch4Fluxes[0] = deCH4[0] * (0.0 - layers[0].methaneContent) / dzSurf;

    // 2. Internal Fluxes
    for (int i = 0; i < n - 1; i++) {
      final dz = (layers[i].thickness + layers[i + 1].thickness) / 2.0;
      final avgDeO2 = (deO2[i] + deO2[i + 1]) / 2.0;
      final avgDeCO2 = (deCO2[i] + deCO2[i + 1]) / 2.0;
      final avgDeN2O = (deN2O[i] + deN2O[i + 1]) / 2.0;
      final avgDeCH4 = (deCH4[i] + deCH4[i + 1]) / 2.0;

      o2Fluxes[i + 1] =
          avgDeO2 *
          (layers[i].oxygenContent - layers[i + 1].oxygenContent) /
          dz;
      co2Fluxes[i + 1] =
          avgDeCO2 * (layers[i].co2Content - layers[i + 1].co2Content) / dz;
      n2oFluxes[i + 1] =
          avgDeN2O *
          (layers[i].nitrousOxideContent - layers[i + 1].nitrousOxideContent) /
          dz;
      ch4Fluxes[i + 1] =
          avgDeCH4 *
          (layers[i].methaneContent - layers[i + 1].methaneContent) /
          dz;
    }

    // 3. Bottom Boundary (Zero flux)
    o2Fluxes[n] = 0.0;
    co2Fluxes[n] = 0.0;
    n2oFluxes[n] = 0.0;
    ch4Fluxes[n] = 0.0;

    // Update soil-air concentrations: eps * dC/dt = -dJ/dz
    final double n2oMax = ModelConfig.of('nitrousOxideMax');
    final finalLayers = List<SoilLayer>.from(layers);
    for (int i = 0; i < n; i++) {
      final layer = finalLayers[i];
      final denom = layer.thickness * epsList[i];
      final netO2 = (o2Fluxes[i] - o2Fluxes[i + 1]) * dt / denom;
      final netCO2 = (co2Fluxes[i] - co2Fluxes[i + 1]) * dt / denom;
      final netN2O = (n2oFluxes[i] - n2oFluxes[i + 1]) * dt / denom;
      final netCH4 = (ch4Fluxes[i] - ch4Fluxes[i + 1]) * dt / denom;

      finalLayers[i] = layer.copyWith(
        oxygenContent: (layer.oxygenContent + netO2).clamp(0.0, 10.0),
        co2Content: (layer.co2Content + netCO2).clamp(0.0, 5.0),
        nitrousOxideContent: (layer.nitrousOxideContent + netN2O).clamp(
          0.0,
          n2oMax,
        ),
        methaneContent: (layer.methaneContent + netCH4).clamp(0.0, 5.0),
      );
    }

    return originalProfile.copyWith(layers: finalLayers);
  }
}
