import 'dart:async';

import 'package:flutter/material.dart';

import '../../src/wire.dart' show spacedCode;
import '../i18n/i18n.dart';
import '../state/breeze_scope.dart';
import '../state/ui_controller.dart';
import 'backup_codes.dart' show cloudProblem;

/// Asks whether the device showing [BreezeUiController.signInCode] may sign in.
class ApproveDeviceSheet extends StatefulWidget {
  const ApproveDeviceSheet({super.key});

  @override
  State<ApproveDeviceSheet> createState() => _ApproveDeviceSheetState();
}

class _ApproveDeviceSheetState extends State<ApproveDeviceSheet> {
  /// Kept while the sheet slides away, when the controller has let go of it.
  String _code = '';
  bool _busy = false;
  String? _error, _done;

  Future<void> _approve(BreezeUiController ui) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final name = await ui.cloud!.approvePairing(_code);
      _done = name.isEmpty
          ? t('Device approved.')
          : t('{name} is signed in.', {'name': name});
    } catch (e) {
      _error = cloudProblem(e, 'Could not reach Breeze Cloud. Try again.');
    }
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final ui = BreezeScope.of(context), palette = ui.palette;
    if (ui.signInCode case final code? when code != _code) {
      _code = code;
      _error = _done = null;
    }
    final muted = TextStyle(color: palette.inkMuted, fontSize: 13);
    if (_done case final done?) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Icon(Icons.check_circle_rounded, color: palette.accent, size: 52),
          const SizedBox(height: 10),
          Text(
            done,
            key: const ValueKey('approve-done'),
            textAlign: TextAlign.center,
            style: TextStyle(
              color: palette.ink,
              fontSize: 16,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 16),
          FilledButton(onPressed: ui.closeSheet, child: Text(t('Done'))),
        ],
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          t('Check that the other device shows this code:'),
          textAlign: TextAlign.center,
          style: muted,
        ),
        const SizedBox(height: 8),
        Text(
          spacedCode(_code),
          key: const ValueKey('approve-code'),
          textAlign: TextAlign.center,
          style: TextStyle(
            color: palette.ink,
            fontSize: 34,
            fontWeight: FontWeight.w800,
            letterSpacing: 5,
          ),
        ),
        const SizedBox(height: 8),
        Text(
          t(
            'It will be signed in to your account, {name}. Only approve a device that is in front of you.',
            {'name': '${ui.cloudUser?['username'] ?? ui.displayProfileName}'},
          ),
          textAlign: TextAlign.center,
          style: muted,
        ),
        if (_error case final error?) ...[
          const SizedBox(height: 10),
          Text(
            error,
            key: const ValueKey('approve-error'),
            textAlign: TextAlign.center,
            style: const TextStyle(color: Colors.redAccent, fontSize: 13),
          ),
        ],
        const SizedBox(height: 18),
        Row(
          children: [
            Expanded(
              child: OutlinedButton(
                key: const ValueKey('approve-no'),
                onPressed: ui.closeSheet,
                child: Text(t('Cancel')),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: FilledButton(
                key: const ValueKey('approve-yes'),
                onPressed: _busy || _code.isEmpty
                    ? null
                    : () => unawaited(_approve(ui)),
                child: Text(t('Approve')),
              ),
            ),
          ],
        ),
      ],
    );
  }
}
