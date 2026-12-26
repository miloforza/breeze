import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';
import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:drift/drift.dart' show QueryExecutor;
import 'package:drift/native.dart';
import 'package:flutter/painting.dart' show FileImage;
import 'package:flutter/services.dart' show rootBundle;
import 'package:media_kit/media_kit.dart' as mk;
import 'package:riverpod/riverpod.dart';
import 'package:sqlite3/open.dart';
import '../src/alexa_taste.dart';
import '../src/account.dart';
import '../src/catalog.dart';
import '../src/equalizer.dart' show SpatialMode;
import '../src/json.dart';
import '../src/listening.dart';
import '../src/lyrics.dart';
import '../src/media_kit_engine.dart';
import '../src/models.dart';
import '../src/platform.dart';
import '../src/wire.dart' show pairingCode;
import '../src/playback.dart';
import '../src/podcasts.dart';
import '../src/profile.dart';
import '../src/providers.dart';
import '../src/queue.dart';
import '../src/quran_text.dart';
import '../src/region.dart';
import '../src/taste.dart';
import '../src/server_address.dart';
import '../src/search.dart';
import '../src/storage.dart';
import '../src/sync.dart';
import '../src/youtube_extractor.dart';
import '../ui/state/radio_state.dart';
import '../ui/components/artwork_box.dart';
import '../ui/i18n/i18n.dart';
import '../ui/state/cloud_actions.dart';
import '../ui/state/ui_controller.dart';
import '../ui/theme/opening_style.dart';
import 'downloads.dart';
import 'extras_host.dart';
import 'file_vault.dart';
import 'host.dart';
import 'keyring_vault.dart';
import 'mpris.dart';
import 'output_watch.dart';
import 'avatar.dart';
import 'play_on.dart';
import 'smtc.dart';
import '../src/interests.dart';
import 'together_session.dart';

/// Prefers the bundled `sqlite3_flutter_libs` symbols when linked into the
/// Flutter Linux runner (avoiding a symbol collision with system
/// `libsqlite3.so.0`), and falls back to `libsqlite3.so.0` in headless tests.
void useSystemSqlite() {
  if (!Platform.isLinux) return;
  open.overrideFor(OperatingSystem.linux, () {
    final process = DynamicLibrary.process();
    if (process.providesSymbol('sqlite3_open_v2')) return process;
    return DynamicLibrary.open('libsqlite3.so.0');
  });
}

const webRemixVersion = '1.20261201.01.00';

/// Wires the headless core, Drift profile, media engine and Breeze UI kit into
/// the app: persistence, live catalog, lyrics, AutoPlay, downloads, Together,
/// Cloud, Play On and OS media controls. Linux and Windows use the defaults;
/// a phone supplies a [BreezeHost].
class DesktopBreeze {
  final ProviderContainer container;
  final BreezeDb db;
  final BreezeUiController ui;
  final AudioEngine engine;
  final Directory dataDir;
  final Directory exportDir;
  final String deviceId;
  final Cloud cloud;
  final DownloadManager downloads;
  final LocalOfflineFiles offline;
  final Dio http;

  /// The system's password store itself, with no file to fall back to.
  final SecureStorage secrets;
  final bool _ownsHttp;
  final InnerTubeExtractor? _innerTube;
  final BreezeHost? host;
  Profile _profile;
  TogetherSession? _together;
  PlayOnRelay? _playOn;
  MprisBridge? _mpris;
  SmtcBridge? _smtc;
  final List<ProviderSubscription<Object?>> _subs = [];
  final List<StreamSubscription<Object?>> _streams = [];
  OutputWatcher? _outputs;
  Timer? _librarySave, _settingsSave, _queueSave, _profileSave, _searchDebounce;
  CancelToken _lyricsToken = CancelToken(),
      _searchToken = CancelToken(),
      _prefetchToken = CancelToken();
  String _currentQueueId = '',
      _fadedFor = '',
      _refillAnchor = '',
      _refillFailedAt = '',
      _prefetchedKey = '';
  String? _restoredId;
  Duration _restoredAt = Duration.zero;
  int _searchGeneration = 0, _lastProgressSave = 0;
  late final ListeningRecorder _listening = ListeningRecorder(_heard);
  int _lastHeardSave = 0;

  /// Library changes made by playback while a Cloud Sync is running.
  List<Library Function(Library)>? _waiting;

  /// Everything beyond plain playback: see [ExtrasHost].
  late final ExtrasHost extras = ExtrasHost(this);

  /// Breeze's own folder for downloads.
  Directory get defaultDownloads =>
      Directory('${dataDir.path}${Platform.pathSeparator}downloads');

  /// Queue entries seen last, to notice songs the listener adds.
  Timeline? _seenQueue;
  bool _steering = false;
  Timer? _steer;
  final Map<String, mk.AudioDevice> _deviceByLabel = {};

  DesktopBreeze._({
    required this.container,
    required this.db,
    required this.ui,
    required this.engine,
    required this.dataDir,
    required this.exportDir,
    required this.deviceId,
    required this.cloud,
    required this.downloads,
    required this.offline,
    required this.http,
    required this.secrets,
    required bool ownsHttp,
    InnerTubeExtractor? innerTube,
    this.host,
    required Profile profile,
  }) : _ownsHttp = ownsHttp,
       _innerTube = innerTube,
       _profile = profile;

  Catalog get catalog => container.read(catalogProvider);
  LyricsClient get lyrics => container.read(lyricsProvider);
  PodcastRepository get podcasts => container.read(podcastsProvider);
  Player get player => container.read(playerProvider);
  TogetherSession? get together => _together;
  MprisBridge? get mpris => _mpris;

  /// Opens (or creates) the persisted profile under [dataDir] and wires
  /// everything. [executor], [http], [extract] and [engine] are injectable
  /// for tests; production uses on-disk SQLite, yt-dlp → youtube_explode and
  /// the native media_kit engine.
  static Future<DesktopBreeze> boot({
    required Directory dataDir,
    required AudioEngine engine,
    Directory? exportDir,
    QueryExecutor? executor,
    Dio? http,
    ExtractAudio? extract,
    String cloudEndpoint = breezeCloudEndpoint,
    String systemLanguage = 'en',
    bool mediaControls = true,
    SecureStorage? vault,
    BreezeHost? host,
  }) async {
    await dataDir.create(recursive: true);
    final db = BreezeDb(
      executor ??
          NativeDatabase.createInBackground(
            File('${dataDir.path}${Platform.pathSeparator}breeze.db'),
            isolateSetup: useSystemSqlite,
          ),
    );
    final device = await db.state('device');
    final deviceId = device?['id'] is String
        ? device!['id'] as String
        : _randomId();
    if (device == null) await db.saveState('device', {'id': deviceId});

    final ownsHttp = http == null;
    final dio =
        http ??
        Dio(
          BaseOptions(
            connectTimeout: const Duration(seconds: 15),
            receiveTimeout: const Duration(seconds: 30),
          ),
        );
    final settings = await db.state('settings') ?? const {};
    final own = Directory('${dataDir.path}${Platform.pathSeparator}downloads');
    final offline = host != null
        ? LocalOfflineFiles(own)
        : LocalOfflineFiles.chosen(
            own,
            chosen: '${settings['downloadFolder'] ?? ''}',
            older: [
              for (final f in settings['olderDownloadFolders'] as List? ?? const [])
                if (f is String && f.isNotEmpty) f,
            ],
          );
    final innerTube = extract == null ? InnerTubeExtractor() : null;
    final rawNetwork = StreamResolver(
      extract ?? desktopExtractor(innerTube: innerTube).call,
    );
    final SourceResolver network = innerTube == null
        ? rawNetwork
        : _RefreshingResolver(rawNetwork, innerTube.invalidateSession);
    final container = ProviderContainer(
      overrides: [
        engineProvider.overrideWithValue(engine),
        dbProvider.overrideWithValue(db),
        clientVersionProvider.overrideWithValue(webRemixVersion),
        httpProvider.overrideWithValue(dio),
        podcastsProvider.overrideWithValue(PodcastRepository.desktop(dio)),
        resolverProvider.overrideWithValue(
          OfflineFirst(offline, db, network, away: () => offline.away),
        ),
      ],
    );

    final library = await db.library();
    final ui = BreezeUiController(container, initialLibrary: library);
    ui.applySettings(
      settings,
      systemLanguage: systemLanguage,
      // Phones keep the live app's Soundwave; computers surprise.
      defaultOpening: host == null ? OpeningStyle.random : OpeningStyle.wave,
      defaultLikeToDownload: host != null,
    );

    final downloads = DownloadManager(
      db: db,
      http: dio,
      network: network,
      files: offline,
      quality: () => container.read(playerProvider).quality,
      gate: host == null
          ? DownloadManager.alwaysOpen
          : () => host.downloadGate(wifiOnly: ui.wifiOnlyDownloads),
      onQueued: host == null
          ? null
          : () => host.downloadsQueued(wifiOnly: ui.wifiOnlyDownloads),
      onState: (entry, {progress, problem = '', removed = false}) {
        ui.setDownload(entry, progress: progress, problem: problem, removed: removed);
        host?.downloadChanged(entry, progress);
        if (entry.status == DownloadStatus.complete || removed) {
          _offlineArtwork(offline, entry.track, removed: removed);
        }
        // The words and their times belong to a recitation kept offline.
        if (entry.status == DownloadStatus.complete && !removed) {
          final surah = ui.surahOf(entry.track);
          if (surah != null) {
            unawaited(
              ui.quran
                  ?.keep(
                    surah,
                    currentLanguage,
                    code: entry.track.recitation?.code,
                  )
                  .catchError((Object _) {}),
            );
          }
        }
      },
    );
    const keyring = SystemKeyring();
    final file = FileVault(
      File('${dataDir.path}${Platform.pathSeparator}cloud-session.json'),
    );
    final sessions = vault ?? KeyringVault(keyring, file);
    if (vault is SystemKeyring?) {
      await moveOldSession(sessions, [keyring.all, file.all]);
    }
    final cloud = Cloud(
      dio,
      sessions,
      cloudEndpoint,
      deviceId: deviceId,
      deviceName: host?.deviceName ?? 'Breeze on ${Platform.localHostname}',
      platform: host?.platform ?? (Platform.isWindows ? 'windows' : 'linux'),
      version: host?.version ?? desktopVersion,
      notices: cloudEndpoint == breezeCloudEndpoint ? breezeCloudNotices : const [],
    );
    final app = DesktopBreeze._(
      container: container,
      db: db,
      ui: ui,
      engine: engine,
      dataDir: dataDir,
      exportDir: exportDir ?? dataDir,
      deviceId: deviceId,
      cloud: cloud,
      downloads: downloads,
      offline: offline,
      http: dio,
      secrets: vault ?? const SystemKeyring(),
      ownsHttp: ownsHttp,
      innerTube: innerTube,
      host: host,
      profile: await db.profile(),
    );
    await app._start(mediaControls: mediaControls);
    return app;
  }

  static String _randomId() {
    final r = Random.secure();
    return List.generate(16, (_) => r.nextInt(256).toRadixString(16).padLeft(2, '0')).join();
  }

  /// Lets artwork widgets use the cover saved with a download.
  static void _offlineArtwork(
    LocalOfflineFiles files,
    Track track, {
    bool removed = false,
  }) {
    final cover = files.artworkFor(track.id);
    if (!removed && cover.existsSync()) {
      // The file keeps its name when a sharper cover replaces it.
      if (BreezeArtworkBox.offline.containsKey(track.id)) {
        unawaited(FileImage(cover).evict());
      }
      BreezeArtworkBox.offline[track.id] = cover;
    } else {
      BreezeArtworkBox.offline.remove(track.id);
    }
  }

  /// The chosen speed is for podcasts; music and recitations play as recorded.
  double get _rate =>
      ui.localTrack?.kind == 'podcasts' ? ui.localPlaybackRate : 1.0;

  Future<void> _start({required bool mediaControls}) async {
    final e = engine;
    if (e is EngineControls) {
      await (e as EngineControls).setVolume(ui.localVolume);
    }
    // A phone lists its outputs itself.
    if (e is MediaKitAudioEngine && host == null) {
      _publishDevices(e);
      _streams.add(e.audioDeviceChanges.listen((_) => _publishDevices(e)));
    }
    // Android's own player levels by itself.
    if (e is MediaKitAudioEngine) {
      await e.setNormalize(ui.normalizeVolume);
      ui.onNormalizeChanged = (on) => unawaited(e.setNormalize(on));
    }
    if (e is Equalizer) {
      final combined = ui.effectiveEqBands;
      await (e as Equalizer).apply(
        combined,
        enabled: combined.any((v) => v != 0),
        bassBoost: ui.bassBoost,
        spatial: ui.spatialMode,
      );
    }
    _wireHooks();
    await extras.start();
    if (e is MediaKitAudioEngine) {
      _outputs = OutputWatcher.forPlatform(ui.outputChanged)
        ?..onSystem = () => _publishDevices(e);
      unawaited(_outputs?.start());
    }
    await _restoreQueue();

    final all = await downloads.restore(start: false);
    ui.setDownloads(all);
    for (final d in all) {
      _offlineArtwork(offline, d.track);
    }
    if (downloads.busy) unawaited(downloads.drain());
    unawaited(downloads.repairArtwork());
    await _applyRate();
    await host?.attach(this);

    _seenQueue = container.read(queueProvider);
    _subs.add(container.listen(queueProvider, (_, _) => _onQueue()));
    _streams.add(player.states.listen(_onPlayback));
    ui.addListener(_onRemote);

    cloud.onSignedOut = _signedOutElsewhere;
    unawaited(cloud.finishLogout());
    try {
      final user = await cloud.user();
      ui.setCloudUser(user);
      if (user != null) {
        unawaited(_connectPlayOn());
        unawaited(syncAvatar());
      }
    } catch (_) {}
    _accountKnown.complete();

    if (mediaControls && Platform.isLinux) {
      final mpris = MprisBridge(ui);
      if (await mpris.start()) _mpris = mpris;
    }
    if (mediaControls && Platform.isWindows) {
      final controls = SmtcBridge(ui);
      if (await controls.start()) _smtc = controls;
    }
  }

  /// Done once Breeze knows whether someone is signed in.
  final _accountKnown = Completer<void>();

  /// A sign-in QR code was opened from outside Breeze, as with the camera.
  Future<void> openSignInCode(String link) async {
    final String code;
    try {
      code = pairingCode(link);
    } on FormatException {
      return;
    }
    await _accountKnown.future;
    ui.askToApprove(code);
  }

  Future<void> _applyRate() async {
    final e = engine;
    if (e is EngineControls) await (e as EngineControls).setRate(_rate);
  }

  void _publishDevices(MediaKitAudioEngine e) {
    final cleaned = cleanAudioDevices(e.audioDevices);
    _deviceByLabel
      ..clear()
      ..addEntries([
        for (final entry in cleaned) MapEntry(entry.label, entry.device),
      ]);
    final now = _outputs;
    String id(mk.AudioDevice d) => d.name.substring(d.name.indexOf('/') + 1);
    final system = now == null
        ? null
        : cleaned
              .where(
                (c) => now.systemId.isNotEmpty
                    ? id(c.device) == now.systemId
                    : now.systemName.isNotEmpty &&
                          c.device.description == now.systemName,
              )
              .firstOrNull;
    ui.setAvailableDevices([
      'This Device',
      for (final entry in cleaned)
        // The chosen one stays, or Breeze would show another as playing.
        if (entry.label == ui.activeDeviceName ||
            entry.label == system?.label ||
            !(now?.unplugged.contains(id(entry.device)) ?? false))
          entry.label,
    ], system: system?.label ?? '');
  }

  // ---- Hooks: UI → core ----
  void _wireHooks() {
    ui
      ..quran = QuranClient(
        http,
        Directory('${dataDir.path}${Platform.pathSeparator}quran'),
        () => rootBundle.loadString(
          'assets/quran/quran-uthmani.txt',
          cache: false,
        ),
      )
      ..onCatalogSearch = _search
      ..onSearchMore = _searchMore
      ..onSearchFilter = _searchFilter
      ..onSuggest = ((query, token) => catalog.suggest(query, token: token))
      ..onRefreshHome = _refreshHome
      ..onOpenEntity = _openEntity
      ..onImportLink = _importLink
      ..onLibraryChanged = (library) {
        _librarySave?.cancel();
        _librarySave = Timer(
          const Duration(milliseconds: 300),
          () => unawaited(db.saveLibrary(library)),
        );
      }
      ..onSettingsChanged = () {
        _settingsSave?.cancel();
        _settingsSave = Timer(
          const Duration(milliseconds: 300),
          () => unawaited(db.saveState('settings', ui.settingsJson)),
        );
      }
      ..onVolumeChanged = (v) async {
        final e = engine;
        if (e is EngineControls) await (e as EngineControls).setVolume(v);
      }
      ..onClip = ((sound, volume) async {
        final e = engine;
        if (e is ClipPlayer) await (e as ClipPlayer).playClip(sound, volume);
      })
      ..onClipStop = (() async {
        final e = engine;
        if (e is ClipPlayer) await (e as ClipPlayer).stopClip();
      })
      ..onRateChanged = ((_) => _applyRate())
      ..onEqChanged =
          (
            bands,
            enabled, {
            int bassBoost = 0,
            SpatialMode spatial = SpatialMode.off,
          }) async {
            final e = engine;
            if (e is Equalizer) {
              await (e as Equalizer).apply(
                bands,
                enabled: enabled,
                bassBoost: bassBoost,
                spatial: spatial,
              );
            }
          }
      ..onSelectDevice = (name) async {
        final e = engine;
        if (host != null) return host!.selectOutput(name);
        if (e is! MediaKitAudioEngine) return;
        if (name == 'This Device') {
          final autoDev = e.audioDevices.where((d) => d.name == 'auto');
          if (autoDev.isNotEmpty) await e.setAudioDevice(autoDev.first);
          _outputs?.device = null;
          await _outputs?.refresh();
          return;
        }
        final mapped = _deviceByLabel[name];
        if (mapped != null) {
          await e.setAudioDevice(mapped);
          _outputs?.device = mapped.name;
          await _outputs?.refresh();
          return;
        }
        final match = e.audioDevices.where(
          (d) => (d.description.isEmpty ? d.name : d.description) == name,
        );
        if (match.isNotEmpty) await e.setAudioDevice(match.first);
      }
      ..onLyricsDelayChanged = (track, delay, versionId) {
        unawaited(db.saveTiming(track.id, delay, versionId));
      }
      ..onDownloadTrack = downloads.enqueue
      ..onRemoveDownload = downloads.remove
      ..onPauseDownload = downloads.pause
      ..onBrowseMode = _browseMode
      ..onPodcastPage = _podcastPage
      ..onFindShows = ((query) async => [
        for (final e in (await catalog.search(query, filter: 'podcasts')).entities)
          if ('${e['id']}'.startsWith('MPSP')) CatalogEntity.fromJson(e),
      ])
      ..onFetchFeed = ((url) async {
        if (youtubeShowOf(url) case final show?) {
          return youtubeShow(catalog, show);
        }
        final feed = await podcasts.fetch(url);
        extras.keepChapters(feed);
        return feed;
      })
      ..onStartTogether = _startTogether
      ..onJoinTogether = _joinTogether
      ..onLeaveTogether = (() async => _together?.leave())
      ..onGuestControlChanged = ((v) async => _together?.setGuestControl(v))
      ..onRemoteCommand = _relay
      ..onEditRoomQueue = ((edit) => _together?.editQueue(edit) ?? false)
      ..onReact = ((emoji) => _together?.react(emoji))
      ..onRemoveMember = ((id) => _together?.remove(id))
      ..onSkip = (() => _listening.finish(skipped: true))
      ..onTransferTo = ((id) async => _playOn?.transferTo(id))
      ..onControlDevice = ((id, command, payload) =>
          _playOn?.control(id, command, payload))
      ..onBringHere = ((id) => _playOn?.bringHere(id))
      ..onPickAvatar = _pickAvatar
      ..onKeepAvatar = _keepAvatar
      ..onAvatarChanged = (() => unawaited(_accountChanged()))
      ..onAccountShown = checkAccount
      ..onAccountChanged = (() => unawaited(_accountChanged()))
      ..startPositionFor = _startPosition
      ..cloud = _DesktopCloud(this);
  }

  Duration _startPosition(Track track) {
    if (track.id == _restoredId) {
      _restoredId = null;
      return _restoredAt;
    }
    return track.kind == 'podcasts' ? _profile.resume(track.id) : Duration.zero;
  }

  static final _videoIntentPattern = RegExp(
    r'\b(cover|karaoke|live|acoustic|remix|slowed|sped\s*up|nightcore|instrumental|mashup|version|video)\b|カバー|歌ってみた|演奏',
    caseSensitive: false,
  );

  Future<void> _search(String query, Scope scope) async {
    if (scope == Scope.library) return;
    final gen = ++_searchGeneration;
    _searchDebounce?.cancel();
    _searchToken.cancel();
    // Asked for before, such as after deleting a letter: nothing to send.
    if (_searched[query] case final known?) {
      _searchNext = known.next;
      _searchedFor = query;
      return ui.setSearchResults(
        hasMore: known.next != null,
        tracks: known.tracks,
        entities: known.entities,
        best: known.best,
      );
    }
    // YouTube said no a moment ago: only the listener's own "try again" asks
    // once more, not every letter typed.
    if (_refused.isRunning &&
        _refused.elapsed < const Duration(seconds: 45) &&
        query != _refusedFor) {
      _refusedFor = query;
      return ui.setSearchResults(
        tracks: const [],
        entities: const [],
        error: searchRefused,
      );
    }
    ui.setSearchResults(loading: true);
    final done = Completer<void>();
    // Suggestions answer at once; the full search is three requests, so it
    // waits until the typing stops.
    _searchDebounce = Timer(const Duration(milliseconds: 550), () async {
      final token = _searchToken = CancelToken();
      try {
        final wantsVideos = _videoIntentPattern.hasMatch(query);
        final songs = catalog.search(query, token: token);
        final overview = catalog
            .overview(query, token: token)
            .catchError((Object _) => emptyOverview);
        final videos = catalog
            .search(query, filter: 'videos', token: token)
            .catchError((Object _) => _emptyPage);
        final songPage = await songs;
        final found = await overview;
        final videoPage = await videos;
        if (gen != _searchGeneration) return;
        final topTrack = found.top;

        // A search for a video keeps YouTube's order, videos first.
        final merged = wantsVideos
            ? [
                ...{
                  for (final t in [
                    ?topTrack,
                    ...videoPage.tracks.take(10),
                    ...songPage.tracks,
                    ...videoPage.tracks.skip(10),
                  ])
                    t.id: t,
                }.values,
              ]
            : withPopularVideos(
                query,
                rankSongs(query, songPage.tracks, top: topTrack),
                videoPage.tracks,
              );
        _searchNext = songPage.continuation;
        _searchedFor = query;
        _refused.stop();
        final entities = [
          for (final e in found.artists.take(4))
            CatalogEntity.fromJson({...e, 'kind': 'artist'}),
          for (final e in found.albums.take(8))
            CatalogEntity.fromJson({...e, 'kind': 'album'}),
        ];
        if (merged.isNotEmpty) {
          if (_searched.length >= 20) _searched.remove(_searched.keys.first);
          _searched[query] = (
            tracks: merged,
            entities: entities,
            best: found.best,
            next: _searchNext,
          );
        }
        ui.setSearchResults(
          hasMore: _searchNext != null,
          tracks: merged,
          entities: entities,
          best: found.best,
        );
      } catch (e) {
        if (gen == _searchGeneration && !token.isCancelled) {
          final refused =
              e is DioException &&
              const [403, 429].contains(e.response?.statusCode);
          if (refused) {
            _refusedFor = query;
            _refused
              ..reset()
              ..start();
          }
          ui.setSearchResults(
            tracks: const [],
            entities: const [],
            error: refused ? searchRefused : '$e',
          );
        }
      } finally {
        if (!done.isCompleted) done.complete();
      }
    });
    return done.future;
  }

  String? _searchNext;
  String _searchedFor = '', _refusedFor = '';
  final _refused = Stopwatch();

  /// The latest searches, for this run only.
  final _searched =
      <
        String,
        ({
          List<Track> tracks,
          List<CatalogEntity> entities,
          String best,
          String? next,
        })
      >{};

  /// Where each filter of the search on the screen goes on.
  final _filterNext = <String, String?>{};
  CancelToken _filterToken = CancelToken();
  String _filteredFor = '';

  /// Artists, albums, playlists or videos only: asked when the filter is
  /// chosen, never while typing.
  Future<void> _searchFilter(String query, String filter, bool more) async {
    if (query != _filteredFor) {
      _filterToken.cancel();
      _filterToken = CancelToken();
      _filteredFor = query;
    }
    final token = _filterToken;
    final before = more
        ? ui.filterPage(filter)?.items ?? const <Object>[]
        : const <Object>[];
    try {
      final pages = await Future.wait([
        catalog.search(
          query,
          filter: filter,
          continuation: more ? _filterNext[filter] : null,
          token: token,
        ),
        // YouTube Music's own are few, and no reason to show nothing.
        if (filter == 'playlists' && !more)
          catalog
              .search(query, filter: 'listener playlists', token: token)
              .catchError((Object _) => _emptyPage),
      ]);
      if (token.isCancelled) return;
      final seen = {
        for (final o in before) o is Track ? o.id : (o as CatalogEntity).id,
      };
      final found = <Object>[
        for (final page in pages) ...[
          if (filter == 'videos')
            for (final t in page.tracks)
              if (seen.add(t.id)) t,
          if (filter != 'videos')
            for (final e in page.entities)
              if (seen.add('${e['id']}'))
                CatalogEntity.fromJson({
                  ...e,
                  'kind': filter.substring(0, filter.length - 1),
                }),
        ],
      ];
      final next = _filterNext[filter] = pages.last.continuation;
      ui.setFilterResults(
        query,
        filter,
        [...before, ...found],
        hasMore: next != null && found.isNotEmpty,
      );
    } catch (e) {
      if (token.isCancelled) return;
      final refused =
          e is DioException && const [403, 429].contains(e.response?.statusCode);
      ui.setFilterResults(
        query,
        filter,
        before,
        // What is there stays; scrolling does not ask forever.
        error: before.isNotEmpty ? null : (refused ? searchRefused : '$e'),
      );
    }
  }

  /// The next songs of the search on the screen.
  Future<void> _searchMore() async {
    final gen = _searchGeneration;
    final known = {for (final t in ui.catalogTracks) t.id};
    final more = <Track>[];
    try {
      // YouTube sometimes repeats a page it already sent.
      for (var i = 0; i < 3 && more.isEmpty && _searchNext != null; i++) {
        final page = await catalog.search(
          _searchedFor,
          continuation: _searchNext,
          token: _searchToken,
        );
        if (gen != _searchGeneration) return;
        _searchNext = page.tracks.isEmpty ? null : page.continuation;
        more.addAll(page.tracks.where((t) => known.add(t.id)));
      }
    } catch (_) {
      // What is on the screen stays; scrolling again asks once more.
      if (gen != _searchGeneration) return;
      await Future<void>.delayed(const Duration(seconds: 2));
      return;
    }
    ui.addSearchResults(more, hasMore: more.isNotEmpty && _searchNext != null);
  }

  static const CatalogPage _emptyPage = (
    tracks: <Track>[],
    entities: <Json>[],
    continuation: null,
  );

  /// Podcast topics search episodes; Quran searches public recitations.
  Future<List<Track>> _browseMode(String query, String mode) async {
    final podcasts = mode == 'podcasts';
    final page = await catalog.search(
      podcasts || query.contains('Quran') ? query : '$query Quran recitation',
      filter: podcasts ? 'episodes' : 'videos',
    );
    return [
      for (final track in page.tracks)
        if (track.kind == mode)
          track
        else if (!podcasts)
          Track.fromJson({...track.toJson(), 'kind': mode}),
    ];
  }

  /// Songs of the picked artists and styles, taking turns.
  Future<List<Track>> _interestSongs(Library library) async {
    final now = DateTime.now();
    final queries = interestQueries(
      library,
      day: tasteDay(now),
    );
    final lists = await Future.wait([
      for (final q in queries)
        catalog
            .search(q)
            .then((page) => extras.allowed(page.tracks))
            .catchError((Object _) => <Track>[]),
    ]);
    return suggestionOrder([
      for (var i = 0; i < 10; i++)
        for (final list in lists)
          if (i < list.length &&
              list[i].kind == 'music' &&
              !library.excluded(list[i].id))
            list[i],
    ], library);
  }

  late final _similarShows = SimilarShows(
    http,
    country: () {
      final region = ui.musicRegion;
      final here = (region == autoRegion ? BreezeRadio.homeCountry() : region)
          .toLowerCase();
      return RegExp(r'^[a-z]{2}$').hasMatch(here) ? here : 'us';
    },
  );

  /// What YouTube Music suggests to everyone, below what fits this listener.
  Future<List<CatalogSection>> _podcastPage() async {
    final now = DateTime.now(), library = ui.library;
    final known = tasteShows(library, now: now.millisecondsSinceEpoch);
    final turns = tasteTurns(known, tasteDay(now));
    Object? failed;
    final everyone = catalog.podcasts().catchError((Object e) {
      failed = e;
      return <CatalogSection>[];
    });
    final similar = await Future.wait([
      for (final show in turns)
        _similarShows.like(show).catchError((Object _) => <CatalogEntity>[]),
    ]);
    final page = await everyone, shown = <String>{};
    final mine = [
      for (final (i, shows) in similar.indexed)
        if ([
              for (final s in shows)
                if (!tasteKnows(known, s.title) && shown.add(s.id)) s,
            ].take(20).toList()
            case final list when list.length > 3)
          CatalogSection(
            t('Because you listen to {name}', {'name': turns[i]}),
            const [],
            list,
          ),
    ];
    if (failed != null && mine.isEmpty) throw failed!;
    return [...mine, ...page];
  }

  Future<void> _refreshHome() async {
    final library = ui.library, now = DateTime.now(), day = tasteDay(now);
    final artists = tasteArtists(
      library,
      now: now.millisecondsSinceEpoch,
      skip: ui.recites,
    );
    final turns = tasteTurns(tasteLoved(artists), day);
    final radios = <String, Future<List<Track>>>{};
    Future<List<Track>> like(Track song) =>
        radios[song.id] ??= _radio(song).catchError((Object _) => <Track>[]);
    final region = ui.musicRegion, chosen = region != autoRegion;
    catalog.region = chosen ? region : 'US';
    final results = await Future.wait<Object?>([
      Future.wait([
        for (final song in tasteSeeds(artists, day)) like(song),
      ]),
      catalog.home().catchError((Object _) => <CatalogSection>[]),
      catalog.genres().catchError((Object _) => <CatalogEntity>[]),
      _interestSongs(library).catchError((Object _) => <Track>[]),
      Future.wait([for (final a in turns) like(tasteSong(a, day + 1))]),
      if (chosen) catalog.charts(region).then<Object?>((c) => c).catchError((Object _) => null),
    ]);
    final charts = results.length > 5
        ? results[5] as ({List<Track> songs, List<CatalogEntity> artists})?
        : null;
    final country = t(
      musicCountries.where((c) => c.$1 == region).firstOrNull?.$2 ?? '',
    );
    final popular = [
      for (final t in charts?.songs ?? const <Track>[])
        if (!library.excluded(t.id)) t,
    ];
    final radio = tasteMix(results[0] as List<List<Track>>, library);
    final home = results[1] as List<CatalogSection>;
    final genres = results[2] as List<CatalogEntity>;
    final forYou = suggestionOrder(
      radio.where((t) => !library.excluded(t.id)),
      library,
    );
    final shown = {for (final t in forYou.take(20)) t.id};
    final because = <CatalogSection>[];
    for (final (i, list) in (results[4] as List<List<Track>>).indexed) {
      final songs = suggestionOrder(
        tasteOthers(list, turns[i].name, library, shown),
        library,
      ).take(25).toList();
      if (songs.length < 4) continue;
      shown.addAll(songs.map((t) => t.id));
      because.add(
        CatalogSection(
          t('Because you listen to {name}', {'name': turns[i].name}),
          songs,
          const [],
        ),
      );
    }
    final known = {...shown, for (final t in forYou) t.id};
    final picked = [
      for (final t in results[3] as List<Track>)
        if (known.add(t.id)) t,
    ];
    if (radio.isEmpty && home.isEmpty && genres.isEmpty && picked.isEmpty) {
      throw StateError(t('Could not load this page.'));
    }
    ui.setHome(
      sections: [
        if (forYou.isNotEmpty) CatalogSection(t('For you'), forYou, const []),
        ...because,
        if (picked.isNotEmpty)
          CatalogSection(t('Your interests'), picked, const []),
        if (popular.isNotEmpty)
          CatalogSection(
            t('Popular in {country}', {'country': country}),
            popular,
            const [],
          ),
        if (charts != null && charts.artists.isNotEmpty)
          CatalogSection(
            t('Top artists in {country}', {'country': country}),
            const [],
            charts.artists,
          ),
        ...home,
      ],
      // What is at home there comes first.
      genres: [
        for (final e in genres)
          if (isLocalGenre(e.title, region)) e,
        for (final e in genres)
          if (!isLocalGenre(e.title, region)) e,
      ],
    );
  }

  Future<void> _openEntity(CatalogEntity e) async {
    final id = e.id;
    final Object page = switch (e.kind) {
      EntityKind.genre when id == animeGenre.id => [
        for (final s in await catalog.animePage())
          CatalogSection(t(s.title), s.tracks, s.entities),
      ],
      EntityKind.genre => await catalog.genre(e),
      EntityKind.album => await catalog.album(id),
      EntityKind.artist => await catalog.artist(id),
      EntityKind.playlist => await catalog.playlist(id),
      EntityKind.other when id.startsWith('MPRE') || id.startsWith('OLAK') =>
        await catalog.album(id),
      EntityKind.other when id.startsWith('UC') => await catalog.artist(id),
      EntityKind.other when id.startsWith('FEmusic_moods') =>
        await catalog.genre(e),
      _ => await catalog.playlist(id),
    };
    ui.showDetail(e, page);
  }

  Future<void> _importLink(String text) async {
    final link = parseYouTubeUrl(text);
    if (link.playlist != null && !link.playlist!.startsWith('RD')) {
      ui.openEntity(CatalogEntity(
        link.playlist!,
        t('Imported playlist'),
        kind: EntityKind.playlist,
      ));
      return;
    }
    if (link.video != null) {
      final track = await catalog.video(link.video!);
      if (track == null) throw StateError('Unavailable video');
      await ui.playTrack(track);
      return;
    }
    throw const FormatException('Not a YouTube link');
  }

  // ---- Together ----
  String get _displayName {
    final custom = ui.displayProfileName;
    if (custom.isNotEmpty) return custom;
    return host?.displayName ?? 'Breeze Desktop';
  }

  Future<Uint8List?> _pickAvatar() async {
    String? chosen;
    if (host != null) {
      chosen = await host!.pickImage();
    } else if (Platform.isLinux) {
      for (final (bin, args) in const [
        (
          'kdialog',
          [
            '--getopenfilename',
            '.',
            'Images (*.png *.jpg *.jpeg *.webp *.gif)|Image files',
          ],
        ),
        (
          'zenity',
          [
            '--file-selection',
            '--title=Choose Profile Picture',
            '--file-filter=Images | *.png *.jpg *.jpeg *.webp *.gif',
          ],
        ),
      ]) {
        try {
          final res = await Process.run(bin, args);
          if (res.exitCode == 0) {
            final p = '${res.stdout}'.trim();
            if (p.isNotEmpty) {
              chosen = p;
              break;
            }
          } else if (res.exitCode == 1) {
            return null; // user cancelled native dialog
          }
        } catch (_) {}
      }
    } else if (Platform.isWindows) {
      try {
        final res = await Process.run('powershell', const [
          '-NoProfile',
          '-STA',
          '-Command',
          r"Add-Type -AssemblyName System.Windows.Forms; "
              r"$d = New-Object System.Windows.Forms.OpenFileDialog; "
              r"$d.Filter = 'Images|*.png;*.jpg;*.jpeg;*.webp;*.gif'; "
              r"if ($d.ShowDialog() -eq 'OK') { Write-Output $d.FileName }",
        ]);
        if (res.exitCode == 0) {
          final p = '${res.stdout}'.trim();
          if (p.isNotEmpty) chosen = p;
        }
      } catch (_) {}
    }
    if (chosen == null || chosen.isEmpty) return null;
    final src = File(chosen);
    if (!await src.exists()) return null;
    if (await src.length() > 5 << 20) {
      throw const FormatException('Pick a picture under 5 MB.');
    }
    return src.readAsBytes();
  }

  /// Keeps a picture in Breeze's own folder, in place of the one before.
  Future<String> _keepAvatar(List<int> png) async {
    final dest = File(
      '${dataDir.path}${Platform.pathSeparator}avatar-${DateTime.now().microsecondsSinceEpoch}.png',
    );
    await dest.writeAsBytes(png, flush: true);
    try {
      await for (final f in dataDir.list()) {
        if (f is File &&
            f.uri.pathSegments.last.startsWith('avatar-') &&
            f.path != dest.path) {
          unawaited(f.delete().catchError((Object _) => f));
        }
      }
    } catch (_) {}
    return dest.path;
  }

  Future<void>? _avatarSync;

  /// Sends the name and picture chosen here to the account, or brings those
  /// chosen on another device. What fails is tried again at the next start.
  Future<void> syncAvatar() => _avatarSync ??= _syncAvatar()
      .catchError((Object _) {})
      .whenComplete(() => _avatarSync = null);

  /// One that is running may have asked before the change, so it asks again.
  Future<void> _accountChanged() async {
    await _avatarSync;
    if (_disposing == null) await syncAvatar();
  }

  Future<void> _syncAvatar() async {
    final id = ui.cloudUser?['id'];
    if (id == null) return;
    String? address(Json reply) {
      final user = object(reply['user']);
      if (user['id'] != id || ui.cloudUser?['id'] != id) return null;
      ui.setCloudUser(user);
      return '${user['avatarUrl'] ?? ''}';
    }

    while (ui.namePending) {
      final name = ui.profileName;
      final Json reply;
      try {
        reply = await cloud.username('$id', name);
      } on CloudError catch (e) {
        // Not one the account can have. Anything else is tried again.
        if (e.status != 400 && e.status != 422) rethrow;
        if (ui.profileName != name) continue;
        ui
          ..setSyncedName(here: true)
          ..showToast(t('Your account could not take this name.'));
        break;
      }
      if (ui.cloudUser?['id'] != id) return;
      // Another one may have been chosen meanwhile.
      if (ui.profileName != name) continue;
      if (reply['cooldown'] == true) {
        ui
          ..setSyncedName(here: true)
          ..showToast(
            t('Your account name can change once every 30 days. For now, the new one shows only on this device.'),
          );
        break;
      }
      if (address(reply) == null) return;
      ui.setSyncedName();
    }
    while (ui.avatarPending) {
      final path = ui.profileAvatarPath;
      final url = address(
        path == null
            ? await cloud.removeAvatar()
            : await cloud.setAvatar(
                await smallAvatar(await File(path).readAsBytes()),
              ),
      );
      if (url == null) return;
      // Another one may have been chosen meanwhile.
      if (ui.profileAvatarPath == path) {
        return ui.setSyncedAvatar(path, path == null ? '' : url);
      }
    }
    final url = address(await cloud.me());
    if (url == null || ui.avatarPending) return;
    if (cloud.keepsAvatar(url)) {
      if (url == ui.syncedAvatar) return;
      final bytes = await cloud.avatar(url);
      if (ui.cloudUser?['id'] != id || ui.avatarPending) return;
      ui.setSyncedAvatar(await _keepAvatar(bytes), url);
    } else if (ui.syncedAvatar.isNotEmpty) {
      ui.setSyncedAvatar(null, '');
    }
  }

  /// The listener's own queue while a room plays something else.
  ({Timeline queue, Duration at})? _own;
  Future<void>? _givingBack;

  ({Timeline queue, Duration at})? _queueNow() {
    final tl = container.read(queueProvider), track = tl.current?.track;
    if (track == null) return null;
    return (
      queue: tl,
      at: player.state.track != null
          ? player.state.position
          : track.id == _restoredId
          ? _restoredAt
          : Duration.zero,
    );
  }

  /// Friends choose the music of a room that starts fresh, so nothing in it is
  /// learned from.
  Future<void> _startFresh() async {
    _listening.sample();
    _own = _queueNow();
    ui.learning = false;
    container
        .read(queueProvider.notifier)
        .replace(
          Timeline(const [], autoplay: container.read(queueProvider).autoplay),
        );
    await player.clear();
  }

  /// Radio stations cannot be shared with a room, so they leave the queue.
  Future<void> _dropLive() async {
    final queue = container.read(queueProvider);
    final rest = queue.withoutLive();
    if (identical(rest, queue)) return;
    container.read(queueProvider.notifier).replace(rest);
    if (player.state.track?.live ?? false) await player.clear();
  }

  /// A host who started with a new queue gets the own one back, as guests do.
  void _roomClosed() {
    _together = null;
    final own = _own;
    _own = null;
    if (own == null || _disposing != null) return;
    _givingBack = _show(own.queue, own.at);
  }

  /// Shows [queue] ready to go on [at] that moment, but plays nothing yet.
  Future<void> _show(Timeline queue, Duration at) {
    final track = queue.current!.track;
    ui.learning = true;
    _currentQueueId = queue.current!.queueId;
    _restoredId = track.id;
    _restoredAt = at;
    container.read(queueProvider.notifier).replace(queue);
    _findLyrics(track);
    return player.clear();
  }

  Future<void> _startTogether(bool guestsCanControl) async {
    await _together?.leave();
    await _givingBack;
    _together = await TogetherSession.host(
      cloud,
      container,
      ui,
      name: _displayName,
      guestsCanControl: guestsCanControl,
      fresh: ui.togetherFresh,
      onReady: ui.togetherFresh ? _startFresh : _dropLive,
      onClosed: _roomClosed,
    );
  }

  Future<void> _joinTogether(String code) async {
    await _together?.leave();
    await _givingBack;
    _own = _queueNow();
    try {
      _together = await TogetherSession.join(
        cloud,
        container,
        ui,
        code: code,
        name: _displayName,
        onClosed: _roomClosed,
        // The friends' picks teach nothing here either. Likes still count.
        onFresh: () {
          _listening.sample();
          ui.learning = false;
        },
      );
    } catch (_) {
      _own = null;
      rethrow;
    }
  }

  Future<bool> _relay(String command, Json payload) async {
    final room = _together;
    if (room == null || room.hosting) return false;
    if (room.reconnecting) {
      ui.showToast(t('Reconnecting…'));
    } else if (!room.relay(command, payload)) {
      ui.showToast(t('Playback control is limited to the host.'));
    }
    return true;
  }

  Future<void> _connectPlayOn() async {
    final relay = _playOn ??= PlayOnRelay(cloud, container, ui);
    try {
      await relay.connect();
    } catch (_) {
      ui.setRemoteDevices(const []);
    }
  }

  /// Another device signed this one out. The library here stays.
  void _signedOutElsewhere() {
    if (_disposing != null) return;
    _signedOut(message: t('This device was signed out of Breeze Cloud.'));
  }

  void _signedOut({String? message}) {
    unawaited(_playOn?.close());
    final picture = ui.profileAvatarPath;
    ui.signedOut(message: message);
    if (picture != null &&
        File(picture).parent.path == dataDir.path &&
        File(picture).uri.pathSegments.last.startsWith('avatar-')) {
      unawaited(File(picture).delete().then((_) {}, onError: (Object _) {}));
    }
  }

  /// Asks the server whether this device is still signed in, and brings a
  /// picture chosen elsewhere. Another device may have signed it out.
  void checkAccount() {
    if (ui.cloudUser == null || _disposing != null) return;
    _playOn?.wake();
    unawaited(syncAvatar());
  }

  // ---- Core → UI: track changes, AutoPlay, crossfade, progress ----
  void _onQueue() {
    if (_disposing != null) return;
    final tl = container.read(queueProvider);
    final current = tl.current;
    if (current == null && _currentQueueId.isNotEmpty) {
      _currentQueueId = '';
      _lyricsToken.cancel();
      ui.setLyrics(null);
    }
    if (current != null && current.queueId != _currentQueueId) {
      _currentQueueId = current.queueId;
      _fadedFor = '';
      _trackChanged(current.track);
      unawaited(_applyRate());
    }
    _watchAdditions(tl);
    _maybeRefill(tl);
    extras.onQueue(tl);
    _queueSave?.cancel();
    _queueSave = Timer(const Duration(seconds: 1), () => unawaited(_saveQueue()));
  }

  void _trackChanged(Track track) {
    if (_together == null) ui.learning = true;
    if (ui.learning) _changeLibrary((l) => l.recordPlay(track));
    if (ui.remote == null) _findLyrics(track);
  }

  /// The controlled device's song whose lyrics are shown.
  String? _remoteTrack;

  /// Lyrics follow the player: onto the controlled device, and back.
  void _onRemote() {
    final id = ui.remote == null ? null : ui.currentTrack?.id ?? '';
    if (id == _remoteTrack) return;
    _remoteTrack = id;
    final track = ui.currentTrack;
    if (track != null) return _findLyrics(track);
    _lyricsToken.cancel();
    ui.setLyrics(null);
  }

  /// The queue entry whose lyrics were asked for again by its played length,
  /// that length, and how often. The first length a player tells may be wrong.
  ({String? id, int length, int times}) _remeasured = (
    id: null,
    length: 0,
    times: 0,
  );

  /// [length], in seconds, is what the player measured, where that differs
  /// from what the catalogue said.
  void _findLyrics(Track track, {num? length}) {
    _lyricsToken.cancel();
    final token = _lyricsToken = CancelToken();
    ui.setLyrics(null);
    if (track.kind != 'music') return;
    unawaited(() async {
      try {
        final timing = await db.timing(track.id);
        final found = await lyrics.lookup(
          length == null
              ? track
              : Track.fromJson({...track.toJson(), 'duration': length}),
          delay: timing?['delay'] as num? ?? 0,
          versionId: timing?['versionId'] as int? ?? 0,
          token: token,
        );
        if (!token.isCancelled) ui.setLyrics(found);
      } catch (_) {
        if (!token.isCancelled) ui.setLyrics(null);
      }
    }());
  }

  /// Changes from playback wait for a running sync, which must not find the
  /// library different from the one it started with.
  void _changeLibrary(
    Library Function(Library) change, {
    bool persist = true,
    bool quiet = false,
  }) {
    final waiting = _waiting;
    if (waiting != null) return waiting.add(change);
    ui.replaceLibrary(change(ui.library), persist: persist, quiet: quiet);
  }

  /// A song this Breeze found, but something else played: an Echo.
  void heardElsewhere(
    Track track, {
    double seconds = 0,
    bool started = false,
    bool completed = false,
  }) {
    if (started && ui.learning) _changeLibrary((l) => l.recordPlay(track));
    _heard(track, seconds: seconds, started: started, completed: completed);
    if (ui.cloudUser == null || !ui.learning || _disposing != null) return;
    // Nobody holds this phone to press "Sync now".
    _elsewhereSync ??= Timer(elsewhereSyncDelay, () {
      _elsewhereSync = null;
      // Offline or signed out: the next song tries again.
      if (ui.cloudUser != null) syncLibrary().ignore();
    });
  }

  Timer? _elsewhereSync;

  /// Several reports of one song become one sync.
  static Duration elsewhereSyncDelay = const Duration(minutes: 1);

  /// Songs of this listener's taste for an Echo, see [AlexaTaste].
  late final alexaTaste = AlexaTaste(
    library: () => ui.library,
    radio: catalog.radio,
    search: (query) async => (await catalog.search(query)).tracks,
    popular: () async {
      final region = ui.musicRegion;
      return (await catalog.charts(
        region == autoRegion ? BreezeRadio.homeCountry() : region,
      )).songs;
    },
    allowed: extras.allowed,
    skip: ui.recites,
  );

  void _heard(
    Track track, {
    double seconds = 0,
    bool started = false,
    bool skipped = false,
    bool completed = false,
  }) {
    if (!ui.learning) return;
    extras.heard(track, seconds: seconds, started: started);
    final now = DateTime.now().millisecondsSinceEpoch;
    final save = skipped || completed || now - _lastHeardSave > 60000;
    if (save) _lastHeardSave = now;
    _changeLibrary(
      (l) => l.recordListening(
        track,
        seconds: seconds,
        started: started,
        skipped: skipped,
        completed: completed,
        now: now,
      ),
      persist: save,
      quiet: true, // Only the counts change.
    );
  }

  /// Runs a Cloud Sync on everything heard so far.
  Future<void> syncLibrary() async {
    if (_waiting != null) return;
    _listening.sample();
    final waiting = _waiting = [];
    try {
      _librarySave?.cancel();
      await db.saveLibrary(ui.library);
      ui.replaceLibrary(
        await LibrarySync(cloud, db).sync(DateTime.now().millisecondsSinceEpoch),
      );
    } finally {
      _waiting = null;
      if (waiting.isNotEmpty && _disposing == null) {
        _changeLibrary((l) => waiting.fold(l, (l, change) => change(l)));
      }
    }
  }

  /// Songs the listener adds move the suggestions on to follow the last of
  /// them: after a pause, so several additions become one change.
  void _watchAdditions(Timeline tl) {
    final before = _seenQueue;
    _seenQueue = tl;
    final suggested = tl.suggestions.firstOrNull, anchor = tl.anchor;
    if (!tl.autoplay ||
        suggested == null ||
        anchor == null ||
        suggested.chain == Autoplay.chainOf(anchor)) {
      _stopSteering();
      return;
    }
    if (before == null ||
        before.current?.queueId != tl.current?.queueId ||
        before.anchor?.queueId == anchor.queueId) {
      return;
    }
    final known = {for (final e in before.entries) e.queueId};
    if (tl.manual.any((e) => e.chain.isEmpty && !known.contains(e.queueId))) {
      _steerSoon();
    }
  }

  void _steerSoon() {
    _steering = true;
    _steer?.cancel();
    _steer = Timer(Autoplay.steerDelay, () {
      final tl = container.read(queueProvider);
      if (_steering) tl.loading ? _steerSoon() : _suggest(tl);
    });
  }

  void _stopSteering() {
    _steering = false;
    _steer?.cancel();
  }

  void _maybeRefill(Timeline tl) {
    final anchor = tl.anchor;
    // Turned on again, it looks for songs again.
    if (!tl.autoplay) _refillAnchor = '';
    if (anchor == null || !tl.autoplay || tl.loading) return;
    // Nothing chosen is left before the suggestions: they move on right away.
    if (_steering && tl.manual.isEmpty) return _suggest(tl);
    if (tl.upcoming.length >= 3 ||
        anchor.queueId == _refillAnchor &&
            (_refillFailedAt.isEmpty ||
                _refillFailedAt == tl.current?.queueId)) {
      return;
    }
    _suggest(tl);
  }

  void _suggest(Timeline tl) {
    final anchor = tl.anchor, steer = _steering;
    _stopSteering();
    if (anchor == null ||
        !tl.autoplay ||
        (_together != null && !_together!.hosting) ||
        anchor.track.source != 'youtube') {
      return;
    }
    _refillAnchor = anchor.queueId;
    // Counts as failed until songs arrive, so the next track tries again.
    _refillFailedAt = tl.current?.queueId ?? '';
    unawaited(
      container
          .read(queueProvider.notifier)
          .suggest(Autoplay(_radio), ui.library, steer: steer)
          .then((fits) {
            if (_disposing != null) return;
            if (container.read(queueProvider).suggestions.isNotEmpty) {
              _refillFailedAt = '';
            }
            // The queue changed while looking: these suggestions still have
            // to move on.
            if (steer && !fits) _steerSoon();
          })
          .catchError((Object _) {}),
    );
  }

  /// Similar songs, without what the listener blocked.
  Future<List<Track>> _radio(Track seed) async =>
      extras.allowed(await catalog.radio(seed));

  /// How many songs were skipped since one last played.
  int _skippedInARow = 0;

  /// Whether there is a connection at all. Replaced in tests.
  Future<bool> Function() online = () async {
    try {
      final socket = await Socket.connect(
        'www.youtube.com',
        443,
        timeout: const Duration(seconds: 4),
      );
      socket.destroy();
      return true;
    } catch (_) {
      return false;
    }
  };

  /// [state]'s song could not be played: goes on with the next one, so nobody
  /// has to pick up the phone on the road. Without a connection, or after
  /// several in a row, only a downloaded one is worth trying. Not in a room,
  /// where everyone hears the same, and never away from a radio station.
  Future<void> _couldNotPlay(PlaybackState state) async {
    final track = state.track!, error = state.error;
    final connected = error is NotPlayable || await online();
    // Something else was started meanwhile.
    if (_disposing != null || !identical(state, player.state)) return;
    final tl = container.read(queueProvider), at = tl.current;
    if (at?.track.id != track.id || track.live) return;
    final inRoom = _together != null;
    final ahead = [
      ...tl.upcoming,
      if (ui.localRepeatMode == BreezeRepeatMode.all)
        ...tl.entries.take(tl.index),
    ];
    final next = inRoom
        ? null
        // Another surah is no stand-in for the one that was chosen.
        : connected && track.recitation != null
        ? null
        : connected && _skippedInARow < 5
        ? ahead.firstOrNull
        : ahead.where((e) => ui.isAvailableOffline(e.track.id)).firstOrNull;
    final forGood = error is NotPlayable && !error.forNow;
    final title = {'title': track.title};
    ui.showToast(
      next == null
          ? !connected
                ? t('No connection. Try again when you are back online.')
                : forGood
                ? t(
                    'YouTube doesn’t let Breeze play this one. Try another version.',
                  )
                : t('This could not be played right now. Try again later.')
          : !connected
          ? t('No connection. Playing your next download.')
          : forGood
          ? t('Skipped {title}. YouTube doesn’t let Breeze play it.', title)
          : t('Skipped {title}. It could not be played right now.', title),
      stays: const Duration(seconds: 6),
      action: inRoom
          ? null
          : (
              label: t('Try again'),
              run: () {
                final queue = container.read(queueProvider);
                if (queue.entries.any((e) => e.queueId == at!.queueId)) {
                  unawaited(ui.selectQueueEntry(at!.queueId));
                }
              },
            ),
    );
    if (next == null) return;
    _skippedInARow++;
    await container.read(queueProvider.notifier).select(next.queueId);
  }

  void _onPlayback(PlaybackState state) {
    _listening.observe(state);
    final track = state.track;
    final tl = container.read(queueProvider);
    extras.onPlayback(state, tl);
    if (track == null) return;
    if (state.phase == Phase.playing) ui.offerGlassHint();
    if (state.phase == Phase.playing) _skippedInARow = 0;
    if (state.phase == Phase.failed && state.error != null) {
      unawaited(_couldNotPlay(state));
    }
    // Lyrics are matched by length, so a song listed without one, or with
    // another edition's, is looked up again once the player has measured it.
    final length = state.duration.inSeconds;
    final asked = _remeasured.id == tl.current?.queueId ? _remeasured : null;
    if (track.kind == 'music' &&
        // The song before may still report after the queue has moved on.
        track.id == tl.current?.track.id &&
        ui.remote == null &&
        state.phase == Phase.playing &&
        length > 0 &&
        (length - (asked?.length ?? track.duration)).abs() > 3 &&
        // Some players report double the length of certain streams.
        (track.duration <= 0 || length < track.duration * 1.8) &&
        (asked?.times ?? 0) < 3) {
      _remeasured = (
        id: tl.current?.queueId,
        length: length,
        times: (asked?.times ?? 0) + 1,
      );
      _findLyrics(track, length: length);
    }
    // A queue saved from last time changes nothing when it starts playing.
    if (state.phase == Phase.playing) _maybeRefill(tl);
    // Warm up the next track's stream URL once the current track is flowing,
    // matching the Windows/Electron desktop player's instant-next prefetch.
    if (state.phase == Phase.playing && tl.upcoming.isNotEmpty) {
      final next = tl.upcoming.first.track;
      final key = '${next.id}:${player.quality.name}';
      if (next.source == 'youtube' && key != _prefetchedKey) {
        _prefetchedKey = key;
        _prefetchToken.cancel();
        final token = _prefetchToken = CancelToken();
        unawaited(
          container
              .read(resolverProvider)
              .resolve(next, player.quality, token)
              .catchError((Object _) => AudioSource(Uri())),
        );
      }
    }
    // Crossfade into the next track before this one ends: music only, never
    // when repeating one song, in a Together room, or before sleep.
    final fade = ui.crossfadeSeconds;
    // On phones a skip is always immediate; only this transition blends.
    if (host != null) player.crossfade = Duration.zero;
    if (fade > 0 &&
        state.phase == Phase.playing &&
        track.duration >= fade * 3 &&
        tl.upcoming.isNotEmpty &&
        track.kind == 'music' &&
        tl.upcoming.first.track.kind == 'music' &&
        _together == null &&
        !player.sleepsAtEnd &&
        ui.localRepeatMode != BreezeRepeatMode.one &&
        tl.current != null &&
        _fadedFor != tl.current!.queueId) {
      final remaining =
          Duration(milliseconds: (track.duration * 1000).round()) - state.position;
      if (remaining <= Duration(seconds: fade)) {
        _fadedFor = tl.current!.queueId;
        player.crossfade = Duration(seconds: fade);
        _listening.finish(completed: true);
        unawaited(container.read(queueProvider.notifier).next());
        if (host != null) player.crossfade = Duration.zero;
      }
    }
    if (ui.surahOf(track) != null || ui.recites(track)) {
      _quranProgress(track, state);
    }
    // Podcast resume progress (every ~15 s, and on completion).
    if (track.kind == 'podcasts') {
      final now = DateTime.now().millisecondsSinceEpoch;
      final ended = state.phase == Phase.ended;
      if (ended || now - _lastProgressSave > 15000) {
        _lastProgressSave = now;
        _profile = _profile.progress(
          track,
          deviceId,
          state.position.inMilliseconds / 1000,
          track.duration,
          now,
          completed: ended,
        );
        _profileSave?.cancel();
        _profileSave = Timer(
          const Duration(milliseconds: 500),
          () => unawaited(db.saveProfile(_profile)),
        );
      }
    }
  }

  var _quranSaved = (id: '', at: Duration.zero, phase: Phase.idle);

  /// Keeps where a recitation stopped: every 15 seconds, and when it pauses.
  void _quranProgress(Track track, PlaybackState state) {
    if (_together != null) return;
    if (state.phase == Phase.ended) {
      // The next surah takes over; after the last there is nothing to go on.
      if (container.read(queueProvider).upcoming.isEmpty) ui.forgetQuranStop();
      return;
    }
    if (!const [Phase.playing, Phase.paused].contains(state.phase)) return;
    final at = state.position, saved = _quranSaved;
    if (at < const Duration(seconds: 5) ||
        saved.id == track.id &&
            saved.phase == state.phase &&
            (at - saved.at).abs() < const Duration(seconds: 15)) {
      return;
    }
    _quranSaved = (id: track.id, at: at, phase: state.phase);
    final timed = track.recitation, surah = ui.surahOf(track);
    if (_timesOf != track.id) {
      _timesOf = track.id;
      _times = null;
      if (timed != null && surah != null) {
        unawaited(
          ui.quran
              ?.times(timed.code, surah)
              .then((times) {
                if (_timesOf == track.id) _times = times;
              })
              .catchError((Object _) {}),
        );
      }
    }
    ui.keepQuranStop(
      track,
      at,
      verse: max(0, _times?.verseAt(at.inMilliseconds) ?? 0),
    );
  }

  /// When each verse of the recitation that plays is heard.
  RecitationTimes? _times;
  String _timesOf = '';

  /// Writes everything still waiting on a timer (the phone may be killed soon).
  Future<void> flush() async {
    _listening.sample();
    await _saveQueue();
    await db.saveLibrary(ui.library);
    await db.saveState('settings', ui.settingsJson);
    await db.saveProfile(_profile);
    await extras.save();
  }

  /// The phone app was swiped away. Its engine ends right after this, so only
  /// what others would notice, or what would be lost, has to happen here.
  Future<void> close() async {
    try {
      await player.setPlaying(false);
    } finally {
      await flush();
    }
    Future<void> brief(Future<void>? leaving) async {
      try {
        await leaving?.timeout(const Duration(seconds: 1));
      } catch (_) {
        // Closing anyway.
      }
    }

    await Future.wait([brief(_together?.leave()), brief(_playOn?.close())]);
  }

  Future<void> _saveQueue() async {
    final now = _own ?? _queueNow();
    final Timeline tl = now?.queue ?? container.read(queueProvider);
    final start = max(0, tl.index - 50);
    await db.saveState('queue', {
      'entries': [for (final e in tl.entries.skip(start).take(300)) e.toJson()],
      'index': tl.index - start,
      'position': now?.at.inMilliseconds ?? 0,
    });
  }

  Future<void> _restoreQueue() async {
    try {
      final saved = await db.state('queue');
      final items = rows(saved?['entries']);
      if (items.isEmpty) return;
      final index = (saved!['index'] as int? ?? 0).clamp(0, items.length - 1);
      final tl = Timeline(
        items.map(QueueEntry.fromJson),
        index: index,
        autoplay: container.read(queueProvider).autoplay,
      );
      _currentQueueId = tl.current?.queueId ?? '';
      container.read(queueProvider.notifier).replace(tl);
      _restoredId = tl.current?.track.id;
      _restoredAt = Duration(milliseconds: saved['position'] as int? ?? 0);
    } catch (_) {}
  }

  Future<void>? _disposing;

  /// Saves first; then lets go of everything else, none of which may keep the
  /// app from closing.
  Future<void> dispose() => _disposing ??= _dispose();

  Future<void> _dispose() async {
    Future<void> brief(FutureOr<void>? work) async {
      try {
        await Future.value(work).timeout(const Duration(seconds: 1));
      } catch (_) {
        // Closing anyway.
      }
    }

    _outputs?.stop();
    _listening.sample();
    await _saveQueue().catchError((Object _) {});
    _prefetchToken.cancel();
    _lyricsToken.cancel();
    for (final t in [_librarySave, _settingsSave, _queueSave, _profileSave, _searchDebounce, _steer, _elsewhereSync]) {
      t?.cancel();
    }
    await db.saveLibrary(ui.library);
    await db.saveState('settings', ui.settingsJson);
    await db.saveProfile(_profile);
    await extras.save().catchError((Object _) {});
    await Future.wait([
      brief(extras.close()),
      brief(host?.detach()),
      brief(downloads.dispose()),
      brief(_together?.leave()),
      brief(_playOn?.close()),
      brief(_mpris?.close()),
      brief(_smtc?.close()),
    ]);
    for (final s in _subs) {
      s.close();
    }
    for (final s in _streams) {
      await brief(s.cancel());
    }
    ui.dispose();
    container.dispose();
    await db.close();
    _innerTube?.close();
    if (_ownsHttp) http.close();
  }
}

/// Filters libmpv's raw audio device list down to one primary OS backend
/// (preferring `pipewire` > `pulse` > `wasapi` > `coreaudio` > `alsa`),
/// removes redundant backend-default rows (`Default (pipewire)`, etc., already
/// covered by `This Device`), cleans verbose Linux driver suffixes, and
/// deduplicates by readable label.
List<({String label, mk.AudioDevice device})> cleanAudioDevices(
  List<mk.AudioDevice> raw,
) {
  final specific = [
    for (final d in raw)
      if (d.name != 'auto' && d.name.contains('/')) d,
  ];
  const backendPriority = ['pipewire', 'pulse', 'wasapi', 'coreaudio', 'alsa'];
  String? chosenBackend;
  for (final b in backendPriority) {
    if (specific.any((d) => d.name.startsWith('$b/'))) {
      chosenBackend = b;
      break;
    }
  }
  final filtered = chosenBackend == null
      ? specific
      : [
          for (final d in specific)
            if (d.name.startsWith('$chosenBackend/')) d,
        ];

  final seen = <String>{};
  final result = <({String label, mk.AudioDevice device})>[];
  for (final d in filtered) {
    final label = formatAudioDeviceLabel(
      d.description.isEmpty ? d.name : d.description,
    );
    if (label.isEmpty || !seen.add(label.toLowerCase())) continue;
    result.add((label: label, device: d));
  }
  return result;
}

/// Shortens verbose Linux PipeWire/ALSA device descriptions into clean names.
String formatAudioDeviceLabel(String raw) {
  var s = raw.trim();
  s = s.replaceFirst(
    RegExp(r'^.+?HD Audio Controller\s+', caseSensitive: false),
    '',
  );
  s = s.replaceAll(
    RegExp(
      r'\s*(?:-\s*Wireless Mode\s*)?(?:Analog|Digital)\s+Stereo\b|\s*Output\s*\(Stereo\)\s*$|\s*\(IEC958\)\s*$',
      caseSensitive: false,
    ),
    '',
  );
  s = s.replaceAll(RegExp(r'\s{2,}'), ' ').trim();
  if (s.endsWith('-')) s = s.substring(0, s.length - 1).trim();
  return s.isEmpty ? raw.trim() : s;
}

class _RefreshingResolver implements SourceResolver {
  final SourceResolver inner;
  final void Function() onRefresh;
  const _RefreshingResolver(this.inner, this.onRefresh);

  @override
  Future<AudioSource> resolve(
    Track track,
    Quality quality,
    CancelToken token, {
    bool refresh = false,
  }) {
    if (refresh) onRefresh();
    return inner.resolve(track, quality, token, refresh: refresh);
  }
}

class _DesktopCloud implements BreezeCloudActions {
  final DesktopBreeze app;
  _DesktopCloud(this.app);
  Cloud get cloud => app.cloud;

  Future<void> _signedIn() async {
    app.ui.setCloudUser(await cloud.user());
    unawaited(app._connectPlayOn());
    unawaited(app.syncAvatar());
  }

  @override
  Future<void> signIn(String email, String password) async {
    await cloud.login(email, password);
    await _signedIn();
  }

  @override
  Future<List<String>> register(
    String email,
    String password,
    String name, {
    String inviteCode = '',
  }) async {
    final created = await cloud.register(
      email,
      password,
      name.isEmpty ? 'Breeze' : name,
      inviteCode: inviteCode,
    );
    await _signedIn();
    return _codes(created);
  }

  static List<String> _codes(Json data) => [
    for (final c in (data['backupCodes'] ?? data['codes']) as List? ?? const [])
      if (c is String) c,
  ];

  @override
  Future<void> signOut() async {
    await cloud.leave();
    app._signedOut();
    // The window does not wait for the server.
    unawaited(cloud.finishLogout());
  }

  @override
  Future<String> syncNow() async {
    await app.syncLibrary();
    unawaited(app.syncAvatar());
    return t('Library synced.');
  }

  @override
  Future<Json> backupCodes() => cloud.backupStatus();

  @override
  Future<List<String>> regenerateBackupCodes(String password) async =>
      _codes(await cloud.regenerate(password));

  /// Kept per account, by the phone's or the computer's own key store.
  String? get _codesKey {
    final id = '${app.ui.cloudUser?['id'] ?? ''}';
    return id.isEmpty
        ? null
        : 'backup-codes.${sha256.convert(utf8.encode(id))}';
  }

  @override
  Future<List<String>> savedBackupCodes(String password) async {
    final key = _codesKey;
    final raw = key == null ? null : await cloud.vault.read(key);
    final codes = [
      if (raw != null)
        for (final code in jsonDecode(raw) as List) '$code',
    ];
    final reply = await cloud.viewCodes(password, codes.firstOrNull);
    return reply['current'] == true ? codes : const [];
  }

  @override
  Future<bool> keepBackupCodes(List<String> codes) async {
    final key = _codesKey, vault = cloud.vault;
    if (key == null || codes.isEmpty) return false;
    // Not in a plain file, where a computer without a keyring keeps the rest.
    bool safe() => switch (vault) {
      KeyringVault() => vault.usingKeyring ?? false,
      FileVault() => false,
      _ => true,
    };
    try {
      await vault.read(key);
      if (!safe()) return false;
      await vault.write(key, jsonEncode(codes));
      if (safe()) return true;
      await vault.write(key, null);
    } catch (_) {}
    return false;
  }

  @override
  Future<void> resetPassword(String email, String code, String password) async {
    await cloud.resetPassword(email, code, password);
    await _signedIn();
  }

  @override
  Future<Json> startPairing() => cloud.startDevice();

  @override
  Future<bool> pollPairing(String deviceCode) async {
    try {
      await cloud.pollDevice(deviceCode);
    } on CloudError catch (e) {
      if (e.status >= 400 && e.status < 500 && e.status != 410) return false;
      rethrow;
    }
    final user = await cloud.user();
    if (user == null) return false;
    await _signedIn();
    return true;
  }

  @override
  Future<String> approvePairing(String userCode) async =>
      '${(await cloud.approveDevice(userCode))['deviceName'] ?? ''}';

  @override
  Future<List<Json>> devices() async {
    await cloud.finishLogout();
    return rows((await cloud.devices())['devices']);
  }

  @override
  Future<void> renameDevice(String id, String name) =>
      cloud.renameDevice(id, name);

  @override
  Future<void> removeDevice(String id) => cloud.removeDevice(id);

  @override
  Future<int> changePassword(
    String current,
    String next, {
    bool keepDevices = false,
  }) async => integer(
    (await cloud.changePassword(
      current,
      next,
      keepDevices: keepDevices,
    ))['signedOutDevices'],
  );

  @override
  Future<List<int>> profileBytes() async {
    await app.flush();
    return utf8.encode(
      const JsonEncoder.withIndent('  ').convert(await app.db.exportBackup()),
    );
  }

  @override
  Future<String> exportProfile() async {
    final stamp = DateTime.now().toIso8601String().replaceAll(RegExp('[:.]'), '-');
    await app.exportDir.create(recursive: true);
    final file = File(
      '${app.exportDir.path}${Platform.pathSeparator}breeze-profile-$stamp.json',
    );
    await file.writeAsBytes(await profileBytes(), flush: true);
    return file.path;
  }

  @override
  Future<void> importProfile(String path) async {
    final file = File(path);
    if (await file.length() > 50 << 20) {
      throw const FormatException('Backup file is too large');
    }
    await app.db.importBackup(decodeObject(await file.readAsString()));
    app.ui.replaceLibrary(await app.db.library());
  }
}
