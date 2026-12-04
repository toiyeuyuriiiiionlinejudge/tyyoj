# Toi Yêu Yuri Online Judge (`TYYOJ`)

<p align="center">
  <img src="assets/logo.webp" alt="TYYOJ Logo" width="320" style="border-radius: 12px;" />
</p>

<p align="center">
  <strong>Toi Yêu Yuri Online Judge (<code>TYYOJ</code> / <code>toiyeuyuriiiiionlinejudge</code>)</strong><br />
  Distributed, high-concurrency, security-hardened competitive programming platform built with Rust, React 19, Redis-First caching, and rootless Podman.
</p>

<p align="center">
  <a href="http://localhost:7729/"><strong>💻 Local Dev (Port 7729)</strong></a> •
  <a href="http://localhost:7729/docs/"><strong>📖 Offline Docs Portal (:7729/docs/)</strong></a> •
  <a href="https://github.com/toiyeuyuriiiiionlinejudge/tyyoj-docs"><strong>📚 Documentation Repo</strong></a> •
  <a href="SECURITY.md"><strong>🛡️ Security Policy</strong></a>
</p>

---

## 🌟 Core Capabilities

- **Rust High-Performance Core**: Asynchronous Axum REST API v2 backed by SQLx PostgreSQL 17 (17 idempotent schema migrations), single-flight Redis caching, and constant-time cryptography.
- **Instant Memory & Execution Enforcement (`MLE`)**: Real-time Linux `/proc/<pid>/status` (`VmHWM`/`VmPeak`) + `wait4` telemetry inside `tyyoj-judge` with immediate `SIGKILL` enforcement and 63 MiB stack allowance.
- **Full Contest, Problem & Organization Platform**: 6 contest scoring formats (`TYYOJ`, `ICPC`, `IOI`, `Legacy IOI`, `AtCoder`, `ECOO`), Polygon/Themis testcase ZIP importers, 5-star difficulties, Live IDE sandbox (`tyyoj-runner`), and organization workspaces.
- **Zero-CDN Self-Contained Frontend**: Offline-bundled React 19 + TypeScript + Vite SPA with `CommandPalette` (`Ctrl+K`), CodeMirror 6, KaTeX math, WebP assets (`/logo.webp`, 1:1 WebP avatars), Light & Dark mode, and 100% `vi` / `en` parity.
- **Redis-First Operations**: Unified Redis Streams/Locks/Rate-Limiting/Single-Flight Cache (`tyyoj-backend` + `tyyoj-media`), eliminating separate RabbitMQ operational overhead.
- **Web UI Cloudflared Tunnel**: Owner-only `/admin?tab=cloudflared` configuration panel with HMAC-SHA256 CTR encrypted credentials at rest and automatic `tyyoj-cloudflared` Podman provisioning targeting `http://tyyoj-nginx:7729`.
- **Production-Isolated Test Harness**: Strict `TYYOJ_ENV` guards and isolated test stack (`tyyoj_test`, Redis DB `1`, Nginx `:17729`) preventing test runs from touching live production state.

---

## 🏛 Multi-Repository Architecture

TYYOJ is partitioned across **9 modular Git repositories** under [`toiyeuyuriiiiionlinejudge`](https://github.com/toiyeuyuriiiiionlinejudge):

| Repository | Responsibilities | Primary Stack |
|---|---|---|
| [**`tyyoj`**](https://github.com/toiyeuyuriiiiionlinejudge/tyyoj) | Umbrella architecture overview, brand assets, security policy | Markdown, WebP Assets |
| [**`tyyoj-docs`**](https://github.com/toiyeuyuriiiiionlinejudge/tyyoj-docs) | Bilingual (`vi` + `en`) offline Docsify technical portal served at `/docs/` | Docsify, Local PrismJS |
| [**`tyyoj-shared`**](https://github.com/toiyeuyuriiiiionlinejudge/tyyoj-shared) | Core domain models, 14 verdicts, 6 scoring engines, Elo math, URL SSRF guards, `!I` + zlib TCP wire framing | Rust (`tyyoj-shared`) |
| [**`tyyoj-backend`**](https://github.com/toiyeuyuriiiiionlinejudge/tyyoj-backend) | REST API v2 (`:8000`), PostgreSQL SQLx (`001`–`017`), 33-permission RBAC + 4 admin tiers, TCP Bridge (`:9999`), Cloudflared & Avatar pipelines | Rust (Axum, SQLx, Redis) |
| [**`tyyoj-judge`**](https://github.com/toiyeuyuriiiiionlinejudge/tyyoj-judge) | Autonomous sandbox worker, `ptrace`/`wait4` resource limits, compiler toolchain, `testlib.h` custom checkers | Rust (Tokio, Linux Sandbox) |
| [**`tyyoj-realtime`**](https://github.com/toiyeuyuriiiiionlinejudge/tyyoj-realtime) | Authenticated Socket.IO WebSocket gateway (`:3000`), per-IP flood protection, role-based telemetry redaction | Node.js, Socket.IO |
| [**`tyyoj-frontend`**](https://github.com/toiyeuyuriiiiionlinejudge/tyyoj-frontend) | React SPA, Admin editors, bilingual dictionary (`vi`/`en`), isolated custom script iframe sandbox | React 19, TypeScript, Vite |
| [**`tyyoj-media`**](https://github.com/toiyeuyuriiiiionlinejudge/tyyoj-media) | Offline KaTeX SVG rendering (LRU + Redis cache) and SSRF-hardened HMAC Camo proxy (`:8081`) | Node.js, KaTeX |
| [**`tyyoj-infra`**](https://github.com/toiyeuyuriiiiionlinejudge/tyyoj-infra) | Port `7729` Nginx reverse proxy, Podman Compose & Quadlets, isolated `:17729` test harness (`test_all.sh`) | Podman, Nginx, Python, Bash |

---

## 🚀 Quick Start (Port 7729)

```bash
# Clone infrastructure orchestration repo
git clone https://github.com/toiyeuyuriiiiionlinejudge/tyyoj-infra.git
cd tyyoj-infra

# Local live development stack on Port 7729 (http://localhost:7729/)
./scripts/deploy_port7729.sh

# Rootless production deployment on Port 7729:
# 1. Copy .env.production.example -> .env.production and set strong secrets
cp .env.production.example .env.production
chmod 600 .env.production
# 2. Validate secrets, build dist/ + images, migrate DB, seed owner + languages, and start stack
./scripts/deploy_prod_port7729.sh

# Execute zero-warning build gate + isolated verification suites (uses tyyoj_test & port 17729)
./scripts/test_all.sh
```

> 📖 For complete server sizing, rootless Podman setup, Cloudflare Tunnel / Reverse Proxy TLS, remote judge scaling, Quadlets, and backups, see the [Production Setup Guide](../tyyoj-docs/docs/PRODUCTION_SETUP.md) ([GitHub](https://github.com/toiyeuyuriiiiionlinejudge/tyyoj-docs/blob/main/docs/PRODUCTION_SETUP.md)).

---

## 📜 Credits & License

TYYOJ gratefully acknowledges the open-source foundations of the competitive programming ecosystem and is licensed under the **GNU Affero General Public License v3.0 (AGPL-3.0)**. See [LICENSE](LICENSE) and [NOTICE.md](NOTICE.md).
