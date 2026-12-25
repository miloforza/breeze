// Manual probe: dart run tool/browse_probe.dart <browseId> [params]
import 'dart:convert';
import 'dart:io';
import 'package:breeze_next/src/catalog.dart';
import 'package:dio/dio.dart';

Future<void> main(List<String> args) async {
  final dio = Dio();
  final c = Catalog(dio, '1.20261201.01.00');
  final raw = await c.browseRaw(args[0], params: args.length > 1 ? args[1] : null);
  File('/tmp/browse_${args[0].replaceAll(RegExp(r'\W'), '_')}.json')
      .writeAsStringSync(const JsonEncoder.withIndent(' ').convert(raw));
  final counts = <String, int>{};
  void walk(Object? n, int d) {
    if (d > 60) return;
    if (n is Map) {
      for (final e in n.entries) {
        final k = '${e.key}';
        if (k.endsWith('Renderer')) counts[k] = (counts[k] ?? 0) + 1;
        walk(e.value, d + 1);
      }
    } else if (n is List) {
      for (final x in n) walk(x, d + 1);
    }
  }
  walk(raw, 0);
  print(counts);
  dio.close();
}
