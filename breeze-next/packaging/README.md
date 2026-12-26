# Breeze desktop packages

Run these commands from `breeze-next/` in the full repository. Use Flutter
3.50.3 stable with the checked-in lockfile. The numeric part of the development
version (`0.1.0-beta.1`) supplies the desktop build name (`0.1.0`).

## Linux x86-64

The Ubuntu 24.04 build dependencies are in
[release-desktop.yml](../../.github/workflows/release-desktop.yml). Packaging
uses GNU tar, curl, desktop-file-utils, squashfs-tools, rpmbuild, rpm2cpio
and cpio. The script downloads and verifies the pinned AppImage runtime.
FUSE is unnecessary for packaging or verification.

```bash
flutter pub get --enforce-lockfile
dart analyze
BREEZE_RUN_LIVE=0 flutter test --no-pub --reporter expanded
flutter build linux --release --no-pub --build-name=0.1.0
packaging/linux/package.sh 0.1.0
(cd build/dist/linux && sha256sum --check --strict SHA256SUMS.txt)
```

Use the Ubuntu job for distribution. Local builds can require newer glibc
versions. The tarball contains the Flutter bundle and uses the
[host runtime libraries](linux/README.txt). The AppImage carries libmpv, SQLite,
libsecret and SDL for systems without them, such as a Steam Deck. The Fedora RPM installs under
`/opt/breeze` with a menu entry and the command `breeze-desktop`. The package
name avoids a collision with KDE's Breeze theme.

The Flatpak is made from the AppImage, which carries libmpv and the other
libraries. It needs flatpak, flatpak-builder, appstream-compose and
flathub as a user remote:

```bash
packaging/flatpak/build.sh 0.1.0 build/dist/linux/Breeze-0.1.0-linux-x86_64.AppImage build/dist/linux
```

The workflow also installs the Flatpak and opens it before accepting it.

## Windows x64

Use PowerShell 7, Visual Studio with Desktop development with C++ and
the x64 VC++ redistributable files, stable MSVC Rust via rustup, and Inno
Setup 6 with `ISCC.exe` on PATH. Enable Windows Developer Mode for plugin
symlinks. Build first so tests can load the packaged SQLite DLL.

```powershell
$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $true
$env:BREEZE_RUN_LIVE = '0'
flutter pub get --enforce-lockfile
dart analyze
flutter build windows --release --no-pub --build-name=0.1.0
$env:PATH = "$PWD\build\windows\x64\runner\Release;$env:PATH"
flutter test --no-pub --reporter expanded
./packaging/windows/package.ps1 -Version 0.1.0
```

The portable ZIP and per-user installer in `build/dist/windows` contain
the same Release directory. Extract the entire ZIP before running Breeze.
The workflow checks each platform's SHA-256 manifest and verifies all seven
files again after artifact transfer. The packages are unsigned.

## Release checks

PRs and manual runs only build and upload test artifacts. Download both
artifacts from a manual run on main. Test on a clean Windows PC and Fedora
KDE, including playback, seeking, media keys, keyring storage, resizing,
search restoration and installer upgrades. Check the release version and
the distribution terms of the bundled libraries before tagging.

Only a pushed `desktop-vX.Y.Z` tag matching the numeric pubspec version on
a commit reachable from `origin/main` publishes a desktop release. The
publish job uses `--verify-tag --latest=false` to preserve Android's latest
release. It has no Android signing step or signing environment.
