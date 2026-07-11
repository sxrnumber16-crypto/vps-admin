#!/usr/bin/env bash
# =============================================================================
# JTG Panel - ssl.sh
# Obtains / renews the TLS certificate and owns the NGINX site configuration.
#
# Strategy (robust on first boot):
#   1. Ensure a baseline self-signed certificate exists.
#   2. Render + enable the NGINX site (serves the ACME challenge on :80) and
#      start NGINX.
#   3. Attempt Let's Encrypt (webroot). On success, switch NGINX to the LE cert.
#   4. If LE fails (DNS not ready / rate limited), keep the self-signed cert so
#      HTTPS works immediately and the operator can re-run this later.
#
#   sudo bash ssl.sh            try Let's Encrypt, fall back to self-signed
#   sudo bash ssl.sh --renew    force a renewal attempt only
#   sudo bash ssl.sh --self-signed   force a self-signed certificate
# =============================================================================
set -uo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "${SCRIPT_DIR}/common.sh"
require_root

STATE_DIR="/etc/${APP_NAME}"
mkdir -p "${STATE_DIR}" "/etc/ssl/${APP_NAME}" "/var/www/${DOMAIN}/html"
CERT_DIR_LE="/etc/letsencrypt/live/${DOMAIN}"
SELF_CERT="/etc/ssl/${APP_NAME}/fullchain.pem"
SELF_KEY="/etc/ssl/${APP_NAME}/privkey.pem"
MODE="${1:-}"

ensure_self_signed() {
  if [[ -f "${SELF_CERT}" && -f "${SELF_KEY}" ]]; then return 0; fi
  info "Generating baseline self-signed certificate for ${DOMAIN}"
  openssl req -x509 -nodes -days 825 -newkey rsa:4096 \
    -keyout "${SELF_KEY}" -out "${SELF_CERT}" \
    -subj "/C=US/ST=NA/L=NA/O=JTG Panel/CN=${DOMAIN}" \
    -addext "subjectAltName=DNS:${DOMAIN}" 2>/dev/null
  chmod 600 "${SELF_KEY}"; chmod 644 "${SELF_CERT}"
}

render_nginx() {
  local cert="$1" key="$2"
  sed -e "s|__DOMAIN__|${DOMAIN}|g" \
      -e "s|__APP_PORT__|${APP_PORT}|g" \
      -e "s|__CERT_PATH__|${cert}|g" \
      -e "s|__KEY_PATH__|${key}|g" \
      -e "s|__LOG_DIR__|${LOG_DIR}|g" \
      "${SCRIPT_DIR}/nginx.conf" > "${NGINX_AVAILABLE}"
  chmod 644 "${NGINX_AVAILABLE}"
  rm -f "${NGINX_DEFAULT}"
  ln -sf "${NGINX_AVAILABLE}" "${NGINX_ENABLED}"
  if nginx -t >/dev/null 2>&1; then
    systemctl reload nginx 2>/dev/null || systemctl restart nginx 2>/dev/null || true
    return 0
  fi
  err "nginx -t failed after rendering site"
  return 1
}

case "${MODE}" in
  --self-signed)
    ensure_self_signed
    echo "CERT_PATH=${SELF_CERT}" >  "${STATE_DIR}/ssl.env"
    echo "KEY_PATH=${SELF_KEY}"  >> "${STATE_DIR}/ssl.env"
    chmod 600 "${STATE_DIR}/ssl.env"
    render_nginx "${SELF_CERT}" "${SELF_KEY}"
    warn "Using a SELF-SIGNED certificate. Re-run 'bash ssl.sh' once DNS points here."
    exit 0
    ;;
esac

# --- Normal path: baseline self-signed + enable nginx (so challenge is served) ---
ensure_self_signed
echo "CERT_PATH=${SELF_CERT}" >  "${STATE_DIR}/ssl.env"
echo "KEY_PATH=${SELF_KEY}"  >> "${STATE_DIR}/ssl.env"
chmod 600 "${STATE_DIR}/ssl.env"
render_nginx "${SELF_CERT}" "${SELF_KEY}"

if [[ "${MODE}" == "--renew" ]]; then
  LE=1
else
  # Try Let's Encrypt
  if ! service_active nginx; then systemctl start nginx || true; fi
  info "Requesting Let's Encrypt certificate for ${DOMAIN} (${CERTBOT_EMAIL})"
  if certbot certonly --webroot -w "/var/www/${DOMAIN}/html" -d "${DOMAIN}" \
      --non-interactive --agree-tos -m "${CERTBOT_EMAIL}" \
      --rsa-key-size 4096 --keep-until-expiring --no-eff-email \
      --deploy-hook "systemctl reload nginx" 2>/dev/null \
      && [[ -f "${CERT_DIR_LE}/fullchain.pem" ]]; then
    echo "CERT_PATH=${CERT_DIR_LE}/fullchain.pem" >  "${STATE_DIR}/ssl.env"
    echo "KEY_PATH=${CERT_DIR_LE}/privkey.pem"  >> "${STATE_DIR}/ssl.env"
    chmod 600 "${STATE_DIR}/ssl.env"
    render_nginx "${CERT_DIR_LE}/fullchain.pem" "${CERT_DIR_LE}/privkey.pem"
    ok "Let's Encrypt certificate installed for ${DOMAIN}"
    LE=0
  else
    warn "Let's Encrypt failed - keeping self-signed certificate."
    LE=1
  fi
fi

# Enable the certbot auto-renew timer (present once certbot is installed).
systemctl enable certbot.timer >/dev/null 2>&1 || true
systemctl start  certbot.timer >/dev/null 2>&1 || true

source "${STATE_DIR}/ssl.env"
echo -e "${C_DIM}Active certificate: ${CERT_PATH}${C_RESET}"
exit "${LE:-0}"
