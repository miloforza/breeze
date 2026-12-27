import 'dart:async';
import 'package:flutter/material.dart';
import '../../src/models.dart';
import '../../src/queue.dart';
import '../../src/romanize.dart' show needsRomanization;
import '../../src/song_details.dart' show Chapter;
import '../components/artwork_box.dart';
import '../components/catalog_widgets.dart' show formatDuration;
import '../components/chapter_widgets.dart';
import '../components/mode_button.dart';
import '../components/station_widgets.dart';
import '../components/quran_reader.dart';
import '../components/synced_lyrics_view.dart';
import '../i18n/i18n.dart';
import '../shells/tv_shell.dart';
import '../state/breeze_scope.dart';
import '../state/ui_controller.dart';
import 'tv_focus.dart';
import 'tv_widgets.dart';

/// Now Playing over the whole television: the cover and the controls on the
/// left, Up Next or the lyrics on the right. [full] leaves only the lyrics, or
/// only the cover.
class TvNowPlaying extends StatelessWidget {
  final ValueNotifier<bool> full;
  final bool loadNetworkImage;
  const TvNowPlaying({
    super.key,
    required this.full,
    required this.loadNetworkImage,
  });

  @override
  Widget build(BuildContext context) {
    final ui = BreezeScope.of(context);
    return ColoredBox(
      key: const ValueKey('tv-now-playing'),
      color: ui.palette.canvas,
      child: Stack(
        fit: StackFit.expand,
        children: [
          const TvAmbient(),
          Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: Tv.side,
              vertical: Tv.top,
            ),
            child: ui.currentTrack == null
                ? Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        TvText.title(t('Nothing playing')),
                        const SizedBox(height: 20),
                        TvButton(
                          key: const ValueKey('tv-player-close'),
                          tag: tvEntry,
                          label: t('Back'),
                          onSelect: ui.closeBigPlayer,
                        ),
                      ],
                    ),
                  )
                : ValueListenableBuilder(
                    valueListenable: full,
                    builder: (context, on, _) => on
                        ? _Full(full: full, loadNetworkImage: loadNetworkImage)
                        : _split(ui),
                  ),
          ),
        ],
      ),
    );
  }

  Widget _split(BreezeUiController ui) => Row(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      SizedBox(
        width: 400,
        child: TvRegion(child: _Controls(loadNetworkImage: loadNetworkImage)),
      ),
      const SizedBox(width: 40),
      Expanded(
        child: TvRegion(
          child: _Side(full: full, loadNetworkImage: loadNetworkImage),
        ),
      ),
    ],
  );
}

/// The same few controls as on the phone. Everything else about the song is in
/// its menu, behind the title.
class _Controls extends StatelessWidget {
  final bool loadNetworkImage;
  const _Controls({required this.loadNetworkImage});

  @override
  Widget build(BuildContext context) {
    final ui = BreezeScope.of(context), palette = ui.palette;
    final track = ui.currentTrack!;
    final reaction = ui.reactionFor(track.id);
    final liked = reaction == Reaction.like;
    final disliked = reaction == Reaction.dislike;
    final mode = playbackModeLook(ui);
    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Gives way first where a text is large or a television small.
        Flexible(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 250),
              child: BreezeArtworkBox(
                track: track,
                moving: ui.movingCovers,
                borderRadius: 22,
                loadNetworkImage: loadNetworkImage,
              ),
            ),
          ),
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(child: _Title(track: track)),
            const SizedBox(width: 8),
            TvIconButton(
              key: const ValueKey('tv-like'),
              icon: liked
                  ? Icons.favorite_rounded
                  : Icons.favorite_border_rounded,
              label: t('Like'),
              on: liked,
              color: liked ? palette.likePink : null,
              bare: true,
              size: 42,
              onSelect: ui.toggleLike,
            ),
            if (!track.live) ...[
              const SizedBox(width: 4),
              TvIconButton(
                key: const ValueKey('tv-dislike'),
                icon: disliked
                    ? Icons.thumb_down_rounded
                    : Icons.thumb_down_outlined,
                label: t('Dislike'),
                on: disliked,
                color: disliked ? palette.likePink : null,
                bare: true,
                size: 42,
                onSelect: ui.toggleDislike,
              ),
            ],
          ],
        ),
        if (ui.chapters.isNotEmpty) const _ChapterLine(),
        const SizedBox(height: 4),
        Row(
          children: [
            TvText.small(
              ui.statusLabel,
              key: const ValueKey('tv-player-status'),
              size: 13.5,
              color: ui.isPlaying ? palette.playingGreen : null,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: TvText.small(
                ui.qualityLabel,
                key: const ValueKey('tv-player-quality'),
                size: 13.5,
              ),
            ),
          ],
        ),
        const SizedBox(height: 4),
        if (ui.isLive)
          const SizedBox(height: 40, child: BreezeLiveBar(size: 14))
        else
          const _Scrubber(),
        const SizedBox(height: 4),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            // As wide as EQ across from it, so that Play stays in the middle.
            SizedBox(
              width: _EqPill.width,
              child: Center(
                child: TvIconButton(
                  key: const ValueKey('tv-mode'),
                  icon: mode.icon,
                  label: mode.label,
                  on: mode.on,
                  bare: true,
                  onSelect: ui.cyclePlaybackMode,
                ),
              ),
            ),
            TvIconButton(
              key: const ValueKey('tv-previous'),
              icon: Icons.skip_previous_rounded,
              label: t('Previous'),
              size: 54,
              bare: true,
              onSelect: () => unawaited(ui.previousTrack()),
            ),
            TvIconButton(
              key: const ValueKey('tv-play'),
              tag: tvEntry,
              icon: ui.isPlaying
                  ? Icons.pause_rounded
                  : Icons.play_arrow_rounded,
              label: ui.isPlaying ? t('Pause') : t('Play'),
              size: 64,
              filled: true,
              onSelect: () => unawaited(ui.togglePlayPause()),
            ),
            TvIconButton(
              key: const ValueKey('tv-next'),
              icon: Icons.skip_next_rounded,
              label: t('Next'),
              size: 54,
              bare: true,
              onSelect: () => unawaited(ui.nextTrack()),
            ),
            const _EqPill(),
          ],
        ),
        const SizedBox(height: 6),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: _Tool(
                id: 'tv-timer',
                icon: Icons.timer_outlined,
                label: t('Sleep timer'),
                on: ui.sleepTimerLabel != 'Off',
                onSelect: () => ui.openSheet(BreezeSheetType.timer),
              ),
            ),
            if (ui.hasSpeed)
              Expanded(
                child: _Tool(
                  id: 'tv-speed',
                  icon: Icons.speed_rounded,
                  label: BreezeUiController.speedLabel(ui.playbackRate),
                  on: (ui.playbackRate - 1).abs() > 0.001,
                  named: true,
                  onSelect: ui.cyclePodcastSpeed,
                ),
              ),
            Expanded(
              child: _Tool(
                id: 'tv-playon',
                icon: Icons.devices_rounded,
                label: ui.remote?.deviceName ?? t('Play on'),
                on: ui.remote != null,
                named: true,
                onSelect: () => ui.openSheet(BreezeSheetType.playOn),
              ),
            ),
            Expanded(
              child: _Tool(
                id: 'tv-together',
                icon: Icons.groups_2_outlined,
                label: t('Breeze Together'),
                on: ui.togetherActive,
                onSelect: () => ui.openSheet(BreezeSheetType.together),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

/// The song and who made it. OK opens the song's menu, as holding the title
/// does on a phone.
class _Title extends StatelessWidget {
  final Track track;
  const _Title({required this.track});

  @override
  Widget build(BuildContext context) {
    final ui = BreezeScope.of(context), palette = ui.palette;
    void menu() => ui.openContextMenu(track);
    return TvFocusable(
      key: const ValueKey('tv-song'),
      scale: 1,
      ring: false,
      label: '${track.title}, ${ui.nowArtist}, ${t('More options')}',
      onSelect: menu,
      onMenu: menu,
      builder: (context, focused) => ExcludeSemantics(
        child: _Outlined(
          focused: focused,
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    TvText(
                      track.title,
                      key: const ValueKey('tv-player-title'),
                      size: 23,
                      weight: FontWeight.w800,
                    ),
                    TvText.small(
                      ui.nowArtist,
                      key: const ValueKey('tv-player-artist'),
                      size: 16,
                    ),
                  ],
                ),
              ),
              if (focused) ...[
                const SizedBox(width: 6),
                Icon(Icons.more_horiz_rounded, size: 24, color: palette.ink),
                const SizedBox(width: 4),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// Words that show the focus with a frame around them. It reaches past them,
/// so that they stay in line with what is above and below.
class _Outlined extends StatelessWidget {
  final bool focused;
  final Widget child;
  const _Outlined({required this.focused, required this.child});

  @override
  Widget build(BuildContext context) {
    final palette = BreezeScope.of(context).palette;
    return Stack(
      clipBehavior: Clip.none,
      children: [
        if (focused)
          Positioned(
            left: -10,
            right: -2,
            top: 0,
            bottom: 0,
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: palette.ink.withValues(alpha: 0.10),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: palette.accent, width: 3),
              ),
            ),
          ),
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: child,
        ),
      ],
    );
  }
}

/// The chapter playing now; OK opens the list of all.
class _ChapterLine extends StatelessWidget {
  const _ChapterLine();

  static int _here(BreezeUiController ui) =>
      Chapter.indexAt(ui.chapters, ui.playback.position);

  @override
  Widget build(BuildContext context) => PlaybackProgress(
    select: _here,
    builder: (context, ui) {
      final palette = ui.palette, i = _here(ui);
      final name = i < 0 ? t('Chapters') : ui.chapters[i].title;
      return TvFocusable(
        key: const ValueKey('tv-chapters'),
        scale: 1,
        ring: false,
        label: '${t('Chapters')}: $name',
        onSelect: () => ui.openSheet(BreezeSheetType.chapters),
        builder: (context, focused) => ExcludeSemantics(
          child: _Outlined(
            focused: focused,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.segment_rounded, size: 17, color: palette.accent),
                const SizedBox(width: 6),
                Flexible(
                  child: TvText.small(name, size: 14, color: palette.accent),
                ),
                const SizedBox(width: 8),
              ],
            ),
          ),
        ),
      );
    },
  );
}

class _EqPill extends StatelessWidget {
  static const width = 72.0;
  const _EqPill();

  @override
  Widget build(BuildContext context) {
    final ui = BreezeScope.of(context), palette = ui.palette;
    final on = ui.audioEnhancementActive;
    return TvFocusable(
      key: const ValueKey('tv-eq'),
      round: true,
      scale: 1.1,
      label: t('EQ & Spatial Sound'),
      selected: on ? true : null,
      onSelect: () => ui.openSheet(BreezeSheetType.eq),
      builder: (context, _) => ExcludeSemantics(
        child: Container(
          width: width,
          height: 38,
          padding: const EdgeInsets.symmetric(horizontal: 8),
          decoration: BoxDecoration(
            color: on
                ? palette.accent.withValues(alpha: 0.22)
                : palette.ink.withValues(alpha: 0.10),
            borderRadius: BorderRadius.circular(999),
            border: Border.all(color: palette.ink.withValues(alpha: 0.18)),
          ),
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Row(
              children: [
                Icon(Icons.tune_rounded, size: 18, color: palette.ink),
                const SizedBox(width: 6),
                TvText(t('EQ'), size: 15),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// One of the tools at the bottom, with its name below while it has the focus,
/// or always if [named].
class _Tool extends StatefulWidget {
  final String id, label;
  final IconData icon;
  final bool on, named;
  final VoidCallback onSelect;
  const _Tool({
    required this.id,
    required this.icon,
    required this.label,
    required this.on,
    this.named = false,
    required this.onSelect,
  });

  @override
  State<_Tool> createState() => _ToolState();
}

class _ToolState extends State<_Tool> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) => Column(
    children: [
      Focus(
        canRequestFocus: false,
        skipTraversal: true,
        onFocusChange: (on) => setState(() => _focused = on),
        child: TvIconButton(
          key: ValueKey(widget.id),
          icon: widget.icon,
          label: widget.label,
          on: widget.on,
          bare: true,
          size: 42,
          onSelect: widget.onSelect,
        ),
      ),
      const SizedBox(height: 2),
      ExcludeSemantics(
        child: TvText.small(
          _focused || widget.named ? widget.label : '',
          size: 13,
          align: TextAlign.center,
        ),
      ),
    ],
  );
}

/// Left and Right seek, faster while held. The music jumps once the remote
/// rests, so holding a button does not start the stream again at every step.
class _Scrubber extends StatefulWidget {
  const _Scrubber();

  @override
  State<_Scrubber> createState() => _ScrubberState();
}

class _ScrubberState extends State<_Scrubber> {
  Duration? _target;
  Timer? _rest;
  int _steps = 0;

  @override
  void dispose() {
    _rest?.cancel();
    super.dispose();
  }

  bool _move(BreezeUiController ui, TraversalDirection direction) {
    final back = direction == TraversalDirection.left;
    if (!back && direction != TraversalDirection.right) return false;
    final end = ui.totalDuration;
    if (end == Duration.zero) return true;
    final step = Duration(seconds: _steps++ < 6 ? 5 : 15);
    final to = (_target ?? ui.playback.position) + (back ? -step : step);
    setState(
      () => _target = to < Duration.zero
          ? Duration.zero
          : to > end
          ? end
          : to,
    );
    _rest?.cancel();
    _rest = Timer(const Duration(milliseconds: 420), () async {
      _steps = 0;
      await ui.seekTo(_target!);
      if (mounted && !(_rest?.isActive ?? false)) {
        setState(() => _target = null);
      }
    });
    return true;
  }

  @override
  Widget build(BuildContext context) {
    final ui = BreezeScope.of(context), palette = ui.palette;
    return TvFocusable(
      key: const ValueKey('tv-scrubber'),
      scale: 1,
      ring: false,
      label: t('Playback position'),
      onMove: (d) => _move(ui, d),
      onSelect: () => unawaited(ui.togglePlayPause()),
      builder: (context, focused) => PlaybackProgress(
        builder: (context, ui) {
          final end = ui.totalDuration, at = _target ?? ui.playback.position;
          final part = end == Duration.zero
              ? 0.0
              : (at.inMilliseconds / end.inMilliseconds).clamp(0.0, 1.0);
          final height = focused ? 9.0 : 6.0;
          return ExcludeSemantics(
            child: Column(
              children: [
                SizedBox(
                  height: 22,
                  // As high as this box, so the marks lie on the bar.
                  child: ChapterMarks(inset: 0, height: height, child: SizedBox(height: 22, child: LayoutBuilder(
                    builder: (context, box) => Stack(
                      alignment: Alignment.centerLeft,
                      children: [
                        Container(
                          height: height,
                          decoration: BoxDecoration(
                            color: palette.ink.withValues(alpha: 0.18),
                            borderRadius: BorderRadius.circular(99),
                          ),
                        ),
                        Container(
                          width: box.maxWidth * part,
                          height: height,
                          decoration: BoxDecoration(
                            color: focused ? palette.accent : palette.ink,
                            borderRadius: BorderRadius.circular(99),
                          ),
                        ),
                        if (focused)
                          Positioned(
                            left: (box.maxWidth - 20) * part,
                            child: Container(
                              width: 20,
                              height: 20,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color: palette.accent,
                                border: Border.all(
                                  color: palette.accentInk,
                                  width: 3,
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ))),
                ),
                Row(
                  children: [
                    TvText.small(
                      formatDuration(at.inSeconds),
                      key: const ValueKey('tv-position'),
                      size: 13.5,
                      color: _target == null ? null : palette.accent,
                    ),
                    const Spacer(),
                    TvText.small(formatDuration(end.inSeconds), size: 13.5),
                  ],
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

/// Up Next or Lyrics, with their own few controls above.
class _Side extends StatelessWidget {
  final ValueNotifier<bool> full;
  final bool loadNetworkImage;
  const _Side({required this.full, required this.loadNetworkImage});

  @override
  Widget build(BuildContext context) {
    final ui = BreezeScope.of(context), lyrics = ui.lyrics;
    // The phone's "cover" view is the queue here; the cover never leaves.
    final words = ui.bigPlayerRegion == BigPlayerRegion.lyrics;
    final quran = ui.currentTrack?.kind == 'quran';
    void show(BigPlayerRegion region) {
      if (ui.bigPlayerRegion != region) ui.setBigPlayerRegion(region);
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            TvButton(
              key: const ValueKey('tv-tab-queue'),
              label: t('Queue'),
              selected: !words,
              onSelect: () => show(BigPlayerRegion.queue),
            ),
            const SizedBox(width: 10),
            TvButton(
              key: const ValueKey('tv-tab-lyrics'),
              label: ui.wordsLabel,
              selected: words,
              onSelect: () => show(BigPlayerRegion.lyrics),
            ),
            const Spacer(),
            TvIconButton(
              key: const ValueKey('tv-full'),
              icon: Icons.fullscreen_rounded,
              label: words ? t('Full-screen lyrics') : t('Full-screen cover'),
              size: 44,
              onSelect: () => full.value = true,
            ),
          ],
        ),
        const SizedBox(height: 10),
        if (words) ...[
          if (quran)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Row(
                children: [
                  TvIconButton(
                    key: const ValueKey('tv-quran-arabic'),
                    icon: Icons.menu_book_rounded,
                    label: t('Show Arabic'),
                    on: ui.quranArabic,
                    size: 40,
                    onSelect: () => ui.setQuranArabic(!ui.quranArabic),
                  ),
                  const SizedBox(width: 10),
                  TvIconButton(
                    key: const ValueKey('tv-quran-romanized'),
                    icon: Icons.abc_rounded,
                    label: t('Show romanization'),
                    on: ui.quranRomanized,
                    size: 40,
                    onSelect: () => ui.setQuranRomanized(!ui.quranRomanized),
                  ),
                  const SizedBox(width: 10),
                  TvIconButton(
                    key: const ValueKey('tv-quran-translation'),
                    icon: Icons.translate_rounded,
                    label: t('Show translation'),
                    on: ui.quranTranslated,
                    size: 40,
                    onSelect: () => ui.setQuranTranslated(!ui.quranTranslated),
                  ),
                  if (ui.currentTrack?.recitation != null &&
                      ui.quranArabic &&
                      ui.quranRomanized) ...[
                    const SizedBox(width: 10),
                    TvIconButton(
                      key: const ValueKey('tv-quran-follow-romanized'),
                      icon: Icons.vertical_align_center_rounded,
                      label: t('Follow the romanized line'),
                      on: ui.quranFollowRomanized,
                      size: 40,
                      onSelect: () => ui.setQuranFollowRomanized(
                        !ui.quranFollowRomanized,
                      ),
                    ),
                  ],
                ],
              ),
            )
          else if (lyrics != null &&
              (lyrics.lines.isNotEmpty || lyrics.plain.isNotEmpty))
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Row(
                children: [
                  if (needsRomanization(lyrics.text) ||
                      lyrics.lines.any((l) => l.romanization.isNotEmpty)) ...[
                    TvIconButton(
                      key: const ValueKey('tv-romanize'),
                      icon: Icons.abc_rounded,
                      label: t('Show romanization'),
                      on: ui.romanizeLyrics,
                      size: 40,
                      onSelect: () => ui.setRomanizeLyrics(!ui.romanizeLyrics),
                    ),
                    const SizedBox(width: 10),
                  ],
                  TvIconButton(
                    key: const ValueKey('tv-translate'),
                    icon: Icons.translate_rounded,
                    label: t('Show translation'),
                    on: ui.translateLyrics,
                    size: 40,
                    onSelect: () => ui.setTranslateLyrics(!ui.translateLyrics),
                  ),
                  if (lyrics.lines.isNotEmpty) ...[
                    const Spacer(),
                    TvIconButton(
                      key: const ValueKey('tv-delay-minus'),
                      icon: Icons.remove_rounded,
                      label: t('Lyrics earlier'),
                      size: 40,
                      onSelect: () => ui.adjustLyricsDelay(-0.5),
                    ),
                    SizedBox(
                      width: 72,
                      child: TvText.small(
                        '${ui.lyricsDelaySec >= 0 ? '+' : ''}${ui.lyricsDelaySec.toStringAsFixed(1)}s',
                        key: const ValueKey('tv-delay'),
                        size: 15,
                        align: TextAlign.center,
                      ),
                    ),
                    TvIconButton(
                      key: const ValueKey('tv-delay-plus'),
                      icon: Icons.add_rounded,
                      label: t('Lyrics later'),
                      size: 40,
                      onSelect: () => ui.adjustLyricsDelay(0.5),
                    ),
                  ],
                ],
              ),
            ),
          const Expanded(child: SyncedLyricsView(tvScale: 1.3)),
        ] else
          Expanded(child: _Queue(loadNetworkImage: loadNetworkImage)),
      ],
    );
  }
}

/// One list from what was played to what AutoPlay adds. It opens at the
/// current song.
class _Queue extends StatefulWidget {
  final bool loadNetworkImage;
  const _Queue({required this.loadNetworkImage});

  @override
  State<_Queue> createState() => _QueueState();
}

class _QueueState extends State<_Queue> {
  static const _row = 64.0, _bar = 62.0;
  ScrollController? _scroll;
  String? _current;

  @override
  void dispose() {
    _scroll?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ui = BreezeScope.of(context), timeline = ui.timeline;
    final entries = timeline.entries, now = timeline.index;
    final top = now < 1 ? 0.0 : (now - 1) * _row;
    final scroll = _scroll ??= ScrollController(initialScrollOffset: top);
    // Follows the music, except while someone looks around in here.
    final id = timeline.current?.queueId;
    if (_current != null && id != _current) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !scroll.hasClients) return;
        if (FocusManager.instance.primaryFocus?.context
                ?.findAncestorStateOfType<_QueueState>() ==
            this) {
          return;
        }
        unawaited(
          scroll.animateTo(
            top.clamp(0, scroll.position.maxScrollExtent),
            duration: Tv.reveal,
            curve: Curves.easeOutCubic,
          ),
        );
      });
    }
    _current = id;
    return ListView.builder(
      key: const ValueKey('tv-queue'),
      controller: scroll,
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
      scrollCacheExtent: const ScrollCacheExtent.pixels(400),
      // The AutoPlay bar lies right after the current song.
      itemCount: entries.length + 1,
      itemExtentBuilder: (i, _) => i > entries.length
          ? null
          : i == now + 1
          ? _bar
          : _row,
      itemBuilder: (context, i) {
        if (i == now + 1) {
          return Padding(
            padding: const EdgeInsets.only(left: 8),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      TvText(
                        timeline.tail == Tail.manual
                            ? t('Up Next')
                            : t('Continue Playing'),
                        size: 17,
                        weight: FontWeight.w800,
                      ),
                      if (timeline.tail != Tail.manual)
                        TvText.small(
                          t(switch (timeline.tail) {
                            Tail.automatic ||
                            Tail.mixed => 'AutoPlaying similar music',
                            _ => timeline.label,
                          }),
                          size: 13,
                        ),
                    ],
                  ),
                ),
                const SizedBox(width: 10),
                TvButton(
                  key: const ValueKey('tv-autoplay'),
                  label: t('AutoPlay'),
                  icon: Icons.all_inclusive_rounded,
                  selected: timeline.autoplay,
                  onSelect: ui.toggleAutoplay,
                ),
              ],
            ),
          );
        }
        final e = entries[i > now ? i - 1 : i];
        return TvSong(
          key: ValueKey('tv-queue-${e.queueId}'),
          track: e.track,
          dim: i < now,
          loadNetworkImage: widget.loadNetworkImage,
          onSelect: () => e.queueId == id
              ? unawaited(ui.togglePlayPause())
              : unawaited(ui.selectQueueEntry(e.queueId)),
          onMenu: () => ui.openContextMenu(e.track, queueId: e.queueId),
        );
      },
    );
  }
}

final _reader = GlobalKey<QuranReaderState>();

/// Only the lyrics, or only the cover, over the colours of the song. OK
/// pauses, Left and Right seek, and any other button brings the controls back.
class _Full extends StatelessWidget {
  final ValueNotifier<bool> full;
  final bool loadNetworkImage;
  const _Full({required this.full, required this.loadNetworkImage});

  @override
  Widget build(BuildContext context) {
    final ui = BreezeScope.of(context), track = ui.currentTrack!;
    final lyrics = ui.lyrics, quran = track.kind == 'quran';
    final words =
        ui.bigPlayerRegion == BigPlayerRegion.lyrics &&
        (quran ||
            lyrics != null &&
                (lyrics.lines.isNotEmpty || lyrics.plain.isNotEmpty));
    return TvFocusable(
      key: const ValueKey('tv-full-view'),
      tag: tvEntry,
      ring: false,
      scale: 1,
      label: '${track.title}, ${track.artist}',
      onSelect: () => unawaited(ui.togglePlayPause()),
      onMove: (direction) {
        switch (direction) {
          case TraversalDirection.left:
            unawaited(ui.seekBy(const Duration(seconds: -10)));
          case TraversalDirection.right:
            unawaited(ui.seekBy(const Duration(seconds: 10)));
          default:
            // A surah without times does not move by itself: Up and Down turn
            // the page, and Up at its start brings the controls back.
            final reader = quran && words ? _reader.currentState : null;
            final down = direction == TraversalDirection.down;
            if (reader != null && !reader.timed) {
              if (reader.scrollBy(down ? 0.6 : -0.6) || down) return true;
            }
            full.value = false;
        }
        return true;
      },
      builder: (context, _) => words
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    BreezeArtworkBox(
                      track: track,
                      size: 56,
                      borderRadius: 11,
                      loadNetworkImage: loadNetworkImage,
                    ),
                    const SizedBox(width: 16),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          TvText(
                            track.title,
                            size: 19,
                            weight: FontWeight.w800,
                          ),
                          TvText.small(ui.nowArtist, size: 15),
                        ],
                      ),
                    ),
                    if (!ui.isPlaying)
                      Icon(
                        Icons.pause_rounded,
                        size: 34,
                        color: ui.palette.inkMuted,
                      ),
                  ],
                ),
                Expanded(
                  child: Center(
                    child: SizedBox(
                      width: 760,
                      child: quran
                          ? QuranReader(key: _reader, tvScale: 1.7)
                          : const SyncedLyricsView(tvScale: 1.9),
                    ),
                  ),
                ),
              ],
            )
          : Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Flexible(
                    child: BreezeArtworkBox(
                      track: track,
                      borderRadius: 28,
                      loadNetworkImage: loadNetworkImage,
                    ),
                  ),
                  const SizedBox(height: 18),
                  TvText(track.title, size: 32, weight: FontWeight.w800),
                  TvText.small(ui.nowArtist, size: 20),
                ],
              ),
            ),
    );
  }
}
