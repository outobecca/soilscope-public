import 'dart:math' as math;
import 'package:material_ui/material_ui.dart';
import '../../providers/tutorial_provider.dart';

class SpotlightPainter extends CustomPainter {
  final TutorialTargetArea target;
  final double animationProgress;
  final bool isMobile;
  final bool useCompactTopBar;
  final double topPadding;
  final double bottomPadding;
  final Color spotlightGlowColor;

  SpotlightPainter({
    required this.target,
    required this.animationProgress,
    required this.isMobile,
    bool? useCompactTopBar,
    this.topPadding = 0.0,
    this.bottomPadding = 0.0,
    this.spotlightGlowColor = const Color(0xFF10B981),
  }) : useCompactTopBar = useCompactTopBar ?? isMobile;

  /// Returns all highlight regions for [target].
  ///
  /// Returning a list allows steps that span two chrome controls (for example
  /// top-right Controls ⚙ and bottom Quick actions ⚡) to spotlight both at
  /// once, while steps with hidden controls (such as Timeline) return empty.
  List<Rect> getTargetRects(Size size) {
    final topBarH = isMobile ? 8.0 : 16.0;
    final topBarV = isMobile ? 8.0 : 16.0;
    final topBarGap = isMobile ? 6.0 : 12.0;
    final topBtnWidth = useCompactTopBar ? 48.0 : 148.0;
    final topBtnHeight = useCompactTopBar ? 48.0 : 44.0;
    final topBtnY = topPadding + topBarV + 8.0;
    final bottomBarCenterY = size.height - bottomPadding - 44.0;

    switch (target) {
      case TutorialTargetArea.welcome:
      case TutorialTargetArea.canvas:
      case TutorialTargetArea.timeline:
        return const [];

      case TutorialTargetArea.inspection:
        return [
          Rect.fromCenter(
            center: Offset(size.width * 0.5, size.height * 0.56),
            width: 190,
            height: 190,
          ),
        ];

      case TutorialTargetArea.dashboard:
        return [
          Rect.fromLTWH(topBarH, topBtnY, topBtnWidth, topBtnHeight),
        ];

      case TutorialTargetArea.controls:
        // Top-right Controls (⚙) + bottom toolbar Quick actions (⚡, 4th of 6).
        final topRight = Rect.fromLTWH(
          size.width - topBarH - topBtnWidth,
          topBtnY,
          topBtnWidth,
          topBtnHeight,
        );
        final quickActionsBtn = Rect.fromCenter(
          center: Offset(size.width * 0.5 + 24.0, bottomBarCenterY),
          width: 52.0,
          height: 52.0,
        );
        return [topRight, quickActionsBtn];

      case TutorialTargetArea.observation:
        // Bottom FlutterQuickActions pill: 6 × 48 dp buttons + 16 dp padding.
        return [
          Rect.fromCenter(
            center: Offset(size.width * 0.5, bottomBarCenterY),
            width: math.min(size.width - 24.0, 312.0),
            height: 58.0,
          ),
        ];

      case TutorialTargetArea.gamification:
        final sideReserve = topBarH + topBtnWidth + topBarGap;
        final barWidth = math.max(120.0, size.width - sideReserve * 2);
        final barHeight = isMobile ? 86.0 : 62.0;
        return [
          Rect.fromLTWH(
            sideReserve,
            topPadding + topBarV,
            barWidth,
            barHeight,
          ),
        ];
    }
  }

  Rect? getTargetRect(Size size) {
    final rects = getTargetRects(size);
    return rects.isEmpty ? null : rects.first;
  }

  @override
  void paint(Canvas canvas, Size size) {
    final targetRects = getTargetRects(size);

    // Dark backdrop overlay
    final bgPaint = Paint()..color = Colors.black.withValues(alpha: 0.74);

    if (targetRects.isEmpty) {
      canvas.drawRect(Rect.fromLTWH(0, 0, size.width, size.height), bgPaint);
      return;
    }

    // Save layer to allow PorterDuff clear blending
    canvas.saveLayer(Rect.fromLTWH(0, 0, size.width, size.height), Paint());

    // 1. Draw full dark screen
    canvas.drawRect(Rect.fromLTWH(0, 0, size.width, size.height), bgPaint);

    // 2. Clear cut-outs with rounded rects
    final clearPaint = Paint()..blendMode = BlendMode.clear;
    for (final targetRect in targetRects) {
      final rrect = RRect.fromRectAndRadius(
        targetRect.inflate(8),
        const Radius.circular(20),
      );
      canvas.drawRRect(rrect, clearPaint);
    }

    canvas.restore();

    // 3. Draw animated glowing highlight borders around each target
    final pulseScale = 1.0 + (math.sin(animationProgress * math.pi * 2) * 0.04);
    final glowPaint = Paint()
      ..color = spotlightGlowColor.withValues(
        alpha: 0.6 + 0.3 * math.sin(animationProgress * math.pi * 2),
      )
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.5
      ..maskFilter = const MaskFilter.blur(BlurStyle.solid, 6);

    final ambientPaint = Paint()
      ..color = spotlightGlowColor.withValues(alpha: 0.25)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5;

    for (final targetRect in targetRects) {
      final borderRRect = RRect.fromRectAndRadius(
        targetRect.inflate(8 * pulseScale),
        const Radius.circular(20),
      );

      canvas.drawRRect(borderRRect, glowPaint);
      canvas.drawRRect(borderRRect.inflate(4), ambientPaint);

      // Target beacon pointer for specific interactive targets
      if (target == TutorialTargetArea.inspection ||
          target == TutorialTargetArea.dashboard ||
          target == TutorialTargetArea.controls) {
        _drawBeacon(canvas, targetRect.center, animationProgress);
      }
    }
  }

  void _drawBeacon(Canvas canvas, Offset center, double progress) {
    final rippleRadius = 16.0 + (progress * 24.0);
    final rippleAlpha = (1.0 - progress).clamp(0.0, 1.0) * 0.5;

    final ripplePaint = Paint()
      ..color = spotlightGlowColor.withValues(alpha: rippleAlpha)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.0;

    canvas.drawCircle(center, rippleRadius, ripplePaint);

    final dotPaint = Paint()
      ..color = Colors.white
      ..style = PaintingStyle.fill;
    canvas.drawCircle(center, 3.5, dotPaint);
  }

  @override
  bool shouldRepaint(covariant SpotlightPainter oldDelegate) {
    return oldDelegate.target != target ||
        oldDelegate.animationProgress != animationProgress ||
        oldDelegate.isMobile != isMobile ||
        oldDelegate.useCompactTopBar != useCompactTopBar ||
        oldDelegate.topPadding != topPadding ||
        oldDelegate.bottomPadding != bottomPadding ||
        oldDelegate.spotlightGlowColor != spotlightGlowColor;
  }
}
