#!/usr/bin/env bash
# =============================================================================
# JTG Panel - uninstall.sh
# Removes the deployed panel and its integration artifacts.
# DESTRUCTIVE. Prompts for confirmation unless --yes is passed.
#
#   sudo bash uninstall.sh
#   sudo bash uninstall.sh --yes          # no prompts (for automation)
#   sudo bash uninstall.sh --keep-data    # do not delete /opt/jtg-panel or backups
# =============================================================================
set -uo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "${SCRIPT_DIR}/common.sh"
require_root

ASSUME=0; KEEP_DATA=0
for a in "$@"; do
  case "$a" in
    --yes) ASSUME=1 ;;
    --keep-data) KEEP_DATA=1 ;;
    -h|--help) grep '^#' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
  esac
done

confirm() {
  local msg="$1"
  if [[ "${ASSUME}" -eq 1 ]]; then return 0; fi
  read -r -p "${msg} [y/N] " ans
  [[ "${ans,,}" == "y" || "${ans,,}" == "yes" ]]
}

banner "JTG Panel - Uninstall"
warn "This will remove the application and its integration with the system."
if ! confirm "Continue with uninstall?"; then
  info "Aborted."; exit 0
fi

# --- Stop & disable systemd service ---
if [[ -f "${SYSTEMD_UNIT}" ]]; then
  systemctl stop  "${APP_NAME}" 2>/dev/null || true
  systemctl disable "${APP_NAME}" 2>/dev/null || true
  rm -f "${SYSTEMD_UNIT}"
  systemctl daemon-reload
  ok "Removed systemd unit"
fi

# --- Remove PM2 process ---
if cmd_exists pm2; then
  su -s /bin/bash "${APP_USER}" -c "PM2_HOME=${PM2_HOME_DIR} pm2 delete ${APP_NAME}" 2>/dev/null || true
  su -s /bin/bash "${APP_USER}" -c "PM2_HOME=${PM2_HOME_DIR} pm2 kill" 2>/dev/null || true
  ok "Removed PM2 process"
fi

# --- Docker containers (explicit confirmation) ---
if cmd_exists docker && service_active docker; then
  if confirm "Remove ALL Docker containers on this host?"; then
    docker ps -aq 2>/dev/null | xargs -r docker rm -f 2>/dev/null || true
    ok "Removed Docker containers"
  else
    info "Keeping Docker containers"
  fi
fi

# --- NGINX site ---
if [[ -f "${NGINX_AVAILABLE}" ]]; then
  rm -f "${NGINX_ENABLED}" "${NGINX_AVAILABLE}"
  systemctl reload nginx 2>/dev/null || true
  ok "Removed NGINX site config"
fi

# --- Logrotate / Fail2Ban / NGINX limits ---
rm -f "${LOGROTATE_CONF}"
rm -f "${FAIL2BAN_CONF}"
rm -f /etc/nginx/conf.d/jtg-limits.conf
systemctl restart fail2ban 2>/dev/null || true
ok "Removed logrotate / fail2ban / nginx-limit configs"

# --- Firewall (optional) ---
if cmd_exists ufw && confirm "Disable UFW firewall?"; then
  ufw --force disable 2>/dev/null || true
  ok "Disabled UFW"
else
  info "Leaving UFW as-is"
fi

# --- Logs ---
if [[ -d "${LOG_DIR}" ]] && confirm "Delete log directory ${LOG_DIR}?"; then
  rm -rf "${LOG_DIR}"
  ok "Removed logs"
fi

# --- Backups ---
if [[ -d "${BACKUP_DIR}" ]] && confirm "Delete backups in ${BACKUP_DIR}?"; then
  rm -rf "${BACKUP_DIR}"
  ok "Removed backups"
fi

# --- Application directory ---
if [[ "${KEEP_DATA}" -eq 0 ]] && [[ -d "${INSTALL_DIR}" ]] && confirm "Delete application directory ${INSTALL_DIR}?"; then
  rm -rf "${INSTALL_DIR}"
  ok "Removed application directory"
else
  info "Keeping application directory"
fi

# --- App user ---
if id -u "${APP_USER}" >/dev/null 2>&1 && confirm "Delete system user '${APP_USER}'?"; then
  userdel -r "${APP_USER}" 2>/dev/null || userdel "${APP_USER}" 2>/dev/null || true
  ok "Removed user '${APP_USER}'"
fi

# --- State ---
rm -rf "/etc/${APP_NAME}"

banner "Uninstall complete"
info "The JTG Panel deployment has been removed."
info "If DNS still points here, point it elsewhere or re-run install.sh."
