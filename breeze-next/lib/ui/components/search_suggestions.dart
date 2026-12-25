import 'package:flutter/material.dart';
import '../../src/search.dart';
import '../i18n/i18n.dart';
import '../state/breeze_scope.dart';
import '../theme/glass_surface.dart';
import '../theme/tokens.dart';

/// What a half-typed search may become: words to search for, and artists,
/// albums and songs with their pictures. Glass that floats over the page, at
/// most [maxHeight] tall.
class SearchSuggestions extends StatelessWidget {
  final bool loadNetworkImage;
  final VoidCallback? onChosen;
  final double maxHeight;
  const SearchSuggestions({
    super.key,
    this.loadNetworkImage = true,
    this.onChosen,
    this.maxHeight = double.infinity,
  });

  @override
  Widget build(BuildContext context) {
    final ui = BreezeScope.of(context), palette = ui.palette;
    final list = ui.suggestions;
    return AnimatedSize(
      duration: BreezeTokens.isReducedMotion(context)
          ? Duration.zero
          : const Duration(milliseconds: 160),
      curve: Curves.easeOutCubic,
      alignment: Alignment.topCenter,
      child: list.isEmpty
          ? const SizedBox(width: double.infinity)
          // Counts as the field itself, so pressing here keeps it open.
          : TextFieldTapRegion(
              child: ConstrainedBox(
              constraints: BoxConstraints(maxHeight: maxHeight),
              child: BreezeGlassSurface(
                key: const ValueKey('search-suggestions'),
                borderRadius: BorderRadius.circular(18),
                appearance: ui.glassAppearance,
                themeMode: ui.themeMode,
                liquid: true,
                elevatedSheet: true,
                child: Material(
                type: MaterialType.transparency,
                child: SingleChildScrollView(
                primary: false,
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (final (i, s) in list.indexed)
                      InkWell(
                        key: ValueKey('search-suggestion-$i'),
                        onTap: () {
                          FocusManager.instance.primaryFocus?.unfocus();
                          ui.chooseSuggestion(s);
                          onChosen?.call();
                        },
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 7,
                          ),
                          child: Row(
                            children: [
                              SizedBox.square(
                                dimension: 34,
                                child: SuggestionPicture(
                                  suggestion: s,
                                  loadNetworkImage: loadNetworkImage,
                                ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      s.text,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        color: palette.ink,
                                        fontSize: 14,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                    if (suggestionNote(s) case final note
                                        when note.isNotEmpty)
                                      Text(
                                        note,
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
                              if (s.recent)
                                IconButton(
                                  key: ValueKey('search-forget-$i'),
                                  onPressed: () =>
                                      ui.removeRecentSearch(s.text),
                                  visualDensity: VisualDensity.compact,
                                  icon: Icon(
                                    Icons.close_rounded,
                                    size: 18,
                                    color: palette.inkMuted,
                                  ),
                                  tooltip: t('Remove'),
                                ),
                            ],
                          ),
                        ),
                      ),
                    if (list.every((s) => s.recent) && list.length > 1)
                      InkWell(
                        key: const ValueKey('search-clear-recent'),
                        onTap: ui.clearRecentSearches,
                        child: SizedBox(
                          width: double.infinity,
                          height: 42,
                          child: Center(
                            child: Text(
                              t('Clear recent searches'),
                              style: TextStyle(
                                color: palette.likePink,
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                              ),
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
    );
  }
}

String suggestionNote(SearchSuggestion s) => switch (s.kind) {
  _ when s.recent => t('Recently searched'),
  'artist' => t('Artist'),
  'album' => [t('Album'), if (s.subtitle.isNotEmpty) s.subtitle].join(' · '),
  _ => s.subtitle,
};

class SuggestionPicture extends StatelessWidget {
  final SearchSuggestion suggestion;
  final bool loadNetworkImage;
  const SuggestionPicture({
    super.key,
    required this.suggestion,
    required this.loadNetworkImage,
  });

  @override
  Widget build(BuildContext context) {
    final palette = BreezeScope.of(context).palette;
    final icon = Icon(
      suggestion.recent
          ? Icons.history_rounded
          : suggestion.kind == 'artist'
          ? Icons.person_rounded
          : Icons.search_rounded,
      size: 20,
      color: palette.inkMuted,
    );
    if (suggestion.thumbnail.isEmpty || !loadNetworkImage) return icon;
    return ClipRRect(
      borderRadius: BorderRadius.circular(
        suggestion.kind == 'artist' ? 99 : 7,
      ),
      child: Image.network(
        suggestion.thumbnail,
        fit: BoxFit.cover,
        cacheHeight: 96,
        errorBuilder: (_, _, _) => icon,
      ),
    );
  }
}
