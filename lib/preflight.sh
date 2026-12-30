#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2025-2026 Eser KUBALI
# SPDX-License-Identifier: GPL-3.0-or-later
# lib/preflight.sh: Pre-install readiness checks

# Run pre-install onboarding readiness checks cleanly without sudo or side effects
run_preflight() {
  local detected_des=()
  local _CUSTOM_SESSION_ENTRIES=() _CUSTOM_SESSION_TYPES=() _CUSTOM_SESSION_NAMES=() _CUSTOM_SESSION_LABELS=()
  local _PREFLIGHT_DM_AUTOLOGIN_DM="" _PREFLIGHT_DM_AUTOLOGIN_USER=""
  local _PREFLIGHT_DM_SESSION_DM="" _PREFLIGHT_DM_SESSION_ID="" _PREFLIGHT_DM_SESSION_ENTRY=""
  run_preflight_checks "$@"
}

# Fill the caller's detected_des, _CUSTOM_SESSION_*, _PREFLIGHT_DM_AUTOLOGIN_* and _PREFLIGHT_DM_SESSION_* state during preflight for reuse by the guided menu.
run_preflight_checks() {
  local json_mode=0
  [[ "${1:-}" == "--json" ]] && json_mode=1
  _DIAG_CHECKS=()
  _PREFLIGHT_DM_AUTOLOGIN_DM=""
  _PREFLIGHT_DM_AUTOLOGIN_USER=""
  _PREFLIGHT_DM_SESSION_DM=""
  _PREFLIGHT_DM_SESSION_ID=""
  _PREFLIGHT_DM_SESSION_ENTRY=""

  local blockers=0 warnings=0 diag_msg="" install_cmd=""
  install_cmd="$(script_cmd install.sh)"
  local current_user
  current_user="$(desktop_user)" || current_user=""

  if [[ $EUID -eq 0 ]]; then
    diag_record_check "$json_mode" "User/sudo" "fail" "running as root; run as a regular user, not root or sudo"
    blockers=$((blockers + 1))
  elif ! command -v sudo >/dev/null 2>&1; then
    diag_record_check "$json_mode" "User/sudo" "fail" "sudo not found; install as root: su -c 'pacman -S sudo'"
    blockers=$((blockers + 1))
  else
    local groups_out="" group_note=""
    groups_out="$(id -nG 2>/dev/null || true)"
    if [[ -n "$groups_out" && " $groups_out " != *" wheel "* ]]; then
      group_note="; not in wheel; sudo must be granted another way"
    fi
    printf -v diag_msg '%s, sudo available%s' "${current_user:-regular user}" "$group_note"
    diag_record_check "$json_mode" "User/sudo" "ok" "$diag_msg"
  fi
  # The writers' verdict: an unset or non-directory HOME, or a home link root alone does not control.
  local home_reason="" home_wait=""
  if ! home_reason="$(check_home_dir_safe 2>&1)"; then
    diag_record_check "$json_mode" "Home directory" "fail" "${home_reason#=> Refusing unsafe home directory: }"
    blockers=$((blockers + 1))
    # --update and --setup-shell refuse that same home, so a hint naming one applies only after it is fixed.
    home_wait=" once the Home directory check passes"
  fi

  local have_pacman=0 have_systemctl=0 missing_tools=()
  if command -v pacman >/dev/null 2>&1; then
    have_pacman=1
  else
    missing_tools+=("pacman")
  fi
  if command -v systemctl >/dev/null 2>&1; then
    have_systemctl=1
  else
    missing_tools+=("systemctl")
  fi
  if [[ ${#missing_tools[@]} -eq 0 ]]; then
    diag_record_check "$json_mode" "System tools" "ok" "pacman, systemctl"
  else
    printf -v diag_msg 'missing: %s' "${missing_tools[*]}"
    diag_record_check "$json_mode" "System tools" "fail" "$diag_msg"
    blockers=$((blockers + 1))
  fi

  local pacman_db_dir="${PACMAN_DB_DIR:-/var/lib/pacman}"
  if [[ $have_pacman -eq 1 ]]; then
    if [[ -e "$pacman_db_dir/db.lck" ]]; then
      printf -v diag_msg "%s/db.lck exists (pacman busy or stale lock) — wait for pacman or remove lock, then run: sudo pacman -Syu" "$pacman_db_dir"
      diag_record_check "$json_mode" "Pacman lock" "warn" "$diag_msg"
      warnings=$((warnings + 1))
    fi

    local -a sync_dbs=()
    local db_f
    for db_f in "$pacman_db_dir/sync/"*.db; do
      [[ -f "$db_f" ]] && sync_dbs+=("$db_f")
    done
    if [[ ${#sync_dbs[@]} -eq 0 ]]; then
      printf -v diag_msg "sync database missing in %s/sync — run: sudo pacman -Syu" "$pacman_db_dir"
      diag_record_check "$json_mode" "Pacman sync database" "warn" "$diag_msg"
      warnings=$((warnings + 1))
    elif pacman_sync_db_stale "$pacman_db_dir"; then
      printf -v diag_msg "sync database in %s/sync is older than 7 days — run: sudo pacman -Syu" "$pacman_db_dir"
      diag_record_check "$json_mode" "Pacman sync database" "warn" "$diag_msg"
      warnings=$((warnings + 1))
    fi
  fi

  local choices_file="" existing_de="" existing_no_keyring=0 choices_readable=0 choices_parent_rc=0
  # shellcheck disable=SC2034  # scoped for read_install_choices in lib/choices.sh
  local SAVED_CHOICES_DE="" SAVED_CHOICES_NO_PACKAGES="" SAVED_CHOICES_PACKAGES="" SAVED_CHOICES_KEYRING="" SAVED_CHOICES_NO_KEYRING=""
  choices_file="$(install_choices_file)"
  state_path_is_safe "$choices_file" || choices_parent_rc=$?
  if read_install_choices "$choices_file"; then
    choices_readable=1
    existing_de="$SAVED_CHOICES_DE"
    [[ "$SAVED_CHOICES_NO_KEYRING" != 1 ]] || existing_no_keyring=1
  fi
  local pending_other_de="" pending_first_de="" pending_cmd="" saved_cmd=""
  # shellcheck disable=SC2034  # scoped for read_install_pending in lib/choices.sh
  local INSTALL_PENDING_DE="" INSTALL_PENDING_UPDATE="" INSTALL_PENDING_STARTED=""
  if read_install_pending &&
    [[ "$INSTALL_PENDING_UPDATE" == 0 && -n "$INSTALL_PENDING_DE" && "$INSTALL_PENDING_DE" != "$existing_de" ]]; then
    pending_cmd="$(install_de_command "$install_cmd" "$INSTALL_PENDING_DE")"
    if [[ -n "$existing_de" ]]; then
      pending_other_de="$INSTALL_PENDING_DE"
      saved_cmd="$(saved_install_command "$install_cmd" "$existing_de")"
    else
      pending_first_de="$INSTALL_PENDING_DE"
    fi
  fi
  # The installer's verdict on the state path (install_main refuses the same paths). Under a failing home the
  # walk-up would climb out of it to a parent such as /home, which the Home directory check covers.
  local choices_reason="" choices_path_ok=1
  if [[ -z "$home_wait" ]] && ! choices_reason="$(check_install_choices_path "$choices_file" 2>&1)"; then
    choices_path_ok=0
    diag_record_check "$json_mode" "State directory" "fail" "${choices_reason#=> }"
    blockers=$((blockers + 1))
  fi

  local _CUSTOM_SESSION_NO_STARTX=""
  collect_ready_custom_sessions

  # Preview without changing main's cached ownership plan. PAM and packages depend on the same scope.
  # shellcheck disable=SC2034  # scoped for plan_install_owner and inspect_machine_owner
  local DESKTOP_USER="$current_user" install_uid="" shared_login=1 claim_pending=0 MACHINE_OWNER_UID="" OWNER_NOTE=""
  local enabled_dms=() claim_owner=0
  if [[ -n "$current_user" && $EUID -ne 0 ]]; then
    plan_install_owner 1 1 || shared_login=1
  fi
  if [[ $shared_login -eq 1 ]]; then
    local LOGIN_PATH_STATE="" LOGIN_PATH_REASON="" login_problem=""
    inspect_login_pam_path 1
    case "$LOGIN_PATH_STATE" in
      missing) login_problem="$LOGIN_FILE is missing" ;;
      invalid) login_problem="$LOGIN_PATH_REASON" ;;
      ok)
        if ! login_problem="$(pam_auth_stack_problem 2>/dev/null <"$LOGIN_FILE")"; then
          login_problem=""
          LOGIN_PATH_STATE="needs-root"
        elif [[ -n "$login_problem" ]]; then
          login_problem="$LOGIN_FILE is $login_problem"
        fi
        ;;
    esac
    if [[ -n "$login_problem" ]]; then
      diag_record_check "$json_mode" "PAM login" "fail" "$login_problem (installation would stop)"
      blockers=$((blockers + 1))
    elif [[ "$LOGIN_PATH_STATE" == needs-root ]]; then
      diag_record_check "$json_mode" "PAM login" "warn" "$LOGIN_FILE: unknown (needs root)"
      warnings=$((warnings + 1))
    fi
  fi
  if [[ $have_systemctl -eq 1 ]]; then
    if [[ $shared_login -eq 1 ]]; then
      diag_tty1_getty "$json_mode" || blockers=$((blockers + 1))
    else
      local getty_state=""
      if tty1_getty_ready getty_state diag_msg; then
        diag_record_check "$json_mode" "getty@tty1.service" "ok" "$getty_state"
      else
        diag_record_check "$json_mode" "getty@tty1.service" "warn" "$getty_state — TTY1 login may be unavailable after reboot"
        warnings=$((warnings + 1))
      fi
    fi

    if [[ -n "$current_user" ]] && command -v homectl >/dev/null 2>&1 && homectl inspect "$current_user" >/dev/null 2>&1; then
      printf -v diag_msg "account '%s' is managed by systemd-homed; its home may not unlock with passwordless autologin" "$current_user"
      diag_record_check "$json_mode" "systemd-homed" "warn" "$diag_msg"
      warnings=$((warnings + 1))
    fi

    if check_active_autologin_dropin diag_msg; then
      if [[ $shared_login -eq 0 ]]; then
        # The note names the owner's commands; its source, --status, starts with whose login a lightXDM drop-in enables.
        diag_msg="$(export OVERRIDE_DIR="$AUTOLOGIN_DROPIN_DIR" LOGIN_FILE; "${BASH:-/bin/bash}" "$SCRIPT_DIR/enable-autologin.sh" --status 2>/dev/null || true)"
        diag_msg="${diag_msg%%$'\n'*}"
        [[ "$diag_msg" == "enabled for "* ]] || diag_msg="enabled"
        diag_msg+=". This install leaves it as it is; only the machine login owner can change it."
        diag_record_check "$json_mode" "TTY1 autologin" "info" "$diag_msg" "$diag_msg"
      elif [[ $existing_no_keyring -eq 1 ]] || { [[ -n "$existing_de" ]] && keyring_unlock_removed; }; then
        diag_record_check "$json_mode" "TTY1 autologin" "info" "$diag_msg" "$diag_msg"
      else
        diag_record_check "$json_mode" "TTY1 autologin" "warn" "$diag_msg"
        warnings=$((warnings + 1))
      fi
    fi

    local dm_issue="" dm_fix="" dm_unit_fix=""
    mapfile -t enabled_dms < <(detect_enabled_dms)
    if display_manager_unit_file dm_issue dm_unit_fix; then
      dm_fix="$dm_unit_fix"
    else
      display_manager_losses dm_issue "${enabled_dms[@]}"
      if [[ -z "$dm_issue" && ${#enabled_dms[@]} -gt 0 ]]; then
        dm_record_handover_issue dm_issue dm_fix || true
      fi
    fi

    if [[ $shared_login -eq 0 ]]; then
      diag_msg="none enabled"
      [[ ${#enabled_dms[@]} -eq 0 ]] || diag_msg="${enabled_dms[*]} enabled"
      diag_msg+=". This install changes home files only and leaves shared login settings unchanged."
      [[ -z "$dm_issue" ]] || diag_msg+=" A handover would fail because $dm_issue."
      diag_record_check "$json_mode" "Display managers" "info" "$diag_msg" "$diag_msg"
    elif [[ -n "$dm_issue" ]]; then
      diag_record_check "$json_mode" "Display managers" "fail" "$dm_issue${dm_fix:+ — $dm_fix}"
      blockers=$((blockers + 1))
    elif [[ ${#enabled_dms[@]} -gt 0 ]]; then
      printf -v diag_msg '%s enabled (install will disable cleanly; uninstall restores)' "${enabled_dms[*]}"
      diag_record_check "$json_mode" "Display managers" "info" "$diag_msg" "$diag_msg"
    else
      diag_record_check "$json_mode" "Display managers" "ok" "none enabled"
    fi

    if [[ ${#enabled_dms[@]} -gt 0 ]]; then
      local enabled_dm dm_auto_user="" dm_sess_id="" dm_sess_entry=""
      for enabled_dm in "${enabled_dms[@]}"; do
        if [[ -z "$_PREFLIGHT_DM_AUTOLOGIN_DM" && -n "$current_user" ]] &&
          dm_autologin_user "$enabled_dm" dm_auto_user && [[ "$dm_auto_user" == "$current_user" ]]; then
          _PREFLIGHT_DM_AUTOLOGIN_DM="$enabled_dm"
          _PREFLIGHT_DM_AUTOLOGIN_USER="$dm_auto_user"
          diag_msg="$enabled_dm logs $dm_auto_user in without a password"
          if [[ $shared_login -eq 1 ]]; then
            diag_msg+="; to keep that on TTY1: $install_cmd --de <id> --no-keyring --autologin (the keyring will not unlock by itself); the default password login unlocks it"
          else
            diag_msg+=". TTY1 login stays unchanged."
          fi
          diag_record_check "$json_mode" "Display manager autologin" "info" "$diag_msg" "$diag_msg"
        fi
        if [[ -z "$_PREFLIGHT_DM_SESSION_DM" ]] && dm_default_session "$enabled_dm" dm_sess_id dm_sess_entry; then
          _PREFLIGHT_DM_SESSION_DM="$enabled_dm"
          _PREFLIGHT_DM_SESSION_ID="$dm_sess_id"
          _PREFLIGHT_DM_SESSION_ENTRY="$dm_sess_entry"
        fi
        if [[ ( -n "$_PREFLIGHT_DM_AUTOLOGIN_DM" || -z "$current_user" ) && -n "$_PREFLIGHT_DM_SESSION_DM" ]]; then
          break
        fi
      done
    fi
  else
    diag_record_check "$json_mode" "getty@tty1.service" "skipped" "systemctl unavailable"
  fi

  diag_system_locale "$json_mode" || warnings=$((warnings + 1))

  diag_kernel_modules "$json_mode" || warnings=$((warnings + 1))

  if [[ -n "${WAYLAND_DISPLAY:-}" || -n "${DISPLAY:-}" ]]; then
    printf -v diag_msg 'graphical (%s — safe to install; current session will stay running)' "${WAYLAND_DISPLAY:-$DISPLAY}"
    diag_record_check "$json_mode" "Current session" "info" "$diag_msg" "$diag_msg"
  else
    diag_record_check "$json_mode" "Current session" "info" "TTY/non-graphical" "TTY/non-graphical"
  fi

  local SHELL_HOOK_STATUS_LOGIN_SHELL="" SHELL_HOOK_STATUS_KIND="" SHELL_HOOK_STATUS_PATH=""
  # shellcheck disable=SC2034  # scoped for inspect_shell_hook_status in lib/status.sh
  local SHELL_HOOK_STATUS_DISPLAY="" SHELL_HOOK_STATUS_STATE="" SHELL_HOOK_STATUS_TEXT=""
  inspect_shell_hook_status
  local login_shell="$SHELL_HOOK_STATUS_LOGIN_SHELL"
  local hook_kind="$SHELL_HOOK_STATUS_KIND" hook_display="$SHELL_HOOK_STATUS_DISPLAY"
  case "$hook_kind" in
    unknown)
      printf -v diag_msg 'non-bash users see: %s --setup-shell <zsh|fish>%s (or: %s --shell-snippet <zsh|fish>)' "$install_cmd" "$home_wait" "$install_cmd"
      diag_record_check "$json_mode" "Login shell" "unknown" "$diag_msg"
      ;;
    bash)
      printf -v diag_msg '%s — reads ~/.bash_profile' "$login_shell"
      diag_record_check "$json_mode" "Login shell" "ok" "$diag_msg"
      ;;
    zsh | fish)
      local hook_env_name="ZDOTDIR" hook_env_val="${ZDOTDIR:-}"
      if [[ "$hook_kind" == "fish" ]]; then
        hook_env_name="XDG_CONFIG_HOME"
        hook_env_val="${XDG_CONFIG_HOME:-}"
      elif diag_msg="$(unseen_zdotdir_note)"; then
        SHELL_HOOK_STATUS_STATE="unseen-zdotdir"
      fi
      case "$SHELL_HOOK_STATUS_STATE" in
        unseen-zdotdir)
          diag_record_check "$json_mode" "Login shell" "warn" "$login_shell — $diag_msg$home_wait"
          warnings=$((warnings + 1))
          ;;
        outside-home)
          printf -v diag_msg '%s uses %s (%s) outside HOME — move %s inside HOME to manage or detect automatically' "$login_shell" "$hook_env_name" "$hook_env_val" "$hook_env_name"
          diag_record_check "$json_mode" "Login shell" "warn" "$diag_msg"
          warnings=$((warnings + 1))
          ;;
        custom)
          printf -v diag_msg '%s — TTY1 hook present in %s' "$login_shell" "$hook_display"
          diag_record_check "$json_mode" "Login shell" "ok" "$diag_msg"
          ;;
        managed)
          if managed_shell_hook_is_current "$hook_kind" "$SHELL_HOOK_STATUS_PATH"; then
            printf -v diag_msg '%s — TTY1 hook present in %s' "$login_shell" "$hook_display"
            diag_record_check "$json_mode" "Login shell" "ok" "$diag_msg"
          else
            printf -v diag_msg '%s — managed TTY1 hook in %s is outdated — update with: %s --setup-shell %s%s' \
              "$login_shell" "$hook_display" "$install_cmd" "$hook_kind" "$home_wait"
            diag_record_check "$json_mode" "Login shell" "warn" "$diag_msg"
            warnings=$((warnings + 1))
          fi
          ;;
        missing | missing-trigger)
          if validate_setup_shell "$hook_kind" 0 >/dev/null 2>&1; then
            printf -v diag_msg '%s does not read ~/.bash_profile — run: %s --setup-shell %s%s (or: %s --shell-snippet %s >> %s)' \
              "$login_shell" "$install_cmd" "$hook_kind" "$home_wait" "$install_cmd" "$hook_kind" "$hook_display"
          else
            printf -v diag_msg '%s does not read ~/.bash_profile and %s cannot be auto-configured (symlink, permissions, or incomplete markers) — inspect %s and add snippet via: %s --shell-snippet %s' \
              "$login_shell" "$hook_display" "$hook_display" "$install_cmd" "$hook_kind"
          fi
          diag_record_check "$json_mode" "Login shell" "warn" "$diag_msg"
          warnings=$((warnings + 1))
          ;;
        ambiguous)
          printf -v diag_msg '%s — ambiguous TTY1 trigger in %s — remove your own TTY1 start block there, or move your own code that names startx (such as a function) to another file, then run: %s --setup-shell %s%s' \
            "$login_shell" "$hook_display" "$install_cmd" "$hook_kind" "$home_wait"
          diag_record_check "$json_mode" "Login shell" "warn" "$diag_msg"
          warnings=$((warnings + 1))
          ;;
        *)
          printf -v diag_msg '%s does not read ~/.bash_profile and %s cannot be auto-configured (%s) — inspect %s and add snippet via: %s --shell-snippet %s' \
            "$login_shell" "$hook_display" "$SHELL_HOOK_STATUS_STATE" "$hook_display" "$install_cmd" "$hook_kind"
          diag_record_check "$json_mode" "Login shell" "warn" "$diag_msg"
          warnings=$((warnings + 1))
          ;;
      esac
      ;;
    unsupported)
      printf -v diag_msg '%s does not read ~/.bash_profile — add TTY1 auto-start block per "Other login shells" in %s' "$login_shell" "$(doc_path startx-autologin.md)"
      diag_record_check "$json_mode" "Login shell" "warn" "$diag_msg"
      warnings=$((warnings + 1))
      ;;
  esac

  local first_install="" hook_flag=""
  hook_flag="$(missing_hook_option)"
  if [[ -n "$pending_other_de" ]]; then
    printf -v diag_msg 'an install for de=%s did not finish (saved: de=%s) — finish: %s --dry-run %s, or keep de=%s: %s --dry-run%s' \
      "$pending_other_de" "$existing_de" "$pending_cmd" "$PENDING_OPTIONS_NOTE" "$existing_de" "$saved_cmd" "$home_wait"
    diag_record_check "$json_mode" "Existing setup" "info" "$diag_msg" "$diag_msg"
  elif [[ -n "$existing_de" && $claim_owner -eq 1 ]]; then
    first_install="$(saved_install_command "$install_cmd" "$existing_de") --dry-run$hook_flag"
    printf -v diag_msg 'recorded for %s, but login on this computer is not set up for lightXDM — run %s%s' \
      "$existing_de" "$first_install" "$home_wait"
    diag_record_check "$json_mode" "Existing setup" "info" "$diag_msg" "$diag_msg"
  elif [[ -n "$existing_de" ]]; then
    printf -v diag_msg 'recorded for %s — run: %s --dry-run%s (or %s --status / --doctor)' \
      "$existing_de" "$(script_cmd install.sh --update)" "$home_wait" "$install_cmd"
    diag_record_check "$json_mode" "Existing setup" "info" "$diag_msg" "$diag_msg"
  elif [[ $choices_path_ok -eq 1 && -n "$pending_first_de" &&
    ( $choices_readable -eq 1 || ( $choices_parent_rc -ne 1 && ! -L "$choices_file" && ! -e "$choices_file" ) ) ]]; then
    printf -v diag_msg 'an install for de=%s did not finish — finish: %s --dry-run %s%s' \
      "$pending_first_de" "$pending_cmd" "$PENDING_OPTIONS_NOTE" "$home_wait"
    diag_record_check "$json_mode" "Existing setup" "info" "$diag_msg" "$diag_msg"
  elif [[ $choices_readable -eq 1 ]]; then
    printf -v diag_msg 'choices file present at %s — inspect with: %s --status' "$choices_file" "$install_cmd"
    diag_record_check "$json_mode" "Existing setup" "info" "$diag_msg" "$diag_msg"
  elif [[ $choices_path_ok -eq 0 ]]; then
    : # The State directory check above names the path at fault.
  elif [[ $choices_parent_rc -eq 1 || -L "$choices_file" ]]; then
    printf -v diag_msg 'symlink ignored at %s — inspect with: %s --status' "$choices_file" "$install_cmd"
    diag_record_check "$json_mode" "Existing setup" "info" "$diag_msg" "$diag_msg"
  elif [[ -e "$choices_file" ]]; then
    printf -v diag_msg 'choices file unreadable at %s — inspect with: %s --status' "$choices_file" "$install_cmd"
    diag_record_check "$json_mode" "Existing setup" "info" "$diag_msg" "$diag_msg"
  fi

  local custom_session_entries=() custom_session_labels=() first_custom_type="" first_custom_entry=""
  if [[ ${#_CUSTOM_SESSION_ENTRIES[@]} -gt 0 ]]; then
    custom_session_entries=("${_CUSTOM_SESSION_ENTRIES[@]}")
    custom_session_labels=("${_CUSTOM_SESSION_LABELS[@]}")
    first_custom_entry="${_CUSTOM_SESSION_ENTRIES[0]}"
    first_custom_type="${_CUSTOM_SESSION_TYPES[0]}"
  fi

  local custom_summary="" ci=0 dm_session_matched=0 dm_custom_type=""
  for ((ci = 0; ci < ${#custom_session_labels[@]}; ci++)); do
    [[ $ci -eq 0 ]] || custom_summary+=", "
    custom_summary+="${custom_session_labels[$ci]}"
  done
  if [[ -n "$_PREFLIGHT_DM_SESSION_ENTRY" ]]; then
    for ((ci = 0; ci < ${#_CUSTOM_SESSION_ENTRIES[@]}; ci++)); do
      if [[ "${_CUSTOM_SESSION_ENTRIES[$ci]}" == "$_PREFLIGHT_DM_SESSION_ENTRY" ]]; then
        first_custom_entry="${_CUSTOM_SESSION_ENTRIES[$ci]}"
        first_custom_type="${_CUSTOM_SESSION_TYPES[$ci]}"
        dm_custom_type="$first_custom_type"
        dm_session_matched=1
        break
      fi
    done
  fi

  local detected_raw="" first_de="" next_step="" existing_next
  existing_next="$(script_cmd install.sh --update) --dry-run"
  if [[ -n "$pending_other_de" ]]; then
    existing_next="$pending_cmd --dry-run$hook_flag"
  elif [[ -n "$first_install" ]]; then
    existing_next="$first_install"
  fi
  if [[ $have_pacman -eq 1 ]]; then
    detected_raw="$(detect_de 2>/dev/null || true)"
    if [[ -n "$detected_raw" && "$detected_raw" != "unknown" ]]; then
      mapfile -t detected_des <<<"$detected_raw"
      first_de="${detected_des[0]}"
      if [[ -n "$_PREFLIGHT_DM_SESSION_DM" && -z "$_PREFLIGHT_DM_SESSION_ENTRY" &&
        " ${detected_des[*]} " == *" $_PREFLIGHT_DM_SESSION_ID "* ]]; then
        first_de="$_PREFLIGHT_DM_SESSION_ID"
        dm_session_matched=1
      fi
      diag_record_check "$json_mode" "Detected desktop(s)" "info" "${detected_des[*]}" "${detected_des[*]}"
      if [[ " ${detected_des[*]} " == *" gnome "* ]]; then
        diag_msg="GNOME cannot lock the screen without GDM (see $(doc_path installation.md))"
        diag_record_check "$json_mode" "GNOME note" "info" "$diag_msg" "$diag_msg"
      fi
      if [[ $blockers -eq 0 ]]; then
        if [[ $dm_session_matched -eq 1 && -n "$_PREFLIGHT_DM_SESSION_ENTRY" ]]; then
          local dm_wayland_flag=""
          if [[ "$dm_custom_type" == wayland ]]; then
            dm_wayland_flag=" --wayland"
          fi
          if [[ -n "$existing_de" ]]; then
            printf -v next_step '%s   (or %s --install-session %q%s --dry-run%s)' \
              "$existing_next" "$install_cmd" "$first_custom_entry" "$dm_wayland_flag" "$hook_flag"
          else
            printf -v next_step '%s --install-session %q%s --dry-run%s   (or %s --list-sessions, or %s)' \
              "$install_cmd" "$first_custom_entry" "$dm_wayland_flag" "$hook_flag" "$install_cmd" "$install_cmd"
          fi
        elif [[ -n "$existing_de" ]]; then
          if [[ -n "$pending_other_de" && "$first_de" == "$pending_other_de" ]]; then
            printf -v next_step '%s   (or %s --dry-run%s)' "$existing_next" "$saved_cmd" "$hook_flag"
          elif [[ -n "$first_install" && "$first_de" == "$existing_de" ]]; then
            next_step="$existing_next"
          else
            printf -v next_step '%s   (or %s --dry-run --de %s%s)' \
              "$existing_next" "$install_cmd" "$first_de" "$hook_flag"
          fi
        else
          printf -v next_step '%s --dry-run --de %s%s   (or %s)' "$install_cmd" "$first_de" "$hook_flag" "$install_cmd"
        fi
      fi
    else
      diag_record_check "$json_mode" "Detected desktop(s)" "info" "none installed" "none installed"
      if [[ $blockers -eq 0 ]]; then
        if [[ -n "$existing_de" ]]; then
          printf -v next_step '%s   (or %s --list-sessions)' "$existing_next" "$install_cmd"
        elif [[ -n "$first_custom_entry" ]]; then
          local custom_wayland_flag=""
          [[ "$first_custom_type" == wayland ]] && custom_wayland_flag=" --wayland"
          printf -v next_step '%s --install-session %q%s --dry-run%s   (or %s --list-sessions, or %s)' \
            "$install_cmd" "$first_custom_entry" "$custom_wayland_flag" "$hook_flag" "$install_cmd" "$install_cmd"
        elif [[ -n "$hook_flag" ]]; then
          printf -v next_step '%s --list-sessions   (or %s --de <id>%s)' "$install_cmd" "$install_cmd" "$hook_flag"
        else
          printf -v next_step '%s --list-sessions   (or %s to pick a desktop)' "$install_cmd" "$install_cmd"
        fi
      fi
    fi
    [[ -n "$custom_summary" ]] && diag_record_check "$json_mode" "Detected custom session(s)" "info" "$custom_summary" "$custom_summary"
  else
    [[ -n "$custom_summary" ]] && diag_record_check "$json_mode" "Detected custom session(s)" "info" "$custom_summary" "$custom_summary"
    diag_record_check "$json_mode" "Detected desktop(s)" "skipped" "pacman unavailable"
  fi
  if [[ -n "$_CUSTOM_SESSION_NO_STARTX" ]]; then
    diag_msg="$_CUSTOM_SESSION_NO_STARTX installed, but startx needs xorg-xinit and xorg-server first — run: sudo pacman -S --needed xorg-xinit xorg-server"
    diag_record_check "$json_mode" "X11 session(s) not ready" "info" "$diag_msg" "$diag_msg"
  fi

  # A home-only install skips packages. Check the X11 desktop that the commands above would install; it blocks only
  # when this account has no Wayland desktop to choose instead.
  local home_de="${pending_other_de:-${existing_de:-${pending_first_de:-$first_de}}}" other_de wayland_choice=0
  if [[ $shared_login -eq 0 && ( -n "$existing_de" || $dm_session_matched -eq 0 || -z "$_PREFLIGHT_DM_SESSION_ENTRY" ) ]] &&
    is_x11_target "$home_de" && ! diag_msg="$(check_x11_startup_commands 2>&1)"; then
    [[ " ${_CUSTOM_SESSION_TYPES[*]} " != *" wayland "* ]] || wayland_choice=1
    for other_de in "${detected_des[@]}"; do
      is_x11_target "$other_de" || wayland_choice=1
    done
    next_step=""
    if [[ $wayland_choice -eq 1 ]]; then
      diag_record_check "$json_mode" "X11" "warn" "${diag_msg#=> } (only $home_de needs it; for a Wayland desktop run: $install_cmd --guided)"
      warnings=$((warnings + 1))
      [[ $blockers -gt 0 ]] || next_step="$install_cmd --guided"
    else
      diag_record_check "$json_mode" "X11" "fail" "${diag_msg#=> }"
      blockers=$((blockers + 1))
    fi
  fi

  if [[ $dm_session_matched -eq 1 ]]; then
    if [[ -n "$_PREFLIGHT_DM_SESSION_ENTRY" ]]; then
      local dm_sess_wl=""
      if [[ "$dm_custom_type" == wayland ]]; then
        dm_sess_wl=" --wayland"
      fi
      printf -v diag_msg '%s starts %s — suggested --install-session %q%s' \
        "$_PREFLIGHT_DM_SESSION_DM" "$_PREFLIGHT_DM_SESSION_ID" "$_PREFLIGHT_DM_SESSION_ENTRY" "$dm_sess_wl"
    else
      printf -v diag_msg '%s starts %s — suggested --de %s' \
        "$_PREFLIGHT_DM_SESSION_DM" "$_PREFLIGHT_DM_SESSION_ID" "$_PREFLIGHT_DM_SESSION_ID"
    fi
    diag_record_check "$json_mode" "Display manager session" "info" "$diag_msg" "$diag_msg"
  else
    _PREFLIGHT_DM_SESSION_DM=""
    _PREFLIGHT_DM_SESSION_ID=""
    _PREFLIGHT_DM_SESSION_ENTRY=""
  fi
  local pf_wayland_target=0
  resolve_wayland_target "$existing_de" "${detected_des[@]}" && pf_wayland_target=1
  if [[ $pf_wayland_target -eq 0 && -z "$existing_de" && ${#detected_des[@]} -eq 0 && "$first_custom_type" == wayland ]]; then
    pf_wayland_target=1
  fi
  if [[ $pf_wayland_target -eq 1 ]]; then
    diag_nvidia_drm_modeset "$json_mode" || warnings=$((warnings + 1))
  fi
  local pf_x11_target=0
  resolve_x11_target "$existing_de" "${detected_des[@]}" && pf_x11_target=1
  if [[ $pf_x11_target -eq 0 && -z "$existing_de" && ${#detected_des[@]} -eq 0 && "$first_custom_type" == x11 ]]; then
    pf_x11_target=1
  fi
  if [[ $pf_x11_target -eq 1 ]] && ! check_xauthority diag_msg; then
    diag_record_check "$json_mode" "Xauthority" "warn" "$diag_msg"
    warnings=$((warnings + 1))
  fi
  # The light-locker note needs an X11 target other than Cinnamon: the recorded one, else any detected one, else the
  # custom session or template above.
  local pf_lock_target=$pf_x11_target pf_de
  if [[ -n "$existing_de" ]]; then
    light_locker_target "$existing_de" || pf_lock_target=0
  elif [[ ${#detected_des[@]} -gt 0 ]]; then
    pf_lock_target=0
    for pf_de in "${detected_des[@]}"; do
      light_locker_target "$pf_de" && pf_lock_target=1
    done
  fi
  if [[ $pf_lock_target -eq 1 ]] && light_locker_note diag_msg; then
    diag_record_check "$json_mode" "Screen lock note" "info" "$diag_msg" "$diag_msg"
  fi

  local keymap_de="$existing_de" keymap_session_type=""
  if [[ -z "$keymap_de" && $have_pacman -eq 1 ]]; then
    if [[ ${#detected_des[@]} -eq 1 && ${#custom_session_entries[@]} -eq 0 ]]; then
      keymap_de="$first_de"
    elif [[ ${#detected_des[@]} -eq 0 && ${#custom_session_entries[@]} -eq 1 ]]; then
      keymap_de="$(suggest_custom_session_id "$first_custom_entry")"
      keymap_session_type="$first_custom_type"
    fi
  fi
  if ! check_console_keymap diag_msg "$keymap_de" "$keymap_session_type"; then
    diag_record_check "$json_mode" "Console keymap" "warn" "$diag_msg"
    warnings=$((warnings + 1))
  fi
  if [[ $json_mode -eq 0 && -n "$next_step" ]]; then
    printf 'Next step: %s\n' "$next_step"
  fi

  local summary_msg=""
  if [[ $blockers -eq 0 ]]; then
    summary_msg="Preflight: PASS (ready to run lightXDM installer)"
  else
    printf -v summary_msg 'Preflight: FAIL (%d blocker(s) found above)' "$blockers"
  fi

  if [[ $json_mode -eq 1 ]]; then
    local ready_bool="false" pf_status="fail" json_out=""
    if [[ $blockers -eq 0 ]]; then
      ready_bool="true"
      if [[ $warnings -gt 0 ]]; then
        pf_status="warn"
      else
        pf_status="pass"
      fi
    fi
    json_out="$(
      printf '{\n'
      printf '  "mode": "preflight",\n'
      printf '  "ready": %s,\n' "$ready_bool"
      json_printf '  "status": %s,\n' "$pf_status"
      printf '  "blockers": %d,\n' "$blockers"
      printf '  "warnings": %d,\n' "$warnings"
      if [[ ${#detected_des[@]} -gt 0 ]]; then
        print_json_string_array "detected_desktops" "${detected_des[@]}"
      else
        print_json_string_array "detected_desktops"
      fi
      printf ',\n'
      if [[ ${#custom_session_entries[@]} -gt 0 ]]; then
        print_json_string_array "detected_custom_sessions" "${custom_session_entries[@]}"
      else
        print_json_string_array "detected_custom_sessions"
      fi
      printf ',\n'
      if [[ ${#enabled_dms[@]} -gt 0 ]]; then
        print_json_string_array "enabled_display_managers" "${enabled_dms[@]}"
      else
        print_json_string_array "enabled_display_managers"
      fi
      printf ',\n'
      if [[ -n "$_PREFLIGHT_DM_AUTOLOGIN_DM" ]]; then
        json_printf '  "display_manager_autologin": {"display_manager": %s, "user": %s},\n' "$_PREFLIGHT_DM_AUTOLOGIN_DM" "$_PREFLIGHT_DM_AUTOLOGIN_USER"
      else
        printf '  "display_manager_autologin": null,\n'
      fi
      if [[ -n "$_PREFLIGHT_DM_SESSION_DM" ]]; then
        printf '  "display_manager_session": {"display_manager": %s, "id": %s, "entry": %s},\n' \
          "$(json_str "$_PREFLIGHT_DM_SESSION_DM")" "$(json_str "$_PREFLIGHT_DM_SESSION_ID")" \
          "$(json_str_or_null "$_PREFLIGHT_DM_SESSION_ENTRY")"
      else
        printf '  "display_manager_session": null,\n'
      fi
      json_printf_or_null '  "next_step": %s,\n' "$next_step"
      json_printf '  "summary": %s,\n' "$summary_msg"
      if [[ ${#_DIAG_CHECKS[@]} -gt 0 ]]; then
        print_diag_checks_json "${_DIAG_CHECKS[@]}"
      else
        print_diag_checks_json
      fi
      printf '}\n'
    )"
    printf '%s\n' "$json_out" || return 1
  else
    printf '%s\n' "$summary_msg"
  fi
  [[ $blockers -eq 0 ]]
}
