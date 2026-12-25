import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../i18n/i18n.dart';
import '../state/breeze_scope.dart';
import '../theme/glass_surface.dart';
import '../theme/tokens.dart';

/// One choice; [id] is its widget key.
typedef BreezeMenuOption<T> = ({T value, String label, String id});

const _itemHeight = 44.0, _pad = 6.0;

/// A button showing the current choice that grows into a clear glass menu.
class BreezeGlassMenu<T> extends StatefulWidget {
  final List<BreezeMenuOption<T>> options;
  final T selected;
  final ValueChanged<T>? onSelected;

  /// Read aloud before the current choice.
  final String label;

  /// Shown while nothing is chosen.
  final String placeholder;

  /// Fills the width it is given instead of hugging its label.
  final bool expand;

  /// A colour dot in front of each choice.
  final Color Function(T value)? dot;

  /// An icon in front of each choice, for menus that do something.
  final IconData Function(T value)? icon;

  const BreezeGlassMenu({
    super.key,
    required this.options,
    required this.selected,
    required this.onSelected,
    required this.label,
    this.placeholder = '—',
    this.expand = false,
    this.dot,
    this.icon,
  });

  @override
  State<BreezeGlassMenu<T>> createState() => _BreezeGlassMenuState<T>();
}

class _BreezeGlassMenuState<T> extends State<BreezeGlassMenu<T>> {
  bool _open = false, _hovered = false;

  Future<void> _show() async {
    if (_open) return;
    final navigator = Navigator.of(context);
    final overlay = navigator.overlay!.context.findRenderObject()! as RenderBox;
    final box = context.findRenderObject()! as RenderBox;
    final route = _GlassMenuRoute<T>(
      anchor: box.localToGlobal(Offset.zero, ancestor: overlay) & box.size,
      area: overlay.size,
      taken: MediaQuery.paddingOf(context).bottom,
      menu: widget,
      width: _menuWidth(box.size.width, overlay.size.width),
      duration: BreezeTokens.motion(context, const Duration(milliseconds: 360)),
      closing: BreezeTokens.motion(context, const Duration(milliseconds: 210)),
      barrierLabel: t('Close'),
    );
    setState(() => _open = true);
    unawaited(
      route.completed.whenComplete(() {
        if (mounted) setState(() => _open = false);
      }),
    );
    final picked = await navigator.push(route);
    if (picked != null) widget.onSelected?.call(picked.$1);
  }

  double _menuWidth(double anchor, double area) =>
      widget.expand ? anchor : _widthFor(context, widget, anchor, area);

  @override
  Widget build(BuildContext context) {
    final ui = BreezeScope.of(context);
    final p = ui.palette;
    final enabled = widget.onSelected != null;
    final current = widget.options
        .where((o) => o.value == widget.selected)
        .firstOrNull;
    return Semantics(
      button: true,
      enabled: enabled,
      label: widget.label,
      value: current?.label,
      excludeSemantics: true,
      onTap: enabled ? () => unawaited(_show()) : null,
      // The open menu starts exactly here, so the button steps aside.
      child: Opacity(
        opacity: _open ? 0 : (enabled ? 1 : 0.45),
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            onTap: enabled ? () => unawaited(_show()) : null,
            onHover: (v) => setState(() => _hovered = v),
            borderRadius: BorderRadius.circular(18),
            child: AnimatedContainer(
              duration: BreezeTokens.motion(
                context,
                const Duration(milliseconds: 160),
              ),
              height: 38,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(18),
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    p.ink.withValues(alpha: _hovered ? 0.17 : 0.12),
                    p.ink.withValues(alpha: _hovered ? 0.10 : 0.05),
                  ],
                ),
                border: Border.all(color: p.ink.withValues(alpha: 0.16)),
              ),
              child: _ButtonLabel(
                label: current?.label ?? widget.placeholder,
                palette: p,
                expand: widget.expand,
                dot: current == null ? null : widget.dot?.call(current.value),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

const _itemStyle = TextStyle(fontSize: 14, fontWeight: FontWeight.w600);

double _widthFor<T>(
  BuildContext context,
  BreezeGlassMenu<T> menu,
  double anchor,
  double area,
) {
  var widest = 0.0;
  final painter = TextPainter(
    textDirection: Directionality.of(context),
    textScaler: MediaQuery.textScalerOf(context),
    maxLines: 1,
  );
  for (final o in menu.options) {
    painter
      ..text = TextSpan(
        text: o.label,
        style: DefaultTextStyle.of(context).style.merge(_itemStyle),
      )
      ..layout();
    widest = math.max(widest, painter.width);
  }
  painter.dispose();
  return math.min(
    math.max(math.max(widest + (menu.dot == null ? 78 : 104), anchor), 180),
    area - 24,
  );
}

/// A glass menu that grows out of [at], such as where the mouse was clicked.
/// Returns the choice, or null when the menu was closed without one.
Future<T?> showBreezeMenu<T extends Object>(
  BuildContext context, {
  required Offset at,
  required String label,
  required List<BreezeMenuOption<T>> options,
  required IconData Function(T value) icon,
}) async {
  final navigator = Navigator.of(context);
  final overlay = navigator.overlay!.context.findRenderObject()! as RenderBox;
  final menu = BreezeGlassMenu<T?>(
    options: options,
    selected: null,
    onSelected: null,
    label: label,
    placeholder: '',
    icon: (v) => icon(v as T),
  );
  final picked = await navigator.push(
    _GlassMenuRoute<T?>(
      anchor: overlay.globalToLocal(at) & Size.zero,
      area: overlay.size,
      taken: MediaQuery.paddingOf(context).bottom,
      menu: menu,
      width: _widthFor(context, menu, 0, overlay.size.width),
      duration: BreezeTokens.motion(context, const Duration(milliseconds: 320)),
      closing: BreezeTokens.motion(context, const Duration(milliseconds: 180)),
      barrierLabel: t('Close'),
      atPointer: true,
    ),
  );
  return picked?.$1;
}

class _ButtonLabel extends StatelessWidget {
  final String label;
  final BreezePalette palette;
  final bool expand;
  final Color? dot;
  const _ButtonLabel({
    required this.label,
    required this.palette,
    required this.expand,
    this.dot,
  });

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(left: 14, right: 9),
    child: Row(
      mainAxisSize: expand ? MainAxisSize.max : MainAxisSize.min,
      children: [
        if (dot case final color?) _Dot(color),
        Flexible(
          fit: expand ? FlexFit.tight : FlexFit.loose,
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: _itemStyle.copyWith(color: palette.ink, fontSize: 13.5),
          ),
        ),
        const SizedBox(width: 5),
        Icon(Icons.unfold_more_rounded, size: 17, color: palette.accent),
      ],
    ),
  );
}

class _Dot extends StatelessWidget {
  final Color color;
  const _Dot(this.color);

  @override
  Widget build(BuildContext context) => AnimatedContainer(
    duration: BreezeTokens.motion(context, const Duration(milliseconds: 260)),
    width: 14,
    height: 14,
    margin: const EdgeInsets.only(right: 10),
    decoration: BoxDecoration(
      color: color,
      shape: BoxShape.circle,
      border: Border.all(color: Colors.white.withValues(alpha: 0.35)),
    ),
  );
}

class _GlassMenuRoute<T> extends PopupRoute<(T,)> {
  final Rect anchor;
  final Size area;

  /// Taken by Android's own buttons at the bottom.
  final double taken;
  final BreezeGlassMenu<T> menu;
  final double width;
  final Duration duration, closing;
  @override
  final String barrierLabel;

  /// Opens to the right of the anchor, as menus under the mouse do.
  final bool atPointer;

  _GlassMenuRoute({
    required this.anchor,
    required this.area,
    this.taken = 0,
    required this.menu,
    required this.width,
    required this.duration,
    required this.closing,
    required this.barrierLabel,
    this.atPointer = false,
  });

  @override
  Color? get barrierColor => null;
  @override
  bool get barrierDismissible => true;
  @override
  Duration get transitionDuration => duration;
  @override
  Duration get reverseTransitionDuration => closing;

  late final Rect _target = _place();

  Rect _place() {
    const edge = 12.0;
    final wanted = menu.options.length * _itemHeight + 2 * _pad;
    final below = area.height - taken - edge - anchor.top;
    final above = anchor.bottom - edge;
    final down = below >= wanted || below >= above;
    final height = math.min(math.min(wanted, down ? below : above), 420.0);
    final left = (atPointer ? anchor.left : anchor.right - width).clamp(
      edge,
      math.max(edge, area.width - edge - width),
    );
    return Rect.fromLTWH(
      left.toDouble(),
      down ? anchor.top : anchor.bottom - height,
      width,
      height,
    );
  }

  @override
  Widget buildPage(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
  ) => LayoutBuilder(
    builder: (context, box) {
      if (box.biggest != area) {
        // The window changed under the menu, so its place is no longer right.
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (isActive) navigator?.removeRoute(this);
        });
      }
      return AnimatedBuilder(
        animation: animation,
        builder: (context, _) => _frame(context, animation),
      );
    },
  );

  Widget _frame(BuildContext context, Animation<double> animation) {
    final ui = BreezeScope.of(context);
    final palette = ui.palette;
    final opening = animation.status != AnimationStatus.reverse;
    // A small overshoot while opening; the glass itself grows, so what is
    // behind it bends along.
    final v = (opening ? const Cubic(0.22, 1.25, 0.36, 1) : Curves.easeInCubic)
        .transform(animation.value);
    final rect = Rect.lerp(anchor, _target, v)!;
    final down = _target.top == anchor.top;
    final items = const Interval(0.18, 0.7).transform(animation.value);
    final selected = menu.options.indexWhere((o) => o.value == menu.selected);
    return Stack(
      children: [
        Positioned.fromRect(
          rect: rect,
          child: BreezeGlassSurface(
            borderRadius: BorderRadius.circular(18 + 4 * v.clamp(0, 1)),
            appearance: ui.glassAppearance,
            themeMode: ui.themeMode,
            liquid: true,
            soften: true,
            child: Stack(
              children: [
                if (items < 1)
                  Positioned(
                    left: 0,
                    right: 0,
                    top: down ? 0 : null,
                    bottom: down ? null : 0,
                    height: anchor.height,
                    child: Opacity(
                      opacity: 1 - items,
                      child: _ButtonLabel(
                        label: selected < 0
                            ? menu.placeholder
                            : menu.options[selected].label,
                        palette: palette,
                        expand: true,
                        dot: selected < 0
                            ? null
                            : menu.dot?.call(menu.options[selected].value),
                      ),
                    ),
                  ),
                Positioned.fill(
                  child: Opacity(
                    opacity: items,
                    child: OverflowBox(
                      alignment: down
                          ? Alignment.topCenter
                          : Alignment.bottomCenter,
                      minWidth: _target.width,
                      maxWidth: _target.width,
                      minHeight: _target.height,
                      maxHeight: _target.height,
                      child: _MenuList<T>(menu: menu, height: _target.height),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _MenuList<T> extends StatefulWidget {
  final BreezeGlassMenu<T> menu;
  final double height;
  const _MenuList({required this.menu, required this.height});

  @override
  State<_MenuList<T>> createState() => _MenuListState<T>();
}

class _MenuListState<T> extends State<_MenuList<T>> {
  late final int _selected = widget.menu.options.indexWhere(
    (o) => o.value == widget.menu.selected,
  );
  late final _scroll = ScrollController(
    initialScrollOffset:
        (_selected * _itemHeight - widget.height / 2 + _itemHeight).clamp(
          0.0,
          math.max(
            0.0,
            widget.menu.options.length * _itemHeight + 2 * _pad - widget.height,
          ),
        ),
  );

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListView.builder(
    controller: _scroll,
    padding: const EdgeInsets.all(_pad),
    itemExtent: _itemHeight,
    itemCount: widget.menu.options.length,
    itemBuilder: (context, i) {
      final o = widget.menu.options[i];
      return BreezeMenuItem(
        key: ValueKey(o.id),
        label: o.label,
        dot: widget.menu.dot?.call(o.value),
        icon: widget.menu.icon?.call(o.value),
        selected: i == _selected,
        autofocus: i == math.max(0, _selected),
        onTap: () => Navigator.pop(context, (o.value,)),
      );
    },
  );
}

/// One line of a glass menu; sheets use it too, so choices look the same.
class BreezeMenuItem extends StatelessWidget {
  final String label;
  final bool selected, autofocus;
  final VoidCallback onTap;
  final Color? dot;
  final IconData? icon;
  const BreezeMenuItem({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
    this.autofocus = false,
    this.dot,
    this.icon,
  });

  @override
  Widget build(BuildContext context) {
    final ui = BreezeScope.of(context);
    final p = ui.palette;
    // Clear glass lets anything through; a soft edge keeps the words readable.
    final halo = [
      Shadow(
        color:
            (ui.themeMode == BreezeThemeMode.light
                    ? Colors.white
                    : Colors.black)
                .withValues(alpha: 0.55),
        blurRadius: 6,
      ),
    ];
    return Semantics(
      button: true,
      selected: selected,
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          autofocus: autofocus,
          onTap: onTap,
          borderRadius: BorderRadius.circular(16),
          hoverColor: p.ink.withValues(alpha: 0.10),
          focusColor: p.ink.withValues(alpha: 0.08),
          highlightColor: p.ink.withValues(alpha: 0.12),
          splashFactory: NoSplash.splashFactory,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Row(
              children: [
                SizedBox(
                  width: 24,
                  child: selected
                      ? Icon(
                          Icons.check_rounded,
                          size: 18,
                          color: p.accent,
                          shadows: halo,
                        )
                      : icon == null
                      ? null
                      : Icon(icon, size: 18, color: p.ink, shadows: halo),
                ),
                const SizedBox(width: 4),
                if (dot case final color?) _Dot(color),
                Expanded(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: _itemStyle.copyWith(
                      color: selected ? p.accent : p.ink,
                      shadows: halo,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
