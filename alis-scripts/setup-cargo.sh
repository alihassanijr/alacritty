#!/usr/bin/env bash
set -euo pipefail

[ -f Cargo.toml ] && [ -d alacritty_terminal ] || { echo "error: run from repo root (tot)" >&2; exit 1; }

DIR="${1:-build/cargo}"
mkdir -p "$DIR"
DIR="$(cd "$DIR" && pwd)"

export CARGO_HOME="$DIR/cargo"
export RUSTUP_HOME="$DIR/rustup"

if [ ! -x "$CARGO_HOME/bin/cargo" ]; then
  curl --proto '=https' --tlsv1.2 -sSf https://sh.rustup.rs \
    | sh -s -- --no-modify-path --profile minimal -y
fi

cat > "$DIR/activate" <<EOF
export CARGO_HOME="$CARGO_HOME"
export RUSTUP_HOME="$RUSTUP_HOME"
export PATH="\$CARGO_HOME/bin:\$PATH"
EOF

echo "done. run: source $DIR/activate"
