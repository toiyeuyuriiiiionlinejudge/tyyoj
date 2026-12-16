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
  http_bind="${TYYOJ_HTTP_BIND:-127.0.0.1}"
  http_port="${TYYOJ_HTTP_PORT:-7729}"
  bridge_bind="${TYYOJ_BRIDGE_BIND:-127.0.0.1}"
  bridge_port="${TYYOJ_BRIDGE_PORT:-9999}"
  public_host="$http_bind"
  if [[ "$public_host" == "0.0.0.0" ]]; then public_host="127.0.0.1"; fi
  public_url="${TYYOJ_PUBLIC_URL:-http://${public_host}:${http_port}}"
  media_url="${MEDIA_BASE_URL:-$public_url}"
  ghcr_owner="${TYYOJ_GHCR_OWNER:-toiyeuyuriiiiionlinejudge}"
  image_tag="${TYYOJ_IMAGE_TAG:-latest}"

  pg_pw="${TYYOJ_PG_PASSWORD:-$(openssl rand -hex 24)}"
  redis_pw="${REDIS_PASSWORD:-$(openssl rand -hex 24)}"
  owner_user="${INITIAL_OWNER_USERNAME:-owner}"
  owner_email="${INITIAL_OWNER_EMAIL:-owner@example.com}"
  owner_pw="${INITIAL_OWNER_PASSWORD:-$(openssl rand -hex 18)}"

  cat > "$ENV_FILE" <<EOF
TYYOJ_GHCR_OWNER=${ghcr_owner}
TYYOJ_IMAGE_TAG=${image_tag}
TYYOJ_SRC_REF=${SRC_REF}

TYYOJ_ENV=production
APP_ENV=production
NODE_ENV=production
RUST_LOG=${RUST_LOG:-info}
TYYOJ_LOG_FORMAT=${TYYOJ_LOG_FORMAT:-json}

TYYOJ_HTTP_BIND=${http_bind}
TYYOJ_HTTP_PORT=${http_port}
TYYOJ_BRIDGE_BIND=${bridge_bind}
TYYOJ_BRIDGE_PORT=${bridge_port}

TYYOJ_PG_PASSWORD=${pg_pw}
TYYOJ_DATABASE_URL=postgres://tyyoj:${pg_pw}@postgres:5432/tyyoj

REDIS_PASSWORD=${redis_pw}
TYYOJ_REDIS_URL=redis://:${redis_pw}@redis:6379/0

TYYOJ_SESSION_SECRET=$(openssl rand -hex 32)
TYYOJ_BRIDGE_AUTH_KEY=$(openssl rand -hex 32)
TYYOJ_INTERNAL_BROADCAST_SECRET=$(openssl rand -hex 32)
IDE_RUNNER_URL=http://tyyoj-ide-runner:8090
IDE_RUNNER_SECRET=$(openssl rand -hex 32)
TYYOJ_CLOUDFLARED_ENCRYPTION_KEY=$(openssl rand -hex 32)
CAMO_KEY=$(openssl rand -hex 32)

TYYOJ_PUBLIC_URL=${public_url}
MEDIA_BASE_URL=${media_url}

TYYOJ_PROBLEMS_DIR=/var/problems
TYYOJ_MEDIA_DIR=/var/lib/tyyoj/media
TYYOJ_AVATARS_DIR=/var/lib/tyyoj/media/avatars
TYYOJ_UPLOAD_TMP_DIR=/tmp/tyyoj_uploads
TYYOJ_CLOUDFLARED_DIR=/var/lib/tyyoj/cloudflared
TYYOJ_CLOUDFLARED_NETWORK=tyyoj-net-prod
TYYOJ_PODMAN_BIN=podman
TYYOJ_BACKUP_RETENTION_DAYS=${TYYOJ_BACKUP_RETENTION_DAYS:-7}
BACKUP_ON_START=${BACKUP_ON_START:-false}
TYYOJ_BACKUP_HOST_DIR=${TYYOJ_BACKUP_HOST_DIR:-$HOME/backups/tyyoj}
TYYOJ_JUDGE_NAME=${TYYOJ_JUDGE_NAME:-tyyoj-judge-prod-1}

INITIAL_OWNER_USERNAME=${owner_user}
INITIAL_OWNER_EMAIL=${owner_email}
INITIAL_OWNER_PASSWORD=${owner_pw}
EOF
  chmod 600 "$ENV_FILE"
  echo "[ok] Generated hardened .env.production (0600) with random secrets"
  echo "     Initial owner username: ${owner_user}"
  echo "     Public URL: ${public_url}"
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
