-- Lobby: shows who is connected; the host can start once there are enough
-- players (minimum 2, bots count), and can seat/kick server-side bots to
-- fill out the game.

local UTIL = require("src.util")
local UI = require("src.ui")
local PROTO = require("src.net.protocol")

local lobby = {}
local W = 1280
local MIN_PLAYERS = 2
local MAX_PLAYERS = 8 -- mirrors the server's cap; server still validates

function lobby:onEnter()
    self.startBtn = UI.Button.new({
        x = W / 2 - 160, y = 560, w = 320, h = 52,
        label = "START GAME", color = { 0.15, 0.40, 0.22 },
        onClick = function()
            netSend({ cmd = PROTO.C2S.START })
        end,
    })
    self.botBtn = UI.Button.new({
        x = W / 2 + 180, y = 560, w = 200, h = 52,
        label = "ADD BOT", color = { 0.34, 0.28, 0.13 },
        onClick = function()
            netSend({ cmd = PROTO.C2S.ADD_BOT })
        end,
    })
    self.leaveBtn = UI.Button.new({
        x = W / 2 - 160, y = 630, w = 320, h = 36,
        label = "LEAVE", font = FONTS.small,
        onClick = function() disconnectToMenu() end,
    })
    self.kickRects = {}
end

function lobby:draw()
    love.graphics.setFont(FONTS.big)
    love.graphics.setColor(UTIL.colors.accent)
    love.graphics.printf("HANGAR LOBBY", 0, 90, W, "center")

    UTIL.drawPanel(W / 2 - 220, 160, 440, 360, "PILOTS")

    self.kickRects = {}
    love.graphics.setFont(FONTS.med)
    for i, p in ipairs(GD.players) do
        local y = 200 + (i - 1) * 42
        local isYou = p.id == GD.playerId
        love.graphics.setColor(isYou and UTIL.colors.accent
            or (p.bot and UTIL.colors.dim or UTIL.colors.text))
        local label = p.name .. (p.host and "  [HOST]" or "")
            .. (p.bot and "  [BOT]" or "") .. (isYou and "  (you)" or "")
        love.graphics.print(label, W / 2 - 190, y)

        -- Host can kick bots: small button at the row's right edge.
        if GD.isHost and p.bot then
            local r = { x = W / 2 + 130, y = y - 3, w = 60, h = 26, id = p.id }
            self.kickRects[#self.kickRects + 1] = r
            local hover = UTIL.pointInRect(love.mouse.getX(), love.mouse.getY(),
                r.x, r.y, r.w, r.h)
            love.graphics.setColor(0.45, 0.16, 0.14, hover and 1.0 or 0.75)
            love.graphics.rectangle("fill", r.x, r.y, r.w, r.h, 4, 4)
            love.graphics.setColor(0.95, 0.75, 0.7)
            love.graphics.setFont(FONTS.small)
            love.graphics.printf("KICK", r.x, r.y + 6, r.w, "center")
            love.graphics.setFont(FONTS.med)
        end
    end

    local n = #GD.players
    love.graphics.setFont(FONTS.med)
    love.graphics.setColor(UTIL.colors.dim)
    if n < MIN_PLAYERS then
        love.graphics.printf(
            GD.isHost
                and ("waiting for pilots... add a bot or hold for humans (%d/%d minimum)")
                    :format(n, MIN_PLAYERS)
                or ("waiting for pilots... (%d/%d minimum)"):format(n, MIN_PLAYERS),
            0, 528, W, "center")
    elseif not GD.isHost then
        love.graphics.printf("waiting for the host to start...", 0, 528, W, "center")
    end

    self.startBtn.visible = GD.isHost
    self.startBtn.enabled = GD.isHost and n >= MIN_PLAYERS
    self.botBtn.visible = GD.isHost
    self.botBtn.enabled = GD.isHost and n < MAX_PLAYERS
    self.startBtn:draw()
    self.botBtn:draw()
    self.leaveBtn:draw()
    love.graphics.setColor(1, 1, 1)
end

function lobby:mousepressed(x, y, btn)
    self.startBtn:mousepressed(x, y, btn)
    self.botBtn:mousepressed(x, y, btn)
    self.leaveBtn:mousepressed(x, y, btn)
    if btn == 1 then
        for _, r in ipairs(self.kickRects) do
            if UTIL.pointInRect(x, y, r.x, r.y, r.w, r.h) then
                netSend({ cmd = PROTO.C2S.KICK, id = r.id })
                return
            end
        end
    end
end

return lobby
