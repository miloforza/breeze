import 'package:breeze_next/src/catalog.dart';
import 'package:dio/dio.dart';

/// What the Anime page shows right now: `dart run tool/anime_probe.dart`.
Future<void> main() async {
  final dio = Dio(), watch = Stopwatch()..start();
  for (final region in ['BR', 'US']) {
    watch.reset();
    final page = await Catalog(
      dio,
      '1.20261201.01.00',
      region: region,
    ).animePage();
    print('$region ${watch.elapsedMilliseconds} ms');
    for (final s in page) {
      print('## ${s.title} (${s.tracks.length}, ${s.entities.length})');
      for (final e in s.entities) {
        print('  ${e.title} | ${e.subtitle} | ${e.thumbnail.isNotEmpty}');
      }
      for (final t in s.tracks.take(10)) {
        print('  ${t.title} | ${t.artist}');
      }
    }
  }
  dio.close();
}
