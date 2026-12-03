import 'dart:math' as math;
import 'package:flame/components.dart';
import 'package:material_ui/material_ui.dart';
import '../soil_scope_game.dart';
import '../../../providers/simulation_session_provider.dart';
import '../../../providers/ui_state_provider.dart';
import '../../../../domain/models/biophysical_state.dart';

enum MagnifierType { leaf, stem, root, rhizosphere, microbe, soilStructure, apicalMeristem }

/// High-fidelity microscope (Nanovision) component.
/// Provides detailed cross-sectional visualization of biophysical processes.
class ProcessMagnifierComponent extends PositionComponent
    with HasGameReference<SoilScopeGame> {

  final Paint _sharedFillPaint = Paint()..style = PaintingStyle.fill;
  final Paint _glowPaint = Paint();
  final Paint _circlePaint = Paint();
  final Paint _blurSimPaint = Paint();
  final Paint _borderPaint = Paint()..style = PaintingStyle.stroke..strokeWidth = 6.0;
  final Paint _scanlinePaint = Paint()..style = PaintingStyle.stroke..strokeWidth = 2.0;
  final Paint _epiPaint = Paint()..style = PaintingStyle.fill;
  final Paint _wallPaint = Paint()..style = PaintingStyle.stroke..strokeWidth = 1.0;
  final Paint _palisadePaint = Paint();
  final Paint _cpPaint = Paint();
  final Paint _spongyPaint = Paint();
  final Paint _bundleFillPaint = Paint()..style = PaintingStyle.fill;
  final Paint _bundleStrokePaint = Paint()..style = PaintingStyle.stroke..strokeWidth = 2.0;
  final Paint _guardPaint = Paint();
  final Paint _cortexPaint = Paint()..style = PaintingStyle.stroke..strokeWidth = 8.0;
  final Paint _pithPaint = Paint();
  final Paint _texturePaint = Paint()..style = PaintingStyle.stroke;
  final Paint _phloemPaint = Paint();
  final Paint _xylemPaint = Paint();
  final Paint _xylemParticlePaint = Paint();
  final Paint _rootCortexPaint = Paint();
  final Paint _rootCortexStrokePaint = Paint()..style = PaintingStyle.stroke..strokeWidth = 3.0;
  final Paint _cortexRingPaint = Paint()..style = PaintingStyle.stroke..strokeWidth = 1.0;
  final Paint _endodermisPaint = Paint()..style = PaintingStyle.stroke..strokeWidth = 5.0;
  final Paint _stelePaint = Paint();
  final Paint _xylemStarPaint = Paint();
  final Paint _phloemClusterPaint = Paint();
  final Paint _hairPaint = Paint()..style = PaintingStyle.stroke..strokeWidth = 1.0;
  final Paint _flowPaint = Paint();
  final Paint _clayPaint = Paint();
  final Paint _cpLinePaint = Paint()..style = PaintingStyle.stroke..strokeWidth = 1.5;
  final Paint _ammoniumPaint = Paint();
  final Paint _glowCirclePaint = Paint();
  final Paint _ionPaint = Paint();
  final Paint _bacPaint = Paint();
  final Paint _fPathPaint = Paint()..style = PaintingStyle.stroke..strokeWidth = 2.0;
  final Paint _dnaPaint = Paint()..style = PaintingStyle.stroke..strokeWidth = 1.0;
  final Paint _enzymePaint = Paint();
  final Paint _domePaint = Paint()..style = PaintingStyle.fill;
  final Paint _wallDomePaint = Paint()..style = PaintingStyle.stroke..strokeWidth = 1.0;
  final Paint _primPaint = Paint();
  final Paint _cellPaint = Paint();
  final Paint _cellDotPaint = Paint();
  final Paint _apPaint = Paint();
  final Paint _clayStructPaint = Paint()..style = PaintingStyle.stroke..strokeWidth = 1.0;
  final Paint _sandPaint = Paint();
  final Paint _labelShadowPaint = Paint()..maskFilter = const MaskFilter.blur(BlurStyle.normal, 3);
  final Paint _labelBgPaint = Paint();
  final Paint _labelBorderPaint = Paint()..style = PaintingStyle.stroke..strokeWidth = 0.5;
  final Paint _badgeBgPaint = Paint();
  final Paint _linePaint = Paint()..strokeWidth = 1.0;
  final Paint _bgRectPaint = Paint();
  final Paint _titleBgPaint = Paint();
  final Paint _titleBorderPaint = Paint()..style = PaintingStyle.stroke..strokeWidth = 1.0;
  final Paint _beamPaint = Paint()..strokeWidth = 1.5..strokeCap = StrokeCap.round;
  final Paint _targetPaint = Paint()..style = PaintingStyle.stroke..strokeWidth = 1.0;

  final MagnifierType type;
  final double radius = 120.0;
  double _opacity = 0.0;
  double _scale = 0.0;
  double _microscopeTime = 0.0;
  bool isVisible = false;

  @visibleForTesting
  double get opacity => _opacity;

  /// Responsive scale factor so the circular lens and its callout labels fit
  /// comfortably on narrow phone viewports without clipping or colliding with
  /// the top HUD and bottom toolbar.
  double get _viewportScale {
    final vp = game.camera.viewport.size;
    if (vp.x <= 0 || vp.x >= 700) return 1.0;
    final byWidth = (vp.x - 32) / 360.0;
    final byHeight = (vp.y - 260) / 300.0;
    return math.min(byWidth, byHeight).clamp(0.68, 0.92);
  }

  @visibleForTesting
  double get effectiveRadius => radius * _viewportScale;
  
  // Reference to the world hotspot for orientation
  Vector2? hotspotWorldPosition;

  ProcessMagnifierComponent({
    required this.type,
    required Vector2 position,
    this.hotspotWorldPosition,
  }) : super(
         position: position,
         size: Vector2.all(300.0),
         anchor: Anchor.center,
         priority: 200,
       );

  void setHotspot(Vector2 worldPosition) {
    hotspotWorldPosition = worldPosition;
  }

  @override
  void onGameResize(Vector2 size) {
    super.onGameResize(size);
    this.size = Vector2.all(300.0);
  }

  @override
  void render(Canvas canvas) {
    if (_opacity <= 0) return;

    final center = Offset(size.x / 2, size.y / 2);
    final double vpScale = _viewportScale;
    final double renderScale = _scale * vpScale;

    // 0. Projection Beam (Orientation Linkage)
    if (_opacity > 0.1 && hotspotWorldPosition != null) {
      _drawProjectionBeam(canvas, center, hotspotWorldPosition!);
    }

    // 1. Outer glow: two fills avoid a 25 px offscreen blur over the lens.
    canvas.drawCircle(
      center,
      (radius + 45) * renderScale,
      _glowPaint
        ..maskFilter = null
        ..color = const Color(0xFF38BDF8).withValues(alpha: _opacity * 0.05),
    );
    canvas.drawCircle(
      center,
      (radius + 15) * renderScale,
      _glowPaint
        ..color = const Color(0xFF38BDF8).withValues(alpha: _opacity * 0.10),
    );

    // 2. Main Glass Circle
    final double scaledRadius = radius * vpScale;
    final circleRect = Rect.fromCircle(center: center, radius: scaledRadius);
    canvas.drawCircle(
      center,
      radius * renderScale,
      _circlePaint
        ..shader = LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            const Color(0xFF1E293B).withValues(alpha: _opacity * 0.98),
            const Color(0xFF0F172A).withValues(alpha: _opacity * 0.98),
          ],
        ).createShader(circleRect),
    );
    
    // Backdrop blur effect (Simulation)
    // In Flame, we can't easily use BackdropFilter inside canvas clip, 
    // but we can simulate it with a darker, slightly textured base.
    final blurSimPaint = _blurSimPaint
      ..maskFilter = null
      ..color = Colors.black.withValues(alpha: _opacity * 0.22);
    canvas.drawCircle(center, radius * renderScale, blurSimPaint);
    
    // Magnification Level Badge
    final magLevel = switch (type) {
      MagnifierType.leaf => '400x',
      MagnifierType.stem => '200x',
      MagnifierType.root => '400x',
      MagnifierType.rhizosphere => '600x',
      MagnifierType.microbe => '1200x',
      MagnifierType.soilStructure => '250x',
      MagnifierType.apicalMeristem => '800x',
    };
    _drawMagnificationBadge(canvas, center, magLevel);

    // Glossy shine
    canvas.drawCircle(
      center,
      (radius - 5) * renderScale,
      _circlePaint
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Colors.white.withValues(alpha: 0.1), Colors.transparent],
        ).createShader(circleRect),
    );

    // Premium Border
    final borderPaint = _borderPaint
      ..shader = LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [
          const Color(0xFF38BDF8).withValues(alpha: _opacity),
          const Color(0xFF0EA5E9).withValues(alpha: _opacity * 0.5),
          const Color(0xFF38BDF8).withValues(alpha: _opacity),
        ],
      ).createShader(circleRect);
    canvas.drawCircle(center, radius * renderScale, borderPaint);

    // 3. Detailed Anatomy (Clipped)
    canvas.save();
    final clipPath = Path()
      ..addOval(Rect.fromCircle(center: center, radius: radius * renderScale));
    canvas.clipPath(clipPath);
    // Scale anatomy with the magnifier
    canvas.save();
    canvas.translate(center.dx, center.dy);
    canvas.scale(renderScale);
    canvas.translate(-center.dx, -center.dy);
    _drawDetailedAnatomy(canvas, center);
    canvas.restore();
    canvas.restore();

    // 4. Labels, Pointers & Unclipped Live Readout Pill
    if (_scale > 0.8) {
      _drawAnatomyLabels(canvas, center);
      final state = game.simulationState;
      if (state != null && state.profile.layers.isNotEmpty) {
        _drawValueLabel(canvas, center, _liveReadoutText(state));
      }
    }

    // Scanning line effect
    if (_opacity > 0.1) {
       final scanlinePaint = (_scanlinePaint..color = Colors.cyanAccent.withValues(alpha: 0.1 * _opacity));
       final yPos = center.dy - (radius * renderScale) + (_scanlineOffset / 240) * (radius * 2 * renderScale);
       canvas.drawLine(
         Offset(center.dx - radius * renderScale * 0.8, yPos),
         Offset(center.dx + radius * renderScale * 0.8, yPos),
         scanlinePaint,
       );
    }
  }

  void _drawDetailedAnatomy(Canvas canvas, Offset center) {
    // The simulation clock freezes while an inspection card is pinned, but
    // the microscope should keep animating as its own live UI view.
    final double time = _microscopeTime;
    final state = game.simulationState;
    if (state == null) return;

    switch (type) {
      case MagnifierType.leaf:
        _drawLeafDetail(canvas, center, time, state);
        break;
      case MagnifierType.stem:
        _drawStemDetail(canvas, center, time, state);
        break;
      case MagnifierType.root:
        _drawRootDetail(canvas, center, time, state);
        break;
      case MagnifierType.rhizosphere:
        _drawRhizosphereDetail(canvas, center, time, state);
        break;
      case MagnifierType.microbe:
        _drawMicrobeDetail(canvas, center, time, state);
        break;
      case MagnifierType.soilStructure:
        _drawSoilStructureDetail(canvas, center, time, state);
        break;
      case MagnifierType.apicalMeristem:
        _drawApicalMeristemDetail(canvas, center, time, state);
        break;
    }
  }

  void _drawLeafDetail(Canvas canvas, Offset center, double time, BiophysicalState state) {
    final plant = state.plants.isNotEmpty ? state.plants.first : state.plant;
    // activity is currently unused, but kept logic for potential future use if needed
    // final activity = plant.turgorPressure.clamp(0.1, 1.0);
    final double w = radius * 1.8;

    final nContent = state.profile.layers.first.nitrateContent + state.profile.layers.first.ammoniumContent;
    final isDeficient = nContent < 15.0;
    final isLowPar = state.solarRadiation < 200.0;

    // 1. Upper Epidermis
    final epiPaint = (_epiPaint..color = isDeficient
        ? Colors.amber.shade100.withValues(alpha: _opacity * 0.8)
        : (isLowPar ? Colors.lightGreen.shade100.withValues(alpha: _opacity * 0.6) : const Color(0xFFC8E6C9).withValues(alpha: _opacity * 0.8)));
    final wallPaint = (_wallPaint..color = const Color(0xFF4CAF50).withValues(alpha: _opacity * 0.5));

    for (int i = -6; i <= 6; i++) {
      final r = Rect.fromCenter(center: center + Offset(i * 20.0, -85), width: 18, height: 12);
      canvas.drawRRect(RRect.fromRectAndRadius(r, const Radius.circular(3)), epiPaint);
      canvas.drawRRect(RRect.fromRectAndRadius(r, const Radius.circular(3)), wallPaint);
    }

    // 2. Palisade Mesophyll (Tall cells)
    final palisadePaint = (_palisadePaint..color = isDeficient
        ? Colors.amber.shade300.withValues(alpha: _opacity * 0.9)
        : (isLowPar ? Colors.lightGreen.shade200.withValues(alpha: _opacity * 0.7) : const Color(0xFF81C784).withValues(alpha: _opacity * 0.9)));
    
    final photoPulse = (state.solarRadiation / 1000.0).clamp(0.2, 1.0);

    for (int i = -10; i <= 10; i++) {
      final r = Rect.fromCenter(center: center + Offset(i * 12.0, -55), width: 10, height: 45);
      canvas.drawRRect(RRect.fromRectAndRadius(r, const Radius.circular(4)), palisadePaint);
      canvas.drawRRect(RRect.fromRectAndRadius(r, const Radius.circular(4)), wallPaint);
      
      // Chloroplasts (Active Photosynthesis)
      final cpPaint = (_cpPaint..color = isDeficient
          ? Colors.amber.shade900.withValues(alpha: _opacity * 0.6)
          : const Color(0xFF1B5E20).withValues(alpha: _opacity * (0.5 + 0.3 * photoPulse)));
      
      for (int j = 0; j < 5; j++) {
        final cpY = r.top + 6 + j * 8;
        // Subtle vibration of chloroplasts based on activity
        final vibX = math.sin(time * 5 + i + j) * 0.5 * photoPulse;
        canvas.drawCircle(Offset(r.center.dx + vibX, cpY), 1.8, cpPaint);
      }
    }

    // 3. Spongy Mesophyll (Loose cells)
    final spongyPaint = (_spongyPaint..color = isDeficient
        ? Colors.amber.shade200.withValues(alpha: _opacity * 0.7)
        : (isLowPar ? Colors.lightGreen.shade100.withValues(alpha: _opacity * 0.5) : const Color(0xFFAED581).withValues(alpha: _opacity * 0.7)));
    final rand = math.Random(42);
    for (int i = 0; i < 25; i++) {
      final p = center + Offset(-w/2 + rand.nextDouble() * w, -10 + rand.nextDouble() * 50);
      final r = 8.0 + rand.nextDouble() * 4;
      canvas.drawCircle(p, r, spongyPaint);
      canvas.drawCircle(p, r, wallPaint);
    }

    // 4. Central Vascular Bundle (Vein)
    final bundleCenter = center + const Offset(0, 20);
    canvas.drawCircle(bundleCenter, 35, _bundleFillPaint..color = const Color(0xFFF1F8E9).withValues(alpha: _opacity));
    canvas.drawCircle(bundleCenter, 35, _bundleStrokePaint..color = const Color(0xFF4CAF50).withValues(alpha: _opacity * 0.5));
    
    // Xylem (Top half of bundle, red)
    canvas.save();
    canvas.clipRect(Rect.fromLTWH(bundleCenter.dx - 40, bundleCenter.dy - 40, 80, 40));
    canvas.drawCircle(bundleCenter, 32, _sharedFillPaint..color = const Color(0xFFFFCDD2).withValues(alpha: _opacity));
    canvas.restore();
    
    // Phloem (Bottom half, teal)
    canvas.save();
    canvas.clipRect(Rect.fromLTWH(bundleCenter.dx - 40, bundleCenter.dy, 80, 40));
    canvas.drawCircle(bundleCenter, 32, _sharedFillPaint..color = const Color(0xFFB2DFDB).withValues(alpha: _opacity));
    canvas.restore();

    // 5. Lower Epidermis & Stomata
    for (int i = -6; i <= 6; i++) {
      if (i == 0) {
        continue; // Gap for stoma
      }
      final r = Rect.fromCenter(center: center + Offset(i * 20.0, 85), width: 18, height: 12);
      canvas.drawRRect(RRect.fromRectAndRadius(r, const Radius.circular(3)), epiPaint);
      canvas.drawRRect(RRect.fromRectAndRadius(r, const Radius.circular(3)), wallPaint);
    }

    final stomaOpening = (1.0 + 9.0 * plant.turgorPressure).clamp(1.0, 10.0);
    final guardPaint = (_guardPaint..color = const Color(0xFF81C784).withValues(alpha: _opacity));
    canvas.drawOval(Rect.fromCenter(center: center + Offset(-6 - stomaOpening/2, 85), width: 12, height: 18), guardPaint);
    canvas.drawOval(Rect.fromCenter(center: center + Offset(6 + stomaOpening/2, 85), width: 12, height: 18), guardPaint);
  }

  void _drawStemDetail(Canvas canvas, Offset center, double time, BiophysicalState state) {
    final plant = state.plants.isNotEmpty ? state.plants.first : state.plant;
    final transpMmH = plant.actualTranspiration * 3.6e6;
    final flowSpeed = (0.8 + transpMmH * 2.5 + plant.waterUptake * 20).clamp(0.6, 6.0);

    final nContent = state.profile.layers.first.nitrateContent + state.profile.layers.first.ammoniumContent;
    final isDeficient = nContent < 15.0;
    final isLowPar = state.solarRadiation < 200.0;

    // 1. Epidermis (Outer ring)
    canvas.drawCircle(center, 100, _rootCortexStrokePaint..color = const Color(0xFF1B5E20).withValues(alpha: _opacity));
    
    // 2. Cortex (Inner light ring)
    final cortexColor = isDeficient 
      ? Colors.amber.shade300 
      : (isLowPar ? Colors.lightGreen.shade200 : const Color(0xFF81C784));
    canvas.drawCircle(center, 96, _cortexPaint..color = cortexColor.withValues(alpha: _opacity * 0.3));

    // 3. Pith (Center area with cellular texture)
    final pithColor = isDeficient 
      ? Colors.amber.shade100 
      : (isLowPar ? Colors.lightGreen.shade50 : const Color(0xFFF1F8E9));
    canvas.drawCircle(center, 88, (_pithPaint..color = pithColor.withValues(alpha: _opacity * 0.8)));
    final rand = math.Random(42);
    for (int i = 0; i < 40; i++) {
      final a = rand.nextDouble() * math.pi * 2;
      final d = rand.nextDouble() * 70;
      canvas.drawCircle(center + Offset(math.cos(a) * d, math.sin(a) * d), 10, (_texturePaint..color = const Color(0xFFC8E6C9).withValues(alpha: _opacity * 0.2)));
    }

    // 4. Vascular Bundles arranged in a stable ring (no artificial spinning)
    final double turgorFactor = plant.turgorPressure.clamp(0.2, 1.0);
    for (int i = 0; i < 8; i++) {
      final angle = i * (math.pi * 2 / 8) - math.pi / 2;
      final bundlePos = center + Offset(math.cos(angle) * 70, math.sin(angle) * 70);
      
      canvas.save();
      canvas.translate(bundlePos.dx, bundlePos.dy);
      canvas.rotate(angle + math.pi / 2);
      
      // Phloem (Outer, Teal)
      canvas.drawPath(
        Path()..moveTo(-11, -6)..quadraticBezierTo(0, -16, 11, -6)..lineTo(9, 4)..lineTo(-9, 4)..close(),
        (_phloemPaint..color = const Color(0xFF26A69A).withValues(alpha: _opacity * (0.7 + 0.3 * turgorFactor))),
      );
      
      // Xylem (Inner, Crimson/Coral, pulsing with real transpiration flux)
      final xylemPulse = 0.72 + 0.28 * math.sin(time * flowSpeed + i * 0.8);
      canvas.drawPath(
        Path()..moveTo(-9, 6)..lineTo(9, 6)..lineTo(6, 20)..quadraticBezierTo(0, 26, -6, 20)..close(),
        (_xylemPaint..color = const Color(0xFFEF5350).withValues(alpha: _opacity * xylemPulse)),
      );
      
      // Xylem vessel lumens (water transport conduits)
      canvas.drawCircle(
        const Offset(-3, 13),
        2.6,
        _xylemParticlePaint..color = const Color(0xFF38BDF8).withValues(alpha: _opacity * (0.4 + 0.5 * xylemPulse)),
      );
      canvas.drawCircle(
        const Offset(3, 13),
        2.6,
        _xylemParticlePaint..color = const Color(0xFF38BDF8).withValues(alpha: _opacity * (0.4 + 0.5 * xylemPulse)),
      );
      canvas.drawCircle(
        const Offset(0, 19),
        2.0,
        _xylemParticlePaint..color = Colors.white.withValues(alpha: _opacity * 0.6),
      );
      
      canvas.restore();
    }
  }

  void _drawRootDetail(Canvas canvas, Offset center, double time, BiophysicalState state) {
    final nContent = state.profile.layers.first.nitrateContent + state.profile.layers.first.ammoniumContent;
    final isDeficient = nContent < 15.0;
    
    // 1. Cortex (Outer cellular area)
    final rootCortexColor = isDeficient 
      ? Colors.amber.shade100 
      : const Color(0xFFF5F5F5);
    canvas.drawCircle(center, 110, (_rootCortexPaint..color = rootCortexColor.withValues(alpha: _opacity)));
    canvas.drawCircle(center, 110, (_rootCortexStrokePaint..color = const Color(0xFF795548).withValues(alpha: _opacity * 0.7)));
    
    // Cortex cellular rings
    for (int r = 1; r <= 3; r++) {
      canvas.drawCircle(center, 110 - r * 25.0, (_cortexRingPaint..color = Colors.black12.withValues(alpha: _opacity * 0.1)));
    }

    // 2. Endodermis (Casparian Strip ring)
    canvas.drawCircle(center, 45, (_endodermisPaint..color = const Color(0xFF388E3C).withValues(alpha: _opacity)));

    // 3. Stele (Center)
    canvas.drawCircle(center, 40, (_stelePaint..color = const Color(0xFFF1F8E9).withValues(alpha: _opacity)));

    // 4. Xylem Tetrarch Star (Red)
    final xylemPath = Path();
    for (int i = 0; i < 4; i++) {
      final a = i * math.pi / 2;
      final p1 = center + Offset(math.cos(a) * 35, math.sin(a) * 35);
      final aNext = a + math.pi / 4;
      final p2 = center + Offset(math.cos(aNext) * 10, math.sin(aNext) * 10);
      if (i == 0) {
        xylemPath.moveTo(p1.dx, p1.dy);
      } else {
        xylemPath.lineTo(p1.dx, p1.dy);
      }
      xylemPath.lineTo(p2.dx, p2.dy);
    }
    xylemPath.close();
    canvas.drawPath(xylemPath, (_xylemStarPaint..color = const Color(0xFFE57373).withValues(alpha: _opacity)));

    // 5. Phloem Clusters (Blue, between xylem arms)
    for (int i = 0; i < 4; i++) {
      final a = i * math.pi / 2 + math.pi / 4;
      final p = center + Offset(math.cos(a) * 25, math.sin(a) * 25);
      canvas.drawCircle(p, 8, (_phloemClusterPaint..color = const Color(0xFF4FC3F7).withValues(alpha: _opacity)));
    }

    // 6. Root Hairs (Lateral view simulation at 200x)
    final hairPaint = (_hairPaint..color = Colors.white.withValues(alpha: _opacity * 0.3));
    for (int i = 0; i < 12; i++) {
      final a = (i / 12) * math.pi * 2 + time * 0.2;
      canvas.drawLine(
        center + Offset(math.cos(a) * 110, math.sin(a) * 110),
        center + Offset(math.cos(a) * 145, math.sin(a) * 145),
        hairPaint,
      );
    }

    // 7. Symplastic Flow (Water moving through cells to xylem — driven by soil θ)
    final moistureRatio = (state.profile.layers.first.waterContent /
            state.profile.layers.first.porosity.clamp(0.1, 1.0))
        .clamp(0.15, 1.0);
    final flowColor = const Color(0xFF38BDF8).withValues(alpha: _opacity * (0.35 + 0.55 * moistureRatio));
    final flowRate = 0.25 + moistureRatio * 0.65;
    for (int i = 0; i < 6; i++) {
      final t = (time * flowRate + i * 0.2) % 1.0;
      final d = 110 - t * 75;
      final a = i * math.pi / 3;
      canvas.drawCircle(center + Offset(math.cos(a) * d, math.sin(a) * d), 2.5, (_flowPaint..color = flowColor));
    }
  }

  void _drawRhizosphereDetail(Canvas canvas, Offset center, double time, BiophysicalState state) {
    // 1. Clay Platelets (Negative matrix)
    final clayPaint = (_clayPaint..color = const Color(0xFF78350F).withValues(alpha: _opacity * 0.9));
    final rand = math.Random(101);
    for (int i = 0; i < 12; i++) {
      final px = center.dx - 60 + rand.nextDouble() * 120;
      final py = center.dy - 80 + rand.nextDouble() * 160;
      canvas.save();
      canvas.translate(px, py);
      canvas.rotate(rand.nextDouble() * math.pi);
      final platPath = Path();
      const double r = 18.0;
      for (int j = 0; j < 6; j++) {
        final a = j * math.pi / 3;
        final x = math.cos(a) * r;
        final y = math.sin(a) * r;
        if (j == 0) {
          platPath.moveTo(x, y);
        } else {
          platPath.lineTo(x, y);
        }
      }
      platPath.close();
      canvas.drawPath(platPath, clayPaint);
      final cp = _cpLinePaint..color = Colors.white.withValues(alpha: _opacity * 0.5);
      canvas.drawLine(const Offset(-4, 0), const Offset(4, 0), cp);
      canvas.restore();
    }

    // 2. Ion Adsorption (NH4+ to clay — count scales with mineral N)
    final topLayer = state.profile.layers.first;
    final ionCount = ((topLayer.ammoniumContent + topLayer.nitrateContent) / 5.0)
        .round()
        .clamp(2, 10);
    final ammoniumPaint = (_ammoniumPaint..color = const Color(0xFF8F40AD).withValues(alpha: _opacity));
    for (int i = 0; i < ionCount; i++) {
      final ax = center.dx - 30 + math.sin(time + i) * 50;
      final ay = center.dy - 40 + math.cos(time * 0.8 + i) * 60;
      canvas.drawCircle(Offset(ax, ay), 4.5, ammoniumPaint);
      _drawGlow(canvas, Offset(ax, ay), 8, Colors.purple.withValues(alpha: 0.3));
    }

    // 3. Root Exudation & Ion Migration
    final ionPaint = (_ionPaint..color = Colors.white.withValues(alpha: _opacity * 0.4));
    for (int i = 0; i < 15; i++) {
      final p = (time * 0.8 + i * 0.2) % 1.0;
      final start = center + Offset(-100 + i * 15, -100);
      final end = center + const Offset(0, 0);
      final pos = start + (end - start) * p;
      canvas.drawCircle(pos, 2, ionPaint);
    }
  }

  void _drawMicrobeDetail(Canvas canvas, Offset center, double time, BiophysicalState state) {
    final layer = state.profile.layers.first;
    final activity = (layer.microbialBiomass / 100.0).clamp(0.1, 5.0);
    final stretch = math.cos(time * (2 + activity)) * 10;
    final bacRect = Rect.fromCenter(center: center, width: 140 + stretch, height: 60 - stretch / 2);

    canvas.drawRRect(RRect.fromRectAndRadius(bacRect, const Radius.circular(30)), (_bacPaint..color = const Color(0xFF0EA5E9).withValues(alpha: _opacity * 0.9)));

    // Flagella
    final fPath = Path()..moveTo(center.dx - 70 - stretch/2, center.dy);
    for (int i = 0; i < 4; i++) {
      fPath.quadraticBezierTo(
        center.dx - 90 - i * 15, center.dy + math.sin(time * 10 + i) * 20,
        center.dx - 110 - i * 15, center.dy,
      );
    }
    canvas.drawPath(fPath, _fPathPaint..color = Colors.white.withValues(alpha: _opacity * 0.4));

    // DNA / Nucleoid area
    final dnaPaint = (_dnaPaint..color = Colors.purpleAccent.withValues(alpha: _opacity * 0.3));
    final dnaPath = Path()..moveTo(center.dx - 30, center.dy);
    for (int i = 0; i < 20; i++) {
      dnaPath.lineTo(center.dx - 30 + i * 3, center.dy + math.sin(i * 1.2 + time * 2) * 8);
    }
    canvas.drawPath(dnaPath, dnaPaint);

    final enzymeP = (_enzymePaint..color = const Color(0xFFFACC15).withValues(alpha: _opacity * 0.8));
    for (int i = 0; i < 5; i++) {
      final phase = (time * activity + i) % (math.pi * 2);
      canvas.drawCircle(center + Offset(70 + stretch / 2 + (phase / (math.pi * 2)) * 80, math.sin(i * 1.5) * 20), 3, enzymeP);
    }
  }

  void _drawApicalMeristemDetail(Canvas canvas, Offset center, double time, BiophysicalState state) {
    final plant = state.plants.isNotEmpty ? state.plants.first : state.plant;
    final topLayer = state.profile.layers.first;
    final turgor = plant.turgorPressure.clamp(0.1, 1.0);
    final nContent = topLayer.nitrateContent + topLayer.ammoniumContent;
    final parFactor = (state.solarRadiation / 600.0).clamp(0.2, 1.0);
    final divisionRate = (turgor * parFactor).clamp(0.15, 1.0);

    // Tissue hue shifts from healthy chlorophyll green to amber when stressed.
    final baseHue = nContent < 15.0
        ? const Color(0xFFD4E157)
        : Color.lerp(const Color(0xFF9CCC65), const Color(0xFF66BB6A), turgor)!;
    final tunicaColor = Color.lerp(baseHue, const Color(0xFFDCEDC8), 0.35)!;
    final wallPaint = (_wallDomePaint..color = const Color(0xFF2E7D32).withValues(alpha: _opacity * 0.6));

    // 1. Leaf Primordia (flanking young leaves)
    final primPaint = (_primPaint..color = baseHue.withValues(alpha: _opacity * 0.88));
    final leftPrim = Path()
      ..moveTo(center.dx - 38, center.dy + 55)
      ..cubicTo(center.dx - 78, center.dy + 5, center.dx - 64, center.dy - 48, center.dx - 28, center.dy - 2)
      ..close();
    canvas.drawPath(leftPrim, primPaint);
    canvas.drawPath(leftPrim, wallPaint);

    final rightPrim = Path()
      ..moveTo(center.dx + 38, center.dy + 55)
      ..cubicTo(center.dx + 78, center.dy + 5, center.dx + 64, center.dy - 48, center.dx + 28, center.dy - 2)
      ..close();
    canvas.drawPath(rightPrim, primPaint);
    canvas.drawPath(rightPrim, wallPaint);

    // 2. Apical Dome (Corpus) with vertical tissue gradient
    final domeRect = Rect.fromLTWH(center.dx - 44, center.dy - 36, 88, 104);
    final domePaint = _domePaint
      ..shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [
          tunicaColor.withValues(alpha: _opacity * 0.95),
          baseHue.withValues(alpha: _opacity * 0.92),
          const Color(0xFF33691E).withValues(alpha: _opacity * 0.9),
        ],
      ).createShader(domeRect);

    final path = Path()
      ..moveTo(center.dx - 44, center.dy + 68)
      ..cubicTo(center.dx - 44, center.dy - 32, center.dx + 44, center.dy - 32, center.dx + 44, center.dy + 68)
      ..close();
    canvas.drawPath(path, domePaint);
    canvas.drawPath(path, wallPaint);

    // 3. Procambium vascular strands rising toward the central zone
    final procambiumPaint = _cpLinePaint
      ..color = const Color(0xFF1B5E20).withValues(alpha: _opacity * 0.35);
    canvas.drawLine(
      Offset(center.dx - 14, center.dy + 66),
      Offset(center.dx - 8, center.dy + 12),
      procambiumPaint,
    );
    canvas.drawLine(
      Offset(center.dx + 14, center.dy + 66),
      Offset(center.dx + 8, center.dy + 12),
      procambiumPaint,
    );

    // 4. Dividing meristematic cells (L1/L2 tunica + central zone with mitotic pulse)
    final rand = math.Random(123);
    for (int i = 0; i < 24; i++) {
      final row = i ~/ 6;
      final col = i % 6;
      final dx = (col - 2.5) * 11.5 + (rand.nextDouble() - 0.5) * 2.5;
      final dy = -6.0 + row * 13.0 + (rand.nextDouble() - 0.5) * 2.0;
      if (dx.abs() > 32 - (row == 0 ? 10 : 0)) continue;

      final pulse = 0.5 + 0.5 * math.sin(time * (2.0 + divisionRate * 5.0) + i * 0.9);
      final cellRect = Rect.fromCenter(center: center + Offset(dx, dy), width: 9.5, height: 9.5);
      canvas.drawRRect(
        RRect.fromRectAndRadius(cellRect, const Radius.circular(2.5)),
        _cellPaint..color = const Color(0xFFE6EE9C).withValues(alpha: _opacity * (0.65 + 0.25 * pulse)),
      );
      canvas.drawRRect(RRect.fromRectAndRadius(cellRect, const Radius.circular(2.5)), wallPaint);

      // Mitotic nucleus glow proportional to live growth activity
      canvas.drawCircle(
        center + Offset(dx, dy),
        1.6 + pulse * 0.8 * divisionRate,
        _cellDotPaint..color = const Color(0xFF1B5E20).withValues(alpha: _opacity * (0.6 + 0.4 * pulse)),
      );
    }
  }

  void _drawSoilStructureDetail(Canvas canvas, Offset center, double time, BiophysicalState state) {
    final layer = state.profile.layers.first;
    final rand = math.Random(42);
    final stability = layer.aggregateStability;
    final satRatio = (layer.waterContent / layer.porosity.clamp(0.1, 1.0)).clamp(0.0, 1.0);

    // 0. Pore water film filling the lower portion of the soil pore space
    if (satRatio > 0.02) {
      final waterTop = center.dy + radius - (radius * 2 * satRatio * 0.75);
      canvas.drawRect(
        Rect.fromLTRB(center.dx - radius, waterTop, center.dx + radius, center.dy + radius),
        _sharedFillPaint..color = const Color(0xFF0EA5E9).withValues(alpha: _opacity * (0.14 + 0.22 * satRatio)),
      );
    }
    
    // 1. Aggregates
    final ap = (_apPaint..color = Color.lerp(const Color(0xFF78350F), const Color(0xFF451A03), stability)!.withValues(alpha: _opacity));
    for (int i = 0; i < 6; i++) {
      canvas.drawCircle(center + Offset(-70 + rand.nextDouble() * 140, -70 + rand.nextDouble() * 140), (15 + rand.nextDouble() * 15) * (0.5 + stability), ap);
    }

    // 2. Clay Platelets (Hexagons — count reflects clayFraction)
    final clayCount = (layer.clayFraction * 20).round().clamp(3, 14);
    final clayPaint = (_clayStructPaint..color = const Color(0xFF94A3B8).withValues(alpha: _opacity * 0.6));
    for (int i = 0; i < clayCount; i++) {
      final pos = center + Offset(-90 + rand.nextDouble() * 180, -90 + rand.nextDouble() * 180);
      final path = Path();
      const r = 12.0;
      for (int j = 0; j < 6; j++) {
        final angle = j * math.pi / 3;
        final pt = Offset(pos.dx + math.cos(angle) * r, pos.dy + math.sin(angle) * r);
        if (j == 0) {
          path.moveTo(pt.dx, pt.dy);
        } else {
          path.lineTo(pt.dx, pt.dy);
        }
      }
      path.close();
      canvas.drawPath(path, clayPaint);
    }

    // 3. Sand Grains (Jagged — count reflects sandFraction)
    final sandCount = (layer.sandFraction * 12).round().clamp(2, 10);
    final sandPaint = (_sandPaint..color = const Color(0xFFFDE68A).withValues(alpha: _opacity * 0.45));
    for (int i = 0; i < sandCount; i++) {
       canvas.drawRect(Rect.fromLTWH(center.dx - 100 + rand.nextDouble() * 200, center.dy - 100 + rand.nextDouble() * 200, 15, 15), sandPaint);
    }
  }

  String _liveReadoutText(BiophysicalState state) {
    final l = game.l10n;
    final topLayer = state.profile.layers.first;
    final plant = state.plants.isNotEmpty ? state.plants.first : state.plant;
    final tempC = topLayer.temperature - 273.15;
    final transpMmH = plant.actualTranspiration * 3.6e6;
    final turgorPct = ((plant.turgorPressure / 0.8) * 100.0).clamp(0.0, 100.0);

    return switch (type) {
      MagnifierType.leaf =>
        '${l.turgorLabel} ${turgorPct.toStringAsFixed(0)}% · gs ${plant.stomatalConductance.toStringAsFixed(2)}',
      MagnifierType.stem =>
        'Ψ ${plant.psiLeaf.toStringAsFixed(2)} MPa · ${transpMmH.toStringAsFixed(2)} mm/h',
      MagnifierType.apicalMeristem =>
        '${(plant.height * 100).toStringAsFixed(1)} cm · ${l.turgorLabel} ${turgorPct.toStringAsFixed(0)}%',
      MagnifierType.root =>
        'θ ${(topLayer.waterContent * 100).toStringAsFixed(0)}% · ${plant.turgorPressure > 0.5 ? l.activeGrowth : l.stressedState}',
      MagnifierType.rhizosphere =>
        'pH ${topLayer.ph.toStringAsFixed(1)} · ${topLayer.microbialBiomass.toStringAsFixed(1)} mg C/kg',
      MagnifierType.microbe =>
        '${topLayer.co2Content.toStringAsFixed(3)} mol CO₂ · ${tempC.toStringAsFixed(1)} °C',
      MagnifierType.soilStructure =>
        '${l.stability} ${(topLayer.aggregateStability * 100).toStringAsFixed(0)}% · θ ${(topLayer.waterContent * 100).toStringAsFixed(0)}%',
    };
  }

  void _drawGlow(Canvas canvas, Offset pos, double radius, Color color) {
    canvas.drawCircle(pos, radius, _glowCirclePaint..color = color..maskFilter = MaskFilter.blur(BlurStyle.normal, radius));
  }

  void _drawValueLabel(Canvas canvas, Offset center, String text) {
    final tp = TextPainter(
      text: TextSpan(
        text: text,
        style: TextStyle(
          color: Colors.cyanAccent.withValues(alpha: _opacity),
          fontSize: _viewportScale < 1.0 ? 11 : 12,
          fontWeight: FontWeight.bold,
          fontFamily: 'monospace',
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();

    // Render cleanly BELOW the circular lens (outside the circular clipPath)
    // so long localized labels are never clipped by the lens rim.
    final labelCenter = Offset(
      center.dx.roundToDouble(),
      (center.dy + effectiveRadius + 22).roundToDouble(),
    );
    final bgRect = RRect.fromRectAndRadius(
      Rect.fromCenter(
        center: labelCenter,
        width: (tp.width + 16).roundToDouble(),
        height: 20,
      ),
      const Radius.circular(4),
    );

    // Drop shadow
    canvas.drawRRect(
      bgRect.shift(const Offset(0, 1)),
      _labelShadowPaint..color = Colors.black.withValues(alpha: _opacity * 0.5),
    );
    // Background
    canvas.drawRRect(
      bgRect,
      (_labelBgPaint..color = Colors.black.withValues(alpha: _opacity * 0.85)),
    );
    // Border
    canvas.drawRRect(
      bgRect,
      _labelBorderPaint..color = Colors.cyanAccent.withValues(alpha: _opacity * 0.3),
    );
    // Pixel-snap text position
    tp.paint(
      canvas,
      Offset(
        (labelCenter.dx - tp.width / 2).roundToDouble(),
        (labelCenter.dy - tp.height / 2).roundToDouble(),
      ),
    );
  }

  void _drawMagnificationBadge(Canvas canvas, Offset center, String level) {
    final tp = TextPainter(
      text: TextSpan(
        text: level,
        style: const TextStyle(
          color: Colors.white,
          fontSize: 12,
          fontWeight: FontWeight.bold,
          fontFamily: 'monospace',
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();

    final scaledRadius = effectiveRadius;
    final badgePos = Offset(
      center.dx + scaledRadius - 30 * _viewportScale,
      center.dy - scaledRadius + 22 * _viewportScale,
    );
    final rect = RRect.fromRectAndRadius(
      Rect.fromCenter(center: badgePos, width: tp.width + 12, height: 16),
      const Radius.circular(8),
    );

    canvas.drawRRect(rect, (_badgeBgPaint..color = const Color(0xFF0EA5E9).withValues(alpha: _opacity)));
    tp.paint(canvas, badgePos - Offset(tp.width / 2, tp.height / 2));
  }

  void _drawAnatomyLabels(Canvas canvas, Offset center) {
    final l = game.l10n;
    final labels = switch (type) {
      MagnifierType.leaf => [{'text': l.cuticle, 'pos': const Offset(130, -100)}, {'text': l.palisade, 'pos': const Offset(130, -40)}, {'text': l.vein, 'pos': const Offset(130, 30)}, {'text': l.stoma, 'pos': const Offset(130, 95)}],
      MagnifierType.stem => [{'text': l.epidermis, 'pos': const Offset(-160, -100)}, {'text': l.phloem, 'pos': const Offset(-160, -40)}, {'text': l.cambium, 'pos': const Offset(-160, 20)}, {'text': l.xylem, 'pos': const Offset(-160, 80)}],
      MagnifierType.root => [{'text': l.rootHair, 'pos': const Offset(130, -100)}, {'text': l.cortex, 'pos': const Offset(130, 0)}, {'text': l.casparianStrip, 'pos': const Offset(130, 80)}],
      MagnifierType.rhizosphere => [{'text': l.root, 'pos': const Offset(-160, -80)}, {'text': l.exudates, 'pos': const Offset(130, -50)}, {'text': l.microbes, 'pos': const Offset(130, 20)}, {'text': l.nutrient, 'pos': const Offset(130, 80)}],
      MagnifierType.microbe => [{'text': l.flagella, 'pos': const Offset(-160, -20)}, {'text': l.cellWall, 'pos': const Offset(-160, 50)}, {'text': l.dna, 'pos': const Offset(130, -30)}, {'text': l.enzymes, 'pos': const Offset(130, 50)}],
      MagnifierType.soilStructure => [{'text': l.aggregates, 'pos': const Offset(-160, -40)}, {'text': l.sandGrains, 'pos': const Offset(130, -40)}, {'text': l.cracks, 'pos': const Offset(130, 40)}, {'text': l.porosity, 'pos': const Offset(-160, 40)}],
      MagnifierType.apicalMeristem => [{'text': l.primordia.toUpperCase(), 'pos': const Offset(-160, -60)}, {'text': l.stemCells.toUpperCase(), 'pos': const Offset(130, -30)}, {'text': l.apicalDome.toUpperCase(), 'pos': const Offset(130, 40)}],
    };

    final vpScale = _viewportScale;
    final viewportWidth = game.camera.viewport.size.x;
    final localViewportLeft = 8.0 - (position.x - size.x / 2);
    final localViewportRight = viewportWidth - 8.0 - (position.x - size.x / 2);

    final textStyle = TextStyle(
      color: Colors.white.withValues(alpha: _opacity),
      fontSize: vpScale < 1.0 ? 10.5 : 12,
      fontFamily: 'monospace',
      fontWeight: FontWeight.bold,
    );
    final linePaint = (_linePaint..color = Colors.white.withValues(alpha: _opacity * 0.4));

    for (final label in labels) {
      final pos = label['pos'] as Offset;
      final text = label['text'] as String;
      final tp = TextPainter(
        text: TextSpan(text: text, style: textStyle),
        textDirection: TextDirection.ltr,
      )..layout();

      final scaledDx = pos.dx * vpScale;
      final scaledDy = pos.dy * vpScale;
      double rawX = center.dx + scaledDx;
      if (viewportWidth > 0) {
        final minLabelX = localViewportLeft + 4;
        final maxLabelX = math.max(minLabelX, localViewportRight - tp.width - 4);
        rawX = rawX.clamp(minLabelX, maxLabelX).toDouble();
      }

      // Pixel-snap label position
      final labelPos = Offset(
        rawX.roundToDouble(),
        (center.dy + scaledDy).roundToDouble(),
      );

      // Background pill for readability
      final bgRect = RRect.fromRectAndRadius(
        Rect.fromLTWH(
          labelPos.dx - 4,
          labelPos.dy - 2,
          tp.width + 8,
          tp.height + 4,
        ),
        const Radius.circular(3),
      );
      canvas.drawRRect(
        bgRect,
        (_bgRectPaint..color = const Color(0xFF0F172A).withValues(alpha: _opacity * 0.78)),
      );

      tp.paint(canvas, labelPos);
      final bool isRight = pos.dx > 0;
      canvas.drawLine(
        labelPos + Offset(isRight ? -5 : tp.width + 5, tp.height / 2),
        center + Offset((isRight ? 80.0 : -80.0) * vpScale, scaledDy + tp.height / 2),
        linePaint,
      );
    }

    // Title badge
    final title = switch (type) {
      MagnifierType.leaf => l.plantCanopy.toUpperCase(),
      MagnifierType.stem => l.stemCrossSection.toUpperCase(),
      MagnifierType.root => l.rootTissue.toUpperCase(),
      MagnifierType.rhizosphere => l.rhizosphere.toUpperCase(),
      MagnifierType.microbe => l.microbialCell.toUpperCase(),
      MagnifierType.soilStructure => l.soilStructure.toUpperCase(),
      MagnifierType.apicalMeristem => l.apicalMeristem.toUpperCase(),
    };
    final titleTp = TextPainter(
      text: TextSpan(
        text: title,
        style: textStyle.copyWith(fontSize: vpScale < 1.0 ? 11 : 12, letterSpacing: 1.4),
      ),
      textDirection: TextDirection.ltr,
    )..layout();

    final titleCenter = Offset(
      center.dx.roundToDouble(),
      (center.dy - effectiveRadius - 22).roundToDouble(),
    );
    final titleBg = RRect.fromRectAndRadius(
      Rect.fromCenter(
        center: titleCenter,
        width: (titleTp.width + 24).roundToDouble(),
        height: 28,
      ),
      const Radius.circular(4),
    );
    canvas.drawRRect(
      titleBg,
      (_titleBgPaint..color = const Color(0xFF1E293B).withValues(alpha: _opacity * 0.95)),
    );
    canvas.drawRRect(
      titleBg,
      _titleBorderPaint..color = const Color(0xFF38BDF8).withValues(alpha: _opacity * 0.4),
    );
    titleTp.paint(
      canvas,
      Offset(
        (titleCenter.dx - titleTp.width / 2).roundToDouble(),
        (titleCenter.dy - titleTp.height / 2).roundToDouble(),
      ),
    );
  }

  @override
  void update(double dt) {
    super.update(dt);

    // The microscope may still fade in/out while the simulation is paused,
    // but its internal scanning motion is driven by simulation time. The one
    // exception is an inspection freeze: that path explicitly updates the
    // viewport so the selected tool can keep revealing itself.
    final opticalTimeAdvances =
        game.animationClock.isLive || game.isInspectionPaused;
    if (isVisible) {
      if (opticalTimeAdvances) _microscopeTime += dt;
      _opacity = (_opacity + dt * 4).clamp(0.0, 1.0);
      _scale = (_scale + dt * 3).clamp(0.0, 1.0);
    } else {
      _opacity = (_opacity - dt * 4).clamp(0.0, 1.0);
      _scale = (_scale - dt * 5).clamp(0.0, 0.0);
    }

    // High-tech scanning flicker
    if (_opacity > 0 && opticalTimeAdvances) {
      _scanlineOffset = (_scanlineOffset + dt * 150) % 240;
    }

    // Keep the screen positioned in the viewport even before the first
    // inspection target has supplied a hotspot. Otherwise a microscope opened
    // during startup can render at the component origin (behind the HUD).
    if (_opacity > 0) {
      _updateViewportPosition();
    }
  }

  void _updateViewportPosition() {
    final camera = game.camera;
    final zoom = camera.viewfinder.zoom;
    final camPos = camera.viewfinder.position;
    final viewportSize = camera.viewport.size;
    final hotspot = hotspotWorldPosition;
    final scaledRadius = effectiveRadius;
    final isCompact = viewportSize.x < 700;

    if (isCompact) {
      // On narrow mobile viewports, GamificationBar is hidden while Nanovision
      // is active and MicroscopeHudController sits at the very top (~108 px).
      // Keep the circular lens centered horizontally and safely below the HUD
      // (including its 36 px top title badge).
      const double topHudReserve = 148.0;
      const double titleClearance = 38.0;
      final bool hasPinnedInfo =
          game.ref.read(uIStateProvider)?.isPinned ?? false;
      final double bottomReserve = hasPinnedInfo
          ? (viewportSize.y * 0.34).clamp(160.0, 320.0) + 104.0
          : 112.0;

      final double minY = topHudReserve + scaledRadius + titleClearance;
      final double maxY = math.max(
        minY,
        viewportSize.y - bottomReserve - scaledRadius,
      );
      final double targetY = hasPinnedInfo
          ? minY
          : ((minY + maxY) * 0.5).clamp(minY, maxY).toDouble();
      position = Vector2(viewportSize.x / 2, targetY);
      return;
    }

    // World-to-Viewport transformation. Before targets are initialized, use a
    // safe upper-center anchor so the microscope is never drawn at (0, 0).
    final screenX = hotspot == null
        ? viewportSize.x / 2
        : (hotspot.x - camPos.x) * zoom + viewportSize.x / 2;
    final screenY = hotspot == null
        ? viewportSize.y * 0.35
        : (hotspot.y - camPos.y) * zoom + viewportSize.y / 2;

    // Smart positioning:
    // Try to stay on the same side as the plant, but offset to avoid covering the hotspot
    final double xOffset = screenX > viewportSize.x / 2 ? -scaledRadius - 80 : scaledRadius + 80;
    
    // Vertical bias: prefer staying above the hotspot to avoid the gamebar
    double targetX = screenX + xOffset;
    double targetY = screenY - scaledRadius - 60;

    // CONSTRAINTS: Avoid off-screen, gamebar, and right action bar
    final session = game.ref.read(simulationSessionProvider);
    final panelHeight = session.isMicroscopeEnabled ? 170.0 : 120.0; 
    const rightBarWidth = 100.0; // Buffer for quick actions
    
    // Keep within horizontal bounds, avoiding right bar.
    final minX = scaledRadius + 20;
    final maxX = math.max(minX, viewportSize.x - scaledRadius - rightBarWidth);
    targetX = targetX.clamp(minX, maxX);
    
    // Keep within vertical bounds, avoiding the top microscope HUD and bottom panel
    final minY = scaledRadius + (session.isMicroscopeEnabled ? 190.0 : 40.0);
    final maxY = math.max(minY, viewportSize.y - panelHeight - scaledRadius - 20);
    targetY = targetY.clamp(minY, maxY);

    position = Vector2(targetX, targetY);
  }

  void _drawProjectionBeam(Canvas canvas, Offset center, Vector2 hotspot) {
    final camera = game.camera;
    final zoom = camera.viewfinder.zoom;
    final camPos = camera.viewfinder.position;
    final viewportSize = camera.viewport.size;
    
    // Manual World-to-Viewport transformation for CameraComponent
    final screenX = (hotspot.x - camPos.x) * zoom + viewportSize.x / 2;
    final screenY = (hotspot.y - camPos.y) * zoom + viewportSize.y / 2;
    
    // Magnifier's center in viewport coordinates (Now dynamic)
    final magViewportX = position.x; 
    final magViewportY = position.y; 

    final offsetToHotspot = Offset(screenX - magViewportX, screenY - magViewportY);
    final distance = offsetToHotspot.distance;

    if (distance < 0.1) return;
    
    final beamPaint = (_beamPaint..color = const Color(0xFF06B6D4).withValues(alpha: _opacity * 0.4));

    final direction = math.atan2(offsetToHotspot.dy, offsetToHotspot.dx);
    const dashLength = 5.0;
    const gapLength = 3.0;
    double currentDistance = 0;

    final dx = math.cos(direction);
    final dy = math.sin(direction);

    while (currentDistance < distance) {
      final startDist = currentDistance;
      final endDist = (currentDistance + dashLength).clamp(0.0, distance);

      final start = center + Offset(dx * startDist, dy * startDist);
      final end = center + Offset(dx * endDist, dy * endDist);

      canvas.drawLine(start, end, beamPaint);
      currentDistance = endDist + gapLength;
    }
    
    // Small target circle at the hotspot (Screen space)
    canvas.drawCircle(
      center + offsetToHotspot, 
      4.0, 
      (_targetPaint..color = const Color(0xFF38BDF8).withValues(alpha: _opacity)),
    );
  }

  double _scanlineOffset = 0;
}
