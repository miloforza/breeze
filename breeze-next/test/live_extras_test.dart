import 'dart:io';
import 'package:breeze_next/breeze_next.dart';
import 'package:breeze_next/desktop/desktop_app.dart' show webRemixVersion;
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

/// The optional services behind lyrics, skipping, blocking and new releases.
/// Prints what each one says today; only counts, never words.
final _live = Platform.environment['BREEZE_RUN_LIVE'] == '1';

void main() {
  final skip = _live ? false : 'Set BREEZE_RUN_LIVE=1';
  final http = Dio();
  void say(String s) => stdout.writeln('LIVE $s');
  setUpAll(() => HttpOverrides.global = null);

  test('word-timed lyrics', () async {
    final lines = await WordLyrics(http).lookup(
      'Blinding Lights',
      'The Weeknd',
      duration: 200,
    );
    final timed = lines.where((l) => l.words.isNotEmpty).length;
    say('Better Lyrics: ${lines.length} lines, $timed with timed words');
    expect(timed, greaterThan(5));
  }, skip: skip);

  test('charts keep to the country asked for', () async {
    final catalog = Catalog(http, webRemixVersion);
    final br = await catalog.charts('BR'), jp = await catalog.charts('JP');
    for (final (name, c) in [('BR', br), ('JP', jp)]) {
      say('Charts $name: ${c.songs.length} songs, ${c.artists.length} artists');
      expect(c.songs.length, greaterThan(9));
      expect(c.artists.length, greaterThan(9));
    }
    final first = {for (final t in br.songs) t.id};
    expect(jp.songs.where((t) => first.contains(t.id)).length, lessThan(5));
  }, skip: skip);

  test('SponsorBlock', () async {
    final track = Track.fromJson({
      'id': 'kJQP7kiw5Fk',
      'title': 'Despacito',
      'artist': 'Luis Fonsi',
      'duration': 282,
      'source': 'youtube',
    });
    final found = await SponsorBlock(http).lookup(track, more: true);
    say('SponsorBlock: ${found.length} segments');
    expect(found.every((s) => s.end > s.start), isTrue);
  }, skip: skip);

  // Two pages, two playlists and one clip from Apple.
  test('a moving cover', () async {
    final dir = await Directory.systemTemp.createTemp('breeze-covers-');
    addTearDown(() => dir.delete(recursive: true));
    final file = await MovingCovers(
      http,
      dir: dir,
      load: () async => null,
      save: (_) async {},
    ).find(
      Track.fromJson({
        'id': 'J7p4bzqLvCw',
        'title': 'Blinding Lights',
        'artist': 'The Weeknd',
        'duration': 201,
        'catalog': {
          'provider': 'youtube-music',
          'artists': [
            {'name': 'The Weeknd', 'id': ''},
          ],
          'album': {'id': 'MPREb_abcdefgh', 'title': 'After Hours'},
        },
      }),
    );
    say('Moving cover: ${(await file!.length()) ~/ 1024} KB');
    expect(await file.length(), greaterThan(200000));
  }, skip: skip);

  // One request to YouTube.
  test('song credits', () async {
    final found = await SongDetailsClient(http).lookup('J7p4bzqLvCw');
    final c = found.credits;
    say(
      'Credits: ${c.writers.length} writers, ${c.producers.length} producers, '
      '${c.others.length} others, released ${c.released}',
    );
    expect(c.producers, isNotEmpty);
  }, skip: skip);

  test('translation and romanization', () async {
    final translator = LyricsTranslator(http);
    const made = ['今日は雨です', '猫が寝ています'];
    final said = await translator.translate(made, 'en');
    final read = await translator.romanize(made);
    say('Translate: $said $read');
    expect((said.length, read.length), (2, 2));
    expect(needsRomanization(said), isFalse);
    expect(needsRomanization(read), isFalse);
  }, skip: skip);

  test('AI artist list', () async {
    final ai = AiMusic(http, load: () async => null, save: (_) async {});
    await ai.refresh();
    say('AI list: ${ai.size} artists');
    expect(ai.size, greaterThan(100));
  }, skip: skip);

  test('new releases, signed out', () async {
    final catalog = Catalog(http, '1.20261201.01.00');
    final radar = ReleaseRadar(
      artist: catalog.artist,
      load: () async => null,
      save: (_) async {},
    );
    final hits = await catalog.search('Dua Lipa', filter: 'songs');
    final ids = <String, String>{
      for (final t in hits.tracks.take(5))
        for (final a in BlockList.artistsOf(t))
          if (a.id.isNotEmpty) a.id: a.name,
    };
    final found = await radar.releases([
      for (final MapEntry(:key, :value) in ids.entries.take(3))
        (id: key, name: value),
    ]);
    say('Release Radar: ${ids.length} artists, ${found.length} releases');
    expect(ids, isNotEmpty);
  }, skip: skip);
}
