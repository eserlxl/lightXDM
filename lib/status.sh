#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2025-2026 Eser KUBALI
# SPDX-License-Identifier: GPL-3.0-or-later
# lib/status.sh: Installer status inspection

# Inspect managed home dotfile $1 compared against resolved template $2 into DOTFILE_STATUS_* globals.
inspect_dotfile_status() {
  local target="$1" source="${2:-}"
  DOTFILE_STATUS_STATE=""
  DOTFILE_STATUS_SYMLINK_TARGET=""
  DOTFILE_STATUS_PENDING_UPDATE=""
  DOTFILE_STATUS_BACKUP=""
  if ! home_target_parent_is_safe "$target"; then
    DOTFILE_STATUS_STATE="unsafe-parent"
    return 0
  fi
  if [[ -e "${target}.lightxdm-new" || -L "${target}.lightxdm-new" ]]; then
    DOTFILE_STATUS_PENDING_UPDATE="${target}.lightxdm-new"
  fi
  if [[ -e "${target}.lightxdm.bak" || -L "${target}.lightxdm.bak" ]]; then
    DOTFILE_STATUS_BACKUP="${target}.lightxdm.bak"
  fi
  if [[ -L "$target" ]]; then
    DOTFILE_STATUS_STATE="symlink"
    DOTFILE_STATUS_SYMLINK_TARGET="$(readlink "$target" 2>/dev/null || echo '?')"
    return 0
  fi
  if [[ ! -e "$target" ]]; then
    DOTFILE_STATUS_STATE="missing"
    return 0
  fi
  if [[ ! -f "$target" ]]; then
    DOTFILE_STATUS_STATE="not-regular"
    return 0
  fi
  if [[ ! -r "$target" ]]; then
    DOTFILE_STATUS_STATE="unreadable"
    return 0
  fi
  DOTFILE_STATUS_STATE="$(dotfile_match_state "$target" "$source")" || DOTFILE_STATUS_STATE="modified"
}

# Print one status line for managed home dotfile $1 compared against resolved template $2 (when known).
dotfile_status_line() {
  local target="$1" source="${2:-}" suffix=""
  local DOTFILE_STATUS_STATE="" DOTFILE_STATUS_SYMLINK_TARGET=""
  local DOTFILE_STATUS_PENDING_UPDATE="" DOTFILE_STATUS_BACKUP=""
  inspect_dotfile_status "$target" "$source"
  [[ -z "$DOTFILE_STATUS_PENDING_UPDATE" ]] || suffix=" (pending update: $DOTFILE_STATUS_PENDING_UPDATE)"
  [[ -z "$DOTFILE_STATUS_BACKUP" ]] || suffix+=" (backup present: $DOTFILE_STATUS_BACKUP)"
  case "$DOTFILE_STATUS_STATE" in
    unsafe-parent) printf '  %s: unsafe parent directory (skipped)%s\n' "$target" "$suffix" ;;
    symlink) printf '  %s: symlink -> %s%s\n' "$target" "$DOTFILE_STATUS_SYMLINK_TARGET" "$suffix" ;;
    missing) printf '  %s: missing%s\n' "$target" "$suffix" ;;
    not-regular) printf '  %s: not a regular file%s\n' "$target" "$suffix" ;;
    unreadable) printf '  %s: unreadable%s\n' "$target" "$suffix" ;;
    up-to-date) printf '  %s: up-to-date%s\n' "$target" "$suffix" ;;
    matches-recorded) printf '  %s: matches recorded install%s\n' "$target" "$suffix" ;;
    matches-past-template) printf '  %s: matches past lightXDM template%s\n' "$target" "$suffix" ;;
    modified) printf '  %s: modified%s\n' "$target" "$suffix" ;;
  esac
}

# A session include or substack can run pam_systemd even when login does not name it directly.
gnome_pam_precedes_registration() {
  # shellcheck disable=SC2016  # $0 is the original line in awk.
  pam_rules_awk '
    $0 == marker { late = registered; next }
    parse_rule() && (type == "@include" || (type == "session" &&
        (control == "include" || control == "substack" || module == "pam_systemd.so"))) {
      registered = 1
    }
    END { exit late }
  ' -v marker="$1"
}

# Report whether pam_env assigns Wayland, propagating read errors so doctor can report an unreadable file.
read_gnome_pam_session_type() (
  set -o pipefail
  read_pam_state_file "$GNOME_SESSION_TYPE_DEST" "$1" | LC_ALL=C awk '
    {
      sub(/#.*/, "")
      sub(/[[:space:]]+$/, "")
      $0 = continued $0
      if (sub(/\\$/, "")) { continued = $0; next }
      continued = ""
    }
    $1 ~ /^XDG_SESSION_TYPE=/ { value = "" }
    $1 == "XDG_SESSION_TYPE" {
      sub(/^[[:blank:]]*XDG_SESSION_TYPE/, "")
      fallback = override = ""
      while (match($0, /^[[:blank:]]+(DEFAULT|OVERRIDE)=("[^"]*"|[^"[:blank:]][^[:blank:]]*)?/)) {
        option = substr($0, 1, RLENGTH)
        $0 = substr($0, RLENGTH + 1)
        val = substr(option, index(option, "=") + 1)
        if (val == "") continue
        if (option ~ /^[[:blank:]]+DEFAULT=/) fallback = val
        else override = val
      }
      # pam_env ignores malformed rules. A nonempty OVERRIDE takes precedence on a valid rule.
      if ($0 == "") value = (override == "" || override == "\"\"" ? fallback : override)
    }
    END { print (value == "wayland" || value == "\"wayland\"" ? "wayland" : "invalid") }
  '
)

# For a caller who is not the recorded owner (inspect_machine_owner_status), print how desktop user $1 with desktop id $2
# gets GNOME's block: --pam-only writes it for the owner, whoever asks. Print nothing for the owner or without a usable record.
# After the transfer $1 is the owner, so its own desktop and --no-keyring count in the last command.
gnome_pam_transfer_steps() {
  [[ "${MACHINE_OWNER_STATUS_CALLER:-}" == secondary && -n "$1" ]] || return 0
  printf "GNOME's block serves the machine login owner (UID %s) alone. Moving it to %s is a decision for both accounts: UID %s can then no longer change the shared login and loses a GNOME block of their own. If both agree, run: sudo %s --set-owner %q, then as %s: %s %s\n" \
    "$MACHINE_OWNER_UID" "$1" "$MACHINE_OWNER_UID" "$(script_cmd install.sh)" "$1" "$1" "$(script_cmd install.sh)" "$(MACHINE_OWNER_STATUS_CALLER="" gnome_pam_restore_cmd "$2")"
}

# Inspect the GNOME TTY1 block for desktop user $2 and optional DE $3. Only live repair ($4=0) may use sudo.
inspect_gnome_pam_status() {
  local login_content="$1" real_user="$2" target_de="${3:-}" preview="${4:-1}" session_type transfer
  GNOME_PAM_REQUIRED=0
  needs_gnome_session_type "$target_de" && GNOME_PAM_REQUIRED=1
  local gnome_marker gnome_tty_gate gnome_env_line has_gnome_block=0 gnome_dest_dir=""
  local gnome_block=()
  mapfile -t gnome_block < <(gnome_session_type_block "$real_user")
  gnome_marker="${gnome_block[0]}"
  gnome_tty_gate="${gnome_block[1]}"
  gnome_env_line="${gnome_block[3]}"
  GNOME_PAM_STATUS_ID="not-configured"
  GNOME_PAM_STATUS_MSG="not configured"

  set_parent_dir gnome_dest_dir "$GNOME_SESSION_TYPE_DEST"
  if [[ -L "$gnome_dest_dir" || -L "$GNOME_SESSION_TYPE_DEST" ]]; then
    GNOME_PAM_STATUS_ID="symlink-ignored"
    GNOME_PAM_STATUS_MSG="symlink ignored ($GNOME_SESSION_TYPE_DEST)"
    return 0
  fi
  local gnome_type_problem=""
  if gnome_type_problem="$(state_file_type_problem "$GNOME_SESSION_TYPE_DEST")"; then
    GNOME_PAM_STATUS_ID="not-regular"
    GNOME_PAM_STATUS_MSG="$gnome_type_problem"
    return 0
  fi

  if grep -Fxq -- "$gnome_marker" <<<"$login_content"; then
    has_gnome_block=1
  fi
  if [[ $has_gnome_block -eq 1 ]]; then
    local user_re='[abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._][abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._-]*'
    local user_gate_re="^session    \\[success=1 default=ignore\\] pam_succeed_if\\.so quiet user != (${user_re})$"
    local check_line check_tty check_user check_env block_valid=1 gated_user=""
    while IFS= read -r check_line || [[ -n "$check_line" ]]; do
      [[ "$check_line" == "$gnome_marker" ]] || continue
      if ! {
        IFS= read -r check_tty && [[ "$check_tty" == "$gnome_tty_gate" ]] &&
          IFS= read -r check_user && [[ "$check_user" =~ $user_gate_re ]] &&
          { gated_user="${BASH_REMATCH[1]}"; true; } &&
          { IFS= read -r check_env || [[ -n "$check_env" ]]; } && [[ "$check_env" == "$gnome_env_line" ]]
      }; then
        block_valid=0
        break
      fi
    done <<<"$login_content"
    if [[ $block_valid -eq 1 ]]; then
      if session_type="$(read_gnome_pam_session_type "$preview" 2>/dev/null)"; then
        GNOME_PAM_STATUS_ID="configured"
        GNOME_PAM_STATUS_MSG="configured ($GNOME_SESSION_TYPE_DEST)"
        if [[ -n "$target_de" && $GNOME_PAM_REQUIRED -eq 0 ]]; then
          if [[ -z "$real_user" || "$gated_user" == "$real_user" ]]; then
            GNOME_PAM_STATUS_ID="stale-non-gnome"
            GNOME_PAM_STATUS_MSG="configured for $gated_user on de=$target_de ($GNOME_SESSION_TYPE_DEST) — fix with: $(script_cmd install.sh) --fix"
          fi
        elif [[ -n "$real_user" && "$gated_user" != "$real_user" ]]; then
          GNOME_PAM_STATUS_ID="other-user"
          transfer="$(gnome_pam_transfer_steps "$real_user" "$target_de")"
          GNOME_PAM_STATUS_MSG="configured for $gated_user ($GNOME_SESSION_TYPE_DEST) — ${transfer:-rewrite for $real_user with: $(script_cmd install.sh) $(gnome_pam_restore_cmd "$target_de")}"
        elif ! gnome_pam_precedes_registration "$gnome_marker" <<<"$login_content"; then
          GNOME_PAM_STATUS_ID="late-block"
          GNOME_PAM_STATUS_MSG="GNOME block in $LOGIN_FILE follows a PAM rule that can perform session registration"
        elif [[ "$session_type" != wayland ]]; then
          GNOME_PAM_STATUS_ID="invalid-session-type"
          GNOME_PAM_STATUS_MSG="$GNOME_SESSION_TYPE_DEST does not set XDG_SESSION_TYPE to wayland"
        fi
      elif pam_path_needs_sudo "$GNOME_SESSION_TYPE_DEST" 1; then
        GNOME_PAM_STATUS_ID="block-present-needs-root"
        GNOME_PAM_STATUS_MSG="block present ($GNOME_SESSION_TYPE_DEST: unknown, needs root)"
      else
        GNOME_PAM_STATUS_ID="block-present-missing-file"
        GNOME_PAM_STATUS_MSG="block present (missing $GNOME_SESSION_TYPE_DEST)"
      fi
    else
      GNOME_PAM_STATUS_ID="edited-block"
      GNOME_PAM_STATUS_MSG="edited block in $LOGIN_FILE"
    fi
  elif [[ -e "$GNOME_SESSION_TYPE_DEST" || -L "$GNOME_SESSION_TYPE_DEST" ]]; then
    GNOME_PAM_STATUS_ID="file-without-block"
    GNOME_PAM_STATUS_MSG="session-type file present without PAM block ($GNOME_SESSION_TYPE_DEST)"
  elif pam_path_needs_sudo "$GNOME_SESSION_TYPE_DEST" 1; then
    GNOME_PAM_STATUS_ID="unknown-needs-root"
    GNOME_PAM_STATUS_MSG="unknown (needs root)"
  fi
}

# True when an enable-autologin.sh --status Note reports an unreadable drop-in dir or *.conf file.
autologin_note_needs_root() {
  local autologin_dir="${AUTOLOGIN_DROPIN_DIR%/}"
  [[ -n "$autologin_dir" ]] || autologin_dir="/"
  case "$1" in
    "Note: cannot read $AUTOLOGIN_DROPIN_DIR;"* | \
      "Note: cannot read $autologin_dir;"* | \
      "Note: cannot read $AUTOLOGIN_DROPIN_DIR/"*.conf";"* | \
      "Note: cannot read $autologin_dir/"*.conf";"* )
      return 0
      ;;
  esac
  return 1
}

# Return 0 for a launcher in command position, 1 for none, or 2 for a profile that needs inspection.
# An alias or abbr definition starts nothing, nor does a question whether the program is there.
# shellcheck disable=SC2016  # The patterns match literal shell text.
shell_file_has_trigger() {
  local file="$1" profile own bundled="" named=0 begin end rest block old=() parse=()
  local launch=$'\nstartx # lightXDM\n' # the comment tells it from a startx line of the user's
  profile=$'\n'"$(<"$file")"$'\n' || return 2
  own="$profile"
  # The shipped hooks dispatch through a variable (an array or list since the session wrapper). Treat a complete
  # copy as a launch at its original position so a copy inside a string, function or here-document still has that context.
  if [[ "$profile" == *'exec "$_lightxdm_launcher"'* || "$profile" == *'exec "${_lightxdm_command[@]}"'* ||
    "$profile" == *'exec $_lightxdm_command'* || "$profile" == *'exec ~/.wayland-session'* ]]; then
    case "${file##*/}" in
      .bash_profile)
        # Only the start block has to be whole: the lines around it are the user's to change.
        bundled="$(<"$SCRIPT_DIR/dotfiles/.bash_profile")" || return 2
        begin='_lightxdm_record_attempt() (' end='unset -f _lightxdm_record_attempt'
        bundled="$begin"$'\n'"${bundled#*$'\n'"$begin"$'\n'}"
        bundled="${bundled%%$'\n'"$end"$'\n'*}"$'\n'"$end"
        old=('if [[ $- == *i* && -z $DISPLAY' 'fi' ff97a88cd03f5f1bebec6628324c443409c289dddf1a43659553997b5045f537
          "$begin" "$end" fef3da459921cbe4d33b61beb62fc1b06264af9335ddd3cef5b6f33e93c0c467
          "$begin" "$end" 3c1160182ebda6c77b6c359776c98d00ec93ec421cca42882c6ce4be55b482fa)
        parse=(bash -n)
        [[ "$profile" != *extglob* ]] || parse=(bash -O extglob -n)
        ;;
      .zprofile)
        bundled="$(print_shell_snippet zsh 2>/dev/null)" || bundled=""
        old=('if [[ -o interactive && -z $DISPLAY' 'fi' df497c8fd8b98e4b1ffaf35a2e852919ea43dc0fd2281c5cc0cd6399d62c2ec7
          'if [[ -o interactive && -z ${DISPLAY:-}' 'fi' 16abe14e248556e868d8ef0505181525755865ae14f538b7722f3ebc606b76e6
          'if [[ -o interactive && -z ${DISPLAY:-}' 'fi' 2cc2486cec42115e8e6bec15715c39cfb57d69620eeb6b5c8c69e899e9517f95)
        parse=(zsh -f -n)
        ;;
      config.fish)
        bundled="$(print_shell_snippet fish 2>/dev/null)" || bundled=""
        begin='if status is-login; and status is-interactive; and test -z'
        old=("$begin" end 9078abc8f617ff50cffb37934228cd5eb56969a6ae0ab31c6b405e9f01a81014
          "$begin" end 1c7ca525df7d64ef561564d9e9be1f0a2feb27b54adaf93afe7d48be7a3f7b4c
          "$begin" end 1ba7ffcb591c2f73041284cf19027fa70831cbd353605a3845595a15410058af)
        parse=(fish --no-config -n)
        ;;
    esac
    # Without the shell of the file nothing can tell what stands around an old block.
    command -v "${parse[0]:-}" >/dev/null 2>&1 || old=() parse=()
    if [[ -n "$bundled" && "$profile" == *$'\n'"$bundled"$'\n'* ]]; then
      own="${profile//$'\n'"$bundled"$'\n'/$'\n'}"
      profile="${profile//$'\n'"$bundled"$'\n'/$launch}"
    elif [[ "${file##*/}" == .bash_profile ]] && is_past_lightxdm_template "$file" .bash_profile; then
      return 0
    fi
    # --update leaves an edited ~/.bash_profile alone, and nothing ever changed a pasted zsh or fish block, so a file can still
    # hold an older start block. Each one is pinned above by its first line, last line and hash: first the block of v1.0.0 to
    # v1.1.0, then that of v1.2.0 to v1.6.2, then that of v1.7.0 and v1.7.1. Whoever changes a released block pins the old one
    # here too.
    for ((; ${#old[@]} > 0; )); do
      rest="$profile"
      while [[ "$rest" == *$'\n'"${old[0]}"*$'\n'"${old[1]}"$'\n'* ]]; do
        rest="${old[0]}${rest#*$'\n'"${old[0]}"}"
        block="${rest%%$'\n'"${old[1]}"$'\n'*}"$'\n'"${old[1]}"
        [[ "$(sha256sum <<<"$block")" == "${old[2]}"* ]] || continue
        own="${own//$'\n'"$block"$'\n'/$'\n'}"
        profile="${profile//$'\n'"$block"$'\n'/$launch}"
        break
      done
      old=("${old[@]:3}")
    done
    # fish runs nothing of a file with a syntax error (status 127), wherever the error stands.
    if [[ "${parse[0]:-}" == fish && "$own" != "$profile" ]]; then
      "${parse[@]}" <"$file" >/dev/null 2>&1 || [[ $? -ne 127 ]] || return 2
    fi
  fi

  local LC_ALL=C line word head brackets=0 compound=0 found=1
  local launcher='^(/([[:alnum:]_.+-]+/)*)?(startx|xinit|\.wayland-session)$'
  local home_var='\$(HOME|\{HOME\})'
  local wayland="^(([.~]|${home_var}|\"${home_var}\")/\\.wayland-session|\"${home_var}/\\.wayland-session\")$"
  local mention='(^|[^[:alnum:]_.-])(startx|xinit|\.wayland-session)([^[:alnum:]_.-]|$)'
  # The user's lines start no desktop when none of them names a launcher, whatever they evaluate (eval "$(ssh-agent -s)").
  while IFS= read -r line; do
    [[ "$line" =~ ^[[:space:]]*# || ! "$line" =~ $mention ]] || named=1
  done <<<"$own"
  [[ $named -eq 1 || "$own" != "$profile" ]] || return 1
  # lightXDM's block decides alone, whatever the user's lines name, when it runs at the top level: where the text before it
  # parses as a whole, has no open here-document (zsh reports none, but then takes a stray ) too), and does not go on in the
  # block (zsh reports none of these).
  local goes_on=$'(\\\\|&&|[|][|]|\nfunction[[:blank:]]+[^[:space:](){}]+)[[:blank:]]*\n$'
  # A file whose own lines name a launcher needs a closer look when one of them may end the login before the block (a return
  # inside an indented function body does not, nor does the shipped one without a HOME) or, in zsh alone, defines the
  # function that "exec startx" then runs.
  local leaves=$'\n(([^[:blank:]#\n][^\n]*[;&|[:blank:]])?(return|exit|exec)|[[:blank:]]+(exit|exec))[;&|[:blank:]\n]'
  [[ "${parse[0]:-}" != zsh ]] || leaves+=$'|startx[^\n;&|(]*\\([[:blank:]]*\\)|function[[:blank:]][^\n;{(]*startx'
  if [[ "$own" != "$profile" && ${#parse[@]} -gt 0 ]]; then
    rest="${profile%%"$launch"*}"$'\n'
    if [[ ! "$rest" =~ $goes_on && ( $named -eq 0 || ! "${rest/'[[ -n ${HOME:-} ]] || return 0'/}" =~ $leaves ) &&
      -z "$("${parse[@]}" <<<"$rest" 2>&1)" && -n "$("${parse[@]}" <<<"$rest)" 2>&1)" ]]; then
      return 0
    fi
  fi
  local single="'[^']*'" escaped_single="'([^'\\\\]|\\\\.)*'" double='"([^"\\]|\\.)*"'
  [[ "${file##*/}" != config.fish ]] || single="$escaped_single"
  # Keep quoted and escaped characters in their word. Simple parenthesized words such as
  # $(tty) stay together too. Anything outside this grammar needs inspection.
  local bare="[^[:space:];&|<>()'\"\`\\\\]" group="\\([^()'\"\`\\\\#]*\\)"
  local separator='[[:space:]]+|&&|\|\||<<|[;&|<>]'
  local token="^($separator)|^(($bare|$double|$single|\\\$$escaped_single|\\\\.|$group)+)([[:space:];&|<>]|$)"
  local launch_in_group='\([^()]*(startx|xinit|\.wayland-session)([^[:alnum:]_.-]|$)'
  while IFS= read -r line; do
    head=""
    while [[ -n "$line" ]]; do
      if [[ "$line" == '#'* ]]; then
        [[ "$line" == *$'\n'* ]] || break
        line="${line#*$'\n'}"
        head=""
        continue
      fi
      if ! [[ "$line" =~ $token ]]; then
        # A quoted or backslash-continued word can extend onto the next line.
        IFS= read -r -d '' rest || :
        line+=$'\n'"$rest"
        [[ "$line" =~ $token ]] || return 2
      fi
      word="${BASH_REMATCH[1]:-${BASH_REMATCH[2]}}"
      line="${line:${#word}}"
      word="${word//\\$'\n'/}"
      if [[ $brackets -eq 1 ]]; then
        [[ "$word" != ']]' ]] || brackets=0
        continue
      fi
      case "$word" in
        '' | [[:space:]]*) [[ "$word" != *$'\n'* ]] || head=""; continue ;;
        '&&' | '||' | ';') head=""; continue ;;
        '<<') return 2 ;;
        '&' | '|' | '<' | '>') head="$word"; continue ;;
      esac
      if [[ "$word" != "'"* && "$word" == *'$('* &&
        ( "$word" != *'$('*')'* || "$word" =~ $launch_in_group ) ]]; then
        return 2
      fi
      if [[ "$head" =~ ^(if|elif|while|until)$ ]]; then
        [[ ! "$word" =~ $mention ]] || return 2
        head=""
      fi
      # In fish "; and" and "; or" go on as && and || do.
      if [[ -z "$head" && ( "$word" =~ ^(then|do)$ || "$word" =~ ^[a-zA-Z_][a-zA-Z_0-9]*= ||
        ( "${file##*/}" == config.fish && "$word" =~ ^(and|or)$ ) ) ]]; then
        continue
      elif [[ -z "$head" || "$head" == exec ]]; then
        head="$word"
        if [[ "$word" =~ $launcher || "$word" =~ $wayland ]]; then
          [[ $compound -eq 0 ]] || return 2
          found=0
          head=: # remaining words are launcher arguments
        elif [[ "$word" =~ $mention || ( $named -eq 1 && ( "$word" == eval || "$word" == '$'* || "$word" == '"$'* ) ) ]]; then
          return 2
        else
          case "$word" in
            '[[') brackets=1 ;;
            # Function bodies and case patterns can look like commands on later lines.
            function | case | switch | *'()'*) compound=1 ;;
          esac
        fi
      elif [[ "$head" == command && "$word" =~ ^-[svVq]+$ ]]; then
        head='test'
      elif [[ "$head" =~ ^(command|builtin)$ && "${word##*/}" =~ ^(echo|printf)$ ]]; then
        head="$word"
      else
        case "${head##*/}" in
          : | echo | printf | alias | abbr | type | which | hash | test | '[' | export | set | for) ;;
          *) [[ ! "$word" =~ $mention ]] || return 2 ;;
        esac
        [[ "$word" != '()' ]] || compound=1
      fi
    done
  done <<<"$profile"
  [[ $brackets -eq 0 ]] || return 2
  return "$found"
}

# Print the state of a readable regular profile. Setup also needs the reason it cannot edit one.
shell_hook_file_state() {
  local file="$1" kind="$2" quiet="${3:-0}" rc=0
  if [[ "$kind" != bash ]]; then
    check_shell_hook_markers "$file" "$quiet" || rc=$?
    case "$rc" in
      1) echo malformed; return ;;
      2) echo managed; return ;;
    esac
  fi
  shell_file_has_trigger "$file" || rc=$?
  case "$rc" in
    0) [[ "$kind" == bash ]] && echo configured || echo custom ;;
    1) echo missing-trigger ;;
    *)
      [[ $quiet -eq 1 ]] || log "Ambiguous TTY1 trigger in $file. To let lightXDM start the desktop, remove your own TTY1 start block there, or move your own code that names startx (such as a function) to another file, then run --setup-shell again."
      echo ambiguous
      ;;
  esac
}

# Inspect the regular user's login shell and TTY1 shell hook state into SHELL_HOOK_STATUS_*.
inspect_shell_hook_status() {
  local shell_user="${1-$(desktop_user)}" passwd_line="" login_shell=""
  local rel="" home="${HOME%/}" target="" parent="" seg segs=() dir_check="" detail="" link_text=""
  if [[ -n "$shell_user" ]] && passwd_line="$(getent passwd "$shell_user" 2>/dev/null)"; then
    login_shell="${passwd_line##*:}"
    [[ -z "$passwd_line" ]] || login_shell="${login_shell:-/bin/sh}"
  fi
  SHELL_HOOK_STATUS_LOGIN_SHELL="$login_shell"
  SHELL_HOOK_STATUS_KIND="unknown"
  SHELL_HOOK_STATUS_PATH=""
  SHELL_HOOK_STATUS_DISPLAY=""
  SHELL_HOOK_STATUS_STATE="unknown"
  SHELL_HOOK_STATUS_TEXT="unknown"

  case "$login_shell" in
    "")
      return 0
      ;;
    *bash)
      SHELL_HOOK_STATUS_KIND="bash"
      rel=".bash_profile"
      # shellcheck disable=SC2088 # literal home-relative display path for user instructions
      SHELL_HOOK_STATUS_DISPLAY="~/.bash_profile"
      ;;
    *zsh)
      SHELL_HOOK_STATUS_KIND="zsh"
      if ! rel="$(shell_hook_relpath zsh 0)"; then
        SHELL_HOOK_STATUS_DISPLAY="\$ZDOTDIR/.zprofile"
        SHELL_HOOK_STATUS_STATE="outside-home"
        SHELL_HOOK_STATUS_TEXT="$login_shell — $SHELL_HOOK_STATUS_DISPLAY (outside HOME)"
        return 0
      fi
      SHELL_HOOK_STATUS_DISPLAY="$(shell_hook_display_path zsh)"
      ;;
    *fish)
      SHELL_HOOK_STATUS_KIND="fish"
      if ! rel="$(shell_hook_relpath fish 0)"; then
        SHELL_HOOK_STATUS_DISPLAY="\$XDG_CONFIG_HOME/fish/config.fish"
        SHELL_HOOK_STATUS_STATE="outside-home"
        SHELL_HOOK_STATUS_TEXT="$login_shell — $SHELL_HOOK_STATUS_DISPLAY (outside HOME)"
        return 0
      fi
      SHELL_HOOK_STATUS_DISPLAY="$(shell_hook_display_path fish)"
      ;;
    *)
      SHELL_HOOK_STATUS_KIND="unsupported"
      SHELL_HOOK_STATUS_STATE="unsupported"
      SHELL_HOOK_STATUS_TEXT="$login_shell — unsupported (manual hook needed)"
      return 0
      ;;
  esac

  if [[ -z "${HOME:-}" ]]; then
    SHELL_HOOK_STATUS_STATE="missing"
    SHELL_HOOK_STATUS_TEXT="$login_shell — missing ($SHELL_HOOK_STATUS_DISPLAY)"
    return 0
  fi
  [[ -n "$home" ]] || home="/"
  [[ "$home" == "/" ]] && target="/${rel}" || target="${home}/${rel}"
  SHELL_HOOK_STATUS_PATH="$target"

  if [[ -L "$home" ]]; then
    SHELL_HOOK_STATUS_STATE="refused-symlink-dir"
    SHELL_HOOK_STATUS_TEXT="$login_shell — symlinked directory ($target)"
    return 0
  elif [[ ! -d "$home" ]]; then
    SHELL_HOOK_STATUS_STATE="missing"
    SHELL_HOOK_STATUS_TEXT="$login_shell — missing ($SHELL_HOOK_STATUS_DISPLAY)"
    return 0
  elif [[ ! -x "$home" ]]; then
    SHELL_HOOK_STATUS_STATE="unsearchable"
    SHELL_HOOK_STATUS_TEXT="$login_shell — unsearchable directory ($target)"
    return 0
  fi

  if [[ "$rel" == */* ]]; then
    IFS=/ read -ra segs <<<"${rel%/*}"
    for seg in "${segs[@]}"; do
      [[ -n "$seg" ]] || continue
      parent+="/$seg"
      [[ "$home" == "/" ]] && dir_check="$parent" || dir_check="${home}${parent}"
      if [[ -L "$dir_check" ]]; then
        SHELL_HOOK_STATUS_STATE="refused-symlink-dir"
        link_text="$login_shell — symlinked directory ($target)"
        break
      elif [[ ! -e "$dir_check" ]]; then
        SHELL_HOOK_STATUS_STATE="missing"
        SHELL_HOOK_STATUS_TEXT="$login_shell — missing ($SHELL_HOOK_STATUS_DISPLAY)"
        return 0
      elif [[ ! -d "$dir_check" ]]; then
        SHELL_HOOK_STATUS_STATE="not-regular"
        SHELL_HOOK_STATUS_TEXT="$login_shell — parent is not a directory ($target)"
        return 0
      elif [[ ! -x "$dir_check" ]]; then
        SHELL_HOOK_STATUS_STATE="unsearchable"
        SHELL_HOOK_STATUS_TEXT="$login_shell — unsearchable directory ($target)"
        return 0
      fi
    done
  fi

  if [[ -z "$link_text" && -L "$target" ]]; then
    SHELL_HOOK_STATUS_STATE="symlink"
    link_text="$login_shell — symlink ($target)"
  fi
  if [[ -n "$link_text" ]]; then
    SHELL_HOOK_STATUS_TEXT="$link_text"
    # The login shell reads through the link, so a start block there is one of the user's own.
    if shell_has_tty1_hook "$SHELL_HOOK_STATUS_KIND"; then
      SHELL_HOOK_STATUS_STATE="custom"
      SHELL_HOOK_STATUS_TEXT="$login_shell — custom ($SHELL_HOOK_STATUS_DISPLAY, behind a link that lightXDM does not change)"
    fi
  elif [[ ! -e "$target" ]]; then
    SHELL_HOOK_STATUS_STATE="missing"
    SHELL_HOOK_STATUS_TEXT="$login_shell — missing ($SHELL_HOOK_STATUS_DISPLAY)"
  elif [[ ! -f "$target" ]]; then
    SHELL_HOOK_STATUS_STATE="not-regular"
    SHELL_HOOK_STATUS_TEXT="$login_shell — not a regular file ($target)"
  elif [[ ! -r "$target" ]]; then
    SHELL_HOOK_STATUS_STATE="unreadable"
    SHELL_HOOK_STATUS_TEXT="$login_shell — unreadable ($target)"
  else
    SHELL_HOOK_STATUS_STATE="$(shell_hook_file_state "$target" "$SHELL_HOOK_STATUS_KIND" 1)"
    case "$SHELL_HOOK_STATUS_STATE" in
      malformed) detail="malformed markers" ;;
      missing-trigger) detail="missing TTY1 trigger" ;;
      ambiguous) detail="ambiguous TTY1 trigger — inspect the profile" ;;
      *) detail="$SHELL_HOOK_STATUS_STATE" ;;
    esac
    SHELL_HOOK_STATUS_TEXT="$login_shell — $detail ($SHELL_HOOK_STATUS_DISPLAY)"
  fi
}

# Print how a zsh or fish login file behind a link gets the start block, as an order that can follow "to do this," or "inspect
# it and". lightXDM never writes through a link. Fails when no link stands in the inspected path.
shell_hook_link_remedy() {
  local install_cmd
  [[ "$SHELL_HOOK_STATUS_KIND" == @(zsh|fish) && -n "$SHELL_HOOK_STATUS_PATH" ]] || return 1
  [[ -L "$SHELL_HOOK_STATUS_PATH" ]] || ! home_target_parent_is_safe "$SHELL_HOOK_STATUS_PATH" || return 1
  install_cmd="$(script_cmd install.sh)"
  printf "remove any TTY1 start block of your own from the file behind the link, then add the output of '%s --shell-snippet %s' there (or replace the link with a real file or folder and run '%s --setup-shell %s')\n" \
    "$install_cmd" "$SHELL_HOOK_STATUS_KIND" "$install_cmd" "$SHELL_HOOK_STATUS_KIND"
}

# Print what to do about a start block of the user's own that never runs what starts the chosen desktop $1 ($2: wayland or x11),
# such as "exec startx" beside a Wayland desktop; $3 brings back ~/.bash_profile. Fails for every other file; lightXDM's own
# blocks name both commands.
own_start_block_note() {
  local runs=startx names='startx|xinit([^r]|$)' remedy # naming ~/.xinitrc starts nothing
  # shellcheck disable=SC2088 # literal home-relative display path for user instructions
  [[ "$2" != wayland ]] || { runs='~/.wayland-session'; names='[.]wayland-session'; }
  [[ "$SHELL_HOOK_STATUS_STATE" == @(configured|custom) ]] || return 1
  # When a zshenv file sets ZDOTDIR, zsh reads another file than this one.
  [[ "$SHELL_HOOK_STATUS_KIND" != zsh ]] || ! unseen_zdotdir_note >/dev/null || return 1
  # A comment runs nothing. A # with a quote behind it can stand inside a text, so what follows it counts.
  LC_ALL=C sed -En -e '/^[[:blank:]]*#/d' -e "s/[[:blank:]]#[^\"']*\$//" -e "/$names/q1" "$SHELL_HOOK_STATUS_PATH" || return 1
  if [[ "$SHELL_HOOK_STATUS_KIND" == bash ]]; then
    remedy="restore lightXDM's with: $3 (it keeps the present file beside the new one)"
  else
    remedy="$(shell_hook_link_remedy)" ||
      remedy="remove that block, then run '$(script_cmd install.sh) --setup-shell $SHELL_HOOK_STATUS_KIND'"
  fi
  printf 'your own start block there never runs %s, which starts %s; %s\n' "$runs" "$1" "$remedy"
}

# Return 0 when managed shell hook file $2 contains the current block for shell $1 (zsh|fish).
managed_shell_hook_is_current() {
  local shell_kind="$1" target="$2" expected="" actual="" line="" inside=0
  [[ -f "$target" && ! -L "$target" && -r "$target" ]] || return 1
  expected="$(print_managed_shell_hook "$shell_kind" 2>/dev/null)" || return 1
  while IFS= read -r line || [[ -n "$line" ]]; do
    [[ "$line" != "$SHELL_HOOK_BEGIN" ]] || inside=1
    [[ $inside -eq 0 ]] || actual+="$line"$'\n'
    [[ "$line" != "$SHELL_HOOK_END" ]] || break
  done <"$target" || return 1
  [[ "$actual" == "$expected"$'\n' ]]
}

# Print " --setup-shell zsh" (or fish) for an install command while the regular user's login file has no current start block
# and can take one, so that this one command also starts the desktop at the login. Prints nothing for any other login.
missing_hook_option() {
  local SHELL_HOOK_STATUS_LOGIN_SHELL="" SHELL_HOOK_STATUS_KIND="" SHELL_HOOK_STATUS_PATH=""
  local SHELL_HOOK_STATUS_DISPLAY="" SHELL_HOOK_STATUS_STATE="" SHELL_HOOK_STATUS_TEXT=""
  inspect_shell_hook_status
  case "$SHELL_HOOK_STATUS_KIND:$SHELL_HOOK_STATUS_STATE" in
    zsh:managed | fish:managed) ! managed_shell_hook_is_current "$SHELL_HOOK_STATUS_KIND" "$SHELL_HOOK_STATUS_PATH" || return 0 ;;
    zsh:missing | zsh:missing-trigger | fish:missing | fish:missing-trigger) ;;
    *) return 0 ;;
  esac
  [[ "$SHELL_HOOK_STATUS_KIND" != zsh ]] || ! unseen_zdotdir_note >/dev/null || return 0
  ! validate_setup_shell "$SHELL_HOOK_STATUS_KIND" 0 >/dev/null 2>&1 || printf ' --setup-shell %s' "$SHELL_HOOK_STATUS_KIND"
}

# Inspect the regular user's GPG agent pinentry/SSH configuration into GPG_SETUP_STATUS_* without writing or using sudo.
inspect_gpg_setup_status() {
  local rel="" home="${HOME%/}" target="" parent="" seg segs=() dir_check="" marker_rc=0
  local line="" inside=0 gnome_pin="" qt_pin="" managed_pin="" pin_lacks=""
  GPG_SETUP_STATUS_PATH=""
  # shellcheck disable=SC2088 # literal home-relative display path for user instructions
  GPG_SETUP_STATUS_DISPLAY="~/.gnupg/gpg-agent.conf"
  GPG_SETUP_STATUS_STATE="missing"
  GPG_SETUP_STATUS_PINENTRY=""
  GPG_SETUP_STATUS_PINENTRY_OK="null"
  GPG_SETUP_STATUS_SSH="null"
  GPG_SETUP_STATUS_BACKEND=""
  GPG_SETUP_STATUS_PIN_OUTSIDE=0
  GPG_SETUP_STATUS_PIN_OVERRIDDEN=0
  GPG_SETUP_STATUS_PIN_BARE=0
  GPG_SETUP_STATUS_PIN_OUTSIDE_OK=0
  GPG_SETUP_STATUS_SSH_BAD=0
  GPG_SETUP_STATUS_TEXT="not configured ($GPG_SETUP_STATUS_DISPLAY)"

  if ! rel="$(_gpg_conf_relpath 0)"; then
    GPG_SETUP_STATUS_DISPLAY="\$GNUPGHOME/gpg-agent.conf"
    GPG_SETUP_STATUS_STATE="outside-home"
    GPG_SETUP_STATUS_TEXT="outside HOME ($GPG_SETUP_STATUS_DISPLAY)"
    return 0
  fi
  if [[ "$rel" != ".gnupg/gpg-agent.conf" ]]; then
    # shellcheck disable=SC2088 # literal home-relative display path for user instructions
    GPG_SETUP_STATUS_DISPLAY="~/${rel}"
  fi
  if [[ -z "${HOME:-}" ]]; then
    GPG_SETUP_STATUS_TEXT="not configured ($GPG_SETUP_STATUS_DISPLAY)"
    return 0
  fi
  [[ -n "$home" ]] || home="/"
  [[ "$home" == "/" ]] && target="/${rel}" || target="${home}/${rel}"
  GPG_SETUP_STATUS_PATH="$target"
  GPG_SETUP_STATUS_TEXT="not configured ($GPG_SETUP_STATUS_DISPLAY)"

  if [[ -L "$home" ]]; then
    GPG_SETUP_STATUS_STATE="refused-symlink-dir"
    GPG_SETUP_STATUS_TEXT="symlinked directory ($target)"
    return 0
  elif [[ ! -d "$home" ]]; then
    return 0
  elif [[ ! -x "$home" ]]; then
    GPG_SETUP_STATUS_STATE="unsearchable"
    GPG_SETUP_STATUS_TEXT="unsearchable directory ($target)"
    return 0
  fi

  if [[ "$rel" == */* ]]; then
    IFS=/ read -ra segs <<<"${rel%/*}"
    for seg in "${segs[@]}"; do
      [[ -n "$seg" ]] || continue
      parent+="/$seg"
      [[ "$home" == "/" ]] && dir_check="$parent" || dir_check="${home}${parent}"
      if [[ -L "$dir_check" ]]; then
        GPG_SETUP_STATUS_STATE="refused-symlink-dir"
        GPG_SETUP_STATUS_TEXT="symlinked directory ($target)"
        return 0
      elif [[ ! -e "$dir_check" ]]; then
        return 0
      elif [[ ! -d "$dir_check" ]]; then
        GPG_SETUP_STATUS_STATE="not-regular"
        GPG_SETUP_STATUS_TEXT="parent is not a directory ($target)"
        return 0
      elif [[ ! -x "$dir_check" ]]; then
        GPG_SETUP_STATUS_STATE="unsearchable"
        GPG_SETUP_STATUS_TEXT="unsearchable directory ($target)"
        return 0
      fi
    done
  fi

  if [[ -L "$target" ]]; then
    GPG_SETUP_STATUS_STATE="symlink"
    GPG_SETUP_STATUS_TEXT="symlink ($target)"
    return 0
  elif [[ ! -e "$target" ]]; then
    return 0
  elif [[ ! -f "$target" ]]; then
    GPG_SETUP_STATUS_STATE="not-regular"
    GPG_SETUP_STATUS_TEXT="not a regular file ($target)"
    return 0
  elif [[ ! -r "$target" ]]; then
    GPG_SETUP_STATUS_STATE="unreadable"
    GPG_SETUP_STATUS_TEXT="unreadable ($target)"
    return 0
  fi

  _check_fenced_block_markers "$target" "$GPG_CONF_BEGIN" "$GPG_CONF_END" 1 || marker_rc=$?
  GPG_SETUP_STATUS_SSH="false"
  while IFS= read -r line || [[ -n "$line" ]]; do
    if [[ "$line" == "$GPG_CONF_BEGIN" ]]; then
      inside=1
      continue
    elif [[ "$line" == "$GPG_CONF_END" ]]; then
      inside=0
      continue
    fi
    # gpg-agent takes enable-ssh-support with trailing blanks only: any other trailing text makes it refuse the whole
    # file ('argument not expected', or 'invalid option' for enable-ssh-support#x).
    if [[ "$line" =~ ^[[:space:]]*enable-ssh-support[[:space:]]*$ ]]; then
      GPG_SETUP_STATUS_SSH="true"
    elif [[ "$line" =~ ^[[:space:]]*enable-ssh-support[[:space:]#] ]]; then
      GPG_SETUP_STATUS_SSH_BAD=1
    fi
    # An outside pinentry-program is not replaced by --setup-gpg unless --gpg-replace-pinentry is given (it comments the line out).
    if [[ $inside -eq 0 && "$line" =~ ^[[:space:]]*pinentry-program([[:space:]]|$) ]]; then
      GPG_SETUP_STATUS_PIN_OUTSIDE=1
    fi
    if [[ "$line" =~ ^[[:space:]]*pinentry-program[[:space:]]+(.*[^[:space:]]) ]]; then
      # gpg-agent applies options in order, so the last pinentry-program line wins, block or not. Its value is read
      # as gpg-agent 2.4 does: '#' and inner spaces belong to it, a leading double quote and the trailing one go,
      # a leading ~/ is the home directory (known limit: a leading ~name/ is not expanded here), and an empty value
      # ("") runs gpg-agent's default pinentry, which gpgconf lists.
      GPG_SETUP_STATUS_PINENTRY="${BASH_REMATCH[1]}"
      if [[ "$GPG_SETUP_STATUS_PINENTRY" == \"* ]]; then
        GPG_SETUP_STATUS_PINENTRY="${GPG_SETUP_STATUS_PINENTRY#\"}"
        GPG_SETUP_STATUS_PINENTRY="${GPG_SETUP_STATUS_PINENTRY%\"}"
      fi
      [[ "$GPG_SETUP_STATUS_PINENTRY" != \~/* ]] || GPG_SETUP_STATUS_PINENTRY="${home%/}/${GPG_SETUP_STATUS_PINENTRY#\~/}"
      if [[ -z "$GPG_SETUP_STATUS_PINENTRY" ]]; then
        GPG_SETUP_STATUS_PINENTRY="$(gpgconf --list-components 2>/dev/null | sed -n 's/^pinentry:[^:]*://p')"
        [[ -n "$GPG_SETUP_STATUS_PINENTRY" ]] || GPG_SETUP_STATUS_PINENTRY="/usr/bin/pinentry"
      fi
      GPG_SETUP_STATUS_PIN_OVERRIDDEN=$((1 - inside))
      if [[ $inside -eq 1 ]]; then
        managed_pin="$GPG_SETUP_STATUS_PINENTRY"
      elif [[ -f "$GPG_SETUP_STATUS_PINENTRY" && -x "$GPG_SETUP_STATUS_PINENTRY" &&
        -z "$(_gpg_pinentry_lacks "$GPG_SETUP_STATUS_PINENTRY")" ]]; then
        GPG_SETUP_STATUS_PIN_OUTSIDE_OK=1
      else
        GPG_SETUP_STATUS_PIN_OUTSIDE_OK=0
      fi
    elif [[ "$line" =~ ^[[:space:]]*pinentry-program[[:space:]]*$ ]]; then
      GPG_SETUP_STATUS_PIN_BARE=1
    fi
  done <"$target"

  if [[ -n "$GPG_SETUP_STATUS_PINENTRY" ]]; then
    pin_lacks="$(_gpg_pinentry_lacks "$GPG_SETUP_STATUS_PINENTRY")"
    if [[ -f "$GPG_SETUP_STATUS_PINENTRY" && -x "$GPG_SETUP_STATUS_PINENTRY" && -z "$pin_lacks" ]]; then
      GPG_SETUP_STATUS_PINENTRY_OK="true"
    else
      GPG_SETUP_STATUS_PINENTRY_OK="false"
    fi
    gnome_pin="${PINENTRY_GNOME_BIN:-/usr/bin/pinentry-gnome3}"
    qt_pin="${PINENTRY_QT_BIN:-/usr/bin/pinentry-qt}"
    # The backend is the one --setup-gpg wrote (the Reproduce line), so it comes from the block's own line.
    if [[ "$managed_pin" == "$qt_pin" || "$managed_pin" == *pinentry-qt* || "$managed_pin" == *kwallet* ]]; then
      GPG_SETUP_STATUS_BACKEND="kwallet"
    elif [[ "$managed_pin" == "$gnome_pin" || "$managed_pin" == *pinentry-gnome* ]]; then
      GPG_SETUP_STATUS_BACKEND="gnome"
    fi
  fi
  # gpg-agent does not start at all with a pinentry-program line without a value ('missing argument'), wherever it lies.
  [[ $GPG_SETUP_STATUS_PIN_BARE -eq 0 ]] || GPG_SETUP_STATUS_PINENTRY_OK="false"
  # Nor with an enable-ssh-support line it refuses, so no other enable-ssh-support line takes effect either.
  [[ $GPG_SETUP_STATUS_SSH_BAD -eq 0 ]] || GPG_SETUP_STATUS_SSH="false"

  if [[ $marker_rc -eq 1 ]]; then
    GPG_SETUP_STATUS_STATE="malformed"
    GPG_SETUP_STATUS_TEXT="malformed markers ($GPG_SETUP_STATUS_DISPLAY)"
  elif [[ $marker_rc -eq 2 ]]; then
    GPG_SETUP_STATUS_STATE="managed"
    GPG_SETUP_STATUS_TEXT="managed"
    [[ $GPG_SETUP_STATUS_PIN_OVERRIDDEN -eq 0 ]] || GPG_SETUP_STATUS_TEXT+=", overridden by a pinentry-program line outside the block"
    GPG_SETUP_STATUS_TEXT+=" (${GPG_SETUP_STATUS_PINENTRY:-missing pinentry-program}; ssh-support=$GPG_SETUP_STATUS_SSH) ($GPG_SETUP_STATUS_DISPLAY)"
    if [[ $GPG_SETUP_STATUS_PIN_BARE -eq 1 ]]; then
      GPG_SETUP_STATUS_TEXT+=" [pinentry-program line without a value]"
    elif [[ -n "$pin_lacks" ]]; then
      GPG_SETUP_STATUS_TEXT+=" [pinentry cannot start, a library is missing: sudo pacman -S $pin_lacks]"
    elif [[ "$GPG_SETUP_STATUS_PINENTRY_OK" != "true" ]]; then
      GPG_SETUP_STATUS_TEXT+=" [pinentry missing or not executable]"
    fi
    [[ $GPG_SETUP_STATUS_SSH_BAD -eq 0 ]] || GPG_SETUP_STATUS_TEXT+=" [enable-ssh-support line with trailing text]"
  else
    GPG_SETUP_STATUS_STATE="unmanaged"
    if [[ -n "$GPG_SETUP_STATUS_PINENTRY" ]]; then
      GPG_SETUP_STATUS_TEXT="unmanaged ($GPG_SETUP_STATUS_PINENTRY; ssh-support=$GPG_SETUP_STATUS_SSH) ($GPG_SETUP_STATUS_DISPLAY)"
    else
      GPG_SETUP_STATUS_TEXT="unmanaged ($GPG_SETUP_STATUS_DISPLAY)"
    fi
  fi
}

# Classify ~/.config/lightxdm/session-wrapper as the TTY1 login hooks do: "usable" for a regular, executable,
# non-symlink file the user owns, which runs in front of the launcher; "ignored" for anything else there; else "none".
session_wrapper_state() {
  local wrapper="$HOME/.config/lightxdm/session-wrapper"
  if [[ -f "$wrapper" && -x "$wrapper" && -O "$wrapper" && ! -L "$wrapper" ]]; then
    printf 'usable\n'
  elif [[ -e "$wrapper" || -L "$wrapper" ]]; then
    printf 'ignored\n'
  else
    printf 'none\n'
  fi
}

# Classify ~/.config/lightxdm/autostart-delay as the TTY1 login guard does: the seconds it waits for a key, for a
# regular, non-symlink file whose first line is 1 to 30 under real ~/.config and ~/.config/lightxdm directories;
# "ignored" for anything else there (including under a symlinked parent); else "none".
autostart_delay_state() {
  local delay_file="${HOME:-}/.config/lightxdm/autostart-delay" delay_line=""
  [[ -n "${HOME:-}" ]] || {
    printf 'none\n'
    return 0
  }
  if [[ ! -L "$HOME/.config" && ! -L "${delay_file%/*}" && -f "$delay_file" && ! -L "$delay_file" ]]; then
    { IFS= read -r delay_line <"$delay_file"; } 2>/dev/null || :
    if [[ -n "$delay_line" && ${#delay_line} -le 2 && "$delay_line" != *[!0123456789]* ]] &&
      ((10#$delay_line >= 1 && 10#$delay_line <= 30)); then
      printf '%s\n' "$((10#$delay_line))"
      return 0
    fi
  fi
  if [[ -e "$delay_file" || -L "$delay_file" ]]; then
    printf 'ignored\n'
  else
    printf 'none\n'
  fi
}

# Classify ~/.config/lightxdm/crash-window as the TTY1 login guard does: the window in seconds for a
# regular, non-symlink file whose first line is 30 to 300; "ignored" for anything else there; else "none".
crash_window_state() {
  local window_file="$HOME/.config/lightxdm/crash-window" window_line=""
  if [[ -f "$window_file" && ! -L "$window_file" ]]; then
    { IFS= read -r window_line <"$window_file"; } 2>/dev/null || :
    if [[ -n "$window_line" && ${#window_line} -le 3 && "$window_line" != *[!0123456789]* ]] &&
      ((10#$window_line >= 30 && 10#$window_line <= 300)); then
      printf '%s\n' "$((10#$window_line))"
      return 0
    fi
  fi
  if [[ -e "$window_file" || -L "$window_file" ]]; then
    printf 'ignored\n'
  else
    printf 'none\n'
  fi
}

# Classify the machine login owner record and the caller for --status and --doctor beside inspect_machine_owner's MACHINE_OWNER_UID and OWNER_NOTE.
inspect_machine_owner_status() {
  inspect_machine_owner
  MACHINE_OWNER_STATUS_CALLER=unknown
  case "$MACHINE_OWNER_UID" in
    none)
      MACHINE_OWNER_STATUS_STATE=unassigned
      note_fresh_machine_login
      ;;
    unknown) MACHINE_OWNER_STATUS_STATE=unknown-needs-root ;;
    "")
      # shortcut: inspect_machine_owner reports these three only through OWNER_NOTE; move to a state variable there if the wording changes.
      case "$OWNER_NOTE" in
        "Unsafe machine login owner directory"*) MACHINE_OWNER_STATUS_STATE=unsafe-directory ;;
        "Unsafe machine login owner record"*) MACHINE_OWNER_STATUS_STATE=unsafe-record ;;
        *) MACHINE_OWNER_STATUS_STATE=invalid-record ;;
      esac
      ;;
    *)
      MACHINE_OWNER_STATUS_STATE=assigned
      MACHINE_OWNER_STATUS_CALLER=secondary
      if machine_owner_matches "$(login_actor_uid 2>/dev/null)"; then
        MACHINE_OWNER_STATUS_CALLER=owner
      fi
      ;;
  esac
}

# Build the Reproduce install command arguments and text, updating show_install_status's locals
# through dynamic scope.
status_reproduce_args() {
  # The install command that makes the saved choices again: the arguments --update reruns with
  # (read-only preview, no sudo), plus the owner's preset user or --password-login, or --autologin when
  # this user's lightXDM autologin drop-in is active and keyring unlock is off,
  # --setup-shell <zsh|fish> when the shell hook state is managed (none when an install would add
  # the block that is missing), --setup-gpg <backend>
  # (plus --gpg-ssh when ssh support is on) when the GPG block is lightXDM-managed,
  # --autostart-delay <seconds> when ~/.config/lightxdm/autostart-delay holds a valid delay,
  # --crash-window <seconds> when ~/.config/lightxdm/crash-window holds a valid window,
  # and --session-journal on when ~/.config/lightxdm/session-journal is a regular, non-symlink
  # file (install.sh refuses symlinked or non-regular markers).
  local reproduce_output="" reproduce_arg reproduce_line reproduce_no_keyring=0
  if [[ "$choices_kind" == readable && -n "$de" ]] &&
    reproduce_output="$(
      (
        # shellcheck disable=SC2034  # read by saved_install_args in lib/choices.sh
        UPDATE_RESTORE_PAM="$pacnew_replaced"
        if [[ "$MACHINE_OWNER_STATUS_CALLER" == owner ]]; then
          saved_install_args 1
        else
          shared_login=0 saved_install_args 1
        fi
      ) 2>/dev/null
    )" && [[ -n "$reproduce_output" ]]; then
    mapfile -t reproduce_args <<<"$reproduce_output"
    for reproduce_arg in "${reproduce_args[@]}"; do
      [[ "$reproduce_arg" == --no-keyring ]] && reproduce_no_keyring=1
    done
    if [[ "$MACHINE_OWNER_STATUS_CALLER" == owner &&
      $'\n'"$autologin_out" == *$'\n'"preset user $real_user ("* ]]; then
      local preset_picture=""
      preset_picture="$(sed -n 's/^picture=\(arch\|tux\)$/\1/p' "${MACHINE_OWNER_FILE%/*}/tty1-login" 2>/dev/null)" || true
      reproduce_args+=(--password-login --picture "${preset_picture:-arch}")
      if [[ "$disk_pw_state" == on ]]; then
        reproduce_args+=(--disk-password on)
      fi
    elif [[ "$MACHINE_OWNER_STATUS_CALLER" == owner && "$(unusual_tty1_login)" == ?("Note: ExecStart is set in "*) ]]; then
      # Without it a new computer would get the picture.
      reproduce_args+=(--password-login)
    elif [[ $reproduce_no_keyring -eq 1 ]]; then
      while IFS= read -r reproduce_line || [[ -n "$reproduce_line" ]]; do
        if [[ "$reproduce_line" =~ ^enabled\ for\ ([^[:space:]]+)\ \((.*)\)$ && "${BASH_REMATCH[1]}" == "$real_user" ]]; then
          reproduce_args+=(--autologin)
          break
        fi
      done <<<"$autologin_out"
    fi
    if [[ "$SHELL_HOOK_STATUS_STATE" == "managed" && ( "$SHELL_HOOK_STATUS_KIND" == "zsh" || "$SHELL_HOOK_STATUS_KIND" == "fish" ) ]]; then
      reproduce_args+=(--setup-shell "$SHELL_HOOK_STATUS_KIND")
    elif [[ "$SHELL_HOOK_STATUS_STATE" == missing* && -n "$(missing_hook_option)" ]]; then
      reproduce_args+=(--setup-shell none)
    fi
    if [[ "$GPG_SETUP_STATUS_STATE" == "managed" && -n "$GPG_SETUP_STATUS_BACKEND" ]]; then
      reproduce_args+=(--setup-gpg "$GPG_SETUP_STATUS_BACKEND")
      if [[ "$GPG_SETUP_STATUS_SSH" == "true" ]]; then
        reproduce_args+=(--gpg-ssh)
      fi
    fi
    if [[ -n "$autostart_delay" && "$autostart_delay" != *[!0123456789]* ]]; then
      reproduce_args+=(--autostart-delay "$autostart_delay")
    fi
    if [[ -n "$crash_window_setting" && "$crash_window_setting" != *[!0123456789]* ]]; then
      reproduce_args+=(--crash-window "$crash_window_setting")
    fi
    if [[ $session_journal -eq 1 && -f "$HOME/.config/lightxdm/session-journal" && ! -L "$HOME/.config/lightxdm/session-journal" ]]; then
      reproduce_args+=(--session-journal on)
    fi
    printf -v reproduce_text ' %q' "${reproduce_args[@]}"
  fi
}

# Print the --status --json report, reading show_install_status's locals through dynamic scope.
status_print_json() {
  local no_pkg_json="null" autostart_json="false" journal_json="false" return_shell_json="false"
  local pacnew_json="false" pacnew_replaced_json="false"
  [[ "$no_packages" == 1 ]] && no_pkg_json="true"
  [[ "$no_packages" == 0 ]] && no_pkg_json="false"
  [[ $autostart_paused -eq 1 ]] && autostart_json="true"
  local kernel_skip_json="false"
  [[ $kernel_skip -eq 0 ]] || kernel_skip_json="true"
  [[ $session_journal -eq 1 ]] && journal_json="true"
  [[ $return_to_shell -eq 1 ]] && return_shell_json="true"
  local wrapper_json='"none"'
  [[ "$session_wrapper" != ignored ]] || wrapper_json='"ignored"'
  [[ "$session_wrapper" != usable ]] || wrapper_json="$(json_str "$HOME/.config/lightxdm/session-wrapper")"
  local delay_json="null"
  [[ "$autostart_delay" == ignored || -z "$autostart_delay" ]] || delay_json="$autostart_delay"
  # A skipped symlinked parent leaves the markers unknown, as the text says; a non-directory one holds none.
  [[ -n "$config_skipped_at" ]] && autostart_json="null" journal_json="null" return_shell_json="null" wrapper_json="null"
  [[ $pacnew_waiting -eq 1 ]] && pacnew_json="true"
  [[ $pacnew_replaced -eq 1 ]] && pacnew_replaced_json="true"

  local auto_state="unknown" auto_user="" auto_file="" auto_preset_user="" auto_line
  local auto_warnings=() auto_notes=()
  while IFS= read -r auto_line || [[ -n "$auto_line" ]]; do
    [[ -n "$auto_line" ]] || continue
    if [[ "$auto_line" =~ ^enabled\ for\ ([^[:space:]]+)\ \((.*)\)$ ]]; then
      auto_state="enabled"
      auto_user="${BASH_REMATCH[1]}"
      auto_file="${BASH_REMATCH[2]}"
    elif [[ "$auto_line" == disabled ]]; then
      auto_state="disabled"
    elif [[ "$auto_line" == "preset user "* ]]; then
      read -r _ _ auto_preset_user _ <<<"$auto_line"
    elif [[ "$auto_line" == Warning:\ * ]]; then
      auto_warnings+=("$auto_line")
    elif [[ "$auto_line" == Note:\ * ]]; then
      auto_notes+=("$auto_line")
    fi
  done <<<"$autologin_out"
  if [[ "$auto_state" == disabled ]]; then
    local note_item
    for note_item in "${auto_notes[@]}"; do
      if autologin_note_needs_root "$note_item"; then
        auto_state="unknown-needs-root"
        break
      fi
    done
  fi

  printf '{\n'
  printf '  "mode": "status",\n'
  printf '  "install_choices": {\n'
  json_printf '    "file": %s,\n' "$choices_file"
  json_printf '    "state": %s,\n' "$choices_kind"
  json_printf_or_null '    "de": %s,\n' "$de"
  printf '    "no_packages": %s,\n' "$no_pkg_json"
  if [[ ${#reproduce_args[@]} -gt 0 ]]; then
    printf '    "reproduce_args": ['
    local reproduce_idx
    for ((reproduce_idx = 0; reproduce_idx < ${#reproduce_args[@]}; reproduce_idx++)); do
      [[ $reproduce_idx -gt 0 ]] && printf ', '
      json_str "${reproduce_args[$reproduce_idx]}"
    done
    printf '],\n'
  else
    printf '    "reproduce_args": null,\n'
  fi
  if [[ $pending_present -eq 1 ]]; then
    local pending_update_json="null" pending_started_json="null"
    if [[ "$pending_update" == 1 ]]; then
      pending_update_json="true"
    elif [[ "$pending_update" == 0 ]]; then
      pending_update_json="false"
    fi
    [[ -z "$pending_started" ]] || pending_started_json="$pending_started"
    printf '    "pending": {"de": %s, "update": %s, "started": %s}\n' \
      "$(json_str_or_null "$pending_de")" "$pending_update_json" "$pending_started_json"
  else
    printf '    "pending": null\n'
  fi
  printf '  },\n'

  printf '  "session_template": {\n'
  json_printf_or_null '    "de": %s,\n' "$de"
  json_printf_or_null '    "source": %s,\n' "$template_source"
  json_printf_or_null '    "path": %s,\n' "$template"
  json_printf_or_null '    "dotfile": %s\n' "$session_dotfile"
  printf '  },\n'

  printf '  "tty1": {\n'
  json_printf '    "launcher_type": %s,\n' "$launcher_type"
  json_printf_or_null '    "launcher_path": %s,\n' "$launcher_path"
  printf '    "autostart_paused": %s,\n' "$autostart_json"
  printf '    "autostart_skipped_this_boot": %s,\n' "$kernel_skip_json"
  printf '    "session_journal": %s,\n' "$journal_json"
  printf '    "return_to_shell": %s,\n' "$return_shell_json"
  printf '    "session_wrapper": %s,\n' "$wrapper_json"
  printf '    "autostart_delay_seconds": %s,\n' "$delay_json"
  printf '    "recent_launch_attempts_30s": %d,\n' "$recent_count_30s"
  printf '    "launch_attempt_window_seconds": %d,\n' "$crash_window"
  printf '    "recent_launch_attempts": %d\n' "$recent_count"
  printf '  },\n'

  printf '  "shell_hook": {\n'
  json_printf_or_null '    "login_shell": %s,\n' "$SHELL_HOOK_STATUS_LOGIN_SHELL"
  json_printf '    "kind": %s,\n' "$SHELL_HOOK_STATUS_KIND"
  json_printf_or_null '    "path": %s,\n' "$SHELL_HOOK_STATUS_PATH"
  json_printf_or_null '    "display_path": %s,\n' "$SHELL_HOOK_STATUS_DISPLAY"
  json_printf '    "state": %s' "$SHELL_HOOK_STATUS_STATE"
  if [[ "$SHELL_HOOK_STATUS_STATE" == unseen-zdotdir ]]; then
    json_printf ',\n    "detail": %s' "$zdotdir_note"
  fi
  printf '\n'
  printf '  },\n'

  printf '  "dotfiles": [\n'
  local idx DOTFILE_STATUS_STATE="" DOTFILE_STATUS_SYMLINK_TARGET="" DOTFILE_STATUS_PENDING_UPDATE="" DOTFILE_STATUS_BACKUP=""
  for ((idx = 0; idx < ${#dotfile_targets[@]}; idx++)); do
    inspect_dotfile_status "${dotfile_targets[$idx]}" "${dotfile_sources[$idx]}"
    [[ $idx -gt 0 ]] && printf ',\n'
    printf '    {\n'
    json_printf '      "path": %s,\n' "${dotfile_targets[$idx]}"
    json_printf '      "state": %s,\n' "$DOTFILE_STATUS_STATE"
    json_printf_or_null '      "symlink_target": %s,\n' "$DOTFILE_STATUS_SYMLINK_TARGET"
    json_printf_or_null '      "pending_update": %s,\n' "$DOTFILE_STATUS_PENDING_UPDATE"
    json_printf_or_null '      "backup": %s\n' "$DOTFILE_STATUS_BACKUP"
    printf '    }'
  done
  printf '\n  ],\n'

  printf '  "pam": {\n'
  json_printf '    "login_file": %s,\n' "$LOGIN_FILE"
  json_printf '    "keyring_record_file": %s,\n' "$PAM_KEYRING_STATE"
  json_printf '    "keyring_record": %s,\n' "$pam_record_kind"
  if [[ "$pam_record_kind" == invalid ]]; then
    json_printf '    "keyring_record_raw": %s,\n' "$pam_record_raw"
  else
    printf '    "keyring_record_raw": null,\n'
  fi
  if [[ "$pam_record_kind" == not-regular ]]; then
    json_printf '    "keyring_record_detail": %s,\n' "$pam_record_state"
  fi
  json_printf '    "keyring_status": %s,\n' "$keyring_status_id"
  json_printf '    "gnome_session_type_file": %s,\n' "$GNOME_SESSION_TYPE_DEST"
  json_printf '    "gnome_session_type": %s,\n' "$gnome_status_id"
  printf '    "pacnew_waiting": %s,\n' "$pacnew_json"
  printf '    "pacnew_package_replaced": %s,\n' "$pacnew_replaced_json"
  json_printf '    "pre_pacnew_backup": {"path": %s, "state": %s, "kept_previous": ' \
    "${LOGIN_FILE}.lightxdm-pre-pacnew" "$pam_rollback_state"
  json_string_array "${pam_rollback_prev[@]}"
  printf '}\n'
  printf '  },\n'

  json_printf '  "getty_tty1_state": %s,\n' "$getty_state"

  printf '  "disabled_display_managers": {\n'
  json_printf '    "state_file": %s,\n' "$DM_STATE_FILE"
  json_printf '    "state": %s,\n' "$dm_mode"
  if [[ "$dm_mode" == not-regular ]]; then
    json_printf '    "detail": %s,\n' "$dm_invalid_note"
  fi
  printf '    "units": ['
  for ((idx = 0; idx < ${#dm_units[@]}; idx++)); do
    [[ $idx -gt 0 ]] && printf ', '
    json_printf '{"unit": %s, "state": %s}' "${dm_units[$idx]}" "${dm_unit_states[$idx]}"
  done
  printf '],\n'
  printf '    "invalid_unit": %s,\n' "$dm_invalid_json"
  json_printf_or_null '    "moved_unit": %s\n' "$dm_moved_unit"
  printf '  },\n'

  printf '  "autologin": {\n'
  json_printf '    "state": %s,\n' "$auto_state"
  json_printf_or_null '    "user": %s,\n' "$auto_user"
  json_printf_or_null '    "file": %s,\n' "$auto_file"
  json_printf_or_null '    "preset_user": %s,\n' "$auto_preset_user"
  printf '    "warnings": ['
  for ((idx = 0; idx < ${#auto_warnings[@]}; idx++)); do
    [[ $idx -gt 0 ]] && printf ', '
    json_str "${auto_warnings[$idx]}"
  done
  printf '],\n'
  printf '    "notes": ['
  for ((idx = 0; idx < ${#auto_notes[@]}; idx++)); do
    [[ $idx -gt 0 ]] && printf ', '
    json_str "${auto_notes[$idx]}"
  done
  printf ']\n'
  printf '  },\n'

  local disk_pw_hook_json="false"
  [[ $disk_pw_hook -eq 0 ]] || disk_pw_hook_json="true"
  printf '  "disk_password": {\n'
  json_printf '    "state": %s,\n' "$disk_pw_state"
  json_printf_or_null '    "last_boot": %s,\n' "$disk_pw_result"
  json_printf '    "result_file": %s,\n' "$DISK_PASSWORD_RESULT_FILE"
  printf '    "initramfs_hook": %s\n' "$disk_pw_hook_json"
  printf '  },\n'

  printf '  "gpg_setup": {\n'
  json_printf_or_null '    "path": %s,\n' "$GPG_SETUP_STATUS_PATH"
  json_printf_or_null '    "display_path": %s,\n' "$GPG_SETUP_STATUS_DISPLAY"
  json_printf '    "state": %s,\n' "$GPG_SETUP_STATUS_STATE"
  json_printf_or_null '    "pinentry_program": %s,\n' "$GPG_SETUP_STATUS_PINENTRY"
  printf '    "pinentry_executable": %s,\n' "$GPG_SETUP_STATUS_PINENTRY_OK"
  printf '    "ssh_support": %s\n' "$GPG_SETUP_STATUS_SSH"
  printf '  },\n'

  local owner_uid_json="null"
  [[ ! "$MACHINE_OWNER_UID" =~ ^[0-9]+$ ]] || owner_uid_json="$MACHINE_OWNER_UID"
  printf '  "machine_owner": {\n'
  json_printf '    "file": %s,\n' "$MACHINE_OWNER_FILE"
  json_printf '    "state": %s,\n' "$MACHINE_OWNER_STATUS_STATE"
  printf '    "uid": %s,\n' "$owner_uid_json"
  json_printf '    "caller": %s,\n' "$MACHINE_OWNER_STATUS_CALLER"
  json_printf '    "note": %s\n' "$OWNER_NOTE"
  printf '  }\n'
  printf '}\n'
}

# Print the --status prose report, reading show_install_status's locals through dynamic scope.
status_print_prose() {
  printf 'Install choices: %s (%s)\n' "$choices_state" "$choices_file"
  if [[ $pending_present -eq 1 ]]; then
    local pending_text="de=${pending_de:-unknown}"
    if [[ "$pending_update" == 1 ]]; then
      pending_text+=", --update"
    fi
    if [[ -n "$pending_started_text" ]]; then
      pending_text+=", started $pending_started_text"
    fi
    printf 'Unfinished install: %s (%s; see --doctor)\n' "$pending_text" "$pending_file"
  fi
  if [[ -n "$reproduce_text" ]]; then
    # Often for another machine, where the path of this checkout does not fit.
    printf 'Reproduce with: %s%s\n' "$(packaged_cmd install.sh || printf 'bash install.sh')" "$reproduce_text"
  fi
  [[ -z "$de" ]] || printf 'Session template: %s\n' "$template_text"
  printf 'TTY1 launcher: %s\n' "$launcher"
  if [[ $autostart_paused -eq 1 ]]; then
    printf 'TTY1 auto-start: paused (%s exists)\n' "$HOME/.config/lightxdm/no-autostart"
  elif [[ $kernel_skip -eq 1 ]]; then
    printf 'TTY1 auto-start: skipped for this boot (lightxdm.autostart=0 is on the kernel command line)\n'
  elif [[ -n "$config_skipped_at" ]]; then
    printf 'TTY1 auto-start: unknown (%s is not a real directory; lightXDM skips symlinks there)\n' "$config_skipped_at"
  else
    printf 'TTY1 auto-start: not paused\n'
  fi
  if [[ $session_journal -eq 1 ]]; then
    printf 'Session journal: enabled (%s exists)\n' "$HOME/.config/lightxdm/session-journal"
  elif [[ -n "$config_skipped_at" ]]; then
    printf 'Session journal: unknown (%s is not a real directory; lightXDM skips symlinks there)\n' "$config_skipped_at"
  else
    printf 'Session journal: disabled\n'
  fi
  if [[ $return_to_shell -eq 1 ]]; then
    printf 'Return to shell: enabled (%s exists; TTY1 keeps a shell after the desktop exits)\n' "$HOME/.config/lightxdm/return-to-shell"
  elif [[ -n "$config_skipped_at" ]]; then
    printf 'Return to shell: unknown (%s is not a real directory; lightXDM skips symlinks there)\n' "$config_skipped_at"
  fi
  if [[ -n "$config_skipped_at" ]]; then
    printf 'Session wrapper: unknown (%s is not a real directory; lightXDM skips symlinks there)\n' "$config_skipped_at"
  elif [[ "$session_wrapper" == usable ]]; then
    printf 'Session wrapper: %s\n' "$HOME/.config/lightxdm/session-wrapper"
  elif [[ "$session_wrapper" == ignored ]]; then
    printf 'Session wrapper: ignored (%s is not a regular executable file you own)\n' "$HOME/.config/lightxdm/session-wrapper"
  else
    printf 'Session wrapper: none\n'
  fi
  if [[ -n "$config_skipped_at" ]]; then
    printf 'Auto-start delay: unknown (%s is not a real directory; lightXDM skips symlinks there)\n' "$config_skipped_at"
  elif [[ "$autostart_delay" == ignored ]]; then
    printf 'Auto-start delay: ignored (%s is not a regular file whose first line is 1 to 30 seconds)\n' "$autostart_delay_file"
  elif [[ -n "$autostart_delay" ]]; then
    printf 'Auto-start delay: %s s (%s)\n' "$autostart_delay" "$autostart_delay_file"
  fi
  if [[ -n "$config_skipped_at" ]]; then
    printf 'Crash window: unknown (%s is not a real directory; lightXDM skips symlinks there)\n' "$config_skipped_at"
  elif [[ "$crash_window_setting" == ignored ]]; then
    printf 'Crash window: ignored (%s is not a regular file whose first line is 30 to 300 seconds; using 30s)\n' "$crash_window_file"
  elif [[ -n "$crash_window_setting" ]]; then
    printf 'Crash window: %s s (%s)\n' "$crash_window_setting" "$crash_window_file"
  fi
  if ((recent_count > 0)); then
    printf 'Recent TTY1 launch attempts (%ss): %s\n' "$crash_window" "$recent_count"
  fi
  printf 'Login shell: %s\n' "$SHELL_HOOK_STATUS_TEXT"
  printf 'GPG agent setup: %s\n' "$GPG_SETUP_STATUS_TEXT"
  printf 'Dotfiles:\n'
  local idx
  for ((idx = 0; idx < ${#dotfile_targets[@]}; idx++)); do
    dotfile_status_line "${dotfile_targets[$idx]}" "${dotfile_sources[$idx]}"
  done
  printf '%s\n' "$OWNER_NOTE"
  if [[ "$MACHINE_OWNER_STATUS_CALLER" == secondary ]]; then
    printf 'Shared login changes (PAM, display managers, TTY1 autologin) require the machine login owner (UID %s).\n' "$MACHINE_OWNER_UID"
  fi
  if [[ "$pam_record_kind" == not-regular ]]; then
    printf 'PAM keyring record: %s\n' "$pam_record_state"
  else
    printf 'PAM keyring record: %s (%s)\n' "$pam_record_state" "$PAM_KEYRING_STATE"
  fi
  printf 'PAM keyring (%s): %s\n' "$LOGIN_FILE" "$keyring_status"
  printf 'PAM GNOME session type: %s\n' "$gnome_status"
  if [[ $pacnew_waiting -eq 1 || $pacnew_replaced -eq 1 ]]; then
    local pacnew_update_cmd pacnew_de="$de" pacnew_backend="" pacnew_for=""
    [[ "$MACHINE_OWNER_STATUS_CALLER" != secondary ]] || printf -v pacnew_for 'for the machine login owner (UID %s): ' "$MACHINE_OWNER_UID"
    if [[ "$MACHINE_OWNER_STATUS_CALLER" != secondary &&
      ( -z "$de" || ( "$pending_update" == 0 && -n "$pending_de" && "$pending_de" != "$de" ) ) ]]; then
      # --update refuses here, so name the repair that --doctor names, for the unfinished desktop once --recover stops
      # for the saved one.
      if [[ -z "$de" ]] || ! (validate_repair_target_de --recover "$de") >/dev/null 2>&1; then
        pacnew_de="$pending_de"
      fi
      [[ "$pam_record_kind" != @(gnome|kwallet) || -n "$(keyring_off_opt)" ]] || pacnew_backend="$pam_record_kind"
      pacnew_update_cmd="$(script_cmd install.sh) $(pam_restore_hint "$pacnew_de" "$pacnew_backend")"
    else
      pacnew_update_cmd="$(script_cmd install.sh --update)"
    fi
    if [[ $pacnew_waiting -eq 1 && $pacnew_replaced -eq 1 ]]; then
      printf 'PAM pacnew: %s.pacnew waiting; %s looks package-replaced (%srun %s)\n' "$LOGIN_FILE" "$LOGIN_FILE" "$pacnew_for" "$pacnew_update_cmd"
    elif [[ $pacnew_replaced -eq 1 ]]; then
      printf 'PAM pacnew: %s looks package-replaced (%srun %s)\n' "$LOGIN_FILE" "$pacnew_for" "$pacnew_update_cmd"
    else
      local pacnew_de_arg=""
      [[ -n "$de" ]] || pacnew_de_arg=" --de ${pending_de:-<id>}"
      printf 'PAM pacnew: %s.pacnew waiting (%smerge carefully without dropping lightXDM PAM lines, or preview automatic takeover with: %s %s)\n' "$LOGIN_FILE" "$pacnew_for" "$(script_cmd install.sh)" "$(take_pacnew_preview_opts "$pacnew_de_arg")"
    fi
  fi
  local rollback_copy="${LOGIN_FILE}.lightxdm-pre-pacnew" rollback_dir="${LOGIN_FILE%/*}" rollback_prev
  [[ "$LOGIN_FILE" == */* ]] || rollback_dir=.
  case "$pam_rollback_state" in
    regular) printf 'PAM rollback copy: %s (kept by --pam-only --take-pacnew; once %s works, remove it with: sudo rm -- %q)\n' "$rollback_copy" "$LOGIN_FILE" "$rollback_copy" ;;
    symlink) printf 'PAM rollback copy: %s is a symlink; --take-pacnew refuses it (remove it with: sudo rm -- %q)\n' "$rollback_copy" "$rollback_copy" ;;
    not-regular) printf 'PAM rollback copy: %s is not a regular file; --take-pacnew refuses it (move it aside with: sudo %s)\n' "$rollback_copy" "$(move_aside_cmd "$rollback_copy" .lightxdm-moved)" ;;
    unknown-needs-root) printf 'PAM rollback copy: unknown (needs root to inspect %s)\n' "$rollback_dir" ;;
  esac
  for rollback_prev in "${pam_rollback_prev[@]}"; do
    printf 'PAM earlier rollback copy: %s (left by a failed --take-pacnew restore; compare it with %s, then remove it with: sudo rm -- %q)\n' "$rollback_prev" "$LOGIN_FILE" "$rollback_prev"
  done
  if [[ "$getty_state" == masked ]]; then
    printf 'getty@tty1.service: masked (unmask with: sudo systemctl unmask getty@tty1.service)\n'
  else
    printf 'getty@tty1.service: %s\n' "$getty_state"
  fi
  case "$dm_mode" in
    symlink-ignored) printf 'Disabled display managers: symlink ignored (%s)\n' "$DM_STATE_FILE" ;;
    recorded) printf 'Disabled display managers: %s%s\n' "${dm_list[*]}" "${dm_invalid_note:+; $dm_invalid_note}" ;;
    not-regular) printf 'Disabled display managers: %s\n' "$dm_invalid_note" ;;
    unknown-needs-root) printf 'Disabled display managers: unknown (needs root)\n' ;;
    none)
      if [[ -n "$dm_invalid_note" ]]; then
        printf 'Disabled display managers: invalid record (line %q: uninstall.sh refuses the file; edit or remove that line with sudo)\n' "$dm_invalid_unit"
      else
        printf 'Disabled display managers: none recorded\n'
      fi
      ;;
  esac
  # No mv here: only uninstall.sh can tell whether a re-enabled display manager takes display-manager.service's place.
  if [[ -n "$dm_moved_unit" ]]; then
    if [[ ! -e "$DISPLAY_MANAGER_LINK" && ! -L "$DISPLAY_MANAGER_LINK" ]]; then
      printf 'Display manager moved aside: %s (to use that display manager again, uninstall lightXDM; uninstall.sh prints the command that moves it back when no other display manager takes its place; to drop it instead: sudo rm -- %q)\n' "$dm_moved_unit" "$dm_moved_unit"
    else
      printf 'Display manager moved aside: %s (display-manager.service now exists, so do not move this one back over it; to drop it: sudo rm -- %q)\n' "$dm_moved_unit" "$dm_moved_unit"
    fi
  fi
  case "$disk_pw_state" in
    on)
      case "$disk_pw_result" in
        used) printf 'Disk password: on (last boot: used)\n' ;;
        other) printf 'Disk password: on (last boot: other — the passphrase typed last at the start was not the account password)\n' ;;
        none) printf 'Disk password: on (last boot: none — no disk passphrase arrived)\n' ;;
        *) printf 'Disk password: on (waits for a restart)\n' ;;
      esac
      ;;
    unknown-needs-root)
      printf 'Disk password: unknown (needs root)%s\n' "${disk_pw_result:+ (last boot: $disk_pw_result)}"
      ;;
    *)
      if [[ $disk_pw_hook -eq 1 ]]; then
        printf 'Disk password: off (initramfs hook present without PAM lines)%s\n' "${disk_pw_result:+ (last boot: $disk_pw_result)}"
      elif [[ -n "$disk_pw_result" ]]; then
        printf 'Disk password: off (last boot: %s)\n' "$disk_pw_result"
      else
        printf 'Disk password: off\n'
      fi
      ;;
  esac
  if [[ -n "$autologin_out" ]]; then
    printf 'TTY1 autologin: %s\n' "${autologin_out//$'\n'/$'\n  '}"
  else
    printf 'TTY1 autologin: unknown\n'
  fi
}

# Collect the reported dotfiles and their sources into show_install_status's arrays through dynamic scope.
status_collect_dotfiles() {
  if [[ -n "$session_dotfile" ]]; then
    dotfile_targets+=("$session_dotfile")
    dotfile_sources+=("$session_source")
    local other="$HOME/.wayland-session"
    [[ "$session_dotfile" != "$other" ]] || other="$HOME/.xinitrc"
    if [[ -e "$other.lightxdm.bak" || -L "$other.lightxdm.bak" ]]; then
      dotfile_targets+=("$other")
      dotfile_sources+=("")
    fi
  else
    if [[ -e "$HOME/.wayland-session" || -L "$HOME/.wayland-session" ]]; then
      dotfile_targets+=("$HOME/.wayland-session")
      dotfile_sources+=("")
    fi
    if [[ -e "$HOME/.xinitrc" || -L "$HOME/.xinitrc" || ! ( -e "$HOME/.wayland-session" || -L "$HOME/.wayland-session" ) ]]; then
      dotfile_targets+=("$HOME/.xinitrc")
      dotfile_sources+=("")
    fi
  fi
  dotfile_targets+=("$(gpg_helper_file "$de")")
  dotfile_sources+=("$SCRIPT_DIR/dotfiles/.gpg-agent-gnome")
  local gpg_entry
  if gpg_entry="$(gpg_autostart_file 2>/dev/null)"; then
    dotfile_targets+=("$gpg_entry")
    dotfile_sources+=("$SCRIPT_DIR/dotfiles/lightxdm-gpg-agent-tty.desktop")
  fi
}

# Resolve the saved desktop's session template into show_install_status's locals through dynamic scope.
status_collect_template() {
  if [[ -n "$de" ]]; then
    if template="$(xinitrc_template "$de" 2>/dev/null)"; then
      if [[ "$template" == "$HOME/.config/lightxdm/"* ]]; then
        template_source="user"
        template_text="$template (user template)"
      elif [[ -f "$template" ]]; then
        template_source="bundled"
        template_text="$template"
      else
        template_source="missing"
        template_text="missing ($template)"
      fi
      if [[ "${template##*/}" == .wayland-session-* ]]; then
        session_dotfile="$HOME/.wayland-session"
      else
        session_dotfile="$HOME/.xinitrc"
      fi
      [[ -f "$template" ]] && session_source="$template"
    else
      template=""
      template_source="error"
      template_text="error resolving template for $de (check ~/.config/lightxdm/)"
    fi
  fi
  return 0
}

# Collect tty1 getty, disabled display-manager and autologin state into show_install_status's locals through dynamic scope.
status_collect_boot() {
  getty_state="$(systemctl is-enabled getty@tty1.service 2>/dev/null || true)"
  [[ -n "$getty_state" ]] || getty_state="unknown"

  local dm_state_content="" dm_state_dir dm_unit dm_state
  set_parent_dir dm_state_dir "$DM_STATE_FILE"
  if [[ -L "$dm_state_dir" || -L "$DM_STATE_FILE" ]]; then
    dm_mode="symlink-ignored"
  elif dm_invalid_note="$(state_file_type_problem "$DM_STATE_FILE")"; then
    dm_mode="not-regular"
  elif [[ -f "$DM_STATE_FILE" && -r "$DM_STATE_FILE" ]]; then
    dm_state_content="$(cat -- "$DM_STATE_FILE")"
    # A line uninstall.sh refuses (the whole record with it) is named, as --doctor does, next to the valid units. The
    # unit can be empty (a line starting with a tab), so the helper's status decides, not the name.
    if dm_invalid_unit="$(first_invalid_dm_record_unit "$dm_state_content")"; then
      printf -v dm_invalid_note 'invalid record line %q: uninstall.sh refuses the file (edit or remove that line with sudo)' "$dm_invalid_unit"
      dm_invalid_json="$(json_str "$dm_invalid_unit")"
    fi
    while IFS= read -r dm_unit || [[ -n "$dm_unit" ]]; do
      [[ -n "$dm_unit" ]] || continue
      dm_state="$(systemctl is-enabled "$dm_unit" 2>/dev/null || true)"
      dm_units+=("$dm_unit")
      dm_unit_states+=("${dm_state:-unknown}")
      if [[ "$dm_state" == enabled ]]; then
        dm_list+=("$dm_unit (re-enabled)")
      elif [[ -n "$dm_state" ]]; then
        dm_list+=("$dm_unit ($dm_state)")
      else
        dm_list+=("$dm_unit")
      fi
    done < <(recorded_dm_units "$dm_state_content")
    if [[ ${#dm_units[@]} -gt 0 ]]; then
      dm_mode="recorded"
    fi
  elif pam_path_needs_sudo "$DM_STATE_FILE" 1; then
    dm_mode="unknown-needs-root"
  fi
  # The display-manager.service install.sh's remedies move aside; an empty one is no unit.
  if [[ -f "$DISPLAY_MANAGER_LINK.lightxdm-moved" && -s "$DISPLAY_MANAGER_LINK.lightxdm-moved" ]]; then
    dm_moved_unit="$DISPLAY_MANAGER_LINK.lightxdm-moved"
  fi

  autologin_out="$(env OVERRIDE_DIR="$AUTOLOGIN_DROPIN_DIR" LOGIN_FILE="$LOGIN_FILE" bash "$SCRIPT_DIR/enable-autologin.sh" --status 2>&1 || true)"
}

# Collect the tty1 launcher, ~/.config/lightxdm markers and recent launch attempts into show_install_status's locals through dynamic scope.
status_collect_tty1() {
  if [[ -f "$HOME/.wayland-session" && -x "$HOME/.wayland-session" ]]; then
    launcher_type="wayland"
    launcher_path="$HOME/.wayland-session"
    launcher="$HOME/.wayland-session (Wayland)"
  elif session_command_exists startx; then
    launcher_type="x11"
    launcher_path="$HOME/.xinitrc"
    launcher="startx ($HOME/.xinitrc)"
  fi

  # The markers share the ~/.config/lightxdm parents. A symlinked parent (rc 1) is skipped, so their
  # state is unknown; a non-directory parent (rc 2) means no marker can exist.
  local config_parent_rc=0
  home_target_parent_is_safe "$HOME/.config/lightxdm/no-autostart" || config_parent_rc=$?
  if [[ $config_parent_rc -eq 1 ]]; then
    config_skipped_at="$PATH_ISSUE_AT"
  elif [[ $config_parent_rc -eq 0 ]]; then
    # -e, as the shipped login gates test: a dangling or looping marker link pauses nothing and enables no journal.
    if [[ -e "$HOME/.config/lightxdm/no-autostart" ]]; then
      autostart_paused=1
    fi
    if [[ -e "$HOME/.config/lightxdm/session-journal" ]]; then
      session_journal=1
    fi
    if [[ -e "$HOME/.config/lightxdm/return-to-shell" ]]; then
      return_to_shell=1
    fi
    session_wrapper="$(session_wrapper_state)"
    # The login guard waits this many seconds for a key only for a regular, non-symlink file whose first line is 1-30.
    autostart_delay="$(autostart_delay_state)"
    [[ "$autostart_delay" != none ]] || autostart_delay=""
    crash_window_setting="$(crash_window_state)"
    [[ "$crash_window_setting" != none ]] || crash_window_setting=""
  fi

  crash_window="$(crash_window_seconds)"
  recent_count_30s="$(recent_launch_attempts_count 30)"
  if [[ "$crash_window" == 30 ]]; then
    recent_count="$recent_count_30s"
  else
    recent_count="$(recent_launch_attempts_count "$crash_window")"
  fi
  # The login hooks skip every launch while this boot's kernel command line holds lightxdm.autostart=0.
  ! kernel_autostart_skipped || kernel_skip=1
}

# Collect the saved install choices and the unfinished-install marker into show_install_status's locals through dynamic scope.
status_collect_choices() {
  local choices_parent_rc=0
  # shellcheck disable=SC2034  # scoped for read_install_choices in lib/choices.sh
  local SAVED_CHOICES_DE="" SAVED_CHOICES_NO_PACKAGES="" SAVED_CHOICES_PACKAGES="" SAVED_CHOICES_KEYRING="" SAVED_CHOICES_NO_KEYRING="" \
    SAVED_CHOICES_GNOME_SESSION_TYPE=""
  choices_file="$(install_choices_file)"
  state_path_is_safe "$choices_file" || choices_parent_rc=$?
  if read_install_choices "$choices_file"; then
    choices_kind="readable"
    de="$SAVED_CHOICES_DE"
    no_packages="$SAVED_CHOICES_NO_PACKAGES"
    if [[ -n "$de" ]]; then
      choices_state="de=$de"
      if [[ "$no_packages" == 1 ]]; then
        choices_state+=", --no-packages"
      elif [[ "$no_packages" == 0 ]]; then
        choices_state+=", packages recorded"
      fi
    else
      choices_state="readable, no desktop recorded"
      # Every reader stops on a state directory lightXDM cannot write, so it is named, as --doctor does.
      check_dotfile_dir_writable "$choices_file" 2>/dev/null || choices_state+="; $PATH_ISSUE_AT cannot be written"
    fi
  elif [[ $choices_parent_rc -eq 1 || -L "$choices_file" ]]; then
    choices_kind="symlink-ignored"
    # The row ends with the file, so only a symlinked directory above it is named here; when install-choices itself
    # is the link, a state directory lightXDM cannot write is named after it.
    choices_state="symlink ignored${PATH_ISSUE_AT:+: $PATH_ISSUE_AT is a symlink}"
    [[ $choices_parent_rc -eq 1 ]] || check_dotfile_dir_writable "$choices_file" 2>/dev/null ||
      choices_state+="; $PATH_ISSUE_AT cannot be written"
  elif [[ $choices_parent_rc -eq 2 ]]; then
    choices_kind="unreadable"
    choices_state="unsafe state path: $PATH_ISSUE_AT is not a directory"
  elif [[ -e "$choices_file" ]]; then
    choices_kind="unreadable"
    choices_state="unreadable"
  elif ! check_dotfile_dir_writable "$choices_file" search 2>/dev/null; then
    choices_kind="unreadable"
    choices_state="unsafe state path: $PATH_ISSUE_AT cannot be searched"
    [[ -d "$PATH_ISSUE_AT" ]] || choices_state="unsafe state path: $PATH_ISSUE_AT is not a directory"
  elif [[ -d "${HOME:-}" || "$choices_file" != "${HOME:-}"/* ]] && ! check_dotfile_dir_writable "$choices_file" 2>/dev/null; then
    # Where --update and the other readers stop: an install could not save the choices there either (as --doctor
    # words it, not for a parent of a home that is no directory).
    choices_state="not recorded; $PATH_ISSUE_AT cannot be written"
  fi

  # shellcheck disable=SC2034  # scoped for read_install_pending in lib/choices.sh
  local INSTALL_PENDING_DE="" INSTALL_PENDING_UPDATE="" INSTALL_PENDING_STARTED=""
  pending_file="$(install_pending_file)"
  if read_install_pending "$pending_file"; then
    pending_present=1
    pending_de="$INSTALL_PENDING_DE"
    pending_update="$INSTALL_PENDING_UPDATE"
    if [[ -n "$INSTALL_PENDING_STARTED" ]]; then
      pending_started="${INSTALL_PENDING_STARTED#"${INSTALL_PENDING_STARTED%%[!0]*}"}"
      [[ -n "$pending_started" ]] || pending_started="0"
      if ! printf -v pending_started_text '%(%F %R)T' "$pending_started" 2>/dev/null; then
        pending_started=""
        pending_started_text=""
      fi
    fi
  fi
}

# Collect the PAM keyring record, login PAM, GNOME session-type and .pacnew state into show_install_status's locals through dynamic scope.
status_collect_pam() {
  local pam_record="" pam_record_dir login_content=""
  set_parent_dir pam_record_dir "$PAM_KEYRING_STATE"
  if pam_record="$(read_pam_state_file "$PAM_KEYRING_STATE" 1 2>/dev/null)"; then
    case "$pam_record" in
      gnome | kwallet)
        pam_record_kind="$pam_record"
        pam_record_state="$pam_record"
        ;;
      *)
        pam_record_kind="invalid"
        pam_record_raw="$pam_record"
        pam_record_state="invalid (${pam_record:-empty})"
        ;;
    esac
  elif [[ -L "$pam_record_dir" || -L "$PAM_KEYRING_STATE" ]]; then
    pam_record_kind="symlink-ignored"
    pam_record_state="symlink ignored"
  elif pam_record_state="$(state_file_type_problem "$PAM_KEYRING_STATE")"; then
    pam_record_kind="not-regular"
  elif pam_path_needs_sudo "$PAM_KEYRING_STATE" 1; then
    pam_record_kind="unknown-needs-root"
    pam_record_state="unknown (needs root)"
  else
    pam_record_state="none"
  fi

  local LOGIN_PATH_STATE="" LOGIN_PATH_REASON=""
  inspect_login_pam_path 1
  if [[ "$LOGIN_PATH_STATE" == "ok" ]] && login_content="$(read_pam_file "$LOGIN_FILE" 1 2>/dev/null)"; then
    local missing_gnome missing_kwallet has_gnome_line=0 has_kwallet_line=0
    missing_gnome="$(pam_lines_to_add "pam_gnome_keyring.so" "$PAM_GNOME_KEYRING_AUTH" "$PAM_GNOME_KEYRING_SESSION" "" 1 || true)"
    missing_kwallet="$(pam_lines_to_add "pam_kwallet5.so" "$PAM_KWALLET_AUTH" "$PAM_KWALLET_SESSION" "" 1 || true)"
    pam_has_keyring_rule pam_gnome_keyring.so <<<"$login_content" && has_gnome_line=1
    pam_has_keyring_rule pam_kwallet5.so <<<"$login_content" && has_kwallet_line=1
    if [[ -z "$missing_gnome" && -z "$missing_kwallet" ]]; then
      keyring_status_id="configured-both"
      keyring_status="configured (gnome and kwallet)"
    elif [[ -z "$missing_gnome" ]]; then
      keyring_status_id="configured-gnome"
      keyring_status="configured (gnome)"
    elif [[ -z "$missing_kwallet" ]]; then
      keyring_status_id="configured-kwallet"
      keyring_status="configured (kwallet)"
    elif [[ $has_gnome_line -eq 1 || $has_kwallet_line -eq 1 ]]; then
      keyring_status_id="partial"
      keyring_status="partial (missing auth or session line)"
    fi

    local GNOME_PAM_STATUS_ID="" GNOME_PAM_STATUS_MSG="" GNOME_PAM_REQUIRED=0 gnome_transfer=""
    inspect_gnome_pam_status "$login_content" "$real_user" "$de"
    gnome_status_id="$GNOME_PAM_STATUS_ID"
    gnome_status="$GNOME_PAM_STATUS_MSG"
    case "$GNOME_PAM_REQUIRED:$GNOME_PAM_STATUS_ID" in
      1:not-configured | 1:file-without-block | 1:unknown-needs-root)
        gnome_transfer="$(gnome_pam_transfer_steps "$real_user" "$de")"
        gnome_status+="${gnome_transfer:+ — $gnome_transfer}"
        ;;
    esac
  elif [[ "$LOGIN_PATH_STATE" == "missing" ]]; then
    keyring_status_id="missing-login-file"
    keyring_status="missing"
    gnome_status_id="missing-login-file"
    gnome_status="missing ($LOGIN_FILE)"
  elif [[ "$LOGIN_PATH_STATE" == "invalid" ]]; then
    keyring_status_id="invalid-login-file"
    keyring_status="invalid ($LOGIN_PATH_REASON)"
    gnome_status_id="invalid-login-file"
    gnome_status="invalid ($LOGIN_PATH_REASON)"
  else
    keyring_status_id="unknown-needs-root"
    keyring_status="unknown (needs root)"
    gnome_status_id="unknown-needs-root"
    gnome_status="unknown (needs root)"
  fi

  if [[ -e "${LOGIN_FILE}.pacnew" || -L "${LOGIN_FILE}.pacnew" ]]; then
    pacnew_waiting=1
  fi
  # As --update decides (start_update_run): pacman's log can rule out a merge. Even with --no-keyring,
  # a merge can have removed GNOME's session block.
  if [[ ( ( "$pam_record_kind" == gnome || "$pam_record_kind" == kwallet ) && "$keyring_status_id" == none &&
    -z "$(keyring_off_opt)" ) ||
    "${GNOME_PAM_REQUIRED:-0}:$gnome_status_id" == 1:@(not-configured|file-without-block) ||
    $pacnew_waiting -eq 1 ]] && login_file_replaced_by_package 1 && { login_pacnew_logged 1 || [[ $? -ne 1 ]]; }; then
    pacnew_replaced=1
  fi
  pam_rollback_state="$(pacnew_rollback_copy_state)"
  mapfile -t pam_rollback_prev < <(pacnew_rollback_prev_copies)
  disk_pw_state="$(disk_password_state)"
  disk_pw_result="$(disk_password_result_word 2>/dev/null || true)"
  if disk_password_hook_present; then
    disk_pw_hook=1
  fi
}

# Report the current lightXDM installation state without modifying files or invoking sudo.
show_install_status() {
  local LC_ALL=C json_mode=0
  [[ "${1:-}" == "--json" ]] && json_mode=1

  local real_user
  real_user="$(desktop_user)" || real_user=""
  local SHELL_HOOK_STATUS_LOGIN_SHELL="" SHELL_HOOK_STATUS_KIND="" SHELL_HOOK_STATUS_PATH=""
  local SHELL_HOOK_STATUS_DISPLAY="" SHELL_HOOK_STATUS_STATE="" SHELL_HOOK_STATUS_TEXT=""
  inspect_shell_hook_status "$real_user"
  local zdotdir_note=""
  # In a home that is refused as a link, --setup-shell would refuse too.
  if [[ "$SHELL_HOOK_STATUS_KIND" == zsh && "$SHELL_HOOK_STATUS_STATE" != refused-symlink-dir ]] &&
    zdotdir_note="$(unseen_zdotdir_note)"; then
    SHELL_HOOK_STATUS_STATE="unseen-zdotdir"
    SHELL_HOOK_STATUS_TEXT="$SHELL_HOOK_STATUS_LOGIN_SHELL — $zdotdir_note"
  fi

  local GPG_SETUP_STATUS_PATH="" GPG_SETUP_STATUS_DISPLAY="" GPG_SETUP_STATUS_STATE=""
  local GPG_SETUP_STATUS_PINENTRY="" GPG_SETUP_STATUS_PINENTRY_OK="null" GPG_SETUP_STATUS_SSH="null"
  # shellcheck disable=SC2034  # scoped for inspect_gpg_setup_status (PIN_OUTSIDE/PIN_OUTSIDE_OK read by doctor)
  local GPG_SETUP_STATUS_TEXT="" GPG_SETUP_STATUS_BACKEND="" GPG_SETUP_STATUS_PIN_OUTSIDE=0 GPG_SETUP_STATUS_PIN_OVERRIDDEN=0
  # shellcheck disable=SC2034  # scoped for inspect_gpg_setup_status (PIN_OUTSIDE_OK read by doctor)
  local GPG_SETUP_STATUS_PIN_BARE=0 GPG_SETUP_STATUS_PIN_OUTSIDE_OK=0 GPG_SETUP_STATUS_SSH_BAD=0
  inspect_gpg_setup_status

  local choices_file de="" no_packages="" choices_kind="not-recorded" choices_state="not recorded"
  local pending_file pending_present=0 pending_de="" pending_update="" pending_started="" pending_started_text=""
  status_collect_choices

  local template="" template_source="" template_text="" session_dotfile="" session_source=""
  status_collect_template

  local launcher_type="none" launcher_path="" launcher="none (~/.wayland-session not executable and startx not on PATH)"
  local autostart_paused=0 session_journal=0 return_to_shell=0 session_wrapper=none config_skipped_at=""
  local autostart_delay_file="$HOME/.config/lightxdm/autostart-delay" autostart_delay=""
  local crash_window_file="$HOME/.config/lightxdm/crash-window" crash_window_setting=""
  local crash_window=30 recent_count_30s=0 recent_count=0 kernel_skip=0
  status_collect_tty1

  local dotfile_targets=("$HOME/.bash_profile")
  local dotfile_sources=("$SCRIPT_DIR/dotfiles/.bash_profile")
  status_collect_dotfiles

  local MACHINE_OWNER_UID="" OWNER_NOTE="" MACHINE_OWNER_STATUS_STATE="" MACHINE_OWNER_STATUS_CALLER=""
  inspect_machine_owner_status

  local pam_record_kind="none" pam_record_raw="" pam_record_state="none"
  local keyring_status_id="none" keyring_status="none"
  local gnome_status_id="not-configured" gnome_status="not configured"
  local pacnew_waiting=0 pacnew_replaced=0 pam_rollback_state=absent dm_moved_unit=""
  local pam_rollback_prev=()
  local disk_pw_state="off" disk_pw_result="" disk_pw_hook=0
  status_collect_pam

  local getty_state
  local dm_mode="none" dm_units=() dm_unit_states=() dm_list=()
  local dm_invalid_unit dm_invalid_note="" dm_invalid_json="null"
  local autologin_out
  status_collect_boot

  local reproduce_text=""
  local reproduce_args=()
  status_reproduce_args

  if [[ $json_mode -eq 1 ]]; then
    status_print_json
    return 0
  fi

  status_print_prose
}
