-- Effects (the Video menu's submenu). For any video (D112):
--   gradients  smooth gradients: mpv's debanding, against visible steps in
--              skies, fog and dark scenes
--   sharpen    sharpening (a shader on the scaled video)
--   bars       the black bars around the picture filled with a blur of it
-- and for old SD video (D69):
--   look     "CRT": scanlines (a shader on the scaled video), with light,
--            medium or strong lines (D79)
--   grain    film grain (a shader on the scaled video)
--   cleanup  compression clean-up: debanding (renderer) plus deblocking
--            and, when strong, light denoising (FFmpeg filters, CPU)
-- Remembered together per folder (local files, DLNA folders), per show
-- (Plex / Jellyfin episodes) or per video (other server videos). The last
-- three are for SDR videos only: their shaders work on SDR light levels,
-- and old SD video is what needs them. Everything is file-local (mpv restores the options at
-- the next file), on top of the user's own mpv.conf shaders and filters.
--
-- Also the Video menu's Color range (D93): a video whose range is tagged
-- wrongly (limited-range video marked full range: grey blacks, dull
-- colours) is shown with the range chosen, through mpv's `format` filter,
-- which only changes what the frames are said to be. It is remembered with
-- the Picture choice (dvp/videomemory.lua), but applied here, because the
-- filter list is built here. SDR videos only, like the looks.

local utils = require "mp.utils"
local msg = require "mp.msg"
local util = require "dvp.util"
local Motion = require "dvp.motion"

local M = {}
M.__index = M

M.SETTINGS = {"gradients", "sharpen", "bars", "look", "grain", "cleanup"}
-- SDR videos only.
M.SDR_ONLY = {look = true, grain = true, cleanup = true}
M.ORDER = {
    gradients = {"off", "on"},
    sharpen = {"off", "light", "medium", "strong"},
    bars = {"off", "on"},
    look = {"off", "crt_light", "crt", "crt_strong"},
    grain = {"off", "light", "medium", "strong"},
    cleanup = {"off", "light", "strong"},
}
M.LABELS = {
    gradients = {off = "Off", on = "On"},
    sharpen = {off = "Off", light = "Light", medium = "Medium", strong = "Strong"},
    bars = {off = "Off", on = "On"},
    -- "crt" (medium) keeps the v0.8.0 name, so remembered choices stay.
    look = {off = "Off", crt_light = "CRT, light lines", crt = "CRT", crt_strong = "CRT, strong lines"},
    grain = {off = "Off", light = "Light", medium = "Medium", strong = "Strong"},
    cleanup = {off = "Off", light = "Light", strong = "Strong"},
}
M.TITLES = {gradients = "Smooth gradients", sharpen = "Sharpen", bars = "Blurred bars", look = "Look", grain = "Grain", cleanup = "Clean-up"}

local CRT_SHADER = "~~/shaders/dvp-crt.glsl"
local GRAIN_SHADER = "~~/shaders/dvp-grain.glsl"
local SHARPEN_SHADER = "~~/shaders/dvp-sharpen.glsl"
-- Sharpening amounts (the shader's dvp_sharpen).
local SHARPEN = {light = "0.4", medium = "1.0", strong = "2.4"}
-- Blurred bars: the blur's radius, as a share of the screen's height.
local BLUR = 0.06
-- Grain amounts (the shader's dvp_grain).
local GRAIN = {light = "0.025", medium = "0.045", strong = "0.075"}
-- Scanline strength of each CRT look (the shader's dvp_scanlines).
local SCANLINES = {crt_light = "0", crt = "1", crt_strong = "2"}
-- Clean-up: libplacebo debanding passes, and the FFmpeg filters. fspp at a
-- fixed strength (mpv gives filters no quantizers, D69); hqdn3d at half
-- its default strength.
local CLEANUP = {
    light = {iterations = "1", graph = "fspp=qp=4"},
    strong = {iterations = "2", graph = "fspp=qp=8,hqdn3d=2:1.5:3:2.25"},
}
M.FILTER_LABEL = "dvp-cleanup"
-- Before the FFmpeg filters: a software-format frame. Hardware-decoded
-- frames (VA-API) are copied to memory for them (mpv's autoconvert);
-- without this the lavfi graph can't take them and mpv drops the filter.
-- Software-decoded SD video is yuv420p already (FFmpeg's filters are 8-bit).
M.FORMAT_LABEL = "dvp-cleanup-format"
-- Color range (D93): "auto" (as the video is tagged), "limited", "full".
M.LEVELS = {"auto", "limited", "full"}
M.LEVEL_LABELS = {auto = "Auto", limited = "Limited", full = "Full"}
M.LEVELS_LABEL = "dvp-levels"
local OUR_FILTERS = {[M.FILTER_LABEL] = true, [M.FORMAT_LABEL] = true, [M.LEVELS_LABEL] = true,
                     [Motion.FILTER_LABEL] = true}
local OUR_SHADERS = {[CRT_SHADER] = true, [GRAIN_SHADER] = true, [SHARPEN_SHADER] = true, [Motion.SHADER] = true}
-- Our shaders' options: never carried over from the options a file
-- started with (ISSUES.md XII 1.2), like our shaders and filters.
local OUR_OPTS = {dvp_grain = true, dvp_scanlines = true, dvp_src_h = true, dvp_screen_h = true,
                  dvp_sharpen = true, dvp_linear = true, dvp_hdr = true,
                  dvp_motion = true, dvp_motion_n = true, dvp_motion_hdr = true}

local function is_hdr(gamma) return gamma == "pq" or gamma == "hlg" end

-- Pure: where the choice for a video is kept. `item`: its media server
-- item (dvp/servers.lua), or nil for a local file. nil: not remembered.
function M.memory_key(path, item)
    if item then
        local base = tostring(item.backend or "server") .. ":" .. tostring(item.machine) .. ":"
        if item.kind == "episode" and item.show and item.show ~= "" then return base .. "show:" .. item.show end
        if item.parent and item.parent ~= "" then return base .. "folder:" .. tostring(item.parent) end
        if item.rating_key then return base .. "item:" .. tostring(item.rating_key) end
        return nil
    end
    if type(path) == "string" and path:sub(1, 1) == "/" then return "dir:" .. util.dirname(path) end
    return nil
end

-- Pure: the video's visible lines: its height, or the height of the
-- crop ("WxH+X+Y", Picture mode "Crop black bars").
function M.source_lines(h, crop)
    local ch = tonumber(tostring(crop or ""):match("^%d+x(%d+)"))
    if ch and ch > 0 then return ch end
    return tonumber(h)
end

-- Pure: whether a video is SD (Clean-up only runs for SD: its filters run
-- on one CPU core, about a quarter of a desktop core for a deinterlaced
-- 576i DVD, so HD would not keep up on a Deck; D69).
function M.is_sd(w, h)
    w, h = tonumber(w), tonumber(h)
    return w ~= nil and h ~= nil and w <= 1024 and h <= 576
end

-- Pure: the choice that applies: nothing while the video isn't known
-- (`sdr` nil), no looks for HDR, no clean-up for HD.
function M.effective(choice, sdr, sd)
    local out = {}
    if sdr == nil then return out end
    for k, v in pairs(choice or {}) do
        if sdr or not M.SDR_ONLY[k] then out[k] = v end
    end
    if not sd then out.cleanup = nil end
    return out
end

-- Pure: a choice (a table by M.SETTINGS) from a looks.json value: a table
-- (v2) or a look name (v1). Unknown values (looks of test builds that
-- didn't ship) become "off". nil when everything is off.
function M.normalize(value)
    if type(value) == "string" then value = {look = value} end
    if type(value) ~= "table" then return nil end
    local out, any = {}, false
    for _, s in ipairs(M.SETTINGS) do
        local v = value[s]
        if type(v) == "string" and v ~= "off" and M.LABELS[s][v] then out[s] = v; any = true end
    end
    return any and out or nil
end

-- Pure: a remembered Color range: "limited" or "full", else nil (Auto).
function M.normalize_levels(v)
    if v == "limited" or v == "full" then return v end
    return nil
end

-- Pure: when mpv's scaling makes SDR video linear light, which is how the
-- shaders (on SCALED) then get it: "0" never, "1" scaled down, "2" scaled
-- up too. From its options (booleans) linear-downscaling, linear-upscaling
-- and sigmoid-upscaling, as mpv 0.41 and libplacebo go by them (D113):
-- either of the first two allows it, for upscaling only the sigmoid uses it.
function M.linear_scaling(down, up, sigmoid)
    if not down and not up then return "0" end
    return sigmoid and "2" or "1"
end

-- Pure: the file-local option values for `choice` (a table, missing
-- settings off), on top of `base` (the options at the start of the file:
-- {shaders = list, opts = map, vf = list, deband = "yes"/"no",
-- iterations = string, border, radius}). `lines`: the video's visible lines (CRT);
-- `screen_h`: the window's height in pixels (the CRT mask's size);
-- `levels`: a Color range to impose ("limited", "full"), or nil;
-- `motion`: {strength, n, graph} (dvp/motion.lua), or nil; `hdr`: whether
-- the video is (for Motion and Sharpen); `linear`: when scaled video
-- reaches the shaders as linear light (M.linear_scaling; nil: always).
function M.option_values(choice, base, lines, screen_h, levels, motion, hdr, linear)
    linear = hdr and "0" or linear or "2"
    choice = choice or {}
    -- (opts marked as a map for mpv: an empty Lua table would be a list.)
    local shaders, opts = {}, setmetatable({}, {type = "MAP"})
    for _, s in ipairs(base.shaders or {}) do
        if not OUR_SHADERS[s] then shaders[#shaders + 1] = s end
    end
    for k, v in pairs(base.opts or {}) do
        if not OUR_OPTS[k] then opts[k] = v end
    end
    local vf = {}
    -- The range first: every filter after it (and the renderer) reads the
    -- frames with it.
    levels = M.normalize_levels(levels)
    if levels then
        vf[1] = {name = "format", label = M.LEVELS_LABEL, enabled = true, params = {colorlevels = levels}}
    end
    for _, f in ipairs(base.vf or {}) do
        if not OUR_FILTERS[f.label] then vf[#vf + 1] = f end
    end
    local out = {deband = base.deband, ["deband-iterations"] = base.iterations,
                 ["border-background"] = base.border, ["background-blur-radius"] = base.radius}
    if choice.gradients == "on" then out.deband = "yes" end
    if choice.bars == "on" then
        out["border-background"] = "blur"
        out["background-blur-radius"] = tostring(math.floor((screen_h or 800) * BLUR + 0.5))
    end
    -- Motion before both: they are drawn anew on every picture shown.
    if motion then
        shaders[#shaders + 1] = Motion.SHADER
        opts.dvp_motion, opts.dvp_motion_n = motion.strength, tostring(motion.n)
        -- (Its "as coded in the file", which HDR always is.)
        opts.dvp_motion_hdr = linear == "0" and "1" or "0"
    end
    -- Sharpened before grain and lines are drawn over the picture.
    if SHARPEN[choice.sharpen] then
        shaders[#shaders + 1] = SHARPEN_SHADER
        opts.dvp_sharpen = SHARPEN[choice.sharpen]
        opts.dvp_linear, opts.dvp_hdr = linear, hdr and "1" or "0"
    end
    -- Grain first: the CRT draws its lines over the grainy picture, as a
    -- television showed a grainy film.
    if GRAIN[choice.grain] then
        shaders[#shaders + 1] = GRAIN_SHADER
        opts.dvp_grain, opts.dvp_linear = GRAIN[choice.grain], linear
    end
    if SCANLINES[choice.look] then
        shaders[#shaders + 1] = CRT_SHADER
        opts.dvp_scanlines, opts.dvp_linear = SCANLINES[choice.look], linear
        if lines then opts.dvp_src_h = tostring(math.floor(lines)) end
        if screen_h and screen_h > 0 then opts.dvp_screen_h = tostring(math.floor(screen_h)) end
    end
    local clean = CLEANUP[choice.cleanup]
    if clean then
        out.deband, out["deband-iterations"] = "yes", clean.iterations
        vf[#vf + 1] = {name = "format", label = M.FORMAT_LABEL, enabled = true, params = {fmt = "yuv420p"}}
        vf[#vf + 1] = {name = "lavfi", label = M.FILTER_LABEL, enabled = true, params = {graph = clean.graph}}
    end
    -- Motion last: the filters before it run once per video frame.
    if motion then
        vf[#vf + 1] = {name = "lavfi", label = Motion.FILTER_LABEL, enabled = true, params = {graph = motion.graph}}
    end
    out["glsl-shaders"], out["glsl-shader-opts"], out.vf = shaders, opts, vf
    return out
end

-- Pure: a stable text for an option value (sorted keys), to compare
-- values without setting unchanged options again.
function M.serialize(v)
    if type(v) ~= "table" then return tostring(v) end
    local keys = {}
    for k in pairs(v) do keys[#keys + 1] = tostring(k) end
    table.sort(keys)
    local parts = {}
    for _, k in ipairs(keys) do
        local val = v[k]
        if val == nil then val = v[tonumber(k)] end
        parts[#parts + 1] = k .. "=" .. M.serialize(val)
    end
    return "{" .. table.concat(parts, ",") .. "}"
end

-- Pure: the choice's active settings, for the info panel ("Smooth
-- gradients", "CRT", "Grain: light"); empty when all off.
function M.describe(choice)
    local parts = {}
    for _, s in ipairs(M.SETTINGS) do
        local v = (choice or {})[s]
        if v and v ~= "off" and M.LABELS[s][v] then
            if s == "look" then parts[#parts + 1] = M.LABELS.look[v]
            elseif v == "on" then parts[#parts + 1] = M.TITLES[s]
            else parts[#parts + 1] = M.TITLES[s] .. ": " .. M.LABELS[s][v]:lower() end
        end
    end
    return parts
end

-- Pure: the choice in a few words, for the Video menu: "Off", the only
-- effect on, or how many are.
function M.summary(choice)
    local parts = M.describe(choice)
    if #parts == 0 then return "Off" end
    return #parts == 1 and parts[1] or (#parts .. " on")
end

-- Set `on_change` (a function) to be told when the playing video turns
-- out SDR/HDR or SD/HD (which rows the Video menu offers, what the info
-- panel shows).
function M.new(data_dir)
    local self = setmetatable({}, M)
    self.file = (data_dir and data_dir ~= "") and util.join(data_dir, "looks.json") or nil
    self.saved = {}
    local text = self.file and util.read_file(self.file)
    local data = text and utils.parse_json(text)
    if type(data) == "table" and type(data.looks) == "table" then
        for k, v in pairs(data.looks) do
            if type(k) == "string" then self.saved[k] = M.normalize(v) end
        end
    end
    self.current = {}
    mp.observe_property("video-params", "native", function(_, p) self:video_changed(p) end)
    -- The window's height, for the CRT mask (only re-applied when it
    -- changes: a new screen or window size).
    mp.observe_property("osd-dimensions", "native", function(_, d)
        local h = type(d) == "table" and tonumber(d.h) or nil
        if h and h > 0 and h ~= self.screen_h then
            self.screen_h = h
            self:apply()
        end
    end)
    -- Crop black bars changes the visible lines.
    mp.observe_property("video-crop", "string", function()
        self:video_changed(mp.get_property_native("video-params"))
    end)
    -- Between files nothing applies (mpv restores the file-local values).
    mp.register_event("end-file", function() self.base = nil end)
    return self
end

function M:save()
    if not self.file then return end
    local ok, err = util.write_file_atomic(self.file, utils.format_json({version = 2, looks = self.saved}))
    if not ok then msg.warn("looks: could not save: " .. tostring(err)) end
end

-- A new file: its remembered choice (applied once the video is known to
-- be SDR), and its remembered Color range (`levels`, from
-- dvp/videomemory.lua). The options before any look are read now (mpv has
-- restored the previous file's file-local values).
function M:start(key, levels)
    self.key = key
    self.levels = M.normalize_levels(levels)
    local saved = key and self.saved[key] or {}
    self.current = {}
    for _, s in ipairs(M.SETTINGS) do self.current[s] = saved[s] or "off" end
    self.sdr, self.sd, self.lines, self.motion = nil, nil, nil, nil
    self.base = {
        shaders = mp.get_property_native("glsl-shaders") or {},
        opts = mp.get_property_native("glsl-shader-opts") or {},
        vf = mp.get_property_native("vf") or {},
        deband = mp.get_property("deband"),
        iterations = mp.get_property("deband-iterations"),
        border = mp.get_property("border-background"),
        radius = mp.get_property("background-blur-radius"),
    }
    -- What mpv has now: only options that differ from it get set.
    self.applied = {}
    for name, value in pairs(M.option_values({}, self.base, nil)) do
        self.applied[name] = M.serialize(value)
    end
    -- In case the video is already known.
    self:video_changed(mp.get_property_native("video-params"))
end

function M:video_changed(p)
    if not self.base or type(p) ~= "table" or not p.gamma then return end
    local sdr, sd = not is_hdr(p.gamma), M.is_sd(p.w, p.h)
    local changed = sdr ~= self.sdr or sd ~= self.sd
    self.sdr, self.sd = sdr, sd
    self.lines = M.source_lines(p.h, mp.get_property("video-crop"))
    self:apply()
    if changed and self.on_change then self.on_change() end
end

-- Whether looks (Look, Grain, Clean-up) and Color range can be chosen for
-- the playing video (nil: not known yet).
function M:available()
    return self.sdr
end

-- Whether Clean-up can be chosen (SDR and SD).
function M:cleanup_available()
    return self.sdr and self.sd
end

-- Sets the options whose values changed (a changed filter list restarts
-- the filters; a changed shader list recompiles shaders).
function M:apply()
    if not self.base then return end
    -- (The Battery quality scales without linear light; a mpv.conf may too.)
    local linear = M.linear_scaling(mp.get_property_bool("linear-downscaling", true),
                                    mp.get_property_bool("linear-upscaling", false),
                                    mp.get_property_bool("sigmoid-upscaling", true))
    local values = M.option_values(M.effective(self.current, self.sdr, self.sd), self.base, self.lines,
                                   self.screen_h, self.sdr and self.levels or nil, self.motion, self.sdr == false, linear)
    for _, name in ipairs({"deband", "deband-iterations", "background-blur-radius", "border-background", "vf", "glsl-shaders", "glsl-shader-opts"}) do
        local value = values[name]
        local key = M.serialize(value)
        if value ~= nil and key ~= self.applied[name] then
            local ok, err
            if type(value) == "table" then ok, err = mp.set_property_native("file-local-options/" .. name, value)
            else ok, err = mp.set_property("file-local-options/" .. name, value) end
            if not ok then msg.warn("looks: " .. name .. ": " .. tostring(err)) end
            self.applied[name] = key
        end
    end
end

-- The user's choice for `setting` (Video menu): applied and remembered.
function M:set(setting, value)
    if not (M.LABELS[setting] and M.LABELS[setting][value]) then return end
    self.current[setting] = value
    self:apply()
    if self.key then
        self.saved[self.key] = M.normalize(self.current)
        self:save()
    end
end

-- The Color range chosen in the Video menu ("auto", "limited", "full"):
-- applied now; the caller remembers it.
function M:set_levels(value)
    self.levels = M.normalize_levels(value)
    self:apply()
end

-- Motion (dvp/motion.lua): {strength, n, graph}, or nil for none. Any
-- video, HDR too.
function M:set_motion(motion)
    self.motion = motion
    self:apply()
end

-- The Color range shown: "auto", "limited" or "full".
function M:levels_choice()
    return self.levels or "auto"
end

-- The range the video is tagged with ("limited", "full"), before any
-- filter, or nil while unknown.
function M.tagged_levels()
    local v = mp.get_property("video-dec-params/colorlevels")
    return (v == "limited" or v == "full") and v or nil
end

-- The choice on screen (no looks for an HDR video, no clean-up for HD).
function M:shown()
    return M.effective(self.current, self.sdr, self.sd)
end

return M
