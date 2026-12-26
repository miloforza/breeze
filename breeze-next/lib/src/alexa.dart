import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'package:dio/dio.dart' show CancelToken;
import 'package:flutter/foundation.dart';
import 'alexa_taste.dart';
import 'catalog.dart';
import 'json.dart';
import 'models.dart';
import 'platform.dart';
import 'playback.dart' show NotPlayable;
import 'search.dart';
import 'wire.dart';

/// Where the Alexa skill lives (see `alexa/` in the repository). Empty in every
/// release: only a build made to try it names one.
const alexaAddress = String.fromEnvironment('BREEZE_ALEXA');

/// A song an Echo can play, and what follows it when more was asked for than
/// one song.
class AlexaSong {
  final Track track;
  final Uri url;
  final List<Track> next;

  /// The artist or genre asked for, or empty for a song.
  final String mix;
  const AlexaSong(this.track, this.url, {this.next = const [], this.mix = ''});
  AlexaSong named(String mix) => AlexaSong(track, url, next: next, mix: mix);
}

/// Genres and moods as people in Brazil say them, without accents. Said alone
/// they mean a mix, although a song of nearly every name exists.
final _genre = RegExp(
  r'^(musicas? )?(romanticas?|sertanej[ao]s?( raiz| universitari[ao]s?)?|'
  r'modao|pagode|pagodao|pagode (anos 90|antigo|baiano|das antigas)|samba( raiz| enredo| antigo| rock)?|'
  r'forro( antigo| pe de serra| das antigas)?|piseiro|arrocha|brega|tecnobrega|axe( antigo)?|frevo|baiao|'
  r'mpb|bossa nova|choro|chorinho|gospel|gospel antig[ao]|louvor(es)?|evangelicas?|catolicas?|'
  r'funk|rap|trap|hip hop|pop|rock( nacional| antigo| internacional)?|reggae|reggaeton|jazz|blues|soul|'
  r'disco|eletronicas?|dance|classicas?|instrumental|bolero|boleros|natalinas?|(de )?natal|lentas?|'
  r'caipiras?|gauchas?|internacional|internacionais|antigas?|das antigas|flashback|animadas?|calmas?|relaxantes?|'
  r'(d?os )?anos (50|60|70|80|90|2000)|(para|pra|de) (dormir|relaxar|estudar|dancar|churrasco|faxina|limpar a casa|'
  r'cozinhar|trabalhar|orar|acordar|namorar|viajar|festa))$',
);
final _lead = RegExp(
  r'^(umas?|uns|um|algumas?|alguns|algum) ((musicas?|cancao|cancoes) )?(de |do |da )?|'
  r'^(musicas?|cancoes) (de |do |da |dos |das )',
);

/// What finds a better playlist than the words themselves, which may bring
/// charts, or songs from other countries.
final _better = {
  RegExp('antig[ao]s (brasileiras|do brasil)|^(musicas? )?((das )?antigas?)\$'):
      'classicos da mpb',
  RegExp('romantic|lentas?|namorar'): 'romantic brazilian music',
  RegExp('dormir|relax|calmas?'): 'relax brasil',
  RegExp('flashback'): 'anos 80',
  RegExp('^rock nacional\$'): 'rock brasileiro',
  RegExp('modao|caipira'): 'sertanejo raiz',
  RegExp('natal'): 'natal brasil',
  RegExp('animada|festa|dancar'): 'brazilian summer hits',
};

/// Music, whichever: "toca música", "qualquer coisa", "algo que eu gosto".
final _anything = RegExp(
  r'^((umas?|as|algumas?) )?(musicas?|cancao|cancoes|som)( (ai|qualquer|legal|legais|boas?|pra mim|para mim))*$|'
  r'^(uma |musica )?qualquer( (coisa|uma|musica))?( ai)?$|^(algo|alguma coisa|uma coisa)( (ai|legal|boa|bom))?$|'
  r'^((umas?|as|algumas?|alguma|uma) )?(algo|coisa|musicas?|o)? ?(de )?que eu (gosto|goste|curto|curta|adoro|amo|ouco|escuto)( de (ouvir|escutar))?$|'
  r'^((as|umas) )?minhas musicas( (favoritas|preferidas))?$|^(as )?minhas (favoritas|preferidas)$|'
  r'^((umas?|as) )?(musicas? )?(d?o )?meu gosto$|^me surpreend[ae]$',
);

/// Finds the song someone asked an Echo for.
class AlexaFinder {
  final Catalog catalog;
  final ExtractAudio extract;
  final Random random;

  /// Songs for someone who only asked for music.
  final Future<AlexaMix> Function(CancelToken token)? taste;
  AlexaFinder(this.catalog, this.extract, {this.taste, Random? random})
    : random = random ?? Random();

  Future<AlexaSong?> call(String query, CancelToken token) async {
    final plain = searchWords(query).join(' ');
    if (taste case final taste? when _anything.hasMatch(plain)) {
      final mix = await taste(token);
      final song = await _first(mix.songs, token);
      if (song != null) return song.named(mix.name);
      return (await _first(await _ofGenre('mpb', token), token))?.named('MPB');
    }
    final genre = plain.replaceFirst(_lead, '');
    if (_genre.hasMatch(genre)) {
      final song = await _first(await _ofGenre(genre, token), token);
      if (song != null) {
        // As it was asked for, with its accents.
        final said = query.trim().split(RegExp(r'\s+'));
        final from = said.length - genre.split(' ').length;
        final mix = said.sublist(max(0, from)).join(' ').toLowerCase();
        return song.named(mix == 'mpb' ? 'MPB' : mix);
      }
    }
    final overview = catalog
        .overview(query, token: token)
        .catchError((Object _) => emptyOverview);
    final songs = (await _search(query, token)).tracks;
    final seen = await overview;
    final artist = _artist({_name(plain), _name(genre)}, seen, songs);
    if (artist != null) {
      final own = unlikeSongs([
        for (final s in songs)
          if (_name(s.artist).contains(artist.key)) s,
      ]);
      if (own.length >= 3) {
        // One that everyone knows comes first.
        final song = await _first([
          ...own.take(6).toList()..shuffle(random),
          ...own.skip(6).toList()..shuffle(random),
        ], token);
        if (song != null) return song.named(artist.name);
      }
    }
    final song = await _first(
      rankSongs(query, songs, top: seen.top),
      token,
      tries: 2,
    );
    return song == null ? null : AlexaSong(song.track, song.url);
  }

  /// The same for "AC/DC" and "acdc", and for "Zezé & Luciano" and "Zezé e Luciano".
  static String _name(String text) => searchWords(
    text,
  ).where((w) => w != 'e' && w != 'and' && w != 'the').join();

  /// Who was asked for, if the words are a name and not a title.
  static ({String key, String name})? _artist(
    Set<String> asked,
    SearchOverview seen,
    List<Track> songs,
  ) {
    for (final e in seen.artists) {
      final name = '${e['title']}', key = _name(name);
      if (key.isEmpty || !asked.contains(key)) continue;
      final own = songs.take(8).where((s) => _name(s.artist) == key);
      if (e['id'] == seen.best || own.length >= 3)
        return (key: key, name: name);
    }
    return null;
  }

  /// Songs from one of YouTube Music's own playlists, in another order each
  /// time. Empty when there is none that fits.
  Future<List<Track>> _ofGenre(String genre, CancelToken token) async {
    try {
      final found = await _search(
        _better.entries
                .where((e) => e.key.hasMatch(genre))
                .firstOrNull
                ?.value ??
            genre,
        token,
        filter: 'playlists',
      );
      final lists = found.entities.where(
        (e) => !'${e['subtitle']}'.contains('Charts'),
      );
      for (final e in lists.take(2)) {
        final list = await catalog.playlist(
          '${e['id']}',
          limit: 100,
          token: token,
        );
        final songs = unlikeSongs([
          for (final t in list.tracks)
            if (videoId.hasMatch(t.id)) t,
        ])..shuffle(random);
        if (songs.length >= 10) return songs.take(40).toList();
      }
    } catch (_) {
      if (token.isCancelled) rethrow;
    }
    return const [];
  }

  /// The first of these that plays. There is time for one or two more when
  /// YouTube refuses it.
  Future<AlexaSong?> _first(
    List<Track> tracks,
    CancelToken token, {
    int tries = 3,
  }) async {
    for (final (i, track) in tracks.take(tries).indexed) {
      try {
        final url = echoStream(await extract(track.id, token));
        if (url == null) continue;
        return AlexaSong(track, url, next: tracks.sublist(i + 1));
      } catch (_) {
        if (token.isCancelled) rethrow;
      }
    }
    return null;
  }

  /// The stream of a song found before. Null when it has none an Echo plays.
  Future<Uri?> link(String id, CancelToken token) async {
    try {
      return echoStream(await extract(id, token));
    } on NotPlayable catch (error) {
      if (error.forNow) rethrow;
      return null;
    }
  }

  /// YouTube sometimes turns down the first search after a while. Nobody is
  /// there to press "Try again", so this does.
  Future<CatalogPage> _search(
    String query,
    CancelToken token, {
    String filter = 'songs',
  }) async {
    try {
      return await catalog.search(query, filter: filter, token: token);
    } catch (_) {
      if (token.isCancelled) rethrow;
      return catalog.search(query, filter: filter, token: token);
    }
  }
}

/// The best stream an Echo can play: AAC in MP4, at most 384 kbps. It does not
/// know Opus, which Breeze itself often picks.
Uri? echoStream(List<Json> formats) {
  Uri? best;
  var rate = -1;
  for (final f in formats) {
    final mime = '${f['mimeType'] ?? ''}'.toLowerCase();
    final url = Uri.tryParse('${f['url'] ?? ''}');
    final bits = integer(f['averageBitrate'] ?? f['bitrate']);
    if (!mime.startsWith('audio/mp4') ||
        mime.contains('codecs') && !mime.contains('mp4a.40') ||
        url == null ||
        url.scheme != 'https' ||
        bits > 384000 ||
        bits <= rate) {
      continue;
    }
    best = url;
    rate = bits;
  }
  return best;
}

enum AlexaPhase { unpaired, connecting, ready, replaced }

class AlexaRefusedCode implements Exception {
  const AlexaRefusedCode();
}

/// Why Android says Breeze ended, once.
class AlexaExit {
  final DateTime at;
  final int reason, status;
  final String text;
  const AlexaExit(this.at, this.reason, {this.status = 0, this.text = ''});

  /// The names of Android's `ApplicationExitInfo`.
  static const _reasons = {
    1: 'closed itself',
    2: 'killed by the system',
    3: 'low memory',
    4: 'crash',
    5: 'native crash',
    6: 'not responding',
    7: 'failed to start',
    8: 'permission changed',
    9: 'used too much',
    10: 'closed by the user or the system',
    11: 'user stopped',
    12: 'dependency died',
    13: 'other',
    14: 'frozen',
    15: 'package changed',
    16: 'app updated',
  };

  bool get crashed => reason >= 4 && reason <= 7;

  @override
  String toString() => [
    _reasons[reason] ?? 'reason $reason',
    if (status != 0) 'status $status',
    if (text.isNotEmpty) text,
  ].join(' · ');
}

/// What the phone lets Breeze do with the screen off.
class AlexaPower {
  /// The service that keeps Breeze alive runs.
  final bool running;

  /// Left out of Android's battery optimisation.
  final bool unrestricted;

  /// Xiaomi, Redmi and Poco have switches of their own.
  final bool xiaomi;
  final List<AlexaExit> exits;
  const AlexaPower({
    this.running = false,
    this.unrestricted = false,
    this.xiaomi = false,
    this.exits = const [],
  });
}

/// The phone's side of staying reachable.
abstract interface class AlexaKeeper {
  Future<AlexaPower> power();

  /// Opens a settings page: `battery`, `autostart` or `saver`.
  Future<void> open(String page);
}

/// Keeps a line open to the Alexa skill, and answers with songs.
class AlexaLink extends ChangeNotifier {
  final Uri server;
  final SecureStorage vault;
  final Future<AlexaSong?> Function(String query, CancelToken token) find;
  final Future<Uri?> Function(String id, CancelToken token)? link;

  /// What Breeze would play after this song.
  final Future<List<Track>> Function(Track seed)? related;

  /// Hears what the Echo played, and for how long.
  final AlexaPlays? plays;

  /// The skill stops waiting a little later than this.
  final Duration patience;
  final AlexaKeeper? keeper;

  /// How often the line is tried, and how long an answer may take. The answer
  /// comes from the skill itself: Cloudflare's edge can go on answering the
  /// WebSocket's own pings after the skill has lost this phone.
  final Duration pulse, grace;
  AlexaLink({
    required this.server,
    required this.vault,
    required this.find,
    this.link,
    this.related,
    this.plays,
    this.patience = const Duration(seconds: 6),
    this.keeper,
    this.pulse = const Duration(seconds: 10),
    this.grace = const Duration(seconds: 5),
  });

  static const _key = 'alexa', _leftKey = 'alexa-left';
  static const _replaced = 4001;
  static const _firstWait = Duration(seconds: 2),
      _maxWait = Duration(minutes: 1);

  AlexaPhase get phase => _phase;
  AlexaPhase _phase = AlexaPhase.unpaired;

  /// An Alexa counts on this Breeze, connected right now or not.
  bool get paired => _token != null && _phase != AlexaPhase.replaced;

  /// What was asked for and how the Echo fared, newest first.
  List<String> get notes => List.unmodifiable(_notes);
  final _notes = <String>[];

  String? _token;
  SocketSession? _socket;
  StreamSubscription<Json>? _messages;
  Timer? _retry, _pulse;
  final _opening = Stopwatch();
  Duration _wait = _firstWait;

  /// Counts the connections asked for: only the newest one is kept.
  int _turn = 0;
  bool _disposed = false;

  Future<void> start() async {
    unawaited(_sayLeft());
    _token = await vault.read(_key);
    if (_token != null) await _open();
  }

  /// Back from the background, or the network is back: a line that looks open
  /// may be long dead, so tries it now, and connects now if there is none.
  void wake() {
    unawaited(_sayLeft());
    if (_token == null || _phase == AlexaPhase.replaced) return;
    if (_socket != null) return _beat();
    // An attempt that has only just begun needs no second one.
    if (_opening.isRunning && _opening.elapsed < const Duration(seconds: 3)) {
      return;
    }
    _wait = _firstWait;
    unawaited(_open());
  }

  /// Takes the code Alexa said. Throws [AlexaRefusedCode] when it is no good.
  Future<void> pair(String code) async {
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 10);
    final String token;
    try {
      final request = await client.postUrl(server.replace(path: '/pair'));
      request.headers.contentType = ContentType.json;
      request.write(jsonEncode({'code': code.replaceAll(RegExp(r'\D'), '')}));
      final answer = await request.close().timeout(const Duration(seconds: 10));
      final text = await utf8.decodeStream(answer);
      if (answer.statusCode == 400 || answer.statusCode == 403) {
        throw const AlexaRefusedCode();
      }
      if (answer.statusCode != 200) {
        throw HttpException('HTTP ${answer.statusCode}');
      }
      token = decodeObject(text)['token'] as String;
    } finally {
      client.close(force: true);
    }
    await vault.write(_key, token);
    _token = token;
    _wait = _firstWait;
    await _open();
  }

  Future<void> forget() async {
    final token = _token;
    _token = null;
    // Kept until the skill knows: the phone may be offline right now.
    if (token != null) await vault.write(_leftKey, token);
    await vault.write(_key, null);
    _close();
    _set(AlexaPhase.unpaired);
    await _sayLeft();
  }

  bool _saying = false;

  /// Tells the skill that this phone left, so that Alexa offers a new code. If
  /// it cannot be told now, the next [start] or [wake] does. A phone paired
  /// since then is safe: the old token no longer counts.
  Future<void> _sayLeft() async {
    if (_saying) return;
    _saying = true;
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 10);
    try {
      final token = await vault.read(_leftKey);
      if (token == null) return;
      final request = await client.postUrl(server.replace(path: '/forget'));
      request.headers.set('Authorization', 'Bearer $token');
      final answer = await request.close().timeout(const Duration(seconds: 10));
      if (answer.statusCode == 204 || answer.statusCode == 401) {
        await vault.write(_leftKey, null);
      }
    } catch (_) {
      // Offline. It stays noted.
    } finally {
      client.close(force: true);
      _saying = false;
    }
  }

  Future<void> _open() async {
    _close();
    final turn = _turn;
    _set(AlexaPhase.connecting);
    _opening
      ..reset()
      ..start();
    final SocketSession socket;
    try {
      socket = await SocketSession.connect(
        server.replace(
          scheme: server.scheme == 'https' ? 'wss' : 'ws',
          path: '/device',
        ),
        headers: {'Authorization': 'Bearer $_token'},
      );
    } catch (_) {
      if (turn == _turn) _again();
      return;
    }
    if (turn != _turn) return socket.close();
    _opening.stop();
    _socket = socket;
    socket.onPlain = (text) {
      if (text != 'pong' || turn != _turn) return;
      _pulse?.cancel();
      _pulse = Timer(pulse, _beat);
      _wait = _firstWait;
      if (_phase == AlexaPhase.ready) return;
      _set(AlexaPhase.ready);
      _note('connected');
    };
    _messages = socket.messages.listen(
      (message) => _onMessage(socket, message),
      onError: (Object _) {},
      onDone: () {
        if (turn != _turn) return;
        final replaced = socket.closeCode == _replaced;
        _note('connection closed · ${socket.closeCode ?? 'no code'}');
        _close();
        if (replaced) return _set(AlexaPhase.replaced);
        _again();
      },
    );
    _beat();
  }

  /// Asks the skill for a sign of life. Without one the line is dead, whatever
  /// the socket says, and is replaced right away.
  void _beat() {
    try {
      _socket?.sendPlain('ping');
    } catch (_) {
      // Closing already; the timer settles it.
    }
    _pulse?.cancel();
    _pulse = Timer(grace, () {
      _note('connection dead · no answer');
      _close();
      // Waits only when that has just been tried.
      if (_phase == AlexaPhase.ready) return unawaited(_open());
      _again();
    });
  }

  void _again() {
    if (_disposed || _token == null) return;
    _set(AlexaPhase.connecting);
    _retry?.cancel();
    _retry = Timer(_wait, () => unawaited(_open()));
    _wait = _wait * 2 > _maxWait ? _maxWait : _wait * 2;
  }

  void _close() {
    _turn++;
    _retry?.cancel();
    _pulse?.cancel();
    unawaited(_messages?.cancel());
    _messages = null;
    unawaited(_socket?.close());
    _socket = null;
  }

  void _onMessage(SocketSession socket, Json message) {
    switch (message['type']) {
      case 'find':
        unawaited(_answer(socket, '${message['id']}', '${message['query']}'));
      case 'link':
        unawaited(_link(socket, '${message['id']}', '${message['track']}'));
      case 'more':
        unawaited(_more(message));
      case 'report':
        _played(message);
        final error = '${message['error'] ?? ''}';
        _note(
          [
            '${message['kind']}',
            if ('${message['title'] ?? ''}'.isNotEmpty) '${message['title']}',
            if (error.isNotEmpty) error,
          ].join(' · '),
        );
    }
  }

  Future<void> _answer(SocketSession socket, String id, String query) async {
    final clock = Stopwatch()..start();
    final token = CancelToken();
    AlexaSong? song;
    var trouble = '';
    try {
      song = await find(query, token).timeout(patience);
    } catch (error) {
      token.cancel();
      trouble = ' (${error.runtimeType})';
    }
    if (song != null) _remember(song.track);
    try {
      socket.send({
        'type': 'song',
        'id': id,
        if (song != null) ...{
          'url': '${song.url}',
          'track': song.track.id,
          if (song.mix.isNotEmpty) 'mix': song.mix,
          if (song.next.isNotEmpty) 'items': _items(song.next),
          'title': song.track.title,
          'artist': song.track.artist,
        },
      });
    } catch (_) {
      trouble = ' (connection lost)';
    }
    final found = song == null
        ? 'nothing'
        : '${song.track.title} · ${song.track.artist}';
    _note('“$query” → $found · ${clock.elapsedMilliseconds} ms$trouble');
  }

  List<Json> _items(List<Track> tracks) {
    final list = tracks.where((t) => videoId.hasMatch(t.id)).take(40).toList()
      ..forEach(_remember);
    return [
      for (final t in list)
        {'track': t.id, 'title': t.title, 'artist': t.artist},
    ];
  }

  /// The songs sent lately, with all that is known about them.
  final _sent = <String, Track>{};
  void _remember(Track track) {
    _sent
      ..remove(track.id)
      ..[track.id] = track;
    if (_sent.length > 200) _sent.remove(_sent.keys.first);
  }

  void _played(Json message) {
    final id = '${message['track'] ?? ''}';
    if (plays == null || !videoId.hasMatch(id)) return;
    plays!.report(
      _sent[id] ??
          Track.fromJson({
            'id': id,
            'title': '${message['title']}',
            'artist': '${message['artist'] ?? ''}',
          }),
      '${message['kind']}',
      integer(message['offset']),
    );
  }

  Future<void> _link(SocketSession socket, String id, String track) async {
    final token = CancelToken();
    Uri? url;
    var busy = false;
    try {
      url = await link?.call(track, token).timeout(patience);
    } catch (error) {
      token.cancel();
      busy = true;
      _note('no link for $track (${error.runtimeType})');
    }
    try {
      socket.send({
        'type': 'song',
        'id': id,
        if (url != null) 'url': '$url' else if (busy) 'busy': true,
      });
    } catch (_) {
      // The skill asks again when it needs the song.
    }
  }

  /// Sends what comes next. The skill says which queue it is for, and drops it
  /// when something else was asked for meanwhile.
  Future<void> _more(Json message) async {
    final related = this.related;
    if (related == null) return;
    try {
      final seed = Track.fromJson({
        'id': message['track'],
        'title': '${message['title']}',
        'artist': '${message['artist']}',
      });
      final tracks = await related(
        seed,
      ).catchError((Object _) => related(seed));
      _socket?.send({
        'type': 'queue',
        'id': '${message['id']}',
        'items': _items(tracks),
      });
    } catch (error) {
      _note('no songs to go on with (${error.runtimeType})');
    }
  }

  void _note(String text) {
    if (_disposed) return;
    final now = DateTime.now();
    String two(int n) => '$n'.padLeft(2, '0');
    _notes.insert(
      0,
      '${two(now.hour)}:${two(now.minute)}:${two(now.second)}  $text',
    );
    if (_notes.length > 30) _notes.removeLast();
    notifyListeners();
  }

  void _set(AlexaPhase phase) {
    if (_disposed || _phase == phase) return;
    _phase = phase;
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _close();
    super.dispose();
  }
}
