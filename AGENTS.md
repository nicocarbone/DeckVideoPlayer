# AGENTS.md: orientation for AI agents and new contributors

Deck Video Player is a controller-driven video player for the Steam Deck
and SteamOS game mode. It is **mpv plus a Lua UI drawn on mpv's OSD**,
shipped as a Flatpak. Read `docs/ARCHITECTURE.md` before changing anything
non-trivial.

## Where things are

| Need to change… | Look at |
|---|---|
| Library screen | `app/share/deckvideoplayer/mpv/scripts/deckplayer/dvp/browser.lua` |
| Playback overlay, track menus, info panel | `…/dvp/player.lua` |
| Choices remembered per movie or season | `…/dvp/memory.lua` (store, keys), `…/dvp/submemory.lua` (subtitles, D72), `…/dvp/videomemory.lua` (Picture, HDR, D73; online Quality per list, D89) |
| Menus/dialogs component | `…/dvp/menu.lua` |
| Drawing primitives, icons, button glyphs, theme | `…/dvp/ui.lua` |
| Hints: controller buttons or keyboard keys (D118) | `…/dvp/controls.lua`, `KEY_NAMES` in `…/dvp/ui.lua` |
| Button → action mapping | `…/dvp/input.lua`; stick and trigger keys come from mpv, patched in `packaging/flatpak/patches/mpv-gamepad-axes.patch` (D97) |
| Wiring, lifecycle, resume save/restore | `…/main.lua` |
| Settings schema | `…/dvp/config.lua` + `app/share/deckvideoplayer/config.ini` |
| HDR / refresh rate / device detection / Rendering quality (D110) | `…/dvp/display.lua`, `helper/dvp-gamescope-refresh.c` (D31), `app/share/deckvideoplayer/mpv/mpv.conf`, `app/bin/deckvideoplayer` |
| Folder listing, sources, sorting | `…/dvp/library.lua` |
| Plex (sign-in, servers, browse, playback, progress) | `…/dvp/plex.lua`, Plex parts of `…/dvp/browser.lua` and `…/main.lua`, `tools/plex-dev-account.py` |
| Jellyfin (discovery, Quick Connect, browse, playback, progress) | `…/dvp/jellyfin.lua`, `helper/dvp-discover.c`, Jellyfin parts of `…/dvp/browser.lua`, `tools/jellyfin-dev-account.py` (D55) |
| DLNA servers (SSDP discovery, ContentDirectory browsing) | `…/dvp/dlna.lua`, `helper/dvp-discover.c` (`--ssdp`), DLNA menus in `…/dvp/browser.lua`, `tools/mock-dlna.py` (D66) |
| Online videos (`.m3u` lists of links, yt-dlp, playlists, cookies, new videos from YouTube feeds, D99) | `…/dvp/online.lua`, yt-dlp transfers in `…/dvp/downloads.lua`, `ytdl` lines in `mpv.conf`, `tools/mock-online.py`, `scripts/update-yt-dlp.py` (D84) |
| Plex / Jellyfin behind one interface | `…/dvp/servers.lua` (router used by browser, main, player, subtitles, video info) |
| HTTP (curl) for all network features | `…/dvp/http.lua` |
| Headphone surround | `…/dvp/surround.lua`, `app/share/deckvideoplayer/hrtf/` (made by `tools/equalize-hrtf.py`, D48) |
| TV speaker mix (5.1/7.1 to stereo, clearer dialogue) | `…/dvp/tvmix.lua` (D75), rows in `player:audio_items()` |
| Motion (pictures in between, D108) | `…/dvp/motion.lua` (choices, when, the filter), `app/share/deckvideoplayer/mpv/shaders/dvp-motion.glsl` (the search and drawing; explained in `docs/MOTION.md`, keep both in step), set through `…/dvp/looks.lua` |
| About panel, version, build info | `…/dvp/about.lua`, `…/dvp/version.lua`, `scripts/build-info.sh` |
| Effects (Smooth gradients, Sharpen, Blurred bars, Look, Grain, Clean-up; D69, D112) | `…/dvp/looks.lua`, `app/share/deckvideoplayer/mpv/shaders/` |
| Black bars in the video (Crop black bars, Blurred bars; D115) | `…/dvp/cropdetect.lua`, `…/dvp/barscan.lua`, `app/share/deckvideoplayer/mpv/barscan.lua` (runs in a second mpv) |
| HDR choices (Video menu) | `…/dvp/hdr.lua` (D52), rows in `player:hdr_items()` |
| Video info panel (library) | `…/dvp/videoinfo.lua` (ffprobe / Plex / Jellyfin metadata, D50) |
| Downloads for offline playback, deleting local videos | `…/dvp/downloads.lua` (queue, curl transfers, Downloads menu), `download_info` in `…/dvp/plex.lua` / `…/dvp/jellyfin.lua`, `delete_refusal` / `delete_video` in `…/dvp/library.lua` (D60) |
| Online subtitles | `…/dvp/opensubtitles.lua` (API), `…/dvp/subdownload.lua` (menu, storage), `tools/mock-opensubtitles.py` |
| Flatpak build | `packaging/flatpak/io.github.nicocarbone.DeckVideoPlayer.yml`, `scripts/build-flatpak.sh` |
| Steam integration | `scripts/install-steamos.sh`, `scripts/steam_shortcut.py`, `packaging/steam/` |

Full per-module API: `docs/CODE_REFERENCE.md`. Reasons behind each design
choice: `docs/DECISIONS.md` (add an entry when you make a new one). What
comes next: `docs/ROADMAP.md`.

## Commands

```sh
tests/run.sh                                   # unit tests (must stay green)
tools/make-test-media.sh                       # once: synthetic library in .dev/
tools/headless-run.sh -- gshot:/tmp/lib.png    # run in headless gamescope + screenshot
HDR=1 DEVICE=deck-oled tools/headless-run.sh -- key:DOWN key:DOWN key:DOWN key:ENTER sleep:2 key:i shot:/tmp/i.png
scripts/dev-run.sh --window --media .dev/test-media/Videos   # interactive, system mpv
scripts/build-flatpak.sh [--install]           # Flatpak bundle → dist/
MODE=flatpak tools/headless-run.sh -- …        # test the installed Flatpak
SURROUND=1 / OSMOCK=1 tools/headless-run.sh -- …   # v0.2 features (mock subtitle API)
tools/gamepad-trace.py wobble 3 > .dev/w.trace     # controller input (D97, Flatpak only):
GAMEPAD_TRACE=.dev/w.trace MODE=flatpak tools/headless-run.sh -- sleep:1 gamepad: gshot:/tmp/pad.png
LAVAPIPE=1 MODE=flatpak tools/headless-run.sh -- …   # GPU busy: render on the CPU (D106)
```

Visual changes: take screenshots with `tools/headless-run.sh` at 1280×800
**and** `W=3840 H=2160` and look at them before finishing.

## Rules of the codebase

- Lua must run on Lua 5.1, 5.2 and LuaJIT: no `goto`, `//`, `utf8`, integer
  division assumptions.
- No work while idle: layers redraw on change only; timers run only while
  the overlay/info panel is visible. Keep it that way (battery).
- Never put VO options (`vo`, `gpu-api`, `gpu-context`) in Lua; they must
  be in `mpv.conf` or the launcher.
- Every config key goes through `SCHEMA` in `config.lua`, the documented
  `config.ini` template and `docs/CONFIGURATION.md`.
- New pure logic gets unit tests: Lua in `tests/run.lua`, Python helpers in
  `tests/test_steam_shortcut.py`, the mpv patch's stick logic in
  `tests/test_gamepad_axes.c` (all run by `tests/run.sh`).
- Keep the controls consistent: if you change a button, update the hint
  bars, `help()` in `main.lua`, README and `docs/DECISIONS.md` D10.
- Don't touch the user's real `~/.config/deckvideoplayer` or Steam files in
  tests: `dev-run.sh` and `headless-run.sh` use `.dev/`;
  `steam_shortcut.py` should be tested against a fake `HOME`.

## Current state (2027-01-01, v0.12.1)

- v0.1.0: local folders + removable media, resume, watched markers,
  refresh-rate matching, HDR passthrough, track menus, Flatpak + SteamOS
  installer + Steam artwork.
- External audit (`ISSUES.md`, by Gemini) reviewed and resolved on
  2026-10-23: fixes and declined items are recorded in DECISIONS D20–D26.
- Verified in headless/nested gamescope on a desktop (HDR10 swapchain
  switch, refresh property, VA-API, SDL gamepad enabled in the Flatpak).
- v0.1.0 released 2026-10-23 (tag `v0.1.0`, GitHub release built by CI)
  after a first test on a real Steam Deck by the owner. The full on-device
  checklist in `docs/DEVELOPMENT.md` §8 has not been formally completed.
- v0.2.0 released 2026-10-23 (tag `v0.2.0`): headphone surround (D27),
  OpenSubtitles downloads (D28–D30), refresh matching via gamescope_control
  (D31, confirmed on a Deck OLED), text scrolling (D32), SD card naming
  (D33), About panel (D34), second audit resolved (D35). Still open on a
  Deck: checklist items 11–12 (surround listening, real download).
- The repo is public: never commit API keys, tokens or passwords.
  OpenSubtitles keys are per user, in their `config.ini` (D29). Never
  commit details of the owner's Plex or Jellyfin servers either
  (addresses, names, library titles, ids, hashes from them): tests and
  docs use made-up data.
- v0.3.1 (D42): *Crop black bars* picture mode (`dvp/cropdetect.lua`),
  B dismisses the controls before stopping, *Recently played* on the
  start screen.
- v0.3.2 (D43): keep the screen awake while playing
  (`helper/dvp-keep-awake.c`, `dvp/keepawake.lua`): ScreenSaver inhibition
  verified on a Deck.
- v0.3.3–v0.3.5 (D44): CI builds the Flatpak on branch `stable` like
  `scripts/build-flatpak.sh` (releases up to v0.3.2 were `master`, which
  installed next to test builds); the installer removes other installed
  branches first and unpins the Steam shortcut (`steam_shortcut.py repair`). Keep both on `stable`.
- v0.3.6: fifth audit (Gemini, ISSUES.md Part V) reviewed and fixed in D45.
- Hardware tested informally by the owner (2026-10-24): Steam Deck OLED,
  Steam Deck LCD, DIY Steam Machine with official SteamOS (4K HDR VRR
  120 Hz TV; no refresh switching there, as designed). Docs describe this
  as light testing with no warranty; keep it that way.
- Every release gets a user-facing `CHANGELOG.md` section; CI publishes
  it as the GitHub release text (D41, `docs/DEVELOPMENT.md` §7).
- Adding or upgrading a Flatpak module: update `THIRD_PARTY_NOTICES.md`;
  `scripts/make-source-archive.py` picks the new pins up by itself (D36).
  mpv carries a patch (D97): on an upgrade it must still apply (or be
  dropped if mpv fixed its stick keys); replay the gamepad traces.
  Before trying mpv 0.42 or later again, read D106.
- v0.3.0 released 2026-10-24 (tag `v0.3.0`): Plex source (D37), QR
  sign-in and Plex subtitle downloads (D38), verified against the owner's
  server (local + remote address, 4K HDR10 direct play) and on a Deck. Third audit (ISSUES.md
  Part III) resolved in D39: https-only Plex, hardened curl, narrowed
  sandbox (Videos, Downloads, removable media; no whole home). Fourth
  audit (Gemini, Part IV) reviewed in D40.
  Testing against a real server: `tools/plex-dev-account.py`, read-only by
  default in `headless-run.sh` (never change the owner's watch history
  without `PLEX_WRITE=1`). Never let the account token reach mpv (logs):
  playback uses a transient token.
- v0.4.0 (2026-10-25): night mode (D46, `dvp/nightmode.lua`), skip intro /
  credits from Plex markers (D47, `dvp/markers.lua`, R2; *Next episode*
  verified read-only), headphone surround with a diffuse-field equalized
  HRTF and dialogue-matched level (D48, liked by the owner on a Deck);
  sixth audit (ISSUES.md Part VI) fixed in D49.
- v0.4.1 (2026-10-26, D50): Video info in the library (View),
  Plex videos in *Recently played*, *Remove from Continue watching*,
  Picture-mode fix after "No black bars found". HDR test build (D51)
  judged a matter of taste by the owner, so the choices ship as settings
  (D52, `dvp/hdr.lua`): a Video menu with Picture, refresh matching, HDR
  on/off, HDR mapping and SDR to HDR; defaults as in v0.4.0.
  Seventh audit (ISSUES.md Part VII) fixed in D53.
- v0.4.2 (2026-10-26): *Display, per scene* only for videos with
  per-scene metadata (D54).
- v0.5.0 (2026-10-27, D55): Jellyfin as a second media server, with
  Plex moved behind the same interface (`dvp/servers.lua`). Tested against
  the owner's Jellyfin 12.4 test server (browse, play, subtitles,
  Recently played, Video info, Flatpak; progress, watched marks and Next
  up with JELLYFIN_WRITE=1, items restored) and Plex regression-tested.
  Tests against it: `tools/jellyfin-dev-account.py`, read-only unless
  `JELLYFIN_WRITE=1`. Also: source tags in *Recently played* and a
  Source row in Video info (D56), 5.1 headphone surrounds at 120° (D57),
  subtitle brightness (D58). Eighth audit (ISSUES.md Part VIII) fixed in
  D59.
- v0.6.0 (2026-10-28, D60): downloads for offline playback (Plex,
  Jellyfin) to `[library] download_folder`, and *Delete from this
  device…* for local videos (never server or network-share files); the
  library folders in the Flatpak are writable for this. Tested against
  the owner's test servers (reads only) and in headless gamescope;
  on-device checklist item 15 pending. Also *Decoding* (hardware /
  software, per video) in the Video menu, because 4K AV1 stutters with
  the Deck's hardware decoder (D62); bug hunt (D61); B closes toasts and
  the skip prompt first (D63).
- v0.7.0 (2026-10-29): folder listings in a subprocess, network
  folders never stat'ed (D64); `EXTRA_FOLDER` in `tools/headless-run.sh`;
  SMB mount guide (D65); DLNA servers (D66, `tools/mock-dlna.py`);
  pre-release audit fixes recorded in D64. Owner's test NAS: details only
  in git-ignored `.dev/network-test.md`. On a Deck the owner confirmed the
  test build works (SMB share through the guide).
- v0.7.1 (2026-10-29): DLNA downloads (D67); a download's retry status
  names the reason. Open: on the owner's Deck the first attempt of a
  download sometimes retries once (cause not found here; a log of the
  new status would tell).
- v0.7.2 (2026-10-30): ninth audit (ISSUES.md Part IX) fixed in D68.
- v0.8.0 (2026-11-03, D69): old SD video. `deinterlace=auto` in
  `mpv.conf` (refresh matching follows the doubled rate), and
  `dvp/looks.lua`: *Look* (CRT), *Grain*, *Clean-up* (SD only; mpv
  `format` + lavfi `fspp`/`hqdn3d`, libplacebo deband) in the Video menu,
  shaders in `app/share/deckvideoplayer/mpv/shaders/`, remembered in
  `looks.json`. Test builds tried by the owner on a Deck (Clean-up's
  battery cost not measured). Tenth audit (ISSUES.md Part X) fixed in
  D70. Test clips (`.dev/test-media/SD`, interlaced and blocky ones) are
  made with ffmpeg, not by `tools/make-test-media.sh`.
- v0.8.1 (2026-11-03, D71): the Display HDR mapping tone-maps by the
  whole-film metadata (`libplacebo-opts=tone_map_metadata=hdr10`), so
  HDR10+ phone videos with bogus per-frame peaks don't flicker; checked
  on the owner's Deck OLED. *Display, per scene* still drops frames
  there with such files (not changed).
- v0.8.2 (2026-11-05, D72, D73): subtitle settings remembered per movie or
  season (`dvp/submemory.lua`, `subtitle-settings.json`): track matched by
  language and flags, not id; delay per video. Picture and HDR choices
  likewise (`dvp/videomemory.lua`, `video-settings.json`), on a store shared
  with subtitles (`dvp/memory.lua`). `[playback] remember_settings` turns
  all of it off, Looks and Decoding included. Tested in headless gamescope
  with local files and mock DLNA; subtitles also with mock OpenSubtitles
  and the owner's Jellyfin test server (read-only). The same checks passed
  in the Flatpak build for local files, and the owner tried the test build
  before release. Test clips in
  `.dev/test-media/SubMemory` are made with ffmpeg, not by
  `tools/make-test-media.sh`.
- v0.8.3 (2026-11-14, D74): Freedesktop 26.08 runtime, module versions
  unchanged. Regression-tested in headless gamescope on an isolated Flatpak
  install (upgrade from 0.8.2 through the installer included); the owner
  tried the test build before release.
- v0.8.4 (2026-11-14): *TV speakers* in the audio menu
  (`dvp/tvmix.lua`, D75), exclusive with headphone surround; tested in
  headless gamescope (`TVMIX=1`) and the Flatpak, and the owner tried the
  test build before release (TV listening: checklist 17). DLNA videos
  on another LAN address of the server accepted, skipped ones explained (D76;
  tested against a real minidlna 1.3.3 run from the Ubuntu package, not
  committed). Flatpak crash at quit fixed in the launcher (D77: own
  fontconfig setup without the host's mapped font caches). Eleventh audit
  (ISSUES.md Part XI) reviewed in D78.
- v0.8.5 (2026-11-15): CRT look strengths (*CRT, light lines* / *CRT* /
  *CRT, strong lines*, spread apart after the owner's test), beam widths
  and gap depth the same on every screen, mask sized by the screen (2 px
  stripes at 4K), scanlines follow the lines shown in every picture mode
  and aspect ratio (D79, D80). Measured in headless gamescope at several
  sizes and in the Flatpak; the owner tried the test builds before
  release. Twelfth audit (ISSUES.md Part XII) reviewed in D80.
- v0.9.0 (2026-11-19): online videos (D84,
  `dvp/online.lua`): `.m3u` lists of links in library folders, YouTube
  playlists and channels as folders, played through mpv's yt-dlp hook
  confined to the app's `ytdl://` addresses, QuickJS-NG for YouTube,
  downloads (yt-dlp + the bundled `ffmpeg`), an optional cookies file
  (YouTube asks the owner's connection to sign in). Tested in headless
  gamescope and the Flatpak with `tools/mock-online.py` (offline, the
  yt-dlp path through its generic extractor) and real YouTube for titles,
  playlists and channels. Thirteenth audit (ISSUES.md Part XIII) fixed
  in D85, which also fixed maps saved empty in JSON stores losing later
  keys (`util.plain_table`; resume.json since v0.1). The owner tried the
  test builds before release. mpv 0.42 moved out of v0.9.0: it waits
  for 0.42.1, as a release of its own.
- v0.9.1 (2026-11-20, D86): YouTube HDR videos with several audio
  languages lost HDR (streams with sound won the `lang` sort); the format
  choice takes a video-only stream first. The owner tried the test build
  on a Deck.
- v0.9.2 (2026-11-21, D88, D89): quality of online videos:
  `[online] stream_quality`, and *Quality* in the Video menu remembered
  per list (`video-settings.json`), applied by reopening the video where
  it was. Above 1080p on a Deck AV1 is still left out first (a 1440p AV1
  test on a Deck is for later). CI actions on Node.js 24 (D87). The owner
  tried the test build on a Deck.
- v0.9.3 (2026-11-22, D90): one L2 / R2 pull is one press (mpv's analog
  trigger keys have no hysteresis): the trigger keys have complex
  bindings, debounced by `input.trigger_pull`. The owner confirmed the
  test build on a Deck.
- v0.9.4 (2026-11-23): YouTube playlists' listings kept in memory for
  30 minutes (D91, `Online.listings`, wall clock because mpv's stops
  while the Deck sleeps; *Reload library* forgets them). Fourteenth
  audit (ISSUES.md Part XIV) fixed in D92: every format choice ends in
  `/bv` (videos with no audio stream), no *Quality* row while a video
  opens. The owner tried the test builds on a Deck.
- v0.9.5 (2026-11-24): yt-dlp 2026.11.23, the first release through the
  update pull request (`gh workflow run update-yt-dlp.yml` starts it by
  hand; the PR's own `pull_request` build waits for approval, the
  workflow's dispatched build is the one to check). Its CI bundle played
  real YouTube in headless gamescope before merging, and the owner
  confirmed v0.9.5 on a Deck. YouTube's new player (rolled out gradually
  from 2026-11-23) broke v0.9.4's yt-dlp 2026.10.26 ("No playable
  format": its challenge solving failed, yt-dlp issue 18123): a bundled
  yt-dlp can stop working at any time, so release its updates soon.
- v0.10.0 (2026-12-02): *Color range* in the Video menu (D93,
  `dvp/looks.lua` builds its filter), marking a whole folder, show,
  season or list watched (D94), and channel, length and date in lists
  (D95). Tested in headless gamescope and the Flatpak; the owner tried
  the changes on a Deck. Plex and Jellyfin folder marks tried read-only
  only: the server side (every episode marked) is still to check on a
  show that may change. `.dev/bin/yt-dlp` is 2026.11.23 (checksum as in
  the manifest), so dev runs play YouTube. Fifteenth audit (ISSUES.md
  Part XV) fixed in D96: folder marks can't pop up late or run on,
  find's complaints about what it skips inside aren't errors, *Recently
  played* follows a show mark, playlist listings no longer erase cached
  channels and exact dates. The Flatpak repository planned for v0.10.0
  (D81) moved to v0.11.0.
- v0.10.1 (2026-12-02): quick flicks of the left stick skipped lines on
  a Deck while the D-pad didn't. mpv's stick keys sent stray presses, so
  mpv is patched (D97, `packaging/flatpak/patches/mpv-gamepad-axes.patch`,
  the first patch carried on a bundled module); after the sixteenth
  audit each stick is a four-way control holding one direction (D98,
  `analog_key` in the header the patch adds, unit-tested from the
  patch). Reproduced and checked in headless gamescope with a virtual
  controller (`tools/virtual-gamepad.c`, `GAMEPAD_TRACE`); the owner
  tried the test build on a Deck.
- v0.10.2 (2026-12-03, D99): YouTube playlists and channels in a list
  show the date of their newest video and a dot with how many came since
  each was last opened, from YouTube's feeds (`feeds/videos.xml`, one
  small curl request each, four at a time, at most every 30 minutes,
  `feeds` in `online.json`); a channel linked by name gets its id from
  yt-dlp once. `[online] check_new_videos` turns it off. Tested in
  headless gamescope and the Flatpak with real YouTube; the owner tried
  the test build on a Deck.
- v0.10.3 (2026-12-03, D100, D101): Y in a list of online videos (or a
  YouTube playlist or channel) switches between the list's order and
  newest first (`library.sort_list`, `[online] list_sort`, apart from
  the folder sort); rows move as feeds arrive, the cursor stays on the
  first row if it was there. Seventeenth audit (ISSUES.md Part XVII)
  fixed in D101: no re-sort under a menu, upcoming premieres undated,
  feeds and lookups that got no answer asked again the next time a list
  is shown, stopped runs draw nothing. `LIST_SORT=` in
  `tools/headless-run.sh`. Tested in headless gamescope and the Flatpak
  with real YouTube; the owner tried the test build on a Deck.
- v0.10.4 (2026-12-05, D102–D104): a refresh switch blanks a Deck OLED's
  screen for about a second, 0.6 s after the request. Leaving a video,
  the library is ready at once but drawn after 1.2 s
  (`browser:show(select, dark)`); a video that switches opens paused
  under a black layer for 1.2 s (put up in `on_preloaded`,
  `state.opening_wait`). A button ends either wait and acts. Only on a
  Deck OLED (`switch_blanks()`) when the rate really changes
  (`restore()` and `match()` say so); requests unchanged. Eighteenth
  audit (ISSUES.md Part XVIII) fixed in D104: no re-request after the
  wait, toasts held until the video shows, the helper reads every rate
  (64 before), the next episode at the same rate keeps
  `display-fps-override`; docking corner cases and VRR declined.
  Tested in headless gamescope and the Flatpak (`DEVICE=deck-oled`,
  `RATES=`, `XWAYLAND2=1`; the blank itself can't be seen there); the
  owner tried the test builds on a Deck OLED.
- v0.10.5 (2026-12-06, D105): partly watched Plex and Jellyfin shows and
  seasons show "4 of 15" and a bar (`folder_state()` in `dvp/plex.lua`
  and `dvp/jellyfin.lua`, `state = {seen, total}` drawn in
  `draw_row()`); Jellyfin's `items` and `seasons` listings ask for
  `RecursiveItemCount`. Local folders, shares, DLNA and lists left out
  (counting means listing every folder inside). Asked for by a user;
  checked read-only against the owner's test servers in headless
  gamescope and the Flatpak; the owner tried the test build on a Deck.
- v0.10.6 (2026-12-06): yt-dlp 2026.12.06 through the update pull
  request (started by hand, rebase-merged like v0.9.5's). Its CI bundle
  played YouTube (also the D86 HDR video), listed a channel and a
  playlist and downloaded a video in headless gamescope before merging;
  the owner tried it on a Deck. The dev PC also runs other heavy jobs:
  its GPU can be out of memory (Vulkan hwdec then crashes mpv there), so
  headless playback tests may need software decoding.
- v0.10.7 (2026-12-08, D107): during a video the right stick up / down
  changes the speed by 0.1 and R3 switches between 1× and the last speed
  set (`speed_*` actions in `dvp/input.lua`, ignored outside playback);
  a badge while it isn't 1×; keys `]` `[` `\` for Steam Input's back
  buttons. Asked for by a user; remapping in the app left out. Checked in
  headless gamescope and the Flatpak with a virtual controller; the
  owner tried the test build on a Deck.
- v0.10.8 (2026-12-14): yt-dlp 2026.12.12 through the weekly update pull
  request, rebase-merged. Before merging, both yt-dlp versions chose the
  same formats offline (`--load-info-json` of one `-J` fetch per video,
  the app's `format_spec()`), and its CI bundle played YouTube (the D86
  HDR video too), listed a channel and a playlist and downloaded a video
  in headless gamescope; the owner tried the test build on a Deck.
- v0.11.0 (2026-12-21, D108, D109): *Motion* in the Video menu, off by
  default (Blend / Light / Medium / Full, remembered per movie or season):
  a filter repeats each frame two or three times and
  `shaders/dvp-motion.glsl` draws the repeats part of the way
  (`docs/MOTION.md`). With it off no filter or shader is loaded, and the
  picture is bit-identical to v0.10.8's. *GPU time* in the info panel.
  Nineteenth audit (ISSUES.md Part XIX) reviewed in D109. Checked in
  headless gamescope and the Flatpak, not with server or online videos;
  the owner tried four test builds on a Deck (GPU time and battery of the
  final one not measured there).
- v0.11.1 (2026-12-21, D110, D111): *Rendering quality* in the Video menu
  (Auto / Battery / Balanced / High, applied while playing, kept per device
  in `device-settings.json`); *Auto* is *Balanced* on any device with a
  battery (`Display.has_battery()`), not only on a Deck. *GPU time*'s peak
  is of one picture (mpv's samples), not a sum of each pass's peak.
  Twentieth audit (ISSUES.md Part XX) reviewed in D111. Checked in headless
  gamescope and the Flatpak; the owner tried the test builds on a laptop
  and on a Deck.
- v0.12.0 (2026-12-22, D112–D117): *Effects* in the Video menu
  (`dvp/looks.lua`): *Smooth gradients* (`deband`), *Sharpen*
  (`shaders/dvp-sharpen.glsl`) and *Blurred bars* (`border-background=blur`)
  for SDR and HDR, off by default; *Look*, *Grain* and *Clean-up* moved
  there. The shaders are told when SDR arrives as linear light
  (`Looks.linear_scaling`), which fixed Grain and CRT with *Battery*. Black
  bars in the video are looked for at several moments by a second mpv
  (`dvp/barscan.lua`, `mpv/barscan.lua`; address and headers on stdin), for
  *Crop black bars* and *Blurred bars*, which crops them itself. Twenty-first
  audit (ISSUES.md Part XXI) reviewed in D113. Checked in headless gamescope
  and the Flatpak, streamed from the test servers and YouTube too; the owner
  tried six test builds (GPU time and battery not measured on a Deck).
- v0.12.1 (2027-01-01, D118): keyboard hints outside game mode
  (`dvp/controls.lua`, `ui.keyboard`, `[interface] button_hints`): key names
  after a key, buttons after a controller's, the last one kept in
  `controls.json`; on a Deck and in game mode always the controller's. Keys
  F (window), 0 / 9 (volume), U (mute). Controller screens compared with
  v0.12.0's (same pixels); checked in headless gamescope, on a virtual X
  screen without it (`HINTS=` in `tools/headless-run.sh`) and in the
  Flatpak; the owner tried the test build on a laptop, not on a Deck.
- Planned: see `docs/ROADMAP.md`. Next, in order: rename library sources
  (the UI's first text field), in-app SMB (libsmb2 helper), NFS,
  copies from network shares, next episode from *Continue watching*.
  mpv stays 0.41: 0.42 was tried and
  postponed (D106: a patch needed for game mode, HDR passthrough
  changed); the owner will look at mpv 0.43 in 2027.
  v0.13.0: the app's own signed Flatpak repository on GitHub Pages,
  updated by CI on each tag (D81).
  Flathub and FlatPark not planned.
- Network code must stay asynchronous (`dvp/http.lua`) and only run on
  user request; secrets go on curl's stdin, never in argv. The only
  blocking calls are short ones inside mpv hooks, where playback waits
  anyway (Plex metadata/transient token in on_load, final progress report
  in on_unload).
