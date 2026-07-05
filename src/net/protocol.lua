-- Wire protocol shared by client and server.
--
-- Transport: TCP with newline-delimited JSON. The previous jam used UDP
-- because it was realtime physics; this game is turn-based, so reliable,
-- ordered delivery is exactly what we want and TCP gives it to us for free.
-- The `cmd`-field RPC convention is kept from the old repo.

local json = require("src.json")

local P = {}

P.DEFAULT_PORT = 12345

-- client -> server
P.C2S = {
    JOIN     = "join",      -- { name }
    START    = "start",     -- host only, from lobby
    EQUIP    = "equip",     -- { slot, uid }
    UNEQUIP  = "unequip",   -- { slot }
    READY    = "ready",     -- design phase done
    BUY      = "buy",       -- { index } into the spoils shop
    CONTINUE = "continue",  -- leave spoils, next round
}

-- server -> client
P.S2C = {
    WELCOME  = "welcome",   -- { id, isHost }
    LOBBY    = "lobby",     -- { players = [{id,name,host}] }
    PHASE    = "phase",     -- { phase, round, readyCount, total }
    STATE    = "state",     -- private: { scrap, health, round, inventory, loadout }
    BATTLE   = "battle",    -- full battle script, see server/game_server.lua
    SPOILS   = "spoils",    -- { scrapEarned, damageTaken, health, scrap, shop, bye }
    GAMEOVER = "gameOver",  -- { winnerId, winnerName }
    LEFT     = "left",      -- { name }
    ERROR    = "error",     -- { msg }
}

function P.encode(msg)
    return json.encode(msg) .. "\n"
end

-- Returns the decoded message table, or nil if the line is not a valid message.
function P.decode(line)
    local ok, v = pcall(json.decode, line)
    if ok and type(v) == "table" and type(v.cmd) == "string" then
        return v
    end
    return nil
end

return P
