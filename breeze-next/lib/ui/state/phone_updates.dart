import 'dart:async';
import 'package:flutter/foundation.dart';
import '../../src/json.dart';
import 'phone_actions.dart';

/// Looks for a newer Breeze by itself on Android, each time the app opens and
/// a few times a day, and tells when there is something to ask about. Android
/// downloads and installs it (`PhoneActions`).
class PhoneUpdates extends ChangeNotifier {
  final PhoneActions phone;

  /// "Later" keeps the question away for a week, also after a restart.
  final Json? Function() remembered;
  final void Function(Json value) remember;
  final DateTime Function() now;

  PhoneUpdates({
    required this.phone,
    required this.remembered,
    required this.remember,
    this.now = DateTime.now,
  }) {
    phone.updateStatus.addListener(_onStatus);
  }

  /// Coming back sooner than this does not look again.
  static const often = Duration(hours: 1);

  AppUpdate? _found;
  bool _looking = false, _starting = false, _failed = false, _closed = false;
  DateTime? _looked;
  Timer? _timer;

  /// The newer version, or null while none is known.
  AppUpdate? get found => _found;

  UpdatePhase get phase => _failed
      ? UpdatePhase.failed
      : _starting
      ? UpdatePhase.waiting
      : phone.updateStatus.value.phase;
  double get progress => phone.updateStatus.value.progress;

  bool get running =>
      phase == UpdatePhase.waiting || phase == UpdatePhase.downloading;

  /// What is on its way or waiting to be installed, else what was found.
  String get version => switch (phone.updateStatus.value) {
    UpdateStatus(
      phase: UpdatePhase.waiting || UpdatePhase.downloading || UpdatePhase.ready,
      :final version,
    ) =>
      version,
    _ => _found?.version ?? '',
  };

  /// Whether to show it unasked; Settings always tells.
  bool get noticed => version.isNotEmpty && !_putOff;

  bool get _putOff {
    final said = remembered();
    final until = said?['until'];
    return said?['version'] == version &&
        until is int &&
        now().millisecondsSinceEpoch < until;
  }

  void _onStatus() {
    _starting = _failed = false;
    _changed();
  }

  void _changed() {
    if (!_closed) notifyListeners();
  }

  /// Looks soon after the start, then a few times a day.
  void start({
    Duration first = const Duration(seconds: 3),
    Duration every = const Duration(hours: 6),
  }) {
    _timer = Timer(first, () {
      unawaited(look());
      _timer = Timer.periodic(every, (_) => unawaited(look()));
    });
  }

  /// Quiet: without a connection it says nothing, and the next opening tries
  /// again.
  Future<void> look() async {
    final last = _looked, at = now();
    if (_looking || running || last != null && at.difference(last) < often) {
      return;
    }
    _looking = true;
    try {
      final found = await phone.checkUpdate();
      _looked = at;
      if (_closed || running) return;
      _found = found;
      _changed();
    } catch (_) {
      // Offline, or GitHub is busy.
    } finally {
      _looking = false;
    }
  }

  /// Does what is next: downloads the update, or installs the finished one.
  Future<void> update() async {
    final ready = phase == UpdatePhase.ready, found = _found;
    if (running || !ready && found == null) return;
    remember(const {});
    _failed = false;
    // Until Android tells how it goes.
    _starting = !ready;
    _changed();
    try {
      await (ready ? phone.installUpdate() : phone.startUpdate(found!));
    } catch (_) {
      // Android tells itself when the finished file turned out damaged.
      _failed = !ready;
    }
    _starting = false;
    _changed();
  }

  Future<void> cancel() async {
    try {
      await phone.cancelUpdate();
    } catch (_) {
      // It is still shown as running.
    }
  }

  void later() {
    remember({
      'version': version,
      'until': now().add(const Duration(days: 7)).millisecondsSinceEpoch,
    });
    _changed();
  }

  @override
  void dispose() {
    _closed = true;
    _timer?.cancel();
    phone.updateStatus.removeListener(_onStatus);
    super.dispose();
  }
}
