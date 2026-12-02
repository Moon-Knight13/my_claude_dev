#!/usr/bin/env bash
# install-crush.sh — Download and install Crush CLI (charmbracelet/crush).
#
# Installs to ~/.local/bin/ by default. Override with INSTALL_DIR.
# Part of epic #474 (RunPod failover design), story #477.
set -euo pipefail

INSTALL_DIR="${INSTALL_DIR:-$HOME/.local/bin}"
TMPDIR_BASE="${TMPDIR:-/tmp}"
WORK_DIR="$TMPDIR_BASE/crush-install-$$"

cleanup() { rm -rf "$WORK_DIR"; }
trap cleanup EXIT

main() {
    mkdir -p "$INSTALL_DIR" "$WORK_DIR"

    echo "Downloading latest Crush release..."
    gh release download \
        --repo charmbracelet/crush \
        --pattern '*Linux_x86_64*' \
        --dir "$WORK_DIR" \
        --skip-existing

    local tarball
    tarball=$(find "$WORK_DIR" -name 'crush_*_Linux_x86_64.tar.gz' | head -1)

    if [[ -z "$tarball" ]]; then
        echo "ERROR: No Linux x86_64 tarball found in release assets." >&2
        exit 1
    fi

    echo "Extracting..."
    tar xzf "$tarball" -C "$WORK_DIR"

    local binary
    binary=$(find "$WORK_DIR" -name crush -type f -executable | head -1)

    if [[ -z "$binary" ]]; then
        echo "ERROR: crush binary not found after extraction." >&2
        exit 1
    fi

    cp "$binary" "$INSTALL_DIR/crush"
    chmod +x "$INSTALL_DIR/crush"

    if ! "$INSTALL_DIR/crush" --version; then
        echo "ERROR: crush binary failed to run. Check dependencies." >&2
        exit 1
    fi

    echo "Crush installed to $INSTALL_DIR/crush"
}

main "$@"
