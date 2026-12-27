import 'dart:async';
import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import '../src/json.dart';
import '../ui/state/computer_updates.dart';

/// How this copy of Breeze was installed, and with that which file of a
/// release replaces it.
enum Installed {
  windowsSetup,
  windowsZip,
  appImage,
  flatpak,
  rpm,
  deb,
  tarball;

  String file(String version) => switch (this) {
    windowsSetup => 'Breeze-$version-windows-x64-setup.exe',
    windowsZip => 'Breeze-$version-windows-x64.zip',
    appImage => 'Breeze-$version-linux-x86_64.AppImage',
    flatpak => 'Breeze-$version-linux-x86_64.flatpak',
    rpm => 'breeze-desktop-$version-1.x86_64.rpm',
    deb => 'breeze-desktop_${version}_amd64.deb',
    tarball => 'Breeze-$version-linux-x86_64.tar.gz',
  };

  static Installed find({
    Map<String, String>? environment,
    String? executable,
    bool? windows,
    bool Function(String path)? exists,
  }) {
    final env = environment ?? Platform.environment;
    final exe = executable ?? Platform.resolvedExecutable;
    final has = exists ?? (path) => File(path).existsSync();
    if (windows ?? Platform.isWindows) {
      final folder = exe.substring(0, exe.lastIndexOf(r'\') + 1);
      return has('${folder}unins000.exe') ? windowsSetup : windowsZip;
    }
    if (has('/.flatpak-info')) return flatpak;
    // Another AppImage that started Breeze leaves its own name here, so
    // Breeze has to be running from inside the one named.
    final mounted = env['APPDIR'] ?? '';
    if ((env['APPIMAGE'] ?? '').isNotEmpty &&
        mounted.isNotEmpty &&
        exe.startsWith('$mounted/')) {
      return appImage;
    }
    if (exe.startsWith('/opt/breeze/')) {
      return has('/etc/debian_version') ? deb : rpm;
    }
    return tarball;
  }
}

typedef _Release = ({String version, String url, String sums, int bytes});

/// Looks for a newer `desktop-v*` release on GitHub, downloads it by itself or
/// when asked, checks it against the release's own SHA-256 list and puts it in
/// place.
class DesktopUpdates extends ComputerUpdates {
  static const repository = 'miloforza/breeze';
  static final _tag = RegExp(r'^desktop-v(\d+\.\d+\.\d+)$');

  final Dio http;
  final String installedVersion;
  final Installed installed;

  /// Where an installer or package waits.
  final Directory folder;
  final bool Function() playing;
  final Future<void> Function() quit;
  final Future<bool> Function(String url) open;
  final Map<String, String> environment;

  /// "Later" keeps the notice away for a week, also after a restart. Whether
  /// updates are automatic is kept in the same place.
  final Json? Function() remembered;
  final void Function(Json value) remember;
  final DateTime Function() now;
  final bool Function(String path) exists;

  /// Runs a program to its end and tells its exit code.
  final Future<int> Function(String program, List<String> arguments) run;
  final Future<void> Function(
    String program,
    List<String> arguments,
    Map<String, String> environment,
  )
  launch;

  @override
  final bool reopens;

  DesktopUpdates({
    required this.http,
    required this.installedVersion,
    required this.installed,
    required this.folder,
    required this.playing,
    required this.quit,
    required this.open,
    required this.remembered,
    required this.remember,
    this.reopens = true,
    this.now = DateTime.now,
    this.launch = detached,
    this.run = _run,
    this.exists = _exists,
    Map<String, String>? environment,
  }) : environment = environment ?? Platform.environment;

  static Future<void> detached(
    String program,
    List<String> arguments,
    Map<String, String> environment,
  ) async {
    await Process.start(
      program,
      arguments,
      environment: environment,
      includeParentEnvironment: false,
      mode: ProcessStartMode.detached,
    );
  }

  static Future<int> _run(String program, List<String> arguments) async =>
      (await Process.run(program, arguments)).exitCode;

  static bool _exists(String path) => File(path).existsSync();

  ComputerUpdatePhase _phase = ComputerUpdatePhase.idle;
  _Release? _release;
  double _progress = 0;
  File? _file;
  CancelToken? _download;
  Timer? _timer;
  bool _closed = false;

  @override
  ComputerUpdatePhase get phase => _phase;
  @override
  String get version => _release?.version ?? '';
  @override
  double get progress => _progress;

  /// An AppImage in a folder Breeze may not write to is downloaded by hand.
  @override
  late final bool installsItself = switch (installed) {
    Installed.windowsSetup => true,
    Installed.appImage => _mayReplace(),
    Installed.rpm || Installed.deb => _mayInstall(),
    _ => false,
  };

  bool get _package => installed == Installed.rpm || installed == Installed.deb;

  /// Part of the package; see packaging/linux/install-update.
  static const installer = '/opt/breeze/install-update';

  /// The system asks for a password, which Steam's Game Mode cannot show. On
  /// an image-based system a package only arrives with the next start.
  bool _mayInstall() =>
      reopens &&
      const ['/usr/bin/pkexec', '/usr/bin/curl', installer].every(exists) &&
      !exists('/run/ostree-booted');

  @override
  bool get noticed => switch (_phase) {
    ComputerUpdatePhase.available => !_putOff,
    ComputerUpdatePhase.downloading ||
    ComputerUpdatePhase.ready ||
    ComputerUpdatePhase.installing ||
    ComputerUpdatePhase.damaged ||
    ComputerUpdatePhase.failed ||
    ComputerUpdatePhase.notInstalled => !_hidden,
    _ => false,
  };
  bool _hidden = false;

  /// Cancelled, or refused by the system: not downloaded again unasked.
  String? _refused;

  @override
  bool get automatic => remembered()?['automatic'] != false;

  @override
  set automatic(bool value) {
    if (value == automatic) return;
    remember({...?remembered(), 'automatic': value});
    if (!value) {
      if (_quiet) _download?.cancel();
    } else {
      _refused = null;
      if (_phase == ComputerUpdatePhase.available && installsItself) {
        unawaited(_get(quiet: true));
      }
    }
    if (!_closed) notifyListeners();
  }

  /// Whether the running download was started without asking.
  bool _quiet = false;

  bool get _putOff {
    final said = remembered();
    final until = said?['until'];
    return said?['version'] == version &&
        until is int &&
        now().millisecondsSinceEpoch < until;
  }

  void _set(ComputerUpdatePhase phase) {
    if (_closed) return;
    _phase = phase;
    notifyListeners();
  }

  /// Looks soon after the start, then a few times a day.
  void start({
    Duration first = const Duration(seconds: 15),
    Duration every = const Duration(hours: 6),
  }) {
    _timer = Timer(first, () {
      unawaited(tidy().whenComplete(() => _look(quiet: true)));
      _timer = Timer.periodic(every, (_) => unawaited(_look(quiet: true)));
    });
  }

  @override
  void dispose() {
    _closed = true;
    _timer?.cancel();
    _download?.cancel();
    super.dispose();
  }

  @override
  Future<void> check() => _look(quiet: false);

  Future<void> _look({required bool quiet}) async {
    if (_phase
        case ComputerUpdatePhase.checking ||
            ComputerUpdatePhase.downloading ||
            ComputerUpdatePhase.ready ||
            ComputerUpdatePhase.installing) {
      return;
    }
    if (!quiet) _set(ComputerUpdatePhase.checking);
    try {
      final found = await _newest();
      if (_closed || _phase == ComputerUpdatePhase.downloading) return;
      _release = found;
      if (found != null &&
          automatic &&
          installsItself &&
          found.version != _refused) {
        return await _get(quiet: true);
      }
      _set(
        found != null
            ? ComputerUpdatePhase.available
            : quiet
            ? ComputerUpdatePhase.idle
            : ComputerUpdatePhase.upToDate,
      );
    } catch (_) {
      if (!quiet) _set(ComputerUpdatePhase.checkFailed);
    }
  }

  static String _asset(String version, String name) =>
      'https://github.com/$repository/releases/download/desktop-v$version/$name';

  Future<_Release?> _newest() async {
    final response = await http.get<Object>(
      'https://api.github.com/repos/$repository/releases',
      queryParameters: {'per_page': 50},
      options: Options(headers: {'Accept': 'application/vnd.github+json'}),
    );
    _Release? newest;
    for (final release in rows(response.data)) {
      final version = _tag.firstMatch('${release['tag_name']}')?.group(1);
      if (version == null ||
          release['draft'] != false ||
          release['prerelease'] != false ||
          !isNewer(version, newest?.version ?? installedVersion)) {
        continue;
      }
      final assets = rows(release['assets']);
      int? size(String name) {
        for (final a in assets) {
          if (a['name'] == name &&
              a['browser_download_url'] == _asset(version, name) &&
              a['size'] is int) {
            return a['size'] as int;
          }
        }
        return null;
      }

      final bytes = size(installed.file(version));
      if (bytes == null || bytes <= 0 || size('SHA256SUMS.txt') == null) {
        continue;
      }
      newest = (
        version: version,
        url: _asset(version, installed.file(version)),
        sums: _asset(version, 'SHA256SUMS.txt'),
        bytes: bytes,
      );
    }
    return newest;
  }

  static bool isNewer(String version, String than) {
    final a = version.split('.').map(int.parse).toList();
    final b = than.split('.').map(int.parse).toList();
    for (var i = 0; i < 3; i++) {
      if (a[i] != b[i]) return a[i] > b[i];
    }
    return false;
  }

  /// The AppImage file itself, also when it was started through a link.
  File get _image =>
      File(File(environment['APPIMAGE']!).resolveSymbolicLinksSync());

  bool _mayReplace() {
    try {
      final image = _image;
      File('${image.path}.new')
        ..writeAsBytesSync(const [])
        ..deleteSync();
      return true;
    } on FileSystemException {
      return false;
    }
  }

  @override
  Future<void> update() async {
    final release = _release;
    if (release == null ||
        _phase == ComputerUpdatePhase.downloading ||
        _phase == ComputerUpdatePhase.ready ||
        _phase == ComputerUpdatePhase.installing) {
      return;
    }
    if (!installsItself || _phase == ComputerUpdatePhase.notInstalled) {
      if (await open(release.url)) later();
      return;
    }
    await _get(quiet: false);
  }

  /// A [quiet] download only tells when it is ready, and never restarts Breeze
  /// by itself. When it fails, the update is offered as if it had not been
  /// tried.
  Future<void> _get({required bool quiet}) async {
    final release = _release!;
    _quiet = quiet;
    final token = _download = CancelToken();
    _progress = 0;
    _hidden = quiet;
    _file = null;
    _set(ComputerUpdatePhase.downloading);
    File? target;
    try {
      final hash = await _hashOf(release, token);
      if (installed == Installed.appImage) {
        // Beside the old one, so that it can take its place in one step.
        target = File('${_image.path}.new');
      } else {
        await folder.create(recursive: true);
        target = File(
          '${folder.path}${Platform.pathSeparator}'
          '${installed.file(release.version)}',
        );
        await _clean(except: target);
      }
      if (!await _matches(target, release.bytes, hash)) {
        await _fetch(release, target, token);
        if (!await _matches(target, release.bytes, hash)) {
          await _remove(target);
          return _set(
            quiet ? ComputerUpdatePhase.available : ComputerUpdatePhase.damaged,
          );
        }
      }
      if (token.isCancelled) throw token.cancelError!;
      if (installed == Installed.appImage) {
        final made = await Process.run('chmod', ['755', target.path]);
        if (made.exitCode != 0) throw const FileSystemException('chmod');
        // The running one keeps its own copy until it closes.
        target = await target.rename(_image.path);
      }
      _file = target;
      if (quiet) _hidden = false;
      _set(ComputerUpdatePhase.ready);
      if (!quiet && reopens && !playing()) await restart();
    } catch (_) {
      if (target != null && _file == null) await _remove(target);
      _set(
        quiet || token.isCancelled
            ? ComputerUpdatePhase.available
            : ComputerUpdatePhase.failed,
      );
    } finally {
      _download = null;
    }
  }

  Future<String> _hashOf(_Release release, CancelToken token) async {
    final sums = await http.get<String>(
      release.sums,
      cancelToken: token,
      options: Options(responseType: ResponseType.plain),
    );
    final name = installed.file(release.version);
    for (final line in '${sums.data}'.split('\n')) {
      final parts = line.trim().split(RegExp(r'\s+\*?'));
      if (parts.length == 2 &&
          parts[1] == name &&
          RegExp(r'^[a-f0-9]{64}$').hasMatch(parts[0])) {
        return parts[0];
      }
    }
    throw const FormatException('The release does not list this file.');
  }

  Future<void> _fetch(_Release release, File target, CancelToken token) async {
    var shown = 0;
    await http.download(
      release.url,
      target.path,
      cancelToken: token,
      options: Options(receiveTimeout: const Duration(seconds: 60)),
      onReceiveProgress: (got, _) {
        if (got > release.bytes) token.cancel();
        final percent = got * 100 ~/ release.bytes;
        if (percent == shown) return;
        shown = percent;
        _progress = (got / release.bytes).clamp(0, 1);
        if (!_closed) notifyListeners();
      },
    );
  }

  static Future<bool> _matches(File file, int bytes, String hash) async {
    if (!await file.exists() || await file.length() != bytes) return false;
    return '${await sha256.bind(file.openRead()).first}' == hash;
  }

  static Future<void> _remove(File file) async {
    try {
      await file.delete();
    } on FileSystemException {
      // Never written, or gone already.
    }
  }

  /// Installers of earlier updates.
  Future<void> _clean({File? except}) async {
    try {
      await for (final old in folder.list()) {
        if (old is File && old.path != except?.path) await _remove(old);
      }
    } on FileSystemException {
      // No such folder yet.
    }
  }

  /// Deletes what earlier updates left: installers of versions that are in
  /// place by now, and a new AppImage whose download was cut off. A newer
  /// installer stays, because it still waits for its restart.
  Future<void> tidy() async {
    if (installed == Installed.appImage) {
      if (_phase == ComputerUpdatePhase.downloading) return;
      try {
        await _remove(File('${_image.path}.new'));
      } on FileSystemException {
        // The AppImage was moved while it runs.
      }
      return;
    }
    try {
      await for (final old in folder.list()) {
        final name = old.uri.pathSegments.last;
        final version = RegExp(r'\d+\.\d+\.\d+').firstMatch(name)?.group(0);
        if (old is File &&
            version != null &&
            name == installed.file(version) &&
            !isNewer(version, installedVersion)) {
          await _remove(old);
        }
      }
    } on FileSystemException {
      // No such folder yet.
    }
  }

  @override
  void cancel() {
    _refused = version;
    _download?.cancel();
  }

  @override
  void later() {
    if (_phase == ComputerUpdatePhase.available) {
      remember({
        ...?remembered(),
        'version': version,
        'until': now().add(const Duration(days: 7)).millisecondsSinceEpoch,
      });
    }
    _hidden = true;
    if (!_closed) notifyListeners();
  }

  @override
  Future<void> restart() async {
    final file = _file;
    if (file == null || _phase != ComputerUpdatePhase.ready) return;
    try {
      if (installed == Installed.windowsSetup) {
        await launch(file.path, [
          '/SILENT',
          '/SUPPRESSMSGBOXES',
          '/NORESTART',
          '/waitpid=$pid',
          '/relaunch=1',
        ], environment);
      } else if (_package) {
        _hidden = false;
        _set(ComputerUpdatePhase.installing);
        final code = await run('/usr/bin/pkexec', [
          installer,
          version,
          file.path,
        ]);
        // Nobody typed the password: it can still be done later.
        if (code == 126) return _set(ComputerUpdatePhase.ready);
        await _remove(file);
        if (code != 0) {
          _refused = version;
          return _set(ComputerUpdatePhase.notInstalled);
        }
        await _reopen('/usr/bin/breeze-desktop', environment);
      } else if (reopens) {
        await _reopen(file.path, outsideAppImage(environment));
      }
    } catch (_) {
      return _set(
        _package
            ? ComputerUpdatePhase.notInstalled
            : ComputerUpdatePhase.failed,
      );
    }
    await quit();
  }

  /// Starts [program] as soon as this Breeze has closed.
  Future<void> _reopen(
    String program,
    Map<String, String> environment,
  ) => launch('/bin/sh', [
    '-c',
    r'n=0; while kill -0 "$1" 2>/dev/null && [ $n -lt 150 ]; do sleep 0.2; n=$((n+1)); done; exec "$2"',
    'breeze-restart',
    '$pid',
    program,
  ], environment);

  /// The environment Breeze was started with, before its AppImage added its
  /// own: a library folder that is gone after closing, and where it is mounted.
  static Map<String, String> outsideAppImage(Map<String, String> inside) {
    final env = {...inside}
      ..removeWhere(
        (name, _) =>
            const {'APPDIR', 'APPIMAGE', 'ARGV0', 'OWD'}.contains(name),
      );
    final libraries = (env.remove('LD_LIBRARY_PATH') ?? '')
        .split(':')
        .where((p) => p.isNotEmpty && !RegExp(r'/breeze\.\w{8}$').hasMatch(p));
    if (libraries.isNotEmpty) env['LD_LIBRARY_PATH'] = libraries.join(':');
    return env;
  }
}
