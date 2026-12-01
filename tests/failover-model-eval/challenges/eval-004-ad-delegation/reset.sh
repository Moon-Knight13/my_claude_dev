#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
docker compose down --volumes --remove-orphans 2>/dev/null || true
docker compose up -d
echo "Challenge eval-004-ad-delegation reset complete."
