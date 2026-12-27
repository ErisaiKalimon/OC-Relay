#!/usr/bin/env bash
# ============================================================
#  OC-Relay installer for Ubuntu 22.04/24.04
#  Modes:
#    --auto    one command (default): asks WARP Y/N once, then runs all phases
#    --manual  guided step-by-step, waits ENTER before each phase
#  Installs: Node, Bun, 9router, OpenCode CLI (session minter),
#  oc-relay service, patches 9router, seeds API key + oc/* models.
#  Options: --with-warp (skip Y/N prompt, answer Y), --help.
#  Safe to re-run (idempotent).
# ============================================================
set -euo pipefail

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
RELAY_DIR="/opt/oc-relay"
CLI_HOME="/opt/octest"
CHUNK_DIR="/usr/lib/node_modules/9router/app/.next-cli-build/server/chunks"
ROUTER_PKG="9router@0.6.5"
MODE="auto"
WITH_WARP=0
WARP_EXPLICIT=0

usage() {
  cat <<'EOF'
Usage: sudo bash install.sh [--auto | --manual] [--with-warp]

Modes:
  --auto      One-command install / update (default). Asks the WARP Y/N
              question once, then runs all phases without stopping.
  --manual    Guided mode: asks the WARP Y/N question, then waits ENTER
              before each phase.

Options:
  --with-warp Skip the Y/N question and install Cloudflare WARP (usque).
  -h, --help  Show this help.

Entry points:
  sudo bash auto-install.sh    # one command = install.sh --auto
  sudo bash install-manual.sh  # = install.sh --manual
EOF
}

for a in "$@"; do
  case "$a" in
    --auto) MODE="auto" ;;
    --manual) MODE="manual" ;;
    --with-warp) WITH_WARP=1; WARP_EXPLICIT=1 ;;
    -h|--help) usage; exit 0 ;;
    *) echo "Unknown option: $a" >&2; usage >&2; exit 2 ;;
  esac
done

log()  { echo -e "\e[1;32m[+]\e[0m $*"; }
warn() { echo -e "\e[1;33m[!]\e[0m $*"; }
die()  { echo -e "\e[1;31m[x]\e[0m $*" >&2; exit 1; }

# In manual mode, pause before each phase so the operator can read/cancel.
phase() {
  [ "$MODE" = "manual" ] || return 0
  echo
  echo -e "\e[1;36m============================================================\e[0m"
  echo -e "\e[1;36m  [MANUAL] $*\e[0m"
  echo -e "\e[1;36m============================================================\e[0m"
  if ! read -r -p "Tekan ENTER untuk menjalankan tahap ini (Ctrl+C untuk batal)... " _; then
    echo
    die "Input tidak tersedia. Pakai 'sudo bash auto-install.sh' untuk mode non-interaktif."
  fi
}

[ "$(id -u)" -eq 0 ] || die "Run as root: sudo bash auto-install.sh (atau install-manual.sh / install.sh)"
[ -f "$REPO_DIR/relay/server.js" ] || die "relay/server.js not found next to install.sh (git clone / extract repo first)"

if [ "$MODE" = "manual" ]; then
  echo
  echo "  OC-Relay - MODE MANUAL (dipandu langkah demi langkah)"
  echo "  Setiap tahap akan menunggu ENTER sebelum dijalankan."
  echo "  Tekan Ctrl+C kapan saja untuk membatalkan."
  echo
else
  log "Mode: AUTO installer (satu perintah, tanpa konfirmasi tiap tahap)"
fi

# WARP is optional: ask Y/N once in both modes (default N).
if [ "$WARP_EXPLICIT" = "0" ]; then
  echo
  echo "  Apakah perlu memasang fallback Cloudflare WARP (usque)?"
  while true; do
    if ! read -r -p "  Pilihan [Y/N] (default N): " _warp_ans; then
      _warp_ans=""
    fi
    case "$_warp_ans" in
      y|Y|ya|Ya|YA|yes|YES|Yes) WITH_WARP=1; break ;;
      ""|n|N|no|NO|No|tidak|TIDAK) WITH_WARP=0; break ;;
      *) echo "  Jawab Y (ya) atau N (tidak)." ;;
    esac
  done
fi
if [ "$WITH_WARP" = "1" ]; then
  log "Fallback WARP: Y (akan dipasang)"
else
  log "Fallback WARP: N (dilewati)"
fi

# ---------- 1. base packages ----------
phase "1/13 - Install paket dasar (curl, unzip, git, python3, xz-utils, jq)"
log "Installing base packages"
export DEBIAN_FRONTEND=noninteractive
apt-get update -y -qq
apt-get install -y -qq curl unzip ca-certificates git python3 xz-utils jq >/dev/null

# ---------- 2. Node.js >= 20.18 ----------
phase "2/13 - Cek / install Node.js >= 20.18"
need_node=0
if command -v node >/dev/null 2>&1; then
  major=$(node -v | sed 's/^v//' | cut -d. -f1)
  minor=$(node -v | sed 's/^v//' | cut -d. -f2)
  if [ "$major" -lt 20 ] || { [ "$major" -eq 20 ] && [ "$minor" -lt 18 ]; }; then need_node=1; fi
else
  need_node=1
fi
if [ "$need_node" -eq 1 ]; then
  log "Installing Node.js 20"
  curl -fsSL https://deb.nodesource.com/setup_20.x | bash - >/dev/null
  apt-get install -y -qq nodejs >/dev/null
fi
log "Node $(node -v), npm $(npm -v)"

# ---------- 3. Bun ----------
phase "3/13 - Cek / install Bun"
if ! command -v bun >/dev/null 2>&1; then
  log "Installing Bun"
  curl -fsSL https://bun.sh/install | bash >/dev/null
  if [ -x "$HOME/.bun/bin/bun" ]; then
    install -m 755 "$HOME/.bun/bin/bun" /usr/local/bin/bun
  fi
fi
[ -x /usr/local/bin/bun ] || die "Bun install failed"
log "Bun $(/usr/local/bin/bun --version)"

# ---------- 4. ocrelay system user ----------
phase "4/13 - Buat system user 'ocrelay' (jika belum ada)"
id -u ocrelay >/dev/null 2>&1 || useradd --system --home-dir "$RELAY_DIR" --shell /usr/sbin/nologin ocrelay

# ---------- 5. 9router ----------
phase "5/13 - Install 9Router ($ROUTER_PKG) jika belum ada"
if ! [ -f /usr/lib/node_modules/9router/cli.js ]; then
  log "Installing $ROUTER_PKG"
  npm install -g "$ROUTER_PKG" >/dev/null
else
  log "9router already installed ($(node -p "require('/usr/lib/node_modules/9router/package.json').version" 2>/dev/null || echo unknown))"
fi

# ---------- 6. OpenCode CLI in /opt/octest (session minter) ----------
phase "6/13 - Install OpenCode CLI ke $CLI_HOME (untuk auto-mint sesi)"
mkdir -p "$CLI_HOME/.config" "$CLI_HOME/.local/share" "$CLI_HOME/.cache"
if [ ! -x "$CLI_HOME/.opencode/bin/opencode" ]; then
  log "Installing OpenCode CLI into $CLI_HOME"
  curl -fsSL https://opencode.ai/install -o /tmp/oc-install.sh
  chmod +x /tmp/oc-install.sh
  chown -R ocrelay:ocrelay "$CLI_HOME"
  su -s /bin/bash ocrelay -c "HOME=$CLI_HOME bash /tmp/oc-install.sh --no-modify-path" >/dev/null || warn "OpenCode CLI install returned non-zero"
fi
if [ -x "$CLI_HOME/.opencode/bin/opencode" ]; then
  log "OpenCode CLI: $("$CLI_HOME/.opencode/bin/opencode" --version 2>/dev/null | head -1 || echo installed)"
else
  warn "OpenCode CLI missing - session auto-mint will not work"
fi
chown -R ocrelay:ocrelay "$CLI_HOME"

# ---------- 7. relay files ----------
phase "7/13 - Copy relay (server.js, official.json) ke $RELAY_DIR"
log "Installing relay into $RELAY_DIR"
mkdir -p "$RELAY_DIR"
cp "$REPO_DIR/relay/server.js" "$RELAY_DIR/server.js"
cp "$REPO_DIR/relay/official.json" "$RELAY_DIR/official.json"
[ -f "$RELAY_DIR/sessions.json" ] || echo '{"sessions":[]}' > "$RELAY_DIR/sessions.json"
[ -f "$RELAY_DIR/relay.log" ] || touch "$RELAY_DIR/relay.log"
chown -R ocrelay:ocrelay "$RELAY_DIR"
chmod 755 "$RELAY_DIR"
chmod 644 "$RELAY_DIR/server.js" "$RELAY_DIR/official.json" "$RELAY_DIR/sessions.json" "$RELAY_DIR/relay.log"

# ---------- 8. patch 9router -> relay ----------
phase "8/13 - Patch chunk 9Router: opencode.ai -> http://127.0.0.1:20201"
log "Patching 9router opencode provider baseUrl -> http://127.0.0.1:20201"
python3 - "$CHUNK_DIR" <<'PY'
import glob, os, sys
d = sys.argv[1]
old = b'baseUrl:"https://opencode.ai"'
new = b'baseUrl:"http://127.0.0.1:20201"'
if not os.path.isdir(d):
    sys.exit("ERROR: 9router chunk dir not found: " + d)
patched = already = 0
for f in glob.glob(os.path.join(d, "*.js")):
    data = open(f, "rb").read()
    if old in data:
        open(f, "wb").write(data.replace(old, new))
        patched += 1
        print("  patched", os.path.basename(f))
    elif new in data:
        already += 1
if patched == 0 and already == 0:
    sys.exit("ERROR: opencode baseUrl pattern not found (unsupported 9router version)")
print(f"  done: newly_patched={patched} already_patched={already}")
PY

# ---------- 9. systemd units ----------
phase "9/13 - Pasang systemd unit (oc-relay, 9router, opsional warp-usque)"
log "Installing systemd services"
cp "$REPO_DIR/systemd/oc-relay.service" /etc/systemd/system/oc-relay.service
cp "$REPO_DIR/systemd/9router.service" /etc/systemd/system/9router.service
if [ "$WITH_WARP" = "1" ] && [ -f "$REPO_DIR/systemd/warp-usque.service" ]; then
  cp "$REPO_DIR/systemd/warp-usque.service" /etc/systemd/system/warp-usque.service
fi

# ---------- 10. optional Cloudflare WARP fallback ----------
if [ "$WITH_WARP" = "1" ]; then
  phase "10/13 - Install fallback Cloudflare WARP (usque) - opsional"
  log "Installing Cloudflare WARP (usque) fallback"
  mkdir -p /opt/warp
  if [ ! -x /opt/warp/usque ]; then
    curl -fsSL -L "https://github.com/Diniboy1123/usque/releases/latest/download/usque-linux-amd64.zip" -o /tmp/usque.zip
    unzip -o -q /tmp/usque.zip -d /opt/warp
    chmod +x /opt/warp/usque
  fi
  if [ ! -f /opt/warp/config.json ]; then
    (cd /opt/warp && ./usque register --accept-tos -c /opt/warp/config.json) || warn "WARP registration failed (optional, continuing)"
  fi
else
  if [ "$MODE" = "manual" ]; then log "10/13 - Fallback WARP tidak dipilih (dilewati)"; fi
fi

# ---------- 11. firewall ----------
phase "11/13 - Buka port 20128/tcp di ufw (jika ufw aktif)"
if command -v ufw >/dev/null 2>&1 && ufw status 2>/dev/null | grep -q "Status: active"; then
  ufw allow 20128/tcp >/dev/null 2>&1 || true
  log "ufw: port 20128/tcp allowed"
fi

# ---------- 12. start services ----------
phase "12/13 - Enable & restart service oc-relay dan 9router"
log "Starting services"
systemctl daemon-reload
systemctl enable oc-relay.service >/dev/null 2>&1 || true
systemctl restart oc-relay.service
systemctl enable 9router.service >/dev/null 2>&1 || true
systemctl restart 9router.service
if [ "$WITH_WARP" = "1" ] && [ -f /etc/systemd/system/warp-usque.service ]; then
  systemctl enable warp-usque.service >/dev/null 2>&1 || true
  systemctl restart warp-usque.service || true
fi

# wait for 9router HTTP
for i in $(seq 1 60); do
  if curl -s -m 2 -o /dev/null http://127.0.0.1:20128/ 2>/dev/null; then break; fi
  sleep 1
done

# ---------- 13. seed 9router API key + oc/* models ----------
phase "13/13 - Seed API key 9Router + daftar model oc/*"
log "Seeding 9router API key and oc/* models"
cat > /tmp/seed9router.js <<'EOF'
import { Database } from "bun:sqlite";
import crypto from "crypto";
const p = "/root/.9router/db/data.sqlite";
let db = null;
for (let i = 0; i < 60; i++) {
  try {
    const d = new Database(p);
    const t = d.query("SELECT name FROM sqlite_master WHERE type='table' AND name='apiKeys'").get();
    if (t) { db = d; break; }
    d.close();
  } catch {}
  await Bun.sleep(1000);
}
if (!db) { console.log("SEED_SKIP=db-not-ready"); process.exit(0); }
let key = db.query("SELECT key FROM apiKeys WHERE isActive=1 LIMIT 1").get()?.key;
if (!key) {
  const mid = crypto.randomBytes(8).toString("hex");
  const rnd = crypto.randomBytes(6).toString("base64url").replace(/[^a-zA-Z0-9]/g, "").slice(0, 6).padEnd(6, "x");
  key = `sk-${mid}-${rnd}-${crypto.randomBytes(4).toString("hex")}`;
  db.query("INSERT INTO apiKeys (id,key,name,machineId,isActive,createdAt,accessRestricted,accessAllow) VALUES (?,?,?,?,1,?,0,'[]')")
    .run(crypto.randomUUID(), key, "Default Key", mid, new Date().toISOString());
}
const models = [
  "deepseek-v4.1-flash-free", "big-pickle", "glm-5.3-flash-free", "mimo-v2.6-flash-free",
  "beam-free", "flint-40b-free", "nemotron-3.5-super-vl-free",
  "nemotron-3.5-lightning-free", "hy4-flash-free", "iceman-free",
];
for (const m of models) {
  const k = `oc|${m}|llm`;
  const v = JSON.stringify({ providerAlias: "oc", id: m, type: "llm", name: m });
  const row = db.query("SELECT 1 FROM kv WHERE scope='customModels' AND key=?").get(k);
  if (!row) db.query("INSERT INTO kv (scope,key,value) VALUES ('customModels',?,?)").run(k, v);
  else db.query("UPDATE kv SET value=? WHERE scope='customModels' AND key=?").run(v, k);
}
console.log("API_KEY=" + key);
EOF
SEED_OUT=$(/usr/local/bin/bun /tmp/seed9router.js 2>/dev/null || echo "SEED_SKIP=error")
API_KEY=$(echo "$SEED_OUT" | grep '^API_KEY=' | cut -d= -f2- || true)

# ---------- 14. wait a bit for relay bootstrap + summary ----------
sleep 3
echo
echo "============================================================"
echo "  INSTALL COMPLETE ($MODE)"
echo "============================================================"
echo "  Mode     : $MODE"
systemctl is-active --quiet oc-relay.service && echo "  oc-relay : active" || warn "oc-relay not active (journalctl -u oc-relay -n 50)"
systemctl is-active --quiet 9router.service && echo "  9router  : active" || warn "9router not active (journalctl -u 9router -n 50)"
[ -x "$CLI_HOME/.opencode/bin/opencode" ] && echo "  opencode CLI : $CLI_HOME/.opencode/bin/opencode" || echo "  opencode CLI : MISSING"
if [ -n "$API_KEY" ]; then
  echo "  API Key  : $API_KEY"
else
  warn "API key not seeded - open http://<VPS-IP>:20128 dashboard and create one"
fi
VPS_IP=$(curl -s -m 5 https://api.ipify.org || hostname -I | awk '{print $1}')
echo "  Endpoint : http://$VPS_IP:20128/v1"
echo
echo "  Test:"
echo "  curl -s http://127.0.0.1:20128/v1/chat/completions \\"
echo "    -H 'Authorization: Bearer ${API_KEY:-<API_KEY>}' -H 'content-type: application/json' \\"
echo "    -d '{\"model\":\"oc/deepseek-v4.1-flash-free\",\"messages\":[{\"role\":\"user\",\"content\":\"Reply exactly: OK\"}],\"stream\":false,\"max_tokens\":512}'"
echo
echo "  Relay health (on VPS): curl -s http://127.0.0.1:20201/health"
echo "  Sessions are auto-minted via official CLI (pool target 12)."
echo "============================================================"
