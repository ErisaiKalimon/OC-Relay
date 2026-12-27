#!/usr/bin/env bash
# ============================================================
#  OC-Relay - MANUAL / guided installer (step-by-step)
#  Equivalent to: sudo bash install.sh --manual
#  Usage:
#    sudo bash install-manual.sh
#  Asks the WARP question [Y/N] once (default N), then pauses
#  and waits ENTER before each installation phase.
# ============================================================
set -euo pipefail
REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
exec bash "$REPO_DIR/install.sh" --manual "$@"
