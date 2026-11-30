#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2025-2026 Eser KUBALI
# SPDX-License-Identifier: GPL-3.0-or-later
# lib/common.sh: install.sh's logging, bundled-script command, guide path and root check helpers

# Log a message to the console
log() {
  echo "=> $1" >&2
}

# Print how to run bundled script $1 from any directory: bash and its shell-escaped path
script_cmd() {
  printf 'bash %q' "$SCRIPT_DIR/$1"
}

# Print the path of guide docs/$1: beside the script in a checkout, else where the package installs it
doc_path() {
  local d="$SCRIPT_DIR/docs"
  [[ -d $d ]] || d=/usr/share/doc/lightxdm/docs
  printf '%s/%s' "$d" "$1"
}

# Check for root privileges
check_root() {
  if [[ $EUID -eq 0 ]]; then
    log "Do not run this script as root. Please run as a regular user."
    exit 1
  fi
  if ! command -v sudo >/dev/null; then
    log "sudo is required but not installed. Please install sudo and re-run."
    log "Install it as root, then re-run: su -c 'pacman -S sudo'"
    exit 1
  fi
}
