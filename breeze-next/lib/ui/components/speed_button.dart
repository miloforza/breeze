import 'dart:async';
import 'package:flutter/material.dart';
import '../i18n/i18n.dart';
import '../state/ui_controller.dart';
import 'glass_menu.dart';

/// Picks how fast a podcast plays, in a glass menu that grows out of [from].
Future<void> openSpeedMenu(BuildContext from, BreezeUiController ui) async {
  final box = from.findRenderObject()! as RenderBox;
  final picked = await showBreezeMenu<double>(
    from,
    at: box.localToGlobal(box.size.center(Offset.zero)),
    label: t('Playback speed'),
    options: [
      for (final speed in BreezeUiController.podcastSpeeds)
        (
          value: speed,
          label: BreezeUiController.speedLabel(speed),
          id: 'speed-$speed',
        ),
    ],
    icon: (speed) => (speed - ui.playbackRate).abs() < 0.001
        ? Icons.check_rounded
        : Icons.speed_rounded,
  );
  if (picked != null) ui.setPlaybackRate(picked);
}

/// Makes [child] open the speeds when held, while a podcast plays.
class SpeedHold extends StatelessWidget {
  final BreezeUiController ui;
  final Widget child;
  const SpeedHold({super.key, required this.ui, required this.child});

  @override
  Widget build(BuildContext context) => !ui.hasSpeed
      ? child
      : GestureDetector(
          onLongPress: () {
            unawaited(Feedback.forLongPress(context));
            unawaited(openSpeedMenu(context, ui));
          },
          onSecondaryTap: () => unawaited(openSpeedMenu(context, ui)),
          child: child,
        );
}

/// The speed as a few small letters, beside the quality. Pressed, it opens the
/// same menu as holding Play.
class SpeedLabel extends StatelessWidget {
  final BreezeUiController ui;
  const SpeedLabel({super.key, required this.ui});

  @override
  Widget build(BuildContext context) {
    final palette = ui.palette, usual = (ui.playbackRate - 1).abs() < 0.001;
    return Semantics(
      button: true,
      label: t('Playback speed'),
      child: InkWell(
        onTap: () => unawaited(openSpeedMenu(context, ui)),
        borderRadius: BorderRadius.circular(999),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
          decoration: BoxDecoration(
            color: usual
                ? palette.ink.withValues(alpha: 0.10)
                : palette.accent.withValues(alpha: 0.22),
            borderRadius: BorderRadius.circular(999),
          ),
          child: Text(
            BreezeUiController.speedLabel(ui.playbackRate),
            style: TextStyle(
              color: palette.ink,
              fontSize: 12,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ),
    );
  }
}
