import 'dart:math' as math;
import '../../models/plant.dart';
import '../../models/soil_profile.dart';
import '../../models/soil_layer.dart';
import '../../models/simulation_plot.dart';
import '../../../core/simulation_constants.dart';
import '../../../core/model_config.dart';

/// Logic for plant root system growth, branching and spatial distribution.
class RootArchitectureSolver {
  /// Assigns each depth [z] to a unique soil horizon, using half-open intervals
  /// `[depth, depth + thickness)` for upper horizons and a closed lower bound
  /// only for the deepest horizon so nodes on a boundary are never counted twice.
  static bool isNodeInLayer(
    double z,
    SoilLayer layer, {
    required bool isLastLayer,
  }) {
    final double bottom = layer.depth + layer.thickness;
    return z >= layer.depth && (isLastLayer ? z <= bottom : z < bottom);
  }

  /// Calculates weights for each soil layer based on root density and water availability.
  static (List<double>, double) calculateLayerWeights(
    Plant plant,
    SoilProfile profile,
  ) {
    final List<double> weights = List.filled(profile.layers.length, 0.0);
    double totalWeight = 0.0;

    for (int i = 0; i < profile.layers.length; i++) {
      final layer = profile.layers[i];
      final bool isLast = i == profile.layers.length - 1;
      int nodesInLayer = plant.rootSystem
          .where((node) => isNodeInLayer(node.z, layer, isLastLayer: isLast))
          .length;

      final double waterSpan = math.max(1e-6, layer.porosity - layer.thetaR);
      final waterAvailability = ((layer.waterContent - layer.thetaR) / waterSpan)
          .clamp(0.0, 1.0);

      weights[i] = nodesInLayer * waterAvailability;
      totalWeight += weights[i];
    }
    return (weights, totalWeight);
  }

  /// Grows the root system: adds new nodes, branches existing ones.
  /// Includes Hydrotropism (water) and Chemotropism (N/P).
  static List<RootNode> growRoots(
    Plant plant,
    SoilProfile profile,
    double actualGrowthRate,
    double dt,
  ) {
    final List<RootNode> newRoots = List.from(plant.rootSystem);

    // Seed initial taproot if none exist
    if (newRoots.isEmpty && actualGrowthRate > 1e-9) {
      newRoots.add(
        RootNode(
          x: SimulationPlot.centerNormalizedX,
          z: 0.0,
          radius: ModelConfig.of('initialRootRadius'),
          isTip: true,
          parentIndex: null,
          branchLevel: 0,
          branchSegmentCount: 0,
        ),
      );
    }

    // Deterministic seeded RNG at 1-second resolution so replays are
    // reproducible while live 2s ticks do not repeat identical seeds.
    final int seed =
        plant.id.hashCode ^
        (plant.rootSystem.length * 31) ^
        (plant.age * 86400.0).round();
    final rand = math.Random(seed);

    final double profileMaxDepth = profile.layers.isEmpty
        ? 0.985
        : math.max(
            0.05,
            profile.layers.last.depth + profile.layers.last.thickness - 0.015,
          );

    // dt-scaled stochastic branching and extension modulated by growth vigor
    final double vigorScale = (actualGrowthRate / 1.0e-7).clamp(0.25, 1.5);
    final double stepTriggerProb =
        1.0 - math.exp(-0.18 * vigorScale * (dt / 1800.0));
    if (newRoots.length < SimulationConstants.maxRootsPerPlant &&
        actualGrowthRate > 1e-9 &&
        rand.nextDouble() < stepTriggerProb) {
      final List<int> tipIndices = [];
      for (int i = 0; i < newRoots.length; i++) {
        if (newRoots[i].isTip) tipIndices.add(i);
      }

      for (final tipIdx in tipIndices) {
        final tip = newRoots[tipIdx];

        // 0. HIERARCHICAL GROWTH CONSTRAINT: Lateral cannot be longer than parent
        if (tip.branchLevel > 0 && tip.parentIndex != null) {
          final parentBranchLen = _getBranchLength(newRoots, tip.parentIndex!);
          // Laterals are limited to 80% of parent's current length to maintain hierarchy
          if (tip.branchSegmentCount >= parentBranchLen * 0.8 &&
              tip.branchSegmentCount > 5) {
            continue;
          }
        }

        // 1. HIERARCHICAL PROFILE: Calculate factors based on depth
        final depthFactor = (tip.z / profileMaxDepth).clamp(0.0, 1.0);
        int layerIdx = -1;
        for (int li = 0; li < profile.layers.length; li++) {
          if (isNodeInLayer(
            tip.z,
            profile.layers[li],
            isLastLayer: li == profile.layers.length - 1,
          )) {
            layerIdx = li;
            break;
          }
        }
        final penetrationFactor = layerIdx == -1
            ? 1.0
            : profile.layers[layerIdx].rootGrowthFactor;

        // APICAL DOMINANCE: Branching probability decreases exponentially with depth
        final baseBranchProb = 0.35 * math.exp(-depthFactor * 3.5);
        final isPrimary =
            (tip.x - SimulationPlot.centerNormalizedX).abs() < 0.12 &&
            (tip.parentIndex == null || tip.parentIndex! < 80);

        // Growth extension probability also tapers for lateral roots. Compacted
        // layers reduce both extension and branching, so roots stay shallower
        // and the hardpan does not behave like loose loam.
        final extensionProb =
            (isPrimary ? 0.95 : (0.85 * math.exp(-depthFactor * 1.8))) *
            penetrationFactor;
        final shouldBranch =
            rand.nextDouble() < baseBranchProb * penetrationFactor;
        final shouldExtend = rand.nextDouble() < extensionProb;

        if (shouldExtend || shouldBranch) {
          // 2. FORCES: Base Vector + Steering
          // Taproot (Level 0) always grows down. Laterals follow their branch angle.
          double baseDX = 0.0;
          double baseDZ = 1.0;

          if (tip.branchLevel > 0 && tip.parentIndex != null) {
            // Establish base direction from the branch origin
            int? current = tipIdx;
            while (current != null &&
                newRoots[current].branchSegmentCount > 0) {
              current = newRoots[current].parentIndex;
            }
            if (current != null && newRoots[current].parentIndex != null) {
              final origin = newRoots[newRoots[current].parentIndex!];
              final start = newRoots[current];
              baseDX = start.x - origin.x;
              baseDZ = start.z - origin.z;
              final len = math.sqrt(baseDX * baseDX + baseDZ * baseDZ);
              if (len > 0) {
                baseDX /= len;
                baseDZ /= len;
              }
            }
          }

          // Default to the base geotropic vector when a tip lies outside layer bounds.
          double steeringForceX = baseDX;
          double steeringForceZ = math.max(0.1, baseDZ);
          final double defaultLen = math.sqrt(
            steeringForceX * steeringForceX + steeringForceZ * steeringForceZ,
          );
          if (defaultLen > 0) {
            steeringForceX /= defaultLen;
            steeringForceZ /= defaultLen;
          }

          if (layerIdx != -1) {
            final currentLayer = profile.layers[layerIdx];

            // 3. BIOLOGICAL MESH ATTRACTION (Chemotaxis)
            final List<({double x, double z, double energyPotential})>
            meshNodes = [];
            meshNodes.addAll(_getMeshNodes(currentLayer));
            if (layerIdx + 1 < profile.layers.length) {
              meshNodes.addAll(_getMeshNodes(profile.layers[layerIdx + 1]));
            }

            final viableNodes = meshNodes
                .where((node) => node.z >= tip.z)
                .toList();

            double chemotaxisX = 0.0;
            double chemotaxisZ = 0.0;

            for (final node in viableNodes) {
              final dx = node.x - tip.x;
              final dz = node.z - tip.z;
              final dist = math.max(0.01, math.sqrt(dx * dx + dz * dz));
              final double flux = node.energyPotential / (dist * dist);
              final weight = 0.005 * math.exp(-depthFactor * 2.0);
              chemotaxisX += (dx / dist) * flux * weight;
              chemotaxisZ += (dz / dist) * flux * weight;
            }

            // Target direction combining Base + Chemotaxis
            double targetDX = baseDX + chemotaxisX;
            double targetDZ = baseDZ + chemotaxisZ;

            // GEOTROPIC CLAMP: Deviation from base vector max 15 degrees
            final double baseAngle = math.atan2(baseDZ, baseDX);
            final double rawTargetAngle = math.atan2(targetDZ, targetDX);

            double diff = rawTargetAngle - baseAngle;
            while (diff > math.pi) {
              diff -= 2 * math.pi;
            }
            while (diff < -math.pi) {
              diff += 2 * math.pi;
            }

            final double maxDev = ModelConfig.of(
              'rootArchitecture.maxDevRadians',
            );
            diff = diff.clamp(-maxDev, maxDev);
            final double clampedAngle = baseAngle + diff;

            steeringForceX = math.cos(clampedAngle);
            steeringForceZ = math.sin(clampedAngle);

            // ABSOLUTE GEOTROPISM: No upward growth allowed
            if (steeringForceZ < 0.1) {
              steeringForceZ = 0.1;
              steeringForceX = steeringForceX > 0 ? 0.99 : -0.99;
            }
          }

          // 4. GROWTH EXECUTION
          // Root growth and spatial avoidance are defined in metres, then
          // converted into the normalized horizontal domain of the 1 m² plot.
          final double growthStep = SimulationPlot.distanceToNormalized(
            SimulationConstants.rootGrowthStep *
                (0.45 + 0.55 * penetrationFactor),
          );

          double dx = steeringForceX * growthStep;
          double dz = steeringForceZ * growthStep;

          if (isPrimary) {
            dz = dz.clamp(growthStep * 0.1, growthStep);
          } else {
            // STRICT: No upward growth for any root
            dz = dz.clamp(0.0, growthStep);
          }

          // Spatial Avoidance
          bool spaceOccupied = false;
          final double avoidanceRadius = SimulationPlot.distanceToNormalized(
            0.008,
          );
          for (final existing in newRoots) {
            if (_dist(tip.x + dx, tip.z + dz, existing.x, existing.z) <
                avoidanceRadius) {
              spaceOccupied = true;
              break;
            }
          }

          if (spaceOccupied) {
            dx +=
                (rand.nextDouble() - 0.5) *
                SimulationPlot.distanceToNormalized(0.015);
            dz += SimulationPlot.distanceToNormalized(0.004);
          }

          final newNode = RootNode(
            x: (tip.x + dx).clamp(
              SimulationPlot.minNormalizedX,
              SimulationPlot.maxNormalizedX,
            ),
            z: (tip.z + dz).clamp(0.0, profileMaxDepth),
            radius: tip.radius * (isPrimary ? 0.997 : 0.982),
            isTip: true,
            parentIndex: tipIdx,
            branchLevel: tip.branchLevel,
            branchSegmentCount: tip.branchSegmentCount + 1,
          );
          newRoots.add(newNode);
          newRoots[tipIdx] = tip.copyWith(isTip: false);

          // 5. BRANCHING: Strict rules for lateral roots
          // CONSTRAINT: Branching Inhibition - Check if this tip has branched recently
          final bool branchedRecently = _hasRecentBranch(newRoots, tipIdx, 10);

          if (shouldBranch && !branchedRecently && tip.branchLevel < 2) {
            final double branchStep = SimulationPlot.distanceToNormalized(
              SimulationConstants.rootBranchStep,
            );

            // CONSTRAINT: Strict branching angle 30-60 degrees downward
            final angle = (30 + rand.nextDouble() * 30) * (math.pi / 180);
            final branchDirection = rand.nextBool() ? 1.0 : -1.0;

            double bdx = math.sin(angle) * branchDirection * branchStep;
            double bdz = math.cos(angle) * branchStep;

            newRoots.add(
              RootNode(
                x: (tip.x + bdx).clamp(
                  SimulationPlot.minNormalizedX,
                  SimulationPlot.maxNormalizedX,
                ),
                z: (tip.z + bdz).clamp(0.0, profileMaxDepth),
                radius: tip.radius * 0.65, // Lateral is always thinner
                isTip: true,
                parentIndex: tipIdx,
                branchLevel: tip.branchLevel + 1,
                branchSegmentCount: 0,
              ),
            );
          }
        }
      }
    }
    return newRoots;
  }

  static List<({double x, double z, double energyPotential})> _getMeshNodes(
    SoilLayer layer,
  ) {
    final rand = math.Random(layer.id.hashCode);
    final List<({double x, double z, double energyPotential})> points = [];

    // Bioenergetic value proxy based on C/N ratio and resources
    final cnRatio = layer.cnRatio;
    // Microbes and roots prefer balanced C/N (optimal ~15.0)
    final cnFactor = math.exp(
      -math.pow(cnRatio - SimulationConstants.microbialCnTarget, 2) / 250.0,
    );

    final basePotential =
        (layer.nitrateContent * 2.5 +
            layer.phosphateContent * 4.0 +
            layer.labileCarbon * 0.8) *
        cnFactor;

    for (int i = 0; i < 14; i++) {
      final px = 0.1 + rand.nextDouble() * 0.8;
      final pz = layer.depth + rand.nextDouble() * layer.thickness;
      final potential = (basePotential * (0.8 + rand.nextDouble() * 0.4)).clamp(
        0.1,
        1000.0,
      );
      points.add((x: px, z: pz, energyPotential: potential));
    }
    return points;
  }

  static double _dist(double x1, double z1, double x2, double z2) {
    final dx = x1 - x2;
    final dz = z1 - z2;
    return math.sqrt(dx * dx + dz * dz);
  }

  /// Calculates the total number of segments in the current branch.
  static int _getBranchLength(List<RootNode> nodes, int index) {
    if (index < 0 || index >= nodes.length) return 0;
    int count = 0;
    int? current = index;
    final int level = nodes[index].branchLevel;
    // Traverse up to find the start of this branch level
    while (current != null && nodes[current].branchLevel == level) {
      count++;
      current = nodes[current].parentIndex;
    }
    return count;
  }

  /// Checks if any node has branched from this node recently.
  static bool _hasRecentBranch(List<RootNode> nodes, int index, int lookback) {
    int count = 0;
    int? current = index;
    while (current != null && count < lookback) {
      // Check if this node is a parent to more than one node
      int childrenCount = 0;
      for (final n in nodes) {
        if (n.parentIndex == current) {
          childrenCount++;
        }
        if (childrenCount > 1) {
          return true;
        }
      }
      current = nodes[current].parentIndex;
      count++;
    }
    return false;
  }
}
