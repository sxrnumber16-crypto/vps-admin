/*******************************************************************************
 * JTG Panel - ecosystem.config.js  (PM2 process manager configuration)
 *
 * This file is installed to ${INSTALL_DIR}/ecosystem.config.js.
 * Secrets are loaded at runtime from ${INSTALL_DIR}/.env (which is git-ignored
 * and protected with 600 perms) so they are NEVER hard-coded here.
 *
 * Cluster mode: the app uses Socket.IO with an in-memory adapter. To keep
 * real-time features working we pair PM2 cluster with NGINX `ip_hash` sticky
 * sessions (configured in nginx.conf). If you scale to multiple hosts you
 * should switch to @socket.io/cluster-adapter + Redis.
 ******************************************************************************/

const fs = require("fs");
const path = require("path");

const INSTALL_DIR = "/opt/jtg-panel";
const ENV_PATHS = [path.join(INSTALL_DIR, ".env"), path.join(__dirname, ".env")];

// Minimal, dependency-free .env parser (the app itself does not import dotenv,
// so PM2 must inject the variables into the worker environment).
function loadEnv() {
  const env = {};
  for (const p of ENV_PATHS) {
    if (!fs.existsSync(p)) continue;
    const raw = fs.readFileSync(p, "utf8");
    for (const line of raw.split(/\r?\n/)) {
      const m = line.match(/^\s*([A-Z0-9_]+)\s*=\s*(.*)\s*$/i);
      if (!m) continue;
      let val = m[2].trim();
      if ((val.startsWith('"') && val.endsWith('"')) || (val.startsWith("'") && val.endsWith("'"))) {
        val = val.slice(1, -1);
      }
      if (val.length) env[m[1]] = val;
    }
    break;
  }
  return env;
}

const env = loadEnv();

module.exports = {
  apps: [
    {
      name: "jtg-panel",
      script: "dist/server.cjs",
      cwd: INSTALL_DIR,
      instances: "max",          // cluster mode - utilises all CPU cores
      exec_mode: "cluster",
      instance_var: "NODE_APP_INSTANCE",
      autorestart: true,
      max_restarts: 20,
      min_uptime: "10s",
      listen_timeout: 8000,
      kill_timeout: 15000,
      // Restart a worker if it exceeds this memory budget (prevents leaks
      // from taking the whole host down).
      max_memory_restart: "700M",
      watch: false,
      ignore_watch: ["node_modules", "dist", ".data", "backups", "logs"],
      env: {
        NODE_ENV: env.NODE_ENV || "production",
        PORT: env.PORT || 3000,
        APP_URL: env.APP_URL || "https://www.primevps.dpdns.org",
        JWT_SECRET: env.JWT_SECRET || "",
        SESSION_SECRET: env.SESSION_SECRET || "",
        API_SECRET: env.API_SECRET || "",
        GEMINI_API_KEY: env.GEMINI_API_KEY || "",
        DOCKER_HOST: env.DOCKER_HOST || "unix:///var/run/docker.sock",
      },
      // Logging handled by PM2 + logrotate
      log_date_format: "YYYY-MM-DD HH:mm:ss Z",
      error_file: "/var/log/jtg-panel/pm2-error.log",
      out_file: "/var/log/jtg-panel/pm2-out.log",
      merge_logs: true,
      time: true,
    },
  ],
};
