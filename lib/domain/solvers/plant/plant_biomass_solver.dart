import 'dart:math' as math;
import '../../models/plant.dart';
import '../../../core/biophysics_utils.dart';
import '../../../core/simulation_constants.dart';
import '../../../core/model_config.dart';

/// Plant Biomass Solver with Farquhar-von Caemmerer-Berry (FvCB) Photosynthesis Model
///
/// Scientific basis:
/// - Farquhar et al. (1980): A biochemical model of photosynthetic CO2 assimilation
/// - von Caemmerer & Farquhar (1981): Some relationships between CO2 exchange
/// - Medlyn et al. (2002): Temperature response of parameters
///
/// The FvCB model calculates net CO2 assimilation (An) as:
/// An = min(Ac, Aj) - Rd
/// where:
/// - Ac = Rubisco-limited assimilation rate
/// - Aj = RuBP regeneration (light)-limited assimilation rate
/// - Rd = Day respiration
class PlantBiomassSolver {
  // ============ GROWTH PARAMETERS ============
  static double get phi => ModelConfig.of(
    'plantBiomass.phi',
  ); // Extensibility coefficient [MPa⁻¹ s⁻¹]
  static double get yieldThreshold => ModelConfig.of(
    'plantBiomass.yieldThreshold',
  ); // Turgor threshold for growth [MPa]
  static double get maxHeight =>
      ModelConfig.of('plantBiomass.maxHeight'); // Maximum plant height [m]
  static double get maxLai =>
      ModelConfig.of('plantBiomass.maxLai'); // Maximum LAI

  // ============ FARQUHAR MODEL PARAMETERS ============
  // Reference values at 25°C (298.15 K)

  /// Maximum carboxylation rate at 25°C [µmol CO2 m⁻² s⁻¹]
  /// Source: Typical C3 crop (Wullschleger, 1993)
  static double get vcmax25 => ModelConfig.of('plantBiomass.vcmax25');

  /// Maximum electron transport rate at 25°C [µmol e⁻ m⁻² s⁻¹]
  /// Typically Jmax/Vcmax ≈ 1.67 (Wullschleger, 1993)
  static double get jmax25 => ModelConfig.of('plantBiomass.jmax25');

  /// Day respiration at 25°C [µmol CO2 m⁻² s⁻¹]
  /// Typically ~1-2% of Vcmax
  static double get rd25 => ModelConfig.of('plantBiomass.rd25');

  /// Michaelis constant for CO2 at 25°C [µmol mol⁻¹ or µbar]
  static double get kc25 => ModelConfig.of('plantBiomass.kc25');

  /// Michaelis constant for O2 at 25°C [mmol mol⁻¹ or mbar]
  static double get ko25 => ModelConfig.of('plantBiomass.ko25');

  /// CO2 compensation point at 25°C (no Rd) [µmol mol⁻¹]
  static double get gammastar25 => ModelConfig.of('plantBiomass.gammastar25');

  /// Atmospheric O2 concentration [mmol mol⁻¹]
  static double get oi => ModelConfig.of('plantBiomass.oi');

  /// Curvature factor for light response
  static double get theta => ModelConfig.of('plantBiomass.theta');

  /// Quantum yield of electron transport [mol e⁻ mol⁻¹ photons]
  static double get alpha => ModelConfig.of('plantBiomass.alpha');

  // ============ TEMPERATURE RESPONSE PARAMETERS ============
  // Activation energies [J mol⁻¹] from Medlyn et al. (2002)
  static double get haVcmax => ModelConfig.of('plantBiomass.haVcmax');
  static double get haJmax => ModelConfig.of('plantBiomass.haJmax');
  static double get haRd => ModelConfig.of('plantBiomass.haRd');
  static double get haKc => ModelConfig.of('plantBiomass.haKc');
  static double get haKo => ModelConfig.of('plantBiomass.haKo');
  static double get haGammastar => ModelConfig.of('plantBiomass.haGammastar');

  // Deactivation parameters for Jmax (peaked response)
  static double get hdJmax =>
      ModelConfig.of('plantBiomass.hdJmax'); // [J mol⁻¹]
  static double get dsJmax =>
      ModelConfig.of('plantBiomass.dsJmax'); // [J mol⁻¹ K⁻¹]

  /// Gas constant [J mol⁻¹ K⁻¹]
  static double get gasR => ModelConfig.of('gasConstant');

  /// Reference temperature [K]
  static double get tRef => ModelConfig.of('plantBiomass.tRef');

  /// Calculates actual growth rate based on turgor, nutrients, toxicity and maturity.
  static double calculateGrowthRate(
    Plant plant,
    double turgor,
    double nStressFactor,
    double toxicityFactor,
    double co2Factor,
  ) {
    final double baseGrowthRate =
        phi * (turgor - yieldThreshold).clamp(0.0, 1.0);
    final double maturityFactor = (1.0 - plant.height / maxHeight).clamp(
      0.0,
      1.0,
    );

    return baseGrowthRate *
        nStressFactor *
        toxicityFactor *
        maturityFactor *
        co2Factor *
        5.0e-7;
  }

  /// Calculates biomass changes using Farquhar photosynthesis model.
  ///
  /// Parameters:
  /// - plant: Current plant state
  /// - actualGrowthRate: Growth limitation from turgor/nutrients
  /// - co2Concentration: Atmospheric CO2 [mol m⁻³] (0.017 ≈ 415 ppm)
  /// - tCelsius: Leaf temperature [°C]
  /// - par: Photosynthetically active radiation [µmol m⁻² s⁻¹]
  /// - stomatalConductance: gs [mol m⁻² s⁻¹]
  /// - dt: Time step [s]
  static (double total, double root) calculateBiomass(
    Plant plant,
    double actualGrowthRate,
    double co2Factor,
    double tCelsius,
    double dt, {
    double? co2Concentration, // mol/m³
    double par = 500.0, // µmol m⁻² s⁻¹ (typical daytime average)
    double? stomatalConductance,
    double nutrientStress = 1.0,
    double waterStress = 0.0,
    double toxicityFactor = 1.0,
  }) {
    final double co2 =
        co2Concentration ?? SimulationConstants.atmCO2Default; // mol/m³
    final double tK = tCelsius + 273.15;

    // Nutrient, toxicity, and non-stomatal drought scaling of biochemical capacity
    // (Flexas & Medrano 2002): severe wilting shuts down mesophyll carboxylation.
    final double clampedWaterStress = waterStress.clamp(0.0, 1.0);
    final double droughtBiochemFactor =
        (1.0 - clampedWaterStress * clampedWaterStress).clamp(0.0, 1.0);
    final double biochemCapacity =
        (nutrientStress * toxicityFactor).clamp(0.1, 1.0) *
        droughtBiochemFactor;
    final double vcmax =
        _temperatureResponseSimple(vcmax25, haVcmax, tK) * biochemCapacity;
    final double jmax =
        _temperatureResponsePeaked(jmax25, haJmax, hdJmax, dsJmax, tK) *
        biochemCapacity;
    final double rd =
        _temperatureResponseSimple(rd25, haRd, tK) *
        (0.25 + 0.75 * droughtBiochemFactor);
    final double kc = _temperatureResponseSimple(kc25, haKc, tK);
    final double ko = _temperatureResponseSimple(ko25, haKo, tK);
    final double gammastar = _temperatureResponseSimple(
      gammastar25,
      haGammastar,
      tK,
    );

    // Convert CO2 concentration to µmol mol⁻¹ (ppm); 0.017 mol/m³ at STP ≈ 415 ppm
    final double ca = co2 * 1000000.0 / 41.0;

    // Couple internal CO2 (Ci) to current-step stomatal conductance gs [mol H2O m⁻² s⁻¹].
    // Cuticular water conductance (~0.015-0.02 mol/m²/s) does not admit CO2, so
    // wilted leaves with closed stomata have zero stomatal CO2 uptake.
    final double gs = (stomatalConductance ?? plant.stomatalConductance).clamp(
      0.0,
      1.0,
    );
    final double gsCo2 = clampedWaterStress >= 0.95
        ? 0.0
        : math.max(0.0, gs - 0.015 * clampedWaterStress);
    final double gsNorm = (gsCo2 / 0.4).clamp(0.0, 1.0);
    final double ciCaRatio = 0.25 + 0.55 * math.pow(gsNorm, 0.45);
    final double ci = ca * ciCaRatio;

    // Rubisco-limited (Ac) and RuBP-regeneration-limited (Aj) assimilation
    final double ac = vcmax * (ci - gammastar) / (ci + kc * (1.0 + oi / ko));
    final double j = _calculateJ(par, jmax);
    final double aj = j * (ci - gammastar) / (4.0 * ci + 8.0 * gammastar);

    // Biochemical daytime net assimilation (FvCB). Nighttime tissue respiration
    // is handled solely by maintenanceResp below to avoid double-counting dark Rd.
    final double anBiochem = par > 1.0 ? math.min(ac, aj) - rd : 0.0;
    final double diffusiveLimit = (gsCo2 / 1.6) * math.max(0.0, ca - ci);
    final double anLeaf = anBiochem > 0.0
        ? math.min(anBiochem, diffusiveLimit)
        : anBiochem;

    // Beer-Lambert sunlit effective LAI accounts for canopy self-shading (k = 0.5)
    final double effectiveLai = (1.0 - math.exp(-0.5 * plant.lai)) / 0.5;

    // Convert An [µmol CO2 m⁻² s⁻¹] to dry matter [mg]:
    // 1 µmol CO2 = 12e-3 mg C; ~45% C in dry matter -> 2.2 mg dry matter / mg C
    final double assimilationRate = anLeaf.clamp(-10.0, 50.0);
    final double carbonGain =
        assimilationRate * 12e-3 * 2.2 * effectiveLai * dt;

    // Maintenance respiration (Q10 = 2, ref 20°C = 293.15 K)
    final double q10Resp = BiophysicsUtils.q10Factor(tK);
    final double maintenanceResp =
        plant.totalBiomass *
        ModelConfig.of('maintenanceRespirationFraction') *
        (dt / 86400.0) *
        q10Resp;

    // Net biomass change
    final double netGain = carbonGain - maintenanceResp;

    // Partition to roots vs shoots (root fraction increases under water/nutrient stress)
    final double combinedStress = math
        .max(waterStress, 1.0 - nutrientStress)
        .clamp(0.0, 1.0);
    final double rootAllocation = 0.25 + 0.20 * combinedStress; // 25-45% to roots

    final double newTotalBiomass = (plant.totalBiomass + netGain).clamp(
      10.0,
      1e9,
    );
    final double newRootBiomass = (plant.rootBiomass + netGain * rootAllocation)
        .clamp(5.0, newTotalBiomass * 0.8);

    return (newTotalBiomass, newRootBiomass);
  }

  /// Arrhenius temperature response (simple form without deactivation)
  /// f(T) = f(25) * exp(Ha * (T - Tref) / (Tref * R * T))
  static double _temperatureResponseSimple(
    double param25,
    double ha,
    double tK,
  ) {
    final double exponent = ha * (tK - tRef) / (tRef * gasR * tK);
    return param25 * math.exp(exponent);
  }

  /// Peaked temperature response (with high-temperature deactivation)
  /// Used for Jmax which decreases at very high temperatures
  static double _temperatureResponsePeaked(
    double param25,
    double ha,
    double hd,
    double ds,
    double tK,
  ) {
    final double numerator = ha * (tK - tRef) / (tRef * gasR * tK);
    final double denominator1 =
        1.0 + math.exp((ds * tRef - hd) / (gasR * tRef));
    final double denominator2 = 1.0 + math.exp((ds * tK - hd) / (gasR * tK));

    return param25 * math.exp(numerator) * denominator1 / denominator2;
  }

  /// Calculate electron transport rate using non-rectangular hyperbola
  /// θ*J² - (αI + Jmax)*J + α*I*Jmax = 0
  static double _calculateJ(double par, double jmax) {
    // Absorbed PAR (assuming 85% absorptance)
    final double i = par * 0.85;

    // Coefficients of quadratic: θ*J² - (αI + Jmax)*J + α*I*Jmax = 0
    final double a = theta;
    final double b = -(alpha * i + jmax);
    final double c = alpha * i * jmax;

    // Solve quadratic (take smaller root)
    final double discriminant = b * b - 4.0 * a * c;
    if (discriminant < 0) return jmax * 0.5; // Fallback

    final double j = (-b - math.sqrt(discriminant)) / (2.0 * a);
    return j.clamp(0.0, jmax);
  }
}
