# Configuration reference

User settings live in `~/.config/deckvideoplayer/config.ini`. The launcher
creates it from `app/share/deckvideoplayer/config.ini` the first time the
app runs. Changes apply on the next start. Invalid values fall back to the
default and are logged as warnings (visible in the mpv log).

Format: `[section]` headers, `key = value`, full-line comments starting with
`#` or `;`. Keys are case-insensitive. The schema (types and defaults) lives
in `dvp/config.lua`.

## `[library]`

| Key | Type | Default | Meaning |
|---|---|---|---|
| `folder` | path, repeatable | `~/Videos` | A library folder. Repeat the line for more; a single line may also hold several separated by `;`. `~` and `$VARS` are expanded. Missing folders are skipped. Alias: `folders`. The Flatpak sees only `~/Videos`, `~/Downloads`, `/run/media`, `/media` and `/mnt`; other folders need a `flatpak override` ([INSTALL](INSTALL.md#troubleshooting)). |
| `removable_media` | bool | `yes` | Also list mounted drives under `/run/media` and `/media` (microSD card, USB). |
| `show_hidden` | bool | `no` | Show dot-files and dot-folders. |
| `extensions` | csv | built-in list | File extensions treated as video. |
| `download_folder` | absolute path | `~/Videos/Downloaded` | Where *Download* saves Plex, Jellyfin and DLNA videos (D60, D67); a library source while it holds something. Must be inside a folder the Flatpak can write to (`~/Videos`, `~/Downloads`, `/run/media` for the microSD card, `/media`, `/mnt`), and not on a network share or automount point (then, as when empty, there are no downloads, D64). Empty: no downloads. |

## `[playback]`

| Key | Type | Default | Meaning |
|---|---|---|---|
| `audio_languages` | csv | `eng` (template) | mpv `alang`; preferred audio languages in order. |
| `subtitle_languages` | csv | `eng` (template) | mpv `slang`. |
| `subtitles` | `auto` \| `always` \| `forced` \| `off` | `auto` | Subtitle auto-selection (D9). |
| `resume` | bool | `yes` | Offer to resume; with `remember_settings`, also restore a local file's audio track. |
| `remember_settings` | bool | `yes` | Remember choices made in the menus: subtitle track, size, brightness, position (per movie or season) and delay (per video); Picture, Color range, Motion and HDR choices (per movie or season); Effects (per folder or show); Decoding (per video); Quality of online videos (per list); Rendering quality (for the device). `no`: forgotten when the app closes; what is saved stays on disk, unused (D72, D73). |
| `autoplay_next` | bool | `yes` | Queue the following videos of the same folder. |
| `seek_short` | seconds | `10` | D-pad ←/→ step. |
| `seek_long` | seconds | `60` | L1/R1 step. |
| `volume` | 0–max | `100` | Start volume. |
| `volume_max` | ≥100 | `130` | Maximum volume (above 100 amplifies). |
| `audio_passthrough` | csv | empty | mpv `audio-spdif`, e.g. `ac3,eac3,dts-hd,truehd` for AV receivers. |
| `hwdec` | string | `auto` | `auto` = `vaapi,vulkan,auto-safe`; `no`; or any mpv `--hwdec` value. *Decoding* in the Video menu switches a video between this and software, remembered per video (D62). |
| `headphone_surround` | bool | `no` | Start with headphone surround on: 5.1/7.1 audio rendered binaurally for headphones (D27). Stereo sources are unchanged. Also toggled in the audio menu (Y). Ignored when `audio_passthrough` is set. |
| `tv_speakers` | bool | `no` | Start with the TV speaker mix on: 5.1/7.1 audio mixed to stereo with the centre channel (dialogue) 3 dB louder and the other channels 3 dB quieter than the usual downmix, for TV or other stereo speakers (D75). Audio without a centre channel and stereo sources are unchanged. Also toggled in the audio menu (Y). Not together with `headphone_surround` (headphone surround wins if both are on). Ignored when `audio_passthrough` is set. |
| `night_mode` | bool | `no` | Start with night mode on: a compressor and limiter even out loud and quiet passages (+5 dB for quiet ones, up to −8 dB for loud ones), for low volume or the Deck's speakers; any channel layout (D46). Also toggled in the audio menu (Y). Ignored when `audio_passthrough` is set. |
| `skip_intro` | `ask` \| `auto` \| `off` | `ask` | Intro markers (Plex): show *R2 Skip intro* while an intro plays, skip it by itself, or nothing (D47). |
| `skip_credits` | `ask` \| `off` | `ask` | Credits markers (Plex): show *R2 Next episode* / *Skip credits* during the credits, or nothing. |

## `[display]`

| Key | Type | Default | Meaning |
|---|---|---|---|
| `device` | `auto` \| `deck-oled` \| `deck-lcd` \| `tv` | `auto` | Detected from DMI (`Galileo` = OLED, `Jupiter` = LCD, else `tv`). Affects the default quality. |
| `quality` | `auto` \| `battery` \| `balanced` \| `high` | `auto` | How the picture is scaled and converted. `auto`: `balanced` on a Steam Deck and on anything else that has a battery (laptops, handhelds), `high` on the rest (TV boxes, desktops). `high` is a little sharper and takes the GPU about twice as long; `battery` is the lightest. Also *Rendering quality* in the Video menu, which is remembered for the device, not per video (D110). |
| `hdr` | `auto` \| `off` | `auto` | `off` forces SDR output (tone-mapped). *HDR* in the Video menu changes it for the movie or season, and other videos until the app closes (D52, D73). |
| `hdr_mapping` | `static` \| `dynamic` \| `app` | `static` | Who fits HDR video to the screen: the display with the film's metadata (`static`), the display with per-scene metadata (`dynamic`; only Dolby Vision and HDR10+ videos have it, others use `static`, D54), or the player, tone-mapping to `hdr_peak` (`app`). Video menu: *HDR mapping* (D52). |
| `hdr_peak` | nits | `1000` | Peak brightness for `hdr_mapping = app` (300–2000, in steps of 100). |
| `sdr_to_hdr` | `off` \| `300` \| `400` \| `600` \| `1000` | `off` | Shows SDR video in HDR with highlights up to this many nits. Only on a screen in HDR mode; switches itself off elsewhere. Video menu: *SDR to HDR*. |
| `refresh_match` | `auto` \| `off` | `auto` | Refresh-rate matching in gamescope (Deck panels), D31. Default for the session; *Match refresh rate* in the Video menu toggles it. |
| `refresh_rates` | `auto` \| range \| list | `auto` | `auto` = the rates gamescope reports for the active display; or e.g. `40-60`, `48,50,60,72,90`. |
| `refresh_prefer` | `low` \| `high` | `low` | Lowest matching multiple (battery) or highest. |
| `motion` | enum | `off` | Pictures drawn in between the video's own, for videos of 8 to 31 fps: `blend` (mixes frames), `light`, `medium`, `full` (follow what moves; `full` is the "soap opera" look). Uses more battery. Also in the Video menu, remembered per movie or season (D108). |
| `display_resample` | bool | `no` | Experimental: mpv `video-sync=display-resample`. |
| `keep_awake` | bool | `yes` | Keeps the screen from dimming and the system from sleeping while a video plays, not while paused (D43). The info panel shows whether the system accepted. |
| `gpu_context` | string | `auto` | Read by the launcher. `auto` = `x11vk` under gamescope; otherwise any mpv `--gpu-context`. |

## `[online]`

Lists of online videos (D84): a `.m3u` file in a library folder, one link
per line, shown as a folder ([INSTALL](INSTALL.md#online-videos)).

| Key | Type | Default | Meaning |
|---|---|---|---|
| `stream_quality` | `auto` \| `720` \| `1080` \| `1440` \| `2160` | `auto` | Highest resolution when playing online videos fetched with yt-dlp (D88). `auto`: the screen's height (the smallest of 720p, 1080p, 1440p and 2160p at least as tall): 1080p on a Steam Deck's own screen, 2160p on a 4K TV. A number applies on every screen, a docked Deck's TV included. `1440` on a Deck: YouTube gives it two to three times 1080p's bitrate, and its colour is at the screen's full resolution, so a little more detail and less banding, for about 2.5 times the data (some 7 GB an hour for HDR) and more decoding work (battery). On a Deck above 1080p, AV1 is used only when the video has nothing else (D62). HDR and surround sound are kept whenever the video has them. Links to video files play as they are. *Quality* in the Video menu overrides it for the list the video plays from (the `.m3u` file, playlist or channel), remembered (D89). |
| `download_quality` | `auto` \| `720` \| `1080` \| `1440` \| `2160` \| `best` | `auto` | Highest resolution of *Download* for online videos fetched with yt-dlp. `auto`: 1080p on a Steam Deck (also when docked), 2160p on other devices. HDR and surround sound are kept whenever the video has them. Links to video files are downloaded as they are. |
| `cookies_file` | path | `cookies.txt` | A cookies file in Netscape format, exported from a browser signed in to YouTube, for yt-dlp: needed when YouTube asks to "confirm you're not a bot" on your connection, and for age-restricted videos. A name without a folder is looked for in `~/.config/deckvideoplayer/`. Used only if it exists; yt-dlp gets a private copy and the file is never changed. It gives access to the whole Google account, and YouTube may block accounts used this way (a spare account is safer). How to export one, and why a spare account: [INSTALL](INSTALL.md#online-videos). Empty: never. |
| `list_sort` | `list` \| `date` | `list` | Initial order of lists of online videos and of YouTube playlists and channels (D100): `list`, the list's own order (for a playlist or channel, YouTube's); `date`, newest first by a video's publishing date or a playlist's or channel's newest video (those with new videos first, D99), entries with no known date after the others in list order. Y switches it while the app runs, separately from the folder sort (`[interface] sort`). |
| `check_new_videos` | bool | `yes` | Whether YouTube playlists and channels in a list show how many videos came since you last opened them, and when the newest was published ("● 3 new · 2 hours ago", D99). When a list is shown, the app asks YouTube for each playlist's or channel's feed (its 15 newest videos; one small request each, without cookies), four at a time, at most once every 30 minutes (*Reload library* asks again). A channel linked by name (`…/@name`) is first looked up once with yt-dlp, for its id. `no`: no requests; rows show what was known when each one was last opened. |

## `[plex]`

Plex servers are added from the library (*Menu → Sign in to Plex…*), not
here.

| Key | Type | Default | Meaning |
|---|---|---|---|
| `allow_insecure_lan` | bool | `no` | Also try plain `http://` on the server's local addresses. Only for routers that block Plex's `*.plex.direct` names (DNS rebinding protection) when Plex fails at home. The Plex token then travels unencrypted, so only enable it if the Deck stays on networks you trust (D39). |

## `[jellyfin]`

Jellyfin servers are added from the library (*Menu → Add a Jellyfin
server…*), which finds servers on your home network. List here the ones it
can't find.

| Key | Type | Default | Meaning |
|---|---|---|---|
| `server` | URL, repeatable | none | A Jellyfin server to offer in *Add a Jellyfin server…*, e.g. `http://192.168.1.20:8096` or `https://jellyfin.example.com` (a path such as `/jellyfin` after a reverse proxy is fine). Plain `http://` only for home network addresses (private IPs, `.local` names); use `https://` otherwise (D55). |

## `[opensubtitles]`

"Download subtitles…" in the subtitle menu (X). The menu entry only
appears once you set your own API key (D29). Searches use
`[playback] subtitle_languages` (English if empty).

| Key | Type | Default | Meaning |
|---|---|---|---|
| `api_key` | string | empty | Your personal OpenSubtitles.com API key; required for the feature (the app has no built-in key). Create one at <https://www.opensubtitles.com/consumers>: step by step in [INSTALL.md](INSTALL.md#online-subtitles-opensubtitles). Keep it private. |
| `username` | string | empty | Optional free account (the username, not the e-mail). Without it OpenSubtitles allows only a few downloads per day. |
| `password` | string | empty | Password of that account. Stored in plain text in this file; only sent to OpenSubtitles when logging in before the first download of a session. |

Downloaded files are kept in the app's data folder (Flatpak:
`~/.var/app/io.github.nicocarbone.DeckVideoPlayer/data/deckvideoplayer/subtitles/`),
one folder per video, and load automatically the next time that video
plays. Delete a folder to forget its downloads.

## `[interface]`

| Key | Type | Default | Meaning |
|---|---|---|---|
| `ui_scale` | 0.5–3 | `1.0` | Scales the whole UI (e.g. 1.3 for a TV across the room). |
| `clean_names` | bool | `yes` | `The.Movie.2019.mkv` → `The Movie 2019`. |
| `sort` | `name` \| `date` | `name` | Initial folder sort (Y toggles). Lists of online videos have their own: `[online] list_sort`. |
| `overlay_timeout` | seconds | `4` | Auto-hide delay of the playback controls. |
| `recently_played` | number | `5` | Recently played videos (local and Plex) listed on the start screen, below the sources (`0` hides the list). Menu → *Remove from recently played* hides one. |
| `accent_color` | `RRGGBB` | `1A9FFF` | Highlight color. |
| `button_hints` | `auto` \| `controller` \| `keyboard` | `auto` | What the hints and *Controls* show (D118). `auto`: what was used last (kept with `[playback] remember_settings`); on a Steam Deck, and in game mode on any device, always the controller's buttons. |

## Rendering quality compared

`[display] quality`, or *Rendering quality* in the Video menu (D110). The
profiles differ in how mpv resizes the picture and, where HDR is shown on an
SDR screen, how it converts it. Decoding, resolution, frame rate and
*Motion* are the same in all three.

| | Battery | Balanced | High |
|---|---|---|---|
| Enlarging (1080p on a 4K TV; the colour detail of almost any video) | Bilinear: fast, a bit soft | Lanczos: sharp | EWA Lanczos Sharp: a little sharper, cleaner diagonals |
| Shrinking (4K on a Deck) | Bilinear, simplified: fine detail can shimmer | Hermite: clean | Hermite, as *Balanced* |
| HDR to SDR | By the brightness stated in the file | The same | Measures each scene's brightness, and brings back some contrast in bright areas |
| Smooth gradients (skies, dark scenes) | Not dithered: banding can show | Dithered | Dithered |
| GPU time per picture, 1080p HDR in SDR | 0.05 ms | 0.08 ms | 0.19 ms |
| GPU time per picture, 4K HDR in SDR | not measured | 0.25 ms | 0.55 ms |
| *Auto* picks it for | never | Steam Decks, and other devices with a battery | TV boxes, desktops |

GPU times are from the development PC (RTX 4090) on a 1920x1080 screen,
without Motion's own work. Other devices take much longer; *Playback info*
(View) shows theirs.

- **4K on a Deck or a laptop:** *Balanced* and *High* look almost the same.
  Both shrink the brightness the same way; only fine colour detail differs.
- **1080p or less on a 4K TV:** where *High* helps most, because everything
  is enlarged.
- **HDR on an HDR screen:** the HDR to SDR row mostly doesn't apply: the
  screen gets the HDR picture as it is.
- **Battery** is for a very slow GPU or a bit more playtime. How much it
  saves on a Deck over *Balanced* hasn't been measured.

## Raw mpv options

`~/.config/deckvideoplayer/mpv.conf` is passed with `--include` after the
app's own `mpv.conf`, so anything there wins. Examples:

```ini
# Sharper scaling on a big TV
profile=high-quality
# Force software decoding for debugging
hwdec=no
# Don't deinterlace (the app's default is auto: only interlaced video)
deinterlace=no
```

Shaders (`glsl-shaders=...`) and video filters (`vf=...`) of your own
stay on; the Video menu's *Motion* and *Effects* run after them.

Note that `hwdec` and other per-file options set from `config.ini` are
applied by Lua at startup and override `mpv.conf`. Use `config.ini` for
those.

## Adding a new setting (developers)

1. Add it to `SCHEMA` in `dvp/config.lua` (type, default, enum values).
2. Document it in `app/share/deckvideoplayer/config.ini` and in this file.
3. Read it as `cfg.<section>.<key>` where needed.
4. Add a parsing test to `tests/run.lua` if it has special parsing.
