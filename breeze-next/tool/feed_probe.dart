import "package:breeze_next/src/podcasts.dart";
import "package:dio/dio.dart";
Future<void> main() async {
  final dio = Dio();
  for (final u in ["https://feeds.simplecast.com/54nAGcIl", "https://feeds.npr.org/510318/podcast.xml"]) {
    final sw = Stopwatch()..start();
    try {
      final f = await PodcastRepository.desktop(dio).fetch(u);
      print("$u: ${f.metadata["title"]} eps=${f.episodes.length} truncated=${f.metadata["truncated"]} ${sw.elapsedMilliseconds}ms first=${f.episodes.first.title}");
    } catch (e) { print("$u FAIL $e"); }
    try { await PodcastRepository(dio).fetch(u); print("strict ok"); } catch (e) { print("strict: $e"); }
  }
  dio.close();
}
