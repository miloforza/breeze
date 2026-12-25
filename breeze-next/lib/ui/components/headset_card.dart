import 'dart:async';
import 'package:flutter/material.dart';
import '../../src/equalizer.dart' as eq;
import '../../src/headset.dart';
import '../i18n/i18n.dart';
import '../state/breeze_scope.dart';
import '../state/ui_controller.dart';
import '../theme/glass_surface.dart';
import '../theme/tokens.dart';
import 'glass_menu.dart';

String outputLabel(AudioOutput output) => output.speaker
    ? t('Speakers')
    : output.jack
    ? t('Headphones')
    : output.name;

String _model(String id) {
  final p = eq.autoEq[id]!;
  return '${p.brand} ${p.model}';
}

/// A small card that slides in when a known headset connects and asks whether
/// to use its profile. Everything behind it stays usable, the music plays on,
/// and it leaves by itself.
class BreezeHeadsetCard extends StatefulWidget {
  const BreezeHeadsetCard({super.key});

  static const stays = Duration(seconds: 15);

  @override
  State<BreezeHeadsetCard> createState() => _BreezeHeadsetCardState();
}

class _BreezeHeadsetCardState extends State<BreezeHeadsetCard> {
  Timer? _clock;
  int _left = 0;
  bool _hovered = false;

  // Kept while the card slides away.
  AudioOutput? _output;
  List<String> _candidates = const [];
  String? _picked;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final ui = BreezeScope.of(context);
    if (ui.headsetCandidates.isEmpty || ui.output == null) {
      _clock?.cancel();
      _clock = null;
      return;
    }
    if (_clock != null && _output == ui.output) return;
    _output = ui.output;
    _candidates = ui.headsetCandidates;
    // An open question gets no default, so nobody confirms a wrong guess.
    _picked = _candidates.length == 1 ? _candidates.single : null;
    _left = BreezeHeadsetCard.stays.inSeconds;
    _clock?.cancel();
    _clock = Timer.periodic(const Duration(seconds: 1), (_) => _tick(ui));
  }

  /// Only counts while the card can be seen and nobody is busy with it.
  void _tick(BreezeUiController ui) {
    final app = WidgetsBinding.instance.lifecycleState;
    final waiting =
        _hovered ||
        ui.activeSheet != null ||
        ui.opening != null ||
        app == AppLifecycleState.hidden ||
        app == AppLifecycleState.paused ||
        ModalRoute.of(context)?.isCurrent == false;
    if (!waiting && --_left <= 0) ui.dismissHeadset();
  }

  @override
  void dispose() {
    _clock?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ui = BreezeScope.of(context);
    final visible = ui.headsetCandidates.isNotEmpty && ui.activeSheet == null;
    final top = MediaQuery.paddingOf(context).top + 14;
    final still = BreezeTokens.isReducedMotion(context);
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: visible ? 1 : 0),
      duration: BreezeTokens.motion(context, BreezeTokens.sheetDuration),
      curve: visible ? BreezeTokens.springCurve : Curves.easeInCubic,
      builder: (context, shown, card) => shown <= 0.001 || _output == null
          ? const SizedBox.shrink()
          : Stack(
              children: [
                // Moved by layout, so the glass keeps bending what is behind.
                Positioned(
                  top: still ? top : top - (1 - shown) * 220,
                  left: 12,
                  right: 12,
                  child: IgnorePointer(ignoring: !visible, child: card),
                ),
              ],
            ),
      child: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 400),
          child: _output == null ? null : _card(ui),
        ),
      ),
    );
  }

  Widget _card(BreezeUiController ui) {
    final palette = ui.palette;
    final several = _candidates.length > 1;
    final picked = _picked;
    final output = _output!;
    void answer(HeadsetChoice choice) =>
        ui.answerHeadset(choice, picked ?? _candidates.first);
    final compact = ButtonStyle(
      visualDensity: VisualDensity.compact,
      padding: const WidgetStatePropertyAll(
        EdgeInsets.symmetric(horizontal: 10),
      ),
      textStyle: const WidgetStatePropertyAll(
        TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
      ),
    );
    Widget label(String text) =>
        FittedBox(fit: BoxFit.scaleDown, child: Text(text, maxLines: 1));

    return MouseRegion(
      onEnter: (_) => _hovered = true,
      onExit: (_) => _hovered = false,
      child: GestureDetector(
        onVerticalDragEnd: (d) {
          if ((d.primaryVelocity ?? 0) < -100) ui.dismissHeadset();
        },
        child: Semantics(
          liveRegion: true,
          container: true,
          child: BreezeGlassSurface(
            key: const ValueKey('headset-card'),
            borderRadius: BorderRadius.circular(24),
            appearance: ui.glassAppearance,
            themeMode: ui.themeMode,
            elevatedSheet: true,
            padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
            child: Material(
              type: MaterialType.transparency,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Icon(Icons.headphones_rounded, color: palette.accent),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              outputLabel(output),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: palette.ink,
                                fontSize: 14,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            Text(
                              output.jack && !several
                                  ? t('Use the {model} sound profile?', {
                                      'model': _model(_candidates.single),
                                    })
                                  : t('Use its sound profile?'),
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: palette.inkMuted,
                                fontSize: 12.5,
                              ),
                            ),
                          ],
                        ),
                      ),
                      IconButton(
                        key: const ValueKey('headset-close'),
                        visualDensity: VisualDensity.compact,
                        tooltip: t('Close'),
                        onPressed: ui.dismissHeadset,
                        icon: Icon(
                          Icons.close_rounded,
                          size: 18,
                          color: palette.inkMuted,
                        ),
                      ),
                    ],
                  ),
                  if (several) ...[
                    const SizedBox(height: 8),
                    BreezeGlassMenu<String?>(
                      key: const ValueKey('headset-model'),
                      label: t('Choose your model'),
                      placeholder: t('Choose your model'),
                      expand: true,
                      options: [
                        for (final id in _candidates)
                          (
                            value: id,
                            label: _model(id),
                            id: 'headset-model-$id',
                          ),
                      ],
                      selected: picked,
                      onSelected: (id) => setState(() {
                        _picked = id;
                        _left = BreezeHeadsetCard.stays.inSeconds;
                      }),
                    ),
                  ],
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        child: FilledButton(
                          key: const ValueKey('headset-always'),
                          style: compact,
                          onPressed: picked == null
                              ? null
                              : () => answer(HeadsetChoice.always),
                          child: label(t('Always')),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: OutlinedButton(
                          key: const ValueKey('headset-once'),
                          style: compact,
                          onPressed: picked == null
                              ? null
                              : () => answer(HeadsetChoice.once),
                          child: label(t('Just this time')),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: TextButton(
                          key: const ValueKey('headset-never'),
                          style: compact,
                          onPressed: () => answer(HeadsetChoice.never),
                          child: label(t('Never')),
                        ),
                      ),
                    ],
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
