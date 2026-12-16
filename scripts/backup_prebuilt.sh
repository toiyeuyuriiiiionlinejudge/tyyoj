#!/usr/bin/env bash
# Script: backup_prebuilt.sh
# Description: Triggers an immediate atomic backup via the least-privilege tyyoj-backup-prod container.
set -euo pipefail

if [[ "$(podman container inspect --format '{{.State.Running}}' tyyoj-backup-prod 2>/dev/null || echo false)" != "true" ]]; then
  echo "ERROR: tyyoj-backup-prod must be running to execute container backup." >&2
  exit 1
fi

exec podman exec tyyoj-backup-prod /usr/local/bin/tyyoj-backup-now --now
