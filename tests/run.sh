#!/bin/sh
# Run all unit tests:
#   - Lua modules, inside the system mpv (no window, no audio)
#   - the Steam shortcut helper, the yt-dlp updater and the Deck sensor
#     probe, with Python's unittest
#   - the stick and trigger logic of the mpv patch, in C
here=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
status=0
mpv --no-config --idle=once --vo=null --ao=null --really-quiet \
    --msg-level=all=error,run=info --script="$here/run.lua" || status=1
out=$(python3 -m unittest "$here/test_steam_shortcut.py" "$here/test_update_yt_dlp.py" \
    "$here/test_deck_sensors.py" 2>&1) || status=1
printf '%s\n' "$out" | tail -n 3
# The mpv patch's stick and trigger logic (D97, D98): the header the patch
# adds (all "+" lines) is taken out of it and built with
# tests/test_gamepad_axes.c.
if command -v "${CC:-cc}" >/dev/null 2>&1; then
    tmp=$(mktemp -d)
    awk '/^\+\+\+ b\/input\/sdl_gamepad_analog\.h/ { f = 1; next }
         f && /^@@/ { next }
         f && /^\+/ { print substr($0, 2); next }
         f { exit }' \
        "$here/../packaging/flatpak/patches/mpv-gamepad-axes.patch" > "$tmp/sdl_gamepad_analog.h"
    if [ -s "$tmp/sdl_gamepad_analog.h" ] && "${CC:-cc}" -std=c11 -Wall -Wextra -Werror -I"$tmp" \
        -o "$tmp/test_gamepad_axes" "$here/test_gamepad_axes.c"; then
        "$tmp/test_gamepad_axes" || status=1
    else
        echo "[gamepad] could not build the test from the patch" >&2
        status=1
    fi
    rm -f "$tmp/sdl_gamepad_analog.h" "$tmp/test_gamepad_axes"
    rmdir "$tmp"
else
    echo "[gamepad] skipped: no C compiler"
fi
# Release bookkeeping: the current version needs a CHANGELOG.md section
# (the GitHub release text) and a <release> in the metainfo.
version=$(sed -n 's/^return "\(.*\)"$/\1/p' \
    "$here/../app/share/deckvideoplayer/mpv/scripts/deckplayer/dvp/version.lua")
"$here/../scripts/release-notes.sh" >/dev/null || status=1
grep -q "<release version=\"$version\"" \
    "$here/../packaging/flatpak/io.github.nicocarbone.DeckVideoPlayer.metainfo.xml" ||
    { echo "metainfo has no <release> for $version" >&2; status=1; }
exit $status
