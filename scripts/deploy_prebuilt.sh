#!/usr/bin/env bash
# Script: deploy_prebuilt.sh
# Description: Canonical Hybrid Prebuilt TYYOJ deployment script.
#              Pulls prebuilt Rust OCI images from GHCR (zero Cargo compilation),
#              builds frontend/Node/docs/backup locally, verifies Postgres scram-sha-256 auth,
#              runs SQLx migrations & initial owner seeding, starts all 10 containers, and verifies health.
set -euo pipefail

TYYOJ_COMPACT_LOG="${TYYOJ_COMPACT_LOG:-0}"
SKIP_MIGRATE=0
FAST_MODE=0
PULL_IMAGES=1

for arg in "$@"; do
  case "$arg" in
    --quiet-log|--compact) TYYOJ_COMPACT_LOG=1 ;;
    --skip-migrate) SKIP_MIGRATE=1 ;;
    --fast) FAST_MODE=1 ;;
    --no-pull) PULL_IMAGES=0 ;;
    --pull) PULL_IMAGES=1 ;;
    -h|--help)
      cat <<'EOF'
Usage: deploy_prebuilt.sh [--skip-migrate] [--fast] [--no-pull] [--compact|--quiet-log]

Hybrid Prebuilt TYYOJ deploy (GHCR Rust images + local npm frontend/Node builds).
  --skip-migrate   Skip SQLx --migrate-only and --seed-only (fast UI/config redeploy).
  --fast           Reuse node_modules when package-lock.json SHA-256 matches and use layer cache.
  --no-pull        Use already-pulled GHCR Rust images without contacting ghcr.io.
  --compact        Condense verbose build/migration output logs.
EOF
      exit 0
      ;;
    *)
      echo "Unknown option: $arg" >&2
      exit 2
      ;;
  esac
done
export TYYOJ_COMPACT_LOG

_run_quietable() {
  local label="$1"
  shift
  if [[ "${TYYOJ_COMPACT_LOG:-0}" = "1" ]]; then
    local tmp_log rc=0
    tmp_log="$(mktemp "${TMPDIR:-/tmp}/tyyoj_prebuilt_XXXXXX.log")"
    "$@" >"$tmp_log" 2>&1 || rc=$?
    if [[ "$rc" -eq 0 ]]; then
      local lines
      lines="$(wc -l < "$tmp_log")"
      rm -f "$tmp_log"
      echo "[ok] ${label} (${lines} lines)"
    else
      echo "[FAIL] ${label} (rc=${rc})" >&2
      tail -n 60 "$tmp_log" >&2
      rm -f "$tmp_log"
      return "$rc"
    fi
  else
    "$@"
  fi
}

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
REPO_DIR="$(cd -- "$SCRIPT_DIR/.." && pwd)"
SOURCES_DIR="$REPO_DIR/sources"
RUNTIME_DIR="$REPO_DIR/runtime"
ENV_FILE="$REPO_DIR/.env.production"
COMPOSE_FILE="$REPO_DIR/podman-compose.prebuilt.yml"

bundle_stage=""
_cleanup_deploy_stage() {
  if [[ -n "${bundle_stage:-}" ]]; then
    rm -rf -- "$bundle_stage" 2>/dev/null || true
  fi
}
trap _cleanup_deploy_stage EXIT

source "$SCRIPT_DIR/maintenance_lock.sh"

# Guard: require & load .env.production
if [[ ! -f "$ENV_FILE" ]]; then
  echo "ERROR: $ENV_FILE not found. Copy .env.production.example or run ./scripts/install_prebuilt.sh." >&2
  exit 1
fi

eval "$(python3 - "$ENV_FILE" <<'PYEOF'
import pathlib, re, shlex, sys
for line in pathlib.Path(sys.argv[1]).read_text().splitlines():
    s = line.strip()
    if not s or s.startswith("#") or "=" not in s:
        continue
    k, v = s.split("=", 1)
    k = k.strip()
    if not re.fullmatch(r"[A-Za-z_][A-Za-z0-9_]*", k):
        continue
    v = v.strip()
    if len(v) >= 2 and ((v[0] == '"' and v[-1] == '"') or (v[0] == "'" and v[-1] == "'")):
        v = v[1:-1]
    print(f"export {k}={shlex.quote(v)}")
PYEOF
)"

export REDIS_PASSWORD="${REDIS_PASSWORD:-${TYYOJ_REDIS_PASSWORD:-}}"
export TYYOJ_REDIS_PASSWORD="${TYYOJ_REDIS_PASSWORD:-${REDIS_PASSWORD:-}}"
export TYYOJ_SESSION_SECRET="${TYYOJ_SESSION_SECRET:-${TYYOJ_JWT_SECRET:-}}"
export TYYOJ_BRIDGE_AUTH_KEY="${TYYOJ_BRIDGE_AUTH_KEY:-${TYYOJ_BRIDGE_SECRET:-}}"
export CAMO_KEY="${CAMO_KEY:-${TYYOJ_CAMO_KEY:-}}"
export INITIAL_OWNER_USERNAME="${INITIAL_OWNER_USERNAME:-${TYYOJ_OWNER_USERNAME:-}}"
export INITIAL_OWNER_EMAIL="${INITIAL_OWNER_EMAIL:-${TYYOJ_OWNER_EMAIL:-}}"
export INITIAL_OWNER_PASSWORD="${INITIAL_OWNER_PASSWORD:-${TYYOJ_OWNER_PASSWORD:-}}"
if [[ -z "${TYYOJ_PUBLIC_BASE_URL:-}" && -n "${TYYOJ_PUBLIC_DOMAIN:-}" ]]; then
  _scheme="${TYYOJ_PUBLIC_SCHEME:-}"
  if [[ -z "$_scheme" ]]; then
    case "${TYYOJ_PUBLIC_DOMAIN}" in
      localhost|localhost:*|127.0.0.1|127.0.0.1:*) _scheme="http" ;;
      *) _scheme="https" ;;
    esac
  fi
  export TYYOJ_PUBLIC_BASE_URL="${_scheme}://${TYYOJ_PUBLIC_DOMAIN}"
fi
if [[ -n "${TYYOJ_PUBLIC_BASE_URL:-}" ]]; then
  export TYYOJ_PUBLIC_URL="${TYYOJ_PUBLIC_URL:-$TYYOJ_PUBLIC_BASE_URL}"
  export MEDIA_BASE_URL="${MEDIA_BASE_URL:-$TYYOJ_PUBLIC_BASE_URL}"
fi

if [[ "${TYYOJ_ENV:-}" != "production" ]]; then
  echo "ERROR: TYYOJ_ENV must be 'production' in .env.production (got: '${TYYOJ_ENV:-unset}')." >&2
  exit 1
fi

_require_secret() {
  local name="$1" value="$2"
  if [[ -z "$value" || "$value" == *"REPLACE_WITH"* || "$value" == *"CHANGE_ME"* ]]; then
    echo "ERROR: $name is unset or still a placeholder in .env.production." >&2
    exit 1
  fi
}

_require_secret "TYYOJ_PG_PASSWORD"                "${TYYOJ_PG_PASSWORD:-}"
_require_secret "TYYOJ_SESSION_SECRET"             "${TYYOJ_SESSION_SECRET:-}"
_require_secret "TYYOJ_BRIDGE_AUTH_KEY"            "${TYYOJ_BRIDGE_AUTH_KEY:-}"
_require_secret "TYYOJ_INTERNAL_BROADCAST_SECRET"  "${TYYOJ_INTERNAL_BROADCAST_SECRET:-}"
_require_secret "IDE_RUNNER_SECRET"                "${IDE_RUNNER_SECRET:-}"
_require_secret "TYYOJ_CLOUDFLARED_ENCRYPTION_KEY" "${TYYOJ_CLOUDFLARED_ENCRYPTION_KEY:-}"
_require_secret "CAMO_KEY"                         "${CAMO_KEY:-}"

export TYYOJ_GHCR_OWNER="${TYYOJ_GHCR_OWNER:-toiyeuyuriiiiionlinejudge}"
export TYYOJ_HTTP_BIND="${TYYOJ_HTTP_BIND:-127.0.0.1}"
export TYYOJ_HTTP_PORT="${TYYOJ_HTTP_PORT:-7729}"
export TYYOJ_BRIDGE_BIND="${TYYOJ_BRIDGE_BIND:-127.0.0.1}"
export TYYOJ_BRIDGE_PORT="${TYYOJ_BRIDGE_PORT:-9999}"
SRC_REF="${TYYOJ_SRC_REF:-main}"

echo "=== TYYOJ PREBUILT DEPLOY (HTTP=${TYYOJ_HTTP_BIND}:${TYYOJ_HTTP_PORT}, BRIDGE=${TYYOJ_BRIDGE_BIND}:${TYYOJ_BRIDGE_PORT}, TAG=latest) ==="

# Host tool checks (explicitly NO Rust/Cargo required)
for cmd in git podman podman-compose node npm python3 curl; do
  command -v "$cmd" >/dev/null 2>&1 || { echo "ERROR: Required command missing: $cmd" >&2; exit 1; }
done

# Ensure lightweight HTTPS Node/Docs sources exist
mkdir -p -- "$SOURCES_DIR" "$RUNTIME_DIR"
for repo in tyyoj-frontend tyyoj-realtime tyyoj-media tyyoj-docs; do
  target="$SOURCES_DIR/$repo"
  if [[ ! -d "$target/.git" ]]; then
    echo "Cloning $repo ($SRC_REF) via HTTPS..."
    git clone --depth 1 --branch "$SRC_REF" "https://github.com/toiyeuyuriiiiionlinejudge/${repo}.git" "$target"
  fi
done

# Build frontend SPA locally via npm
bundle_stage="$(mktemp -d "$REPO_DIR/.deploy.XXXXXXXX")"
echo "Building frontend SPA bundle locally (sources/tyyoj-frontend)..."
_build_frontend_dist() (
  cd "$SOURCES_DIR/tyyoj-frontend" || return 1
  local lock_marker="node_modules/.tyyoj-lock.sha256"
  local cur_lock_sha=""
  if [[ -f "package-lock.json" ]]; then
    cur_lock_sha="$(sha256sum package-lock.json | awk '{print $1}')"
  fi
  if [[ "$FAST_MODE" -eq 1 && -d "node_modules" && -n "$cur_lock_sha" && -f "$lock_marker" ]] \
    && [[ "$(cat "$lock_marker" 2>/dev/null || true)" == "$cur_lock_sha" ]]; then
    echo "[fast] node_modules matches package-lock.json; skipping npm ci"
  else
    npm ci --include=dev || return 1
    if [[ -n "$cur_lock_sha" && -d "node_modules" ]]; then
      printf '%s\n' "$cur_lock_sha" > "$lock_marker"
    fi
  fi
  npm run build -- --outDir "$bundle_stage/dist"
)
_run_quietable "Local npm frontend build" _build_frontend_dist
chmod -R a+rX "$bundle_stage/dist"

# Rootless Podman socket, networks & named volumes
if [[ "$(id -u)" -eq 0 ]]; then
  systemctl enable --now podman.socket >/dev/null 2>&1 || true
  ACTIVE_PODMAN_SOCK="/run/podman/podman.sock"
else
  if [[ -z "${XDG_RUNTIME_DIR:-}" && -d "/run/user/$(id -u)" ]]; then
    export XDG_RUNTIME_DIR="/run/user/$(id -u)"
  fi
  if [[ -z "${DBUS_SESSION_BUS_ADDRESS:-}" && -n "${XDG_RUNTIME_DIR:-}" && -S "${XDG_RUNTIME_DIR}/bus" ]]; then
    export DBUS_SESSION_BUS_ADDRESS="unix:path=${XDG_RUNTIME_DIR}/bus"
  fi
  systemctl --user enable --now podman.socket >/dev/null 2>&1 || true
  ACTIVE_PODMAN_SOCK="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}/podman/podman.sock"
fi
export PODMAN_SOCK="${PODMAN_SOCK:-${TYYOJ_PODMAN_SOCK:-$ACTIVE_PODMAN_SOCK}}"
export TYYOJ_PODMAN_SOCK="${TYYOJ_PODMAN_SOCK:-$PODMAN_SOCK}"
export TYYOJ_BACKUP_HOST_DIR="${TYYOJ_BACKUP_HOST_DIR:-$HOME/backups/tyyoj}"
mkdir -p -- "$TYYOJ_BACKUP_HOST_DIR"
chmod 700 "$TYYOJ_BACKUP_HOST_DIR" 2>/dev/null || true
echo "[ok] Podman socket: $PODMAN_SOCK | Backup host dir: $TYYOJ_BACKUP_HOST_DIR"

podman network exists tyyoj-net-prod 2>/dev/null || podman network create tyyoj-net-prod >/dev/null
podman network exists tyyoj-ide-net 2>/dev/null || podman network create --internal tyyoj-ide-net >/dev/null
export CLOUDFLARED_NETWORK="${CLOUDFLARED_NETWORK:-tyyoj-net-prod}"
export TYYOJ_CLOUDFLARED_NETWORK="${TYYOJ_CLOUDFLARED_NETWORK:-$CLOUDFLARED_NETWORK}"
export TYYOJ_IDE_NETWORK="${TYYOJ_IDE_NETWORK:-tyyoj-ide-net}"
export TYYOJ_PROD_NETWORK="${TYYOJ_PROD_NETWORK:-tyyoj-net-prod}"
export TYYOJ_JUDGE_IMAGE="${TYYOJ_JUDGE_IMAGE:-localhost/tyyoj-judge:latest}"
export TYYOJ_IDE_RUNNER_IMAGE="${TYYOJ_IDE_RUNNER_IMAGE:-localhost/tyyoj-ide-runner:latest}"
export TYYOJ_HTTP_BIND="${TYYOJ_HTTP_BIND:-127.0.0.1}"
export TYYOJ_HTTP_PORT="${TYYOJ_HTTP_PORT:-7729}"
export TYYOJ_BRIDGE_BIND="${TYYOJ_BRIDGE_BIND:-127.0.0.1}"
export TYYOJ_BRIDGE_PORT="${TYYOJ_BRIDGE_PORT:-9999}"
export REDIS_PASSWORD="${REDIS_PASSWORD:-${TYYOJ_REDIS_PASSWORD:-}}"

for vol in pg_data redis_data problems_data media_data avatars_data cloudflared_data; do
  podman volume exists "tyyoj_${vol}" 2>/dev/null || podman volume create "tyyoj_${vol}" >/dev/null
done

# Pull prebuilt Rust images (GHCR :latest) & build local Node/Static/Backup
BACKEND_IMAGE="ghcr.io/${TYYOJ_GHCR_OWNER}/tyyoj-backend:latest"
JUDGE_IMAGE="ghcr.io/${TYYOJ_GHCR_OWNER}/tyyoj-judge:latest"
IDE_IMAGE="ghcr.io/${TYYOJ_GHCR_OWNER}/tyyoj-ide-runner:latest"

if [[ "$PULL_IMAGES" -eq 1 ]]; then
  echo "Pulling prebuilt Rust OCI images from GHCR (:latest)..."
  for img in "$BACKEND_IMAGE" "$JUDGE_IMAGE" "$IDE_IMAGE"; do
    _run_quietable "podman pull $img" podman pull "$img"
  done
else
  for img in "$BACKEND_IMAGE" "$JUDGE_IMAGE" "$IDE_IMAGE"; do
    podman image exists "$img" || { echo "ERROR: Image missing locally with --no-pull: $img" >&2; exit 1; }
  done
fi

# Keep localhost/tyyoj-judge:latest & localhost/tyyoj-ide-runner:latest tagged for dynamic worker spawning from Admin UI.
podman tag "$JUDGE_IMAGE" localhost/tyyoj-judge:latest
podman tag "$IDE_IMAGE" localhost/tyyoj-ide-runner:latest

# Extract baked /app/assets from prebuilt backend image for Nginx /media/logo.webp & sample PDF.
tmp_assets_cid=""
rm -rf -- "$RUNTIME_DIR/backend-assets.next"
mkdir -p -- "$RUNTIME_DIR/backend-assets.next"
tmp_assets_cid="$(podman create "$BACKEND_IMAGE" /bin/true)"
podman cp "${tmp_assets_cid}:/app/assets/." "$RUNTIME_DIR/backend-assets.next/"
podman rm -f "$tmp_assets_cid" >/dev/null
rm -rf -- "$RUNTIME_DIR/backend-assets"
mv "$RUNTIME_DIR/backend-assets.next" "$RUNTIME_DIR/backend-assets"
chmod -R a+rX "$RUNTIME_DIR/backend-assets"
echo "[ok] Extracted /app/assets from prebuilt tyyoj-backend image"

echo "Building local Node/Static/Backup container images (ZERO Rust compilation)..."
_run_quietable "podman build localhost/tyyoj-realtime:latest" \
  podman build -f "$REPO_DIR/podman/Containerfile.realtime" -t localhost/tyyoj-realtime:latest "$SOURCES_DIR/tyyoj-realtime"
_run_quietable "podman build localhost/tyyoj-media:latest" \
  podman build -f "$REPO_DIR/podman/Containerfile.media" -t localhost/tyyoj-media:latest "$SOURCES_DIR/tyyoj-media"
_run_quietable "podman build localhost/tyyoj-docs:latest" \
  podman build -f "$REPO_DIR/podman/Containerfile.docs" -t localhost/tyyoj-docs:latest "$SOURCES_DIR/tyyoj-docs"
_run_quietable "podman build localhost/tyyoj-backup:latest" \
  podman build -f "$REPO_DIR/podman/Containerfile.backup" -t localhost/tyyoj-backup:latest "$REPO_DIR"

# Start postgres + redis, sync role password & verify TCP scram auth
cd "$REPO_DIR"
echo "Starting postgres & redis..."
if podman container exists tyyoj-postgres-prod 2>/dev/null && podman container exists tyyoj-redis-prod 2>/dev/null; then
  podman start tyyoj-postgres-prod tyyoj-redis-prod >/dev/null 2>&1 || true
else
  podman-compose --env-file "$ENV_FILE" -f "$COMPOSE_FILE" up -d --no-build --no-recreate postgres redis
fi

echo "Waiting for tyyoj-postgres-prod..."
for i in $(seq 1 60); do
  if podman exec tyyoj-postgres-prod pg_isready -U tyyoj -d tyyoj -q 2>/dev/null; then
    echo "[ok] postgres healthy after ${i}s"
    break
  fi
  if [[ "$i" -eq 60 ]]; then
    echo "ERROR: tyyoj-postgres-prod did not become healthy within 60s" >&2
    exit 1
  fi
  sleep 1
done

printf '%s\n' "$TYYOJ_PG_PASSWORD" | podman exec -i tyyoj-postgres-prod sh -c '
  IFS= read -r pw
  psql -X -v ON_ERROR_STOP=1 -U tyyoj -d postgres -v pw="$pw" >/dev/null <<'\''SQL'\''
ALTER ROLE tyyoj WITH PASSWORD :'\''pw'\'';
SQL
' || { echo "ERROR: Failed to sync tyyoj PostgreSQL role password" >&2; exit 1; }

if ! podman exec -e PGPASSWORD="$TYYOJ_PG_PASSWORD" tyyoj-postgres-prod \
  psql -X -v ON_ERROR_STOP=1 -h 127.0.0.1 -U tyyoj -d tyyoj -Atc "SELECT 1" >/dev/null; then
  echo "ERROR: PostgreSQL TCP scram-sha-256 auth check failed (28P01 guard)" >&2
  exit 1
fi
echo "[ok] PostgreSQL role password synced and TCP scram-sha-256 auth verified"

mkdir -p -- "$RUNTIME_DIR/frontend-dist"
# Run SQLx migrations & initial owner/language seed
if [[ "$SKIP_MIGRATE" -eq 1 ]]; then
  echo "[ok] --skip-migrate set: skipping DB migrations and baseline seed"
else
  echo "Running PostgreSQL migrations via prebuilt tyyoj-backend..."
  _run_quietable "SQLx migrations" \
    podman-compose --env-file "$ENV_FILE" -f "$COMPOSE_FILE" run --rm --no-deps -T tyyoj-backend /app/tyyoj-backend --migrate-only </dev/null
  echo "[ok] Migrations complete"

  OWNER_BOOTSTRAPPED="$(podman exec tyyoj-postgres-prod psql -U tyyoj -d tyyoj -Atc \
    "SELECT CASE WHEN EXISTS(SELECT 1 FROM misc_config WHERE key='initial_owner_bootstrapped' AND value='true') OR EXISTS(SELECT 1 FROM users WHERE admin_tier='owner') THEN '1' ELSE '0' END;" 2>/dev/null || echo '0')"
  if [[ "$OWNER_BOOTSTRAPPED" != "1" ]]; then
    _require_secret "INITIAL_OWNER_USERNAME" "${INITIAL_OWNER_USERNAME:-}"
    _require_secret "INITIAL_OWNER_EMAIL"    "${INITIAL_OWNER_EMAIL:-}"
    _require_secret "INITIAL_OWNER_PASSWORD" "${INITIAL_OWNER_PASSWORD:-}"
    if [[ "${INITIAL_OWNER_PASSWORD}" == "admin" || ${#INITIAL_OWNER_PASSWORD} -lt 12 ]]; then
      echo "ERROR: INITIAL_OWNER_PASSWORD must be >= 12 characters and never 'admin'." >&2
      exit 1
    fi
  fi

  echo "Running production baseline seed..."
  _run_quietable "Baseline seed" \
    podman-compose --env-file "$ENV_FILE" -f "$COMPOSE_FILE" run --rm --no-deps -T tyyoj-backend /app/tyyoj-backend --seed-only </dev/null
  echo "[ok] Baseline seed complete"
fi

# Swap frontend bundle atomically & recreate core containers (preserve all managed Judge & IDE Runner containers)
prod_apps=(tyyoj-nginx-prod tyyoj-backup-prod tyyoj-backend-prod
           tyyoj-realtime-prod tyyoj-media-prod tyyoj-docs-prod)
for app in "${prod_apps[@]}"; do
  podman stop --ignore --time 30 "$app"
done

if [[ -d "$RUNTIME_DIR/frontend-dist" ]]; then
  mv "$RUNTIME_DIR/frontend-dist" "$bundle_stage/previous"
fi
mv "$bundle_stage/dist" "$RUNTIME_DIR/frontend-dist"

for app in "${prod_apps[@]}"; do
  podman rm --ignore "$app"
done

podman-compose --env-file "$ENV_FILE" -f "$COMPOSE_FILE" up -d --no-build --no-deps \
  tyyoj-backend tyyoj-realtime tyyoj-media tyyoj-docs tyyoj-backup nginx

http_port_actual="$(podman port tyyoj-nginx-prod 7729/tcp || true)"
bridge_port_actual="$(podman port tyyoj-backend-prod 9999/tcp || true)"
if [[ "$http_port_actual" != "${TYYOJ_HTTP_BIND}:${TYYOJ_HTTP_PORT}" || "$bridge_port_actual" != "${TYYOJ_BRIDGE_BIND}:${TYYOJ_BRIDGE_PORT}" ]]; then
  echo "ERROR: Unexpected published ports (HTTP=$http_port_actual, bridge=$bridge_port_actual)" >&2
  exit 1
fi

probe_host="$TYYOJ_HTTP_BIND"
if [[ "$probe_host" == "0.0.0.0" ]]; then probe_host="127.0.0.1"; fi
health_url="http://${probe_host}:${TYYOJ_HTTP_PORT}/api/v2/health"

echo "Waiting for health check at ${health_url}..."
for i in $(seq 1 90); do
  health_body="$(curl -sf "$health_url" 2>/dev/null || true)"
  if [[ -n "$health_body" ]] && python3 - "$health_body" <<'PYEOF'
import json, sys
try:
    data = json.loads(sys.argv[1])
except Exception:
    sys.exit(1)
ok = (
    data.get("status") == "ok"
    and data.get("environment") == "production"
    and data.get("database") == "up"
    and data.get("redis") == "up"
)
sys.exit(0 if ok else 1)
PYEOF
  then
    echo "[ok] TYYOJ prebuilt core stack healthy after ${i}s"
    break
  fi
  if [[ "$i" -eq 90 ]]; then
    echo "ERROR: Health check did not pass within 90s (${health_url})" >&2
    curl -s "$health_url" || true
    podman logs tyyoj-backend-prod 2>/dev/null | tail -25 || true
    podman logs tyyoj-nginx-prod 2>/dev/null | tail -25 || true
    exit 1
  fi
  sleep 1
done

for w in $(seq 1 25); do
  hb="$(curl -sf "$health_url" 2>/dev/null || true)"
  if [[ -n "$hb" ]] && python3 - "$hb" <<'PYEOF'
import json, sys
try:
    d = json.loads(sys.argv[1])
except Exception:
    sys.exit(1)
need_j = int(d.get("configured_judges", 0)) > 0 and int(d.get("online_judges", 0)) == 0
need_r = int(d.get("configured_ide_runners", 0)) > 0 and int(d.get("online_ide_runners", 0)) == 0
sys.exit(1 if (need_j or need_r) else 0)
PYEOF
  then
    echo "[ok] Managed workers reconciled: $(printf '%s' "$hb")"
    break
  fi
  sleep 1
done

for c in tyyoj-postgres-prod tyyoj-redis-prod tyyoj-backend-prod tyyoj-realtime-prod tyyoj-media-prod tyyoj-docs-prod tyyoj-backup-prod tyyoj-nginx-prod; do
  podman update --restart=unless-stopped "$c" >/dev/null 2>&1 || true
done

echo ""
podman ps --filter "name=tyyoj-" --format "table {{.Names}}\t{{.Status}}\t{{.Ports}}"
echo ""
echo "=== TYYOJ PREBUILT DEPLOYMENT COMPLETE ==="
echo "    Web UI:  http://${probe_host}:${TYYOJ_HTTP_PORT}/"
echo "    Docs:    http://${probe_host}:${TYYOJ_HTTP_PORT}/docs/"
echo "    Health:  ${health_url}"
