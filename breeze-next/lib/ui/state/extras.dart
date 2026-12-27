import 'dart:async';
import 'dart:io' show File;
import 'package:flutter/foundation.dart';
import '../../src/blocks.dart';
import '../../src/catalog.dart';
import '../../src/json.dart';
import '../../src/lyrics.dart';
import '../../src/models.dart';
import '../../src/playback.dart' show AudioStats;
import '../../src/playlist_folders.dart';
import '../../src/quran.dart';
import '../../src/quran_text.dart';
import '../../src/replay.dart';
import '../../src/romanize.dart' show LyricExtras;
import '../../src/scrobble.dart';
import '../../src/smart_downloads.dart';
import '../../src/song_details.dart';
import '../components/moving_cover.dart' show MovingCoverView;

/// Settings and data of the features beyond plain playback: better lyrics,
/// segment skipping, blocking, Replay, Release Radar, playlist folders and
/// the PC-only options. All of it stays on this device.
mixin BreezeExtras on ChangeNotifier {
  /// Saves the settings and redraws.
  void saveExtras();
  Library get library;

  // ---- Lyrics ----
  bool _wordLyrics = true, _lyricPeek = true;
  bool _romanizeLyrics = false, _translateLyrics = false;
  LyricExtras? _lyricExtras;
  bool _lyricExtrasBusy = false, _lyricExtrasFailed = false;
  int _lyricRequest = 0;

  /// Asks for word-by-word timing where it exists.
  bool get wordLyrics => _wordLyrics;

  /// The current line under the title on Now Playing.
  bool get lyricPeek => _lyricPeek;
  bool get romanizeLyrics => _romanizeLyrics;
  bool get translateLyrics => _translateLyrics;

  /// What goes under the lines, for [lyrics] as they are now.
  LyricExtras? get lyricExtras => _lyricExtras;
  bool get lyricExtrasBusy => _lyricExtrasBusy;
  bool get lyricExtrasFailed => _lyricExtrasFailed;
  Lyrics? get lyrics;

  /// Host: finds translations and romanizations for lines of text.
  Future<LyricExtras> Function(
    Lyrics lyrics, {
    required bool translate,
    required bool romanize,
  })?
  onLyricExtras;
  void Function(bool enabled)? onWordLyricsChanged;

  void setWordLyrics(bool value) {
    _wordLyrics = value;
    onWordLyricsChanged?.call(value);
    saveExtras();
  }

  void setLyricPeek(bool value) {
    _lyricPeek = value;
    saveExtras();
  }

  void setRomanizeLyrics(bool value) {
    _romanizeLyrics = value;
    saveExtras();
    refreshLyricExtras();
  }

  void setTranslateLyrics(bool value) {
    _translateLyrics = value;
    saveExtras();
    refreshLyricExtras();
  }

  /// Looks them up again: other lyrics, another language or another choice.
  void refreshLyricExtras() {
    final request = ++_lyricRequest, words = lyrics, find = onLyricExtras;
    _lyricExtras = null;
    _lyricExtrasFailed = false;
    _lyricExtrasBusy =
        find != null &&
        words != null &&
        words.text.isNotEmpty &&
        (_romanizeLyrics || _translateLyrics);
    notifyListeners();
    if (!_lyricExtrasBusy) return;
    unawaited(
      find!(words!, translate: _translateLyrics, romanize: _romanizeLyrics)
          .then<LyricExtras?>((value) => value)
          .catchError((Object _) => null)
          .then((value) {
            if (request != _lyricRequest) return;
            _lyricExtras = value;
            _lyricExtrasBusy = false;
            _lyricExtrasFailed = value == null;
            notifyListeners();
          }),
    );
  }

  // ---- Reading the Quran ----
  bool _quranArabic = true, _quranRomanized = true, _quranTranslated = true;
  bool _quranFollowRomanized = false;
  final _quranSurahs = <String, int>{};

  /// Host: finds the text of a surah.
  QuranClient? quran;

  /// The three lines of a verse. They have switches of their own, apart from
  /// those for lyrics. The Arabic comes back when the last one is turned off.
  bool get quranArabic => _quranArabic;
  bool get quranRomanized => _quranRomanized;

  /// The page moves with the romanized line instead of the Arabic.
  bool get quranFollowRomanized => _quranFollowRomanized;
  void setQuranFollowRomanized(bool value) {
    _quranFollowRomanized = value;
    saveExtras();
  }

  bool get quranTranslated => _quranTranslated;

  void setQuranArabic(bool value) {
    _quranArabic = value;
    _readSomething();
  }

  void _readSomething() {
    if (!_quranRomanized && !_quranTranslated) _quranArabic = true;
    saveExtras();
  }

  void setQuranRomanized(bool value) {
    _quranRomanized = value;
    _readSomething();
  }

  void setQuranTranslated(bool value) {
    _quranTranslated = value;
    _readSomething();
  }

  /// The surah [track] recites. A video does not say so itself: it is the one
  /// it was found under, or the one picked by the listener.
  Surah? surahOf(Track track) {
    final number = track.recitation?.surah ?? _quranSurahs[track.id];
    return number == null || track.kind != 'quran' ? null : surahs[number - 1];
  }

  /// Remembers which surah each of [tracks] belongs to; a choice made by hand
  /// is only changed by hand.
  void setSurahOf(Iterable<Track> tracks, Surah surah, {bool picked = false}) {
    for (final t in tracks) {
      if (t.recitation != null) continue;
      if (picked) _quranSurahs.remove(t.id);
      _quranSurahs.putIfAbsent(t.id, () => surah.number);
    }
    while (_quranSurahs.length > 400) {
      _quranSurahs.remove(_quranSurahs.keys.first);
    }
    saveExtras();
  }

  /// Whether [track] recites the Quran. One found by an ordinary search is
  /// known by its title only.
  bool recites(Track track) =>
      track.kind == 'quran' ||
      _quranSurahs.containsKey(track.id) ||
      track.kind == 'music' && _recites.hasMatch(track.title);
  static final _recites = RegExp(
    r'\bsurah\b|quran recitation|سورة|القرآن',
    caseSensitive: false,
  );

  bool _shown(Track t) => !_blocks.blocks(t);

  /// What was played last, apart for each part of Breeze.
  Iterable<Track> get recentMusic => library.history.where(
    (t) => t.kind != 'podcasts' && !recites(t) && _shown(t),
  );
  Iterable<Track> get recentPodcasts =>
      library.history.where((t) => t.kind == 'podcasts' && _shown(t));

  Json _quranStop = const {};

  /// The recitation that was heard last, and how far.
  ({Track track, Duration at, int verse})? get quranStop {
    if (_quranStop.isEmpty) return null;
    return (
      track: Track.fromJson(object(_quranStop['track'])),
      at: Duration(milliseconds: integer(_quranStop['at'])),
      verse: integer(_quranStop['verse']),
    );
  }

  /// [verse] is 0 where the words of a recitation have no times.
  void keepQuranStop(Track track, Duration at, {int verse = 0}) {
    _quranStop = {
      'track': track.toJson(),
      'at': at.inMilliseconds,
      'verse': verse,
    };
    saveExtras();
  }

  void forgetQuranStop() {
    if (_quranStop.isEmpty) return;
    _quranStop = const {};
    saveExtras();
  }

  // ---- Skipping and blocking ----
  bool _skipSegments = true, _skipMore = false, _blockAi = false;
  BlockList _blocks = BlockList();

  /// Skips parts without music, and sponsors in podcasts (SponsorBlock).
  bool get skipSegments => _skipSegments;

  /// Skips intros, outros and reminders too.
  bool get skipMore => _skipMore;
  bool get blockAi => _blockAi;
  BlockList get blocks => _blocks;

  /// Host: the block list or the AI option changed, so what waits in the
  /// queue may have to go.
  void Function()? onBlocksChanged;
  void Function()? onSkipChanged;

  /// Host: recognises AI-made music from the saved list.
  ({bool Function(Track) track, bool Function(String id) artist})? aiFilter;

  void setSkipSegments(bool value) {
    _skipSegments = value;
    onSkipChanged?.call();
    saveExtras();
  }

  void setSkipMore(bool value) {
    _skipMore = value;
    onSkipChanged?.call();
    saveExtras();
  }

  void setBlockAi(bool value) {
    _blockAi = value;
    onBlocksChanged?.call();
    saveExtras();
  }

  void setBlocks(BlockList value) {
    _blocks = value;
    onBlocksChanged?.call();
    saveExtras();
  }

  // ---- Replay and Release Radar ----
  ReplayLog replayLog = ReplayLog();
  List<CatalogEntity> _releases = const [];
  bool _releasesLoading = false, _releasesAgain = false;
  List<CatalogEntity> get releases =>
      [for (final e in _releases) if (!_blocks.blocksEntity(e)) e];
  bool get releasesLoading => _releasesLoading;
  Future<List<CatalogEntity>> Function({bool force})? onFindReleases;

  Replay replay(ReplayRange range, {DateTime? from, DateTime? to, DateTime? now}) =>
      replayLog.summary(
        range,
        now: now ?? DateTime.now(),
        from: from,
        to: to,
        library: library,
      );

  Future<void> refreshReleases({bool force = false}) async {
    final find = onFindReleases;
    if (find == null) return;
    if (_releasesLoading) {
      // Someone may have been followed since it began.
      _releasesAgain = true;
      return;
    }
    _releasesLoading = true;
    notifyListeners();
    do {
      _releasesAgain = false;
      try {
        _releases = await find(force: force);
      } catch (_) {
        // The ones shown stay.
      }
      force = false;
    } while (_releasesAgain);
    _releasesLoading = false;
    notifyListeners();
  }

  /// Whether the story of the Replay page is open.
  bool get replayStory => _replayStory;
  bool _replayStory = false;
  void setReplayStory(bool value) {
    _replayStory = value;
    notifyListeners();
  }

  // ---- Playlist folders ----
  /// What the folder sheet is about: a playlist to file, or a folder to edit.
  String? sheetPlaylist, sheetFolder;
  PlaylistFolders _folders = PlaylistFolders();
  PlaylistFolders get folders => _folders;
  void setFolders(PlaylistFolders value) {
    _folders = value;
    saveExtras();
  }

  void createFolder(String name, {String? playlist}) {
    final id = 'pf-${DateTime.now().microsecondsSinceEpoch}';
    var next = _folders.add(id, name);
    if (playlist != null) next = next.move(playlist, id);
    setFolders(next);
  }

  // ---- Smart Downloads ----
  bool _smartDownloads = false;
  int _smartCap = smartCaps[1].$1;
  List<String> _smartRemoved = const [];

  /// Keeps songs liked lately or played often offline, within [smartCap].
  /// Off until switched on; never touches what the listener downloaded.
  bool get smartDownloads => _smartDownloads;
  int get smartCap => _smartCap;

  /// Removed by hand, so not fetched again on Breeze's own account.
  List<String> get smartRemoved => _smartRemoved;

  /// Host: likes, plays or these settings changed. Null where there are no
  /// Smart Downloads, as on a TV.
  void Function()? onSmartChanged;

  void setSmartDownloads(bool value) {
    _smartDownloads = value;
    onSmartChanged?.call();
    saveExtras();
  }

  void setSmartCap(int bytes) {
    _smartCap = bytes;
    onSmartChanged?.call();
    saveExtras();
  }

  void skipSmart(String id) {
    if (_smartRemoved.contains(id)) return;
    _smartRemoved = List.unmodifiable([id, ..._smartRemoved].take(500));
    saveExtras();
  }

  // ---- Credits and chapters ----
  List<Chapter> _chapters = const [];

  /// Of the song playing on this device; empty for most.
  List<Chapter> get chapters => _chapters;
  void setChapters(List<Chapter> value) {
    if (_chapters.isEmpty && value.isEmpty) return;
    _chapters = value;
    notifyListeners();
  }

  /// Host: who made a song, asked only when its details are opened.
  Future<Credits> Function(Track track)? onFindCredits;

  // ---- Moving covers ----
  bool? _movingCovers;

  /// What the listener chose; null until then.
  bool? get movingCoversChoice => _movingCovers;

  /// Host: how this system plays one. Null where it cannot.
  MovingCoverView? movingCoverView;
  Future<File?> Function(Track track)? onFindMovingCover;

  /// Host: the one that is already here, to show it without waiting.
  File? Function(Track track)? movingCoverKept;
  void setMovingCovers(bool value) {
    _movingCovers = value;
    saveExtras();
  }

  /// Host: a computer, whose side player can have a moving cover too.
  bool sideCoverPossible = false;
  bool _sideCover = false;

  /// Off until chosen: the side player is on screen all the time.
  bool get sideCover => sideCoverPossible && _sideCover;
  void setSideCover(bool value) {
    _sideCover = value;
    saveExtras();
  }

  // ---- Last.fm and ListenBrainz ----
  /// Set by the host.
  Scrobbler? scrobbler;

  /// The one the sheet connects.
  ScrobbleService scrobbleService = ScrobbleService.lastfm;
  void scrobbleChanged() => notifyListeners();

  /// Host: opens a page in the browser. False when there is none, as on a TV.
  Future<bool> Function(String url)? onOpenLink;
  Future<bool> openLink(String url) async => await onOpenLink?.call(url) ?? false;

  // ---- PC only ----
  String _downloadFolder = '';
  List<String> _olderDownloadFolders = const [];
  bool _discord = false;

  /// Where downloads go when the listener chose a folder; empty otherwise.
  String get downloadFolder => _downloadFolder;

  /// Folders used before, which may still hold songs.
  List<String> get olderDownloadFolders => _olderDownloadFolders;
  bool get discordPresence => _discord;

  /// The folder in use now, for Settings. Set by the host.
  String activeDownloadFolder = '';

  /// Host: asks for a folder. Null on phones.
  Future<void> Function()? onChooseDownloadFolder;
  Future<void> Function()? onResetDownloadFolder;
  void Function()? onDiscordChanged;

  void setDownloadFolder(String path, {required List<String> older}) {
    _downloadFolder = path;
    _olderDownloadFolders = List.unmodifiable(older);
    saveExtras();
  }

  void setDiscordPresence(bool value) {
    _discord = value;
    onDiscordChanged?.call();
    saveExtras();
  }

  // ---- Pictures and details ----
  /// Host: keeps a picture and returns where, or null if cancelled.
  Future<String?> Function(String name, Uint8List png)? onSaveImage;

  /// Host: puts a picture on the clipboard, or opens the phone's share sheet.
  /// False when the system has no way to.
  Future<bool> Function(String name, Uint8List png)? onShareImage;
  Future<AudioStats> Function()? onAudioStats;
  Future<List<Track>> Function(Track track)? onFindVersions;

  Json get extrasJson => {
    'wordLyrics': _wordLyrics,
    'lyricPeek': _lyricPeek,
    'romanizeLyrics': _romanizeLyrics,
    'translateLyrics': _translateLyrics,
    'quranArabic': _quranArabic,
    'quranRomanized': _quranRomanized,
    'quranFollowRomanized': _quranFollowRomanized,
    'quranTranslated': _quranTranslated,
    'quranSurahs': {..._quranSurahs},
    if (_quranStop.isNotEmpty) 'quranStop': _quranStop,
    'skipSegments': _skipSegments,
    'skipMore': _skipMore,
    'blockAi': _blockAi,
    'blocks': _blocks.toJson(),
    'playlistFolders': _folders.toJson(),
    'downloadFolder': _downloadFolder,
    'olderDownloadFolders': _olderDownloadFolders,
    'discord': _discord,
    'smartDownloads': _smartDownloads,
    'movingCovers': ?_movingCovers,
    'sideCover': _sideCover,
    'smartCap': _smartCap,
    'smartRemoved': _smartRemoved,
  };

  void applyExtras(Json s) {
    _wordLyrics = s['wordLyrics'] != false;
    _lyricPeek = s['lyricPeek'] != false;
    _romanizeLyrics = s['romanizeLyrics'] == true;
    _translateLyrics = s['translateLyrics'] == true;
    _quranArabic = s['quranArabic'] != false;
    _quranRomanized = s['quranRomanized'] != false;
    _quranFollowRomanized = s['quranFollowRomanized'] == true;
    _quranTranslated = s['quranTranslated'] != false;
    _quranSurahs
      ..clear()
      ..addAll({
        for (final e in object(s['quranSurahs']).entries)
          if (e.value case final int n when n >= 1 && n <= 114) e.key: n,
      });
    final stop = object(s['quranStop']);
    _quranStop = object(stop['track'])['id'] is String ? stop : const {};
    _skipSegments = s['skipSegments'] != false;
    _skipMore = s['skipMore'] == true;
    _blockAi = s['blockAi'] == true;
    _blocks = BlockList.fromJson(object(s['blocks']));
    _folders = PlaylistFolders.fromJson(s['playlistFolders']);
    _downloadFolder = '${s['downloadFolder'] ?? ''}';
    _olderDownloadFolders = [
      for (final f in (s['olderDownloadFolders'] as List? ?? const []))
        if (f is String && f.isNotEmpty) f,
    ];
    _discord = s['discord'] == true;
    _smartDownloads = s['smartDownloads'] == true;
    _movingCovers = s['movingCovers'] as bool?;
    _sideCover = s['sideCover'] == true;
    final cap = integer(s['smartCap']);
    _smartCap = smartCaps.any((c) => c.$1 == cap) ? cap : smartCaps[1].$1;
    _smartRemoved = [
      for (final id in (s['smartRemoved'] as List? ?? const []))
        if (id is String) id,
    ];
  }
}
