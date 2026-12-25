import 'package:flutter/material.dart';
import '../components/big_player.dart';
import '../components/glass_dock.dart';
import '../components/remote_banner.dart';
import '../components/unified_queue_view.dart';
import '../i18n/i18n.dart';
import '../screens/detail_screen.dart';
import '../screens/home_screen.dart';
import '../screens/library_screen.dart';
import '../screens/podcasts_screen.dart';
import '../screens/radio_screen.dart';
import '../screens/quran_screen.dart';
import '../screens/replay_screen.dart';
import '../screens/search_screen.dart';
import '../screens/settings_screen.dart';
import '../state/breeze_scope.dart';
import '../state/ui_controller.dart';
import '../theme/tokens.dart';

/// Mobile compact shell (`< 840 px`, iOS & Android):
/// - Stacked Clear Glass floating mini-player + floating nav pill.
/// - Smooth scroll-collapse into `[Home] [Mini Player] [Search]`.
/// - Spring morph (`350–400 ms`) & reversible drag-to-dismiss for Big Player
///   while preserving underlying browse/Search route in an [IndexedStack] for
///   zero-loss round trips.
class BreezeCompactShell extends StatefulWidget {
  final bool loadNetworkImage;

  const BreezeCompactShell({super.key, this.loadNetworkImage = true});

  @override
  State<BreezeCompactShell> createState() => _BreezeCompactShellState();
}

class _BreezeCompactShellState extends State<BreezeCompactShell> {
  double _bigPlayerDragY = 0;

  @override
  Widget build(BuildContext context) {
    final ui = BreezeScope.of(context);
    final palette = ui.palette;
    final screenH = MediaQuery.sizeOf(context).height;
    final reduced = BreezeTokens.isReducedMotion(context);
    final expandDur = BreezeTokens.motion(
      context,
      ui.bigPlayerOpen
          ? BreezeTokens.expandDuration
          : BreezeTokens.collapseDuration,
    );

    // Android's three buttons lift the menu, so lists end higher too.
    final bottomInset =
        146.0 +
        MediaQuery.paddingOf(context).bottom +
        (ui.remote == null ? 0 : BreezeRemoteBanner.height + 8);

    final routeIndex = switch (ui.route) {
      BreezeRoute.home => 0,
      BreezeRoute.library || BreezeRoute.downloads => 1,
      BreezeRoute.queue => 2,
      BreezeRoute.search => 3,
      BreezeRoute.detail => 4,
      BreezeRoute.podcasts => 5,
      BreezeRoute.settings => 6,
      BreezeRoute.quran => 7,
      BreezeRoute.replay => 8,
      BreezeRoute.releases => 9,
      BreezeRoute.radio => 10,
    };

    return Scaffold(
      key: const ValueKey('breeze-compact-shell'),
      backgroundColor: palette.canvas,
      body: Stack(
        fit: StackFit.expand,
        children: [
          // Main browse views preserved across Big Player expand/collapse
          NotificationListener<UserScrollNotification>(
            onNotification: (n) {
              if (n.metrics.axis == Axis.vertical && !ui.bigPlayerOpen) {
                if (n.metrics.pixels > 72 && !ui.mobileNavCollapsed) {
                  ui.setMobileNavCollapsed(true);
                } else if (n.metrics.pixels <= 24 && ui.mobileNavCollapsed) {
                  ui.setMobileNavCollapsed(false);
                }
              }
              return false;
            },
            child: SafeArea(
              bottom: false,
              child: IndexedStack(
                index: routeIndex,
                children: [
                  for (final (i, page) in <Widget>[
                  BreezeHomeScreen(
                    wide: false,
                    bottomInset: bottomInset,
                    loadNetworkImage: widget.loadNetworkImage,
                  ),
                  BreezeLibraryScreen(
                    wide: false,
                    bottomInset: bottomInset,
                    loadNetworkImage: widget.loadNetworkImage,
                  ),
                  Padding(
                    padding: EdgeInsets.only(bottom: bottomInset),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Padding(
                          padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                          child: Text(
                            t('Queue'),
                            style: Theme.of(context).textTheme.headlineMedium,
                          ),
                        ),
                        Expanded(
                          child: UnifiedQueueView(
                            compact: true,
                            loadNetworkImage: widget.loadNetworkImage,
                          ),
                        ),
                      ],
                    ),
                  ),
                  BreezeSearchScreen(
                    wide: false,
                    bottomInset: bottomInset,
                    loadNetworkImage: widget.loadNetworkImage,
                  ),
                  BreezeDetailScreen(
                    wide: false,
                    bottomInset: bottomInset,
                    loadNetworkImage: widget.loadNetworkImage,
                  ),
                  BreezePodcastsScreen(
                    wide: false,
                    bottomInset: bottomInset,
                    loadNetworkImage: widget.loadNetworkImage,
                  ),
                  BreezeSettingsScreen(wide: false, bottomInset: bottomInset),
                  BreezeQuranScreen(
                    wide: false,
                    bottomInset: bottomInset,
                    loadNetworkImage: widget.loadNetworkImage,
                  ),
                  BreezeReplayScreen(
                    wide: false,
                    bottomInset: bottomInset,
                    loadNetworkImage: widget.loadNetworkImage,
                  ),
                  BreezeReleasesScreen(
                    wide: false,
                    bottomInset: bottomInset,
                    loadNetworkImage: widget.loadNetworkImage,
                  ),
                  BreezeRadioScreen(
                    wide: false,
                    bottomInset: bottomInset,
                    loadNetworkImage: widget.loadNetworkImage,
                  ),
                ].indexed)
                    SleepingPage(awake: i == routeIndex, child: page),
                ],
              ),
            ),
          ),

          // Which device is being controlled, right above the mini player
          AnimatedPositioned(
            duration: BreezeTokens.motion(
              context,
              const Duration(milliseconds: 320),
            ),
            curve: Curves.easeOutCubic,
            left: 14,
            right: 14,
            bottom:
                12 +
                MediaQuery.paddingOf(context).bottom +
                (ui.mobileNavCollapsed
                    ? BreezeGlassDock.folded
                    : BreezeGlassDock.height) +
                8,
            child: const BreezeRemoteBanner(place: 'mini'),
          ),

          // Floating liquid glass mini player and menu
          Positioned(
            left: 14,
            right: 14,
            bottom: 12,
            // Out of the way of the few results that fit above the keyboard.
            child: Offstage(
              offstage: MediaQuery.viewInsetsOf(context).bottom > 120,
              child: SafeArea(
                top: false,
                child: BreezeGlassDock(
                  loadNetworkImage: widget.loadNetworkImage,
                ),
              ),
            ),
          ),

          // Full Big Player sheet with reversible drag-to-dismiss
          IgnorePointer(
            ignoring: !ui.bigPlayerOpen,
            child: AnimatedSlide(
              duration: _bigPlayerDragY > 0 ? Duration.zero : expandDur,
              curve: BreezeTokens.springCurve,
              offset: ui.bigPlayerOpen
                  ? Offset(0, reduced ? 0 : (_bigPlayerDragY / screenH).clamp(0, 1))
                  : Offset(0, reduced ? 0 : 1.0),
              child: AnimatedOpacity(
                duration: expandDur,
                opacity: ui.bigPlayerOpen ? 1 : 0,
                child: GestureDetector(
                  onVerticalDragUpdate: (details) {
                    if (details.delta.dy > 0 || _bigPlayerDragY > 0) {
                      setState(() {
                        _bigPlayerDragY = (_bigPlayerDragY + details.delta.dy)
                            .clamp(0, screenH);
                      });
                    }
                  },
                  onVerticalDragEnd: (details) {
                    if (_bigPlayerDragY > 110 ||
                        (details.primaryVelocity ?? 0) > 480) {
                      setState(() => _bigPlayerDragY = 0);
                      ui.closeBigPlayer();
                    } else {
                      // Reversible: springs back cleanly if dragged partway & released
                      setState(() => _bigPlayerDragY = 0);
                    }
                  },
                  child: ui.bigPlayerOpen
                      ? BreezeBigPlayer(
                          wide: false,
                          onClose: ui.closeBigPlayer,
                          loadNetworkImage: widget.loadNetworkImage,
                        )
                      : const SizedBox.shrink(),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
