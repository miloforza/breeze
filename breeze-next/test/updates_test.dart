import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:breeze_next/breeze_next.dart';
import 'package:breeze_next/desktop/updates.dart';
import 'package:breeze_next/ui/state/computer_updates.dart';
import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart' hide Page;
import 'package:flutter_test/flutter_test.dart';
import 'package:riverpod/riverpod.dart';
import 'support.dart';

/// GitHub, with one file for every way to install and the list of their sums.
class _GitHub implements HttpClientAdapter {
  final Map<String, List<int>> files = {};
  List<Object> releases = [];
  bool down = false;
  final asked = <String>[];

  void add(
    String version,
    Map<String, List<int>> assets, {
    bool prerelease = false,
    Map<String, List<int>>? listed,
    String tag = 'desktop-v',
  }) {
    final all = {
      ...assets,
      'SHA256SUMS.txt': utf8.encode(
        [
          for (final MapEntry(:key, :value) in (listed ?? assets).entries)
            '${sha256.convert(value)}  $key',
        ].join('\n'),
      ),
    };
    final base =
        'https://github.com/miloforza/breeze/releases/download/$tag$version';
    all.forEach((name, bytes) => files['$base/$name'] = bytes);
    releases.add({
      'tag_name': '$tag$version',
      'draft': false,
      'prerelease': prerelease,
      'assets': [
        for (final MapEntry(:key, :value) in all.entries)
          {
            'name': key,
            'size': value.length,
            'browser_download_url': '$base/$key',
          },
      ],
    });
  }

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    asked.add('${options.uri}');
    if (down) throw const SocketException('offline');
    if (options.uri.host == 'api.github.com') {
      return ResponseBody.fromString(
        jsonEncode(releases),
        200,
        headers: {
          'content-type': ['application/json'],
        },
      );
    }
    final file = files['${options.uri}'];
    return file == null
        ? ResponseBody.fromString('', 404)
        : ResponseBody.fromBytes(file, 200);
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  late _GitHub github;
  late Directory dir;
  Json? remembered;
  var playing = false, quits = 0;
  var clock = DateTime(2026, 12, 26);
  final launched = <(String, List<String>, Map<String, String>)>[];
  final opened = <String>[];
  final ran = <List<String>>[];
  var exitCode = 0;
  var system = <String>{};
  const package = {
    '/usr/bin/pkexec',
    '/usr/bin/curl',
    '/opt/breeze/install-update',
  };

  setUp(() async {
    github = _GitHub();
    // By its real name: a Mac's temporary folder is a link.
    final made = await Directory.systemTemp.createTemp('breeze-updates');
    dir = Directory(await made.resolveSymbolicLinks());
    remembered = {'automatic': false};
    playing = false;
    quits = 0;
    launched.clear();
    opened.clear();
    ran.clear();
    exitCode = 0;
    system = {};
  });
  tearDown(() => dir.delete(recursive: true));

  DesktopUpdates updater(
    Installed installed, {
    bool reopens = true,
    Map<String, String> environment = const {},
  }) => DesktopUpdates(
    http: Dio()..httpClientAdapter = github,
    installedVersion: '0.8.1',
    installed: installed,
    folder: Directory('${dir.path}${Platform.pathSeparator}updates'),
    playing: () => playing,
    quit: () async => quits++,
    open: (url) async {
      opened.add(url);
      return true;
    },
    remembered: () => remembered,
    remember: (value) => remembered = value,
    now: () => clock,
    reopens: reopens,
    environment: environment,
    launch: (program, arguments, environment) async =>
        launched.add((program, arguments, environment)),
    exists: (path) => system.contains(path),
    run: (program, arguments) async {
      ran.add([program, ...arguments]);
      return exitCode;
    },
  );

  final fresh = List.generate(5000, (i) => i % 251);
  Map<String, List<int>> every(String version) => {
    for (final i in Installed.values) i.file(version): fresh,
  };

  test('knows how it was installed', () {
    Installed find(
      String exe, {
      Map<String, String> env = const {},
      Set<String> files = const {},
      bool windows = false,
    }) => Installed.find(
      environment: env,
      executable: exe,
      windows: windows,
      exists: files.contains,
    );
    const folder = r'C:\Users\me\AppData\Local\Programs\Breeze Desktop';
    expect(
      find(
        '$folder\\Breeze.exe',
        windows: true,
        files: {'$folder\\unins000.exe'},
      ),
      Installed.windowsSetup,
    );
    expect(find(r'D:\Breeze\Breeze.exe', windows: true), Installed.windowsZip);
    const inside = {'APPIMAGE': '/home/me/B.AppImage', 'APPDIR': '/tmp/.m'};
    expect(find('/tmp/.m/breeze_next', env: inside), Installed.appImage);
    // Started by another AppImage, such as a terminal.
    expect(find('/opt/breeze/breeze_next', env: inside), Installed.rpm);
    expect(
      find('/opt/breeze/breeze_next', files: {'/etc/debian_version'}),
      Installed.deb,
    );
    expect(find('/home/me/breeze/breeze_next'), Installed.tarball);
    expect(
      find('/app/breeze/breeze_next', files: {'/.flatpak-info'}),
      Installed.flatpak,
    );
  });

  test('takes the newest full desktop release that has its file', () async {
    final updates = updater(Installed.windowsZip);
    await updates.check();
    expect(updates.phase, ComputerUpdatePhase.upToDate);

    github
      ..add('0.8.1', every('0.8.1'))
      ..add('0.8.10', every('0.8.10'))
      ..add('0.8.9', every('0.8.9'))
      ..add('0.9.0', {Installed.rpm.file('0.9.0'): fresh})
      ..add('0.9.1', every('0.9.1'), prerelease: true)
      ..add('1.0.0', every('1.0.0'), tag: 'v');
    await updates.check();
    expect(updates.phase, ComputerUpdatePhase.available);
    expect(updates.version, '0.8.10');
    expect(updates.noticed, isTrue);

    github.down = true;
    await updates.check();
    expect(updates.phase, ComputerUpdatePhase.checkFailed);
  });

  test('later keeps quiet for a week, but not about a newer one', () async {
    github.add('0.8.2', every('0.8.2'));
    final updates = updater(Installed.deb);
    await updates.check();
    updates.later();
    expect(updates.noticed, isFalse);
    expect(updates.phase, ComputerUpdatePhase.available);

    final next = updater(Installed.deb);
    await next.check();
    expect(next.noticed, isFalse);
    clock = clock.add(const Duration(days: 8));
    expect(next.noticed, isTrue);
    clock = clock.subtract(const Duration(days: 8));
    github.add('0.8.3', every('0.8.3'));
    await next.check();
    expect(next.noticed, isTrue);
  });

  for (final kind in [Installed.rpm, Installed.deb]) {
    test('a ${kind.name} is installed by the system, then reopens', () async {
      github.add('0.8.2', every('0.8.2'));
      system = {...package};
      final updates = updater(kind);
      expect(updates.installsItself, isTrue);
      await updates.check();
      await updates.update();
      final file = '${dir.path}/updates/${kind.file('0.8.2')}';
      expect(ran.single, [
        '/usr/bin/pkexec',
        '/opt/breeze/install-update',
        '0.8.2',
        file,
      ]);
      expect(launched.single.$2.last, '/usr/bin/breeze-desktop');
      expect(quits, 1);
      expect(await File(file).exists(), isFalse);
    }, skip: Platform.isWindows ? 'Linux only' : null);
  }

  test('without the password a package waits, and music plays on', () async {
    github.add('0.8.2', every('0.8.2'));
    system = {...package};
    playing = true;
    exitCode = 126;
    final updates = updater(Installed.rpm);
    await updates.check();
    await updates.update();
    expect(ran, isEmpty);
    await updates.restart();
    expect(updates.phase, ComputerUpdatePhase.ready);
    expect(updates.noticed, isTrue);
    expect(quits, 0);
    exitCode = 0;
    await updates.restart();
    expect(ran, hasLength(2));
    expect(quits, 1);
  });

  test('a package the system refuses can be had by hand', () async {
    github.add('0.8.2', every('0.8.2'));
    system = {...package};
    exitCode = 1;
    final updates = updater(Installed.deb);
    await updates.check();
    await updates.update();
    expect(updates.phase, ComputerUpdatePhase.notInstalled);
    expect(launched, isEmpty);
    expect(quits, 0);
    await updates.update();
    expect(opened.single, endsWith('/breeze-desktop_0.8.2_amd64.deb'));
  });

  test('a package Breeze cannot replace opens its download', () async {
    github.add('0.8.2', every('0.8.2'));
    system = {...package, '/run/ostree-booted'};
    expect(updater(Installed.rpm).installsItself, isFalse);
    system = {...package};
    expect(updater(Installed.rpm, reopens: false).installsItself, isFalse);
    system = {};
    final updates = updater(Installed.rpm);
    expect(updates.installsItself, isFalse);
    await updates.check();
    await updates.update();
    expect(opened.single, endsWith('/breeze-desktop-0.8.2-1.x86_64.rpm'));
    expect(launched, isEmpty);
    expect(quits, 0);
  });

  test('Windows runs the new installer and closes', () async {
    github.add('0.8.2', every('0.8.2'));
    final old = File('${dir.path}/updates/Breeze-0.8.0-windows-x64-setup.exe');
    await old.create(recursive: true);
    final updates = updater(Installed.windowsSetup);
    await updates.check();
    await updates.update();
    expect(updates.phase, ComputerUpdatePhase.ready);
    final (program, arguments, _) = launched.single;
    expect(program, endsWith('Breeze-0.8.2-windows-x64-setup.exe'));
    expect(await File(program).readAsBytes(), fresh);
    expect(arguments, containsAll(['/SILENT', '/waitpid=$pid', '/relaunch=1']));
    expect(quits, 1);
    expect(await old.exists(), isFalse);
  });

  test('music plays on until the restart is asked for', () async {
    github.add('0.8.2', every('0.8.2'));
    playing = true;
    final updates = updater(Installed.windowsSetup);
    await updates.check();
    await updates.update();
    expect(updates.phase, ComputerUpdatePhase.ready);
    expect(launched, isEmpty);
    expect(quits, 0);
    await updates.restart();
    expect(launched, hasLength(1));
    expect(quits, 1);
  });

  test('a file that is not the listed one is thrown away', () async {
    final name = Installed.windowsSetup.file('0.8.2');
    github.add(
      '0.8.2',
      {name: fresh},
      listed: {
        name: [1, 2, 3],
      },
    );
    final updates = updater(Installed.windowsSetup);
    await updates.check();
    await updates.update();
    expect(updates.phase, ComputerUpdatePhase.damaged);
    expect(launched, isEmpty);
    expect(await Directory('${dir.path}/updates').list().isEmpty, isTrue);
  });

  test('a download that breaks off can be tried again', () async {
    github.add('0.8.2', every('0.8.2'));
    final updates = updater(Installed.windowsSetup);
    await updates.check();
    github.down = true;
    await updates.update();
    expect(updates.phase, ComputerUpdatePhase.failed);
    github.down = false;
    await updates.update();
    expect(updates.phase, ComputerUpdatePhase.ready);
  });

  group('automatic updates', () {
    setUp(() {
      remembered = null;
      github.add('0.8.2', every('0.8.2'));
    });

    test('download quietly and wait for the restart', () async {
      final updates = updater(Installed.windowsSetup);
      final seen = <(ComputerUpdatePhase, bool)>{};
      updates.addListener(() => seen.add((updates.phase, updates.noticed)));
      expect(updates.automatic, isTrue);
      await updates.check();
      expect(seen, {
        (ComputerUpdatePhase.checking, false),
        (ComputerUpdatePhase.downloading, false),
        (ComputerUpdatePhase.ready, true),
      });
      // Nothing was playing, and still Breeze stays open.
      expect(launched, isEmpty);
      expect(quits, 0);
      await updates.restart();
      expect(launched, hasLength(1));
      expect(quits, 1);
    });

    test('do not download a second time after a normal restart', () async {
      await updater(Installed.windowsSetup).check();
      github.asked.clear();
      final next = updater(Installed.windowsSetup);
      await next.check();
      expect(next.phase, ComputerUpdatePhase.ready);
      expect(github.asked.where((url) => url.endsWith('.exe')), isEmpty);
    });

    test('turned off, nothing downloads until asked, also later', () async {
      updater(Installed.windowsSetup).automatic = false;
      final updates = updater(Installed.windowsSetup);
      expect(updates.automatic, isFalse);
      await updates.check();
      expect(updates.phase, ComputerUpdatePhase.available);
      expect(updates.noticed, isTrue);
      expect(github.asked, hasLength(1));
      updates.later();
      expect(updates.automatic, isFalse);

      updates.automatic = true;
      expect(updates.phase, ComputerUpdatePhase.downloading);
      updates.automatic = false;
      while (updates.phase == ComputerUpdatePhase.downloading) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      expect(updates.phase, ComputerUpdatePhase.available);
    });

    test('cancelled, the same version is only offered', () async {
      final updates = updater(Installed.windowsSetup);
      void stop() {
        if (updates.phase == ComputerUpdatePhase.downloading) updates.cancel();
      }

      updates.addListener(stop);
      await updates.check();
      updates.removeListener(stop);
      expect(updates.phase, ComputerUpdatePhase.available);
      await updates.check();
      expect(updates.phase, ComputerUpdatePhase.available);
      github.add('0.8.3', every('0.8.3'));
      await updates.check();
      expect(updates.phase, ComputerUpdatePhase.ready);
      expect(updates.version, '0.8.3');
    });

    test('that fail leave the update on offer', () async {
      github.files.removeWhere((url, _) => url.endsWith('.exe'));
      final updates = updater(Installed.windowsSetup);
      await updates.check();
      expect(updates.phase, ComputerUpdatePhase.available);
      expect(updates.noticed, isTrue);
    });

    test('ask for the password only at the restart', () async {
      system = {...package};
      final updates = updater(Installed.deb);
      await updates.check();
      expect(updates.phase, ComputerUpdatePhase.ready);
      expect(ran, isEmpty);
      await updates.restart();
      expect(ran, hasLength(1));
    });

    test('never download what Breeze cannot install', () async {
      final updates = updater(Installed.windowsZip);
      await updates.check();
      expect(updates.phase, ComputerUpdatePhase.available);
      expect(github.asked, hasLength(1));
    });
  });

  group('old files', () {
    Future<Set<String>> left(Installed installed, List<String> names) async {
      final updates = updater(installed);
      await updates.folder.create();
      for (final name in names) {
        await File('${updates.folder.path}/$name').writeAsString('x');
      }
      await updates.tidy();
      return {
        await for (final file in updates.folder.list())
          file.uri.pathSegments.last,
      };
    }

    test('go once their version is in place', () async {
      for (final kind in [
        Installed.windowsSetup,
        Installed.deb,
        Installed.rpm,
      ]) {
        expect(
          await left(kind, [
            kind.file('0.8.0'),
            kind.file('0.8.1'),
            kind.file('0.8.2'),
            'mine-0.8.0.txt',
          ]),
          {kind.file('0.8.2'), 'mine-0.8.0.txt'},
        );
        await Directory('${dir.path}/updates').delete(recursive: true);
      }
    });

    test('go before a newer version is downloaded', () async {
      const kind = Installed.windowsSetup;
      await left(kind, [kind.file('0.8.2')]);
      github.add('0.8.3', every('0.8.3'));
      final updates = updater(kind)..automatic = true;
      await updates.check();
      expect(updates.phase, ComputerUpdatePhase.ready);
      expect(
        [await for (final f in updates.folder.list()) f.uri.pathSegments.last],
        [kind.file('0.8.3')],
      );
    });

    test('no folder is fine', () => updater(Installed.deb).tidy());
  });

  group('an AppImage', () {
    late File image;
    late Map<String, String> env;
    setUp(() async {
      image = File('${dir.path}/My Breeze.AppImage');
      await image.writeAsString('old');
      env = {
        'APPIMAGE': image.path,
        'APPDIR': '/tmp/.mount_x',
        'HOME': '/home/me',
        'LD_LIBRARY_PATH': '/run/user/1000/breeze.Ab12Cd34:/own/libs',
      };
      github.add('0.8.2', every('0.8.2'));
    });

    test('replaces itself under its own name and starts again', () async {
      final updates = updater(Installed.appImage, environment: env);
      expect(updates.installsItself, isTrue);
      await updates.check();
      await updates.update();
      expect(await image.readAsBytes(), fresh);
      expect((await image.stat()).modeString(), 'rwxr-xr-x');
      expect(await dir.list().length, 1);
      final (program, arguments, environment) = launched.single;
      expect(program, '/bin/sh');
      expect(arguments.last, image.path);
      expect(environment, {'HOME': '/home/me', 'LD_LIBRARY_PATH': '/own/libs'});
      expect(quits, 1);
    });

    test('loses what a cut-off download left, and nothing else', () async {
      await File('${image.path}.new').writeAsString('half');
      final other = File('${dir.path}/Breeze-0.8.0-linux-x86_64.AppImage');
      await other.writeAsString('kept by hand');
      await updater(Installed.appImage, environment: env).tidy();
      expect(await File('${image.path}.new').exists(), isFalse);
      expect(await image.readAsString(), 'old');
      expect(await other.exists(), isTrue);
    });

    test('waits for Steam in Game Mode', () async {
      final updates = updater(
        Installed.appImage,
        environment: env,
        reopens: false,
      );
      await updates.check();
      await updates.update();
      expect(await image.readAsBytes(), fresh);
      expect(quits, 0);
      await updates.restart();
      expect(launched, isEmpty);
      expect(quits, 1);
    });

    test('keeps the old one when the download fails', () async {
      final updates = updater(Installed.appImage, environment: env);
      await updates.check();
      github.down = true;
      await updates.update();
      expect(updates.phase, ComputerUpdatePhase.failed);
      expect(await image.readAsString(), 'old');
      expect(await dir.list().length, 1);
    });

    test('follows a link to the real file', () async {
      final link = Link('${dir.path}/link');
      await link.create(image.path);
      final updates = updater(
        Installed.appImage,
        environment: {...env, 'APPIMAGE': link.path},
      );
      await updates.check();
      await updates.update();
      expect(await link.target(), image.path);
      expect(await image.readAsBytes(), fresh);
    });
  }, skip: Platform.isWindows ? 'Linux only' : null);

  test('what it starts really runs on its own', () async {
    final said = File('${dir.path}${Platform.pathSeparator}said.txt');
    await (Platform.isWindows
        ? DesktopUpdates.detached('cmd.exe', [
            '/c',
            'mkdir',
            said.path,
          ], Platform.environment)
        : DesktopUpdates.detached('/bin/sh', [
            '-c',
            r'mkdir "$1"',
            'sh',
            said.path,
          ], Platform.environment));
    for (var i = 0; i < 100 && !await Directory(said.path).exists(); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
    expect(await Directory(said.path).exists(), isTrue);
  });

  test('the version is the same everywhere', () {
    expect(
      File('pubspec.yaml').readAsLinesSync(),
      contains('version: $desktopVersion'),
    );
  });

  testWidgets('the notice slides in, updates and goes away', (tester) async {
    tester.view
      ..physicalSize = const Size(1200, 800)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final ui = BreezeUiController(
      ProviderContainer(
        overrides: [
          engineProvider.overrideWithValue(Engine()),
          dbProvider.overrideWithValue(BreezeDb(NativeDatabase.memory())),
          clientVersionProvider.overrideWithValue('1'),
          resolverProvider.overrideWithValue(
            StreamResolver((id, token) async => throw StateError('offline')),
          ),
        ],
      ),
    );
    final updates = _Fake();
    ui.updates = updates;
    await tester.pumpWidget(BreezeApp(controller: ui, loadNetworkImage: false));
    await tester.pump(const Duration(seconds: 1));
    final notice = find.byKey(const ValueKey('update-notice'));
    expect(notice, findsNothing);

    updates.set(ComputerUpdatePhase.available);
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(notice, findsOneWidget);
    expect(find.text('Breeze 0.8.2 is available.'), findsOneWidget);
    await tester.tap(find.text('Update now'));
    expect(updates.calls, ['update']);

    updates.set(ComputerUpdatePhase.downloading);
    await tester.pump();
    expect(find.text('Downloading update… 40%'), findsOneWidget);
    updates.set(ComputerUpdatePhase.ready);
    await tester.pump();
    await tester.tap(find.text('Restart to update'));
    expect(updates.calls, ['update', 'restart']);

    await tester.tap(find.byKey(const ValueKey('update-later')));
    updates.shows = false;
    updates.set(ComputerUpdatePhase.available);
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(notice, findsNothing);
    expect(updates.calls.last, 'later');

    ui.setRoute(BreezeRoute.settings);
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    final part = find.byKey(const ValueKey('settings-updates'));
    await tester.scrollUntilVisible(
      part,
      300,
      scrollable: find
          .ancestor(
            of: find.text('Appearance'),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await tester.tap(part);
    await tester.pump(const Duration(seconds: 1));
    expect(find.byKey(const ValueKey('settings-update')), findsOneWidget);
    expect(find.text('Breeze 0.8.2 is available.'), findsOneWidget);
    final auto = find.byKey(const ValueKey('settings-automatic-updates'));
    await tester.ensureVisible(auto);
    await tester.pump(const Duration(seconds: 1));
    await tester.tap(auto);
    await tester.pump();
    expect(updates.automatic, isFalse);
    expect(tester.widget<SwitchListTile>(auto).value, isFalse);
    await tester.pumpWidget(const SizedBox());
    ui.dispose();
    await tester.pump(const Duration(seconds: 1));
  });
}

class _Fake extends ComputerUpdates {
  final calls = <String>[];
  bool shows = true;
  void set(ComputerUpdatePhase value) {
    phase = value;
    notifyListeners();
  }

  @override
  ComputerUpdatePhase phase = ComputerUpdatePhase.idle;
  @override
  String get version => '0.8.2';
  @override
  double get progress => 0.4;
  @override
  bool get installsItself => true;
  bool _automatic = true;
  @override
  bool get automatic => _automatic;
  @override
  set automatic(bool value) {
    _automatic = value;
    notifyListeners();
  }

  @override
  bool get reopens => true;
  @override
  bool get noticed => shows && phase != ComputerUpdatePhase.idle;
  @override
  Future<void> check() async => calls.add('check');
  @override
  Future<void> update() async => calls.add('update');
  @override
  void cancel() => calls.add('cancel');
  @override
  void later() => calls.add('later');
  @override
  Future<void> restart() async => calls.add('restart');
}
