import 'package:freezed_annotation/freezed_annotation.dart';

part 'soil_layer.freezed.dart';
part 'soil_layer.g.dart';

@Freezed(fromJson: true, toJson: true)
abstract class SoilLayer with _$SoilLayer {
  const factory SoilLayer({
    required String id,
    required double depth, // m
    required double thickness, // m
    // Physical properties
    required double kSat, // Hydraulic conductivity (m/s)
    required double porosity, // (0.0 - 1.0) - also thetaS
    required double thetaR, // Residual water content
    required double vgAlpha, // van Genuchten alpha (1/m)
    required double vgN, // van Genuchten n
    @Default(0.5) double vgL, // Tortuosity parameter
    required double bulkDensity, // (kg/m^3)
    required double waterContent, // (m^3/m^3)
    @Default(0.0) double previousWaterContent,
    @Default(0.0) double verticalFlux, // m/s (Net flux within layer)
    required double temperature, // K
    required double heatCapacity, // J/(m^3*K) (volumetric heat capacity Cv)
    // Chemical properties
    required double ph,
    required double ec, // Electrical conductivity (dS/m)
    required double redoxPotential, // Eh (mV)
    required double nitrateContent, // mg/kg
    required double ammoniumContent, // mg/kg
    required double phosphateContent, // mg/kg (solution pool)
    @Default(0.0) double sorbedPhosphate, // mg/kg (solid pool)
    @Default(5.0) double potassiumContent, // mg/kg (solution pool)
    @Default(50.0) double exchangeablePotassium, // mg/kg
    @Default(100.0) double solutionCalcium, // mg/kg
    @Default(1000.0) double exchangeableCalcium, // mg/kg
    @Default(20.0) double solutionMagnesium, // mg/kg
    @Default(200.0) double exchangeableMagnesium, // mg/kg
    @Default(5.0) double exchangeableAluminium, // mg/kg
    @Default(10.0) double cec, // cmol(+)/kg
    @Default(0.2) double clayFraction, // (0.0 - 1.0)
    @Default(0.4) double sandFraction, // (0.0 - 1.0)
    @Default(0.4) double siltFraction, // (0.0 - 1.0)
    @Default(0.0) double effectiveMacroPorosity, // (0.0 - 1.0)
    @Default(0.5) double aggregateStability, // (0.0 - 1.0)
    @Default(8.5) double oxygenContent, // mol/m^3 (approx 21% air at 20C)
    @Default(0.02) double co2Content, // mol/m^3 (approx 400 ppm)
    @Default(0.0) double methaneContent, // mol/m^3
    @Default(0.0) double nitrousOxideContent, // mol/m^3
    @Default(1.0) double thermalConductivity, // W/m*K
    // Biological properties
    required double microbialBiomass, // mg C/kg soil
    required double epsContent, // Extracellular Polymeric Substances
    required double fungalHyphaeDensity,
    required double necromass, // Stabilized organic matter (MAOM)
    // Carbon/Nutrients
    required double organicCarbon,
    required double particulateOrganicMatter, // Labile (POM) (kg/m^3)
    required double mineralAssociatedOrganicMatter, // Stable (MAOM) (kg/m^3)
    // Cultivation / Tillage
    @Default(false) bool isCultivated,
    @Default(0.0) double cultivationDisturbance, // 0.0 to 1.0 (1.0 = fully disturbed)
    @Default(0.0) double labileCarbon, // Alias/Specific pool for POM
    @Default(0.0) double stableCarbon, // Alias/Specific pool for MAOM
    @Default(100.0) double organicNitrogen, // mg/kg (POM-N pool)
    @Default(10.0) double microbialNitrogen, // mg/kg (Mic-N pool)
    @Default(50.0) double maomNitrogen, // mg/kg (MAOM-N pool)
    required double nitrogenContent,
    @Default('') String name,
    @Default('') String description,
    @Default(0xFF795548) int colorValue,
    
    // === NEW DIAGNOSTIC FLUXES ===
    @Default(0.0) double nitrificationRate, // mg/kg/s
    @Default(0.0) double denitrificationRate, // mg/kg/s
    
    @Default({}) Map<String, double> traceElements,

    // === HOTSPOTS (Rhizosphere / Decomposition) ===
    @Default([]) List<RhizosphereHotspot> hotspots,
  }) = _SoilLayer;

  const SoilLayer._();

  factory SoilLayer.fromJson(Map<String, dynamic> json) =>
      _$SoilLayerFromJson(json);

  double get aluminumLevel {
    // Al solubility increases exponentially below pH 5.5
    if (ph >= 5.5) return 0.0;
    return (5.5 - ph) * 2.0; // Simplified scale
  }

  double get cnRatio {
    // Total C in kg/m^3 converted to mg C/kg to match Nitrogen pools (mg N/kg).
    final double totalC = organicCarbon;
    final double tocMgKg = (totalC * 1e6) / bulkDensity;
    final double totalN =
        nitrateContent +
        ammoniumContent +
        organicNitrogen +
        microbialNitrogen +
        maomNitrogen;

    if (totalN <= 0) return 50.0;

    final double calculatedRatio = tocMgKg / totalN;
    return calculatedRatio.clamp(5.0, 50.0);
  }

  double get calculatedEC {
    // Electrical Conductivity (EC) approximation (dS/m).
    // EC ≈ 0.05 * Σ(|z_i| * C_i) over both anions and cations in meq/L
    // (equivalent to 0.1 * Σ cations).
    // Elemental N/P contents are stored as mg N/kg and mg P/kg.
    final theta = waterContent.clamp(0.01, 1.0);
    final rho = bulkDensity;

    double totalMeqL = 0;

    // Anions (NO3- as N: 14.007 g/eq, H2PO4- as P: 30.974 g/eq)
    totalMeqL += (nitrateContent * rho) / (14.007 * theta * 1000.0);
    totalMeqL += (phosphateContent * rho) / (30.974 * theta * 1000.0);

    // Cations (NH4+ as N: 14.007 g/eq, K+: 39.1, Ca2+: 20.04, Mg2+: 12.15)
    totalMeqL += (ammoniumContent * rho) / (14.007 * theta * 1000.0);
    totalMeqL += (potassiumContent * rho) / (39.1 * theta * 1000.0);
    totalMeqL += (solutionCalcium * rho) / (20.04 * theta * 1000.0);
    totalMeqL += (solutionMagnesium * rho) / (12.15 * theta * 1000.0);

    // Add contribution from other trace elements (average eq weight ~35)
    for (final val in traceElements.values) {
      totalMeqL += (val * rho) / (35.0 * theta * 1000.0);
    }

    // Base salinity factor related to clay content (intrinsic salts)
    final salinityBase = clayFraction * 1.5;

    return (totalMeqL * 0.05) + (salinityBase * 0.05);
  }

  double get organicMatterContent {
    // Standard conversion: OM = SOC * 1.724 (Van Bemmelen factor)
    // SOC is organicCarbon in kg/m3. 
    // Usually expressed as fraction or percentage. 
    // Let's return the fraction (0.0 to 1.0) for normalization.
    return (organicCarbon / bulkDensity) * 1.724;
  }

  double get microbialActivity {
    // Based on user prompt: (oxygen * phScale) - (aluminumLevel * 0.5)
    final phScale = (ph - 4.0).clamp(0.0, 3.0) / 3.0; // 0 at pH 4, 1 at pH 7
    final activity = (oxygenContent * phScale) - (aluminumLevel * 0.5);
    return activity.clamp(0.0, double.infinity);
  }

  /// Physical resistance a root tip experiences when extending through this
  /// layer, normalized to 0..1.
  ///
  /// Bulk density is the dominant term; loss of pore space adds resistance
  /// because roots cannot follow the same continuous pore network. This is a
  /// visual/growth impedance, not a replacement for the hydraulic conductivity
  /// already used by the water solver.
  double get rootPenetrationResistance {
    final densityTerm = ((bulkDensity - 1300.0) / 450.0).clamp(0.0, 1.0);
    final poreTerm = ((0.45 - porosity) / 0.17).clamp(0.0, 1.0);
    return (densityTerm * 0.60 + poreTerm * 0.40).clamp(0.0, 1.0);
  }

  /// Multiplier applied to root extension/branching in this layer.
  double get rootGrowthFactor =>
      (1.0 - rootPenetrationResistance * 0.65).clamp(0.25, 1.0);

  /// Reconciles redundant carbon and mineral-nitrogen alias fields so
  /// scenarios, saves, and edits never lose POM/MAOM or carry stale totals.
  SoilLayer withSyncedPools() {
    final double pom = particulateOrganicMatter > 0.0
        ? particulateOrganicMatter
        : labileCarbon;
    final double maom = mineralAssociatedOrganicMatter > 0.0
        ? mineralAssociatedOrganicMatter
        : stableCarbon;
    final double clampedPorosity = porosity.clamp(0.15, 0.75);
    final double clampedThetaR = thetaR.clamp(
      0.0,
      (clampedPorosity - 0.01).clamp(0.0, 0.4),
    );
    final double clampedWater = waterContent.clamp(
      clampedThetaR,
      clampedPorosity,
    );
    final updated = copyWith(
      porosity: clampedPorosity,
      thetaR: clampedThetaR,
      waterContent: clampedWater,
      particulateOrganicMatter: pom,
      labileCarbon: pom,
      mineralAssociatedOrganicMatter: maom,
      stableCarbon: maom,
      organicCarbon: pom + maom,
      nitrogenContent: nitrateContent + ammoniumContent,
    );
    return updated.copyWith(ec: updated.calculatedEC);
  }
}

@Freezed(fromJson: true, toJson: true)
abstract class RhizosphereHotspot with _$RhizosphereHotspot {
  const factory RhizosphereHotspot({
    required String id,
    required double x, // Relative 0..1 in layer width
    required double z, // Relative 0..1 in layer thickness
    required double intensity, // 0..1 (Metabolic activity)
    @Default(0.05) double radius, // m
    @Default(0.0) double age, // s
    @Default(HotspotType.rhizosphere) HotspotType type,
  }) = _RhizosphereHotspot;

  factory RhizosphereHotspot.fromJson(Map<String, dynamic> json) =>
      _$RhizosphereHotspotFromJson(json);
}

enum HotspotType {
  rhizosphere,
  decomposition,
  fungalHub
}
