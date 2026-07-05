-- Main menu: pick a pilot name, enter the server address, connect.

local UTIL = require("src.util")
local UI = require("src.ui")
local NetClient = require("src.net.client")
local PROTO = require("src.net.protocol")

local menu = {}

local W, H = 1280, 720

function menu:onEnter(message)
    self.status = message
    self.statusColor = message and UTIL.colors.bad or UTIL.colors.dim

    if not self.nameInput then
        self.nameInput = UI.TextInput.new({
            x = W / 2 - 160, y = 320, w = 320, h = 40,
            label = "PILOT NAME", maxLen = 16,
            text = ARGS.name or ("PILOT-" .. tostring(math.random(100, 999))),
        })
        self.ipInput = UI.TextInput.new({
            x = W / 2 - 160, y = 400, w = 320, h = 40,
            label = "SERVER ADDRESS", maxLen = 40,
            text = ARGS.connect or "127.0.0.1",
        })
        self.connectBtn = UI.Button.new({
            x = W / 2 - 160, y = 470, w = 320, h = 52,
            label = "CONNECT", color = { 0.15, 0.35, 0.40 },
            onClick = function() self:connect() end,
        })
        self.quitBtn = UI.Button.new({
            x = W / 2 - 160, y = 540, w = 320, h = 36,
            label = "QUIT", font = FONTS.small,
            onClick = function() love.event.quit() end,
        })
    end

    -- CLI convenience: lovec . --connect 192.168.x.x
    if ARGS.connect and not self.autoConnected and not ARGS.preview then
        self.autoConnected = true
        self:connect()
    end
end

function menu:connect()
    if NET then NET:close() NET = nil end
    local host = self.ipInput.text
    if host == "" then host = "127.0.0.1" end
    self.status = "Connecting to " .. host .. "..."
    self.statusColor = UTIL.colors.dim

    local client, err = NetClient.connect(host, ARGS.port)
    if not client then
        self.status = "Could not connect: " .. tostring(err)
        self.statusColor = UTIL.colors.bad
        return
    end
    NET = client
    GD.name = self.nameInput.text ~= "" and self.nameInput.text or "PILOT"
    netSend({ cmd = PROTO.C2S.JOIN, name = GD.name })
    self.status = "Connected. Joining lobby..."
    self.statusColor = UTIL.colors.good
    -- WELCOME switches us to the lobby (handled in main.lua).
end

function menu:draw()
    love.graphics.setFont(FONTS.huge)
    love.graphics.setColor(UTIL.colors.accent)
    love.graphics.printf("MECH AUTOBATTLER", 0, 120, W, "center")
    love.graphics.setFont(FONTS.med)
    love.graphics.setColor(UTIL.colors.dim)
    love.graphics.printf("a scrapyard gundam auto-battler", 0, 180, W, "center")

    self.nameInput:draw()
    self.ipInput:draw()
    self.connectBtn:draw()
    self.quitBtn:draw()

    if self.status then
        love.graphics.setFont(FONTS.med)
        love.graphics.setColor(self.statusColor or UTIL.colors.dim)
        love.graphics.printf(self.status, 0, 600, W, "center")
    end

    love.graphics.setFont(FONTS.small)
    love.graphics.setColor(UTIL.colors.dim)
    love.graphics.printf(
        "host a dedicated server with:   lovec . --server",
        0, H - 40, W, "center")
    love.graphics.setColor(1, 1, 1)
end

function menu:mousepressed(x, y, btn)
    self.nameInput:mousepressed(x, y, btn)
    self.ipInput:mousepressed(x, y, btn)
    self.connectBtn:mousepressed(x, y, btn)
    self.quitBtn:mousepressed(x, y, btn)
end

function menu:textinput(t)
    self.nameInput:textinput(t)
    self.ipInput:textinput(t)
end

function menu:keypressed(key)
    self.nameInput:keypressed(key)
    self.ipInput:keypressed(key)
    if key == "return" then self:connect() end
    if key == "tab" then
        local a = self.nameInput.focused
        self.nameInput.focused = not a and true or false
        self.ipInput.focused = a
    end
end

return menu
