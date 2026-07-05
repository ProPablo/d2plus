-- Pure, server-authoritative battle simulation. No love.* dependencies.
--
-- Rules (from the design doc + current concept summary):
--  * Coinflip decides which mech attacks first.
--  * Turns alternate. Each turn one random alive part of the attacker strikes
--    one enemy part chosen by weighted random on aggro ("targetability").
--  * Damage = BASE_DAMAGE + part attack. A part at 0 hp is destroyed.
--  * When a mech has no functional parts left, it loses and its core takes
--    damage (core damage applied by the server, not here).
--
-- The whole battle is computed up-front and returned as a script of turns;
-- clients just play the script back (a dev-note in the doc endorses
-- server-computes-all-turns-ahead-of-time).

local SLOTS = require("src.game.slots")

local SIM = {}

SIM.BASE_DAMAGE = 10   -- even a 0-attack part rams for a little
SIM.MAX_TURNS = 400    -- safety net; unreachable with BASE_DAMAGE > 0

-- loadout: { [slot] = { itemId=string, attack=n, aggro=n, maxHp=n } }
local function makeParts(loadout)
    local parts = {}
    for _, slot in ipairs(SLOTS.order) do
        local p = loadout[slot]
        if p then
            parts[#parts + 1] = {
                slot = slot, itemId = p.itemId,
                attack = p.attack or 0, aggro = p.aggro or 0,
                hp = p.maxHp or 1, maxHp = p.maxHp or 1,
                alive = true,
            }
        end
    end
    return parts
end

local function aliveParts(parts)
    local out = {}
    for _, p in ipairs(parts) do
        if p.alive then out[#out + 1] = p end
    end
    return out
end

-- Weighted random pick by aggro. +10 floor so 0-aggro parts can still be hit
-- (the Cloaking Device gets close to untargetable, not immune).
local function pickTarget(parts, rng)
    local total = 0
    for _, p in ipairs(parts) do
        total = total + p.aggro + 10
    end
    local roll = rng(total)
    for _, p in ipairs(parts) do
        roll = roll - (p.aggro + 10)
        if roll <= 0 then return p end
    end
    return parts[#parts]
end

local function totalHp(parts)
    local t = 0
    for _, p in ipairs(parts) do
        if p.alive then t = t + p.hp end
    end
    return t
end

-- Returns:
-- {
--   first = "A"|"B", winner = "A"|"B", turns = { {side, attacker, target,
--   damage, hpAfter, destroyed}, ... }, surviving = {A=n, B=n},
-- }
function SIM.simulate(loadoutA, loadoutB, rng)
    rng = rng or math.random
    local parts = { A = makeParts(loadoutA), B = makeParts(loadoutB) }
    local turns = {}
    local first = (rng(2) == 1) and "A" or "B"
    local winner

    -- Degenerate cases: a mech with zero equipped parts loses on the spot.
    if #parts.A == 0 and #parts.B == 0 then
        winner = first -- coinflip carried over
    elseif #parts.A == 0 then
        winner = "B"
    elseif #parts.B == 0 then
        winner = "A"
    end

    local cur = first
    while not winner do
        local other = (cur == "A") and "B" or "A"
        local mine = aliveParts(parts[cur])
        local theirs = aliveParts(parts[other])
        if #theirs == 0 then winner = cur break end
        if #mine == 0 then winner = other break end

        local attacker = mine[rng(#mine)]
        local target = pickTarget(theirs, rng)
        local damage = SIM.BASE_DAMAGE + attacker.attack
        target.hp = target.hp - damage
        local destroyed = target.hp <= 0
        if destroyed then
            target.hp = 0
            target.alive = false
        end
        turns[#turns + 1] = {
            side = cur, attacker = attacker.slot, target = target.slot,
            damage = damage, hpAfter = target.hp, destroyed = destroyed,
        }

        if #turns >= SIM.MAX_TURNS then
            -- Should never happen; decide by remaining hp, then coinflip.
            local ta, tb = totalHp(parts.A), totalHp(parts.B)
            if ta ~= tb then winner = (ta > tb) and "A" or "B"
            else winner = (rng(2) == 1) and "A" or "B" end
            break
        end
        cur = other
    end

    return {
        first = first,
        winner = winner,
        turns = turns,
        surviving = { A = #aliveParts(parts.A), B = #aliveParts(parts.B) },
    }
end

return SIM
