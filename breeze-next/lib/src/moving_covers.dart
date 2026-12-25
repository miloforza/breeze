import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:dio/dio.dart';
import 'json.dart';
import 'models.dart';

/// One size of a moving cover, from its playlist.
typedef CoverSize = ({String url, int side, int bandwidth, bool square});

/// The sizes every device here can play: plain H.264, no HDR.
List<CoverSize> parseCoverSizes(String playlist, Uri base) {
  final lines = const LineSplitter().convert(playlist);
  return [
    for (final (i, line) in lines.indexed)
      if (line.startsWith('#EXT-X-STREAM-INF:') &&
          line.contains('avc1') &&
          !line.contains('VIDEO-RANGE=PQ') &&
          i + 1 < lines.length)
        if (RegExp(r'RESOLUTION=(\d+)x(\d+)').firstMatch(line) case final m?)
          (
            url: '${base.resolve(lines[i + 1].trim())}',
            side: int.parse(m[1]!),
            bandwidth: int.parse(
              RegExp(r'[:,]BANDWIDTH=(\d+)').firstMatch(line)?[1] ?? '0',
            ),
            square: m[1] == m[2],
          ),
  ];
}

/// Those worth trying, best first. Sharp enough for the big player at about
/// two megabytes is the largest up to [most] pixels, as its lightest file.
/// Then come smaller ones, and last the larger ones, smallest first.
List<CoverSize> rankCoverSizes(List<CoverSize> sizes, {int most = 500}) =>
    sizes.where((s) => s.square).toList()..sort((a, b) {
      final fits = a.side <= most;
      if (fits != b.side <= most) return fits ? -1 : 1;
      final side = fits ? b.side.compareTo(a.side) : a.side.compareTo(b.side);
      return side != 0 ? side : a.bandwidth.compareTo(b.bandwidth);
    });

CoverSize? pickCoverSize(List<CoverSize> sizes, {int most = 500}) =>
    rankCoverSizes(sizes, most: most).firstOrNull;

/// The files that make up one clip, in order: a single one, or its beginning
/// and then every piece. [bytes] is as far as the playlist tells.
typedef CoverParts = ({List<Uri> files, int bytes});

/// Null when there is no picture in it, or it cannot be played from a file.
CoverParts? parseCoverParts(String playlist, Uri base) {
  final files = <Uri>{}, starts = <Uri>{}, ends = <Uri, int>{};
  String? range;
  var pieces = 0;
  void add(String name, String? range) {
    final file = base.resolve(name);
    files.add(file);
    final m = RegExp(r'^(\d+)(?:@(\d+))?$').firstMatch(range ?? '');
    if (m == null) return;
    final from = int.tryParse(m[2] ?? '') ?? ends[file] ?? 0;
    final end = from + int.parse(m[1]!);
    if (end > (ends[file] ?? 0)) ends[file] = end;
  }

  for (final raw in const LineSplitter().convert(playlist)) {
    final line = raw.trim();
    if (line.startsWith('#EXT-X-KEY') && !line.contains('METHOD=NONE')) {
      return null;
    } else if (line.startsWith('#EXT-X-MAP:')) {
      final name = RegExp(r'URI="([^"]+)"').firstMatch(line)?[1];
      if (name == null) return null;
      add(name, RegExp(r'BYTERANGE="([^"]+)"').firstMatch(line)?[1]);
      starts.add(base.resolve(name));
    } else if (line.startsWith('#EXT-X-BYTERANGE:')) {
      range = line.substring(17);
    } else if (line.isNotEmpty && !line.startsWith('#')) {
      add(line, range);
      range = null;
      pieces++;
    }
  }
  // Pieces of several clips do not become one by lining them up.
  if (pieces == 0 || starts.length != 1 || files.length > 60) return null;
  if (files.first != starts.first) return null;
  return (
    files: files.toList(),
    bytes: ends.values.fold(0, (n, end) => n + end),
  );
}

String _words(String text) => text
    .toLowerCase()
    .replaceAll('&', ' and ')
    .replaceAll(RegExp(r"['’‘`´]"), '')
    .replaceAll(RegExp(r'[^\p{L}\p{N}]+', unicode: true), ' ')
    .trim();

/// What shops add to a name without making it another recording. "Live",
/// "Remix" or "Taylor's Version" do make it another one, so they stay.
const _edition =
    r'(?:super |digital )?(?:deluxe|expanded|explicit|clean|bonus tracks?|'
    r"special|limited|complete|collector'?s|anniversary|remaster(?:ed)?)";
final _added = RegExp(
  '\\s*[(\\[](?:feat\\b|ft\\b|featuring\\b|with\\b|official\\b|lyrics?\\b|audio\\b|'
  'visuali[sz]er\\b|[^)\\]]*\\b$_edition\\b)[^)\\]]*[)\\]]',
);
final _behind = RegExp(
  '(?:\\s+-\\s+|:\\s+|\\s+)(?:the\\s+)?(?:\\d+(?:st|nd|rd|th)?\\s+)?$_edition'
  '(?:\\s+(?:edition|version|album|\\d{4}))*\\s*\$',
);
final _guests = RegExp(r'\s+(?:feat\.|ft\.|featuring\s|feat\s|ft\s).*$');
final _single = RegExp(r'\s+-\s+(?:single|ep)\s*$');

/// A name without its guests, and without the edition it was sold as.
String _plain(String text) {
  final low = text.toLowerCase().trim();
  final bare = _words(
    low
        .replaceAll(_single, '')
        .replaceAll(_added, '')
        .replaceAll(_guests, '')
        .replaceAll(_single, '')
        .replaceAll(_behind, ''),
  );
  // "Deluxe" may just be what it is called.
  return bare.isEmpty ? _words(low) : bare;
}

String _whole(String text) =>
    _words(text.toLowerCase().trim().replaceAll(_single, ''));

/// The albums among Apple's [results] that surely are the one of [track], or
/// none: a wrong cover is worse than a still one. The same album is often
/// there more than once, and only some copies have a moving cover. Another
/// edition may look different, so it counts only without the very same one.
List<int> matchAlbums(Track track, List<Json> results) {
  final data = object(track.toJson()['catalog']);
  final artists = [
    for (final a in rows(data['artists'])) _words('${a['name']}'),
    _words(track.artist),
  ].where((a) => a.isNotEmpty).map((a) => ' $a ');
  final title = _plain(track.title);
  final name = '${object(data['album'])['title'] ?? ''}';
  final album = _plain(name), whole = _whole(name);
  final same = <int>{}, near = <int>{}, edition = <int>{};
  String? first;
  for (final r in results) {
    final artist = ' ${_words('${r['artistName'] ?? ''}')} ';
    if (artist.trim().isEmpty ||
        !artists.any((a) => a.contains(artist) || artist.contains(a))) {
      continue;
    }
    // Results that are albums have no song.
    final song = r['trackName'];
    final mine = song == null || _plain('$song') == title;
    final id = integer(r['collectionId']);
    if (id <= 0) continue;
    final found = '${r['collectionName'] ?? ''}';
    if (album.isEmpty) {
      if (song == null || !mine) continue;
      // Nothing to compare with: only what comes first, and its copies.
      first ??= _whole(found);
      if (_whole(found) == first) same.add(id);
    } else if (_whole(found) == whole) {
      // By name and artist the same, whichever of its songs came up.
      (mine ? same : near).add(id);
    } else if (mine && _plain(found) == album) {
      edition.add(id);
    }
  }
  same.addAll(near);
  return (same.isNotEmpty ? same : edition).toList();
}

/// Finds the moving cover some albums have on Apple Music's public pages, and
/// keeps the clips on this device.
class MovingCovers {
  final Dio http;
  final Directory dir;
  final Future<Json?> Function() load;
  final Future<void> Function(Json) save;
  final String Function() country;
  final DateTime Function() now;

  MovingCovers(
    this.http, {
    required this.dir,
    required this.load,
    required this.save,
    this.country = _us,
    DateTime Function()? now,
  }) : now = now ?? DateTime.now;
  static String _us() => 'us';

  /// Clips kept on this device.
  static const room = 80 << 20;
  static const _largest = 8 << 20;
  static const _again = Duration(days: 7);

  /// Raised when the search gets better: albums it did not find are then
  /// looked for once more.
  static const _search = 2;

  /// Album or song, to its Apple album; 0 when it has no moving cover.
  Map<String, Json>? _known;
  final _running = <String, Future<File?>>{};

  static String _key(Track t) {
    final album = object(object(t.toJson()['catalog'])['album'])['id'];
    return album is String ? album : t.id;
  }

  /// Null for the many songs without one, and whenever anything goes wrong.
  Future<File?> find(Track track) {
    if (track.live || track.kind != 'music' || track.source != 'youtube') {
      return Future.value();
    }
    final key = _key(track);
    return _running[key] ??= _find(track, key)
        .catchError((Object _) => null)
        // A block: returning the removed future would wait for itself.
        .whenComplete(() {
          _running.remove(key);
        });
  }

  File _file(int album) =>
      File('${dir.path}${Platform.pathSeparator}$album.mp4');

  /// The clip of [track] if it is already on this device, without waiting.
  /// Knows nothing until something was looked for.
  File? kept(Track track) {
    final album = integer(_known?[_key(track)]?['album']);
    if (album <= 0) return null;
    final file = _file(album);
    return file.existsSync() ? file : null;
  }

  Future<File?> _find(Track track, String key) async {
    final known = _known ??= {
      for (final e in object(await load()).entries)
        if (e.value is Json) e.key: e.value as Json,
    };
    final time = now().millisecondsSinceEpoch;
    final said = known[key], before = integer(said?['album']);
    if (before > 0) {
      final file = _file(before);
      if (file.existsSync()) {
        try {
          // The ones watched last stay longest.
          await file.setLastModified(now());
        } on FileSystemException {
          // Being played right now, on Windows.
        }
        return file;
      }
    } else if (said != null &&
        integer(said['search']) == _search &&
        time - integer(said['at']) < _again.inMilliseconds) {
      return null;
    }
    // Whatever fails on the way ends this without a word: only an album that
    // was looked at and has none is remembered as such.
    File? file;
    var album = 0;
    for (final id in before > 0 ? [before] : await _albums(track)) {
      file = await _fetch(id);
      if (file != null) {
        album = id;
        break;
      }
    }
    known
      ..remove(key)
      ..[key] = {'album': album, 'at': time, 'search': _search};
    while (known.length > 400) {
      known.remove(known.keys.first);
    }
    await save(known);
    return file;
  }

  /// Empty for a page that does not exist.
  Future<String> _text(Uri url) async {
    if (!_apple(url)) return '';
    try {
      final r = await http.getUri<String>(
        url,
        options: Options(
          responseType: ResponseType.plain,
          receiveTimeout: const Duration(seconds: 15),
        ),
      );
      return r.data ?? '';
    } on DioException catch (e) {
      if (e.response?.statusCode case 404 || 410) return '';
      rethrow;
    }
  }

  static bool _apple(Uri url) =>
      url.scheme == 'https' && url.host.endsWith('.apple.com');

  Future<List<int>> _albums(Track track) async {
    final data = object(track.toJson()['catalog']);
    final artist = rows(data['artists']).firstOrNull?['name'] ?? track.artist;
    final album = '${object(data['album'])['title'] ?? ''}'.trim();
    Future<List<int>> search(String what, String entity) async {
      final found = decodeObject(
        await _text(
          Uri.https('itunes.apple.com', '/search', {
            'term': clip('$what $artist', 200),
            'entity': entity,
            'limit': '25',
            'country': country(),
          }),
        ),
      );
      return matchAlbums(track, rows(found['results']));
    }

    var found = await search(track.title, 'song');
    // A song with many versions can hide its album.
    if (found.isEmpty && album.isNotEmpty) found = await search(album, 'album');
    return found.take(3).toList();
  }

  static final _clips = RegExp(
    r'https://mvod\.itunes\.apple\.com/[\w./-]+\.m3u8',
  );

  Future<File?> _fetch(int album) async {
    final page = await _text(
      Uri.https('music.apple.com', '/${country()}/album/$album'),
    );
    final lists = {for (final m in _clips.allMatches(page)) m[0]!}.take(3);
    for (final list in lists) {
      final url = Uri.parse(list);
      final sizes = rankCoverSizes(parseCoverSizes(await _text(url), url));
      // A long clip may be too much at one size and fine at the next.
      for (final size in sizes.take(3)) {
        final at = Uri.parse(size.url);
        final parts = parseCoverParts(await _text(at), at);
        if (parts == null || parts.bytes > _largest) continue;
        if (!parts.files.every(_apple)) continue;
        final file = await _download(parts.files, _file(album));
        if (file != null) return file;
      }
    }
    return null;
  }

  /// Null when it turns out too large.
  Future<File?> _download(List<Uri> urls, File file) async {
    await dir.create(recursive: true);
    final part = File('${file.path}.part');
    final token = CancelToken();
    var before = 0;
    try {
      if (part.existsSync()) await part.delete();
      for (final url in urls) {
        var here = 0;
        await http.downloadUri(
          url,
          part.path,
          cancelToken: token,
          fileAccessMode: FileAccessMode.append,
          onReceiveProgress: (got, total) {
            here = got;
            if (before + got > _largest || before + total > _largest) {
              token.cancel();
            }
          },
        );
        before += here;
      }
      await part.rename(file.path);
    } catch (_) {
      if (part.existsSync()) await part.delete();
      if (token.isCancelled) return null;
      rethrow;
    }
    await _tidy(file);
    return file;
  }

  /// The ones not seen for longest make room.
  Future<void> _tidy(File keep) async {
    final files = [
      await for (final f in dir.list())
        if (f is File && f.path.endsWith('.mp4')) (f, await f.stat()),
    ]..sort((a, b) => a.$2.modified.compareTo(b.$2.modified));
    var total = files.fold(0, (n, f) => n + f.$2.size);
    for (final (f, stat) in files) {
      if (total <= room) break;
      if (f.path == keep.path) continue;
      try {
        await f.delete();
        total -= stat.size;
      } on FileSystemException {
        // Still being played, on Windows. It goes the next time.
      }
    }
  }
}
