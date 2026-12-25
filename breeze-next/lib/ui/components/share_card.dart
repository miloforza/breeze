import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui show ImageByteFormat;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import '../../src/models.dart';
import '../i18n/i18n.dart';
import '../state/breeze_scope.dart';
import '../theme/ambient_tint.dart';
import '../theme/breeze_brand.dart';
import '../theme/tokens.dart';
import 'artwork_box.dart';

/// Colours for anything drawn on a card, whatever theme Breeze is in.
const cardPalette = BreezePalette.oled;

/// The background and wordmark every shared picture has.
class ShareCardFrame extends StatelessWidget {
  static const width = 360.0;
  final ArtworkPalette colors;
  final Widget child;
  final double minHeight;
  const ShareCardFrame({
    super.key,
    required this.colors,
    required this.child,
    this.minHeight = 360,
  });

  @override
  Widget build(BuildContext context) => MediaQuery.withNoTextScaling(
    child: Container(
      width: width,
      constraints: BoxConstraints(minHeight: minHeight),
      padding: const EdgeInsets.all(26),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [colors.primary, colors.secondary],
        ),
      ),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          child,
          const Padding(
            padding: EdgeInsets.only(top: 24),
            child: BreezeWordmark(
              palette: cardPalette,
              fontSize: 19,
              animateOnHover: false,
            ),
          ),
        ],
      ),
    ),
  );
}

/// Cover, title and artist, as they stand on a card.
class ShareCardSong extends StatelessWidget {
  final Track track;
  final bool loadNetworkImage;
  const ShareCardSong({
    super.key,
    required this.track,
    this.loadNetworkImage = true,
  });

  @override
  Widget build(BuildContext context) => Row(
    children: [
      BreezeArtworkBox(
        track: track,
        size: 52,
        borderRadius: 10,
        loadNetworkImage: loadNetworkImage,
      ),
      const SizedBox(width: 14),
      Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              track.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 16,
                fontWeight: FontWeight.w800,
              ),
            ),
            Text(
              track.artist,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: Colors.white.withValues(alpha: 0.8),
                fontSize: 13,
              ),
            ),
          ],
        ),
      ),
    ],
  );
}

/// Turns what is under [card] (a `RepaintBoundary`) into a PNG, 1080 px wide.
Future<Uint8List?> cardPng(GlobalKey card) async {
  final boundary = card.currentContext?.findRenderObject();
  if (boundary is! RenderRepaintBoundary) return null;
  final image = await boundary.toImage(pixelRatio: 3);
  try {
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    return data?.buffer.asUint8List();
  } finally {
    image.dispose();
  }
}

/// The card, shrunk to fit, with buttons to copy (or share) and save it.
class ShareCard extends StatefulWidget {
  final String fileName;
  final Widget card;
  final double maxPreviewHeight;
  const ShareCard({
    super.key,
    required this.fileName,
    required this.card,
    this.maxPreviewHeight = 340,
  });

  @override
  State<ShareCard> createState() => _ShareCardState();
}

class _ShareCardState extends State<ShareCard> {
  final _card = GlobalKey();
  bool _busy = false;

  Future<void> _export(bool save) async {
    if (_busy) return;
    setState(() => _busy = true);
    final ui = BreezeScope.of(context);
    var message = t('The picture could not be made.');
    try {
      final png = await cardPng(_card);
      if (png != null && save) {
        final path = await ui.onSaveImage?.call(widget.fileName, png);
        message = path == null
            ? ''
            : ui.phone != null
            ? t('Picture saved')
            : t('Saved to {path}', {'path': path});
      } else if (png != null) {
        final done = await ui.onShareImage?.call(widget.fileName, png) ?? false;
        message = ui.phone != null && done
            ? ''
            : done
            ? t('Picture copied')
            : t('Copying pictures is not available here. Save it instead.');
      }
    } catch (_) {
      // The message says it.
    }
    if (message.isNotEmpty) ui.showToast(message);
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final ui = BreezeScope.of(context);
    final palette = ui.palette;
    final phone = ui.phone != null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Center(
          child: ConstrainedBox(
            constraints: BoxConstraints(maxHeight: widget.maxPreviewHeight),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(18),
              child: FittedBox(
                child: RepaintBoundary(
                  key: _card,
                  child: Material(
                    type: MaterialType.transparency,
                    child: widget.card,
                  ),
                ),
              ),
            ),
          ),
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: FilledButton.icon(
                key: const ValueKey('card-share'),
                onPressed: _busy ? null : () => unawaited(_export(false)),
                style: FilledButton.styleFrom(
                  backgroundColor: palette.accent,
                  foregroundColor: palette.accentInk,
                ),
                icon: Icon(
                  phone ? Icons.ios_share_rounded : Icons.copy_rounded,
                  size: 18,
                ),
                label: Text(phone ? t('Share') : t('Copy picture')),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: OutlinedButton.icon(
                key: const ValueKey('card-save'),
                onPressed: _busy ? null : () => unawaited(_export(true)),
                icon: const Icon(Icons.save_alt_rounded, size: 18),
                label: Text(t('Save picture')),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

/// Choose one to four lines and share them as a picture.
class LyricCardSheet extends StatefulWidget {
  final bool loadNetworkImage;
  const LyricCardSheet({super.key, this.loadNetworkImage = true});
  static const maxLines = 4;

  @override
  State<LyricCardSheet> createState() => _LyricCardSheetState();
}

class _LyricCardSheetState extends State<LyricCardSheet> {
  Set<int>? _chosen;
  String _track = '';
  ScrollController? _scroll;

  @override
  void dispose() {
    _scroll?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ui = BreezeScope.of(context);
    final palette = ui.palette;
    final track = ui.currentTrack, lyrics = ui.lyrics;
    final lines = lyrics?.text ?? const <String>[];
    if (track == null || lines.isEmpty) {
      return Text(
        t('There are no lyrics to share for this song.'),
        style: TextStyle(color: palette.inkMuted, fontSize: 13),
      );
    }
    if (_track != track.id) {
      _track = track.id;
      var start = lyrics!.lines.isEmpty
          ? 0
          : lyrics.active(ui.playback.position).clamp(0, lines.length - 1);
      while (start < lines.length - 1 && lines[start].trim().isEmpty) {
        start++;
      }
      _chosen = {start};
      _scroll?.dispose();
      _scroll = ScrollController(initialScrollOffset: 36.0 * start);
    }
    final chosen = _chosen!;
    final picked = [
      for (final i in chosen.toList()..sort())
        if (i < lines.length) lines[i],
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ShareCard(
          fileName: 'breeze-lyrics.png',
          maxPreviewHeight: 260,
          card: ShareCardFrame(
            key: const ValueKey('lyric-card'),
            colors: ui.artwork,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                ShareCardSong(
                  track: track,
                  loadNetworkImage: widget.loadNetworkImage,
                ),
                const SizedBox(height: 26),
                for (final line in picked)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Text(
                      line,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 24,
                        fontWeight: FontWeight.w800,
                        letterSpacing: -0.5,
                        height: 1.22,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 14),
        Text(
          t('Choose up to {count} lines', {'count': LyricCardSheet.maxLines}),
          style: TextStyle(color: palette.inkMuted, fontSize: 12.5),
        ),
        const SizedBox(height: 4),
        SizedBox(
          height: 180,
          child: ListView.builder(
            key: const ValueKey('lyric-card-lines'),
            controller: _scroll,
            itemExtent: 36,
            itemCount: lines.length,
            itemBuilder: (context, i) {
              final on = chosen.contains(i);
              final can =
                  lines[i].trim().isNotEmpty &&
                  (on
                      ? chosen.length > 1
                      : chosen.length < LyricCardSheet.maxLines);
              return InkWell(
                key: ValueKey('lyric-card-line-$i'),
                borderRadius: BorderRadius.circular(10),
                onTap: can
                    ? () => setState(
                        () => on ? chosen.remove(i) : chosen.add(i),
                      )
                    : null,
                child: Row(
                  children: [
                    const SizedBox(width: 6),
                    Icon(
                      on
                          ? Icons.check_circle_rounded
                          : Icons.circle_outlined,
                      size: 18,
                      color: on
                          ? palette.accent
                          : palette.inkMuted.withValues(alpha: can ? 1 : 0.35),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        lines[i],
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: on || can ? palette.ink : palette.inkMuted,
                          fontSize: 13.5,
                        ),
                      ),
                    ),
                  ],
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}
