#!/usr/bin/env bash
# Script: install_prebuilt.sh
# Description: HTTPS-only one-step installer for the lightweight TYYOJ Product distribution.
#              Requires Podman, podman-compose, Node.js/npm, git, python3, curl, openssl, flock.
#              NEVER requires Rust, cargo, or rustc on the target host.
set -euo pipefail

NON_INTERACTIVE=0
NO_DEPLOY=0
UPDATE_SOURCES=0
DEPLOY_ARGS=()

for arg in "$@"; do
  case "$arg" in
    --non-interactive) NON_INTERACTIVE=1 ;;
    --no-deploy) NO_DEPLOY=1 ;;
    --update-sources) UPDATE_SOURCES=1 ;;
    --fast|--skip-migrate|--compact|--quiet-log|--no-pull) DEPLOY_ARGS+=("$arg") ;;
    -h|--help)
      cat <<'EOF'
Usage: install_prebuilt.sh [--non-interactive] [--no-deploy] [--update-sources] [--fast] [--compact]

Installs the TYYOJ Prebuilt Product distribution cleanly over HTTPS:
  1. Verifies system prerequisites (Podman + Node.js/npm; NO Rust/Cargo needed).
  2. Clones/updates lightweight Node/Docs repos via HTTPS into ./sources/.
  3. Generates .env.production (mode 0600) with cryptographically random secrets if missing.
  4. Executes ./scripts/deploy_prebuilt.sh (unless --no-deploy is set).

Environment overrides before running:
  TYYOJ_HTTP_PORT, TYYOJ_BRIDGE_PORT, TYYOJ_PUBLIC_URL, MEDIA_BASE_URL,
  TYYOJ_IMAGE_TAG, TYYOJ_GHCR_OWNER, INITIAL_OWNER_USERNAME, INITIAL_OWNER_EMAIL, INITIAL_OWNER_PASSWORD
EOF
      exit 0
      ;;
    *)
      echo "Unknown option: $arg" >&2
      exit 2
      ;;
  esac
done

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
REPO_DIR="$(cd -- "$SCRIPT_DIR/.." && pwd)"
SOURCES_DIR="$REPO_DIR/sources"
ENV_FILE="$REPO_DIR/.env.production"
SRC_REF="${TYYOJ_SRC_REF:-main}"

echo "=== TYYOJ PREBUILT PRODUCT INSTALLER (Zero Rust Required) ==="

missing=()
for cmd in git podman podman-compose node npm python3 curl openssl flock; do
  if ! command -v "$cmd" >/dev/null 2>&1; then
    missing+=("$cmd")
  fi
done
if (( ${#missing[@]} > 0 )); then
  echo "ERROR: Missing required host tool(s): ${missing[*]}" >&2
  echo "Install rootless Podman, podman-compose, Node.js (>= 20 LTS) + npm, git, python3, curl, openssl, util-linux." >&2
  exit 1
fi
echo "[ok] Host prerequisites ready (node $(node -v), npm $(npm -v), $(podman --version)); Rust/Cargo NOT required"

mkdir -p -- "$SOURCES_DIR"
for repo in tyyoj-frontend tyyoj-realtime tyyoj-media tyyoj-docs; do
  target="$SOURCES_DIR/$repo"
  url="https://github.com/toiyeuyuriiiiionlinejudge/${repo}.git"
  if [[ -d "$target/.git" ]]; then
    if [[ "$UPDATE_SOURCES" -eq 1 ]]; then
      echo "Updating $repo ($SRC_REF) via HTTPS..."
      git -C "$target" fetch --depth 1 origin "$SRC_REF"
      git -C "$target" checkout -q FETCH_HEAD
    else
      echo "[ok] Source present: sources/$repo"
    fi
  else
    echo "Cloning $repo ($SRC_REF) via HTTPS..."
    git clone --depth 1 --branch "$SRC_REF" "$url" "$target"
  fi
done

if [[ ! -f "$ENV_FILE" ]]; then
  umask 077
  python3 - "$REPO_DIR/.env.production.example" "$ENV_FILE" <<'PYEOF'
import os, pathlib, re, secrets, sys

tpl = pathlib.Path(sys.argv[1]).read_text()
out_path = pathlib.Path(sys.argv[2])

http_bind = os.environ.get("TYYOJ_HTTP_BIND", "127.0.0.1").strip() or "127.0.0.1"
http_port = os.environ.get("TYYOJ_HTTP_PORT", "7729").strip() or "7729"
bridge_bind = os.environ.get("TYYOJ_BRIDGE_BIND", "127.0.0.1").strip() or "127.0.0.1"
bridge_port = os.environ.get("TYYOJ_BRIDGE_PORT", "9999").strip() or "9999"

pub_domain = os.environ.get("TYYOJ_PUBLIC_DOMAIN", "").strip()
if not pub_domain:
    pub_domain = f"127.0.0.1:{http_port}" if http_bind in ("127.0.0.1", "0.0.0.0", "localhost") else f"{http_bind}:{http_port}"

pub_scheme = os.environ.get("TYYOJ_PUBLIC_SCHEME", "").strip()
if not pub_scheme:
    pub_scheme = "http" if pub_domain.startswith(("localhost", "127.0.0.1", "[::1]")) else "https"

pub_base = os.environ.get("TYYOJ_PUBLIC_BASE_URL", "").strip() or f"{pub_scheme}://{pub_domain}"
pg_pw = os.environ.get("TYYOJ_PG_PASSWORD", "").strip() or secrets.token_hex(24)
redis_pw = os.environ.get("TYYOJ_REDIS_PASSWORD", os.environ.get("REDIS_PASSWORD", "")).strip() or secrets.token_hex(24)
jwt_sec = os.environ.get("TYYOJ_JWT_SECRET", os.environ.get("TYYOJ_SESSION_SECRET", "")).strip() or secrets.token_hex(32)
bridge_sec = os.environ.get("TYYOJ_BRIDGE_SECRET", os.environ.get("TYYOJ_BRIDGE_AUTH_KEY", "")).strip() or secrets.token_hex(32)
camo_sec = os.environ.get("TYYOJ_CAMO_KEY", os.environ.get("CAMO_KEY", "")).strip() or secrets.token_hex(32)
bcast_sec = os.environ.get("TYYOJ_INTERNAL_BROADCAST_SECRET", "").strip() or secrets.token_hex(32)
ide_sec = os.environ.get("IDE_RUNNER_SECRET", "").strip() or secrets.token_hex(32)
cf_sec = os.environ.get("TYYOJ_CLOUDFLARED_ENCRYPTION_KEY", "").strip() or secrets.token_hex(32)

owner_u = os.environ.get("TYYOJ_OWNER_USERNAME", os.environ.get("INITIAL_OWNER_USERNAME", "owner")).strip() or "owner"
owner_e = os.environ.get("TYYOJ_OWNER_EMAIL", os.environ.get("INITIAL_OWNER_EMAIL", "owner@example.com")).strip() or "owner@example.com"
owner_p = os.environ.get("TYYOJ_OWNER_PASSWORD", os.environ.get("INITIAL_OWNER_PASSWORD", "")).strip() or secrets.token_hex(18)

overrides = {
    "TYYOJ_PUBLIC_DOMAIN": pub_domain,
    "TYYOJ_PUBLIC_SCHEME": pub_scheme,
    "TYYOJ_PUBLIC_BASE_URL": pub_base,
    "TYYOJ_HTTP_BIND": http_bind,
    "TYYOJ_HTTP_PORT": http_port,
    "TYYOJ_BRIDGE_BIND": bridge_bind,
    "TYYOJ_BRIDGE_PORT": bridge_port,
    "TYYOJ_PG_PASSWORD": pg_pw,
    "TYYOJ_DATABASE_URL": f"postgres://tyyoj:{pg_pw}@postgres:5432/tyyoj",
    "TYYOJ_REDIS_PASSWORD": redis_pw,
    "REDIS_PASSWORD": redis_pw,
    "TYYOJ_REDIS_URL": f"redis://:{redis_pw}@redis:6379/0",
    "TYYOJ_JWT_SECRET": jwt_sec,
    "TYYOJ_SESSION_SECRET": jwt_sec,
    "TYYOJ_BRIDGE_SECRET": bridge_sec,
    "TYYOJ_BRIDGE_AUTH_KEY": bridge_sec,
    "TYYOJ_INTERNAL_BROADCAST_SECRET": bcast_sec,
    "IDE_RUNNER_SECRET": ide_sec,
    "TYYOJ_CLOUDFLARED_ENCRYPTION_KEY": cf_sec,
    "TYYOJ_CAMO_KEY": camo_sec,
    "CAMO_KEY": camo_sec,
    "TYYOJ_OWNER_USERNAME": owner_u,
    "TYYOJ_OWNER_EMAIL": owner_e,
    "TYYOJ_OWNER_PASSWORD": owner_p,
    "INITIAL_OWNER_USERNAME": owner_u,
    "INITIAL_OWNER_EMAIL": owner_e,
    "INITIAL_OWNER_PASSWORD": owner_p,
    "TYYOJ_GHCR_OWNER": os.environ.get("TYYOJ_GHCR_OWNER", "toiyeuyuriiiiionlinejudge"),
    "TYYOJ_IMAGE_TAG": os.environ.get("TYYOJ_IMAGE_TAG", "v1.1.2"),
    "TYYOJ_SRC_REF": os.environ.get("TYYOJ_SRC_REF", "main"),
    "TYYOJ_PODMAN_SOCK": os.environ.get("TYYOJ_PODMAN_SOCK", f"/run/user/{os.getuid()}/podman/podman.sock"),
    "TYYOJ_BACKUP_HOST_DIR": os.environ.get("TYYOJ_BACKUP_HOST_DIR", f"{pathlib.Path.home()}/backups/tyyoj"),
}

# Also propagate any TYYOJ_* overrides present in environment
out_lines = []
for line in tpl.splitlines():
    m = re.match(r"^([A-Z0-9_]+)=(.*)$", line)
    if m:
        k, cur = m.group(1), m.group(2)
        if k in overrides:
            out_lines.append(f"{k}={overrides[k]}")
        elif k in os.environ and os.environ[k].strip():
            out_lines.append(f"{k}={os.environ[k].strip()}")
        else:
            out_lines.append(line)
    else:
        out_lines.append(line)

out_path.write_text("\n".join(out_lines) + "\n")
os.chmod(out_path, 0o600)
print(f"[ok] Generated hardened .env.production (0600) for {pub_base}")
print(f"     Initial owner username: {owner_u}")
PYEOF
  if [[ "$NON_INTERACTIVE" -eq 0 ]]; then
    echo "Review .env.production and run ./scripts/deploy_prebuilt.sh when ready (continuing automatically now)."
  fi
else
  echo "[ok] Using existing .env.production"
fi

if [[ "$NO_DEPLOY" -eq 1 ]]; then
  echo "[ok] --no-deploy specified; installation staging finished."
  exit 0
fi

exec "$SCRIPT_DIR/deploy_prebuilt.sh" "${DEPLOY_ARGS[@]}"
