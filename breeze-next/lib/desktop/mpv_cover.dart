import 'dart:async';
import 'dart:ffi' hide Size;
import 'dart:ffi' as ffi show Size;
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:ffi/ffi.dart';
import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';
// The library that already plays the music; nothing else is loaded.
// ignore: implementation_imports
import 'package:media_kit/src/player/native/core/native_library.dart';
import '../ui/theme/slow_clock.dart';

final class _Param extends Struct {
  @Int32()
  external int type;
  external Pointer<Void> data;
}

typedef _Ptr = Pointer<Void>;
typedef _Text = Pointer<Utf8>;

/// The few calls of libmpv that draw a video into plain memory.
class _Mpv {
  final DynamicLibrary lib;
  _Mpv._(this.lib);
  static _Mpv? _open;
  static _Mpv get instance =>
      _open ??= _Mpv._(DynamicLibrary.open(NativeLibrary.path));

  late final create = lib.lookupFunction<_Ptr Function(), _Ptr Function()>(
    'mpv_create',
  );
  late final initialize = lib
      .lookupFunction<Int32 Function(_Ptr), int Function(_Ptr)>(
        'mpv_initialize',
      );
  late final option = lib
      .lookupFunction<
        Int32 Function(_Ptr, _Text, _Text),
        int Function(_Ptr, _Text, _Text)
      >('mpv_set_option_string');
  late final command = lib
      .lookupFunction<
        Int32 Function(_Ptr, Pointer<_Text>),
        int Function(_Ptr, Pointer<_Text>)
      >('mpv_command');
  late final contextCreate = lib
      .lookupFunction<
        Int32 Function(Pointer<_Ptr>, _Ptr, Pointer<_Param>),
        int Function(Pointer<_Ptr>, _Ptr, Pointer<_Param>)
      >('mpv_render_context_create');
  late final contextUpdate = lib
      .lookupFunction<Uint64 Function(_Ptr), int Function(_Ptr)>(
        'mpv_render_context_update',
      );
  late final contextRender = lib
      .lookupFunction<
        Int32 Function(_Ptr, Pointer<_Param>),
        int Function(_Ptr, Pointer<_Param>)
      >('mpv_render_context_render');
  late final contextFree = lib
      .lookupFunction<Void Function(_Ptr), void Function(_Ptr)>(
        'mpv_render_context_free',
      );
}

/// Closing waits for the decoder to stop, so not on the thread that draws.
void _close((String, int) at) => DynamicLibrary.open(at.$1)
    .lookupFunction<Void Function(_Ptr), void Function(_Ptr)>(
      'mpv_terminate_destroy',
    )(_Ptr.fromAddress(at.$2));

/// One silent clip, drawn into memory whenever [frame] is asked for.
class MpvClip {
  static const side = 486;
  /// Rows and memory in steps of 64 bytes: otherwise every picture is copied
  /// once more.
  static const row = (side * 4 + 63) ~/ 64 * 64;
  static const _bytes = row * side;

  final _Ptr _player, _context;
  final Arena _memory;
  final Pointer<Uint8> _pixels;
  final Pointer<_Param> _draw;
  bool _closed = false;
  MpvClip._(
    this._player,
    this._context,
    this._memory,
    this._pixels,
    this._draw,
  );

  /// Null when this computer's library cannot do it.
  static MpvClip? open(String path) {
    final _Mpv mpv;
    final _Ptr player;
    try {
      mpv = _Mpv.instance;
      player = mpv.create();
    } catch (_) {
      return null;
    }
    if (player == nullptr) return null;
    final memory = Arena();
    _Text text(String s) => s.toNativeUtf8(allocator: memory);
    try {
      for (final MapEntry(:key, :value) in const {
        'config': 'no',
        'terminal': 'no',
        'load-scripts': 'no',
        'ytdl': 'no',
        'input-default-bindings': 'no',
        'osc': 'no',
        'vo': 'libmpv',
        'hwdec': 'no',
        'aid': 'no',
        'ao': 'null',
        'sid': 'no',
        'loop-file': 'inf',
        'cache': 'no',
        'demuxer-max-bytes': '4MiB',
        'demuxer-max-back-bytes': '0',
        'vd-lavc-threads': '1',
        // Cheaper here than what mpv calls fast.
        'sws-scaler': 'bilinear',
      }.entries) {
        // One an older library does not know is no reason to stop.
        mpv.option(player, text(key), text(value));
      }
      if (mpv.initialize(player) < 0) throw StateError('init');
      final create = memory<_Param>(2);
      create[0]
        ..type = 1
        ..data = text('sw').cast();
      create[1]
        ..type = 0
        ..data = nullptr;
      final out = memory<_Ptr>();
      if (mpv.contextCreate(out, player, create) < 0) throw StateError('sw');

      final room = memory<Uint8>(_bytes + 128);
      final pixels = Pointer<Uint8>.fromAddress((room.address + 63) ~/ 64 * 64);
      final size = memory<Int32>(2)
        ..[0] = side
        ..[1] = side;
      final stride = memory<ffi.Size>()..value = row;
      final wait = memory<Int32>()..value = 0;
      final draw = memory<_Param>(6);
      for (final (i, (type, data)) in [
        (17, size.cast<Void>()),
        (18, text('bgr0').cast<Void>()),
        (19, stride.cast<Void>()),
        (20, pixels.cast<Void>()),
        (12, wait.cast<Void>()),
        (0, nullptr),
      ].indexed) {
        draw[i]
          ..type = type
          ..data = data;
      }
      final clip = MpvClip._(player, out.value, memory, pixels, draw);
      clip._run(['loadfile', path]);
      return clip;
    } catch (_) {
      memory.releaseAll();
      unawaited(_end(player));
      return null;
    }
  }

  static Future<void> _end(_Ptr player) =>
      _away((NativeLibrary.path, player.address));
  static Future<void> _away((String, int) at) =>
      Isolate.run(() => _close(at)).catchError((Object _) {});

  void _run(List<String> words) => using((arena) {
    final list = arena<_Text>(words.length + 1);
    for (final (i, w) in words.indexed) {
      list[i] = w.toNativeUtf8(allocator: arena);
    }
    list[words.length] = nullptr;
    _Mpv.instance.command(_player, list);
  });

  void play(bool on) {
    if (!_closed) _run(['set', 'pause', on ? 'no' : 'yes']);
  }

  /// The newest picture, or null when nothing changed since the last one.
  /// It is the player's own memory: use it up before asking again.
  Uint8List? frame() {
    final mpv = _Mpv.instance;
    if (_closed || mpv.contextUpdate(_context) & 1 == 0) return null;
    if (mpv.contextRender(_context, _draw) < 0) return null;
    // The fourth byte is left as it was: nothing here is see-through.
    final words = _pixels.cast<Uint32>().asTypedList(_bytes ~/ 4);
    for (var i = 0; i < words.length; i++) {
      words[i] |= 0xFF000000;
    }
    return _pixels.asTypedList(_bytes);
  }

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    // Its memory may be in use until this returns.
    _Mpv.instance.contextFree(_context);
    _memory.releaseAll();
    await _end(_player);
  }
}

/// A moving cover on Linux and Windows.
class MpvCover extends StatefulWidget {
  final File file;
  final ValueListenable<bool> playing;
  final VoidCallback onReady;
  const MpvCover({
    super.key,
    required this.file,
    required this.playing,
    required this.onReady,
  });

  @override
  State<MpvCover> createState() => _MpvCoverState();
}

class _MpvCoverState extends State<MpvCover> {
  MpvClip? _clip;
  final _picture = ValueNotifier<ui.Image?>(null);
  bool _busy = false, _beating = false, _gone = false;

  @override
  void initState() {
    super.initState();
    _clip = MpvClip.open(widget.file.path);
    widget.playing.addListener(_follow);
    if (_clip != null) _beat(true);
  }

  void _follow() {
    if (widget.playing.value) {
      _clip?.play(true);
      _beat(_clip != null);
    } else if (_picture.value != null) {
      _clip?.play(false);
      _beat(false);
    }
  }

  void _beat(bool on) {
    if (on == _beating) return;
    _beating = on;
    on
        ? SlowClock.instance.addListener(_draw)
        : SlowClock.instance.removeListener(_draw);
  }

  void _draw() {
    if (_busy) return;
    final pixels = _clip?.frame();
    if (pixels == null) return;
    _busy = true;
    ui.decodeImageFromPixels(
      pixels,
      MpvClip.side,
      MpvClip.side,
      ui.PixelFormat.bgra8888,
      rowBytes: MpvClip.row,
      (image) {
        _busy = false;
        if (_gone) return image.dispose();
        final before = _picture.value;
        _picture.value = image;
        // The frame on screen may still use it.
        if (before != null) {
          WidgetsBinding.instance.addPostFrameCallback((_) => before.dispose());
        } else {
          widget.onReady();
          if (!widget.playing.value) {
            _clip?.play(false);
            _beat(false);
          }
        }
      },
    );
  }

  @override
  void dispose() {
    _gone = true;
    widget.playing.removeListener(_follow);
    _beat(false);
    unawaited(_clip?.close());
    _picture.value?.dispose();
    _picture.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => CustomPaint(
    painter: _Picture(_picture),
    child: const SizedBox.expand(),
  );
}

class _Picture extends CustomPainter {
  final ValueNotifier<ui.Image?> picture;
  _Picture(this.picture) : super(repaint: picture);

  @override
  void paint(Canvas canvas, Size size) {
    final image = picture.value;
    if (image == null) return;
    canvas.drawImageRect(
      image,
      Offset.zero & Size(image.width.toDouble(), image.height.toDouble()),
      Offset.zero & size,
      Paint()..filterQuality = FilterQuality.medium,
    );
  }

  @override
  bool shouldRepaint(_Picture old) => old.picture != picture;
}
