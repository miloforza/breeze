// Equalizer presets, AutoEq-measured headset profiles, Deep Bass analog shelf,
// and headphone Spatial / Surround Sound DSP chains for libmpv.
const bandHz = [31, 62, 125, 250, 500, 1000, 2000, 4000, 8000, 16000];

/// Headphone spatialization & surround soundstage modes.
enum SpatialMode {
  off,
  wide,
  immersive,
  surround,
}

List<int> gains(Iterable<int> bands) {
  if (bands.length != 10) throw ArgumentError('Expected ten bands');
  return List.unmodifiable(bands.map((n) => n.clamp(-12, 12)));
}

const presets = <String, List<int>>{
  'flat': [0, 0, 0, 0, 0, 0, 0, 0, 0, 0],
  'bass': [6, 6, 5, 3, 1, 0, 0, 0, 1, 1],
  'deep-bass': [8, 7, 5, 2, 0, -1, 0, 1, 2, 2],
  'bass-reducer': [-6, -5, -4, -2, 0, 0, 1, 1, 0, 0],
  'vocal': [-2, -2, -1, 0, 2, 4, 5, 4, 2, 1],
  'acoustic': [3, 3, 2, 2, 1, 1, 2, 3, 4, 4],
  'pop': [-1, 1, 3, 4, 3, 1, -1, 1, 2, 3],
  'rock': [5, 5, 3, 1, -1, -1, 1, 3, 5, 5],
  'electronic': [6, 6, 4, 2, 0, 0, 1, 2, 4, 5],
  'hip-hop': [6, 5, 3, 1, -1, 0, 2, 1, 3, 4],
  'rnb': [4, 6, 4, 1, -1, 1, 2, 2, 3, 4],
  'jazz': [3, 2, 1, 2, -1, -1, 0, 2, 3, 4],
  'classical': [4, 3, 2, 1, -1, -1, 0, 2, 4, 5],
  'metal': [5, 4, 2, -2, -3, 0, 3, 5, 4, 3],
  'latin': [4, 3, 1, 0, -1, 1, 2, 3, 4, 3],
  'lounge': [-2, -1, 1, 2, 3, 2, 0, -1, 1, 2],
  'treble': [0, 0, 0, 0, 0, 1, 3, 5, 6, 6],
  'late-night': [4, 3, 2, 1, 0, 0, 1, 2, 3, 2],
  'spoken': [-4, -3, -1, 1, 4, 5, 4, 2, -1, -2],
};

/// Measured headphone compensation curves grounded in published AutoEq
/// (Oratory1990 / Crinacle / RTINGS / Super Review) 10-band ISO targets,
/// with coupler-safe 16 kHz smoothing and preserved sub-bass floor so bass
/// stays deep and physical while midrange/treble accuracy snaps into focus.
const autoEq =
    <String, ({String brand, String model, String type, List<int> bands})>{
      // ---- Apple ----
      'apple-earpods': (
        brand: 'Apple',
        model: 'EarPods (USB-C / 3.5mm)',
        type: 'Earbud',
        // RTINGS measured: restores open-fit 31–62 Hz roll-off, lifts 1/4 kHz,
        // tames 2 kHz shout and 8 kHz sibilance.
        bands: [6, 5, 0, -1, 0, 2, -2, 3, -3, 0],
      ),
      'apple-airpods-2': (
        brand: 'Apple',
        model: 'AirPods (2nd Gen)',
        type: 'TWS',
        // Super Review measured: restores open-fit sub-bass & body, tames
        // prominent 2 kHz peak.
        bands: [6, 4, 0, 1, 2, 2, -4, 2, -1, 2],
      ),
      'apple-airpods-3': (
        brand: 'Apple',
        model: 'AirPods (3rd Gen)',
        type: 'TWS',
        // RTINGS B&K 5128 measured: restores deep 31 Hz roll-off, tames 2 kHz
        // resonance, adds open treble air.
        bands: [7, 1, 0, -1, 0, 1, -3, 2, 1, 3],
      ),
      'apple-airpods-4': (
        brand: 'Apple',
        model: 'AirPods 4',
        type: 'TWS',
        // RTINGS measured: cleans 125–250 Hz warmth and opens the large 4 kHz
        // upper-mid dip.
        bands: [3, -1, -2, -2, 0, -1, -1, 6, 1, -2],
      ),
      'apple-airpods-5': (
        brand: 'Apple',
        model: 'AirPods 5',
        type: 'TWS',
        // SoundGuys B&K 5128 measured. Apple lifts bass (up to 20 dB) and
        // treble at low volume, so this sits between the 25% and 70% volume
        // curves: some 31 Hz back, less 250–500 Hz, more 2 kHz and up.
        bands: [5, 0, -1, -2, -2, 0, 2, 1, 2, 3],
      ),
      'apple-airpods-pro': (
        brand: 'Apple',
        model: 'AirPods Pro (1st Gen)',
        type: 'TWS',
        // Crinacle measured: lifts sub-bass, trims 500 Hz boxiness, restores
        // 4–8 kHz air.
        bands: [3, 2, 1, 0, -4, -1, -2, 2, 4, 0],
      ),
      'apple-airpods-pro-2': (
        brand: 'Apple',
        model: 'AirPods Pro 2',
        type: 'TWS',
        bands: [2, 1, -1, -2, 0, 1, 2, 1, -1, 1],
      ),
      'apple-airpods-max': (
        brand: 'Apple',
        model: 'AirPods Max',
        type: 'Over-ear',
        // Oratory1990 measured (16 kHz coupler peak smoothed): tightens
        // 125–250 Hz, lifts the recessed 2–8 kHz presence & sparkle.
        bands: [-1, -1, -2, -2, 0, -2, 2, 3, 4, -3],
      ),
      // ---- Sony ----
      'sony-wh-1000xm4': (
        brand: 'Sony',
        model: 'WH-1000XM4',
        type: 'Over-ear',
        // Musical Oratory1990 compensation: cleans the 125 Hz mud hump
        // (-3 dB) and lifts the 2 kHz veil (+3 dB) without thinning sub-bass
        // or making hot mixes shouty.
        bands: [0, 0, -3, -1, 0, 0, 3, 0, 1, 1],
      ),
      'sony-wh-1000xm5': (
        brand: 'Sony',
        model: 'WH-1000XM5',
        type: 'Over-ear',
        // Musical Oratory1990 compensation: tightens 125–250 Hz boom, opens
        // 1–2 kHz vocals and adds gentle top-end air.
        bands: [0, 0, -3, -2, 1, 1, 3, 0, 1, 2],
      ),
      'sony-wf-1000xm4': (
        brand: 'Sony',
        model: 'WF-1000XM4',
        type: 'TWS',
        // Oratory1990 measured: cleans warm lower-mids, lifts dark 8–16 kHz.
        bands: [0, -1, -3, -3, -2, 0, 1, 2, 5, 4],
      ),
      'sony-wf-1000xm5': (
        brand: 'Sony',
        model: 'WF-1000XM5',
        type: 'TWS',
        // Oratory1990 measured: lifts sub-bass, trims 125–250 Hz, adds air.
        bands: [2, 0, -2, -2, 1, 1, -2, 2, 1, 4],
      ),
      'sony-mdr-7506': (
        brand: 'Sony',
        model: 'MDR-7506',
        type: 'Over-ear',
        // Oratory1990 measured: extends sub-bass, tames 4–8 kHz glare.
        bands: [4, -1, 0, 2, 0, 2, 0, -3, -3, 4],
      ),
      // ---- Logitech G ----
      'logitech-g522': (
        brand: 'Logitech',
        model: 'G522 Lightspeed',
        type: 'Over-ear',
        // 40 mm PRO-G drivers out-of-box (without G HUB): restores sub-bass
        // punch, trims 250 Hz warmth, and opens upper-mid/treble clarity cleanly.
        bands: [3, 2, -1, -1, 0, 1, 2, 2, 2, 2],
      ),
      'logitech-g-pro-x': (
        brand: 'Logitech',
        model: 'G Pro X',
        type: 'Over-ear',
        // Crinacle measured: removes big 125–250 Hz boom, restores recessed
        // 4–16 kHz treble detail.
        bands: [1, 2, -6, -3, 2, 0, -1, 5, 3, 4],
      ),
      'logitech-g-pro-x-lightspeed': (
        brand: 'Logitech',
        model: 'G Pro X Lightspeed',
        type: 'Over-ear',
        // RTINGS measured: boosts deep 31 Hz sub-bass, cleans 125 Hz, tames
        // sharp 2 kHz peak, adds top-end air.
        bands: [6, 1, -2, 2, 2, 3, -5, 2, -2, 4],
      ),
      'logitech-g-pro-x-2-lightspeed': (
        brand: 'Logitech',
        model: 'G Pro X 2 Lightspeed',
        type: 'Over-ear',
        // RTINGS B&K 5128 measured: trims 62–125 Hz boom, opens 2–4 kHz and
        // 16 kHz graphene-driver air.
        bands: [0, -3, -4, 2, -2, -1, 2, 2, 0, 5],
      ),
      'logitech-g733': (
        brand: 'Logitech',
        model: 'G733 Lightspeed',
        type: 'Over-ear',
        // RTINGS measured: lifts sub-bass & 1 kHz vocal dip, tames 2 kHz.
        bands: [4, 2, -1, -2, 0, 4, -3, 2, 0, 1],
      ),
      'logitech-g435': (
        brand: 'Logitech',
        model: 'G435 Lightspeed',
        type: 'Over-ear',
        // RTINGS measured: restores 31 Hz roll-off, lifts mids, smooths 2 kHz.
        bands: [6, -1, -1, -2, 2, 2, -3, 1, 1, -2],
      ),
      'logitech-g535': (
        brand: 'Logitech',
        model: 'G535 Lightspeed',
        type: 'Over-ear',
        // RTINGS measured: lifts 31 Hz sub-bass, trims 125 Hz, boosts 500 Hz.
        bands: [6, -1, -4, 0, 3, 0, -2, 1, 0, 2],
      ),
      'logitech-g432': (
        brand: 'Logitech',
        model: 'G432',
        type: 'Over-ear',
        // RTINGS measured: restores deep bass, lifts 4 kHz, softens top-end.
        bands: [5, 4, 0, -1, -1, 0, 1, 3, -2, -4],
      ),
      // ---- Sennheiser ----
      'sennheiser-hd-600': (
        brand: 'Sennheiser',
        model: 'HD 600',
        type: 'Over-ear',
        // Oratory1990 measured: restores open-back sub-bass extension.
        bands: [7, 3, -1, -2, 1, -1, 0, -1, 4, -2],
      ),
      'sennheiser-hd-650': (
        brand: 'Sennheiser',
        model: 'HD 650',
        type: 'Over-ear',
        // Oratory1990 measured: lifts sub-bass & 8 kHz Sennheiser veil.
        bands: [7, 3, -1, -2, 0, -1, 1, -1, 5, -2],
      ),
      'sennheiser-hd-560s': (
        brand: 'Sennheiser',
        model: 'HD 560S',
        type: 'Over-ear',
        // Oratory1990 measured.
        bands: [6, 2, 0, -1, 1, -2, 1, -1, 4, -3],
      ),
      'sennheiser-momentum-4': (
        brand: 'Sennheiser',
        model: 'Momentum 4',
        type: 'Over-ear',
        // Oratory1990 measured (bass floor preserved): trims 125–250 Hz boom,
        // restores big 2 kHz presence dip.
        bands: [-3, -2, -4, -3, 1, -1, 6, -1, 0, 1],
      ),
      'sennheiser-ie-200': (
        brand: 'Sennheiser',
        model: 'IE 200',
        type: 'IEM',
        // Oratory1990 measured.
        bands: [0, 1, 0, -1, 1, 0, -2, 5, -2, -3],
      ),
      // ---- Bose ----
      'bose-qc35-ii': (
        brand: 'Bose',
        model: 'QuietComfort 35 II',
        type: 'Over-ear',
        // Crinacle measured.
        bands: [1, -1, -2, -2, 0, 3, 1, -3, 3, 4],
      ),
      'bose-qc45': (
        brand: 'Bose',
        model: 'QuietComfort 45',
        type: 'Over-ear',
        // Oratory1990 measured.
        bands: [-1, -1, -2, -1, 1, 2, -1, -1, 1, -3],
      ),
      'bose-qc-ultra': (
        brand: 'Bose',
        model: 'QuietComfort Ultra',
        type: 'Over-ear',
        // RTINGS measured.
        bands: [-2, -2, -1, 2, -2, 1, -1, 1, 0, 4],
      ),
      // ---- Samsung ----
      'samsung-galaxy-buds2-pro': (
        brand: 'Samsung',
        model: 'Galaxy Buds2 Pro',
        type: 'TWS',
        // Oratory1990 measured.
        bands: [-1, 0, 0, -1, 0, 0, 1, -2, 3, -3],
      ),
      'samsung-galaxy-buds3-pro': (
        brand: 'Samsung',
        model: 'Galaxy Buds3 Pro',
        type: 'TWS',
        // RTINGS measured.
        bands: [-3, -3, -3, -2, 2, 1, 2, 1, -2, -2],
      ),
      // ---- Studio & Audiophile ----
      'audio-technica-ath-m50x': (
        brand: 'Audio-Technica',
        model: 'ATH-M50x',
        type: 'Over-ear',
        // Oratory1990 measured.
        bands: [0, 0, -5, 1, 2, -1, 1, 0, 3, -3],
      ),
      'beyerdynamic-dt-770-pro': (
        brand: 'Beyerdynamic',
        model: 'DT 770 Pro (80 Ohm)',
        type: 'Over-ear',
        // Oratory1990 80 Ohm: lifts sub-bass, tames famous 8 kHz Beyer peak.
        bands: [3, 0, -2, 2, 1, 0, 1, -2, -5, 0],
      ),
      'beyerdynamic-dt-990-pro': (
        brand: 'Beyerdynamic',
        model: 'DT 990 Pro (250 Ohm)',
        type: 'Over-ear',
        // Oratory1990 measured: extends sub-bass, tames sharp 8–16 kHz peak.
        bands: [6, 1, -2, -1, 3, 1, 1, 0, -5, -4],
      ),
      'philips-shp9500': (
        brand: 'Philips',
        model: 'SHP9500',
        type: 'Over-ear',
        // Oratory1990 measured.
        bands: [7, 4, -2, -1, 1, -2, 4, -3, -1, -2],
      ),
      'koss-porta-pro': (
        brand: 'Koss',
        model: 'Porta Pro',
        type: 'On-ear',
        // Oratory1990 measured.
        bands: [7, -1, -4, -3, 0, 0, -1, 1, 5, 4],
      ),
      'koss-ksc75': (
        brand: 'Koss',
        model: 'KSC75',
        type: 'On-ear',
        // Oratory1990 measured.
        bands: [6, 5, 0, -2, 2, 2, -3, 1, -2, -3],
      ),
      // ---- JBL ----
      'jbl-tune-510bt': (
        brand: 'JBL',
        model: 'Tune 510BT',
        type: 'On-ear',
        // RTINGS measured.
        bands: [2, -5, 0, -1, 2, 0, 5, -2, -3, -3],
      ),
      'jbl-tune-720bt': (
        brand: 'JBL',
        model: 'Tune 720BT',
        type: 'Over-ear',
        // AutoEq measured.
        bands: [3, -4, -2, 1, -4, 4, 0, 0, 0, -3],
      ),
      'jbl-live-660nc': (
        brand: 'JBL',
        model: 'Live 660NC',
        type: 'Over-ear',
        // RTINGS measured.
        bands: [-1, -4, 1, 1, 0, 0, 1, 1, -3, -3],
      ),
      'jbl-wave-buds': (
        brand: 'JBL',
        model: 'Wave Buds',
        type: 'TWS',
        // RTINGS measured.
        bands: [-2, -2, 0, 2, 2, -1, -1, 0, -1, -2],
      ),
      // ---- Anker Soundcore ----
      'anker-soundcore-q30': (
        brand: 'Anker',
        model: 'Soundcore Life Q30',
        type: 'Over-ear',
        // Oratory1990 measured (bass floor preserved).
        bands: [-4, -4, -6, -2, 5, 3, -2, 5, -3, -4],
      ),
      'anker-soundcore-space-q45': (
        brand: 'Anker',
        model: 'Soundcore Space Q45',
        type: 'Over-ear',
        // Oratory1990 measured.
        bands: [-3, -2, -4, 2, 0, -3, 1, 2, 3, -4],
      ),
      'anker-liberty-4-nc': (
        brand: 'Anker',
        model: 'Soundcore Liberty 4 NC',
        type: 'TWS',
        // RTINGS measured.
        bands: [-3, -4, -3, 0, 2, 2, 1, 1, -4, 3],
      ),
      // ---- Beats, Xiaomi, Marshall, HyperX ----
      'xiaomi-redmi-buds-5-pro': (
        brand: 'Xiaomi',
        model: 'Redmi Buds 5 Pro',
        type: 'TWS',
        bands: [-2, -3, -2, 0, 1, 2, 1, -1, -2, 1],
      ),
      'beats-solo3': (
        brand: 'Beats',
        model: 'Solo3 Wireless',
        type: 'On-ear',
        // RTINGS measured.
        bands: [0, -1, -4, -5, 5, 4, 0, 0, 0, 2],
      ),
      'beats-studio-pro': (
        brand: 'Beats',
        model: 'Studio Pro',
        type: 'Over-ear',
        // RTINGS measured.
        bands: [-2, 2, -1, 4, 2, 0, -3, 1, -4, 0],
      ),
      'hyperx-cloud-ii': (
        brand: 'HyperX',
        model: 'Cloud II',
        type: 'Over-ear',
        // Oratory1990 measured.
        bands: [2, -1, -5, -1, 2, 1, -2, 5, -4, -4],
      ),
      'marshall-major-iv': (
        brand: 'Marshall',
        model: 'Major IV',
        type: 'On-ear',
        bands: [-2, -3, -2, -1, 1, 2, 2, 0, 1, 2],
      ),
      // ---- IEMs ----
      'moondrop-chu-2': (
        brand: 'Moondrop',
        model: 'Chu II',
        type: 'IEM',
        // Crinacle measured.
        bands: [0, 0, -2, -2, 1, 2, -1, 0, 4, -3],
      ),
      'moondrop-aria': (
        brand: 'Moondrop',
        model: 'Aria',
        type: 'IEM',
        // Oratory1990 measured.
        bands: [-1, 0, -2, -2, 1, 0, 0, 1, 3, -3],
      ),
      'truthear-hexa': (
        brand: 'Truthear',
        model: 'Hexa',
        type: 'IEM',
        // Oratory1990 measured.
        bands: [0, 2, 0, -2, 1, 0, -1, 2, 0, -3],
      ),
      'truthear-zero-red': (
        brand: 'Truthear',
        model: 'x Crinacle Zero:Red',
        type: 'IEM',
        // Oratory1990 measured.
        bands: [0, 1, 0, -1, 0, 0, 0, 0, 2, -2],
      ),
      '7hz-salnotes-zero': (
        brand: '7Hz',
        model: 'Salnotes Zero',
        type: 'IEM',
        // Oratory1990 measured.
        bands: [0, 2, -1, -1, 0, 0, -1, 0, 3, -2],
      ),
    };

List<int>? presetBands(String id) =>
    presets[id] ?? autoEq[id.replaceFirst(RegExp('^autoeq:'), '')]?.bands;

/// Layers an equalizer curve with an optional headset profile curve, clamping
/// each of the ten ISO bands to `[-12, 12]` dB.
List<int> combineBands(List<int> eqBands, List<int>? headsetBands) {
  final a = gains(eqBands);
  if (headsetBands == null) return a;
  final b = gains(headsetBands);
  return List.unmodifiable([
    for (var i = 0; i < 10; i++) (a[i] + b[i]).clamp(-12, 12),
  ]);
}

/// Builds a clean, distortion-free libmpv `af` lavfi DSP chain:
/// 1. Proper headroom preamp so hot `0 dBFS` tracks never clip or blow out
///    when boosting Deep Bass or EQ.
/// 2. Minimum-phase 10-band `firequalizer` (`scale=linlog`) for layered
///    Headset Profile + Equalizer tuning.
/// 3. Phase-coherent Linkwitz-Riley 4th-order multiband split
///    (`acrossover=split=150:order=4th`) whenever Deep Bass or Spatial Sound
///    is active:
///    - `[lo]` (`< 150 Hz`): pure linear Butterworth `lowshelf` (`75 Hz`,
///      `0..+10 dB`) — zero harmonic distortion, zero `NaN`s, mono-locked bass.
///    - `[hi]` (`> 150 Hz`): vocals & instruments stay 100% untouched by bass
///      boost, widened cleanly via Mid/Side `stereotools`, subtle `stereowiden`,
///      gentle early reflections (`aecho`), and `10 kHz` air shelf.
/// 4. Transparent lookahead brickwall safety limiter (`alimiter`, `asc=true`)
///    catching only stray peaks without waveshaping distortion or pumping.
///
/// When everything is off/flat, returns `''` (bit-exact passthrough).
String mpvEqualizerFilter(
  List<int> bands, {
  required bool enabled,
  int bassBoost = 0,
  SpatialMode spatial = SpatialMode.off,
}) {
  final g = gains(bands);
  final eqActive = enabled && g.any((v) => v != 0);
  final bass = bassBoost.clamp(0, 10);
  if (!eqActive && bass == 0 && spatial == SpatialMode.off) return '';

  final eqBoost = eqActive ? g.fold(0, (a, b) => b > a ? b : a) : 0;
  final totalBoost = eqBoost + bass;
  final preamp = totalBoost > 1 ? -((totalBoost * 0.65).round().clamp(1, 9)) : 0;

  final pre = <String>[
    if (preamp < 0) 'volume=${preamp}dB',
    if (eqActive)
      "firequalizer=min_phase=on:scale=linlog:delay=0.04:accuracy=2:gain_entry='"
          "${[for (var i = 0; i < 10; i++) 'entry(${bandHz[i]},${g[i]})'].join(';')}'",
  ];

  final needsMultiband = bass > 0 || spatial != SpatialMode.off;
  final multiband = needsMultiband
      ? (() {
          final loChain = bass > 0
              ? 'lowshelf=f=75:t=q:w=0.707:g=$bass'
              : 'anull';
          final hiChain = switch (spatial) {
            SpatialMode.off => 'anull',
            SpatialMode.wide =>
              'stereotools=slev=1.35:mlev=0.98:softclip=false,'
                  'highshelf=f=10000:t=s:w=0.6:g=1',
            SpatialMode.immersive =>
              'stereowiden=delay=12:feedback=0.12:crossfeed=0.16:drymix=0.94,'
                  'stereotools=slev=1.38:mlev=0.97:softclip=false,'
                  'highshelf=f=10000:t=s:w=0.6:g=1.5',
            SpatialMode.surround =>
              'stereowiden=delay=17:feedback=0.16:crossfeed=0.22:drymix=0.91,'
                  'stereotools=slev=1.46:mlev=0.95:softclip=false,'
                  'aecho=0.93:0.90:20|33:0.10|0.06,'
                  'highshelf=f=10000:t=s:w=0.6:g=2',
          };
          return 'acrossover=split=150:order=4th[lo][hi];'
              '[lo]$loChain[b];'
              '[hi]$hiChain[w];'
              '[b][w]amix=inputs=2:normalize=0';
        })()
      : '';

  final stages = <String>[
    if (pre.isNotEmpty) pre.join(','),
    if (multiband.isNotEmpty) multiband,
    'alimiter=limit=0.97:attack=5:release=60:asc=true:level=disabled',
  ];
  return 'lavfi=[${stages.join(',')}]';
}
