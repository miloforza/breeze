import 'dart:async';
import 'package:flutter/material.dart';
import '../../src/models.dart';
import '../../src/replay.dart';
import '../components/artwork_box.dart';
import '../components/catalog_widgets.dart';
import '../components/glass_menu.dart';
import '../components/share_card.dart';
import '../i18n/i18n.dart';
import '../state/breeze_scope.dart';
import '../state/ui_controller.dart';
import '../theme/ambient_tint.dart';
import '../theme/tokens.dart';

/// `3 h 12 min`, or minutes below an hour.
String listeningTime(num seconds) {
  final minutes = (seconds / 60).round();
  return minutes < 60
      ? t('{count} min', {'count': minutes})
      : t('{hours} h {count} min', {
          'hours': minutes ~/ 60,
          'count': minutes % 60,
        });
}

const _ranges = [
  (ReplayRange.week, 'This Week'),
  (ReplayRange.month, 'This Month'),
  (ReplayRange.year, 'This Year'),
  (ReplayRange.all, 'All Time'),
  (ReplayRange.custom, 'Custom'),
];

class _Header extends StatelessWidget {
  final String title;
  final List<Widget> actions;
  const _Header(this.title, {this.actions = const []});

  @override
  Widget build(BuildContext context) {
    final ui = BreezeScope.of(context);
    return Row(
      children: [
        IconButton(
          key: const ValueKey('page-back'),
          onPressed: ui.handleBack,
          icon: Icon(Icons.arrow_back_ios_new_rounded, color: ui.palette.ink),
          tooltip: t('Back'),
        ),
        Expanded(
          child: Text(
            title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.headlineMedium,
          ),
        ),
        ...actions,
      ],
    );
  }
}

/// Library → Replay: what someone listened to, for any stretch of time.
class BreezeReplayScreen extends StatefulWidget {
  final bool wide, loadNetworkImage;
  final double bottomInset;
  const BreezeReplayScreen({
    super.key,
    required this.wide,
    required this.bottomInset,
    this.loadNetworkImage = true,
  });

  @override
  State<BreezeReplayScreen> createState() => _BreezeReplayScreenState();
}

class _BreezeReplayScreenState extends State<BreezeReplayScreen> {
  ReplayRange _range = ReplayRange.month;
  DateTimeRange? _custom;

  Future<void> _choose(ReplayRange range) async {
    if (range != ReplayRange.custom) return setState(() => _range = range);
    final ui = BreezeScope.of(context);
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final first = ui.replayLog.since ?? today;
    final picked = await showDateRangePicker(
      context: context,
      firstDate: DateTime(first.year, first.month),
      lastDate: today,
      initialDateRange: _custom,
    );
    if (picked == null || !mounted) return;
    setState(() {
      _custom = picked;
      _range = ReplayRange.custom;
    });
  }

  String _name(BuildContext context) {
    if (_range != ReplayRange.custom || _custom == null) {
      return t(_ranges.firstWhere((r) => r.$1 == _range).$2);
    }
    final words = MaterialLocalizations.of(context);
    return '${words.formatShortMonthDay(_custom!.start)} – '
        '${words.formatShortMonthDay(_custom!.end)}';
  }

  @override
  Widget build(BuildContext context) {
    final ui = BreezeScope.of(context);
    final palette = ui.palette;
    // Every page of the app stays alive; only the open one adds things up.
    if (ui.route != BreezeRoute.replay) return const SizedBox.shrink();
    final replay = ui.replay(_range, from: _custom?.start, to: _custom?.end);
    final side = widget.wide ? 28.0 : 16.0;
    if (ui.replayStory && !replay.isEmpty) {
      return ReplayStory(
        replay: replay,
        range: _name(context),
        bottomInset: widget.bottomInset,
        loadNetworkImage: widget.loadNetworkImage,
      );
    }
    final songs = [for (final s in replay.songs.take(25)) s.track];
    Widget heading(String text) => Padding(
      padding: const EdgeInsets.only(top: 22, bottom: 8),
      child: Text(
        text,
        style: TextStyle(
          color: palette.ink,
          fontSize: 19,
          fontWeight: FontWeight.w800,
          letterSpacing: -0.4,
        ),
      ),
    );
    return ListView(
      key: const ValueKey('replay-scroll'),
      padding: EdgeInsets.fromLTRB(
        side,
        widget.wide ? 16 : 8,
        side,
        widget.bottomInset + 24,
      ),
      children: [
        _Header(
          t('Replay'),
          actions: [
            BreezeGlassMenu<ReplayRange>(
              key: const ValueKey('replay-range'),
              label: t('Time range'),
              options: [
                for (final (value, label) in _ranges)
                  (
                    value: value,
                    label: value == ReplayRange.custom && value == _range
                        ? _name(context)
                        : t(label),
                    id: 'replay-${value.name}',
                  ),
              ],
              selected: _range,
              onSelected: (r) => unawaited(_choose(r)),
            ),
          ],
        ),
        const SizedBox(height: 14),
        if (replay.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 28),
            child: Text(
              t('Nothing here yet. Breeze starts counting when you listen, and only on this device.'),
              key: const ValueKey('replay-empty'),
              style: TextStyle(color: palette.inkMuted, fontSize: 14),
            ),
          )
        else ...[
          _Total(
            replay: replay,
            range: _name(context),
            onStory: () => ui.setReplayStory(true),
          ),
          if (replay.artists.isNotEmpty) ...[
            heading(t('Top Artists')),
            _Groups(
              groups: replay.artists,
              round: true,
              loadNetworkImage: widget.loadNetworkImage,
            ),
          ],
          if (replay.albums.isNotEmpty) ...[
            heading(t('Top Albums')),
            _Groups(
              groups: replay.albums,
              round: false,
              loadNetworkImage: widget.loadNetworkImage,
            ),
          ],
          heading(t('Top Songs')),
          for (final (i, s) in replay.songs.take(25).indexed)
            TrackListRow(
              track: s.track,
              contextTracks: songs,
              number: i + 1,
              loadNetworkImage: widget.loadNetworkImage,
              trailingNote: listeningTime(s.seconds),
            ),
        ],
      ],
    );
  }
}

/// Total time, with one bar per day (or per month of a long range).
class _Total extends StatelessWidget {
  final Replay replay;
  final String range;
  final VoidCallback onStory;
  const _Total({
    required this.replay,
    required this.range,
    required this.onStory,
  });

  List<double> get _bars {
    final days = replay.days;
    if (days.length <= 31) return [for (final d in days) d.seconds];
    final months = <int, double>{};
    for (final d in days) {
      final month = d.day.year * 12 + d.day.month;
      months[month] = (months[month] ?? 0) + d.seconds;
    }
    return months.values.toList();
  }

  @override
  Widget build(BuildContext context) {
    final ui = BreezeScope.of(context);
    final palette = ui.palette;
    final bars = _bars;
    final most = bars.fold(0.0, (a, b) => a > b ? a : b);
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: palette.surface,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: palette.hairline),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(range, style: TextStyle(color: palette.inkMuted, fontSize: 13)),
          const SizedBox(height: 2),
          Text(
            listeningTime(replay.seconds),
            key: const ValueKey('replay-total'),
            style: TextStyle(
              color: palette.ink,
              fontSize: 32,
              fontWeight: FontWeight.w800,
              letterSpacing: -1,
            ),
          ),
          Text(
            t('{plays} plays · {songs} songs', {
              'plays': replay.plays,
              'songs': replay.songs.length,
            }),
            style: TextStyle(color: palette.inkMuted, fontSize: 13),
          ),
          if (bars.length > 1 && most > 0) ...[
            const SizedBox(height: 14),
            SizedBox(
              height: 48,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  for (final b in bars)
                    Expanded(
                      child: Container(
                        height: 3 + 45 * b / most,
                        margin: const EdgeInsets.symmetric(horizontal: 1),
                        decoration: BoxDecoration(
                          color: b == 0 ? palette.hairline : palette.accent,
                          borderRadius: BorderRadius.circular(3),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ],
          const SizedBox(height: 14),
          FilledButton.icon(
            key: const ValueKey('replay-open-story'),
            onPressed: onStory,
            style: FilledButton.styleFrom(
              backgroundColor: palette.accent,
              foregroundColor: palette.accentInk,
            ),
            icon: const Icon(Icons.auto_awesome_rounded, size: 18),
            label: Text(t('Replay Story')),
          ),
        ],
      ),
    );
  }
}

class _Groups extends StatelessWidget {
  final List<ReplayGroup> groups;
  final bool round, loadNetworkImage;
  const _Groups({
    required this.groups,
    required this.round,
    required this.loadNetworkImage,
  });

  @override
  Widget build(BuildContext context) {
    final ui = BreezeScope.of(context);
    final palette = ui.palette;
    return SizedBox(
      height: 168,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        itemCount: groups.length < 12 ? groups.length : 12,
        separatorBuilder: (_, _) => const SizedBox(width: 14),
        itemBuilder: (context, i) {
          final g = groups[i];
          return SizedBox(
            width: 116,
            child: InkWell(
              key: ValueKey('replay-${round ? 'artist' : 'album'}-$i'),
              borderRadius: BorderRadius.circular(12),
              onTap: () => round
                  ? ui.openTrackArtist(g.track)
                  : ui.openTrackAlbum(g.track),
              child: Column(
                crossAxisAlignment: round
                    ? CrossAxisAlignment.center
                    : CrossAxisAlignment.start,
                children: [
                  BreezeArtworkBox(
                    track: g.track,
                    size: 116,
                    borderRadius: round ? 58 : 12,
                    loadNetworkImage: loadNetworkImage,
                  ),
                  const SizedBox(height: 6),
                  Text(
                    g.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: palette.ink,
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  Text(
                    listeningTime(g.seconds),
                    maxLines: 1,
                    style: TextStyle(color: palette.inkMuted, fontSize: 12),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

/// The highlights as cards to swipe or click through. Each can be shared.
class ReplayStory extends StatefulWidget {
  final Replay replay;
  final String range;
  final double bottomInset;
  final bool loadNetworkImage;
  const ReplayStory({
    super.key,
    required this.replay,
    required this.range,
    required this.bottomInset,
    this.loadNetworkImage = true,
  });

  @override
  State<ReplayStory> createState() => _ReplayStoryState();
}

class _ReplayStoryState extends State<ReplayStory> {
  final _pages = PageController();
  int _page = 0;

  @override
  void dispose() {
    _pages.dispose();
    super.dispose();
  }

  void _go(int page) => BreezeTokens.isReducedMotion(context)
      ? _pages.jumpToPage(page)
      : unawaited(
          _pages.animateToPage(
            page,
            duration: const Duration(milliseconds: 380),
            curve: Curves.easeOutCubic,
          ),
        );

  Widget _big(String text) => Text(
    text,
    maxLines: 3,
    overflow: TextOverflow.ellipsis,
    style: const TextStyle(
      color: Colors.white,
      fontSize: 38,
      fontWeight: FontWeight.w800,
      letterSpacing: -1.2,
      height: 1.08,
    ),
  );
  Widget _small(String text) => Text(
    text,
    maxLines: 2,
    overflow: TextOverflow.ellipsis,
    style: TextStyle(color: Colors.white.withValues(alpha: 0.82), fontSize: 15),
  );

  Widget _list(List<({Track track, String name, double seconds})> items) =>
      Column(
        children: [
          for (final (i, e) in items.take(5).indexed)
            Padding(
              padding: const EdgeInsets.only(top: 14),
              child: Row(
                children: [
                  SizedBox(width: 26, child: _small('${i + 1}')),
                  BreezeArtworkBox(
                    track: e.track,
                    size: 46,
                    borderRadius: 9,
                    loadNetworkImage: widget.loadNetworkImage,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          e.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 16,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        Text(
                          listeningTime(e.seconds),
                          style: TextStyle(
                            color: Colors.white.withValues(alpha: 0.75),
                            fontSize: 12.5,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
        ],
      );

  @override
  Widget build(BuildContext context) {
    final ui = BreezeScope.of(context);
    final palette = ui.palette, r = widget.replay;
    final top = r.songs.first;
    final cards = <(String, List<Widget>)>[
      (
        'time',
        [
          _small(t('You listened for')),
          const SizedBox(height: 8),
          _big(listeningTime(r.seconds)),
          const SizedBox(height: 12),
          _small(
            t('{plays} plays · {songs} songs', {
              'plays': r.plays,
              'songs': r.songs.length,
            }),
          ),
        ],
      ),
      (
        'song',
        [
          _small(t('Your top song')),
          const SizedBox(height: 18),
          BreezeArtworkBox(
            track: top.track,
            size: 210,
            borderRadius: 18,
            loadNetworkImage: widget.loadNetworkImage,
          ),
          const SizedBox(height: 18),
          _big(top.track.title),
          const SizedBox(height: 6),
          _small('${top.track.artist} · ${listeningTime(top.seconds)}'),
        ],
      ),
      if (r.songs.length > 1)
        (
          'songs',
          [
            _big(t('Top Songs')),
            _list([
              for (final s in r.songs)
                (track: s.track, name: s.track.title, seconds: s.seconds),
            ]),
          ],
        ),
      if (r.artists.isNotEmpty)
        (
          'artists',
          [
            _big(t('Top Artists')),
            _list([
              for (final a in r.artists)
                (track: a.track, name: a.name, seconds: a.seconds),
            ]),
          ],
        ),
      if (r.albums.isNotEmpty)
        (
          'albums',
          [
            _big(t('Top Albums')),
            _list([
              for (final a in r.albums)
                (track: a.track, name: a.name, seconds: a.seconds),
            ]),
          ],
        ),
    ];
    final page = _page.clamp(0, cards.length - 1);
    return LayoutBuilder(
      builder: (context, box) => Padding(
        key: const ValueKey('replay-story'),
        padding: EdgeInsets.fromLTRB(16, 8, 16, widget.bottomInset + 8),
        child: Column(
          children: [
            _Header(t('Replay Story')),
            const SizedBox(height: 6),
            Row(
              children: [
                for (var i = 0; i < cards.length; i++)
                  Expanded(
                    child: AnimatedContainer(
                      duration: BreezeTokens.motion(
                        context,
                        const Duration(milliseconds: 240),
                      ),
                      height: 4,
                      margin: const EdgeInsets.symmetric(horizontal: 2),
                      decoration: BoxDecoration(
                        color: i <= page ? palette.accent : palette.hairline,
                        borderRadius: BorderRadius.circular(9),
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 12),
            Expanded(
              child: Row(
                children: [
                  if (box.maxWidth > 600)
                    IconButton(
                      key: const ValueKey('story-previous'),
                      onPressed: page == 0 ? null : () => _go(page - 1),
                      icon: const Icon(Icons.chevron_left_rounded),
                      tooltip: t('Previous'),
                    ),
                  Expanded(
                    child: PageView(
                      controller: _pages,
                      onPageChanged: (i) => setState(() => _page = i),
                      children: [
                        for (final (i, (id, content)) in cards.indexed)
                          GestureDetector(
                            key: ValueKey('story-$id'),
                            behavior: HitTestBehavior.opaque,
                            // Left third goes back, the rest goes on.
                            onTapUp: (d) => _go(
                              d.localPosition.dx < box.maxWidth / 3
                                  ? (i == 0 ? 0 : i - 1)
                                  : (i + 1 < cards.length ? i + 1 : i),
                            ),
                            child: LayoutBuilder(
                              builder: (context, room) => SingleChildScrollView(
                                child: Center(
                                  child: ConstrainedBox(
                                    constraints: const BoxConstraints(
                                      maxWidth: 420,
                                    ),
                                    child: ShareCard(
                                      fileName: 'breeze-replay-$id.png',
                                      maxPreviewHeight: (room.maxHeight - 64)
                                          .clamp(160.0, 640.0),
                                      card: ShareCardFrame(
                                        minHeight: 560,
                                        colors: ArtworkPalette.forSeed(
                                          '${top.track.id}$id',
                                        ),
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            _small('Replay · ${widget.range}'),
                                            const SizedBox(height: 26),
                                            ...content,
                                          ],
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                  if (box.maxWidth > 600)
                    IconButton(
                      key: const ValueKey('story-next'),
                      onPressed: page == cards.length - 1
                          ? null
                          : () => _go(page + 1),
                      icon: const Icon(Icons.chevron_right_rounded),
                      tooltip: t('Next'),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// New albums and singles from the artists someone follows and plays most.
class BreezeReleasesScreen extends StatefulWidget {
  final bool wide, loadNetworkImage;
  final double bottomInset;
  const BreezeReleasesScreen({
    super.key,
    required this.wide,
    required this.bottomInset,
    this.loadNetworkImage = true,
  });

  @override
  State<BreezeReleasesScreen> createState() => _BreezeReleasesScreenState();
}

class _BreezeReleasesScreenState extends State<BreezeReleasesScreen> {
  bool _open = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final ui = BreezeScope.of(context);
    final open = ui.route == BreezeRoute.releases;
    if (open && !_open) {
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => unawaited(ui.refreshReleases()),
      );
    }
    _open = open;
  }

  @override
  Widget build(BuildContext context) {
    final ui = BreezeScope.of(context);
    final palette = ui.palette;
    if (!_open) return const SizedBox.shrink();
    final releases = ui.releases;
    final side = widget.wide ? 28.0 : 16.0;
    return ListView(
      key: const ValueKey('releases-scroll'),
      padding: EdgeInsets.fromLTRB(
        side,
        widget.wide ? 16 : 8,
        side,
        widget.bottomInset + 24,
      ),
      children: [
        _Header(
          t('Release Radar'),
          actions: [
            if (ui.releasesLoading)
              const Padding(
                padding: EdgeInsets.all(14),
                child: SizedBox.square(
                  dimension: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
              )
            else
              IconButton(
                key: const ValueKey('releases-refresh'),
                onPressed: () => unawaited(ui.refreshReleases(force: true)),
                icon: Icon(Icons.refresh_rounded, color: palette.ink),
                tooltip: t('Refresh'),
              ),
          ],
        ),
        const SizedBox(height: 4),
        Text(
          t('New music from the artists you follow and play most.'),
          style: TextStyle(color: palette.inkMuted, fontSize: 13),
        ),
        const SizedBox(height: 16),
        if (releases.isEmpty && !ui.releasesLoading)
          Text(
            t('No new releases yet. Follow or listen to a few artists and look again.'),
            key: const ValueKey('releases-empty'),
            style: TextStyle(color: palette.inkMuted, fontSize: 14),
          )
        else
          LayoutBuilder(
            builder: (context, box) {
              final columns = (box.maxWidth / 176).floor().clamp(2, 8);
              final width = (box.maxWidth - 14 * (columns - 1)) / columns;
              return Wrap(
                spacing: 14,
                runSpacing: 18,
                children: [
                  for (final e in releases)
                    EntityCard(
                      entity: e,
                      width: width,
                      loadNetworkImage: widget.loadNetworkImage,
                    ),
                ],
              );
            },
          ),
      ],
    );
  }
}
