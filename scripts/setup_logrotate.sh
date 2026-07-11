#!/usr/bin/env bash
# =============================================================================
# JTG Panel - scripts/setup_logrotate.sh
# Installs the logrotate rules for JTG Panel application + PM2 + Nginx logs.
# =============================================================================
set -uo pipefail
source "$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/common.sh"
require_root

step "Configuring logrotate"
cp "${DEPLOY_DIR}/system/jtg-panel.logrotate" "${LOGROTATE_CONF}"
chmod 644 "${LOGROTATE_CONF}"
# Make sure the app user can write rotated logs
mkdir -p "${LOG_DIR}"
chown -R "${APP_USER}:adm" "${LOG_DIR}" 2>/dev/null || true

# Validate config
if logrotate -d "${LOGROTATE_CONF}" >/dev/null 2>&1; then
  ok "logrotate configuration valid"
else
  warn "logrotate config produced warnings (non-fatal)"
fi
