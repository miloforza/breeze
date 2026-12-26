import 'dart:async';
import 'package:flutter/material.dart';
import '../../src/catalog.dart';
import '../../src/models.dart';
import '../components/artwork_box.dart';
import '../components/genre_card.dart';
import '../components/profile_avatar.dart';
import '../i18n/genre_names.dart';
import '../i18n/i18n.dart';
import '../shells/tv_shell.dart';
import '../state/breeze_scope.dart';
import '../state/ui_controller.dart';
import 'tv_focus.dart';
import 'tv_widgets.dart';

/// A page of rows that scrolls with the focus. Rows near the screen are built
/// ahead, so the remote always finds the next one.
class TvPageList extends StatelessWidget {
  final int count;
  final IndexedWidgetBuilder builder;
  final String id;
  const TvPageList({
    super.key,
    required this.id,
    required this.count,
    required this.builder,
  });

  @override
  Widget build(BuildContext context) => ListView.builder(
    key: PageStorageKey('tv-list-$id'),
    padding: const EdgeInsets.only(top: Tv.top + 4, bottom: Tv.top + 40),
    scrollCacheExtent: const ScrollCacheExtent.pixels(640),
    itemCount: count,
    itemBuilder: builder,
  );
}

/// Leaves room for the ring on the left and the overscan on the right.
class TvInset extends StatelessWidget {
  final Widget child;
  final double bottom;
  const TvInset({super.key, required this.child, this.bottom = 0});

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.fromLTRB(Tv.ring, 0, Tv.side, bottom),
    child: child,
  );
}

/// A genre or topic, in its own colour.
class TvTopic extends StatelessWidget {
  static const width = 190.0, height = 104.0;
  final String title;
  final Color color;
  final VoidCallback onSelect;
  final VoidCallback? onMenu;
  final Duration hold;
  final bool selected;
  final String tag;

  /// One of the pictures of [genreColors].
  final String? art;
  const TvTopic({
    super.key,
    required this.title,
    required this.color,
    required this.onSelect,
    this.onMenu,
    this.hold = Tv.hold,
    this.selected = false,
    this.tag = '',
    this.art,
  });

  static const colors = [
    Color(0xFF8E5AC8),
    Color(0xFF2F7DB5),
    Color(0xFFB5503C),
    Color(0xFF3B8F6B),
    Color(0xFFAD7A24),
    Color(0xFFB04475),
    Color(0xFF4A5FC1),
    Color(0xFF6C7A2E),
  ];

  @override
  Widget build(BuildContext context) {
    // Deep enough for white words in every genre's colour.
    final hsl = HSLColor.fromColor(color);
    final deep = hsl.withLightness(hsl.lightness.clamp(0.22, 0.44)).toColor();
    return SizedBox(
      width: width,
      height: height,
      child: TvFocusable(
        tag: tag,
        label: title,
        selected: selected ? true : null,
        onSelect: onSelect,
        onMenu: onMenu,
        hold: hold,
        builder: (context, focused) => ExcludeSemantics(
          child: GenreCard(title: title, art: art, color: deep, fontSize: 17),
        ),
      ),
    );
  }
}

Color topicColor(CatalogEntity genre, int i) => genre.color != 0
    ? Color(genre.color | 0xFF000000)
    : TvTopic.colors[i % TvTopic.colors.length];

/// Rows for the sections of a catalogue page.
List<WidgetBuilder> tvSections(
  BreezeUiController ui,
  Iterable<CatalogSection> sections, {
  required bool loadNetworkImage,
}) => [
  for (final s in sections)
    if (s.entities.isNotEmpty)
      (_) => tvEntities(ui, s.title, s.entities, loadNetworkImage)
    else if (s.tracks.isNotEmpty)
      (_) => tvTracks(ui, s.title, s.tracks, loadNetworkImage),
];

Widget tvEntities(
  BreezeUiController ui,
  String title,
  List<CatalogEntity> entities,
  bool loadNetworkImage,
) => TvShelf(
  title: title,
  count: entities.length,
  card: (_, i) => TvCard.entity(
    entities[i],
    key: ValueKey('tv-entity-${entities[i].id}'),
    ui: ui,
    loadNetworkImage: loadNetworkImage,
  ),
);

Widget tvTracks(
  BreezeUiController ui,
  String title,
  List<Track> tracks,
  bool loadNetworkImage, {
  bool entry = false,
  bool alone = false,
}) => TvShelf(
  title: title,
  count: tracks.length,
  card: (_, i) => TvCard.track(
    tracks[i],
    key: ValueKey('tv-track-${tracks[i].id}'),
    tag: entry && i == 0 ? tvEntry : '',
    among: tracks,
    ui: ui,
    loadNetworkImage: loadNetworkImage,
    // On Home a song plays by itself, and AutoPlay goes on from it.
    onSelect: alone ? () => unawaited(ui.playTrack(tracks[i])) : null,
  ),
);

/// Home: what is playing, then rows of large covers.
class TvHome extends StatefulWidget {
  final bool loadNetworkImage;
  const TvHome({super.key, required this.loadNetworkImage});

  @override
  State<TvHome> createState() => _TvHomeState();
}

class _TvHomeState extends State<TvHome> {
  bool _asked = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_asked) return;
    _asked = true;
    final ui = BreezeScope.of(context);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      ui.freshenHome();
      if (ui.onFindReleases != null) unawaited(ui.refreshReleases());
    });
  }

  @override
  Widget build(BuildContext context) {
    final ui = BreezeScope.of(context), net = widget.loadNetworkImage;
    final sections = ui.homeSections;
    final liked = ui.likedTracks;
    final known = ui.catalogTracks.isNotEmpty
        ? [
            for (final t in ui.catalogTracks)
              if (!ui.blocks.blocks(t)) t,
          ]
        : ui.library.tracks.toList();
    final recent = ui.recentMusic.take(16).toList();
    final track = ui.currentTrack;
    var first = track == null;
    // The first row of covers gets the focus when nothing plays yet.
    bool entry() {
      final was = first;
      first = false;
      return was;
    }

    final rows = <WidgetBuilder>[
      (_) => TvInset(
        bottom: 14,
        child: SizedBox(
          height: 48,
          child: Row(
            children: [
              TvText.title(t('Home')),
              const SizedBox(width: 28),
              TvModes(
                here: BreezeRoute.home,
                onSelect: TvShellScope.of(context).setMode,
              ),
              if (ui.cloudUser != null) ...[
                const Spacer(),
                BreezeProfileAvatar(
                  key: const ValueKey('tv-home-avatar'),
                  avatarPath: ui.profileAvatarPath,
                  avatarUrl: ui.cloudAvatarUrl,
                  displayName: ui.displayProfileName,
                  size: 44,
                  palette: ui.palette,
                  loadNetworkImage: net,
                ),
              ],
            ],
          ),
        ),
      ),
      if (track != null) (_) => _Playing(track: track, loadNetworkImage: net),
      if (sections.isEmpty && known.isEmpty && recent.isEmpty)
        (_) => TvStatus(
          loading: ui.homeLoading,
          error: ui.homeError,
          empty: t('Search for a song to begin. What you play appears here.'),
          onRetry: () => unawaited(ui.refreshHome()),
        ),
    ];
    void tracks(String title, List<Track> list) {
      if (list.isEmpty) return;
      final e = entry();
      rows.add((_) => tvTracks(ui, title, list, net, entry: e, alone: true));
    }

    tracks(t('Recently played'), recent);
    if (sections.isEmpty) tracks(t('For you'), known.take(24).toList());
    for (final (i, s) in sections.indexed) {
      if (s.tracks.isNotEmpty) {
        tracks(s.title, s.tracks);
      } else if (s.entities.isNotEmpty) {
        rows.add((_) => tvEntities(ui, s.title, s.entities, net));
      }
      if (i == 0 && ui.releases.isNotEmpty) {
        rows.add((_) => tvEntities(ui, t('Release Radar'), ui.releases, net));
      }
    }
    tracks(t('Liked songs'), liked.take(24).toList());
    if (ui.genres.isNotEmpty) {
      rows.add(
        (_) => TvShelf(
          title: t('Moods & genres'),
          height: TvTopic.height,
          count: ui.genres.length,
          card: (_, i) => TvTopic(
            key: ValueKey('tv-genre-${ui.genres[i].title}'),
            title: genreName(ui.genres[i].title),
            art: genreArt(ui.genres[i].title),
            color: topicColor(ui.genres[i], i),
            onSelect: () => ui.openEntity(ui.genres[i]),
          ),
        ),
      );
    }
    return TvPageList(
      key: const ValueKey('tv-home'),
      id: 'home',
      count: rows.length,
      builder: (context, i) => rows[i](context),
    );
  }
}

/// The song that is playing, one press away from Now Playing.
class _Playing extends StatelessWidget {
  final Track track;
  final bool loadNetworkImage;
  const _Playing({required this.track, required this.loadNetworkImage});

  @override
  Widget build(BuildContext context) {
    final ui = BreezeScope.of(context), palette = ui.palette;
    return TvInset(
      bottom: 22,
      child: TvFocusable(
        key: const ValueKey('tv-home-playing'),
        tag: tvEntry,
        radius: 24,
        scale: 1.015,
        label: '${t('Now Playing')}, ${track.title}, ${track.artist}',
        onSelect: ui.openBigPlayer,
        onMenu: () => ui.openContextMenu(track),
        builder: (context, focused) => ExcludeSemantics(
          child: Container(
            height: 156,
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: palette.ink.withValues(alpha: 0.08),
              borderRadius: BorderRadius.circular(24),
            ),
            child: Row(
              children: [
                BreezeArtworkBox(
                  track: track,
                  size: 124,
                  borderRadius: 16,
                  decodeHeight: TvEntityArt.decode,
                  loadNetworkImage: loadNetworkImage,
                ),
                const SizedBox(width: 24),
                Expanded(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      TvText(
                        ui.isPlaying
                            ? t('Now Playing')
                            : t('Continue listening'),
                        size: 14.5,
                        color: palette.accent,
                      ),
                      const SizedBox(height: 4),
                      TvText(track.title, size: 26, weight: FontWeight.w800),
                      TvText.small(track.artist, size: 17),
                    ],
                  ),
                ),
                Container(
                  width: 58,
                  height: 58,
                  margin: const EdgeInsets.only(right: 10),
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: palette.accent,
                  ),
                  child: Icon(
                    Icons.open_in_full_rounded,
                    size: 26,
                    color: palette.accentInk,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// An album, artist, playlist or genre.
class TvDetail extends StatelessWidget {
  final bool loadNetworkImage;
  const TvDetail({super.key, required this.loadNetworkImage});

  @override
  Widget build(BuildContext context) {
    final ui = BreezeScope.of(context), view = ui.detail;
    if (view == null) return const SizedBox.shrink();
    final page = view.page, entity = view.entity, net = loadNetworkImage;
    var title = entity.title, subtitle = entity.subtitle;
    var thumbnail = entity.thumbnail, tracks = const <Track>[];
    var numbered = false, save = false;
    if (entity.kind == EntityKind.genre) title = genreName(title);
    final anime = entity.id == animeGenre.id;
    CatalogEntity? artist;
    Iterable<CatalogSection> sections = const [];
    switch (page) {
      case AlbumPage():
        title = page.title;
        subtitle = [
          page.artist,
          page.subtitle,
        ].where((s) => s.isNotEmpty).join(' · ');
        thumbnail = page.thumbnail;
        tracks = page.tracks;
        sections = page.related;
        numbered = save = true;
        if (page.artistId.isNotEmpty) {
          artist = CatalogEntity(
            page.artistId,
            page.artist,
            kind: EntityKind.artist,
          );
        }
      case ArtistPage():
        title = page.name;
        subtitle = page.description;
        thumbnail = page.thumbnail;
        tracks = page.topSongs;
        sections = page.sections;
      case PlaylistPage():
        title = page.title;
        subtitle = [
          page.subtitle,
          countLabel(page.tracks.length, '{count} song', '{count} songs'),
        ].where((s) => s.isNotEmpty).join(' · ');
        thumbnail = page.thumbnail;
        tracks = page.tracks;
        save = true;
      case List<CatalogSection>():
        sections = page;
    }
    final head = <WidgetBuilder>[
      (_) => TvDetailHeader(
        art: anime
            ? SizedBox.square(
                dimension: 176,
                child: GenreCard(
                  title: '',
                  art: 'anime',
                  color: Color(0xFF000000 | entity.color),
                ),
              )
            : TvEntityArt(
                entity: CatalogEntity(
                  entity.id,
                  title,
                  thumbnail: thumbnail.isEmpty ? entity.thumbnail : thumbnail,
                  kind: entity.kind,
                ),
                size: 176,
                loadNetworkImage: net,
              ),
        title: title,
        subtitle: subtitle,
        tracks: anime
            ? [for (final section in sections) ...section.tracks]
            : tracks,
        more: [
          if (artist case final a?)
            TvButton(
              key: const ValueKey('tv-detail-artist'),
              label: a.title,
              icon: Icons.person_rounded,
              onSelect: () => ui.openEntity(a),
            ),
          if (page is ArtistPage &&
              Library.canFollow(page.id) &&
              title.isNotEmpty)
            TvButton(
              key: const ValueKey('tv-detail-follow'),
              tag: tracks.isEmpty ? tvEntry : '',
              label: ui.library.follows(page.id)
                  ? t('Following')
                  : t('Follow'),
              icon: ui.library.follows(page.id)
                  ? Icons.check_rounded
                  : Icons.person_add_alt_1_rounded,
              onSelect: () => ui.toggleFollow(page.id, title),
            ),
          if (save && tracks.isNotEmpty)
            TvButton(
              key: const ValueKey('tv-detail-save'),
              label: view.entity.kind == EntityKind.album
                  ? t('Save album')
                  : t('Save playlist'),
              icon: Icons.library_add_rounded,
              onSelect: () => ui.savePlaylistCopy(title, tracks),
            ),
        ],
      ),
      if (view.loading || view.error != null)
        (_) => TvStatus(
          loading: view.loading,
          error: view.error,
          onRetry: () {
            ui
              ..closeDetail()
              ..openEntity(entity);
          },
        ),
    ];
    final tail = tvSections(ui, sections, loadNetworkImage: net);
    return TvPageList(
      key: ValueKey('tv-detail-${ui.detailDepth}-${entity.id}'),
      id: 'detail-${ui.detailDepth}-${entity.id}',
      count: head.length + tracks.length + tail.length,
      builder: (context, i) {
        if (i < head.length) return head[i](context);
        i -= head.length;
        if (i < tracks.length) {
          return TvInset(
            bottom: i == tracks.length - 1 ? 24 : 0,
            child: TvSong(
              key: ValueKey('tv-song-${tracks[i].id}-$i'),
              track: tracks[i],
              among: tracks,
              number: numbered ? i + 1 : null,
              loadNetworkImage: net,
            ),
          );
        }
        return tail[i - tracks.length](context);
      },
    );
  }
}

/// A large cover beside a title and Play.
class TvDetailHeader extends StatelessWidget {
  final Widget art;
  final String title, subtitle;
  final List<Track> tracks;
  final List<Widget> more;
  const TvDetailHeader({
    super.key,
    required this.art,
    required this.title,
    this.subtitle = '',
    this.tracks = const [],
    this.more = const [],
  });

  @override
  Widget build(BuildContext context) {
    final ui = BreezeScope.of(context);
    return TvInset(
      bottom: 22,
      child: Row(
        children: [
          art,
          const SizedBox(width: 28),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                TvText(
                  title,
                  key: const ValueKey('tv-detail-title'),
                  size: 32,
                  weight: FontWeight.w800,
                  lines: 2,
                ),
                if (subtitle.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  TvText.small(subtitle, size: 15.5, lines: 2),
                ],
                const SizedBox(height: 16),
                Wrap(
                  spacing: 12,
                  runSpacing: 12,
                  children: [
                    if (tracks.isNotEmpty) ...[
                      TvButton(
                        key: const ValueKey('tv-detail-play'),
                        tag: tvEntry,
                        label: t('Play'),
                        icon: Icons.play_arrow_rounded,
                        filled: true,
                        onSelect: () => unawaited(
                          ui.playTrack(tracks.first, contextTracks: tracks),
                        ),
                      ),
                      TvButton(
                        key: const ValueKey('tv-detail-shuffle'),
                        label: t('Shuffle'),
                        icon: Icons.shuffle_rounded,
                        onSelect: () {
                          final mixed = [...tracks]..shuffle();
                          unawaited(
                            ui.playTrack(mixed.first, contextTracks: mixed),
                          );
                        },
                      ),
                    ],
                    ...more,
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
