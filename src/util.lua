-- Client-side helpers (drawing, math). Server code must NOT require this —
-- it touches love.graphics.

local UTIL = {}

UTIL.colors = {
    bg         = { 0.06, 0.07, 0.10 },
    panel      = { 0.12, 0.13, 0.18 },
    panelLight = { 0.17, 0.19, 0.26 },
    outline    = { 0.30, 0.34, 0.44 },
    text       = { 0.88, 0.90, 0.94 },
    dim        = { 0.55, 0.58, 0.66 },
    accent     = { 0.35, 0.85, 0.95 },  -- cyan
    scrap      = { 0.95, 0.80, 0.30 },  -- yellow
    good       = { 0.45, 0.90, 0.50 },
    bad        = { 0.95, 0.40, 0.35 },
    warn       = { 0.95, 0.60, 0.25 },
}

function UTIL.lerp(a, b, t) return a + (b - a) * t end

function UTIL.clamp(v, lo, hi)
    if v < lo then return lo end
    if v > hi then return hi end
    return v
end

function UTIL.remap(v, inMin, inMax, outMin, outMax)
    return outMin + (v - inMin) * (outMax - outMin) / (inMax - inMin)
end

function UTIL.pointInRect(px, py, x, y, w, h)
    return px >= x and px <= x + w and py >= y and py <= y + h
end

------------------------------------------------------------------ background

-- Slow animated color wash, same idea as the previous jam's shader background.
local shaderSrc = [[
extern number iTime;
vec4 effect(vec4 color, Image tex, vec2 tc, vec2 sc) {
    vec2 uv = sc / love_ScreenSize.xy;
    float v = 0.5 + 0.5 * cos(iTime * 0.25 + uv.x * 3.0 + uv.y * 2.0);
    float g = 0.5 + 0.5 * sin(iTime * 0.18 + uv.y * 4.0 - uv.x);
    vec3 a = vec3(0.045, 0.055, 0.085);
    vec3 b = vec3(0.075, 0.060, 0.115);
    vec3 c = mix(a, b, v) + vec3(0.008, 0.012, 0.02) * g;
    return vec4(c, 1.0);
}
]]

local bgShader

function UTIL.drawBackground(t)
    if not bgShader then
        bgShader = love.graphics.newShader(shaderSrc)
    end
    bgShader:send("iTime", t or 0)
    love.graphics.setShader(bgShader)
    love.graphics.setColor(1, 1, 1)
    love.graphics.rectangle("fill", 0, 0, love.graphics.getWidth(), love.graphics.getHeight())
    love.graphics.setShader()
end

------------------------------------------------------------------ drawing

function UTIL.drawPanel(x, y, w, h, title)
    local c = UTIL.colors
    love.graphics.setColor(c.panel[1], c.panel[2], c.panel[3], 0.92)
    love.graphics.rectangle("fill", x, y, w, h, 8, 8)
    love.graphics.setColor(c.outline)
    love.graphics.setLineWidth(1)
    love.graphics.rectangle("line", x, y, w, h, 8, 8)
    if title then
        love.graphics.setFont(FONTS.small)
        love.graphics.setColor(c.accent)
        love.graphics.print(title, x + 10, y + 7)
    end
end

-- Draw an image scaled to fit inside a size x size box centred on (cx, cy).
function UTIL.drawImageFitted(img, cx, cy, size, opts)
    opts = opts or {}
    local iw, ih = img:getDimensions()
    local s = size / math.max(iw, ih)
    local sx = s * (opts.mirror and -1 or 1)
    local a = opts.alpha or 1
    local tint = opts.tint
    if tint then
        love.graphics.setColor(tint[1], tint[2], tint[3], a)
    else
        love.graphics.setColor(1, 1, 1, a)
    end
    love.graphics.draw(img, cx, cy, opts.rotation or 0, sx, s, iw / 2, ih / 2)
    love.graphics.setColor(1, 1, 1, 1)
end

function UTIL.drawBar(x, y, w, h, frac, color, backColor)
    frac = UTIL.clamp(frac, 0, 1)
    love.graphics.setColor(backColor or { 0.10, 0.10, 0.12 })
    love.graphics.rectangle("fill", x, y, w, h, 2, 2)
    if frac > 0 then
        love.graphics.setColor(color)
        love.graphics.rectangle("fill", x, y, w * frac, h, 2, 2)
    end
    love.graphics.setColor(UTIL.colors.outline)
    love.graphics.rectangle("line", x, y, w, h, 2, 2)
end

function UTIL.hpColor(frac)
    if frac > 0.55 then return UTIL.colors.good end
    if frac > 0.25 then return UTIL.colors.warn end
    return UTIL.colors.bad
end

-- Floating item card near the cursor: name, tier/type, stats, full ability
-- text. Used wherever an item is shown without the design screen's big detail
-- panel (spoils shop, starting-item draft). `tierColor` is passed in so this
-- stays free of the item-data dependency. Clamped to stay on-screen.
function UTIL.drawItemTooltip(def, mx, my, tierColor)
    local c = UTIL.colors
    local W, H = love.graphics.getWidth(), love.graphics.getHeight()
    local w = 300
    local _, wrapped = FONTS.small:getWrap(def.ability, w - 24)
    local h = 96 + #wrapped * FONTS.small:getHeight()
    local x = UTIL.clamp(mx + 18, 6, W - w - 6)
    local y = UTIL.clamp(my + 18, 6, H - h - 6)

    love.graphics.setColor(0.05, 0.06, 0.09, 0.97)
    love.graphics.rectangle("fill", x, y, w, h, 6, 6)
    love.graphics.setColor(c.outline)
    love.graphics.rectangle("line", x, y, w, h, 6, 6)

    love.graphics.setFont(FONTS.med)
    love.graphics.setColor(c.text)
    love.graphics.print(def.name, x + 12, y + 8)
    love.graphics.setFont(FONTS.small)
    love.graphics.setColor((tierColor and tierColor[def.tier]) or c.dim)
    love.graphics.print(def.tier:upper() .. "  /  " .. def.itemType:upper(), x + 12, y + 34)
    love.graphics.setColor(c.warn)
    love.graphics.print(
        ("ATK %d    HP %d    AGR %d"):format(def.attack, def.health, def.aggro),
        x + 12, y + 54)
    love.graphics.setColor(c.dim)
    love.graphics.printf(def.ability, x + 12, y + 76, w - 24, "left")
end

return UTIL
