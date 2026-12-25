import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../i18n/i18n.dart';
import '../state/phone_actions.dart';
import '../state/ui_controller.dart';

/// New or saved backup codes, with every way to keep a copy.
class BackupCodesDialog extends StatefulWidget {
  final List<String> codes;
  final PhoneActions? phone;
  const BackupCodesDialog({super.key, required this.codes, this.phone});

  @override
  State<BackupCodesDialog> createState() => _BackupCodesDialogState();
}

class _BackupCodesDialogState extends State<BackupCodesDialog> {
  String? _note;

  List<String> get _lines => [
    for (final (i, c) in widget.codes.indexed) '${i + 1}. $c',
  ];
  String get _text => '${t('Breeze backup codes')}\n\n${_lines.join('\n')}\n';

  Future<void> _try(Future<Object?> Function() action, [String? done]) async {
    try {
      final result = await action();
      if (mounted && result != null && done != null) {
        setState(() => _note = done);
      }
    } catch (_) {
      if (mounted) {
        setState(() => _note = t('Could not open the backup codes.'));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final phone = widget.phone;
    return AlertDialog(
      title: Text(t('Save your backup codes')),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SelectableText(
              _lines.join('\n'),
              key: const ValueKey('backup-codes-list'),
              style: const TextStyle(
                fontFamily: 'monospace',
                fontSize: 15,
                height: 1.6,
              ),
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 4,
              children: [
                OutlinedButton(
                  key: const ValueKey('backup-copy'),
                  onPressed: () => _try(() async {
                    await Clipboard.setData(ClipboardData(text: _text));
                    return true;
                  }, t('Backup codes copied.')),
                  child: Text(t('Copy')),
                ),
                if (phone != null) ...[
                  OutlinedButton(
                    key: const ValueKey('backup-pdf'),
                    onPressed: () => _try(
                      () async => phone.saveFile(
                        'breeze-backup-codes.pdf',
                        'application/pdf',
                        await phone.backupCodesPdf(_lines),
                      ),
                      t('Saved'),
                    ),
                    child: Text(t('Download PDF')),
                  ),
                  OutlinedButton(
                    key: const ValueKey('backup-txt'),
                    onPressed: () => _try(
                      () => phone.saveFile(
                        'breeze-backup-codes.txt',
                        'text/plain',
                        utf8.encode(_text),
                      ),
                      t('Saved'),
                    ),
                    child: Text(t('Download TXT')),
                  ),
                  OutlinedButton(
                    key: const ValueKey('backup-share'),
                    onPressed: () => _try(() async {
                      await phone.share(_text);
                      return null;
                    }),
                    child: Text(t('Share')),
                  ),
                ],
              ],
            ),
            if (_note != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(_note!, style: const TextStyle(fontSize: 12.5)),
              ),
          ],
        ),
      ),
      actions: [
        FilledButton(
          key: const ValueKey('backup-done'),
          onPressed: () => Navigator.pop(context),
          child: Text(t("I've saved my backup codes somewhere safe")),
        ),
      ],
    );
  }
}

/// How many codes are left, viewing the saved ones, and replacing them.
class BackupCodesStatus extends StatefulWidget {
  final BreezeUiController ui;
  final int unused;
  const BackupCodesStatus({super.key, required this.ui, required this.unused});

  @override
  State<BackupCodesStatus> createState() => _BackupCodesStatusState();
}

class _BackupCodesStatusState extends State<BackupCodesStatus> {
  final _password = TextEditingController();
  String? _error;
  bool _busy = false;

  @override
  void dispose() {
    _password.dispose();
    super.dispose();
  }

  Future<void> _show(List<String> codes) async {
    if (!mounted) return;
    final navigator = Navigator.of(context)..pop();
    await showDialog<void>(
      context: navigator.context,
      barrierDismissible: false,
      builder: (_) => BackupCodesDialog(codes: codes, phone: widget.ui.phone),
    );
  }

  Future<void> _view() async {
    final phone = widget.ui.phone!;
    try {
      if (!await phone.authenticate(t('Unlock to see your backup codes'))) {
        return;
      }
      final codes = await phone.savedBackupCodes();
      if (codes.isEmpty) {
        if (mounted) {
          setState(() => _error = t('No backup codes are saved on this phone.'));
        }
        return;
      }
      await _show(codes);
    } catch (_) {
      if (mounted) {
        setState(() => _error = t('Could not open the backup codes.'));
      }
    }
  }

  Future<void> _replace() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final codes = await widget.ui.cloud!.regenerateBackupCodes(_password.text);
      await widget.ui.phone?.saveBackupCodes(codes);
      await _show(codes);
    } catch (_) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = t('Could not make new backup codes.');
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(t('Backup codes')),
    content: SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            t('{count} backup codes left', {'count': widget.unused}),
            key: const ValueKey('backup-unused'),
          ),
          if (widget.ui.phone != null) ...[
            const SizedBox(height: 10),
            FilledButton.tonal(
              key: const ValueKey('backup-view'),
              onPressed: _busy ? null : () => unawaited(_view()),
              child: Text(t('View backup codes')),
            ),
          ],
          const SizedBox(height: 14),
          Text(
            t('Your new codes replace the old ones.'),
            style: const TextStyle(fontSize: 12.5),
          ),
          TextField(
            key: const ValueKey('backup-password'),
            controller: _password,
            obscureText: true,
            decoration: InputDecoration(labelText: t('Password'), isDense: true),
          ),
          const SizedBox(height: 8),
          OutlinedButton(
            key: const ValueKey('backup-regenerate'),
            onPressed: _busy ? null : () => unawaited(_replace()),
            child: Text(t('Make new backup codes')),
          ),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(_error!, style: const TextStyle(fontSize: 12.5)),
            ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: Text(t('Close')),
      ),
    ],
  );
}
