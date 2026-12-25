import 'dart:async';
import 'dart:math' as math;
import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../src/equalizer.dart' as eq;
import '../../src/json.dart';
import '../../src/wire.dart' show roomCode;
import '../i18n/i18n.dart';
import '../state/breeze_scope.dart';
import '../state/ui_controller.dart';
import '../theme/glass_surface.dart';
import '../theme/tokens.dart';
import 'artwork_box.dart';
import 'extra_sheets.dart';
import 'glass_menu.dart';
import 'glass_tabs.dart';
import 'headset_card.dart';
import 'profile_avatar.dart';
import 'qr_code.dart';
import 'share_card.dart';
import 'sign_in_sheet.dart';
import '../screens/offline_screen.dart' show BreezeStorageOptions;
import 'scrobble_sheet.dart';
import 'taste_sheets.dart';
import 'whats_new.dart';
import 'station_widgets.dart';
import '../../src/wire.dart' show roomEmojis;
import 'chapter_widgets.dart';

/// Spring-animated glass bottom sheet host over a blurred backdrop.
/// Supports drag-to-dismiss on touch and Escape / backdrop-tap on desktop.
class BreezeGlassSheetOverlay extends StatefulWidget {
  final bool wide;
  final bool loadNetworkImage;

  const BreezeGlassSheetOverlay({
    super.key,
    required this.wide,
    this.loadNetworkImage = true,
  });

  @override
  State<BreezeGlassSheetOverlay> createState() =>
      _BreezeGlassSheetOverlayState();
}

class _BreezeGlassSheetOverlayState extends State<BreezeGlassSheetOverlay> {
  /// How far the sheet is dragged down. Only its place follows this: nothing
  /// in it is built again.
  final _drag = ValueNotifier<double>(0);
  final _sheet = GlobalKey();
  double _height = 420;
  bool _fromTop = false, _held = false;

  @override
  void dispose() {
    _drag.dispose();
    super.dispose();
  }

  /// Moves the sheet with the finger. Returns what is left to scroll.
  double _pull(double by) {
    if (by <= 0 && _drag.value == 0) return by;
    if (_sheet.currentContext?.size?.height case final h? when h > 0) {
      _height = h;
    }
    final to = _drag.value + by;
    _held = true;
    _drag.value = to.clamp(0, _height);
    return math.min(to, 0);
  }

  void _letGo(BreezeUiController ui, double speed) {
    // Where a throw would carry it counts, not only where the finger left it.
    final away = _drag.value + speed * 0.2 > 90;
    _held = false;
    _drag.value = 0;
    if (away) ui.closeSheet();
  }

  /// The finger left a sheet that came along. True when that was so: iOS would
  /// bounce the content first, and tell of the end only after it.
  bool _thrown(BreezeUiController ui, double speed) {
    if (!_held) return false;
    _letGo(ui, speed);
    return true;
  }

  /// A drag that starts with its content at the top takes the sheet along,
  /// wherever the finger is.
  bool _scrolled(BreezeUiController ui, ScrollNotification n) {
    if (n.depth > 0) return false;
    if (n is ScrollStartNotification) {
      _fromTop =
          n.dragDetails != null && n.metrics.pixels <= n.metrics.minScrollExtent;
    } else if (n is ScrollEndNotification && _held) {
      _letGo(ui, n.dragDetails?.primaryVelocity ?? 0);
    }
    return false;
  }

  /// Stays while a closed sheet slides away.
  BreezeSheetType? _last;

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final keyboard = media.viewInsets.bottom;
    final ui = BreezeScope.of(context);
    final visible = ui.activeSheet != null;
    final duration = BreezeTokens.motion(context, BreezeTokens.sheetDuration);
    final reduced = BreezeTokens.isReducedMotion(context);
    if (visible || reduced) _last = ui.activeSheet;
    final sheet = _last;
    // On a wide window signing in is a popup in the middle, not a sheet.
    final popup = widget.wide && sheet == BreezeSheetType.signIn;

    // A phone blurs its window once, for the sheet too: twice for every
    // picture was too much for small graphics chips.
    final blur = widget.wide ? 10.0 : 18.0;

    return CallbackShortcuts(
      bindings: <ShortcutActivator, VoidCallback>{
        const SingleActivator(LogicalKeyboardKey.escape): ui.closeSheet,
      },
      child: IgnorePointer(
        ignoring: !visible,
        child: Stack(
          fit: StackFit.expand,
          children: [
            // Blurred dimmed backdrop
            AnimatedOpacity(
              duration: duration,
              curve: BreezeTokens.springCurve,
              opacity: visible ? 1 : 0,
              child: GestureDetector(
                key: const ValueKey('glass-sheet-backdrop'),
                onTap: () {
                  _drag.value = 0;
                  ui.closeSheet();
                },
                child: BackdropFilter(
                  filter: ImageFilter.blur(
                    sigmaX: visible ? blur : 0,
                    sigmaY: visible ? blur : 0,
                  ),
                  child: Container(color: Colors.black.withValues(alpha: 0.48)),
                ),
              ),
            ),
            // Spring-up glass sheet
            // Rides up with the phone's keyboard, so its fields stay in sight.
            Padding(
              padding: EdgeInsets.only(bottom: keyboard),
              child: Align(
                alignment: popup ? Alignment.center : Alignment.bottomCenter,
                child: ValueListenableBuilder(
                  valueListenable: _drag,
                  builder: (context, drag, child) => AnimatedSlide(
                    duration: _held ? Duration.zero : duration,
                    curve: BreezeTokens.springCurve,
                    offset: visible
                        ? Offset(0, reduced ? 0 : (drag / _height).clamp(0, 1))
                        : Offset(0, reduced ? 0 : (popup ? 0.1 : 1.05)),
                    child: child,
                  ),
                  child: AnimatedOpacity(
                    duration: duration,
                    opacity: visible ? 1 : 0,
                    onEnd: reduced
                        ? null
                        : () {
                            if (ui.activeSheet == null) {
                              setState(() => _last = null);
                            }
                          },
                    child: sheet == null
                        ? const SizedBox.shrink()
                        : Padding(
                            padding: widget.wide && !popup
                                ? EdgeInsets.only(
                                    bottom: 24 + media.padding.bottom,
                                  )
                                : EdgeInsets.zero,
                            child: ConstrainedBox(
                              key: _sheet,
                              constraints: BoxConstraints(
                                maxWidth: popup
                                    ? 400
                                    : widget.wide
                                    ? sheet == BreezeSheetType.whatsNew
                                          ? 720
                                          : 460
                                    : double.infinity,
                                maxHeight: math.min(
                                  media.size.height *
                                      (sheet == BreezeSheetType.signIn
                                          ? 0.92
                                          : 0.78),
                                  media.size.height -
                                      keyboard -
                                      media.padding.top -
                                      8,
                                ),
                              ),
                              child: GestureDetector(
                                onVerticalDragUpdate: (d) => _pull(d.delta.dy),
                                onVerticalDragEnd: (d) =>
                                    _letGo(ui, d.primaryVelocity ?? 0),
                                onVerticalDragCancel: () {
                                  _held = false;
                                  _drag.value = 0;
                                },
                                child: BreezeGlassSurface(
                                  key: ValueKey('glass-sheet-${sheet.name}'),
                                  borderRadius: widget.wide
                                      ? BorderRadius.circular(26)
                                      : const BorderRadius.vertical(
                                          top: Radius.circular(28),
                                        ),
                                  appearance: ui.glassAppearance,
                                  themeMode: ui.themeMode,
                                  elevatedSheet: true,
                                  still: !widget.wide,
                                  // Its last button stays above Android's own
                                  // three; the glass goes on behind them.
                                  padding: EdgeInsets.fromLTRB(
                                    20,
                                    10,
                                    20,
                                    widget.wide
                                        ? 20
                                        : math.max(
                                            20,
                                            12 + media.padding.bottom,
                                          ),
                                  ),
                                  child: Material(
                                    type: MaterialType.transparency,
                                    child:
                                        NotificationListener<ScrollNotification>(
                                          onNotification: (n) =>
                                              _scrolled(ui, n),
                                          child: SingleChildScrollView(
                                            physics: _SheetPhysics(
                                              (at, by) =>
                                                  _fromTop &&
                                                      (_drag.value > 0 ||
                                                          at.pixels <=
                                                              at.minScrollExtent)
                                                  ? _pull(by)
                                                  : by,
                                              (speed) => _thrown(ui, speed),
                                            ),
                                            child: RepaintBoundary(
                                              child: _SheetBody(
                                                sheet: sheet,
                                                loadNetworkImage:
                                                    widget.loadNetworkImage,
                                              ),
                                            ),
                                          ),
                                        ),
                                  ),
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
    );
  }
}

/// Lets the sheet take a finger's movement before its content scrolls.
class _SheetPhysics extends ScrollPhysics {
  final double Function(ScrollMetrics at, double by) take;
  final bool Function(double speed) thrown;
  const _SheetPhysics(this.take, this.thrown, {super.parent});

  @override
  _SheetPhysics applyTo(ScrollPhysics? ancestor) =>
      _SheetPhysics(take, thrown, parent: buildParent(ancestor));

  @override
  Simulation? createBallisticSimulation(ScrollMetrics position, double velocity) =>
      thrown(-velocity)
      ? null
      : super.createBallisticSimulation(position, velocity);

  @override
  double applyPhysicsToUserOffset(ScrollMetrics position, double offset) {
    final left = take(position, offset);
    return left == 0 ? 0 : super.applyPhysicsToUserOffset(position, left);
  }
}

class _SheetBody extends StatelessWidget {
  final BreezeSheetType sheet;
  final bool loadNetworkImage;

  const _SheetBody({required this.sheet, required this.loadNetworkImage});

  @override
  Widget build(BuildContext context) {
    final ui = BreezeScope.of(context);
    final palette = ui.palette;

    final title = switch (sheet) {
      BreezeSheetType.together => t('Breeze Together'),
      BreezeSheetType.eq => t('Sound & Equalizer'),
      BreezeSheetType.timer => t('Sleep Timer'),
      BreezeSheetType.playlist => t('Add to Playlist'),
      BreezeSheetType.newPlaylist => t('New playlist'),
      BreezeSheetType.playOn => t('Play On · Audio Output'),
      BreezeSheetType.profile => t('Profile'),
      BreezeSheetType.lyricCard => t('Share lyrics'),
      BreezeSheetType.stats => t('Stats for nerds'),
      BreezeSheetType.blocked => t('Blocked artists & songs'),
      BreezeSheetType.folder =>
        ui.sheetPlaylist != null
            ? t('Move to folder')
            : ui.sheetFolder != null
            ? t('Edit folder')
            : t('New folder'),
      BreezeSheetType.station => t('Add a stream address'),
      BreezeSheetType.stationFilter => t('Filter stations'),
      BreezeSheetType.chapters => t('Chapters'),
      BreezeSheetType.share => t('Share'),
      BreezeSheetType.scrobble => ui.scrobbleService.label,
      BreezeSheetType.interests => t('Your interests'),
      BreezeSheetType.clearHistory => t('Clear history & preferences'),
      BreezeSheetType.downloadOptions => t('Downloads & storage'),
      BreezeSheetType.whatsNew => t("What's new"),
      BreezeSheetType.support => t('Support Breeze'),
      // The wordmark is its heading.
      BreezeSheetType.signIn => '',
    };

    if (sheet == BreezeSheetType.signIn) {
      return Stack(
        children: [
          const BreezeSignInSheet(),
          Positioned(
            top: 0,
            right: -8,
            child: IconButton(
              key: const ValueKey('glass-sheet-close'),
              onPressed: ui.closeSheet,
              icon: Icon(Icons.close_rounded, color: palette.ink, size: 20),
              tooltip: t('Close'),
            ),
          ),
        ],
      );
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Center(
          child: Container(
            width: 38,
            height: 4,
            margin: const EdgeInsets.only(bottom: 12),
            decoration: BoxDecoration(
              color: palette.ink.withValues(alpha: 0.28),
              borderRadius: BorderRadius.circular(99),
            ),
          ),
        ),
        Row(
          children: [
            Expanded(
              child: Text(
                title,
                style: TextStyle(
                  color: palette.ink,
                  fontSize: 18,
                  fontWeight: FontWeight.w800,
                  letterSpacing: -0.4,
                ),
              ),
            ),
            IconButton(
              key: const ValueKey('glass-sheet-close'),
              onPressed: ui.closeSheet,
              icon: Icon(Icons.close_rounded, color: palette.ink, size: 20),
              tooltip: t('Close'),
            ),
          ],
        ),
        const SizedBox(height: 8),
        switch (sheet) {
          BreezeSheetType.together => const _TogetherSheetContent(),
          BreezeSheetType.eq => const _EqSheetContent(),
          BreezeSheetType.timer => const _SleepTimerSheetContent(),
          BreezeSheetType.playlist => const _PlaylistSheetContent(),
          BreezeSheetType.newPlaylist => const NewPlaylistSheet(),
          BreezeSheetType.playOn => _PlayOnSheetContent(
            loadNetworkImage: loadNetworkImage,
          ),
          BreezeSheetType.profile => _ProfileSheetContent(
            loadNetworkImage: loadNetworkImage,
          ),
          BreezeSheetType.lyricCard => LyricCardSheet(
            loadNetworkImage: loadNetworkImage,
          ),
          BreezeSheetType.stats => StatsSheet(
            loadNetworkImage: loadNetworkImage,
          ),
          BreezeSheetType.blocked => const BlockedSheet(),
          BreezeSheetType.folder => const FolderSheet(),
          BreezeSheetType.station => const CustomStationSheet(),
          BreezeSheetType.stationFilter => const StationFilterSheet(),
          BreezeSheetType.chapters => const ChaptersSheet(),
          BreezeSheetType.share => const ShareSheet(),
          BreezeSheetType.scrobble => const ScrobbleSheet(),
          BreezeSheetType.interests => const InterestsSheet(),
          BreezeSheetType.clearHistory => const ClearHistorySheet(),
          BreezeSheetType.downloadOptions => BreezeStorageOptions(
            palette: palette,
          ),
          BreezeSheetType.whatsNew => const WhatsNew(),
          // Only a television shows a code for it.
          BreezeSheetType.support => const SizedBox.shrink(),
          BreezeSheetType.signIn => const BreezeSignInSheet(),
        },
      ],
    );
  }
}

class _TogetherSheetContent extends StatefulWidget {
  const _TogetherSheetContent();

  @override
  State<_TogetherSheetContent> createState() => _TogetherSheetContentState();
}

class _TogetherSheetContentState extends State<_TogetherSheetContent> {
  final TextEditingController _codeController = TextEditingController();
  String _draft = '';

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // An invite link fills the code in; joining stays the user's choice.
    final draft = BreezeScope.of(context).togetherDraft;
    if (draft.isNotEmpty && draft != _draft) {
      _draft = draft;
      _codeController.text = draft;
    }
  }

  /// Scanning is already a deliberate act, so it joins right away.
  Future<void> _scan(BreezeUiController ui) async {
    try {
      final text = await ui.phone!.scanQr();
      if (text == null || !mounted) return;
      final code = roomCode(text);
      _codeController.text = code;
      ui.joinTogetherSession(code);
    } on FormatException {
      if (mounted) {
        ui.showToast(t('This QR code is not a Breeze Together invite.'));
      }
    } on PlatformException catch (e) {
      if (mounted) ui.showToast(e.message ?? t('Could not scan QR code.'));
    }
  }

  @override
  void dispose() {
    _codeController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ui = BreezeScope.of(context);
    final palette = ui.palette;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          t('Listen in sync with up to 4 people. No account required.'),
          style: TextStyle(color: palette.inkMuted, fontSize: 13),
        ),
        const SizedBox(height: 14),
        if (ui.togetherActive)
          _GroupCard(
            palette: palette,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(
                      Icons.groups_2_rounded,
                      color: palette.accent,
                      size: 20,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        t('Session {code}', {'code': ui.togetherCode}),
                        key: const ValueKey('together-active-code'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: palette.ink,
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      ui.togetherReconnecting
                          ? t('Reconnecting…')
                          : t('{count} listening', {'count': ui.togetherCount}),
                      key: const ValueKey('together-status'),
                      style: TextStyle(
                        color: ui.togetherReconnecting
                            ? palette.inkMuted
                            : palette.playingGreen,
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  ui.togetherHost
                      ? t('You are the host')
                      : t('You joined as a guest'),
                  style: TextStyle(color: palette.inkMuted, fontSize: 12),
                ),
                const SizedBox(height: 4),
                for (final m in ui.togetherMembers)
                  Row(
                    children: [
                      Expanded(
                        child: Padding(
                          padding: const EdgeInsets.symmetric(vertical: 2),
                          child: Text(
                            '• ${m['displayName'] ?? m['name'] ?? ''}'
                            '${m['isHost'] == true ? ' · ${t('Host')}' : ''}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(color: palette.ink, fontSize: 13),
                          ),
                        ),
                      ),
                      if (ui.canRemoveMember(m))
                        IconButton(
                          key: ValueKey('together-remove-${m['id']}'),
                          onPressed: () => ui.removeMember(m),
                          icon: const Icon(Icons.close_rounded, size: 17),
                          color: palette.inkMuted,
                          visualDensity: VisualDensity.compact,
                          tooltip: t('Remove {name}', {
                            'name': '${m['displayName'] ?? ''}',
                          }),
                        ),
                    ],
                  ),
                if (ui.onReact != null) ...[
                  const SizedBox(height: 8),
                  Semantics(
                    label: t('Send a reaction'),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        for (final emoji in roomEmojis)
                          InkResponse(
                            key: ValueKey('together-react-$emoji'),
                            onTap: () => ui.onReact!(emoji),
                            radius: 24,
                            child: Padding(
                              padding: const EdgeInsets.all(8),
                              child: Text(
                                emoji,
                                style: const TextStyle(fontSize: 24),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 4),
                ],
                if (ui.togetherHost)
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          t('Let guests control playback'),
                          style: TextStyle(color: palette.ink, fontSize: 13),
                        ),
                      ),
                      Switch(
                        key: const ValueKey('together-guest-control-live'),
                        value: ui.togetherGuestsCanControl,
                        onChanged: ui.setTogetherGuestsCanControl,
                      ),
                    ],
                  ),
                const SizedBox(height: 14),
                Center(
                  child: BreezeQrCode(
                    key: const ValueKey('together-qr'),
                    data: 'breeze://together/${ui.togetherCode}',
                    label: t('Session QR code'),
                  ),
                ),
                const SizedBox(height: 8),
                Center(
                  child: Text(
                    t('Scan with Breeze on another phone to join.'),
                    textAlign: TextAlign.center,
                    style: TextStyle(color: palette.inkMuted, fontSize: 12),
                  ),
                ),
                const SizedBox(height: 12),
                if (ui.phone != null) ...[
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton.icon(
                      key: const ValueKey('together-share'),
                      onPressed: () => unawaited(
                        ui.phone!.share(
                          t('Listen with me on Breeze Together: {code}', {
                            'code': ui.togetherCode,
                          }),
                        ),
                      ),
                      icon: const Icon(Icons.ios_share_rounded, size: 18),
                      label: Text(t('Share')),
                    ),
                  ),
                  const SizedBox(height: 8),
                ],
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        key: const ValueKey('together-copy-code'),
                        onPressed: () => Clipboard.setData(
                          ClipboardData(text: ui.togetherCode),
                        ),
                        icon: const Icon(Icons.copy_rounded, size: 16),
                        label: Text(t('Copy code')),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: OutlinedButton(
                        key: const ValueKey('together-leave-btn'),
                        onPressed: ui.leaveTogetherSession,
                        child: Text(
                          ui.togetherHost
                              ? t('End session')
                              : t('Leave Session'),
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          )
        else ...[
          _GroupCard(
            palette: palette,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  t('Create a session'),
                  style: TextStyle(
                    color: palette.ink,
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            t('Let guests control playback'),
                            style: TextStyle(
                              color: palette.ink,
                              fontSize: 13,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                          Text(
                            t('Guests can pause, skip, or reorder the queue.'),
                            style: TextStyle(
                              color: palette.inkMuted,
                              fontSize: 12,
                            ),
                          ),
                        ],
                      ),
                    ),
                    Switch(
                      key: const ValueKey('together-guest-control-switch'),
                      value: ui.togetherGuestsCanControl,
                      onChanged: ui.setTogetherGuestsCanControl,
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                Text(
                  t('Start with'),
                  style: TextStyle(
                    color: palette.ink,
                    fontSize: 13,
                    fontWeight: FontWeight.w500,
                  ),
                ),
                const SizedBox(height: 8),
                BreezeGlassTabs<bool>(
                  key: const ValueKey('together-queue'),
                  tabs: [
                    (false, t('Keep playing'), 'together-queue-keep'),
                    (true, t('Fresh queue'), 'together-queue-fresh'),
                  ],
                  selected: ui.togetherFresh,
                  onSelected: ui.setTogetherFresh,
                  height: 40,
                  background: _shade(palette),
                ),
                const SizedBox(height: 8),
                Text(
                  t(
                    ui.togetherFresh
                        ? 'Starts empty. Its songs stay out of your history and recommendations.'
                        : 'Everyone joins what you are listening to now.',
                  ),
                  key: const ValueKey('together-queue-note'),
                  style: TextStyle(color: palette.inkMuted, fontSize: 12),
                ),
                const SizedBox(height: 14),
                if (ui.togetherError != null) ...[
                  Text(
                    ui.togetherError!,
                    key: const ValueKey('together-error'),
                    style: TextStyle(color: palette.dangerRed, fontSize: 12),
                  ),
                  const SizedBox(height: 8),
                ],
                if (ui.togetherRejoin.isNotEmpty) ...[
                  FilledButton(
                    key: const ValueKey('together-rejoin'),
                    onPressed: ui.togetherBusy
                        ? null
                        : () => ui.joinTogetherSession(ui.togetherRejoin),
                    child: Text(
                      t('Rejoin session {code}', {'code': ui.togetherRejoin}),
                    ),
                  ),
                  const SizedBox(height: 8),
                ],
                FilledButton(
                  key: const ValueKey('together-start-btn'),
                  onPressed: ui.togetherBusy ? null : ui.startTogetherSession,
                  style: FilledButton.styleFrom(
                    backgroundColor: palette.accent,
                    foregroundColor: palette.accentInk,
                    shape: const StadiumBorder(),
                    padding: const EdgeInsets.symmetric(vertical: 12),
                  ),
                  child: Text(t('Start session')),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          _GroupCard(
            palette: palette,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  t('Join a session'),
                  style: TextStyle(
                    color: palette.ink,
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 8),
                if (ui.phone != null) ...[
                  FilledButton.icon(
                    key: const ValueKey('together-scan'),
                    onPressed: ui.togetherBusy
                        ? null
                        : () => unawaited(_scan(ui)),
                    icon: const Icon(Icons.qr_code_scanner_rounded),
                    label: Text(t('Scan QR code')),
                  ),
                  const SizedBox(height: 10),
                ],
                TextField(
                  key: const ValueKey('together-code-input'),
                  controller: _codeController,
                  style: TextStyle(color: palette.ink),
                  decoration: InputDecoration(
                    hintText: 'ABC-DEF',
                    hintStyle: TextStyle(color: palette.inkMuted),
                    filled: true,
                    fillColor: palette.ink.withValues(alpha: 0.06),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide: BorderSide(color: palette.hairline),
                    ),
                    isDense: true,
                  ),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        key: const ValueKey('together-paste-btn'),
                        onPressed: () async {
                          final data = await Clipboard.getData('text/plain');
                          final text = data?.text?.trim() ?? '';
                          if (text.isNotEmpty) _codeController.text = text;
                        },
                        icon: const Icon(Icons.content_paste_rounded, size: 18),
                        label: Text(t('Paste')),
                      ),
                    ),
                    const SizedBox(width: 8),
                    FilledButton(
                      key: const ValueKey('together-join-btn'),
                      onPressed: ui.togetherBusy
                          ? null
                          : () => ui.joinTogetherSession(_codeController.text),
                      style: FilledButton.styleFrom(
                        backgroundColor: palette.accent,
                        foregroundColor: palette.accentInk,
                        shape: const StadiumBorder(),
                      ),
                      child: Text(t('Join')),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ],
    );
  }
}

class _EqSheetContent extends StatelessWidget {
  const _EqSheetContent();

  static final sortedHeadsets = eq.autoEq.entries.toList()
    ..sort(
      (a, b) => '${a.value.brand} ${a.value.model}'.compareTo(
        '${b.value.brand} ${b.value.model}',
      ),
    );

  static String _formatPreset(String key) {
    if (key == 'rnb') return 'R&B';
    if (key == 'hip-hop') return 'Hip-Hop';
    return key
        .split('-')
        .map((w) => w.isEmpty ? '' : '${w[0].toUpperCase()}${w.substring(1)}')
        .join(' ');
  }

  static String _formatHz(int hz) =>
      hz >= 1000 ? '${hz ~/ 1000} kHz' : '$hz Hz';

  @override
  Widget build(BuildContext context) {
    final ui = BreezeScope.of(context);
    final palette = ui.palette;
    final presetKeys = eq.presets.keys.toList();
    final selectedPreset = presetKeys.contains(ui.eqPreset)
        ? ui.eqPreset
        : 'custom';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // 1. Spatial / Surround Sound & Analog Deep Bass
        _GroupCard(
          palette: palette,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const _SpatialSound(),
              const SizedBox(height: 12),
              Row(
                children: [
                  Icon(
                    Icons.graphic_eq_rounded,
                    size: 17,
                    color: ui.bassBoost > 0 ? palette.accent : palette.inkMuted,
                  ),
                  const SizedBox(width: 8),
                  Text(
                    t('Deep Bass'),
                    style: TextStyle(
                      color: palette.ink,
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: SliderTheme(
                      data: SliderTheme.of(context).copyWith(
                        trackHeight: 3.5,
                        thumbShape: const RoundSliderThumbShape(
                          enabledThumbRadius: 6,
                        ),
                        overlayShape: const RoundSliderOverlayShape(
                          overlayRadius: 11,
                        ),
                      ),
                      child: Slider(
                        key: const ValueKey('deep-bass-slider'),
                        min: 0,
                        max: 10,
                        divisions: 10,
                        value: ui.bassBoost.toDouble(),
                        onChanged: (v) => ui.setBassBoost(v.round()),
                      ),
                    ),
                  ),
                  SizedBox(
                    width: 52,
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerRight,
                      child: Text(
                        ui.bassBoost == 0 ? t('Off') : '+${ui.bassBoost} dB',
                        key: const ValueKey('deep-bass-value'),
                        maxLines: 1,
                        textAlign: TextAlign.end,
                        style: TextStyle(
                          color: ui.bassBoost > 0
                              ? palette.accent
                              : palette.inkMuted,
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),
        // 2. Independent Headset Profile menu (layers on top of EQ)
        _GroupCard(
          palette: palette,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Icon(
                    Icons.headphones_rounded,
                    size: 18,
                    color: ui.autoEqProfileId != null
                        ? palette.accent
                        : palette.inkMuted,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      t('Headset Profile'),
                      style: TextStyle(
                        color: palette.ink,
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  if (ui.autoEqProfileId != null)
                    TextButton(
                      key: const ValueKey('headset-profile-clear'),
                      onPressed: () => ui.selectAutoEq(null),
                      style: TextButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                      ),
                      child: Text(
                        t('Off'),
                        style: TextStyle(color: palette.inkMuted, fontSize: 12),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 4),
              Text(
                t('Enhances your headphones without replacing your EQ.'),
                style: TextStyle(color: palette.inkMuted, fontSize: 12),
              ),
              if (ui.output case final output?) ...[
                const SizedBox(height: 6),
                Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            t('Match my headphones automatically'),
                            style: TextStyle(color: palette.ink, fontSize: 13),
                          ),
                          Text(
                            t('Playing on: {device}', {
                              'device': outputLabel(output),
                            }),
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
                    Switch(
                      key: const ValueKey('headset-auto'),
                      value: ui.autoHeadset,
                      onChanged: ui.setAutoHeadset,
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            t('Remember sound for each device'),
                            style: TextStyle(color: palette.ink, fontSize: 13),
                          ),
                          Text(
                            t(
                              'EQ, Deep Bass and Spatial Sound change with your speakers or headphones.',
                            ),
                            style: TextStyle(
                              color: palette.inkMuted,
                              fontSize: 12,
                            ),
                          ),
                        ],
                      ),
                    ),
                    Switch(
                      key: const ValueKey('device-sound'),
                      value: ui.deviceSound,
                      onChanged: ui.setDeviceSound,
                    ),
                  ],
                ),
              ],
              const SizedBox(height: 10),
              BreezeGlassMenu<String?>(
                key: const ValueKey('headset-profile-menu'),
                label: t('Headset profile'),
                expand: true,
                options: [
                  (value: null, label: t('None (Off)'), id: 'autoeq-off'),
                  for (final entry in sortedHeadsets)
                    (
                      value: entry.key,
                      label:
                          '${entry.value.brand} ${entry.value.model} (${entry.value.type})',
                      id: 'autoeq-${entry.key}',
                    ),
                ],
                selected: ui.autoEqProfileId,
                onSelected: ui.selectAutoEq,
              ),
              if (ui.autoEqProfileId != null) ...[
                const SizedBox(height: 8),
                Builder(
                  builder: (context) {
                    final b = eq.autoEq[ui.autoEqProfileId]!.bands;
                    final summary = [
                      for (var i = 0; i < 10; i++)
                        if (b[i] != 0)
                          '${_formatHz(eq.bandHz[i])} ${b[i] > 0 ? '+' : ''}${b[i]}',
                    ].join(' · ');
                    return Text(
                      t('Headset compensation active: {curve}', {
                        'curve': summary,
                      }),
                      style: TextStyle(color: palette.accent, fontSize: 11),
                    );
                  },
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 10),
        // 3. Equalizer preset menu + 10-band sliders
        _GroupCard(
          palette: palette,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Icon(
                    Icons.tune_rounded,
                    size: 18,
                    color: ui.eqEnabled ? palette.accent : palette.inkMuted,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      t('Equalizer'),
                      style: TextStyle(
                        color: palette.ink,
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  if (ui.eqPreset != 'flat')
                    TextButton(
                      key: const ValueKey('eq-reset-btn'),
                      onPressed: () => ui.selectEqPreset('flat'),
                      style: TextButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                      ),
                      child: Text(
                        t('Reset'),
                        style: TextStyle(color: palette.inkMuted, fontSize: 12),
                      ),
                    ),
                  Switch(
                    key: const ValueKey('eq-enable-switch'),
                    value: ui.eqEnabled,
                    onChanged: ui.setEqEnabled,
                  ),
                ],
              ),
              const SizedBox(height: 8),
              BreezeGlassMenu<String>(
                key: const ValueKey('eq-preset-menu'),
                label: t('Preset'),
                expand: true,
                options: [
                  for (final name in presetKeys)
                    (
                      value: name,
                      label: _formatPreset(name),
                      id: 'eq-preset-$name',
                    ),
                  if (selectedPreset == 'custom')
                    (
                      value: 'custom',
                      label: t('Custom'),
                      id: 'eq-preset-custom',
                    ),
                ],
                selected: selectedPreset,
                onSelected: ui.eqEnabled
                    ? (name) {
                        if (name != 'custom') ui.selectEqPreset(name);
                      }
                    : null,
              ),
              const SizedBox(height: 10),
              for (var i = 0; i < 10; i++)
                SizedBox(
                  height: 30,
                  child: Row(
                    children: [
                      SizedBox(
                        width: 54,
                        child: Text(
                          _formatHz(eq.bandHz[i]),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: palette.inkMuted,
                            fontSize: 11.5,
                          ),
                        ),
                      ),
                      Expanded(
                        child: SliderTheme(
                          data: SliderTheme.of(context).copyWith(
                            trackHeight: 3,
                            thumbShape: const RoundSliderThumbShape(
                              enabledThumbRadius: 5,
                            ),
                            overlayShape: const RoundSliderOverlayShape(
                              overlayRadius: 10,
                            ),
                          ),
                          child: Slider(
                            min: -12,
                            max: 12,
                            divisions: 24,
                            value: ui.eqBands[i].toDouble(),
                            onChanged: ui.eqEnabled
                                ? (v) => ui.setEqBand(i, v.round())
                                : null,
                          ),
                        ),
                      ),
                      SizedBox(
                        width: 42,
                        child: Text(
                          '${ui.eqBands[i] > 0 ? '+' : ''}${ui.eqBands[i]} dB',
                          maxLines: 1,
                          textAlign: TextAlign.end,
                          style: TextStyle(
                            color: palette.ink,
                            fontSize: 11.5,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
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
  }
}

class _SleepTimerSheetContent extends StatelessWidget {
  const _SleepTimerSheetContent();

  @override
  Widget build(BuildContext context) {
    final ui = BreezeScope.of(context);
    final options = <(String, Duration?, bool)>[
      ('Off', null, false),
      ('15 min', const Duration(minutes: 15), false),
      ('30 min', const Duration(minutes: 30), false),
      ('45 min', const Duration(minutes: 45), false),
      ('1 hour', const Duration(hours: 1), false),
      // A radio station never ends.
      if (!ui.isLive) ('End of track', null, true),
    ];

    return Column(
      children: [
        for (final (label, after, endOfTrack) in options)
          SizedBox(
            height: 46,
            child: BreezeMenuItem(
              key: ValueKey('timer-opt-$label'),
              label: t(label),
              selected: ui.sleepTimerLabel == label,
              onTap: () {
                ui.setSleepTimer(
                  after: after,
                  endOfTrack: endOfTrack,
                  label: label,
                );
                ui.closeSheet();
              },
            ),
          ),
      ],
    );
  }
}

class _PlaylistSheetContent extends StatefulWidget {
  const _PlaylistSheetContent();

  @override
  State<_PlaylistSheetContent> createState() => _PlaylistSheetContentState();
}

class _PlaylistSheetContentState extends State<_PlaylistSheetContent> {
  final TextEditingController _nameController = TextEditingController();

  @override
  void dispose() {
    _nameController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ui = BreezeScope.of(context);
    final palette = ui.palette;
    final playlists = ui.library.playlists;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: TextField(
                key: const ValueKey('playlist-new-input'),
                controller: _nameController,
                style: TextStyle(color: palette.ink),
                decoration: InputDecoration(
                  hintText: t('New playlist name'),
                  hintStyle: TextStyle(color: palette.inkMuted),
                  isDense: true,
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 8),
            FilledButton(
              key: const ValueKey('playlist-create-btn'),
              onPressed: () {
                ui.createPlaylist(
                  _nameController.text,
                  initialTrack: ui.sheetTrack ?? ui.currentTrack,
                );
                _nameController.clear();
                ui.closeSheet();
              },
              style: FilledButton.styleFrom(
                backgroundColor: palette.accent,
                foregroundColor: palette.accentInk,
              ),
              child: Text(t('Create')),
            ),
          ],
        ),
        const SizedBox(height: 12),
        if (playlists.isEmpty)
          Text(
            t('No playlists yet. Create one above to save the current track.'),
            style: TextStyle(color: palette.inkMuted, fontSize: 13),
          )
        else
          for (final pl in playlists)
            ListTile(
              key: ValueKey('playlist-add-${pl.id}'),
              dense: true,
              contentPadding: const EdgeInsets.symmetric(horizontal: 6),
              leading: Icon(Icons.playlist_play_rounded, color: palette.ink),
              title: Text(pl.name, style: TextStyle(color: palette.ink)),
              subtitle: Text(
                t('{count} tracks', {'count': pl.tracks.length}),
                style: TextStyle(color: palette.inkMuted, fontSize: 12),
              ),
              onTap: () {
                ui.addToPlaylist(pl.id, ui.sheetTrack);
                ui.closeSheet();
              },
            ),
      ],
    );
  }
}

class _PlayOnSheetContent extends StatelessWidget {
  final bool loadNetworkImage;

  const _PlayOnSheetContent({this.loadNetworkImage = true});

  @override
  Widget build(BuildContext context) {
    final ui = BreezeScope.of(context);
    final palette = ui.palette;
    final track = ui.currentTrack;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (track != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Row(
              children: [
                BreezeArtworkBox(
                  track: track,
                  size: 40,
                  borderRadius: 8,
                  loadNetworkImage: loadNetworkImage,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        track.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: palette.ink,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      Text(
                        track.artist,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: palette.inkMuted, fontSize: 12),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        for (final device in ui.outputChoices) ...[
          _DeviceVolumeRow(
            device: device,
            name: ui.outputName(device),
            note: device == 'This Device' && ui.systemDevice.isNotEmpty
                ? t('System default')
                : '',
            active: ui.remote == null && ui.chosenOutput == device,
            volume: ui.localVolume,
            palette: palette,
            onSelect: () {
              ui.selectDevice(device);
              ui.stopRemote(take: true);
            },
            onVolumeChanged: ui.setLocalVolume,
          ),
          const SizedBox(height: 8),
        ],
        const SizedBox(height: 8),
        Text(
          t('Other devices'),
          style: TextStyle(
            color: palette.ink,
            fontSize: 13,
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: 6),
        if (ui.cloudUser == null)
          Text(
            t('Sign in to Breeze Cloud to control your other devices.'),
            key: const ValueKey('playon-signin-hint'),
            style: TextStyle(color: palette.inkMuted, fontSize: 12),
          )
        else if (ui.remoteDevices.isEmpty)
          Text(
            t('No other devices are online.'),
            style: TextStyle(color: palette.inkMuted, fontSize: 12),
          )
        else
          for (final d in ui.remoteDevices)
            _RemoteDeviceCard(device: d, palette: palette),
      ],
    );
  }
}

/// What a signed-in device is, from the platform it reports.
IconData remoteDeviceIcon(String platform) => switch (platform) {
  'android-tv' || 'tv' => Icons.tv_rounded,
  'android' || 'android-phone' || 'ios' => Icons.smartphone_rounded,
  'windows' || 'linux' || 'macos' || 'desktop' => Icons.computer_rounded,
  _ => Icons.devices_rounded,
};

/// Another signed-in device: what it plays, controls for it, and moving
/// playback in either direction.
class _RemoteDeviceCard extends StatelessWidget {
  final Json device;
  final BreezePalette palette;

  const _RemoteDeviceCard({required this.device, required this.palette});

  @override
  Widget build(BuildContext context) {
    final ui = BreezeScope.of(context);
    final id = '${device['deviceId'] ?? device['id']}';
    final playback = object(device['playback']);
    final track = object(playback['track']);
    final playing = playback['playing'] == true;
    final controlled = ui.remote?.deviceId == id;
    final volume = (playback['volume'] as num? ?? 0.7).toDouble().clamp(
      0.0,
      1.0,
    );
    Widget control(String command, IconData icon, String label) => IconButton(
      key: ValueKey('playon-$command-$id'),
      onPressed: () => ui.controlDevice(id, command),
      icon: Icon(icon, color: palette.ink),
      tooltip: t(label),
    );
    return Padding(
      key: ValueKey('playon-remote-$id'),
      padding: const EdgeInsets.only(bottom: 8),
      child: _GroupCard(
        palette: palette,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            InkWell(
              key: ValueKey('playon-open-$id'),
              onTap: controlled ? null : () => ui.startRemote(id),
              borderRadius: BorderRadius.circular(10),
              child: Row(
                children: [
                  Icon(
                    remoteDeviceIcon('${device['platform'] ?? ''}'),
                    key: ValueKey('playon-icon-$id'),
                    color: controlled ? palette.accent : palette.ink,
                    size: 20,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '${device['deviceName'] ?? device['name'] ?? ''}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: palette.ink,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        if (track.isNotEmpty)
                          Text(
                            '${track['title'] ?? ''}',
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
                ],
              ),
            ),
            if (track.isNotEmpty) ...[
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  control('previous', Icons.skip_previous_rounded, 'Previous'),
                  control(
                    playing ? 'pause' : 'resume',
                    playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
                    playing ? 'Pause' : 'Play',
                  ),
                  control('next', Icons.skip_next_rounded, 'Next'),
                ],
              ),
              Row(
                children: [
                  Icon(
                    Icons.volume_down_rounded,
                    size: 18,
                    color: palette.inkMuted,
                  ),
                  Expanded(
                    child: _RemoteVolume(
                      key: ValueKey('playon-volume-$id'),
                      value: volume,
                      onChanged: (v) =>
                          ui.controlDevice(id, 'volume', {'value': v}),
                    ),
                  ),
                ],
              ),
            ],
            Wrap(
              spacing: 8,
              children: [
                if (controlled)
                  TextButton(
                    key: ValueKey('playon-stop-$id'),
                    onPressed: ui.stopRemote,
                    child: Text(t('Disconnect remote')),
                  )
                else if (track.isNotEmpty)
                  TextButton(
                    key: ValueKey('playon-control-$id'),
                    onPressed: () => ui.startRemote(id),
                    child: Text(t('Control from here')),
                  ),
                if (!controlled && ui.localTrack != null)
                  TextButton(
                    key: ValueKey('playon-send-$id'),
                    onPressed: () => ui.transferTo(id),
                    child: Text(t('Play on this device')),
                  ),
                if (track.isNotEmpty)
                  TextButton(
                    key: ValueKey('playon-bring-$id'),
                    onPressed: () => ui.bringHere(id),
                    child: Text(t('Continue here')),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// Follows the finger locally and sends the volume when it is released.
class _RemoteVolume extends StatefulWidget {
  final double value;
  final ValueChanged<double> onChanged;
  const _RemoteVolume({
    super.key,
    required this.value,
    required this.onChanged,
  });

  @override
  State<_RemoteVolume> createState() => _RemoteVolumeState();
}

class _RemoteVolumeState extends State<_RemoteVolume> {
  double? _drag;

  @override
  void didUpdateWidget(_RemoteVolume old) {
    super.didUpdateWidget(old);
    if (old.value != widget.value) _drag = null;
  }

  @override
  Widget build(BuildContext context) => Slider(
    value: _drag ?? widget.value,
    onChanged: (v) => setState(() => _drag = v),
    onChangeEnd: widget.onChanged,
  );
}

class _DeviceVolumeRow extends StatelessWidget {
  final String device, name, note;
  final bool active;
  final double volume;
  final BreezePalette palette;
  final VoidCallback onSelect;
  final ValueChanged<double> onVolumeChanged;

  const _DeviceVolumeRow({
    required this.device,
    required this.name,
    required this.note,
    required this.active,
    required this.volume,
    required this.palette,
    required this.onSelect,
    required this.onVolumeChanged,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      key: ValueKey('playon-device-$device'),
      onTap: onSelect,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(14),
        child: Container(
          height: 48,
          decoration: BoxDecoration(
            color: palette.ink.withValues(alpha: 0.08),
            border: Border.all(
              color: active
                  ? palette.accent.withValues(alpha: 0.55)
                  : palette.hairline,
            ),
            borderRadius: BorderRadius.circular(14),
          ),
          child: Stack(
            alignment: AlignmentDirectional.centerStart,
            children: [
              if (active)
                FractionallySizedBox(
                  widthFactor: volume.clamp(0.08, 1.0),
                  heightFactor: 1,
                  child: Container(
                    color: palette.accent.withValues(alpha: 0.24),
                  ),
                ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 14),
                child: Row(
                  children: [
                    Icon(
                      _deviceIcon(name == t(device) ? device : name),
                      size: 19,
                      color: active ? palette.accent : palette.ink,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: palette.ink,
                          fontSize: 13.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    if (note.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                        child: Text(
                          note,
                          style: TextStyle(
                            color: palette.inkMuted,
                            fontSize: 12,
                          ),
                        ),
                      ),
                    if (active)
                      Icon(
                        Icons.check_rounded,
                        size: 19,
                        color: palette.accent,
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  static IconData _deviceIcon(String name) {
    final lower = name.toLowerCase();
    if (lower == 'this device') return Icons.computer_rounded;
    if (lower.contains('headphone') ||
        lower.contains('headset') ||
        lower.contains('airpods') ||
        lower.contains('earpods') ||
        lower.contains('buds') ||
        lower.contains('lightspeed') ||
        lower.contains('xm4') ||
        lower.contains('xm5')) {
      return Icons.headphones_rounded;
    }
    if (lower.contains('hdmi') ||
        lower.contains('displayport') ||
        lower.contains('monitor') ||
        lower.contains('tv')) {
      return Icons.tv_rounded;
    }
    return Icons.speaker_rounded;
  }
}

class _ProfileSheetContent extends StatefulWidget {
  final bool loadNetworkImage;

  const _ProfileSheetContent({this.loadNetworkImage = true});

  @override
  State<_ProfileSheetContent> createState() => _ProfileSheetContentState();
}

class _ProfileSheetContentState extends State<_ProfileSheetContent> {
  late final TextEditingController _nameController;
  bool _initialized = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_initialized) {
      final ui = BreezeScope.of(context);
      _nameController = TextEditingController(text: ui.displayProfileName);
      _initialized = true;
    }
  }

  @override
  void dispose() {
    _nameController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ui = BreezeScope.of(context);
    final palette = ui.palette;
    final signedIn = ui.cloudUser != null;
    final hasCustomPhoto = ui.profileAvatarPath != null;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _GroupCard(
          palette: palette,
          child: Column(
            children: [
              GestureDetector(
                onTap: ui.onPickAvatar == null
                    ? null
                    : () => ui.pickProfileAvatar(),
                child: Stack(
                  clipBehavior: Clip.none,
                  children: [
                    BreezeProfileAvatar(
                      avatarPath: ui.profileAvatarPath,
                      avatarUrl: ui.cloudAvatarUrl,
                      displayName: ui.displayProfileName,
                      size: 76,
                      palette: palette,
                      loadNetworkImage: widget.loadNetworkImage,
                    ),
                    Positioned(
                      right: -2,
                      bottom: -2,
                      child: Container(
                        width: 26,
                        height: 26,
                        decoration: BoxDecoration(
                          color: palette.accent,
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: palette.surfaceElevated,
                            width: 2,
                          ),
                        ),
                        child: Icon(
                          Icons.photo_camera_rounded,
                          size: 13,
                          color: palette.accentInk,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  FilledButton.tonalIcon(
                    key: const ValueKey('profile-choose-photo'),
                    onPressed: ui.onPickAvatar == null
                        ? null
                        : () => ui.pickProfileAvatar(),
                    icon: const Icon(Icons.photo_library_rounded, size: 16),
                    label: Text(
                      hasCustomPhoto ? t('Change photo') : t('Choose photo'),
                    ),
                    style: FilledButton.styleFrom(
                      shape: const StadiumBorder(),
                      visualDensity: VisualDensity.compact,
                    ),
                  ),
                  if (hasCustomPhoto) ...[
                    const SizedBox(width: 8),
                    OutlinedButton(
                      key: const ValueKey('profile-remove-photo'),
                      onPressed: () => ui.setProfileAvatarPath(null),
                      style: OutlinedButton.styleFrom(
                        shape: const StadiumBorder(),
                        visualDensity: VisualDensity.compact,
                      ),
                      child: Text(t('Remove')),
                    ),
                  ],
                ],
              ),
              const SizedBox(height: 14),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      key: const ValueKey('profile-name-input'),
                      controller: _nameController,
                      style: TextStyle(color: palette.ink, fontSize: 13.5),
                      onSubmitted: (v) {
                        ui.setProfileName(v);
                        ui.showToast(t('Profile updated.'));
                      },
                      decoration: InputDecoration(
                        labelText: t('Display name'),
                        labelStyle: TextStyle(color: palette.inkMuted),
                        hintText: t('Your name'),
                        hintStyle: TextStyle(color: palette.inkMuted),
                        filled: true,
                        fillColor: palette.ink.withValues(alpha: 0.06),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12),
                          borderSide: BorderSide(color: palette.hairline),
                        ),
                        isDense: true,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  FilledButton(
                    key: const ValueKey('profile-save-name'),
                    onPressed: () {
                      ui.setProfileName(_nameController.text);
                      ui.showToast(t('Profile updated.'));
                    },
                    style: FilledButton.styleFrom(
                      backgroundColor: palette.accent,
                      foregroundColor: palette.accentInk,
                      shape: const StadiumBorder(),
                    ),
                    child: Text(t('Save')),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  t('Shown in the sidebar and when joining Breeze Together.'),
                  style: TextStyle(color: palette.inkMuted, fontSize: 11.5),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),
        _GroupCard(
          palette: palette,
          child: Row(
            children: [
              Icon(
                signedIn ? Icons.cloud_done_rounded : Icons.cloud_outlined,
                color: signedIn ? palette.accent : palette.inkMuted,
                size: 20,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      signedIn
                          ? '${ui.cloudUser?['email'] ?? t('Breeze Cloud')}'
                          : t('Breeze Cloud'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: palette.ink,
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    Text(
                      signedIn
                          ? t(
                              'Library & playlists sync across devices. Photos stay local.',
                            )
                          : t(
                              'Sign in to sync your library & playlists. Photos stay on this device.',
                            ),
                      style: TextStyle(color: palette.inkMuted, fontSize: 11.5),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              TextButton(
                key: const ValueKey('profile-open-cloud'),
                onPressed: () {
                  if (!signedIn && ui.cloud != null) {
                    ui.openSheet(BreezeSheetType.signIn);
                    return;
                  }
                  ui.closeSheet();
                  ui.setRoute(BreezeRoute.settings);
                },
                child: Text(signedIn ? t('Manage') : t('Sign in')),
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),
        OutlinedButton.icon(
          key: const ValueKey('profile-open-replay'),
          onPressed: () {
            ui.closeSheet();
            ui.closeBigPlayer();
            ui.setRoute(BreezeRoute.replay);
          },
          icon: const Icon(Icons.auto_awesome_rounded, size: 18),
          label: Text(t('Replay')),
        ),
        const SizedBox(height: 6),
        OutlinedButton.icon(
          key: const ValueKey('profile-open-settings'),
          onPressed: () {
            ui.closeSheet();
            ui.setRoute(BreezeRoute.settings);
          },
          icon: const Icon(Icons.settings_rounded, size: 18),
          label: Text(t('Settings')),
        ),
      ],
    );
  }
}

class _GroupCard extends StatelessWidget {
  final BreezePalette palette;
  final Widget child;

  const _GroupCard({required this.palette, required this.child});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: palette.ink.withValues(alpha: 0.06),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: palette.hairline),
      ),
      child: child,
    );
  }
}

/// The title, and all four modes below it in one gliding glass panel.
/// Behind glass tabs in a sheet: that is glass already, so this only shades it.
BoxDecoration _shade(BreezePalette palette) => BoxDecoration(
  borderRadius: BorderRadius.circular(20),
  gradient: LinearGradient(
    begin: Alignment.topCenter,
    end: Alignment.bottomCenter,
    colors: [
      palette.ink.withValues(alpha: 0.12),
      palette.ink.withValues(alpha: 0.05),
    ],
  ),
  border: Border.all(color: palette.ink.withValues(alpha: 0.16)),
);

class _SpatialSound extends StatelessWidget {
  const _SpatialSound();

  /// Mode, name, and what a narrow phone has room for.
  static const _modes = [
    (eq.SpatialMode.off, 'Off', 'Off'),
    (eq.SpatialMode.wide, 'Wide Stage', 'Wide'),
    (eq.SpatialMode.immersive, '3D Binaural', '3D'),
    (eq.SpatialMode.surround, '360° Surround', '360°'),
  ];

  @override
  Widget build(BuildContext context) {
    final ui = BreezeScope.of(context), palette = ui.palette;
    final on = ui.spatialMode != eq.SpatialMode.off;
    return LayoutBuilder(
      builder: (context, box) {
        final short =
            box.maxWidth < MediaQuery.textScalerOf(context).scale(384);
        final name = _modes.firstWhere((m) => m.$1 == ui.spatialMode).$2;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(
                  Icons.surround_sound_rounded,
                  size: 18,
                  color: on ? palette.accent : palette.inkMuted,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    t('Spatial Sound'),
                    style: TextStyle(
                      color: palette.ink,
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                if (short && on)
                  Text(
                    t(name),
                    style: TextStyle(
                      color: palette.inkMuted,
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 10),
            BreezeGlassTabs<eq.SpatialMode>(
              key: const ValueKey('spatial-mode'),
              tabs: [
                for (final (mode, full, brief) in _modes)
                  (mode, t(short ? brief : full), 'spatial-mode-${mode.name}'),
              ],
              selected: ui.spatialMode,
              onSelected: ui.setSpatialMode,
              height: 40,
              background: _shade(palette),
            ),
          ],
        );
      },
    );
  }
}
