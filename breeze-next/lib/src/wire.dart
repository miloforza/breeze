import 'dart:convert';
import 'dart:math';
import 'package:web_socket_channel/io.dart';
import 'package:web_socket_channel/web_socket_channel.dart';
import 'json.dart';
import 'queue.dart';

Uri cloudBase(String value) {
  final u = Uri.parse(value.trim());
  if (u.host.isEmpty ||
      u.hasFragment ||
      u.hasQuery ||
      u.userInfo.isNotEmpty ||
      u.scheme != 'https' &&
          !(u.scheme == 'http' && ['localhost', '127.0.0.1'].contains(u.host)))
    throw const FormatException('Invalid cloud base');
  return Uri.parse(u.origin);
}

String roomCode(String input) {
  var code = input.trim();
  if (code.length > 1024) throw const FormatException('Invalid invite');
  if (code.contains('://')) {
    final u = Uri.parse(code);
    if (const ['breeze', 'breeze-beta'].contains(u.scheme) &&
        u.host == 'together') {
      code = u.path.replaceAll('/', '');
      if (code.isEmpty) code = u.queryParameters['code'] ?? '';
    } else if (u.scheme == 'https' && u.path.startsWith('/together/')) {
      code = u.path.substring(10);
    } else {
      throw const FormatException('Invalid invite');
    }
  }
  code = code.toUpperCase().replaceAll(RegExp('[^A-Z0-9]'), '');
  if (!RegExp(r'^[ABCDEFGHJKLMNPQRSTUVWXYZ23456789]{6}$').hasMatch(code))
    throw const FormatException('Invalid session code');
  return code;
}

/// The eight-character code from an account invite: typed, or taken from a
/// `/i#CODE` or `breeze://invite?code=CODE` link.
String inviteCode(String input) {
  final link = RegExp(r'(?:/i/?#|[?&]code=)([A-Za-z0-9-]+)').firstMatch(input);
  final code = (link?.group(1) ?? input).toUpperCase().replaceAll(
    RegExp('[^A-Z0-9]'),
    '',
  );
  if (!RegExp(r'^[2-9A-HJ-NP-Z]{8}$').hasMatch(code)) {
    throw const FormatException('Not a Breeze invite');
  }
  return '${code.substring(0, 4)}-${code.substring(4)}';
}

/// The 6-character code inside a sign-in QR (`breeze://tv-auth?code=…` or
/// `https://…/activate?code=…`) or typed by hand.
String pairingCode(String input) {
  var code = input.trim();
  if (code.length > 1024) throw const FormatException('Invalid sign-in code');
  if (code.contains('://')) {
    final u = Uri.parse(code);
    final tv = u.scheme == 'breeze' && u.host == 'tv-auth';
    if (!tv && !(u.scheme == 'https' && u.path == '/activate')) {
      throw const FormatException('Invalid sign-in code');
    }
    code = u.queryParameters['code'] ?? '';
  }
  code = code.toUpperCase().replaceAll(RegExp('[^A-Z0-9]'), '');
  if (!RegExp(r'^[A-Z0-9]{6}$').hasMatch(code)) {
    throw const FormatException('Invalid sign-in code');
  }
  return code;
}

/// A sign-in code as every screen shows it, so two devices can be compared.
String spacedCode(String code) =>
    code.length == 6 ? '${code.substring(0, 3)}-${code.substring(3)}' : code;

Uri roomUri(
  String base,
  String code, {
  required String memberId,
  required String name,
  required String platform,
  bool host = false,
}) {
  final u = cloudBase(base);
  return u.replace(
    scheme: u.scheme == 'https' ? 'wss' : 'ws',
    path: '/v1/together/rooms/${roomCode(code)}/ws',
    queryParameters: {
      'protocol': '2',
      'memberId': memberId,
      'name': name,
      'platform': platform,
      'host': host ? '1' : '0',
    },
  );
}

/// One socket per connection. A replacement has its own stream and sink.
class SocketSession {
  final WebSocketChannel _channel;
  SocketSession(this._channel);
  static Future<SocketSession> connect(
    Uri uri, {
    Map<String, String>? headers,
  }) async {
    if (!['ws', 'wss'].contains(uri.scheme) || uri.host.isEmpty)
      throw const FormatException('Invalid relay URL');
    final channel = IOWebSocketChannel.connect(
      uri,
      headers: headers,
      pingInterval: const Duration(seconds: 20),
      connectTimeout: const Duration(seconds: 15),
    );
    await channel.ready;
    return SocketSession(channel);
  }

  // Not `async*`: cancelling one waits for the next message, which could hang
  // signing out.
  Stream<Json> get messages => _channel.stream.expand((raw) {
    try {
      return [if (raw is String) decodeMessage(raw)];
    } on FormatException {
      onPlain?.call('$raw');
      return const [];
    }
  });

  /// Told about text that is no message, such as `pong`.
  void Function(String text)? onPlain;

  int? get closeCode => _channel.closeCode;
  void sendPlain(String text) => _channel.sink.add(text);
  void send(Json data) => _channel.sink.add(jsonEncode(data));
  Future<void> close() async {
    // The answer never comes once nobody listens to [messages] any more, or
    // when the server is gone, so do not wait for it for long.
    await _channel.sink
        .close(1000, 'Client disconnected')
        .timeout(const Duration(seconds: 1), onTimeout: () {});
  }
}

Json decodeMessage(String text) {
  final data = decodeObject(text);
  if (data['type'] is! String)
    throw const FormatException('Missing message type');
  return data;
}

Json? queueEdit(List<Json> before, List<Json> after) {
  int start = 0, end = 0;
  while (start < min(before.length, after.length) &&
      same(before[start], after[start])) {
    start++;
  }
  if (start == before.length && start == after.length) return null;
  while (end < min(before.length, after.length) - start &&
      same(before[before.length - end - 1], after[after.length - end - 1])) {
    end++;
  }
  return {
    'at': start,
    'remove': [
      for (final t in before.sublist(start, before.length - end)) t['queueId'],
    ],
    'items': after.sublist(start, after.length - end),
    'beforeId': end == 0 ? null : before[before.length - end]['queueId'],
  };
}

List<Json>? applyQueueEdit(List<Json> queue, Json edit) {
  final at = edit['at'], remove = edit['remove'], items = edit['items'];
  if (at is! int ||
      remove is! List ||
      items is! List ||
      at < 0 ||
      at + remove.length > queue.length ||
      items.any((e) => e is! Json) ||
      !edit.containsKey('beforeId'))
    return null;
  for (var i = 0; i < remove.length; i++) {
    if (remove[i] != queue[at + i]['queueId']) return null;
  }
  final stop = at + remove.length;
  if ((stop == queue.length ? null : queue[stop]['queueId']) !=
      edit['beforeId'])
    return null;
  return [...queue.take(at), ...items.cast<Json>(), ...queue.skip(stop)];
}

num projectedPosition(Json pb, num serverNow) {
  final stamp = integer(pb['updatedAtServerMs']);
  final elapsed = pb['playing'] == true && pb['loading'] != true && stamp > 0
      ? max(0, serverNow - stamp) / 1000
      : 0;
  return max(0, num.tryParse('${pb['positionSec']}') ?? 0) + elapsed;
}

/// The reactions a room passes on.
const roomEmojis = ['🔥', '❤️', '👏', '🎵', '🙌', '😂'];

class Room {
  final String code, memberId;
  Json? state;
  bool recovering = false;
  int protocol = 1;
  final _commands = <String>{};
  bool acceptCommand(Json frame) {
    if (!host || frame['type'] != 'command') return false;
    final id = frame['commandId'];
    if (id is! String || id.isEmpty) return true;
    if (!_commands.add(id)) return false;
    if (_commands.length > 256) _commands.remove(_commands.first);
    return true;
  }

  double offsetMs = 0, _best = double.infinity;
  Room(String code, this.memberId) : code = roomCode(code);
  bool get host => state?['hostId'] == memberId;

  /// The host started it empty, so what plays in it teaches nothing about
  /// anyone. Servers and apps that do not know this leave it out.
  static bool startedFresh(Json said) =>
      said['fresh'] == true || object(said['playback'])['fresh'] == true;
  bool get canControl => host || state?['guestsCanControl'] == true;

  /// A non-null result is the reply to send. Other frames remain available
  /// to the caller for commands, activities and reactions.
  Json? receive(Json msg, int now) {
    final type = msg['type'];
    if (type == 'pong') {
      final sent = integer(msg['clientSentAt']), rtt = max(0, now - sent);
      if (rtt <= _best * 1.5 + 40) {
        offsetMs = integer(msg['serverTimeMs']) - sent - rtt / 2;
        _best = min(_best, rtt.toDouble());
      }
      return null;
    }
    if (type == 'ended' || type == 'kicked') {
      state = null;
      recovering = false;
      return null;
    }
    if (!['welcome', 'snapshot', 'state', 'delta'].contains(type) ||
        state == null && type != 'welcome')
      return null;
    var next = object(msg['state']);
    final rev = msg['rev'] ?? next['rev'];
    final prev = state;
    if (prev != null &&
        rev is int &&
        prev['rev'] is int &&
        (rev < (prev['rev'] as int) ||
            rev == prev['rev'] && type != 'snapshot'))
      return null;
    if (type == 'delta' && prev != null) {
      if (recovering) return null;
      final changes = {...object(msg['changes'])},
          edit = changes.remove('queueEdit'),
          playback = changes.remove('playback');
      final old = object(prev['playback']), queue = rows(old['queue']);
      final updated = edit == null
          ? queue
          : applyQueueEdit(queue, object(edit));
      if (msg['base'] != prev['rev'] || updated == null) {
        recovering = true;
        return {'type': 'recover'};
      }
      next = {
        ...prev,
        ...changes,
        'rev': rev,
        'playback': {...object(playback ?? old), 'queue': updated},
      };
    }
    if (next['code'] != code ||
        type == 'welcome' &&
            !rows(next['participants']).any((p) => p['id'] == memberId))
      return null;
    if (type == 'welcome') protocol = msg['protocol'] == 2 ? 2 : 1;
    if (type == 'welcome' || type == 'snapshot') {
      recovering = false;
      if (msg['serverTimeMs'] is num)
        offsetMs = (integer(msg['serverTimeMs']) - now).toDouble();
    }
    state = copy(next);
    return null;
  }

  static Json command(String command, [Json payload = const {}]) => {
    'type': 'command',
    'command': command,
    'payload': payload,
  };
  static Json queue(String op, Json payload) => {
    'type': 'queue',
    'op': op,
    ...payload,
  };
  static Json ping(int now) => {'type': 'ping', 'clientSentAt': now};
  static Json react(String emoji) => {'type': 'react', 'emoji': emoji};
  static Json rename(String name) => {'type': 'rename', 'displayName': name};
  static Json kick(String member) => {'type': 'kick', 'targetId': member};
  static Json guestControl(bool enabled) => {
    'type': 'setGuestControl',
    'guestsCanControl': enabled,
  };
  static const end = {'type': 'end'};
}

class Transport {
  final Timeline timeline;
  final bool playing, loading, shuffle, autoplay;
  final String repeat;
  final num position, duration, volume;
  final int revision;
  const Transport(
    this.timeline, {
    this.playing = false,
    this.loading = false,
    this.position = 0,
    this.duration = 0,
    this.shuffle = false,
    this.repeat = 'off',
    this.volume = .7,
    this.autoplay = true,
    this.revision = 0,
  });

  /// Read the playback portion of a Together snapshot, relay state or transfer.
  factory Transport.fromPlayback(Json data) {
    final items = rows(data['queue']);
    final track = object(data['track']);
    if (items.isEmpty && track.isNotEmpty) items.add(track);
    final index =
        data['queueIndex'] as int? ??
        (track.isEmpty
            ? -1
            : items.indexWhere(
                (e) => track['queueId'] != null
                    ? e['queueId'] == track['queueId']
                    : e['id'] == track['id'],
              ));
    if (index < -1 || index >= items.length)
      throw const FormatException('Invalid queue index');
    final timeline = Timeline(items.map(QueueEntry.received), index: index);
    if (track.isNotEmpty &&
        (timeline.current?.track.id != track['id'] ||
            track['queueId'] != null &&
                timeline.current?.queueId != track['queueId']))
      throw const FormatException('Mismatched current occurrence');
    return Transport(
      timeline,
      playing: data['playing'] == true,
      loading: data['loading'] == true,
      position: (data['positionSec'] ?? data['currentTime'] ?? 0) as num,
      duration:
          data['duration'] as num? ?? timeline.current?.track.duration ?? 0,
      volume: data['volume'] as num? ?? .7,
      shuffle: data['shuffle'] == true,
      repeat: data['repeat'] as String? ?? 'off',
      autoplay: data['autoplay'] != false,
      revision: integer(data['queueRevision']),
    );
  }
  Json get common => {
    'track': timeline.current?.toJson(),
    'shuffle': shuffle,
    'repeat': repeat,
  };
  List<Json> get queue => timeline.entries.map((e) => e.toJson()).toList();
  Json sync({String? reason, List<Json>? previous, int protocol = 2}) {
    final full = previous == null || protocol != 2;
    final edit = full ? null : queueEdit(previous, queue);
    return {
      'type': 'sync',
      if (reason != null) 'reason': reason,
      'playback': {
        ...common,
        'queueIndex': timeline.index,
        'playing': playing,
        'loading': loading,
        'positionSec': position,
        if (full) 'queue': queue,
      },
      if (edit != null) 'queueEdit': edit,
    };
  }

  Json get _window {
    final list = queue;
    final index = list.length <= 100 ? timeline.index : max(timeline.index, 0);
    final start = (index - 20).clamp(0, max(0, list.length - 100)).toInt();
    return {
      'queue': list.skip(start).take(100).toList(),
      'queueIndex': index - start,
    };
  }

  Json presence(int now, {bool includeQueue = true}) => {
    'type': 'state',
    'active': playing || loading,
    'playback': {
      ...common,
      'playing': playing,
      'loading': loading,
      'currentTime': position,
      'duration': duration,
      'volume': volume,
      'autoplay': autoplay,
      'queueRevision': revision,
      'queueCount': timeline.entries.length,
      if (includeQueue) ..._window,
      'updatedAt': now,
    },
  };
  Json transfer(String target) => {
    'type': 'transfer',
    'targetDeviceId': target,
    'playback': {
      ...common,
      ..._window,
      'currentTime': position,
      'duration': duration > 0
          ? duration
          : timeline.current?.track.duration ?? 0,
      'playing': true,
    },
  };
  static Json remote(
    String target,
    String command, [
    Json payload = const {},
  ]) => {
    'type': 'command',
    'targetDeviceId': target,
    'command': command,
    'payload': payload,
  };
}

sealed class RelayEvent {
  const RelayEvent();
  factory RelayEvent.decode(String raw) {
    final msg = decodeMessage(raw);
    return switch (msg['type']) {
      'devices' => Devices(msg),
      'command' when msg['command'] is String => RemoteCommand(
        msg['command'] as String,
        object(msg['payload']),
      ),
      'transfer' when msg['playback'] is Json => Transfer(
        Transport.fromPlayback(object(msg['playback'])),
      ),
      'yield' when msg['toDeviceId'] is String => YieldTo(
        msg['toDeviceId'] as String,
        msg['toDeviceName'] as String? ?? '',
      ),
      _ => throw const FormatException('Invalid device message'),
    };
  }
}

final class Devices extends RelayEvent {
  final Json data;
  const Devices(this.data);
}

final class RemoteCommand extends RelayEvent {
  final String command;
  final Json payload;
  const RemoteCommand(this.command, this.payload);
}

final class Transfer extends RelayEvent {
  final Transport playback;
  const Transfer(this.playback);
}

final class YieldTo extends RelayEvent {
  final String id, name;
  const YieldTo(this.id, this.name);
}

class DeviceRoster {
  String activeDeviceId = '';
  List<Json> devices = [];
  num? position(String id, int now) {
    final device = devices.where((d) => d['deviceId'] == id).firstOrNull;
    final pb = object(device?['playback']);
    if (pb.isEmpty) return null;
    final start = max(0, pb['currentTime'] as num? ?? 0);
    if (pb['playing'] != true || pb['loading'] == true) return start;
    final length =
        pb['duration'] as num? ?? object(pb['track'])['duration'] as num? ?? 0;
    final time = start + max(0, now - integer(pb['receivedAt'])) / 1000;
    return length > 0 ? min(length, time) : time;
  }

  void receive(Json data, int now) {
    if (data['type'] != 'devices') return;
    final previous = {
      for (final d in devices) d['deviceId']: object(d['playback']),
    };
    activeDeviceId = (data['activeDeviceId'] ?? '').toString();
    devices = rows(data['devices']).map((d) {
      if (d['playback'] == null) return d;
      final pb = {...object(d['playback'])},
          old = previous[d['deviceId']] ?? {};
      pb['receivedAt'] = old['updatedAt'] == pb['updatedAt']
          ? old['receivedAt'] ?? now
          : now;
      if (rows(pb['queue']).isEmpty &&
          rows(old['queue']).isNotEmpty &&
          (pb['queueRevision'] == old['queueRevision'] ||
              integer(pb['queueCount']) > 0 &&
                  object(old['track'])['id'] == object(pb['track'])['id'])) {
        pb['queue'] = old['queue'];
        if (pb['queueIndex'] == null || integer(pb['queueIndex']) < 0)
          pb['queueIndex'] = old['queueIndex'];
      }
      return {...d, 'playback': pb};
    }).toList();
  }
}
