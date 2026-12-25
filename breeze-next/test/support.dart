import 'dart:async';
import 'dart:io';
import 'package:breeze_next/breeze_next.dart';
import 'package:dio/dio.dart';

final legacy = decodeObject(
  File('test/fixtures/legacy.json').readAsStringSync(),
);
Track song(int i, {bool audio = true}) => Track.fromJson({
  'id': i.toString().padLeft(11, '0'),
  'title': 'Song $i',
  'artist': 'Artist $i',
  'duration': 180,
  if (audio)
    'catalog': {
      'provider': 'youtube-music',
      'recordingType': 'audio',
      'evidence': 'art-track',
    },
});
QueueEntry entry(int i, {Origin origin = Origin.context}) =>
    QueueEntry(song(i), id: 'q$i', origin: origin);
Dio stub((int, Object) Function(RequestOptions) respond) {
  final dio = Dio();
  dio.interceptors.add(
    InterceptorsWrapper(
      onRequest: (options, handler) {
        final (code, data) = respond(options);
        handler.resolve(
          Response<Object>(
            requestOptions: options,
            statusCode: code,
            data: data,
          ),
        );
      },
    ),
  );
  return dio;
}

class Vault implements SecureStorage {
  final values = <String, String?>{};
  @override
  Future<String?> read(String key) async => values[key];
  @override
  Future<void> write(String key, String? value) async {
    values[key] = value;
  }
}

class Engine implements AudioEngine {
  final signals = StreamController<AudioEvent>.broadcast(sync: true);
  final log = <String>[];
  int generation = 0;
  @override
  Stream<AudioEvent> get events => signals.stream;
  @override
  Future<void> open(
    AudioSource source,
    int generation,
    CancelToken token, {
    required Duration crossfade,
  }) async {
    this.generation = generation;
    log.add('open ${source.uri} ${crossfade.inSeconds}');
  }

  @override
  Future<void> seek(Duration position) async {
    log.add('seek ${position.inSeconds}');
  }

  @override
  Future<void> play() async {
    log.add('play');
  }

  @override
  Future<void> pause() async {
    log.add('pause');
  }

  @override
  Future<void> stop() async {
    log.add('stop');
  }

  @override
  Future<void> dispose() => signals.close();
}

Json audio(String id, [int rate = 160]) => {
  'url': 'https://audio.example/$id',
  'mimeType': 'audio/webm',
  'bitrate': rate * 1000,
};
final rss =
    '<rss><channel><title>Radio</title><item><guid>abc</guid><title>A</title><duration>1:20</duration><enclosure url="https://radio.example/a.mp3"/></item><item><guid>abc</guid><enclosure url="https://radio.example/b.mp3"/></item></channel></rss>';
