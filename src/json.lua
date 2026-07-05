-- Minimal pure-Lua JSON encoder/decoder.
-- Covers everything this game's wire protocol needs: null, booleans, finite
-- numbers, strings (with escapes incl. \uXXXX), arrays and objects.
-- Exercised by `love . --selftest`.

local json = {}

------------------------------------------------------------------ encode

local escapeMap = {
    ['"'] = '\\"', ['\\'] = '\\\\', ['\b'] = '\\b', ['\f'] = '\\f',
    ['\n'] = '\\n', ['\r'] = '\\r', ['\t'] = '\\t',
}

local function escapeChar(c)
    return escapeMap[c] or string.format("\\u%04x", c:byte())
end

local function encodeString(s)
    return '"' .. s:gsub('[%z\1-\31\\"]', escapeChar) .. '"'
end

local function isArray(t)
    local n = 0
    for k in pairs(t) do
        if type(k) ~= "number" then return false end
        n = n + 1
    end
    return n == #t
end

local function encodeValue(v)
    local tv = type(v)
    if v == nil then
        return "null"
    elseif tv == "boolean" then
        return v and "true" or "false"
    elseif tv == "number" then
        if v ~= v or v == math.huge or v == -math.huge then
            error("json.encode: cannot encode non-finite number")
        end
        return string.format("%.14g", v)
    elseif tv == "string" then
        return encodeString(v)
    elseif tv == "table" then
        if isArray(v) then
            local parts = {}
            for i = 1, #v do
                parts[i] = encodeValue(v[i])
            end
            return "[" .. table.concat(parts, ",") .. "]"
        else
            local parts = {}
            for k, val in pairs(v) do
                if type(k) ~= "string" then k = tostring(k) end
                parts[#parts + 1] = encodeString(k) .. ":" .. encodeValue(val)
            end
            return "{" .. table.concat(parts, ",") .. "}"
        end
    end
    error("json.encode: cannot encode type " .. tv)
end

json.encode = encodeValue

------------------------------------------------------------------ decode

local parseValue

local function decodeError(s, i, msg)
    error(string.format("json.decode: %s at position %d", msg, i), 0)
end

local function skipWhitespace(s, i)
    local j = s:find("[^ \t\r\n]", i)
    return j or (#s + 1)
end

local function codepointToUtf8(cp)
    if cp < 0x80 then
        return string.char(cp)
    elseif cp < 0x800 then
        return string.char(0xC0 + math.floor(cp / 0x40), 0x80 + cp % 0x40)
    elseif cp < 0x10000 then
        return string.char(0xE0 + math.floor(cp / 0x1000),
                           0x80 + math.floor(cp / 0x40) % 0x40,
                           0x80 + cp % 0x40)
    else
        return string.char(0xF0 + math.floor(cp / 0x40000),
                           0x80 + math.floor(cp / 0x1000) % 0x40,
                           0x80 + math.floor(cp / 0x40) % 0x40,
                           0x80 + cp % 0x40)
    end
end

local stringEscapes = {
    ['"'] = '"', ['\\'] = '\\', ['/'] = '/', b = '\b', f = '\f',
    n = '\n', r = '\r', t = '\t',
}

local function parseString(s, i)
    local out = {}
    local j = i + 1
    while j <= #s do
        local c = s:sub(j, j)
        if c == '"' then
            return table.concat(out), j + 1
        elseif c == '\\' then
            local e = s:sub(j + 1, j + 1)
            if e == "u" then
                local hex = s:sub(j + 2, j + 5)
                local cp = tonumber(hex, 16)
                if not cp then decodeError(s, j, "bad \\u escape") end
                out[#out + 1] = codepointToUtf8(cp)
                j = j + 6
            elseif stringEscapes[e] then
                out[#out + 1] = stringEscapes[e]
                j = j + 2
            else
                decodeError(s, j, "bad escape '\\" .. e .. "'")
            end
        else
            out[#out + 1] = c
            j = j + 1
        end
    end
    decodeError(s, i, "unterminated string")
end

local function parseNumber(s, i)
    local j = s:find("[^-+0-9.eE]", i) or (#s + 1)
    local n = tonumber(s:sub(i, j - 1))
    if not n then decodeError(s, i, "bad number") end
    return n, j
end

local function parseArray(s, i)
    local arr = {}
    i = skipWhitespace(s, i + 1)
    if s:sub(i, i) == "]" then return arr, i + 1 end
    while true do
        local v
        v, i = parseValue(s, i)
        arr[#arr + 1] = v
        i = skipWhitespace(s, i)
        local c = s:sub(i, i)
        if c == "]" then return arr, i + 1 end
        if c ~= "," then decodeError(s, i, "expected ',' or ']'") end
        i = skipWhitespace(s, i + 1)
    end
end

local function parseObject(s, i)
    local obj = {}
    i = skipWhitespace(s, i + 1)
    if s:sub(i, i) == "}" then return obj, i + 1 end
    while true do
        if s:sub(i, i) ~= '"' then decodeError(s, i, "expected object key") end
        local k, v
        k, i = parseString(s, i)
        i = skipWhitespace(s, i)
        if s:sub(i, i) ~= ":" then decodeError(s, i, "expected ':'") end
        i = skipWhitespace(s, i + 1)
        v, i = parseValue(s, i)
        obj[k] = v
        i = skipWhitespace(s, i)
        local c = s:sub(i, i)
        if c == "}" then return obj, i + 1 end
        if c ~= "," then decodeError(s, i, "expected ',' or '}'") end
        i = skipWhitespace(s, i + 1)
    end
end

parseValue = function(s, i)
    local c = s:sub(i, i)
    if c == '"' then return parseString(s, i) end
    if c == "{" then return parseObject(s, i) end
    if c == "[" then return parseArray(s, i) end
    if c == "t" and s:sub(i, i + 3) == "true" then return true, i + 4 end
    if c == "f" and s:sub(i, i + 4) == "false" then return false, i + 5 end
    if c == "n" and s:sub(i, i + 3) == "null" then return nil, i + 4 end
    if c == "-" or c:match("%d") then return parseNumber(s, i) end
    decodeError(s, i, "unexpected character '" .. c .. "'")
end

function json.decode(s)
    if type(s) ~= "string" then
        error("json.decode: expected string, got " .. type(s))
    end
    local i = skipWhitespace(s, 1)
    local v, j = parseValue(s, i)
    j = skipWhitespace(s, j)
    if j <= #s then decodeError(s, j, "trailing garbage") end
    return v
end

return json
