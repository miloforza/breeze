@TestOn('linux')
library;

import 'dart:io';
import 'package:breeze_next/desktop/app_menu.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory home;
  late Map<String, String> env;
  File entry() =>
      File('${home.path}/share/applications/$desktopEntryId.desktop');

  setUp(() {
    home = Directory.systemTemp.createTempSync('breeze-menu');
    Directory('${home.path}/app').createSync();
    File('${home.path}/app/$desktopEntryId.png').writeAsStringSync('picture');
    env = {
      'HOME': home.path,
      'XDG_DATA_HOME': '${home.path}/share',
      'XDG_DATA_DIRS': '${home.path}/system',
      'APPDIR': '${home.path}/app',
      'APPIMAGE': '/home/me/My Apps/Breeze.AppImage',
    };
  });
  tearDown(() => home.deleteSync(recursive: true));

  test('an AppImage gets a menu entry that follows it when it moves', () async {
    expect(await addToAppMenu(environment: env), isTrue);
    expect(
      entry().readAsStringSync(),
      allOf(
        contains('Exec="/home/me/My Apps/Breeze.AppImage"\n'),
        contains('TryExec=/home/me/My Apps/Breeze.AppImage\n'),
        contains('StartupWMClass=breeze-desktop\n'),
      ),
    );
    final icon = '${home.path}/share/icons/hicolor/512x512/apps';
    expect(File('$icon/$desktopEntryId.png').existsSync(), isTrue);
    expect(
      entry().readAsStringSync(),
      contains('Icon=$icon/$desktopEntryId.png\n'),
    );
    expect(await addToAppMenu(environment: env), isFalse);
    env['APPIMAGE'] = '/opt/Breeze.AppImage';
    expect(await addToAppMenu(environment: env), isTrue);
    expect(entry().readAsStringSync(), contains('Exec="/opt/Breeze.AppImage"'));
  });

  test('packages, other builds and entries by hand are left alone', () async {
    expect(
      await addToAppMenu(environment: {...env}..remove('APPIMAGE')),
      isFalse,
    );
    final packaged = File(
      '${home.path}/system/applications/$desktopEntryId.desktop',
    )..createSync(recursive: true);
    expect(await addToAppMenu(environment: env), isFalse);
    packaged.deleteSync();
    entry()
      ..createSync(recursive: true)
      ..writeAsStringSync('mine');
    expect(await addToAppMenu(environment: env), isFalse);
    expect(entry().readAsStringSync(), 'mine');
  });

  test('a package takes over from the AppImage used before', () async {
    await addToAppMenu(environment: env);
    expect(entry().existsSync(), isTrue);
    File(
      '${home.path}/system/applications/$desktopEntryId.desktop',
    ).createSync(recursive: true);
    final package = {...env}
      ..remove('APPIMAGE')
      ..remove('APPDIR');
    expect(await addToAppMenu(environment: package), isFalse);
    expect(entry().existsSync(), isFalse);
    // Only its own: never one made by hand.
    entry().writeAsStringSync('mine');
    await addToAppMenu(environment: package);
    expect(entry().readAsStringSync(), 'mine');
  });

  test('the entry matches the window and the packaged one', () {
    final id = RegExp(r'g_set_prgname\("(.+?)"\)').firstMatch(
      File('linux/runner/my_application.cc').readAsStringSync(),
    )![1]!;
    // KDE takes the icon from the entry named exactly like the window.
    expect(id, desktopEntryId);
    final line = 'StartupWMClass=$id\n';
    expect(desktopEntry('/a', icon: '/i'), contains(line));
    expect(
      File('packaging/linux/breeze-desktop.desktop').readAsStringSync(),
      contains(line),
    );
    expect(
      desktopEntry(r'/a $b 5%', icon: '/i'),
      contains(r'Exec="/a \\$b 5%%"'),
    );
  });
}
