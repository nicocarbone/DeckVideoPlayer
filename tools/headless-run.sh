#!/bin/sh
# Run the app inside a headless gamescope, drive it with tools/mpv-ipc.py,
# then quit. No window opens and no display is needed.
#
#   tools/headless-run.sh [options] [-- mpv-ipc steps...]
#
# Options (environment variables):
#   MODE=dev|flatpak   dev = source tree + system mpv (default),
#                      flatpak = installed io.github.nicocarbone.DeckVideoPlayer
#   MEDIA=DIR          library folder (default: .dev/test-media/Videos)
#   EXTRA_FOLDER=DIR   a second library folder (e.g. a mounted network share)
#   W=1280 H=800       virtual screen size (try W=3840 H=2160 for a TV)
#   HDR=1              gamescope HDR output (--hdr-enabled --hdr-debug-force-output)
#   DEVICE=deck-oled   device profile written to the test config
#   REMEMBER=no        [playback] remember_settings = no in the test config
#   LOG=FILE           where to write the combined log (default: .dev/headless.log)
#   TIMEOUT=60         hard time limit in seconds
#   KEEP=1             keep resume data (.dev/headless/data) from the previous run
#   SURROUND=1         start with headphone_surround = yes
#   NIGHT=1            start with night_mode = yes
#   MOTION=full        [display] motion = off|blend|light|medium|full (D108)
#   TVMIX=1            start with tv_speakers = yes
#   AWAKE=yes|no       keep_awake setting (default yes)
#   COOKIES=FILE       [online] cookies_file = FILE (a test cookies file for
#                      yt-dlp; online videos, D84)
#   SLANG=spa,eng      [playback] subtitle_languages (default: the template's)
#   HINTS=keyboard     [interface] button_hints = auto|controller|keyboard (D118;
#                      auto is the controller's here: game mode)
#   LIST_SORT=date     [online] list_sort (lists of online videos, D100)
#   XWAYLAND2=1        two Xwayland servers, app on the second one (like
#                      SteamOS game mode, where Steam has the first)
#   RATES=48,60        force refresh_rates (headless gamescope reports a single
#                      rate, so this is how to exercise the request/verify path)
#   OSMOCK=1           run tools/mock-opensubtitles.py and point the app at it
#                      (port 8765; its request log is appended to LOG)
#   OSMOCK_LOGIN=1     also set a mock account (username/password)
#   MPV_EXTRA="…"      extra mpv arguments (e.g. --msg-level=all=v)
#   HWDEC=no           [playback] hwdec in the test config (no: software
#                      decoding, for a GPU whose memory is full)
#   LAVAPIPE=1         render on the CPU (Mesa's lavapipe from the runtime,
#                      mpv --gpu-sw; implies HWDEC=no) when the GPU is busy
#                      or out of memory. MODE=flatpak only. Slow; gshot:
#                      captures come out black (use shot: while a video
#                      shows). HDR=1 still gets an HDR10 swapchain if the
#                      gamescope layer extension is installed (DEVELOPMENT §5)
#   GAMEPAD_TRACE=FILE a virtual controller replays FILE (from
#                      tools/gamepad-trace.py) at the step "gamepad:".
#                      MODE=flatpak only: the system mpv has no SDL gamepad
#                      support. Needs the Flatpak's SDK (D97)
#   PLEX_WRITE=1       let the app report progress/watched state to Plex
#                      servers (default: read-only, so tests never change the
#                      owner's watch history). Plex sign-in for tests:
#                      tools/plex-dev-account.py .dev/headless/data (KEEP=1)
#   JELLYFIN_WRITE=1   the same for Jellyfin servers. Sign-in for tests:
#                      tools/jellyfin-dev-account.py .dev/headless/data (KEEP=1)
#
# Examples:
#   tools/headless-run.sh -- gshot:/tmp/library.png
#   HDR=1 DEVICE=deck-oled tools/headless-run.sh -- key:DOWN key:ENTER sleep:2 key:i shot:/tmp/info.png
#   MODE=flatpak tools/headless-run.sh -- key:ENTER sleep:2 get:hwdec-current
#
# Exits non-zero if mpv failed: a crash, an error status, or not having
# quit by TIMEOUT. gamescope's own status says nothing (see the gotcha about
# "Segmentation fault" in docs/DEVELOPMENT.md).
#
# The IPC socket lives in /tmp/dvp-ipc.sock (Unix socket paths must stay
# under ~108 characters). The test config/data dir is .dev/headless/ and is
# recreated on every run, so runs are reproducible.

set -eu
root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
MODE=${MODE:-dev}
MEDIA=${MEDIA:-$root/.dev/test-media/Videos}
W=${W:-1280}; H=${H:-800}
DEVICE=${DEVICE:-auto}
LOG=${LOG:-$root/.dev/headless.log}
TIMEOUT=${TIMEOUT:-60}
SOCK=/tmp/dvp-ipc.sock
CFG=$root/.dev/headless

[ "${1:-}" = "--" ] && shift

if [ ! -d "$MEDIA" ]; then
    echo "No media in $MEDIA - run tools/make-test-media.sh first" >&2
    exit 1
fi

# KEEP=1 keeps resume data from the previous run (to test resume behaviour).
if [ "${KEEP:-0}" = 1 ]; then rm -rf "$CFG/config" "$SOCK"; else rm -rf "$CFG" "$SOCK"; fi
mkdir -p "$CFG/config" "$CFG/data" "$(dirname "$LOG")"
# Escape characters special in a sed replacement (\, &, and the | delimiter).
media_esc=$(printf '%s' "$MEDIA" | sed 's/[\\&|]/\\&/g')
downloads_esc=$(printf '%s' "$CFG/downloads" | sed 's/[\\&|]/\\&/g')
sed -e "s|^folder = .*|folder = $media_esc|" \
    -e "s|^device = .*|device = $DEVICE|" \
    -e "s|^removable_media = .*|removable_media = no|" \
    -e "s|^download_folder = .*|download_folder = $downloads_esc|" \
    "$root/app/share/deckvideoplayer/config.ini" > "$CFG/config/config.ini"
if [ -n "${EXTRA_FOLDER:-}" ]; then
    extra_esc=$(printf '%s' "$EXTRA_FOLDER" | sed 's/[\\&|]/\\&/g')
    sed -i "0,/^folder = .*/s||&\nfolder = $extra_esc|" "$CFG/config/config.ini"
fi
if [ -n "${RATES:-}" ]; then
    sed -i "s|^refresh_rates = .*|refresh_rates = $RATES|" "$CFG/config/config.ini"
fi
if [ "${SURROUND:-0}" = 1 ]; then
    sed -i "s|^headphone_surround = .*|headphone_surround = yes|" "$CFG/config/config.ini"
fi
if [ -n "${MOTION:-}" ]; then
    sed -i "s|^motion = .*|motion = $MOTION|" "$CFG/config/config.ini"
fi
if [ "${NIGHT:-0}" = 1 ]; then
    sed -i "s|^night_mode = .*|night_mode = yes|" "$CFG/config/config.ini"
fi
if [ "${TVMIX:-0}" = 1 ]; then
    sed -i "s|^tv_speakers = .*|tv_speakers = yes|" "$CFG/config/config.ini"
fi
if [ -n "${REMEMBER:-}" ]; then
    sed -i "s|^remember_settings = .*|remember_settings = $REMEMBER|" "$CFG/config/config.ini"
fi
if [ -n "${SLANG:-}" ]; then
    sed -i "s|^subtitle_languages = .*|subtitle_languages = $SLANG|" "$CFG/config/config.ini"
fi
if [ -n "${COOKIES:-}" ]; then
    cookies_esc=$(printf '%s' "$COOKIES" | sed 's/[\\&|]/\\&/g')
    sed -i "s|^cookies_file = .*|cookies_file = $cookies_esc|" "$CFG/config/config.ini"
fi
if [ -n "${AWAKE:-}" ]; then
    sed -i "s|^keep_awake = .*|keep_awake = $AWAKE|" "$CFG/config/config.ini"
fi
[ "${LAVAPIPE:-0}" = 1 ] && HWDEC=${HWDEC:-no}
if [ -n "${HWDEC:-}" ]; then
    sed -i "s|^hwdec = .*|hwdec = $HWDEC|" "$CFG/config/config.ini"
fi
if [ -n "${LIST_SORT:-}" ]; then
    sed -i "s|^list_sort = .*|list_sort = $LIST_SORT|" "$CFG/config/config.ini"
fi
if [ -n "${HINTS:-}" ]; then
    sed -i "s|^button_hints = .*|button_hints = $HINTS|" "$CFG/config/config.ini"
fi

gs_args="--backend headless -W $W -H $H"
[ "${XWAYLAND2:-0}" = 1 ] && gs_args="$gs_args --xwayland-count 2"
[ "${HDR:-0}" = 1 ] && gs_args="$gs_args --hdr-enabled --hdr-debug-force-output"

mpv_args="--input-ipc-server=$SOCK --msg-level=all=warn,deckplayer=v"
[ "${PLEX_WRITE:-0}" = 1 ] || mpv_args="$mpv_args --script-opts-append=deckplayer-plex_readonly=yes"
[ "${JELLYFIN_WRITE:-0}" = 1 ] || mpv_args="$mpv_args --script-opts-append=deckplayer-jellyfin_readonly=yes"
# MPV_EXTRA: more mpv arguments (e.g. MPV_EXTRA=--msg-level=all=v).
[ -n "${MPV_EXTRA:-}" ] && mpv_args="$mpv_args $MPV_EXTRA"
mock_pid=
if [ "${OSMOCK:-0}" = 1 ]; then
    sed -i "s|^api_key *=.*|api_key = mockkey|" "$CFG/config/config.ini"
    if [ "${OSMOCK_LOGIN:-0}" = 1 ]; then
        sed -i -e "s|^username *=.*|username = mock|" -e "s|^password *=.*|password = secret|" "$CFG/config/config.ini"
    fi
    python3 "$root/tools/mock-opensubtitles.py" 8765 2> "$LOG.mock" &
    mock_pid=$!
    mpv_args="$mpv_args --script-opts-append=deckplayer-opensubtitles_url=http://127.0.0.1:8765/api/v1"
fi
lavapipe=
if [ "${LAVAPIPE:-0}" = 1 ]; then
    if [ "$MODE" != flatpak ]; then
        echo "LAVAPIPE needs MODE=flatpak" >&2
        exit 1
    fi
    lavapipe="--env=VK_DRIVER_FILES=/usr/share/vulkan/icd.d/lvp_icd.x86_64.json"
    mpv_args="$mpv_args --gpu-sw"
fi
gamepad=
if [ -n "${GAMEPAD_TRACE:-}" ]; then
    if [ "$MODE" != flatpak ]; then
        echo "GAMEPAD_TRACE needs MODE=flatpak" >&2
        exit 1
    fi
    "$root/tools/build-virtual-gamepad.sh"
    cp "$GAMEPAD_TRACE" "$CFG/gamepad.trace"
    rm -f "$CFG/gamepad-go" "$CFG/gamepad-go.done"
    DVP_GAMEPAD_GO=$CFG/gamepad-go
    export DVP_GAMEPAD_GO
    gamepad="--env=LD_PRELOAD=$root/.dev/virtual-gamepad.so --env=DVP_GAMEPAD_TRACE=$CFG/gamepad.trace \
        --env=DVP_GAMEPAD_GO=$DVP_GAMEPAD_GO"
fi
if [ "$MODE" = flatpak ]; then
    # /tmp is private inside Flatpak: share it so the socket and media are reachable.
    cmd="flatpak run --filesystem=/tmp --filesystem=$root/.dev $gamepad $lavapipe \
        --env=DVP_CONFIG_DIR=$CFG/config --env=DVP_DATA_DIR=$CFG/data \
        io.github.nicocarbone.DeckVideoPlayer $mpv_args"
else
    # The refresh-rate helper (built into the Flatpak) is built into .dev/bin.
    "$root/helper/build.sh" "$root/.dev/bin"
    cmd="env PATH=$root/.dev/bin:$PATH DVP_CONFIG_DIR=$CFG/config DVP_DATA_DIR=$CFG/data $root/app/bin/deckvideoplayer $mpv_args"
fi

# gamescope starts its child on the first server; with XWAYLAND2 the app is
# moved to the next display number, the second server.
# The app's exit status goes to a file: gamescope doesn't pass it on.
second='if [ "$DVP_XWL2" = 1 ]; then export DISPLAY=:$(( ${DISPLAY#:} + 1 )); fi; "$@"; st=$?; echo "$st" > "$DVP_STATUS"; exit "$st"'
status_file=$LOG.status
rm -f "$status_file"
# shellcheck disable=SC2086
DVP_STATUS=$status_file DVP_XWL2=${XWAYLAND2:-0} timeout "$TIMEOUT" gamescope $gs_args -- sh -c "$second" sh $cmd > "$LOG" 2>&1 &
gs_pid=$!

ipc_status=0
python3 "$root/tools/mpv-ipc.py" "$SOCK" sleep:2.5 "$@" 'raw:["quit"]' || ipc_status=$?
wait "$gs_pid" || true
if [ -n "$mock_pid" ]; then
    kill "$mock_pid" 2>/dev/null || true
    cat "$LOG.mock" >> "$LOG"
fi

echo "--- app log ($LOG) ---"
grep -E '^\[deckplayer\]|^mock:|^virtual-gamepad:|Lua error|stack traceback|\[Gamescope WSI\].*colorspace|hdr formats exposed' "$LOG" || true

status=$(cat "$status_file" 2>/dev/null || true)
case "$status" in
    0) echo "mpv exit status: 0" ;;
    "") echo "FAILED: mpv had not quit after TIMEOUT=$TIMEOUT s" >&2; exit 1 ;;
    *) echo "FAILED: mpv exit status $status (above 128: killed by signal, 139 = segfault)" >&2; exit 1 ;;
esac
if [ "$ipc_status" != 0 ]; then
    echo "FAILED: a step failed (tools/mpv-ipc.py exit status $ipc_status, see above)" >&2
    exit 1
fi
