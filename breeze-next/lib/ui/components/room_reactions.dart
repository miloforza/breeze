import 'dart:math';
import 'package:flutter/material.dart';
import '../state/breeze_scope.dart';

/// Emojis from people in Breeze Together, floating up over the app.
class RoomReactions extends StatefulWidget {
  const RoomReactions({super.key});

  @override
  State<RoomReactions> createState() => _RoomReactionsState();
}

class _RoomReactionsState extends State<RoomReactions> {
  ValueNotifier<({String emoji, String name})?>? _source;
  final _floating = <({int id, double x, String emoji, String name})>[];
  final _random = Random();
  int _next = 0;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final source = BreezeScope.of(context).roomReaction;
    if (identical(source, _source)) return;
    _source?.removeListener(_add);
    _source = source..addListener(_add);
  }

  @override
  void dispose() {
    _source?.removeListener(_add);
    super.dispose();
  }

  void _add() {
    final said = _source!.value;
    if (said == null || !mounted) return;
    setState(() {
      if (_floating.length >= 12) _floating.removeAt(0);
      _floating.add((
        id: _next++,
        x: 0.14 + _random.nextDouble() * 0.72,
        emoji: said.emoji,
        name: said.name,
      ));
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_floating.isEmpty) return const SizedBox.shrink();
    final ui = BreezeScope.of(context), palette = ui.palette;
    final still = MediaQuery.disableAnimationsOf(context);
    final size = ui.isTv ? 58.0 : 40.0;
    return IgnorePointer(
      child: LayoutBuilder(
        builder: (context, box) => Stack(
          children: [
            for (final f in _floating)
              TweenAnimationBuilder<double>(
                key: ValueKey('room-reaction-${f.id}'),
                tween: Tween(begin: 0, end: 1),
                duration: const Duration(milliseconds: 2400),
                onEnd: () {
                  if (!mounted) return;
                  setState(() => _floating.removeWhere((x) => x.id == f.id));
                },
                builder: (context, at, child) => Positioned(
                  left: 0,
                  right: 0,
                  bottom: box.maxHeight * (still ? 0.3 : 0.16 + 0.42 * at),
                  child: Align(
                    alignment: Alignment(f.x * 2 - 1, 0),
                    child: Opacity(
                      opacity: min(1, min(at * 8, (1 - at) * 3)),
                      child: Transform.scale(
                        scale: still ? 1 : 0.6 + 0.4 * min(1, at * 6),
                        child: child,
                      ),
                    ),
                  ),
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      f.emoji,
                      style: TextStyle(
                        fontSize: size,
                        decoration: TextDecoration.none,
                      ),
                    ),
                    if (f.name.isNotEmpty)
                      Container(
                        constraints: const BoxConstraints(maxWidth: 160),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: palette.surfaceElevated.withValues(alpha: 0.9),
                          borderRadius: BorderRadius.circular(99),
                        ),
                        child: Text(
                          f.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: palette.ink,
                            fontSize: size * 0.29,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}
