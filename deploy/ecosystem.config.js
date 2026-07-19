// pm2 config for the three public d2plus game servers.
//
//   pm2 start deploy/ecosystem.config.js
//   pm2 save            # survive reboots (with `pm2 startup` done once)
//
// Name <-> port mapping (name matches port, unlike the old gs-* setup):
//   d2-1 -> 127.0.0.1:8800   <- nginx wss :8790
//   d2-2 -> 127.0.0.1:8801   <- nginx wss :8791
//   d2-3 -> 127.0.0.1:8802   <- nginx wss :8792
// This is a fresh 8xxx block, separate from the previous game's 777x/778x.
//
// Each process is the plain-Lua server (server/standalone.lua): no LÖVE
// needed on the VPS, just `apt install luajit lua-socket`.

const CWD = "/root/d2plus"; // where the repo lives on the VPS
const ports = [8800, 8801, 8802]; // ports to run the three servers on

module.exports = {
  apps: ports.map((port, i) => ({
    name: `d2-${i + 1}`,
    script: "server/standalone.lua",
    interpreter: "luajit",
    args: String(port),
    cwd: CWD,
    autorestart: true,
    restart_delay: 2000,
    max_memory_restart: "200M",
  })),
};
