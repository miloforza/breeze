import 'dart:async';
import 'package:flutter/material.dart';
import '../../src/song_details.dart';
import '../i18n/i18n.dart';
import '../state/breeze_scope.dart';
import '../state/ui_controller.dart';
import '../theme/tokens.dart';
import 'big_player.dart' show BreezeBigPlayer;

int _here(BreezeUiController ui) =>
    Chapter.indexAt(ui.chapters, ui.playback.position);

/// Small gaps on a scrubber where chapters begin. [inset] is the room the
/// slider leaves at either end.
class ChapterMarks extends StatelessWidget {
  final double inset, height;
  final Widget child;
  const ChapterMarks({
    super.key,
    required this.child,
    this.inset = 12,
    this.height = 4,
  });

  @override
  Widget build(BuildContext context) {
    final ui = BreezeScope.of(context);
    final total = ui.totalDuration.inMilliseconds;
    if (ui.chapters.isEmpty || total <= 0) return child;
    return Stack(
      children: [
        child,
        Positioned.fill(
          child: IgnorePointer(
            child: CustomPaint(
              key: const ValueKey('chapter-marks'),
              painter: _Marks(
                [
                  for (final c in ui.chapters.skip(1))
                    if (c.start.inMilliseconds < total)
                      c.start.inMilliseconds / total,
                ],
                ui.palette.canvas,
                inset,
                height,
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _Marks extends CustomPainter {
  final List<double> at;
  final Color color;
  final double inset, height;
  const _Marks(this.at, this.color, this.inset, this.height);

  @override
  void paint(Canvas canvas, Size size) {
    final width = size.width - 2 * inset;
    if (width <= 0) return;
    final paint = Paint()..color = color;
    for (final part in at) {
      canvas.drawRect(
        Rect.fromCenter(
          center: Offset(inset + width * part, size.height / 2),
          width: 2,
          height: height + 1,
        ),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(_Marks old) =>
      old.color != color || old.inset != inset || !identical(old.at, at);
}

/// The chapter playing now, under the title; opens the list of all.
class ChapterLine extends StatelessWidget {
  const ChapterLine({super.key});

  @override
  Widget build(BuildContext context) {
    if (BreezeScope.of(context).chapters.isEmpty) {
      return const SizedBox.shrink();
    }
    return PlaybackProgress(
      select: _here,
      builder: (context, ui) {
        final palette = ui.palette, i = _here(ui);
        return InkWell(
          key: const ValueKey('chapter-line'),
          onTap: () => ui.openSheet(BreezeSheetType.chapters),
          borderRadius: BorderRadius.circular(8),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 3),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.segment_rounded, size: 15, color: palette.accent),
                const SizedBox(width: 5),
                Flexible(
                  child: Text(
                    i < 0 ? t('Chapters') : ui.chapters[i].title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: palette.accent, fontSize: 12.5),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// Every chapter; a press goes there.
class ChaptersSheet extends StatelessWidget {
  const ChaptersSheet({super.key});

  @override
  Widget build(BuildContext context) => PlaybackProgress(
    select: _here,
    builder: (context, ui) {
      final BreezePalette palette = ui.palette;
      final chapters = ui.chapters, now = _here(ui);
      if (chapters.isEmpty) {
        return Text(
          t('No chapters here.'),
          style: TextStyle(color: palette.inkMuted, fontSize: 13),
        );
      }
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final (i, c) in chapters.indexed)
            Material(
              type: MaterialType.transparency,
              child: InkWell(
                key: ValueKey('chapter-$i'),
                borderRadius: BorderRadius.circular(10),
                onTap: () => unawaited(ui.seekTo(c.start)),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    vertical: 10,
                    horizontal: 6,
                  ),
                  child: Row(
                    children: [
                      SizedBox(
                        width: 58,
                        child: Text(
                          BreezeBigPlayer.formatTime(c.start),
                          style: TextStyle(
                            color: i == now ? palette.accent : palette.inkMuted,
                            fontSize: 12.5,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                      ),
                      Expanded(
                        child: Text(
                          c.title,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: i == now ? palette.accent : palette.ink,
                            fontSize: 14,
                            fontWeight: i == now
                                ? FontWeight.w700
                                : FontWeight.w500,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
        ],
      );
    },
  );
}
