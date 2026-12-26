import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../src/account.dart' show CloudError;
import '../../src/json.dart';
import '../../src/wire.dart' show inviteCode, spacedCode;
import '../i18n/i18n.dart';
import '../state/breeze_scope.dart';
import '../state/ui_controller.dart';
import '../theme/breeze_brand.dart';
import '../theme/tokens.dart';
import 'backup_codes.dart';
import 'qr_code.dart';

enum _Step { signIn, create, reset, device, welcome }

/// Signing in, creating an account, resetting a password and pairing, on every
/// platform. The waves behind the wordmark liven up while the user types.
class BreezeSignInSheet extends StatefulWidget {
  const BreezeSignInSheet({super.key});

  @override
  State<BreezeSignInSheet> createState() => _BreezeSignInSheetState();
}

class _BreezeSignInSheetState extends State<BreezeSignInSheet> {
  final _email = TextEditingController(),
      _password = TextEditingController(),
      _confirm = TextEditingController(),
      _name = TextEditingController(),
      _invite = TextEditingController(),
      _code = TextEditingController();
  _Step _step = _Step.signIn;
  bool _busy = false, _hidden = true, _typing = false;
  String? _error;
  int _errors = 0;
  Json? _pairing;
  Timer? _poll, _leave;
  late final BreezeUiController _ui = BreezeScope.of(context);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_name.text.isEmpty) _name.text = _ui.displayProfileName;
  }

  @override
  void dispose() {
    _poll?.cancel();
    _leave?.cancel();
    for (final c in [_email, _password, _confirm, _name, _invite, _code]) {
      c.dispose();
    }
    super.dispose();
  }

  void _go(_Step step) {
    _poll?.cancel();
    setState(() {
      _step = step;
      _error = null;
      _pairing = null;
      _confirm.clear();
    });
    if (step == _Step.device) unawaited(_pair());
  }

  void _fail(String message) {
    if (!mounted) return;
    setState(() {
      _busy = false;
      _error = message;
      _errors++;
    });
  }

  static String _reason(Object e) => switch (e) {
    CloudError(:final message) when message != 'Request failed' => t(message),
    _ => t('Could not sign in right now.'),
  };

  Future<void> _submit() async {
    if (_busy) return;
    final cloud = _ui.cloud!, phone = _ui.phone;
    final email = _email.text.trim(), password = _password.text;
    final step = _step;
    var invite = '';
    if (step == _Step.create) {
      try {
        invite = inviteCode(_invite.text);
      } on FormatException {
        return _fail(t('Enter the invite code or link you received.'));
      }
      if (_name.text.trim().isEmpty) {
        return _fail(t('Enter a username of 1 to 40 characters.'));
      }
    }
    if (step == _Step.reset && (email.isEmpty || _code.text.trim().isEmpty)) {
      return _fail(t('Enter your email and a backup code.'));
    }
    if (email.isEmpty || password.isEmpty) {
      return _fail(t('Enter your email and password.'));
    }
    if (step != _Step.signIn &&
        (password.length < 8 || password.length > 128)) {
      return _fail(t('Password must be between 8 and 128 characters.'));
    }
    if (step == _Step.create && password != _confirm.text) {
      return _fail(t("The passwords don't match."));
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    // Long enough to be noticed, even when the server answers at once.
    final seen = Future<void>.delayed(const Duration(milliseconds: 450));
    // The codes are shown only once, so they must appear even if this popup
    // was closed while the account was being made.
    final navigator = Navigator.of(context);
    try {
      var codes = const <String>[];
      switch (step) {
        case _Step.create:
          codes = await cloud.register(
            email,
            password,
            _name.text.trim(),
            inviteCode: invite,
          );
        case _Step.reset:
          await cloud.resetPassword(email, _code.text.trim(), password);
        default:
          await cloud.signIn(email, password);
      }
      await seen;
      TextInput.finishAutofillContext();
      if (codes.isNotEmpty) {
        final kept = await cloud.keepBackupCodes(codes);
        if (navigator.mounted) {
          await showDialog<void>(
            context: navigator.context,
            barrierDismissible: false,
            builder: (_) => BackupCodesDialog(
              codes: codes,
              phone: phone,
              save: _ui.onSaveImage,
              notKept: !kept,
            ),
          );
        }
      }
      _welcome();
    } catch (e) {
      await seen;
      _fail(_reason(e));
    }
  }

  void _welcome() {
    if (!mounted) return;
    _poll?.cancel();
    FocusScope.of(context).unfocus();
    setState(() {
      _busy = false;
      _step = _Step.welcome;
    });
    _leave = Timer(const Duration(milliseconds: 1900), () {
      if (_ui.activeSheet != BreezeSheetType.signIn) return;
      // Back to the other device that was waiting for this.
      final code = _ui.signInCode;
      code == null ? _ui.closeSheet() : _ui.askToApprove(code);
    });
  }

  Future<void> _pair() async {
    final cloud = _ui.cloud!;
    try {
      final pairing = await cloud.startPairing();
      if (!mounted || _step != _Step.device) return;
      setState(() => _pairing = pairing);
      _poll = Timer.periodic(const Duration(seconds: 5), (timer) async {
        try {
          if (await cloud.pollPairing('${pairing['deviceCode']}') &&
              timer.isActive) {
            _welcome();
          }
        } catch (_) {
          if (!timer.isActive) return;
          timer.cancel();
          if (mounted) setState(() => _pairing = null);
          _fail(t('This code has expired.'));
        }
      });
    } catch (e) {
      _fail(_reason(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = _ui.palette;
    final (title, subtitle) = switch (_step) {
      _Step.signIn => (
        t('Welcome back'),
        _ui.signInCode == null
            ? t('Your playlists, likes and podcasts, on every device.')
            : t('Sign in here first, then you can approve the other device.'),
      ),
      _Step.create => (
        t('Make yourself at home'),
        t('One account for your music everywhere.'),
      ),
      _Step.reset => (
        t('Reset password'),
        t('Use one of the backup codes you saved.'),
      ),
      _Step.device => (
        t('Sign in with another device'),
        t('Scan this with a phone that is already signed in.'),
      ),
      _Step.welcome => (
        _ui.displayProfileName.isEmpty
            ? t("You're in!")
            : t("You're in, {name}!", {'name': _ui.displayProfileName}),
        t('Enjoy the breeze.'),
      ),
    };
    final tabs = _step == _Step.signIn || _step == _Step.create;

    return Focus(
      onFocusChange: (v) => setState(() => _typing = v),
      skipTraversal: true,
      canRequestFocus: false,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _Hero(
            palette: palette,
            energy: _busy || _step == _Step.welcome
                ? 1
                : _typing
                ? 0.75
                : 0.45,
            welcome: _step == _Step.welcome,
          ),
          AnimatedSwitcher(
            duration: BreezeTokens.motion(
              context,
              const Duration(milliseconds: 260),
            ),
            child: Column(
              key: ValueKey(_step),
              children: [
                Text(
                  title,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: palette.ink,
                    fontSize: 22,
                    fontWeight: FontWeight.w800,
                    letterSpacing: -0.5,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  subtitle,
                  textAlign: TextAlign.center,
                  style: TextStyle(color: palette.inkMuted, fontSize: 13),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          if (tabs) ...[
            _Tabs(
              palette: palette,
              create: _step == _Step.create,
              onChanged: _busy
                  ? null
                  : (create) => _go(create ? _Step.create : _Step.signIn),
            ),
            const SizedBox(height: 14),
          ],
          AnimatedSize(
            duration: BreezeTokens.motion(
              context,
              const Duration(milliseconds: 280),
            ),
            curve: Curves.easeOutCubic,
            alignment: Alignment.topCenter,
            child: switch (_step) {
              _Step.welcome => const SizedBox(
                width: double.infinity,
                height: 8,
              ),
              _Step.device => _deviceStep(palette),
              _ => _form(palette),
            },
          ),
        ],
      ),
    );
  }

  Widget _errorText(BreezePalette palette) => _error == null
      ? const SizedBox.shrink()
      : TweenAnimationBuilder<double>(
          key: ValueKey(_errors),
          tween: Tween(begin: 1, end: 0),
          duration: BreezeTokens.motion(
            context,
            const Duration(milliseconds: 380),
          ),
          builder: (context, v, child) => Transform.translate(
            offset: Offset(7 * v * math.sin(v * math.pi * 5), 0),
            child: child,
          ),
          child: Semantics(
            liveRegion: true,
            child: Container(
              key: const ValueKey('sign-in-error'),
              margin: const EdgeInsets.only(bottom: 10),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
              decoration: BoxDecoration(
                color: palette.likePink.withValues(alpha: 0.14),
                borderRadius: BorderRadius.circular(14),
              ),
              child: Text(
                _error!,
                textAlign: TextAlign.center,
                style: TextStyle(color: palette.ink, fontSize: 12.5),
              ),
            ),
          ),
        );

  Widget _form(BreezePalette palette) {
    final create = _step == _Step.create, reset = _step == _Step.reset;
    Widget field(
      String key,
      TextEditingController controller,
      String label,
      IconData icon, {
      bool secret = false,
      bool last = false,
      bool focus = false,
      String? hint,
      int max = 254,
      TextInputType? keyboard,
      List<String>? autofill,
    }) => Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: TextField(
        key: ValueKey(key),
        controller: controller,
        // Keeps the focus and the keyboard while signing in.
        readOnly: _busy,
        autofocus: focus && _ui.phone == null,
        obscureText: secret && _hidden,
        autocorrect: false,
        enableSuggestions: !secret,
        keyboardType: keyboard,
        autofillHints: autofill,
        inputFormatters: [LengthLimitingTextInputFormatter(max)],
        textInputAction: last ? TextInputAction.done : TextInputAction.next,
        onSubmitted: last ? (_) => unawaited(_submit()) : null,
        style: TextStyle(color: palette.ink, fontSize: 14.5),
        decoration: InputDecoration(
          labelText: t(label),
          hintText: hint,
          hintStyle: TextStyle(color: palette.inkMuted.withValues(alpha: 0.6)),
          labelStyle: TextStyle(color: palette.inkMuted, fontSize: 13.5),
          prefixIcon: Icon(icon, size: 19, color: palette.inkMuted),
          suffixIcon: secret
              ? ExcludeFocus(
                  // Tab goes on to the next field, not to the eye.
                  child: IconButton(
                    onPressed: () => setState(() => _hidden = !_hidden),
                    tooltip: _hidden ? t('Show password') : t('Hide password'),
                    icon: Icon(
                      _hidden
                          ? Icons.visibility_rounded
                          : Icons.visibility_off_rounded,
                      size: 18,
                      color: palette.inkMuted,
                    ),
                  ),
                )
              : null,
          filled: true,
          fillColor: palette.ink.withValues(alpha: 0.06),
          isDense: true,
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(18),
            borderSide: BorderSide.none,
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(18),
            borderSide: BorderSide(color: palette.accent, width: 1.4),
          ),
        ),
      ),
    );

    return AutofillGroup(
      // Only one that worked is offered to the password manager.
      onDisposeAction: AutofillContextAction.cancel,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (create) ...[
            field(
              'sign-in-invite',
              _invite,
              'Invite code',
              Icons.local_activity_rounded,
              hint: 'K7NP-4X2M',
              max: 300,
            ),
            field(
              'sign-in-name',
              _name,
              'Display name',
              Icons.face_rounded,
              max: 40,
              autofill: const [AutofillHints.nickname],
            ),
          ],
          field(
            'sign-in-email',
            _email,
            'Email',
            Icons.mail_rounded,
            focus: !create,
            keyboard: TextInputType.emailAddress,
            autofill: const [AutofillHints.username, AutofillHints.email],
          ),
          if (reset)
            field('sign-in-code', _code, 'Backup code', Icons.vpn_key_rounded),
          field(
            'sign-in-password',
            _password,
            reset ? 'New password' : 'Password',
            Icons.lock_rounded,
            secret: true,
            last: !create,
            max: 128,
            autofill: [
              create || reset
                  ? AutofillHints.newPassword
                  : AutofillHints.password,
            ],
          ),
          if (create)
            field(
              'sign-in-confirm',
              _confirm,
              'Confirm password',
              Icons.lock_rounded,
              secret: true,
              last: true,
              max: 128,
            ),
          _errorText(palette),
          _SubmitButton(
            palette: palette,
            busy: _busy,
            label: switch (_step) {
              _Step.create => t('Create account'),
              _Step.reset => t('Reset password'),
              _ => t('Sign in'),
            },
            busyLabel: switch (_step) {
              _Step.create => t('Creating your account…'),
              _Step.reset => t('Resetting your password…'),
              _ => t('Signing in…'),
            },
            onPressed: () => unawaited(_submit()),
          ),
          const SizedBox(height: 6),
          if (create)
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 4, 8, 0),
              child: Text(
                '${t('Breeze accounts are invite-only. Paste the invite link or code you received.')} '
                "${t("Breeze doesn't send emails. After you sign up you'll get backup codes. They're the only way to reset a forgotten password.")}",
                textAlign: TextAlign.center,
                style: TextStyle(color: palette.inkMuted, fontSize: 11.5),
              ),
            )
          else
            Wrap(
              alignment: WrapAlignment.center,
              children: [
                if (reset)
                  _link('sign-in-back', 'Back', () => _go(_Step.signIn))
                else ...[
                  _link(
                    'sign-in-forgot',
                    'Forgot password?',
                    () => _go(_Step.reset),
                  ),
                ],
              ],
            ),
          if (!create && !reset)
            OutlinedButton.icon(
              key: const ValueKey('sign-in-device'),
              onPressed: _busy ? null : () => _go(_Step.device),
              icon: const Icon(Icons.qr_code_rounded, size: 18),
              label: Text(t('Sign in with another device')),
            ),
        ],
      ),
    );
  }

  Widget _link(String key, String label, VoidCallback onTap) => TextButton(
    key: ValueKey(key),
    onPressed: _busy ? null : onTap,
    child: Text(t(label), style: const TextStyle(fontSize: 13)),
  );

  Widget _deviceStep(BreezePalette palette) {
    final pairing = _pairing;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (pairing != null) ...[
          Center(
            child: BreezeQrCode(
              key: const ValueKey('sign-in-qr'),
              data:
                  '${pairing['qrUri'] ?? pairing['verificationUri'] ?? 'breeze://tv-auth?code=${pairing['userCode']}'}',
              label: t('Sign-in QR code'),
            ),
          ),
          const SizedBox(height: 12),
          SelectableText(
            spacedCode('${pairing['userCode']}'),
            key: const ValueKey('sign-in-pair-code'),
            textAlign: TextAlign.center,
            style: TextStyle(
              color: palette.ink,
              fontSize: 24,
              fontWeight: FontWeight.w800,
              letterSpacing: 5,
            ),
          ),
          Text(
            t('Or type this code there: Settings → your account → Sign in on a TV or another device.'),
            textAlign: TextAlign.center,
            style: TextStyle(color: palette.inkMuted, fontSize: 12),
          ),
        ] else if (_error == null)
          const Padding(
            padding: EdgeInsets.all(40),
            child: Center(child: CircularProgressIndicator()),
          ),
        _errorText(palette),
        Wrap(
          alignment: WrapAlignment.center,
          children: [
            if (_error != null)
              _link('sign-in-retry', 'Try again', () => _go(_Step.device)),
            _link('sign-in-back', 'Back', () => _go(_Step.signIn)),
          ],
        ),
      ],
    );
  }
}

/// Dips when pressed or when Enter starts it, then plays sound bars and a sweep
/// of light until the server answers.
class _SubmitButton extends StatefulWidget {
  final BreezePalette palette;
  final bool busy;
  final String label, busyLabel;
  final VoidCallback onPressed;
  const _SubmitButton({
    required this.palette,
    required this.busy,
    required this.label,
    required this.busyLabel,
    required this.onPressed,
  });

  @override
  State<_SubmitButton> createState() => _SubmitButtonState();
}

class _SubmitButtonState extends State<_SubmitButton>
    with TickerProviderStateMixin {
  late final AnimationController _loop = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1100),
  );
  late final AnimationController _press = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 320),
  );
  static final _dip = TweenSequence<double>([
    TweenSequenceItem(
      tween: Tween(
        begin: 1.0,
        end: 0.94,
      ).chain(CurveTween(curve: Curves.easeOut)),
      weight: 35,
    ),
    TweenSequenceItem(
      tween: Tween(
        begin: 0.94,
        end: 1.0,
      ).chain(CurveTween(curve: Curves.easeOutBack)),
      weight: 65,
    ),
  ]);

  @override
  void didUpdateWidget(_SubmitButton old) {
    super.didUpdateWidget(old);
    if (widget.busy == old.busy) return;
    if (!widget.busy) {
      _loop.reset();
    } else if (!BreezeTokens.isReducedMotion(context)) {
      unawaited(_press.forward(from: 0));
      unawaited(_loop.repeat());
    }
  }

  @override
  void dispose() {
    _loop.dispose();
    _press.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.palette, busy = widget.busy;
    final style = TextStyle(
      color: p.accentInk,
      fontSize: 15,
      fontWeight: FontWeight.w700,
    );
    return Semantics(
      liveRegion: busy,
      child: ScaleTransition(
        scale: _dip.animate(_press),
        child: AnimatedBuilder(
          animation: _loop,
          builder: (context, child) => DecoratedBox(
            position: DecorationPosition.foreground,
            decoration: ShapeDecoration(
              shape: const StadiumBorder(),
              gradient: LinearGradient(
                begin: Alignment(-3 + 5 * _loop.value, 0),
                end: Alignment(-1.4 + 5 * _loop.value, 0),
                colors: [
                  Colors.white.withValues(alpha: 0),
                  Colors.white.withValues(alpha: _loop.isAnimating ? 0.34 : 0),
                  Colors.white.withValues(alpha: 0),
                ],
              ),
            ),
            child: child,
          ),
          child: FilledButton(
            key: const ValueKey('sign-in-submit'),
            // Still looks alive while busy; _submit ignores a second press.
            onPressed: widget.onPressed,
            style: FilledButton.styleFrom(
              backgroundColor: p.accent,
              foregroundColor: p.accentInk,
              shape: const StadiumBorder(),
              minimumSize: const Size.fromHeight(48),
            ),
            child: AnimatedSwitcher(
              duration: BreezeTokens.motion(
                context,
                const Duration(milliseconds: 200),
              ),
              child: busy
                  ? Row(
                      key: const ValueKey('sign-in-busy'),
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        SizedBox(
                          width: 20,
                          height: 18,
                          child: CustomPaint(
                            painter: _BarsPainter(_loop, p.accentInk),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Flexible(
                          child: Text(
                            widget.busyLabel,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: style,
                          ),
                        ),
                      ],
                    )
                  : Text(
                      widget.label,
                      key: ValueKey(widget.label),
                      style: style,
                    ),
            ),
          ),
        ),
      ),
    );
  }
}

class _BarsPainter extends CustomPainter {
  final Animation<double> loop;
  final Color color;
  _BarsPainter(this.loop, this.color) : super(repaint: loop);

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = 3
      ..strokeCap = StrokeCap.round;
    for (var i = 0; i < 4; i++) {
      final x = 2 + i * (size.width - 4) / 3;
      final h =
          (0.55 + 0.45 * math.sin(loop.value * math.pi * 2 + i * 1.5)) *
          (size.height - 5) /
          2;
      canvas.drawLine(
        Offset(x, size.height / 2 - h),
        Offset(x, size.height / 2 + h),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(_BarsPainter old) => old.color != color;
}

/// The wordmark over soft sound waves.
class _Hero extends StatefulWidget {
  final BreezePalette palette;
  final double energy;
  final bool welcome;
  const _Hero({
    required this.palette,
    required this.energy,
    required this.welcome,
  });

  @override
  State<_Hero> createState() => _HeroState();
}

class _HeroState extends State<_Hero> with SingleTickerProviderStateMixin {
  late final AnimationController _loop = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 9),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (BreezeTokens.isReducedMotion(context)) {
      _loop.stop();
    } else if (!_loop.isAnimating) {
      unawaited(_loop.repeat());
    }
  }

  @override
  void dispose() {
    _loop.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.palette;
    return SizedBox(
      height: 112,
      child: Stack(
        alignment: Alignment.center,
        children: [
          Positioned.fill(
            child: ExcludeSemantics(
              child: TweenAnimationBuilder<double>(
                tween: Tween(end: widget.energy),
                duration: const Duration(milliseconds: 600),
                curve: Curves.easeOutCubic,
                builder: (context, energy, _) => RepaintBoundary(
                  child: CustomPaint(
                    painter: _WavesPainter(_loop, energy, p.accent, p.brandDot),
                  ),
                ),
              ),
            ),
          ),
          AnimatedSwitcher(
            duration: BreezeTokens.motion(
              context,
              const Duration(milliseconds: 420),
            ),
            transitionBuilder: (child, a) => FadeTransition(
              opacity: CurvedAnimation(
                parent: a,
                curve: const Interval(0, 0.6),
              ),
              child: ScaleTransition(
                scale: Tween(
                  begin: 0.6,
                  end: 1.0,
                ).chain(CurveTween(curve: Curves.easeOutBack)).animate(a),
                child: child,
              ),
            ),
            child: widget.welcome
                ? Icon(
                    Icons.favorite_rounded,
                    key: const ValueKey('sign-in-welcome'),
                    size: 58,
                    color: p.likePink,
                  )
                : BreezeWordmark(palette: p, fontSize: 40, animateOnShow: true),
          ),
        ],
      ),
    );
  }
}

class _WavesPainter extends CustomPainter {
  final Animation<double> loop;
  final double energy;
  final Color accent, dot;
  _WavesPainter(this.loop, this.energy, this.accent, this.dot)
    : super(repaint: loop);

  @override
  void paint(Canvas canvas, Size size) {
    final phase = loop.value * math.pi * 2;
    // (whole turns per loop, so it never jumps; waves across; height; opacity)
    const waves = [
      (1, 1.3, 1.0, 0.30),
      (-2, 1.9, 0.8, 0.42),
      (3, 2.6, 0.6, 0.60),
    ];
    for (final (i, (turns, across, height, alpha)) in waves.indexed) {
      final path = Path();
      for (var x = 0.0; x <= size.width; x += 3) {
        final u = x / size.width;
        final y =
            size.height / 2 +
            math.sin(u * math.pi * 2 * across + phase * turns) *
                math.sin(u * math.pi) *
                size.height *
                0.46 *
                height *
                energy;
        x == 0 ? path.moveTo(x, y) : path.lineTo(x, y);
      }
      canvas.drawPath(
        path,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeCap = StrokeCap.round
          ..strokeWidth = 5.0 - i * 1.4
          ..shader = LinearGradient(
            colors: [
              accent.withValues(alpha: 0),
              accent.withValues(alpha: alpha),
              dot.withValues(alpha: alpha),
              dot.withValues(alpha: 0),
            ],
            stops: const [0, 0.35, 0.7, 1],
          ).createShader(Offset.zero & size),
      );
    }
  }

  @override
  bool shouldRepaint(_WavesPainter old) =>
      old.energy != energy || old.accent != accent || old.dot != dot;
}

class _Tabs extends StatelessWidget {
  final BreezePalette palette;
  final bool create;
  final ValueChanged<bool>? onChanged;
  const _Tabs({
    required this.palette,
    required this.create,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    final duration = BreezeTokens.motion(
      context,
      const Duration(milliseconds: 300),
    );
    return Container(
      height: 42,
      padding: const EdgeInsets.all(4),
      decoration: ShapeDecoration(
        color: palette.ink.withValues(alpha: 0.07),
        shape: const StadiumBorder(),
      ),
      child: Stack(
        children: [
          AnimatedAlign(
            duration: duration,
            curve: Curves.easeOutBack,
            alignment: create ? Alignment.centerRight : Alignment.centerLeft,
            child: FractionallySizedBox(
              widthFactor: 0.5,
              heightFactor: 1,
              child: DecoratedBox(
                decoration: ShapeDecoration(
                  color: palette.accent,
                  shape: const StadiumBorder(),
                ),
              ),
            ),
          ),
          Row(
            children: [
              for (final (key, label, value) in const [
                ('sign-in-tab', 'Sign in', false),
                ('sign-in-tab-create', 'Create account', true),
              ])
                Expanded(
                  child: Semantics(
                    button: true,
                    selected: create == value,
                    child: InkWell(
                      key: ValueKey(key),
                      customBorder: const StadiumBorder(),
                      onTap: onChanged == null ? null : () => onChanged!(value),
                      child: Center(
                        child: AnimatedDefaultTextStyle(
                          duration: duration,
                          style: DefaultTextStyle.of(context).style.copyWith(
                            color: create == value
                                ? palette.accentInk
                                : palette.ink,
                            fontSize: 13.5,
                            fontWeight: FontWeight.w700,
                          ),
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Text(t(label), maxLines: 1),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}
