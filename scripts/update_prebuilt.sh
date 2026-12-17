#!/usr/bin/env bash
# Script: update_prebuilt.sh
# Description: Non-destructively merges new .env.production variables, optionally pulls repos,
#              runs a pre-migration backup, calls deploy_prebuilt.sh (GHCR Rust + local npm),
#              verifies /api/v2/health, and prunes dangling Podman images.
set -euo pipefail

TAG_OVERRIDE=""
SAVE_TAG=0
PULL_SELF=0
PULL_SUBREPOS=1
PULL_IMAGES=1
DO_BACKUP=1
SKIP_MIGRATE=0
DO_PRUNE=1
DEPLOY_ARGS=()

usage() {
  cat <<'EOF'
Usage: ./update.sh [options]

Updates a Prebuilt TYYOJ deployment safely:
  1. Merges new keys from .env.production.example without touching existing secrets/values.
  2. Refreshes lightweight HTTPS frontend/Node/docs repos (unless --no-subrepo-pull).
  3. Runs an on-demand pre-migration backup via tyyoj-backup-prod (unless --skip-backup/--skip-migrate).
  4. Pulls prebuilt Rust GHCR images and redeploys local npm + container stack.
  5. Verifies /api/v2/health and prunes unused dangling Podman images (unless --no-prune).

Options:
  --tag <vX.Y.Z|latest>  Use a specific GHCR Rust image tag for this update
  --save-tag             Persist --tag cleanly into .env.production (requires --tag)
  --pull-self            Run `git pull --ff-only origin main` on this tyyoj repo first
  --no-subrepo-pull      Skip updating ./sources/{tyyoj-frontend,realtime,media,docs}
  --no-pull              Skip `podman pull` of GHCR Rust images
  --skip-backup          Skip pre-migration backup via tyyoj-backup-prod
  --no-backup            Alias for --skip-backup
  --skip-migrate         Skip SQLx --migrate-only & --seed-only (implies no migration needed)
  --fast                 Pass --fast (reuse node_modules & layer cache)
  --no-prune             Skip post-health `podman image prune -f`
  --compact              Condense build/migration output logs
  -h, --help             Show this help text
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --tag)
      [[ $# -ge 2 ]] || { echo "Missing value for --tag" >&2; exit 2; }
      TAG_OVERRIDE="$2"
      shift 2
      ;;
    --tag=*)
      TAG_OVERRIDE="${1#*=}"
      shift
      ;;
    --save-tag)
      SAVE_TAG=1
      shift
      ;;
    --pull-self)
      PULL_SELF=1
      shift
      ;;
    --no-subrepo-pull)
      PULL_SUBREPOS=0
      shift
      ;;
    --no-pull)
      PULL_IMAGES=0
      shift
      ;;
    --skip-backup|--no-backup)
      DO_BACKUP=0
      shift
      ;;
    --skip-migrate)
      SKIP_MIGRATE=1
      DEPLOY_ARGS+=("--skip-migrate")
      shift
      ;;
    --fast)
      DEPLOY_ARGS+=("--fast")
      shift
      ;;
    --no-prune)
      DO_PRUNE=0
      shift
      ;;
    --compact|--quiet-log)
      DEPLOY_ARGS+=("--compact")
      shift
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      echo "Unknown option: $1" >&2
      usage >&2
      exit 2
      ;;
  esac
done

if [[ "$SAVE_TAG" -eq 1 && -z "$TAG_OVERRIDE" ]]; then
  echo "ERROR: --save-tag requires --tag <tag>." >&2
  exit 2
fi

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
REPO_DIR="$(cd -- "$SCRIPT_DIR/.." && pwd)"
SOURCES_DIR="$REPO_DIR/sources"
ENV_FILE="$REPO_DIR/.env.production"
ENV_EXAMPLE="$REPO_DIR/.env.production.example"

if [[ ! -f "$ENV_FILE" ]]; then
  echo "ERROR: $ENV_FILE not found. Run ./scripts/install_prebuilt.sh or copy .env.production.example first." >&2
  exit 1
fi

source "$SCRIPT_DIR/maintenance_lock.sh"

if [[ "$PULL_SELF" -eq 1 ]]; then
  if [[ -n "$(git -C "$REPO_DIR" status --porcelain)" ]]; then
    echo "ERROR: $REPO_DIR has uncommitted changes; aborting --pull-self." >&2
    exit 1
  fi
  echo "Pulling latest Product repository (tyyoj)..."
  git -C "$REPO_DIR" pull --ff-only origin main
fi

MERGE_ARGS=("$ENV_EXAMPLE" "$ENV_FILE")
if [[ "$SAVE_TAG" -eq 1 && -n "$TAG_OVERRIDE" ]]; then
  MERGE_ARGS+=("--set" "TYYOJ_IMAGE_TAG=${TAG_OVERRIDE}")
fi
python3 "$SCRIPT_DIR/merge_env.py" "${MERGE_ARGS[@]}"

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

if [[ -n "$TAG_OVERRIDE" ]]; then
  export TYYOJ_IMAGE_TAG="$TAG_OVERRIDE"
fi
SRC_REF="${TYYOJ_SRC_REF:-main}"

if [[ "$PULL_SUBREPOS" -eq 1 ]]; then
  mkdir -p -- "$SOURCES_DIR"
  for repo in tyyoj-frontend tyyoj-realtime tyyoj-media tyyoj-docs; do
    target="$SOURCES_DIR/$repo"
    url="https://github.com/toiyeuyuriiiiionlinejudge/${repo}.git"
    if [[ -d "$target/.git" ]]; then
      echo "Refreshing sources/$repo ($SRC_REF)..."
      git -C "$target" fetch --depth 1 origin "$SRC_REF"
      git -C "$target" checkout -q FETCH_HEAD
    else
      echo "Cloning sources/$repo ($SRC_REF)..."
      git clone --depth 1 --branch "$SRC_REF" "$url" "$target"
    fi
  done
fi

if [[ "$DO_BACKUP" -eq 1 && "$SKIP_MIGRATE" -eq 0 ]] && podman container inspect --format '{{.State.Running}}' tyyoj-backup-prod 2>/dev/null | grep -qx true; then
  echo "Creating pre-migration safety backup via tyyoj-backup-prod..."
  podman exec tyyoj-backup-prod /usr/local/bin/tyyoj-backup-now
fi

PULL_FLAG="--pull"
if [[ "$PULL_IMAGES" -eq 0 ]]; then
  PULL_FLAG="--no-pull"
fi

"$SCRIPT_DIR/deploy_prebuilt.sh" "$PULL_FLAG" "${DEPLOY_ARGS[@]}"

if [[ "$DO_PRUNE" -eq 1 ]]; then
  echo "Pruning dangling Podman images..."
  podman image prune -f
fi

echo "[ok] TYYOJ prebuilt update complete."
