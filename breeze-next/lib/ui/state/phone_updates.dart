import 'dart:async';
import 'package:flutter/foundation.dart';
import '../../src/json.dart';
import 'phone_actions.dart';

/// Looks for a newer Breeze by itself on Android, each time the app opens and
/// a few times a day, and tells when there is something to ask about. Android
/// downloads and installs it (`PhoneActions`).
class PhoneUpdates extends ChangeNotifier {
  final PhoneActions phone;

  /// "Later" keeps the question away for a week, also after a restart. Whether
  /// updates are automatic is kept in the same place.
  final Json? Function() remembered;
  final void Function(Json value) remember;
  final DateTime Function() now;

  PhoneUpdates({
    required this.phone,
    required this.remembered,
    required this.remember,
    this.now = DateTime.now,
  }) {
    _last = phone.updateStatus.value;
    phone.updateStatus.addListener(_onStatus);
  }

  /// Coming back sooner than this does not look again.
  static const often = Duration(hours: 1);

  AppUpdate? _found;
  late UpdateStatus _last;

  /// Cancelled or failed: not downloaded again unasked.
  String? _refused;

  /// Whether [_starting] is without having been asked.
  bool _quietly = false;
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

  /// Whether the running download was started without asking.
  bool get _quiet =>
      running && (_starting ? _quietly : phone.updateStatus.value.quiet);

  /// Whether a new version is downloaded over Wi-Fi without asking, so that
  /// only installing it is left. Off until the listener turns it on.
  bool get automatic => remembered()?['automatic'] == true;

  set automatic(bool value) {
    if (value == automatic) return;
    if (value) {
      // What was put off before is news again once it is downloaded.
      remember(const {'automatic': true});
      _refused = null;
      unawaited(_found == null ? look() : _get());
    } else {
      remember({...?remembered()}..remove('automatic'));
      if (_quiet) unawaited(cancel());
    }
    _changed();
  }

  /// What is on its way or waiting to be installed, else what was found.
  String get version => switch (phone.updateStatus.value) {
    UpdateStatus(
      phase: UpdatePhase.waiting ||
          UpdatePhase.downloading ||
          UpdatePhase.ready,
      :final version,
    ) =>
      version,
    _ => _found?.version ?? '',
  };

  /// Whether to show it unasked; Settings always tells.
  bool get noticed => version.isNotEmpty && !_putOff && !_quiet;

  bool get _putOff {
    final said = remembered();
    final until = said?['until'];
    return said?['version'] == version &&
        until is int &&
        now().millisecondsSinceEpoch < until;
  }

  void _onStatus() {
    final status = phone.updateStatus.value;
    if (_last.quiet && _last.running && status.phase == UpdatePhase.idle) {
      _refused = _last.version;
    }
    _last = status;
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
    if (_looking ||
        running && !_quiet ||
        last != null && at.difference(last) < often) {
      return;
    }
    _looking = true;
    try {
      final found = await phone.checkUpdate();
      _looked = at;
      if (_closed || running && !_quiet) return;
      _found = found;
      await _get();
      _changed();
    } catch (_) {
      // Offline, or GitHub is busy.
    } finally {
      _looking = false;
    }
  }

  /// Downloads what was found without asking, in place of an older version that
  /// was never installed. When that fails, the update is offered as if it had
  /// not been tried.
  Future<void> _get() async {
    final found = _found, status = phone.updateStatus.value;
    if (!automatic ||
        found == null ||
        found.version == _refused ||
        _starting ||
        running && !_quiet ||
        (status.running || status.phase == UpdatePhase.ready) &&
            status.version == found.version) {
      return;
    }
    _failed = false;
    _starting = _quietly = true;
    _changed();
    try {
      await phone.startUpdate(found, quiet: true);
    } catch (_) {
      _refused = found.version;
    }
    _starting = false;
    _changed();
  }

  /// Does what is next: downloads the update, or installs the finished one.
  Future<void> update() async {
    final ready = phase == UpdatePhase.ready, found = _found;
    if (running && !_quiet || !ready && found == null) return;
    remember({if (automatic) 'automatic': true});
    _failed = _quietly = false;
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
      if (automatic) 'automatic': true,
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
