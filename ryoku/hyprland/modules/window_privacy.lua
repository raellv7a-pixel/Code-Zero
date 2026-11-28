-- Provider-owned state lives outside the shipped Hyprland tree. Load it before
-- user.lua so manual rules still win; removing a managed rule never emits a
-- no_screen_share=false that would undo an existing manual exclusion.
local config_home = os.getenv("XDG_CONFIG_HOME")
if not config_home or config_home == "" then
    config_home = (os.getenv("HOME") or "") .. "/.config"
end
local path = config_home .. "/ryoku/hypr-window-privacy.lua"
local file = io.open(path, "r")
if not file then
    return { revision = "ryoku-window-privacy-v1:empty" }
end
file:close()
return { revision = assert(loadfile(path))() }
