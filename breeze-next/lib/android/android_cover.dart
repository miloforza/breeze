import 'dart:async';
import 'dart:io';
import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// A moving cover on Android: its own silent player draws into a texture.
class AndroidCover extends StatefulWidget {
  final File file;
  final ValueListenable<bool> playing;
  final VoidCallback onReady;
  const AndroidCover({
    super.key,
    required this.file,
    required this.playing,
    required this.onReady,
  });

  @override
  State<AndroidCover> createState() => _AndroidCoverState();
}

class _AndroidCoverState extends State<AndroidCover> {
  static const _channel = MethodChannel('app.melo.music/host');
  int? _id;

  @override
  void initState() {
    super.initState();
    widget.playing.addListener(_follow);
    unawaited(_open());
  }

  Future<void> _open() async {
    try {
      final id = await _channel.invokeMethod<int>(
        'cover.open',
        widget.file.path,
      );
      if (id == null) return;
      if (!mounted) return _close(id);
      setState(() => _id = id);
      widget.onReady();
      if (!widget.playing.value) _play(id);
    } catch (_) {
      // The still cover stays.
    }
  }

  void _play(int id) => unawaited(
    _channel
        .invokeMethod<void>('cover.play', {'id': id, 'on': widget.playing.value})
        .catchError((Object _) {}),
  );

  static void _close(int id) => unawaited(
    _channel.invokeMethod<void>('cover.close', id).catchError((Object _) {}),
  );

  void _follow() {
    if (_id case final id?) _play(id);
  }

  @override
  void dispose() {
    widget.playing.removeListener(_follow);
    if (_id case final id?) _close(id);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => _id == null
      ? const SizedBox.expand()
      : SizedBox.expand(child: Texture(textureId: _id!));
}
