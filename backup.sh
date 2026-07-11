#!/usr/bin/env bash
# =============================================================================
# JTG Panel - backup.sh
# Creates a timestamped, compressed backup of:
#   * Application code (excluding node_modules / .git)
#   * Application data (.data, backups/)
#   * Configuration (.env, ecosystem, nginx site, systemd unit, ssl state)
#   * Docker metadata (container + image inventory the panel manages)
# Old backups are pruned automatically (keep last BACKUP_KEEP).
#
#   sudo bash backup.sh
# =============================================================================
set -uo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "${SCRIPT_DIR}/common.sh"
require_root

BACKUP_KEEP="${BACKUP_KEEP:-7}"
TIMESTAMP="$(date +%Y%m%d-%H%M%S)"
ARCHIVE="${BACKUP_DIR}/jtg-panel-${TIMESTAMP}.tar.gz"
STATE_DIR="/etc/${APP_NAME}"

mkdir -p "${BACKUP_DIR}" "${LOG_DIR}"
info "Starting backup -> ${ARCHIVE}"

TMP="$(mktemp -d)"
trap 'rm -rf "${TMP}"' EXIT

mkdir -p "${TMP}/app" "${TMP}/data" "${TMP}/config" "${TMP}/docker"

# --- Application code (sans node_modules / .git) ---
if [[ -d "${INSTALL_DIR}" ]]; then
  tar -C "${INSTALL_DIR}" \
    --exclude="./node_modules" --exclude="./.git" --exclude="./deploy" \
    -cf - . 2>/dev/null | tar -C "${TMP}/app" -xf - 2>/dev/null || true
fi

# --- Application data ---
if [[ -d "${INSTALL_DIR}/.data" ]]; then
  cp -a "${INSTALL_DIR}/.data" "${TMP}/data/.data" 2>/dev/null || true
fi
if [[ -d "${INSTALL_DIR}/backups" ]]; then
  cp -a "${INSTALL_DIR}/backups" "${TMP}/data/backups" 2>/dev/null || true
fi

# --- Configuration ---
[[ -f "${INSTALL_DIR}/.env" ]]            && cp -a "${INSTALL_DIR}/.env" "${TMP}/config/env" 2>/dev/null
[[ -f "${INSTALL_DIR}/ecosystem.config.js" ]] && cp -a "${INSTALL_DIR}/ecosystem.config.js" "${TMP}/config/ecosystem.config.js" 2>/dev/null
[[ -f "${NGINX_AVAILABLE}" ]]             && cp -a "${NGINX_AVAILABLE}" "${TMP}/config/nginx-site.conf" 2>/dev/null
[[ -f "${SYSTEMD_UNIT}" ]]                && cp -a "${SYSTEMD_UNIT}" "${TMP}/config/jtg-panel.service" 2>/dev/null
[[ -f "${STATE_DIR}/ssl.env" ]]           && cp -a "${STATE_DIR}/ssl.env" "${TMP}/config/ssl.env" 2>/dev/null

# --- Docker metadata ---
if cmd_exists docker && service_active docker; then
  docker ps -a --format '{{.Names}}\t{{.Image}}\t{{.Status}}\t{{.Ports}}' > "${TMP}/docker/containers.txt" 2>/dev/null || true
  docker images --format '{{.Repository}}\t{{.Tag}}\t{{.ID}}\t{{.Size}}'   > "${TMP}/docker/images.txt"   2>/dev/null || true
  docker inspect $(docker ps -aq) > "${TMP}/docker/inspect.json" 2>/dev/null || true
fi

# --- Metadata ---
cat > "${TMP}/meta.json" <<EOF
{
  "app": "${APP_NAME}",
  "domain": "${DOMAIN}",
  "timestamp": "${TIMESTAMP}",
  "commit": "$(git -C "${INSTALL_DIR}" rev-parse HEAD 2>/dev/null || "unknown")",
  "created_by": "backup.sh v${FRAMEWORK_VERSION}"
}
EOF

# --- Package ---
tar -czf "${ARCHIVE}" -C "${TMP}" . || die "Failed to create backup archive"
chmod 600 "${ARCHIVE}"
ok "Backup created: ${ARCHIVE} ($(du -h "${ARCHIVE}" | cut -f1))"

# --- Prune old backups ---
prune_backups() {
  local count
  count="$(ls -1t "${BACKUP_DIR}"/jtg-panel-*.tar.gz 2>/dev/null | wc -l)"
  if (( count > BACKUP_KEEP )); then
    ls -1t "${BACKUP_DIR}"/jtg-panel-*.tar.gz | tail -n "+$(( BACKUP_KEEP + 1 ))" | while read -r old; do
      rm -f "${old}"
      info "Pruned old backup: ${old}"
    done
  fi
}
prune_backups

echo -e "${C_DIM}Keeping the ${BACKUP_KEEP} most recent backups in ${BACKUP_DIR}${C_RESET}"
