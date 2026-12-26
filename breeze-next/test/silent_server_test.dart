import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:breeze_next/src/playback.dart' show NotPlayable;
import 'package:breeze_next/src/youtube_extractor.dart';
import 'package:dio/dio.dart' show CancelToken;
import 'package:flutter_test/flutter_test.dart';

class _Headers implements HttpHeaders {
  @override
  dynamic noSuchMethod(Invocation _) => null;
}

class _Response extends Stream<List<int>> implements HttpClientResponse {
  @override
  final int statusCode;
  final String body;
  _Response(this.statusCode, [this.body = '{}']);
  @override
  StreamSubscription<List<int>> listen(
    void Function(List<int>)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) => Stream.value(utf8.encode(body)).listen(
    onData,
    onError: onError,
    onDone: onDone,
    cancelOnError: cancelOnError,
  );
  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

class _Request implements HttpClientRequest {
  final Future<HttpClientResponse> answer;
  _Request(this.answer);
  @override
  final HttpHeaders headers = _Headers();
  @override
  void write(Object? _) {}
  @override
  Future<HttpClientResponse> close() => answer;
  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

/// YouTube answers; its audio server answers with [audio], or never.
class _YouTube implements HttpClient {
  final int? Function(int probe) audio;
  final List<String> status;
  int probes = 0, lookups = 0;
  _YouTube(this.audio, {this.status = const ['OK']});
  @override
  Future<HttpClientRequest> postUrl(Uri url) async {
    if (url.path.endsWith('visitor_id')) {
      return _Request(
        Future.value(
          _Response(200, '{"responseContext":{"visitorData":"v"}}'),
        ),
      );
    }
    lookups++;
    return _Request(
      Future.value(
        _Response(
          200,
          jsonEncode({
            'playabilityStatus': {'status': status[lookups % status.length]},
            'streamingData': {
              'adaptiveFormats': [
                {
                  'url': 'https://audio.example/$lookups',
                  'mimeType': 'audio/webm',
                  'bitrate': 128000,
                },
              ],
            },
          }),
        ),
      ),
    );
  }

  @override
  Future<HttpClientRequest> getUrl(Uri url) async {
    final status = audio(probes++);
    return _Request(
      status == null
          ? Completer<HttpClientResponse>().future
          : Future.value(_Response(status)),
    );
  }

  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

void main() {
  const id = 'aaaaaaaaaaa', soon = Duration(milliseconds: 40);

  test('an audio server that never answers is left to the player', () async {
    final web = _YouTube((_) => null);
    final found = await InnerTubeExtractor(web, soon).call(id, CancelToken());
    expect(found.single['url'], 'https://audio.example/2');
    // Once with each client, instead of four long waits and an error.
    expect((web.probes, web.lookups), (2, 2));
  });

  test('the second client is used when only the first stays silent', () async {
    final web = _YouTube((probe) => probe == 0 ? null : 206);
    final found = await InnerTubeExtractor(web, soon).call(id, CancelToken());
    expect(found.single['client'], 'ANDROID_VR');
  });

  test('a refusal still counts as one', () async {
    final web = _YouTube((_) => 403);
    await expectLater(
      InnerTubeExtractor(web, soon).call(id, CancelToken()),
      throwsStateError,
    );
    expect(web.probes, 4);
  });

  test('only a firm no from every client means not playable', () async {
    Future<List<Object?>> look(List<String> status) => InnerTubeExtractor(
      _YouTube((_) => 206, status: status),
      soon,
    ).call(id, CancelToken());
    await expectLater(look(['UNPLAYABLE']), throwsA(isA<NotPlayable>()));
    // This one passes by itself: asking again later helps.
    await expectLater(
      look(['LOGIN_REQUIRED']),
      throwsA(isA<NotPlayable>().having((e) => e.forNow, 'forNow', isTrue)),
    );
    // What another way of asking still finds is played.
    Future<List<Map<String, Object?>>> no(String _, CancelToken _) async =>
        throw const NotPlayable('no');
    final found = await FallbackExtractor([
      (name: 'a', extract: no),
      (name: 'b', extract: (_, _) async => [{'url': 'b'}]),
    ]).call(id, CancelToken());
    expect(found.single['url'], 'b');
    await expectLater(
      FallbackExtractor([
        (name: 'a', extract: no),
        (name: 'b', extract: (_, _) async => throw StateError('nothing')),
      ]).call(id, CancelToken()),
      throwsA(isA<NotPlayable>()),
    );
  });

  test('a song that was skipped meanwhile stays cancelled', () async {
    final token = CancelToken(), web = _YouTube((_) => null);
    final looking = InnerTubeExtractor(web, soon).call(id, token);
    Timer(const Duration(milliseconds: 10), token.cancel);
    await expectLater(looking, throwsA(anything));
    expect(web.probes, 1);
  });
}
