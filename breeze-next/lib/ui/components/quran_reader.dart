import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart'
    show RenderAbstractViewport, RenderParagraph, ScrollDirection;
import '../../src/models.dart';
import '../../src/quran.dart';
import '../../src/quran_text.dart';
import '../i18n/i18n.dart';
import '../state/breeze_scope.dart';
import '../state/ui_controller.dart';
import '../theme/slow_clock.dart';
import '../theme/tokens.dart';

/// The surah being recited, to read along: the Arabic, a romanized line and a
/// published translation. A recitation from mp3quran.net lights up word by
/// word and can be tapped to jump. For any other, the whole surah is there to
/// scroll through by hand.
class QuranReader extends StatefulWidget {
  final bool compact;

  /// For a TV: this many times larger, and nothing that takes the focus.
  final double? tvScale;
  const QuranReader({super.key, this.compact = false, this.tvScale});

  @override
  State<QuranReader> createState() => QuranReaderState();
}

class QuranReaderState extends State<QuranReader> {
  StreamSubscription<QuranPage>? _loading;
  QuranPage? _page;
  String _asked = '';
  bool _failed = false, _picking = false;

  /// Follows the reciter until the listener scrolls away.
  bool _following = true;
  int _shown = -1;

  /// The list starts at this verse; starting it anew reaches any verse of a
  /// long surah at once, without laying out the ones before it.
  int _anchor = 0;
  GlobalKey<_VersesState> _list = GlobalKey();

  bool get _tv => widget.tvScale != null;

  /// Whether the verses are timed, so the page moves by itself.
  bool get timed => _page?.times != null;

  /// Scrolls by [part] of what is visible. False when there is nothing to.
  bool scrollBy(double part) => _list.currentState?.scrollBy(part) ?? false;

  @override
  void dispose() {
    unawaited(_loading?.cancel());
    super.dispose();
  }

  void _load(BreezeUiController ui, Track track, Surah surah) {
    final client = ui.quran, code = track.recitation?.code;
    final ask = '${track.id} ${surah.number} $currentLanguage';
    if (ask == _asked || client == null) return;
    _asked = ask;
    unawaited(_loading?.cancel());
    _page = null;
    _failed = false;
    _following = true;
    _picking = false;
    _restart(0);
    _loading = client
        .open(surah, currentLanguage, code: code)
        .listen(
          (page) {
            if (mounted) setState(() => _page = page);
          },
          onError: (Object _) {
            if (mounted) setState(() => _failed = true);
          },
        );
  }

  void _restart(int row) {
    _anchor = row;
    _shown = -1;
    _list = GlobalKey();
  }

  int _row(QuranPage page, int verse) =>
      page.verses.indexWhere((v) => v.number == verse);

  void _follow(QuranPage page, int verse) {
    if (!_following || verse < 0 || verse == _shown) return;
    final row = _row(page, verse);
    if (row < 0) return;
    _shown = verse;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_following || _list.currentState == null) return;
      if (_list.currentState!.show(row)) return;
      setState(() {
        _restart(row);
        _shown = verse;
      });
    });
  }

  void _jump(BreezeUiController ui, RecitationTimes times, int verse) {
    final at = times.startOf(verse);
    if (at == null) return;
    setState(() {
      _following = true;
      _shown = verse;
    });
    _list.currentState?.show(_row(_page!, verse));
    unawaited(ui.seekTo(Duration(milliseconds: at)));
  }

  @override
  Widget build(BuildContext context) {
    final ui = BreezeScope.of(context), track = ui.currentTrack;
    if (track == null) return const SizedBox.shrink();
    final surah = ui.surahOf(track);
    if (surah == null || _picking) return _picker(ui, track, surah);
    _load(ui, track, surah);
    final page = _page;
    if (page == null || page.verses.isEmpty) {
      return Center(
        key: const ValueKey('quran-loading'),
        child: _failed || page != null || ui.quran == null
            ? Text(
                t('Could not load this page.'),
                style: TextStyle(color: ui.palette.inkMuted),
              )
            : const CircularProgressIndicator(),
      );
    }
    final times = page.times;
    return Column(
      key: const ValueKey('quran-reader'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!_tv) _toolbar(ui, track, surah),
        if (page.complete) ?_missing(ui, page),
        Expanded(
          child: Stack(
            children: [
              Positioned.fill(
                child: times == null
                    ? _verses(ui, page, -1)
                    : _VerseClock(
                        times: times,
                        builder: (context, verse) {
                          _follow(page, verse);
                          return _verses(ui, page, verse);
                        },
                      ),
              ),
              if (times != null && !_following && !_tv)
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 12,
                  child: Center(child: _back(ui)),
                ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _verses(BreezeUiController ui, QuranPage page, int active) =>
      ShaderMask(
        shaderCallback: (bounds) => const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            Colors.transparent,
            Colors.white,
            Colors.white,
            Colors.transparent,
          ],
          stops: [0.0, 0.05, 0.92, 1.0],
        ).createShader(bounds),
        blendMode: BlendMode.dstIn,
        child: NotificationListener<UserScrollNotification>(
          onNotification: (n) {
            // Only a hand on the list says so, not the page moving by itself.
            if (n.direction != ScrollDirection.idle && _following && timed) {
              setState(() => _following = false);
            }
            return false;
          },
          child: _Verses(
            key: _list,
            ui: ui,
            page: page,
            active: active,
            anchor: _anchor,
            compact: widget.compact,
            following: _following,
            tvScale: widget.tvScale,
            onTap: page.times == null || _tv
                ? null
                : (verse) => _jump(ui, page.times!, verse),
          ),
        ),
      );

  Widget _back(BreezeUiController ui) => Material(
    color: ui.palette.accent,
    borderRadius: BorderRadius.circular(999),
    child: InkWell(
      key: const ValueKey('quran-follow'),
      borderRadius: BorderRadius.circular(999),
      onTap: () => setState(() {
        _following = true;
        _shown = -1;
      }),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        child: Text(
          t('Back to the current verse'),
          style: TextStyle(
            color: ui.palette.accentInk,
            fontSize: 12.5,
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
    ),
  );

  /// Says what could not be had, rather than putting something else there.
  Widget? _missing(BreezeUiController ui, QuranPage page) {
    final code = ui.currentTrack?.recitation;
    final text = code != null && page.times == null
        ? t('The verse times could not be loaded. You can still read along.')
        : ui.quranRomanized && page.readings.isEmpty ||
              ui.quranTranslated && page.translation == null
        ? t('Part of the text could not be loaded. Check your connection.')
        : null;
    if (text == null) return null;
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 0, 14, 6),
      child: Row(
        children: [
          Expanded(
            child: Text(
              text,
              key: const ValueKey('quran-missing'),
              style: TextStyle(
                color: ui.palette.inkMuted,
                fontSize: _tv ? 15 : 12,
              ),
            ),
          ),
          if (!_tv)
            TextButton(
              key: const ValueKey('quran-retry'),
              onPressed: () => setState(() => _asked = ''),
              child: Text(t('Try again')),
            ),
        ],
      ),
    );
  }

  Widget _toolbar(BreezeUiController ui, Track track, Surah surah) {
    final palette = ui.palette;
    final name = Text(
      '${surah.number}. ${surah.name}',
      overflow: TextOverflow.ellipsis,
      style: TextStyle(
        color: palette.ink,
        fontSize: 13,
        fontWeight: FontWeight.w700,
      ),
    );
    Widget toggle(
      String id,
      Widget Function(Color color) icon,
      String label,
      bool on,
      ValueChanged<bool> set,
    ) => Semantics(
      toggled: on,
      child: IconButton(
        key: ValueKey('quran-$id'),
        onPressed: () => set(!on),
        icon: icon(
          // Not the accent: under a grey cover it looks like off.
          palette.ink.withValues(alpha: on ? 1 : 0.35),
        ),
        tooltip: t(label),
        padding: EdgeInsets.zero,
        constraints: const BoxConstraints(minWidth: 38, minHeight: 34),
      ),
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 4, 8, 6),
      child: Row(
        children: [
          Expanded(
            child: track.recitation != null
                ? name
                : Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: InkWell(
                      key: const ValueKey('quran-surah'),
                      onTap: () => setState(() => _picking = true),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Flexible(child: name),
                          Icon(
                            Icons.expand_more_rounded,
                            size: 18,
                            color: palette.inkMuted,
                          ),
                        ],
                      ),
                    ),
                  ),
          ),
          toggle(
            'arabic',
            // The first letter of the word "Arabic" in Arabic.
            (color) => Text(
              'ع',
              style: TextStyle(
                color: color,
                fontSize: 19,
                height: 1,
                fontWeight: FontWeight.w700,
              ),
            ),
            'Show Arabic',
            ui.quranArabic,
            ui.setQuranArabic,
          ),
          toggle(
            'romanized',
            (color) => Icon(Icons.abc_rounded, size: 26, color: color),
            'Show romanization',
            ui.quranRomanized,
            ui.setQuranRomanized,
          ),
          // Only a choice while both lines are there to be followed.
          if (timed && ui.quranArabic && ui.quranRomanized)
            toggle(
              'follow-romanized',
              (color) => Icon(
                Icons.vertical_align_center_rounded,
                size: 19,
                color: color,
              ),
              'Follow the romanized line',
              ui.quranFollowRomanized,
              ui.setQuranFollowRomanized,
            ),
          toggle(
            'translation',
            (color) => Icon(Icons.translate_rounded, size: 18, color: color),
            'Show translation',
            ui.quranTranslated,
            ui.setQuranTranslated,
          ),
        ],
      ),
    );
  }

  /// A video does not say which surah it is, so the listener can.
  Widget _picker(BreezeUiController ui, Track track, Surah? now) {
    final palette = ui.palette;
    return Column(
      key: const ValueKey('quran-picker'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 8, 14, 8),
          child: Text(
            // A TV has no room to choose here.
            _tv
                ? t('Start this from the Quran page to read along.')
                : t('Which surah is this?'),
            style: TextStyle(
              color: palette.ink,
              fontSize: _tv ? 22 : 16,
              fontWeight: FontWeight.w800,
            ),
          ),
        ),
        if (!_tv)
          Expanded(
            child: Material(
              type: MaterialType.transparency,
              child: ListView.builder(
                itemCount: surahs.length,
                itemExtent: 46,
                itemBuilder: (context, i) => ListTile(
                  key: ValueKey('quran-pick-${surahs[i].number}'),
                  dense: true,
                  selected: surahs[i] == now,
                  selectedColor: palette.accent,
                  title: Text(
                    '${surahs[i].number}. ${surahs[i].name}',
                    style: TextStyle(
                      color: surahs[i] == now ? palette.accent : palette.ink,
                    ),
                  ),
                  trailing: Text(
                    surahs[i].arabic,
                    style: TextStyle(color: palette.inkMuted, fontSize: 15),
                  ),
                  onTap: () {
                    _picking = false;
                    ui.setSurahOf([track], surahs[i], picked: true);
                  },
                ),
              ),
            ),
          ),
      ],
    );
  }
}

/// Rebuilds when another verse is being recited.
class _VerseClock extends StatelessWidget {
  final RecitationTimes times;
  final Widget Function(BuildContext context, int verse) builder;
  const _VerseClock({required this.times, required this.builder});

  @override
  Widget build(BuildContext context) {
    int now(BreezeUiController ui) =>
        times.verseAt(ui.playback.position.inMilliseconds + _lead);
    return PlaybackProgress(
      select: now,
      builder: (context, ui) => builder(context, now(ui)),
    );
  }
}

/// Ahead by the time a colour takes to be seen, as in the lyrics.
const _lead = 120;

class _Verses extends StatefulWidget {
  final BreezeUiController ui;
  final QuranPage page;
  final int active, anchor;
  final bool compact, following;
  final double? tvScale;
  final ValueChanged<int>? onTap;
  const _Verses({
    super.key,
    required this.ui,
    required this.page,
    required this.active,
    required this.anchor,
    required this.compact,
    required this.following,
    required this.tvScale,
    required this.onTap,
  });

  @override
  State<_Verses> createState() => _VersesState();
}

class _VersesState extends State<_Verses> {
  final _scroll = ScrollController();
  final _rows = <int, GlobalKey>{};
  final _from = GlobalKey();
  final _notes = <int>{};

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  /// Brings [row] into view. False when it is too far away to be laid out.
  bool show(int row) {
    final place = _rows[row]?.currentContext;
    if (place == null || !place.mounted || !_scroll.hasClients) return false;
    if (place.findRenderObject() case final RenderBox box) {
      if (_top(box, 0) case final top?) _bring(top);
    }
    return true;
  }

  /// Keeps the word being heard in view: some verses are longer than the
  /// screen. [from] and [to] are its letters in [line].
  void _keep(RenderParagraph line, int from, int to) {
    if (!widget.following || !_scroll.hasClients) return;
    final at = _scroll.position;
    if (at.isScrollingNotifier.value) return;
    final box = line
        .getBoxesForSelection(TextSelection(baseOffset: from, extentOffset: to))
        .firstOrNull
        ?.toRect();
    final top = box == null ? null : _top(line, box.top);
    if (top == null) return;
    if (top >= 0 && top + box!.height <= at.viewportDimension * 0.86) return;
    _bring(top);
  }

  /// Where [y] of [box] is, seen from the top of the list.
  double? _top(RenderBox box, double y) {
    final view = RenderAbstractViewport.maybeOf(box);
    return view == null
        ? null
        : box.localToGlobal(Offset(0, y), ancestor: view).dy;
  }

  /// Scrolls what is at [top] to where it is read best.
  void _bring(double top) {
    final at = _scroll.position;
    unawaited(
      at.animateTo(
        (at.pixels + top - at.viewportDimension * 0.22).clamp(
          at.minScrollExtent,
          at.maxScrollExtent,
        ),
        duration: BreezeTokens.motion(
          context,
          const Duration(milliseconds: 420),
        ),
        curve: Curves.easeOutCubic,
      ),
    );
  }

  bool scrollBy(double part) {
    if (!_scroll.hasClients) return false;
    final at = _scroll.position;
    final to = (at.pixels + at.viewportDimension * part).clamp(
      at.minScrollExtent,
      at.maxScrollExtent,
    );
    if ((to - at.pixels).abs() < 1) return false;
    unawaited(
      at.animateTo(
        to,
        duration: BreezeTokens.motion(
          context,
          const Duration(milliseconds: 260),
        ),
        curve: Curves.easeOutCubic,
      ),
    );
    return true;
  }

  Widget _row(int i) {
    final verse = widget.page.verses[i], times = widget.page.times;
    final tap = widget.onTap;
    return KeyedSubtree(
      key: _rows.putIfAbsent(i, GlobalKey.new),
      child: _Verse(
        key: ValueKey('quran-verse-${verse.number}'),
        ui: widget.ui,
        page: widget.page,
        verse: verse,
        active: verse.number == widget.active,
        onWord: _keep,
        compact: widget.compact,
        tvScale: widget.tvScale,
        notesOpen: _notes.contains(verse.number),
        onNotes: () => setState(
          () => _notes.remove(verse.number) || _notes.add(verse.number),
        ),
        onTap: tap == null || times?.startOf(verse.number) == null
            ? null
            : () => tap(verse.number),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final count = widget.page.verses.length;
    final from = widget.anchor.clamp(0, count - 1);
    return Material(
      type: MaterialType.transparency,
      child: CustomScrollView(
        key: const ValueKey('quran-verses'),
        controller: _scroll,
        center: _from,
        anchor: from == 0 ? 0 : 0.22,
        slivers: [
          SliverList.builder(
            itemCount: from,
            itemBuilder: (context, i) => _row(from - 1 - i),
          ),
          SliverPadding(
            key: _from,
            padding: EdgeInsets.only(top: from == 0 ? 14 : 0),
            sliver: SliverList.builder(
              itemCount: count - from,
              itemBuilder: (context, i) => _row(from + i),
            ),
          ),
          SliverToBoxAdapter(child: _credits()),
        ],
      ),
    );
  }

  /// Everyone whose work is on this page.
  Widget _credits() {
    final ui = widget.ui, page = widget.page, tv = widget.tvScale != null;
    final meaning = ui.quranTranslated ? page.translation : null;
    final style = TextStyle(
      color: ui.palette.inkMuted,
      fontSize: tv ? 14 : 11.5,
      height: 1.45,
    );
    Widget line(String id, String text, String url) => InkWell(
      key: ValueKey('quran-credit-$id'),
      canRequestFocus: !tv,
      onTap: tv ? null : () => unawaited(ui.openLink(url)),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 3),
        child: Text(text, style: style),
      ),
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 22, 14, 72),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          line(
            'text',
            ui.quranRomanized && page.readings.isNotEmpty
                ? t('Arabic text and romanization: Tanzil Project, tanzil.net')
                : t('Arabic text: Tanzil Project, tanzil.net'),
            quranTextPage,
          ),
          if (meaning != null)
            line(
              'translation',
              t('Translation: {name}, from QuranEnc.com{version}', {
                'name': meaning.by,
                'version': meaning.version.isEmpty
                    ? ''
                    : ' (${meaning.version})',
              }),
              quranTranslationPage,
            ),
          if (page.times != null)
            line(
              'times',
              t(
                'Recitation and timing: mp3quran.net. The timing is made automatically and can be wrong.',
              ),
              quranAudioPage,
            ),
        ],
      ),
    );
  }
}

final _note = RegExp(r'\[(\d+)\]');

class _Verse extends StatelessWidget {
  final BreezeUiController ui;
  final QuranPage page;
  final QuranVerse verse;
  final bool active, compact, notesOpen;
  final double? tvScale;
  final VoidCallback onNotes;
  final VoidCallback? onTap;
  final void Function(RenderParagraph line, int from, int to) onWord;
  const _Verse({
    super.key,
    required this.ui,
    required this.page,
    required this.verse,
    required this.active,
    required this.compact,
    required this.tvScale,
    required this.notesOpen,
    required this.onNotes,
    required this.onTap,
    required this.onWord,
  });

  @override
  Widget build(BuildContext context) {
    final palette = ui.palette, scale = tvScale ?? 1.0;
    final reading = ui.quranRomanized ? page.reading(verse.number) : '';
    final meaning = ui.quranTranslated
        ? page.meaning(verse.number)
        : (text: '', notes: '');
    // A verse is never left empty, whatever is off or could not be had.
    final arabic = ui.quranArabic || reading.isEmpty && meaning.text.isEmpty;
    // Without times no verse is the current one, so all are equally clear.
    final strength = page.times == null || active ? 1.0 : 0.5;
    Color ink(double alpha) => palette.ink.withValues(alpha: alpha * strength);
    final small = (compact ? 14.0 : 15.0) * scale;
    final opening = verse.number == 0;
    final words = readingWords(reading);
    final pairs = pairWords(verse.words, words);
    // The page follows one line: the Arabic, unless the listener would rather
    // read the romanized one and its words can be told apart.
    final followReading = !arabic || ui.quranFollowRomanized && pairs != null;

    /// Tells the list where a word is, from the texts of a line and the word
    /// each of them belongs to.
    void Function(RenderParagraph, int) place(
      Iterable<String> texts,
      int Function(int i) owner,
    ) => (line, word) {
      int? from;
      var at = 0, to = 0;
      for (final (i, text) in texts.indexed) {
        if (owner(i) == word) {
          from ??= at;
          to = at + text.length;
        }
        at += text.length + 1;
      }
      if (from != null) onWord(line, from, to);
    };

    return InkWell(
      canRequestFocus: tvScale == null,
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Padding(
        padding: EdgeInsets.symmetric(
          horizontal: 14 * scale,
          vertical: 10 * scale,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (!opening)
              Text(
                '${page.surah.number}:${verse.number}',
                style: TextStyle(
                  color: active
                      ? palette.accent
                      : palette.inkMuted.withValues(alpha: 0.9),
                  fontSize: 11.5 * scale,
                  fontWeight: FontWeight.w700,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            if (arabic)
              _Words(
                ui: ui,
                times: active ? page.times : null,
                verse: verse.number,
                count: verse.words.length,
                onWord: followReading ? null : place(verse.words, (i) => i + 1),
                builder: (word) => Text.rich(
                  key: ValueKey('quran-arabic-${verse.number}'),
                  TextSpan(
                    children: [
                      for (final (i, w) in verse.words.indexed)
                        TextSpan(
                          text: i == 0 ? w : ' $w',
                          style: i + 1 == word
                              ? TextStyle(color: palette.accent)
                              : null,
                        ),
                    ],
                  ),
                  locale: const Locale('ar'),
                  textDirection: TextDirection.rtl,
                  textAlign: opening ? TextAlign.center : TextAlign.right,
                  style: TextStyle(
                    fontFamily: 'Amiri Quran',
                    color: ink(1),
                    fontSize: (compact ? 25 : 28) * scale,
                    height: 2.05,
                  ),
                ),
              ),
            // Marks below the last line reach far down.
            SizedBox(height: (arabic ? 7 : 4) * scale),
            if (reading.isNotEmpty)
              _Words(
                ui: ui,
                times: active ? page.times : null,
                verse: verse.number,
                count: pairs == null ? -1 : verse.words.length,
                onWord: !followReading || pairs == null
                    ? null
                    : place([
                        for (final w in words) w.map((p) => p.text).join(),
                      ], (i) => pairs[i]),
                builder: (word) => Text.rich(
                  key: ValueKey('quran-reading-${verse.number}'),
                  TextSpan(
                    children: [
                      for (final (i, w) in words.indexed) ...[
                        if (i > 0) const TextSpan(text: ' '),
                        for (final piece in w)
                          TextSpan(
                            text: piece.text,
                            style: TextStyle(
                              color: pairs?[i] == word ? palette.accent : null,
                              decoration: piece.underline
                                  ? TextDecoration.underline
                                  : null,
                              fontWeight: piece.bold ? FontWeight.w800 : null,
                            ),
                          ),
                      ],
                    ],
                  ),
                  textAlign: opening ? TextAlign.center : TextAlign.start,
                  style: TextStyle(
                    color: ink(arabic ? 0.86 : 1),
                    // On its own it is the line that is read along.
                    fontSize: arabic ? small : small * 1.3,
                    fontWeight: FontWeight.w500,
                    height: 1.45,
                  ),
                ),
              ),
            if (meaning.text.isNotEmpty)
              Padding(
                padding: EdgeInsets.only(top: 5 * scale),
                child: Text.rich(
                  key: ValueKey('quran-meaning-${verse.number}'),
                  TextSpan(children: _meaning(meaning.text, palette, small)),
                  textAlign: opening ? TextAlign.center : TextAlign.start,
                  style: TextStyle(
                    color: ink(0.7),
                    fontSize: small,
                    height: 1.42,
                  ),
                ),
              ),
            if (notesOpen && meaning.notes.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(
                  meaning.notes,
                  key: ValueKey('quran-notes-${verse.number}'),
                  style: TextStyle(
                    color: palette.inkMuted,
                    fontSize: 12.5,
                    height: 1.4,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  /// The translation as published. A footnote mark opens its note.
  List<InlineSpan> _meaning(String text, BreezePalette palette, double size) {
    final out = <InlineSpan>[];
    var at = 0;
    for (final m in _note.allMatches(text)) {
      out.add(TextSpan(text: text.substring(at, m.start)));
      final mark = Text(
        m[0]!,
        style: TextStyle(color: palette.accent, fontSize: size * 0.72),
      );
      out.add(
        WidgetSpan(
          alignment: PlaceholderAlignment.top,
          child: tvScale != null
              ? mark
              : GestureDetector(
                  key: ValueKey('quran-note-${verse.number}-${m[1]}'),
                  behavior: HitTestBehavior.opaque,
                  onTap: onNotes,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 3),
                    child: mark,
                  ),
                ),
        ),
      );
      at = m.end;
    }
    return out..add(TextSpan(text: text.substring(at)));
  }
}

/// Builds with the word being heard now, or 0. The player reports its position
/// only a few times a second, so the time in between is counted here. Only the
/// verse being recited has [times]; the others stay still.
class _Words extends StatefulWidget {
  final BreezeUiController ui;
  final RecitationTimes? times;
  final int verse, count;
  final Widget Function(int word) builder;

  /// Told where the word being heard now is.
  final void Function(RenderParagraph line, int word)? onWord;
  const _Words({
    required this.ui,
    required this.times,
    required this.verse,
    required this.count,
    required this.builder,
    this.onWord,
  });

  @override
  State<_Words> createState() => _WordsState();
}

class _WordsState extends State<_Words> {
  final _since = Stopwatch();
  int _heard = 0, _word = 0;
  bool _moving = false, _listening = false;

  RecitationTimes? get _times {
    final times = widget.times;
    return times != null && times.fits(widget.verse, widget.count)
        ? times
        : null;
  }

  int _see() {
    final times = _times;
    if (times == null) return 0;
    final now = _heard + _lead + (_moving ? _since.elapsedMilliseconds : 0);
    return times.verseAt(now) == widget.verse ? times.wordAt(now) : 0;
  }

  void _sync() {
    _heard = widget.ui.playback.position.inMilliseconds;
    _since
      ..reset()
      ..start();
    _move(
      _times != null &&
          widget.ui.isPlaying &&
          TickerMode.valuesOf(context).enabled,
    );
    _beat();
  }

  void _listen(bool on) {
    if (on == _listening) return;
    _listening = on;
    on
        ? widget.ui.progress.addListener(_sync)
        : widget.ui.progress.removeListener(_sync);
  }

  void _move(bool on) {
    if (on == _moving) return;
    _moving = on;
    on
        ? SlowClock.instance.addListener(_beat)
        : SlowClock.instance.removeListener(_beat);
  }

  void _beat() {
    final word = _see();
    if (word == _word || !mounted) return;
    setState(() => _word = word);
    _tell();
  }

  void _tell() {
    if (widget.onWord == null || _word == 0) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _word == 0) return;
      if (context.findRenderObject() case final RenderParagraph line) {
        widget.onWord?.call(line, _word);
      }
    });
  }

  void _set() {
    _listen(_times != null);
    _heard = widget.ui.playback.position.inMilliseconds;
    _since
      ..reset()
      ..start();
    _move(
      _times != null &&
          widget.ui.isPlaying &&
          TickerMode.valuesOf(context).enabled,
    );
    final word = _see();
    if (word == _word) return;
    _word = word;
    _tell();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _set();
  }

  @override
  void didUpdateWidget(_Words old) {
    super.didUpdateWidget(old);
    _set();
  }

  @override
  void dispose() {
    _listen(false);
    _move(false);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(_word);
}
