import 'package:breeze_next/src/catalog.dart';
import 'package:dio/dio.dart';
Future<void> main() async {
  final dio = Dio();
  final c = Catalog(dio, '1.20261201.01.00');
  final home = await c.home();
  print('home: ${home.map((s) => '${s.title}(${s.tracks.length}t/${s.entities.length}e)').join(', ')}');
  print('  first entity: ${home.first.entities.first.toJson()}');
  final g = await c.genres();
  print('genres: ${g.length} ${g.take(4).map((e) => '${e.title}:${e.id}:${e.params.length}:${e.color}').toList()}');
  final gs = await c.genre(g.first);
  print('genre page: ${gs.map((s) => '${s.title}(${s.tracks.length}t/${s.entities.length}e)').join(', ')}');
  final a = await c.album('MPREb_iWdtzQKst5b');
  print('album: ${a.title} by ${a.artist} ${a.artistId} "${a.subtitle}" tracks=${a.tracks.length} art=${a.thumbnail.substring(0, 50)} t0=${a.tracks.first.title}/${a.tracks.first.artist}/${a.tracks.first.officialAudio}/${a.tracks.first.duration}');
  final ar = await c.artist('UCzVb0SIXp9q9PeKCcFjsBtA');
  print('artist: ${ar.name} top=${ar.topSongs.length} sections=${ar.sections.map((s) => '${s.title}(${s.tracks.length}t/${s.entities.length}e)').join(', ')}');
  final p = await c.playlist('PLFgquLnL59alCl_2TQvOiD5Vgm1hCaGSI');
  print('playlist: ${p.title} "${p.subtitle}" tracks=${p.tracks.length}');
  final v = await c.video('dQw4w9WgXcQ');
  print('video: ${v?.title} / ${v?.artist} / ${v?.duration}');
  dio.close();
}
