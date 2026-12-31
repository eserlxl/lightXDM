#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2025-2026 Eser KUBALI
# SPDX-License-Identifier: GPL-3.0-or-later
# uninstall.sh: Revert changes made by install scripts (PAM, autologin, Polkit)
# shellcheck source-path=SCRIPTDIR
set -e

SCRIPT_DIR="$(CDPATH='' cd -- "$(dirname -- "${BASH_SOURCE[0]}")" 2>/dev/null && pwd)"
# Every shell started below would complain about a working directory that is gone, and bash has no full path there. In the
# empty folder of Arch's filesystem package a relative name finds nothing either.
pwd -P >/dev/null 2>&1 || { SCRIPT_DIR="$(cd "$SCRIPT_DIR" && env pwd -P)" && cd /var/empty; } 2>/dev/null
. "$SCRIPT_DIR/lib/common.sh"
. "$SCRIPT_DIR/lib/disk-initramfs.sh"
. "$SCRIPT_DIR/lib/disk-password.sh"
LOGIN_FILE="${LOGIN_FILE:-/etc/pam.d/login}"
# Every keyring line lightXDM ever appended to the login file; install.sh keeps an identical list.
readonly LIGHTXDM_KEYRING_LINES=(
  "auth       [default=ignore]   pam_kwallet5.so"
  "auth       [default=ignore]   pam_gnome_keyring.so"
  "auth       optional   pam_kwallet5.so"
  "session    optional   pam_kwallet5.so force_run"
  "auth       optional   pam_gnome_keyring.so"
  "auth       optional   pam_gnome_keyring.so auto_start"
  "session    optional   pam_gnome_keyring.so auto_start"
)
readonly GNOME_SESSION_TYPE_DEST="${GNOME_SESSION_TYPE_DEST:-/etc/lightxdm/gnome-session-type.conf}"
# install.sh keeps identical copies.
readonly GNOME_PAM_MARKER='# lightXDM: GNOME on TTY1 needs a wayland session type (uninstall.sh removes this)'
readonly GNOME_PAM_TTY_GATE='session    [success=2 default=ignore] pam_succeed_if.so quiet tty notin tty1:/dev/tty1'
readonly GNOME_PAM_ENV_LINE="session    optional   pam_env.so readenv=0 user_readenv=0 conffile=$GNOME_SESSION_TYPE_DEST"
DM_STATE_FILE="${DM_STATE_FILE:-/etc/lightxdm/disabled-display-managers}"
DISPLAY_MANAGER_LINK="${DISPLAY_MANAGER_LINK:-/etc/systemd/system/display-manager.service}"
PAM_KEYRING_STATE="${PAM_KEYRING_STATE:-/etc/lightxdm/pam-keyring}"
PAM_LOGIN_BASE_STATE="${PAM_LOGIN_BASE_STATE:-/etc/lightxdm/pam-login-base}"
POLKIT_RULE="${POLKIT_RULE:-/etc/polkit-1/rules.d/49-nopasswd.rules}"
OVERRIDE_DIR="${OVERRIDE_DIR:-/etc/systemd/system/getty@tty1.service.d}"

SHELL_HOOK_BEGIN="# >>> lightXDM TTY1 auto-start >>>"
SHELL_HOOK_END="# <<< lightXDM TTY1 auto-start <<<"

DRY_RUN_JSON=0
DRY_CALLER_IS_ROOT=0
DRY_NEEDS_ROOT=false
DRY_ACTIONS=()
DRY_WARNINGS=()
DRY_NOTES=()
DRY_DOTFILE_JSON=()
DRY_SHELL_HOOK_JSON=()
DRY_STATE_FILE_JSON=()
DRY_STATE_DIR=""
DRY_STATE_DIR_STATUS="absent"
DRY_STATE_DIR_REMOVE=false
DRY_LAST_EDITED_DEST=""

# The user to name in an enable-autologin.sh hint: SUDO_USER only as root under sudo, never root itself.
autologin_hint_user() {
  local user="${USER:-}"
  [[ $EUID -eq 0 ]] && user="${SUDO_USER:-}"
  [[ -n "$user" && "$user" != root ]] || user="<user>"
  printf '%s\n' "$user"
}

dry_action() {
  DRY_ACTIONS+=("$1")
  if [[ $DRY_RUN_JSON -eq 0 ]]; then
    echo "$1"
  fi
}

dry_warn_err() {
  DRY_WARNINGS+=("$1")
  if [[ $DRY_RUN_JSON -eq 0 ]]; then
    echo "$1" >&2
  fi
}

dry_warn_out() {
  DRY_WARNINGS+=("$1")
  if [[ $DRY_RUN_JSON -eq 0 ]]; then
    echo "$1"
  fi
}

dry_note() {
  DRY_NOTES+=("$1")
  if [[ $DRY_RUN_JSON -eq 0 ]]; then
    echo "$1"
  fi
}

append_dry_dotfile_json() {
  local dotfile="$1" path="$2" action="$3" rm_new="$4" rm_past="$5" rm_absent="$6" edited_backup="$7"
  local obj JSON_STRS=()
  json_strs "$dotfile" "$path" "$action" "$edited_backup"
  [[ -n "$edited_backup" ]] || JSON_STRS[3]=null
  printf -v obj '{"dotfile": %s, "path": %s, "action": %s, "remove_pending_update": %s, "remove_past_backup": %s, "remove_absent_marker": %s, "edited_backup": %s}' \
    "${JSON_STRS[@]:0:3}" "$rm_new" "$rm_past" "$rm_absent" "${JSON_STRS[3]}"
  DRY_DOTFILE_JSON+=("$obj")
}

append_dry_shell_hook_json() {
  local path="$1" status="$2" obj JSON_STRS=()
  json_strs "$path" "$status"
  printf -v obj '{"path": %s, "status": %s}' "${JSON_STRS[@]}"
  DRY_SHELL_HOOK_JSON+=("$obj")
}

append_dry_state_file_json() {
  local name="$1" path="$2" status="$3" obj JSON_STRS=()
  json_strs "$name" "$path" "$status"
  printf -v obj '{"name": %s, "path": %s, "status": %s}' "${JSON_STRS[@]}"
  DRY_STATE_FILE_JSON+=("$obj")
}

# True when $1 needs root access to inspect (unreadable entry or unsearchable parent directory;
# pass $2=1 to inspect symlinked targets rather than ignoring symlinks).
path_needs_sudo() {
  local path="$1" follow_symlink="${2:-0}" dir target
  [[ $EUID -ne 0 ]] || return 1
  if [[ -L "$path" ]]; then
    if [[ $follow_symlink -eq 0 ]]; then
      return 1
    fi
    if [[ -e "$path" ]]; then
      [[ ! -r "$path" ]] && return 0
      return 1
    fi
    target="$(readlink -m -- "$path" 2>/dev/null || true)"
    [[ -n "$target" ]] || return 1
    dir="$target"
  elif [[ -e "$path" ]]; then
    if [[ ! -r "$path" ]]; then
      return 0
    fi
    return 1
  else
    dir="$path"
  fi
  while [[ "$dir" == */* ]]; do
    dir="${dir%/*}"
    [[ -n "$dir" ]] || dir="/"
    if [[ -d "$dir" ]]; then
      if [[ ! -x "$dir" ]]; then
        return 0
      fi
      return 1
    elif [[ -e "$dir" || -L "$dir" ]]; then
      return 1
    fi
    [[ "$dir" == "/" ]] && break
  done
  return 1
}

. "$SCRIPT_DIR/lib/uninstall-home.sh"
. "$SCRIPT_DIR/lib/uninstall-pam.sh"
. "$SCRIPT_DIR/lib/uninstall-display-managers.sh"
. "$SCRIPT_DIR/lib/uninstall-preview.sh"

# Return 0 if $1 is a regular file matching a lightXDM Polkit rule, 1 if absent/symlink/non-regular/foreign,
# or 2 if a regular file cannot be read or hashed.
polkit_rule_match_status() {
  local path="$1" rc=0
  if [[ -f "$path" && ! -L "$path" && ! -r "$path" ]]; then
    return 2
  fi
  is_lightxdm_polkit_rule "$path" 2>/dev/null || rc=$?
  if [[ $rc -eq 0 || $rc -eq 1 ]]; then
    return "$rc"
  fi
  return 2
}

# Classify Polkit rollback into caller-local polkit_plan (and polkit_issue on failure).
# Returns 0 when an action is determined (including preview-only unknown-needs-root /
# restore-from-backup-unreadable), or 1 when a selected metadata path is a real directory
# or a required legacy-rule comparison fails.
plan_polkit_rollback() {
  local preview="${1:-0}" polkit_rc=0
  local bak_path="${POLKIT_RULE}.lightxdm.bak" absent_path="${POLKIT_RULE}.lightxdm.absent"
  polkit_plan=""
  polkit_issue=""
  if [[ $preview -eq 1 ]] && {
    path_needs_sudo "$POLKIT_RULE" ||
      path_needs_sudo "$bak_path" ||
      path_needs_sudo "$absent_path"
  }; then
    polkit_plan="unknown-needs-root"
    return 0
  fi
  if [[ -e "$bak_path" || -L "$bak_path" ]]; then
    if [[ ! -L "$bak_path" && -d "$bak_path" ]]; then
      polkit_plan="needs-review"
      polkit_issue="$bak_path is a directory. Review this path before uninstalling."
      return 1
    elif [[ ! -e "$POLKIT_RULE" && ! -L "$POLKIT_RULE" ]]; then
      polkit_plan="restore-from-backup"
    elif [[ -L "$POLKIT_RULE" ]]; then
      polkit_plan="save-edited-and-restore-from-backup"
    elif [[ $preview -eq 1 && ! -r "$POLKIT_RULE" ]]; then
      polkit_plan="restore-from-backup-unreadable"
    else
      polkit_rule_match_status "$POLKIT_RULE" || polkit_rc=$?
      if [[ $polkit_rc -eq 0 ]]; then
        polkit_plan="restore-from-backup"
      elif [[ $polkit_rc -eq 1 ]]; then
        polkit_plan="save-edited-and-restore-from-backup"
      else
        polkit_plan="needs-review"
        polkit_issue="Cannot compare $POLKIT_RULE against lightXDM Polkit rules. Review $POLKIT_RULE before uninstalling."
        return 1
      fi
    fi
  elif [[ -e "$absent_path" || -L "$absent_path" ]]; then
    if [[ ! -L "$absent_path" && -d "$absent_path" ]]; then
      polkit_plan="needs-review"
      polkit_issue="$absent_path is a directory. Review this path before uninstalling."
      return 1
    elif [[ ! -e "$POLKIT_RULE" && ! -L "$POLKIT_RULE" ]]; then
      polkit_plan="remove-absent-marker"
    elif [[ -L "$POLKIT_RULE" ]]; then
      polkit_plan="save-edited-and-remove-absent"
    else
      polkit_rule_match_status "$POLKIT_RULE" || polkit_rc=$?
      if [[ $polkit_rc -eq 0 ]]; then
        polkit_plan="remove-with-absent"
      elif [[ $polkit_rc -eq 1 ]]; then
        polkit_plan="save-edited-and-remove-absent"
      else
        polkit_plan="needs-review"
        polkit_issue="Cannot compare $POLKIT_RULE against lightXDM Polkit rules. Review $POLKIT_RULE before uninstalling."
        return 1
      fi
    fi
  elif [[ ! -e "$POLKIT_RULE" && ! -L "$POLKIT_RULE" ]]; then
    polkit_plan="absent"
  elif [[ -L "$POLKIT_RULE" ]]; then
    polkit_plan="keep"
  else
    polkit_rule_match_status "$POLKIT_RULE" || polkit_rc=$?
    if [[ $polkit_rc -eq 0 ]]; then
      polkit_plan="remove"
    elif [[ $polkit_rc -eq 1 ]]; then
      polkit_plan="keep"
    else
      polkit_plan="needs-review"
      polkit_issue="Cannot compare $POLKIT_RULE against lightXDM Polkit rules. Review $POLKIT_RULE before uninstalling."
      return 1
    fi
  fi
}

# Check read-only PAM planning and comparison before reporting a Polkit planning failure,
# so earlier PAM errors or shared tool outages (e.g. broken sha256sum) still report first without mutating PAM.
check_login_pam_before_polkit_error() {
  local backup_file="$1" gnome_pam_sed=() gnome_config_in_use=0 gnome_pam_issue=""
  local keyring_pam_sed=() keyring_pam_issue=""
  # shellcheck disable=SC2034  # scoped for plan_keyring_pam_removal and plan_pam_cleanup
  local keyring_hits=0 pam_cleanup_targets=() pam_cleanup_issue="" gnome_edit_copy=""
  if ! plan_gnome_pam_removal "$backup_file"; then
    echo "Error: $gnome_pam_issue" >&2
    return 1
  fi
  if ! plan_keyring_pam_removal "$backup_file"; then
    echo "Error: $keyring_pam_issue" >&2
    return 1
  fi
  if ! plan_pam_cleanup 0 "$gnome_config_in_use"; then
    echo "Error: $pam_cleanup_issue" >&2
    return 1
  fi
  if [[ -f "$backup_file" && ! -L "$backup_file" ]]; then
    if [[ -e "$LOGIN_FILE" && ! -f "$LOGIN_FILE" ]]; then
      echo "Error: $LOGIN_FILE is not a regular file." >&2
      return 1
    elif [[ ! -e "$LOGIN_FILE" ]]; then
      local pam_backup_issue=""
      if ! validate_missing_login_pam_backup "$backup_file"; then
        echo "Error: $pam_backup_issue" >&2
        return 1
      fi
    else
      local -a pam_sed=("${gnome_pam_sed[@]}" "${keyring_pam_sed[@]}") pam_stream_cmd=(cat -- "$LOGIN_FILE") pipe_status=()
      if [[ ${#pam_sed[@]} -gt 0 ]]; then
        pam_stream_cmd=(sed "${pam_sed[@]}" -- "$LOGIN_FILE")
      fi
      if "${pam_stream_cmd[@]}" | pam_matches_backup_stream "$backup_file"; then
        pipe_status=("${PIPESTATUS[@]}")
      else
        pipe_status=("${PIPESTATUS[@]}")
      fi
      # The comparison first: when it stops early, the program writing to it dies of SIGPIPE.
      if [[ ${pipe_status[1]} -ne 0 && ${pipe_status[1]} -ne 1 ]]; then
        echo "Error: Cannot compare $LOGIN_FILE against $backup_file." >&2
        return 1
      elif [[ ${pipe_status[0]} -ne 0 ]]; then
        return 1
      fi
    fi
  fi
}

# Return 0 when shared login state is present, 1 when definitely absent, or 2 when
# LOGIN_FILE or POLKIT_RULE cannot be inspected (setting caller-local unowned_probe_reason
# to "pam" or "polkit").
shared_login_state_present() {
  local file pam_rc=0 polkit_rc=0
  unowned_probe_reason=""
  for file in "${LOGIN_FILE}.lightxdm.bak" "${LOGIN_FILE}".lightxde.bak.* "$@" \
    "$OVERRIDE_DIR/lightxdm-autologin.conf" "${POLKIT_RULE}.lightxdm.bak" "${POLKIT_RULE}.lightxdm.absent"; do
    [[ -e "$file" || -L "$file" ]] && return 0
  done
  ! disk_password_hook_present || return 0
  if [[ -f "$LOGIN_FILE" ]]; then
    if [[ ! -r "$LOGIN_FILE" ]]; then
      unowned_probe_reason="pam"
      return 2
    fi
    grep -Fxq -f <(printf '%s\n' "$GNOME_PAM_MARKER" "${LIGHTXDM_KEYRING_LINES[@]}" "${LIGHTXDM_DISK_PASSWORD_LINES[@]}") -- "$LOGIN_FILE" 2>/dev/null || pam_rc=$?
    if [[ $pam_rc -eq 0 ]]; then
      return 0
    elif [[ $pam_rc -ne 1 ]]; then
      unowned_probe_reason="pam"
      return 2
    fi
  fi
  if is_legacy_autologin_override "$OVERRIDE_DIR/override.conf" ||
    is_lightxdm_prompt_dropin "$OVERRIDE_DIR/10-lightxdm-prompt.conf"; then
    return 0
  fi
  polkit_rule_match_status "$POLKIT_RULE" || polkit_rc=$?
  if [[ $polkit_rc -eq 0 || $polkit_rc -eq 1 ]]; then
    return "$polkit_rc"
  fi
  unowned_probe_reason="polkit"
  return 2
}

# True when a run through sudo works on the files of this one. That run takes the home folder from the account database
# and loses XDG_STATE_HOME, which the record of an install replaces (older installations have none). It also loses ZDOTDIR
# and XDG_CONFIG_HOME, which lead to a start block that no record names.
root_finds_this_home() {
  # shellcheck disable=SC2034  # saved_state_home is scoped for resolve_uninstall_state_dir in lib/uninstall-home.sh
  local home state_dir saved_state_home own_state_dir
  home="$(getent passwd "$EUID")" || return 1
  IFS=: read -r _ _ _ _ _ home _ <<<"$home"
  [[ -n "$home" && "${HOME:-}" -ef "$home" && ( -z "${ZDOTDIR:-}" || "$ZDOTDIR" -ef "$home" ) &&
    ( -z "${XDG_CONFIG_HOME:-}" || "$XDG_CONFIG_HOME" -ef "$home/.config" ) ]] || return 1
  resolve_uninstall_state_dir "$home"
  own_state_dir="$state_dir"
  XDG_STATE_HOME="" resolve_uninstall_state_dir "$home"
  [[ "$state_dir" == "$own_state_dir" ]]
}

main() {
  local keyring_only=0 dry_run=0 json_mode=0 arg
  local target_uid="" target_gid="" actor_uid shared_login=0 owner_lock_fd before_sudo=0
  local usage
  usage="Usage: $(packaged_cmd uninstall.sh || printf 'bash %s' "$0") [-h|--help] [--keyring-only] [--dry-run [--json]]"
  for arg in "$@"; do
    case "$arg" in
      -h | --help)
        echo "$usage"
        echo "  --keyring-only  remove only the keyring lines lightXDM added to /etc/pam.d/login (for switching to autologin)"
        echo "  --dry-run       preview the changes uninstall would make without modifying files or systemd units (no sudo needed for readable files)"
        echo "  --json          emit machine-readable JSON on stdout (requires --dry-run; implies no writes or prompts)"
        echo "Run it from your user account: where it needs root, it asks for the sudo password in a terminal. Anywhere else, start it with sudo."
        echo "As root without sudo, set TARGET_HOME=/home/<user>."
        echo "For an older installation with a custom state directory, supply the target user's absolute XDG_STATE_HOME."
        echo "The machine login owner also rolls back shared settings. Other accounts can remove their own home configuration without sudo."
        exit 0
        ;;
      --keyring-only)
        keyring_only=1
        ;;
      --dry-run)
        dry_run=1
        ;;
      --json)
        json_mode=1
        ;;
      *)
        option_error "Unknown option: $arg" uninstall.sh
        ;;
    esac
  done

  if [[ $json_mode -eq 1 && $dry_run -eq 0 ]]; then
    option_error "--json requires --dry-run." uninstall.sh
  fi

  check_state_file_parents "$MACHINE_OWNER_FILE" || return 1
  if [[ $EUID -ne 0 && $dry_run -eq 0 ]]; then
    inspect_machine_owner
    if [[ $keyring_only -eq 1 || "$MACHINE_OWNER_UID" == unknown ]] || machine_owner_matches "$EUID"; then
      if [[ "$MACHINE_OWNER_UID" == unknown ]]; then
        log "$OWNER_NOTE"
      fi
      if ! can_restart_with_sudo || { [[ $keyring_only -eq 0 ]] && ! root_finds_this_home; }; then
        echo "Please run as root (with sudo)." >&2
        exit 1
      fi
      # The checks below still refuse what root would, before sudo asks for the password.
      before_sudo=1
    elif [[ -n "${TARGET_HOME:-}" && "$TARGET_HOME" != "${HOME:-}" ]]; then
      log "Run without TARGET_HOME to remove your own home configuration."
      return 1
    fi
    target_uid="$EUID"
  fi

  # --keyring-only touches only PAM, so it needs no target home.
  if [[ $keyring_only -eq 0 ]]; then
    local passwd_entry="" account_uid home_user="" home_fix env_name env_value
    # Only a root run acts for SUDO_USER; under `sudo -u <user>` SUDO_USER names the invoking user, not the target.
    if [[ -z "${TARGET_HOME:-}" && $EUID -eq 0 && -n "${SUDO_USER:-}" && "$SUDO_USER" != -* ]]; then
      if passwd_entry="$(getent passwd "$SUDO_USER")"; then
        IFS=: read -r home_user _ target_uid _ _ TARGET_HOME _ <<<"$passwd_entry"
        if [[ "$target_uid" == "0" ]]; then
          echo "Error: Refusing to uninstall for root. Run with sudo from your user account, or set TARGET_HOME." >&2
          exit 1
        fi
      fi
    fi

    if [[ -z "${TARGET_HOME:-}" && $EUID -ne 0 ]]; then
      TARGET_HOME="${HOME:-}"
      target_uid="$EUID"
    fi

    if [[ -z "${TARGET_HOME:-}" ]]; then
      echo "Error: Could not determine target user home directory. Run with sudo from your user account, or set TARGET_HOME." >&2
      exit 1
    fi

    TARGET_HOME="$(normalize_home_path "$TARGET_HOME")"
    # Follow a home path with a symlink only root can change, as install.sh does, so the paths match what it wrote.
    # An explicit TARGET_HOME selects its owner. Verify any replacement against an independently
    # known account UID or the non-root caller's UID.
    local home_uid="${target_uid:-$EUID}" want_uid="$target_uid"
    if [[ -z "$want_uid" && -z "$passwd_entry" ]]; then
      want_uid="any"
    fi
    if ! home_link_is_trusted --if-linked "$TARGET_HOME" "$want_uid"; then
      if [[ ! -d "$HOME_LINK_REAL" ]]; then
        echo "Error: Refusing symlinked target home directory: $TARGET_HOME" >&2
        exit 1
      fi
      if [[ -n "$target_uid" && $EUID -ne 0 && -z "$home_user" ]]; then
        home_user="$(id -un 2>/dev/null)" || home_user=""
      fi
      home_fix="Correct the account's home directory to one owned by that user with parent directories controlled by root"
      if [[ "$home_uid" != 0 ]] && (home_link_is_trusted "$HOME_LINK_REAL" "$home_uid"); then
        if [[ -n "$home_user" ]]; then
          printf -v home_fix 'Fix that, or point the home at the real directory: with %s logged out, run as root: usermod -d %q %q' \
            "$home_user" "$HOME_LINK_REAL" "$home_user"
        else
          printf -v home_fix 'Fix that, or set TARGET_HOME=%q' "$HOME_LINK_REAL"
        fi
      fi
      local link_rel="resolves through a symlink to"
      [[ ! -L "$TARGET_HOME" ]] || link_rel="is a symlink to"
      echo "Error: Refusing symlinked target home directory: $TARGET_HOME $link_rel $HOME_LINK_REAL, and $HOME_LINK_ISSUE; lightXDM follows a home symlink only when root alone controls it. $home_fix." >&2
      exit 1
    elif [[ -n "$HOME_LINK_REAL" ]]; then
      # Home cleanup reads shell hook and GPG autostart paths and the dotfile record.
      for env_name in ZDOTDIR XDG_CONFIG_HOME XDG_STATE_HOME; do
        env_value="${!env_name-}"
        if [[ "$env_value" == "$TARGET_HOME" || "$env_value" == "$TARGET_HOME/"* ]]; then
          printf -v "$env_name" '%s' "$HOME_LINK_REAL${env_value#"$TARGET_HOME"}"
        fi
      done
      TARGET_HOME="$HOME_LINK_REAL"
    fi
    if [[ ! -d "$TARGET_HOME" ]]; then
      echo "Error: Target home directory does not exist: $TARGET_HOME" >&2
      exit 1
    fi
    if [[ $dry_run -eq 0 && $EUID -ne 0 && $before_sudo -eq 0 && ! -O "$TARGET_HOME" ]]; then
      log "UID $EUID does not own $TARGET_HOME."
      return 1
    fi
    if [[ $EUID -eq 0 || -z "$target_uid" ]]; then
      # An explicit TARGET_HOME selects its owner, even when sudo was invoked by another user.
      if [[ -z "$passwd_entry" ]]; then
        if ! target_uid="$(stat -c %u -- "$TARGET_HOME")" || ! passwd_entry="$(getent passwd "$target_uid")"; then
          echo "Error: Could not resolve the account owning $TARGET_HOME." >&2
          return 1
        fi
      fi
      IFS=: read -r _ _ account_uid target_gid _ <<<"$passwd_entry"
      if [[ "$account_uid" != "$target_uid" || ! "$target_uid" =~ ^[1-9][0-9]*$ || ! "$target_gid" =~ ^[1-9][0-9]*$ ]]; then
        echo "Error: Could not resolve a non-root UID and GID for $TARGET_HOME." >&2
        return 1
      fi
    fi
  fi

  actor_uid="$(login_actor_uid)" || return 1
  [[ $keyring_only -eq 0 ]] || target_uid="$actor_uid"
  inspect_machine_owner
  if machine_owner_matches "$target_uid" "$actor_uid"; then
    shared_login=1
    if [[ $dry_run -eq 0 && $before_sudo -eq 0 ]]; then
      # Ownership may have changed since the initial privilege check.
      if [[ $EUID -ne 0 ]]; then
        echo "Please run as root (with sudo)." >&2
        return 1
      fi
      lock_machine_owner || return 1
      machine_owner_matches "$target_uid" "$actor_uid" || shared_login=0
    fi
  fi
  # A root uninstall without a valid owner probes all shared records for a legacy install.
  local probe_unowned=0 state_file state_files=()
  if [[ ( $EUID -eq 0 || ( $before_sudo -eq 1 && "$MACHINE_OWNER_UID" != unknown ) ) && ! "$MACHINE_OWNER_UID" =~ ^[1-9][0-9]*$ ]]; then
    probe_unowned=1
  fi
  if [[ $shared_login -eq 1 || $probe_unowned -eq 1 ]]; then
    state_files=("$PAM_KEYRING_STATE")
    if [[ $keyring_only -eq 0 || $probe_unowned -eq 1 ]]; then
      state_files+=("$PAM_LOGIN_BASE_STATE" "$GNOME_SESSION_TYPE_DEST" "$DM_STATE_FILE")
    fi
    for state_file in "${state_files[@]}"; do
      check_state_file_parents "$state_file" || return 1
    done
  fi
  local dm_units=() dm_records=() polkit_plan="" polkit_issue=""
  # What follows changes files or reads some that only root may read.
  if [[ $before_sudo -eq 1 && ( $shared_login -eq 1 || "$MACHINE_OWNER_UID" == unknown ) ]]; then
    if [[ $keyring_only -eq 0 && $shared_login -eq 1 ]]; then
      [[ ! -r "$DM_STATE_FILE" ]] || read_dm_records || return 1
      if ! plan_polkit_rollback 1; then
        echo "Error: $polkit_issue" >&2
        return 1
      fi
    fi
    restart_with_sudo uninstall.sh "$@"
  fi
  local owner_blocked_issue="" unowned_probe_issue="" unowned_probe_reason="" unowned_probe_rc=0
  if [[ $shared_login -eq 0 ]]; then
    if [[ $probe_unowned -eq 1 ]]; then
      shared_login_state_present "${state_files[@]}" || unowned_probe_rc=$?
      if [[ $unowned_probe_rc -eq 0 ]]; then
        owner_blocked_issue="Shared login settings are still installed without a valid owner record at $MACHINE_OWNER_FILE."
        if [[ "$MACHINE_OWNER_UID" != none ]]; then
          OWNER_NOTE+=" After correcting the owner record, run sudo $(script_cmd install.sh) --set-owner <user>."
        fi
        OWNER_NOTE+=" Then run the uninstall again from the owner's account."
        if [[ $dry_run -eq 0 ]]; then
          log "Error: $owner_blocked_issue"
          log "$OWNER_NOTE"
          return 1
        fi
      elif [[ $unowned_probe_rc -eq 1 ]]; then
        OWNER_NOTE+=" Skipping shared rollback for target UID $target_uid (invoking UID $actor_uid)."
      else
        if [[ "$unowned_probe_reason" == pam ]]; then
          unowned_probe_issue="Cannot check $LOGIN_FILE for lightXDM PAM lines to verify whether shared login settings are installed without a valid owner record at $MACHINE_OWNER_FILE. Review $LOGIN_FILE before uninstalling."
        else
          unowned_probe_issue="Cannot compare $POLKIT_RULE against lightXDM Polkit rules to verify whether shared login settings are installed without a valid owner record at $MACHINE_OWNER_FILE. Review $POLKIT_RULE before uninstalling."
        fi
        if [[ $dry_run -eq 0 ]]; then
          log "Error: $unowned_probe_issue"
          log "$OWNER_NOTE"
          return 1
        fi
      fi
    else
      OWNER_NOTE+=" Skipping shared rollback for target UID $target_uid (invoking UID $actor_uid)."
    fi
  fi
  if [[ $dry_run -eq 0 ]]; then
    log "$OWNER_NOTE"
    if [[ $shared_login -eq 0 ]]; then
      [[ $keyring_only -eq 0 ]] || return 1
      uninstall_home || return $?
      echo "Home uninstall complete."
      return 0
    fi
  fi

  local BACKUP_FILE="${LOGIN_FILE}.lightxdm.bak"
  if [[ $shared_login -eq 1 ]]; then
    BACKUP_FILE="$(login_pam_backup)" || return 1
  fi

  if [[ $dry_run -eq 1 ]]; then
    DRY_RUN_JSON="$json_mode"
    preview_uninstall "$keyring_only" "$BACKUP_FILE" "$owner_blocked_issue" "$unowned_probe_issue" "$unowned_probe_reason"
    exit 0
  fi

  if [[ $keyring_only -eq 0 ]]; then
    read_dm_records || return 1
    if ! plan_polkit_rollback 0; then
      check_login_pam_before_polkit_error "$BACKUP_FILE" || return 1
      echo "Error: $polkit_issue" >&2
      return 1
    fi
  fi

  if [[ $keyring_only -eq 0 ]] && { disk_password_pam_present 0 || disk_password_hook_present; }; then
    # Verify PAM planning before removing the disk password lines so errors stop before any write.
    check_login_pam_before_polkit_error "$BACKUP_FILE" || return 1
    disable_disk_password || return 1
  fi

  # Judged first: uninstall_login_pam removes a backup it has restored.
  local unproven_lines
  unproven_lines="$(unproven_keyring_lines_warning "$BACKUP_FILE" keeps)"
  uninstall_login_pam "$keyring_only" "$BACKUP_FILE" || return 1
  if [[ -n "$unproven_lines" ]]; then
    echo "$unproven_lines" >&2
  elif [[ $keyring_only -eq 1 ]]; then
    warn_remaining_keyring_pam
  fi

  if [[ $keyring_only -eq 1 ]]; then
    echo "Done (--keyring-only): dotfiles, autologin, the Polkit rule and display managers are unchanged."
    local autologin_status
    autologin_status="$(OVERRIDE_DIR="${OVERRIDE_DIR:-/etc/systemd/system/getty@tty1.service.d}" bash "$SCRIPT_DIR/enable-autologin.sh" --status 2>/dev/null)"
    if [[ "$autologin_status" != "enabled for"* && "$autologin_status" != *"still enables autologin."* ]]; then
      echo "To log in on TTY1 without a password, run: $(script_cmd enable-autologin.sh) $(autologin_hint_user)"
    fi
    exit 0
  fi

  # Save the owner record path before the autologin subshell re-applies common.sh.
  local owner_file="$MACHINE_OWNER_FILE"
  # Remove the autologin drop-in and any legacy lightXDM-written override.conf (OVERRIDE_DIR
  # selects the getty@tty1 drop-in directory); a failed daemon-reload stops the uninstall.
  (
    # The full rollback already holds the exclusive machine owner lock.
    . "$SCRIPT_DIR/enable-autologin.sh"
    disable_autologin 0
  )

  # Restore the original Polkit rule or remove the installed rule using the pre-checked plan
  case "$polkit_plan" in
    restore-from-backup)
      echo "Restoring $POLKIT_RULE from backup..."
      mv -T -- "${POLKIT_RULE}.lightxdm.bak" "$POLKIT_RULE"
      ;;
    save-edited-and-restore-from-backup)
      save_edited_dotfile "$POLKIT_RULE"
      echo "Restoring $POLKIT_RULE from backup..."
      mv -T -- "${POLKIT_RULE}.lightxdm.bak" "$POLKIT_RULE"
      ;;
    remove-absent-marker)
      rm -f -- "${POLKIT_RULE}.lightxdm.absent"
      ;;
    remove-with-absent)
      echo "Removing Polkit rule..."
      rm -f -- "$POLKIT_RULE"
      rm -f -- "${POLKIT_RULE}.lightxdm.absent"
      ;;
    save-edited-and-remove-absent)
      save_edited_dotfile "$POLKIT_RULE"
      rm -f -- "${POLKIT_RULE}.lightxdm.absent"
      ;;
    remove)
      echo "Removing Polkit rule..."
      rm -f -- "$POLKIT_RULE"
      ;;
    keep)
      echo "Keeping $POLKIT_RULE (not an unmodified lightXDM rule)."
      ;;
    absent)
      echo "No Polkit rule found; skipping."
      ;;
    *)
      echo "Error: ${polkit_issue:-Cannot compare $POLKIT_RULE against lightXDM Polkit rules. Review $POLKIT_RULE before uninstalling.}" >&2
      return 1
      ;;
  esac

  local home_cleanup_status=0
  uninstall_home || home_cleanup_status=$?

  # Re-enable only display managers disabled by the installer
  local re_enabled=() failed=() dm_dir
  reenable_recorded_display_managers
  # Judged from the units re-enabled: none when the record is a link or missing.
  moved_display_manager_hint "${re_enabled[@]}" >&2 || true
  if [[ ${#failed[@]} -eq 0 ]]; then
    if [[ $home_cleanup_status -eq 0 ]]; then
      rm -f -- "$owner_file" "${owner_file%/*}/lock"
    fi
    # Keep the directory of the owner record.
    if [[ ! "$dm_dir" -ef "${owner_file%/*}" ]]; then
      rmdir --ignore-fail-on-non-empty "$dm_dir" 2>/dev/null || true
    fi
  fi

  if [[ $home_cleanup_status -ne 0 ]]; then
    echo "Error: Home cleanup did not finish. Fix the files named in the warnings above and run the uninstall again." >&2
    return "$home_cleanup_status"
  elif [[ ${#failed[@]} -gt 0 ]]; then
    exit 1
  elif [[ ${#re_enabled[@]} -gt 0 ]]; then
    echo "Uninstall complete. Reboot to return to ${re_enabled[*]} (enabled for the next boot, not started now)."
  else
    echo "Uninstall complete. Changes will take effect at the next login or reboot."
  fi
  if [[ -f "$BACKUP_FILE" && ! -L "$BACKUP_FILE" ]]; then
    kept_login_backup_hint "$BACKUP_FILE"
  fi
}

# Run only when executed directly, so tests can source the helpers.
if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
  main "$@"
fi
