import 'package:dio/dio.dart';
import '../src/json.dart';
import '../ui/state/phone_actions.dart';

/// Finds newer betas; Android downloads them in the background. It reads only prereleases tagged
/// `android-beta-v*`, so it can never offer the live app's stable builds.
class BetaUpdates {
  static const repository = 'miloforza/breeze';
  static const apk = 'breeze-android-beta.apk';
  static const metadata = 'breeze-android-beta.json';
  static final _tag = RegExp(r'^android-beta-v(\d+\.\d+\.\d+-beta\.\d+)$');

  final Dio http;
  const BetaUpdates(this.http);

  static String _asset(String tag, String name) =>
      'https://github.com/$repository/releases/download/$tag/$name';

  Future<BetaUpdate?> check(int installedCode) async {
    final response = await http.get<Object>(
      'https://api.github.com/repos/$repository/releases',
      queryParameters: {'per_page': 50},
      options: Options(headers: {'Accept': 'application/vnd.github+json'}),
    );
    BetaUpdate? newest;
    var newestCode = installedCode;
    for (final release in rows(response.data)) {
      final tag = '${release['tag_name']}';
      final version = _tag.firstMatch(tag)?.group(1);
      if (version == null ||
          release['prerelease'] != true ||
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
      final code = info['versionCode'], size = info['size'];
      final hash = '${info['sha256']}';
      if (code is! int ||
          size is! int ||
          info['versionName'] != version ||
          !RegExp(r'^[a-f0-9]{64}$').hasMatch(hash) ||
          code <= newestCode) {
        continue;
      }
      newestCode = code;
      newest = BetaUpdate(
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
