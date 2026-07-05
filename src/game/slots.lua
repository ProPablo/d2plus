-- The six mech part slots. Shared by client, server and battle sim.
-- Pure data: safe to require from headless server code.

local SLOTS = {}

SLOTS.order = { "head", "torso", "arm_l", "arm_r", "leg_l", "leg_r" }

SLOTS.labels = {
    head  = "HEAD",
    torso = "TORSO",
    arm_l = "LEFT ARM",
    arm_r = "RIGHT ARM",
    leg_l = "LEFT LEG",
    leg_r = "RIGHT LEG",
}

local valid = {}
for _, s in ipairs(SLOTS.order) do valid[s] = true end

function SLOTS.isValid(slot)
    return valid[slot] == true
end

return SLOTS
