#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2025-2026 Eser KUBALI
# SPDX-License-Identifier: GPL-3.0-or-later
# lib/uninstall-preview.sh: dry-run preview collectors

preview_keep_home_state() {
  # shellcheck disable=SC2034  # scoped for resolve_uninstall_state_dir in lib/uninstall-home.sh
  local state_dir saved_state_home
  resolve_uninstall_state_dir "$TARGET_HOME"
  DRY_STATE_DIR="$state_dir"
  DRY_STATE_DIR_STATUS=kept
}

# Stop the dry-run preview before home cleanup when shared login lacks a valid owner
# or an unowned PAM probe cannot verify LOGIN_FILE.
preview_owner_blocked() {
  local issue="$1" pam_override="${2:-kept}"
  preview_stopped=1
  pam_status="$pam_override" gnome_session_status=kept pam_login_base_status=kept pam_keyring_status=kept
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
  gnome_hits=0
  keyring_hits=0
  pam_residual_warning=false
  [[ ! -f "$backup_file" || -L "$backup_file" ]] || pam_keep_backup=true
  pam_keyring_status=kept
  if [[ $keyring_only -eq 0 ]]; then
    gnome_session_status=kept pam_login_base_status=kept
    polkit_status=kept autologin_status=kept dm_status=kept
    preview_keep_home_state
  fi
  dry_warn_err "Warning: $issue"
}

# Stop the dry-run preview before PAM actions when Polkit inspection or rollback planning needs review.
preview_polkit_needs_review() {
  local issue="$1" check_backup="${2:-0}"
  preview_stopped=1
  pam_status=kept
  gnome_hits=0
  keyring_hits=0
  pam_residual_warning=false
  if [[ $check_backup -eq 1 && -f "$backup_file" && ! -L "$backup_file" ]]; then
    pam_keep_backup=true
  fi
  pam_keyring_status=kept
  gnome_session_status=kept
  pam_login_base_status=kept
  polkit_status="needs-review"
  autologin_status=kept
  dm_status=kept
  [[ "$MACHINE_OWNER_UID" != unknown ]] || DRY_NEEDS_ROOT=true
  [[ $keyring_only -eq 1 ]] || preview_keep_home_state
  dry_warn_err "Warning: $issue Uninstall would stop before making changes."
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
    if [[ ! -L "$DM_STATE_FILE" ]] && dm_state_issue="$(state_file_type_problem "$DM_STATE_FILE")"; then
      preview_dm_state_blocked "$dm_state_issue."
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
  fi

  local gnome_pam_sed=() gnome_config_in_use=0 gnome_pam_issue="" pam_backup_issue=""
  local keyring_pam_sed=() keyring_pam_issue=""
  local disk_pw_sed=() disk_pw_hits=0 disk_pw_hook_files=() disk_pw_hook_unknown=0
  if [[ $keyring_only -eq 0 ]]; then
    local hook_paths=() hook_path=""
    initcpio_hook_files hook_paths
    for hook_path in "${hook_paths[@]}"; do
      if path_needs_sudo "$hook_path"; then
        disk_pw_hook_unknown=1
      elif [[ -e "$hook_path" || -L "$hook_path" ]]; then
        disk_pw_hook_files+=("$hook_path")
      fi
    done
  fi
  # The preview of --login-mode sets the variable where its command turns the setting off.
  if [[ $keyring_only -eq 0 || "${PREVIEW_DISK_PASSWORD_OFF:-}" == 1 ]]; then
    if [[ $pam_unknown -eq 0 && -f "$LOGIN_FILE" ]]; then
      local dp_line="" dp_hits="" dp_rc=0
      for dp_line in "${LIGHTXDM_DISK_PASSWORD_LINES[@]}"; do
        dp_rc=0
        dp_hits="$(grep -Fxc -- "$dp_line" "$LOGIN_FILE" 2>/dev/null)" || dp_rc=$?
        if [[ $dp_rc -eq 0 && "$dp_hits" =~ ^[1-9][0-9]*$ ]]; then
          dp_line="${dp_line//./\\.}"
          dp_line="${dp_line//\//\\/}"
          disk_pw_sed+=(-e "/^${dp_line//\[/\\[}\$/d")
          disk_pw_hits=$((disk_pw_hits + dp_hits))
        fi
      done
    fi
  fi
  local pam_plan="none" pam_residual_stream_cmd=() pam_residual_target="" has_residual_keyring=0 unproven_lines=""
  if [[ $pam_unknown -eq 0 ]]; then
    if [[ $keyring_only -eq 0 ]] && ! plan_gnome_pam_removal "$backup_file" 2>/dev/null; then
      preview_pam_needs_review "$gnome_pam_issue"
      return 0
    fi
    if [[ -f "$backup_file" && ! -L "$backup_file" ]]; then
      if [[ -e "$LOGIN_FILE" && ! -f "$LOGIN_FILE" ]]; then
        preview_pam_needs_review "$LOGIN_FILE is not a regular file."
        return 0
      elif [[ ! -e "$LOGIN_FILE" ]]; then
        if ! validate_missing_login_pam_backup "$backup_file" 2>/dev/null; then
          preview_pam_needs_review "$pam_backup_issue"
          return 0
        fi
        pam_plan="restore-backup"
        pam_residual_stream_cmd=(cat -- "$backup_file")
        pam_residual_target="$backup_file"
      elif [[ -f "$LOGIN_FILE" ]]; then
        if ! plan_keyring_pam_removal "$backup_file"; then
          preview_pam_needs_review "$keyring_pam_issue"
          return 0
        fi
        local all_sed=("${disk_pw_sed[@]}" "${gnome_pam_sed[@]}" "${keyring_pam_sed[@]}")
        local -a pam_stream_cmd=(cat -- "$LOGIN_FILE") pipe_status=()
        if [[ ${#all_sed[@]} -gt 0 ]]; then
          pam_stream_cmd=(sed "${all_sed[@]}" -- "$LOGIN_FILE")
        fi
        if "${pam_stream_cmd[@]}" 2>/dev/null | pam_matches_backup_stream "$backup_file" 2>/dev/null; then
          pipe_status=("${PIPESTATUS[@]}")
        else
          pipe_status=("${PIPESTATUS[@]}")
        fi
        if [[ ${pipe_status[1]} -ne 0 && ${pipe_status[1]} -ne 1 ]]; then
          preview_pam_needs_review "Cannot compare $LOGIN_FILE against $backup_file. Review $backup_file before uninstalling."
          return 0
        elif [[ ${pipe_status[0]} -ne 0 ]]; then
          preview_pam_needs_review "Cannot read $LOGIN_FILE to compare against $backup_file. Review $LOGIN_FILE before uninstalling."
          return 0
        elif [[ ${pipe_status[1]} -eq 0 ]]; then
          pam_plan="restore-backup"
          pam_residual_stream_cmd=(cat -- "$backup_file")
          pam_residual_target="$backup_file"
        else
          pam_plan="remove-lines-keep-backup"
          pam_residual_stream_cmd=("${pam_stream_cmd[@]}")
          pam_residual_target="$LOGIN_FILE"
        fi
      fi
    else
      pam_plan="skip-no-backup"
      if [[ -f "$LOGIN_FILE" ]]; then
        pam_residual_stream_cmd=(cat -- "$LOGIN_FILE")
        pam_residual_target="$LOGIN_FILE"
      fi
    fi

    if [[ $keyring_only -eq 1 && ${#pam_residual_stream_cmd[@]} -gt 0 ]]; then
      local -a residual_status=()
      if "${pam_residual_stream_cmd[@]}" 2>/dev/null | pam_has_keyring_rule 2>/dev/null; then
        residual_status=("${PIPESTATUS[@]}")
      else
        residual_status=("${PIPESTATUS[@]}")
      fi
      if [[ ${residual_status[0]} -ne 0 || ( ${residual_status[1]} -ne 0 && ${residual_status[1]} -ne 1 ) ]]; then
        preview_pam_needs_review "Cannot check $pam_residual_target for remaining PAM keyring rules. Review $pam_residual_target before uninstalling."
        return 0
      fi
      if [[ ${residual_status[1]} -eq 0 ]]; then
        has_residual_keyring=1
      fi
    fi
  fi

  # An unreadable PAM stack may still reference the GNOME config after rollback.
  local pam_cleanup_issue="" gnome_edit_copy=""
  if ! plan_pam_cleanup "$keyring_only" "$((pam_unknown || gnome_config_in_use))" 1; then
    preview_pam_needs_review "$pam_cleanup_issue"
    return 0
  fi

  local polkit_plan="" polkit_issue=""
  if [[ $keyring_only -eq 0 ]] && ! plan_polkit_rollback 1; then
    preview_polkit_needs_review "$polkit_issue" 1
    return 0
  fi

  if [[ $pam_unknown -eq 1 ]]; then
    pam_status="unknown-needs-root"
    DRY_NEEDS_ROOT=true
    local root_opts="--dry-run"
    [[ $keyring_only -eq 0 ]] || root_opts="--keyring-only --dry-run"
    dry_action "PAM ($LOGIN_FILE): unknown (needs root — inspect with: sudo $(script_cmd uninstall.sh) $root_opts)."
  fi

  if [[ $keyring_only -eq 0 ]]; then
    if [[ $pam_unknown -eq 0 && $disk_pw_hits -gt 0 ]]; then
      dry_action "Would turn off the disk password: remove $disk_pw_hits line(s) from $LOGIN_FILE."
    fi
    if [[ $disk_pw_hook_unknown -eq 1 ]]; then
      DRY_NEEDS_ROOT=true
      dry_action "Initramfs hook: unknown (needs root)."
    elif [[ ${#disk_pw_hook_files[@]} -gt 0 ]]; then
      dry_action "Would remove lightXDM initramfs hook (${disk_pw_hook_files[*]}) and rebuild initramfs images."
    fi
  fi

  if [[ $pam_unknown -eq 0 && "$pam_plan" == restore-backup ]]; then
    if ! restore_login_pam_backup "$backup_file" 1; then
      preview_pam_needs_review "Cannot check $backup_file for the GNOME PAM marker. Review $backup_file before uninstalling."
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
        if [[ -n "$gnome_edit_copy" ]]; then
          dry_action "Would save edited $GNOME_SESSION_TYPE_DEST to $gnome_edit_copy."
        fi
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
    if [[ "$pam_plan" == remove-lines-keep-backup ]]; then
      pam_status="remove-lines-keep-backup"
      pam_keep_backup=true
      if [[ $((gnome_hits + keyring_hits)) -eq 0 ]]; then
        dry_action "No lightXDM PAM lines in $LOGIN_FILE to remove; backup would be kept for review ($backup_file)."
      else
        dry_action "Would remove $((gnome_hits + keyring_hits)) lightXDM PAM line(s) from $LOGIN_FILE; backup would be kept for review ($backup_file)."
      fi
    elif [[ "$pam_plan" == skip-no-backup ]]; then
      pam_status="skip-no-backup"
      dry_action "No $backup_file found; would skip PAM restore."
      unproven_lines="$(unproven_keyring_lines_warning "$backup_file" "would keep")"
      [[ -z "$unproven_lines" ]] || dry_warn_err "$unproven_lines"
    fi
    if [[ $keyring_only -eq 0 && "$pam_keep_backup" == true ]]; then
      dry_note "$(kept_login_backup_hint "$backup_file")"
    fi
    if [[ $has_residual_keyring -eq 1 ]]; then
      pam_residual_warning=true
      [[ -n "$unproven_lines" ]] || dry_warn_err "Warning: $LOGIN_FILE would still configure PAM keyring unlock (lines lightXDM did not add); remove them by hand if you use autologin."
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
      autologin_recommended_cmd="$(script_cmd enable-autologin.sh) $(autologin_hint_user)"
      dry_note "To log in on TTY1 without a password, run: $autologin_recommended_cmd"
      # The JSON field is for scripts, which have no terminal.
      autologin_recommended_cmd="sudo $autologin_recommended_cmd"
    fi
    if [[ $DRY_RUN_JSON -eq 0 ]]; then
      return 0
    fi
  else

    local override_file="$override_dir/lightxdm-autologin.conf"
    local prompt_override="$override_dir/10-lightxdm-prompt.conf"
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
    elif path_needs_sudo "$override_file" || path_needs_sudo "$prompt_override" || path_needs_sudo "$legacy_override"; then
      autologin_status="unknown-needs-root"
      DRY_NEEDS_ROOT=true
      dry_action "TTY1 autologin ($override_dir): unknown (needs root)."
    else
      autologin_status="absent"
      local login_dropin tty1_login="${MACHINE_OWNER_FILE%/*}/tty1-login"
      login_dropin="$(tty1_login_dropin "$override_dir")" || true
      if dropin_preset_user "$override_file" >/dev/null; then
        if [[ -n "$login_dropin" ]]; then
          dry_action "Would remove the TTY1 preset-user drop-in $override_file."
        else
          dry_action "Would make TTY1 ask for the user name again (remove $override_file)."
        fi
        autologin_remove_files+=("$override_file")
        autologin_seen=1
      elif [[ -f "$override_file" || -L "$override_file" ]]; then
        dry_action "Would disable TTY1 autologin (remove $override_file)."
        autologin_remove_files+=("$override_file")
        autologin_seen=1
      fi
      if [[ -f "$override_file" && ! -L "$override_file" ]]; then
        dry_note "Would first save $override_file as $override_file.lightxdm-edited if you edited it."
      fi
      if [[ -e "$prompt_override" || -L "$prompt_override" ]]; then
        if is_lightxdm_prompt_dropin "$prompt_override"; then
          dry_action "Would remove TTY1 prompt drop-in: $prompt_override."
          autologin_remove_files+=("$prompt_override")
          autologin_seen=1
        else
          dry_action "Would keep $prompt_override (not written by lightXDM)."
          autologin_keep_files+=("$prompt_override")
        fi
      fi
      local tty1_picture
      for tty1_picture in "$tty1_login" "${MACHINE_OWNER_FILE%/*}"/tty1.issue "$TTY1_CACHE_DIR"; do
        [[ -e "$tty1_picture" || -L "$tty1_picture" ]] || continue
        if [[ -n "$login_dropin" ]]; then
          dry_action "Would keep the TTY1 picture $tty1_picture because $login_dropin still uses $tty1_login."
          autologin_keep_files+=("$tty1_picture")
        else
          dry_action "Would remove the TTY1 picture $tty1_picture."
          autologin_remove_files+=("$tty1_picture")
        fi
      done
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
        # Warnings about the outgoing drop-ins no longer apply.
        if [[ "$status_line" == Warning:* ]]; then
          if [[ "$status_line" == *" with a later ExecStart="* ||
            "$status_line" == *"switch the preset user on again with: "* ||
            "$status_line" == "Warning: autologin account "* ]]; then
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
          if [[ "$status_line" == "Note: could not verify "@("autologin account"|"preset user")" "* ]]; then
            continue
          fi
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

    case "$polkit_plan" in
      unknown-needs-root)
        polkit_status="unknown-needs-root"
        DRY_NEEDS_ROOT=true
        dry_action "Polkit rule ($POLKIT_RULE): unknown (needs root)."
        ;;
      restore-from-backup)
        polkit_status="restore-from-backup"
        dry_action "Would restore $POLKIT_RULE from backup (${POLKIT_RULE}.lightxdm.bak)."
        ;;
      save-edited-and-restore-from-backup)
        polkit_status="restore-from-backup"
        DRY_LAST_EDITED_DEST=""
        save_edited_dotfile "$POLKIT_RULE" 1
        polkit_edited_backup="$DRY_LAST_EDITED_DEST"
        dry_action "Would restore $POLKIT_RULE from backup (${POLKIT_RULE}.lightxdm.bak)."
        ;;
      restore-from-backup-unreadable)
        polkit_status="restore-from-backup-unreadable"
        DRY_NEEDS_ROOT=true
        dry_action "Would restore $POLKIT_RULE from backup (existing rule unreadable without root to check edits)."
        dry_action "Would restore $POLKIT_RULE from backup (${POLKIT_RULE}.lightxdm.bak)."
        ;;
      remove-absent-marker)
        polkit_status="remove-absent-marker"
        dry_action "Would remove ${POLKIT_RULE}.lightxdm.absent."
        ;;
      remove-with-absent)
        polkit_status="remove"
        dry_action "Would remove Polkit rule: $POLKIT_RULE."
        dry_action "Would remove ${POLKIT_RULE}.lightxdm.absent."
        ;;
      save-edited-and-remove-absent)
        DRY_LAST_EDITED_DEST=""
        save_edited_dotfile "$POLKIT_RULE" 1
        polkit_edited_backup="$DRY_LAST_EDITED_DEST"
        polkit_status="save-edited-and-remove-absent"
        dry_action "Would remove ${POLKIT_RULE}.lightxdm.absent."
        ;;
      remove)
        polkit_status="remove"
        dry_action "Would remove Polkit rule: $POLKIT_RULE."
        ;;
      keep)
        polkit_status="keep"
        dry_action "Would keep $POLKIT_RULE (not an unmodified lightXDM rule)."
        ;;
      absent)
        polkit_status="absent"
        dry_action "No Polkit rule found; would skip."
        ;;
    esac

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
  local keyring_only="$1" backup_file="$2" owner_blocked_issue="${3:-}" unowned_probe_issue="${4:-}" unowned_probe_reason="${5:-}"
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
  # shellcheck disable=SC2154  # shared_login is scoped in uninstall.sh main
  if [[ $shared_login -eq 1 ]]; then
    preview_shared_uninstall
  elif [[ -n "$owner_blocked_issue" ]]; then
    preview_owner_blocked "$owner_blocked_issue"
  elif [[ -n "$unowned_probe_issue" ]]; then
    if [[ "$unowned_probe_reason" == pam ]]; then
      preview_owner_blocked "$unowned_probe_issue" needs-review
    else
      preview_polkit_needs_review "$unowned_probe_issue"
    fi
  else
    pam_status=kept gnome_session_status=kept pam_login_base_status=kept pam_keyring_status=kept
    polkit_status=kept autologin_status=kept dm_status=kept
    [[ "$MACHINE_OWNER_UID" != unknown ]] || DRY_NEEDS_ROOT=true
  fi
  # Uninstall never removes what --pam-only --take-pacnew left beside LOGIN_FILE.
  local rollback_copy="${LOGIN_FILE}.lightxdm-pre-pacnew" rollback_prev
  case "$(pacnew_rollback_copy_state)" in
    regular | symlink)
      dry_note "$(printf 'Would keep %s, the rollback copy --pam-only --take-pacnew left; once %s works, remove it with: sudo rm -- %q' "$rollback_copy" "$LOGIN_FILE" "$rollback_copy")"
      ;;
    not-regular)
      dry_note "$(printf 'Would keep %s, the rollback copy --pam-only --take-pacnew left; it is not a regular file, so move it aside with: sudo mv -T --backup=numbered -- %q %q.lightxdm-moved' "$rollback_copy" "$rollback_copy" "$rollback_copy")"
      ;;
  esac
  while IFS= read -r rollback_prev; do
    dry_note "$(printf 'Would keep %s, an earlier rollback copy a failed --take-pacnew restore left; compare it with %s, then remove it with: sudo rm -- %q' "$rollback_prev" "$LOGIN_FILE" "$rollback_prev")"
  done < <(pacnew_rollback_prev_copies)
  if [[ $keyring_only -eq 0 && $preview_stopped -eq 0 ]]; then
    local home_cleanup_status=0 shared_status shared_unknown=0
    preview_home_dotfiles || home_cleanup_status=$?
    for shared_status in "$pam_status" "$gnome_session_status" "$pam_login_base_status" \
      "$pam_keyring_status" "$autologin_status" "$polkit_status" "$dm_status"; do
      if [[ "$shared_status" == unknown-needs-root || "$shared_status" == restore-from-backup-unreadable || "$shared_status" == needs-review ]]; then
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
  json_printf_or_null '  "target_home": %s,\n' "$target_home_val"
  json_printf '  "login_file": %s,\n' "$LOGIN_FILE"
  printf '  "needs_root": %s,\n' "$DRY_NEEDS_ROOT"
  printf '  "pam": {\n'
  json_printf '    "status": %s,\n' "$pam_status"
  json_printf '    "backup_file": %s,\n' "$backup_file"
  printf '    "gnome_lines_to_remove": %d,\n' "$gnome_hits"
  printf '    "lightxdm_lines_to_remove": %d,\n' "$((gnome_hits + keyring_hits))"
  printf '    "keep_backup": %s,\n' "$pam_keep_backup"
  printf '    "residual_keyring_warning": %s\n' "$pam_residual_warning"
  printf '  },\n'
  printf '  "gnome_session_type": {\n'
  json_printf '    "path": %s,\n' "$GNOME_SESSION_TYPE_DEST"
  json_printf '    "status": %s\n' "$gnome_session_status"
  printf '  },\n'
  printf '  "pam_keyring_state": {\n'
  json_printf '    "path": %s,\n' "$PAM_KEYRING_STATE"
  json_printf '    "status": %s\n' "$pam_keyring_status"
  printf '  },\n'
  printf '  "pam_login_base_state": {\n'
  json_printf '    "path": %s,\n' "$PAM_LOGIN_BASE_STATE"
  json_printf '    "status": %s\n' "$pam_login_base_status"
  printf '  },\n'
  printf '  "polkit": {\n'
  json_printf '    "path": %s,\n' "$POLKIT_RULE"
  json_printf '    "status": %s,\n' "$polkit_status"
  json_printf_or_null '    "edited_backup": %s\n' "$polkit_edited_backup"
  printf '  },\n'
  printf '  "autologin": {\n'
  json_printf '    "override_dir": %s,\n' "$override_dir"
  json_printf '    "status": %s,\n' "$autologin_status"
  printf '    "remove_files": '
  print_json_string_array "${autologin_remove_files[@]}"
  printf ',\n'
  printf '    "keep_files": '
  print_json_string_array "${autologin_keep_files[@]}"
  printf ',\n'
  json_printf_or_null '    "recommended_command": %s\n' "$autologin_recommended_cmd"
  printf '  },\n'
  printf '  "display_managers": {\n'
  json_printf '    "state_file": %s,\n' "$DM_STATE_FILE"
  json_printf '    "status": %s,\n' "$dm_status"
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
  json_printf_or_null '    "dir": %s,\n' "$state_dir_val"
  json_printf '    "status": %s,\n' "$state_status_val"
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
