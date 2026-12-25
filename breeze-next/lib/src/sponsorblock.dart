import 'dart:convert';
import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'json.dart';
import 'models.dart';

/// Part of a video that can be skipped.
class SkipSegment {
  final Duration start, end;
  final String category;
  const SkipSegment(this.start, this.end, this.category);
  bool contains(Duration at) => at >= start && at < end;
}

/// Community-marked segments from SponsorBlock. The service only learns the
/// first four characters of a hash that many videos share. Slow, missing or
/// broken answers mean "nothing to skip" and never hold up playback.
class SponsorBlock {
  static const endpoint = 'https://sponsor.ajay.app/api/skipSegments';
  static const timeout = Duration(seconds: 3);
  final Dio http;
  final _cache = <String, List<SkipSegment>>{};
  SponsorBlock(this.http);

  static String prefix(String id) =>
      '${sha256.convert(utf8.encode(id))}'.substring(0, 4);

  /// What to ask for. Official audio has nothing around the music.
  static List<String> categoriesFor(Track track, {bool more = false}) {
    if (track.source != 'youtube' || track.officialAudio) return const [];
    return [
      ...switch (track.kind) {
        'music' => const ['music_offtopic'],
        'podcasts' => const ['sponsor', 'selfpromo'],
        _ => const <String>[],
      },
      if (more && track.kind != 'quran') ...['intro', 'outro', 'interaction'],
    ];
  }

  Future<List<SkipSegment>> lookup(
    Track track, {
    bool more = false,
    CancelToken? token,
  }) async {
    final categories = categoriesFor(track, more: more);
    if (categories.isEmpty) return const [];
    final key = '${track.id}|${categories.join(',')}';
    final known = _cache[key];
    if (known != null) return known;
    try {
      final response = await http
          .get<Object?>(
            '$endpoint/${prefix(track.id)}',
            queryParameters: {
              'categories': jsonEncode(categories),
              'actionTypes': '["skip"]',
            },
            cancelToken: token,
            // 404 is the normal answer for "no segments".
            options: Options(validateStatus: (s) => s == 200 || s == 404),
          )
          .timeout(timeout);
      final data = response.data;
      final found = response.statusCode != 200
          ? const <SkipSegment>[]
          : parse(data is String ? decodeList(data) : data, track, categories);
      if (_cache.length >= 200) _cache.remove(_cache.keys.first);
      return _cache[key] = found;
    } catch (_) {
      return const [];
    }
  }

  /// The segments of [track] in an answer that covers many videos, joined
  /// where they touch.
  static List<SkipSegment> parse(
    Object? answer,
    Track track,
    List<String> categories,
  ) {
    final out = <SkipSegment>[];
    for (final video in rows(answer)) {
      if (video['videoID'] != track.id) continue;
      for (final s in rows(video['segments'])) {
        final span = s['segment'], length = s['videoDuration'];
        if (s['actionType'] != 'skip' ||
            !categories.contains(s['category']) ||
            span is! List ||
            span.length != 2 ||
            span.any((v) => v is! num || !v.isFinite || v < 0)) {
          continue;
        }
        // Marked on another cut of the video.
        if (length is num &&
            length > 0 &&
            track.duration > 0 &&
            (length - track.duration).abs() > 5) {
          continue;
        }
        Duration at(num v) => Duration(milliseconds: (v * 1000).round());
        final from = at(span[0] as num), to = at(span[1] as num);
        if (to - from < const Duration(seconds: 1)) continue;
        out.add(SkipSegment(from, to, '${s['category']}'));
      }
    }
    out.sort((a, b) => a.start.compareTo(b.start));
    final joined = <SkipSegment>[];
    for (final s in out) {
      final last = joined.lastOrNull;
      if (last != null && s.start <= last.end + const Duration(seconds: 1)) {
        joined.last = SkipSegment(
          last.start,
          s.end > last.end ? s.end : last.end,
          last.category,
        );
      } else {
        joined.add(s);
      }
    }
    return joined;
  }
}
