import 'package:flutter/material.dart';
import '../components/room_reactions.dart';
import '../components/artwork_box.dart';
import '../components/context_menu.dart';
import '../components/glass_sheets.dart';
import '../components/headset_card.dart';
import '../components/look_change.dart';
import '../components/opening_overlay.dart';
import '../components/update_notice.dart';
import '../state/breeze_scope.dart';
import '../state/ui_controller.dart';
import '../theme/accent.dart';
import '../theme/opening_style.dart';
import '../theme/tokens.dart';
import 'compact_shell.dart';
import 'tv_shell.dart';
import 'wide_shell.dart';
import 'window_frame.dart';

/// Top-level responsive Breeze application widget switching seamlessly between
/// [BreezeWideShell] (Desktop/Tablet) and [BreezeCompactShell] (iOS/Android),
/// while hosting the shared spring-animated glass sheets and context menus.
class BreezeApp extends StatefulWidget {
  final BreezeUiController controller;
  final bool loadNetworkImage;

  const BreezeApp({
    super.key,
    required this.controller,
    this.loadNetworkImage = true,
  });

  @override
  State<BreezeApp> createState() => _BreezeAppState();
}

class _BreezeAppState extends State<BreezeApp> with WidgetsBindingObserver {
  BreezeUiController get controller => widget.controller;
  bool get loadNetworkImage => widget.loadNetworkImage;

  final _tvShell = GlobalKey<BreezeTvShellState>();

  /// The cover whose colour is known or being read.
  Object? _cover;

  Brightness get _brightness =>
      WidgetsBinding.instance.platformDispatcher.platformBrightness;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    controller
      ..setSystemBrightness(_brightness, notify: false)
      ..addListener(_readCover);
    WidgetsBinding.instance.addPostFrameCallback((_) => _readCover());
  }

  @override
  void didUpdateWidget(BreezeApp old) {
    super.didUpdateWidget(old);
    if (old.controller == controller) return;
    old.controller.removeListener(_readCover);
    controller
      ..setSystemBrightness(_brightness, notify: false)
      ..addListener(_readCover);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    controller.removeListener(_readCover);
    super.dispose();
  }

  @override
  void didChangePlatformBrightness() =>
      controller.setSystemBrightness(_brightness);

  /// Keeps the last cover's colour until the next one is read, so changing
  /// songs never flashes through another colour.
  Future<void> _readCover() async {
    if (!mounted || !loadNetworkImage) return;
    final ui = controller;
    final cover = BreezeArtworkBox.cover(ui.currentTrack);
    if (cover == _cover) return;
    _cover = cover;
    final color = cover == null ? null : await coverColor(cover);
    if (mounted && ui == controller && _cover == cover) ui.setArtColor(color);
  }

  @override
  Widget build(BuildContext context) {
    return BreezeScope(
      controller: controller,
      child: Builder(
        builder: (context) {
          final ui = BreezeScope.of(context);
          final palette = ui.palette;
          return MaterialApp(
            title: 'Breeze',
            debugShowCheckedModeBanner: false,
            theme: palette.toThemeData(),
            home: LayoutBuilder(
              builder: (context, constraints) {
                final tv = ui.isTv;
                final wide =
                    constraints.maxWidth >= BreezeTokens.wideBreakpoint;
                final body = Listener(
                  onPointerDown: (e) => ui.lastPress = e.position,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      // A layer of its own: what moves above it does not
                      // paint it again.
                      RepaintBoundary(
                        key: ui.lookShell,
                        child: tv
                            ? BreezeTvShell(
                                key: _tvShell,
                                loadNetworkImage: loadNetworkImage,
                              )
                            : wide
                            ? BreezeWideShell(
                                loadNetworkImage: loadNetworkImage,
                              )
                            // Every step of a slider would build all of this
                            // again, blurred behind the equalizer.
                            : SleepingPage(
                                awake: ui.activeSheet != BreezeSheetType.eq,
                                moves: true,
                                child: BreezeCompactShell(
                                  loadNetworkImage: loadNetworkImage,
                                ),
                              ),
                      ),
                      // The TV shell has panels for a remote instead.
                      if (!tv) ...[
                        const BreezeUpdateNotice(),
                        const BreezeHeadsetCard(),
                        BreezeGlassSheetOverlay(
                          wide: wide,
                          loadNetworkImage: loadNetworkImage,
                        ),
                        BreezeContextMenuOverlay(
                          loadNetworkImage: loadNetworkImage,
                        ),
                      ],
                      const RoomReactions(),
                      if (ui.toast != null)
                        Positioned(
                          top: 0,
                          left: 0,
                          right: 0,
                          child: _SwipeAway(
                            // Only one with a button takes touches.
                            enabled: ui.toastAction != null,
                            message: ui.toast!,
                            onGone: ui.hideToast,
                            // Below a phone's status bar.
                            padding: EdgeInsets.fromLTRB(
                              16,
                              tv
                                  ? 32
                                  : 18 +
                                        (wide
                                            ? 0
                                            : MediaQuery.paddingOf(
                                                context,
                                              ).top),
                              16,
                              0,
                            ),
                            child: Center(
                              child: Material(
                                key: const ValueKey('breeze-toast'),
                                color: palette.surfaceElevated.withValues(
                                  alpha: 0.94,
                                ),
                                shape: StadiumBorder(
                                  side: BorderSide(color: palette.hairline),
                                ),
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 18,
                                    vertical: 10,
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Flexible(
                                        child: Text(
                                          ui.toast!,
                                          style: TextStyle(
                                            color: palette.ink,
                                            fontSize: tv ? 17 : 13,
                                          ),
                                        ),
                                      ),
                                      if (ui.toastAction case final action?)
                                        InkWell(
                                          key: const ValueKey('toast-action'),
                                          onTap: ui.runToastAction,
                                          borderRadius: BorderRadius.circular(
                                            99,
                                          ),
                                          child: Padding(
                                            padding: const EdgeInsets.only(
                                              left: 14,
                                            ),
                                            child: Text(
                                              action.label,
                                              style: TextStyle(
                                                color: palette.accent,
                                                fontSize: 13,
                                                fontWeight: FontWeight.w800,
                                              ),
                                            ),
                                          ),
                                        ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      if (ui.lookAsking) const LookChange(),
                      if (ui.opening case final style?)
                        BreezeOpening(
                          key: ObjectKey(style),
                          style: style,
                          palette: OpeningPalette.of(ui.themeMode),
                          contentReady: () => !ui.homeLoading,
                          onDone: ui.openingDone,
                          haptics: ui.phone != null && !tv,
                        ),
                    ],
                  ),
                );
                return switch (ui.window) {
                  final window? => BreezeWindowFrame(
                    window: window,
                    child: body,
                  ),
                  // Android Back closes what is open, then returns Home; there
                  // it warns once before music plays on in the background.
                  null => PopScope(
                    canPop: ui.phone == null,
                    onPopInvokedWithResult: (popped, _) {
                      if (popped) return;
                      final stays =
                          _tvShell.currentState?.back() ?? ui.handleBack();
                      if (!stays) ui.phone?.moveToBack();
                    },
                    child: body,
                  ),
                };
              },
            ),
          );
        },
      ),
    );
  }
}

/// Lets a message be pushed off the screen: up, left or right.
class _SwipeAway extends StatelessWidget {
  const _SwipeAway({
    required this.enabled,
    required this.message,
    required this.onGone,
    required this.padding,
    required this.child,
  });

  final bool enabled;
  final String message;
  final VoidCallback onGone;
  final EdgeInsets padding;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    // What is beside the message stays tappable.
    Widget swipe(DismissDirection direction, double threshold, Widget child) =>
        Dismissible(
          key: ValueKey((direction, message)),
          direction: direction,
          behavior: HitTestBehavior.deferToChild,
          dismissThresholds: {
            DismissDirection.up: threshold,
            DismissDirection.startToEnd: threshold,
            DismissDirection.endToStart: threshold,
          },
          resizeDuration: null,
          onDismissed: (_) => onGone(),
          child: child,
        );
    return IgnorePointer(
      ignoring: !enabled,
      child: swipe(
        DismissDirection.horizontal,
        0.2,
        swipe(
          DismissDirection.up,
          0.25,
          Padding(padding: padding, child: child),
        ),
      ),
    );
  }
}
