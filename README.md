<div align="center">

<img src="https://capsule-render.vercel.app/api?type=waving&color=0:0ea5e9,100:6366f1&height=130&section=header&text=OC-Relay&fontSize=44&fontColor=ffffff&animation=fadeIn&fontAlignY=42&desc=OpenCode%20Free%20Unlimited%20via%209Router&descAlign=50&descAlignY=64&descSize=16" width="100%" alt="OC-Relay banner"/>

<a href="https://github.com/ErisaiKalimon/OC-Relay">
  <img src="https://readme-typing-svg.demolab.com?font=Fira+Code&weight=600&size=24&duration=2600&pause=900&color=38BDF8&center=true&vCenter=true&width=720&lines=OpenCode+Free+tanpa+FreeUsageLimitError;Auto-mint+sesi+baru+lewat+OpenCode+CLI+resmi;9Router+%2B+Bun+Relay%2C+tinggal+pasang+dan+pakai;Mode+manual+dan+auto+installer+untuk+VPS+Ubuntu" alt="Typing SVG" />
</a>

<br/>

![Ubuntu](https://img.shields.io/badge/Ubuntu-22.04%20%7C%2024.04-E95420?style=for-the-badge&logo=ubuntu&logoColor=white)
![Node](https://img.shields.io/badge/Node.js-%E2%89%A520.18-339933?style=for-the-badge&logo=nodedotjs&logoColor=white)
![Bun](https://img.shields.io/badge/Bun-1.5%2B-000000?style=for-the-badge&logo=bun&logoColor=white)
![9Router](https://img.shields.io/badge/9Router-0.6.5-6366F1?style=for-the-badge&logo=vercel&logoColor=white)
![Status](https://img.shields.io/badge/Status-Tested%20%E2%9C%85-22C55E?style=for-the-badge)
![Visibility](https://img.shields.io/badge/Repo-Private-EF4444?style=for-the-badge&logo=github&logoColor=white)

</div>

---

## 📖 Tentang Proyek

**OC-Relay** adalah relay otomatis untuk provider gratis OpenCode (`oc/*`) di **9Router**. Request dari OpenCode/9Router dialihkan ke relay lokal berbasis **Bun** yang:

- Meniru bentuk request **OpenCode CLI resmi** (body, system prompt, tools, gzip, header).
- Memutar **pool sesi valid** (target 12 sesi, tersimpan permanen).
- **Otomatis membuat sesi baru lewat OpenCode CLI resmi** ketika semua sesi terkena `429 FreeUsageLimitError`.
- Memberi **cooldown otomatis** pada sesi yang kena rate limit.
- Menyediakan **fallback opsional Cloudflare WARP** (`usque`).

Tidak perlu edit manual, tidak perlu restart saat kena limit — relay menjaga dirinya sendiri.

---

## 🏗️ Arsitektur

```mermaid
flowchart LR
    A["💻 OpenCode (Windows)"] -->|"HTTP :20128/v1"| B["🔀 9Router :20128"]
    B -->|"chunk dipatch: opencode.ai → 127.0.0.1:20201"| C["⚡ oc-relay (Bun) :20201"]
    C -->|"request berbentuk resmi CLI + sesi valid"| D["☁️ opencode.ai"]
    C -.->|"semua sesi 429 → auto-mint"| E["🛠️ OpenCode CLI /opt/octest"]
    E -.->|"session ID baru"| C
    C -.->|"fallback opsional"| F["🌐 Cloudflare WARP (usque)"]
```

### Alur penanganan request

```mermaid
sequenceDiagram
    autonumber
    participant OC as OpenCode / 9Router
    participant R as oc-relay
    participant U as opencode.ai
    participant C as OpenCode CLI

    OC->>R: POST /v1/chat/completions (model oc/*)
    R->>U: Coba sesi sehat (direct VPS)
    alt 200 OK
        U-->>R: stream jawaban
        R-->>OC: stream jawaban
    else 429 / limit
        R->>R: Cooldown sesi tersebut (60s, eksponensial)
        R->>U: Coba sesi lain di pool
        alt Semua sesi 429
            R->>C: Jalankan CLI resmi untuk mint sesi baru
            C-->>R: sessionID baru
            R->>U: Ulangi request dengan sesi baru
            U-->>R: 200 OK
            R-->>OC: stream jawaban
        end
    end
```

---

## ✨ Fitur

| Fitur | Keterangan |
| --- | --- |
| 🤖 **Auto-mint sesi** | Menjalankan OpenCode CLI resmi untuk membuat sesi valid baru saat pool habis / semua sesi kena 429. |
| 🔄 **Session pool 12** | Rotasi sesi berdasarkan `fail` terendah & paling jarang dipakai. Tersimpan di `/opt/oc-relay/sessions.json`. |
| ⏱️ **Cooldown otomatis** | Sesi yang kena 429 diistirahatkan (60 detik, naik eksponensial hingga 1 jam) dan otomatis pulih saat sukses. |
| 🧬 **Request shape resmi** | System prompt + 12 tools + gzip + `stream:true` + header `x-opencode-*` seperti CLI asli. |
| 🩺 **Periodic refill** | Setiap 2 menit mengecek pool; jika < 12 sesi, mint sesi baru otomatis. |
| 🛡️ **Multi-egress fallback** | `direct VPS → mint via CLI → WARP (opsional) → free proxy pool`. |
| 🧾 **Streaming & non-streaming** | Mendukung SSE streaming, tool call, dan agregasi non-stream. |
| ⚙️ **Systemd service** | `oc-relay.service` dan `9router.service` aktif & enabled setelah reboot. |
| 📦 **Installer idempoten** | Aman dijalankan ulang; otomatis patch ulang chunk 9Router setelah update. |
| 🪟 **Siap Windows** | Contoh config OpenCode Windows disertakan di `windows/opencode.jsonc.example`. |

---

## 📋 Kebutuhan Sistem

### Wajib

| Komponen | Kebutuhan |
| --- | --- |
| OS | Ubuntu 22.04 / 24.04 LTS (x86_64), akses **root/sudo** |
| RAM | Minimal 1 GB (disarankan 2 GB) |
| Disk | Minimal 1 GB kosong (CLI OpenCode ±261 MB) |
| Jaringan | Outbound HTTPS ke `opencode.ai`, `github.com`, `registry.npmjs.org` |
| Port | `20128/tcp` terbuka ke publik (dipakai 9Router) |
| Software | Diinstal otomatis oleh installer: Node 20, Bun, 9Router 0.6.5, OpenCode CLI, `curl`, `unzip`, `python3`, `jq` |

### Klien

| Komponen | Kebutuhan |
| --- | --- |
| OpenCode | Versi desktop/CLI terbaru di Windows/Linux/macOS |
| Config | Provider OpenAI-compatible (`nius`) diarahkan ke `http://<IP-VPS>:20128/v1` |
| Env | `NIUS_API_KEY` berisi API key 9Router (dicetak installer) |

> ⚠️ **Penting:** VPS harus bisa diakses publik pada port `20128`. Jika VPS di belakang NAT/cloud firewall, buka port tersebut juga di panel provider.

---

## 🚀 Instalasi

Tersedia **dua opsi**: mode **manual (dipandu)** dan mode **auto installer (satu perintah)**. Keduanya memakai engine yang sama dan aman dijalankan ulang. Di awal install, kamu akan ditanya sekali apakah perlu memasang fallback WARP: jawab `Y` (ya) atau `N` (tidak, default).

### 1. Clone repo (repo ini private)

```bash
git clone https://<username>:<PAT>@github.com/ErisaiKalimon/OC-Relay.git
cd OC-Relay
```

> Tanpa PAT: download ZIP lewat browser → upload & extract di VPS → masuk ke foldernya.

### 2. Pilih mode instalasi

#### Opsi A — Manual (dipandu langkah demi langkah)

```bash
sudo bash install-manual.sh
```

- Cukup **satu perintah**.
- Ditanya pilihan WARP `[Y/N]` sekali (default `N`), lalu installer menampilkan setiap tahap dan **menunggu ENTER** sebelum menjalankan tahap tersebut.
- Cocok untuk pemasangan pertama atau jika ingin melihat proses tiap tahap.
- Setara dengan: `sudo bash install.sh --manual`.

#### Opsi B — Auto installer (satu perintah)

```bash
sudo bash auto-install.sh
```

- Cukup **satu perintah**.
- Ditanya pilihan WARP `[Y/N]` sekali di awal (default `N`); setelah itu semua tahap berjalan otomatis tanpa konfirmasi.
- Setara dengan: `sudo bash install.sh --auto`.
- `sudo bash install.sh` tetap didukung dan default-nya adalah mode **auto**.

> Tidak perlu flag tambahan. Pilihan WARP cukup dijawab `Y` atau `N` saat ditanya.

### 3. Catat output installer

Installer akan menampilkan:

```text
============================================================
  INSTALL COMPLETE (auto)
============================================================
  Mode     : auto
  oc-relay : active
  9router  : active
  opencode CLI : /opt/octest/.opencode/bin/opencode
  API Key  : sk-xxxxxxxxxxxxxxxx-xxxxxx-xxxxxxxx
  Endpoint : http://<VPS-IP>:20128/v1
============================================================
```

Simpan **API Key** dan **Endpoint** tersebut.

### Apa yang dilakukan installer?

Kedua mode menjalankan tahap yang sama; bedanya, mode **manual** berhenti dan menunggu ENTER sebelum tiap tahap, sedangkan mode **auto** hanya bertanya WARP `[Y/N]` sekali lalu lanjut terus.

1. Install paket dasar (`curl`, `unzip`, `ca-certificates`, `git`, `python3`, `xz-utils`, `jq`).
2. Install **Node.js 20** (jika belum ada / versi < 20.18).
3. Install **Bun** ke `/usr/local/bin/bun`.
4. Install **9Router 0.6.5** secara global via npm (jika belum terpasang).
5. Install **OpenCode CLI resmi** ke `/opt/octest` sebagai user sistem `ocrelay`.
6. Copy relay (`server.js`, `official.json`) ke `/opt/oc-relay`.
7. **Patch seluruh chunk 9Router**: `baseUrl:"https://opencode.ai"` → `baseUrl:"http://127.0.0.1:20201"`.
8. Pasang & enable systemd service `oc-relay` dan `9router`.
9. Seed **API Key** + daftar model `oc/*` ke database 9Router (`/root/.9router/db/data.sqlite`).
10. Relay otomatis bootstrap pool **12 sesi** lewat OpenCode CLI.

---

## 🪟 Setup OpenCode di Windows

Edit `C:\Users\<user>\.config\opencode\opencode.jsonc`. Tambahkan provider berikut (contoh lengkap: [`windows/opencode.jsonc.example`](windows/opencode.jsonc.example)):

```jsonc
{
  "providers": {
    "nius": {
      "name": "Nius",
      "env": ["NIUS_API_KEY"],
      "package": "@opencode/ai/providers/openai-compatible",
      "settings": {
        "baseURL": "http://<IP-VPS>:20128/v1"
      },
      "discovery": { "format": "openai" },
      "models": {
        "oc/deepseek-v4.1-flash-free": {
          "limit": { "context": 200000, "output": 32000 },
          "capabilities": {
            "tools": true,
            "input": ["text"],
            "output": ["text"],
            "reasoning": { "supported": true }
          }
        }
        // model oc/* lainnya...
      }
    }
  }
}
```

Lalu set environment variable Windows:

```powershell
setx NIUS_API_KEY "sk-xxxxxxxxxxxxxxxx-xxxxxx-xxxxxxxx"
```

Restart terminal/OpenCode, lalu pilih model **`oc/deepseek-v4.1-flash-free`** atau `oc/*` lainnya.

---

## 🧠 Model `oc/*` yang tersedia

Model berikut otomatis didaftarkan installer ke 9Router:

| Model | Context | Output | Catatan |
| --- | ---: | ---: | --- |
| `oc/deepseek-v4.1-flash-free` | 200K | 32K | Rekomendasi utama, cepat |
| `oc/big-pickle` | 200K | 32K | Alternatif general |
| `oc/mimo-v2.6-flash-free` | 200K | 32K | Ringan |
| `oc/glm-5.3-flash-free` | 1M | 128K | Multimodal (text/image/video/pdf) |
| `oc/iceman-free` | 262K | 131K | Context besar |
| `oc/nemotron-3.5-super-vl-free` | 1M | 131K | Vision-language |
| `oc/nemotron-3.5-lightning-free` | 262K | 262K | Output besar |
| `oc/hy4-flash-free` | 1M | 65K | Context besar |
| `oc/beam-free` | 1M | 131K | Context besar |
| `oc/flint-40b-free` | 262K | 65K | — |
| `oc/flint-v1.1-free` | 262K | 262K | — |

> Ketersediaan model bisa berubah sewaktu-waktu dari sisi upstream OpenCode. Model yang sedang down akan mengembalikan `400 Model is unavailable` dan **tidak** dihitung sebagai kegagalan sesi.

---

## ⚠️ Hal yang Perlu Diperhatikan

1. **Repo ini private** — clone di VPS baru butuh PAT, atau download ZIP lewat browser.
2. **Jangan bagikan API key 9Router** — siapa pun yang punya key + akses port `20128` bisa memakai 9Router-mu.
3. **Setelah update 9Router** (`npm update -g 9router`), **wajib jalankan ulang installer** agar chunk baru dipatch lagi:
   ```bash
   sudo bash auto-install.sh
   ```
   (atau `sudo bash install-manual.sh` bila ingin mode dipandu). Cek cepat:
   ```bash
   grep -l '127.0.0.1:20201' /usr/lib/node_modules/9router/app/.next-cli-build/server/chunks/*.js
   ```
   Harus muncul minimal 3 file (`3445.js`, `9454.js`, `9522.js`).
4. **Port `20128` harus terbuka** di firewall VPS dan panel cloud (kedua mode installer otomatis `ufw allow 20128/tcp` jika ufw aktif).
5. **OpenCode CLI di `/opt/octest` wajib ada** — dipakai untuk mint sesi baru. Jika dihapus, auto-mint berhenti (relay tetap jalan dengan sesi yang tersisa).
6. **Jangan hapus `/opt/oc-relay/sessions.json`** kecuali ingin reset pool. File ini menyimpan statistik sesi yang sudah valid.
7. **File rahasia tidak ikut repo**: `sessions.json`, `relay.log`, `tls/`, backup chunk. Jangan pernah commit file tersebut.
8. **WARP/proxy gratis tidak bisa menggantikan jalur direct** — IP WARP dan proxy publik sudah ter-flag 429 oleh OpenCode. Jalur andalan tetap **IP VPS direct + sesi valid**. WARP hanya cadangan.
9. **Whitelist/blacklist 9Router**: jika API key dibatasi (`accessRestricted`), pastikan model `oc/*` diizinkan.
10. **Penggunaan wajar** — mint sesi memakai OpenCode CLI resmi dan mengonsumsi request kecil (`Reply with exactly: OK`). Biarkan relay mengelola pool secara otomatis.

---

## 🧪 Tes & Verifikasi

### Dari VPS

```bash
# Cek API key yang aktif
KEY=$(python3 - <<'PY'
import sqlite3
c = sqlite3.connect('/root/.9router/db/data.sqlite')
print(c.execute("select key from apiKeys where isActive=1 limit 1").fetchone()[0])
PY
)

# Tes request model oc/*
curl -s http://127.0.0.1:20128/v1/chat/completions \
  -H "Authorization: Bearer $KEY" \
  -H "content-type: application/json" \
  -d '{"model":"oc/deepseek-v4.1-flash-free","messages":[{"role":"user","content":"Reply exactly: OK"}],"stream":false,"max_tokens":1024}'

# Cek kesehatan relay & pool sesi
curl -s http://127.0.0.1:20201/health
```

Contoh output `/health`:

```json
{
  "ok": true,
  "lastEgress": "direct",
  "egressStats": { "direct": 10, "warp": 0, "proxy": 0, "minted": 0, "fail": 0 },
  "targetSessions": 12,
  "sessions": [
    { "id": "ses_d477e9c8...", "ok": 30, "fail": 0 },
    { "id": "ses_d4756163...", "ok": 7, "fail": 0 }
  ]
}
```

### Dari Windows

```powershell
$body = '{"model":"oc/deepseek-v4.1-flash-free","messages":[{"role":"user","content":"Reply exactly: WINDOWS_OK"}],"stream":false,"max_tokens":1024}'
$r = Invoke-WebRequest -Uri "http://<IP-VPS>:20128/v1/chat/completions" `
  -Method Post -Headers @{ Authorization = "Bearer <API_KEY>" } `
  -ContentType "application/json" -Body $body -TimeoutSec 90
$r.Content
```

---

## 🔧 Operasional & Perintah Berguna

```bash
# Status layanan
systemctl status oc-relay 9router --no-pager

# Log relay real-time (mint, cooldown, error 429/400)
tail -f /opt/oc-relay/relay.log

# Log systemd
journalctl -u oc-relay -n 100 --no-pager
journalctl -u 9router -n 100 --no-pager

# Restart
systemctl restart oc-relay 9router

# Cek pool sesi
cat /opt/oc-relay/sessions.json

# Cek versi OpenCode CLI
su -s /bin/bash ocrelay -c 'HOME=/opt/octest /opt/octest/.opencode/bin/opencode --version'

# Test mint manual (membuat 1 sesi baru, tidak mengganggu relay)
su -s /bin/bash ocrelay -c 'cd /opt/octest && HOME=/opt/octest XDG_CONFIG_HOME=/opt/octest/.config XDG_DATA_HOME=/opt/octest/.local/share XDG_CACHE_HOME=/opt/octest/.cache /opt/octest/.opencode/bin/opencode run --standalone --format json -m opencode/deepseek-v4.1-flash-free "Reply with exactly: OK"'
```

### Ubah ukuran pool sesi

Default target adalah `12` sesi. Untuk mengubahnya, edit `/etc/systemd/system/oc-relay.service`:

```ini
Environment=OC_RELAY_PORT=20201
Environment=OC_TARGET_SESSIONS=20
```

Lalu:

```bash
systemctl daemon-reload
systemctl restart oc-relay
```

---

## 🩹 Troubleshooting

| Gejala | Penyebab Umum | Solusi |
| --- | --- | --- |
| Masih langsung kena `FreeUsageLimitError` dari upstream | Chunk 9Router belum dipatch (mis. setelah update) | Jalankan ulang `sudo bash auto-install.sh` (atau `install-manual.sh`), cek dengan `grep -l '127.0.0.1:20201' /usr/lib/node_modules/9router/app/.next-cli-build/server/chunks/*.js` |
| `oc-relay` gagal start | Port `20201` terpakai / `bun` tidak ada | Cek `journalctl -u oc-relay -n 50`, pastikan `/usr/local/bin/bun` ada |
| 9Router tidak bisa diakses dari Windows | Port `20128` diblok firewall / 9Router bind lokal | `ufw allow 20128/tcp`, cek panel cloud, cek `ss -lntp \| grep 20128` |
| Pool sesi tidak bertambah | CLI tidak ada / gagal jalan / tidak ada koneksi | Cek versi CLI, lihat baris `cli-mint` di `/opt/oc-relay/relay.log` |
| `400 Model is unavailable` | Model sedang down di upstream | Coba model `oc/*` lain, mis. `oc/big-pickle` |
| `401/403` dari 9Router | API key salah / tidak aktif | Ambil ulang API key dari `/root/.9router/db/data.sqlite` atau dashboard `http://<IP-VPS>:20128` |
| Relay error `EACCES` file | Kepemilikan file salah | `chown -R ocrelay:ocrelay /opt/oc-relay /opt/octest` lalu restart |
| `curl: (7) Failed to connect` ke `127.0.0.1:20201` | Relay mati | `systemctl restart oc-relay` |
| Semua sesi lama 429 meski baru restart | Limit di upstream bersifat sementara | Tunggu auto-mint / cek log; pastikan CLI mint sukses |

### Reset pool sesi (jika perlu)

```bash
systemctl stop oc-relay
echo '{"sessions":[]}' > /opt/oc-relay/sessions.json
chown ocrelay:ocrelay /opt/oc-relay/sessions.json
systemctl start oc-relay
# relay akan bootstrap ulang 12 sesi via CLI
```

---

## 📁 Struktur Repo

```text
OC-Relay/
├── auto-install.sh               # Opsi B: auto installer (satu perintah, tanya WARP Y/N sekali)
├── install-manual.sh             # Opsi A: installer manual/dipandu (ENTER tiap tahap)
├── install.sh                    # Engine installer (flag: --auto | --manual | --with-warp)
├── relay/
│   ├── server.js                 # Relay Bun: pool sesi, auto-mint, cooldown, fallback
│   └── official.json             # Template body resmi OpenCode CLI
├── systemd/
│   ├── oc-relay.service          # Service relay (user ocrelay, port 20201)
│   ├── 9router.service           # Service 9Router (port 20128)
│   └── warp-usque.service        # Service fallback WARP (opsional)
├── windows/
│   └── opencode.jsonc.example    # Contoh config provider nius untuk OpenCode Windows
├── .gitignore                    # Mengabaikan sessions.json, relay.log, tls/, backup
└── README.md
```

---

## ❓ FAQ

<details>
<summary><b>Apakah ini benar-benar unlimited?</b></summary>

Relay memutar sesi valid dan otomatis membuat sesi baru lewat CLI resmi ketika pool kehabisan kuota. Selama upstream OpenCode masih mengizinkan sesi baru dari CLI, request akan terus dilayani tanpa henti.
</details>

<details>
<summary><b>Kenapa sesi baru tidak dibuat dengan ID acak?</b></summary>

ID acak buatan sendiri ditolak upstream dengan `429 FreeUsageLimitError`. Hanya sesi yang lahir dari OpenCode CLI resmi yang diterima. Karena itu relay menjalankan CLI resmi sebagai mekanisme mint.
</details>

<details>
<summary><b>Apakah perlu menjalankan ulang installer setelah reboot?</b></summary>

Tidak. `oc-relay.service` dan `9router.service` sudah `enabled` dan otomatis start saat boot. Installer hanya perlu dijalankan ulang setelah update 9Router atau migrasi VPS.
</details>

<details>
<summary><b>Apakah WARP wajib?</b></summary>

Tidak. WARP hanya fallback opsional. Saat instalasi, pertanyaan `[Y/N]` akan muncul dan default-nya **N** (tidak). Jalur utama adalah IP VPS direct. Saat pengujian, IP WARP dan proxy publik justru selalu mendapat 429.
</details>

<details>
<summary><b>Bagaimana cara migrasi ke VPS baru?</b></summary>

Clone repo di VPS baru (pakai PAT), jalankan `sudo bash auto-install.sh` (atau `install-manual.sh`), lalu update `baseURL` di OpenCode Windows ke IP VPS baru. API key baru akan dicetak installer (atau bisa memakai key lama dari VPS sebelumnya jika ingin menyalin database 9Router).
</details>

<details>
<summary><b>Apakah aman menghapus folder repo setelah instalasi?</b></summary>

Aman. Semua komponen berjalan dari `/opt/oc-relay`, `/opt/octest`, `/usr/lib/node_modules/9router`, dan systemd. Simpan repo untuk keperluan reinstall/update.
</details>

---

<div align="center">

### ⭐ OC-Relay

**Dibuat untuk OpenCode + 9Router · Gratis · Otomatis · Siap pakai**

<a href="https://github.com/ErisaiKalimon/OC-Relay">
  <img src="https://readme-typing-svg.demolab.com?font=Fira+Code&size=16&duration=3000&pause=1000&color=94A3B8&center=true&vCenter=true&width=520&lines=Terima+kasih+sudah+menggunakan+OC-Relay;Pilih+mode+manual+atau+auto+installer+%F0%9F%9A%80" alt="Footer typing" />
</a>

</div>
