#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2025-2026 Eser KUBALI
# SPDX-License-Identifier: GPL-3.0-or-later
# lib/sessions.sh: Freedesktop session discovery, custom templates and launcher checks

# Print the session template path for a session id
xinitrc_template() {
  if [[ -n "${SESSION_PREVIEW_TEMPLATE:-}" ]]; then
    printf '%s\n' "$SESSION_PREVIEW_TEMPLATE"
    return 0
  fi
  local name=".xinitrc-$1"
  case "$1" in
    plasma | gnome | budgie) name=".wayland-session-$1" ;;
    xfce | lxqt | lxde | mate | cinnamon | i3) ;;
    *)
      local wayland_template="$HOME/.config/lightxdm/.wayland-session-$1"
      if [[ -f "$wayland_template" ]]; then
        if [[ -f "$HOME/.config/lightxdm/$name" ]]; then
          log "Both $HOME/.config/lightxdm/$name and $wayland_template exist; keep only one session template for $1."
          return 1
        fi
        name=".wayland-session-$1"
      elif [[ ! -f "$HOME/.config/lightxdm/$name" &&
        -f "$HOME/.wayland-session" && -x "$HOME/.wayland-session" &&
        ! -e "$HOME/.xinitrc" && ! -L "$HOME/.xinitrc" ]]; then
        # Only the installed desktop owns ~/.wayland-session; another custom id may be an X11 window manager.
        # shellcheck disable=SC2034  # scoped for read_install_choices in lib/choices.sh
        local SAVED_CHOICES_DE="" SAVED_CHOICES_NO_PACKAGES="" SAVED_CHOICES_PACKAGES="" SAVED_CHOICES_KEYRING="" SAVED_CHOICES_NO_KEYRING=""
        if read_install_choices && [[ "$SAVED_CHOICES_DE" == "$1" ]]; then
          name=".wayland-session-$1"
        fi
      fi
      ;;
  esac
  if [[ -f "$HOME/.config/lightxdm/$name" ]]; then
    printf '%s\n' "$HOME/.config/lightxdm/$name"
  else
    printf '%s\n' "$SCRIPT_DIR/dotfiles/$name"
  fi
}

# Match a Desktop Action group against whole IDs in the semicolon-separated Actions value.
desktop_action_group_declared() {
  local list="$1;" group="$2" action="" valid=1 part='^([^;\\]*)(\\.|;)'
  while [[ "$list" =~ $part ]]; do
    action+="${BASH_REMATCH[1]}"
    list="${list:${#BASH_REMATCH[0]}}"
    # shellcheck disable=SC1003  # Literal escape sequences, not a quote escape.
    case "${BASH_REMATCH[2]}" in
      ';')
        [[ $valid -eq 1 && -n "$action" && "$group" == "[Desktop Action $action]" ]] && return 0
        action="" valid=1
        ;;
      '\;' | '\\') action+="${BASH_REMATCH[2]:1}" ;;
      '\s') action+=' ' ;;
      *) valid=0 ;; # Control characters and invalid escapes cannot name a group.
    esac
  done
  return 1
}

# Read metadata from [Desktop Entry] and Exec from that group or a requested [Desktop Action ...] group.
parse_desktop_session_entry() {
  local LC_ALL=C entry="$1" exec_group="${2:-[Desktop Entry]}" group="" line key value
  local exec_seen=0 desktop_seen=0 exec_value="" actions=""
  SESSION_ENTRY_NAME=""
  SESSION_ENTRY_EXEC_LINE=""
  SESSION_ENTRY_EXEC_CMD=""
  SESSION_ENTRY_DESKTOP=""
  SESSION_ENTRY_TRY_EXEC=""
  SESSION_ENTRY_HIDDEN=0
  SESSION_ENTRY_NO_DISPLAY=0
  SESSION_ENTRY_ERROR=""

  if [[ ! -f "$entry" || ! -r "$entry" ]]; then
    SESSION_ENTRY_ERROR="Cannot read session entry: $entry"
    return 1
  fi

  while IFS= read -r line || [[ -n "$line" ]]; do
    line="${line#"${line%%[![:space:]]*}"}"
    line="${line%"${line##*[![:space:]]}"}"
    case "$line" in
      '' | \#*) continue ;;
      \[*\]) group="$line"; continue ;;
    esac
    [[ "$line" == *=* ]] || continue
    key="${line%%=*}"
    key="${key%"${key##*[![:space:]]}"}"
    value="${line#*=}"
    value="${value#"${value%%[![:space:]]*}"}"
    case "$group:$key" in
      '[Desktop Entry]:Name')
        [[ -n "$SESSION_ENTRY_NAME" ]] || SESSION_ENTRY_NAME="$value"
        ;;
      '[Desktop Entry]:Hidden')
        case "$value" in
          true | 1 | True | TRUE) SESSION_ENTRY_HIDDEN=1 ;;
        esac
        ;;
      '[Desktop Entry]:NoDisplay')
        case "$value" in
          true | 1 | True | TRUE) SESSION_ENTRY_NO_DISPLAY=1 ;;
        esac
        ;;
      '[Desktop Entry]:TryExec')
        [[ -n "$SESSION_ENTRY_TRY_EXEC" ]] || SESSION_ENTRY_TRY_EXEC="$value"
        ;;
      '[Desktop Entry]:Actions')
        actions="$value"
        ;;
      "$exec_group:Exec")
        if [[ $exec_seen -eq 1 ]]; then
          [[ -n "$SESSION_ENTRY_ERROR" ]] || SESSION_ENTRY_ERROR="Duplicate Exec in $exec_group: $entry"
        else
          exec_seen=1
          exec_value="$value"
        fi
        ;;
      '[Desktop Entry]:DesktopNames')
        if [[ $desktop_seen -eq 1 || -z "${value%%;*}" ]]; then
          [[ -n "$SESSION_ENTRY_ERROR" ]] || SESSION_ENTRY_ERROR="Invalid DesktopNames in [Desktop Entry]: $entry"
        else
          desktop_seen=1
          # A display manager exports every name, and applications and portals may know only a later one.
          value="${value%;}"
          SESSION_ENTRY_DESKTOP="${value//;/:}"
        fi
        ;;
    esac
  done <"$entry"

  [[ -z "$SESSION_ENTRY_ERROR" ]] || return 1
  if [[ "$exec_group" != '[Desktop Entry]' ]] && ! desktop_action_group_declared "$actions" "$exec_group"; then
    SESSION_ENTRY_ERROR="$exec_group is not declared in [Desktop Entry]: $entry"
    return 1
  fi

  # This deliberately supports only literal words and whole double-quoted words.
  # Never interpret desktop entries as shell code or expand desktop field codes.
  if [[ $exec_seen -eq 0 || "$exec_value" == *%* || "$exec_value" == *\\* ]]; then
    SESSION_ENTRY_ERROR="Missing or unsupported Exec in $exec_group (field codes and backslash escapes are refused): $entry"
    return 1
  fi
  local remaining="$exec_value" word quoted_word='^"([^"]*)"([[:space:]]|$)'
  local exec_args=()
  while :; do
    remaining="${remaining#"${remaining%%[![:space:]]*}"}"
    [[ -n "$remaining" ]] || break
    if [[ "$remaining" == \"* ]]; then
      if [[ ! "$remaining" =~ $quoted_word ]]; then
        SESSION_ENTRY_ERROR="Unsupported quoting in Exec: $entry"
        return 1
      fi
      word="${BASH_REMATCH[1]}"
      remaining="${remaining:${#BASH_REMATCH[0]}}"
    else
      word="${remaining%%[[:space:]]*}"
      remaining="${remaining:${#word}}"
      if [[ "$word" == *\"* || "$word" == *"'"* ]]; then
        SESSION_ENTRY_ERROR="Unsupported quoting in Exec: $entry"
        return 1
      fi
    fi
    exec_args+=("$word")
  done
  if [[ ${#exec_args[@]} -eq 0 || -z "${exec_args[0]}" ]]; then
    SESSION_ENTRY_ERROR="Empty Exec in $exec_group: $entry"
    return 1
  fi
  SESSION_ENTRY_EXEC_CMD="${exec_args[0]}"
  # In the C locale, %q would hide a name like "İş.desktop" from unwrap_uwsm_start_exec behind $'...'.
  LC_ALL=C.UTF-8 printf -v SESSION_ENTRY_EXEC_LINE '%q ' "${exec_args[@]}"
  SESSION_ENTRY_EXEC_LINE="exec ${SESSION_ENTRY_EXEC_LINE% }"
}

# True when command $1 (absolute path under SESSION_ROOT or command name on PATH) is executable.
session_command_exists() {
  local cmd="$1" path
  case "$cmd" in
    /*) path="${SESSION_ROOT:-}$cmd" ;;
    '' | */*) return 1 ;;
    *)
      if ! path="$(PATH="$HOME/.local/bin:$PATH" type -P -- "$cmd")"; then
        # The login check does not know the PATH of the login, only what a package transaction took away.
        [[ -n "${login_check_gone:-}" && "$login_check_gone" != */"$cmd"/* ]]
        return
      fi
      ;;
  esac
  [[ -f "$path" && -x "$path" ]]
}

# True when startx has a server to start: xorg-xinit does not pull xorg-server in, and ~/.xserverrc may start another one.
x_server_exists() {
  session_command_exists X || session_command_exists Xorg || [[ -f "$HOME/.xserverrc" && -r "$HOME/.xserverrc" ]]
}

check_x11_startup_commands() {
  if ! session_command_exists startx; then
    log "Missing command: startx (normally provided by xorg-xinit). Install xorg-xinit and re-run."
    return 1
  fi
  if ! x_server_exists; then
    log "X server not found (normally provided by xorg-server). Install xorg-server and re-run."
    return 1
  fi
}

# Read the literal program in $1 into $2 and leave its arguments in $3 without expanding shell text.
read_session_program() {
  local line="$1"
  local -n program_word="$2" program_args="$3"
  local single_quoted="^'([^']*)'([[:blank:]]|$)" double_quoted='^"([^"$`\\]*)"([[:blank:]]|$)'
  # In an unquoted word, allow backslash escapes (as emitted by printf %q) and ordinary filename characters.
  local shell_syntax=$'\'"$`;&|<>()*?[{}'
  local unquoted="^((\\\\.|[^[:blank:]\\\\${shell_syntax}])+)([[:blank:]]|$)"
  line="${line#"${line%%[![:blank:]]*}"}"
  if [[ "$line" =~ $single_quoted || "$line" =~ $double_quoted ]]; then
    program_word="${BASH_REMATCH[1]}"
  elif [[ "$line" != \#* && "$line" != \~* && "$line" =~ $unquoted ]]; then
    # shellcheck disable=SC2162
    IFS= read program_word <<< "${BASH_REMATCH[1]}"
  else
    return 1
  fi
  # shellcheck disable=SC2034  # A nameref to the caller's argument variable.
  program_args="${line:${#BASH_REMATCH[0]}}"
  [[ -n "$program_word" && "$program_word" != -* && ( "$program_word" == /* || "$program_word" != */* ) ]]
}

# Print the first missing program in a simple exec line. Plasma's helper runs its first argument.
missing_session_program() {
  local cmd args="$1"
  while read_session_program "$args" cmd args; do
    if ! session_command_exists "$cmd"; then
      printf '%s\n' "$cmd"
      return 0
    fi
    [[ "${cmd##*/}" == plasma-dbus-run-session-if-needed ]] || break
  done
  return 1
}

# Lowercase ASCII letters cleanly in pure Bash without external tr dependencies.
lowercase_ascii() {
  local LC_ALL=C
  printf '%s\n' "${1,,}"
}

# Print lightXDM's built-in desktop ids in --help order.
builtin_de_ids() {
  printf '%s\n' "plasma gnome xfce lxqt lxde mate cinnamon budgie i3"
}

# Return 0 when $1 is one of lightXDM's built-in desktop ids.
is_builtin_de_id() {
  case "$1" in
    plasma | gnome | budgie | xfce | lxqt | lxde | mate | cinnamon | i3)
      return 0
      ;;
  esac
  return 1
}

# Return 0 when $1 is a non-empty desktop id made of lowercase letters, digits, _ and -.
# Explicit character list: [a-z] ranges miss "i" under some locales (for example tr_TR).
is_valid_de_id() {
  [[ -n "$1" && "$1" != *[!abcdefghijklmnopqrstuvwxyz0123456789_-]* ]]
}

# Print a matching built-in id. A Wayland entry named gnome.desktop may launch a custom variant.
builtin_session_entry_id() {
  local LC_ALL=C name="${1##*/}"
  [[ "$name" == *.desktop ]] || return 1
  name="${name%.desktop}"
  name="${name,,}"
  # The budgie-desktop package names its entry after itself. An X11 entry of that name is not what --de budgie starts.
  [[ "$2:$name" != wayland:budgie-desktop ]] || name=budgie
  is_builtin_de_id "$name" || return 1
  if [[ "$2:$name" == wayland:gnome ]]; then
    [[ ( "$SESSION_ENTRY_EXEC_LINE" == 'exec gnome-session' || "$SESSION_ENTRY_EXEC_LINE" == 'exec /usr/bin/gnome-session' ) &&
      ( -z "$SESSION_ENTRY_DESKTOP" || "${SESSION_ENTRY_DESKTOP%%:*}" == GNOME ) ]] || return 1
  fi
  printf '%s\n' "$name"
}

# Print the keyring of the custom session that session entry or start file $1 starts, or fail when it is the default.
# Plasma keeps its passwords in KWallet. What the file runs counts, because its name can be anything.
session_file_keyring() {
  LC_ALL=C grep -Eqs '^[^#]*[[:blank:]/=]startplasma-(wayland|x11)([[:blank:]]|$)' -- "$1" && printf 'kwallet\n'
}

# Normalize a .desktop filename into a valid custom session id under LC_ALL=C.
suggest_custom_session_id() {
  local LC_ALL=C stem="${1##*/}"
  stem="$(lowercase_ascii "${stem%.desktop}")"
  while [[ "$stem" == *[!abcdefghijklmnopqrstuvwxyz0123456789_-]* ]]; do
    stem="${stem/[!abcdefghijklmnopqrstuvwxyz0123456789_-]/-}"
  done
  while [[ "$stem" == -* ]]; do
    stem="${stem#-}"
  done
  [[ -n "$stem" ]] || stem="custom"
  if is_builtin_de_id "$stem"; then
    printf '%s-custom\n' "$stem"
  else
    printf '%s\n' "$stem"
  fi
}

# List installed freedesktop X11 and Wayland session entries and their --from-session compatibility.
normalize_dir_path() {
  local path="${1:-}"
  [[ -n "$path" ]] || return 0
  while [[ "$path" == */ && "$path" != "/" ]]; do
    path="${path%/}"
  done
  printf '%s\n' "$path"
}

resolve_user_xdg_data_dir() {
  local xdg_data_dir=""
  if [[ -n "${XDG_DATA_HOME:-}" && "${XDG_DATA_HOME}" == /* ]]; then
    xdg_data_dir="$(normalize_dir_path "$XDG_DATA_HOME")"
  elif [[ -n "${HOME:-}" ]]; then
    xdg_data_dir="$(normalize_dir_path "$HOME")"
    xdg_data_dir="${xdg_data_dir%/}/.local/share"
  fi
  printf '%s\n' "$xdg_data_dir"
}

# Populate _SESSION_SCAN_{TYPES,SCOPES,DIRS} across system and user freedesktop session dirs.
resolve_session_scan_dirs() {
  local session_root
  session_root="$(normalize_dir_path "${SESSION_ROOT:-}")"
  [[ "$session_root" == "/" ]] && session_root=""
  local xsessions_dir wayland_dir xdg_data_dir="" user_xsessions_dir user_wayland_dir
  xsessions_dir="$(normalize_dir_path "${XSESSIONS_DIR:-${session_root}/usr/share/xsessions}")"
  wayland_dir="$(normalize_dir_path "${WAYLAND_SESSIONS_DIR:-${session_root}/usr/share/wayland-sessions}")"
  user_xsessions_dir="$(normalize_dir_path "${USER_XSESSIONS_DIR:-}")"
  user_wayland_dir="$(normalize_dir_path "${USER_WAYLAND_SESSIONS_DIR:-}")"
  if [[ -z "${SESSION_ROOT:-}" && -z "${XSESSIONS_DIR:-}" && -z "${WAYLAND_SESSIONS_DIR:-}" ]]; then
    xdg_data_dir="$(resolve_user_xdg_data_dir)"
    if [[ -n "$xdg_data_dir" ]]; then
      [[ -n "$user_xsessions_dir" ]] || user_xsessions_dir="${xdg_data_dir%/}/xsessions"
      [[ -n "$user_wayland_dir" ]] || user_wayland_dir="${xdg_data_dir%/}/wayland-sessions"
    fi
  fi
  [[ "$user_xsessions_dir" == "$xsessions_dir" ]] && user_xsessions_dir=""
  [[ "$user_wayland_dir" == "$wayland_dir" ]] && user_wayland_dir=""

  _SESSION_XSESSIONS_DIR="$xsessions_dir"
  _SESSION_WAYLAND_DIR="$wayland_dir"
  _SESSION_USER_XSESSIONS_DIR="$user_xsessions_dir"
  _SESSION_USER_WAYLAND_DIR="$user_wayland_dir"
  _SESSION_SCAN_TYPES=()
  _SESSION_SCAN_SCOPES=()
  _SESSION_SCAN_DIRS=()
  if [[ -n "$xsessions_dir" ]]; then
    _SESSION_SCAN_TYPES+=(x11)
    _SESSION_SCAN_SCOPES+=(system)
    _SESSION_SCAN_DIRS+=("$xsessions_dir")
  fi
  if [[ -n "$user_xsessions_dir" ]]; then
    _SESSION_SCAN_TYPES+=(x11)
    _SESSION_SCAN_SCOPES+=(user)
    _SESSION_SCAN_DIRS+=("$user_xsessions_dir")
  fi
  if [[ -n "$wayland_dir" ]]; then
    _SESSION_SCAN_TYPES+=(wayland)
    _SESSION_SCAN_SCOPES+=(system)
    _SESSION_SCAN_DIRS+=("$wayland_dir")
  fi
  if [[ -n "$user_wayland_dir" ]]; then
    _SESSION_SCAN_TYPES+=(wayland)
    _SESSION_SCAN_SCOPES+=(user)
    _SESSION_SCAN_DIRS+=("$user_wayland_dir")
  fi
}

# Resolve a --install-session/--from-session argument ($1, option name in $2, prefer Wayland in $3) into RESOLVED_SESSION_ENTRY.
# A bare session name (no slash, with or without .desktop) is searched in the resolve_session_scan_dirs
# directories in their order; the first match per session type wins, and a name found as both an X11
# and a Wayland session is refused unless $3 requests Wayland. Arguments with a slash, and a slash-less *.desktop file that exists
# in the current directory, stay literal paths as before; such a file is refused when a session of that name is installed too.
resolve_session_name_arg() {
  local arg="$1" option="${2:-session}" prefer_wayland="${3:-0}" stem idx dir candidate first_x11="" first_wayland="" searched="" in_cwd=0
  local matches=()
  RESOLVED_SESSION_ENTRY="$arg"
  [[ "$arg" == */* ]] && return 0
  if [[ "$arg" == *.desktop && ( -e "$arg" || -L "$arg" ) ]]; then
    in_cwd=1
  fi
  stem="${arg%.desktop}"
  if [[ -z "$stem" || "$stem" == . || "$stem" == .. ]]; then
    log "Invalid session name for $option: $arg"
    return 1
  fi

  local _SESSION_XSESSIONS_DIR="" _SESSION_WAYLAND_DIR="" _SESSION_USER_XSESSIONS_DIR="" _SESSION_USER_WAYLAND_DIR=""
  local _SESSION_SCAN_TYPES=() _SESSION_SCAN_SCOPES=() _SESSION_SCAN_DIRS=()
  resolve_session_scan_dirs
  for ((idx = 0; idx < ${#_SESSION_SCAN_DIRS[@]}; idx++)); do
    dir="${_SESSION_SCAN_DIRS[$idx]}"
    searched+="${searched:+, }$dir"
    candidate="${dir%/}/$stem.desktop"
    [[ -e "$candidate" || -L "$candidate" ]] || continue
    matches+=("$candidate")
    if [[ "${_SESSION_SCAN_TYPES[$idx]}" == wayland ]]; then
      [[ -n "$first_wayland" ]] || first_wayland="$candidate"
    else
      [[ -n "$first_x11" ]] || first_x11="$candidate"
    fi
  done

  if [[ $in_cwd -eq 1 ]]; then
    [[ ${#matches[@]} -gt 0 ]] || return 0
    for candidate in "${matches[@]}"; do
      [[ ! . -ef "${candidate%/*}" ]] || return 0
    done
    # Every account can put a file into a directory such as /tmp, and the entry's Exec becomes the login session.
    # That includes a link to the installed entry: it can change before the entry is read again after the sudo prompt.
    log "$arg for $option is a file in the current directory and also an installed session; pass one of these paths instead:"
    for candidate in "./$arg" "${matches[@]}"; do
      log "  $candidate"
    done
    return 1
  fi

  if [[ -n "$first_x11" && -n "$first_wayland" ]]; then
    if [[ "$prefer_wayland" -eq 1 ]]; then
      RESOLVED_SESSION_ENTRY="$first_wayland"
      return 0
    fi
    log "Session name $arg for $option matches both an X11 and a Wayland session; pass one of these paths instead:"
    for candidate in "${matches[@]}"; do
      log "  $candidate"
    done
    return 1
  fi
  if [[ -z "$first_x11" && -z "$first_wayland" ]]; then
    log "No session entry named $stem.desktop for $option; searched: ${searched:-(no session directories)}. Pass a .desktop path, or run --list-sessions."
    return 1
  fi
  # shellcheck disable=SC2034  # read by install_main in install.sh
  RESOLVED_SESSION_ENTRY="${first_x11:-$first_wayland}"
}

# Unwrap "uwsm start [opts] [--] <target>" from an Exec command line ($1, without leading "exec ").
# Returns 1 when $1 is not a "uwsm start ..." invocation (or uwsm or a variable picks the target); otherwise returns 0 and populates
# _UWSM_WRAPPED_{ENTRY,TRY_EXEC,CMD,EXEC_LINE,MISSING_CMD,MISSING_REASON}.
unwrap_uwsm_start_exec() {
  local exec_str="$1"
  _UWSM_WRAPPED_ENTRY=""
  _UWSM_WRAPPED_TRY_EXEC=""
  _UWSM_WRAPPED_CMD=""
  _UWSM_WRAPPED_EXEC_LINE=""
  _UWSM_WRAPPED_MISSING_CMD=""
  _UWSM_WRAPPED_MISSING_REASON=""

  local tokens=()
  # shellcheck disable=SC2162
  read -a tokens <<< "$exec_str"
  [[ ${#tokens[@]} -ge 2 ]] || return 1
  [[ "${tokens[0]}" == "uwsm" || "${tokens[0]}" == */uwsm ]] || return 1
  [[ "${tokens[1]}" == "start" ]] || return 1

  # read -a ignores quotes, so a hand-edited -N "My Session" or --name="My Session" splits in two: rejoin a
  # word that holds a quote once, as its first character or right after the first = of a --long= word, with
  # the first later token that holds that quote, ends with it and holds no other copy.
  # shortcut: the rejoin uses single spaces, so runs of blanks inside quotes collapse; only a quoted target
  # path holding such a run would be checked wrong, so parse quotes fully if one turns up.
  local q_idx=2 q_end q_word q_val q_char q_tokens=("${tokens[@]:0:2}")
  while [[ $q_idx -lt ${#tokens[@]} ]]; do
    q_word="${tokens[$q_idx]}"
    q_val="$q_word"
    [[ "$q_word" == --*=* ]] && q_val="${q_word#*=}"
    q_char="${q_val:0:1}"
    if [[ ( "$q_char" == \" || "$q_char" == \' ) && "${q_word%"$q_val"}${q_val:1}" != *"$q_char"* ]]; then
      for ((q_end = q_idx + 1; q_end < ${#tokens[@]}; q_end++)); do
        [[ "${tokens[$q_end]}" == *"$q_char"* ]] || continue
        if [[ "${tokens[$q_end]}" == *"$q_char" && "${tokens[$q_end]%"$q_char"}" != *"$q_char"* ]]; then
          q_word="${tokens[*]:q_idx:q_end-q_idx+1}"
          q_idx=$q_end
        fi
        break
      done
    fi
    q_tokens+=("$q_word")
    q_idx=$((q_idx + 1))
  done
  tokens=("${q_tokens[@]}")

  local idx=2 tok="" target=""
  while [[ $idx -lt ${#tokens[@]} ]]; do
    tok="${tokens[$idx]}"
    if [[ "$tok" == "--" ]]; then
      idx=$((idx + 1))
      if [[ $idx -lt ${#tokens[@]} ]]; then
        target="${tokens[$idx]}"
      fi
      break
    elif [[ "$tok" == -* ]]; then
      # Options with a value, also after a cluster of flags (-eD Name); in -DName the value is attached.
      if [[ "$tok" == -*([aetTFon])[DNCUgG] || "$tok" == --@(desktop|desktop-names|name|comment|generic-name) ]] &&
        [[ $((idx + 1)) -lt ${#tokens[@]} && "${tokens[$((idx + 1))]}" != "--" ]]; then
        idx=$((idx + 1))
      fi
      idx=$((idx + 1))
    else
      target="$tok"
      break
    fi
  done
  if [[ -z "$target" ]]; then
    _UWSM_WRAPPED_MISSING_CMD="uwsm"
    _UWSM_WRAPPED_MISSING_REASON="uwsm start has no target"
    return 0
  fi
  # A quoted target in a hand-edited template is the same word to the shell that runs it.
  if [[ ${#target} -ge 2 && ( ( "$target" == \"*\" ) || ( "$target" == \'*\' ) ) ]]; then
    target="${target:1:${#target}-2}"
  fi
  # "uwsm start default" and "uwsm start select" let uwsm pick the session (uwsm select), and only the shell that runs the
  # script knows what a variable in it stands for; only uwsm itself is checked.
  [[ "$target" != default && "$target" != select && "$target" != *[\$\`]* ]] || return 1

  if [[ "$target" == *.desktop || "$target" == *.desktop:* ]]; then
    local desktop_id="$target" resolved="" exec_group='[Desktop Entry]'
    if [[ "$target" == *.desktop:* ]]; then
      local action_id="${target##*.desktop:}"
      desktop_id="${target%:"$action_id"}"
      exec_group="[Desktop Action $action_id]"
    fi
    if [[ "$desktop_id" == /* ]]; then
      local abs_cand="${SESSION_ROOT:-}$desktop_id"
      [[ -f "$abs_cand" ]] && resolved="$abs_cand"
    elif [[ "$desktop_id" != */* && "$desktop_id" != ".desktop" ]]; then
      local _SESSION_XSESSIONS_DIR="" _SESSION_WAYLAND_DIR="" _SESSION_USER_XSESSIONS_DIR="" _SESSION_USER_WAYLAND_DIR=""
      local _SESSION_SCAN_TYPES=() _SESSION_SCAN_SCOPES=() _SESSION_SCAN_DIRS=()
      resolve_session_scan_dirs
      local s_idx s_dir s_cand wl_user="" wl_sys="" x11_user="" x11_sys=""
      for ((s_idx = 0; s_idx < ${#_SESSION_SCAN_DIRS[@]}; s_idx++)); do
        s_dir="${_SESSION_SCAN_DIRS[$s_idx]}"
        s_cand="${s_dir%/}/$desktop_id"
        [[ -f "$s_cand" ]] || continue
        if [[ "${_SESSION_SCAN_TYPES[$s_idx]}" == wayland ]]; then
          if [[ "${_SESSION_SCAN_SCOPES[$s_idx]}" == user ]]; then
            [[ -n "$wl_user" ]] || wl_user="$s_cand"
          else
            [[ -n "$wl_sys" ]] || wl_sys="$s_cand"
          fi
        else
          if [[ "${_SESSION_SCAN_SCOPES[$s_idx]}" == user ]]; then
            [[ -n "$x11_user" ]] || x11_user="$s_cand"
          else
            [[ -n "$x11_sys" ]] || x11_sys="$s_cand"
          fi
        fi
      done
      resolved="${wl_user:-${wl_sys:-${x11_user:-$x11_sys}}}"
    fi
    if [[ -z "$resolved" ]]; then
      _UWSM_WRAPPED_MISSING_CMD="$desktop_id"
      _UWSM_WRAPPED_MISSING_REASON="missing session entry: $desktop_id"
      return 0
    fi
    _UWSM_WRAPPED_ENTRY="$resolved"
    local SESSION_ENTRY_NAME="" SESSION_ENTRY_EXEC_LINE="" SESSION_ENTRY_EXEC_CMD=""
    local SESSION_ENTRY_DESKTOP="" SESSION_ENTRY_TRY_EXEC=""
    local SESSION_ENTRY_HIDDEN=0 SESSION_ENTRY_NO_DISPLAY=0 SESSION_ENTRY_ERROR=""
    if ! parse_desktop_session_entry "$resolved" "$exec_group"; then
      _UWSM_WRAPPED_MISSING_CMD="$target"
      _UWSM_WRAPPED_MISSING_REASON="invalid session entry: $desktop_id"
      [[ "$target" == "$desktop_id" ]] || _UWSM_WRAPPED_MISSING_REASON="$SESSION_ENTRY_ERROR"
      return 0
    fi
    _UWSM_WRAPPED_TRY_EXEC="$SESSION_ENTRY_TRY_EXEC"
    _UWSM_WRAPPED_CMD="$SESSION_ENTRY_EXEC_CMD"
    _UWSM_WRAPPED_EXEC_LINE="${SESSION_ENTRY_EXEC_LINE#exec }"
    # A target that starts uwsm again (itself, or a user entry shadowing the system one) never reaches a compositor.
    if [[ "$_UWSM_WRAPPED_CMD" == uwsm || "$_UWSM_WRAPPED_CMD" == */uwsm ]]; then
      _UWSM_WRAPPED_MISSING_CMD="$target"
      _UWSM_WRAPPED_MISSING_REASON="uwsm start target $target starts uwsm again: $resolved"
    elif [[ "$target" != "$desktop_id" ]]; then
      # shellcheck disable=SC2034  # read_session_program fills it by name; only the program is needed.
      local action_args
      if ! read_session_program "$_UWSM_WRAPPED_EXEC_LINE" _UWSM_WRAPPED_CMD action_args; then
        _UWSM_WRAPPED_MISSING_CMD="$SESSION_ENTRY_EXEC_CMD"
        _UWSM_WRAPPED_MISSING_REASON="invalid command in $exec_group: $SESSION_ENTRY_EXEC_CMD"
      elif _UWSM_WRAPPED_MISSING_CMD="$(missing_session_program "$_UWSM_WRAPPED_EXEC_LINE")"; then
        _UWSM_WRAPPED_MISSING_REASON="missing command: $_UWSM_WRAPPED_MISSING_CMD"
      fi
    fi
    return 0
  fi

  _UWSM_WRAPPED_CMD="$target"
  LC_ALL=C.UTF-8 printf -v _UWSM_WRAPPED_EXEC_LINE '%q ' "$target" "${tokens[@]:idx+1}"
  _UWSM_WRAPPED_EXEC_LINE="${_UWSM_WRAPPED_EXEC_LINE% }"
  return 0
}

# Check TryExec and Exec readiness for a parsed SESSION_ENTRY_* entry into _SESSION_MISSING_{CMD,REASON};
# an unsafe $HOME (check_home_dir_safe) also returns 1.
# X11 entries ($1) also need startx and an X server. Check the program a new template would launch or, when template $2
# already exists, the template that --install-session reuses for entry $3. Keep any legacy reuse warning
# in _SESSION_REUSE_WARNING. Return 2 when only the directory or template fails.
desktop_session_missing_reason() {
  local session_type="${1:-}" template="${2:-}" entry="${3:-}"
  _SESSION_MISSING_CMD=""
  _SESSION_MISSING_REASON=""
  _SESSION_REUSE_WARNING=""
  if [[ -n "$SESSION_ENTRY_TRY_EXEC" ]] && ! session_command_exists "$SESSION_ENTRY_TRY_EXEC"; then
    _SESSION_MISSING_CMD="$SESSION_ENTRY_TRY_EXEC"
    _SESSION_MISSING_REASON="missing TryExec: $SESSION_ENTRY_TRY_EXEC"
    return 1
  fi
  if ! session_command_exists "$SESSION_ENTRY_EXEC_CMD"; then
    _SESSION_MISSING_CMD="$SESSION_ENTRY_EXEC_CMD"
    _SESSION_MISSING_REASON="missing command: $SESSION_ENTRY_EXEC_CMD"
    return 1
  fi
  local _UWSM_WRAPPED_ENTRY="" _UWSM_WRAPPED_TRY_EXEC="" _UWSM_WRAPPED_CMD=""
  local _UWSM_WRAPPED_EXEC_LINE="" _UWSM_WRAPPED_MISSING_CMD="" _UWSM_WRAPPED_MISSING_REASON=""
  if unwrap_uwsm_start_exec "${SESSION_ENTRY_EXEC_LINE#exec }"; then
    if [[ -n "$_UWSM_WRAPPED_MISSING_REASON" ]]; then
      _SESSION_MISSING_CMD="$_UWSM_WRAPPED_MISSING_CMD"
      _SESSION_MISSING_REASON="$_UWSM_WRAPPED_MISSING_REASON"
      return 1
    fi
    if [[ -n "$_UWSM_WRAPPED_TRY_EXEC" ]] && ! session_command_exists "$_UWSM_WRAPPED_TRY_EXEC"; then
      _SESSION_MISSING_CMD="$_UWSM_WRAPPED_TRY_EXEC"
      _SESSION_MISSING_REASON="missing TryExec: $_UWSM_WRAPPED_TRY_EXEC"
      return 1
    fi
    if ! session_command_exists "$_UWSM_WRAPPED_CMD"; then
      _SESSION_MISSING_CMD="$_UWSM_WRAPPED_CMD"
      _SESSION_MISSING_REASON="missing command: $_UWSM_WRAPPED_CMD"
      return 1
    fi
  fi
  # Every install path refuses an unsafe $HOME, the built-in --de install included (1); before startx, whose
  # miss alone keeps a built-in entry's --de hint.
  local dirs_reason
  if ! dirs_reason="$(check_home_dir_safe 2>&1)"; then
    _SESSION_MISSING_REASON="${dirs_reason#=> }"
    return 1
  fi
  if [[ "$session_type" == x11 ]] && ! session_command_exists startx; then
    _SESSION_MISSING_CMD="startx"
    _SESSION_MISSING_REASON="missing command: startx (xorg-xinit)"
    return 1
  fi
  if [[ "$session_type" == x11 ]] && ! x_server_exists; then
    _SESSION_MISSING_CMD="X"
    _SESSION_MISSING_REASON="missing command: X (xorg-server)"
    return 1
  fi
  if [[ ! -e "$template" && ! -L "$template" ]] &&
    _SESSION_MISSING_CMD="$(missing_session_program "${_UWSM_WRAPPED_EXEC_LINE:-${SESSION_ENTRY_EXEC_LINE#exec }}")"; then
    _SESSION_MISSING_REASON="missing command: $_SESSION_MISSING_CMD"
    return 1
  fi
  # After the checks above, so an unsafe directory never makes an unavailable built-in entry ready (2);
  # before the template checks, as the gate refuses the directory first.
  if ! dirs_reason="$(check_user_template_dirs 2>&1)"; then
    _SESSION_MISSING_REASON="${dirs_reason#=> }"
    return 2
  fi
  if [[ -L "$template" ]] || [[ -e "$template" && ! -f "$template" ]]; then
    _SESSION_MISSING_REASON="non-regular or symlinked session template: $template"
    return 2
  elif [[ -f "$template" ]]; then
    local template_reason template_rc=0
    template_reason="$(check_reused_session_template "$template" "$entry" 2>&1)" || template_rc=$?
    if [[ $template_rc -ne 0 ]]; then
      _SESSION_MISSING_REASON="session template fails the --install-session checks: $template"
      [[ $template_rc -ne 2 ]] || _SESSION_MISSING_REASON="${template_reason#=> }"
      return 2
    fi
    _SESSION_REUSE_WARNING="${template_reason#=> }"
  fi
  return 0
}

list_desktop_sessions() {
  local LC_ALL=C json_mode=0 install_cmd=""
  [[ "${1:-}" == "--json" ]] && json_mode=1
  install_cmd="$(script_cmd install.sh)"

  local _SESSION_XSESSIONS_DIR="" _SESSION_WAYLAND_DIR="" _SESSION_USER_XSESSIONS_DIR="" _SESSION_USER_WAYLAND_DIR=""
  local _SESSION_SCAN_TYPES=() _SESSION_SCAN_SCOPES=() _SESSION_SCAN_DIRS=()
  local _SESSION_MISSING_CMD="" _SESSION_MISSING_REASON="" _SESSION_REUSE_WARNING=""
  resolve_session_scan_dirs
  local xsessions_dir="$_SESSION_XSESSIONS_DIR" wayland_dir="$_SESSION_WAYLAND_DIR"
  local user_xsessions_dir="$_SESSION_USER_XSESSIONS_DIR" user_wayland_dir="$_SESSION_USER_WAYLAND_DIR"
  local scan_types=() scan_scopes=() scan_dirs=() checked_dirs=()
  if [[ ${#_SESSION_SCAN_DIRS[@]} -gt 0 ]]; then
    scan_types=("${_SESSION_SCAN_TYPES[@]}")
    scan_scopes=("${_SESSION_SCAN_SCOPES[@]}")
    scan_dirs=("${_SESSION_SCAN_DIRS[@]}")
    checked_dirs=("${_SESSION_SCAN_DIRS[@]}")
  fi

  local idx session_type scope dir entry label raw_stem suggested_id status_note init_cmd install_session_cmd recommended_cmd existing_tmpl other_tmpl
  local found=0 ready_count=0 miss_rc
  local dir_exists_json dir_readable_json dir_json entry_json
  local entry_valid entry_ready entry_status entry_error exec_value missing_cmd builtin_id tmpl_exists_json
  local dir_entries_json=() session_entries_json=() warnings_list=()
  local SESSION_ENTRY_NAME="" SESSION_ENTRY_EXEC_LINE="" SESSION_ENTRY_EXEC_CMD=""
  local SESSION_ENTRY_DESKTOP="" SESSION_ENTRY_TRY_EXEC=""
  local SESSION_ENTRY_HIDDEN=0 SESSION_ENTRY_NO_DISPLAY=0 SESSION_ENTRY_ERROR=""

  for ((idx = 0; idx < ${#scan_dirs[@]}; idx++)); do
    session_type="${scan_types[$idx]}"
    scope="${scan_scopes[$idx]}"
    dir="${scan_dirs[$idx]}"
    dir_exists_json="false"
    dir_readable_json="false"
    if [[ -d "$dir" ]]; then
      dir_exists_json="true"
      if [[ -r "$dir" && -x "$dir" ]]; then
        dir_readable_json="true"
      else
        if [[ $json_mode -eq 1 ]]; then
          warnings_list+=("cannot read session directory $dir.")
        else
          log "Note: cannot read session directory $dir."
        fi
      fi
    fi
    if [[ $json_mode -eq 1 ]]; then
      printf -v dir_json '{"session_type": %s, "scope": %s, "path": %s, "exists": %s, "readable": %s}' \
        "$(json_str "$session_type")" "$(json_str "$scope")" "$(json_str "$dir")" \
        "$dir_exists_json" "$dir_readable_json"
      dir_entries_json+=("$dir_json")
    fi
    [[ "$dir_readable_json" == true ]] || continue

    for entry in "${dir%/}"/*.desktop; do
      [[ -e "$entry" || -L "$entry" ]] || continue
      SESSION_ENTRY_NAME=""
      SESSION_ENTRY_EXEC_LINE=""
      SESSION_ENTRY_EXEC_CMD=""
      SESSION_ENTRY_DESKTOP=""
      SESSION_ENTRY_TRY_EXEC=""
      SESSION_ENTRY_HIDDEN=0
      SESSION_ENTRY_NO_DISPLAY=0
      SESSION_ENTRY_ERROR=""

      raw_stem="${entry##*/}"
      raw_stem="${raw_stem%.desktop}"
      raw_stem="${raw_stem,,}"
      builtin_id=""
      exec_value=""
      missing_cmd=""
      entry_error=""
      init_cmd=""
      install_session_cmd=""
      recommended_cmd=""
      existing_tmpl=""
      other_tmpl=""
      tmpl_exists_json="false"

      if parse_desktop_session_entry "$entry"; then
        [[ $SESSION_ENTRY_HIDDEN -eq 0 && $SESSION_ENTRY_NO_DISPLAY -eq 0 ]] || continue
        found=$((found + 1))
        entry_valid="true"
        exec_value="${SESSION_ENTRY_EXEC_LINE#exec }"
        label="${SESSION_ENTRY_NAME:-${entry##*/}}"
        builtin_id="$(builtin_session_entry_id "$entry" "$session_type")" || builtin_id=""
        if [[ "$session_type:$builtin_id" == wayland:gnome ]]; then
          suggested_id=gnome
        else
          suggested_id="$(suggest_custom_session_id "$entry")"
        fi
        if [[ "$session_type" == wayland ]]; then
          existing_tmpl="$HOME/.config/lightxdm/.wayland-session-$suggested_id"
          other_tmpl="$HOME/.config/lightxdm/.xinitrc-$suggested_id"
        else
          existing_tmpl="$HOME/.config/lightxdm/.xinitrc-$suggested_id"
          other_tmpl="$HOME/.config/lightxdm/.wayland-session-$suggested_id"
        fi
        miss_rc=0
        desktop_session_missing_reason "$session_type" "$existing_tmpl" "$entry" || miss_rc=$?
        local conflict_reason=""
        if [[ "$suggested_id" != gnome && ( -e "$other_tmpl" || -L "$other_tmpl" ) ]]; then
          conflict_reason="other template exists: $other_tmpl"
          [[ $miss_rc -ne 0 ]] || miss_rc=2
        else
          other_tmpl=""
        fi
        # A template conflict or a failing custom template or directory (2) still permits an independent --de install.
        if [[ $miss_rc -eq 0 || ( $miss_rc -eq 2 && -n "$builtin_id" && "$builtin_id" != "$suggested_id" ) ]]; then
          entry_ready="true"
          entry_status="ready"
          ready_count=$((ready_count + 1))
          status_note="ready"
        else
          entry_ready="false"
          entry_status="unavailable"
          missing_cmd="$_SESSION_MISSING_CMD"
          entry_error="${_SESSION_MISSING_REASON:-$conflict_reason}"
          status_note="unavailable ($entry_error)"
        fi
        if [[ -n "$builtin_id" ]]; then
          status_note+="; built-in: --de $builtin_id"
        fi
        if [[ -n "$SESSION_ENTRY_DESKTOP" ]]; then
          status_note+="; desktop: $SESSION_ENTRY_DESKTOP"
        fi
        if [[ "$scope" == user ]]; then
          status_note+="; scope: user"
        fi
        if [[ -e "$existing_tmpl" || -L "$existing_tmpl" ]]; then
          tmpl_exists_json="true"
          status_note+="; template exists: $existing_tmpl"
        fi
        if [[ -n "$conflict_reason" && "$conflict_reason" != "$entry_error" ]]; then
          status_note+="; $conflict_reason"
        fi
        if [[ "$suggested_id" == gnome ]]; then
          [[ "$entry_ready" != true ]] || install_session_cmd="$install_cmd --de gnome"
        elif [[ $miss_rc -eq 0 ]]; then
          local wayland_flag=""
          [[ "$session_type" != wayland ]] || wayland_flag=" --wayland"
          LC_ALL=C.UTF-8 printf -v install_session_cmd '%s --install-session %q%s' "$install_cmd" "$entry" "$wayland_flag"
          if [[ "$tmpl_exists_json" == false ]]; then
            LC_ALL=C.UTF-8 printf -v init_cmd '%s --init-template%s --de %q --from-session %q' \
              "$install_cmd" "$wayland_flag" "$suggested_id" "$entry"
          fi
        fi
        # The built-in install adds xorg-xinit and xorg-server before it checks startx and X.
        recommended_cmd="$install_session_cmd"
        if [[ -n "$builtin_id" && ( "$entry_ready" == true || "$missing_cmd" == @(startx|X) ) ]]; then
          recommended_cmd="$install_cmd --de $builtin_id"
        fi
        if [[ $json_mode -eq 0 ]]; then
          printf '[%s] %s (%s) — %s\n' "$session_type" "$label" "$entry" "$status_note"
          if [[ "$entry_ready" == true && -n "$init_cmd" ]]; then
            printf '  init: %s\n' "$init_cmd"
          fi
          if [[ -n "$builtin_id" && "$builtin_id" != "$suggested_id" && -n "$install_session_cmd" ]]; then
            printf '  install: %s   (or custom: %s --de %s)\n' "$recommended_cmd" "$install_session_cmd" "$suggested_id"
          elif [[ -n "$recommended_cmd" ]]; then
            printf '  install: %s\n' "$recommended_cmd"
          fi
        fi
        if [[ -n "$install_session_cmd" && -n "$_SESSION_REUSE_WARNING" ]]; then
          if [[ $json_mode -eq 1 ]]; then
            warnings_list+=("$_SESSION_REUSE_WARNING")
          else
            printf '  %s\n' "$_SESSION_REUSE_WARNING"
          fi
        fi
      else
        [[ $SESSION_ENTRY_HIDDEN -eq 0 && $SESSION_ENTRY_NO_DISPLAY -eq 0 ]] || continue
        found=$((found + 1))
        entry_valid="false"
        entry_ready="false"
        entry_status="unsupported"
        label="${SESSION_ENTRY_NAME:-${entry##*/}}"
        suggested_id=""
        status_note="${SESSION_ENTRY_ERROR%: "$entry"}"
        entry_error="$status_note"
        if [[ $json_mode -eq 0 ]]; then
          if [[ "$scope" == user ]]; then
            printf '[%s] %s (%s) — unsupported (%s; scope: user)\n' "$session_type" "$label" "$entry" "$status_note"
          else
            printf '[%s] %s (%s) — unsupported (%s)\n' "$session_type" "$label" "$entry" "$status_note"
          fi
        fi
      fi

      if [[ $json_mode -eq 1 ]]; then
        printf -v entry_json '{"session_type": %s, "scope": %s, "file": %s, "name": %s, "stem": %s, "valid": %s, "ready": %s, "status": %s, "error": %s, "exec": %s, "try_exec": %s, "desktop_names": %s, "missing_command": %s, "builtin_id": %s, "suggested_id": %s, "template_path": %s, "template_exists": %s, "other_template_path": %s, "suggested_init_command": %s, "suggested_install_command": %s}' \
          "$(json_str "$session_type")" \
          "$(json_str "$scope")" \
          "$(json_str "$entry")" \
          "$(json_str "$label")" \
          "$(json_str "$raw_stem")" \
          "$entry_valid" \
          "$entry_ready" \
          "$(json_str "$entry_status")" \
          "$(json_str_or_null "$entry_error")" \
          "$(json_str_or_null "$exec_value")" \
          "$(json_str_or_null "$SESSION_ENTRY_TRY_EXEC")" \
          "$(json_str_or_null "$SESSION_ENTRY_DESKTOP")" \
          "$(json_str_or_null "$missing_cmd")" \
          "$(json_str_or_null "$builtin_id")" \
          "$(json_str_or_null "$suggested_id")" \
          "$(json_str_or_null "$existing_tmpl")" \
          "$tmpl_exists_json" \
          "$(json_str_or_null "$other_tmpl")" \
          "$(json_str_or_null "$init_cmd")" \
          "$(json_str_or_null "$recommended_cmd")"
        session_entries_json+=("$entry_json")
      fi
    done
  done

  if [[ $json_mode -eq 1 ]]; then
    printf '{\n'
    printf '  "mode": "list-sessions",\n'
    printf '  "count": %d,\n' "$found"
    printf '  "ready_count": %d,\n' "$ready_count"
    printf '  "directories": [\n'
    for ((idx = 0; idx < ${#dir_entries_json[@]}; idx++)); do
      if [[ $idx -gt 0 ]]; then
        printf ',\n'
      fi
      printf '    %s' "${dir_entries_json[$idx]}"
    done
    if [[ ${#dir_entries_json[@]} -gt 0 ]]; then
      printf '\n'
    fi
    printf '  ],\n'
    printf '  "sessions": [\n'
    for ((idx = 0; idx < ${#session_entries_json[@]}; idx++)); do
      if [[ $idx -gt 0 ]]; then
        printf ',\n'
      fi
      printf '    %s' "${session_entries_json[$idx]}"
    done
    if [[ ${#session_entries_json[@]} -gt 0 ]]; then
      printf '\n'
    fi
    printf '  ],\n'
    if [[ ${#warnings_list[@]} -gt 0 ]]; then
      print_json_string_array "warnings" "${warnings_list[@]}"
    else
      print_json_string_array "warnings"
    fi
    printf '\n}\n'
    return 0
  fi

  if [[ $found -eq 0 ]]; then
    if [[ ${#checked_dirs[@]} -eq 2 && -z "$user_xsessions_dir" && -z "$user_wayland_dir" ]]; then
      printf 'No session entries found in %s or %s.\n' "$xsessions_dir" "$wayland_dir"
    else
      local dir_summary=""
      for ((idx = 0; idx < ${#checked_dirs[@]}; idx++)); do
        if [[ $idx -gt 0 ]]; then
          if [[ $idx -eq $((${#checked_dirs[@]} - 1)) ]]; then
            dir_summary+=" or "
          else
            dir_summary+=", "
          fi
        fi
        dir_summary+="${checked_dirs[$idx]}"
      done
      printf 'No session entries found in %s.\n' "$dir_summary"
    fi
  fi
}

# Quote the resolved path in a fixed locale so any filename fits on one comment line.
session_entry_source() {
  local LC_ALL=C path
  if ! IFS= read -r -d '' path < <(readlink -ez -- "$1"); then
    log "Cannot resolve session entry: $1"
    return 1
  fi
  printf '%q\n' "$path"
}

# Write the output of "${@:2}" to a temp file beside $1, make it 0755 and publish it without replacing an existing $1, so a failed or interrupted write never leaves a partial template at $1.
write_user_template() (
  local dest="$1" staged
  shift
  staged="$(mktemp -- "${dest%/*}/.lightxdm-template.XXXXXX")" || return 1
  trap 'rm -f -- "$staged"' EXIT
  "$@" >"$staged" && chmod 755 -- "$staged" && mv -Tn -- "$staged" "$dest" || return 1
  # mv -n can report success when another writer has already claimed the name.
  [[ ! -e "$staged" ]] || { log "$dest already exists; edit it, or remove it to start over."; return 1; }
  trap - EXIT
)

# Copy a built-in template or generate a custom X11 or Wayland launcher to edit.
init_xinitrc_template() {
  local id="$1" wayland="${2:-0}" dest
  local from_session="${3:-}" dest_override="${4:-}" quiet="${5:-0}" uwsm="${6:-0}"
  local SESSION_ENTRY_NAME="" SESSION_ENTRY_EXEC_LINE="" SESSION_ENTRY_EXEC_CMD=""
  local SESSION_ENTRY_DESKTOP="" SESSION_ENTRY_TRY_EXEC=""
  local SESSION_ENTRY_HIDDEN=0 SESSION_ENTRY_NO_DISPLAY=0 SESSION_ENTRY_ERROR=""
  if [[ -n "$from_session" ]]; then
    if is_builtin_de_id "$id"; then
      log "--from-session is only for custom ids; $id has a built-in template."
      return 1
    fi
    if [[ $wayland -eq 0 ]] && session_entry_is_wayland "$from_session"; then
      wayland=1
    fi
    if ! parse_desktop_session_entry "$from_session"; then
      log "$SESSION_ENTRY_ERROR"
      return 1
    fi
    if [[ -z "$id" ]]; then
      if [[ $wayland -eq 1 && $uwsm -eq 0 && "$(builtin_session_entry_id "$from_session" wayland)" == gnome ]]; then
        id=gnome
        # The built-in id selects its own Wayland template.
        wayland=0
      else
        id="$(suggest_custom_session_id "$from_session")"
      fi
    fi
  fi
  if ! is_valid_de_id "$id"; then
    log "Invalid desktop id: $id (use lowercase letters, digits, _ and -)"
    return 1
  fi
  local exec_line="${SESSION_ENTRY_EXEC_LINE:-exec $id}" current_desktop="${SESSION_ENTRY_DESKTOP:-$id}"
  dest="$HOME/.config/lightxdm/.xinitrc-$id"
  case "$id" in
    plasma | gnome | budgie) dest="$HOME/.config/lightxdm/.wayland-session-$id" ;;
  esac
  if [[ $wayland -eq 1 ]]; then
    case "$id" in
      plasma | gnome | budgie)
        log "--wayland is only for custom ids; $id already has a Wayland template. Use --init-template --de $id."
        return 1
        ;;
      xfce | lxqt | lxde | mate | cinnamon | i3)
        log "--wayland is only for custom ids; $id uses an X11 template."
        return 1
        ;;
    esac
    dest="$HOME/.config/lightxdm/.wayland-session-$id"
  elif [[ $uwsm -eq 1 ]]; then
    log "--uwsm is only for custom Wayland sessions; add --wayland or use a wayland-sessions entry."
    return 1
  fi
  if [[ -n "$dest_override" ]]; then
    dest="$dest_override"
  else
    check_user_template_dirs || return 1
    if [[ -e "$dest" || -L "$dest" ]]; then
      log "$dest already exists; edit it, or remove it to start over."
      return 1
    fi
    if ! is_builtin_de_id "$id"; then
      # install.sh refuses a custom id with both templates, so never create the second one.
      local sibling="$HOME/.config/lightxdm/.wayland-session-$id"
      [[ $wayland -eq 1 ]] && sibling="$HOME/.config/lightxdm/.xinitrc-$id"
      if [[ -e "$sibling" || -L "$sibling" ]]; then
        log "$sibling already exists for $id; a custom id uses one session template: edit it, or remove it to switch."
        return 1
      fi
    fi
  fi
  if [[ $uwsm -eq 1 && ( "$SESSION_ENTRY_EXEC_CMD" == "uwsm" || "$SESSION_ENTRY_EXEC_CMD" == */uwsm ) ]]; then
    log "Session entry already starts uwsm: $from_session (rerun with --wayland instead of --uwsm)."
    return 1
  fi
  if [[ -n "$dest_override" ]]; then
    mkdir -p -- "${dest%/*}" || return 1
  else
    mkdir -p -- "$HOME/.config/lightxdm" || return 1
    # With the new template there, the next install or update takes the installed script for an older version of it.
    local start="$HOME/${dest##*/}"
    start="${start%"-$id"}"
    if [[ "$(saved_install_de 2>/dev/null)" == "$id" ]] && is_last_start_script "$start" && ! save_edited_dotfile_copy "$start"; then
      log "Could not save a copy of $start, the last one of your own script, so $dest was not created."
      return 1
    fi
  fi
  # The saved desktop keeps its package and keyring choices.
  local reinstall
  if [[ "$(saved_install_de 2>/dev/null)" == "$id" ]]; then
    reinstall="$(saved_install_command "$(script_cmd install.sh)" "$id")"
  else
    reinstall="$(install_de_command "$(script_cmd install.sh)" "$id")"
  fi
  case "$id" in
    plasma | gnome | budgie)
      write_user_template "$dest" cat -- "$SCRIPT_DIR/dotfiles/.wayland-session-$id" || return 1
      [[ $quiet -eq 1 ]] || log "Created $dest from the built-in $id template. Edit it, then run: $reinstall"
      ;;
    xfce | lxqt | lxde | mate | cinnamon | i3)
      write_user_template "$dest" cat -- "$SCRIPT_DIR/dotfiles/.xinitrc-$id" || return 1
      [[ $quiet -eq 1 ]] || log "Created $dest from the built-in $id template. Edit it, then run: $reinstall"
      ;;
    *)
      local source_comment=""
      if [[ -n "$from_session" ]]; then
        source_comment="$(session_entry_source "$from_session")" || return 1
        source_comment="$SESSION_SOURCE_PREFIX$source_comment"$'\n'
      fi
      if [[ $wayland -eq 1 ]]; then
        local quoted_desktop entry_uses_uwsm=0
        printf -v quoted_desktop '%q' "$current_desktop"
        if [[ "$SESSION_ENTRY_EXEC_CMD" == "uwsm" || "$SESSION_ENTRY_EXEC_CMD" == */uwsm ]]; then
          entry_uses_uwsm=1
        fi
        if [[ $uwsm -eq 1 || $entry_uses_uwsm -eq 1 ]]; then
          # uwsm runs the compositor as a systemd user unit, so graphical-session.target services follow it.
          if [[ $uwsm -eq 1 ]]; then
            exec_line="exec uwsm start -- ${exec_line#exec }"
            if ! session_command_exists uwsm; then
              log "Warning: uwsm is not on PATH; install it (package uwsm) before logging in to $id."
            fi
          fi
          write_user_template "$dest" cat <<EOF || return 1
#!/bin/bash
${source_comment}# Wayland session for lightXDM: start $id

export DESKTOP_SESSION=$id
export XDG_CURRENT_DESKTOP=$quoted_desktop
export XDG_SESSION_TYPE=wayland

if [[ -f ~/.gpg-agent-gnome ]]; then
  source ~/.gpg-agent-gnome
fi

$exec_line
EOF
        else
          write_user_template "$dest" cat <<EOF || return 1
#!/bin/bash
${source_comment}# Wayland session for lightXDM: start $id

# Session variables from ~/.config/environment.d, like a display manager session; the TTY's display
# variables stay and lightXDM's own exports below win.
lightxdm_envgen="\${ENVIRONMENT_D_GENERATOR:-/usr/lib/systemd/user-environment-generators/30-systemd-environment-d-generator}"
if [ -x "\$lightxdm_envgen" ]; then
  unset _lightxdm_display _lightxdm_xauthority _lightxdm_wayland_display
  _lightxdm_ifs="\$IFS"
  if [ -n "\${DISPLAY+x}" ]; then _lightxdm_display="\$DISPLAY"; fi
  if [ -n "\${XAUTHORITY+x}" ]; then _lightxdm_xauthority="\$XAUTHORITY"; fi
  if [ -n "\${WAYLAND_DISPLAY+x}" ]; then _lightxdm_wayland_display="\$WAYLAND_DISPLAY"; fi
  set -a
  eval "\$("\$lightxdm_envgen")"
  set +a
  IFS="\$_lightxdm_ifs"
  if [ -n "\${_lightxdm_display+x}" ]; then export DISPLAY="\$_lightxdm_display"; else unset DISPLAY; fi
  if [ -n "\${_lightxdm_xauthority+x}" ]; then export XAUTHORITY="\$_lightxdm_xauthority"; else unset XAUTHORITY; fi
  if [ -n "\${_lightxdm_wayland_display+x}" ]; then export WAYLAND_DISPLAY="\$_lightxdm_wayland_display"; else unset WAYLAND_DISPLAY; fi
  unset _lightxdm_display _lightxdm_xauthority _lightxdm_wayland_display _lightxdm_ifs
fi

export DESKTOP_SESSION=$id
export XDG_CURRENT_DESKTOP=$quoted_desktop
export XDG_SESSION_TYPE=wayland

if [[ -f ~/.gpg-agent-gnome ]]; then
  source ~/.gpg-agent-gnome
fi

# Compositors started from a TTY often do not update the activation environment themselves.
if command -v dbus-update-activation-environment >/dev/null 2>&1; then
  dbus-update-activation-environment --systemd XDG_CURRENT_DESKTOP DESKTOP_SESSION XDG_SESSION_TYPE \${SSH_AUTH_SOCK:+SSH_AUTH_SOCK}
fi

$exec_line
EOF
        fi
      else
        write_user_template "$dest" render_xinitrc "$id" "$current_desktop" "$exec_line" "$source_comment" || return 1
      fi
      [[ $quiet -eq 1 ]] || log "Created $dest for $id. Check its exec line, then run: $reinstall"
      ;;
  esac
}

session_entry_is_wayland() {
  local entry="$1" explicit_wayland="${2:-0}" session_root wayland_dir user_wayland_dir="" xdg_data_dir="" resolved_entry candidate
  [[ $explicit_wayland -eq 1 ]] && return 0
  session_root="$(normalize_dir_path "${SESSION_ROOT:-}")"
  [[ "$session_root" == "/" ]] && session_root=""
  wayland_dir="$(normalize_dir_path "${WAYLAND_SESSIONS_DIR:-${session_root}/usr/share/wayland-sessions}")"
  user_wayland_dir="$(normalize_dir_path "${USER_WAYLAND_SESSIONS_DIR:-}")"
  if [[ -z "$user_wayland_dir" && -z "${SESSION_ROOT:-}" && -z "${XSESSIONS_DIR:-}" && -z "${WAYLAND_SESSIONS_DIR:-}" ]]; then
    xdg_data_dir="$(resolve_user_xdg_data_dir)"
    [[ -n "$xdg_data_dir" ]] && user_wayland_dir="${xdg_data_dir%/}/wayland-sessions"
  fi
  resolved_entry="$(readlink -f -- "$entry" 2>/dev/null || true)"
  for candidate in "$entry" "$resolved_entry"; do
    [[ -n "$candidate" ]] || continue
    if [[ ( -n "$wayland_dir" && "$candidate" == "${wayland_dir%/}/"* ) ||
      ( -n "$user_wayland_dir" && "$candidate" == "${user_wayland_dir%/}/"* ) ||
      "$candidate" == */wayland-sessions/* ]]; then
      return 0
    fi
  done
  return 1
}

# Print the --init-template command for desktop id $2, whose template $3 is missing, using install command $1. It names
# --wayland when the template's name, the only installed session entry of that id or the launcher of the last install says
# so; when nothing tells the session type of a custom id, a note behind the command does. When the home folder still holds the saved custom desktop's
# script, print the command that copies it back instead: a generic template would let --update replace it.
init_template_command() {
  local RESOLVED_SESSION_ENTRY="" flag="" note="" fits=".xinitrc" file start named sum wl="$HOME/.wayland-session"
  local -a files=(.xinitrc{.lightxdm-new,} .wayland-session{.lightxdm-new,})
  if ! is_builtin_de_id "$2"; then
    if [[ "${3##*/}" == .wayland-session-* ]]; then
      flag=" --wayland"
    elif ! resolve_session_name_arg "$2" >/dev/null 2>&1; then
      note=" (add --wayland for a Wayland compositor)" fits=".xinitrc .wayland-session"
    elif session_entry_is_wayland "$RESOLVED_SESSION_ENTRY"; then
      flag=" --wayland"
    fi
    [[ -z "$flag" ]] || fits=".wayland-session"
    # The login starts an executable ~/.wayland-session first. An update waiting beside a start file is the newer template.
    [[ ! -x "$wl" ]] || files=(.wayland-session{.lightxdm-new,} .xinitrc{.lightxdm-new,})
    # shellcheck disable=SC2034  # scoped for read_install_choices and read_install_pending in lib/choices.sh
    local SAVED_CHOICES_DE="" SAVED_CHOICES_NO_PACKAGES="" SAVED_CHOICES_PACKAGES="" SAVED_CHOICES_KEYRING="" SAVED_CHOICES_NO_KEYRING="" \
      INSTALL_PENDING_DE="" INSTALL_PENDING_UPDATE="" INSTALL_PENDING_STARTED=""
    if read_install_choices && [[ "$SAVED_CHOICES_DE" == "$2" ]]; then
      if read_install_pending && [[ "$INSTALL_PENDING_DE" != "$2" ]] && ! is_builtin_de_id "$INSTALL_PENDING_DE"; then
        # The scripts can be the other desktop's. holds_template_text knows those of a built-in one.
        fits=""
      elif [[ -f "$wl" && -x "$wl" && -n "$(recorded_dotfile_sum "$wl")" ]] && ! holds_template_text "$wl" .wayland-session; then
        # An install for X11 removes this launcher, so the last one was for Wayland, whatever the session entry says.
        flag=" --wayland" note="" fits=".wayland-session"
      fi
      # A Wayland desktop never starts ~/.xinitrc: one that names it is left from an earlier X11 template.
      [[ -z "$flag" ]] || files=(.wayland-session{.lightxdm-new,})
      for file in "${files[@]}"; do
        [[ -f "$HOME/$file" && ! -L "$HOME/$file" && -r "$HOME/$file" && -s "$HOME/$file" ]] || continue
        start="${file%.lightxdm-new}"
        named="$(start_script_de "$HOME/$file")" || continue
        # Under another name, or none, a script counts when lightXDM wrote it for this session type and no template has its text.
        if [[ "$named" != "$2" ]]; then
          [[ " $fits " == *" $start "* ]] || continue
          if [[ "$file" == "$start" ]]; then
            sum="$(recorded_dotfile_sum "$HOME/$file")"
            [[ -n "$sum" && ( -z "$named" || "$(sha256sum <"$HOME/$file")" == "$sum  -" ) ]] || continue
          fi
          ! holds_template_text "$HOME/$file" "$start" || continue
        fi
        LC_ALL=C.UTF-8 printf 'install -Dm%s -- %q %q\n' \
          "$(start_file_mode "$HOME/$file")" "$HOME/$file" "$HOME/.config/lightxdm/$start-$2"
        return 0
      done
    fi
  fi
  printf '%s --init-template%s --de %s%s\n' "$1" "$flag" "$2" "$note"
}

# Compare the stored path as text so an edited launcher can still be reused for its original entry.
check_session_template_source() {
  local template="$1" entry="$2" id="$3" line source
  while IFS= read -r line || [[ -n "$line" ]]; do
    [[ "$line" == "$SESSION_SOURCE_PREFIX"* ]] || continue
    source="$(session_entry_source "$entry")" || return 1
    [[ "${line#"$SESSION_SOURCE_PREFIX"}" == "$source" ]] && return 0
    log "Session ID collision for $id. $template was imported from ${line#"$SESSION_SOURCE_PREFIX"}. Use a different --de <id> to import $source."
    return 1
  done <"$template" || return 1
  log "Warning: possible session ID collision for $id. $template has no recorded source entry and may launch a different session. Use a different --de <id> to import $entry separately."
}

# The --install-session gate's checks of the existing template it reuses ($1, ~/.config/lightxdm/.xinitrc-<id>
# or .wayland-session-<id>): a readable regular file, not a symlink, with valid Bash syntax, not the target
# dotfile itself, whose session commands exist. Readiness (desktop_session_missing_reason) runs them too.
# Return 2 when the recorded source prevents reuse for entry $2.
check_reused_session_template() {
  local template="$1" entry="${2:-}" de="${1##*/}"
  de="${de#.xinitrc-}"
  de="${de#.wayland-session-}"
  if [[ -L "$template" || ! -f "$template" ]]; then
    log "Refusing non-regular or symlinked session template: $template"
    return 1
  fi
  if [[ ! -r "$template" ]]; then
    log "Cannot read existing session template: $template"
    return 1
  fi
  check_template_syntax "$template" || return 1
  check_template_not_self "$de" "$template" || return 1
  check_session_commands "$template" || return 1
  if [[ -n "$entry" ]] && ! is_builtin_de_id "$de"; then
    check_session_template_source "$template" "$entry" "$de" || return 2
  fi
}

prepare_install_session() {
  local entry="$1" requested_de="$2" de_specified="$3" explicit_wayland="${4:-0}" uwsm="${5:-0}"
  local keyring="${6:-}"
  local target_de="$requested_de" is_wl=0 dest sibling resolved_entry_check=0
  local SESSION_ENTRY_NAME="" SESSION_ENTRY_EXEC_LINE="" SESSION_ENTRY_EXEC_CMD=""
  local SESSION_ENTRY_DESKTOP="" SESSION_ENTRY_TRY_EXEC=""
  local SESSION_ENTRY_HIDDEN=0 SESSION_ENTRY_NO_DISPLAY=0 SESSION_ENTRY_ERROR=""

  if [[ $de_specified -eq 1 ]]; then
    if ! is_valid_de_id "$target_de"; then
      log "Invalid desktop id: $target_de (use lowercase letters, digits, _ and -)"
      return 1
    fi
    if is_builtin_de_id "$target_de"; then
      log "--install-session is only for custom ids; $target_de has a built-in template."
      return 1
    fi
  fi

  if ! parse_desktop_session_entry "$entry"; then
    log "$SESSION_ENTRY_ERROR"
    return 1
  fi
  if [[ -n "$SESSION_ENTRY_TRY_EXEC" ]] && ! session_command_exists "$SESSION_ENTRY_TRY_EXEC"; then
    log "Session entry TryExec executable not found: $SESSION_ENTRY_TRY_EXEC ($entry)"
    return 1
  fi
  if ! session_command_exists "$SESSION_ENTRY_EXEC_CMD"; then
    log "Session entry command not found: $SESSION_ENTRY_EXEC_CMD ($entry)"
    return 1
  fi

  if session_entry_is_wayland "$entry" "$explicit_wayland"; then
    is_wl=1
  fi
  if [[ -z "$target_de" ]]; then
    if [[ $is_wl -eq 1 && $uwsm -eq 0 && -z "$keyring" && "$(builtin_session_entry_id "$entry" wayland)" == gnome ]]; then
      INSTALL_SESSION_DE=gnome
      return 0
    fi
    target_de="$(suggest_custom_session_id "$entry")"
  fi
  if [[ $is_wl -eq 1 ]]; then
    dest="$HOME/.config/lightxdm/.wayland-session-$target_de"
    sibling="$HOME/.config/lightxdm/.xinitrc-$target_de"
  else
    dest="$HOME/.config/lightxdm/.xinitrc-$target_de"
    sibling="$HOME/.config/lightxdm/.wayland-session-$target_de"
  fi
  if [[ $uwsm -eq 1 && $is_wl -eq 0 ]]; then
    log "--uwsm is only for Wayland sessions; $entry is an X11 session entry (add --wayland if it starts a Wayland compositor)."
    return 1
  fi
  if [[ $uwsm -eq 1 && ( "$SESSION_ENTRY_EXEC_CMD" == "uwsm" || "$SESSION_ENTRY_EXEC_CMD" == */uwsm ) ]]; then
    log "Session entry already starts uwsm: $entry (rerun with --wayland instead of --uwsm)."
    return 1
  fi

  local _UWSM_WRAPPED_ENTRY="" _UWSM_WRAPPED_TRY_EXEC="" _UWSM_WRAPPED_CMD=""
  local _UWSM_WRAPPED_EXEC_LINE="" _UWSM_WRAPPED_MISSING_CMD="" _UWSM_WRAPPED_MISSING_REASON=""
  if unwrap_uwsm_start_exec "${SESSION_ENTRY_EXEC_LINE#exec }"; then
    if [[ -n "$_UWSM_WRAPPED_MISSING_REASON" ]]; then
      log "Session entry wrapped target unavailable ($_UWSM_WRAPPED_MISSING_REASON): $entry"
      return 1
    fi
    if [[ -n "$_UWSM_WRAPPED_TRY_EXEC" ]] && ! session_command_exists "$_UWSM_WRAPPED_TRY_EXEC"; then
      log "Session entry TryExec executable not found: $_UWSM_WRAPPED_TRY_EXEC ($_UWSM_WRAPPED_ENTRY)"
      return 1
    fi
    if ! session_command_exists "$_UWSM_WRAPPED_CMD"; then
      log "Session entry command not found: $_UWSM_WRAPPED_CMD (${_UWSM_WRAPPED_ENTRY:-$entry})"
      return 1
    fi
  fi

  check_user_template_dirs || return 1
  if [[ -e "$sibling" || -L "$sibling" ]]; then
    log "$sibling already exists for $target_de; a custom id uses one session template: edit it, or remove it to switch."
    return 1
  fi
  if [[ $uwsm -eq 1 && -f "$dest" && ! -L "$dest" ]]; then
    log "--uwsm only shapes a new template, and $dest already exists; rerun with --wayland instead of --uwsm to use it as it is (its exec line decides whether uwsm runs: exec uwsm start -- <command>), or remove it to start over."
    return 1
  fi
  if [[ -e "$dest" || -L "$dest" ]]; then
    check_reused_session_template "$dest" "$entry" || return 1
    resolved_entry_check=1
  else
    local exec_line="${_UWSM_WRAPPED_EXEC_LINE:-${SESSION_ENTRY_EXEC_LINE#exec }}" missing
    if missing="$(missing_session_program "$exec_line")"; then
      log "Missing command: $missing. Install your session and ensure $missing exists and is executable, then re-run."
      return 1
    fi
    if [[ $is_wl -eq 1 ]]; then
      if [[ "${SESSION_ENTRY_DESKTOP%%:*}" == GNOME || "${SESSION_ENTRY_DESKTOP%%:*}" == GNOME-Classic ]] || starts_gnome_session "$exec_line"; then
        # shellcheck disable=SC2034  # read by needs_gnome_session_type in lib/pam.sh
        INSTALL_SESSION_GNOME_TEMPLATE="$dest"
      fi
      # The install refuses a template whose uwsm is missing, so refuse before writing anything.
      if [[ $uwsm -eq 1 ]] && ! session_command_exists uwsm; then
        log "Missing command: uwsm. Install uwsm and re-run, or rerun with --wayland instead of --uwsm."
        return 1
      fi
    else
      check_x11_startup_commands || return 1
    fi
  fi

  # shellcheck disable=SC2034  # read by install_main in install.sh
  INSTALL_SESSION_DE="$target_de"
  # shellcheck disable=SC2034  # read by install_main in install.sh
  INSTALL_SESSION_WAYLAND="$is_wl"
  # shellcheck disable=SC2034  # read by install_main in install.sh
  INSTALL_SESSION_DEST="$dest"
  # shellcheck disable=SC2034  # read by install_main in install.sh
  INSTALL_SESSION_TEMPLATE_EXISTS="$resolved_entry_check"
  return 0
}

# Parse Bash and sh templates without executing them, before installing packages or previewing changes.
check_template_syntax() {
  local template="$1"
  # Leave unreadable templates to check_session_commands and the preview's existing reporting.
  [[ -r "$template" ]] || return 0
  local first_line="" parse_error
  IFS= read -r first_line < "$template" || true
  # Templates may enable extglob before using it; -n never runs that shopt, so enable it here.
  local shell=Bash
  local -a parser=(bash -O extglob)
  if [[ "$first_line" =~ ^'#!'[[:blank:]]*((/usr)?/bin/|/usr/bin/env[[:blank:]]+(-S[[:blank:]]+)?)(ba)?sh([[:blank:]]|$) ]]; then
    # sh has no extended globs before a template enables them, and it can be another shell than Bash.
    if [[ -z "${BASH_REMATCH[4]}" ]] && ! grep -q extglob -- "$template"; then
      shell="sh"
      parser=(sh)
    fi
  elif [[ "$first_line" == '#!'* ]] || ! LC_ALL=C grep -Iq '^' -- "$template"; then
    # A shell can run plain text without a shebang. Leave other interpreters and binaries alone.
    return 0
  elif BASH_ENV="" bash -n -- "$template" >/dev/null 2>&1; then
    # Extended globs would turn a valid `if !(case ...)` into an error. A sourced file may enable them, so both ways count.
    return 0
  fi
  # With -n Bash would parse the caller's BASH_ENV too and blame the template for it.
  if ! parse_error="$(BASH_ENV="" "${parser[@]}" -n -- "$template" 2>&1)"; then
    log "Invalid $shell syntax in $template: ${parse_error//$'\n'/ }"
    return 1
  fi
}

# Refuse a user session template that resolves to the target dotfile itself.
check_template_not_self() {
  local de="$1" template="$2"
  if [[ "${template##*/}" == .wayland-session-* ]]; then
    if [[ ! -L "$HOME/.wayland-session" && "$template" -ef "$HOME/.wayland-session" ]]; then
      log "The template for $de is ~/.wayland-session itself: $template. Installation aborted."
      return 1
    fi
  elif [[ ! -L "$HOME/.xinitrc" && "$template" -ef "$HOME/.xinitrc" ]]; then
    log "The template for $de is ~/.xinitrc itself: $template. Installation aborted."
    return 1
  fi
}

# Print the last literal exec command and its arguments, continued lines included, without running the template.
template_session_exec() {
  local LC_ALL=C line next session_line=""
  local syntax=$'\'"$`\\;&|<>()*?[{}~'
  local assignment="^([a-zA-Z_][a-zA-Z0-9_]*)=([^[:blank:]$syntax]*|'[^']*'|\"[^\"\$\`\\]*\")[[:blank:]]+"
  # An expansion is one piece, blanks and operators inside it included, also around one more. A deeper one ends the reading.
  local name="\\\$([a-zA-Z0-9_@*#?!\$-]|\\{([^{}]|\\{[^{}]*\\})*\\}|\\(([^()]|\\([^()]*\\))*\\))|\`[^\`]*\`"
  local word="([^[:blank:]\\\\\"'\$\`<>;&|()]|\\\\.|$name|'[^']*'|\\\$'([^'\\\\]|\\\\.)*'|\"([^\"\\\\\$\`]|\\\\.|$name)*\")"
  local operator="^(($word|[[:blank:]])*)([<>;&|].*)\$"
  local redirect="^((&>>?|<<<|<<-?|<>|>>|>\\||[<>]&?)[[:blank:]]*$word+)([[:blank:]<>;&|]|\$)"
  while IFS= read -r line || [[ -n "$line" ]]; do
    while [[ "$line" =~ $assignment ]]; do
      [[ "${BASH_REMATCH[1]}" != PATH ]] || continue 2
      line="${line:${#BASH_REMATCH[0]}}"
    done
    [[ "$line" == exec[[:blank:]]* ]] || continue
    # A comment ends with its line, a backslash at its end notwithstanding.
    while [[ "$line" == *\\ && "$line" != *[[:blank:]]#* ]] && { IFS= read -r next || [[ -n "$next" ]]; }; do
      line="${line%\\}$next"
    done
    session_line="${line#exec[[:blank:]]}"
  done < "$1" || return 1
  # Leave the redirects out and end the command at the next operator: "i3>>log;true" runs i3.
  while [[ "$session_line" =~ $operator ]]; do
    line="${BASH_REMATCH[1]}" next="${BASH_REMATCH[-1]}"
    if [[ "$next" =~ $redirect ]]; then
      # Digits alone before a redirect belong to it, as in "2>&1", but not before "&>".
      [[ "$next" == \&* || "${line##*[[:blank:]]}" == *[!0-9]* ]] || line="${line%"${line##*[[:blank:]]}"}"
      session_line="$line ${next:${#BASH_REMATCH[1]}}"
    else
      [[ "$next" == [\<\>]* || "$next" == "&>"* ]] || session_line="$line"
      break
    fi
  done
  printf '%s\n' "$session_line"
}

# Require a command in a readable template even when its dependencies will be installed later.
check_session_command_present() {
  local template="$1" line
  while IFS= read -r line || [[ -n "$line" ]]; do
    [[ "$line" =~ ^[[:space:]]*(#|$) ]] || return 0
  done < "$template"
  log "No session command in $template."
  return 1
}

# Check startup commands. The hook requests a distinct status for missing programs. The command line that starts the
# session goes to _SESSION_EXEC_LINE, for login_core_programs in lib/login-programs.sh.
check_session_commands() {
  local template="$1" base="${2:-${1##*/}}" session_line session_command package="" install_package=""
  local missing_status="${3:-1}"
  if [[ ! -r "$template" ]]; then
    log "Cannot read $template; fix its permissions and re-run."
    return 1
  fi
  check_session_command_present "$template" || return 1
  if [[ "$base" != .wayland-session && "$base" != .wayland-session-* ]]; then
    check_x11_startup_commands || return "$missing_status"
  fi

  session_line="$(template_session_exec "$template")" || return 1
  local _UWSM_WRAPPED_ENTRY="" _UWSM_WRAPPED_TRY_EXEC="" _UWSM_WRAPPED_CMD=""
  local _UWSM_WRAPPED_EXEC_LINE="" _UWSM_WRAPPED_MISSING_CMD="" _UWSM_WRAPPED_MISSING_REASON=""
  local uwsm_cmd uwsm_args
  if read_session_program "$session_line" uwsm_cmd uwsm_args && [[ "${uwsm_cmd##*/}" == uwsm ]] &&
    unwrap_uwsm_start_exec "uwsm $uwsm_args"; then
    if ! session_command_exists "$uwsm_cmd"; then
      log "Missing command: $uwsm_cmd. Install uwsm (or remove the uwsm start wrapper from $template), then re-run."
      return "$missing_status"
    fi
    if [[ -n "$_UWSM_WRAPPED_MISSING_REASON" ]]; then
      log "uwsm start target unavailable in $template ($_UWSM_WRAPPED_MISSING_REASON). Install your session or fix $template, then re-run."
      [[ "$_UWSM_WRAPPED_MISSING_REASON" != @('missing command: '|'missing session entry: /')* &&
        "${login_check_gone:-}" != */"$_UWSM_WRAPPED_MISSING_CMD"/* ]] ||
        return "$missing_status"
      return 1
    fi
    if [[ -n "$_UWSM_WRAPPED_TRY_EXEC" ]] && ! session_command_exists "$_UWSM_WRAPPED_TRY_EXEC"; then
      log "Missing command: $_UWSM_WRAPPED_TRY_EXEC (missing TryExec: $_UWSM_WRAPPED_TRY_EXEC in $_UWSM_WRAPPED_ENTRY). Install your session and ensure $_UWSM_WRAPPED_TRY_EXEC is available, then re-run."
      return "$missing_status"
    fi
    session_line="$_UWSM_WRAPPED_EXEC_LINE"
  fi
  _SESSION_EXEC_LINE="$session_line"
  session_command="$(missing_session_program "$session_line")" || return 0
  # An installed ~/.wayland-session names no desktop, so there only the programs of the bundled templates count.
  case "$base:$session_command" in
    .wayland-session-plasma:/* | .wayland-session:/usr/lib/plasma-dbus-run-session-if-needed | .wayland-session:/usr/bin/startplasma-wayland)
      package="plasma-workspace"; install_package="plasma-desktop" ;;
    .wayland-session-gnome:/* | .wayland-session:/usr/bin/gnome-session) package="gnome-session" ;;
    .wayland-session-budgie:/* | .wayland-session:/usr/bin/startbudgielabwc) package="budgie-desktop" ;;
    .xinitrc*:startxfce4) package="xfce4-session" ;;
    .xinitrc*:startlxqt) package="lxqt-session" ;;
    .xinitrc*:startlxde) package="lxde-common" ;;
    .xinitrc*:mate-session) package="mate-session-manager" ;;
    .xinitrc*:cinnamon-session) package="cinnamon-session" ;;
    .xinitrc*:i3) package="i3-wm" ;;
  esac
  if [[ -n "$package" ]]; then
    log "Missing command: $session_command (normally provided by $package). Install ${install_package:-$package} and re-run."
  elif [[ "$session_command" == /* ]]; then
    log "Missing command: $session_command. Install your session and ensure $session_command exists and is executable, then re-run."
  else
    log "Missing command: $session_command. Install your session and ensure its command is on PATH, then re-run."
  fi
  return "$missing_status"
}

# Print the start file that the next login runs. With $1 = 1, look past a pause for --undo-update.
login_session_launcher() {
  local launcher="$HOME/.xinitrc"
  [[ "${1:-0}" == 1 || ! -e "$HOME/.config/lightxdm/no-autostart" ]] || return 1
  [[ ! -x "$HOME/.wayland-session" ]] || launcher="$HOME/.wayland-session"
  [[ -f "$launcher" && -r "$launcher" ]] || return 1
  check_template_syntax "$launcher" >/dev/null 2>&1 || return 1
  printf '%s\n' "$launcher"
}

# Run under the login owner's rights with the names of the programs and sessions that a transaction took away. Another
# name that is not on this PATH gives no verdict.
check_login_session_programs() {
  local launcher login_check_gone=""
  printf -v login_check_gone '/%s' "$@"
  login_check_gone+=/
  launcher="$(login_session_launcher)" || return 0
  check_session_commands "$launcher" "" 64
}

# Collect ready non-builtin custom .desktop sessions into _CUSTOM_SESSION_{ENTRIES,TYPES,NAMES,LABELS}, and the labels
# of those that lack only startx or an X server into the string _CUSTOM_SESSION_NO_STARTX. The caller declares them all.
collect_ready_custom_sessions() {
  local LC_ALL=C
  local _SESSION_XSESSIONS_DIR="" _SESSION_WAYLAND_DIR="" _SESSION_USER_XSESSIONS_DIR="" _SESSION_USER_WAYLAND_DIR=""
  local _SESSION_SCAN_TYPES=() _SESSION_SCAN_SCOPES=() _SESSION_SCAN_DIRS=()
  local _SESSION_MISSING_CMD="" _SESSION_MISSING_REASON="" _SESSION_REUSE_WARNING=""
  local s_idx=0 s_type="" s_dir="" s_entry="" s_label="" s_id="" s_tmpl="" s_other=""
  local SESSION_ENTRY_NAME="" SESSION_ENTRY_EXEC_LINE="" SESSION_ENTRY_EXEC_CMD=""
  local SESSION_ENTRY_DESKTOP="" SESSION_ENTRY_TRY_EXEC=""
  local SESSION_ENTRY_HIDDEN=0 SESSION_ENTRY_NO_DISPLAY=0 SESSION_ENTRY_ERROR=""

  _CUSTOM_SESSION_ENTRIES=()
  _CUSTOM_SESSION_TYPES=()
  _CUSTOM_SESSION_NAMES=()
  _CUSTOM_SESSION_LABELS=()
  _CUSTOM_SESSION_NO_STARTX=""

  resolve_session_scan_dirs
  for ((s_idx = 0; s_idx < ${#_SESSION_SCAN_DIRS[@]}; s_idx++)); do
    s_type="${_SESSION_SCAN_TYPES[$s_idx]}"
    s_dir="${_SESSION_SCAN_DIRS[$s_idx]}"
    [[ -d "$s_dir" && -r "$s_dir" && -x "$s_dir" ]] || continue
    for s_entry in "${s_dir%/}"/*.desktop; do
      [[ -e "$s_entry" || -L "$s_entry" ]] || continue
      SESSION_ENTRY_NAME=""
      SESSION_ENTRY_EXEC_LINE=""
      SESSION_ENTRY_EXEC_CMD=""
      SESSION_ENTRY_DESKTOP=""
      SESSION_ENTRY_TRY_EXEC=""
      SESSION_ENTRY_HIDDEN=0
      SESSION_ENTRY_NO_DISPLAY=0
      SESSION_ENTRY_ERROR=""
      if parse_desktop_session_entry "$s_entry"; then
        [[ $SESSION_ENTRY_HIDDEN -eq 0 && $SESSION_ENTRY_NO_DISPLAY -eq 0 ]] || continue
        builtin_session_entry_id "$s_entry" "$s_type" >/dev/null && continue
        s_id="$(suggest_custom_session_id "$s_entry")"
        if [[ "$s_type" == wayland ]]; then
          s_tmpl="$HOME/.config/lightxdm/.wayland-session-$s_id"
          s_other="$HOME/.config/lightxdm/.xinitrc-$s_id"
        else
          s_tmpl="$HOME/.config/lightxdm/.xinitrc-$s_id"
          s_other="$HOME/.config/lightxdm/.wayland-session-$s_id"
        fi
        # A custom id uses one session template, so --install-session refuses an entry whose other-type one exists.
        [[ -e "$s_other" || -L "$s_other" ]] && continue
        s_label="${SESSION_ENTRY_NAME:-${s_entry##*/}}"
        if ! desktop_session_missing_reason "$s_type" "$s_tmpl" "$s_entry"; then
          if [[ "$_SESSION_MISSING_CMD" == startx || "$_SESSION_MISSING_CMD" == X ]]; then
            _CUSTOM_SESSION_NO_STARTX+="${_CUSTOM_SESSION_NO_STARTX:+, }$s_label ($s_entry)"
          fi
          continue
        fi
        _CUSTOM_SESSION_ENTRIES+=("$s_entry")
        _CUSTOM_SESSION_TYPES+=("$s_type")
        _CUSTOM_SESSION_NAMES+=("$s_label")
        _CUSTOM_SESSION_LABELS+=("$s_label ($s_entry)")
      fi
    done
  done
}
