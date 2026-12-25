import 'dart:convert';
import 'dart:io';
import 'package:breeze_next/breeze_next.dart';
import 'package:breeze_next/desktop/downloads.dart';
import 'package:breeze_next/src/old_app.dart';
import 'package:crypto/crypto.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'support.dart';

const _cloud = 'https://cloud.example';
const _session = 'breeze.$_cloud.session';

Json _song(int i, [Json more = const {}]) => {...song(i).toJson(), ...more};

Json _library() => {
  'version': 1,
  'playlists': [
    {
      'id': 'p1',
      'name': 'Road',
      'description': 'Long ones',
      'color': 3,
      'tracks': [
        _song(1),
        _song(2),
        {'id': 'first-light', 'title': 'First light', 'source': 'local-demo'},
        {'id': 5, 'title': null},
      ],
    },
    {'id': 'broken', 'tracks': 7},
    {'id': 'focus', 'name': 'Focus', 'tracks': const <Json>[]},
  ],
  'reactions': {song(1).id: 'like', song(2).id: 'dislike', 'x': 'maybe'},
  'knownTracks': [_song(1), _song(2), _song(3)],
  'history': [_song(3), 'nonsense', _song(1)],
  'subscriptions': [
    {'id': 'feed-wrong', 'url': 'https://a.example/feed'},
    {'id': 'feed-bad'},
  ],
  'listeningStats': {
    song(1).id: {'seconds': 90, 'plays': 2, 'lastPlayed': 5},
  },
  'searchHistory': {
    'music': ['daft punk', 'sade'],
    'podcasts': ['news'],
  },
  'preferences': {
    'music': {
      'genres': ['jazz'],
      'artists': ['Sade'],
    },
  },
  'settings': {
    'theme': 'oled',
    'accent': 'orchid',
    'openingAnimation': 'bloom',
    'quality': 'ultra',
    'normalization': false,
    'autoplay': false,
    'crossfadeSeconds': 4,
    'appLanguage': 'pt-BR',
    'musicRegion': 'BR',
    'equalizer': {
      'enabled': true,
      'preset': 'custom',
      'bands': [1, 2, 3, 4, 5, 6, 7, 8, 9, -3],
    },
    'enabledModes': {'music': true, 'podcasts': false, 'quran': true},
  },
};

void main() {
  late Directory files;
  late BreezeDb db;
  late Vault vault;
  setUp(() async {
    files = await Directory.systemTemp.createTemp('breeze-old-');
    db = BreezeDb(NativeDatabase.memory());
    vault = Vault();
  });
  tearDown(() async {
    await db.close();
    await files.delete(recursive: true);
  });

  OldAppImport import() =>
      OldAppImport(db: db, vault: vault, files: files, cloud: _cloud);
  Future<File> put(String name, Object content) async {
    final file = File('${files.path}/$name');
    await file.parent.create(recursive: true);
    return content is List<int>
        ? file.writeAsBytes(content)
        : file.writeAsString(content is String ? content : jsonEncode(content));
  }

  OldAppData data([Object? library]) => OldAppData(
    web: {
      OldAppImport.libraryKey: library is String
          ? library
          : jsonEncode(library ?? _library()),
      'breeze.username.profile.v1': '{"name":"Sam","changeAfter":0}',
      'breeze.cloud.meta.v1': jsonEncode({
        'serverRevision': 12,
        'baselineDoc': {'schemaVersion': 1, 'playlists': const <Json>[]},
      }),
    },
    account: {
      'access': 'a1',
      'refresh': 'r1',
      'user': jsonEncode({'id': 'u1', 'email': 'Sam@Example.com'}),
      'device': 'old-device',
    },
    codes: {
      '${sha256.convert(utf8.encode('sam@example.com'))}': ['AAAA', 'BBBB'],
    },
  );

  test('everything from Breeze 0.6 comes over', () async {
    await put('playback-reactions.json', {
      'pendingForWeb': {song(3).id: 'like', song(2).id: ''},
    });
    await put('playback-state.json', {
      'version': 1,
      'queue': [
        {'id': 'afterglow', 'title': 'Afterglow', 'source': 'local-demo'},
        _song(2, {'queueId': 'a', 'queueOrigin': 'user'}),
        _song(3, {'queueId': 'b', 'queueOrigin': 'context'}),
      ],
      'index': 2,
      'positionMs': 61000,
    });
    Json entry(int i, String status, {bool saved = true, int bytes = 0}) => {
      'id': song(i).id,
      'track': _song(i),
      'status': status,
      'saved': saved,
      'bytes': bytes,
    };
    await put('offline-audio/library.json', {
      'version': 1,
      'settings': {'wifiOnly': false, 'cacheEnabled': true},
      'items': [
        entry(1, 'complete', bytes: 4),
        entry(2, 'complete', bytes: 9),
        entry(3, 'paused'),
        entry(4, 'complete', saved: false, bytes: 2),
        entry(5, 'downloading'),
        {'id': '../x', 'status': 'complete', 'saved': false},
      ],
    });
    await put('offline-audio/${song(1).id}.audio', [1, 2, 3, 4]);
    await put('offline-audio/${song(2).id}.audio', [1]);
    await put('offline-audio/${song(4).id}.audio', [1, 2]);
    await put('offline-audio/${song(5).id}.part', [1, 2]);

    expect(await import().needed, isTrue);
    final result = await import().run(data());
    expect(result.downloads, 4);
    expect(await import().needed, isFalse);

    final library = await db.library();
    expect([for (final p in library.playlists) p.name], ['Road', 'Focus']);
    expect(
      [for (final t in library.playlists.first.tracks) t.id],
      [song(1).id, song(2).id],
    );
    expect(library.reaction(song(1).id), Reaction.like);
    expect(library.reaction(song(3).id), Reaction.like);
    expect(library.reaction(song(2).id), isNull, reason: 'taken back later');
    expect([for (final t in library.history) t.id], [song(3).id, song(1).id]);
    final json = library.toJson();
    expect(json['listeningStats'][song(1).id]['seconds'], 90);
    expect(json['settings']['musicRegion'], 'BR');
    expect(json['preferences']['music']['artists'], ['Sade']);

    final s = (await db.state('settings'))!;
    for (final (key, value) in [
      ('theme', 'oled'),
      ('accent', 'orchid'),
      ('openingAnimation', 'bloom'),
      ('quality', 'ultra'),
      ('normalizeVolume', false),
      ('autoplay', false),
      ('crossfade', 4),
      ('language', 'pt-BR'),
      ('musicRegion', 'BR'),
      ('eqEnabled', true),
      ('eqPreset', 'custom'),
      ('eqBands', [1, 2, 3, 4, 5, 6, 7, 8, 9, -3]),
      ('wifiOnlyDownloads', false),
      ('modes', ['music', 'quran']),
      ('modesChosen', true),
      ('profileName', 'Sam'),
      ('recentSearches', ['daft punk', 'sade', 'news']),
    ]) {
      expect(s[key], value, reason: key);
    }

    final queue = (await db.state('queue'))!;
    expect(
      [for (final e in rows(queue['entries'])) e['id']],
      [song(2).id, song(3).id],
    );
    expect((queue['index'], queue['position']), (1, 61000));
    expect((await db.state('device'))!['id'], 'old-device');
    expect((await db.baseline('u1'))!['serverRevision'], 12);
    expect(jsonDecode(vault.values[_session]!), {
      'user': {'id': 'u1', 'email': 'Sam@Example.com'},
      'accessToken': 'a1',
      'refreshToken': 'r1',
    });
    expect(
      vault.values['backup-codes.${sha256.convert(utf8.encode('u1'))}'],
      '["AAAA","BBBB"]',
    );

    final offline = LocalOfflineFiles(Directory('${files.path}/downloads'));
    final states = {
      for (final d in await db.downloads()) d.track.id: (d.status, d.bytes),
    };
    expect(states, {
      song(1).id: (DownloadStatus.complete, 4),
      song(2).id: (DownloadStatus.queued, 0),
      song(3).id: (DownloadStatus.paused, 0),
      song(5).id: (DownloadStatus.queued, 0),
    });
    expect(await offline.complete(song(1).id, 4), isNotNull);
    final left = Directory('${files.path}/offline-audio').listSync();
    expect([for (final f in left) f.uri.pathSegments.last], ['library.json']);
  });

  test('a stop halfway loses nothing', () async {
    await put('offline-audio/library.json', {
      'items': [
        {
          'id': song(1).id,
          'track': _song(1),
          'status': 'complete',
          'saved': true,
          'bytes': 4,
        },
      ],
    });
    // The song had moved already when the phone was switched off.
    await put('downloads/${song(1).id}.audio', [1, 2, 3, 4]);
    await import().run(data());
    expect((await db.downloads()).single.status, DownloadStatus.complete);
  });

  test('what cannot be read does not take the rest with it', () async {
    await put('playback-state.json', '{"queue": [');
    await put('offline-audio/library.json', 'no');
    final result = await import().run(data());
    expect(result.playlists, 2);
    expect(result.lost, greaterThan(0));
    expect(await db.state('queue'), isNull);
    expect(vault.values[_session], isNotNull);
  });

  test(
    'a phone without a library starts empty and keeps the defaults',
    () async {
      await import().run(const OldAppData());
      expect((await db.library()).playlists, isEmpty);
      expect(await db.state('settings'), isNull);
      expect(vault.values, isEmpty);
      expect(await import().needed, isFalse);
    },
  );

  test('a late import adds to what is there already', () async {
    await db.saveLibrary(
      Library.empty()
          .savePlaylist(Playlist('new', 'New', tracks: [song(8)]))
          .savePlaylist(Playlist('p1', 'Road, newer', tracks: [song(9)]))
          .react(song(1), Reaction.dislike),
    );
    await db.saveState('settings', {'theme': 'light'});
    await import().run(data());
    final library = await db.library();
    expect(
      {for (final p in library.playlists) p.name},
      {'New', 'Road, newer', 'Focus'},
    );
    expect(library.reaction(song(1).id), Reaction.dislike);
    expect((await db.state('settings'))!['theme'], 'light');
    expect((await db.state('settings'))!['accent'], 'orchid');
  });

  test('after a failed first try, untouched defaults make way', () async {
    await put('playback-state.json', {
      'queue': [_song(2)],
      'index': 0,
    });
    // What a start without the old data saves by itself.
    const defaults = {'theme': 'dark', 'accent': 'artwork', 'quality': 'high'};
    await OldAppImport.startedWithout(db, defaults);
    await db.saveState('settings', {...defaults, 'quality': 'low'});
    await db.saveState('queue', {'entries': const <Json>[]});
    await OldAppImport.startedWithout(db, {'theme': 'light'});
    await import().run(data());
    final s = (await db.state('settings'))!;
    expect((s['theme'], s['accent']), ('oled', 'orchid'));
    expect(s['quality'], 'low', reason: 'chosen in the meantime');
    expect(rows((await db.state('queue'))!['entries']), hasLength(1));
  });

  test('headphone profiles from the old equalizer stay chosen', () async {
    final old = _library();
    old['settings'] = {
      'equalizer': {
        'enabled': true,
        'preset': 'autoeq:sony-wh-1000xm4',
        'bands': List.filled(10, 1),
      },
    };
    await import().run(data(old));
    final s = (await db.state('settings'))!;
    expect((s['autoEq'], s['eqPreset']), ('sony-wh-1000xm4', 'flat'));
    expect(s.containsKey('modesChosen'), isFalse);
  });
}
