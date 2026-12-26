import 'package:dio/dio.dart';
import '../src/json.dart';
import '../ui/state/phone_actions.dart';

/// Finds newer versions of the same app; Android downloads them in the
/// background. The beta reads only prereleases tagged `android-beta-v*`, and
/// Breeze only full releases tagged `v*`, so neither is ever offered the other.
class AppUpdates {
  static const repository = 'miloforza/breeze';
  static final _betaTag = RegExp(r'^android-beta-v(\d+\.\d+\.\d+-beta\.\d+)$');
  static final _stableTag = RegExp(r'^v(\d+\.\d+\.\d+)$');

  final Dio http;
  final bool beta;
  const AppUpdates(this.http, {required this.beta});

  String get apk => beta ? 'breeze-android-beta.apk' : 'Breeze-Android.apk';
  String get metadata =>
      beta ? 'breeze-android-beta.json' : 'breeze-android.json';

  static String _asset(String tag, String name) =>
      'https://github.com/$repository/releases/download/$tag/$name';

  Future<AppUpdate?> check(int installedCode) async {
    final response = await http.get<Object>(
      'https://api.github.com/repos/$repository/releases',
      queryParameters: {'per_page': 50},
      options: Options(headers: {'Accept': 'application/vnd.github+json'}),
    );
    AppUpdate? newest;
    var newestCode = installedCode;
    for (final release in rows(response.data)) {
      final tag = '${release['tag_name']}';
      final version = (beta ? _betaTag : _stableTag).firstMatch(tag)?.group(1);
      if (version == null ||
          release['prerelease'] != beta ||
          release['draft'] == true) {
        continue;
      }
      final assets = rows(release['assets']);
      bool has(String name) => assets.any(
        (a) =>
            a['name'] == name && a['browser_download_url'] == _asset(tag, name),
      );
      if (!has(apk) || !has(metadata)) continue;
      final details = await http.get<Object>(
        _asset(tag, metadata),
        options: Options(responseType: ResponseType.json),
      );
      final info = details.data is String
          ? decodeObject(details.data as String)
          : object(details.data);
      // Breeze 0.6 still reads this file too, so its own form stays.
      final file = beta ? info : object(info['asset']);
      final code = info['versionCode'], size = file['size'];
      final hash = '${file['sha256']}';
      if (code is! int ||
          size is! int ||
          info['versionName'] != version ||
          !beta && info['packageName'] != 'app.melo.music.next' ||
          !RegExp(r'^[a-f0-9]{64}$').hasMatch(hash)) {
        continue;
      }
      // GitHub lists the newest first and codes only grow, so the rest is
      // older still: nothing more to ask for.
      if (code <= installedCode) break;
      if (code <= newestCode) continue;
      newestCode = code;
      newest = AppUpdate(
        version: version,
        code: code,
        url: _asset(tag, apk),
        sha256: hash,
        bytes: size,
        notes: '${release['body'] ?? ''}'.trim(),
      );
    }
    return newest;
  }
}
