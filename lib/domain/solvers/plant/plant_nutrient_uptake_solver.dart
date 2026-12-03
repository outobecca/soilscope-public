import 'dart:math' as math;
import '../../models/plant.dart';
import '../../models/soil_profile.dart';
import '../../models/soil_layer.dart';
import '../../../core/simulation_constants.dart';
import '../../../core/model_config.dart';
import 'root_architecture_solver.dart';

/// Logic for plant nutrient uptake and stress factors (N-stress, Toxicity).
/// Implements biophysical transport mechanisms based on Finnish botanical definitions:
/// - Proton Pumps (H+-ATPase): Energy-dependent H+ efflux maintaining gradient.
/// - Ion Channels: Passive transport for K+, Ca2+, Mg2+.
/// - Symporters: Secondary active transport for NO3-, H2PO4- using H+ gradient.
/// - Antiporters: Secondary active transport for ion sequestration (e.g. Na+).
class PlantNutrientUptakeSolver {
  // ============ BIOPHYSICAL CONSTANTS ============

  /// Target membrane potential (V) - typical root cell is -140mV
  static double get targetVm => ModelConfig.of('plantNutrientUptake.targetVm');

  /// Faraday constant (C/mol)
  static double get faraday => ModelConfig.of('plantNutrientUptake.faraday');

  /// Gas constant (J/mol*K)
  static double get gasConstant => ModelConfig.of('gasConstant');

  /// Calculates actual nutrient uptake and stress factors.
  static (
    double nUptake,
    double pUptake,
    double caUptake,
    double mgUptake,
    double nStress,
    double pStress,
    List<SoilLayer> updatedLayers,
  )
  calculateNutrientStress(
    Plant plant,
    SoilProfile profile,
    List<double> layerWeights,
    double totalRootWeight,
    double actualTranspiration,
    double dt, {
    double mycorrhizaColonization = 0.0,
    double mycorrhizalNUptake = 0.0, // mg N / s already delivered by MycorrhizaSolver
    double mycorrhizalPUptake = 0.0, // mg P / s already delivered by MycorrhizaSolver
  }) {
    double totalNUptake = math.max(0.0, mycorrhizalNUptake); // mg N / s
    double totalPUptake = math.max(0.0, mycorrhizalPUptake); // mg P / s
    double totalCaUptake = 0.0; // mg Ca / s
    double totalMgUptake = 0.0; // mg Mg / s

    final List<SoilLayer> nextLayers = List.from(profile.layers);

    // ATP availability based on plant biomass and normalized turgor (energy proxy)
    final double atpAvailability =
        (plant.totalBiomass / 1000.0).clamp(0.1, 1.5) *
        (plant.turgorPressure / 0.8).clamp(0.1, 1.2);
    // Root active-uptake capacity scales with root biomass [mg/s]
    final double rootScale = (plant.rootBiomass / 1000.0).clamp(0.05, 5.0);
    final double baseEff = ModelConfig.of('plantNutrientUptake.baseEff');
    // Avoid double-counting mycorrhizal uptake when MycorrhizaSolver already
    // transferred explicit P/N fluxes before PlantSolver ran.
    final double mycoPBoost = mycorrhizalPUptake > 0.0
        ? 1.0
        : (1.0 + mycorrhizaColonization.clamp(0.0, 1.0) * 0.5);
    final double mycoNBoost = mycorrhizalNUptake > 0.0
        ? 1.0
        : (1.0 + mycorrhizaColonization.clamp(0.0, 1.0) * 0.25);

    final double nitrateMax = ModelConfig.of('nitrateMax');
    final double ammoniumMax = ModelConfig.of('ammoniumMax');
    final double phosphateMax = ModelConfig.of('phosphateMax');
    final double calciumMax = ModelConfig.of('solutionCalciumMax');
    final double magnesiumMax = ModelConfig.of('solutionMagnesiumMax');

    if (totalRootWeight > 0) {
      for (int i = 0; i < profile.layers.length; i++) {
        final layer = profile.layers[i];
        final bool isLast = i == profile.layers.length - 1;

        // --- HOTSPOT MAINTENANCE ---
        final rootTipsInLayer = plant.rootSystem
            .where(
              (n) =>
                  n.isTip &&
                  RootArchitectureSolver.isNodeInLayer(
                    n.z,
                    layer,
                    isLastLayer: isLast,
                  ),
            )
            .toList();

        final updatedLayer = updateLayerHotspots(
          layer,
          rootTipsInLayer,
          atpAvailability,
          dt,
        );
        nextLayers[i] = updatedLayer;

        if (layerWeights[i] > 0) {
          final double rootFraction = layerWeights[i] / totalRootWeight;
          final double soilMassPerM2 = math.max(
            1.0,
            layer.bulkDensity * layer.thickness,
          );
          final double theta = layer.waterContent.clamp(0.02, 1.0);
          // Pore-water concentration scale: mg/kg * (rho / theta) = mg / m³ water
          final double poreScale = layer.bulkDensity / theta;

          // 1. Proton Pump Activity (H+ Efflux)
          final hEfflux = _calculateProtonPumpFlux(layer.ph, atpAvailability);

          final double hotspotIntensity = updatedLayer.hotspots.fold(
            0.0,
            (sum, h) => sum + h.intensity,
          );
          final double totalHEfflux = hEfflux * (1.0 + hotspotIntensity * 2.0);

          // 2. Active Transporter Fluxes [mg / s]
          final double mineralN = layer.nitrateContent + layer.ammoniumContent;
          final double nActiveRate =
              _calculateSymportFlux(
                mineralN,
                layer.ph,
                targetVm,
                atpAvailability,
              ) *
              baseEff *
              rootScale *
              2.5e-2 *
              mycoNBoost *
              rootFraction;

          // Phosphate (H2PO4-) - highly pH sensitive
          double pAvailability = 1.0;
          if (layer.ph < 6.0) {
            pAvailability = math.max(0.2, 1.0 - (6.0 - layer.ph));
          } else if (layer.ph > 7.5) {
            pAvailability = math.max(0.4, 1.0 - (layer.ph - 7.5) * 0.5);
          }
          pAvailability = (pAvailability * (1.0 + hotspotIntensity * 0.5))
              .clamp(0.0, 1.0);

          final double pActiveRate =
              _calculateSymportFlux(
                layer.phosphateContent * pAvailability,
                layer.ph,
                targetVm,
                atpAvailability,
              ) *
              baseEff *
              rootScale *
              4.0e-3 *
              mycoPBoost *
              rootFraction;

          // Ca and Mg - Passive Channels [mg / s]
          final double caActiveRate =
              _calculateChannelFlux(
                layer.solutionCalcium,
                2.0,
                targetVm,
                layer.temperature,
              ) *
              baseEff *
              rootScale *
              1.0e-5 *
              rootFraction;
          final double mgActiveRate =
              _calculateChannelFlux(
                layer.solutionMagnesium,
                2.0,
                targetVm,
                layer.temperature,
              ) *
              baseEff *
              rootScale *
              1.0e-5 *
              rootFraction;

          // 3. Mass Flow contribution [mg / s] = Q_root [m³/s] * C_w [mg/m³ water]
          final double rootWaterFlow = rootFraction * actualTranspiration;
          final double nMassFlow = rootWaterFlow * mineralN * poreScale;
          final double pMassFlow =
              rootWaterFlow * layer.phosphateContent * pAvailability * poreScale;
          final double caMassFlow =
              rootWaterFlow * layer.solutionCalcium * poreScale;
          final double mgMassFlow =
              rootWaterFlow * layer.solutionMagnesium * poreScale;

          // Cap uptake by available layer stock to preserve exact mass conservation.
          final double availNMg = mineralN * soilMassPerM2;
          final double availPMg = layer.phosphateContent * soilMassPerM2;
          final double availCaMg = layer.solutionCalcium * soilMassPerM2;
          final double availMgMg = layer.solutionMagnesium * soilMassPerM2;

          final double nTakenMg = ((nActiveRate + nMassFlow) * dt).clamp(
            0.0,
            availNMg * 0.5,
          );
          final double pTakenMg = ((pActiveRate + pMassFlow) * dt).clamp(
            0.0,
            availPMg * 0.5,
          );
          final double caTakenMg = ((caActiveRate + caMassFlow) * dt).clamp(
            0.0,
            availCaMg * 0.5,
          );
          final double mgTakenMg = ((mgActiveRate + mgMassFlow) * dt).clamp(
            0.0,
            availMgMg * 0.5,
          );

          final double no3Share = mineralN > 1e-12
              ? layer.nitrateContent / mineralN
              : 0.5;
          final double deltaNo3 = (nTakenMg * no3Share) / soilMassPerM2;
          final double deltaNh4 = (nTakenMg * (1.0 - no3Share)) / soilMassPerM2;
          final double deltaP = pTakenMg / soilMassPerM2;
          final double deltaCa = caTakenMg / soilMassPerM2;
          final double deltaMg = mgTakenMg / soilMassPerM2;

          // 4. Update Layer Chemistry & Mass-Conserving Nutrient Depletion
          // Carbon exudation is applied solely via PlantSolver.accumulateSinks
          // in SimulationEngine (where it is deducted from plant biomass) to
          // maintain strict plant-soil carbon mass conservation.
          final double phChange = -totalHEfflux * dt * 0.1;
          final double newNo3 = (updatedLayer.nitrateContent - deltaNo3).clamp(
            0.0,
            nitrateMax,
          );
          final double newNh4 = (updatedLayer.ammoniumContent - deltaNh4).clamp(
            0.0,
            ammoniumMax,
          );

          nextLayers[i] = updatedLayer.copyWith(
            ph: (updatedLayer.ph + phChange).clamp(3.5, 9.5),
            nitrateContent: newNo3,
            ammoniumContent: newNh4,
            nitrogenContent: newNo3 + newNh4,
            phosphateContent: (updatedLayer.phosphateContent - deltaP).clamp(
              0.0,
              phosphateMax,
            ),
            solutionCalcium: (updatedLayer.solutionCalcium - deltaCa).clamp(
              0.0,
              calciumMax,
            ),
            solutionMagnesium: (updatedLayer.solutionMagnesium - deltaMg).clamp(
              0.0,
              magnesiumMax,
            ),
          );

          if (dt > 0) {
            totalNUptake += nTakenMg / dt;
            totalPUptake += pTakenMg / dt;
            totalCaUptake += caTakenMg / dt;
            totalMgUptake += mgTakenMg / dt;
          }
        }
      }
    }

    // Michaelis-Menten nutrient stress response on physically matched [mg/s] demand
    final double kmN = SimulationConstants.nitrogenHalfSat / 30.0;
    final double kmP = ModelConfig.of('plantNutrientUptake.kmP') / 10.0;

    final double demandN = plant.lai * 4.0e-4 + 1.0e-4; // mg N / s
    final double demandP = plant.lai * 6.0e-5 + 1.5e-5; // mg P / s

    final double supplyRatioN = totalNUptake / demandN;
    final double supplyRatioP = totalPUptake / demandP;

    final double nStressFactor = (supplyRatioN / (kmN + supplyRatioN)).clamp(
      0.1,
      1.0,
    );
    final double pStressFactor = (supplyRatioP / (kmP + supplyRatioP)).clamp(
      0.1,
      1.0,
    );

    return (
      totalNUptake,
      totalPUptake,
      totalCaUptake,
      totalMgUptake,
      nStressFactor,
      pStressFactor,
      nextLayers,
    );
  }

  /// Manages lifecycle and spatial mapping of rhizosphere hotspots in a layer.
  static SoilLayer updateLayerHotspots(
    SoilLayer layer,
    List<RootNode> rootTipsInLayer,
    double atpAvailability,
    double dt,
  ) {
    final List<RhizosphereHotspot> nextHotspots = [];

    // 1. Decay and age existing hotspots
    for (final h in layer.hotspots) {
      final double nextAge = h.age + dt;
      // Hotspots live for ~4 hours simulation time
      if (nextAge < 14400) {
        final double stepDecay = math.exp(-dt / 8000.0);
        nextHotspots.add(
          h.copyWith(
            age: nextAge,
            intensity: (h.intensity * stepDecay).clamp(0.1, 1.0),
          ),
        );
      }
    }

    // 2. Generate/Refresh hotspots from root tips
    for (final tip in rootTipsInLayer) {
      // Tip Z is 0..1 relative to profile. Map to layer-local Z.
      final double localZ = ((tip.z - layer.depth) / layer.thickness).clamp(
        0.0,
        1.0,
      );

      // Find if a hotspot already exists near this tip (within 5cm)
      final existingIdx = nextHotspots.indexWhere(
        (h) => (h.x - tip.x).abs() < 0.04 && (h.z - localZ).abs() < 0.04,
      );

      final double targetIntensity = atpAvailability.clamp(0.2, 1.0);

      if (existingIdx != -1) {
        final h = nextHotspots[existingIdx];
        nextHotspots[existingIdx] = h.copyWith(
          intensity: math.max(h.intensity, targetIntensity),
          age: 0, // Keep alive while tip is present
        );
      } else if (nextHotspots.length < 12) {
        // Cap to avoid state bloat
        nextHotspots.add(
          RhizosphereHotspot(
            id: "rhizo_${tip.hashCode}_${layer.id}",
            x: tip.x,
            z: localZ,
            intensity: targetIntensity,
            radius: 0.04,
            age: 0,
            type: HotspotType.rhizosphere,
          ),
        );
      }
    }

    return layer.copyWith(hotspots: nextHotspots);
  }

  /// Calculates H+ efflux (mol/m2/s) driven by H+-ATPase
  static double _calculateProtonPumpFlux(double phSoil, double atp) {
    // Cell pH is typically ~7.2
    final double phCell = ModelConfig.of('plantNutrientUptake.phCell');
    final double dpH = phCell - phSoil;

    // Nernst potential for H+:
    // E_H = (RT/F) * ln([H+]out / [H+]in) = +0.059 * (pH_in - pH_out) at 25°C.
    // Acidic soil (pH_out < pH_in) raises E_H, increasing the electrochemical
    // barrier (Vm - E_H becomes more negative) and throttling H+ efflux.
    final double eh = 0.059 * dpH;

    // Driving force = Vm - Eh (more negative = harder to pump H+ outward)
    final double drivingForce = targetVm - eh;

    // Flux is proportional to ATP and reduced by high external H+ (low pH)
    final pumpEfficiency = atp * math.exp(drivingForce * 5.0).clamp(0.0, 1.0);
    return pumpEfficiency * 1e-6; // Base flux magnitude
  }

  /// Calculates passive cation influx through channels using Goldman-Hodgkin-Katz (GHK) logic
  static double _calculateChannelFlux(
    double concentration,
    double z,
    double vm,
    double tempK,
  ) {
    if (concentration <= 0) return 0.0;

    // GHK inward flux from external concentration [C]out (with [C]in ≈ 0):
    // J_in = P * (-xi) / (1 - exp(xi)) * [C]out, where xi = z * Vm * F / (R * T).
    // For cations (z > 0) and negative Vm (xi < 0), hyperpolarization increases influx.
    final double f = faraday / (gasConstant * tempK);
    final double xi = z * vm * f;

    double ghkFactor;
    if (xi.abs() < 1e-4) {
      ghkFactor = 1.0; // L'Hôpital limit as xi -> 0
    } else if (xi > 50.0) {
      ghkFactor = 0.0; // Strong positive interior opposes cation influx
    } else {
      ghkFactor = (-xi) / (1.0 - math.exp(xi));
    }

    return concentration * math.max(0.0, ghkFactor);
  }

  /// Calculates secondary active transport (Symport) coupled to H+ gradient
  static double _calculateSymportFlux(
    double substrate,
    double phSoil,
    double vm,
    double atp,
  ) {
    if (substrate <= 0) return 0.0;

    final double phCell = ModelConfig.of('plantNutrientUptake.phCell');
    final double dpH =
        phCell - phSoil; // H+ gradient (positive if soil is more acidic)

    // Symporters use the H+ influx to pull nutrients in.
    // Efficiency increases with larger H+ gradient (lower soil pH)
    final double drivingForce = dpH + (vm / -0.059);
    final double efficiency = (drivingForce / 5.0).clamp(0.0, 1.0) * atp;

    // Michaelis-Menten on substrate
    final double km = ModelConfig.of('plantNutrientUptake.km');
    return efficiency * (substrate / (km + substrate));
  }

  /// Calculates growth toxicity factor based on pH and roots in layers.
  static double calculateToxicityFactor(Plant plant, SoilProfile profile) {
    double toxicityFactor = 1.0;
    if (plant.rootSystem.isEmpty) return 1.0;

    for (int i = 0; i < profile.layers.length; i++) {
      final layer = profile.layers[i];
      final bool isLast = i == profile.layers.length - 1;
      final double rootWeight =
          plant.rootSystem
              .where(
                (n) => RootArchitectureSolver.isNodeInLayer(
                  n.z,
                  layer,
                  isLastLayer: isLast,
                ),
              )
              .length /
          plant.rootSystem.length.toDouble();

      if (layer.ph < 5.5) {
        final alTox = (layer.exchangeableAluminium / 150.0).clamp(0.0, 0.7);
        toxicityFactor -= alTox * rootWeight;
      }
    }
    return toxicityFactor.clamp(0.1, 1.0);
  }
}
