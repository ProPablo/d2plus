-- Run the server under plain Lua (needs luasocket installed):
--     lua server/standalone.lua [port]
-- The primary supported path is `lovec . --server`, which uses the LuaSocket
-- bundled with LÖVE — but the server has no love.* dependencies, so this
-- works too if you have a Lua + luasocket toolchain.

package.path = "./?.lua;./?/init.lua;" .. package.path

local socket = require("socket")
local Server = require("server.init")

local port = tonumber(arg and arg[1])
local server = Server.new(port)

local TICK = 1 / 60
while true do
    server:update(TICK)
    socket.sleep(TICK)
end
