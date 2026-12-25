import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../src/account.dart' show CloudError;
import '../../src/json.dart';
import '../i18n/i18n.dart';
import '../state/phone_actions.dart';
import '../state/ui_controller.dart';

/// Why the server said no, or [otherwise] when it did not say.
String cloudProblem(Object e, String otherwise) => switch (e) {
  CloudError(:final message) when message != 'Request failed' => t(message),
  FormatException(:final message) when message.isNotEmpty => t(message),
  _ => t(otherwise),
};

/// New or saved backup codes, with every way to keep a copy.
class BackupCodesDialog extends StatefulWidget {
  final List<String> codes;
  final PhoneActions? phone;

  /// Writes a file on a computer and tells where.
  final Future<String?> Function(String name, Uint8List bytes)? save;

  /// Whether this device could not keep its own copy.
  final bool notKept;
  const BackupCodesDialog({
    super.key,
    required this.codes,
    this.phone,
    this.save,
    this.notKept = false,
  });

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
            if (widget.notKept)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Text(
                  t(
                    'This device could not keep a copy, so these are shown only once. Save them now.',
                  ),
                  key: const ValueKey('backup-once'),
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
              ),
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
                if (phone == null && widget.save != null)
                  OutlinedButton(
                    key: const ValueKey('backup-file'),
                    onPressed: () => _try(() async {
                      final path = await widget.save!(
                        'breeze-backup-codes.txt',
                        utf8.encode(_text),
                      );
                      if (path != null && mounted) {
                        setState(
                          () => _note = t('Saved to {path}', {'path': path}),
                        );
                      }
                      return null;
                    }),
                    child: Text(t('Save as file')),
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

  /// What the server says of them: `unused`, `slots`, and `available`, false
  /// for an account that signs in with Google only and gets none.
  final Json status;
  const BackupCodesStatus({super.key, required this.ui, required this.status});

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

  Future<void> _show(List<String> codes, {bool notKept = false}) async {
    if (!mounted) return;
    final navigator = Navigator.of(context)..pop();
    await showDialog<void>(
      context: navigator.context,
      barrierDismissible: false,
      builder: (_) => BackupCodesDialog(
        codes: codes,
        phone: widget.ui.phone,
        save: widget.ui.onSaveImage,
        notKept: notKept,
      ),
    );
  }

  /// The phone's own lock, on top of the password. A phone without one, and a
  /// computer, have the password alone.
  Future<bool> _unlock(String reason) async {
    try {
      return await widget.ui.phone?.authenticate(reason) ?? true;
    } on PlatformException catch (e) {
      if (e.code == 'no_lock') return true;
      rethrow;
    }
  }

  Future<void> _view() => _run('Could not open the backup codes.', () async {
    if (!await _unlock(t('Unlock to see your backup codes'))) return;
    final codes = await widget.ui.cloud!.savedBackupCodes(_password.text);
    if (codes.isEmpty) {
      throw const FormatException(
        'Your current codes aren’t saved on this device. Make new ones to see them here.',
      );
    }
    await _show(codes);
  });

  Future<void> _replace() => _run('Could not make new backup codes.', () async {
    if (!await _unlock(t('Unlock to make new backup codes'))) return;
    final cloud = widget.ui.cloud!;
    final codes = await cloud.regenerateBackupCodes(_password.text);
    if (codes.isEmpty) throw StateError('No codes');
    // The old ones are gone by now: these are shown whatever happens.
    await _show(codes, notKept: !await cloud.keepBackupCodes(codes));
  });

  Future<void> _run(String failed, Future<void> Function() action) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await action();
    } catch (e) {
      if (mounted) setState(() => _error = cloudProblem(e, failed));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(t('Backup codes')),
    constraints: const BoxConstraints(minWidth: 280, maxWidth: 420),
    content: SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            t('{count} backup codes left', {
              'count': integer(widget.status['unused']),
            }),
            key: const ValueKey('backup-unused'),
          ),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(top: 10),
              child: Text(
                _error!,
                key: const ValueKey('backup-problem'),
                style: TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w700,
                  color: Theme.of(context).colorScheme.error,
                ),
              ),
            ),
          if (widget.status['available'] == false)
            Padding(
              padding: const EdgeInsets.only(top: 14),
              child: Text(
                t(
                  'This account signs in with Google and has no Breeze password.',
                ),
              ),
            )
          else ...[
            const SizedBox(height: 14),
            Text(
              t(
                'Type your Breeze password to see your codes or make new ones. New codes replace the old ones.',
              ),
              style: const TextStyle(fontSize: 12.5),
            ),
            AutofillGroup(
              onDisposeAction: AutofillContextAction.cancel,
              child: TextField(
                key: const ValueKey('backup-password'),
                controller: _password,
                obscureText: true,
                autocorrect: false,
                enableSuggestions: false,
                autofillHints: const [AutofillHints.password],
                decoration: InputDecoration(
                  labelText: t('Your Breeze password'),
                  isDense: true,
                ),
              ),
            ),
            const SizedBox(height: 12),
            ValueListenableBuilder(
              valueListenable: _password,
              builder: (context, typed, _) {
                final ready = !_busy && typed.text.isNotEmpty;
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    FilledButton.tonal(
                      key: const ValueKey('backup-view'),
                      onPressed: ready ? () => unawaited(_view()) : null,
                      child: Text(t('View backup codes')),
                    ),
                    const SizedBox(height: 6),
                    OutlinedButton(
                      key: const ValueKey('backup-regenerate'),
                      onPressed: ready ? () => unawaited(_replace()) : null,
                      child: Text(t('Make new backup codes')),
                    ),
                  ],
                );
              },
            ),
            const SizedBox(height: 12),
            Text(
              t(
                'Keep a copy somewhere else too, like your password manager. If you forget your password, Breeze can’t open them for you.',
              ),
              style: const TextStyle(fontSize: 12.5),
            ),
          ],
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
