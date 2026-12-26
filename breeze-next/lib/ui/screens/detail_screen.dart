import 'dart:async';
import 'package:flutter/material.dart';
import '../../src/catalog.dart';
import '../../src/models.dart';
import '../components/catalog_widgets.dart';
import '../components/genre_card.dart';
import '../i18n/genre_names.dart';
import '../i18n/i18n.dart';
import '../state/breeze_scope.dart';
import '../theme/tokens.dart';

/// Album / Artist / Playlist / Genre page pushed over the browse canvas.
/// Back (or `Esc`) returns to the originating route with its state intact.
class BreezeDetailScreen extends StatelessWidget {
  final bool wide;
  final double bottomInset;
  final bool loadNetworkImage;

  const BreezeDetailScreen({
    super.key,
    required this.wide,
    required this.bottomInset,
    this.loadNetworkImage = true,
  });

  @override
  Widget build(BuildContext context) {
    final ui = BreezeScope.of(context);
    final palette = ui.palette;
    final view = ui.detail;
    if (view == null) return const SizedBox.shrink();
    final page = view.page;
    final pad = EdgeInsets.fromLTRB(
      wide ? 28 : 16,
      wide ? 16 : 8,
      wide ? 28 : 16,
      bottomInset + 24,
    );

    final children = <Widget>[
      Row(
        children: [
          IconButton(
            key: const ValueKey('detail-back'),
            onPressed: ui.closeDetail,
            icon: Icon(Icons.arrow_back_rounded, color: palette.ink),
            tooltip: t('Back'),
          ),
          const Spacer(),
        ],
      ),
    ];

    if (view.loading || view.error != null) {
      children.add(_Header(
        entity: view.entity,
        title: view.entity.title,
        subtitle: view.entity.subtitle,
        thumbnail: view.entity.thumbnail,
        wide: wide,
        loadNetworkImage: loadNetworkImage,
      ));
      children.add(CatalogStatus(
        loading: view.loading,
        error: view.error,
        onRetry: () {
          ui.closeDetail();
          ui.openEntity(view.entity);
        },
      ));
    } else if (page is AlbumPage) {
      children.addAll([
        _Header(
          entity: view.entity,
          title: page.title,
          subtitle: [page.artist, page.subtitle]
              .where((s) => s.isNotEmpty)
              .join(' · '),
          thumbnail: page.thumbnail,
          wide: wide,
          loadNetworkImage: loadNetworkImage,
          tracks: page.tracks,
          onSubtitleTap: page.artistId.isEmpty
              ? null
              : () => ui.openEntity(CatalogEntity(
                  page.artistId,
                  page.artist,
                  kind: EntityKind.artist,
                )),
          saveName: page.title,
        ),
        const SizedBox(height: 12),
        for (final (i, track) in page.tracks.indexed)
          TrackListRow(
            track: track,
            contextTracks: page.tracks,
            number: i + 1,
            loadNetworkImage: loadNetworkImage,
          ),
        for (final section in page.related)
          if (section.entities.isNotEmpty) ...[
            const SizedBox(height: 24),
            EntityShelf(
              title: section.title,
              entities: section.entities,
              wide: wide,
              loadNetworkImage: loadNetworkImage,
            ),
          ],
      ]);
    } else if (page is ArtistPage) {
      children.addAll([
        _Header(
          entity: view.entity,
          title: page.name,
          subtitle: page.description,
          thumbnail: page.thumbnail,
          wide: wide,
          loadNetworkImage: loadNetworkImage,
          tracks: page.topSongs,
          canFollow: Library.canFollow(page.id) && page.name.isNotEmpty,
        ),
        if (page.topSongs.isNotEmpty) ...[
          const SizedBox(height: 18),
          _SectionTitle(t('Top songs'), palette: palette),
          for (final track in page.topSongs)
            TrackListRow(
              track: track,
              contextTracks: page.topSongs,
              loadNetworkImage: loadNetworkImage,
            ),
        ],
        for (final section in page.sections)
          if (section.entities.isNotEmpty) ...[
            const SizedBox(height: 24),
            EntityShelf(
              title: section.title,
              entities: section.entities,
              wide: wide,
              loadNetworkImage: loadNetworkImage,
            ),
          ] else if (section.tracks.isNotEmpty) ...[
            const SizedBox(height: 24),
            _SectionTitle(section.title, palette: palette),
            for (final track in section.tracks.take(10))
              TrackListRow(
                track: track,
                contextTracks: section.tracks,
                loadNetworkImage: loadNetworkImage,
              ),
          ],
      ]);
    } else if (page is PlaylistPage) {
      children.addAll([
        _Header(
          entity: view.entity,
          title: page.title,
          subtitle: [
            page.subtitle,
            countLabel(page.tracks.length, '{count} song', '{count} songs'),
          ].where((s) => s.isNotEmpty).join(' · '),
          thumbnail: page.thumbnail,
          wide: wide,
          loadNetworkImage: loadNetworkImage,
          tracks: page.tracks,
          saveName: page.title,
        ),
        const SizedBox(height: 12),
        for (final track in page.tracks)
          TrackListRow(
            track: track,
            contextTracks: page.tracks,
            loadNetworkImage: loadNetworkImage,
          ),
      ]);
    } else if (page is List<CatalogSection>) {
      children.addAll([
        _Header(
          entity: view.entity,
          title: genreName(view.entity.title),
          subtitle: t('Genres'),
          thumbnail: '',
          wide: wide,
          loadNetworkImage: loadNetworkImage,
          art: view.entity.id == animeGenre.id ? 'anime' : null,
          tracks: view.entity.id == animeGenre.id
              ? [for (final section in page) ...section.tracks]
              : const [],
        ),
        for (final section in page) ...[
          const SizedBox(height: 24),
          if (section.entities.isNotEmpty)
            EntityShelf(
              title: section.title,
              entities: section.entities,
              wide: wide,
              loadNetworkImage: loadNetworkImage,
            )
          else ...[
            _SectionTitle(section.title, palette: palette),
            for (final track in section.tracks.take(10))
              TrackListRow(
                track: track,
                contextTracks: section.tracks,
                loadNetworkImage: loadNetworkImage,
              ),
          ],
        ],
      ]);
    }

    return ListView(
      key: ValueKey('detail-${view.entity.id}'),
      padding: pad,
      children: children,
    );
  }
}

class _SectionTitle extends StatelessWidget {
  final String text;
  final BreezePalette palette;
  const _SectionTitle(this.text, {required this.palette});

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 8),
    child: Text(
      text,
      style: TextStyle(
        color: palette.ink,
        fontSize: 19,
        fontWeight: FontWeight.w800,
        letterSpacing: -0.4,
      ),
    ),
  );
}

class _Header extends StatelessWidget {
  final CatalogEntity entity;
  final String title, subtitle, thumbnail;
  final bool wide;
  final bool loadNetworkImage;
  final List<Track> tracks;
  final VoidCallback? onSubtitleTap;
  final String? saveName;
  final bool canFollow;

  /// A picture of ours, see `GenreCard`, in place of a cover.
  final String? art;

  const _Header({
    required this.entity,
    required this.title,
    required this.subtitle,
    required this.thumbnail,
    required this.wide,
    required this.loadNetworkImage,
    this.tracks = const [],
    this.onSubtitleTap,
    this.saveName,
    this.canFollow = false,
    this.art,
  });

  @override
  Widget build(BuildContext context) {
    final ui = BreezeScope.of(context);
    final palette = ui.palette;
    final size = wide ? 200.0 : 150.0;
    // The card that was pressed, wherever it has a picture.
    final own =
        this.art ??
        (entity.kind == EntityKind.genre ? genreArt(entity.title) : null);
    final art = own != null
        ? SizedBox.square(
            dimension: size,
            child: GenreCard(
              title: '',
              art: own,
              color: Color(0xFF000000 | entity.color),
            ),
          )
        : EntityArtwork(
            entity: CatalogEntity(
              entity.id,
              title,
              thumbnail: thumbnail.isNotEmpty ? thumbnail : entity.thumbnail,
              kind: entity.kind,
              color: entity.color,
            ),
            size: size,
            loadNetworkImage: loadNetworkImage,
          );
    final info = Column(
      crossAxisAlignment: wide
          ? CrossAxisAlignment.start
          : CrossAxisAlignment.center,
      children: [
        Text(
          title,
          key: const ValueKey('detail-title'),
          textAlign: wide ? TextAlign.start : TextAlign.center,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            color: palette.ink,
            fontSize: wide ? 30 : 22,
            fontWeight: FontWeight.w800,
            letterSpacing: -0.8,
          ),
        ),
        if (subtitle.isNotEmpty) ...[
          const SizedBox(height: 6),
          InkWell(
            onTap: onSubtitleTap,
            child: Text(
              subtitle,
              key: const ValueKey('detail-subtitle'),
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              textAlign: wide ? TextAlign.start : TextAlign.center,
              style: TextStyle(
                color: onSubtitleTap != null ? palette.accent : palette.inkMuted,
                fontSize: 13.5,
              ),
            ),
          ),
        ],
        if (tracks.isNotEmpty || canFollow) ...[
          const SizedBox(height: 14),
          Wrap(
            spacing: 10,
            runSpacing: 8,
            alignment: wide ? WrapAlignment.start : WrapAlignment.center,
            children: [
              if (tracks.isNotEmpty) ...[
                FilledButton.icon(
                  key: const ValueKey('detail-play'),
                  onPressed: () => unawaited(
                    ui.playTrack(tracks.first, contextTracks: tracks),
                  ),
                  icon: const Icon(Icons.play_arrow_rounded),
                  label: Text(t('Play')),
                ),
                OutlinedButton.icon(
                  key: const ValueKey('detail-shuffle'),
                  onPressed: () {
                    final shuffled = [...tracks]..shuffle();
                    unawaited(
                      ui.playTrack(shuffled.first, contextTracks: shuffled),
                    );
                  },
                  icon: const Icon(Icons.shuffle_rounded),
                  label: Text(t('Shuffle')),
                ),
              ],
              if (canFollow)
                OutlinedButton.icon(
                  key: const ValueKey('detail-follow'),
                  onPressed: () => ui.toggleFollow(entity.id, title),
                  icon: Icon(
                    ui.library.follows(entity.id)
                        ? Icons.check_rounded
                        : Icons.person_add_alt_1_rounded,
                  ),
                  label: Text(
                    ui.library.follows(entity.id) ? t('Following') : t('Follow'),
                  ),
                ),
              if (saveName != null)
                OutlinedButton.icon(
                  key: const ValueKey('detail-save'),
                  onPressed: () => ui.savePlaylistCopy(saveName!, tracks),
                  icon: const Icon(Icons.library_add_rounded),
                  label: Text(
                    entity.kind == EntityKind.album
                        ? t('Save album')
                        : t('Save playlist'),
                  ),
                ),
            ],
          ),
        ],
      ],
    );
    return wide
        ? Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              art,
              const SizedBox(width: 24),
              Expanded(child: info),
            ],
          )
        : Column(children: [art, const SizedBox(height: 14), info]);
  }
}
