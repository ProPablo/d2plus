-- Lobby: shows who is connected; the host can start once there are enough
-- players (currently a minimum of 2).

local UTIL = require("src.util")
local UI = require("src.ui")
local PROTO = require("src.net.protocol")

local lobby = {}
local W = 1280
local MIN_PLAYERS = 2

function lobby:onEnter()
    self.startBtn = UI.Button.new({
        x = W / 2 - 160, y = 560, w = 320, h = 52,
        label = "START GAME", color = { 0.15, 0.40, 0.22 },
        onClick = function()
            netSend({ cmd = PROTO.C2S.START })
        end,
    })
    self.leaveBtn = UI.Button.new({
        x = W / 2 - 160, y = 630, w = 320, h = 36,
        label = "LEAVE", font = FONTS.small,
        onClick = function() disconnectToMenu() end,
    })
end

function lobby:draw()
    love.graphics.setFont(FONTS.big)
    love.graphics.setColor(UTIL.colors.accent)
    love.graphics.printf("HANGAR LOBBY", 0, 90, W, "center")

    UTIL.drawPanel(W / 2 - 220, 160, 440, 360, "PILOTS")

    love.graphics.setFont(FONTS.med)
    for i, p in ipairs(GD.players) do
        local y = 200 + (i - 1) * 42
        local isYou = p.id == GD.playerId
        love.graphics.setColor(isYou and UTIL.colors.accent or UTIL.colors.text)
        local label = p.name .. (p.host and "  [HOST]" or "") .. (isYou and "  (you)" or "")
        love.graphics.print(label, W / 2 - 190, y)
    end

    local n = #GD.players
    love.graphics.setFont(FONTS.med)
    love.graphics.setColor(UTIL.colors.dim)
    if n < MIN_PLAYERS then
        love.graphics.printf(
            ("waiting for pilots... (%d/%d minimum)"):format(n, MIN_PLAYERS),
            0, 528, W, "center")
    elseif not GD.isHost then
        love.graphics.printf("waiting for the host to start...", 0, 528, W, "center")
    end

    self.startBtn.visible = GD.isHost
    self.startBtn.enabled = GD.isHost and n >= MIN_PLAYERS
    self.startBtn:draw()
    self.leaveBtn:draw()
    love.graphics.setColor(1, 1, 1)
end

function lobby:mousepressed(x, y, btn)
    self.startBtn:mousepressed(x, y, btn)
    self.leaveBtn:mousepressed(x, y, btn)
end

return lobby
