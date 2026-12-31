#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2025-2026 Eser KUBALI
# SPDX-License-Identifier: GPL-3.0-or-later
# lib/repair.sh: Installer recovery and repair

# Resolve and validate the target desktop and session template for --recover and --fix.
validate_repair_target_de() {
  local caller_flag="$1" target_de="$2" template="" is_builtin=0
  if [[ -z "$target_de" ]]; then
    target_de="$(saved_install_de)" || return 1
    # shellcheck disable=SC2034  # scoped for read_install_pending in lib/choices.sh
    local INSTALL_PENDING_DE="" INSTALL_PENDING_UPDATE="" INSTALL_PENDING_STARTED=""
    if read_install_pending &&
      [[ "$INSTALL_PENDING_UPDATE" == 0 && -n "$INSTALL_PENDING_DE" && "$INSTALL_PENDING_DE" != "$target_de" ]]; then
      local pending_cmd="" does="restores the saved de=$target_de"
      case "$caller_flag" in
        --fix) does="repairs the saved de=$target_de: it puts the files of de=$target_de back where --fix --dry-run lists them, and otherwise leaves the launcher as it is, even one that starts de=$INSTALL_PENDING_DE; to put them back in any case: $(script_cmd install.sh) --recover" ;;
        --resume-autostart) does="checks the launcher for the saved de=$target_de and rewrites no dotfile" ;;
      esac
      pending_cmd="$(install_de_command "$(script_cmd install.sh)" "$INSTALL_PENDING_DE")"
      log "Note: an install for de=$INSTALL_PENDING_DE did not finish; $caller_flag $does. To finish the switch instead: $pending_cmd $PENDING_OPTIONS_NOTE"
    fi
  fi
  if is_builtin_de_id "$target_de"; then
    is_builtin=1
  elif ! is_valid_de_id "$target_de"; then
    log "Unsupported desktop environment for $caller_flag: $target_de"
    return 1
  fi

  template="$(xinitrc_template "$target_de")" || return 1
  if [[ ! -f "$template" ]]; then
    log "Missing session template for $target_de: $template"
    log "Create a custom template first with: $(init_template_command "$(script_cmd install.sh)" "$target_de" "$template")"
    return 1
  fi
  if ! check_template_syntax "$template" ||
    ! check_template_not_self "$target_de" "$template" ||
    ! check_session_commands "$template"; then
    if [[ "$template" == "$HOME/.config/lightxdm/"* ]]; then
      if [[ $is_builtin -eq 1 ]]; then
        log "To fall back to the bundled $target_de template, move the user template aside and re-run $caller_flag: $(move_aside_cmd "$template" .broken)"
      else
        log "Fix $template and re-run $caller_flag (custom desktop $target_de has no bundled fallback)."
      fi
    fi
    return 1
  fi
  REPAIR_TARGET_DE="$target_de"
  REPAIR_TEMPLATE="$template"
}

# Set PAUSE_RESUME to the command that clears the TTY1 pause marker and PAUSE_FIRST to the permission fix it needs
# first ("" when none): rm cannot delete a real directory there, so it is moved aside, empty or not, and neither works
# in a ~/.config/lightxdm lightXDM cannot write (perm_fix also sets PERM_OWNER).
pause_marker_remedy() {
  local marker="$HOME/.config/lightxdm/no-autostart"
  PAUSE_RESUME="rm ~/.config/lightxdm/no-autostart" PAUSE_FIRST=""
  if [[ -d "$marker" && ! -L "$marker" ]]; then
    printf -v PAUSE_RESUME 'mv -- %q %q' "$marker" "$marker.lightxdm-moved"
  fi
  if [[ ! -w "${marker%/*}" ]]; then
    perm_fix u+rwx "${marker%/*}"
    PAUSE_FIRST="fix permissions on ${marker%/*}${PERM_FIX:+ ($PERM_FIX)}"
  fi
}

# Refuse a pause marker clear_autostart_pause could not delete before its caller changes anything, naming the remedy
# --doctor gives. clear_autostart_pause leaves a marker in a symlinked config directory alone, so that one passes.
check_pause_marker_removable() {
  # shellcheck disable=SC2034  # scoped for pause_marker_remedy (PAUSE_FIRST read by doctor/install_main)
  local marker="$HOME/.config/lightxdm/no-autostart" PAUSE_RESUME="" PAUSE_FIRST=""
  [[ ( -e "$marker" || -L "$marker" ) && ! -L "$HOME/.config" && ! -L "$HOME/.config/lightxdm" ]] || return 0
  check_dotfile_dir_writable "$marker" || return 1
  if [[ -d "$marker" && ! -L "$marker" ]]; then
    pause_marker_remedy
    log "ERROR: $marker is a directory; move it aside, then re-run: $PAUSE_RESUME"
    return 1
  fi
}

# Preview ($1=1) or clear ($1=0) both persistent and safe runtime crash-loop attempt counters, and the starts in the
# record of logins that did not become a desktop. The last good login stays: --undo-update goes back to it.
clear_launch_attempt_counters() {
  local preview="${1:-0}" attempts_file attempts_parent_rc=0 runtime_file="" logins_file logins=() tmp=""
  attempts_file="$(user_state_file startx-attempts)"
  if [[ -e "$attempts_file" || -L "$attempts_file" ]]; then
    state_path_is_safe "$attempts_file" || attempts_parent_rc=$?
    if [[ $attempts_parent_rc -eq 1 ]]; then
      log "WARNING: Refusing to clear $attempts_file inside a symlinked state directory."
    elif [[ $attempts_parent_rc -eq 2 ]]; then
      log "WARNING: Refusing to clear $attempts_file inside a non-directory state path."
    elif [[ $preview -eq 1 ]]; then
      printf 'Clear crash-loop attempt counter: %s\n' "$attempts_file"
    else
      rm -f -- "$attempts_file" || log "WARNING: could not clear the crash-loop attempt counter $attempts_file; remove it by hand."
    fi
  fi
  if runtime_file="$(runtime_attempts_file)" && [[ -f "$runtime_file" ]]; then
    if [[ $preview -eq 1 ]]; then
      printf 'Clear crash-loop attempt counter: %s\n' "$runtime_file"
    else
      rm -f -- "$runtime_file" || log "WARNING: could not clear the crash-loop attempt counter $runtime_file; remove it by hand."
    fi
  fi
  logins_file="$(user_state_file logins)"
  ! install_choices_readable "$logins_file" || mapfile -t logins <"$logins_file"
  if [[ ${#logins[@]} -eq 0 || "${logins[-1]}" == "good "* ]]; then
    return 0
  elif [[ $preview -eq 1 ]]; then
    printf 'Forget the starts after the last good login: %s\n' "$logins_file"
  elif [[ "${logins[0]}" != "good "* ]]; then
    rm -f -- "$logins_file" || log "WARNING: could not remove $logins_file; remove it by hand."
  elif ! { tmp="$(mktemp -- "$logins_file.XXXXXX")" && printf '%s\n' "${logins[0]}" >"$tmp" &&
    mv -Tf -- "$tmp" "$logins_file"; } 2>/dev/null; then
    [[ -z "$tmp" ]] || rm -f -- "$tmp"
    log "WARNING: could not write $logins_file, so the next login on TTY1 asks about the last start."
  fi
}

# Preview ($1=1) or lift ($1=0) a TTY1 auto-start pause: remove its marker, unless that lies in a symlinked config
# directory, and clear the attempt counters and failed starts. rm unlinks a marker symlink without modifying its target.
clear_autostart_pause() {
  local preview="$1" marker="$HOME/.config/lightxdm/no-autostart"
  if [[ -e "$marker" || -L "$marker" ]]; then
    if [[ -L "$HOME/.config" || -L "$HOME/.config/lightxdm" ]]; then
      log "WARNING: Refusing to modify $marker inside a symlinked config directory."
    elif [[ $preview -eq 1 ]]; then
      printf 'Remove auto-start pause marker: %s\n' "$marker"
    else
      rm -f -- "$marker" || return 1
      log "Removed auto-start pause marker $marker"
    fi
  fi
  clear_launch_attempt_counters "$preview"
}

# Recover user session dotfiles and clear boot-loop pauses cleanly without sudo or package changes.
run_recover() {
  local LC_ALL=C target_de="$1" preview="${2:-0}" setup_shell="${3:-}" resolved_setup_shell=""
  local REPAIR_TARGET_DE="" REPAIR_TEMPLATE=""
  validate_repair_target_de "--recover" "$target_de" || return 1
  target_de="$REPAIR_TARGET_DE"
  # Like --fix. missing_hook_option leaves out what --setup-shell refuses, where a note below names the way on.
  if [[ -z "$setup_shell" ]]; then
    setup_shell="$(missing_hook_option)"
    setup_shell="${setup_shell##* }"
  fi
  if [[ -n "$setup_shell" ]]; then
    if [[ "$setup_shell" == "remove" ]]; then
      log "--setup-shell remove must be run standalone (not combined with --recover)."
      return 1
    fi
    validate_setup_shell "$setup_shell" "$preview" || return 1
    resolved_setup_shell="$(resolve_setup_shell "$setup_shell")" || return 1
  fi
  check_pause_marker_removable || return 1
  # Without its record --update takes every restored file for an edited one.
  check_dotfile_dir_writable "$(dotfile_record_file)" || return 1

  # Force fresh preservation/restoration semantics in copy_dotfile rather than --update skipping edits.
  local UPDATE_RUN=0
  if [[ $preview -eq 1 ]]; then
    printf 'Recovering lightXDM home session for de=%s (dry run; no files changed)\n' "$target_de"
  else
    log "Recovering lightXDM home session dotfiles for $target_de (preserving any existing originals/edits)..."
  fi
  copy_dotfiles "$target_de" "$preview" || return 1

  local candidates=() candidate_dot gpg_entry
  gpg_entry="$(gpg_autostart_file)" || return 1
  dotfile_update_targets candidates "${HOME%/}" "$gpg_entry"
  for candidate_dot in "${candidates[@]}"; do
    if ! home_target_parent_is_safe "$candidate_dot"; then
      log "WARNING: Refusing to modify ${candidate_dot}.lightxdm-new inside unsafe directory $PATH_ISSUE_AT."
      continue
    fi
    if [[ -e "${candidate_dot}.lightxdm-new" || -L "${candidate_dot}.lightxdm-new" ]]; then
      if [[ $preview -eq 1 ]]; then
        case "$candidate_dot" in
          # The preview of copy_dotfiles has named the copies and removals of these.
          */.bash_profile | */.xinitrc | */.wayland-session | "$gpg_entry" | "$(gpg_helper_file "$target_de")") ;;
          *) remove_pending_dotfile 1 "$candidate_dot" ;;
        esac
      else
        remove_pending_dotfile 0 "$candidate_dot"
      fi
    fi
  done

  clear_autostart_pause "$preview" || return 1

  if [[ -n "$setup_shell" ]]; then
    apply_shell_hook "$setup_shell" "$preview" || return 1
  fi

  local SHELL_HOOK_STATUS_LOGIN_SHELL="" SHELL_HOOK_STATUS_KIND="" SHELL_HOOK_STATUS_PATH=""
  local SHELL_HOOK_STATUS_DISPLAY="" SHELL_HOOK_STATUS_STATE="" SHELL_HOOK_STATUS_TEXT=""
  inspect_shell_hook_status
  local login_shell="$SHELL_HOOK_STATUS_LOGIN_SHELL"
  if [[ ( "$SHELL_HOOK_STATUS_KIND" == "zsh" || "$SHELL_HOOK_STATUS_KIND" == "fish" ) && "$resolved_setup_shell" != "$SHELL_HOOK_STATUS_KIND" ]]; then
    case "$SHELL_HOOK_STATUS_STATE" in
      outside-home)
        log "Note: Login shell is $login_shell with configured shell directory outside \$HOME; move it inside \$HOME or add the TTY1 snippet manually ($(script_cmd install.sh) --shell-snippet $SHELL_HOOK_STATUS_KIND)."
        ;;
      custom) ;;
      ambiguous) log "Note: $SHELL_HOOK_STATUS_TEXT" ;;
      managed)
        if ! managed_shell_hook_is_current "$SHELL_HOOK_STATUS_KIND" "$SHELL_HOOK_STATUS_PATH"; then
          log "Note: Login shell is $login_shell with an older managed TTY1 hook in $SHELL_HOOK_STATUS_DISPLAY; update it with: $(script_cmd install.sh) --setup-shell $SHELL_HOOK_STATUS_KIND"
        fi
        ;;
      symlink | refused-symlink-dir)
        log "Note: Login shell is $login_shell and shell hook at $SHELL_HOOK_STATUS_DISPLAY cannot be trusted or read ($SHELL_HOOK_STATUS_STATE); inspect it and $(shell_hook_link_remedy)"
        ;;
      malformed | not-regular | unreadable | unsearchable)
        log "Note: Login shell is $login_shell and shell hook at $SHELL_HOOK_STATUS_DISPLAY cannot be trusted or read ($SHELL_HOOK_STATUS_STATE); inspect it and update with: $(script_cmd install.sh) --setup-shell $SHELL_HOOK_STATUS_KIND"
        ;;
      *)
        local zdotdir_note=""
        if [[ "$SHELL_HOOK_STATUS_KIND" == zsh ]] && zdotdir_note="$(unseen_zdotdir_note)"; then
          log "Note: $zdotdir_note"
        else
          log "Note: Login shell is $login_shell without a TTY1 trigger in $SHELL_HOOK_STATUS_DISPLAY; add the block printed by: $(script_cmd install.sh) --shell-snippet $SHELL_HOOK_STATUS_KIND"
        fi
        ;;
    esac
  fi

  if [[ $preview -eq 0 ]]; then
    log "Home recovery complete for $target_de. Run '$(script_cmd install.sh) --doctor' to verify PAM and systemd health."
  fi
}

# Succeed when the TTY1 launcher for $1 (wayland|x11) is missing, unreadable, not runnable or fails its syntax or
# command checks; under x11 an executable ~/.wayland-session also counts, because it would start instead.
active_launcher_fails() {
  local mode="$1" wl="$HOME/.wayland-session" xi="$HOME/.xinitrc"
  if [[ "$mode" == wayland ]]; then
    [[ ( -L "$wl" && ( ! -e "$wl" || ! -f "$wl" ) ) || ! -f "$wl" || ! -x "$wl" || ! -r "$wl" ]] ||
      ! check_template_syntax "$wl" >/dev/null 2>&1 ||
      ! check_session_commands "$wl" >/dev/null 2>&1
  else
    [[ -f "$wl" && -x "$wl" ]] ||
      [[ ( -L "$xi" && ( ! -e "$xi" || ! -f "$xi" ) ) || ! -f "$xi" || ! -r "$xi" ]] ||
      ! check_template_syntax "$xi" >/dev/null 2>&1 ||
      ! check_session_commands "$xi" >/dev/null 2>&1
  fi
}

# Check the active TTY1 launcher, then clear the crash-loop pause marker and attempt counters without rewriting dotfiles.
run_resume_autostart() {
  local LC_ALL=C preview="${1:-0}"
  # shellcheck disable=SC2034  # scoped for validate_repair_target_de
  local REPAIR_TARGET_DE="" REPAIR_TEMPLATE=""
  validate_repair_target_de "--resume-autostart" "" || return 1

  local template="$REPAIR_TEMPLATE" expected_mode="x11"
  if [[ "${template##*/}" == .wayland-session-* ]]; then
    expected_mode="wayland"
  fi

  if active_launcher_fails "$expected_mode"; then
    log "Active launcher fails its check — restore it: $(script_cmd install.sh) --recover"
    return 1
  fi

  local pause_marker="$HOME/.config/lightxdm/no-autostart"
  if [[ ( -d "$HOME/.config" && ! -L "$HOME/.config" && ! -x "$HOME/.config" ) ||
    ( -d "$HOME/.config/lightxdm" && ! -L "$HOME/.config/lightxdm" && ! -x "$HOME/.config/lightxdm" ) ]]; then
    check_dotfile_dir_writable "$pause_marker" || return 1
  fi
  if [[ ! -e "$pause_marker" ]]; then
    if [[ $preview -eq 1 ]]; then
      printf 'TTY1 auto-start is not paused (%s not present)\n' "$pause_marker"
    else
      log "TTY1 auto-start is not paused ($pause_marker not present)."
    fi
    return 0
  fi

  check_pause_marker_removable || return 1

  if [[ -L "$HOME/.config" || -L "$HOME/.config/lightxdm" ]]; then
    log "WARNING: Refusing to modify $pause_marker inside a symlinked config directory."
    return 1
  fi

  clear_autostart_pause "$preview" || return 1

  if [[ -d "$HOME/.config" && ! -L "$HOME/.config" && -x "$HOME/.config" &&
    -d "$HOME/.config/lightxdm" && ! -L "$HOME/.config/lightxdm" && -x "$HOME/.config/lightxdm" &&
    "$(session_wrapper_state)" == usable ]]; then
    log "Note: suspect the session wrapper (disable it: $(move_aside_cmd "$HOME/.config/lightxdm/session-wrapper" .off))"
  fi
  if kernel_autostart_skipped; then
    log "Note: lightxdm.autostart=0 is on this boot's kernel command line, so TTY1 starts no desktop — boot without it (remove it from the boot loader entry if it is saved there)"
  fi
  return 0
}

# Read-only ($1=1) or sudo-enabled ($1=0) PAM inspection for --fix, setting FIX_* caller state.
inspect_fix_pam_state() {
  local probe_preview="${1:-1}" target_de="$2" real_user="$3"
  FIX_NEED_PAM_KEYRING=0
  FIX_PAM_BACKEND=""
  FIX_NEED_GNOME_PAM=0
  FIX_NEED_PAM_PROBE=0

  if [[ -L "$(dirname -- "$PAM_KEYRING_STATE")" || -L "$PAM_KEYRING_STATE" ]]; then
    log "ERROR: $PAM_KEYRING_STATE or its directory is a symlink; lightXDM ignores symlinks."
    return 1
  fi
  if [[ -L "$(dirname -- "$GNOME_SESSION_TYPE_DEST")" || -L "$GNOME_SESSION_TYPE_DEST" ]]; then
    log "ERROR: $GNOME_SESSION_TYPE_DEST or its directory is a symlink; lightXDM ignores symlinks."
    return 1
  fi
  local pam_type_problem=""
  if pam_type_problem="$(state_file_type_problem "$PAM_KEYRING_STATE")" ||
    pam_type_problem="$(state_file_type_problem "$GNOME_SESSION_TYPE_DEST")"; then
    log "ERROR: $pam_type_problem"
    return 1
  fi

  local pam_record="" pam_expected="" pam_mismatch=0 builtin_backend=""
  builtin_backend="$(builtin_de_keyring_backend "$target_de" 2>/dev/null || true)"
  # With keyring unlock switched off, neither a record that stayed behind nor half a set of lines asks for a repair.
  local keyring_off=""
  keyring_off="$(keyring_off_opt)"
  if [[ -n "$keyring_off" ]]; then
    :
  elif pam_record="$(read_pam_state_file "$PAM_KEYRING_STATE" "$probe_preview" 2>/dev/null)"; then
    case "$pam_record" in
      gnome | kwallet)
        if [[ -n "$builtin_backend" && "$pam_record" != "$builtin_backend" ]]; then
          pam_mismatch=1
          pam_expected="$builtin_backend"
        else
          pam_expected="$pam_record"
        fi
        ;;
    esac
  elif [[ $probe_preview -eq 1 ]] && pam_path_needs_sudo "$PAM_KEYRING_STATE" 1; then
    FIX_NEED_PAM_PROBE=1
  fi

  local login_content="" LOGIN_PATH_STATE="" LOGIN_PATH_REASON=""
  inspect_login_pam_path "$probe_preview"
  if [[ "$LOGIN_PATH_STATE" == "ok" ]] && login_content="$(read_pam_file "$LOGIN_FILE" "$probe_preview" 2>/dev/null)"; then
    local missing_gnome="" missing_kwallet="" has_gnome_line=0 has_kwallet_line=0
    missing_gnome="$(pam_lines_to_add "pam_gnome_keyring.so" "$PAM_GNOME_KEYRING_AUTH" "$PAM_GNOME_KEYRING_SESSION" "" "$probe_preview" || true)"
    missing_kwallet="$(pam_lines_to_add "pam_kwallet5.so" "$PAM_KWALLET_AUTH" "$PAM_KWALLET_SESSION" "" "$probe_preview" || true)"
    pam_has_keyring_rule pam_gnome_keyring.so <<<"$login_content" && has_gnome_line=1
    pam_has_keyring_rule pam_kwallet5.so <<<"$login_content" && has_kwallet_line=1
    if [[ -n "$keyring_off" ]]; then
      :
    elif [[ -n "$builtin_backend" ]]; then
      if [[ $pam_mismatch -eq 1 ]] ||
        { [[ "$builtin_backend" == gnome ]] && { [[ "$pam_expected" == gnome && -n "$missing_gnome" ]] || [[ $has_gnome_line -eq 1 && -n "$missing_gnome" ]]; }; } ||
        { [[ "$builtin_backend" == kwallet ]] && { [[ "$pam_expected" == kwallet && -n "$missing_kwallet" ]] || [[ $has_kwallet_line -eq 1 && -n "$missing_kwallet" ]]; }; }; then
        FIX_NEED_PAM_KEYRING=1
        FIX_PAM_BACKEND="$builtin_backend"
      fi
    elif [[ "$pam_expected" == gnome && -n "$missing_gnome" ]]; then
      FIX_NEED_PAM_KEYRING=1
      FIX_PAM_BACKEND="gnome"
    elif [[ "$pam_expected" == kwallet && -n "$missing_kwallet" ]]; then
      FIX_NEED_PAM_KEYRING=1
      FIX_PAM_BACKEND="kwallet"
    elif { [[ $has_gnome_line -eq 1 && -n "$missing_gnome" ]]; } || { [[ $has_kwallet_line -eq 1 && -n "$missing_kwallet" ]]; }; then
      FIX_NEED_PAM_KEYRING=1
      if [[ -n "$pam_expected" ]]; then
        FIX_PAM_BACKEND="$pam_expected"
      elif [[ $has_kwallet_line -eq 1 && -n "$missing_kwallet" && $has_gnome_line -eq 0 ]]; then
        FIX_PAM_BACKEND="kwallet"
      else
        FIX_PAM_BACKEND="gnome"
      fi
    fi

    local GNOME_PAM_STATUS_ID="" GNOME_PAM_STATUS_MSG="" GNOME_PAM_REQUIRED=0
    inspect_gnome_pam_status "$login_content" "$real_user" "$target_de" "$probe_preview"
    case "$GNOME_PAM_STATUS_ID" in
      configured) ;;
      other-user) [[ $GNOME_PAM_REQUIRED -eq 0 ]] || FIX_NEED_GNOME_PAM=1 ;;
      stale-non-gnome | late-block | invalid-session-type)
        FIX_NEED_GNOME_PAM=1
        ;;
      block-present-needs-root)
        if [[ $probe_preview -eq 1 ]]; then
          FIX_NEED_PAM_PROBE=1
        elif sudo test -L "$GNOME_SESSION_TYPE_DEST"; then
          log "ERROR: $GNOME_SESSION_TYPE_DEST is a symlink; lightXDM ignores symlinks."
          return 1
        elif ! sudo test -f "$GNOME_SESSION_TYPE_DEST"; then
          FIX_NEED_GNOME_PAM=1
        else
          log "ERROR: Could not read $GNOME_SESSION_TYPE_DEST."
          return 1
        fi
        ;;
      block-present-missing-file)
        FIX_NEED_GNOME_PAM=1
        ;;
      edited-block)
        log "ERROR: Edited lightXDM GNOME block in $LOGIN_FILE; remove lightXDM's GNOME lines by hand or restore ${LOGIN_FILE}.lightxdm.bak."
        return 1
        ;;
      not-regular)
        log "ERROR: $GNOME_PAM_STATUS_MSG; inspect or remove it before running --fix."
        return 1
        ;;
      file-without-block)
        FIX_NEED_GNOME_PAM=1
        ;;
      unknown-needs-root)
        if [[ $GNOME_PAM_REQUIRED -eq 1 ]]; then
          FIX_NEED_GNOME_PAM=1
        elif [[ $probe_preview -eq 1 ]]; then
          FIX_NEED_PAM_PROBE=1
        elif sudo test -L "$GNOME_SESSION_TYPE_DEST"; then
          log "ERROR: $GNOME_SESSION_TYPE_DEST is a symlink; lightXDM ignores symlinks."
          return 1
        elif sudo test -e "$GNOME_SESSION_TYPE_DEST"; then
          FIX_NEED_GNOME_PAM=1
        fi
        ;;
      not-configured)
        if [[ $GNOME_PAM_REQUIRED -eq 1 ]]; then
          FIX_NEED_GNOME_PAM=1
        fi
        ;;
    esac
  elif [[ "$LOGIN_PATH_STATE" == "needs-root" ]]; then
    FIX_NEED_PAM_PROBE=1
  elif [[ "$LOGIN_PATH_STATE" == "invalid" ]]; then
    log "ERROR: $LOGIN_PATH_REASON; lightXDM requires a valid regular file."
    return 1
  elif [[ "$LOGIN_PATH_STATE" == "missing" ]]; then
    log "ERROR: $LOGIN_FILE is missing; lightXDM will not create it. Reinstall util-linux (sudo pacman -S util-linux) or restore ${LOGIN_FILE}.lightxdm.bak."
    return 1
  fi
  return 0
}

fix_collect_extra_dm_units() {
  local dm_state_content="$1" dm_unit="" dm_short=""
  while IFS= read -r dm_unit || [[ -n "$dm_unit" ]]; do
    [[ -n "$dm_unit" ]] || continue
    dm_short="${dm_unit%.service}"
    if [[ " ${enabled_dms[*]} " != *" $dm_short "* ]] &&
      [[ "$(systemctl is-enabled "$dm_unit" 2>/dev/null || true)" == "enabled" ]]; then
      extra_dm_units+=("$dm_unit")
    fi
  done < <(recorded_dm_units "$dm_state_content")
}

# The advice can be empty when the file changed since the inspection; that is no failure, so this always
# returns 0.
fix_report_xauthority_advice() {
  local mode="${1:-log}" xauth_advice=""
  [[ $xauth_has_unrepairable -eq 1 ]] || return 0
  check_xauthority xauth_advice || true
  if [[ "$mode" == print ]]; then
    [[ -n "$xauth_advice" ]] && printf 'Xauthority: manual action needed — %s\n' "$xauth_advice"
  else
    [[ -n "$xauth_advice" ]] && log "Xauthority: manual action needed — $xauth_advice"
  fi
  return 0
}

fix_inspect_xauthority() {
  if [[ "$expected_mode" == x11 && $EUID -ne 0 ]]; then
    resolve_xauthority_file xauth_file
    inspect_xauthority_locks "$xauth_file"
    if [[ $XAUTH_LOCK_BUSY -eq 1 ]]; then
      xauth_has_unrepairable=1
    elif [[ -L "$xauth_file" && ! -e "$xauth_file" ]]; then
      xauth_rm_broken=1
    elif [[ -L "$xauth_file" ]]; then
      # Inspect the link target for diagnostics. Its owner handles repairs manually.
      if [[ ! -f "$xauth_file" ]] || ! xauthority_file_is_owned "$xauth_file" || ! xauthority_permissions_ok "$xauth_file"; then
        xauth_has_unrepairable=1
      fi
    elif [[ -e "$xauth_file" && ! -f "$xauth_file" ]]; then
      # Directory, FIFO, socket, or device: never touch it; print check_xauthority's advice.
      xauth_has_unrepairable=1
    elif [[ -f "$xauth_file" ]]; then
      if xauthority_file_is_owned "$xauth_file"; then
        if ! xauthority_permissions_ok "$xauth_file"; then
          xauth_chmod=1
        fi
      elif [[ -n "$real_user" ]] && xauthority_can_chown "$xauth_file"; then
        xauth_chown=1
      else
        xauth_has_unrepairable=1
      fi
    fi

    [[ -z "$XAUTH_LOCK_ADVICE" ]] || xauth_has_unrepairable=1

    if [[ $xauth_rm_broken -eq 1 || $xauth_chmod -eq 1 || $xauth_chown -eq 1 || ${#XAUTH_STALE_LOCKS[@]} -gt 0 ]]; then
      need_xauth_fix=1
    fi
  fi
}

fix_inspect_home_paths() {
  local fix_dir="" fix_msg=""
  gpg_entry="$(gpg_autostart_file)" || return 1
  for fix_dir in "$HOME/.config" "$HOME/.config/lightxdm"; do
    if [[ -L "$fix_dir" || ( -e "$fix_dir" && ! -d "$fix_dir" ) ]]; then
      log "ERROR: $fix_dir is not a real directory; lightXDM skips symlinks there."
      return 1
    elif [[ -d "$fix_dir" && ! -x "$fix_dir" ]]; then
      # The remedy --doctor gives for the same directory (Auto-start pause).
      perm_fix u+rx "$fix_dir"
      log "ERROR: $fix_dir is unsearchable$PERM_OWNER — $PERM_ADVICE, then re-run --fix."
      return 1
    fi
  done
  if ! home_target_parent_is_safe "$gpg_entry"; then
    log "ERROR: $PATH_ISSUE_AT is not a real directory; lightXDM skips symlinks there."
    return 1
  elif ! fix_msg="$(check_dotfile_dir_writable "$gpg_entry" search 2>&1)"; then
    log "ERROR: ${fix_msg#=> }"
    return 1
  fi

  local fix_record="" fix_record_dir="" fix_record_parent_rc=0
  fix_record="$(dotfile_record_file)"
  fix_record_dir="${fix_record%/*}"
  state_path_is_safe "$fix_record" || fix_record_parent_rc=$?
  # Name the path at fault as --doctor does: ~/.local, ~/.local/state, $XDG_STATE_HOME or the lightxdm directory can
  # be it. A symlink or a non-directory there, and a directory lightXDM cannot search or write, get the remedy
  # --update and a bare --fix give.
  if [[ $fix_record_parent_rc -eq 1 ]]; then
    log "ERROR: $PATH_ISSUE_AT is a symlink; lightXDM keeps its state only in real directories — $(symlinked_state_remedy "$fix_record"), then re-run."
    return 1
  elif [[ -L "$fix_record" ]]; then
    # read_record_lines never reads through the link and record_dotfile replaces it, so removing it loses nothing.
    printf -v fix_msg 'ERROR: %s is a symlink; lightXDM ignores symlinks — remove it (rm -- %q), then re-run %s --fix.' \
      "$fix_record" "$fix_record" "$(script_cmd install.sh)"
    log "$fix_msg"
    return 1
  elif [[ $fix_record_parent_rc -eq 2 || ( -e "$fix_record_dir" && ! -d "$fix_record_dir" ) ]]; then
    log "ERROR: ${PATH_ISSUE_AT:-$fix_record_dir} is not a directory; make it a real directory, then re-run."
    return 1
  elif ! fix_msg="$(check_dotfile_dir_writable "$fix_record" 2>&1)"; then
    log "ERROR: ${fix_msg#=> }"
    return 1
  elif [[ -e "$fix_record" && ! -f "$fix_record" ]]; then
    log "ERROR: $fix_record is not a regular file."
    return 1
  elif [[ -f "$fix_record" && ! -r "$fix_record" ]]; then
    perm_fix u+r "$fix_record"
    log "ERROR: $fix_record is unreadable$PERM_OWNER; fix permissions on $fix_record${PERM_FIX:+ ($PERM_FIX)} before running --fix."
    return 1
  fi
}

fix_inspect_launch_triggers() {
  local launcher="$HOME/.wayland-session"
  # The launcher has the template's text and lacks only the execute permission: nothing to recover. A new copy is needed
  # when it belongs to another account, or has a second name whose mode would change too. The recovery also removes a
  # waiting *.lightxdm-new.
  if [[ "$expected_mode" == wayland && -f "$launcher" && ! -L "$launcher" && -O "$launcher" && ! -x "$launcher" &&
    ! -e "$launcher.lightxdm-new" && ! -L "$launcher.lightxdm-new" ]] &&
    [[ "$(stat -c %h -- "$launcher" 2>/dev/null)" == 1 ]] && cmp -s -- "$template" "$launcher"; then
    need_wayland_chmod=1
  elif active_launcher_fails "$expected_mode"; then
    need_home_recover=1
  fi

  local SHELL_HOOK_STATUS_LOGIN_SHELL="" SHELL_HOOK_STATUS_KIND="" SHELL_HOOK_STATUS_PATH=""
  local SHELL_HOOK_STATUS_DISPLAY="" SHELL_HOOK_STATUS_STATE="" SHELL_HOOK_STATUS_TEXT=""
  inspect_shell_hook_status
  if [[ "$SHELL_HOOK_STATUS_STATE" == ambiguous ]]; then
    log "ERROR: $SHELL_HOOK_STATUS_TEXT"
    return 1
  fi
  case "$SHELL_HOOK_STATUS_KIND" in
    bash)
      case "$SHELL_HOOK_STATUS_STATE" in
        configured) ;;
        # A linked ~/.bash_profile stays only while it starts this desktop.
        custom) ! own_start_block_note "$target_de" "$expected_mode" "" >/dev/null || need_home_recover=1 ;;
        *) need_home_recover=1 ;;
      esac
      ;;
    unknown)
      local trigger_rc=0
      if [[ -L "$HOME/.bash_profile" ]]; then
        need_home_recover=1
      else
        shell_has_tty1_hook bash || trigger_rc=$?
        if [[ $trigger_rc -gt 1 ]]; then
          log "ERROR: Ambiguous TTY1 trigger in $HOME/.bash_profile. Please inspect the profile before running --fix."
          return 1
        fi
        [[ $trigger_rc -eq 0 ]] || need_home_recover=1
      fi
      ;;
    zsh | fish)
      case "$SHELL_HOOK_STATUS_STATE" in
        outside-home)
          log "ERROR: $SHELL_HOOK_STATUS_TEXT; move $SHELL_HOOK_STATUS_DISPLAY inside HOME or configure manually before running --fix."
          return 1
          ;;
        managed)
          if ! managed_shell_hook_is_current "$SHELL_HOOK_STATUS_KIND" "$SHELL_HOOK_STATUS_PATH"; then
            need_shell_hook="$SHELL_HOOK_STATUS_KIND"
          fi
          ;;
        custom) ;;
        *)
          need_shell_hook="$SHELL_HOOK_STATUS_KIND"
          ;;
      esac
      ;;
  esac

  if [[ -n "$need_shell_hook" ]]; then
    if ! validate_setup_shell "$need_shell_hook" "$preview"; then
      local link_remedy=""
      ! link_remedy="$(shell_hook_link_remedy)" || log "ERROR: lightXDM does not write through a link; $link_remedy, then re-run --fix."
      return 1
    fi
  fi
}

fix_inspect_home_dotfiles() {
  local wl="$HOME/.wayland-session" xi="$HOME/.xinitrc"
  local active_gpg_helper inactive_gpg_helper="$HOME/.gpg-agent-kwallet"
  active_gpg_helper="$(gpg_helper_file "$target_de")"
  if [[ "$target_de" == plasma ]]; then
    inactive_gpg_helper="$HOME/.gpg-agent-gnome"
  fi
  # Only X11 mode reads ~/.xinitrc; both modes read an existing ~/.wayland-session (X11 moves it aside).
  local fix_dot="" fix_launchers=("$wl")
  [[ "$expected_mode" == wayland ]] || fix_launchers+=("$xi")
  for fix_dot in \
    "${fix_launchers[@]}" "$HOME/.bash_profile" \
    "$active_gpg_helper" "$inactive_gpg_helper" "$gpg_entry"; do
    if [[ -f "$fix_dot" && ! -L "$fix_dot" && ! -r "$fix_dot" ]]; then
      perm_fix u+r "$fix_dot"
      log "ERROR: $fix_dot is unreadable$PERM_OWNER; fix permissions on $fix_dot${PERM_FIX:+ ($PERM_FIX)} before running --fix."
      return 1
    elif [[ -e "$fix_dot" && ! -L "$fix_dot" && ! -f "$fix_dot" ]]; then
      log "ERROR: $fix_dot is not a regular file; inspect or remove it before running --fix."
      return 1
    fi
  done
  if [[ -L "$inactive_gpg_helper" && ( ! -e "$inactive_gpg_helper" || ! -f "$inactive_gpg_helper" ) ]]; then
    log "ERROR: $inactive_gpg_helper is a broken or non-regular symlink; inspect or remove it before running --fix."
    return 1
  elif [[ -f "$inactive_gpg_helper" && -r "$inactive_gpg_helper" ]] &&
    ! LC_ALL=C bash -O extglob -n -- "$inactive_gpg_helper" >/dev/null 2>&1; then
    log "ERROR: Invalid Bash syntax in $inactive_gpg_helper; inspect or remove it before running --fix."
    return 1
  fi
  for fix_dot in "$HOME/.bash_profile" "$active_gpg_helper" "$gpg_entry"; do
    if [[ -L "$fix_dot" && ( ! -e "$fix_dot" || ! -f "$fix_dot" ) ]]; then
      need_home_recover=1
    elif [[ "$fix_dot" != "$HOME/.bash_profile" && ! -e "$fix_dot" ]]; then
      check_dotfile_copyable "$fix_dot" || return 1
      missing_gpg+=("$fix_dot")
    fi
  done
  for fix_dot in "$HOME/.bash_profile" "$active_gpg_helper"; do
    if [[ -f "$fix_dot" && -r "$fix_dot" ]] &&
      ! LC_ALL=C bash -O extglob -n -- "$fix_dot" >/dev/null 2>&1; then
      need_home_recover=1
    fi
  done
  # The pause alone rewrites no dotfile: the launcher passed its checks and may hold the user's own edits. A dangling
  # marker link pauses nothing (the gates test -e), so it needs no repair; --recover still removes it.
  local fix_recent_attempts=0
  if [[ $need_home_recover -eq 0 ]]; then
    fix_recent_attempts="$(recent_launch_attempts_count)"
    if [[ $fix_recent_attempts -gt 0 || -e "$HOME/.config/lightxdm/no-autostart" ]]; then
      need_clear_attempts=1
    fi
  fi
  # Either repair stops at a pause marker it cannot delete: refuse it here, before sudo and the Xauthority repairs.
  if [[ $need_home_recover -eq 1 || $need_clear_attempts -eq 1 ]]; then
    check_pause_marker_removable || return 1
  fi
}

fix_inspect_systemd_state() {
  local dm_state_content=""
  if command -v systemctl >/dev/null 2>&1; then
    mapfile -t enabled_dms < <(detect_enabled_dms)
    if [[ ${#enabled_dms[@]} -gt 0 ]]; then
      need_disable_dms=1
    fi
    _login_mode_check_state_target "$DM_STATE_FILE" 0 || return 1
    if [[ -f "$DM_STATE_FILE" && -r "$DM_STATE_FILE" ]]; then
      dm_state_content="$(cat -- "$DM_STATE_FILE")"
      fix_collect_extra_dm_units "$dm_state_content"
      if [[ ${#enabled_dms[@]} -gt 0 || ${#extra_dm_units[@]} -gt 0 ]]; then
        check_dm_record_units "$dm_state_content" || return 1
      fi
    elif { [[ ! -e "$DM_STATE_FILE" || -f "$DM_STATE_FILE" ]] && pam_path_needs_sudo "$DM_STATE_FILE" 1; }; then
      need_dm_state_probe=1
    fi
    if [[ ${#extra_dm_units[@]} -gt 0 ]]; then
      check_display_manager_losses "${extra_dm_units[@]%.service}" || return 1
      need_disable_dms=1
    fi
    local getty_state="" getty_detail=""
    if ! tty1_getty_ready getty_state getty_detail; then
      case "$getty_state" in
        masked) need_getty_unmask=1 ;;
        disabled) need_getty_enable=1 ;;
        *)
          if [[ $need_disable_dms -eq 1 ]]; then
            log "getty@tty1.service: $getty_state — $getty_detail"
            return 1
          fi
          ;;
      esac
    fi
  fi
}

fix_apply_home() {
  if [[ $need_home_recover -eq 1 ]]; then
    run_recover "$target_de" 0 "$need_shell_hook" || return 1
  else
    if [[ $need_wayland_chmod -eq 1 ]]; then
      log "Making $HOME/.wayland-session executable..."
      chmod -- "$(session_launcher_mode "$template")" "$HOME/.wayland-session" || return 1
    fi
    local fix_dot=""
    for fix_dot in "${missing_gpg[@]}"; do
      if [[ ! -e "$fix_dot" && ! -L "$fix_dot" ]]; then
        log "Restoring missing $fix_dot"
        copy_gpg_dotfiles 0 "$fix_dot" || return 1
      fi
    done
    if [[ $need_clear_attempts -eq 1 ]]; then
      clear_autostart_pause 0 || return 1
    fi
    if [[ -n "$need_shell_hook" ]]; then
      apply_shell_hook "$need_shell_hook" 0 || return 1
    fi
  fi
}

fix_apply_xauthority() {
  local xauth_lock_rc=0
  if [[ $need_xauth_fix -eq 1 ]]; then
    clear_xauthority_locks "$xauth_file" "${XAUTH_LOCK_STAMPS[@]}" || xauth_lock_rc=$?
  fi
  if [[ $xauth_lock_rc -eq 2 ]]; then
    log "Xauthority: $xauth_file is busy or its locks changed — retry after the writer finishes"
  elif [[ $xauth_lock_rc -ne 0 ]]; then
    return "$xauth_lock_rc"
  elif [[ $xauth_rm_broken -eq 1 && -L "$xauth_file" && ! -e "$xauth_file" ]]; then
    log "Removing broken Xauthority symlink $xauth_file..."
    rm -f -- "$xauth_file" || return 1
  elif [[ $xauth_chmod -eq 1 || $xauth_chown -eq 1 ]]; then
    # Recheck after a possible sudo prompt and lock cleanup, including ownership after chown.
    if [[ $xauth_chown -eq 1 ]] && xauthority_can_chown "$xauth_file" && ! xauthority_file_is_owned "$xauth_file"; then
      log "Fixing ownership of $xauth_file..."
      sudo chown -h -- "${real_user}:" "$xauth_file" || return 1
    fi
    if [[ -f "$xauth_file" && ! -L "$xauth_file" ]] && xauthority_file_is_owned "$xauth_file" && ! xauthority_permissions_ok "$xauth_file"; then
      log "Fixing permissions on $xauth_file..."
      chmod -h 600 -- "$xauth_file" || return 1
    fi
  fi
  fix_report_xauthority_advice log
}

fix_apply_system() {
  if [[ $FIX_NEED_PAM_KEYRING -eq 1 ]]; then
    configure_pam "$target_de" 0 "${FIX_PAM_BACKEND:-gnome}" || return 1
  fi
  if [[ $FIX_NEED_GNOME_PAM -eq 1 ]]; then
    configure_gnome_session_type "$target_de" "$real_user" 0 1 || return 1
  fi
  if [[ $need_getty_unmask -eq 1 ]]; then
    log "Unmasking getty@tty1.service..."
    sudo systemctl unmask getty@tty1.service || return 1
    local getty_state="" getty_detail=""
    if ! tty1_getty_ready getty_state getty_detail; then
      if [[ "$getty_state" != disabled ]]; then
        log "getty@tty1.service: $getty_state — $getty_detail"
        return 1
      fi
      need_getty_enable=1
    fi
  fi
  if [[ $need_getty_enable -eq 1 ]]; then
    log "Enabling getty@tty1.service..."
    sudo systemctl enable getty@tty1.service || return 1
  fi
  if [[ $need_disable_dms -eq 1 ]]; then
    # The repair or privileged state-file probe may have changed what the preview could verify.
    check_tty1_getty || return 1
    if [[ ${#enabled_dms[@]} -gt 0 ]]; then
      disable_display_managers 0 || return 1
    fi
    local dm_unit=""
    for dm_unit in "${extra_dm_units[@]}"; do
      if [[ "$(systemctl is-enabled "$dm_unit" 2>/dev/null || true)" == "enabled" ]]; then
        record_and_disable_unit "$dm_unit" 0 || return 1
      fi
    done
  fi
}

fix_has_repairs() {
  [[ $need_home_recover -eq 1 || $need_clear_attempts -eq 1 || ${#missing_gpg[@]} -gt 0 || -n "$need_shell_hook" ||
    $need_sudo -eq 1 || $need_xauth_fix -eq 1 || $need_wayland_chmod -eq 1 ]]
}

fix_print_plan() {
  if ! fix_has_repairs && [[ $xauth_has_unrepairable -eq 0 ]]; then
    local doctor_out="" doctor_rc=0
    doctor_out="$(run_doctor "" "$target_de")" || doctor_rc=$?
    if [[ $doctor_rc -ne 0 ]]; then
      printf 'No automatic repairs for de=%s (dry run); doctor found issues:\n%s\n' "$target_de" "$doctor_out"
      return "$doctor_rc"
    fi
    printf 'Nothing to fix for de=%s (dry run); what --fix does not repair is listed by: %s --doctor\n' "$target_de" "$(script_cmd install.sh)"
    return 0
  fi
  printf 'Fix plan for de=%s (dry run; no files changed):\n' "$target_de"
  if [[ $xauth_rm_broken -eq 1 ]]; then
    printf 'Xauthority: remove broken symlink (rm -f %q)\n' "$xauth_file"
  elif [[ $xauth_chmod -eq 1 ]]; then
    printf 'Xauthority: fix permissions (chmod 600 %q)\n' "$xauth_file"
  elif [[ $xauth_chown -eq 1 ]]; then
    printf 'Xauthority: fix ownership (sudo chown %s: %q)\n' "$real_user" "$xauth_file"
  fi
  if [[ ${#XAUTH_STALE_LOCKS[@]} -gt 0 ]]; then
    local q_locks=""
    printf -v q_locks ' %q' "${XAUTH_STALE_LOCKS[@]}"
    printf 'Xauthority: recheck stale lock(s) before removal:%s\n' "$q_locks"
  fi
  fix_report_xauthority_advice print
  if [[ $need_home_recover -eq 1 ]]; then
    run_recover "$target_de" 1 "$need_shell_hook" || return 1
  else
    [[ $need_wayland_chmod -eq 0 ]] || printf 'Make executable: %s\n' "$HOME/.wayland-session"
    copy_gpg_dotfiles 1 "${missing_gpg[@]}" || return 1
    if [[ $need_clear_attempts -eq 1 ]]; then
      clear_autostart_pause 1
    fi
    if [[ -n "$need_shell_hook" ]]; then
      apply_shell_hook "$need_shell_hook" 1 || return 1
    fi
  fi
  if [[ $FIX_NEED_PAM_PROBE -eq 1 ]]; then
    printf 'PAM probe: unknown (needs root — sudo required during live --fix to inspect %s)\n' "$LOGIN_FILE"
  else
    if [[ $FIX_NEED_PAM_KEYRING -eq 1 ]]; then
      configure_pam "$target_de" 1 "${FIX_PAM_BACKEND:-gnome}" || return 1
    fi
    if [[ $FIX_NEED_GNOME_PAM -eq 1 ]]; then
      configure_gnome_session_type "$target_de" "$real_user" 1 1 || return 1
    fi
  fi
  if [[ $need_getty_unmask -eq 1 ]]; then
    printf 'Systemd: sudo systemctl unmask getty@tty1.service\n'
  fi
  if [[ $need_getty_unmask -eq 1 || $need_getty_enable -eq 1 ]]; then
    printf 'Systemd: ensure getty@tty1.service is enabled (sudo systemctl enable getty@tty1.service)\n'
  fi
  if [[ $need_disable_dms -eq 1 ]]; then
    if [[ ${#enabled_dms[@]} -gt 0 ]]; then
      disable_display_managers 1 || return 1
    fi
    local dm_unit=""
    for dm_unit in "${extra_dm_units[@]}"; do
      record_and_disable_unit "$dm_unit" 1 || return 1
    done
  fi
  if [[ $need_dm_state_probe -eq 1 ]]; then
    printf 'Display-manager state: unknown (needs root — sudo required during live --fix to inspect %s)\n' "$DM_STATE_FILE"
  fi
  return 0
}

# Diagnose and automatically repair home dotfiles, non-bash shell hooks, PAM rules, and systemd/DM state.
run_fix() {
  local LC_ALL=C target_de="$1" preview="${2:-0}" non_interactive="${3:-0}"
  # shellcheck disable=SC2034  # UPDATE_RUN and display_manager_disabled are read by install.sh helpers
  local REPAIR_TARGET_DE="" REPAIR_TEMPLATE="" UPDATE_RUN=0 display_manager_disabled=0
  plan_install_owner 0 "$preview" || return 1
  validate_repair_target_de "--fix" "$target_de" || return 1
  target_de="$REPAIR_TARGET_DE"
  local real_user="$DESKTOP_USER"
  log "$OWNER_NOTE"
  # shellcheck disable=SC2154  # shared_login is scoped in main and updated by plan_install_owner
  [[ $shared_login -eq 0 ]] || check_display_manager_unit_file || return 1

  local template="$REPAIR_TEMPLATE" expected_mode="x11"
  if [[ "${template##*/}" == .wayland-session-* ]]; then
    expected_mode="wayland"
  fi

  local need_home_recover=0 need_wayland_chmod=0 need_shell_hook=""
  fix_inspect_launch_triggers || return $?

  local gpg_entry=""
  fix_inspect_home_paths || return $?
  # With --de nothing has read the saved choices yet, and unreadable ones would pass for "keyring unlock is on". The state folder
  # itself was checked just above, so its faults keep their one message.
  check_install_choices_path "$(install_choices_file)" || return 1

  local missing_gpg=() need_clear_attempts=0
  fix_inspect_home_dotfiles || return $?

  local FIX_NEED_PAM_KEYRING=0 FIX_PAM_BACKEND="" FIX_NEED_GNOME_PAM=0
  local FIX_NEED_PAM_PROBE=0
  [[ $shared_login -eq 0 ]] || inspect_fix_pam_state 1 "$target_de" "$real_user" || return 1

  local need_getty_unmask=0 need_getty_enable=0 need_disable_dms=0 need_dm_state_probe=0
  local enabled_dms=() extra_dm_units=()
  if [[ $shared_login -eq 1 ]]; then
    fix_inspect_systemd_state || return $?
  fi

  local xauth_file=""
  local xauth_rm_broken=0 xauth_chmod=0 xauth_chown=0 xauth_has_unrepairable=0 need_xauth_fix=0
  local XAUTH_LOCK_STAMPS=() XAUTH_LOCK_ADVICE="" XAUTH_LOCK_BUSY=0 XAUTH_STALE_LOCKS=()
  fix_inspect_xauthority || return $?

  local need_sudo=0
  if [[ $FIX_NEED_PAM_KEYRING -eq 1 || $FIX_NEED_GNOME_PAM -eq 1 || $FIX_NEED_PAM_PROBE -eq 1 ||
    $need_getty_unmask -eq 1 || $need_getty_enable -eq 1 || $need_disable_dms -eq 1 ||
    $need_dm_state_probe -eq 1 || $xauth_chown -eq 1 ]]; then
    need_sudo=1
  fi

  if [[ $preview -eq 1 ]]; then
    fix_print_plan || return $?
    return 0
  fi

  if ! fix_has_repairs; then
    fix_report_xauthority_advice log
    log "Nothing to fix for $target_de; verifying with doctor..."
    local healthy_status=0
    run_doctor "" "$target_de" || healthy_status=$?
    return "$healthy_status"
  fi

  if [[ $need_sudo -eq 1 ]]; then
    check_root || return $?
    authenticate_sudo "$non_interactive" "$real_user"
    if [[ $FIX_NEED_PAM_PROBE -eq 1 ]]; then
      inspect_fix_pam_state 0 "$target_de" "$real_user" || return 1
    fi
    if [[ $need_dm_state_probe -eq 1 ]]; then
      _login_mode_check_state_target "$DM_STATE_FILE" 1 || return 1
      if sudo test -f "$DM_STATE_FILE"; then
        local dm_state_content=""
        dm_state_content="$(sudo cat -- "$DM_STATE_FILE" 2>/dev/null)" || return 1
        fix_collect_extra_dm_units "$dm_state_content"
        if [[ ${#extra_dm_units[@]} -gt 0 ]]; then
          check_display_manager_losses "${extra_dm_units[@]%.service}" || return 1
          need_disable_dms=1
        fi
      fi
    fi
  fi

  fix_apply_xauthority || return $?

  fix_apply_home || return $?

  fix_apply_system || return $?

  local doctor_status=0
  run_doctor "" "$target_de" || doctor_status=$?
  return "$doctor_status"
}
