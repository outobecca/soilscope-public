import 'dart:math' as math;
import 'package:flame/components.dart';
import 'package:material_ui/material_ui.dart' hide PointerMoveEvent;
import '../soil_scope_game.dart';
import 'soil_component_mixin.dart';
import 'selection_node_component.dart';
import 'animation_math.dart';
import 'visual_seed.dart';

/// Animated weather component handling rain particles, sky colors, and clouds.
class WeatherComponent extends PositionComponent
    with HasGameReference<SoilScopeGame>, SoilComponentMixin {
  final List<_RainDrop> _rainDrops = [];
  final List<_Cloud> _clouds = [];
  final math.Random _random = visualRandom(const ['weather']);
  final bool animated;
  double _visualPrecipitation = 0.0;

  WeatherComponent({
    required Vector2 size,
    required Vector2 position,
    this.animated = true,
  }) : super(size: size, position: position, priority: -1);

  @override
  Future<void> onLoad() async {
    await super.onLoad();
    _initClouds();

    // Expand to cover the full visual background area
    size.x = SoilScopeGame.visualColumnWidth;
    position.x =
        -SoilScopeGame.visualColumnWidth / 2 + SoilScopeGame.logicalSize.x / 2;

    _addAtmosphereNode();
  }

  void _addAtmosphereNode() {
    add(
      SelectionNodeComponent(
        nodeType: SelectionNodeType.atmosphere,
        title: game.l10n.atmosphere.toUpperCase(),
        description: game.l10n.atmosphereDesc,
        accentColor: Colors.cyanAccent,
        icon: Icons.cloud_rounded,
        position: Vector2(
          game.soilLeftX + 60 - position.x,
          100,
        ), // Gutter position
        statsProvider: () {
          final state = game.simulationState;
          if (state == null) return null;
          return {
            game.l10n.temperature:
                '${(state.airTemperature - 273.15).toStringAsFixed(1)} °C',
            game.l10n.relativeHumidity:
                '${((state.relativeHumidity) * 100).toStringAsFixed(0)}%',
            game.l10n.precipitation.toUpperCase():
                '${(state.precipitation).toStringAsFixed(1)} mm/h',
          };
        },
      ),
    );
  }

  void _initClouds() {
    _clouds.clear();
    // Use backgroundWidth for wide cloud distribution
    final width = backgroundWidth;
    final startX = backgroundX;
    _clouds.add(
      _Cloud(pos: Vector2(startX + width * 0.2, 50), radius: 80, speed: 12),
    );
    _clouds.add(
      _Cloud(pos: Vector2(startX + width * 0.6, 30), radius: 100, speed: 8),
    );
    _clouds.add(
      _Cloud(pos: Vector2(startX + width * 0.9, 80), radius: 60, speed: 18),
    );
  }

  @override
  void onGameResize(Vector2 size) {
    super.onGameResize(size);
    // Expand significantly to cover camera panning
    this.size.x = game.size.x / (game.camera.viewfinder.zoom.clamp(0.1, 1.0));
  }

  @override
  void update(double dt) {
    super.update(dt);
    final state = game.simulationState;
    if (state == null || !game.animationClock.isLive || !state.isRunning) {
      return;
    }

    // Reposition to follow camera horizontally
    position.x = game.camera.viewfinder.position.x - size.x / 2;

    // Rain density follows the user's precipitation input through a short
    // visual fade instead of snapping every drop count on the next frame.
    _visualPrecipitation = dampTowards(
      current: _visualPrecipitation,
      target: state.precipitation.clamp(0.0, 50.0),
      rate: 2.5,
      dt: dt,
    );

    final precip = _visualPrecipitation;
    final width = size.x;
    final startX = 0.0; // Local to component

    // Manage rain across full width
    if (precip > 0.01) {
      final desiredCount = (precip * 150).clamp(0, 500).toInt();
      while (_rainDrops.length < desiredCount) {
        _rainDrops.add(
          _RainDrop(
            position: Vector2(
              startX + _random.nextDouble() * width,
              -_random.nextDouble() * 200,
            ),
            speed: 250 + _random.nextDouble() * 150,
            length: 6 + _random.nextDouble() * 8,
          ),
        );
      }
      if (_rainDrops.length > desiredCount) {
        _rainDrops.removeRange(0, _rainDrops.length - desiredCount);
      }
    } else {
      _rainDrops.clear();
    }

    for (final drop in _rainDrops) {
      drop.position.y += drop.speed * dt;
      if (drop.position.y > size.y + 500) {
        // Allow fall below surface visually
        drop.position.y = -drop.length;
        drop.position.x = startX + _random.nextDouble() * width;
      }
    }

    // Manage clouds across full width
    for (final cloud in _clouds) {
      cloud.pos.x += cloud.speed * dt;
      if (cloud.pos.x - cloud.radius > width) cloud.pos.x = -cloud.radius;
    }
  }

  @override
  void render(Canvas canvas) {
    super.render(canvas);
    final state = game.simulationState;
    if (state == null) return;

    // 1. Sky Gradient is now handled by SkyBackgroundComponent in screen-space.
    // This component only handles atmospheric entities (rain, clouds).

    // 2. Clouds
    final cloudAlpha = 0.08 + 0.08 * _visualPrecipitation.clamp(0.0, 1.0);
    final cloudPaint = Paint()
      ..color = Colors.white.withValues(alpha: cloudAlpha);

    if (_clouds.isNotEmpty) {
      // A 30 px Gaussian blur over a cloud band spanning the viewport was a
      // large offscreen pass. Two batched fill layers give the same soft
      // silhouette at a fraction of the raster cost.
      final cloudCore = Path();
      final cloudHalo = Path();
      for (final cloud in _clouds) {
        final center = cloud.pos.toOffset();
        for (int i = 0; i < 5; i++) {
          final offX = math.cos(i * 1.25) * cloud.radius * 0.4;
          final offY = math.sin(i * 1.25) * cloud.radius * 0.15;
          cloudCore.addOval(
            Rect.fromCircle(
              center: center + Offset(offX, offY),
              radius: cloud.radius * 0.6,
            ),
          );
          cloudHalo.addOval(
            Rect.fromCircle(
              center: center + Offset(offX, offY),
              radius: cloud.radius * 0.85,
            ),
          );
        }
      }
      canvas.drawPath(
        cloudHalo,
        cloudPaint..color = Colors.white.withValues(alpha: cloudAlpha * 0.4),
      );
      canvas.drawPath(
        cloudCore,
        cloudPaint..color = Colors.white.withValues(alpha: cloudAlpha),
      );
    }

    // 3. Rain
    if (_rainDrops.isNotEmpty) {
      final rainPaint = Paint()
        ..color = const Color(0xFF38BDF8).withValues(alpha: 0.4)
        ..strokeWidth = 1.2;
      for (final drop in _rainDrops) {
        canvas.drawLine(
          drop.position.toOffset(),
          (drop.position + Vector2(0, drop.length)).toOffset(),
          rainPaint,
        );
      }
    }
  }

}

class _RainDrop {
  final Vector2 position;
  final double speed;
  final double length;
  _RainDrop({
    required this.position,
    required this.speed,
    required this.length,
  });
}

class _Cloud {
  final Vector2 pos;
  final double radius;
  final double speed;
  _Cloud({required this.pos, required this.radius, required this.speed});
}
