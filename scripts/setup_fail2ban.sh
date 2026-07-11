#!/usr/bin/env bash
# =============================================================================
# JTG Panel - scripts/setup_fail2ban.sh
# Installs the Fail2Ban jail that protects the panel login API and SSH.
# =============================================================================
set -uo pipefail
source "$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/common.sh"
require_root

step "Configuring Fail2Ban"
mkdir -p /etc/fail2ban/jail.d
cp "${DEPLOY_DIR}/system/jtg-panel.fail2ban" "${FAIL2BAN_CONF}"
chmod 644 "${FAIL2BAN_CONF}"

systemctl enable fail2ban >/dev/null 2>&1 || true
systemctl restart fail2ban

sleep 2
if service_active fail2ban; then
  ok "Fail2Ban active"
else
  warn "Fail2Ban did not start - check 'systemctl status fail2ban'"
fi
fail2ban-client status 2>/dev/null || true
