-- Non-blocking TCP client. Newline-delimited JSON messages (see protocol.lua).

local socket = require("socket")
local PROTO = require("src.net.protocol")

local NetClient = {}
NetClient.__index = NetClient

-- Blocking connect (short timeout), then non-blocking forever after.
function NetClient.connect(host, port)
    local sock = socket.tcp()
    sock:settimeout(4)
    local ok, err = sock:connect(host, port or PROTO.DEFAULT_PORT)
    if not ok then
        sock:close()
        return nil, err
    end
    sock:settimeout(0)
    pcall(function() sock:setoption("tcp-nodelay", true) end)
    return setmetatable({ sock = sock, buf = "", closed = false }, NetClient)
end

function NetClient:send(msg)
    if self.closed then return false end
    local data = PROTO.encode(msg)
    local sent = 0
    while sent < #data do
        local n, err, lastSent = self.sock:send(data, sent + 1)
        if n then
            sent = n
        elseif err == "timeout" then
            sent = lastSent
        else
            self.closed = true
            return false
        end
    end
    return true
end

-- Drain the socket. Returns (messages, errOrNil). err == "closed" means the
-- server went away.
function NetClient:update()
    local msgs = {}
    if self.closed then return msgs, "closed" end
    for _ = 1, 128 do
        local line, err, partial = self.sock:receive("*l")
        if line then
            local m = PROTO.decode(self.buf .. line)
            self.buf = ""
            if m then msgs[#msgs + 1] = m end
        elseif err == "timeout" then
            if partial and #partial > 0 then
                self.buf = self.buf .. partial
            end
            break
        else -- "closed" or other fatal error
            self.closed = true
            return msgs, "closed"
        end
    end
    return msgs
end

function NetClient:close()
    if self.sock then pcall(function() self.sock:close() end) end
    self.closed = true
end

return NetClient
