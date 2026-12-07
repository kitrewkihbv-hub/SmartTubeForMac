#!/usr/bin/env bash
# Never prints matched credential values. --history also checks reachable Git blobs.
set -euo pipefail
cd "$(git rev-parse --show-toplevel)"
exec python3 scripts/check-no-secrets.py "$@"
