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

# Return 0 for a match, 1 for different content, or 2 if the comparison fails.
pam_matches_backup_stream() {
  local backup="$1" stream_sum backup_sum last
  stream_sum="$(sha256sum)" || return 2
  backup_sum="$(sha256sum <"$backup")" || return 2
  if [[ "$stream_sum" == "$backup_sum" ]]; then
    return 0
  fi
  last="$(tail -c 1 -- "$backup")" || return 2
  if [[ -n "$last" ]]; then
    backup_sum="$(set -o pipefail; { cat -- "$backup" && printf '\n'; } | sha256sum)" || return 2
    [[ "$stream_sum" == "$backup_sum" ]] && return 0
  fi
  return 1
}

# Set gnome_pam_sed to whole-block deletions and gnome_config_in_use if a reference
# will survive. On failure, gnome_pam_issue names the file that needs review.
plan_gnome_pam_removal() {
  local backup="$1"
  local tty_gate='session    [success=2 default=ignore] pam_succeed_if.so quiet tty notin tty1:/dev/tty1'
  local user_gate_re='^session    \[success=1 default=ignore\] pam_succeed_if\.so quiet user != [abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._][abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._-]*$'
  local env_line="session    optional   pam_env.so readenv=0 user_readenv=0 conffile=$GNOME_SESSION_TYPE_DEST"
  local files=() lines=() file i user_gate line delta copies
  local -A original_blocks=() extra_copies=()
  if [[ -f "$backup" && ! -L "$backup" ]]; then
    files+=("$backup")
  fi
  if [[ -f "$LOGIN_FILE" ]]; then
    files+=("$LOGIN_FILE")
  fi
  for file in "${files[@]}"; do
    # If login is missing, the restored backup determines whether the config is still in use.
    gnome_config_in_use=0
    if ! mapfile -t lines < "$file"; then
      gnome_pam_issue="Cannot read $file to check the GNOME PAM block."
      return 1
    fi
    # Count copies added since the backup. A block can repeat an original rule
    # verbatim, in which case its independent copy must survive the edit.
    delta=1
    [[ "$file" != "$backup" ]] || delta=-1
    for line in "${lines[@]}"; do
      [[ -z "$line" ]] || extra_copies["$line"]=$(( ${extra_copies[$line]:-0} + delta ))
    done
    for ((i = 0; i < ${#lines[@]}; i++)); do
      if [[ "${lines[i]}" == "$env_line" ]]; then
        gnome_config_in_use=1
      fi
      [[ "${lines[i]}" == "$GNOME_PAM_MARKER" ]] || continue
      user_gate="${lines[i+2]-}"
      if [[ "${lines[i+1]-}" != "$tty_gate" || ! "$user_gate" =~ $user_gate_re || "${lines[i+3]-}" != "$env_line" ]]; then
        if [[ "$file" == "$backup" ]]; then
          # A missing login is restored verbatim, including any edits and their config.
          gnome_config_in_use=1
          continue
        fi
        gnome_pam_issue="Edited lightXDM GNOME block in $file at line $((i + 1)). Review the block before uninstalling."
        return 1
      fi
      if [[ "$file" == "$backup" ]]; then
        original_blocks["$user_gate"]=1
      fi
      if [[ -n "${original_blocks[$user_gate]:-}" ]]; then
        gnome_config_in_use=1
      else
        for line in "${lines[@]:i:4}"; do
          copies="${extra_copies[$line]}"
          if [[ $copies -le 0 ]]; then
            gnome_pam_issue="The GNOME block in $file at line $((i + 1)) contains a rule from $backup with no extra copy. Review the block before uninstalling."
            return 1
          fi
          extra_copies["$line"]=$((copies - 1))
        done
        gnome_pam_sed+=(-e "$((i + 1)),$((i + 4))d")
      fi
      i=$((i + 3))
    done
  done
}

# Check that a backup restoring a missing or dangling LOGIN_FILE still has an active authentication
# rule. Sets pam_backup_issue and returns 1 when the backup must be reviewed instead of restored.
validate_missing_login_pam_backup() {
  local backup="$1" problem
  pam_backup_issue=""
  if ! problem="$(pam_auth_stack_problem < "$backup")"; then
    pam_backup_issue="Cannot read $backup to validate the PAM backup before restoring $LOGIN_FILE. Review $backup before uninstalling."
    return 1
  fi
  if [[ -n "$problem" ]]; then
    pam_backup_issue="PAM backup $backup is $problem; refusing to restore $LOGIN_FILE from it. Review $backup before uninstalling."
    return 1
  fi
}

# A retry or a full uninstall after --keyring-only still needs the original marker
# as evidence that its block predates installation.
restore_login_pam_backup() {
  local backup="$1" preview="${2:-0}" keep=0
  if grep -Fxq -- "$GNOME_PAM_MARKER" "$backup"; then
    keep=1
  elif [[ $? -ne 1 ]]; then
    return 1
  fi
  if [[ $preview -eq 1 ]]; then
    pam_status="restore-from-backup"
    local action="remove backup"
    if [[ $keep -eq 1 ]]; then
      pam_keep_backup=true
      action="keep backup as a record of the original GNOME PAM rules"
    fi
    dry_action "Would restore $LOGIN_FILE from backup ($backup) and $action."
  else
    echo "Restoring $LOGIN_FILE from backup..."
    publish_login_pam_file restore "$backup" || return 1
    if [[ $keep -eq 1 ]]; then
      echo "Keeping $backup as a record of the original GNOME PAM rules."
    else
      rm -f -- "$backup"
    fi
  fi
}

# Validate and load DM_STATE_FILE into the caller's dm_units and dm_records arrays.
# Symlinks (unlinked without reading) and absent paths succeed with empty arrays.
# On failure, sets dm_state_issue for live errors or dry-run preview warnings.
load_dm_state_records() {
  dm_state_issue=""
  dm_units=()
  dm_records=()
  if [[ -L "$DM_STATE_FILE" || ! -e "$DM_STATE_FILE" ]]; then
    return 0
  fi
  if [[ ! -f "$DM_STATE_FILE" ]]; then
    if [[ -d "$DM_STATE_FILE" ]]; then
      dm_state_issue="$DM_STATE_FILE is a directory; expected a regular display manager state file."
    else
      dm_state_issue="$DM_STATE_FILE is not a regular file."
    fi
    return 1
  fi
  if [[ ! -r "$DM_STATE_FILE" ]]; then
    dm_state_issue="Cannot read $DM_STATE_FILE."
    return 1
  fi
  local LC_ALL=C record unit
  while IFS= read -r record || [[ -n "$record" ]]; do
    [[ -n "$record" ]] || continue
    unit="${record%%$'\t'*}"
    # Same service-name check as valid_dm_unit in install.sh.
    if [[ "$unit" != ?*.service || "$unit" == -* || "$unit" == *[!a-zA-Z0-9:_.@\\-]* ]]; then
      dm_units=()
      dm_records=()
      dm_state_issue="Invalid display manager unit name in $DM_STATE_FILE."
      return 1
    fi
    dm_units+=("$unit")
    dm_records+=("$record")
  done < "$DM_STATE_FILE"
}

# Keep the original lines for retries and only pass the unit names to systemctl.
read_dm_records() {
  local dm_state_issue=""
  if ! load_dm_state_records; then
    echo "Error: $dm_state_issue" >&2
    return 1
  fi
}

# Recheck the conditions under which install.sh's linked_unit_file recorded this target.
valid_dm_link_target() {
  local unit="$1" target="$2" resolved dir
  shift 2
  [[ "$target" == /* && "$target" != *[[:cntrl:]]* && "${target##*/}" == "$unit" &&
    "$unit" != display-manager.service && "$unit" != *@?*.service &&
    -f "$target" && -s "$target" && ! -L "$target" ]] || return 1
  resolved="$(readlink -e -- "$target")" || return 1
  for dir in "$@"; do
    [[ "$target" != "$dir"/* && "$resolved" != "$dir"/* ]] || return 1
  done
}

restore_dm_link() {
  local record="$1" preview="$2" unit="${1%%$'\t'*}" target="${1#*$'\t'}" unit_dirs=() link reason
  [[ "$record" != "$unit" ]] || return 0
  IFS=: read -r -a unit_dirs <<<"${SYSTEMD_UNIT_DIRS:-/etc/systemd/system:/run/systemd/system:/usr/local/lib/systemd/system:/usr/lib/systemd/system}"
  link="${unit_dirs[0]}/$unit"
  if ! valid_dm_link_target "$unit" "$target" "${unit_dirs[@]}"; then
    printf -v reason 'Cannot restore %s from the recorded link target %q' "$unit" "$target"
  elif [[ -L "$link" && "$link" -ef "$target" ]]; then
    return 0
  elif [[ -e "$link" || -L "$link" ]]; then
    reason="Cannot restore $unit because $link is already occupied"
  elif [[ $preview -eq 1 ]]; then
    dry_action "Would link $unit to $target before re-enabling it."
    return 0
  elif systemctl link -- "$target"; then
    return 0
  else
    reason="Could not link $unit to $target"
  fi
  if [[ $preview -eq 1 ]]; then
    dry_warn_out "$reason. Uninstall would keep it recorded for retry."
  else
    echo "$reason. Keeping it recorded for retry." >&2
  fi
  return 1
}

# Print the first unit given that is not a template instance such as ly@tty1.service: a template instance
# never takes display-manager.service, so it is never the display manager kept.
first_non_template_unit() {
  local unit
  for unit in "$@"; do
    [[ "$unit" == *@* ]] || { printf '%s\n' "$unit"; return 0; }
  done
  return 1
}

# Print the enabled unit display-manager.service points at (resolved as install.sh does) unless it is
# one of the units given as arguments: the unit there holds the alias, so no other display manager can be
# enabled next to it. A unit file of its own there is a unit that graphical.target starts
# (Wants=display-manager.service), so it prints display-manager.service: a non-empty regular file (an empty one is
# systemd's mask), or a link to one outside systemd's unit directories, which systemd loads as a linked unit file and
# systemctl enable refuses to replace, whatever its target is named. systemd reads such a link by its target made
# absolute, with the directories on its way resolved (links followed) and its last component kept, as install.sh's
# display_manager_unit_file does, so a relative link (as ln -sr writes) or one through a directory link can leave the
# unit path. One that is the file of a unit given, as found in the unit path, is that unit's own alias, which its
# enable accepts (/lib on Arch, a link back to that file, a hard link). So is one whose raw target, made absolute as
# remove_kept_dangling_alias does, lies in the unit path and is named after a unit systemctl is-enabled reports
# enabled, as systemd 262 does. That test reads the unit's state, as the name fallthrough below does, not the units
# given, so the preview (one unit) and the live run (every recorded unit) judge the link alike.
other_enabled_display_manager() {
  local dm_unit dm_raw dm_target dir unit unit_dirs=() own_unit=0 raw_in_path=0
  if [[ -f "$DISPLAY_MANAGER_LINK" && ! -L "$DISPLAY_MANAGER_LINK" ]]; then
    [[ -s "$DISPLAY_MANAGER_LINK" ]] || return 1
    printf '%s\n' display-manager.service
    return 0
  fi
  [[ -L "$DISPLAY_MANAGER_LINK" ]] || return 1
  if [[ -f "$DISPLAY_MANAGER_LINK" && -s "$DISPLAY_MANAGER_LINK" ]] && dm_raw="$(readlink -- "$DISPLAY_MANAGER_LINK")"; then
    [[ "$dm_raw" == /* ]] || dm_raw="${DISPLAY_MANAGER_LINK%/*}/$dm_raw"
    # A target right under / has an empty parent, which readlink fails on with no output: '/<name>' then.
    dm_target="$(readlink -m -- "${dm_raw%/*}")/${dm_raw##*/}"
    mapfile -t unit_dirs < <(systemd-analyze unit-paths 2>/dev/null)
    # Without a unit path to judge by, the link is read by its target's name below.
    [[ ${#unit_dirs[@]} -eq 0 ]] || own_unit=1
    for dir in "${unit_dirs[@]}"; do
      [[ -z "$dir" || "$dm_target" != "$dir"/* ]] || own_unit=0
      [[ -z "$dir" || "$dm_raw" != "$dir"/* ]] || raw_in_path=1
    done
    [[ $own_unit -eq 0 || $raw_in_path -eq 0 ]] ||
      [[ "$(systemctl is-enabled "${dm_raw##*/}" 2>/dev/null || true)" != enabled ]] || own_unit=0
    for unit in "$@"; do
      for dir in "${unit_dirs[@]}"; do
        [[ -n "$dir" && -e "$dir/$unit" ]] || continue
        [[ ! "$DISPLAY_MANAGER_LINK" -ef "$dir/$unit" ]] || own_unit=0
        break
      done
    done
    if [[ $own_unit -eq 1 ]]; then
      printf '%s\n' display-manager.service
      return 0
    fi
  fi
  dm_unit="$(readlink -f -- "$DISPLAY_MANAGER_LINK" 2>/dev/null)" || return 1
  dm_unit="${dm_unit##*/}"
  [[ -n "$dm_unit" && " $* " != *" $dm_unit "* ]] || return 1
  [[ "$(systemctl is-enabled "$dm_unit" 2>/dev/null || true)" == enabled ]] || return 1
  printf '%s\n' "$dm_unit"
}

# Print ENOENT, ELOOP or ENOTDIR when display-manager.service is a link that does not resolve for that reason, the
# errors systemctl enable meets there. stat's message is read in the C locale: uninstall.sh pins none, and
# find -printf %Y reports ENOTDIR as a missing target.
dm_link_errno() {
  local err
  [[ -L "$DISPLAY_MANAGER_LINK" ]] || return 0
  err="$(LC_ALL=C stat -L -- "$DISPLAY_MANAGER_LINK" 2>&1 >/dev/null)" && return 0
  case "$err" in
    *": No such file or directory") echo ENOENT ;;
    *": Too many levels of symbolic links") echo ELOOP ;;
    *": Not a directory") echo ENOTDIR ;;
  esac
}

# systemctl enable keeps a dangling display-manager.service whose target is named after the unit and lies in the unit
# path (systemd-analyze unit-paths), so the unit does not take the alias and an older recorded unit replaces the link
# after it. Remove such a link before unit $1 is re-enabled, unless the unit is masked or gone and so is not re-enabled.
remove_kept_dangling_alias() {
  local unit="$1" target dir
  [[ "$(dm_link_errno)" == ENOENT ]] && target="$(readlink -- "$DISPLAY_MANAGER_LINK")" &&
    [[ "${target##*/}" == "$unit" ]] || return 0
  [[ "$target" == /* ]] || target="${DISPLAY_MANAGER_LINK%/*}/$target"
  while IFS= read -r dir; do
    [[ -n "$dir" && "$target" == "$dir"/* ]] || continue
    case "$(systemctl is-enabled "$unit" 2>/dev/null)" in
      masked | masked-runtime | not-found) ;;
      *) rm -f -- "$DISPLAY_MANAGER_LINK" ;;
    esac
    return 0
  done < <(systemd-analyze unit-paths 2>/dev/null)
}

# Judge what display-manager.service holds when it blocks re-enabling unit $1, for the preview and the live run alike,
# with the recorded units it may keep as the rest of the arguments (the live run passes none). Sets the caller's
# dm_fix to the command that clears the block and dm_why to what is there (empty for a link, which points at
# dm_target), or dm_kept to the recorded unit the link points at when the live run re-enables it (not masked or gone).
# systemctl enable replaces a dangling link (the live run first removes the one it would keep, named after the unit)
# but not one pointing at another existing unit, and removing that link is the fix in every target state: unmasking
# and disabling the target leaves a runtime mask in place and brings back a masked recorded unit. A link that loops or
# whose path passes through a non-directory fails the enable, and removing it is the fix too. A link to /dev/null and
# an empty regular file are systemd's mask. A directory, FIFO, socket or device node there blocks the enable as well,
# and moving it aside to a name with no unit suffix, which systemd ignores, is the fix: as install.sh's move-aside
# remedy does, GNU mv keeps an entry moved aside earlier as .lightxdm-moved.~N~ and -T never moves into a directory.
dm_block_fix() {
  local unit="$1"
  shift
  dm_why="" dm_fix="" dm_target="" dm_kept=""
  if [[ -L "$DISPLAY_MANAGER_LINK" && -e "$DISPLAY_MANAGER_LINK" ]] &&
    dm_target="$(readlink -f -- "$DISPLAY_MANAGER_LINK" 2>/dev/null)"; then
    if [[ "$dm_target" == /dev/null ]]; then
      dm_fix="sudo systemctl unmask display-manager.service"
    elif [[ "${dm_target##*/}" != "$unit" ]]; then
      dm_target="${dm_target##*/}"
      printf -v dm_fix 'sudo rm -- %q' "$DISPLAY_MANAGER_LINK"
      if [[ " $* " == *" $dm_target "* ]]; then
        case "$(systemctl is-enabled "$dm_target" 2>/dev/null || true)" in
          masked | masked-runtime | not-found) ;;
          *) dm_kept="$dm_target" dm_fix="" ;;
        esac
      fi
    fi
  elif [[ -L "$DISPLAY_MANAGER_LINK" ]]; then
    case "$(dm_link_errno)" in
      ELOOP) dm_why="is a symbolic link loop" ;;
      ENOTDIR) dm_why="points through a non-directory" ;;
    esac
    [[ -z "$dm_why" ]] || printf -v dm_fix 'sudo rm -- %q' "$DISPLAY_MANAGER_LINK"
  elif [[ -f "$DISPLAY_MANAGER_LINK" && ! -L "$DISPLAY_MANAGER_LINK" && ! -s "$DISPLAY_MANAGER_LINK" ]]; then
    dm_why="is masked by an empty file" dm_fix="sudo systemctl unmask display-manager.service"
  elif [[ -e "$DISPLAY_MANAGER_LINK" && ! -L "$DISPLAY_MANAGER_LINK" && ! -f "$DISPLAY_MANAGER_LINK" ]]; then
    dm_why="is not a unit file or link"
    [[ ! -d "$DISPLAY_MANAGER_LINK" ]] || dm_why="is a directory, not a unit file or link"
    printf -v dm_fix 'sudo mv -T --backup=numbered -- %q %q' "$DISPLAY_MANAGER_LINK" "$DISPLAY_MANAGER_LINK.lightxdm-moved"
  fi
}

# Print the warning that names the command moving back a display-manager.service moved aside on install.sh's advice,
# when nothing takes its place: display-manager.service is absent and none of the recorded display managers given, those
# the uninstall re-enables (or, in the preview, would), is other than a template instance, which never takes it. Only a
# non-empty regular file, or a link to one, is such a unit: dm_block_fix moves aside a directory or other node for
# blocking the re-enable, and a dangling link starts nothing.
moved_display_manager_hint() {
  local moved="$DISPLAY_MANAGER_LINK.lightxdm-moved"
  [[ -f "$moved" && -s "$moved" && ! -e "$DISPLAY_MANAGER_LINK" && ! -L "$DISPLAY_MANAGER_LINK" ]] || return 1
  ! first_non_template_unit "$@" >/dev/null || return 1
  printf 'Warning: display-manager.service was moved aside to %s; move it back with: sudo mv -T -- %q %q && sudo systemctl daemon-reload\n' \
    "$moved" "$moved" "$DISPLAY_MANAGER_LINK"
}

preview_keep_home_state() {
  local state_dir saved_state_home
  resolve_uninstall_state_dir "$TARGET_HOME"
  DRY_STATE_DIR="$state_dir"
  DRY_STATE_DIR_STATUS=kept
}

# Stop the dry-run preview before home cleanup when shared login lacks a valid owner.
preview_owner_blocked() {
  local issue="$1"
  preview_stopped=1
  pam_status=kept gnome_session_status=kept pam_login_base_status=kept pam_keyring_status=kept
  polkit_status=kept autologin_status=kept dm_status=kept
  [[ "$MACHINE_OWNER_UID" != unknown ]] || DRY_NEEDS_ROOT=true
  [[ $keyring_only -eq 1 ]] || preview_keep_home_state
  dry_warn_err "Warning: $issue Uninstall would stop before making changes."
}

# Stop the dry-run preview before PAM when the display-manager rollback record is damaged.
preview_dm_state_blocked() {
  local issue="$1"
  preview_stopped=1
  pam_status=kept
  [[ ! -f "$backup_file" || -L "$backup_file" ]] || pam_keep_backup=true
  pam_keyring_status=kept
  gnome_session_status=kept
  pam_login_base_status=kept
  polkit_status=kept
  autologin_status=kept
  dm_status="needs-review"
  preview_keep_home_state
  dry_warn_err "Warning: $issue Uninstall would stop before making changes."
}

# Stop the dry-run preview at PAM when manual review is required so downstream steps stay kept.
preview_pam_needs_review() {
  local issue="$1"
  preview_stopped=1
  pam_status="needs-review"
  [[ ! -f "$backup_file" || -L "$backup_file" ]] || pam_keep_backup=true
  pam_keyring_status=kept
  if [[ $keyring_only -eq 0 ]]; then
    gnome_session_status=kept pam_login_base_status=kept
    polkit_status=kept autologin_status=kept dm_status=kept
    preview_keep_home_state
  fi
  dry_warn_err "Warning: $issue"
}

# Stop the dry-run preview at autologin when an unsafe getty path stops the live run after PAM.
preview_autologin_refused() {
  local issue="$1"
  preview_stopped=1
  autologin_status="refused-unsafe-path"
  polkit_status=kept
  dm_status=kept
  preview_keep_home_state
  dry_warn_err "Warning: $issue"
}

# Print the full rollback plan without modifying PAM, systemd units, Polkit rules, or dotfiles.
preview_shared_uninstall() {
  local dm_state_issue="" dm_units=() dm_records=() dm_records_loaded=0
  if [[ $keyring_only -eq 0 ]]; then
    if [[ ! -L "$DM_STATE_FILE" && -e "$DM_STATE_FILE" && ! -f "$DM_STATE_FILE" ]]; then
      load_dm_state_records || true
      preview_dm_state_blocked "$dm_state_issue"
      return 0
    elif [[ ! -L "$DM_STATE_FILE" && -f "$DM_STATE_FILE" ]] && ! path_needs_sudo "$DM_STATE_FILE"; then
      if ! load_dm_state_records; then
        preview_dm_state_blocked "$dm_state_issue"
        return 0
      fi
      dm_records_loaded=1
    fi
  fi

  if path_needs_sudo "$LOGIN_FILE" 1 || path_needs_sudo "$backup_file"; then
    pam_unknown=1
    pam_status="unknown-needs-root"
    DRY_NEEDS_ROOT=true
    dry_action "PAM ($LOGIN_FILE): unknown (needs root — rerun with sudo --dry-run to inspect)."
  fi

  local gnome_pam_sed=() gnome_config_in_use=0 gnome_pam_issue="" pam_backup_issue=""
  if [[ $pam_unknown -eq 0 && $keyring_only -eq 0 ]]; then
    if ! plan_gnome_pam_removal "$backup_file"; then
      preview_pam_needs_review "$gnome_pam_issue"
      return 0
    fi
  fi
  if [[ $pam_unknown -eq 0 && -f "$backup_file" && ! -L "$backup_file" && -r "$backup_file" ]]; then
    if [[ -e "$LOGIN_FILE" && ! -f "$LOGIN_FILE" ]]; then
      preview_pam_needs_review "$LOGIN_FILE is not a regular file."
      return 0
    fi
    if [[ ! -e "$LOGIN_FILE" ]] && ! validate_missing_login_pam_backup "$backup_file"; then
      preview_pam_needs_review "$pam_backup_issue"
      return 0
    fi
  fi
  if [[ $pam_unknown -eq 0 && $keyring_only -eq 0 ]]; then
    # Each block adds one -e pair and removes four lines.
    gnome_hits=$(( ${#gnome_pam_sed[@]} * 4 / 2 ))
    if [[ $gnome_hits -gt 0 ]]; then
      dry_action "Would remove $gnome_hits GNOME session-type PAM line(s) from $LOGIN_FILE."
    fi
  fi

  if [[ $keyring_only -eq 0 ]]; then
    if path_needs_sudo "$GNOME_SESSION_TYPE_DEST" || [[ $pam_unknown -eq 1 && ( -e "$GNOME_SESSION_TYPE_DEST" || -L "$GNOME_SESSION_TYPE_DEST" ) ]]; then
      gnome_session_status="unknown-needs-root"
      DRY_NEEDS_ROOT=true
      dry_action "GNOME session-type config ($GNOME_SESSION_TYPE_DEST): unknown (needs root)."
    elif [[ -e "$GNOME_SESSION_TYPE_DEST" || -L "$GNOME_SESSION_TYPE_DEST" ]]; then
      if [[ $gnome_config_in_use -eq 1 ]]; then
        gnome_session_status="kept"
        dry_action "Would keep $GNOME_SESSION_TYPE_DEST because $LOGIN_FILE would still reference it."
      else
        gnome_session_status="remove"
        dry_action "Would remove $GNOME_SESSION_TYPE_DEST."
      fi
    else
      gnome_session_status="absent"
    fi
    if path_needs_sudo "$PAM_LOGIN_BASE_STATE"; then
      pam_login_base_status="unknown-needs-root"
      DRY_NEEDS_ROOT=true
      dry_action "PAM login base state ($PAM_LOGIN_BASE_STATE): unknown (needs root)."
    elif [[ -e "$PAM_LOGIN_BASE_STATE" || -L "$PAM_LOGIN_BASE_STATE" ]]; then
      pam_login_base_status="remove"
      dry_action "Would remove $PAM_LOGIN_BASE_STATE."
    else
      pam_login_base_status="absent"
    fi
  fi

  if [[ $pam_unknown -eq 0 ]]; then
    if [[ -f "$backup_file" && ! -L "$backup_file" && -r "$backup_file" ]]; then
      if [[ ! -e "$LOGIN_FILE" ]]; then
        restore_login_pam_backup "$backup_file" 1
      elif [[ -f "$LOGIN_FILE" && -r "$LOGIN_FILE" ]]; then
        local pam_sed=() pam_line pam_re hits
        for pam_line in "${LIGHTXDM_KEYRING_LINES[@]}"; do
          pam_re="^${pam_line//./\\.}\$"
          if [[ -z "$(sed -n "/${pam_re}/p" "$backup_file")" ]]; then
            pam_sed+=(-e "/${pam_re}/d")
            hits="$(grep -Ec -- "${pam_re}" "$LOGIN_FILE" || true)"
            keyring_hits=$((keyring_hits + hits))
          fi
        done
        local all_sed=("${gnome_pam_sed[@]}" "${pam_sed[@]}")
        if (if [[ ${#all_sed[@]} -gt 0 ]]; then sed "${all_sed[@]}" "$LOGIN_FILE"; else cat -- "$LOGIN_FILE"; fi) | pam_matches_backup_stream "$backup_file"; then
          restore_login_pam_backup "$backup_file" 1
        else
          pam_status="remove-lines-keep-backup"
          pam_keep_backup=true
          if [[ $((gnome_hits + keyring_hits)) -eq 0 ]]; then
            dry_action "No lightXDM PAM lines in $LOGIN_FILE to remove; backup would be kept for review ($backup_file)."
          else
            dry_action "Would remove $((gnome_hits + keyring_hits)) lightXDM PAM line(s) from $LOGIN_FILE; backup would be kept for review ($backup_file)."
          fi
        fi
        if [[ $keyring_only -eq 1 ]] &&
          (if [[ ${#all_sed[@]} -gt 0 ]]; then sed "${all_sed[@]}" "$LOGIN_FILE"; else cat -- "$LOGIN_FILE"; fi) |
          pam_has_keyring_rule; then
          pam_residual_warning=true
          dry_warn_err "Warning: $LOGIN_FILE would still configure PAM keyring unlock (lines lightXDM did not add); remove them by hand if you use autologin."
        fi
      fi
    else
      pam_status="skip-no-backup"
      dry_action "No $backup_file found; would skip PAM restore."
      if [[ $keyring_only -eq 1 && -f "$LOGIN_FILE" && -r "$LOGIN_FILE" ]] &&
        pam_has_keyring_rule <"$LOGIN_FILE"; then
        pam_residual_warning=true
        dry_warn_err "Warning: $LOGIN_FILE would still configure PAM keyring unlock (lines lightXDM did not add); remove them by hand if you use autologin."
      fi
    fi
  fi

  if path_needs_sudo "$PAM_KEYRING_STATE"; then
    pam_keyring_status="unknown-needs-root"
    DRY_NEEDS_ROOT=true
    dry_action "PAM keyring state ($PAM_KEYRING_STATE): unknown (needs root)."
  elif [[ -e "$PAM_KEYRING_STATE" || -L "$PAM_KEYRING_STATE" ]]; then
    pam_keyring_status="remove"
    dry_action "Would remove $PAM_KEYRING_STATE."
  fi

  if [[ $keyring_only -eq 1 ]]; then
    dry_note "Dry run (--keyring-only): dotfiles, autologin, the Polkit rule and display managers would stay unchanged."
    local autologin_status_text
    autologin_status_text="$(OVERRIDE_DIR="$override_dir" bash "$SCRIPT_DIR/enable-autologin.sh" --status 2>/dev/null || true)"
    if [[ "$autologin_status_text" != "enabled for"* && "$autologin_status_text" != *"still enables autologin."* ]]; then
      autologin_recommended_cmd="sudo $(printf 'bash %q' "$SCRIPT_DIR/enable-autologin.sh") $(autologin_hint_user)"
      dry_note "To log in on TTY1 without a password, run: $autologin_recommended_cmd"
    fi
    if [[ $DRY_RUN_JSON -eq 0 ]]; then
      return 0
    fi
  else

    local override_file="$override_dir/lightxdm-autologin.conf"
    local legacy_override="$override_dir/override.conf"
    local autologin_seen=0
    # enable-autologin.sh --disable refuses these paths (validate_override_paths 0), and the live run's
    # set -e stops there, after the PAM restore. A trailing slash would hide a symlink from -L.
    local clean_override_dir="$override_dir"
    while [[ "$clean_override_dir" != "/" && "$clean_override_dir" == */ ]]; do
      clean_override_dir="${clean_override_dir%/}"
    done
    if [[ -L "$clean_override_dir" || ( -e "$clean_override_dir" && ! -d "$clean_override_dir" ) ]]; then
      preview_autologin_refused "$clean_override_dir must be a directory (refusing symlink or non-directory path); uninstall would stop at the autologin step, after the PAM restore."
      return 0
    elif [[ -d "$clean_override_dir" && -d "$override_file" && ! -L "$override_file" ]]; then
      preview_autologin_refused "$override_file is a directory; expected a systemd drop-in file; uninstall would stop at the autologin step, after the PAM restore."
      return 0
    elif path_needs_sudo "$override_file" || path_needs_sudo "$legacy_override"; then
      autologin_status="unknown-needs-root"
      DRY_NEEDS_ROOT=true
      dry_action "TTY1 autologin ($override_dir): unknown (needs root)."
    else
      autologin_status="absent"
      if [[ -f "$override_file" || -L "$override_file" ]]; then
        dry_action "Would disable TTY1 autologin (remove $override_file)."
        autologin_remove_files+=("$override_file")
        autologin_seen=1
      fi
      if [[ -f "$legacy_override" || -L "$legacy_override" ]]; then
        if is_legacy_autologin_override "$legacy_override"; then
          dry_action "Would remove legacy autologin override: $legacy_override."
          autologin_remove_files+=("$legacy_override")
          autologin_seen=1
        else
          dry_action "Would keep $legacy_override (not written by lightXDM)."
          autologin_keep_files+=("$legacy_override")
        fi
      fi
      local autologin_probe status_line remove_file skip_warn
      autologin_probe="$(OVERRIDE_DIR="$override_dir" LOGIN_FILE=/dev/null bash "$SCRIPT_DIR/enable-autologin.sh" --status 2>&1 || true)"
      while IFS= read -r status_line || [[ -n "$status_line" ]]; do
        if [[ "$status_line" == Warning:* ]]; then
          if [[ "$status_line" == *"overrides autologin with a later ExecStart="* ]]; then
            continue
          fi
          skip_warn=0
          for remove_file in "${autologin_remove_files[@]}"; do
            if [[ "$status_line" == "Warning: $remove_file still enables autologin." ]]; then
              skip_warn=1
              break
            fi
          done
          [[ $skip_warn -eq 1 ]] && continue
          dry_warn_out "$status_line"
        elif [[ "$status_line" == Note:* ]]; then
          dry_note "$status_line"
          if [[ "$status_line" == "Note: cannot read "* || "$status_line" == *"with sudo"* ]]; then
            DRY_NEEDS_ROOT=true
          fi
        fi
      done <<<"$autologin_probe"
      if [[ $autologin_seen -eq 0 ]]; then
        dry_action "No lightXDM autologin drop-in found; would skip."
        [[ ${#autologin_keep_files[@]} -gt 0 ]] && autologin_status="keep-custom"
      else
        autologin_status="disable"
      fi
    fi

    if path_needs_sudo "$POLKIT_RULE" || path_needs_sudo "${POLKIT_RULE}.lightxdm.bak" || path_needs_sudo "${POLKIT_RULE}.lightxdm.absent"; then
      polkit_status="unknown-needs-root"
      DRY_NEEDS_ROOT=true
      dry_action "Polkit rule ($POLKIT_RULE): unknown (needs root)."
    elif [[ -e "${POLKIT_RULE}.lightxdm.bak" || -L "${POLKIT_RULE}.lightxdm.bak" ]]; then
      polkit_status="restore-from-backup"
      if [[ -L "$POLKIT_RULE" ]] || { [[ -e "$POLKIT_RULE" && -r "$POLKIT_RULE" ]] && ! is_lightxdm_polkit_rule "$POLKIT_RULE"; }; then
        DRY_LAST_EDITED_DEST=""
        save_edited_dotfile "$POLKIT_RULE" 1
        polkit_edited_backup="$DRY_LAST_EDITED_DEST"
      elif [[ -e "$POLKIT_RULE" && ! -r "$POLKIT_RULE" ]]; then
        polkit_status="restore-from-backup-unreadable"
        DRY_NEEDS_ROOT=true
        dry_action "Would restore $POLKIT_RULE from backup (existing rule unreadable without root to check edits)."
      fi
      dry_action "Would restore $POLKIT_RULE from backup (${POLKIT_RULE}.lightxdm.bak)."
    elif [[ -e "${POLKIT_RULE}.lightxdm.absent" || -L "${POLKIT_RULE}.lightxdm.absent" ]]; then
      polkit_status="remove-absent-marker"
      if [[ -e "$POLKIT_RULE" || -L "$POLKIT_RULE" ]]; then
        if [[ -r "$POLKIT_RULE" ]] && is_lightxdm_polkit_rule "$POLKIT_RULE"; then
          polkit_status="remove"
          dry_action "Would remove Polkit rule: $POLKIT_RULE."
        else
          DRY_LAST_EDITED_DEST=""
          save_edited_dotfile "$POLKIT_RULE" 1
          polkit_edited_backup="$DRY_LAST_EDITED_DEST"
          polkit_status="save-edited-and-remove-absent"
        fi
      fi
      dry_action "Would remove ${POLKIT_RULE}.lightxdm.absent."
    elif is_lightxdm_polkit_rule "$POLKIT_RULE"; then
      polkit_status="remove"
      dry_action "Would remove Polkit rule: $POLKIT_RULE."
    elif [[ -e "$POLKIT_RULE" || -L "$POLKIT_RULE" ]]; then
      polkit_status="keep"
      dry_action "Would keep $POLKIT_RULE (not an unmodified lightXDM rule)."
    else
      polkit_status="absent"
      dry_action "No Polkit rule found; would skip."
    fi

    if path_needs_sudo "$DM_STATE_FILE"; then
      dm_status="unknown-needs-root"
      DRY_NEEDS_ROOT=true
      dry_action "Disabled display managers ($DM_STATE_FILE): unknown (needs root)."
    elif [[ -L "$DM_STATE_FILE" ]]; then
      dm_status="unlink-symlink"
      dry_action "Would unlink symlinked $DM_STATE_FILE without re-enabling display managers."
    elif [[ $dm_records_loaded -eq 1 ]]; then
      local dm_unit dm_record dm_state dm_idx dm_kept dm_target dm_why dm_fix
      for ((dm_idx = ${#dm_units[@]} - 1; dm_idx >= 0; dm_idx--)); do
        dm_unit="${dm_units[$dm_idx]}"
        dm_record="${dm_records[$dm_idx]}"
        if ! restore_dm_link "$dm_record" 1; then
          dm_fail+=("$dm_unit")
          continue
        fi
        dm_state="$(systemctl is-enabled "$dm_unit" 2>/dev/null || true)"
        if [[ "$dm_state" == not-found && "$dm_record" == "$dm_unit" ]]; then
          dry_warn_out "Warning: $dm_unit is not installed any more; would skip it."
          dm_skip+=("$dm_unit")
          continue
        fi
        if [[ "$dm_state" == masked || "$dm_state" == masked-runtime ]]; then
          if [[ "$dm_record" == "$dm_unit" ]]; then
            dry_warn_out "Warning: $dm_unit is masked; would warn and skip re-enabling."
            dm_skip+=("$dm_unit")
          else
            dry_warn_out "$dm_unit is masked. Uninstall would keep its link target recorded for retry."
            dm_fail+=("$dm_unit")
          fi
          continue
        fi
        # The live run keeps the newest unit it re-enables, or else the enabled unit display-manager.service
        # already points at; a unit that cannot be enabled next to the kept one is a warning. A template
        # instance such as ly@tty1 never takes display-manager.service: it is never kept and never skipped.
        # The alias lookup leaves out only the unit judged, so a recorded unit enabled there is kept for
        # the others and is itself re-enabled. A dangling display-manager.service blocks nothing: systemctl enable
        # replaces it, and the live run first removes the one systemctl would keep (named after the unit it
        # re-enables, in the unit path), so the lookup skips one whatever its target name reports. It skips a link
        # that loops or passes through a non-directory as well: that fails the enable, and dm_block_fix names it.
        # The lookup keeps a unit file of its own there (a non-empty regular file, or a link to one outside
        # systemd's unit directories). With nothing kept, dm_block_fix judges what else is there: a recorded
        # unit the link points at may still be kept, and any other block makes this unit fail with the fix the
        # live run names too, so the record stays.
        dm_kept="" dm_fix="" dm_why=""
        if [[ "$dm_unit" != *@* ]]; then
          dm_kept="$(first_non_template_unit "${dm_reenable[@]}")" ||
            { [[ -e "$DISPLAY_MANAGER_LINK" ]] && dm_kept="$(other_enabled_display_manager "$dm_unit")"; } || true
          [[ -n "$dm_kept" ]] || dm_block_fix "$dm_unit" "${dm_units[@]}"
        fi
        if [[ -n "$dm_kept" ]]; then
          dry_warn_out "Warning: $dm_unit would not be re-enabled if it cannot be enabled next to $dm_kept: only one display manager can be enabled."
          if [[ "$dm_record" == "$dm_unit" ]]; then
            dm_skip+=("$dm_unit")
          else
            dm_fail+=("$dm_unit")
          fi
        elif [[ -n "$dm_fix" ]]; then
          dry_warn_out "Warning: $dm_unit cannot be re-enabled while display-manager.service ${dm_why:-points at $dm_target}: uninstall would keep it recorded and exit with an error (run '$dm_fix' first)."
          dm_fail+=("$dm_unit")
        else
          dry_action "Would re-enable display manager: $dm_unit (current state: ${dm_state:-unknown})."
          dm_reenable+=("$dm_unit")
        fi
      done
      if [[ ${#dm_units[@]} -eq 0 ]]; then
        dm_status="empty"
        dry_action "No disabled display managers listed in $DM_STATE_FILE."
      elif [[ ${#dm_fail[@]} -gt 0 ]]; then
        dm_status="fail"
      elif [[ ${#dm_reenable[@]} -gt 0 ]]; then
        dm_status="reenable"
      else
        dm_status="skip-only"
      fi
      [[ ${#dm_fail[@]} -gt 0 ]] || dry_action "Would remove $DM_STATE_FILE."
    else
      dm_status="absent"
      dry_action "No disabled display managers recorded ($DM_STATE_FILE)."
    fi
    # As the live run judges it, from the units it would re-enable (none for a symlinked or missing record); an
    # unreadable record leaves them unknown.
    if [[ "$dm_status" != unknown-needs-root ]] && dm_hint="$(moved_display_manager_hint "${dm_reenable[@]}")"; then
      dry_warn_out "$dm_hint"
    fi
  fi
}

preview_uninstall() {
  local keyring_only="$1" backup_file="$2" owner_blocked_issue="${3:-}"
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

  [[ $DRY_RUN_JSON -eq 0 ]] && echo "Dry run: no files or systemd units will be modified."

  local pam_unknown=0 pam_status="skip-no-backup" pam_keep_backup=false pam_residual_warning=false
  local gnome_hits=0 keyring_hits=0
  local gnome_session_status="kept-keyring-only" pam_login_base_status="kept-keyring-only" pam_keyring_status="absent"
  local polkit_status="kept-keyring-only" polkit_edited_backup=""
  local override_dir="${OVERRIDE_DIR:-/etc/systemd/system/getty@tty1.service.d}"
  local autologin_status="kept-keyring-only" autologin_recommended_cmd=""
  local -a autologin_remove_files=() autologin_keep_files=()
  local dm_status="kept-keyring-only" dm_hint=""
  local -a dm_reenable=() dm_skip=() dm_fail=()
  local preview_stopped=0

  dry_note "$OWNER_NOTE"
  if [[ $shared_login -eq 1 ]]; then
    preview_shared_uninstall
  elif [[ -n "$owner_blocked_issue" ]]; then
    preview_owner_blocked "$owner_blocked_issue"
  else
    pam_status=kept gnome_session_status=kept pam_login_base_status=kept pam_keyring_status=kept
    polkit_status=kept autologin_status=kept dm_status=kept
    [[ "$MACHINE_OWNER_UID" != unknown ]] || DRY_NEEDS_ROOT=true
  fi
  if [[ $keyring_only -eq 0 && $preview_stopped -eq 0 ]]; then
    local home_cleanup_status=0 shared_status shared_unknown=0
    preview_home_dotfiles || home_cleanup_status=$?
    for shared_status in "$pam_status" "$gnome_session_status" "$pam_login_base_status" \
      "$pam_keyring_status" "$autologin_status" "$polkit_status" "$dm_status"; do
      if [[ "$shared_status" == unknown-needs-root || "$shared_status" == restore-from-backup-unreadable ]]; then
        shared_unknown=1
        break
      fi
    done
    if [[ $shared_login -eq 1 && $home_cleanup_status -eq 0 && ${#dm_fail[@]} -eq 0 && $pam_unknown -eq 0 && $shared_unknown -eq 0 ]]; then
      dry_action "Would release machine login ownership after a successful uninstall."
    fi
  fi

  if [[ $DRY_RUN_JSON -eq 0 ]]; then
    echo "Dry run complete: no files or systemd units were modified."
    return 0
  fi

  local keyring_json="false" target_home_val="" idx
  if [[ $keyring_only -eq 1 ]]; then
    keyring_json="true"
  else
    target_home_val="${TARGET_HOME:-}"
  fi
  local state_dir_val="" state_status_val="kept-keyring-only"
  if [[ $keyring_only -eq 0 ]]; then
    state_dir_val="$DRY_STATE_DIR"
    state_status_val="$DRY_STATE_DIR_STATUS"
  fi

  printf '{\n'
  printf '  "mode": "uninstall-dry-run",\n'
  printf '  "keyring_only": %s,\n' "$keyring_json"
  local owner_json=null
  [[ "$MACHINE_OWNER_UID" =~ ^[1-9][0-9]*$ ]] && owner_json="$MACHINE_OWNER_UID"
  printf '  "machine_owner_uid": %s,\n' "$owner_json"
  printf '  "target_home": %s,\n' "$(json_str_or_null "$target_home_val")"
  printf '  "login_file": %s,\n' "$(json_str "$LOGIN_FILE")"
  printf '  "needs_root": %s,\n' "$DRY_NEEDS_ROOT"
  printf '  "pam": {\n'
  printf '    "status": %s,\n' "$(json_str "$pam_status")"
  printf '    "backup_file": %s,\n' "$(json_str "$backup_file")"
  printf '    "gnome_lines_to_remove": %d,\n' "$gnome_hits"
  printf '    "lightxdm_lines_to_remove": %d,\n' "$((gnome_hits + keyring_hits))"
  printf '    "keep_backup": %s,\n' "$pam_keep_backup"
  printf '    "residual_keyring_warning": %s\n' "$pam_residual_warning"
  printf '  },\n'
  printf '  "gnome_session_type": {\n'
  printf '    "path": %s,\n' "$(json_str "$GNOME_SESSION_TYPE_DEST")"
  printf '    "status": %s\n' "$(json_str "$gnome_session_status")"
  printf '  },\n'
  printf '  "pam_keyring_state": {\n'
  printf '    "path": %s,\n' "$(json_str "$PAM_KEYRING_STATE")"
  printf '    "status": %s\n' "$(json_str "$pam_keyring_status")"
  printf '  },\n'
  printf '  "pam_login_base_state": {\n'
  printf '    "path": %s,\n' "$(json_str "$PAM_LOGIN_BASE_STATE")"
  printf '    "status": %s\n' "$(json_str "$pam_login_base_status")"
  printf '  },\n'
  printf '  "polkit": {\n'
  printf '    "path": %s,\n' "$(json_str "$POLKIT_RULE")"
  printf '    "status": %s,\n' "$(json_str "$polkit_status")"
  printf '    "edited_backup": %s\n' "$(json_str_or_null "$polkit_edited_backup")"
  printf '  },\n'
  printf '  "autologin": {\n'
  printf '    "override_dir": %s,\n' "$(json_str "$override_dir")"
  printf '    "status": %s,\n' "$(json_str "$autologin_status")"
  printf '    "remove_files": '
  print_json_string_array "${autologin_remove_files[@]}"
  printf ',\n'
  printf '    "keep_files": '
  print_json_string_array "${autologin_keep_files[@]}"
  printf ',\n'
  printf '    "recommended_command": %s\n' "$(json_str_or_null "$autologin_recommended_cmd")"
  printf '  },\n'
  printf '  "display_managers": {\n'
  printf '    "state_file": %s,\n' "$(json_str "$DM_STATE_FILE")"
  printf '    "status": %s,\n' "$(json_str "$dm_status")"
  printf '    "reenable": '
  print_json_string_array "${dm_reenable[@]}"
  printf ',\n'
  printf '    "skip": '
  print_json_string_array "${dm_skip[@]}"
  printf ',\n'
  printf '    "fail": '
  print_json_string_array "${dm_fail[@]}"
  printf '\n  },\n'
  printf '  "dotfiles": [\n'
  for ((idx = 0; idx < ${#DRY_DOTFILE_JSON[@]}; idx++)); do
    [[ $idx -gt 0 ]] && printf ',\n'
    printf '    %s' "${DRY_DOTFILE_JSON[$idx]}"
  done
  printf '\n  ],\n'
  printf '  "shell_hooks": [\n'
  for ((idx = 0; idx < ${#DRY_SHELL_HOOK_JSON[@]}; idx++)); do
    [[ $idx -gt 0 ]] && printf ',\n'
    printf '    %s' "${DRY_SHELL_HOOK_JSON[$idx]}"
  done
  printf '\n  ],\n'
  printf '  "state_files": {\n'
  printf '    "dir": %s,\n' "$(json_str_or_null "$state_dir_val")"
  printf '    "status": %s,\n' "$(json_str "$state_status_val")"
  printf '    "remove_dir_if_empty": %s,\n' "$DRY_STATE_DIR_REMOVE"
  printf '    "files": ['
  for ((idx = 0; idx < ${#DRY_STATE_FILE_JSON[@]}; idx++)); do
    [[ $idx -gt 0 ]] && printf ', '
    printf '%s' "${DRY_STATE_FILE_JSON[$idx]}"
  done
  printf ']\n'
  printf '  },\n'
  printf '  "actions": '
  print_json_string_array "${DRY_ACTIONS[@]}"
  printf ',\n'
  printf '  "warnings": '
  print_json_string_array "${DRY_WARNINGS[@]}"
  printf ',\n'
  printf '  "notes": '
  print_json_string_array "${DRY_NOTES[@]}"
  printf '\n}\n'
}

# Installs before 2026-11-03 used .lightxde.bak.<epoch>. The oldest one is the original.
login_pam_backup() {
  local backup="${LOGIN_FILE}.lightxdm.bak" oldest_epoch="" old_backup epoch
  if [[ ! -f "$backup" || -L "$backup" ]]; then
    for old_backup in "${LOGIN_FILE}".lightxde.bak.*; do
      epoch="${old_backup##*.lightxde.bak.}"
      if [[ -f "$old_backup" && ! -L "$old_backup" && "$epoch" =~ ^[0-9]+$ ]] && { [[ -z "$oldest_epoch" ]] || ((10#$epoch < 10#$oldest_epoch)); }; then
        oldest_epoch="$epoch"
        backup="$old_backup"
      fi
    done
  fi
  printf '%s\n' "$backup"
}

# Strip managed lines from a private copy and choose between that edit and the exact backup
# before publishing either. A backup without its last newline may match after keyring removal.
restore_login_pam() (
  local backup_file="$1" have_backup=0 edited="$LOGIN_FILE"
  shift
  local pam_sed=("$@") pam_line
  if [[ -f "$backup_file" && ! -L "$backup_file" ]]; then
    have_backup=1
  fi
  if [[ $have_backup -eq 1 && -f "$LOGIN_FILE" ]]; then
    for pam_line in "${LIGHTXDM_KEYRING_LINES[@]}"; do
      if grep -Fxq -- "$pam_line" "$LOGIN_FILE" && ! grep -Fxq -- "$pam_line" "$backup_file"; then
        pam_sed+=(-e "/^${pam_line//./\\.}\$/d")
      fi
    done
  fi
  if [[ ${#pam_sed[@]} -gt 0 ]]; then
    edited="$(mktemp)" || return 1
    trap 'rm -f -- "$edited"' EXIT
    sed "${pam_sed[@]}" -- "$LOGIN_FILE" > "$edited" || return 1
  fi
  if [[ $have_backup -eq 1 ]]; then
    if [[ -e "$LOGIN_FILE" && ! -f "$LOGIN_FILE" ]]; then
      echo "Error: $LOGIN_FILE is not a regular file." >&2
      return 1
    fi
    if [[ ! -e "$LOGIN_FILE" ]]; then
      local pam_backup_issue=""
      if ! validate_missing_login_pam_backup "$backup_file"; then
        echo "Error: $pam_backup_issue" >&2
        return 1
      fi
      restore_login_pam_backup "$backup_file"
      return
    fi
    if pam_matches_backup_stream "$backup_file" < "$edited"; then
      restore_login_pam_backup "$backup_file"
      return
    elif [[ $? -ne 1 ]]; then
      return 1
    fi
  fi
  if [[ ${#pam_sed[@]} -gt 0 ]]; then
    publish_login_pam_file edit "$edited" || return 1
  fi
  if [[ $have_backup -eq 0 ]]; then
    echo "No $backup_file found; skipping PAM restore."
  elif [[ ${#pam_sed[@]} -eq 0 ]]; then
    echo "No lightXDM PAM lines in $LOGIN_FILE to remove; backup kept for review: $backup_file"
  else
    echo "Removed lightXDM PAM lines from $LOGIN_FILE; backup kept for review: $backup_file"
  fi
)

uninstall_login_pam() {
  local keyring_only="$1" backup_file="$2" gnome_pam_sed=() gnome_config_in_use=0 gnome_pam_issue=""
  if [[ $keyring_only -eq 0 ]] && ! plan_gnome_pam_removal "$backup_file"; then
    echo "Error: $gnome_pam_issue" >&2
    return 1
  fi
  restore_login_pam "$backup_file" "${gnome_pam_sed[@]}" || return 1
  if [[ $keyring_only -eq 0 ]]; then
    if [[ $gnome_config_in_use -eq 0 ]]; then
      rm -f -- "$GNOME_SESSION_TYPE_DEST" || return 1
    fi
    # The packaged login version recorded after a .pacnew merge goes with the full rollback.
    rm -f -- "$PAM_LOGIN_BASE_STATE" || return 1
  fi
  # The keyring backend install.sh recorded for --update goes with its lines.
  rm -f -- "$PAM_KEYRING_STATE"
}

warn_remaining_keyring_pam() {
  if [[ -f "$LOGIN_FILE" ]] && pam_has_keyring_rule <"$LOGIN_FILE"; then
    echo "Warning: $LOGIN_FILE still configures PAM keyring unlock (lines lightXDM did not add); remove them by hand if you use autologin." >&2
  fi
}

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
