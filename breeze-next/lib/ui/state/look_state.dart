import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show HapticFeedback, rootBundle;
import 'package:flutter/widgets.dart' show FocusScopeNode, GlobalKey;
import '../../src/json.dart';
import '../../src/parcel.dart';

typedef _Files = Map<String, Uint8List>;

/// Other pictures for the genre cards, from a locked set in `assets/pack.bin`.
/// Which ones there are is not written down anywhere.
mixin BreezeLook on ChangeNotifier {
  void saveExtras();

  /// The locked file; tests bring their own.
  Future<Uint8List> Function() loadPack = () async {
    final data = await rootBundle.load('assets/pack.bin');
    return Uint8List.sublistView(data);
  };

  /// Host: plays a short sound over the music, and stops it.
  Future<void> Function(Uint8List sound, double volume)? onClip;
  Future<void> Function()? onClipStop;

  /// Everything the shells draw, to take a picture of it.
  final lookShell = GlobalKey(debugLabel: 'shell');

  static const lookWindow = Duration(seconds: 60);

  _Files _art = const {};
  List<int> _key = const [];
  Timer? _ready;
  bool _asking = false;
  Set<String> _veiled = const {};

  /// The pictures in place of the usual ones, by the name of the usual one.
  Map<String, Uint8List> get lookArt => _art;
  bool get lookOn => _art.isNotEmpty;

  /// For a minute after the taps on the logo.
  bool get lookReady => _ready != null;
  bool get lookAsking => _asking;

  /// Titles of the cards that leave their place empty for now.
  Set<String> get lookVeiled => _veiled;

  /// What closes it: set while it is on the screen.
  VoidCallback? lookClose;

  /// Where the keys belong meanwhile.
  FocusScopeNode? lookScope;

  void readyLook() {
    unawaited(HapticFeedback.mediumImpact());
    _ready?.cancel();
    _ready = Timer(lookWindow, () {
      _ready = null;
      notifyListeners();
    });
    notifyListeners();
  }

  void askLook() {
    if (!lookReady || _asking) return;
    _ready?.cancel();
    _ready = null;
    _asking = true;
    notifyListeners();
  }

  /// Back or Escape. True when there was something to close.
  bool closeLook() {
    if (!_asking) return false;
    (lookClose ?? endLook)();
    return true;
  }

  void endLook() {
    if (!_asking && _veiled.isEmpty) return;
    _asking = false;
    _veiled = const {};
    lookClose = null;
    lookScope = null;
    notifyListeners();
  }

  void veilLook(Set<String> titles) {
    _veiled = titles;
    notifyListeners();
  }

  /// The key [words] stand for, or null.
  Future<List<int>?> tryLook(String words) async {
    final file = await loadPack();
    if (file.length < Parcel.head) return null;
    // A copy, so only this much goes to the other thread.
    final head = Uint8List.fromList(
      Uint8List.sublistView(file, 0, Parcel.head),
    );
    return compute(_tryKey, (head, words));
  }

  static List<int>? _tryKey((Uint8List, String) q) => Parcel.key(q.$1, q.$2);

  static Map<String, Uint8List>? _open((Uint8List, List<int>, int) q) =>
      Parcel.open(q.$1, q.$2, q.$3);

  /// The files of one part of a set: 0 the pictures, 1 what comes with them.
  Future<Map<String, Uint8List>?> openLook(List<int> key, int part) async =>
      compute(_open, (await loadPack(), key, part));

  /// Puts the pictures on, or with nothing back to the usual ones.
  void wearLook(List<int> key, Map<String, Uint8List> art) {
    _key = art.isEmpty ? const [] : key;
    _art = art;
    saveExtras();
  }

  bool lookIs(List<int> key) => lookOn && listEquals(_key, key);

  Json get lookJson => {if (_key.isNotEmpty) 'look': base64Encode(_key)};

  void applyLook(Json s) {
    final saved = s['look'];
    if (saved is! String) return;
    try {
      _key = base64Decode(saved);
    } on FormatException {
      return;
    }
    unawaited(_wearSaved(_key));
  }

  Future<void> _wearSaved(List<int> key) async {
    try {
      final art = await openLook(key, 0);
      if (art == null || !identical(key, _key)) return;
      _art = art;
      notifyListeners();
    } on Object {
      // The usual pictures stay.
    }
  }

  void disposeLook() => _ready?.cancel();
}
