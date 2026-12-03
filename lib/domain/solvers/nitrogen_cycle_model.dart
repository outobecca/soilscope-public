import 'dart:math' as math;
import '../models/soil_layer.dart';
import '../../core/biophysics_utils.dart';
import '../../core/model_config.dart';
import 'chemistry_solver.dart';

class NitrogenCycleModel {
  /// Optimal C/N ratio for soil microbes
  static double get microbialTargetCN =>
      ModelConfig.of('nitrogenCycle.microbialTargetCN');

  /// Carbon Use Efficiency (CUE) - fraction of assimilated C that goes to biomass
  static double get cue => ModelConfig.of('nitrogenCycle.cue');

  /// Runs one time step of the nitrogen cycle.
  /// Based on Schimel & Bennett (2004) and DNDC anaerobic rules.
  static SoilLayer tick(double dt, SoilLayer layer) {
    // Current Pools (mg/kg)
    double pomN = layer.organicNitrogen;
    double micN = layer.microbialNitrogen;
    double nh4 = layer.ammoniumContent;
    double no3 = layer.nitrateContent;

    // Convert labile carbon [kg C/m³] to [mg C/kg soil] for stoichiometric matching.
    final double rho = math.max(1.0, layer.bulkDensity);
    final double pomStart = layer.particulateOrganicMatter > 0.0
        ? layer.particulateOrganicMatter
        : layer.labileCarbon;
    final double labileCMgKg = (pomStart * 1e6) / rho;

    // Environmental Factors
    final double fTemp = BiophysicsUtils.q10Factor(layer.temperature);
    final double airFilledPorosity = (layer.porosity - layer.waterContent)
        .clamp(0.0, 1.0);
    final double fWaterAerobic = airFilledPorosity > 0.05
        ? 1.0
        : (airFilledPorosity / 0.05);
    final double fWaterAnaerobic = 1.0 - fWaterAerobic;
    final double fO2 = (layer.oxygenContent / BiophysicsUtils.atmO2Saturation)
        .clamp(0.0, 1.0);

    // --- A. DEPOLYMERIZATION & MINERALIZATION ---
    // Handled exclusively by MicrobialEnzymesSolver to prevent double-counting.

    // --- B. IMMOBILIZATION (C/N above the configured threshold) ---
    double nImmobilized = 0.0;
    double nh4Imm = 0.0;
    double no3Imm = 0.0;
    if (layer.cnRatio > ModelConfig.of('immobilizationCnThreshold')) {
      // Microbes scavenge mineral N when labile carbon is abundant but N is scarce,
      // bounded by both labile-C N demand and stoichiometric biomass N capacity
      // (microbial C:N cannot collapse below ~60% of microbialTargetCN).
      final double kImm = ModelConfig.of('nitrogenCycle.kImm');
      final double carbonDemandN = (labileCMgKg * cue) / microbialTargetCN;
      final double biomassCapacityN =
          (layer.microbialBiomass / math.max(1.0, microbialTargetCN)) * 1.5;
      final double targetN = math
          .min(carbonDemandN, biomassCapacityN)
          .clamp(0.0, 500.0);
      if (micN < targetN) {
        nImmobilized = (kImm * (targetN - micN) * fTemp * dt).clamp(
          0.0,
          (nh4 + no3) * 0.5,
        );
        if (nImmobilized > 0) {
          final double totalN = nh4 + no3 + 1e-10;
          nh4Imm = nImmobilized * (nh4 / totalN);
          no3Imm = nImmobilized * (no3 / totalN);
        }
      }
    }

    // --- C. NITRIFICATION (NH4 -> NO3) ---
    final double kNit = ModelConfig.of('nitrogenCycle.kNit');
    final double fPhNit = math.exp(-0.5 * math.pow(layer.ph - 7.5, 2.0));
    // Nitrification is strictly aerobic: suppressed by low O2 AND low Redox
    final double ehAerobic = ChemistrySolver.ehAerobic;
    final double fRedoxNit = (layer.redoxPotential >= ehAerobic)
        ? 1.0
        : ((layer.redoxPotential - 100.0) / math.max(1.0, ehAerobic - 100.0))
              .clamp(0.0, 1.0);
    final double nitRateCoeff = kNit * fTemp * fPhNit * fO2 * fRedoxNit;
    final double nh4Available = math.max(0.0, nh4 - nh4Imm);
    final double nNitrified =
        nh4Available * (1.0 - math.exp(-nitRateCoeff * dt));
    final double nitFlux = dt > 0 ? nNitrified / dt : 0.0; // mg N / kg / s

    // --- D. DENITRIFICATION (NO3 -> N2O / N2) ---
    // Triggered by low Redox/Hypoxia (DNDC logic, critical Eh ~250 mV)
    final double kDenit = ModelConfig.of('nitrogenCycle.kDenit');
    final double ehNitrate = ChemistrySolver.ehNitrate;
    final double fEhDenit = layer.redoxPotential < ehNitrate
        ? 1.0
        : math.exp(-0.015 * (layer.redoxPotential - ehNitrate));

    // Coupling to labile carbon [mg C/kg] as electron donor
    final double fCDenit = (labileCMgKg / (50.0 + labileCMgKg)).clamp(0.1, 1.0);

    // Denitrification activates when suboxic (either low Eh or low AFP)
    final double fSuboxic = math.max(
      fWaterAnaerobic,
      (1.0 - fO2 * 1.5).clamp(0.0, 1.0),
    );
    final double denitRateCoeff = kDenit * fTemp * fSuboxic * fEhDenit * fCDenit;
    final double no3Available = math.max(0.0, no3 - no3Imm + nNitrified);
    final double nDenitrified =
        no3Available * (1.0 - math.exp(-denitRateCoeff * dt));
    final double denitFlux = dt > 0 ? nDenitrified / dt : 0.0; // mg N / kg / s

    // Stoichiometry: 1 mg NO3-N reduced oxidizes ~0.8 mg Labile C
    // Convert mg C/kg back to kg C/m³ before subtracting from labileCarbon/POM.
    final double cOxidizedKgM3 = (nDenitrified * 0.8) * rho * 1e-6;
    final double newLabileC = (pomStart - cOxidizedKgM3).clamp(
      0.0,
      ModelConfig.of('particulateOrganicMatterMax'),
    );

    // --- E. BIOLOGICAL NITROGEN FIXATION (BNF) ---
    // Nitrogenase reduces N2 -> NH4+ (credited to NH4+ only to preserve mass balance).
    final double kBNF = ModelConfig.of('nitrogenCycle.kBNF');
    final double fNInhibition = math.exp(-0.1 * (nh4 + no3));
    final double nFixed =
        kBNF * fTemp * fNInhibition * (1.0 + labileCMgKg * 0.001) * dt;

    // --- POOL UPDATES ---
    double newPomN = pomN.clamp(0.0, ModelConfig.of('organicNitrogenMax'));
    double newMicN = (micN + nImmobilized).clamp(
      0.0,
      ModelConfig.of('microbialNitrogenMax'),
    );

    double newNh4 = (nh4 - nNitrified - nh4Imm + nFixed).clamp(
      0.0,
      ModelConfig.of('ammoniumMax'),
    );
    double newNo3 = (no3 + nNitrified - nDenitrified - no3Imm).clamp(
      0.0,
      ModelConfig.of('nitrateMax'),
    );

    // N2O & CO2 stoichiometry:
    // nDenitrified [mg N/kg] * rho [kg/m³] * 1e-3 [g/mg] = g N / m³ bulk soil.
    // 28.014 g N per mol N2O; ~25% of denitrified N emitted as N2O (rest N2).
    // Denitrification also oxidizes labile C -> CO2 (cOxidizedKgM3 * 1000 / 12.011 mol/m³ bulk).
    final double epsGas = airFilledPorosity.clamp(0.01, 1.0);
    final double n2oProduced =
        ((nDenitrified * rho * 1e-3) / 28.014) * 0.25 / epsGas;
    final double denitCo2Produced =
        ((cOxidizedKgM3 * 1000.0) / 12.011) / epsGas;

    return layer.copyWith(
      organicNitrogen: newPomN,
      microbialNitrogen: newMicN,
      ammoniumContent: newNh4,
      nitrateContent: newNo3,
      nitrogenContent: newNh4 + newNo3,
      nitrificationRate: nitFlux,
      denitrificationRate: denitFlux,
      nitrousOxideContent: (layer.nitrousOxideContent + n2oProduced).clamp(
        0.0,
        ModelConfig.of('nitrousOxideMax'),
      ),
      co2Content: (layer.co2Content + denitCo2Produced).clamp(0.0, 5.0),
      labileCarbon: newLabileC,
      particulateOrganicMatter: newLabileC,
      organicCarbon: newLabileC + layer.mineralAssociatedOrganicMatter,
    );
  }
}
