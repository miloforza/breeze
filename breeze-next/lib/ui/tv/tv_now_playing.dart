import 'dart:async';
import 'package:flutter/material.dart';
import '../../src/equalizer.dart' show SpatialMode;
import '../../src/models.dart';
import '../../src/queue.dart';
import '../../src/romanize.dart' show needsRomanization;
import '../components/artwork_box.dart';
import '../components/catalog_widgets.dart' show formatDuration;
import '../components/chapter_widgets.dart';
import '../components/station_widgets.dart';
import '../components/quran_reader.dart';
import '../components/synced_lyrics_view.dart';
import '../i18n/i18n.dart';
import '../shells/tv_shell.dart';
import '../state/breeze_scope.dart';
import '../state/ui_controller.dart';
import 'tv_focus.dart';
import 'tv_widgets.dart';

/// Now Playing over the whole television: the cover and every control on the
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

class _Controls extends StatelessWidget {
  final bool loadNetworkImage;
  const _Controls({required this.loadNetworkImage});

  @override
  Widget build(BuildContext context) {
    final ui = BreezeScope.of(context), palette = ui.palette;
    final track = ui.currentTrack!;
    final reaction = ui.reactionFor(track.id);
    final sound = ui.audioEnhancementActive;
    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Gives way first where a text is large or a television small.
        Flexible(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 214),
            child: BreezeArtworkBox(
              track: track,
              moving: true,
              borderRadius: 22,
              loadNetworkImage: loadNetworkImage,
            ),
          ),
        ),
        const SizedBox(height: 12),
        TvText(
          track.title,
          key: const ValueKey('tv-player-title'),
          size: 26,
          weight: FontWeight.w800,
        ),
        Row(
          children: [
            Flexible(
              child: TvText.small(
                ui.nowArtist,
                key: const ValueKey('tv-player-artist'),
                size: 17,
              ),
            ),
            const SizedBox(width: 12),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
              decoration: BoxDecoration(
                color: palette.ink.withValues(alpha: 0.10),
                borderRadius: BorderRadius.circular(99),
              ),
              child: TvText.small(
                '${ui.statusLabel} · ${ui.qualityLabel}',
                key: const ValueKey('tv-player-quality'),
                size: 13,
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        if (ui.isLive)
          const SizedBox(height: 40, child: BreezeLiveBar(size: 14))
        else
          const _Scrubber(),
        const SizedBox(height: 8),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            TvIconButton(
              key: const ValueKey('tv-shuffle'),
              icon: Icons.shuffle_rounded,
              label: t('Shuffle'),
              on: ui.shuffle,
              onSelect: ui.toggleShuffle,
            ),
            TvIconButton(
              key: const ValueKey('tv-previous'),
              icon: Icons.skip_previous_rounded,
              label: t('Previous'),
              size: 52,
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
              size: 52,
              onSelect: () => unawaited(ui.nextTrack()),
            ),
            TvIconButton(
              key: const ValueKey('tv-repeat'),
              icon: ui.repeatMode == BreezeRepeatMode.one
                  ? Icons.repeat_one_rounded
                  : Icons.repeat_rounded,
              label: t('Repeat'),
              on: ui.repeatMode != BreezeRepeatMode.off,
              onSelect: ui.cycleRepeat,
            ),
          ],
        ),
        const SizedBox(height: 12),
        _Tools(
          tools: [
            (
              id: 'tv-like',
              icon: reaction == Reaction.like
                  ? Icons.favorite_rounded
                  : Icons.favorite_border_rounded,
              label: t('Like'),
              on: reaction == Reaction.like,
              color: reaction == Reaction.like ? palette.likePink : null,
              run: ui.toggleLike,
            ),
            if (!track.live) (
              id: 'tv-dislike',
              icon: reaction == Reaction.dislike
                  ? Icons.thumb_down_rounded
                  : Icons.thumb_down_outlined,
              label: t('Dislike'),
              on: reaction == Reaction.dislike,
              color: null,
              run: ui.toggleDislike,
            ),
            if (!track.live) (
              id: 'tv-add',
              icon: Icons.playlist_add_rounded,
              label: t('Add to Playlist'),
              on: false,
              color: null,
              run: () => ui.openSheet(BreezeSheetType.playlist, track: track),
            ),
            (
              id: 'tv-eq',
              icon: ui.spatialMode == SpatialMode.off
                  ? Icons.equalizer_rounded
                  : Icons.surround_sound_rounded,
              label: t('EQ & Spatial Sound'),
              on: sound,
              color: null,
              run: () => ui.openSheet(BreezeSheetType.eq),
            ),
            if (ui.chapters.isNotEmpty)
              (
                id: 'tv-chapters',
                icon: Icons.segment_rounded,
                label: t('Chapters'),
                on: false,
                color: null,
                run: () => ui.openSheet(BreezeSheetType.chapters),
              ),
            (
              id: 'tv-share',
              icon: Icons.qr_code_2_rounded,
              label: t('Share'),
              on: false,
              color: null,
              run: () => ui.shareTrack(track),
            ),
            (
              id: 'tv-timer',
              icon: Icons.bedtime_outlined,
              label: t('Sleep timer'),
              on: ui.sleepTimerLabel != 'Off',
              color: null,
              run: () => ui.openSheet(BreezeSheetType.timer),
            ),
            (
              id: 'tv-together',
              icon: Icons.groups_2_rounded,
              label: t('Breeze Together'),
              on: ui.togetherActive,
              color: null,
              run: () => ui.openSheet(BreezeSheetType.together),
            ),
            (
              id: 'tv-playon',
              icon: Icons.speaker_group_outlined,
              label: t('Play On'),
              on: ui.remote != null,
              color: null,
              run: () => ui.openSheet(BreezeSheetType.playOn),
            ),
          ],
        ),
      ],
    );
  }
}

typedef _Tool = ({
  String id,
  IconData icon,
  String label,
  bool on,
  Color? color,
  VoidCallback run,
});

/// A row of small buttons that says what the focused one does.
class _Tools extends StatefulWidget {
  final List<_Tool> tools;
  const _Tools({required this.tools});

  @override
  State<_Tools> createState() => _ToolsState();
}

class _ToolsState extends State<_Tools> {
  String? _at;

  @override
  Widget build(BuildContext context) => Column(
    children: [
      Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          for (final tool in widget.tools)
            Focus(
              canRequestFocus: false,
              skipTraversal: true,
              onFocusChange: (on) => setState(() {
                if (on) {
                  _at = tool.id;
                } else if (_at == tool.id) {
                  _at = null;
                }
              }),
              child: TvIconButton(
                key: ValueKey(tool.id),
                icon: tool.icon,
                label: tool.label,
                on: tool.on,
                color: tool.color,
                size: widget.tools.length > 8 ? 38 : 42,
                onSelect: tool.run,
              ),
            ),
        ],
      ),
      SizedBox(
        height: 24,
        // Below its button; the first and last lean inwards.
        child: Align(
          alignment: Alignment(
            widget.tools.length < 2
                ? 0
                : 2 *
                          widget.tools
                              .indexWhere((x) => x.id == _at)
                              .clamp(0, widget.tools.length - 1) /
                          (widget.tools.length - 1) -
                      1,
            1,
          ),
          child: TvText.small(
            widget.tools.where((x) => x.id == _at).firstOrNull?.label ?? '',
            size: 14,
          ),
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
                  child: ChapterMarks(inset: 0, height: height, child: LayoutBuilder(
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
                  )),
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
              label: t('Up Next'),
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
