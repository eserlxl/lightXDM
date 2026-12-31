#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2025-2026 Eser KUBALI
# SPDX-License-Identifier: GPL-3.0-or-later
# lightXDM install script for Arch Linux
# Installs a desktop and its TTY1 session, with PAM keyring unlock and optional autologin
# shellcheck source-path=SCRIPTDIR
set -e

# --- Configuration ---
SCRIPT_DIR="$(CDPATH='' cd -- "$(dirname -- "${BASH_SOURCE[0]}")" 2>/dev/null && pwd)"
# Every shell started below would complain about a working directory that is gone, and bash has no full path there. In the
# empty folder of Arch's filesystem package a relative name finds nothing either.
pwd -P >/dev/null 2>&1 || { SCRIPT_DIR="$(cd "$SCRIPT_DIR" && env pwd -P)" && cd /var/empty; } 2>/dev/null
readonly DM_LIST=(sddm lightdm gdm lxdm)
readonly DISPLAY_MANAGER_LINK="${DISPLAY_MANAGER_LINK:-/etc/systemd/system/display-manager.service}"
# systemd's unit path, searched in this order; SYSTEMD_UNIT_DIRS replaces it.
readonly SYSTEMD_DEFAULT_UNIT_DIRS="/etc/systemd/system:/run/systemd/system:/usr/local/lib/systemd/system:/usr/lib/systemd/system"
readonly DM_STATE_FILE="${DM_STATE_FILE:-/etc/lightxdm/disabled-display-managers}"
readonly LOGIN_FILE="${LOGIN_FILE:-/etc/pam.d/login}"
readonly GNOME_SESSION_TYPE_DEST="${GNOME_SESSION_TYPE_DEST:-/etc/lightxdm/gnome-session-type.conf}"
readonly PAM_KEYRING_STATE="${PAM_KEYRING_STATE:-/etc/lightxdm/pam-keyring}"
readonly PAM_LOGIN_BASE_STATE="${PAM_LOGIN_BASE_STATE:-/etc/lightxdm/pam-login-base}"
readonly AUTOLOGIN_DROPIN_DIR="${AUTOLOGIN_DROPIN_DIR:-/etc/systemd/system/getty@tty1.service.d}"
# Run the keyring modules and ignore their answer: pam_gnome_keyring.so reports success even after a wrong password, and
# an `optional` success would let that login in when no other rule in the file decides (auth sufficient pam_unix.so alone).
readonly PAM_KWALLET_AUTH="auth       [default=ignore]   pam_kwallet5.so"
readonly PAM_KWALLET_SESSION="session    optional   pam_kwallet5.so force_run"
readonly PAM_GNOME_KEYRING_AUTH="auth       [default=ignore]   pam_gnome_keyring.so"
readonly PAM_GNOME_KEYRING_SESSION="session    optional   pam_gnome_keyring.so auto_start"
# Every keyring line lightXDM ever appended to the login file: the four above, the optional auth lines
# releases up to v1.1.0 wrote and the one from before 2026-11-03. uninstall.sh keeps an identical list.
readonly LIGHTXDM_KEYRING_LINES=(
  "auth       [default=ignore]   pam_kwallet5.so"
  "auth       [default=ignore]   pam_gnome_keyring.so"
  "auth       optional   pam_kwallet5.so"
  "session    optional   pam_kwallet5.so force_run"
  "auth       optional   pam_gnome_keyring.so"
  "auth       optional   pam_gnome_keyring.so auto_start"
  "session    optional   pam_gnome_keyring.so auto_start"
)
# uninstall.sh keeps identical copies.
readonly GNOME_PAM_MARKER='# lightXDM: GNOME on TTY1 needs a wayland session type (uninstall.sh removes this)'
readonly GNOME_PAM_TTY_GATE='session    [success=2 default=ignore] pam_succeed_if.so quiet tty notin tty1:/dev/tty1'
readonly GNOME_PAM_ENV_LINE="session    optional   pam_env.so readenv=0 user_readenv=0 conffile=$GNOME_SESSION_TYPE_DEST"
readonly SESSION_SOURCE_PREFIX='# lightXDM source entry: '
# Behind the command that finishes an unfinished install: install-pending is there from its start, and records no option of it.
readonly PENDING_OPTIONS_NOTE="(if it still runs in another window, wait for it; names only the desktop: add that run's other options again)"

# --- Functions ---

. "$SCRIPT_DIR/lib/common.sh"

. "$SCRIPT_DIR/lib/verify-session.sh"

# Start empty even if exported. A guided install shares the resolved account between preview and apply.
DESKTOP_USER=""
. "$SCRIPT_DIR/lib/owner.sh"

. "$SCRIPT_DIR/lib/desktops.sh"

. "$SCRIPT_DIR/lib/paths.sh"

. "$SCRIPT_DIR/lib/x11-startup.sh"
. "$SCRIPT_DIR/lib/sessions.sh"
. "$SCRIPT_DIR/lib/login-programs.sh"
. "$SCRIPT_DIR/lib/dotfiles.sh"
. "$SCRIPT_DIR/lib/pam.sh"

. "$SCRIPT_DIR/lib/display-managers.sh"

# Refuse a symlink or non-regular rollback-copy path before replacing $LOGIN_FILE; probe via sudo only when $1 == 1.
check_pacnew_rollback_copy() {
  local use_sudo="${1:-0}" rollback_copy="${LOGIN_FILE}.lightxdm-pre-pacnew"
  if [[ -L "$rollback_copy" ]] || { [[ $use_sudo -eq 1 ]] && pam_path_needs_sudo "$rollback_copy" 2 && sudo test -L "$rollback_copy"; }; then
    log "ERROR: $rollback_copy is a symlink; refusing to write rollback copy before changing $LOGIN_FILE."
    return 1
  fi
  if [[ -e "$rollback_copy" && ! -f "$rollback_copy" ]] ||
    { [[ $use_sudo -eq 1 ]] && pam_path_needs_sudo "$rollback_copy" 2 && sudo test -e "$rollback_copy" && ! sudo test -f "$rollback_copy"; }; then
    log "ERROR: $rollback_copy is not a regular file; refusing to write rollback copy before changing $LOGIN_FILE."
    return 1
  fi
}

# --pam-only --take-pacnew progress, global because the EXIT trap runs after install_main's locals are gone:
# 1 this run's rollback copy may stand at its path, 2 $LOGIN_FILE may hold the .pacnew, 3 only the .pacnew removal is left.
# TAKE_PACNEW_ARGS is the run's own desktop and keyring choice, for the command a stopped run names.
TAKE_PACNEW_STAGE=0 TAKE_PACNEW_TMP="" TAKE_PACNEW_STAGED="" TAKE_PACNEW_PREV="" TAKE_PACNEW_ARGS=""
TAKE_PACNEW_RECORDS=("$PAM_KEYRING_STATE" "$PAM_LOGIN_BASE_STATE" "$GNOME_SESSION_TYPE_DEST")

# Undo a --take-pacnew run up to TAKE_PACNEW_STAGE: from stage 2 put the rollback copy back at $LOGIN_FILE, then
# the PAM records saved in $TAKE_PACNEW_TMP and the earlier rollback copy. Never touches the .pacnew. Fails only
# when the login restore fails, which leaves this run's rollback copy in place.
take_pacnew_restore() {
  local rollback_copy="${LOGIN_FILE}.lightxdm-pre-pacnew" src i rec
  if [[ $TAKE_PACNEW_STAGE -ge 2 ]]; then
    src="$rollback_copy"
    if [[ ! -r "$src" ]]; then
      src="$TAKE_PACNEW_TMP/restore"
      read_pam_backup_file "$rollback_copy" 0 >"$src" || return 1
    fi
    publish_login_pam_file edit "$src" sudo || return 1
  fi
  for i in "${!TAKE_PACNEW_RECORDS[@]}"; do
    rec="${TAKE_PACNEW_RECORDS[$i]}"
    if [[ -e "$TAKE_PACNEW_TMP/state.$i" ]]; then
      # cmp keeps an untouched record's mtime.
      # shortcut: a record the run rewrote gets a new mtime, which login_pacnew_logged reads; upgrade to sudo touch -r if that ever matters.
      cmp -s -- "$TAKE_PACNEW_TMP/state.$i" "$rec" || publish_pam_state_file "$rec" <"$TAKE_PACNEW_TMP/state.$i" || log "WARNING: Could not put back $rec."
    else
      # No saved copy: the record did not exist before this run.
      sudo rm -f -- "$rec" || log "WARNING: Could not remove $rec."
    fi
  done
  if [[ -n "$TAKE_PACNEW_PREV" ]]; then
    sudo mv -Tf -- "$TAKE_PACNEW_PREV" "$rollback_copy" || log "WARNING: Could not put back the earlier $rollback_copy; it is kept at $TAKE_PACNEW_PREV."
    TAKE_PACNEW_PREV=""
  else
    sudo rm -f -- "$rollback_copy" || log "WARNING: Could not remove $rollback_copy."
  fi
}

# A failed take_pacnew_restore returns before it puts the earlier rollback copy back: keep that copy where it was set
# aside, name it, and stop take_pacnew_cleanup from removing it.
take_pacnew_keep_prev() {
  [[ -z "$TAKE_PACNEW_PREV" ]] || log "The earlier rollback copy is kept at $TAKE_PACNEW_PREV."
  TAKE_PACNEW_PREV=""
}

# Remove a staged rollback copy, the earlier one kept aside and the private temp directory. The last command is an
# assignment, so a bare caller under set -e sees 0.
take_pacnew_cleanup() {
  local copy
  for copy in "$TAKE_PACNEW_STAGED" "$TAKE_PACNEW_PREV"; do
    [[ -z "$copy" ]] || sudo rm -f -- "$copy" || log "WARNING: Could not remove $copy."
  done
  [[ -z "$TAKE_PACNEW_TMP" ]] || rm -rf -- "$TAKE_PACNEW_TMP" || log "WARNING: Could not remove $TAKE_PACNEW_TMP."
  TAKE_PACNEW_STAGED="" TAKE_PACNEW_PREV="" TAKE_PACNEW_TMP=""
}

# EXIT hook of a live --take-pacnew run: undo an unfinished takeover, clean up, and keep the exit status.
take_pacnew_exit() {
  local status=$? rollback_copy="${LOGIN_FILE}.lightxdm-pre-pacnew"
  # Ignored, not caught: the commands of the rollback inherit it, so a second Ctrl-C to the foreground group stops nothing.
  trap '' HUP INT TERM
  # A message to a closed terminal must not stop cleanup or change the exit status.
  set +e
  if [[ $TAKE_PACNEW_STAGE -eq 2 ]]; then
    if take_pacnew_restore; then
      log "ERROR: --take-pacnew stopped after replacing $LOGIN_FILE; restored it from $rollback_copy and kept ${LOGIN_FILE}.pacnew. Fix the error above, then run $(script_cmd install.sh) $TAKE_PACNEW_ARGS --take-pacnew again."
    else
      log "ERROR: --take-pacnew stopped after replacing $LOGIN_FILE, and restoring it from $rollback_copy failed; ${LOGIN_FILE}.pacnew and $rollback_copy were kept."
      take_pacnew_keep_prev
    fi
  elif [[ $TAKE_PACNEW_STAGE -eq 1 ]]; then
    take_pacnew_restore || true
  fi
  TAKE_PACNEW_STAGE=0
  take_pacnew_cleanup
  exit "$status"
}

# Preview a --pam-only run: only lightXDM's lines in /etc/pam.d/login and GNOME's session-type file.
preview_pam_only() {
  local de="$1" no_keyring="$2" keyring="$3" real_user="$4" take_pacnew="${5:-0}"
  printf '%s\n' "$OWNER_NOTE"
  printf 'Desktop: %s (--pam-only: no packages, dotfiles or display managers; saved choices record the keyring only for the saved desktop)\n' "$de"
  # shellcheck disable=SC2034  # PAM_PREVIEW_LOGIN_SRC and UPDATE_LOGIN_SUM are read by lib/pam.sh previews
  local PAM_PREVIEW_LOGIN_SRC="" UPDATE_LOGIN_SUM="" had_disk_password=0
  if [[ $take_pacnew -eq 1 ]]; then
    if disk_password_is_on 1; then
      had_disk_password=1
    fi
    local takeover_out="" takeover_rc=0
    takeover_out="$(login_pacnew_takeover_check 1 "$de" "$keyring" "$no_keyring")" || takeover_rc=$?
    if [[ $takeover_rc -eq 0 ]]; then
      check_pacnew_rollback_copy 0 || return 1
      printf 'Would replace %s with %s.pacnew\n' "$LOGIN_FILE" "$LOGIN_FILE"
      PAM_PREVIEW_LOGIN_SRC="${LOGIN_FILE}.pacnew"
      UPDATE_LOGIN_SUM="$(set -o pipefail; read_pam_backup_file "${LOGIN_FILE}.pacnew" 1 2>/dev/null | sha256sum)" || UPDATE_LOGIN_SUM=""
      UPDATE_LOGIN_SUM="${UPDATE_LOGIN_SUM%% *}"
    elif [[ $takeover_rc -eq 1 ]]; then
      log "Refusing --take-pacnew: $LOGIN_FILE has edits outside lightXDM's lines; merge ${LOGIN_FILE}.pacnew by hand (for example with pacdiff), then run: $(script_cmd install.sh) $(pam_restore_hint "$de" "$keyring")"
      [[ -z "$takeover_out" ]] || printf '%s\n' "$takeover_out" >&2
      return 1
    else
      log "Refusing --take-pacnew: ${takeover_out:-cannot tell}; merge ${LOGIN_FILE}.pacnew by hand (for example with pacdiff), then run: $(script_cmd install.sh) $(pam_restore_hint "$de" "$keyring")"
      return 1
    fi
  fi
  if [[ $no_keyring -eq 1 ]]; then
    skip_keyring_pam 1
  else
    configure_pam "$de" 1 "$keyring" || return 1
  fi
  configure_gnome_session_type "$de" "$real_user" 1 "$no_keyring" || return 1
  if [[ $had_disk_password -eq 1 ]]; then
    printf 'Disk password: would put its two lines back into %s\n' "$LOGIN_FILE"
  fi
}

# Resolve the install using the configuration helpers' read-only preview paths.
preview_install() {
  local de="$1" no_packages="$2" no_keyring="$3" install_login="$4" keyring="$5" real_user="$6" template
  # configure_pam's preview skips its missing-module note when this run installs the desktop packages.
  local PREVIEW_INSTALLS_PACKAGES=0 update_plan=""
  template="$(xinitrc_template "$de")" || return 1
  local installing_template="$template"
  check_template_syntax "$template" || return 1
  if [[ $shared_login -eq 1 ]]; then
    check_tty1_getty "${UPDATE_RUN:-0}" || return 1
    check_display_manager_unit_file || return 1
    check_dm_record_handover || return 1
  fi
  check_template_not_self "$de" "$template" || return 1
  [[ ! -r "$template" ]] || check_session_command_present "$template" || return 1
  if [[ $shared_login -eq 1 && $no_packages -eq 0 ]]; then
    if [[ "${UPDATE_RUN:-0}" == 1 ]]; then
      local pkg_list
      local -a pkgs=()
      pkg_list="$(list_packages "$de" "$no_keyring")" || return 1
      mapfile -t pkgs <<<"$pkg_list"
      update_plan="$(update_package_plan "${pkgs[@]}")" || return 1
    else
      PREVIEW_INSTALLS_PACKAGES=1
    fi
  fi
  # An update can list missing packages that it will leave uninstalled.
  if [[ $PREVIEW_INSTALLS_PACKAGES -eq 0 ]] && ! grep -q '^install ' <<<"$update_plan"; then
    check_session_commands "$template" || return 1
  fi
  printf '%s\n' "$OWNER_NOTE"
  [[ $shared_login -eq 1 ]] || warn_old_gnome_auth_line
  printf 'Desktop: %s\nTemplate: %s\n' "$de" "${SESSION_PREVIEW_DEST:-$template}"
  if [[ ! -r "$template" ]]; then
    printf '  template contents: unknown (needs root)\n'
  fi
  copy_dotfiles "$de" 1 || return 1
  if [[ "${UPDATE_RUN:-0}" == 1 ]]; then
    refresh_managed_shell_hooks_on_update 1
  fi
  if [[ $shared_login -eq 0 ]]; then
    printf 'Packages: skipped (home files only)\n'
    keep_custom_x_server "$de" "$template" 1
    printf 'Install choices: %s\nDotfile record: %s\n' "$(install_choices_file)" "$(dotfile_record_file)"
    warn_gnome_needs_owner
    return 0
  elif [[ $no_packages -eq 1 ]]; then
    printf 'Packages: skipped (--no-packages)\n'
    keep_custom_x_server "$de" "$template" 1
  elif [[ "${UPDATE_RUN:-0}" == 1 ]]; then
    local what pkg
    printf 'Packages (--update installs only the ones this lightXDM version adds):\n'
    while read -r what pkg; do
      case "$what" in
        install) printf '  install: %s\n' "$pkg" ;;
        missing) printf '  left out, not installed: %s\n' "$pkg" ;;
      esac
    done <<<"$update_plan"
  else
    preview_packages "$de" "$no_keyring" || return 1
  fi
  if [[ $no_packages -eq 0 ]]; then
    keep_x_server "$(list_packages "$de")" 1
  fi
  if [[ "$install_login" == --password-login ]]; then
    configure_password_login "$de" "$real_user" "$keyring" "$no_keyring" 1 "$picture" || return 1
  elif [[ $no_keyring -eq 1 ]]; then
    skip_keyring_pam 1
  else
    configure_pam "$de" 1 "$keyring" || return 1
  fi
  configure_gnome_session_type "$de" "$real_user" 1 "$no_keyring" || return 1
  disable_display_managers 1 || return 1
  if [[ "$install_login" == --autologin ]]; then
    _login_mode_check_dropin_paths 0 1 || return 1
    printf 'TTY1 autologin: enable for %s (--autologin)\n' "$real_user"
    preview_autologin_dropins
    preview_tty1_picture "$AUTOLOGIN_DROPIN_DIR"
    preview_disable_disk_password 1
  elif [[ "$tty1_plan" == picture ]]; then
    preview_preset_user "$real_user" arch
    printf 'TTY1 login: other accounts log in on Ctrl+Alt+F2 (--password-login keeps the user name prompt)\n'
  elif [[ -z "$install_login" ]]; then
    printf 'TTY1 autologin: unchanged (--autologin not requested)\n'
    [[ "$tty1_plan" != ask || $non_interactive -eq 1 ]] ||
      printf 'TTY1 login: the install asks on a terminal whether to show the Arch Linux logo and ask only for the password of %s\n' "$real_user"
  fi
  if [[ "${UPDATE_RUN:-0}" == 1 ]]; then
    # shellcheck disable=SC2016  # Expand the argument in the child shell.
    env OVERRIDE_DIR="$AUTOLOGIN_DROPIN_DIR" bash -c '
      source "$1/enable-autologin.sh" && refresh_tty1_login --preview
    ' bash "$SCRIPT_DIR" || return 1
    refresh_initcpio_hook --preview || return 1
  fi
  printf 'Install choices: %s\n' "$(install_choices_file)"
  printf 'Dotfile record: %s\n' "$(dotfile_record_file)"
}

. "$SCRIPT_DIR/lib/choices.sh"
. "$SCRIPT_DIR/lib/package-changes.sh"

# Request sudo credentials upfront; sudoers may grant sudo without wheel, so sudo -v decides.
authenticate_sudo() {
  local non_interactive="$1" real_user="$2"
  # Defined after check_root, whose `command -v sudo` must still find the real binary.
  if [[ $non_interactive -eq 1 ]]; then
    sudo() { command sudo -n "$@"; }
  fi
  log "Requesting sudo credentials upfront (sudo -v)..." || exit 1
  if ! sudo -v; then
    log "ERROR: Failed to authenticate with sudo. Exiting."
    if [[ $non_interactive -eq 1 ]]; then
      log "--non-interactive never asks for a password: run 'sudo -v' first in this terminal, or leave the option out."
    fi
    if ! grep -qx wheel < <(id -nG "$real_user" | tr ' ' '\n'); then
      log "User '$real_user' is not in the 'wheel' group. Add the user to the wheel group as root, then log out and back in: su -c 'usermod -aG wheel $real_user'"
    fi
    log "On Arch the wheel rule in /etc/sudoers ships commented out: run visudo as root (for example su -c 'EDITOR=nano visudo') and uncomment %wheel ALL=(ALL:ALL) ALL"
    exit 1
  fi
}

# Print JSON string array property named $1 with remaining arguments as elements (no trailing newline).
print_json_string_array() {
  local key="$1"
  shift
  printf '  '
  json_str "$key"
  printf ': '
  json_string_array "$@"
}

_DIAG_CHECKS=()

. "$SCRIPT_DIR/lib/status.sh"

# Normalize an absolute directory path without resolving symlinks; return 1 if relative or containing newlines or '..'.
_normalize_abs_dir_path() {
  local raw="$1" seg out=""
  local -a segs=()
  [[ "$raw" == /* && "$raw" != *$'\n'* ]] || return 1
  IFS=/ read -r -a segs <<<"$raw"
  for seg in "${segs[@]}"; do
    [[ -n "$seg" && "$seg" != "." ]] || continue
    [[ "$seg" != ".." ]] || return 1
    out+="/$seg"
  done
  [[ -n "$out" ]] || out="/"
  printf '%s\n' "$out"
}

# Resolve HOME-relative path for an env override ($1=val, $2=var name, $3=default rel, $4=file rel, $5=strict 0|1).
_resolve_env_shell_hook_relpath() {
  local env_val="$1" env_name="$2" default_rel="$3" file_rel="$4" strict="${5:-0}"
  local home norm_env base_rel
  if [[ -z "$env_val" || "$env_val" != /* ]]; then
    printf '%s\n' "$default_rel"
    return 0
  fi
  if [[ -z "${HOME:-}" ]]; then
    [[ $strict -eq 1 ]] && log "HOME is unset; cannot validate $env_name."
    return 1
  fi
  if ! home="$(_normalize_abs_dir_path "$HOME")"; then
    [[ $strict -eq 1 ]] && log "Refusing unsafe HOME path: $HOME"
    return 1
  fi
  if ! norm_env="$(_normalize_abs_dir_path "$env_val")"; then
    if [[ $strict -eq 1 ]]; then
      if [[ "$env_val" == *$'\n'* ]]; then
        log "Refusing unsafe $env_name path: newlines are not allowed."
      else
        log "Refusing unsafe $env_name path ($env_val): '..' segments are not allowed."
      fi
    fi
    return 1
  fi
  if [[ "$norm_env" == "$home" ]]; then
    base_rel=""
  elif [[ "$home" == "/" ]]; then
    base_rel="${norm_env#/}"
  elif [[ "$norm_env" == "$home/"* ]]; then
    base_rel="${norm_env#"$home"/}"
  else
    [[ $strict -eq 1 ]] && log "Refusing $env_name outside HOME ($home): $env_val"
    return 1
  fi
  if [[ -n "$base_rel" ]]; then
    printf '%s/%s\n' "$base_rel" "$file_rel"
  else
    printf '%s\n' "$file_rel"
  fi
}

. "$SCRIPT_DIR/lib/checks.sh"
. "$SCRIPT_DIR/lib/preflight.sh"
. "$SCRIPT_DIR/lib/guided.sh"
. "$SCRIPT_DIR/lib/doctor.sh"
. "$SCRIPT_DIR/lib/repair.sh"

SHELL_HOOK_BEGIN="# >>> lightXDM TTY1 auto-start >>>"
SHELL_HOOK_END="# <<< lightXDM TTY1 auto-start <<<"

_check_home_relpath_safe() {
  local home="${HOME%/}" rel="$1" preview="${2:-0}" dir_label="${3:-shell hook}" file_label="${4:-shell configuration file}"
  local target parent="" seg segs=() writable_parent=""
  if [[ -z "${HOME:-}" ]]; then
    log "HOME is unset; cannot locate ${file_label}."
    return 1
  fi
  [[ -n "$home" ]] || home="/"
  if [[ -L "$home" || ! -d "$home" ]]; then
    log "Refusing unsafe home directory for ${dir_label}: $HOME"
    return 1
  fi
  if [[ ! -x "$home" ]]; then
    log "Cannot search home directory for ${dir_label}: $home"
    return 1
  fi
  writable_parent="$home"
  if [[ "$rel" == */* ]]; then
    IFS=/ read -ra segs <<<"${rel%/*}"
    for seg in "${segs[@]}"; do
      [[ -n "$seg" ]] || continue
      parent+="/$seg"
      local check_dir
      [[ "$home" == "/" ]] && check_dir="$parent" || check_dir="${home}${parent}"
      if [[ -L "$check_dir" ]]; then
        log "Refusing symlinked directory for ${dir_label}: $check_dir"
        return 1
      fi
      if [[ -e "$check_dir" && ! -d "$check_dir" ]]; then
        log "Refusing non-directory path for ${dir_label}: $check_dir"
        return 1
      fi
      if [[ -d "$check_dir" ]]; then
        if [[ ! -x "$check_dir" ]]; then
          log "Cannot search directory for ${dir_label}: $check_dir"
          return 1
        fi
        writable_parent="$check_dir"
      fi
    done
  fi
  [[ "$home" == "/" ]] && target="/${rel}" || target="${home}/${rel}"
  if [[ -L "$target" ]]; then
    log "Refusing symlinked ${file_label}: $target"
    return 1
  fi
  if [[ -e "$target" && ! -f "$target" ]]; then
    log "Refusing non-regular ${file_label}: $target"
    return 1
  fi
  if [[ -f "$target" && ! -r "$target" ]]; then
    log "Cannot read existing ${file_label}: $target"
    return 1
  fi
  if [[ $preview -eq 0 && -f "$target" && ! -w "$target" ]]; then
    log "Cannot write ${file_label}: $target"
    return 1
  fi
  if [[ $preview -eq 0 && ! -w "$writable_parent" ]]; then
    log "Cannot write directory for ${dir_label}: $writable_parent"
    return 1
  fi
  return 0
}

_check_fenced_block_markers() {
  local target="$1" begin_marker="$2" end_marker="$3" quiet="${4:-0}" err_msg="${5:-}"
  local line="" nr=0 bc=0 ec=0 bl=0 el=0
  while IFS= read -r line || [[ -n "$line" ]]; do
    nr=$((nr + 1))
    if [[ "$line" == "$begin_marker" ]]; then
      bc=$((bc + 1))
      [[ $bl -ne 0 ]] || bl=$nr
    elif [[ "$line" == "$end_marker" ]]; then
      ec=$((ec + 1))
      [[ $el -ne 0 ]] || el=$nr
    fi
  done < "$target" || return 1
  if [[ $bc -eq 0 && $ec -eq 0 ]]; then
    return 0
  fi
  if [[ $bc -ne 1 || $ec -ne 1 || $bl -ge $el ]]; then
    [[ $quiet -eq 1 ]] || log "$err_msg"
    return 1
  fi
  return 2
}

# Replace (or remove when block file is empty) a fenced block inside $1, writing result to $5.
_write_managed_fenced_block() {
  local target="$1" begin_marker="$2" end_marker="$3" block_file="$4" out_file="$5" line="" skip=0 read_rc=0
  local LC_ALL=C bytes=0
  : >"$out_file" || return 1
  while :; do
    read_rc=0
    IFS= read -r line || read_rc=$?
    if [[ $read_rc -ne 0 && -z "$line" ]]; then
      break
    fi
    bytes=$((bytes + ${#line} + (read_rc == 0)))
    if [[ "$line" == "$begin_marker" ]]; then
      if [[ -n "$block_file" && -s "$block_file" ]]; then
        cat -- "$block_file" || return 1
      fi
      skip=1
      continue
    elif [[ "$line" == "$end_marker" ]]; then
      skip=0
      continue
    fi
    if [[ $skip -eq 0 ]]; then
      if [[ $read_rc -eq 0 ]]; then
        printf '%s\n' "$line" || return 1
      else
        printf '%s' "$line" || return 1
      fi
    fi
  done <"$target" >"$out_file" || return 1
  # A failed read looks like EOF even when some of the user's lines are still missing.
  [[ $bytes == "$(wc -c <"$target")" ]]
}

. "$SCRIPT_DIR/lib/shell-hooks.sh"

GPG_CONF_BEGIN="# >>> lightXDM GPG setup >>>"
GPG_CONF_END="# <<< lightXDM GPG setup <<<"

. "$SCRIPT_DIR/lib/gpg.sh"
. "$SCRIPT_DIR/lib/login-mode.sh"
. "$SCRIPT_DIR/lib/disk-initramfs.sh"
. "$SCRIPT_DIR/lib/disk-password.sh"
. "$SCRIPT_DIR/lib/start-locked.sh"

# Print the trimmed ~/.config/lightxdm/<name> path under HOME.
lightxdm_config_file_path() {
  local name="$1" home="${HOME:-}"
  while [[ "$home" == */ ]]; do
    home="${home%/}"
  done
  printf '%s/.config/lightxdm/%s\n' "$home" "$name"
}

# Validate target path safety under ~/.config/lightxdm for a user-managed config file.
_check_lightxdm_config_file_path() {
  local name="$1" label="$2" mode="$3" preview="${4:-0}" target="" config_dir="" home="" check_dir="" writable_parent=""
  if [[ -z "${HOME:-}" ]]; then
    log "HOME is unset; cannot locate $label file."
    return 1
  fi
  target="$(lightxdm_config_file_path "$name")"
  config_dir="${target%/*}"
  home="${config_dir%/.config/lightxdm}"
  [[ -n "$home" ]] || home="/"
  if [[ -L "$home" || ! -d "$home" ]]; then
    log "Refusing unsafe home directory for $label: $HOME"
    return 1
  fi
  if [[ ! -x "$home" ]]; then
    log "Cannot search home directory for $label: $home"
    return 1
  fi
  writable_parent="$home"
  for check_dir in "${config_dir%/*}" "$config_dir"; do
    if [[ -L "$check_dir" ]]; then
      log "Refusing symlinked directory for $label: $check_dir (make it a real directory, then re-run)."
      return 1
    fi
    if [[ -e "$check_dir" && ! -d "$check_dir" ]]; then
      log "Refusing non-directory path for $label: $check_dir (make it a real directory, then re-run)."
      return 1
    fi
    if [[ -d "$check_dir" ]]; then
      if [[ ! -x "$check_dir" ]]; then
        log "Cannot search directory for $label: $check_dir"
        return 1
      fi
      writable_parent="$check_dir"
    fi
  done
  if [[ "$mode" == "remove" ]]; then
    if [[ ! -e "$target" && ! -L "$target" ]]; then
      return 0
    fi
    if [[ ! -L "$target" && ! -f "$target" ]]; then
      log "Refusing non-regular $label file: $target (move it aside, then re-run)."
      return 1
    fi
    if [[ $preview -eq 0 && ! -w "$writable_parent" ]]; then
      log "Cannot write directory for $label: $writable_parent"
      return 1
    fi
    return 0
  fi
  if [[ -L "$target" ]]; then
    log "Refusing symlinked $label file: $target"
    return 1
  fi
  if [[ -e "$target" && ! -f "$target" ]]; then
    log "Refusing non-regular $label file: $target (move it aside, then re-run)."
    return 1
  fi
  if [[ $preview -eq 0 && ! -w "$writable_parent" ]]; then
    log "Cannot write directory for $label: $writable_parent"
    return 1
  fi
  return 0
}

# Atomically write ~/.config/lightxdm/<name> with mode 0644 after creating its directory and re-checking path safety.
# Optional $4.. run the caller's check function (defaulting to _check_lightxdm_config_file_path in write mode).
_write_lightxdm_config_file() {
  local name="$1" content="$2" label="$3" check_fn="${4:-}" target="" dir="" tmp=""
  target="$(lightxdm_config_file_path "$name")"
  dir="${target%/*}"
  if [[ ! -d "$dir" ]]; then
    mkdir -p -- "$dir" || {
      log "Failed creating directory for $label: $dir"
      return 1
    }
  fi
  if [[ -n "$check_fn" ]]; then
    shift 4
    "$check_fn" "$@" || return 1
  else
    _check_lightxdm_config_file_path "$name" "$label" "write" 0 || return 1
  fi
  tmp="$(mktemp -- "${dir}/.${name}.XXXXXX")" || {
    log "Failed writing $label file $target."
    return 1
  }
  if ! { printf '%s' "$content" >|"$tmp" && chmod 644 -- "$tmp" && mv -Tf -- "$tmp" "$target"; }; then
    rm -f -- "$tmp" 2>/dev/null || true
    log "Failed writing $label file $target."
    return 1
  fi
  return 0
}

# Validate the --autostart-delay value (1-30 without leading zeros, or off) and target path safety.
check_autostart_delay_path() {
  local value="$1" preview="${2:-0}" mode="write"
  case "$value" in
    off) mode="remove" ;;
    [123456789] | [12][0123456789] | 30) ;;
    *)
      refuse_options "Invalid value for --autostart-delay: $value (valid values: 1-30 or off)"
      ;;
  esac
  _check_lightxdm_config_file_path "autostart-delay" "auto-start delay" "$mode" "$preview"
}

# Validate the --crash-window value (30-300 without leading zeros, or default) and target path safety.
check_crash_window_path() {
  local value="$1" preview="${2:-0}" mode="write"
  case "$value" in
    default) mode="remove" ;;
    [3456789][0123456789] | [12][0123456789][0123456789] | 300) ;;
    *)
      refuse_options "Invalid value for --crash-window: $value (valid values: 30-300 or default)"
      ;;
  esac
  _check_lightxdm_config_file_path "crash-window" "crash window" "$mode" "$preview"
}

# Validate the --session-journal value (on or off) and target path safety.
check_session_journal_path() {
  local value="$1" preview="${2:-0}" mode="write"
  case "$value" in
    on) ;;
    off) mode="remove" ;;
    *)
      refuse_options "Invalid value for --session-journal: $value (valid values: on or off)"
      ;;
  esac
  _check_lightxdm_config_file_path "session-journal" "session journal" "$mode" "$preview"
}

# Succeed with a note when the login file that starts the desktop never reads ~/.config/lightxdm/$1: a ~/.bash_profile of
# v1.1.0, the zsh or fish block of its guide, or a start of the user's own. With $2=1 (a preview) a file gets no note when
# the previewed install writes it: a ~/.bash_profile, and a managed zsh or fish block that install_main's preview_setup_shell
# names. That option leaves a start block of the user's own alone.
login_file_lacks_setting() {
  local install_cmd remedy preview="${2:-0}"
  local SHELL_HOOK_STATUS_LOGIN_SHELL="" SHELL_HOOK_STATUS_KIND="" SHELL_HOOK_STATUS_PATH=""
  local SHELL_HOOK_STATUS_DISPLAY="" SHELL_HOOK_STATUS_STATE="" SHELL_HOOK_STATUS_TEXT=""
  inspect_shell_hook_status
  if [[ ! -f "$SHELL_HOOK_STATUS_PATH" || ! -r "$SHELL_HOOK_STATUS_PATH" ]] || grep -Fq -- "$1" "$SHELL_HOOK_STATUS_PATH"; then
    return 1
  fi
  [[ $preview -eq 0 || "$SHELL_HOOK_STATUS_KIND" != bash &&
    "$SHELL_HOOK_STATUS_KIND $SHELL_HOOK_STATUS_STATE" != "$preview_setup_shell managed" ]] || return 1
  install_cmd="$(script_cmd install.sh)"
  if [[ "$SHELL_HOOK_STATUS_KIND" == bash ]]; then
    remedy="run: $(script_cmd install.sh --update) (if you edited the profile, use $install_cmd --dotfile-updates interactive to review and adopt only ~/.bash_profile, skipping other files; without saved install choices, run instead: $install_cmd --recover --de <id>; <id> is the installed desktop)."
    [[ ! -L "$SHELL_HOOK_STATUS_PATH" ]] ||
      remedy="compare and merge $SCRIPT_DIR/dotfiles/.bash_profile by hand, then choose dismiss for any pending update in $install_cmd --dotfile-updates interactive."
  else
    # A zsh or fish file that starts nothing has nothing to remove.
    shell_has_tty1_hook "$SHELL_HOOK_STATUS_KIND" || [[ $? -eq 2 ]] || return 1
    local remove="remove the start block there, then "
    [[ "$SHELL_HOOK_STATUS_STATE" != managed ]] || remove=""
    remedy="$(shell_hook_link_remedy)" ||
      remedy="${remove}run: $install_cmd --setup-shell $SHELL_HOOK_STATUS_KIND"
  fi
  log "Note: $SHELL_HOOK_STATUS_DISPLAY does not read ~/.config/lightxdm/$1 yet, so TTY1 logins ignore this setting. To get the current start block, $remedy"
}

# Atomically write (1-30) or remove (off) ~/.config/lightxdm/autostart-delay without sudo.
apply_autostart_delay() {
  local value="$1" preview="${2:-0}" target=""
  check_autostart_delay_path "$value" "$preview" || return 1
  target="$(lightxdm_config_file_path "autostart-delay")"

  if [[ "$value" == "off" ]]; then
    if [[ ! -e "$target" && ! -L "$target" ]]; then
      if [[ $preview -eq 1 ]]; then
        printf 'Auto-start delay: off (%s not present; nothing to remove)\n' "$target"
      else
        log "Auto-start delay is already off ($target not present)."
      fi
      return 0
    fi
    if [[ $preview -eq 1 ]]; then
      printf 'Auto-start delay: would remove %s\n' "$target"
      return 0
    fi
    if ! rm -f -- "$target"; then
      log "Failed removing auto-start delay file $target."
      return 1
    fi
    log "Disabled TTY1 auto-start delay (removed $target)."
    return 0
  fi

  if [[ $preview -eq 1 ]]; then
    printf 'Auto-start delay: would set %s s in %s\n' "$value" "$target"
    login_file_lacks_setting autostart-delay 1 || :
    return 0
  fi
  _write_lightxdm_config_file "autostart-delay" "${value}"$'\n' "auto-start delay" check_autostart_delay_path "$value" 0 || return 1
  log "Configured TTY1 auto-start delay: ${value} s ($target)."
  login_file_lacks_setting autostart-delay || :
  return 0
}

# Atomically write (30-300) or remove (default) ~/.config/lightxdm/crash-window without sudo.
apply_crash_window() {
  local value="$1" preview="${2:-0}" target=""
  check_crash_window_path "$value" "$preview" || return 1
  target="$(lightxdm_config_file_path "crash-window")"

  if [[ "$value" == "default" ]]; then
    if [[ ! -e "$target" && ! -L "$target" ]]; then
      if [[ $preview -eq 1 ]]; then
        printf 'Crash window: default (30 s; %s not present; nothing to remove)\n' "$target"
      else
        log "Crash window is already default (30 s; $target not present)."
      fi
      return 0
    fi
    if [[ $preview -eq 1 ]]; then
      printf 'Crash window: would remove %s (restoring 30 s default)\n' "$target"
      return 0
    fi
    if ! rm -f -- "$target"; then
      log "Failed removing crash window file $target."
      return 1
    fi
    log "Restored default TTY1 crash window (30 s; removed $target)."
    return 0
  fi

  if [[ $preview -eq 1 ]]; then
    printf 'Crash window: would set %s s in %s\n' "$value" "$target"
    login_file_lacks_setting crash-window 1 || :
    return 0
  fi
  _write_lightxdm_config_file "crash-window" "${value}"$'\n' "crash window" check_crash_window_path "$value" 0 || return 1
  log "Configured TTY1 crash window: ${value} s ($target)."
  login_file_lacks_setting crash-window || :
  return 0
}

# Atomically create (on) or remove (off) ~/.config/lightxdm/session-journal without sudo.
apply_session_journal() {
  local value="$1" preview="${2:-0}" target=""
  check_session_journal_path "$value" "$preview" || return 1
  target="$(lightxdm_config_file_path "session-journal")"

  if [[ "$value" == "off" ]]; then
    if [[ ! -e "$target" && ! -L "$target" ]]; then
      if [[ $preview -eq 1 ]]; then
        printf 'Session journal: off (%s not present; nothing to remove)\n' "$target"
      else
        log "Session journal is already off ($target not present)."
      fi
      return 0
    fi
    if [[ $preview -eq 1 ]]; then
      printf 'Session journal: would remove %s\n' "$target"
      return 0
    fi
    if ! rm -f -- "$target"; then
      log "Failed removing session journal file $target."
      return 1
    fi
    log "Disabled TTY1 session journal (removed $target)."
    return 0
  fi

  if [[ $preview -eq 1 ]]; then
    printf 'Session journal: would create %s\n' "$target"
    login_file_lacks_setting session-journal 1 || :
    return 0
  fi
  _write_lightxdm_config_file "session-journal" "" "session journal" check_session_journal_path "$value" 0 || return 1
  log "Enabled TTY1 session journal ($target)."
  login_file_lacks_setting session-journal || :
  return 0
}

# Check the settings given in install_main's autostart_delay, crash_window and session_journal before the first is written.
check_home_settings() {
  [[ -z "$autostart_delay" ]] || check_autostart_delay_path "$autostart_delay" "$1" || return 1
  [[ -z "$crash_window" ]] || check_crash_window_path "$crash_window" "$1" || return 1
  [[ -z "$session_journal" ]] || check_session_journal_path "$session_journal" "$1" || return 1
}

# Write them, or with $1=1 print what would be written.
apply_home_settings() {
  [[ -z "$autostart_delay" ]] || apply_autostart_delay "$autostart_delay" "$1" || return 1
  [[ -z "$crash_window" ]] || apply_crash_window "$crash_window" "$1" || return 1
  [[ -z "$session_journal" ]] || apply_session_journal "$session_journal" "$1" || return 1
}

# --- Main ---

main() {
  local install_uid="" shared_login=1 claim_owner=0 claim_pending=0 owner_lock_fd="" sudo_ready=0 rc
  local session_args=()
  install_main "$@"
  rc=$?
  [[ -z "$owner_lock_fd" ]] || exec {owner_lock_fd}<&-
  return "$rc"
}

# Record an option seen by parse_install_args in install_main's seen_opts array (deduplicated).
record_seen_opt() {
  local opt="$1" existing
  if (( ${#seen_opts[@]} > 0 )); then
    for existing in "${seen_opts[@]}"; do
      [[ "$existing" != "$opt" ]] || return 0
    done
  fi
  seen_opts+=("$opt")
}

# Succeed iff every option recorded in install_main's seen_opts matches one of the allowed arguments.
only_options_seen() {
  local seen allowed matched
  if (( ${#seen_opts[@]} == 0 )); then
    return 0
  fi
  for seen in "${seen_opts[@]}"; do
    matched=0
    for allowed in "$@"; do
      if [[ "$seen" == "$allowed" ]]; then
        matched=1
        break
      fi
    done
    [[ $matched -eq 1 ]] || return 1
  done
  return 0
}

# Refuse install_main's command line; help_cmd is its local.
refuse_options() {
  option_error "$1" "${help_cmd[@]}"
}

# Parse install.sh's options into install_main's option locals through dynamic scope.
# Declares only scratch local opt; exits on --help and on bad input.
parse_install_args() {
  while [[ $# -gt 0 ]]; do
    local opt="$1"
    case "$1" in
      -h | --help)
        echo "$usage"
        cat <<'EOF'

Sets up a desktop from a TTY1 login instead of a display manager: X11 desktops start with startx and Plasma, GNOME and Budgie start on Wayland.
A default run, as your regular user, finds the desktop first (detected, chosen from a menu, or --de) and then asks for your sudo
password (again only if the package download outlasts sudo's timeout):
  - installs the packages for the desktop
  - copies ~/.bash_profile and ~/.xinitrc (or ~/.wayland-session for Wayland sessions), saving your own versions first
  - adds the TTY1 start block to the login file of a zsh or fish login shell that has none (see --setup-shell)
  - appends keyring unlock lines to /etc/pam.d/login (backup at /etc/pam.d/login.lightxdm.bak)
  - for GNOME, adds a TTY1-only PAM line to register the login session as Wayland
  - disables installed display managers (uninstall.sh re-enables them)
  - if TTY1 uses systemd's usual password login, the first run shows the Arch Linux logo there and asks only for your
    password. Other accounts log in on Ctrl+Alt+F2 (--password-login keeps the user name prompt). A later run asks
    on a terminal before making this change. Both leave a login command of your own in place

Options:
  --set-owner <user> as root, assign the machine login configuration to this account (optional --dry-run).
                    Use it to adopt an older install or transfer ownership before the new owner's install.
  --de <id>         configure this desktop: plasma gnome xfce lxqt lxde mate cinnamon budgie i3, or a custom
                    id with a ~/.config/lightxdm/.xinitrc-<id> or .wayland-session-<id> template
                    (--no-packages implied, refuses if both templates exist)
                    custom sessions that start Plasma default to KWallet, all others to GNOME Keyring
  --list-packages   print the packages for --de <id> and exit; changes nothing
  --dry-run         preview the resolved install and exit; no sudo or file changes. Without --de <id> it detects the
                    desktop, and stops with the ids to choose from when it finds none or more than one
  --non-interactive fail instead of prompting for sudo credentials (an install then requires --de or --install-session)
  --init-template   create ~/.config/lightxdm/.xinitrc-<id> (or .wayland-session-<id> for Plasma, GNOME and Budgie) for --de <id> to edit, and exit
                    (a custom id uses the shared X11 startup unless --wayland is used)
  --from-session <path> with --init-template [--de <custom-id>], use a session entry's Exec and all its DesktopNames entries, joined with colons
                    (infers Wayland for wayland-sessions; derives the id from the entry filename unless --de is given;
                    literal arguments or plain double-quoted words only; no field codes or backslash escapes)
  --install-session <path> validate a custom X11/Wayland .desktop entry, create ~/.config/lightxdm/ template if missing,
                    and run the custom install (--no-packages implied; infers Wayland for wayland-sessions or --wayland;
                    optional --de <custom-id>, --wayland, --uwsm, --dry-run, --non-interactive, --keyring, --no-keyring, --autologin, --password-login, --picture, --disk-password, --setup-shell, --setup-gpg, --gpg-ssh, --gpg-replace-pinentry, --autostart-delay, --crash-window, --session-journal)
                    the stock GNOME Wayland entry defaults to the built-in gnome launcher
                    --install-session and --from-session also take a session name without a slash (sway or sway.desktop),
                    looked up in the directories --list-sessions scans; a name that is both X11 and Wayland is refused unless --wayland or --uwsm picks the Wayland entry
  --wayland         with --init-template --de <custom-id>, create a minimal Wayland template (default command: exec <id>); also accepted with --install-session <path>
  --uwsm            with --init-template (--wayland or a wayland-sessions entry) or --install-session <path> for a Wayland entry, start the
                    compositor through uwsm (exec uwsm start -- <command>) so graphical-session.target user services follow it
  --no-packages     skip package installation
  --keyring <gnome|kwallet> choose the PAM keyring backend for a custom id
                    (cannot combine with --no-keyring or --init-template)
  --check-keyring <gnome|kwallet|auto> report the existing collection's state from your desktop session and exit
                    (use alone or with --json, without sudo; no service activation or prompts; 0=unlocked, 1=locked, 2=unavailable;
                    auto picks the backend as --setup-gpg auto does and names it on stderr)
  --verify-session  verify the live desktop session (TTY1, session type vs template, keyring unlock, power-off via pkcheck,
                    gpg-agent SSH display, and systemd user activation display) and exit (use alone, with --json, or with
                    --sync-env [--dry-run], without sudo; uses loginctl if XDG_SESSION_ID is unset; skips keyring on
                    --no-keyring or unconfigured PAM, power-off if pkcheck is missing, gpg-agent display unless SSH_AUTH_SOCK
                    uses gpg-agent with a display, and activation display if systemctl is missing, the user manager is
                    unreachable, or neither WAYLAND_DISPLAY nor DISPLAY is set; 0=ok, 1=mismatch)
  --sync-env        with --verify-session (optional --dry-run; not with --json or over SSH), run the printed user-scoped
                    gpg-agent and/or dbus-update-activation-environment fix for whichever of those two checks failed in the
                    live session (skipping empty environment variables) and recheck them; changes this session only
  --session-log     print the log of the last TTY1 desktop start from the source this setup writes to
                    (journalctl -t lightxdm, journalctl --user, or Xorg.0.log), anchored on
                    ~/.config/lightxdm/no-autostart when present, else this boot's last 50 lines
                    (use alone, without sudo; refuses root; 0=printed, 1=no source or unsafe path)
  --no-keyring      skip keyring packages and keyring PAM lines (use with autologin)
                    For TTY1 password login, installation and --fix still require an authentication rule
                    in /etc/pam.d/login before disabling a display manager.
  --autologin       also log in on TTY1 without a password (requires --no-keyring)
  --password-login  make TTY1 ask for a user name and a password: remove lightXDM's TTY1 login override and verify
                    password login before configuring PAM
                    (with --no-keyring, remove lightXDM's keyring PAM setup)
  --picture <tux|arch> with --password-login or --login-mode preset-user, TTY1 shows Tux or the Arch Linux logo and
                    asks only for your password (arch is the default picture)
  --disk-password <on|off> reuse the LUKS disk passphrase to open the desktop and unlock its keyring on TTY1
                    (requires preset-user mode, matching disk and account passwords, and a booted system;
                    standalone with optional --dry-run and --non-interactive, or combined with install / --install-session)
  --start-locked    start Plasma on Wayland on TTY1 from another login (such as SSH) with the screen locked
                    (machine login owner only; reads your password once on a terminal; optional --dry-run)
  --update          apply a newer lightXDM to the last finished install with its saved choices, changing
                    only what lightXDM installed and you left as it was: edited dotfiles stay (the template
                    goes beside them as *.lightxdm-new), removed packages stay removed, display managers you
                    enabled stay enabled, PAM lines you removed stay removed (ones lost to a .pacnew that
                    you took over unchanged come back). Autologin stays as it is. The owner's update renews
                    a preset user's TTY1 start script unless you edited it. For GNOME, it restores a missing
                    settings file (/etc/lightxdm/gnome-session-type.conf) and keeps your edits to a readable
                    regular file.
                    If the saved desktop does not need that file, it saves edits before removing the file.
                    If no owner is recorded, it asks on a terminal whether your account set lightXDM up.
                    It ends with any problems --doctor finds (combinable with
                    --dry-run, --non-interactive, and --dotfile-updates <diff|accept|dismiss|interactive>;
                    interactive cannot combine with --non-interactive)
  --undo-update     take every package back to its version at the last good login on TTY1, all in one pacman
                    transaction or none: from the package cache, else from the Arch Linux Archive. Packages
                    installed since then and packages from no repository stay (optional --dry-run)
  --pam-only        add lightXDM's lines (for --de <id>, or the saved desktop) to /etc/pam.d/login
                    (keyring unlock and GNOME's session-type block). For GNOME, also restore the shipped
                    /etc/lightxdm/gnome-session-type.conf. Remove it for desktops that do not need it.
                    Before either change, save edits to a readable regular file as
                    /etc/lightxdm/gnome-session-type.conf.lightxdm-edited. With --no-keyring, update
                    GNOME's block and settings file as needed and remove /etc/lightxdm/pam-keyring
                    if the login file has no keyring lines. No packages, dotfiles or display managers change.
                    Saved choices record only the keyring it turns on for the saved desktop.
                    An explicit built-in --de with --no-keyring works without a home directory
  --take-pacnew     with --pam-only, replace /etc/pam.d/login with /etc/pam.d/login.pacnew, put
                    lightXDM's lines back and remove the .pacnew last, only when the login file differs
                    from its original backup (or recorded base) solely by lightXDM's lines.
                    For a backup match alone, it also refuses to drop an older module or include
                    target unless it restores that keyring module. Preview with --dry-run.
                    For the saved desktop, keyring unlock stays off while it is switched off
                    Verifies .pacnew against the owning package's mtree sha256 and keeps the previous login file at /etc/pam.d/login.lightxdm-pre-pacnew
  --status          show the current lightXDM configuration, login-shell hook state, dotfile state, PAM state (including
                    stale-non-gnome in --json when a current-user GNOME block remains on a non-GNOME desktop), disabled
                    display managers and TTY1 autologin status without sudo or changes (use alone, or with --json)
  --json            with --status, --preflight, --doctor, --list-sessions, --check-keyring, or --verify-session, print the read-only result as structured JSON on stdout
  --list-sessions   scan installed X11 and Wayland session entries (system /usr/share and user ~/.local/share),
                    check executables, and suggest --init-template --from-session commands without sudo or changes (use alone, or with --json)
  --shell-snippet <zsh|fish> print the non-bash TTY1 auto-start block for ~/.zprofile ($ZDOTDIR/.zprofile) or
                    ~/.config/fish/config.fish ($XDG_CONFIG_HOME/fish/config.fish) without sudo or changes (use alone)
  --setup-shell <zsh|fish|auto|none|remove> install, update, or remove the managed TTY1 auto-start hook in ~/.zprofile ($ZDOTDIR/.zprofile)
                    or ~/.config/fish/config.fish ($XDG_CONFIG_HOME/fish/config.fish), when inside $HOME
                    (alone with optional --dry-run, or pair zsh/fish/auto with --de <id>, --install-session or --recover)
                    An install and --recover write a missing or older block of your login shell without this option;
                    none, only with --de <id> or --install-session, leaves the file as it is
  --setup-gpg <gnome|kwallet|auto|remove> configure (or remove) a fenced keyring-backed pinentry-program block in
                    ~/.gnupg/gpg-agent.conf ($GNUPGHOME/gpg-agent.conf when inside $HOME) and reload gpg-agent
                    (standalone with optional --gpg-ssh, --gpg-replace-pinentry and --dry-run, or combined with install);
                    gnome, kwallet and auto leave gpg-agent.conf as it is, with no reload, when a pinentry-program line
                    outside the block exists (--gpg-ssh then adds nothing) unless --gpg-replace-pinentry is given;
                    remove restores lines commented under '# lightXDM replaced: ' when no other pinentry-program line remains
  --gpg-ssh         with --setup-gpg <gnome|kwallet|auto>, also write enable-ssh-support in the managed block
                    A later --setup-gpg without it keeps the setting; --setup-gpg remove takes it out.
  --gpg-replace-pinentry with --setup-gpg <gnome|kwallet|auto>, comment out existing unmanaged pinentry-program lines under
                    '# lightXDM replaced: ' and write the managed block (restored by --setup-gpg remove when safe)
  --autostart-delay <seconds|off> set (1-30) or remove (off) ~/.config/lightxdm/autostart-delay for the TTY1
                    "press any key for a shell" escape window without sudo (alone or with --crash-window,
                    --session-journal and --dry-run, or combined with install / --install-session)
  --crash-window <seconds|default> set (30-300) or remove (default, 30 s) ~/.config/lightxdm/crash-window for the TTY1
                    crash-loop pause window (3 starts within the window) without sudo
                    (combines like --autostart-delay)
  --session-journal <on|off> create (on) or remove (off) ~/.config/lightxdm/session-journal to send TTY1
                    desktop launcher output to the systemd journal (journalctl -b -t lightxdm) without sudo
                    (combines like --autostart-delay)
  --preflight       check user/sudo, the home directory (an unset, missing or non-directory $HOME, or a symlinked one
                    root alone does not control, is a blocker, as the installer refuses it),
                    pacman/systemctl, pacman lock and sync database freshness, getty@tty1.service, display managers,
                    console keymap vs desktop layout, system locale, running kernel modules, NVIDIA modesetting for Wayland, login shell,
                    systemd-homed account, and installed desktops without sudo or changes,
                    then suggest the next command (use alone, or with --json)
  --guided          interactive first-run onboarding wizard: runs --preflight first, helps pick a detected or custom
                    .desktop session or built-in desktop, keyring/autologin mode, --uwsm for a custom Wayland session,
                    and zsh/fish shell hook, offers GPG pinentry setup with --setup-gpg and --gpg-ssh (skipped when
                    gpg-agent.conf already sets its own pinentry-program), prints the
                    equivalent command and --dry-run preview, and asks confirmation before sudo/changes (optional --dry-run)
  --doctor          verify the home directory (an unset, missing or non-directory $HOME, or a symlinked one root alone
                    does not control, fails, as the installer refuses it),
                    post-install session launcher, shell hooks, PAM keyring/GNOME rules (fails if a required GNOME block
                    names another user, warns on stale-non-gnome), default keyring/wallet, .pacnew drift,
                    console keymap vs desktop layout, system locale, running kernel modules, NVIDIA modesetting for Wayland,
                    and systemd boot health without sudo or changes, with fix commands (use alone, or with --json)
  --recover         restore broken or paused home session dotfiles from validated templates without sudo or
                    package/PAM/systemd changes, saving any edits as *.lightxdm-edited* and clearing
                    ~/.config/lightxdm/no-autostart; also writes a missing or older zsh or fish start block
                    of your login shell (optional --dry-run, --de <id>, and --setup-shell <zsh|fish|auto>)
  --resume-autostart check the active TTY1 launcher and, if it passes, clear ~/.config/lightxdm/no-autostart
                    and crash-loop attempt counters without sudo or rewriting home dotfiles (optional --dry-run)
  --fix             automatically diagnose and repair broken home dotfiles, a paused TTY1 auto-start (lifted without
                    rewriting dotfiles that pass their checks), missing non-bash shell hooks,
                    missing/partial PAM keyring or GNOME rules (rewrite a required GNOME block for the machine login
                    owner and remove a stale-non-gnome block), masked/disabled getty@tty1.service, and re-enabled display
                    managers; preserves valid user-edited templates, elevates with sudo only when system
                    state needs repair or inspection, and re-runs --doctor
                    (optional --dry-run, --non-interactive, and --de <id>)
  --login-mode <password|preset-user|autologin> switch an existing setup between password login with PAM keyring
                    unlock (or without keyring unlock with --no-keyring), the same login with a picture that
                    asks only for your password (preset-user), and passwordless TTY1 autologin without touching
                    dotfiles, packages, shell hooks, or display managers (optional --dry-run, --non-interactive,
                    except for autologin: --de <id>, --keyring <gnome|kwallet>, --no-keyring,
                    and with preset-user: --picture <tux|arch>)
                    Switching modes saves an edited TTY1 drop-in as lightxdm-autologin.conf.lightxdm-edited.
                    Switching on a preset user saves an edited start script as /etc/lightxdm/tty1-login.lightxdm-edited.
  --dotfile-updates <diff|accept|dismiss|interactive> inspect, adopt (preserving *.lightxdm-edited* backups,
                    permissions, and installed-dotfiles hashes), or dismiss pending *.lightxdm-new updates
                    left by --update without sudo (optional --dry-run; also combinable with --update)
                    Adopting a launcher checks its syntax and session commands, including in a preview.
                    If a dotfile links to its waiting copy, dismiss refuses to remove that copy.

uninstall.sh reverts these changes; installed packages stay.
EOF
        exit 0
        ;;
      --list-packages)
        list_only=1
        shift
        ;;
      --set-owner)
        if [[ -z "${2:-}" || "$2" == -* ]]; then
          refuse_options "--set-owner requires an account name."
        fi
        set_owner="$2"
        shift 2
        ;;
      --list-sessions)
        list_sessions=1
        shift
        ;;
      --preflight)
        preflight_only=1
        shift
        ;;
      --guided)
        guided=1
        shift
        ;;
      --doctor)
        doctor_only=1
        shift
        ;;
      --shell-snippet)
        if [[ $# -lt 2 || -z "$2" || "$2" == -* ]]; then
          refuse_options "Missing argument for --shell-snippet (valid shells: zsh fish)"
        fi
        case "$2" in
          zsh | fish) shell_snippet="$2" ;;
          *)
            refuse_options "Invalid shell for --shell-snippet: $2 (valid shells: zsh fish)"
            ;;
        esac
        shift 2
        ;;
      --setup-shell)
        if [[ $# -lt 2 || -z "$2" || "$2" == -* ]]; then
          refuse_options "Missing argument for --setup-shell (valid options: zsh fish auto none remove)"
        fi
        case "$2" in
          zsh | fish | auto | none | remove) setup_shell="$2" ;;
          *)
            refuse_options "Invalid option for --setup-shell: $2 (valid options: zsh fish auto none remove)"
            ;;
        esac
        shift 2
        ;;
      --setup-gpg)
        if [[ $# -lt 2 || -z "$2" || "$2" == -* ]]; then
          refuse_options "Missing argument for --setup-gpg (valid options: gnome kwallet auto remove)"
        fi
        case "$2" in
          gnome | kwallet | auto | remove) setup_gpg="$2" ;;
          *)
            refuse_options "Invalid option for --setup-gpg: $2 (valid options: gnome kwallet auto remove)"
            ;;
        esac
        shift 2
        ;;
      --gpg-ssh)
        gpg_ssh=1
        shift
        ;;
      --gpg-replace-pinentry)
        gpg_replace_pinentry=1
        shift
        ;;
      --autostart-delay)
        if [[ $# -lt 2 || -z "$2" || "$2" == --* || "$2" == -h ]]; then
          refuse_options "Missing argument for --autostart-delay (valid values: 1-30 or off)"
        fi
        case "$2" in
          off | [123456789] | [12][0123456789] | 30) autostart_delay="$2" ;;
          *)
            refuse_options "Invalid value for --autostart-delay: $2 (valid values: 1-30 or off)"
            ;;
        esac
        shift 2
        ;;
      --crash-window)
        if [[ $# -lt 2 || -z "$2" || "$2" == --* || "$2" == -h ]]; then
          refuse_options "Missing argument for --crash-window (valid values: 30-300 or default)"
        fi
        case "$2" in
          default | [3456789][0123456789] | [12][0123456789][0123456789] | 300) crash_window="$2" ;;
          *)
            refuse_options "Invalid value for --crash-window: $2 (valid values: 30-300 or default)"
            ;;
        esac
        shift 2
        ;;
      --session-journal)
        if [[ $# -lt 2 || -z "$2" || "$2" == -* ]]; then
          refuse_options "Missing argument for --session-journal (valid values: on or off)"
        fi
        case "$2" in
          on | off) session_journal="$2" ;;
          *)
            refuse_options "Invalid value for --session-journal: $2 (valid values: on or off)"
            ;;
        esac
        shift 2
        ;;
      --disk-password)
        if [[ $# -lt 2 || -z "$2" || "$2" == -* ]]; then
          refuse_options "Missing argument for --disk-password (valid values: on or off)"
        fi
        case "$2" in
          on | off) disk_password="$2" ;;
          *)
            refuse_options "Invalid value for --disk-password: $2 (valid values: on or off)"
            ;;
        esac
        shift 2
        ;;
      --start-locked)
        start_locked=1
        shift
        ;;
      --dry-run)
        dry_run=1
        shift
        ;;
      --non-interactive)
        non_interactive=1
        shift
        ;;
      --no-packages)
        no_packages=1
        shift
        ;;
      --no-keyring)
        no_keyring=1
        shift
        ;;
      --keyring)
        if [[ $# -lt 2 || "$2" == -* ]]; then
          refuse_options "Missing argument for --keyring (valid backends: gnome kwallet)"
        fi
        case "$2" in
          gnome | kwallet) keyring="$2" ;;
          *)
            refuse_options "Invalid keyring backend: $2 (valid backends: gnome kwallet)"
            ;;
        esac
        shift 2
        ;;
      --check-keyring)
        if [[ $# -lt 2 || "$2" == -* ]]; then
          refuse_options "Missing argument for --check-keyring (valid backends: gnome kwallet auto)"
        fi
        case "$2" in
          gnome | kwallet | auto) check_keyring="$2" ;;
          *)
            refuse_options "Invalid keyring backend: $2 (valid backends: gnome kwallet auto)"
            ;;
        esac
        shift 2
        ;;
      --verify-session)
        verify_session=1
        shift
        ;;
      --sync-env)
        sync_env=1
        shift
        ;;
      --session-log)
        session_log=1
        shift
        ;;
      --resume-autostart)
        resume_autostart=1
        shift
        ;;
      --no-polkit-rule)
        no_polkit_rule=1
        shift
        ;;
      --autologin | --password-login)
        if [[ -n "$install_login" && "$install_login" != "$1" ]]; then
          refuse_options "--autologin and --password-login cannot be combined."
        fi
        install_login="$1"
        shift
        ;;
      --picture)
        case "${2:-}" in
          tux | arch) picture="$2" ;;
          *)
            refuse_options "--picture needs one of: tux arch"
            ;;
        esac
        shift 2
        ;;
      --update)
        update=1
        shift
        ;;
      --undo-update)
        undo_update=1
        shift
        ;;
      --recover)
        recover=1
        shift
        ;;
      --fix)
        fix_mode=1
        shift
        ;;
      --login-mode)
        if [[ $# -lt 2 || -z "$2" || "$2" == -* ]]; then
          refuse_options "Missing argument for --login-mode (valid modes: password preset-user autologin)"
        fi
        case "$2" in
          password | preset-user | autologin) login_mode="$2" ;;
          *)
            refuse_options "Invalid login mode: $2 (valid modes: password preset-user autologin)"
            ;;
        esac
        shift 2
        ;;
      --dotfile-updates)
        if [[ $# -lt 2 || -z "$2" || "$2" == -* ]]; then
          refuse_options "Missing argument for --dotfile-updates (valid actions: diff accept dismiss interactive)"
        fi
        case "$2" in
          diff | accept | dismiss | interactive) dotfile_updates="$2" ;;
          *)
            refuse_options "Invalid action for --dotfile-updates: $2 (valid actions: diff accept dismiss interactive)"
            ;;
        esac
        shift 2
        ;;
      --status)
        status_only=1
        shift
        ;;
      --pam-only)
        pam_only=1
        shift
        ;;
      --take-pacnew)
        take_pacnew=1
        shift
        ;;
      --init-template)
        init_template=1
        shift
        ;;
      --wayland)
        wayland=1
        shift
        ;;
      --uwsm)
        uwsm=1
        shift
        ;;
      --json)
        json_output=1
        shift
        ;;
      --from-session)
        if [[ $# -lt 2 || -z "$2" || "$2" == -* ]]; then
          refuse_options "Missing argument for --from-session"
        fi
        from_session="$2"
        shift 2
        ;;
      --install-session)
        if [[ $# -lt 2 || -z "$2" || "$2" == -* ]]; then
          refuse_options "Missing argument for --install-session"
        fi
        install_session="$2"
        shift 2
        ;;
      --de)
        if [[ $# -lt 2 || "$2" == -* ]]; then
          refuse_options "Missing argument for --de (valid ids: $(builtin_de_ids))"
        fi
        de="$2"
        de_specified=1
        shift 2
        ;;
      *)
        refuse_options "Unknown option: $1"
        ;;
    esac
    record_seen_opt "$opt"
  done
}

# Detect or prompt for the target desktop into install_main's local de through dynamic scope: an id, or the
# --install-session options of a chosen ready session. found_de keeps an id that was taken without a question.
# Declares only scratch locals; exits 0 on menu Quit and 1 on EOF/error, or in a preview that would have to ask.
resolve_install_desktop() {
  local detected_output candidate supported_des=() menu_rc=0
  local found="No supported desktop environment" ids="plasma, gnome, budgie, xfce, lxqt, lxde, mate, cinnamon, i3"
  detected_output="$(detect_de)"
  while read -r candidate; do
    case "$candidate" in
      unknown | "") ;;
      *) supported_des+=("$candidate") ;;
    esac
  done <<<"$detected_output"

  if [[ ${#supported_des[@]} -eq 1 ]]; then
    de="${supported_des[0]}"
    found_de="$de"
    log "Detected desktop environment: $de"
    return 0
  fi
  if [[ ${#supported_des[@]} -gt 0 ]]; then
    found="More than one desktop environment"
    ids="detected: ${supported_des[*]}"
  fi
  if [[ $dry_run -eq 1 ]]; then
    log "$found detected, and a preview does not ask. Add --de <id> ($ids), or --install-session <path> for a session that $(script_cmd install.sh) --list-sessions shows."
    exit 1
  fi
  if [[ ${#supported_des[@]} -eq 0 ]]; then
    de="$(prompt_de_selection)" || menu_rc=$?
  else
    de="$(prompt_detected_de_selection "${supported_des[@]}")" || menu_rc=$?
  fi
  [[ $menu_rc -ne 0 ]] || return 0
  [[ $menu_rc -ne 2 ]] || exit 0
  log "No desktop environment was chosen. Pass --de <id> to select one ($ids). Exiting."
  exit 1
}

# Warn when nothing locks the screen of the desktop in the caller's de once it starts without a display manager.
warn_screen_lock() {
  local lock_note=""
  if [[ "$de" == gnome ]]; then
    log "WARNING: GNOME cannot lock the screen without GDM (see $(doc_path installation.md))."
  elif light_locker_target "$de" && light_locker_note lock_note; then
    log "WARNING: $lock_note."
  fi
}

# Warn an account whose GNOME cannot start on TTY1, because the block in the login file names somebody else or is missing.
# Only the machine login owner's run writes that block.
warn_gnome_needs_owner() {
  local login
  needs_gnome_session_type "$de" && login="$(read_pam_file "$LOGIN_FILE" 1)" || return 0
  [[ $'\n'"$login"$'\n' != *$'\n'"$(gnome_session_type_block "$real_user")"$'\n'* ]] || return 0
  log "WARNING: GNOME will not start on TTY1 for $real_user: the login setting it needs serves only the machine login owner. See what you can do with: $(script_cmd install.sh) --doctor"
}

# Print the post-install completion summary, screen-lock and console-keymap warnings, reading install_main's
# and main's locals through dynamic scope. Declares only scratch locals.
print_install_summary() {
  if [[ "${UPDATE_RUN:-0}" == 1 ]]; then
    printf '%s\n' "${update_changes:-Nothing changed.}"
    # A light-locker that locks nothing is a risk each time. GNOME's own limit was named by the install.
    [[ "$de" == gnome ]] || warn_screen_lock
    return 0
  fi
  local unlock_summary="Auto-unlock is set"
  local test_summary="Reboot or log out to test"
  local test_summary_after_then="reboot or log out to test"
  if [[ $display_manager_disabled -eq 1 ]]; then
    test_summary="Reboot to test (the disabled display manager keeps running until then, so logging out returns to it)"
    test_summary_after_then="reboot to test (the disabled display manager keeps running until then, so logging out returns to it)"
  fi
  if [[ $no_keyring -eq 1 ]]; then
    unlock_summary="Keyring setup skipped"
  fi

  if [[ "$install_login" == --autologin ]]; then
    unlock_summary+="; TTY1 autologin is enabled ($(script_cmd enable-autologin.sh) --disable reverts it)"
  elif [[ "$install_login" == --password-login ]]; then
    [[ $no_keyring -eq 0 ]] || unlock_summary="lightXDM keyring unlock is off"
    unlock_summary+="; TTY1 requires a password"
    [[ -z "$picture" ]] || unlock_summary+=", but not your user name"
  elif [[ "$tty1_plan" == picture ]]; then
    unlock_summary+=$'\n'"- TTY1 shows the Arch Linux logo and asks only for the password of $real_user; other accounts log in on Ctrl+Alt+F2"
    unlock_summary+=$'\n'"- To ask for a user name on TTY1 again: $(script_cmd enable-autologin.sh) --disable"
  elif [[ $autologin_active -eq 1 ]]; then
    unlock_summary="The keyring lines are set, but TTY1 autologin cannot unlock the keyring"
  fi

  local summary_delay="" summary_delay_file="$HOME/.config/lightxdm/autostart-delay" summary_delay_line=""
  if [[ -n "$autostart_delay" && "$autostart_delay" != off ]]; then
    summary_delay="$autostart_delay"
  elif [[ -d "$HOME/.config" && ! -L "$HOME/.config" && -d "$HOME/.config/lightxdm" && ! -L "$HOME/.config/lightxdm" &&
    -f "$summary_delay_file" && ! -L "$summary_delay_file" ]]; then
    { IFS= read -r summary_delay_line <"$summary_delay_file"; } 2>/dev/null || :
    if [[ -n "$summary_delay_line" && ${#summary_delay_line} -le 2 && "$summary_delay_line" != *[!0123456789]* ]] &&
      ((10#$summary_delay_line >= 1 && 10#$summary_delay_line <= 30)); then
      summary_delay="$((10#$summary_delay_line))"
    fi
  fi

  local PAUSE_RESUME="" PAUSE_FIRST="" pause_run=""
  local pause_text="Desktop auto-start on TTY1 stays paused because ~/.config/lightxdm/no-autostart exists"
  if [[ -z "$shell_profile" && -e "$HOME/.config/lightxdm/no-autostart" ]]; then
    pause_marker_remedy
    pause_run="Run '$PAUSE_RESUME'"
    [[ -z "$PAUSE_FIRST" ]] || pause_run="First $PAUSE_FIRST, then run '$PAUSE_RESUME'"
    pause_run+=" to start $de automatically at the next TTY1 login"
  fi

  # The state of a link says nothing about the file behind it, which Bash reads all the same.
  local bash_recovery="" link_rc=0
  [[ "$SHELL_HOOK_STATUS_STATE" != symlink ]] || shell_has_tty1_hook bash || link_rc=$?
  if [[ "$login_shell" == *bash && ( "$SHELL_HOOK_STATUS_STATE" == @(missing|missing-trigger) || $link_rc -eq 1 ) ]]; then
    bash_recovery=" — restore with: $(script_cmd install.sh) --recover"
    summary_delay=""
  elif [[ "$login_shell" == *bash && -n "$shell_hint" ]]; then
    bash_recovery=" — $shell_hint"
    summary_delay=""
  fi
  if [[ $shared_login -eq 0 ]]; then
    printf 'Configured the %s home files for %s.\n' "$de" "$real_user"
    if [[ -n "$summary_delay" ]] && ! login_file_lacks_setting autostart-delay; then
      printf 'TTY1 auto-start waits %s s for a key press to open a shell (%s --autostart-delay off disables it).\n' \
        "$summary_delay" "$(script_cmd install.sh)"
    fi
    if [[ "$SHELL_HOOK_STATUS_STATE" == ambiguous || -n "$bash_recovery" ]]; then
      printf '%s\n' "$SHELL_HOOK_STATUS_TEXT$bash_recovery"
    elif [[ -n "$pause_run" ]]; then
      printf '%s. %s.\n' "$pause_text" "$pause_run"
    fi
    warn_gnome_needs_owner
    warn_screen_lock
    return 0
  fi
  if [[ "$SHELL_HOOK_STATUS_STATE" == ambiguous || -n "$bash_recovery" ]]; then
    printf '\nlightXDM install complete!\n- %s is configured in ~/%s for %s\n- %s\n- %s\n' \
      "$de" "$session_dotfile" "$real_user" "$unlock_summary" "$SHELL_HOOK_STATUS_TEXT$bash_recovery"
  elif [[ -n "$pause_run" ]]; then
    cat <<EOF

lightXDM install complete!
- $de is configured in ~/$session_dotfile for $real_user
- $unlock_summary
- $pause_text

$pause_run, then $test_summary_after_then.
EOF
  elif [[ -n "$shell_profile" ]]; then
    cat <<EOF

lightXDM install complete!
- $de is configured in ~/$session_dotfile for $real_user (auto-start requires $shell_profile)
- $unlock_summary
- Add the TTY1 auto-start block to $shell_profile ($shell_hint), then $test_summary_after_then

Your login shell ($login_shell) does not read ~/.bash_profile, so $de will not auto-start on TTY1 until you add the auto-start block to $shell_profile (or run '$manual_start' manually).
EOF
  else
    local verify_hint
    verify_hint=$'\n'"After that login, check the session from a terminal in the desktop: $(script_cmd install.sh) --verify-session"
    if [[ $is_wayland -eq 1 ]]; then
      cat <<EOF

lightXDM install complete!
- $de will auto-start on TTY1 for $real_user
- $unlock_summary
- $test_summary

On next boot, after logging in, your desktop environment will start automatically on TTY1.$verify_hint
EOF
    else
      cat <<EOF

lightXDM install complete!
- $de will auto-start on TTY1 for $real_user
- $unlock_summary
- $test_summary

On next boot, after logging in, your desktop environment will start automatically on TTY1. No need to run 'startx'.$verify_hint
EOF
    fi
  fi

  if [[ -n "$summary_delay" ]]; then
    login_file_lacks_setting autostart-delay ||
      printf 'TTY1 auto-start waits %s s for a key press to open a shell (%s --autostart-delay off disables it).\n' \
        "$summary_delay" "$(script_cmd install.sh)"
  elif [[ -z "$bash_recovery" ]]; then
    printf 'For a TTY1 key-press window to open a shell before the desktop starts, run: %s --autostart-delay 5\n' \
      "$(script_cmd install.sh)"
  fi

  warn_screen_lock

  # Not autologin_active: only the keyring step sets it, and a run with --no-keyring skips that step.
  local keymap_note="" autologin_note="" session_type=x11
  [[ $is_wayland -eq 0 ]] || session_type=wayland
  if [[ "$install_login" != --autologin ]] &&
    ! check_console_keymap keymap_note "$de" "$session_type" && ! check_active_autologin_dropin autologin_note; then
    log "WARNING: You type the password on TTY1 with the console keymap: $keymap_note"
  fi
}

# Warn when the login shell starts no desktop on TTY1, and set install_main's login_shell, shell_profile, shell_hint and
# SHELL_HOOK_STATUS_* for the summary. $1 is the session template, $2 the shell whose start block this run writes.
note_login_shell_start() {
  local shell_hook_configured=0
  local SHELL_HOOK_STATUS_LOGIN_SHELL="" SHELL_HOOK_STATUS_KIND="" SHELL_HOOK_STATUS_DISPLAY=""
  inspect_shell_hook_status "$real_user"
  login_shell="$SHELL_HOOK_STATUS_LOGIN_SHELL"
  local main_mode=x11
  [[ "${1##*/}" != .wayland-session-* ]] || main_mode=wayland
  if [[ "$login_shell" == *bash ]]; then
    # --update keeps an edited ~/.bash_profile. The summary shows this note.
    shell_hint="$(own_start_block_note "$de" "$main_mode" "$(script_cmd install.sh) --recover")" || :
  elif [[ -n "$login_shell" && "$SHELL_HOOK_STATUS_STATE" != ambiguous ]]; then
    local main_hook_kind="" main_env_outside=0 main_hook_problem=0
    case "$login_shell" in
      *zsh) main_hook_kind="zsh" ;;
      *fish) main_hook_kind="fish" ;;
    esac
    if [[ -n "$main_hook_kind" ]]; then
      # Asked first, because --setup-shell leaves such a block alone.
      if shell_hint="$(own_start_block_note "$de" "$main_mode")"; then
        shell_profile="$SHELL_HOOK_STATUS_DISPLAY"
      elif [[ "$main_hook_kind" == zsh ]] && shell_hint="$(unseen_zdotdir_note)"; then
        shell_profile="\$ZDOTDIR/.zprofile"
        main_env_outside=1
      elif [[ "$2" == "$main_hook_kind" ]]; then
        shell_hook_configured=1
      else
        case "$SHELL_HOOK_STATUS_STATE" in
          outside-home)
            main_env_outside=1
            case "$main_hook_kind" in
              zsh) shell_profile="\$ZDOTDIR/.zprofile" ;;
              fish) shell_profile="\$XDG_CONFIG_HOME/fish/config.fish" ;;
            esac
            shell_hint="configured shell directory is outside \$HOME; move it inside \$HOME or add the TTY1 snippet manually with '$(script_cmd install.sh) --shell-snippet $main_hook_kind'"
            ;;
          custom)
            shell_hook_configured=1
            ;;
          managed)
            shell_hook_configured=1
            if ! managed_shell_hook_is_current "$main_hook_kind" "$SHELL_HOOK_STATUS_PATH"; then
              log "WARNING: $SHELL_HOOK_STATUS_DISPLAY has an older lightXDM TTY1 auto-start block; update it with '$(script_cmd install.sh) --setup-shell $main_hook_kind'."
            fi
            ;;
          symlink | refused-symlink-dir)
            main_hook_problem=1
            shell_profile="$SHELL_HOOK_STATUS_DISPLAY"
            shell_hint="$(shell_hook_link_remedy)"
            log "WARNING: Login shell for $real_user is $login_shell, and shell hook at $shell_profile cannot be trusted or read ($SHELL_HOOK_STATUS_STATE). Inspect $shell_profile and $shell_hint."
            ;;
          malformed | not-regular | unreadable | unsearchable)
            main_hook_problem=1
            shell_profile="$SHELL_HOOK_STATUS_DISPLAY"
            shell_hint="run '$(script_cmd install.sh) --setup-shell $main_hook_kind' or '$(script_cmd install.sh) --shell-snippet $main_hook_kind' (see $(doc_path startx-autologin.md))"
            log "WARNING: Login shell for $real_user is $login_shell, and shell hook at $shell_profile cannot be trusted or read ($SHELL_HOOK_STATUS_STATE). Inspect $shell_profile and update with $shell_hint."
            ;;
          *)
            shell_profile="$SHELL_HOOK_STATUS_DISPLAY"
            shell_hint="run '$(script_cmd install.sh) --setup-shell $main_hook_kind' or '$(script_cmd install.sh) --shell-snippet $main_hook_kind' (see $(doc_path startx-autologin.md))"
            ;;
        esac
      fi
    else
      # shellcheck disable=SC2088 # literal home-relative display path for user instructions
      shell_profile="~/.profile"
      shell_hint="see \"Other login shells\" in $(doc_path startx-autologin.md)"
    fi
    if [[ $shell_hook_configured -eq 0 && $main_hook_problem -eq 0 ]]; then
      if [[ $main_env_outside -eq 1 ]]; then
        log "WARNING: Login shell for $real_user is $login_shell, which does not read ~/.bash_profile ($shell_hint)."
      else
        log "WARNING: Login shell for $real_user is $login_shell, which does not read ~/.bash_profile. Add the TTY1 auto-start block to $shell_profile ($shell_hint)."
      fi
    fi
  fi
}

# Say what this install changes without a question: the end of a login without a password, and a saved choice that the
# command leaves out. Reads install_main's and main's locals through dynamic scope.
note_unasked_changes() {
  local dm dm_user="" dropped="" add="" with=""
  local SAVED_CHOICES_DE="" SAVED_CHOICES_NO_PACKAGES="" SAVED_CHOICES_PACKAGES="" SAVED_CHOICES_KEYRING="" SAVED_CHOICES_NO_KEYRING=""
  # An update repeats the saved choices and leaves an enabled display manager alone.
  [[ "${UPDATE_RUN:-0}" != 1 ]] || return 0
  if [[ "$tty1_plan" == own ]]; then
    tty1_reason="${tty1_reason//$'\n'/ }"
    log "Note: This install leaves the login on TTY1 as it is (${tty1_reason#*: }). For the Arch Linux logo and a login that asks only for your password, run afterwards: $(script_cmd enable-autologin.sh) --preset-user $real_user"
  fi
  # Both are refused beside --no-keyring.
  [[ -z "$keyring" || -n "$session_keyring" ]] || with=", and leave out --keyring $keyring"
  [[ "$setup_gpg" != auto ]] || with+=", and write --setup-gpg gnome or --setup-gpg kwallet instead of --setup-gpg auto"
  if [[ $shared_login -eq 1 && -z "$install_login" ]]; then
    for dm in "${DM_LIST[@]}"; do
      dm_autologin_user "$dm" dm_user && [[ "$dm_user" == "$real_user" ]] || continue
      grep -Fxq -- "$dm" <<<"$(detect_enabled_dms)" || continue
      # lightXDM's own autologin stays on, so TTY1 asks for nothing.
      check_active_autologin_dropin >/dev/null ||
        log "Note: $dm logs $real_user in without a password today, but TTY1 will ask for it. To keep the login without a password, install with: --no-keyring --autologin (the keyring will not unlock by itself)$with"
      break
    done
  fi
  read_install_choices && [[ "$SAVED_CHOICES_DE" == "$de" ]] || return 0
  [[ "$SAVED_CHOICES_NO_PACKAGES" != 1 || $no_packages -eq 1 ]] || dropped+=" --no-packages"
  if [[ $no_keyring -eq 0 && ( -z "$keyring" || -n "$session_keyring" ) ]]; then
    if [[ "$SAVED_CHOICES_NO_KEYRING" == 1 ]]; then
      dropped+=" --no-keyring"
    elif [[ -n "$SAVED_CHOICES_KEYRING" && "$SAVED_CHOICES_KEYRING" != "${session_keyring:-gnome}" ]] && ! is_builtin_de_id "$de"; then
      # A custom desktop gets the keyring of its session without the option, or GNOME Keyring.
      dropped+=" --keyring $SAVED_CHOICES_KEYRING"
      # Without --de the option is refused, and the desktop came from the menu.
      [[ ${#session_args[@]} -eq 0 ]] || add=" --de $de"
    fi
  fi
  [[ "$dropped" == *--no-keyring* ]] || with=""
  [[ -z "$dropped" ]] ||
    log "Note: the last install of $de used$dropped. This command does not, so that saved choice is dropped. To keep it, add:$add$dropped$with"
}

# Run the live installation steps and own the EXIT trap lifecycle, reading and writing
# install_main's and main's locals through dynamic scope. Declares only scratch locals.
apply_install() {
  # Globals, not locals: the EXIT trap runs after main's locals are gone.
  install_step=""
  completed_steps=()
  # No test of the status: after SIGINT, SIGTERM or SIGHUP bash hands this trap the status 0. A finished run removes
  # the trap, so a step that is still set means that the run stopped.
  # shellcheck disable=SC2154  # install_status is assigned inside the trap string
  trap '
    install_status=$?
    if [[ -n "${install_step:-}" ]]; then
      log "Install stopped during $install_step; already done: ${completed_steps[*]:-none}"
      log "After fixing the error, running the same command again is safe; uninstall.sh reverts configuration changes (installed packages stay)."
    fi
    exit "$install_status"
  ' EXIT

  write_install_pending "$de" "${UPDATE_RUN:-0}"

  if [[ $claim_owner -eq 1 ]]; then
    write_machine_owner "$install_uid" sudo || exit 1
    log "Machine login owner: UID $install_uid."
  fi
  RECORDED_PACKAGES=()
  if [[ $shared_login -eq 0 ]]; then
    log "Configuring home files only."
  elif [[ $no_packages -eq 1 ]]; then
    log "Skipping package installation (--no-packages)."
  else
    install_step="install_packages"
    if [[ $no_keyring -eq 1 ]]; then
      install_packages "$de" --no-keyring
    else
      install_packages "$de"
    fi
    completed_steps+=("$install_step")
  fi
  install_step="check_session_commands"
  check_session_commands "$template" || exit 1
  keep_custom_x_server "$de" "$template"
  install_step="copy_dotfiles"
  copy_dotfiles "$de"
  completed_steps+=("$install_step")
  if [[ "${UPDATE_RUN:-0}" == 1 ]]; then
    install_step="refresh_shell_hooks"
    refresh_managed_shell_hooks_on_update 0
    completed_steps+=("$install_step")
  fi
  local resolved_setup_shell=""
  if [[ -n "$setup_shell" ]]; then
    install_step="apply_shell_hook"
    apply_shell_hook "$setup_shell" 0 || exit 1
    resolved_setup_shell="$(resolve_setup_shell "$setup_shell")" || exit 1
    completed_steps+=("$install_step")
  fi
  if [[ -n "$setup_gpg" ]]; then
    install_step="apply_gpg_setup"
    local gpg_rc=0
    apply_gpg_setup gpg_edit 0 || gpg_rc=$?
    # 3: its program cannot start yet. The message names the way on, and the desktop is what was asked for.
    case "$gpg_rc" in
      0) completed_steps+=("$install_step") ;;
      3) ;;
      *) exit 1 ;;
    esac
  fi
  if [[ -n "$autostart_delay" ]]; then
    install_step="apply_autostart_delay"
    apply_autostart_delay "$autostart_delay" 0 || exit 1
    completed_steps+=("$install_step")
  fi
  if [[ -n "$crash_window" ]]; then
    install_step="apply_crash_window"
    apply_crash_window "$crash_window" 0 || exit 1
    completed_steps+=("$install_step")
  fi
  if [[ -n "$session_journal" ]]; then
    install_step="apply_session_journal"
    apply_session_journal "$session_journal" 0 || exit 1
    completed_steps+=("$install_step")
  fi
  note_login_shell_start "$template" "$resolved_setup_shell"
  if [[ $shared_login -eq 1 ]]; then
    # The PAM steps put a changed file in place by a rename, some of them in a subshell that can leave no note.
    local login_stamp gnome_stamp
    login_stamp="$(stat -Lc %i-%y -- "$LOGIN_FILE" 2>/dev/null || :)"
    gnome_stamp="$(stat -Lc %i-%y -- "$GNOME_SESSION_TYPE_DEST" 2>/dev/null || :)"
    if [[ "$install_login" == --password-login ]]; then
      install_step="configure_password_login"
      configure_password_login "$de" "$real_user" "$keyring" "$no_keyring" 0 "$picture" || exit 1
      completed_steps+=("$install_step")
    elif [[ $no_keyring -eq 1 ]]; then
      skip_keyring_pam 0
    else
      install_step="configure_pam"
      configure_pam "$de" 0 "$keyring"
      completed_steps+=("$install_step")
    fi
    install_step="configure_gnome_session_type"
    configure_gnome_session_type "$de" "$real_user"
    completed_steps+=("$install_step")
    [[ "$login_stamp" == "$(stat -Lc %i-%y -- "$LOGIN_FILE" 2>/dev/null)" ]] || update_note "Changed the PAM lines in $LOGIN_FILE"
    [[ "$gnome_stamp" == "$(stat -Lc %i-%y -- "$GNOME_SESSION_TYPE_DEST" 2>/dev/null)" ]] || update_note "Changed $GNOME_SESSION_TYPE_DEST"
    install_step="disable_display_managers"
    disable_display_managers
    completed_steps+=("$install_step")
    if [[ "$tty1_plan" == picture ]]; then
      install_step="show_login_picture"
      if _login_mode_sudo_script "$SCRIPT_DIR/enable-autologin.sh" --preset-user "$real_user" --picture arch; then
        completed_steps+=("$install_step")
      else
        tty1_plan=""
        log "WARNING: The Arch Linux logo could not be set up on TTY1 (the reason stands above). TTY1 keeps asking for a user name and a password. To try again, run: $(script_cmd enable-autologin.sh) --preset-user $real_user"
      fi
    fi
    if [[ "$install_login" == --autologin ]]; then
      install_step="enable_autologin"
      enable_autologin "$real_user"
      completed_steps+=("$install_step")
    fi
    if [[ -n "$disk_password" ]]; then
      install_step="apply_disk_password"
      apply_disk_password "$disk_password" "$real_user" || exit 1
      completed_steps+=("$install_step")
    fi
    # Look without sudo first: an update with nothing to renew must not ask for a password again.
    local tty1_preview=""
    if [[ "${UPDATE_RUN:-0}" == 1 ]]; then
      # shellcheck disable=SC2016  # Expand the argument in the child shell.
      tty1_preview="$(env OVERRIDE_DIR="$AUTOLOGIN_DROPIN_DIR" bash -c '
        source "$1/enable-autologin.sh" && refresh_tty1_login --preview
      ' bash "$SCRIPT_DIR")"
    fi
    if [[ -n "$tty1_preview" ]]; then
      install_step="refresh_tty1_login"
      local tty1_renewal="" tty1_rc=0
      # shellcheck disable=SC2016  # Expand the argument in the child shell.
      tty1_renewal="$(_login_mode_sudo_script -c 'source "$1/enable-autologin.sh" && refresh_tty1_login' bash "$SCRIPT_DIR")" || tty1_rc=$?
      if [[ -n "$tty1_renewal" ]]; then
        printf '%s\n' "$tty1_renewal"
        [[ "$tty1_renewal" != *"Renewed the TTY1 start script "* ]] || update_note "Renewed ${MACHINE_OWNER_FILE%/*}/tty1-login"
        [[ "$tty1_renewal" != *"Added the TTY1 prompt drop-in "* ]] || update_note "Added $AUTOLOGIN_DROPIN_DIR/10-lightxdm-prompt.conf"
      fi
      if [[ $tty1_rc -eq 0 ]]; then
        completed_steps+=("$install_step")
      elif [[ "$tty1_preview" == *"TTY1 start script:"* && "$tty1_renewal" != *"Renewed the TTY1 start script "* ]]; then
        log "WARNING: Could not renew ${MACHINE_OWNER_FILE%/*}/tty1-login; TTY1 keeps using the older one. Run the update again to retry."
      else
        log "WARNING: Could not add $AUTOLOGIN_DROPIN_DIR/10-lightxdm-prompt.conf; TTY1 keeps using the default startup. Run the update again to retry."
      fi
    fi
    if [[ "${UPDATE_RUN:-0}" == 1 && -n "$(refresh_initcpio_hook --preview)" ]]; then
      install_step="refresh_initcpio_hook"
      # shellcheck disable=SC2016  # Expand the argument in the child shell.
      if _login_mode_sudo_script -c 'source "$1/lib/common.sh" && source "$1/lib/disk-initramfs.sh" && refresh_initcpio_hook' bash "$SCRIPT_DIR"; then
        update_note "Renewed the lightXDM initramfs hook"
        completed_steps+=("$install_step")
      else
        log "WARNING: Could not renew the lightXDM initramfs hook; the existing image stays unchanged. Run the update again to retry."
      fi
    fi
  fi
  install_step="save_install_choices"
  local saved_keyring="" saved_no_keyring="$no_keyring"
  if [[ "${UPDATE_RUN:-0}" == 1 ]]; then
    local SAVED_CHOICES_DE="" SAVED_CHOICES_NO_PACKAGES="" SAVED_CHOICES_PACKAGES="" SAVED_CHOICES_KEYRING="" SAVED_CHOICES_NO_KEYRING=""
    if read_install_choices; then
      saved_keyring="$SAVED_CHOICES_KEYRING"
      saved_no_keyring="$SAVED_CHOICES_NO_KEYRING"
      if [[ $shared_login -eq 0 ]]; then
        read -r -a RECORDED_PACKAGES <<<"$SAVED_CHOICES_PACKAGES"
      fi
    else
      saved_no_keyring=""
    fi
  elif [[ $no_keyring -eq 0 ]]; then
    saved_keyring="$(builtin_de_keyring_backend "$de" 2>/dev/null || printf '%s\n' "${keyring:-gnome}")"
  fi
  save_install_choices "$de" "$no_packages" "$saved_keyring" "$saved_no_keyring" "${RECORDED_PACKAGES[@]}" || exit $?
  local pending_file
  pending_file="$(install_pending_file)"
  ! state_path_is_safe "$pending_file" || rm -f -- "$pending_file" 2>/dev/null || true
  trap - EXIT
}

# Dispatch exclusive/standalone modes and validate option combinations, reading and writing
# install_main's and main's locals through dynamic scope. Returns 0 when handled (status in
# mode_rc), 1 to continue install, or 2 for errexit-sensitive hand-off (mode_cmd, --guided, --update).
run_install_mode() {
  if [[ $status_only -eq 1 ]]; then
    if ! only_options_seen --status --json; then
      refuse_options "--status cannot be combined with any other option."
    fi
    if [[ $json_output -eq 1 ]]; then
      mode_cmd=(show_install_status --json)
    else
      mode_cmd=(show_install_status)
    fi
    return 2
  fi

  if [[ $list_sessions -eq 1 ]]; then
    if ! only_options_seen --list-sessions --json; then
      refuse_options "--list-sessions cannot be combined with any other option (except --json)."
    fi
    if [[ $json_output -eq 1 ]]; then
      mode_cmd=(list_desktop_sessions --json)
    else
      mode_cmd=(list_desktop_sessions)
    fi
    return 2
  fi

  if [[ -n "$shell_snippet" ]]; then
    if [[ $argument_count -ne 2 ]]; then
      refuse_options "--shell-snippet cannot be combined with any other option."
    fi
    print_shell_snippet "$shell_snippet" || mode_rc=$?
    return 0
  fi

  if [[ $preflight_only -eq 1 ]]; then
    if ! only_options_seen --preflight --json; then
      refuse_options "--preflight cannot be combined with any other option (except --json)."
    fi
    if [[ $json_output -eq 1 ]]; then
      run_preflight --json || mode_rc=$?
    else
      run_preflight || mode_rc=$?
    fi
    return 0
  fi

  if [[ $doctor_only -eq 1 ]]; then
    if ! only_options_seen --doctor --json; then
      refuse_options "--doctor cannot be combined with any other option (except --json)."
    fi
    if [[ $json_output -eq 1 ]]; then
      run_doctor --json || mode_rc=$?
    else
      run_doctor || mode_rc=$?
    fi
    return 0
  fi

  if [[ $recover -eq 1 ]]; then
    if ! only_options_seen --recover --dry-run --de --setup-shell; then
      refuse_options "--recover takes only optional --dry-run, --de <id>, and --setup-shell <zsh|fish|auto>."
    fi
    if [[ "$setup_shell" == "remove" ]]; then
      refuse_options "--setup-shell remove must be run standalone (not combined with --recover)."
    elif [[ "$setup_shell" == none ]]; then
      refuse_options "--setup-shell none goes only with an install (--de <id> or --install-session <path>)."
    fi
    if [[ $de_specified -eq 1 && -z "$de" ]]; then
      refuse_options "--de requires a desktop id."
    fi
    if [[ $EUID -eq 0 && $dry_run -eq 0 ]]; then
      log "Do not run --recover as root or with sudo; run it as the user who logs in."
      exit 1
    fi
    check_home_dir_safe || exit 1
    run_recover "$de" "$dry_run" "$setup_shell" || mode_rc=$?
    return 0
  fi

  if [[ $resume_autostart -eq 1 ]]; then
    if ! only_options_seen --resume-autostart --dry-run; then
      refuse_options "--resume-autostart takes only optional --dry-run."
    fi
    if [[ $EUID -eq 0 && $dry_run -eq 0 ]]; then
      log "Do not run --resume-autostart as root or with sudo; run it as the user who logs in."
      exit 1
    fi
    check_home_dir_safe || exit 1
    run_resume_autostart "$dry_run" || mode_rc=$?
    return 0
  fi

  if [[ $start_locked -eq 1 ]]; then
    if ! only_options_seen --start-locked --dry-run; then
      refuse_options "--start-locked takes only optional --dry-run."
    fi
    if [[ $EUID -eq 0 && $dry_run -eq 0 ]]; then
      log "Do not run --start-locked as root or with sudo; run it as the user who logs in."
      exit 1
    fi
    check_home_dir_safe || exit 1
    run_start_locked "$dry_run" || mode_rc=$?
    return 0
  fi

  if [[ $fix_mode -eq 1 ]]; then
    if ! only_options_seen --fix --dry-run --non-interactive --de; then
      refuse_options "--fix takes only optional --dry-run, --non-interactive, and --de <id>."
    fi
    if [[ $de_specified -eq 1 && -z "$de" ]]; then
      refuse_options "--de requires a desktop id."
    fi
    if [[ $EUID -eq 0 && $dry_run -eq 0 ]]; then
      log "Do not run --fix as root or with sudo; run it as the user who logs in."
      exit 1
    fi
    check_home_dir_safe || exit 1
    run_fix "$de" "$dry_run" "$non_interactive" || mode_rc=$?
    return 0
  fi

  if [[ $undo_update -eq 1 ]]; then
    if ! only_options_seen --undo-update --dry-run; then
      refuse_options "--undo-update takes only optional --dry-run."
    fi
    # The preview too: root has no record of the user's logins.
    if [[ $EUID -eq 0 ]]; then
      log "Do not run --undo-update as root or with sudo; run it as the user who logs in."
      exit 1
    fi
    check_home_dir_safe || exit 1
    run_undo_update "$dry_run" || mode_rc=$?
    return 0
  fi

  if [[ $update -eq 1 ]]; then
    if ! only_options_seen --update --dry-run --non-interactive --dotfile-updates; then
      refuse_options "--update reuses the saved choices and takes only --dry-run, --non-interactive, and --dotfile-updates <diff|accept|dismiss|interactive>; to change a choice, run $(script_cmd install.sh) with its options."
    fi
    if [[ "$dotfile_updates" == "interactive" && $non_interactive -eq 1 ]]; then
      refuse_options "--dotfile-updates interactive cannot be combined with --non-interactive."
    fi
    # The review refuses root (run_dotfile_updates); refuse before the update runs, not after it changed the system.
    if [[ -n "$dotfile_updates" && $EUID -eq 0 && $dry_run -eq 0 && "$dotfile_updates" != diff ]]; then
      log "Do not run --dotfile-updates $dotfile_updates as root or with sudo; run it as the user who logs in."
      exit 1
    fi
    plan_install_owner 0 "$dry_run" || { mode_rc=1; return 0; }
    if [[ $dry_run -eq 0 && ( $EUID -eq 0 || $shared_login -eq 1 ) ]]; then
      check_root || exit $?
    fi
    check_home_dir_safe || exit 1
    local update_saved_de=""
    update_saved_de="$(saved_install_de)" || exit 1
    # shellcheck disable=SC2034  # scoped for read_install_pending in lib/choices.sh
    local INSTALL_PENDING_DE="" INSTALL_PENDING_UPDATE="" INSTALL_PENDING_STARTED=""
    if read_install_pending && [[ "$INSTALL_PENDING_UPDATE" == 0 && -n "$INSTALL_PENDING_DE" && "$INSTALL_PENDING_DE" != "$update_saved_de" ]]; then
      local install_cmd="" pending_cmd="" saved_cmd=""
      install_cmd="$(script_cmd install.sh)"
      pending_cmd="$(install_de_command "$install_cmd" "$INSTALL_PENDING_DE")"
      saved_cmd="$(saved_install_command "$install_cmd" "$update_saved_de")"
      log "An install for de=$INSTALL_PENDING_DE did not finish (saved install choices are still for de=$update_saved_de); refusing --update so it does not overwrite it. Finish it: $pending_cmd $PENDING_OPTIONS_NOTE, or keep de=$update_saved_de: $saved_cmd"
      exit 1
    fi
    check_install_choices_path "$(install_choices_file)" || exit 1
    update_dotfile_action="$dotfile_updates"
    dotfile_updates=""
    return 2
  fi
  if [[ -n "$check_keyring" ]]; then
    if [[ $argument_count -ne $((2 + json_output)) ]]; then
      refuse_options "--check-keyring cannot be combined with any other option."
    fi
    if [[ $EUID -eq 0 ]]; then
      log "Do not run --check-keyring as root or with sudo; run it in the desktop user's session."
      exit 1
    fi
    if [[ "$check_keyring" == "auto" ]]; then
      # Same resolution as --setup-gpg auto: saved install choices, PAM state, then the detected
      # desktop, falling back to gnome. The note goes to stderr so --json stdout stays valid JSON.
      check_keyring="$(resolve_setup_gpg auto "" "")" || exit 1
      log "--check-keyring auto: using $check_keyring"
    fi
    local check_status=0
    if [[ $json_output -eq 1 ]]; then
      check_keyring_unlocked "$check_keyring" --json || check_status=$?
    else
      check_keyring_unlocked "$check_keyring" || check_status=$?
    fi
    exit "$check_status"
  fi
  if [[ $verify_session -eq 1 ]]; then
    if [[ $sync_env -eq 1 && $json_output -eq 1 ]]; then
      refuse_options "--sync-env cannot be combined with --json."
    fi
    if [[ $dry_run -eq 1 && $sync_env -eq 0 ]]; then
      refuse_options "--verify-session cannot be combined with any other option."
    fi
    if [[ $argument_count -ne $((1 + json_output + sync_env + dry_run)) ]]; then
      refuse_options "--verify-session cannot be combined with any other option."
    fi
    if [[ $EUID -eq 0 ]]; then
      log "Do not run --verify-session as root or with sudo; run it in the desktop user's session."
      exit 1
    fi
    local verify_status=0
    if [[ $json_output -eq 1 ]]; then
      run_verify_session --json || verify_status=$?
    elif [[ $sync_env -eq 1 && $dry_run -eq 1 ]]; then
      run_verify_session --sync-env --dry-run || verify_status=$?
    elif [[ $sync_env -eq 1 ]]; then
      run_verify_session --sync-env || verify_status=$?
    else
      run_verify_session || verify_status=$?
    fi
    exit "$verify_status"
  fi
  if [[ $sync_env -eq 1 ]]; then
    refuse_options "--sync-env requires --verify-session."
  fi
  if [[ $session_log -eq 1 ]]; then
    if [[ $argument_count -ne 1 ]]; then
      refuse_options "--session-log cannot be combined with any other option."
    fi
    if [[ $EUID -eq 0 ]]; then
      log "Do not run --session-log as root or with sudo; run it as the user who logs in."
      exit 1
    fi
    local session_log_status=0
    run_session_log || session_log_status=$?
    exit "$session_log_status"
  fi

  if [[ $guided -eq 1 ]]; then
    if [[ $argument_count -ne $((1 + dry_run)) ]]; then
      refuse_options "--guided takes only optional --dry-run."
    fi
    return 2
  fi

  if [[ -n "$picture" && "$login_mode" != preset-user && "$install_login" != --password-login ]]; then
    refuse_options "--picture goes with --login-mode preset-user or --password-login."
  fi

  if [[ -n "$login_mode" ]]; then
    if ! only_options_seen --login-mode --dry-run --non-interactive --de --keyring --no-keyring --picture; then
      refuse_options "--login-mode takes only optional --dry-run, --non-interactive, (except with autologin) --de <id> / --keyring <gnome|kwallet> / --no-keyring, and (with preset-user) --picture <tux|arch>."
    fi
    if [[ "$login_mode" == "autologin" && ( $de_specified -eq 1 || -n "$keyring" || $no_keyring -eq 1 ) ]]; then
      refuse_options "--login-mode autologin does not take --de, --keyring, or --no-keyring."
    fi
    if [[ -n "$keyring" && $no_keyring -eq 1 ]]; then
      refuse_options "--keyring cannot be combined with --no-keyring."
    fi
    if [[ $de_specified -eq 1 && -z "$de" ]]; then
      refuse_options "--de requires a desktop id."
    fi
    check_home_dir_safe || exit 1
    run_login_mode "$login_mode" "$de" "$de_specified" "$keyring" "$dry_run" "$non_interactive" "$no_keyring" "$picture" || mode_rc=$?
    return 0
  fi

  if [[ -n "$dotfile_updates" ]]; then
    if ! only_options_seen --dotfile-updates --dry-run; then
      refuse_options "--dotfile-updates takes only optional --dry-run."
    fi
    check_home_dir_safe || exit 1
    run_dotfile_updates "$dotfile_updates" "$dry_run" || mode_rc=$?
    return 0
  fi

  if [[ -n "$from_session" ]]; then
    if [[ $init_template -eq 0 || ( $de_specified -eq 1 && -z "$de" ) ]]; then
      refuse_options "--from-session requires --init-template --de <custom-id>."
    fi
    if is_builtin_de_id "$de"; then
      refuse_options "--from-session is only for custom ids; $de has a built-in template."
    fi
  fi

  if [[ $wayland -eq 1 && $init_template -eq 0 && -z "$install_session" ]]; then
    refuse_options "--wayland requires --init-template --de <custom-id> or --install-session <path>."
  fi

  if [[ $uwsm -eq 1 ]]; then
    if [[ $init_template -eq 0 && -z "$install_session" ]]; then
      refuse_options "--uwsm requires --init-template --wayland --de <custom-id> or --install-session <path>."
    fi
    if [[ $init_template -eq 1 ]] && is_builtin_de_id "$de"; then
      refuse_options "--uwsm is only for custom ids; $de has a built-in template."
    fi
  fi

  if [[ "$install_login" == --autologin && $no_keyring -eq 0 ]]; then
    refuse_options "--autologin requires --no-keyring: autologin passes no password, so PAM cannot unlock the keyring."
  fi

  if [[ $take_pacnew -eq 1 && $pam_only -eq 0 ]]; then
    refuse_options "--take-pacnew requires --pam-only."
  fi

  if [[ $pam_only -eq 1 ]]; then
    if ! only_options_seen --pam-only --take-pacnew --de --dry-run --non-interactive --no-packages --no-keyring --keyring --no-polkit-rule; then
      refuse_options "--pam-only changes only $LOGIN_FILE and cannot be combined with --autologin, --password-login, --disk-password, --list-packages, --init-template, --setup-shell, --setup-gpg, --gpg-ssh, --gpg-replace-pinentry, --autostart-delay, --crash-window, --session-journal or --install-session."
    fi
    # Enabling a keyring updates matching choices. Even with --no-keyring, a custom
    # desktop can get its GNOME session type from saved choices or a home template.
    if [[ $no_keyring -eq 0 ]] || ! is_builtin_de_id "$de"; then
      check_home_dir_safe || exit 1
      plan_install_owner 0 "$dry_run" || { mode_rc=1; return 0; }
      # The saved desktop still works after its session template is gone.
      if [[ $de_specified -eq 0 ]]; then
        de="$(saved_install_de)" || exit 1
        de_specified=1
        pam_only_saved=1
      elif [[ -n "$de" && "$de" == "$(saved_install_de 2>/dev/null)" ]]; then
        pam_only_saved=1
      fi
    fi
    # A PAM-only run installs no packages (a custom id never does).
    no_packages=1
  fi

  if [[ $init_template -eq 1 ]]; then
    if ! only_options_seen --init-template --de --wayland --uwsm --from-session; then
      refuse_options "--init-template takes only --de <id> and optional --wayland, --uwsm and --from-session <path> for custom ids; it creates the template and exits without installing."
    fi
    if [[ $de_specified -eq 0 && -z "$from_session" ]]; then
      refuse_options "--init-template requires --de <id>"
    fi
    # The template belongs in the desktop user's home, not root's.
    if [[ $EUID -eq 0 ]]; then
      log "Do not run --init-template as root or with sudo; run it as the user who will log in."
      exit 1
    fi
    if [[ -n "$from_session" ]]; then
      local RESOLVED_SESSION_ENTRY=""
      resolve_session_name_arg "$from_session" --from-session "$((wayland || uwsm))" || exit 1
      from_session="$RESOLVED_SESSION_ENTRY"
      if [[ $wayland -eq 0 ]] && session_entry_is_wayland "$from_session"; then
        wayland=1
      fi
    fi
    if [[ $uwsm -eq 1 && $wayland -eq 0 ]]; then
      refuse_options "--uwsm with --init-template requires --wayland or a wayland-sessions entry: uwsm starts Wayland compositors, not X11 sessions."
    fi
    mode_cmd=(init_xinitrc_template "$de" "$wayland" "$from_session" "" 0 "$uwsm")
    return 2
  fi

  if [[ -n "$install_session" ]]; then
    if [[ $list_only -eq 1 ]]; then
      refuse_options "--list-packages cannot be combined with --install-session."
    fi
    if [[ "$setup_shell" == "remove" ]]; then
      refuse_options "--setup-shell remove must be run standalone (not combined with install)."
    fi
    if [[ -n "$keyring" && $no_keyring -eq 1 ]]; then
      refuse_options "--keyring cannot be combined with --no-keyring."
    fi
    local RESOLVED_SESSION_ENTRY=""
    resolve_session_name_arg "$install_session" --install-session "$((wayland || uwsm))" || exit 1
    install_session="$RESOLVED_SESSION_ENTRY"
    local INSTALL_SESSION_DE="" INSTALL_SESSION_WAYLAND=0 INSTALL_SESSION_DEST="" INSTALL_SESSION_TEMPLATE_EXISTS=0
    prepare_install_session "$install_session" "$de" "$de_specified" "$wayland" "$uwsm" "$keyring" || exit 1
    de="$INSTALL_SESSION_DE"
    if [[ "$de" == gnome ]]; then
      install_session=""
    fi
    de_specified=1
    no_packages=1
    install_session_wayland="$INSTALL_SESSION_WAYLAND"
    install_session_dest="$INSTALL_SESSION_DEST"
    install_session_template_exists="$INSTALL_SESSION_TEMPLATE_EXISTS"
  fi

  if [[ -n "$keyring" ]]; then
    if [[ $no_keyring -eq 1 ]]; then
      refuse_options "--keyring cannot be combined with --no-keyring."
    fi
    if [[ $de_specified -eq 0 ]]; then
      refuse_options "--keyring requires --de <custom-id>."
    fi
    if is_builtin_de_id "$de"; then
      refuse_options "--keyring is only for custom ids; $de already has a keyring backend."
    fi
  fi

  if [[ -n "$disk_password" && $de_specified -eq 0 && -z "$install_session" ]]; then
    if ! only_options_seen --disk-password --dry-run --non-interactive; then
      refuse_options "Standalone --disk-password takes only optional --dry-run and --non-interactive (or combine with --de <id> / --install-session)."
    fi
    if [[ $EUID -eq 0 && $dry_run -eq 0 ]]; then
      log "Do not run --disk-password as root or with sudo; run it as the user who logs in."
      exit 1
    fi
    run_disk_password "$disk_password" "$dry_run" "$non_interactive" || mode_rc=$?
    return 0
  fi

  if [[ "$disk_password" == on ]]; then
    if [[ "$install_login" == --autologin ]]; then
      refuse_options "--disk-password on cannot be combined with --autologin."
    fi
    if [[ "$install_login" == --password-login && -z "$picture" ]]; then
      refuse_options "--disk-password on with --password-login requires --picture <tux|arch>."
    fi
  fi

  if [[ $non_interactive -eq 1 && $de_specified -eq 0 ]]; then
    refuse_options "--non-interactive requires --de <id>"
  fi

  # A session chosen from the menu passes here a second time.
  if [[ $no_polkit_rule -eq 1 && ${#session_args[@]} -eq 0 ]]; then
    log "--no-polkit-rule is no longer needed: lightXDM does not install a Polkit rule."
  fi

  if [[ -n "$setup_shell" && $de_specified -eq 0 ]]; then
    if [[ "$setup_shell" == none ]]; then
      refuse_options "--setup-shell none goes only with an install (--de <id> or --install-session <path>)."
    fi
    if ! only_options_seen --setup-shell --dry-run; then
      refuse_options "Standalone --setup-shell takes only optional --dry-run (or combine zsh/fish/auto with --recover or --de <id>)."
    fi
    if [[ $EUID -eq 0 && $dry_run -eq 0 ]]; then
      log "Do not run --setup-shell standalone as root or with sudo; run it as the user who logs in."
      exit 1
    fi
    check_home_dir_safe || exit 1
    apply_shell_hook "$setup_shell" "$dry_run" || mode_rc=$?
    return 0
  fi

  if [[ "$setup_shell" == "remove" ]]; then
    refuse_options "--setup-shell remove must be run standalone (not combined with install)."
  fi

  if [[ -n "$setup_gpg" && $de_specified -eq 0 ]]; then
    if ! only_options_seen --setup-gpg --gpg-ssh --gpg-replace-pinentry --dry-run; then
      refuse_options "Standalone --setup-gpg takes only optional --gpg-ssh, --gpg-replace-pinentry and --dry-run (or combine with --de <id> / --install-session)."
    fi
    if [[ $EUID -eq 0 && $dry_run -eq 0 ]]; then
      log "Do not run --setup-gpg standalone as root or with sudo; run it as the user who logs in."
      exit 1
    fi
    check_home_dir_safe || exit 1
    validate_setup_gpg gpg_edit "$setup_gpg" "$dry_run" "$gpg_ssh" "" "" "$gpg_replace_pinentry" || { mode_rc=1; return 0; }
    apply_gpg_setup gpg_edit "$dry_run" || mode_rc=1
    return 0
  fi

  if [[ -n "$autostart_delay$crash_window$session_journal" && $de_specified -eq 0 ]]; then
    if ! only_options_seen --autostart-delay --crash-window --session-journal --dry-run; then
      refuse_options "Standalone --autostart-delay, --crash-window and --session-journal take only each other and optional --dry-run (or combine with --de <id> / --install-session)."
    fi
    if [[ $EUID -eq 0 && $dry_run -eq 0 ]]; then
      log "Do not run --autostart-delay, --crash-window or --session-journal standalone as root or with sudo; run it as the user who logs in."
      exit 1
    fi
    check_home_dir_safe || exit 1
    check_home_settings "$dry_run" || { mode_rc=1; return 0; }
    apply_home_settings "$dry_run" || mode_rc=1
    return 0
  fi

  if [[ -n "$setup_gpg" ]]; then
    if [[ "$setup_gpg" == "remove" ]]; then
      refuse_options "--setup-gpg remove must be run standalone (not combined with install)."
    fi
    if [[ $no_keyring -eq 1 && "$setup_gpg" == "auto" ]]; then
      refuse_options "--setup-gpg auto cannot be combined with --no-keyring; remove --no-keyring or pass --setup-gpg gnome/kwallet explicitly."
    fi
  fi

  if [[ $dry_run -eq 1 && $list_only -eq 1 ]]; then
    refuse_options "Use either --dry-run or --list-packages."
  fi

  if [[ $list_only -eq 1 ]]; then
    if [[ -n "$autostart_delay" ]]; then
      refuse_options "--list-packages cannot be combined with --autostart-delay."
    fi
    if [[ -n "$crash_window" ]]; then
      refuse_options "--list-packages cannot be combined with --crash-window."
    fi
    if [[ -n "$session_journal" ]]; then
      refuse_options "--list-packages cannot be combined with --session-journal."
    fi
    if [[ -n "$disk_password" ]]; then
      refuse_options "--list-packages cannot be combined with --disk-password."
    fi
    if [[ -n "$setup_shell" || -n "$setup_gpg" || $gpg_ssh -eq 1 || $gpg_replace_pinentry -eq 1 || -n "$install_login" ]]; then
      refuse_options "--list-packages cannot be combined with --setup-shell, --setup-gpg, --autologin or --password-login."
    fi
    if ! only_options_seen --list-packages --de --no-keyring --no-packages --no-polkit-rule --non-interactive; then
      refuse_options "--list-packages takes only --de <id>, --no-keyring, --no-packages, --no-polkit-rule and --non-interactive."
    fi
    if [[ $de_specified -eq 0 ]]; then
      refuse_options "--list-packages requires --de <id> (valid ids: $(builtin_de_ids))"
    fi
    if is_builtin_de_id "$de"; then
      if [[ $no_keyring -eq 1 ]]; then
        list_packages "$de" --no-keyring || exit $?
      else
        list_packages "$de" || exit $?
      fi
      exit 0
    else
      log "Unsupported desktop environment: $de; --list-packages requires a built-in desktop id (valid ids: $(builtin_de_ids))"
      exit 1
    fi
  fi

  return 1
}

install_main() {
  local DESKTOP_USER="$DESKTOP_USER" set_owner=""
  local installing_template=""
  local display_manager_disabled=0
  local autologin_active=0
  local de=""
  local de_specified=0
  local list_only=0
  local dry_run=0
  local non_interactive=0
  local no_packages=0
  local no_keyring=0
  local keyring=""
  local check_keyring=""
  local verify_session=0
  local sync_env=0
  local session_log=0
  local argument_count=$#
  # lightxdm-update puts --update first, and has a --help of its own.
  local help_cmd=(install.sh)
  [[ "${1:-}" != --update ]] || help_cmd+=(--update)
  local -a seen_opts=()
  local no_polkit_rule=0
  local install_login=""
  local update=0
  local undo_update=0
  local status_only=0
  local json_output=0
  local list_sessions=0
  local shell_snippet=""
  local setup_shell="" preview_setup_shell=""
  local setup_gpg=""
  local gpg_ssh=0
  local gpg_replace_pinentry=0
  local autostart_delay=""
  local crash_window=""
  local session_journal=""
  local disk_password=""
  local start_locked=0
  # shellcheck disable=SC2034  # Filled and read by name in validate_setup_gpg and apply_gpg_setup.
  local -A gpg_edit
  local preflight_only=0
  local guided=0
  local doctor_only=0
  local recover=0
  local resume_autostart=0
  local fix_mode=0
  local init_template=0
  local wayland=0
  local uwsm=0
  local from_session=""
  local install_session=""
  local install_session_wayland=0
  local install_session_dest=""
  local install_session_template_exists=0
  local INSTALL_SESSION_GNOME_TEMPLATE=""
  local pam_only=0
  local take_pacnew=0
  local pam_only_saved=0
  local login_mode="" picture=""
  local dotfile_updates=""
  local usage
  usage="Usage: $(packaged_cmd install.sh || printf 'bash %s' "$0") [-h|--help] [--guided [--dry-run]] [--status [--json]] [--list-sessions [--json]] [--shell-snippet <zsh|fish>] [--setup-shell <zsh|fish|auto|none|remove> [--dry-run]] [--setup-gpg <gnome|kwallet|auto|remove> [--gpg-ssh] [--gpg-replace-pinentry] [--dry-run]] [[--autostart-delay <seconds|off>] [--crash-window <seconds|default>] [--session-journal <on|off>] [--dry-run]] [--disk-password <on|off> [--dry-run] [--non-interactive]] [--start-locked [--dry-run]] [--preflight [--json]] [--doctor [--json]] [--recover [--dry-run] [--de <id>] [--setup-shell <zsh|fish|auto>]] [--resume-autostart [--dry-run]] [--fix [--dry-run] [--non-interactive] [--de <id>]] [--login-mode <password|preset-user|autologin> [--dry-run] [--non-interactive] [--de <id>] [--keyring <gnome|kwallet>] [--no-keyring] [--picture <tux|arch>]] [--dotfile-updates <diff|accept|dismiss|interactive> [--dry-run]] [--install-session <path> [--de <custom-id>] [--wayland] [--uwsm]] [--de <id>] [--list-packages] [--dry-run] [--non-interactive] [--init-template [--wayland] [--uwsm] [--from-session <path>]] [--no-packages] [--keyring <gnome|kwallet>] [--check-keyring <gnome|kwallet|auto> [--json]] [--verify-session [--json] | --verify-session --sync-env [--dry-run]] [--session-log] [--no-keyring] [--autologin|--password-login [--picture <tux|arch>]] [--update [--dry-run] [--non-interactive] [--dotfile-updates <diff|accept|dismiss|interactive>]] [--undo-update [--dry-run]] [--pam-only [--take-pacnew]] [--set-owner <user> [--dry-run]]"
  local login_shell="" shell_profile="" shell_hint=""
  local SHELL_HOOK_STATUS_PATH="" SHELL_HOOK_STATUS_STATE="" SHELL_HOOK_STATUS_TEXT=""
  local mode_rc=0 mode_dispatch=0 saved_args=() update_dotfile_action=""
  local -a mode_cmd=()

  parse_install_args "$@"

  if [[ -n "$set_owner" ]]; then
    if [[ $argument_count -ne $((2 + dry_run)) ]]; then
      refuse_options "--set-owner takes only the account name and optional --dry-run."
    fi
    set_machine_owner "$set_owner" "$dry_run"
    return
  fi

  if [[ $json_output -eq 1 && $status_only -eq 0 && $preflight_only -eq 0 && $doctor_only -eq 0 && $list_sessions -eq 0 && -z "$check_keyring" && $verify_session -eq 0 ]]; then
    refuse_options "--json requires --status, --preflight, --doctor, --list-sessions, --check-keyring, or --verify-session."
  fi

  if [[ $gpg_ssh -eq 1 && ( -z "$setup_gpg" || "$setup_gpg" == "remove" ) ]]; then
    refuse_options "--gpg-ssh requires --setup-gpg <gnome|kwallet|auto>."
  fi

  if [[ $gpg_replace_pinentry -eq 1 && ( -z "$setup_gpg" || "$setup_gpg" == "remove" ) ]]; then
    refuse_options "--gpg-replace-pinentry requires --setup-gpg <gnome|kwallet|auto>."
  fi

  # Paths are written, compared and recorded as "$HOME/x".
  while [[ "${HOME:-}" == ?*/ ]]; do
    HOME="${HOME%/}"
  done
  # PAM and login modes check the home below when they need user state.
  # Other modes follow a trusted link here so diagnostics also see the real home.
  if [[ $pam_only -eq 0 && -z "$login_mode" ]]; then
    follow_home_link || true
  fi

  run_install_mode || mode_dispatch=$?
  case "$mode_dispatch" in
    0)
      return "$mode_rc"
      ;;
    1)
      ;;
    2)
      if [[ ${#mode_cmd[@]} -gt 0 ]]; then
        "${mode_cmd[@]}"
        return
      fi
      if [[ $guided -eq 1 ]]; then
        run_guided_wizard "$dry_run"
        return
      fi
      local update_changes=""
      if [[ $update -eq 1 ]]; then
        ask_update_owner || return 1
        if [[ $shared_login -eq 1 && $dry_run -eq 0 && $sudo_ready -eq 0 ]] && {
          pam_path_needs_sudo "$LOGIN_FILE" 0 ||
            pam_path_needs_sudo "${LOGIN_FILE}.lightxdm.bak" 2 ||
            pam_path_needs_sudo "$PAM_KEYRING_STATE" 1 ||
            pam_path_needs_sudo "$PAM_LOGIN_BASE_STATE" 1
        }; then
          authenticate_sudo "$non_interactive" "$DESKTOP_USER"
          sudo_ready=1
        fi
        if [[ $shared_login -eq 1 ]]; then
          start_update_run "$dry_run" || return $?
        else
          UPDATE_RUN=1
        fi
        local saved_output
        saved_output="$(saved_install_args "$dry_run")" || exit 1
        mapfile -t saved_args <<<"$saved_output"
        if [[ $dry_run -eq 1 ]]; then
          saved_args+=(--dry-run)
        fi
        if [[ $non_interactive -eq 1 ]]; then
          saved_args+=(--non-interactive)
        fi
        log "Updating with the saved choices: ${saved_args[*]}"
      fi
      local update_status=0 update_had_errexit=0
      if [[ -z "$update_dotfile_action" ]]; then
        install_main "${saved_args[@]}"
        update_status=$?
        [[ $update_status -ne 0 || $dry_run -eq 1 ]] || check_after_update
        return "$update_status"
      fi
      if [[ $- == *e* ]]; then
        update_had_errexit=1
      fi
      set +e
      (
        [[ $update_had_errexit -eq 0 ]] || set -e
        install_main "${saved_args[@]}"
      )
      update_status=$?
      [[ $update_had_errexit -eq 0 ]] || set -e
      if [[ $update_status -ne 0 ]]; then
        return "$update_status"
      fi
      if [[ $dry_run -eq 1 ]]; then
        printf 'Dotfile updates (--dotfile-updates %s; dry run): files marked "current template to" above would join this review once written.\n' "$update_dotfile_action"
      fi
      local dotfile_updates_status=0
      run_dotfile_updates "$update_dotfile_action" "$dry_run" || dotfile_updates_status=$?
      [[ $dry_run -eq 1 ]] || check_after_update
      return "$dotfile_updates_status"
      ;;
    *)
      log "ERROR: Unexpected install-mode dispatch result: $mode_dispatch"
      if [[ "$mode_dispatch" =~ ^[1-9][0-9]*$ ]] && (( mode_dispatch < 256 )); then
        return "$mode_dispatch"
      fi
      return 1
      ;;
  esac

  local custom_template="" session_keyring=""
  if [[ $de_specified -eq 1 && -z "$install_session" && $pam_only_saved -eq 0 ]] && ! is_builtin_de_id "$de"; then
    if is_valid_de_id "$de"; then
      custom_template="$(xinitrc_template "$de")" || exit 1
    fi
    if [[ ! -f "$custom_template" ]]; then
      log "Unsupported desktop environment: $de (valid ids: $(builtin_de_ids))"
      if is_valid_de_id "$de"; then
        log "For a custom session, create its template first: $(init_template_command "$(script_cmd install.sh)" "$de" "$custom_template")"
      fi
      exit 1
    fi
    # lightXDM has no package list for it.
    no_packages=1
  fi
  # A custom session that starts Plasma gets KWallet without --keyring too. An update names the saved keyring.
  if [[ -n "$de" && $pam_only -eq 0 && $no_keyring -eq 0 && -z "$keyring" && "${UPDATE_RUN:-0}" != 1 ]] && ! is_builtin_de_id "$de"; then
    local session_file="${custom_template:-$install_session}"
    [[ $install_session_template_exists -eq 0 ]] || session_file="$install_session_dest"
    session_keyring="$(session_file_keyring "$session_file")" || session_keyring=""
    keyring="$session_keyring"
  fi

  # The packaged file has none of lightXDM's lines, so a takeover would switch keyring unlock that is off back on.
  if [[ $take_pacnew -eq 1 && $pam_only_saved -eq 1 && $no_keyring -eq 0 && -z "$keyring" && $shared_login -eq 1 &&
    -n "$(keyring_off_opt)" ]]; then
    local SAVED_CHOICES_DE="" SAVED_CHOICES_NO_PACKAGES="" SAVED_CHOICES_PACKAGES="" SAVED_CHOICES_KEYRING="" SAVED_CHOICES_NO_KEYRING=""
    read_install_choices || true
    no_keyring=1
    local keyring_on_opts="--pam-only"
    is_builtin_de_id "$de" || keyring_on_opts+=" --keyring ${SAVED_CHOICES_KEYRING:-<gnome|kwallet>}"
    log "Keyring unlock stays off (--no-keyring). To switch it on, run: $(script_cmd install.sh) $keyring_on_opts"
  fi

  # The install writes dotfiles under $HOME: refuse an unsafe one before the preview and before sudo.
  if [[ $pam_only -eq 0 ]]; then
    check_home_dir_safe || exit 1
    check_install_choices_path "$(install_choices_file)" || exit 1
  elif [[ $no_keyring -eq 0 ]]; then
    check_install_choices_path "$(install_choices_file)" "$de" || exit 1
  fi
  if [[ -n "$setup_gpg" ]]; then
    validate_setup_gpg gpg_edit "$setup_gpg" "$dry_run" "$gpg_ssh" "$de" "$keyring" "$gpg_replace_pinentry" || return 1
  fi
  check_home_settings "$dry_run" || return 1
  # Root would take the owner's lock, or create a lock file that the owner cannot open.
  [[ $EUID -ne 0 || $dry_run -eq 1 ]] || check_root
  plan_install_owner "$((pam_only == 0))" "$dry_run" || return 1
  local real_user="$DESKTOP_USER"
  if [[ $shared_login -eq 0 && $claim_pending -eq 0 && ( $pam_only -eq 1 || -n "$install_login" || -n "$disk_password" ) ]]; then
    log "$OWNER_NOTE The requested login change requires the machine login owner."
    return 1
  fi
  if [[ "$install_login" == --autologin ]]; then
    local autologin_owner_uid="$MACHINE_OWNER_UID"
    if [[ $claim_owner -eq 1 || $claim_pending -eq 1 ]]; then
      autologin_owner_uid="$install_uid"
    fi
    if ! check_autologin_account "$real_user" "$autologin_owner_uid"; then
      [[ $dry_run -eq 1 ]] || return 1
      printf 'TTY1 autologin: cannot enable for %s (installation would stop)\n' "$real_user"
      return 0
    fi
  fi
  # As --setup-shell would: zsh and fish read no ~/.bash_profile. An update renews a block and adds none.
  if [[ "$setup_shell" == none ]]; then
    setup_shell=""
  elif [[ -z "$setup_shell" && "${UPDATE_RUN:-0}" != 1 ]]; then
    setup_shell="$(missing_hook_option)"
    setup_shell="${setup_shell##* }"
  fi
  local found_de="" tty1_plan="" tty1_reason=""
  plan_tty1_login
  # This command sets up the preset-user mode itself.
  local dp_preset_arg=()
  [[ ( "$install_login" != --password-login || -z "$picture" ) && "$tty1_plan" != picture ]] || dp_preset_arg=(--will-be-preset)
  if [[ $dry_run -eq 1 ]]; then
    [[ $de_specified -eq 1 ]] || resolve_install_desktop
    if [[ $pam_only -eq 1 ]]; then
      local pam_only_keyring="$keyring"
      if [[ $no_keyring -eq 0 && -z "$pam_only_keyring" ]]; then
        pam_only_keyring="$(_resolve_password_keyring_backend "$de" "" 1)"
      fi
      preview_pam_only "$de" "$no_keyring" "$pam_only_keyring" "$real_user" "$take_pacnew"
      return $?
    elif [[ -n "$install_session" ]]; then
      local mode_label="x11" template_action="create" preview_rc=0 preview_tmpl_dir=""
      local SESSION_PREVIEW_TEMPLATE="" SESSION_PREVIEW_DEST=""
      [[ $install_session_wayland -eq 1 ]] && mode_label="wayland"
      [[ $install_session_template_exists -eq 1 ]] && template_action="reuse"
      printf 'Session entry: %s (de=%s, mode=%s, template=%s %s)\n' \
        "$install_session" "$de" "$mode_label" "$template_action" "$install_session_dest"
      if [[ $install_session_template_exists -eq 0 ]]; then
        local preview_tmpl_name=".xinitrc-$de"
        [[ $install_session_wayland -eq 1 ]] && preview_tmpl_name=".wayland-session-$de"
        preview_tmpl_dir="$(mktemp -d)" || return 1
        SESSION_PREVIEW_TEMPLATE="$preview_tmpl_dir/$preview_tmpl_name"
        SESSION_PREVIEW_DEST="$install_session_dest (would create from $install_session)"
        if ! init_xinitrc_template "$de" "$install_session_wayland" "$install_session" "$SESSION_PREVIEW_TEMPLATE" 1 "$uwsm"; then
          SESSION_PREVIEW_TEMPLATE=""
          SESSION_PREVIEW_DEST=""
          rm -rf -- "$preview_tmpl_dir"
          return 1
        fi
      fi
      preview_install "$de" "$no_packages" "$no_keyring" "$install_login" "$keyring" "$real_user" || preview_rc=$?
      if [[ -n "$preview_tmpl_dir" ]]; then
        SESSION_PREVIEW_TEMPLATE=""
        SESSION_PREVIEW_DEST=""
        rm -rf -- "$preview_tmpl_dir"
      fi
      [[ $preview_rc -eq 0 ]] || return "$preview_rc"
    else
      preview_install "$de" "$no_packages" "$no_keyring" "$install_login" "$keyring" "$real_user" || return $?
    fi
    note_unasked_changes
    local preview_template="$install_session_dest"
    if [[ -n "$setup_shell" ]]; then
      apply_shell_hook "$setup_shell" 1 || return $?
      preview_setup_shell="$(resolve_setup_shell "$setup_shell")" || return 1
    fi
    if [[ -n "$setup_gpg" ]]; then
      apply_gpg_setup gpg_edit 1 || return $?
    fi
    apply_home_settings 1 || return $?
    # The preview of an update has named the block that it renews.
    if [[ "${UPDATE_RUN:-0}" != 1 ]]; then
      [[ -n "$preview_template" ]] || preview_template="$(xinitrc_template "$de")" || return 1
      note_login_shell_start "$preview_template" "$preview_setup_shell"
      # The summary of the live run shows this one.
      [[ "$login_shell" == *bash || "$SHELL_HOOK_STATUS_STATE" != ambiguous ]] || log "Note: $SHELL_HOOK_STATUS_TEXT"
    fi
    if [[ -n "$disk_password" ]]; then
      preview_disk_password "$disk_password" "$real_user" "${dp_preset_arg[@]}" || return $?
    fi
    return 0
  fi

  if [[ "$disk_password" == on ]]; then
    local dp_problem=""
    if ! dp_problem="$(disk_password_problem "$real_user" "${dp_preset_arg[@]}")"; then
      log "$dp_problem"
      return 1
    fi
  fi

  if [[ -n "$setup_shell" ]]; then
    validate_setup_shell "$setup_shell" || exit 1
  fi
  local tty1_getty_checked=0
  # Before sudo: --pam-only disables no display manager.
  if [[ ( $shared_login -eq 1 || $claim_pending -eq 1 ) && $pam_only -eq 0 ]]; then
    check_display_manager_unit_file || exit 1
    check_dm_record_handover || exit 1
  fi
  # Check TTY1 getty readiness before claiming ownership (sudo and creating the owner directory).
  if [[ $claim_pending -eq 1 && $pam_only -eq 0 ]]; then
    check_tty1_getty "${UPDATE_RUN:-0}" || exit 1
    tty1_getty_checked=1
  fi
  # After everything that can stop the install without a password, and before the password: nobody answers for nothing.
  if [[ $de_specified -eq 0 ]]; then
    [[ $shared_login -eq 0 && $claim_pending -eq 0 ]] || check_root
    resolve_install_desktop
    if [[ "$de" == --install-session* ]]; then
      mapfile -t session_args <<<"$de"
      install_main "$@" "${session_args[@]}"
      return
    fi
  fi
  ask_tty1_login
  local first_claim=$claim_pending
  claim_install_owner || return 1
  # Another account, or another run of this one, may have set the computer up meanwhile.
  [[ $shared_login -eq 1 && ( $first_claim -eq 0 || $claim_owner -eq 1 ) ]] || tty1_plan=""
  if [[ $shared_login -eq 0 && ( $pam_only -eq 1 || -n "$install_login" || -n "$disk_password" ) ]]; then
    log "$OWNER_NOTE The requested login change requires the machine login owner."
    return 1
  fi

  log "$OWNER_NOTE"
  [[ $shared_login -eq 1 ]] || warn_old_gnome_auth_line
  if [[ $sudo_ready -ne 1 && ( $shared_login -eq 1 || $EUID -eq 0 ) ]]; then
    check_root
    authenticate_sudo "$non_interactive" "$real_user"
  fi

  # Another run may have installed or removed a desktop before this one held the lock.
  if [[ -n "$found_de" && "$(detect_de)" != "$found_de" ]]; then
    log "The installed desktops changed after $found_de was detected; run this command again. Exiting."
    exit 1
  fi

  installing_template="$install_session_dest"
  if [[ $pam_only -eq 0 && -z "$installing_template" ]]; then
    installing_template="$(xinitrc_template "$de")" || exit 1
  fi
  if [[ $shared_login -eq 1 ]]; then
    if [[ $pam_only -eq 0 ]]; then
      if [[ $tty1_getty_checked -eq 0 ]]; then
        check_tty1_getty "${UPDATE_RUN:-0}" || exit 1
      fi
    elif [[ $no_keyring -eq 0 ]]; then
      keyring="$(_resolve_password_keyring_backend "$de" "$keyring" 0)" || exit 1
    fi
    if [[ $pam_only -eq 0 || $take_pacnew -eq 0 ]]; then
      check_install_login_paths "$de" "$no_keyring" "$install_login" "$real_user" "$keyring" || exit 1
    fi
  fi

  if [[ $pam_only -eq 1 ]]; then
    local UPDATE_LOGIN_SUM="" had_disk_password=0
    if [[ $take_pacnew -eq 1 ]]; then
      local takeover_out="" takeover_rc=0 pacnew_tmp="" pacnew_sum=""
      local rollback_copy="${LOGIN_FILE}.lightxdm-pre-pacnew" rollback_dir_target=""
      takeover_out="$(login_pacnew_takeover_check 0 "$de" "$keyring" "$no_keyring")" || takeover_rc=$?
      if [[ $takeover_rc -eq 1 ]]; then
        log "Refusing --take-pacnew: $LOGIN_FILE has edits outside lightXDM's lines; merge ${LOGIN_FILE}.pacnew by hand (for example with pacdiff), then run: $(script_cmd install.sh) $(pam_restore_hint "$de" "$keyring")"
        [[ -z "$takeover_out" ]] || printf '%s\n' "$takeover_out" >&2
        return 1
      elif [[ $takeover_rc -ne 0 ]]; then
        log "Refusing --take-pacnew: ${takeover_out:-cannot tell}; merge ${LOGIN_FILE}.pacnew by hand (for example with pacdiff), then run: $(script_cmd install.sh) $(pam_restore_hint "$de" "$keyring")"
        return 1
      fi
      if disk_password_is_on 0; then
        had_disk_password=1
      fi
      local checked_login_sum="$takeover_out"
      backup_login_pam_file --check || return 1
      check_login_pam_edit_dirs || return 1
      check_install_pam_state_target "$PAM_LOGIN_BASE_STATE" || return 1
      check_install_login_paths "$de" "$no_keyring" "$install_login" "$real_user" "$keyring" || exit 1
      check_pacnew_rollback_copy 1 || return 1
      TAKE_PACNEW_ARGS="$(pam_restore_hint "$de" "$keyring")"
      TAKE_PACNEW_TMP="$(mktemp -d)" || return 1
      trap take_pacnew_exit EXIT
      trap 'exit 1' HUP INT TERM
      pacnew_tmp="$TAKE_PACNEW_TMP/pacnew"
      if ! read_pam_backup_file "${LOGIN_FILE}.pacnew" 0 >"$pacnew_tmp"; then
        return 1
      fi
      pacnew_sum="$(sha256sum <"$pacnew_tmp")" || return 1
      if [[ $no_keyring -eq 1 ]] && needs_gnome_session_type "$de" &&
        ! LC_ALL=C grep -Eiq '^[[:space:]]*(-?session|@include)[[:space:]]' "$pacnew_tmp"; then
        log "ERROR: No session line in ${LOGIN_FILE}.pacnew; lightXDM will not change $LOGIN_FILE."
        return 1
      fi
      pacnew_sum="${pacnew_sum%% *}"
      # Publish only the bytes the packaged checksum vouches for: hash, check and publish this private copy.
      local PACKAGED_LOGIN_SHA256="" PACKAGED_LOGIN_MTREE="" PACKAGED_LOGIN_REASON=""
      if ! packaged_login_pam_sha256 || [[ "$pacnew_sum" != "$PACKAGED_LOGIN_SHA256" ]]; then
        log "Refusing --take-pacnew: ${LOGIN_FILE}.pacnew changed after the check and no longer matches the packaged checksum${PACKAGED_LOGIN_MTREE:+ in $PACKAGED_LOGIN_MTREE}."
        return 1
      fi
      # Save the PAM records this run may rewrite, so take_pacnew_restore can put them back.
      local record_i record
      for record_i in "${!TAKE_PACNEW_RECORDS[@]}"; do
        record="${TAKE_PACNEW_RECORDS[$record_i]}"
        if [[ -e "$record" || -L "$record" ]] || { pam_path_needs_sudo "$record" 1 && sudo test -e "$record"; }; then
          if ! read_pam_state_file "$record" 0 >"$TAKE_PACNEW_TMP/state.$record_i"; then
            log "ERROR: Could not save $record before changing $LOGIN_FILE."
            return 1
          fi
        fi
      done
      rollback_dir_target="$rollback_copy"
      [[ "$rollback_dir_target" == */* ]] || rollback_dir_target="./$rollback_dir_target"
      local rollback_sum="" rollback_error=""
      local rollback_create_error="ERROR: Could not create rollback copy at $rollback_copy before changing $LOGIN_FILE."
      if ! TAKE_PACNEW_STAGED="$(sudo mktemp -- "${rollback_dir_target%/*}/.lightxdm-pre-pacnew.XXXXXX")"; then
        log "$rollback_create_error"
        return 1
      fi
      if ! sudo cp -p -- "$LOGIN_FILE" "$TAKE_PACNEW_STAGED"; then
        rollback_error="$rollback_create_error"
      elif ! rollback_sum="$(set -o pipefail; read_pam_backup_file "$TAKE_PACNEW_STAGED" 0 | sha256sum)" ||
        [[ -z "$checked_login_sum" || "${rollback_sum%% *}" != "$checked_login_sum" ]]; then
        rollback_error="Refusing --take-pacnew: $LOGIN_FILE changed during validation or the rollback copy could not be verified."
      # Keep an earlier rollback copy aside: take_pacnew_restore puts it back, take_pacnew_cleanup drops it. The -prev
      # name keeps the test sudo stub's ".lightxdm-pre-pacnew." mktemp hooks from firing.
      elif { [[ -e "$rollback_copy" ]] || { pam_path_needs_sudo "$rollback_copy" 2 && sudo test -e "$rollback_copy"; }; } &&
        { ! TAKE_PACNEW_PREV="$(sudo mktemp -- "${rollback_dir_target%/*}/.lightxdm-pre-pacnew-prev.XXXXXX")" ||
          ! sudo cp -p -- "$rollback_copy" "$TAKE_PACNEW_PREV"; }; then
        rollback_error="$rollback_create_error"
      # Stage 1 starts before the rename, for the same reason as stage 2 below.
      elif ! { TAKE_PACNEW_STAGE=1 && sudo mv -Tf -- "$TAKE_PACNEW_STAGED" "$rollback_copy"; }; then
        TAKE_PACNEW_STAGE=0
        rollback_error="$rollback_create_error"
      fi
      if [[ -n "$rollback_error" ]]; then
        log "$rollback_error"
        return 1
      fi
      # Stage 2 starts before the replacement: a signal during the call runs its trap as soon as the call returns.
      TAKE_PACNEW_STAGE=2 TAKE_PACNEW_STAGED=""
      if ! publish_login_pam_file edit "$pacnew_tmp" sudo; then
        TAKE_PACNEW_STAGE=1
        pam_write_failed
        return 1
      fi
      local post_write_ok=1 post_write_problem="" post_write_reason=""
      if ! post_write_problem="$(set -o pipefail; read_pam_file "$LOGIN_FILE" 0 | pam_auth_stack_problem)"; then
        post_write_ok=0
        post_write_reason="could not re-read $LOGIN_FILE"
      elif [[ -n "$post_write_problem" ]]; then
        post_write_ok=0
        post_write_reason="$LOGIN_FILE is $post_write_problem"
      fi
      if [[ $post_write_ok -eq 0 ]]; then
        # As in take_pacnew_exit, which a signal or a message to a closed terminal would start here: a second rollback
        # would publish the earlier copy.
        trap '' HUP INT TERM
        set +e
        if take_pacnew_restore; then
          log "ERROR: Post-write check failed ($post_write_reason); restored $LOGIN_FILE from $rollback_copy and kept ${LOGIN_FILE}.pacnew."
        else
          log "ERROR: Post-write check failed ($post_write_reason) and restoring $LOGIN_FILE from $rollback_copy failed; ${LOGIN_FILE}.pacnew was kept."
          take_pacnew_keep_prev
        fi
        TAKE_PACNEW_STAGE=0
        return 1
      fi
      UPDATE_LOGIN_SUM="$pacnew_sum"
    fi
    if [[ $no_keyring -eq 1 ]]; then
      skip_keyring_pam 0
    else
      configure_pam "$de" 0 "$keyring"
      update_install_choices_keyring "$keyring" 0 "$de" || return 1
    fi
    configure_gnome_session_type "$de" "$real_user"
    if [[ $take_pacnew -eq 1 ]]; then
      if [[ $had_disk_password -eq 1 ]]; then
        edit_disk_password_pam_lines add sudo || return 1
      fi
      record_login_base || return 1
      TAKE_PACNEW_STAGE=3
      sudo rm -f -- "${LOGIN_FILE}.pacnew" || return 1
      log "Replaced $LOGIN_FILE with ${LOGIN_FILE}.pacnew and removed ${LOGIN_FILE}.pacnew (previous file kept at $rollback_copy)."
      trap - EXIT HUP INT TERM
      take_pacnew_cleanup
    fi
    log "Done (--pam-only): only $LOGIN_FILE and GNOME's session-type file were set up; packages, dotfiles and display managers are unchanged, and the saved choices change only to record the keyring now in use."
    return 0
  fi

  if [[ -n "$install_session" ]]; then
    if [[ $install_session_template_exists -eq 0 ]]; then
      # quiet: its "then run: --no-packages --de" hint names the install this run is already doing.
      init_xinitrc_template "$de" "$install_session_wayland" "$install_session" "" 1 "$uwsm" || exit 1
      log "Created session template $install_session_dest from $install_session."
    else
      log "Using existing session template $install_session_dest (preserving customizations)."
    fi
  fi

  local template="$installing_template" is_wayland=0 session_dotfile=".xinitrc" manual_start="startx"
  check_template_syntax "$template" || exit 1
  if [[ "${template##*/}" == .wayland-session-* ]]; then
    is_wayland=1
    session_dotfile=".wayland-session"
    # shellcheck disable=SC2088  # shown to the user as text, never expanded
    manual_start="~/.wayland-session"
  fi
  if [[ ! -f "$template" ]]; then
    if [[ $is_wayland -eq 1 ]]; then
      log "No Wayland session template for $de: $template. Installation aborted."
    else
      log "No .xinitrc template for $de: $template. Installation aborted."
    fi
    exit 1
  fi
  check_template_not_self "$de" "$template" || exit 1
  [[ ! -r "$template" ]] || check_session_command_present "$template" || exit 1

  note_unasked_changes
  apply_install
  print_install_summary
}

# Run only when executed directly, so tests can source the functions.
if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
  # Under bash -x, trace to a copy of standard error, so the messages captured with $(fn 2>&1) hold no trace lines.
  [[ $- != *x* ]] || { exec {xtrace_fd}>&2; BASH_XTRACEFD=$xtrace_fd; }
  main "$@"
fi
