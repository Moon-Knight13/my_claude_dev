#!/usr/bin/env bash
# install-opencode.sh — Install Crush (successor to OpenCode) for RunPod failover.
#
# OpenCode (opencode-ai/opencode) was archived June 2025. The project moved to
# Charmbracelet Crush (charmbracelet/crush), which is actively maintained and
# has the same terminal-native agent UX plus native MCP support.
#
# Usage:
#   scripts/install-opencode.sh              # install latest
#   scripts/install-opencode.sh v0.104.0     # install specific version
#   scripts/install-opencode.sh --check      # verify existing install
set -euo pipefail

REPO="charmbracelet/crush"
INSTALL_DIR="${CRUSH_INSTALL_DIR:-$HOME/.local/bin}"
CONFIG_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/crush"
PROJECT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
VERSION="${1:-}"

info()  { echo ":: $*"; }
error() { echo "ERROR: $*" >&2; exit 1; }

check_install() {
    if ! command -v crush &>/dev/null; then
        echo "crush: not found in PATH"
        return 1
    fi
    local ver
    ver=$(crush --version 2>&1)
    echo "crush: $ver"
    echo "config: $CONFIG_DIR/crushrc"
    if [[ -f "$CONFIG_DIR/crushrc" ]]; then
        echo "crushrc: present"
    else
        echo "crushrc: missing"
    fi
    return 0
}

if [[ "${1:-}" == "--check" ]]; then
    check_install
    exit $?
fi

# Resolve version
if [[ -z "$VERSION" ]]; then
    info "Fetching latest release tag..."
    VERSION=$(gh release list --repo "$REPO" --limit 1 --json tagName --jq '.[0].tagName') \
        || error "Failed to query releases. Is gh CLI authenticated?"
    info "Latest: $VERSION"
fi

# Platform detection
ARCH=$(uname -m)
case "$ARCH" in
    x86_64)  ASSET_ARCH="x86_64" ;;
    aarch64) ASSET_ARCH="arm64" ;;
    *)       error "Unsupported architecture: $ARCH" ;;
esac

OS=$(uname -s)
case "$OS" in
    Linux)  ASSET_OS="Linux" ;;
    Darwin) ASSET_OS="Darwin" ;;
    *)      error "Unsupported OS: $OS" ;;
esac

ASSET_PATTERN="crush_${VERSION#v}_${ASSET_OS}_${ASSET_ARCH}.tar.gz"
info "Downloading $ASSET_PATTERN..."

TMPDIR=$(mktemp -d)
trap 'rm -rf "$TMPDIR"' EXIT

gh release download "$VERSION" \
    --repo "$REPO" \
    --pattern "$ASSET_PATTERN" \
    --dir "$TMPDIR" \
    || error "Download failed for $ASSET_PATTERN"

info "Extracting..."
tar xzf "$TMPDIR/$ASSET_PATTERN" -C "$TMPDIR"

# Find binary (may be in a subdirectory)
BINARY=$(find "$TMPDIR" -name crush -type f -executable | head -1)
[[ -n "$BINARY" ]] || error "Binary not found in archive"

info "Installing to $INSTALL_DIR/crush..."
mkdir -p "$INSTALL_DIR"
cp "$BINARY" "$INSTALL_DIR/crush"
chmod +x "$INSTALL_DIR/crush"

# Install shell completions if possible
COMP_DIR="$(dirname "$BINARY")/completions"
if [[ -d "$COMP_DIR" ]]; then
    if [[ -d "$HOME/.local/share/bash-completion/completions" ]]; then
        cp "$COMP_DIR/crush.bash" "$HOME/.local/share/bash-completion/completions/crush" 2>/dev/null || true
    fi
fi

# Create config if missing
mkdir -p "$CONFIG_DIR"
if [[ ! -f "$CONFIG_DIR/crushrc" ]]; then
    info "Creating base crushrc for RunPod failover..."
    cp "$PROJECT_DIR/config/crushrc.failover" "$CONFIG_DIR/crushrc"
    info "Config written to $CONFIG_DIR/crushrc"
else
    info "crushrc already exists, skipping config creation"
fi

# Verify
info "Verifying..."
if "$INSTALL_DIR/crush" --version &>/dev/null; then
    VER=$("$INSTALL_DIR/crush" --version 2>&1)
    info "Installed: $VER"
else
    error "crush binary failed verification"
fi

# Check PATH
if ! command -v crush &>/dev/null; then
    echo ""
    info "WARNING: $INSTALL_DIR is not in PATH."
    info "Add to ~/.bashrc:  export PATH=\"$INSTALL_DIR:\$PATH\""
fi

info "Done. Set RUNPOD_VLLM_BASE_URL and RUNPOD_API_KEY before launching."
