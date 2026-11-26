import 'dart:math' as math;
import 'package:flame/components.dart';
import 'package:flame/events.dart';
import 'package:material_ui/material_ui.dart' hide PointerMoveEvent;
import '../soil_scope_game.dart';
import '../../../providers/ui_state_provider.dart';
import 'soil_component_mixin.dart';
import 'cycle_highlight_mixin.dart';
import 'animation_clock.dart';
import 'animation_math.dart';
import 'canvas_hit_testing.dart';

/// Visualizes the moving water front during infiltration events.
class WettingFrontComponent extends Component
    with
        HasGameReference<SoilScopeGame>,
        TapCallbacks,
        HoverCallbacks,
        SoilComponentMixin,
        CycleHighlightMixin {
  @override
  Set<ObservationCycle> get memberOfCycles => {ObservationCycle.water};
  final Paint _wetZonePaint = Paint();
  final Paint _glowPaint = Paint()..style = PaintingStyle.stroke;
  final Paint _sharpPaint = Paint()..style = PaintingStyle.stroke;
  final Paint _dropPaint = Paint();

  WettingFrontComponent() : super(priority: 10);

  bool _isPinned = false;
  double _lastFrontY = 0;
  bool _frontVisible = false;

  @override
  void update(double dt) {
    super.update(dt);
    final state = game.displayedState;
    if (state.profile.layers.isEmpty) return;

    // Track the deepest contiguous wet layer (or active infiltration depth)
    // using real horizon depths instead of breaking on layer 0.
    final totalDepth = game.activeProfileThickness > 0
        ? game.activeProfileThickness
        : 1.0;
    var frontY = surfaceY;
    var found = false;
    final hasInfiltration =
        state.precipitation > 0.05 ||
        state.profile.layers.any((l) => l.verticalFlux > 1e-8);
    for (int i = 0; i < state.profile.layers.length; i++) {
      final layer = state.profile.layers[i];
      final porosity = layer.porosity > 0 ? layer.porosity : 0.45;
      final saturation = layer.waterContent / porosity;
      if (saturation > 0.45 && (hasInfiltration || saturation > 0.65)) {
        final depthFraction =
            ((layer.depth + layer.thickness * 0.5) / totalDepth).clamp(0.0, 1.0);
        frontY = surfaceY + depthFraction * soilHeight;
        found = true;
      } else if (found) {
        break;
      }
    }

    _frontVisible = found;
    if (_lastFrontY == 0) _lastFrontY = frontY;

    final mode = game.animationClock.mode;
    if (mode == AnimationMode.history) {
      _lastFrontY = frontY;
      return;
    }
    if (mode != AnimationMode.live) return;

    // Advance in update rather than render so the front moves at one speed
    // regardless of how often the canvas repaints.
    _lastFrontY = dampTowards(
      current: _lastFrontY,
      target: frontY,
      rate: 6.0,
      dt: game.animationClock.visualDt,
    );
  }

  @override
  void render(Canvas canvas) {
    final state = game.displayedState;
    final double zoom = game.camera.viewfinder.zoom;
    final double time = game.currentTime();

    if (state.profile.layers.isEmpty) return;
    if (!_frontVisible && state.precipitation <= 0) return;

    final currentOpacity = cycleOpacity;
    _drawWetZone(
      canvas,
      surfaceY,
      _lastFrontY,
      backgroundX,
      backgroundWidth,
      zoom,
      currentOpacity,
    );
    _drawFractalFrontLine(
      canvas,
      _lastFrontY,
      backgroundX,
      backgroundWidth,
      zoom,
      time,
      currentOpacity,
    );
    _drawDropletIndicators(
      canvas,
      _lastFrontY,
      backgroundX,
      backgroundWidth,
      zoom,
      time,
      currentOpacity,
    );
  }

  /// Rendered droplet indicator positions inside the simulated soil column.
  List<Vector2> dropletPointsAt(double time) {
    final state = game.displayedState;
    if (state.profile.layers.isEmpty) return const [];
    if (!_frontVisible && state.precipitation <= 0) return const [];

    final zoom = game.camera.viewfinder.zoom;
    final points = <Vector2>[];
    for (
      double x = backgroundX + 25;
      x < backgroundX + backgroundWidth;
      x += 65
    ) {
      if (x < simulationX || x > simulationX + simulationWidth) continue;
      final seed = x.toInt();
      final progress = ((time * 0.8 + seed * 0.13) % 2.0) / 2.0;
      final waveYOffset =
          (math.sin(x * 0.02 + time * 0.5) * 12 +
              math.sin(x * 0.08 - time * 1.2) * 5) /
          zoom;
      if (waveYOffset < 0) continue;
      final dropY = _lastFrontY + waveYOffset + (progress * progress) * 40.0;
      points.add(Vector2(x + math.sin(time * 2 + seed) * 2, dropY));
    }
    return points;
  }

  @override
  bool containsLocalPoint(Vector2 point) {
    final tips = dropletPointsAt(game.currentTime());
    if (tips.isEmpty) return false;

    final hitRadius = CanvasHitTesting.worldRadius(
      zoom: game.camera.viewfinder.zoom,
      screenRadius: 12,
      visualWorldRadius: 4,
      minWorld: 4,
      maxWorld: 14,
    );
    for (final tip in tips) {
      if (point.distanceTo(tip) <= hitRadius) return true;
    }
    return false;
  }

  @override
  void onTapUp(TapUpEvent event) {
    _isPinned = !_isPinned;
    _showFrontInfo(pinned: _isPinned);
    event.handled = true;
  }

  @override
  void onHoverEnter() {
    final current = game.ref.read(uIStateProvider);
    if (current == null || !current.isPinned) _showFrontInfo(pinned: false);
  }

  @override
  void onHoverExit() {
    if (!_isPinned) {
      final current = game.ref.read(uIStateProvider);
      if (current == null || !current.isPinned) {
        game.ref.read(uIStateProvider.notifier).setHoverInfo(null);
      }
    }
  }

  void _showFrontInfo({bool pinned = false}) {
    final l = game.l10n;
    final anchorWorld = Vector2(simulationX + simulationWidth / 2, _lastFrontY);
    game.ref
        .read(uIStateProvider.notifier)
        .setHoverInfo(
          HoverInfo(
            title: l.wettingFrontTitle.toUpperCase(),
            description: l.moleculeWaterDesc,
            stats: {
              l.processLabel: l.infiltration,
              l.dynamicsLabel: l.fractalFingering,
              l.stateLabel: l.saturationLabel,
            },
            isPinned: pinned,
            sourceId: 'wetting-front',
            onDismiss: () => _isPinned = false,
            accentColor: const Color(0xFF38BDF8),
            screenPosition: game.worldToScreen(anchorWorld).toOffset(),
          ),
        );
  }

  void _drawWetZone(
    Canvas canvas,
    double surfaceY,
    double frontY,
    double soilX,
    double soilWidth,
    double zoom,
    double cycleOpacity,
  ) {
    if (frontY <= surfaceY) return;
    final rect = Rect.fromLTWH(soilX, surfaceY, soilWidth, frontY - surfaceY);
    final paint = _wetZonePaint
      ..shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [
          Colors.black.withValues(alpha: 0.1 * cycleOpacity),
          const Color(0xFF0EA5E9).withValues(alpha: 0.08 * cycleOpacity),
        ],
      ).createShader(rect);
    canvas.drawRect(rect, paint);
  }

  void _drawFractalFrontLine(
    Canvas canvas,
    double frontY,
    double soilX,
    double soilWidth,
    double zoom,
    double time,
    double cycleOpacity,
  ) {
    final frontPath = Path();
    frontPath.moveTo(soilX, frontY);
    for (double x = soilX; x <= soilX + soilWidth; x += 5) {
      final wave1 = math.sin(x * 0.02 + time * 0.5) * 12;
      final wave2 = math.sin(x * 0.08 - time * 1.2) * 5;
      final wave3 = math.sin(x * 0.2 + time * 3.0) * 2;
      frontPath.lineTo(x, frontY + (wave1 + wave2 + wave3) / zoom);
    }
    // A wide translucent stroke reads as a glow without a blurred pass along
    // the entire soil width.
    final glowPaint = _glowPaint
      ..color = const Color(0xFF0EA5E9).withValues(alpha: 0.16 * cycleOpacity)
      ..strokeWidth = 9.0 / zoom;
    canvas.drawPath(frontPath, glowPaint);
    final sharpPaint = _sharpPaint
      ..color = const Color(0xFF38BDF8).withValues(alpha: 0.8 * cycleOpacity)
      ..strokeWidth = 1.5 / zoom;
    canvas.drawPath(frontPath, sharpPaint);
  }

  void _drawDropletIndicators(
    Canvas canvas,
    double frontY,
    double soilX,
    double soilWidth,
    double zoom,
    double time,
    double cycleOpacity,
  ) {
    final dropPaint = _dropPaint
      ..color = const Color(0xFFE0F2FE).withValues(alpha: 0.7 * cycleOpacity);
    for (double x = soilX + 25; x < soilX + soilWidth; x += 65) {
      final seed = x.toInt();
      final progress = ((time * 0.8 + seed * 0.13) % 2.0) / 2.0;
      final waveYOffset =
          (math.sin(x * 0.02 + time * 0.5) * 12 +
              math.sin(x * 0.08 - time * 1.2) * 5) /
          zoom;
      if (waveYOffset < 0) continue;
      final dropY = frontY + waveYOffset + (progress * progress) * 40.0;
      final alpha = (1.0 - progress).clamp(0.0, 1.0) * 0.8 * cycleOpacity;
      canvas.drawOval(
        Rect.fromCenter(
          center: Offset(x + math.sin(time * 2 + seed) * 2, dropY),
          width: 3.0 / zoom,
          height: (5.0 + progress * 8.0) / zoom,
        ),
        dropPaint..color = const Color(0xFFE0F2FE).withValues(alpha: alpha),
      );
    }
  }
}
