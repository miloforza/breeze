import 'dart:async';
import 'package:flutter/material.dart';
import '../../src/models.dart';
import '../../src/playlist_folders.dart';
import '../components/playlist_menu.dart';
import '../components/context_menu.dart';
import '../components/artwork_box.dart';
import '../components/editorial_cover.dart';
import '../components/swipe_actions.dart';
import '../i18n/i18n.dart';
import '../state/breeze_scope.dart';
import '../state/ui_controller.dart';
import '../theme/ambient_tint.dart';
import '../theme/breeze_brand.dart';
import '../theme/tokens.dart';
import '../components/glass_menu.dart';
import 'offline_screen.dart';

/// Upgraded Apple Music-inspired Library screen:
/// - Hairline category rows (`Playlists`, `Artists`, `Albums`, `Songs`, `Downloaded`),
///   or cards with their counts in a wide window.
/// - `Recently Added` editorial cover grid.
/// - Cover-first Albums grid and circular-avatar Artists list with A–Z jump rail.
class BreezeLibraryScreen extends StatefulWidget {
  final bool wide;
  final double bottomInset;
  final bool loadNetworkImage;

  const BreezeLibraryScreen({
    super.key,
    required this.wide,
    required this.bottomInset,
    this.loadNetworkImage = true,
  });

  @override
  State<BreezeLibraryScreen> createState() => _BreezeLibraryScreenState();
}

class _BreezeLibraryScreenState extends State<BreezeLibraryScreen> {
  String? _selectedLetter;

  @override
  Widget build(BuildContext context) {
    final ui = BreezeScope.of(context);
    final palette = ui.palette;
    final sub = ui.librarySubView;
    final tracks = ui.savedTracks;

    if (sub == LibrarySubView.artists) {
      return _buildArtistsView(context, ui, palette, tracks);
    }
    if (sub == LibrarySubView.albums) {
      return _buildAlbumsView(context, ui, palette, tracks);
    }
    if (sub == LibrarySubView.playlists) {
      return _buildPlaylistsView(context, ui, palette);
    }
    if (sub == LibrarySubView.downloaded) {
      return BreezeOfflineScreen(
        wide: widget.wide,
        bottomInset: widget.bottomInset,
        loadNetworkImage: widget.loadNetworkImage,
        header: _buildSubHeader(context, ui, palette, 'Available offline'),
      );
    }
    final playlist = ui.openedPlaylist;
    if (sub == LibrarySubView.playlist && playlist != null) {
      return _buildSongsView(
        context,
        ui,
        palette,
        playlist.name,
        playlist.tracks,
        playlist: playlist,
      );
    }
    if (sub == LibrarySubView.songs || sub == LibrarySubView.liked) {
      final liked = sub == LibrarySubView.liked;
      return _buildSongsView(
        context,
        ui,
        palette,
        liked ? 'Liked songs' : 'Songs',
        liked ? ui.likedTracks : tracks,
      );
    }

    final artists = {for (final t in tracks) t.artist};
    // Each count is that of the page it opens. Replay has nothing to count.
    final categories = <(String, IconData, String, int?, VoidCallback)>[
      for (final (view, icon, label, count) in [
        (
          LibrarySubView.playlists,
          Icons.playlist_play_rounded,
          t('Playlists'),
          ui.library.playlists.length,
        ),
        (
          LibrarySubView.liked,
          Icons.favorite_border_rounded,
          t('Liked songs'),
          ui.likedTracks.length,
        ),
        (
          LibrarySubView.downloaded,
          Icons.download_done_rounded,
          t('Available offline'),
          ui.offlineTracks.length,
        ),
        (
          LibrarySubView.artists,
          Icons.mic_none_rounded,
          t('Artists'),
          artists.length,
        ),
        (
          LibrarySubView.albums,
          Icons.album_outlined,
          t('Albums'),
          tracks.length,
        ),
        (
          LibrarySubView.songs,
          Icons.music_note_rounded,
          t('Songs'),
          tracks.length,
        ),
      ])
        (
          'library-cat-${view.name}',
          icon,
          label,
          count,
          () => ui.setLibrarySubView(view),
        ),
      for (final (route, icon, label, count) in [
        (BreezeRoute.replay, Icons.auto_awesome_rounded, t('Replay'), null),
        (
          BreezeRoute.releases,
          Icons.new_releases_outlined,
          t('Release Radar'),
          // Empty also while it has not looked yet.
          ui.releases.isEmpty ? null : ui.releases.length,
        ),
      ])
        (
          'library-open-${route.name}',
          icon,
          label,
          count,
          () => ui.setRoute(route),
        ),
    ];

    return ListView(
      key: const ValueKey('library-overview'),
      padding: EdgeInsets.fromLTRB(
        widget.wide ? 28 : 16,
        widget.wide ? 20 : 12,
        widget.wide ? 28 : 16,
        widget.bottomInset + 24,
      ),
      children: [
        Text(t('Library'), style: Theme.of(context).textTheme.headlineMedium),
        const SizedBox(height: 12),
        if (widget.wide)
          GridView.builder(
            key: const ValueKey('library-categories-grid'),
            padding: EdgeInsets.zero,
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            itemCount: categories.length,
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 2,
              mainAxisSpacing: 8,
              crossAxisSpacing: 10,
              mainAxisExtent: 48,
            ),
            itemBuilder: (context, i) => _categoryCard(palette, categories[i]),
          )
        else
          for (final (id, icon, label, _, onTap) in categories) ...[
            _category(palette, ValueKey(id), icon, label, onTap),
            Divider(color: palette.hairline, height: 1),
          ],
        const SizedBox(height: 22),
        Text(
          t('Recently Added'),
          style: TextStyle(
            color: palette.ink,
            fontSize: 19,
            fontWeight: FontWeight.w800,
            letterSpacing: -0.4,
          ),
        ),
        const SizedBox(height: 12),
        if (tracks.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 18),
            child: Text(
              t('Like songs, add them to playlists, or download them to build your Library.'),
              style: TextStyle(color: palette.inkMuted, fontSize: 13.5),
            ),
          )
        else
          _coverGrid(tracks, key: const ValueKey('library-recently-added-grid')),
      ],
    );
  }

  Widget _coverGrid(List<Track> tracks, {Key? key}) => LayoutBuilder(
    builder: (context, box) => GridView.builder(
      key: key,
      padding: EdgeInsets.zero,
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      itemCount: tracks.length,
      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
        // Narrower than 156, a cover leaves too little room for its two lines.
        crossAxisCount: widget.wide
            ? ((box.maxWidth + 14) / (156 + 14)).floor().clamp(2, 4)
            : 2,
        mainAxisSpacing: 16,
        crossAxisSpacing: 14,
        childAspectRatio: 0.78,
      ),
      itemBuilder: (context, i) => EditorialCoverCard(
        track: tracks[i],
        contextTracks: tracks,
        desktopHover: widget.wide,
        loadNetworkImage: widget.loadNetworkImage,
      ),
    ),
  );

  Widget _category(
    BreezePalette palette,
    Key key,
    IconData icon,
    String label,
    VoidCallback onTap,
  ) => InkWell(
    key: key,
    onTap: onTap,
    child: Padding(
      padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 4),
      child: Row(
        children: [
          Icon(icon, size: 22, color: palette.accent),
          const SizedBox(width: 14),
          Expanded(
            child: Text(
              label,
              style: TextStyle(
                color: palette.ink,
                fontSize: 16,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
          Icon(Icons.chevron_right_rounded, size: 20, color: palette.inkMuted),
        ],
      ),
    ),
  );

  Widget _categoryCard(
    BreezePalette palette,
    (String, IconData, String, int?, VoidCallback) category,
  ) {
    final (id, icon, label, count, onTap) = category;
    return Material(
      color: palette.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: palette.hairline),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        key: ValueKey(id),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14),
          child: Row(
            children: [
              Icon(icon, size: 20, color: palette.accent),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: palette.ink,
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              if (count == null)
                Icon(
                  Icons.chevron_right_rounded,
                  size: 18,
                  color: palette.inkMuted,
                )
              else
                Text(
                  '$count',
                  key: ValueKey('$id-count'),
                  style: TextStyle(
                    color: palette.inkMuted,
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildSubHeader(
    BuildContext context,
    BreezeUiController ui,
    BreezePalette palette,
    String title,
  ) {
    return Row(
      children: [
        IconButton(
          key: const ValueKey('library-sub-back'),
          onPressed: () {
            _selectedLetter = null;
            ui.handleBack();
          },
          icon: Icon(Icons.arrow_back_ios_new_rounded, color: palette.ink),
          tooltip: t('Back to Library'),
        ),
        Expanded(
          child: Text(
            t(title),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.headlineMedium,
          ),
        ),
      ],
    );
  }

  Widget _buildAlbumsView(
    BuildContext context,
    BreezeUiController ui,
    BreezePalette palette,
    List<Track> tracks,
  ) {
    return ListView(
      key: const ValueKey('library-albums-view'),
      padding: EdgeInsets.fromLTRB(
        widget.wide ? 28 : 16,
        widget.wide ? 16 : 8,
        widget.wide ? 28 : 16,
        widget.bottomInset + 24,
      ),
      children: [
        _buildSubHeader(context, ui, palette, 'Albums'),
        const SizedBox(height: 12),
        _coverGrid(tracks),
      ],
    );
  }

  Widget _buildArtistsView(
    BuildContext context,
    BreezeUiController ui,
    BreezePalette palette,
    List<Track> tracks,
  ) {
    final artistMap = <String, Track>{};
    final unknownArtist = t('Unknown Artist');
    for (final t in tracks) {
      final name = t.artist.isEmpty ? unknownArtist : t.artist;
      artistMap.putIfAbsent(name, () => t);
    }
    final artists = artistMap.keys.toList()
      ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
    final filtered = _selectedLetter == null
        ? artists
        : artists
              .where(
                (a) => a.toUpperCase().startsWith(_selectedLetter!),
              )
              .toList();
    final letters = [
      for (var c = 65; c <= 90; c++) String.fromCharCode(c),
    ];

    return Row(
      key: const ValueKey('library-artists-view'),
      children: [
        Expanded(
          child: ListView(
            padding: EdgeInsets.fromLTRB(
              widget.wide ? 28 : 16,
              widget.wide ? 16 : 8,
              8,
              widget.bottomInset + 24,
            ),
            children: [
              _buildSubHeader(context, ui, palette, 'Artists'),
              if (_selectedLetter != null)
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton(
                    onPressed: () => setState(() => _selectedLetter = null),
                    child: Text(
                      t('Showing "{letter}" · Clear', {
                        'letter': _selectedLetter,
                      }),
                    ),
                  ),
                ),
              const SizedBox(height: 8),
              for (final name in filtered) ...[
                InkWell(
                  onTap: () {
                    final sample = artistMap[name]!;
                    unawaited(ui.playTrack(sample, contextTracks: tracks));
                  },
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 10),
                    child: Row(
                      children: [
                        _ArtistAvatar(name: name),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Text(
                            name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: palette.ink,
                              fontSize: 15,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ),
                        Icon(
                          Icons.chevron_right_rounded,
                          size: 18,
                          color: palette.inkMuted,
                        ),
                      ],
                    ),
                  ),
                ),
                Divider(color: palette.hairline, height: 1),
              ],
            ],
          ),
        ),
        // A–Z quick-jump rail
        Container(
          key: const ValueKey('artists-az-rail'),
          width: 24,
          padding: EdgeInsets.only(bottom: widget.bottomInset + 16, top: 48),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final letter in letters)
                  GestureDetector(
                    key: ValueKey('az-$letter'),
                    onTap: () => setState(
                      () => _selectedLetter = _selectedLetter == letter
                          ? null
                          : letter,
                    ),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 1.5),
                      child: Text(
                        letter,
                        style: TextStyle(
                          color: _selectedLetter == letter
                              ? palette.accent
                              : palette.inkMuted,
                          fontSize: 11,
                          fontWeight: _selectedLetter == letter
                              ? FontWeight.w800
                              : FontWeight.w600,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildPlaylistsView(
    BuildContext context,
    BreezeUiController ui,
    BreezePalette palette,
  ) {
    final playlists = ui.library.playlists;
    return ListView(
      key: const ValueKey('library-playlists-view'),
      padding: EdgeInsets.fromLTRB(
        widget.wide ? 28 : 16,
        widget.wide ? 16 : 8,
        widget.wide ? 28 : 16,
        widget.bottomInset + 24,
      ),
      children: [
        _buildSubHeader(context, ui, palette, 'Playlists'),
        const SizedBox(height: 12),
        for (final (view, icon, label, count) in [
          (
            LibrarySubView.liked,
            Icons.favorite_rounded,
            t('Liked songs'),
            ui.likedTracks.length,
          ),
          (
            LibrarySubView.downloaded,
            Icons.download_done_rounded,
            t('Available offline'),
            ui.offlineTracks.length,
          ),
        ]) ...[
          ListTile(
            key: ValueKey('playlist-${view.name}'),
            contentPadding: EdgeInsets.zero,
            leading: Icon(icon, color: palette.accent),
            title: Text(label, style: TextStyle(color: palette.ink)),
            subtitle: Text(
              t('{count} tracks', {'count': count}),
              style: TextStyle(color: palette.inkMuted, fontSize: 12),
            ),
            trailing: Icon(Icons.chevron_right_rounded, color: palette.inkMuted),
            onTap: () => ui.setLibrarySubView(view),
          ),
          Divider(color: palette.hairline, height: 1),
        ],
        if (playlists.isEmpty)
          Text(
            t('No playlists yet.'),
            style: TextStyle(color: palette.inkMuted, fontSize: 14),
          )
        else
          for (final f in ui.folders.folders) ...[
            _folderRow(ui, palette, f),
            Divider(color: palette.hairline, height: 1),
            if (f.open)
              for (final p in ui.folders.inside(f, playlists)) ...[
                _playlistRow(ui, palette, p, indent: 26),
                Divider(color: palette.hairline, height: 1),
              ],
          ],
        for (final p in ui.folders.loose(playlists)) ...[
          _playlistRow(ui, palette, p),
          Divider(color: palette.hairline, height: 1),
        ],
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          children: [
            TextButton.icon(
              key: const ValueKey('playlist-new'),
              onPressed: () => ui.openSheet(BreezeSheetType.newPlaylist),
              icon: const Icon(Icons.add_rounded, size: 19),
              label: Text(t('New playlist')),
            ),
            TextButton.icon(
              key: const ValueKey('folder-new'),
              onPressed: ui.openFolderSheet,
              icon: const Icon(Icons.create_new_folder_outlined, size: 19),
              label: Text(t('New folder')),
            ),
          ],
        ),
      ],
    );
  }

  Widget _folderRow(
    BreezeUiController ui,
    BreezePalette palette,
    PlaylistFolder f,
  ) => ListTile(
    key: ValueKey('folder-${f.id}'),
    contentPadding: EdgeInsets.zero,
    leading: Icon(
      f.open ? Icons.folder_open_rounded : Icons.folder_rounded,
      color: palette.accent,
    ),
    title: Text(
      f.name,
      style: TextStyle(color: palette.ink, fontWeight: FontWeight.w700),
    ),
    subtitle: Text(
      countLabel(
        ui.folders.inside(f, ui.library.playlists).length,
        '{count} playlist',
        '{count} playlists',
      ),
      style: TextStyle(color: palette.inkMuted, fontSize: 12),
    ),
    trailing: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        IconButton(
          key: ValueKey('folder-edit-${f.id}'),
          onPressed: () => ui.openFolderSheet(folder: f.id),
          icon: Icon(Icons.edit_outlined, size: 19, color: palette.inkMuted),
          tooltip: t('Edit folder'),
        ),
        Icon(
          f.open ? Icons.expand_less_rounded : Icons.expand_more_rounded,
          color: palette.inkMuted,
        ),
      ],
    ),
    onTap: () => ui.setFolders(ui.folders.toggle(f.id)),
    onLongPress: () => ui.openFolderSheet(folder: f.id),
  );

  Widget _playlistRow(
    BreezeUiController ui,
    BreezePalette palette,
    Playlist p, {
    double indent = 0,
  }) => GestureDetector(
    onSecondaryTapUp: (d) =>
        unawaited(showPlaylistMenu(context, ui, p, d.globalPosition)),
    child: ListTile(
    key: ValueKey('playlist-row-${p.id}'),
    contentPadding: EdgeInsets.only(left: indent),
    leading: Icon(Icons.playlist_play_rounded, color: palette.accent),
    title: Text(p.name, style: TextStyle(color: palette.ink)),
    subtitle: Text(
      t('{count} tracks', {'count': p.tracks.length}),
      style: TextStyle(color: palette.inkMuted, fontSize: 12),
    ),
    trailing: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        IconButton(
          key: ValueKey('playlist-folder-${p.id}'),
          onPressed: () => ui.openFolderSheet(playlist: p.id),
          icon: Icon(
            Icons.drive_file_move_outline,
            size: 20,
            color: palette.inkMuted,
          ),
          tooltip: t('Move to folder'),
        ),
        Icon(Icons.chevron_right_rounded, color: palette.inkMuted),
      ],
    ),
    onTap: () => ui.openPlaylist(p.id),
    onLongPress: () => unawaited(
      showPlaylistMenu(context, ui, p, ui.lastPress ?? Offset.zero),
    ),
    ),
  );

  Widget _buildSongsView(
    BuildContext context,
    BreezeUiController ui,
    BreezePalette palette,
    String title,
    List<Track> unsorted, {
    Playlist? playlist,
  }) {
    final tracks = ui.sortSongs(unsorted);
    return ListView(
      key: ValueKey('library-songs-$title'),
      padding: EdgeInsets.fromLTRB(
        widget.wide ? 28 : 16,
        widget.wide ? 16 : 8,
        widget.wide ? 28 : 16,
        widget.bottomInset + 24,
      ),
      children: [
        _buildSubHeader(context, ui, palette, title),
        const SizedBox(height: 12),
        if (tracks.isNotEmpty || playlist != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                if (tracks.isNotEmpty) ...[
                  FilledButton.icon(
                    key: const ValueKey('songs-play'),
                    onPressed: () => unawaited(
                      ui.playTrack(tracks.first, contextTracks: tracks),
                    ),
                    icon: const Icon(Icons.play_arrow_rounded),
                    label: Text(t('Play')),
                  ),
                  OutlinedButton.icon(
                    key: const ValueKey('songs-download-all'),
                    onPressed: () => ui.downloadAll(tracks),
                    icon: const Icon(Icons.download_rounded),
                    label: Text(t('Download')),
                  ),
                  if (tracks.length > 1)
                    BreezeGlassMenu<SongSort>(
                      key: const ValueKey('songs-sort'),
                      label: t('Sort tracks'),
                      options: [
                        for (final (value, name) in const [
                          (SongSort.custom, 'Custom order'),
                          (SongSort.title, 'Title A–Z'),
                          (SongSort.artist, 'Artist A–Z'),
                        ])
                          (value: value, label: t(name), id: 'sort-${value.name}'),
                      ],
                      selected: ui.songSort,
                      onSelected: ui.setSongSort,
                    ),
                ],
                if (playlist != null)
                  TextButton.icon(
                    key: const ValueKey('playlist-delete'),
                    onPressed: () => unawaited(
                      confirmDeletePlaylist(context, ui, playlist),
                    ),
                    icon: const Icon(Icons.delete_outline_rounded),
                    label: Text(t('Delete playlist')),
                  ),
              ],
            ),
          ),
        if (tracks.isEmpty)
          Text(
            t('No tracks here yet.'),
            style: TextStyle(color: palette.inkMuted, fontSize: 14),
          )
        else
          for (final t in tracks) ...[
            SwipeActions(track: t, child: SongMenuArea(track: t, playlistId: playlist?.id, child: ListTile(
              contentPadding: EdgeInsets.zero,
              leading: BreezeArtworkBox(
                track: t,
                size: 44,
                borderRadius: 8,
                loadNetworkImage: widget.loadNetworkImage,
                overlay: ui.currentTrack?.id == t.id
                    ? Center(
                        child: BreezeSoundwaveBadge(
                          playing: ui.isPlaying,
                          size: 22,
                        ),
                      )
                    : null,
              ),
              title: Text(
                t.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: palette.ink,
                  fontWeight: FontWeight.w600,
                ),
              ),
              subtitle: Text(
                t.artist,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: palette.inkMuted, fontSize: 12),
              ),
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (playlist != null)
                    IconButton(
                      key: ValueKey('playlist-remove-${t.id}'),
                      onPressed: () => ui.removeFromPlaylist(playlist.id, t.id),
                      icon: Icon(
                        Icons.remove_circle_outline_rounded,
                        color: palette.inkMuted,
                      ),
                      tooltip: translate('Remove from playlist'),
                    ),
                  IconButton(
                    onPressed: () => ui.openContextMenu(t, playlistId: playlist?.id),
                    icon: Icon(
                      Icons.more_horiz_rounded,
                      color: palette.inkMuted,
                    ),
                  ),
                ],
              ),
              onTap: () => unawaited(ui.playTrack(t, contextTracks: tracks)),
            ),)),
            Divider(color: palette.hairline, height: 1),
          ],
      ],
    );
  }
}

/// `t`, for places where a loop variable already has that name.
String translate(String key) => t(key);

class _ArtistAvatar extends StatelessWidget {
  final String name;

  const _ArtistAvatar({required this.name});

  @override
  Widget build(BuildContext context) {
    final p = ArtworkPalette.forSeed(name);
    final letter = name.trim().isEmpty ? '?' : name.trim()[0].toUpperCase();
    return Container(
      width: 42,
      height: 42,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [p.accent, p.primary],
        ),
      ),
      alignment: Alignment.center,
      child: Text(
        letter,
        style: const TextStyle(
          color: Colors.white,
          fontSize: 16,
          fontWeight: FontWeight.w800,
        ),
      ),
    );
  }
}
