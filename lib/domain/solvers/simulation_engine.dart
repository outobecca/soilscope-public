import 'dart:math' as math;
import '../../core/debug_log.dart';
import '../../core/model_config.dart';
import '../../core/simulation_constants.dart';
import '../models/biophysical_state.dart';
import '../models/soil_layer.dart';
import '../models/plant.dart';
import 'hydrology_solver.dart';
import 'chemistry_solver.dart';
import 'aggregation_solver.dart';
import 'plant_solver.dart';
import 'energy_solver.dart';
import 'nutrient_solver.dart';
import 'gas_solver.dart';
import 'package:flutter/foundation.dart';
import 'scoring_solver.dart';
import 'microbial_enzymes_solver.dart';
import 'mycorrhiza_solver.dart';
import 'nutrient_buffer.dart';

/// Advances the soil profile representing one 1 m² plot centred on the plant.
///
/// Layer concentrations are per unit volume and fluxes are per unit area, so
/// the profile is area-independent; `SimulationPlot` records the footprint
/// those rates are integrated over and is shared with the animation.
class SimulationEngine {
  static bool _validateBiophysicalState(BiophysicalState state) {
    // Check layers
    for (final layer in state.profile.layers) {
      if ([
        layer.temperature,
        layer.waterContent,
        layer.ph,
        layer.ec,
        layer.oxygenContent,
        layer.co2Content,
        layer.redoxPotential,
        layer.nitrateContent,
        layer.ammoniumContent,
      ].any((v) => !v.isFinite)) {
        debugLog('[SimulationEngine] Layer validation failed: $layer');
        return false;
      }
    }

    // Check plants
    for (final plant in state.plants) {
      if ([
        plant.height,
        plant.lai,
        plant.turgorPressure,
        plant.nitrogenUptake,
        plant.waterUptake,
        plant.totalBiomass,
        plant.rootBiomass,
        plant.psiLeaf,
        plant.actualTranspiration,
      ].any((v) => !v.isFinite)) {
        debugLog('[SimulationEngine] Plant validation failed: $plant');
        return false;
      }
    }

    // Check mycorrhiza
    if (state.mycorrhizaState != null) {
      final ms = state.mycorrhizaState!;
      if ([
        ms.rootColonization,
        ms.totalHyphalLength,
        ms.fungalBiomass,
      ].any((v) => !v.isFinite)) {
        debugLog('[SimulationEngine] Mycorrhiza state validation failed');
        return false;
      }
    }

    return true;
  }

  static BiophysicalState _sanitizeState(BiophysicalState state) {
    final layers = state.profile.layers.map((l) {
      return l.copyWith(
        temperature: !l.temperature.isFinite ? 293.15 : l.temperature,
        waterContent: !l.waterContent.isFinite
            ? l.porosity * 0.5
            : l.waterContent,
        ph: !l.ph.isFinite ? 7.0 : l.ph,
        ec: !l.ec.isFinite ? 0.5 : l.ec,
        oxygenContent: !l.oxygenContent.isFinite ? 5.0 : l.oxygenContent,
        co2Content: !l.co2Content.isFinite ? 0.1 : l.co2Content,
        redoxPotential: !l.redoxPotential.isFinite ? 400.0 : l.redoxPotential,
        nitrateContent: !l.nitrateContent.isFinite ? 0.0 : l.nitrateContent,
        ammoniumContent: !l.ammoniumContent.isFinite ? 0.0 : l.ammoniumContent,
      );
    }).toList();

    final plants = state.plants.map((p) {
      return p.copyWith(
        height: !p.height.isFinite ? 0.1 : p.height,
        lai: !p.lai.isFinite ? 0.1 : p.lai,
        turgorPressure: !p.turgorPressure.isFinite ? 0.8 : p.turgorPressure,
        nitrogenUptake: !p.nitrogenUptake.isFinite ? 0.0 : p.nitrogenUptake,
        waterUptake: !p.waterUptake.isFinite ? 0.0 : p.waterUptake,
        totalBiomass: !p.totalBiomass.isFinite ? 150.0 : p.totalBiomass,
        rootBiomass: !p.rootBiomass.isFinite ? 60.0 : p.rootBiomass,
        psiLeaf: !p.psiLeaf.isFinite ? -0.3 : p.psiLeaf,
        actualTranspiration: !p.actualTranspiration.isFinite
            ? 0.0
            : p.actualTranspiration,
      );
    }).toList();

    var sanitized = state.copyWith(
      profile: state.profile.copyWith(layers: layers),
      plants: plants,
    );

    if (sanitized.mycorrhizaState != null) {
      final ms = sanitized.mycorrhizaState!;
      if (!ms.rootColonization.isFinite ||
          !ms.totalHyphalLength.isFinite ||
          !ms.fungalBiomass.isFinite) {
        sanitized = sanitized.copyWith(
          mycorrhizaState: ms.copyWith(
            rootColonization: !ms.rootColonization.isFinite
                ? 0.0
                : ms.rootColonization,
            totalHyphalLength: !ms.totalHyphalLength.isFinite
                ? 0.0
                : ms.totalHyphalLength,
            fungalBiomass: !ms.fungalBiomass.isFinite ? 0.0 : ms.fungalBiomass,
          ),
        );
      }
    }

    return sanitized;
  }

  /// Runs a single time step (dt) of the entire biophysical model.
  /// Iterates through all plants in the collection.
  ///
  /// [precipitation] is a rate in mm/h; when omitted, [state.precipitation]
  /// is used. It is applied uniformly across every internal sub-step and
  /// converted to m/s at the solver boundary.
  static BiophysicalState tick(
    BiophysicalState state,
    double dt, {
    double? precipitation,
  }) {
    if (state.profile.layers.isEmpty) {
      throw ArgumentError('Profile must have at least one layer');
    }
    if (dt <= 0) {
      throw ArgumentError('Time step must be positive');
    }
    if (state.profile.layers.any((l) => l.thickness <= 0)) {
      throw ArgumentError('All layers must have positive thickness');
    }

    int totalSteps = (dt / SimulationConstants.maxSubStep).ceil().clamp(
      1,
      SimulationConstants.maxSubStepsPerTick,
    );
    double stepDt = dt / totalSteps;
    final double requestedPrecipitation = precipitation ?? state.precipitation;

    BiophysicalState currentState = state;
    double totalNitrateLeachedMgM2 = 0.0;

    for (int step = 0; step < totalSteps; step++) {
      final stepResult = _integrateStep(
        currentState,
        stepDt,
        precipitation: requestedPrecipitation,
      );
      currentState = stepResult.state;
      totalNitrateLeachedMgM2 += stepResult.nitrateLeachedMgM2;

      // Validation is a debug invariant: keep it in development, not in the
      // release tick where it walks every layer and plant per sub-step.
      if (kDebugMode && !_validateBiophysicalState(currentState)) {
        debugLog(
          '[SimulationEngine] WARNING: Invalid state at step $step, sanitizing...',
        );
        currentState = _sanitizeState(currentState);
      }
    }

    final newScore = ScoringSolver.solve(
      currentState,
      dt,
      nitrateLeachedGm2: totalNitrateLeachedMgM2 / 1000.0,
    );

    final result = currentState.copyWith(score: newScore);
    // Guard release builds as well as debug builds against NaN/Infinity propagation.
    if (!_validateBiophysicalState(result)) {
      debugLog(
        '[SimulationEngine] ERROR: Final state invalid, sanitizing...',
      );
      return _sanitizeState(result);
    }

    return result;
  }

  static ({double airTemperature, double relativeHumidity, double precipitation})
  _resolveAtmosphere(BiophysicalState state, double requestedPrecipitation) {
    if (!state.autoWeather) {
      return (
        airTemperature: state.airTemperature,
        relativeHumidity: state.relativeHumidity,
        precipitation: requestedPrecipitation,
      );
    }

    final weather = state.currentScenario?.weatherData;
    final rawBaseTemp = weather?['temp'];
    final double baseTemp = rawBaseTemp is num && rawBaseTemp.isFinite
        ? rawBaseTemp.toDouble()
        : SimulationConstants.baseAirTemperature;
    final rawBaseRh = weather?['rh'];
    final double baseRh = rawBaseRh is num && rawBaseRh.isFinite
        ? rawBaseRh.toDouble().clamp(0.2, 0.95)
        : 0.55;

    final double solarTime =
        (state.timeElapsed + BiophysicalState.initialDaylightOffsetSeconds) %
        86400.0;
    final double dayPhase = (solarTime / 86400.0) * 2.0 * math.pi;
    // Peak at 14:00 solar time (2h after noon), trough at 02:00.
    final double diurnal = math.sin(dayPhase - (2.0 * math.pi * 8.0 / 24.0));
    final double airTemperature = (baseTemp + 4.0 * diurnal).clamp(
      263.15,
      323.15,
    );
    final double relativeHumidity = (baseRh - 0.15 * diurnal).clamp(0.2, 0.95);

    // Deterministic synoptic rain pulse: a 6-hour shower peaking at 8 mm/h
    // every 72 simulated hours.
    final double cycleHour = (state.timeElapsed % 259200.0) / 3600.0;
    final double precipitation = (cycleHour >= 30.0 && cycleHour <= 36.0)
        ? 8.0 * math.sin(((cycleHour - 30.0) / 6.0) * math.pi)
        : 0.0;

    return (
      airTemperature: airTemperature,
      relativeHumidity: relativeHumidity,
      precipitation: precipitation,
    );
  }

  static ({BiophysicalState state, double nitrateLeachedMgM2}) _integrateStep(
    BiophysicalState state,
    double dt, {
    double precipitation = 0.0,
  }) {
    final atmosphere = _resolveAtmosphere(state, precipitation);
    final double effectiveAirTemp = atmosphere.airTemperature;
    final double effectiveRh = atmosphere.relativeHumidity;
    final double effectivePrecipitation = atmosphere.precipitation;
    // Convert precipitation rate from canonical mm/h to SI m/s for solvers.
    final double precipMetersPerSecond =
        math.max(0.0, effectivePrecipitation) / 3600000.0;

    // 1. Hydrology (Richards Eq with combined plant transpiration & VPD/radiation evap)
    final hydroResult = HydrologySolver.solve(
      state.profile,
      dt,
      precipitation: precipMetersPerSecond,
      airTemperature: effectiveAirTemp,
      relativeHumidity: effectiveRh,
      solarRadiation: state.solarRadiation,
      plants: state.plants,
      hasCoverCrop: state.hasCoverCrop,
    );
    var updatedProfile = hydroResult.profile;

    final layersWithFlux = List<SoilLayer>.from(updatedProfile.layers);
    for (int i = 0; i < layersWithFlux.length; i++) {
      final topFlux = hydroResult.averageFluxes[i];
      final bottomFlux = hydroResult.averageFluxes[i + 1];
      layersWithFlux[i] = layersWithFlux[i].copyWith(
        verticalFlux: (topFlux + bottomFlux) / 2.0,
      );
    }
    updatedProfile = updatedProfile.copyWith(layers: layersWithFlux);

    // 2. Energy balance (Stefan-Boltzmann with combined canopy shading)
    // Pass state.solarRadiation so EnergySolver, PlantSolver, and UI share the
    // exact same diurnal phase (09:00 at t = 0) and scenario solar scaling.
    updatedProfile = EnergySolver.solve(
      updatedProfile,
      dt,
      state.timeElapsed + BiophysicalState.initialDaylightOffsetSeconds,
      airTemperature: effectiveAirTemp,
      latentHeat: hydroResult.latentHeat,
      plants: state.plants,
      solarRadiation: state.solarRadiation,
    );

    // 3. Soil Atmosphere (O2/CO2 Diffusion & Combined Root Respiration)
    updatedProfile = GasSolver.solve(
      updatedProfile,
      dt,
      plants: state.plants,
      atmCO2: state.atmCO2,
    );

    // 4. Chemistry (Redox, pH) - Done before N-cycle and Microbial to establish redox potential
    updatedProfile = ChemistrySolver.solve(updatedProfile, dt);

    // 5. Nutrients (Diffusion, Advection, N-Cycle & bottom-boundary leaching)
    final nutrientResult = NutrientSolver.solveWithLeaching(
      updatedProfile,
      dt,
      waterFluxes: hydroResult.averageFluxes,
    );
    updatedProfile = nutrientResult.profile;

    // 5.5 Microbial Enzymes
    updatedProfile = MicrobialEnzymesSolver.solve(updatedProfile, dt);

    // 6. Bio-Aggregation (Combined rhizosphere effects & biological decompaction)
    updatedProfile = AggregationSolver.solve(
      updatedProfile,
      dt,
      plants: state.plants,
      hasCoverCrop: state.hasCoverCrop,
      precipitation: precipMetersPerSecond,
    );

    // 6.5 Mycorrhiza Symbiosis (Runs BEFORE PlantSolver so mycorrhizal P/N
    //     delivery genuinely relieves plant nutrient stress without being
    //     overwritten on the next step.)
    final currentMycorrhizaState =
        state.mycorrhizaState ??
        MycorrhizaState.initial(updatedProfile.layers.length);

    final double daylightFactor = (state.solarRadiation / 600.0).clamp(
      0.05,
      1.2,
    );
    // Daily photosynthate estimate in [g C / day] (~8% of dry mass [g] per bright day)
    final List<double> dailyPhotosynthates = state.plants
        .map((p) => (p.totalBiomass * 1e-3) * 0.08 * daylightFactor)
        .toList();

    final mycorrhizaResult = MycorrhizaSolver.solveCommunity(
      updatedProfile,
      state.plants,
      currentMycorrhizaState,
      dt,
      dailyPhotosynthates: dailyPhotosynthates,
      hasCoverCrop: state.hasCoverCrop,
      previousTimeElapsed: state.timeElapsed,
      currentTimeElapsed: state.timeElapsed + dt,
    );
    updatedProfile = mycorrhizaResult.profile;
    final updatedMycorrhizaState = mycorrhizaResult.mycorrhizaState;

    // 7. Individual Plant Growth (Receives explicit mycorrhizal P/N uptake rates)
    final double activeColonization = updatedMycorrhizaState.rootColonization;
    final List<Plant> updatedPlants = [];
    for (int i = 0; i < mycorrhizaResult.plants.length; i++) {
      final plant = mycorrhizaResult.plants[i];
      final (nextPlant, nextLayers) = PlantSolver.solve(
        plant,
        updatedProfile,
        dt,
        airTemperature: effectiveAirTemp,
        atmCO2: state.atmCO2,
        relativeHumidity: effectiveRh,
        solarRadiation: state.solarRadiation,
        mycorrhizaColonization: activeColonization,
        mycorrhizalNUptake: mycorrhizaResult.nTransferRates[i],
        mycorrhizalPUptake: mycorrhizaResult.pTransferRates[i],
      );
      updatedPlants.add(nextPlant);

      // Update profile with rhizosphere hotspots, pH, and mass-conserving nutrient uptake
      updatedProfile = updatedProfile.copyWith(layers: nextLayers);
    }

    // 8. Apply Remaining Plant-induced Sinks (K mass-flow & root carbon exudation)
    // N, P, Ca, and Mg uptake was already deducted mass-conservatively in PlantNutrientUptakeSolver.
    final coupledLayers = List<SoilLayer>.from(updatedProfile.layers);
    final buffer = NutrientBuffer(coupledLayers.length);

    for (final plant in updatedPlants) {
      PlantSolver.accumulateSinks(
        plant,
        updatedProfile,
        buffer,
        airTemperature: effectiveAirTemp,
        relativeHumidity: effectiveRh,
      );
    }

    final double potassiumMax = ModelConfig.of('potassiumMax');
    final double pomMax = ModelConfig.of('particulateOrganicMatterMax');
    final double nitrateMax = ModelConfig.of('nitrateMax');
    final double organicNMax = ModelConfig.of('organicNitrogenMax');
    final double dtDays = dt / 86400.0;
    double totalExudedCarbonKg = 0.0;
    for (int i = 0; i < coupledLayers.length; i++) {
      final l = coupledLayers[i];
      final double exudedKgM3 = buffer.carbonSource[i] * dt;
      totalExudedCarbonKg += exudedKgM3 * l.thickness;

      // Active cover crop contributes deep root-residue C across horizons and
      // catches free nitrate into organic biomass (reducing leaching risk).
      double coverCropCarbonKgM3 = 0.0;
      double coverCropNitrateCaught = 0.0;
      if (state.hasCoverCrop && l.temperature > 278.15) {
        final double depthWeight = i == 0 ? 1.0 : (i == 1 ? 0.65 : 0.4);
        final double moistureFactor = ((l.waterContent - l.thetaR) /
                math.max(1e-6, l.porosity - l.thetaR))
            .clamp(0.1, 1.0);
        // ~0.04 kg C/m³/day top-horizon root turnover & rhizodeposition
        coverCropCarbonKgM3 =
            0.04 * depthWeight * moistureFactor * daylightFactor * dtDays;
        // Catch-crop nitrate scavenging (~12%/day of excess NO3 > 5 mg/kg)
        if (l.nitrateContent > 5.0) {
          coverCropNitrateCaught =
              (l.nitrateContent - 5.0) *
              (1.0 - math.exp(-0.12 * depthWeight * moistureFactor * dtDays));
        }
      }

      final double newPom =
          (l.particulateOrganicMatter + exudedKgM3 + coverCropCarbonKgM3).clamp(
            0.0,
            pomMax,
          );
      final double newNo3 = (l.nitrateContent - coverCropNitrateCaught).clamp(
        0.0,
        nitrateMax,
      );
      final double newOrgN = (l.organicNitrogen + coverCropNitrateCaught).clamp(
        0.0,
        organicNMax,
      );
      coupledLayers[i] = l.copyWith(
        potassiumContent: (l.potassiumContent - buffer.potassium[i] * dt).clamp(
          0.0,
          potassiumMax,
        ),
        nitrateContent: newNo3,
        nitrogenContent: newNo3 + l.ammoniumContent,
        organicNitrogen: newOrgN,
        particulateOrganicMatter: newPom,
        labileCarbon: newPom,
        organicCarbon: newPom + l.mineralAssociatedOrganicMatter,
      );
    }

    // Deduct exuded carbon from plants to preserve plant-soil carbon balance
    // (1 kg C ≈ 2.2e6 mg dry matter).
    if (totalExudedCarbonKg > 0 && updatedPlants.isNotEmpty) {
      final double totalPlantMass = updatedPlants.fold(
        0.0,
        (s, p) => s + p.totalBiomass,
      );
      if (totalPlantMass > 0) {
        final double totalExudedDryMg = totalExudedCarbonKg * 2.2e6;
        for (int i = 0; i < updatedPlants.length; i++) {
          final p = updatedPlants[i];
          final double share = p.totalBiomass / totalPlantMass;
          final double nextBiomass = (p.totalBiomass - totalExudedDryMg * share)
              .clamp(10.0, 1e9);
          updatedPlants[i] = p.copyWith(
            totalBiomass: nextBiomass,
            rootBiomass: p.rootBiomass.clamp(5.0, nextBiomass * 0.8),
          );
        }
      }
    }

    updatedProfile = updatedProfile.copyWith(layers: coupledLayers);

    return (
      state: state.copyWith(
        profile: updatedProfile,
        plants: updatedPlants,
        timeElapsed: state.timeElapsed + dt,
        airTemperature: effectiveAirTemp,
        relativeHumidity: effectiveRh,
        precipitation: effectivePrecipitation,
        soilEvaporation: hydroResult.actualEvaporation,
        mycorrhizaState: updatedMycorrhizaState,
      ),
      nitrateLeachedMgM2: nutrientResult.nitrateLeachedMgM2,
    );
  }
}
