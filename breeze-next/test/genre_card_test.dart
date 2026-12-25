import 'dart:io';
import 'package:breeze_next/breeze_next.dart';
import 'package:breeze_next/ui/components/genre_card.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'support.dart';

void main() {
  test('every genre of YouTube and of the radio has its picture', () {
    // As they came on 2026-12-24.
    const youtube = {
      'Chill': 'chill', 'Christmas': 'christmas', 'Commute': 'commute',
      'Energize': 'energize', 'Feel-good': 'feelgood', 'Focus': 'focus',
      'Gaming': 'gaming', 'Party': 'party', 'Romance': 'romance',
      'Sad': 'sad', 'Sleep': 'sleep', 'Workout': 'workout',
      'African': 'african', 'Arabic': 'arabic', 'Axé': 'axe',
      'Blues': 'blues', 'Bollywood & Indian': 'indian',
      'Brazilian funk': 'funk', 'Brazilian pop': 'brpop',
      'Brazilian rap & trap': 'brrap', 'Brazilian rock': 'brrock',
      'Christian & gospel': 'gospel', 'Classical': 'classical',
      'Country and Americana': 'country', 'Dance and electronic': 'dance',
      'Decades': 'decades', 'Family': 'family',
      'Folk and acoustic': 'folk', 'Forró': 'forro', 'Hip-hop': 'hiphop',
      'Indie and alternative': 'indie', 'J-Pop': 'jpop', 'Jazz': 'jazz',
      'K-Pop': 'kpop', 'Latin': 'latin', 'Metal': 'metal', 'MPB': 'mpb',
      'Pop': 'pop', 'R&B and soul': 'soul',
      'Reggae and caribbean': 'reggae', 'Rock': 'rock',
      'Samba & pagode': 'samba', 'Seasonal': 'seasonal',
      'Sertanejo': 'sertanejo', 'Soundtracks and musicals': 'soundtracks',
      'Anime': 'anime',
    };
    for (final MapEntry(:key, :value) in youtube.entries) {
      expect(genreArt(key), value, reason: key);
    }
    for (final (_, name) in radioTags) {
      expect(genreArt(name), isNotNull, reason: name);
    }
    for (final name in [
      'J-Rock', 'J Rock', 'JRock', 'j\u2011rock', 'Japanese Rock', 'JAPANESE ROCK',
    ]) {
      expect(genreArt(name), 'jrock', reason: name);
    }
    expect(genreArt('Classic Rock'), 'indie');
    expect(genreArt('ROCK'), 'rock');
    expect(genreArt('J\u2011Pop'), isNotNull);
    expect(genreArt('Something new'), isNull);
    expect(genreArt('Saddle songs'), isNull);
  });

  test('Country is just Country, and opens the same page', () async {
    Map<String, Object?> button(String name) => {
      'musicNavigationButtonRenderer': {
        'buttonText': {
          'runs': [
            {'text': name},
          ],
        },
        'clickCommand': {
          'browseEndpoint': {'browseId': 'FEmusic_moods', 'params': 'p-$name'},
        },
      },
    };
    final genres = await Catalog(
      stub(
        (_) => (
          200,
          {
            'items': [
              button('Country and Americana'),
              button('Dance and electronic'),
            ],
          },
        ),
      ),
      '1',
    ).genres();
    expect(genres.map((g) => g.title), ['Country', 'Dance and electronic']);
    expect(genres.first.params, 'p-Country and Americana');
    expect(genreArt(genres.first.title), 'country');
  });

  test('every picture is there, is used and is small', () {
    var all = 0;
    for (final name in genreColors.keys) {
      final file = File('assets/genres/$name.webp');
      expect(file.existsSync(), isTrue, reason: name);
      all += file.lengthSync();
    }
    expect(Directory('assets/genres').listSync(), hasLength(genreColors.length));
    expect(all, lessThan(1800 * 1024));
  });

  testWidgets('a card survives any size, with and without a picture', (
    tester,
  ) async {
    for (final size in const [Size.zero, Size(3, 90), Size(170, 97), Size(400, 60)]) {
      for (final art in ['jazz', null]) {
        await tester.pumpWidget(
          MaterialApp(
            home: Center(
              child: SizedBox.fromSize(
                size: size,
                child: GenreCard(title: 'Jazz', art: art, color: Colors.teal),
              ),
            ),
          ),
        );
        expect(tester.takeException(), isNull, reason: '$size $art');
      }
    }
  });
}
