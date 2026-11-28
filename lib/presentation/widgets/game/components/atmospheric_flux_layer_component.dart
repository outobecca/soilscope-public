import 'dart:ui';
import 'package:flame/components.dart';
import '../soil_scope_game.dart';
import '../../../../domain/models/biophysical_state.dart';
import 'gas_exchange_indicator.dart';
import 'scene_coordinate_mapper.dart';

/// Sub-layer responsible for rendering and positioning atmospheric flux
/// pathways. Indicators are reconciled by stable key so their particle timers,
/// hover state and pinned cards survive the 5 Hz state stream.
class AtmosphericFluxLayerComponent extends Component
    with HasGameReference<SoilScopeGame> {
  final Map<String, AtmosphericFluxIndicator> _indicators = {};

  void updateState(BiophysicalState state) {
    _syncAtmosphericIndicators(state);
  }

  void _syncAtmosphericIndicators(BiophysicalState state) {
    final soilColumnWidth = SoilScopeGame.soilColumnWidth;
    final surfaceY = game.soilSurfaceY;
    final soilX = game.soilLeftX;
    final desiredKeys = <String>{};

    for (var i = 0; i < state.plants.length; i++) {
      final plant = state.plants[i];
      final plantBase = SceneCoordinateMapper.mapShootPosition(
        soilColumnWidth,
        surfaceY,
      );
      plantBase.x += soilX;

      // baseX is retained in saved plant JSON for compatibility, but it no
      // longer places the plant: every plant is drawn on the plot centre.
      // Alternate sides so overlapping flux curves stay legible.
      final side = i.isEven ? 1.0 : -1.0;
      final visualHeight = SceneCoordinateMapper.plantVisualHeight(plant);
      final canopyY = surfaceY - (visualHeight * 0.8);
      final canopyPos = Vector2(plantBase.x, canopyY);
      final keyPrefix = 'plant:${plant.id}';

      final hasLight = state.solarRadiation > 20.0;
      final lightScale = (state.solarRadiation / 500.0).clamp(0.15, 1.5);
      final co2UptakeFlux = hasLight
          ? (plant.stomatalConductance * 2.0 * lightScale)
          : 0.0;
      final leafRespFlux =
          ((plant.totalBiomass * 0.002) + plant.stomatalConductance * 0.25)
              .clamp(0.05, 1.0);

      _upsert(
        desiredKeys,
        '$keyPrefix:co2-in',
        type: FluxType.co2Uptake,
        isCurved: true,
        startOffset: Offset(180 * side, -60),
        endOffset: Offset.zero,
        position: canopyPos,
        size: Vector2(180, 80),
        fluxValue: co2UptakeFlux,
        priority: 110,
      );
      _upsert(
        desiredKeys,
        '$keyPrefix:h2o-out',
        type: FluxType.h2oTranspiration,
        isCurved: true,
        startOffset: Offset.zero,
        endOffset: Offset(120 * side, -120),
        position: canopyPos,
        size: Vector2(180, 80),
        fluxValue: (plant.actualTranspiration * 5e7).clamp(0.0, 2.0),
        priority: 110,
      );
      _upsert(
        desiredKeys,
        '$keyPrefix:co2-out',
        type: FluxType.co2Emission,
        isCurved: true,
        startOffset: Offset.zero,
        endOffset: Offset(-120 * side, -100),
        position: canopyPos,
        size: Vector2(180, 80),
        fluxValue: leafRespFlux,
        priority: 110,
      );
    }

    final layers = state.profile.layers;
    final topLayer = layers.isNotEmpty ? layers.first : null;
    final soilCo2Flux = topLayer != null
        ? ((topLayer.co2Content - state.atmCO2).clamp(0.0, 2.0) / 0.5).clamp(
            0.0,
            2.0,
          )
        : 0.0;
    final soilO2Flux = topLayer != null
        ? ((8.5 - topLayer.oxygenContent).clamp(0.0, 8.5) / 4.0).clamp(0.0, 2.0)
        : 0.0;
    double maxN2oPool = 0.0;
    double maxDenitFlux = 0.0;
    for (final l in layers) {
      if (l.nitrousOxideContent > maxN2oPool) {
        maxN2oPool = l.nitrousOxideContent;
      }
      if (l.denitrificationRate > maxDenitFlux) {
        maxDenitFlux = l.denitrificationRate;
      }
    }
    final soilN2oFlux = (maxN2oPool * 2.0 + maxDenitFlux * 1e5).clamp(0.0, 2.0);

    _upsert(
      desiredKeys,
      'soil:co2-out',
      type: FluxType.co2Emission,
      isCurved: true,
      startOffset: Offset.zero,
      endOffset: const Offset(-80, -140),
      position: Vector2(soilX + soilColumnWidth * 0.30, surfaceY),
      size: Vector2(100, 140),
      fluxValue: soilCo2Flux,
      priority: 110,
    );
    _upsert(
      desiredKeys,
      'soil:o2-in',
      type: FluxType.o2Diffusion,
      isCurved: true,
      startOffset: const Offset(60, -140),
      endOffset: Offset.zero,
      position: Vector2(soilX + soilColumnWidth * 0.70, surfaceY),
      size: Vector2(100, 140),
      fluxValue: soilO2Flux,
      priority: 110,
    );
    _upsert(
      desiredKeys,
      'soil:n2o-out',
      type: FluxType.n2oEmission,
      isCurved: true,
      startOffset: Offset.zero,
      endOffset: const Offset(40, -140),
      position: Vector2(
        soilX + SceneCoordinateMapper.plotCenterX(soilColumnWidth),
        surfaceY,
      ),
      size: Vector2(100, 140),
      fluxValue: soilN2oFlux,
      priority: 25,
    );

    for (final key in _indicators.keys.toList()) {
      if (desiredKeys.contains(key)) continue;
      _indicators.remove(key)?.removeFromParent();
    }
  }

  void _upsert(
    Set<String> desiredKeys,
    String key, {
    required FluxType type,
    required bool isCurved,
    required Offset startOffset,
    required Offset endOffset,
    required Vector2 position,
    required Vector2 size,
    required double fluxValue,
    required int priority,
  }) {
    desiredKeys.add(key);
    final existing = _indicators[key];
    if (existing != null) {
      existing.updateFlux(
        position: position,
        fluxValue: fluxValue,
        startOffset: startOffset,
        endOffset: endOffset,
      );
      return;
    }

    final indicator = AtmosphericFluxIndicator(
      type: type,
      isCurved: isCurved,
      startOffset: startOffset,
      endOffset: endOffset,
      position: position,
      size: size,
      fluxValue: fluxValue,
    )..priority = priority;
    _indicators[key] = indicator;
    add(indicator);
  }
}
