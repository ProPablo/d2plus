-- MECH AUTOBATTLER (project d2plus)
-- Entry point for every process kind:
--   lovec .                     GUI client
--   lovec . --server [--port n] dedicated headless server (composable; will be
--                               spawnable as a host sidecar later)
--   lovec . --bot NAME          headless bot client (testing)
--   lovec . --selftest          run unit tests and exit
--   lovec . --preview STATE     boot a screen with mock data, save screenshot
--   lovec . --connect IP        client, auto-connect on boot
--   --dev                       with --server: every player starts with one of
--                               every item and a pile of scrap (prototyping).
--                               With --preview: the mock inventory holds all items.
--
-- Convention note: a handful of documented globals (GD, NET, MACHINE, FONTS,
-- ARGS) are shared with the state files, same spirit as the previous jam but
-- kept to a short list.

local MODE = "client"
local T = 0
local toasts = {}
local previewShotAt, previewQuitAt

local SERVER, BOT -- headless mode drivers
local LOCALSRV    -- in-process server when the player clicks HOST LOCAL GAME

local function parseArgs(args)
    local out = { port = nil }
    local i = 1
    while i <= #args do
        local a = args[i]
        if a == "--server" then
            out.server = true
        elseif a == "--bot" then
            out.bot = true
            if args[i + 1] and not tostring(args[i + 1]):match("^%-%-") then
                i = i + 1
                out.botName = args[i]
            end
        elseif a == "--selftest" then
            out.selftest = true
        elseif a == "--dev" then
            out.dev = true
        elseif a == "--preview" then
            i = i + 1
            out.preview = args[i] or "design"
        elseif a == "--connect" then
            i = i + 1
            out.connect = args[i]
        elseif a == "--name" then
            i = i + 1
            out.name = args[i]
        elseif a == "--port" then
            i = i + 1
            out.port = tonumber(args[i])
        end
        i = i + 1
    end
    return out
end

------------------------------------------------------------------ client data

-- Client-side mirror of the player's private server state.
local function freshGameData()
    return {
        playerId = nil, isHost = false, name = "",
        players = {},                 -- lobby roster
        phase = "menu", round = 0,
        readyCount = 0, total = 0, pickedCount = 0,
        scrap = 0, health = 0,
        inventory = {},               -- [{uid, itemId}]
        loadout = {},                 -- slot -> uid
        draft = nil,                  -- starting-item choices { choices, round }
        lastSpoils = nil, gameover = nil, pendingGameover = false,
    }
end

function _G.resetGameData()
    GD = freshGameData()
end

function _G.toast(text, color)
    toasts[#toasts + 1] = { text = text, age = 0, color = color }
    print("[toast] " .. text)
end

function _G.netSend(msg)
    if NET then NET:send(msg) end
end

function _G.disconnectToMenu(message)
    if NET then NET:close() end
    NET = nil
    resetGameData()
    MACHINE:transitionTo("menu", message)
end

-- Spin up (or reuse) an in-process server — the "host as sidecar" from the
-- README roadmap. One click hosts and plays: no second terminal. The server
-- lives until the process quits, so leaving to the menu and rejoining (or a
-- LAN friend connecting to your IP) keeps working.
-- Returns ok, portOrError.
function _G.startLocalServer()
    if LOCALSRV then return true, LOCALSRV.port end
    local ok, ret = pcall(function()
        local Server = require("server.init")
        return Server.new(ARGS.port, { dev = ARGS.dev })
    end)
    if not ok then
        return nil, tostring(ret)
    end
    LOCALSRV = ret
    toast(("Hosting a local server on port %d"):format(LOCALSRV.port))
    return true, LOCALSRV.port
end

------------------------------------------------------------------ net dispatch

local PROTO

local function handleNet(msg)
    local S = PROTO.S2C
    local cmd = msg.cmd

    if cmd == S.PING then
        return -- keepalive, nothing to do

    elseif cmd == S.WELCOME then
        GD.playerId = msg.id
        GD.isHost = msg.isHost
        if MACHINE.currentName == "menu" then
            MACHINE:transitionTo("lobby")
        end

    elseif cmd == S.BUSY then
        -- Join refused (mid-game or full). The menu's server scan reacts by
        -- moving on to the next public server.
        if MACHINE.currentName == "menu" then
            MACHINE:emit("serverBusy", msg)
        else
            disconnectToMenu("Server is busy.")
        end

    elseif cmd == S.LOBBY then
        GD.players = msg.players or {}
        for _, p in ipairs(GD.players) do
            if p.id == GD.playerId then GD.isHost = p.host end
        end

    elseif cmd == S.STATE then
        GD.scrap = msg.scrap
        GD.health = msg.health
        GD.round = msg.round
        GD.inventory = msg.inventory or {}
        GD.loadout = msg.loadout or {}

    elseif cmd == S.DRAFT then
        GD.draft = { choices = msg.choices or {}, round = msg.round }
        if MACHINE.currentName ~= "draft" then
            MACHINE:transitionTo("draft")
        end

    elseif cmd == S.PHASE then
        GD.phase = msg.phase
        GD.round = msg.round
        GD.readyCount = msg.readyCount or 0
        GD.total = msg.total or 0
        GD.pickedCount = msg.pickedCount or 0
        if msg.phase == "draft" and MACHINE.currentName ~= "draft" then
            MACHINE:transitionTo("draft")
        elseif msg.phase == "design" and MACHINE.currentName ~= "design" then
            MACHINE:transitionTo("design")
        end

    elseif cmd == S.BATTLE then
        MACHINE:transitionTo("battle", msg)

    elseif cmd == S.SPOILS then
        GD.lastSpoils = msg
        -- Battle screen transitions here itself once the script finishes.
        -- A bye (no battle this round) jumps straight from design to spoils.
        if MACHINE.currentName == "design" then
            MACHINE:transitionTo("spoils")
        end

    elseif cmd == S.GAMEOVER then
        GD.gameover = msg
        if MACHINE.currentName == "battle" then
            GD.pendingGameover = true  -- let the fight play out first
        else
            MACHINE:transitionTo("gameover")
        end

    elseif cmd == S.LEFT then
        toast((msg.name or "someone") .. " left the game")

    elseif cmd == S.ERROR then
        toast("Server: " .. tostring(msg.msg), { 0.95, 0.5, 0.4 })
    end
end

------------------------------------------------------------------ preview mode

-- Boot straight into a screen with fabricated data and capture a screenshot
-- into the LÖVE save directory. Purely a dev tool.
local function setupPreview(which)
    local ITEMS = require("src.data.items")
    local SIM = require("src.game.battle_sim")

    resetGameData()
    GD.playerId = 1
    GD.name = "PILOT-042"
    GD.isHost = true
    GD.players = {
        { id = 1, name = "PILOT-042", host = true },
        { id = 2, name = "RUSTBUCKET", host = false },
    }
    GD.scrap, GD.health, GD.round = 420, 100, 1

    math.randomseed(20260705)
    local uid = 0
    local function inv(itemId)
        uid = uid + 1
        GD.inventory[#GD.inventory + 1] = { uid = uid, itemId = itemId }
        return uid
    end
    if ARGS.dev then
        for _, it in ipairs(ITEMS.list) do inv(it.id) end
    else
        for _, id in ipairs(ITEMS.starterInventory()) do inv(id) end
        inv("light_cannon"); inv("assault_armor"); inv("inflatable_decoy")
    end

    GD.loadout = {
        head = 1, torso = 7, arm_l = 2, leg_l = 4, leg_r = 8,
        -- arm_r intentionally left empty to show the ghost slot
    }

    local function fullLoadout(ids)
        local SLOTSDEF = require("src.game.slots")
        local out = {}
        for i, slot in ipairs(SLOTSDEF.order) do
            local def = ITEMS.byId[ids[i]]
            out[slot] = { itemId = def.id, attack = def.attack, aggro = def.aggro, maxHp = def.health }
        end
        return out
    end

    if which == "battle" then
        local la = fullLoadout({ "spoon", "backup_generator", "butter_knife", "light_cannon", "food_cloche", "aaa_battery" })
        local lb = fullLoadout({ "fork", "assault_armor", "shrapnel_cannon", "auto_barrier", "cloaking_device", "inflatable_decoy" })
        local r = SIM.simulate(la, lb)
        MACHINE:transitionTo("battle", {
            round = 1, yourSide = "A", opponent = "RUSTBUCKET",
            a = { name = "PILOT-042", loadout = la },
            b = { name = "RUSTBUCKET", loadout = lb },
            turns = r.turns, winner = r.winner, first = r.first,
        })
        -- Park the cursor on the enemy torso so the screenshot exercises the
        -- part-inspection tooltip.
        love.mouse.setPosition(950, 355)
        previewShotAt = 3.2
    elseif which == "spoils" then
        GD.lastSpoils = {
            round = 1, scrapEarned = 75, damageTaken = 0,
            health = 100, scrap = 495,
            shop = ITEMS.rollShop(2, 4), bye = false,
        }
        MACHINE:transitionTo("spoils")
        -- Park the cursor over the first shop card so the screenshot shows
        -- the new item-description tooltip.
        love.mouse.setPosition(277, 400)
        previewShotAt = 0.8
    elseif which == "menu" then
        MACHINE:transitionTo("menu")
        previewShotAt = 0.8
    elseif which == "lobby" then
        MACHINE:transitionTo("lobby")
        previewShotAt = 0.8
    elseif which == "draft" then
        GD.draft = { choices = { "butter_knife", "food_cloche", "fork" }, round = 1 }
        GD.pickedCount, GD.total = 0, 2
        MACHINE:transitionTo("draft")
        previewShotAt = 0.8
    else
        MACHINE:transitionTo("design")
        previewShotAt = 1.1
    end
end

------------------------------------------------------------------ love.load

function love.load(args)
    io.stdout:setvbuf("line") -- keep logs live when stdout is redirected
    ARGS = parseArgs(args or {})

    if ARGS.selftest then
        MODE = "selftest"
        local ok = require("src.selftest").run()
        love.event.quit(ok and 0 or 1)
        return
    end

    if ARGS.server then
        MODE = "server"
        local Server = require("server.init")
        SERVER = Server.new(ARGS.port, { dev = ARGS.dev })
        return
    end

    if ARGS.bot then
        MODE = "bot"
        local Bot = require("src.botclient")
        BOT = Bot.new({
            name = ARGS.botName or ARGS.name,
            host = ARGS.connect or "127.0.0.1",
            port = ARGS.port,
        })
        return
    end

    -- ------------------------------------------------ GUI client
    -- The browser build differs in a few UI spots (no quit, matchmaking
    -- instead of a raw address field); states check this global.
    IS_WEB = (love.system and love.system.getOS() == "Web") or false

    love.graphics.setDefaultFilter("linear", "linear")
    FONTS = {
        small = love.graphics.newFont(13),
        med   = love.graphics.newFont(17),
        big   = love.graphics.newFont(26),
        huge  = love.graphics.newFont(44),
    }

    PROTO = require("src.net.protocol")
    resetGameData()

    local sm = require("src.statemachine")
    MACHINE = sm.StateMachine.new()
    MACHINE:addState("menu", require("src.states.menu"))
    MACHINE:addState("lobby", require("src.states.lobby"))
    MACHINE:addState("draft", require("src.states.draft"))
    MACHINE:addState("design", require("src.states.design"))
    MACHINE:addState("battle", require("src.states.battle"))
    MACHINE:addState("spoils", require("src.states.spoils"))
    MACHINE:addState("gameover", require("src.states.gameover"))

    if ARGS.preview then
        setupPreview(ARGS.preview)
    else
        MACHINE:transitionTo("menu")
    end
end

------------------------------------------------------------------ love.update

function love.update(dt)
    T = T + dt

    if MODE == "server" then
        SERVER:update(dt)
        return
    elseif MODE == "bot" then
        BOT:update(dt)
        return
    elseif MODE == "selftest" then
        return
    end

    -- Pump the sidecar server first so its replies are readable this frame.
    if LOCALSRV then LOCALSRV:update(dt) end

    if NET then
        local msgs, err = NET:update()
        for _, m in ipairs(msgs) do
            handleNet(m)
        end
        if err == "closed" then
            GD.lastNetError = NET.failReason or "connection closed"
            NET:close()
            NET = nil
            if MACHINE.currentName ~= "menu" and MACHINE.currentName ~= "gameover" then
                disconnectToMenu("Connection to server lost.")
            elseif MACHINE.currentName ~= "menu" then
                toast("Connection to server lost.", { 0.95, 0.5, 0.4 })
            end
            -- In the menu the scan/status line reports it; no toast spam.
        end
    end

    MACHINE:update(dt)

    for i = #toasts, 1, -1 do
        toasts[i].age = toasts[i].age + dt
        if toasts[i].age > 4 then table.remove(toasts, i) end
    end

    -- Preview screenshots (dev tool).
    if previewShotAt and T >= previewShotAt then
        local name = "preview_" .. ARGS.preview .. ".png"
        love.graphics.captureScreenshot(name)
        print("[preview] captured " .. name .. " -> " .. love.filesystem.getSaveDirectory())
        previewShotAt = nil
        previewQuitAt = T + 0.4
    end
    if previewQuitAt and T >= previewQuitAt then
        love.event.quit(0)
    end
end

------------------------------------------------------------------ love.draw

function love.draw()
    if MODE ~= "client" then return end

    local UTIL = require("src.util")
    UTIL.drawBackground(T)
    MACHINE:draw()

    -- Toasts, top-centre.
    local w = love.graphics.getWidth()
    for i, t in ipairs(toasts) do
        local alpha = t.age > 3 and (4 - t.age) or 1
        local y = 12 + (i - 1) * 30
        love.graphics.setFont(FONTS.med)
        local tw = FONTS.med:getWidth(t.text) + 24
        love.graphics.setColor(0.05, 0.05, 0.08, 0.85 * alpha)
        love.graphics.rectangle("fill", (w - tw) / 2, y, tw, 26, 6, 6)
        local c = t.color or { 0.9, 0.9, 0.95 }
        love.graphics.setColor(c[1], c[2], c[3], alpha)
        love.graphics.printf(t.text, 0, y + 3, w, "center")
    end
    love.graphics.setColor(1, 1, 1)
end

------------------------------------------------------------------ input

function love.mousepressed(x, y, btn)
    if MODE == "client" then MACHINE:emit("mousepressed", x, y, btn) end
end

function love.mousereleased(x, y, btn)
    if MODE == "client" then MACHINE:emit("mousereleased", x, y, btn) end
end

function love.keypressed(key)
    if MODE == "client" then MACHINE:emit("keypressed", key) end
end

function love.wheelmoved(dx, dy)
    if MODE == "client" then MACHINE:emit("wheelmoved", dx, dy) end
end

function love.textinput(t)
    if MODE == "client" then MACHINE:emit("textinput", t) end
end

function love.quit()
    if NET then NET:close() end
end
