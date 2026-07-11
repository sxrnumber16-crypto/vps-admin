#!/usr/bin/env bash
# =============================================================================
# JTG Panel - common.sh
# Shared configuration and helper functions for the deployment framework.
# All other scripts (install.sh, update.sh, backup.sh, restore.sh, uninstall.sh,
# ssl.sh, healthcheck.sh, monitor.sh) source this file.
# =============================================================================

# --- Strict-ish mode ---------------------------------------------------------
# We intentionally avoid `set -e` so that we can implement retry / recovery
# logic inside the scripts. Each critical step is wrapped in `run_step`.
set -uo pipefail

# --- Locate the deploy directory (where this file lives) ---------------------
# This allows the scripts to be run from anywhere and still find their assets.
export DEPLOY_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
export FRAMEWORK_VERSION="1.0.0"

# --- Core configuration (overridable via environment) ------------------------
APP_NAME="${APP_NAME:-jtg-panel}"
APP_USER="${APP_USER:-jtg}"
INSTALL_DIR="${INSTALL_DIR:-/opt/${APP_NAME}}"
REPO_URL="${REPO_URL:-https://github.com/JishnuTheGamer/Jtg.git}"
BRANCH="${BRANCH:-main}"
DOMAIN="${DOMAIN:-www.primevps.dpdns.org}"
APP_PORT="${APP_PORT:-3000}"
NODE_MAJOR="${NODE_MAJOR:-20}"
CERTBOT_EMAIL="${CERTBOT_EMAIL:-admin@${DOMAIN}}"

BACKUP_DIR="${BACKUP_DIR:-/var/backups/${APP_NAME}}"
LOG_DIR="${LOG_DIR:-/var/log/${APP_NAME}}"
DATA_DIR="${DATA_DIR:-${INSTALL_DIR}/.data}"
RUN_DIR="${RUN_DIR:-/run/${APP_NAME}}"

NGINX_AVAILABLE="/etc/nginx/sites-available/${APP_NAME}.conf"
NGINX_ENABLED="/etc/nginx/sites-enabled/${APP_NAME}.conf"
NGINX_DEFAULT="/etc/nginx/sites-enabled/default"
SYSTEMD_UNIT="/etc/systemd/system/${APP_NAME}.service"
LOGROTATE_CONF="/etc/logrotate.d/${APP_NAME}"
FAIL2BAN_CONF="/etc/fail2ban/jail.d/${APP_NAME}.conf"
PM2_HOME_DIR="/home/${APP_USER}/.pm2"

INSTALL_LOG="${LOG_DIR}/install.log"

# Console colours
if [[ -t 1 ]]; then
  C_RED=$'\033[0;31m'; C_GREEN=$'\033[0;32m'; C_YELLOW=$'\033[0;33m'
  C_BLUE=$'\033[0;34m'; C_CYAN=$'\033[0;36m'; C_BOLD=$'\033[1m'; C_DIM=$'\033[2m'
  C_RESET=$'\033[0m'
else
  C_RED=""; C_GREEN=""; C_YELLOW=""; C_BLUE=""; C_CYAN=""; C_BOLD=""; C_DIM=""; C_RESET=""
fi

# =============================================================================
# Logging helpers
# =============================================================================

# Ensure the log directory exists before we write to it.
ensure_log_dir() {
  mkdir -p "${LOG_DIR}" 2>/dev/null || true
}

ts() { date '+%Y-%m-%d %H:%M:%S'; }

# Log to both stdout and the install log file.
log() {
  local level="$1"; shift
  local msg="$*"
  ensure_log_dir
  local line="$(ts) [${level}] ${msg}"
  case "${level}" in
    INFO)  echo -e "${C_GREEN}${line}${C_RESET}" ;;
    WARN)  echo -e "${C_YELLOW}${line}${C_RESET}" ;;
    ERROR) echo -e "${C_RED}${line}${C_RESET}" ;;
    STEP)  echo -e "${C_BLUE}${C_BOLD}${line}${C_RESET}" ;;
    OK)    echo -e "${C_GREEN}${line}${C_RESET}" ;;
    *)     echo -e "${line}" ;;
  esac
  echo "${line}" >>"${INSTALL_LOG}" 2>/dev/null || true
}

info()  { log INFO  "$*"; }
warn()  { log WARN  "$*"; }
err()   { log ERROR "$*"; }
step()  { log STEP  "==> $*"; }
ok()    { log OK    "==> $*"; }

# Print a fatal error and exit with a non-zero status.
die() {
  err "$*"
  echo -e "${C_RED}${C_BOLD}Deployment aborted. See ${INSTALL_LOG} for details.${C_RESET}"
  exit 1
}

# =============================================================================
# Generic helpers
# =============================================================================

# Verify the script is running as root (required for apt / systemd / docker).
require_root() {
  if [[ "$(id -u)" -ne 0 ]]; then
    die "This script must be run as root. Use: sudo bash $(basename "$0")"
  fi
}

# Run a command, retrying up to N times with a delay between attempts.
# Usage: retry <attempts> <delay_seconds> <command...>
retry() {
  local attempts="$1"; local delay="$2"; shift 2
  local i count="${attempts}"
  for (( i=1; i<=count; i++ )); do
    if "$@"; then
      return 0
    fi
    if (( i < count )); then
      warn "Command failed (attempt ${i}/${count}); retrying in ${delay}s: $*"
      sleep "${delay}"
    fi
  done
  err "Command failed after ${count} attempts: $*"
  return 1
}

# Run a labelled step. If the wrapped command fails, the whole script dies
# (unless the caller handles it). This guarantees we never leave the server
# half-configured.
run_step() {
  local name="$1"; shift
  step "${name}"
  if "$@"; then
    ok "${name} - done"
    return 0
  fi
  die "${name} - FAILED"
}

# Generate a cryptographically secure random string.
# Usage: generate_secret <length>
generate_secret() {
  local len="${1:-48}"
  openssl rand -hex "$(( len / 2 ))" 2>/dev/null \
    || head -c "${len}" /dev/urandom | base64 | tr -dc 'A-Za-z0-9' | head -c "${len}"
}

# Generate a random password (letters + digits).
generate_password() {
  local len="${1:-24}"
  openssl rand -base64 48 2>/dev/null | tr -dc 'A-Za-z0-9' | head -c "${len}"
}

# Check whether a command exists.
cmd_exists() { command -v "$1" >/dev/null 2>&1; }

# Check if a systemd service is active.
service_active() { systemctl is-active --quiet "$1"; }

# Check if a systemd service is enabled.
service_enabled() { systemctl is-enabled --quiet "$1"; }

# Print a horizontal separator banner.
banner() {
  local title="$1"
  echo -e "${C_CYAN}${C_BOLD}"
  echo "============================================================================="
  echo "  ${title}"
  echo "============================================================================="
  echo -e "${C_RESET}"
}

# Export helpers so subshells (e.g. su -c) can reuse them when sourced.
export -f log info warn err step ok die require_root retry run_step \
  generate_secret generate_password cmd_exists service_active service_enabled banner 2>/dev/null || true
