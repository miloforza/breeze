import 'dart:convert';
import 'package:dio/dio.dart';
import 'json.dart';
import 'platform.dart';
import 'wire.dart';

class CloudError implements Exception {
  final int status;
  final String message;
  const CloudError(this.status, this.message);
  @override
  String toString() => 'Breeze Cloud ($status) $message';
}

class Cloud {
  final Dio http;
  final SecureStorage vault;
  final Uri base;
  final String deviceId, deviceName, platform, version;
  Cloud(
    this.http,
    this.vault,
    String endpoint, {
    required this.deviceId,
    required this.deviceName,
    required this.platform,
    this.version = '',
  }) : base = cloudBase(endpoint);
  String get _key => 'breeze.$base.session';
  Json get _device => {'deviceName': deviceName, 'platform': platform};
  Future<Json> _session() async => decodeObject(await vault.read(_key) ?? '{}');
  Future<Json?> user() async => (await _session())['user'] as Json?;
  Future<void> _save(Json data) async {
    if (data['user'] is! Json ||
        data['accessToken'] is! String ||
        data['refreshToken'] is! String)
      throw const FormatException('Invalid session');
    await vault.write(
      _key,
      jsonEncode({
        for (final k in ['user', 'accessToken', 'refreshToken']) k: data[k],
      }),
    );
  }

  Future<Json> _request(
    String method,
    String path, {
    Json? body,
    String? bearer,
    Set<int> accept = const {},
  }) async {
    final res = await http.requestUri<Object?>(
      base.resolve('/v1/$path'),
      data: body,
      options: Options(
        method: method,
        followRedirects: false,
        headers: {
          if (bearer != null) ...{
            'Authorization': 'Bearer $bearer',
            if (version.isNotEmpty) 'X-Breeze-App': '$platform/$version',
          },
        },
        validateStatus: (_) => true,
      ),
    );
    final status = res.statusCode ?? 0, data = object(res.data);
    if (status == 429 && path == 'auth/me' && data['cooldown'] != true)
      throw const CloudError(429, 'Rate limited');
    if (status == 409 && path == 'sync/library' && data['conflict'] != true)
      throw const CloudError(409, 'Invalid conflict response');
    if ((status < 200 || status >= 300) && !accept.contains(status))
      throw CloudError(status, (data['error'] ?? 'Request failed').toString());
    return data;
  }

  Future<Json> _authenticate(String action, Json body) async {
    final data = await _request(
      'POST',
      'auth/$action',
      body: body,
      accept: action == 'device/poll' ? {410} : {},
    );
    if (action != 'device/poll' || data['status'] == 'approved')
      await _save(data);
    return {...data}
      ..remove('accessToken')
      ..remove('refreshToken');
  }

  Future<Json> login(String email, String password) => _authenticate('login', {
    'email': email,
    'password': password,
    ..._device,
  });
  Future<Json> register(
    String email,
    String password,
    String displayName, {
    String inviteCode = '',
  }) => _authenticate('register', {
    'email': email,
    'password': password,
    'displayName': displayName,
    'inviteCode': inviteCode,
    ..._device,
  });
  Future<Json> resetPassword(String email, String code, String password) =>
      _authenticate('reset-password', {
        'email': email,
        'code': code,
        'newPassword': password,
        ..._device,
      });
  Future<void> logout() async {
    final session = await _session();
    // Kept until the server knows: signed out without a connection, this
    // device would stay on the account's list.
    if (session['refreshToken'] case final String token) {
      await vault.write(
        '$_key.leaving',
        jsonEncode([...await _leaving(), token]),
      );
    }
    await vault.write(_key, null);
    await vault.write('$_key.pkce', null);
    await finishLogout();
  }

  Future<List<String>> _leaving() async => [
    for (final t
        in jsonDecode(await vault.read('$_key.leaving') ?? '[]') as List)
      if (t is String) t,
  ];

  Future<void>? _finishing;

  /// Tells the server of sign-outs it has not heard of yet. Never throws; what
  /// does not arrive is told the next time.
  Future<void> finishLogout() => _finishing ??= _finishLogout()
      .catchError((Object _) {})
      .whenComplete(() => _finishing = null);

  Future<void> _finishLogout() async {
    while (true) {
      // Read again each time: another sign-out may join while one is sent.
      final token = (await _leaving()).firstOrNull;
      if (token == null) return;
      try {
        await _request('POST', 'auth/logout', body: {'refreshToken': token});
      } on CloudError catch (e) {
        if (e.status == 429 || e.status >= 500) return;
      }
      final left = [...await _leaving()]..remove(token);
      await vault.write(
        '$_key.leaving',
        left.isEmpty ? null : jsonEncode(left),
      );
    }
  }

  /// The server ended this sign-in: another device did, or it ran out.
  void Function()? onSignedOut;

  Future<String>? _refreshing;
  Future<String> _renew(Json old) async {
    final current = await _session();
    if (current.isEmpty || current['user']['id'] != old['user']['id'])
      throw const CloudError(401, 'Session changed');
    if (current['accessToken'] != old['accessToken'])
      return current['accessToken'] as String;
    final refresh = old['refreshToken'];
    try {
      final next = await _request(
        'POST',
        'auth/refresh',
        body: {'refreshToken': refresh},
      );
      if ((await _session())['refreshToken'] != refresh)
        throw const CloudError(401, 'Session changed');
      await _save(next);
      return next['accessToken'] as String;
    } on CloudError catch (e) {
      if (e.status == 401 && (await _session())['refreshToken'] == refresh) {
        await vault.write(_key, null);
        onSignedOut?.call();
      }
      rethrow;
    }
  }

  Future<Json> _auth(
    String method,
    String path, {
    Json? body,
    Set<int> accept = const {},
  }) async {
    final session = await _session();
    if (session.isEmpty) throw const CloudError(401, 'Sign in required');
    Future<Json> send(String access) =>
        _request(method, path, body: body, bearer: access, accept: accept);
    try {
      return await send(session['accessToken'] as String);
    } on CloudError catch (e) {
      if (e.status != 401) rethrow;
      final access = await (_refreshing ??= _renew(
        session,
      ).whenComplete(() => _refreshing = null));
      if ((await _session())['user']?['id'] != session['user']['id'])
        throw const CloudError(401, 'Session changed');
      return send(access);
    }
  }

  Future<Json> changePassword(
    String current,
    String next, {
    bool keepDevices = false,
  }) => _auth(
    'POST',
    'auth/change-password',
    body: {
      'currentPassword': current,
      'newPassword': next,
      if (keepDevices) 'keepDevices': true,
    },
  );
  Future<Json> backupStatus() => _auth('GET', 'auth/backup-codes');
  Future<Json> regenerate(String password) => _auth(
    'POST',
    'auth/backup-codes',
    body: {'currentPassword': password},
  );

  /// Whether the password is right, and whether [code] is of the newest set.
  Future<Json> viewCodes(String password, String? code) => _auth(
    'POST',
    'auth/backup-codes/view',
    body: {'currentPassword': password, 'backupCode': ?code},
  );
  Future<Json> _updateProfile(Future<Json> response) async {
    final result = await response;
    if (result['user'] is Json) {
      final session = await _session();
      if (session.isNotEmpty && session['user']['id'] == result['user']['id'])
        await _save({...session, 'user': result['user']});
    }
    return result;
  }

  Future<Json> username(String id, String name) => _updateProfile(
    _auth(
      'PUT',
      'auth/me',
      body: {'userId': id, 'displayName': name},
      accept: {429},
    ),
  );
  /// The account as the server has it now.
  Future<Json> me() => _updateProfile(_auth('GET', 'auth/me'));
  Future<Json> setAvatar(List<int> image) => _updateProfile(
    _auth('PUT', 'auth/avatar', body: {'image': base64Encode(image)}),
  );
  Future<Json> removeAvatar() =>
      _updateProfile(_auth('DELETE', 'auth/avatar'));

  /// Whether [url] is a picture kept by this server, and not Google's.
  bool keepsAvatar(String url) =>
      url.startsWith('${base.resolve('/v1/avatars/')}');

  Future<List<int>> avatar(String url) async {
    if (!keepsAvatar(url)) throw const FormatException('Not a Breeze picture');
    final res = await http.getUri<List<int>>(
      Uri.parse(url),
      options: Options(responseType: ResponseType.bytes, followRedirects: false),
    );
    final bytes = res.data ?? const [];
    if (bytes.isEmpty || bytes.length > 2 << 20) {
      throw const FormatException('Not a small picture');
    }
    return bytes;
  }

  Future<Json> startDevice() =>
      _request('POST', 'auth/device/start', body: {'deviceName': deviceName});
  Future<Json> pollDevice(String code) =>
      _authenticate('device/poll', {'deviceCode': code});
  Future<Json> approveDevice(String code) =>
      _auth('POST', 'auth/device/approve', body: {'userCode': code});
  Future<Json> devices() => _auth('GET', 'devices');
  String _id(String id) {
    if (id.trim().isEmpty || ['.', '..'].contains(id.trim()))
      throw ArgumentError('Invalid device');
    return Uri.encodeComponent(id.trim());
  }

  Future<Json> renameDevice(String id, String name) =>
      _auth('PATCH', 'devices/${_id(id)}', body: {'deviceName': name});
  Future<Json> removeDevice(String id) => _auth('DELETE', 'devices/${_id(id)}');
  /// What the server calls this device in Play On: by its sign-in, not by
  /// [deviceId]. Known once a [ticket] was issued.
  String relayId = '';

  Future<Uri> ticket() async {
    final res = await _auth('POST', 'devices/ticket', body: {});
    final url = Uri.parse(res['wsUrl'] as String);
    if (!['ws', 'wss'].contains(url.scheme) || url.host.isEmpty)
      throw const FormatException('Invalid relay ticket');
    relayId = '${res['deviceId'] ?? ''}';
    return url;
  }

  Future<SocketSession> playOn() async => SocketSession.connect(await ticket());
  Future<Json> pull() => _updateProfile(_auth('GET', 'sync/library'));
  Future<Json> push(int revision, Json document) => _auth(
    'PUT',
    'sync/library',
    body: {
      'baseRevision': revision,
      'deviceId': deviceId,
      'deviceName': deviceName,
      'document': document,
    },
    accept: {409},
  );
  /// "Report a problem"; linked to the account only when signed in.
  Future<Json> sendReport(Json report) async => _request(
    'POST',
    'reports',
    body: report,
    bearer: (await _session())['accessToken'] as String?,
  );
  Future<Json> createRoom({
    String mode = 'synced',
    bool guestsCanControl = true,
    bool fresh = false,
  }) async {
    Future<Json> ask(Json more) => _request(
      'POST',
      'together/rooms',
      body: {'mode': mode, 'guestsCanControl': guestsCanControl, ...more},
    );
    if (!fresh) return ask(const {});
    try {
      return await ask(const {'fresh': true});
    } on CloudError catch (e) {
      // A server that does not know the word still opens the room.
      if (e.status != 400 && e.status != 422) rethrow;
      return ask(const {});
    }
  }

  Future<Json> inspectRoom(String code) =>
      _request('GET', 'together/rooms/${roomCode(code)}');
  Future<SocketSession> together(
    String code,
    String name, {
    bool host = false,
    String? memberId,
  }) => SocketSession.connect(
    roomUri(
      base.toString(),
      code,
      memberId: memberId ?? deviceId,
      name: name,
      platform: platform,
      host: host,
    ),
  );
}
