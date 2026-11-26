import 'dart:math' as math;
import '../../core/debug_log.dart';
import '../../core/model_config.dart';
import '../../core/simulation_constants.dart';
import '../models/biophysical_state.dart';
import '../models/soil_layer.dart';
import '../models/plant.dart';
import '../models/simulation_plot.dart';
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
      ].any((v) => v.isNaN || v.isInfinite)) {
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
      ].any((v) => v.isNaN || v.isInfinite)) {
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
      ].any((v) => v.isNaN || v.isInfinite)) {
        debugLog('[SimulationEngine] Mycorrhiza state validation failed');
        return false;
      }
    }

    return true;
  }

  static BiophysicalState _sanitizeState(BiophysicalState state) {
    final layers = state.profile.layers.map((l) {
      return l.copyWith(
        temperature: l.temperature.isNaN || l.temperature.isInfinite
            ? 293.15
            : l.temperature,
        waterContent: l.waterContent.isNaN || l.waterContent.isInfinite
            ? l.porosity * 0.5
            : l.waterContent,
        ph: l.ph.isNaN || l.ph.isInfinite ? 7.0 : l.ph,
        ec: l.ec.isNaN || l.ec.isInfinite ? 0.5 : l.ec,
        oxygenContent: l.oxygenContent.isNaN || l.oxygenContent.isInfinite
            ? 5.0
            : l.oxygenContent,
        co2Content: l.co2Content.isNaN || l.co2Content.isInfinite
            ? 0.1
            : l.co2Content,
      );
    }).toList();

    final plants = state.plants.map((p) {
      return p.copyWith(
        height: p.height.isNaN || p.height.isInfinite ? 0.1 : p.height,
        lai: p.lai.isNaN || p.lai.isInfinite ? 0.1 : p.lai,
        turgorPressure: p.turgorPressure.isNaN || p.turgorPressure.isInfinite
            ? 0.8
            : p.turgorPressure,
        nitrogenUptake: p.nitrogenUptake.isNaN || p.nitrogenUptake.isInfinite
            ? 0.0
            : p.nitrogenUptake,
        waterUptake: p.waterUptake.isNaN || p.waterUptake.isInfinite
            ? 0.0
            : p.waterUptake,
      );
    }).toList();

    return state.copyWith(
      profile: state.profile.copyWith(layers: layers),
      plants: plants,
    );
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

    for (int step = 0; step < totalSteps; step++) {
      currentState = _integrateStep(
        currentState,
        stepDt,
        precipitation: requestedPrecipitation,
      );

      // Validation is a debug invariant: keep it in development, not in the
      // release tick where it walks every layer and plant per sub-step.
      if (kDebugMode && !_validateBiophysicalState(currentState)) {
        debugLog(
          '[SimulationEngine] WARNING: Invalid state at step $step, sanitizing...',
        );
        currentState = _sanitizeState(currentState);
      }
    }

    final newScore = ScoringSolver.solve(currentState, dt);

    final result = currentState.copyWith(score: newScore);
    if (kDebugMode && !_validateBiophysicalState(result)) {
      debugLog(
        '[SimulationEngine] ERROR: Final state invalid, returning previous state',
      );
      return state;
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

    final double dayPhase =
        ((state.timeElapsed % 86400.0) / 86400.0) * 2.0 * math.pi;
    // Peak at 14:00, trough at 02:00.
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

  static BiophysicalState _integrateStep(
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

    // 1. Hydrology (Richards Eq with combined plant transpiration)
    final hydroResult = HydrologySolver.solve(
      state.profile,
      dt,
      precipitation: precipMetersPerSecond,
      airTemperature: effectiveAirTemp,
      plants: state.plants,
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
    // Pass nullable override so EnergySolver evaluates the diurnal curve on each sub-step.
    updatedProfile = EnergySolver.solve(
      updatedProfile,
      dt,
      state.timeElapsed,
      airTemperature: effectiveAirTemp,
      latentHeat: hydroResult.latentHeat,
      plants: state.plants,
      solarRadiation: state.solarRadiationOverride,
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

    // 5. Nutrients (Diffusion, Advection, N-Cycle)
    updatedProfile = NutrientSolver.solve(
      updatedProfile,
      dt,
      waterFluxes: hydroResult.averageFluxes,
    );

    // 5.5 Microbial Enzymes
    updatedProfile = MicrobialEnzymesSolver.solve(updatedProfile, dt);

    // 6. Bio-Aggregation (Combined rhizosphere effects)
    updatedProfile = AggregationSolver.solve(
      updatedProfile,
      dt,
      plants: state.plants,
      hasCoverCrop: state.hasCoverCrop,
      precipitation: precipMetersPerSecond,
    );

    // 7. Individual Plant Growth (Solve for each plant in the collection)
    final List<Plant> updatedPlants = [];
    for (final plant in state.plants) {
      final (nextPlant, nextLayers) = PlantSolver.solve(
        plant,
        updatedProfile,
        dt,
        airTemperature: effectiveAirTemp,
        atmCO2: state.atmCO2,
        relativeHumidity: effectiveRh,
        solarRadiation: state.solarRadiation,
      );
      updatedPlants.add(nextPlant);

      // Update profile with rhizosphere hotspots and chemistry changes from THIS plant
      // In a multi-plant scenario, hotspots will accumulate across all plants.
      updatedProfile = updatedProfile.copyWith(layers: nextLayers);
    }

    // 7.5 Mycorrhiza Symbiosis (Coupled with all plants and cover crop)
    // Modular initialization: ensures state exists even if scenario doesn't provide it.
    var currentMycorrhizaState =
        state.mycorrhizaState ??
        MycorrhizaState.initial(updatedProfile.layers.length);

    // a) Actual Plants
    for (int pIdx = 0; pIdx < updatedPlants.length; pIdx++) {
      final plant = updatedPlants[pIdx];
      // Young or small plants have minimal mycorrhizal interaction
      if (plant.totalBiomass < 5.0) continue;

      final mycorrhizaResult = MycorrhizaSolver.solve(
        updatedProfile,
        plant,
        currentMycorrhizaState,
        dt,
        dailyPhotosynthate: plant.totalBiomass * 0.01,
      );

      updatedProfile = mycorrhizaResult.profile;
      updatedPlants[pIdx] = mycorrhizaResult.plant;
      currentMycorrhizaState = mycorrhizaResult.mycorrhizaState;
    }

    // b) Cover Crop (Virtual participant in the Wood Wide Web)
    if (state.hasCoverCrop) {
      // Create a virtual plant proxy for the cover crop
      final virtualCoverPlant = Plant(
        id: "cover_crop_proxy",
        species: "CoverCrop",
        age: 30.0,
        height: 0.05,
        lai: 1.5, // High surface coverage
        turgorPressure: 0.8,
        nitrogenUptake: 0.0,
        waterUptake: 0.0,
        totalBiomass: 500.0,
        rootBiomass: 200.0,
        // Roots are distributed across top layers
        rootSystem: [
          const RootNode(x: 0.2, z: 0.05, radius: 0.001, isTip: true),
          const RootNode(
            x: SimulationPlot.centerNormalizedX,
            z: 0.10,
            radius: 0.001,
            isTip: true,
          ),
          const RootNode(x: 0.8, z: 0.05, radius: 0.001, isTip: true),
        ],
      );

      final mycorrhizaResult = MycorrhizaSolver.solve(
        updatedProfile,
        virtualCoverPlant,
        currentMycorrhizaState,
        dt,
        dailyPhotosynthate:
            virtualCoverPlant.totalBiomass *
            0.005, // Lower C allocation than primary crop
      );

      updatedProfile = mycorrhizaResult.profile;
      // We don't save the virtual plant back, but its effects on the profile and state persist
      currentMycorrhizaState = mycorrhizaResult.mycorrhizaState;
    }

    final updatedMycorrhizaState = currentMycorrhizaState;

    // 8. Apply Plant-induced Sinks (Coupling all plants to soil layers)
    final coupledLayers = List<SoilLayer>.from(updatedProfile.layers);

    // First, aggregate sinks from all plants into a zero-allocation buffer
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

    // Then, apply aggregated sinks from the buffer. The bounds are model
    // parameters: a different cap changes how much nutrient can remain in a
    // layer after uptake.
    final double nitrateMax = ModelConfig.of('nitrateMax');
    final double ammoniumMax = ModelConfig.of('ammoniumMax');
    final double potassiumMax = ModelConfig.of('potassiumMax');
    final double phosphateMax = ModelConfig.of('phosphateMax');
    final double calciumMax = ModelConfig.of('solutionCalciumMax');
    final double magnesiumMax = ModelConfig.of('solutionMagnesiumMax');
    final double pomMax = ModelConfig.of('particulateOrganicMatterMax');
    for (int i = 0; i < coupledLayers.length; i++) {
      final l = coupledLayers[i];
      coupledLayers[i] = l.copyWith(
        nitrateContent: (l.nitrateContent - buffer.nitrate[i] * dt).clamp(
          0.0,
          nitrateMax,
        ),
        ammoniumContent: (l.ammoniumContent - buffer.ammonium[i] * dt).clamp(
          0.0,
          ammoniumMax,
        ),
        potassiumContent: (l.potassiumContent - buffer.potassium[i] * dt).clamp(
          0.0,
          potassiumMax,
        ),
        phosphateContent: (l.phosphateContent - buffer.phosphate[i] * dt).clamp(
          0.0,
          phosphateMax,
        ),
        solutionCalcium: (l.solutionCalcium - buffer.calcium[i] * dt).clamp(
          0.0,
          calciumMax,
        ),
        solutionMagnesium: (l.solutionMagnesium - buffer.magnesium[i] * dt)
            .clamp(0.0, magnesiumMax),
        particulateOrganicMatter:
            (l.particulateOrganicMatter + buffer.carbonSource[i] * dt).clamp(
              0.0,
              pomMax,
            ),
      );
    }

    updatedProfile = updatedProfile.copyWith(layers: coupledLayers);

    return state.copyWith(
      profile: updatedProfile,
      plants: updatedPlants,
      timeElapsed: state.timeElapsed + dt,
      airTemperature: effectiveAirTemp,
      relativeHumidity: effectiveRh,
      precipitation: effectivePrecipitation,
      soilEvaporation: hydroResult.actualEvaporation,
      mycorrhizaState: updatedMycorrhizaState,
    );
  }
}
