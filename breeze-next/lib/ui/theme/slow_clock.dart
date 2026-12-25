import 'dart:async';
import 'package:flutter/foundation.dart';

/// One beat for the small things that move for as long as music plays.
///
/// Each new picture draws the whole window again, glass and all. Moving
/// together and only as often as anyone can see keeps the processor cool.
class SlowClock extends ChangeNotifier {
  SlowClock._();
  static final SlowClock instance = SlowClock._();

  static const beat = Duration(milliseconds: 60);
  final Stopwatch _run = Stopwatch()..start();
  Timer? _timer;

  Duration get now => _run.elapsed;

  @override
  void addListener(VoidCallback listener) {
    super.addListener(listener);
    _timer ??= Timer.periodic(beat, (_) => notifyListeners());
  }

  @override
  void removeListener(VoidCallback listener) {
    super.removeListener(listener);
    if (hasListeners) return;
    _timer?.cancel();
    _timer = null;
  }
}
