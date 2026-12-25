import 'dart:async';
import 'package:dio/dio.dart';
import 'package:xml/xml.dart';
import 'json.dart';
import 'models.dart';

/// A part of a longer recording.
class Chapter {
  final Duration start;
  final String title;
  const Chapter(this.start, this.title);
  Json toJson() => {'start': start.inMilliseconds, 'title': title};

  /// The one playing at [at]; -1 before the first.
  static int indexAt(List<Chapter> chapters, Duration at) =>
      chapters.lastIndexWhere((c) => c.start <= at);

  static List<Chapter> fromList(Object? list) => clean([
    for (final j in rows(list))
      Chapter(Duration(milliseconds: integer(j['start'])), '${j['title']}'),
  ]);

  /// In order, named, and without repeats.
  static List<Chapter> clean(Iterable<Chapter> found) {
    final sorted = found.where((c) => c.title.trim().isNotEmpty).toList()
      ..sort((a, b) => a.start.compareTo(b.start));
    final out = <Chapter>[];
    for (final c in sorted) {
      if (c.start.isNegative || out.lastOrNull?.start == c.start) continue;
      out.add(Chapter(c.start, clip(c.title.trim(), 200)));
      if (out.length == 200) break;
    }
    return out.length < 2 ? const [] : List.unmodifiable(out);
  }
}

/// Who made a song, as its label registered it with YouTube.
class Credits {
  final List<String> writers, producers;

  /// Everyone else, with what they did.
  final List<({String name, String role})> others;
  final String label, released;
  const Credits({
    this.writers = const [],
    this.producers = const [],
    this.others = const [],
    this.label = '',
    this.released = '',
  });
  bool get isEmpty =>
      writers.isEmpty &&
      producers.isEmpty &&
      others.isEmpty &&
      label.isEmpty &&
      released.isEmpty;
}

typedef SongDetails = ({Credits credits, List<Chapter> chapters});
const noDetails = (credits: Credits(), chapters: <Chapter>[]);

final _stamp = RegExp(r'(?<![\d:])(?:(\d{1,2}):)?(\d{1,2}):(\d{2})(?![\d:])');

Duration _time(RegExpMatch m) => Duration(
  hours: int.parse(m[1] ?? '0'),
  minutes: int.parse(m[2]!),
  seconds: int.parse(m[3]!),
);

/// Chapters written as a list of times in a description. Follows YouTube's own
/// rule, so a stray time is not taken for one: at least three, starting at
/// zero and going up.
List<Chapter> parseChapterLines(String text, {Duration? total}) {
  final found = <Chapter>[];
  for (final line in text.split(RegExp(r'[\r\n]+'))) {
    final m = _stamp.firstMatch(line);
    // The time stands at the start or the end of its line.
    if (m == null || line.length > 220) continue;
    final before = line.substring(0, m.start), after = line.substring(m.end);
    final leading = before.replaceAll(RegExp(r'[^\p{L}\p{N}]', unicode: true), '');
    if (leading.length > 3 && after.trim().length > 2) continue;
    String trim(String s) => s
        .replaceAll(_stamp, '')
        .replaceAll(RegExp(r'^[\s\-–—:|.)\]•▶►]+|[\s\-–—:|(\[•]+$'), '');
    final title = trim(after).isNotEmpty ? trim(after) : trim(before);
    final at = _time(m);
    if (title.isEmpty) continue;
    if (total != null && total > Duration.zero && at >= total) return const [];
    if (found.isNotEmpty && at <= found.last.start) return const [];
    found.add(Chapter(at, title));
  }
  return found.length < 3 || found.first.start != Duration.zero
      ? const []
      : Chapter.clean(found);
}

/// The credits in the text YouTube makes for songs that came from a label.
/// Text written by a channel says nothing reliable, so it gives none.
Credits parseCredits(String text) {
  if (!text.startsWith('Provided to YouTube by')) return const Credits();
  final writers = <String>{}, producers = <String>{};
  final others = <String, Set<String>>{};
  var label = '', released = '';
  final writes = RegExp(
    r'composer|lyricist|writer|author|songwriter',
    caseSensitive: false,
  );
  final produces = RegExp(r'\bproducer\b', caseSensitive: false);
  for (final raw in text.split('\n').skip(1)) {
    final line = raw.trim();
    if (line.startsWith('℗')) {
      label = line.substring(1).trim().replaceFirst(RegExp(r'^\d{4}\s+'), '');
      continue;
    }
    if (line.startsWith('Released on:')) {
      released = line.substring(12).trim();
      continue;
    }
    final m = RegExp(r'^([^:]{3,120}):\s+(.{1,200})$').firstMatch(line);
    if (m == null) continue;
    final name = m[2]!.trim();
    for (final part in m[1]!.split(RegExp(r',\s*'))) {
      final role = part.trim();
      if (role.isEmpty) continue;
      if (writes.hasMatch(role)) {
        writers.add(name);
      } else if (produces.hasMatch(role)) {
        producers.add(name);
      } else {
        others.putIfAbsent(name, () => {}).add(role);
      }
    }
  }
  return Credits(
    writers: List.unmodifiable(writers.take(30)),
    producers: List.unmodifiable(producers.take(30)),
    others: List.unmodifiable([
      for (final MapEntry(key: name, value: roles) in others.entries.take(60))
        (name: name, role: roles.join(', ')),
    ]),
    label: clip(label, 300),
    released: clip(released, 40),
  );
}

/// Chapters of a podcast episode: inside the feed itself (Podlove), or in the
/// file its `podcast:chapters` tag points to.
List<Chapter> parsePodlove(XmlElement item) {
  final block = item.childElements
      .where((e) => e.name.local == 'chapters' && e.childElements.isNotEmpty)
      .firstOrNull;
  if (block == null) return const [];
  return Chapter.clean([
    for (final c in block.childElements.take(300))
      if (_podloveTime(c.getAttribute('start') ?? '') case final at?)
        Chapter(at, c.getAttribute('title') ?? ''),
  ]);
}

Duration? _podloveTime(String text) {
  final parts = text.trim().split(':');
  if (parts.length > 3) return null;
  var seconds = 0.0;
  for (final p in parts) {
    final n = double.tryParse(p);
    if (n == null || n < 0) return null;
    seconds = seconds * 60 + n;
  }
  return seconds > 604800
      ? null
      : Duration(milliseconds: (seconds * 1000).round());
}

List<Chapter> parsePodcastChapters(Object? file) => Chapter.clean([
  for (final c in rows(object(file)['chapters']).take(300))
    if (c['startTime'] is num && c['toc'] != false)
      Chapter(
        Duration(milliseconds: ((c['startTime'] as num) * 1000).round()),
        '${c['title'] ?? ''}',
      ),
]);

/// Credits and chapters of one YouTube recording, in a single request. Asked
/// only when a listener opens the details of a song or plays something long;
/// a search never comes here.
class SongDetailsClient {
  final Dio http;
  SongDetailsClient(this.http);

  static const _keep = 30;
  final _known = <String, Future<SongDetails>>{};

  Future<SongDetails> lookup(String id, {Duration? total}) {
    if (!videoId.hasMatch(id)) return Future.value(noDetails);
    if (_known.length >= _keep) _known.remove(_known.keys.first);
    return _known[id] ??= _ask(id, total).onError((Object e, s) {
      unawaited(_known.remove(id));
      Error.throwWithStackTrace(e, s);
    });
  }

  Future<SongDetails> _ask(String id, Duration? total) async {
    final response = await http.postUri<Object?>(
      Uri.https('www.youtube.com', '/youtubei/v1/next', {
        'prettyPrint': 'false',
      }),
      options: Options(
        headers: {'Origin': 'https://www.youtube.com'},
        sendTimeout: const Duration(seconds: 10),
        receiveTimeout: const Duration(seconds: 15),
      ),
      data: {
        'context': {
          'client': {
            'clientName': 'WEB',
            'clientVersion': '2.20261201.01.00',
            // The words the parser looks for are English.
            'hl': 'en',
            'gl': 'US',
          },
        },
        'videoId': id,
      },
    );
    return parseSongDetails(object(response.data), total: total);
  }
}

SongDetails parseSongDetails(Json page, {Duration? total}) {
  var text = '';
  final marked = <Chapter>[];
  void walk(Object? node, int depth) {
    if (depth > 40) return;
    if (node is List) {
      for (final n in node) {
        walk(n, depth + 1);
      }
      return;
    }
    if (node is! Map) return;
    for (final MapEntry(:key, :value) in node.entries) {
      if (key == 'attributedDescription' ||
          key == 'attributedDescriptionBodyText') {
        final said = '${object(value)['content'] ?? ''}';
        if (said.length > text.length) text = clip(said, 20000);
      } else if (key == 'macroMarkersListItemRenderer') {
        final m = object(value);
        final start = object(object(m['onTap'])['watchEndpoint']);
        final title = object(m['title']);
        marked.add(
          Chapter(
            Duration(seconds: integer(start['startTimeSeconds'])),
            '${title['simpleText'] ?? rows(title['runs']).map((r) => r['text']).join()}',
          ),
        );
      } else {
        walk(value, depth + 1);
      }
    }
  }

  walk(page, 0);
  final chapters = Chapter.clean(marked);
  return (
    credits: parseCredits(text),
    chapters: chapters.isNotEmpty
        ? chapters
        : parseChapterLines(text, total: total),
  );
}
