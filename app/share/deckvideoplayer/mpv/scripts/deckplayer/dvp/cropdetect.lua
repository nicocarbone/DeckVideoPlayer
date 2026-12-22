-- Finds black bars encoded into the video (a 4:3 show stored in a 16:9
-- frame, a widescreen film with letterbox bars), so the picture can be
-- cropped to its real edges with mpv's video-crop. A side is a bar if it is
-- dark in every frame looked at (dvp/barscan.lua takes several, D115).
--
-- Works on a "screenshot-raw" frame (bgr0, any decoder, hardware included)
-- instead of the cropdetect filter, which needs software decoding.

local M = {}

M.THRESHOLD = 40      -- brightest channel (0-255) still counted as black
M.SAMPLES = 64        -- pixels checked along each line
M.MAX_BAR = 0.4       -- a bar covers at most this much of a side
M.MIN_BAR = 0.01      -- thinner bars are ignored (encoder edge noise)

-- Where several frames are taken, as shares of the video's length, far
-- apart first: a video without bars is mostly known after a few.
M.MOMENTS = {0.5, 0.25, 0.75, 0.38, 0.63, 0.15, 0.86, 0.32, 0.56, 0.69, 0.2, 0.44, 0.8, 0.1}
M.ENOUGH = 5          -- frames needed to say that there are bars
M.INSET = 2           -- lines cropped off the picture itself, each side

-- pixel(x, y) -> brightest channel of that pixel (0-255).
-- Returns how many lines are dark from each side, {top=, bottom=, left=,
-- right=}, at most MAX_BAR of the size.
function M.dark(pixel, w, h)
    local T, N = M.THRESHOLD, M.SAMPLES
    local function row_dark(y)
        for i = 0, N - 1 do
            if pixel(math.floor((i + 0.5) * w / N), y) > T then return false end
        end
        return true
    end
    local function col_dark(x)
        for i = 0, N - 1 do
            if pixel(x, math.floor((i + 0.5) * h / N)) > T then return false end
        end
        return true
    end
    local max_y, max_x = math.floor(h * M.MAX_BAR), math.floor(w * M.MAX_BAR)
    local top, bottom, left, right = 0, 0, 0, 0
    while top < max_y and row_dark(top) do top = top + 1 end
    while bottom < max_y and row_dark(h - 1 - bottom) do bottom = bottom + 1 end
    while left < max_x and col_dark(left) do left = left + 1 end
    while right < max_x and col_dark(w - 1 - right) do right = right + 1 end
    return {top = top, bottom = bottom, left = left, right = right}
end

-- What is dark in both of two results (the first may be nil). A frame dark
-- all over changes nothing: it is dark up to the limit.
function M.common(a, b)
    if not a then return b end
    local out = {}
    for _, side in ipairs({"top", "bottom", "left", "right"}) do out[side] = math.min(a[side], b[side]) end
    return out
end

-- Whether there can be bars at all, by one frame: they are dark in every
-- frame, so one with a bright edge on each pair of sides rules them out.
function M.possible(dark, w, h)
    return math.min(dark.top, dark.bottom) >= h * M.MIN_BAR or math.min(dark.left, dark.right) >= w * M.MIN_BAR
end

-- {x=, y=, w=, h=} of the picture inside the bars, or nil when there are no
-- bars (or it was too dark to tell: then the picture found would be
-- implausibly small).
function M.crop(dark, w, h)
    -- Encoded bars come in pairs (letterbox: top and bottom; pillarbox: left
    -- and right), so each pair is cropped by its thinner side: a dark sky
    -- at the top or a shadow on one side is picture, not a bar.
    local v, s = math.min(dark.top, dark.bottom), math.min(dark.left, dark.right)
    -- A pair dark up to the limit is a dark scene, not bars.
    if v >= math.floor(h * M.MAX_BAR) or s >= math.floor(w * M.MAX_BAR) then return nil end
    local function bar(n, size)
        if n < size * M.MIN_BAR then return 0 end
        -- Two lines further in: scaling mixes the lines next to the edge, and
        -- a rest of the bar shows as a thin dark line (D116). Even values:
        -- chroma subsampling.
        return n + n % 2 + M.INSET
    end
    v, s = bar(v, h), bar(s, w)
    if v + s == 0 then return nil end
    return {x = s, y = v, w = w - 2 * s, h = h - 2 * v}
end

-- The picture inside the bars of one frame.
function M.bounds(pixel, w, h)
    return M.crop(M.dark(pixel, w, h), w, h)
end

-- M.dark() of a screenshot-raw result ({w, h, stride, data} in bgr0).
function M.dark_sides(shot)
    if not shot or not shot.data or not shot.w or not shot.h then return nil end
    local data, stride = shot.data, shot.stride or shot.w * 4
    local function pixel(x, y)
        local b, g, r = data:byte(y * stride + x * 4 + 1, y * stride + x * 4 + 3)
        return math.max(b or 0, g or 0, r or 0)
    end
    return M.dark(pixel, shot.w, shot.h)
end

function M.from_screenshot(shot)
    local dark = M.dark_sides(shot)
    return dark and M.crop(dark, shot.w, shot.h)
end

return M
