import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/widgets.dart'
    show AppLifecycleState, VoidCallback, Widget, WidgetsBinding;
import '../src/ai_music.dart';
import '../src/catalog.dart';
import '../src/json.dart';
import '../src/lyrics.dart';
import '../src/models.dart';
import '../src/moving_covers.dart';
import '../src/playback.dart';
import '../src/providers.dart';
import '../src/queue.dart';
import '../src/radio.dart';
import '../src/release_radar.dart';
import '../src/platform.dart';
import '../src/podcasts.dart';
import '../src/replay.dart';
import '../src/romanize.dart';
import '../src/scrobble.dart';
import '../src/smart_downloads.dart';
import '../src/song_details.dart';
import '../src/sponsorblock.dart';
import '../ui/i18n/i18n.dart';
import '../ui/components/moving_cover.dart';
import '../ui/state/radio_state.dart';
import '../ui/state/ui_controller.dart';
import 'desktop_app.dart';
import 'discord.dart';
import 'downloads.dart' show DownloadBlock;
import 'folders.dart';
import 'mpv_cover.dart';

/// Runs the features of `BreezeExtras`. Each works on its own and fails on
/// its own: none may stop music from starting or the app from closing.
class ExtrasHost {
  final DesktopBreeze app;
  final SponsorBlock sponsor;
  final AiMusic ai;
  final LyricsTranslator translator;
  final DiscordPresence discord;
  final RunProgram run;
  late final ReleaseRadar radar = ReleaseRadar(
    artist: app.catalog.artist,
    load: () => app.db.state('releases'),
    save: (j) => app.db.saveState('releases', j),
  );

  ExtrasHost(
    this.app, {
    DiscordPresence? discord,
    this.run = Process.run,
  }) : sponsor = SponsorBlock(app.http),
       translator = LyricsTranslator(app.http),
       discord = discord ?? DiscordPresence(),
       ai = AiMusic(
         app.http,
         load: () => app.db.state('aiArtists'),
         save: (j) => app.db.saveState('aiArtists', j),
       );

  BreezeUiController get ui => app.ui;
  bool get _desktop => app.host == null;
  bool get _tv => app.host?.television ?? false;
  Player get _player => app.player;

  // ---- Credits and chapters ----
  late final _details = SongDetailsClient(app.http);
  final _feedChapters = <String, ({List<Chapter> list, String url})>{};

  Future<SongDetails> _detailsOf(Track track) => _details.lookup(
    track.id,
    total: Duration(seconds: track.duration.round()),
  );

  /// Remembers what a feed said, for when an episode of it plays.
  void keepChapters(Feed feed) {
    if (_feedChapters.length > 600) _feedChapters.clear();
    _feedChapters.addAll(feed.chapters);
  }

  /// Only something long is worth asking about: a song has no chapters.
  static const _long = 10 * 60;

  Future<void> _findChapters(Track track) async {
    ui.setChapters(const []);
    if (track.live) return;
    var found = const <Chapter>[];
    try {
      if (track.source == 'podcast') {
        found = await _episodeChapters(track);
      } else if (track.source == 'youtube' && track.duration >= _long) {
        found = (await _detailsOf(track)).chapters;
      }
    } catch (_) {
      // Playback goes on without them.
    }
    if (!_closed && ui.localTrack?.id == track.id) ui.setChapters(found);
  }

  /// The episodes played last keep theirs, for the next start.
  Future<List<Chapter>> _episodeChapters(Track track) async {
    final kept = object(await app.db.state('chapters'));
    final said = _feedChapters[track.id];
    if (said == null) return Chapter.fromList(kept[track.id]);
    var list = said.list;
    if (said.url.isNotEmpty) {
      await publicHostCheck(Uri.parse(said.url).host);
      final response = await app.http.get<String>(
        said.url,
        options: Options(
          responseType: ResponseType.plain,
          receiveTimeout: const Duration(seconds: 10),
          maxRedirects: 0,
          followRedirects: false,
        ),
      );
      final text = response.data ?? '';
      if (text.length < 500000) list = parsePodcastChapters(jsonDecode(text));
    }
    if (list.isNotEmpty) {
      final rest = kept.entries.where((e) => e.key != track.id).toList();
      await app.db.saveState('chapters', {
        for (final e in rest.skip(rest.length > 39 ? rest.length - 39 : 0))
          e.key: e.value,
        track.id: [for (final c in list) c.toJson()],
      });
    }
    return list;
  }

  // ---- Moving covers ----
  late final _covers = MovingCovers(
    app.http,
    dir: Directory('${app.dataDir.path}${Platform.pathSeparator}covers'),
    load: () => app.db.state('movingCovers'),
    save: (j) => app.db.saveState('movingCovers', j),
    country: () {
      final here = BreezeRadio.homeCountry().toLowerCase();
      return RegExp(r'^[a-z]{2}$').hasMatch(here) ? here : 'us';
    },
  );

  MovingCoverView? get _coverView => app.host != null
      ? app.host!.movingCover
      : Platform.isLinux || Platform.isWindows
      ? _mpvCover
      : null;
  static Widget _mpvCover(
    File file, {
    required ValueListenable<bool> playing,
    required VoidCallback onReady,
  }) => MpvCover(file: file, playing: playing, onReady: onReady);

  Timer? _coverTimer;
  String _coverFor = '';

  /// Fetches the moving cover of a song that stays on, so that it is there
  /// when the big player opens. Nothing is decoded for it yet.
  void _coverSoon(Track track) {
    if (track.id == _coverFor) return;
    _coverFor = track.id;
    _coverTimer?.cancel();
    if (!ui.movingCovers || ui.movingCoverView == null) return;
    _coverTimer = Timer(const Duration(milliseconds: 1500), () async {
      if (!ui.movingCovers || !_visible || await _costly()) return;
      if (_player.state.track?.id == track.id) await _covers.find(track);
    });
  }

  static bool get _visible =>
      switch (WidgetsBinding.instance.lifecycleState) {
        null || AppLifecycleState.resumed || AppLifecycleState.inactive => true,
        _ => false,
      };

  /// On mobile data only what is really looked at is fetched.
  Future<bool> _costly() async {
    try {
      final gate = await app.host?.downloadGate(wifiOnly: true);
      return gate != null && gate != DownloadBlock.none;
    } catch (_) {
      return true;
    }
  }

  // ---- Last.fm and ListenBrainz ----
  late final scrobbler = Scrobbler(
    app.http,
    vault: app.secrets,
    load: () => app.db.state('scrobble'),
    save: (j) => app.db.saveState('scrobble', j),
  )..onChanged = ui.scrobbleChanged;

  Future<bool> _openLink(String url) async {
    if (_tv || !url.startsWith('https://')) return false;
    if (ui.phone case final phone?) {
      await phone.openExternal(url);
      return true;
    }
    try {
      final opened = Platform.isWindows
          ? await run('rundll32', ['url.dll,FileProtocolHandler', url])
          : await run('xdg-open', [url]);
      if (opened.exitCode == 0) return true;
    } catch (_) {
      // Said below.
    }
    ui.showToast(t('Could not open your browser.'));
    return false;
  }

  // ---- Smart Downloads ----
  Timer? _smartTimer;

  /// Soon, so a run of likes or skipped songs is looked at only once.
  void _smartSoon([Duration wait = const Duration(seconds: 20)]) {
    if (!ui.smartDownloads) return _smartTimer?.cancel();
    _smartTimer?.cancel();
    _smartTimer = Timer(wait, () => unawaited(smartDownloads()));
  }

  Future<void> smartDownloads() async {
    // A folder on an unplugged drive: nothing there may be judged.
    if (!ui.smartDownloads || app.offline.away) return;
    final plan = planSmartDownloads(
      library: ui.library,
      downloads: ui.downloads,
      cap: ui.smartCap,
      quality: _player.quality,
      skip: {...ui.smartRemoved, ..._smartFailed},
      keep: {?ui.localTrack?.id},
    );
    for (final t in plan.evict) {
      if (ui.downloadOf(t.id)?.status == DownloadStatus.error) {
        _smartFailed.add(t.id);
      }
      await app.downloads.evict(t);
    }
    for (final t in plan.add) {
      await app.downloads.enqueueSmart(t);
    }
  }

  /// Could not be fetched; not tried again until the next start.
  final _smartFailed = <String>{};

  Future<void> start() async {
    if (!_tv) {
      ui.onSmartChanged = _smartSoon;
      _smartSoon(const Duration(minutes: 1));
    }
    ui.radio = RadioBrowser(
      app.http,
      load: () => app.db.state('radio'),
      save: (j) => app.db.saveState('radio', j),
      secureOnly: !_desktop,
      limit: _tv ? 40 : 60,
    );
    ui
      ..movingCoverView = _coverView
      ..onFindMovingCover = _covers.find
      ..movingCoverKept = _covers.kept
      ..scrobbler = scrobbler
      ..onOpenLink = _openLink;
    await scrobbler.start();
    ui.replayLog = ReplayLog.fromJson(await app.db.state('replay'));
    app.lyrics.wordByWord = ui.wordLyrics;
    ui
      ..onWordLyricsChanged = ((v) => app.lyrics.wordByWord = v)
      ..onLyricExtras = _lyricExtras
      ..onSkipChanged = _segmentsAgain
      ..onBlocksChanged = _blocksChanged
      ..onFindReleases = _releases
      ..onSaveImage = _saveImage
      ..onShareImage = _shareImage
      ..onAudioStats = _stats
      ..onFindVersions = _versions
      ..onFindCredits = ((track) async => (await _detailsOf(track)).credits);
    ui.aiFilter = (track: ai.listed, artist: ai.listedArtist);
    if (ui.blockAi) unawaited(ai.refresh());
    if (!_desktop) return;
    ui
      ..activeDownloadFolder = app.offline.dir.path
      ..onChooseDownloadFolder = _chooseFolder
      ..onResetDownloadFolder = (() => _useFolder(app.defaultDownloads))
      ..onDiscordChanged = _discordChanged;
    _discordChanged();
    if (app.offline.away) {
      ui.showToast(
        t('Your download folder is not available right now.'),
        stays: const Duration(seconds: 6),
      );
    }
  }

  // ---- What the player does ----
  String _track = '';
  List<SkipSegment> _segments = const [];
  CancelToken _segmentToken = CancelToken();

  /// Skips that were undone: those parts play from now on.
  final _kept = <(String, Duration)>{};

  void onPlayback(PlaybackState state, Timeline queue) {
    if (_desktop) discord.update(state);
    final track = state.track;
    if (track == null) return;
    if (track.id != _track) {
      _track = track.id;
      if (track.live) ui.stationPlayed(track);
      _smartSoon();
      _segmentsAgain();
      unawaited(_findChapters(track));
      _sweepAi(queue);
    }
    if (state.phase == Phase.playing) {
      _skip(state, queue);
      _coverSoon(track);
    }
    _gapless(state, queue);
  }

  void onQueue(Timeline queue) {
    _gapless(_player.state, queue);
    _sweepAi(queue);
  }

  void _segmentsAgain() {
    _segmentToken.cancel();
    final token = _segmentToken = CancelToken();
    _segments = const [];
    final track = ui.localTrack;
    // A guest's position belongs to the host of the room.
    if (!ui.skipSegments || track == null) return;
    unawaited(
      sponsor.lookup(track, more: ui.skipMore, token: token).then((found) {
        if (token.isCancelled) return;
        _segments = [
          for (final s in found)
            if (!_kept.contains((track.id, s.start))) s,
        ];
      }),
    );
  }

  void _skip(PlaybackState state, Timeline queue) {
    final at = state.position;
    final segment = _segments.where((s) => s.contains(at)).firstOrNull;
    if (segment == null || app.together?.hosting == false) return;
    _segments.remove(segment);
    final track = state.track!;
    final end = state.duration;
    // The rest of the video is not music: end it, as if the song were over.
    final over =
        end > Duration.zero && segment.end >= end - const Duration(seconds: 1);
    unawaited(_player.seek(over ? end : segment.end));
    ui.showToast(
      t(
        segment.category == 'sponsor' || segment.category == 'selfpromo'
            ? 'Skipped a sponsor'
            : 'Skipped non-music segment',
      ),
      stays: const Duration(seconds: 5),
      action: (
        label: t('Undo'),
        run: () {
          _kept.add((track.id, segment.start));
          final now = _player.state;
          if (now.track?.id == track.id && now.phase != Phase.ended) {
            unawaited(_player.seek(at));
          } else {
            unawaited(ui.replayFrom(track, at));
          }
        },
      ),
    );
  }

  /// Readies the next song shortly before this one ends, so no silence comes
  /// between them. Later than that the queue rarely changes any more.
  static const gaplessLead = Duration(seconds: 25);

  void _gapless(PlaybackState state, Timeline queue) {
    final track = state.track, next = queue.upcoming.firstOrNull?.track;
    final length = state.duration;
    final fits =
        ui.crossfadeSeconds == 0 &&
        track != null &&
        next != null &&
        track.kind != 'podcasts' &&
        next.kind != 'podcasts' &&
        app.together == null &&
        !_player.sleepsAtEnd &&
        ui.localRepeatMode != BreezeRepeatMode.one &&
        length > Duration.zero;
    if (!fits) {
      unawaited(_player.prepareNext(null));
    } else if (state.phase == Phase.playing &&
        length - state.position <= gaplessLead) {
      unawaited(_player.prepareNext(next));
    }
  }

  // ---- Blocking ----
  /// The songs of [tracks] that may be suggested.
  List<Track> allowed(List<Track> tracks) => [
    for (final t in tracks)
      if (!ui.blocks.blocks(t) && !(ui.blockAi && ai.listed(t))) t,
  ];

  void _blocksChanged() {
    if (ui.blockAi) unawaited(ai.refresh().then((_) => _clean()));
    _clean(context: true);
  }

  /// Takes blocked suggestions out of the queue, and with [context] also what
  /// came along with a list. What the listener added stays: that was a choice.
  void _clean({Set<String> also = const {}, bool context = false}) {
    final queue = app.container.read(queueProvider);
    final gone = {
      for (final e in queue.suggestions)
        if (also.contains(e.track.id) ||
            ui.blocks.blocks(e.track) ||
            ui.blockAi && ai.listed(e.track))
          e.queueId,
      if (context)
        for (final e in queue.upcoming)
          if (e.origin == Origin.context && ui.blocks.blocks(e.track)) e.queueId,
    };
    if (gone.isEmpty) return;
    app.container
        .read(queueProvider.notifier)
        .replace(
          queue.update(
            entries: queue.entries.where((e) => !gone.contains(e.queueId)),
          ),
        );
  }

  bool _sweeping = false;
  final _swept = <String>{};

  /// Asks YouTube about the next few suggestions only: each answer is large.
  void _sweepAi(Timeline queue) {
    if (!ui.blockAi || _sweeping) return;
    final next = [
      for (final e in queue.upcoming.take(3))
        if (e.origin == Origin.autoplay && !_swept.contains(e.track.id)) e.track,
    ];
    if (next.isEmpty) return;
    _sweeping = true;
    if (_swept.length > 2000) _swept.clear();
    _swept.addAll([for (final t in next) t.id]);
    unawaited(
      ai.among(next).then((found) {
        _sweeping = false;
        if (found.isNotEmpty && ui.blockAi && !_closed) _clean(also: found);
      }),
    );
  }

  // ---- Lyrics ----
  Future<LyricExtras> _lyricExtras(
    Lyrics lyrics, {
    required bool translate,
    required bool romanize,
  }) async {
    final text = lyrics.text, lines = lyrics.lines;
    List<String> own(String Function(LyricLine) of) =>
        [for (final l in lines) of(l)];
    final read = !romanize
        ? const <String>[]
        : lines.any((l) => l.romanization.isNotEmpty)
        ? own((l) => l.romanization)
        : await translator.romanize(text);
    final said = !translate
        ? const <String>[]
        : lines.any((l) => l.translation.isNotEmpty)
        ? own((l) => l.translation)
        : await translator.translate(text, ui.language);
    return (translations: said, romanizations: read);
  }

  // ---- Replay and Release Radar ----
  int _replaySaved = 0;
  bool _replayDirty = false;

  void heard(Track track, {required double seconds, required bool started}) {
    final now = DateTime.now();
    ui.replayLog.add(track, now, seconds: seconds, started: started);
    if (!ui.blocks.blocks(track)) {
      scrobbler.heard(track, seconds: seconds, started: started);
    }
    _replayDirty = true;
    if (now.millisecondsSinceEpoch - _replaySaved < 60000) return;
    _replaySaved = now.millisecondsSinceEpoch;
    unawaited(save().catchError((Object _) {}));
  }

  Future<void> save() async {
    if (!_replayDirty) return;
    _replayDirty = false;
    await app.db.saveState('replay', ui.replayLog.toJson());
  }

  Future<List<CatalogEntity>> _releases({bool force = false}) {
    final top = ui.replay(ReplayRange.all).artists;
    return radar.releases([
      for (final a in top.where((a) => a.id.isNotEmpty))
        if (!ui.blocks.blocks(a.track)) (id: a.id, name: a.name),
    ], force: force);
  }

  // ---- Pictures and details ----
  Future<String?> _saveImage(String name, Uint8List png) async {
    final phone = ui.phone;
    if (phone != null) return phone.saveFile(name, 'image/png', png);
    await app.exportDir.create(recursive: true);
    final dot = name.lastIndexOf('.');
    var file = File('${app.exportDir.path}${Platform.pathSeparator}$name');
    for (var i = 2; await file.exists(); i++) {
      file = File(
        '${app.exportDir.path}${Platform.pathSeparator}'
        '${name.substring(0, dot)} ($i)${name.substring(dot)}',
      );
    }
    await file.writeAsBytes(png, flush: true);
    return file.path;
  }

  Future<bool> _shareImage(String name, Uint8List png) async {
    final phone = ui.phone;
    if (phone != null) {
      await phone.shareImage(name, png);
      return true;
    }
    final dir = await Directory.systemTemp.createTemp('breeze-card-');
    try {
      final file = File('${dir.path}${Platform.pathSeparator}$name');
      await file.writeAsBytes(png, flush: true);
      return await copyImage(file, run: run);
    } finally {
      await dir.delete(recursive: true).catchError((Object _) => dir);
    }
  }

  Future<AudioStats> _stats() async {
    final engine = app.engine;
    if (engine is! EngineStats) return const AudioStats();
    return (engine as EngineStats).stats();
  }

  /// Other recordings and uploads of a song: live, acoustic, video and so on.
  Future<List<Track>> _versions(Track track) async {
    String base(String title) => foldAccents(title.toLowerCase())
        .replaceAll(RegExp(r'\([^)]*\)|\[[^\]]*\]'), ' ')
        .replaceAll(RegExp(r'[^\p{L}\p{N}]+', unicode: true), ' ')
        .trim();
    final title = base(track.title);
    if (title.isEmpty) return const [];
    final pages = await Future.wait([
      for (final filter in ['songs', 'videos'])
        app.catalog
            .search('${track.title} ${track.artist}', filter: filter)
            .then((page) => page.tracks)
            .catchError((Object _) => const <Track>[]),
    ]);
    final seen = {track.id};
    return [
      for (final t in pages.expand((p) => p))
        if (t.kind == 'music' && base(t.title).contains(title) && seen.add(t.id))
          t,
    ].take(12).toList();
  }

  // ---- PC only ----
  void _discordChanged() {
    discord.setEnabled(ui.discordPresence);
    if (ui.discordPresence) discord.update(_player.state);
  }

  Future<void> _chooseFolder() async {
    final picked = await pickFolder(
      t('Choose where downloads are saved'),
      start: app.offline.dir.path,
      run: run,
    );
    if (picked.missing) {
      ui.showToast(t('Could not open a folder window on this computer.'));
      return;
    }
    final path = picked.path;
    if (path != null) await _useFolder(await _roomFor(Directory(path)));
  }

  /// Song files have short codes for names, so among someone's own files they
  /// get a folder to themselves.
  Future<Directory> _roomFor(Directory chosen) async {
    if (app.offline.folders.any((d) => d.path == chosen.path)) return chosen;
    try {
      final own = RegExp(r'\.(audio|art|audio\.part|audio\.resume)$');
      await for (final f in chosen.list()) {
        if (!own.hasMatch(f.path)) {
          return Directory('${chosen.path}${Platform.pathSeparator}Breeze');
        }
      }
    } catch (_) {}
    return chosen;
  }

  Future<void> _useFolder(Directory folder) async {
    if (folder.path == app.offline.dir.path) return;
    if (!await canWriteTo(folder)) {
      ui.showToast(t('Breeze cannot save files in that folder.'));
      return;
    }
    app.offline.moveTo(folder);
    final standard = app.defaultDownloads.path;
    ui
      ..activeDownloadFolder = folder.path
      ..setDownloadFolder(
        folder.path == standard ? '' : folder.path,
        older: [
          for (final d in app.offline.folders.skip(1))
            if (d.path != standard) d.path,
        ],
      )
      ..showToast(t('New downloads are saved there. Earlier ones still play.'));
  }

  bool _closed = false;
  Future<void> close() async {
    _closed = true;
    _smartTimer?.cancel();
    _coverTimer?.cancel();
    scrobbler.close();
    _segmentToken.cancel();
    await discord.close();
  }
}

/// Puts a picture on the clipboard with what the system offers.
Future<bool> copyImage(
  File png, {
  RunProgram run = Process.run,
  bool? windows,
}) async {
  final path = png.path.replaceAll("'", "''");
  final ways = windows ?? Platform.isWindows
      ? [
          (
            'powershell',
            [
              '-NoProfile',
              '-STA',
              '-Command',
              'Add-Type -AssemblyName System.Windows.Forms,System.Drawing; '
                  "\$i = [Drawing.Image]::FromFile('$path'); "
                  r'[Windows.Forms.Clipboard]::SetImage($i); $i.Dispose()',
            ],
          ),
        ]
      : [
          ('sh', ['-c', r'wl-copy --type image/png < "$0"', png.path]),
          (
            'sh',
            [
              '-c',
              r'command -v xclip >/dev/null && xclip -selection clipboard -t image/png -i "$0" >/dev/null 2>&1',
              png.path,
            ],
          ),
        ];
  for (final (program, arguments) in ways) {
    try {
      final result = await run(
        program,
        arguments,
      ).timeout(const Duration(seconds: 10));
      if (result.exitCode == 0) return true;
    } catch (_) {}
  }
  return false;
}
