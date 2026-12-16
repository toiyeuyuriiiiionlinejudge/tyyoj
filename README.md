# Toi Yêu Yuri Online Judge (`TYYOJ`) — Product Distribution

<p align="center">
  <img src="assets/logo.webp" alt="TYYOJ Logo" width="280" />
</p>

Lightweight **production deployment repository** for **Toi Yêu Yuri Online Judge (`TYYOJ`)** using the **Hybrid Prebuilt Architecture**:

- **Zero Rust / Cargo compilation on your server:** Pulls prebuilt Linux `x86_64` OCI images (`tyyoj-backend`, `tyyoj-judge`, `tyyoj-ide-runner`) from GitHub Container Registry (`ghcr.io/toiyeuyuriiiiionlinejudge/*`).
- **Local Frontend & Node builds:** Clones only lightweight Node/Static repos via **HTTPS** (`tyyoj-frontend`, `tyyoj-realtime`, `tyyoj-media`, `tyyoj-docs`) and compiles the Vite SPA (`npm ci && npm run build`) cleanly on the target host.
- **Hardened Rootless Podman Stack:** Includes `postgres` (PostgreSQL 17), `redis` (7.4), `tyyoj-backend`, `tyyoj-judge`, `tyyoj-ide-runner`, `tyyoj-realtime`, `tyyoj-media`, `tyyoj-docs`, `nginx`, and least-privilege daily backup container `tyyoj-backup-prod` (`03:00 UTC+7`, `7`-day retention).

> 📚 **Documentation:**
> - **Prebuilt Product Guide (Default):** [`toiyeuyuriiiiionlinejudge/tyyoj-docs`](https://github.com/toiyeuyuriiiiionlinejudge/tyyoj-docs)
> - **Build Everything From Source:** [`toiyeuyuriiiiionlinejudge/tyyoj-docs-src`](https://github.com/toiyeuyuriiiiionlinejudge/tyyoj-docs-src) & [`tyyoj-src`](https://github.com/toiyeuyuriiiiionlinejudge/tyyoj-src)

---

## English Quickstart (HTTPS Only, Zero Rust Toolchain)

### Prerequisites
- Linux `x86_64` with rootless **Podman** (`>= 4.9`) & **podman-compose** (`>= 1.3`)
- **Node.js** (`>= 20 LTS`, recommended `24 LTS`) & **npm**
- **Git**, **Python 3**, **curl**, **openssl**, **util-linux** (`flock`)
- *(Rust / `cargo` / `rustc` are **NOT** required!)*

### One-Step Install & Deploy
```bash
git clone https://github.com/toiyeuyuriiiiionlinejudge/tyyoj.git
cd tyyoj
./scripts/install_prebuilt.sh --non-interactive
```

Or configure `.env.production` manually first:
```bash
cp .env.production.example .env.production
chmod 600 .env.production
# Edit secrets, passwords, TYYOJ_HTTP_PORT (default 7729), TYYOJ_BRIDGE_PORT (default 9999), and INITIAL_OWNER_*
./scripts/deploy_prebuilt.sh
```

### Common Operations
```bash
./scripts/deploy_prebuilt.sh --fast --skip-migrate   # Fast UI/Node-only redeploy
./scripts/update_prebuilt.sh                         # Pull latest GHCR Rust images & local repos, then redeploy
./scripts/backup_prebuilt.sh                         # Trigger an immediate verified backup via tyyoj-backup-prod
./scripts/restore_prebuilt.sh --verify-only <dir>    # Dry-run verify a backup archive safely
./scripts/reset_prebuilt_clean.sh --yes-wipe-prod    # Destructively wipe containers, volumes, and caches
```

---

## Hướng Dẫn Nhanh Tiếng Việt (Chỉ HTTPS, Không Cần Cài Rust)

### Yêu Cầu Hệ Thống
- Linux `x86_64` có **Podman** rootless (`>= 4.9`) và **podman-compose** (`>= 1.3`)
- **Node.js** (`>= 20 LTS`, khuyến nghị `24 LTS`) và **npm**
- **Git**, **Python 3**, **curl**, **openssl**, **util-linux** (`flock`)
- *(**KHÔNG** cần cài Rust / `cargo` / `rustc` trên máy chủ!)*

### Cài Đặt & Triển Khai Nhanh
```bash
git clone https://github.com/toiyeuyuriiiiionlinejudge/tyyoj.git
cd tyyoj
./scripts/install_prebuilt.sh --non-interactive
```

Sau khi triển khai thành công:
- Truy cập giao diện web tại `http://127.0.0.1:7729/` (hoặc cổng `TYYOJ_HTTP_PORT` đã cấu hình).
- Truy cập tài liệu nội bộ tại `http://127.0.0.1:7729/docs/`.
- Kiểm tra sức khỏe hệ thống: `curl -fsS http://127.0.0.1:7729/api/v2/health`.

---

## License

Licensed under **AGPL-3.0**. See [LICENSE](LICENSE) and [NOTICE.md](NOTICE.md).
