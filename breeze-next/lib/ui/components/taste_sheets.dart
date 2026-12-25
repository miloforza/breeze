import 'package:flutter/material.dart';
import '../../src/interests.dart';
import '../i18n/i18n.dart';
import '../state/breeze_scope.dart';
import '../state/ui_controller.dart';

/// Picks favourite styles and artists, which Home and AutoPlay then follow.
class InterestsSheet extends StatefulWidget {
  const InterestsSheet({super.key});

  @override
  State<InterestsSheet> createState() => _InterestsSheetState();
}

class _InterestsSheetState extends State<InterestsSheet> {
  final _artists = TextEditingController();
  late final Set<String> _genres;
  bool _ready = false, _all = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_ready) return;
    _ready = true;
    final library = BreezeScope.of(context).library;
    _genres = library.interests('genres').toSet();
    _artists.text = library.interests('artists').join('\n');
  }

  @override
  void dispose() {
    _artists.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ui = BreezeScope.of(context), palette = ui.palette;
    // Brazil's own styles are close at hand in Portuguese, like the rest of
    // the world's in "Show all".
    final near = ui.language == 'pt-BR' ? const ['brazil', 'core'] : const ['core'];
    final shown = [
      for (final group in near)
        ...interestGenres.where((g) => g.group == group),
      ...interestGenres.where(
        (g) => !near.contains(g.group) && (_all || _genres.contains(g.id)),
      ),
    ];
    final hint = TextStyle(color: palette.inkMuted, fontSize: 12.5);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          t('Choose as many or as few as you like. You can change these anytime.'),
          style: hint,
        ),
        const SizedBox(height: 14),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final g in shown)
              _Chip(
                key: ValueKey('interest-${g.id}'),
                label: t(g.label),
                on: _genres.contains(g.id),
                onTap: () => setState(() {
                  if (!_genres.remove(g.id) && _genres.length < 20) {
                    _genres.add(g.id);
                  }
                }),
              ),
            if (!_all)
              _Chip(
                key: const ValueKey('interests-all'),
                label: t('Show all'),
                icon: Icons.expand_more_rounded,
                on: false,
                onTap: () => setState(() => _all = true),
              ),
          ],
        ),
        const SizedBox(height: 18),
        Text(
          t('Artists you like'),
          style: TextStyle(
            color: palette.ink,
            fontSize: 14,
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: 8),
        TextField(
          key: const ValueKey('interests-artists'),
          controller: _artists,
          minLines: 2,
          maxLines: 5,
          style: TextStyle(color: palette.ink, fontSize: 14),
          decoration: InputDecoration(
            hintText: t('One per line, or separated by commas'),
            hintStyle: TextStyle(color: palette.inkMuted, fontSize: 13.5),
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(14)),
          ),
        ),
        const SizedBox(height: 14),
        FilledButton(
          key: const ValueKey('interests-save'),
          onPressed: () => ui.saveInterests(
            genres: _genres,
            artists: _artists.text.split(RegExp(r'[\n,]')),
          ),
          child: Text(t('Save interests')),
        ),
      ],
    );
  }
}

class _Chip extends StatelessWidget {
  final String label;
  final IconData? icon;
  final bool on;
  final VoidCallback onTap;
  const _Chip({
    super.key,
    required this.label,
    required this.on,
    required this.onTap,
    this.icon,
  });

  @override
  Widget build(BuildContext context) {
    final palette = BreezeScope.of(context).palette;
    final ink = on ? palette.accentInk : palette.ink;
    return Semantics(
      button: true,
      selected: on,
      child: Material(
        color: on ? palette.accent : palette.ink.withValues(alpha: 0.08),
        shape: StadiumBorder(
          side: BorderSide(color: on ? palette.accent : palette.hairline),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Flexible(
                  child: Text(
                    label,
                    style: TextStyle(
                      color: ink,
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                if (icon != null) Icon(icon, size: 18, color: ink),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Chooses what Breeze forgets.
class ClearHistorySheet extends StatefulWidget {
  const ClearHistorySheet({super.key});

  @override
  State<ClearHistorySheet> createState() => _ClearHistorySheetState();
}

class _ClearHistorySheetState extends State<ClearHistorySheet> {
  bool _listening = true, _searches = true, _interests = false, _dislikes = false;

  @override
  Widget build(BuildContext context) {
    final ui = BreezeScope.of(context), palette = ui.palette;
    Widget part(
      String id,
      String label,
      String note,
      bool on,
      ValueChanged<bool> onChanged,
    ) => SwitchListTile(
      key: ValueKey('clear-$id'),
      contentPadding: EdgeInsets.zero,
      value: on,
      onChanged: (v) => setState(() => onChanged(v)),
      title: Text(t(label), style: TextStyle(color: palette.ink, fontSize: 14)),
      subtitle: Text(
        t(note),
        style: TextStyle(color: palette.inkMuted, fontSize: 12),
      ),
    );
    final hint = TextStyle(color: palette.inkMuted, fontSize: 12.5);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        part(
          'listening',
          'Listening history',
          'Recently played, songs already played in the queue, and how much you listened to each song.',
          _listening,
          (v) => _listening = v,
        ),
        part(
          'searches',
          'Searches',
          'Recent searches and artists you opened.',
          _searches,
          (v) => _searches = v,
        ),
        part(
          'interests',
          'Genres & interests',
          'The genres and artists you picked.',
          _interests,
          (v) => _interests = v,
        ),
        part(
          'dislikes',
          'Dislikes & hidden songs',
          'Songs you disliked or hid from suggestions.',
          _dislikes,
          (v) => _dislikes = v,
        ),
        const SizedBox(height: 8),
        Text(
          t(
            ui.cloudUser != null
                ? 'Clears it on every device signed in to your account.'
                : 'Only this device.',
          ),
          style: hint,
        ),
        const SizedBox(height: 2),
        Text(t('Your likes, playlists, downloads and settings stay.'), style: hint),
        const SizedBox(height: 14),
        FilledButton(
          key: const ValueKey('clear-confirm'),
          onPressed: _listening || _searches || _interests || _dislikes
              ? () => ui.clearData(
                  listening: _listening,
                  searches: _searches,
                  interests: _interests,
                  dislikes: _dislikes,
                )
              : null,
          child: Text(t('Clear')),
        ),
      ],
    );
  }
}

/// The picked styles and artists in one line.
String interestSummary(BreezeUiController ui) => [
  for (final id in ui.library.interests('genres'))
    ...interestGenres.where((g) => g.id == id).map((g) => t(g.label)),
  ...ui.library.interests('artists'),
].join(', ');
