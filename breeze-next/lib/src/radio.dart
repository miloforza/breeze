import 'dart:async';
import 'package:dio/dio.dart';
import 'json.dart';
import 'models.dart';

/// Whether [t] can play here. Android refuses streams without encryption.
bool playsHere(Track t, {required bool secureOnly}) =>
    !secureOnly || t.url.startsWith('https://');

/// The station at [url], typed in by hand.
Track customStation(String url, {String name = ''}) {
  final typed = url.trim(), whole = typed.contains('://');
  if (typed.contains(RegExp(r'\s')) || !whole && !typed.contains('.')) {
    throw const FormatException('Not an address');
  }
  final clean = streamUrl(whole ? typed : 'https://$typed');
  final u = Uri.parse(clean);
  return Track.fromJson({
    'id': stationId(clean),
    'title': name.trim().isEmpty ? u.host : name.trim(),
    'artist': name.trim().isEmpty ? '' : u.host,
    'source': 'radio',
    'mediaUrl': clean,
    'radio': {
      'custom': true,
      if (u.path.toLowerCase().endsWith('.m3u8')) 'hls': true,
    },
  });
}

/// One row of the directory as something to play; null when it cannot be.
Track? stationTrack(Json row) {
  try {
    final resolved = '${row['url_resolved'] ?? ''}';
    final url = streamUrl(resolved.isEmpty ? '${row['url'] ?? ''}' : resolved);
    // The directory is open to anyone; an address inside someone's own
    // network is never a radio station.
    if (!_public.hasMatch(Uri.parse(url).host) ||
        _private.hasMatch(Uri.parse(url).host)) {
      return null;
    }
    final name = '${row['name'] ?? ''}'.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (name.isEmpty) return null;
    final country = '${row['countrycode'] ?? ''}'.toUpperCase();
    final tags = '${row['tags'] ?? ''}'
        .split(',')
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty && s.length <= 24)
        .take(3)
        .join(', ');
    return Track.fromJson({
      'id': stationId(url),
      'title': name,
      'artist': tags,
      'thumbnail': '${row['favicon'] ?? ''}',
      'source': 'radio',
      'mediaUrl': url,
      'radio': {
        'country': country,
        'tags': tags,
        'codec': '${row['codec'] ?? ''}',
        'bitrate': integer(row['bitrate']),
        'hls': row['hls'] == 1,
        'stationId': '${row['stationuuid'] ?? ''}',
      },
    });
  } on FormatException {
    return null;
  }
}

final _public = RegExp(r'^[-a-zA-Z0-9.]+\.[-a-zA-Z0-9]+$');
final _private = RegExp(
  r'^(127\.|10\.|0\.|192\.168\.|169\.254\.|172\.(1[6-9]|2\d|3[01])\.)|'
  r'\.(localhost|local|internal|home|arpa|onion)$',
);

/// What to look for in the directory. Empty fields do not narrow it down.
typedef StationQuery = ({String name, String country, String tag});

/// [saved] means the directory could not be reached: these are from last time.
typedef StationPage = ({List<Track> stations, bool saved});

/// The community directory at radio-browser.info: several equal servers, any
/// of which may be down. It knows nothing about the listener, and no request
/// here ever goes to YouTube.
class RadioBrowser {
  final Dio http;
  final Future<Json?> Function() load;
  final Future<void> Function(Json) save;

  /// Android refuses streams without encryption.
  final bool secureOnly;
  final int limit;
  final Duration timeout;

  RadioBrowser(
    this.http, {
    required this.load,
    required this.save,
    this.secureOnly = false,
    this.limit = 60,
    this.timeout = const Duration(seconds: 7),
  });

  static const _known = ['de1', 'fi1', 'de2', 'at1'];
  static String _host(String name) => '$name.api.radio-browser.info';

  /// The servers, the one that answered last first.
  List<String> _servers = [for (final s in _known) _host(s)];
  bool _asked = false;

  static const _keep = 12;
  static const _fresh = Duration(minutes: 20);
  final _pages = <String, ({DateTime at, List<Track> stations})>{};
  Json? _saved;

  static String _key(StationQuery q) =>
      '${q.country}|${q.tag}|${q.name}'.toLowerCase();

  Future<Object?> _get(
    String path,
    Map<String, String> query,
    CancelToken? token,
  ) async {
    Object? problem;
    for (final host in [..._servers]) {
      if (token?.isCancelled ?? false) throw token!.cancelError!;
      try {
        final response = await http
            .getUri<Object?>(
              Uri.https(host, path, query),
              cancelToken: token,
              options: Options(
                headers: {'User-Agent': 'Breeze'},
                responseType: ResponseType.json,
              ),
            )
            .timeout(timeout);
        if (response.data is! List) throw const FormatException('Bad answer');
        _servers = [host, ..._servers.where((s) => s != host)];
        return response.data;
      } catch (e) {
        if (token?.isCancelled ?? false) rethrow;
        problem = e;
      }
    }
    throw problem ?? StateError('No radio server');
  }

  /// Servers come and go; the directory lists the ones that run today. Asked
  /// once, and only after a known one answered.
  void _learnServers() {
    if (_asked) return;
    _asked = true;
    unawaited(
      _get('/json/servers', const {}, null).then((found) {
        final names = {
          for (final s in rows(found))
            if ('${s['name']}'.endsWith('.api.radio-browser.info'))
              '${s['name']}',
        };
        _servers = {..._servers, ...names}.take(8).toList();
      }).catchError((Object _) {}),
    );
  }

  Future<StationPage> stations(StationQuery q, {CancelToken? token}) async {
    final key = _key(q), known = _pages[key];
    if (known != null && DateTime.now().difference(known.at) < _fresh) {
      return (stations: known.stations, saved: false);
    }
    try {
      final found = await _get('/json/stations/search', {
        if (q.name.trim().isNotEmpty) 'name': clip(q.name.trim(), 100),
        if (q.country.isNotEmpty) 'countrycode': q.country,
        if (q.tag.isNotEmpty) 'tag': q.tag,
        'hidebroken': 'true',
        if (secureOnly) 'is_https': 'true',
        'order': 'clickcount',
        'reverse': 'true',
        // Many stations are listed twice.
        'limit': '${limit + limit ~/ 3}',
      }, token);
      final page = _distinct(rows(found));
      if (_pages.length >= _keep) _pages.remove(_pages.keys.first);
      _pages[key] = (at: DateTime.now(), stations: page);
      if (page.isNotEmpty) unawaited(_remember(key, page));
      _learnServers();
      return (stations: page, saved: false);
    } catch (e) {
      if (token?.isCancelled ?? false) rethrow;
      final kept = await _recall(key);
      if (kept.isEmpty) rethrow;
      return (stations: kept, saved: true);
    }
  }

  List<Track> _distinct(List<Json> found) {
    final urls = <String>{}, names = <String>{}, out = <Track>[];
    for (final row in found) {
      final t = stationTrack(row);
      if (t == null || !playsHere(t, secureOnly: secureOnly)) continue;
      final name = '${t.title.toLowerCase()}|${t.radio?['country']}';
      if (!urls.add(t.url) || !names.add(name)) continue;
      out.add(t);
      if (out.length == limit) break;
    }
    return out;
  }

  /// The latest few lists stay on this device, for a day without internet.
  Future<void> _remember(String key, List<Track> page) async {
    final old = object((_saved ??= await load() ?? const {})['pages']);
    final pages = {
      for (final e in old.entries.where((e) => e.key != key).toList().reversed
          .take(3).toList().reversed)
        e.key: e.value,
      key: [for (final t in page.take(40)) t.toJson()],
    };
    _saved = {'pages': pages};
    await save(_saved!).catchError((Object _) {});
  }

  Future<List<Track>> _recall(String key) async {
    try {
      final pages = object((_saved ??= await load() ?? const {})['pages']);
      return [for (final j in rows(pages[key])) Track.fromJson(j)];
    } catch (_) {
      return const [];
    }
  }
}

/// Countries with many stations, by code. Asking the directory for this list
/// would only repeat what rarely changes.
const radioCountries = <(String, String)>[
  ('BR', 'Brazil'),
  ('AR', 'Argentina'),
  ('AU', 'Australia'),
  ('AT', 'Austria'),
  ('BE', 'Belgium'),
  ('BO', 'Bolivia'),
  ('BA', 'Bosnia and Herzegovina'),
  ('BG', 'Bulgaria'),
  ('CA', 'Canada'),
  ('CL', 'Chile'),
  ('CN', 'China'),
  ('CO', 'Colombia'),
  ('HR', 'Croatia'),
  ('CZ', 'Czechia'),
  ('DK', 'Denmark'),
  ('DO', 'Dominican Republic'),
  ('EC', 'Ecuador'),
  ('EE', 'Estonia'),
  ('FI', 'Finland'),
  ('FR', 'France'),
  ('DE', 'Germany'),
  ('GH', 'Ghana'),
  ('GR', 'Greece'),
  ('HU', 'Hungary'),
  ('IN', 'India'),
  ('ID', 'Indonesia'),
  ('IE', 'Ireland'),
  ('IL', 'Israel'),
  ('IT', 'Italy'),
  ('JP', 'Japan'),
  ('KE', 'Kenya'),
  ('KW', 'Kuwait'),
  ('LV', 'Latvia'),
  ('LB', 'Lebanon'),
  ('LT', 'Lithuania'),
  ('MX', 'Mexico'),
  ('MA', 'Morocco'),
  ('NL', 'Netherlands'),
  ('NZ', 'New Zealand'),
  ('NG', 'Nigeria'),
  ('NO', 'Norway'),
  ('PY', 'Paraguay'),
  ('PE', 'Peru'),
  ('PH', 'Philippines'),
  ('PL', 'Poland'),
  ('PT', 'Portugal'),
  ('RO', 'Romania'),
  ('RU', 'Russia'),
  ('RS', 'Serbia'),
  ('SK', 'Slovakia'),
  ('SI', 'Slovenia'),
  ('ZA', 'South Africa'),
  ('KR', 'South Korea'),
  ('ES', 'Spain'),
  ('SE', 'Sweden'),
  ('CH', 'Switzerland'),
  ('TW', 'Taiwan'),
  ('TH', 'Thailand'),
  ('TR', 'Türkiye'),
  ('UG', 'Uganda'),
  ('UA', 'Ukraine'),
  ('AE', 'United Arab Emirates'),
  ('GB', 'United Kingdom'),
  ('US', 'United States'),
  ('UY', 'Uruguay'),
  ('VE', 'Venezuela'),
];

/// Genres as the directory tags them.
const radioTags = <(String, String)>[
  ('news', 'News'),
  ('talk', 'Talk'),
  ('sports', 'Sports'),
  ('pop', 'Pop'),
  ('hits', 'Hits'),
  ('rock', 'Rock'),
  ('classic rock', 'Classic rock'),
  ('sertanejo', 'Sertanejo'),
  ('mpb', 'MPB'),
  ('samba', 'Samba'),
  ('gospel', 'Gospel'),
  ('dance', 'Dance'),
  ('electronic', 'Electronic'),
  ('house', 'House'),
  ('hip hop', 'Hip hop'),
  ('jazz', 'Jazz'),
  ('soul', 'Soul'),
  ('classical', 'Classical'),
  ('country', 'Country'),
  ('reggae', 'Reggae'),
  ('metal', 'Metal'),
  ('chillout', 'Chillout'),
  ('ambient', 'Ambient'),
  ('oldies', 'Oldies'),
  ('1980s', '80s'),
  ('1990s', '90s'),
];
