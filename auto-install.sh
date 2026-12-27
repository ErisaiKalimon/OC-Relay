#!/usr/bin/env bash
# ============================================================
#  OC-Relay - AUTO installer (one command)
#  Equivalent to: sudo bash install.sh --auto
#  Usage:
#    sudo bash auto-install.sh
#  It asks the WARP question [Y/N] once (default N), then runs
#  all installation phases automatically without stopping.
# ============================================================
set -euo pipefail
REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
exec bash "$REPO_DIR/install.sh" --auto "$@"
