import 'dart:convert';
import 'package:cryptography/cryptography.dart';
import 'json.dart';
import 'wire.dart';

/// Where the apps find Breeze Cloud.
const breezeCloudEndpoint = 'https://breezecloud.pages.dev';

/// The number of the notice that named [breezeCloudEndpoint]. Only a later one
/// moves the app, so an old notice cannot send it back.
const breezeCloudNotice = 1;

/// Where we would say that the server moved: two places that do not depend on
/// each other. They are asked only when the server cannot be reached.
const breezeCloudNotices = [
  'https://getbreeze.pages.dev/server.json',
  'https://raw.githubusercontent.com/miloforza/breeze/main/website/server.json',
];

/// Ours to sign with, kept outside the project.
const breezeNoticeKey = 'zkyiyiTMKBIj0yQY3bi7VAygVZKxoU0xaZHOyzqnkkE=';

typedef ServerNotice = ({Uri server, int number});

/// Reads `{"notice": base64, "signature": base64}`, or null when we did not
/// sign it. The notice itself is `{"server": "https://…", "number": 2}`.
Future<ServerNotice?> readNotice(
  Object? raw, {
  String key = breezeNoticeKey,
}) async {
  try {
    final sent = raw is String ? decodeObject(raw) : object(raw);
    final notice = base64Decode(sent['notice'] as String);
    final ours = await Ed25519().verify(
      notice,
      signature: Signature(
        base64Decode(sent['signature'] as String),
        publicKey: SimplePublicKey(
          base64Decode(key),
          type: KeyPairType.ed25519,
        ),
      ),
    );
    if (!ours) return null;
    final said = decodeObject(utf8.decode(notice));
    final server = cloudBase(said['server'] as String);
    if (server.scheme != 'https') return null;
    return (server: server, number: said['number'] as int);
  } catch (_) {
    return null;
  }
}
