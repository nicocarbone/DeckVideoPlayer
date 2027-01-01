-- Unit tests for the pure-logic modules. Runs inside mpv's Lua so the
-- mp.* API is available:
--
--   tests/run.sh
--
-- Exits mpv with status 0 on success, 1 on failure.

local here = mp.get_script_directory and mp.get_script_directory()
    or debug.getinfo(1, "S").source:match("@(.*)/[^/]*$")
local root = here .. "/../app/share/deckvideoplayer/mpv/scripts/deckplayer"
package.path = root .. "/?.lua;" .. package.path

local util = require "dvp.util"
local config = require "dvp.config"
local display = require "dvp.display"
local library = require "dvp.library"
local Resume = require "dvp.resume"
local media = require "dvp.media"
local Surround = require "dvp.surround"
local OS = require "dvp.opensubtitles"
local SubDL = require "dvp.subdownload"

local failures, count = 0, 0

local function check(name, cond, detail)
    count = count + 1
    if not cond then
        failures = failures + 1
        print("FAIL " .. name .. (detail and (": " .. detail) or ""))
    end
end

local function eq(name, got, want)
    check(name, got == want, string.format("got %s, want %s", tostring(got), tostring(want)))
end

-- Every module parses, also those the tests below don't load (browser,
-- player, main…): a syntax error there would only show when the app starts.
do
    local utils = require "mp.utils"
    local files = {root .. "/main.lua"}
    for _, name in ipairs(utils.readdir(root .. "/dvp", "files") or {}) do
        if name:match("%.lua$") then files[#files + 1] = root .. "/dvp/" .. name end
    end
    for _, f in ipairs(files) do
        local ok, err = loadfile(f)
        check("parses " .. f:match("[^/]+/[^/]+$"), ok ~= nil, err)
    end
    check("modules found", #files > 20)
    -- No accidental globals (a typo or a local declared after its use reads
    -- a global nil): checked in the bytecode where LuaJIT's jit.bc exists
    -- (the Flatpak's mpv); skipped elsewhere.
    local has_bc, bc = pcall(require, "jit.bc")
    if has_bc then
        local allowed = {}
        for n in ([[mp require string table math os io tostring tonumber type pairs ipairs select pcall error
            setmetatable getmetatable print collectgarbage next unpack rawget rawset rawequal debug package
            jit assert xpcall bit load loadfile loadstring _G _VERSION testing]]):gmatch("%S+") do
            allowed[n] = true
        end
        for _, f in ipairs(files) do
            local fn = loadfile(f)
            if fn then
                local out, bad = {}, {}
                bc.dump(fn, {write = function(_, t) out[#out + 1] = t end, flush = function() end}, true)
                for op, name in table.concat(out):gmatch("(G[GS]ET)%s+%d+%s+%d+%s*;%s*\"([^\"]+)\"") do
                    if op ~= "GGET" or not allowed[name] then bad[#bad + 1] = op .. " " .. name end
                end
                check("no stray globals in " .. f:match("[^/]+$"), #bad == 0, table.concat(bad, ", "))
            end
        end
    end
end

-- util ------------------------------------------------------------------
eq("format_time short", util.format_time(65), "1:05")
eq("format_time hours", util.format_time(3725), "1:02:05")
eq("format_time forced", util.format_time(65, true), "0:01:05")
eq("format_time nil", util.format_time(nil), "0:00")
check("natural order", util.natural_key("Episode 2") < util.natural_key("Episode 10"))
check("natural case", util.natural_key("apple") < util.natural_key("Banana"))
eq("utf8_len", util.utf8_len("Españolá"), 8)
eq("utf8_truncate", util.utf8_truncate("Mañana es otro día", 7), "Mañana…")
eq("utf8_truncate fits", util.utf8_truncate("corto", 10), "corto")
eq("extension", util.extension("Movie.Name.MKV"), "mkv")
eq("strip_extension", util.strip_extension("a.b.mkv"), "a.b")
eq("basename", util.basename("/a/b/c/"), "c")
eq("dirname", util.dirname("/a/b/c"), "/a/b")
eq("ass_escape", util.ass_escape("{x}\\n"), "\\{x}\\\239\187\191n")
eq("expand_path", util.expand_path("~/Videos/"), (os.getenv("HOME") or "") .. "/Videos")
local parts = util.split("a; b ;;c", ";")
eq("split count", #parts, 3)
eq("split item", parts[2], "b")

-- config ------------------------------------------------------------------
local cfg, warnings = config.from_text([[
# comment
[library]
folder = ~/Videos
folder = /run/media/deck/SD/Movies ; /mnt/nas
removable_media = no

[playback]
seek_short = 5
subtitles = ALWAYS
resume = maybe
bogus = 1

[display]
refresh_prefer = high
]])
eq("folders", #cfg.library.folder, 3)
eq("folder 3", cfg.library.folder[3], "/mnt/nas")
eq("bool", cfg.library.removable_media, false)
eq("number", cfg.playback.seek_short, 5)
eq("enum case-insensitive", cfg.playback.subtitles, "always")
eq("invalid bool falls back", cfg.playback.resume, true)
eq("enum", cfg.display.refresh_prefer, "high")
eq("default kept", cfg.playback.seek_long, 60)
eq("warnings", #warnings, 2)
local dcfg = config.from_text("")
eq("default folder", dcfg.library.folder[1], "~/Videos")

-- display -----------------------------------------------------------------
local oled = display.parse_rates("45,47,48,49,50,51,53,55,56,59,60,62,64,65,66,68,72,73,76,77,78,80,81,82,84,85,86,87,88,90")
eq("23.976 low", display.choose_rate(24000 / 1001, oled, "low"), 48)
eq("23.976 high", display.choose_rate(24000 / 1001, oled, "high"), 72)
eq("24 low", display.choose_rate(24, oled, "low"), 48)
eq("25 low", display.choose_rate(25, oled, "low"), 50)
eq("25 high (no 75 on OLED)", display.choose_rate(25, oled, "high"), 50)
eq("29.97 high", display.choose_rate(30000 / 1001, oled, "high"), 90)
eq("50 fps", display.choose_rate(50, oled, "low"), 50)
eq("59.94 fps", display.choose_rate(60000 / 1001, oled, "low"), 60)
eq("unmatched", display.choose_rate(23.5, display.parse_rates("40-44"), "low"), nil)
local lcd = display.parse_rates("40-60")
eq("lcd range size", #lcd, 21)
eq("lcd 24", display.choose_rate(24, lcd, "low"), 48)
eq("lcd 30", display.choose_rate(30, lcd, "low"), 60)
eq("no fps", display.choose_rate(nil, lcd, "low"), nil)
local hi = display.parse_helper_info("connector=eDP-1 internal=1 only_refresh=1 rates=45,47,48,90\n")
eq("helper connector", hi.connector, "eDP-1")
check("helper internal", hi.internal)
eq("helper rates", #hi.rates, 4)
eq("helper rate pick", display.choose_rate(24, hi.rates, "low"), 48)
local hx = display.parse_helper_info("connector=HDMI-A-1 internal=0 only_refresh=1 rates=")
check("helper external", not hx.internal)
eq("helper no rates", #hx.rates, 0)
-- back from a video (D102): the rate asked for, and whether it changes
local function plan(...)
    local target, switches = display.restore_plan(...)
    return tostring(target) .. " " .. tostring(switches)
end
eq("restore: 48 Hz back to native 90", plan(48, 90, 90), "0 true")
eq("restore: 90 Hz (a 30 fps video) back to native 90", plan(90, 90, 90), "0 false")
eq("restore: back to the 60 Hz chosen in Steam", plan(48, 60, 90), "60 true")
eq("restore: 60 Hz back to the 60 Hz chosen in Steam", plan(60, 60, 90), "60 false")
eq("restore: the rate before unknown", plan(48, false, 90), "0 true")
eq("restore: nothing asked for", plan(nil, 90, 90), "0 false")
-- opening a video (D103): the rate it switches from
eq("rate in effect: the one asked for", display.rate_in_effect(48, false, 90), 48)
eq("rate in effect: native at first", display.rate_in_effect(nil, false, 90), 90)
eq("rate in effect: native, the rate before was the highest", display.rate_in_effect(nil, 90, 90), 90)
eq("rate in effect: back to the 60 Hz chosen in Steam", display.rate_in_effect(nil, 60, 90), 60)
-- refresh requests (D103, D104), the helper and timers stubbed (game mode:
-- gamescope's answer unreadable)
do
    local cn, spn, at = mp.command_native, mp.set_property_number, mp.add_timeout
    local sets, overrides, timers, rates = {}, {}, {}, "45,48,50,60,90"
    mp.command_native = function(t)
        if t.name == "subprocess" and tostring(t.args[1]):match("dvp%-gamescope%-refresh$") then
            if t.args[2] == "set" then sets[#sets + 1] = t.args[3] end
            return {status = 0, stdout = "connector=eDP-1 internal=1 only_refresh=1 rates=" .. rates .. "\n"}
        end
        return cn(t)
    end
    mp.set_property_number = function(k, v)
        if k == "display-fps-override" then
            overrides[#overrides + 1] = v
            return true
        end
        return spn(k, v)
    end
    mp.add_timeout = function()
        local t = {on = true}
        function t.kill(self) self.on = false end
        function t.is_enabled(self) return self.on end
        timers[#timers + 1] = t
        return t
    end
    local ok, err = pcall(function()
        local d = display.new((config.from_text("[display]\ndevice = deck-oled\nrefresh_prefer = low\n")))
        d.refresh_possible = true
        d.current_hz = function() return nil end
        local hz, sw = d:match(24)
        check("match: 24 fps from native 90 Hz, a switch", hz == 48 and sw == true and sets[1] == "48")
        timers[#timers].on = false
        hz, sw = d:match(24000 / 1001)
        check("match: the next episode at 48 Hz, no switch, its rate kept for mpv (XVIII 2.4)",
              hz == 48 and sw == false and #sets == 2 and #overrides == 0)
        d:reassert()
        check("reassert: not while the request is being checked (XVIII 1.1)", #sets == 2)
        timers[#timers].on = false
        d:reassert()
        check("reassert: asked again later", #sets == 3 and sets[3] == "48")
        hz, sw = d:match(nil)
        check("match: no frame rate, back to native, a switch (XVIII 1.3)", hz == nil and sw == true and sets[4] == "0")
        hz, sw = d:match(nil)
        check("match: no frame rate again, nothing to give back", hz == nil and sw == false and #sets == 4)
        local before = #overrides
        hz, sw = d:match(30)
        check("match: 30 fps to 60 Hz, a switch", hz == 60 and sw == true and #overrides == before)
        hz, sw = d:match(24)
        check("match: a new rate, mpv measures until it is checked", hz == 48 and sw == true
              and #overrides == before + 1 and overrides[#overrides] == 0)
        check("may switch: rates known", d:may_switch())
        rates = ""
        hz, sw = d:match(24)
        check("match: docked to a screen of one rate, back to native, a switch", hz == nil and sw == true)
        check("may switch: not on that screen", not d:may_switch())
    end)
    mp.command_native, mp.set_property_number, mp.add_timeout = cn, spn, at
    check("refresh requests: no error", ok, tostring(err))
end
check("restore: a dark moment only on a Deck OLED", display.switch_blanks({device = "deck-oled"})
    and not display.switch_blanks({device = "deck-lcd"}) and not display.switch_blanks({device = "tv"}))

-- library ------------------------------------------------------------------
eq("display_name clean", library.display_name("The.Movie.2019.1080p.mkv", false, true), "The Movie 2019 1080p")
eq("display_name spaces kept", library.display_name("My Movie (2019).mkv", false, true), "My Movie (2019)")
eq("display_name raw", library.display_name("A_B.mkv", false, false), "A_B")
eq("display_name dir", library.display_name("Season.1", true, true), "Season 1")
local mi = table.concat({
    "22 1 0:21 / /proc rw - proc proc rw",
    "120 30 179:1 / /run/media/deck/SD\\040Card rw - ext4 /dev/mmcblk0p1 rw",
    "121 30 8:1 / /run/media/deck rw - tmpfs tmpfs rw",
    "122 30 8:2 / /media/usb rw - vfat /dev/sdb1 rw",
}, "\n")
local points = library.parse_mountinfo(mi)
eq("mountinfo count (tmpfs skipped)", #points, 2)
eq("mountinfo escape", points[1].path, "/run/media/deck/SD Card")
eq("mountinfo source", points[1].source, "/dev/mmcblk0p1")
local function rinfo(path, source)
    local kind, name = library.removable_info(path, source)
    return kind .. "|" .. name
end
eq("sd uuid", rinfo("/run/media/deck/9f3b6c2e-1d4a-4b7e-8c21-5a6e7f8091ab", "/dev/mmcblk0p1"), "sdcard|SD Card")
eq("sd serial", rinfo("/run/media/deck/1A2B-3C4D", "/dev/mmcblk0p1"), "sdcard|SD Card")
eq("sd kernel name", rinfo("/run/media/mmcblk0p1", "/dev/mmcblk0p1"), "sdcard|SD Card")
eq("sd labelled", rinfo("/run/media/deck/Movies", "/dev/mmcblk0p1"), "sdcard|SD Card (Movies)")
eq("usb labelled", rinfo("/run/media/deck/KINGSTON", "/dev/sdb1"), "usb|KINGSTON")
eq("usb unlabelled", rinfo("/run/media/deck/0123-4567", "/dev/sda1"), "usb|USB drive")
eq("other", rinfo("/media/nas", "server:/export"), "removable|nas")

-- resume -------------------------------------------------------------------
check("finished near end", Resume.is_finished(3550, 3600))
check("not finished", not Resume.is_finished(3000, 3600))
check("short clip finished", Resume.is_finished(38, 40))
check("short clip not finished", not Resume.is_finished(20, 40))
local r = Resume.new(nil)
r:update("/x.mkv", 100, 3600, "2", "no")
eq("resume position", r:position("/x.mkv"), 100)
r:update("/x.mkv", 10, 3600, "2", "no")
eq("too early", r:position("/x.mkv"), nil)
r:update("/x.mkv", 3590, 3600, "2", "no")
check("watched", r:is_watched("/x.mkv"))
eq("watched has no position", r:position("/x.mkv"), nil)

-- recently played: newest first, gone files skipped, marking isn't playing
local rr = Resume.new(nil)
rr.entries = {
    ["/old.mkv"] = {t = 100, pos = 50},            -- entry from before v0.3.1
    ["/a.mkv"] = {t = 300, played = 300},
    ["/b.mkv"] = {t = 200, played = 200},
    ["/gone.mkv"] = {t = 400, played = 400},
    ["/hidden.mkv"] = {t = 500, played = false},
}
local exists = function(p) return p ~= "/gone.mkv" end
eq("recent order", table.concat(rr:recent(5, exists), " "), "/a.mkv /b.mkv /old.mkv")
eq("recent limit", table.concat(rr:recent(2, exists), " "), "/a.mkv /b.mkv")
eq("recent off", #rr:recent(0, exists), 0)
rr:mark_watched("/new.mkv")
check("marked not recent", rr.entries["/new.mkv"].played == false)
rr:hide_recent("/a.mkv")
eq("hidden keeps position", rr.entries["/a.mkv"].t, 300)
eq("hide recent", table.concat(rr:recent(5, exists), " "), "/b.mkv /old.mkv")
rr:update("/a.mkv", 100, 3600)
eq("played again is recent", rr:recent(1, exists)[1], "/a.mkv")
rr:mark_unwatched("/a.mkv")
check("unwatched stays recent", rr:recent(1, exists)[1] == "/a.mkv" and not rr:position("/a.mkv"))
rr:mark_unwatched("/new.mkv")
eq("unwatched never played dropped", rr.entries["/new.mkv"], nil)
-- entries from before v0.3.1 (no `played`): marking keeps their place
local legacy = Resume.new(nil)
legacy.entries = {["/l.mkv"] = {t = 100, pos = 50, duration = 3600}, ["/n.mkv"] = {t = 200, played = 200}}
legacy:mark_watched("/l.mkv")
eq("legacy watched keeps place", table.concat(legacy:recent(5), " "), "/n.mkv /l.mkv")
legacy.entries["/m.mkv"] = {t = 50, pos = 60, duration = 3600}
legacy:mark_unwatched("/m.mkv")
check("legacy unwatched stays recent", legacy.entries["/m.mkv"] ~= nil and legacy.entries["/m.mkv"].played == 50)

-- media --------------------------------------------------------------------
eq("lang", media.language("spa"), "Spanish")
eq("lang unknown", media.language("xyz"), "XYZ")
eq("lang und", media.language("und"), nil)
eq("label und uses title", media.track_label({id = 1, lang = "und", title = "Stereo mix"}), "Stereo mix")
eq("label und no title", media.track_label({id = 3, lang = "und"}), "Track 3")
eq("codec dts-hd", media.codec("dts", "DTS-HD MA"), "DTS-HD MA")
eq("track label", media.track_label({id = 1, lang = "eng", title = "Commentary"}), "English · Commentary")
eq("track detail", media.track_detail({type = "audio", codec = "truehd", ["demux-channel-count"] = 8, default = true}),
    "TrueHD · 7.1 · Default")
eq("res 4k", media.resolution_badge(3840, 1600), "4K")
eq("res 1080p scope", media.resolution_badge(1920, 800), "1080p")

eq("external sub detail", media.track_detail({type = "sub", codec = "subrip", external = true, forced = true}),
    "External · Forced")
eq("lang pt-br", media.language("pt-br"), "Portuguese (Brazil)")
eq("lang region", media.language("es-419"), "Spanish (Latin America)")
eq("lang country", media.language("en-US"), "English (US)")
eq("lang youtube original", media.language("en-orig"), "English (original)")
eq("lang unknown with region", media.language("xx-YY"), "XX-YY")

local sbc, sbp = media.sub_brightness(1, 203)
eq("sub brightness full", sbc .. " " .. sbp, "#FFFFFF 203")
sbc, sbp = media.sub_brightness(0.5, 203)
eq("sub brightness half", sbc .. " " .. sbp, "#808080 44")
eq("sub brightness floor", select(2, media.sub_brightness(0.3, 20)), 10)

-- surround -----------------------------------------------------------------
eq("lavfi escape", Surround.escape_lavfi("/a b:c,[d]'e\\f"), "/a b\\\\:c\\,\\[d\\]\\\\\\'e\\\\\\\\f")
local fstr = Surround.filter_string("/x/h.sofa", 6)
local graph = "sofalizer=sofa=/x/h.sofa:gain=0:lfegain=3:type=freq,volume=12.5dB,"
    .. "alimiter=limit=0.891:attack=5:release=50:level=0"
eq("surround filter", fstr, "@dvp-surround:lavfi=graph=%" .. #graph .. "%" .. graph)
-- 5.1 surrounds at 120° (D57), by layout index; 7.1 keeps sofalizer's positions
local g51 = Surround.filter_string("/x/h.sofa", 6, "5.1(side)")
eq("surround 5.1 speakers", g51:find(":type=freq:speakers=4 120|5 240,volume=12.5dB,", 1, true) ~= nil, true)
eq("surround 5.1 back speakers", Surround.filter_string("/x/h.sofa", 6, "5.1"):find("speakers=4 120|5 240", 1, true) ~= nil, true)
eq("surround 7.1 default speakers", Surround.filter_string("/x/h.sofa", 8, "7.1"):find("speakers", 1, true), nil)
-- sofalizer takes 3 dB per input channel: same dialogue level for any layout
eq("surround gain 7.1", Surround.gain(8), 18.5)
eq("surround gain 4.0", Surround.gain(4), 6.5)

-- TV speaker mix (D75) ------------------------------------------------------------
local TvMix = require "dvp.tvmix"
local lim = "," .. TvMix.LIMITER
eq("tvmix 5.1(side)", TvMix.graph("5.1(side)"),
   "pan=stereo|FL=0.7071*FL+1*FC+0.3536*LFE+0.5*SL|FR=0.7071*FR+1*FC+0.3536*LFE+0.5*SR" .. lim)
eq("tvmix 5.1 back", TvMix.graph("5.1"),
   "pan=stereo|FL=0.7071*FL+1*FC+0.3536*LFE+0.5*BL|FR=0.7071*FR+1*FC+0.3536*LFE+0.5*BR" .. lim)
eq("tvmix 7.1", TvMix.graph("7.1"),
   "pan=stereo|FL=0.7071*FL+1*FC+0.3536*LFE+0.5*BL+0.5*SL|FR=0.7071*FR+1*FC+0.3536*LFE+0.5*BR+0.5*SR" .. lim)
-- order-independent: ALSA order gives the same terms in its own order
check("tvmix 5.1(alsa)", TvMix.graph("5.1(alsa)"):find("pan=stereo|FL=0.7071*FL+0.5*BL+1*FC+0.3536*LFE|", 1, true) == 1)
-- centre-type channels other than dialogue go to both sides at -3 dB
check("tvmix back centre", TvMix.graph("6.1"):find("FL=0.7071*FL+1*FC+0.3536*LFE+0.3536*BC+0.5*SL|", 1, true) ~= nil)
eq("tvmix explicit layout", TvMix.graph("fl-fr-fc"), "pan=stereo|FL=0.7071*FL+1*FC|FR=0.7071*FR+1*FC" .. lim)
eq("tvmix stereo", TvMix.graph("stereo"), nil)
eq("tvmix mono", TvMix.graph("mono"), nil)
eq("tvmix no centre", TvMix.graph("quad"), nil)
eq("tvmix 2.1", TvMix.graph("2.1"), nil)
eq("tvmix unknown speaker", TvMix.graph("fl-fr-fc-na"), nil)
eq("tvmix unknown layout", TvMix.graph("unknown6"), nil)
eq("tvmix nil", TvMix.graph(nil), nil)
check("tvmix 22.2", TvMix.graph("22.2") ~= nil)
-- pan reads names as letters only: no LFE2 term (ISSUES.md XI 1.1)
check("tvmix 22.2 without LFE2", not TvMix.graph("22.2"):find("LFE2", 1, true)
    and TvMix.graph("22.2"):find("0.3536*LFE+", 1, true) ~= nil)
-- every generated graph uses only letter-only channel names
for name in pairs(TvMix.LAYOUTS) do
    local g = TvMix.graph(name)
    if g then check("tvmix names " .. name, not g:match("%*%u+%d")) end
end
eq("tvmix filter", TvMix.filter_string("pan=x"), "@dvp-tvmix:lavfi=graph=%5%pan=x")

-- intro / credits markers (D47) --------------------------------------------------
local Markers = require "dvp.markers"
local mks = Markers.from_plex({Marker = {
    {type = "credits", startTimeOffset = 2580000, endTimeOffset = 2645000, final = true},
    {type = "intro", startTimeOffset = 499000, endTimeOffset = 559000},
    {type = "commercial", startTimeOffset = 1000000, endTimeOffset = 1060000},
    {type = "intro", startTimeOffset = 10000, endTimeOffset = 10500},   -- too short
}})
eq("markers kept", #mks, 2)
eq("markers sorted", mks[1].kind .. " " .. mks[2].kind, "intro credits")
eq("marker seconds", mks[1].start .. "-" .. mks[1].stop, "499-559")
eq("no markers", #Markers.from_plex({}), 0)
eq("at intro", Markers.at(mks, 500), mks[1])
eq("before intro", Markers.at(mks, 498.9), nil)
eq("intro last second", Markers.at(mks, 558.5), nil)
eq("at credits", Markers.at(mks, 2600), mks[2])
eq("skip intro", Markers.action(mks[1], true, true).target, 559)
eq("next episode", Markers.action(mks[2], true, true).label, "Next episode")
eq("next video", Markers.action(mks[2], true, false).label, "Next video")
eq("credits at the end", Markers.action(mks[2], false, true).label, "Skip credits")
eq("mid-film credits", Markers.action({kind = "credits", start = 10, stop = 20, final = false}, true, true).label,
    "Skip credits")

-- night mode (D46) ---------------------------------------------------------------
local NightMode = require "dvp.nightmode"
eq("night filter", NightMode.filter_string("acompressor"), "@dvp-night:lavfi=graph=%11%acompressor")
check("night graph", NightMode.GRAPH:match("^acompressor=.*,alimiter=.*level=0$") ~= nil)
-- the detector follows the loudest channel, or centre-only dialogue in 5.1
-- would be measured 15 dB low (ISSUES.md Part VI 1.1)
check("night link max", NightMode.GRAPH:match("acompressor=[^,]*link=maximum") ~= nil)

-- opensubtitles ---------------------------------------------------------------
local function bytes(n, f)
    local t = {}
    for i = 0, n - 1 do t[#t + 1] = string.char(f(i)) end
    return table.concat(t)
end
local head = bytes(65536, function(i) return (i * 7 + 3) % 256 end)
local tail = bytes(65536, function(i) return (i * 13 + 5) % 256 end)
-- Expected values computed with the reference Python implementation.
eq("moviehash >4GiB", OS.moviehash_from(5000000123, head, tail), "20a01fa149a5f27b")
local ff = string.rep("\255", 65536)
eq("moviehash wraps", OS.moviehash_from(200000, ff, ff), "000000000002cd40")

local function release(path)
    local r = OS.parse_release(path)
    return string.format("%s|%s|%s|%s", r.title, tostring(r.year), tostring(r.season), tostring(r.episode))
end
eq("release movie", release("/v/The.Test.Movie.2024.1080p.BluRay.x264.mkv"), "The Test Movie|2024|nil|nil")
eq("release parens", release("/v/A Long Film (2023).mkv"), "A Long Film|2023|nil|nil")
eq("release year title", release("/v/2001.A.Space.Odyssey.1968.mkv"), "2001 A Space Odyssey|1968|nil|nil")
eq("release no year", release("/v/Charlotte's Web.mkv"), "Charlotte's Web|nil|nil|nil")
eq("release junk", release("/v/Movie.Name.WEB-DL.mkv"), "Movie Name|nil|nil|nil")
eq("release episode", release("/v/Show.Name.S02E05.720p.mkv"), "Show Name|nil|2|5")
eq("release 1x02", release("/v/Show Name - 1x02 - Pilot.mkv"), "Show Name|nil|1|2")
eq("release folder", release("/v/Series/Great Show (2019)/Season 1/S01E03.mkv"), "Great Show|nil|1|3")
eq("release group tag", release("/v/[Group] Anime Title - S01E12.mkv"), "Anime Title|nil|1|12")

eq("languages map", table.concat(OS.languages("spa, eng,pob"), ","), "es,en,pt-br")
eq("languages default", table.concat(OS.languages(""), ","), "en")
eq("languages dedupe", table.concat(OS.languages("en,eng,xx-yy"), ","), "en,xx-yy")
eq("query string", OS.query_string({query = "Show Name & Co", languages = "en,es", season_number = 2}),
    "languages=en%2Ces&query=show+name+%26+co&season_number=2")
eq("curl quote", OS.curl_quote('a"b\\c\nd'), '"a\\"b\\\\c\\nd"')

local parsed = OS.parse_results({data = {
    {attributes = {language = "EN", release = "Rel.A", download_count = 1500, moviehash_match = true,
                   files = {{file_id = 1, file_name = "a.srt"}}}},
    {attributes = {language = "es", release = "", download_count = 10, hearing_impaired = true,
                   files = {{file_id = 2, file_name = "b.srt"}}}},
    {attributes = {language = "en", release = "Rel.C", download_count = 90000, files = {}}},
    {attributes = {language = "en", release = "Rel.D", download_count = 90000, ai_translated = true,
                   files = {{file_id = 4}}}},
    {attributes = {language = "en", release = "Rel.E", download_count = 5,
                   files = {{file_id = 5}}}},
}})
eq("results parsed", #parsed, 4)
eq("results release fallback", parsed[2].release, "b.srt")
local ranked = OS.rank({parsed, {parsed[1]}}, {"es", "en"})
eq("rank dedupe", #ranked, 4)
eq("rank language first", ranked[1].file_id, 2)
eq("rank exact match", ranked[2].file_id, 1)
eq("rank human before machine", ranked[3].file_id, 5)
eq("result value exact", OS.result_value(parsed[1]), "Exact")
eq("result value sdh", OS.result_value(parsed[2]), "SDH")
eq("result value count", OS.result_value({downloads = 1500}), "1.5k ↓")
eq("result value round count", OS.result_value({downloads = 2000}), "2k ↓")
eq("error quota", OS.error_message(406, {reset_time = "5 hours"}), "Daily download limit reached (resets in 5 hours)")
eq("error login", OS.error_message(401, nil, "login"), "OpenSubtitles login failed: check username and password")
eq("error network", OS.error_message(nil, "No internet connection"), "No internet connection")

eq("sub file name", SubDL.file_name("Rel/Name: Cut?.srt", "pt-br", 123), "Rel Name Cut #123.pt-br.srt")
eq("sub file name empty", SubDL.file_name("", "en", 7), "Subtitles #7.en.srt")
eq("sub file name no id", SubDL.file_name("A", "en"), "A.en.srt")
local pid = SubDL.parse_file_name("The.Movie.2024 #9876.en.srt")
check("parse sub file id", pid.title == "The.Movie.2024" and pid.file_id == "9876" and pid.lang == "en",
    tostring(pid.title) .. "|" .. tostring(pid.file_id))
local pf = SubDL.parse_file_name("The.Movie.2024.WEB.en.srt")
eq("parse sub file title", pf.title, "The.Movie.2024.WEB")
eq("parse sub file lang", pf.lang, "en")
eq("parse sub file lang region", SubDL.parse_file_name("X.pt-br.srt").lang, "pt-br")

-- ui text measuring -----------------------------------------------------------
local ui = require "dvp.ui"
check("width wide > narrow", ui.text_width("WWWW", 20) > 2 * ui.text_width("iiii", 20))
check("width bold wider", ui.text_width("Movie", 20, true) > ui.text_width("Movie", 20))
-- Calibrated on a real render: this 96-char string is ~955 units at size 23.
local measured = "English · The.Movie.Title.2024.1080p.BluRay.x264.DTS-HD.MA.5.1-SOMEGROUP.Extra.Long.Release.Name"
local est = ui.text_width(measured, 23)
check("width calibration", est > 900 and est < 1010, tostring(est))
eq("fit keeps short", ui.fit_text("Short", 20, 500), "Short")
local w1x = ui.text_width("1x", 23)
eq("fit exact width", ui.fit_text("1x", 23, (w1x + 44) - 44), "1x")
local fitted = ui.fit_text(measured, 23, 300)
check("fit ends with ellipsis", fitted:sub(-3) == "…", fitted)
check("fit within width", ui.text_width(fitted, 23) <= 300, tostring(ui.text_width(fitted, 23)))
check("fit capitals shorter", util.utf8_len(ui.fit_text(string.rep("W", 60), 20, 200))
    < util.utf8_len(ui.fit_text(string.rep("i", 60), 20, 200)))
eq("marquee rests first", ui.marquee_offset(0.5, 100), 0)
check("marquee scrolls", ui.marquee_offset(2.0, 100) > 0)
eq("marquee stops at end", ui.marquee_offset(1.2 + 100 / 45 + 0.5, 100), 100)
eq("marquee finishes", ui.marquee_offset(1000, 100), nil)

-- http ------------------------------------------------------------------------
local http = require "dvp.http"
local cfgtext = http.curl_config({url = "https://x/y?a=1", headers = {["X-Token"] = 'se"cret'},
                                  method = "POST", timeout = 7})
check("curl url", cfgtext:find('url = "https://x/y?a=1"', 1, true) ~= nil, cfgtext)
check("curl header quoted", cfgtext:find('header = "X-Token: se\\"cret"', 1, true) ~= nil, cfgtext)
check("curl method", cfgtext:find('request = "POST"', 1, true) ~= nil)
check("curl timeout", cfgtext:find("max-time = 7", 1, true) ~= nil)
check("curl no redirects by default", http.curl_config({url = "u"}):find("location", 1, true) == nil)
check("curl follow on request", http.curl_config({url = "u", follow = true}):find("location", 1, true) ~= nil)
check("curl http(s) only", cfgtext:find('proto = "=http,https"', 1, true) ~= nil)
check("curl https-only redirects", cfgtext:find('proto-redir = "=https"', 1, true) ~= nil)
check("curl max size", http.curl_config({url = "u", max_size = 99}):find("max-filesize = 99", 1, true) ~= nil)
local code, body = http.parse_result({status = 0, stdout = '{"a":1}\n200'})
check("http parse json", code == 200 and type(body) == "table" and body.a == 1)
code, body = http.parse_result({status = 7, stderr = "x"})
check("http parse failure", code == nil and body == "Cannot connect to the server", tostring(body))
eq("http query", http.query_string({b = "x y", a = "Z"}), "a=Z&b=x+y")

-- library sort ------------------------------------------------------------------
local ents = library.sort_entries({
    {label = "E10 · Ten", is_dir = false, mtime = 1}, {label = "E2 · Two", is_dir = false, mtime = 3},
    {label = "Season 1", is_dir = true}, {label = "Abyss", name = "Abyss", sort_name = nil, is_dir = false, mtime = 2},
}, "name")
eq("sort dirs first", ents[1].label, "Season 1")
eq("sort natural", ents[2].label .. "|" .. ents[3].label .. "|" .. ents[4].label, "Abyss|E2 · Two|E10 · Ten")
library.sort_entries(ents, "date")
eq("sort by date", ents[2].label, "E2 · Two")

-- lists of online videos: list order or date (D100) ---------------------------
do
    -- back from a video (D102): ready but not drawn while the screen goes dark
    local Browser = require "dvp.browser"
    local b = setmetatable({active = true, dark = true,
        marquee = {begin = function() error("drawn while dark") end}}, Browser)
    check("library not drawn while dark", pcall(Browser.render, b))
    local drawn = 0
    b.render = function() drawn = drawn + 1 end
    b:reveal()
    b:reveal()
    check("library drawn once, when revealed", drawn == 1 and not b.dark)
end

do
    local function labels(list)
        local out = {}
        for _, e in ipairs(list) do out[#out + 1] = e.label end
        return table.concat(out, " ")
    end
    local list = {
        {label = "a", pos = 1, date = 100}, {label = "b", pos = 2},
        {label = "C", pos = 3, is_dir = true, date = 300}, {label = "d", pos = 4, date = 200},
        {label = "e", pos = 5}, {label = "F", pos = 6, is_dir = true, date = 200},
    }
    local same = library.sort_list(list, "date")
    check("sort_list in place", same == list)
    eq("sort_list date: newest first, folders mixed, undated last in list order", labels(list), "C d F a b e")
    eq("sort_list list order", labels(library.sort_list(list, "list")), "a b C d e F")
    eq("sort_list undated only", labels(library.sort_list({{label = "y", pos = 2}, {label = "x", pos = 1}}, "date")),
       "x y")
    list.skipped = {count = 1}
    library.sort_list(list, "date")
    check("sort_list keeps the list's fields", list.skipped and list.skipped.count == 1)

    local Browser = require "dvp.browser"
    local toasts = {}
    local menu_open = false
    local function browser(kind, entries)
        local b = setmetatable({
            ctx = {servers = {item_for = function() end, recent_key = function() end},
                   toast = function(t) toasts[#toasts + 1] = t end,
                   menu = {is_open = function() return menu_open end}},
            stack = {{path = "/l", server = kind and {backend = "online", kind = kind} or nil}},
            cursor = {}, entries = entries, selected = 1, scroll = 0, sort = "name", list_sort = "list",
            render = function() end}, Browser)
        return b
    end
    local function rows()
        return {{label = "a", path = "a", pos = 1, date = 100}, {label = "b", path = "b", pos = 2},
                {label = "c", path = "c", pos = 3, is_dir = true, date = 300}}
    end
    local b = browser("list", rows())
    check("list sortable", b:sortable() and b:online_listing())
    check("playlist sortable", browser("playlist", {}):sortable() and browser("playlist", {}):online_listing())
    check("continue watching not sortable", not browser("ondeck", {}):sortable())
    check("folder not an online listing", browser(nil, {}):sortable() and not browser(nil, {}):online_listing())
    eq("label list order", b:sort_label(), "list order")
    b.selected = 2
    b:toggle_sort()
    eq("Y in a list: by date", b.list_sort .. " " .. b.sort, "date name")
    eq("Y in a list: sorted", labels(b.entries), "c a b")
    eq("Y in a list: cursor follows", b.entries[b.selected].label, "b")
    eq("Y in a list: toast", toasts[#toasts], "Sorted by date, newest first")
    eq("label date", b:sort_label(), "date")
    b:toggle_sort()
    eq("Y again: list order", labels(b.entries), "a b c")
    eq("Y again: toast", toasts[#toasts], "Sorted by list order")
    b.selected = 1
    b:toggle_sort()
    eq("Y on the first row: stays there", b.selected .. " " .. b.entries[1].label, "1 c")
    local f = browser(nil, {{label = "z", name = "z", path = "z", mtime = 1}, {label = "y", name = "y", path = "y", mtime = 2}})
    f:toggle_sort()
    eq("Y in a folder: folder sort only", f.sort .. " " .. f.list_sort, "date list")
    eq("Y in a folder: date added", toasts[#toasts], "Sorted by date added")

    -- Dates arriving while sorted by date: rows move, the cursor stays on
    -- the first row if it was there, else on its entry.
    b = browser("list", rows())
    b.list_sort = "date"
    b:sort_entries()
    eq("by date at once", labels(b.entries), "c a b")
    b.entries[3].date = 400   -- b
    b:entries_changed()
    eq("arrived: re-sorted", labels(b.entries), "b c a")
    eq("arrived: first row stays first", b.selected, 1)
    b.selected = 3            -- a
    b.entries[2].date = 50    -- c
    b:entries_changed()
    eq("arrived again", labels(b.entries), "b a c")
    eq("arrived: cursor on its entry", b.entries[b.selected].label, "a")
    b.loading = true
    b.entries[3].date = 500
    b:entries_changed()
    eq("loading: not sorted", labels(b.entries), "b a c")
    b.loading = nil
    b.list_sort = "list"
    b:entries_changed()
    eq("list order: not sorted", labels(b.entries), "b a c")
    f = browser(nil, {{label = "z", path = "z", date = 1}, {label = "y", path = "y", date = 2}})
    f.list_sort = "date"
    f:entries_changed()
    eq("folder: not sorted by date", labels(f.entries), "z y")

    -- Under a menu (ISSUES.md XVII 1.1, D101): its rows act on the entry
    -- selected when it opened, so nothing moves until it closes, and Sort
    -- by from the menu follows that entry.
    b = browser("list", rows())
    b.list_sort = "date"
    b:sort_entries()
    menu_open = true
    b.entries[3].date = 400   -- b, behind the menu on row 1's entry c
    b:entries_changed()
    check("menu open: dates wait", labels(b.entries) == "c a b" and b.order_stale and b.selected == 1)
    menu_open = false
    b:menu_closed()
    check("menu closed: sorted, first row kept", labels(b.entries) == "b c a" and b.selected == 1
        and not b.order_stale)
    menu_open = true
    b:toggle_sort()
    check("Sort by from the menu: follows its entry", labels(b.entries) == "a b c"
        and b.entries[b.selected].label == "b")
    menu_open = false
end

-- plex ------------------------------------------------------------------------
local Plex = require "dvp.plex"
local servers = Plex.parse_resources({
    {name = "Home", clientIdentifier = "m1", provides = "server", owned = true, accessToken = "st",
     connections = {
        {uri = "https://172-17-0-1.x.plex.direct:32400", address = "172.17.0.1", port = 32400, ["local"] = true},
        {uri = "https://10-0-0-20.x.plex.direct:32400", address = "10.0.0.20", port = 32400, ["local"] = true},
        {uri = "https://1-2-3-4.x.plex.direct:21723", address = "1.2.3.4", port = 21723, ["local"] = false},
        {uri = "https://9-9-9-9.x.plex.direct:8443", address = "9.9.9.9", port = 8443, ["local"] = false, relay = true},
     }},
    {name = "Phone", clientIdentifier = "p", provides = "player"},
}, "acct")
eq("plex servers", #servers, 1)
eq("plex server token", servers[1].token, "st")
local cands = Plex.server_candidates(servers[1])
eq("plex candidates: https only, no relay", #cands, 3)
eq("plex LAN https first", cands[1].url, "https://10-0-0-20.x.plex.direct:32400")
eq("plex docker after LAN", cands[2].url, "https://172-17-0-1.x.plex.direct:32400")
eq("plex remote last", cands[3].kind, "remote")
local icands = Plex.server_candidates(servers[1], true)
eq("plex insecure opt-in adds http", #icands, 5)
eq("plex insecure http after its https", icands[2].url, "http://10.0.0.20:32400")
local odd = Plex.server_candidates({connections = {
    {uri = "https://srv@evil.example:32400", ["local"] = true},
    {uri = "https://srv.example:32400/path?x=", ["local"] = false},
    {uri = "https://ok.example:32400/", ["local"] = false},
    {uri = "https://10-0-0-9.x.plex.direct:32400", address = "10.0.0.9/x", port = "abc", ["local"] = true},
}}, true)
eq("plex odd connections: only bare https origins", #odd, 2)
eq("plex bad address/port skipped", odd[1].url, "https://10-0-0-9.x.plex.direct:32400")
eq("plex trailing slash trimmed", odd[2].url, "https://ok.example:32400")
check("plex safe key", Plex.safe_key("/library/parts/1/22/file.mkv") and Plex.safe_key("/library/metadata/7/children"))
check("plex key with @ rejected", not Plex.safe_key("@evil.example/x") and not Plex.safe_key("/x@evil.example"))
check("plex key // rejected", not Plex.safe_key("//evil.example/x"))
check("plex key scheme rejected", not Plex.safe_key("https://evil/x") and not Plex.safe_key("/a b") and not Plex.safe_key(nil))
eq("plex rank docker", Plex.local_rank("172.20.0.1"), 3)
eq("plex rank lan", Plex.local_rank("10.0.0.5"), 1)
eq("plex pick undecided", Plex.pick_candidate({[2] = true}, 3), nil)
eq("plex pick first ok", Plex.pick_candidate({false, true}, 3), 2)
eq("plex pick none", Plex.pick_candidate({false, false}, 2), false)
eq("plex label movie", Plex.item_label({type = "movie", title = "Alien", year = 1979}), "Alien (1979)")
eq("plex label episode", Plex.item_label({type = "episode", index = 2, title = "Two"}, "items"), "E02 · Two")
eq("plex label ondeck", Plex.item_label({type = "episode", index = 2, parentIndex = 1, title = "Two",
    grandparentTitle = "Show"}, "ondeck"), "Show · S01E02 · Two")
local st = Plex.item_state({duration = 600000, viewOffset = 120000, viewCount = 1})
check("plex state progress", st.pos == 120 and st.duration == 600 and not st.watched)
check("plex state watched", Plex.item_state({viewCount = 2}).watched == true)
st = Plex.item_state({duration = 600000, viewOffset = 15000, viewCount = 1})
check("plex state: short offset on a watched item", st.watched and not st.pos)
st = Plex.item_state({duration = 600000, viewOffset = 15000})
check("plex state: short offset ignored", not st.watched and not st.pos)
st = Plex.item_state({duration = 6000000, viewOffset = 5900000})
check("plex state: near the end is watched", st.watched and not st.pos)
local pents = Plex.entries_from({
    Directory = {{key = "3", type = "movie", title = "Movies"}, {key = "9", type = "artist", title = "Music"}},
    Metadata = {
        {type = "movie", title = "Alien", year = 1979, ratingKey = "7", key = "/library/metadata/7",
         titleSort = "Alien", addedAt = 5, duration = 1000, Media = {{Part = {{key = "/library/parts/1/file.mkv"}}}}},
        {type = "show", title = "One", key = "/library/metadata/8/children", childCount = 1},
        {type = "show", title = "Many", key = "/library/metadata/9/children", childCount = 3,
         leafCount = 4, viewedLeafCount = 4},
    },
}, "https://srv", "m1", "items")
eq("plex entries (music skipped)", #pents, 4)
local evil = Plex.entries_from({Metadata = {
    {type = "movie", title = "X", key = "/library/metadata/1", Media = {{Part = {{key = "@evil.example/f.mkv"}}}}},
    {type = "show", title = "Y", key = "//evil.example/children"},
}}, "https://srv", "m1", "items")
eq("plex entries with unsafe keys dropped", #evil, 0)
eq("plex section path", pents[1].path, "plex://m1/library/sections/3/all")
eq("plex movie url", pents[2].path, "https://srv/library/parts/1/file.mkv")
eq("plex movie title", pents[2].server.title, "Alien (1979)")
eq("plex one-season show", pents[3].server.key, "/library/metadata/8/allLeaves")
eq("plex one-season show lists episodes", pents[3].server.kind, "episodes")
eq("plex show lists seasons", pents[4].server.kind, "seasons")
eq("plex season lists episodes", Plex.entries_from({Metadata = {
    {type = "season", title = "Book Two", index = 2, key = "/library/metadata/10/children"}}},
    "https://srv", "m1", "seasons")[1].server.kind, "episodes")
check("plex watched show", pents[4].state and pents[4].state.watched)
-- partly watched shows and seasons (D105)
local function fstate(st) return st and (st.watched and "watched" or (st.seen .. "/" .. st.total)) or "none" end
eq("plex folder: some watched", fstate(Plex.folder_state({leafCount = 13, viewedLeafCount = 2})), "2/13")
eq("plex folder: all watched", fstate(Plex.folder_state({leafCount = 4, viewedLeafCount = 4})), "watched")
eq("plex folder: none watched", fstate(Plex.folder_state({leafCount = 13, viewedLeafCount = 0})), "none")
eq("plex folder: no counts", fstate(Plex.folder_state({})), "none")
eq("plex folder: empty", fstate(Plex.folder_state({leafCount = 0, viewedLeafCount = 0})), "none")
eq("plex partly watched season entry", fstate(Plex.entries_from({Metadata = {
    {type = "season", title = "Season 2", index = 2, key = "/library/metadata/10/children",
     leafCount = 10, viewedLeafCount = 3}}}, "https://srv", "m1", "seasons")[1].state), "3/10")
local subs = Plex.external_subtitles({Media = {{Part = {{Stream = {
    {streamType = 3, codec = "srt", key = "/library/streams/5", languageTag = "en", displayTitle = "English"},
    {streamType = 3, codec = "vobsub"}, {streamType = 2, key = "/x"},
}}}}}}, "https://srv")
eq("plex external subs", #subs, 1)
eq("plex sub url", subs[1].url, "https://srv/library/streams/5")

-- about -----------------------------------------------------------------------
local About = require "dvp.about"
local bi = About.parse_build_info("date=2026-10-23\ncommit=1a2b3c4-modified\n")
eq("build info date", bi.date, "2026-10-23")
eq("build text", About.build_text(bi), "2026-10-23 · 1a2b3c4-modified")
eq("build text no commit", About.build_text(About.parse_build_info("date=2026-10-23\ncommit=\n")), "2026-10-23")
eq("build text dev", About.build_text(About.parse_build_info(nil)), "development build")

eq("plex sub key", SubDL.server_key({machine = "ab12", rating_key = "77"}), "plex-ab12-77")
local pinfo = SubDL.server_info({kind = "episode", show = "Sherlock", name = "The Blind Banker", season = 1, episode = 2})
check("plex sub info episode", pinfo.title == "Sherlock" and pinfo.season == 1 and pinfo.episode == 2)
pinfo = SubDL.server_info({kind = "movie", name = "Some Film", year = 1995})
check("plex sub info movie", pinfo.title == "Some Film" and pinfo.year == 1995 and not pinfo.season)
pinfo = SubDL.server_info({backend = "dlna", kind = "movie", name = "Mr. Robot S01E02 1080p"})
check("dlna sub info: title parsed", pinfo.title == "Mr Robot" and pinfo.season == 1 and pinfo.episode == 2)
pinfo = SubDL.server_info({backend = "dlna", kind = "movie", name = "Some.Film.1995.1080p.BluRay"})
check("dlna sub info: year", pinfo.title == "Some Film" and pinfo.year == 1995)
eq("dlna sub info: bare episode code keeps the name", SubDL.server_info({backend = "dlna", name = "S01E02"}).title, "S01E02")
eq("safe lang", SubDL.safe_lang("pt-br"), "pt-br")
eq("unsafe lang", SubDL.safe_lang("../../x"), "und")
eq("empty lang", SubDL.safe_lang(""), "und")
check("os base url ok", OS.valid_base_url("vip-api.opensubtitles.com") and OS.valid_base_url("api.opensubtitles.com"))
check("os base url rejected", not OS.valid_base_url("evil.example") and not OS.valid_base_url("opensubtitles.com.evil.example")
    and not OS.valid_base_url("x/@evil"))
check("os link https", OS.valid_link("https://cdn.example/f.srt", OS.API_URL))
check("os link rejected", not OS.valid_link("file:///etc/passwd", OS.API_URL)
    and not OS.valid_link("http://cdn.example/f.srt", OS.API_URL) and not OS.valid_link(nil, OS.API_URL))
check("season folders", OS.is_season_dir("Season 1") and OS.is_season_dir("S01") and not OS.is_season_dir("Movies"))
check("os link mock origin", OS.valid_link("http://127.0.0.1:8080/files/x.srt", "http://127.0.0.1:8080/api/v1")
    and not OS.valid_link("http://127.0.0.1:80800/x", "http://127.0.0.1:8080/api/v1"))
eq("plex auth url", Plex.auth_url("cid", "abc"),
    "https://app.plex.tv/auth#?clientID=cid&code=abc&context%5Bdevice%5D%5Bproduct%5D=Deck%20Video%20Player")
local qrencode = require "dvp.qrencode"
local qok, qm = qrencode.qrcode(Plex.auth_url(string.rep("a", 32), string.rep("b", 25)))
check("qr encodes sign-in url", qok and #qm == 45, tostring(qok and #qm))

-- black bar detection ----------------------------------------------------------
-- keep awake (D43) -------------------------------------------------------------
local KeepAwake = require "dvp.keepawake"
eq("awake args", table.concat(KeepAwake.args("/s"), " "), "dvp-keep-awake --status /s")
local ks = KeepAwake.parse_status("request: screensaver accepted, portal not supported\n")
eq("awake status", ks.request, "screensaver accepted, portal not supported")
eq("awake status empty", next(KeepAwake.parse_status(nil)), nil)

local cropdetect = require "dvp.cropdetect"
-- A frame w x h with a picture at (px, py, pw, ph); `value` = its brightness.
local function frame(px, py, pw, ph, value)
    return function(x, y)
        if x >= px and x < px + pw and y >= py and y < py + ph then return value end
        return 8
    end
end
local function box(b) return b and string.format("%dx%d+%d+%d", b.w, b.h, b.x, b.y) end
eq("pillarbox 4:3 in 16:9", box(cropdetect.bounds(frame(240, 0, 1440, 1080, 200), 1920, 1080)), "1436x1080+242+0")
eq("letterbox 2.39 in 16:9", box(cropdetect.bounds(frame(0, 138, 1920, 804, 200), 1920, 1080)), "1920x800+0+140")
eq("odd bar rounded up", box(cropdetect.bounds(frame(0, 141, 1920, 798, 200), 1920, 1080)), "1920x792+0+144")
eq("no bars", cropdetect.bounds(frame(0, 0, 1920, 1080, 200), 1920, 1080), nil)
eq("thin edge ignored", cropdetect.bounds(frame(4, 0, 1912, 1080, 200), 1920, 1080), nil)
eq("dark frame", cropdetect.bounds(frame(0, 0, 1920, 1080, 20), 1920, 1080), nil)
eq("small bright spot", cropdetect.bounds(frame(900, 500, 100, 60, 200), 1920, 1080), nil)
eq("dark sky at the top only", cropdetect.bounds(frame(0, 260, 1920, 820, 200), 1920, 1080), nil)
-- letterboxed film whose left side is in shadow: only the bars go
eq("letterbox with dark left side", box(cropdetect.bounds(frame(360, 138, 1560, 804, 200), 1920, 1080)),
    "1920x800+0+140")
eq("uneven bars use the thinner", box(cropdetect.bounds(frame(0, 136, 1920, 806, 200), 1920, 1080)),
    "1920x804+0+138")
local raw = {}
for y = 0, 9 do for x = 0, 15 do
    raw[#raw + 1] = (x >= 2 and x < 14) and "\200\200\200\0" or "\0\0\0\0"
end end
cropdetect.SAMPLES = 16
eq("from screenshot", box(cropdetect.from_screenshot({w = 16, h = 10, stride = 64, data = table.concat(raw)})),
    "8x10+4+0")
cropdetect.SAMPLES = 64

-- menu ------------------------------------------------------------------------
local Menu = require "dvp.menu"
local lw, vw = Menu.split_row(400, 100, 80, 0, 16)
check("split both fit", lw == 100 and vw == 80)
lw, vw = Menu.split_row(400, 120, 900, 0, 16)
check("split long value keeps label", lw == 120 and vw == 400 - 16 - 120, lw .. "/" .. vw)
lw, vw = Menu.split_row(400, 600, 600, 44, 16)
check("split both long", lw == 180 and vw == 204, lw .. "/" .. vw)
lw, vw = Menu.split_row(400, 700, 0, 0, 16)
check("split no value", lw == 400 and vw == 0)
local m = Menu.new()
local spec = {title = "T", items = {{label = "Searching…", disabled = true}}}
m:open(spec)
check("menu update open", m:update(spec, {items = {{label = "a"}, {label = "b"}}}))
eq("menu update items", #spec.items, 2)
m:close_all()
check("menu update closed", not m:update(spec, {items = {}}))
-- Section headers are skipped by the cursor (also when wrapping).
spec = {title = "T", style = "side", items = {{label = "A", header = true}, {label = "a"},
                                              {label = "B", header = true}, {label = "b"}}}
m:open(spec)
m:update(spec, {items = spec.items})
eq("menu header skipped", spec.selected, 2)
m:handle("down")
eq("menu header skipped down", spec.selected, 4)
m:handle("down")
eq("menu header skipped wrap", spec.selected, 2)
m:close_all()

-- video info (D50) -----------------------------------------------------------
local VI = require "dvp.videoinfo"
eq("fps ntsc", VI.format_fps("24000/1001"), "23.976 fps")
eq("fps whole", VI.format_fps("24/1"), "24 fps")
eq("fps number", VI.format_fps(59.94), "59.94 fps")
eq("fps unknown", VI.format_fps("0/0"), nil)
eq("bitrate mb", VI.format_bitrate(24500000), "24.5 Mb/s")
eq("bitrate kb", VI.format_bitrate(640000), "640 kb/s")
eq("size gb", VI.format_size(15234000000), "15.23 GB")
eq("size mb", VI.format_size(734000000), "734 MB")
eq("hdr10", VI.hdr_label({transfer = "smpte2084"}), "HDR10")
eq("hdr10+", VI.hdr_label({transfer = "smpte2084", hdr10plus = true}), "HDR10+")
eq("dv8 hdr10", VI.hdr_label({transfer = "smpte2084", dv_profile = 8}), "Dolby Vision 8 · HDR10")
eq("dv5 only", VI.hdr_label({transfer = "smpte2084", dv_profile = 5}), "Dolby Vision 5")
eq("hlg", VI.hdr_label({transfer = "arib-std-b67"}), "HLG")
eq("sdr", VI.hdr_label({transfer = "bt709"}), "SDR")
local probe = {
    format = {filename = "/v/Film.mkv", format_long_name = "Matroska / WebM", size = "15234000000",
              duration = "7260.0", bit_rate = "16800000"},
    streams = {
        {codec_type = "video", codec_name = "hevc", profile = "Main 10", width = 3840, height = 2160,
         pix_fmt = "yuv420p10le", avg_frame_rate = "24000/1001", color_transfer = "smpte2084",
         color_primaries = "bt2020", tags = {BPS = "15000000"},
         side_data_list = {{side_data_type = "DOVI configuration record", dv_profile = 8}}},
        {codec_type = "audio", codec_name = "truehd", profile = "Dolby TrueHD + Dolby Atmos",
         channel_layout = "7.1", channels = 8, tags = {language = "eng"}, disposition = {default = 1}},
        {codec_type = "audio", codec_name = "ac3", channel_layout = "stereo", channels = 2,
         tags = {language = "eng", title = "Commentary"}, disposition = {default = 0}},
        {codec_type = "subtitle", codec_name = "hdmv_pgs_subtitle", tags = {language = "spa"},
         disposition = {forced = 1}},
        {codec_type = "video", codec_name = "mjpeg", disposition = {attached_pic = 1}},
    },
}
local frame = {frames = {{side_data_list = {
    {side_data_type = "HDR Dynamic Metadata SMPTE2094-40 (HDR10+)"},
    {side_data_type = "Mastering display metadata", max_luminance = "10000000/10000"},
    {side_data_type = "Content light level metadata", max_content = 1000, max_average = 400}}}}}
local function rows_of(sections)
    local out = {}
    for _, sec in ipairs(sections) do
        for _, r in ipairs(sec.rows) do out[sec.title .. "/" .. r.label] = r.value end
    end
    return out
end
local lr = rows_of(VI.sections(VI.from_ffprobe(probe, frame, "/v/Film.mkv")))
eq("local name", lr["File/Name"], "Film.mkv")
eq("local folder", lr["File/Folder"], "/v")
eq("local container", lr["File/Container"], "MKV")
eq("local duration", lr["File/Duration"], "2:01:00")
eq("local bitrate", lr["File/Bitrate"], "16.8 Mb/s")
eq("local codec", lr["Video/Codec"], "HEVC Main 10")
eq("local resolution", lr["Video/Resolution"], "3840 × 2160 (4K)")
eq("local depth", lr["Video/Bit depth"], "10-bit")
eq("local hdr", lr["Video/HDR"], "Dolby Vision 8 · HDR10+")
eq("local mastering", lr["Video/Mastering peak"], "1000 nits")
eq("local maxcll", lr["Video/MaxCLL / MaxFALL"], "1000 / 400 nits")
eq("local video bitrate", lr["Video/Video bitrate"], "15.0 Mb/s")
eq("local atmos", lr["Audio (2 tracks)/English"], "AC-3 · Stereo · Commentary")
local secs = VI.sections(VI.from_ffprobe(probe, nil, "/v/Film.mkv"))
eq("local audio 1", secs[3].rows[1].value, "TrueHD Atmos · 7.1 · Default")
eq("local sub", secs[4].rows[1].label .. ": " .. secs[4].rows[1].value, "Spanish: PGS · Forced")
eq("local no frame hdr", rows_of(secs)["Video/HDR"], "Dolby Vision 8 · HDR10")
-- FFmpeg 9: stream colours "unknown" until a frame is decoded.
local p9 = {format = {}, streams = {{codec_type = "video", codec_name = "hevc", color_transfer = "unknown",
                                       width = 1920, height = 1080}}}
local f9 = {frames = {{color_transfer = "smpte2084", color_primaries = "bt2020"}}}
local r9 = rows_of(VI.sections(VI.from_ffprobe(p9, f9, "/v/a.mkv")))
eq("frame colours", r9["Video/HDR"] .. " " .. r9["Video/Colors"], "HDR10 BT.2020")
eq("unknown transfer", rows_of(VI.sections(VI.from_ffprobe(p9, nil, "/v/a.mkv")))["Video/HDR"], "SDR")
eq("menu items", VI.items(secs)[1].header, true)
local md = {title = "Film", duration = 7260000, Media = {{container = "mkv", bitrate = 16800,
    width = 3840, height = 2160, Part = {{file = "/data/movies/Film/Film.mkv", size = 15234000000, Stream = {
        {streamType = 1, codec = "hevc", profile = "main 10", bitDepth = 10, frameRate = 23.976,
         colorTrc = "smpte2084", colorPrimaries = "bt2020", DOVIPresent = true, DOVIProfile = 8,
         width = 3840, height = 2160, bitrate = 15000},
        {streamType = 2, codec = "dca", profile = "ma", channels = 6, audioChannelLayout = "5.1(side)",
         languageTag = "en", default = true},
        {streamType = 3, codec = "srt", languageTag = "es", key = "/library/streams/9"},
    }}}}}}
local pr = rows_of(VI.sections(VI.from_plex(md, VI.server_source("Plex", "Home server", "local"))))
eq("plex source", pr["File/Source"], "Plex · Home server · local network")
eq("source first", VI.sections(VI.from_plex(md, "Plex"))[1].rows[1].label, "Source")
eq("server source remote", VI.server_source("Jellyfin", "Home", "remote"), "Jellyfin · Home · remote")
eq("server source unknown", VI.server_source("Plex", "Home", nil), "Plex · Home")
eq("plex folder", pr["File/Folder"], "/data/movies/Film")
eq("plex codec", pr["Video/Codec"], "HEVC Main 10")
eq("plex hdr", pr["Video/HDR"], "Dolby Vision 8 · HDR10")
eq("plex fps", pr["Video/Frame rate"], "23.976 fps")
eq("plex bitrate", pr["File/Bitrate"], "16.8 Mb/s")
eq("plex audio", pr["Audio/English"], "DTS-HD MA · 5.1 · Default")
eq("plex sub external", pr["Subtitles (1)/Spanish"], "External")
local atm = VI.from_plex({Media = {{Part = {{Stream = {{streamType = 2, codec = "eac3", channels = 6,
    profile = "dolby digital plus + dolby atmos", languageTag = "en"}}}}}}})
eq("plex atmos", VI.sections(atm)[2].rows[1].value, "E-AC-3 Atmos · 5.1")
local upper = VI.from_plex({Media = {{Part = {{Stream = {{streamType = 1, codec = "hevc",
    colorTrc = "SMPTE2084", colorPrimaries = "BT2020"}}}}}}})
eq("plex colour case", upper.video.transfer .. " " .. upper.video.primaries, "smpte2084 bt2020")

-- Plex in "Recently played" (D50) ---------------------------------------------
eq("recent key", Plex.recent_key({machine = "abc123", key = "/library/metadata/42"}), "plex://abc123/library/metadata/42")
eq("recent key unsafe", Plex.recent_key({machine = "abc", key = "//evil"}), nil)
local rm, rk = Plex.parse_recent_key("plex://abc123/library/metadata/42")
check("parse recent key", rm == "abc123" and rk == "/library/metadata/42")
eq("parse not plex", Plex.parse_recent_key("/videos/a.mkv"), nil)
eq("parse other plex", Plex.parse_recent_key("plex://abc/library/sections/1/all"), nil)
local pres = Resume.new(nil)
pres:update("plex://abc/library/metadata/42", 300, 3600, nil, nil, "Show · S01E02 · Title")
eq("plex recent title", pres:get("plex://abc/library/metadata/42").title, "Show · S01E02 · Title")
eq("plex recent listed", pres:recent(5)[1], "plex://abc/library/metadata/42")
local played = pres:get("plex://abc/library/metadata/42").played
pres:sync("plex://abc/library/metadata/42", {pos = 1200, duration = 3600})
eq("sync pos", pres:get("plex://abc/library/metadata/42").pos, 1200)
pres:sync("plex://abc/library/metadata/42", {watched = true, duration = 3600})
local se = pres:get("plex://abc/library/metadata/42")
check("sync watched", se.watched == true and se.pos == nil and se.played == played)
pres:sync("plex://abc/library/metadata/99", {pos = 1200})
eq("sync unknown entry", pres:get("plex://abc/library/metadata/99"), nil)

-- HDR choices (D52) ----------------------------------------------------------------
local Hdr = require "dvp.hdr"
local hd = {["target-colorspace-hint"] = "yes", ["target-colorspace-hint-mode"] = "target",
            ["target-peak"] = "auto", ["target-trc"] = "auto", ["target-prim"] = "auto",
            ["inverse-tone-mapping"] = "no", ["hdr-compute-peak"] = "no", ["libplacebo-opts"] = ""}
local function hs(t)
    local s = {enabled = true, mapping = "static", peak = 1000, itm = 0}
    for k, v in pairs(t) do s[k] = v end
    return s
end
local o = Hdr.options(hs{gamma = "pq", itm = 400}, hd)
check("hdr static = defaults", o["target-peak"] == "auto" and o["target-colorspace-hint-mode"] == "target"
    and o["inverse-tone-mapping"] == "no" and o["target-colorspace-hint"] == "yes")
eq("hdr dynamic", Hdr.options(hs{gamma = "pq", mapping = "dynamic", dynamic = true}, hd)["target-colorspace-hint-mode"],
   "source-dynamic")
-- Plain HDR10 has no per-scene metadata: "dynamic" works as "static".
eq("hdr10 dynamic = static", Hdr.options(hs{gamma = "pq", mapping = "dynamic"}, hd)["target-colorspace-hint-mode"],
   "target")
eq("hdr10 dynamic shown", Hdr.shown_mapping(hs{mapping = "dynamic"}), "static")
eq("dv dynamic shown", Hdr.shown_mapping(hs{mapping = "dynamic", dynamic = true}), "dynamic")
eq("choices hdr10", table.concat(Hdr.mapping_choices(false), ","), "static,app")
eq("choices dv", table.concat(Hdr.mapping_choices(true), ","), "static,dynamic,app")
eq("hdr10 steps over dynamic", Hdr.step(Hdr.mapping_choices(false), "static", 1), "app")
check("scene metadata", Hdr.has_scene_metadata({["max-pq-y"] = 0.5})
    and Hdr.has_scene_metadata({["scene-max-r"] = 140})
    and Hdr.has_scene_metadata({}, {["dolby-vision-profile"] = 8})
    and not Hdr.has_scene_metadata({["max-luma"] = 1000, ["max-cll"] = 1000}, {codec = "hevc"})
    and not Hdr.has_scene_metadata(nil, nil))
o = Hdr.options(hs{gamma = "hlg", mapping = "app", peak = 800}, hd)
check("hdr app", o["target-peak"] == "800" and o["hdr-compute-peak"] == "yes")
o = Hdr.options(hs{gamma = "bt.1886", mapping = "app", peak = 800, itm = 400}, hd)
check("sdr to hdr", o["inverse-tone-mapping"] == "yes" and o["target-trc"] == "pq" and o["target-peak"] == "400")
check("sdr to hdr off", Hdr.options(hs{gamma = "bt.1886", mapping = "app"}, hd)["target-peak"] == "auto")
check("unknown gamma", Hdr.options(hs{mapping = "app", itm = 400}, hd)["target-peak"] == "auto")
o = Hdr.options(hs{gamma = "pq", enabled = false, mapping = "app", itm = 400}, hd)
check("hdr off", o["target-colorspace-hint"] == "no" and o["target-peak"] == "auto")
eq("hdr off before a file", Hdr.options(hs{enabled = false}, hd)["target-colorspace-hint"], "no")
-- A screen known not to be in HDR mode drops app mapping and SDR to HDR.
check("no hdr screen: app", Hdr.options(hs{gamma = "pq", mapping = "app", screen = false}, hd)["target-peak"] == "auto")
check("no hdr screen: itm", Hdr.options(hs{gamma = "bt.1886", itm = 600, screen = false}, hd)["inverse-tone-mapping"] == "no")
eq("no hdr screen: dynamic dropped",
   Hdr.options(hs{gamma = "pq", mapping = "dynamic", dynamic = true, screen = false}, hd)["target-colorspace-hint-mode"],
   "target")
eq("no hdr screen: nothing effective",
   Hdr.effective(hs{gamma = "pq", mapping = "dynamic", dynamic = true, screen = false}), nil)
check("defaults untouched", hd["target-peak"] == "auto")
-- Display mapping: mpv tone-maps by the whole-film metadata (HDR10+ phone
-- videos, D71); not for SDR videos, the app mapping or an SDR screen.
eq("display: static metadata", Hdr.options(hs{gamma = "pq"}, hd)["libplacebo-opts"], "tone_map_metadata=hdr10")
eq("display: screen unknown", Hdr.options(hs{gamma = "hlg", screen = nil}, hd)["libplacebo-opts"], "tone_map_metadata=hdr10")
eq("display: sdr video", Hdr.options(hs{gamma = "bt.1886"}, hd)["libplacebo-opts"], "")
eq("display: sdr screen", Hdr.options(hs{gamma = "pq", screen = false}, hd)["libplacebo-opts"], "")
eq("app mapping: untouched", Hdr.options(hs{gamma = "pq", mapping = "app"}, hd)["libplacebo-opts"], "")
eq("per scene: untouched", Hdr.options(hs{gamma = "pq", mapping = "dynamic", dynamic = true}, hd)["libplacebo-opts"], "")
eq("hdr off: untouched", Hdr.options(hs{gamma = "pq", enabled = false}, hd)["libplacebo-opts"], "")
eq("user's opts kept", Hdr.static_metadata_opts("deband_iterations=2"), "deband_iterations=2,tone_map_metadata=hdr10")
eq("user's own choice wins", Hdr.static_metadata_opts("tone_map_metadata=any"), "tone_map_metadata=any")
check("expects hdr", Hdr.expects_hdr(hs{gamma = "pq"}) and Hdr.expects_hdr(hs{gamma = "bt.1886", itm = 300})
    and not Hdr.expects_hdr(hs{gamma = "bt.1886"}) and not Hdr.expects_hdr(hs{gamma = "pq", enabled = false})
    and not Hdr.expects_hdr(hs{}))
eq("effective static", Hdr.effective(hs{gamma = "pq"}), nil)
eq("effective itm", Hdr.effective(hs{gamma = "bt.1886", itm = 300}).itm, 300)
eq("step clamps", Hdr.step(Hdr.MAPPINGS, "app", 1), "app")
eq("step back", Hdr.step(Hdr.ITM_LEVELS, 300, -1), 0)
eq("peak clamp high", Hdr.clamp_peak(5000), 2000)
eq("peak round", Hdr.clamp_peak(640), 600)
eq("peak bad", Hdr.clamp_peak("x"), 1000)
eq("itm off", Hdr.parse_itm("off"), 0)
eq("itm nits", Hdr.parse_itm("600"), 600)
local hcfg = config.from_text("[display]\nhdr_mapping = Dynamic\nhdr_peak = 800\nsdr_to_hdr = 400\n")
check("hdr config", hcfg.display.hdr_mapping == "dynamic" and hcfg.display.hdr_peak == 800
    and hcfg.display.sdr_to_hdr == "400")
check("hdr config defaults", config.defaults().display.hdr_mapping == "static"
    and config.defaults().display.sdr_to_hdr == "off")

-- Jellyfin (D55) ---------------------------------------------------------------
-- Made-up ids and names (never the owner's server).
local JF = require "dvp.jellyfin"
local SID = "0123456789abcdef0123456789abcdef"
local IID = "fedcba9876543210fedcba9876543210"
check("jf safe id", JF.safe_id(SID) and JF.safe_id("01234567-89ab-cdef-0123-456789abcdef")
    and not JF.safe_id("../x") and not JF.safe_id("abc") and not JF.safe_id(nil))
check("jf private hosts", JF.private_host("192.168.1.20") and JF.private_host("10.0.0.5")
    and JF.private_host("172.20.1.1") and JF.private_host("127.0.0.1") and JF.private_host("nas.local")
    and JF.private_host("jellyfin") and not JF.private_host("172.32.0.1")
    and not JF.private_host("8.8.8.8") and not JF.private_host("jellyfin.example.com"))
eq("jf url lan http", JF.normalize_url(" http://192.168.1.20:8096/ "), "http://192.168.1.20:8096")
eq("jf url https prefix", JF.normalize_url("https://Media.Example.com/jellyfin"), "https://media.example.com/jellyfin")
eq("jf url public http refused", select(2, JF.normalize_url("http://media.example.com")),
   "Use https for a server outside your home network")
eq("jf url userinfo refused", JF.normalize_url("http://evil@192.168.1.2:8096"), nil)
eq("jf url bad port", JF.normalize_url("http://192.168.1.2:99999"), nil)
eq("jf url path tricks", JF.normalize_url("http://192.168.1.2:8096/../x"), nil)
eq("jf url no slash prefix", JF.normalize_url("http://192.168.1.2:8096x"), nil)
eq("jf auth header", JF.auth_header("Deck", "dev1", "tok"),
   'MediaBrowser Client="Deck Video Player", Device="Deck", DeviceId="dev1", Version="'
   .. require("dvp.version") .. '", Token="tok"')
local disc = JF.parse_discovery('{"Address":"http://192.168.1.20:8096","Id":"' .. SID .. '","Name":"Home"}\n'
    .. '{"Address":"http://192.168.1.20:8096","Id":"' .. SID .. '","Name":"Home"}\n'
    .. '{"Address":"http://8.8.8.8:8096","Id":"' .. IID .. '","Name":"Far"}\nnot json\n')
check("jf discovery", #disc == 1 and disc[1].name == "Home" and disc[1].url == "http://192.168.1.20:8096")
-- Same id from another address: both kept (discover() probes which is real)
local disc2 = JF.parse_discovery('{"Address":"http://192.168.1.66:8096","Id":"' .. SID .. '","Name":"Fake"}\n'
    .. '{"Address":"http://192.168.1.20:8096","Id":"' .. SID .. '","Name":"Home"}\n')
check("jf discovery same id", #disc2 == 2 and disc2[2].url == "http://192.168.1.20:8096")
local flood = {}
for n = 1, 40 do flood[n] = '{"Address":"http://10.0.0.' .. n .. ':8096","Id":"' .. SID .. '","Name":"x"}' end
eq("jf discovery cap", #JF.parse_discovery(table.concat(flood, "\n")), JF.MAX_ANSWERS)
local st = JF.item_state({RunTimeTicks = 36000 * 1e7, UserData = {PlaybackPositionTicks = 600 * 1e7}})
check("jf state pos", st.pos == 600 and st.duration == 36000 and not st.watched)
st = JF.item_state({RunTimeTicks = 3600 * 1e7, UserData = {PlaybackPositionTicks = 3590 * 1e7}})
check("jf state finished", st.watched == true and st.pos == nil)
check("jf state played", JF.item_state({UserData = {Played = true}}).watched == true)
check("jf state short pos", JF.item_state({RunTimeTicks = 3600e7, UserData = {PlaybackPositionTicks = 10e7}}).pos == nil)
eq("jf date key", JF.date_key("2024-05-01T12:34:56.0000000Z"), 20240501123456)
local ep = {Type = "Episode", Name = "Pilot", IndexNumber = 1, ParentIndexNumber = 2, SeriesName = "Show"}
eq("jf episode label", JF.item_label(ep, "episodes"), "E01 · Pilot")
eq("jf episode label ondeck", JF.item_label(ep, "nextup"), "Show · S02E01 · Pilot")
eq("jf movie label", JF.item_label({Type = "Movie", Name = "Film", ProductionYear = 1999}, "items"), "Film (1999)")
local SER, SEA = "11111111111111111111111111111111", "22222222222222222222222222222222"
local jents = JF.entries_from({
    {Id = "33333333333333333333333333333333", Type = "CollectionFolder", IsFolder = true, CollectionType = "movies", Name = "Movies"},
    {Id = "44444444444444444444444444444444", Type = "CollectionFolder", IsFolder = true, CollectionType = "music", Name = "Music"},
    {Id = SER, Type = "Series", IsFolder = true, Name = "Show", ChildCount = 3},
    {Id = "55555555555555555555555555555555", Type = "Series", IsFolder = true, Name = "Mini", ChildCount = 1},
    {Id = SEA, Type = "Season", IsFolder = true, Name = "Season 1", SeriesId = SER, UserData = {Played = true}},
    {Id = IID, Type = "Movie", MediaType = "Video", Name = "Film", ProductionYear = 1999, SortName = "film",
     RunTimeTicks = 6000e7, DateCreated = "2024-05-01T12:00:00Z", UserData = {PlaybackPositionTicks = 0}},
    {Id = "bad", Type = "Movie", MediaType = "Video", Name = "No id"},
    "junk",
}, "http://192.168.1.20:8096", SID, "items")
eq("jf entries count", #jents, 5)
check("jf library", jents[1].is_dir and jents[1].server.kind == "items" and jents[1].server.backend == "jellyfin")
eq("jf series seasons", jents[2].server.kind, "seasons")
eq("jf one-season series", jents[3].server.kind, "series_episodes")
check("jf season", jents[4].server.kind == "episodes" and jents[4].server.series == SER and jents[4].state.watched)
local jm = jents[5]
check("jf movie", not jm.is_dir and jm.path == "http://192.168.1.20:8096/Videos/" .. IID .. "/stream?static=true"
    and jm.server.key == IID and jm.server.rating_key == IID and jm.server.duration == 6000000
    and jm.server.title == "Film (1999)" and jm.mtime == 20240501120000 and jm.name == "film")
eq("jf listing root", JF.listing_path({kind = "root"}, "U"), "/UserViews?userId=U")
-- partly watched series and seasons (D105): their episode count asked for
check("jf listing of a library: episode counts", JF.listing_path({kind = "items", key = SER}, "U")
    :find("RecursiveItemCount", 1, true) ~= nil)
check("jf listing of seasons: episode counts", JF.listing_path({kind = "seasons", key = SER}, "U")
    :find("RecursiveItemCount", 1, true) ~= nil)
eq("jf folder: some watched", fstate(JF.folder_state({RecursiveItemCount = 5, UserData = {UnplayedItemCount = 3}})), "2/5")
eq("jf folder: played", fstate(JF.folder_state({UserData = {Played = true}})), "watched")
eq("jf folder: none unplayed", fstate(JF.folder_state({RecursiveItemCount = 5, UserData = {UnplayedItemCount = 0}})), "watched")
eq("jf folder: none watched", fstate(JF.folder_state({RecursiveItemCount = 5, UserData = {UnplayedItemCount = 5}})), "none")
eq("jf folder: no count", fstate(JF.folder_state({UserData = {UnplayedItemCount = 3, PlayedPercentage = 40}})), "none")
eq("jf folder: no user data", fstate(JF.folder_state({RecursiveItemCount = 5})), "none")
eq("jf partly watched series entry", fstate(JF.entries_from({{Id = SER, Type = "Series", IsFolder = true, Name = "Show",
    ChildCount = 2, RecursiveItemCount = 20, UserData = {UnplayedItemCount = 12, PlayedPercentage = 40}}},
    "http://192.168.1.20:8096", SID, "items")[1].state), "8/20")
eq("jf listing episodes", JF.listing_path({kind = "episodes", key = SEA, series = SER}, "U"),
   "/Shows/" .. SER .. "/Episodes?userId=U&SeasonId=" .. SEA .. "&Fields=DateCreated,SortName,ChildCount&EnableImages=false")
check("jf listing nextup", JF.listing_path({kind = "nextup"}, "U"):find("EnableResumable=false", 1, true) ~= nil)
local jsubs = JF.external_subtitles({Id = IID, MediaSources = {{Id = SID, MediaStreams = {
    {Type = "Subtitle", IsExternal = true, Codec = "subrip", Index = 3, Language = "spa"},
    {Type = "Subtitle", IsExternal = true, Codec = "PGSSUB", Index = 4},
    {Type = "Subtitle", IsExternal = false, Codec = "ass", Index = 5},
}}}}, "http://h:8096")
check("jf external subs", #jsubs == 1 and jsubs[1].url == "http://h:8096/Videos/" .. IID .. "/" .. SID
    .. "/Subtitles/3/Stream.srt" and jsubs[1].lang == "spa")
local rk = JF.recent_key({machine = SID, key = IID})
eq("jf recent key", rk, "jellyfin://" .. SID .. "/" .. IID)
local rs, ri = JF.parse_recent_key(rk)
check("jf parse recent", rs == SID and ri == IID)
eq("jf parse plex key", JF.parse_recent_key("plex://abc/library/metadata/42"), nil)
eq("jf recent ref", JF.recent_ref(SID, IID).backend, "jellyfin")
local jmk = Markers.from_jellyfin({Items = {
    {Type = "Outro", StartTicks = 2500e7, EndTicks = 2600e7},
    {Type = "Intro", StartTicks = 60e7, EndTicks = 150e7},
    {Type = "Recap", StartTicks = 0, EndTicks = 50e7},
    {Type = "Intro", StartTicks = 10e7, EndTicks = 11e7},
}})
check("jf markers", #jmk == 2 and jmk[1].kind == "intro" and jmk[1].start == 60 and jmk[1].stop == 150
    and jmk[2].kind == "credits" and jmk[2].final == true)
eq("jf no markers", #Markers.from_jellyfin(nil), 0)
local jvi = VI.from_jellyfin({Name = "Film", MediaSources = {{Path = "/media/Movies/Film/Film.mkv", Size = 15234000000,
    Container = "mkv", Bitrate = 16800000, RunTimeTicks = 7260e7, MediaStreams = {
        {Type = "Video", Codec = "hevc", Profile = "Main 10", Width = 3840, Height = 2160, RealFrameRate = 23.976,
         BitDepth = 10, ColorTransfer = "smpte2084", ColorPrimaries = "bt2020", DvProfile = 8,
         VideoRangeType = "DOVIWithHDR10Plus"},
        {Type = "Audio", Codec = "eac3", Profile = "Dolby Digital Plus + Dolby Atmos", ChannelLayout = "5.1",
         Language = "eng", IsDefault = true},
        {Type = "Subtitle", Codec = "PGSSUB", Language = "spa", IsForced = true},
    }}}}, "Jellyfin · Home")
local jr = rows_of(VI.sections(jvi))
eq("jf vi hdr", jr["Video/HDR"], "Dolby Vision 8 · HDR10+")
eq("jf vi folder", jr["File/Folder"], "/media/Movies/Film")
eq("jf vi source", jr["File/Source"], "Jellyfin · Home")
local function jf_hdr(range, dv)
    local d = VI.from_jellyfin({MediaSources = {{MediaStreams = {{Type = "Video", Codec = "hevc",
        VideoRangeType = range, DvProfile = dv}}}}})
    return rows_of(VI.sections(d))["Video/HDR"]
end
eq("jf range hdr10", jf_hdr("HDR10"), "HDR10")
eq("jf range hdr10+", jf_hdr("HDR10Plus"), "HDR10+")
eq("jf range hlg", jf_hdr("HLG"), "HLG")
eq("jf range dv hdr10", jf_hdr("DOVIWithHDR10", 8), "Dolby Vision 8 · HDR10")
eq("jf range sdr", jf_hdr("SDR"), "SDR")
eq("jf vi audio", jr["Audio/English"], "E-AC-3 Atmos · 5.1 · Default")
eq("jf vi sub", jr["Subtitles (1)/Spanish"], "PGS · Forced")

-- Where a local file is (Recently played tags, Video info Source row)
local srcs = {{name = "Videos", path = "/home/deck/Videos", kind = "folder"},
              {name = "Movies", path = "/home/deck/Videos/Movies", kind = "folder"},
              {name = "SD Card", path = "/run/media/deck/abcd-1234", kind = "sdcard"},
              {name = "Stick", path = "/run/media/deck/Stick", kind = "usb"},
              {name = "USB drive", path = "/run/media/deck/0a1b2c3d", kind = "usb"},
              {name = "Home", path = "plex://m1/", kind = "plex"}}
eq("source longest", library.source_for(srcs, "/home/deck/Videos/Movies/a.mkv").name, "Movies")
eq("source folder", library.source_for(srcs, "/home/deck/Videos/b.mkv").name, "Videos")
eq("source not prefix", library.source_for(srcs, "/home/deck/VideosOld/c.mkv"), nil)
eq("source none", library.source_tag(library.source_for(srcs, "/tmp/x.mkv")), "Local")
eq("source sd tag", library.source_tag(library.source_for(srcs, "/run/media/deck/abcd-1234/x.mkv")), "SD Card")
eq("source usb tag", library.source_tag(srcs[4]), "USB")
eq("source folder tag", library.source_tag(srcs[1]), "Local")
eq("source label folder", library.source_label(srcs[2]), "Local · Movies")
eq("source label sd", library.source_label(srcs[3]), "SD Card")
eq("source label usb", library.source_label(srcs[4]), "USB drive · Stick")
eq("source label usb plain", library.source_label(srcs[5]), "USB drive")
eq("source label none", library.source_label(nil), "Local")
eq("jf sub key", SubDL.server_key({backend = "jellyfin", machine = SID, rating_key = IID}),
   "jellyfin-" .. SID .. "-" .. IID)
eq("jf config servers", #config.from_text("[jellyfin]\nserver = http://192.168.1.20:8096\nserver = https://x.example\n").jellyfin.server, 2)

-- Media server router (D55)
local Servers = require "dvp.servers"
local fake = function(id, name)
    local b = {ID = id, NAME = name, items = {}}
    function b:sources() return {{name = name, kind = id}} end
    function b:item_for(path) return self.items[path] end
    function b:signed_in() return true end
    function b:server(m) return m == "srv" and {} or nil end
    b.parse_recent_key = function(path) return path:match("^" .. id .. "://(%w+)/(%w+)$") end
    b.recent_key = function(item) return id .. "://" .. item.machine .. "/" .. item.key end
    return b
end
local fp, fj = fake("plex", "Plex"), fake("jellyfin", "Jellyfin")
fj.items["http://x/v"] = {backend = "jellyfin", machine = "srv", key = "k1"}
local router = Servers.new({fp, fj})
eq("router sources", #router:sources(), 2)
local ri_item, ri_backend = router:item_for("http://x/v")
check("router item", ri_item ~= nil and ri_backend == fj)
eq("router local file", router:item_for("/videos/a.mkv"), nil)
eq("router recent key", router:recent_key(ri_item), "jellyfin://srv/k1")
local rb, rid, rkey = router:parse_recent_key("jellyfin://srv/k1")
check("router parse recent", rb == fj and rid == "srv" and rkey == "k1")
check("router recent available", router:recent_available("jellyfin://srv/k1") == true
    and router:recent_available("jellyfin://gone/k1") == false and router:recent_available("/v/a.mkv") == nil)
eq("router get", router:get("plex"), fp)
eq("router for_ref", router:for_ref({backend = "jellyfin"}), fj)

-- Downloads and deleting (D60) -------------------------------------------
local DL = require "dvp.downloads"
eq("dl clean_name", DL.clean_name(' a/b:c*?"<>| d '), "a b c d")
eq("dl clean_name dots", DL.clean_name(".."), nil)
eq("dl clean_name hidden", DL.clean_name("  .hidden. "), "hidden")
eq("dl clean_name control", DL.clean_name("a\nb\0c"), "a b c")
local long = DL.clean_name(string.rep("ñ", 100))
check("dl clean_name bytes", #long <= 120 and #long % 2 == 0 and util.utf8_len(long) == #long / 2)
eq("dl safe_ext path", DL.safe_ext("/media/Films/Film.MKV"), "mkv")
eq("dl safe_ext container", DL.safe_ext("mp4"), "mp4")
eq("dl safe_ext odd", DL.safe_ext("/x/film.weird+ext"), "mkv")
eq("dl safe_ext none", DL.safe_ext(nil), "mkv")
eq("dl movie path", DL.relative_path({kind = "movie", name = "Film: Part 1", year = 2001}, "mkv"),
   "Film Part 1 (2001).mkv")
eq("dl movie no name", DL.relative_path({kind = "movie", title = "T"}, "mp4"), "T.mp4")
eq("dl episode path", DL.relative_path({kind = "episode", show = "Show/X", name = "Pilot", season = 1, episode = 2},
   "mkv"), "Show X/Season 01/Show X - S01E02 - Pilot.mkv")
eq("dl special", DL.relative_path({kind = "episode", show = "S", season = 0, episode = 3}, "mkv"),
   "S/Specials/S - S00E03.mkv")
eq("dl no season", DL.relative_path({kind = "episode", show = "S", name = "N"}, "mkv"), "S/S - N.mkv")
eq("dl dotdot show", DL.relative_path({kind = "episode", name = "N", show = ".."}, "mkv"),
   "Unknown show/Unknown show - N.mkv")
local sp = DL.subtitle_paths("/d/Film (2001).mkv", {
    {url = "u1", lang = "en", ext = "srt"}, {url = "u2", lang = "en", ext = "srt"},
    {url = "u3", lang = "../x", ext = "srt"}, {url = "u4", lang = "es", ext = "sup"}, {url = "u5", ext = "ass"}})
eq("dl subs count", #sp, 4)
eq("dl subs first", sp[1].path, "/d/Film (2001).en.srt")
eq("dl subs second", sp[2].path, "/d/Film (2001).2.en.srt")
eq("dl subs bad lang", sp[3].path, "/d/Film (2001).und.srt")
eq("dl subs no lang", sp[4].path, "/d/Film (2001).und.ass")
local spf = DL.subtitle_paths("/d/F.mkv", {{url = "u", lang = "en", ext = "srt"}, {file = "/s/x.srt", lang = "en", ext = "srt"}})
check("dl subs copy", spf[2].file == "/s/x.srt" and spf[2].path == "/d/F.2.en.srt" and spf[2].url == nil)
do
    local c = config.defaults()
    c.library.download_folder = "Downloaded"
    eq("download folder relative", library.download_folder(c), nil)
    c.library.download_folder = ""
    eq("download folder off", library.download_folder(c), nil)
    c.library.download_folder = "/x/Downloaded/"
    eq("download folder abs", library.download_folder(c), "/x/Downloaded")
end
eq("dl job id", DL.job_id({backend = "plex", machine = "m", key = "/library/metadata/1"}), "plex:m:/library/metadata/1")
eq("dl outcome ok", DL.outcome(200, 0), "done")
eq("dl outcome partial ok", DL.outcome(206, 0), "done")
eq("dl outcome complete", DL.outcome(416, 22), "done")
eq("dl outcome no ranges", DL.outcome(200, 33), "restart")
eq("dl outcome refused", DL.outcome(403, 22), "fail")
eq("dl outcome gone", DL.outcome(404, 22), "fail")
eq("dl outcome disk", DL.outcome(nil, 23), "fail")
eq("dl outcome 500", DL.outcome(503, 22), "retry")
eq("dl outcome net", DL.outcome(nil, 7), "retry")
eq("dl outcome stall", DL.outcome(206, 28), "retry")
eq("dl outcome redirect", DL.outcome(302, 0), "fail")
eq("dl outcome cut off after the headers", DL.outcome(200, 18), "retry")
eq("dl outcome disk full mid-transfer", DL.outcome(200, 23), "fail")
check("dl space ok", DL.enough_space(DL.SPACE_MARGIN + 100, 150, 50))
check("dl space short", not DL.enough_space(DL.SPACE_MARGIN + 99, 150, 50))
eq("dl status pct", DL.status_text({status = "downloading", size = 200}, 50, 2e6), "25% · 2 MB/s")
eq("dl status start", DL.status_text({status = "downloading", size = 200}, 0), "Starting…")
eq("dl status paused", DL.status_text({status = "paused", error = "x"}), "Stopped: x")
eq("dl status done", DL.status_text({status = "done", size = 1.5e9}), "1.5 GB")
eq("dl status retry says why", DL.status_text({status = "downloading", retry_at = 1,
   retry_why = "The server did not answer (timeout)"}, 0), "The server did not answer (timeout) · trying again…")

-- curl options for long downloads
local dlcfg = http.curl_config({url = "u", timeout = 0, resume = true, fail = true, output = "/f.part"})
check("curl dl no max-time", dlcfg:find("max-time", 1, true) == nil)
check("curl dl stall limit", dlcfg:find("speed-time = 60", 1, true) ~= nil and dlcfg:find("speed-limit", 1, true) ~= nil)
check("curl dl resume fail", dlcfg:find('continue-at = "-"', 1, true) ~= nil and dlcfg:find("\nfail\n", 1, true) ~= nil)
check("curl default max-time", http.curl_config({url = "u"}):find("max-time = 25", 1, true) ~= nil)
check("curl default no resume", http.curl_config({url = "u"}):find("continue-at", 1, true) == nil)

-- Server side: what gets downloaded, and only when allowed
check("plex dl allowed owned", Plex.download_allowed({}, true))
check("plex dl allowed shared", Plex.download_allowed({allowSync = true}, false)
    and Plex.download_allowed({allowSync = "1"}, false))
check("plex dl refused shared", not Plex.download_allowed({allowSync = false}, false)
    and not Plex.download_allowed({}, false))
local pdl = Plex.download_parts({Media = {{Part = {{key = "/library/parts/5/1/file.mkv", size = 1234,
    file = "/srv/Film.mkv", Stream = {{streamType = 3, codec = "srt", key = "/library/streams/9", languageTag = "en"},
    {streamType = 3, codec = "pgs", key = "/library/streams/8"}, {streamType = 2, key = "/x"}}}}}}}, "https://s")
eq("plex dl url", pdl and pdl.url, "https://s/library/parts/5/1/file.mkv?download=1")
eq("plex dl size", pdl and pdl.size, 1234)
eq("plex dl subs", pdl and #pdl.subs, 1)
eq("plex dl sub url", pdl and pdl.subs[1].url, "https://s/library/streams/9")
eq("plex dl bad key", Plex.download_parts({Media = {{Part = {{key = "//evil/x"}}}}}, "https://s"), nil)
local jid, jms = string.rep("a", 32), string.rep("b", 32)
local jdl = JF.download_parts({Id = jid, CanDownload = true, MediaSources = {{Id = jms, Size = 99, Path = "/m/F.mp4",
    MediaStreams = {{Type = "Subtitle", IsExternal = true, Codec = "subrip", Index = 3, Language = "spa"}}}}}, "http://j")
eq("jf dl url", jdl and jdl.url, "http://j/Items/" .. jid .. "/Download")
eq("jf dl ext", jdl and DL.safe_ext(jdl.file), "mp4")
eq("jf dl sub ext", jdl and jdl.subs[1] and jdl.subs[1].ext, "srt")
local jno, jwhy = JF.download_parts({Id = jid, CanDownload = false}, "http://j")
check("jf dl refused", jno == nil and jwhy ~= nil)

-- Media servers are never asked to delete anything. The one DELETE
-- request clears a watched mark (Jellyfin's /UserPlayedItems).
do
    for _, name in ipairs({"plex.lua", "jellyfin.lua", "http.lua", "servers.lua", "downloads.lua", "library.lua",
                           "browser.lua"}) do
        local src = util.read_file(root .. "/dvp/" .. name) or ""
        local n, ok = 0, true
        for line in src:gmatch("[^\n]+") do
            if line:find('"DELETE"', 1, true) then
                n = n + 1
                ok = ok and name == "jellyfin.lua" and line:find('watched and "POST" or "DELETE"', 1, true) ~= nil
            end
        end
        check("no DELETE requests in " .. name, ok and n <= 1)
    end
    local jsrc = util.read_file(root .. "/dvp/jellyfin.lua") or ""
    local at = jsrc:find('watched and "POST" or "DELETE"', 1, true)
    check("jellyfin DELETE only for watched marks", at ~= nil
        and jsrc:sub(math.max(1, at - 300), at):find("/UserPlayedItems/", 1, true) ~= nil)
end

-- Queue: one at a time, stop/resume/cancel, stale answers ignored
do
    local pending = {}
    local fake = {ID = "plex", NAME = "Plex"}
    function fake:download_info(item, cb) pending[#pending + 1] = {item = item, cb = cb} end
    function fake:signed_in() return true end
    function fake:server(m) return m == "m" and {} or nil end
    function fake:sources() return {} end
    local q = DL.new({cfg = config.defaults(), servers = Servers.new({fake})}, nil)
    local a = {backend = "plex", machine = "m", key = "/library/metadata/1", kind = "movie", name = "A"}
    local b = {backend = "plex", machine = "m", key = "/library/metadata/2", kind = "movie", name = "B"}
    eq("queue add", q:add({a, b}), 2)
    eq("queue add again", q:add({a}), 0)
    eq("queue tag running", q:tag(a), "Downloading")
    eq("queue tag waiting", q:tag(b), "Waiting to download")
    eq("queue one request", #pending, 1)
    q:pause(q:find(a))
    eq("queue stopped", q:tag(a), "Download stopped")
    eq("queue next starts", q:tag(b), "Downloading")
    q:cancel(q:find(b))
    eq("queue cancel", q:find(b), nil)
    pending[1].cb(nil, "late")   -- answer for the stopped download: ignored
    eq("queue stale answer", q:find(a).status, "paused")
    q:resume(q:find(a))
    eq("queue resumed", q:tag(a), "Downloading")
    local act, other, done = q:counts()
    check("queue counts", act == 1 and other == 0 and done == 0)
    check("queue other backend", not q:can_download({backend = "jellyfin", machine = "m", key = "x"}))
    local off = config.defaults()
    off.library.download_folder = ""
    check("queue no folder", not DL.new({cfg = off, servers = Servers.new({fake})}, nil):can_download(a))
    q:shutdown()
    eq("queue shutdown", q:find(a).status, "paused")
end

-- Deleting: only video files of this device
do
    local lcfg = config.defaults()
    local mounts = library.parse_mounts(table.concat({
        "22 1 0:21 / / rw - ext4 /dev/nvme0n1p8 rw",
        "30 22 179:1 / /run/media/deck/SD\\040Card rw - exfat /dev/mmcblk0p1 rw",
        "31 22 0:50 / /home/deck/Videos/NAS rw - cifs //nas/share rw",
        "32 22 0:51 / /mnt/ssh rw - fuse.sshfs u@h: rw",
    }, "\n"))
    eq("mounts parsed", #mounts, 4)
    eq("mount unescaped", mounts[2].path, "/run/media/deck/SD Card")
    eq("mount_for", library.mount_for(mounts, "/home/deck/Videos/NAS/a.mkv").fstype, "cifs")
    eq("mount_for root", library.mount_for(mounts, "/home/deck/Videos/a.mkv").fstype, "ext4")
    check("network fs", library.is_network_fs("cifs") and library.is_network_fs("fuse.sshfs")
        and not library.is_network_fs("exfat") and not library.is_network_fs("fuseblk"))
    local srcs = {{path = "/home/deck/Videos", kind = "folder"}, {path = "/run/media/deck/SD Card", kind = "sdcard"},
                  {path = "plex://m/", kind = "plex"}, {path = "/mnt/ssh", kind = "folder"}}
    eq("delete ok", library.delete_refusal("/home/deck/Videos/a.mkv", srcs, mounts, lcfg), nil)
    eq("delete sd ok", library.delete_refusal("/run/media/deck/SD Card/M/b.mp4", srcs, mounts, lcfg), nil)
    check("delete url", library.delete_refusal("https://s/library/parts/1/file.mkv", srcs, mounts, lcfg) ~= nil)
    check("delete plex key", library.delete_refusal("plex://m/library/metadata/1", srcs, mounts, lcfg) ~= nil)
    check("delete outside", library.delete_refusal("/home/deck/.ssh/id.mkv", srcs, mounts, lcfg) ~= nil)
    check("delete source itself", library.delete_refusal("/home/deck/Videos", srcs, mounts, lcfg) ~= nil)
    check("delete dotdot", library.delete_refusal("/home/deck/Videos/../x.mkv", srcs, mounts, lcfg) ~= nil)
    check("delete relative", library.delete_refusal("Videos/a.mkv", srcs, mounts, lcfg) ~= nil)
    check("delete not video", library.delete_refusal("/home/deck/Videos/notes.txt", srcs, mounts, lcfg) ~= nil)
    check("delete network share", library.delete_refusal("/home/deck/Videos/NAS/a.mkv", srcs, mounts, lcfg) ~= nil)
    check("delete sshfs", library.delete_refusal("/mnt/ssh/a.mkv", srcs, mounts, lcfg) ~= nil)
    local auto = library.parse_mounts(table.concat({
        "22 1 0:21 / / rw - ext4 /dev/nvme0n1p8 rw",
        "40 22 0:40 / /home/deck/Videos/NAS rw - autofs systemd-1 rw",
        "41 40 0:41 / /home/deck/Videos/NAS rw - cifs //nas/share rw",
        "42 22 0:42 / /home/deck/Videos/Idle rw - autofs systemd-1 rw",
    }, "\n"))
    eq("mount_for: the share over its automount point", library.mount_for(auto, "/home/deck/Videos/NAS/a.mkv").fstype, "cifs")
    check("delete automounted share", library.delete_refusal("/home/deck/Videos/NAS/a.mkv", srcs, auto, lcfg) ~= nil)
    check("delete automount not mounted", library.delete_refusal("/home/deck/Videos/Idle/a.mkv", srcs, auto, lcfg) ~= nil)
    check("network fs: kio-fuse", library.is_network_fs("fuse.kio-fuse"))
    local side = library.sidecar_subtitles("Film.mkv", {"Film.mkv", "Film.srt", "Film.en.srt", "Film.Extended.mkv",
        "Film.Extended.en.srt", "Other.srt", "Film.nfo", "Filmography.srt"})
    eq("sidecars", table.concat(side, ","), "Film.en.srt,Film.srt")
    check("is_video", library.is_video("a.MKV", lcfg) and not library.is_video("a.srt", lcfg))
end

-- Deleting for real, in a temporary download folder: the video, its
-- subtitles, then the season and show folders it leaves empty.
do
    local tmp = os.tmpname()
    os.remove(tmp)
    local dl = tmp .. "/Downloaded"
    local season = dl .. "/Show/Season 01"
    util.mkdir_p(season)
    local function touch(p) local f = io.open(p, "w") f:write("x") f:close() end
    touch(season .. "/Show - S01E01.mkv")
    touch(season .. "/Show - S01E01.en.srt")
    touch(dl .. "/Film.mkv")
    eq("readdir skips dots", #util.readdir(dl, "all"), 2)
    local dcfg = config.defaults()
    dcfg.library.download_folder = dl
    dcfg.library.folder = {}
    dcfg.library.removable_media = false
    local srcs = library.sources(dcfg)
    eq("download folder source", #srcs, 1)
    local ok, err = library.delete_video(season .. "/Show - S01E01.mkv", srcs, dcfg)
    check("delete episode", ok, err)
    check("season and show folders gone", not util.is_dir(dl .. "/Show"))
    check("subtitle gone", not util.file_exists(season .. "/Show - S01E01.en.srt"))
    check("download folder kept", util.is_dir(dl))
    check("delete film", library.delete_video(dl .. "/Film.mkv", srcs, dcfg))
    eq("empty download folder hidden", #library.sources(dcfg), 0)
    util.mkdir_p(dl .. "/Other/Season 02")
    library.prune_folders(dl .. "/Other/Season 02", dl .. "/Other/Season 02")
    check("prune: never the download folder itself", util.is_dir(dl .. "/Other/Season 02"))
    library.prune_folders(dl .. "/Other/Season 02", dl)
    check("prune: cancelled show's folders gone", not util.is_dir(dl .. "/Other") and util.is_dir(dl))
    os.remove(dl)
    os.remove(tmp)
end

-- Folder listings in a subprocess (v0.7 work)
do
    local lcfg = config.defaults()
    local rec = function(t, m, sz, n) return t .. "\t" .. m .. "\t" .. sz .. "\t" .. n .. "\0" end
    local out = rec("d", "1700000000.5", "4096", "Season 1") .. rec("f", "1700000001.25", "1234", "Film.mkv")
        .. rec("f", "1", "10", "notes.txt") .. rec("d", "1", "4096", ".hidden") .. rec("l", "1", "9", "broken.mkv")
        .. rec("f", "2", "20", "Tab\tand\nnewline.mp4") .. "garbage-without-nul"
    local entries = library.parse_listing(out, "/v", lcfg, "name")
    eq("listing: dirs, videos only, no hidden", #entries, 3)
    eq("listing: folder first", entries[1].name, "Season 1")
    check("listing: folder flag", entries[1].is_dir and entries[1].path == "/v/Season 1")
    eq("listing: mtime floored", entries[1].mtime, 1700000000)
    local film
    for _, e in ipairs(entries) do if e.name == "Film.mkv" then film = e end end
    check("listing: file with size", film and film.size == 1234 and not film.is_dir)
    local odd
    for _, e in ipairs(entries) do if e.name:find("newline") then odd = e end end
    check("listing: tab and newline in a name", odd ~= nil and odd.name == "Tab\tand\nnewline.mp4")
    eq("listing: empty output", #library.parse_listing("", "/v", lcfg, "name"), 0)
    local old = library.parse_listing(rec("f", "-315608400.0000000000", "5", "Old.mkv"), "/v", lcfg, "name")
    check("listing: file dated before 1970", #old == 1 and old[1].mtime == -315608400)
    eq("listing error: none on success", library.listing_error({status = 0, stdout = ""}), nil)
    eq("listing error: partial output wins", library.listing_error({status = 1, stdout = out, stderr = "x"}), nil)
    eq("listing error: find's reason", library.listing_error({status = 1, stdout = "",
        stderr = "find: '/mnt/x': Permission denied\n"}), "Permission denied")
    check("listing error: no result", library.listing_error(nil) ~= nil)
    eq("list args: absolute path kept", library.list_args("/a b")[3], "/a b")

    local mounts = library.parse_mounts(table.concat({
        "22 1 0:21 / / rw - ext4 /dev/nvme0n1p8 rw",
        "40 22 0:40 / /mnt/nas rw - autofs systemd-1 rw",
        "41 40 0:41 / /mnt/nas rw - cifs //nas/share rw",
        "50 22 0:50 / /home/deck/net rw - nfs4 nas:/export rw",
        "60 22 179:1 / /run/media/deck/SD rw - ext4 /dev/mmcblk0p1 rw",
    }, "\n"))
    check("slow: cifs share", library.is_slow_path(mounts, "/mnt/nas/Movies/a.mkv"))
    check("slow: automount point", library.is_slow_path(mounts, "/mnt/nas"))
    check("slow: nfs", library.is_slow_path(mounts, "/home/deck/net/x"))
    check("not slow: SD card", not library.is_slow_path(mounts, "/run/media/deck/SD/a.mkv"))
    check("not slow: internal", not library.is_slow_path(mounts, "/home/deck/Videos/a.mkv"))
    eq("network tag", library.source_tag({kind = "network", name = "Movies"}), "Network")
    eq("network label", library.source_label({kind = "network", name = "Movies"}), "Network · Movies")
    local dcfg2 = config.defaults()
    dcfg2.library.download_folder = "/mnt/nas/Downloaded"
    eq("download folder on a share: downloads off", library.download_folder(dcfg2, mounts), nil)
    dcfg2.library.download_folder = "/run/media/deck/SD/Downloaded"
    eq("download folder on the SD card", library.download_folder(dcfg2, mounts), "/run/media/deck/SD/Downloaded")
    local pts = library.parse_mountinfo("70 22 0:70 / /media/nas rw - cifs //nas/share rw")
    eq("removable list keeps fstype", pts[1] and pts[1].fstype, "cifs")

    -- The same real folder, listed here and through find(1).
    local tmp = os.tmpname()
    os.remove(tmp)
    util.mkdir_p(tmp .. "/Sub")
    local function touch(p) local f = io.open(p, "w") f:write("x") f:close() end
    touch(tmp .. "/b.mkv")
    touch(tmp .. "/A.mp4")
    touch(tmp .. "/skip.txt")
    touch(tmp .. "/.hidden.mkv")
    local utils = require "mp.utils"
    local res = utils.subprocess({args = library.list_args(tmp), cancellable = false})
    local via_find = library.parse_listing(res.stdout, tmp, lcfg, "name")
    local direct = library.list(tmp, lcfg, "name")
    local function names(list) local o = {} for _, e in ipairs(list) do o[#o + 1] = e.name end return table.concat(o, "|") end
    eq("find listing = direct listing", names(via_find), names(direct))
    eq("find listing contents", names(via_find), "Sub|A.mp4|b.mkv")
    check("find listing sizes", via_find[2].size == 1 and via_find[2].mtime == direct[2].mtime)
    for _, f in ipairs({"b.mkv", "A.mp4", "skip.txt", ".hidden.mkv"}) do os.remove(tmp .. "/" .. f) end
    os.remove(tmp .. "/Sub")
    os.remove(tmp)
end

-- DLNA (D66)
do
    local D = require "dvp.dlna"
    eq("xml unescape", D.xml_unescape("a &amp;lt; b &#233; &#xE9; &quot;x&quot; &bogus;"),
       "a &lt; b \195\169 \195\169 \"x\" &bogus;")
    eq("xml escape", D.xml_escape([[a<b>&"c"]]), "a&lt;b&gt;&amp;&quot;c&quot;")
    eq("element with prefix", D.element_text("<x><dc:title>Hi &amp; bye</dc:title></x>", "title"), "Hi & bye")
    eq("element without prefix", D.element_text("<UDN>uuid:abc-123</UDN>", "UDN"), "uuid:abc-123")
    eq("no match inside a longer name", D.element_text("<subtitle>no</subtitle>", "title"), nil)
    eq("cdata", D.element_text("<dc:title><![CDATA[A & <B>]]></dc:title>", "title"), "A & <B>")
    eq("safe id from usn", D.safe_id("uuid:1234-abcd::urn:schemas-upnp-org:device:MediaServer:1"), "1234-abcd")
    eq("safe id: upper-case prefix", D.safe_id("UUID:1234-abcd::urn:x"), "1234-abcd")
    eq("element after an empty one", D.element_text("<x><dc:title/><dc:title >Real</dc:title></x>", "title"), "Real")
    eq("ssdp: spoofed location ignored", #D.parse_ssdp(
        "192.168.1.9\thttp://192.168.1.50:8200/desc.xml\tuuid:aaaa-1\tX\n"), 0)
    eq("ssdp: public address ignored", #D.parse_ssdp("8.8.8.8\thttp://8.8.8.8/d.xml\tuuid:aaaa-1\tX\n"), 0)
    local ssdp = D.parse_ssdp("192.168.1.50\thttp://192.168.1.50:8200/desc.xml\tuuid:aaaa-1::urn:x\tminidlna\n"
        .. "192.168.1.50\thttp://192.168.1.50:8200/desc.xml\tuuid:aaaa-1::urn:x\tminidlna\n"
        .. "192.168.1.50\tfile:///etc/passwd\tuuid:aaaa-1\tX\n")
    check("ssdp: one answer per location", #ssdp == 1 and ssdp[1].id == "aaaa-1")
    eq("url: relative control", D.resolve_url("http://192.168.1.50:8200/rootDesc.xml", "ctl/ContentDir"),
       "http://192.168.1.50:8200/ctl/ContentDir")
    eq("url: absolute path", D.resolve_url("http://192.168.1.50:8200/a/b.xml", "/c"), "http://192.168.1.50:8200/c")
    eq("url: other host refused", D.resolve_url("http://192.168.1.50/", "http://192.168.1.66/c"), nil)
    eq("url: other scheme refused", D.resolve_url("http://192.168.1.50/", "file:///etc/passwd"), nil)
    local desc = [[<?xml version="1.0"?><root><URLBase>http://192.168.1.50:9000/</URLBase><device>
        <deviceType>urn:schemas-upnp-org:device:MediaServer:1</deviceType>
        <friendlyName>Home NAS: media</friendlyName><UDN>uuid:aaaa-1</UDN><serviceList>
        <service><serviceType>urn:schemas-upnp-org:service:ConnectionManager:1</serviceType>
        <controlURL>/cm</controlURL></service>
        <service><serviceType>urn:schemas-upnp-org:service:ContentDirectory:1</serviceType>
        <controlURL>/cd/control</controlURL></service></serviceList></device></root>]]
    local info = D.parse_description(desc, "http://192.168.1.50:8200/desc.xml")
    check("description", info and info.id == "aaaa-1" and info.name == "Home NAS: media"
        and info.control == "http://192.168.1.50:9000/cd/control")
    local evil = desc:gsub("http://192.168.1.50:9000/", "http://192.168.1.66/")
    eq("description: control on another host refused", D.parse_description(evil, "http://192.168.1.50:8200/d"), nil)
    local combo = [[<root><device><deviceType>urn:schemas-upnp-org:device:InternetGatewayDevice:1</deviceType>
        <friendlyName>Router</friendlyName><UDN>uuid:gw-0001</UDN><serviceList><service>
        <serviceType>urn:schemas-upnp-org:service:Layer3Forwarding:1</serviceType><controlURL>/l3f</controlURL>
        </service></serviceList><deviceList><device>
        <deviceType>urn:schemas-upnp-org:device:MediaServer:1</deviceType><friendlyName>Router media</friendlyName>
        <UDN>uuid:ms-0002</UDN><serviceList><service>
        <serviceType>urn:schemas-upnp-org:service:ContentDirectory:1</serviceType><controlURL>/cd</controlURL>
        </service></serviceList></device></deviceList></device></root>]]
    local cinfo = D.parse_description(combo, "http://192.168.1.1:5000/d.xml")
    check("description: media server inside another device", cinfo and cinfo.id == "ms-0002"
        and cinfo.name == "Router media" and cinfo.control == "http://192.168.1.1:5000/cd")
    eq("description: not a media server", D.parse_description("<root><UDN>uuid:x1234</UDN></root>", "http://192.168.1.50/"), nil)
    local body = D.browse_body("64$1$<2>", "BrowseDirectChildren", 0, 200)
    check("browse body escapes the id", body:find("<ObjectID>64$1$&lt;2&gt;</ObjectID>", 1, true) ~= nil)
    local didl = [[<DIDL-Lite xmlns:dc="http://purl.org/dc/elements/1.1/" xmlns:upnp="urn:schemas-upnp-org:metadata-1-0/upnp/">
      <container id="Video/Films" parentID="Video" childCount="2"><dc:title>Films &amp; Shows</dc:title>
        <upnp:class>object.container.storageFolder</upnp:class></container>
      <item id="v$1" parentID="Video/Films"><dc:title>A Film</dc:title><dc:date>2024-05-01</dc:date>
        <upnp:class>object.item.videoItem.movie</upnp:class>
        <res protocolInfo="http-get:*:image/jpeg:*" />
        <res protocolInfo="http-get:*:video/mp4:DLNA.ORG_CI=1" size="100">http://192.168.1.50:9000/t/v1.mp4</res>
        <res protocolInfo="http-get:*:video/x-matroska:DLNA.ORG_OP=01;DLNA.ORG_CI=0" size="9000" duration="1:02:03.500" resolution="1920x1080">http://192.168.1.50:9000/m/v1.mkv?a=1&amp;b=2</res>
        <res protocolInfo="http-get:*:video/x-matroska:*" size="99999">http://192.168.1.66/evil.mkv</res></item>
      <item id="a1" parentID="Video/Films"><dc:title>A Song</dc:title><upnp:class>object.item.audioItem</upnp:class>
        <res protocolInfo="http-get:*:audio/mpeg:*">http://192.168.1.50:9000/a.mp3</res></item>
      <item id="v2" parentID="Video/Films"><dc:title>Generic</dc:title><upnp:class>object.item</upnp:class>
        <res protocolInfo="http-get:*:video/mp4:*">http://192.168.1.50:9000/v2.mp4</res></item>
      <item id="empty" parentID="Video/Films"/>
      <item id="v3" parentID="Video/Films"><dc:title>Elsewhere</dc:title><upnp:class>object.item.videoItem</upnp:class>
        <res protocolInfo="http-get:*:video/mp4:*">http://192.168.1.66/v3.mp4</res></item>
    </DIDL-Lite>]]
    local containers, videos = D.parse_didl(didl)
    check("didl: container", #containers == 1 and containers[1].id == "Video/Films"
        and containers[1].title == "Films & Shows" and containers[1].count == 2)
    eq("didl: videos only (audio skipped)", #videos, 3)
    local r = D.pick_res(videos[1].res, "192.168.1.50")
    eq("res: original, same host, query unescaped", r and r.url, "http://192.168.1.50:9000/m/v1.mkv?a=1&b=2")
    check("res: duration and size", r.duration == 3723.5 and r.size == 9000)
    eq("res: by video mime in a generic item", D.pick_res(videos[2].res, "192.168.1.50").url,
       "http://192.168.1.50:9000/v2.mp4")
    -- Another home-network address is used when it is the only one (a
    -- server with several addresses, D76); never one outside the LAN.
    eq("res: other LAN host only -> used", D.pick_res(videos[3].res, "192.168.1.50").url,
       "http://192.168.1.66/v3.mp4")
    local function res1(url, proto)
        return {{url = url, protocol = proto or "http-get:*:video/mp4:*"}}
    end
    local none, why = D.pick_res(res1("http://8.8.8.8/v.mp4"), "192.168.1.50")
    check("res: internet host refused", none == nil and why:find("address outside the home network (8.8.8.8)", 1, true) ~= nil)
    none, why = D.pick_res(res1("http://nas.example/v.mp4"), "192.168.1.50")
    check("res: name refused", none == nil and why:find("outside", 1, true) ~= nil)
    none, why = D.pick_res({}, "192.168.1.50")
    check("res: none at all", none == nil and why:find("no address", 1, true) ~= nil)
    none, why = D.pick_res(res1("rtsp://192.168.1.50/v", "rtsp-rtp-udp:*:video/mp4:*"), "192.168.1.50")
    check("res: not http", none == nil and why:find("over HTTP", 1, true) ~= nil)
    none, why = D.pick_res(res1("http://192.168.1.50/v", "http-get:*:application/octet-stream:*"), "192.168.1.50")
    check("res: other type named", none == nil and why:find("application/octet-stream", 1, true) ~= nil)
    none, why = D.pick_res({{url = "http://192.168.1.50/c.jpg", protocol = "http-get:*:image/jpeg:*"}}, "192.168.1.50")
    check("res: cover art alone", none == nil and why:find("no address", 1, true) ~= nil)
    check("lan host", D.lan_host("10.0.0.2", "192.168.1.50") and D.lan_host("192.168.1.50", "192.168.1.50")
        and not D.lan_host("1.2.3.4", "192.168.1.50") and not D.lan_host(nil, "192.168.1.50"))
    -- ISSUES.md XI 2.1–2.4
    check("lan host: octets checked", not D.lan_host("192.168.999.1", "192.168.1.50")
        and not D.lan_host("10.0.0.256", "192.168.1.50") and D.lan_host("10.255.255.255", "192.168.1.50"))
    check("res: protocolInfo case-insensitive",
        (D.pick_res(res1("http://192.168.1.50/v.mp4", "HTTP-GET:*:VIDEO/MP4:*"), "192.168.1.50") or {}).url
        == "http://192.168.1.50/v.mp4")
    local conv = D.pick_res({{url = "http://192.168.1.50/t.mp4", protocol = "http-get:*:video/mp4:DLNA.ORG_CI=1", size = 9},
                             {url = "http://192.168.1.50/o.mkv", protocol = "http-get:*:video/x-matroska:dlna.org_ci=0", size = 1}},
                            "192.168.1.50")
    eq("res: converted copy, any case", conv and conv.url, "http://192.168.1.50/o.mkv")
    none, why = D.pick_res(res1(""), "192.168.1.50")
    eq("res: empty address", why, "the server gives no address")
    none, why = D.pick_res(res1("{\\an8}weird text"), "192.168.1.50")
    eq("res: unreadable address not shown", why, "not a web address")
    eq("main reason: most common", D.main_reason({a = 1, ["address outside"] = 5, c = 2}), "address outside")
    eq("main reason: tie, alphabetical", D.main_reason({b = 2, a = 2}), "a")
    eq("main reason: none", D.main_reason({}), nil)
    check("didl: empty elements skipped", #videos[1].res == 3 and videos[3].id == "v3")
    eq("didl: date", videos[1].date, 20240501000000)
    check("didl: document order kept", containers[1].pos < videos[1].pos and videos[1].pos < videos[2].pos)
    local wrapped = "<s:Envelope><s:Body><u:BrowseResponse><Result>" .. D.xml_escape(didl)
        .. "</Result><NumberReturned>4</NumberReturned><TotalMatches>9</TotalMatches></u:BrowseResponse></s:Body></s:Envelope>"
    local page = D.parse_browse(wrapped)
    check("browse answer", page and page.returned == 4 and page.total == 9 and #({D.parse_didl(page.didl)})[2] == 3)
    local _, ferr = D.parse_browse("<s:Envelope><s:Body><s:Fault><detail><UPnPError><errorCode>701</errorCode>"
        .. "<errorDescription>No such object</errorDescription></UPnPError></detail></s:Fault></s:Body></s:Envelope>")
    eq("browse fault", ferr, "No such object")
    local key = D.recent_key({machine = "aaaa-1", key = "64$1/2 x"})
    eq("recent key", key, "dlna://aaaa-1/64%241%2F2%20x")
    local id, k = D.parse_recent_key(key)
    check("recent key round trip", id == "aaaa-1" and k == "64$1/2 x")
    eq("not a dlna key", D.parse_recent_key("jellyfin://x/y"), nil)
    eq("duration parse", D.parse_duration("0:00:07"), 7)
    eq("download file from url", D.download_file("http://192.168.1.50:9000/m/Film%20One.mkv?x=1", nil), "Film%20One.mkv")
    eq("download file from mime", D.download_file("http://192.168.1.50:9000/get/1234", "http-get:*:video/mp4:*"),
       "video.mp4")
    eq("download file unknown", D.download_file("http://192.168.1.50:9000/get/1234", "http-get:*:video/x-odd:*"), nil)
    local DL = require "dvp.downloads"
    eq("dlna download name", DL.relative_path({kind = "movie", name = "The Test Movie 2024"},
       DL.safe_ext(D.download_file("http://192.168.1.50/x/v.mkv"))), "The Test Movie 2024.mkv")
end

-- Video menu decoding choice (D62)
do
    local Player = require "dvp.player"
    eq("software decoding", Player.hwdec_choice(true, config.HWDEC_AUTO), "no")
    eq("hardware = configured", Player.hwdec_choice(false, "vaapi-copy"), "vaapi-copy")
    eq("hardware when config says no", Player.hwdec_choice(false, "no"), config.HWDEC_AUTO)
    eq("hardware without a value", Player.hwdec_choice(false, nil), config.HWDEC_AUTO)
    -- Color range row (D93)
    eq("levels label: auto, tagged", Player.levels_label("auto", "full"), "Auto (full)")
    eq("levels label: auto, unknown", Player.levels_label("auto", nil), "Auto")
    eq("levels label: chosen", Player.levels_label("limited", "full"), "Limited")
    eq("levels label: junk", Player.levels_label("x", "limited"), "Auto (limited)")
    local samples = {{t = 0, count = 0}, {t = 3, count = 6}, {t = 6, count = 12}}
    check("drops below the threshold", not Player.sustained_drops(samples, 6, 10, 15))
    samples[#samples + 1] = {t = 8, count = 16}
    check("steady drops", Player.sustained_drops(samples, 8, 10, 15))
    -- A burst long ago doesn't count: old samples are dropped.
    local old_burst = {{t = 0, count = 0}, {t = 1, count = 20}, {t = 30, count = 22}}
    check("old burst ignored", not Player.sustained_drops(old_burst, 30, 10, 15))
    eq("old samples removed (baseline kept)", #old_burst, 2)
    check("no samples", not Player.sustained_drops({}, 5, 10, 15))
    -- Playback speed (D107)
    eq("speed: up", Player.speed_step(1, 1), 1.1)
    eq("speed: down", Player.speed_step(1, -1), 0.9)
    eq("speed: to a tenth, up", Player.speed_step(1.25, 1), 1.3)
    eq("speed: to a tenth, down", Player.speed_step(1.25, -1), 1.2)
    eq("speed: fastest", Player.speed_step(3, 1), 3)
    eq("speed: slowest", Player.speed_step(0.3, -1), 0.3)
    -- Every step there and back: no rounding errors, and 1 is hit exactly.
    local v, steps, ones = 0.3, 0, 0
    while v < 3 and steps < 100 do
        v = Player.speed_step(v, 1); steps = steps + 1
        if v == 1 then ones = ones + 1 end
    end
    eq("speed: steps up", steps, 27)
    while v > 0.3 and steps < 100 do
        v = Player.speed_step(v, -1); steps = steps + 1
        if v == 1 then ones = ones + 1 end
    end
    eq("speed: steps back", steps, 54)
    eq("speed: through normal", ones, 2)
    eq("speed: R3 to normal", Player.speed_toggle(1.3, 1.3), 1)
    eq("speed: R3 back", Player.speed_toggle(1, 1.3), 1.3)
    eq("speed: R3 with none set", Player.speed_toggle(1, nil), nil)
    eq("speed: R3 from a rounded 1", Player.speed_toggle(1.0000001, 1.5), 1.5)
    eq("speed: label", Player.speed_label(1.1), "1.1×")
    eq("speed: label of normal", Player.speed_label(1), "1×")
    eq("speed: label of 1.25", Player.speed_label(1.25), "1.25×")
    eq("remember software", Player.remembered_decoder(true, config.HWDEC_AUTO), "software")
    eq("hardware is the default", Player.remembered_decoder(false, config.HWDEC_AUTO), nil)
    eq("remember hardware when config says no", Player.remembered_decoder(false, "no"), "hardware")
    eq("software is the default with hwdec = no", Player.remembered_decoder(true, "no"), nil)
    local r = Resume.new(nil)
    r:set_decoder("/v/a.mkv", "software")
    eq("no entry, nothing stored", r:get("/v/a.mkv"), nil)
    r:update("/v/a.mkv", 100, 1000, "1", "no")
    r:set_decoder("/v/a.mkv", "software")
    eq("decoder stored", r:get("/v/a.mkv").decoder, "software")
    r:update("/v/a.mkv", 200, 1000, "1", "no")
    eq("decoder kept by update", r:get("/v/a.mkv").decoder, "software")
    r:set_decoder("/v/a.mkv", nil)
    eq("back to default clears it", r:get("/v/a.mkv").decoder, nil)
end

-- Looks for old SD video and deinterlaced rates (D69)
do
    local Looks = require "dvp.looks"
    eq("deinterlaced 29.97i on high: 60, not 90", display.choose_rate(2 * 30000 / 1001, oled, "high"), 60)
    eq("deinterlaced 25i: 50", display.choose_rate(2 * 25, oled, "high"), 50)
    eq("look key: local folder", Looks.memory_key("/home/deck/Videos/Show/Season 1/e01.mkv"),
       "dir:/home/deck/Videos/Show/Season 1")
    eq("look key: server episode by show", Looks.memory_key("https://x/1", {backend = "plex", machine = "m1",
       kind = "episode", show = "Old Show", rating_key = "7"}), "plex:m1:show:Old Show")
    eq("look key: DLNA folder", Looks.memory_key("http://x/v.mpg", {backend = "dlna", machine = "d1",
       kind = "movie", parent = "64$3", rating_key = "64$3$1"}), "dlna:d1:folder:64$3")
    eq("look key: server movie", Looks.memory_key("https://x/2", {backend = "jellyfin", machine = "j1",
       kind = "movie", rating_key = "abc"}), "jellyfin:j1:item:abc")
    eq("look key: a bare URL is not remembered", Looks.memory_key("http://x/y.mp4"), nil)
    eq("source lines", Looks.source_lines(480, ""), 480)
    eq("source lines: cropped", Looks.source_lines(480, "720x360+0+60"), 360)
    local user_vf = {name = "lavfi", label = "mine", enabled = true, params = {graph = "eq"}}
    local base = {shaders = {"~/mine.glsl"}, opts = {mine = "1"}, vf = {user_vf}, deband = "no", iterations = "1"}
    local v = Looks.option_values({look = "crt"}, base, 480)
    check("crt: user shader kept, ours after", v["glsl-shaders"][1] == "~/mine.glsl"
        and v["glsl-shaders"][2] == "~~/shaders/dvp-crt.glsl" and #v["glsl-shaders"] == 2)
    check("crt: line count and user options", v["glsl-shader-opts"].dvp_src_h == "480" and v["glsl-shader-opts"].mine == "1")
    check("crt: no filters, no deband", #v.vf == 1 and v.deband == "no")
    -- Scanline strengths (D79); "crt" is medium, as remembered by v0.8.0–v0.8.4
    eq("crt: medium lines", v["glsl-shader-opts"].dvp_scanlines, "1")
    eq("crt: light lines", Looks.option_values({look = "crt_light"}, base, 480)["glsl-shader-opts"].dvp_scanlines, "0")
    local vs = Looks.option_values({look = "crt_strong"}, base, 480)
    check("crt: strong lines, same shader", vs["glsl-shader-opts"].dvp_scanlines == "2"
        and vs["glsl-shaders"][2] == "~~/shaders/dvp-crt.glsl" and vs["glsl-shader-opts"].dvp_src_h == "480")
    check("off: no scanline option", Looks.option_values({}, base, 480)["glsl-shader-opts"].dvp_scanlines == nil)
    -- Our options in the starting values are dropped, the user's kept (ISSUES.md XII 1.2)
    local dirty = {shaders = {}, opts = {mine = "1", dvp_scanlines = "2", dvp_src_h = "576", dvp_grain = "0.1"}, vf = {}}
    local dv = Looks.option_values({}, dirty, 480)["glsl-shader-opts"]
    check("stale dvp options dropped", dv.mine == "1" and dv.dvp_scanlines == nil and dv.dvp_src_h == nil
        and dv.dvp_grain == nil)
    eq("crt: screen height passed", Looks.option_values({look = "crt"}, base, 480, 1440.0)["glsl-shader-opts"].dvp_screen_h, "1440")
    check("crt: no screen height when unknown", Looks.option_values({look = "crt"}, base, 480, nil)["glsl-shader-opts"].dvp_screen_h == nil)
    check("off: no screen height", Looks.option_values({}, base, 480, 1440)["glsl-shader-opts"].dvp_screen_h == nil)
    eq("stale dvp options replaced", Looks.option_values({look = "crt_light"}, dirty, 480)["glsl-shader-opts"].dvp_scanlines, "0")
    check("crt strengths remembered", (Looks.normalize({look = "crt_strong"}) or {}).look == "crt_strong"
        and (Looks.normalize({look = "crt_light"}) or {}).look == "crt_light")
    eq("crt strength described", table.concat(Looks.describe({look = "crt_light"}), " · "), "CRT, light lines")
    v = Looks.option_values({look = "crt", grain = "medium"}, base, 576)
    check("grain before crt", v["glsl-shaders"][2] == "~~/shaders/dvp-grain.glsl"
        and v["glsl-shaders"][3] == "~~/shaders/dvp-crt.glsl" and v["glsl-shader-opts"].dvp_grain == "0.045"
        and v["glsl-shader-opts"].dvp_src_h == "576")
    v = Looks.option_values({cleanup = "light"}, base, 480)
    check("clean-up light: deband and fspp after the user's filter", v.deband == "yes"
        and v["deband-iterations"] == "1" and #v.vf == 3 and v.vf[1] == user_vf
        and v.vf[3].label == "dvp-cleanup" and v.vf[3].params.graph == "fspp=qp=4" and #v["glsl-shaders"] == 1)
    -- (hardware-decoded frames must reach fspp as software frames)
    check("clean-up: software format first", v.vf[2].name == "format" and v.vf[2].label == Looks.FORMAT_LABEL
        and v.vf[2].params.fmt == "yuv420p")
    v = Looks.option_values({cleanup = "strong"}, base, 480)
    check("clean-up strong: denoise too", v["deband-iterations"] == "2" and v.vf[3].params.graph:find("hqdn3d", 1, true))
    local stale = {shaders = {"~~/shaders/dvp-crt.glsl", "~/mine.glsl", "~~/shaders/dvp-grain.glsl"}, opts = {},
                   vf = {{name = "format", label = "dvp-cleanup-format", params = {fmt = "yuv420p"}}, user_vf,
                         {name = "lavfi", label = "dvp-cleanup", params = {graph = "x"}}}}
    v = Looks.option_values({}, stale, 480)
    check("our old filters never kept from base", #v.vf == 1 and v.vf[1] == user_vf)
    check("our old shaders never kept from base", #v["glsl-shaders"] == 1 and v["glsl-shaders"][1] == "~/mine.glsl")
    v = Looks.option_values({look = "crt"}, stale, 480)
    check("crt from a stale base: once", #v["glsl-shaders"] == 2 and v["glsl-shaders"][2] == "~~/shaders/dvp-crt.glsl")
    v = Looks.option_values({}, base, 480)
    check("off: back to the user's options", #v["glsl-shaders"] == 1 and v["glsl-shader-opts"].mine == "1"
        and #v.vf == 1 and v.deband == "no" and v["deband-iterations"] == "1")
    check("off: options stay a map", (getmetatable(v["glsl-shader-opts"]) or {}).type == "MAP")
    check("unknown look: like off", #Looks.option_values({look = "film"}, base, 480)["glsl-shaders"] == 1)
    -- Color range (D93): mpv's format filter, before every other filter
    v = Looks.option_values({cleanup = "light"}, base, 480, nil, "limited")
    check("levels: first, then the user's filter and clean-up", #v.vf == 4 and v.vf[1].name == "format"
        and v.vf[1].label == Looks.LEVELS_LABEL and v.vf[1].params.colorlevels == "limited"
        and v.vf[2] == user_vf and v.vf[4].label == "dvp-cleanup")
    eq("levels: full", Looks.option_values({}, base, 480, nil, "full").vf[1].params.colorlevels, "full")
    check("levels: auto adds nothing", #Looks.option_values({}, base, 480, nil, "auto").vf == 1
        and #Looks.option_values({}, base, 480, nil, nil).vf == 1)
    check("levels: junk adds nothing", #Looks.option_values({}, base, 480, nil, "pc").vf == 1)
    local with_levels = {shaders = {}, opts = {}, vf = {{name = "format", label = Looks.LEVELS_LABEL,
                                                        params = {colorlevels = "full"}}, user_vf}}
    v = Looks.option_values({}, with_levels, 480)
    check("levels: an old one never kept from base", #v.vf == 1 and v.vf[1] == user_vf)
    check("levels normalized", Looks.normalize_levels("limited") == "limited" and Looks.normalize_levels("full") == "full"
        and Looks.normalize_levels("auto") == nil and Looks.normalize_levels(3) == nil)
    -- looks.json values
    local n = Looks.normalize("crt")
    check("v1 look string", n and n.look == "crt" and n.grain == nil)
    eq("v1 dropped look", Looks.normalize("film"), nil)
    n = Looks.normalize({look = "off", grain = "strong", cleanup = "huge"})
    check("v2 choice: off and unknown values dropped", n and n.grain == "strong" and n.look == nil and n.cleanup == nil)
    eq("all off: nothing stored", Looks.normalize({look = "off", grain = "off"}), nil)
    eq("describe", table.concat(Looks.describe({look = "crt", grain = "light", cleanup = "strong"}), " · "),
       "CRT · Grain: light · Clean-up: strong")
    eq("describe off", #Looks.describe({look = "off"}), 0)
    check("SD: DVD sizes", Looks.is_sd(720, 576) and Looks.is_sd(640, 480) and Looks.is_sd(1024, 576))
    check("SD: not HD or unknown", not Looks.is_sd(1280, 720) and not Looks.is_sd(1920, 1080) and not Looks.is_sd(nil, 480))
    local e = Looks.effective({look = "crt", grain = "light", cleanup = "strong"}, true, false)
    check("HD: no clean-up, rest kept", e.cleanup == nil and e.look == "crt" and e.grain == "light")
    check("HDR: all off", next(Looks.effective({look = "crt", cleanup = "light"}, false, true)) == nil)
    eq("SD SDR: all kept", Looks.effective({cleanup = "light"}, true, true).cleanup, "light")
    eq("serialize: key order", Looks.serialize({b = "1", a = {x = 2, y = "z"}}), "{a={x=2,y=z},b=1}")
    -- Smooth gradients, Sharpen, Blurred bars (D112)
    local full = {shaders = {"~/mine.glsl"}, opts = {mine = "1", dvp_sharpen = "9", dvp_linear = "1", dvp_hdr = "1"}, vf = {},
                  deband = "no", iterations = "1", border = "color", radius = "16.000000"}
    v = Looks.option_values({}, full, 480, 800)
    check("effects off: as they were", v.deband == "no" and v["border-background"] == "color"
        and v["background-blur-radius"] == "16.000000" and v["glsl-shader-opts"].dvp_sharpen == nil
        and v["glsl-shader-opts"].dvp_linear == nil and v["glsl-shader-opts"].dvp_hdr == nil and #v["glsl-shaders"] == 1)
    v = Looks.option_values({gradients = "on"}, full, 480, 800)
    check("gradients: deband only", v.deband == "yes" and v["deband-iterations"] == "1" and #v.vf == 0
        and v["border-background"] == "color")
    v = Looks.option_values({gradients = "on", cleanup = "strong"}, full, 480, 800)
    check("gradients with clean-up: clean-up's passes", v.deband == "yes" and v["deband-iterations"] == "2")
    v = Looks.option_values({bars = "on"}, full, 480, 800)
    check("bars: blur by the screen's height", v["border-background"] == "blur" and v["background-blur-radius"] == "48")
    eq("bars: at 4K", Looks.option_values({bars = "on"}, full, 480, 2160)["background-blur-radius"], "130")
    eq("bars: screen not known", Looks.option_values({bars = "on"}, full, 480)["background-blur-radius"], "48")
    v = Looks.option_values({sharpen = "light", grain = "light", look = "crt"}, full, 480, 800, nil,
                            {strength = "1", n = 2, graph = "x"}, false)
    check("order: user's, motion, sharpen, grain, crt", table.concat(v["glsl-shaders"], " ") ==
        "~/mine.glsl ~~/shaders/dvp-motion.glsl ~~/shaders/dvp-sharpen.glsl ~~/shaders/dvp-grain.glsl ~~/shaders/dvp-crt.glsl")
    -- How values reach the shaders (D113), as probed in mpv 0.41
    local function lin(choice, hdr, linear, m)
        local o = Looks.option_values(choice, full, 480, 800, nil, m, hdr, linear)["glsl-shader-opts"]
        return tostring(o.dvp_linear) .. " " .. tostring(o.dvp_hdr) .. " " .. tostring(o.dvp_motion_hdr)
    end
    local mo = {strength = "1", n = 2, graph = "x"}
    eq("linear: sharpen", lin({sharpen = "strong"}, false, "2"), "2 0 nil")
    eq("linear: not known, mpv's defaults", lin({sharpen = "strong"}, false), "2 0 nil")
    eq("linear: never for HDR", lin({sharpen = "strong"}, true, "2", mo), "0 1 1")
    eq("linear: grain", lin({grain = "light"}, false, "1"), "1 nil nil")
    eq("linear: crt", lin({look = "crt"}, false, "0"), "0 nil nil")
    eq("linear: motion, Battery", lin({}, false, "0", mo), "nil nil 1")
    eq("linear: motion", lin({}, false, "2", mo), "nil nil 0")
    eq("scaling: mpv's defaults", Looks.linear_scaling(true, false, true), "2")
    eq("scaling: Battery", Looks.linear_scaling(false, false, false), "0")
    eq("scaling: no sigmoid", Looks.linear_scaling(true, false, false), "1")
    eq("scaling: linear-upscaling alone is not used", Looks.linear_scaling(true, true, false), "1")
    eq("scaling: no linear-downscaling turns it all off", Looks.linear_scaling(false, false, true), "0")
    eq("scaling: linear-upscaling allows both", Looks.linear_scaling(false, true, true), "2")
    local all = {gradients = "on", sharpen = "strong", bars = "on", look = "crt", grain = "light", cleanup = "light"}
    e = Looks.effective(all, false, false)
    check("HDR: the first three stay", e.gradients == "on" and e.sharpen == "strong" and e.bars == "on"
        and e.look == nil and e.grain == nil and e.cleanup == nil)
    check("video not known: nothing", next(Looks.effective(all, nil, nil)) == nil)
    n = Looks.normalize({gradients = "on", sharpen = "strong", bars = "off", look = "crt"})
    check("effects remembered", n.gradients == "on" and n.sharpen == "strong" and n.bars == nil and n.look == "crt")
    eq("effects described", table.concat(Looks.describe({gradients = "on", sharpen = "light", bars = "on", grain = "off"}), " · "),
       "Smooth gradients · Sharpen: light · Blurred bars")
    eq("summary: none", Looks.summary({bars = "off"}), "Off")
    eq("summary: one", Looks.summary({look = "crt"}), "CRT")
    eq("summary: several", Looks.summary({look = "crt", bars = "on"}), "2 on")
    for _, s in ipairs(Looks.SETTINGS) do
        for _, value in ipairs(Looks.ORDER[s]) do check("label " .. s .. " " .. value, Looks.LABELS[s][value] ~= nil) end
        check("title " .. s, Looks.TITLES[s] ~= nil)
    end
end

-- Subtitle settings remembered per movie or season (D72)
do
    local SM = require "dvp.submemory"
    local Memory = require "dvp.memory"
    local function keys(...)
        local video, scope = Memory.keys(...)
        return tostring(video) .. " | " .. tostring(scope)
    end
    eq("sub keys: movie", keys("/v/Film (2020).mkv"), "file:/v/Film (2020).mkv | file:/v/Film (2020).mkv")
    eq("sub keys: episode", keys("/v/Show/Show S02E03.mkv"), "file:/v/Show/Show S02E03.mkv | dir:/v/Show:season:2")
    eq("sub keys: 1x02", select(2, Memory.keys("/v/Show/show.1x02.mkv")), "dir:/v/Show:season:1")
    eq("sub keys: seasons in one folder differ", select(2, Memory.keys("/v/Show/S01E01.mkv")) == select(2, Memory.keys("/v/Show/S02E01.mkv")), false)
    eq("sub keys: season folder", select(2, Memory.keys("/v/Show/Season 1/01 - Pilot.mkv")), "dir:/v/Show/Season 1")
    eq("sub keys: bare URL", keys("http://x/y.mp4"), "nil | nil")
    local ep = {backend = "plex", machine = "m1", rating_key = "7", kind = "episode", show = "Show", season = 2}
    eq("sub keys: server episode", keys("https://x/1", ep), "plex:m1:item:7 | plex:m1:show:Show:season:2")
    eq("sub keys: server special", select(2, Memory.keys("https://x/1", {backend = "jellyfin", machine = "j", rating_key = "1",
       kind = "episode", show = "Show", season = 0})), "jellyfin:j:show:Show:season:0")
    eq("sub keys: server movie", keys("https://x/2", {backend = "jellyfin", machine = "j", rating_key = "9", kind = "movie"}),
       "jellyfin:j:item:9 | jellyfin:j:item:9")
    eq("sub keys: DLNA episode by title", select(2, Memory.keys("http://x/1", {backend = "dlna", machine = "d", rating_key = "5",
       kind = "movie", parent = "p", name = "Show S03E01"})), "dlna:d:folder:p:season:3")
    eq("sub keys: DLNA movie", select(2, Memory.keys("http://x/1", {backend = "dlna", machine = "d", rating_key = "5",
       kind = "movie", parent = "p", name = "A Film"})), "dlna:d:item:5")

    eq("sub clean: float residue", SM.clean("scale", 1.1 + 0.1 + 0.1), 1.3)
    eq("sub clean: other mpv.conf steps kept", SM.clean("scale", 1.25 + 0.1), 1.35)
    eq("sub clean: clamped", SM.clean("pos", 500), 150)
    eq("sub clean: brightness floor", SM.clean("brightness", 0.1), 0.3)
    eq("sub clean: not a number", SM.clean("scale", "big"), nil)
    eq("sub clean: unknown", SM.clean("volume", 1), nil)

    check("sub spec: off", SM.track_spec(nil).off == true)
    local spec = SM.track_spec({id = 2, lang = "spa", title = "Latino", codec = "subrip", forced = false, external = false})
    check("sub spec: fields", spec.lang == "spa" and spec.title == "Latino" and spec.forced == nil and spec.external == nil)

    local function sub(id, lang, extra)
        local t = extra or {}
        t.type, t.id, t.lang = "sub", id, lang
        return t
    end
    local ep2 = {{type = "audio", id = 1, lang = "spa"}, sub(1, "spa", {forced = true}), sub(2, "fre"),
                 sub(3, "spa", {title = "Latino"}), sub(4, "eng")}
    eq("sub match: other id, not the forced one", SM.match_track(ep2, spec), 3)
    eq("sub match: forced wants forced", SM.match_track(ep2, {lang = "spa", forced = true}), 1)
    eq("sub match: language missing", SM.match_track({sub(1, "eng")}, spec), nil)
    eq("sub match: forced only is no match", SM.match_track({sub(1, "spa", {forced = true})}, spec), nil)
    eq("sub match: two-letter tag", SM.match_track({sub(1, "eng"), sub(2, "es")}, {lang = "spa"}), 2)
    eq("sub match: variant", SM.match_track({sub(1, "eng"), sub(2, "es-419")}, {lang = "spa"}), 2)
    eq("sub match: exact beats variant", SM.match_track({sub(1, "es-419"), sub(2, "spa")}, {lang = "es"}), 2)
    eq("sub match: untagged", SM.match_track({sub(1, "eng"), sub(2, nil)}, {title = "x"}), 2)
    eq("sub match: und is untagged", SM.match_track({sub(1, "eng"), sub(2, "und")}, {}), 2)
    eq("sub match: tagged isn't untagged", SM.match_track({sub(1, "eng")}, {}), nil)
    eq("sub match: same id breaks a tie", SM.match_track({sub(1, "eng"), sub(2, "eng")}, {lang = "eng", id = 2}), 2)
    eq("sub match: not a table", SM.match_track(ep2, "spa"), nil)
    eq("sub match: no tracks", SM.match_track(nil, spec), nil)

    eq("sub normalize: junk", SM.normalize("x"), nil)
    eq("sub normalize: nothing usable", SM.normalize({scale = "big", track = 3, t = 5}), nil)
    local dt = SM.normalize({track = {lang = 5, title = {}, forced = "yes", id = "x"}}).track
    check("sub normalize: damaged track", dt.lang == nil and dt.title == nil and dt.forced == nil and dt.id == nil)
    eq("sub normalize: damaged track matches safely", SM.match_track({sub(1, "eng"), sub(2, nil)}, dt), 2)
    check("sub normalize: off", SM.normalize({track = {off = true, lang = "x"}}).track.lang == nil)
    local n = SM.normalize({scale = 9, delay = 1.5, t = 5})
    check("sub normalize: clean values", n.scale == 2.5 and n.delay == 1.5 and n.t == 5 and n.track == nil)

    -- The store, in a temporary folder (mpv's properties of this test run).
    local dir = os.tmpname()
    os.remove(dir)
    util.mkdir_p(dir)
    local base_scale = mp.get_property_number("sub-scale")
    local m = SM.new(dir)
    local a, b, c = "/v/Show/S01E01.mkv", "/v/Show/S01E02.mkv", "/v/Film.mkv"
    local function scale() return mp.get_property_number("sub-scale") end
    m:start(a)
    m:set("scale", base_scale + 0.5)
    m:set("delay", 1.5)
    eq("sub set: applied", scale(), base_scale + 0.5)
    m:start(b)
    eq("sub season: next episode", scale(), base_scale + 0.5)
    eq("sub delay: not shared in a season", m.memory.entries["file:" .. b], nil)
    eq("sub delay: kept per video", m.memory.entries["file:" .. a].delay, 1.5)
    m:start(c)
    eq("sub session: carries on to an unknown video", scale(), base_scale + 0.5)
    mp.set_property_number("sub-scale", base_scale)   -- as mpv starts
    local fresh = SM.new(dir)
    fresh:start(c)
    eq("sub restart: unknown video has the default", scale(), base_scale)
    fresh:start(b)
    eq("sub restart: season remembered", scale(), base_scale + 0.5)
    fresh:start(c)
    eq("sub restart: a remembered value doesn't leak", scale(), base_scale)
    fresh:start(a)
    fresh:set("scale", base_scale)
    eq("sub set: the default isn't stored", fresh.memory.entries["dir:/v/Show:season:1"], nil)
    fresh:forget(a)
    eq("sub forget: video entry gone", fresh.memory.entries["file:" .. a], nil)
    eq("sub forget: file updated", SM.new(dir).memory.entries["file:" .. a], nil)
    os.remove(util.join(dir, "subtitle-settings.json"))
    mp.set_property_number("sub-scale", base_scale)

    -- Without a data folder (remember_settings = no): until the app closes.
    local session = SM.new(nil)
    session:start(c)
    session:set("scale", base_scale + 0.5)
    eq("no memory: nothing written", util.file_exists(util.join(dir, "subtitle-settings.json")), false)
    eq("no memory: kept for the session", session.memory.entries["file:" .. c].scale, base_scale + 0.5)
    mp.set_property_number("sub-scale", base_scale)
    os.remove(dir)
end

-- Analog triggers: one pull is one press (D90)
do
    local Input = require "dvp.input"
    local function pulls(events)
        local st, n = {}, 0
        for _, ev in ipairs(events) do
            if Input.trigger_pull(st, ev[1], ev[2]) then n = n + 1 end
        end
        return n
    end
    eq("trigger: one pull", pulls({{"down", 10}, {"up", 10.2}}), 1)
    eq("trigger: chatter at the threshold", pulls({{"down", 10}, {"up", 10.004}, {"down", 10.008},
        {"up", 10.012}, {"down", 10.016}, {"up", 10.3}, {"down", 10.304}, {"up", 10.308}}), 1)
    eq("trigger: a stick's release while held", pulls({{"down", 10}, {"up", 10.05}, {"down", 10.053},
        {"up", 10.25}}), 1)
    eq("trigger: two pulls", pulls({{"down", 10}, {"up", 10.15}, {"down", 10.45}, {"up", 10.6}}), 2)
    eq("trigger: too soon after a pull", pulls({{"down", 10}, {"up", 10.02}, {"down", 10.2}}), 1)
    eq("trigger: repeats don't count", pulls({{"down", 10}, {"repeat", 10.5}, {"repeat", 10.55}}), 1)
    eq("trigger: a press event", pulls({{"press", 10}, {"press", 11}}), 2)
    eq("trigger: up alone", pulls({{"up", 10}}), 0)
    -- No key does two things, and the speed actions exist (D107).
    local seen, twice = {}, nil
    for _, keys in pairs(Input.KEYS) do
        for _, key in ipairs(keys) do
            if seen[key] then twice = key end
            seen[key] = true
        end
    end
    eq("each key is bound once", twice, nil)
    -- What a key says about the device in use (D118)
    eq("kind: controller", Input.kind("GAMEPAD_ACTION_DOWN"), "controller")
    eq("kind: keyboard", Input.kind("ENTER"), "keyboard")
    eq("kind: a letter", Input.kind("p"), "keyboard")
    for _, key in ipairs({"WHEEL_UP", "MBTN_BACK", "PLAYPAUSE", "NEXT", "CLOSE_WIN"}) do
        eq("kind: neither, " .. key, Input.kind(key), nil)
    end
    for action in pairs(Input.PLAYBACK_ONLY) do check("keys for " .. action, Input.KEYS[action] ~= nil) end
    check("trigger keys are analog only", Input.ANALOG.GAMEPAD_RIGHT_TRIGGER and Input.ANALOG.GAMEPAD_LEFT_TRIGGER
        and not Input.ANALOG.END)
end

-- Video menu choices remembered per movie or season (D73)
do
    local VM = require "dvp.videomemory"
    local Hdr = require "dvp.hdr"
    eq("video normalize: junk", VM.normalize(3), nil)
    eq("video normalize: nothing usable", VM.normalize({mapping = "x", itm = 7, picture = "zoom", enabled = "no", t = 1}), nil)
    eq("video normalize: HDR off is a value", VM.normalize({enabled = false}).enabled, false)
    local n = VM.normalize({mapping = "app", peak = 5000, itm = 400, picture = "fill", t = 9})
    check("video normalize: values", n.mapping == "app" and n.peak == Hdr.PEAK_MAX and n.itm == 400 and n.picture == "fill" and n.t == 9)
    eq("video normalize: color range kept", VM.normalize({levels = "limited"}).levels, "limited")
    eq("video normalize: bad color range", VM.normalize({levels = "tv"}), nil)
    eq("video picture: bars isn't a mode", VM.normalize_picture("bars"), nil)
    eq("video picture: bad crop", VM.normalize_picture({crop = "1;rm", w = 1, h = 1}), nil)
    eq("video picture: crop without size", VM.normalize_picture({crop = "960x720+160+0"}), nil)
    eq("video picture: crop", VM.normalize_picture({crop = "960x720+160+0", w = 1280, h = 720}).crop, "960x720+160+0")
    local crop = {crop = "960x720+160+0", w = 1280, h = 720}
    eq("video crop: same size", VM.crop_for(crop, 1280, 720), "960x720+160+0")
    eq("video crop: other size", VM.crop_for(crop, 1920, 1080), nil)
    eq("video crop: size unknown", VM.crop_for(crop, nil, nil), nil)
    eq("video crop: a mode", VM.crop_for("fill", 1280, 720), nil)

    local dir = os.tmpname()
    os.remove(dir)
    util.mkdir_p(dir)
    local vm = VM.new(dir)
    local a, b, film = "/v/Show/S01E01.mkv", "/v/Show/S01E02.mkv", "/v/Film.mkv"
    eq("video memory: nothing yet", vm:start(a), nil)
    vm:set("itm", 400)
    eq("video memory: next episode", vm:start(b).itm, 400)
    eq("video memory: other movie", vm:start(film), nil)
    vm:set("enabled", false)
    eq("video memory: restart", VM.new(dir):start(film).enabled, false)
    vm:start(a)
    vm:set("itm", nil)
    eq("video memory: entry emptied", vm:start(b), nil)

    -- Quality of online videos, per list (D89)
    local Memory = require "dvp.memory"
    local function online_item(key, parent)
        return {backend = "online", machine = "web", key = key, rating_key = key, kind = "online", parent = parent}
    end
    local v1, v2 = online_item("https://y/1", "/v/Talks.m3u"), online_item("https://y/2", "/v/Talks.m3u")
    local v3 = online_item("https://y/3", "https://www.youtube.com/playlist?list=PLx")
    local alone = online_item("https://y/4", nil)
    eq("list key: list file", Memory.list_key(v1), "online:web:list:/v/Talks.m3u")
    eq("list key: playlist", Memory.list_key(v3), "online:web:list:https://www.youtube.com/playlist?list=PLx")
    eq("list key: no list, the video", Memory.list_key(alone), "online:web:item:https://y/4")
    eq("list key: same as the video's own entry", Memory.list_key(alone), (Memory.keys(nil, alone)))
    eq("list key: not online", Memory.list_key({backend = "plex", machine = "m", key = "1", parent = "/x"}), nil)
    eq("list key: nothing", Memory.list_key(nil), nil)
    eq("video normalize: quality", VM.normalize({quality = "1440"}).quality, "1440")
    eq("video normalize: quality auto", VM.normalize({quality = "auto"}).quality, "auto")
    eq("video normalize: bad quality", VM.normalize({quality = "best"}), nil)
    eq("video normalize: quality as a number", VM.normalize({quality = 1440}), nil)
    eq("quality keep: other than config", VM.quality_to_keep("1440", "auto"), "1440")
    eq("quality keep: config's", VM.quality_to_keep("auto", "auto"), nil)
    eq("quality keep: auto over config 1440", VM.quality_to_keep("auto", "1440"), "auto")
    eq("quality keep: config unknown", VM.quality_to_keep("auto", nil), nil)
    eq("video memory: no quality yet", vm:quality(v1), nil)
    vm:set_quality(v1, "1440")
    eq("video memory: quality", vm:quality(v1), "1440")
    eq("video memory: quality for the list", vm:quality(v2), "1440")
    eq("video memory: other list", vm:quality(v3), nil)
    eq("video memory: not in a list", vm:quality(alone), nil)
    vm:set_quality(alone, "720")
    eq("video memory: a video alone", vm:quality(alone), "720")
    eq("video memory: quality kept", VM.new(dir):quality(v2), "1440")
    vm:set_quality(v2, nil)
    eq("video memory: quality back to config", VM.new(dir):quality(v1), nil)
    eq("video memory: quality, nothing online", vm:quality({backend = "plex", key = "1"}), nil)
    os.remove(util.join(dir, "video-settings.json"))
    os.remove(dir)

    -- Precedence of the HDR choices: remembered, session, config.ini.
    local cfg = config.defaults()
    local hdr = Hdr.new(cfg, "tv", nil)
    local told = {}
    hdr.on_choice = function(f, v) told[f] = v == nil and "default" or v end
    hdr:use(nil)
    eq("hdr use: config", hdr.mapping, "static")
    hdr:use({mapping = "app", peak = 800})
    check("hdr use: remembered", hdr.mapping == "app" and hdr.peak == 800)
    hdr:use({enabled = false})
    eq("hdr use: off is kept", hdr.enabled, false)
    check("hdr use: rest back to config", hdr.mapping == "static" and hdr.peak == 1000)
    hdr:use(nil)
    eq("hdr use: remembered doesn't leak", hdr.enabled, true)
    hdr:set_itm(1)
    eq("hdr choose: told", told.itm, 300)
    hdr:use(nil)
    eq("hdr session: carries on", hdr.itm, 300)
    eq("hdr session: remembered wins", (hdr:use({itm = 600}) or hdr.itm), 600)
    hdr:use(nil)
    hdr:set_itm(-1)
    eq("hdr choose: config value isn't stored", told.itm, "default")
    hdr:toggle()
    eq("hdr toggle: told", told.enabled, false)
    hdr:toggle()
    eq("hdr toggle back: default", told.enabled, "default")
    hdr:use(nil)
    if hdr.check_timer then hdr.check_timer:kill() end
    eq("config: remember_settings default", config.defaults().playback.remember_settings, true)
    eq("config: remember_settings off", config.from_text("[playback]\nremember_settings = no\n").playback.remember_settings, false)
end

-- Online videos (D84) -------------------------------------------------------------
-- Made-up links (example.org) and Blender's open movies. (In a function
-- of its own: the main chunk is near Lua's 200 locals.)
;(function()
    local ON = require "dvp.online"
    -- addresses
    local sc, sh, sp, sq = ON.split_url("HTTPS://Www.Example.org:8080/a/b.mp4?x=1#t")
    check("online split", sc == "https" and sh == "www.example.org" and sp == "/a/b.mp4" and sq == "x=1")
    eq("online split: no scheme", ON.split_url("example.org/a"), nil)
    eq("online split: file", ON.split_url("file:///etc/passwd"), nil)
    eq("online split: other scheme", ON.split_url("ftp://example.org/a.mp4"), nil)
    eq("online split: credentials", ON.split_url("https://user:pw@example.org/a"), nil)
    eq("online split: empty host", ON.split_url("https:///a"), nil)
    eq("online split: control characters", ON.split_url("https://example.org/a\1b.mp4"), nil)
    eq("online split: NUL", ON.split_url("https://example.org/x\0y.mp4"), nil)
    eq("online normalize", ON.normalize("HTTPS://Www.Example.ORG:8080/A/B.mp4?X=1"), "https://www.example.org:8080/A/B.mp4?X=1")
    eq("online canonical: scheme and host lowercase", ON.canonical("HTTP://Example.org/Film.mp4"), "http://example.org/Film.mp4")
    local rk = ON.recent_key({key = ON.canonical("HTTPS://Example.org/Film.mp4")})
    local _, rurl = ON.parse_recent_key(rk)
    eq("online recent key from an uppercase link", rurl, "https://example.org/Film.mp4")
    local BBB = "aqz-KE-bpKQ"
    local W = "https://www.youtube.com/watch?v=" .. BBB
    eq("yt id: watch", ON.youtube_id(W), BBB)
    eq("yt id: params around", ON.youtube_id("https://youtube.com/watch?feature=x&v=" .. BBB .. "&t=42s&list=PLx"), BBB)
    eq("yt id: short link", ON.youtube_id("https://youtu.be/" .. BBB .. "?t=10"), BBB)
    eq("yt id: shorts", ON.youtube_id("https://www.youtube.com/shorts/" .. BBB), BBB)
    eq("yt id: live", ON.youtube_id("https://m.youtube.com/live/" .. BBB .. "?si=x"), BBB)
    eq("yt id: embed", ON.youtube_id("https://www.youtube-nocookie.com/embed/" .. BBB), BBB)
    eq("yt id: music", ON.youtube_id("https://music.youtube.com/watch?v=" .. BBB), BBB)
    eq("yt id: playlist", ON.youtube_id("https://www.youtube.com/playlist?list=PLabc"), nil)
    eq("yt folder: playlist", ON.youtube_folder("https://youtube.com/playlist?list=PLab_c-1&si=x"),
       "https://www.youtube.com/playlist?list=PLab_c-1")
    eq("yt folder: channel", ON.youtube_folder("https://www.youtube.com/@BlenderOfficial"),
       "https://www.youtube.com/@BlenderOfficial/videos")
    eq("yt folder: channel tab", ON.youtube_folder("https://m.youtube.com/@BlenderOfficial/streams?x=1"),
       "https://www.youtube.com/@BlenderOfficial/streams")
    eq("yt folder: other tab", ON.youtube_folder("https://www.youtube.com/@BlenderOfficial/featured"),
       "https://www.youtube.com/@BlenderOfficial/videos")
    eq("yt folder: channel id", ON.youtube_folder("https://www.youtube.com/channel/UC1234abcd/videos"),
       "https://www.youtube.com/channel/UC1234abcd/videos")
    eq("yt folder: a video isn't", ON.youtube_folder("https://www.youtube.com/watch?v=" .. BBB .. "&list=PLx"), nil)
    eq("yt folder: home page isn't", ON.youtube_folder("https://www.youtube.com/"), nil)
    eq("yt folder: bad list", ON.youtube_folder("https://www.youtube.com/playlist?list=<x>"), nil)
    eq("yt folder label", ON.fallback_label("https://www.youtube.com/playlist?list=PLabc"), "YouTube playlist PLabc")
    eq("yt channel label", ON.fallback_label("https://www.youtube.com/@BlenderOfficial"), "YouTube channel @BlenderOfficial")
    eq("yt id: channel", ON.youtube_id("https://www.youtube.com/@BlenderOfficial"), nil)
    eq("yt id: embedded playlist", ON.youtube_id("https://www.youtube.com/embed/videoseries?list=PLx"), nil)
    eq("yt id: too short", ON.youtube_id("https://youtu.be/abc"), nil)
    eq("yt id: other site", ON.youtube_id("https://example.org/watch?v=" .. BBB), nil)
    check("yt is_youtube", ON.is_youtube("https://youtu.be/x") and ON.is_youtube("https://www.youtube.com/@c")
        and not ON.is_youtube("https://notyoutube.com/watch?v=" .. BBB))
    eq("online canonical yt", ON.canonical("https://youtu.be/" .. BBB .. "?t=1"), W)
    eq("online canonical other", ON.canonical("https://example.org/v/1"), "https://example.org/v/1")
    check("online direct", ON.is_direct("https://example.org/films/A%20Film.MP4?sig=1")
        and ON.is_direct("http://example.org/live/stream.m3u8")
        and not ON.is_direct("https://archive.org/details/BigBuckBunny_124")
        and not ON.is_direct("https://www.youtube.com/watch.mp4?v=" .. BBB))
    local WP = "https://commons.wikimedia.org/wiki/File:Big_Buck_Bunny_4K.webm"
    check("online wiki file page is a page", ON.is_wiki_page(WP) and not ON.is_direct(WP)
        and ON.play_path(WP) == "ytdl://" .. WP
        and not ON.is_direct("https://de.wikipedia.org/wiki/Datei%3AFilm.ogv")
        and not ON.is_direct("https://en.m.wikipedia.org/wiki/File:Clip.webm"))
    check("online wiki: real files stay files", ON.is_direct("https://upload.wikimedia.org/wikipedia/commons/a/ab/Film.webm")
        and ON.is_direct("https://example.org/wiki/films/Film.mp4")
        and ON.is_direct("https://example.org/videos/Show:%20Pilot.mkv")
        and not ON.is_wiki_page("https://example.org/wiki/films/Film.mp4"))
    check("online manifests", ON.is_manifest("https://example.org/live/a.m3u8") and ON.is_manifest("https://example.org/d.mpd")
        and not ON.is_manifest("https://example.org/a.mp4"))
    eq("online file name", ON.file_name("https://example.org/films/A%20Film.mp4?x"), "A Film.mp4")
    eq("online file name: none", ON.file_name("https://example.org/"), nil)
    eq("online file name: no escapes into paths", ON.file_name("https://example.org/a%2Fb.mp4"), nil)
    eq("online play path direct", ON.play_path("https://example.org/a.mkv"), "https://example.org/a.mkv")
    eq("online play path yt", ON.play_path("https://youtu.be/" .. BBB), "ytdl://" .. W)
    eq("online play path other", ON.play_path("https://archive.org/details/x"), "ytdl://https://archive.org/details/x")
    -- lists
    eq("extinf title", ON.extinf_title('-1 tvg-name="A, B" group-title="x",The Title '), "The Title")
    eq("extinf title plain", ON.extinf_title("123,Film"), "Film")
    eq("extinf no title", ON.extinf_title("-1,"), nil)
    eq("extinf no comma", ON.extinf_title("-1"), nil)
    local list = table.concat({
        "\239\187\191#EXTM3U",
        "#EXTINF:-1,Big Buck Bunny",
        W .. "&t=30s\r",
        "# a comment",
        "",
        "https://youtu.be/" .. BBB,                      -- the same video again
        "#EXTINF:596,Sintel",
        "  https://example.org/sintel.mp4   (the film)  ",
        "/home/deck/Videos/local.mkv",                    -- not a link
        "https://www.youtube.com/playlist?list=PLabc",
        "https://www.youtube.com/feed/subscriptions",
        "javascript:alert(1)",
        "HTTP://EXAMPLE.ORG/upper.webm",
        "https://archive.org/details/BigBuckBunny_124",
    }, "\n")
    local links, skipped = ON.parse_m3u(list)
    eq("m3u links", #links, 5)
    check("m3u first", links[1].key == W and links[1].title == "Big Buck Bunny" and links[1].url == W .. "&t=30s")
    check("m3u duplicate dropped", links[2].url == "https://example.org/sintel.mp4" and links[2].title == "Sintel")
    check("m3u playlist is a folder", links[3].folder and links[3].key == "https://www.youtube.com/playlist?list=PLabc"
        and not links[1].folder)
    check("m3u title only for its link", links[4].title == nil and links[5].title == nil)
    eq("m3u uppercase scheme and host lowercased", links[4].url, "http://example.org/upper.webm")
    eq("m3u skipped", skipped.count, 3)
    eq("m3u skipped: not links", skipped.by["not a web address"], 2)
    eq("m3u skipped: other YouTube pages", skipped.by["not a YouTube video, playlist or channel"], 1)
    eq("m3u main reason", ON.main_reason(skipped.by), "not a web address")
    local empty_links, empty_skipped = ON.parse_m3u("")
    check("m3u empty", #empty_links == 0 and empty_skipped.count == 0)
    local many = {}
    for i = 1, 5100 do many[#many + 1] = "https://example.org/" .. i .. ".mp4" end
    eq("m3u capped", #ON.parse_m3u(table.concat(many, "\n")), 5000)
    eq("m3u long link skipped", select(2, ON.parse_m3u("https://example.org/" .. string.rep("a", 3000))).count, 1)
    -- names
    eq("online label yt", ON.fallback_label(W), "YouTube video " .. BBB)
    eq("online label file", ON.fallback_label("https://example.org/The.Film.2001.mp4", true), "The Film 2001")
    eq("online label page", ON.fallback_label("https://www.example.org/watch/123"), "example.org · 123")
    eq("online label host", ON.fallback_label("https://example.org/"), "example.org")
    eq("online site", ON.site("https://www.archive.org/x"), "archive.org")
    eq("online site yt", ON.site("https://youtu.be/" .. BBB), "YouTube")
    eq("oembed url", ON.oembed_url("https://youtu.be/" .. BBB),
       "https://www.youtube.com/oembed?format=json&url=https%3A%2F%2Fwww.youtube.com%2Fwatch%3Fv%3D" .. BBB)
    -- "Recently played"
    local item = {backend = "online", machine = "web", key = W}
    eq("online recent key", ON.recent_key(item), "online:" .. W)
    local rid, rkey = ON.parse_recent_key("online:" .. W)
    check("online parse recent", rid == "web" and rkey == W)
    eq("online parse recent: not ours", ON.parse_recent_key("dlna://x/y"), nil)
    eq("online recent key: no link", ON.recent_key({key = "/etc/passwd"}), nil)
    -- formats
    eq("stream height deck", ON.stream_height(800), 1080)
    eq("stream height 720", ON.stream_height(720), 720)
    eq("stream height 1080", ON.stream_height(1080), 1080)
    eq("stream height 1600", ON.stream_height(1600), 2160)
    eq("stream height 4K", ON.stream_height(2160), 2160)
    eq("stream height 8K screen", ON.stream_height(4320), 2160)
    eq("stream height unknown", ON.stream_height(nil), 1080)
    eq("stream height: no window size yet", ON.stream_height(0), 1080)
    eq("stream height: negative", ON.stream_height(-1, "auto"), 1080)
    eq("quality label: no window size yet", ON.quality_label("auto", 0), "Auto (1080p)")
    eq("stream height auto: the screen", ON.stream_height(800, "auto"), 1080)
    eq("stream height set: deck 1440", ON.stream_height(800, "1440"), 1440)
    eq("stream height set: lower than the screen", ON.stream_height(2160, "1080"), 1080)
    eq("stream height set: 720", ON.stream_height(800, "720"), 720)
    eq("quality label: a height", ON.quality_label("1440", 800), "1440p")
    eq("quality label: auto on a Deck", ON.quality_label("auto", 800), "Auto (1080p)")
    eq("quality label: auto on a 4K TV", ON.quality_label("auto", 2160), "Auto (2160p)")
    eq("download height deck", ON.download_height("auto", "deck-oled"), 1080)
    eq("download height lcd", ON.download_height("auto", "deck-lcd"), 1080)
    eq("download height tv", ON.download_height("auto", "tv"), 2160)
    eq("download height set", ON.download_height("1440", "deck-oled"), 1440)
    eq("download height best", ON.download_height("best", "tv"), 4320)
    local f1, s1 = ON.format_spec(2160, "deck-oled")
    eq("format deck 4K: no AV1 first", f1,
       "bv[vcodec!^=av01]+ba/bv*[vcodec!^=av01]+ba/b[vcodec!^=av01]/bv[vcodec!^=av01]/bv+ba/bv*+ba/b/bv")
    eq("format sort: original audio, resolution, HDR, surround", s1, "lang,res:2160,hdr:12,channels")
    local f2 = ON.format_spec(1080, "deck-oled")
    eq("format deck 1080: AV1 fine", f2, "bv+ba/bv*+ba/b/bv")
    eq("format tv 4K: AV1 fine", (ON.format_spec(2160, "tv")), "bv+ba/bv*+ba/b/bv")
    check("format: a video-only stream first (D86)", f2:find("bv+ba", 1, true) == 1)
    check("format: a video with no sound last (D92)", f1:sub(-3) == "/bv" and f2:sub(-3) == "/bv")
    eq("sub langs", ON.sub_langs("eng,spa"), "en($|-.*),es($|-.*)")
    eq("sub langs default", ON.sub_langs(""), "en($|-.*)")
    eq("sub langs dedupe", ON.sub_langs("por,pt-br,pob"), "pt($|-.*)")
    -- (yt-dlp matches each one as a regular expression, followed by "$".)
    local function sub_match(re, lang)
        local two = re:match("^(%a%a)%(%$|%-%.%*%)$")
        return two ~= nil and (lang == two or lang:sub(1, 3) == two .. "-")
    end
    check("sub langs: regions and suffixes", sub_match("es($|-.*)", "es") and sub_match("es($|-.*)", "es-419")
        and sub_match("en($|-.*)", "en-orig"))
    check("sub langs: not other languages", not sub_match("es($|-.*)", "est") and not sub_match("ja($|-.*)", "jav")
        and not sub_match("fi($|-.*)", "fil"))
    local ca = ON.common_args("/d/c.txt")
    check("ytdlp common args", table.concat(ca, " ") ==
        "--ignore-config --no-warnings --no-playlist --js-runtimes quickjs --cookies /d/c.txt")
    check("ytdlp no cookies", table.concat(ON.common_args(nil), " "):find("cookies") == nil)
    local raw = ON.raw_options("lang,res:1080", "en.*", nil)
    check("raw options", raw["format-sort"] == "lang,res:1080" and raw["sub-langs"] == "en.*"
        and raw["js-runtimes"] == "quickjs" and raw["ignore-config"] == "" and raw.cookies == nil)
    eq("raw options cookies", ON.raw_options("s", "", "/c")["cookies"], "/c")
    eq("raw options no langs", ON.raw_options("s", "", nil)["sub-langs"], nil)
    local da = ON.download_args(W, "313+251", "/d/.F.mkv.parts", "en.*")
    check("download args: link last after --", da[#da] == W and da[#da - 1] == "--")
    check("download args: into the folder as mkv", table.concat(da, " "):find("-o /d/.F.mkv.parts/video.%(ext)s", 1, true)
        and table.concat(da, " "):find("--merge-output-format mkv", 1, true))
    check("download args: formats kept", da[1] == "-f" and da[2] == "313+251")
    check("download args: no subs", table.concat(ON.download_args(W, "x", "/d", ""), " "):find("sub") == nil)
    -- errors
    local why, retry = ON.error_text("WARNING: x\nERROR: [youtube] " .. BBB .. ": Sign in to confirm you’re not a bot. ...")
    check("ytdlp error: bot check", why:find("sign in", 1, true) ~= nil and why:find("cookies", 1, true) ~= nil and not retry)
    check("ytdlp error: age", (ON.error_text("ERROR: [youtube] x: Sign in to confirm your age")):find("Age", 1, true) == 1)
    eq("ytdlp error: private", (ON.error_text("ERROR: [youtube] x: Private video. Sign in if…")), "This video is private")
    eq("ytdlp error: gone", (ON.error_text("ERROR: [youtube] x: Video unavailable")), "This video is no longer available")
    local nwhy, nretry = ON.error_text("ERROR: [youtube] x: Unable to download API page: <urlopen error [Errno -3] "
        .. "Temporary failure in name resolution>")
    check("ytdlp error: offline", nwhy == "No internet connection" and nretry)
    eq("ytdlp error: other", (ON.error_text("ERROR: [archive.org] BigBuck: Something odd happened")), "Something odd happened")
    eq("ytdlp error: nothing", (ON.error_text("")), "yt-dlp didn't answer")
    -- yt-dlp answers
    local info = ON.parse_info({title = " Sintel ", channel = "Blender", duration = 888.5,
        requested_formats = {{format_id = "313", filesize = 1000}, {format_id = "251", filesize_approx = 200}}})
    check("ytdlp info", info.title == "Sintel" and info.channel == "Blender" and info.formats == "313+251"
        and info.size == 1200 and info.live == false)
    eq("ytdlp info: size unknown", ON.parse_info({requested_formats = {{format_id = "1", filesize = 5}, {format_id = "2"}}}).size, nil)
    check("ytdlp info: live", ON.parse_info({format_id = "96", is_live = true}).live and ON.parse_info({live_status = "is_upcoming"}).live)
    eq("ytdlp info: one format", ON.parse_info({format_id = "18", filesize = 10}).formats, "18")
    eq("ytdlp info: not json", ON.parse_info(nil), nil)
    check("ytdlp info: playlist", ON.parse_info({_type = "playlist", title = "Shorts"}).playlist
        and ON.parse_info({_type = "multi_video"}).playlist and not ON.parse_info({format_id = "18"}).playlist)
    -- an uppercase link is the same link
    local ul = ON.parse_m3u("HTTPS://Example.ORG/Film.mp4\nhttps://example.org/Film.mp4\n")
    check("m3u uppercase link", #ul == 1 and ul[1].url == "https://example.org/Film.mp4"
        and ul[1].key == "https://example.org/Film.mp4")
    local cl, cs = ON.parse_m3u("https://example.org/a\1b.mp4\nhttps://example.org/c.mp4\n")
    check("m3u control characters skipped", #cl == 1 and cs.count == 1 and cs.by["not a web address"] == 1)

    -- library: a list file is a folder named after it, opened by this backend
    local cfgl = config.defaults()
    local le = library.parse_listing("f\t1\t10\tMy.Videos.m3u\0f\t1\t10\tnotes.txt\0d\t1\t0\tFolder\0", "/v", cfgl, "name")
    eq("list in listing", #le, 2)
    local lst
    for _, e in ipairs(le) do if e.list then lst = e end end
    check("list entry", lst and lst.is_dir and lst.label == "My Videos" and lst.server.backend == "online"
        and lst.server.kind == "list" and lst.server.key == "/v/My.Videos.m3u")

    -- downloads: names, yt-dlp's folder and subtitles
    eq("dl online path", DL.relative_path({kind = "online", show = "Talks", name = "A: B"}, "mkv"), "Talks/A B.mkv")
    eq("dl online path no list", DL.relative_path({kind = "online", title = "T"}, "mkv"), "Online videos/T.mkv")
    eq("dl parts dir", DL.parts_dir("/d/Talks/A B.mkv"), "/d/Talks/.A B.mkv.parts")
    local ys = DL.ytdlp_subs("/p", {"video.mkv", "video.es.vtt", "video.en-US.vtt", "video.f313.webm.part", "video.x.json"})
    check("dl ytdlp subs", #ys == 2 and ys[1].lang == "en-US" and ys[1].file == "/p/video.en-US.vtt" and ys[2].lang == "es"
        and ys[1].move)
    eq("dl ytdlp subs: extension case", (DL.ytdlp_subs("/p", {"video.fr.VTT"})[1] or {}).ext, "vtt")
    local rs = DL.subtitle_paths("/d/T.mkv", {{file = "/p/a", lang = "es-419", ext = "vtt", move = true},
        {file = "/p/b", lang = "pt_BR", ext = "vtt"}, {file = "/p/c", lang = "zh-Hant", ext = "srt"},
        {file = "/p/d", lang = "../x", ext = "srt"}})
    check("dl subtitle regions", rs[1].path == "/d/T.es-419.vtt" and rs[1].move and rs[2].path == "/d/T.pt-br.vtt"
        and not rs[2].move and rs[3].path == "/d/T.zh-hant.srt" and rs[4].path == "/d/T.und.srt")
    check("dl space: joined parts need the size again", DL.enough_space(DL.SPACE_MARGIN + 250, 150, 50, true)
        and not DL.enough_space(DL.SPACE_MARGIN + 249, 150, 50, true))
    -- subtitle storage of a long link: under Linux's 255 bytes, distinct
    local long = "https://example.org/v?" .. string.rep("a", 300)
    local k1 = SubDL.server_key({backend = "online", machine = "web", rating_key = long})
    local k2 = SubDL.server_key({backend = "online", machine = "web", rating_key = long .. "b"})
    check("sub key: long link", #k1 <= 120 and k1:match("^online%-web%-https___example_org_v_aaa") and k1 ~= k2)
    eq("sub key: short link unchanged", SubDL.server_key({backend = "online", machine = "web", rating_key = "https://e.org/a"}),
       "online-web-https___e_org_a")
    eq("hash hex", util.hash_hex(""), "0000150500000000")
    check("hash hex differs", util.hash_hex("abc") ~= util.hash_hex("acb") and #util.hash_hex(long) == 16)
    eq("dl status never 100% early", DL.status_text({status = "downloading", size = 100}, 130), "99%")

    -- video info from yt-dlp
    local vd = VI.from_ytdlp({title = "Big Buck Bunny", channel = "Blender", upload_date = "20140110", duration = 635,
        webpage_url = W, requested_formats = {
            {vcodec = "vp09.02.51.10", acodec = "none", width = 3840, height = 2160, fps = 60, dynamic_range = "HDR10",
             filesize = 2e9},
            {vcodec = "none", acodec = "opus", audio_channels = 2, language = "en", filesize = 1e7}},
        requested_subtitles = {es = {ext = "vtt"}, en = {ext = "vtt"}}}, "Online · YouTube")
    check("vi ytdlp video", vd.video.codec == "vp9" and vd.video.bit_depth == 10 and vd.video.transfer == "smpte2084"
        and vd.video.primaries == "bt2020" and vd.video.height == 2160)
    check("vi ytdlp audio", #vd.audio == 1 and vd.audio[1].codec == "opus" and vd.audio[1].channels == 2)
    check("vi ytdlp file", vd.file.size == 2.01e9 and vd.file.uploaded == "2014-01-10" and vd.file.channel == "Blender")
    check("vi ytdlp subs sorted", #vd.subs == 2 and vd.subs[1].lang == "en")
    local vrows = {}
    for _, s in ipairs(VI.sections(vd)) do for _, r in ipairs(s.rows) do vrows[r.label] = r.value end end
    check("vi ytdlp rows", vrows.Channel == "Blender" and vrows.Uploaded == "2014-01-10" and vrows.HDR == "HDR10"
        and vrows.Link == W)
    local sd = VI.from_ytdlp({vcodec = "avc1.640028", acodec = "mp4a.40.2", height = 720, audio_channels = 6,
        dynamic_range = "SDR"}, "x")
    check("vi ytdlp one format", sd.video.codec == "h264" and sd.video.transfer == nil and sd.audio[1].codec == "aac"
        and sd.audio[1].channels == 6)
    eq("vi ytdlp av1 depth", VI.from_ytdlp({vcodec = "av01.0.12M.10", dynamic_range = "HLG"}, "x").video.transfer,
       "arib-std-b67")
    local dv = VI.from_ytdlp({vcodec = "dvh1.08.06", dynamic_range = "DV"}, "x").video
    check("vi ytdlp dolby vision", dv.codec == "hevc" and dv.transfer == "smpte2084" and dv.primaries == "bt2020"
        and dv.bit_depth == 10)

    -- settings
    local dc = config.defaults()
    check("config online defaults", dc.online.download_quality == "auto" and dc.online.cookies_file == "cookies.txt")
    eq("config online quality", config.from_text("[online]\ndownload_quality = 1440\n").online.download_quality, "1440")
    eq("config stream quality default", dc.online.stream_quality, "auto")
    eq("config stream quality", config.from_text("[online]\nstream_quality = 1440\n").online.stream_quality, "1440")
    local sq_cfg, sq_warn = config.from_text("[online]\nstream_quality = best\n")
    check("config stream quality: no best", sq_cfg.online.stream_quality == "auto" and #sq_warn == 1)

    -- the backend: entries, progress, router
    local res = Resume.new(nil)
    local fake_dl = {}
    local cfgo = config.defaults()
    local on = ON.new(nil, {resume = res, cfg = cfgo, device = "deck-oled"})
    -- streaming: the screen's height by default (1080p on a Deck), or stream_quality (D88)
    eq("stream format: deck default 1080p", select(2, on:stream_format(800)), "lang,res:1080,hdr:12,channels")
    eq("stream format: deck default AV1 fine", (on:stream_format(800)), "bv+ba/bv*+ba/b/bv")
    local cfg1440 = config.from_text("[online]\nstream_quality = 1440\n")
    local f1440, s1440 = ON.new(nil, {resume = res, cfg = cfg1440, device = "deck-oled"}):stream_format(800)
    check("stream format: deck 1440p, no AV1 first", s1440 == "lang,res:1440,hdr:12,channels"
        and f1440:find("bv[vcodec!^=av01]+ba", 1, true) == 1)
    eq("stream format: 1080 on a 4K TV", select(2, ON.new(nil, {cfg = config.from_text("[online]\nstream_quality = 1080\n"),
        device = "tv"}):stream_format(2160)), "lang,res:1080,hdr:12,channels")
    -- the Video menu's Quality, chosen for the list (D89), wins over config.ini
    local chosen = {}
    local onq = ON.new(nil, {resume = res, cfg = cfgo, device = "deck-oled"})
    onq.remembered_quality = function(item) return chosen[item.parent] end
    local qa, qb = {key = "a", parent = "/v/A.m3u"}, {key = "b", parent = "/v/B.m3u"}
    chosen["/v/A.m3u"] = "1440"
    eq("quality for: chosen for the list", onq:quality_for(qa), "1440")
    eq("quality for: other list, config", onq:quality_for(qb), "auto")
    eq("quality for: unknown link", onq:quality_for(nil), "auto")
    -- "Recently played" knows the link only: the list it was played from (D92)
    local qr = ON.recent_ref("web", "https://example.org/r")
    eq("quality for: recent, list unknown", onq:quality_for(qr), "auto")
    onq.data.lists["https://example.org/r"] = "/v/A.m3u"
    eq("quality for: recent, its list's", onq:quality_for(qr), "1440")
    check("quality for: the ref is left alone", qr.parent == nil)
    local fq, sq = onq:stream_format(800, qa)
    check("stream format: the list's 1440p on a Deck", sq == "lang,res:1440,hdr:12,channels"
        and fq:find("bv[vcodec!^=av01]+ba", 1, true) == 1)
    eq("stream format: other list at the screen's", select(2, onq:stream_format(800, qb)), "lang,res:1080,hdr:12,channels")
    chosen["/v/B.m3u"] = "auto"
    local onq14 = ON.new(nil, {resume = res, cfg = cfg1440, device = "deck-oled"})
    onq14.remembered_quality = onq.remembered_quality
    eq("quality for: auto chosen over config 1440", select(2, onq14:stream_format(800, qb)), "lang,res:1080,hdr:12,channels")
    eq("stream options: the list's format", select(1, onq:stream_options(800, qa)), fq)
    local e1 = on:entry_for({url = W .. "&t=3", key = W, title = "Big Buck Bunny"}, "/v/Talks.m3u", "Talks", 1)
    check("online entry", e1.path == "ytdl://" .. W and e1.label == "Big Buck Bunny" and e1.server.parent == "/v/Talks.m3u"
        and e1.server.show == "Talks" and e1.server.kind == "online" and not e1.server.untitled)
    eq("online item_for", on:item_for(e1.path), e1.server)
    local e2 = on:entry_for({url = "https://example.org/a.mp4", key = "https://example.org/a.mp4"}, "/v/T.m3u", "T", 2)
    check("online entry untitled", e2.server.untitled and e2.label == "a" and e2.path == "https://example.org/a.mp4")
    res:update("online:" .. W, 300, 600)
    local st = on:state_of(e1.server)
    check("online state from resume", st and st.pos == 300 and st.duration == 600)
    eq("online prepare resume", on:prepare(e1.server).pos, 300)
    on:set_watched(e1.server, true)
    check("online watched", res:is_watched("online:" .. W) and on:prepare(e1.server).pos == nil)
    eq("online describe", on:describe(e1.path), "Online · YouTube")
    local rt = Servers.new({on})
    local rb2, rid2, rkey2 = rt:parse_recent_key("online:" .. W)
    check("router online recent", rb2 == on and rid2 == "web" and rkey2 == W and rt:recent_available("online:" .. W))
    -- a downloaded copy plays from the list, and from the download folder
    -- as the same video (one progress record)
    local dfile = os.tmpname()
    local e5 = on:entry_for({url = W, key = W}, "/v/Talks.m3u", "Talks", 1)
    function fake_dl.find(_, it) return it.key == W and {status = "done", path = dfile} or nil end
    function fake_dl.find_path(_, p)
        return p == dfile and {status = "done", path = dfile, backend = "online", key = W, title = "Big Buck Bunny",
                               parent = "/v/Talks.m3u", show = "Talks"} or nil
    end
    on.downloads = fake_dl
    on:refresh_entries({e5})
    eq("online refresh: download finished", e5.path, dfile)
    local e3 = on:entry_for({url = W, key = W}, "/v/Talks.m3u", "Talks", 1)
    local di = on:item_for(dfile)
    check("online downloaded plays the file", e3.path == dfile and di and di.key == W and di.parent == "/v/Talks.m3u"
        and di.kind == "online" and on:item_for("ytdl://" .. W) == e3.server)
    eq("online downloaded: same record", ON.recent_key(di), "online:" .. W)
    eq("online describe downloaded", on:describe(dfile), "Online · downloaded copy")
    eq("online other local file", on:item_for("/v/Other.mkv"), nil)
    os.remove(dfile)
    eq("online downloaded gone", on:entry_for({url = W, key = W}, "/v/Talks.m3u", "Talks", 1).path, "ytdl://" .. W)
    on:refresh_entries({e5})
    eq("online refresh: copy deleted", e5.path, "ytdl://" .. W)
    -- a playlist link is a folder; another site's link becomes one when yt-dlp says so
    local pf = on:entry_for({url = "https://www.youtube.com/@BlenderOfficial", key = "https://www.youtube.com/@BlenderOfficial/videos",
                             folder = true}, "/v/T.m3u", "T", 1)
    check("online playlist folder", pf.is_dir and pf.list and pf.server.kind == "playlist"
        and pf.path == "https://www.youtube.com/@BlenderOfficial/videos" and pf.label == "YouTube channel @BlenderOfficial")
    local pv = on:entry_for({url = "https://example.org/show", key = "https://example.org/show"}, "/v/T.m3u", "T", 2)
    check("online page starts as a video", not pv.is_dir)
    on:became_folder("https://example.org/show", {pv})
    check("online page became a folder", pv.is_dir and pv.list and pv.server.kind == "playlist" and pv.path == "https://example.org/show")
    check("online folder remembered", on:entry_for({url = "https://example.org/show", key = "https://example.org/show"},
                                                     "/v/T.m3u", "T", 2).is_dir)
    -- learned titles reach the entries showing the link
    local e4 = on:entry_for({url = "https://youtu.be/" .. BBB, key = W}, "/v/T.m3u", "T", 1)
    on:learned(W, " Big Buck Bunny 60fps 4K ", "Blender", {e4})
    check("online learned", e4.label == "Big Buck Bunny 60fps 4K" and not e4.server.untitled
        and on:title_of(W) == "Big Buck Bunny 60fps 4K")
    -- the cookies file: a private copy per kind of run, never the original
    local dir = os.tmpname()
    os.remove(dir)
    util.mkdir_p(dir)
    local cfgc = config.defaults()
    local f = io.open(dir .. "/cookies.txt", "w")
    f:write("# Netscape HTTP Cookie File\n")
    f:close()
    local oc = ON.new(dir, {cfg = cfgc, config_dir = dir})
    local copy = oc:cookies("play")
    local copy2 = oc:cookies("titles")
    local copy3 = oc:cookies("titles")
    check("cookies copy", copy and copy:sub(1, #dir + 1) == dir .. "/"
        and copy:match("/online%-cookies%-play%-%x+%-1%.txt$") ~= nil
        and util.read_file(copy) == "# Netscape HTTP Cookie File\n")
    check("cookies: a copy per run", copy2 ~= copy3 and util.read_file(copy3) == "# Netscape HTTP Cookie File\n")
    check("cookies copy private", (mp.command_native({name = "subprocess", args = {"stat", "-c", "%a", copy},
        capture_stdout = true, playback_only = false}).stdout or ""):match("^600") ~= nil)
    -- copies left behind (a crash) go at the next start, the user's file stays
    ON.new(dir, {cfg = cfgc, config_dir = dir})
    check("cookies leftovers removed", not util.file_exists(copy) and not util.file_exists(copy3)
        and util.file_exists(dir .. "/cookies.txt"))
    cfgc.online.cookies_file = ""
    eq("cookies off", ON.new(dir, {cfg = cfgc, config_dir = dir}):cookies("play"), nil)
    cfgc.online.cookies_file = "missing.txt"
    eq("cookies missing", ON.new(dir, {cfg = cfgc, config_dir = dir}):cookies("play"), nil)
    -- the list a video was played from is kept while resume.json has the video
    local r2 = Resume.new(nil)
    local o2 = ON.new(dir, {resume = r2, cfg = cfgo})
    o2:prepare(o2:entry_for({url = W, key = W, title = "x"}, "/v/Talks.m3u", "Talks", 1).server)
    eq("lists: recorded when played", o2.data.lists[W], "/v/Talks.m3u")
    r2:update("online:" .. W, 10, 100)
    o2.data.lists["https://example.org/gone"] = "/v/Old.m3u"
    o2:save()
    local o3 = ON.new(dir, {resume = r2, cfg = cfgo})
    check("lists: only of videos still in resume.json", o3.data.lists[W] == "/v/Talks.m3u"
        and o3.data.lists["https://example.org/gone"] == nil)
    -- stores saved empty ("[]") keep what is added later (mpv reads "[]"
    -- back as an array, which it would write again as "[]")
    local fe = io.open(dir .. "/online.json", "w")
    fe:write('{"titles":[],"lists":[],"folders":[]}')
    fe:close()
    local fe2 = io.open(dir .. "/resume.json", "w")
    fe2:write('{"version":1,"entries":[]}')
    fe2:close()
    local re = Resume.new(dir)
    re:update("online:" .. W, 30, 100)
    re:flush()
    local oe = ON.new(dir, {resume = re, cfg = cfgo})
    oe:learned(W, "Big Buck Bunny")
    oe.data.folders["https://example.org/x"] = true
    oe:prepare(oe:entry_for({url = W, key = W, title = "x"}, "/v/Talks.m3u", "Talks", 1).server)
    local re2 = Resume.new(dir)
    local oe2 = ON.new(dir, {resume = re2, cfg = cfgo})
    check("stores saved empty keep new data", (re2:get("online:" .. W) or {}).pos == 30
        and oe2:title_of(W) == "Big Buck Bunny" and oe2.data.lists[W] == "/v/Talks.m3u"
        and oe2.data.folders["https://example.org/x"] == true)
    eq("plain table", type(util.plain_table(nil)), "table")
    -- links asked about: videos forgotten first when there are too many
    for i = 1, 3001 do o3.data.folders["https://example.org/f" .. i] = (i == 1) end
    o3:save()
    local nf = 0
    for _ in pairs(o3.data.folders) do nf = nf + 1 end
    check("folders pruned", nf == 1 and o3.data.folders["https://example.org/f1"] == true)
    -- titles: at most two yt-dlp runs at a time, none started once the list is left
    local ot = ON.new(nil, {resume = Resume.new(nil), cfg = cfgo})
    local runs, redraws = {}, 0
    function ot.ytdlp(_, args, _, cb) runs[#runs + 1] = {args = args, cb = cb} end
    ot.on_titles = function() redraws = redraws + 1 end
    local te = {}
    for i = 1, 100 do
        te[i] = ot:entry_for({url = "https://example.org/v" .. i, key = "https://example.org/v" .. i}, "/v/L.m3u", "L", i)
    end
    ot:fetch_titles(te)
    eq("titles: two runs at a time", #runs, 2)
    runs[1].cb({status = 0, stdout = "V\thttps://example.org/v1\tFirst\tChan\nP\thttps://example.org/v2\tA list\tNA\n"})
    check("titles: shown, and the next run", #runs == 3 and te[1].label == "First" and te[2].is_dir
        and te[2].label == "A list" and ot.data.folders["https://example.org/v1"] == false)
    ot:stop_titles()
    runs[2].cb({status = 0, stdout = ""})
    runs[3].cb({status = 0, stdout = ""})
    check("titles: stopped, the rows left not redrawn (XVII 2.1)", #runs == 3 and redraws == 0)
    -- (XVII 2.1, 2.4) the 0.5 s redraw timer: none for a list left; nothing
    -- learnt, nothing saved or redrawn
    do
        local add_timeout, timers = mp.add_timeout, {}
        mp.add_timeout = function(_, f)
            timers[#timers + 1] = f
            return {kill = function() end}
        end
        local o4 = ON.new(nil, {resume = Resume.new(nil), cfg = cfgo})
        local r4, d4, s4 = {}, 0, 0
        function o4.ytdlp(_, args, _, cb) r4[#r4 + 1] = cb end
        function o4.save() s4 = s4 + 1 end
        o4.on_titles = function() d4 = d4 + 1 end
        local e4 = {}
        for i = 1, 20 do
            e4[i] = o4:entry_for({url = "https://example.org/w" .. i, key = "https://example.org/w" .. i}, "/v/L.m3u", "L", i)
        end
        o4:fetch_titles(e4)
        r4[1]({status = 0, stdout = ""})
        r4[2]({status = 0, stdout = ""})
        check("titles: nothing learnt, nothing saved or redrawn", #timers == 0 and s4 == 0 and d4 == 0)
        o4:forget_listings()
        o4.no_title = {}
        o4:fetch_titles(e4)
        r4[3]({status = 0, stdout = "V\thttps://example.org/w1\tOne\tNA\n"})
        o4:stop_titles()
        for _, f in ipairs(timers) do f() end
        r4[4]({status = 0, stdout = ""})
        check("titles: learnt after leaving, saved, its timer draws nothing", #timers == 1 and s4 == 1 and d4 == 0)
        mp.add_timeout = add_timeout
    end
    runs = {}
    ot:fetch_titles(te)
    local function first_link(args)
        for i, a in ipairs(args) do if a == "--" then return args[i + 1] end end
    end
    check("titles: the rest when the list opens again", #runs == 2 and first_link(runs[1].args) == "https://example.org/v46")
    do
        -- playlists: what a flat listing shows (D91)
        local PL = "https://www.youtube.com/playlist?list=PLtest"
        local pl = ON.playlist_links({title = "Talks", channel = "Chan", entries = {
            {url = "https://www.youtube.com/watch?v=aaaaaaaaaaa", title = " One "},
            {url = "https://youtu.be/aaaaaaaaaaa", title = "Again"},
            {url = "https://www.youtube.com/watch?v=bbbbbbbbbbb", title = "  "},
            {url = "https://www.youtube.com/playlist?list=PLin", title = "Inner"},
            {_type = "playlist", url = "https://example.org/show", title = "Show"},
            {url = "ftp://example.org/x"}, "junk", {webpage_url = "https://example.org/v.mp4"}}}, PL)
        local l = pl.links
        check("playlist links", pl.name == "Talks" and pl.channel == "Chan" and #l == 5
            and l[1].key == "https://www.youtube.com/watch?v=aaaaaaaaaaa" and l[1].title == "One" and not l[1].folder
            and l[2].title == nil and l[3].folder and l[3].key == "https://www.youtube.com/playlist?list=PLin"
            and l[4].folder and l[5].url == "https://example.org/v.mp4")
        check("playlist links: no title, no entries", ON.playlist_links({}, PL).name == "YouTube playlist PLtest"
            and ON.playlist_links({}, PL).title == nil and #ON.playlist_links({entries = "x"}, PL).links == 0)
        local pb = ON.playlist_links({title = "   ", channel = 5, uploader = "Up"}, PL)
        check("playlist links: blank title (D92)", pb.title == nil and pb.name == "YouTube playlist PLtest"
            and pb.channel == "Up")
        eq("playlist links: title trimmed", ON.playlist_links({title = " Talks "}, PL).title, "Talks")
        -- a listing is kept for LISTING_KEEP seconds, by the wall clock
        local K = ON.LISTING_KEEP
        check("listing fresh", ON.listing_fresh({t = 100}, 100) and ON.listing_fresh({t = 100}, 100 + K - 1))
        check("listing old", not ON.listing_fresh({t = 100}, 100 + K) and not ON.listing_fresh({t = 100}, 99)
            and not ON.listing_fresh(nil, 100) and not ON.listing_fresh({}, 100))
        -- shown again without asking yt-dlp, with current progress
        local rk = Resume.new(nil)
        local ok = ON.new(nil, {resume = rk, cfg = cfgo})
        local now = 1000
        ok.clock = function() return now end
        local kruns = {}
        function ok.ytdlp(_, args, _, cb) kruns[#kruns + 1] = {args = args, cb = cb} end
        local got, gerr
        local function open(url)
            got, gerr = nil, nil
            ok:list({key = url, kind = "playlist"}, function(e, err) got, gerr = e, err end, true)
        end
        local answer = {status = 0, stdout = '{"title":"Talks","entries":['
            .. '{"url":"https://www.youtube.com/watch?v=aaaaaaaaaaa","title":"One"},'
            .. '{"url":"https://www.youtube.com/watch?v=bbbbbbbbbbb","title":"Two"}]}'}
        open(PL)
        check("listing: asked", #kruns == 1 and got == nil)
        kruns[1].cb(answer)
        check("listing: shown", got and #got == 2 and got[1].label == "One" and got[2].server.parent == PL
            and got[1].server.show == "Talks" and ok:title_of(PL) == "Talks"
            and ok:title_of("https://www.youtube.com/watch?v=bbbbbbbbbbb") == "Two")
        local first = got
        rk:update("online:" .. first[1].server.key, 30, 100)
        open(PL)
        check("listing: kept, not asked again", #kruns == 1 and got and #got == 2 and got[2].label == "Two"
            and got[1].path == first[1].path and got[2].pos == 2)
        check("listing: entries made again, progress current", got[1] ~= first[1] and got[1].state
            and got[1].state.pos == 30 and first[1].state == nil)
        now = now + K - 1
        open(PL)
        eq("listing: still kept", #kruns, 1)
        now = now + 1
        open(PL)
        check("listing: asked again when old", #kruns == 2 and got == nil)
        kruns[2].cb({status = 1, stderr = "ERROR: Unable to download API page"})
        check("listing: error", got == nil and gerr ~= nil)
        open(PL)
        eq("listing: an error isn't kept", #kruns, 3)
        kruns[3].cb(answer)
        ok:forget_listings()
        open(PL)
        eq("listing: Reload library asks again", #kruns, 4)
        kruns[4].cb(answer)
        -- at most 20 playlists: the oldest goes
        for i = 1, 20 do
            now = now + 1
            open(PL .. i)
            kruns[#kruns].cb(answer)
        end
        local n = #kruns
        open(PL .. "1")
        check("listing: the newest kept", #kruns == n and got and #got == 2)
        open(PL)
        check("listing: the oldest gone", #kruns == n + 1 and first_link(kruns[n + 1].args) == PL)
        -- a playlist without a title: shown with a label, none learned (D92)
        local PN = "https://www.youtube.com/playlist?list=PLnotitle"
        open(PN)
        kruns[#kruns].cb({status = 0, stdout = '{"entries":[{"url":"https://www.youtube.com/watch?v=ccccccccccc"}]}'})
        check("listing: no title", got and #got == 1 and got[1].server.show == "YouTube playlist PLnotitle"
            and ok:title_of(PN) == nil)
        -- a listing from "the future" (the clock set back) goes first, not a fresh one (D92)
        ok:forget_listings()
        now = 5000
        open(PL)
        kruns[#kruns].cb(answer)
        now = 2000
        for i = 1, 20 do
            now = now + 1
            open(PL .. i)
            kruns[#kruns].cb(answer)
        end
        n = #kruns
        open(PL .. "1")
        check("listing: future one dropped, fresh ones kept", #kruns == n and ok.listings[PL] == nil)
    end
    do
        -- new videos of playlists and channels (D99): times in YouTube's feeds
        local Browser = require "dvp.browser"
        eq("iso time", ON.iso_time("2026-12-02T22:16:05+00:00"), 1796249765)
        eq("iso time: Z", ON.iso_time("2026-12-02T22:16:05Z"), 1796249765)
        eq("iso time: offset", ON.iso_time("2026-12-02T19:16:05-03:00"), 1796249765)
        eq("iso time: half-hour offset", ON.iso_time("2024-03-01T00:00:00+05:30"), 1709231400)
        eq("iso time: 1970", ON.iso_time("1970-01-01T00:00:00+00:00"), 0)
        eq("iso time: leap day", ON.iso_time("2000-02-29T12:00:00+00:00"), 951825600)
        eq("iso time: 2100", ON.iso_time("2100-12-31T23:59:59+00:00"), 4133980799)
        eq("iso time: fraction", ON.iso_time("2026-12-02T22:16:05.250Z"), 1796249765)
        check("iso time: not one", ON.iso_time("2026-13-02T22:16:05Z") == nil and ON.iso_time("2026-12-02") == nil
            and ON.iso_time("2026-12-02T22:16:05") == nil and ON.iso_time(nil) == nil
            and ON.iso_time("2026-12-02T22:16:05+0x:00") == nil and ON.iso_time("2026-12-02T24:00:00Z") == nil)
        -- a feed's videos, in its order
        local function feed_xml(items)
            local parts = {'<?xml version="1.0"?><feed xmlns="http://www.w3.org/2005/Atom">'
                .. "<published>2020-01-01T00:00:00+00:00</published>"}
            for _, it in ipairs(items) do
                parts[#parts + 1] = "<entry><id>yt:video:" .. it[1] .. "</id><yt:videoId>" .. it[1]
                    .. "</yt:videoId><title>T</title><published>" .. it[2]
                    .. "</published><updated>2027-01-01T00:00:00+00:00</updated></entry>"
            end
            return table.concat(parts) .. "</feed>"
        end
        local A, B, C, D = "aaaaaaaaaaa", "bbbbbbbbbbb", "ccccccccccc", "ddddddddddd"
        local fp = ON.parse_feed(feed_xml({{A, "2026-12-02T22:16:05+00:00"}, {B, "soon"}, {"not an id", "2026-12-01T00:00:00Z"},
                                           {A, "2026-12-01T00:00:00Z"}}))
        check("feed parsed", fp and #fp == 2 and fp[1].id == A and fp[1].date == 1796249765 and fp[2].id == B
            and fp[2].date == nil)
        check("feed: not one", ON.parse_feed("<html>404</html>") == nil and ON.parse_feed(nil) == nil
            and #ON.parse_feed("<feed></feed>") == 0)
        local many = {}
        for i = 1, 60 do many[i] = {string.format("v%010d", i), "2026-12-01T00:00:00Z"} end
        eq("feed: at most 50 read", #ON.parse_feed(feed_xml(many)), 50)
        -- which feed a playlist or channel has
        eq("feed of a playlist", ON.feed_query("https://www.youtube.com/playlist?list=PLabc_-1"), "playlist_id=PLabc_-1")
        eq("feed of a playlist, other link", ON.feed_query("https://m.youtube.com/playlist?si=x&list=PLabc"),
           "playlist_id=PLabc")
        eq("feed of a channel by id", ON.feed_query("https://www.youtube.com/channel/UCabcdef"), "playlist_id=UULFabcdef")
        eq("feed of shorts", ON.feed_query("https://www.youtube.com/channel/UCabcdef/shorts"), "playlist_id=UUSHabcdef")
        eq("feed of streams", ON.feed_query("https://www.youtube.com/channel/UCabcdef/streams"), "playlist_id=UULVabcdef")
        eq("feed: a channel's playlists", ON.feed_query("https://www.youtube.com/channel/UCabcdef/playlists"), nil)
        eq("feed: a channel by name, id unknown", ON.feed_query("https://www.youtube.com/@Some"), nil)
        eq("feed: a channel by name, id known", ON.feed_query("https://www.youtube.com/@Some/videos", "UCxyz"),
           "playlist_id=UULFxyz")
        eq("feed: not a channel id", ON.feed_query("https://www.youtube.com/@Some", "PLxyz"), nil)
        check("feed: private lists and mixes", ON.feed_query("https://www.youtube.com/playlist?list=WL") == nil
            and ON.feed_query("https://www.youtube.com/playlist?list=LL") == nil
            and ON.feed_query("https://www.youtube.com/playlist?list=RDabc") == nil)
        check("feed: not YouTube, a video", ON.feed_query("https://example.org/playlist?list=PLx") == nil
            and ON.feed_query("https://www.youtube.com/watch?v=aaaaaaaaaaa&list=PLx") == nil)
        -- what a row says
        local now = 1796249765
        local c, more, newest = ON.feed_news(nil, now)
        check("news: no record", c == 0 and not more and newest == nil)
        local feed = {{id = "n1", date = now - 3600}, {id = "o1", date = now - 7200}, {id = "o2", date = now - 86400}}
        c, more, newest = ON.feed_news({feed = feed}, now)
        check("news: never opened, the date only", c == 0 and not more and newest == now - 3600)
        c, more, newest = ON.feed_news({feed = feed, seen = {"o1", "o2"}, newest = now - 7200}, now)
        check("news: one new", c == 1 and not more and newest == now - 3600)
        eq("news: all seen", ON.feed_news({feed = feed, seen = {"n1", "o1", "o2"}}, now), 0)
        c, more, newest = ON.feed_news({feed = {{id = "old", date = now - 900 * 86400}, {id = "o1", date = now - 7200}},
                                        seen = {"o1"}, newest = now - 7200}, now)
        check("news: an old video added to a playlist", c == 1 and newest == now - 7200)
        c, more, newest = ON.feed_news({feed = {{id = "o1", date = now - 900 * 86400}}, seen = {"o1"},
                                        newest = now - 86400}, now)
        check("news: a long playlist's first videos, the listing's date", c == 0 and newest == now - 86400)
        local full = {}
        for i = 1, ON.FEED_SIZE do full[i] = {id = "f" .. i, date = now - i * 60} end
        c, more = ON.feed_news({feed = full, seen = {"x"}}, now)
        check("news: a full feed, all new", c == ON.FEED_SIZE and more)
        c, more = ON.feed_news({feed = full, seen = {"f15"}}, now)
        check("news: a full feed, one seen", c == ON.FEED_SIZE - 1 and not more)
        c, more, newest = ON.feed_news({feed = {{id = "p", date = now + 86400}, {id = "o", date = now - 60}},
                                        seen = {"o"}, newest = now + 86400}, now)
        check("news: a premiere to come counts, its date doesn't", c == 1 and newest == now - 60)
        c, more, newest = ON.feed_news({feed = "junk", seen = "junk", newest = "x"}, now)
        check("news: junk record", c == 0 and not more and newest == nil)
        -- a channel linked by name waits for its id
        check("needs id: a channel by name", ON.needs_channel_id("https://www.youtube.com/@Some")
            and ON.needs_channel_id("https://www.youtube.com/c/Some/shorts")
            and ON.needs_channel_id("https://www.youtube.com/user/Some"))
        check("needs id: not", not ON.needs_channel_id("https://www.youtube.com/channel/UCabc")
            and not ON.needs_channel_id("https://www.youtube.com/@Some/playlists")
            and not ON.needs_channel_id("https://www.youtube.com/playlist?list=PLx")
            and not ON.needs_channel_id("https://example.org/@Some"))
        -- a list of playlists and channels: their feeds, four at a time
        local of = ON.new(nil, {resume = Resume.new(nil), cfg = cfgo})
        of.clock = function() return now end
        local runs, feeds, redraws = {}, {}, 0
        function of.ytdlp(_, args, _, cb) runs[#runs + 1] = {args = args, cb = cb} end
        function of.feed_request(_, query, cb) feeds[#feeds + 1] = {query = query, cb = cb} end
        of.on_titles = function() redraws = redraws + 1 end
        local CH = "https://www.youtube.com/channel/UCchan"
        local NAMED = "https://www.youtube.com/@Named/videos"
        local TAB = "https://www.youtube.com/channel/UCchan/playlists"
        local links = {CH, NAMED, TAB}
        for i = 1, 6 do links[#links + 1] = "https://www.youtube.com/playlist?list=PL" .. i end
        local fe = {}
        for i, u in ipairs(links) do fe[i] = of:entry_for({url = u, key = u, folder = true}, "/v/L.m3u", "L", i) end
        fe[#fe + 1] = of:entry_for({url = "https://www.youtube.com/watch?v=" .. A, key = "https://www.youtube.com/watch?v=" .. A},
                                   "/v/L.m3u", "L", #fe + 1)
        of:check_feeds(fe)
        check("feeds: four at a time", #feeds == 4 and feeds[1].query == "playlist_id=UULFchan"
            and feeds[2].query == "playlist_id=PL1")
        check("feeds: a channel by name, its id looked up", #runs == 1 and first_link(runs[1].args) == NAMED
            and runs[1].args[#runs[1].args] == NAMED)
        feeds[1].cb(200, feed_xml({{A, "2026-12-02T21:16:05+00:00"}, {B, "2026-12-01T22:16:05+00:00"}}))
        check("feeds: a channel never opened shows its newest date", fe[1].date == now - 3600 and fe[1].news == nil
            and #feeds == 5 and Browser.list_meta(fe[1].news, fe[1].more_news, fe[1].date, now) == "1 hour ago")
        feeds[2].cb(404, "<html>Not found</html>")
        check("feeds: none for a private playlist, the row as it was", fe[4].date == nil and #feeds == 6
            and of.data.feeds[links[4]] == nil)
        runs[1].cb({status = 0, stdout = "C\t" .. NAMED .. "\tUCnamed\tNamed - Videos\tNamed\n"})
        check("lookup: the id kept, the title learnt, its feed waits its turn",
            of.data.feeds[NAMED].channel == "UCnamed" and fe[2].label == "Named - Videos" and #feeds == 6)
        eq("lookup: its record in use, not the first pruned (XVII 2.3)", of.data.feeds[NAMED].t, now)
        feeds[3].cb(404, "")
        feeds[4].cb(404, "")
        check("lookup: then its feed", #feeds == 8 and feeds[7].query == "playlist_id=PL6"
            and feeds[8].query == "playlist_id=UULFnamed")
        of:stop_titles()
        for i = 5, 8 do feeds[i].cb(404, "") end
        check("feeds: none asked once the list is left, its rows not redrawn (XVII 2.1)", #feeds == 8
            and redraws == 0)
        of:check_feeds(fe)
        check("feeds: each at most once per 30 minutes, the id once", #feeds == 8 and #runs == 1)
        of:forget_listings()
        of:check_feeds(fe)
        check("feeds: Reload library asks again", #feeds == 12 and #runs == 1)
        of:stop_titles()
        for i = 9, 12 do feeds[i].cb(404, "") end
        -- failures (ISSUES.md XVII 2.2, D101): no answer or a server error
        -- asked again the next time the list is shown; no connection stops
        -- the rest; nothing learnt, nothing saved or redrawn
        local oe = ON.new(nil, {resume = Resume.new(nil), cfg = cfgo})
        oe.clock = function() return now end
        local efeeds, eredraws, esaves = {}, 0, 0
        function oe.feed_request(_, query, cb) efeeds[#efeeds + 1] = {query = query, cb = cb} end
        function oe.ytdlp() end
        function oe.save() esaves = esaves + 1 end
        oe.on_titles = function() eredraws = eredraws + 1 end
        local ee = {}
        for i = 1, 8 do
            local u = "https://www.youtube.com/playlist?list=PE" .. i
            ee[i] = oe:entry_for({url = u, key = u, folder = true, title = "E" .. i}, "/v/L.m3u", "L", i)
        end
        oe:check_feeds(ee)
        efeeds[1].cb(nil, http.CURL_ERRORS[28])
        efeeds[2].cb(503, "")
        efeeds[3].cb(429, "")
        check("failures: a timeout, a server error and too many requests go on", #efeeds == 7)
        efeeds[4].cb(nil, http.CURL_ERRORS[6])
        eq("failures: no connection, the rest waits", #efeeds, 7)
        for i = 5, 7 do efeeds[i].cb(404, "") end
        check("failures: nothing learnt, nothing saved or redrawn", esaves == 0 and eredraws == 0)
        oe:check_feeds(ee)
        local again = {}
        for i = 8, #efeeds do again[#again + 1] = efeeds[i].query end
        eq("failures: asked again the next time (not 429, 404)", table.concat(again, " "),
           "playlist_id=PE1 playlist_id=PE2 playlist_id=PE4 playlist_id=PE8")
        efeeds[8].cb(200, feed_xml({{A, "2026-12-02T21:16:05+00:00"}}))
        for i = 9, 11 do efeeds[i].cb(404, "") end
        check("failures: then a feed, saved and shown", esaves == 1 and eredraws == 1 and ee[1].date == now - 3600)
        oe:forget_listings()
        oe:check_feeds(ee)
        oe:stop_titles()
        efeeds[12].cb(200, feed_xml({{B, "2026-12-01T22:16:05+00:00"}}))
        for i = 13, 15 do efeeds[i].cb(404, "") end
        check("a feed after leaving: saved, not shown", #efeeds == 15 and esaves == 2 and eredraws == 1)
        do
            local add_timeout, timers = mp.add_timeout, {}
            mp.add_timeout = function(_, f)
                timers[#timers + 1] = f
                return {kill = function() end}
            end
            oe:forget_listings()
            oe:check_feeds(ee)
            efeeds[16].cb(200, feed_xml({{C, "2026-12-01T22:16:05+00:00"}}))
            oe:stop_titles()
            for _, f in ipairs(timers) do f() end
            check("feeds: the redraw timer of a list left draws nothing", #timers == 1 and eredraws == 1)
            for i = 17, 19 do efeeds[i].cb(404, "") end
            mp.add_timeout = add_timeout
        end
        -- a lookup without a connection: asked again the next time, the other
        -- batches wait
        local on = ON.new(nil, {resume = Resume.new(nil), cfg = cfgo})
        local nruns = {}
        function on.ytdlp(_, args, _, cb) nruns[#nruns + 1] = {args = args, cb = cb} end
        function on.feed_request() end
        local ne = {}
        for i = 1, 40 do
            local u = "https://www.youtube.com/@N" .. i .. "/videos"
            ne[i] = on:entry_for({url = u, key = u, folder = true, title = "N" .. i}, "/v/L.m3u", "L", i)
        end
        on:check_feeds(ne)
        nruns[1].cb({status = 1, stdout = "", stderr = "ERROR: [youtube:tab] N1: Unable to download webpage: "
            .. "<urlopen error [Errno -3] Temporary failure in name resolution>"})
        nruns[2].cb({status = 0, stdout = ""})
        eq("lookup offline: the other batches wait", #nruns, 2)
        on:check_feeds(ne)
        check("lookup offline: asked again the next time", #nruns == 4
            and first_link(nruns[3].args) == "https://www.youtube.com/@N1/videos"
            and first_link(nruns[4].args) == "https://www.youtube.com/@N31/videos" and #nruns[4].args == 18)
        on:stop_titles()
        -- an upcoming premiere or stream: no date to show or sort by (XVII 1.2)
        local SOON = "https://www.youtube.com/watch?v=" .. D
        check("upcoming: no date", of:entry_for({url = SOON, key = SOON, date = now + 86400}, "/v/L.m3u", "L", 1).date
            == nil and of:entry_for({url = SOON, key = SOON, date = now + 600}, "/v/L.m3u", "L", 1).date == now + 600)
        local cfg_off = config.from_text("[online]\ncheck_new_videos = no\n")
        local off = ON.new(nil, {resume = Resume.new(nil), cfg = cfg_off})
        local asked_off, runs_off = 0, {}
        function off.feed_request() asked_off = asked_off + 1 end
        function off.ytdlp(_, args) runs_off[#runs_off + 1] = args end
        off:check_feeds(fe)
        check("feeds: check_new_videos = no", asked_off == 0 and #runs_off == 0)
        -- lookups: batches of 15, two at a time, once per session, stopped on leaving
        local ol = ON.new(nil, {resume = Resume.new(nil), cfg = cfgo})
        local lruns = {}
        function ol.ytdlp(_, args, _, cb) lruns[#lruns + 1] = {args = args, cb = cb} end
        function ol.feed_request() end
        local GONE = "https://www.youtube.com/@Gone/videos"
        local ge = {ol:entry_for({url = GONE, key = GONE, folder = true, title = "Gone"}, "/v/L.m3u", "L", 1)}
        ol:check_feeds(ge)
        ol:check_feeds(ge)
        eq("lookup: asked once", #lruns, 1)
        lruns[1].cb({status = 1, stdout = "", stderr = "ERROR: This channel does not exist."})
        ol:check_feeds(ge)
        check("lookup: a failed one not asked again", #lruns == 1 and ol.data.feeds[GONE] == nil)
        ol:forget_listings()
        ol:check_feeds(ge)
        eq("lookup: Reload library asks again", #lruns, 2)
        local le = {}
        for i = 1, 40 do
            local u = "https://www.youtube.com/@C" .. i .. "/videos"
            le[i] = ol:entry_for({url = u, key = u, folder = true, title = "C" .. i}, "/v/L.m3u", "L", i)
        end
        lruns = {}
        ol:check_feeds(le)
        check("lookup: batches of 15, two at a time", #lruns == 2 and #lruns[1].args == 23
            and first_link(lruns[2].args) == "https://www.youtube.com/@C16/videos")
        lruns[1].cb({status = 0, stdout = "C\thttps://www.youtube.com/@C1/videos\tUCone\tC1 - Videos\tC1\n"
            .. "C\thttps://www.youtube.com/@C2/videos\tnot an id\tC2\tC2\n"})
        check("lookup: the next batch, ids kept, a titled list keeps its title", #lruns == 3
            and ol.data.feeds["https://www.youtube.com/@C1/videos"].channel == "UCone" and le[1].label == "C1"
            and ol.data.feeds["https://www.youtube.com/@C2/videos"] == nil)
        ol:stop_titles()
        lruns[2].cb({status = 0, stdout = ""})
        lruns[3].cb({status = 0, stdout = ""})
        eq("lookup: none started once the list is left", #lruns, 3)
        -- titles: a channel whose id is looked up gets its title there
        local ot2 = ON.new(nil, {resume = Resume.new(nil), cfg = cfgo})
        local truns = {}
        function ot2.ytdlp(_, args, _, cb) truns[#truns + 1] = args end
        local UNT = "https://www.youtube.com/@Untitled/videos"
        local PLU = "https://www.youtube.com/playlist?list=PLuntitled"
        local ue = {ot2:entry_for({url = UNT, key = UNT, folder = true}, "/v/L.m3u", "L", 1),
                    ot2:entry_for({url = PLU, key = PLU, folder = true}, "/v/L.m3u", "L", 2)}
        ot2:fetch_titles(ue)
        check("titles: a channel by name left to its id lookup", #truns == 1 and first_link(truns[1]) == PLU
            and truns[1][#truns[1]] == PLU)
        local ot3 = ON.new(nil, {resume = Resume.new(nil), cfg = cfg_off})
        local truns3 = {}
        function ot3.ytdlp(_, args) truns3[#truns3 + 1] = args end
        ot3:fetch_titles(ue)
        check("titles: without new videos checked, asked as before", #truns3 == 1 and first_link(truns3[1]) == UNT)
        -- opening a channel: its videos are seen, its kept listing goes when YouTube has a new one
        local function listing_json(ids, extra)
            local parts = {}
            for i, id in ipairs(ids) do
                parts[i] = string.format('{"url":"https://www.youtube.com/watch?v=%s","title":"V%d","timestamp":%d}',
                                         id, i, now - 86400 * i)
            end
            return '{"title":"Chan",' .. (extra or "") .. '"entries":[' .. table.concat(parts, ",") .. "]}"
        end
        local got
        of:list({key = CH, kind = "playlist"}, function(e) got = e end)
        runs[#runs].cb({status = 0, stdout = listing_json({A, B, C})})
        local rec = of.data.feeds[CH]
        check("opened: its videos seen, its newest date", got and #got == 3 and rec.seen and #rec.seen == 3
            and rec.seen[1] == A and rec.newest == now - 3600 and rec.opened == now)
        local ta = of.data.titles["https://www.youtube.com/watch?v=" .. A]
        check("opened: the feed's exact dates, not the listing's", ta.date == now - 3600 and ta.exact
            and got[1].date == now - 3600 and got[3].date == now - 3 * 86400)
        of:feed_arrived(CH, ON.parse_feed(feed_xml({{A, "2026-12-01T20:16:05+00:00"}, {B, "2026-11-30T22:16:05+00:00"}})))
        check("feed: exact dates of known videos", ta.exact and ta.date == now - 93600 and of.listings[CH] ~= nil)
        local fc = of:entry_for({url = CH, key = CH, folder = true}, "/v/L.m3u", "L", 1)
        check("opened: nothing new", fc.news == nil and fc.date == now - 3600)
        of:feed_arrived(CH, ON.parse_feed(feed_xml({{D, "2026-12-02T21:16:05+00:00"}, {A, "2026-12-01T22:16:05+00:00"}})))
        fc = of:entry_for({url = CH, key = CH, folder = true}, "/v/L.m3u", "L", 1)
        check("feed: a new video", fc.news == 1 and not fc.more_news and fc.date == now - 3600
            and Browser.list_meta(fc.news, fc.more_news, fc.date, now) == "1 new · 1 hour ago")
        check("feed: the kept listing without it goes", of.listings[CH] == nil)
        now = now + 60
        of:list({key = CH, kind = "playlist"}, function(e) got = e end)
        runs[#runs].cb({status = 0, stdout = listing_json({D, A, B, C})})
        fc = of:entry_for({url = CH, key = CH, folder = true}, "/v/L.m3u", "L", 1)
        check("opened again: no longer new", fc.news == nil and #rec.seen == 4 and fc.date == now - 3660)
        check("opened again: the newest from the feed", rec.newest == now - 3660 and got[1].date == now - 3660
            and got[2].date == now - 86460)
        -- a feed newer than a kept listing: its videos aren't seen yet
        rec.feed, rec.checked = {{id = "eeeeeeeeeee", date = now}}, now + 10
        now = now + 20
        of:list({key = CH, kind = "playlist"}, function(e) got = e end)
        local seen_e = false
        for _, id in ipairs(rec.seen) do seen_e = seen_e or id == "eeeeeeeeeee" end
        check("opened from the kept listing: a newer feed's video not seen", got and #got == 4 and not seen_e)
        rec.checked = now - 30
        of:list({key = CH, kind = "playlist"}, function(e) got = e end)
        seen_e = false
        for _, id in ipairs(rec.seen) do seen_e = seen_e or id == "eeeeeeeeeee" end
        check("opened from the kept listing: an older feed's videos seen", seen_e)
        -- quiet listings ("Recently played", folder marks) don't open a list
        local opened_at = rec.opened
        now = now + 60
        of:list({key = CH, kind = "playlist"}, function() end, true)
        eq("quiet: not opened", rec.opened, opened_at)
        -- a channel known by name, opened first: its listing gives its id, then its feed
        local LISTED = "https://www.youtube.com/@Listed/videos"
        of:list({key = LISTED, kind = "playlist"}, function(e) got = e end)
        runs[#runs].cb({status = 0, stdout = listing_json({A}, '"channel_id":"UClisted",')})
        check("named channel: its id from its listing, in use", of.data.feeds[LISTED].channel == "UClisted"
            and of.data.feeds[LISTED].t == now)
        local QUIET = "https://www.youtube.com/@Quiet/videos"
        of:list({key = QUIET, kind = "playlist"}, function() end, true)
        runs[#runs].cb({status = 0, stdout = listing_json({A}, '"channel_id":"UCquiet",')})
        check("named channel: its id from a quiet listing, in use (XVII 2.3)",
            of.data.feeds[QUIET].channel == "UCquiet" and of.data.feeds[QUIET].t == now)
        local n0, r0 = #feeds, #runs
        of:check_feeds({of:entry_for({url = LISTED, key = LISTED, folder = true}, "/v/L.m3u", "L", 1)})
        check("named channel: its feed, no lookup", #feeds == n0 + 1 and feeds[#feeds].query == "playlist_id=UULFlisted"
            and #runs == r0)
        feeds[#feeds].cb(nil, "Network error")
        of:list({key = TAB, kind = "playlist"}, function(e) got = e end)
        runs[#runs].cb({status = 0, stdout = listing_json({A}, '"channel_id":"UCchan",')})
        eq("a channel's playlists tab: no id kept", of.data.feeds[TAB].channel, nil)
        -- kept in online.json, the least recently used dropped first
        local fdir = os.tmpname()
        os.remove(fdir)
        util.mkdir_p(fdir)
        local os1 = ON.new(fdir, {resume = Resume.new(nil), cfg = cfgo})
        os1.clock = function() return now end
        os1:feed_arrived(CH, ON.parse_feed(feed_xml({{A, "2026-12-01T22:16:05+00:00"}})))
        os1.data.feeds[CH].seen = {B}
        for i = 1, 500 do os1.data.feeds["https://www.youtube.com/playlist?list=PLx" .. i] = {t = i} end
        os1:save()
        local os2 = ON.new(fdir, {resume = Resume.new(nil), cfg = cfgo})
        local nfeeds = 0
        for _ in pairs(os2.data.feeds) do nfeeds = nfeeds + 1 end
        local fr = os2.data.feeds[CH]
        check("feeds saved", fr and fr.feed[1].id == A and fr.seen[1] == B and fr.checked == now)
        check("feeds pruned: the oldest", nfeeds == 500 and os2.data.feeds["https://www.youtube.com/playlist?list=PLx1"] == nil
            and os2.data.feeds["https://www.youtube.com/playlist?list=PLx2"] ~= nil)
        for _, n in ipairs(util.readdir(fdir, "files") or {}) do os.remove(fdir .. "/" .. n) end
        os.remove(fdir)
    end
    for _, n in ipairs(util.readdir(dir, "files") or {}) do os.remove(dir .. "/" .. n) end
    os.remove(dir)
end)()

-- Folder marks (D94) and names of online videos (D95)
do
    local Browser = require "dvp.browser"
    local Plex = require "dvp.plex"
    local JF = require "dvp.jellyfin"
    local ON = require "dvp.online"
    local now = 1800000000
    eq("age: minutes", util.age_text(now - 300, now), "5 minutes ago")
    eq("age: one hour", util.age_text(now - 3600, now), "1 hour ago")
    eq("age: days", util.age_text(now - 3 * 86400, now), "3 days ago")
    eq("age: weeks", util.age_text(now - 15 * 86400, now), "2 weeks ago")
    eq("age: months", util.age_text(now - 61 * 86400, now), "2 months ago")
    eq("age: a year", util.age_text(now - 400 * 86400, now), "1 year ago")
    eq("age: just now", util.age_text(now - 10, now), "1 minute ago")
    eq("age: still to come", util.age_text(now + 86400, now), nil)
    eq("age: unknown", util.age_text(nil, now), nil)
    eq("row meta: date and length", Browser.row_meta(754, now - 15 * 86400, now), "2 weeks ago · 12:34")
    eq("row meta: length over an hour", Browser.row_meta(3725, nil, now), "1:02:05")
    eq("row meta: nothing known", Browser.row_meta(nil, nil, now), nil)
    eq("row meta: zero length", Browser.row_meta(0, nil, now), nil)
    eq("list meta: new and date (D99)", Browser.list_meta(3, false, now - 7200, now), "3 new · 2 hours ago")
    eq("list meta: a full feed, all new", Browser.list_meta(15, true, now - 3600, now), "15+ new · 1 hour ago")
    eq("list meta: the date only", Browser.list_meta(nil, nil, now - 2 * 86400, now), "2 days ago")
    eq("list meta: new, no date", Browser.list_meta(1, false, nil, now), "1 new")
    eq("list meta: nothing known", Browser.list_meta(nil, nil, nil, now), nil)
    eq("entry length: the item's own first", Browser.entry_seconds({server = {duration = 61000}}, {duration = 60}), 61)
    eq("entry length: progress record", Browser.entry_seconds({path = "/v/a.mkv"}, {duration = 60}), 60)
    eq("entry length: server item (ms)", Browser.entry_seconds({server = {duration = 90000}}, {}), 90)
    eq("entry length: none", Browser.entry_seconds({server = {}}, nil), nil)
    -- what the View menu calls a folder
    eq("noun: local folder", Browser.mark_noun({path = "/v/S1", is_dir = true}), "folder")
    eq("noun: show", Browser.mark_noun({server = {kind = "seasons"}}), "show")
    eq("noun: Jellyfin one-season show", Browser.mark_noun({server = {kind = "series_episodes"}}), "show")
    eq("noun: Plex one-season show", Browser.mark_noun({server = {kind = "episodes",
        key = "/library/metadata/5/allLeaves"}}), "show")
    eq("noun: season", Browser.mark_noun({server = {kind = "episodes", key = "/library/metadata/6/children"}}), "season")
    eq("noun: list", Browser.mark_noun({server = {kind = "playlist"}}), "list")
    eq("noun: DLNA folder", Browser.mark_noun({server = {kind = "container"}}), "folder")
    -- shows and seasons the servers mark as a whole
    check("plex: show and season markable", Plex.folder_markable({kind = "seasons", rating_key = "5"})
        and Plex.folder_markable({kind = "episodes", rating_key = "6"}))
    check("plex: library or no key not markable", not Plex.folder_markable({kind = "items", rating_key = "5"})
        and not Plex.folder_markable({kind = "seasons"}))
    local jid = string.rep("a", 32)
    check("jellyfin: series and season markable", JF.folder_markable({kind = "episodes", key = jid})
        and JF.folder_markable({kind = "series_episodes", key = jid}) and JF.folder_markable({kind = "seasons", key = jid}))
    check("jellyfin: library or bad id not markable", not JF.folder_markable({kind = "items", key = jid})
        and not JF.folder_markable({kind = "seasons", key = "x"}))
    local pe = Plex.entries_from({Metadata = {
        {type = "season", title = "Season 1", index = 1, key = "/library/metadata/7/children", ratingKey = "7"},
        {type = "show", title = "Odd", key = "/library/metadata/8/children", ratingKey = "8&x=1", childCount = 2}}},
        "https://srv", "m1", "seasons")
    check("plex: season keeps its rating key", pe[1].server.rating_key == "7" and Plex.folder_markable(pe[1].server))
    check("plex: odd rating key dropped", pe[2].server.rating_key == nil and not Plex.folder_markable(pe[2].server))
    -- the videos of a local folder, as find prints them
    local lcfg = config.from_text("")
    local out = "/v/S1/e01.mkv\0/v/S1/notes.txt\0/v/S1/.hidden/e02.mkv\0/v/S1/Sub/e03.MP4\0/v/S1/.e04.mkv\0"
        .. "/w/e05.mkv\0/v/S1/e01.mkv\0"
    eq("found videos", table.concat(library.parse_found_videos(out, "/v/S1", lcfg), "|"), "/v/S1/Sub/e03.MP4|/v/S1/e01.mkv")
    eq("found videos: hidden too", #library.parse_found_videos(out, "/v/S1/", config.from_text("[library]\nshow_hidden = yes\n")), 4)
    eq("found videos: nothing", #library.parse_found_videos("", "/v", lcfg), 0)
    local tmp = os.tmpname()
    os.remove(tmp)
    util.mkdir_p(tmp .. "/Season 1/Extras")
    local function touch(path) local f = io.open(path, "w") f:write("x") f:close() end
    touch(tmp .. "/Season 1/e01.mkv")
    touch(tmp .. "/Season 1/Extras/making of.mp4")
    touch(tmp .. "/Season 1/e01.srt")
    local res = require("mp.utils").subprocess({args = library.find_videos_args(tmp), cancellable = false})
    local found = library.parse_found_videos(res.stdout, tmp, lcfg)
    check("found videos with find", #found == 2 and found[1] == tmp .. "/Season 1/Extras/making of.mp4"
        and found[2] == tmp .. "/Season 1/e01.mkv")
    for _, f in ipairs({"/Season 1/e01.mkv", "/Season 1/Extras/making of.mp4", "/Season 1/e01.srt"}) do os.remove(tmp .. f) end
    os.remove(tmp .. "/Season 1/Extras")
    os.remove(tmp .. "/Season 1")
    os.remove(tmp)
    -- lengths, dates and channels of online videos
    eq("extinf length", ON.extinf_duration("123,Title"), 123)
    eq("extinf length unknown", ON.extinf_duration("-1,Title"), nil)
    eq("extinf length before attributes", ON.extinf_duration("95.5 tvg-name=\"x\",T"), 95.5)
    local links = ON.parse_m3u("#EXTINF:754,Talk\nhttps://example.org/a.mp4\nhttps://example.org/b.mp4\n")
    check("m3u lengths", links[1].duration == 754 and links[2].duration == nil)
    eq("date: timestamp", ON.info_date({timestamp = 1794441600}), 1794441600)
    eq("date: upload date", ON.info_date({upload_date = "20261102"}),
        os.time({year = 2026, month = 11, day = 2, hour = 12}))
    eq("date: none", ON.info_date({upload_date = "2026"}), nil)
    check("video info: date", ON.parse_info({title = "x", upload_date = "20261102"}).date ~= nil)
    local mix = ON.playlist_links({title = "Mix", entries = {
        {url = "https://www.youtube.com/watch?v=aaaaaaaaaaa", title = "One", channel = "A", duration = 754,
         timestamp = 1794441600},
        {url = "https://www.youtube.com/watch?v=bbbbbbbbbbb", title = "Two", uploader = " B ", duration = 0},
        {url = "https://www.youtube.com/playlist?list=PLin", title = "Inner", channel = "C"}}},
        "https://www.youtube.com/playlist?list=PLmix").links
    check("playlist: channel, length, date", mix[1].channel == "A" and mix[1].duration == 754
        and mix[1].date == 1794441600 and mix[2].channel == "B" and mix[2].duration == nil and mix[3].channel == nil)
    local function entry(title, channel, dir) return {is_dir = dir, server = {backend = "online", title = title, channel = channel}} end
    local mixed = ON.label_entries({entry("One", "A"), entry("Two", "B"), entry("Three"), entry("List", "C", true)})
    check("labels: channels in front when mixed", mixed[1].label == "[A] One" and mixed[2].label == "[B] Two"
        and mixed[3].label == "Three" and mixed[4].label == nil)
    local same = ON.label_entries({entry("One", "A"), entry("Two", "A"), entry("Three")})
    check("labels: one channel, none in front", same[1].label == "One" and same[2].label == "Two" and same[3].label == "Three")
    local o = ON.new(nil, {resume = Resume.new(nil), cfg = config.from_text("")})
    local C, D, E = "https://www.youtube.com/watch?v=ccccccccccc", "https://www.youtube.com/watch?v=ddddddddddd",
        "https://www.youtube.com/watch?v=eeeeeeeeeee"
    o.data.titles[C] = {title = "Cached", channel = "Z", duration = 60, date = 1700000000, t = 1}
    local ce = o:entry_for({url = C, key = C}, "/l.m3u", "l", 1)
    check("entry from the cache", ce.label == "Cached" and ce.server.channel == "Z" and ce.server.duration == 60000
        and ce.date == 1700000000)
    o:learned(C, "New title", nil)
    local c = o.data.titles[C]
    check("a new title keeps length, date and channel", c.title == "New title" and c.duration == 60
        and c.date == 1700000000 and c.channel == "Z")
    o:learned_meta(D, {title = "Played", duration = 30, date = 5, channel = "Y"})
    c = o.data.titles[D]
    check("a played video's length and date", c and c.title == "Played" and c.duration == 30 and c.date == 5
        and c.channel == "Y")
    o:learned_meta(E, {duration = 30})
    eq("nothing kept without a title", o.data.titles[E], nil)
end

-- Fifteenth audit (ISSUES.md Part XV, D96)
do
    local Browser = require "dvp.browser"
    local ON = require "dvp.online"
    local now = 1800000000
    -- never "12 months ago"
    eq("age: 360 days", util.age_text(now - 360 * 86400, now), "11 months ago")
    eq("age: 364 days", util.age_text(now - 364 * 86400, now), "11 months ago")
    eq("age: 365 days", util.age_text(now - 365 * 86400, now), "1 year ago")
    eq("age: 330 days", util.age_text(now - 330 * 86400, now), "11 months ago")
    -- upload dates that aren't dates
    eq("date: month 99", ON.info_date({upload_date = "20269999"}), nil)
    eq("date: month 13", ON.info_date({upload_date = "20261301"}), nil)
    eq("date: day 0", ON.info_date({upload_date = "20261100"}), nil)
    eq("date: year 0", ON.info_date({upload_date = "00000101"}), nil)
    eq("date: last day of the year", ON.info_date({upload_date = "20261231"}),
        os.time({year = 2026, month = 12, day = 31, hour = 12}))
    -- a playlist's listing merges with what is known
    local o = ON.new(nil, {resume = Resume.new(nil), cfg = config.from_text("")})
    local A = "https://www.youtube.com/watch?v=aaaaaaaaaaa"
    o:learned_meta(A, {title = "Played", duration = 634, date = 1700000000, channel = "Blender"})
    local c = o.data.titles[A]
    check("played: exact date, fresh", c.exact == true and c.t > 1000)
    c.t = 1000
    o:learned_meta(A, {duration = 634})
    check("played again: fresh", o.data.titles[A].t > 1000)
    o:listed({key = A, title = "Listed", date = 1700500000})
    c = o.data.titles[A]
    check("listing keeps channel, length and exact date", c.title == "Listed" and c.channel == "Blender"
        and c.duration == 634 and c.date == 1700000000 and c.exact == true)
    local B = "https://www.youtube.com/watch?v=bbbbbbbbbbb"
    o:listed({key = B, title = "Two", channel = "X", duration = 60, date = 1700500000})
    o:listed({key = B, title = "Two", date = 1700600000})
    c = o.data.titles[B]
    check("listing: newer approximate date, channel kept", c.date == 1700600000 and c.channel == "X"
        and c.duration == 60 and not c.exact)
    o:learned(A, "Renamed", nil)
    check("a new title keeps the exact date", o.data.titles[A].exact == true and o.data.titles[A].date == 1700000000)
    local ae = o:entry_for({url = A, key = A, title = "Listed", date = 1700500000}, "https://pl", "pl", 1)
    eq("entry: exact date over the listing's", ae.date, 1700000000)
    local be = o:entry_for({url = B, key = B, title = "Two", date = 1700700000}, "https://pl", "pl", 2)
    eq("entry: the listing's date over an approximate one", be.date, 1700700000)
    -- folder marks: each video once
    eq("unique keys", table.concat(Browser.unique_keys({"a", "b", "a", "c", "b"}), "|"), "a|b|c")
    -- find: hidden folders pruned there; only errors about the folder count
    local args = table.concat(library.find_videos_args("/v/S1", false), " ")
    check("find: hidden pruned", args:find("-name .* -prune -o -type f -print0", 1, true) ~= nil)
    check("find: hidden walked if shown", table.concat(library.find_videos_args("/v/S1", true), " "):find("prune", 1, true) == nil)
    local loop_es = "find: Se ha detectado un bucle en el sistema de ficheros; el siguiente directorio es parte del bucle: "
        .. "\226\128\152/v/S1/a/up\226\128\153.\n"
    eq("find: a loop inside is no error", library.find_videos_error({status = 1, stdout = "", stderr = loop_es,
        error_string = ""}, "/v/S1"), nil)
    eq("find: a folder inside it can't read is no error", library.find_videos_error({status = 1, stdout = "",
        stderr = "find: '/v/S1/private': Permission denied\n", error_string = ""}, "/v/S1"), nil)
    eq("find: the folder itself gone", library.find_videos_error({status = 1, stdout = "",
        stderr = "find: \226\128\152/v/S1\226\128\153: No existe el fichero o el directorio\n", error_string = ""}, "/v/S1"),
        "No existe el fichero o el directorio")
    eq("find: the folder itself, C quotes", library.find_videos_error({status = 1, stdout = "",
        stderr = "find: '/v/S1': Permission denied\n", error_string = ""}, "/v/S1"), "Permission denied")
    eq("find: a sibling folder isn't it", library.find_videos_error({status = 1, stdout = "",
        stderr = "find: '/v/S10': Permission denied\n", error_string = ""}, "/v/S1"), nil)
    eq("find: didn't start", library.find_videos_error({status = -1, stdout = "", stderr = "", error_string = "init"},
        "/v/S1"), "init")
    eq("find: no answer at all", library.find_videos_error(nil, "/v/S1"), "cannot read folder")
    eq("listing error: UTF-8 quotes", library.listing_error({status = 1, stdout = "",
        stderr = "find: \226\128\152/v/x\226\128\153: Permiso denegado\n"}), "Permiso denegado")
    eq("listing error: C quotes", library.listing_error({status = 1, stdout = "",
        stderr = "find: '/v/x': Permission denied\n"}), "Permission denied")
    -- the real find: a loop, a hidden folder
    local lcfg = config.from_text("")
    local tmp = os.tmpname()
    os.remove(tmp)
    util.mkdir_p(tmp .. "/a/.thumbs")
    local function touch(path) local f = io.open(path, "w") f:write("x") f:close() end
    touch(tmp .. "/a/.thumbs/t.mkv")
    local utils = require("mp.utils")
    utils.subprocess({args = {"ln", "-s", "..", tmp .. "/a/up"}, cancellable = false})
    local res = utils.subprocess({args = library.find_videos_args(tmp, false), cancellable = false, capture_stderr = true})
    check("find: only a loop and a hidden video: no videos, no error", res.status ~= 0
        and library.find_videos_error(res, tmp) == nil and #library.parse_found_videos(res.stdout, tmp, lcfg) == 0)
    touch(tmp .. "/a/e01.mkv")
    res = utils.subprocess({args = library.find_videos_args(tmp, false), cancellable = false, capture_stderr = true})
    local found = library.parse_found_videos(res.stdout, tmp, lcfg)
    check("find: a video next to the loop", library.find_videos_error(res, tmp) == nil and #found == 1
        and found[1] == tmp .. "/a/e01.mkv")
    eq("find: missing folder", library.find_videos_error(
        utils.subprocess({args = library.find_videos_args(tmp .. "/nope", false), cancellable = false,
            capture_stderr = true}), tmp .. "/nope") ~= nil,
        true)
    for _, f in ipairs({"/a/.thumbs/t.mkv", "/a/e01.mkv", "/a/up", "/a/.thumbs", "/a"}) do os.remove(tmp .. f) end
    os.remove(tmp)
    -- the episodes of a marked show or season, for "Recently played"
    local jid = string.rep("b", 32)
    local pr = Plex.episodes_ref({backend = "plex", machine = "m1", kind = "seasons", rating_key = "8",
                                  key = "/library/metadata/8/children"})
    check("plex: a show's episodes", pr.key == "/library/metadata/8/allLeaves" and pr.kind == "episodes"
        and pr.machine == "m1")
    local season = {backend = "plex", machine = "m1", kind = "episodes", rating_key = "9", key = "/library/metadata/9/children"}
    check("plex: a season's are its own listing", Plex.episodes_ref(season) == season)
    eq("plex: not markable, no listing", Plex.episodes_ref({kind = "items", rating_key = "5"}), nil)
    local jr = JF.episodes_ref({backend = "jellyfin", machine = jid, kind = "seasons", key = jid})
    check("jellyfin: a series' episodes", jr.kind == "series_episodes" and jr.key == jid and jr.machine == jid)
    local js = {backend = "jellyfin", machine = jid, kind = "episodes", key = jid, series = jid}
    check("jellyfin: a season's are its own listing", JF.episodes_ref(js) == js)
    eq("jellyfin: a library, none", JF.episodes_ref({kind = "items", key = jid}), nil)
end

-- Black bars looked for at several moments (D115)
do
    local cd, bs = require "dvp.cropdetect", require "dvp.barscan"
    local function dark(t, b, l, r) return {top = t, bottom = b, left = l, right = r} end
    local all = cd.common(cd.common(nil, dark(138, 138, 300, 260)), dark(140, 300, 0, 500))
    eq("moments: dark edges aren't bars", box(cd.crop(all, 1920, 1080)), "1920x800+0+140")
    eq("moments: a dark scene changes nothing",
       box(cd.crop(cd.common(all, dark(432, 432, 768, 768)), 1920, 1080)), "1920x800+0+140")
    eq("moments: a taller scene", cd.crop(cd.common(all, dark(0, 0, 0, 0)), 1920, 1080), nil)
    eq("moments: only dark scenes", cd.crop(dark(432, 432, 768, 768), 1920, 1080), nil)
    for _, m in ipairs(cd.MOMENTS) do check("moment inside", m > 0 and m < 1) end
    check("answer: enough", bs.enough({frames = cd.ENOUGH, dark = all, w = 1920, h = 1080}))
    check("answer: too few frames for bars", not bs.enough({frames = 1, dark = all, w = 1920, h = 1080}))
    check("answer: one frame without bars will do", bs.enough({frames = 1, dark = dark(0, 0, 0, 0), w = 1920, h = 1080}))
    check("answer: none", not bs.enough(nil) and not bs.enough({frames = 0}))

    local Player = require "dvp.player"
    local keep = {}
    for _, f in ipairs({"command_native", "command_native_async", "abort_async_command", "get_property",
                        "get_property_native", "get_property_number", "get_property_bool", "set_property"}) do keep[f] = mp[f] end
    local bright = false
    local crop, live, sent, reply, aborted, toast = "", false, nil, nil, 0, nil
    local W, H = 64, 40
    mp.command_native = function()   -- the frame shown: bars, and dark sides
        local black = string.rep("\0", W * 4)
        local row = string.rep("\0", 20 * 4) .. string.rep("\200", (W - 40) * 4) .. string.rep("\0", 20 * 4)
        if bright then return {w = W, h = H, stride = W * 4, data = string.rep("\200", W * 4 * H)} end
        return {w = W, h = H, stride = W * 4, data = black:rep(6) .. row:rep(H - 12) .. black:rep(6)}
    end
    mp.command_native_async = function(cmd, cb) sent, reply = cmd, cb; return {} end
    mp.abort_async_command = function() aborted = aborted + 1 end
    mp.get_property = function(name, def)
        if name == "video-crop" then return crop end
        if name == "stream-open-filename" then return "https://example.org/v?token=SECRET" end
        return def
    end
    mp.get_property_native = function(name) if name == "http-header-fields" then return {"X-Token: SECRET"} end end
    mp.get_property_number = function(name, def) return name == "duration" and (live and 0 or 100) or def end
    mp.get_property_bool = function(_, def) return def == nil or true end
    mp.set_property = function(name, v) if name:find("video-crop", 1, true) then crop = v end end
    local looks = {current = {}, available = function() return true end, cleanup_available = function() return true end,
                   set = function(self, k, v) self.current[k] = v end}
    local remembered
    local p = setmetatable({ctx = {looks = looks, app_dir = "/app", script_dir = "/app/s",
                                   toast = function(s) toast = s end,
                                   clear_toast = function(s) if toast == s then toast = nil end end},
                            apply_zoom = function() end, render = function() end, render_info = function() end,
                            remember_picture = function(_, m) remembered = m end}, {__index = Player})
    local utils = require "mp.utils"
    local real_json = utils.parse_json
    local function answer(t, b, l, r, frames)
        utils.parse_json = function() return {frames = frames or 14, dark = dark(t, b, l, r), w = W, h = H} end
        local cb = reply; reply = nil
        cb(true, {status = 0, stdout = "{}"})
        utils.parse_json = real_json
    end
    local function blurred()
        for _, item in ipairs(p:effects_items()) do if item.label == "Blurred bars" then item.adjust(1) end end
    end
    local function fresh() p.scan, p.bars_seen, p.crop_bars, crop, toast, sent, reply, remembered, aborted = nil, nil, false, "", nil, nil, nil, nil, 0 end

    fresh(); p:set_zoom("bars")
    check("scan: says so", toast and toast:find("Looking for black bars", 1, true) and p:zoom_mode() == "bars")
    check("scan: address and headers not in the arguments", not table.concat(sent.args, " "):find("SECRET", 1, true)
        and not table.concat(sent.args, " "):find("example", 1, true) and sent.stdin_data:find("SECRET", 1, true))
    check("scan: nothing remembered yet", remembered == nil)
    answer(6, 6, 0, 0)
    eq("scan: crop without the dark sides", crop, "64x24+0+8")
    check("scan: crop said and remembered", toast == "Cropped to 64x24" and remembered == "bars" and p.crop_bars == true)
    p:set_zoom("fit"); sent = nil; p:set_zoom("bars")
    check("scan: known the second time", sent == nil and crop == "64x24+0+8")

    fresh(); p:set_zoom("bars"); answer(0, 0, 0, 0, 1)
    check("scan: no bars", crop == "" and p.crop_bars == "none" and toast == "No black bars found")
    fresh(); p:set_zoom("bars"); local late = reply; p:set_zoom("fill")
    check("scan: another mode stops it", aborted == 1 and toast == nil and p.crop_bars == false)
    late(true, {status = 0, stdout = "{}"})
    check("scan: a late answer does nothing", crop == "" and toast == nil)
    fresh(); p:set_zoom("bars"); p:stop_scan()
    check("scan: stops with the video", aborted == 1 and toast == nil and p.scan == nil)
    fresh(); p:set_zoom("bars"); reply(false, nil); reply(false, nil)
    check("scan: failed, the frame shown decides", crop == "20x24+22+8" and p.crop_bars == true and p.bars_seen == nil)
    fresh(); live = true; p:set_zoom("bars")
    check("scan: live, the frame shown decides", sent == nil and crop == "20x24+22+8" and p.scan == nil)
    live = false

    -- Blurred bars crops them too (D117)
    local function off() looks.current.bars = "off"; fresh(); p.blur_crop = false end
    off(); blurred()
    check("blur: looks", looks.current.bars == "on" and sent and toast:find("Looking", 1, true) and crop == "")
    answer(6, 6, 0, 0)
    check("blur: crops and remembers", crop == "64x24+0+8" and p.crop_bars == true and remembered == "bars"
        and toast:find("own black bars", 1, true))
    blurred()
    check("blur: turned off, the crop goes", crop == "" and p.crop_bars == false and remembered == "fit")
    sent = nil; blurred()
    check("blur: known the second time", sent == nil and crop == "64x24+0+8")
    p:set_zoom("fit"); p:set_zoom("bars"); blurred()
    check("blur: a crop chosen by hand stays", looks.current.bars == "off" and crop == "64x24+0+8")
    off(); blurred(); answer(0, 0, 0, 0, 2)
    check("blur: no bars, no words", toast == nil and crop == "" and p.crop_bars == false and not remembered)
    off(); bright = true; blurred()
    check("blur: no dark edges, no search", looks.current.bars == "on" and sent == nil and toast == nil and crop == "")
    p:set_zoom("bars")
    check("crop: no dark edges, no search", sent == nil and toast == "No black bars found" and p.crop_bars == "none")
    bright = false
    check("possible: top and bottom", cd.possible(dark(20, 20, 0, 0), 1920, 1080))
    check("possible: one side only", not cd.possible(dark(400, 0, 0, 700), 1920, 1080))
    check("possible: a dark scene", cd.possible(dark(432, 432, 768, 768), 1920, 1080))
    off(); blurred(); blurred()
    check("blur: turned off again", aborted == 1 and toast == nil and p.scan == nil)
    off(); p.zoom_mode = function() return "fill" end; blurred()
    check("blur: only with Fit", sent == nil and crop == "")
    p.zoom_mode = nil; off(); blurred(); p.zoom_mode = function() return "fill" end; answer(6, 6, 0, 0)
    check("blur: Fill chosen meanwhile", crop == "" and p.crop_bars == false)
    p.zoom_mode = nil
    off(); blurred(); reply(false, nil)
    check("blur: failed at once, tried again", reply ~= nil and toast:find("Looking", 1, true) and p.scan ~= nil)
    answer(6, 6, 0, 0)
    check("blur: the second try counts", crop == "64x24+0+8")
    off(); blurred(); reply(false, nil); reply(false, nil)
    check("blur: says it couldn't look", toast and toast:find("Couldn't check", 1, true) and crop == "")
    fresh(); p:set_zoom("bars"); answer(6, 6, 0, 0, 2); answer(6, 6, 0, 0, 2)
    check("scan: a few pictures and the frame shown", crop == "64x24+0+8" and p.bars_seen == nil)
    looks.current.bars = "off"; fresh(); crop = "64x24+0+8"; blurred()
    check("blur: not when cropped", sent == nil and toast == nil)
    looks.current.bars = "off"; fresh(); blurred(); p:set_zoom("bars"); answer(6, 6, 0, 0)
    check("blur and crop share a scan", toast == "Cropped to 64x24" and crop == "64x24+0+8")
    for f, v in pairs(keep) do mp[f] = v end
end

-- Messages go beside a side menu (D114)
do
    local MenuM = require "dvp.menu"
    local mm = MenuM.new()
    mm.render = function() end
    eq("message: no menu", mm:free_center(1280, 600), 640)
    mm:open({title = "S", style = "side", items = {{label = "x"}}})
    local free = 1280 - MenuM.side_width(1280)
    eq("message: beside the menu", mm:free_center(1280, 600), free / 2)
    eq("message: too long for that", mm:free_center(1280, free), 640)
    mm:open({title = "C", style = "center", items = {{label = "x"}}})
    eq("message: center menu", mm:free_center(1280, 600), 640)
    local where = {}
    mm.render, mm.layer = nil, {set = function() end, clear = function() end}
    mm.on_change = function() where[#where + 1] = mm:free_center(1280, 600) end
    mm:close_top(); mm:close_top()
    check("message: follows the menus", where[1] == free / 2 and where[#where] == 640)
end

-- Going back to a menu shows it as it is now (D113)
do
    local mm, now = require("dvp.menu").new(), "old"
    mm.render = function() end
    mm:open({title = "Under", items = {{label = "x", value = now}, {label = "y"}}, selected = 2,
             rebuild = function() return {{label = "x", value = now}, {label = "y"}} end})
    mm:open({title = "Over", items = {{label = "z"}}})
    now = "new"
    mm:handle("back")
    check("menu under rebuilt on the way back", mm:top().title == "Under" and mm:top().items[1].value == "new")
    mm:handle("back")
    check("menu closed", not mm:is_open())
end

-- Motion (D108)
do
    local Motion = require "dvp.motion"
    local Looks = require "dvp.looks"
    local VM = require "dvp.videomemory"
    local film = 24000 / 1001
    eq("motion: film at 48 Hz", Motion.repeats(film, 48), 2)
    eq("motion: film at 72 Hz", Motion.repeats(film, 72), 3)
    eq("motion: film at an unmatched 90 Hz", Motion.repeats(film, 90), 2)
    eq("motion: film on a 60 Hz TV", Motion.repeats(film, 60), 2)
    eq("motion: film on a 120 Hz TV", Motion.repeats(film, 120), 2)
    eq("motion: 25 fps at 50 Hz", Motion.repeats(25, 50), 2)
    eq("motion: 30 fps at 60 Hz", Motion.repeats(30000 / 1001, 60), 2)
    eq("motion: 30 fps at 90 Hz", Motion.repeats(30, 90), 3)
    eq("motion: a measured 47.8 Hz", Motion.repeats(film, 47.808), 2)
    eq("motion: the screen not known yet", Motion.repeats(film, nil), 2)
    local n, why = Motion.repeats(60, 60)
    check("motion: 60 fps is smooth already", n == nil and why == "fps")
    n, why = Motion.repeats(50, 100)
    check("motion: so is 25i deinterlaced", n == nil and why == "fps")
    n, why = Motion.repeats(nil, 60)
    check("motion: unknown frame rate", n == nil and why == "fps")
    n, why = Motion.repeats(1, 60)
    check("motion: a slide show", n == nil and why == "fps")
    n, why = Motion.repeats(film, 48, 1.5)
    check("motion: no room at 1.5x on 48 Hz", n == nil and why == "speed")
    n, why = Motion.repeats(film, nil, 1.5)
    check("motion: nor when the rate isn't known", n == nil and why == "speed")
    eq("motion: 1.5x on 90 Hz", Motion.repeats(film, 90, 1.5), 2)
    eq("motion: slower is fine", Motion.repeats(film, 48, 0.5), 2)
    n, why = Motion.repeats(30, 40)
    check("motion: the screen is too slow", n == nil and why == "screen")
    eq("motion: graph for two", Motion.graph(25, 2),
       "settb=1/90000,split=2[a1][a2];[a1]setpts='PTS-if(isnan(PREV_INPTS),0.020000/TB,"
       .. "clip((PTS-PREV_INPTS)*0.500000,0,0.020000/TB))'[b1];[b1][a2]interleave=nb_inputs=2")
    eq("motion: graph for three", Motion.graph(25, 3), "settb=1/90000,split=3[a1][a2][a3];"
       .. "[a1]setpts='PTS-if(isnan(PREV_INPTS),0.026667/TB,clip((PTS-PREV_INPTS)*0.666667,0,0.026667/TB))'[b1];"
       .. "[a2]setpts='PTS-if(isnan(PREV_INPTS),0.013333/TB,clip((PTS-PREV_INPTS)*0.333333,0,0.013333/TB))'[b2];"
       .. "[b1][b2][a3]interleave=nb_inputs=3")
    check("motion: 4K fits", Motion.fits({w = 3840, h = 2160, ml = 0, mr = 0, mt = 0, mb = 0}))
    check("motion: 5K doesn't", not Motion.fits({w = 5120, h = 1440}))
    check("motion: a 4K picture on it does", Motion.fits({w = 5120, h = 1440, ml = 1280, mr = 1280}))
    check("motion: size not known yet", Motion.fits(nil))
    for _, c in ipairs(Motion.ORDER) do
        check("motion: " .. c .. " has a label", Motion.LABELS[c] ~= nil)
        check("motion: " .. c .. " has a strength", (Motion.STRENGTH[c] ~= nil) == (c ~= "off"))
        eq("motion: " .. c .. " is remembered", VM.normalize({motion = c}).motion, c)
    end
    eq("motion: junk isn't", VM.normalize({motion = "ultra"}), nil)
    -- In the option lists: the shader before grain and CRT, the filter
    -- after Clean-up's; gone without a trace when off.
    local base = {shaders = {"user.glsl"}, opts = {user = "1"}, vf = {{name = "user"}}, deband = "no", iterations = "1"}
    local m = {strength = "0.7", n = 2, graph = "g"}
    local on = Looks.option_values({look = "crt", grain = "light", cleanup = "light"}, base, 480, 800, nil, m)
    eq("motion: shader order", table.concat(on["glsl-shaders"], " "),
       "user.glsl ~~/shaders/dvp-motion.glsl ~~/shaders/dvp-grain.glsl ~~/shaders/dvp-crt.glsl")
    eq("motion: strength", on["glsl-shader-opts"].dvp_motion, "0.7")
    eq("motion: repeats", on["glsl-shader-opts"].dvp_motion_n, "2")
    eq("motion: SDR", on["glsl-shader-opts"].dvp_motion_hdr, "0")
    eq("motion: HDR", Looks.option_values({}, base, 480, 800, nil, m, true)["glsl-shader-opts"].dvp_motion_hdr, "1")
    eq("motion: filter last", on.vf[#on.vf].label, "dvp-motion")
    eq("motion: its graph", on.vf[#on.vf].params.graph, "g")
    local again = {shaders = on["glsl-shaders"], opts = on["glsl-shader-opts"], vf = on.vf, deband = "no", iterations = "1"}
    local off = Looks.option_values({}, again, 480, 800, nil, nil)
    eq("motion: off leaves the user's own shaders", table.concat(off["glsl-shaders"], " "), "user.glsl")
    eq("motion: off leaves the user's own filters", #off.vf, 1)
    eq("motion: off leaves no options", off["glsl-shader-opts"].dvp_motion, nil)
    local t = Motion.gpu_time({fresh = {{desc = "[1/2] dvp motion: search", avg = 1500000, peak = 2000000,
                                         samples = {9000000, 2000000, 1000000}},
                                        {desc = "scaling", avg = 500000, peak = 1000000, samples = {500000, 1000000}}}})
    check("motion: GPU time", t.total == 2 and t.motion == 1.5)
    -- (By picture, newest last: 1+1, 2+0.5, and 9 before the second pass
    -- ran. The passes' own peaks, 9 and 1, are of different pictures.)
    eq("motion: GPU peak is of one picture", t.peak, 9)
    eq("motion: GPU peak, not a sum of peaks", Motion.gpu_time({fresh = {
        {desc = "a", avg = 1, peak = 4000000, samples = {4000000, 1000000}},
        {desc = "b", avg = 1, peak = 3000000, samples = {1000000, 3000000}}}}).peak, 5)
    eq("motion: no GPU time known", Motion.gpu_time({fresh = {}}), nil)
end

-- Rendering quality (D110) -------------------------------------------------
do
    eq("quality: a Deck", display.resolve_quality("auto", "deck-oled", true), "balanced")
    eq("quality: a Deck without its battery read", display.resolve_quality("auto", "deck-lcd", false), "balanced")
    eq("quality: a laptop", display.resolve_quality("auto", "tv", true), "balanced")
    eq("quality: a desktop or TV box", display.resolve_quality("auto", "tv", false), "high")
    eq("quality: chosen, on a laptop", display.resolve_quality("high", "tv", true), "high")
    eq("quality: chosen, on a TV box", display.resolve_quality("battery", "tv", false), "battery")

    local dir = os.tmpname()
    os.remove(dir)
    local function supply(name, files)
        util.mkdir_p(dir .. "/" .. name)
        for k, v in pairs(files) do util.write_file_atomic(dir .. "/" .. name .. "/" .. k, v .. "\n") end
    end
    eq("battery: nothing listed", display.has_battery(dir .. "/none"), false)
    supply("AC", {type = "Mains", online = "1"})
    supply("hidpp_battery_0", {type = "Battery", scope = "Device", present = "1"})
    supply("ups", {type = "UPS"})
    eq("battery: a charger, a mouse's and a UPS", display.has_battery(dir), false)
    supply("BAT1", {type = "Battery", present = "0"})
    eq("battery: an empty slot", display.has_battery(dir), false)
    supply("BAT0", {type = "Battery", present = "1"})
    eq("battery: a laptop's", display.has_battery(dir), true)

    -- The app's own profiles, in this mpv: after any switch, the options
    -- are those of a start with the profile switched to.
    local conf = util.read_file(root .. "/../../mpv.conf")
    local profiles = dir .. "/profiles.conf"
    util.write_file_atomic(profiles, conf:sub(conf:find("\n%[dvp%-quality") + 1))
    mp.commandv("load-config-file", profiles)
    local names = display.profile_options(mp.get_property_native("profile-list"))
    local listed = " " .. table.concat(names, " ") .. " "
    check("quality: options, those of included profiles too", listed:find(" scale ", 1, true)
        and listed:find(" dscale ", 1, true) and listed:find(" dither ", 1, true)
        and listed:find(" hdr-compute-peak ", 1, true) and not listed:find("profile", 1, true))
    local function state()
        local t = {}
        for _, n in ipairs(names) do t[#t + 1] = n .. "=" .. tostring(mp.get_property(n)) end
        return table.concat(t, " ")
    end
    local before, fresh = {}, {}
    for _, n in ipairs(names) do before[n] = mp.get_property(n) end
    local function untouched() for n, v in pairs(before) do mp.set_property(n, v) end end
    local real = {"battery", "balanced", "high"}
    for _, q in ipairs(real) do
        untouched()
        mp.commandv("apply-profile", "dvp-quality-" .. q)
        fresh[q] = state()
    end
    check("quality: the profiles differ", fresh.battery ~= fresh.balanced and fresh.balanced ~= fresh.high)
    for _, a in ipairs(real) do
        for _, b in ipairs(real) do
            untouched()
            local d = display.new((config.from_text("[display]\ndevice = tv\nquality = " .. a .. "\n")))
            d:apply_profile()
            d:set_quality(b)
            eq("quality: " .. a .. " to " .. b, state(), fresh[b])
            d:set_quality(a)
            eq("quality: " .. a .. " to " .. b .. " and back", state(), fresh[a])
        end
    end
    untouched()

    -- HDR's own choice stays on top, over the new profile's value.
    local h = setmetatable({defaults = {}, applied = {}, enabled = true, gamma = "pq", mapping = "app", peak = 1000,
                            itm = 0, screen = true}, require "dvp.hdr")
    mp.set_property("hdr-compute-peak", "no")
    h:rebase()
    check("quality: HDR mapping App keeps peak detection", mp.get_property("hdr-compute-peak") == "yes"
        and h.defaults["hdr-compute-peak"] == "no")
    untouched()

    -- From Auto to the profile it stands for nothing changes: HDR's own
    -- value must not become the one it goes back to (XX 1.1).
    do
        local Player, HdrM = require "dvp.player", require "dvp.hdr"
        local dd = display.new((config.from_text("[display]\ndevice = deck-oled\n")))
        dd:apply_profile()
        local hh = setmetatable({defaults = {["hdr-compute-peak"] = mp.get_property("hdr-compute-peak")}, applied = {},
                                 enabled = true, gamma = "pq", mapping = "app", peak = 1000, itm = 0, screen = true}, HdrM)
        hh:apply()
        local watched = 0
        local pl = {ctx = {display = dd, hdr = hh, looks = {apply = function() end}}, drop_hint_shown = true,
                    watch_drops = function() watched = watched + 1 end, render_info = function() end}
        Player.set_rendering(pl, "balanced")
        check("quality: Auto to Balanced on a Deck changes nothing", hh.defaults["hdr-compute-peak"] == "no"
            and watched == 0 and pl.drop_hint_shown and dd.quality_choice == "balanced")
        Player.set_rendering(pl, "high")
        check("quality: High under HDR mapping App", hh.defaults["hdr-compute-peak"] == "auto"
            and mp.get_property("hdr-compute-peak") == "yes" and watched == 1 and not pl.drop_hint_shown)
        Player.set_rendering(pl, "auto")
        hh.mapping = "static"
        hh:apply()
        eq("quality: back to Display, the profile's own value", mp.get_property("hdr-compute-peak"), "no")
        for _, o in ipairs({"target-peak", "libplacebo-opts"}) do mp.set_property(o, o == "target-peak" and "auto" or "") end
        untouched()
    end

    -- Kept for the device; not when it is config.ini's own.
    local cfg = config.from_text("[display]\ndevice = tv\n")
    local d = display.new(cfg, dir)
    d.battery = true
    d.quality = display.resolve_quality("auto", "tv", true)
    eq("quality label: auto", d:quality_label(), "Auto (Balanced)")
    d:set_quality("high")
    eq("quality label: chosen", d:quality_label(), "High")
    eq("quality: kept", display.new(cfg, dir).quality_choice, "high")
    d:set_quality("bogus")
    eq("quality: nonsense ignored", d.quality_choice, "high")
    d:set_quality("auto")
    eq("quality: back to config.ini's", display.new((config.from_text("[display]\nquality = battery\n")), dir).quality_choice,
       "battery")
    util.write_file_atomic(dir .. "/device-settings.json", '{"quality": "best"}')
    eq("quality: a bad file", display.new(cfg, dir).quality_choice, "auto")
    eq("quality: no data folder", display.new(cfg).quality_choice, "auto")
    untouched()
end

-- Button hints: controller or keyboard (D118)
do
    local Controls, uim = require "dvp.controls", require "dvp.ui"
    eq("hints: desktop", Controls.mode("auto", "tv", false), "follow")
    eq("hints: game mode", Controls.mode("auto", "tv", true), "controller")
    eq("hints: Deck, desktop mode", Controls.mode("auto", "deck-oled", false), "controller")
    eq("hints: Deck LCD, desktop mode", Controls.mode("auto", "deck-lcd", false), "controller")
    eq("hints: set to keyboard", Controls.mode("keyboard", "deck-oled", true), "keyboard")
    eq("hints: set to controller", Controls.mode("controller", "tv", false), "controller")
    local deck = Controls.new("auto", "deck-oled", true)
    check("hints: a key on a Deck changes nothing", not deck:used("keyboard") and not deck.keyboard)
    local dir = os.tmpname(); os.remove(dir); util.mkdir_p(dir)
    local c = Controls.new("auto", "tv", false, dir)
    check("hints: controller at first", not c.keyboard and not c:used("controller") and not c:used(nil))
    check("hints: a key", c:used("keyboard") and c.keyboard and not c:used("keyboard"))
    check("hints: kept", Controls.new("auto", "tv", false, dir).keyboard)
    check("hints: kept, not for game mode", not Controls.new("auto", "tv", true, dir).keyboard)
    check("hints: back to the controller", c:used("controller") and not Controls.new("auto", "tv", false, dir).keyboard)
    util.write_file_atomic(dir .. "/controls.json", "[1")
    check("hints: a bad file", not Controls.new("auto", "tv", false, dir).keyboard)
    eq("hints: setting", config.from_text("[interface]\nbutton_hints = keyboard\n").interface.button_hints, "keyboard")
    local bar = {{"A", "Play"}, {"L1", "−60s"}, {"X", "Subtitles", "S"}}
    local pad = uim.hints_width(bar)
    uim.keyboard = true
    check("hints: key names take more room", uim.hints_width(bar) > pad)
    local function drawn(o) local a = uim.ass(); a:hints(bar, 1000, 50, o); return a:build() end
    local text = drawn()
    check("hints: key names", text:find("Enter", 1, true) and text:find("PgUp", 1, true) and not text:find("L1", 1, true))
    check("hints: a narrow window", drawn({max_w = 150}) ~= text and drawn({max_w = 5000}) == text)
    uim.keyboard = false
    text = drawn()
    check("hints: a controller's, whatever the width", text:find("L1", 1, true) and not text:find("Enter", 1, true)
        and drawn({max_w = 150}) == text)
    -- Turning it up ends a mute: a controller has no button for it
    local P = require "dvp.player"
    local gn, sn, sb, unmuted = mp.get_property_number, mp.set_property_number, mp.set_property_bool, 0
    mp.get_property_number = function() return 50 end
    mp.set_property_number = function() end
    mp.set_property_bool = function(k, v) if k == "mute" and v == false then unmuted = unmuted + 1 end end
    local p = setmetatable({cfg = {playback = {volume_max = 100}}, ctx = {toast = function() end},
                            show_overlay = function() end}, {__index = P})
    p:change_volume(-5); eq("mute: kept when turned down", unmuted, 0)
    p:change_volume(5); eq("mute: ends when turned up", unmuted, 1)
    mp.get_property_number, mp.set_property_number, mp.set_property_bool = gn, sn, sb
end

print(string.format("%d checks, %d failures", count, failures))
mp.commandv("quit", failures == 0 and "0" or "1")
