import 'dart:io';
import 'package:dbus/dbus.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import '../src/account.dart' show cloudSessionKey;
import '../src/platform.dart';

/// The OS keyring: Secret Service (KWallet / GNOME Keyring) on Linux,
/// Credential Manager on Windows.
class SystemKeyring implements SecureStorage {
  final FlutterSecureStorage _storage;
  const SystemKeyring([this._storage = const FlutterSecureStorage()]);

  /// libsecret freezes or kills the whole app when no password store is
  /// running, so ask the session bus first.
  static final Future<bool> _reachable = () async {
    if (!Platform.isLinux) return true;
    final bus = DBusClient.session();
    try {
      const name = 'org.freedesktop.secrets';
      return await Future(
        () async =>
            await bus.nameHasOwner(name) ||
            (await bus.listActivatableNames()).contains(name),
      ).timeout(const Duration(seconds: 3));
    } catch (_) {
      return false;
    } finally {
      await bus.close();
    }
  }();

  Future<void> _check() async {
    if (!await _reachable) throw StateError('No password store');
  }

  Future<Map<String, String>> all() async {
    await _check();
    return _storage.readAll();
  }

  @override
  Future<String?> read(String key) async {
    await _check();
    return _storage.read(key: key);
  }

  @override
  Future<void> write(String key, String? value) async {
    await _check();
    await (value == null
        ? _storage.delete(key: key)
        : _storage.write(key: key, value: value));
  }
}

/// The test builds before 0.8.0 filed the sign-in under the server's address.
/// Moves it to where it now stays.
Future<void> moveOldSession(
  SecureStorage vault,
  List<Future<Map<String, String>> Function()> stores,
) async {
  try {
    if (await vault.read(cloudSessionKey) != null) return;
    final old = RegExp(r'^breeze\.https://\S+\.session$');
    for (final all in stores) {
      final Map<String, String> found;
      try {
        found = await all();
      } catch (_) {
        continue;
      }
      for (final MapEntry(:key, :value) in found.entries) {
        if (!old.hasMatch(key)) continue;
        await vault.write(cloudSessionKey, value);
        return await vault.write(key, null);
      }
    }
  } catch (_) {
    // They can sign in again; the music must not wait for that.
  }
}

/// Keeps Cloud session tokens in the OS keyring. Tokens left in the
/// user-only file vault (from earlier builds, or written while no keyring
/// was reachable) move into the keyring on first read and are cleared from
/// the file. With no keyring (e.g. no Secret Service running) it falls back
/// to that file so sign-in keeps working.
class KeyringVault implements SecureStorage {
  final SecureStorage keyring;
  final SecureStorage fallback;
  bool? _available;

  KeyringVault(this.keyring, this.fallback);

  /// Whether the last check reached the OS keyring.
  bool? get usingKeyring => _available;

  Future<bool> _keyring() async {
    if (_available != null) return _available!;
    try {
      await keyring.read('breeze.probe');
      _available = true;
    } catch (_) {
      _available = false;
    }
    return _available!;
  }

  @override
  Future<String?> read(String key) async {
    if (!await _keyring()) return fallback.read(key);
    final String? stored;
    try {
      stored = await keyring.read(key);
    } catch (_) {
      _available = false;
      return fallback.read(key);
    }
    if (stored != null) return stored;
    final legacy = await fallback.read(key);
    if (legacy != null) {
      try {
        await keyring.write(key, legacy);
        await fallback.write(key, null);
      } catch (_) {
        // Keyring refused the write: keep the file copy.
      }
    }
    return legacy;
  }

  @override
  Future<void> write(String key, String? value) async {
    if (await _keyring()) {
      try {
        await keyring.write(key, value);
        await fallback.write(key, null);
        return;
      } catch (_) {
        _available = false;
      }
    }
    await fallback.write(key, value);
  }
}
