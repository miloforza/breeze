import 'dart:convert';
import 'dart:io';
import 'package:breeze_next/breeze_next.dart';
import 'package:breeze_next/desktop/file_vault.dart';
import 'package:breeze_next/desktop/keyring_vault.dart';
import 'package:cryptography/cryptography.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'support.dart';

const _first = 'https://first.example', _second = 'https://second.example';
const _picture = '/v1/avatars/0123456789abcdef0123456789abcdef';

void main() {
  late SimpleKeyPair ours;
  late String key;
  setUpAll(() async {
    ours = await Ed25519().newKeyPair();
    key = base64Encode((await ours.extractPublicKey()).bytes);
  });

  Future<Json> signed(Object server, int number, {SimpleKeyPair? by}) async {
    final notice = utf8.encode(jsonEncode({'server': server, 'number': number}));
    final signature = await Ed25519().sign(notice, keyPair: by ?? ours);
    return {
      'notice': base64Encode(notice),
      'signature': base64Encode(signature.bytes),
    };
  }

  /// The first server is gone; the second answers. Both notice places say what
  /// they are given, or are missing.
  Future<(Cloud, List<Uri>)> cloud(
    Vault vault, {
    Json? one,
    Json? two,
    (int, Object)? first,
    String service = 'breeze-cloud',
  }) async {
    final asked = <Uri>[];
    final dio = stub((o) {
      asked.add(o.uri);
      switch (o.uri.host) {
        case 'one.example' || 'two.example':
          final said = o.uri.host == 'one.example' ? one : two;
          return said == null ? (404, 'Not here') : (200, said);
        case 'first.example':
          return first ??
              (throw DioException.connectionError(
                requestOptions: o,
                reason: 'gone',
              ));
      }
      return switch (o.uri.path) {
        '/v1/health' => (200, {'service': service}),
        '/v1/auth/login' || '/v1/auth/me' => (
          200,
          {
            'user': {'id': 'u', 'avatarUrl': '$_first$_picture'},
            'accessToken': 'a',
            'refreshToken': 'r',
          },
        ),
        _ => (200, {'exists': true}),
      };
    });
    return (
      Cloud(
        dio,
        vault,
        _first,
        deviceId: 'd',
        deviceName: 'PC',
        platform: 'linux',
        notices: const ['https://one.example/s.json', 'https://two.example/s.json'],
        noticeKey: key,
      ),
      asked,
    );
  }

  test('follows a signed move, keeps the sign-in and remembers it', () async {
    final vault = Vault();
    await vault.write(
      cloudSessionKey,
      jsonEncode({'user': {'id': 'u'}, 'accessToken': 'a', 'refreshToken': 'r'}),
    );
    final (app, asked) = await cloud(
      vault,
      one: await signed(_first, 1),
      two: await signed(_second, 2),
    );
    final me = await app.me();
    expect('${app.base}', _second);
    expect(me['user']['avatarUrl'], '$_second$_picture');
    expect(app.keepsAvatar(me['user']['avatarUrl'] as String), isTrue);
    expect(asked.last.host, 'second.example');

    // The next start goes straight to the new address.
    final (next, later) = await cloud(vault);
    expect((await next.user())!['id'], 'u');
    await next.inspectRoom('ABC234');
    expect(later.map((u) => u.host), ['second.example']);
  });

  test('a site that is no longer ours counts as gone', () async {
    final (app, _) = await cloud(
      Vault(),
      one: await signed(_second, 2),
      first: (404, '<html>There is nothing here yet</html>'),
    );
    expect(await app.inspectRoom('ABC234'), {'exists': true});
  });

  test('ignores notices that are fake, old, unsafe or lead elsewhere', () async {
    final stranger = await Ed25519().newKeyPair();
    final changed = await signed(_second, 2);
    changed['notice'] = base64Encode(
      utf8.encode(jsonEncode({'server': 'https://bad.example', 'number': 9})),
    );
    for (final (notice, service) in [
      (await signed(_second, 2, by: stranger), 'breeze-cloud'),
      (changed, 'breeze-cloud'),
      (await signed(_second, breezeCloudNotice), 'breeze-cloud'),
      (await signed('http://second.example', 2), 'breeze-cloud'),
      (await signed(_second, 2), 'something else'),
      (<String, Object?>{'server': _second, 'number': 2}, 'breeze-cloud'),
    ]) {
      final vault = Vault();
      final (app, _) = await cloud(vault, one: notice, service: service);
      await expectLater(
        app.inspectRoom('ABC234'),
        throwsA(isA<DioException>()),
      );
      expect('${app.base}', _first);
      expect(vault.values, isEmpty);
    }
  });

  test('asks nobody while the server answers, and not again and again', () async {
    final (well, quiet) = await cloud(
      Vault(),
      one: await signed(_second, 2),
      first: (404, {'error': 'No such room'}),
    );
    await expectLater(well.inspectRoom('ABC234'), throwsA(isA<CloudError>()));
    expect(quiet.map((u) => u.host), ['first.example']);

    final (offline, asked) = await cloud(Vault());
    for (var i = 0; i < 3; i++) {
      await expectLater(offline.inspectRoom('ABC234'), throwsA(isA<DioException>()));
    }
    expect(asked.where((u) => u.path == '/s.json'), hasLength(2));
  });

  test('the notice we publish is ours and names the built-in address', () async {
    final said = await readNotice(
      File('../website/server.json').readAsStringSync(),
    );
    expect(said, isNotNull);
    expect(said!.number, greaterThanOrEqualTo(breezeCloudNotice));
    if (said.number == breezeCloudNotice) {
      expect('${said.server}', breezeCloudEndpoint);
    }
  });

  test('a sign-in from an earlier test build moves over once', () async {
    final dir = await Directory.systemTemp.createTemp('breeze-session');
    addTearDown(() => dir.delete(recursive: true));
    final file = FileVault(File('${dir.path}/s.json')), vault = Vault();
    await file.write('breeze.https://cloud.example.session', 'theirs');
    Future<Map<String, String>> broken() async => throw StateError('No store');
    await moveOldSession(vault, [broken, file.all]);
    expect(vault.values[cloudSessionKey], 'theirs');
    await file.write('breeze.https://other.example.session', 'older');
    await moveOldSession(vault, [file.all]);
    expect(vault.values[cloudSessionKey], 'theirs');
  });
}
