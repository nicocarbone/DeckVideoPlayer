-- Motion (D108): pictures in between the video's own, so 24-30 fps video
-- moves more evenly. A filter hands mpv every frame two or three times and
-- shaders/dvp-motion.glsl draws the repeats part of the way to the next
-- frame. Off unless chosen (Video menu, remembered per movie or season;
-- config.ini [display] motion).
--
--   blend   mixes the two frames: ghosting instead of stutter, no search
--   light, medium, full
--           follow what moves; the strength is how far the pictures in
--           between go (full: evenly spaced, the "soap opera" look)
--
-- The filter and the shader are set by dvp/looks.lua, which owns both lists.

local M = {}
M.__index = M

M.ORDER = {"off", "blend", "light", "medium", "full"}
M.LABELS = {off = "Off", blend = "Blend", light = "Light", medium = "Medium", full = "Full"}
M.STRENGTH = {blend = "0", light = "0.4", medium = "0.7", full = "1"}
M.FILTER_LABEL = "dvp-motion"
M.SHADER = "~~/shaders/dvp-motion.glsl"
-- Video above this many frames a second is smooth already (50i / 60i too:
-- deinterlaced to a frame per field); below the other, it isn't a film.
local FPS_MAX, FPS_MIN = 31, 8
-- The largest picture the shader keeps (its DVPM_LAST).
local WIDTH_MAX, HEIGHT_MAX = 3840, 2160

-- Pure: a remembered or configured choice, or nil.
function M.normalize(v)
    return type(v) == "string" and M.LABELS[v] and v or nil
end

-- Pure: how many times each video frame is shown: 3 where the screen's
-- rate is a multiple of three times the video's (24 fps at 72 Hz), else 2.
-- nil and why ("fps", "speed", "screen") where it can't be done. `hz` nil:
-- not known.
function M.repeats(fps, hz, speed)
    if not fps or fps < FPS_MIN or fps > FPS_MAX then return nil, "fps" end
    speed = speed or 1
    if not hz or hz <= 0 then
        if speed > 1.05 then return nil, "speed" end
        return 2
    end
    -- (4%: the screen's rate may be mpv's measurement.)
    local per = hz / (fps * speed)
    if per < 1.92 then return nil, hz / fps >= 1.92 and "speed" or "screen" end
    local whole = math.floor(per + 0.5)
    if whole % 3 == 0 and math.abs(per - whole) / whole < 0.02 then return 3 end
    return 2
end

-- Pure: the FFmpeg graph that shows every frame `n` times: copies up to a
-- frame early, the last at the frame's own time, so the sound stays in
-- sync. Only timestamps change: hardware frames stay on the GPU. Where
-- frames come at uneven times, never before the frame before (they would
-- be shown out of order): early by a part of the gap that there is.
function M.graph(fps, n)
    local copies, moved, order = "", "", ""
    for i = 1, n do
        copies = copies .. "[a" .. i .. "]"
        if i < n then
            local part = (n - i) / n
            moved = moved .. string.format("[a%d]setpts='PTS-if(isnan(PREV_INPTS),%.6f/TB,"
                .. "clip((PTS-PREV_INPTS)*%.6f,0,%.6f/TB))'[b%d];", i, part / fps, part, part / fps, i)
            order = order .. "[b" .. i .. "]"
        else
            order = order .. "[a" .. i .. "]"
        end
    end
    return string.format("settb=1/90000,split=%d%s;%s%sinterleave=nb_inputs=%d", n, copies, moved, order, n)
end

-- Pure: whether the picture on the screen (mpv's osd-dimensions) is small
-- enough; yes until known.
function M.fits(d)
    if type(d) ~= "table" or not d.w or d.w <= 0 then return true end
    return d.w - (d.ml or 0) - (d.mr or 0) <= WIDTH_MAX and d.h - (d.mt or 0) - (d.mb or 0) <= HEIGHT_MAX
end

-- `display`, `looks`: their modules' instances. `video_fps`: a function
-- returning the video's frame rate (Display.video_fps).
function M.new(default, display, looks, video_fps)
    local self = setmetatable({default = M.normalize(default) or "off", display = display, looks = looks,
                               video_fps = video_fps}, M)
    self.choice = self.default
    -- Faster playback leaves no room for more pictures; a new screen may.
    mp.observe_property("speed", "number", function() self:update() end)
    mp.observe_property("display-fps", "number", function() self:update() end)
    mp.observe_property("osd-dimensions", "native", function(_, d)
        local fits = M.fits(d)
        if fits ~= self.fits then self.fits = fits; self:update() end
    end)
    mp.register_event("end-file", function() self.playing = false; self.n = nil end)
    return self
end

-- A new file, once its looks have started and the screen's rate has been
-- asked for: its remembered choice, or config.ini's.
function M:start(remembered)
    self.choice = M.normalize(remembered) or self.default
    self.playing = true
    self.n, self.why = nil, nil
    self:update()
end

-- The rate the screen is at: asked for (unless contradicted) or measured.
function M:screen_hz()
    local d = self.display
    return d.actual_hz or d.requested_hz or mp.get_property_number("display-fps")
end

-- Works out again what fits the video, its speed and the screen.
function M:update()
    if not self.playing then return end
    local fps = self.video_fps()
    self.n, self.why = M.repeats(fps, self:screen_hz(), mp.get_property_number("speed", 1))
    if self.n and self.fits == false then self.n, self.why = nil, "size" end
    self.fps = fps
    if self.choice ~= "off" and self.n then
        self.looks:set_motion({strength = M.STRENGTH[self.choice], n = self.n, graph = M.graph(fps, self.n)})
    else
        self.looks:set_motion(nil)
    end
end

function M:set(choice)
    self.choice = M.normalize(choice) or "off"
    self:update()
end

-- Whether pictures are being drawn now.
function M:active()
    return self.playing and self.choice ~= "off" and self.n ~= nil
end

-- Whether the video could have them (nil until known): not for its speed
-- or the screen's rate now, but for good.
function M:possible()
    return self.why ~= "fps"
end

local WHY = {speed = "not at this speed", screen = "screen too slow", size = "picture too large"}

-- The Video menu's value.
function M:label()
    local l = M.LABELS[self.choice]
    if self.choice ~= "off" and WHY[self.why] then return l .. " (" .. WHY[self.why] .. ")" end
    return l
end

-- For the info panel: "Full · 24 to 48 fps", or nil when off.
function M:describe()
    if self.choice == "off" or not self:possible() then return nil end
    if not self:active() then return self:label() end
    return string.format("%s · %.3g to %.3g fps", M.LABELS[self.choice], self.fps, self.fps * self.n)
end

-- Pure: mpv's `vo-passes` summed up: {total, motion, peak} in ms per
-- picture shown, or nil. The peak is the slowest of the last pictures (256
-- at most). mpv gives each pass its own peak, but those come from different
-- pictures: their sum is a picture that never was. So its samples, newest
-- last, are added up picture by picture.
function M.gpu_time(passes)
    local fresh = type(passes) == "table" and passes.fresh
    if type(fresh) ~= "table" or #fresh == 0 then return nil end
    local t = {total = 0, motion = 0, peak = 0}
    local pictures = {}   -- [1]: the newest
    for _, p in ipairs(fresh) do
        local avg = (tonumber(p.avg) or 0) / 1e6
        t.total = t.total + avg
        local samples = type(p.samples) == "table" and p.samples or {}
        for i = 1, #samples do
            pictures[i] = (pictures[i] or 0) + (tonumber(samples[#samples + 1 - i]) or 0) / 1e6
        end
        if tostring(p.desc):find("dvp motion", 1, true) then t.motion = t.motion + avg end
    end
    for _, ms in ipairs(pictures) do t.peak = math.max(t.peak, ms) end
    return t
end

return M
