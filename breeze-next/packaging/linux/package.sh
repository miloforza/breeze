#!/usr/bin/env bash
set -euo pipefail
export LC_ALL=C
cd "$(dirname "$0")/../.."
version=${1:?Usage: packaging/linux/package.sh X.Y.Z}
[[ $version =~ ^[0-9]+\.[0-9]+\.[0-9]+$ && $(uname -m) == x86_64 ]]
bundle="$PWD/build/linux/x64/release/bundle"
out="$PWD/build/dist/linux"
mkdir -p "$out"
work=$(mktemp -d "$PWD/build/package.XXXXXXXX")
trap 'rm -rf "$work"' EXIT
name="Breeze-$version-linux-x86_64"
app="$work/$name"
cp -a "$bundle" "$app"
test -x "$app/breeze_next"
test -s "$app/lib/libapp.so"
test -s "$app/data/icudtl.dat"
cp packaging/linux/{README.txt,breeze-desktop.desktop,breeze-desktop.png} "$app/"
ln -s breeze_next "$app/breeze-desktop"
desktop-file-validate "$app/breeze-desktop.desktop"

# Check the launcher with its own RPATH, then the plugins as loaded by Flutter.
audit() {
  local deps
  if ! deps=$(ldd "$1" 2>&1) || [[ $deps == *"not found"* ]]; then
    printf 'ldd failed for %s\n%s\n' "$1" "$deps" >&2
    exit 1
  fi
  echo "ldd: $(basename "$1") OK"
}
unset LD_LIBRARY_PATH
audit "$app/breeze_next"
for lib in "$app"/lib/*.so*; do
  LD_LIBRARY_PATH="$app/lib" audit "$lib"
done
# Dart opens mpv and SQLite dynamically, so ldd on the launcher misses them.
cache=$(ldconfig -p)
for soname in libmpv.so.2 libsqlite3.so.0 libsecret-1.so.0 libgtk-3.so.0; do
  path=$(awk -v so="$soname" '$1 == so && /x86-64/ {print $NF; exit}' <<< "$cache")
  [[ -f $path ]] || { echo "Missing runtime: $soname" >&2; exit 1; }
  audit "$path"
done

tar --sort=name --owner=0 --group=0 --numeric-owner -C "$work" -czf "$work/$name.tar.gz" "$name"
tar -tzf "$work/$name.tar.gz" "$name/breeze_next" >/dev/null

packaging/linux/appimage.sh "$version" "$work/$name.tar.gz" "$work"

cp packaging/linux/{install-update,io.github.miloforza.breeze.policy} "$work/"
rpmbuild -bb --quiet --define "_topdir $work/rpm" --define "_sourcedir $work" \
  --define "desktop_version $version" packaging/linux/breeze.spec
rpmfile="breeze-desktop-$version-1.x86_64.rpm"
cp "$work/rpm/RPMS/x86_64/$rpmfile" "$work/"
requires=$(rpm -qp --requires "$work/$rpmfile")
for dep in gtk3 libsecret mpv-libs sqlite-libs; do
  grep -Fx "$dep" <<< "$requires"
done
mkdir "$work/unpacked"
(cd "$work/unpacked" && rpm2cpio "../$rpmfile" | cpio --quiet -idm)
diff -qr --no-dereference "$bundle" "$work/unpacked/opt/breeze" --exclude='breeze-desktop*' --exclude=README.txt --exclude=install-update
test -x "$work/unpacked/opt/breeze/install-update"
echo 'RPM payload verified'

packaging/linux/deb.sh "$version" "$work/$name.tar.gz" "$work"
debfile="breeze-desktop_${version}_amd64.deb"

cd "$work"
files=("$name.tar.gz" "$name.AppImage" "$rpmfile" "$debfile")
sha256sum "${files[@]}" > SHA256SUMS.txt
sha256sum --check --strict SHA256SUMS.txt
mv "${files[@]}" SHA256SUMS.txt "$out/"
