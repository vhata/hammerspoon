-- On-demand window positioning. No window filters, timers or background AX
-- queries: only the focused standard window is inspected when a key is used.
local M = {}
local MAX_WINDOWS = 20
local MAX_STEPS = 10
local history = {}
local sequence = 0

local function rect(frame)
    return { x = frame.x, y = frame.y, w = frame.w, h = frame.h }
end

local function valid(frame)
    return frame and frame.w > 0 and frame.h > 0
end

local function same(a, b)
    return math.abs(a.x - b.x) < 1 and math.abs(a.y - b.y) < 1
        and math.abs(a.w - b.w) < 1 and math.abs(a.h - b.h) < 1
end

local function fit(frame, bounds)
    local w, h = math.min(frame.w, bounds.w), math.min(frame.h, bounds.h)
    return {
        x = math.max(bounds.x, math.min(frame.x, bounds.x + bounds.w - w)),
        y = math.max(bounds.y, math.min(frame.y, bounds.y + bounds.h - h)),
        w = w, h = h,
    }
end

local function unit(bounds, x, y, w, h)
    return { x = bounds.x + bounds.w * x, y = bounds.y + bounds.h * y,
        w = bounds.w * w, h = bounds.h * h }
end

local function focused()
    local win = hs.window.focusedWindow()
    if not win or not win:isStandard() or win:isFullScreen() or win:isMinimized() then
        hs.alert.show("Focus a normal, non-full-screen window first")
        return
    end
    local app = win:application()
    local id = win:id()
    local frame = win:frame()
    if not app or not id or not valid(frame) then
        hs.alert.show("This window cannot be positioned")
        return
    end
    return win, id, app:pid(), rect(frame)
end

local function currentScreen(win)
    local screen = win:screen() or hs.screen.primaryScreen()
    if not screen or not valid(screen:frame()) then
        hs.alert.show("No usable display is available")
        return
    end
    return screen
end

local function touch(entry)
    sequence = sequence + 1
    entry.used = sequence
end

local function remember(win, id, pid, frame, screen)
    local entry = history[id]
    -- AX identity as well as process identity prevents a recycled window ID
    -- from inheriting another window's positions.
    if not entry or entry.win ~= win or entry.pid ~= pid then
        entry = { win = win, pid = pid, steps = {} }
        history[id] = entry
    end
    entry.steps[#entry.steps + 1] = { frame = frame, screen = screen:getUUID() }
    if #entry.steps > MAX_STEPS then table.remove(entry.steps, 1) end
    touch(entry)
    local count, oldestID, oldest = 0, nil, math.huge
    for key, value in pairs(history) do
        count = count + 1
        if value.used < oldest then oldest, oldestID = value.used, key end
    end
    if count > MAX_WINDOWS then history[oldestID] = nil end
end

local function guarded(fn)
    return function()
        local ok, err = pcall(fn)
        if not ok then
            print("windows: " .. tostring(err))
            hs.alert.show("Could not position this window")
        end
    end
end

local function move(makeFrame)
    return guarded(function()
        local win, id, pid, before = focused()
        if not win then return end
        local screen = currentScreen(win)
        if not screen then return end
        local target = makeFrame(before, screen)
        if not target or same(before, target) then return end
        -- A zero-duration change avoids animation races between successive
        -- leader actions; individual apps may still enforce minimum sizes.
        win:setFrame(target, 0)
        remember(win, id, pid, before, screen)
    end)
end

M.left = move(function(_, screen) return unit(screen:frame(), 0, 0, 0.5, 1) end)
M.right = move(function(_, screen) return unit(screen:frame(), 0.5, 0, 0.5, 1) end)
M.up = move(function(_, screen) return unit(screen:frame(), 0, 0, 1, 0.5) end)
M.down = move(function(_, screen) return unit(screen:frame(), 0, 0.5, 1, 0.5) end)
M.maximize = move(function(_, screen) return rect(screen:frame()) end)
M.center = move(function(_, screen) return unit(screen:frame(), 0.15, 0.15, 0.7, 0.7) end)
M.rescue = move(function(frame, screen)
    local destination = hs.mouse.getCurrentScreen() or screen
    if not valid(destination:frame()) then return end
    return fit(frame, destination:frame())
end)

M.nextScreen = move(function(frame, screen)
    local target = screen:next()
    if not target or target:id() == screen:id() then
        hs.alert.show("Only one display is available")
        return
    end
    local from, to = screen:frame(), target:frame()
    if not valid(to) then
        hs.alert.show("No usable destination display is available")
        return
    end
    -- Keep the same proportion of the destination screen, then clamp a
    -- partially off-screen source window into the destination's usable area.
    return fit(unit(to, (frame.x - from.x) / from.w, (frame.y - from.y) / from.h,
        frame.w / from.w, frame.h / from.h), to)
end)

M.undo = guarded(function()
    local win, id, pid = focused()
    if not win then return end
    local entry = history[id]
    if not entry or entry.win ~= win or entry.pid ~= pid or #entry.steps == 0 then
        history[id] = nil
        hs.alert.show("No window move to undo")
        return
    end
    local step = entry.steps[#entry.steps]
    local screen
    for _, candidate in ipairs(hs.screen.allScreens()) do
        if candidate:getUUID() == step.screen then screen = candidate; break end
    end
    -- A disconnected display must never send a restored window off-screen.
    screen = screen or currentScreen(win)
    if not screen or not valid(screen:frame()) then return end
    win:setFrame(fit(step.frame, screen:frame()), 0)
    table.remove(entry.steps)
    touch(entry)
    if #entry.steps == 0 then history[id] = nil end
end)

return M
