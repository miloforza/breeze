import 'json.dart';
import 'models.dart';

class PlaylistFolder {
  final String id, name;
  final bool open;

  /// Playlist ids. A playlist deleted meanwhile is simply not shown.
  final List<String> playlists;
  const PlaylistFolder(
    this.id,
    this.name, {
    this.open = true,
    this.playlists = const [],
  });
  PlaylistFolder change({String? name, bool? open, List<String>? playlists}) =>
      PlaylistFolder(
        id,
        name ?? this.name,
        open: open ?? this.open,
        playlists: playlists ?? this.playlists,
      );
}

/// Groups playlists on this device. The playlists themselves do not know about
/// folders, so Cloud Sync and older versions of Breeze see nothing new.
class PlaylistFolders {
  final List<PlaylistFolder> folders;
  PlaylistFolders([Iterable<PlaylistFolder> folders = const []])
    : folders = List.unmodifiable(folders);

  factory PlaylistFolders.fromJson(Object? saved) {
    final seen = <String>{};
    return PlaylistFolders([
      for (final f in rows(saved))
        if ('${f['id'] ?? ''}'.isNotEmpty && '${f['name'] ?? ''}'.isNotEmpty)
          PlaylistFolder(
            '${f['id']}',
            '${f['name']}',
            open: f['open'] != false,
            playlists: [
              for (final id in (f['playlists'] as List? ?? const []))
                // A playlist is in one folder at most.
                if (id is String && seen.add(id)) id,
            ],
          ),
    ]);
  }

  List<Json> toJson() => [
    for (final f in folders)
      {'id': f.id, 'name': f.name, 'open': f.open, 'playlists': f.playlists},
  ];

  /// The folder a playlist is in.
  PlaylistFolder? of(String playlist) =>
      folders.where((f) => f.playlists.contains(playlist)).firstOrNull;

  List<Playlist> inside(PlaylistFolder folder, List<Playlist> all) => [
    for (final id in folder.playlists) ...all.where((p) => p.id == id),
  ];
  List<Playlist> loose(List<Playlist> all) =>
      [for (final p in all) if (of(p.id) == null) p];

  PlaylistFolders add(String id, String name) {
    final clean = clip(name.trim(), 60);
    return clean.isEmpty
        ? this
        : PlaylistFolders([...folders, PlaylistFolder(id, clean)]);
  }

  PlaylistFolders _change(String id, PlaylistFolder Function(PlaylistFolder) f) =>
      PlaylistFolders([for (final x in folders) x.id == id ? f(x) : x]);

  PlaylistFolders rename(String id, String name) {
    final clean = clip(name.trim(), 60);
    return clean.isEmpty ? this : _change(id, (f) => f.change(name: clean));
  }

  PlaylistFolders toggle(String id) =>
      _change(id, (f) => f.change(open: !f.open));

  /// Removes only the folder; its playlists move back out.
  PlaylistFolders remove(String id) =>
      PlaylistFolders(folders.where((f) => f.id != id));

  /// Puts a playlist into a folder, or out of all of them.
  PlaylistFolders move(String playlist, String? folder) => PlaylistFolders([
    for (final f in folders)
      f.change(
        playlists: [
          for (final id in f.playlists) if (id != playlist) id,
          if (f.id == folder) playlist,
        ],
      ),
  ]);
}
