-- Whether hints show a controller's buttons or a keyboard's keys (D118).
--
-- A Steam Deck, and game mode on any device, always show the controller's:
-- Steam Input can put keyboard keys on a controller's buttons there, and a
-- Deck in desktop mode sends them for its own buttons, so a key says nothing
-- about what is in the user's hands. Elsewhere the hints follow what was
-- used last, kept for the next start.

local utils = require "mp.utils"
local msg = require "mp.msg"
local util = require "dvp.util"

local M = {}
M.__index = M

-- Pure: "controller", "keyboard" or "follow" (the last one used), from
-- [interface] button_hints, the device and whether this is game mode.
function M.mode(setting, device, game_mode)
    if setting == "controller" or setting == "keyboard" then return setting end
    if game_mode or device == "deck-oled" or device == "deck-lcd" then return "controller" end
    return "follow"
end

-- data_dir: where the last one used is kept; nil: until the app closes.
function M.new(setting, device, game_mode, data_dir)
    local self = setmetatable({}, M)
    self.mode_now = M.mode(setting, device, game_mode)
    self.file = (data_dir and data_dir ~= "") and util.join(data_dir, "controls.json") or nil
    self.keyboard = self.mode_now == "keyboard"
    if self.mode_now == "follow" and self.file then
        local text = util.read_file(self.file)
        local saved = text and utils.parse_json(text)
        self.keyboard = type(saved) == "table" and saved.last == "keyboard"
    end
    return self
end

-- A key was used: `kind` from input.kind(). Returns whether the hints change.
function M:used(kind)
    if self.mode_now ~= "follow" or not kind then return false end
    local keyboard = kind == "keyboard"
    if keyboard == self.keyboard then return false end
    self.keyboard = keyboard
    if self.file then
        local ok, err = util.write_file_atomic(self.file, utils.format_json({version = 1, last = kind}))
        if not ok then msg.warn("button hints: could not save: " .. tostring(err)) end
    end
    return true
end

return M
