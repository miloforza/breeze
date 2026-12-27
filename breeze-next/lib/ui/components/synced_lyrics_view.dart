import 'dart:async';
import 'package:flutter/material.dart';
import '../../src/lyrics.dart';
import '../../src/romanize.dart' show needsRomanization, romanizeLocally;
import '../i18n/i18n.dart';
import '../state/breeze_scope.dart';
import '../state/ui_controller.dart';
import '../theme/slow_clock.dart';
import '../theme/tokens.dart';
import 'quran_reader.dart';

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

  bool get _tv => widget.tvScale != null;
  double get _scale => widget.tvScale ?? 1;

  @override
  void dispose() {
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

  void _toggleSearch() => setState(() {
    _searching = !_searching;
    _query.clear();
    _lastScrolledLine = -1;
  });

  @override
  Widget build(BuildContext context) =>
      BreezeScope.of(context).currentTrack?.kind == 'quran'
      ? QuranReader(compact: widget.compact, tvScale: widget.tvScale)
      : PlaybackProgress(select: _currentLine, builder: _view);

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
      ],
    );
  }

  Widget _toolbar(BreezeUiController ui, BreezePalette palette, Lyrics lyrics) {
    final synced = lyrics.lines.isNotEmpty;
    final target = widget.compact ? 44.0 : 36.0;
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
        icon: Icon(icon, size: 18),
        tooltip: t(label),
        padding: EdgeInsets.zero,
        constraints: BoxConstraints(minWidth: target, minHeight: target),
        // Just the icon, whatever is done to it. The keyboard's place shows in
        // its colour.
        style: ButtonStyle(
          backgroundColor: const WidgetStatePropertyAll(Colors.transparent),
          overlayColor: const WidgetStatePropertyAll(Colors.transparent),
          foregroundColor: WidgetStateProperty.resolveWith(
            (s) => on || s.contains(WidgetState.focused)
                ? palette.accent
                : palette.ink,
          ),
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        ),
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
              )
            else
              const SizedBox.shrink(),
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
    final light = palette.brightness == Brightness.light;
    final dim = isResult
        ? 0.88
        : i < activeIndex
        ? (light ? 0.60 : 0.50)
        : (light ? 0.76 : 0.70);
    Widget words(LyricLine line) => isActive && line.words.isNotEmpty
        ? _TimedWords(
            ui: ui,
            lyrics: lyrics,
            line: line,
            sung: palette.ink,
            ahead: palette.ink.withValues(alpha: 0.54),
            align: align,
          )
        : Text(line.text.trim().isEmpty ? '♪' : line.text, textAlign: align);
    return InkWell(
      canRequestFocus: !_tv,
      key: ValueKey('lyric-line-$i'),
      onTap: () {
        if (isResult) _toggleSearch();
        unawaited(ui.seekTo(lyrics.seekTo(i)));
      },
      // Holding or right-clicking a line makes a card of the words to share.
      onLongPress: _tv
          ? null
          : () => ui.openSheet(BreezeSheetType.lyricCard),
      onSecondaryTap: _tv
          ? null
          : () => ui.openSheet(BreezeSheetType.lyricCard),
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
                // The reading lights up along with the words.
                isActive && line.words.isNotEmpty
                    ? Padding(
                        key: ValueKey('lyric-reading-$i'),
                        padding: const EdgeInsets.only(top: 2),
                        child: DefaultTextStyle.merge(
                          style: TextStyle(
                            fontSize: (widget.compact ? 12.5 : 13.5) * _scale,
                            fontWeight: FontWeight.w600,
                            height: 1.3,
                          ),
                          child: _TimedWords(
                            ui: ui,
                            lyrics: lyrics,
                            line: line,
                            reading: reading,
                            sung: palette.ink.withValues(alpha: 0.9),
                            ahead: palette.ink.withValues(alpha: 0.50),
                            align: align,
                          ),
                        ),
                      )
                    : _under(
                        palette,
                        reading,
                        isActive ? 0.8 : dim,
                        align: align,
                      ),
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
    );
  }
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

  /// The line in Latin letters, lit instead of the words themselves.
  final String? reading;
  const _TimedWords({
    required this.ui,
    required this.lyrics,
    required this.line,
    required this.sung,
    required this.ahead,
    required this.align,
    this.reading,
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

  /// The reading in pieces, and how lit each one is.
  Widget _readingText(String reading, int started, double part) {
    final words = widget.line.words;
    Color color(double lit) => Color.lerp(widget.ahead, widget.sung, lit)!;
    double now(int i) => i < started - 1
        ? 1
        : i == started - 1
        ? 0.5 + 0.5 * part
        : 0;
    final spans = <TextSpan>[];
    final cut = _cutByWord(reading, words);
    if (cut != null) {
      for (final (i, piece) in cut.indexed) {
        spans.add(TextSpan(text: piece, style: TextStyle(color: color(now(i)))));
      }
    } else {
      // Kanji and the like: no telling which letters belong to which word, so
      // the reading is swept at the pace of the line.
      final weights = [for (final w in words) _weight(w.text)];
      final total = weights.fold(0, (a, b) => a + b);
      var sung = 0.0;
      for (var i = 0; i < started && i < words.length; i++) {
        sung += weights[i] * (i == started - 1 ? part : 1);
      }
      final at = total == 0 ? 0.0 : sung / total;
      final letters = reading.replaceAll(_space, '').length;
      var done = 0;
      for (final m in RegExp(r'\S+\s*').allMatches(reading)) {
        final from = done / letters;
        done += m[0]!.replaceAll(_space, '').length;
        final span = done / letters - from;
        spans.add(
          TextSpan(
            text: m[0],
            style: TextStyle(color: color(((at - from) / span).clamp(0, 1))),
          ),
        );
      }
    }
    return Semantics(
      label: reading,
      child: ExcludeSemantics(
        child: RepaintBoundary(
          child: Text.rich(TextSpan(children: spans), textAlign: widget.align),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final (started, part) = _look;
    if (widget.reading case final reading?) {
      return _readingText(reading, started, part);
    }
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

final _space = RegExp(r'\s+');

/// How long a word takes to say, roughly: a kanji is about two sounds.
int _weight(String word) => word
    .replaceAll(_space, '')
    .runes
    .fold(0, (sum, c) => sum + (c >= 0x3400 && c <= 0x9FFF ? 2 : 1));

/// [reading] cut where each word ends, when every word can be read on its own
/// and together they spell it. Null otherwise.
List<String>? _cutByWord(String reading, List<LyricWord> words) {
  final each = [for (final w in words) romanizeLocally(w.text.trim())];
  if (each.contains(null)) return null;
  String bare(String s) => s.replaceAll(_space, '').toLowerCase();
  if (bare(each.join()) != bare(reading)) return null;
  final pieces = <String>[];
  var at = 0;
  for (final part in each) {
    var left = bare(part!).length;
    final from = at;
    while (at < reading.length && left > 0) {
      if (!_space.hasMatch(reading[at])) left--;
      at++;
    }
    while (at < reading.length && _space.hasMatch(reading[at])) {
      at++;
    }
    pieces.add(reading.substring(from, at));
  }
  return pieces;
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
