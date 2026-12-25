import 'dart:async';
import 'dart:ffi';
import 'dart:ui' as ui;
import 'package:ffi/ffi.dart';
import 'package:flutter/services.dart';

/// What a controller can press, by its place on an Xbox controller.
enum Pad {
  a,
  b,
  x,
  y,
  start,
  left1,
  right1,
  left2,
  right2,
  up,
  down,
  left,
  right,
}

/// What each one means to the television layout, and whether holding it down
/// repeats.
const _keys =
    <Pad, (LogicalKeyboardKey, PhysicalKeyboardKey, {bool repeats})>{
      Pad.a: (
        LogicalKeyboardKey.gameButtonA,
        PhysicalKeyboardKey.gameButtonA,
        repeats: false,
      ),
      Pad.b: (
        LogicalKeyboardKey.escape,
        PhysicalKeyboardKey.gameButtonB,
        repeats: false,
      ),
      Pad.x: (
        LogicalKeyboardKey.mediaPlayPause,
        PhysicalKeyboardKey.gameButtonX,
        repeats: false,
      ),
      Pad.y: (
        LogicalKeyboardKey.contextMenu,
        PhysicalKeyboardKey.gameButtonY,
        repeats: false,
      ),
      Pad.start: (
        LogicalKeyboardKey.gameButtonStart,
        PhysicalKeyboardKey.gameButtonStart,
        repeats: false,
      ),
      Pad.left1: (
        LogicalKeyboardKey.mediaTrackPrevious,
        PhysicalKeyboardKey.gameButtonLeft1,
        repeats: false,
      ),
      Pad.right1: (
        LogicalKeyboardKey.mediaTrackNext,
        PhysicalKeyboardKey.gameButtonRight1,
        repeats: false,
      ),
      Pad.left2: (
        LogicalKeyboardKey.mediaRewind,
        PhysicalKeyboardKey.gameButtonLeft2,
        repeats: true,
      ),
      Pad.right2: (
        LogicalKeyboardKey.mediaFastForward,
        PhysicalKeyboardKey.gameButtonRight2,
        repeats: true,
      ),
      Pad.up: (
        LogicalKeyboardKey.arrowUp,
        PhysicalKeyboardKey.gameButton1,
        repeats: true,
      ),
      Pad.down: (
        LogicalKeyboardKey.arrowDown,
        PhysicalKeyboardKey.gameButton2,
        repeats: true,
      ),
      Pad.left: (
        LogicalKeyboardKey.arrowLeft,
        PhysicalKeyboardKey.gameButton3,
        repeats: true,
      ),
      Pad.right: (
        LogicalKeyboardKey.arrowRight,
        PhysicalKeyboardKey.gameButton4,
        repeats: true,
      ),
    };

/// The way a stick points, or null near its middle. Once it points somewhere
/// ([last]) it has to come further back to let go, so it never flickers.
Pad? stickDirection(int x, int y, Pad? last) {
  final sideways = x.abs() >= y.abs();
  if ((sideways ? x : y).abs() < (last == null ? 18000 : 12000)) return null;
  if (sideways) return x < 0 ? Pad.left : Pad.right;
  return y < 0 ? Pad.up : Pad.down;
}

/// Turns what is held down into the keys of a remote control.
class PadKeys {
  static const wait = Duration(milliseconds: 420);
  static const again = Duration(milliseconds: 110);

  final void Function(ui.KeyData key) send;
  PadKeys([void Function(ui.KeyData key)? send]) : send = send ?? _toFlutter;

  /// When each held button repeats next.
  final Map<Pad, Duration> _held = {};

  /// As if a keyboard had sent it. `synthesized`, because Flutter otherwise
  /// waits for a second message that only real keyboards on Linux send.
  static void _toFlutter(ui.KeyData key) =>
      ui.PlatformDispatcher.instance.onKeyData?.call(key);

  void update(Set<Pad> pressed, Duration now) {
    for (final pad in _held.keys.where((p) => !pressed.contains(p)).toList()) {
      _held.remove(pad);
      _emit(pad, ui.KeyEventType.up, now);
    }
    for (final pad in pressed) {
      final next = _held[pad];
      if (next == null) {
        _held[pad] = now + wait;
        _emit(pad, ui.KeyEventType.down, now);
      } else if (_keys[pad]!.repeats && now >= next) {
        _held[pad] = now + again;
        _emit(pad, ui.KeyEventType.repeat, now);
      }
    }
  }

  void _emit(Pad pad, ui.KeyEventType type, Duration now) {
    final (logical, physical, repeats: _) = _keys[pad]!;
    send(
      ui.KeyData(
        timeStamp: now,
        type: type,
        physical: physical.usbHidUsage,
        logical: logical.keyId,
        character: null,
        synthesized: true,
        deviceType: ui.KeyEventDeviceType.gamepad,
      ),
    );
  }
}

/// The few functions of SDL 2 that read controllers. SDL knows the buttons of
/// nearly all of them, also the one Steam Input makes up for a game.
class _Sdl {
  static const _controllers = 0x2000;

  final DynamicLibrary _lib;
  _Sdl(this._lib);

  late final _hint = _lib
      .lookupFunction<
        Int32 Function(Pointer<Utf8>, Pointer<Utf8>),
        int Function(Pointer<Utf8>, Pointer<Utf8>)
      >('SDL_SetHint');
  late final _start = _lib
      .lookupFunction<Int32 Function(Uint32), int Function(int)>(
        'SDL_InitSubSystem',
      );
  late final _quit = _lib
      .lookupFunction<Void Function(Uint32), void Function(int)>(
        'SDL_QuitSubSystem',
      );
  late final _flush = _lib
      .lookupFunction<Void Function(Uint32, Uint32), void Function(int, int)>(
        'SDL_FlushEvents',
      );
  late final update = _lib
      .lookupFunction<Void Function(), void Function()>(
        'SDL_GameControllerUpdate',
      );
  late final count = _lib.lookupFunction<Int32 Function(), int Function()>(
    'SDL_NumJoysticks',
  );
  late final known = _lib
      .lookupFunction<Int32 Function(Int32), int Function(int)>(
        'SDL_IsGameController',
      );
  late final id = _lib.lookupFunction<Int32 Function(Int32), int Function(int)>(
    'SDL_JoystickGetDeviceInstanceID',
  );
  late final open = _lib
      .lookupFunction<
        Pointer<Void> Function(Int32),
        Pointer<Void> Function(int)
      >('SDL_GameControllerOpen');
  late final close = _lib
      .lookupFunction<
        Void Function(Pointer<Void>),
        void Function(Pointer<Void>)
      >('SDL_GameControllerClose');
  late final attached = _lib
      .lookupFunction<
        Int32 Function(Pointer<Void>),
        int Function(Pointer<Void>)
      >('SDL_GameControllerGetAttached');
  late final button = _lib
      .lookupFunction<
        Uint8 Function(Pointer<Void>, Int32),
        int Function(Pointer<Void>, int)
      >('SDL_GameControllerGetButton');
  late final axis = _lib
      .lookupFunction<
        Int16 Function(Pointer<Void>, Int32),
        int Function(Pointer<Void>, int)
      >('SDL_GameControllerGetAxis');

  bool begin() {
    for (final (name, value) in const [
      ('SDL_NO_SIGNAL_HANDLERS', '1'),
      // Breeze has no SDL window, so SDL would think it is in the background.
      ('SDL_JOYSTICK_ALLOW_BACKGROUND_EVENTS', '1'),
    ]) {
      using((a) => _hint(name.toNativeUtf8(allocator: a),
          value.toNativeUtf8(allocator: a)));
    }
    return _start(_controllers) == 0;
  }

  void end() => _quit(_controllers);

  /// Nobody reads SDL's own list of events; without this it would only grow.
  void forget() => _flush(0, 0xFFFF);
}

/// Reads every connected controller while Breeze fills a screen.
class Gamepads {
  /// SDL's numbers for the buttons, in SDL_GameControllerButton.
  static const _buttons = {
    0: Pad.a,
    1: Pad.b,
    2: Pad.x,
    3: Pad.y,
    6: Pad.start,
    9: Pad.left1,
    10: Pad.right1,
    11: Pad.up,
    12: Pad.down,
    13: Pad.left,
    14: Pad.right,
  };
  static const _often = Duration(milliseconds: 16);
  static const _seldom = Duration(seconds: 1);

  final _Sdl _sdl;
  final PadKeys _pad;
  final _clock = Stopwatch()..start();
  final Map<int, Pointer<Void>> _open = {};
  final Map<int, Pad?> _sticks = {};
  Duration _looked = Duration.zero;
  Timer? _timer;

  Gamepads._(this._sdl, this._pad) {
    _look();
    _next();
  }

  /// Null where there is no SDL; everything else works without it.
  static Gamepads? start({PadKeys? keys}) {
    try {
      final sdl = _Sdl(DynamicLibrary.open('libSDL2-2.0.so.0'));
      return sdl.begin() ? Gamepads._(sdl, keys ?? PadKeys()) : null;
    } catch (_) {
      return null;
    }
  }

  int get connected => _open.length;

  /// Finds controllers that came or went.
  void _look() {
    _looked = _clock.elapsed;
    _sdl
      ..update()
      ..forget();
    _open.removeWhere((id, pad) {
      if (_sdl.attached(pad) != 0) return false;
      _sdl.close(pad);
      _sticks.remove(id);
      return true;
    });
    final n = _sdl.count();
    for (var i = 0; i < n; i++) {
      final id = _sdl.id(i);
      if (id < 0 || _open.containsKey(id) || _sdl.known(i) == 0) continue;
      final pad = _sdl.open(i);
      if (pad != nullptr) _open[id] = pad;
    }
  }

  void _next() =>
      _timer = Timer(_open.isEmpty ? _seldom : _often, _read);

  void _read() {
    if (_clock.elapsed - _looked >= _seldom) {
      _look();
    } else {
      _sdl.update();
    }
    final pressed = <Pad>{};
    _open.forEach((id, pad) {
      _buttons.forEach((number, button) {
        if (_sdl.button(pad, number) != 0) pressed.add(button);
      });
      final way = _sticks[id] = stickDirection(
        _sdl.axis(pad, 0),
        _sdl.axis(pad, 1),
        _sticks[id],
      );
      if (way != null) pressed.add(way);
      if (_sdl.axis(pad, 4) > 12000) pressed.add(Pad.left2);
      if (_sdl.axis(pad, 5) > 12000) pressed.add(Pad.right2);
    });
    _pad.update(pressed, _clock.elapsed);
    _next();
  }

  void stop() {
    _timer?.cancel();
    _open.values.forEach(_sdl.close);
    _open.clear();
    _pad.update(const {}, _clock.elapsed);
    _sdl.end();
  }
}
