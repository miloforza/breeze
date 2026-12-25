import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:crypto/crypto.dart';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart' show AppLifecycleListener, Widget;
import '../desktop/desktop_app.dart';
import '../desktop/downloads.dart';
import '../desktop/host.dart';
import '../src/bug_report.dart';
import '../src/json.dart';
import '../src/platform.dart';
import '../ui/components/moving_cover.dart';
import '../ui/i18n/i18n.dart' as i18n;
import '../ui/state/phone_actions.dart';
import '../ui/state/ui_controller.dart';
import '../ui/theme/opening_style.dart';
import 'android_cover.dart';
import 'android_engine.dart';
import 'app_updates.dart';
import 'snapshot.dart';

/// Connects the shared app to Android: media notification, lock screen,
/// widgets, WorkManager downloads, QR camera, file pickers and updates. The
/// native half is `HostBridge.kt`.
class AndroidHost implements BreezeHost, PhoneActions {
  static const _channel = MethodChannel('app.melo.music/host');

  final AndroidAudioEngine engine;
  final SecureStorage vault;
  final Directory cacheDir;
  Json _status;
  DesktopBreeze? _app;
  AppLifecycleListener? _lifecycle;
  DateTime? _leftAt;
  Timer? _publish;
  Map<String, Object?> _sent = const {};
  final _clock = Stopwatch()..start();
  Duration _sentAt = Duration.zero, _progressAt = Duration.zero;
  String _language = '', _theme = '';
  bool _askedNotifications = false;
  List<String> _outputs = const [];

  AndroidHost._(this.engine, this.vault, this.cacheDir, this._status);

  static Future<AndroidHost> create({
    required AndroidAudioEngine engine,
    required SecureStorage vault,
    required Directory cacheDir,
  }) async => AndroidHost._(engine, vault, cacheDir, await _map('status'));

  static Future<Json> _map(String method, [Object? arguments]) async =>
      Json.from(
        await _channel.invokeMethod<Map<Object?, Object?>>(method, arguments) ??
            const {},
      );

  Future<T?> _call<T>(String method, [Object? arguments]) =>
      _channel.invokeMethod<T>(method, arguments);

  void _send(String method, [Object? arguments]) =>
      unawaited(_call<void>(method, arguments).catchError((Object _) {}));

  // ---- BreezeHost ----
  @override
  String get deviceName => '$appName on ${_status['deviceName']}';

  @override
  MovingCoverView get movingCover => _movingCover;
  static Widget _movingCover(
    File file, {
    required ValueListenable<bool> playing,
    required VoidCallback onReady,
  }) => AndroidCover(file: file, playing: playing, onReady: onReady);

  /// Android TV or Google TV: the same app with the TV layout.
  @override
  bool get television => _status['tv'] == true;

  @override
  String get platform => television ? 'android-tv' : 'android';
  @override
  String get displayName => '${_status['deviceName']}';

  static Future<DownloadBlock> networkBlock({required bool wifiOnly}) async {
    final network = await _map('network');
    if (network['connected'] != true) return DownloadBlock.offline;
    return wifiOnly && network['metered'] == true
        ? DownloadBlock.wifi
        : DownloadBlock.none;
  }

  @override
  Future<DownloadBlock> downloadGate({required bool wifiOnly}) =>
      networkBlock(wifiOnly: wifiOnly);

  @override
  void downloadsQueued({required bool wifiOnly}) =>
      _send('downloads.schedule', {'wifiOnly': wifiOnly, 'restart': false});

  @override
  void downloadChanged(Download entry, double? progress) {
    if (progress == null) return;
    final now = _clock.elapsed;
    if (now - _progressAt < const Duration(seconds: 1)) return;
    _progressAt = now;
    _send('downloads.progress', {
      'title': entry.track.title,
      'percent': (progress * 100).round(),
    });
  }

  @override
  Future<String?> pickImage() => _call<String>('pickImage');

  @override
  Future<void> selectOutput(String name) =>
      engine.selectOutput(name == 'This Device' ? null : name);

  @override
  Future<void> attach(DesktopBreeze app) async {
    _app = app;
    final ui = app.ui
      ..phone = this
      ..isTv = television;
    _channel.setMethodCallHandler(_onCall);
    await engine.setNormalize(ui.normalizeVolume);
    if (!ui.cacheAudio) await engine.setCacheEnabled(false);
    ui
      ..onNormalizeChanged = ((v) => unawaited(engine.setNormalize(v)))
      ..onCacheAudioChanged = ((v) => unawaited(engine.setCacheEnabled(v)))
      ..onWifiOnlyChanged = ((v) {
        if (app.downloads.busy) {
          _send('downloads.schedule', {'wifiOnly': v, 'restart': true});
        }
        unawaited(_networkChanged());
      })
      ..onSleepChanged = ((at) =>
          _send('sleep', at?.millisecondsSinceEpoch ?? 0));
    ui.addListener(_onUi);
    _lifecycle = AppLifecycleListener(
      onResume: () {
        final left = _leftAt;
        _leftAt = null;
        if (OpeningStyle.returning(left, DateTime.now())) ui.playOpening();
        unawaited(_refresh());
      },
      onHide: () {
        _leftAt = DateTime.now();
        unawaited(app.flush().catchError((Object _) {}));
      },
    );
    engine.onOutput = ui.outputChanged;
    await engine.watchOutput();
    _status = await _map('ready', {'controls': true});
    await _refresh();
    if (app.downloads.busy) downloadsQueued(wifiOnly: ui.wifiOnlyDownloads);
    _onUi();
  }

  @override
  Future<void> detach() async {
    _publish?.cancel();
    engine.onOutput = null;
    _lifecycle?.dispose();
    _app?.ui.removeListener(_onUi);
    _channel.setMethodCallHandler(null);
    _app = null;
  }

  /// Permissions and headphones can change while Breeze is in the background.
  Future<void> _refresh() async {
    _status = await _map('status');
    _update.value = UpdateStatus.fromJson(await _map('update.state'));
    final outputs = await engine.outputs();
    final ui = _app?.ui;
    if (ui == null) return;
    if ('$outputs' != '$_outputs' ||
        ui.availableDevices.length != outputs.length + 1) {
      _outputs = outputs;
      ui.setAvailableDevices(['This Device', ...outputs]);
    }
  }

  // ---- Dart → Android ----
  void _onUi() {
    // Track changes pass through a brief stopped state; waiting a moment sends
    // Android one clean update instead of a flicker.
    _publish ??= Timer(const Duration(milliseconds: 60), () {
      _publish = null;
      final ui = _app?.ui;
      if (ui == null) return;
      if (i18n.currentLanguage != _language) {
        _language = i18n.currentLanguage;
        _send('language', _language);
      }
      if (ui.themeMode.name != _theme) {
        _theme = ui.themeMode.name;
        _send('theme', _theme);
      }
      final next = hostSnapshot(ui);
      if (!needsPublish(_sent, next, _clock.elapsed - _sentAt)) return;
      _sent = next;
      _sentAt = _clock.elapsed;
      _send('publish', next);
      if (next['intent'] == true && !_askedNotifications) {
        _askedNotifications = true;
        _send('requestNotifications');
      }
    });
  }

  // ---- Android → Dart ----
  Future<Object?> _onCall(MethodCall call) async {
    final app = _app;
    if (app == null) return null;
    switch (call.method) {
      case 'command':
        final args = Json.from(call.arguments as Map);
        await _command(
          '${args['name']}',
          Json.from(args['args'] as Map? ?? const {}),
        );
      case 'interrupt':
        await _interrupt('${call.arguments}');
      case 'network':
        await _networkChanged();
      case 'downloads.drain':
        return app.downloads.drain();
      case 'downloads.pause':
        app.downloads.suspend();
      case 'update':
        _update.value = UpdateStatus.fromJson(Json.from(call.arguments as Map));
      case 'close':
        await app.close();
      case 'link':
        _openLink('${call.arguments}');
    }
    return null;
  }

  Future<void> _command(String name, Json args) async {
    final ui = _app!.ui;
    switch (name) {
      case 'resume':
        if (!ui.playback.playIntent) await ui.togglePlayPause();
      case 'pause':
        if (ui.playback.playIntent) await ui.togglePlayPause();
      case 'next':
        await ui.nextTrack();
      case 'previous':
        await ui.previousTrack();
      case 'seek':
        await ui.seekTo(Duration(milliseconds: (args['ms'] as num).round()));
      case 'seekDelta':
        await ui.seekBy(Duration(seconds: (args['seconds'] as num).round()));
      case 'speed':
        ui.setPlaybackRate((args['value'] as num).toDouble());
      case 'cycleSpeed':
        ui.cyclePodcastSpeed();
      case 'like':
        ui.toggleLike();
      case 'dislikeSkip':
        await ui.dislikeAndSkip();
      case 'cycleMode':
        ui.cyclePlaybackMode();
      case 'sleepExpired':
        await ui.sleepNow();
    }
    // Android already showed its guess at the result; send the real state.
    _sent = const {};
    _onUi();
  }

  /// Calls and other apps act on this phone only, never on a Together room.
  Future<void> _interrupt(String action) async {
    final player = _app!.player;
    switch (action) {
      case 'interrupted':
        engine.interrupted = true;
        await player.setPlaying(false);
      case 'pause':
        await player.setPlaying(false);
      case 'resume':
        await player.setPlaying(true);
    }
  }

  Future<void> _networkChanged() async {
    final app = _app;
    if (app == null || !app.downloads.busy) return;
    if (await downloadGate(wifiOnly: app.ui.wifiOnlyDownloads) !=
        DownloadBlock.none) {
      app.downloads.suspend();
    }
    // Continues when allowed; otherwise this only updates what is shown.
    unawaited(app.downloads.drain());
  }

  void _openLink(String link) {
    final uri = Uri.tryParse(link);
    if (uri?.host != 'together') return;
    final code = uri!.path.replaceAll('/', '');
    final ui = _app!.ui..openSheet(BreezeSheetType.together);
    ui.setTogetherDraft(
      code.isEmpty ? uri.queryParameters['code'] ?? '' : code,
    );
  }

  // ---- PhoneActions ----
  @override
  String get version => '${_status['version']}';

  @override
  bool get beta => _status['beta'] != false;

  @override
  void moveToBack() => _send('moveToBack');

  @override
  Future<String?> scanQr({bool pairing = false}) =>
      _call<String>('scanQr', pairing ? 'pairing' : 'together');

  @override
  Future<void> share(String text) => _call<void>('shareText', text);

  @override
  Future<void> shareImage(String name, List<int> png) async {
    final file = File('${cacheDir.path}/share/$name');
    await file.parent.create(recursive: true);
    await file.writeAsBytes(png, flush: true);
    await _call<void>('shareImage', file.path);
  }

  @override
  Future<void> openExternal(String url) => _call<void>('openExternal', url);

  @override
  Future<String?> pickBackup() => _call<String>('openDocument');

  @override
  Future<String?> saveFile(String name, String mime, List<int> bytes) =>
      _call<String>('saveDocument', {
        'name': name,
        'mime': mime,
        'bytes': Uint8List.fromList(bytes),
      });

  @override
  Future<List<int>> backupCodesPdf(List<String> lines) async =>
      await _call<Uint8List>('backupPdf', lines) ?? Uint8List(0);

  @override
  Future<bool> authenticate(String reason) async =>
      await _call<bool>('authenticate', reason) ?? false;

  /// Codes are kept per account, encrypted by Android Keystore.
  String? get _codesKey {
    final user = _app?.ui.cloudUser;
    final id = '${user?['id'] ?? ''}';
    return id.isEmpty
        ? null
        : 'backup-codes.${sha256.convert(utf8.encode(id))}';
  }

  @override
  Future<List<String>> savedBackupCodes() async {
    final key = _codesKey;
    final raw = key == null ? null : await vault.read(key);
    if (raw == null) return const [];
    return [for (final c in jsonDecode(raw) as List) '$c'];
  }

  @override
  Future<void> saveBackupCodes(List<String> codes) async {
    final key = _codesKey;
    if (key != null && codes.isNotEmpty)
      await vault.write(key, jsonEncode(codes));
  }

  @override
  bool get lockScreenPlayer =>
      !television && _status['lockScreenPlayer'] == true;

  @override
  Future<void> setLockScreenPlayer(bool enabled) async {
    await _call<void>('lockScreenPlayer', enabled);
    _status = await _map('status');
  }

  @override
  Future<void> previewLockScreen() => _call<void>('previewLockScreen');

  @override
  Set<String> get missingPermissions => {
    if (!television && _status['overlay'] != true) 'overlay',
  };

  @override
  Future<void> openPermission(String name) => _call<void>('openSettings', name);

  @override
  Future<void> clearAudioCache() => engine.clearCache();

  @override
  Future<int> audioCacheBytes() => engine.cacheBytes();

  AppUpdates get _updates => AppUpdates(_app!.http, beta: beta);

  @override
  Future<AppUpdate?> checkUpdate() =>
      _updates.check(_status['versionCode'] as int? ?? 0);

  final _update = ValueNotifier(const UpdateStatus());
  @override
  ValueListenable<UpdateStatus> get updateStatus => _update;

  @override
  Future<void> startUpdate(AppUpdate update) async {
    // Shows the progress outside Breeze; the download works without it too.
    await _call<bool>('requestNotifications').catchError((Object _) => false);
    await _call<void>('update.start', {
      'version': update.version,
      'code': update.code,
      'url': update.url,
      'sha256': update.sha256,
      'size': update.bytes,
    });
  }

  @override
  Future<void> cancelUpdate() => _call<void>('update.cancel');

  @override
  Future<void> installUpdate() => _call<void>('update.install');

  @override
  Future<Json> reportDetails() async {
    final snapshot = {
      for (final e in _sent.entries)
        if (e.key != 'artwork' && e.key != 'nextTitle' && e.key != 'nextArtist')
          e.key: e.value,
    };
    String logs;
    try {
      logs = await _call<String>('logs') ?? '';
    } catch (error) {
      logs = 'logcat unavailable: ${error.runtimeType}';
    }
    return {
      'platform': platform,
      'appVersion': version,
      'device': '${_status['device']}',
      'logs': trimReportLogs(
        redactReport(
          '== Playback ==\n${const JsonEncoder.withIndent(' ').convert(snapshot)}\n'
          '== Android ==\n$logs',
        ),
      ),
    };
  }

  @override
  Future<String> sendReport(Json report) async =>
      '${(await _app!.cloud.sendReport(report))['reference'] ?? ''}';
}
