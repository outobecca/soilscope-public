import 'dart:math' as math;
import '../models/soil_layer.dart';
import '../models/soil_profile.dart';
import '../../core/periodic_table.dart';
import '../../core/biophysics_utils.dart';
import '../../core/model_config.dart';
import '../../core/simulation_constants.dart';

/// Chemistry Solver: pH dynamics, redox chemistry, and ion exchange.
///
/// Scientific basis:
/// - Nernst equation for redox potential calculations
/// - Terminal Electron Acceptor (TEA) sequence for anaerobic processes
/// - Langmuir isotherm for phosphate sorption
/// - Gapon equation for cation exchange
///
/// References:
/// - Stumm & Morgan (1996): Aquatic Chemistry
/// - Reddy & DeLaune (2008): Biogeochemistry of Wetlands
/// - Sposito (2008): The Chemistry of Soils
class ChemistrySolver {
  // ============ REDOX CONSTANTS ============
  // pe values at pH 7 (standard conditions)
  // pe = Eh(mV) / 59.2 at 25°C

  /// O2/H2O redox couple pe° (aerobic respiration)
  static double get peO2 => ModelConfig.of('chemistry.peO2');

  /// NO3-/N2 redox couple pe° (denitrification)
  static double get peNO3 => ModelConfig.of('chemistry.peNO3');

  /// MnO2/Mn2+ redox couple pe° (manganese reduction)
  static double get peMnO2 => ModelConfig.of('chemistry.peMnO2');

  /// Fe(OH)3/Fe2+ redox couple pe° (iron reduction)
  static double get peFeOH3 => ModelConfig.of('chemistry.peFeOH3'); // At pH 7

  /// SO4/H2S redox couple pe° (sulfate reduction)
  static double get peSO4 => ModelConfig.of('chemistry.peSO4');

  /// CO2/CH4 redox couple pe° (methanogenesis)
  static double get peCH4 => ModelConfig.of('chemistry.peCH4');

  // Eh thresholds (mV) for TEA transitions (Theoretical at pH 7)
  static double get ehAerobic =>
      ModelConfig.of('chemistry.ehAerobic'); // O2 dominant
  static double get ehNitrate =>
      ModelConfig.of('chemistry.ehNitrate'); // NO3- reduction starts
  static double get ehManganese =>
      ModelConfig.of('chemistry.ehManganese'); // Mn(IV) reduction starts
  static double get ehIron =>
      ModelConfig.of('chemistry.ehIron'); // Fe(III) reduction starts
  static double get ehSulfate =>
      ModelConfig.of('chemistry.ehSulfate'); // SO4 reduction starts
  static double get ehMethane =>
      ModelConfig.of('chemistry.ehMethane'); // Methanogenesis dominant

  /// Solves chemical equilibria, pH dynamics, and redox status with sub-stepping for stability
  static SoilProfile solve(SoilProfile profile, double dt) {
    final double maxSubStep = SimulationConstants.maxSubStep;
    int steps = (dt / maxSubStep).ceil().clamp(1, 100);
    double actualDt = dt / steps;

    SoilProfile currentProfile = profile;
    for (int s = 0; s < steps; s++) {
      currentProfile = _solveStep(currentProfile, actualDt);
    }
    return currentProfile;
  }

  static SoilProfile _solveStep(SoilProfile profile, double dt) {
    final updatedLayers = List<SoilLayer>.from(profile.layers);

    for (int i = 0; i < updatedLayers.length; i++) {
      updatedLayers[i] = _solveLayerChemistry(updatedLayers[i], dt);
    }

    return profile.copyWith(layers: updatedLayers);
  }

  static SoilLayer _solveLayerChemistry(SoilLayer layer, double dt) {
    // 0. Temperature Sensitivity (Q10 Rule)
    // Rate doubles every 10 degrees from base 20°C (293.15 K)
    final double q10 = BiophysicsUtils.q10Factor(layer.temperature);

    // ============ 1. REDOX CHEMISTRY (TEA Sequence) ============
    // Calculate redox potential using Nernst-based TEA ladder
    final redoxResult = _calculateRedoxState(layer, dt, q10);

    // ============ 2. PHOSPHATE DYNAMICS ============
    // P mobilization depends on redox state (Fe reduction releases P)
    final phosphateResult = _calculatePhosphateDynamics(
      layer,
      redoxResult.eh,
      redoxResult.fe2Plus,
      dt,
      q10,
    );

    // ============ 3. CATION EXCHANGE (Gapon) ============
    final cationResult = _calculateCationExchange(layer, dt, q10);

    // ============ 4. pH EMERGENCE ============
    final newPh = _calculatePH(
      layer,
      cationResult.baseSaturation,
      redoxResult.eh,
      dt,
      q10,
    );

    // ============ 5. ELECTRICAL CONDUCTIVITY ============
    final newEc = _calculateEC(layer, phosphateResult.pSol, cationResult.kSol);

    return layer.copyWith(
      redoxPotential: redoxResult.eh,
      ph: newPh,
      phosphateContent: phosphateResult.pSol,
      sorbedPhosphate: phosphateResult.pSorbed,
      potassiumContent: cationResult.kSol,
      exchangeablePotassium: cationResult.kEx,
      exchangeableAluminium: cationResult.alEx,
      ec: newEc,
      // New fields for redox-sensitive species
      // These would need to be added to SoilLayer model
    );
  }

  // ============ REDOX STATE CALCULATION ============

  /// Calculates redox potential (Eh) using a smooth Terminal Electron Acceptor
  /// sequence with kinetic relaxation (avoiding discontinuous 600 mV cliff jumps).
  /// O2 → NO3- → Mn(IV) → Fe(III) → SO4 → CO2
  ///
  /// Reference: Stumm & Morgan (1996), Reddy & DeLaune (2008)
  static ({double eh, double pe, String dominantTEA, double fe2Plus})
  _calculateRedoxState(SoilLayer layer, double dt, double q10) {
    final double o2Fraction =
        (layer.oxygenContent / BiophysicsUtils.atmO2Saturation).clamp(
          1e-6,
          1.0,
        );
    final double no3Fraction = (layer.nitrateContent / 50.0).clamp(1e-6, 1.0);
    final double afp = (layer.porosity - layer.waterContent).clamp(0.0, 1.0);
    final double waterloggingFactor = 1.0 - (afp / 0.05).clamp(0.0, 1.0);

    // 4-electron O2/H2O Nernst slope is 0.25 * log10(pO2)
    final double peAerobic = peO2 + 0.25 * math.log(o2Fraction) / math.ln10;
    final double peSuboxic = peNO3 + 0.4 * math.log(no3Fraction) / math.ln10;

    double peAnaerobic;
    String anaerobicTEA;
    if (waterloggingFactor < 0.5) {
      anaerobicTEA = 'MnO2';
      peAnaerobic = peMnO2 - 2.0 * waterloggingFactor;
    } else if (waterloggingFactor < 0.8) {
      anaerobicTEA = 'Fe(III)';
      peAnaerobic = peFeOH3 - 2.0 * (waterloggingFactor - 0.5);
    } else {
      if (layer.ec > 2.0) {
        anaerobicTEA = 'SO4';
        peAnaerobic = peSO4;
      } else {
        anaerobicTEA = 'CH4';
        peAnaerobic = peCH4;
      }
    }

    // Continuous blending across O2 and NO3 availability removes step cliffs
    final double o2Weight = ((layer.oxygenContent - 0.5) / 1.5).clamp(0.0, 1.0);
    final double no3Weight = ((layer.nitrateContent - 0.2) / 1.8).clamp(
      0.0,
      1.0,
    );
    final double pe =
        o2Weight * peAerobic +
        (1.0 - o2Weight) *
            (no3Weight * peSuboxic + (1.0 - no3Weight) * peAnaerobic);

    final String dominantTEA = o2Weight >= 0.5
        ? 'O2'
        : (no3Weight >= 0.5 ? 'NO3-' : anaerobicTEA);

    // Steady dt-invariant Fe2+ reduction index active across both Fe(III) and
    // deeper SO4/CH4 reducing regimes (where Fe(III) remains reduced).
    final double fe2Plus =
        (waterloggingFactor >= 0.5 && o2Weight < 0.5 && no3Weight < 0.5)
        ? (1.0 - o2Weight) *
              (1.0 - no3Weight) *
              ((waterloggingFactor - 0.4) / 0.6).clamp(0.0, 1.0) *
              0.5
        : 0.0;

    // Convert pe at pH 7 to target Eh (mV) with Nernst pH correction (-59.16 mV/pH)
    final double tempFactor = layer.temperature / 298.15;
    final double targetEh = ((pe - (layer.ph - 7.0)) * 59.16 * tempFactor)
        .clamp(-300.0, 750.0);

    // Kinetic redox relaxation (~1.8h time constant at 20°C) preserves drainage
    // and tillage Eh adjustments and prevents single-tick aerobic snaps.
    final double kRedox = 1.5e-4 * q10;
    final double eh =
        (layer.redoxPotential +
                (targetEh - layer.redoxPotential) *
                    (1.0 - math.exp(-kRedox * dt)))
            .clamp(-300.0, 750.0);

    return (eh: eh, pe: pe, dominantTEA: dominantTEA, fe2Plus: fe2Plus);
  }

  // ============ PHOSPHATE DYNAMICS ============

  /// Calculates phosphate sorption/desorption with redox coupling.
  /// Fe(III) reduction under anaerobic conditions releases sorbed P.
  ///
  /// Reference:
  /// - Langmuir isotherm for sorption
  /// - Reddy & DeLaune (2008) for redox-P coupling
  static ({double pSol, double pSorbed}) _calculatePhosphateDynamics(
    SoilLayer layer,
    double eh,
    double fe2Plus,
    double dt,
    double q10,
  ) {
    // pH-dependent fixation
    // Al/Fe fixation strong at low pH, Ca fixation at high pH
    final double alFeFixation = math.exp(-2.0 * (layer.ph - 4.0)).clamp(
      0.0,
      5.0,
    );
    final double caFixation = math.exp(2.0 * (layer.ph - 8.5)).clamp(0.0, 5.0);
    final double phFactor = 1.0 + alFeFixation + caFixation;

    // REDOX COUPLING: Fe(III)-P complexes dissolve under reducing conditions
    double redoxReleaseFactor = 1.0;
    double feReleasedP = 0.0;
    if (eh < ehIron) {
      final double reductionIntensity = (ehIron - eh) / (ehIron - ehSulfate);
      redoxReleaseFactor = 1.0 - 0.7 * reductionIntensity.clamp(0.0, 1.0);
      // dt-invariant equilibrium P desorption boost from Fe(III) dissolution
      feReleasedP = fe2Plus * 0.1 * 31.0; // mg/kg P
    }

    // Effective Langmuir parameters converted to bulk-soil basis via soil-to-water ratio (kg/L).
    // Calibrated so neutral agricultural soil keeps ~20-30% of labile P in solution
    // without wiping out plant-available P on Day 1.
    final double theta = layer.waterContent.clamp(0.05, 1.0);
    final double soilToWater = layer.bulkDensity / (1000.0 * theta);
    final double qMaxP = ModelConfig.of(
      'chemistry.qMaxP',
    ); // mg/kg maximum capacity
    final double kLP = 0.002 * phFactor * redoxReleaseFactor * soilToWater;
    final double kSorptionP = 1.2e-5 * q10;

    final double totalP = layer.phosphateContent + layer.sorbedPhosphate;

    // Solve Langmuir quadratic for equilibrium PSol
    final double bP = 1.0 + kLP * qMaxP - kLP * totalP;
    final double discriminantP = bP * bP + 4 * kLP * totalP;
    double targetPSol = 0.0;
    if (discriminantP >= 0 && kLP > 1e-12) {
      targetPSol = (-bP + math.sqrt(discriminantP)) / (2 * kLP);
    }

    // Add redox-released P while strictly bounding targetPSol <= totalP (mass conservation)
    targetPSol = (targetPSol + feReleasedP).clamp(0.0, totalP);

    final double deltaPSol =
        (targetPSol - layer.phosphateContent) *
        (1.0 - math.exp(-kSorptionP * dt));
    final double maxPSol = math.min(totalP, ModelConfig.of('phosphateMax'));
    final double newPSol = (layer.phosphateContent + deltaPSol).clamp(
      0.0,
      maxPSol,
    );
    final double newPSorbed = (totalP - newPSol).clamp(
      0.0,
      ModelConfig.of('sorbedPhosphateMax'),
    );

    return (pSol: newPSol, pSorbed: newPSorbed);
  }

  // ============ CATION EXCHANGE ============

  /// Calculates competitive cation exchange using simplified Gapon equation.
  /// K+/Ca2+ exchange on clay surfaces.
  ///
  /// Reference: Sposito (2008)
  static ({double kSol, double kEx, double alEx, double baseSaturation})
  _calculateCationExchange(SoilLayer layer, double dt, double q10) {
    final double kGK = ModelConfig.of(
      'chemistry.kGK',
    ); // Gapon constant for K/Ca exchange
    final double kSorptionCations = 2.0e-4 * q10;

    final double kMass = PeriodicTable.getElement('K').atomicMass;
    final double caMass = PeriodicTable.getElement('Ca').atomicMass;
    final double mgMass = PeriodicTable.getElement('Mg').atomicMass;

    final double totalK = layer.potassiumContent + layer.exchangeablePotassium;
    final double safeCec = math.max(0.1, layer.cec);

    // Convert bulk mg/kg pools into pore-water molarity (mol/L) via rho / (1000 * theta)
    final double theta = layer.waterContent.clamp(0.05, 1.0);
    final double soilToWater = layer.bulkDensity / (1000.0 * theta);
    final double solDivalentMolar =
        ((layer.solutionCalcium / caMass + layer.solutionMagnesium / mgMass) *
            soilToWater) /
        1000.0;
    final double denominator = math.sqrt(math.max(1e-6, solDivalentMolar));

    final double kSolMolar =
        ((layer.potassiumContent / kMass) * soilToWater) / 1000.0;

    // Target Potassium saturation on CEC (%)
    final double targetKExPercentage = (kGK * kSolMolar / denominator).clamp(
      0.0,
      0.25,
    );

    // targetKEx in mg/kg
    final double targetKExMgKg = targetKExPercentage * safeCec * kMass * 10.0;

    final double deltaKEx =
        (targetKExMgKg - layer.exchangeablePotassium) *
        (1.0 - math.exp(-kSorptionCations * dt));
    // Clamp newKEx <= totalK so K is strictly conserved across solution + exchange pools
    final double maxKEx = math.min(
      totalK,
      ModelConfig.of('exchangeablePotassiumMax'),
    );
    final double newKEx = (layer.exchangeablePotassium + deltaKEx).clamp(
      0.0,
      maxKEx,
    );
    final double newKSol = (totalK - newKEx).clamp(
      0.0,
      ModelConfig.of('potassiumMax'),
    );

    // Base saturation calculation
    final double exKcmol = newKEx / (kMass * 10.0);
    final double exCacmol = layer.exchangeableCalcium / (caMass * 5.0);
    final double exMgcmol = layer.exchangeableMagnesium / (mgMass * 5.0);

    final double baseSaturation = ((exKcmol + exCacmol + exMgcmol) / safeCec)
        .clamp(0.0, 1.0);

    // Exchangeable Al3+ precipitates as insoluble Al(OH)3 above pH 5.5
    // (Kamprath 1970; Sposito 2008).
    final double acidSat = 1.0 - baseSaturation;
    final double alSolubilityFactor = layer.ph >= 5.5
        ? 0.01 * math.exp(-(layer.ph - 5.5))
        : ((5.5 - layer.ph) / 1.5).clamp(0.0, 1.0);
    final double newExAl = acidSat * safeCec * 90.0 * alSolubilityFactor;

    return (
      kSol: newKSol,
      kEx: newKEx,
      alEx: newExAl,
      baseSaturation: baseSaturation,
    );
  }

  // ============ pH CALCULATION ============

  /// Calculates soil pH based on:
  /// - Base saturation (dominant control)
  /// - CO2 dissolution (carbonic acid effect)
  /// - Redox state (proton consumption/production)
  ///
  /// Reference: Sposito (2008), McBride (1994)
  static double _calculatePH(
    SoilLayer layer,
    double baseSaturation,
    double eh,
    double dt,
    double q10,
  ) {
    // Base pH from base saturation (empirical relationship)
    double targetPh = 4.0 + 3.5 * baseSaturation;

    // CO2 effect (carbonic acid)
    // High CO2 from respiration acidifies soil solution
    if (layer.co2Content > 0.01) {
      final double co2Shift =
          0.5 * math.log(layer.co2Content / 0.02) / math.ln10;
      targetPh -= co2Shift;
    }

    // Redox effect on pH
    // Fe(III) reduction consumes H+: Fe(OH)3 + 3H+ + e- → Fe2+ + 3H2O
    // This raises pH in anaerobic conditions
    if (eh < ehIron) {
      final double reductionIntensity = (ehIron - eh) / 300.0;
      targetPh += 0.5 * reductionIntensity.clamp(0.0, 1.0);
    }

    // Nitrification effect (acidifying)
    // NH4+ + 2O2 → NO3- + 2H+ + H2O
    // Only in aerobic conditions
    if (eh >= ehAerobic && layer.ammoniumContent > 5.0) {
      targetPh -= 0.1 * (layer.ammoniumContent / 50.0).clamp(0.0, 0.5);
    }

    // pH kinetics (approaches target)
    final double newPh =
        layer.ph + (targetPh - layer.ph) * (1.0 - math.exp(-2e-5 * q10 * dt));

    return newPh.clamp(3.5, 9.0);
  }

  // ============ ELECTRICAL CONDUCTIVITY ============

  /// Calculates EC from total dissolved ions.
  static double _calculateEC(SoilLayer layer, double pSol, double kSol) {
    final theta = layer.waterContent.clamp(0.01, 1.0);
    final rho = layer.bulkDensity;

    double totalMeqL = 0;

    // Anions (NO3- as N: 14.007 g/eq, H2PO4- as P: 30.974 g/eq)
    totalMeqL += (layer.nitrateContent * rho) / (14.007 * theta * 1000.0);
    totalMeqL += (pSol * rho) / (30.974 * theta * 1000.0);

    // Cations (NH4+ as N: 14.007 g/eq, K+: 39.1, Ca2+: 20.04, Mg2+: 12.15)
    totalMeqL += (layer.ammoniumContent * rho) / (14.007 * theta * 1000.0);
    totalMeqL += (kSol * rho) / (39.1 * theta * 1000.0);
    totalMeqL += (layer.solutionCalcium * rho) / (20.04 * theta * 1000.0);
    totalMeqL += (layer.solutionMagnesium * rho) / (12.15 * theta * 1000.0);

    // Add contribution from other trace elements (average eq weight ~35)
    for (final val in layer.traceElements.values) {
      totalMeqL += (val * rho) / (35.0 * theta * 1000.0);
    }

    // Base salinity factor related to clay content (intrinsic salts)
    final salinityBase = layer.clayFraction * 1.5;

    // 0.05 * (anions + cations) == 0.1 * cations
    return (totalMeqL * 0.05) + (salinityBase * 0.05);
  }
}
