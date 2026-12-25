import '../../src/region.dart';
import '../i18n/i18n.dart';

/// "Automatic", then every country by its name in the app's language.
List<(String, String)> musicRegionOptions() {
  // Accents do not send a name to the end of the list.
  String plain(String s) => s
      .toLowerCase()
      .replaceAll(RegExp('[áàâã]'), 'a')
      .replaceAll(RegExp('[éê]'), 'e')
      .replaceAll('í', 'i')
      .replaceAll(RegExp('[óôõ]'), 'o')
      .replaceAll(RegExp('[úü]'), 'u');
  final named = [for (final (code, name) in musicCountries) (code, name)]
    ..sort((a, b) => plain(t(a.$2)).compareTo(plain(t(b.$2))));
  return [(autoRegion, 'Automatic'), ...named];
}
