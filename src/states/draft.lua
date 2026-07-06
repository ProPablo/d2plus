-- Starting-item draft: the opening decision. You own nothing; pick exactly
-- one part from a few scrapyard offers and that is all you start the game
-- with. The ability text is shown on each card because this choice is the
-- whole point — no hunting through tooltips.

local UTIL = require("src.util")
local UI = require("src.ui")
local ITEMS = require("src.data.items")
local IMAGES = require("src.game.images")
local PROTO = require("src.net.protocol")

local draft = {}

local W, H = 1280, 720
local CARD_W, CARD_H = 260, 366
local CARD_Y = 200
local CARD_GAP = 26

function draft:onEnter()
    self.picked = false
    self.pickBtns = {}
    self:build()
end

-- (Re)build the pick buttons from the current choices. Called on enter and
-- whenever a DRAFT message arrives (choices may land a frame after the phase
-- switch).
function draft:build()
    local choices = (GD.draft and GD.draft.choices) or {}
    if #choices == #self.pickBtns then return end
    self.pickBtns = {}
    local total = #choices * CARD_W + math.max(0, #choices - 1) * CARD_GAP
    local x0 = (W - total) / 2
    for i = 1, #choices do
        local cx = x0 + (i - 1) * (CARD_W + CARD_GAP)
        local b = UI.Button.new({
            x = cx + 26, y = CARD_Y + CARD_H - 48, w = CARD_W - 52, h = 36,
            label = "SELECT", color = { 0.16, 0.42, 0.22 },
            onClick = function() self:pick(i) end,
        })
        b.cardX = cx
        self.pickBtns[i] = b
    end
end

function draft:pick(i)
    if self.picked then return end
    local choices = (GD.draft and GD.draft.choices) or {}
    if not choices[i] then return end
    self.picked = true
    netSend({ cmd = PROTO.C2S.PICK, index = i })
end

function draft:update()
    self:build()
end

function draft:draw()
    local c = UTIL.colors
    love.graphics.setFont(FONTS.huge)
    love.graphics.setColor(c.accent)
    love.graphics.printf("SALVAGE YOUR FIRST PART", 0, 54, W, "center")

    love.graphics.setFont(FONTS.med)
    love.graphics.setColor(c.dim)
    love.graphics.printf(
        "You start from nothing. Choose ONE part to build around — you can buy more after your first fight.",
        W / 2 - 460, 128, 920, "center")

    local choices = (GD.draft and GD.draft.choices) or {}
    local mx, my = love.mouse.getPosition()
    for i, itemId in ipairs(choices) do
        local btn = self.pickBtns[i]
        local def = ITEMS.byId[itemId]
        if btn and def then
            local x = btn.cardX
            local hover = UTIL.pointInRect(mx, my, x, CARD_Y, CARD_W, CARD_H)
            UTIL.drawPanel(x, CARD_Y, CARD_W, CARD_H)
            if hover and not self.picked then
                love.graphics.setColor(c.accent)
                love.graphics.rectangle("line", x, CARD_Y, CARD_W, CARD_H, 8, 8)
            end

            local tc = ITEMS.tierColor[def.tier]
            love.graphics.setColor(tc)
            love.graphics.setFont(FONTS.small)
            love.graphics.printf(def.tier:upper() .. "  /  " .. def.itemType:upper(),
                x, CARD_Y + 12, CARD_W, "center")

            UTIL.drawImageFitted(IMAGES.get(def.image), x + CARD_W / 2, CARD_Y + 92, 100)

            love.graphics.setFont(FONTS.med)
            love.graphics.setColor(c.text)
            love.graphics.printf(def.name, x + 8, CARD_Y + 150, CARD_W - 16, "center")

            love.graphics.setFont(FONTS.small)
            love.graphics.setColor(c.warn)
            love.graphics.printf(("ATK %d    HP %d    AGR %d"):format(def.attack, def.health, def.aggro),
                x + 8, CARD_Y + 178, CARD_W - 16, "center")

            love.graphics.setColor(c.dim)
            love.graphics.printf(def.ability, x + 16, CARD_Y + 204, CARD_W - 32, "center")

            -- Number hotkey hint.
            love.graphics.setColor(c.outline)
            love.graphics.printf("[" .. i .. "]", x + 8, CARD_Y + 12, CARD_W - 16, "left")

            btn.enabled = not self.picked
            btn.label = "SELECT"
            btn:draw()
        end
    end

    love.graphics.setFont(FONTS.med)
    if self.picked then
        love.graphics.setColor(c.dim)
        love.graphics.printf(
            ("locked in - waiting for other pilots... (%d/%d)"):format(
                GD.pickedCount or 0, GD.total or 0),
            0, CARD_Y + CARD_H + 20, W, "center")
    else
        love.graphics.setColor(c.scrap)
        love.graphics.printf("press 1-" .. tostring(#choices) .. " or click SELECT",
            0, CARD_Y + CARD_H + 20, W, "center")
    end
    love.graphics.setColor(1, 1, 1)
end

function draft:mousepressed(x, y, btn)
    if btn ~= 1 then return end
    for _, b in ipairs(self.pickBtns) do
        if b:mousepressed(x, y, btn) then return end
    end
end

function draft:keypressed(key)
    local n = tonumber(key)
    if n then self:pick(n) end
end

return draft
