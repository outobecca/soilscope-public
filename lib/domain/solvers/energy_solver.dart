import 'dart:math' as math;
import '../models/soil_layer.dart';
import '../models/soil_profile.dart';
import '../models/plant.dart';
import '../../core/simulation_constants.dart';
import '../../core/model_config.dart';

class EnergySolver {
  /// Stefan-Boltzmann constant.
  static double get sigma => ModelConfig.of('stefanBoltzmann');

  /// Soil emissivity.
  static double get emissivity => ModelConfig.of('soilEmissivity');

  /// W/m^2 (approximate peak).
  static double get solarConstant => ModelConfig.of('solarConstantPeak');

  /// Solves heat transfer (Stefan-Boltzmann, conduction, and diurnal cycle)
  /// Accounts for multiple plants shading the soil surface.
  static SoilProfile solve(
    SoilProfile profile,
    double dt,
    double timeElapsed, {
    double? airTemperature,
    double latentHeat = 0.0,
    List<Plant> plants = const [],
    double? solarRadiation,
  }) {
    if (profile.layers.isEmpty) return profile;

    final double resolvedAirTemperature =
        airTemperature ?? SimulationConstants.baseAirTemperature;
    // 1. Update Bare-Soil Surface Albedo (darker when wet) and Canopy Shading
    final firstLayer = profile.layers.first;
    final double wetnessFactor =
        (firstLayer.waterContent / math.max(1e-6, firstLayer.porosity)).clamp(
          0.0,
          1.0,
        );

    // Sum LAI from all plants for Beer-Lambert canopy interception (k = 0.5).
    final double totalLai = plants.fold(0.0, (sum, p) => sum + p.lai);
    final double canopyTransmittance = math.exp(-0.5 * totalLai);

    // Wet soil absorbs more radiation (darker bare-soil albedo).
    final double currentAlbedo = (0.2 * (1.0 - 0.5 * wetnessFactor)).clamp(
      0.08,
      0.3,
    );

    // 2. Update Layer Thermal Properties
    final updatedLayers = profile.layers.map((l) {
      final double safePorosity = math.max(1e-6, l.porosity);
      final double lambda =
          0.2 + 1.8 * (l.waterContent / safePorosity).clamp(0.0, 1.0);
      final double cvTotal =
          l.bulkDensity * 800.0 + l.waterContent * 1000.0 * 4184.0;
      return l.copyWith(thermalConductivity: lambda, heatCapacity: cvTotal);
    }).toList();

    SoilProfile currentProfile = profile.copyWith(
      surfaceAlbedo: currentAlbedo,
      layers: updatedLayers,
    );

    // Sub-stepping for stability
    final double subStep = SimulationConstants.energySubStep;
    int steps = (dt / subStep).ceil();
    double actualDt = dt / steps;

    for (int s = 0; s < steps; s++) {
      currentProfile = _solveStep(
        currentProfile,
        actualDt,
        timeElapsed + s * actualDt,
        airTemperature: resolvedAirTemperature,
        latentHeat: latentHeat,
        solarRadiation: solarRadiation,
        canopyTransmittance: canopyTransmittance,
      );
    }
    return currentProfile;
  }

  static SoilProfile _solveStep(
    SoilProfile profile,
    double dt,
    double t, {
    double? airTemperature,
    double latentHeat = 0.0,
    double? solarRadiation,
    double canopyTransmittance = 1.0,
  }) {
    final double resolvedAirTemperature =
        airTemperature ?? SimulationConstants.baseAirTemperature;
    final n = profile.layers.length;
    final updatedLayers = List<SoilLayer>.from(profile.layers);
    final heatFluxes = List<double>.filled(n + 1, 0.0);

    // 1. Shortwave Radiation (Diurnal cycle or Override) shaded by canopy
    final double dayTime = t % 86400.0;
    final double hourAngle = (dayTime / 86400.0) * 2.0 * math.pi;
    final double solarIntensity =
        solarRadiation ??
        (math.max(0.0, math.sin(hourAngle - math.pi / 2.0)) * solarConstant);
    final double netShortwave =
        (1.0 - profile.surfaceAlbedo) * solarIntensity * canopyTransmittance;

    // 2. Surface Energy Balance
    final surfaceTemp = profile.layers.first.temperature;

    final outgoingLongwave = emissivity * sigma * math.pow(surfaceTemp, 4);

    final double epsilonAir = SimulationConstants.airEmissivity;
    // Kirchhoff's law: absorbed atmospheric longwave = emissivity * downwelling LW
    final incomingLongwave =
        emissivity * epsilonAir * sigma * math.pow(resolvedAirTemperature, 4);

    final sensibleHeat = 10.0 * (surfaceTemp - resolvedAirTemperature);

    heatFluxes[0] =
        netShortwave +
        incomingLongwave -
        outgoingLongwave -
        sensibleHeat -
        latentHeat;

    // 3. Conduction
    for (int i = 0; i < n - 1; i++) {
      final l1 = profile.layers[i];
      final l2 = profile.layers[i + 1];
      final avgLambda = (l1.thermalConductivity + l2.thermalConductivity) / 2.0;
      final dz = (l1.thickness + l2.thickness) / 2.0;
      heatFluxes[i + 1] = -avgLambda * (l2.temperature - l1.temperature) / dz;
    }

    // 4. Update temperatures
    for (int i = 0; i < n; i++) {
      final layer = updatedLayers[i];
      double fluxIn = (i == 0) ? heatFluxes[0] : heatFluxes[i];
      double fluxOut = heatFluxes[i + 1];
      final netFlux = fluxIn - fluxOut;

      final deltaT = (netFlux * dt) / (layer.thickness * layer.heatCapacity);

      updatedLayers[i] = layer.copyWith(
        temperature: (layer.temperature + deltaT).clamp(260.0, 330.0),
      );
    }

    return profile.copyWith(layers: updatedLayers);
  }
}
