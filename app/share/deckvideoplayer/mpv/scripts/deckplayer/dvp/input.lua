-- Maps controller buttons and keyboard keys to abstract actions.
--
-- Every key is bound once (forced, so it wins over anything else) and routed
-- to a single dispatch function; the active screen/menu decides what each
-- action means. Gamepad key names come from mpv's SDL2 gamepad support.

local M = {}

M.KEYS = {
    up       = {"GAMEPAD_DPAD_UP", "GAMEPAD_LEFT_STICK_UP", "UP", "WHEEL_UP"},
    down     = {"GAMEPAD_DPAD_DOWN", "GAMEPAD_LEFT_STICK_DOWN", "DOWN", "WHEEL_DOWN"},
    left     = {"GAMEPAD_DPAD_LEFT", "GAMEPAD_LEFT_STICK_LEFT", "LEFT"},
    right    = {"GAMEPAD_DPAD_RIGHT", "GAMEPAD_LEFT_STICK_RIGHT", "RIGHT"},
    confirm  = {"GAMEPAD_ACTION_DOWN", "ENTER", "KP_ENTER", "SPACE"},
    back     = {"GAMEPAD_ACTION_RIGHT", "BS", "ESC", "MBTN_BACK"},
    x        = {"GAMEPAD_ACTION_LEFT", "x", "s"},
    y        = {"GAMEPAD_ACTION_UP", "y", "a"},
    menu     = {"GAMEPAD_START", "m", "TAB"},
    view     = {"GAMEPAD_BACK", "i", "v"},
    lb       = {"GAMEPAD_LEFT_SHOULDER", "PGUP"},
    rb       = {"GAMEPAD_RIGHT_SHOULDER", "PGDWN"},
    lt       = {"GAMEPAD_LEFT_TRIGGER", "HOME", "PREV"},
    rt       = {"GAMEPAD_RIGHT_TRIGGER", "END", "NEXT"},
    -- Playback speed (D107). The keyboard keys are also there for Steam
    -- Input, to put these on the Deck's back buttons or trackpads.
    speed_up     = {"GAMEPAD_RIGHT_STICK_UP", "]"},
    speed_down   = {"GAMEPAD_RIGHT_STICK_DOWN", "["},
    speed_toggle = {"GAMEPAD_RIGHT_STICK", "\\"},
    -- Keyboard only (D118).
    volume_up    = {"0"},
    volume_down  = {"9"},
    mute         = {"u"},
    fullscreen   = {"f"},
    playpause = {"PLAYPAUSE", "PLAY", "PAUSE", "p"},
    stop     = {"STOP"},
    quit     = {"CLOSE_WIN", "POWER", "Q", "Ctrl+q"},
}

-- Actions that fire repeatedly while the button is held.
local REPEATABLE = {
    up = true, down = true, left = true, right = true,
    volume_up = true, volume_down = true,
    lb = true, rb = true,   -- not the triggers: holding R2 on "Skip intro"
                            -- must not go on to the next chapter
                            -- (nor the speed: one flick, one step)
}

-- Actions for a video only: elsewhere a thumb on the right stick (or on a
-- trackpad that acts as it) does nothing at all.
M.PLAYBACK_ONLY = {speed_up = true, speed_down = true, speed_toggle = true,
                   volume_up = true, volume_down = true, mute = true}

-- Keys that say nothing about what is being used: a remote's or headset's
-- media keys, the mouse or a trackpad, the window's close button.
local NEITHER = {PREV = true, NEXT = true, PLAYPAUSE = true, PLAY = true, PAUSE = true, STOP = true,
                 POWER = true, CLOSE_WIN = true}

-- Pure: "controller", "keyboard" or nil (neither) for a key's name.
function M.kind(key)
    if key:sub(1, 8) == "GAMEPAD_" then return "controller" end
    if NEITHER[key] or key:find("^WHEEL_") or key:find("^MBTN_") then return nil end
    return "keyboard"
end

-- Analog triggers (D90): mpv 0.41 turns them into key presses at a fixed
-- threshold with no hysteresis, so one pull crossing it slowly gives
-- down/up/down… within milliseconds, and so does a touch on a stick while
-- a trigger is held (its "up" ends the trigger's press in mpv). A pull
-- counts only when the trigger's events have been quiet for SETTLE
-- seconds and COOLDOWN seconds after the last pull. It acts at once: no
-- delay on a single pull. The Flatpak's mpv is patched against both since
-- D97 (the same stray keys made a flick of the left stick move a list by
-- several lines); this check stays for any other mpv.
M.ANALOG = {GAMEPAD_LEFT_TRIGGER = true, GAMEPAD_RIGHT_TRIGGER = true}
M.SETTLE, M.COOLDOWN = 0.12, 0.25

-- Pure: whether a trigger's key event ("down", "up", "repeat", "press")
-- at `now` (seconds) is a new pull. `st` keeps the time of the trigger's
-- last event and of its last pull.
function M.trigger_pull(st, event, now)
    local quiet = st.last == nil or now - st.last >= M.SETTLE
    st.last = now
    if event ~= "down" and event ~= "press" then return false end
    if not quiet or (st.pull and now - st.pull < M.COOLDOWN) then return false end
    st.pull = now
    return true
end

-- `used(kind)` is called before `dispatch(action)`, for the hints (D118).
function M.init(dispatch, used)
    for action, keys in pairs(M.KEYS) do
        for i, key in ipairs(keys) do
            local name = "dvp-" .. action .. "-" .. i
            local kind = M.kind(key)
            local function act()
                used(kind)
                dispatch(action)
            end
            if M.ANALOG[key] then
                local st = {}
                mp.add_forced_key_binding(key, name, function(e)
                    if M.trigger_pull(st, e.event, mp.get_time()) then act() end
                end, {complex = true})
            else
                mp.add_forced_key_binding(key, name, act, {repeatable = REPEATABLE[action] or false})
            end
        end
    end
end

return M
