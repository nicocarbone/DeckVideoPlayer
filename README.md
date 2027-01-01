# Deck Video Player

**A video player for the Steam Deck and SteamOS Game Mode.** Watch your
own videos from the couch with the controller, without leaving Game Mode:
from local folders, the microSD card, USB drives, network shares (SMB),
and Plex, Jellyfin and DLNA media servers, with hardware decoding and
HDR output on HDR screens (Steam Deck OLED, HDR TVs). It has also been
tested on a PC running SteamOS (a DIY Steam Machine) with a 4K HDR TV.

It is a lightweight, free and open-source front end for
[mpv](https://mpv.io): the whole interface (library browser, playback
controls, menus) is drawn by Lua scripts on mpv's own on-screen display, so
there is a single process and nothing between the video and the screen.
It installs as a Flatpak with a Steam shortcut (a *Non-Steam game* with
library artwork).

> [!WARNING]
> **Beta software.** Deck Video Player is, at best, beta quality. The
> developer has lightly tested it in SteamOS game mode on a **Steam Deck
> OLED**, a **Steam Deck LCD** and a **DIY Steam Machine** (a PC running
> official SteamOS, with a 4K HDR VRR TV). That is informal testing on a
> few devices, not a guarantee that it works on yours; other handhelds and
> desktop Linux are untested. Expect bugs, and please [report them](https://github.com/nicocarbone/DeckVideoPlayer/issues).
> The installer edits Steam's `shortcuts.vdf` (it keeps a `.bak` copy).
> Provided **without any warranty**, as described in the GPL (`LICENSE`).

## Features

- Plays essentially every format (FFmpeg), with **hardware decoding** through
  VA-API on the Deck's AMD APU (H.264, HEVC 8/10-bit, VP9, AV1).
- **Real HDR** in game mode: HDR10/HLG videos go to gamescope as HDR10
  (`VK_COLOR_SPACE_HDR10_ST2084_EXT`) with their metadata; SDR stays SDR.
- **Refresh-rate matching** on the Steam Deck: 24 fps films switch the panel
  to 48 Hz (or 72 Hz), 25 fps to 50 Hz, 30/60 fps to 60/90 Hz, then back.
- Full **controller** control, with a UI designed for 1280×800 that scales
  to 4K TVs.
- Audio / subtitle track selection, subtitle size/brightness/position/delay, audio
  delay, picture modes (including cropping black bars stored in the video),
  playback info panel.
- **Resume playback** per file, watched markers (also for a whole folder,
  show or season at once), recently played list, auto-play next video in
  the folder.
- **Your choices remembered** per movie or season: subtitle track, size,
  brightness and position (delay per video), Picture and HDR choices. Can
  be turned off in `config.ini`.
- **Headphone surround**: 5.1/7.1 soundtracks as 3D sound on headphones
  (toggle in the audio menu).
- **TV speakers**: 5.1/7.1 soundtracks mixed to stereo with clearer
  dialogue, for a TV's own speakers (toggle in the audio menu).
- **About** panel (library and playback menus) with version, build,
  licence and credits.
- **Plex**: sign in with a code, browse your Plex servers next to your
  folders (Continue watching, movies, shows), play the original files with
  HDR and hardware decoding, and keep progress in sync with your other Plex
  apps. Local network, and remote when your server allows it.
- **Jellyfin**: find your server on the network, sign in with Quick
  Connect, browse Continue watching, Next up, movies and shows, play the
  original files, and keep progress in sync with your other Jellyfin apps.
- **DLNA**: find the media servers on your network (NAS units, PCs,
  routers) and play their videos; progress and *Recently played* are
  kept on the device.
- **Online videos**: lists of links (a `.m3u` file in a library folder)
  with YouTube videos, playlists and channels (with each video's channel,
  length and date, and a dot on playlists and channels with new videos,
  sortable by date so the latest come first),
  other sites' videos or video files, played with
  yt-dlp in HDR and surround when the video has them, and downloadable
  for offline viewing
  ([guide](docs/INSTALL.md#online-videos)).
- **Network shares** (SMB): a NAS or PC share mounted by SteamOS plays
  like a local folder; a share that is asleep never freezes the app
  ([setup guide](docs/INSTALL.md#network-shares-smb)).
- **Downloads** for offline playback: Plex and Jellyfin videos or whole
  seasons, with their subtitles, DLNA videos and online videos, to a folder of your
  choice (also the microSD card). Local videos can be deleted from the library menu.
- **Old SD video** (DVDs, TV recordings, XviD series): interlaced video
  is deinterlaced to a frame per field, and *Menu → Video → Effects* offers a CRT
  look (scanlines), film grain and, for SD videos, a clean-up of
  compression blocks and banding, remembered per folder or show.
  *Color range* fixes videos whose file says the wrong range (grey
  blacks, dull colours).
- **Effects** for any video (*Menu → Video → Effects*, off by default):
  smooth gradients against visible steps in skies and dark scenes,
  sharpening, and blurred instead of black bars.
- **Motion** (*Menu → Video*, off by default): pictures drawn in between a
  24-30 fps video's own, from less stutter to the "soap opera" look.
  Optional: while it is off, the video is shown exactly as it is. Inspired
  by RTINGS' [Why Modern TVs NEED the Soap Opera Effect](https://www.youtube.com/watch?v=SKn0oi7CG_Y).
- **Download subtitles** from OpenSubtitles.com from the subtitle menu
  (needs your own free API key in `config.ini`: see
  [docs/INSTALL.md](docs/INSTALL.md#online-subtitles-opensubtitles)).

## Screenshots

![Playback with the controls overlay: title, 1080p / HW / 48 Hz badges, chapter ticks and button hints](docs/screenshots/playback.jpg)

| | |
|---|---|
| ![Start screen: a local folder, a network share and a DLNA server, then Recently played with Local, DLNA and Network tags](docs/screenshots/start.png) | ![Library: a Movies folder with watched marks and resume progress](docs/screenshots/library.png) |
| Start screen: folders, network shares, servers | Library with watched marks and progress |
| ![Resume dialog over the library](docs/screenshots/resume.png) | ![Download subtitles menu listing OpenSubtitles results](docs/screenshots/subtitles.jpg) |
| Resume where you left off | Subtitle download |
| ![Audio menu with a 5.1 track, night mode and the headphone surround toggle](docs/screenshots/audio.jpg) | ![Video menu: picture mode, refresh-rate matching, decoding, HDR and SDR to HDR](docs/screenshots/video.jpg) |
| Audio tracks, night mode, headphone surround | Video menu (picture, refresh rate, decoding, HDR) |
| ![Playback menu: tracks, video settings, subtitle size, brightness, position and delay, audio delay, volume, speed](docs/screenshots/menu.jpg) | ![Playback info: hardware decoding, HDR state, matched refresh rate, audio output, keep awake, dropped frames](docs/screenshots/info.jpg) |
| Playback menu | Playback info (View button) |

Taken at the Steam Deck's 1280×800 in gamescope (headless), with the Deck
OLED profile. Video: *Sintel* trailer, © Blender Foundation,
[durian.blender.org](https://durian.blender.org), licensed
[CC BY 3.0](https://creativecommons.org/licenses/by/3.0/). The other titles
in the library are Blender open movies used as sample file names; the
DLNA server is the project's test server (`tools/mock-dlna.py`), and the
subtitle results come from its local test server
(`tools/mock-opensubtitles.py`), not from OpenSubtitles.

## Why another video player for the Steam Deck?

The Steam Deck can already play video, so this needs explaining. The gap
is **Game Mode**: watching your own files from the couch with the
controller, at the panel's full quality (HDR, the right refresh rate), with
no Desktop Mode detour and no media server. When this project started
(October 2026) we could not find a player that did all of that. Here is
what exists and where it falls short. Corrections are welcome.

- **[Kodi](https://kodi.tv)** is the closest alternative, and it does far
  more than this app: library scraping, posters, add-ons, SMB/NFS,
  Plex/Jellyfin add-ons. It runs in Game Mode and its interface is made for
  controllers. A November 2025 report from Game Mode on a Deck found that
  HDR is not detected, hardware decoding is not enabled out of the box, and
  Kodi cannot stop the dimming/sleep timers during playback
  ([xbmc#27490][kodi-issue]). Kodi 22 (in beta) adds HDR on Wayland
  ([9to5Linux][kodi22]), but Game Mode apps run on gamescope's Xwayland, so
  whether that reaches the Deck is untested. **If you don't need HDR, Kodi
  is a mature choice with many more features.**
- **[Plex HTPC](https://flathub.org/apps/tv.plex.PlexHTPC) and
  [Jellyfin Desktop](https://github.com/jellyfin/jellyfin-desktop)** are
  controller-friendly, mpv-based and run in Game Mode, but they need a
  media server running somewhere. We could not confirm HDR output on Linux
  in an official release of either. Jellyfin's HDR request is still open:
  HDR worked in an experimental rewrite that was abandoned in August 2026
  ([jellyfin-desktop#523][jmp-hdr]). If you already run one of those
  servers, compare with its client: Deck Video Player also plays from Plex
  (since v0.3) and Jellyfin (since v0.5), as direct play only (no
  transcoding).
- **[mpv](https://mpv.io)** itself (Flathub `io.mpv.Mpv`) is the engine
  this app uses, and it can output real HDR in Game Mode with the right
  settings (Vulkan, `gpu-next`, gamescope's WSI layer; see the
  [LevelUpTalk guide][mpv-guide] or [DECISIONS D5](docs/DECISIONS.md)).
  But it has no file browser, and the Flathub build has no gamepad support
  (you would map the controller to keys with Steam Input), so it takes
  manual setup. This app is, in effect, that setup done for you plus a
  controller interface.
- **VLC, Haruna, Celluloid, SMPlayer** are good Desktop Mode players.
  Their interfaces need a mouse or the touchscreen, and we found no
  reports of them outputting HDR in Game Mode.
- **[240-MP](https://github.com/anthonycaccese/240-MP)** is an mpv-based
  player for the Deck with gamepad controls, built around a retro VCR look
  rather than a library browser.

What Deck Video Player adds is deliberately narrow:
- a controller-first library for local folders, the SD card and USB
  drives, network shares mounted by SteamOS, and Plex, Jellyfin and DLNA
  servers;
- real HDR10 output through gamescope and VA-API hardware decoding;
- refresh-rate matching (48 Hz for 24 fps films and so on), which none of
  the players above document doing in Game Mode;
- resume, headphone surround, subtitle downloads;
- a Steam shortcut with artwork.

For local files it needs no server and no setup beyond choosing a folder.
It is **not** a media center: there is no metadata scraping or posters
for your own files, and network shares must be mounted by SteamOS first
([guide](docs/INSTALL.md#network-shares-smb)).

Our own caveats:
- Refresh-rate matching is confirmed on a Steam Deck OLED. On TVs the app
  doesn't switch modes (gamescope only retunes the Deck's own screen); a
  120 Hz mode already suits 24/30/60 fps, and VRR covers the rest.
- Players in Game Mode have been reported to be interrupted by the Deck's
  dim/sleep timers ([SteamOS#2619][sleep-issue]). Since v0.3.2 this app
  keeps the screen awake while a video plays (not while paused), through
  the screensaver inhibition SteamOS honours; tested on a Steam Deck.
  `keep_awake = no` turns it off. Decky plugins such as
  [ScreenSaverEnhancements][sse] remain an option for other apps.

[kodi-issue]: https://github.com/xbmc/xbmc/issues/27490
[kodi22]: https://9to5linux.com/kodi-22-piers-promises-hdr-passthrough-on-opengl-and-hdr-on-wayland
[jmp-hdr]: https://github.com/jellyfin/jellyfin-desktop/issues/523
[mpv-guide]: https://leveluptalk.com/news/watch-hdr-content-steam-deck-oled-guide/
[sleep-issue]: https://github.com/ValveSoftware/SteamOS/issues/2619
[sse]: https://github.com/Grails125/ScreenSaverEnhancements

## Documentation

| Document | Contents |
|---|---|
| [docs/INSTALL.md](docs/INSTALL.md) | Installation, Steam settings, usage, troubleshooting |
| [docs/CONFIGURATION.md](docs/CONFIGURATION.md) | Every `config.ini` setting |
| [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) | How it works: process model, UI, HDR, refresh rate, battery |
| [docs/DECISIONS.md](docs/DECISIONS.md) | Decision log with alternatives and reasons |
| [docs/CODE_REFERENCE.md](docs/CODE_REFERENCE.md) | Every source file and module API |
| [docs/DEVELOPMENT.md](docs/DEVELOPMENT.md) | Dev setup, unit/headless/Flatpak/on-device testing, building, releasing, recipes |
| [CHANGELOG.md](CHANGELOG.md) | What changed in each release |
| [docs/MOTION.md](docs/MOTION.md) | How *Motion* draws pictures in between: its shader, pass by pass |
| [docs/ROADMAP.md](docs/ROADMAP.md) | Releases, plans and guiding rules |
| [AGENTS.md](AGENTS.md) | Quick orientation for AI agents and new contributors |
| [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md) | Licences of bundled components, source availability, trademarks |

## Install on Steam Deck and SteamOS

Not on Flathub yet: install from the
[GitHub releases](https://github.com/nicocarbone/DeckVideoPlayer/releases).

1. Switch to **Desktop Mode**, download the release archive
   (`DeckVideoPlayer-vX.Y.Z.tar.gz`) and extract it.
2. Open Konsole in the extracted folder and run:

   ```sh
   ./scripts/install-steamos.sh
   ```

   This installs everything per-user (nothing on SteamOS's read-only system
   partition, so it survives updates):
   - the app Flatpak (and the Freedesktop runtime from Flathub),
   - the gamescope Vulkan layer extension needed for HDR,
   - `~/.config/deckvideoplayer/config.ini`,
   - a **Non-Steam game** shortcut with library artwork.

3. Edit `~/.config/deckvideoplayer/config.ini` and set your video folders
   (`folder = ...`, one line per folder). The microSD card and USB drives
   are listed automatically. The app can read `~/Videos`, `~/Downloads`,
   removable drives and `/mnt`; other folders need one `flatpak override`
   command ([INSTALL](docs/INSTALL.md#troubleshooting)).
4. Return to **Gaming Mode** and start *Deck Video Player* from the library.

For HDR enable *Settings → Display → HDR* (Steam Deck OLED or HDR TV). On an
external 4K screen set the shortcut's *Properties → Game Resolution* to
**Native**, otherwise gamescope renders the app at 1280×800 and upscales it.

Uninstall with `./scripts/install-steamos.sh --uninstall`.

## Controls

| Button | Library | Playback |
| --- | --- | --- |
| **A** | Open folder / play | Play / pause |
| **B** | Back (quit at top level) | Close a message or the controls (also the info panel and the *Skip intro* prompt); with nothing on screen, stop and go back to the library |
| **X** | Play from the beginning | Subtitles menu |
| **Y** | Sort by name / date (lists of online videos: list order / date) | Audio menu |
| **D-pad ↑ ↓** | Move | Volume |
| **D-pad ← →** | Page | Seek ±10 s |
| **Right stick ↑ ↓** | | Speed +0.1 / −0.1 |
| **R3** (right stick click) | | Normal speed / the last speed set |
| **L1 / R1** | Page | Seek ±60 s |
| **L2 / R2** | First / last item | Previous / next chapter; during a Plex or Jellyfin intro or credits, R2 skips it (or goes to the next episode) |
| **View** | Video info (source, codec, bitrate, HDR, tracks, path) | Playback info (decoder, HDR, refresh) |
| **Menu** | Library menu | Playback menu (tracks, video and HDR settings, subtitle size, brightness and delay, audio delay, speed…) |

A keyboard also works, and outside game mode the hints on screen show its
keys once you use it: arrows, Enter or Space, Esc or Backspace, `x`, `y` (in
a video also `s` subtitles, `a` audio), `m` menu, `i` info, PgUp/PgDn,
Home/End; `]`, `[` and `\` for the speed, `0` and `9` for the volume, `u`
mute, `f` full screen or window (not in game mode), Ctrl+Q quit. On a Steam
Deck the hints always show the controller's buttons.

### Your own buttons

Steam can put any of these keys on the Deck's back buttons or trackpads:
in Gaming Mode, select *Deck Video Player*, open its controller settings
and *Edit Layout*, choose a button, and give it a **keyboard** key. For
example `]` (faster) on R4, `[` (slower) on R5 and `\` (normal / last
speed) on L4. Leave the sticks and the other buttons as a gamepad.

## Configuration

`~/.config/deckvideoplayer/config.ini` is commented and covers library
folders, the download folder, preferred audio/subtitle languages, subtitle behaviour, resume,
seek steps, audio passthrough (for AV receivers), hardware decoding, device
profile, rendering quality, HDR, refresh-rate matching and UI scale.

Advanced mpv options can be added to `~/.config/deckvideoplayer/mpv.conf`
(loaded after the app's own settings).

## How it works

```
Steam (game mode) ─ launches ─▶ flatpak run … deckvideoplayer (launcher script)
                                    │
                                    ▼
                              mpv --idle --force-window --config-dir=/app/share/deckvideoplayer/mpv
                                 │  vo=gpu-next, Vulkan, hwdec=vaapi
                                 │  target-colorspace-hint=yes
                                 │
                                 ├─ scripts/deckplayer/  (Lua UI: browser, player overlay, menus,
                                 │                        resume, refresh-rate matching)
                                 ▼
                     gamescope WSI layer ─▶ gamescope ─▶ panel / TV (SDR, HDR10, VRR)
```

- **Why mpv draws everything:** gamescope gives HDR only to apps that
  present through Vulkan with an HDR colorspace. Embedding mpv in a toolkit
  (libmpv's render API) is limited to OpenGL, which loses HDR passthrough.
  Letting mpv own the window and drawing the UI as OSD keeps HDR, zero-copy
  hardware decoding and the lowest possible overhead. No timers run while
  the overlay is hidden.
- **HDR:** under gamescope the launcher selects `--gpu-context=x11vk`; the
  gamescope WSI layer (Flatpak extension
  `org.freedesktop.Platform.VulkanLayer.gamescope`) exposes HDR10 swapchain
  formats and mpv switches to them for HDR content.
- **Refresh-rate matching:** asks gamescope for a multiple of the video's
  frame rate through the same control protocol Steam's refresh slider uses
  (small helper `dvp-gamescope-refresh`), choosing from the rates gamescope
  reports for the panel, then checks that the switch really happened and
  restores the previous rate afterwards. VRR displays don't need it:
  gamescope follows mpv's frame pacing.
- **Battery:** VA-API decoding with dmabuf import into Vulkan (no copies),
  `video-sync=audio` without interpolation, the "balanced" rendering profile
  on the Deck and other devices with a battery (cheap downscaling, no HDR
  peak detection). *Battery* goes further; Steam Machines default to mpv's
  `high-quality` profile. *Rendering quality* in the Video menu changes it.
- **Why a custom Flatpak:** Flathub's mpv is built without SDL2 gamepad
  support, which the controller input relies on. The manifest builds mpv
  0.41 (LuaJIT, SDL2 gamepad, Vulkan, VA-API), libplacebo and a decode-only
  FFmpeg on the Freedesktop 26.08 runtime.

## Project layout

```
app/bin/deckvideoplayer                 launcher (Flatpak and source tree)
app/share/deckvideoplayer/config.ini    default user config
app/share/deckvideoplayer/mpv/mpv.conf  mpv settings + quality profiles
app/share/deckvideoplayer/mpv/scripts/deckplayer/
    main.lua        wiring: lifecycle, resume, input routing
    dvp/browser.lua library screen          dvp/player.lua  playback overlay, menus, info
    dvp/menu.lua    modal list menus        dvp/ui.lua      ASS drawing toolkit, button glyphs
    dvp/display.lua device, HDR, refresh    dvp/library.lua sources + directory listing
helper/                                  dvp-gamescope-refresh (gamescope_control client, C)
    dvp/resume.lua  resume/watched store    dvp/media.lua   track/codec/HDR descriptions
    dvp/config.lua  config.ini parser       dvp/input.lua   gamepad/keyboard → actions
    dvp/surround.lua headphone surround     dvp/opensubtitles.lua  OpenSubtitles API client
    dvp/subdownload.lua subtitle download menu + storage
    dvp/memory.lua      choices per movie or season: storage and keys
    dvp/submemory.lua   ...subtitles        dvp/videomemory.lua  ...Picture, HDR
app/share/deckvideoplayer/hrtf/          HRTF data for headphone surround
packaging/flatpak/    Flatpak manifest, .desktop, metainfo
packaging/steam/      Steam library artwork (SVG sources + PNG)
scripts/              build, SteamOS installer, Steam shortcut helper, dev runner
tools/                test tooling: test media, headless gamescope runner, IPC driver, mock API
tests/                Lua unit tests (run inside mpv)
docs/                 full documentation
```

## Development

```sh
tests/run.sh                                  # unit tests (needs mpv)
tools/make-test-media.sh                      # synthetic test library in .dev/
scripts/dev-run.sh --window --media .dev/test-media/Videos   # run with the system mpv
tools/headless-run.sh -- gshot:/tmp/lib.png   # headless gamescope run + screenshot
scripts/build-flatpak.sh --install            # build + install the Flatpak
```

See [docs/DEVELOPMENT.md](docs/DEVELOPMENT.md) for the full testing
procedures, including HDR and refresh-rate verification without a Deck.

## Roadmap

See [docs/ROADMAP.md](docs/ROADMAP.md): renaming library sources, SMB
shares without a system mount, next episode from *Continue watching*;
online videos (lists of YouTube and other links, with downloads, v0.9.0),
picture polish (smooth gradients, sharpening, blurred bars, v0.12.0) and
automatic updates from the app's own Flatpak repository (v0.13.0). Past releases:
[CHANGELOG.md](CHANGELOG.md).

## Questions

- **Do I need Desktop Mode?** Only once, to run the installer. After
  that the app starts from the Steam library in Game Mode.
- **Does it work on the Steam Deck LCD?** Yes, lightly tested. Its
  screen is SDR, so HDR videos are tone-mapped to SDR there.
- **Can it play HDR and Dolby Vision files?** HDR10 and HLG videos are
  sent to the screen as HDR10 when HDR is on in Steam's settings (Steam
  Deck OLED, HDR TV). Dolby Vision videos play too, but the screen never
  gets a Dolby Vision signal: they are shown as HDR10.
- **Does it transcode?** No. Plex and Jellyfin videos are played as the
  original files (direct play), so the device must be able to decode
  them. On a Deck, 4K60 AV1 can stutter with the hardware decoder;
  *Video → Decoding: Software* plays it more smoothly, using about twice
  the power.
- **Does it play YouTube?** Videos, playlists and channels you put in a
  list file, with yt-dlp: no search or recommendations. From some internet
  connections YouTube wants a sign-in first; the app can use a cookies
  file from your browser, best from a spare account
  ([guide](docs/INSTALL.md#online-videos), which also says why). YouTube's
  terms only allow watching in its own apps and site: using it here is
  your choice.
- **Other handhelds, Valve's Steam Machine, desktop Linux?** Untested.
  Anything running SteamOS's Game Mode (gamescope) may work; reports are
  welcome.

## Known limitations / to verify on hardware

- Developed in nested/headless gamescope on a desktop, then lightly tested
  by the developer on a Steam Deck OLED, a Steam Deck LCD and a DIY Steam
  Machine with official SteamOS. The full on-device checklist
  (docs/DEVELOPMENT.md §8) has not been formally completed.
- Steam's Quick Access Menu shows its own refresh setting (e.g. 90 Hz), not
  the rate the app switched to; the performance overlay shows the real one.
  Moving that slider takes the rate back until the next video or unpause.
  Matching can be turned off in the playback menu.

## Support the project

Deck Video Player is free and will stay free. If it is useful to you and
you'd like to say thanks:

Ko-fi takes quick one-off tips by card or PayPal, no account needed:
**[ko-fi.com/nicocarbone](https://ko-fi.com/nicocarbone)**.

Bug reports and testing on other devices help just as much.

## License

© 2026 nicocarbone. Licensed under the **GNU General Public License v2.0
or later** (`LICENSE`), the same licence as mpv. The Flatpak bundle also
contains third-party software (mpv, FFmpeg, libplacebo, libass, LuaJIT, the
Inter font, …), and because FFmpeg is built as GPL-3.0-or-later the bundle
as a whole is distributed under GPL-3.0-or-later terms. Every release
includes the complete corresponding source
(`DeckVideoPlayer-<version>-sources.tar.gz`). Details and every component's
licence: [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).

Steam, Steam Deck and SteamOS are trademarks of Valve Corporation. This
project is not affiliated with or endorsed by Valve.
