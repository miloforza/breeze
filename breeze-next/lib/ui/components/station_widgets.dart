import 'dart:async';
import 'package:flutter/material.dart';
import 'glass_menu.dart';
import '../state/ui_controller.dart';
import '../../src/lyrics.dart' show foldAccents;
import '../../src/json.dart';
import '../../src/models.dart';
import '../../src/radio.dart';
import '../i18n/genre_names.dart';
import '../i18n/i18n.dart';
import '../state/breeze_scope.dart';
import '../state/radio_state.dart';
import '../theme/breeze_brand.dart';
import '../theme/tokens.dart';
import 'artwork_box.dart';
import 'context_menu.dart';

/// The name of a country in the language of the app.
String countryName(String code) => code == BreezeRadio.world
    ? t('Worldwide')
    : t(radioCountries.where((c) => c.$1 == code).firstOrNull?.$2 ?? code);

/// Where a station is and what it plays, in one line.
String stationDetails(Track station, {bool country = true}) {
  final radio = station.radio ?? const {}, code = '${radio['country'] ?? ''}';
  final kbps = integer(radio['bitrate']);
  return [
    if (country && code.isNotEmpty) countryName(code),
    if ('${radio['tags'] ?? ''}'.isNotEmpty) '${radio['tags']}',
    if (radio['custom'] == true) Uri.parse(station.url).host,
    if (kbps > 0) '$kbps kbps',
  ].join(' · ');
}

/// LIVE, where a song would show how much of it is left.
class BreezeLiveBadge extends StatelessWidget {
  final double size;
  const BreezeLiveBadge({super.key, this.size = 11});

  @override
  Widget build(BuildContext context) => Container(
    key: const ValueKey('live-badge'),
    padding: EdgeInsets.symmetric(horizontal: size * 0.75, vertical: size / 4),
    decoration: BoxDecoration(
      color: const Color(0xFFD92D3A),
      borderRadius: BorderRadius.circular(99),
    ),
    child: Text(
      t('LIVE'),
      maxLines: 1,
      style: TextStyle(
        color: Colors.white,
        fontSize: size,
        height: 1.25,
        fontWeight: FontWeight.w800,
        letterSpacing: 0.6,
      ),
    ),
  );
}

/// Takes the place of the scrubber while a station is on: nothing to seek in,
/// and no invented length.
class BreezeLiveBar extends StatelessWidget {
  final double size;
  const BreezeLiveBar({super.key, this.size = 11});

  @override
  Widget build(BuildContext context) {
    final ui = BreezeScope.of(context), palette = ui.palette;
    final track = ui.currentTrack;
    final code = '${track?.radio?['country'] ?? ''}';
    return Row(
      key: const ValueKey('live-bar'),
      children: [
        BreezeLiveBadge(size: size),
        SizedBox(width: size),
        Expanded(
          child: Text(
            code.isEmpty ? t('Live radio') : countryName(code),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(color: palette.inkMuted, fontSize: size + 1),
          ),
        ),
      ],
    );
  }
}

/// One station in a list: logo, name, what it plays and a heart.
class StationRow extends StatelessWidget {
  final Track station;
  final List<Track> among;
  final bool loadNetworkImage, showCountry;
  const StationRow({
    super.key,
    required this.station,
    required this.among,
    this.loadNetworkImage = true,
    this.showCountry = true,
  });

  @override
  Widget build(BuildContext context) {
    final ui = BreezeScope.of(context), palette = ui.palette;
    final on = ui.currentTrack?.id == station.id;
    final favorite = ui.isFavoriteStation(station);
    final details = stationDetails(station, country: showCountry);
    return SongMenuArea(
      track: station,
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          key: ValueKey('station-${station.id}'),
          borderRadius: BorderRadius.circular(14),
          onTap: () => on
              ? unawaited(ui.togglePlayPause())
              : unawaited(ui.playTrack(station, contextTracks: among)),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
            child: Row(
              children: [
                BreezeArtworkBox(
                  track: station,
                  size: 48,
                  borderRadius: 11,
                  loadNetworkImage: loadNetworkImage,
                  overlay: on
                      ? ColoredBox(
                          color: Colors.black.withValues(alpha: 0.42),
                          child: Center(
                            child: BreezeSoundwaveBadge(
                              playing: ui.isPlaying,
                              size: 24,
                            ),
                          ),
                        )
                      : null,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        station.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: on ? palette.accent : palette.ink,
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      if (details.isNotEmpty)
                        Text(
                          details,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: palette.inkMuted,
                            fontSize: 12,
                          ),
                        ),
                    ],
                  ),
                ),
                IconButton(
                  key: ValueKey('favorite-${station.id}'),
                  onPressed: () => ui.toggleFavoriteStation(station),
                  icon: Icon(
                    favorite
                        ? Icons.favorite_rounded
                        : Icons.favorite_border_rounded,
                    size: 20,
                    color: favorite ? palette.likePink : palette.inkMuted,
                  ),
                  tooltip: favorite
                      ? t('Remove from favorites')
                      : t('Add to favorites'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// A station as a big logo with its name under it.
class StationTile extends StatelessWidget {
  final Track station;
  final List<Track> among;
  final bool loadNetworkImage;
  const StationTile({
    super.key,
    required this.station,
    required this.among,
    this.loadNetworkImage = true,
  });

  @override
  Widget build(BuildContext context) {
    final ui = BreezeScope.of(context), palette = ui.palette;
    final on = ui.currentTrack?.id == station.id;
    return SongMenuArea(
      track: station,
      child: InkWell(
        key: ValueKey('station-${station.id}'),
        borderRadius: BorderRadius.circular(16),
        onTap: () => on
            ? unawaited(ui.togglePlayPause())
            : unawaited(ui.playTrack(station, contextTracks: among)),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: BreezeArtworkBox(
                track: station,
                borderRadius: 16,
                loadNetworkImage: loadNetworkImage,
                decodeHeight: 360,
                overlay: on
                    ? ColoredBox(
                        color: Colors.black.withValues(alpha: 0.42),
                        child: Center(
                          child: BreezeSoundwaveBadge(
                            playing: ui.isPlaying,
                            size: 34,
                          ),
                        ),
                      )
                    : null,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              station.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: on ? palette.accent : palette.ink,
                fontSize: 12,
                height: 1.35,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// A station of one's own: any stream address, kept as a favourite.
class CustomStationSheet extends StatefulWidget {
  const CustomStationSheet({super.key});

  @override
  State<CustomStationSheet> createState() => _CustomStationSheetState();
}

class _CustomStationSheetState extends State<CustomStationSheet> {
  final _url = TextEditingController(), _name = TextEditingController();
  String? _problem;

  @override
  void dispose() {
    _url.dispose();
    _name.dispose();
    super.dispose();
  }

  void _add() {
    final ui = BreezeScope.of(context);
    final problem = ui.addCustomStation(_url.text, name: _name.text);
    if (problem == null) return ui.closeSheet();
    setState(() => _problem = problem);
  }

  @override
  Widget build(BuildContext context) {
    final BreezePalette palette = BreezeScope.of(context).palette;
    Widget field(String id, TextEditingController text, String hint) =>
        TextField(
          key: ValueKey(id),
          controller: text,
          keyboardType: id == 'station-url' ? TextInputType.url : null,
          autocorrect: false,
          onSubmitted: (_) => _add(),
          style: TextStyle(color: palette.ink, fontSize: 14),
          decoration: InputDecoration(
            hintText: hint,
            hintStyle: TextStyle(color: palette.inkMuted),
            isDense: true,
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
          ),
        );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          t('Paste the address of a live stream: MP3, AAC, OGG or M3U8.'),
          style: TextStyle(color: palette.inkMuted, fontSize: 13),
        ),
        const SizedBox(height: 12),
        field('station-url', _url, 'https://…'),
        const SizedBox(height: 8),
        field('station-name', _name, t('Name (optional)')),
        if (_problem case final text?) ...[
          const SizedBox(height: 8),
          Text(
            text,
            key: const ValueKey('station-problem'),
            style: TextStyle(color: palette.likePink, fontSize: 12.5),
          ),
        ],
        const SizedBox(height: 12),
        FilledButton(
          key: const ValueKey('station-add'),
          onPressed: _add,
          style: FilledButton.styleFrom(
            backgroundColor: palette.accent,
            foregroundColor: palette.accentInk,
          ),
          child: Text(t('Play and save')),
        ),
      ],
    );
  }
}

/// Where the stations come from.
class StationCountryMenu extends StatelessWidget {
  final bool expand;
  const StationCountryMenu({super.key, this.expand = false});

  @override
  Widget build(BuildContext context) {
    final ui = BreezeScope.of(context);
    final countries = [
      for (final (code, name) in radioCountries) (code, t(name)),
    ]..sort((a, b) => foldAccents(a.$2).compareTo(foldAccents(b.$2)));
    return BreezeGlassMenu<String>(
      key: const ValueKey('radio-country'),
      label: t('Country'),
      expand: expand,
      options: [
        (
          value: BreezeRadio.world,
          label: t('Worldwide'),
          id: 'radio-country-world',
        ),
        for (final (code, name) in countries)
          (value: code, label: name, id: 'radio-country-$code'),
      ],
      selected: ui.radioCountry,
      onSelected: ui.setRadioCountry,
    );
  }
}

class StationGenreMenu extends StatelessWidget {
  final bool expand;
  const StationGenreMenu({super.key, this.expand = false});

  @override
  Widget build(BuildContext context) {
    final ui = BreezeScope.of(context);
    return BreezeGlassMenu<String>(
      key: const ValueKey('radio-genre'),
      label: t('Genre'),
      expand: expand,
      options: [
        (value: '', label: t('All genres'), id: 'radio-genre-all'),
        for (final (id, name) in radioTags)
          (value: id, label: genreName(name), id: 'radio-genre-$id'),
      ],
      selected: ui.radioTag,
      onSelected: ui.setRadioTag,
    );
  }
}

/// What the phone keeps out of the way: country, genre and a stream address.
class StationFilterSheet extends StatelessWidget {
  const StationFilterSheet({super.key});

  @override
  Widget build(BuildContext context) {
    final ui = BreezeScope.of(context), palette = ui.palette;
    Widget row(String label, Widget menu) => Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Row(
        children: [
          SizedBox(
            width: 84,
            child: Text(
              label,
              style: TextStyle(color: palette.inkMuted, fontSize: 14),
            ),
          ),
          Expanded(child: menu),
        ],
      ),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        row(t('Country'), const StationCountryMenu(expand: true)),
        row(t('Genre'), const StationGenreMenu(expand: true)),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            key: const ValueKey('radio-custom'),
            onPressed: () => ui.openSheet(BreezeSheetType.station),
            icon: const Icon(Icons.add_link_rounded, size: 19),
            label: Text(t('Add a stream address')),
          ),
        ),
      ],
    );
  }
}
