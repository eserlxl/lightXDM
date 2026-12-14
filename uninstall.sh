#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2025-2026 Eser KUBALI
# SPDX-License-Identifier: GPL-3.0-or-later
# uninstall.sh: Revert changes made by install scripts (PAM, autologin, Polkit)
# shellcheck source-path=SCRIPTDIR
set -e

SCRIPT_DIR="$(CDPATH='' cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
. "$(dirname "${BASH_SOURCE[0]}")/lib/common.sh"
LOGIN_FILE="${LOGIN_FILE:-/etc/pam.d/login}"
# Every keyring line lightXDM ever appended to the login file; install.sh keeps an identical list.
readonly LIGHTXDM_KEYRING_LINES=(
  "auth       optional   pam_kwallet5.so"
  "session    optional   pam_kwallet5.so force_run"
  "auth       optional   pam_gnome_keyring.so"
  "auth       optional   pam_gnome_keyring.so auto_start"
  "session    optional   pam_gnome_keyring.so auto_start"
)
readonly GNOME_SESSION_TYPE_DEST="${GNOME_SESSION_TYPE_DEST:-/etc/lightxdm/gnome-session-type.conf}"
readonly GNOME_PAM_MARKER='# lightXDM: GNOME on TTY1 needs a wayland session type (uninstall.sh removes this)'
DM_STATE_FILE="${DM_STATE_FILE:-/etc/lightxdm/disabled-display-managers}"
DISPLAY_MANAGER_LINK="${DISPLAY_MANAGER_LINK:-/etc/systemd/system/display-manager.service}"
PAM_KEYRING_STATE="${PAM_KEYRING_STATE:-/etc/lightxdm/pam-keyring}"
PAM_LOGIN_BASE_STATE="${PAM_LOGIN_BASE_STATE:-/etc/lightxdm/pam-login-base}"
POLKIT_RULE="${POLKIT_RULE:-/etc/polkit-1/rules.d/49-nopasswd.rules}"
OVERRIDE_DIR="${OVERRIDE_DIR:-/etc/systemd/system/getty@tty1.service.d}"

# Hashes of the Polkit rules older lightXDM versions installed at this path (git history of
# polkit/49-nopasswd.rules), pinned so an edit to that file cannot hide a copy users still have.
LIGHTXDM_OLD_POLKIT_HASHES=(
  b40b6310d9bd99611c1954dfbc28a18f3c8a579eacac9deb12b39806dc5ce01e
  dad6a3771ac75a4411fb4bff0a000ac97140b4d62b99919ea167c02a10f39aa6
  4bc421259361fb23b640176b88ea7df8a3c30e841fe38be2c24d48d5132f6262
  b6073bfb5c36b1df6f03a7e274646e4a2d71dcb5467855a0a4641b8a30c2dad4
  d7e2e00acab61ca5c7d081f86705d699fa81b4da85c6d4e8bdfc88cda1234fc2
  154c72602e1e8667b94446a2370dadff5f8328534572965f48788c76272fb43f
  5f0b2207f050dd9f56f748c54cb2956abbc894f5bb85aecc47cdbee230316b2a
)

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
  local obj
  printf -v obj '{"dotfile": %s, "path": %s, "action": %s, "remove_pending_update": %s, "remove_past_backup": %s, "remove_absent_marker": %s, "edited_backup": %s}' \
    "$(json_str "$dotfile")" \
    "$(json_str "$path")" \
    "$(json_str "$action")" \
    "$rm_new" \
    "$rm_past" \
    "$rm_absent" \
    "$(json_str_or_null "$edited_backup")"
  DRY_DOTFILE_JSON+=("$obj")
}

append_dry_shell_hook_json() {
  local path="$1" status="$2" obj
  printf -v obj '{"path": %s, "status": %s}' "$(json_str "$path")" "$(json_str "$status")"
  DRY_SHELL_HOOK_JSON+=("$obj")
}

append_dry_state_file_json() {
  local name="$1" path="$2" status="$3" obj
  printf -v obj '{"name": %s, "path": %s, "status": %s}' "$(json_str "$name")" "$(json_str "$path")" "$(json_str "$status")"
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

# True for a regular file equal to any rule an older lightXDM version installed.
is_lightxdm_polkit_rule() {
  local path="$1" hash old
  [[ -f "$path" && ! -L "$path" && -r "$path" ]] || return 1
  hash="$(sha256sum < "$path")"
  hash="${hash%% *}"
  for old in "${LIGHTXDM_OLD_POLKIT_HASHES[@]}"; do
    [[ "$hash" == "$old" ]] && return 0
  done
  return 1
}

. "$(dirname "${BASH_SOURCE[0]}")/lib/uninstall-home.sh"
. "$(dirname "${BASH_SOURCE[0]}")/lib/uninstall-pam.sh"
. "$(dirname "${BASH_SOURCE[0]}")/lib/uninstall-display-managers.sh"
. "$(dirname "${BASH_SOURCE[0]}")/lib/uninstall-preview.sh"

shared_login_state_present() {
  local file
  for file in "${LOGIN_FILE}.lightxdm.bak" "${LOGIN_FILE}".lightxde.bak.* "$@" \
    "$OVERRIDE_DIR/lightxdm-autologin.conf" "${POLKIT_RULE}.lightxdm.bak" "${POLKIT_RULE}.lightxdm.absent"; do
    [[ -e "$file" || -L "$file" ]] && return 0
  done
  if [[ -f "$LOGIN_FILE" && -r "$LOGIN_FILE" ]] &&
    grep -Fxq -f <(printf '%s\n' "$GNOME_PAM_MARKER" "${LIGHTXDM_KEYRING_LINES[@]}") -- "$LOGIN_FILE"; then
    return 0
  fi
  is_legacy_autologin_override "$OVERRIDE_DIR/override.conf" || is_lightxdm_polkit_rule "$POLKIT_RULE"
}

main() {
  local keyring_only=0 dry_run=0 json_mode=0 arg
  local target_uid="" target_gid="" actor_uid shared_login=0 owner_lock_fd
  local usage="Usage: sudo bash $0 [-h|--help] [--keyring-only] [--dry-run [--json]]"
  for arg in "$@"; do
    case "$arg" in
      -h | --help)
        if [[ $# -ne 1 ]]; then
          echo "Unknown option: $*" >&2
          echo "$usage" >&2
          exit 1
        fi
        echo "$usage"
        echo "  --keyring-only  remove only the keyring lines lightXDM added to /etc/pam.d/login (for switching to autologin)"
        echo "  --dry-run       preview the changes uninstall would make without modifying files or systemd units (no sudo needed for readable files)"
        echo "  --json          emit machine-readable JSON on stdout (requires --dry-run; implies no writes or prompts)"
        echo "Run it with sudo from your user account; as root without sudo, set TARGET_HOME=/home/<user>."
        echo "For an older installation with a custom state directory, supply the target user's absolute XDG_STATE_HOME."
        echo "The machine login owner also rolls back shared settings. Other accounts can remove their own home configuration without sudo."
        exit 0
        ;;
      --keyring-only)
        if [[ $keyring_only -eq 1 ]]; then
          echo "Duplicate option: $arg" >&2
          echo "$usage" >&2
          exit 1
        fi
        keyring_only=1
        ;;
      --dry-run)
        if [[ $dry_run -eq 1 ]]; then
          echo "Duplicate option: $arg" >&2
          echo "$usage" >&2
          exit 1
        fi
        dry_run=1
        ;;
      --json)
        if [[ $json_mode -eq 1 ]]; then
          echo "Duplicate option: $arg" >&2
          echo "$usage" >&2
          exit 1
        fi
        json_mode=1
        ;;
      *)
        echo "Unknown option: $*" >&2
        echo "$usage" >&2
        exit 1
        ;;
    esac
  done

  if [[ $json_mode -eq 1 && $dry_run -eq 0 ]]; then
    echo "--json requires --dry-run." >&2
    echo "$usage" >&2
    exit 1
  fi

  check_state_file_parents "$MACHINE_OWNER_FILE" || return 1
  if [[ $EUID -ne 0 && $dry_run -eq 0 ]]; then
    inspect_machine_owner
    if [[ $keyring_only -eq 1 || "$MACHINE_OWNER_UID" == unknown ]] || machine_owner_matches "$EUID"; then
      if [[ "$MACHINE_OWNER_UID" == unknown ]]; then
        log "$OWNER_NOTE"
      fi
      echo "Please run as root (with sudo)."
      exit 1
    fi
    if [[ -n "${TARGET_HOME:-}" && "$TARGET_HOME" != "${HOME:-}" ]]; then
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
    if [[ $dry_run -eq 0 && $EUID -ne 0 && ! -O "$TARGET_HOME" ]]; then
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
    if [[ $dry_run -eq 0 ]]; then
      # Ownership may have changed since the initial privilege check.
      if [[ $EUID -ne 0 ]]; then
        echo "Please run as root (with sudo)."
        return 1
      fi
      lock_machine_owner || return 1
      machine_owner_matches "$target_uid" "$actor_uid" || shared_login=0
    fi
  fi
  # A root uninstall without a valid owner probes all shared records for a legacy install.
  local probe_unowned=0 state_file state_files=()
  if [[ $EUID -eq 0 && ! "$MACHINE_OWNER_UID" =~ ^[1-9][0-9]*$ ]]; then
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
  local owner_blocked_issue=""
  if [[ $shared_login -eq 0 ]]; then
    if [[ $probe_unowned -eq 1 ]] && shared_login_state_present "${state_files[@]}"; then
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
    preview_uninstall "$keyring_only" "$BACKUP_FILE" "$owner_blocked_issue"
    exit 0
  fi

  local dm_units=() dm_records=()
  if [[ $keyring_only -eq 0 ]]; then
    read_dm_records || return 1
  fi

  uninstall_login_pam "$keyring_only" "$BACKUP_FILE" || return 1

  if [[ $keyring_only -eq 1 ]]; then
    warn_remaining_keyring_pam
    echo "Done (--keyring-only): dotfiles, autologin, the Polkit rule and display managers are unchanged."
    local autologin_status
    autologin_status="$(OVERRIDE_DIR="${OVERRIDE_DIR:-/etc/systemd/system/getty@tty1.service.d}" bash "$SCRIPT_DIR/enable-autologin.sh" --status 2>/dev/null)"
    if [[ "$autologin_status" != "enabled for"* && "$autologin_status" != *"still enables autologin."* ]]; then
      echo "To log in on TTY1 without a password, run: sudo $(printf 'bash %q' "$SCRIPT_DIR/enable-autologin.sh") $(autologin_hint_user)"
    fi
    exit 0
  fi

  # Save the owner record path and lock fd before the autologin subshell re-applies common.sh.
  local owner_file="$MACHINE_OWNER_FILE" lock_fd="$owner_lock_fd"
  # Remove the autologin drop-in and any legacy lightXDM-written override.conf (OVERRIDE_DIR
  # selects the getty@tty1 drop-in directory); a failed daemon-reload stops the uninstall.
  (
    # The full rollback already holds the exclusive machine owner lock.
    . "$SCRIPT_DIR/enable-autologin.sh"
    disable_autologin 0
  )

  # Restore the original Polkit rule or remove the installed rule
  if [[ -e "${POLKIT_RULE}.lightxdm.bak" || -L "${POLKIT_RULE}.lightxdm.bak" ]]; then
    if [[ -L "$POLKIT_RULE" ]] ||
      { [[ -e "$POLKIT_RULE" ]] && ! is_lightxdm_polkit_rule "$POLKIT_RULE"; }; then
      save_edited_dotfile "$POLKIT_RULE"
    fi
    echo "Restoring $POLKIT_RULE from backup..."
    mv -T -- "${POLKIT_RULE}.lightxdm.bak" "$POLKIT_RULE"
  elif [[ -e "${POLKIT_RULE}.lightxdm.absent" || -L "${POLKIT_RULE}.lightxdm.absent" ]]; then
    if [[ -e "$POLKIT_RULE" || -L "$POLKIT_RULE" ]]; then
      if is_lightxdm_polkit_rule "$POLKIT_RULE"; then
        echo "Removing Polkit rule..."
        rm -f "$POLKIT_RULE"
      else
        save_edited_dotfile "$POLKIT_RULE"
      fi
    fi
    rm -f -- "${POLKIT_RULE}.lightxdm.absent"
  elif is_lightxdm_polkit_rule "$POLKIT_RULE"; then
    echo "Removing Polkit rule..."
    rm -f "$POLKIT_RULE"
  elif [[ -e "$POLKIT_RULE" || -L "$POLKIT_RULE" ]]; then
    echo "Keeping $POLKIT_RULE (not an unmodified lightXDM rule)."
  else
    echo "No Polkit rule found; skipping."
  fi

  local home_cleanup_status=0
  uninstall_home || home_cleanup_status=$?

  # Re-enable only display managers disabled by the installer
  local re_enabled=() failed=() dm_dir
  IFS= read -r -d '' dm_dir < <(dirname -z -- "$DM_STATE_FILE") || return 1
  if [[ -L "$DM_STATE_FILE" ]]; then
    rm -f -- "$DM_STATE_FILE"
  elif [[ -f "$DM_STATE_FILE" ]]; then
    local dm_pending=() dm_left=() dm_unit dm_record dm_idx dm_kept
    for ((dm_idx = ${#dm_units[@]} - 1; dm_idx >= 0; dm_idx--)); do
      dm_unit="${dm_units[$dm_idx]}"
      dm_record="${dm_records[$dm_idx]}"
      if restore_dm_link "$dm_record" 0; then
        [[ "$dm_unit" == *@* ]] || remove_kept_dangling_alias "$dm_unit"
        if systemctl enable "$dm_unit"; then
          re_enabled+=("$dm_unit")
          continue
        fi
        # A name-only record can be retired when the unit was removed or masked since install.
        if [[ "$dm_record" == "$dm_unit" ]]; then
          case "$(systemctl is-enabled "$dm_unit" 2>/dev/null)" in
            not-found) echo "Warning: $dm_unit is not installed any more; skipping it." >&2; continue ;;
            masked | masked-runtime) echo "Warning: $dm_unit is masked; unmask it to use it again." >&2; continue ;;
          esac
        fi
      fi
      dm_pending[dm_idx]="$dm_unit"
    done
    # Only one display manager can own display-manager.service: once one is back, or when it already points
    # at another enabled unit (one enabled since install) or is a unit file of its own (a non-empty regular file, or
    # a link to one outside systemd's unit directories; an empty file is a mask and keeps the record), the rest are
    # warnings. A template instance such as ly@tty1 never takes display-manager.service: it is never kept and never
    # skipped, so its failure stays an error.
    dm_kept="$(first_non_template_unit "${re_enabled[@]}")" || true
    if [[ -z "$dm_kept" ]] && first_non_template_unit "${dm_pending[@]}" >/dev/null; then
      dm_kept="$(other_enabled_display_manager "${dm_units[@]}")" || true
    fi
    # Iterate in original record order. A failed linked unit still needs its target, even if another unit is enabled.
    for dm_idx in "${!dm_pending[@]}"; do
      dm_unit="${dm_pending[$dm_idx]}"
      dm_record="${dm_records[$dm_idx]}"
      if [[ -n "$dm_kept" && "$dm_record" == "$dm_unit" && "$dm_unit" != *@* ]]; then
        echo "Warning: $dm_unit not re-enabled: only one display manager can be enabled; kept $dm_kept." >&2
      else
        failed+=("$dm_unit")
        dm_left+=("$dm_record")
      fi
    done
    if [[ ${#failed[@]} -eq 0 ]]; then
      rm -f -- "$DM_STATE_FILE"
    else
      echo "Failed to re-enable display manager(s): ${failed[*]}" >&2
      # Name the fix when display-manager.service blocks a failed unit, as the preview does; a template instance never
      # takes it, and the fix is the same for every other unit, so it is printed once. dm_block_fix gets no recorded
      # unit to keep: one re-enabled would have cleared these failures, so the link's target was not re-enabled either.
      local dm_why dm_fix dm_target
      for dm_unit in "${failed[@]}"; do
        [[ "$dm_unit" != *@* ]] || continue
        dm_block_fix "$dm_unit"
        if [[ -n "$dm_fix" ]]; then
          echo "display-manager.service ${dm_why:-points at $dm_target}, which blocks the re-enable: run '$dm_fix', then run the uninstall again." >&2
          break
        fi
      done
      local dm_tmp=""
      if dm_tmp="$(mktemp "$dm_dir/.disabled-display-managers.XXXXXX")" &&
        printf '%s\n' "${dm_left[@]}" >"$dm_tmp" &&
        chmod 644 -- "$dm_tmp" &&
        mv -Tf -- "$dm_tmp" "$DM_STATE_FILE"; then
        :
      else
        [[ -z "$dm_tmp" ]] || rm -f -- "$dm_tmp" 2>/dev/null || true
        echo "Warning: Could not update $DM_STATE_FILE." >&2
      fi
    fi
  elif [[ -e "$DM_STATE_FILE" ]]; then
    echo "Error: $DM_STATE_FILE is not a regular file." >&2
    return 1
  fi
  # Judged from the units re-enabled: none when the record is a link or missing.
  moved_display_manager_hint "${re_enabled[@]}" >&2 || true
  if [[ ${#failed[@]} -eq 0 ]]; then
    if [[ $home_cleanup_status -eq 0 ]]; then
      rm -f -- "$owner_file"
    fi
    # Keep the directory used for flock, including between uninstall and a fresh install.
    if [[ ! "$dm_dir" -ef "/dev/fd/$lock_fd" ]]; then
      rmdir --ignore-fail-on-non-empty "$dm_dir" 2>/dev/null || true
    fi
  fi

  if [[ $home_cleanup_status -ne 0 ]]; then
    echo "Error: Home cleanup did not finish. Fix the files named in the warnings above and run the uninstall again." >&2
    return "$home_cleanup_status"
  elif [[ ${#failed[@]} -gt 0 ]]; then
    exit 1
  elif [[ ${#re_enabled[@]} -gt 0 ]]; then
    echo "Uninstall complete. Reboot to return to ${re_enabled[*]}: they are enabled for the next boot, not started now."
  else
    echo "Uninstall complete. Changes will take effect at the next login or reboot."
  fi
}

# Run only when executed directly, so tests can source the helpers.
if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
  main "$@"
fi
