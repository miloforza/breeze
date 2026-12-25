import 'dart:async';
import 'dart:io' show File, Link, Platform;
import 'package:dio/dio.dart' show CancelToken;
import 'package:flutter/foundation.dart';
import '../../src/json.dart';
import '../../src/models.dart';
import '../../src/radio.dart';

/// Live radio: what is being browsed, favourite stations and the ones played
/// last. All of it stays on this device; none of it is part of the library.
mixin BreezeRadio on ChangeNotifier {
  void saveExtras();

  /// Host: the directory of stations. Null while there is none.
  RadioBrowser? radio;

  /// Everywhere, chosen on purpose.
  static const world = '*';

  String _country = '', _tag = '', _name = '';
  List<Track> _stations = const [], _favorites = const [], _recent = const [];
  bool _loading = false, _saved = false, _loaded = false;
  bool _all = false, _looking = false;
  String? _error;
  CancelToken _token = CancelToken();
  Timer? _typing;

  List<Track> get stations => _stations;
  List<Track> get favoriteStations => _favorites;
  List<Track> get recentStations => _recent;
  bool get radioLoading => _loading;
  String? get radioError => _error;

  /// No connection: these stations are from last time.
  bool get radioSaved => _saved;
  /// The phone's page: the whole list instead of its first few, and the search
  /// field while it is open.
  bool get radioAll => _all;
  bool get radioLooking => _looking || _name.isNotEmpty;

  void showAllStations() {
    _all = true;
    notifyListeners();
  }

  void lookForStations() {
    _looking = true;
    notifyListeners();
  }

  /// One step towards the front of the phone's page. False when already there.
  bool radioBack() {
    if (radioLooking) {
      _looking = false;
      if (_name.isEmpty) {
        // A name still being typed must not be looked for now.
        _typing?.cancel();
        notifyListeners();
      } else {
        searchStations('', now: true);
      }
    } else if (_tag.isNotEmpty) {
      setRadioTag('');
    } else if (_all) {
      _all = false;
      notifyListeners();
    } else {
      return false;
    }
    return true;
  }

  String get radioTag => _tag;
  String get radioName => _name;

  /// The two letters of the country shown, or [world].
  String get radioCountry => _country.isEmpty ? homeCountry() : _country;

  /// Where this device says it is, as far as the list has it.
  static String Function() homeCountry = _deviceCountry;

  /// Many use a PC in English far from England; its clock knows better.
  static final String? _zoneCountry = () {
    if (!Platform.isLinux) return null;
    try {
      final zone = Link('/etc/localtime').targetSync();
      return zoneCountry(
        zone.split('zoneinfo/').last,
        File('/usr/share/zoneinfo/zone.tab').readAsStringSync(),
      );
    } catch (_) {
      return null;
    }
  }();

  /// The country of a time zone, from the system's own table.
  static String? zoneCountry(String zone, String table) {
    for (final line in table.split('\n')) {
      final cells = line.split('\t');
      if (cells.length > 2 && cells[2] == zone && cells[0].length == 2) {
        return cells[0];
      }
    }
    return null;
  }

  static String _deviceCountry() {
    final locale = PlatformDispatcher.instance.locale;
    final code =
        _zoneCountry ??
        locale.countryCode ??
        (locale.languageCode == 'pt' ? 'BR' : '');
    return radioCountries.any((c) => c.$1 == code) ? code : world;
  }

  bool isFavoriteStation(Track station) =>
      _favorites.any((s) => s.id == station.id);

  void toggleFavoriteStation(Track station) {
    if (!station.live) return;
    _favorites = List.unmodifiable(
      isFavoriteStation(station)
          ? _favorites.where((s) => s.id != station.id)
          : [station, ..._favorites].take(200),
    );
    saveExtras();
  }

  void stationPlayed(Track station) {
    if (_recent.firstOrNull?.id == station.id) return;
    _recent = List.unmodifiable([
      station,
      ..._recent.where((s) => s.id != station.id),
    ].take(12));
    saveExtras();
  }

  void setRadioCountry(String code) {
    _country = code;
    saveExtras();
    unawaited(loadStations());
  }

  /// Chosen again, it is taken back.
  void setRadioTag(String tag) {
    _tag = tag == _tag ? '' : tag;
    notifyListeners();
    unawaited(loadStations());
  }

  /// Looks for stations by name, once the typing stops. A name is looked for
  /// everywhere: whoever types one knows which station they want.
  void searchStations(String name, {bool now = false}) {
    _typing?.cancel();
    if (name.trim() == _name && _loaded && _error == null) return;
    _name = name.trim();
    if (now) return unawaited(loadStations());
    _typing = Timer(
      const Duration(milliseconds: 500),
      () => unawaited(loadStations()),
    );
  }

  /// The first look at the page.
  void openRadio() {
    if (!_loaded && !_loading) unawaited(loadStations());
  }

  Future<void> loadStations() async {
    final directory = radio;
    if (directory == null) return;
    _token.cancel();
    final token = _token = CancelToken();
    _loading = true;
    _error = null;
    notifyListeners();
    try {
      final country = radioCountry;
      final page = await directory.stations((
        name: _name,
        country: _name.isNotEmpty || country == world ? '' : country,
        tag: _tag,
      ), token: token);
      if (token.isCancelled) return;
      _stations = List.unmodifiable(page.stations);
      _saved = page.saved;
      _loaded = true;
    } catch (e) {
      if (token.isCancelled) return;
      _stations = const [];
      _saved = false;
      _error = '$e';
    }
    _loading = false;
    notifyListeners();
  }

  Json get radioJson => {
    'radioCountry': _country,
    'radioFavorites': [for (final s in _favorites) s.toJson()],
    'radioRecent': [for (final s in _recent) s.toJson()],
  };

  void applyRadio(Json s) {
    List<Track> read(String key) {
      final out = <Track>[];
      for (final j in rows(s[key])) {
        try {
          final t = Track.fromJson(j);
          if (t.live) out.add(t);
        } on FormatException {
          // One bad entry does not cost the others.
        }
      }
      return List.unmodifiable(out);
    }

    _country = '${s['radioCountry'] ?? ''}';
    _favorites = read('radioFavorites');
    _recent = read('radioRecent');
  }

  void closeRadio() {
    _typing?.cancel();
    _token.cancel();
  }
}
