-- Composable TCP server shell. Pure Lua + LuaSocket: no love.* dependencies,
-- so it can run
--   * headless under LÖVE:      lovec . --server
--   * under plain Lua (if luasocket is installed): lua server/standalone.lua
--   * later: in-process as a sidecar of a hosting client (just construct one
--     and pump :update(dt) from the host's loop).
--
-- This file is only transport (accept/read/write/frame); all game rules live
-- in server/game_server.lua.

local socket = require("socket")
local PROTO = require("src.net.protocol")
local GameServer = require("server.game_server")

local Server = {}
Server.__index = Server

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
    local self = setmetatable({
        sock = sock,
        port = port,
        clients = {},   -- id -> { sock, buf, id }
        nextId = 1,
    }, Server)
    self.game = GameServer.new(self, opts)
    log("listening on TCP port %d", port)
    return self
end

local function sendAll(sock, data)
    local sent = 0
    while sent < #data do
        local n, err, lastSent = sock:send(data, sent + 1)
        if n then
            sent = n
        elseif err == "timeout" then
            sent = lastSent
        else
            return nil, err
        end
    end
    return true
end

function Server:sendTo(id, msg)
    local cl = self.clients[id]
    if not cl then return end
    local ok = sendAll(cl.sock, PROTO.encode(msg))
    if not ok then
        self:dropClient(id, "send failed")
    end
end

-- Broadcast to all connected clients (the game layer decides who is "in").
function Server:broadcast(msg)
    local data = PROTO.encode(msg)
    for id, cl in pairs(self.clients) do
        if not sendAll(cl.sock, data) then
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

function Server:update(dt)
    -- Accept new connections.
    while true do
        local c = self.sock:accept()
        if not c then break end
        c:settimeout(0)
        pcall(function() c:setoption("tcp-nodelay", true) end)
        local id = self.nextId
        self.nextId = id + 1
        self.clients[id] = { sock = c, buf = "", id = id }
        local ip = select(1, c:getpeername())
        log("client %d connected from %s", id, tostring(ip))
    end

    -- Read from everyone. Collect drops so we don't mutate while iterating.
    local drops = {}
    for id, cl in pairs(self.clients) do
        for _ = 1, 128 do
            local line, err, partial = cl.sock:receive("*l")
            if line then
                local msg = PROTO.decode(cl.buf .. line)
                cl.buf = ""
                if msg then
                    local ok, handlerErr = pcall(self.game.onMessage, self.game, id, msg)
                    if not ok then
                        log("handler error from client %d: %s", id, tostring(handlerErr))
                        self:sendTo(id, { cmd = PROTO.S2C.ERROR, msg = "server error handling " .. tostring(msg.cmd) })
                    end
                end
            elseif err == "timeout" then
                if partial and #partial > 0 then
                    cl.buf = cl.buf .. partial
                end
                break
            else
                drops[#drops + 1] = id
                break
            end
        end
    end
    for _, id in ipairs(drops) do
        self:dropClient(id, "connection closed")
    end

    self.game:update(dt or 0)
end

return Server
