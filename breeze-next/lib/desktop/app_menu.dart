import 'dart:io';

/// The desktop entry's name, the same as in Breeze's packages and as the
/// window's own name (linux/runner/my_application.cc).
const desktopEntryId = 'breeze-desktop';

const _mark = 'X-Breeze-AppImage=true';

/// Adds an AppImage to the app menu. Without an entry the desktop does not know
/// which app the window belongs to: KDE then leaves the player's buttons out of
/// the taskbar preview. Packages bring their own entry, and one that somebody
/// else wrote stays as it is. Returns whether anything was written.
///
/// The desktop prefers a user's own entry to a package's. So once there is a
/// package, the entry of an AppImage used before has to go, or the menu would
/// open that old one for ever.
Future<bool> addToAppMenu({Map<String, String>? environment}) async {
  final env = environment ?? Platform.environment;
  final image = env['APPIMAGE'] ?? '', mounted = env['APPDIR'] ?? '';
  final home = env['HOME'] ?? '';
  if (home.isEmpty) return false;
  try {
    final system = (env['XDG_DATA_DIRS'] ?? '').isEmpty
        ? '/usr/local/share:/usr/share'
        : env['XDG_DATA_DIRS']!;
    final own = env['XDG_DATA_HOME'] ?? '';
    final data = own.startsWith('/') ? own : '$home/.local/share';
    final entry = File('$data/applications/$desktopEntryId.desktop');
    final before = await entry.exists() ? await entry.readAsString() : null;
    if (before != null && !before.contains(_mark)) return false;
    for (final dir in system.split(':')) {
      final packaged = File('$dir/applications/$desktopEntryId.desktop');
      if (packaged.path != entry.path && packaged.existsSync()) {
        if (before != null) await entry.delete();
        return false;
      }
    }
    if (image.isEmpty || mounted.isEmpty) return false;
    if (image.contains(RegExp(r'[\x00-\x1f]'))) return false;

    final icon = File('$data/icons/hicolor/512x512/apps/$desktopEntryId.png');
    final picture = File('$mounted/$desktopEntryId.png');
    if (!await icon.exists() && await picture.exists()) {
      await icon.parent.create(recursive: true);
      await picture.copy(icon.path);
    }
    final text = desktopEntry(image, icon: icon.path);
    if (text == before) return false;
    await entry.parent.create(recursive: true);
    // In one step, so the desktop never reads half an entry.
    final fresh = File('${entry.path}.new');
    await fresh.writeAsString(text, flush: true);
    await fresh.rename(entry.path);
    return true;
  } on FileSystemException {
    return false; // A read-only home: Breeze works without it.
  }
}

/// Hidden by the desktop once [image] is gone, because of `TryExec`. The icon
/// is a path, because a running desktop does not notice new icon names.
String desktopEntry(String image, {required String icon}) {
  final path = image.replaceAll(r'\', r'\\');
  final quoted = image
      .replaceAllMapped(RegExp(r'[\\"`$]'), (m) => '\\${m[0]}')
      .replaceAll(r'\', r'\\')
      .replaceAll('%', '%%');
  return '''
[Desktop Entry]
Type=Application
Name=Breeze
GenericName=Music Player
Exec="$quoted"
TryExec=$path
Icon=${icon.replaceAll(r'\', r'\\')}
Terminal=false
Categories=AudioVideo;Audio;Player;Music;
StartupWMClass=$desktopEntryId
$_mark
''';
}
