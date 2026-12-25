import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show PlatformException;

import '../i18n/i18n.dart';
import '../state/phone_actions.dart';
import '../theme/tokens.dart';

/// The icon Breeze has on the Home Screen of an iPhone.
class AppIconPicker extends StatefulWidget {
  final ApplePhone phone;
  final BreezePalette palette;
  const AppIconPicker({super.key, required this.phone, required this.palette});

  @override
  State<AppIconPicker> createState() => _AppIconPickerState();
}

class _AppIconPickerState extends State<AppIconPicker> {
  bool _busy = false;
  String? _error;

  Future<void> _pick(AppIcon icon) async {
    if (_busy || icon == widget.phone.icon) return;
    setState(() => _busy = true);
    try {
      await widget.phone.setIcon(icon);
      _error = null;
    } on PlatformException {
      _error = t('Could not change the icon. Try again.');
    }
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final palette = widget.palette, now = widget.phone.icon;
    final muted = TextStyle(color: palette.inkMuted, fontSize: 12);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(t('App icon'), style: TextStyle(color: palette.ink)),
          const SizedBox(height: 10),
          Wrap(
            spacing: 14,
            runSpacing: 10,
            children: [
              for (final icon in AppIcon.values)
                Semantics(
                  button: true,
                  selected: icon == now,
                  child: InkWell(
                    key: ValueKey('app-icon-${icon.name}'),
                    borderRadius: BorderRadius.circular(18),
                    onTap: () => unawaited(_pick(icon)),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        AnimatedContainer(
                          duration: BreezeTokens.motion(
                            context,
                            const Duration(milliseconds: 180),
                          ),
                          padding: const EdgeInsets.all(3),
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(18),
                            border: Border.all(
                              width: 2,
                              color: icon == now
                                  ? palette.accent
                                  : Colors.transparent,
                            ),
                          ),
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(13),
                            child: Image.asset(
                              'assets/icons/${icon.name}.webp',
                              width: 56,
                              height: 56,
                              excludeFromSemantics: true,
                            ),
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          t(icon.label),
                          style: icon == now
                              ? muted.copyWith(color: palette.ink)
                              : muted,
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            _error ??
                t(
                  'With dark Home Screen icons, iOS shows a darker version of the one you pick.',
                ),
            style: muted,
          ),
        ],
      ),
    );
  }
}
