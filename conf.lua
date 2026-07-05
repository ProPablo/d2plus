function love.conf(t)
    t.identity = "d2plus"

    -- Headless modes get no window (server / bot / selftest).
    -- love.conf has no args param, but the global `arg` table is available.
    local headless = false
    if arg then
        for _, a in ipairs(arg) do
            if a == "--server" or a == "--bot" or a == "--selftest" then
                headless = true
            end
        end
    end

    if headless then
        t.window = false
        t.modules.audio = false
        t.modules.joystick = false
        t.modules.touch = false
    else
        t.window.title = "MECH AUTOBATTLER"
        t.window.width = 1280
        t.window.height = 720
        t.window.vsync = 1
        t.modules.joystick = false
    end
end
