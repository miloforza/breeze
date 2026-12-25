import 'dart:async';
import 'package:flutter/material.dart';
import '../../src/models.dart';
import '../../src/playback.dart' show AudioSource, AudioStats;
import '../../src/share.dart';
import '../../src/song_details.dart';
import '../i18n/i18n.dart';
import '../state/breeze_scope.dart';
import '../state/ui_controller.dart';
import '../theme/tokens.dart';
import 'artwork_box.dart';
import 'qr_code.dart';

/// "Stats for nerds": what exactly is playing, and other versions of the song.
class StatsSheet extends StatefulWidget {
  final bool loadNetworkImage;
  const StatsSheet({super.key, this.loadNetworkImage = true});

  @override
  State<StatsSheet> createState() => _StatsSheetState();
}

class _StatsSheetState extends State<StatsSheet> {
  AudioStats _stats = const AudioStats();
  List<Track>? _versions;
  Credits? _credits;
  String _for = '', _asked = '';

  Track? _track(BreezeUiController ui) => ui.sheetTrack ?? ui.localTrack;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final ui = BreezeScope.of(context), track = _track(ui);
    if (track == null) return;
    if (_for != track.id) {
      _for = track.id;
      _versions = null;
      _credits = null;
      unawaited(
        (track.source != 'youtube' || ui.onFindCredits == null
                ? Future.value(const Credits())
                : ui.onFindCredits!(track))
            .catchError((Object _) => const Credits())
            .then((found) {
              if (mounted && _for == track.id) {
                setState(() => _credits = found);
              }
            }),
      );
      final find = ui.onFindVersions;
      unawaited(
        (find == null || track.kind != 'music'
                ? Future.value(const <Track>[])
                : find(track))
            .catchError((Object _) => const <Track>[])
            .then((found) {
              if (mounted && _for == track.id) {
                setState(() => _versions = found);
              }
            }),
      );
    }
    // The engine knows more once the song really plays.
    final now = '${ui.localTrack?.id} ${ui.player.state.phase}';
    if (now == _asked || ui.localTrack?.id != track.id) return;
    _asked = now;
    unawaited(
      (ui.onAudioStats?.call() ?? Future.value(const AudioStats()))
          .catchError((Object _) => const AudioStats())
          .then((s) {
            if (mounted) setState(() => _stats = s);
          }),
    );
  }

  static String codecName(AudioSource? source, AudioStats stats) {
    final mime = source?.mimeType ?? '';
    final codec = RegExp('codecs="?([^";]+)').firstMatch(mime)?[1] ?? '';
    final name = switch (codec.isEmpty ? stats.codec : codec) {
      final c when c.contains('opus') => 'Opus',
      final c when c.startsWith('mp4a') || c.contains('aac') => 'AAC',
      final c when c.contains('vorbis') => 'Vorbis',
      final c when c.contains('mp3') => 'MP3',
      final c when c.contains('flac') => 'FLAC',
      final c => c,
    };
    final box = mime.split(';').first.split('/').last;
    return [name, if (box.isNotEmpty) box.toUpperCase()]
        .where((s) => s.isNotEmpty)
        .join(' · ');
  }

  static String sourceName(AudioSource? source) => switch (source?.client) {
    null || '' => '',
    'offline' => t('Offline file'),
    'yt-dlp' || 'youtube_explode' => 'YouTube · ${source!.client}',
    final client => 'InnerTube $client',
  };

  static Widget _heading(BreezePalette palette, String text) => Text(
    text,
    style: TextStyle(
      color: palette.ink,
      fontSize: 14,
      fontWeight: FontWeight.w800,
    ),
  );

  @override
  Widget build(BuildContext context) {
    final ui = BreezeScope.of(context);
    final palette = ui.palette;
    final track = _track(ui);
    if (track == null) {
      return Text(
        t('Nothing is playing.'),
        style: TextStyle(color: palette.inkMuted, fontSize: 13),
      );
    }
    final playing = ui.localTrack?.id == track.id;
    final source = playing ? ui.player.state.source : null;
    int first(int? a, int b) => (a ?? 0) > 0 ? a! : b;
    final bitrate = first(source?.bitrate, _stats.bitrate);
    final rate = first(_stats.sampleRate, source?.sampleRate ?? 0);
    final channels = first(_stats.channels, source?.channels ?? 0);
    final gapless = ui.crossfadeSeconds == 0;
    final facts = <(String, String)>[
      if (playing) ...[
        (t('Codec'), codecName(source, _stats)),
        (t('Bitrate'), bitrate > 0 ? '$bitrate kbps' : ''),
        (
          t('Sample rate'),
          rate > 0
              ? '${(rate / 1000).toStringAsFixed(rate % 1000 == 0 ? 0 : 1)} kHz'
              : '',
        ),
        (
          t('Channels'),
          switch (channels) {
            0 => '',
            1 => 'Mono',
            2 => 'Stereo',
            _ => '$channels',
          },
        ),
        (t('Stream source'), sourceName(source)),
        if ((source?.itag ?? 0) > 0) (t('Format'), 'itag ${source!.itag}'),
        (
          t('Audio filters'),
          _stats.filter.isNotEmpty
              ? _stats.filter
              : ui.audioEnhancementActive
              ? t('On')
              : t('Off'),
        ),
        (t('Output'), _stats.output),
        (
          t('Between songs'),
          gapless
              ? t('Gapless')
              : t('Crossfade {count} s', {'count': ui.crossfadeSeconds}),
        ),
      ],
      (t('Song ID'), track.id),
    ];
    final versions = _versions;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          '${track.title} · ${track.artist}',
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(color: palette.inkMuted, fontSize: 13),
        ),
        const SizedBox(height: 10),
        for (final (name, value) in facts)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  width: 124,
                  child: Text(
                    name,
                    style: TextStyle(color: palette.inkMuted, fontSize: 13),
                  ),
                ),
                Expanded(
                  child: SelectableText(
                    value.isEmpty ? '—' : value,
                    style: TextStyle(
                      color: palette.ink,
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
              ],
            ),
          ),
        if (!playing)
          Text(
            t('Play this song to see its audio details.'),
            style: TextStyle(color: palette.inkMuted, fontSize: 12.5),
          ),
        if (track.source == 'youtube') ...[
          const SizedBox(height: 14),
          _heading(palette, t('Credits')),
          const SizedBox(height: 4),
          CreditsList(credits: _credits),
        ],
        const SizedBox(height: 14),
        Text(
          t('Other versions'),
          style: TextStyle(
            color: palette.ink,
            fontSize: 14,
            fontWeight: FontWeight.w800,
          ),
        ),
        const SizedBox(height: 4),
        if (versions == null)
          const Padding(
            padding: EdgeInsets.all(12),
            child: Center(
              child: SizedBox.square(
                dimension: 18,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
            ),
          )
        else if (versions.isEmpty)
          Text(
            t('No other versions found.'),
            style: TextStyle(color: palette.inkMuted, fontSize: 13),
          )
        else
          for (final v in versions)
            ListTile(
              key: ValueKey('version-${v.id}'),
              dense: true,
              contentPadding: EdgeInsets.zero,
              leading: BreezeArtworkBox(
                track: v,
                size: 38,
                borderRadius: 8,
                loadNetworkImage: widget.loadNetworkImage,
              ),
              title: Text(
                v.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: palette.ink, fontSize: 13.5),
              ),
              subtitle: Text(
                v.artist,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: palette.inkMuted, fontSize: 12),
              ),
              onTap: () {
                ui.closeSheet();
                unawaited(ui.playVersion(v));
              },
            ),
      ],
    );
  }
}

/// Writers, producers, label and date; null while they are looked up.
class CreditsList extends StatelessWidget {
  final Credits? credits;
  const CreditsList({super.key, required this.credits});

  @override
  Widget build(BuildContext context) {
    final palette = BreezeScope.of(context).palette, c = credits;
    final muted = TextStyle(color: palette.inkMuted, fontSize: 13);
    if (c == null) {
      return const Padding(
        padding: EdgeInsets.all(12),
        child: Center(
          child: SizedBox.square(
            dimension: 18,
            child: CircularProgressIndicator(strokeWidth: 2),
          ),
        ),
      );
    }
    if (c.isEmpty) {
      return Text(
        t('No credits for this version.'),
        key: const ValueKey('credits-none'),
        style: muted,
      );
    }
    return Column(
      key: const ValueKey('credits'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final (name, value) in creditRows(c))
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(width: 124, child: Text(name, style: muted)),
                Expanded(
                  child: SelectableText(
                    value,
                    style: TextStyle(
                      color: palette.ink,
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

List<(String, String)> creditRows(Credits c) => [
  if (c.writers.isNotEmpty) (t('Written by'), c.writers.join(', ')),
  if (c.producers.isNotEmpty) (t('Produced by'), c.producers.join(', ')),
  if (c.label.isNotEmpty) (t('Label'), c.label),
  if (c.released.isNotEmpty) (t('Released'), c.released),
  if (c.others.isNotEmpty)
    (
      t('Also on it'),
      [for (final o in c.others) '${o.name} (${o.role})'].join(', '),
    ),
];

/// A link as a code to scan and as text.
class ShareSheet extends StatelessWidget {
  final double size;
  const ShareSheet({super.key, this.size = 200});

  @override
  Widget build(BuildContext context) {
    final ui = BreezeScope.of(context);
    final track = ui.sheetTrack ?? ui.currentTrack;
    final url = track == null ? '' : shareUrlFor(track);
    if (url.isEmpty) return const SizedBox.shrink();
    return Column(
      children: [
        BreezeQrCode(
          key: const ValueKey('share-code'),
          data: url,
          label: t('Scan to open this song'),
          size: size,
        ),
        const SizedBox(height: 14),
        Text(
          url,
          key: const ValueKey('share-link'),
          textAlign: TextAlign.center,
          style: TextStyle(color: ui.palette.inkMuted, fontSize: 13),
        ),
      ],
    );
  }
}

/// Settings → Playback → Blocked artists & songs.
class BlockedSheet extends StatelessWidget {
  const BlockedSheet({super.key});

  @override
  Widget build(BuildContext context) {
    final ui = BreezeScope.of(context);
    final palette = ui.palette, blocks = ui.blocks;
    Widget heading(String text) => Padding(
      padding: const EdgeInsets.only(top: 8, bottom: 2),
      child: Text(
        text,
        style: TextStyle(
          color: palette.inkMuted,
          fontSize: 12.5,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
    Widget entry(String id, String title, String detail, VoidCallback undo) =>
        ListTile(
          key: ValueKey('blocked-$id'),
          dense: true,
          contentPadding: EdgeInsets.zero,
          title: Text(
            title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(color: palette.ink, fontSize: 14),
          ),
          subtitle: detail.isEmpty
              ? null
              : Text(
                  detail,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: palette.inkMuted, fontSize: 12),
                ),
          trailing: TextButton(
            key: ValueKey('unblock-$id'),
            onPressed: undo,
            child: Text(t('Unblock')),
          ),
        );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          blocks.isEmpty
              ? t('Nothing is blocked. Open the menu of a song to block it or its artist.')
              : t('Never in AutoPlay, radio or Home. You can still play them yourself.'),
          style: TextStyle(color: palette.inkMuted, fontSize: 13),
        ),
        if (blocks.artists.isNotEmpty) ...[
          heading(t('Artists')),
          for (final a in blocks.artists)
            entry(
              a.id.isEmpty ? a.name : a.id,
              a.name,
              '',
              () => ui.setBlocks(ui.blocks.withoutArtist(a)),
            ),
        ],
        if (blocks.songs.isNotEmpty) ...[
          heading(t('Songs')),
          for (final s in blocks.songs)
            entry(
              s.id,
              s.title,
              s.artist,
              () => ui.setBlocks(ui.blocks.withoutSong(s.id)),
            ),
        ],
      ],
    );
  }
}

/// Puts a playlist into a folder, or renames and removes a folder.
class FolderSheet extends StatefulWidget {
  const FolderSheet({super.key});

  @override
  State<FolderSheet> createState() => _FolderSheetState();
}

class _FolderSheetState extends State<FolderSheet> {
  final _name = TextEditingController();
  String? _filled;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final ui = BreezeScope.of(context), id = ui.sheetFolder;
    if (id == null || _filled == id) return;
    _filled = id;
    _name.text =
        ui.folders.folders.where((f) => f.id == id).firstOrNull?.name ?? '';
  }

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ui = BreezeScope.of(context);
    final palette = ui.palette;
    final folder = ui.sheetFolder, playlist = ui.sheetPlaylist;
    void save() {
      if (_name.text.trim().isEmpty) return;
      if (folder != null) {
        ui.setFolders(ui.folders.rename(folder, _name.text));
      } else {
        ui.createFolder(_name.text, playlist: playlist);
      }
      ui.closeSheet();
    }

    final inFolder = playlist == null ? null : ui.folders.of(playlist);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: TextField(
                key: const ValueKey('folder-name'),
                controller: _name,
                onSubmitted: (_) => save(),
                style: TextStyle(color: palette.ink),
                decoration: InputDecoration(
                  hintText: t(folder == null ? 'New folder name' : 'Folder name'),
                  hintStyle: TextStyle(color: palette.inkMuted),
                  isDense: true,
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 8),
            FilledButton(
              key: const ValueKey('folder-save'),
              onPressed: save,
              style: FilledButton.styleFrom(
                backgroundColor: palette.accent,
                foregroundColor: palette.accentInk,
              ),
              child: Text(t(folder == null ? 'Create' : 'Save')),
            ),
          ],
        ),
        if (folder != null) ...[
          const SizedBox(height: 8),
          TextButton.icon(
            key: const ValueKey('folder-remove'),
            onPressed: () {
              ui.setFolders(ui.folders.remove(folder));
              ui.closeSheet();
            },
            icon: const Icon(Icons.folder_off_outlined, size: 18),
            label: Text(t('Remove folder, keep its playlists')),
          ),
        ],
        if (playlist != null) ...[
          const SizedBox(height: 8),
          for (final (id, name) in [
            (null, t('No folder')),
            for (final f in ui.folders.folders) (f.id, f.name),
          ])
            ListTile(
              key: ValueKey('folder-pick-${id ?? 'none'}'),
              dense: true,
              contentPadding: const EdgeInsets.symmetric(horizontal: 6),
              leading: Icon(
                id == null ? Icons.folder_off_outlined : Icons.folder_rounded,
                color: palette.ink,
              ),
              title: Text(name, style: TextStyle(color: palette.ink)),
              trailing: inFolder?.id == id
                  ? Icon(Icons.check_rounded, color: palette.accent, size: 20)
                  : null,
              onTap: () {
                ui.setFolders(ui.folders.move(playlist, id));
                ui.closeSheet();
              },
            ),
        ],
      ],
    );
  }
}

/// Names a new, empty playlist.
class NewPlaylistSheet extends StatefulWidget {
  const NewPlaylistSheet({super.key});

  @override
  State<NewPlaylistSheet> createState() => _NewPlaylistSheetState();
}

class _NewPlaylistSheetState extends State<NewPlaylistSheet> {
  final _name = TextEditingController();

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ui = BreezeScope.of(context);
    final palette = ui.palette;
    void create() {
      if (_name.text.trim().isEmpty) return;
      ui.createPlaylist(_name.text);
      ui.closeSheet();
    }

    return Row(
      children: [
        Expanded(
          child: TextField(
            key: const ValueKey('new-playlist-name'),
            controller: _name,
            autofocus: true,
            onSubmitted: (_) => create(),
            style: TextStyle(color: palette.ink),
            decoration: InputDecoration(
              hintText: t('New playlist name'),
              hintStyle: TextStyle(color: palette.inkMuted),
              isDense: true,
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
              ),
            ),
          ),
        ),
        const SizedBox(width: 8),
        FilledButton(
          key: const ValueKey('new-playlist-create'),
          onPressed: create,
          style: FilledButton.styleFrom(
            backgroundColor: palette.accent,
            foregroundColor: palette.accentInk,
          ),
          child: Text(t('Create')),
        ),
      ],
    );
  }
}
