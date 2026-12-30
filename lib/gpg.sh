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

# Print the Arch packages that bring the library which passphrase program $1 lacks, nothing when it can start. Arch's
# pinentry lists them as optional, so the program can be there without them. Only the two programs that lightXDM
# chooses itself are judged: ldd may run the file it is given.
_gpg_pinentry_lacks() {
  local packages="" libs=""
  case "$1" in
    "$(_gpg_pinentry_bin gnome)") packages="gcr" ;;
    "$(_gpg_pinentry_bin kwallet)") packages="kguiaddons kwindowsystem" ;;
    *) return 0 ;;
  esac
  [[ -f "$1" && -x "$1" ]] || return 0
  libs="$(LC_ALL=C ldd "$1" 2>/dev/null)" || true
  [[ "$libs" != *"not found"* ]] || printf '%s\n' "$packages"
}

resolve_setup_gpg() {
  local spec="$1" context_de="${2:-}" context_keyring="${3:-}"
  # shellcheck disable=SC2034  # scoped for read_install_choices in lib/choices.sh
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
      local saved_de="" pam_state=""
      if read_install_choices; then
        saved_de="$SAVED_CHOICES_DE"
        if [[ -n "$saved_de" ]] && builtin_de_keyring_backend "$saved_de"; then
          return 0
        fi
        if [[ "$SAVED_CHOICES_KEYRING" == "gnome" || "$SAVED_CHOICES_KEYRING" == "kwallet" ]]; then
          printf '%s\n' "$SAVED_CHOICES_KEYRING"
          return 0
        fi
      fi
      pam_state="$(read_pam_state_file "$PAM_KEYRING_STATE" 1 2>/dev/null || true)"
      if [[ "$pam_state" == "kwallet" || "$pam_state" == "gnome" ]]; then
        printf '%s\n' "$pam_state"
        return 0
      fi
      local pam_txt="" pam_login_backend=""
      if [[ -f "$LOGIN_FILE" && -r "$LOGIN_FILE" ]]; then
        pam_txt="$(cat "$LOGIN_FILE" 2>/dev/null || true)"
        if pam_has_keyring_rule pam_kwallet5.so <<<"$pam_txt" &&
          ! pam_has_keyring_rule pam_gnome_keyring.so <<<"$pam_txt"; then
          pam_login_backend="kwallet"
        elif pam_has_keyring_rule pam_gnome_keyring.so <<<"$pam_txt" &&
          ! pam_has_keyring_rule pam_kwallet5.so <<<"$pam_txt"; then
          pam_login_backend="gnome"
        fi
      fi
      if [[ "$pam_login_backend" == "kwallet" || "$pam_login_backend" == "gnome" ]]; then
        printf '%s\n' "$pam_login_backend"
        return 0
      fi
      if [[ -n "$saved_de" ]]; then
        printf 'gnome\n'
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

_gpg_comment_out_pinentry() {
  local src="$1" out="$2" line="" inside=0 read_rc=0 replaced=0
  local prefix="# lightXDM replaced: "
  : >"$out" || return 1
  while :; do
    read_rc=0
    IFS= read -r line || read_rc=$?
    if [[ $read_rc -ne 0 && -z "$line" ]]; then
      break
    fi
    if [[ "$line" == "$GPG_CONF_BEGIN" ]]; then
      inside=1
    elif [[ "$line" == "$GPG_CONF_END" ]]; then
      inside=0
    elif [[ $inside -eq 0 && "$line" =~ ^[[:space:]]*pinentry-program[[:space:]] ]]; then
      line="${prefix}${line}"
      replaced=$((replaced + 1))
    fi
    if [[ $read_rc -eq 0 ]]; then
      printf '%s\n' "$line" || return 1
    else
      printf '%s' "$line" || return 1
    fi
  done <"$src" >"$out" || return 1
  # A failed read looks like EOF even when some of the user's lines are still missing.
  [[ $(wc -c <"$out") -eq $(($(wc -c <"$src") + replaced * ${#prefix})) ]] || return 1
  printf '%d\n' "$replaced"
}

_gpg_restore_replaced_pinentry() {
  local src="$1" out="$2" line="" rest="" read_rc=0 replaced=0 others=0
  local prefix="# lightXDM replaced: "
  # grep tells a failed read (2) from a file without such a line (1).
  replaced="$(grep -cE "^${prefix}[[:space:]]*pinentry-program[[:space:]]" -- "$src")" || [[ $? -eq 1 ]] || return 1
  others="$(grep -cE '^[[:space:]]*pinentry-program([[:space:]]|$)' -- "$src")" || [[ $? -eq 1 ]] || return 1
  if [[ $replaced -eq 0 ]]; then
    printf 'none 0\n'
    return 0
  fi
  if [[ $others -gt 0 ]]; then
    printf 'skipped %d\n' "$replaced"
    return 0
  fi
  : >"$out" || return 1
  while :; do
    read_rc=0
    IFS= read -r line || read_rc=$?
    if [[ $read_rc -ne 0 && -z "$line" ]]; then
      break
    fi
    if [[ "$line" == "${prefix}"* ]]; then
      rest="${line#"$prefix"}"
      if [[ "$rest" =~ ^[[:space:]]*pinentry-program[[:space:]] ]]; then
        line="$rest"
      fi
    fi
    if [[ $read_rc -eq 0 ]]; then
      printf '%s\n' "$line" || return 1
    else
      printf '%s' "$line" || return 1
    fi
  done <"$src" >"$out" || return 1
  [[ $(wc -c <"$out") -eq $(($(wc -c <"$src") - replaced * ${#prefix})) ]] || return 1
  printf 'restored %d\n' "$replaced"
}

# Store the edit in the caller's associative array before a combined install can write or use sudo.
validate_setup_gpg() {
  local -n edit="$1"
  local spec="$2" preview="$3" gpg_ssh="$4" context_de="${5:-}" context_keyring="${6:-}" replace="${7:-0}"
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
  if [[ "$spec" == "remove" && $replace -eq 1 ]]; then
    log "--gpg-replace-pinentry cannot be combined with --setup-gpg remove."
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
    if [[ $replace -eq 1 ]]; then
      edit["kind"]=replace
    else
      if [[ -n "${refused_line[1]}" ]]; then
        edit["note"]="; $target has ${refused_line[1]} in lightXDM's block — fix or remove that line (gpg-agent does not start with it)"
      fi
      if [[ $gpg_ssh -eq 1 && ${ssh_support[0]} -eq 0 && ${ssh_support[1]} -eq 0 ]]; then
        edit["note"]+="; --gpg-ssh not applied: add enable-ssh-support to $target yourself"
      fi
      return 0
    fi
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
  if [[ $gpg_ssh -eq 1 && ${ssh_support[0]} -eq 1 ]]; then
    edit["note"]=" (enable-ssh-support already configured outside managed block)"
  elif [[ $gpg_ssh -eq 1 || ${ssh_support[1]} -eq 1 ]]; then
    edit[include_ssh]=1
    edit["note"]=" + enable-ssh-support"
    # Repeating the setup, for example for another pinentry, must not cut off the user's SSH keys.
    [[ $gpg_ssh -eq 1 ]] || edit["note"]+=" as before; to turn it off, run --setup-gpg remove first"
  fi
  return 0
}

# After the block is written ($1: what was done): restart the agent and name the box that lets the login password open the keys.
_gpg_setup_done() {
  _reload_gpg_agent
  log "$1"
  log "Tick the box of a passphrase window that saves in the password manager, and your keyring supplies this passphrase from then on: $(doc_path gpg-agent.md)"
}

# Status 3 from a live run: the passphrase program lacks a library, so nothing was changed.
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
    local rm_tmp="" restored_tmp="" dest_tmp="" restore_src="$target" write_src="" restore_info="" restore_action="" restore_count=0 remainder_rc=0
    if [[ $marker_rc -ne 0 ]]; then
      rm_tmp="$(mktemp)" || return 1
      if ! _write_managed_fenced_block "$target" "$GPG_CONF_BEGIN" "$GPG_CONF_END" "" "$rm_tmp"; then
        rm -f -- "$rm_tmp"
        return 1
      fi
      remainder_rc=0
      grep -Eq '[^[:space:]]' "$rm_tmp" || remainder_rc=$?
      case "$remainder_rc" in
        0)
          restore_src="$rm_tmp"
          ;;
        1)
          rm -f -- "$rm_tmp"
          if [[ $preview -eq 1 ]]; then
            printf 'GPG configuration: would remove %s (only managed lightXDM block present)\n' "$target"
            return 0
          fi
          rm -f -- "$target" || return 1
          _reload_gpg_agent
          log "Removed lightXDM GPG configuration ($target removed cleanly)."
          return 0
          ;;
        *)
          rm -f -- "$rm_tmp"
          log "Failed inspecting remaining GPG configuration in $target."
          return 1
          ;;
      esac
    fi
    restored_tmp="$(mktemp)" || {
      [[ -z "$rm_tmp" ]] || rm -f -- "$rm_tmp"
      return 1
    }
    if ! restore_info="$(_gpg_restore_replaced_pinentry "$restore_src" "$restored_tmp")"; then
      rm -f -- "$restored_tmp"
      [[ -z "$rm_tmp" ]] || rm -f -- "$rm_tmp"
      return 1
    fi
    restore_action="${restore_info%% *}"
    restore_count="${restore_info#* }"
    if [[ $marker_rc -eq 0 && "$restore_action" != restored ]]; then
      rm -f -- "$restored_tmp"
      if [[ $preview -eq 1 ]]; then
        if [[ "$restore_action" == skipped ]]; then
          printf 'GPG configuration: no managed lightXDM block in %s (leaving %s '\''# lightXDM replaced:'\'' line(s) commented because another pinentry-program line is present)\n' "$target" "$restore_count"
        else
          printf 'GPG configuration: no managed lightXDM block in %s (leaving untouched)\n' "$target"
        fi
      else
        if [[ "$restore_action" == skipped ]]; then
          log "Note: leaving $restore_count '# lightXDM replaced:' line(s) commented in $target because another pinentry-program line is present."
        fi
        log "No managed lightXDM GPG block found in $target; leaving untouched."
      fi
      return 0
    fi
    if [[ "$restore_action" == restored ]]; then
      write_src="$restored_tmp"
    else
      write_src="$rm_tmp"
    fi
    if [[ $preview -eq 1 ]]; then
      rm -f -- "$restored_tmp"
      [[ -z "$rm_tmp" ]] || rm -f -- "$rm_tmp"
      if [[ $marker_rc -eq 0 ]]; then
        printf 'GPG configuration: no managed lightXDM block in %s; would restore %s replaced pinentry-program line(s)\n' "$target" "$restore_count"
      elif [[ "$restore_action" == restored ]]; then
        printf 'GPG configuration: would remove managed lightXDM block from %s and restore %s replaced pinentry-program line(s)\n' "$target" "$restore_count"
      elif [[ "$restore_action" == skipped ]]; then
        printf 'GPG configuration: would remove managed lightXDM block from %s (leaving %s '\''# lightXDM replaced:'\'' line(s) commented because another pinentry-program line is present)\n' "$target" "$restore_count"
      else
        printf 'GPG configuration: would remove managed lightXDM block from %s\n' "$target"
      fi
      return 0
    fi
    dest_tmp="$(mktemp "${parent_dir}/.${target##*/}.lightxdm.XXXXXX")" || {
      rm -f -- "$restored_tmp"
      [[ -z "$rm_tmp" ]] || rm -f -- "$rm_tmp"
      return 1
    }
    if ! { cat "$write_src" >"$dest_tmp" && chmod --reference="$target" -- "$dest_tmp" && mv -Tf -- "$dest_tmp" "$target"; }; then
      rm -f -- "$restored_tmp" "$dest_tmp"
      [[ -z "$rm_tmp" ]] || rm -f -- "$rm_tmp"
      if [[ $marker_rc -eq 0 ]]; then
        log "Failed restoring replaced pinentry-program line(s) in $target."
      else
        log "Failed removing lightXDM GPG block from $target."
      fi
      return 1
    fi
    rm -f -- "$restored_tmp"
    [[ -z "$rm_tmp" ]] || rm -f -- "$rm_tmp"
    _reload_gpg_agent
    if [[ $marker_rc -eq 0 ]]; then
      log "No managed lightXDM GPG block found in $target; restored $restore_count replaced pinentry-program line(s)."
    elif [[ "$restore_action" == restored ]]; then
      log "Removed lightXDM GPG setup block from $target and restored $restore_count replaced pinentry-program line(s)."
    elif [[ "$restore_action" == skipped ]]; then
      log "Note: leaving $restore_count '# lightXDM replaced:' line(s) commented in $target because another pinentry-program line is present."
      log "Removed lightXDM GPG setup block from $target."
    else
      log "Removed lightXDM GPG setup block from $target."
    fi
    return 0
  fi

  local resolved="${gpg_plan[backend]}" pinentry_bin="${gpg_plan[pinentry_bin]}" include_ssh="${gpg_plan[include_ssh]}"
  _check_gpg_pinentry_bin "$pinentry_bin" "$preview" || return 1
  local lacks="" finish=""
  lacks="$(_gpg_pinentry_lacks "$pinentry_bin")"
  if [[ -n "$lacks" ]]; then
    finish="'sudo pacman -S $lacks', then '$(script_cmd install.sh) --setup-gpg $resolved"
    [[ $include_ssh -eq 0 ]] || finish+=" --gpg-ssh"
    [[ "${gpg_plan[kind]}" != replace ]] || finish+=" --gpg-replace-pinentry"
    finish+="'"
    if [[ $preview -eq 0 ]]; then
      log "GPG setup not done: $pinentry_bin cannot start because a library it needs is missing; $target stays as it was. To finish, run $finish."
      return 3
    fi
    # The packages of the same install may bring the library.
    log "WARNING: $pinentry_bin cannot start now because a library it needs is missing. If it is still missing when the setup is applied, $target stays as it is; to finish, run $finish."
  fi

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

  if [[ "${gpg_plan[kind]}" == replace ]]; then
    local commented_tmp="" replaced_count=""
    commented_tmp="$(mktemp)" || {
      rm -f -- "$block_file"
      return 1
    }
    tmp="$(mktemp)" || {
      rm -f -- "$block_file" "$commented_tmp"
      return 1
    }
    if ! replaced_count="$(_gpg_comment_out_pinentry "$target" "$commented_tmp")"; then
      rm -f -- "$block_file" "$commented_tmp" "$tmp"
      log "Failed updating GPG configuration in $target."
      return 1
    fi
    if [[ $marker_rc -ne 2 ]]; then
      if ! {
        { [[ ! -s "$commented_tmp" || "$(tail -c 1 "$commented_tmp" | wc -l)" -ne 0 ]] || printf '\n' >>"$commented_tmp"; } &&
          printf '%s\n%s\n' "$GPG_CONF_BEGIN" "$GPG_CONF_END" >>"$commented_tmp"
      }; then
        rm -f -- "$block_file" "$commented_tmp" "$tmp"
        log "Failed updating GPG configuration in $target."
        return 1
      fi
    fi
    if ! _write_managed_fenced_block "$commented_tmp" "$GPG_CONF_BEGIN" "$GPG_CONF_END" "$block_file" "$tmp"; then
      rm -f -- "$block_file" "$commented_tmp" "$tmp"
      log "Failed updating GPG configuration in $target."
      return 1
    fi
    rm -f -- "$block_file" "$commented_tmp"
    if [[ $preview -eq 1 ]]; then
      rm -f -- "$tmp"
      printf 'GPG configuration (%s): would comment out %s pinentry-program line(s) and add the managed block in %s (%s%s)\n' \
        "$resolved" "$replaced_count" "$target" "$pinentry_bin" "$ssh_note"
      return 0
    fi
    dest_tmp="$(mktemp "${parent_dir}/.${target##*/}.lightxdm.XXXXXX")" || {
      rm -f -- "$tmp"
      return 1
    }
    if ! { cat "$tmp" >"$dest_tmp" && chmod --reference="$target" -- "$dest_tmp" && mv -Tf -- "$dest_tmp" "$target"; }; then
      rm -f -- "$tmp" "$dest_tmp"
      log "Failed writing GPG configuration to $target."
      return 1
    fi
    rm -f -- "$tmp"
    _gpg_setup_done "Commented out $replaced_count unmanaged pinentry-program line(s) and configured lightXDM GPG setup ($resolved: $pinentry_bin${ssh_note}) in $target."
    return 0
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
          log "GPG configuration ($resolved) is already up to date in $target ($pinentry_bin$ssh_note)."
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
      _gpg_setup_done "Updated lightXDM GPG setup ($resolved: $pinentry_bin${ssh_note}) in $target."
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
    _gpg_setup_done "Configured lightXDM GPG setup ($resolved: $pinentry_bin${ssh_note}) in $target."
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
  _gpg_setup_done "Configured lightXDM GPG setup ($resolved: $pinentry_bin${ssh_note}) in $target."
  return 0
}
