import 'dart:math' as math;
import '../models/soil_layer.dart';
import '../models/soil_profile.dart';
import '../models/plant.dart';
import '../../core/biophysics_utils.dart';
import '../../core/simulation_constants.dart';
import '../../core/model_config.dart';
import 'plant/root_architecture_solver.dart';

/// Calculates dynamic Ksat, Carbon pooling, Fungal dynamics, Cracking and Aggregate Stability.
/// Accounts for multiple plants in the SPAC continuum.
class AggregationSolver {
  static double get q10 => ModelConfig.of('aggregation.q10');
  static double get tRef => ModelConfig.of('aggregation.tRef'); // 20 C

  /// Calculates dynamic Ksat, Carbon pooling, Fungal dynamics, Cracking and Aggregate Stability.
  /// Accounts for multiple plants in the SPAC continuum.
  static SoilProfile solve(
    SoilProfile profile,
    double dt, {
    List<Plant> plants = const [],
    bool hasCoverCrop = false,
    double precipitation = 0.0,
  }) {
    final updatedLayers = List<SoilLayer>.from(profile.layers);

    // Sum total LAI for soil surface protection
    final double totalLai = plants.fold(0.0, (sum, p) => sum + p.lai);

    for (int i = 0; i < updatedLayers.length; i++) {
      final layer = updatedLayers[i];

      // 1. Environmental factors (explicitly using AggregationSolver q10 & tRef)
      final double fTemp = BiophysicsUtils.q10Factor(
        layer.temperature,
        q10: q10,
        tRef: tRef,
      );
      final double airFilledPorosity = (layer.porosity - layer.waterContent)
          .clamp(0.0, 1.0);
      // fWater here uses AFP threshold for aggregate stability / EPS context.
      // AFP > 5% is required for aerobic biofilm formation and EPS secretion;
      // below 5% pore continuity collapses (Chenu & Cosentino 2011, Soil Biol.
      // Biochem.). The full WFPS moisture curve is reserved for enzyme kinetics
      // in MicrobialEnzymesSolver (Linn & Doran 1984, SSSA J.).
      final double fWater = airFilledPorosity > 0.05
          ? 1.0
          : (airFilledPorosity / 0.05);
      final double fO2 = (layer.oxygenContent / BiophysicsUtils.atmO2Saturation)
          .clamp(0.05, 1.0);
      final double activity = fTemp * fWater * fO2;

      // 2. EPS production (Bacterial glue)
      final double epsProdBase = SimulationConstants.epsProdBase;
      final double epsDecayBase = SimulationConstants.epsDecayBase;
      final double epsProduction =
          layer.microbialBiomass * epsProdBase * activity * dt;
      final double epsDecay = layer.epsContent * epsDecayBase * fTemp * dt;
      final double newEps = (layer.epsContent + epsProduction - epsDecay).clamp(
        0.0,
        ModelConfig.of('epsContentMax'),
      );

      // 3. Fungal Dynamics (FSPM-lite)
      final double fungiGrowthBase = SimulationConstants.fungiGrowthBase;
      final double fungiDeathBase = SimulationConstants.fungiDeathBase;

      // Sum root nodes from all plants for rhizofactor
      final bool isLastLayer = i == updatedLayers.length - 1;
      double totalRootNodes = 0;
      for (final plant in plants) {
        totalRootNodes += plant.rootSystem
            .where(
              (n) => RootArchitectureSolver.isNodeInLayer(
                n.z,
                layer,
                isLastLayer: isLastLayer,
              ),
            )
            .length;
      }
      double rhizofactor = 1.0 + (totalRootNodes * 0.08).clamp(0.0, 8.0);

      if (hasCoverCrop && i == 0) {
        rhizofactor += 2.0;
      }

      double fRedox = (layer.redoxPotential > 200)
          ? 1.0
          : (layer.redoxPotential + 200) / 400;
      fRedox = fRedox.clamp(0.0, 1.0);
      final double fungiGrowth =
          layer.particulateOrganicMatter *
          fungiGrowthBase *
          activity *
          rhizofactor *
          dt;
      final double fungiDeath =
          layer.fungalHyphaeDensity *
          fungiDeathBase *
          fTemp *
          (1.1 - fRedox) *
          (1.0 + layer.cultivationDisturbance * 4.0) *
          dt;
      final double newFungi =
          (layer.fungalHyphaeDensity + fungiGrowth - fungiDeath).clamp(
            0.0,
            ModelConfig.of('fungalHyphaeMax'),
          );

      // 4. Aggregate Stability Logic (biological timescales: days to weeks).
      // Severe soil compaction (high bulk density) restricts macro-aggregate
      // formation unless loosened by tillage or deep cover-crop root channels.
      final double dtDays = dt / 86400.0;
      final double compactionFactor =
          (1.0 - ((layer.bulkDensity - 1500.0) / 300.0).clamp(0.0, 0.85));
      final double coverCropStructBoost = hasCoverCrop ? 0.06 : 0.0;
      final double stabilityBuilding =
          (newFungi * 0.06 +
              (newEps / 20.0).clamp(0.0, 1.0) * 0.025 +
              (layer.mineralAssociatedOrganicMatter / 100.0) * 0.015 +
              coverCropStructBoost) *
          activity *
          (hasCoverCrop ? math.max(0.5, compactionFactor) : compactionFactor) *
          dtDays;

      double slaking = 0.0;
      if (i == 0 && precipitation > 1e-6) {
        // Protect by combined LAI or cover crop
        double protection = totalLai / 8.0;
        if (hasCoverCrop) protection = math.max(protection, 0.8);
        final double scaledPrecip = (precipitation * 1e5).clamp(0.0, 20.0);
        slaking =
            3.0e-6 *
            math.pow(scaledPrecip, 1.5) *
            (1.0 - protection.clamp(0.0, 1.0)) *
            dt;
      }

      // Residual post-tillage disturbance mildly slows macro-aggregate recovery
      // (~2.5%/day at peak disturbance, decaying as biology re-stabilizes soil).
      final double tillageBreakdown =
          layer.aggregateStability * layer.cultivationDisturbance * 3.0e-7 * dt;

      final double newStability =
          (layer.aggregateStability +
                  stabilityBuilding -
                  slaking -
                  tillageBreakdown)
              .clamp(0.05, 1.0);

      // 5. Shrink-Swell (Cracking)
      double targetMacro = 0.0;
      if (layer.waterContent < 0.25 * layer.porosity &&
          layer.clayFraction > 0.3) {
        targetMacro =
            layer.clayFraction *
            (0.25 - (layer.waterContent / layer.porosity)) *
            2.0;
      }
      final double newMacro =
          layer.effectiveMacroPorosity +
          (targetMacro - layer.effectiveMacroPorosity) *
              (1.0 - math.exp(-1e-4 * dt));

      // 6. Bio-Aggregation Feedback (dt-invariant exponential update)
      double crustDecay = 1.0;
      if (i == 0 && newStability < 0.3 && precipitation > 0) {
        final double severity = (1.0 - newStability / 0.3).clamp(0.0, 1.0);
        crustDecay = math.exp(-5.0e-4 * severity * dt);
      }

      final double fAgg = (newEps * 0.3) + (newFungi * 2.0);
      final double structuralIntegrity = (1.0 + fAgg * 0.05 + newMacro * 10.0)
          .clamp(1.0, 20.0);
      final double ksatChangeRate = SimulationConstants.ksatChangeRate;
      final double ksatGrowth = math.exp(
        (structuralIntegrity - 1.0) * activity * ksatChangeRate * dt,
      );
      final double ksatMax = math.max(layer.kSat, 1.0e-3);
      final double newKsat = (layer.kSat * ksatGrowth * crustDecay).clamp(
        1.0e-9,
        ksatMax,
      );

      // 6.5 Biological Decompaction: deep roots, cover-crop biopores, fungi,
      // and aggregate formation gradually loosen compacted horizons and restore
      // porosity (particle density 2650 kg/m³).
      final double targetBulkDensity = i == 0
          ? 1300.0
          : (i == 1 ? 1380.0 : 1450.0);
      double newBulkDensity = layer.bulkDensity;
      double newPorosity = layer.porosity;
      double newWaterContent = layer.waterContent;
      if (layer.bulkDensity > targetBulkDensity && activity > 0.0) {
        // Decompacting dense clay requires physical biopore drivers (living
        // roots, deep cover-crop channels, and hyphal networks).
        final double bioDecompactionDriver =
            (totalRootNodes * 0.06).clamp(0.0, 1.0) +
            (hasCoverCrop ? (i == 0 ? 2.0 : (i == 1 ? 1.6 : 1.4)) : 0.0) +
            newFungi * 0.5;
        final double kDecompact = 3.0e-7 * bioDecompactionDriver * activity;
        newBulkDensity =
            (layer.bulkDensity -
                    (layer.bulkDensity - targetBulkDensity) *
                        (1.0 - math.exp(-kDecompact * dt)))
                .clamp(1000.0, 2200.0);
        if (newBulkDensity < layer.bulkDensity) {
          final double deltaPorosity =
              (layer.bulkDensity - newBulkDensity) / 2650.0;
          newPorosity = (layer.porosity + deltaPorosity).clamp(
            layer.thetaR + 0.05,
            0.75,
          );
          newWaterContent = layer.waterContent.clamp(layer.thetaR, newPorosity);
        }
      }

      // 7. MAOM Stabilization (Stable Carbon & Nitrogen)
      // High clay fraction increases MAOM capacity and protection (Cotrufo et al. 2013).
      final double fClay = (layer.clayFraction * 2.0).clamp(0.1, 1.0);
      final double maomStabRate = SimulationConstants.maomStabRate;
      final double deathRate = SimulationConstants.microbialDeathRate;

      // Convert microbial C death flux [mg C/kg] to [kg C/m³] to match POM/MAOM units.
      final double cDeathFluxKgM3 =
          layer.microbialBiomass *
          deathRate *
          fTemp *
          dt *
          newBulkDensity *
          1e-6;
      final double nDeathFlux =
          layer.microbialNitrogen * deathRate * fTemp * dt;

      // Stabilization: Fraction of dead necromass captured by mineral surfaces.
      // Dead microbial N was already moved into organicNitrogen by
      // MicrobialEnzymesSolver, so stabilize from organicNitrogen rather than
      // deducting microbialNitrogen a second time.
      final double cStabilized = (cDeathFluxKgM3 * maomStabRate * fClay).clamp(
        0.0,
        layer.particulateOrganicMatter * 0.5,
      );
      final double nStabilized = (nDeathFlux * maomStabRate * fClay).clamp(
        0.0,
        layer.organicNitrogen * 0.5,
      );

      final double newMaomC =
          (layer.mineralAssociatedOrganicMatter + cStabilized).clamp(
            0.0,
            SimulationConstants.organicMatterMax,
          );
      final double newMaomN = (layer.maomNitrogen + nStabilized).clamp(
        0.0,
        ModelConfig.of('maomNitrogenMax'),
      );

      // Subtract stabilized portion from POM / organic N and keep aliases synced.
      final double newPom = (layer.particulateOrganicMatter - cStabilized)
          .clamp(0.0, ModelConfig.of('particulateOrganicMatterMax'));
      final double newOrgN = (layer.organicNitrogen - nStabilized).clamp(
        0.0,
        ModelConfig.of('organicNitrogenMax'),
      );

      updatedLayers[i] = layer.copyWith(
        kSat: newKsat,
        bulkDensity: newBulkDensity,
        porosity: newPorosity,
        waterContent: newWaterContent,
        epsContent: newEps,
        fungalHyphaeDensity: newFungi,
        aggregateStability: newStability,
        effectiveMacroPorosity: newMacro,
        // MAOM Updates
        mineralAssociatedOrganicMatter: newMaomC,
        stableCarbon: newMaomC,
        necromass: newMaomC,
        maomNitrogen: newMaomN,
        particulateOrganicMatter: newPom,
        labileCarbon: newPom,
        organicCarbon: newPom + newMaomC,
        organicNitrogen: newOrgN,
      );
    }

    return profile.copyWith(layers: updatedLayers);
  }
}
