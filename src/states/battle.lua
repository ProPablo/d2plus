-- Battle phase: plays back the server-computed battle script.
-- Your mech is always drawn on the left. Each turn the attacking part lunges
-- at its target, damage numbers float up, destroyed parts grey out and sag.
-- Hover any part — yours or the enemy's — for its stats and ability.
-- Hold SPACE to fast-forward, S to skip to the result.

local UTIL = require("src.util")
local ITEMS = require("src.data.items")
local MechView = require("src.game.mechview")

local battle = {}

local W, H = 1280, 720
local TURN_DUR = 0.95
local INTRO_DUR = 1.4

local function viewLoadout(wire)
    local out = {}
    for slot, p in pairs(wire or {}) do
        local def = ITEMS.byId[p.itemId]
        if def then
            out[slot] = { item = def, hp = p.maxHp, maxHp = p.maxHp, destroyed = false }
        end
    end
    return out
end

function battle:onEnter(msg)
    self.msg = msg
    self.t = 0
    self.turnIndex = 1
    self.turnTimer = 0
    self.applied = false
    self.intro = INTRO_DUR
    self.done = false
    self.floaters = {}

    -- "left" is always you.
    local mine = (msg.yourSide == "A") and msg.a or msg.b
    local theirs = (msg.yourSide == "A") and msg.b or msg.a
    self.leftName, self.rightName = mine.name, theirs.name
    self.leftSide = msg.yourSide
    self.youWon = (msg.winner == msg.yourSide)

    self.left = MechView.new({ x = 330, y = 360, facing = 1, scale = 0.9,
        loadout = viewLoadout(mine.loadout) })
    self.right = MechView.new({ x = 950, y = 360, facing = -1, scale = 0.9,
        loadout = viewLoadout(theirs.loadout) })
end

function battle:mechFor(side)
    if side == self.leftSide then return self.left end
    return self.right
end

function battle:applyTurn(turn)
    local defender = self:mechFor(turn.side == "A" and "B" or "A")
    local part = defender.loadout[turn.target]
    if part then
        part.hp = turn.hpAfter
        if turn.destroyed then part.destroyed = true end
    end
    local tx, ty = defender:partPos(turn.target, self.t)
    self.floaters[#self.floaters + 1] = {
        x = tx, y = ty - 40, age = 0,
        text = "-" .. tostring(turn.damage),
        color = turn.destroyed and UTIL.colors.bad or UTIL.colors.warn,
        big = turn.destroyed,
    }
    defender.shake[turn.target] = 7
end

function battle:skipToEnd()
    local turns = self.msg.turns
    -- Finish the in-flight turn, then the rest.
    if self.turnIndex <= #turns and self.applied then
        self.turnIndex = self.turnIndex + 1
    end
    for i = self.turnIndex, #turns do
        self:applyTurn(turns[i])
    end
    self.turnIndex = #turns + 1
    self.left.offsets, self.right.offsets = {}, {}
    self.floaters = {}
    self.intro = 0
end

function battle:finishAndContinue()
    if GD.pendingGameover then
        GD.pendingGameover = false
        self.machine:transitionTo("gameover")
    else
        self.machine:transitionTo("spoils")
    end
end

function battle:update(dt)
    self.t = self.t + dt
    local speed = love.keyboard.isDown("space") and 3 or 1
    dt = dt * speed

    for _, mv in ipairs({ self.left, self.right }) do
        for slot, mag in pairs(mv.shake) do
            mv.shake[slot] = math.max(0, mag - dt * 18)
        end
    end
    for i = #self.floaters, 1, -1 do
        local f = self.floaters[i]
        f.age = f.age + dt
        f.y = f.y - dt * 30
        if f.age > 1.2 then table.remove(self.floaters, i) end
    end

    if self.intro > 0 then
        self.intro = self.intro - dt
        return
    end

    local turns = self.msg.turns
    if self.turnIndex > #turns then
        self.done = true
        self.left.offsets, self.right.offsets = {}, {}
        return
    end

    local turn = turns[self.turnIndex]
    self.turnTimer = self.turnTimer + dt
    local p = math.min(self.turnTimer / TURN_DUR, 1)

    -- Lunge: attacker moves toward the target and back on a sine arc.
    local attacker = self:mechFor(turn.side)
    local defender = self:mechFor(turn.side == "A" and "B" or "A")
    attacker.offsets[turn.attacker] = nil
    local ax, ay = attacker:partPos(turn.attacker, self.t)
    local tx, ty = defender:partPos(turn.target, self.t)
    local f = math.sin(p * math.pi) * 0.55
    attacker.offsets[turn.attacker] = { x = (tx - ax) * f, y = (ty - ay) * f }

    if p >= 0.5 and not self.applied then
        self.applied = true
        self:applyTurn(turn)
    end
    if p >= 1 then
        attacker.offsets[turn.attacker] = nil
        self.turnIndex = self.turnIndex + 1
        self.turnTimer = 0
        self.applied = false
    end
end

function battle:draw()
    local c = UTIL.colors
    love.graphics.setFont(FONTS.big)
    love.graphics.setColor(c.accent)
    love.graphics.printf("ROUND " .. tostring(self.msg.round) .. "  -  BATTLE", 0, 14, W, "center")

    love.graphics.setFont(FONTS.med)
    love.graphics.setColor(c.good)
    love.graphics.print(self.leftName .. "  (you)", 60, 60)
    love.graphics.setColor(c.bad)
    love.graphics.printf(self.rightName, 0, 60, W - 60, "right")

    if self.intro > 0 then
        love.graphics.setFont(FONTS.huge)
        love.graphics.setColor(c.text)
        love.graphics.printf("VS", 0, 320, W, "center")
    end

    self.left:draw(self.t, { showBars = true })
    self.right:draw(self.t, { showBars = true })

    for _, f in ipairs(self.floaters) do
        local alpha = 1 - math.max(0, f.age - 0.6) / 0.6
        love.graphics.setFont(f.big and FONTS.big or FONTS.med)
        love.graphics.setColor(f.color[1], f.color[2], f.color[3], alpha)
        love.graphics.print(f.text, f.x, f.y)
    end

    love.graphics.setFont(FONTS.small)
    love.graphics.setColor(c.dim)
    local turns = self.msg.turns
    local shown = math.min(self.turnIndex, #turns)
    love.graphics.printf(
        ("turn %d / %d      hover a part for info   hold SPACE: fast-forward   S: skip"):format(shown, #turns),
        0, 690, W, "center")

    if self.done then
        love.graphics.setColor(0, 0, 0, 0.55)
        love.graphics.rectangle("fill", 0, 280, W, 170)
        love.graphics.setFont(FONTS.huge)
        love.graphics.setColor(self.youWon and c.good or c.bad)
        love.graphics.printf(self.youWon and "VICTORY" or "DEFEAT", 0, 305, W, "center")
        love.graphics.setFont(FONTS.med)
        love.graphics.setColor(c.text)
        love.graphics.printf("click or press ENTER for the spoils of war", 0, 375, W, "center")
    end

    -- Part inspection tooltip, both mechs.
    local mx, my = love.mouse.getPosition()
    local mv, slot = self:hoveredPart(mx, my)
    if mv then
        self:drawTooltip(mv, slot, mx, my)
    end
    love.graphics.setColor(1, 1, 1)
end

function battle:hoveredPart(mx, my)
    for _, mv in ipairs({ self.left, self.right }) do
        local slot = mv:partAt(mx, my, self.t)
        if slot then return mv, slot end
    end
end

function battle:drawTooltip(mv, slot, mx, my)
    local c = UTIL.colors
    local part = mv.loadout[slot]
    local def = part.item

    local w = 300
    local _, wrapped = FONTS.small:getWrap(def.ability, w - 24)
    local h = 100 + #wrapped * FONTS.small:getHeight()
    local x = UTIL.clamp(mx + 18, 6, W - w - 6)
    local y = UTIL.clamp(my + 18, 6, H - h - 6)

    love.graphics.setColor(0.05, 0.06, 0.09, 0.96)
    love.graphics.rectangle("fill", x, y, w, h, 6, 6)
    love.graphics.setColor(c.outline)
    love.graphics.rectangle("line", x, y, w, h, 6, 6)

    love.graphics.setFont(FONTS.med)
    love.graphics.setColor(mv == self.left and c.good or c.bad)
    love.graphics.print(def.name, x + 12, y + 8)
    love.graphics.setFont(FONTS.small)
    love.graphics.setColor(ITEMS.tierColor[def.tier])
    love.graphics.print(def.tier:upper() .. "  /  " .. def.itemType:upper(), x + 12, y + 32)

    if part.destroyed then
        love.graphics.setColor(c.bad)
        love.graphics.print("DESTROYED", x + 12, y + 52)
    else
        local frac = part.maxHp > 0 and part.hp / part.maxHp or 0
        love.graphics.setColor(UTIL.hpColor(frac))
        love.graphics.print(("HP %d / %d"):format(part.hp, part.maxHp), x + 12, y + 52)
    end
    love.graphics.setColor(c.warn)
    love.graphics.print(("ATK %d    AGGRO %d"):format(def.attack, def.aggro), x + 130, y + 52)

    love.graphics.setColor(c.dim)
    love.graphics.printf(def.ability, x + 12, y + 76, w - 24, "left")
end

function battle:mousepressed(_, _, btn)
    if btn == 1 and self.done then self:finishAndContinue() end
end

function battle:keypressed(key)
    if key == "s" and not self.done then self:skipToEnd() end
    if (key == "return" or key == "kpenter") and self.done then self:finishAndContinue() end
end

return battle
