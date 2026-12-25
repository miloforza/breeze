import 'dart:async';
import 'package:flutter/material.dart';
import '../../src/queue.dart';
import '../i18n/i18n.dart';
import '../state/breeze_scope.dart';
import '../theme/breeze_brand.dart';
import '../theme/tokens.dart';
import 'artwork_box.dart';

/// Unified scrollable queue timeline (`History ↑ → Current Track → Continue Playing / ∞ AutoPlay`).
/// Playback transport stays pinned outside this scroll area.
class UnifiedQueueView extends StatefulWidget {
  final bool compact;
  final bool loadNetworkImage;

  const UnifiedQueueView({
    super.key,
    this.compact = false,
    this.loadNetworkImage = true,
  });

  @override
  State<UnifiedQueueView> createState() => _UnifiedQueueViewState();
}

class _UnifiedQueueViewState extends State<UnifiedQueueView> {
  final ScrollController _scrollController = ScrollController();
  final GlobalKey _currentKey = GlobalKey();

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  void _jumpToCurrent() {
    final ctx = _currentKey.currentContext;
    if (ctx != null) {
      unawaited(
        Scrollable.ensureVisible(
          ctx,
          duration: BreezeTokens.motion(
            context,
            const Duration(milliseconds: 280),
          ),
          curve: BreezeTokens.springCurve,
          alignment: 0.15,
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final ui = BreezeScope.of(context);
    final palette = ui.palette;
    final timeline = ui.timeline;
    final history = timeline.history.toList();
    final current = timeline.current;
    final upcoming = timeline.upcoming.toList();

    return ListView(
      key: const ValueKey('unified-queue-scroll'),
      controller: _scrollController,
      padding: EdgeInsets.symmetric(
        horizontal: widget.compact ? 4 : 12,
        vertical: 8,
      ),
      children: [
        if (history.isNotEmpty) ...[
          Row(
            children: [
              Flexible(
                child: Text(
                  t('History'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: palette.inkMuted,
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              const SizedBox(width: 4),
              if (current != null)
                TextButton(
                  key: const ValueKey('queue-jump-current'),
                  onPressed: _jumpToCurrent,
                  style: TextButton.styleFrom(
                    minimumSize: Size.zero,
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 4,
                    ),
                  ),
                  child: Text(
                    t('Current'),
                    style: TextStyle(color: palette.accent, fontSize: 12),
                  ),
                ),
              const Spacer(),
              TextButton(
                key: const ValueKey('queue-clear-history'),
                onPressed: ui.clearHistory,
                style: TextButton.styleFrom(
                  minimumSize: Size.zero,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 4,
                  ),
                ),
                child: Text(
                  t('Clear'),
                  style: TextStyle(color: palette.inkMuted, fontSize: 12),
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          for (final entry in history)
            _QueueTrackRow(
              entry: entry,
              palette: palette,
              dimmed: true,
              loadNetworkImage: widget.loadNetworkImage,
              onTap: () => unawaited(ui.selectQueueEntry(entry.queueId)),
              onMore: () => ui.openContextMenu(entry.track, queueId: entry.queueId),
            ),
          Divider(color: palette.hairline, height: 18),
        ],
        if (current != null)
          Container(
            key: _currentKey,
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
            decoration: BoxDecoration(
              color: palette.ink.withValues(alpha: 0.08),
              borderRadius: BorderRadius.circular(14),
            ),
            child: Row(
              children: [
                BreezeArtworkBox(
                  track: current.track,
                  size: widget.compact ? 46 : 52,
                  borderRadius: 10,
                  loadNetworkImage: widget.loadNetworkImage,
                  overlay: Center(
                    child: BreezeSoundwaveBadge(
                      playing: ui.isPlaying,
                      size: 24,
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        current.track.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: palette.ink,
                          fontSize: 14,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      Text(
                        current.track.artist,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: palette.inkMuted, fontSize: 12),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  onPressed: () => ui.toggleLike(current.track),
                  icon: Icon(
                    ui.reactionFor(current.track.id)?.name == 'like'
                        ? Icons.favorite_rounded
                        : Icons.favorite_border_rounded,
                    size: 19,
                    color: ui.reactionFor(current.track.id)?.name == 'like'
                        ? palette.likePink
                        : palette.inkMuted,
                  ),
                  visualDensity: VisualDensity.compact,
                  tooltip: t('Like'),
                ),
              ],
            ),
          ),
        const SizedBox(height: 12),
        // Mode buttons + AutoPlay infinity toggle
        Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    timeline.tail == Tail.manual
                        ? t('Up Next')
                        : t('Continue Playing'),
                    style: TextStyle(
                      color: palette.ink,
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  Text(
                    t(timeline.label),
                    key: const ValueKey('queue-tail-label'),
                    style: TextStyle(color: palette.inkMuted, fontSize: 12),
                  ),
                ],
              ),
            ),
            InkWell(
              key: const ValueKey('queue-autoplay-toggle'),
              onTap: ui.toggleAutoplay,
              borderRadius: BorderRadius.circular(999),
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 6,
                ),
                decoration: BoxDecoration(
                  color: timeline.autoplay
                      ? palette.accent
                      : palette.ink.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.all_inclusive_rounded,
                      size: 16,
                      color: timeline.autoplay
                          ? palette.accentInk
                          : palette.ink,
                    ),
                    const SizedBox(width: 5),
                    Text(
                      t('AutoPlay'),
                      style: TextStyle(
                        color: timeline.autoplay
                            ? palette.accentInk
                            : palette.ink,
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
        const SizedBox(height: 8),
        if (timeline.tail == Tail.loading)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 20),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: palette.accent,
                  ),
                ),
                const SizedBox(width: 10),
                Text(
                  t('Loading similar music...'),
                  style: TextStyle(color: palette.inkMuted, fontSize: 12),
                ),
              ],
            ),
          )
        else if (upcoming.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 22),
            child: Center(
              child: Text(
                t(timeline.label),
                textAlign: TextAlign.center,
                style: TextStyle(color: palette.inkMuted, fontSize: 13),
              ),
            ),
          )
        else
          for (final entry in upcoming)
            _QueueTrackRow(
              entry: entry,
              palette: palette,
              dimmed: false,
              loadNetworkImage: widget.loadNetworkImage,
              onTap: () => unawaited(ui.selectQueueEntry(entry.queueId)),
              onMore: () => ui.openContextMenu(entry.track, queueId: entry.queueId),
            ),
      ],
    );
  }
}

class _QueueTrackRow extends StatelessWidget {
  final QueueEntry entry;
  final BreezePalette palette;
  final bool dimmed;
  final bool loadNetworkImage;
  final VoidCallback onTap;
  final VoidCallback onMore;

  const _QueueTrackRow({
    required this.entry,
    required this.palette,
    required this.dimmed,
    required this.loadNetworkImage,
    required this.onTap,
    required this.onMore,
  });

  @override
  Widget build(BuildContext context) {
    return Opacity(
      opacity: dimmed ? 0.56 : 1.0,
      child: InkWell(
        onTap: onTap,
        onLongPress: onMore,
        onSecondaryTap: onMore,
        borderRadius: BorderRadius.circular(10),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
          child: Row(
            children: [
              BreezeArtworkBox(
                track: entry.track,
                size: 38,
                borderRadius: 8,
                loadNetworkImage: loadNetworkImage,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      entry.track.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: palette.ink,
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    Text(
                      entry.origin == Origin.autoplay
                          ? '${entry.track.artist} · ${t('AutoPlay')}'
                          : entry.track.artist,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: palette.inkMuted, fontSize: 12),
                    ),
                  ],
                ),
              ),
              IconButton(
                onPressed: onMore,
                icon: Icon(
                  Icons.more_horiz_rounded,
                  size: 18,
                  color: palette.inkMuted,
                ),
                visualDensity: VisualDensity.compact,
                tooltip: t('Track options'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
