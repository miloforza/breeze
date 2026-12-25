import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import '../../src/models.dart';
import '../../src/radio.dart';
import '../components/artwork_box.dart';
import '../components/catalog_widgets.dart' show CatalogStatus;
import '../components/context_menu.dart';
import '../components/genre_card.dart';
import '../components/phone_header.dart';
import '../components/station_widgets.dart';
import '../i18n/genre_names.dart';
import '../i18n/i18n.dart';
import '../state/breeze_scope.dart';
import '../state/radio_state.dart';
import '../state/ui_controller.dart';

/// Live radio: stations of a country or genre, favourites, a search of its
/// own and any stream address.
class BreezeRadioScreen extends StatefulWidget {
  final bool wide;
  final double bottomInset;
  final bool loadNetworkImage;

  const BreezeRadioScreen({
    super.key,
    required this.wide,
    required this.bottomInset,
    this.loadNetworkImage = true,
  });

  @override
  State<BreezeRadioScreen> createState() => _BreezeRadioScreenState();
}

class _BreezeRadioScreenState extends State<BreezeRadioScreen> {
  final _text = TextEditingController();
  final _scroll = ScrollController();
  String _shown = '', _view = '||false';

  /// How many stations the phone's front page shows: three rows of three.
  static const _tiles = 9;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final ui = BreezeScope.of(context);
    // The Search page may have sent a name here.
    if (ui.radioName != _shown) {
      _shown = ui.radioName;
      if (_text.text.trim() != _shown) _text.text = _shown;
    }
    if (ui.route == BreezeRoute.radio) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) ui.openRadio();
      });
    }
  }

  @override
  void dispose() {
    _text.dispose();
    _scroll.dispose();
    super.dispose();
  }

  Widget _heading(BuildContext context, String text) => Text(
    text,
    style: TextStyle(
      color: BreezeScope.of(context).palette.ink,
      fontSize: 17,
      fontWeight: FontWeight.w800,
      letterSpacing: -0.3,
    ),
  );

  Widget _shelf(
    BreezeUiController ui,
    String id,
    String title,
    List<Track> of, {
    double size = 88,
  }) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _heading(context, title),
          const SizedBox(height: 10),
          SizedBox(
            height: size + 40,
            child: ListView.separated(
              key: ValueKey(id),
              scrollDirection: Axis.horizontal,
              itemCount: of.length,
              separatorBuilder: (_, _) => const SizedBox(width: 14),
              itemBuilder: (context, i) => SongMenuArea(
                track: of[i],
                child: InkWell(
                  key: ValueKey('$id-${of[i].id}'),
                  borderRadius: BorderRadius.circular(14),
                  onTap: () =>
                      unawaited(ui.playTrack(of[i], contextTracks: of)),
                  child: SizedBox(
                    width: size + 4,
                    child: Column(
                      children: [
                        BreezeArtworkBox(
                          track: of[i],
                          size: size,
                          borderRadius: size * 0.2,
                          loadNetworkImage: widget.loadNetworkImage,
                        ),
                        const SizedBox(height: 6),
                        Text(
                          of[i].title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(color: ui.palette.ink, fontSize: 12),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: 14),
        ],
      );

  /// What there is to say when the list is missing or old.
  List<Widget> _status(BreezeUiController ui) => [
    if (ui.radioSaved)
      Padding(
        padding: const EdgeInsets.only(top: 4),
        child: Text(
          t('No connection to the radio directory. These are from last time.'),
          key: const ValueKey('radio-saved'),
          style: TextStyle(color: ui.palette.inkMuted, fontSize: 12.5),
        ),
      ),
    const SizedBox(height: 8),
    if (ui.radioLoading && ui.stations.isEmpty || ui.radioError != null)
      CatalogStatus(
        loading: ui.radioLoading,
        error: ui.radioError == null
            ? null
            : t('Could not reach the radio directory.'),
        onRetry: () => unawaited(ui.loadStations()),
      )
    else if (ui.stations.isEmpty)
      Text(
        t('No stations found.'),
        key: const ValueKey('radio-empty'),
        style: TextStyle(color: ui.palette.inkMuted, fontSize: 13),
      ),
  ];

  /// The phone's page. Its front has your stations, the first few of the
  /// country as big logos and the genres; a search, a genre or the whole list
  /// takes its place, and Back returns.
  Widget _phone(
    BreezeUiController ui,
    Widget field,
    VoidCallback filter,
    String? tag,
    String where,
  ) {
    final palette = ui.palette, stations = ui.stations, name = ui.radioName;
    final everywhere = ui.radioCountry == BreezeRadio.world;
    final front = name.isEmpty && tag == null && !ui.radioAll;
    final view = '$name|$tag|${ui.radioAll}';
    if (view != _view) {
      _view = view;
      // A genre is pressed far down the page; its stations start at the top.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_scroll.hasClients) _scroll.jumpTo(0);
      });
    }
    final yours = [
      ...ui.favoriteStations,
      for (final s in ui.recentStations)
        if (!ui.isFavoriteStation(s)) s,
    ];
    final title = name.isNotEmpty
        ? t('Stations named “{name}”', {'name': name})
        : tag != null
        ? '${genreName(tag)} · $where'
        : everywhere
        ? t('Top worldwide')
        : t('Top in {country}', {'country': where});
    const sides = EdgeInsets.symmetric(horizontal: 16);
    return CustomScrollView(
      key: const ValueKey('radio-scroll'),
      controller: _scroll,
      slivers: [
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
          sliver: SliverList.list(
            children: [
              BreezePhoneHeader(loadNetworkImage: widget.loadNetworkImage),
              if (ui.radioLooking)
                field
              else
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        t('Live radio'),
                        style: Theme.of(context).textTheme.headlineMedium,
                      ),
                    ),
                    IconButton(
                      key: const ValueKey('radio-look'),
                      onPressed: ui.lookForStations,
                      icon: Icon(Icons.search_rounded, color: palette.ink),
                      tooltip: t('Search radio stations'),
                    ),
                  ],
                ),
              const SizedBox(height: 12),
              if (front && !ui.radioLooking && yours.isNotEmpty)
                _shelf(ui, 'radio-yours', t('Your stations'), yours, size: 64),
              Row(
                children: [
                  if (!front && name.isEmpty)
                    IconButton(
                      key: const ValueKey('radio-back'),
                      onPressed: ui.radioBack,
                      visualDensity: VisualDensity.compact,
                      icon: Icon(
                        Icons.arrow_back_rounded,
                        color: palette.ink,
                        size: 21,
                      ),
                      tooltip: t('Back'),
                    ),
                  Expanded(
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: name.isNotEmpty
                          ? _heading(context, title)
                          : InkWell(
                              key: const ValueKey('radio-filter-heading'),
                              borderRadius: BorderRadius.circular(8),
                              onTap: filter,
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  vertical: 6,
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Flexible(child: _heading(context, title)),
                                    Icon(
                                      Icons.expand_more_rounded,
                                      color: palette.inkMuted,
                                      size: 20,
                                    ),
                                  ],
                                ),
                              ),
                            ),
                    ),
                  ),
                  if (front && stations.length > _tiles)
                    TextButton(
                      key: const ValueKey('radio-all'),
                      onPressed: ui.showAllStations,
                      child: Text(t('See all')),
                    ),
                ],
              ),
              ..._status(ui),
            ],
          ),
        ),
        if (front) ...[
          SliverPadding(
            padding: sides,
            sliver: SliverGrid.builder(
              gridDelegate: _TileGrid(
                text: MediaQuery.textScalerOf(context).scale(12) * 1.35 + 8,
              ),
              itemCount: stations.length.clamp(0, _tiles),
              itemBuilder: (context, i) => StationTile(
                station: stations[i],
                among: stations,
                loadNetworkImage: widget.loadNetworkImage,
              ),
            ),
          ),
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(16, 22, 16, 12),
            sliver: SliverToBoxAdapter(child: _heading(context, t('By genre'))),
          ),
          SliverPadding(
            padding: sides,
            sliver: SliverGrid.builder(
              gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 2,
                mainAxisSpacing: 12,
                crossAxisSpacing: 12,
                childAspectRatio: 1.75,
              ),
              itemCount: radioTags.length,
              itemBuilder: (context, i) {
                final (id, label) = radioTags[i];
                return GenreTile(
                  id: 'radio-card-$id',
                  title: genreName(label),
                  art: genreArt(label),
                  onTap: () => ui.setRadioTag(id),
                );
              },
            ),
          ),
        ] else
          SliverPadding(
            padding: const EdgeInsets.symmetric(horizontal: 10),
            sliver: SliverFixedExtentList.builder(
              itemExtent: 62,
              itemCount: stations.length,
              itemBuilder: (context, i) => StationRow(
                station: stations[i],
                among: stations,
                showCountry: name.isNotEmpty || everywhere,
                loadNetworkImage: widget.loadNetworkImage,
              ),
            ),
          ),
        SliverToBoxAdapter(child: SizedBox(height: widget.bottomInset + 24)),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final ui = BreezeScope.of(context), palette = ui.palette;
    final wide = widget.wide;
    final stations = ui.stations, name = ui.radioName;
    final tag = radioTags.where((g) => g.$1 == ui.radioTag).firstOrNull?.$2;
    final where = countryName(ui.radioCountry);
    final title = name.isNotEmpty
        ? t('Stations named “{name}”', {'name': name})
        : tag != null
        ? '${genreName(tag)} · $where'
        : ui.radioCountry == BreezeRadio.world
        ? t('Top stations worldwide')
        : t('Top stations in {country}', {'country': where});
    void filter() {
      FocusManager.instance.primaryFocus?.unfocus();
      ui.openSheet(BreezeSheetType.stationFilter);
    }

    final field = TextField(
              key: const ValueKey('radio-search'),
              controller: _text,
              autofocus: !wide && name.isEmpty,
              onChanged: ui.searchStations,
              onSubmitted: (s) => ui.searchStations(s, now: true),
              style: TextStyle(color: palette.ink, fontSize: 14),
              decoration: InputDecoration(
                hintText: t('Search radio stations'),
                hintStyle: TextStyle(color: palette.inkMuted),
                prefixIcon: Icon(Icons.radio_rounded, color: palette.inkMuted),
                suffixIcon: name.isEmpty && wide
                    ? null
                    : Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (name.isNotEmpty || !wide)
                            IconButton(
                              key: const ValueKey('radio-search-clear'),
                              onPressed: () {
                                _text.clear();
                                wide
                                    ? ui.searchStations('', now: true)
                                    : ui.radioBack();
                              },
                              icon: Icon(
                                Icons.close_rounded,
                                color: palette.inkMuted,
                              ),
                              tooltip: t('Clear search'),
                            ),
                          if (!wide)
                            IconButton(
                              key: const ValueKey('radio-filter'),
                              onPressed: filter,
                              icon: Icon(
                                Icons.tune_rounded,
                                color: tag == null
                                    ? palette.inkMuted
                                    : palette.accent,
                              ),
                              tooltip: t('Filter stations'),
                            ),
                        ],
                      ),
                isDense: true,
                filled: true,
                fillColor: palette.surfaceElevated,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(14),
                ),
              ),
            );
    if (!wide) return _phone(ui, field, filter, tag, where);

    final head = <Widget>[
      Text(t('Live radio'), style: Theme.of(context).textTheme.headlineMedium),
      const SizedBox(height: 12),
      Row(
        children: [
          Expanded(child: field),
          const SizedBox(width: 6),
          IconButton(
            key: const ValueKey('radio-custom'),
            onPressed: () => ui.openSheet(BreezeSheetType.station),
            icon: Icon(Icons.add_link_rounded, color: palette.ink),
            tooltip: t('Add a stream address'),
          ),
        ],
      ),
      const SizedBox(height: 12),
      const Wrap(
        spacing: 10,
        runSpacing: 8,
        children: [StationCountryMenu(), StationGenreMenu()],
      ),
      const SizedBox(height: 18),
      if (name.isEmpty && ui.favoriteStations.isNotEmpty)
        _shelf(ui, 'radio-favorites', t('Favorites'), ui.favoriteStations),
      if (name.isEmpty && ui.recentStations.isNotEmpty)
        _shelf(ui, 'radio-recent', t('Recently played'), ui.recentStations),
      _heading(context, title),
      ..._status(ui),
    ];

    return CustomScrollView(
      key: const ValueKey('radio-scroll'),
      slivers: [
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(28, 20, 28, 0),
          sliver: SliverList.list(children: head),
        ),
        SliverPadding(
          padding: EdgeInsets.fromLTRB(22, 0, 22, widget.bottomInset + 24),
          sliver: SliverGrid.builder(
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 2,
              mainAxisExtent: 62,
              crossAxisSpacing: 8,
            ),
            itemCount: stations.length,
            itemBuilder: (context, i) => StationRow(
              station: stations[i],
              among: stations,
              showCountry:
                  name.isNotEmpty || ui.radioCountry == BreezeRadio.world,
              loadNetworkImage: widget.loadNetworkImage,
            ),
          ),
        ),
      ],
    );
  }
}

/// Three square logos across, each with one line of text under it.
class _TileGrid extends SliverGridDelegate {
  final double text;
  const _TileGrid({required this.text});

  @override
  SliverGridLayout getLayout(SliverConstraints constraints) {
    const gap = 12.0;
    final width = math.max(0.0, (constraints.crossAxisExtent - gap * 2) / 3);
    return SliverGridRegularTileLayout(
      crossAxisCount: 3,
      mainAxisStride: width + text + gap,
      crossAxisStride: width + gap,
      childMainAxisExtent: width + text,
      childCrossAxisExtent: width,
      reverseCrossAxis: false,
    );
  }

  @override
  bool shouldRelayout(_TileGrid old) => old.text != text;
}
