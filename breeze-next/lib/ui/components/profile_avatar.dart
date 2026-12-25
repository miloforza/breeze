import 'dart:io';
import 'package:flutter/material.dart';
import '../theme/tokens.dart';

/// Circular Breeze profile avatar:
/// 1. Local custom picture ([avatarPath]) if present on disk.
/// 2. Cloud profile picture ([avatarUrl]) when signed in & network images enabled.
/// 3. Accent-tinted initials badge when a [displayName] is set.
/// 4. Clean glass silhouette icon for signed-out / unnamed profiles.
class BreezeProfileAvatar extends StatelessWidget {
  final String? avatarPath;
  final String? avatarUrl;
  final String displayName;
  final double size;
  final BreezePalette palette;
  final bool loadNetworkImage;

  const BreezeProfileAvatar({
    super.key,
    required this.displayName,
    required this.palette,
    this.avatarPath,
    this.avatarUrl,
    this.size = 34,
    this.loadNetworkImage = true,
  });

  static String _initials(String name) {
    final parts = name
        .trim()
        .split(RegExp(r'\s+'))
        .where((p) => p.isNotEmpty)
        .toList();
    if (parts.isEmpty) return '';
    if (parts.length == 1) return parts.first.substring(0, 1).toUpperCase();
    return (parts.first.substring(0, 1) + parts.last.substring(0, 1))
        .toUpperCase();
  }

  Widget _fallback() {
    final initials = _initials(displayName);
    if (initials.isNotEmpty) {
      return DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              palette.accent.withValues(alpha: 0.92),
              palette.accent.withValues(alpha: 0.56),
            ],
          ),
        ),
        child: Center(
          child: Text(
            initials,
            style: TextStyle(
              color: palette.accentInk,
              fontSize: size * 0.40,
              fontWeight: FontWeight.w800,
              letterSpacing: -0.4,
            ),
          ),
        ),
      );
    }
    return DecoratedBox(
      decoration: BoxDecoration(
        color: palette.ink.withValues(alpha: 0.10),
      ),
      child: Center(
        child: Icon(
          Icons.person_rounded,
          size: size * 0.56,
          color: palette.inkMuted,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final path = avatarPath?.trim() ?? '';
    final url = avatarUrl?.trim() ?? '';
    final localFile = path.isNotEmpty ? File(path) : null;
    final hasLocal = localFile != null && localFile.existsSync();

    Widget child;
    if (hasLocal) {
      child = Image.file(
        localFile,
        key: ValueKey('avatar-file-$path-${localFile.lastModifiedSync().millisecondsSinceEpoch}'),
        width: size,
        height: size,
        fit: BoxFit.cover,
        cacheWidth: (size * 3).round(),
        errorBuilder: (_, _, _) => _fallback(),
      );
    } else if (loadNetworkImage && url.startsWith('https://')) {
      child = Image.network(
        url,
        width: size,
        height: size,
        fit: BoxFit.cover,
        errorBuilder: (_, _, _) => _fallback(),
      );
    } else {
      child = _fallback();
    }

    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        border: Border.all(
          color: palette.ink.withValues(alpha: 0.16),
          width: 1,
        ),
      ),
      child: ClipOval(child: child),
    );
  }
}
