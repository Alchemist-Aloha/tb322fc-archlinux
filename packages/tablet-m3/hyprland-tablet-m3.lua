
-- Tablet M3 (added by the tablet-m3 package; remove this block to use plain Hyprland)
local tablet_config = os.getenv("XDG_CONFIG_HOME") or (os.getenv("HOME") .. "/.config")
local m3_module = tablet_config .. "/quickshell/tablet-m3/hypr/tablet-m3.lua"
local f = io.open(m3_module, "r")
if f then
    f:close()
    dofile(m3_module)
end

-- TB322FC panel: tablet-m3 is laid out for scale 8/3 (3040x1904 landscape -> 1140x714 logical); 120 Hz with VRR.
hl.monitor({ output = "DSI-1", mode = "1904x3040@120", position = "0x0", scale = "2.666667", transform = 1 })
hl.config({ misc = { vrr = 1 } })
