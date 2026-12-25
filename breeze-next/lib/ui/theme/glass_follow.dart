import 'package:flutter/foundation.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/scheduler.dart';

/// A value on a spring that can be given a new target as often as the mouse
/// moves. Starting a new animation for every event would never get past its
/// first frame, where nothing has moved yet; this keeps its speed and goes on.
class GlassFollow extends ChangeNotifier {
  GlassFollow({
    required TickerProvider vsync,
    required this.spring,
    double value = 0,
  }) : _value = value,
       _target = value {
    _ticker = vsync.createTicker(_tick);
  }

  final SpringDescription spring;
  late final Ticker _ticker;
  double _value, _target, _velocity = 0;
  Duration _last = Duration.zero;

  double get value => _value;
  double get target => _target;

  /// Per second.
  double get velocity => _velocity;
  bool get isAnimating => _ticker.isActive;

  void moveTo(double target) {
    _target = target;
    if (_ticker.isActive || (_value == target && _velocity == 0)) return;
    _last = Duration.zero;
    _ticker.start();
  }

  void jumpTo(double value) {
    _ticker.stop();
    _velocity = 0;
    if (_value == value && _target == value) return;
    _value = _target = value;
    notifyListeners();
  }

  void _tick(Duration elapsed) {
    final seconds = (elapsed - _last).inMicroseconds / 1e6;
    _last = elapsed;
    if (seconds <= 0) return;
    final step = SpringSimulation(spring, _value, _target, _velocity);
    _value = step.x(seconds);
    _velocity = step.dx(seconds);
    if ((_value - _target).abs() < 0.0015 && _velocity.abs() < 0.02) {
      _value = _target;
      _velocity = 0;
      _ticker.stop();
    }
    notifyListeners();
  }

  @override
  void dispose() {
    _ticker.dispose();
    super.dispose();
  }
}
