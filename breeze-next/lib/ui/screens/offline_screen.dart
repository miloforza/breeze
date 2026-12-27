import 'dart:async';
import 'package:flutter/material.dart';
import '../../src/models.dart';
import '../../src/platform.dart' show Download, DownloadStatus;
import '../../src/smart_downloads.dart' show smartCaps;
import '../components/context_menu.dart';
import '../components/download_tap.dart';
import '../components/glass_menu.dart';
import '../components/artist_line.dart';
import '../components/artwork_box.dart';
import '../components/swipe_actions.dart';
import '../i18n/i18n.dart';
import '../state/breeze_scope.dart';
import '../state/ui_controller.dart';
import '../theme/breeze_brand.dart';
import '../theme/tokens.dart';

String formatBytes(int bytes) {
  if (bytes < 1 << 20) return '${(bytes / 1024).ceil()} KB';
  final mb = bytes / (1 << 20);
  return mb < 1024 ? '${mb.toStringAsFixed(1)} MB' : '${(mb / 1024).toStringAsFixed(2)} GB';
}

/// Library → Available offline: only songs the user chose to keep. Every one
/// can be removed, alone or in bulk; liked songs keep their like. Recently
/// played audio is separate, never listed here, and has its own controls.
class BreezeOfflineScreen extends StatefulWidget {
  final bool wide, loadNetworkImage;
  final double bottomInset;
  final Widget header;

  const BreezeOfflineScreen({
    super.key,
    required this.wide,
    required this.bottomInset,
    required this.header,
    this.loadNetworkImage = true,
  });

  @override
  State<BreezeOfflineScreen> createState() => _BreezeOfflineScreenState();
}

class _BreezeOfflineScreenState extends State<BreezeOfflineScreen> {
  /// Null outside selection mode.
  Set<String>? _selected;

  void _toggle(String id) => setState(() {
    final s = _selected ??= {};
    s.contains(id) ? s.remove(id) : s.add(id);
  });

  Future<void> _removeSelected(BreezeUiController ui) async {
    final tracks = [
      for (final d in ui.downloads)
        if (_selected!.contains(d.track.id)) d.track,
    ];
    final ok = await confirmRemoveDownloads(
      context,
      t('Remove {count} downloads?', {'count': tracks.length}),
    );
    if (!ok || !mounted) return;
    ui.removeDownloads(tracks);
    setState(() => _selected = null);
  }

  @override
  Widget build(BuildContext context) {
    final ui = BreezeScope.of(context);
    final palette = ui.palette;
    final all = ui.downloads;
    final waiting = [
      for (final d in all)
        if (d.status != DownloadStatus.complete) d,
    ];
    final ready = [
      for (final d in all)
        if (d.status == DownloadStatus.complete) d,
    ];
    final tracks = [for (final d in ready) d.track];
    final size = ready.fold(0, (sum, d) => sum + d.bytes);
    final selected = _selected;
    final muted = TextStyle(color: palette.inkMuted, fontSize: 13);
    final side = widget.wide ? 28.0 : 16.0;

    final top = <Widget>[
      widget.header,
      const SizedBox(height: 4),
      Text(
        ready.isEmpty
            ? t('Songs you download or like appear here and play without a connection.')
            : '${countLabel(ready.length, '{count} song', '{count} songs')} · ${formatBytes(size)}',
        key: const ValueKey('offline-summary'),
        style: muted,
      ),
      const SizedBox(height: 12),
      if (selected != null)
        Wrap(
          spacing: 8,
          runSpacing: 6,
          children: [
            FilledButton.icon(
              key: const ValueKey('offline-remove-selected'),
              onPressed: selected.isEmpty
                  ? null
                  : () => unawaited(_removeSelected(ui)),
              icon: const Icon(Icons.delete_outline_rounded),
              label: Text(t('Remove {count}', {'count': selected.length})),
            ),
            OutlinedButton(
              key: const ValueKey('offline-select-all'),
              onPressed: () => setState(
                () => _selected = selected.length == all.length
                    ? {}
                    : {for (final d in all) d.track.id},
              ),
              child: Text(t('Select all')),
            ),
            TextButton(
              onPressed: () => setState(() => _selected = null),
              child: Text(t('Cancel')),
            ),
          ],
        )
      else
        Wrap(
          spacing: 8,
          runSpacing: 6,
          children: [
            if (ready.isNotEmpty)
              FilledButton.icon(
                key: const ValueKey('offline-play'),
                onPressed: () => unawaited(
                  ui.playTrack(tracks.first, contextTracks: tracks),
                ),
                icon: const Icon(Icons.play_arrow_rounded),
                label: Text(t('Play')),
              ),
            if (all.isNotEmpty)
              OutlinedButton.icon(
                key: const ValueKey('offline-select'),
                onPressed: () => setState(() => _selected = {}),
                icon: const Icon(Icons.checklist_rounded),
                label: Text(t('Select')),
              ),
            OutlinedButton.icon(
              key: const ValueKey('offline-options'),
              onPressed: () => ui.openSheet(BreezeSheetType.downloadOptions),
              icon: const Icon(Icons.tune_rounded),
              label: Text(t('Options')),
            ),
          ],
        ),
      const SizedBox(height: 8),
    ];
    final rows = [...waiting, ...ready];

    return CustomScrollView(
      key: const ValueKey('library-offline-view'),
      slivers: [
        SliverPadding(
          padding: EdgeInsets.fromLTRB(side, widget.wide ? 16 : 8, side, 0),
          sliver: SliverList.list(children: top),
        ),
        SliverPadding(
          padding: EdgeInsets.symmetric(horizontal: side),
          sliver: SliverList.builder(
            itemCount: rows.length,
            itemBuilder: (context, i) => _row(ui, palette, rows[i], tracks),
          ),
        ),
        SliverPadding(
          padding: EdgeInsets.only(bottom: widget.bottomInset + 24),
        ),
      ],
    );
  }

  Widget _row(
    BreezeUiController ui,
    BreezePalette palette,
    Download d,
    List<Track> offline,
  ) {
    final track = d.track;
    final selected = _selected;
    final complete = d.status == DownloadStatus.complete;
    final progress = ui.downloadProgress(track.id);
    final problem = ui.downloadProblem(track.id);
    final status = switch (d.status) {
      DownloadStatus.complete => [
        track.artist,
        formatBytes(d.bytes),
        if (!d.saved) t('Smart'),
      ].join(' · '),
      DownloadStatus.paused => t('Paused'),
      DownloadStatus.error => problem ?? t('Download failed'),
      DownloadStatus.downloading => progress == null
          ? t('Downloading…')
          : '${t('Downloading…')} ${(progress * 100).round()}%',
      DownloadStatus.queued => problem ?? t('Waiting to download'),
    };
    final stopped =
        d.status == DownloadStatus.paused || d.status == DownloadStatus.error;

    return Column(
      key: ValueKey('offline-row-${track.id}'),
      children: [
        SwipeActions(track: track, child: SongMenuArea(track: track, child: ListTile(
          contentPadding: EdgeInsets.zero,
          selected: selected?.contains(track.id) ?? false,
          // While choosing songs, holding one just chooses it.
          onLongPress: selected == null ? null : () => _toggle(track.id),
          onTap: selected != null
              ? () => _toggle(track.id)
              : complete
              ? () => unawaited(ui.playTrack(track, contextTracks: offline))
              : null,
          leading: BreezeArtworkBox(
            track: track,
            size: 44,
            borderRadius: 8,
            loadNetworkImage: widget.loadNetworkImage,
            overlay: ui.currentTrack?.id == track.id
                ? Center(
                    child: BreezeSoundwaveBadge(playing: ui.isPlaying, size: 22),
                  )
                : null,
          ),
          title: Text(
            track.title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(color: palette.ink, fontWeight: FontWeight.w600),
          ),
          subtitle: ArtistLine(// While choosing songs, a click anywhere chooses.
            track: selected == null ? track : null,
            text: status,
            style: TextStyle(color: palette.inkMuted, fontSize: 12),
          ),
          trailing: selected != null
              ? Checkbox(
                  key: ValueKey('offline-check-${track.id}'),
                  value: selected.contains(track.id),
                  onChanged: (_) => _toggle(track.id),
                )
              : Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (!complete)
                      IconButton(
                        key: ValueKey('offline-pause-${track.id}'),
                        onPressed: () => stopped
                            ? ui.resumeDownload(track)
                            : ui.pauseDownload(track),
                        icon: Icon(
                          d.status == DownloadStatus.error
                              ? Icons.refresh_rounded
                              : stopped
                              ? Icons.play_arrow_rounded
                              : Icons.pause_rounded,
                          color: palette.ink,
                        ),
                        tooltip: d.status == DownloadStatus.error
                            ? t('Retry')
                            : stopped
                            ? t('Resume download')
                            : t('Pause download'),
                      ),
                    if (complete && !d.saved)
                      IconButton(
                        key: ValueKey('offline-keep-${track.id}'),
                        onPressed: () => ui.toggleDownload(track),
                        icon: Icon(
                          Icons.push_pin_outlined,
                          size: 20,
                          color: palette.inkMuted,
                        ),
                        tooltip: t('Keep'),
                      ),
                    IconButton(
                      key: ValueKey('offline-remove-${track.id}'),
                      onPressed: () => ui.removeDownload(track),
                      icon: Icon(
                        Icons.delete_outline_rounded,
                        color: palette.inkMuted,
                      ),
                      tooltip: t('Remove download'),
                    ),
                  ],
                ),
        ),)),
        if (d.status == DownloadStatus.downloading)
          LinearProgressIndicator(value: progress, minHeight: 2),
        Divider(color: palette.hairline, height: 1),
      ],
    );
  }
}

/// What gets saved, and how much room it takes. Shown behind Options on
/// the offline songs, and in Settings.
class BreezeStorageOptions extends StatefulWidget {
  final BreezePalette palette;
  const BreezeStorageOptions({super.key, required this.palette});

  @override
  State<BreezeStorageOptions> createState() => _BreezeStorageOptionsState();
}

class _BreezeStorageOptionsState extends State<BreezeStorageOptions> {
  int? _cache;
  bool _asked = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_asked) return;
    _asked = true;
    unawaited(_measure());
  }

  Future<void> _measure() async {
    final phone = BreezeScope.of(context).phone;
    if (phone == null) return;
    final bytes = await phone.audioCacheBytes();
    if (mounted) setState(() => _cache = bytes);
  }

  @override
  Widget build(BuildContext context) {
    final ui = BreezeScope.of(context);
    final palette = widget.palette;
    final phone = ui.phone;
    final smart = [
      for (final d in ui.downloads)
        if (!d.saved) d,
    ];
    Widget option(
      String key,
      String title,
      String detail,
      bool value,
      void Function(bool) onChanged,
    ) => SwitchListTile(
      key: ValueKey(key),
      contentPadding: EdgeInsets.zero,
      value: value,
      onChanged: onChanged,
      title: Text(title, style: TextStyle(color: palette.ink, fontSize: 14)),
      subtitle: Text(
        detail,
        style: TextStyle(color: palette.inkMuted, fontSize: 12),
      ),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        option(
          'settings-like-download',
          t('Download songs when you like them'),
          t('You can still remove any download and keep the like.'),
          ui.likeToDownload,
          ui.setLikeToDownload,
        ),
        if (ui.onSmartChanged != null) ...[
          option(
            'settings-smart',
            t('Smart Downloads'),
            t('Keeps songs you liked lately or play often offline. Your own downloads are never removed.'),
            ui.smartDownloads,
            ui.setSmartDownloads,
          ),
          if (ui.smartDownloads) ...[
            Row(
              children: [
                Expanded(
                  child: Text(
                    t('Room for Smart Downloads'),
                    style: TextStyle(color: palette.ink, fontSize: 13.5),
                  ),
                ),
                const SizedBox(width: 12),
                BreezeGlassMenu<int>(
                  key: const ValueKey('settings-smart-cap'),
                  label: t('Room for Smart Downloads'),
                  options: [
                    for (final (bytes, name) in smartCaps)
                      (value: bytes, label: name, id: 'smart-cap-$name'),
                  ],
                  selected: ui.smartCap,
                  onSelected: ui.setSmartCap,
                ),
              ],
            ),
          ],
          if (smart.isNotEmpty)
            Row(
              children: [
                Expanded(
                  child: Text(
                    t('Smart Downloads use {size}', {
                      'size': formatBytes(
                        smart.fold(0, (sum, d) => sum + d.bytes),
                      ),
                    }),
                    key: const ValueKey('settings-smart-size'),
                    style: TextStyle(color: palette.inkMuted, fontSize: 12.5),
                  ),
                ),
                if (!ui.smartDownloads)
                  TextButton(
                    key: const ValueKey('settings-smart-clear'),
                    onPressed: () =>
                        ui.removeDownloads([for (final d in smart) d.track]),
                    child: Text(t('Clear')),
                  ),
              ],
            ),
        ],
        if (phone != null) ...[
          option(
            'settings-wifi-only',
            t('Download only on Wi-Fi'),
            t('Downloads wait while you use mobile data.'),
            ui.wifiOnlyDownloads,
            ui.setWifiOnlyDownloads,
          ),
        ],
        if (phone != null && ui.onCacheAudioChanged != null) ...[
          option(
            'settings-cache',
            t('Keep recently played audio'),
            t('Saves data when you replay a song. Never added to Available offline.'),
            ui.cacheAudio,
            (v) {
              ui.setCacheAudio(v);
              if (!v) setState(() => _cache = 0);
            },
          ),
          if (ui.cacheAudio)
            Row(
              children: [
                Expanded(
                  child: Text(
                    t('Recently played audio: {size}', {
                      'size': _cache == null ? '…' : formatBytes(_cache!),
                    }),
                    key: const ValueKey('settings-cache-size'),
                    style: TextStyle(color: palette.inkMuted, fontSize: 12.5),
                  ),
                ),
                TextButton(
                  key: const ValueKey('settings-cache-clear'),
                  onPressed: (_cache ?? 0) == 0
                      ? null
                      : () async {
                          await phone.clearAudioCache();
                          await _measure();
                        },
                  child: Text(t('Clear')),
                ),
              ],
            ),
        ],
        if (ui.onChooseDownloadFolder != null)
          _DownloadFolder(palette: palette),
      ],
    );
  }
}


/// Where downloads go on a computer.
class _DownloadFolder extends StatelessWidget {
  final BreezePalette palette;
  const _DownloadFolder({required this.palette});

  @override
  Widget build(BuildContext context) {
    final ui = BreezeScope.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            t('Download folder'),
            style: TextStyle(color: palette.ink, fontSize: 14),
          ),
          const SizedBox(height: 2),
          SelectableText(
            ui.activeDownloadFolder,
            key: const ValueKey('settings-download-folder'),
            style: TextStyle(color: palette.inkMuted, fontSize: 12.5),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              OutlinedButton.icon(
                key: const ValueKey('settings-folder-choose'),
                onPressed: () => unawaited(ui.onChooseDownloadFolder!()),
                icon: const Icon(Icons.folder_open_rounded, size: 18),
                label: Text(t('Choose folder')),
              ),
              if (ui.downloadFolder.isNotEmpty)
                TextButton(
                  key: const ValueKey('settings-folder-reset'),
                  onPressed: () => unawaited(ui.onResetDownloadFolder?.call()),
                  child: Text(t('Reset to default')),
                ),
            ],
          ),
        ],
      ),
    );
  }
}
