import 'dart:async';
import 'dart:convert';
import 'dart:ffi' hide Size;
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';
import 'package:ffi/ffi.dart';
import '../src/catalog.dart' show largeArt;
import '../src/json.dart';
import '../src/playback.dart';

/// One open connection to a Discord app on this computer.
abstract interface class DiscordLink {
  Stream<List<int>> get input;
  Future<void> send(List<int> bytes);
  Future<void> close();
}

typedef DiscordDial = Future<DiscordLink?> Function();

/// A message on Discord's local socket: opcode, length, JSON.
Uint8List discordFrame(int opcode, Json payload) {
  final body = utf8.encode(jsonEncode(payload));
  final head = ByteData(8)
    ..setUint32(0, opcode, Endian.little)
    ..setUint32(4, body.length, Endian.little);
  return Uint8List.fromList([...head.buffer.asUint8List(), ...body]);
}

/// Splits what arrives into messages, whatever pieces it arrives in.
class DiscordReader {
  final _pending = BytesBuilder();
  List<(int, Json)> add(List<int> chunk) {
    _pending.add(chunk);
    final out = <(int, Json)>[];
    var bytes = _pending.takeBytes();
    while (bytes.length >= 8) {
      final head = ByteData.sublistView(bytes, 0, 8);
      final length = head.getUint32(4, Endian.little);
      if (length > 1 << 20) throw const FormatException('Oversized message');
      if (bytes.length < 8 + length) break;
      try {
        out.add((
          head.getUint32(0, Endian.little),
          decodeObject(utf8.decode(Uint8List.sublistView(bytes, 8, 8 + length))),
        ));
      } on FormatException {
        // Not for us; the next message still is.
      }
      bytes = Uint8List.sublistView(bytes, 8 + length);
    }
    _pending.add(bytes);
    return out;
  }
}

/// Shows the playing song on the listener's Discord profile, straight over
/// Discord's own local socket. Everything here fails silently: Discord may
/// not run, not answer or quit at any moment.
class DiscordPresence {
  /// Breeze's application in the Discord developer portal. Its name is what
  /// Discord shows after "Listening to". Public, not a secret.
  static const defaultClientId = '1585633468505784362';

  final String clientId;
  final DiscordDial dial;
  final Duration retry;

  /// Discord accepts five changes in twenty seconds.
  final Duration spacing;
  final int Function() _now;

  DiscordLink? _link;
  StreamSubscription<List<int>>? _input;
  Timer? _again, _later;
  Json? _wanted;
  String _shown = '';
  int _sentAt = 0;
  bool _enabled = false, _ready = false, _dialing = false;

  DiscordPresence({
    this.clientId = defaultClientId,
    this.dial = dialDiscord,
    this.retry = const Duration(seconds: 20),
    this.spacing = const Duration(seconds: 4),
    int Function()? now,
  }) : _now = now ?? (() => DateTime.now().millisecondsSinceEpoch);

  bool get enabled => _enabled;

  bool get connected => _ready;

  /// The profile card for a song. Null clears it: nothing is playing.
  static Json? activity(PlaybackState state, int now) {
    final track = state.track;
    if (track == null || !state.playIntent || state.phase == Phase.failed) {
      return null;
    }
    String fit(String text) {
      final clean = clip(text.trim(), 128);
      // Discord refuses texts of a single character.
      return clean.length < 2 ? clean.padRight(2, '\u2800') : clean;
    }

    final art = largeArt(track.thumbnail);
    final album = '${object(track.catalog?['album'])['title'] ?? ''}'.trim();
    final length = state.duration > Duration.zero
        ? state.duration.inMilliseconds
        : (track.duration * 1000).round();
    final flowing = state.phase == Phase.playing;
    final start = now - state.position.inMilliseconds;
    return {
      'type': 2, // Listening
      'details': fit(track.title),
      'state': fit(state.liveTitle.isEmpty ? track.artist : state.liveTitle),
      if (flowing)
        'timestamps': {'start': start, if (length > 0) 'end': start + length},
      'assets': {
        if (art.startsWith('https://') && art.length <= 256) 'large_image': art,
        if (album.isNotEmpty) 'large_text': fit(album),
      },
      'instance': false,
    };
  }

  void setEnabled(bool value) {
    if (value == _enabled) return;
    _enabled = value;
    if (value) {
      unawaited(_connect());
    } else {
      unawaited(_disconnect(clear: true));
    }
  }

  /// Called on every playback change; only real differences are sent.
  void update(PlaybackState state) {
    if (!_enabled) return;
    if (state.phase == Phase.resolving ||
        state.phase == Phase.preparing ||
        state.phase == Phase.buffering ||
        state.phase == Phase.recovering) {
      // Between songs, or a hiccup: the card stays until sound flows.
      if (state.playIntent) return;
    }
    _wanted = activity(state, _now());
    _push();
  }

  /// Equal cards, allowing for the start time moving a little.
  static String _key(Json? card) {
    if (card == null) return 'none';
    final start = integer(object(card['timestamps'])['start']);
    return jsonEncode({...card, 'timestamps': (start / 3000).round()});
  }

  void _push() {
    if (!_ready) return;
    final key = _key(_wanted);
    if (key == _shown) return _later?.cancel();
    final wait = spacing.inMilliseconds - (_now() - _sentAt);
    // Clearing never waits: a paused song must not look like it plays.
    if (wait > 0 && _wanted != null) {
      _later?.cancel();
      _later = Timer(Duration(milliseconds: wait), _push);
      return;
    }
    _later?.cancel();
    _shown = key;
    _sentAt = _now();
    unawaited(_send(1, _command(_wanted)));
  }

  Json _command(Json? card) => {
    'cmd': 'SET_ACTIVITY',
    'args': {'pid': pid, 'activity': ?card},
    'nonce': '${_now()}-${Random().nextInt(1 << 32)}',
  };

  Future<void> _send(int opcode, Json payload) async {
    try {
      await _link?.send(discordFrame(opcode, payload));
    } catch (_) {
      _lost();
    }
  }

  Future<void> _connect() async {
    _again?.cancel();
    if (!_enabled || _dialing || _link != null) return;
    _dialing = true;
    try {
      final link = await dial();
      if (link == null) return _tryLater();
      if (!_enabled) return unawaited(link.close().catchError((Object _) {}));
      _link = link;
      final reader = DiscordReader();
      _input = link.input.listen(
        (chunk) {
          try {
            reader.add(chunk).forEach(_received);
          } catch (_) {
            _lost();
          }
        },
        onError: (Object _) => _lost(),
        onDone: _lost,
      );
      await _send(0, {'v': 1, 'client_id': clientId});
    } catch (_) {
      _lost();
    } finally {
      _dialing = false;
    }
  }

  void _received((int, Json) message) {
    final (opcode, body) = message;
    if (opcode == 3) {
      unawaited(_send(4, body)); // Ping
    } else if (opcode == 2) {
      _lost(); // Discord says goodbye.
    } else if (body['evt'] == 'READY') {
      _ready = true;
      _shown = _key(null);
      _sentAt = 0;
      _push();
    }
  }

  void _lost() {
    if (_link == null) return;
    unawaited(_disconnect());
    _tryLater();
  }

  void _tryLater() {
    _again?.cancel();
    if (_enabled) _again = Timer(retry, () => unawaited(_connect()));
  }

  Future<void> _disconnect({bool clear = false}) async {
    _again?.cancel();
    _later?.cancel();
    final link = _link, input = _input, ready = _ready;
    _link = null;
    _input = null;
    _ready = false;
    if (link == null) return;
    // A connection that hangs must not keep anything waiting.
    Future<void> brief(Future<void> work) => work
        .timeout(const Duration(milliseconds: 300))
        .catchError((Object _) {});
    if (clear && ready) await brief(link.send(discordFrame(1, _command(null))));
    if (input != null) await brief(input.cancel());
    await brief(link.close());
  }

  /// Clears the card and hangs up. Never takes longer than a second.
  Future<void> close() async {
    _enabled = false;
    await _disconnect(clear: true);
  }
}

/// Where a Discord app may listen, most likely first. Flatpak and Snap apps
/// keep their sockets in folders of their own.
List<String> discordSocketPaths(Map<String, String> env) {
  final bases = <String>{
    for (final name in const ['XDG_RUNTIME_DIR', 'TMPDIR', 'TMP', 'TEMP'])
      if ((env[name] ?? '').isNotEmpty)
        env[name]!.replaceFirst(RegExp(r'/+$'), ''),
    '/tmp',
  };
  return [
    for (final base in bases)
      for (final app in const [
        '',
        '/app/com.discordapp.Discord',
        '/.flatpak/com.discordapp.Discord/xdg-run',
        '/.flatpak/dev.vencord.Vesktop/xdg-run',
        '/snap.discord',
      ])
        for (var i = 0; i < 10; i++) '$base$app/discord-ipc-$i',
  ];
}

/// Connects to the first Discord that answers, or null when none runs.
Future<DiscordLink?> dialDiscord() async {
  if (Platform.isWindows) {
    for (var i = 0; i < 10; i++) {
      final link = _PipeLink.open('\\\\.\\pipe\\discord-ipc-$i');
      if (link != null) return link;
    }
    return null;
  }
  if (!Platform.isLinux) return null;
  for (final path in discordSocketPaths(Platform.environment)) {
    if (FileSystemEntity.typeSync(path) != FileSystemEntityType.unixDomainSock) {
      continue;
    }
    try {
      return _SocketLink(
        await Socket.connect(
          InternetAddress(path, type: InternetAddressType.unix),
          0,
          timeout: const Duration(seconds: 2),
        ),
      );
    } catch (_) {
      // Left behind by a Discord that has quit.
    }
  }
  return null;
}

class _SocketLink implements DiscordLink {
  final Socket _socket;
  _SocketLink(this._socket) {
    // Write errors also arrive here; the input stream reports the loss.
    unawaited(_socket.done.then((_) {}, onError: (Object _) {}));
  }
  @override
  Stream<List<int>> get input => _socket;
  @override
  Future<void> send(List<int> bytes) {
    _socket.add(bytes);
    return _socket.flush();
  }

  @override
  Future<void> close() async => _socket.destroy();
}

typedef _CreateFileC =
    IntPtr Function(
      Pointer<Utf16>, Uint32, Uint32, Pointer<Void>, Uint32, Uint32, IntPtr, //
    );
typedef _CreateFile =
    int Function(Pointer<Utf16>, int, int, Pointer<Void>, int, int, int);
typedef _TransferC =
    Int32 Function(IntPtr, Pointer<Uint8>, Uint32, Pointer<Uint32>, Pointer<Void>);
typedef _Transfer =
    int Function(int, Pointer<Uint8>, int, Pointer<Uint32>, Pointer<Void>);
typedef _PeekC =
    Int32 Function(
      IntPtr, Pointer<Void>, Uint32, Pointer<Uint32>, Pointer<Uint32>, Pointer<Uint32>, //
    );
typedef _Peek =
    int Function(
      int, Pointer<Void>, int, Pointer<Uint32>, Pointer<Uint32>, Pointer<Uint32>, //
    );

/// A Windows named pipe, through the functions Windows itself provides. It is
/// only read when something has arrived, so it can never hang.
class _PipeLink implements DiscordLink {
  static final _kernel = DynamicLibrary.open('kernel32.dll');
  static final _open = _kernel.lookupFunction<_CreateFileC, _CreateFile>(
    'CreateFileW',
  );
  static final _write = _kernel.lookupFunction<_TransferC, _Transfer>(
    'WriteFile',
  );
  static final _read = _kernel.lookupFunction<_TransferC, _Transfer>(
    'ReadFile',
  );
  static final _peek = _kernel.lookupFunction<_PeekC, _Peek>('PeekNamedPipe');
  static final _shut = _kernel
      .lookupFunction<Int32 Function(IntPtr), int Function(int)>('CloseHandle');

  final int _handle;
  final _input = StreamController<List<int>>();
  late final Timer _poll;
  bool _closed = false;
  _PipeLink._(this._handle) {
    _poll = Timer.periodic(const Duration(milliseconds: 250), (_) => _look());
  }

  static _PipeLink? open(String name) => using((memory) {
    const readWrite = 0xC0000000, openExisting = 3;
    final handle = _open(
      name.toNativeUtf16(allocator: memory),
      readWrite,
      0,
      nullptr,
      openExisting,
      0,
      0,
    );
    return handle == -1 || handle == 0 ? null : _PipeLink._(handle);
  });

  void _look() {
    if (_closed) return;
    using((memory) {
      final count = memory<Uint32>();
      if (_peek(_handle, nullptr, 0, nullptr, count, nullptr) == 0) {
        _poll.cancel();
        unawaited(_input.close()); // Discord hung up.
        return;
      }
      final waiting = min(count.value, 1 << 16);
      if (waiting == 0) return;
      final buffer = memory<Uint8>(waiting);
      if (_read(_handle, buffer, waiting, count, nullptr) == 0) return;
      _input.add(Uint8List.fromList(buffer.asTypedList(count.value)));
    });
  }

  @override
  Stream<List<int>> get input => _input.stream;

  @override
  Future<void> send(List<int> bytes) async {
    if (_closed) return;
    using((memory) {
      final buffer = memory<Uint8>(bytes.length), count = memory<Uint32>();
      buffer.asTypedList(bytes.length).setAll(0, bytes);
      if (_write(_handle, buffer, bytes.length, count, nullptr) == 0) {
        throw const FileSystemException('Discord hung up');
      }
    });
  }

  @override
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    _poll.cancel();
    _shut(_handle);
    if (!_input.isClosed) unawaited(_input.close());
  }
}
