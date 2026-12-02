-- Small helpers shared by all modules. Pure Lua (5.1/5.2/LuaJIT compatible),
-- except for the few functions that talk to mpv.

local M = {}

function M.trim(s)
    return (s:gsub("^%s+", ""):gsub("%s+$", ""))
end

function M.split(s, sep)
    local out = {}
    for piece in (s .. sep):gmatch("(.-)" .. sep:gsub("%p", "%%%0")) do
        piece = M.trim(piece)
        if piece ~= "" then out[#out + 1] = piece end
    end
    return out
end

function M.clamp(v, lo, hi)
    if v < lo then return lo end
    if v > hi then return hi end
    return v
end

function M.round(v)
    return math.floor(v + 0.5)
end

-- "~" and "$VAR" expansion for paths written in config.ini.
function M.expand_path(p)
    local home = os.getenv("HOME") or ""
    p = p:gsub("^~/", home .. "/"):gsub("^~$", home)
    p = p:gsub("%${?([%w_]+)}?", function(var) return os.getenv(var) or "" end)
    if #p > 1 then p = p:gsub("/+$", "") end
    return p
end

function M.join(dir, name)
    if dir:sub(-1) == "/" then return dir .. name end
    return dir .. "/" .. name
end

function M.basename(p)
    return p:match("([^/]+)/*$") or p
end

function M.dirname(p)
    local d = p:match("^(.*)/[^/]*$")
    if d == nil then return "." end
    if d == "" then return "/" end
    return d
end

function M.extension(name)
    local ext = name:match("%.([^%./]+)$")
    return ext and ext:lower() or ""
end

function M.strip_extension(name)
    return (name:gsub("%.[^%./]+$", ""))
end

-- Seconds -> "1:02:03" / "2:03".
function M.format_time(sec, force_hours)
    if sec == nil or sec ~= sec or sec < 0 then sec = 0 end
    sec = math.floor(sec + 0.5)
    local h = math.floor(sec / 3600)
    local m = math.floor(sec / 60) % 60
    local s = sec % 60
    if h > 0 or force_hours then
        return string.format("%d:%02d:%02d", h, m, s)
    end
    return string.format("%d:%02d", m, s)
end

-- Pure: how long before `now` the time `t` was (os.time values), in the
-- largest whole unit, as video sites say it: "5 minutes ago", "3 days ago",
-- "2 weeks ago", "1 year ago". nil for a time not known or still to come.
local AGES = {{365 * 86400, "year"}, {30 * 86400, "month"}, {7 * 86400, "week"}, {86400, "day"},
              {3600, "hour"}, {60, "minute"}}
function M.age_text(t, now)
    t, now = tonumber(t), tonumber(now)
    if not t or not now or t > now + 3600 then return nil end
    local d = math.max(0, now - t)
    for _, u in ipairs(AGES) do
        local n = math.floor(d / u[1])
        -- (360 to 364 days: still "11 months", never "12 months".)
        if u[2] == "month" then n = math.min(n, 11) end
        if n >= 1 then return string.format("%d %s%s ago", n, u[2], n == 1 and "" or "s") end
    end
    return "1 minute ago"
end

-- Escape text so libass renders it literally (same approach as mpv's osc).
function M.ass_escape(s)
    s = s:gsub("\\", "\\\239\187\191")
    s = s:gsub("{", "\\{")
    s = s:gsub("^ ", "\\h")
    s = s:gsub("\n", "\\N")
    return s
end

-- UTF-8 aware length/truncation (Lua 5.1 has no utf8 library).
local UTF8_CHAR = "[\1-\127\194-\244][\128-\191]*"

function M.utf8_len(s)
    local n = 0
    for _ in s:gmatch(UTF8_CHAR) do n = n + 1 end
    return n
end

function M.utf8_truncate(s, max_chars)
    if max_chars < 1 then return "" end
    if M.utf8_len(s) <= max_chars then return s end
    local out, n = {}, 0
    for ch in s:gmatch(UTF8_CHAR) do
        n = n + 1
        if n >= max_chars then break end
        out[n] = ch
    end
    return M.trim(table.concat(out)) .. "…"
end

-- Sort key giving "natural" order: "Episode 2" < "Episode 10".
function M.natural_key(s)
    return (s:lower():gsub("%d+", function(d)
        d = d:gsub("^0+", "")
        if #d < 12 then d = string.rep("0", 12 - #d) .. d end
        return d
    end))
end

function M.read_file(path)
    local f = io.open(path, "rb")
    if not f then return nil end
    local data = f:read("*a")
    f:close()
    return data
end

-- Write via temp file + rename so a crash never leaves a truncated file.
-- A failed write (e.g. disk full) keeps the old file and returns false, err.
-- `private`: the temp file is made owner-only (600) before any data goes
-- in, for files holding credentials (D39).
function M.write_file_atomic(path, data, private)
    local tmp = path .. ".tmp"
    local f, err = io.open(tmp, "wb")
    if not f then return false, err end
    if private then
        f:close()
        local r = mp.command_native({name = "subprocess", args = {"chmod", "600", tmp},
                                     playback_only = false, capture_stdout = true, capture_stderr = true})
        if not r or r.status ~= 0 then
            os.remove(tmp)
            return false, "cannot restrict permissions"
        end
        f, err = io.open(tmp, "wb")
        if not f then return false, err end
    end
    local ok, werr = f:write(data)
    local cok, cerr = f:close()
    if not ok or not cok then
        os.remove(tmp)
        return false, werr or cerr or "write failed"
    end
    return os.rename(tmp, path)
end

-- A table read with mp.utils.parse_json, as a plain Lua table (a shallow
-- copy; {} for anything else). parse_json marks what it returns: a table
-- read from "[]" stays a JSON array when written again, so keys added to it
-- were silently dropped. A plain table is written as an object once it has
-- keys.
function M.plain_table(t)
    local out = {}
    if type(t) == "table" then
        for k, v in pairs(t) do out[k] = v end
    end
    return out
end

-- Pure: a 16-hex-digit hash of a string (two 32-bit polynomial hashes,
-- arithmetic only: Lua 5.1 has no bit operations). For names, not secrets.
function M.hash_hex(s)
    local a, b = 5381, 0
    for i = 1, #s do
        local c = s:byte(i)
        a = (a * 33 + c) % 4294967296
        b = (b * 65599 + c) % 4294967296
    end
    return string.format("%08x%08x", a, b)
end

function M.write_private(path, data)
    return M.write_file_atomic(path, data, true)
end

function M.is_dir(path)
    local utils = require "mp.utils"
    local info = utils.file_info(path)
    return info ~= nil and info.is_dir
end

function M.file_exists(path)
    local utils = require "mp.utils"
    local info = utils.file_info(path)
    return info ~= nil and info.is_file
end

-- mpv's utils.readdir without "." and ".." (which it lists, also with the
-- "dirs" filter). nil, err when the folder can't be read.
function M.readdir(path, filter)
    local utils = require "mp.utils"
    local names, err = utils.readdir(path, filter)
    if not names then return nil, err end
    local out = {}
    for _, n in ipairs(names) do
        if n ~= "." and n ~= ".." then out[#out + 1] = n end
    end
    return out
end

function M.mkdir_p(path)
    if M.is_dir(path) then return true end
    local r = mp.command_native({
        name = "subprocess", args = {"mkdir", "-p", path},
        playback_only = false, capture_stdout = true, capture_stderr = true,
    })
    return r and r.status == 0
end

function M.shallow_copy(t)
    local c = {}
    for k, v in pairs(t) do c[k] = v end
    return c
end

return M
