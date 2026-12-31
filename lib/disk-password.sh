#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2025-2026 Eser KUBALI
# SPDX-License-Identifier: GPL-3.0-or-later
# lib/disk-password.sh: one password for the disk and the desktop (--disk-password: PAM lines, initramfs hook, checks)

[[ -n "${LOGIN_FILE:-}" ]] || LOGIN_FILE=/etc/pam.d/login
# These two lines before the first auth rule of the login file turn the setting on, and nothing else records it. They
# are no keyring lines: a change of the keyring leaves them where they are.
PAM_DISK_PASSWORD_LOAD='-auth      [default=ignore] pam_systemd_loadkey.so'
PAM_DISK_PASSWORD_PURGE='-auth      [default=ignore] pam_exec.so quiet type=auth /usr/bin/keyctl purge -s user cryptsetup'
# shellcheck disable=SC2034  # read by callers in install.sh, uninstall.sh and lib/*.sh
LIGHTXDM_DISK_PASSWORD_LINES=("$PAM_DISK_PASSWORD_LOAD" "$PAM_DISK_PASSWORD_PURGE")
DISK_PASSWORD_RESULT_FILE="${DISK_PASSWORD_RESULT_FILE:-/run/lightxdm-disk-password}"

# Print the login file: without sudo when $1 is 1. uninstall.sh and enable-autologin.sh run as root, without lib/pam.sh.
_disk_password_read_login() {
  if declare -F read_pam_file >/dev/null; then
    read_pam_file "$LOGIN_FILE" "$1"
  else
    [[ -f "$LOGIN_FILE" && -r "$LOGIN_FILE" ]] && cat -- "$LOGIN_FILE"
  fi
}

# Return 0 when both lines are in the login file. $1 as above.
disk_password_is_on() {
  local content=""
  content="$(_disk_password_read_login "$1" 2>/dev/null)" || return 1
  grep -Fxq -- "$PAM_DISK_PASSWORD_LOAD" <<<"$content" && grep -Fxq -- "$PAM_DISK_PASSWORD_PURGE" <<<"$content"
}

# Return 0 when at least one of the lines is there. $1 as above.
disk_password_pam_present() {
  local content=""
  content="$(_disk_password_read_login "$1" 2>/dev/null)" || return 1
  grep -Fxq -e "$PAM_DISK_PASSWORD_LOAD" -e "$PAM_DISK_PASSWORD_PURGE" <<<"$content"
}

# Return 0 when a file of the busybox initramfs hook is installed.
disk_password_hook_present() {
  local files=() file
  initcpio_hook_files files
  for file in "${files[@]}"; do
    [[ ! -e "$file" && ! -L "$file" ]] || return 0
  done
  return 1
}

# Print "on", "off" or "unknown-needs-root" without sudo.
disk_password_state() {
  if disk_password_is_on 1; then
    printf 'on\n'
  elif pam_path_needs_sudo "$LOGIN_FILE" 0; then
    printf 'unknown-needs-root\n'
  else
    printf 'off\n'
  fi
}

# Print the word that the first TTY1 prompt of this start left: used, other or none. Return 1 when there is none yet, also
# for the word "wait" of a setting that was turned on during this start.
disk_password_result_word() {
  local word=""
  [[ -f "$DISK_PASSWORD_RESULT_FILE" && ! -L "$DISK_PASSWORD_RESULT_FILE" && -r "$DISK_PASSWORD_RESULT_FILE" ]] || return 1
  read -r word <"$DISK_PASSWORD_RESULT_FILE" || true
  [[ "$word" == used || "$word" == other || "$word" == none ]] && printf '%s\n' "$word"
}

# With "add" as $1, put both lines before the first auth rule of the login file; with "remove", take them out. Every
# other byte stays. The remaining arguments are the elevation prefix (sudo).
edit_disk_password_pam_lines() (
  local LC_ALL=C mode="$1" tmp_in="" tmp_out="" line="" read_rc=0 bytes=0 edited=0 continued=0
  local auth_re='^[[:space:]]*(-?[Aa][Uu][Tt][Hh]|@[Ii][Nn][Cc][Ll][Uu][Dd][Ee])([[:space:]]|\\$)'
  shift

  trap 'rm -f -- "$tmp_in" "$tmp_out"' EXIT
  tmp_in="$(mktemp)" && tmp_out="$(mktemp)" || return 1
  # shellcheck disable=SC2024  # temp file belongs to the caller
  "$@" cat -- "$LOGIN_FILE" >"$tmp_in" || return 1

  while :; do
    read_rc=0
    IFS= read -r line || read_rc=$?
    [[ $read_rc -eq 0 || -n "$line" ]] || break
    bytes=$((bytes + ${#line} + (read_rc == 0)))
    if [[ "$line" == "$PAM_DISK_PASSWORD_LOAD" || "$line" == "$PAM_DISK_PASSWORD_PURGE" ]]; then
      [[ "$mode" == add ]] || edited=1
      continue
    fi
    if [[ "$mode" == add && $edited -eq 0 && $continued -eq 0 && "$line" =~ $auth_re ]]; then
      printf '%s\n%s\n' "$PAM_DISK_PASSWORD_LOAD" "$PAM_DISK_PASSWORD_PURGE" || return 1
      edited=1
    fi
    continued=0
    [[ "$line" =~ ^[[:space:]]*# || ! "$line" =~ (^|[^\\])(\\\\)*\\$ ]] || continued=1
    printf '%s' "$line" || return 1
    [[ $read_rc -ne 0 ]] || printf '\n' || return 1
  done <"$tmp_in" >"$tmp_out" || return 1

  # bash drops NUL bytes: never publish a file that was not read whole.
  [[ $bytes == "$(wc -c <"$tmp_in")" ]] || return 1
  if [[ $edited -eq 0 ]]; then
    [[ "$mode" == add ]] || return 0
    log "ERROR: $LOGIN_FILE has no auth rule to put the disk password lines before."
    return 1
  fi
  publish_login_pam_file edit "$tmp_out" "$@" || return 1
)

# Turn the setting on as root: first the lines, which are cheap and taken back when the rest fails, then the hook for a
# "busybox" initramfs ($1).
enable_disk_password_root() (
  local kind="$1" backup="${LOGIN_FILE}.lightxdm.bak" changed=0 created_backup=0 saved_login="" staged_bak="" problem=""

  if [[ ! -f "$LOGIN_FILE" ]]; then
    echo "Error: $LOGIN_FILE is missing or not a regular file." >&2
    return 1
  fi
  problem="$(pam_auth_stack_problem <"$LOGIN_FILE")" || return 1
  if [[ -n "$problem" ]]; then
    echo "Error: $LOGIN_FILE is $problem; refusing to edit it." >&2
    return 1
  fi
  if problem="$(pam_passwordless_auth_before_keyring --appended 2>/dev/null)" && [[ -n "$problem" ]]; then
    echo "Error: The login has a rule that needs no password before the keyring lines ($problem)." >&2
    return 1
  fi

  # shellcheck disable=SC2329  # invoked by EXIT trap
  _dp_finish() {
    local rc="$1"
    trap '' HUP INT TERM
    set +e
    if [[ $rc -ne 0 && -n "$saved_login" ]]; then
      cmp -s -- "$saved_login" "$LOGIN_FILE" || publish_login_pam_file edit "$saved_login" ||
        echo "Error: Could not restore $LOGIN_FILE after the disk password setup failed." >&2
    fi
    [[ $rc -eq 0 || $created_backup -eq 0 ]] || rm -f -- "$backup"
    rm -f -- "$staged_bak" "$saved_login"
  }
  trap '_dp_finish "$?"' EXIT
  trap 'exit 1' HUP INT TERM

  # The passphrase of this start is gone. This word keeps every prompt before the next start from looking for one, even
  # for one that root types for another disk.
  if ! disk_password_is_on 0 || [[ ! -e "$DISK_PASSWORD_RESULT_FILE" ]]; then
    (umask 022 && echo wait >"$DISK_PASSWORD_RESULT_FILE") 2>/dev/null || true
  fi

  if ! disk_password_is_on 0; then
    # One backup, made before the first change of the login file.
    if [[ -L "$backup" ]]; then
      rm -f -- "$backup" || return 1
    elif [[ -e "$backup" && ( ! -f "$backup" || ! -r "$backup" ) ]]; then
      echo "Error: $backup must be a readable regular file before changing $LOGIN_FILE." >&2
      return 1
    fi
    if [[ ! -e "$backup" ]]; then
      local backup_dir=.
      [[ "$backup" != */* ]] || backup_dir="${backup%/*}"
      staged_bak="$(mktemp -- "$backup_dir/.lightxdm-login.XXXXXX")" && cp -p -- "$LOGIN_FILE" "$staged_bak" &&
        mv -Tn -- "$staged_bak" "$backup" || return 1
      if [[ -e "$staged_bak" ]]; then
        echo "Error: Could not publish $backup." >&2
        return 1
      fi
      created_backup=1
      echo "Backing up $LOGIN_FILE to $backup"
    fi
    saved_login="$(mktemp)" && cp -p -- "$LOGIN_FILE" "$saved_login" || return 1
    edit_disk_password_pam_lines add || return 1
    changed=1
    echo "Added the disk password lines to $LOGIN_FILE."
  fi

  if [[ "$kind" == busybox ]] && ! initcpio_hook_is_current; then
    install_initcpio_hook || return 1
    changed=1
    echo "Installed the lightXDM initramfs hook and rebuilt the initramfs images."
  fi
  [[ $changed -eq 1 ]] || echo "The disk password is already on."
)

# Take the lines out of the login file as root, which turns the setting off. Says nothing when there are none.
remove_disk_password_lines() {
  disk_password_pam_present 0 || return 0
  edit_disk_password_pam_lines remove || return 1
  echo "Turned off the disk password (removed its lines from $LOGIN_FILE)."
}

# Turn the setting off as root: first the lines, then the hook. Says nothing when there is nothing to take away.
disable_disk_password() {
  remove_disk_password_lines || return 1
  disk_password_hook_present || return 0
  remove_initcpio_hook || return 1
  echo "Removed the lightXDM initramfs hook."
}

# After "off" a backup that equals the login file tells nothing any more, unless it shows that a GNOME block was there
# first. $1 is the first line of that block, which only the main scripts know.
drop_equal_login_backup() {
  local backup="${LOGIN_FILE}.lightxdm.bak"
  if [[ -f "$backup" && ! -L "$backup" ]] && cmp -s -- "$backup" "$LOGIN_FILE" && ! grep -Fxq -- "$1" "$backup"; then
    rm -f -- "$backup"
  fi
}

# Print the encrypted device below /. Return 1 when / is not on an opened LUKS device.
root_luks_device() {
  local src="" type="" path="" seen_crypt=0
  src="$(findmnt -nro SOURCE / 2>/dev/null)" || return 1
  src="${src%%\[*}"
  [[ "$src" == /* ]] || return 1
  while read -r type path; do
    if [[ $seen_crypt -eq 1 ]]; then
      printf '%s\n' "$path"
      return 0
    fi
    [[ "$type" != crypt ]] || seen_crypt=1
  done < <(lsblk -nsro TYPE,PATH "$src" 2>/dev/null)
  return 1
}

# Print which initramfs opened the disk at this start: "systemd" (it leaves the passphrase itself) or "busybox".
disk_password_initramfs_kind() {
  local prop=""
  prop="$(systemctl show -p InitRDTimestampMonotonic 2>/dev/null)" || return 1
  [[ "$prop" =~ ^InitRDTimestampMonotonic=([0-9]+)$ ]] || return 1
  if [[ "${BASH_REMATCH[1]}" == 0 ]]; then
    printf 'busybox\n'
  else
    printf 'systemd\n'
  fi
}

# Shared checks for --disk-password and --start-locked ($1 = option, $2 = user, $3.. = extra "path pkg" pairs).
pam_key_login_problem() {
  local opt="$1" user="$2" part="" problem=""
  shift 2
  for part in "/usr/bin/keyctl keyutils" "/usr/bin/unix_chkpwd pam" "/usr/lib/security/pam_systemd_loadkey.so systemd" "$@"; do
    if [[ ! -e "${SESSION_ROOT:-}${part% *}" ]]; then
      echo "$opt needs ${part% *}; install it with: sudo pacman -S --needed ${part#* }"
      return 1
    fi
  done
  # unix_chkpwd knows only the passwords in /etc/shadow.
  if ! getent -s files passwd "$user" >/dev/null 2>&1; then
    echo "$opt cannot check the password of $user, whose account is not in /etc/passwd (systemd-homed or a directory service)."
    return 1
  fi

  if [[ -f "$LOGIN_FILE" && -r "$LOGIN_FILE" ]]; then
    problem="$(pam_auth_stack_problem <"$LOGIN_FILE" 2>/dev/null)" || true
    if [[ -n "$problem" ]]; then
      echo "$LOGIN_FILE is $problem; $opt needs a working login file."
      return 1
    fi
  elif [[ -e "$LOGIN_FILE" && ! -f "$LOGIN_FILE" ]] || [[ -L "$LOGIN_FILE" && ! -e "$LOGIN_FILE" ]]; then
    echo "$LOGIN_FILE is not a regular file; $opt needs a regular login file (reinstall util-linux with: sudo pacman -S util-linux)."
    return 1
  elif ! pam_path_needs_sudo "$LOGIN_FILE" 0; then
    echo "$LOGIN_FILE is missing; lightXDM will not create it."
    return 1
  fi
  if problem="$(pam_passwordless_auth_before_keyring --appended 2>/dev/null)" && [[ -n "$problem" ]]; then
    echo "The login has a passwordless rule before the keyring lines ($problem), so it does not ask for the passphrase."
    return 1
  fi
}

# Print one sentence that says why account $1 cannot have the setting, with the command that repairs it where there is
# one, and return 1. Return 0 when it can. $2 is --will-be-preset while this command sets up the preset-user mode itself.
disk_password_problem() {
  local user="$1" match="" config="" hook="" kind="" install_cmd
  local tty1_login="${MACHINE_OWNER_FILE%/*}/tty1-login" dropin="$AUTOLOGIN_DROPIN_DIR/lightxdm-autologin.conf"
  local conf_file="${INITCPIO_ROOT:-}/etc/mkinitcpio.conf"
  install_cmd="$(script_cmd install.sh)"

  if system_is_offline; then
    echo "--disk-password needs the running system; after the first restart run: $install_cmd --disk-password on"
    return 1
  fi

  if [[ "${2:-}" != --will-be-preset ]]; then
    if [[ "$(dropin_preset_user "$dropin" 2>/dev/null)" != "$user" ]] ||
      ! grep -Fq -- "--login-program $tty1_login " "$dropin" 2>/dev/null; then
      echo "--disk-password needs the preset-user mode for $user; turn it on with: $install_cmd --login-mode preset-user$(keyring_off_opt)"
      return 1
    fi
    if [[ ! -f "$tty1_login" || -L "$tty1_login" || ! -x "$tty1_login" ]]; then
      echo "--disk-password needs lightXDM's start script $tty1_login; install it again with: $install_cmd --login-mode preset-user$(keyring_off_opt)"
      return 1
    fi
    if ! match="$(tty1_login_matches_template "$tty1_login")"; then
      echo "$tty1_login has your own edits, so --disk-password cannot rely on it; replace it with: $install_cmd --login-mode preset-user$(keyring_off_opt)"
      return 1
    elif [[ "$match" != current ]]; then
      echo "$tty1_login is from an older lightXDM; renew it with: $(script_cmd install.sh --update)"
      return 1
    fi
  fi

  if ! root_luks_device >/dev/null; then
    echo "The root file system is not on an encrypted (crypt) device, so there is no disk passphrase to use."
    return 1
  fi
  pam_key_login_problem --disk-password "$user" || return 1

  if ! kind="$(disk_password_initramfs_kind)"; then
    echo "Cannot tell which initramfs opened the disk (systemctl show -p InitRDTimestampMonotonic failed)."
    return 1
  elif [[ "$kind" == busybox ]]; then
    initcpio_hook_problem || return 1
  else
    # dracut has no mkinitcpio.conf.
    config="$(_initcpio_config "$conf_file" 2>/dev/null)" || true
    if grep -Fxq H:systemd <<<"$config" && hook="$(grep -m1 -xE 'H:sd-(network|tinyssh|dropbear)' <<<"$config")"; then
      echo "HOOKS in $conf_file includes ${hook#H:}, which lets somebody unlock the disk over the network while nobody sits at TTY1."
      return 1
    fi
  fi
}

# Preview the way off. With 1 as $1, say nothing when the setting is off already.
preview_disable_disk_password() {
  local quiet="$1" files=() file parts=""
  ! disk_password_pam_present 1 || parts="remove its two lines from $LOGIN_FILE"
  if disk_password_hook_present; then
    initcpio_hook_files files
    parts+="${parts:+; }remove the initramfs hook ("
    for file in "${files[@]}"; do
      [[ ! -e "$file" && ! -L "$file" ]] || parts+="$file "
    done
    parts="${parts% }) and rebuild the initramfs images"
  fi
  if [[ -n "$parts" ]]; then
    printf 'Disk password: would turn off (%s)\n' "$parts"
  elif [[ "$quiet" == 1 ]]; then
    return 0
  elif pam_path_needs_sudo "$LOGIN_FILE" 0; then
    printf 'Disk password: unknown (needs root to read %s)\n' "$LOGIN_FILE"
  else
    printf 'Disk password: already off\n'
  fi
}

# Print what has to be known after --disk-password on.
_disk_password_notes() {
  local device=""
  device="$(root_luks_device)" || device="<LUKS-device>"
  printf 'It takes effect at the next start, when the disk passphrase and the password of your account are the same.\n'
  printf 'To let the password of your account open the disk as well, run: sudo cryptsetup luksAddKey %s\n' "$device"
}

# Preview --disk-password $1 for account $2. $3 is --will-be-preset as in disk_password_problem.
preview_disk_password() {
  local mode="$1" problem="" kind="" parts="" files=() i
  if [[ "$mode" == off ]]; then
    preview_disable_disk_password 0
    return
  fi
  if ! problem="$(disk_password_problem "${@:2}")"; then
    log "$problem"
    return 1
  fi
  kind="$(disk_password_initramfs_kind)" || return 1
  disk_password_is_on 1 || parts="add its two lines to $LOGIN_FILE"
  if [[ "$kind" == busybox ]] && ! initcpio_hook_is_current; then
    initcpio_hook_files files
    parts+="${parts:+; }install the initramfs hook for encrypt and rebuild the initramfs images"
  fi
  if [[ -n "$parts" ]]; then
    printf 'Disk password: would turn on (%s)\n' "$parts"
    for i in "${!files[@]}"; do
      _save_edited_initcpio_file "${files[i]}" "$i" 1
    done
  else
    printf 'Disk password: already on\n'
  fi
  _disk_password_notes
}

# lightxdm-install --disk-password $1. $2 is 1 for a preview, $3 is 1 for --non-interactive.
run_disk_password() {
  local mode="$1" preview="$2" non_interactive="$3" problem="" kind=""
  if [[ $preview -eq 0 ]]; then
    check_root || return $?
  fi
  plan_install_owner 0 "$preview" || return 1
  # shellcheck disable=SC2154  # shared_login is scoped in main and updated by plan_install_owner
  if [[ $shared_login -eq 0 ]]; then
    log "$OWNER_NOTE The requested login change requires the machine login owner."
    return 1
  fi
  if [[ $preview -eq 1 ]]; then
    preview_disk_password "$mode" "$DESKTOP_USER"
    return
  fi

  # Without sudo first: a command with nothing to change must not ask for a password.
  if [[ "$mode" == off ]]; then
    if ! pam_path_needs_sudo "$LOGIN_FILE" 0 && ! disk_password_pam_present 1 && ! disk_password_hook_present; then
      log "The disk password is already off."
      return 0
    fi
  else
    if ! problem="$(disk_password_problem "$DESKTOP_USER")"; then
      log "$problem"
      return 1
    fi
    kind="$(disk_password_initramfs_kind)" || return 1
    if disk_password_is_on 1 && { [[ "$kind" != busybox ]] || initcpio_hook_is_current; }; then
      log "The disk password is already on."
      _disk_password_notes
      return 0
    fi
  fi
  authenticate_sudo "$non_interactive" "$DESKTOP_USER"
  apply_disk_password "$mode" "$DESKTOP_USER"
}

# Turn the setting $1 (on or off) for account $2. sudo is ready and the owner lock held.
apply_disk_password() {
  local mode="$1" user="$2" problem="" kind=""
  # shellcheck disable=SC2016  # expand inside the privileged shell
  local modules='source "$1/lib/common.sh" && source "$1/lib/pam.sh" && source "$1/lib/disk-initramfs.sh" && source "$1/lib/disk-password.sh"'
  if [[ "$mode" == off ]]; then
    # shellcheck disable=SC2016  # expand inside the privileged shell
    _login_mode_sudo_script -c "$modules"' &&
      { disk_password_pam_present 0 || disk_password_hook_present || { echo "The disk password is already off."; exit 0; }; } &&
      disable_disk_password && drop_equal_login_backup "$2"' bash "$SCRIPT_DIR" "$GNOME_PAM_MARKER"
    return
  fi
  if ! problem="$(disk_password_problem "$user")"; then
    log "$problem"
    return 1
  fi
  kind="$(disk_password_initramfs_kind)" || return 1
  adopt_legacy_pam_backup || return 1
  # shellcheck disable=SC2016  # expand inside the privileged shell
  _login_mode_sudo_script -c "$modules"' && enable_disk_password_root "$2"' bash "$SCRIPT_DIR" "$kind" || return 1
  _disk_password_notes
}
