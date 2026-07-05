// pm2 config for the three public d2plus game servers.
//
//   pm2 start deploy/ecosystem.config.js
//   pm2 save            # survive reboots (with `pm2 startup` done once)
//
// Name <-> port mapping (the old gs-7780/--port 7781 mismatch, never again):
//   d2-1 -> 127.0.0.1:7780   <- nginx wss :7770
//   d2-2 -> 127.0.0.1:7781   <- nginx wss :7771
//   d2-3 -> 127.0.0.1:7782   <- nginx wss :7772
//
// Each process is the plain-Lua server (server/standalone.lua): no LÖVE
// needed on the VPS, just `apt install luajit lua-socket`.

const CWD = "/opt/d2plus"; // where the repo lives on the VPS

module.exports = {
  apps: [7780, 7781, 7782].map((port, i) => ({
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
