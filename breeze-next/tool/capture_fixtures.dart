// Re-captures the InnerTube search responses used by test/desktop_test.dart.
// Usage: dart run tool/capture_fixtures.dart <outDir>
import 'dart:convert';
import 'dart:io';
import 'package:breeze_next/src/catalog.dart';
import 'package:dio/dio.dart';

Future<void> main(List<String> args) async {
  final out = Directory(args.isEmpty ? '.' : args.first)..createSync(recursive: true);
  final dio = Dio();
  String? name;
  dio.interceptors.add(InterceptorsWrapper(onResponse: (r, h) {
    File('${out.path}/$name.json').writeAsStringSync(jsonEncode(r.data));
    h.next(r);
  }));
  final catalog = Catalog(dio, '1.20261201.01.00');
  for (final f in ['songs', 'albums', 'artists']) {
    name = 'search_$f';
    final page = await catalog.search('Nickelback', filter: f);
    stdout.writeln('$f: ${page.tracks.length} tracks, ${page.entities.length} entities');
  }
  dio.close();
}
