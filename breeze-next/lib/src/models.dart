import 'dart:convert';
import 'dart:math';
import 'package:crypto/crypto.dart';
import 'interests.dart' show artistKeys;
import 'json.dart';

final videoId = RegExp(r'^[\w-]{11}$');
String mediaHash(String input) =>
    sha256.convert(utf8.encode(input)).toString().substring(0, 32);
String publicUrl(String input) {
  final u = Uri.tryParse(input.trim());
  if (input.length > 2048 ||
      u == null ||
      u.scheme != 'https' ||
      u.userInfo.isNotEmpty ||
      u.port != 443 ||
      !u.host.contains('.') ||
      u.host.endsWith('.') ||
      !RegExp(r'^[-a-z0-9.]+$').hasMatch(u.host) ||
      RegExp(
        r'^[\d.]+$|\.(localhost|local|internal|home|arpa|onion)$',
      ).hasMatch(u.host))
    throw const FormatException('Expected a public HTTPS URL');
  return u
      .replace(path: u.path.isEmpty ? '/' : u.path)
      .removeFragment()
      .toString();
}

bool supportedAudio(String media, String mime) {
  final type = mime.split(';').first.trim().toLowerCase();
  return RegExp(
        r'^(audio/(mpeg|mp3|mp4|x-m4a|m4a|ogg|opus|x-ogg)|application/ogg)$',
      ).hasMatch(type) ||
      (type.isEmpty || type == 'application/octet-stream') &&
          RegExp(
            r'\.(mp3|m4a|mp4|ogg|oga|opus)$',
          ).hasMatch(Uri.parse(media).path.toLowerCase());
}

/// The address of a live stream. Stations use other ports, and some only have
/// http; [Track.live] entries never leave this device, so that is allowed.
String streamUrl(String input) {
  final text = input.trim(), u = Uri.tryParse(text);
  if (text.length > 2048 ||
      u == null ||
      !const ['https', 'http'].contains(u.scheme) ||
      u.host.isEmpty ||
      u.userInfo.isNotEmpty)
    throw const FormatException('Expected a stream address');
  return u
      .replace(path: u.path.isEmpty ? '/' : u.path)
      .removeFragment()
      .toString();
}

String stationId(String url) => 'radio-${mediaHash(url)}';

Json _radio(Json r) => {
  for (final k in ['country', 'tags', 'codec', 'stationId'])
    if (r[k] is String && r[k] != '') k: clip(r[k] as String, 200),
  if (integer(r['bitrate']) > 0) 'bitrate': integer(r['bitrate']),
  if (r['hls'] == true) 'hls': true,
  if (r['custom'] == true) 'custom': true,
};

String _image(String value, bool rss) {
  if (value.isEmpty) return '';
  try {
    final url = publicUrl(value);
    final host = Uri.parse(url).host;
    if (rss ||
        host.endsWith('.ytimg.com') ||
        const {
          'ytimg.com',
          'img.youtube.com',
          'lh3.googleusercontent.com',
          'yt3.googleusercontent.com',
          'lh3.ggpht.com',
          'yt3.ggpht.com',
        }.contains(host))
      return url;
  } on FormatException {
    return '';
  }
  return '';
}

Json? _catalog(Json data) {
  if (data['provider'] != 'youtube-music') return null;
  final album = object(data['album']);
  return {
    'provider': 'youtube-music',
    'artists': [
      for (final a in rows(data['artists']).take(10))
        if (a['name'] is String && (a['name'] as String).trim().isNotEmpty)
          {
            'id': RegExp(r'^UC[\w-]{22}$').hasMatch((a['id'] ?? '').toString())
                ? a['id']
                : '',
            'name': clip((a['name'] as String).trim(), 200),
          },
    ],
    'recordingType': ['audio', 'video'].contains(data['recordingType'])
        ? data['recordingType']
        : 'unknown',
    'evidence':
        [
          'art-track',
          'catalog-song',
          'catalog-video',
        ].contains(data['evidence'])
        ? data['evidence']
        : 'unknown',
    if (RegExp(
          r'^(MPRE[\w-]{4,100}|OLAK[\w-]{8,100})$',
        ).hasMatch((album['id'] ?? '').toString()) &&
        album['title'] is String)
      'album': {
        'id': album['id'],
        'title': clip(album['title'] as String, 300),
      },
    if (data['version'] is String)
      'version': clip(data['version'] as String, 100),
    if (data['explicit'] is bool) 'explicit': data['explicit'],
  };
}

Json? _podcast(Json p, bool rss, String kind) {
  if (rss)
    return {
      for (final k in [
        'feedId',
        'feedUrl',
        'feedTitle',
        'guid',
        'publishedAt',
        'description',
        'mimeType',
        'byteLength',
      ])
        if (p.containsKey(k)) k: p[k],
    };
  if (kind != 'podcasts' ||
      p['provider'] != 'youtube-music' ||
      p['evidence'] != 'catalog-episode')
    return null;
  final show = object(p['show']);
  return {
    'provider': 'youtube-music',
    'evidence': 'catalog-episode',
    if (RegExp(r'^MPSP[\w-]{1,156}$').hasMatch((show['id'] ?? '').toString()) &&
        show['title'] is String)
      'show': {'id': show['id'], 'title': clip(show['title'] as String, 300)},
  };
}

/// The feed recitations from mp3quran.net belong to. They are stored and synced
/// like podcast episodes, which every version of Breeze can play and keep; this
/// address is how this one knows them for what they are.
const quranFeed = 'https://www.mp3quran.net/';
final _recitation = RegExp(r'^([a-z0-9-]{1,60}/r\d{1,2})/(\d{1,3})$');

class Track {
  final String id, title, artist, thumbnail, kind, source, url;
  final num duration;
  final Json? catalog, podcast;

  /// What the radio directory says about a live station.
  final Json? radio;
  const Track._(
    this.id,
    this.title,
    this.artist,
    this.duration,
    this.thumbnail,
    this.source,
    this.kind,
    this.url,
    this.catalog,
    this.podcast, [
    this.radio,
  ]);
  factory Track.fromJson(Json j) {
    final id = j['id'], title = j['title'];
    if (id is! String || title is! String)
      throw const FormatException('Invalid recording');
    if (j['source'] == 'radio') {
      final url = streamUrl((j['mediaUrl'] ?? j['url'] ?? '').toString());
      if (id != stationId(url)) {
        throw const FormatException('Invalid station identity');
      }
      return Track._(
        id,
        clip(title.trim().isEmpty ? 'Radio' : title.trim(), 300),
        clip((j['artist'] ?? '').toString().trim(), 200),
        0,
        _image((j['thumbnail'] ?? '').toString(), true),
        'radio',
        'radio',
        url,
        null,
        null,
        _radio(object(j['radio'])),
      );
    }
    final rss = j['source'] == 'podcast';
    final artist = (j['artist'] ?? '')
        .toString()
        .replaceFirst(RegExp(r'\s+-\s+Topic\s*$', caseSensitive: false), '')
        .trim();
    final length = j['duration'];
    final duration = length is num && length.isFinite && length > 0
        ? length
        : 0;
    final kind = ['music', 'podcasts', 'quran'].contains(j['kind'])
        ? j['kind'] as String
        : 'music';
    final p = object(j['podcast']);
    String url;
    if (rss) {
      url = publicUrl((j['mediaUrl'] ?? j['url'] ?? '').toString());
      final feed = publicUrl((p['feedUrl'] ?? '').toString()),
          guid = (p['guid'] ?? '').toString();
      if (p['feedId'] != 'feed-${mediaHash(feed)}' ||
          id != 'pod-${mediaHash('$feed\n${guid.isEmpty ? url : guid}')}' ||
          !supportedAudio(url, (p['mimeType'] ?? '').toString()))
        throw const FormatException('Invalid podcast identity or format');
    } else if (j['source'] == 'local-demo' &&
        ['first-light', 'slow-orbit', 'afterglow'].contains(id)) {
      return Track._(
        id,
        title,
        'Melo studio',
        36,
        '',
        'local-demo',
        'music',
        '/audio/$id.wav',
        null,
        null,
      );
    } else {
      if (!videoId.hasMatch(id))
        throw const FormatException('Invalid YouTube ID');
      url = 'https://www.youtube.com/watch?v=$id';
    }
    final image = (j['thumbnail'] ?? '').toString();
    return Track._(
      id,
      clip(title, 300),
      clip(artist.isEmpty ? 'YouTube' : artist, 200),
      duration,
      _image(image, rss),
      rss ? 'podcast' : 'youtube',
      !rss
          ? kind
          : p['feedUrl'] == quranFeed
          ? 'quran'
          : 'podcasts',
      url,
      rss ? null : _catalog(object(j['catalog'])),
      _podcast(p, rss, kind),
    );
  }

  /// A radio station: it has no end, no place to seek to, and stays on this
  /// device. Libraries, rooms and other devices never get one.
  bool get live => source == 'radio';

  /// The recording and surah of a recitation whose words are timed. Null for
  /// all else, recitations on YouTube included.
  ({String code, int surah})? get recitation {
    if (kind != 'quran' || source != 'podcast') return null;
    final m = _recitation.firstMatch('${podcast?['guid']}');
    final surah = int.tryParse(m?[2] ?? '') ?? 0;
    return surah < 1 || surah > 114 ? null : (code: m![1]!, surah: surah);
  }

  bool get officialAudio =>
      kind == 'music' &&
      catalog?['provider'] == 'youtube-music' &&
      catalog?['recordingType'] == 'audio' &&
      ['art-track', 'catalog-song'].contains(catalog?['evidence']);
  Json toJson() => {
    'id': id,
    'title': title,
    'artist': artist,
    'duration': duration,
    'thumbnail': thumbnail,
    'url': url,
    'source': source,
    'kind': source == 'podcast' ? 'podcasts' : kind,
    if (catalog != null) 'catalog': catalog,
    if (podcast != null) 'podcast': podcast,
    if (radio != null) 'radio': radio,
    if (source == 'podcast' || live) 'mediaUrl': url,
  };
}

/// An artist's name within [Track.artist]. Without an [id], their page has to be
/// looked up.
typedef ArtistLink = ({int start, int end, String id, String name});

/// The names in [Track.artist] that can lead to an artist's page. A name that
/// the catalogue has no page for is left out, unless it has none at all: a song
/// saved long ago, or from another app, can lack what it would say today.
List<ArtistLink> artistLinks(Track track) {
  final text = track.artist;
  if (track.source != 'youtube' ||
      track.kind != 'music' ||
      const {'', 'youtube', 'youtube music', 'unknown'}.contains(
        text.toLowerCase(),
      )) {
    return const [];
  }
  final artists = rows(track.catalog?['artists']);
  final known = [for (final a in artists) if ('${a['id'] ?? ''}' != '') a];
  if (known.isEmpty) {
    // Whoever put a video up has a channel, not an artist's page.
    if (artists.isNotEmpty && track.catalog?['evidence'] == 'catalog-video') {
      return const [];
    }
    return [(start: 0, end: text.length, id: '', name: text)];
  }
  final links = <ArtistLink>[];
  var at = 0;
  for (final a in artists) {
    final id = '${a['id'] ?? ''}', name = '${a['name'] ?? ''}';
    final start = name.isEmpty ? -1 : text.indexOf(name, at);
    if (start < 0) continue;
    at = start + name.length;
    if (id.isNotEmpty) links.add((start: start, end: at, id: id, name: name));
  }
  // The only artist, under a name that is written another way.
  if (links.isEmpty && artists.length == 1) {
    final only = artists.first;
    return [
      (start: 0, end: text.length, id: '${only['id']}', name: '${only['name']}'),
    ];
  }
  return links;
}

enum Reaction { like, dislike }

enum Scope { catalog, library }

class SearchState {
  final String query, route, filter;
  final Scope scope;
  final String? selection;
  final double scroll;
  final Map<String, double> rowOffsets;
  const SearchState({
    this.query = '',
    this.scope = Scope.catalog,
    this.selection,
    this.scroll = 0,
    this.route = 'search',
    this.filter = '',
    this.rowOffsets = const {},
  });
  Json toJson() => {
    'query': query,
    'scope': scope.name,
    'selection': selection,
    'scroll': scroll,
    'route': route,
    'filter': filter,
    'rowOffsets': rowOffsets,
  };
  factory SearchState.fromJson(Json j) => SearchState(
    query: j['query'] as String,
    scope: Scope.values.byName(j['scope'] as String),
    selection: j['selection'] as String?,
    scroll: (j['scroll'] as num).toDouble(),
    route: j['route'] as String,
    filter: j['filter'] as String,
    rowOffsets: object(
      j['rowOffsets'],
    ).map((k, v) => MapEntry(k, (v as num).toDouble())),
  );
}

class Playlist {
  final String id, name, description;
  final int color;
  final String? kind;
  final List<Track> tracks;
  Playlist(
    this.id,
    this.name, {
    this.description = '',
    this.color = 0,
    this.kind,
    Iterable<Track> tracks = const [],
  }) : tracks = List.unmodifiable(tracks.where((t) => !t.live)) {
    if (id.isEmpty ||
        id.length > 80 ||
        name.length > 100 ||
        this.tracks.length > 10000)
      throw const FormatException('Invalid playlist');
  }
  factory Playlist.fromJson(Json p) {
    if (p['tracks'] is! List || p['id'] is! String || p['name'] is! String)
      throw const FormatException('Invalid playlist');
    return Playlist(
      p['id'] as String,
      p['name'] as String,
      description: (p['description'] ?? '').toString(),
      color: integer(p['color']),
      kind: p['kind'] as String?,
      tracks: (p['tracks'] as List).cast<Json>().map(Track.fromJson),
    );
  }
  Playlist withTracks(Iterable<Track> next) => Playlist(
    id,
    name,
    description: description,
    color: color,
    kind: kind,
    tracks: next,
  );
  Json toJson() => {
    'id': id,
    'name': name,
    'description': description,
    'color': color,
    if (kind != null) 'kind': kind,
    'tracks': tracks.map((t) => t.toJson()).toList(),
  };
}

/// A validated v1 library snapshot. Updates return new snapshots for Riverpod.
/// The songs and lists of a [Library]. A library never changes, a new one takes
/// its place, so each of these is read from the saved form only once.
class _LibraryViews {
  final Json _state;
  _LibraryViews(this._state);

  late final List<Playlist> playlists = List.unmodifiable(
    rows(_state['playlists']).map(Playlist.fromJson),
  );
  late final List<Json> subscriptions = List.unmodifiable(
    rows(copy(object({'all': _state['subscriptions']}))['all']),
  );
  late final List<Track> history = List.unmodifiable(
    rows(_state['history']).map(Track.fromJson),
  );
  late final List<Track> tracks = List.unmodifiable({
    for (final t in [
      ...rows(_state['knownTracks']),
      ...rows(_state['history']),
      for (final p in rows(_state['playlists'])) ...rows(p['tracks']),
    ])
      t['id']: Track.fromJson(t),
  }.values);
  late final Set<String> familiarArtists = () {
    final music = object(object(_state['preferences'])['music']);
    final reactions = object(_state['reactions']);
    final stats = object(_state['listeningStats']);
    return {
      for (final a in music['artists'] as List? ?? const [])
        '$a'.toLowerCase(),
      for (final t in tracks)
        if (reactions[t.id] == 'like' ||
            integer(object(stats[t.id])['seconds']) >= 60)
          ...artistKeys(t),
    };
  }();
}

class Library {
  final _LibraryViews _views;
  final Json _state;
  Library._(this._state, [_LibraryViews? views])
    : _views = views ?? _LibraryViews(_state);
  factory Library.empty() => Library.fromJson({'version': 1, 'playlists': []});
  factory Library.fromJson(Json input) {
    if (input['version'] != 1 ||
        input['playlists'] is! List ||
        (input['playlists'] as List).length > 500)
      throw const FormatException('Unsupported Breeze library');
    final s = <String, dynamic>{
      'version': 1,
      'playlists': (input['playlists'] as List)
          .cast<Json>()
          .map((p) => Playlist.fromJson(p).toJson())
          .toList(),
      for (final key in [
        'settings',
        'preferences',
        'resume',
        'completedEpisodes',
        'dismissedTracks',
        'listeningStats',
        'searchHistory',
      ])
        key: object(input[key]),
      for (final key in ['historyClearedAt', 'searchClearedAt'])
        if (input.containsKey(key)) key: integer(input[key]),
      'reactions': {
        for (final e in object(input['reactions']).entries.take(20000))
          if (['like', 'dislike'].contains(e.value)) e.key: e.value,
      },
      'subscriptions': [
        for (final f in rows(input['subscriptions']).take(60))
          if (f['id'] == 'feed-${mediaHash(publicUrl(f['url'] as String))}')
            {
              for (final k in [
                'id',
                'url',
                'title',
                'author',
                'description',
                'image',
                'episodeCount',
                'etag',
                'lastModified',
                'updatedAt',
                'metadataCached',
              ])
                if (f.containsKey(k)) k: f[k],
            },
      ],
      for (final key in ['knownTracks', 'history'])
        key: [
          for (final t in rows(input[key]).take(key == 'history' ? 100 : 10000))
            Track.fromJson(t).toJson(),
        ],
    };
    s['followedArtists'] = _followed(rows(input['followedArtists']));
    return Library._(copy(s));
  }
  Json toJson() => copy(_state);
  List<Playlist> get playlists => _views.playlists;
  List<Json> get subscriptions => _views.subscriptions;
  List<Track> get history => _views.history;
  Iterable<Track> get tracks => _views.tracks;
  Iterable<Track> search(String query) => tracks.where(
    (t) => '${t.title} ${t.artist}'.toLowerCase().contains(
      query.trim().toLowerCase(),
    ),
  );
  Reaction? reaction(String id) => switch (_state['reactions'][id]) {
    'like' => Reaction.like,
    'dislike' => Reaction.dislike,
    _ => null,
  };
  bool excluded(String id) =>
      reaction(id) == Reaction.dislike ||
      object(_state['dismissedTracks']).containsKey(id);
  Library react(Track t, Reaction? value) {
    if (t.live) return this;
    final s = toJson(), r = object(s['reactions']);
    if (value == null) {
      r.remove(t.id);
    } else {
      r[t.id] = value.name;
    }
    s['knownTracks'] = [
      t.toJson(),
      ...rows(s['knownTracks']).where((x) => x['id'] != t.id).take(9999),
    ];
    return Library._(s);
  }

  static const maxFollowed = 500;

  /// Whether [artist] has a page of their own to look for new music on.
  static bool canFollow(String artist) => artist.startsWith('UC');

  static List<Json> _followed(Iterable<Json> list) {
    final seen = <String>{};
    return [
      for (final a in list)
        if (a case {'id': final String id, 'name': final String name}
            when canFollow(id) && name.trim().isNotEmpty && seen.add(id))
          {'id': id, 'name': clip(name.trim(), 100)},
    ].take(maxFollowed).toList();
  }

  /// The artists followed by hand, the latest first. Kept on this device: the
  /// account does not know them yet, and a sync leaves them alone.
  List<({String id, String name})> get followedArtists => [
    for (final a in rows(_state['followedArtists']))
      (id: a['id'] as String, name: a['name'] as String),
  ];
  bool follows(String artist) =>
      rows(_state['followedArtists']).any((a) => a['id'] == artist);
  Library follow(String id, String name) => Library._({
    ..._state,
    'followedArtists': _followed([
      {'id': id, 'name': name},
      ...rows(_state['followedArtists']),
    ]),
  }, _views);
  Library unfollow(String id) => Library._({
    ..._state,
    'followedArtists': rows(
      _state['followedArtists'],
    ).where((a) => a['id'] != id).toList(),
  }, _views);

  Library hide(String id, int? at) {
    final s = toJson(), d = object(s['dismissedTracks']);
    if (at == null) {
      d.remove(id);
    } else {
      d[id] = at;
    }
    return Library._(s);
  }

  Library savePlaylist(Playlist p) => Library.fromJson({
    ..._state,
    'playlists': [
      for (final old in playlists) (old.id == p.id ? p : old).toJson(),
      if (!playlists.any((x) => x.id == p.id)) p.toJson(),
    ],
  });
  Library removePlaylist(String id) => Library._({
    ..._state,
    'playlists': rows(_state['playlists']).where((p) => p['id'] != id).toList(),
  });
  /// Adds what was just heard to the listening counts, exactly as Breeze
  /// v0.6.89 does, so Cloud Sync can merge both apps. Does nothing when
  /// personalization is off.
  Library recordListening(
    Track t, {
    double seconds = 0,
    bool started = false,
    bool skipped = false,
    bool completed = false,
    required int now,
  }) {
    final heard = seconds.isFinite ? seconds.clamp(0.0, 300.0) : 0.0;
    if (t.live ||
        object(_state['settings'])['personalization'] == false ||
        heard == 0 && !started && !skipped && !completed) {
      return this;
    }
    final stats = object(_state['listeningStats']), old = object(stats[t.id]);
    double number(String key) => switch (old[key]) {
      final num v when v.isFinite && v > 0 => v.toDouble(),
      _ => 0,
    };
    int count(String key, bool more) =>
        min(1000000, integer(old[key]) + (more ? 1 : 0));
    final next = <String, dynamic>{
      ...stats,
      t.id: {
        'seconds': min(1e8, number('seconds') + heard),
        'plays': count('plays', started || integer(old['plays']) == 0 && heard > 0),
        'skips': count('skips', skipped),
        'completions': count('completions', completed),
        'lastPlayed': now,
        'kind': t.kind,
      },
    };
    if (next.length > 5000) {
      final oldest = next.keys.reduce(
        (a, b) =>
            integer(object(next[a])['lastPlayed']) <=
                integer(object(next[b])['lastPlayed'])
            ? a
            : b,
      );
      next.remove(oldest);
    }
    final known = rows(_state['knownTracks']);
    // Taste needs the artist long after a song has left the history.
    final isNew = old.isEmpty && !known.any((x) => x['id'] == t.id);
    return Library._({
      ..._state,
      'listeningStats': next,
      if (isNew) 'knownTracks': [...known.take(9999), t.toJson()],
    }, isNew ? null : _views);
  }

  /// How much each song was heard, by its id.
  Json get listening => object(_state['listeningStats']);

  Json get _settings => object(_state['settings']);
  bool get personalized => _settings['personalization'] != false;

  /// Whether suggestions may include songs heard before.
  bool get allowRepeats => _settings['allowRepeats'] != false;

  /// How adventurous suggestions are: `familiar`, `balanced` or `discover`.
  String get discovery => switch (_settings['discovery']) {
    'familiar' => 'familiar',
    'discover' => 'discover',
    _ => 'balanced',
  };

  /// What was picked by hand: `genres` or `artists`.
  List<String> interests(String field) => [
    for (final x
        in object(object(_state['preferences'])['music'])[field] as List? ??
            const [])
      '$x',
  ];
  bool played(String id) =>
      integer(object(object(_state['listeningStats'])[id])['plays']) > 0;

  /// Artists picked, liked or listened to for a while.
  Set<String> get familiarArtists => _views.familiarArtists;

  Library withSetting(String key, Object value) => Library._({
    ..._state,
    'settings': {..._settings, key: value},
  });

  Library withInterests({
    required Iterable<String> genres,
    required Iterable<String> artists,
  }) {
    final preferences = object(_state['preferences']);
    final names = <String, String>{
      for (final a in artists.map((a) => clip(a.trim(), 100)))
        if (a.isNotEmpty) a.toLowerCase(): a,
    };
    return Library._({
      ..._state,
      'preferences': {
        ...preferences,
        'music': {
          ...object(preferences['music']),
          'genres': genres.toSet().take(20).toList(),
          'artists': names.values.take(20).toList(),
        },
      },
    });
  }

  /// Forgets what was picked. The marks tell the account and the other devices
  /// to forget it too, instead of bringing it back.
  Library clear({
    bool listening = false,
    bool searches = false,
    bool interests = false,
    bool dislikes = false,
    required int now,
  }) => Library._({
    ..._state,
    if (listening) ...{
      'history': <Json>[],
      'listeningStats': <String, dynamic>{},
      'historyClearedAt': now,
    },
    if (searches) ...{
      'searchHistory': <String, dynamic>{},
      'searchClearedAt': now,
    },
    if (interests) 'preferences': <String, dynamic>{},
    if (dislikes) ...{
      'reactions': {
        for (final e in object(_state['reactions']).entries)
          if (e.value != 'dislike') e.key: e.value,
      },
      'dismissedTracks': <String, dynamic>{},
    },
  });

  Library recordPlay(Track t) => t.live
      ? this
      : Library._({
          ..._state,
          'history': [
            t.toJson(),
            ...rows(_state['history']).where((x) => x['id'] != t.id).take(99),
          ],
        });
}
