import 'package:flutter/material.dart';
import '../i18n/i18n.dart';
import '../state/ui_controller.dart';

/// Shuffle and repeat in one button. Each tap goes on to the next: off,
/// repeat one, repeat all, shuffle.
class PlaybackModeButton extends StatelessWidget {
  final BreezeUiController ui;
  final double? size;
  final bool compact;

  const PlaybackModeButton({
    super.key,
    required this.ui,
    this.size,
    this.compact = false,
  });

  @override
  Widget build(BuildContext context) {
    final palette = ui.palette;
    final (icon, label) = ui.shuffle
        ? (Icons.shuffle_rounded, 'Shuffle')
        : switch (ui.repeatMode) {
            BreezeRepeatMode.one => (Icons.repeat_one_rounded, 'Repeat one'),
            BreezeRepeatMode.all => (Icons.repeat_rounded, 'Repeat all'),
            BreezeRepeatMode.off => (Icons.repeat_rounded, 'Shuffle and repeat'),
          };
    final on = ui.shuffle || ui.repeatMode != BreezeRepeatMode.off;
    return IconButton(
      onPressed: ui.cyclePlaybackMode,
      isSelected: on,
      icon: Icon(
        icon,
        size: size,
        color: on
            ? palette.accent
            : palette.ink.withValues(alpha: compact ? 0.78 : 1),
      ),
      visualDensity: compact ? VisualDensity.compact : null,
      tooltip: t(label),
    );
  }
}
