-- Authoritative game logic: lobby -> design -> battle -> spoils -> ... loop.
-- Pure Lua, no love.* dependencies. Transport is injected (server/init.lua).
--
-- Flow (current scope, per the concept summary):
--  * Lobby: first client to join is host. Host can START with >= MIN_PLAYERS.
--  * Design: players equip items into the 6 part slots, then READY up.
--  * Battle: players are paired at random (FTL-style enemy selection comes
--    later). The whole fight is simulated up front and the script sent to both
--    combatants. Loser's core takes damage; both sides earn scrap (winner more).
--  * Spoils: per-player shop rolled from the item pool; BUY then CONTINUE.
--  * A player at 0 core health is eliminated; last mech standing wins.

local ITEMS = require("src.data.items")
local SLOTS = require("src.game.slots")
local SIM = require("src.game.battle_sim")
local P = require("src.net.protocol")

local GameServer = {}
GameServer.__index = GameServer

local CONFIG = {
    MIN_PLAYERS   = 2,
    MAX_PLAYERS   = 8,   -- lobby seats (humans + bots)
    DRAFT_SIZE    = 3,   -- starting-item choices offered at game start
    START_SCRAP   = 100,
    DEV_SCRAP     = 9999, -- starting scrap in dev mode
    START_HEALTH  = 100,
    SHOP_SIZE     = 4,
    UBI_SCRAP     = 40,  -- everyone earns scrap each round ("universal basic income")
    WIN_BONUS     = 20,  -- winner extra, plus per surviving part
    WIN_PER_PART  = 5,
    CORE_DMG_BASE = 15,  -- loser core damage, plus per surviving winner part
    CORE_DMG_PER_PART = 3,
    BYE_SCRAP     = 50,  -- odd player out sits the round and gets paid
}

local BOT_NAMES = {
    "RUSTBUCKET", "TIN-CAN", "GEARBOX", "SPROCKET",
    "OILSPILL", "BUCKETHEAD", "SCRAP-JACK", "COGSWORTH",
}

local function log(fmt, ...)
    print(("[game] " .. fmt):format(...))
end

function GameServer.new(net, opts)
    math.randomseed(os.time())
    local dev = opts and opts.dev or false
    if dev then
        log("DEV MODE: players start with every item and %d scrap", CONFIG.DEV_SCRAP)
    end
    return setmetatable({
        net = net,
        dev = dev,
        phase = "lobby",
        round = 0,
        players = {},  -- clientId -> player (bots use negative ids)
        joinOrder = {},
        nextBotId = 0,
    }, GameServer)
end

------------------------------------------------------------------ helpers

local function sanitizeName(name)
    name = tostring(name or ""):gsub("[%c]", ""):sub(1, 16)
    if name == "" then name = "PILOT" end
    return name
end

-- Players still in the fight: joined the game, connected, core intact.
function GameServer:activePlayers()
    local out = {}
    for _, id in ipairs(self.joinOrder) do
        local p = self.players[id]
        if p and p.connected and p.health > 0 then
            out[#out + 1] = p
        end
    end
    return out
end

-- The host is the first connected human; bots never host.
function GameServer:hostPlayer()
    for _, id in ipairs(self.joinOrder) do
        local p = self.players[id]
        if p and p.connected and not p.isBot then return p end
    end
end

function GameServer:humanCount()
    local n = 0
    for _, p in pairs(self.players) do
        if p.connected and not p.isBot then n = n + 1 end
    end
    return n
end

function GameServer:seatCount()
    local n = 0
    for _, p in pairs(self.players) do
        if p.connected then n = n + 1 end
    end
    return n
end

function GameServer:lobbyList()
    local host = self:hostPlayer()
    local list = {}
    for _, id in ipairs(self.joinOrder) do
        local p = self.players[id]
        if p and p.connected then
            list[#list + 1] = { id = p.id, name = p.name,
                host = (p == host), bot = p.isBot or nil }
        end
    end
    return list
end

function GameServer:broadcastLobby()
    self.net:broadcast({ cmd = P.S2C.LOBBY, players = self:lobbyList() })
end

function GameServer:sendState(p)
    local inv = {}
    for _, entry in ipairs(p.inventory) do
        inv[#inv + 1] = { uid = entry.uid, itemId = entry.itemId }
    end
    self.net:sendTo(p.id, {
        cmd = P.S2C.STATE,
        scrap = p.scrap, health = p.health, round = self.round,
        inventory = inv, loadout = p.loadout,
    })
end

function GameServer:broadcastPhase()
    local active = self:activePlayers()
    local ready, picked = 0, 0
    for _, p in ipairs(active) do
        if p.ready then ready = ready + 1 end
        if p.picked then picked = picked + 1 end
    end
    self.net:broadcast({
        cmd = P.S2C.PHASE, phase = self.phase, round = self.round,
        readyCount = ready, total = #active, pickedCount = picked,
    })
end

function GameServer:sendError(id, msg)
    self.net:sendTo(id, { cmd = P.S2C.ERROR, msg = msg })
end

function GameServer:addItem(p, itemId)
    p.nextUid = p.nextUid + 1
    p.inventory[#p.inventory + 1] = { uid = p.nextUid, itemId = itemId }
end

function GameServer:findInventory(p, uid)
    for _, entry in ipairs(p.inventory) do
        if entry.uid == uid then return entry end
    end
end

------------------------------------------------------------------ handlers

function GameServer:onMessage(id, msg)
    local cmd = msg.cmd
    if cmd == P.C2S.JOIN then
        self:handleJoin(id, msg)
        return
    end
    local p = self.players[id]
    if not p then
        self:sendError(id, "join first")
        return
    end
    if cmd == P.C2S.START then
        self:handleStart(p)
    elseif cmd == P.C2S.ADD_BOT then
        self:handleAddBot(p)
    elseif cmd == P.C2S.KICK then
        self:handleKick(p, msg)
    elseif cmd == P.C2S.PICK then
        self:handlePick(p, msg)
    elseif cmd == P.C2S.EQUIP then
        self:handleEquip(p, msg)
    elseif cmd == P.C2S.UNEQUIP then
        self:handleUnequip(p, msg)
    elseif cmd == P.C2S.READY then
        self:handleReady(p)
    elseif cmd == P.C2S.BUY then
        self:handleBuy(p, msg)
    elseif cmd == P.C2S.CONTINUE then
        self:handleContinue(p)
    else
        self:sendError(id, "unknown command: " .. tostring(cmd))
    end
end

function GameServer:newPlayer(id, name, isBot)
    return {
        id = id, name = sanitizeName(name), connected = true, isBot = isBot,
        scrap = 0, health = CONFIG.START_HEALTH,
        inventory = {}, nextUid = 0, loadout = {},
        ready = false, continued = false, shop = nil, lastSpoils = nil,
        picked = false, draft = nil,
    }
end

function GameServer:handleJoin(id, msg)
    -- A structured refusal, so the browser client can walk on to the next
    -- public server instead of parsing error strings.
    if self.phase ~= "lobby" then
        self.net:sendTo(id, { cmd = P.S2C.BUSY, reason = "in_game" })
        return
    end
    if self:seatCount() >= CONFIG.MAX_PLAYERS then
        self.net:sendTo(id, { cmd = P.S2C.BUSY, reason = "full" })
        return
    end
    if self.players[id] then
        self:sendError(id, "already joined")
        return
    end
    local p = self:newPlayer(id, msg.name, false)
    self.players[id] = p
    self.joinOrder[#self.joinOrder + 1] = id
    log("player '%s' joined as client %d", p.name, id)
    self.net:sendTo(id, {
        cmd = P.S2C.WELCOME, id = id,
        isHost = (self:hostPlayer() == p),
    })
    self:broadcastLobby()
end

function GameServer:handleAddBot(p)
    if self.phase ~= "lobby" then return end
    if self:hostPlayer() ~= p then
        self:sendError(p.id, "only the host can add bots")
        return
    end
    if self:seatCount() >= CONFIG.MAX_PLAYERS then
        self:sendError(p.id, "the hangar is full")
        return
    end
    self.nextBotId = self.nextBotId - 1
    local id = self.nextBotId -- negative: can never collide with a socket id
    local taken = {}
    for _, pl in pairs(self.players) do taken[pl.name] = true end
    local name
    for _, candidate in ipairs(BOT_NAMES) do
        if not taken[candidate] then name = candidate break end
    end
    name = name or ("BOT-" .. tostring(-id))
    local bot = self:newPlayer(id, name, true)
    self.players[id] = bot
    self.joinOrder[#self.joinOrder + 1] = id
    log("host '%s' added bot '%s'", p.name, bot.name)
    self:broadcastLobby()
end

function GameServer:handleKick(p, msg)
    if self.phase ~= "lobby" then return end
    if self:hostPlayer() ~= p then
        self:sendError(p.id, "only the host can kick")
        return
    end
    local target = self.players[tonumber(msg.id)]
    if not target or not target.isBot then
        self:sendError(p.id, "can only kick bots")
        return
    end
    self.players[target.id] = nil
    for i, jid in ipairs(self.joinOrder) do
        if jid == target.id then table.remove(self.joinOrder, i) break end
    end
    log("host '%s' kicked bot '%s'", p.name, target.name)
    self:broadcastLobby()
end

function GameServer:handleStart(p)
    if self.phase ~= "lobby" then return end
    if self:hostPlayer() ~= p then
        self:sendError(p.id, "only the host can start")
        return
    end
    local active = self:activePlayers()
    if #active < CONFIG.MIN_PLAYERS then
        self:sendError(p.id, ("need at least %d players"):format(CONFIG.MIN_PLAYERS))
        return
    end
    log("host '%s' started the game with %d players", p.name, #active)
    for _, pl in ipairs(active) do
        pl.scrap = self.dev and CONFIG.DEV_SCRAP or CONFIG.START_SCRAP
        pl.health = CONFIG.START_HEALTH
        pl.inventory = {}
        pl.nextUid = 0
        pl.loadout = {}
        pl.picked = false
        pl.draft = nil
        if self.dev then
            -- Dev mode: one of everything, for prototyping builds — no draft.
            for _, it in ipairs(ITEMS.list) do
                self:addItem(pl, it.id)
            end
        end
        -- Non-dev: players own nothing yet. They draft one starting part in
        -- enterDraft() — a real from-scratch opening decision.
    end
    self.round = 1
    if self.dev then
        self:enterDesign()
    else
        self:enterDraft()
    end
end

------------------------------------------------------------------ draft

function GameServer:enterDraft()
    self.phase = "draft"
    for _, pl in ipairs(self:activePlayers()) do
        pl.picked = false
        pl.draft = ITEMS.draftChoices(CONFIG.DRAFT_SIZE)
        if not pl.isBot then self:sendDraft(pl) end
    end
    log("round %d: starting-item draft", self.round)
    self:broadcastPhase()
    -- Bots choose instantly; humans choose in the UI.
    for _, pl in ipairs(self:activePlayers()) do
        if pl.isBot then self:botDraft(pl) end
    end
    self:checkAllPicked()
end

function GameServer:sendDraft(p)
    self.net:sendTo(p.id, {
        cmd = P.S2C.DRAFT, round = self.round, choices = p.draft,
    })
end

function GameServer:handlePick(p, msg)
    if self.phase ~= "draft" or p.picked then return end
    local idx = tonumber(msg.index)
    local itemId = p.draft and idx and p.draft[idx]
    if not itemId then
        self:sendError(p.id, "invalid pick")
        return
    end
    self:addItem(p, itemId)
    p.picked = true
    log("'%s' drafted %s", p.name, itemId)
    self:sendState(p)
    self:broadcastPhase()
    self:checkAllPicked()
end

-- Bot's opening pick: the highest raw-stat option (same greed as botDesign).
function GameServer:botDraft(p)
    if p.picked then return end
    local bestId, bestScore
    for _, id in ipairs(p.draft or {}) do
        local def = ITEMS.byId[id]
        local score = def and (def.attack + def.health) or -1
        if not bestScore or score > bestScore then
            bestScore, bestId = score, id
        end
    end
    if bestId then self:addItem(p, bestId) end
    p.picked = true
end

function GameServer:checkAllPicked()
    if self.phase ~= "draft" then return end
    local active = self:activePlayers()
    if #active == 0 then return end
    for _, pl in ipairs(active) do
        if not pl.picked then return end
    end
    self:enterDesign()
end

function GameServer:enterDesign()
    self.phase = "design"
    for _, pl in ipairs(self:activePlayers()) do
        pl.ready = false
        pl.continued = false
        pl.shop = nil
        pl.lastSpoils = nil
        -- Drop loadout entries whose item somehow vanished (defensive).
        for slot, uid in pairs(pl.loadout) do
            if not self:findInventory(pl, uid) then pl.loadout[slot] = nil end
        end
        self:sendState(pl)
    end
    log("round %d: design phase", self.round)
    for _, pl in ipairs(self:activePlayers()) do
        if pl.isBot then self:botDesign(pl) end
    end
    self:broadcastPhase()
    -- If every active player is a bot (all humans eliminated but spectating),
    -- the round must not stall waiting for a READY that will never come.
    self:checkAllReady()
end

------------------------------------------------------------------ bots

-- Greedy build: best six items by raw stats onto the six slots.
function GameServer:botDesign(p)
    local ranked = {}
    for _, entry in ipairs(p.inventory) do
        local def = ITEMS.byId[entry.itemId]
        if def then
            ranked[#ranked + 1] = { uid = entry.uid, score = def.attack + def.health }
        end
    end
    table.sort(ranked, function(a, b) return a.score > b.score end)
    p.loadout = {}
    for i, slot in ipairs(SLOTS.order) do
        if ranked[i] then p.loadout[slot] = ranked[i].uid end
    end
    p.ready = true
end

-- One shop purchase (first affordable), then continue.
function GameServer:botSpoils(p)
    for _, offer in ipairs(p.shop or {}) do
        if not offer.sold and p.scrap >= offer.cost then
            p.scrap = p.scrap - offer.cost
            offer.sold = true
            self:addItem(p, offer.itemId)
            log("bot '%s' bought %s for %d scrap", p.name, offer.itemId, offer.cost)
            break
        end
    end
    p.continued = true
end

function GameServer:handleEquip(p, msg)
    if self.phase ~= "design" or p.ready or p.health <= 0 then return end
    local slot, uid = msg.slot, tonumber(msg.uid)
    if not SLOTS.isValid(slot) then
        self:sendError(p.id, "invalid slot")
        return
    end
    if not uid or not self:findInventory(p, uid) then
        self:sendError(p.id, "you don't own that item")
        return
    end
    -- If the item is already installed somewhere else, move it.
    for s, u in pairs(p.loadout) do
        if u == uid then p.loadout[s] = nil end
    end
    p.loadout[slot] = uid
    self:sendState(p)
end

function GameServer:handleUnequip(p, msg)
    if self.phase ~= "design" or p.ready or p.health <= 0 then return end
    if not SLOTS.isValid(msg.slot) then return end
    p.loadout[msg.slot] = nil
    self:sendState(p)
end

function GameServer:handleReady(p)
    if self.phase ~= "design" or p.health <= 0 then return end
    if p.ready then return end
    p.ready = true
    log("'%s' is ready", p.name)
    self:broadcastPhase()
    self:checkAllReady()
end

function GameServer:checkAllReady()
    if self.phase ~= "design" then return end
    local active = self:activePlayers()
    if #active < 2 then return end
    for _, pl in ipairs(active) do
        if not pl.ready then return end
    end
    self:startBattles()
end

------------------------------------------------------------------ battle

function GameServer:buildLoadout(p)
    local out = {}
    for slot, uid in pairs(p.loadout) do
        local entry = self:findInventory(p, uid)
        local def = entry and ITEMS.byId[entry.itemId]
        if def then
            out[slot] = {
                itemId = def.id, attack = def.attack,
                aggro = def.aggro, maxHp = def.health,
            }
        end
    end
    return out
end

function GameServer:startBattles()
    self.phase = "spoils" -- server-side we resolve instantly; clients animate
    local active = self:activePlayers()
    -- Random pairing. Later this is replaced by FTL-style map encounters.
    for i = #active, 2, -1 do
        local j = math.random(i)
        active[i], active[j] = active[j], active[i]
    end

    local i = 1
    while i + 1 <= #active do
        self:resolveBattle(active[i], active[i + 1])
        i = i + 2
    end
    if i == #active then
        self:resolveBye(active[i])
    end

    -- Bots shop and continue immediately; the round then waits on humans.
    -- Includes freshly eliminated bots, which owe a CONTINUE like anyone
    -- else on their final spoils screen.
    for _, id in ipairs(self.joinOrder) do
        local p = self.players[id]
        if p and p.isBot and p.lastSpoils and not p.continued then
            self:botSpoils(p)
        end
    end
    self:checkAllContinued()
end

function GameServer:resolveBattle(pa, pb)
    local la, lb = self:buildLoadout(pa), self:buildLoadout(pb)
    local result = SIM.simulate(la, lb)
    local winner = (result.winner == "A") and pa or pb
    local loser = (winner == pa) and pb or pa
    local winnerSurviving = result.surviving[result.winner]

    local winScrap = CONFIG.UBI_SCRAP + CONFIG.WIN_BONUS + CONFIG.WIN_PER_PART * winnerSurviving
    local loseScrap = CONFIG.UBI_SCRAP
    local coreDmg = CONFIG.CORE_DMG_BASE + CONFIG.CORE_DMG_PER_PART * winnerSurviving

    winner.scrap = winner.scrap + winScrap
    loser.scrap = loser.scrap + loseScrap
    loser.health = math.max(0, loser.health - coreDmg)

    log("battle: '%s' vs '%s' -> '%s' wins in %d turns (core -%d to '%s')",
        pa.name, pb.name, winner.name, #result.turns, coreDmg, loser.name)

    local battleMsg = {
        cmd = P.S2C.BATTLE, round = self.round,
        a = { name = pa.name, loadout = la },
        b = { name = pb.name, loadout = lb },
        turns = result.turns, winner = result.winner, first = result.first,
    }
    battleMsg.yourSide = "A"
    battleMsg.opponent = pb.name
    self.net:sendTo(pa.id, battleMsg)
    battleMsg.yourSide = "B"
    battleMsg.opponent = pa.name
    self.net:sendTo(pb.id, battleMsg)

    self:sendSpoils(winner, winScrap, 0)
    self:sendSpoils(loser, loseScrap, coreDmg)

    if loser.health <= 0 then
        log("'%s' core destroyed!", loser.name)
    end
end

function GameServer:resolveBye(p)
    p.scrap = p.scrap + CONFIG.BYE_SCRAP
    log("'%s' sits this round out (bye, +%d scrap)", p.name, CONFIG.BYE_SCRAP)
    self:sendSpoils(p, CONFIG.BYE_SCRAP, 0, true)
end

function GameServer:sendSpoils(p, scrapEarned, damageTaken, bye)
    p.shop = ITEMS.rollShop(self.round, CONFIG.SHOP_SIZE)
    p.continued = false
    p.lastSpoils = {
        cmd = P.S2C.SPOILS,
        round = self.round,
        scrapEarned = scrapEarned,
        damageTaken = damageTaken,
        health = p.health,
        scrap = p.scrap,
        shop = p.shop,
        bye = bye or false,
    }
    self.net:sendTo(p.id, p.lastSpoils)
end

------------------------------------------------------------------ spoils

function GameServer:handleBuy(p, msg)
    if self.phase ~= "spoils" or not p.shop then return end
    local idx = tonumber(msg.index)
    local offer = idx and p.shop[idx]
    if not offer then
        self:sendError(p.id, "no such shop offer")
        return
    end
    if offer.sold then
        self:sendError(p.id, "already sold")
        return
    end
    if p.scrap < offer.cost then
        self:sendError(p.id, "not enough scrap")
        return
    end
    p.scrap = p.scrap - offer.cost
    offer.sold = true
    self:addItem(p, offer.itemId)
    log("'%s' bought %s for %d scrap", p.name, offer.itemId, offer.cost)
    self:sendState(p)
    p.lastSpoils.scrap = p.scrap
    self.net:sendTo(p.id, p.lastSpoils)
end

function GameServer:handleContinue(p)
    if self.phase ~= "spoils" then return end
    if p.continued then return end
    p.continued = true
    self:checkAllContinued()
end

function GameServer:checkAllContinued()
    if self.phase ~= "spoils" then return end
    -- Everyone still connected (including the freshly eliminated, who are
    -- watching their final spoils screen) has to continue.
    for _, id in ipairs(self.joinOrder) do
        local p = self.players[id]
        if p and p.connected and p.lastSpoils and not p.continued then
            return
        end
    end
    self:endRound()
end

function GameServer:endRound()
    local alive = self:activePlayers()
    if #alive <= 1 then
        self:gameOver(alive[1])
    else
        self.round = self.round + 1
        self:enterDesign()
    end
end

------------------------------------------------------------------ end / leave

function GameServer:gameOver(winner)
    self.phase = "gameover"
    log("game over: winner = %s", winner and winner.name or "nobody")
    self.net:broadcast({
        cmd = P.S2C.GAMEOVER,
        winnerId = winner and winner.id or nil,
        winnerName = winner and winner.name or "nobody",
    })
    -- Reset to a fresh lobby with whoever is still connected (rematch-ready).
    -- Disconnected players are purged for good: on a long-running public
    -- server the roster must not accumulate ghosts.
    self.phase = "lobby"
    self.round = 0
    for i = #self.joinOrder, 1, -1 do
        local id = self.joinOrder[i]
        local p = self.players[id]
        if p and not p.connected then
            self.players[id] = nil
            table.remove(self.joinOrder, i)
        elseif p then
            p.health = CONFIG.START_HEALTH
            p.scrap = 0
            p.inventory = {}
            p.loadout = {}
            p.ready = false
            p.continued = false
            p.shop = nil
            p.lastSpoils = nil
            p.picked = false
            p.draft = nil
        end
    end
    self:broadcastLobby()
end

-- Back to a completely fresh, empty lobby. Used when the last human leaves:
-- a public server must always come back up ready for the next drop-in, and
-- there is no point simulating a bots-only game nobody watches.
function GameServer:resetAll(why)
    log("resetting to empty lobby (%s)", why)
    self.phase = "lobby"
    self.round = 0
    self.players = {}
    self.joinOrder = {}
end

function GameServer:onDisconnect(id)
    local p = self.players[id]
    if not p then return end
    p.connected = false
    log("player '%s' left", p.name)

    if self:humanCount() == 0 then
        self:resetAll("no humans connected")
        return
    end

    if self.phase == "lobby" then
        -- Fully remove lobby leavers so they don't haunt the roster.
        self.players[id] = nil
        for i, jid in ipairs(self.joinOrder) do
            if jid == id then table.remove(self.joinOrder, i) break end
        end
        self:broadcastLobby()
        return
    end

    self.net:broadcast({ cmd = P.S2C.LEFT, name = p.name })
    local alive = self:activePlayers()
    if #alive < 2 then
        self:gameOver(alive[1])
        return
    end
    -- Don't let a leaver stall the phase gates.
    if self.phase == "draft" then
        self:checkAllPicked()
    elseif self.phase == "design" then
        self:checkAllReady()
    elseif self.phase == "spoils" then
        self:checkAllContinued()
    end
end

function GameServer:update(dt)
    -- Reserved for phase timers (design-phase countdown etc.).
end

return GameServer
