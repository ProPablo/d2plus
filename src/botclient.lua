-- Headless bot client for end-to-end testing:
--     lovec . --bot ALICE [--connect 127.0.0.1] [--port 12345]
-- Joins, starts the game when it's host and the lobby fills, equips its first
-- six items, readies up, buys something affordable in the spoils shop,
-- continues, and quits when the game ends.

local NetClient = require("src.net.client")
local PROTO = require("src.net.protocol")
local SLOTS = require("src.game.slots")

local Bot = {}
Bot.__index = Bot

function Bot.new(o)
    local self = setmetatable({
        name = o.name or ("BOT-" .. tostring(math.random(100, 999))),
        host = o.host or "127.0.0.1",
        port = o.port,
        t = 0,
        net = nil,
        tasks = {},
        connectAttempts = 0,
        nextConnectAt = 0,
        startSent = false,
        actedRound = 0,
        shoppedRound = 0,
        inventory = {},
        scrap = 0,
        quitAt = nil,
    }, Bot)
    math.randomseed(os.time() + (os.clock() * 100000) % 100000)
    self:log("starting, target %s", self.host)
    return self
end

function Bot:log(fmt, ...)
    print(("[bot %s] " .. fmt):format(self.name, ...))
end

function Bot:after(delay, fn)
    self.tasks[#self.tasks + 1] = { at = self.t + delay, fn = fn }
end

function Bot:send(msg)
    if self.net then self.net:send(msg) end
end

function Bot:update(dt)
    self.t = self.t + dt

    if self.quitAt and self.t >= self.quitAt then
        self:log("done, exiting")
        love.event.quit(0)
        return
    end

    if not self.net then
        if self.t >= self.nextConnectAt then
            self.connectAttempts = self.connectAttempts + 1
            local c, err = NetClient.connect(self.host, self.port)
            if c then
                self.net = c
                self:log("connecting, join queued")
                self:send({ cmd = PROTO.C2S.JOIN, name = self.name }) -- flushed on open
            else
                if self.connectAttempts >= 20 then
                    self:log("giving up: %s", tostring(err))
                    love.event.quit(1)
                    return
                end
                self.nextConnectAt = self.t + 1
            end
        end
        return
    end

    local msgs, err = self.net:update()
    for _, m in ipairs(msgs) do
        self:handle(m)
    end
    if err == "closed" then
        if not self.net.wasConnected then
            -- The async connect failed (server not up yet?): retry like a
            -- failed connect, so `server & bots` one-liners keep working.
            if self.connectAttempts >= 20 then
                self:log("giving up: %s", tostring(self.net.failReason))
                love.event.quit(1)
                return
            end
            self:log("connect failed (%s), retrying", tostring(self.net.failReason))
            self.net = nil
            self.nextConnectAt = self.t + 1
            return
        end
        self:log("server closed the connection")
        love.event.quit(0)
        return
    end

    -- Run due scheduled tasks.
    for i = #self.tasks, 1, -1 do
        local task = self.tasks[i]
        if self.t >= task.at then
            table.remove(self.tasks, i)
            task.fn()
        end
    end
end

function Bot:handle(msg)
    local S = PROTO.S2C
    if msg.cmd == S.WELCOME then
        self.id = msg.id
        self.isHost = msg.isHost
        self:log("joined as id %d (host: %s)", msg.id, tostring(msg.isHost))

    elseif msg.cmd == S.LOBBY then
        for _, p in ipairs(msg.players or {}) do
            if p.id == self.id then self.isHost = p.host end
        end
        local n = #(msg.players or {})
        self:log("lobby: %d player(s)", n)
        if self.isHost and n >= 2 and not self.startSent then
            self.startSent = true
            self:after(0.5, function()
                self:log("starting the game")
                self:send({ cmd = PROTO.C2S.START })
            end)
        end

    elseif msg.cmd == S.STATE then
        self.inventory = msg.inventory or {}
        self.scrap = msg.scrap or 0

    elseif msg.cmd == S.DRAFT then
        -- Opening pick: just grab the first offered part.
        local choices = msg.choices or {}
        if #choices > 0 then
            self:log("drafting starting part %s", tostring(choices[1]))
            self:after(0.3, function()
                self:send({ cmd = PROTO.C2S.PICK, index = 1 })
            end)
        end

    elseif msg.cmd == S.PHASE then
        if msg.phase == "design" and self.actedRound < (msg.round or 0) then
            self.actedRound = msg.round
            self:after(0.3, function() self:doDesign() end)
        end

    elseif msg.cmd == S.BATTLE then
        local won = msg.winner == msg.yourSide
        self:log("battle vs %s: %d turns, %s", tostring(msg.opponent),
            #(msg.turns or {}), won and "WON" or "LOST")

    elseif msg.cmd == S.SPOILS then
        if self.shoppedRound < (msg.round or 0) then
            self.shoppedRound = msg.round
            self:after(0.3, function() self:doSpoils(msg) end)
        end

    elseif msg.cmd == S.GAMEOVER then
        self:log("game over, winner: %s%s", tostring(msg.winnerName),
            msg.winnerId == self.id and " (me!)" or "")
        self.quitAt = self.t + 0.8

    elseif msg.cmd == S.ERROR then
        self:log("server error: %s", tostring(msg.msg))
    end
end

function Bot:doDesign()
    local equipped = 0
    for i, slot in ipairs(SLOTS.order) do
        local entry = self.inventory[i]
        if entry then
            self:send({ cmd = PROTO.C2S.EQUIP, slot = slot, uid = entry.uid })
            equipped = equipped + 1
        end
    end
    self:log("equipped %d parts, readying up", equipped)
    self:send({ cmd = PROTO.C2S.READY })
end

function Bot:doSpoils(sp)
    for i, offer in ipairs(sp.shop or {}) do
        if not offer.sold and self.scrap >= offer.cost then
            self:log("buying %s for %d scrap", offer.itemId, offer.cost)
            self:send({ cmd = PROTO.C2S.BUY, index = i })
            break
        end
    end
    self:send({ cmd = PROTO.C2S.CONTINUE })
end

return Bot
