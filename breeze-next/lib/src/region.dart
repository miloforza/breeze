import 'radio.dart' show radioCountries;

/// Countries YouTube Music keeps charts of, with their English names.
final musicCountries = <(String, String)>[
  for (final code in _charts)
    (
      code,
      _others[code] ?? radioCountries.firstWhere((c) => c.$1 == code).$2,
    ),
];

const _charts = [
  'BR', 'AR', 'AU', 'AT', 'BE', 'BO', 'CA', 'CL', 'CO', 'CR', 'CZ', 'DK', //
  'DO', 'EC', 'EG', 'SV', 'EE', 'FI', 'FR', 'DE', 'GT', 'HN', 'HK', 'HU', //
  'IS', 'IN', 'ID', 'IE', 'IL', 'IT', 'JP', 'KE', 'LU', 'MY', 'MX', 'NL', //
  'NZ', 'NI', 'NG', 'NO', 'PA', 'PY', 'PE', 'PH', 'PL', 'PT', 'RO', 'RU', //
  'SA', 'RS', 'SG', 'ZA', 'KR', 'ES', 'SE', 'CH', 'TW', 'TZ', 'TH', 'TR', //
  'UG', 'UA', 'AE', 'GB', 'US', 'UY', 'VN', 'ZW',
];

/// Those that live radio does not list.
const _others = {
  'CR': 'Costa Rica',
  'EG': 'Egypt',
  'SV': 'El Salvador',
  'GT': 'Guatemala',
  'HN': 'Honduras',
  'HK': 'Hong Kong',
  'IS': 'Iceland',
  'LU': 'Luxembourg',
  'MY': 'Malaysia',
  'NI': 'Nicaragua',
  'PA': 'Panama',
  'SA': 'Saudi Arabia',
  'SG': 'Singapore',
  'TZ': 'Tanzania',
  'VN': 'Vietnam',
  'ZW': 'Zimbabwe',
};

/// "Automatic": YouTube Music goes by where the connection comes from.
const autoRegion = 'auto';

/// A saved choice, or [autoRegion] for anything unknown.
String musicRegionOf(Object? saved) =>
    _charts.contains(saved) ? saved as String : autoRegion;

const _latin = {'AR', 'CL', 'CO', 'MX', 'PE', 'ES'};

/// Whether the genre called [title] is at home in [region].
bool isLocalGenre(String title, String region) => switch (title) {
  'Axé' ||
  'Brazilian funk' ||
  'Brazilian pop' ||
  'Brazilian rap & trap' ||
  'Brazilian rock' ||
  'Forró' ||
  'MPB' ||
  'Samba & pagode' ||
  'Sertanejo' => region == 'BR',
  'J-Pop' => region == 'JP',
  'K-Pop' => region == 'KR',
  'Bollywood & Indian' => region == 'IN',
  'Latin' => _latin.contains(region),
  'African' => const {'NG', 'ZA', 'KE', 'UG', 'TZ', 'ZW'}.contains(region),
  'Arabic' => const {'SA', 'AE', 'EG'}.contains(region),
  'Country' => const {'US', 'CA', 'AU'}.contains(region),
  _ => false,
};
