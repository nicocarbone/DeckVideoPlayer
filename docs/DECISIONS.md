# Decision log

Each entry records a decision, the alternatives considered, and why. Add new
entries at the end, numbered sequentially, and mark superseded ones instead
of deleting them.

---

## D1. mpv as the playback engine

- **Decision:** use mpv (with libplacebo and FFmpeg).
- **Alternatives:** VLC/libVLC, GStreamer, Kodi, a custom FFmpeg + Vulkan
  player.
- **Why:** mpv's `gpu-next` renderer has the best HDR handling on Linux
  (passthrough via `target-colorspace-hint`, high-quality tone mapping when
  needed), supports VA-API zero-copy into Vulkan, plays every format FFmpeg
  does, and has a mature Lua scripting API for building a UI. Kodi is far
  heavier and isn't tuned for gamescope HDR. VLC's HDR output on Linux lags
  behind.

## D2. The UI is Lua drawn on mpv's OSD, in the same process

- **Decision:** the whole interface (library browser, overlay, menus) is a
  set of mpv Lua scripts drawing ASS vector graphics. The user chose this
  option when asked.
- **Alternatives:** (a) a Qt/QML or Rust launcher embedding libmpv; (b) a
  separate launcher process that spawns mpv for playback.
- **Why:** (a) libmpv's render API is OpenGL only, so HDR passthrough under
  gamescope is lost. (b) works but adds a second process, extra dependencies
  and fragile window-focus handoff in gamescope. In-process Lua is the
  lightest option and keeps HDR. Cost: no widget toolkit, so `dvp/ui.lua`
  implements primitives (rounded rects, icons, button glyphs) and text widths
  are estimated.

## D3. Our own Flatpak instead of Flathub's `io.mpv.Mpv`

- **Decision:** build mpv ourselves in `packaging/flatpak/…yml`.
- **Why:** Flathub's mpv is built without `sdl2-gamepad` (the options are
  commented out in its manifest), and controller input depends on it. Our
  own build also lets us use LuaJIT (FFI for X11), drop unneeded parts
  (encoders, DVD/Blu-ray, JavaScript, VapourSynth) and bundle the app files
  and font. Module versions and commits are copied from Flathub's mpv
  manifest so they stay known-good.
- **Consequence:** the first build takes about 10–20 minutes; CI builds the
  bundle (`.github/workflows/build.yml`).

## D4. Flatpak (per-user) as the SteamOS install format

- **Why:** SteamOS's root filesystem is read-only and gets replaced on
  updates; Flatpak is the supported way to add software and survives
  updates. A per-user install (`--user`) needs no `sudo` (the `deck` user
  has no password by default).
- **Alternatives:** AppImage (no clean runtime/driver story for VA-API and
  Vulkan layers), distrobox (complex for users, HDR layer issues), unlocking
  the rootfs (lost on update).

## D5. HDR through X11 + gamescope WSI layer (`--gpu-context=x11vk`)

- **Decision:** under gamescope (`GAMESCOPE_WAYLAND_DISPLAY` set) the
  launcher forces `--gpu-context=x11vk` and exports `ENABLE_GAMESCOPE_WSI=1`.
- **Why:** games in SteamOS game mode run on gamescope's Xwayland. The
  gamescope WSI Vulkan layer intercepts X11 Vulkan surfaces and offers
  `VK_COLOR_SPACE_HDR10_ST2084_EXT` formats when gamescope outputs HDR. This
  is the same path DXVK/Proton games use, so it's the best-tested one.
  Inside Flatpak the layer comes from the Flathub extension
  `org.freedesktop.Platform.VulkanLayer.gamescope//26.08` (installed by the
  installer) and needs the `xdg-run/gamescope-0` permission.
- **Verified:** headless gamescope with `--hdr-enabled
  --hdr-debug-force-output`, both with the source tree and the installed
  Flatpak: the layer logs `hdr formats exposed to client: true` and the
  swapchain switches to `HDR10_ST2084` for an HDR10 file.
- **Override:** `[display] gpu_context` in config.ini.

## D6. Refresh-rate matching via `GAMESCOPE_DYNAMIC_REFRESH`

> **Superseded by D31** (2026-10-23): the property has no lasting effect on
> gamescope ≥ 3.13. Kept for the history; the rate selection rules below
> still apply.

- **Decision:** set gamescope's root-window property to an integer multiple
  of the video frame rate, choosing from the panel's valid rates; restore it
  afterwards.
- **Why:** 24 fps on a 90 Hz panel judders (90/24 = 3.75). Steam's per-game
  refresh slider uses this same property, read in gamescope's
  `steamcompmgr.cpp`.
- **Details:** OLED rates come from gamescope's
  `valve.steamdeck.oled.lua` (a discrete list; 75 Hz isn't valid, so 25 fps
  uses 50 Hz). Lowest multiple by default for battery
  (`refresh_prefer = low`). Ignored by gamescope while VRR is active, which
  is fine because VRR already matches frame pacing.
- **Implementation:** LuaJIT FFI → libX11 (no subprocess, works in the
  sandbox). `xprop` fallback for non-LuaJIT mpv.
- **Known caveat:** Steam may write the property itself, for example when
  the user moves the refresh slider in the Quick Access Menu; we re-apply on
  the next file.

## D7. `video-sync=audio` by default, `display-resample` optional

- **Why:** `display-resample` needs an accurate `display-fps`, which under
  Xwayland/gamescope isn't guaranteed. We set `display-fps-override` to the
  matched rate when we switch it, so `display_resample = yes` can be tried,
  but it stays experimental until verified on hardware.

## D8. Resume handled by the app, not mpv's watch-later

- **Decision:** `dvp/resume.lua` stores `{pos, duration, aid, sid, watched,
  t}` per path in `resume.json`. `save-position-on-quit` and
  `resume-playback` are off.
- **Why:** we need to *ask* (Resume / Start over), show progress and watched
  markers in the browser, and survive Steam killing the app. mpv's
  watch-later files are hashed by path, aren't easy to enumerate, and are
  written only on quit.
- **When saved:** `on_unload` hook (stop, end of file, next in playlist,
  quit), on pause, every 30 s during playback, and at shutdown.

## D9. Subtitle default ("auto" = subtitles only when audio is foreign)

- **Decision:** `subtitles = auto` maps to `subs-with-matching-audio=forced`
  plus `subs-fallback=default`.
- **Why:** this is what most people expect: Japanese audio shows English
  subtitles, English audio shows only forced English subtitles. Other modes:
  `always`, `forced`, `off`.

## D10. Controller mapping

| Action | Library | Playback | Reason |
|---|---|---|---|
| A | open/play | pause | universal "confirm" |
| B | back / quit | close a toast, controls, info, stats, the skip prompt (D63); else stop (saves position) | back = dismiss what is on screen, then leave (v0.3.1: B used to stop even with the controls up); resume makes it safe |
| X | play from start | subtitles | X/Y next to A: frequently used playback functions |
| Y | sort (lists of online videos: list order / date, D100) | audio | |
| D-pad ←→ | page | seek ±10 s | |
| D-pad ↑↓ | move | volume ±5 | Steam Machine controllers have no volume keys |
| Right stick ↑↓ | – | speed ±0.1 (D107) | asked for by a user; the right stick was free |
| R3 (right stick click) | – | normal speed / the last one set (D107) | |
| L1/R1 | page | seek ±60 s | |
| L2/R2 | first/last | chapters (±5 min fallback); R2 skips an intro/credits marker (D47) | R2 is already "forward"; the prompt names it |
| View | video info (D50) | info panel | lets users verify HW decode / HDR / Hz; in the library, what a file is before playing it |
| Menu | menu | playback menu | |

The Steam and "…" buttons stay with Steam. Mouse/trackpad clicks are
deliberately not bound: a tap would confirm the *selected* row rather than
the one tapped.

## D11. Virtual 800-unit canvas

- **Why:** the Deck is the main target, so the layout is designed in Deck
  pixels and scales uniformly; 16:9 screens just get a wider canvas.
  `ui_scale` lets TV users enlarge everything.

## D12. Text width estimation

> **Superseded by D32** (2026-10-23): per-character-class widths measured
> from Inter, plus scrolling for text that doesn't fit.

- **Decision:** `width ≈ chars × 0.5 × font_size`, plus `\clip` on list rows.
- **Why:** libass has no cheap per-string measuring call from Lua.
  (`compute_bounds` exists on overlays but measures a whole overlay.) The
  estimate is tuned for Inter and DejaVu Sans; ellipsis truncation uses it.

## D13. Bundled Inter font (static TTFs)

- **Why:** a consistent modern UI font. The *variable* Inter TTF registers as
  family "Inter Variable", which `\fnInter` doesn't match, so the static
  Regular and Bold files are installed instead. On development machines
  without Inter, libass falls back to the default sans font.

## D14. Removable media from `/proc/self/mountinfo`

> Extended by D33: the mount's source device names the volume ("SD Card").

- **Why:** listing `/run/media/*` also showed other users' directories. Real
  mount points under `/run/media/` or `/media/` are exactly the SD card and
  USB drives. This works inside the sandbox because Flatpak bind-mounts
  `/run/media` recursively.

## D15. Library sources abstraction

- **Why:** network shares and Plex are planned. `library.sources()` and
  `library.list()` define the shape a new source has to provide; playback
  only needs a path or URL that mpv can `loadfile`.

## D16. Input bindings via forced script bindings, built-ins disabled

- **Why:** one dispatcher decides per screen. `input-builtin-bindings=no`
  removes mpv's defaults (so `q` doesn't quit mid-menu, etc.).
  `CLOSE_WIN` is bound to quit explicitly because disabling built-ins also
  removes that binding.

## D17. `input-gamepad` enabled by the launcher, not mpv.conf

- **Why:** builds without SDL2 (e.g. distro mpv used in development) reject
  the option with an error. The launcher checks `mpv --list-options` first.

## D18. Decode-only FFmpeg

- **Why:** smaller build and bundle. Only the `png` and `mjpeg` encoders are
  kept (screenshots). All decoders, demuxers and parsers are kept.

## D19. Steam shortcut creation

- **Decision:** if Steam is running, use SteamOS's `steamos-add-to-steam`
  with the exported `.desktop` file. Otherwise edit `shortcuts.vdf` directly
  (`scripts/steam_shortcut.py`, a binary VDF reader/writer). Artwork is
  copied to `userdata/<id>/config/grid/<appid>{p,,_hero,_logo,_icon}.png`.
- **Why:** writing `shortcuts.vdf` while Steam runs gets overwritten by
  Steam. The app id of a shortcut we create is
  `crc32(exe + name) | 0x80000000` (the classic non-Steam id scheme). For
  shortcuts Steam creates, we read the id back from `shortcuts.vdf`.
- **Note:** the shortcut's LaunchOptions don't pin a Flatpak branch, so both
  `stable` and `master` installs work.

## D20. Picture mode is per file

- **Decision:** Fit / Fill / Stretch from the playback menu applies to the
  current file only. When the next file starts, `panscan`/`keepaspect` go
  back to the values that were in effect at startup (the app defaults, or
  a user `mpv.conf`). The menu label is derived from mpv's actual
  properties (`Custom` for other `panscan` values), so it can't drift.
- **Why:** a "Fill" chosen for a 2.39:1 film would otherwise crop the next
  16:9 episode. Source: external audit (ISSUES.md 1.3).

## D21. Files opened from outside the library ("Open with", command line)

- **Decision:** if playback starts without the library starting it, the
  session is "external": the saved position is resumed automatically and
  announced with a "Resumed at …" toast, and the app quits when playback
  stops or the playlist ends, instead of showing the library.
- **Why:** this matches what a normal desktop player does, and there is no
  library context to return to. Library playback still asks Resume / Start
  over. Auto-advanced playlist entries also show the toast.
  Source: ISSUES.md 1.4.

## D22. Safe `shortcuts.vdf` writes, lossless 64-bit values

- **Decision:** `steam_shortcut.py` serialises the whole file first, then
  writes a temp file, fsyncs it and `os.replace`s it over the original,
  keeping `shortcuts.vdf.bak`, for both `add` and `remove`. VDF type `0x07`
  (uint64) values are read as `UInt64` and written back as `0x07`.
- **Why:** the previous code opened the file for writing (truncating it)
  before serialising, so any serialisation error erased all of the user's
  non-Steam games. Covered by `tests/test_steam_shortcut.py`
  (byte-identical round trip, failed save leaves the file intact).
  Source: ISSUES.md 1.2, plus the truncation problem found while reviewing
  it.

## D23. Library sources are re-read whenever the library is shown

- **Decision:** `browser:refresh_sources()` runs on `show()` (returning
  from playback), on "Reload library" and at the source list. If a
  single-source setup gains a second source (SD card inserted), the
  top-level folder stops being the top (`is_root` cleared), so B goes back
  to the source list. "Go to library start" is offered whenever the user
  isn't at the top level. Source: ISSUES.md 1.1.

## D24. Audit suggestions deliberately not adopted

Recorded so they are not re-proposed without new evidence:
- **Splitting `readdir` into "dirs"/"files" to save `stat()` calls**
  (ISSUES.md 2.1): mpv's `utils.readdir` with a filter calls `stat()` on
  every entry itself (`player/lua.c`, `script_readdir`), so this would
  double the calls. One `stat` per entry is the minimum needed to tell
  folders from files, and it runs only when a folder is opened.
- **Keeping a persistent X11 connection for the refresh property**
  (ISSUES.md 2.3): it is used about twice per file load; a long-lived
  connection adds failure modes (stale display) for no measurable gain.

## D25. Per-file data cached in the player

- **Decision:** the overlay redraw (every 0.5 s while visible) uses cached
  per-file data: the title (computed on `start-file`), the video track (on
  `file-loaded`) and the chapter list (`observe_property`, so it updates
  only when it changes). `media.hdr_state(video_track)` accepts the cached
  track. Source: ISSUES.md 2.2.

## D26. Gamepad probe skipped inside the Flatpak

- **Decision:** the launcher skips `mpv --list-options` when
  `/.flatpak-info` exists (the bundled mpv always has `sdl2-gamepad`).
- **Why:** saves one extra mpv start (≈25–90 ms) per launch. Source:
  ISSUES.md 2.4.

## D27. Headphone surround with sofalizer and the MIT KEMAR HRTF (v0.2)

(HRTF equalization and levels revised in D48, v0.4.)

- **Decision:** 5.1/7.1 audio can be rendered binaurally for headphones
  with FFmpeg's `sofalizer` filter (`dvp/surround.lua`). The filter is in
  the chain only while the decoder outputs more than two channels
  (`audio-params/channel-count`, which is measured before filters, so
  inserting it doesn't retrigger the observer). Stereo is never touched.
  Off by default; toggled in the audio menu or with
  `[playback] headphone_surround`.
- **HRTF file:** `mit_kemar_normal_pinna.sofa` (1.2 MB, "without any
  usage restrictions", citation requested) is committed in
  `app/share/deckvideoplayer/hrtf/` so dev runs and the Flatpak use the
  same file. SADIE II (Apache-2.0) was the alternative but is 36 MB per
  head. Provenance and checksum: `hrtf/README.md`.
- **Gain +6 dB:** measured with uncorrelated pink noise on 5.1, sofalizer
  at 0 dB is about 6 dB quieter than mpv's own stereo downmix; +6 dB makes
  toggling level-neutral (−29.7 vs −29.5 dB mean).
- **Cost:** well under 1 % of one core (frequency-domain convolution).
  Note that sofalizer resamples to the HRTF's 44.1 kHz; PipeWire takes
  that rate as is.
- **Build:** FFmpeg gets `--enable-libmysofa` (library and headers are in
  the Freedesktop 25.08 runtime/SDK, no new module).
- **Why not automatic:** mpv can't tell headphones from speakers (the
  PipeWire sink is the same for the Deck's speakers and its jack).
  Unavailable with `audio_passthrough` (compressed audio can't be
  filtered, and a receiver means speakers).
- **Filter string:** the graph is passed to `af add` with mpv's
  `%length%` quoting, and the path is escaped for both FFmpeg levels
  (`Surround.escape_lavfi`), so any install path works (tested with
  `: , [ ] '` in the path). If the filter fails (an mpv/FFmpeg without
  libmysofa), the toggle disappears instead of retrying.

## D28. Online subtitles: OpenSubtitles, stored per video hash (v0.2)

- **Provider:** OpenSubtitles.com REST API, the only large provider with a
  documented API. Others (Addic7ed, Subscene successors) mean scraping.
- **Search:** two requests in parallel: by the OpenSubtitles file hash
  (exact release match) and by a title parsed from the file name
  (`parse_release`: "Show.S01E02" → title + season/episode, "Film (2019)"
  → title + year, release junk cut, show folder used for bare "S01E02"
  names). Results are merged and ranked: preferred language, exact match,
  human translation, downloads. Languages come from
  `[playback] subtitle_languages` (ISO 639-2 mapped to OpenSubtitles
  codes), English if empty.
- **Storage:** video folders are read-only in the Flatpak, so downloads go
  to `<data dir>/subtitles/<moviehash>/<release>.<lang>.srt`. Keying by
  the hash means renaming or moving the video keeps its subtitles.
- **Reloading:** an `on_preloaded` hook `sub-add`s stored files with the
  `auto` flag before track selection, so the usual language rules and a
  resumed subtitle choice include them. With no downloads at all, nothing
  is hashed (one `readdir`).
- **Re-download protection:** picking a release that is already stored
  selects the existing file; no quota is spent.
- **HTTP:** curl subprocess, asynchronous (`command_native_async`), with
  its configuration (API key, password, JSON body) on stdin via `-K -`, so
  secrets never appear in a process list. Parameters are sent sorted and
  lowercase, as the API asks (it redirects otherwise).
- **UI:** the results menu opens immediately with "Searching…" and is
  filled in place (`menu:update`) when both requests finish; failures show
  "Search failed" plus a toast with the reason.

## D29. OpenSubtitles API key and account

- **Facts:** every request needs a consumer API key and a User-Agent
  naming the app. Downloads without an account are limited per IP (a few
  per day); a free account raises the limit. Searching doesn't count.
- **Decision:** no API key is built in. Each user creates a personal key
  (free, at opensubtitles.com/consumers) and sets `[opensubtitles]
  api_key`; without it the feature shows no UI. The step-by-step is in
  INSTALL.md, the config template and CONFIGURATION.md.
- **Why:** the source code is meant to be public. A key in the code (what
  Kodi's add-on does) would be in the git history for anyone to reuse, and
  abuse would get it blocked for every user. A personal key also keeps
  each user's usage on their own quota.
- **Rejected alternative:** a built-in key, written into the code during
  development and removed before committing; never commit a real key.
- Username and password are optional, stored in `config.ini` (a
  user-owned file), and only used to log in once per session before the
  first download.
- **User-Agent:** `DeckVideoPlayer v<dvp/version.lua>`.

## D30. Mock server for network features

- **Decision:** `tools/mock-opensubtitles.py` implements the four
  endpoints the app uses; `OSMOCK=1 tools/headless-run.sh` starts it and
  points the app at it with the development-only script option
  `deckplayer-opensubtitles_url`. It logs each request with its Api-Key,
  Authorization and User-Agent headers.
- **Why:** the download flow (search, login, download, quota and network
  errors, reload on replay) can be tested headlessly and repeatably,
  without a key, without spending quota and without depending on the
  service being up. Future Plex work should follow the same pattern.

## D31. Refresh-rate requests through the gamescope_control protocol

- **Bug (found on a Deck, 2026-10-23):** the app said "48 Hz" for a 24 fps
  film while Steam's performance overlay showed 90 Hz. Since gamescope 3.13
  (late 2023), `steamcompmgr.cpp` recomputes the dynamic refresh target on
  every painted frame (`_update_app_target_refresh_cycle` resets it, then
  derives it from the *app refresh-cycle override*), so a
  `GAMESCOPE_DYNAMIC_REFRESH` written by a client is overwritten at the next
  frame. The override is set by Steam through the private
  `gamescope_control.set_app_target_refresh_cycle` Wayland request. Our
  headless test only checked that the property was written, never that the
  display changed (headless/nested gamescope can't switch rates).
- **Decision:** send the same request Steam sends, from a tiny C helper
  (`helper/dvp-gamescope-refresh.c`, built into `/app/bin`):
  `set HZ` with flags `internal_display` (when the active display is
  internal), `allow_refresh_switching` and `only_change_refresh_rate` (no
  frame limiter: mpv paces video itself). gamescope picks the highest valid
  rate divisible by HZ, so we pass the exact rate we chose (48, not 24, which
  would give 72). `set 0` gives the display back.
- **Rates from gamescope:** `info` returns the `active_display_info` event's
  valid refresh rates, which replace our hard-coded Deck tables. A display
  reporting fewer than two rates (TVs, nested/headless gamescope) is not
  switched. `refresh_rates` in config.ini still overrides the list.
- **Trust but verify, where possible:** gamescope publishes the rate in
  effect in the `GAMESCOPE_DISPLAY_REFRESH_RATE_FEEDBACK` root property,
  but only on its *first* Xwayland server. SteamOS game mode runs Steam
  there and games on the second one, and the Flatpak can only reach its own
  X server, so on a Deck the property is not readable. Two seconds after a
  request the app tries: confirmed → "48 Hz (matched)"; contradicted →
  "90 Hz (asked for 48 Hz)" and no badge; unreadable (the Deck case) →
  "48 Hz (requested)", badge shown, `display-fps-override` set to the
  request. mpv's own `display-fps` is no help: gamescope gives Xwayland a
  fixed output mode, so it keeps saying ~90 Hz (89.89 on the OLED).
  `XWAYLAND2=1 tools/headless-run.sh` reproduces the two-server layout.
- **Competing with Steam:** the override is global and last-writer-wins;
  Steam re-sends its own (e.g. from the Quick Access Menu). The app asks
  again on every file and when playback resumes from pause, if the live
  rate drifted. On restore it asks for the rate the display had before
  (or native when that was the maximum).
- **Why a helper and not Lua:** mpv's Lua can't speak Wayland; LuaJIT FFI
  to libwayland-client would need the protocol's interface tables by hand.
  The helper is ~150 lines, uses the vendored protocol XML (MIT, from
  gamescope) and needs no new sandbox permission (`xdg-run/gamescope-0` was
  already granted for the HDR layer). A one-shot process per request is
  fine: requests happen about twice per file.
- **Verified on a Deck OLED (2026-10-23):** a 24 fps film switches the panel
  to 48 Hz (Steam's performance overlay shows 48 Hz). The Quick Access
  Menu's refresh slider keeps showing Steam's own value (90 Hz); that is
  expected, Steam doesn't know about our request. Moving the slider makes
  Steam's value win until the next file or unpause.
- **Toggle:** "Match refresh rate" in the Video menu (D52) switches matching
  on/off for the session (`set_matching`); `refresh_match` in config.ini is
  the default. Off restores the previous rate immediately.

## D32. Text measuring per character class, and scrolling long text

- **Bug (found on a Deck, 2026-10-23):** in the playback menu, a long
  subtitle name (downloaded subtitles are named after the release) ran out
  of the side panel to the left and covered the "Subtitles" label. Menu
  values were never shortened, only labels; and the flat estimate
  `0.5 × size` per character under-measured capitals and wide letters.
- **Measuring:** `ui.text_width` sums per-character widths by class
  (narrow `iIl.,:;·` 0.28 em, semi-narrow `ftr()-/` 0.39, wide `mwMW@%`
  0.92, capitals 0.68, digits 0.6, other lowercase and punctuation 0.58,
  accented/Cyrillic 0.6, CJK 1.0, emoji 1.2), averaged per disjoint class
  from Inter's real advance widths (fontTools on the bundled TTFs; a first
  version averaged lowercase *including* the narrow letters, 0.53, and
  under-measured URLs). libass sizes
  text by ascender+descender (1.21 em for Inter), so 1 em = 0.826 `\fs`;
  calibrated against a real render (a 96-character release name at size 23
  measures ~955 units, the estimate gives 900–1010). Bold is +4 %.
  `fit_text` cuts by that measure and appends "…". Exact measuring with
  `compute_bounds` would need an overlay render per string; not worth it.
- **Menu rows** (`Menu.split_row`): label and value get their full width
  when both fit; otherwise the label keeps up to 45 % and the value the
  rest, both shortened.
- **Scrolling (marquee):** the selected menu row (its value if cut, else
  its label) and the selected library entry scroll inside their box when
  cut: 1.2 s rest showing the "…" version, scroll at 45 units/s, 1.2 s
  rest at the end, three passes, then stop on the "…" version. Pixel-smooth
  via `\clip` + moving `\pos`, redrawn at 24 Hz *only while scrolling*;
  the timer stops by itself (battery rule). Not used for the playback
  title (fits left of an open side panel instead) or the info panel.
- **No wrapping:** every text event has `\q2`; libass would otherwise wrap a
  long line (seen while the library entry scrolled).
- `tools/make-test-media.sh` adds a long-named symlink to the test library
  so this stays covered.

## D33. Removable volumes named by device: "SD Card", "USB drive"

- **Request (2026-10-23):** the microSD card appeared as its UUID.
- **Decision:** `parse_mountinfo` also returns the mount's source device
  (the field after ` - fstype`), which stays the real device inside the
  Flatpak because it describes the filesystem, not the bind mount.
  `removable_info(path, source)`: `/dev/mmcblk*` → kind `sdcard`, "SD Card"
  (or "SD Card (Label)" when the volume has a real label), SD-card icon;
  `/dev/sd*` / `/dev/nvme*` → kind `usb`, its label or "USB drive",
  drive icon; anything else keeps the folder name. Folder names that are
  IDs (UUIDs, FAT/exFAT serials like `1A2B-3C4D`, kernel names like
  `mmcblk0p1`) count as "no label". Duplicate names get " 2", " 3".

## D34. About panel

- **Decision:** "About" at the end of the library menu and the playback
  menu opens a side panel (`dvp/about.lua`): version (`dvp/version.lua`),
  build date and git commit, developer, repository, licence, copyright,
  no-warranty note; mpv / FFmpeg / Lua versions, detected device, settings
  and data paths (what a bug report needs); credits (mpv, FFmpeg,
  libplacebo, libass, LuaJIT, Inter, MIT KEMAR HRTF, OpenSubtitles) and the
  trademark notice (not affiliated with Valve).
- **Build info:** `scripts/build-info.sh` writes
  `/app/share/deckvideoplayer/build-info` (`date=`, `commit=`) during the
  Flatpak build; the commit gets `-modified` when built with uncommitted
  changes, so test builds are recognisable. The manifest no longer skips
  `.git` (1.5 MB) so the commit is available, also in CI. Running from
  source shows "development build".
- **Developer name:** the GitHub handle (`About.DEVELOPER`,
  `About.COPYRIGHT`), already public in the repository URL and the
  metainfo. A copyright line also names the holder of the GPL'd code.
- Rows are plain menu items (selectable, no action), so long values scroll
  when selected (D32).

## D35. Second audit (ISSUES.md Part II, v0.2.0) resolved

Reviewed on 2026-10-23; each item verified against the code (and, for 1.3,
reproduced) before fixing:
- **Per-file track choices and delays (1.3):** reproduced: after choosing
  audio track 2, "Subtitles off" or an audio/subtitle delay, the *next*
  file inherited them (mpv keeps runtime changes of `aid`, `sid`,
  `sub-delay`, `audio-delay`). `on_load` now sets them file-locally
  (`aid=auto`, `sid=auto`/`no` per `[playback] subtitles`, delays 0) before
  the saved choice from resume.json, so changes are undone when a file
  ends. Volume, subtitle size/position and speed stay session-wide on
  purpose.
- **Downloaded subtitle names (1.2):** stored as
  `<release> #<file_id>.<lang>.srt`, so different uploads with the same
  release name no longer collide; re-picking the same upload still reuses
  the file. Track titles strip the id.
- **API key not sent with the file download (2.1);** language codes from
  the API lowercased before ranking (1.4); error toast only while the
  results menu is still open, `menu:refresh()` after a download (1.6).
- **Text:** half-unit slack in the menu's scroll decision so long labels
  with short values scroll (1.1); the marquee restarts when the text
  under the same key changes, and the library re-renders when a menu over
  it closes (1.5).
- **Mounts (1.7):** pseudo filesystems (`tmpfs`, `autofs`, …) under
  `/run/media` are ignored. Not adopted: "only `/dev/…` sources", which
  would hide network mounts under `/media`.
- **Small resets (1.8):** `display-fps-override` cleared while a new
  refresh request is pending; `state.resumed_at` cleared at each `on_load`.
- **Helper (2.2):** `set` rejects non-numeric rates instead of treating
  them as 0 (= native).
- **Release metadata (3.1):** 0.2.0 `<release>` and features added to the
  metainfo (plus homepage/bugtracker URLs). 3.2 (ROADMAP/AGENTS status)
  is done in the release commit.

## D36. Going public: GPL source, notices, beta disclaimer, funding

- **Corresponding source:** the release Flatpak contains GPL binaries
  (mpv; FFmpeg built `--enable-gpl --enable-version3`, i.e.
  GPL-3.0-or-later, which makes the bundle as a whole GPL-3.0-or-later).
  Pointing at upstream repositories is not enough for GPLv2 §3 / GPLv3 §6,
  so every release carries `DeckVideoPlayer-<tag>-sources.tar.gz`, made by
  `scripts/make-source-archive.py` from the manifest: each git source at
  its pinned commit with submodules, each archive checksum-verified, the
  app's own `git archive`, the manifest and a `SOURCES.md` index (~70 MB).
  CI builds it in the release job. The runtime and the gamescope layer come
  from Flathub and are not ours to provide.
- **Notices:** `THIRD_PARTY_NOTICES.md` lists every bundled component and
  its licence, the files vendored in the repo (HRTF data, gamescope
  protocol XML) and the trademark statement. flatpak-builder already
  installs each module's licence files in
  `/app/share/licenses/<app-id>/<module>/`.
- **Disclaimer:** beta, tested only on a Steam Deck OLED, no warranty: at
  the top of the README and INSTALL, in the About panel ("Status") and in
  the metainfo description.
- **Funding:** Ko-fi only for now (one-off tips by card/PayPal):
  `.github/FUNDING.yml`, a "Support the project" README section, an About
  row and the metainfo donation URL. GitHub Sponsors was considered and
  postponed by the owner; adding it later is one `github:` line in
  FUNDING.yml plus a README/About line.
- **Checked and fine:** no secrets anywhere in the git history; Steam
  artwork is original (app name and generic shapes, no Valve marks); the
  only third-party files in the repo are the HRTF data (no restrictions)
  and gamescope's MIT protocol XML (notice kept). Commit metadata carries
  the owner's name and e-mail; left as is (rewriting published history
  would be destructive).

## D37. Plex Media Server as a library source (v0.3)

- **Sign-in:** plex.tv's PIN flow. The library menu's *Sign in to Plex…*
  shows a 4-character code (big, spaced) to enter at plex.tv/link on a
  phone; the app polls every 2 s only while that dialog is open. Then it
  reads the user name and the server list (`/api/v2/resources`) and saves
  `<data_dir>/plex.json` (client id, account token, servers with their
  addresses and per-server tokens; mode 600). No password ever touches the
  Deck. Chosen over a token/URL in `config.ini`: nothing to type, and the
  server list gives remote addresses for free. *Plex account* in the menu
  refreshes the list or signs out.
- **Sources:** each server is a library source (`library.sources(cfg,
  plex:sources())`), so it appears next to folders and drives with a
  server icon. Server page: *Continue watching* (`/library/onDeck`; the
  `/hubs/continueWatching/items` hub since D50) and
  the movie/show libraries (music/photos skipped). Shows → seasons →
  episodes; a one-season show opens straight into its episodes
  (`/allLeaves`). Listings load asynchronously (`browser:load_plex`,
  "Loading…", late answers for a location the user left are dropped).
  Name/date sort works client-side; the server page and *Continue
  watching* keep the server's order.
- **Connecting:** a server reports many "local" addresses; a server in
  Docker reports bridge addresses (172.17–31.x) nobody can reach.
  Candidates are probed in parallel (`/identity`, 3 s) and ranked: home
  networks (192.168/10) before 172.16/12, local before remote; relays are
  skipped (capped at a few Mbit/s). Only https `*.plex.direct` addresses
  (valid certificate) are used; plain http is an opt-in since D39. The
  best candidate wins as soon as everything ranked above it has failed,
  so the usual case is instant. Verified on a test server running in
  Docker (several unreachable bridge addresses): the LAN address is
  chosen immediately, and forcing the remote address also browses and
  streams.
- **Playback:** direct play only. mpv opens `/library/parts/…` as is, so
  every format, HDR10, VA-API and refresh matching work as for local
  files (4K HDR10 HEVC verified: opens in 0.4 s, seeks across the film in
  0.5 s on the LAN). The on_load hook fetches fresh metadata (resume
  point, external subtitle files, which are `sub-add`ed in on_preloaded),
  sets `http-header-fields` and `force-media-title` file-locally.
- **Token in logs:** mpv logs every property a script sets at `-v`, which
  the troubleshooting guide asks users to share. So mpv never gets the
  account token: it gets a *transient* token from the server
  (`/security/token?type=delegation&scope=all`, cached 12 h). Verified: it
  streams media and subtitles (HTTP 206/200), plex.tv rejects it (401),
  and a 600-line `-v` log of a Plex playback contains the account token 0
  times. Everything else goes through `dvp/http.lua` (secrets on curl's
  stdin).
- **Progress:** Plex is the source of truth for Plex videos (no
  resume.json entries). `/:/timeline` reports playing/paused every 30 s
  and on pause, `stopped` (blocking, 3 s) when the file closes, plus
  `/:/scrobble` when it finished; the library shows Plex's progress bars
  and checkmarks, and *Mark as (un)watched* calls (un)scrobble.
- **Read-only development:** `deckplayer-plex_readonly` makes reports and
  watched changes log-only; `tools/headless-run.sh` sets it unless
  `PLEX_WRITE=1`, so tests against a real server never change its owner's
  watch history. `tools/plex-dev-account.py` writes a signed-in plex.json
  for tests from a token in `.dev/plex/`.
- **Not in v0.3:** transcoding (remote play needs upload bandwidth above
  the file's bitrate), relays, Plex Home user switching, GDM discovery of
  servers without an account. (OpenSubtitles search for Plex items was
  added afterwards, D38.) Remote access was tested through the
  router's public address from inside the LAN only.
- **Shared HTTP helper:** `dvp/http.lua` (curl config on stdin, async and
  blocking variants, error texts) now serves OpenSubtitles too.

## D38. Plex sign-in by QR code; subtitle downloads for Plex videos

Both requested after the first Deck test of the Plex build (2026-10-24).

- **QR sign-in:** the sign-in dialog now shows a QR code next to the short
  code. Plex's auth page (`https://app.plex.tv/auth#?clientID=…&code=…&
  context[device][product]=…`) takes the PIN code from the URL, but its
  documented use is with *strong* PINs (25 characters) and it is unclear
  whether 4-character codes work there. So the app creates two PINs: the
  short one to type at plex.tv/link and a strong one inside the QR code,
  and polls both (every 2 s, only while the dialog is open); whichever is
  claimed first signs in. Typing remains the fallback if a phone can't
  scan.
- **QR encoder:** `luaqrcode` (speedata, BSD-3-Clause, upstream commit
  5a9c34bc04d5), vendored unchanged as `dvp/qrencode.lua`: pure Lua that
  runs on Lua 5.1/5.2/LuaJIT, no dependencies. The sign-in URL (~153
  characters) becomes a 45×45 code. `Ass:qr` draws dark modules as
  horizontal runs in one ASS drawing on a white square with the 4-module
  quiet zone. Verified by decoding screenshots (1280×800, 4K, Flatpak)
  with zxing-cpp.
- **Subtitles for Plex videos:** *Download subtitles…* was only offered
  for local files, because the exact-match search hashes the file and
  downloads are stored under that hash. For Plex videos:
  - search terms come from Plex's metadata (show or film title, year,
    season, episode), better than parsing a file name;
  - the OpenSubtitles hash is computed from the first and last 64 KiB,
    fetched with two HTTP range requests and the file size from the
    listing, only when the user searches (verified: same hash as an
    independent Python implementation);
  - downloads are stored under `subtitles/plex-<server>-<item>/`, so they
    reload on later plays (on_preloaded) without any network access.

## D39. Third audit (ISSUES.md Part III, v0.3.0) resolved

An audit of the whole codebase before v0.3.0, focused on the Plex account
and the network code. All findings fixed:

- **Plex connections are https only** (`*.plex.direct`, certificate
  checked). For a server the user owns, the server token *is* the account
  token, and plain http to a LAN address would hand it to whatever answers
  at that address on any network the Deck joins (hotel, café). Plain http
  is available behind `[plex] allow_insecure_lan = yes` (for routers that
  block plex.direct DNS), documented as for trusted home networks only.
- **Probes carry no token:** `/identity` is unauthenticated; the answer
  must have the expected `machineIdentifier`, so a different device at
  the same address is never picked.
- **curl hardening** (`dvp/http.lua`): no redirects by default (curl
  forwards custom headers such as `X-Plex-Token` to the redirect target,
  even on another host); only the subtitle file download (no secrets)
  follows, and only to https. `proto = =http,https` so a server can't make
  curl read `file://` URLs; downloads are capped (`max_size`, 10 MB for
  subtitles).
- **Server-supplied keys validated** (`plex.safe_key`): a single leading
  `/`, URL-path characters only. Rejects `@host` tricks that would send
  the token elsewhere; such entries are skipped.
- **OpenSubtitles responses validated:** login `base_url` must be
  `opensubtitles.com` or a subdomain, the download link must be https,
  the language code is letters/`-` only (else `und`) because it becomes
  part of a file name.
- **Private files:** `plex.json` is made mode 600 *before* the token is
  written (`util.write_private`); `config.ini` (may hold an OpenSubtitles
  password) is created with umask 077 by the launcher and the SteamOS
  installer. `write_file_atomic` now checks write/close errors and keeps
  the old file on failure (full disk no longer truncates `resume.json`).
- **Plex robustness:** the token is saved as soon as the PIN is claimed
  (a failing server list no longer loses the sign-in); no fallback to the
  account token when the transient token can't be fetched (the file fails
  instead of leaking the token into mpv logs); a failed Plex load forgets
  the cached transient token and connection (server restart); the app
  scrobbles only when it considers a video finished below 90 % (above,
  Plex's own threshold already counted the play).
- **Sandbox narrowed:** `--filesystem=home:ro` replaced by `xdg-videos:ro`
  and `xdg-download:ro` (plus `/run/media`, `/media`, `/mnt`). With
  network access since v0.2, a decoder exploit could otherwise read the
  whole home folder (SSH keys, other apps' tokens) and send it out. Cost:
  folders elsewhere in home need `flatpak override --user
  --filesystem=/path:ro io.github.nicocarbone.DeckVideoPlayer` (INSTALL).
- **CI:** top-level `permissions: contents: read` (write only in the
  release job); third-party actions pinned to commit SHAs.
- **Test data:** the owner's server details (addresses, names, library
  contents) never go into the repository; unit tests use made-up servers.

## D40. Fourth audit (ISSUES.md Part IV, Gemini, v0.3.0) reviewed

Every finding was checked against the code; all but one were valid.

- **Range requests capped:** `fetch_range` (OpenSubtitles hash of a Plex
  video) sets `max_size` to the range and accepts only HTTP 206, so a
  server that ignores `Range` can't stream a whole film into `/tmp` (RAM).
- **umask 077 in the launcher:** `write_private` created the temp file
  with the default mode and only then ran `chmod`; a process that opened
  it in that window kept read access to the token written next. With the
  umask, every file the app creates is owner-only from creation. The
  `chmod` stays as a fallback for runs without the launcher.
- **Server connections validated:** only bare https origins
  (`https://host:port`) are used; plain http (opt-in) only for IPv4
  literals with a numeric port (a non-numeric port used to raise a Lua
  error).
- **Sign-out and sign-in races:** `sign_out` also drops transient tokens
  and pending PINs; `refresh_account` ignores answers that arrive after a
  sign-out (they used to write the servers and their tokens back to
  `plex.json`). Closing the sign-in dialog cancels the PINs, so a late
  answer neither signs in nor closes whatever menu is open by then. A PIN
  claimed while the server list fails now closes the dialog as signed in.
- **One final report:** Stop and Quit no longer save progress themselves:
  mpv runs the on_unload hook for both (verified), and the extra async
  "playing" report could reach Plex after the final "stopped".
- **Plex progress follows resume.json rules** (`item_state`): no position
  under 30 s, near the end counts as watched, so the row, the X hint and
  the resume dialog agree.
- **Seasons and episodes keep the server's order** (listing kinds
  `seasons`/`episodes`, not sortable), whatever the sort chosen elsewhere.
- **Fresh resume point:** the browser passes no start position unless the
  user chose one (resume dialog, X), so a Plex video uses the position the
  server returns at load time, which may be newer than the listing.
- **Hash failures not cached**, so a later search retries.
- **Transient token prefetched** asynchronously once a server is
  connected: the first playback's on_load makes one blocking request
  instead of two.
- **Small items:** no JSON parse of empty bodies; curl exit 63 → "The file
  is too large"; luaqrcode credited in About.
- **Not adopted: asynchronous reports in on_unload when staying in the
  app.** The blocking `stopped` report (3 s timeout, usually milliseconds
  on a LAN) guarantees that the listing reloaded right after Stop, and the
  next playlist entry's metadata, already reflect the new position.
  Making it async would need the browser to wait or patch its state; the
  delay only shows when the server is unreachable.

## D41. Changelog as the GitHub release text

- **What:** `CHANGELOG.md` has one user-facing section per release
  (`## v0.x.y (date)`: new, changed, fixed). The release job publishes the
  tag's section as the GitHub release text (`scripts/release-notes.sh`,
  `body_path`), and fails without one; `tests/run.sh` checks that the
  current version has a section and a metainfo `<release>`.
- **Why:** the owner asked for a changelog on every GitHub release.
  Keeping it in the repository (instead of typing it on GitHub) reviews it
  with the code, ships it in the installer tarball, and makes forgetting it
  a test failure rather than an empty release page.
- **Alternatives:** GitHub's generated notes (a list of commit titles, not
  written for users); the metainfo `<release>` entries alone (kept, but
  short and XML-formatted for software centres).

## D42. v0.3.1: black-bar crop, B dismisses first, recently played

From the owner's tests on a Deck OLED.

- **Crop black bars (Picture mode).** A 4:3 show stored in a 16:9 frame
  (bars encoded into the file) got bars on all sides with Fit and still
  side bars with Fill: mpv only knows the 16:9 frame, so Fit/Fill/Stretch
  were right for the frame but not for the picture. The new mode finds the
  picture in the current frame and sets the file-local `video-crop`, then
  fits it (a 4:3 picture fills the Deck's height, bars only at the sides).
  - Detection uses one `screenshot-raw` frame scanned in Lua
    (`dvp/cropdetect.lua`), not mpv's `cropdetect` filter (its
    `TOOLS/lua/autocrop.lua`): the filter needs software frames, so with
    VA-API it would switch decoding off and on (a hitch, and 4K HEVC in
    software stutters on the Deck). `video-crop` is applied by the VO and
    keeps hardware decoding and HDR.
  - On demand, not automatic: a single frame can be a dark scene (sides
    that stay dark up to 40 % are treated as "can't tell"), and it costs a
    frame copy (33 MB for 4K, collected right away). Per file, like the
    other picture modes.
- **B during playback dismisses first.** B used to stop playback even
  when the user only wanted the controls gone. Now B hides the controls,
  then the info panel, and stops only with nothing on screen. The hint bar
  (visible exactly when B would hide it) says *Hide*; the playback menu
  keeps *Stop and return to library*.
- **Recently played** on the start screen, below the sources: the last
  `recently_played` (default 5) local files, newest first, with their
  progress; A plays and continues with the rest of the file's folder.
  - From `resume.json`, which already has a timestamp per file. A separate
    `played` time keeps *Mark as watched* from listing a file as played;
    *Remove from recently played* sets it to false (position and marks
    stay). Files that are gone or on a removed card are skipped (one stat
    per listed file).
  - Local files only: Plex already has *Continue watching* on its server
    page, and a Plex entry would need the server to be reachable to show.
    (Changed in D50: Plex videos are listed too.)
  - With one source, the start screen used to be skipped; now it is only
    skipped while nothing has been played, so the list is reachable for
    everyone (B from the folder goes back to it).
- **Mark as watched for partly watched videos.** The library menu offered a
  single toggle, and anything with a position counted as "watched", so an
  in-progress video (all of Plex's *Continue watching*) could only be
  marked unwatched. A partly watched video now gets both entries; watched
  clears the position (Plex's scrobble does the same on the server).
  *Mark as unwatched* keeps a played local file in *Recently played*.

## D43. Keep the screen awake during playback (screensaver inhibition)

- **Problem:** in game mode the screen dims and the Deck sleeps on Steam's
  own idle timer during long videos. mpv's `stop-screensaver` doesn't
  reach it (SteamOS#2619 for other players).
- **Experiment:** a test bundle had four modes in the playback menu so a
  test on a Deck could show what Steam honours: an idle-inhibit request
  (the `org.freedesktop.portal.Inhibit` portal and the
  `org.freedesktop.ScreenSaver` service), an F24 press every 20 s on a
  virtual keyboard (`/dev/uinput`), or both. Result on a Steam Deck
  (2026-10-24, dimming at its shortest, 1 minute): the portal is not
  available in game mode, **the ScreenSaver inhibition is accepted and
  prevents both dimming and sleep**; the key press worked too.
- **Decision:** keep only the request. It is the standard mechanism, needs
  no fake input and no device access (just
  `--talk-name=org.freedesktop.ScreenSaver`), and goes away cleanly. The
  virtual keyboard was removed; the portal call stays because it is what
  desktop sessions offer. On by default (`[display] keep_awake = yes`):
  a player should not dim mid-film, and only while playing.
- **How:** a small C helper, `dvp-keep-awake` (sd-bus), because an
  inhibition lasts only as long as the D-Bus connection that asked for it.
  It runs only while a video plays and is killed on pause or stop, so
  Steam's timers apply again when paused or in the library (battery). It
  writes the outcome to a status file shown in the info panel (*Keep
  awake*), which makes a failure visible.

## D44. One Flatpak branch, and shortcuts that don't name it

- **Problem:** releases up to v0.3.2 were built on branch `master` (the
  flatpak-builder action's default), test builds on `stable`; installed
  side by side, `flatpak run` kept starting the older one. v0.3.3 moved CI
  to `stable` and made the installer remove other installed branches.
  That broke shortcuts created from the app's menu entry (*Add a Non-Steam
  Game*, or `steamos-add-to-steam`, which the installer uses while Steam is
  running): Flatpak writes `--branch=master` into the entry's command, and
  that branch was now gone, so the app returned to Steam immediately.
- **Fix:** `steam_shortcut.py repair` removes `--branch=…` from the app's
  own shortcut (no other shortcut is touched); `add` does the same for an
  existing shortcut, and the installer runs `repair` when the app is
  already in the library. While Steam runs nothing is written (Steam would
  overwrite it); if the named branch no longer exists the installer asks
  to close Steam and run it again. A shortcut pinned to `stable` still
  works, so it is repaired quietly the next time Steam is closed.
- **Rule:** keep CI and `scripts/build-flatpak.sh` on `stable`.

## D45. Fifth audit (ISSUES.md Part V, Gemini, v0.3.5) reviewed

Each finding was checked against the code; fixed unless noted.

- **Plex playlist after an error:** a failed file used to drop the server
  connection, so every following episode played without its token and
  failed too. Now a file that fails although the server answered only
  drops the streaming token (`forget_token`); when the server is
  unreachable (`prepare` → `unreachable`), the rest of the playlist is
  cleared and the file fails at once (`stream-open-filename` set to an
  unknown protocol: 0.03 s instead of a network timeout per episode), with
  "Can't reach the Plex server".
- **Keep-awake helper:** breaks out when the bus goes away (was a 100 % CPU
  loop), waits at most 1 s at a time with a SIGTERM handler that
  interrupts the wait (a signal just before the wait could hang it while
  holding the inhibition), checks its parent each second (subreapers),
  guards the unique-name parsing and the status path length. The Lua side
  reports a helper that exits by itself, falls back to the private data
  dir instead of `/tmp`, and removes the status file on stop.
  *Not adopted:* the claim that `PR_SET_PDEATHSIG` would fire when an mpv
  worker thread ends mid-film: the thread that spawned the helper stays
  blocked on it until it exits.
- **Crop black bars:** opposite sides are paired (bars are symmetric), so
  a dark sky or a shadow on one side is no longer cropped; a failed
  detection leaves the mode at Fit so the next press retries (changed in
  D50: that kept right presses from ever leaving the mode). *Not
  applicable:* the still-cropped screenshot after clearing `video-crop`;
  detection never runs while a crop is active.
- **Smaller fixes:** recently played episodes continue in name order; pre-
  v0.3.1 resume entries keep their place when marked; the Plex PIN expiry
  is noticed whichever answer arrives last; the Subtitles menu rebuilds
  after a download; stale `after_load` callbacks are cleared; B closes
  Advanced statistics; NUL bytes are dropped from curl config values; the
  launcher reads `config.ini` keys and values like the app (`-`, quotes).
- **Installer:** keeps the `stable` copy while installing (a failed install
  no longer leaves nothing), runs `steam_shortcut.py add` whenever Steam is
  closed (adds the shortcut to every Steam profile, unpins, artwork), and
  `BRANCH_RE` no longer swallows quotes.
- **Battery / speed:** paused playback does no periodic work (no overlay
  re-render every 4 s, no 0.5 s tick); Y re-sorts the loaded entries in
  place (no new Plex request); `video-params` is read once per render; the
  subtitle store skips its folder check for Plex items and known keys.
- **Polish:** the metainfo feature list mentions Plex, recently played,
  black-bar cropping and keeping the screen awake.

## D46. Night mode: compressor + limiter, before everything else

- **What:** *Night mode* in the audio menu (Y), `[playback] night_mode`
  (off by default): `acompressor` (threshold −30 dBFS, ratio 4:1, attack
  10 ms, release 300 ms, soft knee, +5 dB make-up, `link=maximum` since
  D49) then `alimiter`
  (−1 dBFS, auto-level off), as one labelled `lavfi` graph added with
  `af pre`.
- **Why these numbers:** measured with pink noise rendered through mpv:
  a passage at −43 dBFS RMS comes out 5 dB louder, one at −18 dBFS 8 dB
  quieter (the 25 dB gap becomes 12 dB); at dialogue-like levels (−32 /
  −22 dBFS, 5.1) +5 / −1 dB. Loud passages never come out louder than
  without it, so turning it on doesn't jump the volume. A first try with
  +10 dB make-up raised everything 10 dB: rejected for that reason.
- **Any output:** it works per channel, so 5.1 to a TV or receiver (LPCM)
  keeps its layout; with headphones it runs before headphone surround
  (`af pre`). Not offered with `audio_passthrough` (compressed audio can't
  be filtered). Session toggle, like surround.
- **Alternatives:** `dynaudnorm` (smoother, but seconds of look-ahead and
  more CPU), `loudnorm` (two-pass/real-time EBU R128, much heavier), a
  centre-channel boost for 5.1 (only helps 5.1 sources, and only when
  downmixing).

## D47. Skip intro / credits from Plex markers

- **Data:** Plex detects intros (Plex Pass) and credits on the server and
  returns them as `Marker` entries when the item is fetched with
  `includeMarkers=1`; the app already fetches the item in `on_load`
  (`plex:prepare`), so no extra request. `final` marks the closing
  credits. Verified on the owner's server: most episodes carry an intro
  and a credits marker, films a credits marker.
- **UI:** while a marker plays, a pill at the bottom right says *R2 Skip
  intro*, *R2 Next episode* (closing credits with a next playlist entry;
  *Next video* for films) or *R2 Skip credits*; it sits above the
  controls when they show. R2 was "next chapter", the same direction; A
  stays pause. Only the closing credits go to the next entry: credits in
  the middle of a film may be followed by more of it.
- **Options:** `[playback] skip_intro = ask | auto | off`, `skip_credits =
  ask | off`. `auto` skips an intro once per file (seeking back into it
  shows the prompt instead). Credits are never skipped automatically:
  post-credits scenes exist.
- **Cost:** a 1 s timer, only while a file with markers plays (not when
  paused), plus a check after each seek (`playback-restart`).
- **Local files:** not yet. Chapter names ("Opening", "Ending") could feed
  the same `dvp/markers.lua`, but they are too inconsistent to act on
  without the user asking.


## D48. Headphone surround: diffuse-field equalized HRTF, dialogue-matched level

Supersedes the HRTF file and gain of D27, after the owner found surround
quieter and thinner than plain playback on a Deck.

- **Cause (measured):** the MIT KEMAR responses are recorded at the dummy
  head's eardrum with a small loudspeaker. Averaged over all directions
  they have the ear canal resonance (+20 dB around 2.5 kHz, relative to
  200–500 Hz) and the speaker's bass roll-off (−23 dB below 40 Hz).
  Headphones already produce the ear canal response, so it was applied
  twice. With pink noise on one channel against mpv's stereo downmix: 5.1
  dialogue (centre) −6 dB, the same on 7.1 −12 dB, main-channel bass below
  120 Hz −32 dB.
- **HRTF:** `hrtf/mit_kemar_normal_pinna_dfeq.sofa`, made by
  `tools/equalize-hrtf.py` from the original file: every response is
  filtered with a fit of the inverse diffuse-field average (a low shelf
  capped at +18 dB and five peaking filters), then rounded to 24-bit steps
  so it compresses like the 16-bit original (1.8 MB). Only `Data.IR`
  changes (edited in place with h5py), so libmysofa reads the file as
  before; a copy with longer responses (1024 taps) was rejected by
  libmysofa. Result: the average is flat within ±1.5 dB from 80 Hz to
  12.5 kHz; the differences between directions (the 3D cues) are kept.
  The 512-tap responses can't hold more bass: −3 dB at 63 Hz, −8 dB at
  40 Hz (was −12.5 and −21). The LFE channel doesn't go through the HRTF,
  so the deepest effects aren't affected.
- **Level:** gain 12.5 dB for 5.1, 3 dB more per extra channel
  (sofalizer subtracts 3 dB per input channel, so 7.1 is 18.5 dB):
  centre-channel dialogue measures the same loudness as the downmix
  (−34.6 LUFS both), so toggling surround doesn't change the volume; with
  all channels playing it's 1.7 dB louder (surround channels to the side
  are louder at the near ear, as with real speakers). The filter is
  replaced when the next file has another channel count. Since D49 the
  gain is a `volume` filter after sofalizer, followed by a limiter.
- **LFE:** mpv's stereo downmix drops the LFE channel; sofalizer adds it to
  both ears. `lfegain = 3` puts it level with the main channels' bass,
  like FFmpeg's downmix with the LFE included. The cinema calibration
  (+10 dB) was rejected: that much bass on top of a downmix-level
  soundtrack would clip loud scenes.
- **Rejected:** an EQ after sofalizer (simpler, but it boosts the LFE
  along with the main channels' bass, and sofalizer's `lfegain` can't go
  low enough to compensate); an extra bass shelf after it (+2 dB on the
  main channels' bass, +5 dB on the LFE); another HRTF set (SADIE II
  needs the same equalization and is 36 MB).

## D49. Sixth audit (ISSUES.md Part VI, Gemini, v0.4.0 work) reviewed

All findings checked against the code, FFmpeg 8 and measurements; fixed
unless noted.

- **1.1 Night mode on 5.1/7.1:** `acompressor` defaults to `link=average`,
  so dialogue alone in the centre of 5.1 was measured 15 dB too low.
  Measured: loud centre-only 5.1 came out 4 dB *louder* with night mode;
  with `link=maximum` it is reduced like stereo (−6.4 dB on the same
  test). One gain for all channels keeps the balance.
- **1.2 Surround clipping:** confirmed but smaller than reported: with all
  six channels near full scale, the old filter peaked at +2.7 dBFS (the
  plain downmix at +2.2) and sofalizer logged 135 "samples clipped"
  warnings in 10 s. Now `sofalizer` runs at gain 0, then `volume` and an
  `alimiter` at −1 dBFS: peaks −1.0 dBFS, no warnings, dialogue loudness
  unchanged (−34.6 LUFS).
- **1.3 Night mode at start:** `af pre` while idle only stores the option,
  so missing filters would have muted the first file. The filter is now
  added once audio is open, where a failure is reported and rolled back.
- **2.1 Next episode left the episode unfinished:** R2 on the closing
  credits now counts the episode as ended (`ctx.finished()`; the final
  report uses the duration as position), so Plex and `resume.json` mark
  it watched.
- **2.2 R2:** the triggers no longer auto-repeat (holding R2 on *Skip
  intro* went on to the next chapter); R2 checks the marker at the
  current position instead of the last 1 s check; the marker timer stops
  during a skip and restarts on `playback-restart`. The reported prompt
  flashing during an exact seek doesn't happen (mpv reports the seek
  target as `time-pos` while seeking), but stopping the timer is cheap.
- **2.3:** markers are cleared at the start of `on_load` (the previous
  file's prompt could stay up while a Plex item is prepared); the marker
  prompt is redrawn on resize; "Resumed at …" is shown before the
  automatic intro skip, so "Skipped intro" replaces it. Declined: moving
  the start position past an intro at 0:00 in `on_load`; the extra seek
  happens before the first frame and costs one range request.
- **3.1 Keep-awake helper:** after SIGTERM it no longer writes the status
  file (which the app had removed and a new helper may be using) or makes
  the second D-Bus call.

## D50. v0.4.1: video info, Plex in Recently played, Remove from Continue watching

Requests from the owner after v0.4.0.

- **Video info** in the library (View, or *Menu → Video info*;
  `dvp/videoinfo.lua`): file, size, duration, container, bitrate; video
  codec/profile, resolution, frame rate, bit depth, HDR type, colour
  primaries, mastering peak, MaxCLL/MaxFALL, video bitrate; one row per
  audio and subtitle track. A wide side panel (`wide = true`) so paths
  fit; the selected row scrolls what still doesn't.
  - **Local files: ffprobe**, now built from the FFmpeg already in the
    bundle (`--enable-ffprobe`, the only program). mpv can't describe a
    file without loading it as playback (resume, keep-awake, refresh
    matching would all react), and its `track-list` lacks the Dolby Vision
    configuration and HDR10+. Run in the background, only when asked: one
    run for container and streams, a second one that decodes the first
    video frame (`-read_intervals %+#1 -show_frames`), where HDR10+ and
    the brightness metadata are. The frame is needed for the colours too:
    FFmpeg 9's ffprobe left the HDR10 test file's transfer and primaries
    "unknown" at stream level (FFmpeg 8 filled them). Measured: 40 ms for
    the 1080p HDR10 test file.
  - **Plex: the item's metadata** (`/library/metadata/<id>`: Media, Part,
    Stream), not ffprobe over the network, which would need the token in
    the URL (argv). Plex gives `colorTrc`/`colorPrimaries` and the
    `DOVIPresent`/`DOVIProfile` fields, but no brightness metadata;
    HDR10+ only when its display title says so. The folder is the file's
    path on the server.
  - A video that signals no transfer function is shown as SDR (what
    players assume); Dolby Vision profile 5 has no HDR10 base layer, so
    it isn't labelled HDR10.
- **Plex videos in *Recently played*** (reverses D42's local-only rule).
  `save_progress()` also writes the item to `resume.json` under
  `plex://<machine>/library/metadata/<id>` (stable, unlike the stream URL
  that holds the server's address) with its label. The entry is drawn
  from that local copy, without contacting the server (no network work
  until the user acts), and listed while the account still has that
  server. A opens it through `plex:resolve()`: fresh metadata (the server
  stays the source of truth for the position) and, for an episode with
  `autoplay_next`, the rest of its season. Mark watched/unwatched there
  goes to the server and updates the local copy.
- **Remove from Continue watching** (Plex, library menu inside *Continue
  watching*): most entries there are "next up" episodes not yet started,
  which only offered *Mark as watched*; *Mark as unwatched* would change
  nothing for them. Plex's own action is
  `PUT /actions/removeFromContinueWatching?ratingKey=` (Plex Web,
  python-plexapi), which keeps progress and applies to every Plex app.
  *Continue watching* is now read from the `/hubs/continueWatching/items`
  hub, the list Plex apps show (same items as `/library/onDeck` on the
  owner's server), with `/library/onDeck` as a fallback when a server
  answers 400/404. Checked read-only: the server answers 400 for the
  action without an item and 404 for unknown actions; the removal itself
  is still to be confirmed on a real account. Partly watched items keep
  both *Mark as watched* and *Mark as unwatched* (D42).
- **Picture mode after "No black bars found"** (bug): D45 left the mode at
  Fit so the next press would retry, but the next mode to the right of
  Fit is *Crop black bars* again, so pressing right never left it.
  `crop_bars = "none"` now keeps the row on that mode (shown as "No black
  bars found", picture at Fit): right goes on to Fill, left back to Fit,
  and coming back to the mode retries.

## D51. HDR experiment: who tone-maps, and SDR to HDR (test build)

Status: **done, outcome in D52**: the owner found the difference a
matter of taste, so all choices ship as settings, defaulting to the
shipped behaviour.

- **Question 1: who fits HDR to the display.** Shipped behaviour: mpv
  sends HDR10 with the source's static metadata (`target-colorspace-hint`,
  hint mode `target` with `target-peak=auto` = the source's values);
  gamescope or the TV does the rest. libplacebo can do better with
  information the display never gets: Dolby Vision and HDR10+ per-scene
  metadata, or measured peaks. Three choices in the playback menu
  (`dvp/hdrtest.lua`, *HDR mapping (test)*), session only:
  - *Display*: shipped behaviour.
  - *Per scene*: `target-colorspace-hint-mode=source-dynamic`, which sends
    the per-scene metadata to the display as it changes (measured on a
    Dolby Vision 8.1 film: 112 nits signalled in a dark scene instead of
    the 1000-nit master).
  - *App*: `target-peak=<App peak>` (300–2000 nits, default 1000, the
    Deck OLED's HDR peak) and `hdr-compute-peak=yes`: mpv tone-maps and
    tells the display the content peaks there, so gamescope or the TV
    should have nothing left to compress. Risk to check by eye: a second
    mapping by gamescope.
- **Question 2: SDR to HDR.** mpv's `inverse-tone-mapping` with PQ /
  BT.2020 output and highlights up to 300–1000 nits (*SDR to HDR (test)*,
  off by default). Measured: gamescope's swapchain switches to
  `HDR10_ST2084` and back when turned off. Expected trade-offs:
  invented highlights, banding in 8-bit sources, extra GPU
  work and brighter OLED pixels (battery); TVs switch picture mode for
  every SDR file.
- Not offered on the Deck LCD (SDR panel) or with `hdr = off`. Options are
  set only when a file's transfer function becomes known or a choice
  changes; the values at start (from mpv.conf and the quality profile)
  are restored when a choice goes back to the shipped one.
- The info panel shows *HDR test* (what is applied) and *Signalled peak*
  (what the display is told), and says "HDR" instead of "HDR passthrough"
  while a test choice is active.
- Verified in headless gamescope (HDR on, Deck OLED profile, installed
  Flatpak): all three mappings and SDR to HDR change
  `video-target-params` as expected, hardware decoding and 0 dropped
  frames throughout.

## D52. HDR choices ship as settings, in a Video menu

The D51 test build showed that which HDR mapping looks best is
subjective (owner, Deck OLED and TV). So every choice ships, with the
v0.4.0 behaviour as the default:

- **Video menu** (*Menu → Video*, `player:open_video_menu()`), shaped like
  the audio and subtitle menus: video tracks (only when there is a choice;
  cover art doesn't count), *Picture* and *Match refresh rate* (moved from
  the playback menu, which now has a *Video* row showing e.g.
  "Fit · HDR"), then the HDR rows. No button of its own: the face buttons
  are taken, and it is used less often than audio or subtitles.
- **HDR rows** (`dvp/hdr.lua`, which replaces `dvp/hdrtest.lua`): *HDR*
  on/off; for HDR sources *HDR mapping* (Display / Display, per scene /
  App) and, for App, *Peak brightness*; for SDR sources *SDR to HDR*.
  Contextual, so a file only shows what applies to it. Not on a Deck LCD.
- **HDR off at runtime:** `target-colorspace-hint=no` mid-file makes
  gamescope's swapchain go back to sRGB and mpv tone-map to SDR; on again
  returns to HDR10 (measured in headless gamescope). Before, `hdr = off`
  was applied once at startup by `display.lua`; now `dvp/hdr.lua` owns it.
- **Persistence:** like night mode, the menu changes the session and
  `config.ini` holds the defaults (`hdr`, `hdr_mapping`, `hdr_peak`,
  `sdr_to_hdr`). The app never writes config.ini.
- **Screens not in HDR mode** (SteamOS HDR off, an SDR TV): *SDR to HDR*
  and *App* would make the picture dim and washed out (measured: mpv falls
  back to an SDR target but keeps the 600-nit inverse mapping). mpv's
  output tells whether the screen is in HDR mode, so after a change that
  should give HDR output, a one-shot check (1.5 s) reads
  `video-target-params/gamma`: PQ/HLG means an HDR screen; anything else
  turns those two choices off for the session with a toast, and the menu
  then shows "Screen not in HDR mode". At most one short glitch per
  session, and no work while idle. All choices are dropped there (D53).
  A known HDR screen is checked again with each file (docked to an SDR
  TV); a known SDR screen becomes HDR again as soon as mpv outputs HDR
  (`video-target-params/gamma` observed), not by retrying every file,
  which would flash every SDR file on an SDR TV with SDR to HDR set.
- **Info panel:** an *HDR* row says what is applied ("App maps to 1000
  nits", "Off (tone-mapped to SDR)"…); the badge shows "SDR → HDR" while
  SDR to HDR is active.

## D53. Seventh audit (ISSUES.md Part VII, Gemini, v0.4.1 work) reviewed

All findings checked against the code and in headless gamescope; all
fixed.

- **1.1 Badges and info panel after an HDR choice while paused:** the
  output changes a frame later, and no timer runs while paused. The
  player now observes `video-target-params/gamma` (fires on change only)
  and redraws the overlay / info panel if shown. Verified: HDR off while
  paused shows "HDR10 → SDR" at once.
- **1.2 Screen not in HDR mode:** `effective()` now drops every choice
  there (*Display, per scene* was still described in the info panel
  although the output was SDR), and `check()` always rebuilds an open
  Video menu when it learns the screen is SDR, not only when it turned
  something off. Verified with the menu opened before the check.
- **1.3 Screen state cached for the session:** a known HDR screen is
  checked again with each file; a known SDR one is promoted as soon as
  mpv outputs HDR (see D52 for why not every file). Changing the dock or
  SteamOS's HDR setting in the middle of a file still takes the next file.
- **2.1 Section headers took the cursor** (Video info, Controls, About):
  `selectable()` skips them; scrolling up onto a section's first row
  shows its header; the Video info workaround (`selected = 2`) is gone.
  The highlight did not disappear on headers as reported; the cursor
  just stopped on rows that do nothing.
- **2.2 Plex colour names** are lowercased before lookup (servers report
  lowercase today; cheap hardening).
- **2.3 Plex item from *Recently played*:** a toast ("Opening from
  Plex…") while the server is asked; the answer only opens the video if
  the cursor is still on that row with nothing else opened (a dialog
  opened and cancelled meanwhile no longer leads to a surprise start);
  the server's progress is copied into the row (`resume:sync`, play time
  kept).

## D54. *Display, per scene* only for videos with per-scene metadata

Owner's question: plain HDR10 has no per-scene information, so why offer
it there? Measured in headless gamescope (HDR on): with
`target-colorspace-hint-mode=source-dynamic`, an HDR10 file signals the
same 1000 nits as `target`, on the Deck profile and on the TV profile
(where `hdr-compute-peak` is on: mpv's measured peaks feed its own tone
mapping, not the metadata sent to the display). A Dolby Vision 8.1 file
signals the scene's value (116 nits in a dark scene).

- mpv's `video-params` only carry scene values (`scene-max-r/g/b`,
  `scene-avg`, `max-pq-y`, `avg-pq-y`) when the file has Dolby Vision RPU
  or HDR10+ metadata. `Hdr.has_scene_metadata()` checks them, or a Dolby
  Vision track, once per file when the transfer function becomes known
  (the first frame carries them).
- Without them the menu offers *Display* and *App* only, and a
  `dynamic` choice (config.ini, or picked on an earlier video) works as
  `static` and shows as *Display*; it applies again to the next video
  that has the metadata. The info panel no longer claims per-scene
  metadata for HDR10.
- HDR10+ is covered by the same fields but untested here (no HDR10+
  sample).

## D55. Jellyfin as a second media server (v0.5.0)

Goal: feature parity with Plex where Jellyfin allows it, without
changing how Plex behaves (owner's request: don't break tested features).

- **One interface for both** (`dvp/servers.lua`): library entries refer to
  their item with `server` / `server_recent` (was `plex` / `plex_recent`),
  whose `backend` names the module; the browser, the playback hooks,
  subtitles, video info and the player ask the router. `dvp/plex.lua`
  only gained `ID`/`NAME`, the `backend` field, `video_info()` and
  `recent_ref()`. Subtitle storage keys of Plex videos are unchanged
  (`plex-<machine>-<ratingKey>`), so earlier downloads still load.
  Verified on the owner's Plex server after the change (read-only):
  browse, Continue watching, play, info panel, Recently played with the
  rest of the season, Video info.
- **Finding servers:** Jellyfin answers a UDP broadcast on port 7359
  ("who is JellyfinServer?"). mpv's Lua has no sockets, so a small helper
  (`helper/dvp-discover.c`) sends it on every IPv4 interface and prints
  the answers. Servers it can't see (another network, Docker without host
  networking) go in config.ini (`[jellyfin] server = URL`). No address
  typing in the UI: there is no keyboard in game mode.
- **Sign-in: Quick Connect.** A 6-digit code approved in a Jellyfin app
  where the user is signed in (profile → Quick Connect); the QR code opens
  that page of the server's web app (`/web/#/quickconnect`). No
  passwords. The server issues a device token (Dashboard → Devices);
  *Sign out* revokes it (`/Sessions/Logout`) and forgets the server.
  `jellyfin.json` is owner-only, like `plex.json`.
- **http on the LAN:** Jellyfin servers usually have no certificate, so
  plain http is allowed, but only to private addresses (RFC 1918,
  loopback, link-local, `.local`, single-label names); anything else must
  be https. Unlike Plex (D39) there is no opt-in: an https-only Jellyfin
  would not work for most home setups. Before the token is sent, the
  address must answer `/System/Info/Public` (no token) with the server's
  id; if the saved address doesn't, the LAN is searched for the same id
  (the server's address changed), and each answer is checked the same
  way before it is used (D59).
- **No token for mpv:** mpv logs header values at `-v` (measured), and
  Jellyfin has nothing like Plex's transient token. But Jellyfin serves
  `/Videos/<id>/stream?static=true` and subtitle files without a token
  (measured on 12.4), so mpv gets none. Checked once per connection with
  a 1-byte range request; a server that refuses gets the token in the
  header (then visible in verbose logs). Verified: a verbose log of a
  Jellyfin playback contains no token.
- **Listings:** server page = *Continue watching* (`/UserItems/Resume`),
  *Next up* (`/Shows/NextUp`, without resumable episodes, which are in
  Continue watching), then the libraries (`/UserViews`; music, books,
  photos and Live TV skipped). Shows → seasons → episodes; a one-season
  show opens straight into its episodes. Libraries sort by name or date
  (`SortName`, `DateCreated`); seasons, episodes and the two lists keep the
  server's order, and their videos play alone (no auto-play of unrelated
  items).
- **Playback:** direct play only (no transcoding), like Plex. The on_load
  hook fetches the item (resume point, size, media source, external text
  subtitles as `.srt`/`.ass`/`.vtt`) and, when the server has them, its
  media segments: *Intro* → skip intro, *Outro* → skip credits / next
  episode (D47). Jellyfin only has segments when a plugin detects them
  (e.g. Intro Skipper); the owner's server has none, so the prompt is
  untested on Jellyfin (the markers logic is shared and unit-tested).
- **Progress:** `/Sessions/Playing` on the first report, then
  `/Sessions/Playing/Progress`, and `/Sessions/Playing/Stopped` when the
  file closes; watched / unwatched with `/UserPlayedItems/<id>`. Jellyfin
  marks a video played past 90 %, like Plex, so main.lua's rule (mark it
  only below that) is shared.
- **Not possible:** *Remove from Continue watching* keeping the progress
  (Jellyfin has no such call; only clearing the position, which is *Mark
  as unwatched*), so the menu entry is Plex-only.
- **Tests against the owner's server:** `tools/jellyfin-dev-account.py`
  (Quick Connect, token in git-ignored `.dev/jellyfin/`); headless runs
  are read-only unless `JELLYFIN_WRITE=1`. Write tests (owner's OK,
  2026-10-27, items restored afterwards): progress reaches the server
  from the periodic report and from a quick stop with no earlier report;
  resume starts at the server's position; *Continue watching* shows it;
  *Mark as watched* / *unwatched* from a listing and from *Recently
  played*; stopping an episode at 96 % makes Jellyfin mark it played and
  *Next up* move to the next one. *Mark as unwatched* restores the exact
  starting state (position 0, play count 0). Never commit the server's
  address, name, ids or library titles; tests use made-up data.

## D56. Where a video is: tags in *Recently played*, Source in Video info

*Recently played* mixes local files and server videos, and with two
servers the same film can be listed twice (played from Plex and from
Jellyfin, or a local copy and a server copy). They stay separate rows:
each place keeps its own progress and watched state (the servers sync
theirs with their other apps), so merging them would show one place's
progress for another's video. Instead each row has a small tag on the
right: *Local*, *SD Card*, *USB*, *Drive* (the local source holding the
file, by longest path prefix, `library.source_for`), or the service
name, with the server's name when more than one server of that service
is signed in.

Video info's first row is *Source*: "Local · Videos", "SD Card (Label)",
"USB drive · Label", or "Plex · <server> · local network / remote" (how
the app reached it). *Folder* stays the path on the disk or on the
server. The in-player Stream row (D55) already said this while playing.

## D57. Headphone surround: 5.1 surrounds behind the listener

The owner found the front/rear separation of 5.1 on headphones subtle.
Cause: most 5.1 tracks decode as "5.1(side)", and sofalizer puts side
channels at 90° (`af_sofalizer.c`), right beside the ears. In a 5.1 mix
they are the surrounds, which a 5.1 room has at 100–120° (ITU-R BS.775).
Measured with pink noise on the left surround through the shipped HRTF,
left ear relative to the front speaker (30°): the rear cue, a dip in the
4–6 kHz band, is −2 dB at 90°, −6 dB at 110° and −10 dB at 130°; at 150°
the dip widens to 6–10 kHz but the left/right difference shrinks (3.7 dB
vs 6.6 dB at 90°), which loses the sense of width.

- **Decision:** 5.1 and 5.1(side) surrounds at ±120°, the back end of the
  ITU range (`Surround.SPEAKERS`). 7.1 keeps sofalizer's sides at 90° and
  backs at 150°, which is how 7.1 rooms are laid out.
- **FFmpeg quirk:** sofalizer's `speakers` option looks channel *names* up
  as layout indexes (`vspkrpos[AV_CHAN_SIDE_LEFT]` is read as layout
  index 9), so "SL 120" does nothing on 5.1. Positions are given by index
  ("4 120|5 240"), which is why they depend on the layout name
  (`audio-params/channels`).
- **Limits that remain:** a generic dummy head with no room sound and no
  head tracking can't place sounds as firmly as speakers: front sounds
  tend to stay close to or inside the head, and front/back confusions are
  common. Adding room reflections (a binaural room response) would help
  externalization; that is a larger change, not planned yet.
- Dialogue level (D48) is unchanged: the centre channel isn't moved.

## D58. Subtitle brightness

White subtitles glare in dark scenes, above all on OLED and HDR screens.
*Subtitle brightness* (playback menu, 30–100 % in 10 % steps) sets
`sub-color` to a grey for text subtitles (any screen) and lowers
`image-subs-hdr-peak` for picture subtitles (PGS, VobSub, DVB), following
the grey's light output (`peak × level^2.2`, from the 203 nits of
mpv.conf), so both kinds dim alike on HDR. mpv has no colour control for
picture subtitles on SDR output, so those stay as they are there.
Styled ASS subtitles keep their own colours (mpv only applies `sub-color`
to plain text). Session-wide like the subtitle size, not saved; no
brighter-than-white setting (203 nits is already the HDR reference).

## D59. Eighth audit (ISSUES.md Part VIII, Gemini, v0.5.0 work) reviewed

All findings checked against the code; fixed unless noted.

- **1.1 Anonymous-stream check:** confirmed with curl: `max-filesize 1`
  makes curl fail (exit 63, no HTTP code) on any 401/403 with a body, so
  the check never concluded and ran again before every video of a
  server that needs the token. The body now goes to `/dev/null` with a
  64 KB cap (error pages fit; a server that ignores Range and starts
  sending the video hits the cap, which also means "no token needed").
- **1.2 One-season shows** (`series_episodes`) were sortable, so *Date*
  sort reversed their episodes: now kept in the server's order like
  seasons and episodes. *Recently played* auto-play also falls back to
  the whole show for an episode outside any season.
- **1.3 Discovery answers were not verified:** anyone on the LAN can
  answer the broadcast, and `connect()` (when the saved address stops
  answering) took the address of an answer with the right id and sent
  the token there, contrary to D55. Every answer is now probed
  (`/System/Info/Public`, no token) and kept only if the address answers
  with the same id; `parse_discovery` keeps answers with the same id from
  different addresses apart (a fake first answer can't hide the real
  one), at most 16, and dvp-discover stops after 64 packets. `config.ini`
  addresses win over broadcast ones (a server in a container may announce
  an address that can't be reached). Tested against the owner's server
  with a wrong saved address: found again and saved.
- **1.4 "Playing" state:** a playback that ended without a position left
  the item marked as started, so the next play of it began with a
  progress report instead of "playing". `prepare()` resets it; sign-out
  clears all. Declined: reporting "playing" as soon as the file loads
  (also for Plex): the first report at the first pause or 30 s tick is
  tested behaviour, and servers show the session from then.
- **2.1 Jellyfin HDR type** without `ColorTransfer`: taken from
  `VideoRangeType` (HDR10, HDR10Plus, HLG, DOVIWith…).
- **2.2 Sign-in from the only folder:** with one source and nothing
  recently played the start screen is skipped; signing in to Plex or
  Jellyfin from there left the new server out of sight. Sign-in now goes
  to the start screen (`reload_to_start`). Other reloads (an SD card
  inserted while browsing) keep the folder, as before.
- **2.3 Version and metainfo:** done at release time, as for every
  release (version.lua, metainfo `<release>`, CHANGELOG heading).

## D60. Downloads for offline playback, and deleting local videos (v0.6)

**Downloads.** *Menu → Download* on a Plex or Jellyfin video (*Download
season* on a season, *Download all episodes* inside one) saves the
original file in `[library] download_folder` (default
`~/Videos/Downloaded`), which is a library source of its own while it
holds something. Original file, no transcoding: same quality, HDR and tracks as
streaming, and the file is what the server has (sizes can be large).

- **Names** as a media library: `Title (Year).ext`,
  `Show/Season 01/Show - S01E02 - Title.ext` (`Specials` for season 0),
  cleaned for FAT/exFAT microSD cards (no `/\:*?"<>|`, control
  characters, leading dots or trailing dots/spaces; 120 bytes per name), a
  " (2)" when the name is taken. The server's external text subtitles go
  next to it as `<name>.<lang>.<ext>` (mpv's `sub-auto=fuzzy` loads them).
- **Permission:** Plex: the part URL with `download=1`, refused unless the
  server is the user's own or its metadata has `allowSync` (the owner
  allows downloads). Jellyfin: `/Items/<id>/Download` (the server checks
  the user's download permission) and `CanDownload` is honoured.
- **Transfer:** one at a time, `curl` with the token in a header on stdin
  (never in argv or mpv, never stored in `downloads.json`; a fresh request
  for the URL at every start), into `<file>.part`, `--fail` (an error page
  never lands in the file), `--continue-at -` (stopping, network loss or
  quitting continue where they ended), no time limit but abort below
  1 KB/s for 60 s. Complete when the size matches the server's; then
  renamed. A server that can't continue (exit 33) starts over once. Free
  space is checked first (`df`; size + 256 MB).
- **When it runs:** network errors are retried 3 times, 15 s apart (any
  progress resets the count), then the download stops and waits. After
  closing the app, unfinished downloads are listed as stopped and resume
  only when asked (*Resume all*): no network work the user didn't start.
  mpv ends curl when the app quits (verified; `shutdown()` also stops it
  and saves the state).
- **Downloads menu** (library menu, once there is any download):
  progress and speed, refreshed once a second only while it is open;
  stop, resume, cancel (deletes the partial file); finished ones to play,
  show in the library or delete. Server rows carry a tag (*Downloaded*,
  *Downloading*…). Finishing is announced in the library, not over a
  playing video.
- Not in v0.6: progress of a downloaded copy is local (not reported to
  the server); keeping the Deck awake during long downloads.

**Deleting.** *Menu → Delete from this device…* on a local video, with a
confirmation that defaults to *Cancel*. Only when `delete_refusal()`
finds nothing against it: an absolute path without `.`/`..` parts, inside
a local library source (folder, SD card, USB drive; never the source
itself), a configured video extension, and not on a network filesystem
(the mount's type from mountinfo: cifs, nfs, sshfs, rclone, gvfs…),
so a NAS mounted into a library folder is never touched. Media servers
are never asked to delete anything: server videos are URLs, and a unit
test checks that the only DELETE request in the code is Jellyfin's
"unmark watched". Subtitle files that belong to the video go too (those
that match a longer video name belong to that one); folders left empty
inside the download folder are removed, up to it. Its resume entry and
download record are dropped.

**Sandbox:** both need write access, so the library folders
(`xdg-videos`, `xdg-download`, `/run/media`, `/media`, `/mnt`) are no
longer `:ro`. The point of D39 stays: no access to the rest of the home
folder (SSH keys, other apps' data). A folder can be made read-only again
with `flatpak override … --filesystem=/path:ro`.

Verified against the owner's test servers (read requests only): Jellyfin
films and an episode with its subtitle, a Plex film, exact sizes; stop at
8 %, resume, file identical to the server's (SHA-256); cancel; quitting
mid-download; in headless gamescope: Download, tags, Downloads menu with
progress, resume, Show in the library, delete with confirmation.

## D61. Bug hunt (v0.6.0 work)

A review of the new download and delete code and of the older modules,
with end-to-end runs against the owner's test servers (reads only), local
test servers for the error paths, headless gamescope, and a new bytecode
check for stray globals. Found and fixed:

- **Downloads: permanent refusals were retried.** "The owner doesn't
  allow downloads", an expired sign-in or an item gone from the server
  were retried 3 times like a network error and ended as "Stopped". The
  backends' `download_info` now says when an error is final (`fatal`):
  the download fails at once with the reason. Jellyfin also refuses
  folders and non-videos ("Not a video").
- **Downloads: cancel during the subtitle step** left the finished video
  on disk, no longer tracked; the job now records `saved`, and cancel
  removes the video and its subtitle files.
- **Downloads lost OpenSubtitles subtitles:** subtitles downloaded while
  streaming a server video are stored under that item; they are now
  copied next to the downloaded copy too.
- **Downloads without a download folder:** an empty `download_folder`
  (documented as "no downloads") still offered *Download*; it no longer
  does. A relative path is ignored instead of downloading relative to
  mpv's working folder.
- **`utils.readdir` lists `.` and `..`**, which broke four things: the
  download folder never looked empty (shown on the start screen after its
  last video was deleted), folders left empty by a delete were never
  removed, `show_hidden = yes` listed `.` and `..` as folders (`..` led
  out of the library folder), and the "nothing downloaded yet, skip
  hashing" shortcut of online subtitles never applied (every local file
  was hashed when it started). `util.readdir` drops them; all callers use
  it.
- **Jellyfin servers from config.ini:** discovery kept the answers in a
  table indexed by line and read it with `ipairs`, which stops at the
  first hole: if the first listed server didn't answer, the ones after it
  were never found.
- **Speed** in the playback menu showed 1.25× as "1.2x" (`%.2g`).
- **Idle work:** the 30 s progress save timer ran while the library was
  idle; it now runs only while a file is open.
- **Delete** kept the cursor at the top of the folder; it now stays where
  the deleted video was.
- **Downloads menu:** opening a download's own menu closed the Downloads
  menu (menus close their parent before an action unless `keep_open`).

New test: `tests/run.lua` checks every module's bytecode for globals
other than the standard ones (a typo, or a local used before its
declaration, reads a nil global), where LuaJIT's `jit.bc` exists (the
Flatpak's mpv); skipped elsewhere.

## D62. Decoding choice in the Video menu (v0.6.0 work)

- **Problem:** a 4K60 AV1 HLG video stuttered on a Deck OLED (3–5 dropped
  frames per second, a regular "EKG" in Steam's frame-time graph) with
  hardware decoding (VA-API), in HDR and SDR alike. Tests with versions
  of the same clip: 4K60 HEVC and 1080p60 AV1 were smooth, 4K30 AV1 was
  better but not smooth. So the Deck's hardware decoder is the limit for
  4K AV1, not drawing, frame timing or HDR. A larger decode-ahead queue
  (`vd-queue-enable`) didn't help; Vulkan decoding isn't available there
  (mpv falls back to software).
- **Software decoding** (dav1d on the CPU) played it noticeably smoother,
  at about twice the power. That is a trade-off the owner wants to make
  per video, so the app doesn't switch by itself.
- **Choice:** *Decoding* (Hardware / Software) in the Video menu sets
  `file-local-options/hwdec`: "no", or back to the configured `hwdec`
  (the `auto` list when `config.ini` says `no`). mpv swaps the decoder in
  place, keeping the position; other files start with `config.ini`'s
  value. The choice is remembered per video: `decoder` ("software" /
  "hardware", only when it differs from `config.ini`) in the video's
  `resume.json` entry (the local copy's key for Plex / Jellyfin videos),
  saved with the position and set file-locally in `on_load` before the
  decoder starts. Independent of `resume = no`, which is about positions
  and tracks. The row shows "Software (GPU can't)" (until v0.7.2: "Hardware
  (unavailable)", which read like a fault, D69) when mpv found no
  hardware decoder for the video; `hwdec-current` is observed so the row
  follows the switch.
- **Suggestion:** with hardware decoding, at least 15 frames dropped
  within 10 s show "Dropping frames? Try Menu → Video → Decoding:
  Software" for 6 s, once per file (`sustained_drops()`; never after the
  user changed *Decoding*). `frame-drop-count` is observed rather than
  polled, so Lua runs only when a frame is dropped. The 5 s after a start
  or seek are ignored (they drop a few frames by themselves, as does the
  refresh-rate switch), and so is faster playback (*Speed* above 1×
  drops frames on purpose); counting restarts at normal speed. It suggests
  software for any codec: whether it helps depends on the video, and the
  user can switch back.
- **Also fixed:** *Playback info* labelled mpv's `frame-drop-count`
  "decoder" drops; it counts frames dropped by the video output for any
  reason. The row now shows that count, decoder drops only when there are
  any, and late / mistimed frames only in `display-resample` mode (the
  only mode that counts them).
- **Note for tests:** `--vo=null` with `--hwdec=vaapi` silently decodes
  in software (mpv can't open VA-API without a video output), so a
  `--vo=null` benchmark doesn't measure the hardware decoder.

## D63. B closes toasts and the skip prompt before stopping (v0.6.0 work)

- **Problem:** B during playback stopped the video while a toast was on
  screen (e.g. the *Decoding* suggestion, "Resumed at …"), and with the
  *Skip intro* / *Skip credits* prompt showing. The owner expected B to
  close what is shown first, as it does for the controls (D42).
- **Order:** a toast, then the controls, the info panel, mpv's stats,
  then the skip prompt; only with nothing on screen does B stop.
  `ctx.dismiss_toast()` (main.lua) clears the toast and its timer and
  says whether one was showing.
- **Skip prompt:** B hides it for the current marker; R2 still skips while
  inside it (the action is unchanged, only the prompt is gone). It comes
  back when the next marker starts or when playback re-enters this one.
- **Library:** unchanged. Toasts there don't block anything (B goes back
  a folder as before).

## D64. Folder listings in a subprocess; network folders never stat'ed (v0.7.0 work)

- **Problem:** the browser listed folders with `utils.readdir` and one
  `stat` per entry on mpv's main thread, and checked sources and
  *Recently played* files with `stat` too. On a local disk that is
  instant; on a network share that stopped answering (a NAS asleep, Wi-Fi
  gone, a hard NFS/CIFS mount) each call can wait for seconds or minutes,
  and the whole app froze. The first step of v0.7.0 (network shares,
  ROADMAP).
- **Listings:** `library.list_async` runs `find -L <dir> -mindepth 1
  -maxdepth 1 -printf '%y\t%T@\t%s\t%f\0'` as an mpv subprocess: one
  process gives type, mtime and size for every entry (what `list()`
  stat'ed), NUL-separated so any file name survives, `-L` so symlinks
  count as their targets like before. GNU findutils is in the Freedesktop
  runtime. The browser shows it like a server listing (`load_folder`):
  the old screen stays for 0.15 s (a local folder is listed in a few
  milliseconds, so no "Loading…" flash), then "Loading…", after 4 s a
  hint that the folder is slow to answer (B goes back at any time), and
  after 60 s it gives up with an error. Leaving the folder kills the
  subprocess; a process stuck in the kernel on a dead mount can't be
  killed, but it no longer holds anything of the app.
- **No stat on network paths:** `/proc/self/mountinfo` tells which
  filesystem a path is on. Configured folders and mount points on a
  network filesystem (the D60 list) or an `autofs` automount point (a
  systemd automount mounts the share on first access and waits for it)
  are listed as sources of kind `network` without checking them;
  *Recently played* files there are listed without a stat (if the share is
  gone, opening the file says so). Their own icon on the start screen (a
  folder on a network line, `icon_network`), tagged "Network" in
  *Recently played* and Video info.
- ***Recently played* playlists** (the rest of the folder, to play next)
  come from the same asynchronous listing; after 5 s the video plays
  alone.
- **Kept synchronous:** listings for delete (local only, refused on
  network filesystems before any stat), the download folder and the
  app's own data. So a `download_folder` on a network share or an
  automount point turns downloads off (`library.download_folder()` →
  nil, found in the v0.7.0 audit): downloads stat, rename and list files
  directly, and offline copies belong on the device anyway. The OpenSubtitles hash still reads the start and end of
  a file when it plays, where mpv reads the file anyway.
- **Cost:** one process start per folder opened (a few milliseconds on a
  Deck); no timers while idle (the three timers live only while a listing
  is pending).
- **Known limit:** opening a video on a share that dies at that moment
  waits in mpv's own file reading (the kernel call can't be interrupted):
  starting that video, and stopping it, may wait until the mount gives up (soft mounts time out; the SMB guide's CIFS mounts are
  soft by default).
- **Tested:** unit tests (parser, errors, slow-path detection, the same
  real folder listed directly and through `find`); headless gamescope with
  the owner's test share mounted through gvfs (listing, playback with a
  sidecar subtitle, "Network" tag in *Recently played*), a simulated share
  that never answers (hint after 4 s, B back, other folders keep
  working, no leftover process), auto-play from *Recently played*, delete
  keeping the cursor, and the Flatpak.

## D65. SMB shares: a mount guide, not code (v0.7.0 work)

- **What:** `docs/INSTALL.md` → *Network shares (SMB)*: SteamOS mounts the
  share with a systemd `.mount` + `.automount` pair in
  `/etc/systemd/system`, the app reads it as a folder (D64). No SMB code,
  credentials or listening socket in the app (ROADMAP v0.7.0).
- **No `mount.cifs`:** `cifs-utils` (which resolves host names and reads
  `credentials=` files) isn't reliably part of SteamOS, and installing it
  needs the read-only root disabled and is lost on updates. Without it,
  the kernel parses the options itself: the guide uses an **IP address**
  and `username=` / `password=` in the unit's `Options=` (the unit file is
  `chmod 600`). Trade-off, stated in the guide: programs running as the
  user can read mount options through `systemctl`, so a read-only account
  is recommended; a password with a comma can't be written there. Guest
  shares: `username=guest,password=`.
- **Automount:** mounts on first access and releases the share after 10
  idle minutes (`TimeoutIdleSec`), so a NAS can sleep and a NAS that was
  off at boot still works later. The mount is read-only (`ro`); the app
  never writes to network folders anyway (D60).
- **SteamOS updates:** since 3.6 an update discards files added to `/etc`
  except a keep-list (`/usr/lib/rauc/atomic-update-keep.conf` plus
  drop-ins in `/etc/atomic-update.conf.d/`, one path pattern per line,
  the drop-ins themselves kept). The default list keeps `.service` units
  and `.wants` links but not `.mount` / `.automount`, so the guide adds a
  drop-in listing both units.
- **Mount point `~/NAS/share`, override on `~/NAS`:** the override is
  the existing documented way to add a folder outside the sandbox. It
  must name the parent, not the automount point: bubblewrap sets the
  override's path up when the app starts, and on the automount point
  that mounts the share at every launch (seen in the test: launch alone
  mounted it), which wakes the NAS and, with the NAS off, would make the
  launch wait for the mount timeout. With the parent bound, the automount
  point comes along unmounted and the share mounts only when the app
  opens it (tested). Not inside `~/Videos` (opening the library's Videos
  folder would stat it and wake the NAS each time), not `/mnt`
  (read-only root on SteamOS), not `/run/media` (udisks' place for
  drives, and an unmounted automount point isn't listed there).
- **Old NAS units:** servers that only speak SMB 2.0 need `vers=2.0`
  (Linux's default negotiation starts at SMB 2.1).
- **NFS** isn't covered: SteamOS lacks `nfs-utils`.
- **Desktop file indexers** keep an automounted share busy: on the test
  desktop, GNOME's indexer read `~/NAS` often enough that the share was
  never released. The guide says to exclude the folder from Desktop
  Mode's file search (KDE's indexer).
- **Tested** on a desktop without `mount.cifs` (like SteamOS), against the
  owner's test NAS (SMB 2.0.2, guest share): the units as written (paths
  adapted), kernel mount through the automount, the Flatpak with the
  override (listing, network icon, playback with a sidecar subtitle), and
  with the share released: launching the app leaves it unmounted, opening
  it mounts it from inside the sandbox.
  Not yet on a Deck: the keep-list across a real SteamOS update.

## D66. DLNA servers: a third backend, nothing secret (v0.7.0 work)

- **What:** `dvp/dlna.lua`, behind `dvp/servers.lua` like Plex and
  Jellyfin. *Menu → Add a DLNA server…* searches (SSDP), lists what
  answered, and keeps the chosen server in `dlna.json` (name and
  description address). Browsing is ContentDirectory `Browse` over
  `dvp/http.lua` (a SOAP body: new `raw_body` option), playback is the
  video's HTTP URL in mpv. No sign-in, no token, no download_info (no
  downloads from DLNA in v0.7.0), no progress sync: DLNA has no standard
  one, so position, watched marks and *Recently played* live in
  resume.json under `dlna://<server id>/<object id>`, like local files.
- **Search only on request** (network code runs on user request, AGENTS):
  `dvp-discover --ssdp` sends `M-SEARCH` for `MediaServer:1` to
  239.255.255.250:1900, twice (UDP can be lost), on the default route and
  each multicast interface, and prints the sender's address with the
  answer.
- **Untrusted answers** (anyone on the LAN can answer, and a server can
  send anything):
  - an answer counts only if its LOCATION is http(s) on the address that
    sent it, a private IPv4; at most 16;
  - the description (256 KB cap) must be a MediaServer whose UDN matches
    the answer's USN; its ContentDirectory control URL must be on the
    description's host (`resolve_url` refuses other hosts and schemes);
  - Browse answers are capped at 8 MB, 200 entries per request and 5000
    per listing; a SOAP fault shows its description;
  - XML is read by a small pattern-based reader: no DTD processing, only
    the five predefined entities and numeric references (one pass, so
    `&amp;lt;` stays `&lt;`); a full XML parser isn't in the runtime's
    Lua, and DIDL-Lite answers are flat;
  - a video's `<res>` is used only if it is http(s) on the server's host
    and a video type; the original before a converted copy
    (`DLNA.ORG_CI=1`), then the largest; Video info runs ffprobe on it
    with `-protocol_whitelist http,https,tcp,tls`.
- **Order and names:** listings keep the server's order (merged across
  pages; the root isn't sortable, folders inside are); titles are often
  file names, so `clean_names` applies (without cutting an "extension").
- **Server gone or moved:** the control URL comes from the saved
  description; if that address stops answering, a search finds the
  server again by id and saves the new address. A server that accepts
  connections but doesn't answer (seen with the owner's NAS while it
  indexed) is a 20 s timeout with an error; B goes back at any time.
- **Known limits:** object ids are the server's and may change when it
  rebuilds its index (then a *Recently played* entry can't be opened:
  "no longer on the server"); on a machine with several networks (VM or
  container bridges) the first answer of a server wins, which may be an
  address only that machine reaches (not an issue on a Deck).
- **Tested:** unit tests (parsers, forged answers, other hosts, entities,
  CDATA, faults, paging order, keys); `tools/mock-dlna.py` (paging, ids
  with `/` and spaces, Range) in headless gamescope and through the
  Flatpak (discovery from the sandbox, browse, play with auto-play,
  *Recently played* reopened through BrowseMetadata, Video info's Stream
  row, a hanging server); the owner's NAS (found and described; its
  browse requests hang, the timeout path).

## D67. DLNA downloads (v0.7.1)

- **What:** *Download* on DLNA videos, through D60's queue unchanged
  (one at a time, curl to `.part` with resume, size check, retries, free
  space, stop / resume / cancel, also after closing the app). DLNA videos
  are plain HTTP without a token, the case Jellyfin downloads already
  cover.
- **`download_info`:** a BrowseMetadata request when the download starts,
  so the URL is the server's current one and passes the same checks as
  playback (http(s) on the server's host, a video type, the original
  before a converted copy). A SOAP fault or an object missing from the
  answer is final (`fatal`: "No such object"); no answer is retried. No
  headers (nothing secret) and no subtitles (DLNA has no standard for
  them; OpenSubtitles files downloaded while streaming come along, as for
  the other servers).
- **Names:** the cleaned title (`name` in the item is now the cleaned
  label; it is also the subtitle search's title), with the extension of
  the URL's file name, or from the MIME type of `protocolInfo` when the
  URL has none (`download_file`), else the queue's default (`mkv`). DLNA
  has no season/episode metadata, so videos are saved by title at the
  top of the download folder.
- **Not in v0.7.1:** "download all" for a DLNA folder; copies from
  network shares (a different transport: ROADMAP).
- **Tested** against `tools/mock-dlna.py` (new `--rate` option): a 214 MB
  file interrupted by closing the app, resumed after a restart with a
  Range request, byte-identical; the server stopped mid-download, then
  back without the video: retried, then failed with "No such object";
  the Flatpak (download identical); the downloaded copy in the library.


## D68. Ninth audit (ISSUES.md Part IX, after v0.7.1)

Reviewed on 2026-10-30; each finding has a status line in `ISSUES.md`.

- **Fixed:**
  - *Show in the library* (Downloads menu) builds the folder stack from
    the source down, so the breadcrumb is complete and B goes up level
    by level.
  - Cancelling a download, or one refused for lack of space, removes the
    empty folders made for it (`library.prune_folders`, shared with
    `delete_video`).
  - Deleting re-reads the sources first (the download folder may have
    become one meanwhile) and afterwards, and the browser leaves a
    folder that is gone or no longer inside a source. A download that
    ends while a menu is open reloads the library once the menu closes
    (`Browser:menu_closed`).
  - DLNA: elements written as one tag (`<res .../>`) are dropped before
    matching; `uuid:` in any case; a MediaServer embedded in another
    device (a router, a NAS) is read from its own part of the
    description; `connect` stops if the server was removed meanwhile.
  - Subtitle search for DLNA videos parses the title like a file name
    (`OpenSubtitles.parse_name`): DLNA has no year/season/episode fields.
  - Mounts: of two mounts on one point the later wins (the share over its
    systemd automount point), and deleting is refused on any slow path,
    so a share automounted inside a library folder is protected.
    `fuse.kio-fuse` counts as a network filesystem.
  - Video info on DLNA: ffprobe gets `-rw_timeout` (15 s).
  - Metainfo feature list brought up to date.
- **Not bugs** (the finding quotes code that isn't in the repository):
  `Downloads.outcome` already requires curl status 0 for 200/206 (tests
  added for a cut-off transfer and a full disk); `Dlna:fetch_range`
  exists; the decoder choice is stored by `save_progress` from mpv's
  current `hwdec`, after the entry is created.
- **Declined:** aborting ffprobe when Video info is closed. The late
  answer is ignored, the probe ends by itself (now with a timeout for
  DLNA), and a read stuck on a local share can't be killed anyway.
- **Tested:** 651 unit checks; in headless gamescope, *Show in the
  library* for a downloaded episode then B ×3, and deleting it from its
  season folder (season and show folders removed, view moved up);
  ffprobe's timeout against a server that never answers, and a normal
  probe with the option.

## D69. Old SD video: deinterlacing, looks, grain and clean-up (v0.8.0)

- **Request:** old SD series (made for CRT televisions, low resolution)
  look poor on the Deck; could filters give them "more personality",
  cheaply?
- **Deinterlacing first:** mpv's default is `deinterlace=no` and the app
  didn't change it, so interlaced video (480i/576i from TV and DVDs)
  showed combing on motion. Now `deinterlace=auto` in `mpv.conf`: only
  frames marked interlaced, at a frame per field (29.97i → 59.94), as
  smooth as on a CRT. With VA-API, mpv uses the GPU's deinterlacer
  (`vavpp`); where that's missing (the NVIDIA VA-API driver of the
  development PC) it copies frames back and uses `bwdif` on the CPU,
  checked with no dropped frames at SD. MPEG-2 is software-decoded by
  `auto-safe` anyway. Limit: *auto* follows the marks, so a badly marked
  rip isn't caught; telecined film (3:2 pulldown) is deinterlaced, not
  inverse-telecined.
- **Refresh rate:** matching used the container's rate (29.97). The
  deinterlacer starts about 30 ms after `file-loaded` and doubles the
  rate; with `refresh_prefer = high` 29.97 meant 90 Hz, which judders at
  59.94. `display.video_fps()` doubles the rate while `deinterlace-active`,
  and an observer calls `rematch()`, which switches again only when the
  doubled rate calls for another refresh rate (with the default `low`,
  29.97 already gives 60 Hz: no second switch).
- **Looks:** *Look* in the Video menu (Off / CRT), our own GLSL shader
  run by libplacebo (the first test build also had *Sharp* and *Film*,
  see "Test build" below). All hook `SCALED`: probed with test
  shaders, it is the video area only (not the black bars), at screen
  size, in linear light; subtitles and the OSD are drawn after it.
  - *CRT*: Gaussian scanlines, wider for brighter colours (the idea of
    Timothy Lottes' public-domain CRT shader, new code), an aperture
    grille (lighter on small screens) and a faint glow. 800 screen lines
    can't show 480 or 576 lines evenly (uneven lines shimmer), so each
    scanline covers a whole number of pixels, the nearest to the video's
    line count (2 on a Deck, 4-5 at 4K), with its centre on a pixel row.
    The video's visible lines come from the app (`dvp_src_h`, from
    `video-params/h` or the *Crop black bars* crop). Each beam is
    divided by its own average over a line (in closed form, D70), so the
    lines move light around without dimming the picture (only clipped
    bright beams lose some, which the glow gives back): average
    brightness measured within 3 % of the original at 1280×800 and 4K.
    The output is clipped to SDR white, as an SDR screen does.
  - Not offered: AI upscalers (heavier; Anime4K is for animation),
    curvature (subtitles and the interface wouldn't follow it).
- **Only SDR videos:** the shaders work on SDR light levels; the row says
  "SDR videos only" for HDR ones.
- **File-local:** set as `file-local-options` on top of the options at
  the start of the file (the user's own shaders stay, ours run after),
  so mpv restores everything at the next file.
- **Remembered** in `looks.json`: per folder for local files and DLNA
  folders, per show for Plex / Jellyfin episodes, per video for other
  server videos. A series keeps its look; nothing is stored for "Off".
- **Cost:** measured with `vo-passes` on the development PC's GPU at
  1280×800: CRT 32 µs per frame plus one ~13 µs output pass, against
  about 90 µs for the video's usual passes. Expect several times that
  on a Deck, still a small part of a frame; power on a Deck to be read
  by the owner.
- **Test build** first, as with the HDR choices (D51/D52): the first
  had *CRT*, *Sharp* (debanding, `ewa_lanczossharp`, CAS-like
  sharpening) and *Film* (grain, S-curve, warm glow, vignette). The
  owner liked only CRT, and found it too subtle on a Deck. Measured
  there (darkest row ÷ brightest row of a scanline, by brightness):
  0.76 / 0.91 / 0.93: the 2-pixel gap filled up with wide beams, and
  a fixed 1.15 gain made the picture 15 % brighter instead. Now
  narrower beams (sigma 0.20–0.34 of a line with 2 pixels per line,
  0.24–0.42 above, was 0.28–0.50), the per-beam normalization above and
  a darker mask (0.80 / 0.70, was 0.86 / 0.72): 0.41 / 0.61 / 0.65 on a
  Deck, 0.63 / 0.80 / 0.84 at 4K. Sharp and Film were removed; saved
  choices of them are dropped when `looks.json` is read.
- **Grain and Clean-up** (third test build), asked for after the owner
  kept only CRT. Both sit next to *Look* in the Video menu, combine with
  it and with each other, and are remembered with it (`looks.json`
  version 2: `{look, grain, cleanup}` per key; version 1 look names are
  read as such).
  - *Grain* (Light / Medium / Strong; `dvp_grain` 0.025 / 0.045 / 0.075):
    `dvp-grain.glsl` on `SCALED`, before the CRT shader (the CRT draws
    its lines over a grainy picture). Colourless value noise, new every
    frame, strongest in the mid-tones, in gamma 2.2; one pixel per
    grain up to 800 screen lines (a Deck, whatever the video's aspect
    ratio), larger soft-edged grains above (about three pixels at 4K),
    with the amplitude compensated so Medium measures 7.5 levels RMS on
    mid-grey at 1280×800 (16:9 and 4:3 alike, D70) and 7.6 at 4K. About
    10 µs per frame at 1280×800 on the development PC.
  - *Clean-up* (Light / Strong): libplacebo debanding (1 or 2 passes, on
    the video's own resolution, ~5 µs) plus FFmpeg filters in a `vf`
    entry labelled `dvp-cleanup`, after the user's own filters and after
    mpv's deinterlacer (a pre-filter). Before it, mpv's `format` filter
    (`yuv420p`, labelled `dvp-cleanup-format`) makes `autoconvert` copy
    hardware-decoded frames to memory: without it the lavfi graph
    refused VA-API frames and mpv dropped the filter (D70). Deblocking: mpv gives filters no
    quantizer tables, so `fspp` (FFmpeg's fast simple post-processing)
    does nothing by default and runs at a fixed `qp`: 4 (Light) removes
    most blocks of a 350 kb/s XviD test clip without visibly softening a
    900 kb/s one; 8 (Strong) removes nearly all, a little softer; 12
    smeared edges. FFmpeg's `deblock` filter was compared and barely
    touched the blocks. Strong adds `hqdn3d` at half its default strength
    (temporal denoising for VHS and TV noise).
  - **Clean-up is SD only** (up to 1024×576; the row says "SD videos
    only" otherwise): `fspp` runs on one CPU core. Measured with
    `--untimed` on the development PC (decode + filters, share of one
    core at real time): 640×480 30p XviD 2.5 % → 12–13 %, 576i50 DVD
    deinterlaced to 50p 7.6 % → 30–33 %. Cost grows with pixels per
    second: 1080p would need more than a Deck core. The Deck's cores are
    slower than the PC's, so expect about twice these figures there;
    power to be read by the owner.
  - Everything on (CRT, Medium grain, Strong clean-up) at 1280×800:
    148 µs of GPU per frame (vs ~120 with CRT alone), no dropped frames.
    Changing Clean-up restarts the filters (a dropped frame or a few);
    options are set only when their value changes, so changing Grain or
    Look doesn't.
  - Not done: GPU deblocking (would need a shader of our own; `fspp` is
    the proven one), a better upscaler for the TV (to be tested
    separately: licences and cost).
- **Decoding row:** the owner's old series are MPEG-4 Part 2 (XviD) in
  AVI, which mpv doesn't hardware-decode by default (its `hwdec-codecs`
  list leaves out MPEG-4 Part 2 and MPEG-2), so the Video menu showed "Hardware (unavailable)",
  which read like a fault. It now says "Software (GPU can't)", and the
  info panel's Decoder row "Software (not supported by the GPU)".
  Software decoding of SD MPEG-4 is cheap. Not a change in v0.8.0: the
  same videos were software-decoded before.

## D70. Tenth audit (ISSUES.md Part X, before v0.8.0)

Reviewed on 2026-11-03; each finding has a status line in `ISSUES.md`.

- **Fixed:**
  - Clean-up did nothing on hardware-decoded SD video (H.264, HEVC,
    VP9, AV1 with VA-API; also interlaced video deinterlaced by `vavpp`,
    as on a Deck): the lavfi graph can't take VA-API frames, mpv logged
    "Disabling filter dvp-cleanup because it has failed", and the menu
    still said it was on. The test builds were checked with software
    frames only (XviD, MPEG-2, and bwdif output on the development PC).
    Now mpv's `format` filter (`yuv420p`) goes first, so `autoconvert`
    copies the frames to memory; with software-decoded SD video it does
    nothing. Clean-up off removes both entries.
  - Grain: `gl_FragCoord` is at pixel centres, so with one-pixel cells
    the noise read the same fraction (0.5) everywhere: an average of
    four neighbours, half as strong and 2×2-blurred. On a Deck that hit
    16:9 video (scaled to 720 lines, under the old 720-line threshold);
    4:3 video (800 lines) got interpolated cells of 1.11 pixels with a
    faint 9-pixel column pattern. Now one pixel per grain up to 800
    lines, interpolated above; measured on mid-grey at 1280×800, Medium
    is 7.5 levels RMS for 16:9 and 4:3 (was 3.4 and 7.6) and 7.6 at 4K
    (was 7.6): the strength tuned on 4:3 is kept.
  - CRT: the beam average is computed in closed form (1 `exp` with 2
    rows per line, none above, instead of a loop of up to 16 rows × 3
    beams); within 0.05 % of the loop, and screenshots match the
    previous build to 1 level at 1280×800 and 3 at 4K. The row is
    snapped to the pixel's centre (an interpolated value could pick
    either neighbour line on a line's centre row). The output is
    clipped to `[0, 1]`, as an SDR screen would, so values above SDR
    white don't reach an HDR output (*SDR to HDR*).
  - Looks: our shaders and filters are left out of the options read at
    the start of a file (only the user's own are kept); nothing is
    applied between files; `start()` reads `video-params` in case the
    video is already known.
  - Screen updates: a Video menu choice made while paused redraws the
    info panel (the 0.5 s tick only runs during playback); the decoder
    switching redraws the HW badge and the Decoder row; the Video
    menu's rows and the info panel are refreshed when the video turns
    out SDR/HDR or SD/HD (`looks.on_change`), and when deinterlacing
    starts. The main menu's Video row reads its value when drawn (it
    could not show a stale value in practice: B on the Video menu
    closes all menus, and the main menu is rebuilt when opened).
  - Refresh matching: `rematch()` also runs when the container's rate
    gave no refresh rate, if matching is on.
- **Declined:**
  - Reading the options before any look once at startup instead of at
    each file: mpv has already restored the file-local values when the
    next file loads, so reading them then also keeps options the user
    changed during the session.
  - Matching again when deinterlacing stops: the doubled rate is still
    a multiple of the frame rate (50 Hz for 25 fps), and on material
    that mixes interlaced and progressive parts each change would blank
    the screen for a refresh switch.
  - The "exact two-beam" CRT average: the current one counts a third
    beam's faint tail, less than 1 % brighter, and is the look the owner
    approved.
- **Tested:** 698 unit checks. In headless gamescope: Clean-up on SD
  H.264 with VA-API (`HW-downloading from vaapi`, no failure, 0 dropped
  frames), interlaced H.264 (VA-API, deinterlaced to 59.94), XviD
  (software, unchanged), an HD file afterwards (user's filters back,
  hardware decoding zero-copy); the info panel updating while paused.

## D71. HDR10+ phone videos: the Display mapping ignores scene peaks

- **Report:** an HDR video filmed with a Samsung Galaxy S24 Ultra
  pulsed in brightness on a Deck OLED with *HDR mapping: Display*;
  *Display, per scene* was stable but dropped many frames.
- **Cause:** the file (HEVC Main 10, PQ, 60 fps variable rate) has
  HDR10+ metadata on every frame. Its static metadata says 1000 nits
  (mastering and MaxCLL), and the picture indeed clips at PQ 0.752
  (1000 nits); the HDR10+ scene peaks say 850–6700 nits and jump by
  15–30 % every few frames (185 jumps in 36 s), while the decoded
  picture changes by about 0.1 % from frame to frame. With the default
  `target-colorspace-hint-mode=target`, mpv's target is the static
  1000 nits, but libplacebo tone-maps from the per-frame HDR10+ peak
  (`tone_map_metadata=any`), so every frame was compressed from a
  bogus 2000–3500-nit peak down to 1000: about 11 % darker than the
  source (PQ) and varying with each jump. Measured on gamescope's HDR
  screenshots (AVIF, PQ) frame by frame in headless gamescope, against
  runs where mpv doesn't tone-map.
- **Fix:** for the Display mapping of an HDR video on an HDR screen (or
  one not known yet), `libplacebo-opts` gets `tone_map_metadata=hdr10`:
  mpv maps by the whole-film metadata, which for this file means not at
  all. Output measured identical, frame by frame, to *Display, per
  scene* (and to the source). For a file whose scene peaks stay within
  its static metadata (the usual case) mpv didn't tone-map in this mode
  anyway, so nothing changes. A user's own `tone_map_metadata` in
  `libplacebo-opts` is kept; the value is restored for the next file.
- **Not changed:** *App* mapping, SDR screens (Deck LCD, HDR off) and
  *Display, per scene* keep libplacebo's default (per-scene metadata
  when present): there mpv does tone-map on purpose, and real HDR10+
  films benefit from it. Phone videos may still pulse there.
- **Per scene and dropped frames:** that mode passes the file's
  per-frame metadata on to gamescope, which gets new values every few
  frames with this file. On the owner's Deck OLED it still drops
  frames with the fix (as expected: the fix doesn't touch that mode);
  headless gamescope on the development PC (no real HDR panel) drops
  none, so the exact cause is not confirmed. Display now gives the
  same picture without per-frame metadata.
- **Tested:** 707 unit checks; in headless gamescope (HDR, Deck OLED
  profile) the app sets the option for this file and clears it for the
  next SDR file; output identical to the stable run on 24 consecutive
  frames around metadata jumps; no dropped frames. On the owner's Deck
  OLED (test build): no flicker and smooth playback with Display.

## D72. Subtitle settings remembered per movie or season (v0.8.2)

- **Request (owner):** movies and episodes, maybe seasons, should remember
  their subtitle settings. Before, `resume.json` kept a track id for local
  files only (meaningless in another episode), and size, position and
  brightness lasted for the session.
- **Scope:** track, size, brightness and position per movie, or per season
  for episodes, because a viewer usually wants one choice for a whole
  season and the next episode is where it pays off. The delay stays per
  video: it depends on the video and subtitle file, so carrying it to the
  next episode would often be wrong.
- **What is an episode:** Plex and Jellyfin say so (`kind`, show, season
  number). Files and DLNA titles: `S01E02` / `1x02` in the name
  (`OpenSubtitles.parse_name`), with the season number in the key so a show
  kept in one folder stays apart by season; files in a folder named like a
  season count too. Anything else is a movie, kept per video: a shared
  choice for a folder of unrelated films would be wrong, whereas a missed
  season (`Show - 05.mkv` outside a season folder) only asks for one more
  choice per episode.
- **Tracks by description, not id:** ids differ between episodes. A choice
  is kept as language, title, forced, hearing-impaired, external and codec.
  Language (`es` = `spa`; a variant such as `es-419` also counts, ranked
  lower) and the forced flag must agree, so a viewer who asked for full
  subtitles doesn't get a forced-only track; the rest ranks the candidates.
  No match: mpv's usual selection for that episode, not a guess. *Off* is a
  choice too and overrides `[playback] subtitles`, as a choice in the menu
  should; it also applies regardless of `[playback] resume`, like looks
  (D69), since it isn't about the position.
- **Only menu choices are stored,** never mpv's automatic selection, which
  would otherwise freeze today's guess over a later config change. The
  track id in `resume.json` stays for files with no remembered choice (it
  is all that older data has); a remembered choice wins over it.
- **Selection in `on_preloaded`:** the track list is known there, including
  external and server subtitles, and mpv hasn't selected or decoded yet, so
  there is no flash of the wrong subtitle and no second track switch.
- **The session carry-over stays:** a size chosen on one video still applies
  to later videos without a remembered value until the app closes (as D58
  had it), and a value restored from memory doesn't leak to the next video.
  Otherwise someone watching several films would set the size every time.
  So every file sets size, position and brightness at load: remembered,
  else this session's choice, else `mpv.conf`.
- **Own file, no new UI:** `subtitle-settings.json`, 1000 entries at most,
  written on each change like `looks.json` (a few presses, not a timer).
  `remember_settings` turns it off (D73). Deleting a local video forgets its
  entry; its season's stays.
- **Tested** in headless gamescope through the real menus with clips whose
  tracks differ per episode (a forced Spanish track before the full one, an
  episode without Spanish): next episode, replay, restart, per-movie
  separation, *Off*. Also mock DLNA episodes, mock OpenSubtitles downloads
  (chosen again after a restart) and episodes on the owner's Jellyfin test
  server, read-only. The local flow also in the Flatpak build. Plex shares
  Jellyfin's item fields but was not run here. The owner tried the test build
  before release.

## D73. Picture and HDR choices remembered; `remember_settings` (v0.8.2)

- **Request (owner):** video options should be remembered like subtitles,
  with a config setting to turn such memory off. Before: *Look*, *Grain*,
  *Clean-up* per folder or show (D69) and *Decoding* per video (D62) were
  remembered; *Picture* was per file (D42) and the HDR choices lasted for the
  session (D52, which this changes).
- **Picture and HDR per movie or season,** with the keys of D72 and the same
  precedence for HDR: remembered, else this session's choice, else
  `config.ini`. So a choice still carries on to other videos until the app
  closes, as D52 had it, and config.ini stays what the app never writes.
  *Picture* has no session value (it never had): remembered, else `mpv.conf`.
- **Crop black bars stores the rectangle, not the mode.** Detecting needs a
  bright frame (D42), and a video's start is often dark, so detecting again
  at each start would fail or find too little. The rectangle is kept with
  the video's size (`demux-w`/`demux-h`, known before decoding) and applied
  to videos of that size, so the rest of a season follows without a press.
  Another size means another master: Fit. Accepted risk: an episode of the
  same size with different bars gets the first one's crop and can lose some
  picture; the row shows *Crop black bars*, and changing it updates the
  season. "No bars found" shows as Fit and stores nothing.
- **Not changed:** Looks keep their wider scope (D69): an old show or a
  folder of old tapes wants one look, and existing `looks.json` choices keep
  working. Decoding stays per video, since it depends on the file's codec
  and bitrate. *Match refresh rate* isn't remembered: it depends on the
  screen, not the video. An HDR choice is not per screen either: *App* or
  *SDR to HDR* chosen on a TV also applies on the Deck's own OLED panel,
  though not on an SDR screen, where D52's check drops them.
- **`[playback] remember_settings`** (default yes) covers all such memory:
  subtitles, Picture, HDR, Looks and Decoding. No data folder makes the stores
  session-only (`dvp/memory.lua`), so "no" is one condition in `main.lua`,
  plus Decoding and the old per-file track ids in `resume.json`, whose restore
  now needs both `resume` and this setting. Saved files aren't read, written
  or deleted, so turning it on again brings them back. Positions and watched
  marks stay under `resume`; they are progress, not choices.
- **Shared store:** `dvp/memory.lua`, taken out of `dvp/submemory.lua` so
  video choices don't copy it. Separate files for subtitles and video (they
  have separate normalizers). Everything was unreleased when this was done.
- **Tested** in headless gamescope with an HDR output and the Deck OLED
  profile, through the real menus: crop across episodes of equal and different
  size, Fill per movie, SDR to HDR per season, HDR off for one video without
  leaking to the next, a restart, and `REMEMBER=no` (saved values unused,
  saved files byte-identical, no `looks.json` written, values back on the next
  run with memory on). Fill across episodes on mock DLNA too. The same local
  runs gave the same results in the Flatpak build. Picture and HDR were not run
  here on Plex or Jellyfin (same keys as subtitles, which ran on Jellyfin). The
  owner tried the test build before release.

## D74. Freedesktop 26.08 runtime, as a release of its own (v0.8.3)

- **Decision:** move from 25.08 to 26.08, including the gamescope layer branch
  (3.16.31 to 3.17.0) and the CI image, and change nothing else: LuaJIT, FFmpeg,
  libplacebo, mpv and the other modules stay on their pinned versions, though
  Flathub's `io.mpv.Mpv` has moved on. They all built unchanged.
- **Why now:** Flathub requires the latest runtime for a new submission, and
  the app should have time in use on it first. A release of its own keeps any
  regression on a Deck easy to trace.
- **Existing users:** the installer takes the new layer branch from
  `RUNTIME_BRANCH`. The old runtime and layer aren't removed, as other apps may
  use them.
- **Tested** on an isolated Flatpak install, after upgrading from 0.8.2 with the
  installer: HDR passthrough and the Display mapping's `tone_map_metadata`, CRT,
  Grain, Clean-up, deinterlacing, headphone surround, refresh requests (both
  Xwayland layouts), mock OpenSubtitles, Video info, https from the sandbox, and
  the remembered settings of D72 and D73, in headless gamescope on an NVIDIA PC.
- **Crash found while testing, not caused by this:** with another program
  holding nearly all the GPU's memory, mpv crashed in 4 of 20 plays on 26.08 and
  4 of 20 on 25.08, alternating under the same load. The log shows
  `VK_ERROR_OUT_OF_DEVICE_MEMORY` from libplacebo before the crash. Not changed.
- **Before release** the owner tried the test build and found no problems.

## D75. TV speakers: a stereo mix of 5.1/7.1 with clearer dialogue

- **Decision:** *TV speakers* in the audio menu (`tv_speakers` in
  `config.ini`, off by default): 5.1/7.1 audio is mixed to stereo by the app
  with an FFmpeg `pan` filter, centre channel (dialogue) at full level into
  each side, fronts at −3 dB, surrounds at −6 dB, LFE at −9 dB, then a
  limiter at −1 dBFS (`dvp/tvmix.lua`).
- **Why not virtual surround, as on headphones:** with speakers both ears
  hear both speakers, which undoes an HRTF. Getting it back needs crosstalk
  cancellation, which depends on where the viewer sits and on the speaker
  spacing (narrow on a TV), and fights the TV's own processing. The common
  problem on TV speakers is quieter dialogue than effects, which a mix can fix
  reliably.
- **Levels**, against the usual downmix (fronts 0 dB, centre and surrounds
  −3 dB, LFE −6 dB: PipeWire's defaults and ITU-R BS.775), measured with
  pink noise in a 5.1(side) file, through mpv with the app's own filter
  string (EBU R128 integrated loudness): dialogue alone +3.0 dB, fronts alone
  −3.0 dB, surrounds alone −3.0 dB, LFE alone −3.0 dB, all channels at once
  −0.6 dB. So voices stand 6 dB clearer of the rest and switching it on
  doesn't change the loudness of a busy scene. Peaks are lower than in the
  usual downmix (coefficients sum to 2.56 per side instead of 2.91); the
  limiter catches what is left, as after headphone surround.
- **`pan`, not `aresample`'s `clev`/`slev`:** swresample also handles any
  layout, but scales the LFE level differently and can renormalise the
  matrix; `pan` states every coefficient. It takes channel names in any
  order, so the module only needs the layout's speaker names (mpv's standard
  layout table, or the `fl-fr-…` form).
- **Only audio with a centre channel** (5.0 and up): without one there is no
  dialogue channel to lift, so quad and 2.1 stay with the usual downmix.
  Stereo and mono are never touched. Unknown speakers (`na`) leave the
  filter out.
- **The user switches it on**, as with headphone surround (D27): mpv sends
  5.1 to PipeWire as 5.1 (`audio-out-params` shows 5.1 even on a stereo
  sink) and PipeWire downmixes, so the app can't see the output's channels
  from mpv. With a receiver or a surround soundbar it should stay off.
- **Exclusive with headphone surround:** both turn 5.1 into stereo, so
  switching one on switches the other off (toast says so); if
  `config.ini` has both, headphone surround wins with a log warning. Night
  mode stays independent: it compresses the source channels first (`af
  pre`), then this mix.
- **Automatic choice (headphones or not): later.** `pactl -f json` works in
  the sandbox (runtime tool, PulseAudio socket) and reports the default
  sink's channels, active port type and form factor, but what a Deck reports
  for its jack, Bluetooth and HDMI must be logged on a Deck first, and
  noticing a change mid-film needs an event source (mpv's `audio-device-list`
  doesn't change when only the port does) rather than polling, which the
  battery rule forbids.
- **Tested** in headless gamescope (system mpv 0.41, dev mode): filter in
  `af` with 5.1(side) and an unlabelled 6-channel AAC track (5.1),
  `audio-out-params` stereo, info panel `· TV speakers`; stereo and mono
  tracks unfiltered; switching tracks adds and removes it; switching with
  headphone surround and night mode; both on in `config.ini`. 1280×800 and
  3840×2160 menus. The owner tried the test build before release. The
  same checks passed in
  the Flatpak build (isolated install, 26.08). There, mpv crashed while
  quitting in runs where a menu had been opened, with or without this mix;
  v0.8.2 and v0.8.3 did the same. Fixed in D77.

## D76. DLNA videos on another home-network address

- **Problem (user report, v0.8.2, minidlna 1.3.3):** folders of a found
  server listed, but every folder said *No videos here*; the same server
  worked in Kodi.
- **Cause found:** D66 used a video only if its URL was on the very host the
  server was found at. minidlna 1.3.3 writes video URLs with one of its own
  interface addresses, chosen by the request's `Host` header (prefix match)
  or else by the client's subnet (`upnphttp.c`, `minissdp.c`). Reached at an
  address it doesn't list, it answers with another, and the app dropped every
  video without a word. Reproduced here with a real minidlna 1.3.3 (Ubuntu
  package) on loopback, reached as `127.0.0.2`: URLs come back on
  `127.0.0.1`. Servers with several addresses (wired and Wi-Fi, a NAS's or
  router's bridges) are the likely real-world case. Not confirmed on the
  reporter's network.
- **Decision:** a video URL on any private IPv4 address is accepted
  (`lan_host`); the server's own host is still preferred when it offers both.
  Internet addresses and names stay refused, so a server (or anyone
  answering on the LAN) still can't send playback outside the home network.
  This widens D66 a little: a LAN device could point the app at another LAN
  host's URL, which it could already do by naming its own.
- **Visible instead of silent:** `pick_res` returns why nothing fitted
  (no address, not HTTP, not a video type, address outside the home
  network); the log has a `dlna: skipped` line per video (with each `res` at
  verbose level, and a line per Browse page with counts), and a folder whose
  only videos were skipped says *No playable videos here* with the count and
  the first reason.
- **Tested:** unit tests (another LAN host used when it's the only one,
  own host preferred, internet address and name refused, each reason); the
  app against minidlna 1.3.3 on `127.0.0.1` (all formats listed and played,
  covers, subtitles, thumbnails) and on `127.0.0.2` (message and log lines,
  loopback being outside the home network).

## D77. Flatpak fonts: no font caches from the host

- **Problem:** in the Flatpak, mpv often crashed while quitting (exit status
  139, once `munmap_chunk(): invalid pointer`) after a menu had been open
  during playback. Found while testing v0.8.4; v0.8.2 (runtime 25.08) and
  v0.8.3 did the same, with or without any audio filter.
- **Cause, narrowed down:** gdb (SDK, `--devel`) shows the script thread
  `lua/deckplayer` in `ass_renderer_done` → `FcConfigDestroy` →
  `FcFontSetDestroy` → `FcPatternDestroy`, with every other thread idle: an
  OSD overlay's libass renderer freeing its fontconfig setup at exit (mpv
  gives each overlay its own renderer and fontconfig configuration). Not
  libass's version (0.17.4 built for the test crashed 6/6 like 0.17.5), not
  fontconfig's (2.16 in 25.08, 2.17 in 26.08), not the system mpv on the
  host (no crash). What only the Flatpak has: the runtime's
  `50-flatpak.conf` reads the host's font caches (`/run/host/fonts-cache`,
  `user-fonts-cache`) through `remap-dir`; the freed patterns are in those
  mapped files. With the same fonts and rules but caches built inside the
  sandbox: 0/14 crashes (6 + 8 runs, against 4/4 and 6/6 before).
- **Decision:** inside the Flatpak the launcher writes
  `$XDG_CACHE_HOME/deckvideoplayer/fonts.conf` at each start and sets
  `FONTCONFIG_FILE`: the runtime's `fonts.conf` folders and aliases, every
  `conf.d` file except `50-flatpak.conf`, and that file's folders and cache
  folders without the host's caches and `remap-dir`. Generated, not shipped,
  so a runtime that renames or adds rule files is followed. The fontconfig
  cache for the host's fonts is then built once in the app's cache folder:
  0.7 s for 3460 fonts (966 MB) on the development PC, 17 ms on later starts;
  a font change on the host rebuilds only that folder's cache.
  `DVP_HOST_FONT_CACHE=1` restores the runtime's setup (for comparisons).
- **Rejected:** `osd-font-provider=none` with Inter from `osd-fonts-dir`
  (also stopped the crash, and drawings needed `osd-font="Inter"`): titles
  in Hebrew, Arabic, Chinese, Japanese, Korean and emoji became empty
  boxes, as only Inter's scripts are left. Keeping overlays instead of
  removing them when hidden: still 6/6 crashes.
- **Tested** with the launcher in a copy of the 0.8.4 Flatpak: 0/8 crashes
  in the menu-then-quit sequence; library titles in nine scripts render as
  before (screenshots compared); subtitles with Latin and Japanese lines;
  the generated file and cache land in the app's own cache folder.

## D78. Eleventh audit (ISSUES.md Part XI, v0.8.4)

Gemini's review of the v0.8.4 changes (D75–D77). Each finding was checked
against the code; the Status lines in ISSUES.md give the outcome.

- **22.2 audio (XI 1.1, solved):** FFmpeg's `pan` reads channel names as
  letters only, so the TV mix's `LFE2` term made the whole graph a syntax
  error, and the failure turned *TV speakers* off for the rest of the
  session. The second LFE is left out (same bass as the first); a test runs
  every generated graph's names through the letters-only rule, and all 27
  graphs were run through FFmpeg. Both TV speakers and headphone surround
  now remember a layout FFmpeg refuses (`failed`) and play it with the usual
  downmix, staying on for other tracks. Only a refusal before the filter has
  ever worked, on a layout of at most 8 channels, still means the filter is
  missing from the build and hides the option, as before. A second way to
  fail, found while checking: FFmpeg 9's sofalizer refuses 22.2 only when
  configuring, after `af add` succeeded; mpv then disables the filter itself
  (`Disabling filter <label> because it has failed`, error level) while
  `af` still lists it as enabled, and the app kept reporting headphone
  surround. main.lua now subscribes to error-level messages (rare, so no
  cost) and passes that line to the module (`filter_failed()`), which
  remembers the layout and removes the filter. Checked in the Flatpak with a
  22.2 + 5.1 test file: 22.2 plays with the usual downmix, 5.1 rendered,
  22.2 not retried.
- **Info panel after a track switch while paused (XI 1.2, solved):**
  observers on `af` and `audio-out-params/channels` redraw it when open.
- **DLNA (XI 2.1–2.4):** `protocolInfo`/MIME matched case-insensitively;
  an empty URL says so, an unreadable one gets a fixed label instead of the
  server's text; IPv4 octets checked to 255; the folder message shows the
  most common reason (`main_reason`). IPv6 URLs declined until a report:
  discovery is IPv4 and every server seen lists IPv4 URLs.
- **Generated fonts.conf (XI 3.1, partly):** now in the runtime's order
  (`50-flatpak.conf`'s replacement where that file stands, the runtime's
  cache folders after `conf.d`), with `/usr/local/share/fonts` and
  `~/.fontconfig` restored, and replaced only when its content changes.
  Checked in the sandbox: no parse warnings, `Inter` resolves to the bundled
  file, CJK fallback still found, file untouched on a second start.
  Pre-indexing the two bundled font files at build time declined.
- **CHANGELOG date (XI 3.2):** set when tagging, as for every release.

## D79. CRT look: the same on every screen, with three strengths (v0.8.5)

- **Report (owner):** the CRT beams looked "small" on a 46" 4K TV and
  bigger on a 14" 1080p laptop.
- **Cause:** the shader draws each video line over a whole number of screen
  rows (2 on 800p and 1080p, 3 at 1440p, 5 at 4K) and had two beam-width
  sets: narrow with 2 rows, wide with more. Measured from the shader's own
  formulas, the darkest row between lines was 0.25 / 0.49 / 0.67 of the
  beam's peak (dark / mid / bright colours) with 2 rows, but 0.53 / 0.80 /
  0.94 at 4K: on the TV the beams nearly filled the gaps.
- **How it should look:** the same relative to the picture's own lines on
  any screen; a bigger screen is watched from further away, so line
  pitch in degrees of view is about the same on the TV and the laptop.
  How strong is partly taste: a home CRT showing 480i/576i had faint lines
  (each field's lines filled the other's gaps); clear black gaps are a
  240p console or studio-monitor look. So three strengths, chosen in the
  Look row (not a separate row that would come and go with the Look):
  *CRT, light lines*, *CRT* (the middle; remembered "crt" choices of
  v0.8.0–v0.8.4 become this) and *CRT, strong lines*. The shader gets
  `dvp_scanlines` (0 / 1 / 2) next to `dvp_src_h`. Widths after the
  owner's test below.
- **Strengths spread apart (owner's test of test2):** the first widths
  (sigma 0.30–0.46, 0.24–0.38, 0.20–0.34 of a line, dark to bright colours)
  looked much the same. They differed only in dark and mid tones: as seen
  (sRGB), the gap at mid-grey was 9 / 23 / 35 %, at 75 % grey 3 / 14 / 24 %,
  and in white 0 / 2 / 7 %, because bright beams widen until they meet and
  the glow fills what is left. Now 0.30–0.42, 0.23–0.31 and 0.18–0.25, with
  the glow's share 0.12 / 0.10 / 0.06: measured in headless gamescope
  (sRGB, grey bands 64 / 128 / 192 / 255), light 20 / 12 / 7 / 2 %, medium
  46 / 36 / 28 / 12 %, strong 71 / 59 / 50 / 29 % at 1280×800, within 2
  points at 4K. Medium is about the old strong, i.e. what the Deck showed
  in v0.8.0–v0.8.4. Strong keeps gaps in white, so bright beams clip and
  highlights lose some light: white averages 86 % of the original at
  1280×800 and 91 % at 4K (medium 94 / 96 %, light 99 / 98 %), mid-grey 92 /
  96 %; accepted for the strongest setting, as on a real set with sharp
  scanlines.
- **Same widths for every row count**, plus one placement fix: with an odd
  number of rows per line (3 at 1440p) no row fell on the gap between
  beams, so those lines stayed lighter; the line centre now sits between two
  rows when the count is odd, so one row always lands on the gap.
  Measured gap depth in headless gamescope (flat grey bands of an SD clip,
  linear light, dark / mid / light band), medium: 0.20 / 0.41 / 0.55 at
  1280×800 and 1080p, 0.26 / 0.49 / 0.62 at 1440p, 0.22 / 0.44 / 0.58 at
  4K (the released shader at 4K: 0.28 / 0.51 / 0.67, at 1280×800 0.07 /
  0.24 / 0.38, now *strong*'s exact numbers there).
- **Brightness kept:** the per-beam normalization had closed forms checked
  only for the old widths; for wider beams the Gaussian integral
  over-counted what the shader adds up (two beams), up to 3.8 % darker. Now
  the integral over -1..1 line (s·√(2π)·erf(1/(s√2)), erf by Abramowitz and
  Stegun 7.1.26, one exp), and with 2 rows 0.5 + q + q⁴/2; within 0.41 % of
  summing the rows for every row count and widths 0.19–0.46. After the
  twelfth audit (D80) the integral is a cubic in s instead (within 0.08 % of
  it, 0.42 % of the summed rows; with strong's narrowest beams, 0.18, 0.8 %
  with 3 rows per line and 0.2 % otherwise).
- **Mask:** the aperture grille's stripes are 1 pixel up to 1440p and 2 at
  4K (`floor(h / 1080 + 0.25)`), so a 4:3 picture is about 480 triads
  across on 1080p and on 4K, as on a CRT TV (1-pixel stripes at 4K were 960
  triads, too fine to see from a couch, and can beat against the TV's own
  subpixels).
- **Not added:** phosphor decay. TV phosphors faded within a millisecond, so
  trails are not what a TV showed; the sharp motion of an impulse display
  would need black-frame insertion at 120 Hz or more (the Deck OLED tops
  out at 90 Hz, mpv has none); a `lagfun` trail would run on the CPU at the
  video's frame rate.
- **Open, not changed:** in flat dark areas the CRT look reads brighter than
  the original (+7 % light to +15 % strong at 1280×800, +4 % in mid and light
  areas, the glow's share), the same in the v0.8.4 shader. Forcing
  `linear-upscaling` changed it a lot (+52 % dark), so the light level the
  SCALED hook sees isn't settled; D69's real-video measurement was within
  3 %.
- **Tested:** 859 unit checks (option values per strength, remembered names,
  description). The shader at 1280×800, 1080p, 1440p and 4K for each
  strength (gap depth and brightness above), a real SD clip at 1280×800 and
  4K, the Video menu at both sizes, and cycling the Look row live
  (light → medium → strong → off → light, saved).

## D80. Twelfth audit (ISSUES.md Part XII, the v0.8.5 CRT changes)

- **Mask on cropped widescreen video (XII 1.1, solved):** the SCALED hook
  gets the video's area, not the screen (libplacebo's `target_size` is the
  same area), so a 2.39:1 film at 4K (3840×1606) got 1-pixel stripes. The
  app now passes the window's height (`dvp_screen_h`, observed from
  `osd-dimensions`, re-applied only when it changes); `max(h, width ×
  9/16)` is the fallback when it's unknown.
- **Every aspect ratio and picture mode (owner's request):** the line count
  now comes from libplacebo's `input_size` (the source area shown), not the
  app's `dvp_src_h` (kept as a fallback): with *Fill* a 4:3 video on a 16:9
  screen shows 360 of its 480 lines, and scanlines were finer than the
  video's lines. Checked in headless gamescope, flat grey clips of 4:3,
  16:9, 5:4, 16:10, 2.39:1, 9:16 portrait and anamorphic 16:9 DVD (720×480)
  on 1280×800, 1080p, 4K, 1280×1024, 1600×1200, 1440p and 2560×1600, Fit
  and Fill, plus *Crop black bars* on a letterboxed 4:3 frame: scanline
  repeat = round(shown height ÷ shown lines) (min. 2) and mask repeat 6 px
  at 4K, 3 px below, in all 34 cases; gap depth 0.56 with 2 rows per line,
  0.62 with 3, 0.56–0.58 with 4–6 (test2's medium widths).
- **Stale shader options (XII 1.2, solved):** `option_values` drops our own
  `dvp_*` options from the options a file started with.
- **Cost (XII 2.1, partly):** not a regression (vo-passes at 4K: 88 µs per
  frame for the v0.8.5 shader, 101 µs for v0.8.4's). Still, 1/(2σ²) is
  computed once per beam, and the brightness integral for 3+ rows per line
  is a cubic in σ, ((−3.619387 σ + 2.689191) σ + 1.843326) σ + 0.054162,
  within 0.08 % of
  s·√(2π)·erf(1/(s√2)) over σ 0.19–0.47, 0.42 % of the summed rows
  overall: 81 µs, same gap depth and brightness to two decimals. A 2-pass
  version (XII 2.2) declined for now.
- **Comment (XII 1.3):** the shader's bound updated to 0.5 % (1 % since the strengths were spread apart, D79).

## D81. Publishing: the app's own Flatpak repository on GitHub Pages (v0.13.0)

- **Goal:** installs that update themselves (Discover in Desktop Mode,
  `flatpak update`), without work by hand for each release.
- **Chosen:** a signed OSTree repository built by CI on each tag and served
  from GitHub Pages, with a `.flatpakrepo` / `.flatpakref`; the installer
  adds it as a remote. Same manifest and build as the release bundle, no
  third-party review, nothing to do per release beyond the tag. Limits:
  a Pages site up to 1 GB and about 100 GB of traffic a month (soft), so
  the repository is pruned to a few versions and serves static deltas.
  Plan in ROADMAP (v0.13.0; first planned for v0.9.0, moved by the owner,
  then for v0.10.0, v0.11.0 and v0.12.0, which went to other features).
- **Not chosen, Flathub:** since May 2026 its rules turn away apps made
  mostly with AI, and its manifest, pull requests and replies must be
  written by a person, so this repository's manifest can't be reused and
  each update needs manual work. Too much to maintain (owner's call).
- **Not chosen, FlatPark:** it accepts AI-built apps and follows releases by
  itself, but it never builds apps: it wraps a release download (`.deb`,
  tarball, AppImage) as extra data, with its own manifest deciding the
  sandbox permissions. This app is built from source with its own mpv,
  FFmpeg and libplacebo, so it would need a second release file of the
  built tree and a package outside our control, for what tag-triggered CI
  already gives. A young project, too. Either could be added later as a
  second channel.
- **Kept:** the GitHub release with the `.flatpak` bundle and the
  installer archive, for offline installs.

## D82. Steam detection per user; test file handles (from DeckReader's audit)

DeckReader reuses `scripts/install-steamos.sh`'s Steam check and
`scripts/steam_shortcut.py`; its first audit (DeckReader's D22, items PKG-3
and PKG-4) applies here too, so the fixes are kept identical in both
projects:

- "Is Steam running?" (`pgrep -x steam`) matched any user's Steam: on a
  shared PC another user's session made the installer use
  `steamos-add-to-steam` or refuse to edit `shortcuts.vdf` for nothing. Both
  scripts now ask `pgrep -u <own uid>`.
- `tests/test_steam_shortcut.py` read the VDF with unclosed `open()` calls
  (ResourceWarning in `tests/run.sh`); now `with` blocks.

## D83. CI: the Flatpak job updates a copy of the image's runtimes

- **Problem:** the `flatpak` job failed now and then with "Failed to
  update org.freedesktop.Sdk: Invalid cross-device link", before anything
  was built (seen on 71f4fbb; DeckReader's v0.2.0 release needed three
  attempts). The container image
  (`ghcr.io/flathub-infra/flatpak-github-actions:freedesktop-26.08`) has
  the SDK installed system-wide in its read-only lower layer, and the
  image was 8 weeks old. flatpak-builder (`--install-deps-from=flathub`)
  updates the SDK first, and finishing an update renames the old
  deployment's folder, which overlayfs refuses for lower-layer folders on
  some hosts.
- **Reproduced** with the same image under Docker on the dev PC (overlay2
  on ext4): `flatpak --system update org.freedesktop.Sdk//26.08` fails
  with that error every time.
- **Fix:** a step before the build copies `/var/lib/flatpak` to
  `$RUNNER_TEMP` (the job's folder, a host directory, not the overlay;
  `cp -a` keeps the hard links, 3.2 GB in a few seconds) and sets
  `FLATPAK_SYSTEM_DIR` to it for the following steps. That variable is
  flatpak's documented override for the system installation; every flatpak
  command the action runs is a subprocess and inherits it. The runtimes
  stay pre-installed, so only the update is downloaded.
- **Verified:**
  - With the copy, the same update succeeds in the image.
  - A full action-style build of DeckReader in the image works.
- The same step is in DeckReader's workflow (its D30).

## D84. Online videos: lists of links, played and downloaded with yt-dlp (v0.9.0)

- **What:** a `.m3u` file in any library folder shows as a folder named
  after the file (`YouTube.m3u` → *YouTube*); each line is a link. Plain
  links pasted one per line already make a valid `.m3u`; an
  `#EXTINF:-1,Title` line above a link names it, other `#` lines are
  comments. Only `http(s)` links count; other lines are skipped and
  counted ("5 videos · 2 skipped" in the header; "No playable videos here
  / 2 lines skipped: not a web address." when nothing is left, as DLNA's
  unplayable videos, D76). The user's file is only read (a subprocess,
  `head -c` 1 MB: it may be on a network share, D64), at most 5000 links.
  Nothing appears until someone makes a list: opt-in by nature.
- **Why `.m3u` and not a fixed file name (the owner's first idea):** a
  plain list of links is already one; the file's name becomes the folder's,
  so several lists sit side by side; other tools write them; titles fit
  (`#EXTINF`).
- **Playback:** links to a video file or a streaming manifest (`.mp4`,
  `.mkv`, `.m3u8`, `.mpd`…, by extension) play as they are; not a wiki's
  page about a file (`/wiki/File:Film.webm` on Wikipedia and Wikimedia
  Commons, `Datei:`… in other languages), which only ends like one. Everything
  else goes through mpv's own yt-dlp hook (`ytdl_hook.lua`), which handles
  separate video and audio, subtitles and chapters. The hook is loaded
  (`ytdl=yes`) but confined to addresses the app marks `ytdl://`: its
  `include` is empty and its `exclude` matches every address, so a Plex,
  Jellyfin or DLNA stream (and its token) never reaches yt-dlp, not even
  through the hook's retry after a failed load (checked in its source:
  `on_load_hook` returns early for unmarked, excluded addresses in both
  hooks). The app sets `ytdl-format` and `ytdl-raw-options` in an
  `on_load` hook at priority 5, just before the yt-dlp hook (10) reads
  them, and reads the hook's `user-data/mpv/ytdl/json-subprocess-result`
  afterwards: the title for an untitled link, and the reason when it
  failed ("YouTube asks to sign in on this connection: add a cookies file
  (see the guide)", "This video is private"…, from yt-dlp's message;
  toast of 4 s).
- **Format** (`format_spec`): `bv+ba/bv*+ba/b` (video-only first since
  v0.9.1, D86) sorted by `-S
  lang,res:<height>,hdr:12,channels`: the original audio track first (the
  owner's choice: YouTube now adds AI-dubbed tracks, and only one track is
  fetched), then the resolution up to the height, HDR when the video has
  it, surround sound when it has it (owner: keep both whatever the
  device), then yt-dlp's own order. Height for streaming: the smallest of
  360/480/720/1080/1440/2160 at least as tall as the screen (1080p on the
  Deck's 800 lines: sharper downscaled than 720p upscaled), or
  `[online] stream_quality` since D88. On a Deck
  above 1080p (docked to a 4K TV), no AV1 when anything else exists (4K
  AV1 stutters on its decoder, D62). Subtitles in `subtitle_languages`
  (two-letter codes with any region or variant, `es($|-.*)`: `es-419`
  but not Estonian `est`, D85), YouTube's automatic captions when there
  are no others.
- **JavaScript runtime:** yt-dlp needs one for YouTube since late 2025.
  QuickJS-NG 0.18 (`qjs`, built from source, a few MB; yt-dlp supports it,
  fast enough from 0.12) rather than Deno (yt-dlp's recommendation, bigger
  than the whole app; it would restrict YouTube's code further, but that
  code already runs inside the Flatpak sandbox). yt-dlp: the official
  zipapp (Python sources with yt-dlp-ejs), on the runtime's Python 3.14.
  FFmpeg now also builds its `ffmpeg` program (libraries already there):
  yt-dlp joins downloaded video and audio with it (streams copied).
- **YouTube's bot check, found while building this:** from the owner's
  home connection YouTube answers every yt-dlp request with "Sign in to
  confirm you're not a bot", with every client yt-dlp can pose as (its
  title service, oEmbed, and its playlist pages still answer). Guides
  describe it as YouTube distrusting the address. So, the owner's choice:
  an optional **cookies file** (`[online] cookies_file`, default
  `cookies.txt` next to config.ini, used only if it exists), exported from
  a browser signed in to YouTube. yt-dlp gets a private copy (mode 600)
  made before each run, under a name of its own, and deleted after it:
  the user's file is never rewritten (yt-dlp saves cookies back), two runs
  never share a copy, no copy outlives its run (those of runs still going
  are deleted when the app closes, a crash's at the next start; D85). It gives access to the account, and
  YouTube may block accounts used this way: the docs say so and suggest a
  spare account.
- **Titles:** from `#EXTINF`, else YouTube's oEmbed (four requests at a
  time, fast, no JavaScript), else yt-dlp (15 links per run, two runs at
  a time), when the list is opened and only while it is shown (network
  only because the user opened it; D85); they appear as they arrive and
  are cached in `online.json` (3000 most recent). Links to files keep
  their file name.
- **Playlists and channels (owner's request):** a YouTube playlist or
  channel link (`/playlist?list=`, `/@name`, `/channel/`, `/c/`, `/user/`;
  a channel's videos tab unless the link names its shorts, streams or
  playlists) is a folder in the list; opening it asks yt-dlp for a flat
  listing (titles and links, no page per video: about a second, even
  where YouTube wants a sign-in to play), the first 200 (a channel's 200
  most recent). Another site's link becomes a folder once the title run
  says it is a playlist (yt-dlp `--print playlist:`), remembered in
  `online.json`. Playlists inside one (a channel's playlists tab) are
  folders too. A YouTube link that is neither (the home page, a feed) is
  skipped.
- **Progress:** in resume.json under `online:<link>`, the link in
  YouTube's own form for YouTube videos (youtu.be, shorts, start times
  and playlist parameters are the same video), so a video has one record
  whatever list it is in, and its downloaded copy shares it wherever the
  file is opened (D85). Watched marks, *Recently played* (tag "Online";
  it plays with the rest of its list or playlist when that is still there
  and answers within 15 s) as for DLNA. Looks and subtitle memory follow the list
  (the item's `parent`).
- **Downloads** (D60's queue and menu): links to files with curl (redirects
  followed: no headers to leak); everything else with yt-dlp, a second
  kind of transfer in `dvp/downloads.lua`: `yt-dlp -J` first (formats,
  size, title, live or not; the format ids are kept in the job so a
  download that continues later fetches the same ones), then the download
  into a hidden `.<file>.parts` folder next to the file (hidden so the
  download folder, a library source, doesn't show it), joined into
  `video.mkv` (Matroska takes any codec mix and keeps HDR metadata), moved
  to `<download_folder>/<list or playlist>/<Title>.mkv` with subtitles
  next to it (`<Title>.<lang>.vtt`). Stop ends yt-dlp; resume lets it
  continue its own partial files. Progress: the folder's size against
  yt-dlp's (sometimes estimated) size, never "100 %" before it is done.
  yt-dlp's network errors are retried like curl's. Live streams aren't
  downloaded. Quality: `[online] download_quality`, `auto` = 1080p on a
  Steam Deck (also docked), 2160p elsewhere (owner's choice), or a fixed
  height. A downloaded video plays from its file when opened from its
  list (owner's choice: offline, one progress record); it is also in the
  download folder like Plex downloads.
- **Keeping yt-dlp current:** `scripts/update-yt-dlp.py` points the
  manifest at the newest release (zipapp checked against its
  SHA2-256SUMS, LICENSE, THIRD_PARTY_NOTICES); a weekly workflow
  (`update-yt-dlp.yml`) opens a pull request and starts its build. Nothing
  is released without the owner. Until the app's repository (D81), a fix
  reaches users as a release they install.
- **Not in v0.9.0:** signing in (other than the cookies file), search,
  thumbnails; more than 200 videos of a playlist.
- **Tested:** unit tests (parsing, YouTube addresses, formats, errors,
  yt-dlp answers, names, cookies copies). In headless gamescope with
  `tools/mock-online.py` (files with Range, pages yt-dlp's generic
  extractor reads, a DASH stream with HDR10 VP9 and SDR H.264 video,
  stereo and 5.1 audio): lists, skipped lines, titles (oEmbed and
  yt-dlp), direct playback, yt-dlp playback (the HDR rendition chosen,
  hardware decoded), Video info, downloads with curl and with yt-dlp
  (stopped by quitting, resumed: byte-identical file, HDR10 metadata kept),
  the downloaded copy played from the list, *Recently played*. Against
  real YouTube: titles, the bot-check message, playlists, a channel and
  its playlists tab; playing YouTube needs the owner's cookies test.

## D85. Thirteenth audit (ISSUES.md Part XIII, online videos)

Gemini's audit of the v0.9.0 test build. Every finding was checked
against the code; all but two suggestions were applied:

- **Cookies copies (XIII 1.1):** a copy shared by all runs of one kind
  meant overlapping runs (title batches, Video info and a download's
  first step) deleted each other's copy. Now a name per run
  (`online-cookies-<purpose>-<instance>-<n>.txt`), copies of runs still
  going deleted at shutdown, and leftovers (a crash) at the next start.
- **Title search (XIII 1.2):** at most two yt-dlp runs at a time (a list
  of 5000 links had started 334); titles show as they arrive (redrawn at
  most twice a second); none for *Recently played* or *Download all
  videos* listings; and none started once the list is left: the rest
  are asked for when it opens again. `--socket-timeout` declined: yt-dlp
  already gives up after 20 s (its request handlers' default).
- **Links (XIII 1.3, 2.5):** control characters refused; scheme and host
  in lowercase when a link is read (`HTTPS://Example.org` and
  `https://example.org` are the same link and key).
- **Subtitles (XIII 2.1–2.3, 2.8):** `--sub-langs` patterns `xx($|-.*)`
  (yt-dlp reads them as regular expressions: `es.*` took Estonian);
  region tags kept in downloaded file names (`.es-419.vtt`, `pt_BR` →
  `.pt-br.`); the video's OpenSubtitles files copied next to a yt-dlp
  download as next to a curl one; Video info lists the subtitles
  playback would load; storage folders of long links capped at 120 bytes
  (start of the key and a 16-digit hash). Region tags also got names
  ("Spanish (Latin America)", "English (original)").
- **Downloads (XIII 2.4):** a link yt-dlp answers as a playlist (or a
  video in parts) isn't downloaded: it becomes a folder and the download
  fails with "A playlist: open it to download its videos" (it had saved
  every item into the same file). Formats kept for a stopped download
  that the site no longer has are chosen again (once; old parts deleted)
  instead of failing forever. Size from the file after a curl download.
  The space check counts yt-dlp downloads twice (parts and joined file).
- **One video, one record (XIII 2.6):** a finished or deleted download
  updates the open list's rows; a downloaded file is mapped to its link
  through its download record (not a session cache), and the library's
  rows for that file read and mark the link's record, so the download
  folder and the list agree.
- **Bookkeeping (XIII 2.7, 2.9, 3.1, 3.2):** a video's list is recorded
  when it plays (for *Recently played*), dropped with its resume record;
  `folders` capped. A list file is given up after 10 s, and *Recently
  played* plays the video alone if its list or playlist doesn't answer
  within 15 s. "No videos to download here" for a list of playlists. The
  updater reads the version from the yt-dlp module only and takes
  checksums in either case. Not changed: yt-dlp's LICENSE is already
  installed by flatpak-builder; the per-copy `chmod` (a few ms) stays for
  runs without the launcher's `umask 077`; release dates are set when
  tagging.
- **Found while testing: tables saved empty lost later keys.**
  `mp.utils.parse_json` marks a table read from `[]` as an array, and
  `format_json` then writes `[]` whatever string keys were added. Every
  map read from a JSON file is now copied into a plain table
  (`util.plain_table`). This hit `online.json` (titles, lists and
  folders after a save while empty) and `resume.json` since v0.1: once
  the last record was deleted (*Delete from this device…* on the only
  video with progress), positions and watched marks were no longer kept
  across restarts. The other stores already copied (memory, looks) or
  hold arrays (servers, downloads).
- **Tested:** unit tests (1045 checks on Lua 5.2, 1081 on the Flatpak's
  LuaJIT; a stand-in yt-dlp for the title queue). In mpv with a stand-in
  yt-dlp: overlapping cookies copies, a FIFO as a list that never
  answers, a playlist that never answers. With yt-dlp against
  `tools/mock-online.py` (now pages with several videos and subtitle
  tracks): the playlist refusal, stale formats, Video info subtitles. In
  headless gamescope: an uppercase link, "No videos to download here",
  a download with `es-419` and OpenSubtitles files while its list stays
  open, then played from the file, a watched mark shared by the download
  folder and the list, no cookies copy left after quitting while a
  video opened.

## D86. Online videos: a video-only stream first, so HDR isn't lost

- **Problem** (owner, on a Deck): some YouTube HDR videos played in SDR.
  The format choice was `bv*+ba/b` sorted by `lang` first (D84: the
  original audio track before YouTube's AI dubs). When a video has
  several audio tracks, yt-dlp gives YouTube's HLS streams, which carry
  sound, that track's language; the video-only DASH streams, where all
  the HDR ones are, have none. `bv*` accepts streams with sound, so an
  H.264 SDR HLS stream with the original language won before resolution
  or HDR were compared: 1080p SDR on a Deck and also on a 4K TV.
- **Fix:** `bv+ba/bv*+ba/b` (on a Deck above 1080p, the same with AV1
  left out first, D62). `bv` only takes video-only streams, where every
  language ties, so resolution and HDR decide; the language order still
  picks the audio. Sites with only combined streams fall through to
  `bv*+ba` and `b` as before. Downloads use the same choice.
- **Tested:** yt-dlp's choice from a saved `-J` answer for a 4K HDR
  video with seven audio tracks: before, `301-7` (H.264 SDR 1080p, HLS)
  at any height; after, AV1 HDR10 1080p (`699`) with the original Opus
  track for a Deck, AV1 HDR10 2160p elsewhere, VP9.2 HDR10 2160p on a
  docked Deck. In headless gamescope (HDR, Deck OLED profile, the test
  cookies file): the video played with PQ / BT.2020, an HDR10
  swapchain and English audio.

## D87. CI actions on Node.js 24

- **Why:** GitHub deprecated Node.js 20 for actions and ran the pinned
  ones on Node 24 with a warning (v0.9.0 and v0.9.1 builds).
- **Pins** (still by commit hash, D39), each the latest release on
  2026-11-20 with `runs.using: node24`:
  - `actions/checkout` v4 → v7.0.1 (`build.yml`, `update-yt-dlp.yml`).
    v6 keeps the token in a separate file that `.git/config` includes;
    `update-yt-dlp.yml`'s `git push` uses it as before, and
    `scripts/build-info.sh` in the Flatpak build only reads the commit.
  - `flatpak-builder`: from `flathub-infra/flatpak-github-actions`
    (archived April 2025; its README and issue 17 send users back
    upstream and keep only the images) to
    `flatpak/flatpak-github-actions` v6.8. Same inputs (`bundle`,
    `manifest-path`, `branch`, `cache-key`), the same `flatpak` calls, the
    same artifact name (`DeckVideoPlayer-x86_64.flatpak`). The container
    image stays `ghcr.io/flathub-infra/flatpak-github-actions:freedesktop-26.08`,
    and the copy of its installation (D83) still applies: the action runs
    `flatpak`, which follows `FLATPAK_SYSTEM_DIR`.
  - `actions/download-artifact` v4 → v8.0.2: v5 only moved downloads by
    artifact id (we download all, by name, into `artifacts/` and `find`
    the bundle); v8 fails on a digest mismatch instead of warning.
  - `softprops/action-gh-release` v2 → v3.0.4: only the runtime changed.
- **Checks:** the `tests` and `flatpak` jobs run on the push to `main`;
  the `release` job (download-artifact, action-gh-release) only on the
  next tag, so that release's run is the check for it. It passed with
  v0.9.2: the release published with its notes and files, and no
  warnings on any job.

## D88. Online videos: a streaming quality setting

- **Why** (owner): 1440p on a Deck. The 2:1 downscale to the 1280×720
  picture matters little (mpv filters any ratio); what 1440p brings is
  bitrate and colour. For a 4K HDR YouTube video (`-J` answer, D86):
  AV1 HDR10 6.0 → 12.8 Mbit/s and VP9.2 HDR10 6.7 → 16.0 Mbit/s from
  1080p to 1440p; its 4:2:0 colour planes are 1280×720, the picture's
  size on a Deck, against 960×540 upscaled at 1080p. Costs: about 2.5
  times the data, 1.8 times the pixels to decode (battery not measured).
- **Setting:** `[online] stream_quality = auto | 720 | 1080 | 1440 |
  2160`, in `config.ini` (no menu row at first; D89 added one, per list). `auto`, the
  default (owner: 1080p on a Deck for battery), is the screen's height as
  before; a number is that height at most on any screen, a docked Deck's
  TV included. No `best`: above 2160p is only for downloads. The Video
  info panel asks yt-dlp with the same choice (`Online:stream_format`).
- **AV1:** unchanged. On a Deck above 1080p AV1 is left out first (D62,
  measured at 4K), so 1440p picks VP9.2 HDR10 (16.0 Mbit/s for the
  example) rather than AV1 (12.8). If AV1 1440p60 proves smooth on a
  Deck, the AV1 limit could move to above 1440p.
- **Tested:** unit tests (heights from the setting and the screen, the
  format for a Deck at 1440p, invalid values). On a Deck: the owner
  tried the v0.9.2 test build, with the Video menu's Quality (D89).

## D89. Online videos: Quality in the Video menu, per list

- **Why** (owner): the choice depends on the moment and the video (a
  hotspot or Wi-Fi, battery, a 4K nature video or a talk), which is what
  menu rows are for (settings in `config.ini`, a row for what people
  switch often). Asked as a toggle between "1080p/AV1" and "1440p/VP9";
  heights are offered instead: the codec follows from the height and the
  video (many have no AV1; on a Deck D62 leaves AV1 out above 1080p, a
  limit a later 1440p AV1 test may move), and on a docked Deck's 4K TV
  "1440p" would be lower than *Auto*.
- **Row:** *Quality* in the Video menu, only for a video playing through
  yt-dlp (`ytdl://`; links to video files play as they are). Its value is
  the quality in force: "Auto (1080p)" with the screen's height, or
  "1440p". A opens a list (*Auto*, 720p, 1080p, 1440p, 2160p) rather than
  ◀ ▶, because every change reopens the video: one reopen per choice.
- **Applying:** mpv's yt-dlp hook reads `ytdl-format` and
  `ytdl-raw-options` only when a file opens, so the video is opened again
  with `playlist-play-index current` (the playlist, i.e. the list's next
  videos, stays) from the position put in `state.pending_start` (no
  "Resumed at" toast). It takes a few seconds, as yt-dlp runs again; a
  3 s toast says "Quality: 1440p for this list". Volume, speed and pause
  carry over (global properties); Decoding is saved on unload and
  restored; Picture and HDR come from memory as at any start.
- **Memory** (owner: per list, rather than until the app closes): the
  `.m3u` file, or the playlist's or channel's address, the video is
  listed from (`item.parent`; known for *Recently played* too, through
  the list each link was last played from). Key `online:web:list:<list>`
  in `video-settings.json` (D73's store), field `quality`; a video with
  no known list keeps it as its own (`online:web:item:<link>`). Choosing
  `config.ini`'s value removes it, so the list follows `config.ini`
  again. With `remember_settings = no` it lasts until the app closes, as
  the other menu choices. A list's choice applies on any screen, a
  docked Deck's TV too, as a number in `config.ini` does. Video info in
  the library asks yt-dlp with the list's quality; downloads keep
  `download_quality`.
- **Tested:** unit tests (list keys, stored values, what is kept, memory
  per list across restarts, the format from a list's choice over
  `config.ini`). Headless gamescope with real YouTube (the test cookies
  file), two videos in a list: on the Deck profile a 4K HDR video at
  *Auto* played 1080p AV1; at 1:00, *Quality: 1440p* reopened it at 1:00
  in 1440p VP9 (no AV1 above 1080p on a Deck), the playlist kept, and
  the list's next video opened at 1440p VP9. After a restart on a 4K TV
  profile the list still played at 1440p (AV1 there), with *Auto* shown
  as "Auto (2160p)". Screenshots at 1280×800 and 3840×2160. The same
  check passed in the Flatpak build, and the owner tried the test build
  on a Deck. The 1440p AV1 test on a Deck is for later (owner).

## D90. Analog triggers: one pull, one press

- **Problem** (owner, a film through Plex): L2 / R2 jumped several
  chapters at once on a Deck. mpv's gamepad input
  (`input/sdl_gamepad.c`) turns a trigger into a key at 67 % of its
  travel with no hysteresis: every axis event above that sends a key
  down, every one between 6 % and 67 % a key up. A pull crossing the
  threshold with a little noise gives down, up, down… within
  milliseconds. And while a trigger is held, any other key's up (a stick
  touched: its 6–67 % band sends ups too) ends the trigger's press in mpv
  (`interpret_key` releases the current key on any up), so the trigger's
  next movement is a new down. The app's bindings acted on every down:
  one chapter each.
- **Reproduced** in headless gamescope over IPC (`keydown` / `keyup`
  4 ms apart, a scratch script; `tools/mpv-ipc.py` waits 0.25 s between
  steps, too slow for this): three crossings jumped 3 chapters, a stick's
  release while R2 was held 2.
- **Fix:** the two gamepad trigger keys get complex bindings (down, up,
  repeat). A down counts as a pull only when that trigger's events have
  been quiet for 0.12 s (`SETTLE`) and 0.25 s have passed since its last
  pull (`COOLDOWN`); a pull acts at once, with no delay. Pure
  `input.trigger_pull(st, event, now)`. The keyboard keys of the same
  actions (Home / End) are unchanged. mpv is not patched: development
  runs use the system mpv, and the rule is small.
- **Limits:** deliberate pulls less than 0.25 s apart count once. A
  trigger held perfectly still for more than 0.25 s while a stick is
  touched can still count once more when it is let go (no trigger events
  in between to show it was still held).
- **Tested:** unit tests (chatter, a stick's release while held, two
  pulls, too soon, repeats, press events). In headless gamescope with
  4 ms bursts: chatter and the stick case one chapter each, two pulls
  0.4 s apart two, L2 likewise; the old code jumped 3 with the same
  burst. The same check passed in the Flatpak build, and the owner
  confirmed the test build on a Deck (v0.9.3).

## D91. Online videos: a playlist's listing kept for 30 minutes

- **Problem** (owner): YouTube playlists and channels take a while to
  load each time, even when nothing changed. Each showing ran
  `yt-dlp --flat-playlist -J` (D84), and the library shows a listing
  again more often than it seems: after every video (the library comes
  back on idle), on going back from a playlist inside a channel, and
  for *Recently played* with the videos after it. Measured on the
  development PC: a 43-video playlist 1.2 s, a channel's 200 newest
  2.4 s (its 30 newest 1.1 s), yt-dlp's own start 0.4 s of each; a Deck
  is slower (not measured).
- **No cheap check for changes:** yt-dlp has no conditional request, a
  playlist's `modified_date` comes in the same answer, and YouTube's RSS
  feeds only show the 15 newest videos (no removals or new order). So
  the gain is in not waiting, not in a faster check.
- **Choice:** the last good listing of each playlist is kept in memory
  (`Online.listings`) for `LISTING_KEEP` = 30 minutes and shown again
  without asking yt-dlp. Only its links (address, key, title, folder
  flag) and name are kept; entries are made from them each time
  (`entry_for`), so progress, watched marks, downloads and titles or
  playlists learned since are current. Errors are never kept. At most 20
  playlists (the oldest goes). *Reload library* forgets them all
  (`forget_listings`). Pure `playlist_links(j, url)` (the old parsing,
  moved) and `listing_fresh(kept, now)`.
- **Clock:** `os.time` (the wall clock). mpv's `mp.get_time` is
  `CLOCK_MONOTONIC_RAW`, which stops while the Deck sleeps: a listing
  from before a night's sleep would have looked minutes old. A clock set
  back makes a listing old, never older ones new.
- **Not done:** saving listings to disk and showing them at once on the
  first open while yt-dlp checks in the background. It would make the
  first open instant too, but the list could change under the cursor,
  the library would get a listing twice, and offline it would show
  videos that can't play: more to get wrong. Listing fewer than 200
  videos of a channel was not done either (older videos would be gone).
- **Limits:** a new upload can take up to 30 minutes to appear (or
  *Reload library*). A video deleted from YouTube meanwhile still shows
  and fails to play with the usual message. The first open after the
  app starts waits as before. `.m3u` lists were not slow (a local file;
  titles already cached in `online.json`); Plex, Jellyfin and DLNA
  listings are unchanged (their watched marks come from the server).
- **Tested:** unit tests (parsing, freshness, kept and asked again,
  progress current on a kept listing, errors not kept, Reload, the
  20-playlist limit). In headless gamescope with real YouTube: a
  playlist listed once; after stopping a video at 2:00 it showed again
  at once with that progress, and on going back and in again; *Reload
  library* listed it again (seen in the log's yt-dlp runs). The same
  in the Flatpak build, and the owner tried the test builds on a Deck
  (v0.9.4).

## D92. Fourteenth audit (ISSUES.md Part XIV, v0.9.1–v0.9.4)

Gemini's audit of v0.9.1 up to the v0.9.4 test build. Every finding was
checked against the code: six fixed, two suggestions declined, the
release bookkeeping done at the tag as always.

- **Videos with no sound (XIV 1.1):** `bv+ba/bv*+ba/b` needs an audio
  stream to join, or a stream with both; a video whose streams are all
  video-only (no audio at all) matched nothing ("No playable format").
  The gap dates from v0.9.0 (`bv*+ba/b`). Now `…/b/bv`, and
  `bv[vcodec!^=av01]` in the Deck's no-AV1 part above 1080p. Checked
  with yt-dlp's own `build_format_selector` (the bundled 2026.10.26) on
  made-up format lists: such a video now gets its best video stream
  (VP9 rather than AV1 on a Deck at 1440p); normal YouTube formats,
  combined-only formats and generic links (codecs unknown) get what
  they got before.
- **A 0-line screen (XIV 1.2):** `stream_height` took 0 at face value
  (360p). An unknown or non-positive height counts as 1080. Not seen in
  use (the window has its size before any video plays), but the guard
  costs nothing.
- **Video info from Recently played (XIV 1.3):** its ref knows the link
  only, so `quality_for` looked under the video's own key, not its
  list's. It now takes the list the video was last played from
  (`data.lists`), as playback (`resolve`) does.
- **Quality while opening (XIV 1.4):** the row is left out until the
  video has opened (`online_item()` is nil while `opening`), like Look
  and Grain; an open Video menu gains it when the file loads. Reopening
  a video that is still opening was not attempted: its start position
  is already used up by then (taken in the `on_load` hook).
- **Playlist titles (XIV 1.5):** a blank title counts as none; a
  playlist without a title shows a label made from its link but no
  longer stores that label as its title (it stays untitled, so its
  title is asked for once per session, like any untitled link).
- **Listings from the future (XIV 1.6):** `keep_listing` drops listings
  no longer fresh before removing the oldest, so one stamped before the
  clock was set back can't push out a fresh one.
- **Declined (XIV 2.1):** (1) joining a second request for a playlist
  still being listed: it only happens when the playlist is left and
  opened again within the second or two of the first run; both answers
  are good and the later one is kept. Sharing one run between callers
  (quiet or not, each with its own callback) is more code than the
  extra run costs. (2) The second render on a kept listing: two updates
  of the same overlay in one call, on a button press; mpv draws the
  screen once in its next loop, and nothing runs while idle. Changing
  the library's listing flow for it would risk the cursor handling.
- **Tested:** unit tests (1127 checks): the format strings, a 0-line
  screen, Recently played's list Quality, blank and missing playlist
  titles, a listing from the future dropped first (the last three fail
  without the fix). In headless gamescope with real YouTube: the Video
  menu opened while a video was opening had no Quality row; once the
  video played, the same open menu showed *Quality: Auto (1080p)*. The
  owner tried the test build on a Deck (v0.9.4).

## D93. Color range in the Video menu

- **Problem** (owner): old SD videos (episodes of a 1980s TV show) looked
  a little undersaturated. Measured in headless gamescope with a colour
  chart encoded with different tags: the conversion is right. BT.601
  video, untagged or tagged normally, reaches the screen within 2 code
  values of the chart, and mpv guesses BT.601 for untagged SD. Two tags
  change the picture. The old `bt470bg` transfer (gamma 2.8), which mpv
  follows to the letter, makes it darker and *more* saturated (mid grey
  128 → 106). Limited-range video tagged as full range gives grey blacks,
  dim whites and colours about 10% weaker (black 0 → 14, red 255 → 240):
  "a little undersaturated". The owner thinks their files are tagged
  wrongly like that, a common mistake in re-encoded old video.
- **Choice:** *Color range* in the Video menu, right after Picture: *Auto*
  (as the video is tagged; shown as "Auto (full)" with the tag from
  `video-dec-params`), *Limited*, *Full*. The choice goes through mpv's
  `format` filter (`colorlevels=`, label `dvp-levels`), which only changes
  what the frames are said to be, so hardware decoding stays. It is first
  in the filter list, before the user's filters and Clean-up. It is built
  by `dvp/looks.lua`, which already owns the file-local `vf` list (the
  looks rebuild it whenever they change, so a second owner would undo
  it). It is remembered per movie or season with Picture
  (`video-settings.json`, field `levels`), and `remember_settings = no`
  turns that off too. The info panel shows it when it isn't Auto ("Limited
  (the video says full)").
- **SDR videos only**, like the looks: HDR video is limited range in
  practice, and a wrong override would break it.
- **Not done:** treating gamma 2.8 as BT.1886. It is what the tag says,
  and it makes a video darker and more saturated, not dull. No automatic
  detection of a wrong tag either: a dark scene and a wrongly tagged one
  look alike in numbers. No saturation control: a wrong range is the
  likely cause, and a correct picture is the aim.
- **Tested:** unit tests (the filter first, Auto and junk add nothing, an
  old one never kept, the label, the memory). In headless gamescope with
  VA-API: a limited-range chart tagged full, set to *Limited* in the menu,
  is exact again after reloading (choice remembered). The filter also
  works with software decoding (`video-out-params/colorlevels`).
  Screenshots at 1280×800 and 3840×2160.

## D94. Marking a whole folder watched

- **Problem** (owner): a season watched in another player shows as
  unwatched here; marking it one episode at a time is slow.
- **Choice:** the library menu (Menu button), with a folder selected,
  offers *Mark folder as watched* and *Mark folder as unwatched* ("show",
  "season" or "list" instead of "folder" where that fits). A confirmation
  first gives the number of videos ("Mark 13 videos as watched?",
  selected by default since it was just asked for), because marking
  clears positions.
  - **Local folders** (also the SD card, USB drives and mounted shares):
    the videos in the folder and its subfolders, up to 6 levels down
    (`find -L … -type f -print0` in a subprocess, so a share that stopped
    answering can't block the app; "Looking for videos…" after a
    second). The configured extensions only, and nothing hidden unless
    `show_hidden` (`library.parse_found_videos`, pure). Downloaded online
    videos are marked under their link, as when played (`local_key`).
  - **Plex and Jellyfin shows and seasons:** one request; the server marks
    the episodes (Plex `/:/scrobble` with the show's or season's rating
    key, now kept on those folder entries; Jellyfin `UserPlayedItems` on
    the series or season). Never a library, collection or other folder
    (`folder_markable`). Read-only in tests like the rest.
  - **DLNA folders, `.m3u` lists and playlists:** the videos listed in
    them, one level (a DLNA subfolder is one more request per folder; the
    owner chose one level).
- **At most 500 videos at once:** `resume.json` keeps 1000 records and
  drops the oldest first, so a huge mark would push out older resume
  positions. Over that the toast says to mark smaller folders.
- **No check mark on local folders:** knowing whether a folder is all
  watched would mean listing every subfolder each time the library is
  shown. Plex and Jellyfin folders show the server's mark as before.
- **Tested:** unit tests (nouns, `folder_markable`, the Plex rating key,
  `parse_found_videos` also with a real `find`). In headless gamescope:
  a local folder with a season folder inside (three episodes marked,
  then unmarked, records gone); the mock DLNA server's 14-video folder;
  a YouTube channel's 200 newest; on the owner's Jellyfin test server,
  read-only: no mark rows on a library, the rows and the confirmation on
  a show, "would mark watched" logged. The server side (Plex and Jellyfin
  marking every episode) is not tried yet: test on a show that may
  change.

## D95. Online videos: channel, length and date in the list

- **Asked for** (owner): more about each video in YouTube lists, e.g.
  "[Channel Name] Video name (12:34)", and the date it was published. The
  owner chose the length on the right.
- **Where it comes from:** a playlist's or channel's flat listing
  (`yt-dlp --flat-playlist -J`, D84) already has each video's length and,
  in playlists, its channel. The date needs `--extractor-args
  youtubetab:approximate_date`, which turns YouTube's "3 weeks ago" into
  a date (the same requests). These are kept with the titles in
  `online.json`. A single link in a `.m3u` list gets its channel from
  the oEmbed title request (D84). Its length and exact date come once it
  has played, or its Video info has been opened (yt-dlp's answer, which
  is only used when the hook opened that video: a link to a file plays
  without the hook, and an untitled one could have taken the previous
  video's title). `#EXTINF:123,Title` gives a length too.
- **Shown:** the title with its channel in front ("[Channel] Title"),
  only when the list's videos come from more than one channel: a
  channel's own videos, or a list of one channel's, don't repeat it
  (`label_entries`). The player still shows the title alone. On the right,
  in the dim text of the resume time: "2 weeks ago · 28:01", next to the
  watched mark; a progress bar replaces it while a video is partly
  watched. Rounded down to the largest unit, as video sites do
  (`util.age_text`).
- **Other sources get the length too**, since it was there: Plex,
  Jellyfin and DLNA videos (from the server), local videos once played
  (`resume.json`). The item's own figure is preferred over
  `resume.json`'s whole seconds.
- **Limits:** dates from a listing are YouTube's rounding (a video can show
  "2 weeks ago" in its channel and "3 weeks ago" once played). Single
  links show no length or date until played. A premiere still to come
  shows no date.
- **Tested:** unit tests (lengths from `#EXTINF`, dates, playlist fields,
  labels, the cache keeping length and date across a new title, the row
  text). In headless gamescope with real YouTube: a list mixing channels
  showed them in front, the Blender channel's 200 newest showed date and
  length without the channel, and a played single link got its exact
  date and length (with the test cookies and yt-dlp 2026.11.23).
  Screenshots at 1280×800 and 3840×2160.

## D96. Fifteenth audit (ISSUES.md Part XV, v0.10.0 on main)

Gemini's audit of D93–D95 and the sensor probe, before the v0.10.0 test
build was tried. Every finding was checked against the code: the bugs
are fixed, one suggestion is declined and one point is not a bug. The
release bookkeeping is done at the tag, as always.

- **A late folder mark (XV 1.1):** finding a folder's videos (`find` on
  a share, a DLNA or playlist listing) can take seconds, and its answer
  opened the confirmation wherever the user was by then, over another
  folder or a playing video. A `find` on a share that stopped answering
  also ran on with no limit. Now one mark finds its videos at a time
  (`Browser.marking`). Its answer is dropped unless the library is still
  shown, on the same folder, with no menu open. Leaving that folder or
  the library aborts `find`, and after 60 s (`LISTING_GIVE_UP`, as for
  folder listings) the mark gives up with "The folder isn't answering".
  A reload of the same folder (a download finishing) doesn't cancel it.
  "Getting the videos…" shows after a second for every listing, not at
  once and only for playlists. The keys are counted once each, as a
  safeguard (lists and playlists already drop repeated links).
- **find's complaints (XV 1.2):** a folder holding only a link that
  loops back up made `find` exit with status 1 and no output, and the
  app showed its raw message in the system's language. Now only a
  message about the folder itself is an error. It is recognized by the
  path between quote marks, without stat'ing the folder (D64):
  `'…'` in the C locale, `‘…’` in UTF-8 ones. Loops and unreadable
  folders inside are skipped, as in listings. Found meanwhile: folder
  listings showed find's quoted path before the reason in UTF-8 locales
  (`listing_error` only removed `'…'`); both styles are removed now.
  Hidden files and folders are pruned by `find` itself unless shown, so
  it doesn't walk `.git` or a NAS's thumbnail folders. Declined: capping
  its output. Whole sources are never offered, the walk stops 6 levels
  down, find detects loops, and a big tree's paths are read once.
- **Recently played after a show mark (XV 1.3):** after the server
  accepts a show or season mark, its episodes are listed (one more
  request: `episodes_ref`, the season itself, Plex `allLeaves`, Jellyfin
  `/Shows/<id>/Episodes`). The records kept here for any of them follow,
  as for one episode. A failed listing is not reported: the mark is done,
  and the row updates when the episode is opened, as before.
- **Online cache (XV 2.1):** a playlist's listing replaced each cached
  video, so a channel's page (no channel in its entries) erased channels
  learned elsewhere, and its approximate dates replaced exact ones from
  played videos. `Online:listed` merges instead. A date from the video
  itself is marked `exact` and wins, in the cache and in `entry_for`
  (also over a listing kept for 30 minutes, D91). `learned` keeps the
  flag, and `learned_meta` refreshes the entry's age (`t`, which decides
  what the cache forgets first).
- **Dates (XV 2.2):** 360–364 days read "12 months ago"; months stop at
  11 now. An upload date with an impossible month or day (or before
  1970) gives no date instead of another one.
- **Sensor probe (XV 3.1):** the log file is closed, and after a stall
  the probe prints one line, not a burst to catch up. Not a bug: the
  64-byte step. A hidraw read returns one report at a time, so it never
  splits a device's reports, and `--device` files hold 64-byte reports.
- **Tested:** unit tests (1225 checks, 37 new; among them a real `find`
  with a loop and a hidden folder). In headless gamescope, with a `find`
  wrapper that waited 4 s before searching: "Looking for videos…" after
  a second. Opening the folder meanwhile left no dialog afterwards, and
  waiting on the library still asked "Mark 3 videos as watched?". With
  70 s, "The folder isn't answering" came at 60 s, and no dialog
  followed. Plex and Jellyfin parts (the episode listings) by unit tests
  only, like the server side of D94.

## D97. Left stick: one flick, one line (mpv patched)

- **Problem** (owner, reproduced on a Deck OLED): the D-pad moved lists
  one line per press, but quick flicks of the left stick up and down
  sometimes skipped lines. mpv 0.41's gamepad input
  (`input/sdl_gamepad.c`) turns each axis into keys at 67 % of its travel
  and sends a key up for every value between 6 % and 67 %, whichever key
  is down. The input core releases the held key on any key up
  (`interpret_key`), so the smallest sideways move of the stick (its X
  axis in that band) ended a held *down*, and the next Y value pressed
  it again: one more line. Values wavering around 67 % did the same
  (no hysteresis, as for the triggers in D90). A perfectly straight flick
  was fine, which is why it happened only sometimes.
- **Reproduced** without a Deck: `tools/virtual-gamepad.c`, preloaded into
  the Flatpak's mpv, attaches an SDL virtual controller and replays a
  trace (`tools/gamepad-trace.py`: values every 4 ms) in headless
  gamescope (`GAMEPAD_TRACE=` in `tools/headless-run.sh`, the
  `gamepad:` step in `tools/mpv-ipc.py`). With v0.10.0, three D-pad
  presses or three straight flicks moved 3 lines; three flicks straying
  30 % sideways moved 9, three that just passed the threshold 9, and
  quick up/down flicks (net 3 down) ended on the last line in one run and
  back on the first in another (lists wrap). Holding the stick for 0.5 s
  moved 2 lines instead of 5: each stray up restarted the repeat delay.
- **Why in mpv, not in Lua (unlike D90):** a script only sees the keys'
  downs and ups. A stray up from the other axis and a real release look
  the same, and both can be followed by silence (a stick held at full
  travel sends no new values). Any rule in Lua either keeps stray
  presses or cuts holds and repeats short. mpv has the axis values.
  Distro mpv builds usually have no SDL gamepad support (DEVELOPMENT.md
  §3), so development runs rarely see these keys at all.
- **Fix:** `packaging/flatpak/patches/mpv-gamepad-axes.patch`, applied by
  the manifest to mpv v0.41.0 (only `input/sdl_gamepad.c`). Each axis
  remembers the key it holds: a key down when it goes past 67 % (as
  before), a key up for that key only when it comes back under 50 %. Small
  moves of the other axis or of the right stick send nothing. The triggers
  get the same hysteresis; D90's debounce stays (harmless, and still
  needed with any other mpv). The left stick keeps auto-repeat while
  held, at the D-pad's pace. A diagonal past 67 % on both axes still
  pressed both directions, one after the other; D98 made each stick a
  four-way control holding one direction. Upstream mpv's
  `sdl_gamepad.c` is unchanged in master: the patch must be carried to
  mpv 0.42 (or dropped if mpv fixes it). The source archive lists the
  patch (`scripts/make-source-archive.py`), and THIRD_PARTY_NOTICES.md says
  mpv is modified.
- **Tested:** with the patched Flatpak, the same traces moved 3 lines each
  (D-pad, straight, sideways, at the threshold, quick up/down). The stick
  held for 0.5 s moved 5 lines, like the D-pad held as long. A slow noisy
  R2 pull gave mpv one key down and still jumped to the end of the list
  (its key up came only at the end: the trace's released trigger read as
  half pulled, found in D98). The traces are made up, so the owner's
  test build was the real check: see D98.

## D98. Sixteenth audit (ISSUES.md Part XVI): sticks as four-way controls

Gemini's audit of D97 (the stick patch and the virtual controller), on the
test build the owner has. Every finding was checked: all are fixed, one
part (the right stick) is noted as expected.

- **Diagonals (XVI 1.1):** D97 judged each axis on its own. A flick
  44° off straight down passes 67 % on both axes (cos 45° ≈ 0.71). It
  pressed *down*, then *right*, which is a page jump in the library and a
  10 s seek while playing. Straightening a diagonal hold sent *right*'s
  key up, which ends the held key in mpv, so the repeat stopped while
  the stick was still held down. Both seen with the D97 build: three
  diagonal flicks ended on the first line instead of the 4th, a hold
  straightened after 0.2 s on the 10th instead of the 6th. Now each stick
  is a four-way control holding at most one key, as in Steam's own menus.
  The larger axis's direction is pressed past 67 % and kept until that
  axis is back under 50 %. It switches only when the other axis is past
  67 % and 20 % further out, about 54° off the held direction, turning
  along the rim (back at 36°). Triggers press past 67 % and let go under
  50 %, as in D97.
- **Unit tests:** the choice of key is pure, so it moved into a header the
  patch adds, `input/sdl_gamepad_analog.h` (`analog_key`). `tests/run.sh`
  takes it straight out of the patch and builds
  `tests/test_gamepad_axes.c` around it (25 checks: wobble, thresholds,
  diagonals, straightening, the rim, slams across the centre, triggers).
  It needs a C compiler and skips without one. A check with the margin
  removed fails 3 of them.
- **No controller (XVI 1.2):** `handle_axis` ignores events once the
  controller is gone (an event already queued could otherwise press a key
  with nothing left to release it). The right stick past 67 % still sends
  its keys and ends a held key, like any other button: expected, and
  needed by anyone who binds it.
- **Virtual controller (XVI 2.1, 2.2):** every failure is reported. A
  trace that can't be read or a controller that can't be opened writes
  `error: …` to the `.done` file. The `gamepad:` step then fails, and so
  does a replay that doesn't end in time. Such a step tells mpv to quit,
  and `tools/headless-run.sh` exits 1 (it used to ignore
  `tools/mpv-ipc.py`'s status, so a failed step waited out TIMEOUT). The
  joystick and file are closed, `nanosleep` is clamped and resumed after
  a signal, a missing `SDL_InitSubSystem` is reported, and marks end with
  a newline (overlong trace lines are cut).
- **Tooling (XVI 2.3):** `.dev/virtual-gamepad.so` is rebuilt when the
  manifest's runtime version changes (`.runtime` stamp). The source
  archive lists a `patch` source's `paths` as well as its `path`. New
  traces: `diagonal`, `straighten` and `trigger`.
- **Found meanwhile:** SDL reads a virtual controller's raw trigger axis
  (−32768…32767) as 0…32767, so the trace's "released" trigger (raw 0)
  was half pulled. D97's R2 check had its key up only when the
  controller was removed. `gamepad-trace.py` now writes raw trigger
  values. Two slow, noisy pulls during the Sintel trailer give mpv two
  downs and two ups (`--msg-level=input=trace`), chapter 0 to 2.
- **Tested:** unit tests (1225 Lua checks, 30 Python tests, 25 C checks).
  With the rebuilt Flatpak, every trace with COUNT 3 left the 4th line
  selected: D-pad, straight, wobble, edge, up/down and diagonal. `hold 5`
  and `straighten 3` (0.5 s each) both left the 6th. A replay with its
  trace deleted fails the run after 4 s, and one too slow for its
  `gamepad:2` after 7 s. The owner tried the test build (D97 and D98)
  on a Deck before v0.10.1.

## D99. New videos in YouTube playlists and channels

- **Asked for** (owner): some sign on a YouTube playlist or channel that
  it has new videos, such as the date of its newest or a dot when videos
  came since the list was last opened, without updating every list of a
  folder at once (a yt-dlp listing is 1 to 2.5 s each on a desktop,
  0.4 s of it yt-dlp starting, and more on a Deck, D91). Proposed and
  accepted by the owner: "new since last opened" (not "unwatched": that
  would light up every channel not watched fully), a count and the date,
  checks when the list holding the rows is shown, and a setting to turn
  them off.
- **Where it comes from:** YouTube's public feed of each playlist or
  channel (`https://www.youtube.com/feeds/videos.xml?playlist_id=…`):
  one plain request through `dvp/http.lua` (curl), about 20 to 30 KB and
  under a second, with the 15 newest videos of a channel (a playlist's
  first 15, in its own order) and their exact publishing times. No yt-dlp
  and no cookies. A channel's tab has a feed of its own: long videos
  (`UULF` + the channel id without `UC`), shorts (`UUSH`) and streams
  (`UULV`); for the channel used in the tests the long videos' feed
  listed the same videos in the same order as yt-dlp's videos tab. A
  feed needs the channel's id (`UC…`): in `/channel/…` links; for a
  channel linked by name (`/@name`, `/c/…`, `/user/…`) yt-dlp looks it up
  once (below), or its first listing gives it (`channel_id`); it is kept
  for good, since it never changes. No feed for a channel's playlists
  tab, Watch later, Liked videos or a mix.
- **What counts as new:** videos of the last feed that weren't in the
  list when it was last opened, by id, not by date, so an old video added
  to a playlist counts. Opening a list (its listing shown, not a quiet one
  for *Recently played*, folder marks or downloads) keeps its first 40
  videos as seen, plus its last feed's when that is older than the
  listing shown (a listing kept from earlier, D91, may predate the feed).
  A list never opened shows only the date. A full feed all new reads
  "15+ new".
- **Shown:** on the right of the row, as the dates of videos (D95): an
  accent-coloured dot and "3 new · 2 hours ago", or "2 days ago" alone.
  The date is the newest known: the feed's, or the listing's when the
  list was opened (a long playlist in oldest-first order has its newest
  videos past the feed's 15, so its row shows the listing's date and
  never a dot). Videos of the feed already known take its exact date over
  the listing's "2 weeks ago".
- **Cost:** asked only when a list holding playlists or channels is shown
  (a user action), four at a time, each at most once per 30 minutes (the
  wall clock, like D91; *Reload library* asks again), stopped on leaving
  the list (`stop_titles`). Channels linked by name, whose id isn't known
  yet, are looked up first: one yt-dlp run per 15 channels (flat, one
  entry: the channel's page only, about 400 KB each), two runs at a time,
  `--print playlist:` with the id and, for an untitled link, the title,
  so the title search (D84) leaves those links to it. Three channels took
  1.5 s (0.7 s of CPU) on a desktop. A lookup is asked once per session
  (*Reload library* asks again after a failure), and its feed follows at
  once. The first version (in the first test build) needed each such
  channel opened once first; the owner keeps many channels in a list,
  none opened, so their rows stayed empty. The rows change as answers
  come, redrawn at
  most twice a second, nothing while idle. A feed that doesn't come
  (offline, an error, a private or deleted playlist: YouTube answers 404)
  leaves the row as it was. When a feed has a video the
  listing kept from earlier lacks, that listing is dropped, so opening
  the list shows it at once (D91 had no cheap way to see changes).
  `[online] check_new_videos = no` turns the requests off; the rows still
  show what was known when each list was last opened.
- **Kept:** in `online.json` (`feeds`, per list: the seen ids, the newest
  date at the last opening, the last feed's ids and dates, when it came,
  a channel's id), the 500 lists used most recently.
- **Limits:** YouTube doesn't promise these feeds (they have been there
  for many years); if they stop, rows keep their last state and the
  listing still works. Feeds of other sites aren't asked for; their
  playlists show the date of their newest video from the last opening.
- **Marking and downloading a list from its row** list it quietly, as
  before (they don't open it).
- **Tested:** unit tests (ISO times with offsets, feed parsing, which feed
  a link has, the row's count and date, four requests at a time, none
  after leaving, again after 30 minutes or *Reload library*, the setting
  off, opening and its seen videos, the kept listing dropped, a channel's
  id from its listing or looked up (batches of 15, two at a time, once
  per session, none after leaving, the title of an untitled one, the
  title search leaving it alone), saving and pruning; 1299 Lua checks
  with the system mpv's Lua 5.2, all passing under the Flatpak's LuaJIT
  too; removing the once-per-session mark or the title search's skip
  fails 3 and 1 checks). In headless gamescope with real
  YouTube: a list with channels by name (one untitled), one by id, two
  playlists, a channel's shorts, a channel's playlists tab and Watch
  later showed the dates where a feed exists, with no list ever opened
  (one yt-dlp run for both ids; none in the next session, six feed
  requests); with seen videos removed from `online.json`, rows showed
  "2 new", "15+ new" and "1 new" with the dot, and opening one cleared
  it, also in the Flatpak (first test build; the second one looked up
  both ids with nothing opened). Screenshots at 1280×800 and 3840×2160.
  The owner tried the second test build on a Deck before v0.10.2.

## D100. Lists of online videos sorted by date

- **Asked for** (owner): sorting a folder by release time, mainly a list
  of YouTube channels, "so I can see the recently updated channels at the
  top"; other folders if possible.
- **What was there:** Y already sorts local folders and Plex, Jellyfin
  and DLNA folders by name or date added (`[interface] sort`; a local
  folder's date changes when videos are added to it). Lists of online
  videos (`.m3u`) and YouTube playlists and channels kept the list's own
  order, with Y doing nothing.
- **Now:** in those listings Y switches between the list's order and
  date, newest first. A row's date is the one it shows: a video's
  publishing date, a playlist's or channel's newest video (D99). Entries
  with no date (a video in a list that hasn't been played, a playlist
  YouTube has no feed for) come after the others, in the list's order.
  Folders and videos stay mixed, as in the list: a channel that posted
  today and a video from today are both recent. The menu's *Sort by* and
  the header say "List order" or "Date".
- **Its own setting:** `[online] list_sort` (`list` or `date`, default
  `list`, the order so far), apart from the folder sort, so a list of
  channels can be by date while folders stay by name; Y switches the one
  of the listing shown, for the session, like the folder sort. Not
  remembered per list: one setting covers the case asked for.
- **Dates arriving:** the dates of a list's channels come from their
  feeds after it is shown (D99, at most every 30 minutes). Sorted by
  date, the rows move to their places as they arrive (at most every
  0.5 s, the redraws D99 already makes); the cursor stays on the first
  row if it was there (nothing chosen yet, so the newest stays under
  it), else it follows its entry. Y does the same, in folders too: it
  used to follow the first row's entry wherever it went, which on a
  long list scrolled away from the top that sorting by date is for. Under a menu it works differently: see D101.
- **Playing:** videos play on in the order shown, as in a folder sorted
  by date.
- **Tested:** unit tests (`library.sort_list`: newest first, mixed
  folders, undated ones in list order, the list's own order back; Y in a
  list, a playlist and a folder, each changing its own order, staying
  on the first row; the re-sort as dates arrive, the cursor on the first row or on its entry,
  none while loading or in list order; removing the first-row rule or the
  date comparison fails 1 and 8 checks; 1327 checks with Lua 5.2, all
  passing under the Flatpak's LuaJIT too). In headless gamescope with
  real YouTube (the D99 test list): from scratch, Y put the channels and
  playlists in date order with the ones without a feed last, and back;
  with `list_sort = date` (`LIST_SORT=date` in `tools/headless-run.sh`)
  the list opened sorted and a channel's videos newest first; menu,
  header, toasts and the Controls panel at 1280×800, the list at
  3840×2160. The owner tried the test build (with D101) on a Deck before
  v0.10.3.

## D101. Seventeenth audit (ISSUES.md Part XVII)

Gemini's audit of v0.10.1 (D98), v0.10.2 (D99) and the unreleased date
sort (D100). Every finding was checked against the code and all were
confirmed: five fixed, one partly (two of its three notes declined).

- **Sorting under a menu (XVII 1.1, D100):** a menu's rows (*Mark as
  watched*, *Download*, *Video info*…) act on the entry selected when it
  opened. D100's first-row rule could move another entry onto row 1
  under it, with *Sort by* in the menu or with dates arriving. Dates
  arriving under any menu over the library now wait until it closes
  (`order_stale`, `menu_closed()`), then sort with the first-row rule.
  *Sort by* in the menu follows its entry, as before D100: the first-row
  rule is for Y pressed in the list.
- **Upcoming premieres and streams (XVII 1.2):** yt-dlp dates them when
  they start, in the future. Rows already showed no date for them
  (`util.age_text`), but sorting by date put them first. `entry_for`
  now drops a date more than an hour ahead, like `feed_news` and
  `opened`, so they sort with the undated entries.
- **Runs of a list left (XVII 2.1):** stopping a feed check or title
  search (`stop_titles`, on leaving the list) let its requests finish
  and still redraw, and with D100 re-sort the listing shown. A stopped
  run's rows are never on screen again (each listing makes new entries),
  so it now saves what it learnt and draws nothing.
- **Failures (XVII 2.2):** a feed with no answer or a server error
  (5xx) was not asked again for 30 minutes, and a channel's id after a
  failed lookup not for the rest of the session: a Deck waking with its
  Wi-Fi still off kept its lists without dates. Now both are asked again
  the next time the list is shown. An answer still waits 30 minutes,
  also "not found" and "too many requests" (429: asking again at once
  would make it worse, so the audit's suggestion is not taken there).
  Since every list shown now tries again, a run stops asking when the
  connection is plainly down: curl's "no internet connection" or "cannot
  connect" stops its other feed requests, and a lookup failed on the
  connection stops the other lookups. A timeout or a server error on
  one feed doesn't stop the others. Results of requests still running
  when a list is left are saved and show the next time it is shown.
- **Pruning (XVII 2.3):** a channel id learnt by a lookup or a quiet
  listing (download, folder mark) had no `t`, so past 500 lists it was
  the first pruned. Now it has the time it was learnt.
- **Nothing learnt (XVII 2.4):** a feed check or title search where
  everything failed still rewrote `online.json` and redrew; now it does
  neither. Declined: sharing a looked-up id between tabs of one channel
  (looked up once ever, in the same yt-dlp run), and a stricter
  `iso_time` (YouTube's feeds are well-formed; a bad time would only
  misdate a row).
- **Test tool (XVII 3.1):** `tools/virtual-gamepad.c` writes `FILE.done`
  next to it and renames it, so `mpv-ipc.py` can't read it half written,
  and a failed attach or thread start ends the `gamepad:` step at once
  instead of after its time limit.
- **Tested:** unit tests (1344 Lua checks with the system mpv's Lua 5.2,
  all passing under the Flatpak's LuaJIT too): dates under a menu, *Sort
  by* from the menu, an upcoming premiere, the timers and saves of a
  stopped run (the 0.5 s timers through a stubbed `mp.add_timeout`),
  a timeout, a server error, 429, 404 and no connection, lookups failing
  on the connection, `t` on learnt ids, nothing learnt. Undoing each fix
  fails at least one check. In headless gamescope with real YouTube and
  `list_sort = date`: the menu opened before any date came stayed over
  the list in its own order while the feeds arrived, and closing it
  sorted the list with the cursor on the newest. The replay of `wobble
  3` through the Flatpak still ends `ok`, and a deleted trace fails the
  step with its message about 5 s in. The owner tried the test build on
  a Deck before v0.10.3.

## D102. Back from a video: the library after the refresh switch

- **Reported** (a user, Deck OLED, relayed by the owner): leaving a
  video, the library shows, then the screen goes black for about a
  second, which looks like a fault. The user guessed the refresh rate
  going back, and asked for the black to come before the library.
- **Cause:** the idle handler gave the rate back (`display:restore()`,
  `set 0` or the rate from before) and drew the library at once.
  gamescope switches only once the rate asked for has been steady for
  600 ms, so the switch, which blanks the OLED's screen (as D70 already
  assumed), came after the library was on screen.
- **Now:** when the rate really changes (`restore_plan`: the rate in
  effect, the request or what gamescope said it is at, differs from the
  one going back) and the device is a Deck OLED (`switch_blanks()`), the
  library gets ready at once (listing, cursor on the video just left)
  but is drawn only after 1.2 s (`RETURN_DARK` in main.lua,
  `browser:show(select, dark)` / `reveal()`), with the screen dark, past
  the 0.6 s where the switch starts. Drawn while the screen is off, it
  shows when it comes back: one dark moment, then the library, no flash
  in between. The time to the library is about what it was (the black
  was there anyway); only if the switch is over in less than 1.2 s does
  it come a little later. A video starting meanwhile cancels the wait.
- **A button during the wait** shows the library and does what it does
  there (Down moves to the next episode, A plays). The first version
  only showed the library; the owner preferred not losing quick
  presses: the cursor is where the user left it, so acting on a screen
  not drawn yet surprises no one, and it is what happened before, when
  the library showed at once. Being ready at once also means a press
  never waits for the listing more than it did before.
- **Toasts aren't held** (e.g. a download finishing in that second): one
  would show on the dark screen and blank with the switch, as the
  whole library did before; rare, and not worth holding them too.
- **Refresh matching untouched:** the same requests at the same moments;
  only the library's drawing waits, and `restore()` says whether the
  rate changes. A 30 fps video on the OLED's native 90 Hz, a request
  gamescope turned down where its answer is readable, matching off, an
  external screen: no switch, no wait.
- **Only the Deck OLED:** the report is from one, and the black is a
  property of the panel's switch. On a Deck LCD the switch is not known
  to blank the screen; waiting there would add a dark second for
  nothing, so it keeps showing the library at once unless a test shows
  the same black.
- **Not done:** asking for the rate earlier (when B is pressed, before
  unloading) gains a few milliseconds of the 600 and still switches
  under the library; knowing when the switch is over isn't possible on
  a Deck (gamescope's feedback is only on Steam's X server, D31).
- **Tested:** unit tests (`restore_plan`: back to native or to the rate
  chosen in Steam, no change, the rate before unknown; `switch_blanks`
  per device). In headless gamescope with forced rates (`RATES=`) and
  `DEVICE=`: like a Deck OLED (two Xwayland servers, so the answer is
  unreadable), the screen was dark 0.4 s after stopping a video and the
  library there at 1.6 s; Down 0.3 s after stopping showed it at once
  with the cursor on the next video; a Deck LCD, and a request gamescope
  turned down (readable answer), showed it at once. Unit tests: nothing
  drawn while dark, drawn once when revealed. The black itself can only
  be seen on a Deck OLED: the owner tried the first test build there
  (the exit looked right) and then reported the same black when a video
  opens: D103.

## D103. Opening a video: dark and paused during the refresh switch

- **Reported** (the owner, Deck OLED, trying D102's test build): opening
  a video that changes the refresh rate (e.g. 90 to 60 Hz), the screen
  goes blank a split second after the video shows. It has been so since
  refresh matching (D31): the request is sent at file-loaded, gamescope
  switches 0.6 s later, and the video keeps playing while the screen is
  dark, so about a second of it is lost too.
- **Now**, on a Deck OLED (`switch_blanks()`, as in D102) when the
  request changes the rate (`match()` returns it as a second value: the
  rate asked for against `rate_in_effect()`, the one requested before
  or, after a restore, the one given back): the video opens paused under
  a black layer above everything (z 70: video, controls, toasts) for the
  same 1.2 s as D102, then plays. One dark moment, then the video from
  where it started; nothing plays unseen. A video already paused stays
  paused.
- **No first frame before the black:** mpv shows frames without waiting
  for the script's file-loaded handler (in headless gamescope, the first
  frame was on screen 0.15 s after A). So the layer goes up earlier, in
  the `on_preloaded` hook (the file is open, no decoder yet), whenever a
  switch may follow (Deck OLED, matching possible and on), and comes off
  at file-loaded when the rate doesn't change. The slow part of opening
  (a server's answer, yt-dlp) comes before that hook, so "Opening…"
  still shows; a local file opens dark for the few milliseconds it
  takes, as before.
- **A button during the wait** ends it and does what it does, as in
  D102: A pauses, a seek seeks, and B does what it does at any video's
  start: it closes the controls first (shown for 4 s at every start),
  then stops (corrected in D104).
- **Not a user's pause:** the pause observer saves progress and reports
  "paused" to Plex or Jellyfin on a pause; it skips that while the wait
  is on (`state.opening_wait`), so a server doesn't see every video
  start paused. The unpause at the end goes through the observer as
  usual (keep-awake on, the controls' timer re-armed; `reassert()` does
  nothing while the request is being checked, D104).
- **The wait ends** by its timer, a button, the next file starting or
  the file ending (each unpauses if the wait paused it, so a pause can't
  carry over to the next file).
- **Refresh matching untouched:** the same requests at the same moments;
  `match()` only also says whether the rate changes. Not covered: the
  rate set again when deinterlacing doubles it (D69, a second switch a
  moment later on old interlaced video), the matching switch in the
  Video menu. (A video with no frame rate going back to native: covered
  since D104.) Assumed:
  with the rate before unknown (game mode), the display was at its
  highest rate, as `restore()` leaves it; a Deck set to 60 Hz in Steam
  opening a 60 fps video gets a dark second it didn't need.
- **Tested:** unit tests (`rate_in_effect`). In headless gamescope with
  `RATES=48,50,60,90` and `DEVICE=deck-oled` (two Xwayland servers),
  opening a 25 fps film: black right after A (0.05, 0.15 and 0.3 s),
  paused at 0.04 s, then playing; A during the wait: shown paused at
  0:00; reopening it from D102's wait after leaving: dark, then
  playing. A Deck LCD, and `RATES=48,50` (50 Hz already in effect): it
  plays at once. The owner tried the second test build on a Deck OLED:
  it works (opening and leaving).

## D104. Eighteenth audit (ISSUES.md Part XVIII): D102/D103 and refresh matching

An audit of D102/D103 and of refresh matching on every target (Deck OLED
and LCD, docked or not, Steam Machine, desktop PCs). As asked by the
owner: functionality and stability first; what would add timing guesses
or change the helper's requests on hardware we can't test is declined.

- **1.1 `reassert()` after the opening wait:** solved in `reassert()`
  rather than with a flag in main.lua: it does nothing while `verify()`
  is pending (a request sent less than 2 s ago, which nothing can have
  undone yet). The end of the opening wait no longer re-sends the rate
  or pushes `verify()` (and `display-fps-override`) back by 1.2 s; a
  flag set before unpausing could have been left behind by a pause
  change mpv merged with A pressed at that moment.
- **1.2 B and toasts during the wait:** a toast during the wait (the
  last one: "Resumed at", "Skipped intro") is kept and shown when the
  wait ends by itself, for its full time. When a button ends the wait,
  it is dropped: B would otherwise spend its press closing it. B then
  does what it does at any video's start: closes the controls (shown for
  4 s at every start), then stops. Making B stop at once during the wait
  would make one second behave differently from the rest of the start;
  D103's "B stops" was wrong and is corrected.
- **1.3 `match()` going back to native** (no frame rate, or a display
  of one rate): returns `nil, self:restore()`, so the switch back is
  hidden too. The black layer is redrawn on a resize while it is up.
  Declined: a video opened within the 0.6 s gamescope waits after the
  last one was left (only by pressing A almost at once in D102's wait)
  may get a dark second it doesn't need or miss one; knowing that would
  take tracking gamescope's pending switch by time.
- **2.1 64 rates in the helper:** 1024 now, every integer rate up to
  the 1000 Hz `set` accepts. The Decks fit in 64 (21 and 46 rates);
  other gamescope handhelds with wider ranges (e.g. 48–120 Hz) lost
  their highest rates.
- **2.2 Docked Deck OLED:** the black layer goes up only where the last
  match found two rates or more (`may_switch()`), so docked to a screen
  of one rate it no longer goes up for a few milliseconds per video.
  Not gated on `internal`: an external screen that does switch rates
  goes through a mode change, which blanks it too. Declined: resetting
  `original_hz` / `max_hz` when the connector changes (it needs an
  external display that lists rates; in game mode `restore()` asks for
  native anyway; only the dark wait's decision can be off), and
  restoring both displays after docking during a video (rare; it would
  change the helper's requests to a display not in use, which can't be
  tested here; the next video started undocked asks for its own rate
  and gives the panel back).
- **2.3 VRR and the menu row:** declined. gamescope lists no rates for
  the external screens seen so far (the owner's Steam Machine on a VRR
  TV: no switching, as designed), and `refresh_rates` in config.ini is
  the user's own choice. *Match refresh rate* stays in the Video menu
  on such screens: harmless (switching it on says there is no better
  rate); hiding it by display can come later if wanted.
- **2.4 Same-rate episodes:** `display-fps-override` goes to 0 only when
  the rate asked for changes, after `set` worked; the next episode at
  the same rate keeps it, and a failed `set` leaves it with the rate
  still asked for. Declined: skipping `info` for a video with no frame
  rate (a few milliseconds), merging `info` and `set`.
- **2.5:** an empty `GAMESCOPE_WAYLAND_DISPLAY` is not gamescope (as in
  the launcher and the helper); the X11 read accepts only a 32-bit
  value; gamescope's answer also redraws the info panel (its Display
  row), also while paused.
- **Tested:** unit tests with the helper and timers stubbed (game mode,
  answer unreadable): 24 fps from 90 Hz is a switch; the next episode
  at 48 Hz isn't and keeps `display-fps-override`; `reassert()` waits
  for `verify()`; no frame rate goes back to native as a switch, once;
  a new rate sets the override to 0; a single-rate screen makes
  `may_switch()` false. Undoing each fix fails a check. In headless
  gamescope (`DEVICE=deck-oled`, `RATES=48,50,60,90`): no second
  request after the opening wait; "Resumed at" shown after it (an
  external open of a video with a resume point); B during the wait:
  the video plays without its controls, a second B stops. The owner
  tried the test build on a Deck OLED before v0.10.4.

## D105. Partly watched shows and seasons

- **Problem** (a user): a fully watched show or season gets a green check
  (D94), a partly watched one nothing. They asked for a grey pill.
- **Choice:** a Plex or Jellyfin show or season with some, not all, of
  its episodes watched shows "4 of 15" and a bar before the chevron, the
  bar an in-progress video shows (110 px, accent fill). Counts rather than
  a plain pill: the same space says how far along, and it reads like the
  episode rows inside. Grey text and track, so the check of a finished
  one still stands out; white when selected, like the other statuses.
- **Where the counts come from:** Plex's show and season listings already
  carry `leafCount` and `viewedLeafCount` (the check used them);
  `folder_state(md)` also returns `{seen, total}`. Jellyfin has
  `UserData.UnplayedItemCount` but no total unless asked:
  `RecursiveItemCount` joins the `Fields` of the `items` and `seasons`
  listings (`FIELDS_FOLDERS`); episode listings are unchanged. On the
  owner's test server the listings took the same time with it.
  `PlayedPercentage` comes without it, but gives no count. No new
  requests on either server; the counts are as fresh as the listing,
  which is fetched each time it shows (back from an episode included).
- **Rules:** nothing when no episode is finished (a started one doesn't
  count, as on the servers), the check when all are (Jellyfin: also
  `Played`), counts in between; missing or odd numbers show nothing, as
  before. Marks (D94) still leave `{watched}` or nothing, and the
  folder menu already offers both marks for anything not fully watched.
- **Left out:** folders on this device and on network shares, DLNA
  containers and lists of online videos. Their watched state is per
  video (resume.json), so a count would mean listing every folder inside
  whenever a listing shows; network folders are never walked for that
  (D64). Local folders could follow if asked for.
- **Patch release (v0.10.5):** display only, plus one field in Jellyfin
  listings; no settings, no new requests, nothing stored.
- **Tested:** unit tests for both `folder_state` (some, all, none,
  missing counts, Jellyfin without the field), Plex and Jellyfin entries
  and the Jellyfin listing paths. In headless gamescope against the
  owner's Plex and Jellyfin test servers, read-only: lists of shows and
  of seasons at 1280×800 and 3840×2160, rows selected and not, also in
  the Flatpak. The owner tried the test build on a Deck.

## D106. mpv 0.42 and libplacebo 7.387: tried, staying on 0.41

- **Why tried:** mpv 0.42 waited for a 0.42.1 (v0.9.0), which isn't
  coming: mpv makes bug-fix releases only for severe bugs, and
  `release/0.42` had nothing past the tag. The owner chose to move to it,
  with its new libcurl network backend, as v0.11.0 (2026-12-06; the
  Flatpak repository, D81, moved to v0.12.0). Two test builds were
  compared with v0.10.6 in headless gamescope and tried on the owner's
  Deck.
- **Decision (owner, 2026-12-06):** stay on mpv 0.41.0 and libplacebo
  7.360.1, and look again at mpv 0.43 (2027). Nothing in 0.42 is worth
  the work: keeping 0.41's picture would take a patch for game mode,
  several per-video overrides and a fix still unknown (below), each to
  maintain. v0.11.0 is left open.
- **Game mode showed nothing.** The first build opened its window under
  Steam's game mode on a Deck OLED and never drew the library (Desktop
  Mode worked; a nested gamescope failed the same way). mpv 0.42 asks
  libplacebo for `VK_KHR_internally_synchronized_queues` when FFmpeg
  knows queue flags (libavutil 60.32), and libplacebo then creates every
  queue with `VK_DEVICE_QUEUE_CREATE_INTERNALLY_SYNCHRONIZED_BIT_KHR`.
  gamescope's WSI layer (needed for HDR) records the device's queues
  with `vkGetDeviceQueue`, which has no flags, and Mesa's drivers (RADV
  since Mesa 26.1) answer `VK_NULL_HANDLE` for a queue created with
  flags, as the specification says: gamescope issue 2261, open; other
  libplacebo players fail the same way. NVIDIA's driver returns the
  queue anyway and lavapipe doesn't offer the feature, so the dev PC
  never showed it. The second build fixed it with a patch to mpv's
  `video/out/vulkan/context.c`: both `#if defined(VK_KHR_internally_synchronized_queues) …`
  blocks (the extension name and the feature) made `#if 0`, so
  libplacebo keeps its own queue locks as with 0.41 (hardware decoding
  through Vulkan played fine with it). Needed until gamescope's layer
  uses `vkGetDeviceQueue2` and that reaches the Flatpak extension
  `org.freedesktop.Platform.VulkanLayer.gamescope`.
- **HDR on an HDR screen is no longer passed through.** The owner saw a
  phone video flicker and HDR videos with raised blacks (*HDR mapping:
  Display*, Deck OLED). Measured on gamescope's HDR captures (AVIF, the
  PQ signal) of the same frames, v0.10.6 against the test build (Deck
  OLED profile); mpv's own screenshots are tone-mapped to SDR and had
  shown none of it. Four changes, where 0.41 drew no tone or gamut map:
  1. *Per-frame HDR10+ peaks steer the tone map again.* libplacebo now
     raises the tone map's input peak to the frame's HDR10+ `scene_max`
     whatever `tone_map_metadata` says, so D71's setting no longer
     protects. D71's phone video was tone-mapped frame by frame
     (1232 → 1047 nits, with a "dynamic target" exposure): 10–15 %
     darker, with jumps of up to 7 % between near-identical frames.
     `vf=format:hdr10plus=no` stops it.
  2. *A mastering black floor lifts the picture.* With 0.005 nits as
     the mastering display's black (common in films; the phone records
     it), everything below about 1000 nits comes out lighter: 0.3 nits
     shows as 0.4, 3 as 3.6, 50 as 54. 0.41 gave the same picture for
     0.0001 and 0.005. Cause not found (not the linearization, no tone
     or gamut pass runs); `target-contrast=inf` crushes the shadows a
     little instead.
  3. *HDR is downscaled in linear light again* (libplacebo 0758cbe0
     reverted its HDR exception): textured dark areas come out lighter.
     Every video is downscaled on a Deck. `linear-downscaling=no` while
     an HDR video plays stops it (it also turns off sigmoid upscaling,
     so not for SDR).
  4. *A gamut map on nearly every HDR10 film.* libplacebo now maps from
     the mastering display's primaries; P3's red lies just outside
     BT.2020 and the target's copy is clipped into it, so the two never
     match and a perceptual gamut map runs, changing saturated colours
     and lifting near-blacks a little. `gamut-mapping-mode=clip` stops
     it.
  With 1, 3 and 4 set, an HDR10 test file matched v0.10.6 pixel for
  pixel; 2 remained.
- **SDR screens** (Deck LCD, HDR off, SDR TVs): libplacebo's new tone
  mapping (per cone channel with a film response, a soft clip at the
  mastering peak, the dynamic target) darkened phone footage's mid-tones
  by about 10 % in two of three frames and made saturated BT.2020 test
  bars much paler; HLG the same.
- **Worked as before:** streams through libcurl (Plex with its token
  header, Jellyfin, DLNA, online lists, YouTube; external subtitles a
  server sends as `text/html`), `tls-verify` on by default, the looks,
  deinterlacing, the D103 wait, resume, the audio filters, subtitles,
  the gamepad traces. HDR10+ scene peaks are read as the standard says
  (D71's phone video: 993 nits instead of 2040), which only *Display,
  per scene* uses.
- **Build notes for the next attempt:** the stick patch (D97) needs one
  context line (upstream dropped `controller &&` from a check in
  `remove_gamepad()`); libplacebo 7.387 is 0.42's minimum; set the new
  `auto` options explicitly (`-Dlibcurl=enabled` if wanted; `dvda`,
  `subrandr`, `amf` disabled); `ytdl_hook-all_formats=no` in `mpv.conf`
  (0.42 made `yes` the default: every format a track, qualities as
  editions, which the Audio menu, D86 and D89 don't expect); its
  right-click menu is already off (`input-builtin-bindings=no`,
  `load-context-menu=no`).
- **Kept:** `HWDEC=` and `LAVAPIPE=1` in `tools/headless-run.sh`, for when
  other jobs fill the dev PC's GPU (CPU rendering with the runtime's
  lavapipe, `--gpu-sw`), and the comparison method in DEVELOPMENT §5.

## D107. Playback speed on the right stick and R3

2026-12-08, asked for by a user: buttons for speed ±0.1 and one to switch
between normal speed and the last one set; ideally, buttons of one's own
choice.

- **Decision:** during a video, right stick ↑ / ↓ changes the speed by 0.1
  and R3 switches between 1× and the last other speed
  (`speed_up`, `speed_down`, `speed_toggle` in `input.lua`). They were the
  only free controls every gamepad has.
- **One flick, one step:** the actions don't repeat while held, and R3 does
  nothing until a speed was set, against accidents: some Steam layouts make
  the right trackpad act as the right stick, where a resting thumb counts.
  In the library and menus they do nothing at all (`input.PLAYBACK_ONLY`:
  not even ending the dark waits of D102 / D103).
- **"Last speed"** is the last value other than 1×, however it was set
  (an observer of mpv's `speed`: stick, menu, a user's `mpv.conf`), kept
  until the app closes. Stepping down to 1× leaves 1.1× as the last one.
- **Speed still carries over** to the next videos, as before (good for
  series and lectures), but now shows: a toast on each change and a badge
  next to the others while it isn't 1×.
- **0.1 steps everywhere:** the menu's *Speed* row too (0.25 before), from
  0.3× to 3×, on tenths (`speed_step`: 1.25 goes to 1.3 or 1.2), so 1× is
  always hit exactly.
- **No hint in the playback bar:** it is full at 1280×800 and lists neither
  volume nor chapters either. *Controls* and the README have them.
- **No remapping in the app:** it would need a screen to capture buttons,
  conflict handling, a way out of a bad mapping, and hint bars and help
  that follow it. Steam Input already remaps per app, so the actions also
  have keyboard keys (`]`, `[`, `\`) for the back buttons and trackpads,
  which mpv has no key names for.
- **Known:** with audio passthrough mpv drops pieces of the compressed
  sound at other speeds, as it did from the menu.
- **Checked:** headless gamescope and the Flatpak, with a virtual
  controller (`tools/gamepad-trace.py` kinds `speed` and `r3`); the owner
  tried the test build on a Deck.

## D108. Motion: pictures in between, by a shader of our own

2026-12-21, asked for by the owner: less stutter in 24-30 fps video (it
shows most on an OLED), up to the "soap opera" look, off by default.
The owner's reference for the feature: RTINGS' video
[Why Modern TVs NEED the Soap Opera Effect](https://www.youtube.com/watch?v=SKn0oi7CG_Y).
Released in v0.11.0 after four test builds on the owner's Deck. How the
shader works, pass by pass: [MOTION](MOTION.md).

- **Choices:** *Motion* in the Video menu: Off / Blend / Light / Medium /
  Full. *Blend* mixes two frames (ghosting instead of stutter, no search).
  The others follow what moves; the strength is how far the picture in
  between goes: 40 %, 70 % or all of its way. Remembered per movie or
  season (`video-settings.json`), default `[display] motion = off`.
- **Two parts.** An FFmpeg graph (`split`, `setpts`, `interleave`) hands
  mpv every frame two or three times; `shaders/dvp-motion.glsl` recognizes
  the repeats and draws all but the last part of the way. The graph changes
  timestamps only, so hardware frames stay on the GPU. The copies come
  *early* and the last one at the frame's own time: the sound stays in
  sync, with no delay to compensate.
- **How many:** three where the screen's rate is a multiple of three times
  the video's (24 fps at 72 Hz, 30 at 90), else two. Refresh matching is
  unchanged: it already picks 48, 50 and 60 Hz.
- **When not:** videos above 31 fps, interlaced ones shown at a frame per
  field, or below 8 (the row says so); while the speed leaves no room on
  the screen (24 fps at 1.5x on 48 Hz: the row says so, and it comes back
  at normal speed); pictures larger than 4K.
- **On the scaled picture** (`SCALED`): a 4K file costs what a 720p one
  does, black bars, subtitles and the interface are never touched, and
  grain and CRT lines, which run after it, are drawn anew on every picture.
- **The search** runs once per video frame on copies 320 pixels wide:
  symmetric block matching from 1/8 size to full, starting also from the
  last frame's motion and from none. What was needed for clean pictures:
  - *Texture both frames share lowers a match's cost.* Without it things
    vanished over plain backgrounds, which match themselves on both sides.
    Texture in only one of them must not count: it left ghosts.
  - *More red and blue in the small copies* than brightness has: a blue bar
    on a grey-blue wall was invisible to the search.
  - *One brightness gain for the whole frame*, for fades and flashes.
    Forgiving brightness per block matched black with orange.
  - *Spreading:* each block also tries the motions 12 and 32 small pixels
    away. Thin things (window bars) kept a wrong motion without it.
- **Edges** (after the first test build, whose edges the owner found
  distracting): where motions around differ, each pixel weighs up to 14 of
  them, and none, by a small patch at the screen's size plus the search's
  own block test. One pixel's difference alone gave ragged outlines and
  holes. Elsewhere one motion is enough, so the cost follows the edges.
- **Things from nowhere** (after the second test build: torn pieces between
  a head and the black bar above it, and at other high-contrast edges). A
  dark place with something bright on both sides, or the other way round,
  matched the two and showed one that passed through: a piece of light in
  a dark head. A block, and a pixel at an edge, now pays for a motion whose
  ends are both already explained by a motion of their own that matches
  (`spoken()`).
- **Where nothing found is right** (blocks whose neighbours agree with none
  of the motions, or that match badly) the picture fades to a plain blend:
  a soft ghost for a frame instead of torn pieces. The choice between
  motions is softer too (`SHARP`).
- **Black bars encoded in the video** are part of the scaled picture. Their
  still, sharp edge drew the blocks beside it. The shader finds them (64
  points of every row and column), continues the picture's border over them
  in the small copies, and takes nothing from beyond the border. The area
  grows at once and shrinks only after about 2 s, so a dark scene isn't
  taken for a bar.
- **Cuts** show the real frame: found by motion vectors in disorder (0.37
  or more at real cuts, 0.1 or less in motion, 0.17 in heavy grain;
  limit 0.28) or by the mismatch.
- **Dropped repeats** don't matter: a frame that was never kept isn't used.
- **Info panel:** *Motion*, and *GPU time* per picture (average, peak, the
  time there is, Motion's part), read from mpv only while it is open.
  Dropped frames with Motion on suggest turning it off.

**Results** (dev PC, RTX 4090; SSIM of rebuilt frames against the real
ones, 60 frames from ten passages of 60 fps phone video, screen content and
a test card, 1080p scaled to 720 lines; moving objects: a drawn set):

| | Camera and screen | Objects, plain | Objects, photo |
|---|---|---|---|
| Frame repeated | 0.893 | | |
| Blend | 0.909 | 0.972 | 0.966 |
| Full, first test build | 0.973 | 0.995 | 0.991 |
| Full, second test build | 0.977 | 0.996 | 0.993 |

SSIM hardly sees edges, so the second build was tuned on wrong pixels: per
thousand, those more than 20 of 255 off with a pixel's shift allowed.
*Figures* are drawn: irregular shapes with something thin beside them, in
front of moving photos.

| | Camera and screen | Boxes | Figures | Figures, HDR10 (over 12) |
|---|---|---|---|---|
| Blend | 22.8 | 29.4 | 51.8 | |
| Full, first test build | 3.08 | 1.95 | 4.13 | 6.6 |
| Full, second test build | 2.32 | 1.13 | 2.58 | 4.2 |
| Full, third test build | 2.58 | 1.37 | 2.64 | 4.6 |

The third build was tuned on a real film in HDR (two copies, one with
black bars in the picture; 40 passages each), because the drawn scenes
didn't show what the owner saw. Its measure is *invented edges*: per
million pixels, those with an edge stronger than any near them in both real
frames. It gives up a little on the scenes above, where the plain blend is
farther from the truth than a good guess, for far fewer torn pieces:

| | With bars | 60 lines below the bar | Without bars |
|---|---|---|---|
| Second test build | 86 | 138 | 44 |
| Third test build | 8 | 4 | 8 |

**GPU time.** On the owner's Deck, first test build, a 4K HEVC HDR film at
24 fps: 9.2 ms per picture, peak 11.3, of the 20.9 there are; Motion 1.5 of
it, and power use "seems ok". With the second build Motion took
around 2.6 ms there. The third "seems to work better" (the owner; its
cost there not noted): on the dev PC
(RTX 4090, 1280x800) Motion took 0.19, 0.23 and 0.26 ms in the three builds
(1.0 at 4K).

Tried and dropped: comparing 13 points per block instead of 9 (no better),
one refinement step less (SSIM -0.002), blending where a block matches
badly (no effect), a copy of the motion field in an ordinary texture (no
faster). For the edges: a search on 640 pixels (more errors at first, no
better with spreading, four times the work), a second round of spreading
(worse on camera video), taking hidden background from the one frame that
shows it (no gain: which way to look is ambiguous with two frames),
preferring motions unlike those around (worse). For the torn pieces: fading
to the blend by how badly each pixel's choice matches (it speckles), and an
earlier fade (fewer pieces, but soft pictures where Motion did well).

**Checked in headless gamescope:** 23.976, 24, 25 and 30 fps, uneven frame
times, 4K, HDR10, portrait, hardware and software decoding, 48, 50, 60, 72
and 120 Hz; seeking, pausing, stepping, speed, end of file, the next video
at another rate, `display_resample`; Fit, Fill, Stretch, Crop, with CRT,
grain and clean-up at once; remembered per folder. Positions of the
pictures in between were measured on gamescope's output with a moving box
(16 of 32 pixels; 11 and 22 for three; 7 for Light).

The installed Flatpak was tried the same way with 25 fps SDR and HDR10
video. A few frames (up to 9) can drop once, when the shader starts.

**Known limits:** repeated patterns (letters in fast text, fences) can
break up in fast motion; the edge of something moving fast may be torn,
and very fast or blurred movement (a hand, cloth) shows as a soft ghost;
the picture starts to change half a frame before the video's own time;
more battery.

## D109. Nineteenth audit (ISSUES.md Part XIX): Motion

2026-12-21, of the third test build. Each claim was tested before it was
taken or declined.

- **Blend did nothing** since the second test build (the first one was
  right): its pass read a texture that is only made when motion is searched,
  so mpv left the pass out, silently. It is a pass of its own now, and skips
  the bars and the search. The scores in D108 were of a working one. The
  playback test only looked at frame rates; positions on gamescope's output
  are now checked for *Blend* too.
- **What values the shader gets** (measured with a grey of code 0.42): HDR
  is PQ-coded always; SDR is linear when mpv scales it and coded when not.
  The audit took HDR for linear. In truth SDR was the wrong one: the bars'
  limit of 0.02 meant a dark grey, so a dark border of a scaled SDR scene
  lost its motion after 2 s. `coded()` undoes BT.1886 at 1000:1, as mpv
  does it; the shader is told whether the video is HDR (`dvp_motion_hdr`)
  and sees for itself whether it was scaled. Comparing coded values as they
  are (they were compressed once more before) also scored a little better.
- **The picture's area** is the whole picture when less than a third is
  left (a dot on black). **Another size** (Picture mode, window) starts
  over: kept frames had the old one.
- **Uneven frame times:** two frames closer than half a frame came out in
  the wrong order. Copies are early by a part of the gap there is.
- **Above 4K** Motion is off, and the row says so.
- **GPU:** *edges* skips real frames. `discard`, skipping repeated
  candidates and skipping the middle of the search were tried and gained
  nothing or lost. Declined: scores kept per small pixel (coarser edges),
  gathering atomics per group (7 us here, no gain that can be shown).
- **Known:** on a fixed 120 Hz screen without VRR, 48 pictures a second
  come 2 and 3 refreshes apart.

| | Camera (scaled) | Boxes | Figures | Film: wrong | Film: invented edges |
|---|---|---|---|---|---|
| Third test build | 2.58 | 1.37 | 2.64 | 4.46 / 6.70 | 8 / 8 |
| Fourth | 2.56 | 1.24 | 2.67 | 4.41 / 6.60 | 7 / 6 |

(Film: with bars / without.) GPU time is the same within the measurement:
0.27 ms at 1280x800, 1.1 at 4K; *Blend* 0.11.

The fourth build works on the owner's Deck. Found while documenting it for
the release: *Blend* showed black for a picture more than three times as
tall as wide, which has no small copy, so its phase stays 0. It now shows
the video as it is. Also checked: with Motion off, screenshots of an SDR
and an HDR10 clip are identical to v0.10.8's, bit for bit.

## D110. Rendering quality: in the menu, and Balanced on a battery

2026-12-21. The owner's laptop (Ryzen 5 5600U) dropped many frames with
Motion on *Full*: a 4K HDR film shown in SDR at 1080p took 29 ms per picture
of the 21 there are, and Motion was only 5 of them. The rest was mpv's own
rendering with the *high* profile, which `auto` chose for everything that
isn't a Deck. Motion makes it run twice as often.

Measured on the dev PC (4K HDR10 to SDR, 1920x1080, without Motion's
passes): *high* 0.55 ms per picture, *balanced* 0.25. Most of the difference
is the polar scaler (`ewa_lanczossharp`) for the colour planes; tone mapping
costs little.

- **`auto` is *balanced* on any device with a battery.** Linux says so
  reliably (`/sys/class/power_supply`, readable in the Flatpak): type
  `Battery`, not of scope `Device` (controllers, mice), not an empty slot.
  A gaming laptop could do more; it saves power there, and the menu has
  *High*. The case type (DMI) was left out: makers fill it in as they like,
  and a wrong one would lower the quality of a TV box.
- **Weak devices without a battery** aren't detected: see ROADMAP
  (*Rendering quality that lowers itself*).
- **In the Video menu**, against "no settings screens": it is the way out
  when frames drop, and has to be tried while watching. For the device, not
  per movie: it depends on the hardware. Kept in `device-settings.json`
  (`[playback] remember_settings` applies); `config.ini`'s value is the
  default, and choosing it again forgets the menu's.
- **Switching while playing.** A profile only sets its own options:
  *balanced* after *high* kept high's scaler. So the options any of the
  profiles sets are noted before the first one (the names come from mpv's
  `profile-list`, so an mpv upgrade can't leave one out), put back, and the
  new profile applied. HDR's *App* mapping sets `hdr-compute-peak` too and
  is applied again on top (`Hdr:rebase()`).
- `deband=no` left the *balanced* profile: it is mpv's default, it overrode
  a user's `mpv.conf`, and *Clean-up* owns the option during a video.
- **The hint** for dropped frames with Motion on suggests *Balanced* first
  where *High* is in use.

**Checked:** unit tests compare every switch between two profiles, and back,
with a fresh start. In headless gamescope: a battery simulated with a bind
mount, switching during HDR to SDR, in HDR output and with Motion on (no
drops), the choice after a restart. Pictures after a switch to *Balanced*
are identical to a run without a switch; to *High*, within 109 dB, which two
runs without any switch differ by too. The owner tried the test builds on
the laptop and on a Deck.

**GPU time's peak** (same test build): the panel added up each pass's own
peak. On the owner's Steam Machine (4K HDR, Motion on *Full*, 9 ms on
average) it stayed above the 20.9 ms there are, with no dropped frames.
Those peaks come from different pictures. mpv also gives every pass's last
256 times, so they are now added up picture by picture and the slowest sum
is shown. On the dev PC the old number was 4 to 23 % too high; more where
delays are irregular.

## D111. Twentieth audit (ISSUES.md Part XX): Rendering quality

2026-12-21, of v0.11.1's second test build.

- **Fixed:** from *Auto* to the quality it stands for (or back) no profile is
  applied, but HDR's choices were still told that the options below had
  changed. With HDR mapping *App* they took their own `hdr-compute-peak=yes`
  for the profile's value, and peak detection stayed on until the app
  closed. `Display:set_quality()` now says whether the profile changed, and
  `player:set_rendering()` does the rest only then.
- **Declined:** a fallback for times without samples (mpv has none), and
  counting only pictures that every pass has a sample of (missing ones can't
  make a picture look slower, and it would hide real slow ones).
- **Not bugs:** spaces in a `profile=` list (mpv refuses them too) and
  `profile-cond` among the options (it isn't there).

## D112. Effects: smooth gradients, sharpen, blurred bars (v0.12.0)

2026-12-22. Asked for by the owner after Motion ("picture polish"); all off
by default.

- **Menu:** a submenu, *Effects*, with these three and *Look*, *Grain* and
  *Clean-up* (D69), which made the Video menu scroll. The row says what is
  on. Kept in `dvp/looks.lua` and `looks.json` like those: per folder or
  show, as such videos usually share the need. Unlike them they work on HDR.
- **Smooth gradients** is mpv's `deband` with its default strength, on or
  off: at 1080p it hides the steps of a dark gradient encoded at 250 kb/s,
  so strengths would be one more choice for little. *Clean-up* sets the
  same option; both on, *Clean-up*'s number of passes counts.
- **Sharpen** is a shader of our own, `dvp-sharpen.glsl`, on the scaled
  picture: after Motion (which should search the picture as it is), before
  grain and the CRT lines. An unsharp mask of the brightness that can pass
  the neighbours' range by only 8 % (3 % for HDR), and ignores differences near 0.6 % of
  full scale (noise). AMD's CAS gave the idea; no code of it is used. mpv's
  own `sharpen` has neither limit. The first *Sharp* look of v0.8.0's test
  builds (D69) was turned down by the owner; this one is a choice of its
  own, with strengths. Neighbours are taken 0.7 video pixels away where the
  video is enlarged: next-door screen pixels hold nothing new there.
  SDR values are sharpened as coded: they arrive as linear light when
  scaled, except with the *Battery* quality, which scales as coded (the app
  tells the shader, D113).
- **Blurred bars** is mpv's `border-background=blur`; it blurs the finished
  picture, so HDR, looks and Motion need nothing special, and costs nothing
  without bars. The radius is 6 % of the screen's height, the same look on
  any screen. mpv can't dim them. Bars that are part of the video are
  picture to mpv: *Crop black bars* first. (A thin dark line it left next
  to a blur: D116.)
- **Measured** on the development PC (RTX 4090): with 4K 10-bit video at 4K
  and *High*, 0.93 ms per picture; smooth gradients +0.06, sharpen +0.15,
  blurred bars +0.01 (4:3 video). At 1280x800: about +0.02 for sharpen.
  Sharpen on a photo encoded at 540p, shown at 1280x800: differences between
  neighbouring pixels +10 to 20 %, faint noise +8 % at most. Not measured on
  a Deck.
- **Checked** in headless gamescope at 1280x800 and 4K, SDR and HDR: menus,
  pictures, subtitles over the bars, everything on with Motion at 4K (no
  drops), *Crop black bars* finds the same rectangle with them on, another
  video gets its own choices, and with all off again the picture is
  identical, pixel for pixel, to one never touched.

## D113. Twenty-first audit (ISSUES.md Part XXI): Effects

2026-12-22, of v0.12.0's first test build.

- **Fixed: linear or coded.** Sharpen was told how SDR values arrive from
  `linear-downscaling` alone: right for the app's three qualities, wrong for
  some `mpv.conf` files. The rule, read in mpv 0.41 and libplacebo 7.360 and
  probed in eight combinations: with `linear-downscaling` and
  `linear-upscaling` both off, never linear; else linear when scaled down,
  and when scaled up only with `sigmoid-upscaling`. (The audit's suggestion
  was another rule, wrong in three of the eight: `linear-upscaling` alone
  doesn't make upscaled video linear.) `Looks.linear_scaling()` gives
  `dvp_linear` to the shaders, which add whether the picture is scaled.
- **Fixed: Grain, CRT and Motion with *Battery* quality** (older than
  v0.12.0). They took scaled SDR for linear light, which *Battery* doesn't
  make. Grain was 25 % stronger in the mid-tones and the CRT look gave 17 %
  more light instead of 3 %; now they match *Balanced*. Grain and CRT use
  the same `dvp_linear`; Motion is told the values are coded when they never
  are linear. Other qualities: as before, the CRT look to the pixel.
- **Fixed: Sharpen on HDR.** 8 % past the neighbours is much more light in
  HDR's values than in SDR's, and SDR's white is a limit that HDR lacks: 3 %
  for HDR now, and nothing is pushed past the largest value there is.
- **Fixed:** going back from *Effects* rebuilds the *Video* menu
  (`Menu:close_top()`), and *Look*, *Grain* and *Clean-up* are not offered
  until it is known whether the video is SDR.
- **Done:** half the `pow()` calls in Sharpen (one per neighbour).
- **Declined:** BT.2020 weights for the brightness of HDR colours (the
  same amount is added to red, green and blue either way; the weights only
  steer how much), and hiding the overlap of *Smooth gradients* with
  *Clean-up*, which includes it: both are on, and each stays when the other
  is turned off.

## D114. Blurred bars says when the bars are in the video

(It crops them itself since D117; the rest stands.)

2026-12-22, after the owner's test of the second v0.12.0 build: with a film
whose black bars are encoded in the video, only the strips outside the video
were blurred.

- Turning *Blurred bars* on looks for such bars, with *Crop black bars*'
  detection (D42, D115), and suggests that mode. Nothing is looked for with
  a crop in place, nor when a video opens with the choice remembered.
- **Not done: cropping by itself.** Films that switch to a taller picture
  for some scenes would lose part of those, and the picture would change
  size without being asked to.
- Messages are centred beside an open side menu when they fit there
  (`Menu:free_center()`): this one covered the menu's first row.

## D115. Black bars are looked for at several moments of the video

2026-12-22. *Crop black bars* (D42) went by the frame shown. In two film
samples at five moments each, it was right at one of five with bars (dark
scene edges were cut at the sides too) and at three of five without any.

- A bar is dark in **every** picture: up to 14 single pictures across the
  video (`cropdetect.MOMENTS`), and for each side the fewest dark lines of
  all. It stops as soon as no side can be a bar, so most videos without bars
  take one to three. At least five are needed to say there are bars. A film
  with taller scenes isn't cropped if one of them is among the pictures.
  When cropping, the frame shown counts too. Both samples are right now.
- **A second mpv takes them** (`mpv/barscan.lua`, started by
  `dvp/barscan.lua`; no window, sound or config): it opens the address the
  player has open, yt-dlp's included, with the same headers, and seeks to
  key frames. Seeking in the player itself would interrupt the video;
  ffmpeg can't read mpv's addresses for video and audio apart. It decodes in
  software on one thread, reads nothing ahead and ends with the video.
- **Address and headers go through stdin**, never the command line: they
  can hold a token.
- The UI doesn't wait. A message and the Picture row say that it is
  looking; another choice, or the video's end, stops it. What was found is
  kept while the video plays, so the crop that the hint (D114) suggests is
  immediate.
- It ends after 30 s (D116) with what it has. Too few pictures, a failure or
  a live stream: the frame shown and what was seen decide, for the crop; the
  hint only says that it couldn't look.
- Measured on the development PC: 1.2 s for a local 720p HEVC sample with
  bars, 0.2 s without; about 4 s for a 4K HDR film from a media server on
  the LAN, no dropped frames. Not measured on a Deck.

## D116. Black bars, after the owner's test of the fourth v0.12.0 build

2026-12-22.

- **A thin dark line between the cropped picture and the blur.** The crop
  ended where the bar did (rounded towards the bar), and scaling mixes in the
  lines next to the edge: the outermost row was 120 instead of 144 in a flat
  grey 4K test. Bars are now rounded up to even and cropped two lines
  further (`cropdetect.INSET`); no line then, at 1280x800 and 4K, with
  *Battery*, *Balanced* and *High*. A crop remembered before keeps its line
  until chosen again.
- **The check started by *Blurred bars* failed once.** Not reproduced (five
  of five here, about 5 s each, most of it network). A check that failed or
  ran out of its 15 s was silent for the hint, while the crop fell back on
  the frame shown, so the likely cause is a slow start over Wi-Fi. Now: 30 s,
  a second try if it fails within 10 s, and a message if it couldn't look.
- **Messages off centre.** One shown beside a side menu (D114) stayed there
  after the menu closed. It is placed again when a menu opens or closes
  (`menu.on_change`).

## D117. Blurred bars crops the video's own black bars

2026-12-22. Replaces D114's hint: in the owner's test it read as a failure
("without actually cropping the video").

- Turning it on looks for the bars (D115) and crops them, as *Crop black
  bars* would, remembered the same way. Turning it off undoes that crop; one
  chosen by hand stays.
- D114's reason against it was a check of one frame. With pictures across
  the whole video, a film with taller scenes isn't cropped if one of them is
  among the pictures. A short one can still be missed: *Picture: Fit*.
- Most videos without bars aren't searched: a bar is dark in every frame,
  so if the frame shown has no dark edges there are none
  (`cropdetect.possible()`, also for *Crop black bars*).
- Only with *Fit*, and only what the check is sure of: without enough
  pictures it crops nothing and says that it couldn't look. Not when a video
  opens with the choice remembered: the crop is remembered too.

## D118. Keyboard hints and keys for laptops (v0.12.1)

2027-01-01. The owner also uses the app on a laptop. The Deck and the Steam
Machine stay the main use and must not change.

- **Hints follow what was used last**, outside game mode: key names after a
  keyboard key, buttons after a controller's. Media keys and the mouse say
  nothing. Kept in `controls.json`, so a laptop starts with the right ones.
- **Never on a Deck or in game mode.** Steam Input can put keyboard keys on
  back buttons (the README suggests it), and a Deck in desktop mode sends
  keys for its own buttons: following them would flip the hints.
  `[interface] button_hints` overrides all of it.
- **Keys:** the hints name S and A for subtitles and audio in a video (bound
  since v0.1). New: F (window or full screen; ignored in game mode), 0 and 9
  (volume, as in mpv), U (mute: M is the menu). Turning the volume up ends a
  mute, because a controller has no button for it, and a badge shows it. The
  window takes 75 % of the screen and keeps its size between videos; those
  options are only set when F is pressed.
- **Checked:** with controller hints, the library, its menu, the playback
  controls and menu are the same pixels as v0.12.0's at 1280x800 and 4K.
  Switching, F, volume and mute on a virtual X screen without gamescope.
- **Later:** mouse and touchpad (in the roadmap); typing to jump to a title
  (most letters are keys already).
