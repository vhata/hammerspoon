-- Quiet, wall-clock sessions. Only the active session owns a timer, menu
-- item and (optionally) its own bounded caffeinate process.
local M = {}
local session = nil
local keepAwake = false
local notification = nil

local function remaining(s)
    return math.max(0, math.ceil(s.deadline - hs.timer.secondsSinceEpoch()))
end

local function clock(seconds)
    return string.format("%02d:%02d", math.floor(seconds / 60), seconds % 60)
end

local function stopAwake(s)
    local task = s.awakeTask
    s.awakeTask = nil
    if task then
        task:setCallback(nil)
        if task:isRunning() then task:terminate() end
    end
end

local function stop(s)
    if session ~= s then return end
    session = nil
    if s.timer then s.timer:stop() end
    if s.menu then s.menu:delete() end
    stopAwake(s)
end

local function update(s)
    if session ~= s then return end
    local seconds = remaining(s)
    if seconds == 0 then
        stop(s)
        notification = hs.notify.new({
            title = s.label .. " complete",
            informativeText = s.label == "Break" and "Ready when you are." or "Time for a breather.",
            withdrawAfter = 30,
        }):send()
        return
    end
    s.menu:setTitle(s.label .. " " .. clock(seconds) .. (s.awakeTask and " ☕" or ""))
    s.menu:setTooltip(s.label .. " session • " .. clock(seconds) .. " remaining")
end

local function startAwake(s)
    local seconds = remaining(s)
    if not keepAwake or seconds == 0 or s.awakeTask then return end
    -- An independent assertion preserves other modules' and apps' settings.
    -- -t bounds the assertion, -w releases it if Hammerspoon exits, and
    -- hs.task's Lua teardown terminates the child on config reload.
    -- Only idle system sleep is prevented; display sleep and lid behavior
    -- stay under macOS control.
    local task
    task = hs.task.new("/usr/bin/caffeinate", function()
        if session ~= s or s.awakeTask ~= task then return end
        s.awakeTask = nil
        if remaining(s) > 0 then
            keepAwake = false
            hs.alert.show("Keep awake ended; the session timer is still running")
        end
        update(s)
    end, { "-i", "-t", tostring(seconds), "-w", tostring(hs.processInfo.processID) })
    if task and task:start() then
        s.awakeTask = task
    else
        keepAwake = false
        hs.alert.show("Could not keep awake; the session timer is still running")
    end
end

-- Starting another session replaces the current one. Five minutes is the
-- short break preset; other durations are focus sessions (1–180 minutes).
function M.start(minutes)
    if type(minutes) ~= "number" or minutes ~= minutes or minutes < 1
        or minutes > 180 or minutes % 1 ~= 0 then
        hs.alert.show("Choose a whole number of minutes from 1 to 180")
        return
    end
    -- Allocate first so a failed menu creation does not lose a running timer.
    local menu = hs.menubar.new()
    if not menu then
        hs.alert.show("Could not create the session countdown")
        return
    end
    if session then stop(session) end
    if notification then notification:withdraw(); notification = nil end
    local s = {
        deadline = hs.timer.secondsSinceEpoch() + minutes * 60,
        label = minutes == 5 and "Break" or "Focus",
        menu = menu,
    }
    session = s
    menu:setMenu(function()
        return {
            { title = s.label .. " • " .. clock(remaining(s)) .. " remaining", disabled = true },
            { title = "-" },
            { title = "Start 25-minute focus", fn = function() M.start(25) end },
            { title = "Start 50-minute focus", fn = function() M.start(50) end },
            { title = "Start 5-minute break", fn = function() M.start(5) end },
            { title = "-" },
            { title = "Keep awake during sessions", checked = keepAwake, fn = M.toggleAwake },
            { title = "Cancel session", fn = M.cancel },
        }
    end)
    startAwake(s)
    update(s)
    s.timer = hs.timer.doEvery(1, function() update(s) end)
end

function M.cancel()
    if not session then
        hs.alert.show("No active session")
        return
    end
    stop(session)
    hs.alert.show("Session cancelled")
end

function M.toggleAwake()
    -- Settle an elapsed timer before changing the next session's preference.
    if session then update(session) end
    keepAwake = not keepAwake
    if session then
        if keepAwake then startAwake(session) else stopAwake(session) end
        update(session)
    end
    hs.alert.show("Keep awake during sessions: " .. (keepAwake and "on" or "off"))
end

function M.status()
    if session then update(session) end
    if session then
        hs.alert.show(session.label .. ": " .. clock(remaining(session)) .. " remaining"
            .. (session.awakeTask and " • keeping awake" or ""))
    else
        hs.alert.show("No active session • keep awake " .. (keepAwake and "on for next session" or "off"))
    end
end

return M
