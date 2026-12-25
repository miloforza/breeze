import 'dart:async';
import 'package:flutter/material.dart';
import '../../src/account.dart' show CloudError;
import '../../src/json.dart';
import '../components/qr_code.dart';
import '../i18n/i18n.dart';
import '../state/breeze_scope.dart';
import '../state/ui_controller.dart';
import 'tv_focus.dart';
import 'tv_widgets.dart';

/// Signs a television in without typing: a phone or PC that is signed in
/// already scans the code, or takes its six characters.
class TvSignIn extends StatefulWidget {
  const TvSignIn({super.key});

  @override
  State<TvSignIn> createState() => _TvSignInState();
}

class _TvSignInState extends State<TvSignIn> {
  final _email = TextEditingController(), _password = TextEditingController();
  late BreezeUiController _ui;
  Json? _pairing;
  Timer? _poll, _leave;
  String? _error;
  bool _started = false, _asking = false, _expired = false;
  bool _typing = false, _busy = false, _welcome = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _ui = BreezeScope.of(context);
    if (_started) return;
    _started = true;
    if (_ui.cloudUser == null) unawaited(_pair());
  }

  @override
  void dispose() {
    _poll?.cancel();
    _leave?.cancel();
    _email.dispose();
    _password.dispose();
    super.dispose();
  }

  static String _reason(Object e) => switch (e) {
    CloudError(:final message) when message != 'Request failed' => t(message),
    _ => t('Could not sign in right now.'),
  };

  Future<void> _pair() async {
    final cloud = _ui.cloud;
    if (cloud == null) return;
    _poll?.cancel();
    // Runs while the widget is first built, too.
    _pairing = null;
    _expired = false;
    _error = null;
    try {
      final pairing = await cloud.startPairing();
      if (!mounted || _typing) return;
      setState(() => _pairing = pairing);
      final wait = (pairing['interval'] as num? ?? 4).toInt().clamp(2, 15);
      _poll = Timer.periodic(Duration(seconds: wait), (timer) async {
        if (_asking) return;
        _asking = true;
        try {
          if (await cloud.pollPairing('${pairing['deviceCode']}') &&
              timer.isActive) {
            _done();
          }
        } on CloudError catch (e) {
          // Used up or too old. Anything else may pass.
          if (timer.isActive && (e.status == 410 || e.status == 404)) {
            timer.cancel();
            if (mounted) setState(() => _expired = true);
          }
        } catch (_) {
          // No connection for a moment.
        } finally {
          _asking = false;
        }
      });
    } catch (e) {
      if (mounted) setState(() => _error = _reason(e));
    }
  }

  void _done() {
    _poll?.cancel();
    if (!mounted) return;
    setState(() {
      _welcome = true;
      _busy = false;
    });
    _leave = Timer(const Duration(milliseconds: 1900), () {
      if (_ui.activeSheet == BreezeSheetType.signIn) _ui.closeSheet();
    });
  }

  Future<void> _submit() async {
    if (_busy) return;
    if (_email.text.trim().isEmpty || _password.text.isEmpty) {
      return setState(() => _error = t('Enter your email and password.'));
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await _ui.cloud!.signIn(_email.text.trim(), _password.text);
      _done();
    } catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = _reason(e);
        });
      }
    }
  }

  static String _spaced(String code) =>
      code.length == 6 ? '${code.substring(0, 3)}-${code.substring(3)}' : code;

  Widget _problem() => _error == null
      ? const SizedBox.shrink()
      : Padding(
          padding: const EdgeInsets.only(top: 14),
          child: TvText(
            _error!,
            key: const ValueKey('tv-signin-error'),
            size: 16,
            lines: 3,
            color: _ui.palette.dangerRed,
          ),
        );

  @override
  Widget build(BuildContext context) {
    final ui = _ui, palette = ui.palette;
    if (_welcome || ui.cloudUser != null) {
      return Column(
        key: const ValueKey('tv-signed-in'),
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SizedBox(height: 40),
          Icon(
            Icons.check_circle_rounded,
            size: 64,
            color: palette.playingGreen,
          ),
          const SizedBox(height: 14),
          TvText.title(
            t('Signed in as {name}', {'name': ui.displayProfileName}),
          ),
          const SizedBox(height: 24),
          TvButton(
            key: const ValueKey('tv-signin-close'),
            tag: tvEntry,
            label: t('Done'),
            filled: true,
            onSelect: ui.closeSheet,
          ),
        ],
      );
    }
    if (ui.cloud == null) {
      return TvTile(
        key: const ValueKey('tv-signin-close'),
        tag: tvEntry,
        title: t('Close'),
        subtitle: t('Breeze Cloud is not configured.'),
        onSelect: ui.closeSheet,
      );
    }
    if (_typing) return _form();

    final pairing = _pairing, code = '${pairing?['userCode'] ?? ''}';
    final data =
        '${pairing?['qrUri'] ?? pairing?['verificationUri'] ?? 'breeze://tv-auth?code=$code'}';
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox.square(
          dimension: 300,
          child: pairing == null || _expired
              ? DecoratedBox(
                  decoration: BoxDecoration(
                    color: palette.ink.withValues(alpha: 0.08),
                    borderRadius: BorderRadius.circular(16),
                  ),
                  child: Center(
                    child: _error == null && !_expired
                        ? CircularProgressIndicator(color: palette.accent)
                        : Icon(
                            Icons.qr_code_2_rounded,
                            size: 96,
                            color: palette.inkMuted,
                          ),
                  ),
                )
              : BreezeQrCode(
                  key: const ValueKey('tv-signin-qr'),
                  data: data,
                  label: t('Sign-in QR code'),
                  size: 300,
                ),
        ),
        const SizedBox(width: 34),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TvText(
                t(
                  'On your phone or PC, open Breeze → Settings → Breeze Cloud, then scan this code or type it:',
                ),
                size: 17,
                lines: 4,
              ),
              const SizedBox(height: 10),
              FittedBox(
                fit: BoxFit.scaleDown,
                child: TvText(
                  _expired
                      ? t('This code has expired.')
                      : pairing == null
                      ? '··· ···'
                      : _spaced(code),
                  key: const ValueKey('tv-signin-code'),
                  size: _expired ? 26 : 52,
                  weight: FontWeight.w800,
                  color: palette.accent,
                ),
              ),
              if (pairing != null && !_expired) ...[
                const SizedBox(height: 4),
                TvText.small(t('Waiting for your phone or PC…'), size: 15),
              ],
              _problem(),
              const SizedBox(height: 24),
              Wrap(
                spacing: 12,
                runSpacing: 12,
                children: [
                  TvButton(
                    key: const ValueKey('tv-signin-new-code'),
                    tag: tvEntry,
                    label: t('Generate new code'),
                    icon: Icons.refresh_rounded,
                    filled: _expired || _error != null,
                    onSelect: () {
                      unawaited(_pair());
                      setState(() {});
                    },
                  ),
                  TvButton(
                    key: const ValueKey('tv-signin-email'),
                    label: t('Sign in with email instead'),
                    onSelect: () {
                      _poll?.cancel();
                      setState(() {
                        _typing = true;
                        _error = null;
                      });
                      tvStartOver(context);
                    },
                  ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _form() => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      TvField(
        key: const ValueKey('tv-signin-email-field'),
        tag: tvEntry,
        controller: _email,
        hint: t('Email'),
        icon: Icons.alternate_email_rounded,
        keyboard: TextInputType.emailAddress,
      ),
      const SizedBox(height: 12),
      TvField(
        key: const ValueKey('tv-signin-password-field'),
        controller: _password,
        hint: t('Password'),
        icon: Icons.lock_outline_rounded,
        obscure: true,
        onSubmitted: (_) => unawaited(_submit()),
      ),
      _problem(),
      const SizedBox(height: 18),
      Row(
        children: [
          TvButton(
            key: const ValueKey('tv-signin-submit'),
            label: _busy ? t('Signing in…') : t('Sign in'),
            filled: true,
            onSelect: () => unawaited(_submit()),
          ),
          const SizedBox(width: 12),
          TvButton(
            key: const ValueKey('tv-signin-use-code'),
            label: t('Use a code instead'),
            icon: Icons.qr_code_2_rounded,
            onSelect: () {
              setState(() => _typing = false);
              unawaited(_pair());
              tvStartOver(context);
            },
          ),
        ],
      ),
    ],
  );
}
