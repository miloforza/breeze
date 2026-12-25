import 'dart:typed_data';
import 'package:flutter/gestures.dart' show LongPressGestureRecognizer;
import 'package:flutter/material.dart';
import '../state/breeze_scope.dart';
import '../../src/lyrics.dart' show foldAccents;

/// The pictures of `assets/genres` and the colour each one is tinted for.
/// `design/genre-cards/export.py` reads this list.
const genreColors = <String, int>{
  'radio': 0xE8364A,
  'chill': 0x7A5AD6,
  'christmas': 0xC23A3F,
  'commute': 0x3F7FC4,
  'energize': 0xD98A1E,
  'feelgood': 0xC99A14,
  'focus': 0x2F8F8A,
  'gaming': 0x6C5CE0,
  'party': 0xD9488F,
  'romance': 0xD8405F,
  'sad': 0x4A78B0,
  'sleep': 0x4B51A8,
  'workout': 0xD85A34,
  'african': 0xB9702C,
  'arabic': 0x1F8C86,
  'axe': 0xD07A22,
  'blues': 0x2B7A9E,
  'indian': 0xC2538A,
  'funk': 0x3E9A54,
  'brpop': 0xDB4F9E,
  'brrap': 0x8557C8,
  'brrock': 0xCB4A3C,
  'gospel': 0x8E6A3A,
  'classical': 0xA8323E,
  'country': 0xB0623A,
  'dance': 0x7A5CF0,
  'decades': 0x2E8FA3,
  'family': 0xC98436,
  'folk': 0x7C8A3A,
  'forro': 0xC7452F,
  'hiphop': 0x5B7FE8,
  'indie': 0x5C8F4E,
  'jpop': 0xD6577A,
  'jazz': 0x3F62B8,
  'kpop': 0xB056D6,
  'latin': 0xD9623B,
  'metal': 0x5F6B7C,
  'mpb': 0x2F9C74,
  'pop': 0xE0508C,
  'soul': 0x9A4FB0,
  'reggae': 0x3C9A4A,
  'rock': 0xDD6A3C,
  'samba': 0x2FA36B,
  'seasonal': 0xB8434F,
  'sertanejo': 0xCF8A2E,
  'soundtracks': 0x4E68B8,
  'synth': 0x2C88C9,
  'sports': 0x3B9B5E,
  'news': 0x4C7396,
  'talk': 0x2E9490,
  'cd': 0x9058C4,
  'hits': 0xD2952A,
  'anime': 0xDA447A,
};

/// First match wins, so the narrow names come before the wide ones.
final _names = [
  for (final (words, art) in const [
    ('brazilian funk', 'funk'),
    ('brazilian pop', 'brpop'),
    ('brazilian rap', 'brrap'),
    ('brazilian rock', 'brrock'),
    ('live radio|oldies', 'radio'),
    ('classic rock', 'indie'),
    ('anime', 'anime'),
    ('k-?pop', 'kpop'),
    ('j-?pop', 'jpop'),
    // Accepts the hyphen that never breaks a line, too.
    ('j[ \u2011-]?rock|japanese rock', 'jrock'),
    ('mpb', 'mpb'),
    ('samba|pagode', 'samba'),
    ('sertanejo', 'sertanejo'),
    ('forro', 'forro'),
    ('axe', 'axe'),
    ('hip.?hop|rap|trap', 'hiphop'),
    ('christmas', 'christmas'),
    ('seasonal|holidays?', 'seasonal'),
    ('christian|gospel', 'gospel'),
    ('bollywood|indian', 'indian'),
    ('african?|afrobeats?', 'african'),
    ('arabic', 'arabic'),
    ('reggae|caribbean', 'reggae'),
    ('latin', 'latin'),
    ('country', 'country'),
    ('folk|acoustic', 'folk'),
    ('blues', 'blues'),
    ('jazz', 'jazz'),
    ('r&b|soul', 'soul'),
    ('metal', 'metal'),
    ('indie|alternative', 'indie'),
    ('soundtracks?|musicals', 'soundtracks'),
    ('classical', 'classical'),
    ('house', 'funk'),
    ('dance', 'dance'),
    ('electronic', 'synth'),
    ('80s|decades', 'decades'),
    ('90s', 'cd'),
    ('hits', 'hits'),
    ('chill(out)?', 'chill'),
    ('sleep|ambient', 'sleep'),
    ('commute', 'commute'),
    ('energi[sz]e', 'energize'),
    ('feel.?good', 'feelgood'),
    ('focus', 'focus'),
    ('gaming', 'gaming'),
    ('party', 'party'),
    ('romance', 'romance'),
    ('sad', 'sad'),
    ('workout', 'workout'),
    ('family|kids', 'family'),
    ('news', 'news'),
    ('talk', 'talk'),
    ('sports?', 'sports'),
    ('pop', 'pop'),
    ('rock', 'rock'),
  ])
    (RegExp('(?:^|[^a-z0-9])(?:$words)(?:\$|[^a-z0-9])'), art),
];

/// The picture for a genre by its English name, or null when there is none.
String? genreArt(String name) {
  final folded = foldAccents(name).toLowerCase();
  return _names.where((n) => n.$1.hasMatch(folded)).firstOrNull?.$2;
}

/// J-Rock has its own name, and Rock's colour and picture.
String? _usual(String? art) => art == 'jrock' ? 'rock' : art;

/// A genre as a coloured card with its picture on the right. Without a picture
/// it is [color] alone. All of it comes with the app: nothing is fetched.
class GenreCard extends StatelessWidget {
  final String title;
  final String? art;
  final Color color;
  final double fontSize;
  const GenreCard({
    super.key,
    required this.title,
    required this.art,
    required this.color,
    this.fontSize = 15,
  });

  /// The picture for a card this high, or null when [art] has none. Decoded in
  /// a few steps of size, so a window being resized does not read it again for
  /// every pixel.
  /// [look] stands in for the pictures worn now.
  static ImageProvider? picture(
    BuildContext context,
    String? art,
    double high, {
    Map<String, Uint8List>? look,
  }) {
    final usual = _usual(art);
    if (!genreColors.containsKey(usual)) return null;
    look ??= BreezeScope.maybeOf(context)?.lookArt;
    final other = look?[art] ?? look?[usual];
    final pixels = high * MediaQuery.devicePixelRatioOf(context);
    return ResizeImage(
      other == null
          ? AssetImage('assets/genres/$usual.webp')
          : MemoryImage(other) as ImageProvider,
      height: pixels.isFinite
          ? ((pixels / 60).ceil() * 60).clamp(60, 360)
          : 360,
    );
  }

  @override
  Widget build(BuildContext context) {
    final own = genreColors[_usual(art)];
    final veiled =
        BreezeScope.maybeOf(context)?.lookVeiled.contains(title) ?? false;
    final base = own == null ? color : Color(0xFF000000 | own);
    return LayoutBuilder(
      builder: (context, box) {
        if (veiled) return const SizedBox.expand();
        final image = picture(context, art, box.maxHeight);
        return DecoratedBox(
          decoration: BoxDecoration(
            color: base,
            borderRadius: BorderRadius.circular(14),
            image: image == null
                ? null
                : DecorationImage(
                    image: image,
                    fit: BoxFit.fitHeight,
                    alignment: Alignment.centerRight,
                    filterQuality: FilterQuality.medium,
                  ),
          ),
          child: Container(
            padding: const EdgeInsets.all(12),
            alignment: Alignment.bottomLeft,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(14),
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                stops: const [0.35, 1],
                colors: [
                  base.withValues(alpha: 0),
                  Color.lerp(base, Colors.black, 0.78)!.withValues(alpha: 0.66),
                ],
              ),
            ),
            child: Text(
              title,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: Colors.white,
                fontSize: fontSize,
                height: 1.15,
                fontWeight: FontWeight.w800,
                letterSpacing: -0.3,
              ),
            ),
          ),
        );
      },
    );
  }
}

/// A [GenreCard] to press.
class GenreTile extends StatelessWidget {
  final String id, title;
  final String? art;
  final Color color;
  final VoidCallback onTap;

  /// After [hold], much longer than a usual long press.
  final VoidCallback? onHold;

  /// A long press or right-click, with where it happened. Gives way to
  /// [onHold] for a long press.
  final ValueChanged<Offset>? onMenu;
  static const hold = Duration(seconds: 5);
  const GenreTile({
    super.key,
    required this.id,
    required this.title,
    required this.art,
    required this.onTap,
    this.onHold,
    this.onMenu,
    this.color = const Color(0xFF4A5FC1),
  });

  @override
  Widget build(BuildContext context) => Stack(
    fit: StackFit.expand,
    children: [
      GenreCard(title: title, art: art, color: color),
      Material(
        type: MaterialType.transparency,
        child: RawGestureDetector(
          gestures: {
            // Two types, so that one does not keep the other's duration.
            if (onHold != null)
              _Hold: GestureRecognizerFactoryWithHandlers<_Hold>(
                () => _Hold(duration: hold),
                (it) => it.onLongPress = onHold,
              )
            else if (onMenu != null)
              LongPressGestureRecognizer:
                  GestureRecognizerFactoryWithHandlers<
                    LongPressGestureRecognizer
                  >(
                    LongPressGestureRecognizer.new,
                    (it) =>
                        it.onLongPressStart = (d) => onMenu!(d.globalPosition),
                  ),
          },
          child: InkWell(
            key: ValueKey(id),
            onTap: onTap,
            onSecondaryTapUp: onMenu == null
                ? null
                : (d) => onMenu!(d.globalPosition),
            borderRadius: BorderRadius.circular(14),
          ),
        ),
      ),
    ],
  );
}

class _Hold extends LongPressGestureRecognizer {
  _Hold({super.duration});
}
