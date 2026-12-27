import 'dart:ui';
import 'package:breeze_next/breeze_next.dart';
import 'package:dio/dio.dart' show CancelToken;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:riverpod/riverpod.dart';
import 'package:breeze_next/ui/components/artist_line.dart';
import 'support.dart';

const _sabrina = 'UCPKWE1H6xhxwPlqUlKgHb_w', _bruno = 'UCoIOOL7QKuBhQHVKL8y7BEQ';

Track _song({
  String id = 'aaaaaaaaaaa',
  String artist = 'Lady Gaga, Bruno Mars',
  List<Map<String, Object?>>? artists,
  String kind = 'music',
}) => Track.fromJson({
  'id': id,
  'title': 'Die With A Smile',
  'artist': artist,
  'duration': 252,
  'source': 'youtube',
  'kind': kind,
  if (artists != null)
    'catalog': {'provider': 'youtube-music', 'artists': artists},
});

class _Resolver implements SourceResolver {
  @override
  Future<AudioSource> resolve(
    Track track,
    Quality quality,
    CancelToken token, {
    bool refresh = false,
  }) async => AudioSource(Uri.parse('https://example.com/${track.id}.webm'));
}

void main() {
  final both = _song(artists: [
    {'id': _sabrina, 'name': 'Lady Gaga'},
    {'id': _bruno, 'name': 'Bruno Mars'},
  ]);

  group('artistLinks', () {
    test('each name leads to its own page', () {
      expect(
        [for (final l in artistLinks(both)) (l.id, both.artist.substring(l.start, l.end))],
        [(_sabrina, 'Lady Gaga'), (_bruno, 'Bruno Mars')],
      );
    });

    test('a name without a page is not a link beside one that has it', () {
      final links = artistLinks(_song(artists: [
        {'id': '', 'name': 'Lady Gaga'},
        {'id': _bruno, 'name': 'Bruno Mars'},
      ]));
      expect(links.single.name, 'Bruno Mars');
    });

    test('names that do not match the text never guess between artists', () {
      expect(
        artistLinks(_song(artist: 'Someone', artists: [
          {'id': _sabrina, 'name': 'Lady Gaga'},
          {'id': _bruno, 'name': 'Bruno Mars'},
        ])),
        isEmpty,
      );
    });

    test('a fan upload has no artist to open', () {
      expect(
        artistLinks(Track.fromJson({
          ..._song(artist: 'Vibe Music').toJson(),
          'catalog': {
            'provider': 'youtube-music',
            'evidence': 'catalog-video',
            'recordingType': 'video',
            'artists': [
              {'id': '', 'name': 'Vibe Music'},
            ],
          },
        })),
        isEmpty,
      );
    });

    test('a song without ids is looked up, a placeholder or podcast is not', () {
      expect(artistLinks(_song()).single.id, '');
      expect(artistLinks(_song(artist: 'YouTube Music')), isEmpty);
      expect(artistLinks(_song(kind: 'podcasts')), isEmpty);
    });
  });

  group('in the app', () {
    late BreezeDb db;
    late ProviderContainer container;
    late BreezeUiController ui;

    setUp(() {
      db = BreezeDb(NativeDatabase.memory());
      container = ProviderContainer(overrides: [
        engineProvider.overrideWithValue(Engine()),
        resolverProvider.overrideWithValue(_Resolver()),
        dbProvider.overrideWithValue(db),
        clientVersionProvider.overrideWithValue('1.20261201.01.00'),
      ]);
    });
    tearDown(() async {
      ui.dispose();
      container.dispose();
      await db.close();
    });

    Future<void> start(WidgetTester tester, Size size, Track track) async {
      ui = BreezeUiController(
        container,
        initialLibrary: Library.fromJson({
          'version': 1,
          'playlists': [
            {'id': 'pl', 'name': 'Mix', 'tracks': [track.toJson()]},
          ],
          'knownTracks': [track.toJson()],
        }),
      );
      container.read(queueProvider.notifier).replace(Timeline([QueueEntry(track)]));
      tester.view
        ..physicalSize = size
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(BreezeApp(controller: ui, loadNetworkImage: false));
      await tester.pump(const Duration(milliseconds: 500));
    }

    /// A spot on [name] in the line [within].
    Offset at(WidgetTester tester, Finder within, String name) {
      final line = find.descendant(of: within, matching: find.byType(ArtistLine)).first;
      final text = find.descendant(of: line, matching: find.byType(RichText));
      final paragraph = tester.renderObject<RenderParagraph>(text);
      final from = paragraph.text.toPlainText().indexOf(name);
      expect(from, isNonNegative);
      final box = paragraph
          .getBoxesForSelection(
            TextSelection(baseOffset: from, extentOffset: from + name.length),
          )
          .first;
      return paragraph.localToGlobal(box.toRect().center);
    }

    Future<void> playlist(WidgetTester tester) async {
      ui.openPlaylist('pl');
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.byType(ListTile), findsWidgets);
    }

    final row = find.byType(ListTile).first;

    testWidgets('a click on a name in a playlist opens that artist', (tester) async {
      await start(tester, const Size(1440, 900), both);
      await playlist(tester);
      await tester.tapAt(at(tester, row, 'Bruno'), kind: PointerDeviceKind.mouse);
      await tester.pump(const Duration(milliseconds: 500));
      expect(ui.detail?.entity.id, _bruno);
      expect(ui.isPlaying, isFalse);
    });

    testWidgets('a finger on the name in a list plays the song', (tester) async {
      await start(tester, const Size(390, 844), both);
      await playlist(tester);
      await tester.tapAt(at(tester, row, 'Bruno'));
      await tester.pump(const Duration(milliseconds: 500));
      expect(ui.detail, isNull);
      expect(ui.isPlaying, isTrue);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(minutes: 1));
    });

    testWidgets('a finger on the name in the player opens the artist', (tester) async {
      await start(tester, const Size(390, 844), both);
      ui.openBigPlayer();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));
      final player = find.byKey(const ValueKey('big-player-pinned-controls'));
      final p = at(tester, player, 'Bruno');
      await tester.tapAt(p);
      await tester.pump(const Duration(milliseconds: 600));
      expect(ui.detail?.entity.id, _bruno);
      expect(ui.bigPlayerOpen, isFalse);
      // Again from the player: the same page, not a second one on top of it.
      final depth = ui.detailDepth;
      ui.openBigPlayer();
      await ui.openTrackArtist(both, id: _bruno);
      expect(ui.detailDepth, depth);
      expect(ui.bigPlayerOpen, isFalse);
    });

    testWidgets('an old song is looked up, and says so when there is no page', (tester) async {
      final old = _song();
      await start(tester, const Size(1440, 900), old);
      ui.onFindArtist = (_) async => null;
      await ui.openTrackArtist(old);
      expect(ui.detail, isNull);
      expect(ui.toast, 'Could not find this artist.');
      ui.onFindArtist = (_) async =>
          const CatalogEntity(_bruno, 'Bruno Mars', kind: EntityKind.artist);
      await ui.openTrackArtist(old);
      expect(ui.detail?.entity.id, _bruno);
      await tester.pump(const Duration(seconds: 10));
    });
  });
}
