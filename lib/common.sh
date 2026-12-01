#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2025-2026 Eser KUBALI
# SPDX-License-Identifier: GPL-3.0-or-later
# lib/common.sh: Helpers for the lightXDM install and uninstall scripts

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

# Publish a complete edit or restore a backup at LOGIN_FILE. The installer passes sudo for
# access to the PAM directory. Uninstall also restores missing files and replaces dangling links.
publish_login_pam_file() (
  local action="$1" source_file="$2" target="$LOGIN_FILE" staged
  local elevate=("${@:3}")
  if [[ "$action" != restore || -e "$LOGIN_FILE" ]]; then
    IFS= read -r -d '' target < <("${elevate[@]}" readlink -ez -- "$LOGIN_FILE") || return 1
    "${elevate[@]}" test -f "$target" || return 1
  elif [[ "$target" != */* ]]; then
    target="./$target"
  fi
  staged="$("${elevate[@]}" mktemp -- "${target%/*}/.lightxdm-login.XXXXXX")" || return 1
  trap '"${elevate[@]}" rm -f -- "$staged"' EXIT
  if [[ "$action" == restore ]]; then
    "${elevate[@]}" cp -p -- "$source_file" "$staged" || return 1
  else
    "${elevate[@]}" tee -- "$staged" < "$source_file" > /dev/null || return 1
    "${elevate[@]}" cp --attributes-only --preserve=mode,ownership -- "$target" "$staged" || return 1
  fi
  "${elevate[@]}" mv -Tf -- "$staged" "$target" || return 1
  trap - EXIT
)
