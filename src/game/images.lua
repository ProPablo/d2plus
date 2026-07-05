-- Lazy image cache. Items reference preview PNGs inside game_assets/; if one
-- is missing we substitute a loud magenta placeholder instead of crashing.

local IMAGES = {}
local cache = {}

function IMAGES.get(path)
    local img = cache[path]
    if img then return img end

    local ok, res = pcall(love.graphics.newImage, path)
    if ok then
        img = res
    else
        print("[images] MISSING: " .. tostring(path))
        local size = 64
        local canvas = love.graphics.newCanvas(size, size)
        love.graphics.push("all")
        love.graphics.setCanvas(canvas)
        love.graphics.clear(0.8, 0.1, 0.8, 1)
        love.graphics.setColor(0, 0, 0)
        love.graphics.print("?", size / 2 - 4, size / 2 - 8)
        love.graphics.setCanvas()
        love.graphics.pop()
        img = canvas
    end
    cache[path] = img
    return img
end

return IMAGES
