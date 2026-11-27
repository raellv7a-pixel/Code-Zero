local M = {}
local apps, pending = {}, {}
local wanted
local launchTimeout, settleTimeout = 12000, 75

local function later(ms, fn)
    return hl.timer(fn, { type = "oneshot", timeout = ms })
end

local function matches(app, window)
    return window.initial_class == app.windowClass
        and (app.windowTitle == "" or window.initial_title == app.windowTitle)
end

local function workspaceOf(window)
    local workspace = window and window.workspace
    return workspace and workspace.addressable_name
end

local function usable(window)
    return window.mapped and not window.hidden and window.accepts_input
end

local function collectable(window, sourceSpecial)
    local workspace = window.workspace
    return usable(window) and not window.pinned and workspace and (not workspace.special or workspace == sourceSpecial)
end

local function rank(window)
    local history = window.focus_history_id
    return history >= 0 and history or math.huge
end

local function findWindows(app, monitor)
    local exists, best, bestLocal
    for _, window in ipairs(hl.get_windows({ mapped = true })) do
        if matches(app, window) then
            exists = true
            if workspaceOf(window) == app.address then
                return true, true, nil
            end
            -- A scratchpad or another managed workspace is not a source of windows.
            if collectable(window) then
                local here = window.monitor == monitor
                if not best or (here and not bestLocal) or (here == bestLocal and rank(window) < rank(best)) then
                    best, bestLocal = window, here
                end
            end
        end
    end
    return exists, false, best
end

local function focusWorkspace(workspace)
    if not workspace then return end
    local best
    for _, window in ipairs(workspace:get_windows()) do
        if usable(window) and (not best or rank(window) < rank(best)) then
            best = window
        end
    end
    if best and not best.active then
        hl.dispatch(hl.dsp.focus({ window = best }))
    end
end

local function show(app, monitor)
    if not monitor.enabled or monitor.is_mirror or not monitor.active_workspace then return end
    local workspace = hl.get_workspace(app.address)
    if not workspace or monitor.active_special_workspace == workspace then return end
    -- The v0.57.2 toggle uses the focused monitor. After an async launch we can
    -- still show on the original output without pulling focus off a new one.
    if monitor == hl.get_active_monitor() then
        hl.dispatch(hl.dsp.workspace.toggle_special(app.special))
        -- A newly mapped hidden workspace has no remembered focused window.
        -- Without an explicit focus the compositor falls back to the pointer.
        focusWorkspace(workspace)
    else
        monitor:set_special_workspace(workspace)
    end
end

local function collect(app, window)
    hl.dispatch(hl.dsp.window.move({ workspace = app.address, window = window, follow = false }))
    if workspaceOf(window) ~= app.address then return false end
    if app.floating then
        hl.dispatch(hl.dsp.window.float({ window = window, action = "on" }))
        if app.width > 0 or app.height > 0 then
            local size = window.size
            hl.dispatch(hl.dsp.window.resize({ window = window,
                x = app.width > 0 and app.width or size.x,
                y = app.height > 0 and app.height or size.y }))
        end
        hl.dispatch(hl.dsp.window.center({ window = window }))
    end
    return true
end

local function complete(app, launch)
    if pending[app] ~= launch then return end
    pending[app] = nil
    local windows = launch.windows
    launch.windows, launch.settle = nil, nil
    local request = wanted and wanted.app == app and wanted
    if request then
        wanted = nil
        if request.monitor.active_special_workspace ~= request.overlay then request = nil end
    end
    if not request and not launch.background then return end

    for _, window in ipairs(windows) do
        if window.mapped and workspaceOf(window) == app.address then
            if request then show(app, request.monitor) end
            return
        end
    end
    -- window.open runs after static placement in v0.57.2. When routing was
    -- enabled, placement outside our workspace is authoritative (e.g. user.lua).
    if app.route then return end
    local best
    for _, window in ipairs(windows) do
        -- Only a new map can be collected from the active overlay it inherited
        -- at launch. Already stashed windows and other placements stay put.
        if collectable(window, launch.sourceSpecial) and (not best or rank(window) < rank(best)) then
            best = window
        end
    end
    if best and collect(app, best) and request then show(app, request.monitor) end
end

local function onWindowOpen(window)
    for app, launch in pairs(pending) do
        if matches(app, window) then
            launch.windows[#launch.windows + 1] = window
            if launch.settle then
                launch.settle:set_timeout(settleTimeout)
            else
                launch.settle = later(settleTimeout, function() complete(app, launch) end)
            end
        end
    end
end

local function start(app, background)
    local monitor = hl.get_active_monitor()
    local launch = { windows = {}, background = background, sourceSpecial = monitor and monitor.active_special_workspace }
    pending[app] = launch
    -- Leave one-shots armed so Hyprland releases the callbacks on expiry. The
    -- identity check makes a completed or superseded launch's deadline inert.
    later(launchTimeout, function() complete(app, launch) end)
    local desktopID = "'" .. app.desktopId:gsub("'", "'\\''") .. "'"
    local command = "gtk-launch -- " .. desktopID
    hl.exec_cmd(command, not app.route and { no_initial_focus = true } or nil)
end

function M.toggle(id)
    local app, monitor = apps[id], hl.get_active_monitor()
    if not app or not monitor then return end
    local previous = wanted
    wanted = nil
    local special = monitor.active_special_workspace
    if special and special.addressable_name == app.address then
        hl.dispatch(hl.dsp.workspace.toggle_special(app.special))
        if not monitor.active_special_workspace then focusWorkspace(monitor.active_workspace) end
    elseif pending[app] and previous and previous.app == app and previous.monitor == monitor then
        -- Coalesce repeated presses while the first window is still mapping.
        wanted = previous
    else
        local exists, owned, ordinary = findWindows(app, monitor)
        if owned then
            show(app, monitor)
        elseif ordinary and collect(app, ordinary) then
            show(app, monitor)
        elseif pending[app] or not exists then
            wanted = { app = app, monitor = monitor, overlay = special }
            if not pending[app] then start(app, false) end
        end
    end
end

function M.suspend(id)
    local app = apps[id]
    if not app then return end
    -- Chord-wide hl.unbind would also delete the user's winning registration.
    for _, bind in ipairs(app.binds) do bind:remove() end
    app.binds = {}
    if wanted and wanted.app == app then wanted = nil end
end

function M.configure(entries)
    local autostarts, hasBinds = {}, false
    for _, app in ipairs(entries) do
        if app.enabled ~= false then
            app.special = "ryoku-quick-" .. app.id
            app.address = "special:" .. app.special
            app.windowTitle = app.windowTitle or ""
            app.width, app.height = app.width or 0, app.height or 0
            app.binds = {}
            apps[app.id] = app
            if app.route then
                local match = { initial_class = app.matchClass }
                if app.matchTitle and app.matchTitle ~= "" then match.initial_title = app.matchTitle end
                local rule = { name = app.special, match = match, workspace = app.address .. " silent" }
                if app.floating then
                    rule.float, rule.center = true, true
                    if app.width > 0 or app.height > 0 then
                        rule.size = { app.width > 0 and app.width or "window_w", app.height > 0 and app.height or "window_h" }
                    end
                end
                hl.window_rule(rule)
            end
            for _, chord in ipairs(app.chords) do
                local bind = hl.bind(chord, function() M.toggle(app.id) end, { description = "Quick Apps: " .. app.id })
                if bind then
                    app.binds[#app.binds + 1] = bind
                    hasBinds = true
                end
            end
            if app.autostart then autostarts[#autostarts + 1] = app end
        end
    end

    if next(apps) then hl.on("window.open", onWindowOpen) end
    if #autostarts > 0 then
        hl.on("hyprland.start", function()
            local monitor = hl.get_active_monitor()
            for _, app in ipairs(autostarts) do
                if not pending[app] and not findWindows(app, monitor) then start(app, true) end
            end
        end)
    end
    if hasBinds then
        hl.on("config.reloaded", function()
            -- On the initial load config.reloaded precedes the IPC socket. Run
            -- on the event loop rather than starting the provider during parsing.
            later(1, function() hl.exec_cmd("ryoku-wm-hyprland quick-apps reconcile") end)
        end)
    end
end

return M
