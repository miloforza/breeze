import 'dart:async';
import 'package:flutter/material.dart';
import '../../src/models.dart';
import '../../src/catalog.dart';
import '../components/context_menu.dart';
import '../components/artwork_box.dart';
import '../components/catalog_widgets.dart';
import '../components/editorial_cover.dart';
import '../components/glass_menu.dart';
import '../components/phone_header.dart';
import '../i18n/genre_names.dart';
import '../i18n/i18n.dart';
import '../state/breeze_scope.dart';
import '../theme/tokens.dart';

/// Editorial Home screen preserving Breeze's Quick Picks + Breeze Together
/// header while upgrading horizontal rows to independent peek carousels and
/// clean borderless artwork.
class BreezeHomeScreen extends StatefulWidget {
  final bool wide;
  final double bottomInset;
  final bool loadNetworkImage;

  const BreezeHomeScreen({
    super.key,
    required this.wide,
    required this.bottomInset,
    this.loadNetworkImage = true,
  });

  @override
  State<BreezeHomeScreen> createState() => _BreezeHomeScreenState();
}

class _BreezeHomeScreenState extends State<BreezeHomeScreen> {
  bool _requested = false;

  bool get wide => widget.wide;
  double get bottomInset => widget.bottomInset;
  bool get loadNetworkImage => widget.loadNetworkImage;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_requested) {
      _requested = true;
      final ui = BreezeScope.of(context);
      ui.freshenHome();
      if (ui.onFindReleases != null) unawaited(ui.refreshReleases());
    }
  }

  @override
  Widget build(BuildContext context) {
    final ui = BreezeScope.of(context);
    final palette = ui.palette;
    final liked = ui.library.tracks
        .where((t) => ui.reactionFor(t.id) == Reaction.like)
        .toList();
    final sections = ui.homeSections;
    final forYou = sections
        .where((s) => s.tracks.isNotEmpty)
        .map((s) => s.tracks)
        .firstOrNull;
    final tracks =
        forYou ??
        (ui.catalogTracks.isNotEmpty
            ? [
                for (final t in ui.catalogTracks)
                  if (!ui.blocks.blocks(t)) t,
              ]
            : ui.library.tracks.toList());
    final quickPicks = tracks.take(6).toList();
    final mostPlayed = (liked.isNotEmpty ? liked : tracks).take(12).toList();
    final recentlyPlayed = ui.recentMusic.take(12).toList();

    return ListView(
      key: const ValueKey('home-scroll'),
      padding: EdgeInsets.fromLTRB(
        wide ? 28 : 16,
        wide ? 20 : 12,
        wide ? 28 : 16,
        bottomInset + 24,
      ),
      children: [
        if (!wide) ...[
          BreezePhoneHeader(loadNetworkImage: loadNetworkImage),
        ] else ...[
          Row(
            children: [
              Text(
                t('Home'),
                style: Theme.of(context).textTheme.headlineMedium,
              ),
              const Spacer(),
              BreezeGlassMenu<GlassAppearance>(
                key: const ValueKey('home-glass-style'),
                label: t('Glass style'),
                options: [
                  for (final (value, label) in const [
                    (GlassAppearance.clearGlass, 'Clear Glass'),
                    (GlassAppearance.frosted, 'Frosted'),
                    (GlassAppearance.solidOled, 'Solid OLED'),
                  ])
                    (value: value, label: t(label), id: 'home-glass-$label'),
                ],
                selected: ui.glassAppearance,
                onSelected: ui.setGlassAppearance,
              ),
            ],
          ),
          const SizedBox(height: 14),
        ],
        if (quickPicks.isEmpty && (ui.homeLoading || ui.homeError != null))
          CatalogStatus(
            loading: ui.homeLoading,
            error: ui.homeError,
            onRetry: () => unawaited(ui.refreshHome()),
          ),
        if (quickPicks.isNotEmpty) ...[
          GridView.builder(
            padding: EdgeInsets.zero,
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            itemCount: quickPicks.length,
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: wide ? 3 : 2,
              mainAxisSpacing: 8,
              crossAxisSpacing: 10,
              mainAxisExtent: 56,
            ),
            itemBuilder: (context, i) {
              final track = quickPicks[i];
              return SongMenuArea(
                track: track,
                child: InkWell(
                  // Alone, as from Search: AutoPlay goes on from it.
                  onTap: () => unawaited(ui.playTrack(track)),
                  borderRadius: BorderRadius.circular(12),
                  child: Container(
                    padding: const EdgeInsets.all(6),
                    decoration: BoxDecoration(
                      color: palette.surface,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: palette.hairline),
                    ),
                    child: Row(
                      children: [
                        BreezeArtworkBox(
                          track: track,
                          size: 42,
                          borderRadius: 8,
                          loadNetworkImage: loadNetworkImage,
                        ),
                        const SizedBox(width: 10),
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
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              Text(
                                track.artist,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: palette.inkMuted,
                                  fontSize: 12,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              );
            },
          ),
          const SizedBox(height: 22),
        ],
        if (recentlyPlayed.isNotEmpty) ...[
          HorizontalPeekSection(
            rowId: 'recently-played',
            title: t('Recently played'),
            tracks: recentlyPlayed,
            wide: wide,
            loadNetworkImage: loadNetworkImage,
          ),
          const SizedBox(height: 22),
        ],
        if (ui.releases.isNotEmpty) ...[
          EntityShelf(
            key: const ValueKey('home-releases'),
            title: t('Release Radar'),
            entities: ui.releases,
            wide: wide,
            loadNetworkImage: loadNetworkImage,
          ),
          const SizedBox(height: 22),
        ],
        for (final (i, section) in sections.indexed)
          // The first few of the first row are at the top already.
          if (section.tracks.isNotEmpty &&
              (section.tracks != forYou ||
                  section.tracks.length > quickPicks.length + 3)) ...[
            HorizontalPeekSection(
              rowId: 'home-$i',
              title: section.title,
              tracks: section.tracks == forYou
                  ? section.tracks.sublist(quickPicks.length)
                  : section.tracks,
              wide: wide,
              loadNetworkImage: loadNetworkImage,
            ),
            const SizedBox(height: 22),
          ] else if (section.entities.isNotEmpty) ...[
            EntityShelf(
              title: section.title,
              entities: section.entities,
              wide: wide,
              loadNetworkImage: loadNetworkImage,
            ),
            const SizedBox(height: 22),
          ],
        if (mostPlayed.isNotEmpty) ...[
          HorizontalPeekSection(
            rowId: 'most-played',
            title: liked.isNotEmpty ? t('Liked songs') : t('Most Played'),
            tracks: mostPlayed,
            wide: wide,
            loadNetworkImage: loadNetworkImage,
          ),
          const SizedBox(height: 22),
        ],
        if (ui.genres.isNotEmpty) ...[
          Text(
            t('Moods & genres'),
            style: TextStyle(
              color: palette.ink,
              fontSize: 19,
              fontWeight: FontWeight.w800,
              letterSpacing: -0.4,
            ),
          ),
          const SizedBox(height: 12),
          Wrap(
            key: const ValueKey('home-genres'),
            spacing: 10,
            runSpacing: 10,
            children: [
              for (final genre in ui.genres.take(wide ? 24 : 12))
                _GenreChip(genre: genre),
            ],
          ),
        ],
      ],
    );
  }
}

/// A row of large covers that remembers how far it was moved.
class HorizontalPeekSection extends StatefulWidget {
  final String rowId;
  final String title;
  final List<Track> tracks;
  final bool wide;
  final bool loadNetworkImage;

  const HorizontalPeekSection({
    super.key,
    required this.rowId,
    required this.title,
    required this.tracks,
    required this.wide,
    required this.loadNetworkImage,
  });

  @override
  State<HorizontalPeekSection> createState() => _HorizontalPeekSectionState();
}

class _HorizontalPeekSectionState extends State<HorizontalPeekSection> {
  ScrollController? _controller;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_controller == null) {
      final ui = BreezeScope.of(context);
      final initial = ui.searchState.rowOffsets[widget.rowId] ?? 0.0;
      _controller = ScrollController(initialScrollOffset: initial);
    }
  }

  @override
  void dispose() {
    _controller?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ui = BreezeScope.of(context);
    final palette = ui.palette;
    final cardWidth = widget.wide ? 168.0 : 154.0;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          widget.title,
          style: TextStyle(
            color: palette.ink,
            fontSize: 19,
            fontWeight: FontWeight.w800,
            letterSpacing: -0.4,
          ),
        ),
        const SizedBox(height: 12),
        SizedBox(
          height: cardWidth + 46,
          child: NotificationListener<ScrollEndNotification>(
            onNotification: (n) {
              ui.saveRowOffset(widget.rowId, n.metrics.pixels);
              return false;
            },
            child: ListView.separated(
              key: ValueKey('row-${widget.rowId}'),
              controller: _controller,
              scrollDirection: Axis.horizontal,
              itemCount: widget.tracks.length,
              separatorBuilder: (_, _) => const SizedBox(width: 14),
              itemBuilder: (context, i) => EditorialCoverCard(
                track: widget.tracks[i],
                desktopHover: widget.wide,
                width: cardWidth,
                loadNetworkImage: widget.loadNetworkImage,
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _GenreChip extends StatelessWidget {
  final CatalogEntity genre;
  const _GenreChip({required this.genre});

  @override
  Widget build(BuildContext context) {
    final ui = BreezeScope.of(context);
    final palette = ui.palette;
    final stripe = genre.color != 0
        ? Color(genre.color | 0xFF000000)
        : palette.accent;
    return InkWell(
      key: ValueKey('genre-${genre.title}'),
      onTap: () => ui.openEntity(genre),
      borderRadius: BorderRadius.circular(10),
      child: Container(
        width: 168,
        height: 44,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        decoration: BoxDecoration(
          color: palette.surface,
          borderRadius: BorderRadius.circular(10),
          border: Border(left: BorderSide(color: stripe, width: 5)),
        ),
        alignment: Alignment.centerLeft,
        child: Text(
          genreName(genre.title),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            color: palette.ink,
            fontSize: 13,
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
    );
  }
}
