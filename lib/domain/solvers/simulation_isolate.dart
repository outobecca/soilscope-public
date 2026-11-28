import 'dart:async';
import 'dart:isolate';
import 'package:flutter/foundation.dart' show kIsWeb, kDebugMode;
import '../../core/debug_log.dart';
import '../models/biophysical_state.dart';
import '../models/soil_layer.dart';
import '../models/plant.dart';
import '../models/sustainability_score.dart';
import 'simulation_engine.dart';
import '../../core/biophysics_utils.dart';
import '../../core/model_config.dart';
import '../../core/simulation_constants.dart';

/// Commands sent to the simulation isolate
abstract class SimulationCommand {}

class StartCommand extends SimulationCommand {}

class StopCommand extends SimulationCommand {}

class UpdateStateCommand extends SimulationCommand {
  final BiophysicalState state;
  final double precipitation;
  UpdateStateCommand(this.state, this.precipitation);
}

/// Sanitizes state to prevent NaN/Infinity from crashing the UI.
/// Now handles the entire plant collection in the SPAC continuum.
BiophysicalState _sanitizeState(BiophysicalState state) {
  bool stateClean = true;
  final layers = List<SoilLayer>.from(state.profile.layers);
  for (int i = 0; i < layers.length; i++) {
    var l = layers[i];
    if (!l.temperature.isFinite ||
        !l.waterContent.isFinite ||
        !l.ph.isFinite ||
        !l.ec.isFinite ||
        !l.oxygenContent.isFinite ||
        !l.co2Content.isFinite ||
        !l.redoxPotential.isFinite ||
        !l.nitrateContent.isFinite ||
        !l.ammoniumContent.isFinite) {
      stateClean = false;
      layers[i] = l.copyWith(
        temperature: !l.temperature.isFinite ? 293.15 : l.temperature,
        waterContent: !l.waterContent.isFinite
            ? l.porosity * 0.5
            : l.waterContent,
        ph: !l.ph.isFinite ? 7.0 : l.ph,
        ec: !l.ec.isFinite ? 0.5 : l.ec,
        oxygenContent: !l.oxygenContent.isFinite
            ? BiophysicsUtils.atmO2Saturation
            : l.oxygenContent,
        co2Content: !l.co2Content.isFinite ? 0.02 : l.co2Content,
        redoxPotential: !l.redoxPotential.isFinite ? 400.0 : l.redoxPotential,
        nitrateContent: !l.nitrateContent.isFinite ? 0.0 : l.nitrateContent,
        ammoniumContent: !l.ammoniumContent.isFinite ? 0.0 : l.ammoniumContent,
      );
    }
  }

  final List<Plant> nextPlants = [];
  for (final plant in state.plants) {
    if (!plant.height.isFinite ||
        !plant.lai.isFinite ||
        !plant.turgorPressure.isFinite ||
        !plant.totalBiomass.isFinite ||
        !plant.rootBiomass.isFinite ||
        !plant.psiLeaf.isFinite ||
        !plant.actualTranspiration.isFinite) {
      stateClean = false;
      nextPlants.add(
        plant.copyWith(
          height: !plant.height.isFinite ? 0.1 : plant.height,
          lai: !plant.lai.isFinite ? 0.1 : plant.lai,
          turgorPressure: !plant.turgorPressure.isFinite
              ? 0.8
              : plant.turgorPressure,
          totalBiomass: !plant.totalBiomass.isFinite
              ? 150.0
              : plant.totalBiomass,
          rootBiomass: !plant.rootBiomass.isFinite ? 60.0 : plant.rootBiomass,
          psiLeaf: !plant.psiLeaf.isFinite ? -0.3 : plant.psiLeaf,
          actualTranspiration: !plant.actualTranspiration.isFinite
              ? 0.0
              : plant.actualTranspiration,
        ),
      );
    } else {
      nextPlants.add(plant);
    }
  }

  if (state.mycorrhizaState != null) {
    final ms = state.mycorrhizaState!;
    if (!ms.rootColonization.isFinite ||
        !ms.totalHyphalLength.isFinite ||
        !ms.fungalBiomass.isFinite) {
      stateClean = false;
      state = state.copyWith(
        mycorrhizaState: ms.copyWith(
          rootColonization: !ms.rootColonization.isFinite
              ? 0.0
              : ms.rootColonization,
          totalHyphalLength: !ms.totalHyphalLength.isFinite
              ? 0.0
              : ms.totalHyphalLength,
          fungalBiomass: !ms.fungalBiomass.isFinite ? 0.0 : ms.fungalBiomass,
        ),
      );
    }
  }

  if (!state.score.totalSoilHealth.isFinite) {
    stateClean = false;
    state = state.copyWith(score: const SustainabilityScore());
  }

  if (!stateClean) {
    return state.copyWith(
      profile: state.profile.copyWith(layers: layers),
      plants: nextPlants,
    );
  }
  return state;
}

/// Everything the simulation isolate needs before it starts ticking.
///
/// Static state is per-isolate, so the active parameter map must be copied
/// into the child explicitly; otherwise a `model_parameters.json` override
/// would change the UI-side fingerprint but not the simulated values.
class SimulationIsolateBootstrap {
  final SendPort mainSendPort;
  final Map<String, double> parameters;

  SimulationIsolateBootstrap({
    required this.mainSendPort,
    required this.parameters,
  });
}

/// The entry point for the simulation isolate
void simulationIsolateEntry(SimulationIsolateBootstrap bootstrap) {
  ModelConfig.applyOverrides(bootstrap.parameters);
  final mainSendPort = bootstrap.mainSendPort;
  final childReceivePort = ReceivePort();
  mainSendPort.send(childReceivePort.sendPort);

  BiophysicalState? currentState;
  bool isRunning = false;
  double precipitation = 0.0;
  Timer? timer;

  childReceivePort.listen((message) {
    try {
      if (message is StartCommand) {
        isRunning = true;
        timer?.cancel();
        timer = Timer.periodic(const Duration(milliseconds: 200), (t) {
          if (currentState != null && isRunning) {
            final dt =
                SimulationConstants.baseTickDelta * currentState!.timeScale;
            final nextState = SimulationEngine.tick(
              currentState!,
              dt,
              precipitation: precipitation,
            );
            currentState = _sanitizeState(nextState);
            mainSendPort.send(currentState);
          }
        });
      } else if (message is StopCommand) {
        isRunning = false;
        timer?.cancel();
      } else if (message is UpdateStateCommand) {
        currentState = message.state;
        precipitation = message.precipitation;
      }
    } catch (e) {
      debugLog('SimulationIsolate Error: $e');
    }
  });
}

/// Helper class to manage the simulation isolate from the main thread
/// Owns the simulation engine. On native platforms it runs in a real isolate;
/// on web there is no isolate, and [init] starts an in-thread loop that must
/// stay within the frame budget.
class SimulationIsolateManager {
  Isolate? _isolate;
  ReceivePort? _receivePort;
  SendPort? _childSendPort;
  final List<SimulationCommand> _pendingCommands = [];

  // Web fallback properties
  BiophysicalState? _currentState;
  double _precipitation = 0.0;
  bool _isWebRunning = false;
  int _webLoopGeneration = 0;

  final StreamController<BiophysicalState> _stateController =
      StreamController<BiophysicalState>.broadcast();
  Stream<BiophysicalState> get stateStream => _stateController.stream;
  bool _initialized = false;

  Future<void> init() async {
    if (kIsWeb || _initialized) {
      if (kIsWeb) {
        debugLog(
          'SimulationIsolateManager: Running in Web Mode (Main Thread)',
        );
      }
      return;
    }
    _initialized = true;

    try {
      _receivePort = ReceivePort();
      _isolate = await Isolate.spawn(
        simulationIsolateEntry,
        SimulationIsolateBootstrap(
          mainSendPort: _receivePort!.sendPort,
          parameters: Map<String, double>.from(ModelConfig.values),
        ),
      );
    } catch (e) {
      // Allow a later retry to attempt the spawn again.
      _initialized = false;
      _receivePort?.close();
      _receivePort = null;
      rethrow;
    }

    _receivePort!.listen((message) {
      if (message is SendPort) {
        _childSendPort = message;
        for (final cmd in _pendingCommands) {
          _childSendPort?.send(cmd);
        }
        _pendingCommands.clear();
      } else if (message is BiophysicalState) {
        if (!_stateController.isClosed) {
          _stateController.add(message);
        }
      }
    });
  }

  void _sendCommand(SimulationCommand cmd) {
    if (kIsWeb) {
      _processWebCommand(cmd);
      return;
    }

    if (_childSendPort != null) {
      _childSendPort?.send(cmd);
    } else {
      _pendingCommands.add(cmd);
    }
  }

  void _runWebLoop(int generation) async {
    debugLog('[SimulationIsolateManager] _runWebLoop: starting loop #$generation');
    while (_isWebRunning && generation == _webLoopGeneration) {
      if (_currentState != null) {
        if (kDebugMode) {
          debugLog(
            '[SimulationIsolateManager] _runWebLoop: Ticking... (time=${_currentState!.timeElapsed})',
          );
        }
        final dt = SimulationConstants.baseTickDelta * _currentState!.timeScale;
        try {
          // On Web, compute() might hang or behave inconsistently.
          // Since it runs on main thread anyway, we'll run directly.
          final tickWatch = Stopwatch()..start();
          final nextState = SimulationEngine.tick(
            _currentState!,
            dt,
            precipitation: _precipitation,
          );
          if (!_isWebRunning || generation != _webLoopGeneration) break;
          _currentState = _sanitizeState(nextState);
          if (!_stateController.isClosed) {
            _stateController.add(_currentState!);
          }
          // A tick slower than a frame budget yields before the next one so the
          // browser can paint instead of dropping consecutive frames.
          if (tickWatch.elapsedMilliseconds > 16) {
            await Future<void>.delayed(Duration.zero);
          }
        } catch (e) {
          debugLog('Error in web simulation tick: $e');
        }
      } else {
        debugLog(
          '[SimulationIsolateManager] _runWebLoop: currentState is NULL, waiting...',
        );
      }
      await Future.delayed(const Duration(milliseconds: 200));
    }
    debugLog('[SimulationIsolateManager] _runWebLoop: loop #$generation EXITED');
  }

  void _processWebCommand(SimulationCommand cmd) {
    if (cmd is StartCommand) {
      debugLog(
        '[SimulationIsolateManager] processWebCommand: StartCommand, isWebRunning=$_isWebRunning',
      );
      if (!_isWebRunning) {
        _isWebRunning = true;
        final generation = ++_webLoopGeneration;
        _runWebLoop(generation);
      }
    } else if (cmd is StopCommand) {
      debugLog('[SimulationIsolateManager] processWebCommand: StopCommand');
      _isWebRunning = false;
      _webLoopGeneration++;
    } else if (cmd is UpdateStateCommand) {
      debugLog(
        '[SimulationIsolateManager] processWebCommand: UpdateStateCommand',
      );
      _currentState = cmd.state;
      _precipitation = cmd.precipitation;
    }
  }

  void start() {
    _sendCommand(StartCommand());
  }

  void stop() {
    _sendCommand(StopCommand());
  }

  void updateState(BiophysicalState state, double precipitation) {
    _sendCommand(UpdateStateCommand(state, precipitation));
  }

  void dispose() {
    stop();
    _isolate?.kill();
    _receivePort?.close();
    _stateController.close();
  }
}
