#!/usr/bin/env bash
# =============================================================================
# JTG Panel - scripts/setup_limits.sh
# Installs the NGINX rate-limit zones (http context) used by the site config.
# =============================================================================
set -uo pipefail
source "$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/common.sh"
require_root

step "Installing NGINX rate-limit zones"
mkdir -p /etc/nginx/conf.d
cp "${DEPLOY_DIR}/system/jtg-nginx-limits.conf" /etc/nginx/conf.d/jtg-limits.conf
chmod 644 /etc/nginx/conf.d/jtg-limits.conf

if nginx -t >/dev/null 2>&1; then
  ok "NGINX rate-limit zones installed and config valid"
else
  warn "nginx -t failed after installing limits (will be re-checked later)"
fi
