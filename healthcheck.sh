#!/usr/bin/env bash
# =============================================================================
# JTG Panel - healthcheck.sh
# Verifies the health of the whole stack and (by default) restarts any failed
# managed service automatically.
#
#   sudo bash healthcheck.sh          full check + auto-restart
#   sudo bash healthcheck.sh --quiet  minimal output (exit code only)
#   sudo bash healthcheck.sh --no-fix don't restart anything
# Exit code: 0 = healthy, 1 = one or more critical checks failed.
# =============================================================================
set -uo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "${SCRIPT_DIR}/common.sh"

QUIET=0; FIX=1
for a in "$@"; do
  case "$a" in
    --quiet) QUIET=1 ;;
    --no-fix) FIX=0 ;;
  esac
done

STATE_DIR="/etc/${APP_NAME}"
[[ -f "${STATE_DIR}/ssl.env" ]] && source "${STATE_DIR}/ssl.env"

FAIL=0
out() { [[ "${QUIET}" -eq 0 ]] && echo -e "$*"; }

# Restart a systemd service if it is not active.
ensure_service() {
  local svc="$1"
  if service_active "${svc}"; then
    out "  [${C_GREEN}OK${C_RESET}] ${svc} active"
    return 0
  fi
  out "  [${C_RED}DOWN${C_RESET}] ${svc} is not running"
  if [[ "${FIX}" -eq 1 ]]; then
    out "        -> restarting ${svc}"
    systemctl restart "${svc}" 2>/dev/null || true
    sleep 3
    if service_active "${svc}"; then
      out "  [${C_GREEN}OK${C_RESET}] ${svc} recovered"
      return 0
    fi
  fi
  FAIL=1
  return 1
}

# --- NGINX ---
if cmd_exists nginx; then ensure_service nginx || true; else out "  [${C_YELLOW}WARN${C_RESET}] nginx not installed"; fi

# --- Docker ---
if cmd_exists docker; then ensure_service docker || true; else out "  [${C_YELLOW}WARN${C_RESET}] docker not installed"; fi

# --- Application (HTTP) ---
APP_OK=0
if curl -fsS --max-time 5 "http://127.0.0.1:${APP_PORT}/" >/dev/null 2>&1; then
  out "  [${C_GREEN}OK${C_RESET}] application HTTP reachable on :${APP_PORT}"
else
  out "  [${C_RED}DOWN${C_RESET}] application not reachable on :${APP_PORT}"
  if [[ "${FIX}" -eq 1 ]]; then
    out "        -> restarting ${APP_NAME}"
    systemctl restart "${APP_NAME}" 2>/dev/null || true
    sleep 5
    if curl -fsS --max-time 5 "http://127.0.0.1:${APP_PORT}/" >/dev/null 2>&1; then
      out "  [${C_GREEN}OK${C_RESET}] application recovered"
      APP_OK=1
    else
      FAIL=1
    fi
  else
    FAIL=1
  fi
fi

# --- PM2 process ---
PM2_ONLINE=0
pm2_jlist() { su -s /bin/bash "${APP_USER}" -c "PM2_HOME=${PM2_HOME_DIR} pm2 jlist" 2>/dev/null; }
pm2_healthy() {
  local jl; jl="$(pm2_jlist)"
  echo "${jl}" | grep -q '"name"[ ]*:[ ]*"jtg-panel"' \
    && echo "${jl}" | grep -q '"status"[ ]*:[ ]*"online"'
}
if cmd_exists pm2; then
  if pm2_healthy; then
    out "  [${C_GREEN}OK${C_RESET}] PM2 process 'jtg-panel' online"
    PM2_ONLINE=1
  else
    out "  [${C_RED}DOWN${C_RESET}] PM2 process 'jtg-panel' not online"
    if [[ "${FIX}" -eq 1 ]]; then
      systemctl restart "${APP_NAME}" 2>/dev/null || true
      sleep 5
      if pm2_healthy; then
        out "  [${C_GREEN}OK${C_RESET}] PM2 recovered"
        PM2_ONLINE=1
      else
        FAIL=1
      fi
    else
      FAIL=1
    fi
  fi
else
  out "  [${C_YELLOW}WARN${C_RESET}] pm2 not installed"
fi

# --- Disk ---
DISK_USED="$(df -P "${INSTALL_DIR}" 2>/dev/null | awk 'NR==2 {gsub("%","",$5); print $5}')"
if [[ -n "${DISK_USED}" ]]; then
  if (( DISK_USED > 90 )); then
    out "  [${C_RED}WARN${C_RESET}] disk usage ${DISK_USED}% (critical)"
    (( DISK_USED > 97 )) && FAIL=1
  else
    out "  [${C_GREEN}OK${C_RESET}] disk usage ${DISK_USED}%"
  fi
fi

# --- Memory ---
MEM_AVAIL="$(free -m | awk '/^Mem:/ {print $7}')"
out "  [${C_BLUE}INFO${C_RESET}] available RAM: ${MEM_AVAIL} MB"

# --- CPU load ---
LOAD="$(awk '{print $1, $2, $3}' /proc/loadavg)"
out "  [${C_BLUE}INFO${C_RESET}] load average: ${LOAD}"

# --- Network ---
if curl -fsS --max-time 5 https://1.1.1.1 >/dev/null 2>&1; then
  out "  [${C_GREEN}OK${C_RESET}] outbound network reachable"
else
  out "  [${C_YELLOW}WARN${C_RESET}] outbound network unreachable"
fi

if [[ "${QUIET}" -eq 0 ]]; then
  if [[ "${FAIL}" -eq 0 ]]; then
    echo -e "${C_GREEN}${C_BOLD}Health check: HEALTHY${C_RESET}"
  else
    echo -e "${C_RED}${C_BOLD}Health check: DEGRADED${C_RESET}"
  fi
fi
exit "${FAIL}"
