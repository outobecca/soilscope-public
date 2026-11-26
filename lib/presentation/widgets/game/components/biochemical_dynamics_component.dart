import 'dart:math' as math;
import 'package:flame/components.dart';
import 'package:material_ui/material_ui.dart' show Colors;
import '../soil_scope_game.dart';
import '../../../providers/simulation_provider.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../../domain/models/plant.dart';
import '../../../../domain/solvers/particle_physics_solver.dart';
import 'rhizosphere_hotspot_component.dart';
import 'molecule_particle_component.dart';
import 'bubble_component.dart';
import 'molecule_renderer.dart';
import 'scene_coordinate_mapper.dart';
import 'data_hotspot_component.dart';
import 'soil_layer_component.dart';
import 'soil_symbiosis_network_component.dart';
import 'animated_plant_component.dart';
import 'riverpod_lifecycle_mixin.dart';
import '../../../providers/ui_state_provider.dart';
import '../../../../core/biophysics_utils.dart';
import '../../../../core/cpk_standards.dart';
import '../../../../core/model_config.dart';
import '../../../../core/simulation_constants.dart';
import 'process_label_component.dart';
import 'visual_seed.dart';

/// Orchestrates small-scale biochemical animations like root exudates,
/// enzymatic hotspots, and gas bubbles for all plants.
class BiochemicalDynamicsComponent extends Component
    with HasGameReference<SoilScopeGame>, RiverpodLifecycleMixin {
  final math.Random _random = visualRandom(const ['biochemical-dynamics']);
  double _lastSync = 0;

  bool _isRunning = false;
  double _photosynthesisLabelTimer = 0;
  double _transpirationLabelTimer = 0;
  double _nutrientUptakeLabelTimer = 0;

  @override
  void onMount() {
    super.onMount();

    listenProvider<bool>(
      simulationProvider.select((s) => s.isRunning),
      (prev, next) => _isRunning = next,
      fireImmediately: true,
    );
  }

  @override
  void update(double dt) {
    super.update(dt);
    if (!_isRunning) return;

    _lastSync += dt;

    if (_lastSync > 1.0) {
      _syncMolecularParticles();
      _lastSync = 0;
    }

    _spawnExudates(dt);
    _spawnBubbles(dt);
    _spawnNitrogenCycleFlow(dt);
    _spawnNitrateReductionFlow(dt);
    _spawnGasExchangeFlows(dt);
    _spawnWaterCycleFlows(dt);
  }

  void _spawnExudates(double dt) {
    final state = game.simulationState;
    if (state == null) return;

    final pool = game.moleculePool;
    if (pool == null) return;

    final existingCount = pool.activeCount;
    if (existingCount > 25) return;

    final worldWidth = SoilScopeGame.soilColumnWidth;
    final surfaceY = game.soilSurfaceY;
    final soilHeight = game.soilColumnHeight;

    for (final plant in state.plants) {
      final nodes = plant.rootSystem;
      if (nodes.isNotEmpty && plant.totalBiomass > 1.0) {
        // Exudation depends on biomass and stress
        final activityFactor = (plant.totalBiomass / 1000.0).clamp(0.01, 1.0);

        // REDUCED: Decreased spawn frequency for better visibility
        if (_random.nextDouble() < 0.01 * activityFactor * dt) {
          final node = nodes[_random.nextInt(nodes.length)];
          final pos = Vector2(
            SceneCoordinateMapper.mapRootX(node.x, worldWidth) + game.soilLeftX,
            SceneCoordinateMapper.mapRootY(node.z, surfaceY, soilHeight),
          );

          // Find layer to consume Carbon from
          final layer = state.profile.layers.firstWhere(
            (l) => node.z >= l.depth && node.z <= l.depth + l.thickness,
            orElse: () => state.profile.layers.first,
          );

          // MASS CONSERVATION: Consume POM/Labile C from state.
          final amount = ModelConfig.of('interaction.exudateCarbonCost');
          final isCarbon = _random.nextDouble() < 0.7;
          final consumed = game.ref
              .read(simulationProvider.notifier)
              .consumeResource(
                layer.id,
                isCarbon ? 'labileCarbon' : 'nitrate',
                amount,
              );

          if (consumed) {
            Vector2 target =
                pos + Vector2((_random.nextDouble() - 0.5) * 60, 80);
            final hotspots = game.world.children
                .whereType<SoilLayerComponent>()
                .expand((l) => l.children.whereType<DataHotspotComponent>())
                .where(
                  (h) => h.label.contains('POM') || h.label.contains('Mic'),
                )
                .toList();

            if (hotspots.isNotEmpty) {
              target = hotspots[_random.nextInt(hotspots.length)].position;
            }

            final vel =
                (target - pos).normalized() *
                (40.0 + _random.nextDouble() * 20);

            // PATHFINDING (Task 5/6): Use symbiotic network if possible
            List<Vector2>? networkPath;
            final network = game.world.children
                .query<SoilSymbiosisNetworkComponent>()
                .firstOrNull;
            if (network != null) {
              networkPath = network.findNetworkPath(pos, target);
            }

            game.moleculePool?.spawn(
              type: isCarbon
                  ? MoleculeType.labileCarbon
                  : MoleculeType.organicNitrogen,
              position: pos,
              velocity: vel,
              targetPosition: target,
              path: networkPath,
              seed: _random.nextInt(100),
              lifeTime: 6.5, // Increased lifetime for complex paths
            );
          }
        }
      }
    }
  }

  void _spawnNitrogenCycleFlow(double dt) {
    final state = game.simulationState;
    if (state == null) return;

    final flowMode = game.ref.read(particleFlowModeProvider);
    final process = game.scenarioProcessProfile;

    final worldWidth = SoilScopeGame.soilColumnWidth;
    final surfaceY = game.soilSurfaceY;
    final soilHeight = game.soilColumnHeight;

    // Root uptake is an active process even while the particle pool is at its
    // cap, so emit its marker before the particle-budget return below. The
    // marker follows the same root-to-canopy vascular path as the nutrient
    // molecules, so "nutrient uptake" visibly moves through the plant instead
    // of floating in place above the root tip.
    final uptakePlants = state.plants
        .where((plant) => plant.rootSystem.any((node) => node.isTip))
        .toList();
    if (uptakePlants.isEmpty) {
      _nutrientUptakeLabelTimer = 0;
    } else {
      _nutrientUptakeLabelTimer -= dt;
      if (_nutrientUptakeLabelTimer <= 0 &&
          _hasLabelCapacity(ProcessMarkerType.nutrientUptake)) {
        final plant = uptakePlants[_random.nextInt(uptakePlants.length)];
        final tips = plant.rootSystem.where((node) => node.isTip).toList();
        final tipNode = tips[_random.nextInt(tips.length)];
        final tipPosition = Vector2(
          SceneCoordinateMapper.mapRootX(tipNode.x, worldWidth) +
              game.soilLeftX,
          SceneCoordinateMapper.mapRootY(tipNode.z, surfaceY, soilHeight),
        );
        final vascularPath = _plantComponentFor(
          plant.id,
        )?.getPlantVascularPath(tipPosition);
        final markerPath = (vascularPath != null && vascularPath.length > 1)
            ? vascularPath
            : null;
        const markerSpeed = 60.0;
        final pathLength = _polylineLength(markerPath);

        game.world.add(
          ProcessLabel(
            type: ProcessMarkerType.nutrientUptake,
            color: CPKStandards.colorN,
            position:
                markerPath?.first.clone() ?? tipPosition + Vector2(34, -6),
            path: markerPath,
            pathSpeed: markerSpeed,
            // The marker is an animation of flow through the plant; it must
            // not intercept taps meant for the stem it is crossing.
            interactive: false,
            lifeTime: markerPath != null
                ? (pathLength / markerSpeed + 0.5).clamp(4.0, 24.0)
                : 5.0,
            showTitle: true,
          ),
        );
        _nutrientUptakeLabelTimer = SimulationConstants.processLabelInterval;
      }
    }

    final pool = game.moleculePool;
    if (pool == null) return;

    final existingCount = pool.activeCount;
    // A leaching or immobilization scenario should look busy even before the
    // user turns on the generic "flow mode" toggle.
    final scenarioParticleBudget =
        (process.leaching * 18 + process.immobilization * 10).round();
    final maxParticles = flowMode ? 60 : 15 + scenarioParticleBudget;
    if (existingCount > maxParticles) return;

    // We only need hotspots for root uptake flows, not for the general cycle
    // RHIZOSPHERE CENTRIC: Collect biological hotspots as primary sources for nutrient flows
    final List<RhizosphereHotspotComponent> biologicalSources = game
        .world
        .children
        .whereType<SoilLayerComponent>()
        .expand((l) => l.children.whereType<RhizosphereHotspotComponent>())
        .toList();

    for (int i = 0; i < state.profile.layers.length; i++) {
      final layer = state.profile.layers[i];
      final layerY = surfaceY + (layer.depth / 1.0) * soilHeight;

      // --- 1. NITRIFICATION TRANSFORMATION (NH4 -> NO3) ---
      // Localized to microbial hotspots and rhizosphere. Use the actual
      // substrate flux instead of a fixed threshold so low-rate layers can
      // still animate, then scale by the scenario's process emphasis.
      final nitrificationSignal =
          layer.ammoniumContent * layer.nitrificationRate;
      final nitrificationChance =
          (nitrificationSignal * 1e5 * dt * (0.5 + 2.0 * process.nitrification))
              .clamp(0.0, 0.2);
      if (nitrificationSignal > 1e-10 &&
          _random.nextDouble() < nitrificationChance) {
        double rx;
        double ry;

        if (biologicalSources.isNotEmpty && _random.nextDouble() < 0.7) {
          final h =
              biologicalSources[_random.nextInt(biologicalSources.length)];
          final hCenter = h.absolutePositionOf(h.size / 2);
          rx = hCenter.x + (_random.nextDouble() - 0.5) * 40.0;
          ry = hCenter.y + (_random.nextDouble() - 0.5) * 40.0;
        } else {
          rx = _nextGaussian(
            game.soilLeftX + worldWidth / 2,
            120.0,
          ).clamp(game.soilLeftX, game.soilLeftX + worldWidth);
          ry = layerY + _random.nextDouble() * (layer.thickness * soilHeight);
        }

        game.moleculePool?.spawn(
          type: MoleculeType.ammonium,
          transformTarget: MoleculeType.nitrate,
          position: Vector2(rx, ry),
          velocity: Vector2(
            (_random.nextDouble() - 0.5) * 4,
            2,
          ), // Downward/lateral drift (ammonium is heavy/sticky)
          seed: _random.nextInt(100),
          lifeTime: 4.0,
        );

        // Notify process
        if (_random.nextDouble() < 0.01 + 0.04 * process.nitrification) {
          game.world.add(
            ProcessLabel(
              type: ProcessMarkerType.nitrification,
              color: CPKStandards.colorN,
              position: Vector2(rx, ry),
              showTitle: true,
            ),
          );
        }
      }

      // --- 2. DENITRIFICATION TRANSFORMATION (NO3 -> N2O) ---
      // Focused on rhizosphere where anaerobic microsites occur
      final denitrificationSignal =
          layer.nitrateContent * layer.denitrificationRate;
      final denitrificationChance =
          (denitrificationSignal *
                  2e5 *
                  dt *
                  (0.5 + 2.0 * process.denitrification))
              .clamp(0.0, 0.2);
      if (denitrificationSignal > 1e-10 &&
          _random.nextDouble() < denitrificationChance) {
        final plant = state.plants.firstOrNull;
        final centerX = plant != null
            ? SceneCoordinateMapper.mapShootPosition(worldWidth, surfaceY).x +
                  game.soilLeftX
            : game.soilLeftX + worldWidth / 2;

        final rx = _nextGaussian(
          centerX,
          150.0,
        ).clamp(game.soilLeftX, game.soilLeftX + worldWidth);
        final ry =
            layerY + _random.nextDouble() * (layer.thickness * soilHeight);

        game.moleculePool?.spawn(
          type: MoleculeType.nitrate,
          transformTarget: MoleculeType.nitrousOxide,
          position: Vector2(rx, ry),
          velocity: Vector2(
            (_random.nextDouble() - 0.5) * 10,
            -25,
          ), // Upward drift (gas escaping)
          seed: _random.nextInt(100),
          lifeTime: 5.0,
        );

        // Notify process
        if (_random.nextDouble() < 0.01 + 0.04 * process.denitrification) {
          game.world.add(
            ProcessLabel(
              type: ProcessMarkerType.denitrification,
              color: CPKStandards.colorN,
              position: Vector2(rx, ry),
              showTitle: true,
            ),
          );
        }
      }

      // --- 3. MINERALIZATION TRANSFORMATION (Org-N -> NH4) ---
      // Occurs primarily in topsoil with high microbial activity
      final double microbialActivity = layer.microbialBiomass / 500.0;
      if (layer.organicNitrogen > 5.0 &&
          microbialActivity > 0.2 &&
          _random.nextDouble() < 0.03 * dt) {
        final plant = state.plants.firstOrNull;
        final centerX = plant != null
            ? SceneCoordinateMapper.mapShootPosition(worldWidth, surfaceY).x +
                  game.soilLeftX
            : game.soilLeftX + worldWidth / 2;

        final rx = _nextGaussian(
          centerX,
          180.0,
        ).clamp(game.soilLeftX, game.soilLeftX + worldWidth);
        final ry =
            layerY + _random.nextDouble() * (layer.thickness * soilHeight);

        game.moleculePool?.spawn(
          type: MoleculeType.organicNitrogen,
          transformTarget: MoleculeType.ammonium,
          position: Vector2(rx, ry),
          velocity: Vector2(
            (_random.nextDouble() - 0.5) * 2,
            1,
          ), // Sinking Org-N
          seed: _random.nextInt(100),
          lifeTime: 6.0,
        );

        // Notify process
        if (_random.nextDouble() < 0.002) {
          game.world.add(
            ProcessLabel(
              type: ProcessMarkerType.mineralization,
              color: CPKStandards.colorN,
              position: Vector2(rx, ry),
              showTitle: true,
            ),
          );
        }
      }

      // --- 4. LEACHING FLOW (Downwards NO3- movement) ---
      // Nitrate is mobile even at small downward fluxes. The threshold used
      // to hide the animation until flux was already large, which made the
      // nitrate-leaching scenario look static at the start of a rain event.
      final leachingChance = (0.08 * dt * (0.5 + 2.5 * process.leaching)).clamp(
        0.0,
        0.2,
      );
      if (layer.verticalFlux > 1e-9 &&
          layer.nitrateContent > 0.5 &&
          _random.nextDouble() < leachingChance) {
        final rx = game.soilLeftX + _random.nextDouble() * worldWidth;
        final ry = layerY + 10;

        game.moleculePool?.spawn(
          type: MoleculeType.nitrate,
          position: Vector2(rx, ry),
          velocity: Vector2(0, (layer.verticalFlux * 1e6 * 2.0).clamp(20, 150)),
          seed: _random.nextInt(100),
          lifeTime: 3.0,
        );

        if (_random.nextDouble() < 0.01 + 0.05 * process.leaching) {
          game.world.add(
            ProcessLabel(
              type: ProcessMarkerType.leaching,
              color: CPKStandards.colorN,
              position: Vector2(rx, ry),
              showTitle: true,
            ),
          );
        }
      }
    }

    // Existing Uptake Flow Logic
    for (final plant in state.plants) {
      final tips = plant.rootSystem.where((n) => n.isTip).toList();
      if (tips.isEmpty) continue;

      // N-flow depends on actual uptake, boosted by Flow Mode
      final layer = state.profile.layers.firstOrNull;
      final activityFactor = layer != null
          ? BiophysicsUtils.q10Factor(layer.temperature).clamp(0.1, 4.0)
          : 1.0;
      double spawnChance = 0.015 * activityFactor * dt;
      if (flowMode) spawnChance *= 2.5;

      if (_random.nextDouble() < spawnChance) {
        final tipNode = tips[_random.nextInt(tips.length)];
        final tipPos = Vector2(
          SceneCoordinateMapper.mapRootX(tipNode.x, worldWidth) +
              game.soilLeftX,
          SceneCoordinateMapper.mapRootY(tipNode.z, surfaceY, soilHeight),
        );

        final type = _random.nextBool()
            ? MoleculeType.nitrate
            : MoleculeType.ammonium;
        final resType = type == MoleculeType.nitrate ? 'nitrate' : 'ammonium';

        Vector2 startPos;
        String? startLayerId;

        // RHIZOSPHERE LOCALIZATION: Filter biological sources by distance to tip
        final nearbySources = biologicalSources.where((h) {
          final dist = h.position.distanceTo(tipPos);
          // Ammonium is very immobile (80px range), Nitrate slightly more mobile (250px)
          final limit = (type == MoleculeType.ammonium) ? 80.0 : 250.0;
          return dist < limit;
        }).toList();

        if (nearbySources.isNotEmpty) {
          final h = nearbySources[_random.nextInt(nearbySources.length)];
          startPos = h.absolutePositionOf(h.size / 2);
          startLayerId = h.layerId;
        } else {
          // Fallback: spawn very close to the tip to represent local mineralized pool
          final rx = tipPos.x + (_random.nextDouble() - 0.5) * 60.0;
          final ry = tipPos.y + (_random.nextDouble() - 0.5) * 60.0;
          startPos = Vector2(rx, ry);
        }

        final amount = ModelConfig.of('interaction.mineralNitrogenCost');

        bool success = true;
        if (startLayerId != null) {
          success = game.ref
              .read(simulationProvider.notifier)
              .consumeResource(startLayerId, resType, amount);
          if (success && nearbySources.isNotEmpty) {
            // Find specific hotspot and pulse it
            final h = nearbySources.firstWhere(
              (h) => h.layerId == startLayerId,
              orElse: () => nearbySources.first,
            );
            h.triggerPulse();
          }
        }

        if (success) {
          final speed = 40.0 + _random.nextDouble() * 25.0;

          // PATHFINDING (Task 5/6): Route through fungal network AND up the plant
          final List<Vector2> fullPath = [];

          // 1. Fungal Network
          final network = game.world.children
              .query<SoilSymbiosisNetworkComponent>()
              .firstOrNull;
          if (network != null) {
            final netPath = network.findNetworkPath(startPos, tipPos);
            if (netPath != null) fullPath.addAll(netPath);
          }

          // 2. Plant Vascular Path
          final plantComp = _plantComponentFor(plant.id);
          if (plantComp != null) {
            final plantPath = plantComp.getPlantVascularPath(tipPos);
            if (plantPath != null) fullPath.addAll(plantPath);
          }

          game.moleculePool?.spawn(
            type: type,
            position: startPos,
            targetPosition: fullPath.isNotEmpty ? fullPath.last : tipPos,
            path: fullPath.isNotEmpty ? fullPath : null,
            velocity: (tipPos - startPos).normalized() * speed,
            seed: _random.nextInt(1000),
            // Allow the full root-to-canopy transit; the particle removes
            // itself at the end of the vascular path.
            lifeTime: _vascularParticleLifeTime(fullPath, speed),
          );
        }
      }
    }
  }

  /// Represents the transformation of Nitrate to Ammonium near roots (DNRA-like or microbial)
  /// as requested by user to represent local availability.
  void _spawnNitrateReductionFlow(double dt) {
    final state = game.simulationState;
    if (state == null) return;

    final worldWidth = SoilScopeGame.soilColumnWidth;
    final surfaceY = game.soilSurfaceY;
    final soilHeight = game.soilColumnHeight;

    for (final plant in state.plants) {
      final tips = plant.rootSystem.where((n) => n.isTip).toList();
      if (tips.isEmpty) continue;

      // Local reduction happens near root tips where microbial activity is high
      if (_random.nextDouble() < 0.02 * dt) {
        final tipNode = tips[_random.nextInt(tips.length)];
        final tipPos = Vector2(
          SceneCoordinateMapper.mapRootX(tipNode.x, worldWidth) +
              game.soilLeftX,
          SceneCoordinateMapper.mapRootY(tipNode.z, surfaceY, soilHeight),
        );

        // Spawn a Nitrate particle that morphs into Ammonium near the root
        final startPos =
            tipPos +
            Vector2(
              (_random.nextDouble() - 0.5) * 40,
              (_random.nextDouble() - 0.5) * 40,
            );

        game.moleculePool?.spawn(
          type: MoleculeType.nitrate,
          transformTarget: MoleculeType.ammonium,
          position: startPos,
          targetPosition: tipPos,
          velocity:
              (tipPos - startPos).normalized() * 15.0, // Very slow movement
          seed: _random.nextInt(100),
          lifeTime: 8.0,
        );

        // Visual process label occasionally
        if (_random.nextDouble() < 0.005) {
          game.world.add(
            ProcessLabel(
              type: ProcessMarkerType
                  .mineralization, // Using mineralization as proxy for N-reduction for now
              color: CPKStandards.colorN,
              position: tipPos,
              showTitle: false,
            ),
          );
        }
      }
    }
  }

  AnimatedPlantComponent? _plantComponentFor(String plantId) => game.world
      .descendants()
      .whereType<AnimatedPlantComponent>()
      .where((component) => component.plantId == plantId)
      .firstOrNull;

  bool _hasLabelCapacity(ProcessMarkerType type) {
    final labels = game.world.children.query<ProcessLabel>();
    return labels.length < 8 &&
        labels.where((label) => label.type == type).length < 2;
  }

  double _polylineLength(List<Vector2>? path) {
    if (path == null || path.length < 2) return 0;
    var length = 0.0;
    for (var i = 0; i < path.length - 1; i++) {
      length += path[i].distanceTo(path[i + 1]);
    }
    return length;
  }

  /// Particles seek waypoints with a lerped velocity, so their real pace is
  /// below the initial speed. Leave headroom for that so an uptake molecule
  /// reaches the canopy instead of expiring halfway up the stem.
  double _vascularParticleLifeTime(List<Vector2> path, double speed) {
    if (path.length < 2) return 12.0;
    final length = _polylineLength(path);
    final pace = speed.clamp(20.0, 70.0);
    return (length / pace * 1.6).clamp(12.0, 40.0);
  }

  /// Computes a world-space origin on one of the plant's upper/mid leaves so
  /// foliage process badges (such as photosynthesis) rise directly from the
  /// canopy rather than floating out of empty sky beside the plant.
  static Vector2 leafBadgeOrigin({
    required Plant plant,
    required double collarX,
    required double collarY,
    required double side,
    required double leafT,
    required double spreadFactor,
  }) {
    final shootScale = SceneCoordinateMapper.getShootScale(plant);
    final visualHeight = SceneCoordinateMapper.plantVisualHeight(plant);
    final leafSpread = 28.0 * math.max(0.55, shootScale);
    final droopAngle = (1.0 - plant.turgorPressure).clamp(0.0, 1.0) * 0.22;
    final stemLeanX = math.sin(droopAngle) * visualHeight * 0.4 * leafT;
    return Vector2(
      collarX + stemLeanX + side * leafSpread * spreadFactor,
      collarY - visualHeight * leafT,
    );
  }

  void _spawnGasExchangeFlows(double dt) {
    final state = game.simulationState;
    if (state == null || state.plants.isEmpty) return;

    final worldWidth = SoilScopeGame.soilColumnWidth;
    final surfaceY = game.soilSurfaceY;
    final plant = state.plants.first;
    final plantWorldPos = SceneCoordinateMapper.mapShootPosition(
      worldWidth,
      surfaceY,
    );
    final visualHeight = SceneCoordinateMapper.plantVisualHeight(plant);
    // Absorbed PAR is the plant's actual light capture, so the marker follows
    // photosynthesis activity rather than a fixed sky-brightness threshold.
    // A developing canopy absorbs only tens of W/m² even in full daylight, so
    // normalize against that range instead of the 800 W/m² incident constant.
    final photosynthesisRate =
        (plant.absorbedPAR / SimulationConstants.photosynthesisLabelFullScale)
            .clamp(0.0, 1.0);

    // Process labels describe the active process, not the temporary particle
    // budget. Emit them before the particle cap so a busy soil does not hide
    // photosynthesis behind a saturated molecule pool.
    if (photosynthesisRate <= 0) {
      _photosynthesisLabelTimer = 0;
    } else {
      _photosynthesisLabelTimer -= dt;
      if (_photosynthesisLabelTimer <= 0 &&
          _hasLabelCapacity(ProcessMarkerType.photosynthesis)) {
        final plantComp = _plantComponentFor(plant.id);
        final collarX = plantComp?.position.x ?? (plantWorldPos.x + game.soilLeftX);
        final collarY = plantComp?.position.y ?? surfaceY;
        final origin = leafBadgeOrigin(
          plant: plant,
          collarX: collarX,
          collarY: collarY,
          side: _random.nextBool() ? 1.0 : -1.0,
          leafT: 0.50 + _random.nextDouble() * 0.32,
          spreadFactor: 0.65 + _random.nextDouble() * 0.35,
        );
        game.world.add(
          ProcessLabel(
            type: ProcessMarkerType.photosynthesis,
            color: CPKStandards.colorC,
            position: origin,
            showTitle: true,
          ),
        );
        _photosynthesisLabelTimer = SimulationConstants.processLabelInterval;
      }
    }

    final pool = game.moleculePool;
    if (pool == null) return;
    if (pool.activeCount > 20) return;

    final plantWorldX =
        SceneCoordinateMapper.plotCenterX(worldWidth) + game.soilLeftX;

    // CO2 Flow: Bias start position towards the plant to represent local atmospheric drawdown
    if (_random.nextDouble() < 0.025 * photosynthesisRate * dt) {
      final startX = _nextGaussian(
        plantWorldX,
        250.0,
      ).clamp(game.soilLeftX, game.soilLeftX + worldWidth);
      final startY = surfaceY - 500;
      final foliageTarget = Vector2(
        plantWorldPos.x + game.soilLeftX,
        surfaceY - visualHeight * 0.6,
      );

      game.moleculePool?.spawn(
        type: MoleculeType.co2,
        position: Vector2(startX, startY),
        targetPosition: foliageTarget,
        velocity: (foliageTarget - Vector2(startX, startY)).normalized() * 50.0,
        seed: _random.nextInt(100),
        lifeTime: 8.0,
      );
    }

    // REDUCED: Decreased spawn frequency for better visibility
    if (_random.nextDouble() < 0.01 * photosynthesisRate * dt) {
      final startPos = Vector2(
        plantWorldPos.x + game.soilLeftX + (_random.nextDouble() - 0.5) * 40,
        surfaceY - visualHeight * 0.7,
      );

      game.moleculePool?.spawn(
        type: MoleculeType.oxygen,
        position: startPos,
        targetPosition: Vector2(startPos.x, surfaceY - 500),
        velocity: Vector2(0, -90.0),
        seed: _random.nextInt(100),
        lifeTime: 5.0,
      );
    }
  }

  void _spawnWaterCycleFlows(double dt) {
    final state = game.simulationState;
    if (state == null || state.plants.isEmpty) return;

    final worldWidth = SoilScopeGame.soilColumnWidth;
    final surfaceY = game.soilSurfaceY;
    final plant = state.plants.first;
    final transpirationActivity = (plant.actualTranspiration * 200000.0).clamp(
      0.0,
      1.5,
    );

    // Emit the process marker before the particle cap for the same reason as
    // the gas-exchange marker: the process remains active while its particle
    // animation is budget-limited.
    if (transpirationActivity <= 0) {
      _transpirationLabelTimer = 0;
    } else {
      _transpirationLabelTimer -= dt;
      if (_transpirationLabelTimer <= 0 &&
          _hasLabelCapacity(ProcessMarkerType.transpiration)) {
        final shootPos = SceneCoordinateMapper.mapShootPosition(
          worldWidth,
          surfaceY,
        );
        final visualHeight = SceneCoordinateMapper.plantVisualHeight(plant);
        game.world.add(
          ProcessLabel(
            type: ProcessMarkerType.transpiration,
            color: Colors.blueAccent,
            position: Vector2(
              shootPos.x + game.soilLeftX + (_random.nextDouble() - 0.5) * 70,
              surfaceY - visualHeight * (0.65 + _random.nextDouble() * 0.15),
            ),
            showTitle: true,
          ),
        );
        _transpirationLabelTimer = SimulationConstants.processLabelInterval;
      }
    }

    final existingCount = game.world.children
        .query<MoleculeParticleComponent>()
        .length;
    if (existingCount > 35) return; // REDUCED: from 80

    // REDUCED: Decreased spawn frequency for better visibility
    if (_random.nextDouble() < 0.025 * transpirationActivity * dt) {
      final tips = game.rootTipWorldPositions;
      if (tips.isNotEmpty) {
        final targetTip = tips[_random.nextInt(tips.length)];
        final startPos = targetTip.clone()
          ..add(Vector2((_random.nextDouble() - 0.5) * 60, 100));

        // Water path: Soil -> Root Tip -> Stem -> Foliage
        final List<Vector2> waterPath = [];
        final plantComp = _plantComponentFor(plant.id);
        if (plantComp != null) {
          final pPath = plantComp.getPlantVascularPath(targetTip);
          if (pPath != null) waterPath.addAll(pPath);
        }

        game.moleculePool?.spawn(
          type: MoleculeType.water,
          position: startPos,
          targetPosition: waterPath.isNotEmpty ? waterPath.last : targetTip,
          path: waterPath.isNotEmpty ? waterPath : null,
          velocity: Vector2(0, -60.0),
          seed: _random.nextInt(100),
          lifeTime: 10.0,
        );
      }
    }

    // REDUCED: Decreased spawn frequency for better visibility
    if (_random.nextDouble() < 0.025 * transpirationActivity * dt) {
      final shootPos = SceneCoordinateMapper.mapShootPosition(
        worldWidth,
        surfaceY,
      );
      final visualHeight = SceneCoordinateMapper.plantVisualHeight(plant);
      final startPos = Vector2(shootPos.x + game.soilLeftX, surfaceY);
      final foliageTarget = Vector2(startPos.x, surfaceY - visualHeight * 0.7);

      game.moleculePool?.spawn(
        type: MoleculeType.water,
        position: startPos,
        targetPosition: foliageTarget,
        velocity: Vector2(0, -110.0),
        seed: _random.nextInt(100),
        lifeTime: 4.0,
      );
    }
  }

  void _spawnBubbles(double dt) {
    final state = game.simulationState;
    if (state == null || state.plants.isEmpty) return;

    final existingBubbles = game.world.children.query<BubbleComponent>().length;
    if (existingBubbles > 10) return; // REDUCED: from 20

    final soilX = game.soilLeftX;
    final soilWidth = SoilScopeGame.soilColumnWidth;
    final surfaceY = game.soilSurfaceY;
    final soilHeight = game.soilColumnHeight;
    final centerX =
        SceneCoordinateMapper.mapShootPosition(soilWidth, surfaceY).x + soilX;

    for (final layer in state.profile.layers.take(3)) {
      // Bubble frequency tied to concentration and saturation
      final gasConcentration =
          layer.co2Content + layer.methaneContent + layer.nitrousOxideContent;
      final saturation = layer.waterContent / layer.porosity;

      // Bubbles spawn easier in wet soil (diffusion blocked)
      final spawnChance = (gasConcentration * 0.02 * saturation).clamp(
        0.002,
        0.1,
      ); // REDUCED: from 0.05 / 0.005 / 0.2

      if (_random.nextDouble() < spawnChance * dt * 0.75) {
        // FURTHER REDUCED: from 1.5
        // RHIZOSPHERE FOCUS: Gaussian bias towards plant (primary respiration source)
        final x = _nextGaussian(centerX, 120.0).clamp(soilX, soilX + soilWidth);
        final totalDepth = game.activeProfileThickness;
        final y =
            surfaceY +
            (layer.depth / totalDepth) * soilHeight +
            _random.nextDouble() * ((layer.thickness / totalDepth) * soilHeight);

        final eh = layer.redoxPotential;
        BubbleType bType = BubbleType.co2;
        String symbol = 'CO2';

        if (eh < -200 && layer.methaneContent > 0.1) {
          bType = BubbleType.ch4;
          symbol = 'CH4';
        } else if (eh < 100 && layer.nitrousOxideContent > 0.1) {
          bType = BubbleType.n2o;
          symbol = 'N2O';
        }

        // MASS CONSERVATION: Subtract from state.
        final amount = ModelConfig.of('interaction.bubbleGasCost');
        final success = game.ref
            .read(simulationProvider.notifier)
            .consumeGas(layer.id, symbol, amount);

        if (success) {
          game.world.add(
            BubbleComponent(
              position: Vector2(x, y),
              type: bType,
              seed: _random.nextInt(100),
              speed: 20.0 + _random.nextDouble() * 15.0,
            )..priority = 120,
          );
        }
      }
    }
  }

  void _syncMolecularParticles() {
    final state = game.simulationState;
    if (state == null || state.plants.isEmpty) return;

    final worldWidth = SoilScopeGame.soilColumnWidth;
    final surfaceY = game.soilSurfaceY;
    final soilHeight = game.soilColumnHeight;

    final List<List<double>> hotspotData = [];
    for (final plant in state.plants) {
      for (final tip in plant.rootSystem.where((n) => n.isTip)) {
        hotspotData.add([
          SceneCoordinateMapper.mapRootX(tip.x, worldWidth) + game.soilLeftX,
          SceneCoordinateMapper.mapRootY(tip.z, surfaceY, soilHeight),
          2.0,
        ]);
      }
    }

    final rect = game.camera.visibleWorldRect;
    game.ref
        .read(simulationProvider.notifier)
        .particleIsolate
        .updateEnvironment(
          state.profile.layers.first.temperature,
          hotspotData,
          isAnaerobic: state.profile.layers.first.redoxPotential < 100,
          waterFlux: (state.profile.layers.first.verticalFlux * 1e5).clamp(
            -50.0,
            50.0,
          ),
          cnRatio: state.profile.layers.first.cnRatio,
          visibleRect: [rect.left, rect.top, rect.right, rect.bottom],
          windDrift: 10.0, // Constant light wind
          windNoise:
              15.0 + state.precipitation * 20.0, // Weather-affected engine data
          flowBoost: game.ref.read(particleFlowModeProvider) ? 2.5 : 1.0,
        );

    final topLayers = state.profile.layers.take(2).toList();
    final centerX =
        SceneCoordinateMapper.mapShootPosition(worldWidth, surfaceY).x +
        game.soilLeftX;

    for (int l = 0; l < topLayers.length; l++) {
      final layer = topLayers[l];
      final depthFactor = 1.0 / (l + 1.0);

      // FURTHER REDUCED: Balanced visual counts to keep animation calm and diverse (max ~4 per type per layer)
      final counts = {
        ParticleType.nitrate: _toVisualCount(
          layer.nitrateContent,
          factor: 0.04 * depthFactor,
          max: 4,
        ),
        ParticleType.ammonium: _toVisualCount(
          layer.ammoniumContent,
          factor: 0.04 * depthFactor,
          max: 4,
        ),
        ParticleType.organicNitrogen: _toVisualCount(
          layer.organicNitrogen,
          factor: 0.04 * depthFactor,
          max: 3,
        ),
        ParticleType.labileCarbon: _toVisualCount(
          layer.labileCarbon,
          factor: 0.03 * depthFactor,
          max: 3,
        ),
        ParticleType.water: _toVisualCount(
          layer.waterContent * 20.0,
          factor: 0.01 * depthFactor,
          max: 3,
        ),
      };

      final isolate = game.ref
          .read(simulationProvider.notifier)
          .particleIsolate;
      counts.forEach((type, count) {
        final current = isolate.getParticleCount(type.index);
        if (count > current / topLayers.length) {
          final toAdd = (count - (current / topLayers.length)).round();
          if (toAdd > 0) {
            final List<Particle> newOnes = [];
            for (int i = 0; i < toAdd; i++) {
              // RHIZOSPHERE FOCUS: Use Gaussian distribution centered on plant X
              double px = _nextGaussian(
                centerX,
                150.0,
              ).clamp(game.soilLeftX + 20, game.soilLeftX + worldWidth - 20);
              final totalDepth = game.activeProfileThickness;
              double py =
                  surfaceY +
                  (layer.depth / totalDepth) * soilHeight +
                  _random.nextDouble() *
                      ((layer.thickness / totalDepth) * soilHeight);

              newOnes.add(
                Particle(
                  id: _random.nextInt(1000000),
                  x: px,
                  y: py,
                  vx: (_random.nextDouble() - 0.5) * 20,
                  vy: (_random.nextDouble() - 0.5) * 20,
                  type: type,
                  life: 1.0,
                  isImmobilized: false,
                ),
              );
            }
            isolate.addParticles(newOnes);
          }
        } else if (count < current / topLayers.length) {
          isolate.removeParticles(
            (current / topLayers.length - count).round(),
            type.index,
          );
        }
      });
    }
  }

  /// Box-Muller transform for Gaussian distribution
  double _nextGaussian(double mean, double stdDev) {
    final u1 = _random.nextDouble();
    final u2 = _random.nextDouble();
    final z0 = math.sqrt(-2.0 * math.log(u1)) * math.cos(2.0 * math.pi * u2);
    return z0 * stdDev + mean;
  }

  int _toVisualCount(
    double source, {
    double factor = 1.0,
    int min = 0,
    int max = 100,
  }) {
    return (source * factor).round().clamp(min, max);
  }
}
