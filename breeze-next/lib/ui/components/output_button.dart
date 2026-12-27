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
    return PlayerToolButton(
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
    return PlayerToolButton(
      key: const ValueKey('big-player-playon'),
      label: t('Play On · Audio Output'),
      name: remote?.deviceName ?? t('Play on'),
      palette: palette,
      onTap: () => ui.openSheet(BreezeSheetType.playOn),
      icon: Icon(Icons.devices_rounded, size: 22, color: color),
    );
  }
}

/// One of the player's tools at the bottom: an icon with its name below. All of
/// them are built alike, so icons and names line up.
class PlayerToolButton extends StatelessWidget {
  /// For screen readers, where [name] says too little.
  final String label;
  final String name;

  /// On a narrow phone [name] gets a little smaller instead of being cut off.
  final bool wholeName;
  final Widget icon;
  final bool active;
  final BreezePalette palette;
  final VoidCallback onTap;

  const PlayerToolButton({
    super.key,
    required this.label,
    required this.name,
    this.wholeName = false,
    required this.icon,
    this.active = false,
    required this.palette,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final text = Text(
      name,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(
        color: active ? palette.accent : palette.inkMuted,
        fontSize: 12,
        height: 1.25,
        fontWeight: FontWeight.w600,
      ),
    );
    return Semantics(
      button: true,
      selected: active,
      label: label,
      excludeSemantics: true,
      onTap: onTap,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(14),
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: active ? palette.accent.withValues(alpha: 0.22) : null,
            borderRadius: BorderRadius.circular(14),
          ),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minWidth: 52, minHeight: 48),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(4, 8, 4, 6),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  SizedBox(
                    height: 24,
                    child: Center(widthFactor: 1, child: icon),
                  ),
                  const SizedBox(height: 4),
                  // One height for all, so a smaller name stays in line.
                  SizedBox(
                    height: MediaQuery.textScalerOf(context).scale(12) * 1.25,
                    child: wholeName
                        ? FittedBox(fit: BoxFit.scaleDown, child: text)
                        : text,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
