import 'dart:async';
import 'dart:math' as math;
import 'dart:ui';
import 'package:flutter/material.dart';
import '../../src/json.dart';
import '../../src/models.dart';
import '../i18n/i18n.dart';
import '../state/breeze_scope.dart';
import '../state/ui_controller.dart';
import '../theme/glass_surface.dart';
import '../theme/tokens.dart';
import 'artwork_box.dart';
import 'download_tap.dart';

/// Holding (or right-clicking) [child] opens the song menu for [track].
class SongMenuArea extends StatelessWidget {
  final Track? track;

  /// Set where the song sits in a list it can be taken out of.
  final String? queueId, playlistId;
  final Widget child;

  const SongMenuArea({
    super.key,
    required this.track,
    required this.child,
    this.queueId,
    this.playlistId,
  });

  @override
  Widget build(BuildContext context) {
    final ui = BreezeScope.of(context);
    final track = this.track;
    if (track == null) return child;
    void open() =>
        ui.openContextMenu(track, queueId: queueId, playlistId: playlistId);
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onLongPress: () {
        unawaited(Feedback.forLongPress(context));
        open();
      },
      onSecondaryTap: open,
      child: child,
    );
  }
}

/// The song menu: one pane of clear glass that grows out of the spot that was
/// held or clicked, with the song, four quick actions and the full list.
class BreezeContextMenuOverlay extends StatefulWidget {
  final bool loadNetworkImage;

  const BreezeContextMenuOverlay({super.key, this.loadNetworkImage = true});

  @override
  State<BreezeContextMenuOverlay> createState() =>
      _BreezeContextMenuOverlayState();
}

class _BreezeContextMenuOverlayState extends State<BreezeContextMenuOverlay>
    with SingleTickerProviderStateMixin {
  static const _width = 292.0,
      _header = 66.0,
      _strip = 68.0,
      _row = 42.0,
      _pad = 6.0,
      _line = 1.0;

  late final AnimationController _anim = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 360),
    reverseDuration: const Duration(milliseconds: 200),
  );

  // Kept while the menu shrinks away.
  Track? _track;
  String? _queueId, _playlistId;
  Offset? _at;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final ui = BreezeScope.of(context);
    final next = ui.contextMenuTrack;
    final reduced = BreezeTokens.isReducedMotion(context);
    if (next != null) {
      final opening = _track == null || _anim.status == AnimationStatus.reverse;
      _track = next;
      _queueId = ui.contextMenuQueueId;
      _playlistId = ui.contextMenuPlaylistId;
      _at = ui.contextMenuAt;
      if (reduced) {
        _anim.value = 1;
      } else if (opening) {
        unawaited(_anim.forward(from: 0));
      }
    } else if (_track != null && _anim.status != AnimationStatus.reverse) {
      if (reduced) {
        _anim.value = 0;
        _track = null;
      } else {
        unawaited(
          _anim.reverse().whenComplete(() {
            if (mounted && _anim.isDismissed) setState(() => _track = null);
          }),
        );
      }
    }
  }

  @override
  void dispose() {
    _anim.dispose();
    super.dispose();
  }

  List<Widget> _rows(BreezeUiController ui, Track track, BreezePalette p) {
    void run(VoidCallback action, [String? toast]) {
      ui.closeContextMenu();
      action();
      if (toast != null) ui.showToast(toast);
    }

    final queued = ui.timeline.entries
        .where((e) => e.queueId == _queueId)
        .firstOrNull;
    Widget row(String id, IconData icon, String label, VoidCallback onTap) =>
        _MenuRow(
          key: ValueKey('ctx-$id'),
          icon: icon,
          label: t(label),
          palette: p,
          height: _row,
          onTap: onTap,
        );
    return [
      row(
        'play',
        Icons.play_arrow_rounded,
        'Play',
        () => run(() => unawaited(ui.playTrack(track))),
      ),
      row(
        'play-next',
        Icons.playlist_play_rounded,
        'Play Next',
        () => run(() => ui.playNext(track), t('Playing next')),
      ),
      row(
        'add-queue',
        Icons.queue_music_rounded,
        'Add to Queue',
        () => run(() => ui.addToQueue(track), t('Added to queue')),
      ),
      if (!track.live)
        row(
          'add-playlist',
          Icons.playlist_add_rounded,
          'Add to Playlist',
          () => run(() => ui.openSheet(BreezeSheetType.playlist, track: track)),
        ),
      if (track.source == 'youtube' && track.kind == 'music')
        row(
          'radio',
          Icons.sensors_rounded,
          'Start radio',
          () => run(() => unawaited(ui.startRadio(track))),
        ),
      if (object(track.catalog?['album'])['id'] != null)
        row(
          'go-album',
          Icons.album_rounded,
          'Go to Album',
          () => ui.openTrackAlbum(track),
        ),
      if (rows(
        track.catalog?['artists'],
      ).any((a) => '${a['id'] ?? ''}'.startsWith('UC')))
        row(
          'go-artist',
          Icons.person_rounded,
          'Go to Artist',
          () => ui.openTrackArtist(track),
        ),
      // On a PC, Share above already copies it.
      if (ui.phone != null)
        row(
          'copy-link',
          Icons.link_rounded,
          'Copy link',
          () => run(() => ui.copyTrackLink(track)),
        ),
      row(
        'stats',
        Icons.query_stats_rounded,
        'Stats & versions',
        () => run(() => ui.openSheet(BreezeSheetType.stats, track: track)),
      ),
      if (queued != null && queued.queueId != ui.timeline.current?.queueId)
        row(
          'remove-queue',
          Icons.remove_circle_outline_rounded,
          'Remove from queue',
          () => run(() => ui.removeFromQueue(queued.queueId)),
        ),
      if (_playlistId case final id?)
        row(
          'remove-playlist',
          Icons.remove_circle_outline_rounded,
          'Remove from playlist',
          () => run(() => ui.removeFromPlaylist(id, track.id)),
        ),
      if (track.kind == 'music') ...[
        row(
          'block-song',
          Icons.block_rounded,
          'Block song',
          () => run(() => ui.blockSong(track)),
        ),
        if (track.artist.trim().isNotEmpty)
          row(
            'block-artist',
            Icons.person_off_outlined,
            'Block artist',
            () => run(() => ui.blockArtist(track)),
          ),
      ],
    ];
  }

  void _share(BreezeUiController ui, Track track) {
    ui.closeContextMenu();
    ui.shareTrack(track);
  }

  @override
  Widget build(BuildContext context) {
    final ui = BreezeScope.of(context);
    final track = _track;
    if (track == null) return const SizedBox.shrink();
    final palette = ui.palette;
    final list = _rows(ui, track, palette);
    final safe = MediaQuery.paddingOf(context);
    return IgnorePointer(
      ignoring: ui.contextMenuTrack == null,
      child: LayoutBuilder(
        builder: (context, box) {
          final area = Rect.fromLTRB(
            12,
            safe.top + 12,
            box.maxWidth - 12,
            box.maxHeight - safe.bottom - 12,
          );
          final width = math.min(_width, area.width);
          final height = math.min(
            _header + _strip + list.length * _row + 2 * _line + _pad,
            area.height,
          );
          final at =
              _at ??
              Offset(
                box.maxWidth / 2 - width / 2,
                box.maxHeight / 2 - height / 2,
              );
          final target = Rect.fromLTWH(
            at.dx.clamp(area.left, math.max(area.left, area.right - width)),
            at.dy.clamp(area.top, math.max(area.top, area.bottom - height)),
            width,
            height,
          );
          final from = Rect.fromCenter(center: at, width: 44, height: 44);
          final phone = box.maxWidth < BreezeTokens.wideBreakpoint;
          // Painted once, then only moved and faded.
          final content = RepaintBoundary(
            child: _content(ui, track, palette, list),
          );
          return AnimatedBuilder(
            animation: _anim,
            child: content,
            builder: (context, child) {
              final opening = _anim.status != AnimationStatus.reverse;
              final v =
                  (opening
                          ? const Cubic(0.22, 1.2, 0.36, 1)
                          : Curves.easeInCubic)
                      .transform(_anim.value);
              final shade = Curves.easeOut.transform(_anim.value);
              return Stack(
                fit: StackFit.expand,
                children: [
                  GestureDetector(
                    key: const ValueKey('context-menu-backdrop'),
                    behavior: HitTestBehavior.opaque,
                    onTap: ui.closeContextMenu,
                    onSecondaryTap: ui.closeContextMenu,
                    // Blurring all of a phone's window for every picture of the
                    // growing menu held it up, for a blur hardly anyone sees.
                    child: phone
                        ? ColoredBox(
                            color: Colors.black.withValues(alpha: 0.34 * shade),
                          )
                        : BackdropFilter(
                            filter: ImageFilter.blur(
                              sigmaX: 3 * shade,
                              sigmaY: 3 * shade,
                            ),
                            child: ColoredBox(
                              color: Colors.black.withValues(
                                alpha: 0.26 * shade,
                              ),
                            ),
                          ),
                  ),
                  Positioned.fromRect(
                    rect: Rect.lerp(from, target, v)!,
                    // Clear glass appears at once; only the words fade in.
                    child: Opacity(
                      opacity: const Interval(0, 0.25).transform(_anim.value),
                      child: BreezeGlassSurface(
                        key: const ValueKey('breeze-context-menu'),
                        borderRadius: BorderRadius.circular(22),
                        appearance: ui.glassAppearance,
                        themeMode: ui.themeMode,
                        liquid: true,
                        soften: true,
                        child: Opacity(
                          opacity: const Interval(
                            0.2,
                            0.7,
                          ).transform(_anim.value),
                          child: OverflowBox(
                            alignment: Alignment.topLeft,
                            minWidth: target.width,
                            maxWidth: target.width,
                            minHeight: target.height,
                            maxHeight: target.height,
                            child: child,
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              );
            },
          );
        },
      ),
    );
  }

  Widget _content(
    BreezeUiController ui,
    Track track,
    BreezePalette palette,
    List<Widget> list,
  ) {
    final reaction = ui.reactionFor(track.id);
    final smart = ui.isSmartDownload(track.id);
    final saved = ui.isDownloaded(track.id) && !smart;
    Widget quick(
      String id,
      IconData icon,
      String label,
      VoidCallback onTap, {
      bool on = false,
    }) => Expanded(
      child: _QuickActionTile(
        key: ValueKey('ctx-$id'),
        icon: icon,
        label: t(label),
        palette: palette,
        on: on,
        onTap: onTap,
      ),
    );
    return Material(
      type: MaterialType.transparency,
      child: SingleChildScrollView(
        child: Column(
          children: [
            SizedBox(
              height: _header,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: Row(
                  children: [
                    BreezeArtworkBox(
                      track: track,
                      size: 46,
                      borderRadius: 10,
                      loadNetworkImage: widget.loadNetworkImage,
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            track.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: palette.ink,
                              fontSize: 14,
                              fontWeight: FontWeight.w700,
                              shadows: _halo(palette),
                            ),
                          ),
                          Text(
                            track.artist,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: palette.ink.withValues(alpha: 0.75),
                              fontSize: 12,
                              shadows: _halo(palette),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
            SizedBox(
              height: _strip,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 6),
                child: Row(
                  children: [
                    quick(
                      'favorite',
                      reaction == Reaction.like
                          ? Icons.favorite_rounded
                          : Icons.favorite_border_rounded,
                      'Like',
                      () {
                        ui.toggleLike(track);
                        ui.closeContextMenu();
                      },
                      on: reaction == Reaction.like,
                    ),
                    if (!track.live) quick(
                      'dislike',
                      reaction == Reaction.dislike
                          ? Icons.thumb_down_rounded
                          : Icons.thumb_down_outlined,
                      'Dislike',
                      () {
                        ui.toggleDislike(track);
                        ui.closeContextMenu();
                      },
                      on: reaction == Reaction.dislike,
                    ),
                    if (!track.live) quick(
                      'download',
                      saved
                          ? Icons.download_done_rounded
                          : Icons.download_rounded,
                      saved
                          ? 'Remove'
                          : smart
                          ? 'Keep'
                          : 'Download',
                      () {
                        ui.closeContextMenu();
                        saved
                            ? unawaited(askRemoveDownload(context, ui, track))
                            : ui.toggleDownload(track);
                      },
                      on: saved,
                    ),
                    quick(
                      'share',
                      Icons.ios_share_rounded,
                      ui.phone == null ? 'Copy link' : 'Share',
                      () => _share(ui, track),
                    ),
                  ],
                ),
              ),
            ),
            Divider(color: palette.hairline, height: _line, thickness: _line),
            ...list,
            const SizedBox(height: _pad),
          ],
        ),
      ),
    );
  }
}

/// A soft edge that keeps words readable over anything behind clear glass.
List<Shadow> _halo(BreezePalette palette) => [
  Shadow(
    color: (palette.ink.computeLuminance() > 0.5 ? Colors.black : Colors.white)
        .withValues(alpha: 0.55),
    blurRadius: 6,
  ),
];

class _QuickActionTile extends StatelessWidget {
  final IconData icon;
  final String label;
  final BreezePalette palette;
  final bool on;
  final VoidCallback onTap;

  const _QuickActionTile({
    super.key,
    required this.icon,
    required this.label,
    required this.palette,
    required this.on,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final color = on ? palette.accent : palette.ink;
    return Semantics(
      button: true,
      toggled: on,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(14),
        child: SizedBox.expand(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon, size: 21, color: color, shadows: _halo(palette)),
              const SizedBox(height: 4),
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: color,
                  fontSize: 11.5,
                  fontWeight: FontWeight.w600,
                  shadows: _halo(palette),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _MenuRow extends StatelessWidget {
  final IconData icon;
  final String label;
  final BreezePalette palette;
  final double height;
  final VoidCallback onTap;

  const _MenuRow({
    super.key,
    required this.icon,
    required this.label,
    required this.palette,
    required this.height,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) => InkWell(
    onTap: onTap,
    child: SizedBox(
      height: height,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 18),
        child: Row(
          children: [
            Icon(icon, size: 20, color: palette.ink, shadows: _halo(palette)),
            const SizedBox(width: 14),
            Expanded(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: palette.ink,
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                  shadows: _halo(palette),
                ),
              ),
            ),
          ],
        ),
      ),
    ),
  );
}
