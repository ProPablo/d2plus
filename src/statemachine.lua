-- Instanceable OOP state machine (pattern carried over from the previous jam,
-- see docs/prev_game_jam.md §5.1). Unlike hump.gamestate this is not a global
-- singleton: you can run one machine for screens and others for entities.
--
-- Differences from the old libs/statemachine.lua, as recommended by the notes:
--  * no globals leaked, only the returned table
--  * transitionTo fails loudly on unknown state names
--  * transitionTo(name, ...) forwards its args to onEnter
--  * emit(event, ...) dispatches arbitrary LÖVE callbacks to the current state

local StateMachine = {}
StateMachine.__index = StateMachine

function StateMachine.new()
    return setmetatable({ states = {}, current = nil, currentName = nil }, StateMachine)
end

function StateMachine:addState(name, state)
    self.states[name] = state
    state.machine = self
end

function StateMachine:transitionTo(name, ...)
    local nxt = self.states[name]
    if not nxt then
        error("StateMachine: unknown state '" .. tostring(name) .. "'")
    end
    if self.current and self.current.onExit then
        self.current:onExit()
    end
    self.current = nxt
    self.currentName = name
    if nxt.onEnter then
        nxt:onEnter(...)
    end
end

-- Dispatch any named event (update, draw, mousepressed, textinput, ...) to the
-- current state if it implements a handler for it.
function StateMachine:emit(event, ...)
    local s = self.current
    if s and s[event] then
        return s[event](s, ...)
    end
end

function StateMachine:update(dt) self:emit("update", dt) end
function StateMachine:draw() self:emit("draw") end

return { StateMachine = StateMachine }
