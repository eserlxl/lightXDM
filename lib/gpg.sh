#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2025-2026 Eser KUBALI
# SPDX-License-Identifier: GPL-3.0-or-later
# lib/gpg.sh: GPG pinentry and agent configuration

_gpg_conf_relpath() {
  local strict="${1:-1}"
  if [[ -n "${GNUPGHOME:-}" && "$GNUPGHOME" != /* ]]; then
    [[ $strict -eq 1 ]] && log "Refusing relative GNUPGHOME path ($GNUPGHOME): expected an absolute path inside HOME."
    return 1
  fi
  _resolve_env_shell_hook_relpath "${GNUPGHOME:-}" "GNUPGHOME" ".gnupg/gpg-agent.conf" "gpg-agent.conf" "$strict"
}

_gpg_pinentry_bin() {
  case "$1" in
    gnome) printf '%s\n' "${PINENTRY_GNOME_BIN:-/usr/bin/pinentry-gnome3}" ;;
    kwallet) printf '%s\n' "${PINENTRY_QT_BIN:-/usr/bin/pinentry-qt}" ;;
    *) return 1 ;;
  esac
}

_check_gpg_pinentry_bin() {
  local pinentry_bin="$1" preview="$2"
  if [[ ! -f "$pinentry_bin" || ! -x "$pinentry_bin" ]]; then
    if [[ $preview -eq 0 ]]; then
      log "ERROR: Pinentry executable not found or not executable: $pinentry_bin. Install 'pinentry' (for example: sudo pacman -S pinentry) and re-run."
      return 1
    fi
    log "WARNING: Pinentry executable not found: $pinentry_bin (install 'pinentry' before applying)."
  fi
}

resolve_setup_gpg() {
  local spec="$1" context_de="${2:-}" context_keyring="${3:-}"
  # shellcheck disable=SC2034  # scoped for read_install_choices in install.sh
  local SAVED_CHOICES_DE="" SAVED_CHOICES_NO_PACKAGES="" SAVED_CHOICES_PACKAGES="" SAVED_CHOICES_KEYRING="" SAVED_CHOICES_NO_KEYRING=""
  case "$spec" in
    gnome | kwallet | remove)
      printf '%s\n' "$spec"
      return 0
      ;;
    auto)
      if [[ "$context_keyring" == "gnome" || "$context_keyring" == "kwallet" ]]; then
        printf '%s\n' "$context_keyring"
        return 0
      fi
      if [[ -n "$context_de" ]]; then
        local de_backend=""
        if de_backend="$(builtin_de_keyring_backend "$context_de")"; then
          printf '%s\n' "$de_backend"
        else
          printf 'gnome\n'
        fi
        return 0
      fi
      local choices_file="" saved_de="" line="" pam_state=""
      choices_file="$(install_choices_file)"
      if install_choices_readable "$choices_file"; then
        while IFS= read -r line || [[ -n "$line" ]]; do
          case "$line" in
            de=*) saved_de="${line#de=}" ;;
          esac
        done <"$choices_file"
      fi
      local pam_txt="" pam_login_backend=""
      if [[ -f "$LOGIN_FILE" && ! -L "$LOGIN_FILE" && -r "$LOGIN_FILE" ]]; then
        pam_txt="$(cat "$LOGIN_FILE" 2>/dev/null || true)"
        if pam_has_keyring_rule pam_kwallet5.so <<<"$pam_txt" &&
          ! pam_has_keyring_rule pam_gnome_keyring.so <<<"$pam_txt"; then
          pam_login_backend="kwallet"
        elif pam_has_keyring_rule pam_gnome_keyring.so <<<"$pam_txt" &&
          ! pam_has_keyring_rule pam_kwallet5.so <<<"$pam_txt"; then
          pam_login_backend="gnome"
        fi
      fi
      if [[ -n "$saved_de" ]]; then
        if builtin_de_keyring_backend "$saved_de"; then
          return 0
        fi
        pam_state="$(read_pam_state_file "$PAM_KEYRING_STATE" 1 2>/dev/null || true)"
        if [[ "$pam_state" == "kwallet" ]]; then
          printf 'kwallet\n'
        elif [[ "$pam_state" == "gnome" ]]; then
          printf 'gnome\n'
        elif read_install_choices && [[ "$SAVED_CHOICES_KEYRING" == "gnome" || "$SAVED_CHOICES_KEYRING" == "kwallet" ]]; then
          printf '%s\n' "$SAVED_CHOICES_KEYRING"
        elif [[ "$pam_login_backend" == "kwallet" ]]; then
          printf 'kwallet\n'
        else
          printf 'gnome\n'
        fi
        return 0
      fi
      pam_state="$(read_pam_state_file "$PAM_KEYRING_STATE" 1 2>/dev/null || true)"
      if [[ "$pam_state" == "kwallet" || "$pam_state" == "gnome" ]]; then
        printf '%s\n' "$pam_state"
        return 0
      fi
      if [[ "$pam_login_backend" == "kwallet" || "$pam_login_backend" == "gnome" ]]; then
        printf '%s\n' "$pam_login_backend"
        return 0
      fi
      if command -v pacman >/dev/null 2>&1; then
        local -a detected_des=()
        mapfile -t detected_des < <(detect_de 2>/dev/null || true)
        if [[ ${#detected_des[@]} -eq 1 && "${detected_des[0]}" == "plasma" ]]; then
          printf 'kwallet\n'
          return 0
        fi
      fi
      printf 'gnome\n'
      return 0
      ;;
    *)
      log "Invalid option for --setup-gpg: $spec (valid options: gnome kwallet auto remove)"
      return 1
      ;;
  esac
}

_reload_gpg_agent() {
  # gpg finds the session's agent socket from the HOME and GNUPGHOME strings, so ask with the session's,
  # not with the ones follow_home_link moved to the real directory (a local of an exported name stays exported).
  local HOME="${HOME_LINK_SESSION_HOME:-$HOME}" GNUPGHOME="${HOME_LINK_SESSION_GNUPGHOME-${GNUPGHOME-}}"
  if command -v gpgconf >/dev/null 2>&1; then
    if gpgconf --kill gpg-agent >/dev/null 2>&1; then
      log "Reloaded gpg-agent."
    else
      log "WARNING: Could not reload gpg-agent; run 'gpgconf --kill gpg-agent' manually."
    fi
  else
    log "Note: gpgconf not found; run 'gpgconf --kill gpg-agent' once gnupg is installed."
  fi
}

# Store the edit in the caller's associative array before a combined install can write or use sudo.
validate_setup_gpg() {
  local -n edit="$1"
  local spec="$2" preview="$3" gpg_ssh="$4" context_de="${5:-}" context_keyring="${6:-}"
  local pinentry_bin="" rel="" home="${HOME%/}" target="" marker_rc=0 line="" inside=0
  # Index findings by whether the line is outside (0) or inside (1) the managed block.
  local -a refused_line=("" "") ssh_support=(0 0)
  case "$spec" in
    gnome | kwallet | auto | remove) ;;
    *)
      log "Invalid option for --setup-gpg: $spec (valid options: gnome kwallet auto remove)"
      return 1
      ;;
  esac
  if [[ "$spec" == "remove" && $gpg_ssh -eq 1 ]]; then
    log "--gpg-ssh cannot be combined with --setup-gpg remove."
    return 1
  fi
  rel="$(_gpg_conf_relpath)" || return 1
  _check_home_relpath_safe "$rel" "$preview" "GPG configuration" "GPG agent config" || return 1
  [[ -n "$home" ]] || home="/"
  [[ "$home" == "/" ]] && target="/${rel}" || target="${home}/${rel}"
  edit=(["kind"]=managed [rel]="$rel" [target]="$target" ["checked_sum"]="" ["note"]="" [include_ssh]=0)
  if [[ -f "$target" ]]; then
    edit["checked_sum"]="$(sha256sum <"$target")" || return 1
    _check_fenced_block_markers "$target" "$GPG_CONF_BEGIN" "$GPG_CONF_END" 0 \
      "Found incomplete lightXDM GPG markers in $target; remove them before rerunning --setup-gpg." || marker_rc=$?
    [[ $marker_rc -eq 0 || $marker_rc -eq 2 ]] || return 1
  fi
  edit[marker_rc]="$marker_rc"
  if [[ "$spec" == "remove" ]]; then
    edit["kind"]=remove
    return 0
  fi

  if [[ -f "$target" ]]; then
    while IFS= read -r line || [[ -n "$line" ]]; do
      if [[ "$line" == "$GPG_CONF_BEGIN" ]]; then
        inside=1
      elif [[ "$line" == "$GPG_CONF_END" ]]; then
        inside=0
      elif [[ "$line" =~ ^[[:space:]]*pinentry-program[[:space:]]*$ ]]; then
        refused_line[inside]="a pinentry-program line without a value"
      elif [[ $inside -eq 0 && "$line" =~ ^[[:space:]]*pinentry-program[[:space:]] ]]; then
        edit["kind"]=unmanaged
      elif [[ "$line" =~ ^[[:space:]]*enable-ssh-support[[:space:]]*$ ]]; then
        ssh_support[inside]=1
      elif [[ "$line" =~ ^[[:space:]]*enable-ssh-support[[:space:]#] ]]; then
        refused_line[inside]="an enable-ssh-support line with trailing text"
      fi
    done <"$target" || return 1
    if [[ -n "${refused_line[0]}" ]]; then
      log "$target has ${refused_line[0]} — fix or remove that line (gpg-agent does not start with it)."
      return 1
    fi
  fi
  edit["backend"]="$(resolve_setup_gpg "$spec" "$context_de" "$context_keyring")" || return 1
  if [[ "${edit[kind]}" == unmanaged ]]; then
    if [[ -n "${refused_line[1]}" ]]; then
      edit["note"]="; $target has ${refused_line[1]} in lightXDM's block — fix or remove that line (gpg-agent does not start with it)"
    fi
    if [[ $gpg_ssh -eq 1 && ${ssh_support[0]} -eq 0 && ${ssh_support[1]} -eq 0 ]]; then
      edit["note"]+="; --gpg-ssh not applied: add enable-ssh-support to $target yourself"
    fi
    return 0
  fi

  pinentry_bin="$(_gpg_pinentry_bin "${edit[backend]}")" || return 1
  if [[ -z "$pinentry_bin" || "$pinentry_bin" == *$'\n'* || "$pinentry_bin" == *[[:space:]]* ]]; then
    log "ERROR: Invalid pinentry executable path: $pinentry_bin"
    return 1
  fi
  if [[ $preview -eq 0 ]]; then
    _check_gpg_pinentry_bin "$pinentry_bin" 0 || return 1
  fi
  edit[pinentry_bin]="$pinentry_bin"
  if [[ $gpg_ssh -eq 1 ]]; then
    if [[ ${ssh_support[0]} -eq 1 ]]; then
      edit["note"]=" (enable-ssh-support already configured outside managed block)"
    else
      edit[include_ssh]=1
      edit["note"]=" + enable-ssh-support"
    fi
  fi
  return 0
}

apply_gpg_setup() {
  local -n gpg_plan="$1"
  local preview="$2" target="${gpg_plan[target]}" marker_rc="${gpg_plan[marker_rc]}" ssh_note="${gpg_plan[note]}"
  local parent_dir="${target%/*}"
  if [[ "${gpg_plan[kind]}" == unmanaged ]]; then
    if [[ $preview -eq 1 ]]; then
      printf 'GPG configuration (%s): existing unmanaged pinentry-program found in %s (leaving untouched)%s\n' "${gpg_plan[backend]}" "$target" "$ssh_note"
    else
      log "Existing unmanaged pinentry-program already configured in $target; leaving untouched${ssh_note}."
    fi
    return 0
  fi

  # Package installation can take time. Only write to the safe path and contents we inspected.
  _check_home_relpath_safe "${gpg_plan[rel]}" "$preview" "GPG configuration" "GPG agent config" || return 1
  local current_sum=""
  if [[ -f "$target" ]]; then
    current_sum="$(sha256sum <"$target")" || return 1
  fi
  if [[ "$current_sum" != "${gpg_plan[checked_sum]}" ]]; then
    log "GPG configuration changed since validation: $target. Re-run --setup-gpg."
    return 1
  fi

  if [[ "${gpg_plan[kind]}" == remove ]]; then
    if [[ ! -f "$target" ]]; then
      if [[ $preview -eq 1 ]]; then
        printf 'GPG configuration: no %s found (nothing to remove)\n' "$target"
      else
        log "No GPG configuration found at $target; nothing to remove."
      fi
      return 0
    fi
    if [[ $marker_rc -eq 0 ]]; then
      if [[ $preview -eq 1 ]]; then
        printf 'GPG configuration: no managed lightXDM block in %s (leaving untouched)\n' "$target"
      else
        log "No managed lightXDM GPG block found in $target; leaving untouched."
      fi
      return 0
    fi
    local rm_tmp="" dest_tmp=""
    rm_tmp="$(mktemp)" || return 1
    if ! _write_managed_fenced_block "$target" "$GPG_CONF_BEGIN" "$GPG_CONF_END" "" "$rm_tmp"; then
      rm -f -- "$rm_tmp"
      return 1
    fi
    if ! grep -Eq '[^[:space:]]' "$rm_tmp"; then
      rm -f -- "$rm_tmp"
      if [[ $preview -eq 1 ]]; then
        printf 'GPG configuration: would remove %s (only managed lightXDM block present)\n' "$target"
        return 0
      fi
      rm -f -- "$target" || return 1
      _reload_gpg_agent
      log "Removed lightXDM GPG configuration ($target removed cleanly)."
      return 0
    fi
    if [[ $preview -eq 1 ]]; then
      rm -f -- "$rm_tmp"
      printf 'GPG configuration: would remove managed lightXDM block from %s\n' "$target"
      return 0
    fi
    dest_tmp="$(mktemp "${parent_dir}/.${target##*/}.lightxdm.XXXXXX")" || {
      rm -f -- "$rm_tmp"
      return 1
    }
    if ! { cat "$rm_tmp" >"$dest_tmp" && chmod --reference="$target" -- "$dest_tmp" && mv -Tf -- "$dest_tmp" "$target"; }; then
      rm -f -- "$rm_tmp" "$dest_tmp"
      log "Failed removing lightXDM GPG block from $target."
      return 1
    fi
    rm -f -- "$rm_tmp"
    _reload_gpg_agent
    log "Removed lightXDM GPG setup block from $target."
    return 0
  fi

  local resolved="${gpg_plan[backend]}" pinentry_bin="${gpg_plan[pinentry_bin]}" include_ssh="${gpg_plan[include_ssh]}"
  _check_gpg_pinentry_bin "$pinentry_bin" "$preview" || return 1

  local block_file="" tmp="" dest_tmp=""
  block_file="$(mktemp)" || return 1
  if ! {
    printf '%s\n' "$GPG_CONF_BEGIN"
    printf 'pinentry-program %s\n' "$pinentry_bin"
    if [[ $include_ssh -eq 1 ]]; then
      printf 'enable-ssh-support\n'
    fi
    printf '%s\n' "$GPG_CONF_END"
  } >"$block_file"; then
    rm -f -- "$block_file"
    return 1
  fi

  if [[ -f "$target" ]]; then
    if [[ $marker_rc -eq 2 ]]; then
      tmp="$(mktemp)" || {
        rm -f -- "$block_file"
        return 1
      }
      if ! _write_managed_fenced_block "$target" "$GPG_CONF_BEGIN" "$GPG_CONF_END" "$block_file" "$tmp"; then
        rm -f -- "$block_file" "$tmp"
        log "Failed updating GPG configuration in $target."
        return 1
      fi
      if [[ "$(sha256sum <"$tmp")" == "$(sha256sum <"$target")" ]]; then
        rm -f -- "$block_file" "$tmp"
        if [[ $preview -eq 1 ]]; then
          printf 'GPG configuration (%s): already up to date in %s (%s%s)\n' "$resolved" "$target" "$pinentry_bin" "$ssh_note"
        else
          log "GPG configuration ($resolved) is already up to date in $target."
        fi
        return 0
      fi
      if [[ $preview -eq 1 ]]; then
        rm -f -- "$block_file" "$tmp"
        printf 'GPG configuration (%s): would update managed block in %s (%s%s)\n' "$resolved" "$target" "$pinentry_bin" "$ssh_note"
        return 0
      fi
      dest_tmp="$(mktemp "${parent_dir}/.${target##*/}.lightxdm.XXXXXX")" || {
        rm -f -- "$block_file" "$tmp"
        return 1
      }
      if ! { cat "$tmp" >"$dest_tmp" && chmod 600 -- "$dest_tmp" && mv -Tf -- "$dest_tmp" "$target"; }; then
        rm -f -- "$block_file" "$tmp" "$dest_tmp"
        log "Failed writing updated GPG configuration to $target."
        return 1
      fi
      rm -f -- "$block_file" "$tmp"
      _reload_gpg_agent
      log "Updated lightXDM GPG setup ($resolved: $pinentry_bin${ssh_note}) in $target."
      return 0
    fi

    if [[ $preview -eq 1 ]]; then
      rm -f -- "$block_file"
      printf 'GPG configuration (%s): would append managed block to %s (%s%s)\n' "$resolved" "$target" "$pinentry_bin" "$ssh_note"
      return 0
    fi
    dest_tmp="$(mktemp "${parent_dir}/.${target##*/}.lightxdm.XXXXXX")" || {
      rm -f -- "$block_file"
      return 1
    }
    if ! {
      cat "$target" >"$dest_tmp" &&
        { [[ ! -s "$target" || "$(tail -c 1 "$target" | wc -l)" -ne 0 ]] || printf '\n' >>"$dest_tmp"; } &&
        cat "$block_file" >>"$dest_tmp" &&
        chmod 600 -- "$dest_tmp" &&
        mv -Tf -- "$dest_tmp" "$target"
    }; then
      rm -f -- "$block_file" "$dest_tmp"
      log "Failed writing GPG configuration to $target."
      return 1
    fi
    rm -f -- "$block_file"
    _reload_gpg_agent
    log "Configured lightXDM GPG setup ($resolved: $pinentry_bin${ssh_note}) in $target."
    return 0
  fi

  if [[ $preview -eq 1 ]]; then
    rm -f -- "$block_file"
    printf 'GPG configuration (%s): would create %s (%s%s)\n' "$resolved" "$target" "$pinentry_bin" "$ssh_note"
    return 0
  fi
  if [[ -n "$parent_dir" && ! -d "$parent_dir" ]]; then
    if [[ "$parent_dir" == */* ]]; then
      mkdir -p -- "${parent_dir%/*}" || {
        rm -f -- "$block_file"
        return 1
      }
    fi
    mkdir -m 0700 -- "$parent_dir" || {
      rm -f -- "$block_file"
      return 1
    }
  fi
  dest_tmp="$(mktemp "${parent_dir}/.${target##*/}.lightxdm.XXXXXX")" || {
    rm -f -- "$block_file"
    return 1
  }
  if ! { cat "$block_file" >"$dest_tmp" && chmod 600 -- "$dest_tmp" && mv -Tf -- "$dest_tmp" "$target"; }; then
    rm -f -- "$block_file" "$dest_tmp"
    log "Failed writing GPG configuration to $target."
    return 1
  fi
  rm -f -- "$block_file"
  _reload_gpg_agent
  log "Configured lightXDM GPG setup ($resolved: $pinentry_bin${ssh_note}) in $target."
  return 0
}
