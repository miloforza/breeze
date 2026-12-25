import 'package:flutter/material.dart';
import '../i18n/i18n.dart';
import '../state/breeze_scope.dart';
import '../state/ui_controller.dart';
import '../theme/glass_surface.dart';
import '../theme/tokens.dart';

/// Says which device the player is controlling, with one tap to bring the
/// music here. It takes no room while Breeze plays on this device.
class BreezeRemoteBanner extends StatelessWidget {
  /// Tells the banner at the mini player from the one in the Big Player.
  final String place;
  final EdgeInsets margin;
  const BreezeRemoteBanner({
    super.key,
    required this.place,
    this.margin = EdgeInsets.zero,
  });

  static const height = 40.0;

  @override
  Widget build(BuildContext context) {
    final ui = BreezeScope.of(context);
    final remote = ui.remote, palette = ui.palette;
    return AnimatedSize(
      duration: BreezeTokens.motion(context, const Duration(milliseconds: 260)),
      curve: Curves.easeOutCubic,
      alignment: Alignment.bottomCenter,
      child: remote == null
          ? const SizedBox(width: double.infinity)
          : Padding(
              padding: margin,
              child: Center(
                heightFactor: 1,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 460),
                  child: BreezeGlassSurface(
                    key: ValueKey('remote-banner-$place'),
                    borderRadius: BorderRadius.circular(999),
                    appearance: ui.glassAppearance,
                    themeMode: ui.themeMode,
                    liquid: true,
                    soften: true,
                    child: Material(
                      type: MaterialType.transparency,
                      child: SizedBox(
                        height: height,
                        child: Row(
                          children: [
                            Expanded(
                              child: InkWell(
                                key: ValueKey('remote-devices-$place'),
                                onTap: () =>
                                    ui.openSheet(BreezeSheetType.playOn),
                                customBorder: const StadiumBorder(),
                                child: Padding(
                                  padding: const EdgeInsets.only(left: 14),
                                  child: Row(
                                    children: [
                                      Icon(
                                        Icons.devices_rounded,
                                        size: 17,
                                        color: palette.accent,
                                      ),
                                      const SizedBox(width: 8),
                                      Expanded(
                                        child: Text(
                                          remote.deviceName,
                                          semanticsLabel: t(
                                            'Controlling {name}',
                                            {'name': remote.deviceName},
                                          ),
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            color: palette.ink,
                                            fontSize: 13,
                                            fontWeight: FontWeight.w600,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                            // Long translations shrink rather than push out
                            // the device's name.
                            Flexible(
                              flex: 2,
                              child: TextButton(
                              key: ValueKey('remote-take-$place'),
                              onPressed: () => ui.stopRemote(take: true),
                              style: TextButton.styleFrom(
                                foregroundColor: palette.accent,
                                visualDensity: VisualDensity.compact,
                                textStyle: const TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              child: FittedBox(
                                fit: BoxFit.scaleDown,
                                child: Text(t('Play on this device')),
                              ),
                            ),
                            ),
                            IconButton(
                              key: ValueKey('remote-stop-$place'),
                              onPressed: ui.stopRemote,
                              visualDensity: VisualDensity.compact,
                              icon: Icon(
                                Icons.close_rounded,
                                size: 17,
                                color: palette.inkMuted,
                              ),
                              tooltip: t(
                                'Stop controlling {name} without pausing it.',
                                {'name': remote.deviceName},
                              ),
                            ),
                            const SizedBox(width: 2),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
    );
  }
}
