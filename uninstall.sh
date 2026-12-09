#!/usr/bin/env bash
set -euo pipefail

# uninstall.sh — removes video-tools from $PREFIX (default: $HOME/.local).

PROJECT_NAME="video-tools"
SCRIPTS=(video-converter tomp4 video-batch)

PREFIX="${PREFIX:-$HOME/.local}"
BIN_DIR="$PREFIX/bin"
SHARE_DIR="$PREFIX/share/$PROJECT_NAME"

info() { printf "[info] %s\n" "$*"; }

for name in "${SCRIPTS[@]}"; do
  if [ -L "$BIN_DIR/$name" ] || [ -f "$BIN_DIR/$name" ]; then
    info "Removing $BIN_DIR/$name"
    rm -f "$BIN_DIR/$name"
  fi
done

if [ -d "$SHARE_DIR" ]; then
  if [ -d "$SHARE_DIR/reports" ]; then
    # video-batch keeps its HTML reports here by default; those are yours.
    info "Removing $SHARE_DIR (keeping $SHARE_DIR/reports)"
    find "$SHARE_DIR" -mindepth 1 -maxdepth 1 ! -name reports -exec rm -rf {} +
  else
    info "Removing $SHARE_DIR"
    rm -rf "$SHARE_DIR"
  fi
fi

info "Left in place (delete by hand if you want): ~/.config/$PROJECT_NAME and ~/.local/state/$PROJECT_NAME"

info "Done."
