import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show PlatformException;
import '../../src/json.dart';
import '../../src/playback.dart';
import '../../src/wire.dart' show pairingCode;
import '../components/backup_codes.dart';
import '../components/glass_menu.dart';
import '../../src/scrobble.dart';
import '../components/phone_settings.dart';
import '../components/scrobble_sheet.dart';
import '../components/region_options.dart';
import '../components/taste_sheets.dart';
import '../components/whats_new.dart';
import '../i18n/i18n.dart';
import '../state/breeze_scope.dart';
import '../state/phone_actions.dart';
import '../state/ui_controller.dart';
import '../theme/accent.dart';
import '../theme/opening_style.dart';
import '../theme/tokens.dart';
import '../../src/interests.dart' show discoveryOptions;
import 'offline_screen.dart';

/// Settings: language, appearance, playback, downloads, hidden Categories,
/// Breeze Cloud account / sync / pairing, and profile backup.
class BreezeSettingsScreen extends StatelessWidget {
  final bool wide;
  final double bottomInset;

  const BreezeSettingsScreen({
    super.key,
    required this.wide,
    required this.bottomInset,
  });

  @override
  Widget build(BuildContext context) {
    final ui = BreezeScope.of(context);
    final palette = ui.palette;

    Widget section(String title, List<Widget> children, {Key? key}) => Card(
      key: key,
      elevation: 0,
      color: palette.surface,
      margin: const EdgeInsets.only(bottom: 14),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: palette.hairline),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              title,
              style: TextStyle(
                color: palette.ink,
                fontSize: 16,
                fontWeight: FontWeight.w800,
              ),
            ),
            const SizedBox(height: 10),
            ...children,
          ],
        ),
      ),
    );

    Widget row(String label, Widget control) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        children: [
          Expanded(
            child: Text(label, style: TextStyle(color: palette.ink, fontSize: 13.5)),
          ),
          control,
        ],
      ),
    );

    Widget option(
      String id,
      String label,
      String detail,
      bool value,
      ValueChanged<bool> onChanged,
    ) => SwitchListTile(
      key: ValueKey(id),
      contentPadding: EdgeInsets.zero,
      value: value,
      onChanged: onChanged,
      title: Text(label, style: TextStyle(color: palette.ink, fontSize: 14)),
      subtitle: Text(
        detail,
        style: TextStyle(color: palette.inkMuted, fontSize: 12),
      ),
    );

    Widget choice<T>(
      String label,
      String id,
      List<(T, String)> options,
      T selected,
      ValueChanged<T> onSelect, {
      Color Function(T)? dot,
    }) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        children: [
          Expanded(
            child: Text(
              label,
              style: TextStyle(color: palette.ink, fontSize: 13.5),
            ),
          ),
          const SizedBox(width: 12),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 230),
            child: BreezeGlassMenu<T>(
              key: ValueKey(id),
              label: label,
              options: [
                for (final (value, name) in options)
                  (value: value, label: t(name), id: '$id-$name'),
              ],
              selected: selected,
              onSelected: onSelect,
              dot: dot,
            ),
          ),
        ],
      ),
    );

    return ListView(
      key: const ValueKey('settings-scroll'),
      padding: EdgeInsets.fromLTRB(
        wide ? 28 : 16,
        wide ? 20 : 12,
        wide ? 28 : 16,
        bottomInset + 24,
      ),
      children: [
        Text(t('Settings'), style: Theme.of(context).textTheme.headlineMedium),
        const SizedBox(height: 14),
        section(t('Language'), [
          choice<String>(
            t('App language'),
            'settings-language',
            languageOptions,
            ui.languagePreference,
            ui.setLanguage,
          ),
          choice<String>(
            t('Music region'),
            'settings-region',
            musicRegionOptions(),
            ui.musicRegion,
            ui.setMusicRegion,
          ),
          Text(
            t('Puts what is popular there on Home.'),
            style: TextStyle(color: palette.inkMuted, fontSize: 12),
          ),
        ]),
        section(t('Appearance'), [
          choice<BreezeThemeMode?>(
            t('Theme'),
            'settings-theme',
            const [
              (null, 'System'),
              (BreezeThemeMode.light, 'Light'),
              (BreezeThemeMode.dark, 'Dark'),
              (BreezeThemeMode.oled, 'OLED'),
            ],
            ui.followSystem ? null : ui.themeMode,
            (mode) => mode == null
                ? ui.setFollowSystem(true)
                : ui.setThemeMode(mode),
          ),
          choice<BreezeAccent>(
            t('Accent color'),
            'settings-accent',
            [for (final a in BreezeAccent.values) (a, a.label)],
            ui.accent,
            ui.setAccent,
            dot: (a) => a == BreezeAccent.breeze
                ? BreezePalette.of(ui.themeMode).accent
                : a.of(ui.themeMode, ui.artColor) ?? a.swatch,
          ),
          choice<GlassAppearance>(
            t('Glass style'),
            'settings-glass',
            const [
              (GlassAppearance.clearGlass, 'Clear Glass'),
              (GlassAppearance.frosted, 'Frosted'),
              (GlassAppearance.solidOled, 'Solid OLED'),
            ],
            ui.glassAppearance,
            ui.setGlassAppearance,
          ),
          if (ui.glassAppearance == GlassAppearance.clearGlass)
            Row(
              children: [
                Text(
                  t('Transparency'),
                  style: TextStyle(color: palette.inkMuted, fontSize: 12.5),
                ),
                Expanded(
                  child: Slider(
                    key: const ValueKey('settings-glass-transparency'),
                    value: ui.glassTransparency,
                    semanticFormatterCallback: (v) => '${(v * 100).round()}%',
                    onChanged: ui.setGlassTransparency,
                  ),
                ),
                Text(
                  '${(ui.glassTransparency * 100).round()}%',
                  style: TextStyle(color: palette.inkMuted, fontSize: 12.5),
                ),
              ],
            ),
          row(
            t('Tint the glass'),
            Switch(
              key: const ValueKey('settings-glass-tint'),
              value: ui.glassTint,
              onChanged: ui.setGlassTint,
            ),
          ),
          if (ui.movingCoverView != null)
            option(
              'settings-moving-covers',
              t('Animated covers'),
              t('Some albums have a cover that moves, shown in the big player. The song’s name is looked up on Apple Music, and each clip takes about 2 MB once.'),
              ui.movingCovers,
              ui.setMovingCovers,
            ),
          choice<String>(
            t('Opening animation'),
            'settings-opening',
            [
              for (final s in OpeningStyle.all) (s, OpeningStyle.labels[s]!),
            ],
            ui.openingAnimation,
            ui.setOpeningAnimation,
          ),
          if (ui.openingAnimation != OpeningStyle.off)
            TextButton.icon(
              key: const ValueKey('settings-opening-preview'),
              onPressed: ui.playOpening,
              icon: const Icon(Icons.play_circle_outline_rounded),
              label: Text(t('Preview')),
            ),
        ]),
        section(t('Playback'), [
          choice<Quality>(
            t('Streaming quality'),
            'settings-quality',
            const [
              (Quality.low, 'Low'),
              (Quality.medium, 'Medium'),
              (Quality.high, 'High'),
              (Quality.ultra, 'Ultra'),
            ],
            ui.quality,
            ui.setQuality,
          ),
          choice<int>(
            t('Crossfade'),
            'settings-crossfade',
            const [(0, 'Off'), (2, '2 s'), (4, '4 s'), (6, '6 s')],
            ui.crossfadeSeconds,
            ui.setCrossfade,
          ),
          row(
            t('AutoPlay'),
            Switch(
              key: const ValueKey('settings-autoplay'),
              value: ui.localTimeline.autoplay,
              onChanged: (_) => ui.toggleLocalAutoplay(),
            ),
          ),
          if (ui.onNormalizeChanged != null)
            row(
              t('Volume normalization'),
              Switch(
                key: const ValueKey('settings-normalize'),
                value: ui.normalizeVolume,
                onChanged: ui.setNormalizeVolume,
              ),
            ),
          choice<String>(
            t('Audio output'),
            'settings-output',
            [
              for (final d in ui.outputChoices)
                (
                  d,
                  d == 'This Device' && ui.systemDevice.isNotEmpty
                      ? '${ui.systemDevice} · ${t('System default')}'
                      : ui.outputName(d),
                ),
            ],
            ui.chosenOutput,
            ui.selectDevice,
          ),
          option(
            'settings-skip',
            t('Skip parts without music'),
            t('Also sponsors in podcasts from YouTube. Uses SponsorBlock.'),
            ui.skipSegments,
            ui.setSkipSegments,
          ),
          if (ui.skipSegments)
            option(
              'settings-skip-more',
              t('Skip intros, outros and reminders too'),
              t('Some songs may start or end earlier.'),
              ui.skipMore,
              ui.setSkipMore,
            ),
          option(
            'settings-block-ai',
            t('Block AI music'),
            t('Keeps songs marked as made with AI out of AutoPlay, radio and Home. Artist data by Soul Over AI (souloverai.com), CC BY 4.0, modified.'),
            ui.blockAi,
            ui.setBlockAi,
          ),
          row(
            t('Blocked artists & songs'),
            OutlinedButton(
              key: const ValueKey('settings-blocked'),
              onPressed: () => ui.openSheet(BreezeSheetType.blocked),
              child: Text(
                ui.blocks.isEmpty
                    ? t('Manage')
                    : '${t('Manage')} (${ui.blocks.artists.length + ui.blocks.songs.length})',
              ),
            ),
          ),
        ]),
        section(t('Lyrics'), [
          option(
            'settings-word-lyrics',
            t('Word-by-word lyrics'),
            t('Words light up as they are sung, where a song has them.'),
            ui.wordLyrics,
            ui.setWordLyrics,
          ),
          option(
            'settings-lyric-peek',
            t('Current line on Now Playing'),
            t('Shows the line being sung under the title.'),
            ui.lyricPeek,
            ui.setLyricPeek,
          ),
          option(
            'settings-lyric-romanize',
            t('Show romanization'),
            t('Experimental. For lyrics in Japanese, Korean and other scripts.'),
            ui.romanizeLyrics,
            ui.setRomanizeLyrics,
          ),
          option(
            'settings-lyric-translate',
            t('Show translation'),
            t('Lyrics are sent to Google Translate, without anything about you.'),
            ui.translateLyrics,
            ui.setTranslateLyrics,
          ),
        ]),
        section(t('Suggestions'), key: const ValueKey('settings-suggestions'), [
          ListTile(
            key: const ValueKey('settings-interests'),
            contentPadding: EdgeInsets.zero,
            onTap: () => ui.openSheet(BreezeSheetType.interests),
            title: Text(
              t('Your interests'),
              style: TextStyle(color: palette.ink, fontSize: 14),
            ),
            subtitle: Text(
              switch (interestSummary(ui)) {
                '' => t('Genres and artists to hear more of.'),
                final picked => picked,
              },
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: palette.inkMuted, fontSize: 12),
            ),
            trailing: Icon(
              Icons.chevron_right_rounded,
              color: palette.inkMuted,
            ),
          ),
          choice<String>(
            t('How adventurous?'),
            'settings-discovery',
            discoveryOptions,
            ui.library.discovery,
            ui.setDiscovery,
          ),
          option(
            'settings-personalized',
            t('Personalized suggestions'),
            t('Learns from your likes and listening.'),
            ui.library.personalized,
            ui.setPersonalized,
          ),
          option(
            'settings-repeats',
            t('Allow previously played suggestions'),
            t('Off: suggestions are songs you have not played yet.'),
            ui.library.allowRepeats,
            ui.setAllowRepeats,
          ),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              key: const ValueKey('settings-clear-history'),
              onPressed: () => ui.openSheet(BreezeSheetType.clearHistory),
              icon: const Icon(Icons.delete_sweep_outlined, size: 19),
              label: Text(t('Clear history & preferences')),
            ),
          ),
        ]),
        section(t('Downloads & storage'), [
          BreezeStorageOptions(palette: palette),
          if (ui.onChooseDownloadFolder != null) _DownloadFolder(palette: palette),
        ]),
        if (ui.scrobbler case final scrobbler?)
          section(t('Connections'), [
            Text(
              t('Scrobbling adds every song you play to your own listening history on these sites. Radio, podcasts and recitations are left out.'),
              style: TextStyle(color: palette.inkMuted, fontSize: 12.5),
            ),
            for (final s in ScrobbleService.values) ...[
              option(
                'settings-${s.name}',
                s.label,
                scrobbleStatus(scrobbler, s),
                scrobbler.enabled(s),
                (on) => ui.setScrobbling(s, on),
              ),
              if (scrobbler.connected(s))
                Wrap(
                  spacing: 4,
                  children: [
                    if (scrobbler.problem(s).isNotEmpty)
                      TextButton(
                        key: ValueKey('settings-${s.name}-again'),
                        onPressed: () => ui.connectScrobbling(s),
                        child: Text(t('Connect again')),
                      ),
                    TextButton(
                      key: ValueKey('settings-${s.name}-disconnect'),
                      onPressed: () => ui.disconnectScrobbling(s),
                      child: Text(t('Disconnect')),
                    ),
                  ],
                ),
            ],
          ]),
        if (ui.onDiscordChanged != null)
          section('Discord', [
            option(
              'settings-discord',
              'Discord Rich Presence',
              t('Shows the song you play on your Discord profile. Discord must be open on this computer.'),
              ui.discordPresence,
              ui.setDiscordPresence,
            ),
          ]),
        if (ui.categoriesUnlocked)
          section(t('Categories'), key: const ValueKey('settings-categories'), [
            Text(
              t('Choose which listening categories appear in Breeze.'),
              style: TextStyle(color: palette.inkMuted, fontSize: 12.5),
            ),
            for (final (mode, label) in breezeModes)
              row(
                t(label),
                Switch(
                  key: ValueKey('settings-mode-$mode'),
                  value: ui.modeEnabled(mode),
                  onChanged: (v) => ui.setModeEnabled(mode, v),
                ),
              ),
          ]),
        section(t('Breeze Cloud'), [_CloudPanel(palette: palette)]),
        section(t('Backup'), [_ProfilePanel(palette: palette)]),
        if (ui.phone case final phone? when phone is! ApplePhone) ...[
          section(t('Phone'), [PhoneOptions(phone: phone, palette: palette)]),
          section(t('Help & updates'), [
            PhoneSupport(phone: phone, palette: palette),
          ]),
        ],
        section(t('About'), key: const ValueKey('settings-about'), [
          Text(
            t('Breeze is free. A coffee on Ko-fi keeps it blowing.'),
            style: TextStyle(color: palette.inkMuted, fontSize: 12.5),
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 8,
            children: [
              TextButton.icon(
                key: const ValueKey('settings-whats-new'),
                onPressed: ui.openNews,
                icon: const Icon(Icons.auto_awesome_rounded, size: 18),
                label: Text(t("What's new")),
              ),
              TextButton.icon(
                key: const ValueKey('settings-support'),
                onPressed: () => supportBreeze(ui),
                icon: const Icon(Icons.local_cafe_rounded, size: 18),
                label: Text(t('Support Breeze')),
              ),
            ],
          ),
        ]),
        Center(
          child: Text(
            ui.phone == null
                ? 'Breeze Next 0.1.15-beta.1'
                : '${ui.phone!.appName} ${ui.phone!.version}',
            style: TextStyle(color: palette.inkMuted, fontSize: 12),
          ),
        ),
      ],
    );
  }
}

class _CloudPanel extends StatefulWidget {
  final BreezePalette palette;
  const _CloudPanel({required this.palette});

  @override
  State<_CloudPanel> createState() => _CloudPanelState();
}

class _CloudPanelState extends State<_CloudPanel> {
  final _approve = TextEditingController();
  bool _busy = false;
  String? _message;
  List<Json> _devices = const [];

  @override
  void dispose() {
    _approve.dispose();
    super.dispose();
  }

  Future<void> _run(Future<String?> Function() action) async {
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      final note = await action();
      if (mounted) setState(() => _message = note);
    } catch (e) {
      if (mounted) setState(() => _message = '$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final ui = BreezeScope.of(context);
    final cloud = ui.cloud;
    final palette = widget.palette;
    final user = ui.cloudUser;
    final muted = TextStyle(color: palette.inkMuted, fontSize: 12.5);
    if (cloud == null) {
      return Text(t('Breeze Cloud is not configured.'), style: muted);
    }
    final status = [
      if (_message != null) Text(_message!, key: const ValueKey('cloud-message'), style: muted),
      if (ui.accountMessage != null) Text(ui.accountMessage!, style: muted),
    ];
    if (user == null) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            t('Sign in to sync your library & playlists. Photos stay on this device.'),
            style: muted,
          ),
          const SizedBox(height: 10),
          FilledButton.icon(
            key: const ValueKey('cloud-open-sign-in'),
            onPressed: () => ui.openSheet(BreezeSheetType.signIn),
            icon: const Icon(Icons.waves_rounded),
            label: Text(t('Sign in or create account')),
          ),
          ...status,
        ],
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          t('Signed in as {name}', {
            'name': user['displayName'] ?? user['email'] ?? '',
          }),
          style: TextStyle(color: palette.ink, fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 6,
          children: [
            FilledButton.icon(
              key: const ValueKey('cloud-sync'),
              onPressed: _busy ? null : () => _run(cloud.syncNow),
              icon: const Icon(Icons.sync_rounded),
              label: Text(t('Sync now')),
            ),
            OutlinedButton(
              key: const ValueKey('cloud-backup-codes'),
              onPressed: _busy
                  ? null
                  : () => _run(() async {
                      final status = await cloud.backupCodes();
                      if (!context.mounted) return null;
                      await showDialog<void>(
                        context: context,
                        builder: (_) => BackupCodesStatus(
                          ui: ui,
                          unused: status['unused'] as int? ?? 0,
                        ),
                      );
                      return null;
                    }),
              child: Text(t('Backup codes')),
            ),
            OutlinedButton(
              onPressed: _busy
                  ? null
                  : () => _run(() async {
                      final list = await cloud.devices();
                      setState(() => _devices = list);
                      return null;
                    }),
              child: Text(t('Devices')),
            ),
            TextButton(
              key: const ValueKey('cloud-sign-out'),
              onPressed: _busy ? null : () => _run(() async {
                await cloud.signOut();
                return null;
              }),
              child: Text(t('Sign out')),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: _approve,
                decoration: InputDecoration(
                  labelText: t('Approve a device code'),
                  isDense: true,
                ),
              ),
            ),
            if (ui.phone != null)
              IconButton(
                key: const ValueKey('cloud-scan-pairing'),
                onPressed: _busy
                    ? null
                    : () => _run(() async {
                        try {
                          final text = await ui.phone!.scanQr(pairing: true);
                          // Signing in another device stays a second, visible
                          // step: the code is filled in, not approved.
                          if (text != null) _approve.text = pairingCode(text);
                          return null;
                        } on FormatException {
                          return t('This QR code is not a Breeze sign-in code.');
                        } on PlatformException catch (e) {
                          return e.message ?? t('Could not scan QR code.');
                        }
                      }),
                icon: const Icon(Icons.qr_code_scanner_rounded),
                tooltip: t('Scan QR code'),
              ),
            TextButton(
              key: const ValueKey('cloud-approve'),
              onPressed: _busy
                  ? null
                  : () => _run(() async {
                      await cloud.approvePairing(pairingCode(_approve.text));
                      _approve.clear();
                      return t('Device approved.');
                    }),
              child: Text(t('Approve')),
            ),
          ],
        ),
        for (final d in _devices)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(
              '• ${d['deviceName'] ?? d['name'] ?? d['id']} (${d['platform'] ?? ''})',
              style: TextStyle(color: palette.ink, fontSize: 12.5),
            ),
          ),
        ...status,
      ],
    );
  }
}

class _ProfilePanel extends StatefulWidget {
  final BreezePalette palette;
  const _ProfilePanel({required this.palette});

  @override
  State<_ProfilePanel> createState() => _ProfilePanelState();
}

class _ProfilePanelState extends State<_ProfilePanel> {
  final _path = TextEditingController();
  String? _message;

  @override
  void dispose() {
    _path.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ui = BreezeScope.of(context);
    final cloud = ui.cloud;
    final palette = widget.palette;
    if (cloud == null) return const SizedBox.shrink();
    Future<void> run(Future<String> Function() f) async {
      try {
        final note = await f();
        if (mounted) setState(() => _message = note);
      } catch (e) {
        if (mounted) setState(() => _message = '$e');
      }
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          t('Export your playlists, likes and history to a file, or restore one.'),
          style: TextStyle(color: palette.inkMuted, fontSize: 12.5),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          children: [
            FilledButton.tonal(
              key: const ValueKey('profile-export'),
              onPressed: () => run(() async {
                if (ui.phone case final phone?) {
                  final day = DateTime.now().toIso8601String().substring(0, 10);
                  final saved = await phone.saveFile(
                    'breeze-profile-$day.json',
                    'application/json',
                    await cloud.profileBytes(),
                  );
                  return saved == null ? '' : t('Profile saved.');
                }
                final path = await cloud.exportProfile();
                return t('Saved to {path}', {'path': path});
              }),
              child: Text(t('Export profile')),
            ),
          ],
        ),
        if (ui.phone case final phone?)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: OutlinedButton.icon(
              key: const ValueKey('profile-import-pick'),
              onPressed: () => run(() async {
                final path = await phone.pickBackup();
                if (path == null) return '';
                await cloud.importProfile(path);
                return t('Profile imported.');
              }),
              icon: const Icon(Icons.file_open_rounded),
              label: Text(t('Import from a Breeze backup file')),
            ),
          )
        else
          Row(
          children: [
            Expanded(
              child: TextField(
                key: const ValueKey('profile-import-path'),
                controller: _path,
                decoration: InputDecoration(
                  labelText: t('Backup file path'),
                  isDense: true,
                ),
              ),
            ),
            TextButton(
              key: const ValueKey('profile-import'),
              onPressed: () => run(() async {
                await cloud.importProfile(_path.text.trim());
                return t('Profile imported.');
              }),
              child: Text(t('Import')),
            ),
          ],
        ),
        if (_message?.isNotEmpty ?? false)
          Text(
            _message!,
            key: const ValueKey('profile-message'),
            style: TextStyle(color: palette.inkMuted, fontSize: 12.5),
          ),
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
