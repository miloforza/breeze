import 'dart:async';
import 'dart:math';
import 'package:riverpod/riverpod.dart';
import '../src/account.dart';
import '../src/json.dart';
import '../src/playback.dart';
import '../src/providers.dart';
import '../src/queue.dart';
import '../src/wire.dart';
import '../ui/i18n/i18n.dart';
import '../ui/state/remote_playback.dart';
import '../ui/state/ui_controller.dart';

/// Play On: the signed-in Cloud device relay. Publishes this device's
/// presence, lists other devices, accepts remote commands and transfers, and
/// lets this app's own player show and control one of them.
/// Requires an authenticated Breeze Cloud session.
class PlayOnRelay {
  final Cloud cloud;
  final ProviderContainer container;
  final BreezeUiController ui;
  final roster = DeviceRoster();
  SocketSession? _socket;
  StreamSubscription<Json>? _messages;
  Timer? _presence, _reconnect, _publishSoon;
  bool _closed = true;

  /// Counts the connections asked for: only the newest one is kept.
  int _turn = 0;

  /// The server closes with this when another device signed this one out.
  static const _removed = 4001;
  static const _firstBackoff = Duration(milliseconds: 1500);
  static const _maxBackoff = Duration(seconds: 30);
  Duration _backoff = _firstBackoff;

  // What the other devices were told last.
  String _signature = '';
  Timeline? _seenQueue;
  int _revision = 0, _sentAt = 0;
  double _sentPosition = 0;
  bool _sentPlaying = false;

  /// The device this app controls, or empty.
  String _target = '';

  /// A lost connection keeps control this long; the other device plays on.
  static const relayGrace = Duration(minutes: 10);
  Timer? _grace, _clock, _patchEnd;

  /// What a control will change, shown until the device confirms it.
  static const _patchFor = Duration(seconds: 3);
  Json _patch = const {};
  int _patchBase = 0;

  /// Drags send many values; the device gets the first and the latest.
  static const _dragEvery = Duration(milliseconds: 120);
  final Map<String, Json> _dragged = {};
  Timer? _drag;

  PlayOnRelay(this.cloud, this.container, this.ui) {
    ui
      ..onStartRemote = start
      ..onStopRemote = stop;
  }

  bool _isMe(Object? id) => id == cloud.relayId || id == cloud.deviceId;

  static int get _now => DateTime.now().millisecondsSinceEpoch;

  Player get _player => container.read(playerProvider);
  QueueController get _queue => container.read(queueProvider.notifier);

  Future<void> connect() async {
    await close();
    _closed = false;
    await _open();
  }

  /// Back from the background: connects now, not after the next wait.
  void wake() {
    if (_closed || _socket != null) return;
    _reconnect?.cancel();
    _backoff = _firstBackoff;
    unawaited(_open().catchError((Object _) {}));
  }

  Future<void> _open() async {
    final turn = ++_turn;
    final SocketSession socket;
    try {
      socket = await cloud.playOn();
    } catch (_) {
      if (turn == _turn) _retry();
      rethrow;
    }
    if (_closed || turn != _turn) return socket.close();
    _grace?.cancel();
    _socket = socket;
    _backoff = _firstBackoff;
    _messages = socket.messages.listen(
      _onMessage,
      onDone: _lost,
      onError: (Object _) {},
    );
    ui.addListener(_changed);
    _presence = Timer.periodic(const Duration(seconds: 20), (_) => _publish());
    _publish();
  }

  void _lost() {
    final removed = _socket?.closeCode == _removed;
    _detach();
    // The server says so once more, and that signs this device out.
    if (removed) unawaited(cloud.me().then((_) {}, onError: (Object _) {}));
    if (_target.isEmpty) {
      ui.setRemoteDevices(const []);
    } else {
      // The next device list confirms the device, or ends control.
      _grace?.cancel();
      _grace = Timer(relayGrace, () {
        _disconnected();
        ui.setRemoteDevices(const []);
      });
    }
    _retry();
  }

  /// Phones lose their connection often; keep trying while signed in.
  void _retry() {
    if (_closed) return;
    _reconnect?.cancel();
    _reconnect = Timer(_backoff, () => unawaited(_open().catchError((Object _) {})));
    final next = _backoff * 2;
    _backoff = next > _maxBackoff ? _maxBackoff : next;
  }

  void _detach() {
    for (final t in [_presence, _publishSoon, _drag]) {
      t?.cancel();
    }
    _publishSoon = _drag = null;
    _dragged.clear();
    ui.removeListener(_changed);
    unawaited(_messages?.cancel());
    _messages = null;
    _socket = null;
  }

  // ---- This device, as the others see it ----
  Transport _transport() {
    final state = _player.state, now = container.read(queueProvider);
    if (!identical(now, _seenQueue)) {
      _seenQueue = now;
      _revision++;
    }
    // Other devices cannot play a radio station, so to them nothing is on.
    final live = state.track?.live ?? false;
    final tl = now.withoutLive();
    return Transport(
      tl,
      playing: !live && state.phase == Phase.playing,
      loading:
          !live &&
          state.playIntent &&
          const [
            Phase.resolving,
            Phase.preparing,
            Phase.buffering,
            Phase.recovering,
          ].contains(state.phase),
      position: state.position.inMilliseconds / 1000,
      duration: state.duration > Duration.zero
          ? state.duration.inMilliseconds / 1000
          : state.track?.duration ?? 0,
      volume: ui.localVolume,
      shuffle: ui.localShuffle,
      repeat: ui.localRepeatMode.name,
      autoplay: tl.autoplay,
      revision: _revision,
    );
  }

  String _sign(Transport tr) => [
    tr.timeline.current?.queueId,
    tr.playing,
    tr.loading,
    (tr.volume * 100).round(),
    tr.shuffle,
    tr.repeat,
    tr.autoplay,
    tr.revision,
  ].join('|');

  /// Tells the others about real changes and seeks, but not every second.
  void _changed() {
    if (_socket == null || _target.isNotEmpty || _publishSoon != null) return;
    final tr = _transport(), now = _now;
    final expected =
        _sentPosition + (_sentPlaying ? (now - _sentAt) / 1000 : 0);
    if (_sign(tr) == _signature && (tr.position - expected).abs() <= 2.5) {
      return;
    }
    _publishSoon = Timer(
      Duration(milliseconds: max(0, 350 - (now - _sentAt))),
      _publish,
    );
  }

  void _publish() {
    _publishSoon?.cancel();
    _publishSoon = null;
    // While it controls another device, this one is only the remote.
    if (_target.isNotEmpty) return;
    final tr = _transport();
    _signature = _sign(tr);
    _sentAt = _now;
    _sentPosition = tr.position.toDouble();
    _sentPlaying = tr.playing;
    _socket?.send(tr.presence(_now));
  }

  // ---- Messages ----
  void _onMessage(Json msg) {
    switch (msg['type']) {
      case 'devices':
        roster.receive(msg, _now);
        ui.setRemoteDevices([
          for (final d in roster.devices)
            if (!_isMe(d['deviceId']) && d['online'] != false) d,
        ]);
        if (_target.isEmpty) return;
        if (_device(_target) == null) return _disconnected();
        if (_updatedAt(_target) > _patchBase) _patch = const {};
        _show();
      case 'command':
        // Someone controls this device: it plays for itself again.
        _release();
        unawaited(_command('${msg['command']}', object(msg['payload'])));
      case 'transfer':
        _release();
        _take(object(msg['playback']));
        _publish();
      case 'account':
        // Its picture or name was changed, maybe on another device.
        ui.onAccountChanged?.call();
      case 'yield':
        // Another device took over: this one goes quiet and follows it.
        final to = '${msg['toDeviceId'] ?? ''}';
        if (_isMe(to)) return;
        unawaited(_player.setPlaying(false));
        if (to.isEmpty || to == _target || ui.togetherActive) return;
        _follow(to);
        final name = '${msg['toDeviceName'] ?? ''}';
        if (name.isNotEmpty) {
          ui.showToast(t('Playing on {name}', {'name': name}));
        }
    }
  }

  bool _take(Json playback) {
    try {
      final tr = Transport.fromPlayback(playback);
      final current = tr.timeline.current;
      if (current == null) return false;
      ui.adoptModes(
        shuffle: tr.shuffle,
        repeat:
            BreezeRepeatMode.values.asNameMap()[tr.repeat] ??
            BreezeRepeatMode.off,
      );
      _queue.replace(
        tr.timeline.update(autoplay: container.read(queueProvider).autoplay),
      );
      unawaited(
        _player.load(
          current.track,
          at: Duration(milliseconds: (tr.position * 1000).round()),
          play: playback['playing'] != false,
        ),
      );
      return true;
    } on FormatException {
      return false;
    }
  }

  Future<void> _command(String command, Json payload) async {
    switch (command) {
      case 'pause':
        await _player.setPlaying(false);
      case 'resume' || 'play' when payload.isEmpty:
        await _player.setPlaying(true);
      case 'play':
        final items = [
          for (final e in rows(payload['queue'])) QueueEntry.received(e),
          if (rows(payload['queue']).isEmpty)
            if (object(payload['track']) case final one when one.isNotEmpty)
              QueueEntry.received(one),
        ];
        if (items.isEmpty) return;
        final index = integer(payload['index']).clamp(0, items.length - 1);
        _queue.replace(
          Timeline(
            items,
            index: index,
            autoplay: container.read(queueProvider).autoplay,
          ),
        );
        final track = items[index].track;
        await _player.load(
          track,
          at: ui.startPositionFor?.call(track) ?? Duration.zero,
        );
      case 'toggle':
        await ui.togglePlayPause();
      case 'next':
        await ui.nextTrack();
      case 'previous':
        await ui.previousTrack();
      case 'seek':
        final s = payload['seconds'];
        if (s is num) await _player.seek(Duration(milliseconds: (s * 1000).round()));
      case 'seekDelta':
        final s = payload['seconds'];
        if (s is num) await ui.seekBy(Duration(milliseconds: (s * 1000).round()));
      case 'volume':
        final v = payload['value'];
        if (v is num) ui.setLocalVolume(v.toDouble().clamp(0, 1));
      case 'podcastSpeed':
        final v = payload['value'];
        if (v is num) ui.setPlaybackRate(v.toDouble());
      case 'shuffle':
        final v = payload['value'];
        if (v is! bool || v != ui.shuffle) ui.toggleShuffle();
      case 'repeat':
        final mode = BreezeRepeatMode.values.asNameMap()[payload['value']];
        mode == null ? ui.cycleRepeat() : ui.setRepeatMode(mode);
      case 'autoplay':
        final v = payload['value'];
        if (v is! bool || v != ui.timeline.autoplay) ui.toggleAutoplay();
      case 'selectQueue':
        await _edit({...payload, 'action': 'select'});
      case 'queueEdit':
        await _edit(payload);
    }
    _publish();
  }

  /// The queue edits of every Breeze app (`editQueue` in the live one). An
  /// edit made on an outdated queue changes nothing.
  Future<void> _edit(Json edit) async {
    if (edit['action'] == 'select') {
      return ui.selectQueueEntry('${edit['queueId'] ?? ''}');
    }
    final Timeline tl;
    try {
      tl = container.read(queueProvider).edited(edit);
    } on StateError {
      return;
    } on FormatException {
      return;
    }
    _queue.replace(tl);
  }

  // ---- Another device, shown and controlled from here ----
  Json? _device(String id) => roster.devices
      .where((d) => d['deviceId'] == id && d['online'] != false)
      .firstOrNull;
  String _name(String id) => '${_device(id)?['deviceName'] ?? ''}';
  int _updatedAt(String id) =>
      integer(object(_device(id)?['playback'])['updatedAt']);

  /// The controlled device's playback, with what was just asked of it.
  Json _shown() => {...object(_device(_target)?['playback']), ..._patch};

  void _show() {
    final pb = _shown();
    final remote = RemotePlayback.fromJson(
      _target,
      _name(_target).isEmpty ? ui.remote?.deviceName ?? '' : _name(_target),
      pb,
      at: integer(pb['receivedAt']) == 0 ? _now : integer(pb['receivedAt']),
    );
    final moving = remote.playing && !remote.loading;
    if (!moving) {
      _clock?.cancel();
      _clock = null;
    }
    if (moving) {
      _clock ??= Timer.periodic(
        const Duration(seconds: 1),
        (_) => ui.remoteTick(),
      );
    }
    ui.setRemote(remote);
  }

  void _expect(Json changes) {
    final now = ui.remote;
    _patchBase = _updatedAt(_target);
    _patch = {
      ..._patch,
      if (now != null) 'currentTime': now.position().inMilliseconds / 1000,
      ...changes,
      'receivedAt': _now,
    };
    _patchEnd?.cancel();
    _patchEnd = Timer(_patchFor, () {
      _patch = const {};
      if (_target.isNotEmpty) _show();
    });
    _show();
  }

  void _follow(String deviceId) {
    _target = deviceId;
    _patch = const {};
    _publishSoon?.cancel();
    _publishSoon = null;
    _show();
  }

  void _release() {
    if (_target.isEmpty) return;
    _target = '';
    _patch = const {};
    for (final timer in [_clock, _patchEnd, _grace, _drag]) {
      timer?.cancel();
    }
    _clock = _drag = null;
    _dragged.clear();
    ui.setRemote(null);
  }

  void _disconnected() {
    final name = ui.remote?.deviceName ?? '';
    if (_target.isEmpty) return;
    _release();
    ui.showToast(
      t('{name} disconnected. Playing on this device.', {'name': name}),
    );
    _publish();
  }

  /// Shows [deviceId] in this app's player and controls it from there. Local
  /// playback pauses, because nothing on screen would control it any more.
  void start(String deviceId) {
    if (_device(deviceId) == null || deviceId == _target) return;
    if (ui.togetherActive) {
      ui.showToast(t('Leave Breeze Together to control another device.'));
      return;
    }
    // Tells the others that nothing plays here, before the reports stop.
    unawaited(_player.setPlaying(false).then((_) => _publishQuiet()));
    _follow(deviceId);
    ui.showToast(t('Controlling {name}', {'name': _name(deviceId)}));
  }

  void _publishQuiet() => _socket?.send(_transport().presence(_now));

  /// Stops controlling. With [take], playback continues here instead.
  void stop({bool take = false}) {
    if (_target.isEmpty) return;
    final id = _target;
    final remote = ui.remote;
    final pb = {
      ..._shown(),
      'currentTime': (remote?.position().inMilliseconds ?? 0) / 1000,
      'playing': true,
      'loading': false,
    };
    _release();
    if (take && remote?.track != null) {
      if (_take(pb)) _socket?.send(Transport.remote(id, 'pause'));
    }
    _publish();
  }

  /// Controls playback on another device without moving it here.
  void control(String deviceId, String command, [Json payload = const {}]) {
    if (command == 'selectQueue') {
      command = 'queueEdit';
      payload = {'action': 'select', ...payload};
    }
    if (command == 'play') payload = _bounded(payload);
    if (_socket == null) {
      ui.showToast(t('This control could not be updated. Try again.'));
      return;
    }
    if (command == 'seek' || command == 'volume') {
      if (_drag != null) {
        _dragged[command] = Transport.remote(deviceId, command, payload);
      } else {
        _socket!.send(Transport.remote(deviceId, command, payload));
        _drag = Timer(_dragEvery, _dragDone);
      }
    } else {
      if (_dragged.isNotEmpty) _dragDone();
      _socket!.send(Transport.remote(deviceId, command, payload));
    }
    if (deviceId != _target) return;
    final value = payload['value'], seconds = payload['seconds'];
    switch (command) {
      case 'pause':
        _expect({'playing': false, 'loading': false});
      case 'resume':
        _expect({'playing': true});
      case 'seek' when seconds is num:
        _expect({'currentTime': max(0, seconds)});
      case 'volume' || 'shuffle' || 'repeat' || 'autoplay' || 'podcastSpeed':
        _expect({command: value});
      case 'play':
        _expect({
          'track': payload['track'],
          'queue': payload['queue'],
          'queueIndex': payload['index'],
          'currentTime': 0,
          'duration': object(payload['track'])['duration'] ?? 0,
          'playing': true,
          'loading': true,
        });
    }
  }

  void _dragDone() {
    _drag?.cancel();
    _drag = null;
    if (_dragged.isEmpty) return;
    final last = _dragged.values.toList();
    _dragged.clear();
    for (final message in last) {
      _socket?.send(message);
    }
    _drag = Timer(_dragEvery, _dragDone);
  }

  /// The relay carries 100 songs: some before the chosen one, more after it.
  static Json _bounded(Json payload) {
    final queue = rows(payload['queue']), index = integer(payload['index']);
    if (queue.length <= 100) return payload;
    final from = (index - 20).clamp(0, queue.length - 100);
    return {
      ...payload,
      'queue': queue.skip(from).take(100).toList(),
      'index': index - from,
    };
  }

  /// Continues here what [deviceId] is playing, and pauses it there.
  void bringHere(String deviceId) {
    if (deviceId == _target) return stop(take: true);
    final pb = {
      ...object(_device(deviceId)?['playback']),
      'currentTime': roster.position(deviceId, _now) ?? 0,
      'playing': true,
    };
    _release();
    if (_take(pb)) control(deviceId, 'pause');
  }

  /// Hands this device's playback to [deviceId], pauses locally, and shows
  /// what plays there.
  Future<void> transferTo(String deviceId) async {
    final socket = _socket;
    if (socket == null) return;
    final message = _transport().transfer(deviceId);
    socket.send(message);
    if (!ui.togetherActive) {
      _follow(deviceId);
      _expect({...object(message['playback']), 'loading': true});
      ui.showToast(t('Playing on {name}', {'name': _name(deviceId)}));
    }
    await _player.setPlaying(false);
  }

  Future<void> close() async {
    _closed = true;
    _turn++;
    _reconnect?.cancel();
    _release();
    final messages = _messages, socket = _socket;
    _detach();
    await messages?.cancel();
    await socket?.close();
  }
}
