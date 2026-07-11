#!/usr/bin/env bash
# =============================================================================
# JTG Panel - install.sh
# One-command production deployment for the JTG hosting panel.
#
#   sudo bash install.sh
#
# What it does (idempotent, with automatic retry / recovery):
#   * Hardens & updates Ubuntu 24.04
#   * Installs git, curl, wget, build-essential, Node.js LTS, PM2, Docker,
#     Docker Compose, Nginx, Certbot, UFW, Fail2Ban, logrotate
#   * Clones the repo, installs deps and builds the production bundle
#   * Generates secure secrets + an admin account
#   * Configures PM2 (cluster) + systemd (survives reboot/crash)
#   * Configures Nginx (HTTP/2, compression, caching, WebSockets, rate limit)
#   * Obtains a Let's Encrypt certificate (self-signed fallback if DNS isn't ready)
#   * Enables firewall (22/80/443 only) + Fail2Ban
#   * Runs a health check and prints a deployment summary
#
# Optional arguments:
#   --domain <fqdn>        Override deployment domain
#   --email <email>        Let's Encrypt / admin contact email
#   --port <port>          Local app port (default 3000)
#   --admin-user <name>    Initial admin username (default: admin)
#   --admin-pass <pass>    Initial admin password (random if omitted)
#   --no-ssl               Skip Let's Encrypt (keep self-signed)
#   --skip-upgrade         Do not run apt full-upgrade
# =============================================================================

set -uo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "${SCRIPT_DIR}/common.sh"
require_root

STATE_DIR="/etc/${APP_NAME}"
mkdir -p "${STATE_DIR}" "${LOG_DIR}" "${BACKUP_DIR}"

# --- Parse arguments ----------------------------------------------------------
SKIP_UPGRADE=0
NO_SSL=0
ADMIN_USER="admin"
ADMIN_PASS=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    --domain)     DOMAIN="$2"; CERTBOT_EMAIL="admin@${DOMAIN}"; shift 2 ;;
    --email)      CERTBOT_EMAIL="$2"; shift 2 ;;
    --port)       APP_PORT="$2"; shift 2 ;;
    --admin-user) ADMIN_USER="$2"; shift 2 ;;
    --admin-pass) ADMIN_PASS="$2"; shift 2 ;;
    --no-ssl)     NO_SSL=1; shift ;;
    --skip-upgrade) SKIP_UPGRADE=1; shift ;;
    -h|--help)    grep '^#' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) warn "Unknown argument: $1"; shift ;;
  esac
done

# Load any persisted SSL state from a previous run
if [[ -f "${STATE_DIR}/ssl.env" ]]; then
  source "${STATE_DIR}/ssl.env"
fi

export DOMAIN APP_PORT CERTBOT_EMAIL ADMIN_USER ADMIN_PASS

banner "JTG Panel Production Installer v${FRAMEWORK_VERSION}"
info "Domain      : ${DOMAIN}"
info "App port    : ${APP_PORT}"
info "Install dir : ${INSTALL_DIR}"
info "App user    : ${APP_USER}"

# =============================================================================
# Step 1 - System update
# =============================================================================
update_system() {
  apt-get update -y
  if [[ "${SKIP_UPGRADE}" -eq 0 ]]; then
    DEBIAN_FRONTEND=noninteractive apt-get upgrade -y
  fi
  DEBIAN_FRONTEND=noninteractive apt-get dist-upgrade -y
}
run_step "Updating Ubuntu packages" retry 3 5 update_system

# =============================================================================
# Step 2 - Base tooling
# =============================================================================
install_base() {
  DEBIAN_FRONTEND=noninteractive apt-get install -y \
    git curl wget build-essential ca-certificates gnupg lsb-release \
    unzip zip software-properties-common apt-transport-https \
    ufw fail2ban logrotate
}
run_step "Installing base tooling" retry 3 5 install_base

# =============================================================================
# Step 3 - Node.js LTS (NodeSource)
# =============================================================================
install_node() {
  if cmd_exists node && [[ "$(node -v 2>/dev/null | cut -d. -f1 | tr -d v)" -ge "${NODE_MAJOR}" ]]; then
    info "Node.js already present: $(node -v)"
    return 0
  fi
  curl -fsSL "https://deb.nodesource.com/setup_${NODE_MAJOR}.x" -o /tmp/nodesource.sh
  bash /tmp/nodesource.sh
  DEBIAN_FRONTEND=noninteractive apt-get install -y nodejs
  npm install -g pm2
}
run_step "Installing Node.js ${NODE_MAJOR}.x + PM2" retry 3 10 install_node

# =============================================================================
# Step 4 - Docker + Compose plugin
# =============================================================================
install_docker() {
  if cmd_exists docker && systemctl list-unit-files docker.service >/dev/null 2>&1; then
    info "Docker already installed - skipping repository setup"
  else
    install -m 0755 -d /etc/apt/keyrings
    rm -f /etc/apt/keyrings/docker.gpg
    curl -fsSL https://download.docker.com/linux/ubuntu/gpg | gpg --dearmor -o /etc/apt/keyrings/docker.gpg
    chmod a+r /etc/apt/keyrings/docker.gpg
    . /etc/os-release
    echo "deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/docker.gpg] https://download.docker.com/linux/ubuntu ${VERSION_CODENAME} stable" > /etc/apt/sources.list.d/docker.list
    apt-get update -y
    DEBIAN_FRONTEND=noninteractive apt-get install -y \
      docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin
  fi
  # Best-effort: Docker may be unavailable inside some virtualized sandboxes.
  systemctl enable docker >/dev/null 2>&1 || true
  systemctl start docker >/dev/null 2>&1 || true
  getent group docker >/dev/null || groupadd docker
}
run_step "Installing Docker Engine + Compose" retry 3 10 install_docker

# =============================================================================
# Step 5 - Nginx + Certbot
# =============================================================================
install_web() {
  DEBIAN_FRONTEND=noninteractive apt-get install -y nginx certbot python3-certbot-nginx
  systemctl enable --now nginx
}
run_step "Installing Nginx + Certbot" retry 3 5 install_web

# =============================================================================
# Step 6 - Create dedicated, unprivileged application user (in docker group)
# =============================================================================
create_app_user() {
  if ! id -u "${APP_USER}" >/dev/null 2>&1; then
    useradd --system --create-home --shell /usr/sbin/nologin "${APP_USER}"
  fi
  usermod -aG docker "${APP_USER}" || true
}
run_step "Creating application user '${APP_USER}'" create_app_user

# =============================================================================
# Step 7 - Clone repository
# =============================================================================
clone_repo() {
  if [[ -d "${INSTALL_DIR}/.git" ]]; then
    info "Repository already present - pulling latest"
    git -C "${INSTALL_DIR}" fetch --all --quiet
    git -C "${INSTALL_DIR}" checkout "${BRANCH}" --quiet
    git -C "${INSTALL_DIR}" reset --hard "origin/${BRANCH}" --quiet
  else
    rm -rf "${INSTALL_DIR}"
    git clone --depth 1 --branch "${BRANCH}" "${REPO_URL}" "${INSTALL_DIR}"
  fi
}
run_step "Cloning ${REPO_URL} (${BRANCH})" retry 3 5 clone_repo

# =============================================================================
# Step 8 - Install dependencies + build
# =============================================================================
build_app() {
  cd "${INSTALL_DIR}"
  npm install --no-audit --no-fund
  npm run build
}
run_step "Installing dependencies + building" retry 3 15 build_app

# =============================================================================
# Step 9 - Deploy the deployment framework itself into the install dir
# =============================================================================
deploy_framework() {
  rm -rf "${INSTALL_DIR}/deploy"
  cp -r "${SCRIPT_DIR}" "${INSTALL_DIR}/deploy"
  chown -R "${APP_USER}:${APP_USER}" "${INSTALL_DIR}/deploy"
  chmod 750 "${INSTALL_DIR}/deploy"
}
run_step "Deploying framework scripts" deploy_framework

# =============================================================================
# Step 10 - Generate production .env with secure secrets
# =============================================================================
generate_env() {
  local jwt session api
  jwt="$(generate_secret 64)"
  session="$(generate_secret 64)"
  api="$(generate_secret 64)"
  cat > "${INSTALL_DIR}/.env" <<EOF
NODE_ENV=production
PORT=${APP_PORT}
APP_URL=https://${DOMAIN}
JWT_SECRET=${jwt}
SESSION_SECRET=${session}
API_SECRET=${api}
GEMINI_API_KEY=
DOCKER_HOST=unix:///var/run/docker.sock
EOF
  chown "${APP_USER}:${APP_USER}" "${INSTALL_DIR}/.env"
  chmod 600 "${INSTALL_DIR}/.env"
  info "Generated .env with secure JWT/SESSION/API secrets"
}
run_step "Generating production .env" generate_env

# =============================================================================
# Step 11 - Create required directories
# =============================================================================
create_dirs() {
  mkdir -p "${INSTALL_DIR}/.data" "${INSTALL_DIR}/.data/temp" \
           "${INSTALL_DIR}/backups" "${LOG_DIR}" "${RUN_DIR}" \
           "/var/www/${DOMAIN}/html" "${STATE_DIR}" "/etc/ssl/${APP_NAME}"
  chown -R "${APP_USER}:${APP_USER}" "${INSTALL_DIR}/.data" "${INSTALL_DIR}/backups"
  chown -R "${APP_USER}:adm" "${LOG_DIR}"
  chmod 750 "${INSTALL_DIR}/.data" "${INSTALL_DIR}/backups"
  chmod 755 "${RUN_DIR}"
}
run_step "Creating data / log / backup directories" create_dirs

# =============================================================================
# Step 12 - Install PM2 ecosystem + systemd service (rendered templates)
# =============================================================================
configure_runtime() {
  # ecosystem.config.js is static (loads secrets from .env at runtime)
  cp "${SCRIPT_DIR}/ecosystem.config.js" "${INSTALL_DIR}/ecosystem.config.js"
  chown "${APP_USER}:${APP_USER}" "${INSTALL_DIR}/ecosystem.config.js"

  # Render systemd unit
  sed -e "s|__APP_USER__|${APP_USER}|g" \
      -e "s|__INSTALL_DIR__|${INSTALL_DIR}|g" \
      -e "s|__PM2_HOME__|${PM2_HOME_DIR}|g" \
      "${SCRIPT_DIR}/jtg-panel.service" > "${SYSTEMD_UNIT}"
  chmod 644 "${SYSTEMD_UNIT}"

  # Stop any previous pm2 instance to avoid port conflicts
  su -s /bin/bash "${APP_USER}" -c "PM2_HOME=${PM2_HOME_DIR} pm2 kill" >/dev/null 2>&1 || true
  systemctl daemon-reload
  systemctl enable "${APP_NAME}"
}
run_step "Configuring PM2 + systemd" configure_runtime

# =============================================================================
# Step 13 - Install NGINX rate-limit zones
# =============================================================================
run_step "Installing NGINX rate-limit zones" bash "${SCRIPT_DIR}/scripts/setup_limits.sh"

# =============================================================================
# Step 14 - SSL + NGINX (ssl.sh owns certificate + site config)
# =============================================================================
if [[ "${NO_SSL}" -eq 1 ]]; then
  info "Skipping Let's Encrypt (--no-ssl); generating self-signed cert"
  bash "${SCRIPT_DIR}/ssl.sh" --self-signed
else
  bash "${SCRIPT_DIR}/ssl.sh"
fi

# =============================================================================
# Step 16 - Security: firewall + logrotate + fail2ban
# =============================================================================
run_step "Configuring UFW firewall" bash "${SCRIPT_DIR}/scripts/setup_firewall.sh"
run_step "Configuring logrotate"     bash "${SCRIPT_DIR}/scripts/setup_logrotate.sh"
run_step "Configuring Fail2Ban"      bash "${SCRIPT_DIR}/scripts/setup_fail2ban.sh"

# =============================================================================
# Step 17 - Create initial admin user
# =============================================================================
create_admin() {
  if [[ -z "${ADMIN_PASS}" ]]; then
    ADMIN_PASS="$(generate_password 20)"
    info "Generated admin password: ${ADMIN_PASS}"
  fi
  su -s /bin/bash "${APP_USER}" -c \
    "cd ${INSTALL_DIR} && node deploy/scripts/create_admin.cjs --username '${ADMIN_USER}' --password '${ADMIN_PASS}' --role admin"
  # Persist creds for the summary (protected file)
  echo "ADMIN_USER=${ADMIN_USER}" > "${STATE_DIR}/admin.env"
  echo "ADMIN_PASS=${ADMIN_PASS}" >> "${STATE_DIR}/admin.env"
  chmod 600 "${STATE_DIR}/admin.env"
}
run_step "Creating admin account" create_admin

# =============================================================================
# Step 18 - Final ownership fix + start the service
# =============================================================================
start_service() {
  chown -R "${APP_USER}:${APP_USER}" "${INSTALL_DIR}"
  chmod -R o-rwx "${INSTALL_DIR}/.env" 2>/dev/null || true
  systemctl restart "${APP_NAME}"
  # Give the app a moment to bind
  local i
  for i in $(seq 1 30); do
    if curl -fsS "http://127.0.0.1:${APP_PORT}/" >/dev/null 2>&1; then
      return 0
    fi
    sleep 1
  done
  return 1
}
run_step "Starting JTG Panel service" start_service

# =============================================================================
# Step 19 - Health check
# =============================================================================
bash "${SCRIPT_DIR}/healthcheck.sh" --quiet || warn "Health check reported issues (see above)"

# =============================================================================
# Summary
# =============================================================================
banner "DEPLOYMENT COMPLETE"
echo -e "${C_GREEN}${C_BOLD} JTG Panel is live at: https://${DOMAIN}${C_RESET}"
echo
echo "  Application URL : https://${DOMAIN}"
echo "  Local port      : ${APP_PORT}"
echo "  Install dir     : ${INSTALL_DIR}"
echo "  Admin user      : ${ADMIN_USER}"
echo "  Admin password  : ${ADMIN_PASS}"
echo "  Logs            : ${LOG_DIR}"
echo "  Backups         : ${BACKUP_DIR}"
echo
echo -e "  ${C_YELLOW}Save the admin password above - it is also stored at ${STATE_DIR}/admin.env (600)${C_RESET}"
echo
echo "  Useful commands:"
echo "    bash ${INSTALL_DIR}/deploy/update.sh       # pull + rebuild + restart"
echo "    bash ${INSTALL_DIR}/deploy/backup.sh        # full backup"
echo "    bash ${INSTALL_DIR}/deploy/restore.sh       # restore a backup"
echo "    bash ${INSTALL_DIR}/deploy/healthcheck.sh   # system + app health"
echo "    bash ${INSTALL_DIR}/deploy/monitor.sh       # live status dashboard"
echo "    bash ${INSTALL_DIR}/deploy/ssl.sh           # renew / fix TLS"
echo "    bash ${INSTALL_DIR}/deploy/uninstall.sh     # remove everything"
echo
echo -e "  ${C_DIM}Deploy log: ${INSTALL_LOG}${C_RESET}"
