# Ace of Blades — Repo Structure & Reusable Utils

A reference for lifting patterns and utilities out of this LÖVE (love2d) project into
another one. It documents how the project is wired together, which pieces are generic
and worth copying, and the gotchas to watch for.

> **What this project is:** a 1v1 networked Beyblade battler. Two `love` instances talk
> over UDP — one launched as a **server** (`-s`), one as a **client**. All authoritative
> physics runs on the server; the client interpolates state it receives.

---

## 1. How the app boots

LÖVE looks for `conf.lua` and `main.lua` in the project root.

- **[conf.lua](conf.lua)** — window is 800×600, `t.console = true` so `print()` goes to
  stdout (Windows console). That's the whole config.
- **[main.lua](main.lua)** — the real entry point. In `love.load`:
  1. `require`s every state file and the util module (order matters — see below).
  2. Calls `UTIL.readArgs(args)` to detect `-s` / `-d` flags.
  3. Builds a full-screen background **shader** (`backgroundShader`), driven by `iTime`.
  4. Sets up [hump](libs/hump) `gamestate` + `camera` + `vector`.
  5. `Gamestate.registerEvents()` then `Gamestate.switch(lobby)`.

`love.update` (in main) advances `serverTime = love.timer.getTime()` and feeds it to the
shader every frame. Note the shader is updated globally even though only some states draw it.

### Run commands

```sh
love .            # client
love . -s         # server
love . -s -d      # server, debug (skips prep, jumps straight to ready)
# hot reload during dev:
nodemon --exec "love ." --ext lua --ignore node_modules
```

---

## 2. File map

| File | Role |
|------|------|
| [main.lua](main.lua) | Boot, global state, shader, requires everything |
| [conf.lua](conf.lua) | LÖVE window/console config |
| [util.lua](util.lua) | **Generic reusable helpers** (returns a `UTIL` table) |
| [env.lua](env.lua) | **Gitignored** local config (monitor dimensions). Required by `util.lua` & `client.lua` |
| [server.lua](server.lua) | UDP server: socket setup, client accept, send helpers |
| [client.lua](client.lua) | UDP client: connect, **interpolation buffer**, client prediction |
| [blade.lua](blade.lua) | Beyblade shapes/constants + `drawBlade` (spiral rendering) |
| [blocks.lua](blocks.lua) | The 4 static arena walls (physics + draw) |
| [game.lua](game.lua) | `transferSpin` collision helper (mostly unused scaffolding) |
| **Gamestates** (hump) | |
| [lobby.lua](lobby.lua) | Branches into server vs client setup |
| [prep.lua](prep.lua) | Shape selection screen + RPC sync of selections |
| [ready.lua](ready.lua) | Drag-to-launch aiming + physics world creation |
| [countdown.lua](countdown.lua) | "3…2…1… LET IT RIP" timer synced via `serverTime` |
| [ripped.lua](ripped.lua) | **Main gameplay loop**: physics, collisions, ults, state sync |
| [gameover.lua](gameover.lua) | Win/lose screen + **particle debris system** |
| **libs/** | Third-party (git submodules) |
| [libs/hump](libs/hump) | Matthias Richter's HUMP — gamestate, camera, vector, timer, class, signal |
| [libs/dkjson](libs/dkjson) | Pure-Lua JSON (encode/decode over the wire) |
| [libs/statemachine.lua](libs/statemachine.lua) | A generic, instanceable OOP state machine. Unused *here* (hump gamestate is), but a clean pattern to carry into a new repo — see §5.1 |

### Submodules

`libs/hump` and `libs/dkjson` are git submodules (see [.gitmodules](.gitmodules)). When
cloning into a new project, either:

```sh
git submodule update --init --recursive
```

or just copy the `libs/` folder directly (they're vendored, no build step).

---

## 3. Global-variable conventions (important gotcha)

This project leans heavily on **globals**. `require("blade")` etc. don't return modules —
they define global functions/tables as a side effect. Key globals set up in `main.lua`
and the state files:

- `isServer`, `debugMode`, `isFakePingEnabled` — mode flags from CLI args.
- `udp`, `port` (12345) — networking.
- `world` — the shared `love.physics` world (created in `prep:enter` / `ready`).
- `beyblades` — array `{ [1] = serverBlade, [2] = clientBlade }`. Each entry is a table
  holding `id`, `body`, `fixtures`, `chosenShape`, `health`, `direction`, `color`, etc.
- `serverTime`, `gamestartTime`, `startCountdownTime` — timing/sync.
- `Gamestate`, `vector`, `camera`, `screen` (`{width,height}`), `backgroundShader`.
- `UTIL`, `json` — the two things that *are* proper modules.

> **When porting:** `UTIL` (from `util.lua`) is the one clean module. Almost everything
> else assumes these globals exist. If you copy a single state file, you'll need to bring
> the globals it references too.

---

## 4. `util.lua` — the reusable helpers

`util.lua` `require`s `env` then returns a table. These are the most portable pieces:

| Function | Signature | What it does |
|----------|-----------|--------------|
| `remap` | `(value, in_min, in_max, out_min, out_max)` | Linearly rescale a value between two ranges. Used to map health → angular velocity. |
| `lerp` | `(a, b, t)` | Standard linear interpolation. Used throughout client interpolation. |
| `readArgs` | `(args)` | Parse LÖVE CLI args: `-s` → server, `-d` → debug. |
| `setToSecondMonitor` | `()` | Move the window to a second monitor (offset by `desktopWidth`). Reads `env.lua`. |
| `flushUdpBuffer` | `(udp)` | Drain and discard all pending UDP packets (clear stale state after a scene change). |
| `drawBackground` | `()` | Draw the fullscreen animated `backgroundShader` rectangle, then reset shader. |
| `camShake` | `(cam, shakeScalar)` | Random-jitter a hump camera for a screen-shake effect. |

`remap`, `lerp`, `flushUdpBuffer`, and `camShake` are genuinely generic — copy freely.
`drawBackground` depends on the global `backgroundShader`; `setToSecondMonitor` depends on
`env.lua` globals.

### `env.lua` (gitignored)

Not committed. It just sets two globals for `setToSecondMonitor`:

```lua
desktopWidth = 0
desktopHeight = 800
```

Recreate it locally, or the `require("env")` at the top of `util.lua`/`client.lua` will
fail. This is the classic "gitignored local config" pattern.

---

## 5. Gamestate pattern (hump)

The project uses **[hump.gamestate](libs/hump/gamestate.lua)**, not the local
`statemachine.lua`. Each state is a plain table with lifecycle callbacks:

```lua
myState = {}
function myState:enter()  end   -- on switch-in (setup)
function myState:leave()  end   -- on switch-out (teardown / send transition RPC)
function myState:update(dt) end
function myState:draw()   end
Gamestate.switch(myState)       -- transition
```

`Gamestate.registerEvents()` in `main.lua` auto-wires LÖVE callbacks (`update`, `draw`,
`keypressed`, …) to the current state, so you don't manually dispatch.

**State flow:**

```
lobby → prep → ready → countdown → ripped → gameover ─(restart)→ prep
```

A recurring convention: the **server drives transitions**. On `state:leave` the server
sends a `STATE_TRANSITION` RPC; the client waits in its `update` loop for that RPC before
switching. So the two processes stay in lockstep.

### 5.1 The standalone state machine ([libs/statemachine.lua](libs/statemachine.lua)) — recommended for the new repo

hump gamestate is a **global singleton**: there is exactly one "current state" for the
whole game, and `registerEvents()` wires it straight to LÖVE's callbacks. That's perfect
for *screen flow* (menu → game → gameover) but it can't model, say, each enemy having its
own independent AI state.

`libs/statemachine.lua` is the more general tool. It's a small, dependency-free, **OOP,
instanceable** machine — you can spin up as many as you like. It exports two things:

```lua
local sm = require("libs.statemachine")   -- { StateMachine = ..., State = ... }
```

**`StateMachine` API:**

| Method | Purpose |
|--------|---------|
| `StateMachine:new()` | Create a machine instance |
| `machine:addState(name, state)` | Register a state table under a string key (also back-links `state.stateMachine = machine`) |
| `machine:transitionTo(name, ...)` | Calls the old state's `onExit`, swaps, then the new state's `onEnter(...)` (extra args forwarded) |
| `machine:update(dt)` / `machine:draw()` | Delegate to the current state if it defines them |

**`State`** is a base class with no-op `onEnter` / `onExit` / `update(dt)` / `draw()` you
override. Note the lifecycle names differ from hump: `onEnter`/`onExit` here vs
`enter`/`leave` in hump.

**Usage sketch:**

```lua
local sm = require("libs.statemachine")

local menu = sm.State:new()
function menu:onEnter() print("in menu") end
function menu:update(dt) if love.keyboard.isDown("return") then
    self.stateMachine:transitionTo("play")           -- states can drive their own transitions
end end
function menu:draw() love.graphics.print("Press ENTER", 100, 100) end

local play = sm.State:new()
function play:onEnter(difficulty) self.difficulty = difficulty end  -- transitionTo args land here

local machine = sm.StateMachine:new()
machine:addState("menu", menu)
machine:addState("play", play)
machine:transitionTo("menu")

-- then in LÖVE callbacks (you dispatch manually — unlike hump):
function love.update(dt) machine:update(dt) end
function love.draw()     machine:draw()     end
```

**Why carry it into the new repo:**

- **Multiple machines at once** — one for screens *and* one per entity (the file's own
  comment, *"only works for person, not chicken"*, is a leftover from exactly this: giving
  each character its own behavior machine). hump can't do this; a singleton has one state.
- **`transitionTo(name, ...)` forwards arguments** to `onEnter`, so you can pass context
  into a state (score, difficulty, the entity that triggered it) — cleaner than hump's
  global-variable handoff that this project relies on.
- No hidden globals, no `registerEvents` magic — you decide where `update`/`draw` get
  called, which makes it composable (nest a machine inside a hump state, etc.).

**Two ways to adopt it:**

1. *Replace hump gamestate entirely* — use one `StateMachine` for screen flow. Rename this
   project's `enter/leave` bodies to `onEnter/onExit` and dispatch `machine:update/draw`
   yourself from `love.update`/`love.draw`.
2. *Keep hump for screens, use `StateMachine` for entities* — hump switches menu/game/
   gameover, and inside the game state each unit owns a `StateMachine` for idle/chase/
   attack. This is the sweet spot and what the "chicken" comment was reaching for.

**Small things to tidy when you copy it:** it defines the globals `StateMachine` and
`State` *and* returns them in a table — prefer the returned table and drop the globals.
There's no `removeState`/`getState`, and `transitionTo` doesn't guard against an unknown
name (it'll set `currentState = nil` silently) — add a check if you want fail-loud
behavior.

---

## 6. Networking pattern (copy-worthy)

Plain **UDP via LuaSocket** (`require("socket")`), JSON-encoded messages via dkjson.
This is the most reusable *architecture* in the repo.

### Handshake

- **Server** ([server.lua](server.lua)): `udp:setsockname("*", 12345)`, non-blocking
  (`settimeout(0)`), then `receivefrom()` loop. On a `"join"` packet, records the client's
  `{ip, port}` and replies `"ack"`.
- **Client** ([client.lua](client.lua)): `udp:setpeername(server, 12345)`, sends `"join"`,
  blocks up to 5s for `"ack"`, then switches to non-blocking.

### Message convention

Every gameplay message is JSON with a `cmd` field naming the RPC. Each state file declares
its own local `ServerRpcCommands` / `ClientRpcCommands` tables of string constants, e.g.:

```lua
local ServerRpcCommands = { BALL_UPDATE = "ballUpdate", GAME_OVER = "gameOver" }

-- send (server → client)
udp:sendto(json.encode({ cmd = ServerRpcCommands.BALL_UPDATE, balls = ..., serverTime = t }),
           client.ip, client.port)

-- receive & dispatch
local data = udp:receive()          -- client side
local msg = json.decode(data)
if msg.cmd == ServerRpcCommands.BALL_UPDATE then ... end
```

Receivers always guard `err ~= "timeout"` because sockets are non-blocking.

### Authoritative server + client interpolation

The genuinely interesting reusable bit lives in [client.lua](client.lua):

- Server broadcasts ball state (position, velocity, angular velocity, angle, health) at
  `updateRate = 1/30`.
- Client pushes each snapshot into an **`interpolationBuffer`** (sorted by timestamp,
  old entries pruned) and renders the state at `currentTime - bufferDelay` by `lerp`-ing
  between the two surrounding snapshots (`getInterpolatedState` / `interpolateBallState`).
- `bufferDelay` adapts to measured `ping` so laggier links buffer more.

If you're building any authoritative-server LÖVE game, `client.lua`'s buffer + interpolate
approach is a solid starting template.

> ⚠️ There's a debug **fake-ping** toggle: pressing `p` on the server flips
> `isFakePingEnabled` and queues messages in `pendingMessages` instead of sending. It's
> half-wired (`sendToClient` references a `jsonData` that isn't in scope) — treat it as
> unfinished scaffolding, not a feature to copy as-is.

---

## 7. Physics pattern (love.physics / Box2D)

- **World:** `world = love.physics.newWorld(0, 0, true)` — zero gravity, top-down arena.
- **Walls** ([blocks.lua](blocks.lua)): four `static` rectangle bodies framing the screen,
  built with the body/shape/fixture triple. All tagged `PHYSICS_CATEGORIES.WALL`.
- **Blades** ([prep.lua](prep.lua) `prepBladePhyics`): `dynamic` bodies with angular +
  linear damping, restitution 1 (bouncy), tagged `PHYSICS_CATEGORIES.BEYBLADE`. The blade
  table is attached to each fixture via `fixture:setUserData(newBlade)` so collision
  callbacks can recover it.
- **Collisions** ([ripped.lua](ripped.lua) `beginContact`): `world:setCallbacks(beginContact)`,
  then branch on `a:getCategory()` / `b:getCategory()`. On wall/blade or blade/blade
  contact it flips `direction` and decrements `health`. This category-dispatch +
  `getUserData` pattern is the standard Box2D-in-LÖVE idiom.

`PHYSICS_CATEGORIES` (in [blade.lua](blade.lua)) uses power-of-two-ish values
(`BEYBLADE = 2, WALL = 4`) because Box2D categories are bitmask fixture categories.

---

## 8. Rendering odds and ends worth stealing

- **Animated background shader** ([main.lua](main.lua) + `UTIL.drawBackground`): a GLSL
  `effect` driven by an `iTime` uniform produces a slow cosine color wash. Self-contained,
  easy to lift.
- **Spiral rendering** ([blade.lua](blade.lua) `drawBlade`): draws an Archimedes spiral on
  top of each blade using `translate`/`rotate` and a per-segment color gradient — a nice
  reference for procedural line art.
- **Particle debris system** ([gameover.lua](gameover.lua)): a small hand-rolled particle
  system (`createDebrisParticle` / `spawnDebrisFromBeyblade` / `updateDebris` / `drawDebris`)
  with lifetime-based alpha fade, rotation, friction, and mixed triangle/circle/rect
  shapes. Fully generic — a good drop-in explosion effect.

---

## 9. Things NOT to copy / caveats

- **`libs/statemachine.lua`** is unused *in this repo* (hump gamestate is), but it's a
  keeper for the new one — **do** copy it. See §5.1 for the API and how to adopt it.
- **`game.lua`** (`transferSpin`) references an undefined `transferFactor` and isn't called
  from the live loop — it's abandoned scaffolding.
- **Heavy global state** — as noted in §3, most files aren't self-contained modules.
- **Hardcoded values** everywhere (origin `325,325`, `forceMod = 100000`, pentagon points,
  chase force). Fine for a jam game; parameterize before reusing.
- The commit history mentions temporary/fake-ping hacks still present in `main.lua` and
  `server.lua`.

---

## 10. Quick-start checklist for a new project

To reuse the networking + gamestate skeleton:

1. Copy `libs/` (hump + dkjson + **statemachine.lua**), or add them as submodules.
2. Copy `util.lua` and create a local `env.lua` (2 globals).
3. Copy `conf.lua` and adapt the `main.lua` boot sequence (require order, shader, gamestate
   registration).
4. Pick your state approach (see §5.1): `libs/statemachine.lua` for instanceable machines
   (screens **and** per-entity behavior), and/or hump gamestate for singleton screen flow.
5. Lift the UDP handshake from `server.lua` / `client.lua` and the `cmd`-based JSON RPC
   convention.
6. If you need lag-tolerant sync, port `client.lua`'s interpolation buffer.
