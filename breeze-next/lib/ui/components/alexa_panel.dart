import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../src/alexa.dart';
import '../i18n/i18n.dart';
import '../theme/tokens.dart';

/// Pairs Breeze with the Alexa skill, and tells how the last requests went.
class AlexaPanel extends StatefulWidget {
  final AlexaLink alexa;
  final BreezePalette palette;
  const AlexaPanel({super.key, required this.alexa, required this.palette});

  @override
  State<AlexaPanel> createState() => _AlexaPanelState();
}

class _AlexaPanelState extends State<AlexaPanel> {
  final _code = TextEditingController();
  bool _busy = false;
  String? _problem;
  AlexaPower? _power;
  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    // Back from Android's settings: they may have changed.
    _lifecycle = AppLifecycleListener(onResume: _look);
    _look();
  }

  Future<void> _look() async {
    try {
      final power = await widget.alexa.keeper?.power();
      if (mounted) setState(() => _power = power);
    } catch (_) {
      // The panel works without it.
    }
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    _code.dispose();
    super.dispose();
  }

  Future<void> _pair() async {
    setState(() {
      _busy = true;
      _problem = null;
    });
    try {
      await widget.alexa.pair(_code.text);
      _code.clear();
    } on AlexaRefusedCode {
      _problem = t('That code is wrong or too old. Ask Alexa for a new one.');
    } catch (_) {
      _problem = t('Could not reach the Alexa server. Try again.');
    }
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.alexa,
    builder: (context, _) {
      final alexa = widget.alexa, palette = widget.palette;
      final text = TextStyle(color: palette.ink, fontSize: 13.5);
      final muted = TextStyle(color: palette.inkMuted, fontSize: 12);
      final pairing =
          alexa.phase == AlexaPhase.unpaired ||
          alexa.phase == AlexaPhase.replaced;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (alexa.phase == AlexaPhase.replaced)
            Text(t('Another Breeze was paired with this Alexa.'), style: text),
          Text(switch (alexa.phase) {
            AlexaPhase.ready => t(
              'Ready. You can leave Breeze and turn the screen off.',
            ),
            AlexaPhase.connecting => t('Connecting to Alexa…'),
            _ => t(
              'Say “Alexa, abre minha vitrola” and type the code it tells you.',
            ),
          }, style: text),
          const SizedBox(height: 8),
          if (pairing)
            Row(
              children: [
                SizedBox(
                  width: 130,
                  child: TextField(
                    key: const ValueKey('alexa-code'),
                    controller: _code,
                    keyboardType: TextInputType.number,
                    inputFormatters: [
                      FilteringTextInputFormatter.digitsOnly,
                      LengthLimitingTextInputFormatter(6),
                    ],
                    style: text,
                    decoration: InputDecoration(labelText: t('Code')),
                    onSubmitted: _busy ? null : (_) => _pair(),
                  ),
                ),
                const SizedBox(width: 12),
                FilledButton(
                  key: const ValueKey('alexa-pair'),
                  onPressed: _busy ? null : _pair,
                  child: Text(t('Connect')),
                ),
              ],
            )
          else
            TextButton(
              key: const ValueKey('alexa-forget'),
              onPressed: alexa.forget,
              child: Text(t('Disconnect')),
            ),
          if (_problem case final problem?) Text(problem, style: muted),
          if (_power case final power? when !pairing)
            ..._background(alexa.keeper!, power, text, muted),
          for (final note in alexa.notes.take(12))
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: SelectableText(note, style: muted),
            ),
          if (_power case final power? when power.exits.isNotEmpty) ...[
            const SizedBox(height: 12),
            Text(t('Why Breeze closed before'), style: text),
            for (final exit in power.exits)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: SelectableText(
                  '${'${exit.at}'.substring(5, 19)}  $exit',
                  style: muted,
                ),
              ),
          ],
        ],
      );
    },
  );

  /// What still stands between Breeze and staying on with the screen off.
  List<Widget> _background(
    AlexaKeeper keeper,
    AlexaPower power,
    TextStyle text,
    TextStyle muted,
  ) {
    Widget button(String page, String label) => TextButton(
      key: ValueKey('alexa-$page'),
      onPressed: () => keeper.open(page).ignore(),
      child: Text(label),
    );
    return [
      if (!power.unrestricted) ...[
        Text(
          t('Android may still cut Breeze off to save battery.'),
          style: text,
        ),
        button('battery', t('Let Breeze run in the background')),
      ],
      if (power.xiaomi) ...[
        Text(
          t(
            'This phone has two more switches. Turn on Autostart for Breeze, and set its battery saver to “No restrictions”.',
          ),
          style: text,
        ),
        Wrap(
          children: [
            button('autostart', t('Autostart')),
            button('saver', t('Battery saver')),
          ],
        ),
      ],
    ];
  }
}
