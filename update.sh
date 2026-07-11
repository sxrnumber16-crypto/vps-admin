#!/usr/bin/env bash
# =============================================================================
# JTG Panel - update.sh
# Pulls the latest code, installs dependencies, rebuilds and restarts.
# If the updated application fails its health check, it automatically rolls
# back to the previously deployed commit and rebuilds.
#
#   sudo bash update.sh
# =============================================================================
set -uo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "${SCRIPT_DIR}/common.sh"
require_root

banner "JTG Panel - Updating"
cd "${INSTALL_DIR}" || die "Install dir ${INSTALL_DIR} not found. Run install.sh first."

PREV_COMMIT="$(git rev-parse HEAD 2>/dev/null || echo unknown)"
info "Currently deployed commit: ${PREV_COMMIT}"

# --- Pull ---
pull_code() {
  git fetch --all --quiet
  git checkout "${BRANCH}" --quiet
  git reset --hard "origin/${BRANCH}" --quiet
}
run_step "Pulling latest ${BRANCH}" retry 3 5 pull_code

# --- Install + build as the app user (keeps ownership clean) ---
build_now() {
  su -s /bin/bash "${APP_USER}" -c "cd ${INSTALL_DIR} && npm install --no-audit --no-fund && npm run build"
}
run_step "Installing deps + building" retry 3 15 build_now

chown -R "${APP_USER}:${APP_USER}" "${INSTALL_DIR}"

# --- Restart ---
run_step "Restarting service" systemctl restart "${APP_NAME}"

# --- Verify ---
sleep 5
if bash "${SCRIPT_DIR}/healthcheck.sh" --quiet; then
  ok "Update successful (commit $(git rev-parse --short HEAD 2>/dev/null))"
  exit 0
fi

# --- Rollback ---
warn "Health check failed after update - rolling back to ${PREV_COMMIT}"
if [[ "${PREV_COMMIT}" != "unknown" ]]; then
  git reset --hard "${PREV_COMMIT}" --quiet
  run_step "Rebuilding rolled-back version" retry 3 15 build_now
  chown -R "${APP_USER}:${APP_USER}" "${INSTALL_DIR}"
  run_step "Restarting service (rollback)" systemctl restart "${APP_NAME}"
  sleep 5
  if bash "${SCRIPT_DIR}/healthcheck.sh" --quiet; then
    ok "Rollback complete - service restored to ${PREV_COMMIT}"
    exit 0
  fi
fi

err "Rollback failed. Manual intervention required."
exit 1
