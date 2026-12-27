import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../src/catalog.dart';
import '../../src/models.dart';
import '../../src/search.dart' show searchRefused;
import '../components/artwork_box.dart';
import '../components/catalog_widgets.dart' show formatDuration;
import '../components/liked_heart.dart';
import '../i18n/i18n.dart';
import '../state/breeze_scope.dart';
import '../state/ui_controller.dart';
import '../theme/ambient_tint.dart';
import '../theme/breeze_brand.dart';
import '../theme/tokens.dart';
import 'tv_focus.dart';

/// Words large enough to read from the couch.
class TvText extends StatelessWidget {
  final String text;
  final double size;
  final FontWeight weight;
  final bool muted;
  final Color? color;
  final int lines;
  final TextAlign? align;
  const TvText(
    this.text, {
    super.key,
    this.size = 16,
    this.weight = FontWeight.w600,
    this.muted = false,
    this.color,
    this.lines = 1,
    this.align,
  });
  const TvText.title(this.text, {super.key, this.lines = 1, this.align})
    : size = 30,
      weight = FontWeight.w800,
      muted = false,
      color = null;
  const TvText.heading(this.text, {super.key})
    : size = 20,
      weight = FontWeight.w800,
      muted = false,
      color = null,
      lines = 1,
      align = null;
  const TvText.small(
    this.text, {
    super.key,
    this.lines = 1,
    this.align,
    this.size = 14,
    this.color,
  }) : weight = FontWeight.w500,
       muted = true;

  @override
  Widget build(BuildContext context) {
    final palette = BreezeScope.of(context).palette;
    return Text(
      text,
      maxLines: lines,
      overflow: TextOverflow.ellipsis,
      textAlign: align,
      style: TextStyle(
        color: color ?? (muted ? palette.inkMuted : palette.ink),
        fontSize: size,
        fontWeight: weight,
        height: 1.22,
        letterSpacing: size >= 20 ? -0.4 : 0,
      ),
    );
  }
}

/// A pill the remote can press.
class TvButton extends StatelessWidget {
  final String label;
  final IconData? icon;
  final VoidCallback? onSelect;
  final bool filled, selected;
  final String tag;
  const TvButton({
    super.key,
    required this.label,
    this.icon,
    required this.onSelect,
    this.filled = false,
    this.selected = false,
    this.tag = '',
  });

  @override
  Widget build(BuildContext context) {
    final palette = BreezeScope.of(context).palette;
    final on = filled || selected;
    final ink = on ? palette.accentInk : palette.ink;
    return TvFocusable(
      tag: tag,
      round: true,
      filled: on,
      label: label,
      selected: selected ? true : null,
      onSelect: onSelect,
      builder: (context, focused) => Container(
        height: 44,
        padding: EdgeInsets.fromLTRB(icon == null ? 20 : 15, 0, 20, 0),
        decoration: BoxDecoration(
          color: on ? palette.accent : palette.ink.withValues(alpha: 0.10),
          borderRadius: BorderRadius.circular(999),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (icon != null) ...[
              Icon(icon, size: 21, color: ink),
              const SizedBox(width: 8),
            ],
            Flexible(
              child: ExcludeSemantics(
                child: TvText(label, size: 15.5, color: ink),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// A round button that is only a picture, with its name below while focused.
class TvIconButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback onSelect;
  final bool on, filled;

  /// Without the disc behind it until it has the focus, as in the player.
  final bool bare;
  final Color? color;
  final double size;
  final String tag;
  const TvIconButton({
    super.key,
    required this.icon,
    required this.label,
    required this.onSelect,
    this.on = false,
    this.filled = false,
    this.bare = false,
    this.color,
    this.size = 46,
    this.tag = '',
  });

  @override
  Widget build(BuildContext context) {
    final palette = BreezeScope.of(context).palette;
    return TvFocusable(
      tag: tag,
      round: true,
      filled: filled,
      label: label,
      selected: on ? true : null,
      scale: 1.1,
      onSelect: onSelect,
      builder: (context, focused) => Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: filled
              ? palette.accent
              : palette.ink.withValues(
                  alpha: bare && !focused
                      ? 0
                      : on
                      ? 0.20
                      : 0.10,
                ),
        ),
        child: Icon(
          icon,
          size: size * (bare ? 0.6 : 0.5),
          color: filled
              ? palette.accentInk
              : color ?? (on ? palette.accent : palette.ink),
        ),
      ),
    );
  }
}

/// A wide row: a setting, a playlist or a choice.
class TvTile extends StatelessWidget {
  final IconData? icon;
  final Widget? leading;
  final String title;
  final String? subtitle, value;
  final bool? on;
  final bool selected;

  /// Whether the part of Settings under this title is open.
  final bool? open;
  final VoidCallback? onSelect, onMenu;
  final Color? color;
  final String tag;
  const TvTile({
    super.key,
    this.icon,
    this.leading,
    required this.title,
    this.subtitle,
    this.value,
    this.on,
    this.selected = false,
    this.open,
    required this.onSelect,
    this.onMenu,
    this.color,
    this.tag = '',
  });

  @override
  Widget build(BuildContext context) {
    final palette = BreezeScope.of(context).palette;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: TvFocusable(
        tag: tag,
        scale: 1.015,
        label: [title, ?value, ?subtitle].join(', '),
        selected: on ?? (selected ? true : null),
        onSelect: onSelect,
        onMenu: onMenu,
        builder: (context, focused) => ExcludeSemantics(
          child: Container(
            constraints: const BoxConstraints(minHeight: 52),
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 9),
            decoration: BoxDecoration(
              color: palette.ink.withValues(alpha: focused ? 0.13 : 0.06),
              borderRadius: BorderRadius.circular(14),
            ),
            child: Row(
              children: [
                if (leading != null) ...[
                  leading!,
                  const SizedBox(width: 14),
                ] else if (icon != null) ...[
                  Icon(icon, size: 23, color: color ?? palette.accent),
                  const SizedBox(width: 14),
                ],
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      TvText(title, size: 16.5, color: color),
                      if (subtitle case final s? when s.isNotEmpty)
                        TvText.small(s, lines: 2, size: 13.5),
                    ],
                  ),
                ),
                if (value case final v?) ...[
                  const SizedBox(width: 12),
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 220),
                    child: TvText.small(v, size: 15),
                  ),
                ],
                if (on case final on?) ...[
                  const SizedBox(width: 12),
                  _Switch(on: on, palette: palette),
                ],
                if (selected) ...[
                  const SizedBox(width: 12),
                  Icon(Icons.check_rounded, size: 23, color: palette.accent),
                ],
                if (open case final open?) ...[
                  const SizedBox(width: 12),
                  AnimatedRotation(
                    turns: open ? 0.5 : 0,
                    duration: BreezeTokens.motion(
                      context,
                      const Duration(milliseconds: 220),
                    ),
                    child: Icon(
                      Icons.expand_more_rounded,
                      size: 26,
                      color: open ? palette.accent : palette.inkMuted,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Switch extends StatelessWidget {
  final bool on;
  final BreezePalette palette;
  const _Switch({required this.on, required this.palette});

  @override
  Widget build(BuildContext context) => AnimatedContainer(
    duration: BreezeTokens.motion(context, Tv.move),
    width: 46,
    height: 27,
    padding: const EdgeInsets.all(3),
    alignment: on ? Alignment.centerRight : Alignment.centerLeft,
    decoration: BoxDecoration(
      color: on ? palette.accent : palette.ink.withValues(alpha: 0.20),
      borderRadius: BorderRadius.circular(99),
    ),
    child: Container(
      width: 21,
      height: 21,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: on ? palette.accentInk : Colors.white,
      ),
    ),
  );
}

/// The picture of an album, playlist or artist, no larger than it is shown.
class TvEntityArt extends StatelessWidget {
  final CatalogEntity entity;
  final double size;
  final bool loadNetworkImage;
  const TvEntityArt({
    super.key,
    required this.entity,
    required this.size,
    required this.loadNetworkImage,
  });

  static const decode = 320;

  @override
  Widget build(BuildContext context) {
    final tint = ArtworkPalette.forSeed(entity.id);
    final fallback = DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [tint.accent, tint.primary, tint.secondary],
        ),
      ),
    );
    final url = largeArt(entity.thumbnail, decode);
    return ClipRRect(
      borderRadius: BorderRadius.circular(
        entity.kind == EntityKind.artist ? size / 2 : 14,
      ),
      child: SizedBox.square(
        dimension: size,
        child: loadNetworkImage && url.startsWith('https://')
            ? Image.network(
                url,
                cacheHeight: decode,
                fit: BoxFit.cover,
                filterQuality: FilterQuality.medium,
                errorBuilder: (_, _, _) => fallback,
                frameBuilder: (_, child, frame, now) =>
                    now || frame != null ? child : fallback,
              )
            : fallback,
      ),
    );
  }
}

/// A large cover with its name below.
class TvCard extends StatelessWidget {
  static const width = 150.0, height = width + 52;
  final Widget Function(double size) art;
  final String title, subtitle;
  final bool round;
  final VoidCallback onSelect;
  final VoidCallback? onMenu;
  final String tag;
  const TvCard({
    super.key,
    required this.art,
    required this.title,
    this.subtitle = '',
    this.round = false,
    required this.onSelect,
    this.onMenu,
    this.tag = '',
  });

  TvCard.track(
    Track track, {
    super.key,
    required List<Track> among,
    required BreezeUiController ui,
    required bool loadNetworkImage,
    VoidCallback? onSelect,
    this.tag = '',
  }) : art = ((size) => LikedCover(
         track: track,
         child: BreezeArtworkBox(
           track: track,
           size: size,
           borderRadius: 14,
           decodeHeight: TvEntityArt.decode,
           loadNetworkImage: loadNetworkImage,
         ),
       )),
       title = track.title,
       subtitle = track.artist,
       round = false,
       onSelect =
           onSelect ??
           (() => unawaited(ui.playTrack(track, contextTracks: among))),
       onMenu = (() => ui.openContextMenu(track));

  TvCard.entity(
    CatalogEntity entity, {
    super.key,
    required BreezeUiController ui,
    required bool loadNetworkImage,
    VoidCallback? onSelect,
    this.tag = '',
  }) : art = ((size) => TvEntityArt(
         entity: entity,
         size: size,
         loadNetworkImage: loadNetworkImage,
       )),
       title = entity.title,
       subtitle = entity.subtitle,
       round = entity.kind == EntityKind.artist,
       onSelect = onSelect ?? (() => ui.openEntity(entity)),
       onMenu = null;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: width,
    child: _Labelled(
      title: title,
      subtitle: subtitle,
      center: round,
      child: (label) => TvFocusable(
        tag: tag,
        round: round,
        scale: 1.07,
        label: subtitle.isEmpty ? title : '$title, $subtitle',
        onSelect: onSelect,
        onMenu: onMenu,
        onFocus: label,
        builder: (context, focused) => art(width),
      ),
    ),
  );
}

/// The words under a card, clearer while the card has the focus.
class _Labelled extends StatefulWidget {
  final String title, subtitle;
  final bool center;
  final Widget Function(ValueChanged<bool> onFocus) child;
  const _Labelled({
    required this.title,
    required this.subtitle,
    required this.center,
    required this.child,
  });

  @override
  State<_Labelled> createState() => _LabelledState();
}

class _LabelledState extends State<_Labelled> {
  bool _on = false;

  @override
  Widget build(BuildContext context) {
    final palette = BreezeScope.of(context).palette;
    final align = widget.center ? TextAlign.center : null;
    return Column(
      crossAxisAlignment: widget.center
          ? CrossAxisAlignment.center
          : CrossAxisAlignment.start,
      children: [
        widget.child((on) => setState(() => _on = on)),
        const SizedBox(height: 11),
        ExcludeSemantics(
          child: TvText(
            widget.title,
            size: 15,
            align: align,
            color: _on ? palette.ink : palette.ink.withValues(alpha: 0.86),
          ),
        ),
        if (widget.subtitle.isNotEmpty)
          ExcludeSemantics(
            child: TvText.small(widget.subtitle, size: 13, align: align),
          ),
      ],
    );
  }
}

/// A heading over one row of cards.
class TvShelf extends StatelessWidget {
  final String title;
  final int count;
  final IndexedWidgetBuilder card;
  final double height;
  const TvShelf({
    super.key,
    required this.title,
    required this.count,
    required this.card,
    this.height = TvCard.height,
  });

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 14),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(left: Tv.ring),
          child: TvText.heading(title),
        ),
        SizedBox(
          height: height + 2 * Tv.ring,
          child: ListView.separated(
            key: PageStorageKey('tv-shelf-$title'),
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.fromLTRB(Tv.ring, Tv.ring, Tv.side, 0),
            itemCount: count,
            separatorBuilder: (_, _) => const SizedBox(width: 18),
            // Set apart, so a card that grows does not paint the row again.
            itemBuilder: (context, i) =>
                Align(alignment: Alignment.topLeft, child: card(context, i)),
          ),
        ),
      ],
    ),
  );
}

/// One song in a list.
class TvSong extends StatelessWidget {
  final Track track;
  final List<Track> among;
  final int? number;
  final String? note;
  final bool loadNetworkImage, dim;
  final VoidCallback? onSelect, onMenu;
  final String tag;
  const TvSong({
    super.key,
    required this.track,
    this.among = const [],
    this.number,
    this.note,
    this.dim = false,
    this.onSelect,
    this.onMenu,
    this.tag = '',
    required this.loadNetworkImage,
  });

  @override
  Widget build(BuildContext context) {
    final ui = BreezeScope.of(context), palette = ui.palette;
    final playing = ui.currentTrack?.id == track.id;
    final liked = ui.reactionFor(track.id) == Reaction.like;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: TvFocusable(
        tag: tag,
        scale: 1.012,
        label: '${track.title}, ${track.artist}',
        onSelect:
            onSelect ??
            () => unawaited(
              ui.playTrack(track, contextTracks: among.isEmpty ? null : among),
            ),
        onMenu: onMenu ?? () => ui.openContextMenu(track),
        builder: (context, focused) => ExcludeSemantics(
          child: Container(
            height: 60,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            decoration: BoxDecoration(
              color: palette.ink.withValues(
                alpha: focused
                    ? 0.13
                    : playing
                    ? 0.08
                    : 0,
              ),
              borderRadius: BorderRadius.circular(14),
            ),
            child: Row(
              children: [
                if (number != null)
                  SizedBox(width: 34, child: TvText.small('$number', size: 15)),
                BreezeArtworkBox(
                  track: track,
                  size: 44,
                  borderRadius: 9,
                  loadNetworkImage: loadNetworkImage,
                  overlay: playing
                      ? ColoredBox(
                          color: Colors.black.withValues(alpha: 0.42),
                          child: Center(
                            child: BreezeSoundwaveBadge(
                              playing: ui.isPlaying,
                              size: 24,
                            ),
                          ),
                        )
                      : null,
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      TvText(
                        track.title,
                        size: 16,
                        color: playing
                            ? palette.accent
                            : dim
                            ? palette.inkMuted
                            : null,
                      ),
                      TvText.small(track.artist, size: 13.5),
                    ],
                  ),
                ),
                if (liked) ...[
                  const SizedBox(width: 10),
                  Icon(
                    Icons.favorite_rounded,
                    size: 18,
                    color: palette.likePink,
                  ),
                ],
                if (note ??
                        (track.duration > 0
                            ? formatDuration(track.duration)
                            : null)
                    case final n?) ...[
                  const SizedBox(width: 14),
                  TvText.small(n, size: 14),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// A page is loading, failed or empty.
class TvStatus extends StatelessWidget {
  final bool loading;
  final String? error, empty;
  final VoidCallback? onRetry;
  const TvStatus({
    super.key,
    this.loading = false,
    this.error,
    this.empty,
    this.onRetry,
  });

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(Tv.ring, 30, Tv.side, 30),
    child: loading
        ? Center(
            child: CircularProgressIndicator(
              color: BreezeScope.of(context).palette.accent,
            ),
          )
        : Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TvText.small(
                error == searchRefused
                    ? t(searchRefused)
                    : error != null
                    ? t('Could not load this page.')
                    : empty ?? '',
                size: 17,
                lines: 3,
              ),
              if (error != null && onRetry != null) ...[
                const SizedBox(height: 16),
                TvButton(
                  key: const ValueKey('tv-retry'),
                  label: t('Try again'),
                  icon: Icons.refresh_rounded,
                  onSelect: onRetry,
                ),
              ],
            ],
          ),
  );
}

/// Music | Podcasts | Quran, as far as they are switched on. Radio has its
/// own place in the rail.
class TvModes extends StatelessWidget {
  final BreezeRoute here;
  final ValueChanged<BreezeRoute> onSelect;
  const TvModes({super.key, required this.here, required this.onSelect});

  static String tagOf(BreezeRoute route) => 'mode-${route.name}';

  @override
  Widget build(BuildContext context) {
    final ui = BreezeScope.of(context);
    final modes = [
      for (final (id, label) in breezeModes)
        if (id != 'radio' && ui.modeEnabled(id))
          (
            switch (id) {
              'music' => BreezeRoute.home,
              'podcasts' => BreezeRoute.podcasts,
              _ => BreezeRoute.quran,
            },
            label,
          ),
    ];
    if (modes.length < 2) return const SizedBox.shrink();
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final (route, label) in modes) ...[
          TvButton(
            key: ValueKey('tv-${tagOf(route)}-on-${here.name}'),
            tag: tagOf(route),
            label: t(label),
            selected: route == here,
            onSelect: () => onSelect(route),
          ),
          const SizedBox(width: 12),
        ],
      ],
    );
  }
}

/// A field the remote only passes over. OK opens the television's keyboard;
/// Up, Down and Back leave it. Focused right away, it would open the keyboard
/// over the page and hold on to the arrows.
class TvField extends StatefulWidget {
  final TextEditingController controller;
  final String hint;
  final IconData icon;
  final bool obscure;
  final TextInputType? keyboard;
  final TextInputAction action;
  final ValueChanged<String>? onChanged, onSubmitted;
  final String tag;
  const TvField({
    super.key,
    required this.controller,
    required this.hint,
    required this.icon,
    this.obscure = false,
    this.keyboard,
    this.action = TextInputAction.done,
    this.onChanged,
    this.onSubmitted,
    this.tag = '',
  });

  /// Stops typing, if anyone is. True when that is what Back did.
  static bool leave() {
    final typing = FocusManager.instance.primaryFocus?.context
        ?.findAncestorStateOfType<_TvFieldState>();
    if (typing == null || !typing._edit.hasFocus) return false;
    typing._leave();
    return true;
  }

  @override
  State<TvField> createState() => _TvFieldState();
}

class _TvFieldState extends State<TvField> {
  final _edit = FocusNode(debugLabel: 'tv typing', skipTraversal: true);

  /// Whether the television's own keyboard is on the screen.
  bool _keyboard = false;

  /// Back closes that keyboard without telling anyone; typing ends with it.
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final open = MediaQuery.viewInsetsOf(context).bottom > 0;
    if (_keyboard && !open && _edit.hasFocus) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _edit.hasFocus) _leave();
      });
    }
    _keyboard = open;
  }

  void _leave() => (_edit.ancestors.whereType<TvNode>().first).requestFocus();

  @override
  void dispose() {
    _edit.dispose();
    super.dispose();
  }

  KeyEventResult _onKey(FocusNode _, KeyEvent event) {
    if (event is KeyUpEvent || !_edit.hasFocus) return KeyEventResult.ignored;
    return switch (arrowOf(event.logicalKey)) {
      TraversalDirection.up || TraversalDirection.down => () {
        _leave();
        return KeyEventResult.handled;
      }(),
      // The caret; the shell must not move the focus instead.
      TraversalDirection.left ||
      TraversalDirection.right => KeyEventResult.skipRemainingHandlers,
      null => KeyEventResult.ignored,
    };
  }

  @override
  Widget build(BuildContext context) {
    final palette = BreezeScope.of(context).palette;
    return TvFocusable(
      tag: widget.tag,
      scale: 1.01,
      label: widget.hint,
      onSelect: _edit.requestFocus,
      builder: (context, focused) => Focus(
        canRequestFocus: false,
        skipTraversal: true,
        onKeyEvent: _onKey,
        child: Container(
          height: 50,
          padding: const EdgeInsets.symmetric(horizontal: 16),
          decoration: BoxDecoration(
            color: palette.ink.withValues(alpha: focused ? 0.13 : 0.08),
            borderRadius: BorderRadius.circular(14),
          ),
          child: Row(
            children: [
              Icon(widget.icon, size: 22, color: palette.inkMuted),
              const SizedBox(width: 12),
              Expanded(
                child: TextField(
                  controller: widget.controller,
                  focusNode: _edit,
                  obscureText: widget.obscure,
                  keyboardType: widget.keyboard,
                  textInputAction: widget.action,
                  autocorrect: false,
                  onChanged: widget.onChanged,
                  onSubmitted: (text) {
                    _leave();
                    widget.onSubmitted?.call(text);
                  },
                  style: TextStyle(color: palette.ink, fontSize: 17),
                  decoration: InputDecoration(
                    border: InputBorder.none,
                    isDense: true,
                    hintText: widget.hint,
                    hintStyle: TextStyle(color: palette.inkMuted),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Letters and digits to pick with the arrows. It works on every television,
/// whatever its own keyboard does with a remote. In the order of the alphabet,
/// or of a computer's keys; the last one picked is kept.
class TvKeyboard extends StatelessWidget {
  final ValueChanged<String> onType;
  final VoidCallback onDelete, onClear;
  final bool space;
  final String firstTag;
  const TvKeyboard({
    super.key,
    required this.onType,
    required this.onDelete,
    required this.onClear,
    this.space = true,
    this.firstTag = '',
  });

  static const _alphabet = 'abcdefghijklmnopqrstuvwxyz1234567890';

  /// Rows of ten; Delete ends the third and Clear the fourth.
  static const _computer = '1234567890qwertyuiopasdfghjkl<zxcvbnm';

  static double widthOf(BreezeUiController ui) =>
      ui.tvQwerty ? 10 * 36 : 6 * 44;

  @override
  Widget build(BuildContext context) {
    final ui = BreezeScope.of(context), palette = ui.palette;
    final qwerty = ui.tvQwerty, all = widthOf(ui);
    final cell = qwerty ? 36.0 : 44.0;
    Widget key(
      String id,
      Widget child,
      VoidCallback onSelect, {
      double? width,
      String? label,
      String tag = '',
    }) => SizedBox(
      // Kept when the order changes, and with it the focus.
      key: ValueKey('tv-cell-$id'),
      width: width ?? cell,
      height: 39,
      child: Padding(
        padding: const EdgeInsets.all(2),
        child: TvFocusable(
          key: ValueKey('tv-key-$id'),
          tag: tag,
          radius: 10,
          scale: 1.12,
          label: label ?? id,
          onSelect: onSelect,
          builder: (context, focused) => Container(
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: palette.ink.withValues(alpha: focused ? 0.22 : 0.08),
              borderRadius: BorderRadius.circular(10),
            ),
            child: ExcludeSemantics(child: child),
          ),
        ),
      ),
    );
    Widget delete(double width) => key(
      'delete',
      Icon(Icons.backspace_outlined, size: 19, color: palette.ink),
      onDelete,
      width: width,
      label: t('Delete'),
    );
    final third = all / (space ? 3 : 2);
    return SizedBox(
      width: all,
      child: Wrap(
        children: [
          for (final c in (qwerty ? _computer : _alphabet).split(''))
            if (c == '<')
              delete(cell)
            else
              key(
                c,
                TvText(c.toUpperCase(), size: 17),
                () => onType(c),
                tag: c == (qwerty ? 'q' : 'a') ? firstTag : '',
              ),
          if (space && !qwerty)
            key(
              'space',
              Icon(Icons.space_bar_rounded, size: 21, color: palette.ink),
              () => onType(' '),
              width: third,
              label: t('Space'),
            ),
          if (!qwerty) delete(third),
          key(
            'clear',
            TvText(t('Clear'), size: 14.5),
            onClear,
            width: qwerty ? 3 * cell : third,
            label: t('Clear'),
          ),
          if (space && qwerty)
            key(
              'space',
              Icon(Icons.space_bar_rounded, size: 21, color: palette.ink),
              () => onType(' '),
              width: 7 * cell,
              label: t('Space'),
            ),
          key(
            'layout',
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(Icons.keyboard_rounded, size: 19, color: palette.inkMuted),
                const SizedBox(width: 7),
                TvText(qwerty ? 'ABC' : 'QWERTY', size: 14.5),
              ],
            ),
            () => ui.setTvQwerty(!qwerty),
            width: qwerty && space ? 3 * cell : all,
            label: qwerty ? 'ABC' : 'QWERTY',
          ),
        ],
      ),
    );
  }
}
