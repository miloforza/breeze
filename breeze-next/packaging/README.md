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
the distribution terms of the bundled libraries before raising the version.

To release, raise `version:` in `breeze-next/pubspec.yaml` and add
`release-notes/desktop-vX.Y.Z.md` in the same pull request. Once that is in
main, [start-desktop-release.yml](../../.github/workflows/start-desktop-release.yml)
makes the tag `desktop-vX.Y.Z` and runs
[release-desktop.yml](../../.github/workflows/release-desktop.yml) on it. A
version that already has its tag is left alone. Pushing the tag by hand
still works.

The built packages wait in the `breeze-desktop-release` environment until one of
its required reviewers approves. Without a required reviewer there, a new
version in main starts nothing. A tag pushed by hand does not check that.

The publish job uses `--verify-tag --latest=false` to preserve Android's
latest release. It has no Android signing step or signing environment.

## Adding macOS

There is no macOS app yet. When there is one, it belongs in the same release,
so the same version, tag and approval cover it and
`start-desktop-release.yml` stays as it is:

1. Add a macOS runner with `platform: macos` to the matrix in
   `release-desktop.yml`, with its own build, test and package steps. They leave
   the files and their `SHA256SUMS.txt` in `build/dist/macos`. Steps
   without a `runner.os` condition run there too.
2. In the publish job, copy the macOS files to `out`, add `macos` to the
   checksum line, and correct the number of files and the release title.
3. Teach `lib/desktop/updates.dart` the macOS file. Until then a Mac counts as
   the Linux `.tar.gz`.
