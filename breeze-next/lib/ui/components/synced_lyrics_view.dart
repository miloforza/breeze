import 'dart:async';
import 'dart:ui' show ImageFilter;
import 'package:flutter/material.dart';
import '../../src/lyrics.dart';
import '../../src/romanize.dart' show needsRomanization;
import '../i18n/i18n.dart';
import '../state/breeze_scope.dart';
import '../state/ui_controller.dart';
import '../theme/slow_clock.dart';
import '../theme/tokens.dart';

/// Large bold synced lyrics that follow the song, word by word where the
/// source times words. The second voice of a duet sits on the right, backing
/// vocals under their line. Lines can be tapped to jump, searched, translated,
/// romanized and shared as a card.
class SyncedLyricsView extends StatefulWidget {
  final bool compact;

  /// For a TV: this many times larger, just the words, and nothing that takes
  /// the focus of the remote. The TV player has its own buttons for the rest.
  final double? tvScale;

  const SyncedLyricsView({super.key, this.compact = false, this.tvScale});

  @override
  State<SyncedLyricsView> createState() => _SyncedLyricsViewState();
}

class _SyncedLyricsViewState extends State<SyncedLyricsView> {
  final Map<int, GlobalKey> _lineKeys = {};
  final _query = TextEditingController();
  int _lastScrolledLine = -1;
  bool _searching = false;
  Lyrics? _shown;

  /// The listener is scrolling to read, so no line is blurred for a while.
  bool _browsing = false;
  Timer? _settle;

  bool get _tv => widget.tvScale != null;
  double get _scale => widget.tvScale ?? 1;

  @override
  void dispose() {
    _settle?.cancel();
    _query.dispose();
    super.dispose();
  }

  void _maybeAutoScroll(int activeIndex) {
    if (activeIndex < 0 || activeIndex == _lastScrolledLine) return;
    _lastScrolledLine = activeIndex;
    _show(activeIndex);
  }

  void _show(int index) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final ctx = _lineKeys[index]?.currentContext;
      if (ctx == null) return;
      unawaited(
        Scrollable.ensureVisible(
          ctx,
          duration: BreezeTokens.motion(
            context,
            const Duration(milliseconds: 420),
          ),
          curve: Curves.easeOutCubic,
          alignment: _tv ? 0.42 : 0.30,
        ),
      );
    });
  }

  bool _onUserScroll(UserScrollNotification notice) {
    _settle?.cancel();
    _settle = Timer(const Duration(seconds: 3), _follow);
    if (!_browsing) setState(() => _browsing = true);
    return false;
  }

  /// Back to the line being sung.
  void _follow() {
    _settle?.cancel();
    if (!mounted || !_browsing) return;
    setState(() {
      _browsing = false;
      _lastScrolledLine = -1;
    });
  }

  /// How soft line [i] looks: more the further it is from the one being sung.
  /// A TV is left sharp, as its boxes are slow at blurring.
  double _blur(int i, int activeIndex) {
    final away = (i - activeIndex).abs();
    // Lines far off the screen are not worth the work.
    if (_tv || _browsing || away == 0 || away > 12) return 0;
    if (MediaQuery.highContrastOf(context)) return 0;
    return (0.4 + away * 0.9).clamp(0.0, 4.0);
  }

  void _toggleSearch() => setState(() {
    _searching = !_searching;
    _query.clear();
    _lastScrolledLine = -1;
  });

  @override
  Widget build(BuildContext context) =>
      PlaybackProgress(select: _currentLine, builder: _view);

  Widget _view(BuildContext context, BreezeUiController ui) {
    final palette = ui.palette;
    final lyrics = ui.lyrics;
    if (!identical(lyrics, _shown)) {
      // Another song, or the same words at another time.
      if (lyrics?.lines != _shown?.lines) {
        _searching = false;
        _query.clear();
        _lineKeys.clear();
      }
      _shown = lyrics;
      _lastScrolledLine = -1;
    }

    if (lyrics == null || (lyrics.lines.isEmpty && lyrics.plain.isEmpty)) {
      return Center(
        key: const ValueKey('lyrics-empty'),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.lyrics_outlined, size: 32 * _scale, color: palette.inkMuted),
            const SizedBox(height: 8),
            Text(
              lyrics?.instrumental == true
                  ? t('Instrumental track')
                  : t('No synced lyrics loaded yet'),
              style: TextStyle(
                color: palette.ink,
                fontSize: _tv ? 20 : 14,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 4),
            if (!_tv) Text(
              t('Tap a line to jump when synced lyrics are available.'),
              textAlign: TextAlign.center,
              style: TextStyle(color: palette.inkMuted, fontSize: 12),
            ),
          ],
        ),
      );
    }

    final synced = lyrics.lines.isNotEmpty;
    final activeIndex = synced ? lyrics.active(ui.playback.position) : -1;
    final found = _searching && _query.text.trim().isNotEmpty
        ? lyrics.search(_query.text)
        : null;
    if (found == null) _maybeAutoScroll(activeIndex);

    return Column(
      key: const ValueKey('synced-lyrics-view'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (!_tv) _toolbar(ui, palette, lyrics),
        if (_searching) _searchField(palette, found),
        if (ui.lyricExtrasFailed || ui.lyricExtrasBusy)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
            child: Text(
              ui.lyricExtrasBusy
                  ? t('Translating…')
                  : t('Translation is not available right now.'),
              key: const ValueKey('lyrics-extras-status'),
              style: TextStyle(color: palette.inkMuted, fontSize: 12),
            ),
          ),
        Expanded(
          child: ShaderMask(
            shaderCallback: (bounds) => const LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [
                Colors.transparent,
                Colors.white,
                Colors.white,
                Colors.transparent,
              ],
              stops: [0.0, 0.10, 0.88, 1.0],
            ).createShader(bounds),
            blendMode: BlendMode.dstIn,
            // All lines are laid out, so any of them can be scrolled to.
            child: NotificationListener<UserScrollNotification>(
              onNotification: _onUserScroll,
              child: SingleChildScrollView(
              key: ValueKey(found == null ? 'lyrics-lines' : 'lyrics-found'),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final i
                      in found ?? List.generate(lyrics.text.length, (i) => i))
                    synced
                        ? _line(ui, lyrics, i, activeIndex, found != null)
                        : _plainLine(ui, lyrics.text[i], i),
                ],
              ),
            ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _toolbar(BreezeUiController ui, BreezePalette palette, Lyrics lyrics) {
    final synced = lyrics.lines.isNotEmpty;
    Widget tool(
      String id,
      IconData icon,
      String label,
      VoidCallback onTap, {
      bool on = false,
    }) => Semantics(
      toggled: on,
      child: IconButton(
        key: ValueKey('lyrics-$id'),
        onPressed: onTap,
        icon: Icon(icon, size: 18, color: on ? palette.accent : palette.ink),
        tooltip: t(label),
        padding: EdgeInsets.zero,
        constraints: const BoxConstraints(minWidth: 34, minHeight: 32),
      ),
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 4, 8, 6),
      child: SizedBox(
        width: double.infinity,
        child: Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 8,
          runSpacing: 2,
          children: [
            Text(
              synced ? t('Synced Lyrics') : t('Lyrics'),
              style: TextStyle(
                color: palette.inkMuted,
                fontSize: 12,
                fontWeight: FontWeight.w600,
              ),
            ),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                tool(
                  'search',
                  Icons.search_rounded,
                  'Search in lyrics',
                  _toggleSearch,
                  on: _searching,
                ),
                if (needsRomanization(lyrics.text) ||
                    lyrics.lines.any((l) => l.romanization.isNotEmpty))
                  tool(
                    'romanize',
                    Icons.abc_rounded,
                    'Show romanization',
                    () => ui.setRomanizeLyrics(!ui.romanizeLyrics),
                    on: ui.romanizeLyrics,
                  ),
                tool(
                  'translate',
                  Icons.translate_rounded,
                  'Show translation',
                  () => ui.setTranslateLyrics(!ui.translateLyrics),
                  on: ui.translateLyrics,
                ),
                tool(
                  'share',
                  Icons.ios_share_rounded,
                  'Share lyrics',
                  () => ui.openSheet(BreezeSheetType.lyricCard),
                ),
              ],
            ),
            if (synced)
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _DelayButton(
                    key: const ValueKey('lyrics-delay-minus'),
                    label: '-0.5s',
                    palette: palette,
                    onTap: () => ui.adjustLyricsDelay(-0.5),
                  ),
                  const SizedBox(width: 6),
                  Text(
                    '${ui.lyricsDelaySec >= 0 ? '+' : ''}${ui.lyricsDelaySec.toStringAsFixed(1)}s',
                    key: const ValueKey('lyrics-delay-readout'),
                    style: TextStyle(
                      color: palette.inkMuted,
                      fontSize: 12,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                  const SizedBox(width: 6),
                  _DelayButton(
                    key: const ValueKey('lyrics-delay-plus'),
                    label: '+0.5s',
                    palette: palette,
                    onTap: () => ui.adjustLyricsDelay(0.5),
                  ),
                ],
              ),
          ],
        ),
      ),
    );
  }

  Widget _searchField(BreezePalette palette, List<int>? found) => Padding(
    padding: const EdgeInsets.fromLTRB(12, 0, 12, 6),
    child: TextField(
      key: const ValueKey('lyrics-search-field'),
      controller: _query,
      autofocus: true,
      onChanged: (_) => setState(() {}),
      style: TextStyle(color: palette.ink, fontSize: 14),
      decoration: InputDecoration(
        isDense: true,
        hintText: t('Search in lyrics'),
        hintStyle: TextStyle(color: palette.inkMuted),
        suffixText: found == null
            ? null
            : found.isEmpty
            ? t('No matches')
            : '${found.length}',
        suffixStyle: TextStyle(color: palette.inkMuted, fontSize: 12),
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
      ),
    ),
  );

  Widget _plainLine(BreezeUiController ui, String text, int i) {
    final palette = ui.palette;
    final (reading, meaning) = _extras(ui, i, null);
    return Padding(
      key: ValueKey('lyric-plain-$i'),
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            text,
            style: TextStyle(
              color: palette.ink.withValues(alpha: 0.88),
              fontSize: 16 * _scale,
              fontWeight: FontWeight.w600,
              height: 1.3,
            ),
          ),
          if (reading.isNotEmpty) _under(palette, reading, 0.7),
          if (meaning.isNotEmpty) _under(palette, meaning, 0.6),
        ],
      ),
    );
  }

  /// Romanization and translation of line [i], unless they say the same.
  (String, String) _extras(BreezeUiController ui, int i, LyricLine? line) {
    final extra = ui.lyricExtras;
    final text = line?.text ?? ui.lyrics!.text[i];
    String at(List<String>? list) {
      final s = (list != null && i < list.length ? list[i] : '').trim();
      return s.toLowerCase() == text.trim().toLowerCase() ? '' : s;
    }

    return (
      ui.romanizeLyrics ? at(extra?.romanizations) : '',
      ui.translateLyrics ? at(extra?.translations) : '',
    );
  }

  Widget _under(
    BreezePalette palette,
    String text,
    double alpha, {
    TextAlign align = TextAlign.start,
  }) => Padding(
    padding: const EdgeInsets.only(top: 2),
    child: Text(
      text,
      textAlign: align,
      style: TextStyle(
        color: palette.ink.withValues(alpha: alpha),
        fontSize: (widget.compact ? 12.5 : 13.5) * _scale,
        fontWeight: FontWeight.w500,
        height: 1.3,
      ),
    ),
  );

  Widget _line(
    BreezeUiController ui,
    Lyrics lyrics,
    int i,
    int activeIndex,
    bool isResult,
  ) {
    final palette = ui.palette;
    final reduced = BreezeTokens.isReducedMotion(context);
    final line = lyrics.lines[i];
    final isActive = i == activeIndex;
    final side = line.duet ? Alignment.centerRight : Alignment.centerLeft;
    final align = line.duet ? TextAlign.right : TextAlign.left;
    final (reading, meaning) = _extras(ui, i, line);
    final dim = isResult
        ? 0.88
        : i < activeIndex
        ? 0.38
        : 0.56;
    Widget words(LyricLine line) => isActive && line.words.isNotEmpty
        ? _TimedWords(
            ui: ui,
            lyrics: lyrics,
            line: line,
            sung: palette.ink,
            ahead: palette.ink.withValues(alpha: 0.42),
            align: align,
          )
        : Text(line.text.trim().isEmpty ? '♪' : line.text, textAlign: align);
    return InkWell(
      canRequestFocus: !_tv,
      key: ValueKey('lyric-line-$i'),
      onTap: () {
        if (isResult) _toggleSearch();
        _follow();
        unawaited(ui.seekTo(lyrics.seekTo(i)));
      },
      borderRadius: BorderRadius.circular(10),
      child: Padding(
        key: _lineKeys.putIfAbsent(i, GlobalKey.new),
        // A duet line leaves its own side free, so the voices stay apart.
        padding: EdgeInsets.fromLTRB(
          line.duet ? 34 * _scale : 6,
          8 * _scale,
          line.duet ? 6 : 14 * _scale,
          8 * _scale,
        ),
        child: AnimatedScale(
          duration: BreezeTokens.motion(
            context,
            const Duration(milliseconds: 260),
          ),
          curve: Curves.easeOutCubic,
          alignment: side,
          // On a TV the letters keep one size and only the picture grows, so
          // a change of line does not lay the words out again and again.
          scale: _tv
              ? (isActive || reduced ? 1.0 : 0.9)
              : (!reduced && isActive)
              ? 1.03
              : 1.0,
          child: _Soft(
            blur: isResult ? 0 : _blur(i, activeIndex),
            child: Column(
            crossAxisAlignment: line.duet
                ? CrossAxisAlignment.end
                : CrossAxisAlignment.start,
            children: [
              AnimatedDefaultTextStyle(
                duration: BreezeTokens.motion(
                  context,
                  const Duration(milliseconds: 240),
                ),
                curve: Curves.easeOutCubic,
                style: TextStyle(
                  color: isActive
                      ? palette.ink
                      : palette.ink.withValues(alpha: dim),
                  fontSize: _tv
                      ? 21 * _scale
                      : isActive
                      ? (widget.compact ? 19 : 21)
                      : (widget.compact ? 16 : 18),
                  fontWeight: isActive ? FontWeight.w800 : FontWeight.w600,
                  height: 1.28,
                  letterSpacing: -0.3,
                ),
                child: words(line),
              ),
              if (line.backing case final backing?)
                Padding(
                  key: ValueKey('lyric-backing-$i'),
                  padding: const EdgeInsets.only(top: 3),
                  child: DefaultTextStyle.merge(
                    style: TextStyle(
                      color: palette.ink.withValues(
                        alpha: isActive ? 0.8 : dim * 0.85,
                      ),
                      fontSize: (widget.compact ? 13.5 : 15) * _scale,
                      fontWeight: FontWeight.w600,
                      height: 1.28,
                    ),
                    child: words(backing),
                  ),
                ),
              if (reading.isNotEmpty)
                _under(palette, reading, isActive ? 0.8 : dim, align: align),
              if (meaning.isNotEmpty)
                _under(
                  palette,
                  meaning,
                  isActive ? 0.7 : dim * 0.9,
                  align: align,
                ),
            ],
          ),
          ),
        ),
      ),
    );
  }
}

/// [child] blurred by [blur], easing from one strength to the next.
class _Soft extends StatelessWidget {
  final double blur;
  final Widget child;
  const _Soft({required this.blur, required this.child});

  @override
  Widget build(BuildContext context) => TweenAnimationBuilder<double>(
    tween: Tween(end: blur),
    duration: BreezeTokens.motion(context, const Duration(milliseconds: 320)),
    curve: Curves.easeOutCubic,
    child: child,
    builder: (_, value, child) => ImageFiltered(
      enabled: value > 0.05,
      imageFilter: ImageFilter.blur(
        sigmaX: value,
        sigmaY: value,
        tileMode: TileMode.decal,
      ),
      child: child,
    ),
  );
}

Object? _currentLine(BreezeUiController ui) =>
    ui.lyrics?.active(ui.playback.position);

/// A line whose words light up as they are sung. The player reports its
/// position only a few times a second, so the time in between is counted here.
class _TimedWords extends StatefulWidget {
  final BreezeUiController ui;
  final Lyrics lyrics;
  final LyricLine line;
  final Color sung, ahead;
  final TextAlign align;
  const _TimedWords({
    required this.ui,
    required this.lyrics,
    required this.line,
    required this.sung,
    required this.ahead,
    required this.align,
  });

  @override
  State<_TimedWords> createState() => _TimedWordsState();
}

class _TimedWordsState extends State<_TimedWords> {
  final _since = Stopwatch();
  int _heard = 0;
  late (int, double) _look;
  bool _moving = false;

  /// Ahead by the time a colour takes to be seen: a beat of the clock, a frame
  /// and the start of the word's own fade.
  static const _lead = 120;

  int get _now => _heard + _lead + (_moving ? _since.elapsedMilliseconds : 0);

  /// The player has told where it is.
  void _sync() {
    _heard = widget.lyrics.clock(widget.ui.playback.position);
    _since.reset();
    _run();
  }

  @override
  void initState() {
    super.initState();
    _since.start();
    widget.ui.progress.addListener(_sync);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _sync();
    _look = _see();
  }

  @override
  void didUpdateWidget(_TimedWords old) {
    super.didUpdateWidget(old);
    if (old.ui != widget.ui) {
      old.ui.progress.removeListener(_sync);
      widget.ui.progress.addListener(_sync);
    }
    _sync();
    _look = _see();
  }

  /// Nothing moves once the line is over, or with reduced motion.
  void _run() => _move(
    widget.ui.isPlaying &&
        _heard < widget.line.words.last.endMs &&
        TickerMode.valuesOf(context).enabled &&
        !BreezeTokens.isReducedMotion(context),
  );

  void _move(bool on) {
    if (on == _moving) return;
    _moving = on;
    on
        ? SlowClock.instance.addListener(_beat)
        : SlowClock.instance.removeListener(_beat);
  }

  /// A word lights up in a few steps.
  (int, double) _see() {
    final (started, part) = widget.line.progress(_now);
    return (started, (part * 12).roundToDouble() / 12);
  }

  void _beat() {
    final look = _see();
    if (look != _look) setState(() => _look = look);
  }

  @override
  void dispose() {
    widget.ui.progress.removeListener(_sync);
    _move(false);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final (started, part) = _look;
    // Only the colours change, which a screen reader need not hear about.
    return Semantics(
      label: widget.line.text,
      child: ExcludeSemantics(
        child: RepaintBoundary(
          child: Text.rich(
      TextSpan(
        children: [
          for (final (i, w) in widget.line.words.indexed)
            TextSpan(
              text: w.text,
              style: TextStyle(
                color: i < started - 1
                    ? widget.sung
                    : i == started - 1
                    ? Color.lerp(widget.ahead, widget.sung, 0.5 + 0.5 * part)
                    : widget.ahead,
              ),
            ),
        ],
      ),
      textAlign: widget.align,
    ),
        ),
      ),
    );
  }
}

/// The line being sung now, under the title on Now Playing. Takes no room when
/// there are no synced lyrics or the option is off.
class LyricPeek extends StatelessWidget {
  const LyricPeek({super.key});

  @override
  Widget build(BuildContext context) =>
      PlaybackProgress(select: _currentLine, builder: _line);

  Widget _line(BuildContext context, BreezeUiController ui) {
    final lyrics = ui.lyrics;
    if (!ui.lyricPeek || lyrics == null || lyrics.lines.isEmpty) {
      return const SizedBox.shrink();
    }
    final i = lyrics.active(ui.playback.position);
    final line = i < 0 ? '' : lyrics.lines[i].text.trim();
    return SizedBox(
      key: const ValueKey('lyric-peek'),
      height: 22,
      width: double.infinity,
      child: AnimatedSwitcher(
        duration: BreezeTokens.motion(
          context,
          const Duration(milliseconds: 320),
        ),
        layoutBuilder: (child, others) => Stack(
          alignment: Alignment.bottomLeft,
          children: [...others, ?child],
        ),
        child: Text(
          line,
          key: ValueKey('$i'),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            color: ui.palette.ink.withValues(alpha: 0.78),
            fontSize: 13,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
    );
  }
}

class _DelayButton extends StatelessWidget {
  final String label;
  final BreezePalette palette;
  final VoidCallback onTap;

  const _DelayButton({
    super.key,
    required this.label,
    required this.palette,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(999),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        decoration: BoxDecoration(
          color: palette.ink.withValues(alpha: 0.10),
          borderRadius: BorderRadius.circular(999),
        ),
        child: Text(
          label,
          style: TextStyle(
            color: palette.ink,
            fontSize: 12,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
    );
  }
}
