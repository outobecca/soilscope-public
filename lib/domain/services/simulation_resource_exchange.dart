import '../models/biophysical_state.dart';
import '../models/plant.dart';
import '../models/soil_layer.dart';

/// Applies resource changes driven by the particle layer.
///
/// Flame collision and emitter callbacks run on the main thread and write
/// asynchronously so a frame cannot be blocked by a state rebuild. The
/// provider owns the state and the engine; this class owns the pool arithmetic
/// and the deferred-write rule.
class SimulationResourceExchange {
  SimulationResourceExchange({
    required this.readState,
    required this.apply,
    required this.sync,
    required this.defer,
  });

  final BiophysicalState Function() readState;

  /// Writes state without synchronising the engine.
  final void Function(BiophysicalState state) apply;

  final void Function() sync;

  /// Runs [action] after the current frame, unless the provider is disposed.
  final void Function(void Function() action) defer;

  static String _normalizeSymbol(String symbol) {
    switch (symbol) {
      case 'N':
      case 'NO':
      case 'NO3':
      case 'NH':
      case 'NH4':
        return 'N';
      case 'P':
      case 'PO':
      case 'PO4':
        return 'P';
      case 'Ca':
        return 'Ca';
      case 'Mg':
        return 'Mg';
      default:
        return symbol;
    }
  }

  /// Updates plant state by absorbing a nutrient amount.
  /// Triggered by Flame collision events between roots and nutrient particles.
  /// Reads fresh state inside [defer] so concurrent frame callbacks compose
  /// cleanly without overwriting one another.
  void absorbNutrient(String plantId, String symbol, double amount) {
    if (!amount.isFinite || amount <= 0) return;
    final normalized = _normalizeSymbol(symbol);
    if (normalized != 'N' &&
        normalized != 'P' &&
        normalized != 'Ca' &&
        normalized != 'Mg') {
      return;
    }

    defer(() {
      final current = readState();
      var changed = false;
      final List<Plant> updatedPlants = current.plants.map((plant) {
        if (plant.id != plantId) return plant;
        changed = true;
        switch (normalized) {
          case 'Ca':
            return plant.copyWith(calciumUptake: plant.calciumUptake + amount);
          case 'Mg':
            return plant.copyWith(
              magnesiumUptake: plant.magnesiumUptake + amount,
            );
          case 'N':
            return plant.copyWith(
              nitrogenUptake: plant.nitrogenUptake + amount,
            );
          case 'P':
            return plant.copyWith(
              phosphorusUptake: plant.phosphorusUptake + amount,
            );
          default:
            return plant;
        }
      }).toList();

      if (changed) {
        apply(current.copyWith(plants: updatedPlants));
      }
    });
  }

  /// Consumes potassium from the soil pool (e.g., when spawning particles).
  bool consumePotassium(String layerId, double amount) {
    if (!amount.isFinite || amount <= 0) return false;
    final current = readState();
    final hasEnough = current.profile.layers.any(
      (layer) => layer.id == layerId && layer.potassiumContent >= amount,
    );
    if (!hasEnough) return false;

    defer(() {
      final state = readState();
      var changed = false;
      final newLayers = state.profile.layers.map<SoilLayer>((layer) {
        if (layer.id == layerId && layer.potassiumContent >= amount) {
          changed = true;
          return layer.copyWith(
            potassiumContent: layer.potassiumContent - amount,
          );
        }
        return layer;
      }).toList();
      if (changed) {
        apply(
          state.copyWith(profile: state.profile.copyWith(layers: newLayers)),
        );
        sync();
      }
    });
    return true;
  }

  /// Generic resource consumption for visual synchronization.
  bool consumeResource(String layerId, String resourceType, double amount) {
    if (!amount.isFinite || amount <= 0) return false;
    final current = readState();

    bool canConsume(SoilLayer layer) {
      switch (resourceType) {
        case 'labileCarbon':
          final pom = layer.particulateOrganicMatter > 0.0
              ? layer.particulateOrganicMatter
              : layer.labileCarbon;
          return pom >= amount;
        case 'nitrate':
          return layer.nitrateContent >= amount;
        case 'ammonium':
          return layer.ammoniumContent >= amount;
        default:
          return false;
      }
    }

    final available = current.profile.layers.any(
      (layer) => layer.id == layerId && canConsume(layer),
    );
    if (!available) return false;

    defer(() {
      final state = readState();
      var changed = false;
      final newLayers = state.profile.layers.map<SoilLayer>((layer) {
        if (layer.id != layerId || !canConsume(layer)) return layer;
        changed = true;
        switch (resourceType) {
          case 'labileCarbon':
            final pom = layer.particulateOrganicMatter > 0.0
                ? layer.particulateOrganicMatter
                : layer.labileCarbon;
            final nextPom = (pom - amount).clamp(0.0, double.infinity);
            return layer.copyWith(
              labileCarbon: nextPom,
              particulateOrganicMatter: nextPom,
              organicCarbon: nextPom + layer.mineralAssociatedOrganicMatter,
            );
          case 'nitrate':
            final nextNo3 = (layer.nitrateContent - amount).clamp(
              0.0,
              double.infinity,
            );
            return layer.copyWith(
              nitrateContent: nextNo3,
              nitrogenContent: nextNo3 + layer.ammoniumContent,
            );
          case 'ammonium':
            final nextNh4 = (layer.ammoniumContent - amount).clamp(
              0.0,
              double.infinity,
            );
            return layer.copyWith(
              ammoniumContent: nextNh4,
              nitrogenContent: layer.nitrateContent + nextNh4,
            );
          default:
            return layer;
        }
      }).toList();

      if (changed) {
        apply(
          state.copyWith(profile: state.profile.copyWith(layers: newLayers)),
        );
        sync();
      }
    });
    return true;
  }

  /// Consumes a small amount of gas from the soil pool.
  /// Used by visual bubble emitters to maintain mass conservation.
  bool consumeGas(String layerId, String gasSymbol, double amount) {
    if (!amount.isFinite || amount <= 0) return false;
    final current = readState();

    bool canConsume(SoilLayer layer) {
      switch (gasSymbol) {
        case 'CO2':
          return layer.co2Content >= amount;
        case 'CH4':
          return layer.methaneContent >= amount;
        case 'N2O':
          return layer.nitrousOxideContent >= amount;
        case 'O2':
          return true;
        default:
          return false;
      }
    }

    final available = current.profile.layers.any(
      (layer) => layer.id == layerId && canConsume(layer),
    );
    if (!available) return false;

    defer(() {
      final state = readState();
      var changed = false;
      final newLayers = state.profile.layers.map<SoilLayer>((layer) {
        if (layer.id != layerId || !canConsume(layer)) return layer;
        changed = true;
        switch (gasSymbol) {
          case 'CO2':
            return layer.copyWith(co2Content: layer.co2Content - amount);
          case 'CH4':
            return layer.copyWith(
              methaneContent: layer.methaneContent - amount,
            );
          case 'N2O':
            return layer.copyWith(
              nitrousOxideContent: layer.nitrousOxideContent - amount,
            );
          case 'O2':
            return layer.copyWith(
              oxygenContent: (layer.oxygenContent + amount).clamp(0.0, 10.0),
            );
          default:
            return layer;
        }
      }).toList();

      if (changed) {
        apply(
          state.copyWith(profile: state.profile.copyWith(layers: newLayers)),
        );
        sync();
      }
    });
    return true;
  }
}
