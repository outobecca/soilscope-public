import 'dart:math' as math;
import 'package:flame/components.dart';
import 'package:flame/events.dart';
import 'package:material_ui/material_ui.dart' hide PointerMoveEvent;
import '../soil_scope_game.dart';
import '../../../providers/ui_state_provider.dart';
import 'scene_coordinate_mapper.dart';
import 'animated_microbe_component.dart';
import 'expandable_hotspot_node.dart';
import 'soil_layer_component.dart';
import 'biological_entities_component.dart';
import 'rhizosphere_hotspot_component.dart';
import '../../../../core/cpk_standards.dart';
import '../../../../core/nitrogen_forms.dart';
import '../../../../domain/models/biophysical_state.dart';
import 'cycle_highlight_mixin.dart';
import 'simulation_animation_layer_component.dart';

/// The consolidated "Single Source of Truth" for the Nutrient and Symbiosis Network.
/// Visualizes the "Wood Wide Web" and nutrient routing between plants, microbes, and hotspots.
class SoilSymbiosisNetworkComponent extends PositionComponent
    with
        HasGameReference<SoilScopeGame>,
        TapCallbacks,
        HoverCallbacks,
        CycleHighlightMixin {
  @override
  Set<ObservationCycle> get memberOfCycles => {
    ObservationCycle.nitrogen,
    ObservationCycle.phosphorus,
    ObservationCycle.carbon,
  };

  final Paint _glowPaint = Paint();
  final Paint _threadPaint = Paint()..style = PaintingStyle.stroke;
  final Paint _shadowPaint = Paint();
  final Paint _bodyPaint = Paint();
  final Paint _corePaint = Paint();
  final Paint _specularPaint = Paint();
  final Paint _pulseGlowPaint = Paint();

  SoilSymbiosisNetworkComponent() : super(priority: 2000);

  @override
  bool containsLocalPoint(Vector2 point) {
    // SURGICAL HIT-TESTING:
    // Capture taps/hovers near nodes or edges with generous 22px threshold
    final double threshold = 22.0;
    
    // Check nodes (approximate world to local if needed, but here they are world-space offsets)
    // Actually, in this component, we render using absolute world coordinates, 
    // but PositionComponent's containsLocalPoint receives local coordinates.
    // If this component is at (0,0), then local == world.
    
    for (final edge in _edges) {
      // Check proximity to endpoints
      if ((point.toOffset() - edge.a.pos).distance < threshold) return true;
      if ((point.toOffset() - edge.b.pos).distance < threshold) return true;
      
      // Check proximity to the line segment (simplified as straight line for hit-testing)
      final d = _distanceToLineSegment(point.toOffset(), edge.a.pos, edge.b.pos);
      if (d < threshold) return true;
    }
    
    return false;
  }

  double _distanceToLineSegment(Offset p, Offset a, Offset b) {
    final l2 = (a - b).distanceSquared;
    if (l2 == 0.0) return (p - a).distance;
    final t = (((p.dx - a.dx) * (b.dx - a.dx) + (p.dy - a.dy) * (b.dy - a.dy)) / l2).clamp(0.0, 1.0);
    final projection = a + (b - a) * t;
    return (p - projection).distance;
  }

  bool _isPinned = false;
  final List<NetworkEdge> _edges = [];
  final Map<String, double> _edgeBirthTimes = {}; // Use String key for stable ID
  double _lastGraphUpdate = 0;

  @override
  void render(Canvas canvas) {
    final activeCycle = game.ref.read(activeCycleProvider);
    final flowMode = game.ref.read(particleFlowModeProvider);
    
    // Show if a cycle is active, OR if the explicit "Flow Mode" is toggled on.
    double baseOpacity = (activeCycle == ObservationCycle.none) ? 0.35 : cycleOpacity;
    if (flowMode) baseOpacity = math.max(baseOpacity, 0.75);
    
    if (baseOpacity < 0.05) return;

    final double zoom = game.camera.viewfinder.zoom;
    final state = game.simulationState;
    if (state == null) return;

    final myco = state.mycorrhizaState;
    final colonization = myco?.rootColonization ?? 0.35;
    final avgHyphae = state.profile.layers.isEmpty
        ? 0.35
        : state.profile.layers.fold<double>(
                0.0,
                (sum, l) => sum + l.fungalHyphaeDensity,
              ) /
              state.profile.layers.length;
    final symbiosisFactor = ((colonization + avgHyphae) * 0.5).clamp(0.0, 1.0);
    if (!flowMode && symbiosisFactor < 0.02) return;

    final time = game.currentTime();

    // 1. Organic Graph Maintenance (Single Source)
    // Rewire slowly enough that the topology can be followed by eye. The old
    // 0.8 s cadence rebuilt the whole network faster than the routes through
    // it could be read.
    if (time - _lastGraphUpdate > 2.6) {
      _rebuildSymbioticGraph(state, time);
      _lastGraphUpdate = time;
    }

    final currentOpacity = baseOpacity * (0.2 + 0.8 * symbiosisFactor);
    // Provider reads are frame-constant. Reading them once avoids hundreds of
    // container lookups inside the edge and pulse loops.
    final layoutMode = game.ref.read(visualLayoutModeStateProvider);
    final plant = state.plants.isNotEmpty ? state.plants.first : state.plant;
    final turgor = (plant.turgorPressure / 0.8).clamp(0.0, 1.0);

    // 2. High-Fidelity Rendering
    final batchBundles = zoom < 1.5;
    final lowZoomBundles = Path();
    for (final edge in _edges) {
      _drawSymbioticEdge(
        canvas,
        edge,
        time,
        zoom,
        currentOpacity,
        activeCycle: activeCycle,
        flowMode: flowMode,
        isSchematic: layoutMode == VisualLayoutMode.schematic,
        turgor: turgor,
        symbiosisFactor: symbiosisFactor,
        batchBundles: batchBundles,
        lowZoomBundles: lowZoomBundles,
      );
    }
    if (batchBundles && lowZoomBundles.getBounds().isEmpty == false) {
      canvas.drawPath(
        lowZoomBundles,
        _threadPaint
          ..color = const Color(0xFFF1F5F9).withValues(
            alpha: 0.3 * currentOpacity,
          )
          ..strokeWidth = 5.0 / zoom
          ..maskFilter = null,
      );
    }
    
    // 3. Node Highlights (Glowing Hubs)
    if (currentOpacity > 0.1) {
      _drawNodeGlows(canvas, time, zoom, currentOpacity);
    }
  }

  void _drawNodeGlows(Canvas canvas, double time, double zoom, double opacity) {
    final nodes = <NetNode>{};
    for (final edge in _edges) {
      nodes.add(edge.a);
      nodes.add(edge.b);
    }
    if (nodes.isEmpty) return;

    // Batch the hubs into one path per colour. Hundreds of individually
    // blurred circles were essentially one translucent field.
    final tipPath = Path();
    final tipHalo = Path();
    final otherPath = Path();
    final otherHalo = Path();
    for (final node in nodes) {
      final pulse = 0.85 + 0.15 * math.sin(time * 1.1 + node.pos.dx);
      final isTip = node.type == 'root_tip';
      final radius = (isTip ? 8.0 : 4.0) * pulse / zoom;
      (isTip ? tipPath : otherPath).addOval(
        Rect.fromCircle(center: node.pos, radius: radius),
      );
      (isTip ? tipHalo : otherHalo).addOval(
        Rect.fromCircle(center: node.pos, radius: radius * 1.8),
      );
    }

    final paint = _glowPaint..maskFilter = null;
    if (tipHalo.getBounds().isEmpty == false) {
      canvas.drawPath(
        tipHalo,
        paint..color = Colors.white.withValues(alpha: 0.06 * opacity),
      );
    }
    if (otherHalo.getBounds().isEmpty == false) {
      canvas.drawPath(
        otherHalo,
        paint..color = const Color(0xFF2DD4BF).withValues(alpha: 0.05 * opacity),
      );
    }
    if (tipPath.getBounds().isEmpty == false) {
      canvas.drawPath(
        tipPath,
        paint..color = Colors.white.withValues(alpha: 0.18 * opacity),
      );
    }
    if (otherPath.getBounds().isEmpty == false) {
      canvas.drawPath(
        otherPath,
        paint..color = const Color(0xFF2DD4BF).withValues(alpha: 0.16 * opacity),
      );
    }
  }

  void _rebuildSymbioticGraph(BiophysicalState state, double time) {
    final newEdges = <NetworkEdge>[];
    final rootNodes = <NetNode>[];
    final otherNodes = <NetNode>[];
    
    final surfaceY = game.soilSurfaceY;
    final soilHeight = game.soilColumnHeight;
    final worldWidth = SoilScopeGame.soilColumnWidth;
    final soilX = game.soilLeftX;

    // 1. Root Tips (Origin Hubs)
    // The graph is illustrative, not a per-root measurement. At scene scale a
    // dense subset communicates the same network with half the edge raster.
    final tipStride = game.camera.viewfinder.zoom < 1.5 ? 2 : 1;
    var tipOrdinal = 0;
    for (final plant in state.plants) {
      final tips = plant.rootSystem.asMap().entries.where((e) => e.value.isTip);
      for (final entry in tips) {
        if (tipOrdinal++ % tipStride != 0) continue;
        final tipIdx = entry.key;
        final tip = entry.value;
        final rawY = SceneCoordinateMapper.mapRootY(tip.z, surfaceY, soilHeight);
        final pos = Offset(
          SceneCoordinateMapper.mapRootX(tip.x, worldWidth) + soilX,
          rawY.clamp(surfaceY + 10.0, surfaceY + soilHeight - 10.0).toDouble(),
        );
        rootNodes.add(NetNode(
          pos, 
          'root_tip', 
          id: 'plant_${plant.id}_tip_$tipIdx',
          metadata: {'plantId': plant.id}
        ));
      }
    }

    // 2. Target Nodes (Hotspots and Microbes)
    final hotspots = game.technicalHotspotLayer.children.whereType<ExpandableHotspotNode>();
    for (final h in hotspots) {
      // The node is a centred 80 px box; its origin sits 40 px up-left of the
      // visible dot. Connect the network to the drawn centre.
      otherNodes.add(NetNode(
        h.absolutePositionOf(h.size / 2).toOffset(),
        'hotspot',
        id: 'hotspot_${h.layerId}',
        metadata: {'layerId': h.layerId}
      ));
    }

    final layerComps = game.world.children.whereType<SoilLayerComponent>();
    for (final layer in layerComps) {
      final rhizoHotspots = layer.children.whereType<RhizosphereHotspotComponent>();
      for (final h in rhizoHotspots) {
        otherNodes.add(NetNode(
          h.absolutePositionOf(h.size / 2).toOffset(),
          'rhizosphere_hotspot',
          id: 'rhizo_${h.hotspotId}',
          metadata: {'layerId': h.layerId}
        ));
      }
    }

    final animLayer = game.world.children.whereType<SimulationAnimationLayerComponent>().firstOrNull;
    final biologicalEntities = animLayer?.children.whereType<BiologicalEntitiesComponent>().firstOrNull;
    final microbes = biologicalEntities?.children.whereType<AnimatedMicrobeComponent>() ?? const [];
    for (final m in microbes) {
      otherNodes.add(NetNode(
        m.absolutePositionOf(m.size / 2).toOffset(),
        'microbe',
        id: 'microbe_${m.microbeId}'
      ));
    }

    if (rootNodes.isEmpty || otherNodes.isEmpty) {
      _edges.clear();
      return;
    }

    // RHIZOSPHERE CENTRIC EXPANSION:
    // Build the network by connecting root tips to their nearest neighbors.
    final frontier = <NetNode>[...rootNodes];
    final remainingTargets = <NetNode>[...otherNodes];

    // Search depth limited to keep focus on rhizosphere
    int depth = 0;
    while (frontier.isNotEmpty && depth < 2) {
      final nextFrontier = <NetNode>[];
      
      final nextFrontierSet = <NetNode>{};
      for (final u in frontier) {
        // Find N nearest remaining targets. A partial selection was measured
        // slower than this in-place sort at the real frontier size (56 vs
        // 51 µs per rebuild), so keep the sort.
        remainingTargets.sort((a, b) => (u.pos - a.pos).distanceSquared.compareTo((u.pos - b.pos).distanceSquared));
        
        final maxConnections = (u.type == 'root_tip') ? 2 : 1;
        final potentialTargets = remainingTargets.take(maxConnections).toList();
        
        for (final v in potentialTargets) {
          final dist = (u.pos - v.pos).distance;
          
          // DYNAMIC RANGE: Standard biological range is 100px, 
          // but technical hubs (sensor nodes) have an extended "sensing range" of 250px.
          final double maxRange = (v.type == 'hotspot' || v.type == 'rhizosphere_hotspot') ? 250.0 : 100.0;
          
          if (dist > maxRange) continue; 

          final edge = NetworkEdge(u, v);
          newEdges.add(edge);
          
          final edgeKey = edge.stableId;
          if (!_edgeBirthTimes.containsKey(edgeKey)) {
            _edgeBirthTimes[edgeKey] = time;
          }
          nextFrontier.add(v);
          nextFrontierSet.add(v);
        }
        
        // Remove connected from remaining. A set keeps this O(n) instead of
        // asking a list for membership once per target.
        remainingTargets.removeWhere(nextFrontierSet.contains);
      }
      
      frontier.clear();
      frontier.addAll(nextFrontier);
      depth++;
    }

    // Soft Update: Swap edges
    _edges.clear();
    _edges.addAll(newEdges);
    
    // Cleanup old birth times
    final activeKeys = _edges.map((e) => e.stableId).toSet();
    _edgeBirthTimes.removeWhere((key, _) => !activeKeys.contains(key));
  }

  void _drawSymbioticEdge(
    Canvas canvas,
    NetworkEdge edge,
    double time,
    double zoom,
    double opacity, {
    required ObservationCycle activeCycle,
    required bool flowMode,
    required bool isSchematic,
    required double turgor,
    required double symbiosisFactor,
    required bool batchBundles,
    required Path lowZoomBundles,
  }) {
    final start = edge.a.pos;
    final end = edge.b.pos;

    // Metabolic activity determines thickness and pulse
    final activity = _calculateMetabolism(edge) * (0.4 + 0.8 * symbiosisFactor);
    if (activity < 0.1) return;

    final seed = edge.seed;
    final baseDrift = 25.0 * math.sin(time * 0.5 + seed);
    final mid = Offset((start.dx + end.dx) / 2, (start.dy + end.dy) / 2);
    final diff = end - start;
    if (diff.distance < 1.0) return;
    final normal = Offset(-diff.dy, diff.dx) / diff.distance;

    // BIOLOGICAL BREATHING: Subtle time-based sway synced with plant vitality
    final boost = flowMode ? 2.5 : 1.0;

    final sway = (4.0 + turgor * 6.0) * math.sin(time * (0.4 + turgor * 0.2) + seed) * boost;
    final pulse = 1.0 + 0.06 * math.sin(time * (0.7 + turgor * 0.5) + seed);
    
    final cp = mid + (normal * (baseDrift + sway) * pulse);

    // HYPHAL EXPANSION: Animate new edges growing from root to target
    final edgeKey = edge.stableId;
    final birthTime = _edgeBirthTimes[edgeKey] ?? 0.0;
    final growthAge = ((time - birthTime) * 0.55).clamp(0.0, 1.0);
    
    if (growthAge < 0.05) return;

    // Build the path based on layout mode
    Path baseParticlePath = Path();

    final paint = _threadPaint;
    final strokeBase = (2.5 + activity * 2.0) / zoom; // Thicker threads
    final edgeColor = _getEdgeColor(edge);

    if (isSchematic) {
      // Schematic: Layered Graph Style (Orthogonal routing)
      baseParticlePath
        ..moveTo(start.dx, start.dy)
        ..lineTo(end.dx, start.dy)
        ..lineTo(end.dx, end.dy);

      // Draw standard single line
      if (growthAge < 1.0) {
        final metrics = baseParticlePath.computeMetrics().toList();
        if (metrics.isNotEmpty) {
          final m = metrics.first;
          final extract = m.extractPath(0, m.length * growthAge);
          canvas.drawPath(extract, paint..color = edgeColor.withValues(alpha: 0.3 * opacity * growthAge)..strokeWidth = strokeBase..maskFilter = null);
        }
      } else {
        if (zoom >= 1.2) {
          canvas.drawPath(
            baseParticlePath,
            paint
              ..color = edgeColor.withValues(alpha: 0.06 * opacity)
              ..strokeWidth = strokeBase * 4.0
              ..maskFilter = null,
          );
        }
        canvas.drawPath(
          baseParticlePath,
          paint
            ..color = const Color(0xFFF1F5F9).withValues(alpha: 0.4 * opacity)
            ..strokeWidth = strokeBase
            ..maskFilter = null,
        );
      }
    } else {
      // Organic: Use cubic for more "thread-like" look
      final c1 = Offset.lerp(start, cp, 0.5)!;
      final c2 = Offset.lerp(cp, end, 0.5)!;
      baseParticlePath..moveTo(start.dx, start.dy)..cubicTo(c1.dx, c1.dy, c2.dx, c2.dy, end.dx, end.dy);

      // DRAW HYPHAL BUNDLE (Multiple strands for "Better Visualized" food web)
      final bundle = Path();
      for (int i = 0; i < 3; i++) {
        final threadOffset = normal * (i - 1) * 3.0 / zoom;
        final jitter = 1.2 * math.sin(time * 0.7 + i + seed);

        final threadPath = Path()
          ..moveTo(start.dx, start.dy)
          ..cubicTo(
            c1.dx + threadOffset.dx + jitter, c1.dy + threadOffset.dy + jitter,
            c2.dx + threadOffset.dx - jitter, c2.dy + threadOffset.dy - jitter,
            end.dx, end.dy
          );

        // Apply expansion clipping
        if (growthAge < 1.0) {
          final metrics = threadPath.computeMetrics().toList();
          if (metrics.isNotEmpty) {
            final m = metrics.first;
            final extract = m.extractPath(0, m.length * growthAge);
            canvas.drawPath(extract, paint..color = edgeColor.withValues(alpha: 0.1 * opacity * growthAge));
          }
        } else if (batchBundles) {
          // At normal zoom the three strands are only a few pixels apart.
          // Keep the centre strand only below 1.2× and collect the bundle into
          // one scene-wide path below.
          if (zoom >= 1.2 || i == 1) {
            bundle.addPath(threadPath, Offset.zero);
          }
        } else {
          // High zoom: keep the full strand-by-strand shading.
          if (i == 1) {
            canvas.drawPath(
              threadPath,
              paint
                ..color = edgeColor.withValues(alpha: 0.06 * opacity)
                ..strokeWidth = strokeBase * 4.0
                ..maskFilter = null,
            );
          }

          canvas.drawPath(
            threadPath,
            paint
              ..color = (i == 1 ? const Color(0xFFF1F5F9) : const Color(0xFFCBD5E1))
                  .withValues(alpha: (0.4 - i * 0.1) * opacity)
              ..strokeWidth = strokeBase * (1.0 - i * 0.2)
              ..maskFilter = null,
          );
        }
      }
      if (bundle.getBounds().isEmpty == false) {
        if (batchBundles) {
          lowZoomBundles.addPath(bundle, Offset.zero);
        } else {
          canvas.drawPath(
            bundle,
            paint
              ..color = const Color(0xFFF1F5F9).withValues(alpha: 0.3 * opacity)
              ..strokeWidth = strokeBase
              ..maskFilter = null,
          );
        }
      }
    }

    // 3. Bidirectional Flux Particles (The actual "transfer")
    // Use a unified path for particles
    final particlePath = baseParticlePath;
    _drawFluxPulses(
      canvas,
      particlePath,
      edge,
      time,
      zoom,
      activity,
      opacity,
      activeCycle: activeCycle,
      flowMode: flowMode,
      turgor: turgor,
    );
  }

  double _calculateMetabolism(NetworkEdge edge) {
    final dist = (edge.a.pos - edge.b.pos).distance;
    double activity = (1.0 - (dist / 200)).clamp(0.1, 1.0); // More aggressive falloff

    if (edge.a.type == 'microbe' || edge.b.type == 'microbe') {
      activity += 0.3;
    }
    if (edge.a.type == 'hotspot' || edge.b.type == 'hotspot') {
      activity += 0.8; // High priority for technical sensor nodes
    }
    if (edge.a.type == 'rhizosphere_hotspot' || edge.b.type == 'rhizosphere_hotspot') {
      activity += 0.6; // High intensity biological hub
    }
    if (edge.a.type == 'root_tip' || edge.b.type == 'root_tip') {
      activity += 0.2;
    }

    return activity.clamp(0.0, 2.0);
  }

  Color _getEdgeColor(NetworkEdge edge) {
    if (edge.a.type == 'microbe' || edge.b.type == 'microbe') {
      return const Color(0xFF2DD4BF); // Teal
    }
    if (edge.a.type == 'hotspot' || edge.b.type == 'hotspot') {
      return const Color(0xFFFBBF24); // Amber (Nutrient Transfer)
    }
    if (edge.a.type == 'rhizosphere_hotspot' || edge.b.type == 'rhizosphere_hotspot') {
      return const Color(0xFFD946EF); // Fuchsia (Biological Activity)
    }
    return const Color(0xFF94A3B8).withValues(alpha: 0.5); // Soft Slate for structural connections
  }

  void _drawFluxPulses(
    Canvas canvas,
    Path path,
    NetworkEdge edge,
    double time,
    double zoom,
    double activity,
    double opacity, {
    required ObservationCycle activeCycle,
    required bool flowMode,
    required double turgor,
  }) {
    final metrics = path.computeMetrics().toList();
    if (metrics.isEmpty) return;
    final m = metrics.first;

    // Hundreds of edges make one pulse each visually continuous. At normal
    // zoom every other edge carries a pulse; individual pulses are too small
    // to distinguish, so this halves the raster calls without thinning the
    // displayed flow.
    if (zoom < 1.2 && edge.seed.isOdd) return;
    
    // A pulse needs about two seconds to cross a hypha, so the direction of
    // exchange can be followed instead of glimpsed.
    final speed =
        (0.22 + activity * 0.16 + turgor * 0.12) * (flowMode ? 2.0 : 1.0);
    // One pulse per edge already reads as a continuous flow when hundreds of
    // hyphae are visible. Extra pulses were mostly hidden by overlap.
    final count = flowMode ? 4 : (zoom < 1.2 ? 1 : (1.5 * activity).toInt().clamp(1, 2));

    for (int i = 0; i < count; i++) {
      final t = (time * speed + (i / count)) % 1.0;

      // Routing Logic (edges expand from root-proximal edge.a toward soil edge.b):
      // 1. Carbon (C) -> flows AWAY from root (a -> b)
      // 2. Nutrients (P, N, H2O) -> flow TOWARDS root (b -> a)
      // 3. Default overview -> alternating bidirectional C (amber) <-> P (orange/purple)
      final bool isCarbonPulse =
          activeCycle == ObservationCycle.carbon ||
          (activeCycle == ObservationCycle.none && ((edge.seed + i) % 2 == 0));
      final bool bIsRoot = edge.b.type == 'root_tip';
      final bool flowsFromAToB = isCarbonPulse ? !bIsRoot : bIsRoot;
      final progress = flowsFromAToB ? t : (1.0 - t);

      final tangent = m.getTangentForOffset(m.length * progress);
      if (tangent != null) {
        // Color mapping based on active cycle
        Color pColor = Colors.white;
        switch (activeCycle) {
          case ObservationCycle.nitrogen: pColor = NitrogenForm.nitrate.color; break;
          case ObservationCycle.carbon: pColor = CPKStandards.colorC; break;
          case ObservationCycle.water: pColor = CPKStandards.colorO; break;
          case ObservationCycle.phosphorus: pColor = CPKStandards.colorP; break;
          default:
            pColor = isCarbonPulse ? Colors.amberAccent : CPKStandards.colorP;
        }
        
        // BOOST: Glow and size if flowMode is active
        final radius = (flowMode ? 3.5 : 2.2) / zoom;
        final glowSize = (flowMode ? 8.0 : 4.0) / zoom;

        final pos = tangent.position;

        // At normal zoom the small shadow/glow layers are sub-pixel noise over
        // the thread. Dropping them keeps the moving core readable and avoids
        // a blurred draw for every pulse on every edge.
        if (zoom >= 1.5) {
          canvas.drawCircle(pos + const Offset(1, 1), radius, _shadowPaint..color = Colors.black.withValues(alpha: 0.1 * opacity));
          canvas.drawCircle(
            pos,
            glowSize,
            (_pulseGlowPaint
              ..color = pColor.withValues(alpha: 0.4 * opacity)
              ..maskFilter = MaskFilter.blur(BlurStyle.normal, 4 / zoom))
          );
        }

        // Main Body
        canvas.drawCircle(
          pos,
          radius,
          (_bodyPaint..color = Colors.white.withValues(alpha: 0.9 * opacity)),
        );
        
        canvas.drawCircle(
          pos,
          radius * 0.7,
          _corePaint..color = pColor.withValues(alpha: 0.8 * opacity),
        );

        if (zoom >= 1.5) {
          canvas.drawCircle(
            pos - Offset(radius * 0.3, radius * 0.3),
            radius * 0.4,
            (_specularPaint..color = Colors.white.withValues(alpha: 0.9 * opacity)),
          );
        }
      }
    }
  }

  @override
  void onTapUp(TapUpEvent event) {
    _isPinned = !_isPinned;
    _showInfo(pinned: _isPinned);
    event.handled = true;
  }

  @override
  void onHoverEnter() {
    _showInfo(pinned: false);
  }

  @override
  void onHoverExit() {
    if (!_isPinned) game.ref.read(uIStateProvider.notifier).clearUnpinnedHover();
  }

  void _showInfo({bool pinned = false}) {
    final anchorWorld = Vector2(
      game.soilLeftX + SoilScopeGame.soilColumnWidth / 2,
      game.soilSurfaceY + 200.0,
    );

    final state = game.simulationState;
    final colonization = state?.mycorrhizaState?.rootColonization ?? 0.0;
    final avgHyphae = (state == null || state.profile.layers.isEmpty)
        ? 0.0
        : state.profile.layers.fold<double>(
                0.0,
                (s, l) => s + l.fungalHyphaeDensity,
              ) /
              state.profile.layers.length;

    game.ref
        .read(uIStateProvider.notifier)
        .setHoverInfo(
          HoverInfo(
            title: "SYMBIOSIS NETWORK",
            description:
                "The 'Wood Wide Web' connecting roots, mycorrhizal fungi, and nutrient hotspots. This unified architecture orchestrates the bidirectional exchange of Carbon for Phosphorus and Nitrogen.",
            stats: {
              "Colonization": "${(colonization * 100).toStringAsFixed(0)}%",
              "Hyphae": "${(avgHyphae * 100).toStringAsFixed(0)}%",
              "Nodes": "${_edges.length * 2}",
            },
            isPinned: pinned,
            sourceId: 'soil-symbiosis-network',
            onDismiss: () => _isPinned = false,
            accentColor: const Color(0xFF2DD4BF),
            screenPosition: game.worldToScreen(anchorWorld).toOffset(),
          ),
        );
  }
  /// Finds a path through the symbiotic network from [startWorld] to [endWorld].
  /// Uses simple BFS on the existing graph.
  List<Vector2>? findNetworkPath(Vector2 startWorld, Vector2 endWorld, {double maxDist = 150.0}) {
    if (_edges.isEmpty) return null;

    // 1. Find nearest nodes within reasonable distance
    NetNode? startNode;
    NetNode? endNode;
    double minStartDist = maxDist * maxDist;
    double minEndDist = maxDist * maxDist;

    final allNodes = <NetNode>{};
    for (final edge in _edges) {
      allNodes.add(edge.a);
      allNodes.add(edge.b);
    }

    for (final node in allNodes) {
      final dStart = (startWorld.toOffset() - node.pos).distanceSquared;
      if (dStart < minStartDist) {
        minStartDist = dStart;
        startNode = node;
      }
      final dEnd = (endWorld.toOffset() - node.pos).distanceSquared;
      if (dEnd < minEndDist) {
        minEndDist = dEnd;
        endNode = node;
      }
    }

    if (startNode == null || endNode == null) return null;
    if (startNode == endNode) return [endWorld];

    // 2. BFS Pathfinding
    final Map<NetNode, NetNode?> parentMap = {startNode: null};
    final List<NetNode> queue = [startNode];
    final Set<NetNode> visited = {startNode};

    while (queue.isNotEmpty) {
      final current = queue.removeAt(0);
      if (current == endNode) break;

      for (final edge in _edges) {
        NetNode? neighbor;
        if (edge.a == current) {
          neighbor = edge.b;
        } else if (edge.b == current) {
          neighbor = edge.a;
        }

        if (neighbor != null && !visited.contains(neighbor)) {
          visited.add(neighbor);
          parentMap[neighbor] = current;
          queue.add(neighbor);
        }
      }
    }

    if (!parentMap.containsKey(endNode)) return null;

    // 3. Reconstruct path
    final List<Vector2> path = [endWorld];
    NetNode? curr = endNode;
    while (curr != null) {
      path.insert(0, Vector2(curr.pos.dx, curr.pos.dy));
      curr = parentMap[curr];
    }
    
    // Smooth the start
    path.insert(0, startWorld);
    
    return path;
  }
}

class NetNode {
  final Offset pos;
  final String type;
  final String id; // Added persistent ID
  final Map<String, dynamic>? metadata;
  NetNode(this.pos, this.type, {required this.id, this.metadata});

  @override
  bool operator ==(Object other) => other is NetNode && id == other.id;
  
  @override
  int get hashCode => id.hashCode;
}

class NetworkEdge {
  final NetNode a;
  final NetNode b;

  /// Built once. The getter form rebuilt the same string for every edge on
  /// every frame (edge phase, pulse cadence and map lookups).
  final String stableId;
  late final int seed = stableId.hashCode % 100;

  NetworkEdge(this.a, this.b) : stableId = "${a.id}_${b.id}";

  @override
  bool operator ==(Object other) => other is NetworkEdge && stableId == other.stableId;

  @override
  int get hashCode => stableId.hashCode;
}
