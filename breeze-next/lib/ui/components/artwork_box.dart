import 'dart:io';
import 'package:flutter/material.dart';
import '../../src/catalog.dart';
import '../../src/models.dart';
import '../theme/ambient_tint.dart';
import '../theme/glass_backdrop.dart';
import '../theme/tokens.dart';
import 'moving_cover.dart';

/// Rounded artwork renderer that loads HTTPS artwork when provided and falls
/// back to a curated gradient + subtle monogram for offline/deterministic views.
class BreezeArtworkBox extends StatelessWidget {
  /// Covers saved with downloads, by track id. They win over the network so a
  /// downloaded song looks right with no connection.
  static final offline = <String, File>{};

  /// The picture shown for [track], or null when only the drawn cover is left.
  static ImageProvider? cover(Track? track) {
    if (offline[track?.id] case final file?) return FileImage(file);
    final raw = track?.thumbnail ?? '';
    // Black bars would count as the cover's colour.
    final url = videoStill(raw, small: true) ?? largeArt(raw);
    return url.startsWith('https://') ? NetworkImage(url) : null;
  }

  static const _small = 180;

  /// Old videos without a sharp still, so they are asked for only once.
  static final _noSharp = <String>{};

  final Track? track;
  final double? size;
  final double borderRadius;
  final Widget? overlay;

  /// Lets glass in [overlay] lie over the picture.
  final GlassBackdrop? backdrop;
  final bool loadNetworkImage;

  /// Height in pixels to decode to, where neither the small nor the full
  /// size fits, as for the many middle-sized covers on a TV.
  final int? decodeHeight;

  /// For the player's large cover: on a sharp screen it is shown at about a
  /// thousand pixels, so it asks for that many instead of the usual 544.
  final bool sharp;

  /// Shows the album's moving cover over the picture where there is one.
  final bool moving;

  const BreezeArtworkBox({
    super.key,
    required this.track,
    this.size,
    this.borderRadius = 12,
    this.overlay,
    this.backdrop,
    this.loadNetworkImage = true,
    this.decodeHeight,
    this.moving = false,
    this.sharp = false,
  });

  @override
  Widget build(BuildContext context) {
    final palette = ArtworkPalette.forTrack(track);
    final label = (track?.title ?? 'B').trim();
    final initial = label.isEmpty ? 'B' : label.substring(0, 1).toUpperCase();

    Widget fallback = Container(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [palette.accent, palette.primary, palette.secondary],
        ),
      ),
      child: Center(
        child: LayoutBuilder(
          builder: (context, constraints) {
            final edge = constraints.biggest.shortestSide;
            if (edge < 44) {
              return Icon(
                Icons.music_note_rounded,
                size: edge * 0.45,
                color: Colors.white.withValues(alpha: 0.78),
              );
            }
            return Stack(
              alignment: Alignment.center,
              children: [
                Container(
                  width: edge * 0.62,
                  height: edge * 0.62,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: Colors.white.withValues(alpha: 0.24),
                      width: 1.5,
                    ),
                  ),
                ),
                Text(
                  initial,
                  style: TextStyle(
                    color: Colors.white.withValues(alpha: 0.90),
                    fontSize: edge * 0.30,
                    fontWeight: FontWeight.w800,
                    letterSpacing: -1.0,
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );

    final rawThumb = track?.thumbnail ?? '';
    // A list needs no large picture: decoded, one takes more than a megabyte.
    // By height, the short side of a wide video picture, so it stays sharp.
    final small =
        size != null &&
        size! * MediaQuery.devicePixelRatioOf(context) <= _small;
    final decode = decodeHeight ?? (small ? _small : null);
    final plain = largeArt(rawThumb, decode ?? 544);
    // A song played from a video has the video's still for a cover.
    final still = videoStill(rawThumb, small: (decode ?? 544) <= _small);
    final large = sharp && MediaQuery.devicePixelRatioOf(context) > 1.5;
    final full = large ? 1080 : 544;
    final thumb = still == null || _noSharp.contains(still)
        ? (large ? largeArt(rawThumb, full) : plain)
        : still;
    final reduced = BreezeTokens.isReducedMotion(context);
    Widget visual = fallback;
    final saved = offline[track?.id];
    if (saved != null) {
      visual = Image.file(
        saved,
        cacheHeight: decode ?? full,
        key: ValueKey('art-offline-${track?.id}'),
        fit: BoxFit.cover,
        filterQuality: FilterQuality.medium,
        errorBuilder: (_, _, _) => fallback,
      );
    } else if (loadNetworkImage && thumb.startsWith('https://')) {
      // The usual size is often there already, from the list or the bar.
      final Widget under = large && thumb != plain
          ? Stack(
              fit: StackFit.expand,
              children: [
                fallback,
                Image.network(
                  plain,
                  fit: BoxFit.cover,
                  filterQuality: FilterQuality.medium,
                  errorBuilder: (_, _, _) => const SizedBox.shrink(),
                ),
              ],
            )
          : fallback;
      visual = Image.network(
        thumb,
        // A still is wide; whole, it would take four times a cover's memory.
        cacheHeight: decode ?? (thumb == still ? (large ? 720 : 544) : null),
        key: ValueKey('art-$thumb'),
        fit: BoxFit.cover,
        filterQuality: FilterQuality.medium,
        errorBuilder: (_, error, _) {
          if (thumb != still) return under;
          // Only a real "not there" is remembered, not a lost connection.
          if (error is NetworkImageLoadException) _noSharp.add(thumb);
          return Image.network(
            plain,
            cacheHeight: decode,
            fit: BoxFit.cover,
            filterQuality: FilterQuality.medium,
            errorBuilder: (_, _, _) => fallback,
          );
        },
        frameBuilder: (_, child, frame, wasSync) {
          if (wasSync || reduced) {
            return frame != null || wasSync ? child : under;
          }
          return Stack(
            fit: StackFit.expand,
            children: [
              under,
              AnimatedOpacity(
                opacity: frame != null ? 1.0 : 0.0,
                duration: const Duration(milliseconds: 260),
                curve: Curves.easeOutCubic,
                child: child,
              ),
            ],
          );
        },
      );
    }

    Widget picture = AnimatedSwitcher(
      duration: BreezeTokens.motion(context, const Duration(milliseconds: 280)),
      switchInCurve: Curves.easeOutCubic,
      switchOutCurve: Curves.easeInCubic,
      child: SizedBox.expand(
        key: ValueKey('art-slot-${track?.id ?? 'none'}-$thumb'),
        child: visual,
      ),
    );
    if (backdrop case final backdrop?) {
      picture = GlassSource(backdrop: backdrop, child: picture);
    }
    final box = ClipRRect(
      borderRadius: BorderRadius.circular(borderRadius),
      child: Stack(
        fit: StackFit.expand,
        children: [
          picture,
          // A video's own still is not the album's cover.
          if (moving && still == null) MovingCover(track: track),
          if (overlay != null) overlay!,
        ],
      ),
    );

    if (size != null) {
      return SizedBox(width: size, height: size, child: box);
    }
    return AspectRatio(aspectRatio: 1, child: box);
  }
}
