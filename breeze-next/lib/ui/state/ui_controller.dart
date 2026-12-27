import 'dart:async';
import 'dart:math';
import 'dart:typed_data';
import 'package:flutter/foundation.dart' show listEquals;
import 'package:dio/dio.dart' show CancelToken;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:riverpod/riverpod.dart';
import '../../src/catalog.dart';
import '../../src/equalizer.dart' as eq;
import '../../src/headset.dart';
import '../../src/json.dart';
import '../../src/lyrics.dart';
import '../../src/models.dart';
import '../../src/platform.dart' show Download, DownloadStatus;
import '../../src/playback.dart';
import '../../src/podcasts.dart';
import '../../src/providers.dart';
import '../../src/queue.dart';
import '../../src/quran.dart';
import '../../src/radio.dart';
import '../../src/search.dart';
import '../../src/scrobble.dart';
import '../../src/share.dart';
import '../i18n/i18n.dart' as i18n;
import '../theme/accent.dart';
import '../theme/ambient_tint.dart';
import '../theme/opening_style.dart';
import '../theme/tokens.dart';
import '../../src/blocks.dart';
import '../../src/region.dart';
import '../../src/taste.dart';
import '../../src/support_page.dart';
import 'cloud_actions.dart';
import 'computer_updates.dart';
import 'extras.dart';
import 'phone_actions.dart';
import 'phone_updates.dart';
import 'look_state.dart';
import 'radio_state.dart';
import 'remote_playback.dart';
import '../../src/wire.dart' show roomEmojis;
import 'window_actions.dart';

enum BreezeRoute {
  home,
  search,
  library,
  downloads,
  queue,
  detail,
  podcasts,
  quran,
  settings,
  replay,
  releases,
  radio,
}

/// An album / artist / playlist / genre page pushed over the browse canvas.
/// [page] is an [AlbumPage], [ArtistPage], [PlaylistPage] or a list of
/// [CatalogSection]s (genre), and is null while loading.
class DetailView {
  final CatalogEntity entity;
  final Object? page;
  final String? error;
  final BreezeRoute returnRoute;
  const DetailView(
    this.entity, {
    this.page,
    this.error,
    required this.returnRoute,
  });
  bool get loading => page == null && error == null;
}

/// Listening categories behind the hidden 11-tap `breeze.` toggle.
const breezeModes = <(String, String)>[
  ('music', 'Music'),
  ('podcasts', 'Podcasts'),
  ('radio', 'Radio'),
  ('quran', 'Quran'),
];

enum RightPanelTab { player, queue, lyrics }

enum BigPlayerRegion { cover, queue, lyrics }

enum BreezeRepeatMode { off, all, one }

enum BreezeSheetType {
  together,
  eq,
  timer,
  playlist,
  newPlaylist,
  playOn,
  profile,
  account,
  signIn,
  approveDevice,
  lyricCard,
  stats,
  blocked,
  folder,
  station,
  stationFilter,
  chapters,
  share,
  scrobble,
  interests,
  clearHistory,
  downloadOptions,
  whatsNew,
  website,
  support,
}

/// The order songs are shown in on a list of the Library.
enum SongSort { custom, title, artist }

/// How one speaker or headset is set to sound.
typedef DeviceSound = ({
  bool enabled,
  String preset,
  List<int> bands,
  int bass,
  eq.SpatialMode spatial,
});

/// What to do with the profile of a headset that was just recognised.
enum HeadsetChoice { always, once, never }

enum LibrarySubView {
  overview,
  albums,
  artists,
  playlists,
  songs,
  liked,
  downloaded,
  playlist,
}

/// What starting Breeze Together with a new queue does, on and off.
const togetherFreshOn =
    'Stops what you are playing now. Your queue is saved and comes back when the session ends. Songs played here stay out of your history.';
const togetherFreshOff = 'Off: friends join what you are listening to now.';

/// Reactive UI state controller bridging the headless Riverpod core container
/// and the shared Desktop / Mobile Flutter shells.
class BreezeUiController extends ChangeNotifier
    with BreezeExtras, BreezeRadio, BreezeLook {
  final ProviderContainer container;
  final List<ProviderSubscription<Object?>> _subs = [];

  BreezeRoute _route = BreezeRoute.home;
  LibrarySubView _librarySubView = LibrarySubView.overview;
  String _openedPlaylistId = '', _quranReciter = '';
  RightPanelTab _rightTab = RightPanelTab.player;
  BigPlayerRegion _bigPlayerRegion = BigPlayerRegion.cover;
  bool _bigPlayerOpen = false;
  bool _mobileNavCollapsed = false;

  BreezeThemeMode _themeMode = BreezeThemeMode.dark;
  bool _followSystem = false;
  Brightness _systemBrightness = Brightness.dark;
  BreezeAccent _accent = BreezeAccent.artwork;
  Color? _artColor;
  bool _glassTint = false;
  GlassAppearance _glassAppearance = GlassAppearance.clearGlass;
  bool _oledAmbientGlow = true;

  bool _shuffle = false;
  BreezeRepeatMode _repeatMode = BreezeRepeatMode.off;
  double _volume = 0.78;
  double _volumeBeforeMute = 0.78;
  bool _eqEnabled = true;
  String _eqPreset = 'flat';
  String? _autoEqProfileId;

  /// The last profile picked by hand; offered for a plain headphone jack.
  String? _lastProfileId;
  bool _autoHeadset = true;
  AudioOutput? _output;
  Timer? _outputTimer;

  /// Remembered profile for each output, or empty for none.
  final Map<String, String> _headsets = {};
  List<String> _headsetCandidates = const [];

  /// EQ, Deep Bass and Spatial Sound for each output, newest last.
  final Map<String, DeviceSound> _sounds = {};
  bool _deviceSound = true;
  List<int> _eqBands = List<int>.from(eq.presets['flat']!);
  int _bassBoost = 0;
  eq.SpatialMode _spatialMode = eq.SpatialMode.off;

  String _sleepTimerLabel = 'Off';
  String _togetherCode = '';
  bool _togetherGuestsCanControl = true;
  bool _togetherActive = false;
  int _togetherCount = 1;
  String _activeDeviceName = 'This Device';
  final List<String> _availableDevices = ['This Device', 'Living Room TV'];

  Library _library;
  final Set<String> _downloadedIds = {};
  final Map<String, Download> _downloads = {};
  final Map<String, String> _downloadProblems = {};
  final List<String> _recentSearches = [];

  /// Songs, artists, albums and playlists opened from Search, latest first.
  final List<Object> _recentOpened = [];

  /// Artists opened anywhere, latest first. Only on this device.
  final List<CatalogEntity> _knownArtists = [];
  Lyrics? _lyrics;
  double _lyricsDelaySec = 0;

  BreezeSheetType? _activeSheet;
  Track? _contextMenuTrack;

  // Discovery
  List<CatalogSection> _homeSections = const [];
  List<CatalogEntity> _genres = const [];
  bool _homeLoading = false;
  String? _homeError;
  List<CatalogEntity> _searchEntities = const [];
  String _searchBest = '', _resultsFor = '';
  List<Object>? _mixed;
  final Map<String, SearchPage> _filterPages = {};
  bool _searchLoading = false;
  String? _searchError;
  final List<DetailView> _details = [];

  // Settings
  String _language = 'system';
  String _systemLanguage = 'en';
  /// Until Breeze closes: the next start hides Categories again.
  bool _categoriesUnlocked = false;

  /// The categories were chosen by hand, so later starts keep them.
  bool _modesChosen = false;
  final Set<String> _enabledModes = {'music', 'podcasts', 'radio'};
  int _logoTaps = 0;
  Timer? _logoTapTimer, _sleepLabelTimer, _sleepCheck, _toastTimer;
  int _crossfadeSeconds = 0;
  double _playbackRate = 1;
  bool _likeToDownload = false;
  bool _wifiOnlyDownloads = true;
  bool _normalizeVolume = true;
  bool _cacheAudio = true;
  String _openingAnimation = OpeningStyle.wave;
  String _lastOpening = '';
  String? _opening;
  DateTime? _sleepDeadline;
  @visibleForTesting
  DateTime Function() now = DateTime.now;
  final Map<String, double> _downloadProgress = {};
  List<String> _unshuffled = const [];
  String? _toast;

  // Together / Cloud
  bool _togetherHost = false;
  List<Json> _togetherMembers = const [];
  String? _togetherError;
  bool _togetherBusy = false;

  /// Hosting: start with an empty queue instead of what is playing.
  bool get togetherFresh => _togetherFresh;
  bool _togetherFresh = false;
  void setTogetherFresh(bool value) {
    _togetherFresh = value;
    notifyListeners();
  }

  /// Off while a room that started fresh plays: what friends pick there says
  /// nothing about this listener's taste.
  bool learning = true;
  Json? _cloudUser;
  String? _accountMessage;
  List<Json> _remoteDevices = const [];
  String _profileName = '';
  String? _profileAvatarPath;

  /// Optional external hooks wired by host apps (Desktop / Android / Tests).
  Future<void> Function(String query, Scope scope)? onCatalogSearch;

  /// Fills [filterPage]; with `more` its next part.
  Future<void> Function(String query, String filter, bool more)? onSearchFilter;

  /// Asks the catalogue what a half-typed search may become.
  Future<List<SearchSuggestion>> Function(String query, CancelToken token)?
  onSuggest;
  Future<void> Function(bool guestsCanControl)? onStartTogether;
  Future<void> Function(String code)? onJoinTogether;
  Future<void> Function(Track track)? onDownloadTrack;
  Future<void> Function(double volume)? onVolumeChanged;
  Future<void> Function()? onLeaveTogether;
  Future<void> Function(bool guestsCanControl)? onGuestControlChanged;
  Future<void> Function()? onRefreshHome;
  Future<void> Function(CatalogEntity entity)? onOpenEntity;
  Future<CatalogEntity?> Function(Track track)? onFindArtist;
  Future<void> Function(String text)? onImportLink;
  Future<void> Function(Track track)? onRemoveDownload;
  Future<void> Function(Track track)? onPauseDownload;
  void Function(bool enabled)? onWifiOnlyChanged;
  void Function(bool enabled)? onCacheAudioChanged;
  void Function(bool enabled)? onNormalizeChanged;

  /// The sleep timer's deadline changed (null = off or end of track).
  void Function(DateTime? deadline)? onSleepChanged;

  /// Finds listening for a Podcasts or Quran topic.
  Future<List<Track>> Function(String query, String mode)? onBrowseMode;

  /// What the Podcasts page suggests, and shows by name.
  Future<List<CatalogSection>> Function()? onPodcastPage;
  Future<List<CatalogEntity>> Function(String query)? onFindShows;
  Future<void> Function(
    List<int> bands,
    bool enabled, {
    int bassBoost,
    eq.SpatialMode spatial,
  })?
  onEqChanged;
  Future<void> Function(double rate)? onRateChanged;
  Future<void> Function(String device)? onSelectDevice;
  void Function(Library library)? onLibraryChanged;
  void Function()? onSettingsChanged;
  void Function(Track track, double delay, int versionId)? onLyricsDelayChanged;

  /// Routes a transport command to a Together host or Play On target.
  /// Returns true when the command was relayed and must not run locally.
  Future<bool> Function(String command, Json payload)? onRemoteCommand;

  /// A guest's change to the room's queue. True when it was taken care of.
  bool Function(Json edit)? onEditRoomQueue;
  void Function(String emoji)? onReact;
  void Function(String memberId)? onRemoveMember;

  /// The latest emoji someone in the room sent.
  final roomReaction = ValueNotifier<({String emoji, String name})?>(null);
  void showReaction(String emoji, String name) {
    if (!roomEmojis.contains(emoji)) return;
    roomReaction.value = null;
    roomReaction.value = (emoji: emoji, name: clip(name.trim(), 40));
  }

  /// The listener is moving on from the current song before its end.
  void Function()? onSkip;
  Future<Feed> Function(String url)? onFetchFeed;
  void Function(String deviceId, String command, Json payload)?
  onControlDevice;
  void Function(String deviceId)? onBringHere;
  Future<void> Function(String deviceId)? onTransferTo;

  /// Play On: shows and controls a device in this app's own player.
  void Function(String deviceId)? onStartRemote;

  /// Ends that. With `take`, playback moves here and pauses there; without,
  /// the other device just plays on.
  void Function({bool take})? onStopRemote;
  Future<Uint8List?> Function()? onPickAvatar;

  /// Keeps the placed picture on this device and tells where.
  Future<String> Function(Uint8List png)? onKeepAvatar;

  /// Breeze Cloud account / sync / pairing / profile backend (Settings).
  BreezeCloudActions? cloud;

  /// Phone-only features (QR camera, lock screen, updates); null on desktop.
  PhoneActions? phone;

  /// Windows and Linux; a phone finds its updates through [phone].
  ComputerUpdates? updates;

  /// Android and Android TV: looks for updates by itself.
  PhoneUpdates? phoneUpdates;

  /// Android TV: the TV layout with a remote control. Set before the first
  /// frame and never changed.
  bool isTv = false;

  /// Back, pressed twice where nothing is left to close, on a computer that
  /// shows the TV layout. A television puts Breeze in the background instead.
  void Function()? onLeave;

  /// A television often has little memory: there they wait to be turned on.
  bool get movingCovers => movingCoversChoice ?? !isTv;

  /// Where a track should start (podcast episode resume); zero by default.
  Duration Function(Track track)? startPositionFor;

  List<Track> _catalogTracks;

  BreezeUiController(
    this.container, {
    Library? initialLibrary,
    List<Track> initialCatalog = const [],
    List<String> initialRecentSearches = const [],
    Lyrics? initialLyrics,
  }) : _library = initialLibrary ?? Library.empty(),
       _catalogTracks = List<Track>.from(initialCatalog),
       _lyrics = initialLyrics {
    _recentSearches.addAll(initialRecentSearches);
    _subs.add(
      container.listen<AsyncValue<PlaybackState>>(
        playbackProvider,
        (before, after) {
          if (_sleepTimerLabel == 'End of track' && !player.sleepsAtEnd) {
            _sleepTimerLabel = 'Off';
          } else if (_playedOn(before?.value, after.value)) {
            return progress._step();
          }
          progress._step();
          notifyListeners();
        },
      ),
    );
    _subs.add(
      container.listen<Timeline>(queueProvider, (_, _) => notifyListeners()),
    );
    _subs.add(
      container.listen<SearchState>(
        searchProvider,
        (_, _) => notifyListeners(),
      ),
    );
  }

  /// Tells only that the music played on. That happens many times a second, so
  /// the controller itself stays silent and the window is left alone.
  final PlaybackSteps progress = PlaybackSteps();

  /// Whether nothing but the position moved, and not by a jump.
  static bool _playedOn(PlaybackState? a, PlaybackState? b) {
    if (a == null || b == null) return false;
    final step = b.position - a.position;
    return a.phase == b.phase &&
        identical(a.track, b.track) &&
        identical(a.source, b.source) &&
        a.playIntent == b.playIntent &&
        a.error == b.error &&
        a.liveTitle == b.liveTitle &&
        a.duration == b.duration &&
        !step.isNegative &&
        step < const Duration(milliseconds: 1500);
  }

  // ---- Core getters ----
  Player get player => container.read(playerProvider);

  /// The device whose playback Breeze shows and controls right now, if any.
  /// Everything the player shows follows it; the `local…` getters do not.
  RemotePlayback? get remote => _remote;
  RemotePlayback? _remote;

  PlaybackState get playback => _remote?.state ?? player.state;
  Timeline get timeline => _remote?.timeline ?? localTimeline;
  Timeline get localTimeline => container.read(queueProvider);
  Track? get localTrack =>
      player.state.track ?? localTimeline.current?.track;
  SearchState get searchState => container.read(searchProvider);
  @override
  Library get library => _library;
  @override
  void saveExtras() => _settingsChanged();
  List<Track> get catalogTracks => List.unmodifiable(_catalogTracks);

  /// Tracks that actually belong in the user's Library: Liked tracks,
  /// tracks saved in any playlist, and Downloaded tracks — never disliked or
  /// dismissed tracks, and never random one-off plays from listening history.
  List<Track> get savedTracks {
    final byId = <String, Track>{};
    for (final t in _library.tracks) {
      if (_library.excluded(t.id)) continue;
      final isLiked = _library.reaction(t.id) == Reaction.like;
      final isDl =
          _downloadedIds.contains(t.id) && !isSmartDownload(t.id);
      if (isLiked || isDl) byId[t.id] = t;
    }
    for (final p in _library.playlists) {
      for (final t in p.tracks) {
        if (!_library.excluded(t.id)) byId.putIfAbsent(t.id, () => t);
      }
    }
    // A download stays in the Library whatever happens to its like or history.
    for (final d in _downloads.values) {
      if (d.saved) byId.putIfAbsent(d.track.id, () => d.track);
    }
    return byId.values.toList();
  }

  /// What goes under the title of the current track: its artist, or what a
  /// radio station says it is playing.
  String get nowArtist {
    final track = currentTrack;
    if (track == null) return '';
    if (!track.live) return track.artist;
    final said = playback.liveTitle;
    return said.isNotEmpty
        ? said
        : track.artist.isNotEmpty
        ? track.artist
        : i18n.t('Live radio');
  }

  /// A radio station is on: nothing here has a length or an end.
  bool get isLive => currentTrack?.live ?? false;

  Track? get currentTrack => playback.track ?? timeline.current?.track;
  bool get isPlaying => playback.phase == Phase.playing || playback.playIntent;

  /// Real demuxed track duration when reported by the engine, falling back to
  /// catalog metadata (which can be 0 on YouTube Music Home shelf cards).
  Duration get totalDuration {
    if (playback.duration > Duration.zero) return playback.duration;
    return Duration(milliseconds: ((currentTrack?.duration ?? 0) * 1000).round());
  }

  // ---- UI state getters ----
  BreezeRoute get route => _route;
  LibrarySubView get librarySubView => _librarySubView;

  /// The playlist open in the Library, if it still exists.
  Playlist? get openedPlaylist => _library.playlists
      .where((p) => p.id == _openedPlaylistId)
      .firstOrNull;

  void openPlaylist(String id) {
    _openedPlaylistId = id;
    _librarySubView = LibrarySubView.playlist;
    // From the Library itself the page stays the same, and only this changes.
    if (_route == BreezeRoute.library) return notifyListeners();
    final searched = _route == BreezeRoute.search;
    setRoute(BreezeRoute.library);
    _playlistFromSearch = searched;
  }

  /// Back from the open playlist returns to the search that found it.
  bool _playlistFromSearch = false;

  /// The listener's preferred Quran reciter, or empty for a daily change.
  String get quranReciter => _quranReciter;
  void setQuranReciter(String id) {
    _quranReciter = id;
    _settingsChanged();
  }
  RightPanelTab get rightTab => _rightTab;
  BigPlayerRegion get bigPlayerRegion => _bigPlayerRegion;
  bool get bigPlayerOpen => _bigPlayerOpen;
  bool get mobileNavCollapsed => _mobileNavCollapsed;

  /// The theme on screen; with [followSystem] it is the device's light or dark.
  BreezeThemeMode get themeMode => !_followSystem
      ? _themeMode
      : _systemBrightness == Brightness.light
      ? BreezeThemeMode.light
      : BreezeThemeMode.dark;
  bool get followSystem => _followSystem;
  BreezeAccent get accent => _accent;

  /// What the current cover's colour is, once read.
  Color? get artColor => _artColor;

  /// Tints glass with the accent.
  bool get glassTint => _glassTint;

  /// The theme's colours with the chosen accent.
  BreezePalette get palette {
    final mode = themeMode;
    final key = (mode, _accent, _artColor);
    if (key != _paletteKey) {
      _paletteKey = key;
      final base = BreezePalette.of(mode);
      final accent = _accent.of(mode, _artColor);
      _palette = accent == null
          ? base
          : base.withAccent(accent, accentInkFor(mode));
    }
    return _palette;
  }

  (BreezeThemeMode, BreezeAccent, Color?)? _paletteKey;
  BreezePalette _palette = BreezePalette.dark;

  /// The wash behind the player, from the real cover once it is known.
  ArtworkPalette get artwork => switch (_artColor) {
    final color? when currentTrack != null => ArtworkPalette.fromCover(color),
    _ => ArtworkPalette.forTrack(currentTrack),
  };
  GlassAppearance get glassAppearance => _glassAppearance;

  /// How see-through Clear Glass is, from 0 (smoky) to 1 (almost bare).
  double get glassTransparency => _glassTransparency;
  double _glassTransparency = defaultGlassTransparency;
  static const defaultGlassTransparency = 1.0;
  void setGlassTransparency(double value) {
    _glassTransparency = value.clamp(0.0, 1.0);
    _settingsChanged();
  }
  bool get oledAmbientGlow => _oledAmbientGlow;

  bool get shuffle => _remote?.shuffle ?? _shuffle;
  bool get localShuffle => _shuffle;
  BreezeRepeatMode get repeatMode => switch (_remote?.repeat) {
    null => _repeatMode,
    final mode => BreezeRepeatMode.values.byName(mode.name),
  };
  BreezeRepeatMode get localRepeatMode => _repeatMode;
  double get volume => _remote?.volume ?? _volume;
  double get localVolume => _volume;

  bool get eqEnabled => _eqEnabled;
  String get eqPreset => _eqPreset;
  String? get autoEqProfileId => _autoEqProfileId;
  List<int> get eqBands => List.unmodifiable(_eqBands);

  /// Where the sound plays, once the system has told Breeze.
  AudioOutput? get output => _output;

  /// Whether the Headset Profile follows what is plugged in.
  bool get autoHeadset => _autoHeadset;

  /// Whether each output keeps its own EQ, Deep Bass and Spatial Sound.
  bool get deviceSound => _deviceSound;

  /// Profiles to ask about for the current [output]; empty when settled.
  List<String> get headsetCandidates => _headsetCandidates;
  int get bassBoost => _bassBoost;
  eq.SpatialMode get spatialMode => _spatialMode;

  /// Combined 10-band curve sent to the audio engine: the user's Equalizer
  /// (when enabled) layered cleanly with the selected Headset Profile.
  List<int> get effectiveEqBands {
    final userBands = _eqEnabled ? _eqBands : List<int>.filled(10, 0);
    final profileBands = _autoEqProfileId == null
        ? null
        : eq.autoEq[_autoEqProfileId]?.bands;
    return eq.combineBands(userBands, profileBands);
  }

  bool get audioEnhancementActive =>
      effectiveEqBands.any((v) => v != 0) ||
      _bassBoost > 0 ||
      _spatialMode != eq.SpatialMode.off;

  String get sleepTimerLabel => _sleepTimerLabel;
  String get togetherCode => _togetherCode;
  bool get togetherGuestsCanControl => _togetherGuestsCanControl;
  bool get togetherActive => _togetherActive;
  int get togetherCount => _togetherCount;
  String get activeDeviceName => _activeDeviceName;

  /// What `This Device`, the system's own choice, plays through right now.
  /// Empty where the system does not tell.
  String get systemDevice => _systemDevice;
  String _systemDevice = '';

  /// The outputs to choose from, each once: `This Device` stands for
  /// [systemDevice].
  List<String> get outputChoices => [
    for (final d in _availableDevices)
      if (_systemDevice.isEmpty || d != _systemDevice) d,
  ];

  /// The one of [outputChoices] in use.
  String get chosenOutput =>
      _systemDevice.isNotEmpty && _activeDeviceName == _systemDevice
      ? 'This Device'
      : _activeDeviceName;

  /// How [device] is called on screen.
  String outputName(String device) =>
      device == 'This Device' && _systemDevice.isNotEmpty
      ? _systemDevice
      : i18n.t(device);
  List<String> get availableDevices => List.unmodifiable(_availableDevices);

  bool isDownloaded(String trackId) => _downloadedIds.contains(trackId);

  /// Fetched by Smart Downloads, and not kept by the listener yet.
  bool isSmartDownload(String trackId) =>
      !(_downloads[trackId]?.saved ?? true);

  /// Whether the whole song is saved, not just queued or on its way.
  bool isAvailableOffline(String trackId) {
    final entry = _downloads[trackId];
    return _downloadedIds.contains(trackId) &&
        (entry == null || entry.status == DownloadStatus.complete);
  }

  /// Songs that play with no connection.
  List<Track> get offlineTracks => [
    for (final d in _downloads.values)
      if (d.status == DownloadStatus.complete) d.track,
  ];

  /// Everything the user likes, newest like first.
  List<Track> get likedTracks => [
    for (final t in _library.tracks.toList().reversed)
      if (_library.reaction(t.id) == Reaction.like) t,
  ];
  /// A favourite station counts as liked.
  Reaction? reactionFor(String trackId) => trackId.startsWith('radio-')
      ? (favoriteStations.any((s) => s.id == trackId) ? Reaction.like : null)
      : _library.reaction(trackId);
  List<String> get recentSearches => List.unmodifiable(_recentSearches);
  @override
  Lyrics? get lyrics => _lyrics;

  /// What the page with the words is called: a recitation is read, not sung.
  String get wordsLabel =>
      currentTrack?.kind == 'quran' ? i18n.t('Read') : i18n.t('Lyrics');
  double get lyricsDelaySec => _lyricsDelaySec;

  BreezeSheetType? get activeSheet => _activeSheet;
  Track? get contextMenuTrack => _contextMenuTrack;

  List<CatalogSection> get homeSections => 
      blocks.filter(_homeSections, ai: blockAi ? aiFilter : null);
  List<CatalogEntity> get genres => _genres;
  bool get homeLoading => _homeLoading;
  String? get homeError => _homeError;
  List<CatalogEntity> get searchEntities => _searchEntities;
  bool get searchLoading => _searchLoading;
  String? get searchError => _searchError;
  DetailView? get detail => _details.lastOrNull;
  int get detailDepth => _details.length;

  String get languagePreference => _language;
  String get language => i18n.currentLanguage;
  bool get categoriesUnlocked => _categoriesUnlocked;
  bool modeEnabled(String mode) => _enabledModes.contains(mode);
  int get crossfadeSeconds => _crossfadeSeconds;
  double get playbackRate => _remote?.rate ?? _playbackRate;
  double get localPlaybackRate => _playbackRate;
  Quality get quality => player.quality;
  bool get likeToDownload => _likeToDownload;
  bool get wifiOnlyDownloads => _wifiOnlyDownloads;

  /// Whether recently streamed audio is kept for faster replays (phones).
  bool get cacheAudio => _cacheAudio;
  bool get normalizeVolume => _normalizeVolume;
  String get openingAnimation => _openingAnimation;

  /// The opening on screen right now, if any.
  String? get opening => _opening;
  DateTime? get sleepDeadline => _sleepDeadline;

  /// Every download, unfinished ones first.
  List<Download> get downloads => _downloads.values.toList()
    ..sort(
      (a, b) => (a.status == DownloadStatus.complete ? 1 : 0).compareTo(
        b.status == DownloadStatus.complete ? 1 : 0,
      ),
    );
  Download? downloadOf(String id) => _downloads[id];

  /// Why a download is waiting or failed, already translated.
  String? downloadProblem(String id) => _downloadProblems[id];
  double? downloadProgress(String id) => _downloadProgress[id];
  String? get toast => _toast;

  bool get togetherHost => _togetherHost;
  List<Json> get togetherMembers => _togetherMembers;
  String _togetherMe = '';

  /// Whether this host can remove [member] from the room.
  bool canRemoveMember(Json member) =>
      _togetherHost &&
      onRemoveMember != null &&
      member['isHost'] != true &&
      member['id'] is String &&
      member['id'] != _togetherMe;
  void removeMember(Json member) {
    if (canRemoveMember(member)) onRemoveMember!('${member['id']}');
  }
  String? get togetherError => _togetherError;
  bool get togetherBusy => _togetherBusy;
  Json? get cloudUser => _cloudUser;
  String? get accountMessage => _accountMessage;
  List<Json> get remoteDevices => _remoteDevices;
  String get profileName => _profileName;
  String? get profileAvatarPath => _profileAvatarPath;

  /// Effective user-facing name: custom local name, then Breeze Cloud name.
  String get displayProfileName {
    if (_profileName.trim().isNotEmpty) return _profileName.trim();
    final cloudName = (_cloudUser?['displayName'] ?? '').toString().trim();
    return cloudName;
  }

  String? get cloudAvatarUrl {
    final u = (_cloudUser?['avatarUrl'] ?? _cloudUser?['picture'] ?? '')
        .toString()
        .trim();
    return u.startsWith('https://') ? u : null;
  }
  List<Json> get podcastSubscriptions =>
      _library.subscriptions;

  String get statusLabel => switch (playback.phase) {
    Phase.playing => i18n.t('Playing'),
    Phase.paused => i18n.t('Paused'),
    Phase.resolving ||
    Phase.preparing ||
    Phase.buffering => i18n.t('Buffering'),
    Phase.recovering => i18n.t('Reconnecting'),
    Phase.failed when playback.error is NotPlayable => i18n.t('Not available'),
    Phase.failed => i18n.t('Error'),
    Phase.ended => i18n.t('Ended'),
    Phase.idle => currentTrack == null ? i18n.t('Idle') : i18n.t('Ready'),
  };

  String get qualityLabel {
    if (_remote case final remote?) {
      return i18n.t('Playing on {name}', {'name': remote.deviceName});
    }
    final src = playback.source;
    if (isLive) {
      final codec = '${currentTrack!.radio?['codec'] ?? ''}';
      final kbps = integer(currentTrack!.radio?['bitrate']);
      return [
        i18n.t('Live'),
        if (codec.isNotEmpty && codec != 'UNKNOWN') codec,
        if (kbps > 0) '$kbps kbps',
      ].join(' · ');
    }
    if (src != null && src.bitrate > 0) {
      return '${_qualityName(player.quality)} · ${src.bitrate} kbps';
    }
    return '${_qualityName(player.quality)} · $_expectedKbps kbps';
  }

  /// [qualityLabel] as short as it gets, such as `160k`. Null when there is
  /// nothing to say: no song, a station that does not tell, or another device.
  String? get qualityTag {
    if (_remote != null || currentTrack == null) return null;
    final kbps = isLive
        ? integer(currentTrack!.radio?['bitrate'])
        : switch (playback.source?.bitrate) {
            final rate? when rate > 0 => rate,
            _ => _expectedKbps,
          };
    return kbps > 0 ? '${kbps}k' : null;
  }

  int get _expectedKbps => switch (player.quality) {
    Quality.low => 64,
    Quality.medium => 96,
    Quality.high => 160,
    Quality.ultra => 256,
  };

  static String _qualityName(Quality q) => switch (q) {
    Quality.low => i18n.t('Low'),
    Quality.medium => i18n.t('Medium'),
    Quality.high => i18n.t('High'),
    Quality.ultra => i18n.t('Ultra'),
  };

  // ---- Navigation & round-trip preservation ----
  /// Where Home leads: the first category that is on.
  BreezeRoute get homeRoute => modeEnabled('music')
      ? BreezeRoute.home
      : modeEnabled('podcasts')
      ? BreezeRoute.podcasts
      : modeEnabled('quran')
      ? BreezeRoute.quran
      : BreezeRoute.radio;

  BreezeRoute _allowed(BreezeRoute value) => switch (value) {
    BreezeRoute.home => homeRoute,
    BreezeRoute.podcasts when !modeEnabled('podcasts') => homeRoute,
    BreezeRoute.quran when !modeEnabled('quran') => homeRoute,
    BreezeRoute.radio when !modeEnabled('radio') => homeRoute,
    _ => value,
  };

  /// Where Replay and Release Radar were opened from.
  BreezeRoute _beforeExtra = BreezeRoute.library;

  int _searchVisits = 0;
  bool _searchWaits = false;

  /// Grows each time Search is chosen.
  int get searchVisits => _searchVisits;

  /// True once after Search was chosen: its field should be ready to type.
  bool takeSearchVisit() {
    final waits = _searchWaits;
    _searchWaits = false;
    return waits;
  }

  void setRoute(BreezeRoute value) {
    value = _allowed(value);
    if (value == BreezeRoute.search) {
      // Chosen to search again, so it starts at its top, ready to type. Coming
      // back from an album or Now Playing does not pass here.
      _searchVisits++;
      _searchWaits = true;
      final idle = _searchOpen && searchState.query.trim().isEmpty;
      _searchOpen = false;
      updateSearch(scroll: 0, scope: idle ? Scope.catalog : null);
      if (_route == value) return notifyListeners();
    }
    if (_route == value) return;
    if (value == BreezeRoute.replay || value == BreezeRoute.releases) {
      if (_route == BreezeRoute.library || _route == homeRoute) {
        _beforeExtra = _route;
      }
      setReplayStory(false);
    }
    if (value != BreezeRoute.detail) _details.clear();
    if (value == BreezeRoute.settings) onAccountShown?.call();
    _playlistFromSearch = false;
    _route = value;
    _mobileNavCollapsed = false;
    notifyListeners();
  }

  void setLibrarySubView(LibrarySubView subView) {
    _librarySubView = subView;
    notifyListeners();
  }

  void setRightTab(RightPanelTab tab) {
    _rightTab = tab;
    notifyListeners();
  }

  void setMobileNavCollapsed(bool collapsed) {
    if (_mobileNavCollapsed == collapsed) return;
    _mobileNavCollapsed = collapsed;
    notifyListeners();
  }

  void openBigPlayer({BigPlayerRegion? region}) {
    _bigPlayerOpen = true;
    if (region != null) _bigPlayerRegion = region;
    notifyListeners();
  }

  void closeBigPlayer() {
    if (!_bigPlayerOpen) return;
    _bigPlayerOpen = false;
    notifyListeners();
  }

  void setBigPlayerRegion(BigPlayerRegion region) {
    _bigPlayerRegion =
        (_bigPlayerRegion == region && region != BigPlayerRegion.cover)
        ? BigPlayerRegion.cover
        : region;
    notifyListeners();
  }

  bool _searchOpen = false;

  /// The bar was pressed: with nothing typed yet, the page offers what was
  /// searched for before instead of the genres.
  bool get searchOpen => _searchOpen;
  void openSearchBar() {
    if (_searchOpen) return;
    _searchOpen = true;
    notifyListeners();
  }

  /// Back to the genres, with an empty bar.
  void closeSearchBar() {
    _searchOpen = false;
    clearSuggestions();
    updateSearch(
      query: '',
      scope: Scope.catalog,
      clearSelection: true,
      scroll: 0,
    );
    notifyListeners();
  }

  // ---- Search state preservation (zero-loss round trip) ----
  void updateSearch({
    String? query,
    Scope? scope,
    String? selection,
    bool clearSelection = false,
    double? scroll,
    String? filter,
  }) {
    final current = searchState;
    // Other words start at the top results again.
    if (query != null && query.trim() != current.query.trim()) {
      filter ??= '';
      _filterPages.clear();
    }
    container
        .read(searchProvider.notifier)
        .preserve(
          SearchState(
            query: query ?? current.query,
            scope: scope ?? current.scope,
            selection: clearSelection ? null : (selection ?? current.selection),
            scroll: scroll ?? current.scroll,
            route: current.route,
            filter: filter ?? current.filter,
            rowOffsets: current.rowOffsets,
          ),
        );
    final trimmedQuery = query?.trim() ?? '';
    final isUrl = RegExp(
      r'^(?:https?://)?(?:www\.|m\.|music\.)?(?:youtube\.com|youtu\.be)/',
      caseSensitive: false,
    ).hasMatch(trimmedQuery);
    if (trimmedQuery.isNotEmpty && !isUrl && onCatalogSearch != null) {
      unawaited(onCatalogSearch!(trimmedQuery, scope ?? current.scope));
    }
  }

  void saveRowOffset(String rowId, double offset) {
    final current = searchState;
    final nextOffsets = Map<String, double>.from(current.rowOffsets)
      ..[rowId] = offset;
    container
        .read(searchProvider.notifier)
        .preserve(
          SearchState(
            query: current.query,
            scope: current.scope,
            selection: current.selection,
            scroll: current.scroll,
            route: current.route,
            filter: current.filter,
            rowOffsets: nextOffsets,
          ),
        );
  }

  /// Loads the next results and adds them.
  Future<void> Function()? onSearchMore;
  bool _searchHasMore = false, _searchingMore = false;
  bool get searchHasMore =>
      _searchHasMore &&
      onSearchMore != null &&
      searchState.scope == Scope.catalog;

  /// What [searchFilter] can be; empty for the top results.
  static const searchFilters = [
    '', 'songs', 'artists', 'albums', 'playlists', 'videos', //
  ];
  String get searchFilter =>
      searchState.scope == Scope.catalog ? searchState.filter : '';

  /// Songs are part of every search; the others are asked for when chosen.
  static bool _ownPage(String filter) => filter.isNotEmpty && filter != 'songs';

  SearchPage? filterPage(String filter) => _filterPages[filter];

  void setSearchFilter(String filter) {
    clearSuggestions();
    updateSearch(filter: filter, scroll: 0);
    final page = _filterPages[filter];
    if (_ownPage(filter) && (page == null || page.error != null)) {
      _askFilter(filter);
    }
  }

  void _askFilter(String filter, {bool more = false}) {
    final query = searchState.query.trim(), ask = onSearchFilter;
    if (query.isEmpty || ask == null) return;
    _filterPages[filter] = (
      items: _filterPages[filter]?.items ?? const [],
      loading: true,
      hasMore: false,
      error: null,
    );
    notifyListeners();
    unawaited(ask(query, filter, more));
  }

  /// The answer to [onSearchFilter], unless something else is searched by now.
  void setFilterResults(
    String query,
    String filter,
    List<Object> items, {
    bool hasMore = false,
    String? error,
  }) {
    if (searchState.query.trim() != query) return;
    _filterPages[filter] = (
      items: items,
      loading: false,
      hasMore: hasMore,
      error: error,
    );
    notifyListeners();
  }

  /// What the Search page lists: [Track]s and [CatalogEntity]s.
  List<Object> searchItems() {
    final filter = searchFilter;
    if (searchState.scope == Scope.library || onCatalogSearch == null) {
      return filteredSearchResults();
    }
    if (_ownPage(filter)) return _filterPages[filter]?.items ?? const [];
    if (filter == 'songs') {
      return [for (final t in _catalogTracks) if (!isMusicVideo(t)) t];
    }
    return _mixed ??= mixResults(
      _resultsFor,
      _catalogTracks,
      _searchEntities,
      best: _searchBest,
    );
  }

  /// Called near the end of the list, as often as it scrolls.
  void searchMore() {
    final filter = searchFilter;
    if (_ownPage(filter)) {
      if (_filterPages[filter]?.hasMore ?? false) _askFilter(filter, more: true);
      return;
    }
    if (!searchHasMore || _searchingMore || _searchLoading) return;
    _searchingMore = true;
    unawaited(onSearchMore!().whenComplete(() => _searchingMore = false));
  }

  void addSearchResults(List<Track> tracks, {required bool hasMore}) {
    final known = {for (final t in _catalogTracks) t.id};
    _catalogTracks = [
      ..._catalogTracks,
      for (final t in tracks)
        if (known.add(t.id)) t,
    ];
    _mixed = null;
    _searchHasMore = hasMore;
    notifyListeners();
  }

  List<SearchSuggestion> _suggestions = const [];
  Timer? _suggestTimer;
  CancelToken _suggestToken = CancelToken();

  /// What the words being typed may become. Empty once something was chosen.
  List<SearchSuggestion> get suggestions => _suggestions;

  /// Earlier searches and artists answer at once, the catalogue a moment
  /// later. Nothing typed yet: the page itself shows what came before.
  void suggestFor(String query) {
    _suggestTimer?.cancel();
    _suggestToken.cancel();
    final asked = query.trim();
    if (asked.isEmpty ||
        searchState.scope == Scope.library ||
        RegExp(r'^(?:https?://|www\.|youtu\.be/)').hasMatch(asked)) {
      return clearSuggestions();
    }
    List<SearchSuggestion> merged(List<SearchSuggestion> found) =>
        mergeSuggestions(asked, _recentSearches, found, known: _knownArtists);
    _suggestions = merged(const []);
    notifyListeners();
    final ask = onSuggest;
    if (ask == null || asked.length < 2) return;
    final token = _suggestToken = CancelToken();
    _suggestTimer = Timer(const Duration(milliseconds: 160), () async {
      try {
        final found = await ask(asked, token);
        if (token.isCancelled) return;
        _suggestions = merged(found);
        notifyListeners();
      } catch (_) {
        // Earlier searches stay; typing on asks again.
      }
    });
  }

  void clearSuggestions() {
    _suggestTimer?.cancel();
    _suggestToken.cancel();
    if (_suggestions.isEmpty) return;
    _suggestions = const [];
    notifyListeners();
  }

  /// Opens the artist or album, or searches for the words.
  void chooseSuggestion(SearchSuggestion s) {
    clearSuggestions();
    if (s.id.isNotEmpty) {
      recordRecentSearch(s.text);
      return openEntity(
        CatalogEntity(
          s.id,
          s.text,
          thumbnail: s.thumbnail,
          kind: s.kind == 'artist' ? EntityKind.artist : EntityKind.album,
        ),
      );
    }
    // A song is found by its title and who sings it.
    final query = s.subtitle.isEmpty || s.thumbnail.isEmpty
        ? s.text
        : '${s.text} ${s.subtitle}';
    updateSearch(query: query, clearSelection: true, scroll: 0);
    recordRecentSearch(query);
  }

  void recordRecentSearch(String query) {
    final trimmed = query.trim();
    if (trimmed.isEmpty) return;
    _recentSearches.removeWhere((q) => q.toLowerCase() == trimmed.toLowerCase());
    _recentSearches.insert(0, trimmed);
    if (_recentSearches.length > 20) {
      _recentSearches.removeRange(20, _recentSearches.length);
    }
    _settingsChanged();
  }

  void removeRecentSearch(String query) {
    _recentSearches.remove(query);
    _suggestions = [
      for (final s in _suggestions)
        if (!s.recent || s.text != query) s,
    ];
    _settingsChanged();
  }

  List<Object> get recentOpened => List.unmodifiable(_recentOpened);

  static String _idOf(Object item) => switch (item) {
    Track(:final id) => id,
    CatalogEntity(:final id) => id,
    _ => '',
  };

  /// A [Track] or [CatalogEntity] chosen on the Search page.
  void recordOpened(Object item) {
    final id = _idOf(item);
    if (id.isEmpty || item is Track && item.live) return;
    _recentOpened
      ..removeWhere((o) => _idOf(o) == id)
      ..insert(0, item);
    if (_recentOpened.length > 20) _recentOpened.length = 20;
    _settingsChanged();
  }

  void removeOpened(Object item) {
    final id = _idOf(item);
    _recentOpened.removeWhere((o) => _idOf(o) == id);
    _settingsChanged();
  }

  static final _artistId = RegExp(r'^UC[\w-]{22}$');

  /// Remembers an artist for the next time their name is typed.
  void _rememberArtist(CatalogEntity artist) {
    final id = artist.id, name = artist.title.trim();
    if (!_artistId.hasMatch(id) || name.isEmpty) return;
    final before = _knownArtists.where((a) => a.id == id).firstOrNull;
    final picture = artist.thumbnail.isNotEmpty
        ? artist.thumbnail
        : before?.thumbnail ?? '';
    if (before != null &&
        before == _knownArtists.first &&
        before.title == name &&
        before.thumbnail == picture) {
      return;
    }
    _knownArtists
      ..remove(before)
      ..insert(
        0,
        CatalogEntity(
          id,
          name,
          thumbnail: picture,
          kind: EntityKind.artist,
        ),
      );
    if (_knownArtists.length > 200) _knownArtists.length = 200;
    _settingsChanged();
  }

  void clearRecentSearches() {
    _recentSearches.clear();
    _recentOpened.clear();
    _suggestions = [
      for (final s in _suggestions)
        if (!s.recent) s,
    ];
    _settingsChanged();
  }

  /// The listener's playlists with the searched words in their name.
  List<Playlist> searchedPlaylists() {
    if (searchState.scope != Scope.library) return const [];
    final q = searchState.query.trim().toLowerCase();
    return [
      for (final p in _library.playlists)
        if (p.name.toLowerCase().contains(q)) p,
    ];
  }

  List<Track> filteredSearchResults() {
    final q = searchState.query.trim().toLowerCase();
    final pool = searchState.scope == Scope.library
        ? savedTracks
        : _catalogTracks;
    if (q.isEmpty) return pool;
    // A live catalog already matched the query server-side (lyrics, typos).
    if (searchState.scope == Scope.catalog && onCatalogSearch != null) {
      return pool;
    }
    return pool
        .where(
          (t) =>
              t.title.toLowerCase().contains(q) ||
              t.artist.toLowerCase().contains(q),
        )
        .toList();
  }

  // ---- Appearance ----
  void setThemeMode(BreezeThemeMode mode) {
    _themeMode = mode;
    _followSystem = false;
    _settingsChanged();
  }

  void setFollowSystem(bool value) {
    _followSystem = value;
    _settingsChanged();
  }

  /// Told by the app whenever the device changes between light and dark.
  void setSystemBrightness(Brightness value, {bool notify = true}) {
    if (value == _systemBrightness) return;
    _systemBrightness = value;
    if (notify && _followSystem) notifyListeners();
  }

  void setAccent(BreezeAccent value) {
    _accent = value;
    _settingsChanged();
  }

  void setGlassTint(bool value) {
    _glassTint = value;
    _settingsChanged();
  }

  /// The colour of the current cover, or null if it has none to read.
  void setArtColor(Color? value) {
    if (value == _artColor) return;
    _artColor = value;
    notifyListeners();
  }

  /// The open parts of Settings, kept while Breeze runs.
  final Set<String> openSettings = {'about'};

  void toggleSettings(String part) {
    if (!openSettings.remove(part)) openSettings.add(part);
    notifyListeners();
  }

  void setGlassAppearance(GlassAppearance value) {
    _glassAppearance = value;
    _settingsChanged();
  }

  // ---- Playback & Queue actions ----
  /// Radio stations play on this device only: other devices and older apps in
  /// a room could not open them.
  bool _liveAllowed(Track track) {
    if (!track.live) return true;
    if (!togetherActive && _remote == null) return true;
    showToast(
      i18n.t(
        togetherActive
            ? 'Live radio does not work in Breeze Together.'
            : 'Live radio plays on this device only.',
      ),
    );
    return false;
  }

  /// Plays and keeps a stream address typed in by hand. Returns what is wrong
  /// with it, or null.
  String? addCustomStation(String url, {String name = ''}) {
    if (url.trim().isEmpty) return i18n.t('Enter a stream address.');
    final Track station;
    try {
      station = customStation(url.trim(), name: name);
    } on FormatException {
      return i18n.t('This is not a stream address.');
    }
    if (!playsHere(station, secureOnly: radio?.secureOnly ?? false)) {
      return i18n.t('Android only plays streams that start with https://.');
    }
    if (!isFavoriteStation(station)) toggleFavoriteStation(station);
    unawaited(playTrack(station));
    return null;
  }

  /// Takes what was typed on the Search page to the radio directory.
  void openRadioSearch(String name) {
    searchStations(name, now: true);
    setRoute(BreezeRoute.radio);
  }

  Future<void> playTrack(Track track, {List<Track>? contextTracks}) async {
    if (!_liveAllowed(track)) return;
    final whole = contextTracks ?? [track];
    // The rest of a list comes along without what is blocked. Where that is
    // all of it, such as a blocked artist's own album, it was chosen.
    final wanted = [
      for (final t in whole)
        if (t.id == track.id || !blocks.blocks(t)) t,
    ];
    final list = wanted.length < 2 && blocks.blocks(track) ? whole : wanted;
    final idx = list.indexWhere((t) => t.id == track.id);
    final entries = [for (final t in list) QueueEntry(t)];
    if (await _relay('play', {
      'track': entries[max(0, idx)].toJson(),
      'queue': [for (final e in entries) e.toJson()],
      'index': max(0, idx),
    })) {
      return;
    }
    _unshuffled = const [];
    _shuffle = false;
    container
        .read(queueProvider.notifier)
        .replace(
          Timeline(
            entries,
            index: idx < 0 ? 0 : idx,
            autoplay: localTimeline.autoplay,
          ),
        );
    if (learning && !track.live) _setLibrary(_library.recordPlay(track));
    await player.load(
      track,
      picked: true,
      at: _start(track),
      play: true,
    );
  }

  /// Where [continueQuran] starts, for that one song.
  ({String id, Duration at})? _startAt;
  Duration _start(Track track) {
    final chosen = _startAt;
    _startAt = null;
    if (chosen?.id == track.id) return chosen!.at;
    return startPositionFor?.call(track) ?? Duration.zero;
  }

  /// Goes on with the recitation heard last, and with the surahs after it.
  Future<void> continueQuran() async {
    final stop = quranStop;
    if (stop == null) return;
    final code = stop.track.recitation?.code;
    final reciter = reciters.where((r) => r.code == code).firstOrNull;
    _startAt = (id: stop.track.id, at: stop.at);
    await playTrack(
      stop.track,
      contextTracks: reciter == null ? [stop.track] : recitationsBy(reciter),
    );
  }

  Future<void> togglePlayPause() async {
    final track = currentTrack;
    if (track == null) return;
    if (await _relay(isPlaying ? 'pause' : 'resume')) return;
    if (playback.phase == Phase.idle) {
      await player.load(
        track,
        at: startPositionFor?.call(track) ?? Duration.zero,
        play: true,
      );
    } else {
      await player.setPlaying(!isPlaying);
    }
    notifyListeners();
  }

  Future<void> nextTrack() async {
    if (await _relay('next')) return;
    final queue = container.read(queueProvider.notifier);
    if (timeline.upcoming.isEmpty &&
        _repeatMode == BreezeRepeatMode.all &&
        timeline.entries.isNotEmpty) {
      onSkip?.call();
      await queue.select(timeline.entries.first.queueId);
      return;
    }
    if (timeline.upcoming.isNotEmpty) onSkip?.call();
    await queue.next();
  }

  /// Like Breeze: more than 3 s in restarts the track, otherwise goes back.
  Future<void> previousTrack() async {
    if (await _relay('previous')) return;
    if (!isLive && playback.position > const Duration(seconds: 3) ||
        timeline.index <= 0) {
      await player.seek(Duration.zero);
      return;
    }
    await container.read(queueProvider.notifier).previous();
  }

  Future<void> seekTo(Duration position) async {
    if (isLive) return;
    if (await _relay('seek', {'seconds': position.inMilliseconds / 1000})) {
      return;
    }
    await player.seek(position);
  }

  /// Seeks relative to the current position (keyboard Left/Right).
  Future<void> seekBy(Duration delta) {
    if (isLive) return Future.value();
    final length = totalDuration;
    var target = playback.position + delta;
    if (target.isNegative) target = Duration.zero;
    if (length > Duration.zero && target > length) target = length;
    return seekTo(target);
  }

  /// Shuffles the upcoming entries; turning it off restores their order.
  void toggleShuffle() {
    if (_controls('shuffle', {'value': !shuffle})) return;
    _shuffle = !_shuffle;
    unawaited(_relay('shuffle', {'value': _shuffle}));
    final tl = timeline;
    if (tl.index >= 0 && tl.upcoming.length > 1) {
      final head = tl.entries.take(tl.index + 1).toList();
      final upcoming = tl.upcoming.toList();
      if (_shuffle) {
        _unshuffled = [for (final e in upcoming) e.queueId];
        upcoming.shuffle();
      } else if (_unshuffled.isNotEmpty) {
        final order = {
          for (final (i, id) in _unshuffled.indexed) id: i,
        };
        upcoming.sort(
          (a, b) => (order[a.queueId] ?? 1 << 30).compareTo(
            order[b.queueId] ?? 1 << 30,
          ),
        );
        _unshuffled = const [];
      }
      container
          .read(queueProvider.notifier)
          .replace(tl.update(entries: [...head, ...upcoming]));
    }
    _settingsChanged();
  }

  void cycleRepeat() => setRepeatMode(switch (repeatMode) {
    BreezeRepeatMode.off => BreezeRepeatMode.all,
    BreezeRepeatMode.all => BreezeRepeatMode.one,
    BreezeRepeatMode.one => BreezeRepeatMode.off,
  });

  void setRepeatMode(BreezeRepeatMode mode) {
    if (_controls('repeat', {'value': mode.name})) return;
    _repeatMode = mode;
    unawaited(_relay('repeat', {'value': mode.name}));
    _syncRepeat();
    _settingsChanged();
  }

  /// The single mode button in the player, the notification and lock screen:
  /// off → repeat one → repeat all → shuffle → off.
  void cyclePlaybackMode() {
    if (shuffle) {
      toggleShuffle();
      if (repeatMode != BreezeRepeatMode.off) {
        setRepeatMode(BreezeRepeatMode.off);
      }
      return;
    }
    switch (repeatMode) {
      case BreezeRepeatMode.off:
        setRepeatMode(BreezeRepeatMode.one);
      case BreezeRepeatMode.one:
        setRepeatMode(BreezeRepeatMode.all);
      case BreezeRepeatMode.all:
        setRepeatMode(BreezeRepeatMode.off);
        toggleShuffle();
    }
  }

  static const podcastSpeeds = [0.75, 1.0, 1.25, 1.5, 1.75, 2.0];

  /// Music and recitations always play as recorded.
  bool get hasSpeed => currentTrack?.kind == 'podcasts';

  /// `1×`, `1.25×`.
  static String speedLabel(double rate) =>
      '${rate.toStringAsFixed(2).replaceFirst(RegExp(r'\.?0+$'), '')}×';

  void cyclePodcastSpeed() => setPlaybackRate(
    podcastSpeeds.where((s) => s > playbackRate + 0.001).firstOrNull ??
        podcastSpeeds.first,
  );

  void toggleAutoplay() {
    if (_controls('autoplay', {'value': !timeline.autoplay})) return;
    toggleLocalAutoplay();
  }

  /// This device's own setting, whatever it controls.
  void toggleLocalAutoplay() {
    final tl = localTimeline;
    container
        .read(queueProvider.notifier)
        .replace(tl.update(autoplay: !tl.autoplay));
    _settingsChanged();
  }

  /// Sends a queue edit to where the queue lives: the controlled device, or
  /// the host of the room.
  bool _editedElsewhere(Json edit) =>
      _controls('queueEdit', edit) || (onEditRoomQueue?.call(edit) ?? false);

  /// A song someone picks here; in a room it carries their name.
  QueueEntry _picked(Track track) {
    final me = _togetherActive
        ? _togetherMembers.where((m) => m['id'] == _togetherMe).firstOrNull
        : null;
    return QueueEntry(
      track,
      origin: Origin.manual,
      addedBy: '${me?['displayName'] ?? ''}',
      addedById: me == null ? '' : _togetherMe,
    );
  }

  /// Moves an upcoming song in front of [before], or to the end.
  void moveInQueue(String queueId, {String? before}) {
    if (queueId == before) return;
    final tl = timeline;
    final entry = tl.upcoming.where((e) => e.queueId == queueId).firstOrNull;
    final target = tl.upcoming.where((e) => e.queueId == before).firstOrNull;
    if (entry == null || before != null && target == null) return;
    if (_remote != null) {
      final auto = entry.origin == Origin.autoplay;
      final ontoAuto = target?.origin == Origin.autoplay;
      if (auto && target != null && !ontoAuto) {
        _controls('queueEdit', {'action': 'promote', 'queueId': queueId});
      }
      _controls('queueEdit', {
        'action': 'move',
        'queueId': queueId,
        // A chosen song stays in front of the suggestions.
        'beforeId': !auto && ontoAuto ? null : before,
      });
      return;
    }
    if (_editedElsewhere({
      'action': 'move',
      'queueId': queueId,
      'beforeId': before,
    })) {
      return;
    }
    container
        .read(queueProvider.notifier)
        .replace(tl.place(queueId, before: before));
    notifyListeners();
  }

  bool canNudge(String queueId, {required bool up}) {
    final list = timeline.upcoming.toList();
    final i = list.indexWhere((e) => e.queueId == queueId);
    if (i < 0) return false;
    final other = i + (up ? -1 : 1);
    return other >= 0 &&
        other < list.length &&
        // Down past the last chosen song would do nothing.
        (up ||
            list[i].origin == Origin.autoplay ||
            list[other].origin != Origin.autoplay);
  }

  /// One place up or down, for a remote control.
  void nudgeInQueue(String queueId, {required bool up}) {
    if (!canNudge(queueId, up: up)) return;
    final list = timeline.upcoming.toList();
    final i = list.indexWhere((e) => e.queueId == queueId);
    moveInQueue(
      queueId,
      before: up ? list[i - 1].queueId : list.elementAtOrNull(i + 2)?.queueId,
    );
  }

  void clearHistory() {
    if (_editedElsewhere({'action': 'clearPlayed'})) return;
    final cur = timeline.current;
    if (cur == null) return;
    final kept = [cur, ...timeline.upcoming];
    container
        .read(queueProvider.notifier)
        .replace(Timeline(kept, index: 0, autoplay: timeline.autoplay));
    notifyListeners();
  }

  Future<void> selectQueueEntry(String queueId) async {
    if (await _relay('selectQueue', {'queueId': queueId})) return;
    await container.read(queueProvider.notifier).select(queueId, picked: true);
  }

  /// Appends a track to the end of the manual queue (before AutoPlay picks).
  void addToQueue(Track track) {
    if (!_liveAllowed(track)) return;
    if (_editedElsewhere({
      'action': 'enqueue',
      'tracks': [track.toJson()],
    })) {
      return;
    }
    container.read(queueProvider.notifier).replace(timeline.insert(_picked(track)));
    notifyListeners();
  }

  void removeFromQueue(String queueId) {
    if (timeline.current?.queueId == queueId) return;
    final played = timeline.history.any((e) => e.queueId == queueId);
    if (_editedElsewhere({
      'action': played ? 'removePlayed' : 'remove',
      'queueId': queueId,
    })) {
      return;
    }
    container.read(queueProvider.notifier).replace(timeline.remove(queueId));
    notifyListeners();
  }

  /// Plays [track] and lets AutoPlay follow it with similar songs.
  Future<void> startRadio(Track track) async {
    if (!timeline.autoplay) toggleAutoplay();
    await playTrack(track);
  }

  void playNext(Track track) {
    if (!_liveAllowed(track)) return;
    if (_editedElsewhere({
      'action': 'playNext',
      'tracks': [track.toJson()],
    })) {
      return;
    }
    final entries = List<QueueEntry>.from(timeline.entries);
    final insertAt = (timeline.index + 1).clamp(0, entries.length);
    entries.insert(insertAt, _picked(track));
    container
        .read(queueProvider.notifier)
        .replace(
          Timeline(
            entries,
            index: timeline.index < 0 ? 0 : timeline.index,
            autoplay: timeline.autoplay,
          ),
        );
    notifyListeners();
  }

  // ---- Reactions, Playlists, Downloads ----
  void toggleLike([Track? target]) {
    final t = target ?? currentTrack;
    if (t == null) return;
    if (t.live) return toggleFavoriteStation(t);
    final next = _library.reaction(t.id) == Reaction.like
        ? null
        : Reaction.like;
    _setLibrary(_library.react(t, next));
    if (next == Reaction.like &&
        _likeToDownload &&
        t.source == 'youtube' &&
        (!isDownloaded(t.id) || isSmartDownload(t.id))) {
      toggleDownload(t);
    }
    onSmartChanged?.call();
  }

  void toggleDislike([Track? target]) {
    final t = target ?? currentTrack;
    if (t == null || _notForLive(t)) return;
    final next = _library.reaction(t.id) == Reaction.dislike
        ? null
        : Reaction.dislike;
    _setLibrary(_library.react(t, next));
  }

  /// Release Radar looks for new music from everyone followed.
  void toggleFollow(String id, String name) {
    if (_library.follows(id)) {
      _setLibrary(_library.unfollow(id));
    } else if (Library.canFollow(id) && name.trim().isNotEmpty) {
      _setLibrary(_library.follow(id, name));
    } else {
      return;
    }
    unawaited(refreshReleases());
  }

  /// The phone's share sheet, a code to scan on a TV, or the clipboard.
  void shareTrack([Track? target]) {
    final t = target ?? currentTrack;
    final url = t == null ? '' : shareUrlFor(t);
    if (url.isEmpty) return;
    if (isTv) return openSheet(BreezeSheetType.share, track: t);
    if (phone case final phone?) return unawaited(phone.share(url));
    copyTrackLink(t);
  }

  /// On and connected: only a switch. Not connected yet: asks for that first.
  void setScrobbling(ScrobbleService service, bool on) {
    final s = scrobbler;
    if (s == null) return;
    if (s.connected(service)) return unawaited(s.setEnabled(service, on));
    if (on) connectScrobbling(service);
  }

  void connectScrobbling(ScrobbleService service) {
    scrobbleService = service;
    openSheet(BreezeSheetType.scrobble);
  }

  void disconnectScrobbling(ScrobbleService service) => unawaited(
    scrobbler?.disconnect(service).catchError((Object e) {
      showToast(i18n.t('$e'));
    }),
  );

  void copyTrackLink([Track? target]) {
    final t = target ?? currentTrack;
    final url = t == null ? '' : shareUrlFor(t);
    if (url.isEmpty) return;
    unawaited(Clipboard.setData(ClipboardData(text: url)));
    showToast(i18n.t('Link copied'));
  }

  /// Says why a button does nothing for a radio station.
  bool _notForLive(Track track) {
    if (track.live) showToast(i18n.t('Not available for live radio.'));
    return track.live;
  }

  /// Dislikes the current track and moves on, or pauses when nothing is next.
  Future<void> dislikeAndSkip() async {
    final track = currentTrack;
    if (track == null || _notForLive(track)) return;
    _setLibrary(_library.react(track, Reaction.dislike));
    if (timeline.upcoming.isEmpty && repeatMode != BreezeRepeatMode.all) {
      if (isPlaying) await togglePlayPause();
    } else {
      await nextTrack();
    }
  }

  void addToPlaylist(String playlistId, [Track? target]) {
    final t = target ?? currentTrack;
    if (t == null || _notForLive(t)) return;
    final existing = _library.playlists.where((p) => p.id == playlistId);
    if (existing.isEmpty) return;
    final p = existing.first;
    if (p.tracks.any((x) => x.id == t.id)) return;
    _setLibrary(_library.savePlaylist(p.withTracks([...p.tracks, t])));
  }

  void createPlaylist(String name, {Track? initialTrack}) {
    final clean = name.trim();
    if (clean.isEmpty) return;
    final id = 'pl-${DateTime.now().millisecondsSinceEpoch}';
    final p = Playlist(
      id,
      clean,
      tracks: [if (initialTrack != null) initialTrack],
    );
    _setLibrary(_library.savePlaylist(p));
  }

  void toggleDownload([Track? target]) {
    final t = target ?? currentTrack;
    if (t == null || _notForLive(t)) return;
    if (isDownloaded(t.id) && isSmartDownload(t.id)) {
      // Theirs from now on, so it is never removed to make room.
      if (onDownloadTrack != null) unawaited(onDownloadTrack!(t));
      showToast(i18n.t('Kept offline until you remove it.'));
      return;
    }
    final status = _downloads[t.id]?.status;
    if (status == DownloadStatus.paused || status == DownloadStatus.error) {
      resumeDownload(t);
      return;
    }
    if (_downloadedIds.contains(t.id)) {
      _downloadedIds.remove(t.id);
      _downloadProgress.remove(t.id);
      if (onRemoveDownload != null) unawaited(onRemoveDownload!(t));
    } else {
      _downloadedIds.add(t.id);
      if (onDownloadTrack != null) unawaited(onDownloadTrack!(t));
    }
    notifyListeners();
  }

  /// Downloads what is not saved yet from a playlist or a list.
  void downloadAll(Iterable<Track> tracks) {
    final missing = [
      for (final t in tracks)
        if (!isDownloaded(t.id) || isSmartDownload(t.id)) t,
    ];
    missing.forEach(toggleDownload);
    showToast(
      missing.isEmpty
          ? i18n.t('Already downloaded.')
          : i18n.countLabel(
              missing.length,
              '{count} item added to downloads.',
              '{count} items added to downloads.',
            ),
    );
  }

  void pauseDownload(Track track) {
    if (onPauseDownload != null) unawaited(onPauseDownload!(track));
  }

  /// Continues a paused download or retries a failed one.
  void resumeDownload(Track track) {
    _downloadedIds.add(track.id);
    if (onDownloadTrack != null) unawaited(onDownloadTrack!(track));
    notifyListeners();
  }

  /// Deletes several downloads. Likes and playlists are not touched.
  void removeDownloads(Iterable<Track> tracks) {
    tracks.toList().forEach(removeDownload);
  }

  void removeDownload(Track track) {
    if (isSmartDownload(track.id)) skipSmart(track.id);
    _downloadedIds.remove(track.id);
    _downloads.remove(track.id);
    _downloadProgress.remove(track.id);
    if (onRemoveDownload != null) unawaited(onRemoveDownload!(track));
    notifyListeners();
  }

  // ---- Blocking ----
  /// Never suggests [track] again, and moves on if it plays right now.
  void blockSong(Track track) => _block(
    track,
    blocks.withSong(track),
    i18n.t('Song blocked'),
  );

  void blockArtist(Track track) {
    final artist = BlockList.artistsOf(track).firstOrNull;
    if (artist == null) return;
    _block(
      track,
      blocks.withArtist(artist),
      i18n.t('{name} is blocked', {'name': artist.name}),
    );
  }

  void _block(Track track, BlockList next, String message) {
    final before = blocks;
    setBlocks(next);
    showToast(
      message,
      stays: const Duration(seconds: 6),
      action: (label: i18n.t('Undo'), run: () => setBlocks(before)),
    );
    final playing = _remote == null ? currentTrack : null;
    if (playing != null && next.blocks(playing) && isPlaying) {
      unawaited(timeline.upcoming.isEmpty ? togglePlayPause() : nextTrack());
    }
  }

  /// Plays another version of the current song in its place in the queue.
  Future<void> playVersion(Track track) async {
    playNext(track);
    await nextTrack();
  }

  // ---- Lyrics ----
  void setLyrics(Lyrics? value) {
    _lyrics = value;
    _lyricsDelaySec = (value?.delayMs ?? 0) / 1000;
    refreshLyricExtras();
  }

  void adjustLyricsDelay(double deltaSec) {
    _lyricsDelaySec = (_lyricsDelaySec + deltaSec).clamp(-30.0, 30.0);
    if (_lyrics != null) {
      _lyrics = _lyrics!.delayed(_lyricsDelaySec);
      final track = currentTrack;
      if (track != null && onLyricsDelayChanged != null) {
        onLyricsDelayChanged!(track, _lyricsDelaySec, _lyrics!.versionId);
      }
    }
    notifyListeners();
  }

  // ---- EQ, Timer, Together, Play On, Volume ----
  void setVolume(double value) {
    if (_controls('volume', {'value': value.clamp(0.0, 1.0)})) return;
    setLocalVolume(value);
  }

  /// This device's own volume, whatever it controls.
  void setLocalVolume(double value) {
    _volume = value.clamp(0.0, 1.0);
    if (_volume > 0.001) _volumeBeforeMute = _volume;
    if (onVolumeChanged != null) unawaited(onVolumeChanged!(_volume));
    _settingsChanged();
  }

  void toggleMute() {
    if (volume <= 0.001) {
      setVolume(_volumeBeforeMute > 0.05 ? _volumeBeforeMute : 0.78);
    } else {
      _volumeBeforeMute = volume;
      setVolume(0);
    }
  }

  void setEqEnabled(bool enabled) {
    _eqEnabled = enabled;
    _soundChanged();
  }

  void selectEqPreset(String name) {
    final bands = eq.presets[name];
    if (bands == null) return;
    _eqPreset = name;
    _eqBands = List<int>.from(bands);
    _soundChanged();
  }

  /// Selects or clears the independent Headset Profile without overwriting
  /// the user's EQ preset or custom band sliders.
  void selectAutoEq(String? id) {
    if (id == null || id.isEmpty) {
      _autoEqProfileId = null;
      _rememberProfile(null);
      _eqChanged();
      return;
    }
    if (!eq.autoEq.containsKey(id)) return;
    _autoEqProfileId = id;
    _lastProfileId = id;
    _rememberProfile(id);
    _eqChanged();
  }

  void _rememberProfile(String? id) {
    _headsetCandidates = const [];
    final output = _output;
    if (!_autoHeadset || output == null) return;
    if (id == null && output.speaker) {
      _headsets.remove(output.key);
    } else {
      _headsets.remove(output.key); // Newest last.
      _headsets[output.key] = id ?? '';
      while (_headsets.length > 40) {
        _headsets.remove(_headsets.keys.first);
      }
    }
  }

  /// The system switched to another output. Bluetooth headsets hop through the
  /// speakers while they connect, so later changes wait until things settle.
  void outputChanged(AudioOutput? value) {
    _outputTimer?.cancel();
    if (value == null || value == _output) return;
    if (_output == null) return _applyOutput(value);
    _outputTimer = Timer(
      const Duration(milliseconds: 600),
      () => _applyOutput(value),
    );
  }

  void _applyOutput(AudioOutput value) {
    // What the last output sounded like is still set; it gets that back.
    _rememberSound();
    _output = value;
    final sound = _deviceSound && _recallSound();
    _rememberSound();
    final profile = _followHeadset(value);
    sound || profile ? _eqChanged() : _settingsChanged();
  }

  DeviceSound get _sound => (
    enabled: _eqEnabled,
    preset: _eqPreset,
    bands: List.unmodifiable(_eqBands),
    bass: _bassBoost,
    spatial: _spatialMode,
  );

  /// The listener changed the sound; it belongs to what they listen on.
  void _soundChanged() {
    _rememberSound();
    _eqChanged();
  }

  void _rememberSound() {
    final key = _output?.key ?? '';
    if (!_deviceSound || key.isEmpty) return;
    _sounds.remove(key);
    _sounds[key] = _sound;
    while (_sounds.length > 40) {
      _sounds.remove(_sounds.keys.first);
    }
  }

  /// Sets what the current output sounded like last time. A new one keeps
  /// what is playing. Returns whether anything changed.
  bool _recallSound() {
    final known = _sounds[_output?.key];
    if (known == null) return false;
    final now = _sound;
    if (listEquals(known.bands, now.bands) &&
        (known.enabled, known.preset, known.bass, known.spatial) ==
            (now.enabled, now.preset, now.bass, now.spatial)) {
      return false;
    }
    _eqEnabled = known.enabled;
    _eqPreset = known.preset;
    _eqBands = List.of(known.bands);
    _bassBoost = known.bass;
    _spatialMode = known.spatial;
    return true;
  }

  /// Off keeps one sound everywhere. On starts from what is playing now.
  void setDeviceSound(bool enabled) {
    if (_deviceSound == enabled) return;
    _deviceSound = enabled;
    _rememberSound();
    _settingsChanged();
  }

  /// Picks the Headset Profile for [value]. Returns whether it changed.
  bool _followHeadset(AudioOutput value) {
    _headsetCandidates = const [];
    if (!_autoHeadset) return false;
    final known = _headsets[value.key];
    if (known == null && !value.speaker) {
      final matches = matchHeadset(value.name);
      final last = _lastProfileId;
      _headsetCandidates = matches.isNotEmpty
          ? matches
          // A jack cannot say what is in it; offer what was used before.
          : last != null && value.jack
          ? [last]
          : const [];
    }
    final next = known != null
        ? (eq.autoEq.containsKey(known) ? known : null)
        // Do not interrupt a profile that is already right while asking.
        : _headsetCandidates.length == 1 &&
              _headsetCandidates.single == _autoEqProfileId
        ? _autoEqProfileId
        : null;
    final changed = next != _autoEqProfileId;
    _autoEqProfileId = next;
    return changed;
  }

  /// No answer: nothing changes, and Breeze asks again another day.
  void dismissHeadset() {
    if (_headsetCandidates.isEmpty) return;
    _headsetCandidates = const [];
    notifyListeners();
  }

  void answerHeadset(HeadsetChoice choice, String profile) {
    if (_headsetCandidates.isEmpty) return;
    switch (choice) {
      case HeadsetChoice.always:
        selectAutoEq(profile);
      case HeadsetChoice.once:
        _headsetCandidates = const [];
        _autoEqProfileId = profile;
        _eqChanged();
      case HeadsetChoice.never:
        selectAutoEq(null);
    }
  }

  void setAutoHeadset(bool enabled) {
    if (_autoHeadset == enabled) return;
    _autoHeadset = enabled;
    _headsetCandidates = const [];
    final output = _output;
    final changed = enabled && output != null && _followHeadset(output);
    changed ? _eqChanged() : _settingsChanged();
  }

  void setEqBand(int index, int db) {
    if (index < 0 || index >= 10) return;
    _eqBands[index] = db.clamp(-12, 12);
    _eqPreset = 'custom';
    _soundChanged();
  }

  void setBassBoost(int db) {
    final next = db.clamp(0, 10);
    if (_bassBoost == next) return;
    _bassBoost = next;
    _soundChanged();
  }

  void setSpatialMode(eq.SpatialMode mode) {
    if (_spatialMode == mode) return;
    _spatialMode = mode;
    _soundChanged();
  }

  void setSleepTimer({Duration? after, bool endOfTrack = false, String? label}) {
    // A station never ends.
    if (endOfTrack && isLive) return;
    player.sleep(after: after, endOfTrack: endOfTrack);
    _sleepTimerLabel = label ?? (endOfTrack ? 'End of track' : 'Off');
    _sleepLabelTimer?.cancel();
    _sleepCheck?.cancel();
    _sleepDeadline = after == null ? null : now().add(after);
    if (after != null) {
      // A phone asleep with the music paused stops timers, but not the clock.
      _sleepCheck = Timer.periodic(const Duration(seconds: 15), (_) {
        if (!now().isBefore(_sleepDeadline!)) unawaited(sleepNow());
      });
      _sleepLabelTimer = Timer(after, () {
        _sleepCheck?.cancel();
        // The timer was set for what the player shows.
        _controls('pause');
        _sleepTimerLabel = 'Off';
        _sleepDeadline = null;
        notifyListeners();
      });
    }
    onSleepChanged?.call(_sleepDeadline);
    notifyListeners();
  }

  /// The time is up, by the clock or by Android's own alarm.
  Future<void> sleepNow() async {
    if (_sleepDeadline == null) return;
    setSleepTimer(label: 'Off');
    _controls('pause');
    await player.setPlaying(false);
  }

  void setTogetherGuestsCanControl(bool value) {
    _togetherGuestsCanControl = value;
    if (_togetherActive && _togetherHost && onGuestControlChanged != null) {
      unawaited(onGuestControlChanged!(value));
    }
    notifyListeners();
  }

  /// Starts a room. With a live backend ([onStartTogether]) the room code
  /// arrives through [setTogetherState]; offline demos get [code] directly.
  void startTogetherSession({String code = 'BRZ-429'}) {
    stopRemote();
    _togetherError = null;
    if (onStartTogether != null) {
      _togetherBusy = true;
      notifyListeners();
      unawaited(
        onStartTogether!(_togetherGuestsCanControl).catchError(
          (Object e) => setTogetherState(active: false, error: '$e'),
        ),
      );
      return;
    }
    _togetherActive = true;
    _togetherHost = true;
    _togetherCode = code;
    _togetherCount = 1;
    notifyListeners();
  }

  void joinTogetherSession(String code) {
    final clean = code.trim().toUpperCase();
    if (clean.isEmpty) return;
    stopRemote();
    _togetherError = null;
    if (onJoinTogether != null) {
      _togetherBusy = true;
      notifyListeners();
      unawaited(
        onJoinTogether!(clean).catchError(
          (Object e) => setTogetherState(active: false, error: '$e'),
        ),
      );
      return;
    }
    _togetherActive = true;
    _togetherHost = false;
    _togetherCode = clean;
    _togetherCount = 2;
    notifyListeners();
  }

  /// An invite opened from a link, waiting for the user to press Join.
  String get togetherDraft => _togetherDraft;
  String _togetherDraft = '';
  void setTogetherDraft(String code) {
    _togetherDraft = code;
    notifyListeners();
  }

  void leaveTogetherSession() {
    if (onLeaveTogether != null) unawaited(onLeaveTogether!());
    setTogetherState(active: false);
  }

  /// The room is kept while its connection is made again.
  bool get togetherReconnecting => _togetherReconnecting;
  bool _togetherReconnecting = false;
  void setTogetherReconnecting() {
    _togetherReconnecting = true;
    notifyListeners();
  }

  /// The room this device lost, to go back to with one press.
  String get togetherRejoin => _togetherRejoin;
  String _togetherRejoin = '';

  /// Backend → UI: room lifecycle and roster updates.
  void setTogetherState({
    required bool active,
    String? me,
    String? code,
    bool? host,
    List<Json>? members,
    bool? guestsCanControl,
    String? error,
    String rejoin = '',
  }) {
    _togetherBusy = false;
    _togetherReconnecting = false;
    _togetherRejoin = rejoin;
    _togetherActive = active;
    _togetherError = error;
    if (!active) {
      _togetherCode = '';
      _togetherCount = 1;
      _togetherMembers = const [];
      _togetherMe = '';
      _togetherHost = false;
    } else {
      if (me != null) _togetherMe = me;
      if (code != null) _togetherCode = code;
      if (host != null) _togetherHost = host;
      if (members != null) {
        _togetherMembers = members;
        _togetherCount = max(1, members.length);
      }
      if (guestsCanControl != null) {
        _togetherGuestsCanControl = guestsCanControl;
      }
    }
    notifyListeners();
  }

  void selectDevice(String device) {
    _activeDeviceName = device;
    if (onSelectDevice != null) unawaited(onSelectDevice!(device));
    _settingsChanged();
  }

  /// Backend → UI: local audio outputs (first entry is the system default).
  void setAvailableDevices(
    List<String> devices, {
    String? active,
    String system = '',
  }) {
    _systemDevice = system;
    _availableDevices
      ..clear()
      ..addAll(devices);
    if (active != null) _activeDeviceName = active;
    if (!_availableDevices.contains(_activeDeviceName) &&
        _availableDevices.isNotEmpty) {
      _activeDeviceName = _availableDevices.first;
    }
    notifyListeners();
  }

  /// Play On: moves playback to (or pulls it from) another Cloud device.
  void transferTo(String deviceId) {
    if (onTransferTo != null) unawaited(onTransferTo!(deviceId));
    closeSheet();
  }

  /// Play On: controls another device in place.
  void controlDevice(
    String deviceId,
    String command, [
    Json payload = const {},
  ]) => onControlDevice?.call(deviceId, command, payload);

  /// Play On: continues here what another device is playing.
  void bringHere(String deviceId) {
    onBringHere?.call(deviceId);
    closeSheet();
  }

  /// Play On: this app's own player becomes the controls of another device.
  void startRemote(String deviceId) {
    onStartRemote?.call(deviceId);
    closeSheet();
  }

  /// Back to this device: takes the music along, or leaves it playing there.
  void stopRemote({bool take = false}) {
    if (_remote != null) onStopRemote?.call(take: take);
  }

  /// Backend → UI: what the controlled device plays; null when none is.
  void setRemote(RemotePlayback? value) {
    if (value == null && _remote == null) return;
    _remote = value;
    notifyListeners();
  }

  /// The controlled device played on for a moment.
  void remoteTick() {
    if (_remote != null) progress._step();
  }

  /// Sends a control to the other device; false when none is controlled.
  bool _controls(String command, [Json payload = const {}]) {
    final remote = _remote;
    if (remote == null) return false;
    onControlDevice?.call(remote.deviceId, command, payload);
    return true;
  }

  /// Takes over the modes of playback that was handed to this device; its
  /// queue already comes in the right order.
  void adoptModes({required bool shuffle, required BreezeRepeatMode repeat}) {
    _shuffle = shuffle;
    _unshuffled = const [];
    _repeatMode = repeat;
    _syncRepeat();
    _settingsChanged();
  }

  void setRemoteDevices(List<Json> devices) {
    _remoteDevices = devices;
    notifyListeners();
  }

  void setCloudUser(Json? user, {String? message}) {
    String name(Json? u) => '${u?['displayName'] ?? ''}'.trim();
    // Renamed on another device: that is newer than a name kept only here.
    if (_cloudUser != null &&
        _cloudUser!['id'] == user?['id'] &&
        name(user).isNotEmpty &&
        name(user) != name(_cloudUser) &&
        !_namePending &&
        _profileName.isNotEmpty) {
      _profileName = '';
      _settingsChanged();
    }
    _cloudUser = user;
    _accountMessage = message;
    notifyListeners();
  }

  void setProfileName(String name) {
    final clean = name.trim();
    final bounded = clean.length > 40 ? clean.substring(0, 40) : clean;
    final pending =
        _cloudUser != null &&
        bounded.isNotEmpty &&
        bounded != '${_cloudUser!['displayName'] ?? ''}'.trim();
    if (_profileName == bounded && _namePending == pending && !pending) return;
    _profileName = bounded;
    _namePending = pending;
    _settingsChanged();
    if (pending) onAvatarChanged?.call();
  }

  /// Whether the account still has to hear of the name chosen here.
  bool get namePending => _namePending;
  bool _namePending = false;

  /// The account took the name, or, with [here], it stays on this device.
  void setSyncedName({bool here = false}) {
    _namePending = false;
    if (!here) _profileName = '';
    _settingsChanged();
  }

  void setProfileAvatarPath(String? path) {
    final clean = path?.trim();
    final next = (clean == null || clean.isEmpty) ? null : clean;
    if (_profileAvatarPath == next) return;
    _profileAvatarPath = next;
    _settingsChanged();
  }

  Future<void> setProfilePicture(Uint8List png) async {
    setProfileAvatarPath(await onKeepAvatar!(png));
    _shareAvatar();
  }

  void removeProfileAvatar() {
    setProfileAvatarPath(null);
    _shareAvatar();
  }

  /// The address of the account's picture that this device shows, or empty for
  /// one that is only here.
  String get syncedAvatar => _syncedAvatar;
  String _syncedAvatar = '';

  /// Whether the account still has to hear of the picture chosen here.
  bool get avatarPending => _avatarPending;
  bool _avatarPending = false;

  /// Host: a picture or name was chosen here that the account has to hear of.
  void Function()? onAvatarChanged;

  /// Host: the server says that the account's picture or name changed.
  void Function()? onAccountChanged;

  /// Only one chosen while signed in goes to the account: those from before
  /// were promised to stay on their device.
  void _shareAvatar() {
    if (_cloudUser == null) return;
    _avatarPending = true;
    _settingsChanged();
    onAvatarChanged?.call();
  }

  /// Whether the picture here was chosen before the account could keep one.
  bool get avatarOnlyHere =>
      _cloudUser != null &&
      _profileAvatarPath != null &&
      _syncedAvatar.isEmpty &&
      !_avatarPending;

  /// Gives the picture of this device to the account, for all devices.
  void shareProfileAvatar() => _shareAvatar();

  /// This device and the account now have the same picture.
  void setSyncedAvatar(String? path, String address) {
    _profileAvatarPath = path;
    _syncedAvatar = address;
    _avatarPending = false;
    _settingsChanged();
  }

  /// Shows the account as signed out, with its picture gone, in one step.
  void signedOut({String? message}) {
    _namePending = false;
    _remoteDevices = const [];
    setSyncedAvatar(null, '');
    setCloudUser(null, message: message);
  }

  /// The account is about to be looked at: asks whether it is still signed in.
  void Function()? onAccountShown;

  // ---- Discovery: Home, Search, Album / Artist / Playlist / Genre ----
  DateTime? _homeAt;

  /// Home as it is shown: asked for when there is none yet, and again after a
  /// few hours, by when more was listened to.
  void freshenHome() {
    final at = _homeAt;
    if (onRefreshHome == null) return;
    if (_homeSections.isEmpty ||
        at != null &&
            DateTime.now().difference(at) > const Duration(hours: 3)) {
      unawaited(refreshHome());
    }
  }

  Future<void> refreshHome() async {
    if (onRefreshHome == null || _homeLoading) return;
    _homeLoading = true;
    _homeError = null;
    notifyListeners();
    try {
      String region;
      do {
        region = _musicRegion;
        await onRefreshHome!();
        // Another country was picked meanwhile.
      } while (region != _musicRegion);
      _homeAt = DateTime.now();
    } catch (e) {
      _homeError = '$e';
    } finally {
      _homeLoading = false;
      notifyListeners();
    }
  }

  List<CatalogSection> _podcastPage = const [];
  bool _podcastsLoading = false;
  String? _podcastsError;
  DateTime? _podcastsAt;
  String _podcastsFor = '';

  List<CatalogSection> get podcastPage =>
      blocks.filter(_podcastPage, ai: blockAi ? aiFilter : null);
  bool get podcastsLoading => _podcastsLoading;
  String? get podcastsError => _podcastsError;

  /// Suggested shows and episodes. Kept for an hour, unless [again] or when
  /// other podcasts became the favourites.
  Future<void> loadPodcasts({bool again = false}) async {
    final ask = onPodcastPage, at = _podcastsAt;
    if (ask == null || _podcastsLoading) return;
    final taste = tasteShows(
      _library,
      now: DateTime.now().millisecondsSinceEpoch,
    ).take(3).join('\n');
    if (!again &&
        at != null &&
        taste == _podcastsFor &&
        DateTime.now().difference(at) < const Duration(hours: 1)) {
      return;
    }
    _podcastsLoading = true;
    _podcastsError = null;
    notifyListeners();
    try {
      _podcastPage = await ask();
      _podcastsAt = DateTime.now();
      _podcastsFor = taste;
    } catch (e) {
      _podcastsError = '$e';
    } finally {
      _podcastsLoading = false;
      notifyListeners();
    }
  }

  void setHome({List<CatalogSection>? sections, List<CatalogEntity>? genres}) {
    if (sections != null) _homeSections = sections;
    if (genres != null) _genres = genres;
    notifyListeners();
  }

  void setSearchResults({
    List<Track>? tracks,
    List<CatalogEntity>? entities,
    String best = '',
    bool loading = false,
    bool hasMore = false,
    String? error,
  }) {
    _searchHasMore = hasMore;
    if (tracks != null) {
      _catalogTracks = List<Track>.from(tracks);
      _searchBest = best;
      _resultsFor = searchState.query;
    }
    _mixed = null;
    if (entities != null) _searchEntities = entities;
    _searchLoading = loading;
    _searchError = error;
    notifyListeners();
  }

  /// Pushes a detail page; the previous route and its scroll stay intact.
  void openEntity(CatalogEntity entity) {
    _suggestTimer?.cancel();
    _suggestToken.cancel();
    _suggestions = const [];
    final back = _route == BreezeRoute.detail
        ? (_details.lastOrNull?.returnRoute ?? BreezeRoute.home)
        : _route;
    if (_route == BreezeRoute.search &&
        const {
          EntityKind.artist,
          EntityKind.album,
          EntityKind.playlist,
        }.contains(entity.kind)) {
      recordOpened(entity);
    }
    if (entity.kind == EntityKind.artist) _rememberArtist(entity);
    _details.add(DetailView(entity, returnRoute: back));
    _activeSheet = null;
    _contextMenuTrack = null;
    _bigPlayerOpen = false;
    _route = BreezeRoute.detail;
    notifyListeners();
    if (onOpenEntity != null) {
      unawaited(
        onOpenEntity!(entity).catchError((Object e) => failDetail(entity, e)),
      );
    }
  }

  void showDetail(CatalogEntity entity, Object page) {
    // Its photo, where only the name was known.
    if (page is ArtistPage) {
      _rememberArtist(
        CatalogEntity(entity.id, page.name, thumbnail: page.thumbnail),
      );
    }
    _replaceDetail(entity, (d) => DetailView(
      d.entity,
      page: page,
      returnRoute: d.returnRoute,
    ));
  }

  void failDetail(CatalogEntity entity, Object error) =>
      _replaceDetail(entity, (d) => DetailView(
        d.entity,
        error: '$error',
        returnRoute: d.returnRoute,
      ));

  void _replaceDetail(CatalogEntity entity, DetailView Function(DetailView) f) {
    final i = _details.lastIndexWhere((d) => d.entity.id == entity.id);
    if (i < 0) return;
    _details[i] = f(_details[i]);
    notifyListeners();
  }

  /// Pops one detail level, or returns to the originating route.
  void closeDetail() {
    if (_details.isEmpty) return;
    final popped = _details.removeLast();
    if (_details.isEmpty) _route = popped.returnRoute;
    notifyListeners();
  }

  void openTrackAlbum(Track track) {
    final album = object(track.catalog?['album']);
    final id = '${album['id'] ?? ''}';
    if (id.isEmpty) return;
    openEntity(CatalogEntity(
      id,
      '${album['title'] ?? track.title}',
      kind: EntityKind.album,
    ));
  }

  /// Opens the page of the artist [id] of this song, or else of its first one.
  /// An old copy of a song may not say who that is, so it is looked up.
  Future<void> openTrackArtist(Track track, {String id = ''}) async {
    final links = artistLinks(track);
    final link =
        links.where((a) => a.id == id && id.isNotEmpty).firstOrNull ??
        links.firstOrNull;
    if (link == null) return;
    if (link.id.isNotEmpty) {
      _openArtist(CatalogEntity(link.id, link.name, kind: EntityKind.artist));
      return;
    }
    if (onFindArtist == null) return;
    closeContextMenu();
    final asked = ++_artistAsked, route = _route, depth = _details.length;
    CatalogEntity? found;
    try {
      found = await onFindArtist!(track);
    } catch (_) {}
    // Something else was opened in the meantime.
    if (asked != _artistAsked || route != _route || depth != _details.length) {
      return;
    }
    if (found == null) {
      showToast(i18n.t('Could not find this artist.'));
    } else {
      _openArtist(found);
    }
  }

  int _artistAsked = 0;

  void _openArtist(CatalogEntity artist) {
    // Their page is already there, perhaps under the player.
    if (_route == BreezeRoute.detail &&
        _details.lastOrNull?.entity.id == artist.id) {
      _activeSheet = null;
      _contextMenuTrack = null;
      _bigPlayerOpen = false;
      notifyListeners();
      return;
    }
    openEntity(artist);
  }

  Future<void> importLink(String text) async {
    if (onImportLink == null || text.trim().isEmpty) return;
    try {
      await onImportLink!(text.trim());
    } catch (e) {
      showToast(i18n.t('Could not import that link.'));
    }
  }

  // ---- Settings: language, playback, categories, downloads ----
  void setLanguage(String preference, {String? systemLanguage}) {
    if (!i18n.languageOptions.any((o) => o.$1 == preference)) return;
    _language = preference;
    if (systemLanguage != null) _systemLanguage = systemLanguage;
    i18n.setLanguage(_language, _systemLanguage);
    _settingsChanged();
    if (translateLyrics) refreshLyricExtras();
  }

  /// Whose music Home shows: two letters, or [autoRegion].
  String get musicRegion => _musicRegion;
  String _musicRegion = autoRegion;

  void setMusicRegion(String code) {
    final next = musicRegionOf(code);
    if (next == _musicRegion) return;
    _musicRegion = next;
    _settingsChanged();
    unawaited(refreshHome());
  }

  void setCrossfade(int seconds) {
    _crossfadeSeconds = const [0, 2, 4, 6].contains(seconds) ? seconds : 0;
    player.crossfade = Duration(seconds: _crossfadeSeconds);
    _settingsChanged();
  }

  void setQuality(Quality value) {
    player.quality = value;
    _settingsChanged();
  }

  void setPlaybackRate(double rate) {
    if (_controls('podcastSpeed', {'value': rate.clamp(0.5, 3.0)})) return;
    _playbackRate = rate.clamp(0.5, 3.0);
    if (onRateChanged != null) unawaited(onRateChanged!(_playbackRate));
    _settingsChanged();
  }

  void setLikeToDownload(bool value) {
    _likeToDownload = value;
    _settingsChanged();
  }

  void setWifiOnlyDownloads(bool value) {
    _wifiOnlyDownloads = value;
    onWifiOnlyChanged?.call(value);
    _settingsChanged();
  }

  void setCacheAudio(bool value) {
    _cacheAudio = value;
    onCacheAudioChanged?.call(value);
    _settingsChanged();
  }

  /// The TV's letters in the order of a computer's keyboard.
  bool get tvQwerty => _tvQwerty;
  bool _tvQwerty = false;
  void setTvQwerty(bool value) {
    _tvQwerty = value;
    _settingsChanged();
  }

  void setNormalizeVolume(bool value) {
    _normalizeVolume = value;
    onNormalizeChanged?.call(value);
    _settingsChanged();
  }

  void setOpeningAnimation(String value) {
    _openingAnimation = OpeningStyle.normalize(value);
    _settingsChanged();
  }

  /// Starts the chosen opening, or the next random one.
  void playOpening() {
    final style = OpeningStyle.pick(_openingAnimation, _lastOpening, Random());
    if (style == null) return;
    _lastOpening = style;
    _opening = style;
    _settingsChanged();
  }

  void openingDone() {
    if (_opening == null) return;
    _opening = null;
    notifyListeners();
    if (_newsWaiting) _announceNews();
  }

  /// Goes up when "What's new" has something else to tell.
  static const news = 1;
  int _newsSeen = 0;
  bool _newsWaiting = false;
  Timer? _newsTimer;

  /// Where "Support Breeze" leads.
  String supportPage = breezeSupportPage;

  /// Opens "What's new" by itself once, after the opening, and never again.
  void offerNews() {
    if (_newsSeen >= news) return;
    _newsWaiting = true;
    if (_opening == null) _announceNews();
  }

  bool _glassHinted = false;

  /// Something is in front of the player and the menus the hint is about.
  bool get _covered =>
      _newsWaiting ||
      _opening != null ||
      _activeSheet != null ||
      _bigPlayerOpen ||
      _toast != null;

  /// Music is playing: tells once, as soon as nothing else is open, where the
  /// glass is made less clear. Asked again until it could.
  void offerGlassHint() {
    if (_glassHinted || isTv || _covered) return;
    _glassHinted = true;
    _settingsChanged();
    // Whoever changed it knows already.
    if (_glassAppearance != GlassAppearance.clearGlass ||
        _glassTransparency != defaultGlassTransparency) {
      return;
    }
    showToast(
      i18n.t(
        'The player and menus are see-through glass. Hard to read? Make them less clear.',
      ),
      stays: const Duration(seconds: 6),
      action: (
        label: i18n.t('Adjust'),
        run: () {
          openSettings.add('appearance');
          setRoute(BreezeRoute.settings);
        },
      ),
    );
  }

  void _announceNews() {
    _newsTimer?.cancel();
    _newsTimer = Timer(const Duration(milliseconds: 600), () {
      // Not over something else that is open.
      if (_activeSheet != null || _bigPlayerOpen) return _announceNews();
      openNews();
    });
  }

  void openNews() {
    _newsTimer?.cancel();
    _newsWaiting = false;
    _newsSeen = news;
    openSheet(BreezeSheetType.whatsNew);
    _settingsChanged();
  }

  /// Search cards the listener put away, by genre name, or `radio` and
  /// `anime` for those two.
  Set<String> get hiddenCards => _hiddenCards;
  final _hiddenCards = <String>{};

  void setCardHidden(String card, bool hidden) {
    if (hidden ? _hiddenCards.add(card) : _hiddenCards.remove(card)) {
      _settingsChanged();
    }
  }

  void showHiddenCards() {
    _hiddenCards.clear();
    _settingsChanged();
  }

  void setModeEnabled(String mode, bool enabled) {
    if (!breezeModes.any((m) => m.$1 == mode)) return;
    _modesChosen = true;
    if (enabled) {
      _enabledModes.add(mode);
    } else if (_enabledModes.length > 1) {
      _enabledModes.remove(mode);
      _route = _allowed(_route);
    }
    _settingsChanged();
  }

  /// The hidden toggle: 11 taps on `breeze.` within 3 s gaps unlocks the
  /// Categories section in Settings until Breeze closes.
  bool registerWordmarkTap() {
    _logoTapTimer?.cancel();
    _logoTapTimer = Timer(const Duration(seconds: 3), () => _logoTaps = 0);
    if (++_logoTaps < 11) return false;
    _logoTaps = 0;
    _logoTapTimer?.cancel();
    readyLook();
    if (!_categoriesUnlocked) {
      _categoriesUnlocked = true;
      showToast(i18n.t('Category visibility unlocked in Settings.'));
      _settingsChanged();
    }
    return true;
  }

  /// What the button on the toast says and does, if it has one.
  ({String label, VoidCallback run})? get toastAction => _toastAction;
  ({String label, VoidCallback run})? _toastAction;

  void showToast(
    String message, {
    Duration stays = const Duration(seconds: 3),
    ({String label, VoidCallback run})? action,
  }) {
    _toast = message;
    _toastAction = action;
    _toastTimer?.cancel();
    _toastTimer = Timer(stays, hideToast);
    notifyListeners();
  }

  void runToastAction() {
    final action = _toastAction;
    hideToast();
    action?.run();
  }

  /// Its time is up, or it was swiped away.
  void hideToast() {
    _toastTimer?.cancel();
    if (_toast == null) return;
    _toast = null;
    notifyListeners();
  }

  /// Backend → UI: one download changed. See `DownloadListener`.
  void setDownload(
    Download entry, {
    double? progress,
    String problem = '',
    bool removed = false,
  }) {
    final id = entry.track.id;
    _downloadProgress.remove(id);
    _downloadProblems.remove(id);
    if (removed) {
      _downloads.remove(id);
      _downloadedIds.remove(id);
    } else {
      _downloads[id] = entry;
      _downloadedIds.add(id);
      if (progress != null) _downloadProgress[id] = progress;
      if (problem.isNotEmpty) _downloadProblems[id] = i18n.t(problem);
    }
    notifyListeners();
  }

  void setDownloads(Iterable<Download> entries) {
    _downloads
      ..clear()
      ..addEntries([for (final d in entries) MapEntry(d.track.id, d)]);
    _downloadedIds
      ..clear()
      ..addAll(_downloads.keys);
    notifyListeners();
  }

  // ---- Library mutations (persisted through [onLibraryChanged]) ----
  /// [quiet] for changes that nothing on screen shows.
  void replaceLibrary(
    Library value, {
    bool persist = false,
    bool quiet = false,
  }) {
    _library = value;
    if (persist) onLibraryChanged?.call(_library);
    if (!quiet) notifyListeners();
  }

  void _setLibrary(Library value) {
    _library = value;
    onLibraryChanged?.call(_library);
    notifyListeners();
  }

  /// What was picked under Interests. Home and AutoPlay follow it.
  void saveInterests({
    required Iterable<String> genres,
    required Iterable<String> artists,
  }) {
    _setLibrary(_library.withInterests(genres: genres, artists: artists));
    closeSheet();
    showToast(i18n.t('Your interests have been saved.'));
    _freshSuggestions();
  }

  void setDiscovery(String value) => _suggest('discovery', value);
  void setPersonalized(bool on) => _suggest('personalization', on);
  void setAllowRepeats(bool on) => _suggest('allowRepeats', on);
  void _suggest(String setting, Object value) {
    _setLibrary(_library.withSetting(setting, value));
    _freshSuggestions();
  }

  void _freshSuggestions() {
    if (onRefreshHome != null) unawaited(refreshHome());
  }

  /// Forgets the picked parts here and on the account.
  void clearData({
    bool listening = false,
    bool searches = false,
    bool interests = false,
    bool dislikes = false,
  }) {
    _setLibrary(
      _library.clear(
        listening: listening,
        searches: searches,
        interests: interests,
        dislikes: dislikes,
        now: DateTime.now().millisecondsSinceEpoch,
      ),
    );
    if (searches) {
      _knownArtists.clear();
      clearRecentSearches();
    }
    if (interests) showHiddenCards();
    // The queue of a room or another device is not this one's to clear.
    if (listening && _remote == null && (!_togetherActive || _togetherHost)) {
      clearHistory();
    }
    closeSheet();
    showToast(i18n.t('Cleared.'));
    _freshSuggestions();
  }

  SongSort get songSort => _songSort;
  SongSort _songSort = SongSort.custom;
  void setSongSort(SongSort value) {
    _songSort = value;
    _settingsChanged();
  }

  ({List<Track> of, SongSort by, List<Track> tracks})? _sorted;

  /// [tracks] in the chosen order. Songs that tie keep their own.
  List<Track> sortSongs(List<Track> tracks) {
    if (_songSort == SongSort.custom || tracks.length < 2) return tracks;
    if (_sorted case final s?
        when s.by == _songSort && listEquals(s.of, tracks)) {
      return s.tracks;
    }
    final keys = [
      for (final (i, t) in tracks.indexed)
        (
          foldAccents(
            (_songSort == SongSort.title ? t.title : t.artist).toLowerCase(),
          ),
          foldAccents(t.title.toLowerCase()),
          i,
        ),
    ]..sort((a, b) {
        final c = a.$1.compareTo(b.$1);
        if (c != 0) return c;
        final d = a.$2.compareTo(b.$2);
        return d != 0 ? d : a.$3.compareTo(b.$3);
      });
    final sorted = [for (final k in keys) tracks[k.$3]];
    _sorted = (of: tracks, by: _songSort, tracks: sorted);
    return sorted;
  }

  void deletePlaylist(String id) {
    _setLibrary(_library.removePlaylist(id));
    if (_librarySubView == LibrarySubView.playlist && _openedPlaylistId == id) {
      setLibrarySubView(LibrarySubView.playlists);
    }
  }

  void removeFromPlaylist(String playlistId, String trackId) {
    final p = _library.playlists.where((x) => x.id == playlistId).firstOrNull;
    if (p == null) return;
    _setLibrary(
      _library.savePlaylist(p.withTracks(p.tracks.where((t) => t.id != trackId))),
    );
  }

  /// Saves an imported/public playlist (up to 500 tracks) into the Library.
  void savePlaylistCopy(String name, List<Track> tracks) {
    final clean = name.trim().isEmpty ? i18n.t('Imported playlist') : name;
    _setLibrary(_library.savePlaylist(Playlist(
      'pl-${DateTime.now().millisecondsSinceEpoch}',
      clean.length > 100 ? clean.substring(0, 100) : clean,
      tracks: tracks.take(500),
    )));
    showToast(i18n.t('Saved to Library'));
  }

  void subscribePodcast(Json feed) {
    final json = _library.toJson();
    final subs = rows(json['subscriptions'])
        .where((f) => f['id'] != feed['id'])
        .toList();
    json['subscriptions'] = [feed, ...subs].take(60).toList();
    _setLibrary(Library.fromJson(json));
  }

  void unsubscribePodcast(String id) {
    final json = _library.toJson();
    json['subscriptions'] =
        rows(json['subscriptions']).where((f) => f['id'] != id).toList();
    _setLibrary(Library.fromJson(json));
  }

  // ---- Persisted settings ----
  Json get settingsJson => {
    'theme': _followSystem ? 'system' : _themeMode.name,
    'accent': _accent.name,
    'glassTint': _glassTint,
    'glass': _glassAppearance.name,
    'glassTransparency': _glassTransparency,
    'glassHint': _glassHinted,
    'oledGlow': _oledAmbientGlow,
    'volume': _volume,
    'eqEnabled': _eqEnabled,
    'eqPreset': _eqPreset,
    'autoEq': _autoEqProfileId,
    'autoHeadset': _autoHeadset,
    'lastHeadset': _lastProfileId,
    'headsets': _headsets,
    'deviceSound': _deviceSound,
    'sounds': {
      for (final MapEntry(:key, value: v) in _sounds.entries)
        key: {
          'eqEnabled': v.enabled,
          'eqPreset': v.preset,
          'eqBands': v.bands,
          'bassBoost': v.bass,
          'spatialMode': v.spatial.name,
        },
    },
    'eqBands': _eqBands,
    'bassBoost': _bassBoost,
    'spatialMode': _spatialMode.name,
    'quality': player.quality.name,
    'crossfade': _crossfadeSeconds,
    'rate': _playbackRate,
    'autoplay': localTimeline.autoplay,
    'repeat': _repeatMode.name,
    'language': _language,
    'musicRegion': _musicRegion,
    'modesChosen': _modesChosen,
    'modes': _enabledModes.toList(),
    'hiddenCards': _hiddenCards.toList(),
    'likeToDownload': _likeToDownload,
    'wifiOnlyDownloads': _wifiOnlyDownloads,
    'normalizeVolume': _normalizeVolume,
    'cacheAudio': _cacheAudio,
    'tvQwerty': _tvQwerty,
    'quranReciter': _quranReciter,
    'openingAnimation': _openingAnimation,
    'lastOpening': _lastOpening,
    'news': _newsSeen,
    'recentSearches': _recentSearches,
    'recentOpened': [
      for (final o in _recentOpened)
        if (o is Track)
          {'track': o.toJson()}
        else if (o is CatalogEntity)
          {'entity': o.toJson()},
    ],
    'knownArtists': [
      for (final a in _knownArtists)
        {'id': a.id, 'title': a.title, 'thumbnail': a.thumbnail},
    ],
    'songSort': _songSort.name,
    'device': _activeDeviceName,
    'profileName': _profileName,
    'namePending': _namePending,
    'profileAvatarPath': _profileAvatarPath,
    'syncedAvatar': _syncedAvatar,
    'avatarPending': _avatarPending,
    'radioMode': true,
    ...extrasJson,
    ...radioJson,
    ...lookJson,
  };

  /// Restores [settingsJson] at boot without echoing hooks back.
  void applySettings(
    Json s, {
    String systemLanguage = 'en',
    String defaultOpening = OpeningStyle.wave,
    bool defaultLikeToDownload = false,
  }) {
    T pick<T extends Enum>(List<T> values, Object? name, T fallback) =>
        values.where((v) => v.name == name).firstOrNull ?? fallback;
    applyExtras(s);
    applyRadio(s);
    applyLook(s);
    _followSystem = s['theme'] == 'system';
    _themeMode = pick(BreezeThemeMode.values, s['theme'], _themeMode);
    _accent = pick(BreezeAccent.values, s['accent'], _accent);
    _glassTint = s['glassTint'] == true;
    _glassAppearance = pick(GlassAppearance.values, s['glass'], _glassAppearance);
    final clear = s['glassTransparency'];
    if (clear is num && clear.isFinite) {
      // 0.45 was the default before: nobody chose it.
      _glassTransparency = clear == 0.45 && s['glassHint'] == null
          ? defaultGlassTransparency
          : clear.toDouble().clamp(0.0, 1.0);
    }
    _glassHinted = s['glassHint'] == true;
    _oledAmbientGlow = s['oledGlow'] != false;
    _tvQwerty = s['tvQwerty'] == true;
    if (s['volume'] is num) {
      _volume = (s['volume'] as num).toDouble().clamp(0.0, 1.0);
    }
    _eqEnabled = s['eqEnabled'] != false;
    final savedPreset = s['eqPreset'] is String ? s['eqPreset'] as String : _eqPreset;
    _eqPreset = savedPreset == 'autoeq' ? 'flat' : savedPreset;
    final savedAuto = s['autoEq'] as String?;
    _autoEqProfileId = (savedAuto != null && eq.autoEq.containsKey(savedAuto))
        ? savedAuto
        : null;
    _autoHeadset = s['autoHeadset'] != false;
    final last = s['lastHeadset'];
    _lastProfileId = eq.autoEq.containsKey(last)
        ? last as String
        : _autoEqProfileId;
    _headsets.clear();
    if (s['headsets'] case final Map saved) {
      for (final MapEntry(:key, :value) in saved.entries) {
        if (key is String && value is String) _headsets[key] = value;
      }
    }
    _deviceSound = s['deviceSound'] != false;
    _sounds.clear();
    if (s['sounds'] case final Map saved) {
      for (final MapEntry(:key, :value) in saved.entries) {
        if (key is! String) continue;
        if (value case {
          'eqEnabled': final bool enabled,
          'eqPreset': final String preset,
          'eqBands': final List bands,
          'bassBoost': final num bass,
        } when bands.length == 10 && bands.every((b) => b is num)) {
          _sounds[key] = (
            enabled: enabled,
            preset: preset,
            bands: [for (final b in bands) (b as num).toInt().clamp(-12, 12)],
            bass: bass.toInt().clamp(0, 10),
            spatial: pick(
              eq.SpatialMode.values,
              value['spatialMode'],
              eq.SpatialMode.off,
            ),
          );
        }
      }
    }
    final bands = s['eqBands'];
    if (savedPreset == 'autoeq') {
      _eqBands = List<int>.from(eq.presets['flat']!);
    } else if (bands is List && bands.length == 10) {
      _eqBands = [for (final b in bands) (b as num).toInt().clamp(-12, 12)];
    }
    if (s['bassBoost'] is num) {
      _bassBoost = (s['bassBoost'] as num).toInt().clamp(0, 10);
    }
    _spatialMode = pick(eq.SpatialMode.values, s['spatialMode'], _spatialMode);
    player.quality = pick(Quality.values, s['quality'], player.quality);
    _crossfadeSeconds = const [0, 2, 4, 6].contains(s['crossfade'])
        ? s['crossfade'] as int
        : 0;
    player.crossfade = Duration(seconds: _crossfadeSeconds);
    if (s['rate'] is num) {
      _playbackRate = (s['rate'] as num).toDouble().clamp(0.5, 3.0);
    }
    if (s['autoplay'] is bool) {
      container
          .read(queueProvider.notifier)
          .replace(localTimeline.update(autoplay: s['autoplay'] as bool));
    }
    _repeatMode = pick(BreezeRepeatMode.values, s['repeat'], _repeatMode);
    _syncRepeat();
    _language = s['language'] is String ? s['language'] as String : 'system';
    _musicRegion = musicRegionOf(s['musicRegion']);
    _systemLanguage = systemLanguage;
    i18n.setLanguage(_language, _systemLanguage);
    // Betas kept Categories unlocked for good instead.
    _modesChosen = s['modesChosen'] == true || s['categoriesUnlocked'] == true;
    if (s['hiddenCards'] case final List cards) {
      _hiddenCards
        ..clear()
        ..addAll(cards.whereType<String>());
    }
    final modes = s['modes'];
    if (modes is List && modes.isNotEmpty) {
      _enabledModes
        ..clear()
        ..addAll(modes.whereType<String>())
        // Settings from before there was radio say nothing about it.
        ..addAll([if (s['radioMode'] != true) 'radio']);
      // The first PC version had Quran on by itself.
      if (!_modesChosen && _enabledModes.length > 1) {
        _enabledModes.remove('quran');
      }
      _route = _allowed(_route);
    }
    _likeToDownload = s['likeToDownload'] is bool
        ? s['likeToDownload'] as bool
        : defaultLikeToDownload;
    _cacheAudio = s['cacheAudio'] != false;
    _quranReciter = '${s['quranReciter'] ?? ''}';
    _wifiOnlyDownloads = s['wifiOnlyDownloads'] != false;
    _normalizeVolume = s['normalizeVolume'] != false;
    _openingAnimation = OpeningStyle.normalize(
      s['openingAnimation'],
      fallback: defaultOpening,
    );
    _lastOpening = '${s['lastOpening'] ?? ''}';
    if (s['news'] case final int seen) _newsSeen = seen;
    _songSort =
        SongSort.values.asNameMap()[s['songSort']] ?? SongSort.custom;
    final recent = s['recentSearches'];
    if (recent is List) {
      _recentSearches
        ..clear()
        ..addAll(recent.whereType<String>().take(20));
    }
    if (s['recentOpened'] is List) {
      _recentOpened.clear();
      for (final o in rows(s['recentOpened']).take(20)) {
        try {
          _recentOpened.add(
            o['track'] is Json
                ? Track.fromJson(o['track'] as Json)
                : CatalogEntity.fromJson(object(o['entity'])),
          );
        } catch (_) {
          // One bad entry does not take the others along.
        }
      }
    }
    if (s['knownArtists'] is List) {
      _knownArtists
        ..clear()
        ..addAll([
          for (final a in rows(s['knownArtists']).take(200))
            if (_artistId.hasMatch('${a['id']}') && '${a['title'] ?? ''}' != '')
              CatalogEntity.fromJson({...a, 'kind': 'artist'}),
        ]);
    }
    if (s['device'] is String) _activeDeviceName = s['device'] as String;
    if (s['profileName'] is String) {
      _profileName = (s['profileName'] as String).trim();
      _namePending = s['namePending'] == true;
    }
    if (s['profileAvatarPath'] is String &&
        (s['profileAvatarPath'] as String).trim().isNotEmpty) {
      _profileAvatarPath = (s['profileAvatarPath'] as String).trim();
    }
    if (s['syncedAvatar'] case final String address) _syncedAvatar = address;
    _avatarPending = s['avatarPending'] == true;
    notifyListeners();
  }

  void _syncRepeat() {
    container.read(queueProvider.notifier).repeat = switch (_repeatMode) {
      BreezeRepeatMode.off => Repeat.off,
      BreezeRepeatMode.all => Repeat.all,
      BreezeRepeatMode.one => Repeat.one,
    };
  }

  void _settingsChanged() {
    onSettingsChanged?.call();
    notifyListeners();
  }

  void _eqChanged() {
    if (onEqChanged != null) {
      final combined = effectiveEqBands;
      unawaited(
        onEqChanged!(
          combined,
          combined.any((v) => v != 0),
          bassBoost: _bassBoost,
          spatial: _spatialMode,
        ),
      );
    }
    _settingsChanged();
  }

  Future<bool> _relay(String command, [Json payload = const {}]) async {
    if (_controls(command, payload)) return true;
    final relay = onRemoteCommand;
    if (relay == null) return false;
    return relay(command, payload);
  }

  // ---- Sheets & Context Menu ----
  /// The track a sheet acts on (e.g. Add to Playlist from a context menu).
  Track? get sheetTrack => _sheetTrack;
  Track? _sheetTrack;

  /// The code another device shows, waiting for a yes in this window.
  String? signInCode;

  /// Asks before another device may sign in, after signing in here if needed.
  void askToApprove(String code) {
    if (cloud == null || isTv) return;
    signInCode = code;
    openSheet(
      cloudUser == null
          ? BreezeSheetType.signIn
          : BreezeSheetType.approveDevice,
    );
  }

  void openSheet(BreezeSheetType type, {Track? track}) {
    if (type != BreezeSheetType.signIn &&
        type != BreezeSheetType.approveDevice) {
      signInCode = null;
    }
    _contextMenuTrack = null;
    _sheetTrack = track;
    _activeSheet = type;
    notifyListeners();
  }

  /// Files [playlist] in a folder, edits [folder], or makes a new folder.
  void openFolderSheet({String? playlist, String? folder}) {
    sheetPlaylist = playlist;
    sheetFolder = folder;
    openSheet(BreezeSheetType.folder);
  }

  void closeSheet() {
    signInCode = null;
    if (_activeSheet == null) return;
    _activeSheet = null;
    notifyListeners();
  }

  /// Breeze's own window buttons on PC.
  WindowActions? window;

  /// Where the last press landed; the song menu grows out of it.
  Offset? lastPress;
  Offset? contextMenuAt;
  String? contextMenuQueueId, contextMenuPlaylistId;

  /// [queueId] and [playlistId] say which list the song can be taken out of.
  void openContextMenu(Track track, {String? queueId, String? playlistId}) {
    _activeSheet = null;
    _contextMenuTrack = track;
    contextMenuAt = lastPress;
    contextMenuQueueId = queueId;
    contextMenuPlaylistId = playlistId;
    notifyListeners();
  }

  void closeContextMenu() {
    if (_contextMenuTrack == null) return;
    _contextMenuTrack = null;
    notifyListeners();
  }

  bool handleEscape() {
    if (closeLook()) return true;
    if (_contextMenuTrack != null) {
      closeContextMenu();
      return true;
    }
    if (_activeSheet != null) {
      closeSheet();
      return true;
    }
    if (_bigPlayerOpen) {
      closeBigPlayer();
      return true;
    }
    if (_route == BreezeRoute.detail) {
      closeDetail();
      return true;
    }
    if (_route == BreezeRoute.search &&
        _searchOpen &&
        searchState.query.isEmpty) {
      closeSearchBar();
      return true;
    }
    return false;
  }

  /// How soon Back has to be pressed again on Home to leave the app.
  static const backAgain = Duration(seconds: 2);
  final Stopwatch _sinceBack = Stopwatch();

  /// The phone's Back gesture: closes what is open, then steps back to Home.
  /// On Home the first press only warns. False means the app itself should go
  /// to the background, where the music plays on.
  bool handleBack() {
    final again = _backAgain();
    if (_stepBack()) return true;
    return _warnOrLeave(again);
  }

  /// Back where nothing is left to close: warns first, then returns false.
  bool backToExit() => _warnOrLeave(_backAgain());

  bool _backAgain() {
    final again = _sinceBack.isRunning && _sinceBack.elapsed <= backAgain;
    _sinceBack
      ..stop()
      ..reset();
    return again;
  }

  bool _warnOrLeave(bool again) {
    if (again) {
      hideToast();
      return false;
    }
    _sinceBack.start();
    showToast(i18n.t('Press back again to exit'), stays: backAgain);
    return true;
  }

  bool _stepBack() {
    if (handleEscape()) return true;
    // One order, wherever someone came from: its page, Library, Home. The PC's
    // Downloads is the Library's "Available offline".
    if ((_route == BreezeRoute.library || _route == BreezeRoute.downloads) &&
        _librarySubView != LibrarySubView.overview) {
      if (_route == BreezeRoute.downloads) _route = BreezeRoute.library;
      if (_librarySubView == LibrarySubView.playlist && _playlistFromSearch) {
        _playlistFromSearch = false;
        _route = BreezeRoute.search;
        setLibrarySubView(LibrarySubView.overview);
        return true;
      }
      setLibrarySubView(
        _librarySubView == LibrarySubView.playlist
            ? LibrarySubView.playlists
            : LibrarySubView.overview,
      );
      return true;
    }
    if (_route == BreezeRoute.replay && replayStory) {
      setReplayStory(false);
      return true;
    }
    if (_route == BreezeRoute.replay || _route == BreezeRoute.releases) {
      setRoute(_beforeExtra);
      return true;
    }
    if (_route == BreezeRoute.radio && radioBack()) return true;
    if (_route != homeRoute) {
      setRoute(homeRoute);
      return true;
    }
    return false;
  }

  @override
  void dispose() {
    closeRadio();
    disposeLook();
    _suggestTimer?.cancel();
    _suggestToken.cancel();
    _logoTapTimer?.cancel();
    _sleepLabelTimer?.cancel();
    _sleepCheck?.cancel();
    _outputTimer?.cancel();
    _toastTimer?.cancel();
    _newsTimer?.cancel();
    for (final s in _subs) {
      s.close();
    }
    super.dispose();
  }
}

/// See [BreezeUiController.progress].
class PlaybackSteps extends ChangeNotifier {
  void _step() => notifyListeners();
}
