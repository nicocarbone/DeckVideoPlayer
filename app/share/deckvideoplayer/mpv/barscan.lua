-- Runs in a second mpv without window or sound, started by dvp/barscan.lua
-- (not loaded by the player): opens the video that is playing, takes single
-- pictures across its length and prints how far each side is dark in all
-- of them. What to open comes on stdin, one line of JSON, because an
-- address can hold a token: never on the command line (D115).

local utils = require "mp.utils"

local job = utils.parse_json(io.read("*l") or "") or {}
package.path = (job.scripts or "") .. "/?.lua;" .. package.path
local cropdetect = require "dvp.cropdetect"

local MOMENTS = cropdetect.MOMENTS
local seen, frames, index = nil, 0, 0
local size_w, size_h, finished

local function finish()
    if finished then return end
    finished = true
    io.write(utils.format_json({frames = frames, dark = seen, w = size_w, h = size_h}) or "{}", "\n")
    io.flush()
    mp.command("quit")
end

local function next_moment()
    index = index + 1
    -- Enough once no side is dark in all of them: nothing can be a bar.
    if not MOMENTS[index] or (seen and not cropdetect.crop(seen, size_w, size_h)) then return finish() end
    mp.commandv("seek", tostring(MOMENTS[index] * job.duration), "absolute+keyframes")
end

-- playback-restart: the picture after opening or a seek is decoded. The
-- first one (the video's start) is not looked at: often black, or a logo.
mp.register_event("playback-restart", function()
    if finished then return end
    if index > 0 then
        local shot = mp.command_native({"screenshot-raw", "video", "bgr0"})
        local dark = cropdetect.dark_sides(shot)
        if dark and (not size_w or (shot.w == size_w and shot.h == size_h)) then
            size_w, size_h = shot.w, shot.h
            seen, frames = cropdetect.common(seen, dark), frames + 1
        end
        shot = nil
        collectgarbage()   -- a 4K frame is 33 MB
    end
    next_moment()
end)
mp.register_event("end-file", finish)
-- A slow server: what was seen until then.
mp.add_timeout(tonumber(job.seconds) or 30, finish)

for name, value in pairs(job.options or {}) do mp.set_property_native(name, value) end
mp.commandv("loadfile", job.url or "")
