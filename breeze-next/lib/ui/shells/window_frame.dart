import 'dart:async';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import '../i18n/i18n.dart';
import '../state/breeze_scope.dart';
import '../state/window_actions.dart';
import '../theme/glass_surface.dart';
import '../theme/tokens.dart';

/// Turns the app itself into the window: no system bar, rounded corners, a
/// small glass capsule of window buttons, and an empty top edge that drags.
class BreezeWindowFrame extends StatelessWidget {
  /// Height kept free for the buttons wherever something sits below them.
  static const inset = 44.0;

  /// How far down the window can be grabbed.
  static const grip = 52.0;

  final WindowActions window;
  final Widget child;
  const BreezeWindowFrame({
    super.key,
    required this.window,
    required this.child,
  });

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: window,
    builder: (context, _) {
      final ui = BreezeScope.of(context);
      final palette = ui.palette;
      final radius = window.roundCorners && !window.maximized ? 13.0 : 0.0;
      final media = MediaQuery.of(context);
      return CustomPaint(
        foregroundPainter: radius == 0
            ? null
            : _Corners(radius, palette.ink.withValues(alpha: 0.12)),
        child: MediaQuery(
          data: media.copyWith(padding: media.padding.copyWith(top: inset)),
          child: _WindowGrip(
            window: window,
            child: Stack(
              fit: StackFit.expand,
              children: [
                child,
                Positioned(
                  top: 10,
                  right: 12,
                  child: _WindowButtons(window: window),
                ),
              ],
            ),
          ),
        ),
      );
    },
  );
}

/// Erases the corners after everything else is drawn. Clipping the app instead
/// leaves them square on Linux once a glass surface has been drawn.
class _Corners extends CustomPainter {
  final double radius;
  final Color line;
  const _Corners(this.radius, this.line);

  @override
  void paint(Canvas canvas, Size size) {
    final edge = RRect.fromRectAndRadius(
      Offset.zero & size,
      Radius.circular(radius),
    );
    canvas
      ..drawPath(
        Path()
          ..fillType = PathFillType.evenOdd
          ..addRect((Offset.zero & size).inflate(1))
          ..addRRect(edge),
        Paint()..blendMode = BlendMode.clear,
      )
      ..drawRRect(
        edge.deflate(0.5),
        Paint()
          ..style = PaintingStyle.stroke
          ..color = line,
      );
  }

  @override
  bool shouldRepaint(_Corners old) => old.radius != radius || old.line != line;
}

/// Drags from any empty spot along the top. Buttons and fields up there keep
/// their own clicks, because they sit deeper and win first.
class _WindowGrip extends StatefulWidget {
  final WindowActions window;
  final Widget child;
  const _WindowGrip({required this.window, required this.child});

  @override
  State<_WindowGrip> createState() => _WindowGripState();
}

class _WindowGripState extends State<_WindowGrip> {
  Duration? _lastTap;

  void _tapped() {
    final now = _Clock.stamp();
    final last = _lastTap;
    if (last != null && now - last < kDoubleTapTimeout) {
      _lastTap = null;
      widget.window.toggleMaximize();
    } else {
      _lastTap = now;
    }
  }

  @override
  Widget build(BuildContext context) => RawGestureDetector(
    gestures: {
      _TopPan: GestureRecognizerFactoryWithHandlers<_TopPan>(
        _TopPan.new,
        (r) => r.onStart = (_) => widget.window.startDrag(),
      ),
      _TopTap: GestureRecognizerFactoryWithHandlers<_TopTap>(
        _TopTap.new,
        (r) => r
          ..onTap = _tapped
          ..onSecondaryTapUp = (d) => widget.window.showMenu(d.globalPosition),
      ),
    },
    child: widget.child,
  );
}

/// A clock that only counts up, for telling a double click.
abstract final class _Clock {
  static final _watch = Stopwatch()..start();
  static Duration stamp() => _watch.elapsed;
}

bool _onGrip(PointerDownEvent e) =>
    e.kind == PointerDeviceKind.mouse &&
    e.localPosition.dy < BreezeWindowFrame.grip;

class _TopPan extends PanGestureRecognizer {
  @override
  bool isPointerAllowed(PointerEvent event) =>
      event is PointerDownEvent &&
      _onGrip(event) &&
      event.buttons == kPrimaryButton &&
      super.isPointerAllowed(event);
}

class _TopTap extends TapGestureRecognizer {
  @override
  bool isPointerAllowed(PointerDownEvent event) =>
      _onGrip(event) && super.isPointerAllowed(event);
}

class _WindowButtons extends StatefulWidget {
  final WindowActions window;
  const _WindowButtons({required this.window});

  @override
  State<_WindowButtons> createState() => _WindowButtonsState();
}

class _WindowButtonsState extends State<_WindowButtons> {
  bool _near = false;

  @override
  Widget build(BuildContext context) {
    final ui = BreezeScope.of(context);
    final palette = ui.palette;
    final window = widget.window;
    // Quiet until the pointer comes close or the window is in use.
    final strength = _near ? 1.0 : (window.focused ? 0.82 : 0.45);
    return MouseRegion(
      onEnter: (_) => setState(() => _near = true),
      onExit: (_) => setState(() => _near = false),
      child: AnimatedOpacity(
        duration: BreezeTokens.motion(
          context,
          const Duration(milliseconds: 180),
        ),
        opacity: strength,
        child: BreezeGlassSurface(
          borderRadius: BorderRadius.circular(999),
          appearance: ui.glassAppearance,
          themeMode: ui.themeMode,
          liquid: true,
          still: true, // Always over the plain top of a page or panel.
          padding: const EdgeInsets.all(3),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              _WindowButton(
                key: const ValueKey('window-minimize'),
                icon: Icons.remove_rounded,
                label: t('Minimize'),
                palette: palette,
                onTap: window.minimize,
              ),
              _WindowButton(
                key: const ValueKey('window-maximize'),
                icon: window.maximized
                    ? Icons.filter_none_rounded
                    : Icons.crop_square_rounded,
                iconSize: window.maximized ? 11.5 : 15,
                label: window.maximized ? t('Restore window') : t('Maximize'),
                palette: palette,
                onTap: window.toggleMaximize,
              ),
              _WindowButton(
                key: const ValueKey('window-close'),
                icon: Icons.close_rounded,
                label: t('Close'),
                palette: palette,
                hover: const Color(0xFFFF5F6D),
                onTap: () => unawaited(window.close()),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _WindowButton extends StatefulWidget {
  final IconData icon;
  final double iconSize;
  final String label;
  final BreezePalette palette;
  final Color? hover;
  final VoidCallback onTap;
  const _WindowButton({
    super.key,
    required this.icon,
    required this.label,
    required this.palette,
    required this.onTap,
    this.iconSize = 16,
    this.hover,
  });

  @override
  State<_WindowButton> createState() => _WindowButtonState();
}

class _WindowButtonState extends State<_WindowButton> {
  bool _over = false, _down = false;

  @override
  Widget build(BuildContext context) {
    final fill = widget.hover ?? widget.palette.ink.withValues(alpha: 0.2);
    return Semantics(
      button: true,
      label: widget.label,
      onTap: widget.onTap,
      child: MouseRegion(
        onEnter: (_) => setState(() => _over = true),
        onExit: (_) => setState(() => _over = _down = false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapDown: (_) => setState(() => _down = true),
          onTapCancel: () => setState(() => _down = false),
          onTapUp: (_) => setState(() => _down = false),
          onTap: widget.onTap,
          child: SizedBox(
            width: 30,
            height: 24,
            child: Center(
              child: AnimatedScale(
                scale: _down ? 0.86 : 1,
                duration: BreezeTokens.motion(
                  context,
                  const Duration(milliseconds: 120),
                ),
                child: AnimatedContainer(
                  duration: BreezeTokens.motion(
                    context,
                    const Duration(milliseconds: 160),
                  ),
                  width: 24,
                  height: 24,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: _over ? fill : fill.withValues(alpha: 0),
                  ),
                  child: Icon(
                    widget.icon,
                    size: widget.iconSize,
                    color: _over && widget.hover != null
                        ? Colors.white
                        : widget.palette.ink,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
