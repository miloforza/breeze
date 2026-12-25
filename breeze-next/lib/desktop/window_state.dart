import 'dart:async';
import 'dart:io' show Platform;
import 'dart:ui' show AppExitType, Offset, Rect, Size;
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show ServicesBinding;
import 'package:window_manager/window_manager.dart';
import '../src/json.dart';
import '../ui/state/window_actions.dart';

/// Saved desktop window geometry (logical pixels).
class WindowBounds {
  static const minimum = Size(480, 560);
  static const fallback = Size(1280, 820);
  final Size size;

  /// Null when no position was saved; the window is then centered.
  final Offset? position;
  final bool maximized;
  const WindowBounds(this.size, {this.position, this.maximized = false});

  WindowBounds.ofRect(Rect rect, {bool maximized = false})
    : this(rect.size, position: rect.topLeft, maximized: maximized);

  /// Restores saved bounds, rejecting corrupt or absurd values: sizes are
  /// clamped to [minimum]..10000 and non-finite numbers fall back.
  static WindowBounds? fromJson(Json? json) {
    if (json == null) return null;
    double? n(String key) {
      final v = json[key];
      return v is num && v.isFinite ? v.toDouble() : null;
    }

    final w = n('width'), h = n('height');
    if (w == null || h == null) return null;
    final x = n('x'), y = n('y');
    return WindowBounds(
      Size(
        w.clamp(minimum.width, 10000),
        h.clamp(minimum.height, 10000),
      ),
      position: x == null || y == null ? null : Offset(x, y),
      maximized: json['maximized'] == true,
    );
  }

  Json toJson() => {
    if (position != null) 'x': position!.dx.roundToDouble(),
    if (position != null) 'y': position!.dy.roundToDouble(),
    'width': size.width.roundToDouble(),
    'height': size.height.roundToDouble(),
    'maximized': maximized,
  };
}

/// Persists and restores the main window's size, position and maximized
/// state through window_manager (nativeapi).
class WindowPersistence {
  final Window window;
  final Future<void> Function(Json bounds) save;
  final Duration debounce;
  ListenerId? _listener;
  Timer? _timer;
  WindowBounds? _normal;

  WindowPersistence(
    this.window,
    this.save, {
    this.debounce = const Duration(milliseconds: 500),
  });

  /// The app's main window, when the platform exposes one.
  static Window? current() {
    try {
      return WindowManager.instance.getCurrent();
    } catch (_) {
      return null;
    }
  }

  void restore(WindowBounds? saved) {
    window.minimumSize = WindowBounds.minimum.toNative();
    final target = saved ?? const WindowBounds(WindowBounds.fallback);
    final position = target.position;
    if (position != null) {
      window.bounds = (position & target.size).toNative();
    } else {
      window.setSize(target.size.toNative(), false);
      window.center();
    }
    // The saved size, not a read-back: the window system may apply it later.
    _normal = target;
    if (saved?.maximized ?? false) window.maximize();
  }

  void start() {
    _listener = window.addListener((event) {
      if (event is WindowMovedEvent ||
          event is WindowResizedEvent ||
          event is WindowMaximizedEvent ||
          event is WindowRestoredEvent) {
        _timer?.cancel();
        _timer = Timer(debounce, () => unawaited(flush()));
      }
    });
  }

  /// Saves now. While maximized, the last normal bounds are kept so
  /// un-maximizing after a restart returns to the user's own size.
  Future<void> flush() {
    _timer?.cancel();
    final maximized = window.isMaximized;
    final normal = maximized
        ? _normal
        : _normal = WindowBounds.ofRect(window.bounds.toRect());
    final bounds = normal ?? WindowBounds.ofRect(window.bounds.toRect());
    return save(
      WindowBounds(
        bounds.size,
        position: bounds.position,
        maximized: maximized,
      ).toJson(),
    );
  }

  Future<void> stop() {
    final id = _listener;
    if (id != null) window.removeListener(id);
    _listener = null;
    return flush();
  }
}

/// Breeze's own window buttons. On Linux the runner already opens the window
/// without a system bar, keeping its shadow and resize edges.
class DesktopWindow extends ChangeNotifier implements WindowActions {
  final Window _window;
  @override
  bool maximized = false, focused = true;

  DesktopWindow(this._window) {
    if (!Platform.isLinux) _window.titleBarStyle = TitleBarStyle.hidden;
    maximized = _window.isMaximized;
    _window.addListener((event) {
      final max = _window.isMaximized;
      final focus = switch (event) {
        WindowFocusedEvent() => true,
        WindowBlurredEvent() => false,
        _ => focused,
      };
      if (max == maximized && focus == focused) return;
      maximized = max;
      focused = focus;
      notifyListeners();
    });
  }

  @override
  bool get roundCorners => Platform.isLinux;
  @override
  void minimize() => _window.minimize();
  @override
  void toggleMaximize() =>
      _window.isMaximized ? _window.unmaximize() : _window.maximize();
  @override
  void startDrag() => _window.startDragging();
  @override
  void showMenu(Offset position) =>
      _window.showSystemMenu(position.toNative());
  @override
  Future<void> close() async =>
      await ServicesBinding.instance.exitApplication(AppExitType.cancelable);
}
