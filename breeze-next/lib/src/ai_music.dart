import 'dart:async';
import 'package:dio/dio.dart';
import 'json.dart';
import 'models.dart';

/// Recognises AI-made music in two ways: YouTube's own "Made with AI" label
/// and the open Soul Over AI list (https://souloverai.com, CC BY 4.0). Both
/// are optional: without a connection nothing is blocked and nothing waits.
class AiMusic {
  static const listUrl =
      'https://raw.githubusercontent.com/xoundbyte/soul-over-ai/main/dist/artists.json';
  static const refreshAfter = Duration(days: 7);
  static const timeout = Duration(seconds: 4);

  final Dio http;
  final Future<Json?> Function() load;
  final Future<void> Function(Json) save;
  final int Function() _now;
  Set<String> _channels = const {}, _names = const {};
  final _labels = <String, bool>{};
  Future<void>? _loading;

  AiMusic(this.http, {required this.load, required this.save, int Function()? now})
    : _now = now ?? (() => DateTime.now().millisecondsSinceEpoch);

  int get size => _names.length;

  /// Reads the saved list, and fetches it when it is a week old.
  Future<void> refresh() => _loading ??= _refresh().whenComplete(() {
    _loading = null;
  });

  Future<void> _refresh() async {
    var saved = 0;
    try {
      final old = await load();
      if (old != null) {
        _apply(old);
        saved = integer(old['savedAt']);
      }
    } catch (_) {}
    if (_now() - saved < refreshAfter.inMilliseconds) return;
    try {
      final response = await http
          .get<Object?>(
            listUrl,
            options: Options(responseType: ResponseType.plain),
          )
          .timeout(const Duration(seconds: 20));
      final data = response.data;
      final list = parseList(data is String ? decodeList(data) : data);
      if ((list['names'] as List).isEmpty) return;
      _apply(list);
      await save({...list, 'savedAt': _now()});
    } catch (_) {
      // The saved list stays; the next start tries again.
    }
  }

  void _apply(Json list) {
    _channels = {for (final c in list['channels'] as List? ?? []) '$c'};
    _names = {for (final n in list['names'] as List? ?? []) '$n'};
  }

  /// Only artists who say themselves that they use AI. The list also has
  /// suspects, and blocking a real person by mistake would be worse.
  static Json parseList(Object? answer) {
    final channels = <String>[], names = <String>[];
    for (final a in rows(answer)) {
      if (a['removed'] == true ||
          !const {'full', 'confirmed', 'partial'}.contains(a['disclosure'])) {
        continue;
      }
      final channel = '${a['youtube'] ?? ''}', name = '${a['name'] ?? ''}'.trim();
      if (RegExp(r'^UC[\w-]{22}$').hasMatch(channel)) channels.add(channel);
      if (name.length > 1) names.add(name.toLowerCase());
    }
    return {'channels': channels, 'names': names};
  }

  /// On the artist list. A shared name counts only if no channel is known.
  bool listed(Track track) {
    final artists = rows(track.catalog?['artists']);
    final ids = [
      for (final a in artists)
        if ('${a['id'] ?? ''}'.isNotEmpty) '${a['id']}',
    ];
    if (ids.any(_channels.contains)) return true;
    return ids.isEmpty && _names.contains(track.artist.trim().toLowerCase());
  }

  bool listedArtist(String id) => _channels.contains(id);

  /// Whether YouTube labels this video as made with AI.
  Future<bool> labelled(String id) async {
    final known = _labels[id];
    if (known != null) return known;
    try {
      final response = await http
          .post<Object?>(
            'https://www.youtube.com/youtubei/v1/next',
            queryParameters: {'prettyPrint': 'false'},
            data: {
              'context': {
                'client': {
                  'clientName': 'WEB',
                  'clientVersion': '2.20261201.00.00',
                  'hl': 'en',
                },
              },
              'videoId': id,
            },
          )
          .timeout(timeout);
      if (_labels.length > 1000) _labels.remove(_labels.keys.first);
      return _labels[id] = madeWithAi(object(response.data));
    } catch (_) {
      return false;
    }
  }

  /// YouTube also uses this section for dubbed tracks and camera footage.
  static bool madeWithAi(Object? page, [int depth = 0]) {
    if (depth > 40) return false;
    if (page is Map) {
      final made = page['howThisWasMadeSectionViewModel'];
      if (made is Map) {
        final title = '${object(made['bodyHeader'])['content'] ?? ''}';
        final body = '${object(made['bodyText'])['content'] ?? ''}';
        if (RegExp(
          r'\bAI\b|altered|synthetic|fully generated',
          caseSensitive: false,
        ).hasMatch('$title $body')) {
          return !RegExp('dubbed', caseSensitive: false).hasMatch(title);
        }
      }
      return page.values.any((v) => madeWithAi(v, depth + 1));
    }
    return page is List && page.any((v) => madeWithAi(v, depth + 1));
  }

  /// The songs of [tracks] that are AI-made, as far as anyone can tell now.
  Future<Set<String>> among(Iterable<Track> tracks) async {
    final found = <String>{}, ask = <String>[];
    for (final t in tracks) {
      if (t.source != 'youtube' || t.kind != 'music') continue;
      listed(t) ? found.add(t.id) : ask.add(t.id);
    }
    await Future.wait([
      for (final id in ask)
        labelled(id).then((yes) {
          if (yes) found.add(id);
        }),
    ]);
    return found;
  }
}
