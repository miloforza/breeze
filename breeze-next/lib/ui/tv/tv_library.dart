import 'package:flutter/material.dart';
import '../../src/json.dart';
import '../../src/models.dart';
import '../../src/replay.dart';
import '../components/artwork_box.dart';
import '../i18n/i18n.dart';
import '../screens/replay_screen.dart' show listeningTime;
import '../shells/tv_shell.dart';
import '../state/breeze_scope.dart';
import '../state/ui_controller.dart';
import 'tv_browse.dart';
import 'tv_focus.dart';
import 'tv_widgets.dart';

/// Playlists, liked songs, artists and albums, side by side as tabs.
class TvLibrary extends StatefulWidget {
  final bool loadNetworkImage;
  const TvLibrary({super.key, required this.loadNetworkImage});

  @override
  State<TvLibrary> createState() => _TvLibraryState();
}

class _TvLibraryState extends State<TvLibrary> {
  /// The artist or album whose saved songs are shown.
  (String, List<Track>)? _group;
  BreezeTvShellState? _shell;

  static const _columns = 4;

  static const _tabs = [
    (LibrarySubView.playlists, 'Playlists'),
    (LibrarySubView.liked, 'Liked songs'),
    (LibrarySubView.songs, 'Songs'),
    (LibrarySubView.albums, 'Albums'),
    (LibrarySubView.artists, 'Artists'),
    (LibrarySubView.downloaded, 'Available offline'),
  ];

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _shell = TvShellScope.of(context)
      ..pageBack[BreezeRoute.library] = () {
        final ui = BreezeScope.of(context);
        if (_group != null) {
          setState(() => _group = null);
          return true;
        }
        if (ui.librarySubView != LibrarySubView.playlist) return false;
        ui.setLibrarySubView(LibrarySubView.playlists);
        return true;
      };
  }

  @override
  void dispose() {
    _shell?.pageBack.remove(BreezeRoute.library);
    super.dispose();
  }

  /// Saved songs by album or artist, in alphabetical order.
  Map<String, List<Track>> _groups(List<Track> tracks, {required bool albums}) {
    final out = <String, List<Track>>{};
    for (final track in tracks) {
      final name = albums
          ? '${object(track.catalog?['album'])['title'] ?? ''}'.trim()
          : track.artist.trim();
      if (name.isEmpty) continue;
      (out[name] ??= []).add(track);
    }
    final names = out.keys.toList()
      ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
    return {for (final n in names) n: out[n]!};
  }

  List<WidgetBuilder> _grid(List<Widget> cards) => [
    for (var i = 0; i < cards.length; i += _columns)
      (_) => Padding(
        padding: const EdgeInsets.only(left: Tv.ring, bottom: 22),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final card in cards.skip(i).take(_columns)) ...[
              card,
              const SizedBox(width: 24),
            ],
          ],
        ),
      ),
  ];

  @override
  Widget build(BuildContext context) {
    final ui = BreezeScope.of(context), net = widget.loadNetworkImage;
    final sub = ui.librarySubView, group = _group;
    final opened = sub == LibrarySubView.playlist ? ui.openedPlaylist : null;
    if (opened != null || group != null) {
      final tracks = opened == null ? group!.$2 : ui.sortSongs(opened.tracks);
      return _songs(
        ui,
        id: opened?.id ?? group!.$1,
        head: [
          (_) => TvDetailHeader(
            art: BreezeArtworkBox(
              track: tracks.firstOrNull,
              size: 176,
              decodeHeight: TvEntityArt.decode,
              loadNetworkImage: net,
            ),
            title: opened?.name ?? group!.$1,
            subtitle: countLabel(
              tracks.length,
              '{count} song',
              '{count} songs',
            ),
            tracks: tracks,
          ),
          if (opened != null && tracks.length > 1)
            (_) => TvInset(
              bottom: 10,
              child: Align(
                alignment: Alignment.centerLeft,
                child: TvButton(
                  key: const ValueKey('tv-songs-sort'),
                  icon: Icons.sort_rounded,
                  label: t(switch (ui.songSort) {
                    SongSort.custom => 'Custom order',
                    SongSort.title => 'Title A–Z',
                    SongSort.artist => 'Artist A–Z',
                  }),
                  onSelect: () => ui.setSongSort(
                    SongSort.values[(ui.songSort.index + 1) %
                        SongSort.values.length],
                  ),
                ),
              ),
            ),
        ],
        tracks: tracks,
        playlistId: opened?.id,
      );
    }
    final here = _tabs.any((tab) => tab.$1 == sub)
        ? sub
        : LibrarySubView.playlists;
    final head = <WidgetBuilder>[
      (_) => TvInset(bottom: 12, child: TvText.title(t('Library'))),
      (_) => Padding(
        padding: const EdgeInsets.only(bottom: 14),
        child: SizedBox(
          height: 60,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.fromLTRB(Tv.ring, 8, Tv.side, 8),
            itemCount: _tabs.length,
            separatorBuilder: (_, _) => const SizedBox(width: 12),
            itemBuilder: (_, i) => TvButton(
              key: ValueKey('tv-library-${_tabs[i].$1.name}'),
              tag: _tabs[i].$1 == here ? tvEntry : '',
              label: t(_tabs[i].$2),
              selected: _tabs[i].$1 == here,
              onSelect: () => ui.setLibrarySubView(_tabs[i].$1),
            ),
          ),
        ),
      ),
    ];
    Widget empty(String text) => TvStatus(empty: t(text));
    final saved = ui.savedTracks;
    final cards = switch (here) {
      LibrarySubView.playlists => [
        for (final p in ui.library.playlists)
          TvCard(
            key: ValueKey('tv-library-playlist-${p.id}'),
            art: (size) => BreezeArtworkBox(
              track: p.tracks.firstOrNull,
              size: size,
              borderRadius: 14,
              decodeHeight: TvEntityArt.decode,
              loadNetworkImage: net,
            ),
            title: p.name,
            subtitle: countLabel(
              p.tracks.length,
              '{count} song',
              '{count} songs',
            ),
            onSelect: () => ui.openPlaylist(p.id),
          ),
      ],
      LibrarySubView.albums || LibrarySubView.artists => [
        for (final MapEntry(key: name, value: tracks) in _groups(
          saved,
          albums: here == LibrarySubView.albums,
        ).entries)
          TvCard(
            key: ValueKey('tv-library-group-$name'),
            round: here == LibrarySubView.artists,
            art: (size) => BreezeArtworkBox(
              track: tracks.first,
              size: size,
              borderRadius: here == LibrarySubView.artists ? size / 2 : 14,
              decodeHeight: TvEntityArt.decode,
              loadNetworkImage: net,
            ),
            title: name,
            subtitle: here == LibrarySubView.albums
                ? tracks.first.artist
                : countLabel(tracks.length, '{count} song', '{count} songs'),
            onSelect: () => setState(() => _group = (name, tracks)),
          ),
      ],
      _ => null,
    };
    if (cards != null) {
      final rows = [
        ...head,
        if (cards.isEmpty)
          (_) => empty(
            here == LibrarySubView.playlists
                ? 'No playlists yet.'
                : 'Like songs, add them to playlists, or download them to build your Library.',
          ),
        ..._grid(cards),
      ];
      return TvPageList(
        key: const ValueKey('tv-library'),
        id: 'library-${here.name}',
        count: rows.length,
        builder: (context, i) => rows[i](context),
      );
    }
    final tracks = switch (here) {
      LibrarySubView.liked => ui.likedTracks,
      LibrarySubView.downloaded => ui.offlineTracks,
      _ => saved,
    };
    return _songs(
      ui,
      id: here.name,
      head: [
        ...head,
        if (tracks.isEmpty)
          (_) => empty(
            here == LibrarySubView.downloaded
                ? 'Nothing is saved on this TV.'
                : 'Like songs, add them to playlists, or download them to build your Library.',
          ),
      ],
      tracks: tracks,
    );
  }

  Widget _songs(
    BreezeUiController ui, {
    required String id,
    required List<WidgetBuilder> head,
    required List<Track> tracks,
    String? playlistId,
  }) => TvPageList(
    key: const ValueKey('tv-library'),
    id: 'library-$id',
    count: head.length + tracks.length,
    builder: (context, i) {
      if (i < head.length) return head[i](context);
      final track = tracks[i - head.length];
      return TvInset(
        child: TvSong(
          key: ValueKey('tv-song-${track.id}'),
          track: track,
          among: tracks,
          loadNetworkImage: widget.loadNetworkImage,
          onMenu: () => ui.openContextMenu(track, playlistId: playlistId),
        ),
      );
    },
  );
}

/// What was listened to on this television.
class TvReplay extends StatefulWidget {
  final bool loadNetworkImage;
  const TvReplay({super.key, required this.loadNetworkImage});

  @override
  State<TvReplay> createState() => _TvReplayState();
}

class _TvReplayState extends State<TvReplay> {
  ReplayRange _range = ReplayRange.month;

  @override
  Widget build(BuildContext context) {
    final ui = BreezeScope.of(context), net = widget.loadNetworkImage;
    final replay = ui.replay(_range);
    final songs = [for (final s in replay.songs.take(25)) s.track];
    TvCard group(ReplayGroup g, {required bool round}) => TvCard(
      key: ValueKey('tv-replay-${round ? 'artist' : 'album'}-${g.name}'),
      round: round,
      art: (size) => BreezeArtworkBox(
        track: g.track,
        size: size,
        borderRadius: round ? size / 2 : 14,
        decodeHeight: TvEntityArt.decode,
        loadNetworkImage: net,
      ),
      title: g.name,
      subtitle: listeningTime(g.seconds),
      onSelect: () =>
          round ? ui.openTrackArtist(g.track) : ui.openTrackAlbum(g.track),
    );
    final rows = <WidgetBuilder>[
      (_) => TvInset(bottom: 12, child: TvText.title(t('Replay'))),
      (_) => TvInset(
        bottom: 20,
        child: Wrap(
          spacing: 12,
          runSpacing: 10,
          children: [
            for (final (range, label) in const [
              (ReplayRange.week, 'This Week'),
              (ReplayRange.month, 'This Month'),
              (ReplayRange.year, 'This Year'),
              (ReplayRange.all, 'All Time'),
            ])
              TvButton(
                key: ValueKey('tv-replay-${range.name}'),
                tag: range == _range ? tvEntry : '',
                label: t(label),
                selected: range == _range,
                onSelect: () => setState(() => _range = range),
              ),
          ],
        ),
      ),
      if (replay.isEmpty)
        (_) => TvStatus(
          empty: t(
            'Nothing here yet. Breeze starts counting when you listen, and only on this device.',
          ),
        )
      else ...[
        (_) => TvInset(
          bottom: 22,
          child: Row(
            children: [
              TvText(
                listeningTime(replay.seconds),
                key: const ValueKey('tv-replay-time'),
                size: 44,
                weight: FontWeight.w800,
                color: ui.palette.accent,
              ),
              const SizedBox(width: 22),
              TvText.small(
                countLabel(replay.plays, '{count} play', '{count} plays'),
                size: 18,
              ),
            ],
          ),
        ),
        if (replay.artists.isNotEmpty)
          (_) => TvShelf(
            title: t('Top Artists'),
            count: replay.artists.length.clamp(0, 12),
            card: (_, i) => group(replay.artists[i], round: true),
          ),
        if (replay.albums.isNotEmpty)
          (_) => TvShelf(
            title: t('Top Albums'),
            count: replay.albums.length.clamp(0, 12),
            card: (_, i) => group(replay.albums[i], round: false),
          ),
        (_) => TvInset(bottom: 6, child: TvText.heading(t('Top Songs'))),
      ],
    ];
    return TvPageList(
      key: const ValueKey('tv-replay'),
      id: 'replay-${_range.name}',
      count: rows.length + songs.length,
      builder: (context, i) => i < rows.length
          ? rows[i](context)
          : TvInset(
              child: TvSong(
                key: ValueKey('tv-song-${songs[i - rows.length].id}'),
                track: songs[i - rows.length],
                among: songs,
                number: i - rows.length + 1,
                note: listeningTime(replay.songs[i - rows.length].seconds),
                loadNetworkImage: net,
              ),
            ),
    );
  }
}
