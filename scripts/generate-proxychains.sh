#!/usr/bin/env bash
# Wrapper: generate proxychains4.conf from engagement YAML socks_proxies[].
# Delegates to generate-proxychains.py — requires pyyaml.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

exec python3 "$SCRIPT_DIR/generate-proxychains.py" "$@"
