-- MechView: renders a mech as six floating, disconnected parts (Rayman
-- Origins style) that bob up and down on offset sine waves. Used by both the
-- design screen (your mech, with empty-slot ghosts) and the battle screen
-- (two mechs, HP bars, lunge/shake animation driven from outside).

local UTIL = require("src.util")
local IMAGES = require("src.game.images")
local SLOTS = require("src.game.slots")

local MechView = {}
MechView.__index = MechView

-- Local-space part anchors (facing right at facing = 1; mirrored otherwise).
local POS = {
    head  = { 0, -150 },
    torso = { 0, 0 },
    arm_l = { -128, -25 },
    arm_r = { 128, -25 },
    leg_l = { -52, 118 },
    leg_r = { 52, 118 },
}

local SIZE = {
    head = 85, torso = 125,
    arm_l = 88, arm_r = 88,
    leg_l = 88, leg_r = 88,
}

-- Per-part bob phase offsets: the parts breathe out of sync, which is what
-- sells the "held together by nothing" look.
local PHASE = {
    head = 0.0, torso = 0.9, arm_l = 1.7,
    arm_r = 2.5, leg_l = 3.3, leg_r = 4.1,
}

local BOB_SPEED = 2.2
local BOB_AMP = 7

-- Back-to-front so the torso and head overlap the limbs nicely.
local DRAW_ORDER = { "leg_l", "leg_r", "arm_l", "arm_r", "torso", "head" }

-- loadout: { [slot] = { item = itemDef, hp = n, maxHp = n, destroyed = bool } }
function MechView.new(o)
    o = o or {}
    o.x = o.x or 0
    o.y = o.y or 0
    o.facing = o.facing or 1
    o.scale = o.scale or 1
    o.loadout = o.loadout or {}
    o.offsets = {}  -- slot -> {x, y}, driven by battle animation
    o.shake = {}    -- slot -> magnitude, decays externally
    return setmetatable(o, MechView)
end

function MechView:partPos(slot, t)
    local p = POS[slot]
    local bob = math.sin((t or 0) * BOB_SPEED + PHASE[slot]) * BOB_AMP
    local off = self.offsets[slot]
    local shakeMag = self.shake[slot] or 0
    local sx = shakeMag > 0 and (math.random() * 2 - 1) * shakeMag or 0
    local sy = shakeMag > 0 and (math.random() * 2 - 1) * shakeMag or 0
    local x = self.x + p[1] * self.facing * self.scale + (off and off.x or 0) + sx
    local y = self.y + (p[2] + bob) * self.scale + (off and off.y or 0) + sy
    return x, y
end

function MechView:partRadius(slot)
    return SIZE[slot] * self.scale * 0.55
end

-- Occupied part under the cursor, topmost (head drawn last) first.
function MechView:partAt(mx, my, t)
    for i = #DRAW_ORDER, 1, -1 do
        local slot = DRAW_ORDER[i]
        if self.loadout[slot] then
            local px, py = self:partPos(slot, t)
            local r = self:partRadius(slot)
            if (mx - px) ^ 2 + (my - py) ^ 2 <= r * r then
                return slot
            end
        end
    end
end

-- opts: { showBars = bool, showEmpty = bool, coreHealth = n }
function MechView:draw(t, opts)
    opts = opts or {}

    -- Core glow behind the torso: the thing that takes damage when the
    -- parts are gone.
    local corex = self.x
    local corey = self.y + math.sin((t or 0) * BOB_SPEED + PHASE.torso) * BOB_AMP * self.scale
    love.graphics.setColor(0.35, 0.85, 0.95, 0.10)
    love.graphics.circle("fill", corex, corey, 95 * self.scale)
    love.graphics.setColor(0.35, 0.85, 0.95, 0.25)
    love.graphics.circle("line", corex, corey, 95 * self.scale)

    for _, slot in ipairs(DRAW_ORDER) do
        local part = self.loadout[slot]
        local x, y = self:partPos(slot, t)
        local size = SIZE[slot] * self.scale

        if part and part.item then
            local img = IMAGES.get(part.item.image)
            local o = { mirror = self.facing < 0 }
            if part.destroyed then
                o.alpha = 0.22
                o.rotation = 0.35 * self.facing
                y = y + 16 * self.scale
                o.tint = { 0.5, 0.5, 0.55 }
            end
            UTIL.drawImageFitted(img, x, y, size, o)

            if opts.showBars then
                local bw = 62 * self.scale
                local frac = (part.maxHp or 1) > 0 and (part.hp or 0) / part.maxHp or 0
                UTIL.drawBar(x - bw / 2, y + size * 0.62, bw, 6,
                    frac, UTIL.hpColor(frac))
            end
        elseif opts.showEmpty then
            love.graphics.setColor(0.4, 0.45, 0.55, 0.35)
            love.graphics.setLineWidth(1)
            love.graphics.circle("line", x, y, size * 0.5)
            love.graphics.setFont(FONTS.small)
            love.graphics.printf(SLOTS.labels[slot], x - 60, y - FONTS.small:getHeight() / 2, 120, "center")
        end
    end
    love.graphics.setColor(1, 1, 1)
end

return MechView
