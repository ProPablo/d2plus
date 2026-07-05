-- Server-side WebSocket support (RFC 6455): handshake, frame encode/decode.
-- Pure Lua 5.1+, no bit library, no love.*, so it runs everywhere the server
-- does: LuaJIT inside LÖVE, or plain lua/luajit on a headless VPS.
--
-- Why the game server speaks WebSocket at all: the browser build (love.js /
-- Emscripten) cannot open raw TCP sockets. Emscripten transparently turns
-- every luasocket connect() into a WebSocket connection with the "binary"
-- subprotocol — one binary frame per send(), stream semantics on receive.
-- So the same newline-delimited-JSON protocol arrives here either as plain
-- TCP bytes (desktop client) or wrapped in WebSocket frames (browser client);
-- server/init.lua detects which per connection and uses this module for the
-- latter. Tested by --selftest (RFC vectors + loopback).

local M = {}

------------------------------------------------------------------ bit ops

-- 16x16 nibble lookup tables: portable across Lua 5.1/5.2/5.3/LuaJIT without
-- any bit library. Only client->server unmasking XORs per-byte (tiny
-- messages), and SHA1 runs once per connection, so speed is a non-issue.
local bxor, band, bor
do
    local X, A, O = {}, {}, {}
    for a = 0, 15 do
        X[a], A[a], O[a] = {}, {}, {}
        for b = 0, 15 do
            local x, n, o, bitv, va, vb = 0, 0, 0, 1, a, b
            for _ = 1, 4 do
                local ra, rb = va % 2, vb % 2
                if ra + rb == 1 then x = x + bitv end
                if ra + rb == 2 then n = n + bitv end
                if ra + rb >= 1 then o = o + bitv end
                va, vb, bitv = (va - ra) / 2, (vb - rb) / 2, bitv * 2
            end
            X[a][b], A[a][b], O[a][b] = x, n, o
        end
    end
    local function make(t)
        return function(x, y)
            local r, shift = 0, 1
            while x > 0 or y > 0 do
                local xn, yn = x % 16, y % 16
                r = r + t[xn][yn] * shift
                x, y, shift = (x - xn) / 16, (y - yn) / 16, shift * 16
            end
            return r
        end
    end
    bxor, band, bor = make(X), make(A), make(O)
end

local function rol(x, n)
    local m = 2 ^ (32 - n)
    local lo = x % m
    return (lo * 2 ^ n + (x - lo) / m) % 4294967296
end

------------------------------------------------------------------ sha1 / base64

-- Returns the raw 20-byte digest.
function M.sha1(msg)
    local h0, h1, h2, h3, h4 =
        0x67452301, 0xEFCDAB89, 0x98BADCFE, 0x10325476, 0xC3D2E1F0

    local bitLen = #msg * 8
    msg = msg .. "\128" .. string.rep("\0", (55 - #msg) % 64)
    local hi, lo = math.floor(bitLen / 4294967296), bitLen % 4294967296
    msg = msg .. string.char(
        math.floor(hi / 16777216) % 256, math.floor(hi / 65536) % 256,
        math.floor(hi / 256) % 256, hi % 256,
        math.floor(lo / 16777216) % 256, math.floor(lo / 65536) % 256,
        math.floor(lo / 256) % 256, lo % 256)

    for chunk = 1, #msg, 64 do
        local w = {}
        for i = 0, 15 do
            local a, b, c, d = msg:byte(chunk + i * 4, chunk + i * 4 + 3)
            w[i] = ((a * 256 + b) * 256 + c) * 256 + d
        end
        for i = 16, 79 do
            w[i] = rol(bxor(bxor(w[i - 3], w[i - 8]), bxor(w[i - 14], w[i - 16])), 1)
        end
        local a, b, c, d, e = h0, h1, h2, h3, h4
        for i = 0, 79 do
            local f, k
            if i < 20 then
                f, k = bor(band(b, c), band(4294967295 - b, d)), 0x5A827999
            elseif i < 40 then
                f, k = bxor(bxor(b, c), d), 0x6ED9EBA1
            elseif i < 60 then
                f, k = bor(bor(band(b, c), band(b, d)), band(c, d)), 0x8F1BBCDC
            else
                f, k = bxor(bxor(b, c), d), 0xCA62C1D6
            end
            local temp = (rol(a, 5) + f + e + k + w[i]) % 4294967296
            e, d, c, b, a = d, c, rol(b, 30), a, temp
        end
        h0 = (h0 + a) % 4294967296
        h1 = (h1 + b) % 4294967296
        h2 = (h2 + c) % 4294967296
        h3 = (h3 + d) % 4294967296
        h4 = (h4 + e) % 4294967296
    end

    local out = {}
    for _, h in ipairs({ h0, h1, h2, h3, h4 }) do
        out[#out + 1] = string.char(
            math.floor(h / 16777216) % 256, math.floor(h / 65536) % 256,
            math.floor(h / 256) % 256, h % 256)
    end
    return table.concat(out)
end

local B64 = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"

function M.base64(data)
    local out = {}
    for i = 1, #data, 3 do
        local a, b, c = data:byte(i, i + 2)
        local n = a * 65536 + (b or 0) * 256 + (c or 0)
        local c1 = math.floor(n / 262144) % 64
        local c2 = math.floor(n / 4096) % 64
        local c3 = math.floor(n / 64) % 64
        local c4 = n % 64
        out[#out + 1] = B64:sub(c1 + 1, c1 + 1) .. B64:sub(c2 + 1, c2 + 1)
            .. (b and B64:sub(c3 + 1, c3 + 1) or "=")
            .. (c and B64:sub(c4 + 1, c4 + 1) or "=")
    end
    return table.concat(out)
end

------------------------------------------------------------------ handshake

local GUID = "258EAFA5-E914-47DA-95CA-C5AB0DC85B11"

function M.acceptKey(key)
    return M.base64(M.sha1(key .. GUID))
end

-- Parse a full HTTP request head (everything up to the blank line).
-- Returns { method, path, headers = { [lowercase-name] = value } }.
function M.parseRequest(head)
    local method, path = head:match("^(%u+)%s+(%S+)")
    local headers = {}
    for name, value in head:gmatch("([%w%-]+):%s*([^\r\n]*)") do
        headers[name:lower()] = value
    end
    return { method = method, path = path, headers = headers }
end

-- Build the 101 response for a parsed upgrade request, or nil if the request
-- is not a WebSocket upgrade. Echoes the first offered subprotocol (the
-- browser aborts the connection if it asked for "binary" and the server
-- stays silent about it).
function M.handshakeResponse(req)
    local key = req.headers["sec-websocket-key"]
    local upgrade = (req.headers["upgrade"] or ""):lower()
    if req.method ~= "GET" or not upgrade:find("websocket", 1, true) or not key then
        return nil
    end
    local lines = {
        "HTTP/1.1 101 Switching Protocols",
        "Upgrade: websocket",
        "Connection: Upgrade",
        "Sec-WebSocket-Accept: " .. M.acceptKey(key),
    }
    local offered = req.headers["sec-websocket-protocol"]
    local first = offered and offered:match("([^%s,]+)")
    if first then
        lines[#lines + 1] = "Sec-WebSocket-Protocol: " .. first
    end
    return table.concat(lines, "\r\n") .. "\r\n\r\n"
end

------------------------------------------------------------------ frames

M.OP_CONT, M.OP_TEXT, M.OP_BINARY = 0, 1, 2
M.OP_CLOSE, M.OP_PING, M.OP_PONG = 8, 9, 10

local MAX_PAYLOAD = 1024 * 1024 -- nothing in this protocol is remotely close

local function maskBytes(payload, m1, m2, m3, m4)
    local key = { m1, m2, m3, m4 }
    local out = {}
    for i = 1, #payload do
        out[i] = string.char(bxor(payload:byte(i), key[(i - 1) % 4 + 1]))
    end
    return table.concat(out)
end

-- Encode one complete frame. `masked` is only used by tests (clients mask,
-- servers must not).
function M.encodeFrame(opcode, payload, masked)
    payload = payload or ""
    local len = #payload
    local b1 = 128 + opcode -- FIN always set
    local maskBit = masked and 128 or 0
    local head
    if len < 126 then
        head = string.char(b1, maskBit + len)
    elseif len < 65536 then
        head = string.char(b1, maskBit + 126, math.floor(len / 256), len % 256)
    else
        head = string.char(b1, maskBit + 127, 0, 0, 0, 0,
            math.floor(len / 16777216) % 256, math.floor(len / 65536) % 256,
            math.floor(len / 256) % 256, len % 256)
    end
    if not masked then
        return head .. payload
    end
    local m1, m2, m3, m4 = math.random(0, 255), math.random(0, 255),
        math.random(0, 255), math.random(0, 255)
    return head .. string.char(m1, m2, m3, m4) .. maskBytes(payload, m1, m2, m3, m4)
end

-- Try to read one frame from the front of `buf`.
-- Returns frame, bytesConsumed on success; nil if incomplete;
-- nil, "error string" on a malformed/oversized frame.
function M.readFrame(buf)
    if #buf < 2 then return nil end
    local b1, b2 = buf:byte(1, 2)
    local fin = b1 >= 128
    local opcode = b1 % 16
    local masked = b2 >= 128
    local len = b2 % 128
    local pos = 3
    if len == 126 then
        if #buf < 4 then return nil end
        local hi, lo = buf:byte(3, 4)
        len = hi * 256 + lo
        pos = 5
    elseif len == 127 then
        if #buf < 10 then return nil end
        len = 0
        for i = 3, 10 do
            len = len * 256 + buf:byte(i)
        end
        pos = 11
    end
    if len > MAX_PAYLOAD then
        return nil, "frame too large"
    end
    local m1, m2, m3, m4
    if masked then
        if #buf < pos + 3 then return nil end
        m1, m2, m3, m4 = buf:byte(pos, pos + 3)
        pos = pos + 4
    end
    if #buf < pos + len - 1 then return nil end
    local payload = buf:sub(pos, pos + len - 1)
    if masked then
        payload = maskBytes(payload, m1, m2, m3, m4)
    end
    return { fin = fin, opcode = opcode, payload = payload }, pos + len - 1
end

return M
