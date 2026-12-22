-- Looks for black bars encoded into the playing video at several moments
-- (D115): one frame can't tell a bar from a dark edge of the scene. A second
-- mpv (mpv/barscan.lua) opens the same file or stream and takes the
-- pictures, so playback isn't touched and the UI doesn't wait.

local utils = require "mp.utils"
local msg = require "mp.msg"
local cropdetect = require "dvp.cropdetect"

local M = {}

-- The scan's own limit; it answers with what it has seen. Long, because a
-- picture can take seconds over Wi-Fi while the player fills its buffer.
M.SECONDS = 30

-- How the player opened the video: a server's header, yt-dlp's cookies.
M.OPTIONS = {"http-header-fields", "user-agent", "referrer", "cookies", "cookies-file",
             "tls-verify", "tls-ca-file", "stream-lavf-o", "demuxer-lavf-o", "http-proxy"}

M.ARGS = {"--no-config", "--load-scripts=no", "--ytdl=no", "--osc=no", "--idle=yes", "--pause",
          "--no-terminal", "--input-terminal=no", "--vo=null", "--ao=null", "--aid=no", "--sid=no",
          "--hwdec=no", "--vd-lavc-threads=1", "--cache=no", "--demuxer-readahead-secs=0"}

-- Starts a scan; `done(answer)` gets {frames=, dark=, w=, h=}, or nil when it
-- isn't possible (a live stream) or failed. Returns a handle for M.stop(),
-- nil if not started (`done` isn't called then).
function M.start(app_dir, script_dir, done)
    local url = mp.get_property("stream-open-filename") or mp.get_property("path")
    local duration = mp.get_property_number("duration", 0)
    if not url or duration <= 0 or not mp.get_property_bool("seekable", false) then return nil end
    local options = {}
    for _, name in ipairs(M.OPTIONS) do options[name] = mp.get_property_native(name) end
    local args = {os.getenv("DVP_MPV") or "mpv"}
    for _, a in ipairs(M.ARGS) do args[#args + 1] = a end
    args[#args + 1] = "--script=" .. app_dir .. "/mpv/barscan.lua"
    local began = mp.get_time()
    return mp.command_native_async({
        name = "subprocess", args = args, capture_stdout = true, capture_stderr = true, playback_only = true,
        stdin_data = utils.format_json({url = url, duration = duration, scripts = script_dir,
                                        seconds = M.SECONDS, options = options}) .. "\n",
    }, function(_, result)
        local answer = result and result.status == 0 and utils.parse_json(result.stdout or "")
        answer = type(answer) == "table" and type(answer.frames) == "number" and answer or nil
        local d = answer and answer.dark
        msg.verbose(string.format("black bars: %d pictures in %.1f s, dark lines: %s", answer and answer.frames or 0,
            mp.get_time() - began, d and string.format("top %d, bottom %d, left %d, right %d", d.top, d.bottom, d.left, d.right) or "not known"))
        done(answer)
    end)
end

function M.stop(handle)
    if handle then mp.abort_async_command(handle) end
end

-- Pure: whether an answer is enough to go by.
function M.enough(answer)
    if not answer or not answer.dark then return false end
    return answer.frames >= cropdetect.ENOUGH or not cropdetect.crop(answer.dark, answer.w, answer.h)
end

return M
