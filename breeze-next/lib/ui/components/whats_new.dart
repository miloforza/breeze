import 'dart:async';
import 'package:flutter/material.dart';
import '../../src/support_page.dart';
import '../i18n/i18n.dart';
import '../state/breeze_scope.dart';
import '../state/ui_controller.dart';
import '../tv/tv_focus.dart';

/// Where Breeze runs, and whether that is still to come.
const breezePlatforms = <(IconData, String, bool)>[
  (Icons.smartphone_rounded, 'Android', false),
  (Icons.tv_rounded, 'Android TV', false),
  (Icons.phone_iphone_rounded, 'iPhone', false),
  (Icons.desktop_windows_rounded, 'Windows', false),
  (Icons.computer_rounded, 'Linux', false),
  (Icons.laptop_mac_rounded, 'Mac', true),
];

/// One thing to show off. [tv] is its text on a television, where some things
/// work differently; without one it is not told there.
typedef BreezeNews = ({
  IconData icon,
  List<Color> colors,
  String title,
  String text,
  String? tv,
});

const breezeHighlights = <BreezeNews>[
  (
    icon: Icons.radio_rounded,
    colors: [Color(0xFFFF7A59), Color(0xFFE23E57)],
    title: 'Video never killed the radio star',
    text: 'Live stations from all over the world, by country and genre.',
    tv: 'Live stations from all over the world, by country and genre.',
  ),
  (
    icon: Icons.lyrics_rounded,
    colors: [Color(0xFF9B6BFF), Color(0xFF5B3FD6)],
    title: 'Sing it like you wrote it',
    text:
        'Lyrics can light up word by word, with a translation if you need one. Turn your favorite line into a card to share.',
    tv: 'Lyrics can light up word by word, with a translation if you need one.',
  ),
  (
    icon: Icons.animation_rounded,
    colors: [Color(0xFF29C5F6), Color(0xFF1B6FD8)],
    title: 'Do judge an album by its cover',
    text: 'Some covers come alive in the big player.',
    tv: 'Some covers come alive. Switch on Animated covers in Settings.',
  ),
  (
    icon: Icons.blur_on_rounded,
    colors: [Color(0xFF8FD3F4), Color(0xFF4A7FB5)],
    title: 'Heart of glass',
    text:
        'The glass is fully see-through now. Too clear for you? There is a slider in Settings → Appearance.',
    tv: null,
  ),
  (
    icon: Icons.all_inclusive_rounded,
    colors: [Color(0xFF2BD4A4), Color(0xFF0F8F7A)],
    title: 'Mind the gap? What gap?',
    text: 'One song runs right into the next, the way the album meant it.',
    tv: 'One song runs right into the next, the way the album meant it.',
  ),
  (
    icon: Icons.emoji_events_rounded,
    colors: [Color(0xFFFFC24B), Color(0xFFF07F13)],
    title: 'We kept the receipts',
    text:
        'Replay shows your top songs, artists and albums. Release Radar finds what those artists put out next.',
    tv:
        'Replay shows your top songs, artists and albums. Release Radar finds what those artists put out next.',
  ),
  (
    icon: Icons.front_hand_rounded,
    colors: [Color(0xFFFF6FA5), Color(0xFFC42B72)],
    title: 'I, human',
    text: 'Block a song, an artist or all the AI music you never asked for.',
    tv: 'Block a song, an artist or all the AI music you never asked for.',
  ),
  (
    icon: Icons.headphones_rounded,
    colors: [Color(0xFF6C8CFF), Color(0xFF3448C5)],
    title: 'Ears looking at you, kid',
    text: 'Breeze knows many headphones by name and tunes its sound to them.',
    tv: null,
  ),
  (
    icon: Icons.airplanemode_active_rounded,
    colors: [Color(0xFF55D6E8), Color(0xFF1583A3)],
    title: 'Airplane mode? Bring it on',
    text:
        'Switch on Smart Downloads and the songs you love are there when the internet is not.',
    tv: null,
  ),
];

/// What moved in the big player, each with the button it is about.
const breezePlayerMoves = <(IconData, String)>[
  (
    Icons.shuffle_rounded,
    'Shuffle and repeat moved in together. Keep tapping to switch.',
  ),
  (Icons.graphic_eq_rounded, 'The equalizer now lives right beside Next.'),
  (Icons.timer_outlined, 'The sleep timer is at the top now.'),
  (
    Icons.speaker_group_rounded,
    'The button in the middle picks where your music plays.',
  ),
  (
    Icons.touch_app_rounded,
    'Download and Add to playlist? Hold the cover, or right-click it on a PC.',
  ),
];

/// Opens the support page, or says that it is still to come.
void supportBreeze(BreezeUiController ui) {
  if (ui.supportPage.isEmpty) {
    ui.showToast(t('The Ko-fi page is Coming Soon™. Hold on to that coffee!'));
  } else {
    // A television has no browser: a phone scans the code there.
    ui.isTv
        ? ui.openSheet(BreezeSheetType.support)
        : unawaited(ui.openLink(ui.supportPage));
  }
}

/// Opens Breeze's website, or its code on a television.
void openWebsite(BreezeUiController ui) => ui.isTv
    ? ui.openSheet(BreezeSheetType.website)
    : unawaited(ui.openLink(breezeWebsite));

/// "What's new", for every layout.
class WhatsNew extends StatelessWidget {
  const WhatsNew({super.key});

  @override
  Widget build(BuildContext context) {
    final ui = BreezeScope.of(context), palette = ui.palette, tv = ui.isTv;
    final muted = TextStyle(
      color: palette.inkMuted,
      fontSize: tv ? 15 : 13.5,
      height: 1.4,
    );
    Widget heading(String text) => Padding(
      padding: const EdgeInsets.only(top: 22, bottom: 10),
      child: Text(
        t(text),
        style: TextStyle(
          color: palette.ink,
          fontSize: tv ? 20 : 17,
          fontWeight: FontWeight.w800,
          letterSpacing: -0.3,
        ),
      ),
    );
    final cards = [
      for (final it in breezeHighlights)
        if (!tv || it.tv != null) it,
    ];
    return LayoutBuilder(
      builder: (context, box) {
        final columns = box.maxWidth >= 560 ? 2 : 1;
        return Column(
          key: const ValueKey('whats-new'),
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // On a television it starts here, or it would open scrolled down.
            if (tv)
              TvFocusable(
                key: const ValueKey('tv-news-top'),
                tag: tvEntry,
                // As wide as the page: it has little room to grow.
                scale: 1.01,
                label: t('Happy Breeze!'),
                builder: (context, focused) => const _Hero(),
              )
            else
              const _Hero(),
            heading('The greatest hits'),
            for (var i = 0; i < cards.length; i += columns)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: IntrinsicHeight(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      // The last one takes the whole row when it is alone.
                      for (
                        var c = 0;
                        c < columns && i + c < cards.length;
                        c++
                      ) ...[
                        if (c > 0) const SizedBox(width: 10),
                        Expanded(child: _Highlight(cards[i + c])),
                      ],
                    ],
                  ),
                ),
              ),
            // A television's player is its own, and stayed as it was.
            if (!tv) ...[
              heading('Where did my buttons go?'),
              Text(
                t(
                  'We tidied up the big player. Nobody got fired, some just moved desks.',
                ),
                style: muted,
              ),
              const SizedBox(height: 8),
              for (final (icon, text) in breezePlayerMoves)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 5),
                  child: Row(
                    children: [
                      Container(
                        width: 34,
                        height: 34,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: palette.accent.withValues(alpha: 0.16),
                        ),
                        child: Icon(icon, size: 18, color: palette.accent),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          t(text),
                          style: TextStyle(
                            color: palette.ink,
                            fontSize: 13.5,
                            height: 1.35,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
            ],
            heading('No pressure, no treble'),
            Text(
              t(
                'Breeze is free. If it ever turned one song into three hours for you, there is a support button in Settings → About.',
              ),
              style: muted,
            ),
            const SizedBox(height: 12),
          ],
        );
      },
    );
  }
}

class _Hero extends StatelessWidget {
  const _Hero();

  @override
  Widget build(BuildContext context) {
    final ui = BreezeScope.of(context), tv = ui.isTv;
    // The same in every theme, like the cover of an album.
    const white = Colors.white;
    return Container(
      padding: EdgeInsets.all(tv ? 24 : 20),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(22),
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF127C86), Color(0xFF3B4FC4), Color(0xFF7A35B8)],
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            t('Happy Breeze!'),
            style: TextStyle(
              color: white,
              fontSize: tv ? 32 : 26,
              fontWeight: FontWeight.w900,
              letterSpacing: -0.8,
              height: 1.1,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            t(
              'We took the whole app apart and rebuilt it from scratch, so it can follow you to every screen you own.',
            ),
            style: TextStyle(
              color: white.withValues(alpha: 0.92),
              fontSize: tv ? 16 : 14,
              height: 1.4,
            ),
          ),
          const SizedBox(height: 16),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final (icon, name, soon) in breezePlatforms)
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 7,
                  ),
                  decoration: BoxDecoration(
                    color: white.withValues(alpha: soon ? 0 : 0.18),
                    borderRadius: BorderRadius.circular(99),
                    border: Border.all(
                      color: white.withValues(alpha: soon ? 0.5 : 0.18),
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(icon, size: 16, color: white),
                      const SizedBox(width: 7),
                      Text(
                        soon ? t('{name} · Coming Soon™', {'name': name}) : name,
                        style: const TextStyle(
                          color: white,
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class _Highlight extends StatelessWidget {
  final BreezeNews news;
  const _Highlight(this.news);

  @override
  Widget build(BuildContext context) {
    final ui = BreezeScope.of(context), palette = ui.palette, tv = ui.isTv;
    final card = Container(
      padding: const EdgeInsets.all(13),
      decoration: BoxDecoration(
        color: palette.ink.withValues(alpha: 0.06),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: palette.hairline),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 42,
            height: 42,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(13),
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: news.colors,
              ),
            ),
            child: Icon(news.icon, color: Colors.white, size: 23),
          ),
          const SizedBox(width: 13),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  t(news.title),
                  style: TextStyle(
                    color: palette.ink,
                    fontSize: tv ? 16 : 14.5,
                    fontWeight: FontWeight.w800,
                    height: 1.2,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  t(tv ? news.tv! : news.text),
                  style: TextStyle(
                    color: palette.inkMuted,
                    fontSize: tv ? 14 : 12.5,
                    height: 1.35,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
    if (!tv) return card;
    // Something to stand on, so that a remote can walk down the page.
    return TvFocusable(
      key: ValueKey('tv-news-${news.title}'),
      label: '${t(news.title)}. ${t(news.tv!)}',
      builder: (context, focused) => ExcludeSemantics(child: card),
    );
  }
}
