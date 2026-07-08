#!/usr/bin/env bash
set -euo pipefail

[ -f Cargo.toml ] && [ -d alacritty_terminal ] || { echo "error: run from repo root (tot)" >&2; exit 1; }

DIR="${1:-build/cargo}"
[ -f "$DIR/activate" ] || { echo "error: cargo not set up, run setup-cargo.sh first" >&2; exit 1; }

# shellcheck source=/dev/null
source "$DIR/activate"

command -v cargo >/dev/null || { echo "error: cargo not on PATH" >&2; exit 1; }
xcode-select -p >/dev/null 2>&1 || { echo "error: Xcode CLT missing, run: xcode-select --install" >&2; exit 1; }

cargo build --release
echo "binary: target/release/alacritty"
