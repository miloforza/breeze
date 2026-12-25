import 'dart:async';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../src/models.dart';
import '../i18n/i18n.dart';
import '../state/breeze_scope.dart';
import '../theme/tokens.dart';

/// Swiping a song row right plays it next, further right adds it to the end of
/// the queue, and left likes it. Only fingers and pens swipe, so nothing
/// changes for a mouse.
class SwipeActions extends StatefulWidget {
  final Track track;
  final Widget child;
  const SwipeActions({super.key, required this.track, required this.child});

  @override
  State<SwipeActions> createState() => _SwipeActionsState();
}

enum _Swipe { none, next, queue, like }

class _SwipeActionsState extends State<SwipeActions>
    with SingleTickerProviderStateMixin {
  static const _first = 64.0, _second = 168.0;
  late final AnimationController _x = AnimationController.unbounded(
    vsync: this,
    value: 0,
  );
  _Swipe _armed = _Swipe.none;

  _Swipe get _at => _x.value >= _second
      ? _Swipe.queue
      : _x.value >= _first
      ? _Swipe.next
      : _x.value <= -_first
      ? _Swipe.like
      : _Swipe.none;

  void _move(DragUpdateDetails d) {
    final next = _x.value + d.delta.dx;
    // Harder to pull once everything it can do has been reached.
    final over = next > _second || next < -_first;
    _x.value = over ? _x.value + d.delta.dx * 0.35 : next;
    if (_at != _armed) {
      _armed = _at;
      if (_armed != _Swipe.none) unawaited(HapticFeedback.selectionClick());
    }
  }

  void _end([DragEndDetails? _]) {
    final ui = BreezeScope.of(context), track = widget.track, done = _armed;
    _armed = _Swipe.none;
    if (BreezeTokens.isReducedMotion(context)) {
      _x.value = 0;
    } else {
      unawaited(
        _x.animateTo(
          0,
          duration: const Duration(milliseconds: 240),
          curve: Curves.easeOutCubic,
        ),
      );
    }
    if (done == _Swipe.none) return;
    unawaited(HapticFeedback.mediumImpact());
    switch (done) {
      case _Swipe.next:
        ui.playNext(track);
        ui.showToast(t('Playing next'));
      case _Swipe.queue:
        ui.addToQueue(track);
        ui.showToast(t('Added to queue'));
      case _Swipe.like:
        final liked = ui.reactionFor(track.id) == Reaction.like;
        ui.toggleLike(track);
        ui.showToast(t(liked ? 'Like removed' : 'Added to Liked songs'));
      case _Swipe.none:
    }
  }

  void _cancel() {
    _armed = _Swipe.none;
    _end();
  }

  @override
  void dispose() {
    _x.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => RawGestureDetector(
    gestures: {
      HorizontalDragGestureRecognizer:
          GestureRecognizerFactoryWithHandlers<HorizontalDragGestureRecognizer>(
            () => HorizontalDragGestureRecognizer(
              supportedDevices: const {
                PointerDeviceKind.touch,
                PointerDeviceKind.stylus,
              },
            ),
            (r) => r
              ..onUpdate = _move
              ..onEnd = _end
              ..onCancel = _cancel,
          ),
    },
    child: AnimatedBuilder(
      animation: _x,
      child: widget.child,
      builder: (context, child) {
        final x = _x.value;
        final row = Transform.translate(offset: Offset(x, 0), child: child);
        if (x == 0) return Stack(children: [row]);
        final ui = BreezeScope.of(context), palette = ui.palette;
        final like = x < 0, on = _at != _Swipe.none;
        final liked = ui.reactionFor(widget.track.id) == Reaction.like;
        final (icon, label) = like
            ? (
                liked
                    ? Icons.heart_broken_rounded
                    : on
                    ? Icons.favorite_rounded
                    : Icons.favorite_border_rounded,
                liked ? 'Remove like' : 'Like',
              )
            : _at == _Swipe.queue
            ? (Icons.queue_music_rounded, 'Add to Queue')
            : (Icons.playlist_play_rounded, 'Play Next');
        final color = like ? palette.likePink : palette.accent;
        return Stack(
          children: [
            Positioned.fill(
              child: Container(
                key: ValueKey('swipe-${_at.name}'),
                margin: const EdgeInsets.symmetric(vertical: 3),
                padding: const EdgeInsets.symmetric(horizontal: 16),
                alignment: like ? Alignment.centerRight : Alignment.centerLeft,
                decoration: BoxDecoration(
                  color: color.withValues(alpha: on ? 0.3 : 0.12),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: ClipRect(
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(icon, size: 22, color: on ? color : palette.inkMuted),
                      if (_at == _Swipe.queue) ...[
                        const SizedBox(width: 10),
                        Text(
                          t(label),
                          style: TextStyle(
                            color: palette.ink,
                            fontSize: 12.5,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
            row,
          ],
        );
      },
    ),
  );
}
