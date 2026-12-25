import 'dart:convert';
import 'package:drift/drift.dart';
import 'json.dart';
import 'models.dart';
import 'platform.dart';
import 'profile.dart';

/// One database per local profile. Hosts provide the native SQLite executor.
/// v1 had only profile snapshots. v2 adds device-local state and downloads.
class BreezeDb extends GeneratedDatabase implements DownloadIndex {
  BreezeDb(super.executor);
  @override
  int get schemaVersion => 2;
  @override
  Iterable<TableInfo> get allTables => const [];
  @override
  MigrationStrategy get migration => MigrationStrategy(
    onCreate: (_) async {
      await customStatement(
        'CREATE TABLE profiles (name TEXT PRIMARY KEY, data TEXT NOT NULL)',
      );
      await _deviceTables();
    },
    onUpgrade: (_, from, to) async {
      if (from != 1 || to != 2)
        throw StateError('Unsupported database migration');
      await transaction(_deviceTables);
    },
  );
  Future<void> _deviceTables() async {
    await customStatement(
      'CREATE TABLE local_state (name TEXT PRIMARY KEY, data TEXT NOT NULL)',
    );
    await customStatement(
      'CREATE TABLE downloads (id TEXT PRIMARY KEY, track TEXT NOT NULL, status TEXT NOT NULL, bytes INTEGER NOT NULL CHECK(bytes >= 0), saved INTEGER NOT NULL)',
    );
  }

  Future<Json?> _read(String table, String name) async {
    final row = await customSelect(
      'SELECT data FROM $table WHERE name=?',
      variables: [Variable.withString(name)],
    ).getSingleOrNull();
    return row == null ? null : decodeObject(row.read<String>('data'));
  }

  Future<void> _put(String table, String name, Json data) => customStatement(
    'INSERT OR REPLACE INTO $table(name,data) VALUES (?,?)',
    [name, jsonEncode(data)],
  );
  /// Device-local settings and UI state (volume, EQ, locale, window, ...).
  Future<Json?> state(String name) => _read('local_state', name);
  Future<void> saveState(String name, Json data) =>
      _put('local_state', name, data);

  Future<Library> library() async {
    final data = await _read('profiles', 'library');
    return data == null ? Library.empty() : Library.fromJson(data);
  }

  Future<Profile> profile() async {
    final data = await _read('profiles', 'profile-sync');
    return data == null ? Profile.empty() : Profile.fromJson(data);
  }

  Future<void> saveLibrary(Library library) =>
      _put('profiles', 'library', library.toJson());
  Future<void> saveProfile(Profile profile) =>
      _put('profiles', 'profile-sync', profile.toJson());
  Future<void> saveSearch(SearchState search) =>
      _put('local_state', 'search', search.toJson());
  Future<SearchState> search() async {
    final data = await _read('local_state', 'search');
    return data == null ? const SearchState() : SearchState.fromJson(data);
  }

  Future<void> saveTiming(String trackId, num delay, int versionId) => _put(
    'local_state',
    'lyrics/$trackId',
    {'delay': delay, 'versionId': versionId},
  );
  Future<Json?> timing(String trackId) =>
      _read('local_state', 'lyrics/$trackId');
  Future<Json?> baseline(String user) => _read('local_state', 'cloud/$user');
  Future<void> applyCloud(String user, Library state, Json doc, int revision) =>
      transaction(() async {
        await saveLibrary(state);
        await _put('local_state', 'cloud/$user', {
          'baselineDoc': doc,
          'serverRevision': revision,
        });
      });
  Future<Json> exportBackup() => transaction(
    () async => {
      'format': 'breeze-next',
      'version': 1,
      'library': (await library()).toJson(),
      'profileSync': (await profile()).toJson(),
    },
  );
  Future<void> importBackup(Json input) => transaction(() async {
    if (input['version'] != 1)
      throw const FormatException('Unsupported backup');
    if (input['format'] == 'breeze-next') {
      await saveLibrary(Library.fromJson(object(input['library'])));
      await saveProfile(Profile.fromJson(object(input['profileSync'])));
    } else if (input.containsKey('playlists')) {
      await saveLibrary(Library.fromJson(input));
    } else {
      final saved = await _read('profiles', 'profile-sync');
      final incoming = Profile.fromJson(input);
      final merged = saved == null
          ? incoming
          : Profile.fromJson(saved).merge(incoming);
      await saveProfile(merged);
      await saveLibrary(merged.apply(await library()));
    }
  });
  @override
  Future<void> saveDownload(Download entry) => customStatement(
    'INSERT OR REPLACE INTO downloads(id,track,status,bytes,saved) VALUES (?,?,?,?,?)',
    [
      entry.track.id,
      jsonEncode(entry.track),
      entry.status.name,
      entry.bytes,
      entry.saved ? 1 : 0,
    ],
  );
  @override
  Future<Download?> download(String id) async {
    final row = await customSelect(
      'SELECT * FROM downloads WHERE id=?',
      variables: [Variable.withString(id)],
    ).getSingleOrNull();
    if (row == null) return null;
    return Download(
      Track.fromJson(decodeObject(row.read<String>('track'))),
      DownloadStatus.values.byName(row.read<String>('status')),
      bytes: row.read<int>('bytes'),
      saved: row.read<int>('saved') != 0,
    );
  }

  Future<List<Download>> downloads() async {
    final rows = await customSelect('SELECT * FROM downloads').get();
    return [for (final row in rows) _download(row)];
  }

  Future<void> deleteDownload(String id) async {
    await customStatement('DELETE FROM downloads WHERE id=?', [id]);
    await customStatement('DELETE FROM local_state WHERE name=?', [
      'loudness/$id',
    ]);
  }

  Future<void> saveLoudness(String id, double db) =>
      _put('local_state', 'loudness/$id', {'db': db});
  @override
  Future<double?> loudness(String id) async =>
      switch ((await _read('local_state', 'loudness/$id'))?['db']) {
        final num v => v.toDouble(),
        _ => null,
      };

  Download _download(QueryRow row) => Download(
    Track.fromJson(decodeObject(row.read<String>('track'))),
    DownloadStatus.values.byName(row.read<String>('status')),
    bytes: row.read<int>('bytes'),
    saved: row.read<int>('saved') != 0,
  );
}
