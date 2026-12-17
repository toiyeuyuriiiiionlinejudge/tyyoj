#!/usr/bin/env bash
# Script: restore_prebuilt.sh
# Description: Verifies (--verify-only) or restores a TYYOJ timestamped backup directory cleanly.
set -euo pipefail
umask 077

verify_only=false
if [[ "${1:-}" == --verify-only ]]; then
  verify_only=true
  shift
fi
[[ $# == 1 ]] || { echo "Usage: $0 [--verify-only] <backup-directory>" >&2; exit 1; }
backup="$(realpath -e -- "$1")"
[[ -d "$backup" ]] || { echo "Expected a backup directory" >&2; exit 1; }

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
REPO_DIR="$(cd -- "$SCRIPT_DIR/.." && pwd)"
COMPOSE_FILE="$REPO_DIR/podman-compose.prebuilt.yml"
ENV_FILE="$REPO_DIR/.env.production"

apps=(problems_data media_data avatars_data cloudflared_data)
volumes=(pg_data redis_data "${apps[@]}")
dumps=("$backup"/tyyoj_db_*.dump)
[[ ${#dumps[@]} == 1 && "${dumps[0]##*/}" =~ ^tyyoj_db_([0-9]{8}_[0-9]{6})\.dump$ ]] || {
  echo "Expected one timestamped PostgreSQL dump" >&2
  exit 1
}
stamp="${BASH_REMATCH[1]}"
archive() { printf 'tyyoj_%s_%s.tar.zst' "$1" "$stamp"; }
files=("${dumps[0]##*/}")
for vol in "${volumes[@]}"; do files+=("$(archive "$vol")"); done
(
  cd -- "$backup"
  for file in SHA256SUMS "${files[@]}"; do
    [[ -s "$file" && ! -L "$file" ]] || { echo "Invalid or missing $file" >&2; exit 1; }
  done
  diff -u <(printf './%s\n' "${files[@]}" | sort) <(cut -c 67- SHA256SUMS | sort)
  sha256sum --check --strict SHA256SUMS
  for vol in "${volumes[@]}"; do
    zstd -dc "$(archive "$vol")" | tar -tf - >/dev/null
  done
)

restore_db() {
  podman exec -i "$1" pg_restore --exit-on-error --single-transaction \
    --no-owner --role=tyyoj -U tyyoj -d "$2" < "${dumps[0]}"
}

suffix="$(date +%Y%m%d_%H%M%S)_$$"
previous="tyyoj_before_$suffix"
stage=""
stage_database() {
  podman exec "$pg" createdb -U tyyoj -T template0 "tyyoj_restore_$suffix"
  stage="tyyoj_restore_$suffix"
  restore_db "$pg" "$stage"
  podman exec "$pg" psql -X -v ON_ERROR_STOP=1 -U tyyoj -d "$stage" \
    -c 'SELECT count(*) AS migrations FROM _sqlx_migrations WHERE success; SELECT count(*) AS users FROM users;'
}

switch_database() {
  podman exec -i "$pg" psql -X -v ON_ERROR_STOP=1 -U tyyoj -d postgres <<SQL
BEGIN;
SELECT pg_terminate_backend(pid) FROM pg_stat_activity WHERE datname = 'tyyoj';
ALTER DATABASE tyyoj RENAME TO $previous;
ALTER DATABASE $stage RENAME TO tyyoj;
COMMIT;
SQL
  stage=""
}

if "$verify_only"; then
  scratch=""
  pg=""
  cleanup_verify() {
    if [[ -n "$scratch" ]]; then podman volume rm "$scratch" >/dev/null; fi
    if [[ -n "$pg" ]]; then podman rm -f -v "$pg" >/dev/null; fi
  }
  trap cleanup_verify EXIT
  POSTGRES_PASSWORD="$(openssl rand -hex 32)"
  export POSTGRES_PASSWORD
  pg="$(podman run --network none -d -e POSTGRES_USER=tyyoj -e POSTGRES_DB=tyyoj \
    -e POSTGRES_PASSWORD docker.io/library/postgres:17-alpine)"
  unset POSTGRES_PASSWORD
  for i in {1..60}; do
    if podman exec "$pg" pg_isready -q -h 127.0.0.1 -U tyyoj -d tyyoj; then break; fi
    if (( i == 60 )); then echo "Temporary PostgreSQL unavailable" >&2; exit 1; fi
    sleep 1
  done
  stage_database
  for vol in "${volumes[@]}"; do
    scratch="$(podman volume create)"
    zstd -dc "$backup/$(archive "$vol")" | podman volume import "$scratch" -
    podman volume rm "$scratch" >/dev/null
    scratch=""
    echo "Test import passed for $vol"
  done
  switch_database
  podman exec "$pg" psql -X -v ON_ERROR_STOP=1 -U tyyoj -d tyyoj -c 'SELECT count(*) AS users FROM users;'
  echo "Backup verification complete (--verify-only)"
  exit 0
fi

[[ -f "$ENV_FILE" ]] || { echo "Missing .env.production" >&2; exit 1; }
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
export PODMAN_SOCK="${PODMAN_SOCK:-${TYYOJ_PODMAN_SOCK:-${XDG_RUNTIME_DIR:-/run/user/$(id -u)}/podman/podman.sock}}"
export TYYOJ_BACKUP_HOST_DIR="${TYYOJ_BACKUP_HOST_DIR:-$HOME/backups/tyyoj}"

source "$SCRIPT_DIR/maintenance_lock.sh"

for app in tyyoj-nginx-prod tyyoj-backup-prod tyyoj-judge-prod tyyoj-backend-prod tyyoj-ide-runner-prod tyyoj-realtime-prod tyyoj-media-prod tyyoj-docs-prod; do
  podman stop --ignore --time 30 "$app"
done
podman-compose --env-file "$ENV_FILE" -f "$COMPOSE_FILE" up -d postgres redis
pg=tyyoj-postgres-prod
for i in {1..60}; do
  if podman exec "$pg" pg_isready -q -h 127.0.0.1 -U tyyoj -d tyyoj; then break; fi
  if (( i == 60 )); then echo "PostgreSQL unavailable" >&2; exit 1; fi
  sleep 1
done
stage_database
for vol in "${apps[@]}"; do
  podman volume exists "tyyoj_$vol" || podman volume create "tyyoj_$vol" >/dev/null
  zstd -dc "$backup/$(archive "$vol")" | podman volume import "tyyoj_$vol" -
  echo "Restored volume tyyoj_$vol"
done
switch_database

printf '%s\n' "$TYYOJ_PG_PASSWORD" | podman exec -i "$pg" sh -c '
  IFS= read -r pw
  psql -X -v ON_ERROR_STOP=1 -U tyyoj -d postgres -v pw="$pw" >/dev/null <<'\''SQL'\''
ALTER ROLE tyyoj WITH PASSWORD :'\''pw'\'';
SQL
'
podman exec -e PGPASSWORD="$TYYOJ_PG_PASSWORD" "$pg" \
  psql -X -v ON_ERROR_STOP=1 -h 127.0.0.1 -U tyyoj -d tyyoj -Atc "SELECT 1" >/dev/null
echo "[ok] PostgreSQL role password synced and TCP auth verified after restore"

podman-compose --env-file "$ENV_FILE" -f "$COMPOSE_FILE" up -d --no-build --no-deps \
  tyyoj-ide-runner tyyoj-backend tyyoj-judge tyyoj-realtime tyyoj-media tyyoj-docs tyyoj-backup nginx
echo "Restore complete. Previous DB preserved as $previous."
