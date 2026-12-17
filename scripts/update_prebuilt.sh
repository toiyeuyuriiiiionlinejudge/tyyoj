#!/usr/bin/env bash
# Script: update_prebuilt.sh
# Description: Pulls latest Product repo, HTTPS Node/Docs sources, and GHCR Rust images,
#              takes a pre-upgrade safety backup (unless --no-backup), and runs deploy_prebuilt.sh.
set -euo pipefail

DO_BACKUP=1
DEPLOY_ARGS=()
for arg in "$@"; do
  case "$arg" in
    --no-backup) DO_BACKUP=0 ;;
    --skip-migrate|--fast|--compact|--quiet-log) DEPLOY_ARGS+=("$arg") ;;
    -h|--help)
      cat <<'EOF'
Usage: update_prebuilt.sh [--no-backup] [--fast] [--skip-migrate] [--compact]

Updates TYYOJ Product repo, HTTPS frontend/Node/docs sources, and prebuilt GHCR Rust images,
optionally runs a backup, and redeploys cleanly.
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

if [[ -f "$ENV_FILE" ]]; then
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
fi
SRC_REF="${TYYOJ_SRC_REF:-main}"

if [[ "$DO_BACKUP" -eq 1 ]] && podman container inspect --format '{{.State.Running}}' tyyoj-backup-prod 2>/dev/null | grep -qx true; then
  echo "Creating pre-update backup via tyyoj-backup-prod..."
  "$SCRIPT_DIR/backup_prebuilt.sh"
fi

echo "Updating Product repo (tyyoj)..."
git -C "$REPO_DIR" pull --ff-only origin main || true

mkdir -p -- "$SOURCES_DIR"
for repo in tyyoj-frontend tyyoj-realtime tyyoj-media tyyoj-docs; do
  target="$SOURCES_DIR/$repo"
  url="https://github.com/toiyeuyuriiiiionlinejudge/${repo}.git"
  if [[ -d "$target/.git" ]]; then
    echo "Updating sources/$repo ($SRC_REF)..."
    git -C "$target" fetch --depth 1 origin "$SRC_REF"
    git -C "$target" checkout -q FETCH_HEAD
  else
    git clone --depth 1 --branch "$SRC_REF" "$url" "$target"
  fi
done

exec "$SCRIPT_DIR/deploy_prebuilt.sh" --pull "${DEPLOY_ARGS[@]}"
