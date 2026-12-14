#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2025-2026 Eser KUBALI
# SPDX-License-Identifier: GPL-3.0-or-later
# lib/paths.sh: shared home/state path and permission guards

# Check parent directories of $1 top-down without following symlinks.
# When $2 == "state", also checks dir and state_root (${dir%/*}, e.g. $XDG_STATE_HOME).
# Returns 0 if safe, 1 if any checked parent is a symlink, 2 if any exists as a non-directory;
# on 1 or 2, PATH_ISSUE_AT names that parent.
_path_parent_issue() {
  local target="$1" kind="${2:-home}" home="${HOME%/}" dir="" parent="" rel_dir="" check="" seg=""
  PATH_ISSUE_AT=""
  [[ -n "$home" ]] || home="/"
  if [[ "$target" == */* ]]; then
    dir="${target%/*}"
    while [[ "$dir" == */ && "$dir" != "/" ]]; do
      dir="${dir%/}"
    done
    [[ -n "$dir" ]] || dir="/"
  else
    dir="."
  fi
  if [[ "$dir" != "$home" ]]; then
    if [[ "$home" == "/" && "$dir" == /* ]]; then
      rel_dir="${dir#/}"
    elif [[ "$dir" == "$home/"* ]]; then
      rel_dir="${dir#"$home"/}"
    fi
  fi
  if [[ -n "$rel_dir" ]]; then
    check="$home"
    while [[ -n "$rel_dir" ]]; do
      if [[ "$rel_dir" == */* ]]; then
        seg="${rel_dir%%/*}"
        rel_dir="${rel_dir#*/}"
      else
        seg="$rel_dir"
        rel_dir=""
      fi
      [[ -n "$seg" ]] || continue
      [[ "$check" == "/" ]] && check="/$seg" || check="$check/$seg"
      if [[ -L "$check" ]]; then
        PATH_ISSUE_AT="$check"
        return 1
      elif [[ -e "$check" && ! -d "$check" ]]; then
        PATH_ISSUE_AT="$check"
        return 2
      fi
    done
  fi
  if [[ "$kind" == "state" ]]; then
    if [[ "$dir" == */* ]]; then
      parent="${dir%/*}"
      while [[ "$parent" == */ && "$parent" != "/" ]]; do
        parent="${parent%/}"
      done
      [[ -n "$parent" ]] || parent="/"
    else
      parent="."
    fi
    if [[ -L "$parent" ]]; then
      PATH_ISSUE_AT="$parent"
      return 1
    elif [[ -e "$parent" && ! -d "$parent" ]]; then
      PATH_ISSUE_AT="$parent"
      return 2
    fi
    if [[ -L "$dir" ]]; then
      PATH_ISSUE_AT="$dir"
      return 1
    elif [[ -e "$dir" && ! -d "$dir" ]]; then
      PATH_ISSUE_AT="$dir"
      return 2
    fi
  fi
  return 0
}

home_target_parent_is_safe() {
  # An absolute XDG config directory can live outside HOME. Walk its parents from / in that case.
  if [[ "$1" == /* && "$1" == */autostart/lightxdm-gpg-agent-tty.desktop && "$1" != "${HOME%/}/"* ]]; then
    HOME=/ _path_parent_issue "$1" home
    return
  fi
  _path_parent_issue "$1" home
}

state_path_is_safe() {
  # An absolute XDG state directory can live outside HOME. Walk its parents from / in that case.
  if [[ "$1" == /* && "$1" != "${HOME%/}/"* ]]; then
    HOME=/ _path_parent_issue "$1" state
    return
  fi
  _path_parent_issue "$1" state
}

# Print target $1 relative to HOME. Callers join "$HOME/x" with HOME as it is, so HOME=/ or HOME=/home/u/
# gives //x or /home/u//x: strip HOME's trailing slashes, then the HOME prefix and every slash after it.
_home_relpath() {
  local target="$1" home="$HOME"
  while [[ "$home" == */ ]]; do
    home="${home%/}"
  done
  if [[ "$target" == "$home/"* ]]; then
    target="${target#"$home/"}"
    while [[ "$target" == /* ]]; do
      target="${target#/}"
    done
  fi
  printf '%s\n' "$target"
}

# Refuse home dotfile $1 when preserve_dotfile could not back it up: cp would block reading a FIFO and
# refuses a directory, an unreadable file cannot be compared or copied, and in a directory lightXDM
# cannot search or write it can neither back the file up, note its absence nor install it
# (check_dotfile_dir_writable). The dry-run previews call it too, so they stop where the live run does.
check_dotfile_copyable() {
  local target="$1"
  if [[ -e "$target" && ! -L "$target" && ! -f "$target" ]]; then
    log "ERROR: $target is not a regular file; move it aside, then re-run."
    return 1
  fi
  if [[ -f "$target" && ! -L "$target" && ! -r "$target" ]]; then
    perm_fix u+r "$target"
    log "Cannot read $target$PERM_OWNER to preserve it; fix permissions on $target${PERM_FIX:+ ($PERM_FIX)} and re-run."
    return 1
  fi
  check_dotfile_dir_writable "$target"
}

# Give the remedy for path $2, which the user needs mode $1 on, ready to paste (path and user shell-quoted):
# PERM_FIX is the command and PERM_ADVICE "fix with: <command>". When someone else owns the path, chmod
# alone fails: PERM_OWNER names the owner (" (owned by <owner>)"), and the command chowns the path back
# first only when it is no symlink (chown follows one) and lies below a $HOME the user owns (callers refuse
# symlinked directories there first). $HOME itself, a path outside it or a symlink gets no command (and
# PERM_ADVICE "fix permissions on <path>"), so a remedy never chowns / or /home; for $XDG_STATE_HOME or a
# directory above it, check_dotfile_dir_writable then points XDG_STATE_HOME elsewhere instead.
perm_fix() {
  local home="${HOME:-}" user owner=""
  home="${home%/}"
  PERM_FIX="" PERM_OWNER="" PERM_ADVICE="fix permissions on $2"
  if [[ -O "$2" ]]; then
    printf -v PERM_FIX 'chmod %s -- %q' "$1" "$2"
  else
    owner="$(stat -L -c %U -- "$2" 2>/dev/null)" || owner=""
    PERM_OWNER="${owner:+ (owned by $owner)}"
    user="$(desktop_user)" || user=""
    if [[ -n "$user" && ! -L "$2" && "$2" == "$home"/?* && -O "${home:-/}" ]]; then
      printf -v PERM_FIX 'sudo chown %q: -- %q && chmod %s -- %q' "$user" "$2" "$1" "$2"
    fi
  fi
  [[ -z "$PERM_FIX" ]] || PERM_ADVICE="fix with: $PERM_FIX"
}

# Refuse home dotfile $1 when the nearest existing directory at or above its parent is not searchable or
# not writable, so a run stops with this message instead of a raw shell error from the write. With $2 =
# search only searchability counts, for a caller that writes nothing but must see whether $1 is there.
# On failure PATH_ISSUE_AT names that directory, or the non-directory found in its place, and perm_fix's PERM_*
# its remedy. A state file whose directory at fault is $XDG_STATE_HOME or one above it, with no command to fix it
# (/, /var/lib, /root), gets no chmod of a system directory: the user points XDG_STATE_HOME at one they can write.
check_dotfile_dir_writable() {
  local dir="${1%/*}"
  [[ "$1" == */* ]] || dir="."
  while [[ "$dir" == */* && ! -e "$dir" && ! -L "$dir" ]]; do
    dir="${dir%/*}"
  done
  [[ -n "$dir" ]] || dir="/"
  # A relative path's missing first component lies in the current directory.
  [[ -e "$dir" || -L "$dir" ]] || dir=.
  # A file or a dangling symlink there cannot hold $1, and a chmod would only hide that.
  if [[ ! -d "$dir" ]]; then
    PATH_ISSUE_AT="$dir"
    log "$dir is not a directory; make it a real directory, then re-run."
    return 1
  fi
  if [[ ! -x "$dir" || ( "${2:-}" != search && ! -w "$dir" ) ]]; then
    # shellcheck disable=SC2034  # read by lib/choices.sh, lib/status.sh, lib/doctor.sh, lib/repair.sh and lib/shell-hooks.sh
    PATH_ISSUE_AT="$dir"
    perm_fix u+rwx "$dir"
    if [[ -z "$PERM_FIX" && -n "${XDG_STATE_HOME:-}" && "$1" == "$XDG_STATE_HOME"/lightxdm/* &&
      "$dir" != "${XDG_STATE_HOME%/}"/?* ]]; then
      PERM_ADVICE="point XDG_STATE_HOME at a directory you can write"
      log "Cannot search or write $dir$PERM_OWNER for $1; $PERM_ADVICE, then re-run."
    else
      log "Cannot search or write $dir$PERM_OWNER for $1; fix permissions on $dir${PERM_FIX:+ ($PERM_FIX)} and re-run."
    fi
    return 1
  fi
}

# Follow a $HOME whose path includes a symlink that root alone controls (home_link_is_trusted): HOME,
# and the ZDOTDIR, XDG_CONFIG_HOME, XDG_STATE_HOME, XDG_DATA_HOME and GNUPGHOME values that name it
# or lie under it, move to the real directory, so every path lightXDM uses, prints or records is the
# real one, as in uninstall.sh. Returns 0 when no link participates, and 1, changing nothing, when a
# link is not trusted.
follow_home_link() {
  local home="${HOME:-}" name value
  while [[ "$home" == */ ]]; do
    home="${home%/}"
  done
  [[ -n "$home" ]] || return 0
  home_link_is_trusted --if-linked "$home" "$EUID" || return 1
  [[ -n "$HOME_LINK_REAL" ]] || return 0
  # shellcheck disable=SC2034  # read by lib/gpg.sh and lib/verify-session.sh
  HOME_LINK_SESSION_HOME="$HOME" HOME_LINK_SESSION_GNUPGHOME="${GNUPGHOME-}"
  for name in ZDOTDIR XDG_CONFIG_HOME XDG_STATE_HOME XDG_DATA_HOME GNUPGHOME; do
    value="${!name-}"
    if [[ "$value" == "$home" || "$value" == "$home/"* ]]; then
      printf -v "$name" '%s' "$HOME_LINK_REAL${value#"$home"}"
    fi
  done
  HOME="$HOME_LINK_REAL"
}

# Say why follow_home_link refused $HOME. Check the destination on its own before recommending it.
home_link_refusal() {
  local user home="${HOME:-}" rel="resolves through a symlink to"
  if [[ ! -d "$HOME_LINK_REAL" ]]; then
    printf '%s\n' "$HOME"
    return 0
  fi
  while [[ "$home" == */ ]]; do
    home="${home%/}"
  done
  [[ ! -L "$home" ]] || rel="is a symlink to"
  printf '%s %s %s, and %s; lightXDM follows a home symlink only when root alone controls it. ' \
    "$HOME" "$rel" "$HOME_LINK_REAL" "$HOME_LINK_ISSUE"
  if [[ $EUID -ne 0 ]] && (home_link_is_trusted "$HOME_LINK_REAL" "$EUID") && user="$(desktop_user)"; then
    printf 'Fix that, or point HOME at the real directory: with %s logged out, run as root: usermod -d %q %q\n' "$user" "$HOME_LINK_REAL" "$user"
  else
    printf '%s\n' "Correct the account's home directory to one owned by that user with parent directories controlled by root."
  fi
}

# Refuse an unset or non-directory $HOME, and a symlinked one that root alone does not control, before
# lightXDM writes anything under it; a trusted home symlink is followed (follow_home_link), so lightXDM
# writes through no link that a non-root user could move, and uninstall.sh finds what it wrote.
check_home_dir_safe() {
  local home
  follow_home_link || {
    log "Refusing unsafe home directory: $(home_link_refusal)"
    return 1
  }
  home="${HOME:-}"
  while [[ "$home" == */ ]]; do
    home="${home%/}"
  done
  [[ -n "$home" ]] || home="/"
  if [[ -z "${HOME:-}" || -L "$home" || ! -d "$home" ]]; then
    log "Refusing unsafe home directory: ${HOME:-<unset>}"
    return 1
  fi
}

# Refuse an unsafe $HOME (check_home_dir_safe) and a symlinked or non-directory ~/.config or
# ~/.config/lightxdm, so a user session template is never written outside $HOME.
check_user_template_dirs() {
  local home
  check_home_dir_safe || return 1
  home="${HOME%/}"
  [[ -n "$home" ]] || home="/"
  if [[ -L "$home/.config" ]] || [[ -e "$home/.config" && ! -d "$home/.config" ]]; then
    log "Refusing unsafe directory path: $home/.config"
    return 1
  fi
  if [[ -L "$home/.config/lightxdm" ]] || [[ -e "$home/.config/lightxdm" && ! -d "$home/.config/lightxdm" ]]; then
    log "Refusing unsafe directory path: $home/.config/lightxdm"
    return 1
  fi
}

# Print a move to a sibling with suffix $2. GNU mv numbers earlier saves and -T treats a directory as the destination itself.
move_aside_cmd() {
  printf 'mv -T --backup=numbered -- %q %q' "$1" "$1$2"
}
