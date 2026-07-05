# Deploying d2plus: browser build + public servers

```
 browser tab                      VPS
┌───────────────┐    wss://:7770 ┌─────────┐  ws  ┌──────────────────┐
│ love.js build │ ──────────────>│  nginx  │─────>│ 127.0.0.1:7780   │ pm2 d2-1
│ (static page) │    wss://:7771 │  (TLS)  │─────>│ 127.0.0.1:7781   │ pm2 d2-2
└───────────────┘    wss://:7772 └─────────┘─────>│ 127.0.0.1:7782   │ pm2 d2-3
                                                  └──────────────────┘
                                              luajit server/standalone.lua
```

How matchmaking works: the web client's **FIND MATCH** tries the servers in
`PUBLIC_SERVERS` (src/net/protocol.lua) in order. A server that is mid-game
or full answers `busy` and the client moves on; the first open lobby wins.
The first pilot into an empty lobby is the **host** and can start the game
or **ADD BOT** to fill seats (bots equip, fight, and shop server-side).
When the last human disconnects, a server resets itself to an empty lobby.

The game servers speak both raw TCP (desktop clients) and WebSocket
(browser clients) on the same port — nginx only terminates TLS. No
websockify, no node wrapper.

> **Port conflict warning:** this reuses the previous game's 7770-7772 /
> 7780-7782 block. If the old `gs-*` processes are still running, either
> `pm2 delete` them or move d2plus to a free block (change
> `deploy/nginx-d2plus.conf`, `deploy/ecosystem.config.js`, and
> `PUBLIC_SERVERS` in `src/net/protocol.lua`, then rebuild the web bundle).

## 1. VPS: game servers

The server is pure Lua (`server/` never touches `love.*`), so **LÖVE is not
needed on the VPS** — just LuaJIT and luasocket:

```sh
sudo apt install luajit lua-socket
```

Get the code up (art is not needed server-side, and `game_assets/` is
gitignored anyway):

```sh
rsync -av --exclude .git --exclude game_assets --exclude deploy/web-build \
    --exclude deploy/.tools --exclude "*.pdf" --exclude "*.docx" \
    ./ user@vps:/opt/d2plus/
```

Smoke-test one server by hand:

```sh
luajit /opt/d2plus/server/standalone.lua 7780
# elsewhere: curl http://127.0.0.1:7780/   ->   "d2plus game server"
```

### pm2

```sh
sudo npm i -g pm2            # if not already there from the previous game
cd /opt/d2plus
pm2 start deploy/ecosystem.config.js
pm2 save                     # and `pm2 startup` once, if never done
pm2 logs d2-1                # watch hangar 1
```

`d2-1/2/3` map to ports 7780/7781/7782 (documented in the ecosystem file —
names no longer lie about ports).

### nginx + firewall

```sh
sudo cp deploy/nginx-d2plus.conf /etc/nginx/sites-available/d2plus.conf
sudo ln -s /etc/nginx/sites-available/d2plus.conf /etc/nginx/sites-enabled/
sudo nginx -t && sudo systemctl reload nginx
sudo ufw allow 7770:7772/tcp
```

Certificates: the config reuses the existing letsencrypt certs for
`static.kongroo.xyz`. Quick check from anywhere:

```sh
curl -k https://static.kongroo.xyz:7770/   ->   "d2plus game server"
```

## 2. Web build

On the dev machine (needs node; LÖVE not required):

```powershell
powershell -ExecutionPolicy Bypass -File deploy\build_web.ps1
```

That stages code + preview art only (~2.5MB), packs `game.love`, runs
love.js in compatibility mode (no special headers needed), and patches
`index.html` so Emscripten dials `wss://host:port/` from an https page
(`ws://` from plain http for local testing).

Test locally before uploading — run a server and point the page at it:

```sh
lovec . --server                      # terminal 1 (default port 12345)
cd deploy/web-build && python -m http.server 8080    # terminal 2
# open http://127.0.0.1:8080 and click LOCALHOST (DEV)
```

(The LOCALHOST button dials ws://127.0.0.1:12345; a custom host:port typed
into the box works too.)

Upload:

```sh
rsync -av --delete deploy/web-build/ user@vps:/var/www/d2plus/
```

Serve it from the existing 443 server block — snippet at the bottom of
`deploy/nginx-d2plus.conf`. The page then lives at
`https://static.kongroo.xyz/d2plus/` and FIND MATCH goes straight to the
three WSS hangars.

Desktop players are unaffected: same protocol over raw TCP, `lovec .` and
CONNECT as always (they'd need a directly reachable TCP port, e.g. LAN or a
server run with the port open — the 777x ports are WSS/TLS only).

## 3. LÖVE on a headless Ubuntu VPS (optional)

You do **not** need this to run the game servers — that's the whole point
of `standalone.lua`. But if you ever want actual LÖVE on the VPS (e.g. to
run `--bot` clients against a live server for load testing):

```sh
sudo apt install love        # 11.x on ubuntu 22.04+/24.04
```

LÖVE links SDL, and SDL wants a video driver even with `t.window = false`.
On a machine with no X/Wayland, use SDL's dummy driver:

```sh
SDL_VIDEODRIVER=dummy love /opt/d2plus --server --port 7780
SDL_VIDEODRIVER=dummy love /opt/d2plus --bot ALICE --connect 127.0.0.1 --port 7780
```

If a distro build refuses even that, `xvfb-run -a love /opt/d2plus ...`
(after `apt install xvfb`) always works. For newer LÖVE than the distro
ships, use the official AppImage (`--appimage-extract` on servers without
FUSE) — but for this repo, luajit + pm2 covers everything the VPS does.

## Cheat sheet

| thing            | where                                             |
|------------------|---------------------------------------------------|
| server list      | `PUBLIC_SERVERS` in `src/net/protocol.lua`        |
| lobby size cap   | `MAX_PLAYERS` in `server/game_server.lua` (8)     |
| pm2 processes    | `pm2 ls` → d2-1/2/3 = 7780/7781/7782              |
| restart servers  | `pm2 restart d2-1 d2-2 d2-3`                      |
| server logs      | `pm2 logs d2-2`                                   |
| health check     | `curl http://127.0.0.1:7780/`                     |
| redeploy web     | build_web.ps1 → rsync `deploy/web-build/`         |
| redeploy servers | rsync repo → `pm2 restart all`                    |
