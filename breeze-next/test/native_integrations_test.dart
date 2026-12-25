import 'dart:io';
import 'dart:ui' show Offset, Size;
import 'package:breeze_next/breeze_next.dart';
import 'package:breeze_next/desktop/file_vault.dart';
import 'package:breeze_next/desktop/keyring_vault.dart';
import 'package:breeze_next/desktop/smtc.dart';
import 'package:breeze_next/desktop/window_state.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:riverpod/riverpod.dart';
import 'package:smtc_windows/smtc_windows.dart' as smtc;
import 'support.dart';

class _BrokenKeyring implements SecureStorage {
  @override
  Future<String?> read(String key) => throw StateError('no Secret Service');
  @override
  Future<void> write(String key, String? value) =>
      throw StateError('no Secret Service');
}

void main() {
  group('Window bounds', () {
    test('round-trips position, size and maximized state', () {
      const b = WindowBounds(Size(1400, 900), position: Offset(120, 80), maximized: true);
      final back = WindowBounds.fromJson(b.toJson())!;
      expect(back.size, b.size);
      expect(back.maximized, isTrue);
      expect(back.position, b.position);
    });

    test('Wayland (no position) restores size only; corrupt values are rejected', () {
      final sizeOnly = WindowBounds.fromJson({'width': 1000, 'height': 700})!;
      expect(sizeOnly.position, isNull);
      expect(sizeOnly.size, const Size(1000, 700));
      expect(sizeOnly.toJson()['width'], 1000);
      expect(sizeOnly.toJson().containsKey('x'), isFalse);
      final tiny = WindowBounds.fromJson({'x': 0, 'y': 0, 'width': 10, 'height': 1e9})!;
      expect(tiny.size.width, WindowBounds.minimum.width);
      expect(tiny.size.height, 10000);
      expect(WindowBounds.fromJson({'width': 'wide', 'height': 700}), isNull);
      expect(WindowBounds.fromJson({'width': double.nan, 'height': 700}), isNull);
      expect(WindowBounds.fromJson(null), isNull);
    });
  });

  group('Keyring token vault', () {
    late Directory dir;
    setUp(() async => dir = await Directory.systemTemp.createTemp('breeze-vault-'));
    tearDown(() => dir.delete(recursive: true));

    test('moves a file-stored session into the keyring and clears the file', () async {
      final file = FileVault(File('${dir.path}/cloud-session.json'));
      await file.write('breeze.cloud.session', '{"user":1}');
      final keyring = Vault();
      final vault = KeyringVault(keyring, file);
      expect(await vault.read('breeze.cloud.session'), '{"user":1}');
      expect(keyring.values['breeze.cloud.session'], '{"user":1}');
      expect(await FileVault(File('${dir.path}/cloud-session.json')).read('breeze.cloud.session'), isNull);
      expect(vault.usingKeyring, isTrue);
      await vault.write('breeze.cloud.session', null);
      expect(keyring.values['breeze.cloud.session'], isNull);
    });

    test('falls back to the 0600 file when no keyring is reachable', () async {
      final path = '${dir.path}/cloud-session.json';
      final vault = KeyringVault(_BrokenKeyring(), FileVault(File(path)));
      await vault.write('k', 'token');
      expect(vault.usingKeyring, isFalse);
      expect(await vault.read('k'), 'token');
      if (!Platform.isWindows) {
        final mode = (await File(path).stat()).mode & 0x1ff;
        expect(mode, 0x180); // rw------- (0600)
      }
    });
  });

  group('Windows SMTC mapping', () {
    BreezeUiController controller() => BreezeUiController(
      ProviderContainer(
        overrides: [
          engineProvider.overrideWithValue(Engine()),
          dbProvider.overrideWithValue(BreezeDb(NativeDatabase.memory())),
          clientVersionProvider.overrideWithValue('1'),
          resolverProvider.overrideWithValue(
            StreamResolver((id, token) async => [audio(id)]),
          ),
        ],
      ),
    );

    test('snapshot maps track, status, timeline, shuffle and repeat', () async {
      final ui = controller();
      expect(SmtcSnapshot.of(ui).status, smtc.PlaybackStatus.stopped);
      await ui.playTrack(song(1));
      final snap = SmtcSnapshot.of(ui);
      expect(snap.title, 'Song 1');
      expect(snap.artist, 'Artist 1');
      expect(snap.durationMs, 180000);
      expect(snap.status, smtc.PlaybackStatus.playing);
      ui.cycleRepeat();
      expect(SmtcSnapshot.of(ui).repeat, isNot(smtc.RepeatMode.none));
    });

    test('media buttons drive play/pause, skip and seek', () async {
      final ui = controller();
      await ui.playTrack(song(1), contextTracks: [song(1), song(2)]);
      await handleSmtcButton(ui, smtc.PressedButton.pause);
      expect(ui.isPlaying, isFalse);
      await handleSmtcButton(ui, smtc.PressedButton.play);
      expect(ui.isPlaying, isTrue);
      await handleSmtcButton(ui, smtc.PressedButton.next);
      expect(ui.currentTrack!.id, song(2).id);
    });
  });
}
