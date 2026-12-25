import 'dart:async';
import 'package:flutter/material.dart';
import '../../src/playback.dart';
import '../components/glass_menu.dart';
import '../../src/scrobble.dart';
import '../components/phone_settings.dart';
import '../components/profile_avatar.dart';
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
/// and profile backup, each opened by its title. The account has a window of
/// its own.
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

    Widget section(
      String id,
      IconData icon,
      String title,
      String about,
      List<Widget> Function() children, {
      Key? key,
    }) => _Section(
      key: key,
      id: id,
      icon: icon,
      title: title,
      about: about,
      palette: palette,
      open: ui.openSettings.contains(id),
      onToggle: () => ui.toggleSettings(id),
      children: children,
    );

    Widget row(String label, Widget control) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        children: [
          Expanded(
            child: Text(
              label,
              style: TextStyle(color: palette.ink, fontSize: 13.5),
            ),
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
        _AccountCard(palette: palette),
        section(
          'language',
          Icons.language_rounded,
          t('Language'),
          t('App language and music region'),
          () => [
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
          ],
        ),
        section(
          'appearance',
          Icons.palette_outlined,
          t('Appearance'),
          t('Theme, colors and glass'),
          () => [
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
                t(
                  'Some albums have a cover that moves, shown in the big player. The song’s name is looked up on Apple Music, and each clip takes about 2 MB once.',
                ),
                ui.movingCovers,
                ui.setMovingCovers,
              ),
            choice<String>(
              t('Opening animation'),
              'settings-opening',
              [for (final s in OpeningStyle.all) (s, OpeningStyle.labels[s]!)],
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
          ],
        ),
        section(
          'playback',
          Icons.play_circle_outline_rounded,
          t('Playback'),
          t('Quality, crossfade and blocked artists'),
          () => [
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
              t(
                'Keeps songs marked as made with AI out of AutoPlay, radio and Home. Artist data by Soul Over AI (souloverai.com), CC BY 4.0, modified.',
              ),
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
          ],
        ),
        section(
          'lyrics',
          Icons.lyrics_outlined,
          t('Lyrics'),
          t('Word by word, romanization and translation'),
          () => [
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
              t(
                'Experimental. For lyrics in Japanese, Korean and other scripts.',
              ),
              ui.romanizeLyrics,
              ui.setRomanizeLyrics,
            ),
            option(
              'settings-lyric-translate',
              t('Show translation'),
              t(
                'Lyrics are sent to Google Translate, without anything about you.',
              ),
              ui.translateLyrics,
              ui.setTranslateLyrics,
            ),
          ],
        ),
        section(
          'suggestions',
          Icons.auto_awesome_outlined,
          t('Suggestions'),
          t('Your interests and what Breeze learns'),
          key: const ValueKey('settings-suggestions'),
          () => [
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
          ],
        ),
        section(
          'downloads',
          Icons.download_outlined,
          t('Downloads & storage'),
          t('Offline music and the space it takes'),
          () => [
            BreezeStorageOptions(palette: palette),
            if (ui.onChooseDownloadFolder != null)
              _DownloadFolder(palette: palette),
          ],
        ),
        if (ui.scrobbler != null || ui.onDiscordChanged != null)
          section(
            'connections',
            Icons.link_rounded,
            t('Connections'),
            t('Share what you play with other services'),
            () => [
              if (ui.scrobbler case final scrobbler?) ...[
                Text(
                  t(
                    'Scrobbling adds every song you play to your own listening history on these sites. Radio, podcasts and recitations are left out.',
                  ),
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
              ],
              if (ui.onDiscordChanged != null)
                option(
                  'settings-discord',
                  'Discord Rich Presence',
                  t(
                    'Shows the song you play on your Discord profile. Discord must be open on this computer.',
                  ),
                  ui.discordPresence,
                  ui.setDiscordPresence,
                ),
            ],
          ),
        if (ui.categoriesUnlocked)
          section(
            'categories',
            Icons.category_outlined,
            t('Categories'),
            t('Choose which listening categories appear in Breeze.'),
            key: const ValueKey('settings-categories'),
            () => [
              for (final (mode, label) in breezeModes)
                row(
                  t(label),
                  Switch(
                    key: ValueKey('settings-mode-$mode'),
                    value: ui.modeEnabled(mode),
                    onChanged: (v) => ui.setModeEnabled(mode, v),
                  ),
                ),
            ],
          ),
        section(
          'backup',
          Icons.save_outlined,
          t('Backup'),
          t('Save your library to a file, or restore it'),
          () => [_ProfilePanel(palette: palette)],
        ),
        if (ui.phone case final phone? when phone is! ApplePhone) ...[
          section(
            'phone',
            Icons.phone_android_rounded,
            t('Phone'),
            t('Lock-screen player and permissions'),
            () => [PhoneOptions(phone: phone, palette: palette)],
          ),
          section(
            'help',
            Icons.help_outline_rounded,
            t('Help & updates'),
            t('Check for updates or report a problem'),
            () => [PhoneSupport(phone: phone, palette: palette)],
          ),
        ],
        section(
          'about',
          Icons.info_outline_rounded,
          t('About'),
          t('What’s new and supporting Breeze'),
          key: const ValueKey('settings-about'),
          () => [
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
          ],
        ),
        Center(
          child: Text(
            ui.phone == null
                ? 'Breeze 0.1.18'
                : '${ui.phone!.appName} ${ui.phone!.version}',
            style: TextStyle(color: palette.inkMuted, fontSize: 12),
          ),
        ),
      ],
    );
  }
}

/// Who is signed in, and the way to the account window.
class _AccountCard extends StatelessWidget {
  final BreezePalette palette;
  const _AccountCard({required this.palette});

  @override
  Widget build(BuildContext context) {
    final ui = BreezeScope.of(context), user = ui.cloudUser;
    final muted = TextStyle(color: palette.inkMuted, fontSize: 12.5);
    return Card(
      elevation: 0,
      clipBehavior: Clip.antiAlias,
      color: palette.surface,
      margin: const EdgeInsets.only(bottom: 14),
      shape: _shape(palette),
      child: InkWell(
        key: const ValueKey('settings-account'),
        onTap: ui.cloud == null
            ? null
            : () => ui.openSheet(
                user == null ? BreezeSheetType.signIn : BreezeSheetType.account,
              ),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Row(
            children: [
              BreezeProfileAvatar(
                avatarPath: ui.profileAvatarPath,
                avatarUrl: ui.cloudAvatarUrl,
                displayName: ui.displayProfileName,
                size: 46,
                palette: palette,
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      user == null
                          ? t('Sign in or create account')
                          : ui.displayProfileName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: palette.ink,
                        fontSize: 16,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      ui.cloud == null
                          ? t('Breeze Cloud is not configured.')
                          : user != null
                          ? t('Devices, backup codes, password and sync')
                          : ui.accountMessage ??
                                t(
                                  'Sign in to sync your library & playlists. Photos stay on this device.',
                                ),
                      style: muted,
                    ),
                  ],
                ),
              ),
              Icon(Icons.chevron_right_rounded, color: palette.inkMuted),
            ],
          ),
        ),
      ),
    );
  }
}

ShapeBorder _shape(BreezePalette palette) => RoundedRectangleBorder(
  borderRadius: BorderRadius.circular(16),
  side: BorderSide(color: palette.hairline),
);

/// One part of Settings: its title opens and closes it.
class _Section extends StatelessWidget {
  final String id, title, about;
  final IconData icon;
  final BreezePalette palette;
  final bool open;
  final VoidCallback onToggle;
  final List<Widget> Function() children;
  const _Section({
    super.key,
    required this.id,
    required this.icon,
    required this.title,
    required this.about,
    required this.palette,
    required this.open,
    required this.onToggle,
    required this.children,
  });

  @override
  Widget build(BuildContext context) {
    final duration = BreezeTokens.motion(
      context,
      const Duration(milliseconds: 240),
    );
    return Card(
      elevation: 0,
      clipBehavior: Clip.antiAlias,
      color: palette.surface,
      margin: const EdgeInsets.only(bottom: 10),
      shape: _shape(palette),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Semantics(
            button: true,
            expanded: open,
            child: InkWell(
              key: ValueKey('settings-open-$id'),
              onTap: onToggle,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 14, 12),
                child: Row(
                  children: [
                    Icon(
                      icon,
                      size: 22,
                      color: open ? palette.accent : palette.inkMuted,
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            title,
                            style: TextStyle(
                              color: palette.ink,
                              fontSize: 15,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                          Text(
                            about,
                            style: TextStyle(
                              color: palette.inkMuted,
                              fontSize: 12,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    AnimatedRotation(
                      duration: duration,
                      curve: Curves.easeOutCubic,
                      turns: open ? 0.5 : 0,
                      child: Icon(
                        Icons.expand_more_rounded,
                        color: palette.inkMuted,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          AnimatedSize(
            duration: duration,
            curve: Curves.easeOutCubic,
            alignment: Alignment.topCenter,
            child: !open
                ? const SizedBox(width: double.infinity)
                : Padding(
                    padding: const EdgeInsets.fromLTRB(16, 2, 16, 12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: children(),
                    ),
                  ),
          ),
        ],
      ),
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
          t(
            'Export your playlists, likes and history to a file, or restore one.',
          ),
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
