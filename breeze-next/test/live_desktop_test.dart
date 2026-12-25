import 'dart:async';
import 'dart:io';
import 'package:breeze_next/breeze_next.dart';
import 'package:breeze_next/desktop/desktop_app.dart';
import 'package:dbus/dbus.dart';
import 'package:flutter/widgets.dart' show WidgetsFlutterBinding;
import 'package:flutter_test/flutter_test.dart';

final _runLive = Platform.environment['BREEZE_RUN_LIVE'] == '1';

Future<void> _waitFor(
  bool Function() ok,
  String what, {
  Duration timeout = const Duration(seconds: 45),
}) async {
  final sw = Stopwatch()..start();
  while (!ok()) {
    if (sw.elapsed > timeout) fail('Timed out: $what');
    await Future<void>.delayed(const Duration(milliseconds: 100));
  }
}

Future<DesktopBreeze> _boot(Directory dir) async {
  final app = await DesktopBreeze.boot(
    dataDir: dir,
    engine: MediaKitAudioEngine(),
    mediaControls: false,
  );
  app.ui.setVolume(0); // silent automated verification
  return app;
}

void main() {
  // Not the tests' own binding: that one blocks the network.
  WidgetsFlutterBinding.ensureInitialized();
  test(
    'LIVE DESKTOP: persisted Drift profile, Search → Album/Artist, playback, '
    'lyrics, AutoPlay refill, rapid skips, crossfade and restart restore',
    () async {
      MediaKitAudioEngine.ensureInitialized();
      final dir = await Directory.systemTemp.createTemp('breeze-live-');
      addTearDown(() => dir.delete(recursive: true));
      var app = await _boot(dir);
      final ui = app.ui;

      // Home discovery.
      await ui.refreshHome();
      expect(ui.genres.length, greaterThan(10));
      expect(ui.homeSections, isNotEmpty);

      // Catalog search with entities.
      ui.updateSearch(query: 'Nickelback', scope: Scope.catalog);
      await _waitFor(
        () => ui.filteredSearchResults().length >= 5 && ui.searchEntities.isNotEmpty,
        'catalog search results',
      );
      final album = ui.searchEntities.firstWhere((e) => e.kind == EntityKind.album);
      final artist = ui.searchEntities.firstWhere((e) => e.kind == EntityKind.artist);

      ui.openEntity(album);
      await _waitFor(() => ui.detail?.page is AlbumPage, 'album page');
      final albumPage = ui.detail!.page as AlbumPage;
      expect(albumPage.tracks, isNotEmpty);
      ui.closeDetail();
      expect(ui.detail, isNull);

      ui.openEntity(artist);
      await _waitFor(() => ui.detail?.page is ArtistPage, 'artist page');
      expect((ui.detail!.page as ArtistPage).topSongs, isNotEmpty);
      ui.closeDetail();

      // Real playback + automatic LRCLIB lyrics + AutoPlay refill.
      final song = ui.filteredSearchResults().firstWhere(
        (t) => t.title.toLowerCase().contains('remind'),
        orElse: () => ui.filteredSearchResults().first,
      );
      final startClock = Stopwatch()..start();
      await ui.playTrack(song);
      await _waitFor(
        () => app.player.state.phase == Phase.playing &&
            app.player.state.position > const Duration(milliseconds: 800),
        'playback started (${app.player.state.phase} '
        '${app.player.state.position} ${app.player.state.error})',
      );
      print('LIVE time-to-audio: ${startClock.elapsedMilliseconds} ms');
      await _waitFor(() => ui.lyrics != null, 'lyrics lookup');
      await _waitFor(
        () => ui.timeline.upcoming.length >= 3,
        'AutoPlay refill',
      );
      expect(
        ui.timeline.upcoming.any((e) => e.origin == Origin.autoplay),
        isTrue,
      );

      // 10 rapid skips: the final track must be the one playing.
      for (var i = 0; i < 10; i++) {
        unawaited(ui.nextTrack());
        await Future<void>.delayed(const Duration(milliseconds: 60));
      }
      await _waitFor(() => ui.timeline.upcoming.isNotEmpty, 'refill after skips');
      final target = ui.timeline.current!;
      await _waitFor(
        () => app.player.state.track?.id == target.track.id &&
            app.player.state.phase == Phase.playing,
        'final skipped track playing',
      );

      // Crossfade 4 s: seek near the end; queue advances before track end.
      ui.setCrossfade(4);
      final before = ui.timeline.current!.queueId;
      final length = Duration(
        milliseconds: (target.track.duration * 1000).round(),
      );
      await ui.seekTo(length - const Duration(seconds: 12));
      await _waitFor(
        () => ui.timeline.current!.queueId != before,
        'crossfade early advance',
        timeout: const Duration(seconds: 30),
      );
      expect(app.player.state.phase, isNot(Phase.failed));

      // Library + settings persist across a restart.
      ui.toggleLike(song);
      final played = ui.currentTrack!.id;
      await Future<void>.delayed(const Duration(milliseconds: 1500));
      await app.dispose();

      app = await _boot(dir);
      addTearDown(app.dispose);
      expect(app.ui.crossfadeSeconds, 4);
      expect(app.ui.reactionFor(song.id), Reaction.like);
      expect(app.ui.timeline.current?.track.id, played);
      print('LIVE desktop: ${song.title} → ${target.track.title}; '
          'album ${albumPage.title} (${albumPage.tracks.length}), '
          'lyrics lines=${ui.lyrics?.lines.length}');
    },
    skip: !_runLive,
    timeout: const Timeout(Duration(minutes: 4)),
  );

  test(
    'LIVE DESKTOP: anonymous Breeze Together host + guest mirror and leave',
    () async {
      MediaKitAudioEngine.ensureInitialized();
      final hostDir = await Directory.systemTemp.createTemp('breeze-host-');
      final guestDir = await Directory.systemTemp.createTemp('breeze-guest-');
      addTearDown(() => hostDir.delete(recursive: true));
      addTearDown(() => guestDir.delete(recursive: true));
      final host = await _boot(hostDir);
      final guest = await _boot(guestDir);
      addTearDown(guest.dispose);
      addTearDown(host.dispose);

      final tracks = (await host.catalog.search('Dua Lipa Levitating')).tracks;
      await host.ui.playTrack(tracks.first, contextTracks: tracks.take(4).toList());
      await _waitFor(() => host.player.state.phase == Phase.playing, 'host playing');

      host.ui.startTogetherSession();
      await _waitFor(
        () => host.ui.togetherActive && host.ui.togetherCode.isNotEmpty,
        'room created',
      );
      expect(host.ui.togetherHost, isTrue);

      guest.ui.joinTogetherSession(host.ui.togetherCode);
      await _waitFor(() => guest.ui.togetherActive, 'guest joined');
      await _waitFor(
        () => guest.player.state.track?.id == tracks.first.id,
        'guest mirrors host track',
      );
      await _waitFor(() => host.ui.togetherMembers.length >= 2, 'roster');

      // Host skips: guest follows.
      await host.ui.nextTrack();
      final next = host.ui.timeline.current!.track.id;
      await _waitFor(() => guest.player.state.track?.id == next, 'guest follows skip');

      // Guest controls are relayed to the host while allowed (default: on).
      expect(guest.together!.canControl, isTrue);
      final beforeGuestSkip = host.ui.timeline.current!.queueId;
      await guest.ui.nextTrack();
      await _waitFor(
        () => host.ui.timeline.current!.queueId != beforeGuestSkip,
        'host executes guest skip',
      );
      final skipped = host.ui.timeline.current!.track.id;
      await _waitFor(() => guest.player.state.track?.id == skipped, 'guest mirrors own skip');

      // Host disables guest control: guest relays are refused locally.
      host.ui.setTogetherGuestsCanControl(false);
      await _waitFor(() => !guest.together!.canControl, 'guest-control off reaches guest');
      final locked = host.ui.timeline.current!.queueId;
      await guest.ui.nextTrack();
      await Future<void>.delayed(const Duration(seconds: 2));
      expect(host.ui.timeline.current!.queueId, locked);
      expect(guest.ui.toast, isNotNull);

      final code = host.ui.togetherCode;
      expect(code, isNotEmpty);
      host.ui.leaveTogetherSession();
      await _waitFor(() => !guest.ui.togetherActive, 'guest sees end');
      expect(host.ui.togetherActive, isFalse);
      print('LIVE together: mirrored $next, guest skip → $skipped, lock honoured');
    },
    skip: !_runLive,
    timeout: const Timeout(Duration(minutes: 3)),
  );

  test(
    'LIVE DESKTOP: background download, verified offline playback with the '
    'network disabled, and the libmpv EQ filter applied during playback',
    () async {
      MediaKitAudioEngine.ensureInitialized();
      final dir = await Directory.systemTemp.createTemp('breeze-dl-');
      addTearDown(() => dir.delete(recursive: true));
      var app = await _boot(dir);
      app.ui.setQuality(Quality.low); // smaller file for the automated run
      final track = (await app.catalog.search('Nickelback How You Remind Me'))
          .tracks
          .first;
      app.ui.toggleDownload(track);
      Download? entry;
      final sw = Stopwatch()..start();
      while (entry?.status != DownloadStatus.complete) {
        if (sw.elapsed > const Duration(seconds: 120)) fail('download timed out');
        if (entry?.status == DownloadStatus.error) fail('download failed');
        await Future<void>.delayed(const Duration(milliseconds: 250));
        entry = await app.db.download(track.id);
      }
      final file = app.offline.fileFor(track.id);
      expect(await file.length(), entry!.bytes);
      expect(entry.bytes, greaterThan(500 * 1024));
      await app.dispose();

      // Reboot with YouTube extraction disabled: playback must come from disk.
      app = await DesktopBreeze.boot(
        dataDir: dir,
        engine: MediaKitAudioEngine(),
        mediaControls: false,
        extract: (id, token) async =>
            throw StateError('network disabled for offline check'),
      );
      addTearDown(app.dispose);
      app.ui.setVolume(0);
      expect(app.ui.isDownloaded(track.id), isTrue);
      await app.ui.playTrack(track);
      await _waitFor(
        () => app.player.state.phase == Phase.playing &&
            app.player.state.position > const Duration(seconds: 1),
        'offline playback',
      );
      expect(app.player.state.source!.label, 'Offline');
      expect(app.player.state.source!.uri.scheme, 'file');

      // EQ: a Bass Boost-style curve reaches libmpv and playback continues.
      app.ui.setEqEnabled(true);
      app.ui.setEqBand(0, 6);
      app.ui.setEqBand(1, 4);
      await Future<void>.delayed(const Duration(seconds: 2));
      final engine = app.engine as MediaKitAudioEngine;
      final af = await engine.activeFilter();
      expect(af, contains('equalizer'));
      final at = app.player.state.position;
      await Future<void>.delayed(const Duration(seconds: 2));
      expect(app.player.state.phase, Phase.playing);
      expect(app.player.state.position, greaterThan(at));
      print('LIVE downloads: ${track.title} ${entry.bytes} bytes offline; af=$af');
    },
    skip: !_runLive,
    timeout: const Timeout(Duration(minutes: 4)),
  );

  test(
    'LIVE DESKTOP: Linux MPRIS on the session bus (metadata, status, PlayPause)',
    () async {
      MediaKitAudioEngine.ensureInitialized();
      final dir = await Directory.systemTemp.createTemp('breeze-mpris-');
      addTearDown(() => dir.delete(recursive: true));
      final app = await DesktopBreeze.boot(
        dataDir: dir,
        engine: MediaKitAudioEngine(),
      );
      addTearDown(app.dispose);
      app.ui.setVolume(0);
      expect(app.mpris, isNotNull, reason: 'session bus name acquired');

      final client = DBusClient.session();
      addTearDown(client.close);
      final remote = DBusRemoteObject(
        client,
        name: 'org.mpris.MediaPlayer2.breeze',
        path: DBusObjectPath('/org/mpris/MediaPlayer2'),
      );
      const player = 'org.mpris.MediaPlayer2.Player';
      Future<String> status() async =>
          (await remote.getProperty(player, 'PlaybackStatus')).asString();

      expect(
        (await remote.getProperty('org.mpris.MediaPlayer2', 'Identity')).asString(),
        'Breeze',
      );
      final track = (await app.catalog.search('Dua Lipa Levitating')).tracks.first;
      await app.ui.playTrack(track);
      await _waitFor(() => app.player.state.phase == Phase.playing, 'playing');
      expect(await status(), 'Playing');
      final meta = (await remote.getProperty(player, 'Metadata')).asStringVariantDict();
      expect(meta['xesam:title']!.asString(), track.title);

      await remote.callMethod(player, 'PlayPause', const []);
      await _waitFor(() => app.player.state.phase == Phase.paused, 'paused via MPRIS');
      expect(await status(), 'Paused');
      await remote.callMethod(player, 'PlayPause', const []);
      await _waitFor(() => app.player.state.phase == Phase.playing, 'resumed via MPRIS');
      print('LIVE mpris: ${meta['xesam:title']!.asString()} Playing→Paused→Playing');
    },
    skip: !_runLive || !Platform.isLinux,
    timeout: const Timeout(Duration(minutes: 2)),
  );
}
