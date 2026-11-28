import 'dart:math' as math;
import 'package:flame/components.dart';
import 'package:flame/game.dart';
import 'package:flame/input.dart';
import 'package:flame/events.dart';
import 'package:material_ui/material_ui.dart' hide Image, PointerMoveEvent;
import '../../../core/debug_log.dart';
import '../../providers/game_provider_reader.dart';
import '../../providers/simulation_provider.dart';
import '../../providers/simulation_session_provider.dart';
import '../../../domain/models/biophysical_state.dart';
import '../../../domain/models/scenario_process_profile.dart';
import '../../providers/locale_provider.dart';
import '../../providers/ui_state_provider.dart';
import '../../providers/theme_provider.dart';
import '../../../l10n/app_localizations.dart';
import 'components/soil_layer_component.dart';
import 'components/soil_background_layer.dart';
import 'components/background_noise_component.dart';
import 'components/simulation_animation_layer_component.dart';
import 'components/animated_plant_component.dart';
import 'components/weather_component.dart';
import 'components/scene_coordinate_mapper.dart';
import 'components/magnifier_group_component.dart';
import 'components/molecule_particle_pool.dart';
import 'components/fertilizer_effect_component.dart';
import 'components/expandable_hotspot_node.dart';
import 'components/inspection_target_tap_router.dart';
import 'components/sky_background_component.dart';
import 'components/soil_symbiosis_network_component.dart';
import 'components/animation_clock.dart';
import 'components/keyboard_focus_cue_component.dart';
import 'components/visual_state_interpolator.dart';

/// Main Flame game for SoilScope simulation visualization.
/// Enforces a unified central simulation column for sky and soil.
class SoilScopeGame extends FlameGame
    with ScrollDetector, ScaleDetector, HasCollisionDetection {
  /// Snapshot-only provider access. Flame objects outlive widgets, so they
  /// must not hold a lifecycle-bound [WidgetRef].
  final GameProviderReader ref;

  SoilScopeGame(this.ref) {
    debugLog('[SoilScopeGame] Constructor called');
    technicalHotspotLayer = Component()..priority = 2500;
    keyboardFocusCue = KeyboardFocusCueComponent();
  }

  /// Reference logical size for coordinate calculations.
  static final Vector2 logicalSize = Vector2(1200, 900);

  /// Width of the interactive simulation column.
  static const double simulationWidth = 1200.0;

  static double get soilColumnWidth => simulationWidth;

  /// Unified width for the visual background coverage (Sky + Soil).
  static const double visualColumnWidth = 16000.0;

  /// Simulation surface position.
  /// Increased to 0.7 to give more room for the atmosphere/plant.
  static const double atmosphereFraction = 0.7;

  BiophysicalState? _lastState;
  BiophysicalState? _lastAnimationState;
  final VisualStateInterpolator _visualState = VisualStateInterpolator(
    transitionSeconds: 0.2,
  );
  ScenarioProcessProfile _scenarioProcessProfile = ScenarioProcessProfile.empty;
  List<Vector2> _rootTipWorldPositions = const [];
  List<Vector2> _foliageWorldPositions = const [];
  final AnimationClock _animationClock = AnimationClock();
  BiophysicalState? _pendingSceneState;
  SimulationSessionState? _pendingSceneSession;
  BiophysicalState? _pendingAnimationState;
  double _startZoom = 1.0;
  bool _inspectionPaused = false;
  bool _simulationIsRunning = false;
  bool _reducedMotion = false;
  Component? _keyboardTarget;

  late AppLocalizations l10n;

  // Layout Getters
  double get soilSurfaceY => logicalSize.y * atmosphereFraction;
  double get soilLeftX => (logicalSize.x - simulationWidth) / 2;

  /// Horizontal centre of the one-square-metre plot that the plant occupies.
  double get plotCenterX =>
      soilLeftX + SceneCoordinateMapper.plotCenterX(simulationWidth);

  /// The soil column fills the remaining space below the atmosphere.
  double get soilColumnHeight => logicalSize.y - soilSurfaceY;

  /// Sum of thicknesses of the currently rendered active layers.
  double get activeProfileThickness {
    final state = simulationState;
    if (state == null || state.profile.layers.isEmpty) return 1.0;
    // We take top 3 layers for the visual column
    final activeLayers = state.profile.layers.take(3);
    return activeLayers.fold(0.0, (sum, l) => sum + l.thickness);
  }

  late final Component technicalHotspotLayer;
  late final KeyboardFocusCueComponent keyboardFocusCue;
  final Map<String, SoilLayerComponent> _layerComponents = {};
  MoleculeParticlePool? moleculePool;

  @override
  void update(double dt) {
    // Process sync buffer before simulation update
    if (_syncActionBuffer.isNotEmpty) {
      final actions = List<void Function()>.from(_syncActionBuffer);
      _syncActionBuffer.clear();
      for (final action in actions) {
        action();
      }
    }

    // Coalesce scene rebuilds requested by multiple provider listeners into a
    // single topology update for this frame. This prevents layer/plant nodes
    // from being removed and recreated more than once per state tick.
    final pendingSceneState = _pendingSceneState;
    final pendingSceneSession = _pendingSceneSession;
    _pendingSceneState = null;
    _pendingSceneSession = null;
    if (pendingSceneState != null && pendingSceneSession != null) {
      _updateScene(pendingSceneState, pendingSceneSession);
    }

    // Selecting an element for its info is an inspection mode: freeze the
    // canvas animation while leaving the simulation isolate and Flutter HUD
    // responsive. The next frame after the card is dismissed resumes normally.
    final wasInspectionPaused = _inspectionPaused;
    _inspectionPaused = _readInspectionPaused();
    if (wasInspectionPaused && !_inspectionPaused) {
      final pending = _pendingAnimationState;
      _pendingAnimationState = null;
      if (pending != null) _applyAnimationState(pending);
    }
    if (_reducedMotion && _lastState != null) {
      // A preference change must not leave a half-finished visual transition
      // running; snap to the current authoritative snapshot instead.
      _visualState.setTarget(_lastState!, immediate: true);
    }
    // Use the authoritative run flag rather than the displayed snapshot.
    // A paused visual snapshot can still be catching up right after a resume;
    // deriving isRunning from it would keep visualDt at zero and deadlock the
    // transition that is supposed to catch it up.
    _animationClock.tick(
      dt,
      isRunning: _simulationIsRunning,
      isScrubbing: _readIsScrubbing(),
      inspectionPaused: _inspectionPaused,
      reducedMotion: _reducedMotion,
    );
    final frameDt = _animationClock.frameDt;

    if (!_inspectionPaused) {
      // Transitions are part of the simulation's visual motion. Only live
      // playback may advance them; paused, historical and hidden frames keep
      // the displayed value fixed.
      _visualState.advance(_animationClock.visualDt);
      super.update(_reducedMotion ? 0 : frameDt);
    } else {
      // Keep the component lifecycle moving while the visual clock is frozen.
      // A zero delta mounts components added by a new selection (for example
      // the metrics of another hotspot) without advancing any animation, so
      // another object can be inspected without closing the pinned card first.
      super.update(0);
      // Magnifiers live in the viewport, outside the simulation world. Keep
      // their fade/position updates running so selecting a microscope target
      // can actually reveal the microscope while the world itself is frozen.
      final magnifierGroup = camera.viewport.children
          .query<MagnifierGroupComponent>()
          .firstOrNull;
      magnifierGroup?.updateForInspectionPause(frameDt);
    }
    if (_simulationIsRunning && !_inspectionPaused) {
      _updateMassFlow(frameDt);
    }
  }

  /// Whether the canvas is frozen so the selected info can be inspected.
  bool get isInspectionPaused => _inspectionPaused;

  bool _readInspectionPaused() {
    try {
      return ref.read(inspectionPausedProvider);
    } catch (_) {
      return false;
    }
  }

  bool _readIsScrubbing() {
    try {
      return ref.read(simulationSessionProvider).isScrubbing;
    } catch (_) {
      return false;
    }
  }

  Vector2 worldToScreen(Vector2 worldPos) {
    final zoom = camera.viewfinder.zoom;
    final camPos = camera.viewfinder.position;
    final viewportSize = camera.viewport.size;
    return Vector2(
      (worldPos.x - camPos.x) * zoom + viewportSize.x / 2,
      (worldPos.y - camPos.y) * zoom + viewportSize.y / 2,
    );
  }

  double _massFlowAccumulator = 0;

  void _updateMassFlow(double dt) {
    _massFlowAccumulator += dt;
    // Subtract the interval instead of resetting to zero so a 2.1 s frame
    // does not silently stretch the sync period.
    while (_massFlowAccumulator >= 2.0) {
      _massFlowAccumulator -= 2.0;
      final layers = world.children.query<SoilLayerComponent>();
      for (final layer in layers) {
        layer.triggerSubComponentSync();
      }
    }
  }

  @override
  double currentTime() => _animationClock.visualElapsed;

  double uiTime() => _animationClock.uiElapsed;

  AnimationClock get animationClock => _animationClock;

  AnimationMode get animationMode => _animationClock.mode;

  BiophysicalState? get simulationState {
    if (_visualState.value != null) return _visualState.value;
    if (_lastState != null) return _lastState;
    try {
      return ref.read(displayedSimulationStateProvider);
    } catch (_) {
      return null;
    }
  }

  /// State the canvas should draw. It is interpolated between engine snapshots
  /// so the 5 Hz simulation does not visibly step at 60 fps. The HUD keeps
  /// using the provider's exact snapshot.
  BiophysicalState get displayedState =>
      _visualState.value ??
      _lastState ??
      ref.read(displayedSimulationStateProvider);

  /// Scenario-derived emphasis used by process animations and soil texture.
  ScenarioProcessProfile get scenarioProcessProfile => _scenarioProcessProfile;

  List<Vector2> get rootTipWorldPositions => _rootTipWorldPositions;
  List<Vector2> get foliageWorldPositions => _foliageWorldPositions;

  @override
  Future<void> onLoad() async {
    debugLog('[SoilScopeGame] onLoad started');
    await super.onLoad();
    try {
      debugLog('[SoilScopeGame] onLoad: attempting to read l10n');
      l10n = ref.read(appLocalizationsProvider);
      debugLog('[SoilScopeGame] l10n loaded successfully');
    } catch (e) {
      debugLog('[SoilScopeGame] l10n loading failed: $e, using fallback');
      try {
        l10n = lookupAppLocalizations(const Locale('en'));
      } catch (e2) {
        debugLog('L10n fallback failed: $e2');
      }
    }

    // Synchronize the particle physics isolate domain with the canvas geometry.
    try {
      ref.read(simulationProvider.notifier).configureParticleDomain(
            soilLeftX,
            soilLeftX + simulationWidth,
            logicalSize.y,
            soilSurfaceY,
          );
    } catch (_) {
      // Isolated test harnesses without a full Simulation provider ignore this.
    }

    // Initial camera: centre the simulated plot, not the decorative margins.
    camera.viewfinder.anchor = Anchor.center;
    camera.viewfinder.position = Vector2(plotCenterX, logicalSize.y / 2);
    camera.viewfinder.zoom = 1.0;

    // 0. Absolute Backgrounds (Screen Space, pinned to game.size)
    debugLog('[SoilScopeGame] Adding static backgrounds');
    add(SkyBackgroundComponent());
    add(SoilBasementComponent());

    // 1. Viewport HUD (Stays fixed)
    camera.viewport.add(BackgroundNoiseComponent()..priority = -100);

    // Large background sky/soil coverage (Vast width to prevent black edges)
    world.add(
      WeatherComponent(
        size: Vector2(visualColumnWidth, soilSurfaceY),
        position: Vector2(-visualColumnWidth / 2 + logicalSize.x / 2, 0),
      )..priority = -100,
    );

    world.add(SoilBackgroundLayer()..priority = -200);

    // The main simulation layers
    debugLog('[SoilScopeGame] Adding SimulationAnimationLayerComponent');
    world.add(SimulationAnimationLayerComponent()..priority = 200);

    // Soil Symbiosis Network (Between passive hotspots/layers and active particles/roots)
    world.add(SoilSymbiosisNetworkComponent()..priority = 2000);

    // TECHNICAL OVERLAY (Always on top of world components)
    world.add(technicalHotspotLayer);

    // Inspection targets sit inside the soil and under the technical overlay,
    // so give them a dedicated tap route above both without changing the
    // rendering order of the layers and hotspots around them. Layer icons and
    // rhizosphere hotspots need a route above passive process overlays, but
    // below the technical hotspot overlay so a data hotspot drawn on top still
    // keeps its tap.
    world.add(InspectionTargetTapRouter());
    world.add(CanvasAnchorTapRouter());

    // Keyboard target reticle; kept in the world so camera changes track it.
    world.add(keyboardFocusCue);

    // Background tap fallback for deselecting layers/inspectors
    world.add(BackgroundTapComponent()..priority = -50);

    camera.viewport.add(MagnifierGroupComponent());
    debugLog('[SoilScopeGame] onLoad finished');
  }

  @override
  void onScroll(PointerScrollInfo info) {
    final zoomDelta = -info.scrollDelta.global.y / 500.0;
    final oldZoom = camera.viewfinder.zoom;
    final minZoom = logicalSize.x / size.x;
    final newZoom = (oldZoom + zoomDelta)
        .clamp(math.min(0.8, minZoom), 10.0)
        .toDouble();

    // Zoom towards cursor
    final cursorPosition = info.eventPosition.global;
    final worldCursorBefore = camera.globalToLocal(cursorPosition);

    camera.viewfinder.zoom = newZoom;

    final worldCursorAfter = camera.globalToLocal(cursorPosition);
    camera.viewfinder.position += (worldCursorBefore - worldCursorAfter);

    _clampCamera();
  }

  @override
  void onScaleStart(ScaleStartInfo info) {
    _startZoom = camera.viewfinder.zoom;
  }

  @override
  void onScaleUpdate(ScaleUpdateInfo info) {
    final double scaleFactor = info.scale.global.y;
    final oldZoom = camera.viewfinder.zoom;
    final newZoom = (_startZoom * scaleFactor).clamp(0.8, 10.0).toDouble();

    if (newZoom != oldZoom) {
      // Use the raw Flutter focalPoint for maximum compatibility
      final focalPoint = info.raw.focalPoint;
      final cursorPosition = Vector2(focalPoint.dx, focalPoint.dy);
      final worldCursorBefore = camera.globalToLocal(cursorPosition);

      camera.viewfinder.zoom = newZoom;

      final worldCursorAfter = camera.globalToLocal(cursorPosition);
      camera.viewfinder.position += (worldCursorBefore - worldCursorAfter);
    }

    // Allow panning regardless of zoom level to enable mobile exploration of edges
    camera.viewfinder.position -= info.delta.global / camera.viewfinder.zoom;
    _clampCamera();
  }

  void resetCamera() {
    camera.viewfinder.position = Vector2(plotCenterX, soilSurfaceY);
    camera.viewfinder.zoom = 1.35;
    _clampCamera();
  }

  /// Whether decorative canvas motion is currently suppressed by the
  /// platform's reduced-motion preference.
  bool get reducedMotion => _reducedMotion;

  Component? get keyboardTarget => _keyboardTarget;

  /// Human-readable label used by the canvas semantics live region.
  String? get keyboardTargetLabel {
    final target = _keyboardTarget;
    if (target is SoilLayerComponent) return target.keyboardLabel;
    if (target is AnimatedPlantComponent) return target.keyboardLabel;
    return null;
  }

  bool get keyboardFocusCueActive => keyboardFocusCue.isActive;

  Vector2? get keyboardFocusCuePosition =>
      keyboardFocusCue.isActive ? keyboardFocusCue.position.clone() : null;

  void setReducedMotion(bool value) {
    if (_reducedMotion == value) return;
    _reducedMotion = value;
    if (value && _lastState != null) {
      _visualState.setTarget(_lastState!, immediate: true);
    }
  }

  /// Moves the camera by a screen-space delta, used by keyboard navigation.
  void panCameraBy(Vector2 screenDelta) {
    final zoom = camera.viewfinder.zoom;
    camera.viewfinder.position += screenDelta / zoom;
    _clampCamera();
  }

  /// Zooms by [factor] while keeping the camera inside its bounds.
  void zoomCameraBy(double factor) {
    final nextZoom = (camera.viewfinder.zoom * factor)
        .clamp(0.8, 10.0)
        .toDouble();
    if (nextZoom == camera.viewfinder.zoom) return;
    camera.viewfinder.zoom = nextZoom;
    _clampCamera();
  }

  /// Selects and centers the next keyboard-inspectable canvas target.
  ///
  /// Soil layers and plants are the stable, visible targets shared by touch
  /// and keyboard users. Cycling only moves focus; activation through Enter or
  /// Space opens the inspection card.
  void focusNextInspectable({bool reverse = false}) {
    final targets = _keyboardTargets();
    if (targets.isEmpty) {
      _keyboardTarget = null;
      keyboardFocusCue.clear();
      return;
    }
    final currentIndex = _keyboardTarget == null
        ? -1
        : targets.indexOf(_keyboardTarget!);
    final nextIndex = currentIndex < 0
        ? (reverse ? targets.length - 1 : 0)
        : (currentIndex + (reverse ? -1 : 1) + targets.length) % targets.length;
    final target = targets[nextIndex];
    _keyboardTarget = target;
    if (target is PositionComponent) {
      final targetCenter = target.absolutePositionOf(target.size / 2);
      camera.viewfinder.position = targetCenter;
      _clampCamera();
      keyboardFocusCue.focusAt(targetCenter);
    } else {
      keyboardFocusCue.clear();
    }
  }

  /// Activates the current keyboard target, if any.
  void activateKeyboardTarget() {
    final target = _keyboardTarget;
    if (target == null) return;
    if (!target.isMounted) {
      _keyboardTarget = null;
      keyboardFocusCue.clear();
      return;
    }
    _activateKeyboardTarget(target);
  }

  void clearKeyboardTarget() {
    _keyboardTarget = null;
    keyboardFocusCue.clear();
  }

  void _activateKeyboardTarget(Component target) {
    if (target is SoilLayerComponent) {
      target.activateFromKeyboard();
    } else if (target is AnimatedPlantComponent) {
      target.activateFromKeyboard();
    }
  }

  List<Component> _keyboardTargets() {
    final targets = <Component>[
      ...world.descendants().whereType<SoilLayerComponent>(),
      ...world.descendants().whereType<AnimatedPlantComponent>(),
    ];
    targets.sort((a, b) {
      double y(Component component) => component is PositionComponent
          ? component.absolutePositionOf(component.size / 2).y
          : 0;
      double x(Component component) => component is PositionComponent
          ? component.absolutePositionOf(component.size / 2).x
          : 0;
      final yOrder = y(a).compareTo(y(b));
      return yOrder != 0 ? yOrder : x(a).compareTo(x(b));
    });
    return targets;
  }

  void _clampCamera() {
    if (camera.viewfinder.zoom <= 0.05) {
      camera.viewfinder.zoom = 1.35;
    }
    final halfView = (logicalSize / 2) / camera.viewfinder.zoom;
    final minX = halfView.x - 100;
    final maxX = logicalSize.x - halfView.x + 100;

    bool hasMicroscope = false;
    try {
      hasMicroscope = ref.read(simulationSessionProvider).isMicroscopeEnabled;
    } catch (_) {
      // Safe default until initialized
    }
    final panelHeight = hasMicroscope ? 160.0 : 110.0;
    final soilBottom = soilSurfaceY + soilColumnHeight;

    final minY = halfView.y - 100;
    // New maxY formula to prevent soil from being under the panel
    final maxY =
        soilBottom -
        (logicalSize.y / 2 - panelHeight - 20) / camera.viewfinder.zoom;

    if (minX <= maxX) {
      camera.viewfinder.position.x = camera.viewfinder.position.x.clamp(
        minX,
        maxX,
      );
    } else {
      camera.viewfinder.position.x = plotCenterX;
    }

    if (minY <= maxY) {
      camera.viewfinder.position.y = camera.viewfinder.position.y.clamp(
        minY,
        maxY,
      );
    } else {
      // Anchor soil bottom above the panel
      camera.viewfinder.position.y = maxY;
    }
  }

  final List<void Function()> _syncActionBuffer = [];

  /// External reactive updates from UI/Riverpod
  void updateL10n(AppLocalizations next) {
    if (next != l10n) {
      _syncActionBuffer.add(() => l10n = next);
    }
  }

  void updateSession(BiophysicalState state, SimulationSessionState session) {
    _syncActionBuffer.add(() {
      _lastState = state;
      // Scrubbing is direct manipulation: the soil should follow the thumb
      // immediately instead of lagging one transition behind it.
      _visualState.setTarget(
        state,
        immediate: _reducedMotion || _readIsScrubbing() || !state.isRunning,
      );
      _pendingSceneState = state;
      _pendingSceneSession = session;
    });
  }

  void updateIsRunning(bool isRunning, BiophysicalState state) {
    _syncActionBuffer.add(() {
      _simulationIsRunning = isRunning;
      _lastState = state;
      _visualState.setTarget(
        state,
        immediate: _reducedMotion || _readIsScrubbing() || !isRunning,
      );
      _scenarioProcessProfile = ScenarioProcessProfile.fromState(state);
    });
  }

  void updateBiophysicalState(BiophysicalState next) {
    _syncActionBuffer.add(() {
      _lastState = next;
      _visualState.setTarget(
        next,
        immediate: _reducedMotion || _readIsScrubbing() || !next.isRunning,
      );
      _scenarioProcessProfile = ScenarioProcessProfile.fromState(next);
      _applyAnimationState(next);
    });
  }

  void updateTimeScale(double timeScale, BiophysicalState state) {
    _syncActionBuffer.add(() {
      _lastState = state;
      _visualState.setTarget(
        state,
        immediate: _reducedMotion || _readIsScrubbing() || !state.isRunning,
      );
      _scenarioProcessProfile = ScenarioProcessProfile.fromState(state);
    });
  }

  @override
  void onMount() {
    debugLog('[SoilScopeGame] onMount started');
    super.onMount();

    try {
      final initialState = ref.read(displayedSimulationStateProvider);
      final session = ref.read(simulationSessionProvider);
      debugLog('[SoilScopeGame] onMount: performing initial _updateScene');
      _visualState.reset(initialState);
      _simulationIsRunning = initialState.isRunning;
      _updateScene(initialState, session);
      _lastState = initialState;
    } catch (e) {
      debugLog('Error reading initial state in onMount: $e');
    }
    _clampCamera();
    debugLog('[SoilScopeGame] onMount finished');
  }

  @override
  void onRemove() {
    debugLog('[SoilScopeGame] onRemove');
    _animationClock.reset();
    _layerComponents.clear();
    super.onRemove();
  }

  @override
  void onGameResize(Vector2 size) {
    debugLog('[SoilScopeGame] onGameResize: ${size.x}x${size.y}');
    super.onGameResize(size);

    // Ensure we always fill the width with the central column at minimum
    final fitZoom = size.x > 0 ? (size.x / logicalSize.x) : 1.35;
    if (camera.viewfinder.zoom < fitZoom) {
      camera.viewfinder.zoom = fitZoom;
    }
    if (camera.viewfinder.zoom <= 0.05) {
      camera.viewfinder.zoom = 1.35;
    }

    // Centering the simulation plot and clamping
    camera.viewfinder.position = Vector2(plotCenterX, soilSurfaceY);
    _clampCamera();

    if (_lastState != null) {
      final session = ref.read(simulationSessionProvider);
      _updateScene(_lastState!, session);
    }
  }

  /// Applies the animation-layer part of a state update once per distinct
  /// snapshot. The scene update and the displayed-state listener can both
  /// arrive for the same tick; without this guard every state would rebuild
  /// flux indicators and inspection targets twice.
  void _applyAnimationState(BiophysicalState state) {
    // Do not consume the dedupe slot while the canvas is frozen. Keep only
    // the latest snapshot and apply it on the first resumed frame; otherwise a
    // state update that arrives while an inspection card is open is lost.
    if (_inspectionPaused) {
      _pendingAnimationState = state;
      return;
    }
    _pendingAnimationState = null;
    if (identical(_lastAnimationState, state)) return;
    _lastAnimationState = state;
    final animLayer = world.children
        .query<SimulationAnimationLayerComponent>()
        .firstOrNull;
    animLayer?.updateState(state);
  }

  void _updateScene(BiophysicalState state, SimulationSessionState session) {
    _scenarioProcessProfile = ScenarioProcessProfile.fromState(state);
    final double soilAreaY = soilSurfaceY;
    final double soilAreaHeight = soilColumnHeight;
    final double soilX = soilLeftX;
    final double soilColumnWidth_ = simulationWidth;

    // Include all active soil layers in profile
    final activeLayers = state.profile.layers;
    final activeIds = activeLayers.map((l) => l.id).toSet();

    for (var layerId in _layerComponents.keys.toList()) {
      if (!activeIds.contains(layerId)) {
        _layerComponents.remove(layerId)?.removeFromParent();
        // Hotspots live in a global overlay, so removing the layer component
        // does not remove them. Clear the layer's nodes as well; otherwise a
        // later reassignment of the same layer id keeps stale targets around.
        final staleNodes = technicalHotspotLayer.children
            .query<ExpandableHotspotNode>()
            .where((node) => node.layerId == layerId)
            .toList();
        for (final node in staleNodes) {
          node.removeFromParent();
        }
      }
    }

    final double totalThickness = activeLayers.fold(
      0.0,
      (sum, l) => sum + l.thickness,
    );
    final double scaleY = soilAreaHeight / totalThickness;

    double currentY = soilAreaY;
    for (final layer in activeLayers) {
      final double layerHeight = layer.thickness * scaleY;
      final Rect layerRect = Rect.fromLTWH(
        soilX,
        currentY,
        soilColumnWidth_,
        layerHeight,
      );
      final bool isSelected = session.selectedLayerId == layer.id;

      final existing = _layerComponents[layer.id];
      final SoilLayerComponent layerComp;
      if (existing != null) {
        layerComp = existing;
      } else {
        layerComp = SoilLayerComponent(
          layerId: layer.id,
          initialLayer: layer,
          initialRect: layerRect,
          isSelected: isSelected,
        );
        // Keep the reference before Flame mounts the component. A second scene
        // update in the same frame would otherwise miss the pending layer and
        // add a duplicate (and duplicate hotspot nodes).
        _layerComponents[layer.id] = layerComp;
        world.add(layerComp);
      }

      layerComp.updateLayerRect(
        Vector2(layerRect.left, layerRect.top),
        Vector2(layerRect.width, layerRect.height),
      );

      currentY += layerHeight;
    }

    // 2. Update Animations
    _applyAnimationState(state);

    // 3. Update Magnifiers (Handled by component update, no explicit call needed here)

    final List<Vector2> tips = [];
    final List<Vector2> foliage = [];

    for (final plant in state.plants) {
      for (final n in plant.rootSystem) {
        if (n.isTip) {
          tips.add(
            Vector2(
              SceneCoordinateMapper.mapRootX(
                    n.x,
                    simulationWidth,
                  ) +
                  soilX,
              SceneCoordinateMapper.mapRootY(n.z, soilSurfaceY, soilAreaHeight),
            ),
          );
        }
      }

      // Foliage points (approximate canopy centers)
      final shootPos = SceneCoordinateMapper.mapShootPosition(
        simulationWidth,
        soilSurfaceY,
      );
      final visualHeight = SceneCoordinateMapper.plantVisualHeight(plant);
      foliage.add(
        Vector2(shootPos.x + soilX, soilSurfaceY - visualHeight * 0.6),
      );
    }

    _rootTipWorldPositions = tips;
    _foliageWorldPositions = foliage;
  }

  void triggerFertilizerEffect(Map<String, Color> colors) {
    if (colors.isEmpty) return;

    final roots = _rootTipWorldPositions;
    final anchor = roots.isNotEmpty
        ? roots.first.clone()
        : Vector2(soilLeftX + simulationWidth / 2, soilSurfaceY + 70.0);

    world.add(
      FertilizerEffectComponent(position: anchor, nutrientColors: colors),
    );
    triggerPlantGrowth();
  }

  void triggerPlantGrowth() {
    final animLayer = world.children
        .query<SimulationAnimationLayerComponent>()
        .firstOrNull;
    if (animLayer != null) {
      final plants = animLayer.children.query<AnimatedPlantComponent>();
      for (final plant in plants) {
        plant.triggerGrowth();
      }
    }
  }

  @override
  Color backgroundColor() {
    try {
      final themeMode = ref.read(themeModeProvider);
      if (themeMode == ThemeMode.light) {
        return const Color(0xFFF1F5F9); // Slate 50 (Snowy)
      }
    } catch (_) {
      // Fallback for early render calls
    }
    return const Color(0xFF0B101E); // Deep Nordic Night
  }
}

/// A full-screen component that handles background taps to deselect layers.
/// By having a low priority and only handling taps not caught by others,
/// it prevents the flickering issue where a layer is selected and immediately deselected.
class BackgroundTapComponent extends Component
    with HasGameReference<SoilScopeGame>, TapCallbacks {
  @override
  void onTapUp(TapUpEvent event) {
    // This component is the fallback for taps not caught by an interactive
    // layer, hotspot or entity. Clear both the visual selection and the info
    // card no matter where the empty tap landed (mouse or touch).
    game.ref.read(simulationSessionProvider.notifier).selectLayer(null);
    game.ref.read(simulationSessionProvider.notifier).selectInspector(null);
    game.ref.read(uIStateProvider.notifier).setHoverInfo(null);
  }

  @override
  bool containsLocalPoint(Vector2 point) => true; // Cover everything
}
