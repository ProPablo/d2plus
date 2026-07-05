-- Non-blocking TCP client. Newline-delimited JSON messages (see protocol.lua).
--
-- The connect is fully async on every platform: NetClient.connect() returns
-- immediately in status "connecting" and :update() drives it to "connected"
-- or "closed" over the next frames. Messages sent while connecting are
-- queued and flushed on open.
--
-- Why async everywhere: on the web build (love.js/Emscripten) the socket is
-- secretly a WebSocket that can only finish opening after we yield back to
-- the browser event loop — any blocking wait inside a frame would starve it
-- and time out 100% of the time. And the readiness probe is deliberately
-- low-tech: instead of select()+getpeername() (both flaky under Emscripten)
-- we just call connect() again each frame and read the errno-derived answer:
--   "already connected"        -> open (EISCONN, same string on all platforms)
--   "timeout" / "...progress"  -> still opening (EINPROGRESS/EALREADY)
--   anything else              -> failed (e.g. "connection refused")

local socket = require("socket")
local PROTO = require("src.net.protocol")

local NetClient = {}
NetClient.__index = NetClient

local CONNECT_TIMEOUT = 6 -- seconds before a pending connect counts as dead

-- The server pings every 15s (see server/init.lua KEEPALIVE_S), so a
-- connection this quiet is dead even if reads still say "timeout" — which
-- is exactly what Windows luasocket reports forever after a peer dies with
-- an RST (its recv swallows ECONNRESET).
local IDLE_TIMEOUT = 45

local function stillOpening(err)
    if not err then return false end
    local e = err:lower()
    return e == "timeout" or e:find("progress", 1, true) ~= nil
end

function NetClient.connect(host, port)
    port = port or PROTO.DEFAULT_PORT
    local sock = socket.tcp()
    sock:settimeout(0)
    local ok, err = sock:connect(host, port)
    local self = setmetatable({
        sock = sock, host = host, port = port,
        buf = "", pending = {}, closed = false,
        wasConnected = false, failReason = nil,
        startedAt = socket.gettime(),
    }, NetClient)
    if ok or err == "already connected" then
        self:finishConnect()
    elseif stillOpening(err) then
        self.status = "connecting"
    else
        -- Immediate, unambiguous failure (bad hostname etc.).
        sock:close()
        return nil, err
    end
    return self
end

function NetClient:finishConnect()
    self.status = "connected"
    self.wasConnected = true
    self.lastHeard = socket.gettime()
    pcall(function() self.sock:setoption("tcp-nodelay", true) end)
    local queued = self.pending
    self.pending = {}
    for _, msg in ipairs(queued) do
        if not self:send(msg) then break end
    end
end

function NetClient:rawSend(data)
    local sent = 0
    while sent < #data do
        local n, err, lastSent = self.sock:send(data, sent + 1)
        if n then
            sent = n
        elseif err == "timeout" then
            sent = lastSent
        else
            self.closed = true
            self.status = "closed"
            self.failReason = self.failReason or err
            return false
        end
    end
    return true
end

function NetClient:send(msg)
    if self.closed then return false end
    if self.status == "connecting" then
        self.pending[#self.pending + 1] = msg
        return true
    end
    return self:rawSend(PROTO.encode(msg))
end

-- Re-poke connect() to learn whether the pending connection opened.
-- Returns nil while still in flight, "closed" on failure.
function NetClient:pollConnect()
    local ok, err = self.sock:connect(self.host, self.port)
    if ok or err == "already connected" then
        self:finishConnect()
        return nil
    end
    if not stillOpening(err) then
        self.failReason = err
    elseif socket.gettime() - self.startedAt > CONNECT_TIMEOUT then
        self.failReason = "timeout"
    else
        return nil -- still opening
    end
    self.closed = true
    self.status = "closed"
    return "closed"
end

-- Drain the socket. Returns (messages, errOrNil). err == "closed" means the
-- server went away (or a pending connect failed — see .failReason).
function NetClient:update()
    local msgs = {}
    if self.closed then return msgs, "closed" end
    if self.status == "connecting" then
        return msgs, self:pollConnect()
    end
    for _ = 1, 128 do
        local line, err, partial = self.sock:receive("*l")
        if line then
            self.lastHeard = socket.gettime()
            local m = PROTO.decode(self.buf .. line)
            self.buf = ""
            if m then msgs[#msgs + 1] = m end
        elseif err == "timeout" then
            if partial and #partial > 0 then
                self.lastHeard = socket.gettime()
                self.buf = self.buf .. partial
            end
            break
        else -- "closed" or other fatal error
            self.closed = true
            self.status = "closed"
            self.failReason = self.failReason or "connection lost"
            return msgs, "closed"
        end
    end
    if socket.gettime() - self.lastHeard > IDLE_TIMEOUT then
        self.closed = true
        self.status = "closed"
        self.failReason = "server went silent"
        return msgs, "closed"
    end
    return msgs
end

function NetClient:close()
    if self.sock then pcall(function() self.sock:close() end) end
    self.closed = true
    self.status = "closed"
end

return NetClient
