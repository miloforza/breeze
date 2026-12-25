import 'dart:async';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import '../../src/equalizer.dart' show autoEq;
import '../../src/headset.dart';
import '../i18n/i18n.dart';
import '../state/phone_actions.dart';
import '../state/ui_controller.dart';
import '../theme/tokens.dart';

/// What an output looks like: Apple's own symbols, best first, and the icon
/// that stands in where iOS has none of them.
typedef OutputLook = ({List<String> symbols, IconData icon});

const _phone = (symbols: ['iphone'], icon: Icons.phone_iphone_rounded);
const _over = (symbols: ['headphones'], icon: Icons.headphones_rounded);
const _buds = (symbols: ['earbuds'], icon: Icons.earbuds_rounded);
const _speaker = (
  symbols: ['hifispeaker.fill'],
  icon: Icons.speaker_rounded,
);

OutputLook outputLook(({String name, String port}) output) {
  final name = output.name.toLowerCase();
  switch (output.port) {
    case 'phone':
      return _phone;
    case 'wired':
      return (symbols: ['earpods', 'headphones'], icon: Icons.headphones_rounded);
    case 'car':
      return (symbols: ['car.fill'], icon: Icons.directions_car_rounded);
    case 'airplay':
      return (
        symbols: ['airplay.audio', 'airplayaudio'],
        icon: Icons.airplay_rounded,
      );
  }
  if (name.contains('airpods')) {
    if (name.contains('max')) {
      return (symbols: ['airpods.max', 'airpodsmax', 'headphones'], icon: _over.icon);
    }
    return (
      symbols: name.contains('pro')
          ? ['airpods.pro', 'airpodspro', 'airpods']
          : ['airpods.gen4', 'airpods.gen3', 'airpods'],
      icon: _buds.icon,
    );
  }
  if (matchHeadset(output.name).firstOrNull case final id?) {
    return switch (autoEq[id]!.type) {
      'Over-ear' || 'On-ear' => _over,
      _ => _buds,
    };
  }
  if (RegExp(r'buds|\bwf-|\bears?\b|tws|in-ear').hasMatch(name)) return _buds;
  if (RegExp(
    r'speaker|soundbar|soundlink|boom|\bflip\b|\bcharge\b|\becho\b|\bcaixa\b',
  ).hasMatch(name)) {
    return _speaker;
  }
  return _over;
}

/// Among the player's tools on an iPhone: what the music comes out of. A tap
/// opens iOS's own list of headphones and speakers.
class OutputButton extends StatefulWidget {
  final ApplePhone phone;
  final BreezePalette palette;
  const OutputButton({super.key, required this.phone, required this.palette});

  @override
  State<OutputButton> createState() => _OutputButtonState();
}

class _OutputButtonState extends State<OutputButton> {
  static final _drawn = <String, Uint8List?>{};
  String _key = '';

  Future<void> _draw(OutputLook look) async {
    final key = look.symbols.join(' ');
    if (key == _key) return;
    _key = key;
    if (_drawn.containsKey(key)) return;
    final png = await widget.phone.symbol(look.symbols);
    _drawn[key] = png;
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final palette = widget.palette, output = widget.phone.output;
    final look = outputLook(output);
    unawaited(_draw(look));
    final png = _drawn[look.symbols.join(' ')];
    final name = t(output.name);
    return _Output(
      key: const ValueKey('big-player-output'),
      label: '${t('Audio output')}: $name',
      name: name,
      palette: palette,
      onTap: () => unawaited(widget.phone.pickOutput()),
      icon: png == null
          ? Icon(look.icon, size: 22, color: palette.ink)
          : Image.memory(
              png,
              height: 24,
              color: palette.ink,
              gaplessPlayback: true,
            ),
    );
  }
}

/// The same place on every other device, and while another one is being
/// controlled: where Breeze plays.
class PlayOnButton extends StatelessWidget {
  final BreezeUiController ui;
  const PlayOnButton({super.key, required this.ui});

  @override
  Widget build(BuildContext context) {
    final palette = ui.palette, remote = ui.remote;
    final color = remote == null ? palette.ink : palette.accent;
    return _Output(
      key: const ValueKey('big-player-playon'),
      label: t('Play On · Audio Output'),
      name: remote?.deviceName ?? t('Play on'),
      palette: palette,
      onTap: () => ui.openSheet(BreezeSheetType.playOn),
      icon: Icon(Icons.devices_rounded, size: 22, color: color),
    );
  }
}

class _Output extends StatelessWidget {
  final String label, name;
  final Widget icon;
  final BreezePalette palette;
  final VoidCallback onTap;
  const _Output({
    super.key,
    required this.label,
    required this.name,
    required this.icon,
    required this.palette,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    label: label,
    excludeSemantics: true,
    child: InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(14),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 10, 14, 5),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(height: 24, child: Center(widthFactor: 1, child: icon)),
            const SizedBox(height: 4),
            Text(
              name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: palette.inkMuted,
                fontSize: 11.5,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
      ),
    ),
  );
}
