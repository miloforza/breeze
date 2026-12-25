import 'dart:async';
import 'package:dbus/dbus.dart';
import '../src/playback.dart';
import '../ui/state/ui_controller.dart';
import 'app_menu.dart';

const _root = 'org.mpris.MediaPlayer2';
const _player = 'org.mpris.MediaPlayer2.Player';

/// Linux MPRIS (`org.mpris.MediaPlayer2.breeze`) over the session bus, so
/// KDE Plasma / GNOME media controls, lock screen and media keys drive Breeze.
class MprisBridge {
  final BreezeUiController ui;
  final DBusClient _client;
  late final _MprisObject _object = _MprisObject(this);
  Timer? _throttle;
  String _lastStatus = '', _lastTrack = '';
  Duration _lastPosition = Duration.zero;
  DateTime _lastTick = DateTime.now();

  MprisBridge(this.ui, {DBusClient? client})
    : _client = client ?? DBusClient.session();

  /// Registers on the session bus. Returns false if the bus is unavailable.
  Future<bool> start() async {
    try {
      final reply = await _client.requestName(
        '$_root.breeze',
        flags: {DBusRequestNameFlag.doNotQueue},
      );
      if (reply != DBusRequestNameReply.primaryOwner &&
          reply != DBusRequestNameReply.alreadyOwner) {
        return false;
      }
      await _client.registerObject(_object);
      ui.addListener(_changed);
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<void> close() async {
    ui.removeListener(_changed);
    _throttle?.cancel();
    await _client.close();
  }

  String get status => switch (ui.playback.phase) {
    Phase.playing => 'Playing',
    Phase.paused || Phase.ended => 'Paused',
    _ => ui.isPlaying ? 'Playing' : (ui.currentTrack == null ? 'Stopped' : 'Paused'),
  };

  String get trackPath {
    final id = ui.currentTrack?.id ?? '';
    if (id.isEmpty) return '/org/mpris/MediaPlayer2/TrackList/NoTrack';
    return '/org/breeze/track/${id.replaceAll(RegExp('[^A-Za-z0-9_]'), '_')}';
  }

  Map<String, DBusValue> get metadata {
    final t = ui.currentTrack;
    if (t == null) {
      return {'mpris:trackid': DBusObjectPath(trackPath)};
    }
    return {
      'mpris:trackid': DBusObjectPath(trackPath),
      'mpris:length': DBusInt64((t.duration * 1000000).round()),
      'xesam:title': DBusString(t.title),
      'xesam:artist': DBusArray.string([ui.nowArtist]),
      if (t.thumbnail.startsWith('https://'))
        'mpris:artUrl': DBusString(t.thumbnail),
      if (t.catalog?['album'] is Map)
        'xesam:album': DBusString('${(t.catalog!['album'] as Map)['title'] ?? ''}'),
    };
  }

  String get loop => switch (ui.repeatMode) {
    BreezeRepeatMode.off => 'None',
    BreezeRepeatMode.all => 'Playlist',
    BreezeRepeatMode.one => 'Track',
  };

  int get positionMicros => ui.playback.position.inMicroseconds;

  Map<String, DBusValue> get playerProperties => {
    'PlaybackStatus': DBusString(status),
    'LoopStatus': DBusString(loop),
    'Rate': DBusDouble(ui.playbackRate),
    'Shuffle': DBusBoolean(ui.shuffle),
    'Metadata': DBusDict.stringVariant(metadata),
    'Volume': DBusDouble(ui.volume),
    'Position': DBusInt64(positionMicros),
    'MinimumRate': const DBusDouble(0.5),
    'MaximumRate': const DBusDouble(3),
    'CanGoNext': const DBusBoolean(true),
    'CanGoPrevious': const DBusBoolean(true),
    'CanPlay': DBusBoolean(ui.currentTrack != null),
    'CanPause': const DBusBoolean(true),
    'CanSeek': DBusBoolean(!(ui.currentTrack?.live ?? true)),
    'CanControl': const DBusBoolean(true),
  };

  void _changed() {
    if (_throttle?.isActive ?? false) return;
    _throttle = Timer(const Duration(milliseconds: 250), _flush);
  }

  void _flush() {
    final s = status, track = trackPath;
    final pos = ui.playback.position;
    final now = DateTime.now();
    final expected = s == 'Playing'
        ? _lastPosition + now.difference(_lastTick) * ui.playbackRate
        : _lastPosition;
    final jumped = (pos - expected).abs() > const Duration(seconds: 2);
    _lastPosition = pos;
    _lastTick = now;
    final props = playerProperties..remove('Position');
    unawaited(_object.emitPropertiesChanged(_player, changedProperties: props));
    if (track == _lastTrack && jumped) {
      unawaited(
        _object.emitSignal(_player, 'Seeked', [DBusInt64(pos.inMicroseconds)]),
      );
    }
    _lastStatus = s;
    _lastTrack = track;
  }

  /// Last published status (exposed for diagnostics/tests).
  String get lastStatus => _lastStatus;

  Future<void> handle(String method, List<DBusValue> args) async {
    switch (method) {
      case 'Play':
        if (!ui.isPlaying) await ui.togglePlayPause();
      case 'Pause' || 'Stop':
        if (ui.isPlaying) await ui.togglePlayPause();
      case 'PlayPause':
        await ui.togglePlayPause();
      case 'Next':
        await ui.nextTrack();
      case 'Previous':
        await ui.previousTrack();
      case 'Seek':
        await ui.seekBy(Duration(microseconds: args.first.asInt64()));
      case 'SetPosition':
        if (args.first.asObjectPath().value == trackPath) {
          await ui.seekTo(Duration(microseconds: args[1].asInt64()));
        }
    }
  }

  void set(String name, DBusValue value) {
    switch (name) {
      case 'Volume':
        ui.setVolume(value.asDouble());
      case 'Rate':
        ui.setPlaybackRate(value.asDouble());
      case 'Shuffle':
        if (value.asBoolean() != ui.shuffle) ui.toggleShuffle();
      case 'LoopStatus':
        for (var i = 0; i < 3 && loop != value.asString(); i++) {
          ui.cycleRepeat();
        }
    }
  }
}

class _MprisObject extends DBusObject {
  final MprisBridge bridge;
  _MprisObject(this.bridge) : super(DBusObjectPath('/org/mpris/MediaPlayer2'));

  Map<String, DBusValue> get _rootProperties => {
    'CanQuit': const DBusBoolean(false),
    'CanRaise': const DBusBoolean(false),
    'HasTrackList': const DBusBoolean(false),
    'Identity': const DBusString('Breeze'),
    'DesktopEntry': const DBusString(desktopEntryId),
    'SupportedUriSchemes': DBusArray.string(const []),
    'SupportedMimeTypes': DBusArray.string(const []),
  };

  @override
  List<DBusIntrospectInterface> introspect() {
    DBusIntrospectProperty prop(
      String name,
      String sig, [
      DBusPropertyAccess access = DBusPropertyAccess.read,
    ]) => DBusIntrospectProperty(name, DBusSignature(sig), access: access);
    DBusIntrospectArgument arg(String sig, String name) => DBusIntrospectArgument(
      DBusSignature(sig),
      DBusArgumentDirection.in_,
      name: name,
    );
    return [
      DBusIntrospectInterface(
        _root,
        methods: [DBusIntrospectMethod('Raise'), DBusIntrospectMethod('Quit')],
        properties: [
          prop('CanQuit', 'b'),
          prop('CanRaise', 'b'),
          prop('HasTrackList', 'b'),
          prop('Identity', 's'),
          prop('DesktopEntry', 's'),
          prop('SupportedUriSchemes', 'as'),
          prop('SupportedMimeTypes', 'as'),
        ],
      ),
      DBusIntrospectInterface(
        _player,
        methods: [
          for (final m in ['Next', 'Previous', 'Pause', 'PlayPause', 'Stop', 'Play'])
            DBusIntrospectMethod(m),
          DBusIntrospectMethod('Seek', args: [arg('x', 'Offset')]),
          DBusIntrospectMethod(
            'SetPosition',
            args: [arg('o', 'TrackId'), arg('x', 'Position')],
          ),
          DBusIntrospectMethod('OpenUri', args: [arg('s', 'Uri')]),
        ],
        signals: [
          DBusIntrospectSignal(
            'Seeked',
            args: [
              DBusIntrospectArgument(
                DBusSignature('x'),
                DBusArgumentDirection.out,
                name: 'Position',
              ),
            ],
          ),
        ],
        properties: [
          prop('PlaybackStatus', 's'),
          prop('LoopStatus', 's', DBusPropertyAccess.readwrite),
          prop('Rate', 'd', DBusPropertyAccess.readwrite),
          prop('Shuffle', 'b', DBusPropertyAccess.readwrite),
          prop('Metadata', 'a{sv}'),
          prop('Volume', 'd', DBusPropertyAccess.readwrite),
          prop('Position', 'x'),
          prop('MinimumRate', 'd'),
          prop('MaximumRate', 'd'),
          prop('CanGoNext', 'b'),
          prop('CanGoPrevious', 'b'),
          prop('CanPlay', 'b'),
          prop('CanPause', 'b'),
          prop('CanSeek', 'b'),
          prop('CanControl', 'b'),
        ],
      ),
    ];
  }

  @override
  Future<DBusMethodResponse> handleMethodCall(DBusMethodCall call) async {
    if (call.interface == _root) {
      return DBusMethodSuccessResponse();
    }
    if (call.interface != _player) {
      return DBusMethodErrorResponse.unknownInterface();
    }
    if (call.name == 'OpenUri') return DBusMethodErrorResponse.notSupported();
    await bridge.handle(call.name, call.values);
    return DBusMethodSuccessResponse();
  }

  @override
  Future<DBusMethodResponse> getProperty(String interface, String name) async {
    final props = interface == _root
        ? _rootProperties
        : interface == _player
        ? bridge.playerProperties
        : const <String, DBusValue>{};
    final value = props[name];
    return value == null
        ? DBusMethodErrorResponse.unknownProperty()
        : DBusGetPropertyResponse(value);
  }

  @override
  Future<DBusMethodResponse> getAllProperties(String interface) async =>
      DBusGetAllPropertiesResponse(
        interface == _root
            ? _rootProperties
            : interface == _player
            ? bridge.playerProperties
            : const {},
      );

  @override
  Future<DBusMethodResponse> setProperty(
    String interface,
    String name,
    DBusValue value,
  ) async {
    if (interface != _player) return DBusMethodErrorResponse.unknownProperty();
    bridge.set(name, value);
    return DBusMethodSuccessResponse();
  }
}
