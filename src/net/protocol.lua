-- Wire protocol shared by client and server.
--
-- Transport: TCP with newline-delimited JSON. The previous jam used UDP
-- because it was realtime physics; this game is turn-based, so reliable,
-- ordered delivery is exactly what we want and TCP gives it to us for free.
-- The `cmd`-field RPC convention is kept from the old repo.

local json = require("src.json")

local P = {}

P.DEFAULT_PORT = 12345

-- The public hangars the browser build walks through looking for an open
-- lobby ("first available server"). These are the nginx WSS ports; each one
-- proxies to a pm2-managed server process (see deploy/DEPLOY.md). The web
-- client connects with plain luasocket — Emscripten turns that into
-- wss://host:port/ automatically.
P.PUBLIC_SERVERS = {
    { host = "static.kongroo.xyz", port = 8790 },
    { host = "static.kongroo.xyz", port = 8791 },
    { host = "static.kongroo.xyz", port = 8792 },
}

-- client -> server
P.C2S = {
    JOIN     = "join",      -- { name }
    START    = "start",     -- host only, from lobby
    ADD_BOT  = "addBot",    -- host only, from lobby: seat a server-side bot
    KICK     = "kick",      -- host only, from lobby: { id } (bots only)
    PICK     = "pick",      -- { index } into the starting-item draft choices
    EQUIP    = "equip",     -- { slot, uid }
    UNEQUIP  = "unequip",   -- { slot }
    READY    = "ready",     -- design phase done
    BUY      = "buy",       -- { index } into the spoils shop
    CONTINUE = "continue",  -- leave spoils, next round
}

-- server -> client
P.S2C = {
    PING     = "ping",      -- keepalive; clients ignore it. Exists so that a
                            -- send to a dead peer fails and reaps the zombie:
                            -- Windows luasocket swallows ECONNRESET on recv,
                            -- so reads alone never notice an RST-closed peer.
    WELCOME  = "welcome",   -- { id, isHost }
    BUSY     = "busy",      -- join refused: { reason = "in_game" | "full" }
    LOBBY    = "lobby",     -- { players = [{id,name,host,bot}] }
    DRAFT    = "draft",     -- pick a starting part: { choices = [itemId], round }
    PHASE    = "phase",     -- { phase, round, readyCount, total, pickedCount }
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
