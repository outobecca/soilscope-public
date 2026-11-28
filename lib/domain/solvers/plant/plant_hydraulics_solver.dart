import 'dart:math' as math;
import '../../models/plant.dart';
import '../../models/soil_profile.dart';
import '../../../core/biophysics_utils.dart';
import '../../../core/model_config.dart';

/// Logic for plant water relations: VPD, transpiration, turgor pressure, and SPAC coupling.
///
/// Scientific basis:
/// - Jarvis (2011): Compensatory water uptake and stress functions
/// - Tardieu & Simonneau (1998): ABA-mediated stomatal response
/// - Sperry et al. (2017): Hydraulic limitation and plant water transport
class PlantHydraulicsSolver {
  // ============ PHYSICAL CONSTANTS ============

  /// Maximum stomatal conductance [mol H2O m⁻² s⁻¹]
  /// Source: Typical C3 crop value (Medlyn et al., 2011)
  static double get gsMax => ModelConfig.of('plantHydraulics.gsMax');

  /// Maximum transpiration rate [m³ H2O m⁻² leaf s⁻¹]
  static double get maxTranspirationRate =>
      ModelConfig.of('plantHydraulics.maxTranspirationRate');

  /// Osmotic potential at full turgor [MPa]
  /// Source: Typical crop mesophyll (Hsiao, 1973)
  static double get psiOsmotic => ModelConfig.of('plantHydraulics.psiOsmotic');

  /// Root hydraulic conductance per unit root length [m³ MPa⁻¹ m⁻¹ s⁻¹]
  /// Source: Steudle (2000) - root radial conductivity
  static double get rootLp => ModelConfig.of('plantHydraulics.rootLp');

  /// Stem xylem conductance [m³ MPa⁻¹ s⁻¹]
  /// Source: Typical herbaceous plant
  static double get xylemKs => ModelConfig.of('plantHydraulics.xylemKs');

  /// Plant water capacitance [m³ MPa⁻¹]
  /// Source: Nobel (2009) - tissue elasticity
  static double get plantCapacitance =>
      ModelConfig.of('plantHydraulics.plantCapacitance');

  /// Critical leaf water potential for stomatal closure [MPa]
  /// Source: Tardieu & Simonneau (1998)
  static double get psiLeafCrit =>
      ModelConfig.of('plantHydraulics.psiLeafCrit');

  /// Leaf water potential at 50% stomatal closure [MPa]
  static double get psi50 => ModelConfig.of('plantHydraulics.psi50');

  /// Sensitivity parameter for stomatal response to VPD [kPa⁻¹]
  /// Source: Medlyn et al. (2011) optimal stomatal model
  static double get vpdSensitivity =>
      ModelConfig.of('plantHydraulics.vpdSensitivity');

  // ============ CORE CALCULATIONS ============

  /// Calculates Vapor Pressure Deficit (VPD) based on air temperature.
  /// Uses Tetens equation for saturation vapor pressure.
  ///
  /// Reference: Tetens (1930), Murray (1967)
  static double calculateVPD(
    double airTemperature, {
    double relativeHumidity = 0.5,
  }) {
    final double tCelsius = airTemperature - 273.15;
    // Tetens equation via centralized BiophysicsUtils (DRY)
    final double eSat = BiophysicsUtils.getSaturationVaporPressureCelsius(
      tCelsius,
    );
    return eSat * (1.0 - relativeHumidity);
  }

  /// Calculates potential transpiration based on LAI and VPD.
  /// This represents atmospheric demand without soil water limitation.
  static double calculatePotentialTranspiration(Plant plant, double vpd) {
    return maxTranspirationRate * plant.lai * (vpd / 1.0).clamp(0.1, 5.0);
  }

  /// Calculates soil water potential for a single layer using van Genuchten model.
  ///
  /// Reference: van Genuchten (1980)
  /// Returns ψ in MPa (negative values indicate drier soil)
  static double calculateLayerPsi(
    double waterContent,
    double thetaR,
    double porosity,
    double vgAlpha,
    double vgN, {
    double? previousWaterContent,
  }) {
    // BiophysicsUtils.thetaToPsi returns pressure head ψ [m] when α is in [1/m]
    // (as in SoilLayer.vgAlpha and BiophysicsUtils.getVGParams).
    final double psiHeadM = BiophysicsUtils.thetaToPsi(
      waterContent,
      thetaR,
      porosity,
      vgAlpha,
      vgN,
      previousTheta: previousWaterContent,
    );

    // Convert pressure head [m H2O] to water potential [MPa].
    // ψ(MPa) = ρ g h / 1e6, with ρ≈1000 kg/m³ and g≈9.80665 m/s².
    const double mH2OToMPa = 1000.0 * 9.80665 / 1e6; // 0.00980665 MPa per m
    return (psiHeadM * mH2OToMPa).clamp(-10.0, 0.0);
  }

  /// Calculates average soil water potential weighted by root density.
  /// Implements compensatory uptake: roots in wetter zones compensate for dry zones.
  ///
  /// Reference: Jarvis (2011) - Simple physics-based models of compensatory plant water uptake
  static double calculateAverageSoilPsi(
    SoilProfile profile,
    List<double> layerWeights,
    double totalRootWeight,
  ) {
    if (totalRootWeight <= 0) return -1.5;

    double sumPsi = 0.0;
    double sumWeight = 0.0;

    for (int i = 0; i < profile.layers.length; i++) {
      if (layerWeights[i] > 0) {
        final l = profile.layers[i];
        // Match HydrologySolver macro-porosity van Genuchten adjustments
        final double adjAlpha =
            l.vgAlpha * (1.0 + l.effectiveMacroPorosity * 2.0);
        final double adjN = (l.vgN * (1.0 - l.effectiveMacroPorosity * 0.2))
            .clamp(1.05, 10.0);
        // Use van Genuchten for accurate ψ calculation
        final psi = calculateLayerPsi(
          l.waterContent,
          l.thetaR,
          l.porosity,
          adjAlpha,
          adjN,
          previousWaterContent: l.previousWaterContent,
        );

        // Compensatory weighting: wetter layers contribute more
        // f_comp = exp(-ψ/ψ_ref) where ψ_ref = -0.5 MPa
        final double compensatoryFactor = math.exp(psi / 0.5);
        final double effectiveWeight = layerWeights[i] * compensatoryFactor;

        sumPsi += psi * effectiveWeight;
        sumWeight += effectiveWeight;
      }
    }

    return sumWeight > 0 ? sumPsi / sumWeight : -1.5;
  }

  /// Feddes-style aeration/hypoxia reduction factor [0.05, 1.0].
  /// Waterlogged layers with low air-filled porosity (< 5%) or depleted O2
  /// (< 25% saturation) reduce root hydraulic conductivity and stomatal opening.
  static double calculateHypoxiaFactor(
    SoilProfile profile,
    List<double> layerWeights,
    double totalRootWeight,
  ) {
    if (totalRootWeight <= 0 || profile.layers.isEmpty) return 1.0;

    double weightedAeration = 0.0;
    for (int i = 0; i < profile.layers.length; i++) {
      if (layerWeights[i] <= 0) continue;
      final l = profile.layers[i];
      final double afp = (l.porosity - l.waterContent).clamp(0.0, 1.0);
      final double o2Frac = (l.oxygenContent / BiophysicsUtils.atmO2Saturation)
          .clamp(0.0, 1.0);
      final double afpFactor = (afp / 0.05).clamp(0.05, 1.0);
      final double o2Factor = (o2Frac / 0.25).clamp(0.05, 1.0);
      final double layerAeration = math.min(afpFactor, o2Factor);
      weightedAeration += (layerWeights[i] / totalRootWeight) * layerAeration;
    }
    return weightedAeration.clamp(0.05, 1.0);
  }

  /// Stomatal light response factor [0.05, 1.0] based on PAR [µmol m⁻² s⁻¹].
  /// Closes stomata to cuticular baseline (0.05) in darkness.
  static double calculateLightStomatalFactor(double? par) {
    if (par == null) return 1.0;
    if (par <= 0.0) return 0.05;
    return (0.05 + 0.95 * (par / (par + 150.0))).clamp(0.05, 1.0);
  }

  /// Calculates stomatal conductance reduction due to leaf water potential.
  /// Implements a sigmoidal response function.
  ///
  /// Reference: Tardieu & Simonneau (1998) - Stomatal control by ABA
  /// Returns factor [0, 1] where 1 = fully open, 0 = fully closed
  static double calculateStomatalStressFactor(double psiLeaf) {
    if (psiLeaf >= 0) return 1.0;
    if (psiLeaf <= psiLeafCrit) return 0.05; // Minimum conductance (cuticular)

    // Sigmoidal response: f = 1 / (1 + (ψ/ψ₅₀)^n)
    // n = 3 gives reasonable steepness
    final double ratio = psiLeaf / psi50;
    return 1.0 / (1.0 + math.pow(ratio.abs(), 3.0));
  }

  /// Calculates stomatal conductance reduction due to VPD (feedforward response).
  /// High VPD causes partial stomatal closure to prevent excessive water loss.
  ///
  /// Reference: Medlyn et al. (2011) - Optimal stomatal model
  /// Returns factor [0.2, 1.0]
  static double calculateVPDStressFactor(double vpd) {
    // f_vpd = 1 / (1 + vpd * sensitivity)
    // Ensures minimum conductance at very high VPD
    return (1.0 / (1.0 + vpd * vpdSensitivity)).clamp(0.2, 1.0);
  }

  /// Calculates actual transpiration considering soil water stress and VPD.
  /// This is the key SPAC integration function.
  ///
  /// T_actual = T_potential × f_stomatal(ψ_leaf) × f_vpd(VPD)
  ///
  /// Reference:
  /// - Jarvis (2011): Compensatory uptake
  /// - Sperry et al. (2017): Hydraulic limitation
  static ({double transpiration, double psiLeaf, double gs})
  calculateActualTranspiration(
    Plant plant,
    SoilProfile profile,
    List<double> layerWeights,
    double totalRootWeight,
    double vpd,
    double previousPsiLeaf,
    double dt, {
    double? par,
  }) {
    // 1. Calculate soil-root interface potential and aeration stress
    final double psiSoil = calculateAverageSoilPsi(
      profile,
      layerWeights,
      totalRootWeight,
    );
    final double hypoxiaFactor = calculateHypoxiaFactor(
      profile,
      layerWeights,
      totalRootWeight,
    );
    final double fVPD = calculateVPDStressFactor(vpd);
    final double fLight = calculateLightStomatalFactor(par);

    // 2. Calculate potential transpiration (atmospheric demand)
    final double potentialTrans = calculatePotentialTranspiration(plant, vpd);

    // 3. Root + stem series hydraulic conductance (reduced under hypoxia)
    final double effectiveRootConductance =
        rootLp * (plant.rootBiomass / 1000.0).clamp(0.01, 100.0) * hypoxiaFactor;
    final double totalConductance =
        (effectiveRootConductance * xylemKs) /
        (effectiveRootConductance + xylemKs + 1e-12);

    // 4. Solve steady-state SPAC balance via monotone bisection:
    //    T_supply(ψ) = K_total * (ψ_soil - ψ)   [strictly decreasing in ψ]
    //    T_demand(ψ) = T_pot * f_stom(ψ) * f_vpd * f_light * f_hypoxia  [non-decreasing in ψ]
    final double demandCoeff =
        potentialTrans * fVPD * fLight * (0.2 + 0.8 * hypoxiaFactor);

    double psiHigh = psiSoil;
    double psiLow = math.min(psiSoil - 0.01, -5.0);
    double targetPsiLeaf = psiHigh;

    if (demandCoeff > 1e-18 && totalConductance > 1e-18) {
      for (int iter = 0; iter < 24; iter++) {
        final double mid = 0.5 * (psiLow + psiHigh);
        final double supply = totalConductance * (psiSoil - mid);
        final double demand = demandCoeff * calculateStomatalStressFactor(mid);
        if (supply > demand) {
          psiLow = mid;
        } else {
          psiHigh = mid;
        }
      }
      targetPsiLeaf = 0.5 * (psiLow + psiHigh);
    }

    // 5. Apply tissue capacitance relaxation (time lag τ = C / K)
    // Preserve capacitance lag during drying while preventing reverse xylem flow
    // (finalPsiLeaf <= psiSoil).
    final double timeConstant =
        plantCapacitance / (effectiveRootConductance + 1e-12);
    final double relaxationFactor = 1.0 - math.exp(-dt / (timeConstant + 1.0));
    final double startPsi = previousPsiLeaf.clamp(-10.0, 0.0);
    final double finalPsiLeaf =
        (startPsi + (targetPsiLeaf - startPsi) * relaxationFactor).clamp(
          -10.0,
          psiSoil,
        );

    // 6. Final stomatal conductance & actual transpiration at finalPsiLeaf
    final double fStomatalFinal = calculateStomatalStressFactor(finalPsiLeaf);
    final double gsFinal =
        gsMax * fStomatalFinal * fVPD * fLight * (0.2 + 0.8 * hypoxiaFactor);

    final double transSupplyFinal =
        totalConductance * (psiSoil - finalPsiLeaf).clamp(0.0, 10.0);
    final double transDemandFinal = demandCoeff * fStomatalFinal;
    final double actualTransFinal = math.min(
      transDemandFinal,
      transSupplyFinal,
    );

    return (
      transpiration: actualTransFinal,
      psiLeaf: finalPsiLeaf,
      gs: gsFinal,
    );
  }

  /// Calculates turgor pressure based on leaf and osmotic potentials.
  /// Turgor = ψ_pressure = ψ_leaf - ψ_osmotic
  ///
  /// Reference: Hsiao (1973) - Plant responses to water stress
  static double calculateTurgor(double psiLeaf) {
    // Turgor pressure P = ψ_total - ψ_osmotic
    // When ψ_total approaches ψ_osmotic, turgor → 0 (wilting point)
    return (psiLeaf - psiOsmotic).clamp(0.0, 1.2);
  }

  /// Calculates water stress index [0-1] where 0 = no stress, 1 = severe stress.
  /// Useful for UI visualization and plant growth reduction.
  static double calculateWaterStressIndex(double psiLeaf) {
    if (psiLeaf >= -0.3) return 0.0; // No stress
    if (psiLeaf <= psiLeafCrit) return 1.0; // Maximum stress

    // Linear interpolation between thresholds
    return ((-0.3 - psiLeaf) / (-0.3 - psiLeafCrit)).clamp(0.0, 1.0);
  }

  /// Calculates relative water content (RWC) from leaf water potential.
  /// Useful for visualization of plant water status.
  ///
  /// Reference: Pressure-volume curve relationships
  static double calculateRWC(double psiLeaf) {
    // Simplified P-V relationship: RWC ≈ 1 - |ψ_leaf| × 0.3
    // At ψ = 0: RWC = 1.0 (fully turgid)
    // At ψ = -1.5: RWC ≈ 0.55 (wilting)
    return (1.0 + psiLeaf * 0.3).clamp(0.3, 1.0);
  }
}
