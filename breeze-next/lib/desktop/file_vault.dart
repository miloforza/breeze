import 'dart:convert';
import 'dart:io';
import '../src/platform.dart';

/// Cloud session storage in a user-only (0600) JSON file under the app
/// support directory. An OS keyring (libsecret / Windows Credential Manager)
/// can replace this once a native dependency is approved.
class FileVault implements SecureStorage {
  final File file;
  Map<String, String>? _cache;
  FileVault(this.file);

  Future<Map<String, String>> _load() async {
    if (_cache != null) return _cache!;
    try {
      final raw = jsonDecode(await file.readAsString());
      _cache = {
        for (final e in (raw as Map).entries)
          if (e.value is String) '${e.key}': e.value as String,
      };
    } catch (_) {
      _cache = {};
    }
    return _cache!;
  }

  Future<Map<String, String>> all() async => {...await _load()};

  @override
  Future<String?> read(String key) async => (await _load())[key];

  @override
  Future<void> write(String key, String? value) async {
    final data = await _load();
    if (value == null && !data.containsKey(key)) return;
    if (value == null) {
      data.remove(key);
    } else {
      data[key] = value;
    }
    await file.parent.create(recursive: true);
    final tmp = File('${file.path}.tmp');
    await tmp.writeAsString(jsonEncode(data), flush: true);
    if (!Platform.isWindows) {
      await Process.run('chmod', ['600', tmp.path]);
    }
    await tmp.rename(file.path);
  }
}
