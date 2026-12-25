import 'dart:async';
import 'package:flutter/material.dart';
import '../../src/scrobble.dart';
import '../i18n/i18n.dart';
import '../state/breeze_scope.dart';
import '../state/ui_controller.dart';

/// The steps of connecting a service, shared by the sheet and the TV panel.
mixin ScrobbleFlow<T extends StatefulWidget> on State<T> {
  final first = TextEditingController(), second = TextEditingController();
  String? problem;
  bool busy = false;

  /// The Last.fm page to say yes on, while waiting for that.
  String? page;
  Timer? _poll;
  bool _asking = false;
  int _asked = 0;
  Scrobbler? _scrobbler;

  @override
  void dispose() {
    _poll?.cancel();
    _scrobbler?.cancelLastFm();
    first.dispose();
    second.dispose();
    super.dispose();
  }

  Future<void> connect(BreezeUiController ui) async {
    final scrobbler = _scrobbler = ui.scrobbler;
    if (scrobbler == null || busy) return;
    setState(() {
      busy = true;
      problem = null;
    });
    try {
      if (ui.scrobbleService == ScrobbleService.listenbrainz) {
        await scrobbler.connectListenBrainz(first.text);
        if (mounted) _done(ui);
      } else {
        final url = await scrobbler.startLastFm(
          key: first.text,
          secret: second.text,
        );
        if (!mounted) return;
        setState(() => page = url);
        unawaited(ui.openLink(url));
        _asked = 0;
        _poll?.cancel();
        _poll = Timer.periodic(
          const Duration(seconds: 4),
          (timer) => unawaited(_check(ui, scrobbler, timer)),
        );
      }
    } on ScrobbleError catch (e) {
      if (mounted) setState(() => problem = t(e.message));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _check(BreezeUiController ui, Scrobbler s, Timer timer) async {
    if (_asking) return;
    _asking = true;
    try {
      if (await s.finishLastFm()) {
        timer.cancel();
        if (mounted) _done(ui);
      } else if (++_asked > 150) {
        _again(timer, t('That took too long. Try again.'));
      }
    } on ScrobbleError catch (e) {
      if (!e.again) _again(timer, t(e.message));
    } finally {
      _asking = false;
    }
  }

  void _again(Timer timer, String why) {
    timer.cancel();
    if (!mounted) return;
    setState(() {
      page = null;
      problem = why;
    });
  }

  void _done(BreezeUiController ui) {
    ui
      ..closeSheet()
      ..showToast(t('Connected to {service}', {
        'service': ui.scrobbleService.label,
      }));
  }
}

String scrobbleHelp(BreezeUiController ui) => t(
  ui.scrobbleService == ScrobbleService.listenbrainz
      ? 'Copy your user token from your ListenBrainz settings and paste it here.'
      : ui.scrobbler?.needsOwnKey == true
      ? 'Last.fm gives everyone a free API key. Create one, then paste its key and secret here.'
      : 'Last.fm opens in your browser and asks whether Breeze may add what you play.',
);

/// One line under the switch in Settings.
String scrobbleStatus(Scrobbler scrobbler, ScrobbleService s) {
  if (!scrobbler.connected(s)) return t('Not connected.');
  final problem = scrobbler.problem(s);
  if (problem.isNotEmpty) return t(problem);
  final name = t('Connected as {name}', {'name': scrobbler.name(s)});
  final waiting = scrobbler.waiting(s);
  return waiting == 0
      ? name
      : '$name · ${t('{count} waiting to be sent', {'count': waiting})}';
}

/// Connects Last.fm or ListenBrainz.
class ScrobbleSheet extends StatefulWidget {
  const ScrobbleSheet({super.key});

  @override
  State<ScrobbleSheet> createState() => _ScrobbleSheetState();
}

class _ScrobbleSheetState extends State<ScrobbleSheet> with ScrobbleFlow {
  @override
  Widget build(BuildContext context) {
    final ui = BreezeScope.of(context), palette = ui.palette;
    final brainz = ui.scrobbleService == ScrobbleService.listenbrainz;
    final fields = brainz || ui.scrobbler?.needsOwnKey == true;
    final muted = TextStyle(color: palette.inkMuted, fontSize: 13, height: 1.4);
    Widget field(String id, TextEditingController text, String hint) => Padding(
      padding: const EdgeInsets.only(top: 10),
      child: TextField(
        key: ValueKey(id),
        controller: text,
        obscureText: true,
        autocorrect: false,
        enableSuggestions: false,
        onSubmitted: (_) => unawaited(connect(ui)),
        style: TextStyle(color: palette.ink, fontSize: 14),
        decoration: InputDecoration(
          hintText: hint,
          hintStyle: TextStyle(color: palette.inkMuted),
          isDense: true,
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
        ),
      ),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (page case final url?) ...[
          Text(
            t('Say yes to Breeze on the Last.fm page. This closes by itself.'),
            key: const ValueKey('scrobble-waiting'),
            style: muted,
          ),
          const SizedBox(height: 14),
          const LinearProgressIndicator(minHeight: 2),
          const SizedBox(height: 10),
          TextButton(
            key: const ValueKey('scrobble-open-again'),
            onPressed: () => unawaited(ui.openLink(url)),
            child: Text(t('Open the page again')),
          ),
        ] else ...[
          Text(scrobbleHelp(ui), style: muted),
          if (fields) ...[
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: TextButton.icon(
                key: const ValueKey('scrobble-get-key'),
                onPressed: () => unawaited(
                  ui.openLink(
                    brainz
                        ? Scrobbler.listenBrainzTokenPage
                        : Scrobbler.lastFmKeyPage,
                  ),
                ),
                icon: const Icon(Icons.open_in_new_rounded, size: 16),
                label: Text(
                  brainz ? t('Open ListenBrainz settings') : t('Create a key'),
                ),
              ),
            ),
            field('scrobble-first', first, brainz ? t('User token') : 'API key'),
            if (!brainz) field('scrobble-second', second, 'Shared secret'),
          ],
          if (problem case final text?) ...[
            const SizedBox(height: 10),
            Text(
              text,
              key: const ValueKey('scrobble-problem'),
              style: TextStyle(color: palette.likePink, fontSize: 12.5),
            ),
          ],
          const SizedBox(height: 14),
          FilledButton(
            key: const ValueKey('scrobble-connect'),
            onPressed: busy ? null : () => unawaited(connect(ui)),
            style: FilledButton.styleFrom(
              backgroundColor: palette.accent,
              foregroundColor: palette.accentInk,
            ),
            child: Text(t('Connect')),
          ),
          const SizedBox(height: 8),
          Text(
            t('Kept in this device’s password store, never in a plain file.'),
            style: muted.copyWith(fontSize: 11.5),
          ),
        ],
      ],
    );
  }
}
