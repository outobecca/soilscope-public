import 'dart:math' as math;
import '../models/plant.dart';
import '../models/soil_layer.dart';
import '../models/soil_profile.dart';
import '../../core/simulation_constants.dart';
import 'plant/root_architecture_solver.dart';
import 'plant/plant_hydraulics_solver.dart';
import 'plant/plant_biomass_solver.dart';
import 'plant/plant_nutrient_uptake_solver.dart';
import 'nutrient_buffer.dart';
import '../../core/model_config.dart';

/// Coordinator for plant biophysical processes.
/// Refactored into modular sub-solvers for hydraulics, nutrients, biomass, and roots.
///
/// SPAC Integration (Soil-Plant-Atmosphere Continuum):
/// - Water flows from soil → roots → stem → leaves → atmosphere
/// - Transpiration is now LIMITED by soil water availability
/// - Stomatal conductance responds to leaf water potential and VPD
///
/// References:
/// - Jarvis (2011): Compensatory water uptake
/// - Tardieu & Simonneau (1998): ABA-mediated stomatal response
/// - Sperry et al. (2017): Hydraulic limitation theory
class PlantSolver {
  /// Solves plant growth, water/nutrient uptake, branching and biomass accumulation.
  static (Plant, List<SoilLayer>) solve(
    Plant plant,
    SoilProfile profile,
    double dt, {
    double airTemperature = 293.15,
    double? atmCO2,
    double relativeHumidity = 0.5,
    double? solarRadiation,
    double mycorrhizaColonization = 0.0,
    double mycorrhizalNUptake = 0.0,
    double mycorrhizalPUptake = 0.0,
  }) {
    final double co2 = atmCO2 ?? SimulationConstants.atmCO2Default;
    final double maxSubStep = ModelConfig.of('plant.maxSubStep'); // 30 mins
    int steps = (dt / maxSubStep).ceil().clamp(1, 100);
    double actualDt = dt / steps;

    Plant currentPlant = plant;
    List<SoilLayer> currentLayers = profile.layers;

    for (int s = 0; s < steps; s++) {
      final (nextPlant, nextLayers) = _solveStep(
        currentPlant,
        profile.copyWith(layers: currentLayers),
        actualDt,
        airTemperature: airTemperature,
        atmCO2: co2,
        relativeHumidity: relativeHumidity,
        solarRadiation: solarRadiation,
        mycorrhizaColonization: mycorrhizaColonization,
        mycorrhizalNUptake: mycorrhizalNUptake,
        mycorrhizalPUptake: mycorrhizalPUptake,
      );
      currentPlant = nextPlant;
      currentLayers = nextLayers;
    }
    return (currentPlant, currentLayers);
  }

  static (Plant, List<SoilLayer>) _solveStep(
    Plant plant,
    SoilProfile profile,
    double dt, {
    double airTemperature = 293.15,
    double? atmCO2,
    double relativeHumidity = 0.5,
    double? solarRadiation,
    double mycorrhizaColonization = 0.0,
    double mycorrhizalNUptake = 0.0,
    double mycorrhizalPUptake = 0.0,
  }) {
    final double co2 = atmCO2 ?? SimulationConstants.atmCO2Default;
    // 1. Calculate root layer weights for water/nutrient distribution
    final (layerWeights, totalRootWeight) =
        RootArchitectureSolver.calculateLayerWeights(plant, profile);

    // Unified solar-to-PAR conversion (~45% PAR energy * 4.57 µmol/J ≈ 2.1)
    // matching BiophysicalState.par.
    final double par = solarRadiation != null ? solarRadiation * 2.1 : 500.0;

    // 2. SPAC Hydraulics (coupled with VPD, light, and root-zone hypoxia)
    final vpd = PlantHydraulicsSolver.calculateVPD(
      airTemperature,
      relativeHumidity: relativeHumidity,
    );

    final spacResult = PlantHydraulicsSolver.calculateActualTranspiration(
      plant,
      profile,
      layerWeights,
      totalRootWeight,
      vpd,
      plant.psiLeaf,
      dt,
      par: par,
    );

    final turgor = PlantHydraulicsSolver.calculateTurgor(spacResult.psiLeaf);
    final waterStress = PlantHydraulicsSolver.calculateWaterStressIndex(
      spacResult.psiLeaf,
    );
    final rwc = PlantHydraulicsSolver.calculateRWC(spacResult.psiLeaf);

    // 3. Nutrients & Stress Factors (mass-conserving active + mass flow uptake)
    final (
      nUptake,
      pUptake,
      caUptake,
      mgUptake,
      nStress,
      pStress,
      updatedLayers,
    ) = PlantNutrientUptakeSolver.calculateNutrientStress(
      plant,
      profile,
      layerWeights,
      totalRootWeight,
      spacResult.transpiration,
      dt,
      mycorrhizaColonization: mycorrhizaColonization,
      mycorrhizalNUptake: mycorrhizalNUptake,
      mycorrhizalPUptake: mycorrhizalPUptake,
    );
    final combinedNutrientStress = math.min(nStress, pStress);
    final toxicity = PlantNutrientUptakeSolver.calculateToxicityFactor(
      plant,
      profile,
    );

    // CO2 Fertilization Effect
    final double co2Factor =
        (co2 / (co2 + SimulationConstants.co2HalfSat)) /
        (SimulationConstants.atmCO2Default /
            (SimulationConstants.atmCO2Default +
                SimulationConstants.co2HalfSat));

    // 4. Growth & Biomass (FvCB photosynthesis coupled to current gs & stresses)
    final waterStressFactor = 1.0 - waterStress * 0.8;
    final growthRate =
        PlantBiomassSolver.calculateGrowthRate(
          plant,
          turgor,
          combinedNutrientStress,
          toxicity,
          co2Factor,
        ) *
        waterStressFactor;

    final (newTotalB, newRootB) = PlantBiomassSolver.calculateBiomass(
      plant,
      growthRate,
      co2Factor,
      airTemperature - 273.15,
      dt,
      co2Concentration: co2,
      par: par,
      stomatalConductance: spacResult.gs,
      nutrientStress: combinedNutrientStress,
      waterStress: waterStress,
      toxicityFactor: toxicity,
    );

    // Structural expansion (height, LAI, roots) requires positive carbon gain.
    final double netBiomassGain = newTotalB - plant.totalBiomass;
    final double effectiveExpansionRate = netBiomassGain > 0.0
        ? growthRate
        : 0.0;

    final newHeight = (plant.height + effectiveExpansionRate * dt).clamp(
      0.0,
      PlantBiomassSolver.maxHeight,
    );
    final newLai = (plant.lai + effectiveExpansionRate * dt * 5.0).clamp(
      0.1,
      PlantBiomassSolver.maxLai,
    );

    // 5. Spatial Root Growth (Pass profile for Hydro/Chemotropism)
    final newRoots = RootArchitectureSolver.growRoots(
      plant,
      profile,
      effectiveExpansionRate,
      dt,
    );

    // Diagnostic light fields (Beer-Lambert law, k = 0.5)
    final double transmission = math.exp(-0.5 * newLai);
    final double absorbed = par * (1.0 - transmission);

    return (
      plant.copyWith(
        height: newHeight,
        lai: newLai,
        turgorPressure: turgor,
        rootSystem: newRoots,
        waterUptake: spacResult.transpiration,
        actualTranspiration: spacResult.transpiration,
        nitrogenUptake: nUptake,
        phosphorusUptake: pUptake,
        calciumUptake: caUptake,
        magnesiumUptake: mgUptake,
        totalBiomass: newTotalB,
        rootBiomass: newRootB,
        age: plant.age + dt / 86400.0,
        psiLeaf: spacResult.psiLeaf,
        stomatalConductance: spacResult.gs,
        waterStressIndex: waterStress,
        relativeWaterContent: rwc,
        absorbedPAR: absorbed,
        lightTransmission: transmission,
      ),
      updatedLayers,
    );
  }

  /// Calculates sinks for soil layers (mass-flow ion transport & root-weighted carbon exudation).
  static void accumulateSinks(
    Plant plant,
    SoilProfile profile,
    NutrientBuffer buffer, {
    double airTemperature = 293.15,
    double relativeHumidity = 0.5,
  }) {
    final (layerWeights, totalRootWeight) =
        RootArchitectureSolver.calculateLayerWeights(plant, profile);

    final actualTrans = plant.actualTranspiration;

    if (totalRootWeight > 0 && actualTrans > 0) {
      final double stressFactor = 1.0 + plant.waterStressIndex * 0.5;
      final double exudationFraction = ModelConfig.of(
        'plant.exudationFraction',
      );

      for (int i = 0; i < profile.layers.length; i++) {
        if (layerWeights[i] <= 0) continue;
        final weight = layerWeights[i] / totalRootWeight;
        final double uptakeVelocity = weight * actualTrans;
        final layer = profile.layers[i];
        final double theta = layer.waterContent.clamp(0.02, 1.0);
        // Mass-flow depletion rate in [mg/kg/s] = (Q / (theta * thickness)) * C_bulk
        final double flowRate = uptakeVelocity / (theta * layer.thickness);

        buffer.nitrate[i] += flowRate * layer.nitrateContent;
        buffer.ammonium[i] += flowRate * layer.ammoniumContent;
        buffer.potassium[i] += flowRate * layer.potassiumContent;
        buffer.phosphate[i] += flowRate * layer.phosphateContent;
        buffer.calcium[i] += flowRate * layer.solutionCalcium;
        buffer.magnesium[i] += flowRate * layer.solutionMagnesium;

        // Root exudation [kg C / (m³·s)] scaled to living root carbon stock
        // (~0.45 mg C / mg dry mass) and daytime stomatal/photosynthetic vigor
        // so seedlings are not bankrupted under cloudy or hypoxic conditions.
        final double rootCarbonKg = plant.rootBiomass * 0.45e-6;
        final double activityFactor =
            (plant.stomatalConductance / 0.2).clamp(0.05, 1.5);
        final double exudationRateKgPerSec =
            rootCarbonKg *
            exudationFraction *
            stressFactor *
            activityFactor *
            (0.10 / 86400.0);
        buffer.carbonSource[i] +=
            weight * exudationRateKgPerSec / layer.thickness;
      }
    }
  }
}
