import 'package:flutter/material.dart';
import '../../src/models.dart';
import '../i18n/i18n.dart';
import '../state/ui_controller.dart';
import 'glass_menu.dart';

enum _PlaylistAction { move, delete }

/// What can be done with a playlist, in a glass menu at [at].
Future<void> showPlaylistMenu(
  BuildContext context,
  BreezeUiController ui,
  Playlist playlist,
  Offset at,
) async {
  final action = await showBreezeMenu(
    context,
    at: at,
    label: playlist.name,
    options: [
      (
        value: _PlaylistAction.move,
        label: t('Move to folder'),
        id: 'playlist-menu-move',
      ),
      (
        value: _PlaylistAction.delete,
        label: t('Delete playlist'),
        id: 'playlist-menu-delete',
      ),
    ],
    icon: (a) => switch (a) {
      _PlaylistAction.move => Icons.drive_file_move_outline,
      _PlaylistAction.delete => Icons.delete_outline_rounded,
    },
  );
  if (action == _PlaylistAction.move) ui.openFolderSheet(playlist: playlist.id);
  if (action == _PlaylistAction.delete && context.mounted) {
    await confirmDeletePlaylist(context, ui, playlist);
  }
}

/// Asks first, because a deleted playlist does not come back.
Future<void> confirmDeletePlaylist(
  BuildContext context,
  BreezeUiController ui,
  Playlist playlist,
) async {
  final ok = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(t('Delete “{name}”?', {'name': playlist.name})),
      content: Text(t('Its songs stay in your likes and downloads.')),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: Text(t('Cancel')),
        ),
        FilledButton(
          key: const ValueKey('playlist-confirm-delete'),
          onPressed: () => Navigator.pop(context, true),
          child: Text(t('Delete playlist')),
        ),
      ],
    ),
  );
  if (ok == true) ui.deletePlaylist(playlist.id);
}
