import 'dart:math' as math;
import '../models/soil_layer.dart';
import '../models/soil_profile.dart';
import '../models/plant.dart';
import '../../core/biophysics_utils.dart';
import '../../core/model_config.dart';

/// Mycorrhiza Symbiosis Solver
///
/// Models the mutualistic relationship between plant roots and mycorrhizal fungi:
/// - Arbuscular Mycorrhiza (AM) - most common, exchanges P for C
/// - Ectomycorrhiza (ECM) - common in trees, also N exchange
///
/// Key processes:
/// - Carbon transfer: Plant → Fungus (4-20% of photosynthate)
/// - Nutrient transfer: Fungus → Plant (P, N, micronutrients)
/// - Hyphal network expansion: Extends effective root zone 10-100x
/// - Water uptake enhancement: Hyphae access smaller pores
///
/// Scientific basis:
/// - Smith & Read (2008): Mycorrhizal Symbiosis
/// - Bever et al. (2010): Preferential allocation and carbon transfer
/// - Fellbaum et al. (2012): Carbon and nitrogen allocation
///
/// Integration with CPlantBox/CoupModel principles for C/N/P exchange
class MycorrhizaSolver {
  // ============ MYCORRHIZAL PARAMETERS ============

  /// Maximum carbon transfer to fungus as fraction of daily photosynthate
  /// Source: Smith & Read (2008) - typically 4-20%
  static double get maxCarbonTransferFraction =>
      ModelConfig.of('mycorrhiza.maxCarbonTransferFraction');

  /// Hyphal extension rate [m day⁻¹]
  /// Source: Typical AM fungi
  static double get hyphalGrowthRate => ModelConfig.of('hyphalGrowthRate');

  /// Maximum hyphal density [m hyphae m⁻³ soil]
  static double get maxHyphalDensity =>
      ModelConfig.of('mycorrhiza.maxHyphalDensity');

  /// Hyphal turnover rate [day⁻¹]
  /// Hyphae live 5-7 days on average
  static double get hyphalTurnover =>
      ModelConfig.of('mycorrhiza.hyphalTurnover');

  /// P uptake efficiency of hyphae relative to roots [dimensionless]
  /// Hyphae can access P in smaller pores
  static double get pUptakeEfficiency =>
      ModelConfig.of('mycorrhiza.pUptakeEfficiency');

  /// N uptake efficiency of hyphae [dimensionless]
  /// Less efficient than P but still significant
  static double get nUptakeEfficiency =>
      ModelConfig.of('mycorrhiza.nUptakeEfficiency');

  /// Colonization rate constant [day⁻¹]
  /// Rate at which fungi colonize new root tips
  static double get colonizationRate =>
      ModelConfig.of('mycorrhiza.colonizationRate');

  /// Maximum root colonization [fraction]
  static double get maxColonization =>
      ModelConfig.of('mycorrhiza.maxColonization');

  /// Carbon cost per unit P transferred [g C / mg P]
  /// Based on stoichiometric exchange ratios
  static double get cCostPerP => ModelConfig.of('mycorrhiza.cCostPerP');

  /// Carbon cost per unit N transferred [g C / mg N]
  static double get cCostPerN => ModelConfig.of('mycorrhiza.cCostPerN');

  /// Minimum soil temperature for mycorrhizal activity [K]
  static double get minTempActivity =>
      ModelConfig.of('mycorrhiza.minTempActivity'); // 5°C

  /// Optimal temperature for mycorrhizal activity [K]
  static double get optTempActivity =>
      ModelConfig.of('mycorrhiza.optTempActivity'); // 25°C

  /// Solves mycorrhizal dynamics for a single plant (delegates to community solver).
  static ({SoilProfile profile, Plant plant, MycorrhizaState mycorrhizaState})
  solve(
    SoilProfile profile,
    Plant plant,
    MycorrhizaState previousState,
    double dt, {
    double dailyPhotosynthate = 0.0, // g C day⁻¹ from Farquhar model
  }) {
    final result = solveCommunity(
      profile,
      [plant],
      previousState,
      dt,
      dailyPhotosynthates: [dailyPhotosynthate],
    );
    return (
      profile: result.profile,
      plant: result.plants.first,
      mycorrhizaState: result.mycorrhizaState,
    );
  }

  /// Integrates the shared mycorrhizal network once per step across all plants
  /// (plus optional cover crop), preserving subsoil hyphae and conserving C/N/P.
  static ({
    SoilProfile profile,
    List<Plant> plants,
    MycorrhizaState mycorrhizaState,
  })
  solveCommunity(
    SoilProfile profile,
    List<Plant> plants,
    MycorrhizaState previousState,
    double dt, {
    List<double>? dailyPhotosynthates,
    bool hasCoverCrop = false,
  }) {
    if (profile.layers.isEmpty) {
      return (
        profile: profile,
        plants: plants,
        mycorrhizaState: previousState,
      );
    }

    final double dtDays = dt / 86400.0;
    final double fTemp = _temperatureResponse(profile.layers.first.temperature);
    final double fMoisture = _moistureResponse(
      profile.layers.first.waterContent,
      profile.layers.first.porosity,
    );

    // Aggregate community root biomass & per-layer root counts across all hosts
    double totalRootBiomass = hasCoverCrop ? 200.0 : 0.0;
    final List<int> rootsByLayer = List<int>.filled(profile.layers.length, 0);
    if (hasCoverCrop && rootsByLayer.isNotEmpty) {
      rootsByLayer[0] += 3;
    }
    for (final plant in plants) {
      if (plant.totalBiomass < 5.0) continue;
      totalRootBiomass += plant.rootBiomass;
      for (int i = 0; i < profile.layers.length; i++) {
        final layer = profile.layers[i];
        rootsByLayer[i] += plant.rootSystem
            .where(
              (n) => n.z >= layer.depth && n.z <= layer.depth + layer.thickness,
            )
            .length;
      }
    }

    // 1. Root colonization dynamics (integrated once per step)
    final double colonization = _updateColonizationCommunity(
      previousState.rootColonization,
      totalRootBiomass,
      fTemp,
      fMoisture,
      dtDays,
    );

    // 2. Shared extramatrical hyphal network growth & tillage disturbance
    final hyphalResult = _updateHyphalNetworkCommunity(
      profile,
      rootsByLayer,
      previousState,
      colonization,
      fTemp,
      fMoisture,
      dtDays,
    );

    // 3. Carbon allocation from host plants to fungus [g C]
    double totalCarbonToFungus = 0.0;
    final List<double> carbonPerPlant = List<double>.filled(plants.length, 0.0);
    for (int i = 0; i < plants.length; i++) {
      final plant = plants[i];
      if (plant.totalBiomass < 5.0) continue;
      final double providedPhoto =
          (dailyPhotosynthates != null && i < dailyPhotosynthates.length)
          ? dailyPhotosynthates[i]
          : 0.0;
      final double cTransfer = _calculateCarbonTransfer(
        plant,
        colonization,
        hyphalResult.totalHyphalLength,
        providedPhoto,
        dtDays,
      );
      carbonPerPlant[i] = cTransfer;
      totalCarbonToFungus += cTransfer;
    }
    if (hasCoverCrop) {
      // Cover crop contributes modest photosynthate (~0.025 g C/day) to the shared mycelium
      final double demandFactor = (hyphalResult.totalHyphalLength / 10.0).clamp(
        0.1,
        1.0,
      );
      totalCarbonToFungus +=
          0.025 * colonization * demandFactor * maxCarbonTransferFraction * dtDays;
    }

    // 4. Nutrient transfer from fungus to community [mg P, mg N]
    final nutrientResult = _calculateNutrientTransfer(
      hyphalResult.profile,
      hyphalResult.layerHyphalDensities,
      colonization,
      totalCarbonToFungus,
      fTemp,
      dtDays,
    );

    // 5. Update soil nutrient pools (mass-conserving mg -> mg/kg depletion)
    final updatedProfile = _updateSoilNutrients(
      hyphalResult.profile,
      nutrientResult.pUptakeByLayer,
      nutrientResult.nUptakeByLayer,
    );

    // 6. Deduct transferred carbon & credit returned P/N proportionally per host plant
    final List<Plant> updatedPlants = List<Plant>.from(plants);
    final double plantCarbonSum = carbonPerPlant.fold(0.0, (a, b) => a + b);
    for (int i = 0; i < updatedPlants.length; i++) {
      final plant = updatedPlants[i];
      if (plant.totalBiomass < 5.0) continue;
      final double share = plantCarbonSum > 1e-12
          ? carbonPerPlant[i] / plantCarbonSum
          : (updatedPlants.isNotEmpty ? 1.0 / updatedPlants.length : 0.0);
      final double pShare = nutrientResult.totalPTransfer * share;
      final double nShare = nutrientResult.totalNTransfer * share;
      // Convert carbon transferred [g C] to dry matter [mg] (1 g C ≈ 2200 mg dry matter)
      final double cCostMgDry = carbonPerPlant[i] * 1000.0 * 2.2;
      final double newBiomass = (plant.totalBiomass - cCostMgDry).clamp(
        10.0,
        1e9,
      );
      updatedPlants[i] = _updatePlantNutrients(
        plant.copyWith(
          totalBiomass: newBiomass,
          rootBiomass: plant.rootBiomass.clamp(5.0, newBiomass * 0.8),
        ),
        dt > 0 ? pShare / dt : 0.0,
        dt > 0 ? nShare / dt : 0.0,
      );
    }

    // 7. Create new mycorrhiza state
    final double nextFungalBiomass =
        (previousState.fungalBiomass +
                totalCarbonToFungus * 0.3 -
                previousState.fungalBiomass * hyphalTurnover * dtDays)
            .clamp(0.0, 1e6);

    final newState = MycorrhizaState(
      rootColonization: colonization,
      totalHyphalLength: hyphalResult.totalHyphalLength,
      layerHyphalDensities: hyphalResult.layerHyphalDensities,
      carbonTransferredToday: totalCarbonToFungus,
      pTransferredToday: nutrientResult.totalPTransfer,
      nTransferredToday: nutrientResult.totalNTransfer,
      fungalBiomass: nextFungalBiomass,
    );

    return (
      profile: updatedProfile,
      plants: updatedPlants,
      mycorrhizaState: newState,
    );
  }

  // ============ HELPER FUNCTIONS ============

  /// Temperature response function (optimum around 25°C)
  static double _temperatureResponse(double tempK) {
    if (tempK < minTempActivity) return 0.0;
    if (tempK > 313.15) return 0.1; // Above 40°C, minimal activity

    // Gaussian around optimum
    final double deviation = tempK - optTempActivity;
    return math.exp(-(deviation * deviation) / 200.0);
  }

  /// Moisture response (optimal at moderate moisture)
  static double _moistureResponse(double waterContent, double porosity) {
    return BiophysicsUtils.moistureActivityFactor(waterContent, porosity);
  }

  /// Updates root colonization level across the plant community
  static double _updateColonizationCommunity(
    double currentColonization,
    double totalRootBiomass,
    double fTemp,
    double fMoisture,
    double dtDays,
  ) {
    if (totalRootBiomass <= 0.0) {
      return (currentColonization * math.exp(-0.02 * dtDays)).clamp(
        0.0,
        maxColonization,
      );
    }
    final double rootGrowthFactor = (totalRootBiomass / 1000.0).clamp(0.1, 2.0);
    final double colonizationIncrease =
        colonizationRate *
        (maxColonization - currentColonization) *
        rootGrowthFactor *
        fTemp *
        fMoisture *
        dtDays;

    final double colonizationDecline = currentColonization * 0.01 * dtDays;

    return (currentColonization + colonizationIncrease - colonizationDecline)
        .clamp(0.0, maxColonization);
  }

  /// Updates extramatrical hyphal network and handles cultivation disturbance
  static ({
    double totalHyphalLength,
    List<double> layerHyphalDensities,
    SoilProfile profile,
  })
  _updateHyphalNetworkCommunity(
    SoilProfile profile,
    List<int> rootsByLayer,
    MycorrhizaState previousState,
    double colonization,
    double fTemp,
    double fMoisture,
    double dtDays,
  ) {
    final layerDensities = List<double>.filled(profile.layers.length, 0.0);
    double totalLength = 0.0;
    final updatedLayers = List<SoilLayer>.from(profile.layers);

    for (int i = 0; i < profile.layers.length; i++) {
      final layer = profile.layers[i];

      // Update Cultivation Disturbance State
      double currentDisturbance = layer.cultivationDisturbance;
      if (layer.isCultivated) {
        currentDisturbance = (currentDisturbance + dtDays * 10.0).clamp(
          0.0,
          1.0,
        );
      } else if (currentDisturbance > 0.0) {
        if (fTemp > 0.1 && fMoisture > 0.1) {
          currentDisturbance = (currentDisturbance - dtDays * 0.05).clamp(
            0.0,
            1.0,
          );
        }
      }

      final int rootsInLayer = rootsByLayer[i];
      final double previousDensity =
          i < previousState.layerHyphalDensities.length
          ? previousState.layerHyphalDensities[i]
          : 0.0;

      final double disturbanceDecay =
          previousDensity * currentDisturbance * 5.0 * dtDays;
      final double turnover =
          (previousDensity * hyphalTurnover * dtDays) + disturbanceDecay;

      final double growth = rootsInLayer > 0
          ? hyphalGrowthRate *
                colonization *
                rootsInLayer *
                fTemp *
                fMoisture *
                dtDays
          : 0.0;

      final double maxInLayer =
          maxHyphalDensity *
          (1.0 - layer.clayFraction * 0.5) *
          (1.0 - currentDisturbance * 0.9);
      layerDensities[i] = (previousDensity + growth - turnover).clamp(
        0.0,
        maxInLayer,
      );

      totalLength += layerDensities[i] * layer.thickness;

      updatedLayers[i] = layer.copyWith(
        cultivationDisturbance: currentDisturbance,
      );
    }

    return (
      totalHyphalLength: totalLength,
      layerHyphalDensities: layerDensities,
      profile: profile.copyWith(layers: updatedLayers),
    );
  }

  /// Calculates carbon transfer from plant to fungus [g C]
  static double _calculateCarbonTransfer(
    Plant plant,
    double colonization,
    double hyphalLength,
    double dailyPhotosynthate,
    double dtDays,
  ) {
    final double demandFactor = (hyphalLength / 10.0).clamp(0.1, 1.0);

    // Photosynthate in [g C / day]. Fallback estimates ~5% of plant dry mass [g] per day.
    final double availableC = dailyPhotosynthate > 0
        ? dailyPhotosynthate
        : (plant.totalBiomass * 1e-3) * 0.05;

    return availableC *
        colonization *
        demandFactor *
        maxCarbonTransferFraction *
        dtDays;
  }

  /// Calculates nutrient transfer from fungus to plant [mg P, mg N]
  static ({
    double totalPTransfer,
    double totalNTransfer,
    List<double> pUptakeByLayer,
    List<double> nUptakeByLayer,
  })
  _calculateNutrientTransfer(
    SoilProfile profile,
    List<double> hyphalDensities,
    double colonization,
    double carbonAvailable,
    double fTemp,
    double dtDays,
  ) {
    final pUptake = List<double>.filled(profile.layers.length, 0.0); // mg P
    final nUptake = List<double>.filled(profile.layers.length, 0.0); // mg N
    double totalP = 0.0;
    double totalN = 0.0;

    for (int i = 0; i < profile.layers.length; i++) {
      if (i < hyphalDensities.length && hyphalDensities[i] > 0) {
        final layer = profile.layers[i];
        final double soilMassPerM2 = math.max(
          1.0,
          layer.bulkDensity * layer.thickness,
        );

        // Total labile P and NH4 in the layer [mg]
        final double pAvailableMg = layer.phosphateContent * soilMassPerM2 * 0.1;
        final double pUptakeRate =
            pAvailableMg *
            hyphalDensities[i] *
            pUptakeEfficiency *
            1e-4 *
            fTemp *
            dtDays;
        pUptake[i] = pUptakeRate.clamp(0.0, pAvailableMg * 0.1);

        final double nAvailableMg = layer.ammoniumContent * soilMassPerM2 * 0.2;
        final double nUptakeRate =
            nAvailableMg *
            hyphalDensities[i] *
            nUptakeEfficiency *
            1e-4 *
            fTemp *
            dtDays;
        nUptake[i] = nUptakeRate.clamp(0.0, nAvailableMg * 0.1);

        totalP += pUptake[i];
        totalN += nUptake[i];
      }
    }

    // Transfer to plant is limited by available carbon "payment"
    final double maxPFromC = carbonAvailable / cCostPerP;
    final double maxNFromC = carbonAvailable / cCostPerN;

    if (totalP > maxPFromC && totalP > 0) {
      final scale = maxPFromC / totalP;
      for (int i = 0; i < pUptake.length; i++) {
        pUptake[i] *= scale;
      }
      totalP = maxPFromC;
    }
    if (totalN > maxNFromC && totalN > 0) {
      final scale = maxNFromC / totalN;
      for (int i = 0; i < nUptake.length; i++) {
        nUptake[i] *= scale;
      }
      totalN = maxNFromC;
    }

    return (
      totalPTransfer: totalP * colonization,
      totalNTransfer: totalN * colonization,
      pUptakeByLayer: pUptake,
      nUptakeByLayer: nUptake,
    );
  }

  /// Updates soil nutrient pools after mycorrhizal uptake (converts mg -> mg/kg)
  static SoilProfile _updateSoilNutrients(
    SoilProfile profile,
    List<double> pUptakeMg,
    List<double> nUptakeMg,
  ) {
    final updatedLayers = List<SoilLayer>.from(profile.layers);
    final double phosphateMax = ModelConfig.of('phosphateMax');
    final double ammoniumMax = ModelConfig.of('ammoniumMax');

    for (int i = 0; i < updatedLayers.length; i++) {
      if (i < pUptakeMg.length) {
        final layer = updatedLayers[i];
        final double soilMassPerM2 = math.max(
          1.0,
          layer.bulkDensity * layer.thickness,
        );
        final double deltaP = pUptakeMg[i] / soilMassPerM2;
        final double deltaN = nUptakeMg[i] / soilMassPerM2;
        final double newNh4 = (layer.ammoniumContent - deltaN).clamp(
          0.0,
          ammoniumMax,
        );
        updatedLayers[i] = layer.copyWith(
          phosphateContent: (layer.phosphateContent - deltaP).clamp(
            0.0,
            phosphateMax,
          ),
          ammoniumContent: newNh4,
          nitrogenContent: newNh4 + layer.nitrateContent,
        );
      }
    }

    return profile.copyWith(layers: updatedLayers);
  }

  /// Updates plant nutrient uptake with mycorrhizal contribution
  static Plant _updatePlantNutrients(
    Plant plant,
    double pTransfer,
    double nTransfer,
  ) {
    // Mycorrhizal P and N are added to plant's nutrient status
    // This enhances the plant's nutrient uptake calculated elsewhere
    return plant.copyWith(
      nitrogenUptake: plant.nitrogenUptake + nTransfer,
      phosphorusUptake: plant.phosphorusUptake + pTransfer,
    );
  }
}

/// State container for mycorrhizal symbiosis
class MycorrhizaState {
  /// Fraction of root length colonized by mycorrhizae [0-1]
  final double rootColonization;

  /// Total extramatrical hyphal length [m]
  final double totalHyphalLength;

  /// Hyphal density in each soil layer [m m⁻³]
  final List<double> layerHyphalDensities;

  /// Carbon transferred from plant to fungus today [g C]
  final double carbonTransferredToday;

  /// Phosphorus transferred from fungus to plant today [mg P]
  final double pTransferredToday;

  /// Nitrogen transferred from fungus to plant today [mg N]
  final double nTransferredToday;

  /// Total fungal biomass [g C]
  final double fungalBiomass;

  const MycorrhizaState({
    this.rootColonization = 0.0,
    this.totalHyphalLength = 0.0,
    this.layerHyphalDensities = const [],
    this.carbonTransferredToday = 0.0,
    this.pTransferredToday = 0.0,
    this.nTransferredToday = 0.0,
    this.fungalBiomass = 0.0,
  });

  factory MycorrhizaState.fromJson(Map<String, dynamic> json) {
    return MycorrhizaState(
      rootColonization: (json['rootColonization'] as num?)?.toDouble() ?? 0.0,
      totalHyphalLength: (json['totalHyphalLength'] as num?)?.toDouble() ?? 0.0,
      layerHyphalDensities:
          (json['layerHyphalDensities'] as List<dynamic>?)
              ?.map((e) => (e as num).toDouble())
              .toList() ??
          const [],
      carbonTransferredToday:
          (json['carbonTransferredToday'] as num?)?.toDouble() ?? 0.0,
      pTransferredToday: (json['pTransferredToday'] as num?)?.toDouble() ?? 0.0,
      nTransferredToday: (json['nTransferredToday'] as num?)?.toDouble() ?? 0.0,
      fungalBiomass: (json['fungalBiomass'] as num?)?.toDouble() ?? 0.0,
    );
  }

  Map<String, dynamic> toJson() => {
    'rootColonization': rootColonization,
    'totalHyphalLength': totalHyphalLength,
    'layerHyphalDensities': layerHyphalDensities,
    'carbonTransferredToday': carbonTransferredToday,
    'pTransferredToday': pTransferredToday,
    'nTransferredToday': nTransferredToday,
    'fungalBiomass': fungalBiomass,
  };

  MycorrhizaState copyWith({
    double? rootColonization,
    double? totalHyphalLength,
    List<double>? layerHyphalDensities,
    double? carbonTransferredToday,
    double? pTransferredToday,
    double? nTransferredToday,
    double? fungalBiomass,
  }) {
    return MycorrhizaState(
      rootColonization: rootColonization ?? this.rootColonization,
      totalHyphalLength: totalHyphalLength ?? this.totalHyphalLength,
      layerHyphalDensities: layerHyphalDensities ?? this.layerHyphalDensities,
      carbonTransferredToday:
          carbonTransferredToday ?? this.carbonTransferredToday,
      pTransferredToday: pTransferredToday ?? this.pTransferredToday,
      nTransferredToday: nTransferredToday ?? this.nTransferredToday,
      fungalBiomass: fungalBiomass ?? this.fungalBiomass,
    );
  }

  /// Creates initial state for a new simulation
  factory MycorrhizaState.initial(int numLayers) {
    return MycorrhizaState(
      layerHyphalDensities: List<double>.filled(numLayers, 0.0),
    );
  }

  /// Benefit ratio: nutrients received / carbon given
  double get benefitRatio {
    if (carbonTransferredToday <= 0) return 0.0;
    return (pTransferredToday + nTransferredToday) / carbonTransferredToday;
  }
}
