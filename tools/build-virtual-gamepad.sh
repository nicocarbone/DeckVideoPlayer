#!/bin/sh
# Build tools/virtual-gamepad.c into .dev/virtual-gamepad.so with the
# Flatpak's SDK: the library is preloaded into the app's mpv, so it has to
# match the runtime. tools/headless-run.sh runs this when GAMEPAD_TRACE is
# set; it does nothing when the library is newer than the source.
set -eu
root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
manifest=$root/packaging/flatpak/io.github.nicocarbone.DeckVideoPlayer.yml
version=$(sed -n "s/^runtime-version: *['\"]\{0,1\}\([^'\"]*\).*/\1/p" "$manifest")
src=$root/tools/virtual-gamepad.c
out=$root/.dev/virtual-gamepad.so
if [ -f "$out" ] && [ "$out" -nt "$src" ]; then
    exit 0
fi
mkdir -p "$root/.dev"
flatpak run --filesystem="$root" --command=sh "org.freedesktop.Sdk//$version" -c \
    'gcc -shared -fPIC -O2 -Wall -o "$1" "$2" $(pkg-config --cflags sdl2) -ldl -lpthread' \
    sh "$out" "$src"
echo "built $out"
