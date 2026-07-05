-- Game over. The server has already reset itself into a fresh lobby with
-- everyone still connected, so a rematch is one click away.

local UTIL = require("src.util")
local UI = require("src.ui")

local gameover = {}
local W = 1280

function gameover:onEnter()
    self.result = GD.gameover or {}
    self.won = self.result.winnerId == GD.playerId

    self.rematchBtn = UI.Button.new({
        x = W / 2 - 160, y = 460, w = 320, h = 52,
        label = "REMATCH LOBBY", color = { 0.15, 0.40, 0.22 },
        onClick = function()
            GD.gameover = nil
            GD.pendingGameover = false
            GD.lastSpoils = nil
            self.machine:transitionTo("lobby")
        end,
    })
    self.leaveBtn = UI.Button.new({
        x = W / 2 - 160, y = 530, w = 320, h = 40,
        label = "LEAVE", font = FONTS.small,
        onClick = function() disconnectToMenu() end,
    })
end

function gameover:draw()
    local c = UTIL.colors
    love.graphics.setFont(FONTS.huge)
    love.graphics.setColor(self.won and c.good or c.bad)
    love.graphics.printf(self.won and "VICTORY" or "DEFEAT", 0, 200, W, "center")

    love.graphics.setFont(FONTS.big)
    love.graphics.setColor(c.text)
    love.graphics.printf(
        (self.result.winnerName or "nobody") .. " is the last mech standing",
        0, 290, W, "center")

    self.rematchBtn.enabled = NET ~= nil
    self.rematchBtn:draw()
    self.leaveBtn:draw()
    love.graphics.setColor(1, 1, 1)
end

function gameover:mousepressed(x, y, btn)
    self.rematchBtn:mousepressed(x, y, btn)
    self.leaveBtn:mousepressed(x, y, btn)
end

return gameover
