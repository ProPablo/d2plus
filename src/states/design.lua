-- Design phase. Layout follows main_ui_screenshot.png:
--   top bar   : resources (scrap / core health) + navigation
--   left      : the six part slots with item stats
--   centre    : the mech itself, parts floating apart Rayman-style
--   right     : inventory
--   bottom    : selected item image + description
--
-- Interaction: drag and drop. Drag an item from the inventory onto a slot row
-- or straight onto the body part; drag an installed part to another slot to
-- move it, or off the mech to strip it. A plain click (no movement) selects
-- the item for inspection; right-click also strips.

local UTIL = require("src.util")
local UI = require("src.ui")
local ITEMS = require("src.data.items")
local SLOTS = require("src.game.slots")
local IMAGES = require("src.game.images")
local MechView = require("src.game.mechview")
local PROTO = require("src.net.protocol")

local design = {}

local W, H = 1280, 720
local LEFT = { x = 16, y = 64, w = 330, h = 560 }
local ROWH = 90
local INV = { x = 955, y = 64, w = 310, h = 470, cols = 4, cell = 72 }
local DETAIL = { x = 360, y = 560, w = 580, h = 148 }

function design:onEnter()
    self.t = 0
    self.selectedUid = nil
    self.drag = nil
    self.invScroll = 0
    self.sentReady = false
    self.mech = MechView.new({ x = 645, y = 330, facing = 1, scale = 0.95 })

    self.readyBtn = UI.Button.new({
        x = INV.x, y = 560, w = INV.w, h = 64,
        label = "READY FOR BATTLE", color = { 0.16, 0.42, 0.22 },
        onClick = function() self:sendReady() end,
    })
    self.mapBtn = UI.Button.new({
        x = W - 130, y = 10, w = 114, h = 34, label = "MAP [soon]",
        font = FONTS.small, enabled = false,
    })
end

function design:sendReady()
    if self.sentReady then return end
    self.sentReady = true
    netSend({ cmd = PROTO.C2S.READY })
end

------------------------------------------------------------------ helpers

local function invByUid(uid)
    for _, e in ipairs(GD.inventory) do
        if e.uid == uid then return e end
    end
end

local function itemForUid(uid)
    local e = uid and invByUid(uid)
    return e and ITEMS.byId[e.itemId] or nil
end

-- slot equipped by this uid, if any
local function slotOfUid(uid)
    for slot, u in pairs(GD.loadout) do
        if u == uid then return slot end
    end
end

function design:syncMech()
    local lo = {}
    for _, slot in ipairs(SLOTS.order) do
        local def = itemForUid(GD.loadout[slot])
        if def then
            lo[slot] = { item = def, hp = def.health, maxHp = def.health }
        end
    end
    self.mech.loadout = lo
end

------------------------------------------------------------------ update/draw

function design:update(dt)
    self.t = self.t + dt
    self:syncMech()
    self.readyBtn.enabled = not self.sentReady
    self.readyBtn.label = self.sentReady
        and ("WAITING (%d/%d)"):format(GD.readyCount, GD.total)
        or "READY FOR BATTLE"
end

local function drawTopBar()
    local c = UTIL.colors
    love.graphics.setFont(FONTS.big)
    love.graphics.setColor(c.scrap)
    love.graphics.print("SCRAP: " .. tostring(GD.scrap), 20, 8)
    love.graphics.setColor(c.good)
    love.graphics.print("CORE: " .. tostring(GD.health), 250, 8)
    love.graphics.setColor(c.text)
    love.graphics.print("ROUND " .. tostring(GD.round), 460, 8)
    love.graphics.setFont(FONTS.med)
    love.graphics.setColor(c.accent)
    love.graphics.printf("DESIGN PHASE - build your mech", 0, 14, W - 150, "right")
end

function design:slotRowRect(i)
    return LEFT.x + 8, LEFT.y + 28 + (i - 1) * ROWH, LEFT.w - 16, ROWH - 8
end

function design:drawSlotRows(mx, my)
    UTIL.drawPanel(LEFT.x, LEFT.y, LEFT.w, LEFT.h, "LOADOUT")
    for i, slot in ipairs(SLOTS.order) do
        local x, y, w, h = self:slotRowRect(i)
        local uid = GD.loadout[slot]
        local def = itemForUid(uid)
        local hover = UTIL.pointInRect(mx, my, x, y, w, h)

        love.graphics.setColor(hover and UTIL.colors.panelLight or { 0.09, 0.10, 0.14 })
        love.graphics.rectangle("fill", x, y, w, h, 5, 5)
        if (self.selectedUid or self:dragActive()) and hover then
            love.graphics.setColor(UTIL.colors.accent)
        else
            love.graphics.setColor(UTIL.colors.outline)
        end
        love.graphics.rectangle("line", x, y, w, h, 5, 5)

        love.graphics.setFont(FONTS.small)
        love.graphics.setColor(UTIL.colors.accent)
        love.graphics.print(SLOTS.labels[slot], x + 8, y + 5)

        if def then
            UTIL.drawImageFitted(IMAGES.get(def.image), x + 30, y + h - 32, 44)
            love.graphics.setFont(FONTS.med)
            love.graphics.setColor(UTIL.colors.text)
            love.graphics.print(def.name, x + 62, y + 22)
            love.graphics.setFont(FONTS.small)
            love.graphics.setColor(UTIL.colors.dim)
            love.graphics.print(
                ("ATK %d   HP %d   AGR %d"):format(def.attack, def.health, def.aggro),
                x + 62, y + 46)
            if hover then
                love.graphics.setColor(UTIL.colors.bad)
                love.graphics.print("R-CLICK TO STRIP", x + 62, y + 64)
            end
        else
            love.graphics.setFont(FONTS.med)
            love.graphics.setColor(UTIL.colors.dim)
            love.graphics.print("- empty -", x + 62, y + 32)
        end
    end
end

-- Grid cells live in a scrollable viewport (a full dev-mode inventory is
-- taller than the panel).
local INV_VIEW = { y = INV.y + 26, h = INV.h - 34 }

function design:invMaxScroll()
    local rows = math.ceil(#GD.inventory / INV.cols)
    local content = rows * (INV.cell + 3) - 3
    return math.max(0, content + 4 - INV_VIEW.h)
end

function design:invCellRect(i)
    local col = (i - 1) % INV.cols
    local row = math.floor((i - 1) / INV.cols)
    return INV.x + 10 + col * (INV.cell + 3),
        INV.y + 30 + row * (INV.cell + 3) - self.invScroll, INV.cell, INV.cell
end

function design:invCellVisible(y, h)
    return y + h > INV_VIEW.y and y < INV_VIEW.y + INV_VIEW.h
end

function design:drawInventory(mx, my)
    UTIL.drawPanel(INV.x, INV.y, INV.w, INV.h, "INVENTORY")
    love.graphics.setScissor(INV.x + 1, INV_VIEW.y, INV.w - 2, INV_VIEW.h)
    for i, e in ipairs(GD.inventory) do
        local x, y, w, h = self:invCellRect(i)
        local def = ITEMS.byId[e.itemId]
        if def and self:invCellVisible(y, h) then
            local equippedSlot = slotOfUid(e.uid)
            local selected = self.selectedUid == e.uid
            local hover = UTIL.pointInRect(mx, my, x, y, w, h)

            love.graphics.setColor(hover and UTIL.colors.panelLight or { 0.09, 0.10, 0.14 })
            love.graphics.rectangle("fill", x, y, w, h, 5, 5)
            local tc = ITEMS.tierColor[def.tier]
            love.graphics.setColor(selected and UTIL.colors.accent or tc)
            love.graphics.setLineWidth(selected and 2 or 1)
            love.graphics.rectangle("line", x, y, w, h, 5, 5)
            love.graphics.setLineWidth(1)

            UTIL.drawImageFitted(IMAGES.get(def.image), x + w / 2, y + h / 2 - 4,
                w - 16, { alpha = equippedSlot and 0.45 or 1 })

            if equippedSlot then
                love.graphics.setFont(FONTS.small)
                love.graphics.setColor(UTIL.colors.accent)
                love.graphics.printf(SLOTS.labels[equippedSlot], x, y + h - 16, w, "center")
            end
        end
    end
    love.graphics.setScissor()

    local maxScroll = self:invMaxScroll()
    if maxScroll > 0 then
        local track = INV_VIEW.h - 8
        local knob = math.max(24, track * INV_VIEW.h / (INV_VIEW.h + maxScroll))
        local ky = INV_VIEW.y + 4 + (track - knob) * (self.invScroll / maxScroll)
        love.graphics.setColor(UTIL.colors.outline)
        love.graphics.rectangle("fill", INV.x + INV.w - 7, INV_VIEW.y + 4, 3, track, 2, 2)
        love.graphics.setColor(UTIL.colors.accent)
        love.graphics.rectangle("fill", INV.x + INV.w - 7, ky, 3, knob, 2, 2)
    end
end

function design:drawDetail()
    UTIL.drawPanel(DETAIL.x, DETAIL.y, DETAIL.w, DETAIL.h, "ITEM DESCRIPTION")
    local def = itemForUid(self.selectedUid)
    if not def then
        love.graphics.setFont(FONTS.med)
        love.graphics.setColor(UTIL.colors.dim)
        love.graphics.printf(
            "Drag items from the inventory onto a slot (or straight onto the body part).\nDrag an installed part off the mech to strip it - right-click works too. Click an item to inspect it.",
            DETAIL.x + 20, DETAIL.y + 50, DETAIL.w - 40, "center")
        return
    end
    UTIL.drawImageFitted(IMAGES.get(def.image), DETAIL.x + 66, DETAIL.y + DETAIL.h / 2 + 6, 96)
    local tx = DETAIL.x + 132
    love.graphics.setFont(FONTS.med)
    love.graphics.setColor(UTIL.colors.text)
    love.graphics.print(def.name, tx, DETAIL.y + 28)
    love.graphics.setFont(FONTS.small)
    love.graphics.setColor(ITEMS.tierColor[def.tier])
    love.graphics.print(def.tier:upper() .. "  /  " .. def.itemType:upper(), tx + 200, DETAIL.y + 32)
    love.graphics.setColor(UTIL.colors.warn)
    love.graphics.print(
        ("ATTACK %d    HEALTH %d    AGGRO %d"):format(def.attack, def.health, def.aggro),
        tx, DETAIL.y + 54)
    love.graphics.setColor(UTIL.colors.dim)
    love.graphics.printf(def.ability, tx, DETAIL.y + 78, DETAIL.w - (tx - DETAIL.x) - 20, "left")
end

function design:draw()
    local mx, my = love.mouse.getPosition()
    drawTopBar()
    self.mapBtn:draw()
    self:drawSlotRows(mx, my)
    self.mech:draw(self.t, { showEmpty = true })
    self:drawInventory(mx, my)
    self:drawDetail()
    self.readyBtn:draw()

    love.graphics.setFont(FONTS.small)
    love.graphics.setColor(UTIL.colors.dim)
    love.graphics.printf(("pilot: %s"):format(GD.name), 0, H - 24, W - 16, "right")

    -- Drag ghost follows the cursor once the drag is a real drag.
    if self:dragActive() then
        local slot = self:slotAt(mx, my)
        if slot then
            local px, py = self.mech:partPos(slot, self.t)
            love.graphics.setColor(UTIL.colors.accent[1], UTIL.colors.accent[2], UTIL.colors.accent[3], 0.5)
            love.graphics.setLineWidth(2)
            love.graphics.circle("line", px, py, self.mech:partRadius(slot) + 6)
            love.graphics.setLineWidth(1)
        end
        UTIL.drawImageFitted(IMAGES.get(self.drag.def.image), mx, my, 58, { alpha = 0.85 })
    end
    love.graphics.setColor(1, 1, 1)
end

------------------------------------------------------------------ input

function design:slotAt(mx, my)
    for i, slot in ipairs(SLOTS.order) do
        local x, y, w, h = self:slotRowRect(i)
        if UTIL.pointInRect(mx, my, x, y, w, h) then return slot end
    end
    -- The mech's floating parts are click targets too.
    for _, slot in ipairs(SLOTS.order) do
        local px, py = self.mech:partPos(slot, self.t)
        local r = self.mech:partRadius(slot)
        if (mx - px) ^ 2 + (my - py) ^ 2 <= r * r then return slot end
    end
end

-- A drag becomes "active" (ghost, drop targets) once the cursor has actually
-- travelled; before that it's just a potential click.
local DRAG_THRESHOLD_SQ = 36

function design:dragActive()
    if not self.drag or self.sentReady then return false end
    local mx, my = love.mouse.getPosition()
    return (mx - self.drag.px) ^ 2 + (my - self.drag.py) ^ 2 > DRAG_THRESHOLD_SQ
end

function design:mousepressed(mx, my, btn)
    if self.readyBtn:mousepressed(mx, my, btn) then return end

    local slot = self:slotAt(mx, my)

    if btn == 2 then
        if slot and GD.loadout[slot] and not self.sentReady then
            netSend({ cmd = PROTO.C2S.UNEQUIP, slot = slot })
        end
        return
    end
    if btn ~= 1 then return end

    -- Pick up from the inventory (only through the scrolled viewport)...
    if UTIL.pointInRect(mx, my, INV.x, INV_VIEW.y, INV.w, INV_VIEW.h) then
        for i, e in ipairs(GD.inventory) do
            local x, y, w, h = self:invCellRect(i)
            if UTIL.pointInRect(mx, my, x, y, w, h) then
                local def = ITEMS.byId[e.itemId]
                if def then
                    self.drag = { uid = e.uid, def = def, from = "inventory", px = mx, py = my }
                end
                return
            end
        end
    end

    -- ...or lift an installed part off the mech / its slot row.
    if slot and GD.loadout[slot] then
        local uid = GD.loadout[slot]
        local def = itemForUid(uid)
        if def then
            self.drag = { uid = uid, def = def, from = slot, px = mx, py = my }
        end
    end
end

function design:mousereleased(mx, my, btn)
    if btn ~= 1 then return end
    local d = self.drag
    self.drag = nil
    local slot = self:slotAt(mx, my)

    local moved = d and ((mx - d.px) ^ 2 + (my - d.py) ^ 2 > DRAG_THRESHOLD_SQ)
    if d and moved then
        if self.sentReady then return end
        if slot then
            if d.from ~= slot then
                netSend({ cmd = PROTO.C2S.EQUIP, slot = slot, uid = d.uid })
            end
        elseif d.from ~= "inventory" then
            -- Dragged an installed part off the mech: strip it.
            netSend({ cmd = PROTO.C2S.UNEQUIP, slot = d.from })
        end
        self.selectedUid = nil
        return
    end

    if d then
        -- Plain click on an item: toggle inspection.
        self.selectedUid = (self.selectedUid ~= d.uid) and d.uid or nil
        return
    end

    -- Click-to-place still works: item selected, then click an empty slot.
    if slot and self.selectedUid and not self.sentReady then
        netSend({ cmd = PROTO.C2S.EQUIP, slot = slot, uid = self.selectedUid })
        self.selectedUid = nil
    end
end

function design:wheelmoved(_, dy)
    local mx, my = love.mouse.getPosition()
    if UTIL.pointInRect(mx, my, INV.x, INV.y, INV.w, INV.h) then
        self.invScroll = UTIL.clamp(self.invScroll - dy * 40, 0, self:invMaxScroll())
    end
end

function design:keypressed(key)
    if key == "return" then self:sendReady() end
    if key == "escape" then self.selectedUid = nil end
end

return design
