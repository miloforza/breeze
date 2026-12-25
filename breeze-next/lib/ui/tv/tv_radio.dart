import 'dart:async';
import 'package:flutter/material.dart';
import '../../src/lyrics.dart' show foldAccents;
import '../../src/models.dart';
import '../../src/radio.dart';
import '../components/genre_card.dart';
import '../components/station_widgets.dart';
import '../i18n/genre_names.dart';
import '../i18n/i18n.dart';
import '../shells/tv_shell.dart';
import '../state/breeze_scope.dart';
import '../state/radio_state.dart';
import '../state/ui_controller.dart';
import 'tv_browse.dart';
import 'tv_focus.dart';
import 'tv_widgets.dart';

/// Live radio on a television: favourites, a country, genres and stations.
class TvRadio extends StatefulWidget {
  final bool loadNetworkImage;
  const TvRadio({super.key, required this.loadNetworkImage});

  @override
  State<TvRadio> createState() => _TvRadioState();
}

class _TvRadioState extends State<TvRadio> {
  final _text = TextEditingController();
  BreezeTvShellState? _shell;
  late BreezeUiController _ui;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _ui = BreezeScope.of(context);
    _shell = TvShellScope.of(context)..pageBack[BreezeRoute.radio] = _close;
    if (_text.text.trim() != _ui.radioName) _text.text = _ui.radioName;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _ui.openRadio();
    });
  }

  @override
  void dispose() {
    _shell?.pageBack.remove(BreezeRoute.radio);
    _text.dispose();
    super.dispose();
  }

  /// Back leaves a search or a genre first.
  bool _close() {
    if (_ui.radioName.isNotEmpty) {
      _ui.searchStations('', now: true);
      return true;
    }
    if (_ui.radioTag.isNotEmpty) {
      _ui.setRadioTag(_ui.radioTag);
      return true;
    }
    return false;
  }

  Widget _shelf(String id, String title, List<Track> of) => TvShelf(
    title: title,
    count: of.length,
    card: (_, i) => TvCard.track(
      of[i],
      key: ValueKey('tv-$id-${of[i].id}'),
      tag: i == 0 && id == _first ? tvEntry : '',
      among: of,
      ui: _ui,
      loadNetworkImage: widget.loadNetworkImage,
    ),
  );

  /// The shelf a listener lands on.
  String get _first => _ui.favoriteStations.isNotEmpty
      ? 'favorite'
      : _ui.recentStations.isNotEmpty
      ? 'recent'
      : '';

  void _pickCountry() {
    final here = _ui.radioCountry;
    final countries = [
      for (final (code, name) in radioCountries) (code, t(name)),
    ]..sort((a, b) => foldAccents(a.$2).compareTo(foldAccents(b.$2)));
    TvShellScope.of(context).choose(
      TvChoice(t('Country'), [
        for (final (code, name) in [
          (BreezeRadio.world, t('Worldwide')),
          ...countries,
        ])
          (
            id: code,
            label: name,
            selected: code == here,
            run: () => _ui.setRadioCountry(code),
          ),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    final ui = _ui = BreezeScope.of(context);
    final stations = ui.stations, name = ui.radioName;
    final where = countryName(ui.radioCountry);
    final tag = radioTags.where((g) => g.$1 == ui.radioTag).firstOrNull?.$2;
    final rows = <WidgetBuilder>[
      (_) => TvInset(bottom: 18, child: TvText.title(t('Live radio'))),
      if (name.isEmpty && ui.favoriteStations.isNotEmpty)
        (_) => _shelf('favorite', t('Favorites'), ui.favoriteStations),
      if (name.isEmpty && ui.recentStations.isNotEmpty)
        (_) => _shelf('recent', t('Recently played'), ui.recentStations),
      (_) => TvInset(
        bottom: 14,
        child: Row(
          children: [
            TvButton(
              key: const ValueKey('tv-radio-country'),
              tag: _first.isEmpty ? tvEntry : '',
              label: where,
              icon: Icons.public_rounded,
              onSelect: _pickCountry,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: TvField(
                key: const ValueKey('tv-radio-search'),
                controller: _text,
                hint: t('Search radio stations'),
                icon: Icons.search_rounded,
                action: TextInputAction.search,
                onChanged: ui.searchStations,
                onSubmitted: (s) => ui.searchStations(s, now: true),
              ),
            ),
            const SizedBox(width: 12),
            TvIconButton(
              key: const ValueKey('tv-radio-custom'),
              icon: Icons.add_link_rounded,
              label: t('Add a stream address'),
              onSelect: () => ui.openSheet(BreezeSheetType.station),
            ),
          ],
        ),
      ),
      if (name.isEmpty)
        (_) => TvShelf(
          title: t('Genres'),
          height: TvTopic.height,
          count: radioTags.length,
          card: (_, i) {
            final (id, label) = radioTags[i];
            return TvTopic(
              key: ValueKey('tv-radio-tag-$id'),
              title: genreName(label),
              art: genreArt(label),
              color: TvTopic.colors[i % TvTopic.colors.length],
              selected: ui.radioTag == id,
              onSelect: () => ui.setRadioTag(id),
            );
          },
        ),
      (_) => TvInset(
        bottom: 8,
        child: TvText.heading(
          name.isNotEmpty
              ? t('Stations named “{name}”', {'name': name})
              : tag != null
              ? '${genreName(tag)} · $where'
              : ui.radioCountry == BreezeRadio.world
              ? t('Top stations worldwide')
              : t('Top stations in {country}', {'country': where}),
        ),
      ),
      if (ui.radioSaved)
        (_) => TvInset(
          bottom: 8,
          child: TvText.small(
            t('No connection to the radio directory. These are from last time.'),
          ),
        ),
      if (stations.isEmpty)
        (_) => TvStatus(
          loading: ui.radioLoading,
          error: ui.radioError,
          empty: t('No stations found.'),
          onRetry: () => unawaited(ui.loadStations()),
        ),
    ];
    return TvPageList(
      key: const ValueKey('tv-radio'),
      id: 'radio',
      count: rows.length + stations.length,
      builder: (context, i) {
        if (i < rows.length) return rows[i](context);
        final station = stations[i - rows.length];
        final kbps = station.radio?['bitrate'];
        return TvInset(
          child: TvSong(
            key: ValueKey('tv-station-${station.id}'),
            track: station,
            among: stations,
            note: kbps == null ? '' : '$kbps kbps',
            loadNetworkImage: widget.loadNetworkImage,
          ),
        );
      },
    );
  }
}

/// A stream address typed in on the television.
class TvCustomStation extends StatefulWidget {
  const TvCustomStation({super.key});

  @override
  State<TvCustomStation> createState() => _TvCustomStationState();
}

class _TvCustomStationState extends State<TvCustomStation> {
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
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      TvField(
        key: const ValueKey('tv-station-url'),
        tag: tvEntry,
        controller: _url,
        hint: 'https://…',
        icon: Icons.link_rounded,
        keyboard: TextInputType.url,
        action: TextInputAction.next,
      ),
      const SizedBox(height: 10),
      TvField(
        key: const ValueKey('tv-station-name'),
        controller: _name,
        hint: t('Name (optional)'),
        icon: Icons.label_outline_rounded,
      ),
      if (_problem case final text?)
        Padding(
          padding: const EdgeInsets.only(top: 10, left: 8),
          child: TvText.small(text, lines: 3),
        ),
      const SizedBox(height: 14),
      TvButton(
        key: const ValueKey('tv-station-add'),
        label: t('Play and save'),
        icon: Icons.play_arrow_rounded,
        filled: true,
        onSelect: _add,
      ),
    ],
  );
}
