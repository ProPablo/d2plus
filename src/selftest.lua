-- Unit tests, run with:  lovec . --selftest
-- Exercises the pure modules: json, protocol, item data (including that every
-- referenced asset PNG actually exists), and the battle sim.

local json = require("src.json")
local PROTO = require("src.net.protocol")
local ITEMS = require("src.data.items")
local SLOTS = require("src.game.slots")
local SIM = require("src.game.battle_sim")

local M = {}

local failures = 0

local function check(cond, label)
    if cond then
        print("  ok   " .. label)
    else
        failures = failures + 1
        print("  FAIL " .. label)
    end
end

local function deepEqual(a, b)
    if type(a) ~= type(b) then return false end
    if type(a) ~= "table" then return a == b end
    for k, v in pairs(a) do
        if not deepEqual(v, b[k]) then return false end
    end
    for k in pairs(b) do
        if a[k] == nil then return false end
    end
    return true
end

local function testJson()
    print("json:")
    local sample = {
        cmd = "battle", round = 3, ok = true, nope = false,
        names = { "a", "b\nc", 'quote"back\\slash' },
        nested = { list = { 1, 2.5, -3, 1e6 }, empty = {} },
    }
    local encoded = json.encode(sample)
    local decoded = json.decode(encoded)
    check(deepEqual(sample, decoded), "roundtrip nested table")
    check(json.decode('"\\u0041"') == "A", "\\u escape decodes")
    check(json.decode("[1,2,3]")[3] == 3, "array decode")
    check(json.encode({}) == "[]", "empty table encodes")
    local badOk = pcall(json.decode, "{broken")
    check(not badOk, "broken input raises")
end

local function testProtocol()
    print("protocol:")
    local line = PROTO.encode({ cmd = "join", name = "TESTER" })
    check(line:sub(-1) == "\n", "encode is newline-terminated")
    local msg = PROTO.decode(line:sub(1, -2))
    check(msg and msg.cmd == "join" and msg.name == "TESTER", "decode roundtrip")
    check(PROTO.decode("not json at all") == nil, "garbage rejected")
    check(PROTO.decode('{"noCmd":1}') == nil, "cmd-less message rejected")
end

local function testItems()
    print("items (" .. #ITEMS.list .. " defined):")
    local allOk, imagesOk = true, true
    for _, it in ipairs(ITEMS.list) do
        if not (it.aggro >= 0 and it.aggro <= 200
            and it.attack >= 0 and it.attack <= 200
            and it.health >= 20 and it.health <= 400
            and it.cost > 0
            and ITEMS.byTier[it.tier] ~= nil
            and type(it.ability) == "string") then
            allOk = false
            print("    bad stats: " .. it.id)
        end
        if love and love.filesystem and not love.filesystem.getInfo(it.image) then
            imagesOk = false
            print("    missing image: " .. it.id .. " -> " .. it.image)
        end
    end
    check(allOk, "stats within design-doc ranges (aggro/atk 0-200, hp 20-400)")
    check(imagesOk, "every item image exists in game_assets/")

    local shop = ITEMS.rollShop(3, 4)
    local shopOk = #shop == 4
    for _, o in ipairs(shop) do
        if not ITEMS.byId[o.itemId] or o.sold then shopOk = false end
    end
    check(shopOk, "rollShop returns 4 valid unsold offers")

    local starter = ITEMS.starterInventory()
    local starterOk = #starter == 6
    for _, id in ipairs(starter) do
        if not ITEMS.byId[id] then starterOk = false end
    end
    check(starterOk, "starter inventory is 6 valid items")
end

local function testDevMode()
    print("game_server dev mode:")
    local GameServer = require("server.game_server")
    local stubNet = { sendTo = function() end, broadcast = function() end }

    local function startedServer(opts)
        local gs = GameServer.new(stubNet, opts)
        gs:onMessage(1, { cmd = PROTO.C2S.JOIN, name = "ALICE" })
        gs:onMessage(2, { cmd = PROTO.C2S.JOIN, name = "BOB" })
        gs:onMessage(1, { cmd = PROTO.C2S.START })
        return gs
    end

    local gs = startedServer({ dev = true })
    check(gs.phase == "design", "dev game starts into design phase")
    local ok = true
    for id = 1, 2 do
        local p = gs.players[id]
        local owned = {}
        for _, entry in ipairs(p.inventory) do
            owned[entry.itemId] = (owned[entry.itemId] or 0) + 1
        end
        for _, it in ipairs(ITEMS.list) do
            if owned[it.id] ~= 1 then ok = false end
        end
        if #p.inventory ~= #ITEMS.list then ok = false end
        if p.scrap <= 100 then ok = false end
    end
    check(ok, "dev mode grants each player exactly one of every item + scrap")

    gs = startedServer(nil)
    check(#gs.players[1].inventory == 6 and gs.players[1].scrap == 100,
        "without dev mode the starter inventory is unchanged")
end

local function fullLoadout(ids)
    local out = {}
    for i, slot in ipairs(SLOTS.order) do
        local def = ITEMS.byId[ids[i]]
        out[slot] = { itemId = def.id, attack = def.attack, aggro = def.aggro, maxHp = def.health }
    end
    return out
end

local function testSim()
    print("battle_sim:")
    local la = fullLoadout({ "spoon", "backup_generator", "butter_knife", "light_cannon", "food_cloche", "aaa_battery" })
    local lb = fullLoadout({ "fork", "assault_armor", "shrapnel_cannon", "auto_barrier", "cloaking_device", "inflatable_decoy" })

    local ok = true
    for seed = 1, 100 do
        math.randomseed(seed)
        local r = SIM.simulate(la, lb)
        if r.winner ~= "A" and r.winner ~= "B" then ok = false end
        local loser = r.winner == "A" and "B" or "A"
        if r.surviving[loser] ~= 0 then ok = false end
        if r.surviving[r.winner] < 1 then ok = false end
        for _, t in ipairs(r.turns) do
            if not SLOTS.isValid(t.attacker) or not SLOTS.isValid(t.target) then ok = false end
            if t.damage < SIM.BASE_DAMAGE then ok = false end
        end
        local last = r.turns[#r.turns]
        if not (last and last.destroyed) then ok = false end
    end
    check(ok, "100 seeded sims: valid winners, loser wiped, valid turns")

    local r = SIM.simulate({}, lb)
    check(r.winner == "B" and #r.turns == 0, "empty mech loses instantly")
    r = SIM.simulate(la, {})
    check(r.winner == "A" and #r.turns == 0, "empty enemy loses instantly")
    r = SIM.simulate({}, {})
    check(r.winner == "A" or r.winner == "B", "double-empty resolves by coinflip")
end

function M.run()
    print("==== d2plus selftest ====")
    testJson()
    testProtocol()
    testItems()
    testDevMode()
    testSim()
    if failures == 0 then
        print("==== ALL TESTS PASSED ====")
    else
        print(("==== %d FAILURE(S) ===="):format(failures))
    end
    return failures == 0
end

return M
