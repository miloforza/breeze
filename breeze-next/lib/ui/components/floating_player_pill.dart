import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show HapticFeedback;
import '../i18n/i18n.dart';
import '../state/breeze_scope.dart';
import '../state/ui_controller.dart';
import '../theme/glass_backdrop.dart';
import '../theme/glass_surface.dart';
import '../theme/tokens.dart';
import 'artwork_box.dart';
import 'chapter_widgets.dart';
import 'station_widgets.dart';

/// Shared transparent Clear Glass floating player pill:
/// - Wide mode (Desktop): hovers cleanly over main browse canvas with track,
///   transport, scrubber, EQ, Together, Lyrics, Queue, and volume.
/// - Compact mode (Mobile): floating mini-player above the floating nav pill.
class FloatingPlayerPill extends StatefulWidget {
  final bool wide;
  final bool loadNetworkImage;

  /// Compact mode only: 1 above the menu, 0 squeezed between its buttons.
  final double unfolded;

  /// What the glass lies over, if it can be drawn from a picture.
  final GlassBackdrop? backdrop;

  const FloatingPlayerPill({
    super.key,
    required this.wide,
    this.loadNetworkImage = true,
    this.unfolded = 1,
    this.backdrop,
  });

  @override
  State<FloatingPlayerPill> createState() => _FloatingPlayerPillState();
}

class _FloatingPlayerPillState extends State<FloatingPlayerPill>
    with SingleTickerProviderStateMixin {
  bool _showRemaining = false;

  /// How far the phone's mini player is dragged down: 0 in place, 1 gone.
  late final AnimationController _away = AnimationController(
    vsync: this,
    value: 1,
  );
  static const _reach = 92.0;
  bool _ending = false, _placed = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (widget.wide || _ending) return;
    // A new song brings it back.
    final placed = _placed;
    _placed = true;
    if (BreezeScope.of(context).currentTrack == null) {
      _away.value = 1;
    } else if (!placed) {
      _away.value = 0;
    } else if (_away.value == 1) {
      unawaited(_glide(0));
    }
  }

  @override
  void dispose() {
    _away.dispose();
    super.dispose();
  }

  Future<void> _glide(double to) => _away.animateTo(
    to,
    duration: BreezeTokens.motion(context, const Duration(milliseconds: 220)),
    curve: Curves.easeOutCubic,
  );

  Future<void> _endSession(BreezeUiController ui) async {
    if (_ending || !ui.canEndSession) return;
    _ending = true;
    unawaited(HapticFeedback.mediumImpact());
    await _glide(1);
    await ui.endSession();
    _ending = false;
    if (mounted && ui.currentTrack != null) unawaited(_glide(0));
  }

  void _dragged(BreezeUiController ui, DragUpdateDetails d) {
    if (_ending) return;
    // It gives a little where it cannot be dragged away.
    final give = ui.canEndSession ? 1.0 : 0.2;
    _away.value += d.primaryDelta! * give / _reach;
  }

  void _released(BreezeUiController ui, DragEndDetails d) {
    if (_ending) return;
    final speed = d.primaryVelocity ?? 0;
    if (speed < -180 && _away.value < 0.1) {
      ui.openBigPlayer(region: BigPlayerRegion.cover);
    } else if (ui.canEndSession &&
        (_away.value > 0.55 || speed > 700 && _away.value > 0.15)) {
      unawaited(_endSession(ui));
      return;
    }
    unawaited(_glide(0));
  }

  static String _fmtTime(Duration d) {
    final secs = d.inSeconds < 0 ? 0 : d.inSeconds;
    final h = secs ~/ 3600;
    final m = (secs % 3600) ~/ 60;
    final s = secs % 60;
    if (h > 0) {
      return '$h:${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
    }
    return '$m:${s.toString().padLeft(2, '0')}';
  }

  static double _progress(BreezeUiController ui) {
    final total = ui.totalDuration.inMilliseconds;
    if (total <= 0) return 0;
    return (ui.playback.position.inMilliseconds / total).clamp(0.0, 1.0);
  }

  @override
  Widget build(BuildContext context) {
    final ui = BreezeScope.of(context);
    final palette = ui.palette;
    final track = ui.currentTrack;
    final total = ui.totalDuration;
    final totalSec = total.inMilliseconds / 1000.0;

    final shadow = ui.themeMode == BreezeThemeMode.light
        ? const <Shadow>[]
        : const <Shadow>[
            Shadow(color: Color(0x99000000), blurRadius: 8, offset: Offset(0, 1)),
          ];

    if (!widget.wide) {
      final more = widget.unfolded;
      final pill = GestureDetector(
        key: const ValueKey('mobile-mini-player'),
        onLongPress: track == null ? null : () {
          unawaited(Feedback.forLongPress(context));
          ui.openContextMenu(track);
        },
        onTap: () => ui.openBigPlayer(region: BigPlayerRegion.cover),
        onVerticalDragUpdate: (d) => _dragged(ui, d),
        onVerticalDragEnd: (d) => _released(ui, d),
        onVerticalDragCancel: () => _ending ? null : unawaited(_glide(0)),
        child: BreezeGlassSurface(
          borderRadius: BorderRadius.circular(999),
          appearance: ui.glassAppearance,
          themeMode: ui.themeMode,
          liquid: true,
          child: Stack(
            alignment: Alignment.center,
            children: [
              Padding(
                padding: EdgeInsets.fromLTRB(9 + 5 * more, 0, 6 + 4 * more, 2 * more),
                child: Row(
                  children: [
                    BreezeArtworkBox(
                      track: track,
                      size: 34 + 4 * more,
                      borderRadius: 9,
                      loadNetworkImage: widget.loadNetworkImage,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            track?.title ?? t('Nothing playing'),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: palette.ink,
                              fontSize: 13.5,
                              height: 1.25,
                              fontWeight: FontWeight.w600,
                              shadows: shadow,
                            ),
                          ),
                          Text(
                            track == null
                                ? t('Pick a song to start')
                                : ui.nowArtist,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: palette.ink.withValues(alpha: 0.78),
                              fontSize: 12,
                              height: 1.25,
                              shadows: shadow,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 6),
                    _MiniPlayCircle(
                      playing: ui.isPlaying,
                      palette: palette,
                      onTap: () => unawaited(ui.togglePlayPause()),
                    ),
                    if (more > 0)
                      ClipRect(
                        child: Align(
                          alignment: Alignment.centerLeft,
                          widthFactor: more,
                          child: Opacity(
                            opacity: more,
                            child: IconButton(
                              key: const ValueKey('mini-next-btn'),
                              onPressed: () => unawaited(ui.nextTrack()),
                              icon: Icon(
                                Icons.skip_next_rounded,
                                color: palette.ink,
                                size: 24,
                              ),
                              visualDensity: VisualDensity.compact,
                              tooltip: t('Next track'),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              Positioned(
                left: 28,
                right: 28,
                bottom: 2.5,
                child: Opacity(
                  // A station has no progress to show.
                  opacity: ui.isLive ? 0 : more,
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(99),
                    child: PlaybackProgress(
                      builder: (context, ui) => LinearProgressIndicator(
                      value: _progress(ui),
                      minHeight: 2,
                      backgroundColor: palette.ink.withValues(alpha: 0.18),
                      valueColor: AlwaysStoppedAnimation<Color>(palette.accent),
                    )),
                  ),
                ),
              ),
            ],
          ),
        ),
      );
      return AnimatedBuilder(
        animation: _away,
        child: pill,
        builder: (context, child) {
          final away = _away.value;
          return Offstage(
            offstage: away == 1,
            child: Transform.translate(
              offset: Offset(0, _reach * away),
              child: Transform.scale(
                scale: 1 - 0.12 * away,
                child: Opacity(
                  // Glass cannot be faded halfway without losing its blur, so
                  // this waits until it is nearly gone.
                  opacity: 1 - ((away - 0.6) / 0.4).clamp(0.0, 1.0),
                  child: Semantics(
                    onDismiss: ui.canEndSession
                        ? () => unawaited(_endSession(ui))
                        : null,
                    child: child,
                  ),
                ),
              ),
            ),
          );
        },
      );
    }

    return BreezeGlassSurface(
      key: const ValueKey('desktop-floating-pill'),
      liquid: true,
      backdrop: widget.backdrop,
      borderRadius: BorderRadius.circular(22),
      appearance: ui.glassAppearance,
      themeMode: ui.themeMode,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final compactDesktop = constraints.maxWidth < 700;
          final tightDesktop = constraints.maxWidth < 540;
          return Row(
            children: [
              // Track info — click to expand Full/Immersive Player
              InkWell(
                key: const ValueKey('desktop-pill-open-player'),
                onLongPress: track == null ? null : () => ui.openContextMenu(track),
                onSecondaryTap: track == null ? null : () => ui.openContextMenu(track),
                onTap: () => ui.openBigPlayer(region: BigPlayerRegion.cover),
                borderRadius: BorderRadius.circular(12),
                child: SizedBox(
                  width: tightDesktop ? 116 : (compactDesktop ? 148 : 204),
                  child: Row(
                    children: [
                      BreezeArtworkBox(
                        track: track,
                        size: 44,
                        borderRadius: 10,
                        loadNetworkImage: widget.loadNetworkImage,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: AnimatedSwitcher(
                          duration: BreezeTokens.motion(
                            context,
                            const Duration(milliseconds: 220),
                          ),
                          switchInCurve: Curves.easeOutCubic,
                          switchOutCurve: Curves.easeInCubic,
                          layoutBuilder: (current, previous) => Stack(
                            alignment: Alignment.centerLeft,
                            children: [...previous, ?current],
                          ),
                          child: Column(
                            key: ValueKey('pill-meta-${track?.id ?? 'none'}'),
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                track?.title ?? t('Nothing playing'),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: palette.ink,
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.w600,
                                  shadows: shadow,
                                ),
                              ),
                              Text(
                                track == null ? 'Breeze' : ui.qualityLabel,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: palette.ink.withValues(alpha: 0.78),
                                  fontSize: 12,
                                  shadows: shadow,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              SizedBox(width: tightDesktop ? 6 : 12),
              // Centered transport + scrubber
              Expanded(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          if (!compactDesktop)
                            IconButton(
                              onPressed: ui.toggleShuffle,
                              icon: Icon(
                                Icons.shuffle_rounded,
                                size: 18,
                                color: ui.shuffle
                                    ? palette.accent
                                    : palette.ink.withValues(alpha: 0.78),
                              ),
                              visualDensity: VisualDensity.compact,
                              tooltip: t('Shuffle'),
                            ),
                          IconButton(
                            onPressed: () => unawaited(ui.previousTrack()),
                            icon: Icon(
                              Icons.skip_previous_rounded,
                              size: 22,
                              color: palette.ink,
                            ),
                            visualDensity: VisualDensity.compact,
                            padding: EdgeInsets.zero,
                            constraints: const BoxConstraints(
                              minWidth: 32,
                              minHeight: 32,
                            ),
                            tooltip: t('Previous'),
                          ),
                          const SizedBox(width: 4),
                          _MiniPlayCircle(
                            playing: ui.isPlaying,
                            palette: palette,
                            size: 36,
                            onTap: () => unawaited(ui.togglePlayPause()),
                          ),
                          const SizedBox(width: 4),
                          IconButton(
                            onPressed: () => unawaited(ui.nextTrack()),
                            icon: Icon(
                              Icons.skip_next_rounded,
                              size: 22,
                              color: palette.ink,
                            ),
                            visualDensity: VisualDensity.compact,
                            padding: EdgeInsets.zero,
                            constraints: const BoxConstraints(
                              minWidth: 32,
                              minHeight: 32,
                            ),
                            tooltip: t('Next'),
                          ),
                          if (!compactDesktop)
                            IconButton(
                              onPressed: ui.cycleRepeat,
                              icon: Icon(
                                ui.repeatMode == BreezeRepeatMode.one
                                    ? Icons.repeat_one_rounded
                                    : Icons.repeat_rounded,
                                size: 18,
                                color: ui.repeatMode != BreezeRepeatMode.off
                                    ? palette.accent
                                    : palette.ink.withValues(alpha: 0.78),
                              ),
                              visualDensity: VisualDensity.compact,
                              tooltip: t('Repeat'),
                            ),
                        ],
                      ),
                    ),
                    SizedBox(
                      height: 18,
                      width: double.infinity,
                      child: ui.isLive ? const BreezeLiveBar(size: 10) : PlaybackProgress(builder: (context, ui) {
                      final pos = ui.playback.position;
                      final remaining = total > pos ? total - pos : Duration.zero;
                      return Row(
                        children: [
                          Text(
                            _fmtTime(pos),
                            key: const ValueKey('desktop-pill-elapsed'),
                            style: TextStyle(
                              color: palette.ink.withValues(alpha: 0.78),
                              fontSize: 11,
                              fontWeight: FontWeight.w500,
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                              shadows: shadow,
                            ),
                          ),
                          const SizedBox(width: 4),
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
                                activeTrackColor: palette.accent,
                                inactiveTrackColor: palette.ink.withValues(
                                  alpha: 0.22,
                                ),
                                thumbColor: palette.accent,
                              ),
                              child: ChapterMarks(inset: 10, height: 3, child: Slider(
                                value: _progress(ui),
                                onChanged: totalSec > 0
                                    ? (v) => unawaited(
                                        ui.seekTo(
                                          Duration(
                                            milliseconds: (v * totalSec * 1000)
                                                .round(),
                                          ),
                                        ),
                                      )
                                    : null,
                              )),
                            ),
                          ),
                          const SizedBox(width: 4),
                          GestureDetector(
                            key: const ValueKey('desktop-pill-duration'),
                            onTap: () => setState(
                              () => _showRemaining = !_showRemaining,
                            ),
                            child: MouseRegion(
                              cursor: SystemMouseCursors.click,
                              child: Text(
                                totalSec <= 0
                                    ? '--:--'
                                    : (_showRemaining
                                          ? '-${_fmtTime(remaining)}'
                                          : _fmtTime(total)),
                                style: TextStyle(
                                  color: palette.ink.withValues(alpha: 0.78),
                                  fontSize: 11,
                                  fontWeight: FontWeight.w500,
                                  fontFeatures: const [
                                    FontFeature.tabularFigures(),
                                  ],
                                  shadows: shadow,
                                ),
                              ),
                            ),
                          ),
                        ],
                      );
                    }),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              // Right tools: EQ, Together, Play On (Audio Output)
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _PillChipButton(
                    key: const ValueKey('desktop-pill-eq'),
                    icon: Icons.tune_rounded,
                    label: tightDesktop ? '' : t('EQ'),
                    active: ui.audioEnhancementActive,
                    palette: palette,
                    onTap: () => ui.openSheet(BreezeSheetType.eq),
                  ),
                  const SizedBox(width: 6),
                  _PillChipButton(
                    key: const ValueKey('desktop-pill-together'),
                    icon: Icons.groups_2_outlined,
                    label: tightDesktop ? '' : t('Breeze Together'),
                    active: ui.togetherActive,
                    palette: palette,
                    onTap: () => ui.openSheet(BreezeSheetType.together),
                  ),
                  if (!tightDesktop) ...[
                    const SizedBox(width: 4),
                    IconButton(
                      key: const ValueKey('desktop-pill-playon'),
                      onPressed: () => ui.openSheet(BreezeSheetType.playOn),
                      icon: Icon(
                        Icons.devices_rounded,
                        size: 19,
                        color:
                            ui.remote != null ||
                                ui.activeDeviceName != 'This Device'
                            ? palette.accent
                            : palette.ink,
                      ),
                      visualDensity: VisualDensity.compact,
                      tooltip: t('Play On · Audio Output'),
                    ),
                  ],
                ],
              ),
            ],
          );
        },
      ),
    );
  }
}

class _MiniPlayCircle extends StatefulWidget {
  final bool playing;
  final BreezePalette palette;
  final double size;
  final VoidCallback onTap;

  const _MiniPlayCircle({
    required this.playing,
    required this.palette,
    required this.onTap,
    this.size = 34,
  });

  @override
  State<_MiniPlayCircle> createState() => _MiniPlayCircleState();
}

class _MiniPlayCircleState extends State<_MiniPlayCircle> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final dur = BreezeTokens.motion(
      context,
      const Duration(milliseconds: 180),
    );
    final reduced = BreezeTokens.isReducedMotion(context);
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: AnimatedScale(
        duration: dur,
        curve: Curves.easeOutCubic,
        scale: (!reduced && _hovered) ? 1.08 : 1.0,
        child: Material(
          color: widget.palette.accent,
          shape: const CircleBorder(),
          child: InkWell(
            onTap: widget.onTap,
            customBorder: const CircleBorder(),
            child: SizedBox(
              width: widget.size,
              height: widget.size,
              child: AnimatedSwitcher(
                duration: dur,
                switchInCurve: Curves.easeOutBack,
                switchOutCurve: Curves.easeInCubic,
                transitionBuilder: (child, anim) => ScaleTransition(
                  scale: Tween<double>(begin: 0.72, end: 1.0).animate(anim),
                  child: FadeTransition(opacity: anim, child: child),
                ),
                child: Icon(
                  widget.playing
                      ? Icons.pause_rounded
                      : Icons.play_arrow_rounded,
                  key: ValueKey(widget.playing),
                  color: widget.palette.accentInk,
                  size: widget.size * 0.60,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _PillChipButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final bool active;
  final BreezePalette palette;
  final VoidCallback onTap;

  const _PillChipButton({
    super.key,
    required this.icon,
    required this.label,
    required this.active,
    required this.palette,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(999),
      child: Container(
        padding: EdgeInsets.symmetric(
          horizontal: label.isEmpty ? 8 : 10,
          vertical: 6,
        ),
        decoration: BoxDecoration(
          color: active
              ? palette.accent.withValues(alpha: 0.24)
              : palette.ink.withValues(alpha: 0.10),
          borderRadius: BorderRadius.circular(999),
          border: Border.all(
            color: active
                ? palette.accent.withValues(alpha: 0.55)
                : palette.ink.withValues(alpha: 0.16),
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 15, color: active ? palette.accent : palette.ink),
            if (label.isNotEmpty) ...[
              const SizedBox(width: 5),
              Text(
                label,
                style: TextStyle(
                  color: active ? palette.accent : palette.ink,
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
