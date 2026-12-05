
-- Tablet M3 (added by the tablet-m3 package; remove this block to use plain Hyprland)
local tablet_config = os.getenv("XDG_CONFIG_HOME") or (os.getenv("HOME") .. "/.config")
local m3_module = tablet_config .. "/quickshell/tablet-m3/hypr/tablet-m3.lua"
local f = io.open(m3_module, "r")
if f then
    f:close()
    dofile(m3_module)
end
