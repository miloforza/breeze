import 'pt_br.dart';
import 'pt_br_about.dart';
import 'pt_br_desktop.dart';
import 'pt_br_extras.dart';
import 'pt_br_tv.dart';

/// Language preferences offered in Settings, mirroring `public/i18n.js`.
const languageOptions = <(String, String)>[
  ('system', 'System default'),
  ('en', 'English'),
  ('pt-BR', 'Português (Brasil)'),
];

/// Resolves a stored preference against the OS locale (`pt*` → `pt-BR`).
String resolveLanguage(String preference, String systemLanguage) {
  if (preference == 'en' || preference == 'pt-BR') return preference;
  final primary = systemLanguage.toLowerCase().split(RegExp('[-_]')).first;
  return primary == 'pt' ? 'pt-BR' : 'en';
}

String _language = 'en';

/// The active UI language (`en` or `pt-BR`).
String get currentLanguage => _language;

/// Switches the active table. Returns true when the language changed.
bool setLanguage(String preference, [String systemLanguage = 'en']) {
  final next = resolveLanguage(preference, systemLanguage);
  final changed = next != _language;
  _language = next;
  return changed;
}

/// Translates an English message key, substituting `{name}` placeholders.
/// Keys are the English text itself, exactly like the web client's `t()`.
String t(String message, [Map<String, Object?>? values]) {
  var out = message;
  if (_language == 'pt-BR') {
    out = portugueseTable[message] ?? desktopPortuguese[message] ??
        tvPortuguese[message] ??
        extrasPortuguese[message] ??
        aboutPortuguese[message] ??
        message;
  }
  if (values == null) return out;
  return out.replaceAllMapped(RegExp(r'\{(\w+)\}'), (m) {
    final key = m.group(1)!;
    return values.containsKey(key) ? '${values[key]}' : m.group(0)!;
  });
}

/// Singular/plural helper matching the web client's `countLabel`.
String countLabel(
  int count,
  String singular,
  String plural, [
  Map<String, Object?>? values,
]) => t(count == 1 ? singular : plural, {...?values, 'count': count});
