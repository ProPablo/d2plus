-- Spoils of war: see what you earned (or lost), spend scrap on new parts,
-- then continue to the next design phase.

local UTIL = require("src.util")
local UI = require("src.ui")
local ITEMS = require("src.data.items")
local IMAGES = require("src.game.images")
local PROTO = require("src.net.protocol")

local spoils = {}

local W = 1280
local CARD_W, CARD_H = 224, 268
local CARD_Y = 300
local CARD_GAP = 18

function spoils:onEnter()
    -- If the game already ended while we were watching the battle, skip ahead.
    if GD.gameover then
        self.machine:transitionTo("gameover")
        return
    end
    self.continued = false
    self.buyBtns = {}
    local shop = (GD.lastSpoils and GD.lastSpoils.shop) or {}
    local total = #shop * CARD_W + (#shop - 1) * CARD_GAP
    local x0 = (W - total) / 2
    for i = 1, #shop do
        local cx = x0 + (i - 1) * (CARD_W + CARD_GAP)
        self.buyBtns[i] = UI.Button.new({
            x = cx + 24, y = CARD_Y + CARD_H - 46, w = CARD_W - 48, h = 34,
            label = "BUY", font = FONTS.small, color = { 0.16, 0.42, 0.22 },
            onClick = function()
                netSend({ cmd = PROTO.C2S.BUY, index = i })
            end,
        })
        self.buyBtns[i].cardX = cx
    end
    self.continueBtn = UI.Button.new({
        x = W / 2 - 170, y = 630, w = 340, h = 56,
        label = "CONTINUE", color = { 0.15, 0.35, 0.40 },
        onClick = function()
            if not self.continued then
                self.continued = true
                netSend({ cmd = PROTO.C2S.CONTINUE })
            end
        end,
    })
end

function spoils:update(dt)
    self.continueBtn.enabled = not self.continued
    self.continueBtn.label = self.continued and "WAITING FOR OTHER PILOTS..." or "CONTINUE"
end

function spoils:draw()
    local c = UTIL.colors
    local sp = GD.lastSpoils
    if not sp then return end

    love.graphics.setFont(FONTS.huge)
    love.graphics.setColor(c.scrap)
    love.graphics.printf("SPOILS OF WAR", 0, 40, W, "center")

    love.graphics.setFont(FONTS.med)
    if sp.bye then
        love.graphics.setColor(c.dim)
        love.graphics.printf("Odd pilot out - you sat this round in the hangar.", 0, 108, W, "center")
    end

    -- Summary strip.
    UTIL.drawPanel(W / 2 - 340, 150, 680, 110)
    love.graphics.setFont(FONTS.big)
    love.graphics.setColor(c.scrap)
    love.graphics.printf("+" .. tostring(sp.scrapEarned) .. " scrap", W / 2 - 340, 172, 226, "center")
    if (sp.damageTaken or 0) > 0 then
        love.graphics.setColor(c.bad)
        love.graphics.printf("-" .. tostring(sp.damageTaken) .. " core", W / 2 - 113, 172, 226, "center")
    else
        love.graphics.setColor(c.good)
        love.graphics.printf("core intact", W / 2 - 113, 172, 226, "center")
    end
    love.graphics.setColor(c.good)
    love.graphics.printf("CORE " .. tostring(sp.health), W / 2 + 114, 172, 226, "center")
    love.graphics.setFont(FONTS.med)
    love.graphics.setColor(c.dim)
    love.graphics.printf("your scrap: " .. tostring(GD.scrap), W / 2 - 340, 222, 680, "center")

    -- Shop cards.
    local mx, my = love.mouse.getPosition()
    local hoverDef = nil
    for i, offer in ipairs(sp.shop or {}) do
        local btn = self.buyBtns[i]
        if btn then
            local x = btn.cardX
            local def = ITEMS.byId[offer.itemId]
            UTIL.drawPanel(x, CARD_Y, CARD_W, CARD_H)
            if def then
                -- Hovering the card body (not the BUY button) reveals the
                -- item's description — spoils showed only the stat line before.
                if UTIL.pointInRect(mx, my, x, CARD_Y, CARD_W, CARD_H - 52) then
                    hoverDef = def
                end
                local tc = ITEMS.tierColor[def.tier]
                love.graphics.setColor(tc)
                love.graphics.setFont(FONTS.small)
                love.graphics.printf(def.tier:upper(), x, CARD_Y + 10, CARD_W, "center")
                UTIL.drawImageFitted(IMAGES.get(def.image), x + CARD_W / 2, CARD_Y + 92, 104,
                    { alpha = offer.sold and 0.3 or 1 })
                love.graphics.setFont(FONTS.med)
                love.graphics.setColor(c.text)
                love.graphics.printf(def.name, x + 6, CARD_Y + 152, CARD_W - 12, "center")
                love.graphics.setFont(FONTS.small)
                love.graphics.setColor(c.dim)
                love.graphics.printf(
                    ("ATK %d  HP %d  AGR %d"):format(def.attack, def.health, def.aggro),
                    x + 6, CARD_Y + 178, CARD_W - 12, "center")
                love.graphics.setColor(c.scrap)
                love.graphics.printf(tostring(offer.cost) .. " scrap", x, CARD_Y + 198, CARD_W, "center")

                btn.enabled = (not offer.sold) and GD.scrap >= offer.cost and not self.continued
                btn.label = offer.sold and "SOLD" or "BUY"
                btn:draw()
            end
        end
    end

    if #(sp.shop or {}) > 0 then
        love.graphics.setFont(FONTS.small)
        love.graphics.setColor(c.dim)
        love.graphics.printf("hover a part to read what it does", 0, CARD_Y + CARD_H + 8, W, "center")
    end

    self.continueBtn:draw()

    -- Tooltip last, so it floats above the cards and the hint.
    if hoverDef then
        UTIL.drawItemTooltip(hoverDef, mx, my, ITEMS.tierColor)
    end
    love.graphics.setColor(1, 1, 1)
end

function spoils:mousepressed(x, y, btn)
    for _, b in ipairs(self.buyBtns) do
        if b:mousepressed(x, y, btn) then return end
    end
    self.continueBtn:mousepressed(x, y, btn)
end

function spoils:keypressed(key)
    if key == "return" or key == "kpenter" then
        self.continueBtn.onClick()
    end
end

return spoils
