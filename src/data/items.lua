-- Item database, transcribed from the "PLANNED ITEMS" table in the design doc
-- ("Gundam autobattler" .docx/.pdf in the repo root).
--
-- Doc stat guidance: Aggro 0..200, Attack 0..200, Health 20..400.
--   low  = first third, med = second third, high = last third.
-- Tier numbers used here:
--   aggro:  low 35 / med 100 / high 170       attack: low 30 / med 90 / high 160
--   health: low 70 / med 200 / high 330
-- Per-item nudges follow the doc's comparative notes (e.g. "spoon: lower
-- attack than butter knife but more health").
--
-- Abilities are DATA-ONLY for now: displayed in the UI, not yet applied by the
-- battle sim. See README roadmap.
--
-- Images: preview PNGs from the Kenney packs in game_assets/ (each item also
-- has a matching 3D model in the same pack for later).

local A = "game_assets/"

local ITEMS = {}

ITEMS.list = {
    -- ============================================================= EARLY
    { id = "spoon", name = "Spoon", tier = "early", itemType = "attack",
      aggro = 0, attack = 25, health = 85, cost = 25,
      ability = "Trusty scrapyard cutlery. Lower attack than the Butter Knife but more health.",
      image = A .. "kenney_food-kit/Previews/utensil-spoon.png" },

    { id = "butter_knife", name = "Butter Knife", tier = "early", itemType = "attack",
      aggro = 0, attack = 35, health = 65, cost = 25,
      ability = "Barely sharp. Lower health than the Spoon but more damage.",
      image = A .. "kenney_food-kit/Previews/utensil-knife.png" },

    { id = "fork", name = "Fork", tier = "early", itemType = "utility",
      aggro = 0, attack = 30, health = 70, cost = 25,
      ability = "Decreases enemy attack.",
      image = A .. "kenney_food-kit/Previews/utensil-fork.png" },

    { id = "food_cloche", name = "Food Cloche", tier = "early", itemType = "defense",
      aggro = 35, attack = 15, health = 110, cost = 25,
      ability = "Dinner is served. Less attack than the Spoon but more health and aggro.",
      image = A .. "kenney_food-kit/Previews/tajine-lid.png" },

    { id = "aaa_battery", name = "AAA Battery", tier = "early", itemType = "defense",
      aggro = 35, attack = 20, health = 70, cost = 25,
      ability = "Increases all part health by 5-10%.",
      image = A .. "kenney_food-kit/Previews/can-small.png" },

    -- ============================================================= MID
    { id = "cloaking_device", name = "Cloaking Device", tier = "mid", itemType = "utility",
      aggro = 5, attack = 0, health = 70, cost = 50,
      ability = "Chameleon plating. This part is almost never targeted (massively reduced aggro).",
      image = A .. "kenney_cube-pets_1.0/Previews/animal-caterpillar.png" },

    { id = "auto_barrier", name = "Auto Barrier", tier = "mid", itemType = "defense",
      aggro = 100, attack = 0, health = 200, cost = 50,
      ability = "Nullifies the first instance of damage.",
      image = A .. "kenney_factory-kit_3.0/Previews/door-wide-closed.png" },

    { id = "nano_cells", name = "Nano Cells", tier = "mid", itemType = "defense",
      aggro = 35, attack = 30, health = 200, cost = 50,
      ability = "Speeds up this part's attacks by 0.1s.",
      image = A .. "kenney_factory-kit_3.0/Previews/pipe-glass-large.png" },

    { id = "assault_armor", name = "Assault Armor", tier = "mid", itemType = "defense",
      aggro = 170, attack = 30, health = 330, cost = 50,
      ability = "Increases all attack by 10-20%.",
      image = A .. "kenney_car-kit/Previews/debris-plate-a.png" },

    { id = "backup_generator", name = "Backup Generator", tier = "mid", itemType = "utility",
      aggro = 100, attack = 90, health = 200, cost = 50,
      ability = "A basic, dependable core. Good in most builds.",
      image = A .. "kenney_factory-kit_3.0/Previews/machine.png" },

    { id = "spare_parts", name = "Spare Parts", tier = "mid", itemType = "utility",
      aggro = 35, attack = 30, health = 70, cost = 50,
      ability = "Combine with two of a kind to create the upgraded version. (Fusion coming soon.)",
      image = A .. "kenney_car-kit/Previews/debris-bolt.png" },

    { id = "inflatable_decoy", name = "Inflatable Decoy", tier = "mid", itemType = "utility",
      aggro = 100, attack = 30, health = 330, cost = 50,
      ability = "Stops this part from being destroyed once each combat.",
      image = A .. "kenney_cube-pets_1.0/Previews/animal-bunny.png" },

    { id = "assault_shield", name = "Assault Shield", tier = "mid", itemType = "attack/defense",
      aggro = 170, attack = 30, health = 330, cost = 50,
      ability = "Damage and part aggro swap when attacking for 1 second.",
      image = A .. "kenney_car-kit/Previews/debris-door.png" },

    { id = "shrapnel_cannon", name = "Shrapnel Cannon", tier = "mid", itemType = "attack",
      aggro = 100, attack = 160, health = 60, cost = 50,
      ability = "Gains +10 to +20 damage for each broken part.",
      image = A .. "kenney_factory-kit_3.0/Previews/hopper-round.png" },

    { id = "assault_focus", name = "Assault Focus", tier = "mid", itemType = "attack/utility",
      aggro = 35, attack = 90, health = 200, cost = 50,
      ability = "For each other item with 'Assault' in its name, +20% mech attack.",
      image = A .. "kenney_factory-kit_3.0/Previews/indicator-special-arrow.png" },

    { id = "solar_panels", name = "Solar Panels", tier = "mid", itemType = "utility",
      aggro = 35, attack = 10, health = 120, cost = 50,
      ability = "(Design WIP - stats placeholder.)",
      image = A .. "kenney_factory-kit_3.0/Previews/screen-panel-flat.png" },

    { id = "wings", name = "Wings", tier = "mid", itemType = "utility",
      aggro = 60, attack = 20, health = 100, cost = 50,
      ability = "F'kin wings, idk. (Design WIP - stats placeholder.)",
      image = A .. "kenney_cube-pets_1.0/Previews/animal-bee.png" },

    { id = "dragon_bones", name = "Dragon Bones", tier = "mid", itemType = "utility",
      aggro = 80, attack = 80, health = 180, cost = 50,
      ability = "Ancient salvage. (Design WIP - stats placeholder.)",
      image = A .. "kenney_cube-pets_1.0/Previews/animal-deer.png" },

    -- ============================================================= LATE
    { id = "hard_light_shield", name = "Hard Light Shield", tier = "late", itemType = "defense",
      aggro = 170, attack = 30, health = 330, cost = 90,
      ability = "Stops an instance of damage to the installed part every 10 seconds.",
      image = A .. "kenney_factory-kit_3.0/Previews/screen-flat.png" },

    { id = "light_cannon", name = "Light Cannon", tier = "late", itemType = "attack",
      aggro = 100, attack = 190, health = 60, cost = 90,
      ability = "Highest attack item. Deals bonus damage based on the defender's aggro.",
      image = A .. "kenney_factory-kit_3.0/Previews/pipe-large-long.png" },

    { id = "emp_field", name = "EMP Field", tier = "late", itemType = "utility",
      aggro = 170, attack = 0, health = 200, cost = 90,
      ability = "Disables the attacker's items on the attacking part for 4 seconds. Late game disruption tool.",
      image = A .. "kenney_factory-kit_3.0/Previews/scanner-high.png" },

    { id = "construction_engineer", name = "Construction Engineer", tier = "late", itemType = "utility",
      aggro = 40, attack = 20, health = 150, cost = 90,
      ability = "Purely buffs the aggro of the installed part by 200%.",
      image = A .. "kenney_mini-market/Previews/character-employee.png" },

    { id = "weapons_engineer", name = "Weapons Engineer", tier = "late", itemType = "attack",
      aggro = 40, attack = 20, health = 150, cost = 90,
      ability = "Purely buffs the attack of the installed part by 200%.",
      image = A .. "kenney_mini-arcade/Previews/character-gamer.png" },

    { id = "structural_engineer", name = "Structural Engineer", tier = "late", itemType = "defense",
      aggro = 40, attack = 20, health = 150, cost = 90,
      ability = "Purely buffs the health of the installed part by 200%.",
      image = A .. "kenney_mini-arcade/Previews/character-employee.png" },
}

ITEMS.byId = {}
for _, it in ipairs(ITEMS.list) do
    assert(ITEMS.byId[it.id] == nil, "duplicate item id: " .. it.id)
    ITEMS.byId[it.id] = it
end

ITEMS.byTier = { early = {}, mid = {}, late = {} }
for _, it in ipairs(ITEMS.list) do
    table.insert(ITEMS.byTier[it.tier], it)
end

-- Tier accent colors (client UI; plain data so safe here).
ITEMS.tierColor = {
    early = { 0.55, 0.75, 0.55 },
    mid   = { 0.45, 0.65, 0.95 },
    late  = { 0.85, 0.55, 0.95 },
}

-- Shop tier weights per round: early rounds sell junk, later rounds sell tech.
local function tierWeights(round)
    if round <= 1 then return { early = 70, mid = 25, late = 5 } end
    if round <= 3 then return { early = 45, mid = 45, late = 10 } end
    if round <= 5 then return { early = 20, mid = 55, late = 25 } end
    return { early = 10, mid = 45, late = 45 }
end

-- Roll `n` shop offers for a given round. rng is a math.random-alike.
function ITEMS.rollShop(round, n, rng)
    rng = rng or math.random
    local w = tierWeights(round)
    local offers = {}
    for i = 1, n do
        local roll = rng(w.early + w.mid + w.late)
        local tier
        if roll <= w.early then tier = "early"
        elseif roll <= w.early + w.mid then tier = "mid"
        else tier = "late" end
        local pool = ITEMS.byTier[tier]
        local it = pool[rng(#pool)]
        offers[i] = { itemId = it.id, cost = it.cost, sold = false }
    end
    return offers
end

-- Starting kit: every early item plus one random mid item for flavour.
-- (Retained for reference / possible future modes; the live non-dev game now
-- uses the single-pick draft below so players start from scratch.)
function ITEMS.starterInventory(rng)
    rng = rng or math.random
    local ids = {}
    for _, it in ipairs(ITEMS.byTier.early) do
        ids[#ids + 1] = it.id
    end
    local mids = ITEMS.byTier.mid
    ids[#ids + 1] = mids[rng(#mids)].id
    return ids
end

-- The opening decision: `n` distinct early-tier parts to choose one from.
-- Players start owning nothing, then pick exactly one of these — a real
-- fork in the road (the early items trade attack vs health vs aggro), and a
-- true from-scratch start. Returns a list of item ids.
function ITEMS.draftChoices(n, rng)
    rng = rng or math.random
    local pool = {}
    for _, it in ipairs(ITEMS.byTier.early) do
        pool[#pool + 1] = it.id
    end
    -- Fisher-Yates shuffle, then take the first n (or all if fewer exist).
    for i = #pool, 2, -1 do
        local j = rng(i)
        pool[i], pool[j] = pool[j], pool[i]
    end
    local out = {}
    for i = 1, math.min(n, #pool) do
        out[i] = pool[i]
    end
    return out
end

return ITEMS
