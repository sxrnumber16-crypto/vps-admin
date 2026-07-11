#!/usr/bin/env node
// =============================================================================
// JTG Panel - scripts/create_admin.cjs
// Non-interactive admin user bootstrap. Used by install.sh / update.sh so the
// panel is immediately usable without manual `npm run createuser` prompts.
//
// This file is CommonJS (.cjs) on purpose: the application's package.json sets
// "type": "module", which would otherwise force .js files into ESM and break
// `require()`. Running as .cjs keeps it portable no matter the cwd.
//
// Usage:
//   node scripts/create_admin.cjs --username admin --password "S3cret!" [--role admin]
//   USERNAME=admin PASSWORD=... node scripts/create_admin.cjs
//
// Reads/writes <INSTALL_DIR>/.data/users.json (same location the app uses).
// =============================================================================
const fs = require("fs");
const path = require("path");
const bcrypt = require("bcryptjs");

const INSTALL_DIR = process.env.INSTALL_DIR || "/opt/jtg-panel";
const DATA_DIR = path.join(INSTALL_DIR, ".data");
const USERS_FILE = path.join(DATA_DIR, "users.json");

function parseArgs(argv) {
  const out = { username: process.env.USERNAME, password: process.env.PASSWORD, role: "admin" };
  for (let i = 0; i < argv.length; i++) {
    const a = argv[i];
    if (a === "--username") out.username = argv[++i];
    else if (a === "--password") out.password = argv[++i];
    else if (a === "--role") out.role = argv[++i];
  }
  return out;
}

async function main() {
  const { username, password, role } = parseArgs(process.argv.slice(2));
  if (!username || !password) {
    console.error("ERROR: --username and --password are required.");
    process.exit(1);
  }
  if (password.length < 8) {
    console.error("ERROR: password must be at least 8 characters.");
    process.exit(1);
  }

  fs.mkdirSync(DATA_DIR, { recursive: true });
  let users = [];
  if (fs.existsSync(USERS_FILE)) {
    try { users = JSON.parse(fs.readFileSync(USERS_FILE, "utf8")); }
    catch { users = []; }
  }
  if (!Array.isArray(users)) users = [];

  const hashed = await bcrypt.hash(password, 10);
  const existing = users.find((u) => u.username === username);
  if (existing) {
    existing.password = hashed;
    existing.role = role;
    existing.passwordVersion = (existing.passwordVersion || 0) + 1;
    console.log(`Updated existing user '${username}'.`);
  } else {
    users.push({
      id: String(Date.now()),
      username,
      password: hashed,
      role,
      createdAt: new Date().toISOString(),
    });
    console.log(`Created admin user '${username}'.`);
  }

  fs.writeFileSync(USERS_FILE, JSON.stringify(users, null, 2));
  fs.chmodSync(USERS_FILE, 0o640);
  console.log("users.json written to " + USERS_FILE);
}

main().catch((e) => { console.error(e); process.exit(1); });
