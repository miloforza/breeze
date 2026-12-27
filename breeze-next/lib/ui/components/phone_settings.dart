import 'dart:async';
import 'package:flutter/material.dart';
import '../../src/json.dart';
import '../i18n/i18n.dart';
import '../state/breeze_scope.dart';
import '../state/phone_actions.dart';
import '../theme/tokens.dart';
import 'update_notice.dart' show quietWaitText;

/// Lock-screen player and the Android permissions Breeze can use.
class PhoneOptions extends StatefulWidget {
  final PhoneActions phone;
  final BreezePalette palette;
  const PhoneOptions({super.key, required this.phone, required this.palette});

  @override
  State<PhoneOptions> createState() => _PhoneOptionsState();
}

class _PhoneOptionsState extends State<PhoneOptions> {
  @override
  Widget build(BuildContext context) {
    final phone = widget.phone, palette = widget.palette;
    final missing = phone.missingPermissions;
    final title = TextStyle(color: palette.ink, fontSize: 14);
    final muted = TextStyle(color: palette.inkMuted, fontSize: 12);
    Widget permission(String name, String label, String why) => ListTile(
      key: ValueKey('phone-permission-$name'),
      contentPadding: EdgeInsets.zero,
      title: Text(t(label), style: title),
      subtitle: Text(t(why), style: muted),
      trailing: TextButton(
        onPressed: () => unawaited(phone.openPermission(name)),
        child: Text(t('Allow')),
      ),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SwitchListTile(
          key: const ValueKey('phone-lockscreen'),
          contentPadding: EdgeInsets.zero,
          value: phone.lockScreenPlayer,
          onChanged: (v) async {
            await phone.setLockScreenPlayer(v);
            if (mounted) setState(() {});
          },
          title: Text(t('Lock-screen player'), style: title),
          subtitle: Text(
            t(
              'Show full-screen artwork and controls on the lock screen while playing.',
            ),
            style: muted,
          ),
        ),
        if (phone.lockScreenPlayer) ...[
          TextButton(
            key: const ValueKey('phone-lockscreen-preview'),
            onPressed: () => unawaited(phone.previewLockScreen()),
            child: Text(t('Preview lock-screen player')),
          ),
          if (missing.contains('overlay'))
            permission(
              'overlay',
              'Allow lock-screen display',
              "Android needs Display over other apps permission to open Breeze automatically over your lock screen. On Xiaomi/Poco phones, also allow 'Show on Lock screen' in App info → Other permissions.",
            ),
        ],
      ],
    );
  }
}

/// Updates and "Report a problem".
class PhoneSupport extends StatefulWidget {
  final PhoneActions phone;
  final BreezePalette palette;
  const PhoneSupport({super.key, required this.phone, required this.palette});

  @override
  State<PhoneSupport> createState() => _PhoneSupportState();
}

class _PhoneSupportState extends State<PhoneSupport> {
  AppUpdate? _update;
  String? _note;
  bool _busy = false;

  Future<void> _check() async {
    setState(() {
      _busy = true;
      _note = null;
    });
    try {
      final update = await widget.phone.checkUpdate();
      if (!mounted) return;
      setState(() {
        _update = update;
        _note = update == null
            ? t('{app} is up to date.', {'app': widget.phone.appName})
            : t('{app} {version} is available.', {
                'app': widget.phone.appName,
                'version': update.version,
              });
      });
    } catch (_) {
      if (mounted) setState(() => _note = t('Could not check for updates.'));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _run(Future<void> Function() action) async {
    setState(() {
      _busy = true;
      _note = null;
    });
    try {
      await action();
    } catch (_) {
      if (mounted) {
        setState(
          () => _note = t('The update could not be downloaded. Try again.'),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: widget.phone.updateStatus,
    builder: (context, status, _) => _content(context, status),
  );

  Widget _content(BuildContext context, UpdateStatus status) {
    final palette = widget.palette, phone = widget.phone;
    // Breeze may have found one by itself already.
    final update = _update ?? BreezeScope.of(context).phoneUpdates?.found;
    final running = status.running && !(status.waitsQuietly && update != null);
    final updates = BreezeScope.of(context).phoneUpdates;
    final version = {'app': phone.appName, 'version': status.version};
    final note = switch (status.phase) {
      UpdatePhase.waiting when status.quiet => quietWaitText(updates),
      UpdatePhase.waiting => t('Waiting for a connection…'),
      UpdatePhase.downloading =>
        '${t('Downloading update… {percent}%', {'percent': (status.progress * 100).round()})}\n'
            '${t('You can leave Breeze. The download continues.')}',
      UpdatePhase.ready => t('{app} {version} is ready to install.', version),
      UpdatePhase.damaged => t(
        'The APK did not pass verification. Try downloading it again.',
      ),
      UpdatePhase.failed => t('The update could not be downloaded. Try again.'),
      UpdatePhase.idle when _update == null && update != null => t(
        '{app} {version} is available.',
        {'app': phone.appName, 'version': update.version},
      ),
      UpdatePhase.idle => null,
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 6,
          children: [
            if (running)
              OutlinedButton.icon(
                key: const ValueKey('phone-cancel-update'),
                onPressed: _busy
                    ? null
                    : () => unawaited(_run(phone.cancelUpdate)),
                icon: const Icon(Icons.close_rounded, size: 18),
                label: Text(t('Cancel')),
              )
            else if (status.phase == UpdatePhase.ready)
              FilledButton.icon(
                key: const ValueKey('phone-install-update'),
                onPressed: _busy
                    ? null
                    : () => unawaited(_run(phone.installUpdate)),
                icon: const Icon(Icons.system_update_rounded, size: 18),
                label: Text(t('Install update')),
              )
            else if (update == null)
              OutlinedButton.icon(
                key: const ValueKey('phone-check-update'),
                onPressed: _busy ? null : () => unawaited(_check()),
                icon: const Icon(Icons.system_update_rounded, size: 18),
                label: Text(t('Check for updates')),
              )
            else
              FilledButton.icon(
                key: const ValueKey('phone-download-update'),
                onPressed: _busy
                    ? null
                    : () => unawaited(_run(() => phone.startUpdate(update))),
                icon: const Icon(Icons.download_rounded, size: 18),
                label: Text(t('Download update')),
              ),
            OutlinedButton.icon(
              key: const ValueKey('phone-report'),
              onPressed: () => unawaited(
                showDialog<void>(
                  context: context,
                  builder: (_) => ReportDialog(phone: widget.phone),
                ),
              ),
              icon: const Icon(Icons.bug_report_outlined, size: 18),
              label: Text(t('Report a problem')),
            ),
          ],
        ),
        if (updates != null)
          ListenableBuilder(
            listenable: updates,
            builder: (context, _) {
              Widget over(
                String name,
                String title,
                String detail,
                bool on,
                ValueChanged<bool> choose,
              ) => SwitchListTile(
                key: ValueKey('phone-updates-$name'),
                contentPadding: EdgeInsets.zero,
                value: on,
                onChanged: choose,
                title: Text(
                  t(title),
                  style: TextStyle(color: palette.ink, fontSize: 14),
                ),
                subtitle: Text(
                  t(detail),
                  style: TextStyle(color: palette.inkMuted, fontSize: 12),
                ),
              );
              return Column(
                children: [
                  over(
                    'wifi',
                    'Download updates on Wi-Fi',
                    'New versions download in the background, then you install when you like.',
                    updates.wifi,
                    (on) => updates.wifi = on,
                  ),
                  over(
                    'mobile',
                    'Download updates on mobile data',
                    'Uses your data plan. An update is about 60 MB.',
                    updates.mobile,
                    (on) => updates.mobile = on,
                  ),
                ],
              );
            },
          ),
        if (running)
          Padding(
            padding: const EdgeInsets.only(top: 10),
            child: LinearProgressIndicator(
              value: status.phase == UpdatePhase.waiting
                  ? null
                  : status.progress,
            ),
          ),
        if ((note ?? _note) case final text?)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              text,
              key: const ValueKey('phone-update-note'),
              style: TextStyle(color: palette.inkMuted, fontSize: 12.5),
            ),
          ),
      ],
    );
  }
}

class ReportDialog extends StatefulWidget {
  final PhoneActions phone;
  const ReportDialog({super.key, required this.phone});

  @override
  State<ReportDialog> createState() => _ReportDialogState();
}

class _ReportDialogState extends State<ReportDialog> {
  final _text = TextEditingController();
  late final Future<Json> _details = widget.phone.reportDetails();
  bool _busy = false, _preview = false;
  String? _error, _reference;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    final description = _text.text.trim();
    if (description.length < 3) {
      setState(() => _error = t('Describe what is happening.'));
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final reference = await widget.phone.sendReport({
        ...await _details,
        'description': description,
      });
      if (mounted) setState(() => _reference = reference);
    } catch (_) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = t('Could not send the report. Try again.');
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final reference = _reference;
    return AlertDialog(
      title: Text(t(reference == null ? 'Report a problem' : 'Report sent')),
      content: SingleChildScrollView(
        child: reference != null
            ? Text(
                '${t('Thanks! Your report reached Breeze.')}\n'
                '${t('Reference: {reference}', {'reference': reference})}',
                key: const ValueKey('report-sent'),
              )
            : Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  TextField(
                    key: const ValueKey('report-text'),
                    controller: _text,
                    minLines: 3,
                    maxLines: 6,
                    maxLength: 4000,
                    decoration: InputDecoration(
                      labelText: t('What is happening?'),
                    ),
                  ),
                  Text(
                    t(
                      'Links, sign-in details, emails and addresses are removed first.',
                    ),
                    style: const TextStyle(fontSize: 12),
                  ),
                  TextButton(
                    key: const ValueKey('report-preview'),
                    onPressed: () => setState(() => _preview = !_preview),
                    child: Text(t('What will be sent')),
                  ),
                  if (_preview)
                    FutureBuilder<Json>(
                      future: _details,
                      builder: (context, s) => SizedBox(
                        height: 180,
                        width: 400,
                        child: SingleChildScrollView(
                          child: SelectableText(
                            s.hasData
                                ? [
                                    for (final e in s.data!.entries)
                                      '${e.key}: ${e.value}',
                                  ].join('\n')
                                : '…',
                            style: const TextStyle(
                              fontFamily: 'monospace',
                              fontSize: 11,
                            ),
                          ),
                        ),
                      ),
                    ),
                  if (_error != null)
                    Text(
                      _error!,
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.error,
                        fontSize: 12.5,
                      ),
                    ),
                ],
              ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(t(reference == null ? 'Cancel' : 'Close')),
        ),
        if (reference == null)
          FilledButton(
            key: const ValueKey('report-send'),
            onPressed: _busy ? null : () => unawaited(_send()),
            child: Text(t(_busy ? 'Sending…' : 'Send report')),
          ),
      ],
    );
  }
}
