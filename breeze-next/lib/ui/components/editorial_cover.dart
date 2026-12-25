import 'dart:async';
import 'package:flutter/material.dart';
import '../../src/models.dart';
import '../i18n/i18n.dart';
import '../state/breeze_scope.dart';
import '../theme/breeze_brand.dart';
import '../theme/tokens.dart';
import 'artwork_box.dart';

/// Clean editorial album/track cover card:
/// - Zero corner `+` or `play` stamps at rest (especially on mobile).
/// - Subtle pointer-hover play & context menu controls on desktop only.
/// - Breeze soundwave indicator overlaid when this track is active.
class EditorialCoverCard extends StatefulWidget {
  final Track track;
  final List<Track>? contextTracks;
  final bool desktopHover;
  final double? width;
  final bool loadNetworkImage;

  const EditorialCoverCard({
    super.key,
    required this.track,
    this.contextTracks,
    this.desktopHover = false,
    this.width,
    this.loadNetworkImage = true,
  });

  @override
  State<EditorialCoverCard> createState() => _EditorialCoverCardState();
}

class _EditorialCoverCardState extends State<EditorialCoverCard> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final ui = BreezeScope.of(context);
    final palette = ui.palette;
    final isCurrent = ui.currentTrack?.id == widget.track.id;

    final hoverDur = BreezeTokens.motion(
      context,
      const Duration(milliseconds: 220),
    );
    final reduced = BreezeTokens.isReducedMotion(context);
    final showHover = widget.desktopHover && _hovered;

    final card = MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: widget.desktopHover ? (_) => setState(() => _hovered = true) : null,
      onExit: widget.desktopHover ? (_) => setState(() => _hovered = false) : null,
      child: GestureDetector(
        onTap: () => unawaited(
          ui.playTrack(widget.track, contextTracks: widget.contextTracks),
        ),
        onLongPress: () => ui.openContextMenu(widget.track),
        onSecondaryTap: () => ui.openContextMenu(widget.track),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            AnimatedContainer(
              duration: hoverDur,
              curve: Curves.easeOutCubic,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(12),
                boxShadow: showHover
                    ? [
                        BoxShadow(
                          color: Colors.black.withValues(alpha: 0.36),
                          blurRadius: 18,
                          offset: const Offset(0, 8),
                        ),
                      ]
                    : const [],
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(12),
                child: Stack(
                  children: [
                    AnimatedScale(
                      duration: hoverDur,
                      curve: Curves.easeOutCubic,
                      scale: (!reduced && showHover) ? 1.045 : 1.0,
                      child: BreezeArtworkBox(
                        track: widget.track,
                        borderRadius: 12,
                        loadNetworkImage: widget.loadNetworkImage,
                        overlay: isCurrent
                            ? Center(
                                child: BreezeSoundwaveBadge(
                                  playing: ui.isPlaying,
                                  size: 32,
                                ),
                              )
                            : null,
                      ),
                    ),
                    if (widget.desktopHover)
                      Positioned.fill(
                        child: IgnorePointer(
                          ignoring: !showHover,
                          child: AnimatedOpacity(
                            duration: hoverDur,
                            curve: Curves.easeOutCubic,
                            opacity: showHover ? 1.0 : 0.0,
                            child: Container(
                              color: Colors.black.withValues(alpha: 0.30),
                              padding: const EdgeInsets.all(8),
                              child: Align(
                                alignment: Alignment.bottomRight,
                                child: AnimatedSlide(
                                  duration: hoverDur,
                                  curve: Curves.easeOutCubic,
                                  offset: (showHover || reduced)
                                      ? Offset.zero
                                      : const Offset(0, 0.25),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      _HoverCircleButton(
                                        icon: Icons.more_horiz_rounded,
                                        tooltip: t('More options'),
                                        onTap: () =>
                                            ui.openContextMenu(widget.track),
                                      ),
                                      const SizedBox(width: 6),
                                      _HoverCircleButton(
                                        icon: Icons.play_arrow_rounded,
                                        tooltip: t('Play'),
                                        filled: true,
                                        accent: palette.accent,
                                        accentInk: palette.accentInk,
                                        onTap: () => unawaited(
                                          ui.playTrack(
                                            widget.track,
                                            contextTracks: widget.contextTracks,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 8),
            Text(
              widget.track.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: palette.ink,
                fontSize: 13.5,
                fontWeight: FontWeight.w600,
                letterSpacing: -0.2,
              ),
            ),
            const SizedBox(height: 2),
            Text(
              widget.track.artist,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: palette.inkMuted, fontSize: 12),
            ),
          ],
        ),
      ),
    );

    if (widget.width != null) {
      return SizedBox(width: widget.width, child: card);
    }
    return card;
  }
}

class _HoverCircleButton extends StatelessWidget {
  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;
  final bool filled;
  final Color? accent;
  final Color? accentInk;

  const _HoverCircleButton({
    required this.icon,
    required this.tooltip,
    required this.onTap,
    this.filled = false,
    this.accent,
    this.accentInk,
  });

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(999),
        child: Container(
          width: 34,
          height: 34,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: filled
                ? (accent ?? Colors.white)
                : Colors.black.withValues(alpha: 0.55),
          ),
          child: Icon(
            icon,
            size: 18,
            color: filled ? (accentInk ?? Colors.black) : Colors.white,
          ),
        ),
      ),
    );
  }
}
