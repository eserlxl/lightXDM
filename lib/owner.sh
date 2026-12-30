#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2025-2026 Eser KUBALI
# SPDX-License-Identifier: GPL-3.0-or-later
# lib/owner.sh: desktop account identity and machine login owner

desktop_user() {
  local name="$DESKTOP_USER"
  if [[ -z "$name" && $EUID -eq 0 ]]; then
    name="${SUDO_USER:-}"
  fi
  if [[ -z "$name" ]]; then
    # id -un looks up the effective UID and can print the numeric UID on failure.
    name="$(id -un 2>/dev/null)" || return 1
    [[ -n "$name" ]] || return 1
  fi
  printf '%s\n' "$name"
}

resolve_desktop_user() {
  if ! DESKTOP_USER="$(desktop_user)"; then
    log "Cannot resolve the account name for effective UID $EUID."
    return 1
  fi
}

# Return 0 when clean, 1 when existing state is found (or an elevated probe fails),
# and 2 when use_sudo is 0 and a root-only path prevented a verdict.
machine_login_is_fresh() {
  local use_sudo="${1:-0}" needs_sudo=0 file login_dir
  local polkit_rule="${POLKIT_RULE:-/etc/polkit-1/rules.d/49-nopasswd.rules}"
  for file in "$DM_STATE_FILE" "$PAM_KEYRING_STATE" "$PAM_LOGIN_BASE_STATE" "$GNOME_SESSION_TYPE_DEST" \
    "${LOGIN_FILE}.lightxdm.bak" "$AUTOLOGIN_DROPIN_DIR/lightxdm-autologin.conf" \
    "${polkit_rule}.lightxdm.bak" "${polkit_rule}.lightxdm.absent"; do
    [[ ! -e "$file" && ! -L "$file" ]] || return 1
    if pam_path_needs_sudo "$file"; then
      if [[ $use_sudo -eq 1 ]]; then
        sudo test ! -e "$file" && sudo test ! -L "$file" || return 1
      else
        needs_sudo=1
      fi
    fi
  done
  local hook_files=() hook_file hook_probe
  initcpio_hook_files hook_files
  for hook_file in "${hook_files[@]}"; do
    [[ ! -e "$hook_file" && ! -L "$hook_file" ]] || return 1
    # Probe the deepest existing ancestor so a system without /etc/initcpio does not look root-only.
    hook_probe="$(pam_resolve_probe_dir "$hook_file")"
    if [[ -d "$hook_probe" && ! -x "$hook_probe" ]]; then
      if [[ $use_sudo -eq 1 ]]; then
        sudo test ! -e "$hook_file" && sudo test ! -L "$hook_file" || return 1
      else
        needs_sudo=1
      fi
    fi
  done
  set_parent_dir login_dir "$LOGIN_FILE"
  if [[ -r "$login_dir" && -x "$login_dir" ]]; then
    for file in "${LOGIN_FILE}".lightxde.bak.*; do
      [[ ! -e "$file" && ! -L "$file" ]] || return 1
    done
  elif [[ -d "$login_dir" ]] || pam_path_needs_sudo "${LOGIN_FILE}.lightxdm.bak"; then
    if [[ $use_sudo -eq 1 ]]; then
      # shellcheck disable=SC2016  # expanded by the inner root shell after globbing the restricted dir
      sudo sh -c 'for f in "$1".lightxde.bak.*; do if [ -e "$f" ] || [ -L "$f" ]; then exit 1; fi; done; exit 0' _ "$LOGIN_FILE" || return 1
    else
      needs_sudo=1
    fi
  fi
  # Administrators also use these paths. Check for the exact files lightXDM writes.
  local override="$AUTOLOGIN_DROPIN_DIR/override.conf" prompt_dropin="$AUTOLOGIN_DROPIN_DIR/10-lightxdm-prompt.conf" legacy_copy legacy_rc
  for file in "$override" "$prompt_dropin" "$polkit_rule"; do
    legacy_copy=""
    if [[ ! -r "$file" ]]; then
      pam_path_needs_sudo "$file" 2 || continue
      if [[ $use_sudo -ne 1 ]]; then
        needs_sudo=1
        continue
      fi
      if sudo test ! -e "$file" || sudo test -L "$file" || sudo test ! -f "$file"; then
        continue
      fi
      legacy_copy="$(mktemp)" || return 1
      # shellcheck disable=SC2024  # the temporary copy belongs to the calling user
      if ! sudo cat -- "$file" >"$legacy_copy"; then
        rm -f -- "$legacy_copy"
        return 1
      fi
    fi
    legacy_rc=0
    if [[ "$file" == "$override" ]]; then
      is_legacy_autologin_override "${legacy_copy:-$file}" || legacy_rc=$?
    elif [[ "$file" == "$prompt_dropin" ]]; then
      is_lightxdm_prompt_dropin "${legacy_copy:-$file}" || legacy_rc=$?
    else
      is_lightxdm_polkit_rule "${legacy_copy:-$file}" || legacy_rc=$?
    fi
    [[ -z "$legacy_copy" ]] || rm -f -- "$legacy_copy"
    # Only a definite non-match lets the claim proceed.
    [[ $legacy_rc -eq 1 ]] || return 1
  done
  local login_content="" check_login=0
  if [[ -f "$LOGIN_FILE" ]]; then
    if [[ -r "$LOGIN_FILE" || $use_sudo -eq 1 ]]; then
      check_login=1
    else
      needs_sudo=1
    fi
  elif pam_path_needs_sudo "$LOGIN_FILE"; then
    if [[ $use_sudo -eq 1 ]]; then
      if sudo test -f "$LOGIN_FILE"; then
        check_login=1
      elif ! sudo test ! -e "$LOGIN_FILE"; then
        return 1
      fi
    else
      needs_sudo=1
    fi
  fi
  if [[ $check_login -eq 1 ]]; then
    # A missing backup or backend record does not make existing managed lines safe to adopt.
    login_content="$(read_pam_file "$LOGIN_FILE" "$((use_sudo == 0))")" || return 1
    local rc=0
    grep -Fxq -f <(printf '%s\n' "$GNOME_PAM_MARKER" "${LIGHTXDM_KEYRING_LINES[@]}" "${LIGHTXDM_DISK_PASSWORD_LINES[@]}") <<<"$login_content" || rc=$?
    [[ $rc -eq 1 ]] || return 1
  fi
  [[ $needs_sudo -eq 0 ]] || return 2
}

# A reinstalled system with the old home folder has no shared configuration to adopt: name the install that sets it up.
note_fresh_machine_login() {
  local fresh_rc=0 saved_de=""
  machine_login_is_fresh 0 || fresh_rc=$?
  if [[ $fresh_rc -ne 1 ]] && saved_de="$(saved_install_de 2>/dev/null)"; then
    OWNER_NOTE="Machine login owner: unassigned. This computer's login settings are not set up for lightXDM; run $(saved_install_command "$(script_cmd install.sh)" "$saved_de")$(missing_hook_option) to set them up."
  fi
}

plan_install_owner() {
  local allow_claim="$1" preview="$2"
  # --update reuses this decision and descriptor when it applies the saved choices.
  [[ -z "${install_uid:-}" ]] || return 0
  resolve_desktop_user || return 1
  install_uid="$(login_actor_uid)" || return 1
  inspect_machine_owner
  if [[ "$MACHINE_OWNER_UID" != none || "${UPDATE_RUN:-0}" == 1 || ! "$install_uid" =~ ^[1-9][0-9]*$ ]]; then
    allow_claim=0
  fi
  if [[ $preview -eq 0 ]] && machine_owner_matches "$install_uid"; then
    lock_machine_owner || return 1
  fi
  shared_login=0 claim_owner=0 claim_pending=0
  if machine_owner_matches "$install_uid"; then
    shared_login=1
  elif [[ "$MACHINE_OWNER_UID" == none && $allow_claim -eq 1 ]]; then
    local fresh_rc=0
    machine_login_is_fresh 0 || fresh_rc=$?
    if [[ $preview -eq 0 && ( $fresh_rc -eq 0 || $fresh_rc -eq 2 ) ]]; then
      # Defer sudo, creating the owner directory, locking, and probing root-only paths
      # until the pre-sudo checks pass.
      claim_pending=1
    elif [[ $fresh_rc -eq 0 ]]; then
      shared_login=1 claim_owner=1
      OWNER_NOTE="Machine login owner: this install would assign $DESKTOP_USER (UID $install_uid)."
    elif [[ $fresh_rc -eq 2 ]]; then
      # Previews stay sudo-free: show the plan the live run makes after its sudo probe.
      shared_login=1 claim_owner=1
      OWNER_NOTE="Machine login owner: this install would assign $DESKTOP_USER (UID $install_uid) if the root-only login paths it cannot read hold no lightXDM state; the live run checks them with sudo first."
    else
      OWNER_NOTE+=" Shared login configuration is skipped for $DESKTOP_USER (UID $install_uid)."
    fi
  else
    [[ "$MACHINE_OWNER_UID" != none ]] || note_fresh_machine_login
    OWNER_NOTE+=" Shared login configuration is skipped for $DESKTOP_USER (UID $install_uid)."
  fi
}

# While no owner is recorded, --update asks whether its account set lightXDM up, and a yes records it with --set-owner.
# Updating alone never makes an account the owner: without a yes on a terminal, only its home files change.
# shellcheck disable=SC2154  # dry_run and non_interactive are install_main's locals
ask_update_owner() {
  local reply="" fresh_rc=0 saved_de="" saved_cmd=""
  [[ "$MACHINE_OWNER_UID" == none && $non_interactive -eq 0 ]] || return 0
  if [[ $dry_run -eq 1 ]]; then
    OWNER_NOTE+=" Without --dry-run, the update asks on a terminal whether $DESKTOP_USER is the owner."
    return 0
  fi
  [[ -t 0 && -t 2 ]] || return 0
  log "No account is recorded as the machine login owner, so this update would leave the shared login settings as they are."
  machine_login_is_fresh 0 || fresh_rc=$?
  if [[ $fresh_rc -ne 1 ]] && saved_de="$(saved_install_de 2>/dev/null)"; then
    saved_cmd="$(saved_install_command "$(script_cmd install.sh)" "$saved_de")$(missing_hook_option)"
    log "This computer's login settings show no sign of lightXDM. If you reinstalled the system and kept your home folder, answer no and run $saved_cmd"
  fi
  IFS= read -r -p "Did $DESKTOP_USER, and not another account, set lightXDM up on this computer? Yes makes it the owner (needs sudo). [y/N]: " reply || { reply=""; echo >&2; }
  case "$reply" in
    y | Y | yes | YES) ;;
    *) return 0 ;;
  esac
  check_root || return 1
  authenticate_sudo 0 "$DESKTOP_USER"
  sudo_ready=1
  # Another account may have become the owner while the question was open. --set-owner would replace it.
  inspect_machine_owner
  if [[ "$MACHINE_OWNER_UID" == none ]]; then
    _login_mode_sudo_script "$SCRIPT_DIR/install.sh" --set-owner "$DESKTOP_USER" || return 1
    update_note "Recorded $DESKTOP_USER as the machine login owner in $MACHINE_OWNER_FILE"
  fi
  install_uid=""
  plan_install_owner 0 0
}

claim_install_owner() {
  local dir="${MACHINE_OWNER_FILE%/*}"
  [[ ${claim_pending:-0} -eq 1 ]] || return 0
  claim_pending=0
  if [[ ! -w "$dir" ]]; then
    # For a possible first install, create the lock file before reading PAM or the rollback records.
    check_root || return 1
    # shellcheck disable=SC2154  # non_interactive is install_main's local
    authenticate_sudo "$non_interactive" "$DESKTOP_USER"
    sudo_ready=1
    [[ -d "$dir" ]] || sudo install -d -m755 -- "$dir" || return 1
    # An install that stopped early may have left the file to another account, which can open it to everybody.
    # Replace it only while nobody holds it and no owner is recorded. Never chown it: that account may still have
    # it open and could hold its lock.
    # lock_machine_owner reports every failure.
    # shellcheck disable=SC2016  # expanded by the inner root shell
    sudo sh -c 'umask 077; exec 9>>"$1"
      flock -xn 9 && [ "$1" -ef /dev/fd/9 ] && [ ! -e "$3" ] && [ ! -L "$3" ] &&
        staged="$(mktemp -- "$1.XXXXXX")" || exit 1
      chown -- "$2" "$staged" && mv -Tf -- "$staged" "$1" || rm -f -- "$staged"
    ' _ "$dir/lock" "$install_uid" "$MACHINE_OWNER_FILE" || true
  fi
  # Another account may have become the owner while the sudo prompt waited.
  inspect_machine_owner
  if [[ "$MACHINE_OWNER_UID" == none ]] || machine_owner_matches "$install_uid"; then
    lock_machine_owner || return 1
  fi
  shared_login=0 claim_owner=0
  if machine_owner_matches "$install_uid"; then
    shared_login=1
  elif [[ "$MACHINE_OWNER_UID" == none ]]; then
    local use_sudo=0 fresh_rc=0
    if [[ ${sudo_ready:-0} -eq 1 ]]; then
      use_sudo=1
    fi
    machine_login_is_fresh "$use_sudo" || fresh_rc=$?
    if [[ $fresh_rc -eq 2 && ${sudo_ready:-0} -eq 0 ]]; then
      check_root || return 1
      authenticate_sudo "$non_interactive" "$DESKTOP_USER"
      sudo_ready=1
      fresh_rc=0
      machine_login_is_fresh 1 || fresh_rc=$?
    fi
    if [[ $fresh_rc -eq 0 ]]; then
      # shellcheck disable=SC2034  # main's locals, read outside this module
      shared_login=1 claim_owner=1
      OWNER_NOTE="Machine login owner: this install would assign $DESKTOP_USER (UID $install_uid)."
    else
      OWNER_NOTE+=" Shared login configuration is skipped for $DESKTOP_USER (UID $install_uid)."
    fi
  else
    OWNER_NOTE+=" Shared login configuration is skipped for $DESKTOP_USER (UID $install_uid)."
  fi
}

# Publish the UID while holding the exclusive lock. Stage the complete record on
# the same filesystem so previews can always read either the old or the new UID.
write_machine_owner() (
  local uid="$1" staged
  shift
  staged="$("$@" mktemp -- "${MACHINE_OWNER_FILE%/*}/.owner-uid.XXXXXX")" || return 1
  trap '"$@" rm -f -- "$staged"' EXIT
  printf '%s\n' "$uid" | "$@" tee -- "$staged" >/dev/null &&
    "$@" chmod 644 -- "$staged" && "$@" mv -Tf -- "$staged" "$MACHINE_OWNER_FILE" || return 1
  trap - EXIT
)

set_machine_owner() {
  local user="$1" preview="$2" entry="" name="" uid="" mode="" staged="" dir="${MACHINE_OWNER_FILE%/*}" getent_rc=0
  entry="$(getent passwd "$user" 2>/dev/null)" || getent_rc=$?
  if [[ $getent_rc -ne 0 ]]; then
    if [[ $getent_rc -eq 2 ]]; then
      log "Choose an existing non-root account for --set-owner."
    else
      log "Could not verify account '$user' for --set-owner (getent exited $getent_rc)."
    fi
    return 1
  fi
  if ! IFS=: read -r name _ uid _ <<<"$entry" || [[ "$name" != "$user" || ! "$uid" =~ ^[1-9][0-9]*$ ]]; then
    log "Choose an existing non-root account for --set-owner."
    return 1
  fi
  if [[ $preview -eq 0 && $EUID -eq 0 ]]; then
    if [[ ! -e "$dir" && ! -L "$dir" ]]; then
      install -d -m755 -- "$dir" || return 1
    fi
    lock_machine_owner || return 1
  else
    inspect_machine_owner
  fi
  # On a machine without an owner the rest of the note names this very command.
  log "${OWNER_NOTE%% To adopt the shared configuration, *}"
  [[ -n "$MACHINE_OWNER_UID" && "$MACHINE_OWNER_UID" != unknown ]] || return 1
  if [[ "$preview" == 1 ]]; then
    printf 'Would assign machine login configuration to %s (UID %s).\n' "$name" "$uid"
    return 0
  fi
  if [[ $EUID -ne 0 ]]; then
    log "Run sudo $(script_cmd install.sh) --set-owner $(printf '%q' "$name") to assign the machine login configuration."
    return 1
  fi
  # Older versions created the directory with the caller's umask; the owner must be able to read the record without root.
  mode="$(stat -c %a -- "$dir")" || return 1
  (( (8#$mode & 0555) == 0555 )) || chmod a+rx -- "$dir" || return 1
  if [[ "$MACHINE_OWNER_UID" != "$uid" ]]; then
    write_machine_owner "$uid" || return 1
  fi
  mode="$(stat -c %a -- "$MACHINE_OWNER_FILE")" || return 1
  (( (8#$mode & 0444) == 0444 )) || chmod a+r -- "$MACHINE_OWNER_FILE" || return 1
  if [[ "$(stat -c '%u %a' -- "$dir/lock")" != "$uid 600" ]]; then
    # A new file, because the owner before may still have the old one open. As the last step, because another
    # command can lock the new file as soon as it is in place.
    staged="$(mktemp -- "$dir/lock.XXXXXX")" || return 1
    if ! chown -- "$uid" "$staged" || ! mv -Tf -- "$staged" "$dir/lock"; then
      rm -f -- "$staged"
      return 1
    fi
  fi
  log "Machine login owner: UID $uid."
}
