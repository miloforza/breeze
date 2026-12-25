import 'dart:async';
import 'package:flutter/material.dart';
import '../../src/catalog.dart';
import '../../src/models.dart';
import '../../src/search.dart' show searchRefused;
import '../i18n/genre_names.dart';
import '../i18n/i18n.dart';
import '../state/breeze_scope.dart';
import '../theme/ambient_tint.dart';
import '../theme/breeze_brand.dart';
import '../theme/tokens.dart';
import 'artwork_box.dart';
import 'swipe_actions.dart';

/// Square (album/playlist) or round (artist) entity artwork with a Breeze
/// gradient fallback when offline or in tests.
class EntityArtwork extends StatelessWidget {
  final CatalogEntity entity;
  final double size;
  final bool loadNetworkImage;

  const EntityArtwork({
    super.key,
    required this.entity,
    required this.size,
    this.loadNetworkImage = true,
  });

  @override
  Widget build(BuildContext context) {
    final round = entity.kind == EntityKind.artist;
    final tint = ArtworkPalette.forSeed(entity.id);
    final color = entity.color;
    Widget fallback = Container(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: color != 0
              ? [Color(color | 0xFF000000), Color(color | 0xFF000000).withValues(alpha: 0.55)]
              : [tint.accent, tint.primary, tint.secondary],
        ),
      ),
      alignment: Alignment.bottomLeft,
      padding: EdgeInsets.all(size * 0.08),
      child: entity.kind == EntityKind.genre
          ? Text(
              genreName(entity.title),
              maxLines: 2,
              style: TextStyle(
                color: Colors.white,
                fontWeight: FontWeight.w800,
                fontSize: (size * 0.12).clamp(12, 18),
              ),
            )
          : null,
    );
    // A row in a list needs no large picture.
    final small = size <= 60;
    final thumb = largeArt(entity.thumbnail, small ? 180 : 544);
    final visual = loadNetworkImage && thumb.startsWith('https://')
        ? Image.network(
            thumb,
            fit: BoxFit.cover,
            cacheHeight: small ? 180 : null,
            filterQuality: FilterQuality.medium,
            // Never an empty hole while it loads.
            frameBuilder: (_, child, frame, _) =>
                frame == null ? fallback : child,
            errorBuilder: (_, _, _) => fallback,
          )
        : fallback;
    return SizedBox(
      width: size,
      height: size,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(round ? size / 2 : 12),
        child: visual,
      ),
    );
  }
}

/// Editorial card for albums, playlists, artists and genres (no corner
/// badges; smooth hover zoom; opens the detail page).
class EntityCard extends StatefulWidget {
  final CatalogEntity entity;
  final double width;
  final bool loadNetworkImage;

  const EntityCard({
    super.key,
    required this.entity,
    this.width = 160,
    this.loadNetworkImage = true,
  });

  @override
  State<EntityCard> createState() => _EntityCardState();
}

class _EntityCardState extends State<EntityCard> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final ui = BreezeScope.of(context);
    final palette = ui.palette;
    final round = widget.entity.kind == EntityKind.artist;
    final dur = BreezeTokens.motion(
      context,
      const Duration(milliseconds: 220),
    );
    final reduced = BreezeTokens.isReducedMotion(context);
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: SizedBox(
        width: widget.width,
        child: InkWell(
          key: ValueKey('entity-${widget.entity.id}'),
          borderRadius: BorderRadius.circular(12),
          onTap: () => ui.openEntity(widget.entity),
          child: Column(
            crossAxisAlignment: round
                ? CrossAxisAlignment.center
                : CrossAxisAlignment.start,
            children: [
              AnimatedContainer(
                duration: dur,
                curve: Curves.easeOutCubic,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(
                    round ? widget.width / 2 : 12,
                  ),
                  boxShadow: _hovered
                      ? [
                          BoxShadow(
                            color: Colors.black.withValues(alpha: 0.32),
                            blurRadius: 16,
                            offset: const Offset(0, 7),
                          ),
                        ]
                      : const [],
                ),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(
                    round ? widget.width / 2 : 12,
                  ),
                  child: AnimatedScale(
                    duration: dur,
                    curve: Curves.easeOutCubic,
                    scale: (!reduced && _hovered) ? 1.045 : 1.0,
                    child: EntityArtwork(
                      entity: widget.entity,
                      size: widget.width,
                      loadNetworkImage: widget.loadNetworkImage,
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 8),
              Text(
                widget.entity.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: palette.ink,
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                ),
              ),
              if (widget.entity.subtitle.isNotEmpty)
                Text(
                  widget.entity.subtitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: palette.inkMuted, fontSize: 12),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// A titled horizontal shelf of entity cards (Home, Artist, Genre pages).
class EntityShelf extends StatelessWidget {
  final String title;
  final List<CatalogEntity> entities;
  final bool wide;
  final bool loadNetworkImage;

  const EntityShelf({
    super.key,
    required this.title,
    required this.entities,
    required this.wide,
    this.loadNetworkImage = true,
  });

  @override
  Widget build(BuildContext context) {
    final ui = BreezeScope.of(context);
    final palette = ui.palette;
    final width = wide ? 160.0 : 140.0;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          style: TextStyle(
            color: palette.ink,
            fontSize: 19,
            fontWeight: FontWeight.w800,
            letterSpacing: -0.4,
          ),
        ),
        const SizedBox(height: 12),
        SizedBox(
          height: width + 52,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: entities.length,
            separatorBuilder: (_, _) => const SizedBox(width: 14),
            itemBuilder: (context, i) => EntityCard(
              entity: entities[i],
              width: width,
              loadNetworkImage: loadNetworkImage,
            ),
          ),
        ),
      ],
    );
  }
}

String formatDuration(num seconds) {
  final s = seconds.round();
  if (s <= 0) return '';
  final h = s ~/ 3600, m = (s % 3600) ~/ 60, r = s % 60;
  final mm = h > 0 ? m.toString().padLeft(2, '0') : '$m';
  return '${h > 0 ? '$h:' : ''}$mm:${r.toString().padLeft(2, '0')}';
}

/// One track row used by Album / Artist / Playlist pages and Podcasts.
class TrackListRow extends StatelessWidget {
  final Track track;
  final List<Track> contextTracks;
  final int? number;
  final bool loadNetworkImage;
  final String? trailingNote;
  final VoidCallback? onTap;

  const TrackListRow({
    super.key,
    required this.track,
    required this.contextTracks,
    this.number,
    this.loadNetworkImage = true,
    this.trailingNote,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final ui = BreezeScope.of(context);
    final palette = ui.palette;
    final current = ui.currentTrack?.id == track.id;
    final downloaded = ui.isDownloaded(track.id);
    final progress = ui.downloadProgress(track.id);
    return SwipeActions(track: track, child: InkWell(
      key: ValueKey('track-row-${track.id}'),
      onTap:
          onTap ??
          () => unawaited(ui.playTrack(track, contextTracks: contextTracks)),
      onLongPress: () => ui.openContextMenu(track),
      onSecondaryTap: () => ui.openContextMenu(track),
      borderRadius: BorderRadius.circular(10),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 4),
        child: Row(
          children: [
            if (number != null)
              SizedBox(
                width: 28,
                child: current
                    ? BreezeSoundwaveBadge(
                        playing: ui.isPlaying,
                        size: 16,
                        color: palette.playingGreen,
                      )
                    : Text(
                        '$number',
                        style: TextStyle(color: palette.inkMuted, fontSize: 13),
                      ),
              )
            else ...[
              BreezeArtworkBox(
                track: track,
                size: 44,
                borderRadius: 8,
                loadNetworkImage: loadNetworkImage,
              ),
              const SizedBox(width: 12),
            ],
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    track.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: current ? palette.playingGreen : palette.ink,
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  Text(
                    trailingNote == null
                        ? track.artist
                        : '${track.artist} · $trailingNote',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: palette.inkMuted, fontSize: 12.5),
                  ),
                ],
              ),
            ),
            if (progress != null)
              SizedBox(
                width: 16,
                height: 16,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  value: progress > 0 ? progress : null,
                ),
              )
            else if (downloaded)
              Icon(
                Icons.download_done_rounded,
                size: 16,
                color: palette.inkMuted,
              ),
            const SizedBox(width: 8),
            Text(
              formatDuration(track.duration),
              style: TextStyle(color: palette.inkMuted, fontSize: 12),
            ),
            IconButton(
              onPressed: () => ui.openContextMenu(track),
              icon: Icon(Icons.more_horiz_rounded, color: palette.inkMuted),
              tooltip: t('More'),
            ),
          ],
        ),
      ),
    ));
  }
}

/// Centered loading / error / empty state for network-backed screens.
class CatalogStatus extends StatelessWidget {
  final bool loading;
  final String? error;
  final String? empty;
  final VoidCallback? onRetry;

  const CatalogStatus({
    super.key,
    this.loading = false,
    this.error,
    this.empty,
    this.onRetry,
  });

  @override
  Widget build(BuildContext context) {
    final ui = BreezeScope.of(context);
    final palette = ui.palette;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 36),
      child: Center(
        child: loading
            ? const CircularProgressIndicator()
            : Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    error == searchRefused
                        ? t(searchRefused)
                        : error != null
                        ? t('Could not load this page.')
                        : (empty ?? ''),
                    textAlign: TextAlign.center,
                    style: TextStyle(color: palette.inkMuted, fontSize: 13),
                  ),
                  if (error != null && onRetry != null)
                    TextButton(onPressed: onRetry, child: Text(t('Retry'))),
                ],
              ),
      ),
    );
  }
}
