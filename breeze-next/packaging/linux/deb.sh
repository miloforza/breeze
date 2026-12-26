#!/usr/bin/env bash
# Makes the Debian/Ubuntu package from the Linux tarball, with the same layout as the RPM.
#   packaging/linux/deb.sh X.Y.Z Breeze-X.Y.Z-linux-x86_64.tar.gz <out-dir>
set -euo pipefail
export LC_ALL=C
version=$1 tarball=$(realpath "$2") out=$(realpath "$3")
here=$(cd "$(dirname "$0")" && pwd)
[[ $version =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]
work=$(mktemp -d "$out/deb.XXXXXXXX")
trap 'rm -rf "$work"' EXIT
root="$work/root" app="$work/root/opt/breeze"
mkdir -p "$app" "$root/usr/bin" "$root/DEBIAN"
tar -xzf "$tarball" --strip-components=1 -C "$app"
ln -s ../../opt/breeze/breeze_next "$root/usr/bin/breeze-desktop"
install -Dm644 "$here/breeze-desktop.desktop" "$root/usr/share/applications/breeze-desktop.desktop"
install -Dm644 "$here/breeze-desktop.png" "$root/usr/share/icons/hicolor/512x512/apps/breeze-desktop.png"
install -m755 "$here/install-update" "$app/install-update"
install -Dm644 "$here/io.github.miloforza.breeze.policy" "$root/usr/share/polkit-1/actions/io.github.miloforza.breeze.policy"

# The oldest system it can start on: the newest glibc symbol it uses.
glibc=$(find "$app" -type f \( -name '*.so*' -o -name breeze_next \) -exec objdump -T {} + |
  grep -oE 'GLIBC_[0-9]+\.[0-9]+' | sort -Vu | tail -1)
[[ $glibc == GLIBC_2.* ]]
cat > "$root/DEBIAN/control" <<CONTROL
Package: breeze-desktop
Version: $version
Architecture: amd64
Maintainer: miloforza <miloforza@users.noreply.github.com>
Installed-Size: $(du -sk --exclude=DEBIAN "$root" | cut -f1)
Depends: libc6 (>= ${glibc#GLIBC_}), libstdc++6, libgtk-3-0t64 | libgtk-3-0, libsecret-1-0, libmpv2, libsqlite3-0, libegl1, libgles2, libxi6, libx11-6
Recommends: pulseaudio-utils, pkexec | policykit-1, curl
Section: sound
Priority: optional
Homepage: https://github.com/miloforza/breeze
Description: Breeze music player
 Breeze desktop music player with native playback and media controls.
CONTROL
find "$root" -type d -exec chmod 755 {} +

deb="$out/breeze-desktop_${version}_amd64.deb"
# xz: Debian and older Ubuntu read it too.
dpkg-deb --root-owner-group -Zxz --build "$root" "$deb" >/dev/null
dpkg-deb -x "$deb" "$work/unpacked"
diff -qr --no-dereference "$app" "$work/unpacked/opt/breeze"
test -x "$work/unpacked/usr/bin/../../opt/breeze/breeze_next"
echo "DEB payload verified, needs ${glibc/_/ }"
