// OpenCode Free bypass relay (Bun runtime)
// Mimics the official OpenCode CLI request shape and rotates registered sessions.
// Egress chain: direct VPS IP -> Cloudflare WARP (usque http-proxy) -> free proxy pool -> mint.
import fs from "fs";
import zlib from "zlib";
let Database = null;
try { ({ Database } = await import("bun:sqlite")); } catch {}

const PORT = Number(process.env.OC_RELAY_PORT || 20201);
const HOST = "127.0.0.1";
const UPSTREAM = "https://opencode.ai/inference/openai/v1/chat/completions";
const OFFICIAL_PATH = "/opt/oc-relay/official.json";
const SESSIONS_PATH = "/opt/oc-relay/sessions.json";
const LOG_PATH = "/opt/oc-relay/relay.log";
const WARP_PROXY = process.env.OC_WARP_PROXY || "http://127.0.0.1:1081";
const PROXY_DB = "/root/proxy-pool/data/proxy-pool.db";
const CLI_BIN = "/opt/octest/.opencode/bin/opencode";
const CLI_HOME = "/opt/octest";
const TARGET_SESSIONS = Number(process.env.OC_TARGET_SESSIONS || 12);

const official = JSON.parse(fs.readFileSync(OFFICIAL_PATH, "utf8"));
const OFFICIAL_SYSTEM = official.messages.find((m) => m.role === "system");
const OFFICIAL_TOOLS = official.tools || [];

const egressStats = { direct: 0, warp: 0, proxy: 0, minted: 0, fail: 0 };
let lastEgress = "direct";

function log(...a) {
  const line = new Date().toISOString() + " " + a.map((x) => (typeof x === "string" ? x : JSON.stringify(x))).join(" ");
  try { fs.appendFileSync(LOG_PATH, line + "\n"); } catch {}
  console.log(line);
}

function randHex(n) {
  let s = "";
  const h = "0123456789abcdef";
  for (let i = 0; i < n; i++) s += h[Math.floor(Math.random() * 16)];
  return s;
}
function randAlnum(n) {
  let s = "";
  const a = "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789";
  for (let i = 0; i < n; i++) s += a[Math.floor(Math.random() * a.length)];
  return s;
}
function newSessionId() {
  return "ses_" + randHex(12) + randAlnum(14);
}

// ---------- session pool ----------
let sessions = [];
function loadSessions() {
  try {
    const j = JSON.parse(fs.readFileSync(SESSIONS_PATH, "utf8"));
    if (Array.isArray(j.sessions)) sessions = j.sessions.filter((s) => s && typeof s.id === "string");
  } catch {}
  if (!sessions.length) {
    sessions = [
      { id: "ses_d477e9c8dffe2cvOpgSanVd8FY", ok: 0, fail: 0, lastUsed: 0 },
      { id: "ses_d477b3c37ffeKFGnAcmv89i3UM", ok: 0, fail: 0, lastUsed: 0 },
      { id: "ses_e8f721b2370dmqW7FPFZHOtMtv", ok: 0, fail: 0, lastUsed: 0 },
    ];
  }
}
function saveSessions() {
  try {
    const tmp = SESSIONS_PATH + ".tmp";
    fs.writeFileSync(tmp, JSON.stringify({ sessions }, null, 2));
    fs.renameSync(tmp, SESSIONS_PATH);
  } catch (e) { log("saveSessions err", e.message); }
}
loadSessions();

// pick least-failed, least-recently-used session; skip ones in cooldown
function pickOrder() {
  const now = Date.now();
  const ready = sessions.filter((s) => !s.cooldownUntil || s.cooldownUntil <= now);
  const list = ready.length ? ready : sessions;
  return [...list].sort((a, b) => (a.fail - b.fail) || (a.lastUsed - b.lastUsed));
}

function buildHeaders(ses) {
  const trace = randHex(32), span = randHex(16);
  // Header order/case mirrors the official CLI request.
  return {
    "Authorization": "Bearer public",
    "Content-Encoding": "gzip",
    "Content-Type": "application/json",
    "User-Agent": "opencode/latest/2.6.7/cli",
    "b3": `${trace}-${span}-1-${randHex(16)}`,
    "traceparent": `00-${trace}-${span}-01`,
    "x-opencode-client": "cli",
    "x-opencode-project": randHex(40),
    "x-opencode-session": ses,
    "x-opencode-session-id": ses,
    "x-session-affinity": ses,
    "x-session-id": ses,
    "Connection": "keep-alive",
    "Accept": "*/*",
    "Accept-Encoding": "gzip, deflate, br, zstd",
  };
}

// ---------- request shaping ----------
function isOpenCodeSystem(m) {
  return m && m.role === "system" && typeof m.content === "string" && /opencode/i.test(m.content);
}
function buildUpstreamBody(clientBody) {
  const inb = clientBody && typeof clientBody === "object" ? clientBody : {};
  const out = { ...inb };
  let messages = Array.isArray(inb.messages) ? inb.messages.map((m) => ({ ...m })) : [];
  if (OFFICIAL_SYSTEM && !messages.some(isOpenCodeSystem)) {
    messages = [OFFICIAL_SYSTEM, ...messages];
  }
  let tools = Array.isArray(inb.tools) ? [...inb.tools] : [];
  const names = new Set(tools.map((t) => t && t.function && t.function.name).filter(Boolean));
  for (const t of OFFICIAL_TOOLS) {
    const n = t && t.function && t.function.name;
    if (n && !names.has(n)) { tools.push(t); names.add(n); }
  }
  const maxTok = inb.max_completion_tokens || inb.max_tokens || 32000;
  out.messages = messages;
  out.tools = tools;
  out.stream = true;
  out.stream_options = { include_usage: true };
  out.max_completion_tokens = maxTok;
  delete out.max_tokens;
  if (out.model && typeof out.model === "string") {
    out.model = out.model.replace(/^opencode\//, "").replace(/^oc\//, "");
  }
  return out;
}

async function upstreamCall(ses, upstreamBody, timeoutMs = 180000, proxy = null) {
  const gz = zlib.gzipSync(Buffer.from(JSON.stringify(upstreamBody)));
  const opts = {
    method: "POST",
    headers: buildHeaders(ses),
    body: gz,
    signal: AbortSignal.timeout(timeoutMs),
  };
  if (proxy) opts.proxy = proxy;
  return fetch(UPSTREAM, opts);
}

// ---------- free proxy pool (fallback egress) ----------
function healthyProxies(limit = 5) {
  if (!Database) return [];
  try {
    const db = new Database(PROXY_DB, { readonly: true });
    const rows = db.query("SELECT url FROM proxies WHERE enabled=1 AND status='healthy' ORDER BY COALESCE(latency_ms,99999) ASC LIMIT ?").all(limit);
    db.close();
    return rows.map((r) => r.url).filter((u) => typeof u === "string" && u.startsWith("http"));
  } catch (e) {
    return [];
  }
}

// ---------- non-stream aggregation ----------
function aggregateSSE(text, fallbackModel) {
  let id = null, created = Math.floor(Date.now() / 1000), model = fallbackModel;
  let content = "", reasoning = "", finish = null, usage = null;
  const toolCalls = [];
  for (const rawLine of text.split(/\r?\n/)) {
    const line = rawLine.trim();
    if (!line.startsWith("data:")) continue;
    const data = line.slice(5).trim();
    if (!data || data === "[DONE]") continue;
    let j; try { j = JSON.parse(data); } catch { continue; }
    if (j.id) id = j.id;
    if (j.created) created = j.created;
    if (j.model) model = j.model;
    if (j.usage) usage = j.usage;
    const ch = j.choices && j.choices[0];
    if (!ch) continue;
    if (ch.finish_reason) finish = ch.finish_reason;
    const d = ch.delta || ch.message || {};
    if (typeof d.content === "string") content += d.content;
    else if (Array.isArray(d.content)) for (const p of d.content) content += (p && p.text) || "";
    if (typeof d.reasoning_content === "string") reasoning += d.reasoning_content;
    else if (typeof d.reasoning === "string") reasoning += d.reasoning;
    if (Array.isArray(d.tool_calls)) {
      for (const tc of d.tool_calls) {
        const idx = typeof tc.index === "number" ? tc.index : toolCalls.length;
        if (!toolCalls[idx]) toolCalls[idx] = { id: tc.id || "call_" + randHex(12), type: tc.type || "function", function: { name: "", arguments: "" } };
        if (tc.id) toolCalls[idx].id = tc.id;
        if (tc.type) toolCalls[idx].type = tc.type;
        if (tc.function && tc.function.name) toolCalls[idx].function.name += tc.function.name;
        if (tc.function && tc.function.arguments) toolCalls[idx].function.arguments += tc.function.arguments;
      }
    }
  }
  const msg = { role: "assistant", content: content || null };
  if (reasoning) msg.reasoning_content = reasoning;
  const tcs = toolCalls.filter(Boolean);
  if (tcs.length) msg.tool_calls = tcs;
  const result = {
    id: id || "chatcmpl-" + randHex(24),
    object: "chat.completion",
    created,
    model,
    choices: [{ index: 0, message: msg, finish_reason: finish || (tcs.length ? "tool_calls" : "stop") }],
  };
  if (usage) result.usage = usage;
  return result;
}

function sseChunkToJson(text) {
  try {
    const j = JSON.parse(text);
    if (j && j.choices) return j;
  } catch {}
  return null;
}

// ---------- core proxy ----------
async function attemptOn(s, upstreamBody, proxy, timeoutMs, tag) {
  try {
    const res = await upstreamCall(s.id, upstreamBody, timeoutMs, proxy);
    if (res.status === 200) {
      s.ok++; s.fail = 0; delete s.cooldownUntil; s.lastUsed = Date.now(); saveSessions();
      lastEgress = tag;
      if (egressStats[tag] !== undefined) egressStats[tag]++; else egressStats.direct++;
      return { ok: true, res, session: s.id };
    }
    const txt = await res.text();
    const retriable = res.status === 429 || res.status === 401 || res.status === 403 || res.status >= 500;
    if (retriable) s.fail++;
    if (res.status === 429) {
      // rate-limited: cool this session down so the pool rotates to others / mints a new one
      const streak = s.fail || 1;
      s.cooldownUntil = Date.now() + Math.min(60000 * Math.pow(2, Math.min(streak - 1, 5)), 3600000);
      log("cooldown", s.id.slice(0, 20), "until", new Date(s.cooldownUntil).toISOString());
    }
    s.lastUsed = Date.now();
    log("attempt", tag, s.id, "->", res.status, txt.slice(0, 140));
    return { ok: false, status: res.status, text: txt, session: s.id, retriable };
  } catch (e) {
    s.fail++; s.lastUsed = Date.now();
    const msg = String((e && e.message) || e);
    log("attempt", tag, s.id, "ERR", msg);
    return { ok: false, status: 502, text: msg, session: s.id, retriable: true };
  }
}

async function callWithPool(clientBody) {
  const upstreamBody = buildUpstreamBody(clientBody);
  const order = pickOrder();
  let last = null;

  // Phase 1: direct VPS IP across sessions
  for (const s of order) {
    const r = await attemptOn(s, upstreamBody, null, 180000, "direct");
    if (r.ok) return { res: r.res, session: r.session, minted: false, egress: "direct" };
    last = { status: r.status, text: r.text };
    if (!r.retriable) {
      saveSessions();
      return { rawError: { status: r.status, text: r.text, session: r.session } };
    }
    await new Promise((res) => setTimeout(res, 120));
  }
  saveSessions();

  // Phase 2: mint a fresh valid session via the official CLI (fastest proven path)
  for (let i = 0; i < 3; i++) {
    const id = await mintViaCli();
    if (!id) break;
    const s = sessions.find((x) => x.id === id) || { id, ok: 0, fail: 0, lastUsed: Date.now() };
    const r = await attemptOn(s, upstreamBody, null, 60000, "mint");
    if (r.ok) {
      return { res: r.res, session: id, minted: true, egress: "direct" };
    }
    last = { status: r.status, text: r.text };
    if (!r.retriable) { saveSessions(); return { rawError: { status: r.status, text: r.text, session: id } }; }
  }
  saveSessions();

  // Phase 3: Cloudflare WARP egress (automatic IP switch when direct is blocked)
  for (const s of order) {
    const r = await attemptOn(s, upstreamBody, WARP_PROXY, 45000, "warp");
    if (r.ok) return { res: r.res, session: r.session, minted: false, egress: "warp" };
    last = { status: r.status, text: r.text };
    if (!r.retriable) { saveSessions(); return { rawError: { status: r.status, text: r.text, session: r.session } }; }
  }
  saveSessions();

  // Phase 4: free proxy pool egress
  for (const proxy of healthyProxies(5)) {
    const s = order[0];
    const r = await attemptOn(s, upstreamBody, proxy, 25000, "proxy");
    if (r.ok) return { res: r.res, session: r.session, minted: false, egress: "proxy:" + proxy };
    last = { status: r.status, text: r.text };
    if (!r.retriable) { saveSessions(); return { rawError: { status: r.status, text: r.text, session: r.session } }; }
  }
  saveSessions();

  egressStats.fail++;
  return { rawError: { status: (last && last.status) || 429, text: (last && last.text) || "upstream failed", session: null } };
}

// ---------- official CLI session minter ----------
let minting = false;
async function mintViaCli() {
  if (minting) return null;
  minting = true;
  try {
    const env = {
      ...process.env,
      HOME: CLI_HOME,
      XDG_CONFIG_HOME: CLI_HOME + "/.config",
      XDG_DATA_HOME: CLI_HOME + "/.local/share",
      XDG_CACHE_HOME: CLI_HOME + "/.cache",
    };
    const proc = Bun.spawn(
      [CLI_BIN, "run", "--standalone", "--format", "json", "-m", "opencode/deepseek-v4.1-flash-free", "Reply with exactly: OK"],
      { cwd: CLI_HOME, env, stdout: "pipe", stderr: "pipe" }
    );
    const timer = setTimeout(() => { try { proc.kill(); } catch {} }, 90000);
    const [out, err] = await Promise.all([
      new Response(proc.stdout).text(),
      new Response(proc.stderr).text(),
    ]);
    const code = await proc.exited;
    clearTimeout(timer);
    const m = out.match(/"sessionID":"(ses_[A-Za-z0-9]+)"/);
    if (!m) {
      log("cli-mint: no session id", "exit", code, err.slice(0, 200));
      return null;
    }
    const id = m[1];
    if (sessions.some((s) => s.id === id)) return id;
    sessions.push({ id, ok: 1, fail: 0, lastUsed: 0, minted: Date.now() });
    saveSessions();
    egressStats.minted++;
    log("cli-mint: added", id, "pool:", sessions.length);
    return id;
  } catch (e) {
    log("cli-mint err", String((e && e.message) || e));
    return null;
  } finally {
    minting = false;
  }
}

async function tryMintOne() {
  if (sessions.length >= TARGET_SESSIONS) return;
  await mintViaCli();
}

async function bootstrapMint() {
  while (sessions.length < TARGET_SESSIONS) {
    const id = await mintViaCli();
    if (!id) break;
    await new Promise((r) => setTimeout(r, 1500));
  }
}

// ---------- HTTP server ----------
const server = Bun.serve({
  hostname: HOST,
  port: PORT,
  idleTimeout: 255,
  async fetch(req) {
    const url = new URL(req.url);
    if (req.method === "GET" && /\/models$/.test(url.pathname)) {
      try {
        const r = await fetch("https://opencode.ai/zen/v1/models", {
          headers: { "Authorization": "Bearer public", "x-opencode-client": "desktop", "User-Agent": "opencode/1.18.31" },
          signal: AbortSignal.timeout(20000),
        });
        const t = await r.text();
        return new Response(t, { status: r.status, headers: { "content-type": "application/json" } });
      } catch (e) {
        return new Response(JSON.stringify({ object: "list", data: [] }), { status: 200, headers: { "content-type": "application/json" } });
      }
    }
    if (req.method === "GET" && url.pathname === "/health") {
      return Response.json({
        ok: true,
        lastEgress,
        egressStats,
        targetSessions: TARGET_SESSIONS,
        sessions: sessions.map((s) => ({ id: s.id.slice(0, 12) + "...", ok: s.ok, fail: s.fail })),
      });
    }
    if (req.method !== "POST" || !/chat\/completions$/.test(url.pathname)) {
      return Response.json({ error: { message: "not found" } }, { status: 404 });
    }
    let clientBody;
    try { clientBody = await req.json(); } catch { return Response.json({ error: { message: "invalid json" } }, { status: 400 }); }
    const wantStream = clientBody.stream === true;

    const result = await callWithPool(clientBody);
    if (result.rawError) {
      const { status, text } = result.rawError;
      let out = text;
      try { JSON.parse(text); } catch { out = JSON.stringify({ error: { message: text || "opencode upstream error", type: "upstream_error" } }); }
      return new Response(out, { status: status || 429, headers: { "content-type": "application/json" } });
    }
    const { res, session, egress } = result;
    const ct = res.headers.get("content-type") || "";
    if (wantStream) {
      const headers = {
        "content-type": ct || "text/event-stream; charset=utf-8",
        "cache-control": "no-cache",
        "x-oc-relay-session": session || "",
        "x-oc-relay-egress": egress || "direct",
      };
      return new Response(res.body, { status: 200, headers });
    }
    const text = await res.text();
    const plain = sseChunkToJson(text);
    const obj = plain || aggregateSSE(text, clientBody.model);
    return new Response(JSON.stringify(obj), { status: 200, headers: { "content-type": "application/json", "x-oc-relay-session": session || "", "x-oc-relay-egress": egress || "direct" } });
  },
});

log("oc-relay listening on", `${HOST}:${PORT}`, "sessions:", sessions.length, "warp:", WARP_PROXY, "target:", TARGET_SESSIONS);
setInterval(() => { tryMintOne(); }, 120000);
setTimeout(() => { bootstrapMint(); }, 3000);
