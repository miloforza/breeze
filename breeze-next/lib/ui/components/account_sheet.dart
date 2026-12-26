import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show PlatformException, TextInput;
import '../../src/json.dart';
import '../../src/wire.dart' show pairingCode;
import '../i18n/i18n.dart';
import '../state/breeze_scope.dart';
import '../state/ui_controller.dart';
import '../theme/tokens.dart';
import 'avatar_crop.dart';
import 'backup_codes.dart';
import 'profile_avatar.dart';

String deviceName(Json d) =>
    '${d['deviceName'] ?? d['name'] ?? t('Unnamed device')}';

/// When a signed-in device was last used.
String deviceSeen(Json d) {
  if (d['current'] == true) return t('This device');
  if (d['online'] == true) return t('Online now');
  final at = integer(d['lastUsedAt']);
  if (at <= 0) return t('Signed in');
  final ago = DateTime.now().difference(
    DateTime.fromMillisecondsSinceEpoch(at),
  );
  if (ago.inHours < 1) return t('Used in the last hour');
  if (ago.inDays < 1) {
    return countLabel(
      ago.inHours,
      'Used {count} hour ago',
      'Used {count} hours ago',
    );
  }
  return countLabel(
    ago.inDays,
    'Used {count} day ago',
    'Used {count} days ago',
  );
}

/// The Breeze Cloud account: the picture, the devices signed in to it, backup
/// codes, the password, sync and signing out.
class AccountSheet extends StatefulWidget {
  final bool loadNetworkImage;
  const AccountSheet({super.key, this.loadNetworkImage = true});

  @override
  State<AccountSheet> createState() => _AccountSheetState();
}

class _AccountSheetState extends State<AccountSheet> {
  final _pairing = TextEditingController(), _name = TextEditingController();
  final _current = TextEditingController(), _next = TextEditingController();
  late BreezeUiController _ui;
  bool _started = false, _busy = false, _password = false, _keep = false;
  bool _adding = false;
  List<Json>? _devices;
  String? _devicesProblem;

  /// The device being renamed, or about to be signed out.
  String _renaming = '', _leaving = '';

  /// What happened last, and the part of the window it belongs to.
  String? _note;
  String _noteAt = '';

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _ui = BreezeScope.of(context);
    if (_started) return;
    _started = true;
    unawaited(_load());
  }

  @override
  void dispose() {
    for (final c in [_pairing, _name, _current, _next]) {
      c.dispose();
    }
    super.dispose();
  }

  static String _reason(Object e) =>
      cloudProblem(e, 'Could not reach Breeze Cloud. Try again.');

  Future<void> _load() async {
    final cloud = _ui.cloud;
    if (cloud == null || _ui.cloudUser == null) return;
    try {
      final found = await cloud.devices();
      if (!mounted) return;
      setState(() {
        // This one first, then the ones used last.
        _devices = [
          for (final d in found)
            if (d['current'] == true) d,
          for (final d in found)
            if (d['current'] != true) d,
        ];
        _devicesProblem = null;
      });
    } catch (e) {
      if (mounted) setState(() => _devicesProblem = _reason(e));
    }
  }

  /// Runs one action at a time; what it returns, or its error, shows [at].
  Future<void> _run(String at, Future<String?> Function() action) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _note = null;
      _noteAt = at;
    });
    String? note;
    try {
      note = await action();
    } catch (e) {
      note = _reason(e);
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
      _note = note;
    });
  }

  Future<void> _rename(BreezeUiController ui, Json device) {
    final name = _name.text.trim();
    if (name.isEmpty) return Future.value();
    return _run('devices', () async {
      await ui.cloud!.renameDevice('${device['id']}', name);
      _renaming = '';
      await _load();
      return null;
    });
  }

  Future<void> _signOutDevice(BreezeUiController ui, Json device) =>
      _run('devices', () async {
        await ui.cloud!.removeDevice('${device['id']}');
        _leaving = '';
        await _load();
        return t('{name} is signed out.', {'name': deviceName(device)});
      });

  Future<void> _changePassword(BreezeUiController ui) =>
      _run('security', () async {
        if (_next.text.length < 8 || _next.text.length > 128) {
          return t('Password must be between 8 and 128 characters.');
        }
        final gone = await ui.cloud!.changePassword(
          _current.text,
          _next.text,
          keepDevices: _keep,
        );
        TextInput.finishAutofillContext();
        _current.clear();
        _next.clear();
        _password = false;
        await _load();
        // What the server did, not only what was asked.
        return _keep && gone == 0
            ? t('Password changed. Your other devices stay signed in.')
            : t('Password changed. Your other devices were signed out.');
      });

  Future<void> _scan(BreezeUiController ui) => _run('pairing', () async {
    try {
      final text = await ui.phone!.scanQr(pairing: true);
      // Signing in another device stays a second, visible step.
      if (text != null) ui.askToApprove(pairingCode(text));
      return null;
    } on FormatException {
      return t('This QR code is not a Breeze sign-in code.');
    } on PlatformException catch (e) {
      return e.message ?? t('Could not scan QR code.');
    }
  });

  Future<void> _approve(BreezeUiController ui) => _run('pairing', () async {
    final String code;
    try {
      code = pairingCode(_pairing.text);
    } on FormatException {
      return t('Type the 6 characters the other device shows.');
    }
    final name = await ui.cloud!.approvePairing(code);
    _pairing.clear();
    _adding = false;
    return name.isEmpty
        ? t('Device approved.')
        : t('{name} is signed in.', {'name': name});
  });

  Future<void> _codes(BreezeUiController ui) => _run('security', () async {
    final status = await ui.cloud!.backupCodes();
    if (!mounted) return null;
    unawaited(
      showDialog<void>(
        context: context,
        builder: (_) => BackupCodesStatus(ui: ui, status: status),
      ),
    );
    return null;
  });

  static IconData _iconOf(Json d) => switch (d['platform']) {
    'android-tv' => Icons.tv_rounded,
    'ios' => Icons.phone_iphone_rounded,
    'windows' || 'linux' || 'macos' || 'desktop' => Icons.computer_rounded,
    _ => Icons.phone_android_rounded,
  };

  @override
  Widget build(BuildContext context) {
    final ui = BreezeScope.of(context), palette = ui.palette;
    final user = ui.cloudUser;
    final muted = TextStyle(color: palette.inkMuted, fontSize: 12);
    if (user == null || ui.cloud == null) {
      // Signed out while this was open, here or from another device.
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            ui.accountMessage ??
                t('Sign in to sync your library, playlists and picture.'),
            key: const ValueKey('account-signed-out'),
            style: muted,
          ),
          const SizedBox(height: 12),
          if (ui.cloud != null)
            FilledButton(
              key: const ValueKey('account-sign-in'),
              onPressed: () => ui.openSheet(BreezeSheetType.signIn),
              child: Text(t('Sign in or create account')),
            ),
        ],
      );
    }

    Widget card(String title, List<Widget> children) => Card(
      elevation: 0,
      color: palette.ink.withValues(alpha: 0.06),
      margin: const EdgeInsets.only(bottom: 10),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: palette.hairline),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              title,
              style: TextStyle(
                color: palette.ink,
                fontSize: 14,
                fontWeight: FontWeight.w800,
              ),
            ),
            const SizedBox(height: 6),
            ...children,
          ],
        ),
      ),
    );

    List<Widget> note(String at) => [
      if (_noteAt == at && (_note ?? '').isNotEmpty)
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Text(
            _note!,
            key: ValueKey('account-note-$at'),
            style: muted.copyWith(color: palette.ink),
          ),
        ),
    ];

    final email = '${user['email'] ?? ''}';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            ProfilePhoto(size: 60, loadNetworkImage: widget.loadNetworkImage),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    ui.displayProfileName.isEmpty
                        ? t('Breeze Cloud')
                        : ui.displayProfileName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: palette.ink,
                      fontSize: 16,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  if (email.isNotEmpty)
                    Text(
                      email,
                      key: const ValueKey('account-email'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: muted,
                    ),
                  Text(
                    t(
                      ui.avatarOnlyHere
                          ? 'This picture is only on this device.'
                          : 'Your picture shows on all your devices.',
                    ),
                    style: muted,
                  ),
                ],
              ),
            ),
          ],
        ),
        if (ui.profileAvatarPath != null)
          Wrap(
            children: [
              if (ui.avatarOnlyHere)
                TextButton(
                  key: const ValueKey('account-share-photo'),
                  onPressed: ui.shareProfileAvatar,
                  child: Text(t('Use on all my devices')),
                ),
              TextButton(
                key: const ValueKey('account-remove-photo'),
                onPressed: () => ui.removeProfileAvatar(),
                child: Text(t('Remove photo')),
              ),
            ],
          ),
        const SizedBox(height: 14),
        card(t('Your devices'), [
          if (_devices == null && _devicesProblem == null)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 10),
              child: LinearProgressIndicator(minHeight: 2),
            ),
          if (_devicesProblem != null)
            Row(
              children: [
                Expanded(
                  child: Text(
                    _devicesProblem!,
                    key: const ValueKey('account-devices-problem'),
                    style: muted,
                  ),
                ),
                TextButton(
                  key: const ValueKey('account-devices-again'),
                  onPressed: () => unawaited(_load()),
                  child: Text(t('Try again')),
                ),
              ],
            ),
          for (final d in _devices ?? const <Json>[]) _device(ui, d, muted),
          ...note('devices'),
          const SizedBox(height: 8),
          FilledButton.tonalIcon(
            key: const ValueKey('account-add-device'),
            onPressed: () => setState(() => _adding = !_adding),
            icon: const Icon(Icons.connected_tv_rounded, size: 19),
            label: Text(
              t('Sign in on a TV or another device'),
              textAlign: TextAlign.center,
            ),
          ),
          AnimatedSize(
            duration: BreezeTokens.motion(
              context,
              const Duration(milliseconds: 220),
            ),
            curve: Curves.easeOutCubic,
            alignment: Alignment.topCenter,
            child: !_adding
                ? const SizedBox(width: double.infinity)
                : _addDevice(ui, muted),
          ),
          ...note('pairing'),
        ]),
        card(t('Security'), [
          _Row(
            key: const ValueKey('cloud-backup-codes'),
            icon: Icons.key_rounded,
            title: t('Backup codes'),
            detail: t('They let you back in if you forget your password.'),
            palette: palette,
            onTap: _busy ? null : () => unawaited(_codes(ui)),
          ),
          _Row(
            key: const ValueKey('account-password'),
            icon: Icons.lock_outline_rounded,
            title: t('Change password'),
            detail: t('You choose if your other devices stay signed in.'),
            palette: palette,
            open: _password,
            onTap: () => setState(() => _password = !_password),
          ),
          AnimatedSize(
            duration: BreezeTokens.motion(
              context,
              const Duration(milliseconds: 220),
            ),
            curve: Curves.easeOutCubic,
            alignment: Alignment.topCenter,
            child: !_password
                ? const SizedBox(width: double.infinity)
                : AutofillGroup(
                    onDisposeAction: AutofillContextAction.cancel,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        // Tells a password manager which entry to update.
                        TextFormField(
                          key: const ValueKey('account-password-email'),
                          initialValue: '${ui.cloudUser?['email'] ?? ''}',
                          readOnly: true,
                          autofillHints: const [AutofillHints.username],
                          style: muted,
                          decoration: InputDecoration(
                            labelText: t('Email'),
                            isDense: true,
                          ),
                        ),
                        const SizedBox(height: 6),
                        TextField(
                          key: const ValueKey('account-password-current'),
                          controller: _current,
                          obscureText: true,
                          autofillHints: const [AutofillHints.password],
                          decoration: InputDecoration(
                            labelText: t('Current password'),
                            isDense: true,
                          ),
                        ),
                        const SizedBox(height: 6),
                        TextField(
                          key: const ValueKey('account-password-new'),
                          controller: _next,
                          obscureText: true,
                          autofillHints: const [AutofillHints.newPassword],
                          decoration: InputDecoration(
                            labelText: t('New password'),
                            isDense: true,
                          ),
                        ),
                        SwitchListTile(
                          key: const ValueKey('account-password-leave'),
                          contentPadding: EdgeInsets.zero,
                          value: !_keep,
                          onChanged: (out) => setState(() => _keep = !out),
                          title: Text(
                            t('Sign out my other devices'),
                            style: TextStyle(
                              color: palette.ink,
                              fontSize: 13.5,
                            ),
                          ),
                          subtitle: Text(
                            t(
                              'Leave this on if someone else may know your password.',
                            ),
                            style: muted,
                          ),
                        ),
                        Align(
                          alignment: Alignment.centerRight,
                          child: FilledButton(
                            key: const ValueKey('account-password-save'),
                            onPressed: _busy
                                ? null
                                : () => unawaited(_changePassword(ui)),
                            child: Text(t('Change password')),
                          ),
                        ),
                      ],
                    ),
                  ),
          ),
          ...note('security'),
        ]),
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          spacing: 8,
          runSpacing: 6,
          children: [
            FilledButton.icon(
              key: const ValueKey('cloud-sync'),
              onPressed: _busy
                  ? null
                  : () => unawaited(_run('sync', ui.cloud!.syncNow)),
              icon: const Icon(Icons.sync_rounded, size: 18),
              label: Text(t('Sync now')),
            ),
            OutlinedButton.icon(
              key: const ValueKey('cloud-sign-out'),
              onPressed: _busy
                  ? null
                  : () => unawaited(
                      _run('sync', () async {
                        await ui.cloud!.signOut();
                        ui.closeSheet();
                        return null;
                      }),
                    ),
              icon: const Icon(Icons.logout_rounded, size: 18),
              label: Text(t('Sign out')),
            ),
          ],
        ),
        ...note('sync'),
      ],
    );
  }

  Widget _addDevice(BreezeUiController ui, TextStyle muted) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      const SizedBox(height: 10),
      Text(
        t(
          ui.phone == null
              ? 'Open the sign-in on the TV or other device, then type the code it shows.'
              : 'Open the sign-in on the TV or other device, then scan or type the code it shows.',
        ),
        style: muted,
      ),
      if (ui.phone != null) ...[
        const SizedBox(height: 10),
        FilledButton.icon(
          key: const ValueKey('cloud-scan-pairing'),
          onPressed: _busy ? null : () => unawaited(_scan(ui)),
          icon: const Icon(Icons.qr_code_scanner_rounded, size: 19),
          label: Text(t('Scan QR code')),
        ),
      ],
      Row(
        children: [
          Expanded(
            child: TextField(
              key: const ValueKey('cloud-approve-code'),
              controller: _pairing,
              textCapitalization: TextCapitalization.characters,
              autocorrect: false,
              onSubmitted: (_) => unawaited(_approve(ui)),
              decoration: InputDecoration(
                labelText: t('Device code'),
                isDense: true,
              ),
            ),
          ),
          TextButton(
            key: const ValueKey('cloud-approve'),
            onPressed: _busy ? null : () => unawaited(_approve(ui)),
            child: Text(t('Approve')),
          ),
        ],
      ),
    ],
  );

  Widget _device(BreezeUiController ui, Json d, TextStyle muted) {
    final palette = ui.palette, id = '${d['id']}';
    final here = d['current'] == true, lit = here || d['online'] == true;
    final Widget body;
    if (_renaming == id) {
      body = Row(
        children: [
          Expanded(
            child: TextField(
              key: const ValueKey('account-device-name'),
              controller: _name,
              autofocus: true,
              maxLength: 80,
              onSubmitted: (_) => unawaited(_rename(ui, d)),
              decoration: InputDecoration(
                labelText: t('Device name'),
                counterText: '',
                isDense: true,
              ),
            ),
          ),
          TextButton(
            onPressed: () => setState(() => _renaming = ''),
            child: Text(t('Cancel')),
          ),
          TextButton(
            key: const ValueKey('account-device-save'),
            onPressed: _busy ? null : () => unawaited(_rename(ui, d)),
            child: Text(t('Save')),
          ),
        ],
      );
    } else if (_leaving == id) {
      body = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            t(
              'Sign out {name}? It needs your password or a code to come back.',
              {'name': deviceName(d)},
            ),
            style: TextStyle(color: palette.ink, fontSize: 13),
          ),
          Wrap(
            alignment: WrapAlignment.end,
            children: [
              TextButton(
                key: const ValueKey('account-device-keep'),
                onPressed: () => setState(() => _leaving = ''),
                child: Text(t('Cancel')),
              ),
              TextButton(
                key: const ValueKey('account-device-leave'),
                onPressed: _busy
                    ? null
                    : () => unawaited(_signOutDevice(ui, d)),
                child: Text(t('Sign out')),
              ),
            ],
          ),
        ],
      );
    } else {
      body = Row(
        children: [
          Icon(
            _iconOf(d),
            size: 22,
            color: lit ? palette.accent : palette.inkMuted,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  deviceName(d),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: palette.ink,
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                Text(
                  deviceSeen(d),
                  style: lit ? muted.copyWith(color: palette.accent) : muted,
                ),
              ],
            ),
          ),
          IconButton(
            key: ValueKey('account-rename-$id'),
            onPressed: () => setState(() {
              _leaving = '';
              _renaming = id;
              _name.text = deviceName(d);
            }),
            icon: Icon(Icons.edit_outlined, size: 18, color: palette.inkMuted),
            tooltip: t('Rename'),
          ),
          if (!here)
            IconButton(
              key: ValueKey('account-leave-$id'),
              onPressed: () => setState(() {
                _renaming = '';
                _leaving = id;
              }),
              icon: Icon(Icons.logout_rounded, size: 18, color: palette.ink),
              tooltip: t('Sign out this device'),
            ),
        ],
      );
    }
    return Padding(
      key: ValueKey('account-device-$id'),
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: body,
    );
  }
}

class _Row extends StatelessWidget {
  final IconData icon;
  final String title, detail;
  final BreezePalette palette;
  final bool? open;
  final VoidCallback? onTap;
  const _Row({
    super.key,
    required this.icon,
    required this.title,
    required this.detail,
    required this.palette,
    required this.onTap,
    this.open,
  });

  @override
  Widget build(BuildContext context) => InkWell(
    onTap: onTap,
    borderRadius: BorderRadius.circular(10),
    child: Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        children: [
          Icon(icon, size: 20, color: palette.inkMuted),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    color: palette.ink,
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                Text(
                  detail,
                  style: TextStyle(color: palette.inkMuted, fontSize: 12),
                ),
              ],
            ),
          ),
          AnimatedRotation(
            duration: BreezeTokens.motion(
              context,
              const Duration(milliseconds: 220),
            ),
            turns: open == true ? 0.25 : 0,
            child: Icon(Icons.chevron_right_rounded, color: palette.inkMuted),
          ),
        ],
      ),
    ),
  );
}

/// The listener's picture with a camera on it: pressing it picks another.
class ProfilePhoto extends StatelessWidget {
  final double size;
  final bool loadNetworkImage;
  const ProfilePhoto({super.key, this.size = 76, this.loadNetworkImage = true});

  @override
  Widget build(BuildContext context) {
    final ui = BreezeScope.of(context), palette = ui.palette;
    return Semantics(
      button: true,
      label: t('Change photo'),
      child: GestureDetector(
        key: const ValueKey('profile-photo'),
        onTap: ui.onPickAvatar == null
            ? null
            : () => unawaited(chooseAvatar(context, ui)),
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            BreezeProfileAvatar(
              avatarPath: ui.profileAvatarPath,
              avatarUrl: ui.cloudAvatarUrl,
              displayName: ui.displayProfileName,
              size: size,
              palette: palette,
              loadNetworkImage: loadNetworkImage,
            ),
            Positioned(
              right: -2,
              bottom: -2,
              child: Container(
                width: 26,
                height: 26,
                decoration: BoxDecoration(
                  color: palette.accent,
                  shape: BoxShape.circle,
                  border: Border.all(color: palette.surfaceElevated, width: 2),
                ),
                child: Icon(
                  Icons.photo_camera_rounded,
                  size: 13,
                  color: palette.accentInk,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
