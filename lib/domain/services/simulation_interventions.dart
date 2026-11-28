import 'dart:math' as math;
import '../actions/simulation_actions.dart';
import '../../core/model_config.dart';
import '../models/biophysical_state.dart';
import '../models/soil_layer.dart';

/// Applies the interventions a user can trigger from the controls.
///
/// The provider owns engine lifecycle, persistence and Riverpod state; this
/// class owns what an intervention does to the state. State access, the event
/// log and engine synchronisation are supplied as callbacks, so the logic can
/// be exercised without a notifier, isolate or widget tree.
class SimulationInterventions {
  SimulationInterventions({
    required this.readState,
    required this.apply,
    required this.log,
    required this.leaveHistoryMode,
    required this.selectedLayerId,
    required this.isDisposed,
  });

  final BiophysicalState Function() readState;

  /// Writes the new state and synchronises the engine.
  final void Function(BiophysicalState state) apply;

  /// Appends a user-facing event at the given simulated time.
  final void Function(String message, double timeElapsed) log;

  /// Leaves timeline mode before an edit from a historical control.
  final void Function() leaveHistoryMode;

  final String? Function() selectedLayerId;

  final bool Function() isDisposed;

  void setSpeed(double speed) {
    apply(readState().copyWith(timeScale: speed));
  }

  void setPrecipitation(double precipitation) {
    leaveHistoryMode();
    apply(
      readState().copyWith(
        precipitation: precipitation.clamp(0.0, 200.0),
        autoWeather: false,
      ),
    );
  }

  void toggleAutoWeather() {
    final current = readState();
    final nextEnabled = !current.autoWeather;
    leaveHistoryMode();
    apply(
      current.copyWith(
        autoWeather: nextEnabled,
        solarRadiationOverride: nextEnabled
            ? null
            : current.solarRadiationOverride,
      ),
    );
  }

  /// Sets the auto-weather mode explicitly so a control shown from a historical
  /// snapshot can apply the state the user actually saw.
  void setAutoWeather(bool enabled) {
    final current = readState();
    leaveHistoryMode();
    apply(
      current.copyWith(
        autoWeather: enabled,
        solarRadiationOverride: enabled ? null : current.solarRadiationOverride,
      ),
    );
  }

  void applyCoverCrop() {
    leaveHistoryMode();
    final next = SimulationActions.toggleCoverCrop(readState());
    apply(next);
    log(
      next.hasCoverCrop ? 'event_coverCropPlanted' : 'event_coverCropRemoved',
      next.timeElapsed,
    );
  }

  /// Sets the cover-crop state explicitly for controls that may be showing a
  /// historical snapshot rather than the live engine.
  void setCoverCrop(bool planted) {
    leaveHistoryMode();
    final current = readState();
    if (current.hasCoverCrop == planted) return;
    final next = SimulationActions.toggleCoverCrop(current);
    apply(next);
    log(
      next.hasCoverCrop ? 'event_coverCropPlanted' : 'event_coverCropRemoved',
      next.timeElapsed,
    );
  }

  void applyNutrients(Map<String, double> pendingNutrients) {
    if (pendingNutrients.isEmpty) return;

    final current = readState();
    final layerId = _targetLayerId(current);
    if (layerId == null) return;

    leaveHistoryMode();
    var next = current;
    pendingNutrients.forEach((symbol, amount) {
      next = SimulationActions.applyNutrients(next, layerId, symbol, amount);
    });
    apply(next);
  }

  void triggerHeatWave() {
    leaveHistoryMode();
    final next = SimulationActions.triggerHeatWave(readState());
    apply(next);
    log('event_heatWave', next.timeElapsed);
  }

  void triggerFlashFlood() {
    leaveHistoryMode();
    final next = SimulationActions.triggerFlashFlood(readState());
    apply(next);
    log('event_flashFlood', next.timeElapsed);
  }

  void updateWeather(double temperature, double humidity) {
    leaveHistoryMode();
    apply(SimulationActions.updateWeather(readState(), temperature, humidity));
  }

  void updateNutrient(String layerId, String symbol, double value) {
    leaveHistoryMode();
    apply(
      SimulationActions.applyNutrients(readState(), layerId, symbol, value),
    );
  }

  void updateSolarRadiation(double value) {
    leaveHistoryMode();
    apply(readState().copyWith(solarRadiationOverride: value));
  }

  void updatePAR(double value) {
    leaveHistoryMode();
    apply(readState().copyWith(solarRadiationOverride: value / 2.1));
  }

  void updateAtmosphere({
    double? temperature,
    double? humidity,
    double? precipitation,
    double? co2,
  }) {
    final current = readState();
    leaveHistoryMode();
    final bool manualWeatherEdited =
        temperature != null || humidity != null || precipitation != null;
    apply(
      current.copyWith(
        airTemperature: temperature != null
            ? temperature.clamp(253.15, 333.15)
            : current.airTemperature,
        relativeHumidity: humidity != null
            ? humidity.clamp(0.05, 1.0)
            : current.relativeHumidity,
        precipitation: precipitation != null
            ? precipitation.clamp(0.0, 200.0)
            : current.precipitation,
        atmCO2: co2 != null ? co2.clamp(0.005, 0.08) : current.atmCO2,
        autoWeather: manualWeatherEdited ? false : current.autoWeather,
      ),
    );
  }

  bool applyTillage() {
    leaveHistoryMode();
    final next = SimulationActions.applyTillage(readState());
    apply(next);
    log('event_soilTilled', next.timeElapsed);
    return true;
  }

  void applyIrrigation({double amountMm = 10.0}) {
    leaveHistoryMode();
    final next = SimulationActions.applyIrrigation(
      readState(),
      amountMm: amountMm,
    );
    apply(next);
    log(
      'event_irrigationApplied|${amountMm.toStringAsFixed(0)}',
      next.timeElapsed,
    );
  }

  void applyOrganicMatter() {
    leaveHistoryMode();
    final next = SimulationActions.applyOrganicMatter(readState());
    apply(next);
    log('event_organicMatterAdded', next.timeElapsed);
  }

  void applyDrainage() {
    leaveHistoryMode();
    final next = SimulationActions.applyDrainage(readState());
    apply(next);
    log('event_soilDrained', next.timeElapsed);
  }

  /// Applies a one-tap fertilizer dose to the selected layer, falling back to
  /// the topsoil when the user has not selected a layer.
  void applyQuickNutrient(String symbol, {double amount = 20.0}) {
    final current = readState();
    final targetLayer = _targetLayerId(current);
    if (targetLayer == null) return;

    leaveHistoryMode();
    final next = SimulationActions.applyNutrients(
      current,
      targetLayer,
      symbol,
      amount,
    );
    apply(next);
    log('event_nutrientApplied|$symbol|$targetLayer', next.timeElapsed);
  }

  /// Resolves the layer a nutrient application should target. A missing,
  /// atmosphere or stale selection falls back to the topsoil, matching the
  /// fertilizer console's expectation that applying a mix always reaches the
  /// soil instead of only playing the canvas effect.
  String? _targetLayerId(BiophysicalState state) {
    if (state.profile.layers.isEmpty) return null;

    final selected = selectedLayerId();
    if (selected != null &&
        selected != 'atmosphere' &&
        state.profile.layers.any((layer) => layer.id == selected)) {
      return selected;
    }
    return state.profile.layers.first.id;
  }

  /// Functional update pattern for soil layers.
  /// Decouples the UI from the internal structure of the SoilLayer.
  void updateLayer(String layerId, SoilLayer Function(SoilLayer) transform) {
    final current = readState();
    final newLayers = current.profile.layers.map<SoilLayer>((layer) {
      if (layer.id == layerId) return transform(layer);
      return layer;
    }).toList();

    if (isDisposed()) return;
    leaveHistoryMode();
    // Apply synchronously so a dragged slider never lags a frame behind.
    apply(
      current.copyWith(profile: current.profile.copyWith(layers: newLayers)),
    );
  }

  /// Convenience wrapper for updating a single soil layer parameter by string
  /// name.
  void updateLayerParameter(String layerId, String param, double value) {
    if (!value.isFinite) return;
    updateLayer(layerId, (layer) {
      switch (param) {
        case 'kSat':
          return layer.copyWith(kSat: value.clamp(1e-10, 1e-2));
        case 'waterContent':
          final minWater = (layer.thetaR + 0.001).clamp(0.0, layer.porosity);
          final maxWater = (layer.porosity * 0.98).clamp(minWater, 1.0);
          return layer.copyWith(
            previousWaterContent: layer.waterContent,
            waterContent: value.clamp(minWater, maxWater),
          );
        case 'thetaR':
          final maxThetaR = math.min(0.4, (layer.porosity - 0.01).clamp(0.0, 0.4));
          final thetaR = value.clamp(0.0, maxThetaR);
          final minWater = math.min(layer.porosity, thetaR + 0.001);
          return layer.copyWith(
            thetaR: thetaR,
            waterContent: layer.waterContent < minWater
                ? minWater
                : layer.waterContent,
          );
        case 'vgAlpha':
          return layer.copyWith(vgAlpha: value.clamp(0.1, 25.0));
        case 'vgN':
          return layer.copyWith(vgN: value.clamp(1.05, 4.0));
        case 'sandFraction':
          return layer.copyWith(sandFraction: value.clamp(0.0, 1.0));
        case 'siltFraction':
          return layer.copyWith(siltFraction: value.clamp(0.0, 1.0));
        case 'clayFraction':
          return layer.copyWith(clayFraction: value.clamp(0.0, 1.0));
        case 'organicCarbon':
          final targetC = value.clamp(0.0, ModelConfig.of('organicMatterMax'));
          final currentPom = layer.particulateOrganicMatter > 0.0
              ? layer.particulateOrganicMatter
              : layer.labileCarbon;
          final currentMaom = layer.mineralAssociatedOrganicMatter > 0.0
              ? layer.mineralAssociatedOrganicMatter
              : layer.stableCarbon;
          final currentTotal = currentPom + currentMaom;
          final double newPom;
          final double newMaom;
          if (currentTotal > 1e-6) {
            final pomShare = (currentPom / currentTotal).clamp(0.05, 0.95);
            newPom = (targetC * pomShare).clamp(
              0.0,
              ModelConfig.of('particulateOrganicMatterMax'),
            );
            newMaom = (targetC - newPom).clamp(
              0.0,
              ModelConfig.of('organicMatterMax'),
            );
          } else {
            newPom = (targetC * 0.15).clamp(
              0.0,
              ModelConfig.of('particulateOrganicMatterMax'),
            );
            newMaom = (targetC - newPom).clamp(
              0.0,
              ModelConfig.of('organicMatterMax'),
            );
          }
          return layer.copyWith(
            particulateOrganicMatter: newPom,
            labileCarbon: newPom,
            mineralAssociatedOrganicMatter: newMaom,
            stableCarbon: newMaom,
            organicCarbon: newPom + newMaom,
          );
        case 'bulkDensity':
          return layer.copyWith(bulkDensity: value.clamp(600.0, 2200.0));
        case 'porosity':
          final minPorosity = math.max(0.15, layer.thetaR + 0.02);
          final nextPorosity = value.clamp(minPorosity, 0.75);
          final minWater = math.min(nextPorosity, layer.thetaR + 0.001);
          return layer.copyWith(
            porosity: nextPorosity,
            waterContent: layer.waterContent.clamp(minWater, nextPorosity),
          );
        case 'ammoniumContent':
          final newNh4 = value.clamp(0.0, ModelConfig.of('ammoniumMax'));
          final next = layer.copyWith(
            ammoniumContent: newNh4,
            nitrogenContent: layer.nitrateContent + newNh4,
          );
          return next.copyWith(ec: next.calculatedEC);
        case 'nitrateContent':
          final newNo3 = value.clamp(0.0, ModelConfig.of('nitrateMax'));
          final next = layer.copyWith(
            nitrateContent: newNo3,
            nitrogenContent: newNo3 + layer.ammoniumContent,
          );
          return next.copyWith(ec: next.calculatedEC);
        case 'organicNitrogen':
          return layer.copyWith(
            organicNitrogen: value.clamp(
              0.0,
              ModelConfig.of('organicNitrogenMax'),
            ),
          );
        case 'redoxPotential':
          return layer.copyWith(redoxPotential: value.clamp(-500.0, 800.0));
        case 'phosphateContent':
          final next = layer.copyWith(
            phosphateContent: value.clamp(0.0, ModelConfig.of('phosphateMax')),
          );
          return next.copyWith(ec: next.calculatedEC);
        case 'potassiumContent':
          final next = layer.copyWith(
            potassiumContent: value.clamp(0.0, ModelConfig.of('potassiumMax')),
          );
          return next.copyWith(ec: next.calculatedEC);
        default:
          return layer;
      }
    });
  }
}
