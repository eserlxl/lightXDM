#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2025-2026 Eser KUBALI
# SPDX-License-Identifier: GPL-3.0-or-later
# lib/pam.sh: PAM keyring rules, backups and GNOME TTY1 session-type configuration

# Resolve $1 through symlinks and print the deepest existing (or symlink) component at or above its parent dir.
pam_resolve_probe_dir() {
  local resolved probe
  resolved="$(readlink -m -- "$1" 2>/dev/null || printf '%s\n' "$1")"
  set_parent_dir probe "$resolved"
  while [[ "$probe" != "/" && "$probe" != "." && ! -e "$probe" && ! -L "$probe" ]]; do
    set_parent_dir probe "$probe"
  done
  printf '%s\n' "$probe"
}

# True when inspecting $1 ($2 == 1 for strict state files, $2 == 2 for PAM backups allowing symlinked parent dirs) cannot be settled without sudo.
pam_path_needs_sudo() {
  local file="$1" no_symlink="${2:-0}" dir parent probe=""
  set_parent_dir dir "$file"
  set_parent_dir parent "$dir"
  if [[ ( $no_symlink -eq 1 && ( -L "$dir" || -L "$file" ) ) || ( $no_symlink -eq 2 && -L "$file" ) ]]; then
    return 1
  fi
  if [[ ( -e "$file" && ! -f "$file" ) || ( -e "$dir" && ! -d "$dir" ) ]] ||
    [[ -f "$file" && -r "$file" ]] ||
    [[ ! -e "$dir" && ! -L "$dir" && -x "$parent" ]]; then
    return 1
  fi
  if [[ -d "$dir" && -x "$dir" && ! -e "$file" ]]; then
    if [[ ! -L "$file" ]]; then
      return 1
    fi
    probe="$(pam_resolve_probe_dir "$file")"
    if [[ -d "$probe" && -x "$probe" ]]; then
      return 1
    fi
  elif [[ -L "$dir" && ! -e "$dir" ]]; then
    probe="$(pam_resolve_probe_dir "$file")"
    if [[ -d "$probe" && -x "$probe" ]]; then
      return 1
    fi
  fi
  return 0
}

# Validate $LOGIN_FILE, permitting valid symlinks to regular files and searchable symlinked dirs
# while rejecting broken symlinks or non-regular targets. Sets LOGIN_PATH_STATE (ok|needs-root|missing|invalid)
# and LOGIN_PATH_REASON when invalid. When preview=$1 is 0, probes root-restricted paths with sudo.
inspect_login_pam_path() {
  local preview="${1:-1}" probe login_dir
  LOGIN_PATH_STATE="ok"
  LOGIN_PATH_REASON=""

  if [[ -f "$LOGIN_FILE" ]]; then
    if [[ -r "$LOGIN_FILE" || $preview -eq 0 ]]; then
      return 0
    fi
    LOGIN_PATH_STATE="needs-root"
    return 0
  fi

  if [[ -e "$LOGIN_FILE" ]]; then
    LOGIN_PATH_STATE="invalid"
    LOGIN_PATH_REASON="$LOGIN_FILE is not a regular file"
    return 0
  fi

  probe="$(pam_resolve_probe_dir "$LOGIN_FILE")"
  if [[ -d "$probe" && ! -x "$probe" ]]; then
    if [[ $preview -eq 1 ]]; then
      LOGIN_PATH_STATE="needs-root"
      return 0
    fi
    if sudo test -f "$LOGIN_FILE"; then
      LOGIN_PATH_STATE="ok"
    elif sudo test -e "$LOGIN_FILE"; then
      LOGIN_PATH_STATE="invalid"
      LOGIN_PATH_REASON="$LOGIN_FILE is not a regular file"
    elif sudo test -L "$LOGIN_FILE"; then
      LOGIN_PATH_STATE="invalid"
      LOGIN_PATH_REASON="$LOGIN_FILE is a broken symlink"
    else
      LOGIN_PATH_STATE="missing"
    fi
    return 0
  fi

  set_parent_dir login_dir "$LOGIN_FILE"
  if [[ -e "$probe" && ! -d "$probe" ]]; then
    LOGIN_PATH_STATE="invalid"
    LOGIN_PATH_REASON="$login_dir is not a directory"
  elif [[ -L "$LOGIN_FILE" || -L "$probe" ]]; then
    LOGIN_PATH_STATE="invalid"
    LOGIN_PATH_REASON="$LOGIN_FILE is a broken symlink"
  elif [[ -L "$login_dir" ]]; then
    LOGIN_PATH_STATE="invalid"
    LOGIN_PATH_REASON="$login_dir is a broken symlink"
  else
    LOGIN_PATH_STATE="missing"
  fi
}

# Require the existing login stack before a live PAM change, including in a root-only PAM directory.
require_login_pam_file() {
  local LOGIN_PATH_STATE="" LOGIN_PATH_REASON=""
  inspect_login_pam_path 0
  case "$LOGIN_PATH_STATE" in
    ok) return 0 ;;
    invalid) log "ERROR: $LOGIN_PATH_REASON; lightXDM will not create it." ;;
    *)
      local backup="${LOGIN_FILE}.lightxdm.bak"
      log "ERROR: $LOGIN_FILE is missing; lightXDM will not create it."
      if [[ -f "$backup" && ! -L "$backup" ]] ||
        { [[ ! -e "$backup" && ! -L "$backup" ]] && pam_path_needs_sudo "$backup" 2 &&
          sudo test -f "$backup" && sudo test ! -L "$backup"; }; then
        log "Restore it from the backup first: sudo cp $backup $LOGIN_FILE"
      fi
      ;;
  esac
  return 1
}

# Print PAM file $1; use sudo only during a real run ($2 == 0) when $1 is not user-readable.
read_pam_file() {
  local file="$1" preview="${2:-0}"
  if [[ $preview -eq 1 && -n "${PAM_PREVIEW_LOGIN_SRC:-}" && "$file" == "$LOGIN_FILE" ]]; then
    file="$PAM_PREVIEW_LOGIN_SRC"
  fi
  if [[ -f "$file" && -r "$file" ]]; then
    cat -- "$file"
  elif [[ $preview -eq 0 ]] && pam_path_needs_sudo "$file" 0 && sudo test -f "$file"; then
    sudo cat -- "$file"
  else
    return 1
  fi
}

# Print the GNOME auth line of an earlier release when the login file text $1 has it. The line takes the module's success
# after a wrong password as an answer (KWallet's module gives none).
old_gnome_auth_line() {
  local line
  for line in "${LIGHTXDM_KEYRING_LINES[@]}"; do
    if [[ "$line" == auth*pam_gnome_keyring.so* && "$line" != "$PAM_GNOME_KEYRING_AUTH" ]] && grep -Fxq -- "$line" <<<"$1"; then
      printf '%s\n' "$line"
      return 0
    fi
  done
  return 1
}

# For a run that leaves the login settings alone. A setup by lightXDM 1.1.0 or older has no owner record, so its first
# update is such a run, and would otherwise end without a word about the line.
warn_old_gnome_auth_line() {
  local line
  line="$(old_gnome_auth_line "$(read_pam_file "$LOGIN_FILE" 1)")" || return 0
  log "WARNING: $LOGIN_FILE has a keyring line of an older lightXDM ($line), which accepts a wrong password when no other rule decides. This run does not change that file; the machine login owner replaces the line with: $(script_cmd install.sh --update)"
}

# Check the login file (or its readable copy in $2) for authentication independent of the keyring hooks.
# Return 1 for a missing authentication rule and 2 for a read failure.
check_login_pam_auth() (
  local preview="$1" file="${2:-$LOGIN_FILE}" problem
  set -o pipefail
  if ! problem="$(read_pam_file "$file" "$preview" | pam_auth_stack_problem)"; then
    if [[ $preview -eq 1 ]]; then
      printf '  unknown (needs root)\n'
    else
      log "ERROR: Could not read $LOGIN_FILE."
    fi
    return 2
  fi
  [[ -n "$problem" ]] || return 0
  if [[ $preview -eq 1 ]]; then
    printf '  %s (installation would stop)\n' "$problem"
  else
    log "ERROR: $LOGIN_FILE is $problem; lightXDM will not add lines to it."
    if [[ -f "${LOGIN_FILE}.lightxdm.bak" && ! -L "${LOGIN_FILE}.lightxdm.bak" ]]; then
      log "Restore it from the backup first: sudo cp ${LOGIN_FILE}.lightxdm.bak $LOGIN_FILE"
    fi
  fi
  return 1
)

# The hook opens only system PAM files and modules, even when one names a path through a link.
pam_probe_path() {
  local path="$1" probe
  if [[ -n "${pam_probe_home:-}" ]]; then
    IFS= read -r -d '' path < <(readlink -ez -- "$path") || return 1
    [[ "$path" != "$pam_probe_home" && "$path" != "${pam_probe_home%/}/"* ]] || return 1
    if [[ $EUID -eq 0 ]]; then
      probe="$path"
      while [[ -n "$probe" ]]; do
        root_controls_owner_path "$probe" || return 1
        probe="${probe%/*}"
      done
    fi
  fi
  printf '%s\0' "$path"
}

# Walk the selected login rules in place. NUL separators keep file names and controls intact.
# An unresolved include is emitted with its directive as control and the target as module. The controls { and } stand
# around the rules of a substack.
walk_pam_login_rules() (
  local login_dir=. vendor_dir="${PAM_VENDOR_DIR:-${SESSION_ROOT:-}/usr/lib/pam.d}"
  local -A visited=()
  [[ "$LOGIN_FILE" != */* ]] || login_dir="${LOGIN_FILE%/*}"

  _walk_pam_file() {
    local file="$1" filter="$2" depth="$3" path type control module target resolved
    local key="$filter:$file"
    (( depth <= 10 )) && [[ -z "${visited[$key]-}" ]] || return 0
    visited["$key"]=1
    IFS= read -r -d '' path < <(pam_probe_path "$file") || return 0
    while IFS= read -r -d '' type && IFS= read -r -d '' control && IFS= read -r -d '' module; do
      [[ "$type" == @include || -z "$filter" || "$type" == "$filter" ]] || continue
      case "$control" in
        include | substack | @include)
          target="$module"
          if [[ "$target" == /* ]]; then
            resolved="$target"
          else
            resolved="$login_dir/$target"
            if [[ ! -e "$resolved" ]]; then
              if [[ "$walk_filter" == auth ]]; then
                [[ "$target" == */* || -L "$resolved" ]] || resolved="$vendor_dir/$target"
              elif ! pam_path_needs_sudo "$resolved"; then
                resolved="$vendor_dir/$target"
              fi
            fi
          fi
          if [[ ! -e "$resolved" ]] && ! pam_path_needs_sudo "$resolved"; then
            printf '%s\0' "$file" "$type" "$control" "$target"
          else
            [[ "$type" != @include ]] || type="$filter"
            [[ "$control" != substack ]] || printf '%s\0' "$file" "$type" '{' ''
            _walk_pam_file "$resolved" "$type" "$((depth + 1))"
            [[ "$control" != substack ]] || printf '%s\0' "$file" "$type" '}' ''
          fi
          ;;
        *) printf '%s\0' "$file" "$type" "$control" "$module" ;;
      esac
    done < <(read_pam_file "$path" 1 2>/dev/null | pam_rules_awk '
      parse_rule() {
        if (type == "@include") control = type
        printf "%s%c%s%c%s%c", type, 0, control, 0, (target == "" ? path : target), 0
      }
    ' -v walk=1)
    # The password-less query historically visits each auth file only once.
    if [[ "$walk_filter" != auth ]]; then
      visited["$key"]=""
    fi
    return 0
  }

  local walk_filter="${1:-}"
  _walk_pam_file "$LOGIN_FILE" "$walk_filter" 0
)

# Set $1 to what the PAM control $2 does after the return value $3: ok, done, bad, die, ignore, reset or the number of
# rules to jump over. As in libpam only the words without brackets may have capitals, and what cannot be read is bad.
pam_control_action() {
  local -n _pam_action="$1"
  local _pam_control="$2" _pam_own="" _pam_default=bad
  local _pam_pair='^[[:space:]]*([a-z_0-9]+)[[:space:]]*=[[:space:]]*([a-z_0-9]+)([[:space:]]+|$)'
  _pam_action=bad
  case "${_pam_control,,}" in
    required) _pam_control='[success=ok]' ;;
    requisite) _pam_control='[success=ok default=die]' ;;
    sufficient) _pam_control='[success=done default=ignore]' ;;
    \[*\]) ;;
    *) _pam_control='[success=ok default=ignore]' ;;
  esac
  _pam_control="${_pam_control:1:-1}"
  while [[ "$_pam_control" =~ $_pam_pair ]]; do
    case "${BASH_REMATCH[1]}" in
      "$3") _pam_own="${BASH_REMATCH[2]}" ;;
      default) _pam_default="${BASH_REMATCH[2]}" ;;
    esac
    _pam_control="${_pam_control:${#BASH_REMATCH[0]}}"
  done
  [[ -n "${_pam_control//[[:space:]]/}" ]] || _pam_action="${_pam_own:-$_pam_default}"
}

# Print the rules that every login runs, as walk_pam_login_rules does. A result of a rule can end the stack or jump
# forward, and then the rules after it, or those that it jumps over, are not certain.
pam_certain_login_rules() {
  local LC_ALL=C file type control module action="" left
  local -A uncertain=()
  local -a outside=()
  while IFS= read -r -d '' file && IFS= read -r -d '' type &&
    IFS= read -r -d '' control && IFS= read -r -d '' module; do
    left="${uncertain[$type]:-0}"
    # What ends or jumps inside a substack stays inside, and a jump over a substack counts it as one rule.
    if [[ "$control" == '{' ]]; then
      outside+=("$left")
      uncertain["$type"]=$((left ? 1000000 : 0))
      continue
    elif [[ "$control" == '}' ]]; then
      left="${outside[-1]}"
      unset 'outside[-1]'
      uncertain["$type"]=$((left ? left - 1 : 0))
      continue
    fi
    if [[ $left -gt 0 ]]; then
      left=$((left - 1))
    else
      printf '%s\0' "$file" "$type" "$control" "$module"
    fi
    [[ "${control,,}" != sufficient ]] || control='success=done'
    while [[ "$control" =~ =[[:space:]]*(done|[0-9]{1,7})(.*) ]]; do
      action="${BASH_REMATCH[1]/done/1000000}"
      control="${BASH_REMATCH[2]}"
      ((10#$action <= left)) || left=$((10#$action))
    done
    uncertain["$type"]=$left
  done < <(walk_pam_login_rules)
}

# Print the first sufficient or success=done/jump password-less rule before the keyring.
# With --appended, the end of the login stack counts as a keyring rule.
pam_passwordless_auth_before_keyring() {
  local LC_ALL=C file type control module candidate="" success_action=""
  while IFS= read -r -d '' file && IFS= read -r -d '' type &&
    IFS= read -r -d '' control && IFS= read -r -d '' module; do
    [[ "$control" != @(include|substack|@include) ]] || continue
    module="${module##*/}"
    case "$module" in
      pam_gnome_keyring.so | pam_kwallet5.so)
        [[ -n "$candidate" ]] || return 1
        printf '%s\n' "$candidate"
        return 0
        ;;
      pam_fprintd.so | pam_u2f.so | pam_howdy.so)
        [[ -z "$candidate" ]] || continue
        pam_control_action success_action "$control" success
        if [[ "$success_action" == "done" ]] ||
          { [[ "$success_action" =~ ^[0-9]+$ ]] && (( 10#$success_action > 0 )); }; then
          candidate="$file: $module ($control)"
        fi
        ;;
    esac
  done < <(walk_pam_login_rules auth)
  [[ "${1:-}" == --appended && -n "$candidate" ]] || return 1
  printf '%s\n' "$candidate"
}

# Probe only definite failures. Inaccessible files and inconclusive loader output can be normal.
pam_login_problems() {
  local LC_ALL=C file type control module path probe deps detail action=""
  local missing_library=$'(^|\n)[ \t]*([^ \t\n]+)[ \t]+=>[ \t]+not found([ \t]*\n|[ \t]*$)'
  local -A module_problem=() reported=()
  while IFS= read -r -d '' file && IFS= read -r -d '' type &&
    IFS= read -r -d '' control && IFS= read -r -d '' module; do
    if [[ "$control" == @(include|substack|@include) ]]; then
      printf -v detail '%q includes %q, which is missing.' "$file" "$module"
    else
      pam_control_action action "$control" module_unknown
      [[ "$action" == @(bad|die) ]] || continue
      case "$module" in
        *'$'*) continue ;;
        /*) path="$module" ;;
        *) path="${SESSION_ROOT:-}/usr/lib/security/$module" ;;
      esac
      if [[ -z "${module_problem[$path]+x}" ]]; then
        module_problem["$path"]=""
        if [[ ! -e "$path" ]] && ! pam_path_needs_sudo "$path"; then
          module_problem["$path"]="which is not installed."
        elif [[ -f "$path" && -r "$path" ]] &&
          IFS= read -r -d '' probe < <(pam_probe_path "$path") &&
          deps="$(timeout -k 1 2 ldd -- "$probe" 2>/dev/null)" && [[ "$deps" =~ $missing_library ]]; then
          printf -v detail 'which needs the missing library %q.' "${BASH_REMATCH[2]}"
          module_problem["$path"]="$detail"
        fi
      fi
      [[ -n "${module_problem[$path]}" ]] || continue
      printf -v detail '%q needs the module %q, %s' "$file" "$module" "${module_problem[$path]}"
    fi
    if [[ -z "${reported[$detail]+x}" ]]; then
      printf '%s\n' "$detail"
      reported["$detail"]=1
    fi
  done < <(pam_certain_login_rules)
}

# A known account with an empty passwd shell field uses /bin/sh.
pam_login_shell_problem() {
  local LC_ALL=C shell="${1:-/bin/sh}" shells="${SESSION_ROOT:-}/etc/shells"
  local path file type control module action="" rc=0
  if [[ ! -f "$shell" || ! -x "$shell" ]]; then
    printf 'The login shell %q is missing or not executable.\n' "$shell"
    return 0
  fi
  if [[ -f "$shells" && -r "$shells" ]] && IFS= read -r -d '' path < <(pam_probe_path "$shells"); then
    grep -Fxq -- "$shell" "$path" || rc=$?
    [[ $rc -eq 1 ]] || return 0
  elif [[ -e "$shells" ]] || pam_path_needs_sudo "$shells"; then
    return 0
  fi
  while IFS= read -r -d '' file && IFS= read -r -d '' type &&
    IFS= read -r -d '' control && IFS= read -r -d '' module; do
    [[ "$type" == @(auth|account) && "${module##*/}" == pam_shells.so ]] || continue
    pam_control_action action "$control" auth_err
    if [[ "$action" == @(bad|die) ]]; then
      printf 'The login shell %q is not listed in %q, which %q checks with pam_shells.so.\n' "$shell" "$shells" "$file"
      return 0
    fi
  done < <(pam_certain_login_rules)
}

# Print regular non-symlink PAM backup or state file $1; use sudo only during a real run ($2 == 0).
read_pam_state_file() {
  local file="$1" preview="${2:-0}" dir
  set_parent_dir dir "$file"
  if [[ -L "$dir" || -L "$file" ]]; then
    return 1
  fi
  if [[ -f "$file" && -r "$file" ]]; then
    cat -- "$file"
  elif [[ $preview -eq 0 ]] && pam_path_needs_sudo "$file" 1 &&
    ! sudo test -L "$dir" && ! sudo test -L "$file" && sudo test -f "$file"; then
    sudo cat -- "$file"
  else
    return 1
  fi
}

# Print regular non-symlink PAM backup file $1 (permitting symlinked PAM parent dirs); use sudo only when $2 == 0.
read_pam_backup_file() {
  local file="$1" preview="${2:-0}"
  if [[ -L "$file" ]]; then
    return 1
  fi
  if [[ -f "$file" && -r "$file" ]]; then
    cat -- "$file"
  elif [[ $preview -eq 0 ]] && pam_path_needs_sudo "$file" 2 &&
    ! sudo test -L "$file" && sudo test -f "$file"; then
    sudo cat -- "$file"
  else
    return 1
  fi
}

# Back up $LOGIN_FILE to ${LOGIN_FILE}.lightxdm.bak once before editing it, replacing any
# symlink backup (even inside a root-only or symlinked PAM directory) without clobbering a real backup.
# --check verifies the backup the install will reuse without creating, adopting or replacing one.
backup_login_pam_file() (
  local backup="${LOGIN_FILE}.lightxdm.bak" action="${1:-create}" staged
  if [[ "$action" == --check ]]; then
    local legacy
    legacy="$(legacy_pam_backup_candidate 0)" || return 1
    backup="${legacy:-$backup}"
  fi
  if [[ -L "$backup" ]] || { pam_path_needs_sudo "$backup" 2 && sudo test -L "$backup"; }; then
    [[ "$action" != --check ]] || return 0
    sudo rm -f -- "$backup" || return 1
  fi
  if [[ -e "$backup" ]] || { pam_path_needs_sudo "$backup" 2 && sudo test -e "$backup"; }; then
    read_pam_backup_file "$backup" 0 >/dev/null && return 0
    log "ERROR: $backup must be a readable regular file before changing $LOGIN_FILE."
    return 1
  fi
  [[ "$action" != --check ]] || return 0

  log "Backing up $LOGIN_FILE to $backup"
  [[ "$backup" == */* ]] || backup="./$backup"
  staged="$(sudo mktemp -- "${backup%/*}/.lightxdm-login.XXXXXX")" || return 1
  trap 'sudo rm -f -- "$staged"' EXIT
  sudo cp -p -- "$LOGIN_FILE" "$staged" || return 1
  sudo mv -Tn -- "$staged" "$backup" || return 1
  # mv -n can report success when another writer has already claimed the backup name.
  sudo test ! -e "$staged" || { log "ERROR: Could not publish $backup."; return 1; }
  trap - EXIT
)

# Create the state directory when requested ($2 == 1), or make an existing one searchable.
ensure_safe_state_dir() {
  local target="$1" create="${2:-0}" dir parent_dir
  check_state_file_parents "$target" 1 || return 1
  IFS= read -r -d '' dir < <(dirname -z -- "$target") || return 1
  IFS= read -r -d '' parent_dir < <(dirname -z -- "$dir") || return 1
  if [[ -d "$dir" ]] || { [[ ! -x "$parent_dir" ]] && sudo test -d "$dir"; }; then
    if [[ ! -x "$dir" ]] && { [[ -x "$parent_dir" ]] || ! sudo test -x "$dir"; }; then
      sudo chmod 755 -- "$dir" || return 1
    fi
  elif [[ $create -eq 1 ]]; then
    sudo install -d -m755 -- "$dir" || return 1
  fi
}

# Publish stdin as root-owned state file $1, mode 0644: create its directory when missing (as install -D did), stage beside it and rename over it, so a failed write never truncates $1.
publish_pam_state_file() (
  local dest="$1" dir staged
  ensure_safe_state_dir "$dest" 1 || return 1
  IFS= read -r -d '' dir < <(dirname -z -- "$dest") || return 1
  staged="$(sudo mktemp -- "$dir/.lightxdm-state.XXXXXX")" || return 1
  trap 'sudo rm -f -- "$staged"' EXIT
  sudo install -Tm644 /dev/stdin "$staged" || return 1
  sudo mv -Tf -- "$staged" "$dest" || return 1
  trap - EXIT
)

# Installs before 2026-11-03 backed up to .lightxde.bak.<epoch>; adopt the oldest one as the
# original so a re-install does not back up a login file that already holds old keyring lines.
legacy_pam_backup_candidate() {
  local preview="${1:-0}" backup_file="${LOGIN_FILE}.lightxdm.bak" old_backup epoch oldest_epoch="" login_content login_dir=""
  if [[ -e "$backup_file" || -L "$backup_file" ]] ||
    { [[ $preview -eq 0 ]] && pam_path_needs_sudo "$backup_file" 2 && { sudo test -e "$backup_file" || sudo test -L "$backup_file"; }; }; then
    return 0
  fi
  # Without old keyring lines in the login file, an uninstall already restored the original;
  # a newer leftover backup may hold keyring lines and must not become the original.
  login_content="$(read_pam_file "$LOGIN_FILE" "$preview")" || return 1
  local line rc=0
  local -a grep_patterns=()
  for line in "${LIGHTXDM_KEYRING_LINES[@]}"; do
    [[ -z "$line" ]] || grep_patterns+=(-e "$line")
  done
  [[ ${#grep_patterns[@]} -gt 0 ]] || return 0
  grep -Fxq "${grep_patterns[@]}" <<<"$login_content" || rc=$?
  if [[ $rc -eq 1 ]]; then
    return 0
  elif [[ $rc -ne 0 ]]; then
    log "ERROR: Could not inspect $LOGIN_FILE for lightXDM keyring lines."
    return 1
  fi
  set_parent_dir login_dir "$LOGIN_FILE"
  local candidates=()
  if [[ -r "$login_dir" && -x "$login_dir" ]]; then
    for old_backup in "${LOGIN_FILE}".lightxde.bak.*; do
      if [[ -f "$old_backup" && ! -L "$old_backup" ]]; then
        candidates+=("$old_backup")
      fi
    done
  elif [[ $preview -eq 0 ]]; then
    # shellcheck disable=SC2016  # expanded by the inner root shell after globbing the restricted dir
    mapfile -t candidates < <(sudo sh -c 'for f in "$1".lightxde.bak.*; do [ -f "$f" ] && [ ! -L "$f" ] && printf "%s\n" "$f"; done' _ "$LOGIN_FILE" 2>/dev/null || true)
  fi
  for old_backup in "${candidates[@]}"; do
    epoch="${old_backup##*.lightxde.bak.}"
    if [[ "$epoch" =~ ^[0-9]+$ ]] && { [[ -z "$oldest_epoch" ]] || ((10#$epoch < 10#$oldest_epoch)); }; then
      oldest_epoch="$epoch"
    fi
  done
  if [[ -n "$oldest_epoch" ]]; then
    printf '%s\n' "${LOGIN_FILE}.lightxde.bak.${oldest_epoch}"
  fi
}

adopt_legacy_pam_backup() {
  local old_backup
  old_backup="$(legacy_pam_backup_candidate 0)" || return 1
  if [[ -n "$old_backup" ]]; then
    log "Using $old_backup as the original $LOGIN_FILE backup."
    sudo mv -- "$old_backup" "${LOGIN_FILE}.lightxdm.bak" || return 1
    if [[ -r "$LOGIN_FILE" && ! -r "${LOGIN_FILE}.lightxdm.bak" ]]; then
      sudo chmod --reference="$LOGIN_FILE" -- "${LOGIN_FILE}.lightxdm.bak" || return 1
    fi
  fi
}

# Print only the keyring rules missing from the current login stack; the lines in $4 (one per line)
# do not count, because configure_pam removes them first.
pam_lines_to_add() {
  local module="$1" auth_line="$2" session_line="$3" removed="${4:-}" preview="${5:-0}"
  local login_content stack removed_line rc
  local -a exclude_args=() add_lines=()
  login_content="$(read_pam_file "$LOGIN_FILE" "$preview")" || return 1
  while IFS= read -r removed_line || [[ -n "$removed_line" ]]; do
    [[ -z "$removed_line" ]] || exclude_args+=(-e "$removed_line")
  done <<<"$removed"
  if [[ ${#exclude_args[@]} -gt 0 ]]; then
    rc=0
    stack="$(grep -Fvx "${exclude_args[@]}" <<<"$login_content")" || rc=$?
    if [[ $rc -ne 0 && $rc -ne 1 ]]; then
      log "ERROR: Could not filter removed keyring lines from $LOGIN_FILE."
      return 1
    fi
  else
    stack="$login_content"
  fi
  rc=0
  pam_has_keyring_rule "$module" auth <<<"$stack" || rc=$?
  if [[ $rc -eq 1 ]]; then
    add_lines+=("$auth_line")
  elif [[ $rc -ne 0 ]]; then
    log "ERROR: Could not inspect $LOGIN_FILE for $module auth rules."
    return 1
  fi
  rc=0
  pam_has_keyring_rule "$module" session <<<"$stack" || rc=$?
  if [[ $rc -eq 1 ]]; then
    add_lines+=("$session_line")
  elif [[ $rc -ne 0 ]]; then
    log "ERROR: Could not inspect $LOGIN_FILE for $module session rules."
    return 1
  fi
  [[ ${#add_lines[@]} -eq 0 ]] || printf '%s\n' "${add_lines[@]}"
}

# Print the lightXDM keyring lines to remove: each line lightXDM ever appended that the login file
# has, the original backup lacks, and the chosen backend ($1 auth, $2 session line) no longer uses.
pam_lines_to_remove() {
  local keep_auth="$1" keep_session="$2" preview="${3:-0}" backup_file="${LOGIN_FILE}.lightxdm.bak"
  local line module="" login_content backup_content rc
  local -a remove_lines=()
  # backup_login_pam_file replaces a symlink before editing, so it supplies no removal history.
  if [[ -L "$backup_file" ]] ||
    { [[ $preview -eq 0 && ! -e "$backup_file" ]] && pam_path_needs_sudo "$backup_file" 2 && sudo test -L "$backup_file"; }; then
    return 0
  fi
  if [[ ! -e "$backup_file" ]] &&
    { [[ $preview -ne 0 ]] || ! pam_path_needs_sudo "$backup_file" 2 || ! sudo test -e "$backup_file"; }; then
    backup_file="$(legacy_pam_backup_candidate "$preview")" || return 1
  fi
  [[ -n "$backup_file" ]] || return 0
  if ! backup_content="$(read_pam_backup_file "$backup_file" "$preview" 2>/dev/null)"; then
    log "ERROR: Could not read $backup_file."
    return 1
  fi
  login_content="$(read_pam_file "$LOGIN_FILE" "$preview")" || return 1
  [[ ! "$keep_auth" =~ (pam_[[:alnum:]_]+\.so) ]] || module="${BASH_REMATCH[1]}"
  for line in "${LIGHTXDM_KEYRING_LINES[@]}"; do
    # --update refreshes only an older form of the backend's own lines: the other backend's lines are
    # the user's, since only an explicit install switches desktops.
    if [[ "${UPDATE_RUN:-0}" == 1 && "$line" != *" $module"* ]]; then
      continue
    fi
    if [[ "$line" == "$keep_auth" || "$line" == "$keep_session" ]]; then
      continue
    fi
    rc=0
    grep -Fxq -- "$line" <<<"$login_content" || rc=$?
    if [[ $rc -eq 1 ]]; then
      continue
    elif [[ $rc -ne 0 ]]; then
      log "ERROR: Could not inspect $LOGIN_FILE for lightXDM keyring lines."
      return 1
    fi
    rc=0
    grep -Fxq -- "$line" <<<"$backup_content" || rc=$?
    if [[ $rc -eq 0 ]]; then
      continue
    elif [[ $rc -eq 1 ]]; then
      remove_lines+=("$line")
    else
      log "ERROR: Could not inspect $backup_file for lightXDM keyring lines."
      return 1
    fi
  done
  [[ ${#remove_lines[@]} -eq 0 ]] || printf '%s\n' "${remove_lines[@]}"
}

# Print the fixed keyring backend for a built-in desktop id, returning 1 for custom ids.
builtin_de_keyring_backend() {
  case "${1:-}" in
    plasma) printf 'kwallet\n' ;;
    gnome | xfce | lxqt | lxde | mate | cinnamon | budgie | i3) printf 'gnome\n' ;;
    *) return 1 ;;
  esac
}

# Format `--pam-only --de <id> [--keyring <backend>]` for remediation hints, keeping built-ins
# free of --keyring while preserving the backend for custom desktop ids. For a second account: gnome_pam_restore_cmd.
pam_restore_hint() {
  local de="${1:-}" backend="${2:-}" target_de="" hint=""
  if [[ "${MACHINE_OWNER_STATUS_CALLER:-}" == secondary ]]; then
    gnome_pam_restore_cmd
    return
  fi
  if [[ -n "$de" ]]; then
    target_de="$de"
  elif [[ "$backend" == kwallet ]]; then
    target_de="plasma"
  elif [[ ( -z "$backend" || "$backend" == gnome ) && -e "$GNOME_SESSION_TYPE_DEST" ]]; then
    # Many desktops use gnome-keyring; only GNOME's session-type conf proves the desktop is GNOME.
    target_de="gnome"
  else
    target_de="<id>"
  fi
  hint="--pam-only --de $target_de"
  if [[ -n "$de" && -n "$backend" ]] && ! builtin_de_keyring_backend "$de" >/dev/null 2>&1; then
    hint+=" --keyring $backend"
  elif [[ ( -n "$de" || "$target_de" == gnome ) && -z "$backend" ]]; then
    hint+=" --no-keyring"
  fi
  printf '%s\n' "$hint"
}

# Print " --no-keyring" when keyring unlock is off: a hinted command without it would switch keyring unlock on. For a second
# account the shared files alone tell, and without a login file the record: its own choice is not the owner's.
keyring_off_opt() {
  # shellcheck disable=SC2034  # scoped for read_install_choices in lib/choices.sh
  local SAVED_CHOICES_DE="" SAVED_CHOICES_NO_PACKAGES="" SAVED_CHOICES_PACKAGES="" SAVED_CHOICES_KEYRING="" SAVED_CHOICES_NO_KEYRING=""
  local second=0
  [[ "${MACHINE_OWNER_STATUS_CALLER:-}" != secondary ]] || second=1
  [[ $second -eq 1 ]] || read_install_choices || true
  if [[ "$SAVED_CHOICES_NO_KEYRING" == 1 ]] || keyring_unlock_removed ||
    { [[ $second -eq 1 && ! -f "$LOGIN_FILE" ]] && keyring_record_absent; }; then
    printf ' --no-keyring'
  fi
}

# Keep the desktop id and its keyring policy in GNOME session-type repair hints. The owner runs what a second account
# (inspect_machine_owner_status) is told, so no desktop is named there: the owner's saved one decides.
gnome_pam_restore_cmd() {
  local de_arg=" --de ${1:-gnome}"
  [[ "${MACHINE_OWNER_STATUS_CALLER:-}" != secondary ]] || de_arg=""
  printf '%s\n' "--pam-only$de_arg$(keyring_off_opt)"
}

# Options of the takeover preview that --status and --doctor name for a waiting .pacnew. $1 is " --de <id>" while no
# desktop is saved, because the command stops without one. The owner, who runs it for a second account, has one saved, and
# the takeover keeps keyring unlock off by itself.
take_pacnew_preview_opts() {
  if [[ "${MACHINE_OWNER_STATUS_CALLER:-}" == secondary ]]; then
    printf '%s\n' "--pam-only --take-pacnew --dry-run"
    return
  fi
  printf '%s\n' "--pam-only --take-pacnew${1:-}$(keyring_off_opt) --dry-run"
}

pam_write_failed() {
  log "ERROR: could not update $LOGIN_FILE."
}

# Apply the backend switch in one edit, including the separator after an unterminated last line.
write_keyring_pam_lines() (
  local removals="$1" additions="$2" line tmp last
  local pam_sed=(-e '')
  while IFS= read -r line; do
    [[ -n "$line" ]] || continue
    line="${line//./\\.}"
    pam_sed+=(-e "/^${line//\[/\\[}\$/d")
  done <<<"$removals"
  tmp="$(mktemp)" || return 1
  trap 'rm -f -- "$tmp"' EXIT
  # shellcheck disable=SC2024  # the temporary output file belongs to the calling user
  sudo sed "${pam_sed[@]}" -- "$LOGIN_FILE" > "$tmp" || return 1
  if [[ -n "$additions" ]]; then
    last="$(tail -c 1 -- "$tmp")" || return 1
    if [[ -n "$last" ]]; then
      printf '\n' >> "$tmp" || return 1
    fi
    printf '%s\n' "$additions" >> "$tmp" || return 1
  fi
  publish_login_pam_file edit "$tmp" sudo
)

# Resolve the keyring rules once for both planning and applying a backend change.
select_keyring_pam_rules() {
  backend="$(builtin_de_keyring_backend "$1")" || backend="${2:-gnome}"
  if [[ "$backend" == kwallet ]]; then
    module="pam_kwallet5.so"
    auth_line="$PAM_KWALLET_AUTH"
    session_line="$PAM_KWALLET_SESSION"
  else
    backend=gnome
    module="pam_gnome_keyring.so"
    auth_line="$PAM_GNOME_KEYRING_AUTH"
    session_line="$PAM_GNOME_KEYRING_SESSION"
  fi
}

plan_keyring_pam_edits() {
  local preview="$1"
  removals=""
  additions=""
  removals="$(pam_lines_to_remove "$auth_line" "$session_line" "$preview")" || return 1
  additions="$(pam_lines_to_add "$module" "$auth_line" "$session_line" "$removals" "$preview")" || {
    removals=""
    additions=""
    return 1
  }
}

# Configure PAM for KWallet/GNOME Keyring auto-unlock, or preview the missing lines.
configure_pam() {
  local de preview="${2:-0}" keyring="${3:-gnome}" warn_autologin="${4:-1}"
  de=$1
  # A verified password command takes precedence over an earlier autologin drop-in.
  [[ "${tty1_reason:-}" != "Note: ExecStart is set in "* ]] || warn_autologin=0

  if [[ $preview -eq 1 ]]; then
    printf 'PAM keyring: %s\n' "$LOGIN_FILE"
    local LOGIN_PATH_STATE="" LOGIN_PATH_REASON=""
    inspect_login_pam_path 1
    case "$LOGIN_PATH_STATE" in
      ok) ;;
      missing)
        printf '  missing (installation would stop)\n'
        return 0
        ;;
      invalid)
        log "ERROR: $LOGIN_PATH_REASON; lightXDM will not create it."
        return 1
        ;;
      needs-root)
        printf '  unknown (needs root)\n'
        local autologin_note=""
        if [[ $warn_autologin -eq 1 ]] && check_active_autologin_dropin autologin_note; then
          printf '  note: TTY1 autologin is %s\n' "$autologin_note"
        fi
        return 0
        ;;
    esac
  else
    log "Configuring PAM for $de..."
    require_login_pam_file || return 1
  fi
  check_login_pam_auth "$preview" || {
    [[ $? -eq 1 && $preview -eq 1 ]] && return 0
    return 1
  }
  local module auth_line session_line backend
  select_keyring_pam_rules "$de" "$keyring"

  if [[ $preview -eq 1 ]]; then
    local additions="" removals removal preview_backup="${LOGIN_FILE}.lightxdm.bak"
    if [[ ! -e "$preview_backup" && ! -L "$preview_backup" ]]; then
      preview_backup="$(legacy_pam_backup_candidate 1)" || return 1
    fi
    if [[ -n "$preview_backup" && -f "$preview_backup" && ! -L "$preview_backup" && ! -r "$preview_backup" ]]; then
      printf '  removals: unknown (needs root)\n  additions: unknown (needs root)\n'
    else
      plan_keyring_pam_edits 1 || return 1
      while IFS= read -r removal; do
        [[ -n "$removal" ]] && printf '  remove: %s\n' "$removal"
      done <<<"$removals"
      printf '%s\n' "${additions:-  no lines to add (already configured)}"
    fi
    printf '  record: %s (%s)\n' "$PAM_KEYRING_STATE" "$backend"
    if [[ -n "$additions" ]]; then
      prepare_login_base_record 1 || return 1
      if [[ -n "${UPDATE_LOGIN_SUM:-}" ]]; then
        printf '  record: %s (the version the .pacnew merge brought)\n' "$PAM_LOGIN_BASE_STATE"
      fi
    fi
    if [[ "${PREVIEW_INSTALLS_PACKAGES:-0}" != 1 && ! -e "${SESSION_ROOT:-}/usr/lib/security/$module" ]]; then
      local module_package=gnome-keyring
      [[ "$module" == pam_kwallet5.so ]] && module_package=kwallet-pam
      printf '  note: %s is not installed (/usr/lib/security/%s); install %s or the keyring will not unlock at login\n' "$module" "$module" "$module_package"
    fi
    local passwordless_hit=""
    if [[ $'\n'"$additions"$'\n' == *$'\n'"$auth_line"$'\n'* ]]; then
      passwordless_hit="$(pam_passwordless_auth_before_keyring --appended)" || passwordless_hit=""
    else
      passwordless_hit="$(pam_passwordless_auth_before_keyring)" || passwordless_hit=""
    fi
    if [[ -n "$passwordless_hit" ]]; then
      printf '  note: %s can finish TTY1 login before %s gets the password; type the password at TTY1 to unlock it\n' "$passwordless_hit" "$module"
    fi
    local autologin_note=""
    if [[ $warn_autologin -eq 1 ]] && check_active_autologin_dropin autologin_note; then
      printf '  note: TTY1 autologin is %s\n' "$autologin_note"
    fi
    return 0
  fi
  if [[ "${UPDATE_RUN:-0}" == 1 && "${UPDATE_RESTORE_PAM:-0}" != 1 && ! -r "$LOGIN_FILE" ]]; then
    local deferred_missing deferred_record="" deferred_login
    deferred_record="$(read_pam_state_file "$PAM_KEYRING_STATE" 0 2>/dev/null)" || deferred_record=""
    deferred_missing="$(pam_lines_to_add "$module" "$auth_line" "$session_line" "" 0)" || return 1
    if [[ -n "$deferred_missing" ]]; then
      deferred_login="$(read_pam_file "$LOGIN_FILE" 0)" || return 1
      local deferred_has_rule=0 deferred_rc=0
      if [[ "$deferred_record" != gnome && "$deferred_record" != kwallet ]]; then
        pam_has_keyring_rule "$module" <<<"$deferred_login" || deferred_rc=$?
        if [[ $deferred_rc -eq 0 ]]; then
          deferred_has_rule=1
        elif [[ $deferred_rc -ne 1 ]]; then
          log "ERROR: Could not inspect $LOGIN_FILE for $module rules."
          return 1
        fi
      fi
      if [[ "$deferred_record" == gnome || "$deferred_record" == kwallet || $deferred_has_rule -eq 1 ]]; then
        local deferred_hint
        deferred_hint="$(pam_restore_hint "$de" "$backend")"
        log "Some or all of lightXDM's $backend keyring lines are not in $LOGIN_FILE (removed or commented out), which has your own edits, so --update leaves it alone. Add them back with $(script_cmd install.sh) $deferred_hint, or turn keyring unlock off with $(script_cmd uninstall.sh) --keyring-only."
      fi
      return 0
    fi
  fi
  ensure_safe_state_dir "$PAM_KEYRING_STATE" || return 1
  if [[ -n "${UPDATE_LOGIN_SUM:-}" ]]; then
    ensure_safe_state_dir "$PAM_LOGIN_BASE_STATE" || return 1
  fi
  local package
  if [[ "$module" == "pam_kwallet5.so" ]]; then
    package="kwallet-pam"
  else
    package="gnome-keyring"
  fi
  if [[ ! -e "${SESSION_ROOT:-}/usr/lib/security/$module" ]]; then
    log "WARNING: $module is not installed (/usr/lib/security/$module); install $package or the keyring will not unlock at login."
  fi

  local removals additions stale_line
  plan_keyring_pam_edits 0 || return 1
  adopt_legacy_pam_backup || return 1
  if [[ -n "$additions" ]]; then
    prepare_login_base_record 0 || return 1
  fi
  if [[ -n "$removals" || -n "$additions" ]]; then
    backup_login_pam_file || return 1
    write_keyring_pam_lines "$removals" "$additions" || { pam_write_failed; return 1; }
    while IFS= read -r stale_line; do
      [[ -z "$stale_line" ]] || log "Removed '$stale_line' from $LOGIN_FILE."
    done <<<"$removals"
  fi
  if [[ -n "$additions" ]]; then
    log "Configured $module in $LOGIN_FILE."
    record_login_base || return 1
  else
    log "PAM configuration for $module already exists. Skipping."
  fi
  # --update reads this record to tell keyring lines a .pacnew merge dropped from lines removed on purpose.
  if [[ ! -f "$PAM_KEYRING_STATE" || -L "$PAM_KEYRING_STATE" || ! -r "$PAM_KEYRING_STATE" ||
    "$(stat -c %a -- "$PAM_KEYRING_STATE" 2>/dev/null)" != 644 ||
    "$(cat -- "$PAM_KEYRING_STATE" 2>/dev/null)" != "$backend" ]]; then
    printf '%s\n' "$backend" | publish_pam_state_file "$PAM_KEYRING_STATE" || return 1
    update_note "Renewed $PAM_KEYRING_STATE"
  fi

  local passwordless_hit=""
  if [[ $'\n'"$additions"$'\n' == *$'\n'"$auth_line"$'\n'* ]]; then
    passwordless_hit="$(pam_passwordless_auth_before_keyring --appended)" || passwordless_hit=""
  else
    passwordless_hit="$(pam_passwordless_auth_before_keyring)" || passwordless_hit=""
  fi
  if [[ -n "$passwordless_hit" ]]; then
    log "WARNING: $passwordless_hit can finish TTY1 login before $module gets the password; type the password at TTY1 to unlock it."
  fi

  # Autologin passes no password, so keyring unlock cannot work alongside it.
  [[ $warn_autologin -eq 1 ]] || return 0
  local drop_in
  for drop_in in "$AUTOLOGIN_DROPIN_DIR"/*.conf; do
    if dropin_enables_autologin "$drop_in"; then
      # enable-autologin.sh --disable removes only its own drop-ins; a foreign one is removed by hand.
      local disable_cmd
      disable_cmd="$(script_cmd enable-autologin.sh) --disable"
      case "${drop_in##*/}" in
        lightxdm-autologin.conf) ;;
        override.conf) is_legacy_autologin_override "$drop_in" || disable_cmd="sudo rm $(printf '%q' "$drop_in") && sudo systemctl daemon-reload" ;;
        *) disable_cmd="sudo rm $(printf '%q' "$drop_in") && sudo systemctl daemon-reload" ;;
      esac
      log "WARNING: TTY1 autologin is enabled ($drop_in); it cannot unlock the keyring. Disable it with '$disable_cmd', or keep autologin and remove the keyring lines with '$(script_cmd uninstall.sh) --keyring-only'."
      # shellcheck disable=SC2034  # install_main's local, read only in install.sh
      autologin_active=1
      break
    fi
  done
}

# Inspect active TTY1 autologin drop-ins through enable-autologin.sh --status and format a
# remediation note for --preflight and --dry-run keyring previews. Returns 0 when an active
# autologin drop-in is found (writing the note to $1 or stdout), 1 otherwise.
check_active_autologin_dropin() {
  local out_var="${1:-}" autologin_out="" auto_line="" auto_user="" auto_file="" foreign_file=""
  local -a notes=()
  # Run with this bash and no PATH lookup: --preflight may run with a minimal PATH (env -i).
  autologin_out="$(export OVERRIDE_DIR="$AUTOLOGIN_DROPIN_DIR" LOGIN_FILE; "${BASH:-/bin/bash}" "$SCRIPT_DIR/enable-autologin.sh" --status 2>&1 || true)"
  while IFS= read -r auto_line || [[ -n "$auto_line" ]]; do
    [[ -n "$auto_line" ]] || continue
    if [[ "$auto_line" =~ ^enabled\ for\ ([^[:space:]]+)\ \((.*)\)$ ]]; then
      auto_user="${BASH_REMATCH[1]}"
      auto_file="${BASH_REMATCH[2]}"
      notes+=("enabled for $auto_user ($auto_file); autologin logs in without a password and cannot unlock the keyring — disable with: $(script_cmd enable-autologin.sh) --disable")
    elif [[ "$auto_line" =~ ^Warning:\ (.*)\ still\ enables\ autologin\.$ ]]; then
      foreign_file="${BASH_REMATCH[1]}"
      notes+=("enabled by $foreign_file; autologin logs in without a password and cannot unlock the keyring — disable with: sudo rm $(printf '%q' "$foreign_file") && sudo systemctl daemon-reload")
    elif [[ "$auto_line" =~ ^Warning:\ (.*)\ overrides\ autologin\ with\ a\ later\ ExecStart=\ setting\.$ ]]; then
      [[ "${BASH_REMATCH[1]}" == "$foreign_file" ]] || notes=()
    fi
  done <<<"$autologin_out"
  [[ ${#notes[@]} -gt 0 ]] || return 1

  local joined=""
  printf -v joined '%s; ' "${notes[@]}"
  joined="${joined%; }"
  if [[ -n "$out_var" ]]; then
    printf -v "$out_var" '%s' "$joined"
  else
    printf '%s\n' "$joined"
  fi
  return 0
}

# Print the block shared by the GNOME configuration and its preview.
gnome_session_type_block() {
  printf '%s\n' \
    "$GNOME_PAM_MARKER" \
    "$GNOME_PAM_TTY_GATE" \
    "session    [success=1 default=ignore] pam_succeed_if.so quiet user != $1" \
    "$GNOME_PAM_ENV_LINE"
}

# A fresh install uses its selected launcher. Maintenance uses the saved requirement for that
# custom id, falling back to the launcher for templates imported before the choice was recorded.
needs_gnome_session_type() (
  local LC_ALL=C id="$1" template="${installing_template:-}" session_line
  [[ "$id" != gnome ]] || return 0
  is_valid_de_id "$id" && ! is_builtin_de_id "$id" || return 1
  # The importer's DesktopNames and Exec identify a new GNOME launcher before its first home write.
  if [[ -n "$template" && "$template" == "${INSTALL_SESSION_GNOME_TEMPLATE:-}" && ! -e "$template" ]]; then
    return 0
  fi
  if [[ -z "$template" || "${UPDATE_RUN:-0}" == 1 ]]; then
    if read_install_choices && [[ "$SAVED_CHOICES_DE" == "$id" && "$SAVED_CHOICES_GNOME_SESSION_TYPE" == 1 ]]; then
      return 0
    fi
    template="$(xinitrc_template "$id" 2>/dev/null)" || return 1
  fi
  [[ "${template##*/}" == .wayland-session-* && -f "$template" && -r "$template" ]] || return 1
  # The first imported DesktopNames value can identify GNOME even when Exec names a session wrapper. The last export that
  # names a desktop counts; one that begins with a variable, as "$XDG_CURRENT_DESKTOP:GTK" does, names none.
  # printf %q writes $'...' around a later name with a control character, or a non-ASCII one under the C locale.
  if grep -Eq "^[^=]*=(\\\$?['\"])?(GNOME|GNOME-Classic)([^[:alnum:]_-].*)?\$" \
    <<<"$(grep '^export XDG_CURRENT_DESKTOP=' "$template" | grep -Ev "^[^=]*=\"?(\\\$[^'\"]|\`)" | tail -n 1)"; then
    return 0
  fi
  session_line="$(template_session_exec "$template")" || return 1
  local _UWSM_WRAPPED_ENTRY="" _UWSM_WRAPPED_TRY_EXEC="" _UWSM_WRAPPED_CMD=""
  local _UWSM_WRAPPED_EXEC_LINE="" _UWSM_WRAPPED_MISSING_CMD="" _UWSM_WRAPPED_MISSING_REASON=""
  if unwrap_uwsm_start_exec "$session_line"; then
    session_line="$_UWSM_WRAPPED_EXEC_LINE"
  fi
  starts_gnome_session "$session_line"
)

starts_gnome_session() (
  local LC_ALL=C
  local args=()
  # Read the literal words emitted by the importer, including env NAME=value before gnome-session.
  # shellcheck disable=SC2162
  read -a args <<< "${1//[\'\"]/}"
  set -- "${args[@]}"
  case "${1:-}" in
    env | */env)
      shift
      [[ "${1:-}" != -- ]] || shift
      while [[ "${1:-}" =~ ^[a-zA-Z_][a-zA-Z0-9_]*= ]]; do shift; done
      ;;
  esac
  [[ "${1:-}" == gnome-session || "${1:-}" == */gnome-session ]]
)

# Register GNOME's TTY1 login as Wayland before the session stack runs pam_systemd.
# --check uses live read privileges and stops before changing PAM or its supporting files.
configure_gnome_session_type() (
  local LC_ALL=C
  local de="$1" user="$2" preview="${3:-0}" no_keyring="${4:-0}" action="${5:-apply}"
  local needs_gnome=0
  needs_gnome_session_type "$de" && needs_gnome=1
  if [[ -z "$user" || "$user" == -* || "$user" == *[!abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._-]* ]]; then
    log "ERROR: Invalid user name: $user (use letters, digits, ., _ and -; do not start with -)"
    return 1
  fi

  local block=()
  mapfile -t block < <(gnome_session_type_block "$user")
  local marker="${block[0]}"
  local session_rule_re='^[[:space:]]*(-?session|@include)[[:space:]]'
  local user_re='[abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._][abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._-]*'
  # A numeric jump in PAM means "ok" plus a jump, so a failed condition would fail the whole
  # session stack. Each gate therefore jumps when it does NOT match and ignores its own result
  # otherwise; login passes the tty as "tty1" or "/dev/tty1".
  local tty_gate="${block[1]}"
  local user_gate_re="^session    \\[success=1 default=ignore\\] pam_succeed_if\\.so quiet user != ${user_re}$"
  local env_line="${block[3]}"
  local tmp="" login_copy="" login_src="$LOGIN_FILE" login_readable=0 has_block=0
  if [[ $preview -eq 1 && -n "${PAM_PREVIEW_LOGIN_SRC:-}" ]]; then
    login_src="$PAM_PREVIEW_LOGIN_SRC"
  fi
  trap '[[ -z "$tmp$login_copy" ]] || rm -f -- ${tmp:+"$tmp"} ${login_copy:+"$login_copy"}' EXIT
  if [[ -f "$login_src" ]]; then
    if [[ -r "$login_src" ]]; then
      login_readable=1
    elif [[ $preview -eq 0 ]]; then
      login_copy="$(mktemp)" || return 1
      # shellcheck disable=SC2024  # the temporary output file belongs to the calling user
      sudo cat -- "$LOGIN_FILE" > "$login_copy" || return 1
      login_src="$login_copy"
      login_readable=1
    fi
  elif [[ $preview -eq 0 ]] && pam_path_needs_sudo "$LOGIN_FILE" 0 && sudo test -f "$LOGIN_FILE"; then
    login_copy="$(mktemp)" || return 1
    # shellcheck disable=SC2024  # the temporary output file belongs to the calling user
    sudo cat -- "$LOGIN_FILE" > "$login_copy" || return 1
    login_src="$login_copy"
    login_readable=1
  fi
  if [[ $login_readable -eq 1 ]] && grep -Fxq -- "$marker" "$login_src"; then
    has_block=1
  fi
  # An update must not undo a hand edit: it puts a missing block back only into a login file a
  # .pacnew merge replaced (start_update_run decided that before configure_pam ran).
  block_removed_by_user() {
    [[ $login_readable -eq 1 && $needs_gnome -eq 1 && $has_block -eq 0 && "${UPDATE_RUN:-0}" == 1 && "${UPDATE_RESTORE_PAM:-0}" != 1 ]]
  }
  # An update leaves a block the user edited (a line removed or commented out) as it is; an explicit
  # install refuses to touch it (validate_gnome_block).
  block_edited_on_update() {
    [[ "${UPDATE_RUN:-0}" == 1 && $has_block -eq 1 ]] && ! validate_gnome_block >/dev/null 2>&1
  }
  validate_gnome_block() {
    if [[ $has_block -eq 1 ]]; then
      local check_line check_tty check_user check_env
      while IFS= read -r check_line || [[ -n "$check_line" ]]; do
        [[ "$check_line" == "$marker" ]] || continue
        if ! {
          IFS= read -r check_tty && [[ "$check_tty" == "$tty_gate" ]] &&
            IFS= read -r check_user && [[ "$check_user" =~ $user_gate_re ]] &&
            { IFS= read -r check_env || [[ -n "$check_env" ]]; } && [[ "$check_env" == "$env_line" ]]
        }; then
          log "ERROR: Edited lightXDM GNOME block in $LOGIN_FILE; remove lightXDM's GNOME lines by hand or restore ${LOGIN_FILE}.lightxdm.bak."
          return 1
        fi
      done < "$login_src"
    fi
  }
  local src="$SCRIPT_DIR/pam/gnome-session-type.conf" keep_conf="" edit_copy=""
  if [[ "$action" != --check &&
    -f "$GNOME_SESSION_TYPE_DEST" && ! -L "$GNOME_SESSION_TYPE_DEST" && -r "$GNOME_SESSION_TYPE_DEST" ]] &&
    ! is_past_lightxdm_template "$GNOME_SESSION_TYPE_DEST" gnome-session-type.conf; then
    edit_copy="$GNOME_SESSION_TYPE_DEST.lightxdm-edited"
    [[ $needs_gnome -eq 0 || "${UPDATE_RUN:-0}" != 1 ]] ||
      keep_conf="$GNOME_SESSION_TYPE_DEST has your own edits, so --update leaves it alone."
  fi
  if [[ $preview -eq 1 ]]; then
    if block_edited_on_update; then
      printf 'GNOME session type: %s\n  left alone: lightXDM'"'"'s block has your own edits (--update)\n' "$LOGIN_FILE"
      return 0
    fi
    validate_gnome_block || return 1
    if [[ $needs_gnome -eq 1 && $no_keyring -eq 1 && $login_readable -eq 1 ]] &&
      ! LC_ALL=C grep -Eiq "$session_rule_re" "$login_src"; then
      log "ERROR: No session line in $LOGIN_FILE; lightXDM will not change it."
      return 1
    fi
    local preview_login_state="ok"
    if [[ $login_readable -eq 0 ]]; then
      local LOGIN_PATH_STATE="" LOGIN_PATH_REASON=""
      inspect_login_pam_path 1
      preview_login_state="$LOGIN_PATH_STATE"
      if [[ $needs_gnome -eq 1 ]]; then
        case "$preview_login_state" in
          invalid)
            log "ERROR: $LOGIN_PATH_REASON; lightXDM will not create it."
            return 1
            ;;
          missing)
            printf 'GNOME session type: %s\n  missing (installation would stop)\n' "$LOGIN_FILE"
            return 0
            ;;
        esac
      fi
    fi
    printf 'GNOME session type: %s\n' "$LOGIN_FILE"
    if [[ $login_readable -eq 0 && "$preview_login_state" == "needs-root" ]]; then
      printf '  existing block: unknown (needs root)\n'
    elif [[ $login_readable -eq 0 && "$preview_login_state" == "missing" ]]; then
      printf '  existing block: missing (%s)\n' "$LOGIN_FILE"
    elif [[ $login_readable -eq 0 && "$preview_login_state" == "invalid" ]]; then
      printf '  existing block: none (%s)\n' "$LOGIN_PATH_REASON"
    fi
    if block_removed_by_user; then
      printf '  left alone: the block is not in %s, which has your own edits (--update); add only the block back with: %s --pam-only --de %s --no-keyring\n' "$LOGIN_FILE" "$(script_cmd install.sh)" "$de"
    elif [[ $needs_gnome -eq 1 && $login_readable -eq 1 ]]; then
      check_login_pam_auth 1 "$login_src" || return 0
      printf '%s\n' "${block[@]}"
      printf '%s\n' "${keep_conf:-Session-type file: $GNOME_SESSION_TYPE_DEST (from $src)}"
      [[ -z "$edit_copy" || -n "$keep_conf" ]] || printf '  Save edited %s to %s\n' "$GNOME_SESSION_TYPE_DEST" "$edit_copy"
      if [[ $has_block -eq 0 ]]; then
        prepare_login_base_record 1 || return 1
        if [[ -n "${UPDATE_LOGIN_SUM:-}" ]]; then
          printf '  record: %s (the version the .pacnew merge brought)\n' "$PAM_LOGIN_BASE_STATE"
        fi
      fi
    elif [[ $needs_gnome -eq 0 ]]; then
      if [[ $has_block -eq 1 ]]; then
        printf '  remove the lightXDM GNOME block\n'
      fi
      if [[ -e "$GNOME_SESSION_TYPE_DEST" || -L "$GNOME_SESSION_TYPE_DEST" ]]; then
        [[ -z "$edit_copy" ]] || printf '  Save edited %s to %s\n' "$GNOME_SESSION_TYPE_DEST" "$edit_copy"
        printf '  remove %s\n' "$GNOME_SESSION_TYPE_DEST"
      fi
      if [[ $has_block -eq 0 && ( $login_readable -eq 1 || "$preview_login_state" == "missing" || "$preview_login_state" == "invalid" ) && ! -e "$GNOME_SESSION_TYPE_DEST" && ! -L "$GNOME_SESSION_TYPE_DEST" ]]; then
        printf '  no GNOME configuration to remove\n'
      fi
    fi
    return 0
  fi
  if [[ $needs_gnome -eq 1 && $login_readable -eq 0 ]]; then
    require_login_pam_file || return 1
  fi
  if block_edited_on_update; then
    [[ "$action" == --check ]] || log "lightXDM's GNOME session-type block in $LOGIN_FILE has your own edits, so --update leaves it alone."
    return 0
  fi
  validate_gnome_block || return 1
  if block_removed_by_user; then
    [[ "$action" == --check ]] || log "lightXDM's GNOME session-type block is not in $LOGIN_FILE, which has your own edits, so --update leaves it alone; GNOME on TTY1 needs it to start on Wayland. Add only the block back with $(script_cmd install.sh) --pam-only --de $de --no-keyring."
    return 0
  fi
  if [[ $needs_gnome -eq 1 && ( "$action" != --check || $no_keyring -eq 1 ) ]]; then
    check_login_pam_auth 0 "$login_src" || return 1
  fi
  if [[ "$action" == --check ]]; then
    if [[ $needs_gnome -eq 1 || -e "$GNOME_SESSION_TYPE_DEST" || -L "$GNOME_SESSION_TYPE_DEST" ]]; then
      check_install_pam_state_target "$GNOME_SESSION_TYPE_DEST" || return 1
    fi
  elif [[ $needs_gnome -eq 0 && -n "$edit_copy" ]]; then
    ensure_safe_state_dir "$GNOME_SESSION_TYPE_DEST" || return 1
    log "Saving edited $GNOME_SESSION_TYPE_DEST to $edit_copy"
    save_edited_system_file "$GNOME_SESSION_TYPE_DEST" sudo || return 1
  fi
  if [[ $needs_gnome -eq 0 && $has_block -eq 0 ]]; then
    [[ "$action" != --check ]] || return 0
    if [[ -e "$GNOME_SESSION_TYPE_DEST" || -L "$GNOME_SESSION_TYPE_DEST" ]]; then
      ensure_safe_state_dir "$GNOME_SESSION_TYPE_DEST" || return 1
      sudo rm -f -- "$GNOME_SESSION_TYPE_DEST" || return 1
    fi
    return 0
  fi

  local line newline inserted=0 block_line=0 bytes=0
  tmp="$(mktemp)" || return 1
  # Preserve each original line, including whether the last line has a newline.
  while :; do
    if IFS= read -r line; then
      newline=$'\n'
    elif [[ -n "$line" ]]; then
      newline=""
    else
      break
    fi
    bytes=$((bytes + ${#line} + ${#newline}))
    if [[ $has_block -eq 1 ]]; then
      if [[ "$line" == "$marker" ]]; then
        block_line=1
        continue
      elif [[ $block_line -eq 1 && "$line" == "$tty_gate" ]]; then
        block_line=2
        continue
      elif [[ $block_line -eq 2 && "$line" =~ $user_gate_re ]]; then
        block_line=3
        continue
      elif [[ $block_line -eq 3 && "$line" == "$env_line" ]]; then
        block_line=0
        continue
      fi
      block_line=0
    fi
    if [[ $needs_gnome -eq 1 && $inserted -eq 0 && "${line,,}" =~ $session_rule_re ]]; then
      printf '%s\n' "${block[@]}" || return 1
      inserted=1
    fi
    printf '%s%s' "$line" "$newline" || return 1
  done < "$login_src" > "$tmp" || return 1
  [[ $bytes == "$(stat -Lc %s -- "$login_src")" ]] || return 1

  # A keyring install can supply the first session rule before GNOME is configured.
  if [[ $needs_gnome -eq 1 && $inserted -eq 0 && ( "$action" != --check || $no_keyring -eq 1 ) ]]; then
    log "ERROR: No session line in $LOGIN_FILE; lightXDM will not change it."
    return 1
  fi
  local changed=0 original_sum staged_sum
  original_sum="$(sha256sum < "$login_src")" && staged_sum="$(sha256sum < "$tmp")" || return 1
  if [[ "$staged_sum" != "$original_sum" || ( $needs_gnome -eq 1 && $inserted -eq 0 ) ]]; then
    changed=1
  fi
  if [[ "$action" == --check ]]; then
    if [[ $changed -eq 1 ]]; then
      backup_login_pam_file --check && check_login_pam_edit_dirs || return 1
    fi
    return 0
  fi
  adopt_legacy_pam_backup || return 1
  if [[ $needs_gnome -eq 1 || -e "$GNOME_SESSION_TYPE_DEST" || -L "$GNOME_SESSION_TYPE_DEST" ]]; then
    ensure_safe_state_dir "$GNOME_SESSION_TYPE_DEST" || return 1
  fi
  if [[ $needs_gnome -eq 1 && -n "${UPDATE_LOGIN_SUM:-}" ]]; then
    ensure_safe_state_dir "$PAM_LOGIN_BASE_STATE" || return 1
  fi
  if [[ $needs_gnome -eq 1 && $has_block -eq 0 ]]; then
    prepare_login_base_record 0 || return 1
  fi
  if [[ $changed -eq 1 ]]; then
    backup_login_pam_file || return 1
  fi
  if [[ $needs_gnome -eq 1 ]]; then
    if [[ -n "$keep_conf" ]]; then
      log "$keep_conf"
    elif [[ ! -f "$GNOME_SESSION_TYPE_DEST" || -L "$GNOME_SESSION_TYPE_DEST" || ! -r "$GNOME_SESSION_TYPE_DEST" ]] ||
      [[ "$(sha256sum < "$src")" != "$(sha256sum < "$GNOME_SESSION_TYPE_DEST")" || "$(stat -c %a "$GNOME_SESSION_TYPE_DEST")" != 644 ]]; then
      if [[ -n "$edit_copy" ]]; then
        log "Saving edited $GNOME_SESSION_TYPE_DEST to $edit_copy"
        save_edited_system_file "$GNOME_SESSION_TYPE_DEST" sudo || return 1
      fi
      publish_pam_state_file "$GNOME_SESSION_TYPE_DEST" <"$src" || return 1
    fi
  fi
  if [[ $changed -eq 1 ]]; then
    publish_login_pam_file edit "$tmp" sudo || { pam_write_failed; return 1; }
    if [[ $needs_gnome -eq 1 ]]; then
      log "Configured GNOME session type in $LOGIN_FILE for $de."
      record_login_base || return 1
    else
      log "Removed the lightXDM GNOME block from $LOGIN_FILE; $de does not use it."
    fi
  fi
  if [[ $needs_gnome -eq 0 && ( -e "$GNOME_SESSION_TYPE_DEST" || -L "$GNOME_SESSION_TYPE_DEST" ) ]]; then
    sudo rm -f -- "$GNOME_SESSION_TYPE_DEST" || return 1
  fi
)

# Keyring unlock was removed (uninstall.sh --keyring-only): no PAM keyring line and no lightXDM keyring record.
keyring_unlock_removed() {
  [[ -f "$LOGIN_FILE" && -r "$LOGIN_FILE" ]] || return 1
  local rc=0
  pam_has_keyring_rule <"$LOGIN_FILE" || rc=$?
  [[ $rc -eq 1 ]] && keyring_record_absent
}

keyring_record_absent() {
  ! pam_path_needs_sudo "$PAM_KEYRING_STATE" 1 && [[ ! -e "$PAM_KEYRING_STATE" && ! -L "$PAM_KEYRING_STATE" ]]
}

# Say that --no-keyring leaves the keyring lines of $LOGIN_FILE alone ($1 == 1 for a preview). While lightXDM's record
# exists, name the lines that stay, or drop the record of lines that are gone: --doctor of a second account trusts it.
skip_keyring_pam() {
  local preview="$1" login_content rc=0 note
  if [[ $preview -eq 1 ]]; then
    printf 'PAM keyring: skipped (--no-keyring)\n'
  else
    log "Skipping keyring PAM configuration (--no-keyring)."
  fi
  [[ -f "$PAM_KEYRING_STATE" && ! -L "$PAM_KEYRING_STATE" && ! -L "$(dirname -- "$PAM_KEYRING_STATE")" ]] || return 0
  # --update passes --no-keyring for one run when the user's edits lost the lines (saved_install_args). While the saved
  # choice has keyring unlock on, --doctor and --fix need the record to notice that.
  [[ "${UPDATE_RUN:-0}" != 1 || -n "$(keyring_off_opt)" ]] || return 0
  login_content="$(read_pam_file "$LOGIN_FILE" "$preview")" || return 0
  pam_has_keyring_rule <<<"$login_content" || rc=$?
  if [[ $rc -eq 0 ]]; then
    note="The keyring lines in $LOGIN_FILE stay active; to remove the ones lightXDM added, run: $(script_cmd uninstall.sh) --keyring-only"
    if [[ $preview -eq 1 ]]; then
      printf '  note: %s\n' "$note"
    # enable-autologin.sh names the lines and this command itself, at the end of an --autologin run.
    elif [[ "${install_login:-}" != --autologin ]]; then
      log "$note"
    fi
  elif [[ $rc -eq 1 && $preview -eq 1 ]]; then
    printf '  remove record: %s (no keyring lines in the login file)\n' "$PAM_KEYRING_STATE"
  elif [[ $rc -eq 1 ]]; then
    if sudo rm -f -- "$PAM_KEYRING_STATE"; then
      update_note "Removed $PAM_KEYRING_STATE"
      log "Removed the keyring record $PAM_KEYRING_STATE: $LOGIN_FILE has no keyring lines."
    else
      log "WARNING: Could not remove $PAM_KEYRING_STATE."
    fi
  fi
}

# Look up the packaged sha256 digest for $LOGIN_FILE from pacman's local mtree database.
# Sets PACKAGED_LOGIN_SHA256 and PACKAGED_LOGIN_MTREE on success (return 0), or
# PACKAGED_LOGIN_REASON on failure (return 1). Reads world-readable files without sudo.
packaged_login_pam_sha256() {
  local LC_ALL=C
  PACKAGED_LOGIN_SHA256=""
  PACKAGED_LOGIN_MTREE=""
  PACKAGED_LOGIN_REASON=""

  local owner="" q_line="" q_pkg="" version="" extra="" db="" mtree="" target="" digest=""
  if ! owner="$(pacman -Qqo -- "$LOGIN_FILE" 2>/dev/null)" ||
    [[ -z "$owner" || "$owner" == *$'\n'* || "$owner" == */* || "$owner" == *[[:space:]]* || "$owner" == "." || "$owner" == ".." ]]; then
    PACKAGED_LOGIN_REASON="cannot tell: no packaged checksum for $LOGIN_FILE (could not find owning package)"
    return 1
  fi
  if ! q_line="$(pacman -Q -- "$owner" 2>/dev/null)" || [[ -z "$q_line" || "$q_line" == *$'\n'* ]]; then
    PACKAGED_LOGIN_REASON="cannot tell: no packaged checksum for $LOGIN_FILE (could not determine installed version of $owner)"
    return 1
  fi
  read -r q_pkg version extra <<<"$q_line"
  if [[ "$q_pkg" != "$owner" || -z "$version" || -n "$extra" ||
    "$version" == */* || "$version" == *[[:space:]]* || "$version" == "." || "$version" == ".." ]]; then
    PACKAGED_LOGIN_REASON="cannot tell: no packaged checksum for $LOGIN_FILE (could not determine installed version of $owner)"
    return 1
  fi
  db="${PACMAN_DB_DIR:-/var/lib/pacman}"
  mtree="${db%/}/local/${owner}-${version}/mtree"
  PACKAGED_LOGIN_MTREE="$mtree"
  if [[ ! -f "$mtree" || -L "$mtree" || ! -r "$mtree" ]]; then
    PACKAGED_LOGIN_REASON="cannot tell: no packaged checksum for $LOGIN_FILE (missing or unreadable $mtree)"
    return 1
  fi
  target="./${LOGIN_FILE#/}"
  if ! digest="$(
    set -o pipefail
    gzip -dc -- "$mtree" 2>/dev/null | LC_ALL=C awk -v target="$target" '
      $1 == target && digest == "" {
        for (i = 2; i <= NF; i++) {
          if (index($i, "sha256digest=") == 1) {
            val = substr($i, 14)
            if (val ~ /^[0-9a-fA-F]{64}$/) {
              digest = tolower(val)
              break
            }
          }
        }
      }
      END {
        if (digest != "") print digest
      }
    '
  )" || [[ -z "$digest" ]]; then
    PACKAGED_LOGIN_REASON="cannot tell: no packaged checksum for $LOGIN_FILE (no sha256digest entry in $mtree)"
    return 1
  fi
  PACKAGED_LOGIN_SHA256="$digest"
  return 0
}

# Check whether $LOGIN_FILE differs from its backup (or recorded PAM_LOGIN_BASE_STATE) only by
# lightXDM's exact keyring lines, disk password lines and complete 4-line GNOME blocks, and whether ${LOGIN_FILE}.pacnew
# is a regular non-symlink file with a valid auth stack matching the owning package's mtree sha256.
# Uses sudo only when preview ($1) is 0. The desktop, keyring and --no-keyring flag ($2 to $4)
# determine which keyring module this run puts back.
# On success, return 0 and print the raw login snapshot's SHA-256 only on live runs.
# For user edits, print a unified diff against the backup and return 1.
# For other refusals, print the reason and return 2.
login_pacnew_takeover_check() (
  local LC_ALL=C
  local preview="${1:-0}"
  local PAM_PREVIEW_LOGIN_SRC=""
  local pacnew="${LOGIN_FILE}.pacnew"
  local backup="${LOGIN_FILE}.lightxdm.bak"

  if [[ -L "$pacnew" ]]; then
    printf '%s is a symlink; refusing to take it over\n' "$pacnew"
    return 2
  fi
  if [[ -e "$pacnew" && ! -f "$pacnew" ]]; then
    printf '%s is not a regular file; refusing to take it over\n' "$pacnew"
    return 2
  fi
  if [[ ! -e "$pacnew" ]]; then
    if pam_path_needs_sudo "$pacnew" 2; then
      if [[ $preview -eq 1 ]]; then
        printf 'cannot tell: cannot read %s (needs root)\n' "$pacnew"
        return 2
      fi
      if sudo test -L "$pacnew"; then
        printf '%s is a symlink; refusing to take it over\n' "$pacnew"
        return 2
      elif sudo test -e "$pacnew" && ! sudo test -f "$pacnew"; then
        printf '%s is not a regular file; refusing to take it over\n' "$pacnew"
        return 2
      elif ! sudo test -f "$pacnew"; then
        printf '%s does not exist\n' "$pacnew"
        return 2
      fi
    else
      printf '%s does not exist\n' "$pacnew"
      return 2
    fi
  elif [[ ! -r "$pacnew" && $preview -eq 1 ]]; then
    printf 'cannot tell: cannot read %s (needs root)\n' "$pacnew"
    return 2
  fi

  local LOGIN_PATH_STATE="" LOGIN_PATH_REASON=""
  inspect_login_pam_path "$preview"
  case "$LOGIN_PATH_STATE" in
    ok) ;;
    needs-root)
      printf 'cannot tell: cannot read %s (needs root)\n' "$LOGIN_FILE"
      return 2
      ;;
    missing)
      printf 'cannot tell: %s is missing\n' "$LOGIN_FILE"
      return 2
      ;;
    invalid)
      printf 'cannot tell: %s\n' "$LOGIN_PATH_REASON"
      return 2
      ;;
  esac

  if [[ -L "$backup" ]]; then
    printf 'cannot tell: %s is a symlink\n' "$backup"
    return 2
  fi
  if [[ -e "$backup" && ! -f "$backup" ]]; then
    printf 'cannot tell: %s is not a regular file\n' "$backup"
    return 2
  fi
  if [[ ! -e "$backup" ]]; then
    if pam_path_needs_sudo "$backup" 2; then
      if [[ $preview -eq 1 ]]; then
        printf 'cannot tell: cannot read %s (needs root)\n' "$backup"
        return 2
      fi
      if sudo test -L "$backup"; then
        printf 'cannot tell: %s is a symlink\n' "$backup"
        return 2
      elif sudo test -e "$backup" && ! sudo test -f "$backup"; then
        printf 'cannot tell: %s is not a regular file\n' "$backup"
        return 2
      elif ! sudo test -f "$backup"; then
        printf 'cannot tell: no backup at %s\n' "$backup"
        return 2
      fi
    else
      printf 'cannot tell: no backup at %s\n' "$backup"
      return 2
    fi
  elif [[ ! -r "$backup" && $preview -eq 1 ]]; then
    printf 'cannot tell: cannot read %s (needs root)\n' "$backup"
    return 2
  fi

  local tmp_dir=""
  tmp_dir="$(mktemp -d)" || {
    printf 'cannot tell: could not create temporary directory\n'
    return 2
  }
  trap 'rm -rf -- "$tmp_dir"' EXIT

  local pacnew_tmp="$tmp_dir/pacnew"
  local login_tmp="$tmp_dir/login"
  local backup_tmp="$tmp_dir/backup"
  local stripped_tmp="$tmp_dir/stripped"

  if ! read_pam_backup_file "$pacnew" "$preview" 2>/dev/null >"$pacnew_tmp"; then
    printf 'cannot tell: could not read %s\n' "$pacnew"
    return 2
  fi
  local pacnew_problem=""
  if ! pacnew_problem="$(pam_auth_stack_problem <"$pacnew_tmp")"; then
    printf 'cannot tell: could not validate %s\n' "$pacnew"
    return 2
  fi
  if [[ -n "$pacnew_problem" ]]; then
    printf '%s is %s; refusing to take it over\n' "$pacnew" "$pacnew_problem"
    return 2
  fi

  local pacnew_sum="" PACKAGED_LOGIN_SHA256="" PACKAGED_LOGIN_MTREE="" PACKAGED_LOGIN_REASON=""
  if ! pacnew_sum="$(sha256sum <"$pacnew_tmp")"; then
    printf 'cannot tell: failed to hash %s\n' "$pacnew"
    return 2
  fi
  pacnew_sum="${pacnew_sum%% *}"
  if ! packaged_login_pam_sha256; then
    printf '%s\n' "$PACKAGED_LOGIN_REASON"
    return 2
  fi
  if [[ "$pacnew_sum" != "$PACKAGED_LOGIN_SHA256" ]]; then
    printf 'cannot tell: %s does not match the packaged checksum in %s\n' "$pacnew" "$PACKAGED_LOGIN_MTREE"
    return 2
  fi

  if ! read_pam_file "$LOGIN_FILE" "$preview" 2>/dev/null >"$login_tmp"; then
    printf 'cannot tell: could not read %s\n' "$LOGIN_FILE"
    return 2
  fi
  if ! read_pam_backup_file "$backup" "$preview" 2>/dev/null >"$backup_tmp"; then
    printf 'cannot tell: could not read %s\n' "$backup"
    return 2
  fi

  local -a lines=() nls=()
  local line=""
  while :; do
    if IFS= read -r line; then
      lines+=("$line")
      nls+=($'\n')
    elif [[ -n "$line" ]]; then
      lines+=("$line")
      nls+=("")
    else
      break
    fi
  done <"$login_tmp"

  local user_re='[abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._][abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._-]*'
  local user_gate_re="^session    \\[success=1 default=ignore\\] pam_succeed_if\\.so quiet user != ${user_re}$"
  local i=0 n=${#lines[@]} kr_line="" is_kr=0 last_kept_line="" last_kept_nl=""
  for ((i = 0; i < n; i++)); do
    if (( i + 3 < n )) &&
      [[ "${lines[i]}" == "$GNOME_PAM_MARKER" &&
        "${lines[i+1]}" == "$GNOME_PAM_TTY_GATE" &&
        "${lines[i+2]}" =~ $user_gate_re &&
        "${lines[i+3]}" == "$GNOME_PAM_ENV_LINE" ]]; then
      i=$((i + 3))
      continue
    fi
    is_kr=0
    for kr_line in "${LIGHTXDM_KEYRING_LINES[@]}" "${LIGHTXDM_DISK_PASSWORD_LINES[@]}"; do
      if [[ "${lines[i]}" == "$kr_line" ]]; then
        is_kr=1
        break
      fi
    done
    if [[ $is_kr -eq 1 ]]; then
      continue
    fi
    last_kept_line="${lines[i]}"
    last_kept_nl="${nls[i]}"
    printf '%s%s' "${lines[i]}" "${nls[i]}"
  done >"$stripped_tmp"

  local stripped_sum="" backup_sum="" backup_nl_sum="" last="" base="" base_dir="" stripped_no_nl_sum=""
  stripped_sum="$(sha256sum <"$stripped_tmp")" || {
    printf 'cannot tell: failed to hash stripped %s\n' "$LOGIN_FILE"
    return 2
  }
  stripped_sum="${stripped_sum%% *}"
  backup_sum="$(sha256sum <"$backup_tmp")" || {
    printf 'cannot tell: failed to hash %s\n' "$backup"
    return 2
  }
  backup_sum="${backup_sum%% *}"

  # Include lightXDM's lines and preserve whether the last line ends in a newline.
  print_checked_login_sum() {
    [[ $preview -eq 0 ]] || return 0
    local sum
    if ! sum="$(sha256sum <"$login_tmp")" || [[ ! "${sum%% *}" =~ ^[0-9a-f]{64}$ ]]; then
      printf 'cannot tell: failed to hash %s\n' "$LOGIN_FILE"
      return 2
    fi
    printf '%s\n' "${sum%% *}"
  }

  last="$(tail -c 1 -- "$backup_tmp")" || {
    printf 'cannot tell: failed to inspect %s\n' "$backup"
    return 2
  }
  if [[ -n "$last" && "$stripped_sum" != "$backup_sum" ]]; then
    backup_nl_sum="$(set -o pipefail; { cat -- "$backup_tmp" && printf '\n'; } | sha256sum)" || {
      printf 'cannot tell: failed to hash %s\n' "$backup"
      return 2
    }
  fi

  if [[ $preview -eq 1 ]] && pam_path_needs_sudo "$PAM_LOGIN_BASE_STATE" 1; then
    printf 'cannot tell: cannot read %s (needs root)\n' "$PAM_LOGIN_BASE_STATE"
    return 2
  fi
  base_dir="$(dirname -- "$PAM_LOGIN_BASE_STATE")"
  if [[ ! -L "$base_dir" && ! -L "$PAM_LOGIN_BASE_STATE" ]]; then
    if [[ -f "$PAM_LOGIN_BASE_STATE" ]] ||
      { [[ $preview -eq 0 ]] && pam_path_needs_sudo "$PAM_LOGIN_BASE_STATE" 1 &&
        ! sudo test -L "$base_dir" && ! sudo test -L "$PAM_LOGIN_BASE_STATE" && sudo test -f "$PAM_LOGIN_BASE_STATE"; }; then
      if ! base="$(read_pam_state_file "$PAM_LOGIN_BASE_STATE" "$preview" 2>/dev/null)"; then
        printf 'cannot tell: could not read %s\n' "$PAM_LOGIN_BASE_STATE"
        return 2
      fi
    fi
  fi
  if [[ -n "$base" ]]; then
    if [[ "$stripped_sum" == "$base" ]]; then
      print_checked_login_sum
      return
    fi
    if [[ "$last_kept_nl" == $'\n' && -n "$last_kept_line" ]]; then
      stripped_no_nl_sum="$(set -o pipefail; head -c -1 -- "$stripped_tmp" | sha256sum)" || {
        printf 'cannot tell: failed to hash stripped %s\n' "$LOGIN_FILE"
        return 2
      }
      if [[ "${stripped_no_nl_sum%% *}" == "$base" ]]; then
        print_checked_login_sum
        return
      fi
    fi
  fi

  if [[ "$stripped_sum" == "$backup_sum" || "$stripped_sum" == "${backup_nl_sum%% *}" ]]; then
    # The first backup can already contain local rules. Package updates can reorder rules or change options.
    local module="" auth_line session_line backend missing
    [[ ${4:-1} -eq 1 ]] || select_keyring_pam_rules "$2" "$3"
    if ! missing="$(LC_ALL=C awk -v restore="$module" '
      FNR == 1 { continued = "" }
      {
        sub(/#.*/, "")
        sub(/[[:space:]]+$/, "")
        $0 = continued $0
        continued = ""
        if (sub(/\\$/, "")) { continued = $0; next }
        rule = $0
        if (tolower($1) == "@include") name = $2
        else if (tolower($1) ~ /^-?(auth|account|password|session)$/) {
          if ($2 ~ /^\[/) sub(/\[[^]]+\]/, "[]")
          name = $3
          sub(/^.*\//, "", name)
        } else next
        if (NR == FNR) seen[name] = 1
        else if (name != "" && name != restore && !(name in seen)) { print rule; exit }
      }
    ' "$pacnew_tmp" "$stripped_tmp")"; then
      printf 'cannot tell: could not compare rules in %s and %s\n' "$LOGIN_FILE" "$pacnew"
      return 2
    fi
    if [[ -n "$missing" ]]; then
      printf '%s has rules that are older than lightXDM and missing in %s: %s\n' "$LOGIN_FILE" "$pacnew" "$missing"
      return 2
    fi
    print_checked_login_sum
    return
  fi

  if command -v diff >/dev/null 2>&1; then
    diff -u --label "$backup" --label "$LOGIN_FILE (without lightXDM lines)" -- "$backup_tmp" "$stripped_tmp" || true
  else
    printf '%s (without lightXDM lines) differs from %s (diff unavailable)\n' "$LOGIN_FILE" "$backup"
  fi
  return 1
)
