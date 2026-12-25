#!/usr/bin/env bash
# One Flatpak file for Breeze's own releases, made from the portable AppImage:
#   packaging/flatpak/build.sh X.Y.Z Breeze-X.Y.Z-linux-x86_64-portable.AppImage <out-dir>
# The manifest writes its devices as metadata: Flatpak before 1.16 has no --device=input.
# Needs flatpak, flatpak-builder and appstream-compose, and flathub as a user remote.
set -euo pipefail
export LC_ALL=C
id=io.github.miloforza.breeze
version=$1 image=$(realpath "$2") out=$(realpath "$3")
here=$(cd "$(dirname "$0")" && pwd)
[[ $version =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]
runtime=$(sed -nE 's/.*"runtime-version": "([^"]+)".*/\1/p' "$here/$id.json")
work=$(mktemp -d "$out/flatpak.XXXXXXXX")
trap 'rm -rf "$work"' EXIT
flatpak install --user -y --noninteractive flathub "org.gnome.Platform//$runtime" "org.gnome.Sdk//$runtime"

cd "$work"
"$image" --appimage-extract >/dev/null
app="$work/source/app"
mkdir source && mv squashfs-root source/app
# Only what the runtime does not bring itself.
have=$(flatpak run --user --command=sh "org.gnome.Platform//$runtime" -c \
  'ls /usr/lib/x86_64-linux-gnu /usr/lib/x86_64-linux-gnu/*/lib 2>/dev/null')
[ "$(grep -c '\.so' <<<"$have")" -gt 200 ]
for lib in "$app"/carried/*; do
  if grep -qxF "${lib##*/}" <<<"$have"; then rm "$lib"; fi
done
echo "Carried in the Flatpak: $(ls "$app/carried" | tr '\n' ' ')"
test -s "$app/carried/libmpv.so.2"
mv "$app/breeze-desktop.png" source/app.png
rm -f "$app"/{AppRun,.DirIcon,README.txt,breeze-desktop,breeze-desktop.desktop}
cat > source/start.sh <<'RUN'
#!/bin/sh
export LD_LIBRARY_PATH="/app/breeze/carried${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
exec /app/breeze/breeze_next "$@"
RUN
sed "s/^Icon=.*/Icon=$id/" "$here/../linux/breeze-desktop.desktop" > source/app.desktop
sed "s/@VERSION@/$version/; s/@DATE@/$(date +%F)/" "$here/metainfo.xml" > source/metainfo.xml
cp "$here/$id.json" .
flatpak-builder --user --disable-rofiles-fuse --repo=repo built "$id.json"
flatpak build-bundle repo "$out/Breeze-$version-linux-x86_64.flatpak" "$id" \
  --runtime-repo=https://flathub.org/repo/flathub.flatpakrepo
ls -l "$out/Breeze-$version-linux-x86_64.flatpak"
