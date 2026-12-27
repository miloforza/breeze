import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'package:breeze_next/ui/components/unified_queue_view.dart';
import 'package:breeze_next/ui/components/glass_dock.dart';
import 'package:breeze_next/android/app_updates.dart';
import 'package:breeze_next/breeze_next.dart';
import 'package:breeze_next/ui/components/genre_card.dart';
import 'package:breeze_next/ui/components/glass_tabs.dart';
import 'package:breeze_next/ui/screens/detail_screen.dart';
import 'package:breeze_next/desktop/play_on.dart';
import 'package:breeze_next/src/bug_report.dart';
import 'package:breeze_next/src/quran.dart';
import 'package:breeze_next/ui/components/opening_overlay.dart';
import 'package:breeze_next/ui/components/phone_settings.dart';
import 'package:breeze_next/ui/components/qr_code.dart';
import 'package:breeze_next/ui/state/cloud_actions.dart';
import 'package:breeze_next/ui/state/phone_actions.dart';
import 'package:breeze_next/ui/state/phone_updates.dart';
import 'package:breeze_next/ui/theme/opening_style.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart' hide Page;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:riverpod/riverpod.dart';
import 'support.dart';

class _Phone implements PhoneActions {
  final images = <String>[];
  @override
  Future<void> shareImage(String name, List<int> png) async => images.add(name);

  String? scan;
  final log = <String>[];
  bool unlock = true, lock = false;
  AppUpdate? update;
  Json? report;

  @override
  String get version => '0.7.0-beta.1';
  @override
  bool beta = true;
  @override
  Future<String?> scanQr({bool pairing = false}) async => scan;
  @override
  Future<void> share(String text) async => log.add('share $text');
  @override
  void moveToBack() => log.add('back');
  @override
  Future<bool> authenticate(String reason) async {
    if (!lockSet) throw PlatformException(code: 'no_lock');
    return unlock;
  }
  var lockSet = true;
  @override
  bool get lockScreenPlayer => lock;
  @override
  Future<void> setLockScreenPlayer(bool enabled) async => lock = enabled;
  @override
  Set<String> get missingPermissions => {'overlay'};
  @override
  Future<AppUpdate?> checkUpdate() async =>
      offline ? throw StateError('offline') : update;
  bool offline = false, broken = false;
  UpdateNetwork? over;
  @override
  final ValueNotifier<UpdateStatus> updateStatus = ValueNotifier(const UpdateStatus());
  @override
  Future<void> startUpdate(AppUpdate u, {bool quiet = false, UpdateNetwork network = UpdateNetwork.any}) async {
    if (broken) throw StateError('no');
    log.add('${quiet ? 'quiet ' : ''}update ${u.version}');
    over = network;
    if (quiet) updateStatus.value = UpdateStatus(UpdatePhase.waiting, u.version, 0, true);
  }

  @override
  Future<void> cancelUpdate() async {
    log.add('cancel');
    updateStatus.value = const UpdateStatus();
  }

  @override
  Future<void> installUpdate() async => log.add('install');
  @override
  Future<Json> reportDetails() async => {'version': version};
  @override
  Future<String> sendReport(Json r) async {
    report = r;
    return 'BRZ-1';
  }

  @override
  Future<int> audioCacheBytes() async => 0;
  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

class _Account implements BreezeCloudActions {
  final BreezeUiController? ui;
  final log = <String>[];
  Completer<void>? wait;
  _Account([this.ui]);

  @override
  Future<void> signIn(String email, String password) async {
    await wait?.future;
    if (password == 'wrong') throw const CloudError(401, 'Wrong email or password.');
    log.add('in $email $password');
    ui!.setCloudUser({'displayName': 'Mar', 'email': email});
  }

  @override
  Future<List<String>> register(String e, String p, String name, {String inviteCode = ''}) async {
    await wait?.future;
    log.add('new $e $name $inviteCode');
    ui!.setCloudUser({'displayName': name, 'email': e});
    return ['CODE-A', 'CODE-B'];
  }

  @override
  Future<Json> backupCodes() async => {
    'unused': 7,
    'total': 8,
    'slots': [
      {'slot': 1, 'used': true},
      {'slot': 2, 'used': false},
    ],
  };
  List<String> codes = [];
  void _check(String password) {
    log.add('password $password');
    if (password != 'right one') {
      throw const CloudError(403, 'Your current password is incorrect.');
    }
  }

  @override
  Future<List<String>> regenerateBackupCodes(String password) async {
    _check(password);
    return ['NEW1', 'NEW2'];
  }

  @override
  Future<List<String>> savedBackupCodes(String password) async {
    _check(password);
    return codes;
  }

  @override
  Future<bool> keepBackupCodes(List<String> made) async {
    codes = made;
    return keeps;
  }

  var keeps = true;
  @override
  Future<void> resetPassword(String e, String c, String p) async =>
      log.add('$e $c $p');
  @override
  Future<Json> startPairing() async => {
    'userCode': 'ABC234',
    'deviceCode': 'd',
    'qrUri': 'https://breeze.example/activate?code=ABC234',
  };
  @override
  Future<bool> pollPairing(String deviceCode) async => false;
  @override
  Future<String> approvePairing(String userCode) async {
    log.add(userCode);
    return 'Living room TV';
  }

  List<Json> signedIn = [];
  @override
  Future<List<Json>> devices() async => signedIn;
  @override
  Future<void> renameDevice(String id, String name) async {
    log.add('rename $id $name');
    signedIn = [
      for (final d in signedIn)
        if (d['id'] == id) {...d, 'deviceName': name} else d,
    ];
  }

  @override
  Future<void> removeDevice(String id) async {
    log.add('remove $id');
    signedIn = [
      for (final d in signedIn)
        if (d['id'] != id) d,
    ];
  }

  @override
  Future<int> changePassword(
    String current,
    String next, {
    bool keepDevices = false,
  }) async {
    if (current == 'wrong') {
      throw const CloudError(403, 'Your current password is incorrect.');
    }
    log.add('password $next${keepDevices ? ' keep' : ''}');
    return keepDevices ? 0 : 1;
  }
  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

class _Relay implements Cloud {
  final Uri uri;
  _Relay(this.uri);
  @override
  String get deviceId => 'me';
  @override
  String get relayId => '';
  @override
  Future<SocketSession> playOn() => SocketSession.connect(uri);
  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

(ProviderContainer, BreezeUiController) _make() {
  final container = ProviderContainer(
    overrides: [
      engineProvider.overrideWithValue(Engine()),
      dbProvider.overrideWithValue(BreezeDb(NativeDatabase.memory())),
      clientVersionProvider.overrideWithValue('1'),
      resolverProvider.overrideWithValue(
        StreamResolver((id, token) async => throw StateError('offline')),
      ),
    ],
  );
  return (container, BreezeUiController(container));
}

void main() {
  Future<(BreezeUiController, _Phone)> phoneApp(WidgetTester tester) async {
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final ui = _make().$2, phone = _Phone();
    ui.phone = phone;
    await tester.pumpWidget(BreezeApp(controller: ui, loadNetworkImage: false));
    await tester.pumpAndSettle();
    return (ui, phone);
  }

  Finder key(String k) => find.byKey(ValueKey(k));

  /// The sign-in waves never rest, so pumpAndSettle would wait forever.
  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  Future<void> openSettings(WidgetTester tester, String target) async {
    await tester.tap(key('home-profile-btn'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(key('profile-open-settings'));
    await tester.tap(key('profile-open-settings'));
    await tester.pumpAndSettle();
    final ui = BreezeScope.of(tester.element(key('settings-scroll')));
    expect(key(target), findsNothing, reason: 'Settings start closed');
    ui
      ..toggleSettings('playback')
      ..toggleSettings('phone')
      ..toggleSettings('help');
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      key(target),
      250,
      scrollable: find
          .descendant(
            of: find.byKey(const ValueKey('settings-scroll')),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await tester.pumpAndSettle();
    // Clear the floating mini player and navigation.
    await tester.ensureVisible(key(target));
    await tester.pumpAndSettle();
  }

  testWidgets('starts before Android knows the screen size', (tester) async {
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final ui = _make().$2..phone = _Phone();
    for (final size in [Size.zero, const Size(412, 915)]) {
      tester.view.physicalSize = size;
      await tester.pumpWidget(BreezeApp(controller: ui, loadNetworkImage: false));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull, reason: '$size');
    }
  });

  group('Codes', () {
    test('invites accept links from both apps and nothing else', () {
      for (final s in [
        'abc-234',
        'breeze://together/ABC234',
        'breeze-beta://together/ABC234',
        'https://breeze.example/together/ABC234',
      ]) {
        expect(roomCode(s), 'ABC234');
      }
      expect(() => roomCode('https://evil.example/x/ABC234'), throwsFormatException);
      expect(() => roomCode('breeze://tv-auth?code=ABC234'), throwsFormatException);
    });

    test('sign-in codes never accept an invite', () {
      expect(pairingCode('breeze://tv-auth?code=abc234'), 'ABC234');
      expect(pairingCode('https://breeze.example/activate?code=ABC234'), 'ABC234');
      expect(pairingCode('abc 234'), 'ABC234');
      expect(() => pairingCode('breeze://together/ABC234'), throwsFormatException);
      expect(() => pairingCode('ABC'), throwsFormatException);
    });
  });

  group('Phone screens', () {
    testWidgets('scanning an invite joins; a wrong code does not', (tester) async {
      final (ui, phone) = await phoneApp(tester);
      final joined = <String>[];
      ui.onJoinTogether = (c) async => joined.add(c);
      ui.openSheet(BreezeSheetType.together);
      await tester.pumpAndSettle();
      phone.scan = 'https://evil.example/hello';
      await tester.ensureVisible(key('together-scan'));
      await tester.tap(key('together-scan'));
      await tester.pumpAndSettle();
      expect(joined, isEmpty);
      phone.scan = 'breeze-beta://together/ABC234';
      await tester.tap(key('together-scan'));
      await tester.pump();
      expect(joined, ['ABC234']);
      await tester.pump(const Duration(seconds: 5));
    });

    testWidgets('a hosted session shows its QR code', (tester) async {
      final (ui, phone) = await phoneApp(tester);
      ui.setTogetherState(active: true, host: true, code: 'ABC234');
      ui.openSheet(BreezeSheetType.together);
      await tester.pumpAndSettle();
      expect(key('together-qr'), findsOneWidget);
      expect(find.byType(BreezeQrCode), findsOneWidget);
      await tester.ensureVisible(key('together-share'));
      await tester.tap(key('together-share'));
      expect(phone.log.single, contains('ABC234'));
    });

    testWidgets('a short flick down closes any sheet', (tester) async {
      final (ui, _) = await phoneApp(tester);
      for (final sheet in [
        BreezeSheetType.eq,
        BreezeSheetType.together,
        BreezeSheetType.timer,
        BreezeSheetType.playlist,
      ]) {
        final panel = key('glass-sheet-${sheet.name}');
        Future<void> flick(double by, double speed) async {
          final from = tester.getTopLeft(panel) + const Offset(60, 40);
          await tester.flingFrom(from, Offset(0, by), speed);
          await tester.pumpAndSettle();
        }

        ui.openSheet(sheet);
        await tester.pumpAndSettle();
        await flick(45, 90);
        expect(ui.activeSheet, sheet, reason: 'a slow nudge springs back');
        await flick(60, 900);
        expect(ui.activeSheet, isNull, reason: '${sheet.name} was thrown');
      }
    }, variant: const TargetPlatformVariant({
      TargetPlatform.iOS,
      TargetPlatform.android,
    }));

    testWidgets('Back closes, then goes Home, then leaves the app', (tester) async {
      final (ui, phone) = await phoneApp(tester);
      ui.openPlaylist('missing');
      ui.setLibrarySubView(LibrarySubView.playlists);
      ui.openSheet(BreezeSheetType.timer);
      await tester.pumpAndSettle();
      Future<void> back() async {
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
      }

      await back();
      expect(ui.activeSheet, isNull);
      await back();
      expect(ui.librarySubView, LibrarySubView.overview);
      await back();
      expect(ui.route, BreezeRoute.home);
      expect(phone.log, isEmpty);
      await back();
      expect(phone.log, isEmpty, reason: 'the first press on Home only warns');
      await back();
      expect(phone.log, ['back']);
    });

    testWidgets('Library pages go back to Library, then Home', (tester) async {
      final (ui, _) = await phoneApp(tester);
      // Left open, then reached again from another tab, or the PC's sidebar.
      for (final route in [BreezeRoute.library, BreezeRoute.downloads]) {
        ui
          ..setLibrarySubView(LibrarySubView.downloaded)
          ..setRoute(BreezeRoute.search)
          ..setRoute(route);
        await tester.pumpAndSettle();
        await tester.tap(key('library-sub-back'));
        await tester.pumpAndSettle();
        expect(ui.route, BreezeRoute.library);
        expect(ui.librarySubView, LibrarySubView.overview);
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(ui.route, BreezeRoute.home);
      }
    });

    testWidgets('Back on Home warns, and leaves only on a second press soon', (tester) async {
      final (ui, phone) = await phoneApp(tester);
      const notice = 'Press back again to exit';
      Future<void> back() async {
        await tester.binding.handlePopRoute();
        await tester.pump();
      }

      await back();
      expect(find.text(notice), findsOneWidget);
      expect(phone.log, isEmpty);
      await tester.runAsync(
        () => Future<void>.delayed(BreezeUiController.backAgain + const Duration(milliseconds: 100)),
      );
      await tester.pump(BreezeUiController.backAgain);
      expect(find.text(notice), findsNothing);
      await back();
      expect(phone.log, isEmpty, reason: 'too late counts as a first press');

      // Closing something in between starts over.
      ui.openSheet(BreezeSheetType.timer);
      await tester.pumpAndSettle();
      await back();
      expect(ui.activeSheet, isNull);
      await back();
      expect(phone.log, isEmpty);
      await back();
      expect(phone.log, ['back']);
      expect(find.text(notice), findsNothing);
      await tester.pumpAndSettle();

      ui.setLanguage('pt-BR');
      addTearDown(() => ui.setLanguage('en'));
      await back();
      expect(find.text('Pressione voltar novamente para sair'), findsOneWidget);
      await tester.pump(const Duration(seconds: 3));
    });

    testWidgets('tabs reach Podcasts, and Quran once enabled', (tester) async {
      final (ui, _) = await phoneApp(tester);
      expect(key('mode-quran'), findsNothing);
      String? asked;
      ui.onBrowseMode = (q, mode) async {
        asked = '$mode $q';
        return [song(1)];
      };
      await tester.tap(key('mode-podcasts').first);
      await tester.pumpAndSettle();
      await tester.tap(key('podcast-topic-history'));
      await tester.pumpAndSettle();
      expect(asked, 'podcasts History podcast');
      expect(find.text('Song 1'), findsOneWidget);
      ui.setModeEnabled('quran', true);
      await tester.pumpAndSettle();
      ui.setRoute(BreezeRoute.quran);
      await tester.pumpAndSettle();
      ui.setQuranReciter('husary');
      await tester.pumpAndSettle();
      await tester.tap(key('surah-1'));
      await tester.pumpAndSettle();
      expect(asked, startsWith('quran Surah Al-Fatihah'));
      expect(asked, contains('Husary'));
      // The recordings to follow along with come before those on YouTube.
      expect(
        tester.getTopLeft(key('recitation-husary')).dy,
        lessThan(tester.getTopLeft(key('recitation-minshawi')).dy),
      );
      expect(ui.surahOf(Track.fromJson({...song(1).toJson(), 'kind': 'quran'})),
          surahs.first);
      unawaited(ui.playTrack(recitationOf(surahs.first, reciters.first),
          contextTracks: recitationsBy(reciters.first)));
      await tester.pump();
      expect(ui.currentTrack!.title, 'Al-Fatihah');
      expect(ui.timeline.entries, hasLength(114));
      expect(ui.wordsLabel, 'Read');
      await ui.togglePlayPause();
      await tester.pump(const Duration(seconds: 11));
    });

    testWidgets('the category switcher stays put from page to page', (tester) async {
      final (ui, _) = await phoneApp(tester);
      ui.setModeEnabled('quran', true);
      await tester.pumpAndSettle();
      expect(key('home-search-pill'), findsNothing);
      final home = tester.getRect(key('mode-podcasts'));
      for (final mode in ['podcasts', 'quran', 'music']) {
        await tester.tap(key('mode-$mode'));
        await tester.pumpAndSettle();
        expect(tester.getRect(key('mode-podcasts')), home, reason: mode);
      }
      expect(ui.route, BreezeRoute.home);
    });

    testWidgets('the switcher is centred, and gone with one category', (tester) async {
      final (ui, _) = await phoneApp(tester);
      final middle = tester.view.physicalSize.width / tester.view.devicePixelRatio / 2;
      double centre() =>
          (tester.getRect(key('mode-music')).left +
              tester.getRect(key(ui.modeEnabled('quran') ? 'mode-quran' : 'mode-radio')).right) /
          2;
      expect(centre(), closeTo(middle, 1));
      ui.setModeEnabled('quran', true);
      await tester.pumpAndSettle();
      expect(centre(), closeTo(middle, 1));

      ui.setModeEnabled('quran', false);
      ui.setModeEnabled('podcasts', false);
      ui.setModeEnabled('radio', false);
      await tester.pumpAndSettle();
      expect(key('mode-music'), findsNothing);
      expect(ui.route, BreezeRoute.home);

      ui.setModeEnabled('podcasts', true);
      ui.setModeEnabled('music', false);
      await tester.pumpAndSettle();
      expect(key('mode-podcasts'), findsNothing);
      expect(ui.route, BreezeRoute.podcasts);
      ui.setRoute(BreezeRoute.search);
      ui.setRoute(BreezeRoute.home);
      expect(ui.route, BreezeRoute.podcasts);
      final again = BreezeUiController(ui.container)..applySettings(ui.settingsJson);
      addTearDown(again.dispose);
      expect(again.route, BreezeRoute.podcasts);
    });

    testWidgets('a playlist opens, loses one song, and can be deleted', (tester) async {
      final (ui, _) = await phoneApp(tester);
      ui.savePlaylistCopy('Road trip', [song(1), song(2)]);
      ui.openPlaylist(ui.library.playlists.single.id);
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 5));
      await tester.tap(key('playlist-remove-${song(1).id}'));
      await tester.pumpAndSettle();
      expect(ui.openedPlaylist!.tracks.map((t) => t.id), [song(2).id]);
      await tester.tap(key('playlist-delete'));
      await tester.pumpAndSettle();
      await tester.tap(key('playlist-confirm-delete'));
      await tester.pumpAndSettle();
      expect(ui.library.playlists, isEmpty);
      expect(ui.librarySubView, LibrarySubView.playlists);
    });

    testWidgets('lock-screen player, updates and a report', (tester) async {
      final (_, phone) = await phoneApp(tester);
      await openSettings(tester, 'phone-lockscreen');
      await tester.tap(key('phone-lockscreen'));
      await tester.pumpAndSettle();
      expect(phone.lock, isTrue);
      expect(key('phone-permission-overlay'), findsOneWidget);
      await tester.ensureVisible(key('phone-check-update'));
      await tester.pumpAndSettle();
      await tester.tap(key('phone-check-update'));
      await tester.pumpAndSettle();
      expect(find.text('Breeze Beta is up to date.'), findsOneWidget);
      phone.update = const AppUpdate(version: '0.7.0-beta.2', url: 'u', sha256: 's');
      await tester.tap(key('phone-check-update'));
      await tester.pumpAndSettle();
      expect(key('phone-install-update'), findsNothing);
      await tester.tap(key('phone-download-update'));
      await tester.pumpAndSettle();
      expect(phone.log, ['update 0.7.0-beta.2']);

      // Android reports back while it downloads, also after a restart.
      UpdateStatus at(Json j) => phone.updateStatus.value = UpdateStatus.fromJson({'version': '0.7.0-beta.2', ...j});
      at({'phase': 'downloading', 'progress': .42});
      await tester.pump();
      expect(find.textContaining('42%'), findsOneWidget);
      expect(tester.widget<LinearProgressIndicator>(find.descendant(of: find.byType(PhoneSupport), matching: find.byType(LinearProgressIndicator))).value, .42);
      expect(key('phone-download-update'), findsNothing);
      at({'phase': 'waiting'});
      await tester.pump();
      expect(find.text('Waiting for a connection…'), findsOneWidget);
      await tester.tap(key('phone-cancel-update'));
      await tester.pumpAndSettle();
      expect(phone.log.last, 'cancel');
      at({'phase': 'damaged'});
      await tester.pump();
      expect(find.textContaining('did not pass verification'), findsOneWidget);
      expect(key('phone-download-update'), findsOneWidget);
      at({'phase': 'ready'});
      await tester.pump();
      expect(find.text('Breeze Beta 0.7.0-beta.2 is ready to install.'), findsOneWidget);
      await tester.tap(key('phone-install-update'));
      await tester.pumpAndSettle();
      expect(phone.log.last, 'install');
      await tester.tap(key('phone-report'));
      await tester.pumpAndSettle();
      await tester.tap(key('report-send'));
      await tester.pumpAndSettle();
      expect(phone.report, isNull);
      await tester.enterText(key('report-text'), 'Music stops');
      await tester.tap(key('report-send'));
      await tester.pumpAndSettle();
      expect(phone.report, {'version': '0.7.0-beta.1', 'description': 'Music stops'});
      expect(find.textContaining('BRZ-1'), findsOneWidget);
    });

    testWidgets('backup codes need the password and the phone lock', (tester) async {
      final (ui, phone) = await phoneApp(tester);
      final cloud = _Account()..codes = ['SAVED-CODE'];
      ui.cloud = cloud;
      ui.setCloudUser({'email': 'listener@example.com'});
      ui.openSheet(BreezeSheetType.account);
      await tester.pumpAndSettle();
      Future<void> press(String k) async {
        await tester.ensureVisible(key(k));
        await tester.pumpAndSettle();
        await tester.tap(key(k));
        await tester.pumpAndSettle();
      }

      await press('cloud-backup-codes');
      expect(find.textContaining('7'), findsWidgets);
      final log = cloud.log..clear();
      // Nothing to press before the password is typed.
      await press('backup-view');
      await press('backup-regenerate');
      expect(log, isEmpty);
      expect(tester.widget<OutlinedButton>(key('backup-regenerate')).onPressed, isNull);

      // The password is not enough while the phone stays locked.
      phone.unlock = false;
      await tester.enterText(key('backup-password'), 'right one');
      await press('backup-view');
      await press('backup-regenerate');
      expect(log, isEmpty);

      // Nor is the phone's lock without the right password.
      phone.unlock = true;
      await tester.enterText(key('backup-password'), 'wrong');
      await press('backup-view');
      expect(find.text('Your current password is incorrect.'), findsOneWidget);
      expect(find.textContaining('SAVED-CODE'), findsNothing);

      await tester.enterText(key('backup-password'), 'right one');
      await press('backup-view');
      expect(find.textContaining('SAVED-CODE'), findsOneWidget);
      expect(key('backup-once'), findsNothing);
      await press('backup-done');

      // None here, or another device made newer ones.
      cloud.codes = [];
      await press('cloud-backup-codes');
      await tester.enterText(key('backup-password'), 'right one');
      await press('backup-view');
      expect(find.textContaining('saved on this device'), findsOneWidget);
      await press('backup-regenerate');
      expect(find.textContaining('NEW1'), findsOneWidget);
      expect(cloud.codes, ['NEW1', 'NEW2']);
      await press('backup-done');

      // A phone without a lock has the password alone. New codes show even
      // when it could not keep them.
      phone.lockSet = false;
      cloud.keeps = false;
      await press('cloud-backup-codes');
      await tester.enterText(key('backup-password'), 'right one');
      await press('backup-regenerate');
      expect(find.textContaining('NEW1'), findsOneWidget);
      expect(key('backup-once'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Manage opens the account window with its devices', (
      tester,
    ) async {
      final (ui, _) = await phoneApp(tester);
      final account = _Account(ui)
        ..signedIn = [
          {'id': 'tv-000001', 'deviceName': 'TV', 'platform': 'android-tv'},
          {'id': 'me-000001', 'deviceName': 'Phone', 'current': true},
        ];
      var picked = 0;
      ui
        ..cloud = account
        ..onPickAvatar = (() async {
          picked++;
          return null;
        })
        ..setCloudUser({'displayName': 'Mar', 'email': 'mar@example.com'});
      await tester.pump();
      await tester.tap(key('home-profile-btn'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(key('profile-open-cloud'));
      await tester.tap(key('profile-open-cloud'));
      await tester.pumpAndSettle();
      expect(ui.activeSheet, BreezeSheetType.account);
      expect(ui.route, BreezeRoute.home);
      await tester.tap(key('profile-photo'));
      expect(picked, 1);

      Future<void> tap(String k) async {
        await tester.ensureVisible(key(k));
        await tester.pumpAndSettle();
        await tester.tap(key(k));
        await tester.pumpAndSettle();
      }

      // This one comes first, and cannot sign itself out here.
      expect(
        tester.getTopLeft(key('account-device-me-000001')).dy,
        lessThan(tester.getTopLeft(key('account-device-tv-000001')).dy),
      );
      expect(find.text('This device'), findsOneWidget);
      expect(key('account-leave-me-000001'), findsNothing);

      await tap('account-rename-tv-000001');
      await tester.enterText(key('account-device-name'), 'Living room');
      await tap('account-device-save');
      expect(find.text('Living room'), findsOneWidget);

      // Signing one out asks first.
      await tap('account-leave-tv-000001');
      await tap('account-device-keep');
      expect(account.log, ['rename tv-000001 Living room']);
      await tap('account-leave-tv-000001');
      await tap('account-device-leave');
      expect(account.log.last, 'remove tv-000001');
      expect(key('account-device-tv-000001'), findsNothing);
      expect(find.text('Living room is signed out.'), findsOneWidget);

      // A TV is signed in from here, by its picture code or by typing it.
      expect(key('cloud-scan-pairing'), findsNothing);
      await tap('account-add-device');
      expect(key('cloud-scan-pairing'), findsOneWidget);
      await tester.enterText(key('cloud-approve-code'), 'abc');
      await tap('cloud-approve');
      expect(
        find.text('Type the 6 characters the other device shows.'),
        findsOneWidget,
      );
      await tester.enterText(key('cloud-approve-code'), 'abc-234');
      await tap('cloud-approve');
      expect(account.log.last, 'ABC234');
      expect(find.text('Living room TV is signed in.'), findsOneWidget);
      expect(key('cloud-approve-code'), findsNothing);

      await tap('account-password');
      await tester.enterText(key('account-password-current'), 'wrong');
      await tester.enterText(key('account-password-new'), 'short');
      await tap('account-password-save');
      expect(
        find.text('Password must be between 8 and 128 characters.'),
        findsOneWidget,
      );
      await tester.enterText(key('account-password-new'), 'long enough');
      await tap('account-password-save');
      expect(find.text('Your current password is incorrect.'), findsOneWidget);
      await tester.enterText(key('account-password-current'), 'right one');
      await tap('account-password-save');
      expect(account.log.last, 'password long enough');
      expect(key('account-password-new'), findsNothing);
      expect(
        find.text('Password changed. Your other devices were signed out.'),
        findsOneWidget,
      );

      await tap('account-password');
      await tester.enterText(key('account-password-current'), 'long enough');
      await tester.enterText(key('account-password-new'), 'another one');
      await tap('account-password-leave');
      await tap('account-password-save');
      expect(account.log.last, 'password another one keep');
      expect(
        find.text('Password changed. Your other devices stay signed in.'),
        findsOneWidget,
      );

      // Signed out by another device while this is open.
      ui.setCloudUser(null, message: 'Signed out elsewhere');
      await tester.pumpAndSettle();
      expect(key('account-signed-out'), findsOneWidget);
      expect(key('account-add-device'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    Future<_Account> popup(WidgetTester tester, BreezeUiController ui) async {
      final account = _Account(ui);
      ui.cloud = account;
      ui.setCloudUser(null);
      await tester.pump();
      await tester.tap(key('home-profile-btn'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(key('profile-open-cloud'));
      await tester.tap(key('profile-open-cloud'));
      await settle(tester);
      expect(ui.route, BreezeRoute.home);
      expect(key('sign-in-submit'), findsOneWidget);
      return account;
    }

    Future<void> press(WidgetTester tester, String k) async {
      await tester.ensureVisible(key(k));
      await tester.pump();
      await tester.tap(key(k));
      await settle(tester);
    }

    testWidgets('the avatar opens the sign-in popup, which greets and closes', (tester) async {
      final (ui, _) = await phoneApp(tester);
      final account = await popup(tester, ui);
      await press(tester, 'sign-in-submit');
      expect(key('sign-in-error'), findsOneWidget);
      await tester.enterText(key('sign-in-email'), ' a@example.com ');
      await tester.enterText(key('sign-in-password'), 'wrong');
      await press(tester, 'sign-in-submit');
      expect(find.text('Wrong email or password.'), findsOneWidget);
      await tester.enterText(key('sign-in-password'), 'test-password');
      await press(tester, 'sign-in-submit');
      expect(key('sign-in-welcome'), findsOneWidget);
      expect(account.log.last, 'in a@example.com test-password');
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();
      expect(ui.activeSheet, isNull);
      expect(key('sign-in-welcome'), findsNothing);
      expect(ui.cloudUser, isNotNull);
    });

    testWidgets('a new account needs an invite; its codes survive closing the popup', (tester) async {
      final (ui, phone) = await phoneApp(tester);
      final account = await popup(tester, ui);
      await press(tester, 'sign-in-tab-create');
      await tester.enterText(key('sign-in-name'), 'Mar');
      await tester.enterText(key('sign-in-email'), 'a@example.com');
      await tester.enterText(key('sign-in-password'), 'test-password');
      await tester.enterText(key('sign-in-confirm'), 'test-passwor');
      await press(tester, 'sign-in-submit');
      expect(find.text('Enter the invite code or link you received.'), findsOneWidget);
      await tester.enterText(key('sign-in-invite'), 'https://breeze.example/i#k7np4x2m');
      await press(tester, 'sign-in-submit');
      expect(find.text("The passwords don't match."), findsOneWidget);
      expect(account.log, isEmpty);
      await tester.enterText(key('sign-in-confirm'), 'test-password');

      final server = account.wait = Completer<void>();
      await press(tester, 'sign-in-submit');
      ui.closeSheet();
      await tester.pumpAndSettle();
      server.complete();
      await tester.pumpAndSettle();
      expect(account.log, ['new a@example.com Mar K7NP-4X2M']);
      expect(find.textContaining('CODE-A'), findsOneWidget);
      expect(account.codes, ['CODE-A', 'CODE-B']);
      await tester.tap(key('backup-done'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });

    testWidgets('another device shows a QR code; a forgotten password resets', (tester) async {
      final (ui, _) = await phoneApp(tester);
      final account = await popup(tester, ui);
      await press(tester, 'sign-in-device');
      expect(key('sign-in-qr'), findsOneWidget);
      expect(find.text('ABC-234'), findsOneWidget);
      await press(tester, 'sign-in-back');
      await press(tester, 'sign-in-forgot');
      await tester.enterText(key('sign-in-email'), 'a@example.com');
      await tester.enterText(key('sign-in-code'), 'CODE1');
      await tester.enterText(key('sign-in-password'), 'test-password');
      await press(tester, 'sign-in-submit');
      expect(account.log, ['a@example.com CODE1 test-password']);
      expect(key('sign-in-welcome'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('a scanned sign-in code asks before it lets a device in', (tester) async {
      final (ui, _) = await phoneApp(tester);
      final account = ui.cloud = _Account(ui);
      ui.setCloudUser({'id': 'u', 'username': 'Mar'});
      ui.askToApprove('ABC234');
      await tester.pumpAndSettle();
      expect(find.text('ABC-234'), findsOneWidget);
      expect(find.textContaining('your account, Mar'), findsOneWidget);
      await press(tester, 'approve-no');
      await tester.pumpAndSettle();
      expect(ui.activeSheet, isNull);
      expect(account.log, isEmpty);

      ui.askToApprove('ABC234');
      await tester.pumpAndSettle();
      await press(tester, 'approve-yes');
      expect(account.log, ['ABC234']);
      expect(find.text('Living room TV is signed in.'), findsOneWidget);
      ui.closeSheet();
      await tester.pumpAndSettle();
      // The next device is asked about anew.
      ui.askToApprove('XYZ789');
      await tester.pumpAndSettle();
      expect(find.text('XYZ-789'), findsOneWidget);
    });

    testWidgets('signed out, a scanned code waits for the sign-in', (tester) async {
      final (ui, _) = await phoneApp(tester);
      final account = ui.cloud = _Account(ui);
      ui.askToApprove('ABC234');
      // The sign-in's waves never rest.
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(ui.activeSheet, BreezeSheetType.signIn);
      expect(find.textContaining('Sign in here first'), findsOneWidget);
      await tester.enterText(key('sign-in-email'), 'a@example.com');
      await tester.enterText(key('sign-in-password'), 'test-password');
      await press(tester, 'sign-in-submit');
      ui.setCloudUser({'id': 'u', 'username': 'Mar'});
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();
      expect(ui.activeSheet, BreezeSheetType.approveDevice);
      expect(find.text('ABC-234'), findsOneWidget);
      expect(account.log.where((l) => l.contains('ABC234')), isEmpty);

      // Closing the sign-in forgets the code.
      ui.setCloudUser(null);
      ui.askToApprove('ABC234');
      ui.closeSheet();
      expect(ui.signInCode, isNull);
    });

    testWidgets('PC shows a centred popup from the sidebar', (tester) async {
      tester.view.physicalSize = const Size(1440, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final ui = _make().$2;
      ui.cloud = _Account(ui);
      await tester.pumpWidget(BreezeApp(controller: ui, loadNetworkImage: false));
      await settle(tester);
      await tester.tap(key('sidebar-profile-btn'));
      await settle(tester);
      await tester.tap(key('profile-open-cloud'));
      await settle(tester);
      final box = tester.getRect(key('glass-sheet-signIn'));
      expect(box.center.dx, closeTo(720, 1));
      expect(box.center.dy, closeTo(450, 1));
      expect(box.width, 400);

      // The keyboard alone signs in, and the button shows that it heard Enter.
      final account = ui.cloud! as _Account;
      final server = account.wait = Completer<void>();
      await tester.enterText(key('sign-in-email'), 'a@example.com');
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      tester.testTextInput.enterText('test-password');
      await tester.pump();
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await settle(tester);
      expect(key('sign-in-busy'), findsOneWidget);
      expect(find.text('Signing in…'), findsOneWidget);
      server.complete();
      await settle(tester);
      expect(account.log, ['in a@example.com test-password']);
      expect(key('sign-in-welcome'), findsOneWidget);

      ui.closeSheet();
      await settle(tester);
      await settle(tester);
      expect(key('glass-sheet-signIn'), findsNothing);
    });

    test('invites come from codes and links, never from room links', () {
      for (final ok in ['K7NP4X2M', ' k7np-4x2m ', 'https://x.example/i#K7NP4X2M', 'breeze://invite?code=K7NP-4X2M']) {
        expect(inviteCode(ok), 'K7NP-4X2M');
      }
      for (final bad in ['', 'ABC234', 'breeze://together/ABC234', 'https://x.example/i#']) {
        expect(() => inviteCode(bad), throwsFormatException);
      }
    });
  });

  testWidgets('Home says beta next to the logo', (tester) async {
    await phoneApp(tester);
    expect(key('home-beta-tag'), findsOneWidget);
  });

  testWidgets("nothing lies under Android's three buttons", (tester) async {
    final (ui, _) = await phoneApp(tester);
    final view = tester.view, ratio = view.devicePixelRatio;
    const bar = 48.0;
    final top = view.physicalSize.height / ratio - bar;
    view.padding = view.viewPadding = FakeViewPadding(bottom: bar * ratio);
    addTearDown(view.reset);
    await tester.pumpAndSettle();
    expect(tester.getRect(key('mnav-search')).bottom, lessThanOrEqualTo(top));
    await tester.tap(key('home-profile-btn'));
    await tester.pumpAndSettle();
    expect(
      tester.getRect(key('profile-open-settings')).bottom,
      lessThanOrEqualTo(top),
    );
    await tester.tap(key('profile-open-settings'));
    await tester.pumpAndSettle();
    expect(ui.route, BreezeRoute.settings);
    // Every panel, scrolled to its end, keeps clear of the buttons.
    for (final sheet in [BreezeSheetType.together, BreezeSheetType.eq, BreezeSheetType.timer]) {
      ui.openSheet(sheet);
      await tester.pumpAndSettle();
      final panel = key('glass-sheet-${sheet.name}');
      final scroll = find.descendant(of: panel, matching: find.byType(SingleChildScrollView)).first;
      expect(tester.getRect(scroll).bottom, lessThanOrEqualTo(top), reason: '$sheet');
      ui.closeSheet();
      await tester.pumpAndSettle();
    }
  });

  testWidgets('a panel follows the finger from anywhere, and closes when let go far down', (tester) async {
    final (ui, _) = await phoneApp(tester);
    ui.openSheet(BreezeSheetType.eq);
    await tester.pumpAndSettle();
    final panel = key('glass-sheet-eq');
    final place = tester.getRect(panel);
    final middle = Offset(place.center.dx, place.top + place.height * 0.3);
    final position = tester
        .state<ScrollableState>(find.descendant(of: panel, matching: find.byType(Scrollable)).first)
        .position;
    Future<TestGesture> pull(double by) async {
      final finger = await tester.startGesture(middle);
      for (var i = 0; i < 10; i++) {
        await finger.moveBy(Offset(0, by / 10));
        await tester.pump(const Duration(milliseconds: 16));
      }
      return finger;
    }

    // A little: it follows, comes back up with the finger, and stays.
    var finger = await pull(80);
    expect(tester.getRect(panel).top - place.top, inInclusiveRange(40, 80));
    await finger.moveBy(const Offset(0, -50));
    await tester.pump(const Duration(milliseconds: 16));
    expect(tester.getRect(panel).top - place.top, lessThan(25));
    expect(position.pixels, 0);
    await tester.pump(const Duration(milliseconds: 300));
    await finger.up();
    await tester.pumpAndSettle();
    expect(ui.activeSheet, BreezeSheetType.eq);
    expect(tester.getRect(panel), place);

    // Its content scrolls as before, and a drag begun lower down only scrolls.
    expect(position.maxScrollExtent, greaterThan(60));
    position.jumpTo(60);
    finger = await pull(300);
    expect(position.pixels, 0);
    expect(tester.getRect(panel), place);
    await finger.up();
    await tester.pumpAndSettle();
    expect(ui.activeSheet, BreezeSheetType.eq);

    finger = await pull(260);
    await finger.up();
    await tester.pumpAndSettle();
    expect(ui.activeSheet, isNull);
    expect(panel, findsNothing);
  });

  testWidgets('the glass highlight is on the open page after going there and back', (tester) async {
    final (ui, _) = await phoneApp(tester);
    double lens() {
      final bar = find.byType(BreezeGlassTabs<BreezeRoute>).hitTestable();
      final mark = find.descendant(
        of: bar.first,
        matching: find.byWidgetPredicate((w) => w is ClipPath && w.clipper is GlassLensClip),
      );
      return (tester.widget<ClipPath>(mark.first).clipper! as GlassLensClip).lens.center.dx;
    }

    // Podcasts, then Radio, with both bars used before, too.
    final places = <BreezeRoute, double>{ui.route: lens()};
    for (final (mode, route) in [
      ('podcasts', BreezeRoute.podcasts),
      ('music', BreezeRoute.home),
      ('radio', BreezeRoute.radio),
      ('podcasts', BreezeRoute.podcasts),
      ('radio', BreezeRoute.radio),
      ('music', BreezeRoute.home),
      ('podcasts', BreezeRoute.podcasts),
    ]) {
      await tester.tap(key('mode-$mode').hitTestable());
      await tester.pumpAndSettle();
      expect(ui.route, route);
      expect(lens(), closeTo(places.putIfAbsent(route, lens), 1), reason: mode);
    }
    expect(places[BreezeRoute.podcasts], greaterThan(places[BreezeRoute.home]! + 40));
    expect(places[BreezeRoute.radio], greaterThan(places[BreezeRoute.podcasts]! + 40));
  });

  testWidgets('one tap opens a playlist from the Library', (tester) async {
    final (ui, _) = await phoneApp(tester);
    for (final name in ['First', 'x' * 140]) {
      ui.savePlaylistCopy(name, const []);
      // Their ids come from the clock.
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 3)));
    }
    expect(ui.library.playlists.map((p) => p.name.length), containsAll([5, 100]));
    ui.setRoute(BreezeRoute.library);
    ui.setLibrarySubView(LibrarySubView.playlists);
    await tester.pumpAndSettle();
    for (final p in ui.library.playlists.toList()) {
      await tester.tap(key('playlist-row-${p.id}'));
      await tester.pump();
      expect(key('library-songs-${p.name}'), findsOneWidget);
      await tester.pumpAndSettle();
      ui.handleBack();
      await tester.pumpAndSettle();
      expect(key('playlist-row-${p.id}'), findsOneWidget);
    }
    await tester.pump(const Duration(seconds: 10)); // The toast leaves.
  });

  testWidgets('the Library side of Search shows only what is saved', (tester) async {
    final (ui, _) = await phoneApp(tester);
    Track song(int i, String title) => Track.fromJson({
      'id': 'savedsong0$i', 'title': title, 'artist': 'Someone', 'kind': 'music',
    });
    ui.setRoute(BreezeRoute.search);
    await tester.pumpAndSettle();
    expect(find.byType(GenreCard), findsWidgets);
    ui.updateSearch(scope: Scope.library);
    await tester.pumpAndSettle();
    expect(find.byType(GenreCard), findsNothing);

    ui.savePlaylistCopy('Morning coffee', [song(1, 'Sunrise'), song(2, 'Kettle')]);
    final id = ui.library.playlists.firstWhere((p) => p.name == 'Morning coffee').id;
    await tester.pumpAndSettle();
    expect(key('search-playlist-$id'), findsOneWidget);
    expect(find.text('Sunrise'), findsWidgets);

    ui.updateSearch(query: 'kettle');
    await tester.pumpAndSettle();
    expect(key('search-playlist-$id'), findsNothing);
    expect(key('search-row-savedsong02'), findsOneWidget);
    expect(key('search-row-savedsong01'), findsNothing);

    ui.updateSearch(query: 'coffee');
    await tester.pumpAndSettle();
    await tester.tap(key('search-playlist-$id'));
    await tester.pumpAndSettle();
    expect(ui.openedPlaylist!.id, id);
    // Back to the same search, not to the Library.
    ui.handleBack();
    await tester.pumpAndSettle();
    expect(ui.route, BreezeRoute.search);
    expect(ui.searchState.query, 'coffee');
    expect(ui.searchState.scope, Scope.library);
    expect(key('search-playlist-$id'), findsOneWidget);
    await tester.pump(const Duration(seconds: 10)); // The toast leaves.
  });

  testWidgets('a genre page shows the picture of the card that was pressed', (tester) async {
    final (ui, _) = await phoneApp(tester);
    for (final (title, art) in [('Chill', 'chill'), ('Christmas', genreArt('Christmas')), ('Sleep', 'sleep')]) {
      ui.openEntity(CatalogEntity('genre-$title', title, kind: EntityKind.genre));
      await settle(tester);
      final header = find.descendant(of: find.byType(BreezeDetailScreen), matching: find.byType(GenreCard));
      expect(tester.widget<GenreCard>(header).art, art, reason: title);
      expect(art, isNotNull);
      ui.closeDetail();
      await settle(tester);
    }
  });

  testWidgets('moving a slider in the equalizer leaves the page behind it alone', (tester) async {
    final (ui, _) = await phoneApp(tester);
    ui.openSheet(BreezeSheetType.eq);
    await tester.pumpAndSettle();
    final built = <Type>{};
    debugOnRebuildDirtyWidget = (e, _) => built.add(e.widget.runtimeType);
    addTearDown(() => debugOnRebuildDirtyWidget = null);
    ui.setBassBoost(5);
    await tester.pump();
    debugOnRebuildDirtyWidget = null;
    expect(find.text('+5 dB'), findsWidgets);
    expect(built, isNot(contains(BreezeCompactShell)));
    expect(built, isNot(contains(BreezeHomeScreen)));
    // What changed meanwhile shows once the panel closes.
    ui.setRoute(BreezeRoute.library);
    ui.closeSheet();
    await tester.pumpAndSettle();
    expect(find.byType(BreezeLibraryScreen).hitTestable(), findsOneWidget);
  });

  testWidgets('the keyboard never covers the sign-in fields', (tester) async {
    final (ui, _) = await phoneApp(tester);
    ui.openSheet(BreezeSheetType.signIn);
    await settle(tester);
    final view = tester.view;
    final height = view.physicalSize.height / view.devicePixelRatio;
    const keyboard = 360.0;
    view.viewInsets = FakeViewPadding(bottom: keyboard * view.devicePixelRatio);
    addTearDown(view.resetViewInsets);
    for (final field in ['sign-in-email', 'sign-in-password']) {
      await tester.showKeyboard(key(field));
      await settle(tester);
      await settle(tester);
      expect(tester.getRect(key(field)).bottom, lessThanOrEqualTo(height - keyboard), reason: field);
      expect(tester.getRect(key(field)).top, greaterThan(0), reason: field);
    }
    ui.closeSheet();
    view.resetViewInsets();
    await settle(tester);
  });

  group('Option menus', () {
    testWidgets('settings open glass menus that pick, dismiss and close with Back', (tester) async {
      final (ui, _) = await phoneApp(tester);
      await openSettings(tester, 'settings-quality');
      expect(find.byType(ChoiceChip), findsNothing);
      await tester.ensureVisible(key('settings-quality'));
      await tester.pumpAndSettle();
      await tester.tap(key('settings-quality'));
      await tester.pumpAndSettle();
      final menu = tester.getRect(key('settings-quality-Low'));
      expect(menu.left, greaterThanOrEqualTo(12));
      expect(menu.right, lessThanOrEqualTo(400));
      await tester.tap(key('settings-quality-Ultra'));
      await tester.pumpAndSettle();
      expect(ui.quality, Quality.ultra);
      expect(key('settings-quality-Ultra'), findsNothing);
      expect(find.text('Ultra'), findsOneWidget);

      await tester.tap(key('settings-crossfade'));
      await tester.pumpAndSettle();
      await tester.tapAt(const Offset(5, 5));
      await tester.pumpAndSettle();
      expect(key('settings-crossfade-Off'), findsNothing);
      expect(ui.crossfadeSeconds, 0);

      await tester.tap(key('settings-crossfade'));
      await tester.pumpAndSettle();
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(key('settings-crossfade-Off'), findsNothing);
      expect(ui.route, BreezeRoute.settings);
      expect(tester.takeException(), isNull);
    });
  });

  testWidgets('the queue scrolls on behind the glass menu', (tester) async {
    final (ui, _) = await phoneApp(tester);
    for (var i = 0; i < 30; i++) {
      ui.addToQueue(Track.fromJson({'id': 'behind${'$i'.padLeft(5, '0')}', 'title': 'Behind $i', 'artist': 'Someone', 'source': 'youtube'}));
    }
    ui.setRoute(BreezeRoute.queue);
    await tester.pumpAndSettle();
    final list = find.descendant(
      of: find.byType(UnifiedQueueView),
      matching: find.byType(CustomScrollView),
    );
    final screen = tester.view.physicalSize / tester.view.devicePixelRatio;
    expect(tester.getRect(list).bottom, screen.height);
    // Its last song still comes clear of the menu.
    await tester.drag(list, const Offset(0, -6000));
    await tester.pumpAndSettle();
    expect(
      tester.getRect(find.text('Behind 29')).bottom,
      lessThan(tester.getRect(find.byType(BreezeGlassDock)).top),
    );
  });

  group('Song menu', () {
    testWidgets('holding a queued song opens the full menu where it was held', (tester) async {
      final (ui, _) = await phoneApp(tester);
      ui.addToQueue(Track.fromJson({'id': 'queued00001', 'title': 'Held song', 'artist': 'Someone', 'source': 'youtube'}));
      final song = ui.timeline.upcoming.last;
      ui.setRoute(BreezeRoute.queue);
      await tester.pumpAndSettle();
      final row = find.text(song.track.title).last;
      await tester.ensureVisible(row);
      await tester.pumpAndSettle();
      await tester.longPress(row);
      await tester.pumpAndSettle();
      final menu = tester.getRect(key('breeze-context-menu'));
      final screen = tester.view.physicalSize / tester.view.devicePixelRatio;
      expect(menu.left, greaterThanOrEqualTo(12));
      expect(menu.right, lessThanOrEqualTo(screen.width - 12));
      expect(menu.bottom, lessThanOrEqualTo(screen.height - 12));
      for (final id in ['play', 'play-next', 'add-queue', 'add-playlist', 'favorite', 'dislike', 'download', 'share', 'remove-queue']) {
        expect(key('ctx-$id'), findsOneWidget, reason: id);
      }
      await tester.tap(key('ctx-dislike'));
      await tester.pumpAndSettle();
      expect(ui.reactionFor(song.track.id), Reaction.dislike);
      expect(key('breeze-context-menu'), findsNothing);

      ui.openContextMenu(song.track, queueId: song.queueId);
      await tester.pumpAndSettle();
      await tester.tap(key('ctx-remove-queue'));
      await tester.pumpAndSettle();
      expect(ui.timeline.entries.any((e) => e.queueId == song.queueId), isFalse);

      ui.openContextMenu(song.track);
      await tester.pumpAndSettle();
      expect(key('ctx-remove-queue'), findsNothing);
      await tester.tapAt(const Offset(3, 3));
      await tester.pumpAndSettle();
      expect(ui.contextMenuTrack, isNull);
      expect(tester.takeException(), isNull);
    });
  });

  group('Glass menu', () {
    testWidgets('taps, drags across tabs, and a cancelled touch goes back', (tester) async {
      final (ui, _) = await phoneApp(tester);
      await tester.tap(key('mnav-library'));
      expect(ui.route, BreezeRoute.library);
      await tester.pumpAndSettle();

      final finger = await tester.startGesture(tester.getCenter(key('mnav-library')));
      await tester.pump(const Duration(milliseconds: 120));
      for (var i = 0; i < 10; i++) {
        await finger.moveBy(const Offset(18, 0));
        await tester.pump(const Duration(milliseconds: 16));
      }
      // Only letting go opens the page.
      expect(ui.route, BreezeRoute.library);
      await finger.moveTo(tester.getCenter(key('mnav-search')));
      await finger.up();
      await tester.pumpAndSettle();
      expect(ui.route, BreezeRoute.search);

      final lost = await tester.startGesture(tester.getCenter(key('mnav-home')));
      await tester.pump(const Duration(milliseconds: 100));
      await lost.cancel();
      await tester.pumpAndSettle();
      expect(ui.route, BreezeRoute.search);
      expect(tester.takeException(), isNull);
    });

    testWidgets('folds into circles and stretches back from Home', (tester) async {
      final (ui, _) = await phoneApp(tester);
      ui.setMobileNavCollapsed(true);
      await tester.pumpAndSettle();
      expect(key('collapsed-search-btn'), findsOneWidget);
      expect(tester.getSize(key('collapsed-home-btn')).width, lessThan(56));
      await tester.tap(key('collapsed-home-btn'));
      await tester.pumpAndSettle();
      expect(ui.mobileNavCollapsed, isFalse);
      expect(ui.route, BreezeRoute.home);
      expect(key('collapsed-home-btn'), findsNothing);
      ui.setMobileNavCollapsed(true);
      await tester.pumpAndSettle();
      await tester.tap(key('collapsed-search-btn'));
      await tester.pumpAndSettle();
      expect(ui.route, BreezeRoute.search);
    });

    testWidgets('works in every theme, glass and transparency', (tester) async {
      final (ui, _) = await phoneApp(tester);
      for (final theme in BreezeThemeMode.values) {
        for (final glass in GlassAppearance.values) {
          for (final clear in [0.0, 1.0]) {
            ui
              ..setThemeMode(theme)
              ..setGlassAppearance(glass)
              ..setGlassTransparency(clear);
            await tester.pump(const Duration(milliseconds: 20));
            expect(tester.takeException(), isNull);
          }
        }
      }
      expect(ui.settingsJson['glassTransparency'], 1.0);
      final next = _make().$2..applySettings({'glassTransparency': 0.25});
      expect(next.glassTransparency, 0.25);
      next.applySettings({'glassTransparency': 'broken'});
      expect(next.glassTransparency, 0.25);
    });
  });

  group('Openings', () {
    test('random never repeats, off plays nothing, a long break replays', () {
      final rng = Random(1);
      var last = '';
      final seen = <String>{};
      for (var i = 0; i < 60; i++) {
        final next = OpeningStyle.pick(OpeningStyle.random, last, rng)!;
        expect(next, isNot(last));
        seen.add(last = next);
      }
      expect(seen, OpeningStyle.animated.toSet());
      expect(OpeningStyle.pick(OpeningStyle.off, '', rng), isNull);
      final now = DateTime(2026, 12, 24, 12);
      expect(OpeningStyle.returning(null, now), isFalse);
      expect(OpeningStyle.returning(now.subtract(const Duration(minutes: 119)), now), isFalse);
      expect(OpeningStyle.returning(now.subtract(const Duration(hours: 2)), now), isTrue);
    });

    testWidgets('PC starts random; a saved choice wins', (tester) async {
      final ui = _make().$2;
      ui.applySettings({}, defaultOpening: OpeningStyle.random);
      expect(ui.openingAnimation, OpeningStyle.random);
      ui.applySettings({'openingAnimation': 'off'}, defaultOpening: OpeningStyle.random);
      ui.playOpening();
      expect(ui.opening, isNull);
    });

    for (final style in OpeningStyle.animated) {
      testWidgets('$style plays over the app and leaves by itself', (tester) async {
        final ui = _make().$2;
        ui.setOpeningAnimation(style);
        ui.playOpening();
        await tester.pumpWidget(BreezeApp(controller: ui, loadNetworkImage: false));
        expect(find.byType(BreezeOpening), findsOneWidget);
        for (var i = 0; i < 80; i++) {
          await tester.pump(const Duration(milliseconds: 50));
        }
        expect(find.byType(BreezeOpening), findsNothing);
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('a tap skips it, and reduced motion never shows it', (tester) async {
      final ui = _make().$2;
      ui.playOpening();
      await tester.pumpWidget(BreezeApp(controller: ui, loadNetworkImage: false));
      await tester.pump(const Duration(milliseconds: 100));
      await tester.tap(key('breeze-opening'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump();
      expect(ui.opening, isNull);
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
      ui.playOpening();
      await tester.pump();
      await tester.pump();
      expect(ui.opening, isNull);
    });
  });

  group('Beta updates', () {
    Json release(String tag, {bool prerelease = true}) => {
      'tag_name': tag,
      'prerelease': prerelease,
      'draft': false,
      'body': 'Notes',
      'assets': [
        for (final n in [
          'breeze-android-beta.apk',
          'breeze-android-beta.json',
          'Breeze-Android.apk',
          'breeze-android.json',
        ])
          {
            'name': n,
            'browser_download_url':
                'https://github.com/${AppUpdates.repository}/releases/download/$tag/$n',
          },
      ],
    };
    AppUpdates updates(List<Json> releases, {bool beta = true}) => AppUpdates(
      beta: beta,
      stub((o) {
        if (o.uri.host == 'api.github.com') return (200, releases);
        if (!beta) {
          final v = RegExp(r'/v([^/]+)/').firstMatch('${o.uri}')![1]!;
          return (
            200,
            <String, Object?>{
              'schema': 1,
              'tag': 'v$v',
              'packageName': 'app.melo.music.next',
              'versionName': v,
              'versionCode': v == '0.6.89' ? 99 : 701,
              'asset': {
                'name': 'Breeze-Android.apk',
                'size': 20,
                'sha256': 'b' * 64,
              },
            },
          );
        }
        final v = RegExp(r'android-beta-v([^/]+)/').firstMatch('${o.uri}')![1]!;
        return (
          200,
          <String, Object?>{
            'versionName': v,
            'versionCode': 700000 + int.parse(v.split('.').last),
            'size': 10,
            'sha256': 'a' * 64,
          },
        );
      }),
    );

    test('offers only newer prereleases of the beta', () async {
      final all = updates([
        release('v9.0.0'),
        release('android-beta-v0.7.0-beta.9', prerelease: false),
        release('android-beta-v0.7.0-beta.2'),
        release('android-beta-v0.7.0-beta.3'),
      ]);
      final found = (await all.check(700001))!;
      expect((found.version, found.code, found.bytes), ('0.7.0-beta.3', 700003, 10));
      expect(await all.check(700003), isNull);
      expect(await updates([release('v9.0.0')]).check(1), isNull);
    });

    test('Breeze itself takes only its full releases', () async {
      final all = updates([
        release('android-beta-v0.9.0-beta.3'),
        release('v0.9.0'),
        release('v0.7.1', prerelease: false),
        release('v0.6.89', prerelease: false),
        release('desktop-v0.9.0', prerelease: false),
      ], beta: false);
      final found = (await all.check(700))!;
      expect((found.version, found.code, found.bytes), ('0.7.1', 701, 20));
      expect(found.url, endsWith('/v0.7.1/Breeze-Android.apk'));
    });
  });

  group('Updates found by themselves', () {
    const newer = AppUpdate(version: '0.7.0-beta.2', url: 'u', sha256: 's');
    late _Phone phone;
    late Json? said;
    late DateTime clock;
    PhoneUpdates make() => PhoneUpdates(
      phone: phone,
      remembered: () => said,
      remember: (v) => said = v,
      now: () => clock,
    );
    setUp(() {
      phone = _Phone();
      said = {'automatic': false};
      clock = DateTime(2026, 12, 26);
    });

    test('looks when Breeze opens, but not at every return', () async {
      final updates = make();
      await updates.look();
      expect(updates.noticed, isFalse);
      phone.update = newer;
      await updates.look();
      expect(updates.found, isNull);
      clock = clock.add(PhoneUpdates.often);
      await updates.look();
      expect((updates.noticed, updates.version), (true, '0.7.0-beta.2'));
      updates.dispose();
    });

    test('without a connection the next return tries again', () async {
      phone.offline = true;
      final updates = make();
      await updates.look();
      expect(updates.noticed, isFalse);
      phone
        ..offline = false
        ..update = newer;
      await updates.look();
      expect(updates.noticed, isTrue);
      updates.dispose();
    });

    test('"Later" lasts a week, also after a restart, for that version', () async {
      phone.update = newer;
      final first = make();
      await first.look();
      first.later();
      expect(first.noticed, isFalse);
      first.dispose();
      final again = make();
      await again.look();
      expect(again.noticed, isFalse);
      clock = clock.add(const Duration(days: 7));
      expect(again.noticed, isTrue);
      again.later();
      phone.update = const AppUpdate(version: '0.7.0-beta.3', url: 'u', sha256: 's');
      clock = clock.add(PhoneUpdates.often);
      await again.look();
      expect(again.noticed, isTrue);
      again.dispose();
    });

    test('a download that cannot start says so', () async {
      phone
        ..update = newer
        ..broken = true;
      final updates = make();
      await updates.look();
      await updates.update();
      expect((updates.phase, updates.noticed), (UpdatePhase.failed, true));
      phone.broken = false;
      await updates.update();
      expect(phone.log, ['update 0.7.0-beta.2']);
      expect(updates.phase, UpdatePhase.idle);
      updates.dispose();
    });

    group('with automatic updates', () {
      const next = AppUpdate(version: '0.7.0-beta.3', url: 'u', sha256: 's');
      void at(UpdatePhase phase, [String version = '0.7.0-beta.2']) =>
          phone.updateStatus.value = UpdateStatus(phase, version, 0, true);
      setUp(() {
        said = null;
        phone.update = newer;
      });

      test('are on for Wi-Fi alone, and turning them on starts with what was found', () async {
        final first = make();
        expect((first.wifi, first.mobile), (true, false));
        first
          ..wifi = false
          ..dispose();
        final updates = make();
        await updates.look();
        expect((updates.wifi, updates.noticed), (false, true));
        expect(phone.log, isEmpty);
        updates
          ..later()
          ..wifi = true;
        expect((phone.log.single, phone.over), ('quiet update 0.7.0-beta.2', UpdateNetwork.wifi));
        at(UpdatePhase.ready);
        expect(updates.noticed, isTrue, reason: 'put off before, but news again');
        updates.dispose();
      });

      test('a waiting download follows the switches', () async {
        final updates = make();
        await updates.look();
        for (final (change, over) in [
          (() => updates.mobile = true, UpdateNetwork.any),
          (() => updates.wifi = false, UpdateNetwork.mobile),
          (() => updates.wifi = true, UpdateNetwork.any),
          (() => updates.mobile = false, UpdateNetwork.wifi),
        ]) {
          phone.log.clear();
          change();
          await pumpEventQueue();
          expect((phone.log.single, phone.over), ('quiet update 0.7.0-beta.2', over));
          expect(updates.noticed, isFalse);
        }
        // Both at once: the last one counts.
        updates
          ..mobile = true
          ..wifi = false;
        await pumpEventQueue();
        expect(phone.over, UpdateNetwork.mobile);
        // Finished, there is nothing to start again.
        at(UpdatePhase.ready);
        phone.log.clear();
        updates.wifi = true;
        await pumpEventQueue();
        expect(phone.log, isEmpty);
        updates.dispose();
      });

      test('without Wi-Fi for a day, Breeze asks after all', () async {
        final first = make();
        await first.look();
        expect(first.noticed, isFalse);
        first.dispose();
        clock = clock.add(PhoneUpdates.patience);
        final updates = make();
        expect(updates.noticed, isFalse, reason: 'not looked yet');
        await updates.look();
        expect((updates.noticed, updates.phase), (true, UpdatePhase.idle));
        expect(phone.log, ['quiet update 0.7.0-beta.2'], reason: 'still waits');
        updates.later();
        expect(updates.noticed, isFalse);
        await updates.update();
        expect((phone.log.last, phone.over), ('update 0.7.0-beta.2', UpdateNetwork.any));
        // A download that runs is not a waiting one.
        at(UpdatePhase.downloading);
        expect(updates.noticed, isFalse);
        updates.dispose();
      });

      test('nothing is said until it is ready', () async {
        final updates = make();
        final noticed = <bool>{};
        updates.addListener(() => noticed.add(updates.noticed));
        await updates.look();
        at(UpdatePhase.downloading);
        expect(noticed, {false});
        at(UpdatePhase.ready);
        expect((updates.noticed, updates.phase), (true, UpdatePhase.ready));
        updates.later();
        expect((updates.noticed, updates.automatic), (false, true));
        // Not fetched again while it waits.
        clock = clock.add(PhoneUpdates.often);
        await updates.look();
        expect(phone.log, ['quiet update 0.7.0-beta.2']);
        await updates.update();
        expect(phone.log.last, 'install');
        expect(updates.automatic, isTrue);
        updates.dispose();
      });

      test('a newer version takes the place of one never installed', () async {
        final updates = make();
        for (final phase in [UpdatePhase.waiting, UpdatePhase.ready]) {
          phone
            ..log.clear()
            ..update = next;
          at(phase);
          clock = clock.add(PhoneUpdates.often);
          await updates.look();
          expect(phone.log, ['quiet update 0.7.0-beta.3'], reason: '$phase');
        }
        updates.dispose();
      });

      test('cancelled or failed, that version is only offered', () async {
        final updates = make();
        await updates.look();
        await updates.cancel();
        expect((updates.phase, updates.noticed), (UpdatePhase.idle, true));
        clock = clock.add(PhoneUpdates.often);
        await updates.look();
        expect(phone.log, ['quiet update 0.7.0-beta.2', 'cancel']);
        phone.update = next;
        clock = clock.add(PhoneUpdates.often);
        await updates.look();
        expect(phone.log.last, 'quiet update 0.7.0-beta.3');
        updates.dispose();
      });

      test('one that cannot start is offered', () async {
        phone.broken = true;
        final updates = make();
        await updates.look();
        expect((updates.phase, updates.noticed), (UpdatePhase.idle, true));
        updates.dispose();
      });

      test('turning them off stops the download, but not one asked for', () async {
        final updates = make();
        await updates.look();
        updates.wifi = false;
        expect(phone.log.last, 'cancel');
        await Future<void>.value();
        expect((updates.automatic, updates.noticed), (false, true));
        updates.wifi = true;
        phone.updateStatus.value = const UpdateStatus(UpdatePhase.downloading, '0.7.0-beta.2');
        phone.log.clear();
        updates.wifi = false;
        expect(phone.log, isEmpty);
        expect(updates.noticed, isTrue);
        updates.dispose();
      });

      testWidgets('Settings has the switches, and can download without Wi-Fi', (tester) async {
        final (ui, app) = await phoneApp(tester);
        phone = app..update = newer;
        final updates = ui.phoneUpdates = make();
        await openSettings(tester, 'phone-updates-mobile');
        bool on(String name) => tester.widget<SwitchListTile>(key('phone-updates-$name')).value;
        expect((on('wifi'), on('mobile')), (true, false));
        await tester.tap(key('phone-updates-mobile'));
        await tester.pumpAndSettle();
        expect((on('wifi'), on('mobile')), (true, true));
        expect((phone.log.single, phone.over), ('quiet update 0.7.0-beta.2', UpdateNetwork.any));
        expect(find.text('Waiting for a connection…'), findsOneWidget);
        await tester.tap(key('phone-updates-mobile'));
        await tester.pumpAndSettle();
        expect((updates.mobile, phone.over), (false, UpdateNetwork.wifi));
        expect(find.text('Waiting for Wi-Fi'), findsOneWidget);
        expect(key('update-notice'), findsNothing);
        await tester.tap(key('phone-download-update'));
        await tester.pumpAndSettle();
        expect(phone.log.last, 'update 0.7.0-beta.2');
      });
    });

    testWidgets('the prompt downloads, installs and goes away', (tester) async {
      final (ui, app) = await phoneApp(tester);
      phone = app..update = newer;
      final updates = ui.phoneUpdates = make();
      ui.setRoute(BreezeRoute.library);
      await tester.pumpAndSettle();
      expect(key('update-notice'), findsNothing);
      await updates.look();
      await tester.pumpAndSettle();
      expect(find.text('Breeze Beta 0.7.0-beta.2 is available.'), findsOneWidget);
      await tester.tap(find.text('Update now'));
      await tester.pumpAndSettle();
      expect(phone.log, ['update 0.7.0-beta.2']);
      phone.updateStatus.value = const UpdateStatus(UpdatePhase.downloading, '0.7.0-beta.2', .42);
      await tester.pumpAndSettle();
      expect(find.text('Downloading update… 42%'), findsOneWidget);
      phone.updateStatus.value = const UpdateStatus(UpdatePhase.ready, '0.7.0-beta.2', 1);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Install update'));
      await tester.pumpAndSettle();
      expect(phone.log.last, 'install');
      await tester.tap(key('update-later'));
      await tester.pumpAndSettle();
      expect(key('update-notice'), findsNothing);
    });
  });

  test('reports lose links, tokens, emails and addresses', () {
    final out = redactReport(
      'GET https://a.example/v?sig=abc Bearer abc.def "accessToken":"xyz" '
      'password=hunter mail me@example.com from 10.0.0.12',
    );
    for (final secret in ['sig=', 'abc.def', 'xyz', 'hunter', 'me@', '10.0.0']) {
      expect(out, isNot(contains(secret)));
    }
    expect(trimReportLogs('a' * 20, 5), endsWith('aaaaa'));
    expect(trimReportLogs('a' * 20, 5).length, lessThan(40));
  });

  test('114 surahs, one per day, following the chosen reciter', () {
    expect(surahs, hasLength(114));
    expect(surahs.fold(0, (n, s) => n + s.verses), 6236);
    final today = dailyRecitation(DateTime(2026, 12, 24, 1), 'alafasy');
    expect(dailyRecitation(DateTime(2026, 12, 24, 23), 'alafasy'), today);
    expect(dailyRecitation(DateTime(2026, 12, 25), 'alafasy').surah, isNot(today.surah));
    expect(today.reciter.id, 'alafasy');
  });

  test('Play On controls, brings playback here and reconnects', () async {
    await HttpOverrides.runZoned(() async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final received = StreamController<Json>.broadcast();
      final sockets = <WebSocket>[];
      final connected = StreamController<WebSocket>.broadcast();
      server.listen((r) async {
        final s = await WebSocketTransformer.upgrade(r);
        sockets.add(s);
        s.listen((m) => received.add(decodeObject(m as String)));
        connected.add(s);
      });
      final (container, ui) = _make();
      final relay = PlayOnRelay(
        _Relay(Uri.parse('ws://127.0.0.1:${server.port}')),
        container,
        ui,
      );
      addTearDown(() async {
        await relay.close();
        await server.close(force: true);
        container.dispose();
      });
      Future<Json> next(String type) => received.stream
          .firstWhere((m) => m['type'] == type)
          .timeout(const Duration(seconds: 5));

      final first = connected.stream.first;
      await relay.connect();
      await first;
      final command = next('command');
      relay.control('tv', 'volume', {'value': 0.4});
      final sent = await command;
      expect(sent['command'], 'volume');
      expect('$sent', contains('tv'));

      // Lost connection: it comes back on its own.
      final again = connected.stream.first;
      await sockets.first.close();
      await again.timeout(const Duration(seconds: 6));
      expect(sockets, hasLength(2));
      ui.setVolume(1);
      sockets.last.add('{"type":"command","command":"volume","payload":{"value":0.25}}');
      for (var i = 0; i < 100 && ui.volume != 0.25; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      expect(ui.volume, 0.25);
    }, createHttpClient: (c) => _RealHttp().createHttpClient(c));
  });
}

/// The test binding blocks HTTP; local servers in these tests need it back.
class _RealHttp extends HttpOverrides {}
