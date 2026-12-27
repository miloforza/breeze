import 'dart:async';
import 'package:flutter/material.dart';
import '../i18n/i18n.dart';
import '../state/breeze_scope.dart';
import '../state/computer_updates.dart';
import '../state/phone_actions.dart';
import '../state/phone_updates.dart';
import '../state/ui_controller.dart';
import '../theme/glass_surface.dart';
import '../theme/tokens.dart';

/// What the updater is doing, in words, or null when there is nothing to say.
String? updateText(ComputerUpdates updates) {
  final version = {'app': 'Breeze', 'version': updates.version};
  return switch (updates.phase) {
    ComputerUpdatePhase.idle => null,
    ComputerUpdatePhase.checking => t('Looking for updates…'),
    ComputerUpdatePhase.upToDate => t('{app} is up to date.', version),
    ComputerUpdatePhase.checkFailed => t('Could not check for updates.'),
    ComputerUpdatePhase.available => t(
      '{app} {version} is available.',
      version,
    ),
    ComputerUpdatePhase.downloading => t('Downloading update… {percent}%', {
      'percent': (updates.progress * 100).round(),
    }),
    ComputerUpdatePhase.ready =>
      updates.reopens
          ? t('{app} {version} is ready.', version)
          : t(
              '{app} {version} is in place. Close Breeze and open it again.',
              version,
            ),
    ComputerUpdatePhase.installing => t('Installing update…'),
    ComputerUpdatePhase.notInstalled => t(
      'Your system did not install the update.',
    ),
    ComputerUpdatePhase.damaged => t(
      'The download did not pass verification. Try again.',
    ),
    ComputerUpdatePhase.failed => t(
      'The update could not be downloaded. Try again.',
    ),
  };
}

/// The one thing to do next, or null while there is only waiting.
({String label, VoidCallback run})? updateAction(ComputerUpdates updates) =>
    switch (updates.phase) {
      ComputerUpdatePhase.checking || ComputerUpdatePhase.installing => null,
      ComputerUpdatePhase.downloading => (
        label: t('Cancel'),
        run: updates.cancel,
      ),
      ComputerUpdatePhase.available => (
        label: t(updates.installsItself ? 'Update now' : 'Download'),
        run: () => unawaited(updates.update()),
      ),
      ComputerUpdatePhase.notInstalled => (
        label: t('Download'),
        run: () => unawaited(updates.update()),
      ),
      ComputerUpdatePhase.damaged || ComputerUpdatePhase.failed => (
        label: t('Try again'),
        run: () => unawaited(updates.update()),
      ),
      ComputerUpdatePhase.ready => (
        label: t(updates.reopens ? 'Restart to update' : 'Close Breeze'),
        run: () => unawaited(updates.restart()),
      ),
      ComputerUpdatePhase.idle ||
      ComputerUpdatePhase.upToDate ||
      ComputerUpdatePhase.checkFailed => (
        label: t('Check for updates'),
        run: () => unawaited(updates.check()),
      ),
    };

const automaticUpdatesDetail =
    'Downloads new versions in the background, then you restart when you like. Off: Breeze asks before downloading.';

const automaticTvUpdatesDetail =
    'Downloads new versions in the background, then you install when you like. Off: Breeze asks before downloading.';

/// What a quiet download waits for.
String quietWaitText(PhoneUpdates? updates) => t(
  updates?.mobile ?? false ? 'Waiting for a connection…' : 'Waiting for Wi-Fi',
);

/// The same for Android, which downloads and installs updates its own way.
String phoneUpdateText(PhoneUpdates updates) {
  final version = {'app': updates.phone.appName, 'version': updates.version};
  return switch (updates.phase) {
    UpdatePhase.idle => t('{app} {version} is available.', version),
    UpdatePhase.waiting => t('Waiting for a connection…'),
    UpdatePhase.downloading => t('Downloading update… {percent}%', {
      'percent': (updates.progress * 100).round(),
    }),
    UpdatePhase.ready => t('{app} {version} is ready to install.', version),
    UpdatePhase.damaged => t(
      'The download did not pass verification. Try again.',
    ),
    UpdatePhase.failed => t('The update could not be downloaded. Try again.'),
  };
}

({String label, VoidCallback run}) phoneUpdateAction(PhoneUpdates updates) =>
    switch (updates.phase) {
      UpdatePhase.waiting || UpdatePhase.downloading => (
        label: t('Cancel'),
        run: () => unawaited(updates.cancel()),
      ),
      final phase => (
        label: t(switch (phase) {
          UpdatePhase.ready => 'Install update',
          UpdatePhase.damaged || UpdatePhase.failed => 'Try again',
          _ => 'Update now',
        }),
        run: () => unawaited(updates.update()),
      ),
    };

/// What the card shows; [progress] is null while there is none to show.
typedef _Notice = ({
  bool wanted,
  String text,
  ({String label, VoidCallback run})? action,
  bool running,
  double? progress,
  VoidCallback later,
});

/// A small glass card that slides in when a computer or phone has a newer
/// Breeze to get. Everything behind it stays usable and the music plays on.
class BreezeUpdateNotice extends StatelessWidget {
  const BreezeUpdateNotice({super.key});

  @override
  Widget build(BuildContext context) {
    final ui = BreezeScope.of(context);
    final computer = ui.updates, phone = ui.phoneUpdates;
    final Listenable? updates = computer ?? phone;
    if (updates == null) return const SizedBox.shrink();
    return ListenableBuilder(
      listenable: updates,
      builder: (context, _) {
        final notice = computer != null ? _computer(computer) : _phone(phone!);
        final visible =
            notice.wanted &&
            ui.activeSheet == null &&
            ui.opening == null &&
            ui.headsetCandidates.isEmpty;
        final top = MediaQuery.paddingOf(context).top + 14;
        final still = BreezeTokens.isReducedMotion(context);
        return TweenAnimationBuilder<double>(
          tween: Tween(begin: 0, end: visible ? 1 : 0),
          duration: BreezeTokens.motion(context, BreezeTokens.sheetDuration),
          curve: visible ? BreezeTokens.springCurve : Curves.easeInCubic,
          builder: (context, shown, card) => shown <= 0.001
              ? const SizedBox.shrink()
              : Stack(
                  children: [
                    // Moved by layout, so the glass keeps bending what is
                    // behind.
                    Positioned(
                      top: still ? top : top - (1 - shown) * 180,
                      left: 12,
                      right: 12,
                      child: IgnorePointer(ignoring: !visible, child: card),
                    ),
                  ],
                ),
          child: Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: _card(ui, notice),
            ),
          ),
        );
      },
    );
  }

  static _Notice _computer(ComputerUpdates updates) => (
    wanted: updates.noticed,
    text: updateText(updates) ?? '',
    action: updateAction(updates),
    running: updates.phase == ComputerUpdatePhase.downloading,
    progress: updates.progress,
    later: updates.later,
  );

  static _Notice _phone(PhoneUpdates updates) => (
    wanted: updates.noticed,
    text: phoneUpdateText(updates),
    action: phoneUpdateAction(updates),
    running: updates.running,
    progress: updates.phase == UpdatePhase.waiting ? null : updates.progress,
    later: updates.later,
  );

  Widget _card(BreezeUiController ui, _Notice notice) {
    final palette = ui.palette, action = notice.action;
    return Semantics(
      liveRegion: !notice.running,
      container: true,
      child: BreezeGlassSurface(
        key: const ValueKey('update-notice'),
        borderRadius: BorderRadius.circular(24),
        appearance: ui.glassAppearance,
        themeMode: ui.themeMode,
        elevatedSheet: true,
        padding: const EdgeInsets.fromLTRB(14, 8, 8, 8),
        child: Material(
          type: MaterialType.transparency,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  Icon(Icons.system_update_alt_rounded, color: palette.accent),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      notice.text,
                      style: TextStyle(
                        color: palette.ink,
                        fontSize: 13.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  if (action != null)
                    TextButton(
                      key: const ValueKey('update-action'),
                      onPressed: action.run,
                      style: TextButton.styleFrom(
                        foregroundColor: palette.accent,
                        textStyle: const TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      child: Text(action.label),
                    ),
                  IconButton(
                    key: const ValueKey('update-later'),
                    visualDensity: VisualDensity.compact,
                    tooltip: t('Later'),
                    onPressed: notice.later,
                    icon: Icon(
                      Icons.close_rounded,
                      size: 18,
                      color: palette.inkMuted,
                    ),
                  ),
                ],
              ),
              if (notice.running)
                Padding(
                  padding: const EdgeInsets.fromLTRB(0, 6, 6, 4),
                  child: LinearProgressIndicator(
                    value: notice.progress,
                    color: palette.accent,
                    backgroundColor: palette.hairline,
                    borderRadius: BorderRadius.circular(4),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The same in Settings.
class UpdateSettings extends StatelessWidget {
  final ComputerUpdates updates;
  final BreezePalette palette;
  const UpdateSettings({
    super.key,
    required this.updates,
    required this.palette,
  });

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: updates,
    builder: (context, _) {
      final action = updateAction(updates), text = updateText(updates);
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          OutlinedButton.icon(
            key: const ValueKey('settings-update'),
            onPressed: action?.run,
            icon: const Icon(Icons.system_update_alt_rounded, size: 18),
            label: Text(action?.label ?? t('Check for updates')),
          ),
          if (updates.installsItself)
            SwitchListTile(
              key: const ValueKey('settings-automatic-updates'),
              contentPadding: EdgeInsets.zero,
              value: updates.automatic,
              onChanged: (on) => updates.automatic = on,
              title: Text(
                t('Automatic updates'),
                style: TextStyle(color: palette.ink, fontSize: 14),
              ),
              subtitle: Text(
                t(automaticUpdatesDetail),
                style: TextStyle(color: palette.inkMuted, fontSize: 12),
              ),
            ),
          if (updates.phase == ComputerUpdatePhase.downloading)
            Padding(
              padding: const EdgeInsets.only(top: 10),
              child: LinearProgressIndicator(
                value: updates.progress,
                color: palette.accent,
                backgroundColor: palette.hairline,
              ),
            ),
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              text ??
                  t(
                    updates.installsItself
                        ? 'Breeze looks for new versions by itself and installs them when you say so.'
                        : 'Breeze looks for new versions by itself and opens the download for you.',
                  ),
              key: const ValueKey('settings-update-note'),
              style: TextStyle(color: palette.inkMuted, fontSize: 12.5),
            ),
          ),
        ],
      );
    },
  );
}
