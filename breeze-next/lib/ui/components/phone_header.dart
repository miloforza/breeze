import 'package:flutter/material.dart';
import '../i18n/i18n.dart';
import '../state/breeze_scope.dart';
import '../state/ui_controller.dart';
import '../theme/breeze_brand.dart';
import '../theme/tokens.dart';
import 'glass_tabs.dart';
import 'profile_avatar.dart';

/// The top of Home, Podcasts, Radio and Quran on phones. The pages stay loaded
/// and share it, so the lens glides from one category to the next.
class BreezePhoneHeader extends StatelessWidget {
  final bool loadNetworkImage;
  const BreezePhoneHeader({super.key, this.loadNetworkImage = true});

  static const _routes = {
    'music': BreezeRoute.home,
    'podcasts': BreezeRoute.podcasts,
    'radio': BreezeRoute.radio,
    'quran': BreezeRoute.quran,
  };

  @override
  Widget build(BuildContext context) {
    final ui = BreezeScope.of(context);
    final palette = ui.palette;
    final modes = [
      for (final m in breezeModes)
        if (ui.modeEnabled(m.$1)) m,
    ];
    return Column(
      children: [
        Row(
          children: [
            BreezeWordmark(
              palette: palette,
              fontSize: 24,
              onTap: ui.registerWordmarkTap,
            ),
            // Android only has a beta of this app so far.
            if (ui.phone != null)
              Container(
                key: const ValueKey('home-beta-tag'),
                margin: const EdgeInsets.only(left: 7, top: 3),
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                decoration: ShapeDecoration(
                  color: palette.brandDot.withValues(alpha: 0.14),
                  shape: StadiumBorder(
                    side: BorderSide(
                      color: palette.brandDot.withValues(alpha: 0.45),
                    ),
                  ),
                ),
                child: Text(
                  'beta',
                  style: TextStyle(
                    color: ui.themeMode == BreezeThemeMode.light
                        ? palette.ink
                        : palette.brandDot,
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    height: 1.2,
                  ),
                ),
              ),
            const Spacer(),
            IconButton(
              key: const ValueKey('home-together-btn'),
              onPressed: () => ui.openSheet(BreezeSheetType.together),
              icon: Icon(
                Icons.groups_2_outlined,
                color: ui.togetherActive ? palette.accent : palette.ink,
              ),
              tooltip: t('Breeze Together'),
            ),
            const SizedBox(width: 4),
            Semantics(
              button: true,
              label: t('Profile'),
              child: InkWell(
                key: const ValueKey('home-profile-btn'),
                onTap: () => ui.openSheet(BreezeSheetType.profile),
                customBorder: const CircleBorder(),
                child: Padding(
                  padding: const EdgeInsets.all(7),
                  child: BreezeProfileAvatar(
                    avatarPath: ui.profileAvatarPath,
                    avatarUrl: ui.cloudAvatarUrl,
                    displayName: ui.displayProfileName,
                    size: 34,
                    palette: palette,
                    loadNetworkImage: loadNetworkImage,
                  ),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        // Nothing to switch between when only one category is on.
        if (modes.length > 1) ...[
          ConstrainedBox(
            constraints: BoxConstraints(maxWidth: 108.0 * modes.length + 6),
            child: BreezeGlassTabs(
              height: 40,
              tabs: [
                for (final (mode, label) in modes)
                  (_routes[mode]!, t(label), 'mode-$mode'),
              ],
              selected: ui.route,
              onSelected: ui.setRoute,
            ),
          ),
          const SizedBox(height: 18),
        ],
      ],
    );
  }
}
