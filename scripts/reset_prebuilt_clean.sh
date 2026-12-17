#!/usr/bin/env bash
# Script: reset_prebuilt_clean.sh
# Description: Destructively wipes TYYOJ Product containers, volumes, networks, caches, and runtime dirs.
#              Requires explicit --yes-wipe-prod.
set -euo pipefail

CONFIRMED=0
for arg in "$@"; do
  case "$arg" in
    --yes-wipe-prod) CONFIRMED=1 ;;
    -h|--help)
      echo "Usage: reset_prebuilt_clean.sh --yes-wipe-prod"
      exit 0
      ;;
    *)
      echo "Unknown argument: $arg" >&2
      exit 2
      ;;
  esac
done

if [[ "$CONFIRMED" -ne 1 ]]; then
  echo "REFUSED: Pass --yes-wipe-prod explicitly to wipe TYYOJ Product state." >&2
  exit 2
fi

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
REPO_DIR="$(cd -- "$SCRIPT_DIR/.." && pwd)"

echo "=== TYYOJ PREBUILT CLEAN WIPE ($REPO_DIR) ==="
if command -v systemctl >/dev/null 2>&1; then
  systemctl --user stop tyyoj-stack.service 2>/dev/null || true
fi

if command -v podman >/dev/null 2>&1; then
  for c in tyyoj-nginx-prod tyyoj-backup-prod tyyoj-cloudflared tyyoj-judge-prod \
           tyyoj-backend-prod tyyoj-ide-runner-prod tyyoj-realtime-prod tyyoj-media-prod \
           tyyoj-docs-prod tyyoj-redis-prod tyyoj-postgres-prod; do
    if podman container exists "$c" 2>/dev/null; then
      podman stop --ignore --time 15 "$c" >/dev/null 2>&1 || true
      podman rm -f --ignore "$c" >/dev/null 2>&1 || true
    fi
  done
  while IFS= read -r orphan_j; do
    [[ -n "$orphan_j" ]] || continue
    podman stop --ignore --time 15 "$orphan_j" >/dev/null 2>&1 || true
    podman rm -f --ignore "$orphan_j" >/dev/null 2>&1 || true
  done < <(
    {
      podman ps -a --filter "label=tyyoj.managed=true" --format '{{.Names}}' 2>/dev/null || true
      podman ps -a --format '{{.Names}}' 2>/dev/null | grep -E '^tyyoj-(judge|ide-runner)-' || true
    } | sort -u
  )

  for v in pg_data redis_data problems_data media_data avatars_data cloudflared_data; do
    podman volume exists "tyyoj_${v}" 2>/dev/null && podman volume rm -f "tyyoj_${v}" >/dev/null 2>&1 || true
  done
  for n in tyyoj-net-prod tyyoj-ide-net; do
    podman network exists "$n" 2>/dev/null && podman network rm -f "$n" >/dev/null 2>&1 || true
  done
fi

rm -rf -- "$HOME/.cache/tyyoj" "$REPO_DIR/runtime" "$REPO_DIR/.deploy."* 2>/dev/null || true
echo "=== TYYOJ PREBUILT CLEAN WIPE COMPLETE ==="
