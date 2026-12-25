// Manual probe: dart run tool/yt_probe.dart <videoId>
import 'dart:io';
import 'package:youtube_explode_dart/youtube_explode_dart.dart';

Future<void> main(List<String> args) async {
  final id = args.isEmpty ? 'dQw4w9WgXcQ' : args.first;
  final yt = YoutubeExplode();
  for (final clients in [
    [YoutubeApiClient.androidVr],
    [YoutubeApiClient.ios],
    [YoutubeApiClient.tv],
    [YoutubeApiClient.safari],
  ]) {
    final sw = Stopwatch()..start();
    try {
      final m = await yt.videos.streams.getManifest(id, ytClients: clients);
      final a = m.audioOnly.toList()..sort((x, y) => x.bitrate.compareTo(y.bitrate));
      print('${clients.first.payload['context']['client']['clientName']}: ${a.length} audio in ${sw.elapsedMilliseconds}ms');
      for (final s in a) {
        final c = HttpClient();
        final rq = await c.getUrl(s.url);
        rq.headers.set('Range', 'bytes=0-1023');
        final rs = await rq.close();
        await rs.drain<void>();
        c.close();
        print('  ${s.tag} ${s.codec.mimeType} ${s.bitrate.kiloBitsPerSecond.round()}kbps HTTP ${rs.statusCode} expire=${s.url.queryParameters['expire']}');
      }
    } catch (e) {
      print('${clients.first.payload['context']['client']['clientName']}: FAIL $e');
    }
  }
  yt.close();
}
