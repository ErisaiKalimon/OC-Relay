#!/usr/bin/env bash
# ============================================================
#  9Router Free Bypass - auto installer for Ubuntu 22.04/24.04
#  Installs: Node, Bun, 9router, OpenCode CLI (for session
#  minting), oc-relay service, patches 9router, seeds API key.
#  Re-run safely anytime (also after 9router updates).
# ============================================================
set -euo pipefail

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
RELAY_DIR="/opt/oc-relay"
CLI_HOME="/opt/octest"
CHUNK_DIR="/usr/lib/node_modules/9router/app/.next-cli-build/server/chunks"
ROUTER_PKG="9router@0.6.5"
WITH_WARP=0
for a in "$@"; do [ "$a" = "--with-warp" ] && WITH_WARP=1; done

log()  { echo -e "\e[1;32m[+]\e[0m $*"; }
warn() { echo -e "\e[1;33m[!]\e[0m $*"; }
die()  { echo -e "\e[1;31m[x]\e[0m $*" >&2; exit 1; }

[ "$(id -u)" -eq 0 ] || die "Run as root: sudo bash install.sh"
[ -f "$REPO_DIR/relay/server.js" ] || die "relay/server.js not found next to install.sh (git clone the repo first)"

# ---------- 1. base packages ----------
log "Installing base packages"
export DEBIAN_FRONTEND=noninteractive
apt-get update -y -qq
apt-get install -y -qq curl unzip ca-certificates git python3 xz-utils jq >/dev/null

# ---------- 2. Node.js >= 20.18 ----------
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
id -u ocrelay >/dev/null 2>&1 || useradd --system --home-dir "$RELAY_DIR" --shell /usr/sbin/nologin ocrelay

# ---------- 5. 9router ----------
if ! [ -f /usr/lib/node_modules/9router/cli.js ]; then
  log "Installing $ROUTER_PKG"
  npm install -g "$ROUTER_PKG" >/dev/null
else
  log "9router already installed ($(node -p "require('/usr/lib/node_modules/9router/package.json').version" 2>/dev/null || echo unknown))"
fi

# ---------- 6. OpenCode CLI in /opt/octest (session minter) ----------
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
log "Installing systemd services"
cp "$REPO_DIR/systemd/oc-relay.service" /etc/systemd/system/oc-relay.service
cp "$REPO_DIR/systemd/9router.service" /etc/systemd/system/9router.service
if [ "$WITH_WARP" = "1" ] && [ -f "$REPO_DIR/systemd/warp-usque.service" ]; then
  cp "$REPO_DIR/systemd/warp-usque.service" /etc/systemd/system/warp-usque.service
fi

# ---------- 10. optional Cloudflare WARP fallback ----------
if [ "$WITH_WARP" = "1" ]; then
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
fi

# ---------- 11. firewall ----------
if command -v ufw >/dev/null 2>&1 && ufw status 2>/dev/null | grep -q "Status: active"; then
  ufw allow 20128/tcp >/dev/null 2>&1 || true
  log "ufw: port 20128/tcp allowed"
fi

# ---------- 12. start services ----------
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
echo "  INSTALL COMPLETE"
echo "============================================================"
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
