#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2025-2026 Eser KUBALI
# SPDX-License-Identifier: GPL-3.0-or-later
# lib/shell-hooks.sh: Non-bash TTY1 shell hooks and records

shell_hook_relpath() {
  local shell_kind="$1" strict="${2:-0}"
  case "$shell_kind" in
    bash) printf '.bash_profile\n' ;;
    zsh) _resolve_env_shell_hook_relpath "${ZDOTDIR:-}" "ZDOTDIR" ".zprofile" ".zprofile" "$strict" ;;
    fish) _resolve_env_shell_hook_relpath "${XDG_CONFIG_HOME:-}" "XDG_CONFIG_HOME" ".config/fish/config.fish" "fish/config.fish" "$strict" ;;
    *) return 1 ;;
  esac
}

# shellcheck disable=SC2088 # literal home-relative display paths for user instructions
shell_hook_display_path() {
  local shell_kind="$1" rel=""
  if rel="$(shell_hook_relpath "$shell_kind" 0)"; then
    printf '~/%s\n' "$rel"
    return 0
  fi
  case "$shell_kind" in
    bash) printf '~/.bash_profile\n' ;;
    zsh) printf '~/.zprofile\n' ;;
    fish) printf '~/.config/fish/config.fish\n' ;;
    *) return 1 ;;
  esac
}

# zsh reads .zprofile from ZDOTDIR, which a zshenv file can set without exporting it. True when such a file assigns the
# variable while the environment lacks it; prints the way on. The value stays unread, because only zsh can expand it.
unseen_zdotdir_note() {
  local file lines
  [[ -z "${ZDOTDIR:-}" ]] || return 1
  for file in "${HOME:+${HOME%/}/.zshenv}" "${ZSHENV_FILE:-/etc/zsh/zshenv}"; do
    [[ -f "$file" && -r "$file" ]] || continue
    lines="$(grep -E '^[[:space:]]*((export|typeset|declare)([[:space:]]+-[[:alpha:]]+)*[[:space:]]+)?ZDOTDIR=' "$file")" || continue
    # zsh still reads ~/.zprofile when the value is the home folder itself.
    # shellcheck disable=SC2016 # the text of the file
    grep -Evxq '[^=]*=(~/?|\$\{ZDOTDIR:[-=]~\}|"?(\$HOME|\$\{HOME\}|\$\{ZDOTDIR:[-=](\$HOME|\$\{HOME\})\})/?"?)[[:space:]]*(#.*)?' <<<"$lines" ||
      continue
    printf '%s sets ZDOTDIR, so zsh reads another .zprofile than ~/.zprofile — export ZDOTDIR in that file, log in again, then run: %s --setup-shell zsh\n' \
      "$file" "$(script_cmd install.sh)"
    return 0
  done
  return 1
}

shell_hook_record_file() {
  user_state_file installed-shell-hooks
}

# Set array $1 to the records that can name a hook: the selected state folder's and, when that is another file, the
# default folder's, the only one that knows a hook written before XDG_STATE_HOME was set.
shell_hook_record_files() {
  local -n _files="$1"
  local default_file
  _files=("$(shell_hook_record_file)")
  default_file="$(XDG_STATE_HOME="" shell_hook_record_file)"
  [[ "${_files[0]}" == "$default_file" || "${_files[0]}" -ef "$default_file" ]] || _files+=("$default_file")
}

# Call function $2 with each safe path in shell hook record $1 and the arguments after $3. A record lightXDM cannot
# trust or read fails; with $3 = update it is skipped with a warning.
_read_shell_hook_record() {
  local file="$1" add="$2" warn="" issue="" parent_rc=0 line
  [[ "$3" != update ]] || warn="WARNING: "
  shift 3
  state_path_is_safe "$file" || parent_rc=$?
  # A symlinked ~/.local/state can be the reason why XDG_STATE_HOME is set: it matters only when a record is there.
  if [[ $parent_rc -ne 0 && ! -e "$file" && ! -L "$file" && "$file" != "$(shell_hook_record_file)" ]]; then
    return 0
  elif [[ $parent_rc -eq 1 ]]; then
    issue="$PATH_ISSUE_AT is a symlink; lightXDM keeps its state only in real directories — $(symlinked_state_remedy "$file"), then re-run."
  elif [[ $parent_rc -eq 2 ]]; then
    issue="$PATH_ISSUE_AT is not a directory; make it a real directory, then re-run."
  elif [[ -z "$warn" ]] && ! check_dotfile_dir_writable "$file" search; then
    return 1
  elif [[ -L "$file" ]]; then
    issue="Refusing symlinked shell hook record: $file${warn:+ (skipped)}"
  elif [[ ! -e "$file" ]]; then
    return 0
  elif [[ ! -f "$file" ]]; then
    issue="Refusing non-regular shell hook record: $file${warn:+ (skipped)}"
  elif [[ ! -r "$file" ]]; then
    issue="Cannot read shell hook record: $file${warn:+ (skipped)}"
  fi
  if [[ -n "$issue" ]]; then
    log "$warn$issue"
    [[ -n "$warn" ]]
    return
  fi
  while IFS= read -r line || [[ -n "$line" ]]; do
    [[ -n "$line" ]] || continue
    if ! _is_safe_shell_hook_relpath "$line"; then
      log "WARNING: Ignoring unsafe shell hook record entry in ${file}: $line"
      continue
    fi
    "$add" "$line" "$@"
  done <"$file"
}

record_shell_hook() {
  local rel="$1" file dir line tmp="" parent_rc=0 LC_ALL=C
  local -a lines=() kept=()
  file="$(shell_hook_record_file)"
  dir="${file%/*}"
  state_path_is_safe "$file" || parent_rc=$?
  if [[ $parent_rc -eq 1 ]]; then
    log "WARNING: $PATH_ISSUE_AT is a symlink; lightXDM keeps its state only in real directories — $(symlinked_state_remedy "$file"), then re-run."
    return 0
  elif [[ $parent_rc -eq 2 ]]; then
    log "WARNING: $PATH_ISSUE_AT is not a directory; make it a real directory, then re-run."
    return 0
  fi
  # Even a default or already recorded hook writes its launch counter under this root.
  remember_state_home "$dir"
  [[ "$rel" != ".zprofile" && "$rel" != ".config/fish/config.fish" ]] || return 0
  read_record_lines "$file" lines || return 1
  for line in "${lines[@]}"; do
    [[ -n "$line" ]] || continue
    [[ "$line" != "$rel" ]] || return 0
    kept+=("$line")
  done
  if ! { ensure_user_state_dir "$dir" && state_path_is_safe "$file" &&
    tmp="$(mktemp "$dir/.installed-shell-hooks.XXXXXX")" &&
    { if [[ ${#kept[@]} -gt 0 ]]; then printf '%s\n' "${kept[@]}" "$rel"; else printf '%s\n' "$rel"; fi; } >"$tmp" &&
    chmod 644 -- "$tmp" && mv -Tf -- "$tmp" "$file"; } 2>/dev/null; then
    [[ -z "$tmp" ]] || rm -f -- "$tmp" 2>/dev/null || true
    return 1
  fi
}

# On a failed write, name the state directory at fault and its remedy when check_dotfile_dir_writable finds one;
# a directory that is fine (a full disk, say) keeps the generic warning.
record_shell_hook_or_warn() {
  local file reason=""
  record_shell_hook "$1" && return 0
  file="$(shell_hook_record_file)"
  if reason="$(check_dotfile_dir_writable "$file" 2>&1)"; then
    log "WARNING: Could not save custom shell hook path in $file."
  else
    log "WARNING: Could not save custom shell hook path in $file: ${reason#=> }"
  fi
}

# Drop the paths after $1 from shell hook record $1.
unrecord_shell_hooks() {
  local file="$1" dir line drop_rel match=0 changed=0 tmp="" parent_rc=0 LC_ALL=C
  local -a kept=()
  shift
  [[ $# -gt 0 ]] || return 0
  [[ -e "$file" || -L "$file" ]] || return 0
  dir="${file%/*}"
  state_path_is_safe "$file" || parent_rc=$?
  if [[ $parent_rc -eq 1 || -L "$file" ]]; then
    log "Refusing symlinked shell hook record: $file"
    return 1
  elif [[ $parent_rc -eq 2 ]]; then
    log "Refusing non-directory state path for shell hook record: $dir"
    return 1
  elif [[ ! -f "$file" ]]; then
    log "Refusing non-regular shell hook record: $file"
    return 1
  elif [[ ! -r "$file" ]]; then
    log "Cannot read shell hook record: $file"
    return 1
  fi
  while IFS= read -r line || [[ -n "$line" ]]; do
    [[ -n "$line" ]] || continue
    match=0
    for drop_rel in "$@"; do
      if [[ "$line" == "$drop_rel" ]]; then
        match=1
        changed=1
        break
      fi
    done
    [[ $match -eq 0 ]] && kept+=("$line")
  done <"$file"
  [[ $changed -eq 1 ]] || return 0
  if [[ ${#kept[@]} -eq 0 ]]; then
    if ! rm -f -- "$file" 2>/dev/null; then
      log "Could not remove empty shell hook record $file."
      return 1
    fi
    return 0
  fi
  if ! { state_path_is_safe "$file" &&
    tmp="$(mktemp "$dir/.installed-shell-hooks.XXXXXX")" &&
    printf '%s\n' "${kept[@]}" >"$tmp" &&
    chmod --reference="$file" -- "$tmp" &&
    mv -Tf -- "$tmp" "$file"; } 2>/dev/null; then
    [[ -z "$tmp" ]] || rm -f -- "$tmp" 2>/dev/null || true
    log "Could not update shell hook record $file."
    return 1
  fi
  return 0
}

# Return 0 when login shell ($1: bash|zsh|fish) already has a readable TTY1 auto-start hook.
shell_has_tty1_hook() {
  local shell_kind="$1" rel="" home="" target=""
  [[ -n "${HOME:-}" ]] || return 1
  rel="$(shell_hook_relpath "$shell_kind" 0)" || return 1
  home="${HOME%/}"
  if [[ -n "$home" ]]; then
    target="${home}/${rel}"
  else
    target="/${rel}"
  fi
  [[ -f "$target" && -r "$target" ]] && shell_file_has_trigger "$target"
}

# Emit the canonical non-bash TTY1 auto-start block cleanly on stdout
print_shell_snippet() {
  local snippet="" guard
  case "$1" in
    zsh)
      IFS= read -r -d '' snippet <<'EOF' || true
if [[ -o interactive && -z ${DISPLAY:-} && -z ${WAYLAND_DISPLAY:-} && $(tty) == /dev/tty1 && ! -e $HOME/.config/lightxdm/no-autostart ]]; then
  export PATH="$HOME/.local/bin:$PATH"
  _lightxdm_launcher=""
  if [[ -f $HOME/.wayland-session && -x $HOME/.wayland-session ]]; then
    _lightxdm_launcher="$HOME/.wayland-session"
  elif command -v startx >/dev/null 2>&1; then
    _lightxdm_launcher="startx"
  fi
  if [[ -z $_lightxdm_launcher ]]; then
    _lightxdm_cmd="bash install.sh" _lightxdm_note=" (type install.sh commands in the lightXDM folder)"
    if command -v lightxdm-install >/dev/null 2>&1; then
      _lightxdm_cmd="lightxdm-install" _lightxdm_note=""
    fi
    printf "%s\n" "TTY1 auto-start found no launcher (~/.wayland-session not executable, startx not installed); run $_lightxdm_cmd --doctor$_lightxdm_note" >&2
  elif XDG_STATE_HOME="${XDG_STATE_HOME:-}" XDG_RUNTIME_DIR="${XDG_RUNTIME_DIR:-}" @record_attempt@; then
    _lightxdm_command=("$_lightxdm_launcher")
    _lightxdm_wrapper=$HOME/.config/lightxdm/session-wrapper
    if [[ -f $_lightxdm_wrapper && -x $_lightxdm_wrapper && -O $_lightxdm_wrapper && ! -L $_lightxdm_wrapper ]]; then
      _lightxdm_command=("$_lightxdm_wrapper" "$_lightxdm_launcher")
    elif [[ -e $_lightxdm_wrapper || -L $_lightxdm_wrapper ]]; then
      printf "%s\n" "TTY1 session wrapper ignored: $_lightxdm_wrapper must be a regular executable file you own." >&2
    fi
    _lightxdm_empty=${XDG_RUNTIME_DIR:-}/lightxdm-empty/start
    [[ ! -f $_lightxdm_empty || ! -x $_lightxdm_empty || ! -O $_lightxdm_empty ]] ||
      _lightxdm_command=("$_lightxdm_empty" "${_lightxdm_command[@]}")
    if [[ -e $HOME/.config/lightxdm/return-to-shell ]]; then
      if [[ -e $HOME/.config/lightxdm/session-journal ]] && command -v systemd-cat >/dev/null 2>&1; then
        systemd-cat -t lightxdm "${_lightxdm_command[@]}"
      else
        "${_lightxdm_command[@]}"
      fi
      printf "Desktop session ended (status %d); this shell stays logged in on TTY1. Type exit to log out.\n" "$?"
    else
      if [[ -e $HOME/.config/lightxdm/session-journal ]] && command -v systemd-cat >/dev/null 2>&1; then
        exec systemd-cat -t lightxdm "${_lightxdm_command[@]}"
      fi
      exec "${_lightxdm_command[@]}"
    fi
  fi
  unset _lightxdm_launcher _lightxdm_wrapper _lightxdm_empty _lightxdm_command _lightxdm_cmd _lightxdm_note
elif [[ -o interactive && -z ${DISPLAY:-} && -z ${WAYLAND_DISPLAY:-} && $(tty) == /dev/tty1 && -e $HOME/.config/lightxdm/no-autostart ]]; then
  _lightxdm_cmd="bash install.sh" _lightxdm_note=" (type install.sh commands in the lightXDM folder)"
  if command -v lightxdm-install >/dev/null 2>&1; then
    _lightxdm_cmd="lightxdm-install" _lightxdm_note=""
  fi
  printf "%s\n" "TTY1 auto-start is paused (~/.config/lightxdm/no-autostart). Diagnose: $_lightxdm_cmd --doctor; restore and resume: $_lightxdm_cmd --recover; read the crash log: $_lightxdm_cmd --session-log; resume without restoring dotfiles: $_lightxdm_cmd --resume-autostart$_lightxdm_note" >&2
  unset _lightxdm_cmd _lightxdm_note
fi
EOF
      ;;
    fish)
      IFS= read -r -d '' snippet <<'EOF' || true
if status is-login; and status is-interactive; and test -z "$DISPLAY"; and test -z "$WAYLAND_DISPLAY"; and test (tty) = /dev/tty1; and not test -e "$HOME/.config/lightxdm/no-autostart"
  set -gx PATH $HOME/.local/bin $PATH
  set -l _lightxdm_launcher ""
  if test -f "$HOME/.wayland-session"; and test -x "$HOME/.wayland-session"
    set _lightxdm_launcher "$HOME/.wayland-session"
  else if command -q startx
    set _lightxdm_launcher startx
  end
  if test -z "$_lightxdm_launcher"
    set -l _lightxdm_cmd "bash install.sh"
    set -l _lightxdm_note " (type install.sh commands in the lightXDM folder)"
    if command -q lightxdm-install
      set _lightxdm_cmd lightxdm-install
      set _lightxdm_note ""
    end
    printf "%s\n" "TTY1 auto-start found no launcher (~/.wayland-session not executable, startx not installed); run $_lightxdm_cmd --doctor$_lightxdm_note" >&2
  else if XDG_STATE_HOME="$XDG_STATE_HOME" XDG_RUNTIME_DIR="$XDG_RUNTIME_DIR" @record_attempt@
    set -l _lightxdm_command $_lightxdm_launcher
    set -l _lightxdm_wrapper "$HOME/.config/lightxdm/session-wrapper"
    if test -f "$_lightxdm_wrapper"; and test -x "$_lightxdm_wrapper"; and test -O "$_lightxdm_wrapper"; and not test -L "$_lightxdm_wrapper"
      set _lightxdm_command $_lightxdm_wrapper $_lightxdm_launcher
    else if test -e "$_lightxdm_wrapper"; or test -L "$_lightxdm_wrapper"
      printf "%s\n" "TTY1 session wrapper ignored: $_lightxdm_wrapper must be a regular executable file you own." >&2
    end
    set -l _lightxdm_empty "$XDG_RUNTIME_DIR/lightxdm-empty/start"
    if test -f "$_lightxdm_empty"; and test -x "$_lightxdm_empty"; and test -O "$_lightxdm_empty"
      set _lightxdm_command $_lightxdm_empty $_lightxdm_command
    end
    if test -e "$HOME/.config/lightxdm/return-to-shell"
      if test -e "$HOME/.config/lightxdm/session-journal"; and command -q systemd-cat
        systemd-cat -t lightxdm $_lightxdm_command
      else
        command $_lightxdm_command
      end
      printf "Desktop session ended (status %d); this shell stays logged in on TTY1. Type exit to log out.\n" $status
    else
      if test -e "$HOME/.config/lightxdm/session-journal"; and command -q systemd-cat
        exec systemd-cat -t lightxdm $_lightxdm_command
      end
      exec $_lightxdm_command
    end
  end
else if status is-login; and status is-interactive; and test -z "$DISPLAY"; and test -z "$WAYLAND_DISPLAY"; and test (tty) = /dev/tty1; and test -e "$HOME/.config/lightxdm/no-autostart"
  set -l _lightxdm_cmd "bash install.sh"
  set -l _lightxdm_note " (type install.sh commands in the lightXDM folder)"
  if command -q lightxdm-install
    set _lightxdm_cmd lightxdm-install
    set _lightxdm_note ""
  end
  printf "%s\n" "TTY1 auto-start is paused (~/.config/lightxdm/no-autostart). Diagnose: $_lightxdm_cmd --doctor; restore and resume: $_lightxdm_cmd --recover; read the crash log: $_lightxdm_cmd --session-log; resume without restoring dotfiles: $_lightxdm_cmd --resume-autostart$_lightxdm_note" >&2
end
EOF
      ;;
    *)
      log "Invalid shell for --shell-snippet: $1 (valid shells: zsh fish)"
      return 1
      ;;
  esac
  # Embed the shipped guard so a copied hook works without the installer or a managed ~/.bash_profile.
  if ! guard="$(awk '$0 == "_lightxdm_record_attempt() (" { emit = 1 } emit { print; if ($0 == ")") exit }' "$SCRIPT_DIR/dotfiles/.bash_profile")" ||
    [[ "$guard" != *$'\n)' ]]; then
    log "Could not read the TTY1 crash guard from the bundled .bash_profile." >&2
    return 1
  fi
  guard+=$'\n_lightxdm_record_attempt'
  # Both shells accept single-quoted multiline arguments. Fish also interprets doubled backslashes inside them.
  [[ "$1" != fish ]] || guard="${guard//\\/\\\\}"
  guard="${guard//\'/\'\\\'\'}"
  printf "%sBASH_ENV= /bin/bash -c '%s'%s" "${snippet%%@record_attempt@*}" "$guard" "${snippet#*@record_attempt@}"
}

# Print the managed block for shell $1 (zsh|fish). An update replaces everything between the markers, so the block says so.
print_managed_shell_hook() {
  printf '%s\n' "$SHELL_HOOK_BEGIN" "# lightXDM rewrites this block; keep your own lines outside it." &&
    print_shell_snippet "$1" &&
    printf '%s\n' "$SHELL_HOOK_END"
}

resolve_setup_shell() {
  local spec="$1" real_user login_shell=""
  case "$spec" in
    zsh | fish | remove)
      printf '%s\n' "$spec"
      return 0
      ;;
    auto)
      real_user="$(desktop_user)" || real_user=""
      if [[ -n "$real_user" ]] && command -v getent >/dev/null 2>&1; then
        login_shell="$(getent passwd "$real_user" | cut -d: -f7 || true)"
      fi
      case "$login_shell" in
        *zsh)
          printf 'zsh\n'
          return 0
          ;;
        *fish)
          printf 'fish\n'
          return 0
          ;;
        *bash)
          printf 'bash\n'
          return 0
          ;;
        *)
          log "Unsupported or unknown login shell${login_shell:+ ($login_shell)} for --setup-shell auto (pass zsh or fish explicitly)."
          return 1
          ;;
      esac
      ;;
    *)
      log "Invalid option for --setup-shell: $spec (valid options: zsh fish auto remove)"
      return 1
      ;;
  esac
}

check_shell_hook_path_safe() {
  _check_home_relpath_safe "$1" "${2:-0}" "shell hook" "shell configuration file"
}

check_shell_hook_markers() {
  local target="$1" quiet="${2:-0}"
  _check_fenced_block_markers "$target" "$SHELL_HOOK_BEGIN" "$SHELL_HOOK_END" "$quiet" \
    "Found incomplete lightXDM hook markers in $target; remove them before rerunning --setup-shell."
}

_is_safe_shell_hook_relpath() {
  local rel="$1" seg=""
  local -a segs=()
  [[ -n "$rel" && "$rel" != /* && "$rel" != */ && "$rel" != *//* ]] || return 1
  IFS=/ read -r -a segs <<<"$rel"
  for seg in "${segs[@]}"; do
    [[ -n "$seg" && "$seg" != "." && "$seg" != ".." ]] || return 1
  done
  return 0
}

# Collect candidate HOME-relative shell hook paths for --setup-shell remove into caller-scoped
# _SHELL_HOOK_REMOVE_RELS, and the records they can stand in into _SHELL_HOOK_REMOVE_RECORD_FILES.
_collect_shell_hook_remove_candidates() {
  local home="${HOME%/}" env_rel="" rec_file=""
  _SHELL_HOOK_REMOVE_RELS=()

  if [[ -z "${HOME:-}" ]]; then
    log "HOME is unset; cannot locate shell configuration file."
    return 1
  fi
  [[ -n "$home" ]] || home="/"
  if [[ -L "$home" || ! -d "$home" ]]; then
    log "Refusing unsafe home directory for shell hook: $HOME"
    return 1
  fi
  if [[ ! -x "$home" ]]; then
    log "Cannot search home directory for shell hook: $home"
    return 1
  fi

  _add_remove_hook_candidate() {
    local cand="$1" existing=""
    _is_safe_shell_hook_relpath "$cand" || return 0
    for existing in "${_SHELL_HOOK_REMOVE_RELS[@]}"; do
      [[ "$existing" == "$cand" ]] && return 0
    done
    _SHELL_HOOK_REMOVE_RELS+=("$cand")
  }

  _add_remove_hook_candidate ".zprofile"
  _add_remove_hook_candidate ".config/fish/config.fish"

  if env_rel="$(shell_hook_relpath zsh 0 2>/dev/null)"; then
    _add_remove_hook_candidate "$env_rel"
  elif [[ -n "${ZDOTDIR:-}" ]]; then
    log "WARNING: Ignoring unsafe or out-of-HOME ZDOTDIR ($ZDOTDIR) during --setup-shell remove."
  fi
  if env_rel="$(shell_hook_relpath fish 0 2>/dev/null)"; then
    _add_remove_hook_candidate "$env_rel"
  elif [[ -n "${XDG_CONFIG_HOME:-}" ]]; then
    log "WARNING: Ignoring unsafe or out-of-HOME XDG_CONFIG_HOME ($XDG_CONFIG_HOME) during --setup-shell remove."
  fi

  shell_hook_record_files _SHELL_HOOK_REMOVE_RECORD_FILES
  for rec_file in "${_SHELL_HOOK_REMOVE_RECORD_FILES[@]}"; do
    _read_shell_hook_record "$rec_file" _add_remove_hook_candidate remove || return 1
  done
  return 0
}

_validate_shell_hook_remove_candidates() {
  local preview="${1:-0}" home="${HOME%/}" rel="" target="" marker_rc=0 rec_file="" probe=""
  local -A rec_needs_write=()
  [[ -n "$home" ]] || home="/"
  for rel in "${_SHELL_HOOK_REMOVE_RELS[@]}"; do
    [[ "$home" == "/" ]] && target="/${rel}" || target="${home}/${rel}"
    # The remove loop writes only files that carry lightXDM markers, so a marker-free file's path safety is irrelevant.
    if [[ -f "$target" && -r "$target" ]]; then
      marker_rc=0
      check_shell_hook_markers "$target" 1 || marker_rc=$?
      [[ $marker_rc -ne 0 ]] || continue
    elif [[ ! -f "$target" ]]; then
      # The remove loop skips non-files too; only an unsearchable directory above the resolved path can hide a marked file.
      probe="$(pam_resolve_probe_dir "$target")"
      [[ -d "$probe" && ! -x "$probe" ]] || continue
    fi
    check_shell_hook_path_safe "$rel" 1 || return 1
    if [[ -f "$target" ]]; then
      marker_rc=0
      check_shell_hook_markers "$target" || marker_rc=$?
      if [[ $marker_rc -eq 1 ]]; then
        return 1
      fi
      if [[ $marker_rc -eq 2 && $preview -eq 0 ]]; then
        check_shell_hook_path_safe "$rel" 0 || return 1
        for rec_file in "${_SHELL_HOOK_REMOVE_RECORD_FILES[@]}"; do
          ! grep -Fxq -- "$rel" "$rec_file" 2>/dev/null || rec_needs_write["$rec_file"]=1
        done
      fi
    fi
  done
  for rec_file in "${!rec_needs_write[@]}"; do
    check_dotfile_dir_writable "$rec_file" || return 1
  done
  return 0
}

validate_setup_shell() {
  local spec="$1" preview="${2:-0}" resolved rel target home="${HOME%/}"
  resolved="$(resolve_setup_shell "$spec")" || return 1
  if [[ "$resolved" == "bash" ]]; then
    return 0
  fi
  if [[ "$resolved" == "remove" ]]; then
    local -a _SHELL_HOOK_REMOVE_RELS=() _SHELL_HOOK_REMOVE_RECORD_FILES=()
    _collect_shell_hook_remove_candidates || return 1
    _validate_shell_hook_remove_candidates "$preview" || return 1
    return 0
  fi
  [[ -n "$home" ]] || home="/"
  rel="$(shell_hook_relpath "$resolved" 1)" || return 1
  check_shell_hook_path_safe "$rel" "$preview" || return 1
  [[ "$home" == "/" ]] && target="/${rel}" || target="${home}/${rel}"
  if [[ -f "$target" ]]; then
    case "$(shell_hook_file_state "$target" "$resolved")" in
      malformed | ambiguous) return 1 ;;
    esac
  fi
  return 0
}

# Replace the fenced lightXDM shell-hook block inside $1 using block file $2, writing result to $3.
_write_managed_shell_hook_block() {
  _write_managed_fenced_block "$1" "$SHELL_HOOK_BEGIN" "$SHELL_HOOK_END" "$2" "$3"
}

_infer_managed_shell_hook_kind() {
  local rel="$1" target="$2" hint_kind="${3:-}" line="" inside=0 block_text=""
  if [[ "$hint_kind" == "zsh" || "$hint_kind" == "fish" ]]; then
    printf '%s\n' "$hint_kind"
    return 0
  fi
  case "$rel" in
    .zprofile | *.zprofile | *.zsh)
      printf 'zsh\n'
      return 0
      ;;
    .config/fish/config.fish | */config.fish | *.fish)
      printf 'fish\n'
      return 0
      ;;
  esac
  while IFS= read -r line || [[ -n "$line" ]]; do
    if [[ "$line" == "$SHELL_HOOK_BEGIN" ]]; then
      inside=1
    elif [[ "$line" == "$SHELL_HOOK_END" ]]; then
      break
    elif [[ $inside -eq 1 ]]; then
      block_text+="${line}"$'\n'
    fi
  done <"$target" || return 1
  if [[ "$block_text" == *"status is-login"* || "$block_text" == *"and test "* || "$block_text" == *"set -l _lightxdm"* ]]; then
    printf 'fish\n'
    return 0
  elif [[ "$block_text" == *"[["* || "$block_text" == *"exec "* || "$block_text" == *"startx"* || "$block_text" == *".wayland-session"* ]]; then
    printf 'zsh\n'
    return 0
  fi
  return 1
}

# During --update, refresh intact outdated managed zsh/fish shell hooks while leaving unmanaged
# files alone and reporting symlinks, malformed markers, or permission issues without failing updates.
refresh_managed_shell_hooks_on_update() {
  local preview="${1:-0}" home="${HOME%/}"
  local -a rels=() hints=() explicit_flags=()
  [[ -n "${HOME:-}" ]] || return 0
  [[ -n "$home" ]] || home="/"
  if [[ -L "$home" || ! -d "$home" || ! -x "$home" ]]; then
    log "WARNING: Refusing unsafe home directory for shell hook update: $HOME"
    return 0
  fi

  _add_update_hook_candidate() {
    local cand="$1" hint="$2" explicit="${3:-0}" i=0
    _is_safe_shell_hook_relpath "$cand" || return 0
    for ((i = 0; i < ${#rels[@]}; i++)); do
      if [[ "${rels[$i]}" == "$cand" ]]; then
        [[ -z "${hints[$i]}" && -n "$hint" ]] && hints[i]="$hint"
        [[ $explicit -eq 1 ]] && explicit_flags[i]=1
        return 0
      fi
    done
    rels+=("$cand")
    hints+=("$hint")
    explicit_flags+=("$explicit")
  }

  local login_user="" login_shell="" active_kind="" active_rel=""
  login_user="$(desktop_user)" || login_user=""
  if [[ -n "$login_user" ]] && command -v getent >/dev/null 2>&1; then
    login_shell="$(getent passwd "$login_user" 2>/dev/null | cut -d: -f7 || true)"
  fi
  case "$login_shell" in
    *zsh) active_kind="zsh" ;;
    *fish) active_kind="fish" ;;
  esac
  if [[ -n "$active_kind" ]]; then
    active_rel="$(shell_hook_relpath "$active_kind" 0 2>/dev/null || true)"
  fi

  local is_act=0
  [[ "$active_rel" == ".zprofile" ]] && is_act=1
  _add_update_hook_candidate ".zprofile" "zsh" "$is_act"
  is_act=0
  [[ "$active_rel" == ".config/fish/config.fish" ]] && is_act=1
  _add_update_hook_candidate ".config/fish/config.fish" "fish" "$is_act"

  local env_rel=""
  if env_rel="$(shell_hook_relpath zsh 0 2>/dev/null)"; then
    is_act=0
    [[ "$active_rel" == "$env_rel" ]] && is_act=1
    _add_update_hook_candidate "$env_rel" "zsh" "$is_act"
  fi
  if env_rel="$(shell_hook_relpath fish 0 2>/dev/null)"; then
    is_act=0
    [[ "$active_rel" == "$env_rel" ]] && is_act=1
    _add_update_hook_candidate "$env_rel" "fish" "$is_act"
  fi

  local rec_file="" rec_files=()
  shell_hook_record_files rec_files
  for rec_file in "${rec_files[@]}"; do
    _read_shell_hook_record "$rec_file" _add_update_hook_candidate update "" 1
  done

  local idx=0 rel="" target="" hint="" explicit=0 parent_bad="" dir_seg="" check_dir="" parent_acc=""
  local -a dir_segs=()
  for ((idx = 0; idx < ${#rels[@]}; idx++)); do
    rel="${rels[$idx]}"
    hint="${hints[$idx]}"
    explicit="${explicit_flags[$idx]}"
    [[ "$home" == "/" ]] && target="/${rel}" || target="${home}/${rel}"
    parent_bad=""
    parent_acc=""
    if [[ "$rel" == */* ]]; then
      IFS=/ read -r -a dir_segs <<<"${rel%/*}"
      for dir_seg in "${dir_segs[@]}"; do
        [[ -n "$dir_seg" ]] || continue
        parent_acc+="/$dir_seg"
        [[ "$home" == "/" ]] && check_dir="$parent_acc" || check_dir="${home}${parent_acc}"
        if [[ -L "$check_dir" ]]; then
          parent_bad="symlinked directory ($check_dir)"
          break
        elif [[ -e "$check_dir" && ! -d "$check_dir" ]]; then
          parent_bad="non-directory path ($check_dir)"
          break
        elif [[ -d "$check_dir" && ! -x "$check_dir" ]]; then
          parent_bad="unsearchable directory ($check_dir)"
          break
        fi
      done
    fi

    if [[ -n "$parent_bad" ]]; then
      if [[ $explicit -eq 1 ]] || { [[ -f "$target" && ! -L "$target" && -r "$target" ]] && grep -Fq -- "$SHELL_HOOK_BEGIN" "$target" 2>/dev/null; }; then
        if [[ $preview -eq 1 ]]; then
          printf 'Shell hook: %s (stays: %s; --update)\n' "$target" "$parent_bad"
        else
          log "WARNING: Skipping shell hook $target during --update: $parent_bad."
        fi
      fi
      continue
    fi

    [[ -e "$target" || -L "$target" ]] || continue

    if [[ -L "$target" ]]; then
      if [[ $explicit -eq 1 ]] || { [[ -f "$target" && -r "$target" ]] && grep -Fq -- "$SHELL_HOOK_BEGIN" "$target" 2>/dev/null; }; then
        if [[ $preview -eq 1 ]]; then
          printf 'Shell hook: %s (stays: symlink ignored; --update)\n' "$target"
        else
          log "WARNING: Refusing symlinked shell hook file $target; leaving untouched during --update."
        fi
      fi
      continue
    fi
    if [[ ! -f "$target" ]]; then
      if [[ $explicit -eq 1 ]]; then
        if [[ $preview -eq 1 ]]; then
          printf 'Shell hook: %s (stays: not a regular file; --update)\n' "$target"
        else
          log "WARNING: Skipping non-regular shell hook file $target during --update."
        fi
      fi
      continue
    fi
    if [[ ! -r "$target" ]]; then
      if [[ $explicit -eq 1 ]]; then
        if [[ $preview -eq 1 ]]; then
          printf 'Shell hook: %s (stays: unreadable; --update)\n' "$target"
        else
          log "WARNING: Cannot read shell hook $target during --update; leaving untouched."
        fi
      fi
      continue
    fi

    local marker_rc=0
    check_shell_hook_markers "$target" 1 || marker_rc=$?
    if [[ $marker_rc -eq 0 ]]; then
      continue
    elif [[ $marker_rc -eq 1 ]]; then
      if [[ $preview -eq 1 ]]; then
        printf 'Shell hook: %s (left alone: incomplete lightXDM hook markers; --update)\n' "$target"
      else
        log "WARNING: Found incomplete lightXDM hook markers in $target; leaving untouched during --update."
      fi
      continue
    fi

    local kind=""
    if ! kind="$(_infer_managed_shell_hook_kind "$rel" "$target" "$hint")"; then
      log "WARNING: Could not identify shell kind (zsh or fish) for managed hook in $target; leaving untouched during --update."
      continue
    fi
    if managed_shell_hook_is_current "$kind" "$target"; then
      continue
    fi
    # A package update asks nobody, so it replaces only a block that nobody edited, in a file with one name: that of
    # v1.2.0 to v1.7.1 for zsh or fish. Whoever changes a released block adds its checksum here.
    # shellcheck disable=SC2034  # both are read by renew_after_package_update in lib/dotfiles.sh
    if [[ -n "${package_update_left:-}" ]]; then
      case "$(stat -c %h -- "$target") $(awk -v first="$SHELL_HOOK_BEGIN" -v last="$SHELL_HOOK_END" '$0 == first { on = 1 } on; $0 == last { exit }' "$target" | sha256sum)" in
        "1 257293327d65bbd15af73db709ca1805ef9a0ddaa82128bbfac6bdb2a195fb97"* | "1 760cf03758311c16b5c1bfe6be59ebbdb6a2131e7952ef708c9bc8f901da28b1"* | \
          "1 55fff368c6a6981261b0069e799d437541d538cad52ef2fc1e89d31ee53f3a67"* | "1 a8599e08a14d95019ebcb90a3858c3568141590041b95573307228328194da59"*)
          package_update_due=1
          ;;
        *)
          package_update_left=1
          continue
          ;;
      esac
    fi

    local target_parent="${target%/*}"
    if [[ ! -w "$target" || ! -w "$target_parent" ]]; then
      if [[ $preview -eq 1 ]]; then
        printf 'Shell hook: %s (stays: not writable; --update)\n' "$target"
      else
        log "WARNING: Cannot write shell hook $target during --update; leaving untouched."
      fi
      continue
    elif [[ $preview -eq 1 ]]; then
      printf 'Shell hook (%s): would update managed block in %s\n' "$kind" "$target"
      continue
    fi

    local block_file="" tmp="" dest_tmp=""
    block_file="$(mktemp)" || {
      log "WARNING: Failed preparing shell hook update for $target."
      continue
    }
    tmp="$(mktemp)" || {
      rm -f -- "$block_file"
      log "WARNING: Failed preparing shell hook update for $target."
      continue
    }
    if ! print_managed_shell_hook "$kind" >"$block_file"; then
      rm -f -- "$block_file" "$tmp"
      log "WARNING: Failed preparing shell hook update for $target."
      continue
    fi
    dest_tmp="$(mktemp "${target_parent}/.${target##*/}.lightxdm.XXXXXX")" || {
      rm -f -- "$block_file" "$tmp"
      log "WARNING: Failed preparing shell hook update for $target."
      continue
    }
    if ! { _write_managed_shell_hook_block "$target" "$block_file" "$tmp" && cat "$tmp" >"$dest_tmp" && chmod --reference="$target" -- "$dest_tmp" && mv -Tf -- "$dest_tmp" "$target"; }; then
      rm -f -- "$block_file" "$tmp" "$dest_tmp"
      log "WARNING: Failed updating managed shell hook in $target; leaving untouched."
      continue
    fi
    rm -f -- "$block_file" "$tmp"
    record_shell_hook_or_warn "$rel"
    update_note "Renewed $target"
    log "Updated lightXDM shell hook ($kind) in $target."
  done
}

apply_shell_hook() {
  local spec="$1" preview="${2:-0}" resolved rel target home="${HOME%/}" parent_dir
  resolved="$(resolve_setup_shell "$spec")" || return 1
  if [[ "$resolved" == "bash" ]]; then
    if [[ $preview -eq 1 ]]; then
      printf 'Shell hook (auto): bash reads ~/.bash_profile for TTY1 setup.\n'
    else
      log "Bash reads ~/.bash_profile for TTY1 setup."
    fi
    return 0
  fi

  if [[ "$resolved" == "remove" ]]; then
    local -a _SHELL_HOOK_REMOVE_RELS=() _SHELL_HOOK_REMOVE_RECORD_FILES=() removed_rels=()
    _collect_shell_hook_remove_candidates || return 1
    _validate_shell_hook_remove_candidates "$preview" || return 1
    [[ -n "$home" ]] || home="/"
    local found_any=0 marker_rc=0 rm_tmp="" dest_tmp="" rec_file=""
    for rel in "${_SHELL_HOOK_REMOVE_RELS[@]}"; do
      [[ "$home" == "/" ]] && target="/${rel}" || target="${home}/${rel}"
      [[ -f "$target" ]] || continue
      marker_rc=0
      check_shell_hook_markers "$target" || marker_rc=$?
      if [[ $marker_rc -eq 0 ]]; then
        continue
      fi
      [[ $marker_rc -eq 2 ]] || return 1
      found_any=1
      rm_tmp="$(mktemp)" || return 1
      if ! _write_managed_shell_hook_block "$target" "" "$rm_tmp"; then
        rm -f -- "$rm_tmp"
        log "Failed removing lightXDM shell hook block from $target."
        return 1
      fi
      if [[ ! -s "$rm_tmp" ]]; then
        rm -f -- "$rm_tmp"
        if [[ $preview -eq 1 ]]; then
          printf 'Shell hook: would remove %s (only managed lightXDM block present)\n' "$target"
          removed_rels+=("$rel")
          continue
        fi
        if ! rm -f -- "$target"; then
          log "Failed removing lightXDM shell hook file $target."
          return 1
        fi
        removed_rels+=("$rel")
        log "Removed lightXDM shell hook ($target removed cleanly)."
        continue
      fi
      if [[ $preview -eq 1 ]]; then
        rm -f -- "$rm_tmp"
        printf 'Shell hook: would remove managed lightXDM block from %s\n' "$target"
        removed_rels+=("$rel")
        continue
      fi
      parent_dir="${target%/*}"
      dest_tmp="$(mktemp "${parent_dir}/.${target##*/}.lightxdm.XXXXXX")" || {
        rm -f -- "$rm_tmp"
        return 1
      }
      if ! { cat "$rm_tmp" >"$dest_tmp" && chmod --reference="$target" -- "$dest_tmp" && mv -Tf -- "$dest_tmp" "$target"; }; then
        rm -f -- "$rm_tmp" "$dest_tmp"
        log "Failed removing lightXDM shell hook block from $target."
        return 1
      fi
      rm -f -- "$rm_tmp"
      removed_rels+=("$rel")
      log "Removed managed lightXDM shell hook block from $target."
    done
    if [[ $found_any -eq 0 ]]; then
      if [[ $preview -eq 1 ]]; then
        printf 'Shell hook: no managed lightXDM blocks found (nothing to remove)\n'
      else
        log "No managed lightXDM shell hooks found; nothing to remove."
      fi
      return 0
    fi
    if [[ $preview -eq 1 ]]; then
      for rec_file in "${_SHELL_HOOK_REMOVE_RECORD_FILES[@]}"; do
        for rel in "${removed_rels[@]}"; do
          if grep -Fxq -- "$rel" "$rec_file" 2>/dev/null; then
            printf 'Shell hook record: would drop removed entries from %s\n' "$rec_file"
            break
          fi
        done
      done
      return 0
    fi
    for rec_file in "${_SHELL_HOOK_REMOVE_RECORD_FILES[@]}"; do
      unrecord_shell_hooks "$rec_file" "${removed_rels[@]}" || return 1
    done
    return 0
  fi

  [[ -n "$home" ]] || home="/"
  rel="$(shell_hook_relpath "$resolved" 1)" || return 1
  check_shell_hook_path_safe "$rel" "$preview" || return 1
  [[ "$home" == "/" ]] && target="/${rel}" || target="${home}/${rel}"
  parent_dir="${target%/*}"

  local block_file tmp="" dest_tmp="" zdotdir_note="" own_note=""
  if [[ "$resolved" == zsh ]] && zdotdir_note="$(unseen_zdotdir_note)"; then
    log "WARNING: $zdotdir_note"
  fi
  block_file="$(mktemp)" || return 1
  if ! print_managed_shell_hook "$resolved" >"$block_file"; then
    rm -f -- "$block_file"
    return 1
  fi

  if [[ -f "$target" ]]; then
    local hook_state
    hook_state="$(shell_hook_file_state "$target" "$resolved")"
    if [[ "$hook_state" == malformed || "$hook_state" == ambiguous ]]; then
      rm -f -- "$block_file"
      return 1
    fi
    if [[ "$hook_state" == managed ]]; then
      tmp="$(mktemp)" || {
        rm -f -- "$block_file"
        return 1
      }
      if ! _write_managed_shell_hook_block "$target" "$block_file" "$tmp"; then
        rm -f -- "$block_file" "$tmp"
        log "Failed updating shell hook in $target."
        return 1
      fi
      if [[ "$(sha256sum < "$tmp")" == "$(sha256sum < "$target")" ]]; then
        rm -f -- "$block_file" "$tmp"
        if [[ $preview -eq 1 ]]; then
          printf 'Shell hook (%s): already up to date in %s\n' "$resolved" "$target"
        else
          record_shell_hook_or_warn "$rel"
          log "Shell hook ($resolved) is already up to date in $target."
        fi
        return 0
      fi
      if [[ $preview -eq 1 ]]; then
        rm -f -- "$block_file" "$tmp"
        printf 'Shell hook (%s): would update managed block in %s\n' "$resolved" "$target"
        return 0
      fi
      dest_tmp="$(mktemp "${parent_dir}/.${target##*/}.lightxdm.XXXXXX")" || {
        rm -f -- "$block_file" "$tmp"
        return 1
      }
      if ! { cat "$tmp" >"$dest_tmp" && chmod --reference="$target" -- "$dest_tmp" && mv -Tf -- "$dest_tmp" "$target"; }; then
        rm -f -- "$block_file" "$tmp" "$dest_tmp"
        log "Failed writing updated shell hook to $target."
        return 1
      fi
      rm -f -- "$block_file" "$tmp"
      record_shell_hook_or_warn "$rel"
      log "Updated lightXDM shell hook ($resolved) in $target."
      return 0
    fi

    if [[ "$hook_state" == custom ]]; then
      rm -f -- "$block_file"
      # The way on in the words of the ambiguous case (shell_hook_file_state).
      own_note="It is not lightXDM's managed block. To let lightXDM start the desktop, remove your own TTY1 start block there, then run --setup-shell again."
      if [[ $preview -eq 1 ]]; then
        printf 'Shell hook (%s): existing TTY1 trigger found in %s (leaving untouched). %s\n' "$resolved" "$target" "$own_note"
      else
        log "Existing TTY1 auto-start trigger already present in $target; leaving untouched. $own_note"
      fi
      return 0
    fi

    if [[ $preview -eq 1 ]]; then
      rm -f -- "$block_file"
      printf 'Shell hook (%s): would append managed block to %s\n' "$resolved" "$target"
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
        chmod --reference="$target" -- "$dest_tmp" &&
        mv -Tf -- "$dest_tmp" "$target"
    }; then
      rm -f -- "$block_file" "$dest_tmp"
      log "Failed writing shell hook to $target."
      return 1
    fi
    rm -f -- "$block_file"
    record_shell_hook_or_warn "$rel"
    log "Installed lightXDM shell hook ($resolved) in $target."
    return 0
  fi

  if [[ $preview -eq 1 ]]; then
    rm -f -- "$block_file"
    printf 'Shell hook (%s): would create %s with managed TTY1 auto-start block\n' "$resolved" "$target"
    return 0
  fi

  if [[ -n "$parent_dir" ]]; then
    mkdir -p -- "$parent_dir" || {
      rm -f -- "$block_file"
      return 1
    }
  fi
  dest_tmp="$(mktemp "${parent_dir}/.${target##*/}.lightxdm.XXXXXX")" || {
    rm -f -- "$block_file"
    return 1
  }
  if ! { cat "$block_file" >"$dest_tmp" && chmod 644 -- "$dest_tmp" && mv -Tf -- "$dest_tmp" "$target"; }; then
    rm -f -- "$block_file" "$dest_tmp"
    log "Failed writing shell hook to $target."
    return 1
  fi
  rm -f -- "$block_file"
  record_shell_hook_or_warn "$rel"
  log "Installed lightXDM shell hook ($resolved) in $target."
  return 0
}
