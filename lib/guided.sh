#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2025-2026 Eser KUBALI
# SPDX-License-Identifier: GPL-3.0-or-later
# lib/guided.sh: Interactive guided onboarding wizard

# Interactive first-run guided onboarding wizard: preflight -> desktop/custom session -> keyring/autologin -> shell hook -> GPG pinentry -> dry-run preview -> confirm.
run_guided_wizard() {
  local dry_run="${1:-0}"
  resolve_desktop_user || return 1
  local detected_des=()
  local _CUSTOM_SESSION_ENTRIES=() _CUSTOM_SESSION_TYPES=() _CUSTOM_SESSION_NAMES=() _CUSTOM_SESSION_LABELS=()
  local _PREFLIGHT_DM_AUTOLOGIN_DM="" _PREFLIGHT_DM_AUTOLOGIN_USER=""
  local _PREFLIGHT_DM_SESSION_DM="" _PREFLIGHT_DM_SESSION_ID="" _PREFLIGHT_DM_SESSION_ENTRY=""
  if ! run_preflight_checks; then
    log "Preflight checks failed; resolve the blocker(s) above before running --guided."
    return 1
  fi

  local existing_de="" pending_de=""
  # shellcheck disable=SC2034  # scoped for read_install_choices in lib/choices.sh
  local SAVED_CHOICES_DE="" SAVED_CHOICES_NO_PACKAGES="" SAVED_CHOICES_PACKAGES="" SAVED_CHOICES_KEYRING="" SAVED_CHOICES_NO_KEYRING=""
  if read_install_choices; then
    existing_de="$SAVED_CHOICES_DE"
  fi
  # shellcheck disable=SC2034  # scoped for read_install_pending in lib/choices.sh
  local INSTALL_PENDING_DE="" INSTALL_PENDING_UPDATE="" INSTALL_PENDING_STARTED=""
  if read_install_pending &&
    [[ "$INSTALL_PENDING_UPDATE" == 0 && -n "$INSTALL_PENDING_DE" && "$INSTALL_PENDING_DE" != "$existing_de" ]]; then
    pending_de="$INSTALL_PENDING_DE"
  fi

  local -a builtin_ids=(plasma gnome budgie xfce lxqt lxde mate cinnamon i3)
  local -a builtin_descs=(
    "plasma (Wayland)"
    "gnome (Wayland — note: cannot lock screen without GDM)"
    "budgie (Wayland)"
    "xfce (X11)"
    "lxqt (X11)"
    "lxde (X11)"
    "mate (X11)"
    "cinnamon (X11)"
    "i3 (X11)"
  )

  printf '\n--- lightXDM Guided Onboarding ---\n'
  if [[ -n "$pending_de" ]]; then
    local install_cmd="" pending_cmd="" saved_cmd=""
    install_cmd="$(script_cmd install.sh)"
    pending_cmd="$(install_de_command "$install_cmd" "$pending_de")"
    if [[ -n "$existing_de" ]]; then
      saved_cmd="$(saved_install_command "$install_cmd" "$existing_de")"
      log "Note: an install for de=$pending_de did not finish (saved: de=$existing_de); press 'q' to quit and finish: $pending_cmd $PENDING_OPTIONS_NOTE, or keep de=$existing_de: $saved_cmd."
    else
      log "Note: an install for de=$pending_de did not finish; press 'q' to quit and finish: $pending_cmd $PENDING_OPTIONS_NOTE."
    fi
  elif [[ -n "$existing_de" ]]; then
    log "Note: existing lightXDM setup detected for $existing_de (press 'q' to quit and use the command in the \"Existing setup\" line above instead)."
  fi

  local chosen_kind="" chosen_de="" chosen_entry="" chosen_type=""
  local -a menu_kinds=() menu_values=() menu_types=() menu_labels=()
  local idx=0 cand

  for cand in "${detected_des[@]}"; do
    menu_kinds+=(builtin)
    menu_values+=("$cand")
    menu_types+=("")
    if [[ "$cand" == gnome ]]; then
      menu_labels+=("$cand (detected built-in desktop; note: cannot lock screen without GDM)")
    else
      menu_labels+=("$cand (detected built-in desktop)")
    fi
  done

  for ((idx = 0; idx < ${#_CUSTOM_SESSION_ENTRIES[@]}; idx++)); do
    menu_kinds+=(custom)
    menu_values+=("${_CUSTOM_SESSION_ENTRIES[$idx]}")
    menu_types+=("${_CUSTOM_SESSION_TYPES[$idx]}")
    menu_labels+=("${_CUSTOM_SESSION_NAMES[$idx]} (${_CUSTOM_SESSION_ENTRIES[$idx]} — ready custom ${_CUSTOM_SESSION_TYPES[$idx]} session)")
  done

  if [[ -n "$_PREFLIGHT_DM_SESSION_DM" ]]; then
    local dm_idx=-1
    if [[ -n "$_PREFLIGHT_DM_SESSION_ENTRY" ]]; then
      for ((idx = 0; idx < ${#menu_kinds[@]}; idx++)); do
        if [[ "${menu_kinds[$idx]}" == custom && "${menu_values[$idx]}" == "$_PREFLIGHT_DM_SESSION_ENTRY" ]]; then
          dm_idx=$idx
          break
        fi
      done
    elif [[ -n "$_PREFLIGHT_DM_SESSION_ID" ]]; then
      for ((idx = 0; idx < ${#menu_kinds[@]}; idx++)); do
        if [[ "${menu_kinds[$idx]}" == builtin && "${menu_values[$idx]}" == "$_PREFLIGHT_DM_SESSION_ID" ]]; then
          dm_idx=$idx
          break
        fi
      done
    fi
    if [[ $dm_idx -ge 0 ]]; then
      local dm_kind="${menu_kinds[$dm_idx]}" dm_val="${menu_values[$dm_idx]}" dm_type="${menu_types[$dm_idx]}"
      local dm_label="${menu_labels[$dm_idx]} (your current $_PREFLIGHT_DM_SESSION_DM session)"
      menu_kinds=("$dm_kind" "${menu_kinds[@]:0:$dm_idx}" "${menu_kinds[@]:$((dm_idx + 1))}")
      menu_values=("$dm_val" "${menu_values[@]:0:$dm_idx}" "${menu_values[@]:$((dm_idx + 1))}")
      menu_types=("$dm_type" "${menu_types[@]:0:$dm_idx}" "${menu_types[@]:$((dm_idx + 1))}")
      menu_labels=("$dm_label" "${menu_labels[@]:0:$dm_idx}" "${menu_labels[@]:$((dm_idx + 1))}")
    fi
  fi

  local has_discovered=0
  if [[ ${#menu_kinds[@]} -gt 0 ]]; then
    has_discovered=1
    menu_kinds+=(choose-builtin)
    menu_values+=("")
    menu_types+=("")
    menu_labels+=("Choose another built-in desktop to install packages for")
  else
    for ((idx = 0; idx < ${#builtin_ids[@]}; idx++)); do
      menu_kinds+=(builtin)
      menu_values+=("${builtin_ids[$idx]}")
      menu_types+=("")
      menu_labels+=("${builtin_descs[$idx]}")
    done
  fi

  local reply="" pick_idx=0 gnome_confirm=""
  while true; do
    printf '\nStep 1 — Select a desktop or custom session:\n'
    for ((idx = 0; idx < ${#menu_labels[@]}; idx++)); do
      printf '  %d) %s\n' "$((idx + 1))" "${menu_labels[$idx]}"
    done
    printf '  q) Quit\n'
    printf 'Choice [1-%d, or q]: ' "${#menu_labels[@]}"
    if ! IFS= read -r reply; then
      log "Input closed (EOF) during guided setup; no changes were made."
      return 1
    fi
    case "$reply" in
      q | Q | quit | QUIT)
        log "Cancelled by user; no changes were made."
        return 0
        ;;
      "" | *[!0123456789]*)
        printf 'Invalid selection (%s); enter 1-%d or q.\n' "$reply" "${#menu_labels[@]}"
        continue
        ;;
    esac
    if [[ ${#reply} -gt 9 ]]; then
      printf 'Selection out of range (%s); enter 1-%d or q.\n' "$reply" "${#menu_labels[@]}"
      continue
    fi
    pick_idx=$((10#$reply))
    if ((pick_idx < 1 || pick_idx > ${#menu_labels[@]})); then
      printf 'Selection out of range (%s); enter 1-%d or q.\n' "$reply" "${#menu_labels[@]}"
      continue
    fi
    pick_idx=$((pick_idx - 1))
    chosen_kind="${menu_kinds[$pick_idx]}"
    if [[ "$chosen_kind" == choose-builtin ]]; then
      local bi_picked=0 bi_hint=" or q"
      [[ $has_discovered -eq 1 ]] && bi_hint=", b, or q"
      while true; do
        printf '\nBuilt-in desktops:\n'
        for ((idx = 0; idx < ${#builtin_ids[@]}; idx++)); do
          printf '  %d) %s\n' "$((idx + 1))" "${builtin_descs[$idx]}"
        done
        [[ $has_discovered -eq 1 ]] && printf '  b) Back\n'
        printf '  q) Quit\n'
        printf 'Choice [1-%d%s]: ' "${#builtin_ids[@]}" "$([[ $has_discovered -eq 1 ]] && printf ', b, q' || printf ', q')"
        if ! IFS= read -r reply; then
          log "Input closed (EOF) during guided setup; no changes were made."
          return 1
        fi
        case "$reply" in
          q | Q | quit | QUIT)
            log "Cancelled by user; no changes were made."
            return 0
            ;;
          b | B | back | BACK)
            if [[ $has_discovered -eq 1 ]]; then
              bi_picked=2
              break
            fi
            ;;
          "" | *[!0123456789]*)
            printf 'Invalid selection (%s); enter 1-%d%s.\n' "$reply" "${#builtin_ids[@]}" "$bi_hint"
            continue
            ;;
          *)
            if [[ ${#reply} -gt 9 ]]; then
              printf 'Selection out of range (%s); enter 1-%d%s.\n' "$reply" "${#builtin_ids[@]}" "$bi_hint"
              continue
            fi
            local bi_idx=$((10#$reply))
            if ((bi_idx >= 1 && bi_idx <= ${#builtin_ids[@]})); then
              chosen_kind="builtin"
              chosen_de="${builtin_ids[$((bi_idx - 1))]}"
              chosen_entry=""
              chosen_type=""
              bi_picked=1
              break
            fi
            printf 'Selection out of range (%s); enter 1-%d%s.\n' "$reply" "${#builtin_ids[@]}" "$bi_hint"
            continue
            ;;
        esac
      done
      [[ $bi_picked -eq 2 ]] && continue
    elif [[ "$chosen_kind" == builtin ]]; then
      chosen_de="${menu_values[$pick_idx]}"
      chosen_entry=""
      chosen_type=""
    else
      chosen_entry="${menu_values[$pick_idx]}"
      chosen_type="${menu_types[$pick_idx]}"
      chosen_de=""
    fi

    if [[ "$chosen_kind" == builtin && "$chosen_de" == gnome ]]; then
      printf '\nNote: GNOME cannot lock the screen without GDM (see %s).\n' "$(doc_path installation.md)"
      while true; do
        printf 'Continue with gnome? [Y/n]: '
        if ! IFS= read -r gnome_confirm; then
          log "Input closed (EOF) during guided setup; no changes were made."
          return 1
        fi
        case "$gnome_confirm" in
          "" | y | Y | yes | YES) break ;;
          n | N | no | NO) chosen_kind=""; break ;;
          q | Q | quit | QUIT)
            log "Cancelled by user; no changes were made."
            return 0
            ;;
          *) printf 'Please enter y or n.\n' ;;
        esac
      done
      [[ -n "$chosen_kind" ]] || continue
    fi
    break
  done
  local lock_note=""
  if { [[ "$chosen_type" == x11 ]] || light_locker_target "$chosen_de"; } && light_locker_note lock_note; then
    printf '\nNote: %s.\n' "$lock_note"
  fi

  local chosen_uwsm=0
  if [[ "$chosen_kind" == custom && "$chosen_type" == wayland ]] && session_command_exists uwsm; then
    local custom_id="" custom_tmpl=""
    # shellcheck disable=SC2034  # scoped for parse_desktop_session_entry in lib/sessions.sh
    local SESSION_ENTRY_NAME="" SESSION_ENTRY_EXEC_LINE="" SESSION_ENTRY_EXEC_CMD=""
    # shellcheck disable=SC2034  # scoped for parse_desktop_session_entry in lib/sessions.sh
    local SESSION_ENTRY_DESKTOP="" SESSION_ENTRY_TRY_EXEC=""
    # shellcheck disable=SC2034  # scoped for parse_desktop_session_entry in lib/sessions.sh
    local SESSION_ENTRY_HIDDEN=0 SESSION_ENTRY_NO_DISPLAY=0 SESSION_ENTRY_ERROR=""
    custom_id="$(suggest_custom_session_id "$chosen_entry")"
    custom_tmpl="$HOME/.config/lightxdm/.wayland-session-$custom_id"
    if [[ ! -e "$custom_tmpl" && ! -L "$custom_tmpl" ]] &&
      parse_desktop_session_entry "$chosen_entry" &&
      [[ "$SESSION_ENTRY_EXEC_CMD" != "uwsm" && "$SESSION_ENTRY_EXEC_CMD" != */uwsm ]]; then
      while true; do
        printf 'Start the compositor through uwsm (--uwsm)? [y/N]: '
        if ! IFS= read -r reply; then
          log "Input closed (EOF) during guided setup; no changes were made."
          return 1
        fi
        case "$reply" in
          y | Y | yes | YES) chosen_uwsm=1; break ;;
          "" | n | N | no | NO) chosen_uwsm=0; break ;;
          q | Q | quit | QUIT)
            log "Cancelled by user; no changes were made."
            return 0
            ;;
          *) printf 'Please enter y or n.\n' ;;
        esac
      done
    fi
  fi

  # shellcheck disable=SC2034  # scoped for plan_install_owner in lib/owner.sh
  local shared_login=0 claim_owner=0 claim_pending=0 install_uid="" OWNER_NOTE=""
  plan_install_owner 1 1 || return 1

  local chosen_keyring="" chosen_no_keyring="" chosen_login="" chosen_picture=""
  local dm_autologin_dm="" dm_autologin_suffix=""
  if [[ -n "$_PREFLIGHT_DM_AUTOLOGIN_DM" && -n "$DESKTOP_USER" && "$_PREFLIGHT_DM_AUTOLOGIN_USER" == "$DESKTOP_USER" ]]; then
    dm_autologin_dm="$_PREFLIGHT_DM_AUTOLOGIN_DM"
    dm_autologin_suffix=" (matches your current $dm_autologin_dm autologin)"
  fi
  if [[ $shared_login -eq 0 ]]; then
    printf '\n%s\nSkipping login and keyring settings (home files only).\n' "$OWNER_NOTE"
  elif [[ "$chosen_kind" == custom ]]; then
    chosen_login=--password-login
    while true; do
      printf '\nStep 2 — Login and keyring unlock for %s:\n' "$chosen_entry"
      if [[ -n "$dm_autologin_dm" ]]; then
        printf 'Note: %s currently logs %s in without a password; pick 4 to keep that on TTY1 (the keyring will not unlock by itself), or keep 1 for password login.\n' \
          "$dm_autologin_dm" "$DESKTOP_USER"
      fi
      printf '  1) Password login at TTY1 + GNOME Keyring auto-unlock (default)\n'
      printf '  2) Password login at TTY1 + KWallet auto-unlock (--keyring kwallet)\n'
      printf '  3) Password login at TTY1 without keyring PAM setup (--no-keyring)\n'
      printf '  4) Passwordless TTY1 autologin (--no-keyring --autologin; keyring cannot auto-unlock)%s\n' "$dm_autologin_suffix"
      printf '  5) As 1, but TTY1 asks only for your password, under the Arch Linux logo (--picture arch)\n'
      printf '  6) As 1, but TTY1 asks only for your password, under a picture of Tux (--picture tux)\n'
      printf 'Choice [1-6, default 1, q to quit]: '
      if ! IFS= read -r reply; then
        log "Input closed (EOF) during guided setup; no changes were made."
        return 1
      fi
      case "$reply" in
        "" | 1) break ;;
        2) chosen_keyring="kwallet"; break ;;
        3) chosen_no_keyring=1; break ;;
        4) chosen_no_keyring=1; chosen_login=--autologin; break ;;
        5) chosen_picture=arch; break ;;
        6) chosen_picture=tux; break ;;
        q | Q | quit | QUIT)
          log "Cancelled by user; no changes were made."
          return 0
          ;;
        *) printf 'Invalid choice (%s); enter 1-6 or q.\n' "$reply" ;;
      esac
    done
  else
    chosen_login=--password-login
    local unlock_label="GNOME Keyring"
    [[ "$chosen_de" == plasma ]] && unlock_label="KWallet"
    while true; do
      printf '\nStep 2 — Login and keyring unlock for %s:\n' "$chosen_de"
      if [[ -n "$dm_autologin_dm" ]]; then
        printf 'Note: %s currently logs %s in without a password; pick 3 to keep that on TTY1 (the keyring will not unlock by itself), or keep 1 for password login.\n' \
          "$dm_autologin_dm" "$DESKTOP_USER"
      fi
      printf '  1) Password login at TTY1 + %s auto-unlock (recommended)\n' "$unlock_label"
      printf '  2) Password login at TTY1 without keyring PAM setup (--no-keyring)\n'
      printf '  3) Passwordless TTY1 autologin (--no-keyring --autologin; keyring cannot auto-unlock)%s\n' "$dm_autologin_suffix"
      printf '  4) As 1, but TTY1 asks only for your password, under the Arch Linux logo (--picture arch)\n'
      printf '  5) As 1, but TTY1 asks only for your password, under a picture of Tux (--picture tux)\n'
      printf 'Choice [1-5, default 1, q to quit]: '
      if ! IFS= read -r reply; then
        log "Input closed (EOF) during guided setup; no changes were made."
        return 1
      fi
      case "$reply" in
        "" | 1) break ;;
        2) chosen_no_keyring=1; break ;;
        3) chosen_no_keyring=1; chosen_login=--autologin; break ;;
        4) chosen_picture=arch; break ;;
        5) chosen_picture=tux; break ;;
        q | Q | quit | QUIT)
          log "Cancelled by user; no changes were made."
          return 0
          ;;
        *) printf 'Invalid choice (%s); enter 1-5 or q.\n' "$reply" ;;
      esac
    done
  fi

  local chosen_setup_shell="" login_shell="" hook_kind="" hook_display="" hook_action="Configure"
  local SHELL_HOOK_STATUS_LOGIN_SHELL="" SHELL_HOOK_STATUS_KIND="" SHELL_HOOK_STATUS_PATH=""
  # shellcheck disable=SC2034  # scoped for inspect_shell_hook_status in lib/status.sh
  local SHELL_HOOK_STATUS_DISPLAY="" SHELL_HOOK_STATUS_STATE="" SHELL_HOOK_STATUS_TEXT=""
  inspect_shell_hook_status "$DESKTOP_USER"
  login_shell="$SHELL_HOOK_STATUS_LOGIN_SHELL"
  case "$SHELL_HOOK_STATUS_KIND" in
    zsh | fish) hook_kind="$SHELL_HOOK_STATUS_KIND" ;;
  esac
  if [[ -n "$hook_kind" ]]; then
    local zdotdir_note=""
    if [[ "$hook_kind" == zsh ]] && zdotdir_note="$(unseen_zdotdir_note)"; then
      printf '\nNote: %s\n' "$zdotdir_note"
    elif [[ "$SHELL_HOOK_STATUS_STATE" == "outside-home" ]]; then
      printf '\nNote: %s uses an out-of-home config directory; add TTY1 snippet manually with %s --shell-snippet %s\n' \
        "$login_shell" "$(script_cmd install.sh)" "$hook_kind"
    elif [[ "$SHELL_HOOK_STATUS_STATE" == "custom" ]] ||
      { [[ "$SHELL_HOOK_STATUS_STATE" == "managed" ]] && managed_shell_hook_is_current "$hook_kind" "$SHELL_HOOK_STATUS_PATH"; }; then
      printf '\nLogin shell TTY1 hook already present in %s.\n' "$SHELL_HOOK_STATUS_DISPLAY"
    else
      hook_display="$SHELL_HOOK_STATUS_DISPLAY"
      [[ "$SHELL_HOOK_STATUS_STATE" == "managed" ]] && hook_action="Update older"
      local shell_validate_err=""
      if shell_validate_err="$(validate_setup_shell "$hook_kind" "$dry_run" 2>&1)"; then
        printf '\nStep 3 — Login shell TTY1 hook (%s):\n' "$login_shell"
        while true; do
          printf '%s auto-start hook in %s (--setup-shell %s)? [Y/n]: ' "$hook_action" "$hook_display" "$hook_kind"
          if ! IFS= read -r reply; then
            log "Input closed (EOF) during guided setup; no changes were made."
            return 1
          fi
          case "$reply" in
            "" | y | Y | yes | YES) chosen_setup_shell="$hook_kind"; break ;;
            n | N | no | NO) chosen_setup_shell=none; break ;;
            q | Q | quit | QUIT)
              log "Cancelled by user; no changes were made."
              return 0
              ;;
            *) printf 'Please enter y or n.\n' ;;
          esac
        done
      else
        printf '\n'
        [[ -n "$shell_validate_err" ]] && printf '%s\n' "$shell_validate_err" >&2
        # The message for an ambiguous file names the way on; a snippet beside the user's own block does not help.
        [[ "$SHELL_HOOK_STATUS_STATE" == ambiguous ]] ||
          printf 'Note: cannot auto-configure %s (see warning above); add TTY1 snippet manually with %s --shell-snippet %s\n' \
            "$hook_display" "$(script_cmd install.sh)" "$hook_kind"
      fi
    fi
  fi

  local chosen_setup_gpg="" chosen_gpg_ssh=0
  local gpg_dir="${GNUPGHOME:-${HOME%/}/.gnupg}"
  if command -v gpg >/dev/null 2>&1 && [[ -d "$gpg_dir" ]]; then
    local gpg_backend="" gpg_arg=""
    if [[ -n "$chosen_keyring" ]]; then
      gpg_backend="$chosen_keyring"
    elif [[ "$chosen_kind" == builtin ]] && gpg_backend="$(builtin_de_keyring_backend "$chosen_de" 2>/dev/null)"; then
      :
    else
      gpg_backend="gnome"
    fi
    if [[ "$chosen_no_keyring" == 1 ]]; then
      gpg_arg="$gpg_backend"
    else
      gpg_arg="auto"
    fi

    local -A gpg_gate=()
    if ! validate_setup_gpg gpg_gate "$gpg_backend" 1 0 "" "" 1 >/dev/null 2>&1; then
      :
    elif [[ ( "$chosen_no_keyring" == 1 || "$chosen_kind" == custom || $shared_login -eq 0 ) && -n "$(_gpg_pinentry_lacks "${gpg_gate[pinentry_bin]}")" ]]; then
      # This run installs no keyring that would bring the library (a custom session installs no packages): the setup would
      # change nothing.
      :
    elif [[ "${gpg_gate[kind]}" == managed ]]; then
      local gpg_line="" gpg_in_block=0 gpg_block_pin="" gpg_block_backend=""
      if [[ "${gpg_gate[marker_rc]}" -eq 2 ]]; then
        while IFS= read -r gpg_line || [[ -n "$gpg_line" ]]; do
          if [[ "$gpg_line" == "$GPG_CONF_BEGIN" ]]; then
            gpg_in_block=1
          elif [[ "$gpg_line" == "$GPG_CONF_END" ]]; then
            gpg_in_block=0
          elif [[ $gpg_in_block -eq 1 ]]; then
            if [[ "$gpg_line" =~ ^[[:space:]]*pinentry-program[[:space:]]+(.*[^[:space:]]) ]]; then
              gpg_block_pin="${BASH_REMATCH[1]}"
              if [[ "$gpg_block_pin" == \"* ]]; then
                gpg_block_pin="${gpg_block_pin#\"}"
                gpg_block_pin="${gpg_block_pin%\"}"
              fi
              [[ "$gpg_block_pin" != \~/* ]] || gpg_block_pin="${HOME%/}/${gpg_block_pin#\~/}"
            elif [[ "$gpg_line" =~ ^[[:space:]]*pinentry-program[[:space:]]*$ ]]; then
              gpg_block_pin=""
            fi
          fi
        done <"${gpg_gate[target]}"
        if [[ -n "$gpg_block_pin" ]]; then
          if [[ "$gpg_block_pin" == "${gpg_gate[pinentry_bin]}" ]]; then
            gpg_block_backend="${gpg_gate[backend]}"
          elif [[ "$gpg_block_pin" == "${PINENTRY_QT_BIN:-/usr/bin/pinentry-qt}" || "$gpg_block_pin" == *pinentry-qt* || "$gpg_block_pin" == *kwallet* ]]; then
            gpg_block_backend="kwallet"
          elif [[ "$gpg_block_pin" == "${PINENTRY_GNOME_BIN:-/usr/bin/pinentry-gnome3}" || "$gpg_block_pin" == *pinentry-gnome* ]]; then
            gpg_block_backend="gnome"
          fi
        fi
      fi

      if [[ "$gpg_block_backend" != "$gpg_backend" ]]; then
        local gpg_action="Configure"
        [[ "${gpg_gate[marker_rc]}" -eq 2 ]] && gpg_action="Update"
        printf '\nStep 4 — GPG passphrase prompts:\n'
        while true; do
          printf '%s %s pinentry in ~/%s (--setup-gpg %s)? [Y/n]: ' "$gpg_action" "$gpg_backend" "${gpg_gate[rel]}" "$gpg_arg"
          if ! IFS= read -r reply; then
            log "Input closed (EOF) during guided setup; no changes were made."
            return 1
          fi
          case "$reply" in
            "" | y | Y | yes | YES) chosen_setup_gpg="$gpg_arg"; break ;;
            n | N | no | NO) chosen_setup_gpg=""; break ;;
            q | Q | quit | QUIT)
              log "Cancelled by user; no changes were made."
              return 0
              ;;
            *) printf 'Please enter y or n.\n' ;;
          esac
        done
        if [[ -n "$chosen_setup_gpg" ]]; then
          while true; do
            printf 'Also use gpg-agent as your SSH agent (--gpg-ssh)? [y/N]: '
            if ! IFS= read -r reply; then
              log "Input closed (EOF) during guided setup; no changes were made."
              return 1
            fi
            case "$reply" in
              y | Y | yes | YES) chosen_gpg_ssh=1; break ;;
              "" | n | N | no | NO) chosen_gpg_ssh=0; break ;;
              q | Q | quit | QUIT)
                log "Cancelled by user; no changes were made."
                return 0
                ;;
              *) printf 'Please enter y or n.\n' ;;
            esac
          done
        fi
      fi
    elif [[ "${gpg_gate[kind]}" == replace ]]; then
      local gpg_line="" gpg_in_block=0 gpg_unmanaged_pin=""
      gpg_arg="$gpg_backend"
      while IFS= read -r gpg_line || [[ -n "$gpg_line" ]]; do
        if [[ "$gpg_line" == "$GPG_CONF_BEGIN" ]]; then
          gpg_in_block=1
        elif [[ "$gpg_line" == "$GPG_CONF_END" ]]; then
          gpg_in_block=0
        elif [[ $gpg_in_block -eq 1 && "$gpg_line" =~ ^[[:space:]]*enable-ssh-support[[:space:]]*$ ]]; then
          gpg_arg="$gpg_backend --gpg-ssh"
        elif [[ $gpg_in_block -eq 0 && "$gpg_line" =~ ^[[:space:]]*pinentry-program[[:space:]]+(.*[^[:space:]]) ]]; then
          gpg_unmanaged_pin="${BASH_REMATCH[1]}"
        fi
      done <"${gpg_gate[target]}"
      printf '\nStep 4 skipped: ~/%s already sets pinentry-program%s; to replace it, run: %s --setup-gpg %s --gpg-replace-pinentry\n' \
        "${gpg_gate[rel]}" "${gpg_unmanaged_pin:+ $gpg_unmanaged_pin}" "$(script_cmd install.sh)" "$gpg_arg"
    fi
  fi

  local -a guided_args=()
  if [[ "$chosen_kind" == custom ]]; then
    guided_args+=(--install-session "$chosen_entry")
    [[ "$chosen_type" == wayland ]] && guided_args+=(--wayland)
    [[ $chosen_uwsm -eq 1 ]] && guided_args+=(--uwsm)
    [[ -n "$chosen_keyring" ]] && guided_args+=(--keyring "$chosen_keyring")
  else
    guided_args+=(--de "$chosen_de")
  fi
  [[ "$chosen_no_keyring" == 1 ]] && guided_args+=(--no-keyring)
  [[ -n "$chosen_login" ]] && guided_args+=("$chosen_login")
  [[ -n "$chosen_picture" ]] && guided_args+=(--picture "$chosen_picture")
  [[ -n "$chosen_setup_shell" ]] && guided_args+=(--setup-shell "$chosen_setup_shell")
  [[ -n "$chosen_setup_gpg" ]] && guided_args+=(--setup-gpg "$chosen_setup_gpg")
  [[ $chosen_gpg_ssh -eq 1 ]] && guided_args+=(--gpg-ssh)

  local cmd_preview="" arg=""
  cmd_preview="$(script_cmd install.sh)"
  for arg in "${guided_args[@]}"; do
    printf -v cmd_preview '%s %q' "$cmd_preview" "$arg"
  done

  printf '\n--- Review & Preview ---\n'
  printf 'Equivalent command: %s\n\n' "$cmd_preview"
  local preview_rc=0
  main "${guided_args[@]}" --dry-run || preview_rc=$?
  [[ $preview_rc -eq 0 ]] || return "$preview_rc"

  if [[ $dry_run -eq 1 ]]; then
    log "Guided dry run complete; no changes were made."
    return 0
  fi

  printf '\nApply these changes now? [y/N]: '
  if ! IFS= read -r reply; then
    log "Cancelled by user; no changes were made."
    return 0
  fi
  case "$reply" in
    y | Y | yes | YES)
      log "Running: $cmd_preview"
      main "${guided_args[@]}"
      return $?
      ;;
    *)
      log "Cancelled by user; no changes were made."
      return 0
      ;;
  esac
}
