import 'dart:async';
import 'package:flutter/material.dart';
import '../../src/models.dart';
import '../i18n/i18n.dart';
import '../state/breeze_scope.dart';
import '../state/ui_controller.dart';
import '../theme/breeze_brand.dart';
import '../theme/glass_surface.dart';
import '../theme/tokens.dart';
import 'context_menu.dart';
import 'artwork_box.dart';
import 'chapter_widgets.dart';
import 'remote_banner.dart';
import 'station_widgets.dart';
import 'synced_lyrics_view.dart';
import 'unified_queue_view.dart';
import 'glass_tabs.dart';

/// Merged Breeze × Apple Music Big Player.
/// Preserves EVERY non-negotiable Breeze Android control while smoothly
/// morphing ONLY the upper region between Cover, Unified Queue, and Synced Lyrics
/// with transport & 5 bottom tools pinned outside the scroll region.
class BreezeBigPlayer extends StatelessWidget {
  final bool wide;
  final VoidCallback onClose;
  final bool loadNetworkImage;

  const BreezeBigPlayer({
    super.key,
    required this.wide,
    required this.onClose,
    this.loadNetworkImage = true,
  });

  static String formatTime(Duration d) {
    final total = d.inSeconds.clamp(0, 86400);
    final mins = total ~/ 60;
    final secs = (total % 60).toString().padLeft(2, '0');
    return '$mins:$secs';
  }

  @override
  Widget build(BuildContext context) {
    final ui = BreezeScope.of(context);
    final palette = ui.palette;
    final track = ui.currentTrack;
    final artPalette = ui.artwork;
    final region = ui.bigPlayerRegion;

    final totalDuration = ui.totalDuration;
    final totalSec = totalDuration.inMilliseconds / 1000.0;

    final liked = track != null && ui.reactionFor(track.id) == Reaction.like;
    final disliked =
        track != null && ui.reactionFor(track.id) == Reaction.dislike;
    final downloaded = track != null && ui.isDownloaded(track.id);

    final headerTitle = switch (region) {
      BigPlayerRegion.cover => t('Now Playing'),
      BigPlayerRegion.queue => t('Queue'),
      BigPlayerRegion.lyrics => t('Lyrics'),
    };

    final pinnedControls = Column(
      key: const ValueKey('big-player-pinned-controls'),
      mainAxisSize: MainAxisSize.min,
      children: [
        // Track title + artist + Like / Dislike
        Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    track?.title ?? t('Pick something to play'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: palette.ink,
                      fontSize: wide ? 22 : 20,
                      fontWeight: FontWeight.w800,
                      letterSpacing: -0.5,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    track == null ? 'Breeze' : ui.nowArtist,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: palette.inkMuted, fontSize: 13.5),
                  ),
                  if (ui.bigPlayerRegion != BigPlayerRegion.lyrics)
                    const LyricPeek(),
                  const ChapterLine(),
                ],
              ),
            ),
            IconButton(
              key: const ValueKey('big-player-like'),
              onPressed: ui.toggleLike,
              icon: Icon(
                liked ? Icons.favorite_rounded : Icons.favorite_border_rounded,
                color: liked ? palette.likePink : palette.ink,
              ),
              tooltip: t('Like'),
            ),
            IconButton(
              key: const ValueKey('big-player-dislike'),
              onPressed: ui.toggleDislike,
              icon: Icon(
                disliked
                    ? Icons.thumb_down_rounded
                    : Icons.thumb_down_outlined,
                color: disliked ? palette.likePink : palette.ink,
              ),
              tooltip: t('Dislike'),
            ),
          ],
        ),
        const SizedBox(height: 6),
        // Status + Quality/Bitrate + EQ Pill
        Row(
          children: [
            Text(
              ui.statusLabel,
              key: const ValueKey('big-player-status'),
              style: TextStyle(
                color: ui.isPlaying ? palette.playingGreen : palette.inkMuted,
                fontSize: 12,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                ui.qualityLabel,
                key: const ValueKey('big-player-quality'),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: palette.inkMuted, fontSize: 12),
              ),
            ),
            InkWell(
              key: const ValueKey('big-player-eq'),
              onTap: () => ui.openSheet(BreezeSheetType.eq),
              borderRadius: BorderRadius.circular(999),
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 4,
                ),
                decoration: BoxDecoration(
                  color: ui.audioEnhancementActive
                      ? palette.accent.withValues(alpha: 0.22)
                      : palette.ink.withValues(alpha: 0.10),
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(
                    color: palette.ink.withValues(alpha: 0.18),
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.tune_rounded, size: 14, color: palette.ink),
                    const SizedBox(width: 4),
                    Text(
                      t('EQ'),
                      style: TextStyle(
                        color: palette.ink,
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 6),
        // Scrubber + elapsed/total timestamps, or LIVE for a radio station
        if (ui.isLive)
          const SizedBox(height: 44, child: BreezeLiveBar())
        else ...[
        SliderTheme(
          data: SliderTheme.of(context).copyWith(
            trackHeight: 4,
            thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6),
            overlayShape: const RoundSliderOverlayShape(overlayRadius: 12),
            activeTrackColor: palette.accent,
            inactiveTrackColor: palette.ink.withValues(alpha: 0.22),
            thumbColor: palette.accent,
          ),
          child: ChapterMarks(child: PlaybackProgress(builder: (context, ui) => Slider(
            key: const ValueKey('big-player-scrubber'),
            value: totalSec > 0
                ? (ui.playback.position.inMilliseconds / 1000.0 / totalSec)
                      .clamp(0.0, 1.0)
                : 0.0,
            onChanged: totalSec > 0
                ? (v) => unawaited(
                    ui.seekTo(
                      Duration(milliseconds: (v * totalSec * 1000).round()),
                    ),
                  )
                : null,
          ))),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              PlaybackProgress(builder: (context, ui) => Text(
                formatTime(ui.playback.position),
                style: TextStyle(
                  color: palette.inkMuted,
                  fontSize: 12,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              )),
              Text(
                formatTime(totalDuration),
                style: TextStyle(
                  color: palette.inkMuted,
                  fontSize: 12,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ),
        ),
        ],
        const SizedBox(height: 10),
        // Transport: Shuffle · Prev · Breeze Play/Pause Circle · Next · Repeat
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceEvenly,
          children: [
            IconButton(
              key: const ValueKey('big-player-shuffle'),
              onPressed: ui.toggleShuffle,
              icon: Icon(
                Icons.shuffle_rounded,
                color: ui.shuffle ? palette.accent : palette.ink,
              ),
              tooltip: t('Shuffle'),
            ),
            IconButton(
              key: const ValueKey('big-player-prev'),
              onPressed: () => unawaited(ui.previousTrack()),
              icon: Icon(
                Icons.skip_previous_rounded,
                size: 30,
                color: palette.ink,
              ),
              tooltip: t('Previous'),
            ),
            Material(
              key: const ValueKey('big-player-play-pause'),
              color: palette.accent,
              shape: const CircleBorder(),
              elevation: 4,
              child: InkWell(
                onTap: () => unawaited(ui.togglePlayPause()),
                customBorder: const CircleBorder(),
                child: SizedBox(
                  width: 60,
                  height: 60,
                  child: AnimatedSwitcher(
                    duration: BreezeTokens.motion(
                      context,
                      const Duration(milliseconds: 180),
                    ),
                    switchInCurve: Curves.easeOutBack,
                    switchOutCurve: Curves.easeInCubic,
                    transitionBuilder: (child, anim) => ScaleTransition(
                      scale: Tween<double>(begin: 0.72, end: 1.0).animate(anim),
                      child: FadeTransition(opacity: anim, child: child),
                    ),
                    child: Icon(
                      ui.isPlaying
                          ? Icons.pause_rounded
                          : Icons.play_arrow_rounded,
                      key: ValueKey(ui.isPlaying),
                      color: palette.accentInk,
                      size: 32,
                    ),
                  ),
                ),
              ),
            ),
            IconButton(
              key: const ValueKey('big-player-next'),
              onPressed: () => unawaited(ui.nextTrack()),
              icon: Icon(Icons.skip_next_rounded, size: 30, color: palette.ink),
              tooltip: t('Next'),
            ),
            IconButton(
              key: const ValueKey('big-player-repeat'),
              onPressed: ui.cycleRepeat,
              icon: Icon(
                ui.repeatMode == BreezeRepeatMode.one
                    ? Icons.repeat_one_rounded
                    : Icons.repeat_rounded,
                color: ui.repeatMode != BreezeRepeatMode.off
                    ? palette.accent
                    : palette.ink,
              ),
              tooltip: t('Repeat'),
            ),
          ],
        ),
        const SizedBox(height: 12),
        // ALL 5 BREEZE BOTTOM TOOLS (Non-negotiable!)
        FittedBox(
          fit: BoxFit.scaleDown,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              _BottomToolButton(
                key: const ValueKey('big-player-tool-queue'),
                icon: Icons.queue_music_rounded,
                label: t('Queue'),
                active: region == BigPlayerRegion.queue,
                palette: palette,
                onTap: () => ui.setBigPlayerRegion(BigPlayerRegion.queue),
              ),
              const SizedBox(width: 8),
              _BottomToolButton(
                key: const ValueKey('big-player-tool-playlist'),
                icon: Icons.add_rounded,
                label: '',
                tooltip: t('Add to playlist'),
                active: ui.activeSheet == BreezeSheetType.playlist,
                palette: palette,
                onTap: () => ui.openSheet(BreezeSheetType.playlist),
              ),
              const SizedBox(width: 8),
              _BottomToolButton(
                key: const ValueKey('big-player-tool-timer'),
                icon: Icons.timer_outlined,
                label: '',
                tooltip: t('Sleep timer ({state})', {
                  'state': t(ui.sleepTimerLabel),
                }),
                active: ui.sleepTimerLabel != 'Off',
                palette: palette,
                onTap: () => ui.openSheet(BreezeSheetType.timer),
              ),
              const SizedBox(width: 8),
              _BottomToolButton(
                key: const ValueKey('big-player-tool-together'),
                icon: Icons.groups_2_outlined,
                label: t('Breeze Together'),
                active: ui.togetherActive,
                palette: palette,
                onTap: () => ui.openSheet(BreezeSheetType.together),
              ),
              const SizedBox(width: 8),
              _BottomToolButton(
                key: const ValueKey('big-player-tool-download'),
                icon: !downloaded
                    ? Icons.download_rounded
                    : ui.isAvailableOffline(track.id)
                    ? Icons.download_done_rounded
                    : Icons.downloading_rounded,
                label: '',
                tooltip: downloaded ? t('Downloaded') : t('Download'),
                active: downloaded,
                palette: palette,
                onTap: ui.toggleDownload,
              ),
            ],
          ),
        ),
        if (wide) ...[
          const SizedBox(height: 8),
          Row(
            children: [
              IconButton(
                key: const ValueKey('big-player-mute'),
                onPressed: ui.toggleMute,
                icon: Icon(
                  ui.volume <= 0.001
                      ? Icons.volume_off_rounded
                      : ui.volume < 0.5
                      ? Icons.volume_down_rounded
                      : Icons.volume_up_rounded,
                  size: 18,
                  color: palette.inkMuted,
                ),
                visualDensity: VisualDensity.compact,
                tooltip: ui.volume <= 0.001 ? t('Unmute') : t('Mute'),
              ),
              Expanded(
                child: SliderTheme(
                  data: SliderTheme.of(context).copyWith(
                    trackHeight: 3,
                    thumbShape: const RoundSliderThumbShape(
                      enabledThumbRadius: 5,
                    ),
                    overlayShape: const RoundSliderOverlayShape(
                      overlayRadius: 10,
                    ),
                    activeTrackColor: palette.ink,
                    inactiveTrackColor: palette.ink.withValues(alpha: 0.22),
                    thumbColor: palette.ink,
                  ),
                  child: Slider(
                    key: const ValueKey('big-player-volume'),
                    value: ui.volume,
                    onChanged: ui.setVolume,
                  ),
                ),
              ),
              Icon(Icons.volume_up_rounded, size: 16, color: palette.inkMuted),
            ],
          ),
        ],
      ],
    );

    final reduced = BreezeTokens.isReducedMotion(context);
    final coverScale = (ui.isPlaying || reduced) ? 1.0 : 0.91;
    final coverHero = Center(
      key: const ValueKey('big-player-cover-region'),
      child: AnimatedScale(
        duration: BreezeTokens.motion(
          context,
          const Duration(milliseconds: 360),
        ),
        curve: Curves.easeOutCubic,
        scale: coverScale,
        child: AnimatedContainer(
          duration: BreezeTokens.motion(
            context,
            const Duration(milliseconds: 360),
          ),
          curve: Curves.easeOutCubic,
          constraints: BoxConstraints(
            maxWidth: wide ? 360 : 320,
            maxHeight: wide ? 360 : 320,
          ),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(20),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: ui.isPlaying ? 0.44 : 0.24),
                blurRadius: ui.isPlaying ? 36 : 18,
                offset: Offset(0, ui.isPlaying ? 18 : 8),
              ),
            ],
          ),
          child: SongMenuArea(track: track, child: BreezeArtworkBox(
          track: track,
          moving: true,
          borderRadius: 20,
          loadNetworkImage: loadNetworkImage,
          overlay: Align(
            alignment: Alignment.bottomCenter,
            child: Padding(
              padding: const EdgeInsets.only(bottom: 14),
              child: GestureDetector(
                key: const ValueKey('big-player-lyrics-pill'),
                onTap: () => ui.setBigPlayerRegion(BigPlayerRegion.lyrics),
                child: BreezeGlassSurface(
                  borderRadius: BorderRadius.circular(999),
                  appearance: ui.glassAppearance,
                  themeMode: ui.themeMode,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 7,
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.lyrics_outlined, size: 16, color: palette.ink),
                      const SizedBox(width: 6),
                      Text(
                        t('Lyrics'),
                        style: TextStyle(
                          color: palette.ink,
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),),
      ),
    ),
    );

    final upperRegion = AnimatedSwitcher(
      duration: BreezeTokens.motion(context, BreezeTokens.expandDuration),
      switchInCurve: BreezeTokens.springCurve,
      switchOutCurve: Curves.easeInCubic,
      child: switch (region) {
        BigPlayerRegion.cover => coverHero,
        BigPlayerRegion.queue => UnifiedQueueView(
          key: const ValueKey('big-player-queue-region'),
          compact: !wide,
          loadNetworkImage: loadNetworkImage,
        ),
        BigPlayerRegion.lyrics => SyncedLyricsView(
          key: const ValueKey('big-player-lyrics-region'),
          compact: !wide,
        ),
      },
    );

    return AnimatedContainer(
      key: const ValueKey('breeze-big-player'),
      duration: BreezeTokens.motion(
        context,
        const Duration(milliseconds: 360),
      ),
      decoration: artPalette.ambientDecoration(
        themeMode: ui.themeMode,
        oledSubtleGlow: ui.oledAmbientGlow,
      ),
      child: SafeArea(
        child: Padding(
          padding: EdgeInsets.symmetric(
            horizontal: wide ? 36 : 20,
            vertical: wide ? 20 : 12,
          ),
          child: Column(
            children: [
              // Header: ⌄ · Now Playing / Tabs · breeze.
              Row(
                children: [
                  IconButton(
                    key: const ValueKey('big-player-collapse'),
                    onPressed: onClose,
                    icon: Icon(
                      Icons.keyboard_arrow_down_rounded,
                      size: 28,
                      color: palette.ink,
                    ),
                    tooltip: t('Collapse player'),
                  ),
                  Expanded(
                    child: wide
                        ? Center(
                            child: SizedBox(
                              width: 246,
                              child: BreezeGlassTabs(
                                height: 36,
                                tabs: [
                                  for (final (r, label) in [
                                    (BigPlayerRegion.cover, t('Player')),
                                    (BigPlayerRegion.queue, t('Queue')),
                                    (BigPlayerRegion.lyrics, t('Lyrics')),
                                  ])
                                    (r, label, 'full-player-tab-${r.name}'),
                                ],
                                selected: region,
                                onSelected: ui.setBigPlayerRegion,
                              ),
                            ),
                          )
                        : Text(
                            headerTitle,
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              color: palette.ink,
                              fontSize: 14,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                  ),
                  if (track != null)
                    IconButton(
                      key: const ValueKey('big-player-share'),
                      onPressed: ui.shareTrack,
                      icon: Icon(
                        ui.phone == null
                            ? Icons.link_rounded
                            : Icons.ios_share_rounded,
                        size: 20,
                        color: palette.inkMuted,
                      ),
                      tooltip: ui.phone == null ? t('Copy link') : t('Share'),
                    ),
                  BreezeWordmark(palette: palette, fontSize: 19),
                ],
              ),
              const BreezeRemoteBanner(
                place: 'player',
                margin: EdgeInsets.only(top: 8),
              ),
              const SizedBox(height: 12),
              if (wide)
                Expanded(
                  child: Row(
                    children: [
                      Expanded(child: coverHero),
                      const SizedBox(width: 40),
                      Expanded(
                        child: Column(
                          children: [
                            Expanded(
                              child: AnimatedSwitcher(
                                duration: BreezeTokens.motion(
                                  context,
                                  const Duration(milliseconds: 280),
                                ),
                                switchInCurve: Curves.easeOutCubic,
                                switchOutCurve: Curves.easeInCubic,
                                child: switch (region) {
                                  BigPlayerRegion.cover => const SizedBox.shrink(
                                    key: ValueKey('wide-big-cover-spacer'),
                                  ),
                                  BigPlayerRegion.queue => UnifiedQueueView(
                                    key: const ValueKey('wide-big-queue'),
                                    loadNetworkImage: loadNetworkImage,
                                  ),
                                  BigPlayerRegion.lyrics =>
                                    const SyncedLyricsView(
                                      key: ValueKey('wide-big-lyrics'),
                                    ),
                                },
                              ),
                            ),
                            pinnedControls,
                            if (region == BigPlayerRegion.cover) const Spacer(),
                          ],
                        ),
                      ),
                    ],
                  ),
                )
              else ...[
                Expanded(child: upperRegion),
                const SizedBox(height: 12),
                pinnedControls,
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _BottomToolButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final String? tooltip;
  final bool active;
  final BreezePalette palette;
  final VoidCallback onTap;

  const _BottomToolButton({
    super.key,
    required this.icon,
    required this.label,
    required this.active,
    required this.palette,
    required this.onTap,
    this.tooltip,
  });

  @override
  Widget build(BuildContext context) {
    final btn = InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Container(
        constraints: const BoxConstraints(minWidth: 38, minHeight: 40),
        padding: EdgeInsets.symmetric(
          horizontal: label.isEmpty ? 6 : 8,
          vertical: 6,
        ),
        decoration: BoxDecoration(
          color: active
              ? palette.accent.withValues(alpha: 0.22)
              : Colors.transparent,
          borderRadius: BorderRadius.circular(12),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              icon,
              size: 20,
              color: active ? palette.accent : palette.ink.withValues(alpha: 0.85),
            ),
            if (label.isNotEmpty) ...[
              const SizedBox(width: 6),
              Text(
                label,
                style: TextStyle(
                  color: active
                      ? palette.accent
                      : palette.ink.withValues(alpha: 0.90),
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ],
        ),
      ),
    );
    if (tooltip == null) return btn;
    return Tooltip(message: tooltip!, child: btn);
  }
}
