#!/usr/bin/env bash
# =============================================================================
# JTG Panel - scripts/setup_firewall.sh
# Configures UFW to allow only SSH (22), HTTP (80) and HTTPS (443).
# Everything else is denied. Idempotent - safe to re-run.
# =============================================================================
set -uo pipefail
source "$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/common.sh"
require_root

step "Configuring UFW firewall"
# Avoid locking ourselves out: allow SSH first.
ufw --force reset >/dev/null 2>&1 || true
ufw default deny incoming
ufw default allow outgoing

ufw allow 22/tcp   comment "SSH"
ufw allow 80/tcp   comment "HTTP"
ufw allow 443/tcp  comment "HTTPS"

# Enable (--force to avoid interactive prompt). If ufw is masked, enable it.
systemctl unmask ufw >/dev/null 2>&1 || true
systemctl enable ufw >/dev/null 2>&1 || true
ufw --force enable

ok "UFW enabled. Open ports: 22, 80, 443"
ufw status verbose || true
