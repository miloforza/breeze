import 'dart:convert';
import 'dart:math';
import 'package:dio/dio.dart';
import 'interests.dart';
import 'json.dart';
import 'models.dart';
import 'playback.dart';
import 'search.dart';

typedef CatalogPage = ({
  List<Track> tracks,
  List<Json> entities,
  String? continuation,
});
const filters = {
  'songs': 'Eg-KAQwIARAAGAAgACgAMABqChAEEAUQAxAKEAk%3D',
  'videos': 'Eg-KAQwIABABGAAgACgAMABqChAEEAUQAxAKEAk%3D',
  'artists': 'Eg-KAQwIABAAGAAgASgAMABqChAEEAUQAxAKEAk%3D',
  'albums': 'Eg-KAQwIABAAGAEgACgAMABqChAEEAUQAxAKEAk%3D',
  'podcasts': 'EgWKAQJQAWoMEA4QChADEAQQCRAF',
  'episodes': 'EgWKAQJIAWoMEA4QChADEAQQCRAF',
  // By YouTube Music, and by listeners.
  'playlists': 'EgeKAQQoADgBagwQDhAKEAMQBBAJEAU%3D',
  'listener playlists': 'Eg-KAQwIABAAGAAgACgBMABqChAEEAUQAxAKEAk%3D',
};

Iterable<Json> _walk(Object? node, [int depth = 0]) sync* {
  if (depth > 50) return;
  if (node is Json) {
    yield node;
    for (final e in node.entries) {
      if (e.key != 'menu') yield* _walk(e.value, depth + 1);
    }
  } else if (node is List) {
    for (final n in node) {
      yield* _walk(n, depth + 1);
    }
  }
}

String _find(Object? v, String key) {
  for (final j in _walk(v)) {
    if (j[key] is String) return j[key] as String;
  }
  return '';
}

String _text(Object? v) =>
    object(v)['simpleText']?.toString() ??
    rows(object(v)['runs']).map((r) => r['text']).join();
int seconds(String s) {
  if (!RegExp(r'^\d+(:\d{1,2}){0,2}$').hasMatch(s)) return 0;
  return s.split(':').fold(0, (n, part) => 60 * n + (int.tryParse(part) ?? 0));
}

/// `2 hr 33 min`, as podcast episodes say it.
int _spokenSeconds(String s) => RegExp(r'(\d+)\s*(h|m|s)')
    .allMatches(s)
    .fold(
      0,
      (n, m) =>
          n +
          int.parse(m[1]!) *
              switch (m[2]) {
                'h' => 3600,
                'm' => 60,
                _ => 1,
              },
    );

CatalogPage parseCatalog(Json page, String filter, {String? seed}) {
  final tracks = <Track>[],
      entities = <Json>[],
      seen = {if (seed != null) seed};
  String? next;
  for (final node in _walk(page)) {
    next ??=
        (object(node['nextContinuationData'])['continuation'] ??
                object(node['continuationCommand'])['token'])
            as String?;
    final r = object(
      seed != null || filter == 'player'
          ? node['playlistPanelVideoRenderer']
          : filter == 'top'
          ? node['musicCardShelfRenderer']
          : node['musicResponsiveListItemRenderer'] ??
                node['musicTwoRowItemRenderer'] ??
                node['musicMultiRowListItemRenderer'],
    );
    if (r.isEmpty) continue;
    final flex = rows(r['flexColumns'])
        .map(
          (c) => object(c['musicResponsiveListItemFlexColumnRenderer'])['text'],
        )
        .toList();
    final heading = r['title'] ?? flex.firstOrNull,
        title = _text(heading).trim();
    if (title.isEmpty) continue;
    final identity = [
      r['playlistItemData'],
      r['navigationEndpoint'],
      heading,
      r['overlay'],
      r['onTap'],
    ];
    final id = _find(identity, 'videoId'),
        type = _find(identity, 'musicVideoType');
    final image = largeArt(_lastUrl(r['thumbnail'] ?? r['thumbnailRenderer']));
    if (!videoId.hasMatch(id)) {
      final browse = _find(identity, 'browseId');
      // Listeners' own profiles look like artists in a general search.
      if (filter == 'overview' &&
          _find(identity, 'pageType') == 'MUSIC_PAGE_TYPE_USER_CHANNEL')
        continue;
      if (browse.isNotEmpty && seen.add(browse))
        entities.add({
          'id': browse,
          'title': title,
          'thumbnail': image,
          // `Album • Artist • 2024`, `Playlist • Someone • 1m views`.
          'subtitle': [
            for (final m in [...flex.skip(1), r['subtitle']])
              if (_text(m).trim() case final about when about.isNotEmpty) about,
          ].join(' • '),
        });
      continue;
    }
    if (seen.contains(id)) continue;
    final meta = [
      ...flex.skip(1),
      r['subtitle'],
      // The show of a podcast episode.
      r['secondTitle'],
      r['straplineTextOne'],
      r['straplineTextTwo'],
      r['shortBylineText'],
      r['longBylineText'],
    ];
    final runs = meta.expand((m) => rows(object(m)['runs'])).toList();
    final artists = <String, String>{};
    Json? album, show;
    for (final run in runs) {
      final key = _find(run, 'browseId'), name = _find(run, 'text');
      if (RegExp(r'^UC[\w-]{22}$').hasMatch(key) &&
          _find(run, 'pageType') == 'MUSIC_PAGE_TYPE_ARTIST')
        artists[key] = name;
      if (key.startsWith('MPRE') || key.startsWith('OLAK'))
        album = {'id': key, 'title': name};
      if (key.startsWith('MPSP')) show = {'id': key, 'title': name};
    }
    if (artists.isEmpty &&
        filter == 'songs' &&
        _find(meta, 'pageType') == 'MUSIC_PAGE_TYPE_USER_CHANNEL')
      continue;
    if (artists.isEmpty && runs.isNotEmpty) {
      // On an album's page the play count can come first, without an artist.
      // The top result says what it is before who made it: `Video • Channel`.
      final by = filter == 'top' && runs.length > 2 ? runs[2] : runs.first;
      final name = _find(by, 'text');
      if (parsePlays(name) == 0) artists[''] = name;
    }
    final (recording, evidence) = switch (type) {
      'MUSIC_VIDEO_TYPE_ATV' => ('audio', 'art-track'),
      'MUSIC_VIDEO_TYPE_OMV' ||
      'MUSIC_VIDEO_TYPE_UGC' => ('video', 'catalog-video'),
      '' when filter == 'songs' => ('audio', 'catalog-song'),
      _ => ('unknown', 'unknown'),
    };
    final episode = type == 'MUSIC_VIDEO_TYPE_PODCAST_EPISODE';
    final time = RegExp(r'\b\d{1,3}:\d\d(?::\d\d)?\b').firstMatch(
      _walk([
        r['lengthText'],
        r['fixedColumns'],
        meta,
      ]).map((j) => j['text'] ?? j['simpleText']).whereType<String>().join(' '),
    );
    final length = object(
      object(r['playbackProgress'])['musicPlaybackProgressRenderer'],
    )['durationText'];
    final t = Track.fromJson({
      'id': id,
      'title': title,
      'artist':
          show?['title'] ??
          (artists.isEmpty ? 'YouTube Music' : artists.values.join(', ')),
      'duration': time != null
          ? seconds(time[0]!)
          : episode
          ? _spokenSeconds(_text(length))
          : 0,
      'thumbnail': image.isEmpty
          ? 'https://i.ytimg.com/vi/$id/hqdefault.jpg'
          : image,
      'kind': episode ? 'podcasts' : 'music',
      if (episode)
        'podcast': {
          'provider': 'youtube-music',
          'evidence': 'catalog-episode',
          if (show != null) 'show': show,
        }
      else
        'catalog': {
          'provider': 'youtube-music',
          'artists': [
            for (final a in artists.entries) {'id': a.key, 'name': a.value},
          ],
          'recordingType': recording,
          'evidence': evidence,
          if (album != null) 'album': album,
        },
    });
    if (seed != null && !t.officialAudio) continue;
    seen.add(id);
    tracks.add(t);
    final plays = parsePlays(meta.map(_text).join(' • '));
    if (plays > 0) setPlays(t, plays);
    if (_walk([
      r['badges'],
      r['subtitleBadges'],
    ]).any((j) => j['iconType'] == 'MUSIC_EXPLICIT_BADGE')) {
      setExplicit(t);
    }
    if (seed != null && tracks.length >= 50) break;
  }
  return (tracks: tracks, entities: entities, continuation: next);
}

/// Supply the WEB_REMIX version from the host's client-version provider.
/// What the title of a video says about the video rather than the song.
const _aboutVideo = {
  'official',
  'oficial',
  'video',
  'clipe',
  'clip',
  'audio',
  'lyrics',
  'lyric', //
  'letra', 'legendado', 'hd', '4k', 'amv', 'opening', 'abertura', 'ending',
  'encerramento', 'em', 'in', 'portugues', 'portuguese', 'br', 'full',
  'version', 'versao', 'remastered',
};

class Catalog {
  final Dio http;
  final String clientVersion;

  /// The country asked for, as two letters. YouTube Music mostly goes by the
  /// connection instead; only [charts] always keep to a country.
  String region;
  Catalog(this.http, this.clientVersion, {this.region = 'US'});
  Future<Json> _request(
    String endpoint,
    Json data, {
    String? continuation,
    CancelToken? token,
  }) async {
    final uri = Uri.https('music.youtube.com', '/youtubei/v1/$endpoint', {
      'prettyPrint': 'false',
      if (continuation != null) ...{
        'ctoken': continuation,
        'continuation': continuation,
      },
    });
    final response = await http.postUri<Object?>(
      uri,
      cancelToken: token,
      options: Options(
        headers: {
          'Origin': 'https://music.youtube.com',
          'X-Youtube-Client-Name': '67',
          'X-Youtube-Client-Version': clientVersion,
          'User-Agent':
              'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36',
        },
      ),
      data: {
        'context': {
          'client': {
            'clientName': 'WEB_REMIX',
            'clientVersion': clientVersion,
            'hl': 'en-GB',
            'gl': RegExp(r'^[A-Za-z]{2}$').hasMatch(region)
                ? region.toUpperCase()
                : 'US',
            'platform': 'DESKTOP',
            'utcOffsetMinutes': 0,
          },
          'request': {'useSsl': true},
          'user': {'lockedSafetyMode': false},
        },
        if (continuation == null) ...data else 'continuation': continuation,
      },
    );
    final raw = response.data;
    if (raw is! Json || jsonEncode(raw).length > 6000000)
      throw const FormatException('Invalid catalog response');
    return raw;
  }

  Future<CatalogPage> search(
    String query, {
    String filter = 'songs',
    String? continuation,
    CancelToken? token,
  }) async {
    query = query.trim();
    if (query.isEmpty || query.length > 500 || !filters.containsKey(filter))
      throw ArgumentError('Invalid search');
    return parseCatalog(
      await _request(
        'search',
        {'query': query, 'params': filters[filter]},
        continuation: continuation,
        token: token,
      ),
      filter,
    );
  }

  /// One unfiltered search: YouTube Music's highlighted "top result", which can
  /// be a video or cover that the strict `songs` filter omits, and the artists
  /// and albums, so these need no requests of their own.
  Future<SearchOverview> overview(String query, {CancelToken? token}) async {
    query = query.trim();
    if (query.isEmpty || query.length > 500) return emptyOverview;
    return parseOverview(
      await _request('search', {'query': query}, token: token),
    );
  }

  /// What someone may mean while they are still typing.
  Future<List<SearchSuggestion>> suggest(
    String query, {
    CancelToken? token,
  }) async {
    query = query.trim();
    if (query.isEmpty || query.length > 200) return const [];
    return parseSuggestions(
      await _request('music/get_search_suggestions', {
        'input': query,
      }, token: token),
    );
  }

  Future<CatalogPage> browse(
    String id, {
    String? continuation,
    CancelToken? token,
  }) async => parseCatalog(
    await browseRaw(id, continuation: continuation, token: token),
    'browse',
  );

  /// Raw browse response (album, artist, home, genre and playlist pages).
  Future<Json> browseRaw(
    String id, {
    String? params,
    String? continuation,
    CancelToken? token,
  }) => _request(
    'browse',
    {'browseId': id, if (params != null) 'params': params},
    continuation: continuation,
    token: token,
  );
  Future<List<Track>> radio(Track seed) async {
    if (!videoId.hasMatch(seed.id)) throw ArgumentError('Invalid seed');
    final found = await _radio(seed.id);
    if (found.isNotEmpty || seed.kind != 'music' || seed.officialAudio) {
      return found;
    }
    // A music video's radio is all videos: the song itself has a better one.
    final song = await _audioOf(seed);
    if (song == null) return found;
    return [
      for (final t in await _radio(song.id))
        if (t.id != seed.id) t,
    ];
  }

  /// The first artist with a page of their own that this very recording is by,
  /// as the player's page says it. Searching for the name could find a namesake.
  Future<CatalogEntity?> artistOf(String id) async {
    if (!videoId.hasMatch(id)) return null;
    final found = parseCatalog(await _request('next', {'videoId': id}), 'player');
    final track = found.tracks.where((t) => t.id == id).firstOrNull;
    final artist = rows(track?.catalog?['artists'])
        .where((a) => '${a['id'] ?? ''}'.isNotEmpty)
        .firstOrNull;
    return artist == null
        ? null
        : CatalogEntity(
            '${artist['id']}',
            '${artist['name']}',
            kind: EntityKind.artist,
          );
  }

  Future<List<Track>> _radio(String id) async => parseCatalog(
    await _request('next', {
      'videoId': id,
      'playlistId': 'RDAMVM$id',
      'isAudioOnly': true,
    }),
    'radio',
    seed: id,
  ).tracks;

  /// The audio release of the song in a music video: by the same artist, or
  /// for a lyric video, cover or opening that a fan put up, by whoever sings
  /// what its title names.
  Future<Track?> _audioOf(Track video) async {
    String plain(String title) => searchWords(
      title.replaceAll(RegExp(r'\([^)]*\)|\[[^\]]*\]'), ' '),
    ).join(' ');
    final artists = artistKeys(video).toSet(), title = plain(video.title);
    final query = '$title ${video.artist}';
    if (artists.isEmpty || title.isEmpty || query.length > 500) return null;
    final songs = (await search(query)).tracks
        .where((t) => t.officialAudio && artistKeys(t).any(artists.contains))
        .toList();
    // Their best-known recording rather than a remix.
    final own =
        songs.where((t) => plain(t.title) == title).firstOrNull ??
        songs.firstOrNull;
    if (own != null) return own;
    // Such a title often says more than the song: 'Show - Opening - Song'.
    String song(String part) =>
        plain(part).split(' ').where((w) => !_aboutVideo.contains(w)).join(' ');
    final parts = {
      title,
      for (final p in video.title.split(RegExp(r'\s[-–—:]+\s|[|｜•]')))
        if (song(p) case final words when words.contains(' ')) words,
    };
    final found = await Future.wait(parts.take(4).map(search));
    // The most words in common, and the fewest that the video does not have.
    // Brackets count here: '(From "Show")' tells the right one.
    final words = searchWords(video.title).toSet();
    int fit(Track t) {
      final name = searchWords(t.title).toSet();
      return 2 * name.where(words.contains).length -
          name.length +
          searchWords(t.artist).toSet().where(words.contains).length;
    }

    Track? best;
    for (final t in found.expand((page) => page.tracks)) {
      if (t.officialAudio && fit(t) > (best == null ? 0 : fit(best))) best = t;
    }
    return best;
  }

  Future<List<Json>> streams(String id, CancelToken token) async {
    final data = await _request('player', {'videoId': id}, token: token);
    return rows(object(data['streamingData'])['adaptiveFormats']);
  }
}

typedef ExtractAudio =
    Future<List<Json>> Function(String videoId, CancelToken token);

class StreamResolver implements SourceResolver {
  final ExtractAudio extract;
  final int Function() now;
  final _cache = <String, ({int created, int expires, AudioSource source})>{};

  /// Songs YouTube firmly refused, and when. Looked up ahead of time, the
  /// queue then skips one without a silence.
  final _refused = <String, ({int at, NotPlayable error})>{};
  StreamResolver(this.extract, {int Function()? now})
    : now = now ?? (() => DateTime.now().millisecondsSinceEpoch);
  @override
  Future<AudioSource> resolve(
    Track track,
    Quality quality,
    CancelToken token, {
    bool refresh = false,
  }) async {
    if (token.isCancelled) throw token.cancelError!;
    if (track.live)
      return AudioSource(
        Uri.parse(track.url),
        live: true,
        label: 'Live radio',
        bitrate: integer(track.radio?['bitrate']),
        mimeType: track.radio?['hls'] == true ? 'application/x-mpegURL' : '',
      );
    if (track.source == 'podcast')
      return AudioSource(
        Uri.parse(track.url),
        label: track.recitation == null
            ? 'Original podcast audio'
            : 'mp3quran.net',
      );
    if (track.source != 'youtube') throw UnsupportedError(track.source);
    final key = '${track.id}:${quality.name}', entry = _cache[key];
    if (!refresh &&
        entry != null &&
        now() >= entry.created &&
        now() < entry.expires)
      return entry.source;
    if (_refused[track.id] case final no?
        when !refresh && now() >= no.at && now() < no.at + 600000) {
      throw no.error;
    }
    final List<Json> formats;
    try {
      formats = await extract(track.id, token);
    } on NotPlayable catch (e) {
      if (!e.forNow) {
        if (_refused.length >= 128) _refused.remove(_refused.keys.first);
        _refused[track.id] = (at: now(), error: e);
      }
      rethrow;
    }
    _refused.remove(track.id);
    if (token.isCancelled) throw token.cancelError!;
    final choices =
        <({Uri uri, int rate, Map<String, String> headers, Json format})>[];
    for (final f in formats) {
      final uri = Uri.tryParse((f['url'] ?? '').toString());
      if (uri == null ||
          uri.scheme != 'https' ||
          uri.host.isEmpty ||
          !(f['mimeType'] ?? '').toString().startsWith('audio/'))
        continue;
      choices.add((
        uri: uri,
        rate: integer(f['averageBitrate'] ?? f['bitrate']) ~/ 1000,
        headers: {
          for (final e in object(f['httpHeaders']).entries)
            if (e.value is String) e.key: e.value as String,
        },
        format: f,
      ));
    }
    if (choices.isEmpty) throw StateError('No direct HTTPS audio stream');
    int rank(int n) => n > 0 ? n : 0x7fffffff;
    choices.sort((a, b) => rank(a.rate).compareTo(rank(b.rate)));
    final preferred = choices
        .where((c) => c.rate > 0 && c.rate <= quality.cap)
        .lastOrNull;
    final choice = preferred ?? choices.first;
    final name = quality.name;
    final label = name[0].toUpperCase() + name.substring(1);
    final rate = choice.rate > 0
        ? '${choice.rate} kbps'
        : 'bitrate unavailable';
    final itag = choice.uri.queryParameters['itag'];
    final source = AudioSource(
      choice.uri,
      bitrate: choice.rate,
      fallback: preferred == null,
      headers: choice.headers,
      mimeType: '${choice.format['mimeType'] ?? ''}',
      client: '${choice.format['client'] ?? ''}',
      sampleRate: int.tryParse('${choice.format['audioSampleRate']}') ?? 0,
      channels: integer(choice.format['audioChannels']),
      loudness: switch (choice.format['loudnessDb']) {
        final num v when v.isFinite => v.toDouble(),
        _ => null,
      },
      itag: int.tryParse(itag ?? '') ?? 0,
      cacheKey: itag == null
          ? ''
          : '${track.id}:$itag:${choice.uri.queryParameters['clen'] ?? choice.rate}',
      label:
          '$label · $rate' +
          (preferred == null && quality != Quality.ultra
              ? ' · requested cap unavailable; lowest source'
              : ''),
    );
    final created = now(), expire = choice.uri.queryParameters['expire'];
    final expires = expire == null
        ? created + 600000
        : min(created + 600000, (int.tryParse(expire) ?? 0) * 1000 - 120000);
    _cache.remove(key);
    if (_cache.length >= 128) _cache.remove(_cache.keys.first);
    _cache[key] = (created: created, expires: expires, source: source);
    return source;
  }
}

// ---------------------------------------------------------------------------
// Discovery pages: home, genres, album, artist and playlist.

enum EntityKind { album, artist, playlist, genre, other }

/// A browsable card (album, artist, playlist or genre) on a discovery page.
class CatalogEntity {
  final String id, title, subtitle, thumbnail, params;
  final EntityKind kind;
  final int color;
  const CatalogEntity(
    this.id,
    this.title, {
    this.subtitle = '',
    this.thumbnail = '',
    this.kind = EntityKind.other,
    this.params = '',
    this.color = 0,
  });
  Json toJson() => {
    'id': id,
    'title': title,
    'subtitle': subtitle,
    'thumbnail': thumbnail,
    'kind': kind.name,
    if (params.isNotEmpty) 'params': params,
    if (color != 0) 'color': color,
  };
  factory CatalogEntity.fromJson(Json j) => CatalogEntity(
    (j['id'] ?? '').toString(),
    (j['title'] ?? '').toString(),
    subtitle: (j['subtitle'] ?? '').toString(),
    thumbnail: (j['thumbnail'] ?? '').toString(),
    kind:
        EntityKind.values.where((k) => k.name == j['kind']).firstOrNull ??
        EntityKind.other,
    params: (j['params'] ?? '').toString(),
    color: integer(j['color']),
  );
}

/// Breeze's own genre: YouTube Music has none for anime. See `animePage`.
const animeGenre = CatalogEntity(
  'breeze-anime',
  'Anime',
  kind: EntityKind.genre,
  color: 0xDA447A,
);

class CatalogSection {
  final String title;
  final List<Track> tracks;
  final List<CatalogEntity> entities;
  const CatalogSection(this.title, this.tracks, this.entities);
  bool get isEmpty => tracks.isEmpty && entities.isEmpty;
}

class AlbumPage {
  final String id, title, artist, artistId, subtitle, thumbnail;
  final List<Track> tracks;
  final List<CatalogSection> related;
  const AlbumPage({
    required this.id,
    required this.title,
    required this.artist,
    this.artistId = '',
    this.subtitle = '',
    this.thumbnail = '',
    this.tracks = const [],
    this.related = const [],
  });
}

class ArtistPage {
  final String id, name, thumbnail, description;
  final List<Track> topSongs;
  final List<CatalogSection> sections;
  const ArtistPage({
    required this.id,
    required this.name,
    this.thumbnail = '',
    this.description = '',
    this.topSongs = const [],
    this.sections = const [],
  });
}

class PlaylistPage {
  final String id, title, subtitle, thumbnail;
  final List<Track> tracks;
  const PlaylistPage({
    required this.id,
    required this.title,
    this.subtitle = '',
    this.thumbnail = '',
    this.tracks = const [],
  });
}

/// `best` is the id of the artist or album shown as the top result.
typedef SearchOverview = ({
  Track? top,
  String best,
  List<Json> artists,
  List<Json> albums,
});

const SearchOverview emptyOverview = (
  top: null,
  best: '',
  artists: [],
  albums: [],
);

SearchOverview parseOverview(Json page) {
  final card = parseCatalog(page, 'top');
  final first = card.entities.firstOrNull;
  final ordered = [
    // The highlighted artist or album.
    ?first,
    ...parseCatalog(
      page,
      'overview',
    ).entities.where((e) => e['id'] != first?['id']),
  ];
  List<Json> of(String prefix) => [
    for (final e in ordered)
      if ('${e['id']}'.startsWith(prefix)) e,
  ];
  final top = card.tracks.firstOrNull;
  return (
    top: top?.kind == 'music' ? top : null,
    best: '${first?['id'] ?? ''}',
    artists: of('UC'),
    albums: of('MPRE'),
  );
}

/// Upsizes Google/YouTube Music artwork URLs (`=w60-h60...`, `=s60...`,
/// `default.jpg`/`mqdefault.jpg`) for crisp cover art across cards and players.
String largeArt(String url, [int size = 544]) {
  if (url.isEmpty) return url;
  if (url.contains('googleusercontent.com') || url.contains('ggpht.com')) {
    if (RegExp(r'=w\d+-h\d+').hasMatch(url)) {
      return url.replaceFirst(RegExp(r'=w\d+-h\d+'), '=w$size-h$size');
    }
    if (RegExp(r'=s\d+').hasMatch(url)) {
      return url.replaceFirst(RegExp(r'=s\d+'), '=s$size');
    }
  }
  if (url.contains('i.ytimg.com/vi/')) {
    return url.replaceFirstMapped(
      RegExp(r'/(?:default|mqdefault)\.jpg(\?|$)'),
      (m) => '/hqdefault.jpg${m[1] ?? ''}',
    );
  }
  return url;
}

final _videoStill = RegExp(
  r'^https://(?:i\d?\.ytimg\.com|img\.youtube\.com)/vi(?:_webp)?/([\w-]{11})/',
);

/// The still of a video without black bars: the small one, which every video
/// has, or the sharp one, which some old videos lack. Null for other pictures.
String? videoStill(String url, {required bool small}) {
  final id = _videoStill.firstMatch(url)?[1];
  return id == null
      ? null
      : 'https://i.ytimg.com/vi/$id/${small ? 'mqdefault' : 'hq720'}.jpg';
}

String _lastUrl(Object? thumb) {
  final all = _walk(
    thumb,
  ).where((j) => j['url'] is String).map((j) => j['url'] as String).toList();
  return all.isEmpty ? '' : all.last;
}

EntityKind _kind(String id, String pageType) {
  if (id.startsWith('MPRE') || pageType.contains('ALBUM'))
    return EntityKind.album;
  if (id.startsWith('UC') || pageType.contains('ARTIST'))
    return EntityKind.artist;
  if (id.startsWith('VL') || pageType.contains('PLAYLIST'))
    return EntityKind.playlist;
  return EntityKind.other;
}

List<CatalogEntity> _entities(Object? shelf) {
  final out = <CatalogEntity>[];
  final seen = <String>{};
  for (final item in rows(
    object(shelf)['contents'] ?? object(shelf)['items'],
  )) {
    final r = object(
      item['musicTwoRowItemRenderer'] ??
          item['musicResponsiveListItemRenderer'],
    );
    if (r.isEmpty) continue;
    final browse = object(object(r['navigationEndpoint'])['browseEndpoint']);
    final id = (browse['browseId'] ?? '').toString();
    if (id.isEmpty || !seen.add(id)) continue;
    final flex = rows(r['flexColumns'])
        .map(
          (c) => object(c['musicResponsiveListItemFlexColumnRenderer'])['text'],
        )
        .toList();
    final title = _text(r['title'] ?? flex.firstOrNull).trim();
    if (title.isEmpty) continue;
    final subtitle = r['subtitle'] != null
        ? _text(r['subtitle'])
        : flex.skip(1).map(_text).where((s) => s.isNotEmpty).join(' • ');
    out.add(
      CatalogEntity(
        id,
        title,
        subtitle: subtitle.trim(),
        thumbnail: largeArt(_lastUrl(r['thumbnailRenderer'] ?? r['thumbnail'])),
        kind: _kind(id, _find(browse, 'pageType')),
      ),
    );
  }
  return out;
}

String _shelfTitle(Json shelf) {
  final header = object(shelf['header']);
  return _text(
    object(header['musicCarouselShelfBasicHeaderRenderer'])['title'] ??
        object(header['gridHeaderRenderer'])['title'] ??
        shelf['title'],
  ).trim();
}

/// Every shelf on a browse page as a titled section of tracks and cards.
List<CatalogSection> parseSections(Json page, {String filter = 'browse'}) {
  final out = <CatalogSection>[];
  for (final node in _walk(page)) {
    for (final key in const [
      'musicCarouselShelfRenderer',
      'musicShelfRenderer',
      'musicPlaylistShelfRenderer',
      'gridRenderer',
    ]) {
      final shelf = object(node[key]);
      if (shelf.isEmpty) continue;
      final section = CatalogSection(
        _shelfTitle(shelf),
        parseCatalog({
          'contents': shelf['contents'] ?? shelf['items'],
        }, filter).tracks,
        _entities(shelf),
      );
      if (!section.isEmpty) out.add(section);
    }
  }
  return out;
}

Json _header(Json page) {
  for (final node in _walk(page)) {
    for (final key in const [
      'musicResponsiveHeaderRenderer',
      'musicImmersiveHeaderRenderer',
      'musicVisualHeaderRenderer',
      'musicDetailHeaderRenderer',
    ]) {
      if (node[key] is Json) return node[key] as Json;
    }
  }
  return const {};
}

Track _withArt(
  Track t,
  String art, {
  Json? album,
  String? artist,
  String artistId = '',
}) {
  final j = t.toJson();
  if (art.isNotEmpty) j['thumbnail'] = art;
  if (album != null && j['catalog'] is Json)
    (j['catalog'] as Json)['album'] = album;
  if (artist != null && artist.isNotEmpty && t.artist == 'YouTube Music')
    j['artist'] = artist;
  // An album's songs do not repeat whose album it is.
  if (artistId.isNotEmpty &&
      j['artist'] == artist &&
      j['catalog'] is Json &&
      artistKeys(t).every((k) => !k.startsWith('id:')))
    (j['catalog'] as Json)['artists'] = [
      {'id': artistId, 'name': artist},
    ];
  return Track.fromJson(j);
}

final _ownPlaylists = filters['playlists']!,
    _listenerPlaylists = filters['listener playlists']!;

RegExp _word(String words) => RegExp('\\b(?:$words)\\b', caseSensitive: false);
final _opening = _word('openings?|ops?'),
    _ending = _word('endings?|eds?'),
    _anime = _word('anime|anison'),
    _biggest = _word('big|biggest'),
    _hidden = _word('underrated|hidden gems?'),
    _adult = _word('hentai|ecchi|nsfw|r-?18');

extension CatalogDiscovery on Catalog {
  /// YouTube Music home shelves (anonymous, region from the request).
  Future<List<CatalogSection>> home({CancelToken? token, int pages = 3}) async {
    var raw = await browseRaw('FEmusic_home', token: token);
    final out = parseSections(raw);
    for (var i = 1; i < pages; i++) {
      final next = _find(
        _walk(raw).where((j) => j['nextContinuationData'] is Json).firstOrNull,
        'continuation',
      );
      if (next.isEmpty) break;
      raw = await _request(
        'browse',
        const {},
        continuation: next,
        token: token,
      );
      out.addAll(parseSections(raw));
    }
    return out;
  }

  /// What [country] plays most today, and its most played artists.
  Future<({List<Track> songs, List<CatalogEntity> artists})> charts(
    String country, {
    CancelToken? token,
  }) async {
    final page = await _request('browse', {
      'browseId': 'FEmusic_charts',
      'formData': {
        'selectedValues': [country],
      },
    }, token: token);
    final all = [for (final s in parseSections(page)) ...s.entities];
    final lists = all.where((e) => e.kind == EntityKind.playlist).toList();
    final daily =
        lists.where((e) => e.title.startsWith('Daily top music')).firstOrNull ??
        lists.lastOrNull;
    return (
      songs: daily == null
          ? const <Track>[]
          : (await playlist(daily.id, limit: 20, token: token)).tracks,
      artists: [
        for (final e in all)
          if (e.kind == EntityKind.artist) e,
      ],
    );
  }

  /// Moods & genres tiles. Each tile opens with [genre].
  Future<List<CatalogEntity>> genres({CancelToken? token}) async {
    final page = await browseRaw('FEmusic_moods_and_genres', token: token);
    final out = <CatalogEntity>[];
    for (final node in _walk(page)) {
      final b = object(node['musicNavigationButtonRenderer']);
      if (b.isEmpty) continue;
      final browse = object(object(b['clickCommand'])['browseEndpoint']);
      final id = (browse['browseId'] ?? '').toString();
      final title = _text(b['buttonText']).trim();
      if (id.isEmpty || title.isEmpty) continue;
      out.add(
        CatalogEntity(
          id,
          // The one name shortened on purpose; its page stays the same.
          RegExp(
                r'^country (and|&) americana$',
                caseSensitive: false,
              ).hasMatch(title)
              ? 'Country'
              : title,
          kind: EntityKind.genre,
          params: (browse['params'] ?? '').toString(),
          color: integer(object(b['solid'])['leftStripeColor']),
        ),
      );
    }
    return out;
  }

  Future<List<CatalogSection>> genre(
    CatalogEntity tile, {
    CancelToken? token,
  }) async => parseSections(
    await browseRaw(
      tile.id,
      params: tile.params.isEmpty ? null : tile.params,
      token: token,
    ),
  );

  /// The page of [animeGenre]: openings, endings, songs everyone knows, good
  /// ones few know and YouTube Music's own anime playlists. Titles are English, to be translated.
  Future<List<CatalogSection>> animePage({CancelToken? token}) async {
    Object? problem;
    Future<List<CatalogEntity>> playlists(String query, String params) async {
      try {
        final page = await _request('search', {
          'query': query,
          'params': params,
        }, token: token);
        return [
          for (final s in parseSections(page))
            for (final e in s.entities)
              if (e.kind == EntityKind.playlist) e,
        ];
      } catch (e) {
        problem = e;
        return const [];
      }
    }

    final found = await Future.wait([
      playlists('anime openings', _listenerPlaylists),
      playlists('anime endings', _listenerPlaylists),
      playlists('anime', _ownPlaylists),
      playlists('anime openings', _ownPlaylists),
      playlists('anime classics openings', _listenerPlaylists),
      playlists('underrated anime openings', _listenerPlaylists),
      playlists('underrated anime songs', _listenerPlaylists),
    ]);
    final seen = <String>{};
    // A search also returns lists that have little to do with it.
    List<CatalogEntity> shelf(
      Iterable<CatalogEntity> from,
      bool Function(CatalogEntity) fits,
    ) => [
      for (final e in from)
        if (fits(e) && !_adult.hasMatch(e.title) && seen.add(e.id)) e,
    ].take(12).toList();
    bool popular(CatalogEntity e) => parsePlays(e.subtitle) >= 100000;
    bool opens(CatalogEntity e) => _opening.hasMatch(e.title);
    bool ends(CatalogEntity e) => _ending.hasMatch(e.title);
    // Nobody's lists of these are watched by millions, that is the point.
    final gems = shelf(
      found[5].followedBy(found[6]),
      (e) => _hidden.hasMatch(e.title) && parsePlays(e.subtitle) >= 1000,
    );
    final openings = shelf(
      found[0].followedBy(found[4]),
      (e) => popular(e) && opens(e) && !ends(e),
    );
    final endings = [
      ...shelf(found[1], (e) => popular(e) && ends(e) && !opens(e)),
      ...shelf(found[1], (e) => popular(e) && ends(e)),
    ].take(12).toList();
    final own = shelf(
      found[2].followedBy(found[3]),
      (e) => _anime.hasMatch(e.title),
    );
    final hits =
        own.where((e) => _biggest.hasMatch(e.title)).firstOrNull ??
        own.firstOrNull;
    var songs = const <Track>[];
    if (hits != null) {
      try {
        songs = (await playlist(hits.id, limit: 100, token: token)).tracks;
      } catch (e) {
        problem = e;
      }
    }
    final out = [
      CatalogSection('Openings', const [], openings),
      CatalogSection('Endings', const [], endings),
      CatalogSection('Iconic songs', songs, const []),
      CatalogSection('Hidden gems', const [], gems),
      CatalogSection('Anime playlists', const [], [
        ?hits,
        ...own.where((e) => e != hits),
      ]),
    ].where((s) => !s.isEmpty).toList();
    if (out.isEmpty && problem != null) throw problem!;
    return out;
  }

  Future<AlbumPage> album(String id, {CancelToken? token}) async {
    final page = await browseRaw(id, token: token);
    final h = _header(page);
    final title = _text(h['title']).trim();
    final strap = h['straplineTextOne'] ?? h['subtitle'];
    final artistRun = rows(
      object(strap)['runs'],
    ).where((r) => _find(r, 'browseId').startsWith('UC')).firstOrNull;
    final artist = artistRun == null
        ? _text(strap).split('•').first.trim()
        : (artistRun['text'] ?? '').toString();
    final art = largeArt(_lastUrl(h['thumbnail']));
    final sections = parseSections(page, filter: 'songs');
    final main = sections.where((s) => s.tracks.isNotEmpty).firstOrNull;
    final albumRef = {'id': id, 'title': title};
    return AlbumPage(
      id: id,
      title: title.isEmpty ? 'Album' : title,
      artist: artist,
      artistId: artistRun == null ? '' : _find(artistRun, 'browseId'),
      subtitle: [
        _text(h['subtitle']),
        _text(h['secondSubtitle']),
      ].where((s) => s.trim().isNotEmpty).join(' · '),
      thumbnail: art,
      tracks: [
        for (final t in main?.tracks ?? const <Track>[])
          _withArt(
            t,
            art,
            album: albumRef,
            artist: artist,
            artistId: artistRun == null ? '' : _find(artistRun, 'browseId'),
          ),
      ],
      related: [
        for (final s in sections)
          if (s != main) s,
      ],
    );
  }

  Future<ArtistPage> artist(String id, {CancelToken? token}) async {
    final page = await browseRaw(id, token: token);
    final h = _header(page);
    final sections = parseSections(page);
    final top = sections
        .where((s) => s.tracks.isNotEmpty && s.entities.isEmpty)
        .firstOrNull;
    return ArtistPage(
      id: id,
      name: _text(h['title']).trim(),
      thumbnail: largeArt(_lastUrl(h['thumbnail'])),
      description: _text(h['description']).trim(),
      topSongs: top?.tracks ?? const [],
      sections: [
        for (final s in sections)
          if (s != top) s,
      ],
    );
  }

  /// A public playlist with continuation paging, capped at [limit] tracks.
  Future<PlaylistPage> playlist(
    String id, {
    int limit = 500,
    CancelToken? token,
  }) async {
    final browseId = id.startsWith('VL') ? id : 'VL$id';
    final first = await browseRaw(browseId, token: token);
    final h = _header(first);
    final tracks = <Track>[], ids = <String>{};
    var page = parseCatalog(first, 'browse');
    for (var i = 0; i < 20; i++) {
      for (final t in page.tracks) {
        if (tracks.length < limit && ids.add(t.id)) tracks.add(t);
      }
      final next = page.continuation;
      if (next == null || tracks.length >= limit) break;
      page = parseCatalog(
        await _request('browse', const {}, continuation: next, token: token),
        'browse',
      );
      if (page.tracks.isEmpty) break;
    }
    return PlaylistPage(
      id: browseId.substring(2),
      title: _text(h['title']).trim().isEmpty
          ? 'Playlist'
          : _text(h['title']).trim(),
      subtitle: [
        _text(h['subtitle']),
        _text(h['secondSubtitle']),
      ].where((s) => s.trim().isNotEmpty).join(' · '),
      thumbnail: largeArt(_lastUrl(h['thumbnail'])),
      tracks: tracks,
    );
  }

  /// YouTube Music's own podcast page: popular shows and episodes, and then
  /// episodes by theme. A theme with next to nothing in it is left out.
  Future<List<CatalogSection>> podcasts({CancelToken? token}) async => [
    for (final s in parseSections(
      await browseRaw('FEmusic_podcasts', token: token),
    ))
      if (s.title.isNotEmpty && s.tracks.length + s.entities.length >= 4) s,
  ].take(30).toList();

  /// One show and its newest episodes. [id] starts with `MPSP`.
  Future<
    ({
      String title,
      String author,
      String description,
      String image,
      List<Track> episodes,
    })
  >
  podcastShow(String id, {int limit = 60, CancelToken? token}) async {
    final first = await browseRaw(id, token: token);
    final h = _header(first), title = _text(h['title']).trim();
    final episodes = <String, Track>{};
    var page = parseCatalog(first, 'browse');
    while (true) {
      final before = episodes.length;
      for (final t in page.tracks) {
        if (t.kind == 'podcasts') {
          episodes[t.id] ??= Track.fromJson({
            ...t.toJson(),
            if (title.isNotEmpty) 'artist': title,
            'podcast': {
              'provider': 'youtube-music',
              'evidence': 'catalog-episode',
              'show': {'id': id, 'title': title},
            },
          });
        }
      }
      final next = page.continuation;
      // Nothing new on it: the end, or the same page again.
      if (next == null ||
          episodes.length == before ||
          episodes.length >= limit) {
        break;
      }
      page = parseCatalog(
        await _request('browse', const {}, continuation: next, token: token),
        'browse',
      );
    }
    if (title.isEmpty || episodes.isEmpty) {
      throw const FormatException('No podcast there');
    }
    return (
      title: title,
      author: _text(h['straplineTextOne']).trim(),
      description: _text(
        object(
          object(h['description'])['musicDescriptionShelfRenderer'],
        )['description'],
      ).trim(),
      image: _lastUrl(h['thumbnail']),
      episodes: episodes.values.toList(),
    );
  }

  /// Metadata for a single video (used by YouTube URL import).
  Future<Track?> video(String id, {CancelToken? token}) async {
    final player = await _request('player', {'videoId': id}, token: token);
    final details = object(player['videoDetails']);
    if (details['videoId'] != id) return null;
    return Track.fromJson({
      'id': id,
      'title': details['title'] ?? 'YouTube video',
      'artist': details['author'] ?? 'YouTube',
      'duration': int.tryParse('${details['lengthSeconds']}') ?? 0,
      'thumbnail': 'https://i.ytimg.com/vi/$id/hqdefault.jpg',
    });
  }
}
