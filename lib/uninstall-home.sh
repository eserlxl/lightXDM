#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2025-2026 Eser KUBALI
# SPDX-License-Identifier: GPL-3.0-or-later
# lib/uninstall-home.sh: Uninstall target-home cleanup

# Return 0 for equal contents, 1 for different contents, or 2 if either file cannot be compared.
files_match() {
  local sum1 sum2
  sum1="$({ sha256sum < "$1"; } 2>/dev/null)" || return 2
  sum2="$({ sha256sum < "$2"; } 2>/dev/null)" || return 2
  [[ "$sum1" == "$sum2" ]]
}

normalize_home_path() {
  local path="$1"
  while [[ "$path" == */ && "$path" != "/" ]]; do
    path="${path%/}"
  done
  printf '%s\n' "$path"
}

# Return 0 when target home is a non-symlink directory, 2 when it is a symlink, 1 otherwise.
target_home_is_safe() {
  local home="${1:-${TARGET_HOME:-}}"
  home="$(normalize_home_path "$home")"
  [[ -n "$home" ]] || return 1
  [[ ! -L "$home" ]] || return 2
  [[ -d "$home" ]]
}

# Verify $TARGET_HOME and every segment along relative directory $1 are non-symlink directories
# (or absent trailing segments when $2 == 1). Returns 2 on any symlink segment, 3 on an
# unsearchable directory for non-root, 1 on missing/non-dir.
home_dir_is_safe() {
  local rel_dir="${1:-.}" allow_absent="${2:-0}" home cur seg
  local -a segments=()
  home="$(normalize_home_path "${TARGET_HOME:-}")"
  target_home_is_safe "$home" || return $?
  if [[ $EUID -ne 0 && ! -x "$home" ]]; then
    return 3
  fi
  if [[ -z "$rel_dir" || "$rel_dir" == "." ]]; then
    return 0
  fi
  cur="$home"
  IFS=/ read -r -a segments <<<"$rel_dir"
  for seg in "${segments[@]}"; do
    [[ -n "$seg" && "$seg" != "." ]] || continue
    [[ "$seg" != ".." ]] || return 1
    if [[ "$cur" == "/" ]]; then
      cur="/$seg"
    else
      cur+="/$seg"
    fi
    if [[ -L "$cur" ]]; then
      return 2
    fi
    if [[ -d "$cur" ]]; then
      if [[ $EUID -ne 0 && ! -x "$cur" ]]; then
        return 3
      fi
      continue
    fi
    if [[ -e "$cur" ]]; then
      return 1
    fi
    if [[ "$allow_absent" == 1 ]]; then
      return 0
    fi
    return 1
  done
  return 0
}

home_parent_is_safe() {
  local rel="$1" allow_absent="${2:-0}" parent="."
  if [[ "$rel" == */* ]]; then
    parent="${rel%/*}"
    [[ -n "$parent" ]] || parent="."
  fi
  home_dir_is_safe "$parent" "$allow_absent"
}

next_edited_dotfile_dest() {
  local src="$1" edited_dest="${1}.lightxdm-edited" n=1
  if [[ -e "$edited_dest" || -L "$edited_dest" ]]; then
    while [[ -e "${edited_dest}.${n}" || -L "${edited_dest}.${n}" ]]; do
      n=$((n + 1))
    done
    edited_dest="${edited_dest}.${n}"
  fi
  printf '%s\n' "$edited_dest"
}

save_edited_dotfile() {
  local src="$1" dry_run="${2:-0}" home
  if [[ -n "${TARGET_HOME:-}" ]]; then
    home="$(normalize_home_path "$TARGET_HOME")"
    if [[ "$home" != "/" && "$src" == "$home/"* ]]; then
      home_parent_is_safe "${src#"$home"/}" || return 1
    fi
  fi
  local edited_dest
  edited_dest="$(next_edited_dotfile_dest "$src")"
  DRY_LAST_EDITED_DEST="$edited_dest"
  if [[ $dry_run -eq 1 ]]; then
    dry_action "Would save edited $src to $edited_dest."
    return 0
  fi
  echo "Saving edited $src to $edited_dest..."
  mv -T -- "$src" "$edited_dest"
}

# Print the recorded hash of what lightXDM last wrote into home dotfile $1, if there is one.
recorded_dotfile_sum() {
  local rel="$1" home state_dir="${2:-}" saved_state_home file line sum="" LC_ALL=C
  home="$(normalize_home_path "${TARGET_HOME:-}")"
  target_home_is_safe "$home" || return 0
  [[ -n "$state_dir" ]] || resolve_uninstall_state_dir "$home"
  resolve_uninstall_dotfile "${state_dir#"${home%/}/"}/installed-dotfiles" "$home" file || return 0
  [[ -f "$file" && ! -L "$file" && -r "$file" ]] || return 0
  while IFS= read -r line || [[ -n "$line" ]]; do
    if [[ "${line:66}" == "$rel" && "${line:64:2}" == "  " && "${line:0:64}" =~ ^[0-9a-f]{64}$ ]]; then
      sum="${line:0:64}"
    fi
  done <"$file"
  [[ -z "$sum" ]] || printf '%s\n' "$sum"
}

# Set the path in $3 and check its parents. In-home paths are relative to $2. An external GPG
# autostart entry or a custom state record can be absolute.
resolve_uninstall_dotfile() {
  if [[ "$1" == /* ]]; then
    printf -v "$3" '%s' "$1"
    TARGET_HOME=/ home_parent_is_safe "${1#/}"
  else
    printf -v "$3" '%s/%s' "${2%/}" "$1"
    home_parent_is_safe "$1"
  fi
}

# Return 0 if $1 matches a past bundled template for dotfile $2, 1 if it does not, or 2 on comparison failure.
past_lightxdm_template_status() {
  local file="$1" dotfile="$2" sum rc=0
  [[ -f "$file" && ! -L "$file" ]] || return 1
  [[ -r "$file" ]] || return 2
  sum="$({ sha256sum < "$file"; } 2>/dev/null)" || return 2
  [[ -n "$sum" ]] || return 2
  is_past_lightxdm_template "$file" "$dotfile" 2>/dev/null || rc=$?
  if [[ $rc -eq 0 || $rc -eq 1 ]]; then
    return "$rc"
  fi
  return 2
}

# Return 0 if home dotfile $1, or its waiting <file>.lightxdm-new, matches a lightXDM template, 1 if it does not, or 2 on
# comparison failure.
matches_lightxdm_template() {
  local dotfile="$1"
  local mode="${2:-}"
  local home path rc=0 compare_failed=0
  home="$(normalize_home_path "${TARGET_HOME:-}")"
  resolve_uninstall_dotfile "$dotfile" "$home" path || rc=$?
  if [[ $rc -eq 3 ]]; then
    return 2
  elif [[ $rc -ne 0 ]]; then
    return 1
  fi
  if [[ ! -f "$path" || -L "$path" ]]; then
    return 1
  fi
  if [[ ! -r "$path" ]]; then
    return 2
  fi
  local templates=() name="${dotfile%.lightxdm-new}"
  case "$name" in
    .bash_profile)
      templates=("$SCRIPT_DIR/dotfiles/$name")
      ;;
    .gpg-agent-gnome | .gpg-agent-kwallet)
      templates=("$SCRIPT_DIR/dotfiles/.gpg-agent-gnome")
      ;;
    autostart/lightxdm-gpg-agent-tty.desktop | */autostart/lightxdm-gpg-agent-tty.desktop)
      templates=("$SCRIPT_DIR/dotfiles/lightxdm-gpg-agent-tty.desktop")
      ;;
    .wayland-session)
      templates=("$SCRIPT_DIR"/dotfiles/.wayland-session-*)
      if [[ "$mode" != "--bundled-only" ]]; then
        rc=0
        home_dir_is_safe ".config/lightxdm" || rc=$?
        if [[ $rc -eq 0 ]]; then
          templates+=("$home"/.config/lightxdm/.wayland-session-*)
        elif [[ $rc -eq 3 ]]; then
          compare_failed=1
        fi
      fi
      ;;
    *)
      templates=("$SCRIPT_DIR"/dotfiles/.xinitrc-*)
      if [[ "$mode" != "--bundled-only" ]]; then
        rc=0
        home_dir_is_safe ".config/lightxdm" || rc=$?
        if [[ $rc -eq 0 ]]; then
          templates+=("$home"/.config/lightxdm/.xinitrc-*)
        elif [[ $rc -eq 3 ]]; then
          compare_failed=1
        fi
      fi
      ;;
  esac
  local tmpl path_sum="" recorded_sum=""
  for tmpl in "${templates[@]}"; do
    [[ "$tmpl" -ef "$path" ]] && continue
    if [[ -f "$tmpl" ]]; then
      if [[ ! -r "$tmpl" ]]; then
        compare_failed=1
        continue
      fi
      rc=0
      files_match "$path" "$tmpl" || rc=$?
      if [[ $rc -eq 0 ]]; then
        return 0
      elif [[ $rc -ne 1 ]]; then
        compare_failed=1
      fi
    fi
  done
  # A start script that only the record knows came from a template of the user that is changed or gone: it can be the last copy.
  if [[ "$mode" != "--bundled-only" && "$name" != .xinitrc && "$name" != .wayland-session ]]; then
    recorded_sum="${3:-$(recorded_dotfile_sum "$dotfile" "${4:-}")}"
    if [[ -n "$recorded_sum" ]]; then
      if path_sum="$({ sha256sum < "$path"; } 2>/dev/null)" && [[ -n "$path_sum" ]]; then
        if [[ "${path_sum%% *}" == "$recorded_sum" ]]; then
          return 0
        fi
      else
        compare_failed=1
      fi
    fi
  fi
  rc=0
  past_lightxdm_template_status "$path" "$name" || rc=$?
  if [[ $rc -eq 0 ]]; then
    return 0
  elif [[ $rc -ne 1 ]]; then
    compare_failed=1
  fi
  if [[ $compare_failed -ne 0 ]]; then
    return 2
  fi
  return 1
}

is_safe_rel_hook_path() {
  local rel="$1" seg
  local -a segs=()
  [[ -n "$rel" && "$rel" != /* && "$rel" != */ && "$rel" != *//* ]] || return 1
  IFS=/ read -r -a segs <<<"$rel"
  for seg in "${segs[@]}"; do
    [[ -n "$seg" && "$seg" != "." && "$seg" != ".." ]] || return 1
  done
  return 0
}

resolve_home_subpath() {
  local home="$1" raw="$2" seg out="" base=""
  local -a segs=()
  [[ -n "$raw" && "$raw" == /* && "$raw" != *$'\n'* ]] || return 1
  IFS=/ read -r -a segs <<<"$raw"
  for seg in "${segs[@]}"; do
    [[ -n "$seg" && "$seg" != "." ]] || continue
    [[ "$seg" != ".." ]] || return 1
    out+="/$seg"
  done
  [[ -n "$out" ]] || out="/"
  if [[ "$out" == "$home" ]]; then
    base=""
  elif [[ "$home" == "/" ]]; then
    base="${out#/}"
  elif [[ "$out" == "$home/"* ]]; then
    base="${out#"$home"/}"
  else
    return 1
  fi
  printf '%s\n' "$base"
}

# Set state_dir for this target home. Prefer its saved root when sudo drops the user's
# environment. Older installations can supply XDG_STATE_HOME to the same path lookup.
resolve_uninstall_state_dir() {
  local home="${1%/}" record="${1%/}/.lightxdm-state-home" root state_rel saved_root=()
  state_dir="$home/.local/state/lightxdm"
  saved_state_home=""
  if [[ ! -L "$record" && -f "$record" && -r "$record" ]]; then
    if ! mapfile -t -n 2 saved_root <"$record" || [[ ${#saved_root[@]} -ne 1 ]]; then
      saved_root=()
    fi
  fi
  for root in "${saved_root[@]}" "${XDG_STATE_HOME:-}"; do
    if [[ "$root" == /* && "$root" != *$'\n'* ]] && state_rel="$(resolve_home_subpath / "$root")"; then
      state_dir="/${state_rel:+$state_rel/}lightxdm"
      [[ "$root" != "${saved_root[0]-}" ]] || saved_state_home="$root"
      break
    fi
  done
}

# True when an unprivileged dry-run caller may resolve an access failure by rerunning with sudo.
dry_caller_is_unprivileged() {
  [[ ${DRY_CALLER_IS_ROOT:-0} -eq 0 && $EUID -ne 0 ]]
}

# Set hook_record_status for state directory cleanup. A recorded path stays pending until its
# managed block is removed or inspection confirms there is no hook.
cleanup_shell_hooks() {
  local dry_run="${1:-0}" home rc rel target marker_info bc ec bl el tmp
  local hooks_file contents current_contents line env_sub env_rel existing failed=0
  local link_issue link_state link_fix probe in_file
  local by_hand="Take the block and its marker lines ('$SHELL_HOOK_BEGIN' and '$SHELL_HOOK_END', one may be missing) out by hand"
  local -a hook_rels=(.zprofile .config/fish/config.fish) kept=()
  local -A pending=()
  hook_record_status=absent
  home="$(normalize_home_path "${TARGET_HOME:-}")"
  target_home_is_safe "$home" || return $?

  _add_shell_hook_rel() {
    local candidate="$1"
    is_safe_rel_hook_path "$candidate" || return 0
    if [[ "${2:-}" == recorded ]]; then
      pending["$candidate"]=1
    fi
    for existing in "${hook_rels[@]}"; do
      [[ "$existing" == "$candidate" ]] && return 0
    done
    hook_rels+=("$candidate")
  }

  local record="${2#"${home%/}/"}/installed-shell-hooks"
  rc=0
  resolve_uninstall_dotfile "$record" "$home" hooks_file || rc=$?
  if [[ $rc -eq 2 ]]; then
    hook_record_status=refused-symlink-dir
  elif [[ $rc -eq 3 ]]; then
    dry_warn_err "Warning: Cannot read $hooks_file; skipping custom shell hook lookup."
    if dry_caller_is_unprivileged; then
      DRY_NEEDS_ROOT=true
      hook_record_status=unknown-needs-root
    else
      hook_record_status=unknown-access-failed
    fi
    failed=1
  elif [[ $rc -eq 0 ]]; then
    if [[ -L "$hooks_file" ]]; then
      dry_warn_err "Warning: Refusing symlinked shell hook record $hooks_file."
      hook_record_status=refused-symlink-file
    elif [[ -f "$hooks_file" ]]; then
      if contents="$(cat -- "$hooks_file" 2>/dev/null)"; then
        hook_record_status=remove
        while IFS= read -r line; do
          _add_shell_hook_rel "$line" recorded
        done <<<"$contents"
      else
        dry_warn_err "Warning: Cannot read $hooks_file; skipping custom shell hook lookup."
        if dry_caller_is_unprivileged; then
          DRY_NEEDS_ROOT=true
          hook_record_status=unknown-needs-root
        else
          hook_record_status=unknown-access-failed
        fi
        failed=1
      fi
    fi
  fi

  # A hook recorded before XDG_STATE_HOME was set is listed only in the default state directory. That record stays, so a
  # retry finds a hook this run could not remove.
  local default_record=.local/state/lightxdm/installed-shell-hooks default_file default_contents
  if [[ "$record" != "$default_record" ]]; then
    rc=0
    resolve_uninstall_dotfile "$default_record" "$home" default_file || rc=$?
    if [[ $rc -eq 3 || ( $rc -eq 0 && ! -L "$default_file" && -f "$default_file" ) ]]; then
      if [[ $rc -eq 0 ]] && default_contents="$(cat -- "$default_file" 2>/dev/null)"; then
        while IFS= read -r line; do
          _add_shell_hook_rel "$line"
        done <<<"$default_contents"
      else
        dry_warn_err "Warning: Cannot read $default_file; skipping custom shell hook lookup."
        ! dry_caller_is_unprivileged || DRY_NEEDS_ROOT=true
        failed=1
      fi
    fi
  fi

  if [[ -n "${ZDOTDIR:-}" ]] && env_sub="$(resolve_home_subpath "$home" "$ZDOTDIR")"; then
    env_rel="${env_sub:+$env_sub/}.zprofile"
    _add_shell_hook_rel "$env_rel"
  fi
  if [[ -n "${XDG_CONFIG_HOME:-}" ]] && env_sub="$(resolve_home_subpath "$home" "$XDG_CONFIG_HOME")"; then
    env_rel="${env_sub:+$env_sub/}fish/config.fish"
    _add_shell_hook_rel "$env_rel"
  fi

  for rel in "${hook_rels[@]}"; do
    rc=0
    home_parent_is_safe "$rel" || rc=$?
    target="${home%/}/$rel"
    link_issue=""
    if [[ $rc -eq 2 ]]; then
      link_issue="Refusing symlinked directory along $target"
      link_state=refused-symlink-dir
      link_fix="a directory"
    elif [[ $rc -eq 0 && -L "$target" ]]; then
      link_issue="Refusing symlinked shell config $target"
      link_state=refused-symlink-file
      link_fix="a file"
    fi
    if [[ -n "$link_issue" && ! -f "$target" ]]; then
      # Only an unsearchable directory above the resolved path can hide a file with the block.
      probe="$(readlink -m -- "$target")"
      probe="${probe%/*}"
      while [[ -n "$probe" && ! -e "$probe" ]]; do probe="${probe%/*}"; done
      if [[ -d "$probe" && ! -x "$probe" ]]; then
        rc=3
      else
        unset 'pending[$rel]'
        dry_warn_err "Warning: $link_issue."
        [[ $dry_run -eq 1 ]] && append_dry_shell_hook_json "$target" "$link_state"
        continue
      fi
    fi
    if [[ $rc -eq 3 ]]; then
      dry_warn_err "Warning: Cannot read $target; skipping shell hook cleanup."
      failed=1
      if [[ $dry_run -eq 1 ]]; then
        if dry_caller_is_unprivileged; then
          DRY_NEEDS_ROOT=true
          append_dry_shell_hook_json "$target" "unknown-needs-root"
        else
          append_dry_shell_hook_json "$target" "unknown-access-failed"
        fi
      fi
      continue
    elif [[ -z "$link_issue" && ( $rc -ne 0 || ! -e "$target" ) ]]; then
      unset 'pending[$rel]'
      [[ $dry_run -eq 1 ]] && append_dry_shell_hook_json "$target" "absent"
      continue
    elif [[ ! -f "$target" ]]; then
      dry_warn_err "Warning: Refusing non-regular shell config $target."
      [[ $dry_run -eq 1 ]] && append_dry_shell_hook_json "$target" "refused-non-regular"
      continue
    fi

    if ! marker_info="$(awk -v b="$SHELL_HOOK_BEGIN" -v e="$SHELL_HOOK_END" '
      $0 == b { bc++; if (!bl) bl = NR }
      $0 == e { ec++; if (!el) el = NR }
      END { printf "%d %d %d %d\n", bc+0, ec+0, bl+0, el+0 }
    ' "$target" 2>/dev/null)"; then
      dry_warn_err "Warning: Cannot read $target; skipping shell hook cleanup."
      failed=1
      if [[ $dry_run -eq 1 ]]; then
        if dry_caller_is_unprivileged; then
          DRY_NEEDS_ROOT=true
          append_dry_shell_hook_json "$target" "unknown-needs-root"
        else
          append_dry_shell_hook_json "$target" "unknown-access-failed"
        fi
      fi
      continue
    fi
    read -r bc ec bl el <<<"$marker_info"
    if [[ -n "$link_issue" ]]; then
      in_file=$((bc + ec))
      # A link to another login file of this list: that file's own turn removes the block or reports it.
      for existing in "${hook_rels[@]}"; do
        if [[ ! -L "${home%/}/$existing" && "$(realpath -- "$target")" == "$(realpath -m -- "${home%/}/$existing")" ]] &&
          home_parent_is_safe "$existing"; then
          in_file=0
        fi
      done
      if [[ $in_file -eq 0 ]]; then
        unset 'pending[$rel]'
        dry_warn_err "Warning: $link_issue."
      else
        dry_warn_err "Warning: $link_issue: the file still holds lightXDM's start block. $by_hand, or replace the link with $link_fix of its own, then run the uninstall again."
        failed=1
      fi
      [[ $dry_run -eq 1 ]] && append_dry_shell_hook_json "$target" "$link_state"
      continue
    fi
    if [[ $bc -eq 0 && $ec -eq 0 ]]; then
      unset 'pending[$rel]'
      [[ $dry_run -eq 1 ]] && append_dry_shell_hook_json "$target" "no-hook"
      continue
    fi
    if [[ $bc -ne 1 || $ec -ne 1 || $bl -ge $el ]]; then
      dry_warn_err "Warning: Malformed lightXDM hook markers in $target; leaving untouched. The file can still hold lightXDM's start block. $by_hand, then run the uninstall again."
      failed=1
      [[ $dry_run -eq 1 ]] && append_dry_shell_hook_json "$target" "malformed-markers"
      continue
    fi

    if [[ $dry_run -eq 1 ]]; then
      if [[ ! -w "${target%/*}/" ]]; then
        dry_warn_err "Warning: Cannot write directory for shell hook $target; leaving untouched."
        append_dry_shell_hook_json "$target" "unwritable-directory"
        failed=1
        continue
      fi
      unset 'pending[$rel]'
      dry_action "Would remove managed lightXDM TTY1 auto-start hook from $target"
      append_dry_shell_hook_json "$target" "remove"
      continue
    fi

    tmp="$(mktemp "${target%/*}/.${target##*/}.lightxdm.XXXXXX")" || {
      echo "Warning: Failed to create temp file for $target; leaving untouched." >&2
      failed=1
      continue
    }
    if ! awk -v b="$SHELL_HOOK_BEGIN" -v e="$SHELL_HOOK_END" '
      $0 == b { skip = 1; next }
      $0 == e { skip = 0; next }
      !skip { print }
    ' "$target" >"$tmp"; then
      rm -f -- "$tmp"
      echo "Warning: Failed stripping managed hook from $target." >&2
      failed=1
      continue
    fi

    if [[ ! -s "$tmp" ]]; then
      if ! rm -f -- "$tmp" "$target"; then
        echo "Warning: Failed removing managed shell hook file $target." >&2
        failed=1
        continue
      fi
      echo "Removed managed lightXDM shell hook file $target."
    else
      if ! { chmod --reference="$target" -- "$tmp" && mv -Tf -- "$tmp" "$target"; }; then
        rm -f -- "$tmp"
        echo "Warning: Failed updating $target; leaving untouched." >&2
        failed=1
        continue
      fi
      echo "Removed managed lightXDM TTY1 auto-start hook from $target."
    fi
    unset 'pending[$rel]'
  done

  # A concurrent setup may have recorded another path while uninstall was cleaning the profiles.
  if [[ $dry_run -eq 0 && "$hook_record_status" == remove ]] &&
    { ! resolve_uninstall_dotfile "$record" "$home" hooks_file || [[ -L "$hooks_file" || ! -f "$hooks_file" ]] ||
      ! current_contents="$(cat -- "$hooks_file" 2>/dev/null)" || [[ "$current_contents" != "$contents" ]]; }; then
    echo "Warning: Could not verify the original shell hook record at $hooks_file. Run the uninstall again." >&2
    hook_record_status=keep
    return 1
  fi
  if [[ $dry_run -eq 1 && "$hook_record_status" == remove && ! -w "${hooks_file%/*}" ]]; then
    hook_record_status=keep
    failed=1
    dry_warn_err "Warning: Cannot write the directory for $hooks_file. Uninstall would keep the existing record."
  elif [[ ${#pending[@]} -gt 0 ]]; then
    hook_record_status=keep
    failed=1
    while IFS= read -r rel; do
      [[ -n "$rel" && -n "${pending[$rel]-}" ]] || continue
      kept+=("$rel")
      unset 'pending[$rel]'
      [[ $dry_run -eq 0 ]] || dry_action "Would keep $rel recorded in $hooks_file for retry."
    done <<<"$contents"
    if [[ $dry_run -eq 0 ]]; then
      if tmp="$(mktemp "${hooks_file%/*}/.installed-shell-hooks.XXXXXX")" &&
        printf '%s\n' "${kept[@]}" >"$tmp" &&
        chmod --reference="$hooks_file" -- "$tmp" && mv -Tf -- "$tmp" "$hooks_file"; then
        echo "Kept unresolved shell hook paths in $hooks_file for retry."
      else
        [[ -z "$tmp" ]] || rm -f -- "$tmp"
        echo "Warning: Could not update $hooks_file." >&2
      fi
    fi
  elif [[ "$hook_record_status" == remove ]]; then
    if [[ $dry_run -eq 1 ]]; then
      dry_action "Would remove $hooks_file."
    elif ! rm -f -- "$hooks_file"; then
      echo "Warning: Could not remove $hooks_file." >&2
      hook_record_status=keep
      failed=1
    fi
  fi
  if [[ $dry_run -eq 1 ]]; then
    append_dry_state_file_json installed-shell-hooks "$hooks_file" "$hook_record_status"
  fi
  return "$failed"
}

cleanup_home_dotfiles() {
  local dry_run="${1:-0}" home dotfile path past_backup past_backup_rc rc match_rc
  local hook_status=0 dotfile_status=0 dotfile_failed hook_record_status=absent state_dir saved_state_home
  local df_action df_rm_new df_rm_past df_rm_absent df_edited_backup
  home="$(normalize_home_path "${TARGET_HOME:-}")"
  target_home_is_safe "$home" || return $?
  resolve_uninstall_state_dir "$home"

  _dotfile_compare_failed() {
    local target="$1" left="$2"
    dry_warn_err "Warning: Cannot compare $target against lightXDM templates; leaving $left untouched."
    if [[ $dry_run -eq 1 ]]; then
      dry_action "Skipped check on $target (comparison failed; leaving $left untouched)."
    fi
    df_action="unknown-compare-failed"
    dotfile_status=1
    dotfile_failed=1
  }

  _dotfile_needs_root() {
    local target="$1" left="$2"
    dry_warn_err "Warning: Cannot read $target to compare against lightXDM templates; leaving $left untouched."
    dry_action "Skipped check on $target (unreadable without root)."
    DRY_NEEDS_ROOT=true
    df_action="unknown-needs-root"
    dotfile_status=1
    dotfile_failed=1
  }

  _dotfile_backup_compare_failed() {
    local left="$1"
    if [[ $dry_run -eq 1 && ! -r "$path.lightxdm.bak" ]] && dry_caller_is_unprivileged; then
      _dotfile_needs_root "$path.lightxdm.bak" "$left"
    else
      _dotfile_compare_failed "$path.lightxdm.bak" "$left"
    fi
  }
  local entry=autostart/lightxdm-gpg-agent-tty.desktop line key config_rel LC_ALL=C
  local dotfiles=(.bash_profile .xinitrc .wayland-session .gpg-agent-kwallet .gpg-agent-gnome ".config/$entry")
  local -A autostart_sums=([".config/$entry"]="")
  # sudo can clear XDG_CONFIG_HOME. Include every installed location and the pre-XDG default.
  if [[ "${XDG_CONFIG_HOME:-}" == /* && "$XDG_CONFIG_HOME" != *$'\n'* ]] &&
    config_rel="$(resolve_home_subpath / "$XDG_CONFIG_HOME")"; then
    key="/${config_rel:+$config_rel/}$entry"
    key="${key#"${home%/}/"}"
    if [[ -z "${autostart_sums[$key]+x}" ]]; then
      dotfiles+=("$key")
      autostart_sums[$key]=""
    fi
  fi
  local records=(.local/state/lightxdm/installed-dotfiles) record contents
  record="${state_dir#"${home%/}/"}/installed-dotfiles"
  [[ "$record" == "${records[0]}" ]] || records+=("$record")
  for record in "${records[@]}"; do
    rc=0
    resolve_uninstall_dotfile "$record" "$home" path || rc=$?
    if [[ $rc -ne 3 ]]; then
      [[ $rc -eq 0 && ! -L "$path" && -f "$path" ]] || continue
    fi
    if [[ $rc -eq 3 ]] || ! contents="$(cat -- "$path" 2>/dev/null)"; then
      dry_warn_err "Warning: Cannot read $path to locate installed GPG autostart entries."
      [[ $dry_run -eq 1 ]] || return 1
      if dry_caller_is_unprivileged; then
        DRY_NEEDS_ROOT=true
      fi
      dotfile_status=1
      continue
    fi
    while IFS= read -r line; do
      [[ "${line:64:2}" == "  " && "${line:0:64}" =~ ^[0-9a-f]{64}$ ]] || continue
      key="${line:66}"
      if [[ "$key" != "$entry" && "$key" != */"$entry" ]] || ! is_safe_rel_hook_path "${key#/}"; then
        continue
      fi
      key="${key#"${home%/}/"}"
      [[ -n "${autostart_sums[$key]+x}" ]] || dotfiles+=("$key")
      autostart_sums[$key]="${line:0:64}"
    done <<<"$contents"
  done
  cleanup_shell_hooks "$dry_run" "$state_dir" || hook_status=$?
  for dotfile in "${dotfiles[@]}"; do
    df_action="absent"
    df_rm_new=false
    df_rm_past=false
    df_rm_absent=false
    df_edited_backup=""
    rc=0
    resolve_uninstall_dotfile "$dotfile" "$home" path || rc=$?
    if [[ $rc -ne 0 ]]; then
      if [[ $rc -eq 2 ]]; then
        dry_warn_err "Warning: Refusing symlinked directory along $path."
        [[ $dry_run -eq 1 ]] && append_dry_dotfile_json "$dotfile" "$path" "refused-symlink-dir" false false false ""
      elif [[ $rc -eq 3 ]]; then
        if [[ $dry_run -eq 1 ]]; then
          if dry_caller_is_unprivileged; then
            dry_action "Skipped check on $path (parent directory unsearchable without root)."
            DRY_NEEDS_ROOT=true
            append_dry_dotfile_json "$dotfile" "$path" "unknown-needs-root" false false false ""
          else
            dry_warn_err "Warning: Cannot access parent directory of $path; skipping dotfile cleanup."
            dry_action "Skipped check on $path (parent directory unsearchable)."
            append_dry_dotfile_json "$dotfile" "$path" "unknown-access-failed" false false false ""
          fi
          dotfile_status=1
        else
          dry_warn_err "Warning: Cannot access parent directory of $path; skipping dotfile cleanup."
          return 1
        fi
      else
        [[ $dry_run -eq 1 ]] && append_dry_dotfile_json "$dotfile" "$path" "absent" false false false ""
      fi
      continue
    fi
    # The current template install.sh --update put beside a dotfile the user edited. One the user merged own text into stays.
    if [[ -f "$path.lightxdm-new" && ! -L "$path.lightxdm-new" ]]; then
      match_rc=0
      if [[ -s "$path.lightxdm-new" ]]; then
        matches_lightxdm_template "$dotfile.lightxdm-new" "" "" "$state_dir" || match_rc=$?
      fi
      [[ $match_rc -ne 0 ]] || df_rm_new=true
      if [[ $match_rc -eq 1 && $dry_run -eq 1 ]]; then
        dry_action "Would keep $path.lightxdm-new (it holds your own changes)."
      elif [[ $match_rc -eq 1 ]]; then
        echo "Keeping $path.lightxdm-new (it holds your own changes)."
      elif [[ $match_rc -ne 0 ]]; then
        _dotfile_compare_failed "$path.lightxdm-new" "$path.lightxdm-new"
      elif [[ $dry_run -eq 1 ]]; then
        dry_action "Would remove $path.lightxdm-new."
      else
        echo "Removing $path.lightxdm-new..."
        rm -f -- "$path.lightxdm-new"
      fi
    fi
    past_backup=0
    past_backup_rc=1
    # A backup equal to an older bundled template is a lightXDM file an earlier install backed up
    # as the user's original: drop it and treat the dotfile as one lightXDM created.
    if [[ -f "$path.lightxdm.bak" && ! -L "$path.lightxdm.bak" ]]; then
      past_backup_rc=0
      past_lightxdm_template_status "$path.lightxdm.bak" "$dotfile" || past_backup_rc=$?
      if [[ $past_backup_rc -eq 0 ]]; then
        past_backup=1
      fi
    fi
    if [[ $past_backup -eq 0 ]] && [[ -e "$path.lightxdm.bak" || -L "$path.lightxdm.bak" ]]; then
      dotfile_failed=0
      df_action="restore-from-backup"
      if [[ -e "$path" || -L "$path" ]]; then
        if [[ $dry_run -eq 1 && ! -L "$path" && -f "$path" && ! -r "$path" ]] && dry_caller_is_unprivileged; then
          _dotfile_needs_root "$path" "$path and $path.lightxdm.bak"
        else
          match_rc=0
          matches_lightxdm_template "$dotfile" "" "${autostart_sums[$dotfile]:-}" "$state_dir" || match_rc=$?
          if [[ $match_rc -ne 0 && $match_rc -ne 1 ]]; then
            _dotfile_compare_failed "$path" "$path and $path.lightxdm.bak"
          elif [[ $past_backup_rc -eq 2 ]]; then
            _dotfile_backup_compare_failed "$path and $path.lightxdm.bak"
          elif [[ $match_rc -eq 0 ]]; then
            if [[ $dry_run -eq 0 ]]; then
              rm -f -- "$path"
            fi
          else
            DRY_LAST_EDITED_DEST=""
            save_edited_dotfile "$path" "$dry_run"
            df_edited_backup="$DRY_LAST_EDITED_DEST"
            df_action="save-edited-and-restore-from-backup"
          fi
        fi
      elif [[ $past_backup_rc -eq 2 ]]; then
        _dotfile_backup_compare_failed "$path.lightxdm.bak"
      fi
      if [[ $dotfile_failed -eq 0 ]]; then
        if [[ $dry_run -eq 1 ]]; then
          dry_action "Would restore $path from backup."
          if [[ -e "$path.lightxdm.absent" || -L "$path.lightxdm.absent" ]]; then
            dry_action "Would remove $path.lightxdm.absent."
            df_rm_absent=true
          fi
        else
          echo "Restoring $path from backup..."
          mv -T -- "$path.lightxdm.bak" "$path"
          rm -f -- "$path.lightxdm.absent"
        fi
      fi
    elif [[ $past_backup -eq 1 || -e "$path.lightxdm.absent" || -L "$path.lightxdm.absent" ]]; then
      dotfile_failed=0
      match_rc=-1
      df_action="remove-markers"
      if [[ -e "$path" || -L "$path" ]]; then
        if [[ $dry_run -eq 1 && ! -L "$path" && -f "$path" && ! -r "$path" ]] && dry_caller_is_unprivileged; then
          if [[ $past_backup -eq 1 ]]; then
            _dotfile_needs_root "$path" "$path and $path.lightxdm.bak"
          else
            _dotfile_needs_root "$path" "$path"
          fi
        else
          match_rc=0
          matches_lightxdm_template "$dotfile" "" "${autostart_sums[$dotfile]:-}" "$state_dir" || match_rc=$?
          if [[ $match_rc -ne 0 && $match_rc -ne 1 ]]; then
            if [[ $past_backup -eq 1 ]]; then
              _dotfile_compare_failed "$path" "$path and $path.lightxdm.bak"
            else
              _dotfile_compare_failed "$path" "$path"
            fi
          fi
        fi
      fi
      if [[ $dotfile_failed -eq 0 ]]; then
        if [[ $past_backup -eq 1 ]]; then
          df_rm_past=true
          if [[ $dry_run -eq 1 ]]; then
            dry_action "Would remove $path.lightxdm.bak (a file from an earlier lightXDM version)."
          else
            echo "Removing $path.lightxdm.bak (a file from an earlier lightXDM version)..."
            rm -f -- "$path.lightxdm.bak"
          fi
        fi
        if [[ $match_rc -eq 0 ]]; then
          df_action="remove"
          if [[ $dry_run -eq 1 ]]; then
            dry_action "Would remove $path."
          else
            echo "Removing $path..."
            rm -f -- "$path"
          fi
        elif [[ $match_rc -eq 1 ]]; then
          DRY_LAST_EDITED_DEST=""
          save_edited_dotfile "$path" "$dry_run"
          df_edited_backup="$DRY_LAST_EDITED_DEST"
          df_action="save-edited"
        fi
        if [[ $dry_run -eq 1 ]]; then
          if [[ -e "$path.lightxdm.absent" || -L "$path.lightxdm.absent" ]]; then
            dry_action "Would remove $path.lightxdm.absent."
            df_rm_absent=true
          fi
        else
          rm -f -- "$path.lightxdm.absent"
        fi
      fi
    elif [[ -e "$path" || -L "$path" ]]; then
      if [[ $dry_run -eq 1 && ! -L "$path" && -f "$path" && ! -r "$path" ]] && dry_caller_is_unprivileged; then
        _dotfile_needs_root "$path" "$path"
      else
        match_rc=0
        matches_lightxdm_template "$dotfile" --bundled-only || match_rc=$?
        if [[ $match_rc -eq 0 ]]; then
          df_action="remove"
          if [[ $dry_run -eq 1 ]]; then
            dry_action "Would remove $path."
          else
            echo "Removing $path..."
            rm -f -- "$path"
          fi
        elif [[ $match_rc -eq 1 ]]; then
          df_action="keep"
          if [[ $dry_run -eq 1 ]]; then
            dry_action "Would keep $path (not an unmodified lightXDM template)."
          else
            echo "Keeping $path (not an unmodified lightXDM template)."
          fi
        else
          _dotfile_compare_failed "$path" "$path"
        fi
      fi
    elif [[ "$df_rm_new" == true ]]; then
      df_action="remove-pending-update"
    fi
    if [[ $dry_run -eq 1 ]]; then
      append_dry_dotfile_json "$dotfile" "$path" "$df_action" "$df_rm_new" "$df_rm_past" "$df_rm_absent" "$df_edited_backup"
    fi
  done
  if [[ "${2:-}" == --with-state ]]; then
    cleanup_home_state_dir "$dry_run" "$hook_record_status" "$state_dir" "$dotfile_status" || return $?
    # An unresolved hook or dotfile needs the locator again on the next uninstall.
    local locator="${home%/}/.lightxdm-state-home" current=()
    if [[ $hook_status -eq 0 && $dotfile_status -eq 0 && ( "$hook_record_status" == absent || "$hook_record_status" == remove ) &&
      -n "$saved_state_home" && ! -L "$locator" && -f "$locator" && -r "$locator" ]] &&
      mapfile -t -n 2 current <"$locator" && [[ ${#current[@]} -eq 1 && "${current[0]}" == "$saved_state_home" ]]; then
      if [[ $dry_run -eq 1 ]]; then
        dry_action "Would remove $locator."
        append_dry_state_file_json "${locator##*/}" "$locator" remove
      else
        rm -f -- "$locator" || return $?
      fi
    fi
  fi
  if [[ $hook_status -ne 0 ]]; then
    return "$hook_status"
  fi
  return "$dotfile_status"
}

# Remove launch timestamps, install choices, dotfile hashes and pending install marker from the selected state directory.
# cleanup_shell_hooks handles the hook record so unresolved paths survive for retry.
cleanup_home_state_dir() {
  local dry_run="${1:-0}" hook_record_status="${2:-absent}" home state_dir="${3:-}" keep_dotfile_record="${4:-0}" saved_state_home state_file state_unknown_status rc=0
  local keep_state_dir=0
  local -a state_files=(startx-attempts install-choices installed-dotfiles install-pending)
  home="$(normalize_home_path "${TARGET_HOME:-}")"
  target_home_is_safe "$home" || return $?
  [[ -n "$state_dir" ]] || resolve_uninstall_state_dir "$home"
  # shellcheck disable=SC2034  # read by preview_uninstall in lib/uninstall-preview.sh
  DRY_STATE_DIR="$state_dir"
  DRY_STATE_DIR_STATUS="absent"
  DRY_STATE_DIR_REMOVE=false
  resolve_uninstall_dotfile "${state_dir#"${home%/}/"}/install-choices" "$home" state_file || rc=$?
  if [[ $rc -ne 0 ]]; then
    if [[ $rc -eq 2 ]]; then
      dry_warn_err "Warning: Refusing symlinked directory along $state_dir."
      DRY_STATE_DIR_STATUS="refused-symlink-dir"
    elif [[ $rc -eq 3 ]]; then
      dry_warn_err "Warning: Cannot read $state_dir; skipping state file lookup."
      if [[ $dry_run -eq 1 ]]; then
        state_unknown_status="unknown-access-failed"
        if dry_caller_is_unprivileged; then
          # shellcheck disable=SC2034  # read by preview_uninstall in lib/uninstall-preview.sh
          DRY_NEEDS_ROOT=true
          state_unknown_status="unknown-needs-root"
        fi
        DRY_STATE_DIR_STATUS="$state_unknown_status"
        for state_file in "${state_files[@]}"; do
          append_dry_state_file_json "$state_file" "$state_dir/$state_file" "$state_unknown_status"
        done
      fi
      return 1
    elif [[ $dry_run -eq 1 ]]; then
      for state_file in "${state_files[@]}"; do
        append_dry_state_file_json "$state_file" "$state_dir/$state_file" "absent"
      done
    fi
    return 0
  fi
  if [[ "$hook_record_status" != absent && "$hook_record_status" != remove ]]; then
    keep_state_dir=1
  fi
  for state_file in "${state_files[@]}"; do
    if [[ -f "$state_dir/$state_file" && ! -L "$state_dir/$state_file" ]]; then
      if [[ "$state_file" == installed-dotfiles && $keep_dotfile_record -ne 0 ]]; then
        keep_state_dir=1
        if [[ $dry_run -eq 1 ]]; then
          dry_action "Would keep $state_dir/$state_file for retry."
          append_dry_state_file_json "$state_file" "$state_dir/$state_file" "keep"
        fi
      elif [[ $dry_run -eq 1 ]]; then
        dry_action "Would remove $state_dir/$state_file."
        append_dry_state_file_json "$state_file" "$state_dir/$state_file" "remove"
      else
        rm -f -- "$state_dir/$state_file" || return $?
      fi
    elif [[ $dry_run -eq 1 ]]; then
      append_dry_state_file_json "$state_file" "$state_dir/$state_file" "absent"
    fi
  done
  if [[ $keep_state_dir -eq 1 ]]; then
    DRY_STATE_DIR_STATUS="keep"
  elif [[ $dry_run -eq 1 ]]; then
    dry_action "Would remove $state_dir if empty."
    # shellcheck disable=SC2034  # read by preview_uninstall in lib/uninstall-preview.sh
    DRY_STATE_DIR_STATUS="remove"
    # shellcheck disable=SC2034  # read by preview_uninstall in lib/uninstall-preview.sh
    DRY_STATE_DIR_REMOVE=true
  else
    rmdir --ignore-fail-on-non-empty -- "$state_dir"
  fi
}

# shellcheck disable=SC2317,SC2329  # invoked inside the setpriv child shell
write_dry_home_state() {
  local item
  printf 'needs_root\0%s\0' "$DRY_NEEDS_ROOT"
  printf 'state_dir\0%s\0' "$DRY_STATE_DIR"
  printf 'state_dir_status\0%s\0' "$DRY_STATE_DIR_STATUS"
  printf 'state_dir_remove\0%s\0' "$DRY_STATE_DIR_REMOVE"
  for item in "${DRY_ACTIONS[@]}"; do
    printf 'action\0%s\0' "$item"
  done
  for item in "${DRY_WARNINGS[@]}"; do
    printf 'warning\0%s\0' "$item"
  done
  for item in "${DRY_NOTES[@]}"; do
    printf 'note\0%s\0' "$item"
  done
  for item in "${DRY_DOTFILE_JSON[@]}"; do
    printf 'dotfile_json\0%s\0' "$item"
  done
  for item in "${DRY_SHELL_HOOK_JSON[@]}"; do
    printf 'shell_hook_json\0%s\0' "$item"
  done
  for item in "${DRY_STATE_FILE_JSON[@]}"; do
    printf 'state_file_json\0%s\0' "$item"
  done
  printf 'complete\0%s\0' true
}

read_dry_home_state() {
  local key val
  dry_home_state_complete=0
  while IFS= read -r -d '' key && IFS= read -r -d '' val; do
    case "$key" in
      needs_root)
        if [[ "$val" == true ]]; then
          DRY_NEEDS_ROOT=true
        fi
        ;;
      state_dir) DRY_STATE_DIR="$val" ;;
      state_dir_status) DRY_STATE_DIR_STATUS="$val" ;;
      state_dir_remove)
        if [[ "$val" == true ]]; then
          DRY_STATE_DIR_REMOVE=true
        else
          DRY_STATE_DIR_REMOVE=false
        fi
        ;;
      action) DRY_ACTIONS+=("$val") ;;
      warning) DRY_WARNINGS+=("$val") ;;
      note) DRY_NOTES+=("$val") ;;
      dotfile_json) DRY_DOTFILE_JSON+=("$val") ;;
      shell_hook_json) DRY_SHELL_HOOK_JSON+=("$val") ;;
      state_file_json) DRY_STATE_FILE_JSON+=("$val") ;;
      complete)
        if [[ "$val" == true ]]; then
          dry_home_state_complete=1
        fi
        ;;
    esac
  done
}

run_in_target_home() {
  local script="$1"
  shift
  # Drop privileges for the cleanup functions themselves, including their shell redirections.
  local as_target=()
  if [[ $EUID -eq 0 ]]; then
    # shellcheck disable=SC2154  # target_uid and target_gid are scoped in uninstall.sh main
    as_target=(setpriv --reuid "$target_uid" --regid "$target_gid" --init-groups --reset-env --)
  fi
  "${as_target[@]}" env PATH="$PATH" HOME="$TARGET_HOME" TARGET_HOME="$TARGET_HOME" \
    ZDOTDIR="${ZDOTDIR:-}" XDG_CONFIG_HOME="${XDG_CONFIG_HOME:-}" XDG_STATE_HOME="${XDG_STATE_HOME:-}" \
    bash -ec "$script" bash "$SCRIPT_DIR/uninstall.sh" "$@"
}

uninstall_home() {
  # shellcheck disable=SC2016  # Expand $1 in the target user's shell.
  run_in_target_home '
    source "$1"
    cleanup_home_dotfiles 0 --with-state
  '
}

preview_home_dotfiles() {
  # Keep non-root runs and simulated-root sed fixtures in-process when real EUID is non-zero.
  if (( EUID != 0 )); then
    cleanup_home_dotfiles 1 --with-state
    return
  fi
  local state_file state_wfd="" state_rfd="" rc=0 dry_home_state_complete=0
  # shellcheck disable=SC2154  # target_uid is scoped in uninstall.sh main
  local preview_fail_warn="Warning: Could not preview the target home as UID ${target_uid:-unknown}."
  if ! state_file="$(mktemp)"; then
    dry_warn_err "$preview_fail_warn"
    return 1
  fi
  if ! exec {state_wfd}>"$state_file" || ! exec {state_rfd}<"$state_file"; then
    [[ -z "$state_wfd" ]] || exec {state_wfd}>&-
    rm -f -- "$state_file"
    dry_warn_err "$preview_fail_warn"
    return 1
  fi
  rm -f -- "$state_file"
  # shellcheck disable=SC2016  # Expand $1 and $2 in the target user's shell.
  local preview_script='
    source "$1"
    DRY_RUN_JSON="$2"
    DRY_CALLER_IS_ROOT=1
    rc=0
    cleanup_home_dotfiles 1 --with-state 3>&- || rc=$?
    write_dry_home_state >&3
    exit "$rc"
  '
  if [[ ${DRY_RUN_JSON:-0} -eq 1 ]]; then
    # --json keeps stderr clean: warnings reach the JSON through DRY_WARNINGS.
    run_in_target_home "$preview_script" "$DRY_RUN_JSON" 3>&"$state_wfd" >/dev/null 2>&1 || rc=$?
  else
    run_in_target_home "$preview_script" "${DRY_RUN_JSON:-0}" 3>&"$state_wfd" || rc=$?
  fi
  exec {state_wfd}>&-
  read_dry_home_state <&"$state_rfd"
  exec {state_rfd}<&-
  if [[ $dry_home_state_complete -eq 0 ]]; then
    dry_warn_err "$preview_fail_warn"
    [[ $rc -ne 0 ]] || rc=1
  fi
  return "$rc"
}
