import 'dart:async';
import 'package:flutter/material.dart';
import '../state/breeze_scope.dart';
import '../theme/tokens.dart';

/// Choices side by side in one row, which scrolls sideways where they do not
/// fit. `id` is the widget key.
class BreezeFilterChips extends StatelessWidget {
  final List<({String value, String label, String id})> options;
  final String selected;
  final ValueChanged<String> onSelected;

  const BreezeFilterChips({
    super.key,
    required this.options,
    required this.selected,
    required this.onSelected,
  });

  @override
  Widget build(BuildContext context) {
    final palette = BreezeScope.of(context).palette;
    return SizedBox(
      height: 34,
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: [
            for (final (:value, :label, :id) in options)
              Padding(
                padding: const EdgeInsets.only(right: 8),
                child: Semantics(
                  button: true,
                  selected: value == selected,
                  child: Builder(
                    builder: (chip) => Material(
                      color: value == selected
                          ? palette.ink
                          : palette.surfaceElevated,
                      shape: StadiumBorder(
                        side: BorderSide(
                          color: value == selected
                              ? Colors.transparent
                              : palette.hairline,
                        ),
                      ),
                      child: InkWell(
                        key: ValueKey(id),
                        customBorder: const StadiumBorder(),
                        onTap: () {
                          onSelected(value);
                          // One at the edge comes fully into view.
                          unawaited(
                            Scrollable.ensureVisible(
                              chip,
                              alignment: 0.5,
                              duration: BreezeTokens.motion(
                                chip,
                                const Duration(milliseconds: 220),
                              ),
                              curve: Curves.easeOutCubic,
                            ),
                          );
                        },
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 14),
                          child: Center(
                            child: Text(
                              label,
                              style: TextStyle(
                                color: value == selected
                                    ? palette.canvas
                                    : palette.ink,
                                fontSize: 12.5,
                                fontWeight: FontWeight.w600,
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
