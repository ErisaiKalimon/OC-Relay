# OC-Relay — OpenCode Free tanpa limit via 9Router

Relay otomatis untuk provider gratis OpenCode (`oc/*`) di 9Router. Request dari OpenCode/9Router dialihkan ke relay lokal (Bun) yang meniru request resmi OpenCode CLI dan **otomatis membuat sesi baru lewat CLI resmi** saat sesi lama kena `FreeUsageLimitError` (429).

## Arsitektur

```
OpenCode (Windows)  ->  http://<VPS-IP>:20128/v1  (9Router)
                              |
                              v  (chunk 9router dipatch: opencode.ai -> 127.0.0.1:20201)
                        oc-relay (Bun, 127.0.0.1:20201)
                              |
                              +--> opencode.ai (request berbentuk resmi CLI + sesi valid)
                              |
                              +--> /opt/octest/.opencode/bin/opencode  (mint sesi baru otomatis)
```

## Fitur

- Request relay meniru OpenCode CLI resmi (body + system prompt + 12 tools + gzip + header resmi).
- Pool sesi valid (target 12), disimpan di `/opt/oc-relay/sessions.json`.
- **Auto-mint**: kalau semua sesi kena 429, relay menjalankan OpenCode CLI resmi untuk membuat sesi baru lalu mengulang request. Sesi yang kena 429 diberi cooldown otomatis.
- Pengecekan tiap 2 menit: pool < 12 -> mint sesi baru.
- Fallback opsional: Cloudflare WARP (`usque`).
- Systemd enabled: `oc-relay.service`, `9router.service` (serta `warp-usque.service` jika `--with-warp`).

## Kebutuhan VPS

- Ubuntu 22.04 / 24.04, akses root.
- Port `20128/tcp` terbuka ke publik (installer otomatis `ufw allow 20128/tcp` jika ufw aktif).
- Koneksi internet keluar ke `opencode.ai`, `github.com`, `registry.npmjs.org`.

## Instalasi (fresh VPS / reinstall)

```bash
git clone https://github.com/ErisaiKalimon/OC-Relay.git
cd OC-Relay
sudo bash install.sh
```

> Repo ini **private**. Untuk clone di VPS baru, gunakan Personal Access Token (PAT) GitHub saat diminta password:
> `git clone https://<username>:<PAT>@github.com/ErisaiKalimon/OC-Relay.git`
> Alternatif: download ZIP repo lewat browser, upload & extract di VPS, lalu jalankan `sudo bash install.sh` dari foldernya.

Opsional dengan fallback WARP:

```bash
sudo bash install.sh --with-warp
```

Yang dilakukan installer:

1. Install dependency dasar (`curl`, `unzip`, `python3`, `git`, `jq`).
2. Install Node.js 20 + Bun.
3. Install `9router@0.6.5` (npm global).
4. Install OpenCode CLI resmi ke `/opt/octest` (user `ocrelay`) untuk auto-mint sesi.
5. Copy relay ke `/opt/oc-relay` (`server.js`, `official.json`).
6. Patch semua chunk 9Router: `baseUrl:"https://opencode.ai"` -> `baseUrl:"http://127.0.0.1:20201"`.
7. Pasang & enable systemd service `oc-relay` dan `9router`.
8. Seed API key 9Router + daftar model `oc/*` ke database 9Router, lalu menampilkan API key di akhir output.
9. Relay otomatis bootstrap pool sesi (12 sesi) lewat OpenCode CLI.

> Installer aman dijalankan ulang. Setelah update 9Router (`npm update -g 9router`), jalankan ulang `sudo bash install.sh` agar chunk baru dipatch lagi.

## Setup OpenCode di Windows

Edit `C:\Users\<user>\.config\opencode\opencode.jsonc`, tambahkan provider `nius` (lihat contoh lengkap di `windows/opencode.jsonc.example`):

```jsonc
"nius": {
  "name": "Nius",
  "env": ["NIUS_API_KEY"],
  "package": "@opencode/ai/providers/openai-compatible",
  "settings": {
    "baseURL": "http://<VPS-IP>:20128/v1"
  },
  "discovery": { "format": "openai" },
  "models": {
    "oc/deepseek-v4.1-flash-free": {
      "limit": { "context": 200000, "output": 32000 },
      "capabilities": { "tools": true, "input": ["text"], "output": ["text"], "reasoning": { "supported": true } }
    }
    // ... model oc/* lainnya
  }
}
```

Set environment variable `NIUS_API_KEY` ke API key 9Router yang dicetak installer, lalu pilih model `oc/deepseek-v4.1-flash-free` (atau `oc/big-pickle`, dll) di OpenCode.

## Tes cepat dari VPS

```bash
curl -s http://127.0.0.1:20128/v1/chat/completions \
  -H "Authorization: Bearer <API_KEY>" \
  -H "content-type: application/json" \
  -d '{"model":"oc/deepseek-v4.1-flash-free","messages":[{"role":"user","content":"Reply exactly: OK"}],"stream":false,"max_tokens":512}'
```

Cek kondisi relay (di VPS):

```bash
curl -s http://127.0.0.1:20201/health
```

Contoh hasil: `egressStats.minted` bertambah saat sesi baru dibuat, `sessions` berisi pool sesi aktif.

## Troubleshooting

```bash
systemctl status oc-relay 9router --no-pager
journalctl -u oc-relay -n 50 --no-pager
tail -f /opt/oc-relay/relay.log
```

- **9Router tidak meneruskan ke relay / masih kena limit langsung**: pastikan patch chunk ada:
  `grep -l '127.0.0.1:20201' /usr/lib/node_modules/9router/app/.next-cli-build/server/chunks/*.js`
  Jika kosong, jalankan ulang `sudo bash install.sh`.
- **Pool sesi tidak bertambah**: cek OpenCode CLI:
  `su -s /bin/bash ocrelay -c 'HOME=/opt/octest /opt/octest/.opencode/bin/opencode --version'`
  lalu lihat `/opt/oc-relay/relay.log` untuk baris `cli-mint`.
- **Port tidak bisa diakses dari luar**: buka `20128/tcp` di firewall VPS/panel.

## File

- `install.sh` — auto installer.
- `relay/server.js` — relay Bun (pool sesi, auto-mint via CLI, fallback WARP).
- `relay/official.json` — template body resmi OpenCode CLI.
- `systemd/*.service` — unit systemd.
- `windows/opencode.jsonc.example` — contoh konfigurasi OpenCode Windows.
