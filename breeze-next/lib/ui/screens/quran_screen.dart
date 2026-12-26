import 'dart:async';
import 'package:flutter/material.dart';
import '../../src/models.dart';
import '../../src/quran.dart';
import '../components/catalog_widgets.dart';
import '../components/glass_menu.dart';
import '../components/phone_header.dart';
import '../i18n/i18n.dart';
import '../state/breeze_scope.dart';
import '../state/ui_controller.dart';

String quranStopTitle(BreezeUiController ui, Track track) {
  final surah = ui.surahOf(track);
  return surah == null ? track.title : '${surah.name} · ${surah.arabic}';
}

String quranStopNote(({Track track, Duration at, int verse}) stop) =>
    stop.verse > 0
    ? t('Verse {number}', {'number': stop.verse})
    : formatDuration(stop.at.inSeconds);

/// The Quran category: today's recitation, a reciter to follow, and every
/// surah. Only reachable once the hidden Categories are unlocked.
class BreezeQuranScreen extends StatefulWidget {
  final bool wide, loadNetworkImage;
  final double bottomInset;

  const BreezeQuranScreen({
    super.key,
    required this.wide,
    required this.bottomInset,
    this.loadNetworkImage = true,
  });

  @override
  State<BreezeQuranScreen> createState() => _BreezeQuranScreenState();
}

class _BreezeQuranScreenState extends State<BreezeQuranScreen> {
  Surah? _surah;
  Reciter? _first;
  List<Track> _found = const [];
  bool _loading = false;
  String? _error;

  Future<void> _open(Surah surah, Reciter? reciter) async {
    final ui = BreezeScope.of(context), browse = ui.onBrowseMode;
    if (browse == null) return;
    setState(() {
      _surah = surah;
      _first = reciter;
      _found = const [];
      _loading = true;
      _error = null;
    });
    try {
      final found = await browse(surahQuery(surah, reciter), 'quran');
      if (!mounted || _surah != surah) return;
      ui.setSurahOf(found, surah);
      setState(() => _found = found);
    } catch (_) {
      if (mounted) setState(() => _error = t('Could not load this page.'));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final ui = BreezeScope.of(context);
    final palette = ui.palette;
    final reciter = reciterById(ui.quranReciter);
    final daily = dailyRecitation(DateTime.now(), ui.quranReciter);
    final side = widget.wide ? 28.0 : 16.0;
    final opened = _surah;
    final muted = TextStyle(color: palette.inkMuted, fontSize: 12.5);

    return CustomScrollView(
      key: const ValueKey('quran-scroll'),
      slivers: [
        SliverPadding(
          padding: EdgeInsets.fromLTRB(side, widget.wide ? 20 : 12, side, 0),
          sliver: SliverList.list(
            children: [
              if (widget.wide) ...[
                Text(
                  t('Quran'),
                  style: Theme.of(context).textTheme.headlineMedium,
                ),
                const SizedBox(height: 12),
              ] else
                BreezePhoneHeader(loadNetworkImage: widget.loadNetworkImage),
              if (opened == null) ...[
                if (ui.quranStop case final stop?) ...[
                  Card(
                    elevation: 0,
                    margin: EdgeInsets.zero,
                    clipBehavior: Clip.antiAlias,
                    color: palette.surface,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(16),
                      side: BorderSide(color: palette.hairline),
                    ),
                    child: ListTile(
                      key: const ValueKey('quran-continue'),
                      leading: Icon(
                        Icons.play_circle_outline_rounded,
                        color: palette.accent,
                      ),
                      title: Text(
                        quranStopTitle(ui, stop.track),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: palette.ink),
                      ),
                      subtitle: Text(
                        '${t('Continue where you stopped')} · ${quranStopNote(stop)}',
                        style: muted,
                      ),
                      onTap: () => unawaited(ui.continueQuran()),
                    ),
                  ),
                  const SizedBox(height: 10),
                ],
                Card(
                  elevation: 0,
                  color: palette.surface,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(16),
                    side: BorderSide(color: palette.hairline),
                  ),
                  child: ListTile(
                    key: const ValueKey('quran-daily'),
                    leading: Icon(Icons.nightlight_outlined, color: palette.accent),
                    title: Text(
                      '${daily.surah.name} · ${daily.surah.arabic}',
                      style: TextStyle(color: palette.ink),
                    ),
                    subtitle: Text(daily.reciter.name, style: muted),
                    trailing: const Icon(Icons.chevron_right_rounded),
                    onTap: () => _open(daily.surah, daily.reciter),
                  ),
                ),
                const SizedBox(height: 14),
                Row(
                  children: [
                    Expanded(child: Text(t('Reciter'), style: muted)),
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 260),
                      child: BreezeGlassMenu<String>(
                        key: const ValueKey('reciter-menu'),
                        label: t('Reciter'),
                        options: [
                          (value: '', label: t('Any reciter'), id: 'reciter-'),
                          for (final r in reciters)
                            (value: r.id, label: r.name, id: 'reciter-${r.id}'),
                        ],
                        selected: ui.quranReciter,
                        onSelected: ui.setQuranReciter,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
              ] else ...[
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: TextButton.icon(
                    key: const ValueKey('quran-back'),
                    onPressed: () => setState(() => _surah = null),
                    icon: const Icon(Icons.arrow_back_rounded),
                    label: Text(t('All surahs')),
                  ),
                ),
                Text(
                  '${opened.name} · ${opened.arabic}',
                  style: TextStyle(
                    color: palette.ink,
                    fontSize: 20,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: 10),
                Text(t('Follow along, word by word'), style: muted),
                for (final r in [
                  ?_first,
                  ...reciters.where((r) => r != _first),
                ])
                  TrackListRow(
                    key: ValueKey('recitation-${r.id}'),
                    track: recitationOf(opened, r),
                    contextTracks: const [],
                    loadNetworkImage: widget.loadNetworkImage,
                    onTap: () => unawaited(
                      ui.playTrack(
                        recitationOf(opened, r),
                        contextTracks: recitationsBy(r),
                      ),
                    ),
                  ),
                const SizedBox(height: 18),
                Text(t('On YouTube, to read at your own pace'), style: muted),
                if (_loading || _error != null)
                  CatalogStatus(
                    loading: _loading,
                    error: _error,
                    onRetry: () => _open(opened, _first),
                  ),
              ],
            ],
          ),
        ),
        SliverPadding(
          padding: EdgeInsets.fromLTRB(side, 0, side, widget.bottomInset + 24),
          sliver: opened != null
              ? SliverList.builder(
                  itemCount: _found.length,
                  itemBuilder: (context, i) => TrackListRow(
                    track: _found[i],
                    contextTracks: _found,
                    loadNetworkImage: widget.loadNetworkImage,
                    onTap: () => unawaited(
                      ui.playTrack(_found[i], contextTracks: _found),
                    ),
                  ),
                )
              : SliverList.builder(
                  itemCount: surahs.length,
                  itemBuilder: (context, i) => ListTile(
                    key: ValueKey('surah-${surahs[i].number}'),
                    contentPadding: EdgeInsets.zero,
                    leading: SizedBox(
                      width: 34,
                      child: Text(
                        '${surahs[i].number}',
                        textAlign: TextAlign.center,
                        style: muted,
                      ),
                    ),
                    title: Text(
                      surahs[i].name,
                      style: TextStyle(color: palette.ink),
                    ),
                    subtitle: Text(
                      t('{count} verses', {'count': surahs[i].verses}),
                      style: muted,
                    ),
                    trailing: Text(
                      surahs[i].arabic,
                      style: TextStyle(color: palette.ink, fontSize: 18),
                    ),
                    onTap: () => _open(surahs[i], reciter),
                  ),
                ),
        ),
      ],
    );
  }
}
