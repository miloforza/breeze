import 'dart:async';
import 'package:flutter/material.dart';
import '../../src/equalizer.dart' as eq;
import '../../src/json.dart';
import '../../src/models.dart';
import '../../src/scrobble.dart';
import '../../src/share.dart';
import '../components/scrobble_sheet.dart';
import '../../src/song_details.dart';
import '../../src/support_page.dart';
import '../components/catalog_widgets.dart' show formatDuration;
import '../components/extra_sheets.dart' show ShareSheet, creditRows;
import '../components/glass_sheets.dart' show remoteDeviceIcon;
import '../components/qr_code.dart';
import '../i18n/i18n.dart';
import '../shells/tv_shell.dart';
import '../state/breeze_scope.dart';
import '../state/ui_controller.dart';
import '../theme/glass_surface.dart';
import '../theme/tokens.dart';
import '../components/whats_new.dart';
import 'tv_focus.dart';
import 'tv_radio.dart';
import 'tv_sign_in.dart';
import '../../src/wire.dart' show roomEmojis;
import 'tv_widgets.dart';

/// Glass with a title and a list, at the right edge; [wide] in the middle.
class TvPanel extends StatelessWidget {
  final String title;
  final String? subtitle;
  final bool wide;
  final Widget child;
  const TvPanel({
    super.key,
    required this.title,
    this.subtitle,
    this.wide = false,
    required this.child,
  });

  static const width = 400.0, wideWidth = 800.0;

  @override
  Widget build(BuildContext context) {
    final ui = BreezeScope.of(context);
    return BreezeGlassSurface(
      borderRadius: BorderRadius.circular(30),
      appearance: ui.glassAppearance,
      themeMode: ui.themeMode,
      elevatedSheet: true,
      child: Material(
        type: MaterialType.transparency,
        child: Padding(
          padding: EdgeInsets.fromLTRB(wide ? 34 : 18, 22, wide ? 34 : 18, 0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: EdgeInsets.only(left: wide ? 0 : 8),
                child: TvText(title, size: 25, weight: FontWeight.w800),
              ),
              if (subtitle case final s? when s.isNotEmpty)
                Padding(
                  padding: EdgeInsets.fromLTRB(wide ? 0 : 8, 3, 0, 0),
                  child: TvText.small(s, lines: 2),
                ),
              const SizedBox(height: 12),
              Expanded(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(4, 4, 4, 22),
                  child: child,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Slides a [panel] in over a darker screen, and out again when it is null.
class TvPanelLayer extends StatefulWidget {
  final FocusScopeNode scope;
  final TvPanel? panel;
  const TvPanelLayer({super.key, required this.scope, required this.panel});

  @override
  State<TvPanelLayer> createState() => _TvPanelLayerState();
}

class _TvPanelLayerState extends State<TvPanelLayer>
    with SingleTickerProviderStateMixin {
  late final _anim =
      AnimationController(
        vsync: this,
        duration: const Duration(milliseconds: 280),
        reverseDuration: const Duration(milliseconds: 180),
      )..addStatusListener((s) {
        if (s.isDismissed && mounted) setState(() => _shown = null);
      });

  /// Stays while it slides away.
  TvPanel? _shown;

  void _sync() {
    final next = widget.panel, still = BreezeTokens.isReducedMotion(context);
    if (next != null) {
      _shown = next;
      still ? _anim.value = 1 : unawaited(_anim.forward());
    } else if (_shown != null) {
      still ? _shown = null : unawaited(_anim.reverse());
      if (still) _anim.value = 0;
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _sync();
  }

  @override
  void didUpdateWidget(TvPanelLayer old) {
    super.didUpdateWidget(old);
    _sync();
  }

  @override
  void dispose() {
    _anim.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final panel = _shown;
    if (panel == null) return const SizedBox.shrink();
    final size = MediaQuery.sizeOf(context);
    // Room for a television's keyboard over the lower half.
    final keyboard = MediaQuery.viewInsetsOf(context).bottom;
    final width = panel.wide ? TvPanel.wideWidth : TvPanel.width;
    return AnimatedBuilder(
      animation: _anim,
      child: FocusScope(node: widget.scope, child: panel),
      builder: (context, child) {
        final v = Curves.easeOutCubic.transform(_anim.value);
        // Moved by layout: glass takes its picture where it is laid out.
        return Stack(
          fit: StackFit.expand,
          children: [
            ColoredBox(color: Colors.black.withValues(alpha: 0.5 * v)),
            Positioned(
              left: panel.wide
                  ? (size.width - width) / 2
                  : size.width - (width + Tv.side - 16) * v,
              width: width,
              top: Tv.top - 5 + (panel.wide ? 40 * (1 - v) : 0),
              height: size.height - 2 * (Tv.top - 5) - keyboard,
              child: panel.wide ? Opacity(opacity: v, child: child) : child!,
            ),
          ],
        );
      },
    );
  }
}

/// The options of a [TvChoice]; the focus starts at the chosen one.
class TvOptions extends StatelessWidget {
  final TvChoice choice;
  final VoidCallback onDone;
  const TvOptions({super.key, required this.choice, required this.onDone});

  @override
  Widget build(BuildContext context) => Column(
    children: [
      for (final o in choice.options)
        TvTile(
          key: ValueKey('tv-option-${o.id}'),
          tag: o.selected ? tvEntry : '',
          title: o.label,
          selected: o.selected,
          onSelect: () {
            onDone();
            o.run();
          },
        ),
    ],
  );
}

/// The television's version of Breeze's sheets and song menu.
abstract final class TvSheet {
  static TvPanel of(BreezeUiController ui, {required bool loadNetworkImage}) {
    if (ui.contextMenuTrack case final track?) {
      return TvPanel(
        key: const ValueKey('tv-song-menu'),
        title: track.title,
        subtitle: track.artist,
        child: _SongMenu(track: track),
      );
    }
    TvPanel side(String title, Widget child, {String? subtitle}) => TvPanel(
      key: ValueKey('tv-sheet-${ui.activeSheet?.name}'),
      title: title,
      subtitle: subtitle,
      child: child,
    );
    TvPanel code(String title, String link, String note, String close) => side(
      title,
      Column(
        children: [
          BreezeQrCode(data: link, label: note, size: 240),
          const SizedBox(height: 12),
          TvText.small(note, lines: 2),
          const SizedBox(height: 12),
          TvButton(
            key: ValueKey(close),
            label: t('Close'),
            onSelect: ui.closeSheet,
          ),
        ],
      ),
    );
    return switch (ui.activeSheet) {
      BreezeSheetType.together => TvPanel(
        key: const ValueKey('tv-sheet-together'),
        title: t('Breeze Together'),
        subtitle: t('Listen in sync with up to 4 people. No account required.'),
        wide: true,
        child: const TvTogether(),
      ),
      BreezeSheetType.signIn ||
      BreezeSheetType.account ||
      BreezeSheetType.profile => TvPanel(
        key: const ValueKey('tv-sheet-signIn'),
        title: t('Breeze Cloud'),
        subtitle: t('Your playlists, likes and podcasts, on every device.'),
        wide: true,
        child: const TvSignIn(),
      ),
      BreezeSheetType.eq => side(t('EQ & Spatial Sound'), const _Sound()),
      BreezeSheetType.timer => side(t('Sleep timer'), const _Timer()),
      BreezeSheetType.playlist => side(
        t('Add to Playlist'),
        const _Playlists(),
        subtitle: (ui.sheetTrack ?? ui.currentTrack)?.title,
      ),
      BreezeSheetType.newPlaylist => side(
        t('New playlist'),
        const _NewPlaylist(),
      ),
      BreezeSheetType.playOn => side(
        t('Play On'),
        const _PlayOn(),
        subtitle: ui.currentTrack?.title,
      ),
      BreezeSheetType.station => TvPanel(
        key: const ValueKey('tv-sheet-station'),
        title: t('Add a stream address'),
        subtitle: t(
          'Paste the address of a live stream: MP3, AAC, OGG or M3U8.',
        ),
        wide: true,
        child: const TvCustomStation(),
      ),
      BreezeSheetType.scrobble => TvPanel(
        key: const ValueKey('tv-sheet-scrobble'),
        title: ui.scrobbleService.label,
        subtitle: scrobbleHelp(ui),
        wide: true,
        child: const _Scrobble(),
      ),
      BreezeSheetType.chapters => side(
        t('Chapters'),
        const _Chapters(),
        subtitle: ui.currentTrack?.title,
      ),
      BreezeSheetType.share => side(
        t('Share'),
        const _Share(),
        subtitle: (ui.sheetTrack ?? ui.currentTrack)?.title,
      ),
      BreezeSheetType.stats => side(
        t('Credits'),
        const _Credits(),
        subtitle: (ui.sheetTrack ?? ui.currentTrack)?.title,
      ),
      BreezeSheetType.whatsNew => TvPanel(
        key: const ValueKey('tv-sheet-whatsNew'),
        title: t("What's new"),
        wide: true,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Room for what grows under the focus.
            const Padding(
              padding: EdgeInsets.symmetric(horizontal: 8),
              child: WhatsNew(),
            ),
            const SizedBox(height: 8),
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: TvButton(
                key: const ValueKey('tv-whats-new-close'),
                label: t('Close'),
                onSelect: ui.closeSheet,
              ),
            ),
          ],
        ),
      ),
      BreezeSheetType.support => code(
        t('Support Breeze'),
        ui.supportPage,
        t('Scan with your phone to support Breeze.'),
        'tv-support-close',
      ),
      BreezeSheetType.website => code(
        t('Breeze website'),
        breezeWebsite,
        t('Scan with your phone to open the website.'),
        'tv-website-close',
      ),
      // Nothing on a TV opens the others.
      _ => side(
        t('Not on the TV'),
        TvTile(
          key: const ValueKey('tv-sheet-close'),
          title: t('Close'),
          subtitle: t('Use Breeze on your phone or PC for this.'),
          onSelect: ui.closeSheet,
        ),
      ),
    };
  }
}

class _Chapters extends StatelessWidget {
  const _Chapters();

  @override
  Widget build(BuildContext context) {
    final ui = BreezeScope.of(context);
    final now = Chapter.indexAt(ui.chapters, ui.playback.position);
    return Column(
      children: [
        for (final (i, c) in ui.chapters.indexed)
          TvTile(
            key: ValueKey('tv-chapter-$i'),
            tag: i == now || i == 0 && now < 0 ? tvEntry : '',
            title: c.title,
            value: formatDuration(c.start.inSeconds),
            selected: i == now,
            onSelect: () {
              ui.closeSheet();
              unawaited(ui.seekTo(c.start));
            },
          ),
      ],
    );
  }
}

/// Connects Last.fm or ListenBrainz; the page opens on a phone, by its code.
class _Scrobble extends StatefulWidget {
  const _Scrobble();

  @override
  State<_Scrobble> createState() => _ScrobbleState();
}

class _ScrobbleState extends State<_Scrobble> with ScrobbleFlow {
  @override
  Widget build(BuildContext context) {
    final ui = BreezeScope.of(context);
    final brainz = ui.scrobbleService == ScrobbleService.listenbrainz;
    final fields = brainz || ui.scrobbler?.needsOwnKey == true;
    if (page case final url?) {
      return Column(
        children: [
          BreezeQrCode(
            data: url,
            label: t('Scan to open the Last.fm page'),
            size: 200,
          ),
          const SizedBox(height: 12),
          TvText.small(
            t('Scan it and say yes to Breeze. This closes by itself.'),
            lines: 3,
          ),
          const SizedBox(height: 12),
          TvButton(
            key: const ValueKey('tv-scrobble-cancel'),
            tag: tvEntry,
            label: t('Cancel'),
            onSelect: ui.closeSheet,
          ),
        ],
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (fields)
          TvField(
            key: const ValueKey('tv-scrobble-first'),
            tag: tvEntry,
            controller: first,
            hint: brainz ? t('User token') : 'API key',
            icon: Icons.key_rounded,
            obscure: true,
            action: brainz ? TextInputAction.done : TextInputAction.next,
          ),
        if (fields && !brainz) ...[
          const SizedBox(height: 10),
          TvField(
            key: const ValueKey('tv-scrobble-second'),
            controller: second,
            hint: 'Shared secret',
            icon: Icons.key_rounded,
            obscure: true,
          ),
        ],
        if (problem case final text?)
          Padding(
            padding: const EdgeInsets.only(top: 10, left: 8),
            child: TvText.small(text, lines: 3),
          ),
        const SizedBox(height: 14),
        TvButton(
          key: const ValueKey('tv-scrobble-connect'),
          tag: fields ? '' : tvEntry,
          label: t('Connect'),
          icon: Icons.link_rounded,
          filled: true,
          onSelect: () => unawaited(connect(ui)),
        ),
      ],
    );
  }
}

class _Share extends StatelessWidget {
  const _Share();

  @override
  Widget build(BuildContext context) => Column(
    children: [
      const ShareSheet(size: 230),
      const SizedBox(height: 14),
      TvText.small(t('Scan with your phone to open this song.'), lines: 2),
      const SizedBox(height: 14),
      TvButton(
        key: const ValueKey('tv-share-close'),
        tag: tvEntry,
        label: t('Close'),
        onSelect: BreezeScope.of(context).closeSheet,
      ),
    ],
  );
}

/// Who made the song. Asked for when this opens.
class _Credits extends StatefulWidget {
  const _Credits();

  @override
  State<_Credits> createState() => _CreditsState();
}

class _CreditsState extends State<_Credits> {
  Credits? _found;
  bool _asked = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_asked) return;
    _asked = true;
    final ui = BreezeScope.of(context);
    final track = ui.sheetTrack ?? ui.currentTrack, find = ui.onFindCredits;
    unawaited(
      (find == null || track?.source != 'youtube'
              ? Future.value(const Credits())
              : find(track!))
          .catchError((Object _) => const Credits())
          .then((c) {
            if (mounted) setState(() => _found = c);
          }),
    );
  }

  @override
  Widget build(BuildContext context) {
    final found = _found;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (found == null)
          const TvStatus(loading: true)
        else if (found.isEmpty)
          TvText.small(t('No credits for this version.'), lines: 2)
        else
          for (final (name, value) in creditRows(found)) ...[
            TvText.small(name, size: 13.5),
            TvText(value, size: 15.5, lines: 12),
            const SizedBox(height: 12),
          ],
        const SizedBox(height: 8),
        TvButton(
          key: const ValueKey('tv-credits-close'),
          tag: tvEntry,
          label: t('Close'),
          onSelect: BreezeScope.of(context).closeSheet,
        ),
      ],
    );
  }
}

class _SongMenu extends StatelessWidget {
  final Track track;
  const _SongMenu({required this.track});

  @override
  Widget build(BuildContext context) {
    final ui = BreezeScope.of(context);
    final queueId = ui.contextMenuQueueId,
        playlistId = ui.contextMenuPlaylistId;
    void run(VoidCallback action, [String? toast]) {
      ui.closeContextMenu();
      action();
      if (toast != null) ui.showToast(toast);
    }

    Widget row(String id, IconData icon, String label, VoidCallback onSelect) =>
        TvTile(
          key: ValueKey('tv-menu-$id'),
          icon: icon,
          title: t(label),
          onSelect: onSelect,
        );
    final reaction = ui.reactionFor(track.id);
    final queued = queueId != null && queueId != ui.timeline.current?.queueId;
    return Column(
      children: [
        row(
          'play',
          Icons.play_arrow_rounded,
          'Play',
          () => run(
            () => unawaited(
              queued ? ui.selectQueueEntry(queueId) : ui.playTrack(track),
            ),
          ),
        ),
        row(
          'like',
          reaction == Reaction.like
              ? Icons.favorite_rounded
              : Icons.favorite_border_rounded,
          reaction == Reaction.like ? 'Unlike' : 'Like',
          () => run(() => ui.toggleLike(track)),
        ),
        if (!track.live)
          row(
            'dislike',
            Icons.thumb_down_outlined,
            'Dislike',
            () => run(() => ui.toggleDislike(track)),
          ),
        row(
          'play-next',
          Icons.playlist_play_rounded,
          'Play Next',
          () => run(() => ui.playNext(track), t('Playing next')),
        ),
        row(
          'add-queue',
          Icons.queue_music_rounded,
          'Add to Queue',
          () => run(() => ui.addToQueue(track), t('Added to queue')),
        ),
        if (!track.live)
          row(
            'add-playlist',
            Icons.playlist_add_rounded,
            'Add to Playlist',
            () => ui.openSheet(BreezeSheetType.playlist, track: track),
          ),
        if (track.source == 'youtube' && track.kind == 'music')
          row(
            'radio',
            Icons.sensors_rounded,
            'Start radio',
            () => run(() => unawaited(ui.startRadio(track))),
          ),
        if (object(track.catalog?['album'])['id'] != null)
          row(
            'go-album',
            Icons.album_rounded,
            'Go to Album',
            () => ui.openTrackAlbum(track),
          ),
        if (rows(
          track.catalog?['artists'],
        ).any((a) => '${a['id'] ?? ''}'.startsWith('UC')))
          row(
            'go-artist',
            Icons.person_rounded,
            'Go to Artist',
            () => ui.openTrackArtist(track),
          ),
        if (shareUrlFor(track).isNotEmpty)
          row(
            'share',
            Icons.qr_code_2_rounded,
            'Share',
            () => ui.shareTrack(track),
          ),
        if (track.source == 'youtube' && track.kind == 'music')
          row(
            'credits',
            Icons.badge_outlined,
            'Credits',
            () => ui.openSheet(BreezeSheetType.stats, track: track),
          ),
        if (queued) ...[
          if (ui.canNudge(queueId, up: true))
            row(
              'move-up',
              Icons.arrow_upward_rounded,
              'Move up',
              () => ui.nudgeInQueue(queueId, up: true),
            ),
          if (ui.canNudge(queueId, up: false))
            row(
              'move-down',
              Icons.arrow_downward_rounded,
              'Move down',
              () => ui.nudgeInQueue(queueId, up: false),
            ),
        ],
        if (queued)
          row(
            'remove-queue',
            Icons.remove_circle_outline_rounded,
            'Remove from queue',
            () => run(() => ui.removeFromQueue(queueId)),
          ),
        if (playlistId != null)
          row(
            'remove-playlist',
            Icons.remove_circle_outline_rounded,
            'Remove from playlist',
            () => run(() => ui.removeFromPlaylist(playlistId, track.id)),
          ),
        if (track.kind == 'music') ...[
          row(
            'block-song',
            Icons.block_rounded,
            'Block song',
            () => run(() => ui.blockSong(track)),
          ),
          if (track.artist.trim().isNotEmpty)
            row(
              'block-artist',
              Icons.person_off_outlined,
              'Block artist',
              () => run(() => ui.blockArtist(track)),
            ),
        ],
      ],
    );
  }
}

class _Sound extends StatelessWidget {
  const _Sound();

  static String _name(String key) => switch (key) {
    'rnb' => 'R&B',
    'hip-hop' => 'Hip-Hop',
    _ => [
      for (final w in key.split('-'))
        if (w.isNotEmpty) w[0].toUpperCase() + w.substring(1),
    ].join(' '),
  };

  static const _spatial = {
    eq.SpatialMode.off: 'Off',
    eq.SpatialMode.wide: 'Wide Stage',
    eq.SpatialMode.immersive: '3D Binaural',
    eq.SpatialMode.surround: '360° Surround',
  };

  @override
  Widget build(BuildContext context) {
    final ui = BreezeScope.of(context), shell = TvShellScope.of(context);
    String bass(int db) => db == 0 ? t('Off') : '+$db dB';
    return Column(
      children: [
        TvTile(
          key: const ValueKey('tv-eq-enabled'),
          icon: Icons.equalizer_rounded,
          title: t('Equalizer'),
          on: ui.eqEnabled,
          onSelect: () => ui.setEqEnabled(!ui.eqEnabled),
        ),
        TvTile(
          key: const ValueKey('tv-eq-preset'),
          icon: Icons.tune_rounded,
          title: t('Preset'),
          value: t(_name(ui.eqPreset)),
          onSelect: () => shell.choose(
            TvChoice(t('Preset'), [
              for (final key in eq.presets.keys)
                (
                  id: key,
                  label: t(_name(key)),
                  selected: key == ui.eqPreset,
                  run: () => ui.selectEqPreset(key),
                ),
            ]),
          ),
        ),
        TvTile(
          key: const ValueKey('tv-spatial'),
          icon: Icons.surround_sound_rounded,
          title: t('Spatial Sound'),
          value: t(_spatial[ui.spatialMode]!),
          onSelect: () => shell.choose(
            TvChoice(t('Spatial Sound'), [
              for (final MapEntry(key: mode, value: label) in _spatial.entries)
                (
                  id: mode.name,
                  label: t(label),
                  selected: mode == ui.spatialMode,
                  run: () => ui.setSpatialMode(mode),
                ),
            ]),
          ),
        ),
        TvTile(
          key: const ValueKey('tv-bass'),
          icon: Icons.graphic_eq_rounded,
          title: t('Deep Bass'),
          value: bass(ui.bassBoost),
          onSelect: () => shell.choose(
            TvChoice(t('Deep Bass'), [
              for (final db in {
                0,
                2,
                4,
                6,
                8,
                10,
                ui.bassBoost,
              }.toList()..sort())
                (
                  id: '$db',
                  label: bass(db),
                  selected: db == ui.bassBoost,
                  run: () => ui.setBassBoost(db),
                ),
            ]),
          ),
        ),
      ],
    );
  }
}

class _Timer extends StatelessWidget {
  const _Timer();

  @override
  Widget build(BuildContext context) {
    final ui = BreezeScope.of(context);
    return Column(
      children: [
        for (final (label, minutes) in [
          ('Off', 0),
          ('15 min', 15),
          ('30 min', 30),
          ('45 min', 45),
          ('1 hour', 60),
          // A radio station never ends.
          if (!ui.isLive) ('End of track', -1),
        ])
          TvTile(
            key: ValueKey('tv-timer-$label'),
            tag: ui.sleepTimerLabel == label ? tvEntry : '',
            title: t(label),
            selected: ui.sleepTimerLabel == label,
            onSelect: () {
              ui
                ..setSleepTimer(
                  after: minutes > 0 ? Duration(minutes: minutes) : null,
                  endOfTrack: minutes < 0,
                  label: label,
                )
                ..closeSheet();
            },
          ),
      ],
    );
  }
}

class _Playlists extends StatelessWidget {
  const _Playlists();

  @override
  Widget build(BuildContext context) {
    final ui = BreezeScope.of(context),
        track = ui.sheetTrack ?? ui.currentTrack;
    return Column(
      children: [
        TvTile(
          key: const ValueKey('tv-playlist-new'),
          icon: Icons.add_rounded,
          title: t('New playlist'),
          onSelect: () =>
              ui.openSheet(BreezeSheetType.newPlaylist, track: track),
        ),
        for (final p in ui.library.playlists)
          TvTile(
            key: ValueKey('tv-playlist-${p.id}'),
            icon: Icons.playlist_play_rounded,
            title: p.name,
            subtitle: t('{count} tracks', {'count': p.tracks.length}),
            onSelect: () {
              ui
                ..addToPlaylist(p.id, track)
                ..closeSheet()
                ..showToast(t('Added to {name}', {'name': p.name}));
            },
          ),
      ],
    );
  }
}

class _NewPlaylist extends StatefulWidget {
  const _NewPlaylist();

  @override
  State<_NewPlaylist> createState() => _NewPlaylistState();
}

class _NewPlaylistState extends State<_NewPlaylist> {
  final _name = TextEditingController();

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  void _create() {
    final ui = BreezeScope.of(context), name = _name.text.trim();
    if (name.isEmpty) return;
    ui
      ..createPlaylist(name, initialTrack: ui.sheetTrack)
      ..closeSheet()
      ..showToast(t('Added to {name}', {'name': name}));
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      TvField(
        key: const ValueKey('tv-playlist-name'),
        tag: tvEntry,
        controller: _name,
        hint: t('Playlist name'),
        icon: Icons.playlist_add_rounded,
        onSubmitted: (_) => _create(),
      ),
      const SizedBox(height: 16),
      TvButton(
        key: const ValueKey('tv-playlist-create'),
        label: t('Create'),
        filled: true,
        onSelect: _create,
      ),
    ],
  );
}

/// Where the music plays: this television's outputs and other devices.
class _PlayOn extends StatelessWidget {
  const _PlayOn();

  @override
  Widget build(BuildContext context) {
    final ui = BreezeScope.of(context), shell = TvShellScope.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final device in ui.outputChoices)
          TvTile(
            key: ValueKey('tv-playon-$device'),
            icon: device == 'This Device'
                ? Icons.tv_rounded
                : Icons.speaker_rounded,
            title: device == 'This Device' && ui.systemDevice.isEmpty
                ? t('This TV')
                : ui.outputName(device),
            subtitle: device == 'This Device' && ui.systemDevice.isNotEmpty
                ? t('System default')
                : null,
            selected: ui.remote == null && ui.chosenOutput == device,
            onSelect: () {
              ui
                ..selectDevice(device)
                ..stopRemote(take: true)
                ..closeSheet();
            },
          ),
        const SizedBox(height: 16),
        Padding(
          padding: const EdgeInsets.fromLTRB(8, 0, 8, 6),
          child: TvText.heading(t('Other devices')),
        ),
        if (ui.cloudUser == null)
          TvTile(
            key: const ValueKey('tv-playon-signin'),
            icon: Icons.cloud_outlined,
            title: t('Sign in'),
            subtitle: t(
              'Sign in to Breeze Cloud to control your other devices.',
            ),
            onSelect: () => ui.openSheet(BreezeSheetType.signIn),
          )
        else if (ui.remoteDevices.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: TvText.small(t('No other devices are online.'), lines: 2),
          )
        else
          for (final d in ui.remoteDevices) _remote(ui, shell, d),
      ],
    );
  }

  Widget _remote(BreezeUiController ui, BreezeTvShellState shell, Json d) {
    final id = '${d['deviceId'] ?? d['id']}';
    final name = '${d['deviceName'] ?? d['name'] ?? ''}';
    final track = object(object(d['playback'])['track']);
    final controlled = ui.remote?.deviceId == id;
    return TvTile(
      key: ValueKey('tv-playon-remote-$id'),
      icon: remoteDeviceIcon('${d['platform'] ?? ''}'),
      title: name,
      subtitle: '${track['title'] ?? ''}',
      selected: controlled,
      onSelect: () => shell.choose(
        TvChoice(name, [
          if (controlled)
            (
              id: 'stop',
              label: t('Disconnect remote'),
              selected: false,
              run: ui.stopRemote,
            )
          else
            (
              id: 'control',
              label: t('Control from here'),
              selected: false,
              run: () => ui.startRemote(id),
            ),
          if (!controlled && ui.localTrack != null)
            (
              id: 'send',
              label: t('Play on this device'),
              selected: false,
              run: () => ui.transferTo(id),
            ),
          if (track.isNotEmpty)
            (
              id: 'bring',
              label: t('Continue here'),
              selected: false,
              run: () => ui.bringHere(id),
            ),
        ], subtitle: '${track['title'] ?? ''}'),
      ),
    );
  }
}

/// A room for everyone on the couch: a code large enough to scan from there.
class TvTogether extends StatefulWidget {
  const TvTogether({super.key});

  @override
  State<TvTogether> createState() => _TvTogetherState();
}

class _TvTogetherState extends State<TvTogether> {
  String _code = '';
  bool _joining = false, _read = false;
  bool? _inRoom;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // A room opened or ended while this was on screen.
    final active = BreezeScope.of(context).togetherActive;
    if (_inRoom != null && _inRoom != active) tvStartOver(context);
    _inRoom = active;
    if (_read) return;
    _read = true;
    _code = BreezeScope.of(context).togetherDraft.toUpperCase();
    _joining = _code.isNotEmpty;
  }

  static String _spaced(String code) =>
      code.length == 6 ? '${code.substring(0, 3)}-${code.substring(3)}' : code;

  @override
  Widget build(BuildContext context) {
    final ui = BreezeScope.of(context), palette = ui.palette;
    if (ui.togetherActive) return _room(ui, palette);
    if (_joining) return _join(ui, palette);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (ui.togetherRejoin.isNotEmpty)
                TvTile(
                  key: const ValueKey('tv-together-rejoin'),
                  icon: Icons.replay_rounded,
                  title: t('Rejoin session {code}', {
                    'code': ui.togetherRejoin,
                  }),
                  onSelect: ui.togetherBusy
                      ? null
                      : () => ui.joinTogetherSession(ui.togetherRejoin),
                ),
              TvTile(
                key: const ValueKey('tv-together-start'),
                tag: tvEntry,
                icon: Icons.groups_2_rounded,
                title: t('Start session'),
                subtitle: t('Friends in the room scan a code on this screen.'),
                onSelect: ui.togetherBusy ? null : ui.startTogetherSession,
              ),
              TvTile(
                key: const ValueKey('tv-together-fresh'),
                icon: Icons.queue_music_rounded,
                title: t('Start with a new, empty queue'),
                subtitle: t(
                  ui.togetherFresh ? togetherFreshOn : togetherFreshOff,
                ),
                on: ui.togetherFresh,
                onSelect: () => ui.setTogetherFresh(!ui.togetherFresh),
              ),
              TvTile(
                key: const ValueKey('tv-together-code'),
                icon: Icons.dialpad_rounded,
                title: t('Join a session'),
                subtitle: t('Type the code someone gave you.'),
                onSelect: () {
                  setState(() => _joining = true);
                  tvStartOver(context);
                },
              ),
              TvTile(
                key: const ValueKey('tv-together-guests'),
                icon: Icons.tune_rounded,
                title: t('Let guests control playback'),
                subtitle: t('Guests can pause, skip, or reorder the queue.'),
                on: ui.togetherGuestsCanControl,
                onSelect: () => ui.setTogetherGuestsCanControl(
                  !ui.togetherGuestsCanControl,
                ),
              ),
              _status(ui, palette),
            ],
          ),
        ),
      ],
    );
  }

  Widget _status(BreezeUiController ui, BreezePalette palette) => Padding(
    padding: const EdgeInsets.fromLTRB(8, 14, 8, 0),
    child: ui.togetherBusy
        ? TvText.small(t('Connecting…'), size: 16)
        : ui.togetherError != null
        ? TvText(
            t(ui.togetherError!),
            key: const ValueKey('tv-together-error'),
            size: 16,
            lines: 3,
            color: palette.dangerRed,
          )
        : const SizedBox.shrink(),
  );

  Widget _join(BreezeUiController ui, BreezePalette palette) => Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      TvRegion(
        child: TvKeyboard(
          space: false,
          firstTag: tvEntry,
          onType: (c) => setState(() {
            if (_code.length < 6) _code += c.toUpperCase();
          }),
          onDelete: () => setState(() {
            if (_code.isNotEmpty) _code = _code.substring(0, _code.length - 1);
          }),
          onClear: () => setState(() => _code = ''),
        ),
      ),
      const SizedBox(width: 40),
      Expanded(
        child: TvRegion(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TvText.small(t('Session code'), size: 15),
              const SizedBox(height: 4),
              TvText(
                _code.padRight(6, '·').split('').join(' '),
                key: const ValueKey('tv-together-typed'),
                size: 38,
                weight: FontWeight.w800,
              ),
              const SizedBox(height: 20),
              Wrap(
                spacing: 12,
                runSpacing: 12,
                children: [
                  TvButton(
                    key: const ValueKey('tv-together-join'),
                    label: t('Join'),
                    icon: Icons.login_rounded,
                    filled: true,
                    onSelect: ui.togetherBusy || _code.length < 6
                        ? null
                        : () => ui.joinTogetherSession(_code),
                  ),
                  TvButton(
                    key: const ValueKey('tv-together-cancel'),
                    label: t('Cancel'),
                    onSelect: () {
                      setState(() => _joining = false);
                      tvStartOver(context);
                    },
                  ),
                ],
              ),
              _status(ui, palette),
            ],
          ),
        ),
      ),
    ],
  );

  Widget _room(BreezeUiController ui, BreezePalette palette) => Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      BreezeQrCode(
        key: const ValueKey('tv-together-qr'),
        data: 'breeze://together/${ui.togetherCode}',
        label: t('Session QR code'),
        size: 300,
      ),
      const SizedBox(width: 34),
      Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TvText.small(
              t('Scan with Breeze on your phone, or type this code:'),
              size: 16,
              lines: 2,
            ),
            const SizedBox(height: 4),
            FittedBox(
              fit: BoxFit.scaleDown,
              child: TvText(
                _spaced(ui.togetherCode),
                key: const ValueKey('tv-together-room'),
                size: 52,
                weight: FontWeight.w800,
                color: palette.accent,
              ),
            ),
            const SizedBox(height: 6),
            TvText(
              ui.togetherReconnecting
                  ? t('Reconnecting…')
                  : t('{count} listening', {'count': ui.togetherCount}),
              size: 17,
              color: ui.togetherReconnecting
                  ? palette.inkMuted
                  : palette.playingGreen,
            ),
            for (final m in ui.togetherMembers.take(5))
              if (ui.canRemoveMember(m))
                TvTile(
                  key: ValueKey('tv-together-remove-${m['id']}'),
                  icon: Icons.person_remove_outlined,
                  title: t('Remove {name}', {'name': '${m['displayName'] ?? ''}'}),
                  onSelect: () => ui.removeMember(m),
                )
              else
                Padding(
                  padding: const EdgeInsets.only(top: 3),
                  child: TvText(
                    '• ${m['displayName'] ?? m['name'] ?? ''}'
                    '${m['isHost'] == true ? ' · ${t('Host')}' : ''}',
                    size: 16,
                  ),
                ),
            const SizedBox(height: 10),
            if (ui.onReact != null)
              Wrap(
                spacing: 8,
                children: [
                  for (final emoji in roomEmojis)
                    TvButton(
                      key: ValueKey('tv-react-$emoji'),
                      label: emoji,
                      onSelect: () => ui.onReact!(emoji),
                    ),
                ],
              ),
            const SizedBox(height: 10),
            if (ui.togetherHost)
              TvTile(
                key: const ValueKey('tv-together-guests'),
                title: t('Let guests control playback'),
                on: ui.togetherGuestsCanControl,
                onSelect: () => ui.setTogetherGuestsCanControl(
                  !ui.togetherGuestsCanControl,
                ),
              ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 12,
              runSpacing: 12,
              children: [
                TvButton(
                  key: const ValueKey('tv-together-done'),
                  tag: tvEntry,
                  label: t('Done'),
                  filled: true,
                  onSelect: ui.closeSheet,
                ),
                TvButton(
                  key: const ValueKey('tv-together-leave'),
                  label: ui.togetherHost
                      ? t('End session')
                      : t('Leave Session'),
                  onSelect: ui.leaveTogetherSession,
                ),
              ],
            ),
          ],
        ),
      ),
    ],
  );
}
