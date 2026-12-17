#!/usr/bin/env bash
# Script: update.sh
# Description: Root entrypoint for updating a Prebuilt TYYOJ deployment after `git pull`.
set -euo pipefail

REPO_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
exec "$REPO_DIR/scripts/update_prebuilt.sh" "$@"
