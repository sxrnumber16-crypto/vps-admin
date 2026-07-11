#!/usr/bin/env bash
# =============================================================================
# JTG Panel - monitor.sh
# Live status dashboard for the deployed panel.
#   sudo bash monitor.sh          one-shot report
#   sudo bash monitor.sh --watch  refresh every 5s (Ctrl-C to quit)
# =============================================================================
set -uo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "${SCRIPT_DIR}/common.sh"

WATCH=0
[[ "${1:-}" == "--watch" ]] && WATCH=1

STATE_DIR="/etc/${APP_NAME}"
[[ -f "${STATE_DIR}/ssl.env" ]] && source "${STATE_DIR}/ssl.env"

report() {
  clear 2>/dev/null || echo
  echo -e "${C_CYAN}${C_BOLD}================ JTG PANEL - STATUS ================${C_RESET}"
  echo "  Time        : $(date '+%Y-%m-%d %H:%M:%S')"
  echo "  Uptime      : $(uptime -p 2>/dev/null || uptime)"
  echo "  Host        : $(hostname)  ($(uname -srm))"
  echo
  echo -e "${C_BOLD}--- Services ---${C_RESET}"
  for s in docker nginx "${APP_NAME}"; do
    if service_active "$s"; then echo -e "  $s : ${C_GREEN}active${C_RESET}"; else echo -e "  $s : ${C_RED}DOWN${C_RESET}"; fi
  done
  echo
  echo -e "${C_BOLD}--- Application ---${C_RESET}"
  if curl -fsS --max-time 5 "http://127.0.0.1:${APP_PORT}/" >/dev/null 2>&1; then
    echo -e "  HTTP :${APP_PORT} : ${C_GREEN}reachable${C_RESET}  ->  https://${DOMAIN}"
  else
    echo -e "  HTTP :${APP_PORT} : ${C_RED}NOT reachable${C_RESET}"
  fi
  echo
  echo -e "${C_BOLD}--- PM2 ---${C_RESET}"
  if cmd_exists pm2; then
    su -s /bin/bash "${APP_USER}" -c "PM2_HOME=${PM2_HOME_DIR} pm2 list" 2>/dev/null | sed 's/^/  /' || echo "  (pm2 unavailable)"
  else
    echo "  pm2 not installed"
  fi
  echo
  echo -e "${C_BOLD}--- Docker containers ---${C_RESET}"
  if cmd_exists docker && service_active docker; then
    local n; n=$(docker ps -q 2>/dev/null | wc -l)
    echo "  Running containers: ${n}"
    docker ps --format '  {{.Names}}\t{{.Status}}\t{{.Image}}' 2>/dev/null | head -20
  else
    echo "  docker not running"
  fi
  echo
  echo -e "${C_BOLD}--- Resources ---${C_RESET}"
  echo "  Load avg : $(awk '{print $1, $2, $3}' /proc/loadavg)"
  echo "  Memory   : $(free -h | awk '/^Mem:/ {print "used "$3" / total "$2}')"
  echo "  Disk     : $(df -h "${INSTALL_DIR}" 2>/dev/null | awk 'NR==2 {print $3" / "$2" ("$5" used)"}')"
  echo
  echo -e "${C_DIM}Press Ctrl-C to exit.${C_RESET}"
}

if [[ "${WATCH}" -eq 1 ]]; then
  while true; do report; sleep 5; done
else
  report
fi
