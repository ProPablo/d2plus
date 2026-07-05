-- Small retained-mode UI widgets: Button and TextInput.
-- States own instances and forward mousepressed / textinput / keypressed.

local UTIL = require("src.util")

local UI = {}

------------------------------------------------------------------ Button

local Button = {}
Button.__index = Button
UI.Button = Button

function Button.new(o)
    o = o or {}
    o.enabled = (o.enabled ~= false)
    o.visible = (o.visible ~= false)
    return setmetatable(o, Button)
end

function Button:contains(px, py)
    return UTIL.pointInRect(px, py, self.x, self.y, self.w, self.h)
end

function Button:draw()
    if not self.visible then return end
    local c = UTIL.colors
    local hover = self.enabled and self:contains(love.mouse.getPosition())
    local base = self.color or c.panelLight
    local mul = self.enabled and (hover and 1.35 or 1.0) or 0.55
    love.graphics.setColor(base[1] * mul, base[2] * mul, base[3] * mul, 0.95)
    love.graphics.rectangle("fill", self.x, self.y, self.w, self.h, 6, 6)
    love.graphics.setColor(self.enabled and c.outline or { 0.2, 0.2, 0.25 })
    love.graphics.rectangle("line", self.x, self.y, self.w, self.h, 6, 6)
    local font = self.font or FONTS.med
    love.graphics.setFont(font)
    local tc = self.enabled and (self.textColor or c.text) or c.dim
    love.graphics.setColor(tc)
    local th = font:getHeight()
    love.graphics.printf(self.label or "?", self.x, self.y + (self.h - th) / 2, self.w, "center")
    love.graphics.setColor(1, 1, 1)
end

-- Returns true if the click was consumed.
function Button:mousepressed(px, py, btn)
    if btn ~= 1 or not self.visible or not self.enabled then return false end
    if self:contains(px, py) then
        if self.onClick then self.onClick(self) end
        return true
    end
    return false
end

------------------------------------------------------------------ TextInput

local TextInput = {}
TextInput.__index = TextInput
UI.TextInput = TextInput

function TextInput.new(o)
    o = o or {}
    o.text = o.text or ""
    o.maxLen = o.maxLen or 24
    o.focused = o.focused or false
    return setmetatable(o, TextInput)
end

function TextInput:draw()
    local c = UTIL.colors
    love.graphics.setColor(0.08, 0.09, 0.12, 0.95)
    love.graphics.rectangle("fill", self.x, self.y, self.w, self.h, 4, 4)
    love.graphics.setColor(self.focused and c.accent or c.outline)
    love.graphics.rectangle("line", self.x, self.y, self.w, self.h, 4, 4)
    love.graphics.setFont(FONTS.med)
    local shown = self.text
    if shown == "" and not self.focused and self.placeholder then
        love.graphics.setColor(c.dim)
        shown = self.placeholder
    else
        love.graphics.setColor(c.text)
    end
    if self.focused and math.floor(love.timer.getTime() * 2) % 2 == 0 then
        shown = shown .. "_"
    end
    love.graphics.print(shown, self.x + 8, self.y + (self.h - FONTS.med:getHeight()) / 2)
    if self.label then
        love.graphics.setFont(FONTS.small)
        love.graphics.setColor(c.dim)
        love.graphics.print(self.label, self.x, self.y - 20)
    end
    love.graphics.setColor(1, 1, 1)
end

function TextInput:mousepressed(px, py, btn)
    if btn ~= 1 then return end
    self.focused = UTIL.pointInRect(px, py, self.x, self.y, self.w, self.h)
    return self.focused
end

function TextInput:textinput(t)
    if not self.focused then return end
    if #self.text < self.maxLen and not t:match("[%c]") then
        self.text = self.text .. t
    end
end

function TextInput:keypressed(key)
    if not self.focused then return end
    if key == "backspace" then
        self.text = self.text:sub(1, -2)
    end
end

return UI
