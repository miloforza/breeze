// Runs inside the real Linux app (plugins loaded):
//   flutter test integration_test/native_linux_test.dart -d linux
import 'dart:io';
import 'dart:ui' show Size;
import 'package:breeze_next/desktop/file_vault.dart';
import 'package:breeze_next/desktop/keyring_vault.dart';
import 'package:breeze_next/desktop/window_state.dart';
import 'package:breeze_next/src/json.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:window_manager/window_manager.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('OS keyring stores, migrates and deletes a throwaway token', (
    tester,
  ) async {
    final key = 'breeze.integration-test.$pid';
    const keyring = SystemKeyring();
    addTearDown(() => keyring.write(key, null));
    final dir = await Directory.systemTemp.createTemp('breeze-keyring-');
    addTearDown(() => dir.delete(recursive: true));
    final file = File('${dir.path}/cloud-session.json');
    await FileVault(file).write(key, 'not-a-real-token');

    final vault = KeyringVault(keyring, FileVault(file));
    expect(await vault.read(key), 'not-a-real-token');
    expect(vault.usingKeyring, isTrue);
    expect(await keyring.read(key), 'not-a-real-token');
    expect(await file.readAsString(), isNot(contains('not-a-real-token')));
    await vault.write(key, null);
    expect(await keyring.read(key), isNull);
  });

  testWidgets('window listener saves a resize', (tester) async {
    await tester.pumpWidget(const SizedBox());
    final window = WindowPersistence.current()!;
    final saved = <Json>[];
    final p = WindowPersistence(window, (j) async => saved.add(j))
      ..restore(null)
      ..start();
    await Future<void>.delayed(const Duration(seconds: 1));
    saved.clear();
    window.setSize(const Size(1010, 710).toNative(), false);
    await Future<void>.delayed(const Duration(seconds: 2));
    // ignore: avoid_print
    print('LIVE window events saved: $saved');
    expect(saved, isNotEmpty);
    expect(saved.last['width'], 1010);
    expect(saved.last['height'], 710);
    await p.stop();
  });
}
