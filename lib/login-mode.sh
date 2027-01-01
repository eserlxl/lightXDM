#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2025-2026 Eser KUBALI
# SPDX-License-Identifier: GPL-3.0-or-later
# lib/login-mode.sh: Login-mode switching and privileged system path checks

_login_mode_has_custom_env() {
  [[ "$MACHINE_OWNER_FILE" != "/etc/lightxdm/owner-uid" || "$LOGIN_FILE" != "/etc/pam.d/login" ||
    "$PAM_KEYRING_STATE" != "/etc/lightxdm/pam-keyring" ||
    "$PAM_LOGIN_BASE_STATE" != "/etc/lightxdm/pam-login-base" ||
    "$GNOME_SESSION_TYPE_DEST" != "/etc/lightxdm/gnome-session-type.conf" ||
    "$AUTOLOGIN_DROPIN_DIR" != "/etc/systemd/system/getty@tty1.service.d" ||
    "$DM_STATE_FILE" != "/etc/lightxdm/disabled-display-managers" ||
    "${POLKIT_RULE:-/etc/polkit-1/rules.d/49-nopasswd.rules}" != "/etc/polkit-1/rules.d/49-nopasswd.rules" ||
    -n "${SYSTEMD_RUN_DIR:-}${INITCPIO_ROOT:-}${SESSION_ROOT:-}${PAM_VENDOR_DIR:-}" ]]
}

# Show uninstall.sh --keyring-only --dry-run output inside a --login-mode preview: drop its own dry-run
# headers and autologin hint, and point its needs-root note at a command that inspects as root. With 1 as $1 the same
# command turns the disk password off first.
_login_mode_print_keyring_only_preview() {
  local ko_preview_out="" ko_line=""
  if ! ko_preview_out="$(env \
    MACHINE_OWNER_FILE="$MACHINE_OWNER_FILE" \
    LOGIN_FILE="$LOGIN_FILE" \
    PAM_KEYRING_STATE="$PAM_KEYRING_STATE" \
    PAM_LOGIN_BASE_STATE="$PAM_LOGIN_BASE_STATE" \
    GNOME_SESSION_TYPE_DEST="$GNOME_SESSION_TYPE_DEST" \
    OVERRIDE_DIR="$AUTOLOGIN_DROPIN_DIR" \
    DM_STATE_FILE="$DM_STATE_FILE" \
    POLKIT_RULE="${POLKIT_RULE:-/etc/polkit-1/rules.d/49-nopasswd.rules}" \
    PREVIEW_DISK_PASSWORD_OFF="$1" \
    bash "$SCRIPT_DIR/uninstall.sh" --keyring-only --dry-run 2>&1)"; then
    printf '%s\n' "$ko_preview_out" >&2
    return 1
  fi
  while IFS= read -r ko_line || [[ -n "$ko_line" ]]; do
    case "$ko_line" in
      "" | "Machine login owner:"* | "Dry run: no files or systemd units will be modified." | \
        "Dry run complete: no files or systemd units were modified." | \
        "Dry run (--keyring-only):"* | \
        "To log in on TTY1 without a password, run:"*) ;;
      "PAM ($LOGIN_FILE): unknown (needs root"*)
        printf 'PAM (%s): unknown (needs root — inspect with: sudo %s --keyring-only --dry-run).\n' "$LOGIN_FILE" "$(script_cmd uninstall.sh)"
        ;;
      *) printf '%s\n' "$ko_line" ;;
    esac
  done <<<"$ko_preview_out"
}

# Run uninstall.sh --keyring-only for a --login-mode switch. Its "autologin unchanged" summary and
# enable-autologin.sh hint describe a standalone run; this run is changing the login mode itself.
_login_mode_keyring_only() {
  local ko_out="" ko_rc=0
  ko_out="$(_login_mode_sudo_script "$SCRIPT_DIR/uninstall.sh" --keyring-only 2>&1)" || ko_rc=$?
  grep -Ev '^(To log in on TTY1 without a password, run:|Done \(--keyring-only\):)' <<<"$ko_out" || true
  return "$ko_rc"
}

# After a rename or a change of the owner, GNOME's block still names the former account: give it to user $1. A preview ($2=1)
# that cannot read the login file shows the block as unknown.
_login_mode_move_gnome_block() {
  local user="$1" preview="$2" login_txt=""
  # shellcheck disable=SC2034  # scoped for read_install_choices in lib/choices.sh and inspect_gnome_pam_status in lib/status.sh
  local SAVED_CHOICES_DE="" SAVED_CHOICES_NO_PACKAGES="" SAVED_CHOICES_PACKAGES="" SAVED_CHOICES_KEYRING="" SAVED_CHOICES_NO_KEYRING="" \
    GNOME_PAM_STATUS_ID="" GNOME_PAM_STATUS_MSG="" GNOME_PAM_REQUIRED=0
  read_install_choices && needs_gnome_session_type "$SAVED_CHOICES_DE" || return 0
  if login_txt="$(read_pam_file "$LOGIN_FILE" "$preview")"; then
    inspect_gnome_pam_status "$login_txt" "$user" "$SAVED_CHOICES_DE" "$preview"
    # Without the settings file the status does not say whose block it is.
    [[ "$GNOME_PAM_STATUS_ID" == other-user || "$GNOME_PAM_STATUS_ID" == block-present-missing-file ]] || return 0
  elif [[ $preview -eq 0 ]] || ! pam_path_needs_sudo "$LOGIN_FILE"; then
    return 0
  fi
  configure_gnome_session_type "$SAVED_CHOICES_DE" "$user" "$preview" 1
}

_login_mode_sudo_script() {
  if _login_mode_has_custom_env; then
    local name
    local -a env_vars=(
      "MACHINE_OWNER_FILE=$MACHINE_OWNER_FILE"
      "LOGIN_FILE=$LOGIN_FILE"
      "PAM_KEYRING_STATE=$PAM_KEYRING_STATE"
      "PAM_LOGIN_BASE_STATE=$PAM_LOGIN_BASE_STATE"
      "GNOME_SESSION_TYPE_DEST=$GNOME_SESSION_TYPE_DEST"
      "OVERRIDE_DIR=$AUTOLOGIN_DROPIN_DIR"
      "DM_STATE_FILE=$DM_STATE_FILE"
      "POLKIT_RULE=${POLKIT_RULE:-/etc/polkit-1/rules.d/49-nopasswd.rules}"
    )
    for name in SYSTEMD_RUN_DIR INITCPIO_ROOT SESSION_ROOT PAM_VENDOR_DIR; do
      [[ -z "${!name:-}" ]] || env_vars+=("$name=${!name}")
    done
    sudo env "${env_vars[@]}" bash "$@" <&"${owner_lock_fd:-0}"
  else
    sudo bash "$@" <&"${owner_lock_fd:-0}"
  fi
}

# The privileged writer independently verifies the account and its UID before writing the drop-in.
check_autologin_account() {
  local LC_ALL=C user="$1" expected_uid="${2:-}" account_problem="" account_rc=0 pw_uid=""
  autologin_account_problem "$user" account_problem pw_uid || account_rc=$?
  if [[ $account_rc -eq 0 ]]; then
    if [[ ! "$expected_uid" =~ ^[1-9][0-9]*$ ]]; then
      log "Refusing to enable autologin for '$user' (UID $pw_uid): expected a non-root machine login owner UID."
      return 1
    fi
    if [[ "$pw_uid" != "$expected_uid" ]]; then
      log "Refusing to enable autologin for '$user': account resolves to UID $pw_uid, expected machine login owner UID $expected_uid (check 'id' and 'getent passwd', or run from the machine login owner account)."
      return 1
    fi
    return 0
  elif [[ $account_rc -eq 2 ]]; then
    log "Refusing to switch to autologin: $account_problem"
    return 1
  fi
  case "$account_problem" in
    "is root (UID 0)")
      log "Refusing to enable autologin for root (UID 0)."
      ;;
    "has non-interactive shell "*)
      log "User '$user' $account_problem."
      ;;
    *)
      log "User '$user' does not exist."
      ;;
  esac
  return 1
}

enable_autologin() {
  log "Enabling TTY1 autologin for $1..."
  _login_mode_sudo_script "$SCRIPT_DIR/enable-autologin.sh" "$1"
}

_lm_test_path() {
  local use_sudo="$1" flag="$2" path="$3" probe
  probe="$(dirname -- "$path")"
  while [[ "$probe" != "/" && "$probe" != "." && ! -e "$probe" && ! -L "$probe" ]]; do
    probe="$(dirname -- "$probe")"
  done
  if [[ -d "$probe" && -x "$probe" ]]; then
    test "$flag" "$path"
  elif [[ -L "$probe" || ( -e "$probe" && ! -d "$probe" ) ]]; then
    return 1
  elif [[ $use_sudo -eq 1 ]]; then
    sudo test "$flag" "$path"
  else
    return 1
  fi
}

# A missing directory can be created only beneath an existing directory.
check_install_directory() {
  local dir="$1"
  while ! _lm_test_path 1 -d "$dir"; do
    if _lm_test_path 1 -e "$dir" || _lm_test_path 1 -L "$dir"; then
      log "ERROR: $dir is not a directory."
      return 1
    fi
    [[ "$dir" != / && "$dir" != . ]] || return 1
    dir="$(dirname -- "$dir")" || return 1
  done
  if [[ "${2:-}" == --writable && ( ! -w "$dir" || ! -x "$dir" ) ]] &&
    ! { sudo test -w "$dir" && sudo test -x "$dir"; }; then
    log "ERROR: Cannot write to $dir."
    return 1
  fi
}

# PAM publishes beside the resolved login file. A new backup goes beside the original path.
check_login_pam_edit_dirs() {
  local target="$LOGIN_FILE" backup="${LOGIN_FILE}.lightxdm.bak"
  if [[ -L "$target" || ! -f "$target" ]]; then
    if ! _lm_test_path 1 -f "$backup" || _lm_test_path 1 -L "$backup"; then
      check_install_directory "$(dirname -- "$backup")" --writable || return 1
    fi
    # The dot keeps a newline at the end of the path.
    target="$(sudo readlink -en -- "$LOGIN_FILE" && printf .)" || return 1
    target="${target%.}"
  fi
  check_install_directory "$(dirname -- "$target")" --writable
}

_login_mode_check_dropin_paths() {
  local use_sudo="${1:-0}" check_legacy="${2:-0}" drop_in="" dir
  dir="$(normalize_dir_path "$AUTOLOGIN_DROPIN_DIR")"
  if _lm_test_path "$use_sudo" -L "$dir" ||
    { _lm_test_path "$use_sudo" -e "$dir" && ! _lm_test_path "$use_sudo" -d "$dir"; }; then
    log "ERROR: $dir must be a directory (refusing symlink or non-directory path)."
    return 1
  fi
  if _lm_test_path "$use_sudo" -d "$AUTOLOGIN_DROPIN_DIR"; then
    drop_in="$AUTOLOGIN_DROPIN_DIR/lightxdm-autologin.conf"
    if _lm_test_path "$use_sudo" -d "$drop_in" && ! _lm_test_path "$use_sudo" -L "$drop_in"; then
      log "ERROR: $drop_in is a directory; expected a systemd drop-in file."
      return 1
    fi
    if [[ $check_legacy -eq 1 ]]; then
      drop_in="$AUTOLOGIN_DROPIN_DIR/override.conf"
      if _lm_test_path "$use_sudo" -d "$drop_in" && ! _lm_test_path "$use_sudo" -L "$drop_in"; then
        log "ERROR: $drop_in is a directory; expected a systemd drop-in file."
        return 1
      fi
    fi
  elif [[ $check_legacy -eq 1 && $use_sudo -eq 1 ]]; then
    check_install_directory "$dir" --writable || return 1
  fi
}

_login_mode_check_state_target() {
  local target="$1" use_sudo="${2:-0}" dir
  dir="$(dirname -- "$target")"
  if _lm_test_path "$use_sudo" -L "$dir" || _lm_test_path "$use_sudo" -L "$target"; then
    log "ERROR: $target or its directory is a symlink; lightXDM ignores symlinks."
    return 1
  fi
  if _lm_test_path "$use_sudo" -e "$dir" && ! _lm_test_path "$use_sudo" -d "$dir"; then
    log "ERROR: $dir exists and is not a directory."
    return 1
  fi
  if _lm_test_path "$use_sudo" -e "$target" && ! _lm_test_path "$use_sudo" -f "$target"; then
    log "ERROR: $target exists and is not a regular file."
    return 1
  fi
}

# Resolve the keyring backend for --login-mode password or --pam-only:
# built-in desktop backend, explicit --keyring, install-choices (its keyring for the saved desktop,
# or gnome when install-choices names another desktop or records no_keyring), PAM_KEYRING_STATE,
# active login PAM lines, or default gnome.
_resolve_password_keyring_backend() {
  local target_de="$1" explicit_keyring="${2:-}" probe_preview="${3:-1}"
  local builtin_backend="" rec="" pam_txt=""
  # shellcheck disable=SC2034  # scoped for read_install_choices in lib/choices.sh
  local SAVED_CHOICES_DE="" SAVED_CHOICES_NO_PACKAGES="" SAVED_CHOICES_PACKAGES="" SAVED_CHOICES_KEYRING="" SAVED_CHOICES_NO_KEYRING=""
  builtin_backend="$(builtin_de_keyring_backend "$target_de" 2>/dev/null || true)"
  if [[ -n "$builtin_backend" ]]; then
    printf '%s\n' "$builtin_backend"
    return 0
  fi
  if [[ -n "$explicit_keyring" ]]; then
    printf '%s\n' "$explicit_keyring"
    return 0
  fi
  if read_install_choices; then
    if [[ -n "$SAVED_CHOICES_DE" && "$SAVED_CHOICES_DE" != "$target_de" ]]; then
      printf 'gnome\n'
      return 0
    fi
    if [[ -n "$SAVED_CHOICES_KEYRING" ]]; then
      printf '%s\n' "$SAVED_CHOICES_KEYRING"
      return 0
    fi
    if [[ -n "$SAVED_CHOICES_NO_KEYRING" ]]; then
      printf 'gnome\n'
      return 0
    fi
  fi
  rec="$(read_pam_state_file "$PAM_KEYRING_STATE" "$probe_preview" 2>/dev/null || true)"
  if [[ "$rec" == "gnome" || "$rec" == "kwallet" ]]; then
    printf '%s\n' "$rec"
    return 0
  fi
  pam_txt="$(read_pam_file "$LOGIN_FILE" "$probe_preview" 2>/dev/null || true)"
  if pam_has_keyring_rule pam_kwallet5.so <<<"$pam_txt" &&
    ! pam_has_keyring_rule pam_gnome_keyring.so <<<"$pam_txt"; then
    printf 'kwallet\n'
    return 0
  fi
  printf 'gnome\n'
}

# Name the drop-ins that the switch to autologin, or to a preset user ($1), would write, remove, cannot read or would lose to.
preview_autologin_dropins() {
  local LC_ALL=C override_file="$AUTOLOGIN_DROPIN_DIR/lightxdm-autologin.conf"
  local prompt_override="$AUTOLOGIN_DROPIN_DIR/10-lightxdm-prompt.conf"
  if [[ -f "$override_file" && ! -L "$override_file" ]]; then
    printf 'TTY1 drop-in: replace %s (saved as %s.lightxdm-edited if you edited it)\n' "$override_file" "$override_file"
  fi
  if [[ -d "$AUTOLOGIN_DROPIN_DIR" && ! ( -r "$AUTOLOGIN_DROPIN_DIR" && -x "$AUTOLOGIN_DROPIN_DIR" ) ]]; then
    printf 'TTY1 autologin overrides: unknown (needs root — inspect %s with sudo)\n' "$AUTOLOGIN_DROPIN_DIR"
  else
    if [[ ! -e "$prompt_override" && ! -L "$prompt_override" ]]; then
      printf 'TTY1 prompt drop-in: write %s\n' "$prompt_override"
    elif [[ -f "$prompt_override" && ! -L "$prompt_override" && ! -r "$prompt_override" ]]; then
      printf 'TTY1 prompt drop-in %s: unknown (needs root — inspect with sudo)\n' "$prompt_override"
    elif is_lightxdm_prompt_dropin "$prompt_override"; then
      printf 'TTY1 prompt drop-in: keep %s\n' "$prompt_override"
    else
      printf 'TTY1 prompt drop-in: keep %s (not written by lightXDM)\n' "$prompt_override"
    fi
    local legacy_override="$AUTOLOGIN_DROPIN_DIR/override.conf" drop_in="" remove_legacy=0
    if [[ -f "$legacy_override" && ! -L "$legacy_override" ]]; then
      if [[ ! -r "$legacy_override" ]]; then
        printf 'TTY1 autologin override %s: unknown (needs root — inspect with sudo)\n' "$legacy_override"
      elif is_legacy_autologin_override "$legacy_override"; then
        printf 'Would remove legacy autologin override: %s\n' "$legacy_override"
        remove_legacy=1
      fi
    fi
    for drop_in in "$AUTOLOGIN_DROPIN_DIR"/*.conf; do
      # enable-autologin.sh removes the legacy file before it scans for later ExecStart= drop-ins.
      [[ $remove_legacy -eq 1 && "$drop_in" == "$legacy_override" ]] && continue
      if [[ -f "$drop_in" ]]; then
        if [[ ! -r "$drop_in" ]]; then
          if [[ ( "$drop_in" != "$legacy_override" || -L "$drop_in" ) &&
            ( "$drop_in" != "$prompt_override" || -L "$drop_in" ) &&
            "$drop_in" != "$AUTOLOGIN_DROPIN_DIR/lightxdm-autologin.conf" ]]; then
            printf 'TTY1 autologin override %s: unknown (needs root — inspect with sudo)\n' "$drop_in"
          fi
        elif [[ "$drop_in" > "$AUTOLOGIN_DROPIN_DIR/lightxdm-autologin.conf" ]] &&
          grep -Eq '^[[:space:]]*ExecStart[[:space:]]*=' "$drop_in"; then
          printf 'Warning: %s overrides %s with a later ExecStart= setting.\n' "$drop_in" "${1:-autologin}"
        fi
      fi
    done
  fi
}

# Switch an existing lightXDM setup between password+PAM keyring unlock, the same with a preset user, and
# passwordless TTY1 autologin without modifying dotfiles, packages, shell hooks, or display managers.
run_login_mode() {
  local LC_ALL=C target_mode="$1" target_de="$2" de_specified="$3" keyring="$4" preview="${5:-0}" non_interactive="${6:-0}" no_keyring="${7:-0}" picture="${8:-}"
  if [[ $preview -eq 0 ]]; then
    check_root || return $?
  fi
  plan_install_owner 0 "$preview" || return 1
  local real_user="$DESKTOP_USER"
  if [[ -z "$real_user" || "$real_user" == -* || "$real_user" == *[!abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._-]* ]]; then
    log "ERROR: Invalid user name: $real_user"
    return 1
  fi
  log "$OWNER_NOTE"
  # shellcheck disable=SC2154  # shared_login is scoped in main and updated by plan_install_owner
  [[ $shared_login -eq 1 ]] || return 1
  check_install_choices_path "$(install_choices_file)" "$target_de" || return 1

  if [[ "$target_mode" == "autologin" ]]; then
    check_tty1_getty || return 1
    check_autologin_account "$real_user" "$MACHINE_OWNER_UID" || return 1
    if [[ ! -f "$SCRIPT_DIR/uninstall.sh" || ! -f "$SCRIPT_DIR/enable-autologin.sh" ]]; then
      log "ERROR: Missing uninstall.sh or enable-autologin.sh under $SCRIPT_DIR."
      return 1
    fi
    _login_mode_check_dropin_paths 0 1 || return 1
    if [[ -d "$PAM_KEYRING_STATE" && ! -L "$PAM_KEYRING_STATE" ]]; then
      log "ERROR: $PAM_KEYRING_STATE is a directory; expected a regular state file."
      return 1
    fi
    if [[ $preview -eq 1 ]]; then
      local gnome_out="" gnome_kept="GNOME session-type config, "
      printf 'Login mode: autologin (dry run; no files or systemd units changed)\n'
      _login_mode_print_keyring_only_preview 1 || return 1
      gnome_out="$(_login_mode_move_gnome_block "$real_user" 1)" || return 1
      [[ -z "$gnome_out" ]] || { gnome_kept=""; printf '%s\n' "$gnome_out"; }
      printf 'Note: dotfiles, packages, shell hooks, %sand display managers stay unchanged.\n' "$gnome_kept"
      printf 'TTY1 autologin: enable for %s (%s/lightxdm-autologin.conf)\n' "$real_user" "$AUTOLOGIN_DROPIN_DIR"
      preview_autologin_dropins
      preview_tty1_picture "$AUTOLOGIN_DROPIN_DIR"
      preview_disable_disk_password 1
      return 0
    fi

    authenticate_sudo "$non_interactive" "$real_user"
    _login_mode_check_dropin_paths 1 1 || return 1
    if _lm_test_path 1 -d "$PAM_KEYRING_STATE" && ! _lm_test_path 1 -L "$PAM_KEYRING_STATE"; then
      log "ERROR: $PAM_KEYRING_STATE is a directory; expected a regular state file."
      return 1
    fi
    local prior_keyring=""
    # shellcheck disable=SC2034  # scoped for read_install_choices in lib/choices.sh
    local SAVED_CHOICES_DE="" SAVED_CHOICES_NO_PACKAGES="" SAVED_CHOICES_PACKAGES="" SAVED_CHOICES_KEYRING="" SAVED_CHOICES_NO_KEYRING=""
    if read_install_choices && [[ -n "$SAVED_CHOICES_DE" && ( -z "$target_de" || "$target_de" == "$SAVED_CHOICES_DE" ) && -z "$SAVED_CHOICES_KEYRING" && -z "$SAVED_CHOICES_NO_KEYRING" ]]; then
      # Read while the record and the keyring lines are still there (installs before the record have only the lines).
      prior_keyring="$(_resolve_password_keyring_backend "$SAVED_CHOICES_DE" "" 0)"
    fi
    # Run the owner-checked writer and PAM cleanup together under the inherited machine lock.
    # shellcheck disable=SC2016  # Expand the arguments in the privileged shell.
    _login_mode_sudo_script -c '
      source "$1/uninstall.sh" && source "$1/enable-autologin.sh" &&
        change_autologin "$2" --remove-keyring
    ' bash "$SCRIPT_DIR" "$real_user" || return 1
    update_install_choices_keyring "$prior_keyring" 1 "$target_de" || return 1
    _login_mode_move_gnome_block "$real_user" 0 || return 1
    log "Login mode switched to autologin for $real_user (dotfiles, packages, shell hooks, and display managers unchanged)."
    return 0
  fi

  if [[ $de_specified -eq 1 ]]; then
    if ! is_builtin_de_id "$target_de"; then
      if ! is_valid_de_id "$target_de"; then
        log "Unsupported desktop environment: $target_de (valid ids: $(builtin_de_ids))"
        return 1
      fi
      local custom_template=""
      custom_template="$(xinitrc_template "$target_de")" || return 1
      if [[ ! -f "$custom_template" ]]; then
        log "No custom session template found for $target_de: $custom_template"
        log "Create its template first with: $(init_template_command "$(script_cmd install.sh)" "$target_de" "$custom_template")"
        return 1
      fi
    fi
  else
    target_de="$(saved_install_de)" || return 1
  fi

  local builtin_backend=""
  builtin_backend="$(builtin_de_keyring_backend "$target_de" 2>/dev/null || true)"
  if [[ -n "$keyring" && -n "$builtin_backend" ]]; then
    log "--keyring is only for custom ids; $target_de already has a keyring backend."
    return 1
  fi

  check_tty1_getty || return 1
  if [[ $preview -eq 0 ]]; then
    check_password_login_paths "$target_de" "$no_keyring" 0 || return 1
    authenticate_sudo "$non_interactive" "$real_user"
  fi
  local resolved_keyring=""
  if [[ $no_keyring -eq 0 ]]; then
    resolved_keyring="$(_resolve_password_keyring_backend "$target_de" "$keyring" "$preview")"
  elif [[ $preview -eq 0 ]]; then
    # shellcheck disable=SC2034  # scoped for read_install_choices in lib/choices.sh
    local SAVED_CHOICES_DE="" SAVED_CHOICES_NO_PACKAGES="" SAVED_CHOICES_PACKAGES="" SAVED_CHOICES_KEYRING="" SAVED_CHOICES_NO_KEYRING=""
    if read_install_choices && [[ "$target_de" == "$SAVED_CHOICES_DE" && -z "$SAVED_CHOICES_KEYRING" && -z "$SAVED_CHOICES_NO_KEYRING" ]]; then
      # Older installs record the backend only in PAM. Read it before removing the keyring lines.
      resolved_keyring="$(_resolve_password_keyring_backend "$target_de" "" 0)"
    fi
  fi
  if [[ $preview -eq 1 ]]; then
    printf 'Login mode: %s (de=%s, keyring=%s; dry run; no files or systemd units changed)\n' \
      "$target_mode" "$target_de" "${resolved_keyring:-none (--no-keyring)}"
  fi
  if [[ "$target_mode" == preset-user && -z "$picture" ]]; then
    picture=arch
    [[ $preview -eq 1 || $non_interactive -eq 1 || ! -t 0 ]] || ask_tty1_picture || return 1
  fi
  configure_password_login "$target_de" "$real_user" "$resolved_keyring" "$no_keyring" "$preview" "$picture" || return 1
  if needs_gnome_session_type "$target_de"; then
    configure_gnome_session_type "$target_de" "$real_user" "$preview" "$no_keyring" || return 1
  fi
  [[ $preview -eq 0 ]] || return 0
  update_install_choices_keyring "$resolved_keyring" "$no_keyring" "$target_de" || return 1
  local login_kind="password login"
  [[ -z "$picture" ]] || login_kind="password login with the preset user $real_user"
  if [[ $no_keyring -eq 1 ]]; then
    log "Login mode switched to $login_kind without PAM keyring unlock (--no-keyring) for $target_de (dotfiles, packages, shell hooks, and display managers unchanged)."
  else
    log "Login mode switched to $login_kind with $resolved_keyring keyring unlock for $target_de (dotfiles, packages, shell hooks, and display managers unchanged)."
  fi
}

check_password_login_paths() {
  local target_de="$1" no_keyring="$2" use_sudo="$3"
  if [[ ! -f "$SCRIPT_DIR/enable-autologin.sh" || ( $no_keyring -eq 1 && ! -f "$SCRIPT_DIR/uninstall.sh" ) ]]; then
    log "ERROR: Missing uninstall.sh or enable-autologin.sh under $SCRIPT_DIR."
    return 1
  fi
  _login_mode_check_dropin_paths "$use_sudo" 0 || return 1
  _login_mode_check_state_target "$PAM_KEYRING_STATE" "$use_sudo" || return 1
  if needs_gnome_session_type "$target_de"; then
    _login_mode_check_state_target "$GNOME_SESSION_TYPE_DEST" "$use_sudo" || return 1
  fi
}

# Check only the system destinations this install will use, after sudo authentication.
check_install_login_paths() {
  local de="$1" no_keyring="$2" install_login="$3" user="$4" keyring="${5:-}"
  case "$install_login" in
    --autologin) _login_mode_check_dropin_paths 1 1 || return 1 ;;
    --password-login) check_password_login_paths "$de" "$no_keyring" 1 || return 1 ;;
  esac
  if [[ $no_keyring -eq 0 || "$install_login" == --password-login ]]; then
    require_login_pam_file || return 1
    check_login_pam_auth 0 || return 1
    if [[ $no_keyring -eq 0 ]]; then
      check_install_pam_state_target "$PAM_KEYRING_STATE" || return 1
      # shellcheck disable=SC2034  # scoped for select_keyring_pam_rules and plan_keyring_pam_edits in lib/pam.sh
      local module auth_line session_line backend removals additions
      select_keyring_pam_rules "$de" "$keyring"
      plan_keyring_pam_edits 0 || return 1
      if [[ -n "$removals$additions" ]]; then
        check_login_pam_edit_dirs || return 1
      fi
    fi
    backup_login_pam_file --check || return 1
  fi
  configure_gnome_session_type "$de" "$user" 0 "$no_keyring" --check
}

# The PAM writers replace a symlink at the final path, but never write through a linked directory.
check_install_pam_state_target() {
  local target="$1"
  check_state_file_parents "$target" 1 || return 1
  check_install_directory "$(dirname -- "$target")" || return 1
  if _lm_test_path 1 -d "$target" && ! _lm_test_path 1 -L "$target"; then
    log "ERROR: $target is a directory; expected a regular file."
    return 1
  fi
}

# Name the TTY1 drop-ins that the switch to password login would remove, and a login command that would stop it.
preview_password_getty() {
  local LC_ALL=C
  local auto_status_out="" auto_line="" auto_needs_root=0
  local override_file="$AUTOLOGIN_DROPIN_DIR/lightxdm-autologin.conf"
  local prompt_override="$AUTOLOGIN_DROPIN_DIR/10-lightxdm-prompt.conf"
  local legacy_override="$AUTOLOGIN_DROPIN_DIR/override.conf"
  local override_broken=0 remove_legacy=0 keep_prompt=0
  local -a auto_remove_files=() auto_warnings=() auto_notes=()
  if [[ -L "$override_file" && ! -e "$override_file" ]]; then
    override_broken=1
    auto_remove_files+=("$override_file")
  elif [[ -f "$override_file" || -L "$override_file" ]]; then
    auto_remove_files+=("$override_file")
  fi
  if is_lightxdm_prompt_dropin "$prompt_override"; then
    auto_remove_files+=("$prompt_override")
  elif [[ ( -e "$prompt_override" || -L "$prompt_override" ) &&
    ! ( -f "$prompt_override" && ! -L "$prompt_override" && ! -r "$prompt_override" ) ]]; then
    keep_prompt=1
  fi
  if is_legacy_autologin_override "$legacy_override"; then
    remove_legacy=1
    auto_remove_files+=("$legacy_override")
  fi
  auto_status_out="$(env OVERRIDE_DIR="$AUTOLOGIN_DROPIN_DIR" LOGIN_FILE="$LOGIN_FILE" bash "$SCRIPT_DIR/enable-autologin.sh" --status 2>&1 || true)"
  while IFS= read -r auto_line || [[ -n "$auto_line" ]]; do
    [[ -n "$auto_line" ]] || continue
    if [[ "$auto_line" == Warning:\ * ]]; then
      # These warnings apply only while the drop-ins that --disable removes are in use.
      [[ "$auto_line" == *"PAM keyring unlock is configured"* ||
        "$auto_line" == "Warning: autologin account "* ||
        "$auto_line" == *" with a later ExecStart="* ||
        "$auto_line" == *"switch the preset user on again with: "* ||
        "$auto_line" == "Warning: $override_file still enables autologin." ]] && continue
      if [[ $remove_legacy -eq 1 && "$auto_line" == "Warning: $legacy_override still enables autologin." ]]; then
        continue
      fi
      auto_warnings+=("$auto_line")
    elif [[ "$auto_line" == Note:\ * ]] && autologin_note_needs_root "$auto_line"; then
      [[ "$auto_line" == *"cannot read $LOGIN_FILE;"* ]] || auto_notes+=("$auto_line")
      auto_needs_root=1
    fi
  done <<<"$auto_status_out"
  if [[ ${#auto_remove_files[@]} -eq 1 && $override_broken -eq 1 ]]; then
    printf 'TTY1 autologin: remove broken symlink (%s)\n' "$override_file"
  elif [[ ${#auto_remove_files[@]} -gt 0 ]]; then
    local removed_list=""
    printf -v removed_list '%s, ' "${auto_remove_files[@]}"
    if auto_line="$(dropin_preset_user "$override_file")"; then
      if tty1_login_dropin "$AUTOLOGIN_DROPIN_DIR" >/dev/null; then
        printf 'TTY1 login: remove the lightXDM preset-user drop-in (%s)\n' "${removed_list%, }"
      else
        printf 'TTY1 login: ask for the user name again, not only for the password of %s (remove %s)\n' "$auto_line" "${removed_list%, }"
      fi
    else
      printf 'TTY1 autologin: disable (%s)\n' "${removed_list%, }"
    fi
    if [[ -f "$override_file" && ! -L "$override_file" ]]; then
      printf '  (saved as %s.lightxdm-edited if you edited it)\n' "$override_file"
    fi
  elif [[ $auto_needs_root -eq 1 ]]; then
    printf 'TTY1 autologin: unknown (needs root — inspect %s live)\n' "$AUTOLOGIN_DROPIN_DIR"
  else
    printf 'TTY1 autologin: already disabled (no lightXDM drop-in)\n'
    # The live run reloads systemd before this check, so a command that waits for a reload says nothing about it.
    if [[ "$(systemctl show --property=NeedDaemonReload getty@tty1.service 2>/dev/null)" != NeedDaemonReload=yes ]]; then
      local login_check_out=""
      # shellcheck disable=SC2016  # Expand the argument in the child shell.
      login_check_out="$(env OVERRIDE_DIR="$AUTOLOGIN_DROPIN_DIR" LOGIN_FILE="$LOGIN_FILE" bash -c '
        source "$1/enable-autologin.sh" && verify_tty1_login
      ' bash "$SCRIPT_DIR" 2>&1)" ||
        printf 'TTY1 password login: the live run would stop here\n%s\n' "$login_check_out"
    fi
  fi
  if [[ $keep_prompt -eq 1 ]]; then
    printf 'TTY1 prompt drop-in: keep %s (not written by lightXDM)\n' "$prompt_override"
  fi
  local note_item=""
  for note_item in "${auto_notes[@]}"; do
    printf '%s\n' "$note_item"
  done
  local warn_item=""
  for warn_item in "${auto_warnings[@]}"; do
    printf '%s\n' "$warn_item"
  done
}

# Set the caller's picture to the answer: tux or arch.
ask_tty1_picture() {
  local reply=""
  while true; do
    printf 'Picture on TTY1:\n  1) Arch Linux logo (default)\n  2) Tux\nChoice [1-2, default 1, q to quit]: '
    if ! IFS= read -r reply || [[ "$reply" =~ ^[qQ] ]]; then
      log "Cancelled by user; no changes were made."
      return 1
    fi
    case "$reply" in
      "" | 1) picture=arch; return 0 ;;
      2) picture=tux; return 0 ;;
      *) printf 'Invalid choice (%s); enter 1-2 or q.\n' "$reply" ;;
    esac
  done
}

# Print why TTY1 does not ask for a user name and a password with systemd's usual command, or nothing if it does. A file
# that systemd has not read yet counts as well, because the next reload brings it in. So does a file of the user's own
# that sets the usual command, perhaps with other options.
unusual_tty1_login() {
  # shellcheck disable=SC2016  # Expand the argument in the child shell.
  env OVERRIDE_DIR="$AUTOLOGIN_DROPIN_DIR" LOGIN_FILE="$LOGIN_FILE" bash -c '
    source "$1/enable-autologin.sh"
    reason="$({
      verify_tty1_login || exit
      # Without a running systemd it has read the files on the disk already.
      system_is_offline ||
        [[ "$(systemctl show --property=NeedDaemonReload getty@tty1.service 2>/dev/null)" != NeedDaemonReload=yes ]] ||
        SYSTEMD_RUN_DIR=/nonexistent verify_tty1_login
    } 2>&1)" || :
    if [[ -z "$reason" ]]; then
      # Look below /run, too, when systemd runs. The last folder is the one of the packages.
      system_is_offline || SYSTEMD_RUN_DIR=/nonexistent
      # A file that only root can read stays out of this.
      file="$(show_tty1_unit_on_disk --source 2>/dev/null)" || :
      packaged="${SYSTEMD_UNIT_DIRS:-$2}"
      [[ -z "$file" || "$file" == "${packaged##*:}"/* ]] || reason="Note: ExecStart is set in $file"
    fi
    echo "$reason"
  ' bash "$SCRIPT_DIR" "$SYSTEMD_DEFAULT_UNIT_DIRS" 2>&1 || true
}

# Set install_main's tty1_plan for a command that names no login. A computer that this run sets up gets the picture, or
# keeps a login that is not the usual one (own, with the reason in tty1_reason). One that is set up already is asked
# (ask). Empty leaves TTY1 as it is.
# shellcheck disable=SC2034,SC2154  # install_main's locals
plan_tty1_login() {
  tty1_plan=""
  [[ -z "$install_login" && $pam_only -eq 0 && "${UPDATE_RUN:-0}" != 1 && $((shared_login + claim_pending)) -gt 0 ]] || return 0
  tty1_reason="$(unusual_tty1_login)"
  # The run that stopped had come this far.
  [[ "$tty1_reason" != "Note: "*" asks only for the password of $real_user." ]] || return 0
  if [[ $claim_owner -eq 1 || $claim_pending -eq 1 ]] || first_install_stopped; then
    tty1_plan=picture
    [[ -z "$tty1_reason" ]] || tty1_plan=own
  elif [[ -z "$tty1_reason" ]]; then
    tty1_plan=ask
  fi
}

# Ask the owner of a finished setup whether TTY1 shows the picture. Without a terminal, or without an answer, it stays.
# shellcheck disable=SC2154  # install_main's locals
ask_tty1_login() {
  local reply=""
  [[ "$tty1_plan" == ask ]] || return 0
  tty1_plan=""
  [[ $non_interactive -eq 0 && -t 0 && -t 2 ]] || return 0
  while true; do
    IFS= read -r -p "TTY1 asks for a user name and a password. Show the Arch Linux logo there and ask only for the password of $real_user? Other accounts then log in on Ctrl+Alt+F2. [Y/n]: " reply || { echo >&2; return 0; }
    case "$reply" in
      "" | y | Y | yes | YES) tty1_plan=picture; return 0 ;;
      n | N | no | NO) return 0 ;;
      *) printf 'Please enter y or n.\n' >&2 ;;
    esac
  done
}

preview_preset_user() {
  local user="$1" picture="$2" issue="${MACHINE_OWNER_FILE%/*}/tty1.issue" start="${MACHINE_OWNER_FILE%/*}/tty1-login"
  printf 'TTY1 login: ask only for the password of %s, picture %s (%s)\n' "$user" "$picture" "$AUTOLOGIN_DROPIN_DIR/lightxdm-autologin.conf"
  preview_autologin_dropins "the preset user"
  [[ ! -e "$issue" ]] || printf 'TTY1 picture: keep %s if you edited it\n' "$issue"
  [[ ! -e "$start" ]] || printf 'TTY1 start script: replace %s (saved as %s.lightxdm-edited if you edited it)\n' "$start" "$start"
}

# Remove managed autologin, or preset the user name under picture $6, and verify the loaded getty before changing keyring PAM.
configure_password_login() {
  local LC_ALL=C target_de="$1" real_user="$2" keyring="$3" no_keyring="$4" preview="$5" picture="${6:-}"
  if [[ $preview -eq 1 ]]; then
    check_password_login_paths "$target_de" "$no_keyring" 0 || return 1
    if [[ -n "$picture" ]]; then
      preview_preset_user "$real_user" "$picture"
    else
      preview_password_getty
      preview_tty1_picture "$AUTOLOGIN_DROPIN_DIR"
      preview_disable_disk_password 1
    fi
    if [[ $no_keyring -eq 1 ]]; then
      printf 'PAM keyring: skipped (--no-keyring)\n'
      local LOGIN_PATH_STATE="" LOGIN_PATH_REASON=""
      inspect_login_pam_path 1
      if [[ "$LOGIN_PATH_STATE" == "invalid" ]]; then
        log "ERROR: $LOGIN_PATH_REASON; lightXDM will not create it."
        return 1
      elif [[ "$LOGIN_PATH_STATE" == "missing" ]]; then
        log "ERROR: $LOGIN_FILE is missing; lightXDM will not create it."
        return 1
      elif [[ "$LOGIN_PATH_STATE" == "ok" ]]; then
        local auth_preview=""
        if ! auth_preview="$(check_login_pam_auth 1)"; then
          printf 'PAM authentication: %s\n%s\n' "$LOGIN_FILE" "$auth_preview"
          return 0
        fi
      fi
      _login_mode_print_keyring_only_preview "$([[ -n "$picture" ]] || echo 1)" || return 1
    else
      configure_pam "$target_de" 1 "$keyring" 0 || return 1
    fi
    return 0
  fi

  require_login_pam_file || return 1
  check_login_pam_auth 0 || return 1
  if [[ $no_keyring -eq 0 ]]; then
    ensure_safe_state_dir "$PAM_KEYRING_STATE" 0 || return 1
  fi
  if needs_gnome_session_type "$target_de"; then
    ensure_safe_state_dir "$GNOME_SESSION_TYPE_DEST" 0 || return 1
    local login_check_txt=""
    login_check_txt="$(read_pam_file "$LOGIN_FILE" 0)" || return 1
    # shellcheck disable=SC2034  # scoped for inspect_gnome_pam_status in lib/status.sh
    local GNOME_PAM_STATUS_ID="" GNOME_PAM_STATUS_MSG="" GNOME_PAM_REQUIRED=0
    inspect_gnome_pam_status "$login_check_txt" "$real_user" "$target_de"
    if [[ "$GNOME_PAM_STATUS_ID" == "edited-block" ]]; then
      log "ERROR: Edited lightXDM GNOME block in $LOGIN_FILE; remove lightXDM's GNOME lines by hand or restore ${LOGIN_FILE}.lightxdm.bak."
      return 1
    elif [[ "$GNOME_PAM_STATUS_ID" == "not-regular" || "$GNOME_PAM_STATUS_ID" == "symlink-ignored" ]]; then
      log "ERROR: $GNOME_PAM_STATUS_MSG"
      return 1
    fi
  fi
  check_password_login_paths "$target_de" "$no_keyring" 1 || return 1
  if [[ $no_keyring -eq 0 ]]; then
    backup_login_pam_file --check || return 1
    # shellcheck disable=SC2034  # scoped for select_keyring_pam_rules and plan_keyring_pam_edits in lib/pam.sh
    local module auth_line session_line backend removals additions
    select_keyring_pam_rules "$target_de" "$keyring"
    plan_keyring_pam_edits 0 || return 1
    if [[ -n "$removals$additions" ]]; then
      check_login_pam_edit_dirs || return 1
    fi
  fi
  local getty_args=(--disable --require-password)
  [[ -z "$picture" ]] || getty_args=(--preset-user "$real_user" --picture "$picture")
  _login_mode_sudo_script "$SCRIPT_DIR/enable-autologin.sh" "${getty_args[@]}" || return 1
  if [[ $no_keyring -eq 1 ]]; then
    _login_mode_keyring_only
  else
    configure_pam "$target_de" 0 "$keyring" 0
  fi
}
