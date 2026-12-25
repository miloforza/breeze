import 'package:flutter/material.dart';
import '../../src/models.dart';
import '../../src/platform.dart' show DownloadStatus;
import '../i18n/i18n.dart';
import '../state/ui_controller.dart';

/// Whether to remove what [title] names from this device.
Future<bool> confirmRemoveDownloads(BuildContext context, String title) async =>
    await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: Text(
          t('They stay in your likes and playlists, and can be downloaded again.'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(t('Cancel')),
          ),
          FilledButton(
            key: const ValueKey('offline-confirm-remove'),
            onPressed: () => Navigator.pop(context, true),
            child: Text(t('Remove')),
          ),
        ],
      ),
    ) ??
    false;

/// A download button. The tap that saves a song must not throw it
/// away when it comes twice, so removing asks first.
Future<void> tapDownload(
  BuildContext context,
  BreezeUiController ui,
  Track track,
) async {
  final status = ui.downloadOf(track.id)?.status;
  final removes =
      ui.isDownloaded(track.id) &&
      !ui.isSmartDownload(track.id) &&
      status != DownloadStatus.paused &&
      status != DownloadStatus.error;
  if (!removes) return ui.toggleDownload(track);
  return askRemoveDownload(context, ui, track);
}

/// Removes [track] from this device if the answer is yes.
Future<void> askRemoveDownload(
  BuildContext context,
  BreezeUiController ui,
  Track track,
) async {
  final ok = await confirmRemoveDownloads(
    context,
    t('Remove “{name}” from downloads?', {'name': track.title}),
  );
  if (ok) ui.removeDownload(track);
}
