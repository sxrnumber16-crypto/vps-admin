# JTG Panel — Production Deployment System

A commercial-grade, one-command deployment framework for the **JTG Panel**
(React + Vite + Express + TypeScript + Socket.IO + Dockerode) on Ubuntu 24.04.

```
sudo bash install.sh
```

…and the panel is live at **https://www.primevps.dpdns.org** with HTTPS,
reverse proxy, process supervision, firewall, brute-force protection, backups
and self-healing health checks — no manual configuration required.

---

## What gets deployed

| Layer        | Technology                                              |
|--------------|---------------------------------------------------------|
| App runtime  | Node.js LTS (NodeSource) + PM2 cluster (auto-restart)   |
| Process mgr  | systemd unit `jtg-panel.service` (`Restart=always`)     |
| Reverse proxy| Nginx (HTTP/2, gzip, caching, WebSockets, rate limit)  |
| TLS          | Let's Encrypt (auto-renew) + self-signed fallback       |
| Containers   | Docker Engine + Compose plugin                          |
| Firewall     | UFW (22/80/443 only)                                    |
| Hardening    | Fail2Ban (SSH + panel login), logrotate                 |
| Data         | `.data/`, `backups/` under `/opt/jtg-panel`             |

The stack **survives** VPS reboot, PM2 crash, Node crash, Docker restart and
Nginx restart — every failure path has an automatic recovery.

---

## Quick start

```bash
# 1. On a fresh Ubuntu 24.04 server as root:
sudo bash install.sh

# 2. Open https://www.primevps.dpdns.org and log in with the generated
#    admin credentials (printed at the end of the install + saved to
#    /etc/jtg-panel/admin.env , mode 600).
```

### Install options

| Flag             | Purpose                                   |
|------------------|-------------------------------------------|
| `--domain FQDN`  | Override deployment domain                |
| `--email EMAIL`  | Let's Encrypt / admin contact             |
| `--port PORT`    | Local app port (default `3000`)           |
| `--admin-user`   | Initial admin username (default `admin`)  |
| `--admin-pass`   | Initial admin password (random if unset)  |
| `--no-ssl`       | Skip Let's Encrypt, keep self-signed      |
| `--skip-upgrade` | Don't run `apt full-upgrade`              |

---

## File layout

```
deploy/
├── common.sh            Shared config + logging/retry/secret helpers (sourced by all)
├── install.sh           One-command production installer (orchestrator)
├── update.sh            Pull → build → restart, with automatic rollback
├── backup.sh            Timestamped, compressed, pruned backups
├── restore.sh           Restore latest / selected backup + integrity verify
├── uninstall.sh         Safe, prompted removal of the whole stack
├── ssl.sh               Let's Encrypt (webroot) + self-signed fallback + renew
├── healthcheck.sh       Stack health check; restarts failed services
├── monitor.sh           Live status dashboard (--watch for live mode)
├── ecosystem.config.js  PM2 cluster config (loads secrets from .env at runtime)
├── jtg-panel.service    systemd unit (runs PM2 --no-daemon, Restart=always)
├── nginx.conf           Production reverse-proxy template (rendered on install)
├── .env.example         Documented environment template
├── README.md
├── logs/                Installer log staging
├── scripts/             setup_firewall / fail2ban / logrotate / limits / create_admin
└── system/              logrotate + fail2ban + nginx rate-limit drop-ins
```

After install, the framework is also copied to `/opt/jtg-panel/deploy/` so all
maintenance commands run from the deployed copy:

```bash
bash /opt/jtg-panel/deploy/update.sh
bash /opt/jtg-panel/deploy/backup.sh
bash /opt/jtg-panel/deploy/restore.sh --list
bash /opt/jtg-panel/deploy/healthcheck.sh
bash /opt/jtg-panel/deploy/monitor.sh --watch
bash /opt/jtg-panel/deploy/ssl.sh
bash /opt/jtg-panel/deploy/uninstall.sh
```

---

## Architecture & resilience

### Process supervision (the "never goes down" guarantee)
* **systemd** (`jtg-panel.service`) launches PM2 with `--no-daemon` and
  `Restart=always`, so if the PM2 process tree dies the OS restarts it.
* **PM2** runs the app in **cluster mode** (`instances: max`) with
  `max_memory_restart`, `autorestart` and `max_restarts`, so an individual
  Node worker crash is recovered inside the same PM2 daemon.
* `Wants=/Requires=docker.service` and `After=nginx.service` guarantee correct
  boot ordering after a reboot.

### WebSockets / Socket.IO
Nginx proxies `/socket.io/` with `Upgrade`/`Connection` headers and uses
`ip_hash` upstream stickiness so a client's real-time connection stays pinned to
one PM2 worker (the app uses Socket.IO's in-memory adapter).

### Secrets
`install.sh` generates `JWT_SECRET`, `SESSION_SECRET` and `API_SECRET` with
`openssl rand`, writes them to `/opt/jtg-panel/.env` (mode `600`, owned by the
unprivileged `jtg` user) and PM2 injects them into the worker environment.
Secrets are **never** hard-coded in committed files.

### TLS
`ssl.sh` always renders Nginx with a baseline **self-signed** certificate first
(so HTTPS works immediately and the ACME HTTP-01 challenge is served on :80),
then attempts Let's Encrypt. The Certbot auto-renew timer is enabled. Re-run
`bash ssl.sh` once DNS is pointed at the host to switch to a trusted cert.

---

## Backups & restore

`backup.sh` archives: application code (excl. `node_modules`/`.git`), the
`.data` and `backups` directories, configuration (`.env`, ecosystem, Nginx site,
systemd unit, SSL state) and Docker metadata (container/image inventory).
Backups are stored in `/var/backups/jtg-panel`, compressed (`.tar.gz`, mode
`600`) and pruned to the 7 most recent.

```bash
bash /opt/jtg-panel/deploy/backup.sh
bash /opt/jtg-panel/deploy/restore.sh            # latest
bash /opt/jtg-panel/deploy/restore.sh --list     # choose one
bash /opt/jtg-panel/deploy/restore.sh /var/backups/jtg-panel-20260101-120000.tar.gz
```

---

## Monitoring & health

```bash
bash /opt/jtg-panel/deploy/monitor.sh             # one-shot dashboard
bash /opt/jtg-panel/deploy/monitor.sh --watch     # refreshes every 5s
bash /opt/jtg-panel/deploy/healthcheck.sh         # checks + auto-restarts
bash /opt/jtg-panel/deploy/healthcheck.sh --quiet # exit code only (for cron)
```

Wire `healthcheck.sh --quiet` into cron for continuous self-healing, e.g.:

```cron
*/5 * * * *  root  /opt/jtg-panel/deploy/healthcheck.sh --quiet >> /var/log/jtg-panel/healthcron.log 2>&1
```

---

## Logs

| Log                         | Path                                  |
|-----------------------------|---------------------------------------|
| Installer                   | `/var/log/jtg-panel/install.log`      |
| Application (PM2)           | `/var/log/jtg-panel/pm2-*.log`        |
| Nginx access/error          | `/var/log/jtg-panel/nginx-*.log`      |
| Admin credentials (mode 600)| `/etc/jtg-panel/admin.env`            |

All logs are rotated daily (14 rotations, compressed) via logrotate.

---

## Configuration reference

Key values live at the top of `deploy/common.sh` and may be overridden via
environment variables before running any script:

| Variable        | Default                     | Meaning                    |
|-----------------|-----------------------------|----------------------------|
| `APP_NAME`      | `jtg-panel`                 | Service / file name prefix |
| `APP_USER`      | `jtg`                       | Unprivileged runtime user  |
| `INSTALL_DIR`   | `/opt/jtg-panel`            | Clone / build location     |
| `REPO_URL`      | `…/JishnuTheGamer/Jtg.git`  | Source repository          |
| `BRANCH`        | `main`                      | Git branch                 |
| `DOMAIN`        | `www.primevps.dpdns.org`    | Public FQDN                |
| `APP_PORT`      | `3000`                      | Local Node port            |
| `NODE_MAJOR`    | `20`                        | Node.js LTS major          |
| `BACKUP_DIR`    | `/var/backups/jtg-panel`    | Backup store               |
| `LOG_DIR`       | `/var/log/jtg-panel`        | Log store                  |

---

## Troubleshooting

| Symptom                                  | Fix                                                        |
|------------------------------------------|------------------------------------------------------------|
| Browser warns about cert                 | DNS not ready at install; run `bash ssl.sh` again         |
| 502 after update                         | `bash healthcheck.sh` (auto-restarts) or `bash update.sh` |
| Port 3000 already in use                 | `systemctl stop jtg-panel` then check for stray `pm2`      |
| Forgot admin password                    | `node /opt/jtg-panel/deploy/scripts/create_admin.js --username admin --password NEWPASS` |
| Panel unreachable after reboot           | `systemctl status jtg-panel nginx docker`                  |

---

## Security notes

* The app runs as the unprivileged `jtg` user (member of `docker` group) — never
  as root.
* The systemd unit applies `NoNewPrivileges`, `ProtectSystem=strict` (with
  targeted `ReadWritePaths`) and `SupplementaryGroups=docker`.
* UFW allows only 22/80/443; Fail2Ban bans brute-force sources; security headers
  (HSTS, X-Content-Type-Options, CSP, …) are set in Nginx.
* `.env` is `600` and excluded from backups' world readability.

---

## Uninstall

```bash
sudo bash /opt/jtg-panel/deploy/uninstall.sh          # prompted
sudo bash /opt/jtg-panel/deploy/uninstall.sh --yes     # non-interactive
```

This stops/disables the service, removes PM2/Nginx/systemd/Fail2Ban artifacts
and (with confirmation) Docker containers, logs, backups and the app directory.
