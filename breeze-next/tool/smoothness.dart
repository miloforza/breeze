// Times every frame while the glass moves, in the real app:
//   tool/android-dev.sh flutter build linux --profile -t tool/smoothness.dart
// then run the profile bundle with an empty HOME. BENCH_SIZE=1920x1200.
import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:ui' show FramePhase, FrameTiming, ImageByteFormat, PointerDeviceKind;
import 'package:breeze_next/breeze_next.dart';
import 'package:breeze_next/desktop/desktop_app.dart';
import 'package:breeze_next/desktop/window_state.dart';
import 'package:breeze_next/ui/theme/liquid_glass.dart';
import 'package:dio/dio.dart' show CancelToken;
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:path_provider/path_provider.dart';
import 'package:window_manager/window_manager.dart';

Rect? _find(String key) {
  Rect? found;
  void visit(Element e) {
    if (found != null) return;
    if (e.widget.key == ValueKey(key)) {
      final box = e.findRenderObject();
      if (box is RenderBox && box.hasSize && box.attached) {
        found = box.localToGlobal(Offset.zero) & box.size;
      }
      return;
    }
    e.visitChildren(visit);
  }

  WidgetsBinding.instance.rootElement!.visitChildren(visit);
  return found;
}

/// Every backdrop copies the window, so each one on screen costs a frame dearly.
void _listGlass() {
  var n = 0;
  void visit(RenderObject o) {
    final layer = o.debugLayer;
    final isGlass = o is RenderBackdropFilter || '${o.runtimeType}' == '_RenderLiquidGlass';
    if (isGlass && o is RenderBox && o.hasSize && o.attached) {
      n++;
      stdout.writeln('SMOOTH glass ${o.localToGlobal(Offset.zero) & o.size} ${o.runtimeType} ${layer == null}');
    }
    o.visitChildrenForSemantics(visit);
  }

  visit(RendererBinding.instance.renderViews.first);
  stdout.writeln('SMOOTH glass pieces: $n');
}

final _whole = GlobalKey();

/// BENCH_SHOTS=folder saves what the window shows instead of measuring.
Future<void> _shot(String name) async {
  final box = _whole.currentContext!.findRenderObject()! as RenderRepaintBoundary;
  final image = await box.toImage();
  final data = await image.toByteData(format: ImageByteFormat.png);
  File('${Platform.environment['BENCH_SHOTS']}/$name.png').writeAsBytesSync(data!.buffer.asUint8List());
}

Future<void> _scrollAt(String key, double by) async {
  GestureBinding.instance.handlePointerEvent(
    PointerScrollEvent(
      position: _find(key)!.center,
      scrollDelta: Offset(0, by),
    ),
  );
  await _wait(900);
}

/// A folder with "cards" in its name: the genres and the radio page.
Future<void> _cardShots(BreezeUiController ui) async {
  ui.setRoute(BreezeRoute.search);
  await _wait(5000);
  await _shot('search');
  for (var i = 1; i < 4; i++) {
    await _scrollAt('search-scroll', 640);
    await _shot('search-$i');
  }
  ui.openEntity(animeGenre);
  await _wait(7000);
  await _shot('anime');
  for (var i = 1; i < 4; i++) {
    await _scrollAt('detail-breeze-anime', 600);
    await _shot('anime-$i');
  }
  ui.closeDetail();
  if (const String.fromEnvironment('ONLY') == 'anime') return;
  ui.setRoute(BreezeRoute.radio);
  await _wait(6000);
  for (final s in ui.stations.take(3)) {
    ui.toggleFavoriteStation(s);
  }
  await _wait(600);
  await _shot('radio');
  await _scrollAt('radio-scroll', 520);
  await _shot('radio-1');
  ui.setRadioTag('rock');
  await _wait(4000);
  await _shot('radio-rock');
  ui
    ..radioBack()
    ..lookForStations();
  await _wait(3000);
  await _shot('radio-look');
}

/// A folder with "new" in its name: only what Prompt 8 added.
Future<void> _newShots(BreezeUiController ui) async {
  ui.setRoute(BreezeRoute.radio);
  await _wait(6000);
  await _shot('radio');
  ui.setRoute(BreezeRoute.settings);
  await _wait(800);
  final settings = _find('settings-scroll')!;
  for (var i = 0; i < 3; i++) {
    await _shot('settings-$i');
    GestureBinding.instance.handlePointerEvent(
      PointerScrollEvent(position: settings.center, scrollDelta: const Offset(0, 850)),
    );
    await _wait(500);
  }
  ui.connectScrobbling(ScrobbleService.lastfm);
  await _wait(900);
  await _shot('lastfm');
  ui
    ..closeSheet()
    ..onFindCredits = ((_) async => const Credits(
      writers: ['Ana Lima', 'Bo Berg'],
      producers: ['Cy Dee'],
      label: 'Example Records',
      released: '2021-03-05',
    ))
    ..openSheet(BreezeSheetType.stats, track: ui.currentTrack);
  await _wait(900);
  await _shot('credits');
  ui
    ..closeSheet()
    ..setChapters(const [
      Chapter(Duration.zero, 'Opening'),
      Chapter(Duration(seconds: 70), 'The middle part'),
      Chapter(Duration(seconds: 160), 'Closing'),
    ])
    ..onFindMovingCover = ((_) async => File(Platform.environment['BENCH_COVER']!))
    ..openBigPlayer();
  await _wait(4000);
  await _shot('big-player');
  final station = ui.stations.firstOrNull;
  if (station == null) return;
  await ui.playTrack(station);
  await _wait(1500);
  await _shot('big-player-radio');
}

Future<void> _shots(BreezeUiController ui) async {
  ui.setArtColor(const Color(0xFFC8502E));
  await _wait(600);
  final shots = Platform.environment['BENCH_SHOTS']!;
  if (shots.contains('cards')) return _cardShots(ui);
  if (shots.contains('new')) return _newShots(ui);
  await _shot('rest');
  for (final (name, from, to, at) in [
    ('menu-on-library', 'nav-home', 'nav-library', 1.0),
    ('menu-between', 'nav-library', 'nav-downloads', 0.5),
    ('tabs-between', 'right-tab-player', 'right-tab-queue', 0.6),
    ('tabs-on-lyrics', 'right-tab-player', 'right-tab-lyrics', 1.0),
  ]) {
    final a = _find(from)!.center, b = _find(to)!.center;
    _hover(a);
    await _wait(300);
    _hover(Offset.lerp(a, b, at)!);
    await _wait(700);
    await _shot(name);
    _hover(const Offset(700, 500));
    await _wait(700);
  }
  ui
    ..createPlaylist('Evening, unhurried.')
    ..openSheet(BreezeSheetType.newPlaylist);
  await _wait(900);
  await _shot('new-playlist');
  ui.closeSheet();
  await _wait(600);
  final row = _find('sidebar-new-playlist')!.bottomLeft + const Offset(-90, 20);
  const press = 900;
  GestureBinding.instance
    ..handlePointerEvent(PointerDownEvent(
      pointer: press,
      position: row,
      kind: PointerDeviceKind.mouse,
      buttons: kSecondaryButton,
    ))
    ..handlePointerEvent(PointerUpEvent(
      pointer: press,
      position: row,
      kind: PointerDeviceKind.mouse,
    ));
  await _wait(900);
  await _shot('playlist-menu');
  ui.setThemeMode(BreezeThemeMode.light);
  _hover(_find('nav-podcasts')!.center);
  await _wait(900);
  await _shot('light-menu');
}

final _frames = <FrameTiming>[];

Future<void> _wait(int ms) => Future.delayed(Duration(milliseconds: ms));

Offset _mouse = Offset.zero;
void _hover(Offset to) {
  GestureBinding.instance.handlePointerEvent(
    PointerHoverEvent(
      position: to,
      delta: to - _mouse,
      kind: PointerDeviceKind.mouse,
      timeStamp: Duration(microseconds: DateTime.now().microsecondsSinceEpoch),
    ),
  );
  _mouse = to;
}

/// Glides back and forth between two points, as a hand does.
Future<void> _sweep(Offset a, Offset b, {int seconds = 3}) async {
  final clock = Stopwatch()..start();
  while (clock.elapsedMilliseconds < seconds * 1000) {
    final t = clock.elapsedMilliseconds / 1000;
    _hover(Offset.lerp(a, b, 0.5 - 0.5 * cos(2 * pi * t / 1.5))!);
    await _wait(8);
  }
}

/// BENCH_ONLY=tabs,side runs only the measurements whose names contain one.
final _only = Platform.environment['BENCH_ONLY']?.split(',') ?? const [''];

Future<void> _measure(String name, Future<void> Function() what) async {
  if (!_only.any(name.contains)) return;
  await _wait(900);
  _frames.clear();
  await what();
  await _wait(1100); // Timings arrive in batches.
  final f = [..._frames];
  if (f.length < 5) return stdout.writeln('SMOOTH $name: ${f.length} frames');
  double ms(Duration d) => d.inMicroseconds / 1000;
  String stat(Iterable<double> v) {
    final s = v.toList()..sort();
    return '${s[s.length ~/ 2].toStringAsFixed(1)}/${s[(s.length * 0.95).floor()].toStringAsFixed(1)}/${s.last.toStringAsFixed(1)}';
  }

  final ends = [for (final t in f) t.timestampInMicroseconds(FramePhase.rasterFinish)];
  final gaps = [
    for (var i = 1; i < ends.length; i++)
      if (ends[i] - ends[i - 1] < 250000) (ends[i] - ends[i - 1]) / 1000,
  ];
  final late = gaps.where((g) => g > 25).length;
  stdout.writeln(
    'SMOOTH $name: ${f.length} frames, '
    '${(1000 * gaps.length / gaps.fold(0.001, (a, b) => a + b)).toStringAsFixed(0)} per second, gap ${stat(gaps)} ms, late $late, '
    'build ${stat(f.map((t) => ms(t.buildDuration)))}, '
    'raster ${stat(f.map((t) => ms(t.rasterDuration)))} (median/95%/worst)',
  );
}

/// Plays silence and reports its position as often as mpv does.
class _Silence implements AudioEngine {
  final _events = StreamController<AudioEvent>.broadcast();
  final _at = Stopwatch();
  int _generation = 0;
  Timer? _timer;
  @override
  Stream<AudioEvent> get events => _events.stream;
  @override
  Future<void> open(AudioSource source, int generation, CancelToken token, {required Duration crossfade}) async {
    _generation = generation;
    _at.reset();
  }

  @override
  Future<void> play() async {
    _at.start();
    _events.add(AudioEvent(_generation, Signal.ready));
    _timer ??= Timer.periodic(
      const Duration(milliseconds: 25),
      (_) => _events.add(AudioEvent(_generation, Signal.position, _at.elapsed)),
    );
  }

  @override
  Future<void> pause() async {
    _at.stop();
    _timer?.cancel();
    _timer = null;
  }

  @override
  Future<void> seek(Duration position) async {}
  @override
  Future<void> stop() => pause();
  @override
  Future<void> dispose() => pause();
}

Track _song(int i) => Track.fromJson({
  'id': '$i'.padLeft(11, '0'),
  'title': 'Song number $i',
  'artist': 'Artist ${i % 90}',
  'duration': 240,
  'source': 'youtube',
  'kind': 'music',
});

/// Share of one processor core, and memory, while nobody touches anything.
Future<void> _load(String name, BreezeUiController ui) async {
  if (!_only.any(name.contains)) return;
  await _wait(2500);
  int ticks() {
    final f = File('/proc/self/stat').readAsStringSync().split(') ').last.split(' ');
    return int.parse(f[11]) + int.parse(f[12]);
  }

  _frames.clear();
  var updates = 0;
  void told() => updates++;
  ui.addListener(told);
  final clock = Stopwatch()..start(), from = ticks();
  await _wait(5000);
  final used = ticks() - from, ms = clock.elapsedMilliseconds;
  await _wait(1100);
  ui.removeListener(told);
  final builds = [for (final f in _frames) f.buildDuration.inMicroseconds / 1000]..sort();
  final drawn = [for (final f in _frames) f.rasterDuration.inMicroseconds / 1000]..sort();
  String mid(List<double> v) => v.isEmpty ? '-' : '${v[v.length ~/ 2].toStringAsFixed(1)}/${v.last.toStringAsFixed(1)}';
  final rss = RegExp(r'VmRSS:\s+(\d+)').firstMatch(File('/proc/self/status').readAsStringSync())![1]!;
  stdout.writeln('SMOOTH load $name: ${(used * 1000 / ms).round()}% of a core, ${int.parse(rss) ~/ 1024} MB, ${(_frames.length * 1000 / (ms + 1100)).round()} frames per second, $updates whole updates, build ${mid(builds)} ms, raster ${mid(drawn)} ms (median/worst)');
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  MediaKitAudioEngine.ensureInitialized();
  useSystemSqlite();
  final app = await DesktopBreeze.boot(
    dataDir: await getApplicationSupportDirectory(),
    exportDir: await getApplicationDocumentsDirectory(),
    engine: _Silence(),
    extract: (id, token) async => [
      {'url': 'https://localhost/$id', 'mimeType': 'audio/webm', 'bitrate': 160000},
    ],
    systemLanguage: 'en',
  );
  final size = (Platform.environment['BENCH_SIZE'] ?? '1280x800').split('x');
  WindowPersistence.current()?.setSize(
    Size(double.parse(size[0]), double.parse(size[1])).toNative(),
    false,
  );
  await LiquidGlass.load();
  SchedulerBinding.instance.addTimingsCallback(_frames.addAll);
  final ui = app.ui;
  runApp(RepaintBoundary(key: _whole, child: BreezeApp(controller: ui)));
  switch (Platform.environment['BENCH_GLASS']) {
    case 'solid':
      ui.setGlassAppearance(GlassAppearance.solidOled);
    case 'frosted':
      ui.setGlassAppearance(GlassAppearance.frosted);
  }
  await _wait(4000);
  final view = WidgetsBinding.instance.platformDispatcher.views.first;
  stdout.writeln('SMOOTH window ${view.physicalSize.width}x${view.physicalSize.height} dpr ${view.devicePixelRatio} liquid ${LiquidGlass.ready.value} hz ${view.display.refreshRate}');

  _listGlass();
  final songs = [for (var i = 0; i < 3000; i++) _song(i)];
  ui.replaceLibrary(Library.fromJson({
    'version': 1,
    'playlists': [],
    'knownTracks': [for (final t in songs) t.toJson()],
    'history': [for (final t in songs.take(100)) t.toJson()],
  }));
  if (Platform.environment['BENCH_SHOTS'] != null) {
    unawaited(ui.playTrack(songs.first, contextTracks: songs.take(40).toList()));
    await _shots(ui);
    exit(0);
  }
  await _load('idle', ui);
  if (_only.any('load'.contains) || _only.any((o) => o.startsWith('play'))) {
    unawaited(ui.playTrack(songs.first, contextTracks: songs.take(40).toList()));
    await _load('playing', ui);
    ui.setRoute(BreezeRoute.search);
    ui.setRightTab(RightPanelTab.lyrics);
    ui.setLyrics(Lyrics('', lines: [
      for (var l = 0; l < 60; l++)
        LyricLine(l * 3000, 'la la la la la la ', words: [
          for (var w = 0; w < 6; w++) LyricWord(l * 3000 + w * 450, l * 3000 + w * 450 + 450, 'la '),
        ]),
    ]));
    await _load('playing with lyrics', ui);
    ui.setRoute(BreezeRoute.home);
    ui.setRightTab(RightPanelTab.player);
    ui.openBigPlayer();
    await _load('playing in the big player', ui);
    // BENCH_COVER=clip.mp4: the same with a moving cover.
    if (Platform.environment['BENCH_COVER'] case final clip?) {
      ui.onFindMovingCover = (_) async => File(clip);
      unawaited(ui.playTrack(songs[1], contextTracks: songs.take(40).toList()));
      await _load('playing with a moving cover', ui);
      stdout.writeln('SMOOTH cover on screen: ${_find('moving-cover-$clip') != null}');
    }
    ui.closeBigPlayer();
    await _wait(600);
    if (Platform.environment['BENCH_COVER'] case final clip?) {
      ui.setSideCover(false);
      await _load('playing in the side player', ui);
      ui.setSideCover(true);
      await _load('playing in the side player with a moving cover', ui);
      stdout.writeln('SMOOTH side cover on screen: ${_find('moving-cover-$clip') != null}');
      await ui.togglePlayPause();
      await _load('playing paused with a moving side cover', ui);
      ui.setSideCover(false);
    }
  }
  final tabs = _find('right-tab-player') ?? _find('panel-tab-player');
  final last = _find('right-tab-lyrics') ?? _find('panel-tab-lyrics');
  if (tabs != null && last != null) {
    await _measure('tabs hover', () => _sweep(tabs.center, last.center));
  } else {
    stdout.writeln('SMOOTH no tabs found');
  }
  final top = _find('nav-home')!, bottom = _find('nav-settings')!;
  await _measure('side menu hover', () => _sweep(top.center, bottom.center));
  _hover(const Offset(640, 300));
  await _measure('side menu click', () async {
    for (final r in [BreezeRoute.search, BreezeRoute.library, BreezeRoute.podcasts, BreezeRoute.settings, BreezeRoute.home]) {
      ui.setRoute(r);
      await _wait(600);
    }
  });
  await _measure('sheet open and close', () async {
    for (var i = 0; i < 3; i++) {
      ui.openSheet(BreezeSheetType.eq);
      await _wait(700);
      ui.closeSheet();
      await _wait(600);
    }
  });
  await _measure('home scroll', () async {
    final clock = Stopwatch()..start();
    while (clock.elapsedMilliseconds < 2500) {
      GestureBinding.instance.handlePointerEvent(
        PointerScrollEvent(
          position: const Offset(560, 400),
          scrollDelta: Offset(0, clock.elapsedMilliseconds < 1250 ? 14 : -14),
        ),
      );
      await _wait(16);
    }
  });
  stdout.writeln('SMOOTH done');
  await stdout.flush();
  await app.dispose();
  exit(0);
}
