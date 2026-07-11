#!/usr/bin/env bash
# =============================================================================
# JTG Panel - restore.sh
# Restores a backup created by backup.sh.
#   sudo bash restore.sh            # restore the most recent backup
#   sudo bash restore.sh --list     # list available backups
#   sudo bash restore.sh <file>     # restore a specific archive
#
# Steps: stop service -> extract -> restore code/data/config -> fix ownership
#        -> restart -> health check -> verify integrity.
# =============================================================================
set -uo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "${SCRIPT_DIR}/common.sh"
require_root

STATE_DIR="/etc/${APP_NAME}"
SELECTED="${1:-}"

if [[ "${SELECTED}" == "--list" || -z "${SELECTED}" ]]; then
  echo "Available backups in ${BACKUP_DIR}:"
  ls -1ht "${BACKUP_DIR}"/jtg-panel-*.tar.gz 2>/dev/null | nl || echo "  (none)"
  if [[ "${SELECTED}" == "--list" ]]; then exit 0; fi
  SELECTED="$(ls -1t "${BACKUP_DIR}"/jtg-panel-*.tar.gz 2>/dev/null | head -n1)"
  if [[ -z "${SELECTED}" ]]; then die "No backups found in ${BACKUP_DIR}"; fi
  info "Auto-selected latest backup: ${SELECTED}"
fi
[[ -f "${SELECTED}" ]] || die "Backup archive not found: ${SELECTED}"

banner "JTG Panel - Restoring"
info "Restoring from: ${SELECTED}"

TMP="$(mktemp -d)"
trap 'rm -rf "${TMP}"' EXIT

# --- Stop service ---
if systemctl is-enabled --quiet "${APP_NAME}" 2>/dev/null; then
  systemctl stop "${APP_NAME}" || true
fi

# --- Extract ---
tar -xzf "${SELECTED}" -C "${TMP}" || die "Failed to extract backup archive"

# --- Restore application code (merge, keep node_modules) ---
if [[ -d "${TMP}/app" ]]; then
  mkdir -p "${INSTALL_DIR}"
  tar -C "${TMP}/app" -cf - . | tar -C "${INSTALL_DIR}" -xf - || die "Failed restoring app code"
fi

# --- Restore data ---
[[ -d "${TMP}/data/.data" ]]   && rm -rf "${INSTALL_DIR}/.data"   && cp -a "${TMP}/data/.data"   "${INSTALL_DIR}/.data"
[[ -d "${TMP}/data/backups" ]] && rm -rf "${INSTALL_DIR}/backups" && cp -a "${TMP}/data/backups" "${INSTALL_DIR}/backups"

# --- Restore configuration ---
[[ -f "${TMP}/config/env" ]]               && cp -a "${TMP}/config/env" "${INSTALL_DIR}/.env" && chmod 600 "${INSTALL_DIR}/.env"
[[ -f "${TMP}/config/ecosystem.config.js" ]] && cp -a "${TMP}/config/ecosystem.config.js" "${INSTALL_DIR}/ecosystem.config.js"
[[ -f "${TMP}/config/nginx-site.conf" ]]   && cp -a "${TMP}/config/nginx-site.conf" "${NGINX_AVAILABLE}" && ln -sf "${NGINX_AVAILABLE}" "${NGINX_ENABLED}"
[[ -f "${TMP}/config/jtg-panel.service" ]] && cp -a "${TMP}/config/jtg-panel.service" "${SYSTEMD_UNIT}" && systemctl daemon-reload
[[ -f "${TMP}/config/ssl.env" ]]           && cp -a "${TMP}/config/ssl.env" "${STATE_DIR}/ssl.env"

# --- Fix ownership ---
chown -R "${APP_USER}:${APP_USER}" "${INSTALL_DIR}"
chmod 600 "${INSTALL_DIR}/.env" 2>/dev/null || true

# --- Restart ---
systemctl restart "${APP_NAME}" || die "Failed to restart service after restore"
sleep 5

# --- Health check + integrity ---
if bash "${SCRIPT_DIR}/healthcheck.sh" --quiet; then
  ok "Restore complete and service healthy."
else
  warn "Restore completed but health check reported issues."
fi

# --- Integrity verification ---
if [[ -f "${INSTALL_DIR}/.data/users.json" && -f "${INSTALL_DIR}/.data/servers.json" ]]; then
  ok "Data integrity verified (users.json + servers.json present)"
else
  warn "Data integrity check: users.json/servers.json missing!"
fi
