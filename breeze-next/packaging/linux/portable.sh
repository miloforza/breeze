#!/usr/bin/env bash
# An AppImage that also starts where the player library is not installed, such
# as on a Steam Deck. Run on Ubuntu 24.04 after package.sh:
#   packaging/linux/portable.sh X.Y.Z
# It carries libmpv, SQLite, libsecret and SDL (controllers) with everything
# they need. AppRun
# uses a carried library only when the system has none of that name.
set -euo pipefail
export LC_ALL=C
cd "$(dirname "$0")/../.."
version=${1:?Usage: packaging/linux/portable.sh X.Y.Z}
out="$PWD/build/dist/linux"
work=$(mktemp -d "$PWD/build/portable.XXXXXXXX")
trap 'rm -rf "$work"' EXIT
name="Breeze-$version-linux-x86_64"
tar -xzf "$out/$name.tar.gz" -C "$work"
app="$work/$name"
mkdir "$app/carried"
cache=$(ldconfig -p)
for soname in libmpv.so.2 libsqlite3.so.0 libsecret-1.so.0 libSDL2-2.0.so.0; do
  path=$(awk -v so="$soname" '$1 == so && /x86-64/ {print $NF; exit}' <<< "$cache")
  [[ -f $path ]] || { echo "Missing here: $soname" >&2; exit 1; }
  { echo "$soname => $path"; ldd "$path"; } | awk '$2 == "=>" && $3 ~ /^\// {print $1, $3}'
done | sort -u | while read -r soname path; do
  case $soname in
    # The C library must be the system's own.
    libc.so.*|libm.so.*|libdl.so.*|libpthread.so.*|librt.so.*|libresolv.so.*|\
    libgcc_s.so.*|libstdc++.so.*) ;;
    *) cp -L "$path" "$app/carried/$soname" ;;
  esac
done
test -s "$app/carried/libmpv.so.2"
test -s "$app/carried/libSDL2-2.0.so.0"
cat > "$app/AppRun" <<'RUN'
#!/bin/bash
here=$(dirname "$(readlink -f "$0")")
dir=$(mktemp -d "${XDG_RUNTIME_DIR:-/tmp}/breeze.XXXXXXXX") || exit 1
trap 'rm -rf -- "$dir"' EXIT
have=" $({ ldconfig -p || /sbin/ldconfig -p; } 2>/dev/null | awk '/x86-64/ {print $1}' | tr '\n' ' ') "
for lib in "$here"/carried/*; do
  so=${lib##*/}
  [[ $have == *" $so "* ]] || ln -s "$lib" "$dir/$so"
done
LD_LIBRARY_PATH="$dir${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}" "$here/breeze_next" "$@"
RUN
chmod 755 "$app/AppRun"
ln -s breeze-desktop.png "$app/.DirIcon"
runtime="$work/runtime"
curl -fsSL --retry 3 https://github.com/AppImage/type2-runtime/releases/download/20251108/runtime-x86_64 -o "$runtime"
(cd "$work" && echo '2fca8b443c92510f1483a883f60061ad09b46b978b2631c807cd873a47ec260d  runtime' | sha256sum --check)
image="$work/$name-portable.AppImage"
mksquashfs "$app" "$image" -offset "$(stat -c %s "$runtime")" -noappend -all-root -no-progress -quiet
dd if="$runtime" of="$image" conv=notrunc status=none
chmod 755 "$image"
mv "$image" "$out/"
ls -l "$out"
