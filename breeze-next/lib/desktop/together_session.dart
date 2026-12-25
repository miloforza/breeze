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
import '../ui/state/ui_controller.dart';

/// A live Breeze Together room over the Cloud relay (anonymous; no account).
/// The host streams `sync` frames from local playback and executes guest
/// commands; guests mirror the host's playback and relay their controls.
class TogetherSession {
  final Cloud cloud;
  final ProviderContainer container;
  final BreezeUiController ui;
  Room room;
  SocketSession socket;
  final Future<SocketSession> Function() _connect;
  final bool hosting;
  final void Function() onClosed;

  /// Guest: the host started this room fresh.
  final void Function()? onFresh;
  StreamSubscription<Json>? _messages;
  ProviderSubscription<Object?>? _playback, _queue;
  Timer? _ping, _heartbeat;
  List<Json>? _lastQueue;
  String _signature = '';
  num _sentPosition = 0;
  int _sentAt = 0;
  bool _closed = false, _welcomed = false;

  /// The connection dropped and is being made again; the room is kept.
  bool reconnecting = false;
  final _lost = Stopwatch();
  int _tries = 0;

  /// How long a room waits for the internet to come back.
  static Duration patience = const Duration(minutes: 5);

  TogetherSession._(
    this.cloud,
    this.container,
    this.ui,
    this.room,
    this.socket,
    this._connect, {
    required this.hosting,
    required this.onClosed,
    this.onFresh,
  });

  static int get _now => DateTime.now().millisecondsSinceEpoch;

  static Future<TogetherSession> host(
    Cloud cloud,
    ProviderContainer container,
    BreezeUiController ui, {
    required String name,
    required bool guestsCanControl,
    required void Function() onClosed,
    bool fresh = false,
    Future<void> Function()? onReady,
  }) async {
    final created = await cloud.createRoom(
      guestsCanControl: guestsCanControl,
      fresh: fresh,
    );
    final code = roomCode('${created['code'] ?? ''}');
    Future<SocketSession> connect() => cloud.together(code, name, host: true);
    final socket = await connect();
    await onReady?.call();
    return TogetherSession._(
      cloud,
      container,
      ui,
      Room(code, cloud.deviceId),
      socket,
      connect,
      hosting: true,
      onClosed: onClosed,
    ).._start();
  }

  static Future<TogetherSession> join(
    Cloud cloud,
    ProviderContainer container,
    BreezeUiController ui, {
    required String code,
    required String name,
    String? memberId,
    required void Function() onClosed,
    void Function()? onFresh,
  }) async {
    final clean = roomCode(code);
    final about = await cloud.inspectRoom(clean);
    final id = memberId ?? '${cloud.deviceId}-guest';
    Future<SocketSession> connect() =>
        cloud.together(clean, name, memberId: id);
    final socket = await connect();
    return TogetherSession._(
      cloud,
      container,
      ui,
      Room(clean, id),
      socket,
      connect,
      hosting: false,
      onClosed: onClosed,
      onFresh: onFresh,
    ).._start(fresh: Room.startedFresh(about));
  }

  void _send(Json data) {
    if (!_closed && !reconnecting) socket.send(data);
  }

  void _listen() {
    _messages = socket.messages.listen(
      _onMessage,
      onDone: _dropped,
      onError: (Object _) => _dropped(),
    );
    _send(Room.ping(_now));
  }

  void _dropped() {
    if (_closed || reconnecting) return;
    // 1000: the room closed. 4003: the host removed this listener.
    if (!_welcomed || const [1000, 4003].contains(socket.closeCode)) {
      return _finish(error: t('Disconnected from Breeze Together session.'));
    }
    unawaited(_reconnect());
  }

  Future<void> _reconnect() async {
    reconnecting = true;
    _lost.start();
    ui.setTogetherReconnecting();
    unawaited(_messages?.cancel());
    unawaited(socket.close());
    while (_lost.elapsed < patience) {
      await Future<void>.delayed(
        Duration(milliseconds: min(15000, 500 << min(_tries++, 5))),
      );
      if (_closed) return;
      try {
        final next = await _connect();
        if (_closed) return unawaited(next.close());
        socket = next;
        // The welcome brings the room as it is now.
        room = Room(room.code, room.memberId);
        reconnecting = false;
        return _listen();
      } catch (_) {
        if (_closed) return;
      }
      try {
        await cloud.inspectRoom(room.code);
      } on CloudError catch (e) {
        if (const [404, 410].contains(e.status)) {
          return _finish(error: t('The Breeze Together session ended.'));
        }
      } catch (_) {
        // Still no internet.
      }
      if (_closed) return;
    }
    _finish(
      error: t('Disconnected from Breeze Together session.'),
      rejoin: hosting ? '' : room.code,
    );
  }

  bool _fresh = false;
  void _isFresh() {
    if (_fresh || hosting) return;
    _fresh = true;
    onFresh?.call();
  }

  void _start({bool fresh = false}) {
    if (fresh) _isFresh();
    _listen();
    _ping = Timer.periodic(
      const Duration(seconds: 10),
      (_) => _send(Room.ping(_now)),
    );
    if (hosting) {
      _playback = container.listen(playbackProvider, (_, _) => _hostTick());
      _queue = container.listen(queueProvider, (_, _) => _hostTick());
      _heartbeat = Timer.periodic(
        const Duration(seconds: 15),
        (_) => _sync('heartbeat'),
      );
    }
  }

  bool get canControl => room.canControl;

  void _publishState() {
    final state = room.state;
    if (state == null) return;
    ui.setTogetherState(
      active: true,
      me: room.memberId,
      code: room.code,
      host: room.host,
      members: rows(state['participants']),
      guestsCanControl: state['guestsCanControl'] == true,
    );
  }

  void _onMessage(Json msg) {
    final reply = room.receive(msg, _now);
    if (reply != null) _send(reply);
    // Before the room's song reaches this player.
    if (Room.startedFresh(msg) || Room.startedFresh(room.state ?? const {})) {
      _isFresh();
    }
    switch (msg['type']) {
      case 'welcome':
        _welcomed = true;
        _tries = 0;
        _lost
          ..stop()
          ..reset();
        _publishState();
        if (hosting) _sync('welcome', full: true);
        if (!hosting) _mirror();
      case 'snapshot' || 'state' || 'delta':
        _publishState();
        if (!hosting) _mirror();
        if (msg['type'] != 'snapshot') _tell(object(msg['activity']));
      case 'reaction':
        final reaction = object(msg['reaction']);
        if (reaction['actorId'] != room.memberId) {
          ui.showReaction(
            '${reaction['emoji'] ?? ''}',
            '${reaction['actorName'] ?? ''}',
          );
        }
      case 'command':
        if (room.acceptCommand(msg)) {
          unawaited(_execute('${msg['command']}', object(msg['payload'])));
        }
      case 'ended':
        _finish(error: t('The Breeze Together session ended.'));
      case 'kicked':
        _finish(error: t('You were removed by the session host.'));
      case 'error':
        ui.showToast('${msg['message'] ?? msg['error'] ?? ''}');
    }
  }

  /// What others in the room just did, in a few words.
  void _tell(Json activity) {
    final kind = activity['kind'];
    if (activity['actorId'] == room.memberId) return;
    final by = '${activity['actorName'] ?? ''}'.trim();
    final title = '${activity['trackTitle'] ?? ''}'.trim();
    final names = {
      'name': by.isEmpty ? t('Someone') : by,
      'title': title.isEmpty ? t('a track') : title,
    };
    final said = switch (kind) {
      'joined' => '{name} joined the session.',
      'left' => '{name} left the session.',
      'kicked' => '{name} was removed from the session.',
      'host_transferred' => '{name} is now the host.',
      'permissions_changed' when !hosting =>
        activity['guestsCanControl'] == true
            ? 'Guests can now control playback.'
            : 'Playback control is now host-only.',
      'queue_added' => '{name} added {title}.',
      'queue_play_next' => '{name} set {title} to play next.',
      'queue_removed' => '{name} removed {title}.',
      'queue_cleared' => '{name} cleared upcoming tracks.',
      _ => null,
    };
    if (said != null) ui.showToast(t(said, names));
  }

  DateTime _reacted = DateTime(0);

  /// Sends an emoji to everyone. The room takes a few a second from each.
  void react(String emoji) {
    final now = DateTime.now();
    if (_closed || reconnecting) return;
    if (now.difference(_reacted) < const Duration(milliseconds: 450)) return;
    _reacted = now;
    _send(Room.react(emoji));
    ui.showReaction(emoji, _myName);
  }

  String get _myName => rows(room.state?['participants'])
      .where((p) => p['id'] == room.memberId)
      .map((p) => '${p['displayName'] ?? ''}')
      .join();

  void remove(String member) {
    if (hosting) _send(Room.kick(member));
  }

  /// A guest's change to the queue goes to the host. Adding songs is open to
  /// everyone; the rest needs the host's permission.
  bool editQueue(Json edit) {
    if (hosting) return false;
    if (reconnecting) return true;
    final action = '${edit['action']}';
    final op = action == 'removePlayed' ? 'remove' : action;
    final allowed = switch (op) {
      'enqueue' || 'playNext' || 'remove' => true,
      'move' || 'clear' => room.canControl,
      _ => false,
    };
    if (allowed) {
      _send(Room.queue(op, {...edit}..remove('action')));
    } else {
      ui.showToast(t('Playback control is limited to the host.'));
    }
    return true;
  }

  // ---- Host ----
  Transport _transport() {
    final player = container.read(playerProvider);
    final state = player.state;
    return Transport(
      container.read(queueProvider).withoutLive(),
      playing: state.phase == Phase.playing && !(state.track?.live ?? false),
      loading: const [
        Phase.resolving,
        Phase.preparing,
        Phase.buffering,
        Phase.recovering,
      ].contains(state.phase),
      position: state.position.inMilliseconds / 1000,
      duration: state.track?.duration ?? 0,
      shuffle: ui.shuffle,
      repeat: ui.repeatMode.name,
      volume: ui.volume,
      autoplay: container.read(queueProvider).autoplay,
    );
  }

  String _sign(Transport tr) => [
    tr.timeline.index,
    Object.hashAll(tr.timeline.entries.map((e) => e.queueId)),
    tr.playing,
    tr.loading,
    ui.shuffle,
    ui.repeatMode,
  ].join('|');

  void _hostTick() {
    if (_closed || room.state == null) return;
    final tr = _transport();
    final signature = _sign(tr);
    final expected = _sentPosition + (tr.playing ? (_now - _sentAt) / 1000 : 0);
    if (signature != _signature) {
      _sync('change');
    } else if ((tr.position - expected).abs() > 2) {
      _sync('seek');
    }
  }

  void _sync(String reason, {bool full = false}) {
    if (_closed || reconnecting || !hosting) return;
    final tr = _transport();
    _signature = _sign(tr);
    _sentPosition = tr.position;
    _sentAt = _now;
    _send(
      tr.sync(
        reason: reason,
        previous: full ? null : _lastQueue,
        protocol: room.protocol,
      ),
    );
    _lastQueue = tr.queue;
  }

  Future<void> _execute(String command, Json payload) async {
    final queue = container.read(queueProvider.notifier);
    final player = container.read(playerProvider);
    switch (command) {
      case 'play':
        final items = rows(payload['queue']);
        if (items.isNotEmpty) {
          final index = (payload['index'] as int? ?? 0).clamp(
            0,
            items.length - 1,
          );
          queue.replace(
            Timeline(items.map(QueueEntry.received), index: index),
          );
          await player.load(container.read(queueProvider).current!.track);
        }
      case 'pause':
        await player.setPlaying(false);
      case 'resume':
        await player.setPlaying(true);
      case 'toggle':
        await ui.togglePlayPause();
      case 'next':
        await ui.nextTrack();
      case 'previous':
        await ui.previousTrack();
      case 'seek':
        final s = payload['seconds'];
        if (s is num) await player.seek(Duration(milliseconds: (s * 1000).round()));
      case 'selectQueue':
        await ui.selectQueueEntry('${payload['queueId']}');
      case 'queueSync':
        _applyGuestEdit(payload);
      case 'shuffle':
        if ((payload['value'] == true) != ui.shuffle) ui.toggleShuffle();
      case 'repeat':
        for (var i = 0; i < 3 && ui.repeatMode.name != payload['value']; i++) {
          ui.cycleRepeat();
        }
    }
  }

  /// The room already made this change to its own copy of the queue; this
  /// device's queue is the one that counts, so it follows and is sent back.
  void _applyGuestEdit(Json payload) {
    final shared = rows(object(room.state?['playback'])['queue']);
    if (_lastQueue != null) _lastQueue = shared;
    final op = payload['op'];
    final adds = op == 'enqueue' || op == 'playNext';
    final queue = container.read(queueProvider.notifier);
    try {
      queue.replace(
        container.read(queueProvider).edited({
          ...payload,
          'action': op,
          if (adds) 'tracks': payload['tracks'] ?? payload['queue'],
        }),
      );
    } on StateError {
      // Made on a queue that has changed since.
    } on FormatException {
      // Not a song this device can play.
    }
    _sync('change');
  }

  void setGuestControl(bool enabled) {
    if (hosting) _send(Room.guestControl(enabled));
  }

  // ---- Guest ----
  /// Sends a guest control to the host. Returns false when not allowed.
  bool relay(String command, Json payload) {
    if (hosting || reconnecting || !room.canControl) return false;
    _send(Room.command(command, payload));
    return true;
  }

  String _mirrored = '';
  Future<void> _mirror() async {
    final pb = object(room.state?['playback']);
    if (pb.isEmpty) return;
    final Transport remote;
    try {
      remote = Transport.fromPlayback(pb);
    } on FormatException {
      return;
    }
    final current = remote.timeline.current;
    final queue = container.read(queueProvider.notifier);
    final player = container.read(playerProvider);
    if (current == null) {
      // The host started with an empty queue: nothing plays here either.
      if (container.read(queueProvider).current == null) return;
      _mirrored = '';
      queue.replace(Timeline(const [], autoplay: false));
      return player.clear();
    }
    final at = Duration(
      milliseconds:
          (projectedPosition(pb, _now + room.offsetMs) * 1000).round(),
    );
    queue.replace(remote.timeline.update(autoplay: false));
    if (_mirrored != current.queueId || player.state.track?.id != current.track.id) {
      _mirrored = current.queueId;
      await player.load(current.track, at: at, play: remote.playing);
      return;
    }
    final local = player.state.position;
    if ((local - at).abs() > const Duration(seconds: 2)) await player.seek(at);
    final playing = player.state.phase == Phase.playing || player.state.playIntent;
    if (playing != remote.playing) await player.setPlaying(remote.playing);
  }

  // ---- Lifecycle ----
  Future<void> leave() async {
    if (_closed) return;
    if (hosting) _send(Room.end);
    await Future<void>.delayed(const Duration(milliseconds: 150));
    _finish();
  }

  void _finish({String? error, String rejoin = ''}) {
    if (_closed) return;
    _closed = true;
    _ping?.cancel();
    _heartbeat?.cancel();
    _playback?.close();
    _queue?.close();
    unawaited(_messages?.cancel());
    unawaited(socket.close());
    ui.setTogetherState(active: false, error: error, rejoin: rejoin);
    if (error != null) {
      ui.showToast(
        error,
        stays: Duration(seconds: rejoin.isEmpty ? 3 : 10),
        action: rejoin.isEmpty
            ? null
            : (
                label: t('Rejoin'),
                run: () => ui.joinTogetherSession(rejoin),
              ),
      );
    }
    onClosed();
  }
}
