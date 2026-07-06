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
    check(gs.phase == "draft" and #gs.players[1].inventory == 0
        and gs.players[1].scrap == 100
        and gs.players[1].draft and #gs.players[1].draft == 3,
        "non-dev start: no items, 3 draft choices, starting scrap intact")
    -- Each human drafts one part; two picks close the gate into design.
    gs:onMessage(1, { cmd = PROTO.C2S.PICK, index = 1 })
    gs:onMessage(2, { cmd = PROTO.C2S.PICK, index = 2 })
    check(gs.phase == "design"
        and #gs.players[1].inventory == 1 and #gs.players[2].inventory == 1,
        "after drafting, each player owns exactly one starting part")

    -- A pick outside the offered choices is rejected.
    local gs2 = startedServer(nil)
    gs2:onMessage(1, { cmd = PROTO.C2S.PICK, index = 99 })
    check(gs2.phase == "draft" and #gs2.players[1].inventory == 0,
        "an out-of-range draft pick is refused")
    -- Can't pick twice.
    gs2:onMessage(1, { cmd = PROTO.C2S.PICK, index = 1 })
    gs2:onMessage(1, { cmd = PROTO.C2S.PICK, index = 1 })
    check(#gs2.players[1].inventory == 1, "a player can only draft once")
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

local function testWebsocket()
    print("websocket (RFC 6455 helpers):")
    local WS = require("server.websocket")

    local function hex(s)
        return (s:gsub(".", function(c) return string.format("%02x", c:byte()) end))
    end
    check(hex(WS.sha1("")) == "da39a3ee5e6b4b0d3255bfef95601890afd80709", "sha1(\"\")")
    check(hex(WS.sha1("abc")) == "a9993e364706816aba3e25717850c26c9cd0d89d", "sha1(\"abc\")")
    check(hex(WS.sha1("The quick brown fox jumps over the lazy dog"))
        == "2fd4e1c67a2d28fced849ee1bb76e7391b93eb12", "sha1(fox)")

    check(WS.base64("") == "", "base64(\"\")")
    check(WS.base64("f") == "Zg==", "base64 1-byte padding")
    check(WS.base64("fo") == "Zm8=", "base64 2-byte padding")
    check(WS.base64("foobar") == "Zm9vYmFy", "base64 no padding")

    -- The worked example straight from RFC 6455 section 1.3.
    check(WS.acceptKey("dGhlIHNhbXBsZSBub25jZQ==") == "s3pPLMBiTxaQ9kYGzzhZRbK+xOo=",
        "RFC 6455 sample accept key")

    local req = WS.parseRequest(
        "GET /chat HTTP/1.1\r\nHost: server\r\nUpgrade: websocket\r\n"
        .. "Connection: Upgrade\r\nSec-WebSocket-Key: dGhlIHNhbXBsZSBub25jZQ==\r\n"
        .. "Sec-WebSocket-Protocol: binary, base64\r\nSec-WebSocket-Version: 13")
    local resp = WS.handshakeResponse(req)
    check(resp and resp:find("101 Switching Protocols", 1, true)
        and resp:find("s3pPLMBiTxaQ9kYGzzhZRbK+xOo=", 1, true)
        and resp:find("Sec-WebSocket-Protocol: binary\r\n", 1, true),
        "handshake response: 101 + accept key + first subprotocol echoed")
    check(WS.handshakeResponse(WS.parseRequest("GET / HTTP/1.1\r\nHost: x")) == nil,
        "plain GET is not an upgrade")

    -- Frame roundtrips: client-masked (like a browser) and short/16-bit lengths.
    for _, size in ipairs({ 0, 5, 125, 126, 300, 70000 }) do
        local payload = string.rep("x", size)
        local wire = WS.encodeFrame(WS.OP_BINARY, payload, true)
        local frame, consumed = WS.readFrame(wire .. "TRAILING")
        if not (frame and frame.opcode == WS.OP_BINARY and frame.payload == payload
            and frame.fin and consumed == #wire) then
            check(false, "masked frame roundtrip, " .. size .. " bytes")
        end
    end
    check(true, "masked frame roundtrips (0..70000 bytes)")

    local unmasked = WS.encodeFrame(WS.OP_PING, "hello")
    local f = WS.readFrame(unmasked)
    check(f and f.opcode == WS.OP_PING and f.payload == "hello", "unmasked ping frame")

    -- Byte-at-a-time delivery must simply report "incomplete" until whole.
    local wire = WS.encodeFrame(WS.OP_BINARY, "streamed", true)
    local ok = true
    for i = 1, #wire - 1 do
        local partial, why = WS.readFrame(wire:sub(1, i))
        if partial or why then ok = false end
    end
    local whole = WS.readFrame(wire)
    check(ok and whole and whole.payload == "streamed", "incremental frame parsing")
end

local function testBotsAndMatchmaking()
    print("game_server bots/matchmaking:")
    local GameServer = require("server.game_server")
    local sent = {}
    local stubNet = {
        sendTo = function(_, id, msg) sent[#sent + 1] = { id = id, msg = msg } end,
        broadcast = function() end,
    }
    local function lastTo(id, cmd)
        for i = #sent, 1, -1 do
            if sent[i].id == id and sent[i].msg.cmd == cmd then return sent[i].msg end
        end
    end

    local gs = GameServer.new(stubNet, nil)
    gs:onMessage(1, { cmd = PROTO.C2S.JOIN, name = "ALICE" })
    gs:onMessage(1, { cmd = PROTO.C2S.ADD_BOT })
    gs:onMessage(1, { cmd = PROTO.C2S.ADD_BOT })
    check(#gs:lobbyList() == 3, "host + two bots seated")
    local botIds = {}
    for _, pl in ipairs(gs:lobbyList()) do
        if pl.bot then botIds[#botIds + 1] = pl.id end
    end
    check(#botIds == 2 and botIds[1] < 0 and botIds[2] < 0, "bots use negative ids")

    gs:onMessage(2, { cmd = PROTO.C2S.JOIN, name = "BOB" })
    gs:onMessage(2, { cmd = PROTO.C2S.ADD_BOT })
    check(lastTo(2, PROTO.S2C.ERROR) ~= nil, "non-host cannot add bots")

    gs:onMessage(1, { cmd = PROTO.C2S.KICK, id = botIds[2] })
    check(#gs:lobbyList() == 3, "host kicked a bot")

    gs:onMessage(1, { cmd = PROTO.C2S.START })
    check(gs.phase == "draft", "non-dev start enters the starting-item draft")
    local bot = gs.players[botIds[1]]
    check(bot.picked and #bot.inventory == 1, "bot auto-drafted a starting part")

    -- A latecomer is refused during the draft too (game already in progress).
    gs:onMessage(99, { cmd = PROTO.C2S.JOIN, name = "LATE" })
    local busy = lastTo(99, PROTO.S2C.BUSY)
    check(busy and busy.reason == "in_game", "mid-draft join answered with BUSY in_game")

    -- Humans draft; that closes the gate into design (bot then equips/readies).
    gs:onMessage(1, { cmd = PROTO.C2S.PICK, index = 1 })
    gs:onMessage(2, { cmd = PROTO.C2S.PICK, index = 1 })
    check(gs.phase == "design", "everyone drafted -> design phase")
    check(bot.ready and next(bot.loadout) ~= nil, "bot equipped itself and readied up")

    gs:onMessage(1, { cmd = PROTO.C2S.READY })
    gs:onMessage(2, { cmd = PROTO.C2S.READY })
    check(gs.phase == "spoils", "humans readied -> battles resolved into spoils")
    check(bot.continued, "bot shopped and continued on its own")

    gs:onMessage(1, { cmd = PROTO.C2S.CONTINUE })
    gs:onMessage(2, { cmd = PROTO.C2S.CONTINUE })
    check(gs.phase == "design" and gs.round == 2, "round 2 reached with a bot in the game")

    gs:onDisconnect(1)
    check(next(gs.players) ~= nil, "server keeps running while a human remains")
    gs:onDisconnect(2)
    check(gs.phase == "lobby" and next(gs.players) == nil,
        "server resets to an empty lobby when the last human leaves")

    gs = GameServer.new(stubNet, nil)
    gs:onMessage(1, { cmd = PROTO.C2S.JOIN, name = "HOSTY" })
    for _ = 1, 7 do gs:onMessage(1, { cmd = PROTO.C2S.ADD_BOT }) end
    check(#gs:lobbyList() == 8, "lobby filled to eight seats")
    gs:onMessage(1, { cmd = PROTO.C2S.ADD_BOT })
    check(lastTo(1, PROTO.S2C.ERROR) ~= nil, "ninth bot refused")
    gs:onMessage(42, { cmd = PROTO.C2S.JOIN, name = "NINE" })
    busy = lastTo(42, PROTO.S2C.BUSY)
    check(busy and busy.reason == "full", "join into a full lobby answered BUSY full")
end

local function testWsLoopback()
    print("transport loopback (real sockets, TCP + WebSocket):")
    local socket = require("socket")
    local Server = require("server.init")
    local WS = require("server.websocket")

    local srv = Server.new(0) -- ephemeral port
    check(srv.port and srv.port > 0, "server bound an ephemeral port")

    local function pump(n)
        for _ = 1, n or 1 do
            srv:update(0.01)
            socket.sleep(0.002)
        end
    end
    local function drain(sock)
        local out = {}
        while true do
            local d, _, part = sock:receive(4096)
            out[#out + 1] = d or part or ""
            if not d then break end
        end
        return table.concat(out)
    end

    -- Browser-style client: WebSocket handshake, then masked binary frames.
    local ws = socket.tcp()
    ws:settimeout(2)
    local okc = ws:connect("127.0.0.1", srv.port)
    check(okc ~= nil, "websocket client connected")
    ws:settimeout(0)
    ws:send("GET / HTTP/1.1\r\nHost: test\r\nUpgrade: websocket\r\n"
        .. "Connection: Upgrade\r\nSec-WebSocket-Key: dGhlIHNhbXBsZSBub25jZQ==\r\n"
        .. "Sec-WebSocket-Protocol: binary\r\nSec-WebSocket-Version: 13\r\n\r\n")
    local resp = ""
    for _ = 1, 200 do
        pump()
        resp = resp .. drain(ws)
        if resp:find("\r\n\r\n", 1, true) then break end
    end
    check(resp:find("101 Switching Protocols", 1, true) ~= nil
        and resp:find("s3pPLMBiTxaQ9kYGzzhZRbK+xOo=", 1, true) ~= nil
        and resp:find("Sec-WebSocket-Protocol: binary", 1, true) ~= nil,
        "handshake accepted over a real socket")

    local wsbuf, wsMsgs = resp:gsub("^.-\r\n\r\n", ""), {}
    local function readWs()
        wsbuf = wsbuf .. drain(ws)
        while true do
            local frame, consumed = WS.readFrame(wsbuf)
            if not frame then break end
            wsbuf = wsbuf:sub(consumed + 1)
            for line in frame.payload:gmatch("[^\n]+") do
                local m = PROTO.decode(line)
                if m then wsMsgs[#wsMsgs + 1] = m end
            end
        end
    end

    ws:send(WS.encodeFrame(WS.OP_BINARY,
        PROTO.encode({ cmd = PROTO.C2S.JOIN, name = "WEBBY" }), true))
    for _ = 1, 200 do
        pump()
        readWs()
        if #wsMsgs >= 2 then break end
    end
    check(wsMsgs[1] and wsMsgs[1].cmd == PROTO.S2C.WELCOME and wsMsgs[1].isHost == true,
        "browser-style client joined as host through frames")

    -- Desktop-style client: raw TCP lines on the same port.
    local tc = socket.tcp()
    tc:settimeout(2)
    check(tc:connect("127.0.0.1", srv.port) ~= nil, "tcp client connected")
    tc:settimeout(0)
    tc:send(PROTO.encode({ cmd = PROTO.C2S.JOIN, name = "TCPY" }))
    local tbuf, tcpMsgs = "", {}
    for _ = 1, 200 do
        pump()
        tbuf = tbuf .. drain(tc)
        tcpMsgs = {}
        for line in tbuf:gmatch("[^\n]+") do
            local m = PROTO.decode(line)
            if m then tcpMsgs[#tcpMsgs + 1] = m end
        end
        if #tcpMsgs >= 2 then break end
    end
    check(tcpMsgs[1] and tcpMsgs[1].cmd == PROTO.S2C.WELCOME and tcpMsgs[1].isHost == false,
        "tcp client joined the same lobby (not host)")

    readWs()
    local lastLobby
    for _, m in ipairs(wsMsgs) do
        if m.cmd == PROTO.S2C.LOBBY then lastLobby = m end
    end
    check(lastLobby and #lastLobby.players == 2,
        "both transports share one lobby roster")

    -- The game's own NetClient: async connect with the JOIN queued before
    -- the socket is even open (exactly what the menu/bots do now).
    local NetClient = require("src.net.client")
    local nc = NetClient.connect("127.0.0.1", srv.port)
    check(nc ~= nil, "NetClient returned a pending client")
    local ncMsgs = {}
    if nc then
        nc:send({ cmd = PROTO.C2S.JOIN, name = "ASYNCY" })
        for _ = 1, 200 do
            pump()
            local ms = nc:update()
            for _, m in ipairs(ms) do ncMsgs[#ncMsgs + 1] = m end
            if #ncMsgs >= 1 then break end
        end
        nc:close()
    end
    check(ncMsgs[1] and ncMsgs[1].cmd == PROTO.S2C.WELCOME,
        "async NetClient connected and its queued JOIN was flushed")

    -- Keepalive: a big dt fires the ping sweep; both live transports get one.
    srv:update(20)
    local sawPing = false
    for _ = 1, 200 do
        pump()
        readWs()
        for _, m in ipairs(wsMsgs) do
            if m.cmd == PROTO.S2C.PING then sawPing = true end
        end
        if sawPing then break end
    end
    check(sawPing, "keepalive ping delivered over websocket frames")

    -- Zombie reaping: a client that dies with unread data terminates with
    -- RST, which Windows luasocket recv NEVER reports ("timeout" forever).
    -- The next ping sweep must reap it via the failed send.
    local zc = socket.tcp()
    zc:settimeout(2)
    zc:connect("127.0.0.1", srv.port)
    zc:settimeout(0)
    zc:send(PROTO.encode({ cmd = PROTO.C2S.JOIN, name = "ZOMBIE" }))
    local zJoined = false
    for _ = 1, 200 do
        pump()
        for _, pl in ipairs(srv.game:lobbyList()) do
            if pl.name == "ZOMBIE" then zJoined = true end
        end
        if zJoined then break end
    end
    check(zJoined, "doomed client joined the lobby")
    zc:close() -- WELCOME + LOBBY never read -> RST
    local reaped = false
    for _ = 1, 200 do
        srv:update(20) -- every tick fires a ping sweep
        socket.sleep(0.002)
        reaped = true
        for _, pl in ipairs(srv.game:lobbyList()) do
            if pl.name == "ZOMBIE" then reaped = false end
        end
        if reaped then break end
    end
    check(reaped, "RST zombie reaped by the keepalive sweep")

    -- A plain HTTP GET (curl / health check) gets a 200 and a close.
    local hc = socket.tcp()
    hc:settimeout(2)
    hc:connect("127.0.0.1", srv.port)
    hc:settimeout(0)
    hc:send("GET / HTTP/1.1\r\nHost: x\r\n\r\n")
    local hresp = ""
    for _ = 1, 200 do
        pump()
        hresp = hresp .. drain(hc)
        if hresp:find("d2plus game server", 1, true) then break end
    end
    check(hresp:find("200 OK", 1, true) ~= nil
        and hresp:find("d2plus game server", 1, true) ~= nil,
        "plain HTTP GET answered politely")

    -- Everyone leaves; ws/tc still hold unread broadcasts, so their closes
    -- are RSTs too — the ping sweep must still empty the server out.
    ws:close()
    tc:close()
    hc:close()
    local emptied = false
    for _ = 1, 200 do
        srv:update(20)
        socket.sleep(0.002)
        if next(srv.game.players) == nil then
            emptied = true
            break
        end
    end
    check(emptied, "server emptied out after everyone left")
end

function M.run()
    print("==== d2plus selftest ====")
    testJson()
    testProtocol()
    testItems()
    testDevMode()
    testSim()
    testWebsocket()
    testBotsAndMatchmaking()
    testWsLoopback()
    if failures == 0 then
        print("==== ALL TESTS PASSED ====")
    else
        print(("==== %d FAILURE(S) ===="):format(failures))
    end
    return failures == 0
end

return M
