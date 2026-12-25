import 'equalizer.dart';

/// Where the sound is playing right now, as the system describes it.
class AudioOutput {
  /// The system's name for it, for example `WH-1000XM4`.
  final String name;

  /// Built-in speakers.
  final bool speaker;

  /// The headphone jack: something is plugged in, but it cannot say what.
  final bool jack;

  const AudioOutput(this.name, {this.speaker = false, this.jack = false});
  const AudioOutput.speakers() : this('', speaker: true);
  const AudioOutput.headphoneJack() : this('', jack: true);

  /// What a remembered choice belongs to.
  String get key => speaker
      ? 'speaker'
      : jack
      ? 'jack'
      : name.trim().toLowerCase();

  @override
  bool operator ==(Object other) => other is AudioOutput && other.key == key;

  @override
  int get hashCode => key.hashCode;

  @override
  String toString() => key;
}

final _words = RegExp(r'[a-z]+|\d+');

String _fold(String s) =>
    s.toLowerCase().replaceAll('quietcomfort', 'qc').replaceAll('lightspeed', '');

/// Profiles for a headset that calls itself [name], best guess first.
///
/// Several come back when the name leaves the model open: every generation of
/// AirPods may just say "AirPods". A newer model Breeze has no profile for
/// (say, a "5" after a name it knows) matches nothing rather than its sibling.
List<String> matchHeadset(String name) {
  final text = _fold(name);
  final cores = <String, List<String>>{};
  for (final e in autoEq.entries) {
    final parts = _words
        .allMatches(_fold(e.value.model).replaceAll(RegExp(r'\(.*?\)'), ''))
        .map((m) => m[0]!)
        .toList();
    (cores[parts.join(' ')] ??= []).add(e.key);
  }
  String? best;
  for (final core in cores.keys) {
    if (core.length < 4) continue;
    // Logitech's own dongles leave out the "G".
    final body = core
        .replaceFirst(RegExp('^g (?=pro)'), r'(?:g[\s_-]*)?')
        .replaceAll(' ', r'[\s_:-]*');
    final found = RegExp(
      '(?<![a-z0-9])$body(?![a-z]|[\\s_-]*(?:\\d|(?:pro|max|plus|ultra)\\b))',
    ).hasMatch(text);
    if (found && core.length > (best?.length ?? 0)) best = core;
  }
  if (best == null) return const [];
  final pro = RegExp(r'\b(pro|max)\b');
  return [
    ...cores[best]!,
    for (final e in cores.entries)
      if (e.key.startsWith('$best ') &&
          (pro.hasMatch(best) || !pro.hasMatch(e.key)))
        ...e.value,
  ];
}
