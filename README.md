# MECH AUTOBATTLER (d2plus)

A multiplayer, turn-based mech autobattler for [LÖVE](https://love2d.org/) (11.x),
built from the design doc in the repo root (`Gundam autobattler.pdf/.docx`) and
the UI mockup (`main_ui_screenshot.png`).

Build a mech out of scrapyard junk in six slots — **head, torso, two arms, two
legs** — watch it fight another pilot's mech part-vs-part, collect the spoils
of war, buy better junk, repeat. Last core standing wins.

The mech renders as disconnected floating parts, Rayman-Origins style, each
bobbing on its own sine wave. Item art uses the preview PNGs from the Kenney
packs in `game_assets/` (each item maps to a pack that also contains a matching
3D model for later).

---

## Running it

Requires LÖVE 11.x on each machine (use `lovec.exe` on Windows to see console
logs). All commands run from the repo root.

```sh
# quickest: one process hosts and plays
lovec .                     # click HOST LOCAL GAME (server runs in-process;
                            # friends join your IP, bots fill empty seats)

# or the classic dedicated-server way
lovec . --server            # optional: --port 12345
lovec .                     # then enter the server's IP and hit CONNECT
lovec . --connect 127.0.0.1 # or auto-connect from the CLI
```

The **first client to join is the host** and gets the START GAME button once at
least 2 players are in the lobby. The host can also **ADD BOT** to fill seats
with server-side bots (they build, fight, and shop on their own — and count
toward the 2-player minimum, so one human + one bot is a valid game).

### Browser build

The game also runs in the browser via [love.js](https://github.com/Davidobot/love.js):

```powershell
powershell -ExecutionPolicy Bypass -File deploy\build_web.ps1   # -> deploy/web-build/
```

On the web the menu shows **FIND MATCH** instead of an address field: it walks
the public server list (`PUBLIC_SERVERS` in `src/net/protocol.lua`) and joins
the first server with an open lobby — servers that are mid-game or full answer
`busy` and the scan moves on. Hosting, nginx WSS proxying, and pm2 are covered
in `deploy/DEPLOY.md`.

### Dev / test modes

```sh
lovec . --selftest            # unit tests: json, protocol, items, battle sim,
                              #   websocket framing, bots, transport loopback
lovec . --bot ALICE           # headless bot client (plays a whole game)
lovec . --preview design      # boot a screen with mock data, save a screenshot
                              #   (design | battle | spoils | menu | lobby)
lovec . --server --dev        # DEV MODE server: every player starts with one of
                              #   every item + 9999 scrap (build prototyping)
lovec . --preview design --dev # the preview mock inventory holds all items too
lua server/standalone.lua     # server under plain Lua (needs luasocket)
                              #   (also accepts a port and --dev)
```

A full end-to-end smoke test on one machine:

```sh
lovec . --server &
lovec . --bot ALICE &
lovec . --bot BOB &
```

The bots join, the host bot starts, they equip/fight/shop until one core dies,
then everyone exits.

## How a round plays

1. **Design phase** — drag items from the inventory onto a slot row *or the
   body part itself*. Drag an installed part to another slot to move it, or
   off the mech to strip it (right-click also strips). A plain click inspects
   an item. ENTER or READY FOR BATTLE when done.
2. **Battle phase** — when everyone is ready, the server pairs players at
   random (FTL-style map encounters come later), simulates the whole fight,
   and sends the script. One part attacks an enemy part (target chosen by
   weighted random on **aggro**), then the enemy takes a turn; repeat until
   one side has no functional parts. Damage per hit = 10 + part attack.
   Hover any part — yours or the enemy's — for its stats, live HP and ability.
   Hold SPACE to fast-forward, S to skip.
3. **Spoils of war** — the loser's core takes damage (more if the winner kept
   more parts alive). Everyone earns scrap (winner earns more; odd player out
   gets a bye payment). Spend scrap in your personal shop, then CONTINUE.
4. Back to design. A player at 0 core health is eliminated; last mech standing
   wins, and the server resets into a rematch lobby.

## Architecture

```
main.lua                 entry point for every process kind (client/server/bot/
conf.lua                 selftest/preview); window disabled for headless modes
src/
  json.lua               pure-Lua JSON (tested by --selftest)
  statemachine.lua       instanceable state machine (per docs/prev_game_jam.md §5.1)
  util.lua               colors, lerp/clamp, panels, bars, background shader
  ui.lua                 Button / TextInput widgets
  botclient.lua          headless test client
  selftest.lua           unit tests
  net/
    protocol.lua         message constants + newline-delimited JSON framing,
                         public server list for web matchmaking
    client.lua           non-blocking TCP client (async connect on web, where
                         Emscripten turns the socket into a WebSocket)
  data/
    items.lua            the design-doc item table + shop/starter rolls
  game/
    slots.lua            the six part slots (shared client/server)
    battle_sim.lua       pure battle simulation (server-authoritative)
    mechview.lua         floating-parts mech renderer (design + battle)
    images.lua           lazy image cache with loud-magenta fallback
  states/                one file per screen: menu, lobby, design, battle,
                         spoils, gameover
server/
  init.lua               transport shell (accept/read/frame) — NO love.*;
                         raw TCP and WebSocket on the same port, autodetected
  websocket.lua          pure-Lua RFC 6455: sha1/base64/handshake/frames
  game_server.lua        authoritative game rules & phase flow — NO love.*;
                         server-side bots live here too
  standalone.lua         run the server under plain Lua (what pm2 runs)
deploy/
  build_web.ps1          package game.love and build the love.js bundle
  ecosystem.config.js    pm2: three public servers (d2-1/2/3)
  nginx-d2plus.conf      WSS 8790-8792 -> 127.0.0.1:8800-8802
  DEPLOY.md              the full VPS + browser hosting guide
```

### Networking

TCP with newline-delimited JSON, each message tagged with a `cmd` field — the
same RPC convention as the previous jam (docs/prev_game_jam.md), but TCP
instead of UDP because this game is turn-based: reliable ordered delivery is
exactly what a lockstep phase flow wants, and there is no realtime state to
interpolate.

The browser build speaks the exact same protocol: love.js/Emscripten turns
each luasocket TCP connection into a WebSocket (binary subprotocol), and the
server detects per connection whether it is talking to raw TCP bytes or
WebSocket frames (`server/websocket.lua`). One server process serves both
kinds of client at once.

The server is **composable by design**: `server/` never touches `love.*`, so
the same module runs headless under LÖVE, under plain Lua, or — the intended
future — constructed in-process by a client acting as host, pumping
`server:update(dt)` as a sidecar from its own loop.

### Authority

The server owns all state: inventories, loadouts, scrap, core health, shop
contents, and the battle outcome (the full fight is simulated server-side and
shipped as a script; clients only animate it — a client cannot lie about a
result).

## Current simplifications / roadmap

- **Item abilities** (Fork's attack debuff, Auto Barrier's damage null, EMP,
  three-of-a-kind fusion, ...) are displayed but not yet applied by the sim.
  `battle_sim.lua` is the single place to add them.
- **Enemy selection is random**; the FTL-style map (fuel, branching paths,
  galaxies, UBI scaling) from the design doc is not in yet. The `MAP [soon]`
  button marks the spot.
- **One item per part** (the doc's multi-slot frames with FrameUpgrades can
  layer on later).
- **Host-as-sidecar**: currently the server is a separate process; the client
  "HOST" button that spawns/embeds one is the next networking step.
- No design-phase timer; a round waits for every player to ready up.
- Placeholder items from the doc with blank rows (Solar Panels, Wings, Dragon
  Bones) ship with guessed stats, marked WIP in their descriptions.
