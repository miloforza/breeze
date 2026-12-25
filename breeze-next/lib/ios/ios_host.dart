import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart' show AppLifecycleListener;
import '../android/snapshot.dart';
import '../desktop/desktop_app.dart';
import '../desktop/downloads.dart';
import '../desktop/host.dart';
import '../src/headset.dart';
import '../src/json.dart';
import '../src/platform.dart';
import '../ui/components/moving_cover.dart';
import '../ui/i18n/i18n.dart';
import '../ui/state/phone_actions.dart';
import '../ui/state/ui_controller.dart';
import '../ui/theme/opening_style.dart';

/// Connects the shared app to iOS: audio session, lock screen, headphone
/// buttons, calls, QR camera, Face ID and the system's pickers. The native
/// half is `ios/Runner/HostBridge.swift`.
class IosHost implements BreezeHost, ApplePhone {
  static const _channel = MethodChannel('app.melo.music/host');

  /// The entry in Audio output that opens iOS's own list. Only that list can
  /// switch to AirPlay or another headset.
  static const picker = 'AirPlay and Bluetooth';

  final SecureStorage vault;
  final Directory cacheDir;
  final Json _status;
  DesktopBreeze? _app;
  AppLifecycleListener? _lifecycle;
  DateTime? _leftAt;
  Timer? _publish;
  Map<String, Object?> _sent = const {};
  final _clock = Stopwatch()..start();
  Duration _sentAt = Duration.zero;
  String _output = '', _port = 'phone';

  IosHost._(this.vault, this.cacheDir, this._status);

  static Future<IosHost> create({
    required SecureStorage vault,
    required Directory cacheDir,
  }) async => IosHost._(vault, cacheDir, await _map('status'));

  bool get simulator => _status['simulator'] == true;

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
  String get deviceName => 'Breeze on $displayName';

  /// iOS says only "iPhone" here, never the name its owner chose.
  @override
  String get displayName => '${_status['deviceName'] ?? 'iPhone'}';

  @override
  String get platform => 'ios';

  @override
  bool get television => false;

  @override
  MovingCoverView? get movingCover => null;

  @override
  Future<DownloadBlock> downloadGate({required bool wifiOnly}) async {
    final network = await _map('network');
    if (network['connected'] != true) return DownloadBlock.offline;
    return wifiOnly && network['metered'] == true
        ? DownloadBlock.wifi
        : DownloadBlock.none;
  }

  // iOS gives a closed app a short while to finish, asked for in [_left].
  @override
  void downloadsQueued({required bool wifiOnly}) {}
  @override
  void downloadChanged(Download entry, double? progress) {}

  @override
  Future<String?> pickImage() => _call<String>('pickImage');

  /// An app cannot move the sound itself, so every choice opens iOS's list.
  @override
  Future<void> selectOutput(String name) async {
    _showOutputs();
    await pickOutput();
  }

  @override
  ({String name, String port}) get output =>
      (name: _output.isEmpty ? displayName : _output, port: _port);

  @override
  Future<void> pickOutput() => _call<void>('output.pick');

  @override
  Future<Uint8List?> symbol(List<String> names) =>
      _call<Uint8List>('symbol', names).catchError((Object _) => null);

  void _showOutputs() => _app?.ui.setAvailableDevices([
    'This Device',
    if (_output.isNotEmpty) _output,
    picker,
  ], active: _output.isEmpty ? 'This Device' : _output);

  @override
  Future<void> attach(DesktopBreeze app) async {
    _app = app;
    final ui = app.ui..phone = this;
    _channel.setMethodCallHandler(_onCall);
    ui
      ..onWifiOnlyChanged = ((_) => unawaited(_networkChanged()))
      ..addListener(_onUi);
    _lifecycle = AppLifecycleListener(
      onResume: () {
        final left = _leftAt;
        _leftAt = null;
        if (OpeningStyle.returning(left, DateTime.now())) ui.playOpening();
        if (app.downloads.busy) unawaited(_networkChanged());
      },
      onHide: () {
        _leftAt = DateTime.now();
        unawaited(_left(app));
      },
    );
    // The iPhone's own buttons set how loud it is. Breeze's slider is only on
    // wide screens, and where it starts would cost half of the signal here.
    ui.setLocalVolume(1);
    _showOutputs();
    // Every update of the app moves its folder to a new address.
    if (ui.profileAvatarPath case final path? when !File(path).existsSync()) {
      final moved = File('${app.dataDir.path}/${path.split('/').last}');
      if (moved.existsSync()) ui.setProfileAvatarPath(moved.path);
    }
    await _call<void>('ready');
    _onUi();
  }

  /// Leaving Breeze: iOS may stop the app any moment from here on.
  Future<void> _left(DesktopBreeze app) async {
    _send('background.begin');
    try {
      await app.flush();
      if (app.downloads.busy) await app.downloads.drain();
    } catch (_) {
      // The next start continues from what was saved.
    }
    _send('background.end');
  }

  @override
  Future<void> detach() async {
    _publish?.cancel();
    _lifecycle?.dispose();
    _app?.ui.removeListener(_onUi);
    _channel.setMethodCallHandler(null);
    _app = null;
  }

  // ---- Dart → iOS ----
  void _onUi() {
    // Track changes pass through a brief stopped state; waiting a moment sends
    // iOS one clean update instead of a flicker.
    _publish ??= Timer(const Duration(milliseconds: 60), () {
      _publish = null;
      final app = _app;
      if (app == null) return;
      final next = hostSnapshot(app.ui);
      if (!needsPublish(_sent, next, _clock.elapsed - _sentAt)) return;
      _sent = next;
      _sentAt = _clock.elapsed;
      final cover = app.offline.artworkFor('${next['id'] ?? ''}');
      _send('publish', {
        ...next,
        // Downloaded songs show their cover without a connection.
        if (next.isNotEmpty && cover.existsSync()) 'artworkFile': cover.path,
      });
    });
  }

  // ---- iOS → Dart ----
  Future<Object?> _onCall(MethodCall call) async {
    final app = _app;
    if (app == null) return null;
    switch (call.method) {
      case 'command':
        final args = Json.from(call.arguments as Map);
        await _command('${args['name']}', args);
      case 'interrupt':
        // Calls and unplugged headphones act on this iPhone only, never on a
        // Together room.
        await app.player.setPlaying(call.arguments == 'resume');
      case 'network':
        await _networkChanged();
      case 'downloads.pause':
        app.downloads.suspend();
      case 'output':
        _outputChanged(Json.from(call.arguments as Map));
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
      case 'toggle':
        await ui.togglePlayPause();
      case 'next':
        await ui.nextTrack();
      case 'previous':
        await ui.previousTrack();
      case 'seek':
        await ui.seekTo(Duration(milliseconds: (args['ms'] as num).round()));
      case 'seekDelta':
        await ui.seekBy(Duration(seconds: (args['seconds'] as num).round()));
    }
    // iOS already showed its guess at the result; send the real state.
    _sent = const {};
    _onUi();
  }

  void _outputChanged(Json route) {
    final name = '${route['name'] ?? ''}'.trim();
    final kind = route['kind'];
    _port = switch (kind) {
      'speaker' => 'phone',
      'jack' => 'wired',
      _ => '${route['port'] ?? 'device'}',
    };
    _output = switch (kind) {
      'speaker' => '',
      'jack' => 'Headphones',
      _ => name,
    };
    _showOutputs();
    _app?.ui.outputChanged(switch (kind) {
      'speaker' => const AudioOutput.speakers(),
      'jack' => const AudioOutput.headphoneJack(),
      _ => name.isEmpty ? null : AudioOutput(name),
    });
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
  String get version => '${_status['version'] ?? ''}';

  @override
  bool get beta => false;

  /// iOS apps never send themselves away.
  @override
  void moveToBack() {}

  @override
  Future<String?> scanQr({bool pairing = false}) => _call<String>('scanQr', {
    'hint': t(
      pairing
          ? 'Point the camera at the sign-in QR code'
          : 'Point the camera at the Breeze Together QR code',
    ),
    'cancel': t('Cancel'),
    'denied': t('Allow the camera for Breeze in iPhone Settings.'),
    'missing': t('Could not open the camera.'),
  });

  @override
  Future<void> share(String text) => _call<void>('shareText', text);

  @override
  Future<void> shareImage(String name, List<int> png) async {
    final file = File('${cacheDir.path}/share/$name');
    await file.parent.create(recursive: true);
    await file.writeAsBytes(png, flush: true);
    await _call<void>('shareFile', file.path);
  }

  @override
  Future<void> openExternal(String url) => _call<void>('openExternal', url);

  @override
  Future<String?> pickBackup() => _call<String>('openDocument');

  @override
  Future<String?> saveFile(String name, String mime, List<int> bytes) async {
    final file = File('${cacheDir.path}/export/$name');
    await file.parent.create(recursive: true);
    try {
      await file.writeAsBytes(bytes, flush: true);
      return await _call<String>('saveDocument', file.path);
    } finally {
      // It can hold backup codes, so no copy stays behind.
      if (file.existsSync()) await file.delete();
    }
  }

  @override
  Future<List<int>> backupCodesPdf(List<String> lines) async =>
      await _call<Uint8List>('backupPdf', lines) ?? Uint8List(0);

  @override
  Future<bool> authenticate(String reason) async =>
      await _call<bool>('authenticate', {
        'reason': reason,
        'missing': t('Set an iPhone passcode first.'),
      }) ??
      false;

  /// Codes are kept per account in the Keychain.
  String? get _codesKey {
    final id = '${_app?.ui.cloudUser?['id'] ?? ''}';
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
    if (key != null && codes.isNotEmpty) {
      await vault.write(key, jsonEncode(codes));
    }
  }

  // ---- What only Android has: Settings leaves these out on an iPhone. ----
  @override
  bool get lockScreenPlayer => false;
  @override
  Future<void> setLockScreenPlayer(bool enabled) async {}
  @override
  Future<void> previewLockScreen() async {}
  @override
  Set<String> get missingPermissions => const {};
  @override
  Future<void> openPermission(String name) async {}
  @override
  Future<int> audioCacheBytes() async => 0;
  @override
  Future<void> clearAudioCache() async {}
  @override
  Future<AppUpdate?> checkUpdate() async => null;
  @override
  final ValueListenable<UpdateStatus> updateStatus = ValueNotifier(
    const UpdateStatus(),
  );
  @override
  Future<void> startUpdate(AppUpdate update) async {}
  @override
  Future<void> cancelUpdate() async {}
  @override
  Future<void> installUpdate() async {}
  @override
  Future<Json> reportDetails() async => {'platform': platform};
  @override
  Future<String> sendReport(Json report) async =>
      '${(await _app!.cloud.sendReport(report))['reference'] ?? ''}';
}
