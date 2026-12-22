# Installation, usage and troubleshooting

> **Beta software**, lightly tested so far on a Steam Deck OLED, a Steam
> Deck LCD and a DIY Steam Machine with official SteamOS. See the
> warning in the [README](../README.md); please report problems on the
> [issue tracker](https://github.com/nicocarbone/DeckVideoPlayer/issues).

## Requirements

- SteamOS 3.x (Steam Deck LCD/OLED) or any Linux with Flatpak, gamescope and
  Steam (DIY Steam Machine, Bazzite, ChimeraOS, …).
- Internet access during installation (Flathub runtime and the gamescope
  layer extension).

## Install on SteamOS (recommended)

1. Switch to **Desktop Mode** (Steam button → Power → Switch to Desktop).
2. Get the release archive `DeckVideoPlayer-vX.Y.Z.tar.gz` (or build it, see
   below) and extract it, e.g. into `~/Downloads/DeckVideoPlayer`.
3. Open **Konsole** in that folder and run:

   ```sh
   ./scripts/install-steamos.sh
   ```

   The script, all per-user with no `sudo`:
   1. adds the Flathub remote for the user (`flatpak remote-add --user`),
   2. installs `dist/DeckVideoPlayer.flatpak` (Flatpak pulls the Freedesktop
      26.08 runtime from Flathub),
   3. installs `org.freedesktop.Platform.VulkanLayer.gamescope//26.08`
      (required for HDR),
   4. creates `~/.config/deckvideoplayer/config.ini` if missing,
   5. adds a **Non-Steam game** "Deck Video Player" with artwork:
      - Steam running: uses `steamos-add-to-steam` on the exported
        `.desktop` file, then waits for the shortcut to appear and copies the
        artwork,
      - Steam closed: writes the shortcut into `shortcuts.vdf` itself
        (`scripts/steam_shortcut.py add`, keeps a `.bak`).
4. Edit `~/.config/deckvideoplayer/config.ini` (Kate works) and set your
   folders:

   ```ini
   [library]
   folder = ~/Videos
   folder = /run/media/deck/SDCARD/Movies
   ```

   The app can read `~/Videos`, `~/Downloads`, the microSD card, USB
   drives and `/mnt`. For a folder elsewhere, see
   [Troubleshooting](#troubleshooting) (*Folder missing*).

5. Return to **Gaming Mode** and launch *Deck Video Player* (Library →
   Non-Steam).

### Recommended Steam settings

- **HDR** (OLED or HDR TV): *Settings → Display → Enable HDR*. HDR videos
  then play as real HDR; the overlay shows an `HDR10` badge, or `HDR10 →
  SDR` if HDR isn't active.
- **External 4K / Steam Machine**: in the shortcut's *Properties → Game
  Resolution* choose **Native**. Otherwise gamescope renders the app at
  1280×800 and upscales.
- **VRR TVs**: enable VRR in Steam's display settings; refresh-rate matching
  is then unnecessary and gamescope ignores it.
- **Controller layout**: the default "Gamepad" template works. If you
  changed it, make sure the template sends a gamepad (not keyboard/mouse).

### Other ways to install

```sh
# Just the Flatpak, without the Steam shortcut:
flatpak install --user dist/DeckVideoPlayer.flatpak
flatpak install --user flathub org.freedesktop.Platform.VulkanLayer.gamescope//26.08
flatpak run io.github.nicocarbone.DeckVideoPlayer

# Shortcut and artwork later (Steam closed):
python3 scripts/steam_shortcut.py add
# Artwork for a shortcut you added by hand:
./scripts/install-steamos.sh --artwork
```

### Update

Run `./scripts/install-steamos.sh` again with the newer archive. The
Flatpak is reinstalled; settings, resume data and the Steam shortcut are
kept.

### Uninstall

```sh
./scripts/install-steamos.sh --uninstall   # close Steam first to remove the shortcut
rm -rf ~/.config/deckvideoplayer ~/.var/app/io.github.nicocarbone.DeckVideoPlayer   # optional: settings + resume data
```

## Using the app

See the controls table in the [README](../README.md#controls). Notes:

- The library opens directly into your folder when only one source exists
  and you haven't played anything yet. Otherwise you start at a list of
  sources, followed by **Recently played** (the last 5 videos, local,
  Plex or Jellyfin, each tagged with where it is;
  `recently_played` in `config.ini`, *Menu → Remove from recently played*
  hides one). The
  microSD card shows as **SD Card** (or "SD Card (Label)" if you gave it a
  name) and USB drives by their label or as **USB drive**.
- Names too long for the screen scroll when you select them.
- **View** on a video (or *Menu → Video info*) shows what it is: size,
  bitrate, codec, resolution, frame rate, HDR type, audio and subtitle
  tracks, and where the file is (folder or drive, or the server).
- **A** on a partly watched file asks *Resume from …* or *Start from the
  beginning*. **X** starts from the beginning directly.
- A video's length shows on the right of its row when it is known (server
  videos, online videos in playlists, local videos once played).
- **Mark folder as watched** (Menu, with a folder selected): marks every
  video in it, for example a season you watched in another player.
  *Mark folder as unwatched* undoes it (and clears resume positions). It
  asks first, with the number of videos. A local folder includes its
  subfolders; a Plex or Jellyfin show or season is marked on the server
  (*Mark show / season as …*); a DLNA folder, a list or a playlist marks
  the videos listed in it. Up to 500 videos at once.
- Videos after the chosen one in the same folder play automatically
  (`autoplay_next`).
- **Video menu** (*Menu → Video*) holds *Picture*, *Color range*, *Match
  refresh rate*, *Decoding* and, on HDR screens, the HDR settings below;
  for online videos also *Quality* ([Online videos](#online-videos)).
- **Decoding** (Video menu): hardware (default, saves battery) or
  software for the current video. On a Steam Deck, 4K AV1 videos can
  stutter with the hardware decoder; software plays them smoother at
  about twice the power. The choice is remembered for that video only. When
  a video keeps dropping frames with hardware decoding, the player
  suggests this once. Some older codecs are always decoded in software (MPEG-4 Part 2,
  as in XviD/DivX AVI files, and MPEG-2): the row then says *Software
  (GPU can't)*. That is normal, and cheap for SD video.
- **Picture** (Fit / Crop black bars / Fill / Stretch) in the Video menu
  is remembered for the movie or season; other videos start with your normal
  setting. **Crop black bars** is for bars that are part of the video file
  (a 4:3 show stored as 16:9, a widescreen film with bars above and below):
  Fit and Fill treat them as picture. It looks at several moments of the
  video, which can take a few seconds. Fill crops the edges of the picture
  instead.
- **Color range** (Auto / Limited / Full, Video menu, SDR videos) fixes
  a video whose file says the wrong range. If blacks look dark grey and
  colours a little dull, choose *Limited*; if dark areas look crushed and
  colours too strong, choose *Full*. *Auto* shows what the file says, as
  in "Auto (full)". Remembered for the movie or season, like Picture.
- **B** during playback first hides the controls (and then the info panel);
  with nothing on screen it stops and returns to the library.
- **Opening a file from a file manager or the command line** (Desktop Mode
  "Open with", `flatpak run … file.mkv`) plays it like a normal player: it
  resumes where you left off ("Resumed at …"), and the app closes when
  playback ends or you stop it (B with the controls hidden).
- Inserted an SD card or USB drive while the app was open? It appears when
  you return to the library, or use *Menu → Reload library*.
- **Night mode** (audio menu, Y): evens out loud and quiet passages, so
  dialogue stays clear at low volume and explosions don't jump out. Works
  on the Deck's speakers, headphones and TVs (5.1 keeps its channels).
  The info panel shows `Audio out: … · night mode`. `night_mode = yes` in
  `config.ini` starts with it on.
- **Skip intro / credits (Plex, Jellyfin):** while an intro or the end credits play,
  *R2 Skip intro* or *R2 Next episode* appears at the bottom right; R2
  does it. `skip_intro = auto` skips intros by themselves; `off` hides the
  prompts (`skip_credits = off` for the credits). Plex detects intros on
  the server (a Plex Pass feature) and credits; Jellyfin needs a plugin
  that detects them (e.g. Intro Skipper). Without markers nothing
  appears.
- **Headphone surround** (audio menu, Y): with headphones, 5.1 and 7.1
  soundtracks sound around you instead of being folded into plain stereo.
  Stereo videos are not changed. The info panel shows
  `Audio out: … · headphone surround` while it is working. Turn it off for
  the speakers.
- **TV speakers** (audio menu, Y): for 5.1 and 7.1 soundtracks played on a
  TV's own speakers or other stereo speakers. Dialogue comes out 3 dB louder
  and music and effects 3 dB quieter than in the usual stereo mix, so you
  don't have to turn the volume up for voices and down for explosions.
  Stereo videos are not changed. Switching it on turns headphone surround
  off, and the other way round; night mode works with either. Leave it off
  with an AV receiver or a surround soundbar that gets all the channels.
  The info panel shows `Audio out: … · TV speakers`; `tv_speakers = yes`
  in `config.ini` starts with it on.
- **Download subtitles** (subtitle menu, X → *Download subtitles…*): lists
  OpenSubtitles results in your `subtitle_languages`; "Exact" marks
  subtitles made for this very file. A downloads and selects one, and it
  loads automatically next time. See [Online subtitles](#online-subtitles-opensubtitles).
- **Motion** (Video menu, videos of up to 30 fps, off by default) draws
  pictures in between the video's own, so movement stutters less. While it
  is off, nothing is added and the video is shown exactly as it is:
  - *Blend* mixes two frames: softer, with double edges on what moves.
  - *Light*, *Medium*, *Full* follow what moves. *Full* is the evenly
    smooth "soap opera" look. Fast movement can tear at its edges.

  It works the GPU harder and uses more battery. *Playback info* (View)
  shows the GPU time per picture; if frames are dropped, try *Rendering
  quality: Balanced* (below) or turn it off. At
  faster playback speeds it pauses by itself when the screen has no room
  for more pictures. Remembered per movie or season. How it works:
  [MOTION](MOTION.md).
- **Rendering quality** (Video menu): how the picture is scaled and
  converted to the screen. *High* is a little sharper, *Balanced* takes the
  GPU about half the time, *Battery* the least. *Auto* is *Balanced* on a
  Steam Deck and other devices with a battery, *High* on the rest. It
  applies at once and to every video on this device.
  [The three compared](CONFIGURATION.md#rendering-quality-compared).
- **Effects** (Video menu): changes to the picture, all off by default,
  remembered together for the folder (or the show, for Plex and Jellyfin
  episodes). For any video, HDR too:
  - *Smooth gradients* removes the visible steps in skies, fog and dark
    scenes of streamed or heavily compressed video.
  - *Sharpen* (Light / Medium / Strong) brings out detail in soft video,
    such as SD or 720p, or 1080p on a 4K TV. A video that is sharp already
    gains little.
  - *Blurred bars* fills the black bars around the picture with a soft blur
    of it: 4:3 or vertical videos, widescreen films. For bars that are part
    of the video itself, it looks for them as you turn it on (a few
    seconds) and sets *Picture: Crop black bars*.

  For old or low-quality SDR video:
  - *Look: CRT* gives video made for CRT televisions scanlines, a
    phosphor mask and a little glow, at about the same average brightness.
    Three strengths: *CRT, light lines* (close to a home TV showing
    broadcast or DVD video), *CRT* (medium) and *CRT, strong lines* (clear
    gaps between lines even in white, more like a studio monitor or an old
    console; highlights get a little dimmer). The lines look
    the same on the Deck, a laptop or a 4K TV; the Deck draws each
    scanline two pixels tall, a 4K TV four or five.
  - *Grain* (Light / Medium / Strong) adds fine moving film grain, which
    also hides banding and faint blocks on smooth areas.
  - *Clean-up* (Light / Strong, SD videos only) smooths the square
    blocks and colour banding of low-bitrate files (old XviD/DivX rips,
    TV recordings); *Strong* also reduces noise, at the cost of some fine
    detail. It runs on the CPU, so it uses more battery than the others.

  Interlaced video (old TV, DVDs) is deinterlaced by itself; the info
  panel says so.
- **Match refresh rate** (Video menu): on by default; the
  screen switches to a multiple of the video's frame rate (48 Hz for films)
  to avoid judder. Steam's Quick Access Menu keeps showing its own rate
  (e.g. 90 Hz); the performance overlay shows the real one.
- **HDR settings** (Video menu, on a Deck OLED or an HDR TV with HDR on
  in SteamOS): *HDR* off shows HDR videos in SDR. *HDR mapping* for HDR
  videos: *Display* (default: the screen fits the picture to its
  brightness, by the video's overall information), *Display, per scene* (it also gets the scene-by-scene
  information; offered only for Dolby Vision / HDR10+ videos, which have it), *App* (the player does it
  for the *Peak brightness* you pick). *SDR to HDR* shows SDR videos in
  HDR. Which looks best is a matter of taste; menu changes are remembered
  for the movie or season and apply to other videos until the app closes;
  `config.ini` sets your defaults (`hdr_mapping`, `hdr_peak`, `sdr_to_hdr`,
  `hdr`). `remember_settings = no` turns the remembering off.
- **About** (library menu or playback menu): version, build date, project
  page, licence and credits. Please include the version and build line in
  bug reports.
- **View** during playback shows the info panel: use it to confirm hardware
  decoding (`Hardware (vaapi)`), HDR (`HDR passthrough`) and the matched
  refresh rate.

## Online subtitles (OpenSubtitles)

The *Download subtitles…* entry appears once you give the app **your own
OpenSubtitles API key**. The app doesn't ship with one (its source code is
public, and a shared key would be abused and blocked), so every user
creates a personal key. It's free and takes a couple of minutes, and can be
done from a phone or a PC:

1. Make a free account at <https://www.opensubtitles.com> (confirm the
   e-mail they send).
2. Open <https://www.opensubtitles.com/consumers> while logged in, click
   **New consumer**, give it any name (e.g. "DeckVideoPlayer") and save.
   Copy the **API key** shown for it.
3. On the Deck, in Desktop Mode, edit
   `~/.config/deckvideoplayer/config.ini` (Kate works) and fill in the
   `[opensubtitles]` section:

   ```ini
   [opensubtitles]
   api_key = <your key>
   # optional, for more downloads per day:
   username = <your username>
   password = <your password>
   ```

4. Restart the app. *Download subtitles…* now appears in the subtitle
   menu (X) during playback.

Treat the key like a password: don't post it or commit it anywhere. If it
leaks, delete the consumer on the same page and create a new one.

Searches are free. Downloads count against a daily limit (a few per day
without logging in, more with your username and password); the toast after
a download shows how many are left.

## Plex

Deck Video Player can browse and play the movies and shows of your Plex
Media Server.

1. Library → **Menu** → **Sign in to Plex…**. A QR code and a 4-character
   code appear.
2. Scan the QR code with your phone and approve the sign-in, or open
   **plex.tv/link** on a phone or PC and enter the code. The dialog closes
   by itself and your servers appear in the library, next to your folders.
3. Open a server: **Continue watching**, then your movie and TV libraries.
   Progress bars and checkmarks come from Plex, and what you watch here
   updates Plex for your other devices. In *Continue watching*, *Menu →
   Remove from Continue watching* hides a video there (in every Plex
   app) without changing its progress.

Notes:
- Videos play in their original quality (direct play), so HDR and the
  48 Hz refresh match work just like for local files. There is no
  transcoding: away from home, your server's upload speed must exceed the
  video's bitrate (4K remuxes can need 20–80 Mbit/s).
- *Download subtitles…* (subtitle menu, X) also works for Plex videos; the
  search uses Plex's title, year, season and episode, and downloads are
  kept on the Deck.
- Remote play needs Remote Access enabled on the server. The info panel
  (View) shows `Stream: Plex · <server> · local` or `remote`.
- Connections to the server are always encrypted (https), at home and
  away; see Troubleshooting if Plex can't reach your server at home.
- Your Plex sign-in is stored in the app's data folder (`plex.json`,
  readable only by you). **Menu → Plex account → Sign out** removes it;
  you can also revoke "Deck Video Player" under Plex → Settings →
  Authorized Devices.

## Jellyfin

Deck Video Player can browse and play the movies and shows of your
Jellyfin server.

1. Library → **Menu** → **Add a Jellyfin server…**. The servers on your
   home network are listed; choose yours.
2. A QR code and a 6-digit code appear. In Jellyfin on your phone or PC,
   signed in as you, open your profile → **Quick Connect** and enter the
   code (the QR code opens that page). The dialog closes by itself and the
   server appears in the library, next to your folders.
3. Open the server: **Continue watching**, **Next up**, then your
   libraries. Progress bars and checkmarks come from Jellyfin, and what
   you watch here updates Jellyfin for your other devices.

Notes:
- Server not listed? Jellyfin in Docker without host networking, or on
  another network, doesn't answer the search. Add it to `config.ini`
  (`server = http://192.168.1.20:8096` under `[jellyfin]`, your address)
  and it appears in the list. Plain `http://` works only for home
  network addresses; a server reached over the internet needs `https://`.
- Quick Connect must be on in the server (Dashboard → General → Quick
  Connect; it is by default).
- Videos play in their original quality (direct play), like Plex: HDR and
  the refresh match work as for local files, and there is no transcoding.
- Subtitle files stored next to a video on the server are offered in the
  subtitle menu, and *Download subtitles…* works too.
- *Skip intro* / *Skip credits* need a server plugin that detects them
  (e.g. Intro Skipper).
- The info panel (View) shows `Stream: Jellyfin · <server> · local` or
  `remote`.
- *Remove from Continue watching* is Plex-only: Jellyfin can't hide a
  video there and keep its progress. *Mark as unwatched* removes it (and
  its progress).
- The sign-in is stored in the app's data folder (`jellyfin.json`,
  readable only by you). **Menu → Jellyfin servers → server → Sign out**
  removes it and ends the session on the server; it is also listed under
  Dashboard → Devices in Jellyfin.

## DLNA servers

Many NAS units, PCs and routers share videos over DLNA (often called a
"media server" in their settings).

1. Library → **Menu** → **Add a DLNA server…**. The media servers on
   your home network are listed; choose one. It appears next to your
   folders.
2. Open it and browse its folders (each server organizes them its own
   way, e.g. *Video → Folders*).

Notes:
- There is no sign-in: anyone on your home network can browse a DLNA
  server, and so can the app.
- Progress, watched marks and *Recently played* are kept on this device
  (DLNA has no shared progress), tagged *DLNA*.
- Videos play in their original form: when a server also offers a
  converted copy, the app picks the original.
- A server that is busy (e.g. indexing new files) may not answer for a
  while: the library says so after 20 s, and B goes back at any time.
- Not listed? The server must be on the same network, with its media
  server (DLNA) turned on; some routers block the search between Wi-Fi
  and wired devices.
- **Download** (library menu, on a video) saves it for offline playback
  in `download_folder` (`config.ini`), named after its title; it then
  appears as a source on the start screen. *Menu → Downloads* shows
  progress and can stop, resume or cancel it. DLNA has no subtitle files
  to bring along.
- **Menu → DLNA servers → server → Remove from the library** forgets it.

## Online videos

YouTube videos, playlists and channels, videos on other sites, and links
to video files can sit in your library as **lists**: a `.m3u` file in a
library folder shows as a folder named after the file, and each line in
it is a video. They play with [yt-dlp](https://github.com/yt-dlp/yt-dlp),
which comes with the app.

**Make a list** (Desktop Mode):

1. Open the Dolphin file manager, go to **Videos** (or any library folder),
   right-click → **Create New → Text File…** and name it, e.g.
   `YouTube.m3u` (the name is what the library shows).
2. Open it with Kate (or any text editor) and paste one link per line:

   ```
   https://www.youtube.com/watch?v=aqz-KE-bpKQ
   https://youtu.be/eRsGyueVLvQ
   https://www.youtube.com/@BlenderOfficial
   https://www.youtube.com/playlist?list=PLa1F2ddGya_8u-HEvmfCVuS_OImW8HaLd
   https://example.org/films/A%20Film.mp4
   ```

   Optional: a line `#EXTINF:-1,My title` just above a link names it.
   Other lines starting with `#` are comments. Lists other apps make
   (`.m3u` files) work too.
3. Save. Back in Game Mode, the list is in the library; titles appear a
   moment after you open it.

What each kind of link does:
- **A video** plays like any other: resume, watched marks, *Recently
  played* (tagged *Online*), the audio and subtitle menus. Quality follows
  the screen (1080p on the Deck, up to 4K on a 4K TV), in the video's
  original audio language, with HDR and surround sound when the video has
  them. Subtitles in your `subtitle_languages`, YouTube's automatic ones
  when there are no others. The row shows how long ago it was published
  and its length once they are known (right away in playlists and
  channels, after the first play for a single link). In a list with
  videos from several channels, the channel's name comes first:
  *[Channel] Title*. `#EXTINF:754,My title` gives a length too.
- **A YouTube playlist or channel** is a folder inside the list: its
  videos (a channel's 200 most recent), fetched from YouTube when you
  open it (a few seconds). For 30 minutes after that it shows again at
  once (after a video, coming back to it); then it is fetched again, so
  new uploads appear. *Menu → Reload library* fetches it right away.
  `…/@name/shorts` or `…/@name/streams` lists those; `…/@name/playlists`
  lists the channel's playlists as folders.
- **New videos:** a YouTube playlist's or channel's row says when its
  newest video was published, and how many videos came since you last
  opened it, with a dot: *● 3 new · 2 hours ago*. The app asks YouTube
  when the list holding the row is shown (one small request per playlist
  or channel, at most every 30 minutes; *Reload library* asks again),
  and a playlist or channel with new videos is fetched again when you
  open it. For a channel linked by name (`…/@name`) the app first finds
  its id, once (a few seconds for many channels). A long playlist that
  adds videos at its end only shows
  the date from your last visit. `check_new_videos = no` in `config.ini`
  turns the requests off.
- **Sorting:** Y sorts a list (or a playlist or channel) by date, newest
  first, so channels with new videos come to the top; Y again goes back
  to the list's order. `list_sort = date` in `config.ini` starts with it.
- **Another site's playlist** becomes a folder once yt-dlp recognizes it.
- **A link to a video file** (`.mp4`, `.mkv`, `.m3u8`…) plays directly.
- Lines that aren't links are skipped; the list's header says how many.

**Downloads**: *Menu → Download* on a video, or *Download all videos* on
a list or playlist, saves them in `download_folder` (`config.ini`), in a
folder named after the list, with subtitles. A downloaded video then
plays from the file, also when opened from its list (no internet needed).
Quality: 1080p on a Steam Deck, 4K elsewhere, keeping HDR and surround
sound (`[online] download_quality` in `config.ini` changes it). Live
streams can't be downloaded.

**Quality**: videos play at the screen's resolution (1080p on the Deck's
own screen). *Menu → Video → Quality* picks another for the list the
video plays from (its `.m3u` file, playlist or channel), remembered for
its other videos too: `1440p` gives a little more detail and colour on a
Deck at about 2.5 times the data and more battery; `720p` saves data.
The video reopens where it was after a few seconds. `[online]
stream_quality` in `config.ini` sets the quality of every other list.

**When YouTube asks to sign in.** From some internet connections YouTube
refuses yt-dlp until you sign in ("YouTube asks to sign in on this
connection"); age-restricted videos always need it. The app can use the
cookies of a browser where you are signed in to YouTube:

1. In a browser (on the Deck in Desktop Mode, or on a PC), install an
   extension that exports cookies in the *cookies.txt* (Netscape) format:
   **cookies.txt** (by Lennon Hill) in Firefox, **Get cookies.txt
   LOCALLY** in Chrome, Chromium or Brave. (Not "Get cookies.txt" without
   "LOCALLY": it was removed from Chrome's store for sending data away.)
   Allow it in private windows: in Firefox, `about:addons` → the extension
   → *Run in Private Windows: Allow*; in Chrome, the extension's details →
   *Allow in Incognito*.
2. Open a **private window** (Ctrl+Shift+P in Firefox, Ctrl+Shift+N in
   Chrome) and sign in to YouTube there, preferably with a spare account
   (see *Why a spare account* below).
3. In the same tab, go to `https://www.youtube.com/robots.txt`, and keep
   it the only tab of the private window. Still on youtube.com, but no
   YouTube page is running to change the cookies.
4. Export the cookies of the **current site** with the extension, as
   `cookies.txt`.
5. **Close the private window without signing out.** Signing out would
   end the session; one that is never opened again keeps working.
6. Put the file in `~/.config/deckvideoplayer/cookies.txt`, next to
   `config.ini` (on a Deck: `/home/deck/.config/deckvideoplayer/`; in
   Dolphin, Ctrl+H shows the hidden `.config` folder). Made on a PC, copy
   it over (a USB stick, KDE Connect…). The app reads it again for every
   video and never changes it: nothing needs restarting.

The file starts with `# Netscape HTTP Cookie File`, then one line per
cookie (`.youtube.com`, `.google.com`). If videos still say "YouTube asks
to sign in", the file isn't in that place under that name, or the session
ended: export it again.

**Why a spare account.** A cookies file is a signed-in session, and
yt-dlp isn't one of YouTube's own apps, so two things can go wrong. A
second Google account of your own, used only for this, keeps both away
from the account you depend on:

- **The file is a key to the whole Google account**, not only YouTube:
  Gmail, Drive, Photos, payments. Anyone with a copy is signed in as you,
  with no password or second step, until the session ends. It is plain
  text in your home folder, and a Steam Deck doesn't encrypt its storage
  or, unless you set one, ask for a password in Desktop Mode: a lost Deck,
  a program or plugin you installed, or a backup of your home folder can
  expose it. (The app only gives yt-dlp a private copy, deleted after each
  use; like a browser, yt-dlp sends each site only that site's cookies.)
- **YouTube may restrict or close an account used this way.** Its terms
  don't allow watching or downloading outside its own apps and site, and
  yt-dlp's own guide warns that accounts used with it can be blocked. If
  that happens, it happens to the account in the file. Accept the
  decision: don't make another account to get around it, which YouTube's
  rules forbid.

In practice:
- Create the spare account the usual way, on Google's sign-up page, with
  your own details.
- It has none of your subscriptions, purchases or videos shared with your
  main account. Age-restricted videos play only for an account YouTube
  has confirmed belongs to an adult, through Google's own age check.
- Treat the file like a password: don't share it, and keep it out of
  cloud folders and repositories.
- To stop, delete the file and sign that session out in your Google
  Account (*Security → Your devices*). Do the same if the Deck is lost.

Notes:
- YouTube's terms allow watching only in YouTube's own apps and site, and
  downloading only where YouTube offers it, so using the app with YouTube
  (with or without a cookies file) goes against them. Like mpv, Kodi and
  others, the app leaves that choice to you.
- YouTube changes often break yt-dlp; app updates bring a newer one. When
  videos that used to play stop playing ("The site refused the video"),
  check for an update.
- Members-only and private videos don't play. There is no search: lists
  hold the links you add.
- Sites yt-dlp can't read show *This site isn't supported* (Google Photos
  links are one); [yt-dlp's list of sites](https://github.com/yt-dlp/yt-dlp/blob/master/supportedsites.md)
  says which work.

## Network shares (SMB)

Videos on a NAS or a shared folder of a PC play once SteamOS mounts the
share as a folder. The app reads it like any other folder; a share that is
asleep or off only makes that folder slow to open, never the whole app.
The setup is done once, in Desktop Mode, in Konsole, and needs your
`sudo` password (run `passwd` first if you never set one).

You need the server's **IP address** (give it a fixed one in your
router), the **share name**, and a **user name and password** that can
read it. A user that can only read the videos is the safest choice.

1. Folders for the share (the share itself goes one level down, in
   `~/NAS/share`, so starting the app doesn't wake the NAS):

   ```sh
   mkdir -p ~/NAS/share
   ```

2. How to mount it (your address, share, user and password):

   ```sh
   sudo tee /etc/systemd/system/home-deck-NAS-share.mount >/dev/null <<'EOF'
   [Unit]
   Description=NAS share for Deck Video Player
   Wants=network-online.target
   After=network-online.target

   [Mount]
   What=//192.168.1.50/Videos
   Where=/home/deck/NAS/share
   Type=cifs
   Options=ro,username=USER,password=PASSWORD,uid=1000,gid=1000,iocharset=utf8
   TimeoutSec=30
   EOF
   sudo chmod 600 /etc/systemd/system/home-deck-NAS-share.mount
   ```

3. Mount it when it is opened, and let go of it after 10 idle minutes (so
   a NAS can sleep):

   ```sh
   sudo tee /etc/systemd/system/home-deck-NAS-share.automount >/dev/null <<'EOF'
   [Unit]
   Description=Mount the NAS share when it is opened

   [Automount]
   Where=/home/deck/NAS/share
   TimeoutIdleSec=10min

   [Install]
   WantedBy=multi-user.target
   EOF
   sudo systemctl daemon-reload
   sudo systemctl enable --now home-deck-NAS-share.automount
   ```

4. Keep both files through SteamOS updates (since SteamOS 3.6 an update
   discards files added to `/etc` unless they are listed like this):

   ```sh
   sudo tee /etc/atomic-update.conf.d/deckvideoplayer-nas.conf >/dev/null <<'EOF'
   /etc/systemd/system/home-deck-NAS-share.mount
   /etc/systemd/system/home-deck-NAS-share.automount
   EOF
   ```

5. Check: `ls ~/NAS/share` should list the share (the first access
   mounts it, which can take a few seconds). If it doesn't, `journalctl
   -u home-deck-NAS-share.mount -n 20` says why.

6. Let the app read it, and add it to the library:

   ```sh
   flatpak override --user --filesystem=/home/deck/NAS:ro io.github.nicocarbone.DeckVideoPlayer
   ```

   and in `~/.config/deckvideoplayer/config.ini`, under `[library]`:

   ```ini
   folder = ~/NAS/share
   ```

   (or a folder inside it, e.g. `~/NAS/share/Movies`). The permission is
   for `~/NAS`, not the share itself: the app gets access to it when it
   starts, and the share would be mounted then.

The share appears on the start screen with a network icon, and its
videos show a *Network* tag in *Recently played*.

Notes:
- **Old NAS units** that only speak SMB 2.0 (the mount fails with
  "Operation not supported"): add `vers=2.0` to the `Options=` line.
  Newer servers need nothing: the best version is chosen by itself.
- **A share without a password:** use `username=guest,password=` in
  `Options=`.
- **Why an IP address and the password in the file:** the usual helper
  (`mount.cifs`, which looks up names and reads separate password files)
  isn't always part of SteamOS, and installing it doesn't survive updates.
  The file is readable only by root, but programs running as you can see
  the mount options through `systemctl`, so use an account that can only
  read the videos. A password with a comma can't be written this way.
- **The name in the library** is the folder's: this guide's share shows
  as "share". To see another name, use another folder in every step,
  e.g. `~/NAS/Movies` (units `home-deck-NAS-Movies.mount` /
  `.automount`, `folder = ~/NAS/Movies`); the permission for `~/NAS`
  stays the same.
- **Another folder name:** unit files are named after the folder they
  mount: `/home/deck/NAS/share` → `home-deck-NAS-share.mount` /
  `.automount`. For another path, `systemd-escape -p --suffix=mount
  "/home/deck/NAS/My Share"` prints the name to use. A second share: a
  second folder in `~/NAS` with its own pair of units.
- **To unmount or remove it:** see [Unmounting or removing a
  share](#unmounting-or-removing-a-share) below.
- The app never writes to the share: it is mounted read-only (`ro`),
  and downloads and *Delete* refuse network folders anyway.
- **Desktop file search** (KDE's file indexer in Desktop Mode) may keep
  reading `~/NAS/share`, so the share is never released and the NAS doesn't
  sleep: exclude that folder from file search in Desktop Mode's settings.
- NFS shares aren't covered yet: SteamOS lacks the tools to mount them.

### Unmounting or removing a share

The commands use the names from the steps above (`~/NAS/share`,
`home-deck-NAS-share`); use yours if you chose another folder. Run them
in Konsole, in Desktop Mode.

**Unmount it for now** (it mounts again the next time it is opened, e.g.
from the app):

```sh
sudo systemctl stop home-deck-NAS-share.mount
```

**Keep it unmounted until the next restart** (opening the folder then
shows it empty; after a restart it works again):

```sh
sudo systemctl stop home-deck-NAS-share.automount home-deck-NAS-share.mount
```

**Remove it for good:**

1. In `~/.config/deckvideoplayer/config.ini`, delete the
   `folder = ~/NAS/share` line (or the line with your folder inside it).
2. Stop it and turn off mounting at startup:

   ```sh
   sudo systemctl disable --now home-deck-NAS-share.automount
   sudo systemctl stop home-deck-NAS-share.mount
   ```

3. Delete its two unit files and reload systemd:

   ```sh
   sudo rm /etc/systemd/system/home-deck-NAS-share.mount /etc/systemd/system/home-deck-NAS-share.automount
   sudo systemctl daemon-reload
   ```

4. The keep-list for SteamOS updates: if this was your only share,
   delete it:

   ```sh
   sudo rm /etc/atomic-update.conf.d/deckvideoplayer-nas.conf
   ```

   If it lists other shares too, remove only this share's two lines
   instead (`sudo nano /etc/atomic-update.conf.d/deckvideoplayer-nas.conf`).

5. Remove the empty folder, and `~/NAS` if no other share is in it:

   ```sh
   rmdir ~/NAS/share
   rmdir ~/NAS
   ```

   `rmdir` only removes empty folders. If it says the folder isn't
   empty, the share is still mounted: repeat step 2. Don't delete the
   folder's contents yourself while it is mounted: they are the files on
   your NAS.

6. If no other share is left in `~/NAS`, take back the app's
   permission:

   ```sh
   flatpak override --user --nofilesystem=/home/deck/NAS io.github.nicocarbone.DeckVideoPlayer
   ```

The share's credentials were only in the unit file deleted in step 3.
Nothing on the NAS changes.

## Troubleshooting

| Symptom | Check / fix |
|---|---|
| Controller does nothing, keyboard works | The mpv build lacks SDL2 gamepad support (only possible when running from source with a distro mpv). Use the Flatpak. In Steam, make sure the controller template is a gamepad layout. |
| HDR video looks washed out / badge says `HDR10 → SDR` | HDR is off in Steam display settings, or the gamescope layer extension is missing: `flatpak list --runtime \| grep VulkanLayer.gamescope`. Install it with the command above (branch must be `26.08`). |
| HDR works in other games but not here | Check that `gpu_context = auto` (it must resolve to `x11vk` in game mode). Run from Konsole inside a nested gamescope and look for `[Gamescope WSI] … hdr formats exposed to client: true`. |
| Refresh rate doesn't change | Only in game mode, only on Deck panels, not while VRR is on. Check Steam's **performance overlay** (it shows the real panel rate); the Quick Access Menu's refresh slider always shows Steam's own setting, not ours. The info panel (View) shows `48 Hz (requested)` on a Deck (gamescope's confirmation isn't visible to games there), `48 Hz (matched)` where it can confirm, `90 Hz (asked for 48 Hz)` if gamescope refused. Moving Steam's slider takes the rate back; the app asks again on the next file or when you unpause. Logs: `refresh rate: …` lines. To turn matching off: playback menu → *Match refresh rate*. |
| 4K AV1 video stutters on a Steam Deck (*Dropped* in the info panel keeps rising) | The Deck's hardware decoder can't keep up with some 4K AV1 videos. *Menu → Video → Decoding: Software* plays them smoother, at about twice the power. HEVC and 1080p AV1 are fine in hardware. |
| Software decoding (`Decoder: Software`) | Some formats have no hardware decoder (e.g. H.264 4:4:4, 10-bit H.264, MPEG-4 ASP). That's expected; it costs more battery. |
| Folder missing from the library | The path in `config.ini` must exist. The Flatpak can only see `~/Videos`, `~/Downloads`, the microSD card / USB drives (`/run/media`, `/media`) and `/mnt` (since v0.3, so a malicious video can't read the rest of your files). For another folder, run once in Konsole: `flatpak override --user --filesystem=/home/deck/Movies io.github.nicocarbone.DeckVideoPlayer` (your path; add `:ro` at the end of the path to keep the app from downloading to or deleting there). |
| *Download* fails with "Can't create …" | `download_folder` in `config.ini` must be inside one of the folders above. |
| DLNA folder says *No playable videos here* | The server lists those videos with an address the app won't use (shown under the message): outside the home network, not over HTTP, or not a video type. The log (see *Need logs* below) has a `dlna: skipped` line for each. Please report it with that line. |
| No *Download* entry | Only on Plex, Jellyfin and DLNA videos (not on network shares). Plex: a shared server must allow downloads (the owner's setting); Jellyfin: the user needs download permission. |
| No *Delete from this device…* entry | Only for video files in a library folder or on a drive of this device; never for server videos or network shares. |
| Need logs | Desktop Mode: `flatpak run io.github.nicocarbone.DeckVideoPlayer --msg-level=all=v --log-file=$HOME/Downloads/dvp.log`. In game mode, add `--msg-level=all=v --log-file=/home/deck/Downloads/dvp.log` to the end of the shortcut's launch options (after the app id). The log must go in Downloads or Videos: the app can't write to the home folder itself. |
| No *Download subtitles…* entry | No API key yet (see [above](#online-subtitles-opensubtitles)), or the video isn't a local file. |
| "No internet connection" when searching subtitles | The Deck is offline, or the Flatpak lacks network access: `flatpak info --show-permissions io.github.nicocarbone.DeckVideoPlayer` must list `network`. |
| "OpenSubtitles rejected the API key" / "login failed" | Check `api_key`, and use your username (not e-mail) with the right password. |
| No *TV speakers* or *Night mode* entry in the audio menu | `audio_passthrough` is set (compressed audio can't be filtered). |
| No *Headphone surround* entry in the audio menu | `audio_passthrough` is set (surround can't filter compressed audio), or the build lacks the `sofalizer` filter (log: `headphone surround: the sofalizer filter is not available`). |
| Plex server missing or "Can't reach …" | Menu → Plex account → Refresh server list. At home the Deck must reach the server on the LAN; away from home the server needs Remote Access. The app only uses encrypted `*.plex.direct` connections; some routers block those names (DNS rebinding protection). Allow `plex.direct` in the router, or set `allow_insecure_lan = yes` under `[plex]` in `config.ini` (plain http, home networks only). |
| Jellyfin server not listed in *Add a Jellyfin server…* | The search only reaches servers on the same network that answer Jellyfin's discovery (UDP port 7359; not Docker bridge networking). Add the server's address to `config.ini` (`server = http://…:8096` under `[jellyfin]`). |
| "Quick Connect is off on this server" | Turn it on in Jellyfin: Dashboard → General → Quick Connect. |
| "Use https for a server outside your home network" | Only home network addresses may use plain `http://`; give the server's `https://` address. |
| Plex video stutters away from home | No transcoding yet: the server's upload speed must exceed the file's bitrate. Try a lower-bitrate version of the video. |
| Returns to Steam immediately after updating to v0.3.3 (works in Desktop Mode) | The Steam shortcut names the old Flatpak branch (`--branch=master` in *Properties → Launch options*), typical when it was added with *Add a Non-Steam Game* or while Steam was running. Remove the `--branch=…` part, or close Steam and run the installer again: since v0.3.4 it repairs the shortcut. |
| About shows an older version after updating | Two copies are installed on different Flatpak branches (releases up to v0.3.2 used `master`, later ones and test builds `stable`) and Steam starts the old one. Run the v0.3.3+ installer again (it removes other copies), or in Konsole: `flatpak list --user --app --columns=ref,version` and `flatpak uninstall --user io.github.nicocarbone.DeckVideoPlayer//BRANCH` for the old one. Settings are kept. |
| Settings ignored | Typo in a key or value: the log shows `config.ini: unknown option …` / `invalid value …`. |
