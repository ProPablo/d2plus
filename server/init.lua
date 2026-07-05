-- Composable server shell. Pure Lua + LuaSocket: no love.* dependencies,
-- so it can run
--   * headless under LÖVE:      lovec . --server
--   * under plain Lua (if luasocket is installed): lua server/standalone.lua
--   * later: in-process as a sidecar of a hosting client (just construct one
--     and pump :update(dt) from the host's loop).
--
-- Every connection speaks the same newline-delimited-JSON protocol, but over
-- one of two transports, detected from the first bytes:
--   * raw TCP            — desktop clients (luasocket)
--   * WebSocket (binary) — browser clients: love.js/Emscripten turns each
--                          luasocket connect() into a WebSocket, so behind
--                          nginx's WSS proxy the frames land here directly.
--                          A plain HTTP GET (curl, health check) gets a tiny
--                          200 and a polite close.
--
-- This file is only transport (accept/read/write/frame); all game rules live
-- in server/game_server.lua.

local socket = require("socket")
local PROTO = require("src.net.protocol")
local WS = require("server.websocket")
local GameServer = require("server.game_server")

local Server = {}
Server.__index = Server

-- Keepalive interval. Reads alone cannot detect every dead peer: a client
-- that closes with unread data in its buffer terminates with TCP RST, and
-- the Windows build of luasocket swallows ECONNRESET on recv (a UDP
-- workaround), reporting "timeout" forever — a zombie that would hold a
-- lobby seat or stall a phase gate. Sends to such a socket DO fail, so a
-- periodic ping reaps zombies within seconds. It also keeps NAT/proxy
-- mappings warm for long-idle browser clients.
local KEEPALIVE_S = 15

local function log(fmt, ...)
    print(("[server] " .. fmt):format(...))
end

function Server.new(port, opts)
    port = port or PROTO.DEFAULT_PORT
    local sock, err = socket.bind("*", port)
    if not sock then
        error(("could not bind port %d: %s"):format(port, tostring(err)))
    end
    sock:settimeout(0)
    -- Resolve the real port (port 0 binds an ephemeral one; the selftest
    -- loopback uses that).
    local _, boundPort = sock:getsockname()
    local self = setmetatable({
        sock = sock,
        port = tonumber(boundPort) or port,
        clients = {},   -- id -> { sock, id, mode, raw, stream }
        nextId = 1,
        pingTimer = 0,
    }, Server)
    self.game = GameServer.new(self, opts)
    log("listening on port %d (TCP + WebSocket)", self.port)
    return self
end

local function sendAll(sock, data)
    local sent, stalls = 0, 0
    while sent < #data do
        local n, err, lastSent = sock:send(data, sent + 1)
        if n then
            sent = n
        elseif err == "timeout" then
            -- A stalled receiver (frozen browser tab) must not spin us
            -- forever; give up after a bounded number of empty passes.
            if lastSent == sent then
                stalls = stalls + 1
                if stalls > 10000 then return nil, "send stalled" end
            else
                stalls = 0
            end
            sent = lastSent
        else
            return nil, err
        end
    end
    return true
end

-- Wrap an encoded protocol line for one client's transport. Clients still in
-- detection/handshake can't have joined the game yet and must not receive
-- game bytes (they would corrupt a pending WebSocket handshake).
local function wireData(cl, line)
    if cl.mode == "tcp" then
        return line
    elseif cl.mode == "ws" then
        return WS.encodeFrame(WS.OP_BINARY, line)
    end
    return nil
end

function Server:sendTo(id, msg)
    local cl = self.clients[id]
    if not cl then return end
    local data = wireData(cl, PROTO.encode(msg))
    if data and not sendAll(cl.sock, data) then
        self:dropClient(id, "send failed")
    end
end

-- Broadcast to all connected clients (the game layer decides who is "in").
function Server:broadcast(msg)
    local line = PROTO.encode(msg)
    for id, cl in pairs(self.clients) do
        local data = wireData(cl, line)
        if data and not sendAll(cl.sock, data) then
            self:dropClient(id, "send failed")
        end
    end
end

function Server:dropClient(id, reason)
    local cl = self.clients[id]
    if not cl then return end
    self.clients[id] = nil
    pcall(function() cl.sock:close() end)
    log("client %d dropped (%s)", id, reason or "?")
    self.game:onDisconnect(id)
end

------------------------------------------------------------------ reading

-- Drain whatever bytes are available right now. Returns data, closed.
local function drainSocket(sock)
    local chunks = {}
    for _ = 1, 16 do -- cap at ~1MB per client per tick
        local data, err, partial = sock:receive(65536)
        if data then
            chunks[#chunks + 1] = data
        elseif err == "timeout" then
            if partial and #partial > 0 then chunks[#chunks + 1] = partial end
            break
        else
            if partial and #partial > 0 then chunks[#chunks + 1] = partial end
            return table.concat(chunks), true
        end
    end
    return table.concat(chunks), false
end

function Server:dispatchLine(cl, line)
    line = line:gsub("\r$", "")
    if line == "" then return end
    local msg = PROTO.decode(line)
    if not msg then return end
    local ok, handlerErr = pcall(self.game.onMessage, self.game, cl.id, msg)
    if not ok then
        log("handler error from client %d: %s", cl.id, tostring(handlerErr))
        self:sendTo(cl.id, { cmd = PROTO.S2C.ERROR,
            msg = "server error handling " .. tostring(msg.cmd) })
    end
end

-- Split complete lines off cl.stream and hand them to the game.
function Server:consumeLines(cl)
    while true do
        local nl = cl.stream:find("\n", 1, true)
        if not nl then break end
        local line = cl.stream:sub(1, nl - 1)
        cl.stream = cl.stream:sub(nl + 1)
        self:dispatchLine(cl, line)
        if not self.clients[cl.id] then return end -- dropped mid-dispatch
    end
end

-- Returns false if the client should be dropped.
function Server:processClient(cl)
    if cl.mode == "detect" then
        if #cl.raw >= 4 then
            if cl.raw:sub(1, 4) == "GET " then
                cl.mode = "http"
            else
                cl.mode = "tcp"
                cl.stream = cl.raw
                cl.raw = ""
            end
        end
    end

    if cl.mode == "http" then
        local headEnd = cl.raw:find("\r\n\r\n", 1, true)
        if not headEnd then
            return #cl.raw < 8192 -- oversized header block: drop
        end
        local req = WS.parseRequest(cl.raw:sub(1, headEnd - 1))
        local resp = WS.handshakeResponse(req)
        if not resp then
            -- Plain HTTP visitor (curl / health check): answer and close.
            sendAll(cl.sock, "HTTP/1.1 200 OK\r\nContent-Type: text/plain\r\n"
                .. "Connection: close\r\n\r\nd2plus game server\n")
            return false
        end
        if not sendAll(cl.sock, resp) then return false end
        log("client %d upgraded to WebSocket", cl.id)
        cl.mode = "ws"
        cl.raw = cl.raw:sub(headEnd + 4)
    end

    if cl.mode == "tcp" then
        cl.stream = cl.stream .. cl.raw
        cl.raw = ""
        self:consumeLines(cl)
        return self.clients[cl.id] ~= nil
    end

    if cl.mode == "ws" then
        while true do
            local frame, consumed = WS.readFrame(cl.raw)
            if not frame then
                if consumed then return false end -- malformed/oversized
                break
            end
            cl.raw = cl.raw:sub(consumed + 1)
            local op = frame.opcode
            if op == WS.OP_CLOSE then
                pcall(sendAll, cl.sock, WS.encodeFrame(WS.OP_CLOSE, frame.payload))
                return false
            elseif op == WS.OP_PING then
                if not sendAll(cl.sock, WS.encodeFrame(WS.OP_PONG, frame.payload)) then
                    return false
                end
            elseif op == WS.OP_TEXT or op == WS.OP_BINARY or op == WS.OP_CONT then
                -- The payloads are a byte stream to us (Emscripten frames one
                -- send() per message, but we never rely on that): append and
                -- split on newlines like the TCP path.
                cl.stream = cl.stream .. frame.payload
                self:consumeLines(cl)
                if not self.clients[cl.id] then return false end
            end
            -- OP_PONG and anything unknown: ignore.
        end
    end

    return true
end

function Server:update(dt)
    -- Accept new connections.
    while true do
        local c = self.sock:accept()
        if not c then break end
        c:settimeout(0)
        pcall(function() c:setoption("tcp-nodelay", true) end)
        local id = self.nextId
        self.nextId = id + 1
        self.clients[id] = { sock = c, id = id, mode = "detect", raw = "", stream = "" }
        local ip = select(1, c:getpeername())
        log("client %d connected from %s", id, tostring(ip))
    end

    -- Read from everyone. Collect drops so we don't mutate while iterating.
    local drops = {}
    for id, cl in pairs(self.clients) do
        local data, closed = drainSocket(cl.sock)
        if #data > 0 then
            cl.raw = cl.raw .. data
            local keep = self:processClient(cl)
            if self.clients[id] and not keep then
                drops[#drops + 1] = id
            end
        end
        if closed and self.clients[id] then
            drops[#drops + 1] = id
        end
    end
    for _, id in ipairs(drops) do
        self:dropClient(id, "connection closed")
    end

    -- Keepalive sweep: ping everyone; failed sends reap dead peers that
    -- reads can't see (see KEEPALIVE_S above).
    self.pingTimer = self.pingTimer + (dt or 0)
    if self.pingTimer >= KEEPALIVE_S then
        self.pingTimer = 0
        local line = PROTO.encode({ cmd = PROTO.S2C.PING })
        for id, cl in pairs(self.clients) do
            local data = wireData(cl, line)
            if data and not sendAll(cl.sock, data) then
                self:dropClient(id, "keepalive failed")
            end
        end
    end

    self.game:update(dt or 0)
end

return Server
