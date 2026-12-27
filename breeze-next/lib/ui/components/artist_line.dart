import 'dart:async';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import '../../src/models.dart';
import '../state/breeze_scope.dart';

/// A line of text with a song's artists in it, each of which opens their page.
///
/// In a list the names are small and sit where people press to play the song,
/// so there only a mouse opens them, and a finger still plays. With [touch], as
/// in the player, a finger opens them too.
class ArtistLine extends StatefulWidget {
  final Track? track;

  /// What the line says, when that is more than the artists. Without the
  /// artists in it, as for a radio station, it is only text.
  final String? text;
  final TextStyle style;
  final bool touch;

  const ArtistLine({
    super.key,
    required this.track,
    this.text,
    required this.style,
    this.touch = false,
  });

  @override
  State<ArtistLine> createState() => _ArtistLineState();
}

class _ArtistLineState extends State<ArtistLine> {
  static const _mouse = {PointerDeviceKind.mouse, PointerDeviceKind.trackpad};

  var _links = const <ArtistLink>[];
  final _taps = <TapGestureRecognizer>[];
  int? _hovered;

  @override
  void initState() {
    super.initState();
    _find();
  }

  @override
  void didUpdateWidget(ArtistLine old) {
    super.didUpdateWidget(old);
    if (old.track != widget.track || old.touch != widget.touch) _find();
  }

  @override
  void dispose() {
    _forget();
    super.dispose();
  }

  void _forget() {
    for (final tap in _taps) {
      tap.dispose();
    }
    _taps.clear();
  }

  void _find() {
    _forget();
    _hovered = null;
    final track = widget.track;
    _links = track == null ? const [] : artistLinks(track);
    for (final link in _links) {
      _taps.add(
        TapGestureRecognizer(supportedDevices: widget.touch ? null : _mouse)
          ..onTap = () => unawaited(
            context
                .getInheritedWidgetOfExactType<BreezeScope>()!
                .controller
                .openTrackArtist(track!, id: link.id),
          ),
      );
    }
  }

  void _hover(int? link) {
    if (mounted && _hovered != link) setState(() => _hovered = link);
  }

  @override
  Widget build(BuildContext context) {
    final artist = widget.track?.artist ?? '', text = widget.text ?? artist;
    final from = artist.isEmpty ? -1 : text.indexOf(artist);
    if (from < 0 || _links.isEmpty) {
      return Text(
        text,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: widget.style,
      );
    }
    final spans = <TextSpan>[];
    var at = 0;
    for (final (i, link) in _links.indexed) {
      final start = from + link.start, end = from + link.end;
      if (start > at) spans.add(TextSpan(text: text.substring(at, start)));
      spans.add(
        TextSpan(
          text: text.substring(start, end),
          recognizer: _taps[i],
          mouseCursor: SystemMouseCursors.click,
          onEnter: (_) => _hover(i),
          onExit: (_) => _hover(null),
          style: _hovered == i
              ? TextStyle(
                  decoration: TextDecoration.underline,
                  decorationColor: widget.style.color,
                )
              : null,
        ),
      );
      at = end;
    }
    if (at < text.length) spans.add(TextSpan(text: text.substring(at)));
    return Text.rich(
      TextSpan(children: spans),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: widget.style,
    );
  }
}
