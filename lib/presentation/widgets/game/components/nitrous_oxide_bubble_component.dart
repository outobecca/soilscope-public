import 'dart:math' as math;
import 'package:flame/components.dart';
import 'package:flame/events.dart';
import 'package:material_ui/material_ui.dart' hide PointerMoveEvent;
import '../soil_scope_game.dart';
import '../../../providers/ui_state_provider.dart';
import '../../../../core/nitrogen_forms.dart';

/// Visualizes nitrous oxide (N2O) escaping the soil surface under anaerobic conditions.
class NitrousOxideBubbleComponent extends Component
    with HasGameReference<SoilScopeGame>, TapCallbacks, HoverCallbacks {
  final Paint _shadowPaint = Paint();
  final Paint _bodyPaint = Paint();
  final Paint _highlightPaint = Paint();

  NitrousOxideBubbleComponent() : super(priority: 15);

  @override
  void render(Canvas canvas) {
    final state = game.displayedState;
    final double time = game.currentTime();
    final surfaceY = game.soilSurfaceY;
    final soilX = game.soilLeftX;
    final soilWidth = SoilScopeGame.soilColumnWidth;

    if (state.profile.layers.isEmpty) return;

    // Gate and scale N2O bubble emission by live denitrification / N2O pool
    // across the profile (not merely low airFilledPorosity when NO3 == 0).
    double maxN2o = 0.0;
    double maxDenitFlux = 0.0;
    for (final layer in state.profile.layers) {
      if (layer.nitrousOxideContent > maxN2o) maxN2o = layer.nitrousOxideContent;
      final flux = layer.denitrificationRate * layer.nitrateContent;
      if (flux > maxDenitFlux) maxDenitFlux = flux;
    }
    final double emissionSignal = math.max(
      (maxN2o / 1e-4).clamp(0.0, 1.0),
      (maxDenitFlux / 1e-5).clamp(0.0, 1.0),
    );
    if (emissionSignal <= 0.02) return;

    final nitrogenMode =
        game.ref.read(activeCycleProvider) == ObservationCycle.nitrogen;
    final gasColor = nitrogenMode
        ? NitrogenForm.nitrousOxide.color
        : Colors.blueGrey;

    // Rising micro-bubbles scaled to live emission signal.
    final bubbleCount = (3 + (emissionSignal * 9).round()).clamp(3, 12);
    for (int i = 0; i < bubbleCount; i++) {
      final x = soilX + (i + 1) * (soilWidth / 13);
      final phase = (time * 0.6 + i * 0.15) % 1.0;
      final y = surfaceY - phase * 70;
      final drift = math.sin(time * 2 + i) * 15;
      final pos = Offset(x + drift, y);
      final radius = 2 + phase * 6;
      final alpha = (1.0 - phase);

      // 1. Shadow
      canvas.drawCircle(pos + const Offset(1, 1), radius, _shadowPaint..color = Colors.black.withValues(alpha: 0.1 * alpha));

      if (nitrogenMode) {
        canvas.drawCircle(
          pos,
          radius * 2.0,
          Paint()
            ..color = gasColor.withValues(alpha: 0.22 * alpha)
            ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 6),
        );
      }

      // 2. Body
      canvas.drawCircle(
        pos,
        radius,
        _bodyPaint
          ..color = gasColor.withValues(alpha: (nitrogenMode ? 0.7 : 0.4) * alpha),
      );
      
      // 3. Highlight (Shaded look)
      canvas.drawCircle(
        pos - Offset(radius * 0.3, radius * 0.3),
        radius * 0.4,
        _highlightPaint..color = Colors.white.withValues(alpha: 0.5 * alpha),
      );
    }
  }

  bool _isPinned = false;

  @override
  bool containsLocalPoint(Vector2 point) {
    final state = game.displayedState;
    if (state.profile.layers.isEmpty) return false;
    final topLayer = state.profile.layers.first;
    final double airFilledPorosity = (topLayer.porosity - topLayer.waterContent).clamp(0.0, 1.0);
    final double fWaterAerobic = airFilledPorosity > 0.05 ? 1.0 : (airFilledPorosity / 0.05);
    final double fWaterAnaerobic = 1.0 - fWaterAerobic;
    // Only capture hover/taps when bubbles are actively being emitted
    if (fWaterAnaerobic <= 0.5) return false;

    final soilX = game.soilLeftX;
    final soilWidth = SoilScopeGame.soilColumnWidth;
    final surfaceY = game.soilSurfaceY;
    return point.y <= surfaceY &&
        point.y >= surfaceY - 80 &&
        point.x >= soilX &&
        point.x <= soilX + soilWidth;
  }

  @override
  void onTapUp(TapUpEvent event) {
    _isPinned = !_isPinned;
    _showN2OInfo(pinned: _isPinned);
    event.handled = true;
  }

  @override
  void onHoverEnter() {
    final current = game.ref.read(uIStateProvider);
    if (current == null || !current.isPinned) {
      _showN2OInfo(pinned: false);
    }
  }

  @override
  void onHoverExit() {
    if (!_isPinned) {
      game.ref.read(uIStateProvider.notifier).clearUnpinnedHover();
    }
  }

  void _showN2OInfo({bool pinned = false}) {
    final l = game.l10n;
    final soilX = game.soilLeftX;
    final soilWidth = SoilScopeGame.soilColumnWidth;
    final surfaceY = game.soilSurfaceY;
    final anchorWorld = Vector2(soilX + soilWidth / 2, surfaceY - 40);

    game.ref.read(uIStateProvider.notifier).setHoverInfo(
      HoverInfo(
        title: l.moleculeNitrousOxideTitle,
        description: l.moleculeNitrousOxideDesc,
        accentColor: Colors.pinkAccent,
        isPinned: pinned,
        sourceId: 'nitrous-oxide-bubbles',
        onDismiss: () => _isPinned = false,
        screenPosition: game.worldToScreen(anchorWorld).toOffset(),
      ),
    );
  }
}
