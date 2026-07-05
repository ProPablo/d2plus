-- Main menu: pick a pilot name and connect.
--
-- Desktop: type a server address (host or host:port) and CONNECT.
-- Web (love.js): FIND MATCH walks PROTO.PUBLIC_SERVERS and joins the first
-- one with an open lobby — servers mid-game or full answer BUSY and the scan
-- moves on. The first pilot into an empty lobby becomes the host. A custom
-- host:port can still be typed to skip matchmaking (handy for local testing).

local UTIL = require("src.util")
local UI = require("src.ui")
local NetClient = require("src.net.client")
local PROTO = require("src.net.protocol")

local menu = {}

local W, H = 1280, 720

function menu:onEnter(message)
    self.status = message
    self.statusColor = message and UTIL.colors.bad or UTIL.colors.dim
    self.scan = nil
    self.joinSent = false

    if not self.nameInput then
        self.nameInput = UI.TextInput.new({
            x = W / 2 - 160, y = 320, w = 320, h = 40,
            label = "PILOT NAME", maxLen = 16,
            text = ARGS.name or ("PILOT-" .. tostring(math.random(100, 999))),
        })
        self.ipInput = UI.TextInput.new({
            x = W / 2 - 160, y = 400, w = 320, h = 40,
            label = IS_WEB and "CUSTOM SERVER (optional, host:port)"
                or "SERVER ADDRESS (host or host:port)",
            maxLen = 40,
            text = ARGS.connect or (IS_WEB and "" or "127.0.0.1"),
            placeholder = IS_WEB and "matchmaking picks a hangar" or nil,
        })
        self.connectBtn = UI.Button.new({
            x = W / 2 - 160, y = 470, w = 320, h = 52,
            label = IS_WEB and "FIND MATCH" or "CONNECT",
            color = { 0.15, 0.35, 0.40 },
            onClick = function() self:connect() end,
        })
        -- One-click localhost testing. Desktop: run the server inside this
        -- process and join it. Web: dial ws://127.0.0.1:<default port>, i.e.
        -- a `lovec . --server` running next to the browser.
        self.localBtn = UI.Button.new({
            x = W / 2 - 160, y = 540, w = 320, h = 40,
            label = IS_WEB and "LOCALHOST (DEV)" or "HOST LOCAL GAME",
            color = { 0.16, 0.36, 0.22 },
            onClick = function()
                if self.scan then return end
                local target = { host = "127.0.0.1", port = ARGS.port }
                if not IS_WEB then
                    local ok, portOrErr = startLocalServer()
                    if not ok then
                        self.status = "Could not host: " .. portOrErr
                        self.statusColor = UTIL.colors.bad
                        return
                    end
                    target.port = portOrErr
                end
                GD.name = self.nameInput.text ~= "" and self.nameInput.text or "PILOT"
                self.scan = { list = { target }, idx = 0 }
                self:tryNext()
            end,
        })
        self.quitBtn = UI.Button.new({
            x = W / 2 - 160, y = 595, w = 320, h = 36,
            label = "QUIT", font = FONTS.small,
            visible = not IS_WEB,
            onClick = function() love.event.quit() end,
        })
    end

    -- CLI convenience: lovec . --connect 192.168.x.x
    if ARGS.connect and not self.autoConnected and not ARGS.preview then
        self.autoConnected = true
        self:connect()
    end
end

function menu:onExit()
    self.scan = nil
    self.joinSent = false
end

-- Build the list of servers to try and start walking it.
function menu:connect()
    if self.scan then return end -- already searching
    if NET then NET:close() NET = nil end
    GD.name = self.nameInput.text ~= "" and self.nameInput.text or "PILOT"

    local input = self.ipInput.text:gsub("%s+", "")
    local list
    if input ~= "" then
        local host, port = input:match("^(.+):(%d+)$")
        if host then
            list = { { host = host, port = tonumber(port) } }
        else
            list = { { host = input, port = ARGS.port } }
        end
    elseif IS_WEB then
        list = PROTO.PUBLIC_SERVERS
    else
        list = { { host = "127.0.0.1", port = ARGS.port } }
    end

    self.scan = { list = list, idx = 0 }
    self:tryNext()
end

function menu:tryNext()
    local scan = self.scan
    if not scan then return end
    if NET then NET:close() NET = nil end
    self.joinSent = false

    scan.idx = scan.idx + 1
    local target = scan.list[scan.idx]
    if not target then
        self.scan = nil
        if #scan.list > 1 then
            self.status = "All hangars are busy — try again in a moment."
        else
            self.status = "Could not join: " .. (scan.lastErr or "server unavailable")
        end
        self.statusColor = UTIL.colors.bad
        return
    end

    local label = target.host .. ":" .. tostring(target.port or PROTO.DEFAULT_PORT)
    self.status = (#scan.list > 1)
        and ("Checking hangar %d/%d (%s)..."):format(scan.idx, #scan.list, label)
        or ("Connecting to %s..."):format(label)
    self.statusColor = UTIL.colors.dim

    local client, err = NetClient.connect(target.host, target.port)
    if not client then
        scan.lastErr = tostring(err)
        return self:tryNext()
    end
    NET = client
end

function menu:update(dt)
    if not self.scan then return end
    if not NET then
        -- Connect failed or the server dropped us without a verdict: next.
        self.scan.lastErr = GD.lastNetError or self.scan.lastErr or "no response"
        GD.lastNetError = nil
        self:tryNext()
    elseif NET.status == "connected" and not self.joinSent then
        self.joinSent = true
        netSend({ cmd = PROTO.C2S.JOIN, name = GD.name })
        -- WELCOME switches us to the lobby (handled in main.lua);
        -- BUSY arrives via menu:serverBusy() and we move on.
    end
end

-- Called from main.lua when the server refuses the join (mid-game / full).
function menu:serverBusy(msg)
    if not self.scan then
        self.status = (msg.reason == "full") and "That hangar is full."
            or "That hangar is mid-battle. Try again soon."
        self.statusColor = UTIL.colors.bad
        if NET then NET:close() NET = nil end
        return
    end
    self.scan.lastErr = (msg.reason == "full") and "hangar full" or "battle in progress"
    self:tryNext()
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
    self.connectBtn.enabled = not self.scan
    self.localBtn.enabled = not self.scan
    self.connectBtn:draw()
    self.localBtn:draw()
    self.quitBtn:draw()

    if self.status then
        love.graphics.setFont(FONTS.med)
        love.graphics.setColor(self.statusColor or UTIL.colors.dim)
        love.graphics.printf(self.status, 0, 645, W, "center")
    end

    love.graphics.setFont(FONTS.small)
    love.graphics.setColor(UTIL.colors.dim)
    love.graphics.printf(
        IS_WEB and "first pilot into a hangar is the host — start the fight or add bots"
            or "HOST LOCAL GAME runs the server inside this window — friends can join your IP",
        0, H - 40, W, "center")
    love.graphics.setColor(1, 1, 1)
end

function menu:mousepressed(x, y, btn)
    self.nameInput:mousepressed(x, y, btn)
    self.ipInput:mousepressed(x, y, btn)
    self.connectBtn:mousepressed(x, y, btn)
    self.localBtn:mousepressed(x, y, btn)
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
