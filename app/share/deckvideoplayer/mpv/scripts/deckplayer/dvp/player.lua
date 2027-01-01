-- The playback screen: on-screen controls overlay, info panel and the
-- in-player menus (audio, subtitles, settings).
--
-- Timers only run while something is visible, so steady playback with the
-- overlay hidden costs no Lua work at all.

local msg = require "mp.msg"
local ui = require "dvp.ui"
local util = require "dvp.util"
local config = require "dvp.config"
local media = require "dvp.media"
local library = require "dvp.library"
local Menu = require "dvp.menu"
local cropdetect = require "dvp.cropdetect"
local barscan = require "dvp.barscan"
local VideoMemory = require "dvp.videomemory"
local Markers = require "dvp.markers"
local Looks = require "dvp.looks"
local Motion = require "dvp.motion"
local Display = require "dvp.display"

local M = {}
M.__index = M

-- ctx: cfg, menu, display, surround, night, subtitles, stop(), quit(), toast(text),
-- finished() (the current file counts as watched when it ends)
function M.new(ctx)
    local self = setmetatable({}, M)
    self.ctx = ctx
    self.cfg = ctx.cfg
    self.layer = ui.layer(10)
    self.marker_layer = ui.layer(15)
    self.info_layer = ui.layer(20)
    self.overlay_visible = false
    self.info_visible = false
    self.active = false
    -- Per-file data that doesn't change every frame, cached so the 0.5 s
    -- overlay redraw doesn't re-marshal track/chapter lists from mpv.
    self.title_text = ""
    self.video_track = nil
    self.chapters = {}
    mp.observe_property("chapter-list", "native", function(_, list) self.chapters = list or {} end)
    -- Picture mode is per file: remember the user's configured defaults
    -- (mpv.conf / user mpv.conf) and restore them when a new file starts.
    self.zoom_defaults = {
        panscan = mp.get_property_number("panscan", 0),
        keepaspect = mp.get_property_bool("keepaspect", true),
    }
    self.zoom_touched = false
    self.default_zoom = self:zoom_mode()
    -- Decoding choice of the Video menu (D62) is file-local too: every file
    -- starts with the configured hwdec (already set by main.lua).
    self.hwdec_config = mp.get_property("hwdec")
    mp.observe_property("hwdec-current", "string", function()
        -- The decoder switches a moment after the choice (also while
        -- paused, when no timer runs): update the row, the HW badge and
        -- the info panel's Decoder row.
        if self.video_menu and self.ctx.menu:shows(self.video_menu) then self.ctx.menu:refresh() end
        if not self.active then return end
        if self.overlay_visible then self:render() end
        if self.info_visible then self:render_info() end
    end)
    -- An audio track switch reconfigures the output and the filters (TV
    -- speakers, headphone surround) a moment later, also while paused when
    -- no timer runs: the info panel's Audio out row follows (ISSUES.md XI 1.2).
    local function audio_changed()
        if self.active and self.info_visible then self:render_info() end
    end
    mp.observe_property("af", "native", audio_changed)
    mp.observe_property("audio-out-params/channels", "string", audio_changed)
    -- The last speed other than normal, for R3 (D107), however it was set;
    -- and its badge, also while paused when no timer runs.
    mp.observe_property("speed", "number", function(_, speed)
        if not speed then return end
        if not M.normal_speed(speed) then self.last_speed = speed end
        if self.active and self.overlay_visible then self:render() end
    end)
    self.timer = mp.add_periodic_timer(0.5, function() self:tick() end)
    self.timer:kill()
    self.hide_timer = nil
    -- Intro / credits markers of the current file (D47): checked once a
    -- second while it plays, and right after every seek.
    self.markers = {}
    self.marker_timer = mp.add_periodic_timer(1, function() self:check_marker() end)
    self.marker_timer:kill()
    -- The output changes a frame after an HDR choice (also while paused,
    -- when no timer runs): redraw the badges and the info panel then.
    mp.observe_property("video-target-params/gamma", "string", function()
        if not self.active then return end
        if self.overlay_visible then self:render() end
        if self.info_visible then self:render_info() end
    end)
    -- Steady dropped frames with hardware decoding: suggest software
    -- decoding once per file (D62). Observed, not polled: the callback only
    -- runs when a frame is dropped.
    self.drops = {}
    mp.observe_property("frame-drop-count", "number", function(_, count)
        if count then self:on_frame_drops(count) end
    end)
    mp.register_event("playback-restart", function()
        self:update_marker_timer()   -- stopped by skip_marker()
        self:check_marker()
        self:watch_drops()   -- start and seeks drop a few frames by themselves
    end)
    return self
end

---------------------------------------------------------------------------
-- Lifecycle
---------------------------------------------------------------------------

function M:start()
    self.active = true
    -- Until the file is open (a server's answer, yt-dlp for an online
    -- video): "Opening…" in the middle.
    self.opening = true
    self.video_track = nil
    local name = util.basename(mp.get_property("path") or "")
    local item = self.ctx.servers:item_for(mp.get_property("path"))
    self.title_text = item and item.title or library.display_name(name, false, self.cfg.interface.clean_names)
    if self.zoom_touched then
        mp.set_property_number("panscan", self.zoom_defaults.panscan)
        mp.set_property_bool("keepaspect", self.zoom_defaults.keepaspect)
        self.zoom_touched = false
    end
    -- true, "looking", "none" (none found) or false; video-crop itself is
    -- file-local.
    self.crop_bars, self.blur_crop = false, false
    self:stop_scan()
    self.bars_seen = nil
    self.drop_hint_shown = false
    self:watch_drops()
    self:show_overlay()
end

-- Called by main.lua once the file's tracks are known.
-- A title learned once the video opened (an online video, D84).
function M:retitle(title)
    if not title or title == "" then return end
    self.title_text = title
    self:render()
end

function M:on_file_loaded()
    self.opening = false
    self.video_track = media.selected_track("video")
    self:render()
    self:update_marker_timer()
    self:check_marker()
end

function M:stop_screen()
    self.active = false
    self.overlay_visible = false
    self.info_visible = false
    self:stop_scan()
    if self.stats_visible then self:toggle_stats() end   -- not over the library
    self:set_markers({})
    self.layer:clear()
    self.info_layer:clear()
    self.timer:kill()
    if self.hide_timer then self.hide_timer:kill() end
end

-- The 0.5 s tick only runs while the overlay or info panel is visible and
-- the video plays: paused, nothing on screen changes by itself.
function M:update_timer()
    if self.active and (self.overlay_visible or self.info_visible) and not mp.get_property_native("pause") then
        self.timer:resume()
    else
        self.timer:kill()
    end
end

function M:tick()
    if self.overlay_visible then self:render() end
    if self.info_visible then self:render_info() end
end

function M:show_overlay(sticky_seconds)
    if not self.active then return end
    self.overlay_visible = true
    if self.hide_timer then self.hide_timer:kill() end
    local timeout = sticky_seconds or self.cfg.interface.overlay_timeout
    self.hide_timer = mp.add_timeout(timeout, function()
        -- Stay visible while paused (unpausing re-arms the timeout, see
        -- on_pause_change; nothing to redraw meanwhile) or while a menu is
        -- open over the video (checked again later).
        if mp.get_property_native("pause") then return end
        if self.ctx.menu:is_open() then
            self:show_overlay()
            return
        end
        self:hide_overlay()
    end)
    self:render()
    self:update_timer()
    if self.marker then self:render_marker() end   -- moves above the controls
end

function M:hide_overlay()
    self.overlay_visible = false
    if self.hide_timer then self.hide_timer:kill() end
    self.layer:clear()
    self:update_timer()
    if self.marker then self:render_marker() end
end

function M:on_pause_change(paused)
    if not self.active then return end
    self:update_marker_timer()
    if paused or self.overlay_visible then self:show_overlay() else self:update_timer() end
    if self.info_visible then self:render_info() end   -- e.g. Keep awake stops/starts
end

---------------------------------------------------------------------------
-- Intro / credits markers (D47)
---------------------------------------------------------------------------

-- list: markers of the file being loaded (dvp/markers.lua), or {}.
function M:set_markers(list)
    self.markers = list or {}
    self.marker = nil
    self.dismissed_marker = nil
    self.auto_skipped = {}
    self.marker_layer:clear()
    self:update_marker_timer()
end

-- The 1 s check runs only while a file with markers plays.
function M:update_marker_timer()
    if self.active and #self.markers > 0 and not mp.get_property_native("pause") then
        self.marker_timer:resume()
    else
        self.marker_timer:kill()
    end
end

function M:marker_wanted(mk)
    local pb = self.cfg.playback
    if not mk then return nil end
    if mk.kind == "intro" and pb.skip_intro == "off" then return nil end
    if mk.kind == "credits" and pb.skip_credits == "off" then return nil end
    return mk
end

-- Returns true if it skipped an intro by itself (skip_intro = auto).
function M:check_marker()
    if not self.active or #self.markers == 0 then return false end
    local mk = self:marker_wanted(Markers.at(self.markers, mp.get_property_number("time-pos")))
    if mk == self.marker then return false end
    self.marker = mk
    if not mk then self.dismissed_marker = nil end   -- the prompt shows again next time
    if mk and mk.kind == "intro" and self.cfg.playback.skip_intro == "auto" and not self.auto_skipped[mk] then
        self.auto_skipped[mk] = true   -- once: seeking back into it shows the prompt
        self:skip_marker()
        return true
    end
    self:render_marker()
    return false
end

function M:marker_action()
    local count = mp.get_property_number("playlist-count", 1)
    local has_next = mp.get_property_number("playlist-pos", 0) + 1 < count
    local item = self.ctx.servers:item_for(mp.get_property("path"))
    return Markers.action(self.marker, has_next, item and item.kind == "episode")
end

function M:skip_marker()
    if not self.marker then return end
    local a = self:marker_action()
    self.marker = nil
    self.marker_layer:clear()
    -- No checks until the seek lands (playback-restart restarts the timer),
    -- so the prompt can't come back from a stale position.
    self.marker_timer:kill()
    if a.next then
        -- Skipping the closing credits finishes this episode (watched).
        self.ctx.finished()
        self:set_markers({})
        mp.commandv("playlist-next")
    else
        mp.commandv("seek", tostring(a.target), "absolute+exact")
    end
    self.ctx.toast(a.done)
end

-- "R2 Skip intro" at the bottom right, above the controls when they show.
function M:render_marker()
    if not (self.active and self.marker) or self.marker == self.dismissed_marker then
        self.marker_layer:clear()
        return
    end
    local t = ui.theme
    local W, H = ui.size()
    local hints = {{"R2", self:marker_action().label}}
    local o = {size = 30}
    local w = ui.hints_width(hints, o)
    local pad, h = 22, 58
    local right = W - 44
    local cy = self.overlay_visible and H - 170 or H - 80
    local a = ui.ass()
    a:rect(right - w - 2 * pad, cy - h / 2, w + 2 * pad, h, {radius = h / 2, color = t.panel, opacity = 0.92})
    a:hints(hints, right - pad, cy, o)
    self.marker_layer:set(a:build())
end

---------------------------------------------------------------------------
-- Actions
---------------------------------------------------------------------------

function M:seek(seconds, exact)
    mp.commandv("seek", tostring(seconds), exact and "relative+exact" or "relative+keyframes")
    self:show_overlay()
end

function M:chapter(dir)
    local chapters = mp.get_property_number("chapters", 0)
    if chapters > 0 then
        local cur = mp.get_property_number("chapter", -1)
        if dir < 0 then
            -- Like most players: jump to the start of the current chapter
            -- first, unless we are already near it.
            local list = self.chapters
            local pos = mp.get_property_number("time-pos", 0)
            local ch = list[cur + 1]
            if ch and pos - ch.time > 3 then
                mp.commandv("seek", tostring(ch.time), "absolute")
                self:show_overlay()
                return
            end
        end
        mp.commandv("add", "chapter", tostring(dir))
        self.ctx.toast(dir > 0 and "Next chapter" or "Previous chapter")
    else
        self:seek(dir * 300)
    end
    self:show_overlay()
end

function M:change_volume(delta)
    local max = self.cfg.playback.volume_max
    local v = util.clamp(mp.get_property_number("volume", 100) + delta, 0, max)
    mp.set_property_number("volume", v)
    -- (Muted with a keyboard: a controller has no button for it.)
    if delta > 0 then mp.set_property_bool("mute", false) end
    self.ctx.toast(string.format("Volume %d%%", v))
end

-- Playback speed (D107): the right stick and R3, and the menu's Speed row.
-- mpv keeps it for the next videos; the badge says so.
local SPEED_MIN, SPEED_MAX = 0.3, 3

function M.normal_speed(speed)
    return math.abs(speed - 1) < 0.005
end

function M.speed_label(speed)
    return string.format("%.3g×", speed)
end

-- The next tenth up or down (1.25, from a user's mpv.conf: 1.3 or 1.2).
function M.speed_step(speed, dir)
    local tenths = dir > 0 and math.floor(speed * 10 + 0.01) + 1 or math.ceil(speed * 10 - 0.01) - 1
    return util.clamp(tenths / 10, SPEED_MIN, SPEED_MAX)
end

-- What R3 goes to: normal speed, or from it the last one set. nil: none yet.
function M.speed_toggle(speed, last)
    if not M.normal_speed(speed) then return 1 end
    return last
end

function M:set_speed(speed)
    mp.set_property_number("speed", speed)
    self.ctx.toast("Speed " .. M.speed_label(speed))
end

-- mpv's own statistics overlay (stats.lua); tracked so B can close it.
function M:toggle_stats()
    self.stats_visible = not self.stats_visible
    mp.commandv("script-binding", "stats/display-stats-toggle")
end

function M:toggle_info()
    self.info_visible = not self.info_visible
    if self.info_visible then self:render_info() else self.info_layer:clear() end
    self:update_timer()
end

function M:handle(action)
    local pb = self.cfg.playback
    if action == "confirm" or action == "playpause" then
        mp.commandv("cycle", "pause")
        self:show_overlay()
    elseif action == "back" then
        -- B dismisses what is on screen first; with nothing shown, it stops.
        if self.ctx.dismiss_toast() then
            return
        elseif self.overlay_visible then
            self:hide_overlay()
        elseif self.info_visible then
            self:toggle_info()
        elseif self.stats_visible then
            self:toggle_stats()
        elseif self.marker and self.marker ~= self.dismissed_marker then
            -- Hides the "Skip intro" prompt; R2 still skips while inside.
            self.dismissed_marker = self.marker
            self:render_marker()
        else
            self.ctx.stop()
        end
    elseif action == "stop" then
        self.ctx.stop()
    elseif action == "left" then
        self:seek(-pb.seek_short, true)
    elseif action == "right" then
        self:seek(pb.seek_short, true)
    elseif action == "lb" then
        self:seek(-pb.seek_long)
    elseif action == "rb" then
        self:seek(pb.seek_long)
    elseif action == "lt" then
        self:chapter(-1)
    elseif action == "rt" then
        -- Inside an intro or credits marker R2 skips it, else next chapter.
        -- Checked now: the 1 s timer may not have seen the marker yet.
        if self:check_marker() then return end
        if self.marker then self:skip_marker() else self:chapter(1) end
    elseif action == "up" or action == "volume_up" then
        self:change_volume(5)
    elseif action == "mute" then
        local mute = not mp.get_property_bool("mute", false)
        mp.set_property_bool("mute", mute)
        self.ctx.toast(mute and "Muted" or "Sound on")
        self:render()   -- the badge
    elseif action == "down" or action == "volume_down" then
        self:change_volume(-5)
    elseif action == "speed_up" or action == "speed_down" then
        local speed = mp.get_property_number("speed", 1)
        self:set_speed(M.speed_step(speed, action == "speed_up" and 1 or -1))
    elseif action == "speed_toggle" then
        local speed = M.speed_toggle(mp.get_property_number("speed", 1), self.last_speed)
        if speed then self:set_speed(speed) end
    elseif action == "x" then
        self:open_subtitle_menu()
    elseif action == "y" then
        self:open_audio_menu()
    elseif action == "menu" then
        self:open_main_menu()
    elseif action == "view" then
        self:toggle_info()
    end
end

---------------------------------------------------------------------------
-- Menus
---------------------------------------------------------------------------

function M:audio_items()
    local items = {}
    for _, t in ipairs(media.tracks("audio")) do
        items[#items + 1] = {
            label = media.track_label(t), value = media.track_detail(t), checked = t.selected,
            action = function()
                mp.set_property_number("aid", t.id)
                self.ctx.toast("Audio: " .. media.track_label(t))
            end,
        }
    end
    if #items == 0 then items[1] = {label = "No audio tracks", disabled = true} end
    local surround, night, tvmix = self.ctx.surround, self.ctx.night, self.ctx.tvmix
    if surround.available or night.available or tvmix.available then
        items[#items + 1] = {separator = true}
    end
    if night.available then
        items[#items + 1] = {
            label = "Night mode",
            value = function() return night.enabled and "On" or "Off" end,
            adjust = function()
                self.ctx.toast(night:toggle() and "Night mode on: quieter loud scenes, clearer dialogue"
                               or "Night mode off")
            end,
        }
    end
    if tvmix.available then
        items[#items + 1] = {
            label = "TV speakers",
            value = function() return tvmix.enabled and "On" or "Off" end,
            adjust = function() self:toggle_tvmix() end,
        }
    end
    if surround.available then
        items[#items + 1] = {
            label = "Headphone surround",
            value = function() return surround.enabled and "On" or "Off" end,
            adjust = function() self:toggle_surround() end,
        }
    end
    return items
end

-- Headphone surround and the TV speaker mix are exclusive (D75): switching
-- one on switches the other off first, so their filters never stack.
function M:toggle_surround()
    local surround, tvmix = self.ctx.surround, self.ctx.tvmix
    local was_tv = false
    if not surround.enabled and tvmix.enabled then
        tvmix:set(false)
        was_tv = true
    end
    if not surround:toggle() then
        self.ctx.toast("Headphone surround off")
    elseif surround.active then
        self.ctx.toast(was_tv and "Headphone surround on, TV speakers off" or "Headphone surround on")
    else
        -- Stereo source: nothing to virtualise, the filter waits for 5.1/7.1.
        self.ctx.toast("Headphone surround on (for 5.1 and 7.1 audio)")
    end
end

function M:toggle_tvmix()
    local surround, tvmix = self.ctx.surround, self.ctx.tvmix
    local was_hp = false
    if not tvmix.enabled and surround.enabled then
        surround:set(false)
        was_hp = true
    end
    if not tvmix:toggle() then
        self.ctx.toast("TV speakers off")
    elseif tvmix.active then
        self.ctx.toast(was_hp and "TV speakers on, headphone surround off"
                       or "TV speakers on: clearer dialogue")
    else
        -- Stereo, or no centre channel: nothing to remix until a 5.1/7.1 track.
        self.ctx.toast("TV speakers on (for 5.1 and 7.1 audio)")
    end
end

function M:subtitle_items()
    local sid = mp.get_property("sid")
    local items = {{
        label = "Off", checked = sid == "no" or sid == nil,
        action = function()
            mp.set_property("sid", "no")
            self.ctx.submemory:remember_track()
            self.ctx.toast("Subtitles off")
        end,
    }}
    for _, t in ipairs(media.tracks("sub")) do
        items[#items + 1] = {
            label = media.track_label(t), value = media.track_detail(t), checked = t.selected,
            action = function()
                mp.set_property_number("sid", t.id)
                mp.set_property_bool("sub-visibility", true)
                self.ctx.submemory:remember_track()
                self.ctx.toast("Subtitles: " .. media.track_label(t))
            end,
        }
    end
    local path = mp.get_property("path")
    if self.ctx.subtitles:available(path) then
        items[#items + 1] = {separator = true}
        items[#items + 1] = {label = "Download subtitles…", action = function() self.ctx.subtitles:open(path) end}
    end
    return items
end

local function selected_index(items)
    for i, it in ipairs(items) do
        if it.checked then return i end
    end
    return 1
end

function M:open_audio_menu()
    local items = self:audio_items()
    self.ctx.menu:open({title = "Audio", style = "side", items = items,
                        rebuild = function() return self:audio_items() end,
                        selected = selected_index(items), close_action = "y"})
    self:show_overlay()
end

function M:open_subtitle_menu()
    local items = self:subtitle_items()
    self.ctx.menu:open({title = "Subtitles", style = "side", items = items,
                        selected = selected_index(items), close_action = "x",
                        rebuild = function() return self:subtitle_items() end})
    self:show_overlay()
end

local ZOOM_MODES = {"fit", "bars", "fill", "stretch"}
local ZOOM_LABELS = {fit = "Fit", bars = "Crop black bars", fill = "Fill (crop)", stretch = "Stretch",
                     custom = "Custom"}

-- Current picture mode, read from mpv so it is always truthful (a user
-- mpv.conf may set its own panscan).
function M:zoom_mode()
    if self.crop_bars then return "bars" end
    if not mp.get_property_bool("keepaspect", true) then return "stretch" end
    local panscan = mp.get_property_number("panscan", 0)
    if panscan >= 0.99 then return "fill" end
    if panscan <= 0.01 then return "fit" end
    return "custom"
end

function M:apply_zoom(mode)
    mp.set_property_number("panscan", mode == "fill" and 1.0 or 0.0)
    mp.set_property_bool("keepaspect", mode ~= "stretch")
    self.zoom_touched = true
end

-- The video's size as demuxed, known before decoding starts: the selected
-- track, or before selection the first that isn't cover art.
local function video_size()
    local first
    for _, t in ipairs(media.tracks("video")) do
        if t.selected then return t["demux-w"], t["demux-h"] end
        if not first and not t.image and not t.albumart then first = t end
    end
    if first then return first["demux-w"], first["demux-h"] end
    return nil, nil
end

-- A new file (on_load, after start()): its remembered Picture mode (D73).
-- Crop black bars waits for restore_crop(), when the video's size is known.
function M:restore_picture(saved)
    local picture = saved and saved.picture
    self.saved_crop = type(picture) == "table" and picture or nil
    if type(picture) == "string" then self:apply_zoom(picture) end
end

-- on_preloaded: applies a remembered crop to a video of the same size.
-- Otherwise the picture stays as it is (Fit).
function M:restore_crop()
    if not self.saved_crop then return end
    local crop = VideoMemory.crop_for(self.saved_crop, video_size())
    self.saved_crop = nil
    if crop then
        self:apply_zoom("fit")
        self.crop_bars = true
        mp.set_property("file-local-options/video-crop", crop)
    end
end

-- Remembers the mode just chosen: a crop as its rectangle; "no bars found"
-- shows as Fit, so it is remembered as nothing.
function M:remember_picture(mode)
    local value = mode ~= self.default_zoom and mode or nil
    if mode == "bars" then
        value = nil
        if self.crop_bars == true then
            local w, h = video_size()
            if w and h then value = {crop = mp.get_property("video-crop"), w = w, h = h} end
        end
    end
    self.ctx.videomemory:set("picture", value)
end

function M:set_zoom(mode)
    self.blur_crop = false   -- chosen by hand from here on
    self:apply_zoom(mode)
    if mode == "bars" then
        self:crop_black_bars()
        return   -- remembered once found
    end
    if self.crop_bars then
        self.crop_bars = false
        self:stop_scan("crop")
        mp.set_property("file-local-options/video-crop", "")
    end
    self:remember_picture(mode)
end

-- Black bars encoded into the video (e.g. a 4:3 show stored as 16:9) are
-- part of the picture for Fit/Fill: find them and crop them away, then fit
-- what is left. Runs once, when chosen (D42), looking at several moments
-- of the video (D115). crop_bars is "looking" meanwhile. After "no bars
-- found" the picture is Fit but the row stays on this mode, so the next
-- press moves on to Fill (or back to Fit).
function M:crop_black_bars()
    mp.set_property("file-local-options/video-crop", "")
    self.crop_bars = "looking"
    self:scan_bars("crop")
end

-- Blurred bars was turned on: bars encoded into the video are picture to
-- mpv and would stay black, so they are looked for and cropped (D117). Only
-- with Fit: another Picture mode was chosen for a reason. Turned off: the
-- crop it made goes too.
function M:blur_changed(on)
    if on then
        if self:zoom_mode() == "fit" and (mp.get_property("video-crop") or "") == "" then self:scan_bars("blur") end
        return
    end
    self:stop_scan("blur")
    if self.blur_crop then self:set_zoom("fit") end
end

-- How far the frame shown is dark from each side, and its size.
local function shown_dark()
    local shot = mp.command_native({"screenshot-raw", "video", "bgr0"})
    local dark = cropdetect.dark_sides(shot)
    local w, h = shot and shot.w, shot and shot.h
    shot = nil
    collectgarbage()   -- a 4K frame is 33 MB
    return dark, w, h
end

local LOOKING = "Looking for black bars in the video…"

-- Looks for the bars for "crop" or "blur" (one scan serves both), then
-- calls bars_found(). What was found is kept while the file plays.
function M:scan_bars(what)
    if self.bars_seen then return self:bars_found({[what] = true}, self.bars_seen) end
    if not self.scan then
        -- No dark edges in the frame shown: nothing to look for (D117).
        local dark, w, h = shown_dark()
        if dark and not cropdetect.possible(dark, w, h) then
            return self:bars_found({[what] = true}, {frames = 1, dark = dark, w = w, h = h})
        end
    end
    self.ctx.toast(LOOKING, barscan.SECONDS + 20)
    if self.scan then
        self.scan[what] = true
        return
    end
    self:start_scan({[what] = true})
end

function M:start_scan(scan)
    self.scan = scan
    local began = mp.get_time()
    scan.handle = barscan.start(self.ctx.app_dir, self.ctx.script_dir, function(answer)
        if self.scan ~= scan then return end   -- stopped
        self.scan = nil
        -- Failed at once (a server that refused, a connection lost): once more.
        if not barscan.enough(answer) and not scan.again and mp.get_time() - began < 10 then
            scan.again = true
            return self:start_scan(scan)
        end
        self.ctx.clear_toast(LOOKING)
        if barscan.enough(answer) then self.bars_seen = answer end
        self:bars_found(scan, self.bars_seen, answer)
        if self.video_menu and self.ctx.menu:shows(self.video_menu) then self.ctx.menu:refresh() end
        self:render()
        self:render_info()
    end)
    if not scan.handle then   -- a live stream
        self.scan = nil
        self.ctx.clear_toast(LOOKING)
        self:bars_found(scan, nil)
    end
end

-- `what` ("crop", "blur", nil: both) isn't wanted any more.
function M:stop_scan(what)
    local scan = self.scan
    if not scan then return end
    if what then scan[what] = nil end
    if what and (scan.crop or scan.blur) then return end
    self.scan = nil
    barscan.stop(scan.handle)
    self.ctx.clear_toast(LOOKING)
end

-- `seen`: barscan's answer, nil if it couldn't look or not enough
-- (`partial`: what it saw then, or nil); then that and the frame shown
-- decide, for a crop that was asked for; Blurred bars only crops what is
-- sure, and says that it couldn't look.
function M:bars_found(wanted, seen, partial)
    local for_blur = not wanted.crop
    if for_blur then
        if self:zoom_mode() ~= "fit" then return end   -- changed meanwhile
        if not seen then
            self.ctx.toast("Couldn't check the video for black bars of its own", 4)
            return
        end
        if not cropdetect.crop(seen.dark, seen.w, seen.h) then return end
    end
    -- The frame shown counts too: nothing of it is cut.
    local dark, w, h = shown_dark()
    local more = seen or partial
    if more and more.dark and (not dark or (w == more.w and h == more.h)) then
        dark, w, h = cropdetect.common(dark, more.dark), more.w, more.h
    end
    local b = dark and cropdetect.crop(dark, w, h)
    if b then
        mp.set_property("file-local-options/video-crop", string.format("%dx%d+%d+%d", b.w, b.h, b.x, b.y))
        self.ctx.toast(for_blur and "Cropped the video's own black bars" or string.format("Cropped to %dx%d", b.w, b.h))
    elseif for_blur then
        return   -- not in the scene shown
    else
        self.ctx.toast(seen and "No black bars found" or "No black bars found (try again in a brighter scene)")
    end
    self.crop_bars = b and true or "none"
    self.blur_crop = for_blur
    self:remember_picture("bars")
end

local function cycle(list, current, dir)
    for i, v in ipairs(list) do
        if v == current then return list[(i - 1 + dir) % #list + 1] end
    end
    return list[1]
end

-- Session toggle for refresh-rate matching (config.ini sets the default).
function M:toggle_refresh()
    local display = self.ctx.display
    local on = not display.refresh_on
    local hz = display:set_matching(on, display.video_fps(),
                                    function() self:render() self:render_info() end)
    self.ctx.motion:update()
    if not on then
        self.ctx.toast("Refresh-rate matching off")
    elseif hz then
        self.ctx.toast(string.format("Refresh rate: %d Hz", hz))
    else
        -- e.g. a 30 fps video on a 60 Hz-only screen: nothing to change.
        self.ctx.toast("Refresh-rate matching on (no better rate for this video)")
    end
    self:render()
end

-- Pure: the hwdec value for the Video menu's Decoding choice. Hardware is
-- the configured value, or the default list when config.ini says hwdec = no.
function M.hwdec_choice(software, configured)
    if software then return "no" end
    if configured == nil or configured == "" or configured == "no" then return config.HWDEC_AUTO end
    return configured
end

-- Pure: what to remember for a video (D62): "software" or "hardware" when
-- the choice differs from config.ini's hwdec, nil when it is the default.
function M.remembered_decoder(software, configured)
    if software == (configured == "no") then return nil end
    return software and "software" or "hardware"
end

function M:software_decoding()
    return mp.get_property("hwdec") == "no"
end

-- Per video (D62): 4K AV1 plays smoother in software on a Steam Deck, at
-- about twice the power, so the user decides for each one. main.lua saves
-- the choice with the video's resume entry and restores it next time.
function M:toggle_decoding()
    local software = not self:software_decoding()
    mp.set_property("file-local-options/hwdec", M.hwdec_choice(software, self.hwdec_config))
    self.drop_hint_shown = true   -- the user has seen the choice
    self.ctx.toast(software and "Software decoding: uses more battery" or "Hardware decoding")
end

-- Dropped frames that suggest software decoding: at least DROP_HINT_MIN
-- within DROP_HINT_WINDOW seconds, ignoring the first DROP_GRACE seconds
-- after a start or seek (and the refresh-rate switch then).
local DROP_HINT_MIN, DROP_HINT_WINDOW, DROP_GRACE = 15, 10, 5

-- Pure: `samples` is a list of {t, count} (frame-drop-count over time,
-- oldest first). Drops old samples in place; true when the drops of the
-- last `window` seconds reach `min`.
function M.sustained_drops(samples, now, window, min)
    while #samples > 1 and samples[2].t <= now - window do table.remove(samples, 1) end
    local first, last = samples[1], samples[#samples]
    return first ~= nil and last.count - first.count >= min
end

function M:watch_drops()
    self.drops = {}
    self.drops_from = mp.get_time() + DROP_GRACE
end

function M:on_frame_drops(count)
    if self.drop_hint_shown or not self.active then return end
    local now = mp.get_time()
    if now < (self.drops_from or 0) then return end
    local motion = self.ctx.motion:active()
    local hw = mp.get_property("hwdec-current") or ""
    if not motion and (hw == "" or hw == "no") then return end
    -- Faster playback drops frames on purpose (more frames than the screen
    -- shows): start counting again once back at normal speed.
    if mp.get_property_number("speed", 1) > 1 then
        self:watch_drops()
        return
    end
    self.drops[#self.drops + 1] = {t = now, count = count}
    if not M.sustained_drops(self.drops, now, DROP_HINT_WINDOW, DROP_HINT_MIN) then return end
    self.drop_hint_shown = true
    if motion then
        msg.info(string.format("dropping frames with Motion on (%d so far)", count))
        -- What Motion adds also makes everything else run twice as often:
        -- with High, that is most of it (D110).
        local lower = self.ctx.display.quality == "high"
        self.ctx.toast("Dropping frames? Try Menu → Video → "
            .. (lower and "Rendering quality: Balanced" or "Motion: Off"), 6)
        return
    end
    msg.info(string.format("dropping frames with hardware decoding (%d so far): suggesting software", count))
    self.ctx.toast("Dropping frames? Try Menu → Video → Decoding: Software", 6)
end

-- Short state for the main menu's Video row: picture mode and output.
function M:video_summary()
    local source, output_hdr = media.hdr_state(self.video_track)
    local pic = (self.crop_bars == "none" or self.crop_bars == "looking") and ZOOM_LABELS.fit or ZOOM_LABELS[self:zoom_mode()]
    local look = self.ctx.looks:shown().look
    if look and look ~= "off" then pic = pic .. " · " .. Looks.LABELS.look[look] end
    if not source then return pic end
    local out
    if source == "SDR" then out = output_hdr and "SDR to HDR" or "SDR"
    else out = output_hdr and "HDR" or "HDR to SDR" end
    return pic .. " · " .. out
end

-- HDR choices (D52), only on screens that can show HDR.
function M:hdr_items(items)
    local hdr = self.ctx.hdr
    if not hdr.menu then return end
    items[#items + 1] = {separator = true}
    if not hdr:show_menu() then
        -- Seen from mpv's output: SteamOS has HDR off, or the TV can't.
        items[#items + 1] = {label = "HDR", value = "Screen not in HDR mode", disabled = true}
        return
    end
    items[#items + 1] = {label = "HDR",
        value = function() return hdr.enabled and "On" or "Off" end,
        adjust = function()
            self.ctx.toast(hdr:toggle() and "HDR on" or "HDR off: tone-mapped to SDR")
        end}
    if not hdr.enabled or not hdr.gamma then return end
    if hdr.is_hdr(hdr.gamma) then
        items[#items + 1] = {label = "HDR mapping",
            -- "Display, per scene" only for Dolby Vision / HDR10+ videos.
            value = function() return hdr.LABELS[hdr:shown_mapping()] end,
            adjust = function(d) hdr:set_mapping(d) end}
        if hdr.mapping == "app" then
            items[#items + 1] = {label = "Peak brightness",
                value = function() return hdr.peak .. " nits" end,
                adjust = function(d) hdr:set_peak(d) end}
        end
    else
        items[#items + 1] = {label = "SDR to HDR",
            value = function() return hdr.itm > 0 and (hdr.itm .. " nits") or "Off" end,
            adjust = function(d) hdr:set_itm(d) end}
    end
end

-- The online video playing through yt-dlp (D84), or nil: its Quality row.
-- Not while it is still opening: it could not be reopened yet (D92).
function M:online_item()
    if self.opening then return nil end
    local path = mp.get_property("path") or ""
    if path:sub(1, 7) ~= "ytdl://" then return nil end
    local item = self.ctx.servers:item_for(path)
    return item and item.backend == "online" and item or nil
end

-- Quality of an online video (D89): the height yt-dlp is asked for,
-- remembered for the list it plays from. Choosing opens the video again
-- where it is (a few seconds: yt-dlp runs again).
function M:quality_items(item)
    local online, screen_h = self.ctx.online, mp.get_property_number("osd-height")
    local current = online:quality_for(item)
    local items = {}
    for _, q in ipairs(config.STREAM_QUALITIES) do
        items[#items + 1] = {label = online.quality_label(q, screen_h), checked = q == current,
                             action = function() self:set_quality(item, q) end}
    end
    return items
end

function M:open_quality_menu(item)
    local items = self:quality_items(item)
    self.ctx.menu:open({title = "Quality", style = "side", items = items, selected = selected_index(items)})
end

function M:set_quality(item, quality)
    local online = self.ctx.online
    if quality == online:quality_for(item) then return end
    self.ctx.videomemory:set_quality(item, VideoMemory.quality_to_keep(quality, self.cfg.online.stream_quality))
    self.ctx.toast("Quality: " .. online.quality_label(quality, mp.get_property_number("osd-height"))
                   .. (item.parent and " for this list" or " for this video"), 3)
    self.ctx.reopen()
end

-- Pure: the Color range row's value: the choice, Auto with the range the
-- video is tagged with ("Auto (full)").
function M.levels_label(choice, tagged)
    if choice == "auto" or not Looks.LEVEL_LABELS[choice] then
        return tagged and ("Auto (" .. tagged .. ")") or "Auto"
    end
    return Looks.LEVEL_LABELS[choice]
end

-- Color range chosen in the Video menu (D93): applied, and remembered for
-- the movie or season like Picture.
function M:set_levels(value)
    local looks = self.ctx.looks
    looks:set_levels(value)
    self.ctx.videomemory:set("levels", Looks.normalize_levels(value))
    local tagged = Looks.tagged_levels()
    if value == "auto" then
        self.ctx.toast("Color range: as the video says" .. (tagged and (" (" .. tagged .. ")") or ""))
    else
        self.ctx.toast("Color range: " .. Looks.LEVEL_LABELS[value]:lower())
    end
end

-- Rendering quality chosen in the Video menu (D110): for this device, not
-- for the video.
function M:set_rendering(value)
    if self.ctx.display:set_quality(value) then
        self.ctx.hdr:rebase()
        self.ctx.looks:apply()   -- (the shaders depend on how mpv scales)
        self.drop_hint_shown = false
        self:watch_drops()
    end
    self:render_info()
end

-- Motion chosen in the Video menu (D108): applied, and remembered for the
-- movie or season like Picture.
function M:set_motion(value)
    self.ctx.motion:set(value)
    self.ctx.videomemory:set("motion", value)
    self.drop_hint_shown = false   -- (a new choice, a new hint)
    self:watch_drops()
    self:render_info()
end

-- The Video menu's Effects (dvp/looks.lua): Smooth gradients, Sharpen and
-- Blurred bars for any video (D112), then what is for old SD video (D69):
-- Look, Grain, Clean-up; SDR only.
function M:effects_items()
    local looks, items = self.ctx.looks, {}
    for _, setting in ipairs(Looks.SETTINGS) do
        -- What the video is isn't known yet: main.lua refreshes the menu.
        if setting == "look" and looks:available() == nil then break end
        if setting == "look" then items[#items + 1] = {separator = true} end
        local why
        if Looks.SDR_ONLY[setting] and looks:available() == false then why = "SDR videos only"
        elseif setting == "cleanup" and not looks:cleanup_available() then why = "SD videos only" end
        items[#items + 1] = why and {label = Looks.TITLES[setting], value = why, disabled = true}
            or {label = Looks.TITLES[setting],
                value = function() return Looks.LABELS[setting][looks.current[setting] or "off"] end,
                adjust = function(d)
                    looks:set(setting, cycle(Looks.ORDER[setting], looks.current[setting] or "off", d))
                    if setting == "bars" then self:blur_changed(looks.current.bars == "on") end
                    self:render_info()
                end}
    end
    return items
end

-- On top of the Video menu: B goes back to it.
function M:open_effects_menu()
    self.ctx.menu:open({title = "Effects", style = "side", items = self:effects_items(),
                        rebuild = function() return self:effects_items() end})
end

function M:video_items()
    local items = {}
    -- Video tracks only when there is a choice (cover art doesn't count).
    local tracks = {}
    for _, t in ipairs(media.tracks("video")) do
        if not t.image and not t.albumart then tracks[#tracks + 1] = t end
    end
    if #tracks > 1 then
        for _, t in ipairs(tracks) do
            items[#items + 1] = {
                label = media.track_label(t), value = media.track_detail(t), checked = t.selected,
                action = function()
                    mp.set_property_number("vid", t.id)
                    self.ctx.toast("Video: " .. media.track_label(t))
                end,
            }
        end
        items[#items + 1] = {separator = true}
    end
    local online_item = self:online_item()
    if online_item then
        local online = self.ctx.online
        items[#items + 1] = {label = "Quality",
            value = function()
                return online.quality_label(online:quality_for(online_item), mp.get_property_number("osd-height"))
            end,
            action = function() self:open_quality_menu(online_item) end}
    end
    items[#items + 1] = {label = "Picture",
        value = function()
            if self.crop_bars == "none" then return "No black bars found" end
            if self.crop_bars == "looking" then return "Looking for black bars…" end
            return ZOOM_LABELS[self:zoom_mode()]
        end,
        adjust = function(d) self:set_zoom(cycle(ZOOM_MODES, self:zoom_mode(), d)) end}
    -- Color range (D93): for videos whose range is tagged wrongly. SDR only.
    local looks = self.ctx.looks
    if looks:available() then
        items[#items + 1] = {label = "Color range",
            value = function() return M.levels_label(looks:levels_choice(), Looks.tagged_levels()) end,
            adjust = function(d) self:set_levels(cycle(Looks.LEVELS, looks:levels_choice(), d)) end}
    end
    items[#items + 1] = {label = "Effects", value = function() return Looks.summary(looks:shown()) end,
                         keep_open = true, action = function() self:open_effects_menu() end}
    local motion = self.ctx.motion
    if motion:possible() then
        items[#items + 1] = {label = "Motion",
            value = function() return motion:label() end,
            adjust = function(d) self:set_motion(cycle(Motion.ORDER, motion.choice, d)) end}
    else
        items[#items + 1] = {label = "Motion", value = "Up to 30 fps only", disabled = true}
    end
    local display = self.ctx.display
    if display.refresh_possible then
        items[#items + 1] = {label = "Match refresh rate",
            value = function() return display.refresh_on and "On" or "Off" end,
            adjust = function() self:toggle_refresh() end}
    end
    items[#items + 1] = {label = "Decoding",
        value = function()
            if self:software_decoding() then return "Software" end
            local hw = mp.get_property("hwdec-current") or ""
            -- A codec the GPU doesn't decode (MPEG-4 Part 2 / XviD, MPEG-2,
            -- …): software is used anyway, and is cheap for those.
            if hw == "" or hw == "no" then return "Software (GPU can't)" end
            return "Hardware"
        end,
        adjust = function() self:toggle_decoding() end}
    items[#items + 1] = {label = "Rendering quality",
        value = function() return display:quality_label() end,
        adjust = function(d) self:set_rendering(cycle(Display.QUALITIES, display.quality_choice, d)) end}
    self:hdr_items(items)
    return items
end

function M:open_video_menu()
    local items = self:video_items()
    self.video_menu = {title = "Video", style = "side", items = items, selected = selected_index(items),
                       rebuild = function() return self:video_items() end}
    self.ctx.menu:open(self.video_menu)
    self:show_overlay()
end

function M:main_menu_items()
    local function prop_num(name, default) return mp.get_property_number(name, default) end
    local submemory = self.ctx.submemory
    local items = {}
    local at = media.selected_track("audio")
    local st = media.selected_track("sub")
    items[#items + 1] = {label = "Audio track", value = at and media.track_label(at) or "None",
                         action = function() self:open_audio_menu() end}
    items[#items + 1] = {label = "Subtitles", value = st and media.track_label(st) or "Off",
                         action = function() self:open_subtitle_menu() end}
    items[#items + 1] = {label = "Video", value = function() return self:video_summary() end,
                         action = function() self:open_video_menu() end}
    items[#items + 1] = {label = "Subtitle size",
        value = function() return string.format("%d%%", util.round(prop_num("sub-scale", 1) * 100)) end,
        adjust = function(d) submemory:set("scale", prop_num("sub-scale", 1) + d * 0.1) end}
    items[#items + 1] = {label = "Subtitle brightness",
        value = function() return string.format("%d%%", util.round(submemory:brightness() * 100)) end,
        adjust = function(d) submemory:set("brightness", submemory:brightness() + d * 0.1) end}
    items[#items + 1] = {label = "Subtitle position",
        value = function() return tostring(prop_num("sub-pos", 100)) end,
        adjust = function(d) submemory:set("pos", prop_num("sub-pos", 100) + d * 2) end}
    items[#items + 1] = {label = "Subtitle delay",
        value = function() return string.format("%+.1f s", prop_num("sub-delay", 0)) end,
        adjust = function(d) submemory:set("delay", prop_num("sub-delay", 0) + d * 0.1) end}
    items[#items + 1] = {label = "Audio delay",
        value = function() return string.format("%+.2f s", prop_num("audio-delay", 0)) end,
        adjust = function(d) mp.commandv("add", "audio-delay", tostring(d * 0.05)) end}
    items[#items + 1] = {label = "Volume",
        value = function() return string.format("%d%%", prop_num("volume", 100)) end,
        adjust = function(d)
            mp.set_property_number("volume",
                util.clamp(prop_num("volume", 100) + d * 5, 0, self.cfg.playback.volume_max))
        end}
    items[#items + 1] = {label = "Speed",
        value = function() return M.speed_label(prop_num("speed", 1)) end,
        adjust = function(d) mp.set_property_number("speed", M.speed_step(prop_num("speed", 1), d)) end}
    local pl_pos = mp.get_property_number("playlist-pos", 0)
    local pl_count = mp.get_property_number("playlist-count", 1)
    if pl_pos + 1 < pl_count then
        items[#items + 1] = {label = "Play next video", action = function() mp.commandv("playlist-next") end}
    end
    items[#items + 1] = {label = "Playback info", action = function() self:toggle_info() end}
    items[#items + 1] = {label = "Advanced statistics", action = function() self:toggle_stats() end}
    items[#items + 1] = {label = "About", action = function() self.ctx.about() end}
    items[#items + 1] = {label = "Stop and return to library", action = function() self.ctx.stop() end}
    items[#items + 1] = {label = "Quit Deck Video Player", action = function() self.ctx.quit() end}
    return items
end

function M:open_main_menu()
    self.ctx.menu:open({title = "Playback", style = "side", items = self:main_menu_items(),
                        rebuild = function() return self:main_menu_items() end,
                        close_action = "menu"})
    self:show_overlay()
end

---------------------------------------------------------------------------
-- Overlay rendering
---------------------------------------------------------------------------

function M:title()
    return self.title_text
end

function M:badges()
    local out = {}
    local source, output_hdr, vp = media.hdr_state(self.video_track)
    local res = media.resolution_badge(vp.w, vp.h)
    if res then out[#out + 1] = {text = res} end
    if source == "SDR" and output_hdr then
        out[#out + 1] = {text = "SDR → HDR", color = ui.theme.warn}
    elseif source and source ~= "SDR" then
        if output_hdr then
            out[#out + 1] = {text = source, color = ui.theme.warn}
        else
            out[#out + 1] = {text = source .. " → SDR", color = ui.theme.subtext}
        end
    end
    local hw = mp.get_property("hwdec-current")
    if hw and hw ~= "" and hw ~= "no" then
        out[#out + 1] = {text = "HW"}
    end
    -- A requested rate, unless gamescope contradicted it (D31).
    local d = self.ctx.display
    if d.requested_hz and d.verified ~= false then
        out[#out + 1] = {text = d.requested_hz .. " Hz"}
    end
    local speed = mp.get_property_number("speed", 1)
    if not M.normal_speed(speed) then
        out[#out + 1] = {text = M.speed_label(speed), color = ui.theme.accent}
    end
    if mp.get_property_bool("mute", false) then out[#out + 1] = {text = "Muted", color = ui.theme.accent} end
    return out
end

function M:render()
    if not self.active or not self.overlay_visible then return end
    local t = ui.theme
    local W, H = ui.size()
    local a = ui.ass()
    local margin = 44

    local pos = mp.get_property_number("time-pos", 0) or 0
    local duration = mp.get_property_number("duration", 0) or 0
    local paused = mp.get_property_native("pause")
    local speed = mp.get_property_number("speed", 1)

    -- Soft gradients behind text (blurred rectangles extending off-screen).
    a:rect(-100, -160, W + 200, 300, {color = t.black, opacity = 0.75, blur = 60})
    a:rect(-100, H - 170, W + 200, 330, {color = t.black, opacity = 0.8, blur = 60})

    -- Title + badges
    -- Leave room for an open side menu (it covers the right ~45%).
    local title_w = W - 2 * margin - 160
    local top = self.ctx.menu:top()
    if top and top.style == "side" then title_w = W - Menu.side_width(W, top.wide) - 2 * margin end
    a:text(margin, 46, ui.fit_text(self:title(), 30, title_w, true), {size = 30, bold = true, outline = 1})
    local count = mp.get_property_number("playlist-count", 1)
    if count > 1 then
        local idx = mp.get_property_number("playlist-pos", 0) + 1
        a:text(W - margin, 46, string.format("%d / %d", idx, count), {size = 20, align = 6, color = t.subtext})
    end
    local bx = margin
    for _, b in ipairs(self:badges()) do
        local w = ui.text_width(b.text, 16, true) + 20
        a:rect(bx, 72, w, 26, {radius = 6, color = t.black, opacity = 0.35,
                               border = 1.5, border_color = b.color or t.subtext, border_opacity = 0.9})
        a:text(bx + w / 2, 85, b.text, {size = 16, bold = true, align = 5, color = b.color or t.text})
        bx = bx + w + 10
    end

    -- Center: opening, or the pause indicator
    if self.opening then
        a:text(W / 2, H / 2, "Opening…", {size = 30, bold = true, align = 5, outline = 1, color = t.subtext})
    elseif paused then
        a:circle(W / 2, H / 2, 54, {color = t.black, opacity = 0.45})
        a:icon_pause(W / 2, H / 2, 44, {color = t.text, opacity = 0.95})
    end

    -- Progress bar
    local bar_y = H - 118
    local bx0, bx1 = margin, W - margin
    local bw = bx1 - bx0
    local frac = duration > 0 and util.clamp(pos / duration, 0, 1) or 0
    a:rect(bx0, bar_y - 4, bw, 8, {radius = 4, color = t.text, opacity = 0.25})
    -- Buffered range (network/slow media)
    local cache = mp.get_property_native("demuxer-cache-state")
    if cache and cache["cache-end"] and duration > 0 then
        local cend = util.clamp(cache["cache-end"] / duration, frac, 1)
        if cend > frac then
            a:rect(bx0 + bw * frac, bar_y - 4, bw * (cend - frac), 8, {radius = 4, color = t.text, opacity = 0.2})
        end
    end
    if frac > 0 then
        a:rect(bx0, bar_y - 4, math.max(8, bw * frac), 8, {radius = 4, color = t.accent})
    end
    if duration > 0 then
        for _, ch in ipairs(self.chapters) do
            if ch.time and ch.time > 0 and ch.time < duration then
                a:rect(bx0 + bw * ch.time / duration - 1.5, bar_y - 4, 3, 8, {color = t.black, opacity = 0.6})
            end
        end
    end
    a:circle(bx0 + bw * frac, bar_y, 11, {color = t.text})

    -- Times
    local ty = bar_y + 34
    local force_h = duration >= 3600
    a:text(bx0, ty, util.format_time(pos, force_h), {size = 24, bold = true, outline = 1})
    if duration > 0 then
        local remaining = math.max(0, duration - pos) / (speed > 0 and speed or 1)
        a:text(bx1, ty, "-" .. util.format_time(remaining, force_h), {size = 24, align = 6, outline = 1})
        local ends = os.date("%H:%M", os.time() + math.floor(remaining))
        local chapter = ""
        local list = self.chapters
        local cur = mp.get_property_number("chapter", -1)
        if list[cur + 1] and list[cur + 1].title and list[cur + 1].title ~= "" then
            chapter = list[cur + 1].title .. "  ·  "
        end
        a:text(W / 2, ty, ui.fit_text(chapter .. "Ends at " .. ends, 20, W * 0.45),
            {size = 20, align = 5, color = t.subtext, outline = 1})
    end

    -- Button hints (hidden while a side menu shows its own)
    if self.ctx.menu:is_open() then
        self.layer:set(a:build())
        return
    end
    a:hints({
        {"A", paused and "Play" or "Pause", "Space"},
        -- Both shoulders, with a direction: "L1 60s" alone read as a single
        -- 60 s jump and hid that R1 goes forward.
        {"DPAD_LR", string.format("±%ds", self.cfg.playback.seek_short)},
        {"L1", string.format("−%ds", self.cfg.playback.seek_long)},
        {"R1", string.format("+%ds", self.cfg.playback.seek_long)},
        {"X", "Subtitles", "S"},
        {"Y", "Audio", "A"},
        {"MENU", "Menu"},
        -- The bar is only on screen when B would hide it (B again stops).
        {"B", "Hide"},
    }, bx1, H - 34, {size = 24, outline = 1, max_w = bw})

    self.layer:set(a:build())
end

---------------------------------------------------------------------------
-- Info panel (View button)
---------------------------------------------------------------------------

function M:info_lines()
    local lines = {}
    local function add(k, v) if v and v ~= "" then lines[#lines + 1] = {k, v} end end
    local source, output_hdr, vp, target = media.hdr_state(self.video_track)
    local vt = self.video_track
    local fps = mp.get_property_number("container-fps")
    if vt then
        local v = media.codec(vt.codec)
        if vp.w then v = v .. string.format(" · %dx%d", vp.w, vp.h) end
        if fps then v = v .. string.format(" · %.3f fps", fps) end
        add("Video", v)
    end
    if mp.get_property_native("deinterlace-active") then
        local vf_fps = mp.get_property_number("estimated-vf-fps")
        add("Deinterlacing", vf_fps and string.format("On · %.3f fps", vf_fps) or "On")
    end
    local look = Looks.describe(self.ctx.looks:shown())
    if #look > 0 then add("Effects", table.concat(look, " · ")) end
    if self.ctx.looks:available() and self.ctx.looks:levels_choice() ~= "auto" then
        local tagged = Looks.tagged_levels()
        add("Color range", Looks.LEVEL_LABELS[self.ctx.looks:levels_choice()]
            .. (tagged and (" (the video says " .. tagged .. ")") or ""))
    end
    add("Motion", self.ctx.motion:describe())
    -- What drawing a picture takes the GPU, of the time there is for it.
    local gpu = Motion.gpu_time(mp.get_property_native("vo-passes"))
    local rate = mp.get_property_number("estimated-vf-fps") or fps
    if gpu and rate and rate > 0 then
        local s = string.format("%.1f ms, peak %.1f of %.1f", gpu.total, gpu.peak,
                                1000 / (rate * mp.get_property_number("speed", 1)))
        if gpu.motion > 0 then s = s .. string.format(" · motion %.1f", gpu.motion) end
        add("GPU time", s)
    end
    local hw = mp.get_property("hwdec-current")
    if hw and hw ~= "" and hw ~= "no" then
        add("Decoder", "Hardware (" .. hw .. ")")
    else
        add("Decoder", self:software_decoding() and "Software" or "Software (not supported by the GPU)")
    end
    if source then
        local s = source
        if vp.primaries then s = s .. " · " .. vp.primaries end
        add("Source", s)
    end
    local out = target.gamma and (target.gamma .. " / " .. (target.primaries or "?")) or "?"
    local tuned = self.ctx.hdr:describe()
    add("Output", (output_hdr and (tuned and "HDR · " or "HDR passthrough · ") or "SDR · ") .. out)
    add("HDR", tuned)
    if output_hdr and target["max-luma"] then
        -- What the display is told the content peaks at.
        add("Signalled peak", string.format("%d nits", util.round(target["max-luma"])))
    end
    if vp["max-luma"] and vp["max-luma"] > 0 then
        add("Mastering", string.format("%d nits", util.round(vp["max-luma"])))
    end
    add("Display", self:refresh_text())
    local at = media.selected_track("audio")
    if at then add("Audio", media.track_label(at) .. " · " .. media.track_detail(at)) end
    local path = mp.get_property("path")
    local _, backend = self.ctx.servers:item_for(path)
    add("Stream", backend and backend:describe(path))
    local ao = mp.get_property("current-ao")
    if ao then
        add("Audio out", ao .. (self.ctx.night.active and " · night mode" or "")
            .. (self.ctx.surround.active and " · headphone surround" or "")
            .. (self.ctx.tvmix.active and " · TV speakers" or ""))
    end
    for _, l in ipairs(self.ctx.keepawake:info_lines()) do add(l[1], l[2]) end
    -- frame-drop-count is the video output's drops (video behind audio, from
    -- slow decoding or slow presenting alike); the decoder only drops with
    -- framedrop=decoder. Late and mistimed exist only in display-sync modes.
    local dropped = string.format("%d", mp.get_property_number("frame-drop-count", 0) or 0)
    local dec_drop = mp.get_property_number("decoder-frame-drop-count", 0) or 0
    if dec_drop > 0 then dropped = dropped .. string.format(" · %d by decoder", dec_drop) end
    if (mp.get_property("video-sync") or ""):match("^display") then
        dropped = dropped .. string.format(" · %d late · %d mistimed",
            mp.get_property_number("vo-delayed-frame-count", 0) or 0,
            mp.get_property_number("mistimed-frame-count", 0) or 0)
    end
    add("Dropped", dropped)
    local cache = mp.get_property_number("demuxer-cache-duration")
    if cache then add("Buffered", string.format("%.0f s", cache)) end
    return lines
end

-- "48 Hz (matched)" (confirmed by gamescope), "48 Hz (requested)" (feedback
-- not readable, the usual case in SteamOS game mode), "90 Hz (asked for
-- 48 Hz)" (contradicted), or the plain current rate. Live.
function M:refresh_text()
    local d = self.ctx.display
    local now = d.gamescope and d:current_hz()
    if d.requested_hz then
        if now == d.requested_hz then return now .. " Hz (matched)" end
        if now then return string.format("%d Hz (asked for %d Hz)", now, d.requested_hz) end
        return d.requested_hz .. " Hz (requested)"
    end
    if now then return now .. " Hz" end
    local dfps = mp.get_property_number("display-fps")
    return dfps and string.format("%.2f Hz", dfps) or "?"
end

function M:render_info()
    if not self.active or not self.info_visible then return end
    local t = ui.theme
    local W = ui.size()
    local a = ui.ass()
    local lines = self:info_lines()
    local pw = math.min(560, W - 80)
    local ph = 70 + #lines * 32
    local px, py = W - pw - 32, 120
    a:rect(px, py, pw, ph, {radius = 16, color = t.panel, opacity = 0.88})
    a:text(px + 24, py + 34, "Playback info", {size = 24, bold = true})
    for i, l in ipairs(lines) do
        local y = py + 70 + (i - 1) * 32
        a:text(px + 24, y, l[1], {size = 18, color = t.subtext})
        a:text(px + 150, y, ui.fit_text(l[2], 18, pw - 174), {size = 18})
    end
    self.info_layer:set(a:build())
end

return M
