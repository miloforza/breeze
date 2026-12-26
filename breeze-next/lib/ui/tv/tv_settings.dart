import 'dart:async';
import 'package:flutter/material.dart';
import '../../src/account.dart' show CloudError;
import '../../src/json.dart';
import '../../src/playback.dart' show Quality;
import '../../src/scrobble.dart';
import '../components/account_sheet.dart' show deviceName, deviceSeen;
import '../components/profile_avatar.dart';
import '../components/region_options.dart';
import '../components/scrobble_sheet.dart' show scrobbleStatus;
import '../components/whats_new.dart' show supportBreeze;
import '../i18n/i18n.dart';
import '../shells/tv_shell.dart';
import '../state/breeze_scope.dart';
import '../state/phone_actions.dart';
import '../state/ui_controller.dart';
import '../theme/accent.dart';
import '../theme/opening_style.dart';
import '../theme/tokens.dart';
import 'tv_browse.dart';
import 'tv_focus.dart';
import '../../src/interests.dart' show discoveryOptions;
import 'tv_widgets.dart';

/// Settings that matter on a television, one per row.
class TvSettings extends StatefulWidget {
  const TvSettings({super.key});

  @override
  State<TvSettings> createState() => _TvSettingsState();
}

class _TvSettingsState extends State<TvSettings> {
  AppUpdate? _update;
  String? _updateNote, _cloudNote;
  bool _busy = false;

  Future<void> _run(Future<void> Function() action, String failed) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _updateNote = null;
    });
    try {
      await action();
    } catch (_) {
      if (mounted) setState(() => _updateNote = t(failed));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _check(PhoneActions phone) => _run(() async {
    final update = await phone.checkUpdate();
    if (!mounted) return;
    setState(() {
      _update = update;
      _updateNote = update == null
          ? t('{app} is up to date.', {'app': phone.appName})
          : null;
    });
  }, 'Could not check for updates.');

  Future<void> _sync(BreezeUiController ui) async {
    setState(() => _cloudNote = t('Syncing…'));
    String note;
    try {
      note = t(await ui.cloud!.syncNow());
    } on CloudError catch (e) {
      note = t(e.message);
    } catch (_) {
      note = t('Could not sync right now.');
    }
    if (mounted) setState(() => _cloudNote = note);
  }

  /// The signed-in devices; choosing another one offers to sign it out.
  Future<void> _devices(BreezeUiController ui, BreezeTvShellState shell) async {
    final List<Json> found;
    try {
      found = await ui.cloud!.devices();
    } catch (_) {
      return ui.showToast(t('Could not reach Breeze Cloud. Try again.'));
    }
    if (!mounted) return;
    shell.choose(
      TvChoice(t('Your devices'), [
        for (final d in found)
          (
            id: '${d['id']}',
            label: '${deviceName(d)} · ${deviceSeen(d)}',
            selected: d['current'] == true,
            run: () {
              if (d['current'] != true) _leave(ui, shell, d);
            },
          ),
      ], subtitle: t('Choose one to sign it out.')),
    );
  }

  void _leave(BreezeUiController ui, BreezeTvShellState shell, Json d) =>
      shell.choose(
        TvChoice(t('Sign out {name}?', {'name': deviceName(d)}), [
          (id: 'no', label: t('Cancel'), selected: false, run: () {}),
          (
            id: 'yes',
            label: t('Sign out'),
            selected: false,
            run: () => unawaited(
              ui.cloud!
                  .removeDevice('${d['id']}')
                  .then(
                    (_) => ui.showToast(
                      t('{name} is signed out.', {'name': deviceName(d)}),
                    ),
                    onError: (Object _) =>
                        ui.showToast(t('Could not sign out.')),
                  ),
            ),
          ),
        ]),
      );

  @override
  Widget build(BuildContext context) {
    final ui = BreezeScope.of(context), shell = TvShellScope.of(context);
    final phone = ui.phone;

    Widget pick<T>(
      String id,
      IconData icon,
      String title,
      List<(T, String)> options,
      T selected,
      ValueChanged<T> onSelect, {
      String tag = '',
    }) => TvTile(
      key: ValueKey('tv-settings-$id'),
      tag: tag,
      icon: icon,
      title: t(title),
      value: t(
        options.where((o) => o.$1 == selected).firstOrNull?.$2 ?? '$selected',
      ),
      onSelect: () => shell.choose(
        TvChoice(t(title), [
          for (final (value, label) in options)
            (
              id: label,
              label: t(label),
              selected: value == selected,
              run: () => onSelect(value),
            ),
        ]),
      ),
    );
    Widget toggle(
      String id,
      IconData icon,
      String title,
      bool on,
      ValueChanged<bool> onChanged, [
      String? note,
    ]) => TvTile(
      key: ValueKey('tv-settings-$id'),
      icon: icon,
      title: t(title),
      subtitle: note == null ? null : t(note),
      on: on,
      onSelect: () => onChanged(!on),
    );
    Widget heading(String text) => Padding(
      padding: const EdgeInsets.fromLTRB(4, 20, 0, 6),
      child: TvText.heading(t(text)),
    );

    final signedIn = ui.cloudUser != null;
    final rows = <Widget>[
      TvText.title(t('Settings')),
      heading('Breeze Cloud'),
      if (!signedIn)
        TvTile(
          key: const ValueKey('tv-settings-signin'),
          tag: tvEntry,
          icon: Icons.qr_code_2_rounded,
          title: t('Sign in with your phone'),
          subtitle: t('Scan a code. No typing with the remote.'),
          onSelect: () => ui.openSheet(BreezeSheetType.signIn),
        )
      else ...[
        TvTile(
          key: const ValueKey('tv-settings-account'),
          tag: tvEntry,
          leading: BreezeProfileAvatar(
            avatarPath: ui.profileAvatarPath,
            avatarUrl: ui.cloudAvatarUrl,
            displayName: ui.displayProfileName,
            size: 52,
            palette: ui.palette,
          ),
          title: ui.displayProfileName.isEmpty
              ? t('Breeze account')
              : ui.displayProfileName,
          subtitle: '${ui.cloudUser?['email'] ?? ''}',
          onSelect: () => unawaited(_devices(ui, shell)),
        ),
        TvTile(
          key: const ValueKey('tv-settings-sync'),
          icon: Icons.cloud_sync_outlined,
          title: t('Sync now'),
          subtitle:
              _cloudNote ??
              t('Your library, playlists and picture sync across devices.'),
          onSelect: () => unawaited(_sync(ui)),
        ),
        TvTile(
          key: const ValueKey('tv-settings-devices'),
          icon: Icons.devices_rounded,
          title: t('Your devices'),
          subtitle: t('See where you are signed in.'),
          onSelect: () => unawaited(_devices(ui, shell)),
        ),
        TvTile(
          key: const ValueKey('tv-settings-signout'),
          icon: Icons.logout_rounded,
          title: t('Sign out'),
          onSelect: () => shell.choose(
            TvChoice(t('Sign out'), [
              (id: 'no', label: t('Cancel'), selected: false, run: () {}),
              (
                id: 'yes',
                label: t('Sign out'),
                selected: false,
                run: () => unawaited(
                  ui.cloud!.signOut().catchError(
                    (Object _) => ui.showToast(t('Could not sign out.')),
                  ),
                ),
              ),
            ]),
          ),
        ),
      ],
      heading('Appearance'),
      pick<String>(
        'language',
        Icons.language_rounded,
        'App language',
        languageOptions,
        ui.languagePreference,
        ui.setLanguage,
      ),
      pick<String>(
        'region',
        Icons.public_rounded,
        'Music region',
        musicRegionOptions(),
        ui.musicRegion,
        ui.setMusicRegion,
      ),
      pick<BreezeThemeMode?>(
        'theme',
        Icons.dark_mode_outlined,
        'Theme',
        const [
          (null, 'System'),
          (BreezeThemeMode.light, 'Light'),
          (BreezeThemeMode.dark, 'Dark'),
          (BreezeThemeMode.oled, 'OLED'),
        ],
        ui.followSystem ? null : ui.themeMode,
        (mode) =>
            mode == null ? ui.setFollowSystem(true) : ui.setThemeMode(mode),
      ),
      pick<BreezeAccent>(
        'accent',
        Icons.palette_outlined,
        'Accent color',
        [for (final a in BreezeAccent.values) (a, a.label)],
        ui.accent,
        ui.setAccent,
      ),
      pick<GlassAppearance>(
        'glass',
        Icons.blur_on_rounded,
        'Glass style',
        const [
          (GlassAppearance.clearGlass, 'Clear Glass'),
          (GlassAppearance.frosted, 'Frosted'),
          (GlassAppearance.solidOled, 'Solid OLED'),
        ],
        ui.glassAppearance,
        ui.setGlassAppearance,
      ),
      pick<String>(
        'opening',
        Icons.animation_rounded,
        'Opening animation',
        [for (final e in OpeningStyle.labels.entries) (e.key, e.value)],
        ui.openingAnimation,
        ui.setOpeningAnimation,
      ),
      if (ui.movingCoverView != null)
        toggle(
          'moving-covers',
          Icons.motion_photos_on_outlined,
          'Animated covers',
          ui.movingCovers,
          ui.setMovingCovers,
          'Moves the covers of some albums. Uses more memory; best left off on a small TV box.',
        ),
      heading('Playback'),
      pick<Quality>(
        'quality',
        Icons.high_quality_outlined,
        'Streaming quality',
        const [
          (Quality.low, 'Low'),
          (Quality.medium, 'Medium'),
          (Quality.high, 'High'),
          (Quality.ultra, 'Ultra'),
        ],
        ui.quality,
        ui.setQuality,
      ),
      TvTile(
        key: const ValueKey('tv-settings-sound'),
        icon: Icons.equalizer_rounded,
        title: t('EQ & Spatial Sound'),
        onSelect: () => ui.openSheet(BreezeSheetType.eq),
      ),
      pick<int>(
        'crossfade',
        Icons.compare_arrows_rounded,
        'Crossfade',
        const [(0, 'Off'), (2, '2 s'), (4, '4 s'), (6, '6 s')],
        ui.crossfadeSeconds,
        ui.setCrossfade,
      ),
      toggle(
        'autoplay',
        Icons.all_inclusive_rounded,
        'AutoPlay',
        ui.localTimeline.autoplay,
        (_) => ui.toggleLocalAutoplay(),
      ),
      toggle(
        'normalize',
        Icons.volume_down_rounded,
        'Volume normalization',
        ui.normalizeVolume,
        ui.setNormalizeVolume,
      ),
      toggle(
        'skip',
        Icons.fast_forward_rounded,
        'Skip parts without music',
        ui.skipSegments,
        ui.setSkipSegments,
        'Also sponsors in podcasts from YouTube. Uses SponsorBlock.',
      ),
      toggle(
        'block-ai',
        Icons.smart_toy_outlined,
        'Block AI music',
        ui.blockAi,
        ui.setBlockAi,
        'Artist data by Soul Over AI (souloverai.com), CC BY 4.0, modified.',
      ),
      heading('Suggestions'),
      pick<String>(
        'discovery',
        Icons.explore_outlined,
        'How adventurous?',
        discoveryOptions,
        ui.library.discovery,
        ui.setDiscovery,
      ),
      toggle(
        'personalized',
        Icons.auto_awesome_outlined,
        'Personalized suggestions',
        ui.library.personalized,
        ui.setPersonalized,
        'Learns from your likes and listening.',
      ),
      TvTile(
        key: const ValueKey('tv-settings-clear-history'),
        icon: Icons.delete_sweep_outlined,
        title: t('Clear listening history'),
        onSelect: () => shell.choose(
          TvChoice(
            t('Clear listening history'),
            [
              (id: 'no', label: t('Cancel'), selected: true, run: () {}),
              (
                id: 'clear',
                label: t('Clear'),
                selected: false,
                run: () => ui.clearData(listening: true),
              ),
            ],
            subtitle: t(
              signedIn
                  ? 'Clears it on every device signed in to your account.'
                  : 'Only this device.',
            ),
          ),
        ),
      ),
      heading('Lyrics'),
      toggle(
        'word-lyrics',
        Icons.lyrics_outlined,
        'Word-by-word lyrics',
        ui.wordLyrics,
        ui.setWordLyrics,
        'Words light up as they are sung, where a song has them.',
      ),
      toggle(
        'romanize',
        Icons.abc_rounded,
        'Show romanization',
        ui.romanizeLyrics,
        ui.setRomanizeLyrics,
        'Experimental. For lyrics in Japanese, Korean and other scripts.',
      ),
      toggle(
        'translate',
        Icons.translate_rounded,
        'Show translation',
        ui.translateLyrics,
        ui.setTranslateLyrics,
        'Lyrics are sent to Google Translate, without anything about you.',
      ),
      if (ui.scrobbler case final scrobbler?) ...[
        heading('Connections'),
        for (final s in ScrobbleService.values) ...[
          TvTile(
            key: ValueKey('tv-settings-${s.name}'),
            icon: Icons.history_rounded,
            title: s.label,
            subtitle: scrobbler.connected(s)
                ? scrobbleStatus(scrobbler, s)
                : t('Adds the songs you play to your listening history there.'),
            on: scrobbler.enabled(s),
            onSelect: () => ui.setScrobbling(s, !scrobbler.enabled(s)),
          ),
          if (scrobbler.connected(s))
            TvTile(
              key: ValueKey('tv-settings-${s.name}-disconnect'),
              icon: Icons.link_off_rounded,
              title: '${t('Disconnect')} · ${s.label}',
              onSelect: () => ui.disconnectScrobbling(s),
            ),
        ],
      ],
      if (ui.categoriesUnlocked) ...[
        heading('Categories'),
        for (final (id, label) in breezeModes)
          toggle(
            'mode-$id',
            Icons.category_outlined,
            label,
            ui.modeEnabled(id),
            (on) => ui.setModeEnabled(id, on),
          ),
      ],
      heading('About'),
      TvTile(
        key: const ValueKey('tv-settings-whats-new'),
        icon: Icons.auto_awesome_rounded,
        title: t("What's new"),
        onSelect: ui.openNews,
      ),
      TvTile(
        key: const ValueKey('tv-settings-support'),
        icon: Icons.local_cafe_rounded,
        title: t('Support Breeze'),
        subtitle: t(
          'Breeze is free. A coffee on Ko-fi keeps it blowing.',
        ),
        onSelect: () => supportBreeze(ui),
      ),
      if (phone != null) ...[
        heading('Help & updates'),
        ValueListenableBuilder(
          valueListenable: phone.updateStatus,
          builder: (context, status, _) => _updates(phone, status),
        ),
        TvTile(
          key: const ValueKey('tv-settings-report'),
          icon: Icons.bug_report_outlined,
          title: t('Report a problem'),
          subtitle: t(
            'Links, sign-in details, emails and addresses are removed first.',
          ),
          onSelect: () => shell.choose(
            TvChoice(
              t('Report a problem'),
              [
                (id: 'no', label: t('Cancel'), selected: true, run: () {}),
                (
                  id: 'send',
                  label: t('Send report'),
                  selected: false,
                  run: () => unawaited(_report(ui, phone)),
                ),
              ],
              subtitle: t(
                'Sends what Breeze was doing and its recent log to Breeze.',
              ),
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 14, 0, 0),
          child: TvText.small('${phone.appName} ${phone.version} · Android TV'),
        ),
      ],
    ];
    return TvPageList(
      key: const ValueKey('tv-settings'),
      id: 'settings',
      count: rows.length,
      builder: (context, i) => TvInset(child: rows[i]),
    );
  }

  Widget _updates(PhoneActions phone, UpdateStatus status) {
    final update = _update;
    final (title, note, run) = switch (status.phase) {
      UpdatePhase.waiting => (
        t('Cancel'),
        t('Waiting for a connection…'),
        phone.cancelUpdate,
      ),
      UpdatePhase.downloading => (
        t('Cancel'),
        t('Downloading update… {percent}%', {
          'percent': (status.progress * 100).round(),
        }),
        phone.cancelUpdate,
      ),
      UpdatePhase.ready => (
        t('Install update'),
        t('{app} {version} is ready to install.', {
          'app': phone.appName,
          'version': status.version,
        }),
        phone.installUpdate,
      ),
      _ when update != null => (
        t('Download update'),
        t('{app} {version} is available.', {
          'app': phone.appName,
          'version': update.version,
        }),
        () => phone.startUpdate(update),
      ),
      _ => (t('Check for updates'), null, null),
    };
    return TvTile(
      key: const ValueKey('tv-settings-update'),
      icon: Icons.system_update_rounded,
      title: title,
      subtitle: _updateNote ?? note,
      onSelect: () => unawaited(
        run == null
            ? _check(phone)
            : _run(run, 'The update could not be downloaded. Try again.'),
      ),
    );
  }

  Future<void> _report(BreezeUiController ui, PhoneActions phone) async {
    ui.showToast(t('Sending…'));
    try {
      final reference = await phone.sendReport({
        ...await phone.reportDetails(),
        'description': 'Sent from Android TV settings.',
      });
      ui.showToast(
        t('Reference: {reference}', {'reference': reference}),
        stays: const Duration(seconds: 12),
      );
    } catch (_) {
      ui.showToast(t('Could not send the report. Try again.'));
    }
  }
}
