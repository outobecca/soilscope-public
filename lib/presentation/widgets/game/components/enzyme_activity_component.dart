import 'dart:math' as math;
import 'package:flame/components.dart';
import 'package:material_ui/material_ui.dart' hide PointerMoveEvent;
import '../soil_scope_game.dart';
import '../../../../domain/models/biophysical_state.dart';
import 'animated_microbe_component.dart';
import 'biological_entities_component.dart';
import 'scene_coordinate_mapper.dart';
import 'selection_node_component.dart';
import 'simulation_animation_layer_component.dart';
import 'animation_math.dart';
import 'visual_seed.dart';

/// Visualizes enzyme activity (ripples) emanating from microbes and root tips.
/// Anchored to biological hotspots for causal realism.
class EnzymeActivityComponent extends PositionComponent
    with HasGameReference<SoilScopeGame> {
  final List<_EnzymeWave> _waves = [];
  final math.Random _random = visualRandom(const ['enzyme-activity']);
  final RateAccumulator _spawnAccumulator = RateAccumulator();

  EnzymeActivityComponent() : super(priority: 6);

  /// Returns the current coordinates of all active enzyme ripples.
  /// Used by AnimationLayer to sync with physics isolate.
  Iterable<Vector2> get activeWavePositions => _waves.map((w) => w.position);

  @override
  void update(double dt) {
    super.update(dt);
    final state = game.simulationState;
    if (state == null || !game.animationClock.isLive || !state.isRunning) {
      return;
    }

    // Spawning tied to microbial population and metabolic potential
    final totalBiomass = state.profile.layers.fold<double>(
      0,
      (sum, l) => sum + l.microbialBiomass,
    );
    final avgEps =
        state.profile.layers.fold<double>(0, (sum, l) => sum + l.epsContent) /
        state.profile.layers.length;

    // Higher biomass [mg C/kg] and EPS -> more frequent ripples
    final spawnInterval = (1.5 / ((totalBiomass / 300.0) + 0.2)).clamp(
      0.4,
      3.0,
    );

    if (_spawnAccumulator.consume(dt, 1.0 / spawnInterval) > 0) {
      _spawnEnzymeAtHotspot(state, avgEps);
    }

    for (final wave in _waves) {
      wave.update(dt);
    }
    _waves.removeWhere((w) => w.isDone);
  }

  void _spawnEnzymeAtHotspot(BiophysicalState state, double intensity) {
    if (_waves.length > 30) return;

    final animLayer = game.world.children
        .whereType<SimulationAnimationLayerComponent>()
        .firstOrNull;
    final biologicalEntities = animLayer?.children
        .whereType<BiologicalEntitiesComponent>()
        .firstOrNull;
    final microbes =
        biologicalEntities?.children
            .whereType<AnimatedMicrobeComponent>()
            .toList() ??
        const <AnimatedMicrobeComponent>[];
    final rootTips = [
      for (final plant in state.plants)
        for (final node in plant.rootSystem.where((n) => n.isTip))
          (plant: plant, node: node),
    ];

    if (microbes.isNotEmpty && _random.nextDouble() < 0.7) {
      final m = microbes[_random.nextInt(microbes.length)];
      _waves.add(
        _EnzymeWave(
          position: m.position.clone(),
          type: _EnzymeType.values[_random.nextInt(_EnzymeType.values.length)],
          intensity: (0.5 + intensity * 2.0).clamp(0.5, 2.0),
        ),
      );
    } else if (rootTips.isNotEmpty) {
      final picked = rootTips[_random.nextInt(rootTips.length)];
      final tip = picked.node;
      final soilWidth = SoilScopeGame.soilColumnWidth;
      final soilX = game.soilLeftX;

      final tipX =
          SceneCoordinateMapper.mapRootX(
            tip.x,
            soilWidth,
          ) +
          soilX;
      final tipY =
          game.soilSurfaceY +
          SceneCoordinateMapper.mapRootY(tip.z, 0, game.soilColumnHeight);

      _waves.add(
        _EnzymeWave(
          position: Vector2(tipX, tipY),
          type: _EnzymeType.phosphatase,
          intensity: 0.8 * (1.0 + intensity),
        ),
      );
    }
  }

  @override
  void onMount() {
    super.onMount();
    _addEnzymeNode();
  }

  void _addEnzymeNode() {
    add(
      SelectionNodeComponent(
        nodeType: SelectionNodeType.enzymes,
        title: game.l10n.enzymesTitle.toUpperCase(),
        description: game.l10n.enzymesDesc,
        accentColor: Colors.purpleAccent,
        icon: Icons.auto_awesome_motion_rounded,
        position: Vector2(game.soilLeftX + 100, game.soilSurfaceY + 60),
        statsProvider: () {
          final state = game.simulationState;
          if (state == null) return null;
          return {
            game.l10n.kineticsLabel: 'Michaelis-Menten',
            game.l10n.responseLabel: 'Q10 & pH',
            game.l10n.type: game.l10n.biogeochemical,
          };
        },
      ),
    );
  }

  @override
  void render(Canvas canvas) {
    final zoom = game.camera.viewfinder.zoom;
    // Enzymes are microscopic details, only show when zoomed in
    if (zoom < 1.15) return;

    for (final wave in _waves) {
      final color = _getEnzymeColor(
        wave.type,
      ).withValues(alpha: wave.alpha * 0.4);

      _drawOrganicRipple(
        canvas,
        wave.position,
        wave.radius,
        wave.alpha,
        color,
        zoom,
      );

      // Central Metabolic Core removed to avoid double visualization with microbes

      if (wave.radius > 20) {
        _drawOrganicRipple(
          canvas,
          wave.position,
          wave.radius * 0.7,
          wave.alpha * 0.5,
          color,
          zoom,
          seedOffset: 1.5,
        );
      }
    }
  }

  void _drawOrganicRipple(
    Canvas canvas,
    Vector2 center,
    double radius,
    double alpha,
    Color color,
    double zoom, {
    double seedOffset = 0,
  }) {
    final path = Path();
    const points = 16;
    final time = game.currentTime();

    for (int i = 0; i <= points; i++) {
      final angle = (i / points) * math.pi * 2;
      final distortion =
          math.sin(angle * 3 + time * 2 + seedOffset) * (radius * 0.15) +
          math.cos(angle * 5 - time * 1.5) * (radius * 0.08);

      final r = radius + distortion;
      final x = center.x + math.cos(angle) * r;
      final y = center.y + math.sin(angle) * r;

      if (i == 0) {
        path.moveTo(x, y);
      } else {
        path.lineTo(x, y);
      }
    }
    path.close();

    final paint = Paint()
      ..color = color.withValues(alpha: alpha * 0.3)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.0 / zoom
      ..maskFilter = MaskFilter.blur(BlurStyle.normal, 2 / zoom);

    canvas.drawPath(path, paint);

    canvas.drawPath(
      path,
      Paint()
        ..color = Colors.white.withValues(alpha: alpha * 0.2)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.5 / zoom,
    );
  }

  Color _getEnzymeColor(_EnzymeType type) {
    return switch (type) {
      _EnzymeType.urease => Colors.purpleAccent,
      _EnzymeType.phosphatase => Colors.orangeAccent,
      _EnzymeType.cellulase => Colors.greenAccent,
      _EnzymeType.protease => Colors.redAccent,
    };
  }
}

enum _EnzymeType { urease, phosphatase, cellulase, protease }

class _EnzymeWave {
  Vector2 position;
  final _EnzymeType type;
  final double intensity;
  double lifetime = 0;
  final double maxLifetime = 2.5;

  _EnzymeWave({
    required this.position,
    required this.type,
    required this.intensity,
  });

  void update(double dt) {
    lifetime += dt;
  }

  double get radius => 5 + lifetime * 25 * intensity;
  double get alpha {
    double fadeOut = (1 - lifetime / maxLifetime).clamp(0.0, 1.0);
    double fadeIn = (lifetime / 0.2).clamp(0.0, 1.0);
    return math.min(fadeIn, fadeOut);
  }

  bool get isDone => lifetime >= maxLifetime;
}
