import 'dart:async';
import 'dart:isolate';
import 'dart:typed_data';
import 'package:flutter/foundation.dart' show kIsWeb;
import '../../core/debug_log.dart';
import '../../core/model_config.dart';
import '../../core/simulation_constants.dart';
import 'particle_physics_solver.dart';

/// Commands for the particle isolate
abstract class ParticleCommand {}

class StartParticles extends ParticleCommand {
  final double minX;
  final double maxX;
  final double height;
  final double surfaceY;
  StartParticles(this.minX, this.maxX, this.height, this.surfaceY);
}

class StopParticles extends ParticleCommand {}

class UpdateEnvironment extends ParticleCommand {
  final double temperature;
  final List<List<double>> hotspots; // [[x, y, type], ...]
  final double friction;
  final bool isAnaerobic;
  final double waterFlux;
  final double cnRatio;
  final List<double>? visibleRect;
  final double windDrift;
  final double windNoise;
  final double flowBoost;

  UpdateEnvironment(
    this.temperature,
    this.hotspots, {
    this.friction = 1.0,
    this.isAnaerobic = false,
    this.waterFlux = 0.0,
    this.cnRatio = 10.0,
    this.visibleRect,
    this.windDrift = 10.0,
    this.windNoise = 15.0,
    this.flowBoost = 1.0,
  });
}

class AddParticles extends ParticleCommand {
  final List<List<double>> newParticles; // Data-listat
  AddParticles(this.newParticles);
}

class SetParticles extends ParticleCommand {
  final List<List<double>> particles;
  SetParticles(this.particles);
}

class RemoveParticles extends ParticleCommand {
  final int count;
  final int typeIndex;
  RemoveParticles(this.count, this.typeIndex);
}

/// Bootstrap payload carrying the active [ModelConfig] values into the
/// particle physics isolate so runtime parameter overrides stay consistent.
class ParticleIsolateBootstrap {
  final SendPort mainSendPort;
  final Map<String, double> parameters;

  ParticleIsolateBootstrap({
    required this.mainSendPort,
    required this.parameters,
  });
}

/// The entry point for the particle physics isolate
void particleIsolateEntry(ParticleIsolateBootstrap bootstrap) {
  ModelConfig.applyOverrides(bootstrap.parameters);
  final mainSendPort = bootstrap.mainSendPort;
  final childReceivePort = ReceivePort();
  mainSendPort.send(childReceivePort.sendPort);

  List<Particle> particles = [];
  bool isRunning = false;
  double minX = 0;
  double maxX = 1200;
  double worldHeight = 900;
  double surfaceY = 630;
  double currentTemperature = 293.15;
  List<({double x, double y, int type})> currentHotspots = [];
  double currentFriction = 1.0;
  bool currentIsAnaerobic = false;
  double currentWaterFlux = 0.0;
  double currentCnRatio = 10.0;
  List<double>? currentVisibleRect;
  double currentWindDrift = 10.0;
  double currentWindNoise = 15.0;
  double currentFlowBoost = 1.0;

  Timer? timer;
  Stopwatch stopwatch = Stopwatch();

  void sendSnapshot() {
    final buffer = Float32List(particles.length * 10);
    for (int i = 0; i < particles.length; i++) {
      final p = particles[i];
      final offset = i * 10;
      
      buffer[offset] = p.id.toDouble();
      buffer[offset + 1] = p.x;
      buffer[offset + 2] = p.y;
      buffer[offset + 3] = p.vx;
      buffer[offset + 4] = p.vy;
      buffer[offset + 5] = p.type.index.toDouble();
      buffer[offset + 6] = p.calculateVisualState();
      buffer[offset + 7] = p.x0;
      buffer[offset + 8] = p.y0;
      buffer[offset + 9] = p.t;
    }
    mainSendPort.send(
      TransferableTypedData.fromList([buffer.buffer.asInt8List()]),
    );
  }

  childReceivePort.listen((message) {
    if (message is StartParticles) {
      isRunning = true;
      minX = message.minX;
      maxX = message.maxX;
      worldHeight = message.height;
      surfaceY = message.surfaceY;

      stopwatch.start();
      timer?.cancel();
      timer = Timer.periodic(
        const Duration(milliseconds: SimulationConstants.physicsTickMs),
        (t) {
          if (!isRunning) return;

          final dt = SimulationConstants.physicsTickMs / 1000.0;
          final time = stopwatch.elapsedMilliseconds / 1000.0;

          ParticlePhysicsSolver.updateParticles(
            particles,
            dt,
            time,
            minX,
            maxX,
            worldHeight,
            surfaceY,
            temperatureK: currentTemperature,
            hotspots: currentHotspots,
            friction: currentFriction,
            isAnaerobic: currentIsAnaerobic,
            waterFlux: currentWaterFlux,
            cnRatio: currentCnRatio,
            visibleRect: currentVisibleRect,
            windDrift: currentWindDrift,
            windNoise: currentWindNoise,
            flowBoost: currentFlowBoost,
          );

          // Remove dead particles
          particles.removeWhere((p) => p.life <= 0);
          sendSnapshot();
        },
      );
    } else if (message is StopParticles) {
      isRunning = false;
      timer?.cancel();
      stopwatch.stop();
    } else if (message is UpdateEnvironment) {
      currentTemperature = message.temperature;
      currentHotspots = message.hotspots
          .map((h) => (x: h[0], y: h[1], type: h[2].toInt()))
          .toList();
      currentFriction = message.friction;
      currentIsAnaerobic = message.isAnaerobic;
      currentWaterFlux = message.waterFlux;
      currentCnRatio = message.cnRatio;
      currentVisibleRect = message.visibleRect;
      currentWindDrift = message.windDrift;
      currentWindNoise = message.windNoise;
      currentFlowBoost = message.flowBoost;
    } else if (message is AddParticles) {
      for (final data in message.newParticles) {
        particles.add(Particle.fromData(data));
      }
      if (particles.length > 400) {
        particles.removeRange(0, particles.length - 400);
      }
      if (!isRunning) sendSnapshot();
    } else if (message is SetParticles) {
      particles = message.particles.map(Particle.fromData).toList();
      if (particles.length > 400) {
        particles = particles.sublist(0, 400);
      }
      if (!isRunning) sendSnapshot();
    } else if (message is RemoveParticles) {
      int removed = 0;
      particles.removeWhere((p) {
        if (removed < message.count && p.type.index == message.typeIndex) {
          removed++;
          return true;
        }
        return false;
      });
      if (!isRunning) sendSnapshot();
    }
  });
}

/// Manager for the particle isolate
class ParticlePhysicsIsolateManager {
  Isolate? _isolate;
  ReceivePort? _receivePort;
  SendPort? _childSendPort;
  final Map<int, int> _counts = {};
  final List<ParticleCommand> _pendingCommands = [];

  final StreamController<Float32List> _outputController =
      StreamController.broadcast();
  Stream<Float32List> get particleStream => _outputController.stream;
  bool _initialized = false;
  int _msgCount = 0;

  int getParticleCount(int typeIndex) => _counts[typeIndex] ?? 0;

  Future<void> init() async {
    if (kIsWeb) {
      debugLog(
        'ParticlePhysicsIsolateManager: Running in Web Mode (Main Thread)',
      );
      return;
    }
    if (_initialized) return;
    _initialized = true;

    try {
      _receivePort = ReceivePort();
      _isolate = await Isolate.spawn(
        particleIsolateEntry,
        ParticleIsolateBootstrap(
          mainSendPort: _receivePort!.sendPort,
          parameters: Map<String, double>.from(ModelConfig.values),
        ),
      );
    } catch (e) {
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
      } else if (message is TransferableTypedData) {
        final floatList = message.materialize().asFloat32List();
        _msgCount++;
        if (_msgCount % 10 == 0) {
          // Update local counts from snapshot (less frequent to save CPU)
          _counts.clear();
          for (int i = 0; i < floatList.length; i += 10) {
            final type = floatList[i + 5].toInt();
            _counts[type] = (_counts[type] ?? 0) + 1;
          }
        }
        if (!_outputController.isClosed) {
          _outputController.add(floatList);
        }
      }
    });
  }

  bool _isWebRunning = false;
  int _webLoopGeneration = 0;
  List<Particle> _webParticles = [];
  double _webLastTickTime = 0;
  double _webElapsedTime = 0;
  double _webMinX = 0;
  double _webMaxX = 1200;
  double _webWorldHeight = 900;
  double _webSurfaceY = 630;

  // Web environment state (mirrors native isolate environment)
  double _webTemperature = 293.15;
  List<({double x, double y, int type})> _webHotspots = [];
  double _webFriction = 1.0;
  bool _webIsAnaerobic = false;
  double _webWaterFlux = 0.0;
  double _webCnRatio = 10.0;
  List<double>? _webVisibleRect;
  double _webWindDrift = 10.0;
  double _webWindNoise = 15.0;
  double _webFlowBoost = 1.0;

  Float32List _encodeWebParticles() {
    final buffer = Float32List(_webParticles.length * 10);
    for (int i = 0; i < _webParticles.length; i++) {
      final p = _webParticles[i];
      final offset = i * 10;
      buffer[offset] = p.id.toDouble();
      buffer[offset + 1] = p.x;
      buffer[offset + 2] = p.y;
      buffer[offset + 3] = p.vx;
      buffer[offset + 4] = p.vy;
      buffer[offset + 5] = p.type.index.toDouble();
      buffer[offset + 6] = p.calculateVisualState();
      buffer[offset + 7] = p.x0;
      buffer[offset + 8] = p.y0;
      buffer[offset + 9] = p.t;
    }
    return buffer;
  }

  void _processWebCommand(ParticleCommand cmd) {
    if (cmd is StartParticles) {
      _webMinX = cmd.minX;
      _webMaxX = cmd.maxX;
      _webWorldHeight = cmd.height;
      _webSurfaceY = cmd.surfaceY;
      if (!_isWebRunning) {
        _isWebRunning = true;
        final generation = ++_webLoopGeneration;
        _runWebLoop(generation);
      }
    } else if (cmd is StopParticles) {
      _isWebRunning = false;
      _webLoopGeneration++;
    } else if (cmd is AddParticles) {
      for (final pData in cmd.newParticles) {
        if (pData.length < 7) continue;
        _webParticles.add(Particle.fromData(pData));
      }
      if (_webParticles.length > 400) {
        _webParticles.removeRange(0, _webParticles.length - 400);
      }
      if (!_isWebRunning && !_outputController.isClosed) {
        _outputController.add(_encodeWebParticles());
      }
    } else if (cmd is SetParticles) {
      _webParticles = [
        for (final pData in cmd.particles)
          if (pData.length >= 7) Particle.fromData(pData),
      ];
      if (_webParticles.length > 400) {
        _webParticles = _webParticles.sublist(0, 400);
      }
      if (!_isWebRunning && !_outputController.isClosed) {
        _outputController.add(_encodeWebParticles());
      }
    } else if (cmd is UpdateEnvironment) {
      _webTemperature = cmd.temperature;
      _webHotspots = cmd.hotspots
          .map((h) => (x: h[0], y: h[1], type: h[2].toInt()))
          .toList();
      _webFriction = cmd.friction;
      _webIsAnaerobic = cmd.isAnaerobic;
      _webWaterFlux = cmd.waterFlux;
      _webCnRatio = cmd.cnRatio;
      _webVisibleRect = cmd.visibleRect;
      _webWindDrift = cmd.windDrift;
      _webWindNoise = cmd.windNoise;
      _webFlowBoost = cmd.flowBoost;
    } else if (cmd is RemoveParticles) {
      if (_webParticles.isEmpty) return;
      int removedCount = 0;
      _webParticles.removeWhere((p) {
        if (p.type.index == cmd.typeIndex && removedCount < cmd.count) {
          removedCount++;
          return true;
        }
        return false;
      });
    }
  }

  void _runWebLoop(int generation) async {
    _webLastTickTime = DateTime.now().millisecondsSinceEpoch / 1000.0;
    while (_isWebRunning && generation == _webLoopGeneration) {
      final now = DateTime.now().millisecondsSinceEpoch / 1000.0;
      final dt = (now - _webLastTickTime).clamp(0.001, 0.1);
      _webLastTickTime = now;
      _webElapsedTime += dt;

      if (_webParticles.isNotEmpty) {
        ParticlePhysicsSolver.updateParticles(
          _webParticles,
          dt,
          _webElapsedTime,
          _webMinX,
          _webMaxX,
          _webWorldHeight,
          _webSurfaceY,
          temperatureK: _webTemperature,
          hotspots: _webHotspots,
          friction: _webFriction,
          isAnaerobic: _webIsAnaerobic,
          waterFlux: _webWaterFlux,
          cnRatio: _webCnRatio,
          visibleRect: _webVisibleRect,
          windDrift: _webWindDrift,
          windNoise: _webWindNoise,
          flowBoost: _webFlowBoost,
        );
        _webParticles.removeWhere((p) => p.life <= 0);

        _msgCount++;
        if (_msgCount % 10 == 0) {
          _counts.clear();
          for (final p in _webParticles) {
            _counts[p.type.index] = (_counts[p.type.index] ?? 0) + 1;
          }
        }

        if (!_outputController.isClosed) {
          _outputController.add(_encodeWebParticles());
        }
      }

      await Future.delayed(
        const Duration(milliseconds: SimulationConstants.physicsTickMs),
      );
    }
  }

  void _sendCommand(ParticleCommand cmd) {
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

  void start(double minX, double maxX, double height, double surfaceY) {
    _sendCommand(StartParticles(minX, maxX, height, surfaceY));
  }

  void stop() {
    _sendCommand(StopParticles());
  }

  void updateEnvironment(
    double temperature,
    List<List<double>> hotspots, {
    double friction = 1.0,
    bool isAnaerobic = false,
    double waterFlux = 0.0,
    double cnRatio = 10.0,
    List<double>? visibleRect,
    double windDrift = 10.0,
    double windNoise = 15.0,
    double flowBoost = 1.0,
  }) {
    _sendCommand(
      UpdateEnvironment(
        temperature,
        hotspots,
        friction: friction,
        isAnaerobic: isAnaerobic,
        waterFlux: waterFlux,
        cnRatio: cnRatio,
        visibleRect: visibleRect,
        windDrift: windDrift,
        windNoise: windNoise,
        flowBoost: flowBoost,
      ),
    );
  }

  void addParticles(List<Particle> newOnes) {
    final data = newOnes.map((p) => p.toData()).toList();
    _sendCommand(AddParticles(data));
  }

  void setParticles(List<Particle> particles) {
    final data = particles.map((p) => p.toData()).toList();
    _sendCommand(SetParticles(data));
  }

  void removeParticles(int count, int typeIndex) {
    _sendCommand(RemoveParticles(count, typeIndex));
  }

  void dispose() {
    stop();
    _isolate?.kill();
    _receivePort?.close();
    _outputController.close();
  }
}
