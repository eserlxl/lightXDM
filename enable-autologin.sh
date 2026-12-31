#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2025-2026 Eser KUBALI
# SPDX-License-Identifier: GPL-3.0-or-later
# enable-autologin.sh: Turn TTY1 autologin, or a login that asks only for one user's password, on or off with a systemd override
set -e

SCRIPT_DIR="$(CDPATH='' cd -- "$(dirname -- "${BASH_SOURCE[0]}")" 2>/dev/null && pwd)"
# Every shell started below would complain about a working directory that is gone, and bash has no full path there. In the
# empty folder of Arch's filesystem package a relative name finds nothing either.
pwd -P >/dev/null 2>&1 || { SCRIPT_DIR="$(cd "$SCRIPT_DIR" && env pwd -P)" && cd /var/empty; } 2>/dev/null
# shellcheck source=lib/common.sh
. "$SCRIPT_DIR/lib/common.sh"
# shellcheck source=lib/disk-initramfs.sh
. "$SCRIPT_DIR/lib/disk-initramfs.sh"
# shellcheck source=lib/disk-password.sh
. "$SCRIPT_DIR/lib/disk-password.sh"
OVERRIDE_DIR="${OVERRIDE_DIR:-/etc/systemd/system/getty@tty1.service.d}"
OVERRIDE_FILE="$OVERRIDE_DIR/lightxdm-autologin.conf"
PROMPT_OVERRIDE_FILE="$OVERRIDE_DIR/10-lightxdm-prompt.conf"
LEGACY_OVERRIDE_FILE="$OVERRIDE_DIR/override.conf"
LOGIN_FILE="${LOGIN_FILE:-/etc/pam.d/login}"
# The start script of --preset-user, which draws the picture, and the user's own picture, which goes before it
TTY1_LOGIN="${MACHINE_OWNER_FILE%/*}/tty1-login"
ISSUE_FILE="${MACHINE_OWNER_FILE%/*}/tty1.issue"
# The tty1.issue that v1.4.0 wrote, with ACCOUNT for the user name
OLD_ISSUE_SHA256=bfc3b68305125226f327a9f6dac0238f00b00100cbfa43e545940e7895f988e5

show_help() {
  local cmd
  cmd="$(packaged_cmd enable-autologin.sh || printf 'bash %s' "$0")"
  cat <<EOF
Usage: $cmd <username> | --preset-user <username> [--picture <tux|arch>] | --disable [--require-password] | --status [--json] | -h | --help

Turn passwordless TTY1 autologin, or a TTY1 login that asks only for the password, on or off
(changes apply at the next login or reboot).
Run changes from the machine login owner's account. Both can target that account.
A change asks for the sudo password in a terminal. Anywhere else, start it with sudo.
The script saves an edited drop-in as lightxdm-autologin.conf.lightxdm-edited before replacing or removing it.
  <username>  log <username> in on TTY1 without a password
  --preset-user <username>  show a picture on TTY1 and ask only for the password of <username>
                            save an edited start script as /etc/lightxdm/tty1-login.lightxdm-edited before replacing it
  --picture <tux|arch>  with --preset-user, show the Arch Linux logo (default) or Tux
  --disable   remove lightXDM's drop-in, so that TTY1 asks for the user name and the password
  --require-password  with --disable, verify the TTY1 login command that systemd has loaded, or, before the
                      first boot, the one in the unit files on the disk
  --status    show whether autologin or a preset user is enabled; read-only, no sudo needed
  --json      with --status, print the read-only status as structured JSON on stdout
  -h, --help  show this help
EOF
  exit 0
}

inspect_login_keyring() {
  LOGIN_KEYRING_STATE="false"
  LOGIN_KEYRING_NOTE=""
  LOGIN_KEYRING_WARNING=""
  if [[ -f "$LOGIN_FILE" ]]; then
    if [[ ! -r "$LOGIN_FILE" ]]; then
      LOGIN_KEYRING_STATE="null"
      LOGIN_KEYRING_NOTE="Note: cannot read $LOGIN_FILE; for an exact result, run: sudo $(script_cmd enable-autologin.sh) --status"
      return 0
    fi
    if pam_has_keyring_rule <"$LOGIN_FILE"; then
      LOGIN_KEYRING_STATE="true"
      LOGIN_KEYRING_WARNING="Warning: PAM keyring unlock is configured in $LOGIN_FILE; the keyring will not unlock automatically with autologin and will ask for its password in the desktop, unless its password is empty. To remove the keyring lines lightXDM added, run '$(script_cmd uninstall.sh) --keyring-only'."
    fi
  elif [[ ! -e "$LOGIN_FILE" ]]; then
    local resolved probe
    resolved="$(readlink -m -- "$LOGIN_FILE" 2>/dev/null || printf '%s\n' "$LOGIN_FILE")"
    set_parent_dir probe "$resolved"
    while [[ "$probe" != "/" && "$probe" != "." && ! -e "$probe" && ! -L "$probe" ]]; do
      set_parent_dir probe "$probe"
    done
    if [[ -d "$probe" && ! -x "$probe" ]]; then
      LOGIN_KEYRING_STATE="null"
      LOGIN_KEYRING_NOTE="Note: cannot read $LOGIN_FILE; for an exact result, run: sudo $(script_cmd enable-autologin.sh) --status"
    fi
  fi
}

warn_keyring_unlock() {
  local LOGIN_KEYRING_STATE="" LOGIN_KEYRING_NOTE="" LOGIN_KEYRING_WARNING=""
  inspect_login_keyring
  if [[ -n "$LOGIN_KEYRING_NOTE" ]]; then
    echo "$LOGIN_KEYRING_NOTE" >&2
  elif [[ -n "$LOGIN_KEYRING_WARNING" ]]; then
    echo "$LOGIN_KEYRING_WARNING"
  fi
}

# Before the first boot no unit is loaded. Say what systemctl show would say about TTY1, from the units on the disk:
# a file in /etc hides one with the same name below /usr, and the drop-ins count in the order of their names.
# With --source only name the file that sets the command.
show_tty1_unit_on_disk() {
  local unit dir file
  local -a unit_dirs=() dropins=("$OVERRIDE_DIR"/*.conf)
  IFS=: read -r -a unit_dirs <<<"${SYSTEMD_UNIT_DIRS:-/etc/systemd/system:/run/systemd/system:/usr/local/lib/systemd/system:/usr/lib/systemd/system}"
  # /run is not on the disk. In a chroot it is that of the installation medium.
  for dir in "${!unit_dirs[@]}"; do
    [[ "${unit_dirs[dir]}" != "${SYSTEMD_RUN_DIR:-/run/systemd/system}" ]] || unset "unit_dirs[dir]"
  done
  for unit in "${unit_dirs[@]/%//getty@tty1.service}" "${unit_dirs[@]/%//getty@.service}"; do
    [[ ! -e "$unit" && ! -L "$unit" ]] || break
  done
  # An empty unit file, or a link to /dev/null, masks the unit.
  [[ -s "$unit" ]] || return 1
  for dir in "${unit_dirs[@]}"; do dropins+=("$dir"/getty@{tty1,}.service.d/*.conf); done
  for dir in "${unit_dirs[@]}"; do dropins+=("$dir"/service.d/*.conf); done
  mapfile -t dropins < <(
    for file in "${dropins[@]}"; do
      [[ ! -e "$file" ]] || printf '%s\t%s\n' "${file##*/}" "$file"
    done | LC_ALL=C sort -t $'\t' -k1,1 -u | cut -f2-
  )
  [[ "${1:-}" == --source ]] || printf 'LoadState=loaded\nFragmentPath=%s\nDropInPaths=%s\n' "$unit" "${dropins[*]}"
  # A backslash continues a line, a comment line inside it notwithstanding.
  awk -v mode="${1:-}" '
    function take() {
      sub(/^[[:space:]]+/, "", text)
      if (text ~ /^\[/) service = (text ~ /^\[Service\][[:space:]]*$/)
      else if (service && sub(/^ExecStart[[:space:]]*=[[:space:]]*/, "", text)) {
        if (text == "") count = 0
        else { start[++count] = text; source = file }
      }
      text = ""
    }
    FNR == 1 { take(); service = 0; file = FILENAME }
    /^[[:space:]]*[#;]/ { next }
    { text = text $0 }
    /(^|[^\\])(\\\\)*\\$/ { sub(/\\$/, " ", text); next }
    { take() }
    END {
      take()
      if (mode == "--source") { print source; exit }
      for (i = 1; i <= count; i++) {
        $0 = start[i]
        sub(/^-/, ""); gsub(/["\047]/, ""); gsub(/\\\\/, "\\"); gsub(/%[iI]/, "tty1"); $1 = $1
        print "ExecStart={ path=" $1 " ; argv[]=" $0 " ; ignore_errors=yes ; pid=0 }"
      }
    }
  ' "$unit" "${dropins[@]}"
}

# Check the TTY1 login command that systemd has loaded or will load: no argument expects a password login, <user> autologin,
# and --preset <user> a login that asks only for the password of <user>.
verify_tty1_login() {
  local want_user="${1:-}" want_preset="" preset_user="" start_script="" preset_args_re
  if [[ "$want_user" == --preset ]]; then
    want_preset="$2" want_user=""
  fi
  local unit=getty@tty1.service properties line name value load_state="" fragment="" dropins query_ok=1 LC_ALL=C
  local -a starts=()
  if system_is_offline; then
    properties="$(show_tty1_unit_on_disk)" || query_ok=0
  else
    properties="$(systemctl show --all --property=LoadState,FragmentPath,DropInPaths,ExecStart "$unit")" || query_ok=0
  fi
  while IFS= read -r line; do
    if [[ "$line" != *=* ]]; then
      query_ok=0
      continue
    fi
    name="${line%%=*}"
    value="${line#*=}"
    case "$name" in
      LoadState) load_state="$value" ;;
      FragmentPath) fragment="$value" ;;
      DropInPaths) dropins="$value" ;;
      ExecStart) starts+=("$value") ;;
      *) query_ok=0 ;;
    esac
  done <<<"$properties"

  # systemctl show joins argv with spaces, including older getty templates' -o argument.
  # Confirm a direct console agetty with ordinary login arguments. A wrapper or custom
  # login program can bypass the password prompt without using --autologin, or request
  # a password or another account despite --autologin.
  # The getty unit of systemd 263 names agetty without its folder; systemd looks it up in /usr/local/bin and /usr/bin.
  local exec_re='^\{ path=(/usr/s?bin/|/s?bin/)?agetty ; argv\[\]=[^ ;]+ ([^;]+) ; ignore_errors=(yes|no) ; [^{}]* \}$'
  local pw_option='(--(noclear|noreset|noissue|keep-baud)|-o (-p )?-- \\u)'
  local auto_option='(--(noclear|noreset|noissue|keep-baud)|-o ((-p )?-f|-f -p) -- \\u)'
  local auto_flag='(--autologin[ =]|-a )([^-[:space:]][^[:space:]]*)'
  # shellcheck disable=SC2016  # the term pattern matches a literal $TERM or ${TERM} argument
  local speed='[0-9]+(,[0-9]+)*' term='(\$TERM|\$\{TERM\}|[[:alnum:]][[:alnum:]_.+-]*)'
  # agetty hands the preset name to login, which asks for the password. A -f there would skip it, and so could a
  # variable: systemd prints its name and splits its value into arguments.
  # The only other login program accepted is lightXDM's own start script, and only while agetty can run it.
  if [[ -f "$TTY1_LOGIN" && ! -L "$TTY1_LOGIN" && -x "$TTY1_LOGIN" ]]; then
    start_script="|login-program ${TTY1_LOGIN//./\\.}"
  fi
  local preset_option="--(skip-login|noclear|noreset|noissue|keep-baud|issue-file[ =][^-\$[:space:]][^\$[:space:]]*$start_script)"
  local port='(-|tty1|%I)' pw_args_re auto_args_re args="" effective_user="" is_password=0
  pw_args_re="^($pw_option )*(($speed )?$port|$port $speed)( $term)?$"
  auto_args_re="^($auto_option )*$auto_flag ($auto_option )*(($speed )?$port|$port $speed)( $term)?$"
  preset_args_re="^($preset_option )*-o (-p )?-- ([^-\$[:space:]\\\\][^\$[:space:]]*) ($preset_option )*(($speed )?$port|$port $speed)( $term)?$"
  if [[ $query_ok -eq 1 && "$load_state" == loaded && -v dropins && ${#starts[@]} -eq 1 && ${starts[0]} =~ $exec_re ]]; then
    args="${BASH_REMATCH[2]}"
    # No option value may start with a dash there, so the word is the option itself and not part of a path or a name.
    if [[ " $args" == *" --skip-login "* && "$args" =~ $preset_args_re ]]; then
      preset_user="${BASH_REMATCH[4]}"
    fi
    if [[ -n "$want_preset" ]]; then
      [[ "$preset_user" != "$want_preset" ]] || return 0
    elif [[ -z "$want_user" ]]; then
      if [[ "$args" =~ $pw_args_re ]]; then
        return 0
      elif [[ -n "$preset_user" ]]; then
        echo "Note: $unit asks only for the password of $preset_user." >&2
        return 0
      fi
    elif [[ "$args" =~ $auto_args_re && "ExecStart= $args" =~ $AUTOLOGIN_EXEC_RE ]]; then
      effective_user="${BASH_REMATCH[3]}"
      if [[ "$effective_user" == "$want_user" ]]; then
        return 0
      fi
    elif [[ "$args" =~ $pw_args_re || -n "$preset_user" ]]; then
      is_password=1
    fi
  fi

  if [[ -n "$want_preset" ]]; then
    if [[ $query_ok -ne 1 ]]; then
      echo "Error: Cannot verify the TTY1 login of $want_preset because systemctl could not inspect $unit." >&2
    elif [[ -n "$preset_user" ]]; then
      echo "Error: The effective ExecStart of $unit asks for the password of $preset_user instead of $want_preset." >&2
    else
      echo "Error: The effective ExecStart of $unit does not ask only for the password of $want_preset." >&2
    fi
  elif [[ -z "$want_user" ]]; then
    if [[ $query_ok -ne 1 ]]; then
      echo "Error: Cannot verify TTY1 password login because systemctl could not inspect $unit." >&2
    elif [[ "ExecStart=${starts[*]}" =~ $AUTOLOGIN_EXEC_RE ]]; then
      echo "Error: The effective ExecStart of $unit still enables autologin." >&2
    else
      echo "Error: Cannot verify TTY1 password login from the effective ExecStart of $unit." >&2
    fi
  elif [[ $query_ok -ne 1 ]]; then
    echo "Error: Cannot verify TTY1 autologin for $want_user because systemctl could not inspect $unit." >&2
  elif [[ -n "$effective_user" ]]; then
    echo "Error: The effective ExecStart of $unit enables autologin for $effective_user instead of $want_user." >&2
  elif [[ $is_password -eq 1 ]]; then
    echo "Error: The effective ExecStart of $unit still requests a password instead of autologin for $want_user." >&2
  else
    echo "Error: Cannot verify TTY1 autologin for $want_user from the effective ExecStart of $unit." >&2
  fi
  # With a single loaded command, the last [Service] ExecStart in systemctl cat
  # names its source. Keep the manager's paths for units we cannot attribute, and
  # those on the disk for a command that systemd has not read.
  local config source
  if [[ -n "${dropins:-}" && ${#starts[@]} -eq 1 && -n "${starts[0]}" ]] && ! system_is_offline &&
    config="$(systemctl cat "$unit" 2>/dev/null)"; then
    source="$(GETTY_FILES=" $fragment $dropins " awk '
      /^# \// {
        path = substr($0, 3)
        sub(/ -> \/.*/, "", path)
        if (!index(ENVIRON["GETTY_FILES"], " " path " ") && !index(ENVIRON["GETTY_FILES"], " \"" path "\" ")) ambiguous = 1
        file = path; service = continued = 0
      }
      /^[[:space:]]*[#;]/ { next }
      !continued && /^[[:space:]]*\[/ { service = ($0 ~ /^[[:space:]]*\[Service\][[:space:]]*$/) }
      !continued && service && /^[[:space:]]*ExecStart[[:space:]]*=/ { source = file }
      { continued = ($0 ~ /(^|[^\\])(\\\\)*\\$/) }
      END { if (!ambiguous) print source }
    ' <<<"$config")"
    if [[ -n "$source" ]]; then
      printf 'ExecStart is set in %s\n' "$source" >&2
      return 1
    fi
  fi
  [[ -z "$fragment" ]] || printf 'Unit file: %s\n' "$fragment" >&2
  [[ -z "${dropins:-}" ]] || printf 'Applicable drop-ins: %s\n' "$dropins" >&2
  return 1
}

show_status() {
  local json_mode=0
  [[ "${1:-}" == "--json" ]] && json_mode=1
  local file line status_file="" target_user="" preset_user="" reset_file="" login_warn="" foreign_autologin=0 any_unreadable=0 LC_ALL=C
  local -a warnings=() notes=() dropin_files=()
  local LOGIN_KEYRING_STATE="false" LOGIN_KEYRING_NOTE="" LOGIN_KEYRING_WARNING="" as_root
  as_root="for an exact result, run: sudo $(script_cmd enable-autologin.sh) --status"
  if [[ -d "$OVERRIDE_DIR" && ! ( -r "$OVERRIDE_DIR" && -x "$OVERRIDE_DIR" ) ]]; then
    local dir_note="Note: cannot read $OVERRIDE_DIR; $as_root"
    notes+=("$dir_note")
    any_unreadable=1
    [[ $json_mode -eq 0 ]] && echo "$dir_note" >&2
  fi
  # The accepted legacy override sorts after the current lightXDM drop-in.
  for file in "$OVERRIDE_FILE" "$LEGACY_OVERRIDE_FILE"; do
    [[ -f "$file" ]] || continue
    if [[ ! -r "$file" ]]; then
      local file_note="Note: cannot read $file; $as_root"
      notes+=("$file_note")
      any_unreadable=1
      [[ $json_mode -eq 0 ]] && echo "$file_note" >&2
      continue
    fi
    if [[ "$file" == "$LEGACY_OVERRIDE_FILE" ]] && ! is_legacy_autologin_override "$file"; then
      continue
    fi
    # shellcheck disable=SC2094  # the loop only compares the path; it never writes the file
    while IFS= read -r line || [[ -n "$line" ]]; do
      if [[ "$line" =~ $AUTOLOGIN_EXEC_RE ]]; then
        status_file="$file"
        target_user="${BASH_REMATCH[3]}"
        [[ "$reset_file" == "$file" ]] && reset_file=""
      elif [[ "$line" =~ ^[[:space:]]*ExecStart[[:space:]]*= && "$status_file" == "$file" ]]; then
        # A later plain ExecStart in the same file replaces the autologin command.
        status_file=""
        target_user=""
        reset_file="$file"
      fi
    done < "$file"
  done
  preset_user="$(dropin_preset_user "$OVERRIDE_FILE")" || true
  # Unlike install.sh --login-mode, this command leaves the keyring lines and the saved choices alone.
  local again again_picture=""
  again="switch the preset user on again with: $(script_cmd enable-autologin.sh)"
  ! grep -qx picture=tux "$TTY1_LOGIN" 2>/dev/null || again_picture=" --picture tux"
  if [[ -n "$preset_user" ]] && grep -Fq -- "--login-program $TTY1_LOGIN " "$OVERRIDE_FILE" &&
    { [[ ! -f "$TTY1_LOGIN" || ! -x "$TTY1_LOGIN" ]] || ! bash -n -- "$TTY1_LOGIN" 2>/dev/null ||
      ! grep -Eq -- '^([^#]*[[:space:]/])?login([[:space:]]|$)' "$TTY1_LOGIN"; }; then
    login_warn="Warning: $TTY1_LOGIN is missing, broken or cannot be executed, so TTY1 cannot ask for a password; $again --preset-user $preset_user$again_picture"
    warnings+=("$login_warn")
  fi
  if [[ $json_mode -eq 0 ]]; then
    if [[ -n "$status_file" ]]; then
      echo "enabled for $target_user ($status_file)"
    else
      echo "disabled"
    fi
    [[ -z "$preset_user" ]] || echo "preset user $preset_user ($OVERRIDE_FILE)"
    [[ -z "$login_warn" ]] || echo "$login_warn"
  fi
  if [[ -n "$status_file$preset_user" ]]; then
    local account_problem="" account_rc=0
    autologin_account_problem "${target_user:-$preset_user}" account_problem || account_rc=$?
    if [[ $account_rc -eq 1 ]]; then
      local account_warn=""
      if [[ -n "$status_file" ]]; then
        account_warn="Warning: autologin account '$target_user' $account_problem; TTY1 cannot log in — disable with: $(script_cmd enable-autologin.sh) --disable"
      else
        account_warn="Warning: preset user '$preset_user' $account_problem, so TTY1 cannot log it in; repair the account or $again --preset-user <username>$again_picture"
      fi
      warnings+=("$account_warn")
      if [[ $json_mode -eq 0 ]]; then
        echo "$account_warn"
      fi
    elif [[ $account_rc -ne 0 ]]; then
      local account_note="Note: $account_problem"
      [[ -n "$status_file" ]] || account_note="${account_note/autologin account/preset user}"
      notes+=("$account_note")
      if [[ $json_mode -eq 0 ]]; then
        echo "$account_note" >&2
      fi
    fi
  fi
  for file in "$OVERRIDE_DIR"/*.conf; do
    if [[ -e "$file" || -L "$file" ]]; then
      dropin_files+=("$file")
    fi
    if [[ -f "$file" && ! -r "$file" ]]; then
      if [[ "$file" != "$OVERRIDE_FILE" && "$file" != "$LEGACY_OVERRIDE_FILE" ]]; then
        local foreign_note="Note: cannot read $file; $as_root"
        notes+=("$foreign_note")
        [[ $json_mode -eq 0 ]] && echo "$foreign_note" >&2
      fi
      any_unreadable=1
      continue
    fi
    [[ -f "$file" && -r "$file" && "$file" != "$status_file" && "$file" != "$reset_file" ]] || continue
    if dropin_enables_autologin "$file"; then
      local foreign_warn="Warning: $file still enables autologin."
      warnings+=("$foreign_warn")
      [[ $json_mode -eq 0 ]] && echo "$foreign_warn"
      foreign_autologin=1
    fi
    if [[ -n "$status_file$preset_user" && "$file" > "${status_file:-$OVERRIDE_FILE}" ]] &&
      grep -Eq '^[[:space:]]*ExecStart[[:space:]]*=' "$file"; then
      local override_warn="Warning: $file overrides autologin with a later ExecStart= setting."
      [[ -n "$status_file" ]] || override_warn="Warning: $file overrides the preset user with a later ExecStart= setting."
      warnings+=("$override_warn")
      [[ $json_mode -eq 0 ]] && echo "$override_warn"
    fi
  done
  inspect_login_keyring
  if [[ -n "$status_file" || $foreign_autologin -eq 1 ]]; then
    if [[ -n "$LOGIN_KEYRING_NOTE" ]]; then
      notes+=("$LOGIN_KEYRING_NOTE")
      [[ $json_mode -eq 0 ]] && echo "$LOGIN_KEYRING_NOTE" >&2
    elif [[ -n "$LOGIN_KEYRING_WARNING" ]]; then
      warnings+=("$LOGIN_KEYRING_WARNING")
      [[ $json_mode -eq 0 ]] && echo "$LOGIN_KEYRING_WARNING"
    fi
  fi
  if [[ $json_mode -eq 1 ]]; then
    local state_label="disabled" json_user="" json_file=""
    if [[ -n "$status_file" ]]; then
      state_label="enabled"
      json_user="$target_user"
      json_file="$status_file"
    elif [[ $any_unreadable -eq 1 ]]; then
      state_label="unknown-needs-root"
    fi
    printf '{\n'
    printf '  "mode": "autologin-status",\n'
    printf '  "state": %s,\n' "$(json_str "$state_label")"
    printf '  "user": %s,\n' "$(json_str_or_null "$json_user")"
    printf '  "file": %s,\n' "$(json_str_or_null "$json_file")"
    printf '  "preset_user": %s,\n' "$(json_str_or_null "$preset_user")"
    printf '  "override_dir": %s,\n' "$(json_str "$OVERRIDE_DIR")"
    printf '  "login_file": %s,\n' "$(json_str "$LOGIN_FILE")"
    printf '  "keyring_configured": %s,\n' "$LOGIN_KEYRING_STATE"
    printf '  "dropin_files": '
    print_json_string_array "${dropin_files[@]}"
    printf ',\n'
    printf '  "warnings": '
    print_json_string_array "${warnings[@]}"
    printf ',\n'
    printf '  "notes": '
    print_json_string_array "${notes[@]}"
    printf '\n'
    printf '}\n'
  fi
}

validate_override_paths() {
  local check_legacy="${1:-0}" clean_dir="$OVERRIDE_DIR"
  while [[ "$clean_dir" != "/" && "$clean_dir" == */ ]]; do
    clean_dir="${clean_dir%/}"
  done
  if [[ -L "$clean_dir" || ( -e "$clean_dir" && ! -d "$clean_dir" ) ]]; then
    echo "Error: $clean_dir must be a directory (refusing symlink or non-directory path)." >&2
    return 1
  fi
  if [[ -d "$clean_dir" ]]; then
    if [[ -d "$OVERRIDE_FILE" && ! -L "$OVERRIDE_FILE" ]]; then
      echo "Error: $OVERRIDE_FILE is a directory; expected a systemd drop-in file." >&2
      return 1
    fi
    if [[ $check_legacy -eq 1 && -d "$LEGACY_OVERRIDE_FILE" && ! -L "$LEGACY_OVERRIDE_FILE" ]]; then
      echo "Error: $LEGACY_OVERRIDE_FILE is a directory; expected a systemd drop-in file." >&2
      return 1
    fi
  fi
}

remove_tty1_start() {
  rm -f -- "$TTY1_LOGIN" || return 1
  rm -rf -- "$TTY1_CACHE_DIR" || true
}

# Say it for tty1.issue, because that can be the user's own picture.
remove_tty1_picture() {
  local login_dropin="$1"
  if [[ -n "$login_dropin" ]]; then
    echo "Keeping the TTY1 picture because $login_dropin still uses $TTY1_LOGIN."
    return 0
  fi
  remove_tty1_start || return 1
  [[ -e "$ISSUE_FILE" || -L "$ISSUE_FILE" ]] || return 0
  echo "Removing the TTY1 picture $ISSUE_FILE..."
  rm -f -- "$ISSUE_FILE"
}

# Install the start script with picture $1 by rename: a loaded TTY1 command can start it at any time.
publish_tty1_login() {
  staged_login="$(mktemp "$TTY1_LOGIN.XXXXXX")" || return 1
  sed "s/^picture=arch$/picture=$1/" "$SCRIPT_DIR/lib/tty1-login.sh" >"$staged_login" || return 1
  if [[ "$(tail -n 1 -- "$staged_login")" != 'exec /usr/bin/login "$@"' ]]; then
    echo "Error: The TTY1 start script is incomplete. Refusing to install it." >&2
    return 1
  fi
  chmod 755 -- "$staged_login" || return 1
  if [[ -f "$TTY1_LOGIN" && ! -L "$TTY1_LOGIN" && -r "$TTY1_LOGIN" ]] &&
    ! tty1_login_matches_template >/dev/null; then
    echo "Saving edited $TTY1_LOGIN to $TTY1_LOGIN.lightxdm-edited"
    save_edited_system_file "$TTY1_LOGIN" || return 1
  fi
  mv -Tf -- "$staged_login" "$TTY1_LOGIN"
}

# Only a renewal or addition goes to stdout in the preview, because that is what makes the installer call sudo.
refresh_tty1_login() (
  local preview=0 user="" picture="" match="" has_mode=0 do_script=0 do_prompt=0 staged_login="" staged_prompt=""
  [[ "${1:-}" != --preview ]] || preview=1
  if user="$(dropin_preset_user "$OVERRIDE_FILE")"; then
    has_mode=1
    if grep -Fq -- "--login-program $TTY1_LOGIN " "$OVERRIDE_FILE" &&
      [[ -f "$TTY1_LOGIN" && ! -L "$TTY1_LOGIN" && -r "$TTY1_LOGIN" ]]; then
      picture="$(sed -n 's/^picture=//p' "$TTY1_LOGIN")"
      if [[ "$picture" == arch || "$picture" == tux ]]; then
        if ! match="$(tty1_login_matches_template)"; then
          if [[ $preview -eq 1 ]]; then
            echo "$TTY1_LOGIN has your own edits, so --update leaves it alone." >&2
            printf 'Install the current script with %s --preset-user %q --picture %s\n' \
              "$(script_cmd enable-autologin.sh)" "$user" "$picture" >&2
          fi
        elif [[ "$match" != current ]]; then
          do_script=1
        fi
      fi
    fi
  elif dropin_enables_autologin "$OVERRIDE_FILE"; then
    has_mode=1
  elif is_legacy_autologin_override "$LEGACY_OVERRIDE_FILE"; then
    # A hand-written override.conf can look exactly like the old one.
    inspect_machine_owner --uid-only
    machine_owner_matches && has_mode=1
  fi
  if [[ $has_mode -eq 1 ]]; then
    if [[ ! -e "$PROMPT_OVERRIDE_FILE" && ! -L "$PROMPT_OVERRIDE_FILE" ]]; then
      do_prompt=1
    elif ! is_lightxdm_prompt_dropin "$PROMPT_OVERRIDE_FILE"; then
      [[ $preview -eq 0 ]] || echo "$PROMPT_OVERRIDE_FILE was not written by lightXDM, so --update leaves it alone." >&2
    fi
  fi
  if [[ $preview -eq 1 ]]; then
    [[ $do_script -eq 0 ]] || echo "TTY1 start script: renew $TTY1_LOGIN (picture $picture)"
    [[ $do_prompt -eq 0 ]] || echo "TTY1 prompt drop-in: add $PROMPT_OVERRIDE_FILE"
    return 0
  fi
  trap '[[ -z "$staged_login" ]] || rm -f -- "$staged_login"; [[ -z "$staged_prompt" ]] || rm -f -- "$staged_prompt"' EXIT
  if [[ $do_script -eq 1 ]]; then
    publish_tty1_login "$picture" || return 1
    echo "Renewed the TTY1 start script $TTY1_LOGIN (picture $picture)."
  fi
  if [[ $do_prompt -eq 1 ]]; then
    validate_override_paths 0 || return 1
    staged_prompt="$(mktemp "$OVERRIDE_DIR/.10-lightxdm-prompt.conf.XXXXXX")" || return 1
    tty1_prompt_dropin_text >"$staged_prompt" || return 1
    chmod 644 -- "$staged_prompt" || return 1
    mv -Tf -- "$staged_prompt" "$PROMPT_OVERRIDE_FILE" || return 1
    staged_prompt=""
    reload_autologin || echo "Warning: Could not reload systemd after adding $PROMPT_OVERRIDE_FILE; it will take effect at the next reboot." >&2
    echo "Added the TTY1 prompt drop-in $PROMPT_OVERRIDE_FILE."
  fi
)

# Remove the tty1.issue that v1.4.0 wrote for the preset user $1. An edited one stays.
remove_old_issue() {
  if [[ -f "$ISSUE_FILE" && ! -L "$ISSUE_FILE" ]] &&
    [[ "$(sed "s/ $1 on / ACCOUNT on /" "$ISSUE_FILE" | sha256sum)" == "$OLD_ISSUE_SHA256 "* ]]; then
    rm -f -- "$ISSUE_FILE" || return 1
  elif [[ -e "$ISSUE_FILE" || -L "$ISSUE_FILE" ]]; then
    echo "TTY1 keeps showing your own picture $ISSUE_FILE. Delete that file to see the one of lightXDM."
  fi
}

# The first preset-user drop-in did not have --login-program.
save_edited_autologin_dropin() {
  [[ -f "$OVERRIDE_FILE" && ! -L "$OVERRIDE_FILE" ]] || return 0
  local LC_ALL=C lines=() name='[[:alnum:]_.][[:alnum:]_.-]*'
  local preset="--skip-login (--login-program ${TTY1_LOGIN//./\\.} )?-o '-- $name' --noclear --issue-file ${ISSUE_FILE//./\\.}"
  local exec_re="^ExecStart=-/usr/bin/agetty (--autologin $name --noclear|$preset) %I [$]TERM$"
  if mapfile -n 4 -t lines <"$OVERRIDE_FILE" && [[ ${#lines[@]} -eq 3 &&
    "${lines[0]}" == "[Service]" && "${lines[1]}" == "ExecStart=" && "${lines[2]}" =~ $exec_re ]]; then
    return 0
  fi
  echo "Saving edited $OVERRIDE_FILE to $OVERRIDE_FILE.lightxdm-edited"
  save_edited_system_file "$OVERRIDE_FILE"
}

disable_autologin() {
  local require_password="$1" preset_user=""
  validate_override_paths 0 || exit 1
  if preset_user="$(dropin_preset_user "$OVERRIDE_FILE")"; then
    echo "Removing the preset user $preset_user from the TTY1 login..."
  else
    echo "Disabling TTY1 autologin..."
  fi
  local removed=0
  if [[ -f "$OVERRIDE_FILE" || -L "$OVERRIDE_FILE" ]]; then
    save_edited_autologin_dropin || return 1
    [[ -n "$preset_user" ]] || echo "Removing autologin drop-in..."
    rm -f "$OVERRIDE_FILE"
    removed=1
  fi
  if [[ -e "$PROMPT_OVERRIDE_FILE" || -L "$PROMPT_OVERRIDE_FILE" ]]; then
    if is_lightxdm_prompt_dropin "$PROMPT_OVERRIDE_FILE"; then
      rm -f -- "$PROMPT_OVERRIDE_FILE"
      removed=1
      # Nothing runs its ExecStopPost any more after the reload, so systemd's status display comes back here.
      system_is_offline ||
        busctl --timeout=2 call org.freedesktop.systemd1 /org/freedesktop/systemd1 org.freedesktop.systemd1.Manager SetShowStatus s "" >/dev/null 2>&1 || true
    else
      echo "Keeping $PROMPT_OVERRIDE_FILE (not written by lightXDM)."
    fi
  fi
  if [[ -f "$LEGACY_OVERRIDE_FILE" || -L "$LEGACY_OVERRIDE_FILE" ]]; then
    if is_legacy_autologin_override "$LEGACY_OVERRIDE_FILE"; then
      echo "Removing legacy autologin override..."
      rm -f "$LEGACY_OVERRIDE_FILE"
      removed=1
    else
      echo "Keeping $LEGACY_OVERRIDE_FILE (not written by lightXDM)."
    fi
  fi
  if [[ $require_password -eq 1 ]]; then
    # Also reload on retry when the managed drop-in has already been removed.
    if ! reload_autologin; then
      echo "Error: Cannot verify TTY1 password login for getty@tty1.service because systemctl daemon-reload failed." >&2
      return 1
    fi
    verify_tty1_login || return 1
  else
    local drop_in LC_ALL=C
    for drop_in in "$OVERRIDE_DIR"/*.conf; do
      if dropin_enables_autologin "$drop_in"; then
        echo "Warning: $drop_in still enables autologin."
      fi
    done
    # A failed reload can leave systemd using a drop-in removed by an earlier run.
    if [[ $removed -eq 1 || -d "${SYSTEMD_RUN_DIR:-/run/systemd/system}" ]]; then
      reload_autologin
    fi
  fi
  # Only after the reload and check, because the loaded command could still start the script.
  local login_dropin
  login_dropin="$(tty1_login_dropin "$OVERRIDE_DIR")" || true
  remove_tty1_picture "$login_dropin" || true
  if disk_password_pam_present 0 || disk_password_hook_present; then
    disable_disk_password || return 1
    removed=1
  fi
  [[ $require_password -ne 1 ]] || return 0
  if [[ $removed -eq 0 ]]; then
    echo "No lightXDM autologin drop-in found; nothing to remove."
    return 0
  fi
  if [[ -n "$preset_user" ]]; then
    if [[ -z "$login_dropin" ]]; then
      echo "TTY1 asks for the user name again. Change will take effect at the next login or reboot."
    else
      echo "Change will take effect at the next login or reboot."
    fi
  else
    echo "Autologin disabled. Change will take effect at the next login or reboot."
  fi
  return 0
}

reload_autologin() {
  if system_is_offline; then
    # Nothing is loaded before the first boot, so systemctl can only complain.
    systemctl daemon-reload 2>/dev/null || true
  else
    systemctl daemon-reload
  fi
}

restore_autologin_file() {
  local file="$1" saved="$2"
  # The switch only unlinks entries or publishes regular files. A surviving symlink is still the original.
  if [[ -z "$saved" ]]; then
    [[ ! -e "$file" && ! -L "$file" ]] || rm -f -- "$file" || {
      echo "Error: Autologin rollback failed removing $file." >&2
      return 1
    }
  elif [[ ! "$file" -ef "$saved" && ! ( -L "$file" && -L "$saved" ) ]]; then
    mv -Tf -- "$saved" "$file" || {
      echo "Error: Autologin rollback failed restoring $file. Its original is at $saved." >&2
      return 1
    }
  fi
}

# The snapshots sit beside their destinations so a rollback can restore each one by rename.
finish_autologin_switch() {
  local rc="$1" i file saved getty_restored=1 restored=1
  # Ignored, not caught: the mv and rm below inherit it, so a second Ctrl-C to the whole foreground group stops nothing.
  trap '' HUP INT TERM
  # A same-directory rename consumes the staged file, even if interrupted as mv finishes.
  if [[ -e "$staged_login" ]]; then
    rm -f -- "$staged_login" || echo "Error: Could not remove staged start script $staged_login." >&2
  fi
  if [[ -e "$staged_prompt" ]]; then
    rm -f -- "$staged_prompt" || echo "Error: Could not remove staged prompt drop-in $staged_prompt." >&2
  fi
  if [[ -e "$staged_override" ]]; then
    # Only the start script goes in before the drop-in.
    [[ $restore_count -eq 0 || "$mode" != --preset-user ]] && restore_count=0 || restore_count=1
    rm -f -- "$staged_override" || echo "Error: Could not remove staged override $staged_override." >&2
  fi
  for ((i = ${#snapshots[@]} - 1; i >= 0; i--)); do
    file="${paths[i]}"
    saved="${snapshots[i]}"
    # A new start script stays until systemd has forgotten the command that names it.
    [[ "$file" != "$TTY1_LOGIN" || -n "$saved" || $reloaded -eq 0 ]] || continue
    if [[ $rc -ne 0 && $i -lt $restore_count ]] && ! restore_autologin_file "$file" "$saved"; then
      restored=0
      if [[ "$file" == "$TTY1_LOGIN" || "$file" == "$OVERRIDE_FILE" || "$file" == "$PROMPT_OVERRIDE_FILE" || "$file" == "$LEGACY_OVERRIDE_FILE" ]]; then
        getty_restored=0
      fi
    elif [[ -e "$saved" || -L "$saved" ]]; then
      rm -f -- "$saved" || echo "Error: Could not remove autologin snapshot $saved." >&2
    fi
  done
  if [[ $rc -ne 0 && $created_dir -eq 1 && -d "$OVERRIDE_DIR" ]]; then
    rmdir -- "$OVERRIDE_DIR" || {
      echo "Error: Autologin rollback failed removing $OVERRIDE_DIR." >&2
      restored=0
    }
  fi
  if [[ $rc -ne 0 && $restore_count -gt 0 && $getty_restored -eq 1 ]]; then
    if ! reload_autologin; then
      echo "Error: Autologin rollback failed to reload the previous getty configuration." >&2
      return
    fi
    [[ -n "${snapshots[0]}" ]] || remove_tty1_start || restored=0
    if [[ $restored -eq 1 && "$mode" == --preset-user ]]; then
      echo "The switch to a preset user did not complete; everything it had changed is back as it was." >&2
    elif [[ $restored -eq 1 ]]; then
      # Autologin may still be on from before, and a fresh install has changed more than this function puts back.
      echo "The switch to autologin did not complete; everything it had changed is back as it was." >&2
    fi
  fi
}

# Turn on autologin for $1, or, with --preset-user as $2, a login with picture $3 that asks only for the password of $1.
# --remove-keyring, for a switch to autologin, also removes the keyring lines from PAM.
publish_autologin() (
  local user="$1" mode="${2:-}" picture="${3:-arch}" staged_override="" staged_prompt="" staged_login="" reloaded=0 file dir saved pam_backup="" pam_target="$LOGIN_FILE"
  local write_prompt=0 remove_legacy=0 restore_count=0 created_dir=0 unproven_lines="" verify_args=("$1")
  local paths=("$TTY1_LOGIN" "$OVERRIDE_FILE" "$ISSUE_FILE") snapshots=()
  umask 022
  trap 'finish_autologin_switch "$?"' EXIT
  trap 'exit 1' HUP INT TERM
  if [[ ! -d "$OVERRIDE_DIR" ]]; then
    created_dir=1
    # shellcheck disable=SC2174  # Only the drop-in directory needs the explicit mode.
    mkdir -p -m 755 -- "$OVERRIDE_DIR" || return 1
  fi
  staged_override="$(mktemp "$OVERRIDE_DIR/.lightxdm-autologin.conf.XXXXXX")" || return 1
  if [[ "$mode" == --preset-user ]]; then
    verify_args=(--preset "$user")
    printf "[Service]\nExecStart=\nExecStart=-/usr/bin/agetty --skip-login --login-program %s -o '-- %s' --noclear --issue-file %s %%I \$TERM\n" \
      "$TTY1_LOGIN" "$user" "$ISSUE_FILE" >"$staged_override" || return 1
  else
    printf "[Service]\nExecStart=\nExecStart=-/usr/bin/agetty --autologin %s --noclear %%I \$TERM\n" "$user" >"$staged_override" || return 1
  fi
  chmod 644 -- "$staged_override" || return 1

  if [[ ! -e "$PROMPT_OVERRIDE_FILE" && ! -L "$PROMPT_OVERRIDE_FILE" ]] || is_lightxdm_prompt_dropin "$PROMPT_OVERRIDE_FILE"; then
    write_prompt=1
    staged_prompt="$(mktemp "$OVERRIDE_DIR/.10-lightxdm-prompt.conf.XXXXXX")" || return 1
    tty1_prompt_dropin_text >"$staged_prompt" || return 1
    chmod 644 -- "$staged_prompt" || return 1
    paths+=("$PROMPT_OVERRIDE_FILE")
  fi
  if is_legacy_autologin_override "$LEGACY_OVERRIDE_FILE"; then
    paths+=("$LEGACY_OVERRIDE_FILE")
    remove_legacy=1
  fi
  if [[ "$mode" == --remove-keyring ]]; then
    # The installer loads the uninstall helpers for this switch.
    check_state_file_parents "$MACHINE_OWNER_FILE" || return 1
    check_state_file_parents "$PAM_KEYRING_STATE" || return 1
    pam_backup="$(login_pam_backup)" || return 1
    if [[ -f "$pam_backup" && ! -L "$pam_backup" ]] || disk_password_pam_present 0; then
      # PAM edits follow a live login symlink. Restoring a missing login replaces a dangling link.
      if [[ -e "$LOGIN_FILE" ]]; then
        IFS= read -r -d '' pam_target < <(readlink -ez -- "$LOGIN_FILE") || return 1
      fi
      paths+=("$pam_target" "$pam_backup")
    fi
    paths+=("$PAM_KEYRING_STATE")
  fi
  for file in "${paths[@]}"; do
    if [[ -e "$file" || -L "$file" ]]; then
      dir="${file%/*}"
      [[ "$dir" != "$file" ]] || dir=.
      saved="$(mktemp -- "$dir/.lightxdm-rollback.XXXXXX")" || return 1
      snapshots+=("$saved")
      # Keep the inode across atomic PAM edits and removals. Some filesystems only allow a copy.
      ln -fPT -- "$file" "$saved" 2>/dev/null || cp -aT -- "$file" "$saved" || return 1
    else
      snapshots+=("")
    fi
  done

  save_edited_autologin_dropin || return 1
  if [[ "$mode" == --preset-user ]]; then
    restore_count=1
    publish_tty1_login "$picture" || return 1
  fi
  restore_count=3
  mv -Tf -- "$staged_override" "$OVERRIDE_FILE" || return 1
  if [[ "$mode" == --preset-user ]]; then
    remove_old_issue "$user" || return 1
  fi
  if [[ $write_prompt -eq 1 ]]; then
    ((++restore_count))
    mv -Tf -- "$staged_prompt" "$PROMPT_OVERRIDE_FILE" || return 1
  fi
  if [[ $remove_legacy -eq 1 ]]; then
    ((++restore_count))
    echo "Removing legacy autologin override..."
    rm -f -- "$LEGACY_OVERRIDE_FILE" || return 1
  fi
  if [[ "$mode" == --remove-keyring ]]; then
    restore_count=${#paths[@]}
    # A login without a password never uses these lines, and with them the file would not match its backup.
    remove_disk_password_lines || return 1
    # Judged first, as in uninstall.sh: uninstall_login_pam removes a backup it has restored.
    unproven_lines="$(unproven_keyring_lines_warning "$pam_backup" keeps)"
    uninstall_login_pam 1 "$pam_backup" || return 1
  fi
  # Set first, because a signal during the reload runs the rollback before the next line.
  reloaded=1
  if ! reload_autologin; then
    reloaded=0
    echo "Error: Could not reload the TTY1 login configuration." >&2
    return 1
  fi
  verify_tty1_login "${verify_args[@]}" || return 1
  [[ "$mode" == --preset-user ]] || remove_tty1_picture "$(tty1_login_dropin "$OVERRIDE_DIR")" || true
  if [[ -n "$unproven_lines" ]]; then
    echo "$unproven_lines" >&2
  elif [[ "$mode" == --remove-keyring ]]; then
    warn_remaining_keyring_pam
  fi
)

main() {
  local saw_status=0 saw_json=0 saw_disable=0 saw_require=0 arg args=() typed_args=("$@")
  for arg in "$@"; do
    case "$arg" in
      -h | --help) show_help ;;
      # A repeated option without a value counts once, as in install.sh.
      --status) ((saw_status++ == 0)) || continue ;;
      --json) ((saw_json++ == 0)) || continue ;;
      --disable) ((saw_disable++ == 0)) || continue ;;
      --require-password) ((saw_require++ == 0)) || continue ;;
      --preset-user | --picture) ;;
      -*) option_error "Unknown option: $arg" enable-autologin.sh ;;
    esac
    args+=("$arg")
  done
  set -- "${args[@]}"
  if [[ $saw_json -gt 0 && $saw_status -eq 0 ]]; then
    option_error "--json requires --status." enable-autologin.sh
  fi
  if [[ $saw_status -gt 0 ]]; then
    if [[ $saw_json -gt 0 && $# -eq 2 ]]; then
      show_status --json
    elif [[ $# -eq 1 ]]; then
      show_status
    else
      option_error "--status takes only optional --json." enable-autologin.sh
    fi
    exit 0
  fi

  # The shell completions offer --picture before --preset-user too.
  [[ $# -ne 4 || "$1" != "--picture" || "$3" != "--preset-user" ]] || set -- "$3" "$4" "$1" "$2"
  if [[ $# -eq 1 && ( "$1" == "--disable" || "$1" == [!-]* ) ]] || [[ $# -eq 2 && "$1" == "--disable" && "$2" == "--require-password" ]]; then
    change_autologin "$@"
  elif [[ $# -eq 2 && "$1" == "--preset-user" && -n "$2" && "$2" != -* ]]; then
    change_autologin "$2" --preset-user
  elif [[ $# -eq 4 && "$1" == "--preset-user" && -n "$2" && "$2" != -* && "$3" == "--picture" && "$4" =~ ^(tux|arch)$ ]]; then
    change_autologin "$2" --preset-user "$4"
  elif [[ $((saw_disable + saw_require)) -gt 0 ]]; then
    option_error "Give only --disable, or --disable --require-password." enable-autologin.sh
  elif [[ " $* " == *" --preset-user "* || " $* " == *" --picture "* ]]; then
    option_error "Give only --preset-user <username>, or --preset-user <username> --picture <tux|arch>." enable-autologin.sh
  else
    option_error "Give one user name or an option." enable-autologin.sh
  fi
}

change_autologin() {
  if [[ "$1" == -* && "$1" != "--disable" ]]; then
    option_error "Invalid username: '$1'." enable-autologin.sh
  fi

  # The name lands verbatim in the agetty ExecStart line, where systemd
  # expands '%' specifiers and '$' variables; allow only the portable
  # passwd-name set (spelled out so a locale-aware range cannot miss I/i).
  if [[ "$1" == *[!abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._-]* ]]; then
    option_error "Invalid username: '$1'." enable-autologin.sh
  fi

  # Without root the checks below still refuse what root would, before sudo asks for the password.
  local before_sudo=()
  if [[ $EUID -ne 0 ]]; then
    if ! can_restart_with_sudo; then
      echo "Please run as root (with sudo)." >&2
      exit 1
    fi
    before_sudo=(--before-sudo)
  fi

  local actor_uid owner_lock_fd
  actor_uid="$(login_actor_uid)" || return 1
  if [[ "$1" == "--disable" ]]; then
    local require_password=0
    [[ "${2:-}" != --require-password ]] || require_password=1
    require_machine_owner "${before_sudo[@]}" "$actor_uid" || return 1
    if [[ ${#before_sudo[@]} -gt 0 ]]; then
      validate_override_paths 0 || exit 1
      restart_with_sudo enable-autologin.sh "${typed_args[@]}"
    fi
    disable_autologin "$require_password"
    return
  fi

  local target_user
  target_user="$1"

  local account_problem="" account_rc=0 pw_uid="" refusal="Refusing to enable autologin"
  [[ "${2:-}" != --preset-user ]] || refusal="Refusing to set a preset user"
  autologin_account_problem "$target_user" account_problem pw_uid || account_rc=$?
  if [[ $account_rc -ne 0 ]]; then
    if [[ $account_rc -eq 2 ]]; then
      echo "$refusal: $account_problem" >&2
      exit 1
    fi
    case "$account_problem" in
      "is root (UID 0)")
        echo "$refusal for root (UID 0)." >&2
        ;;
      "has non-interactive shell "*)
        echo "User '$target_user' $account_problem." >&2
        ;;
      *)
        echo "User '$target_user' does not exist." >&2
        ;;
    esac
    exit 1
  fi

  require_machine_owner "${before_sudo[@]}" "$pw_uid" "$actor_uid" || return 1
  check_tty1_getty || return 1
  if [[ ${#before_sudo[@]} -gt 0 ]]; then
    validate_override_paths 1 || exit 1
    restart_with_sudo enable-autologin.sh "${typed_args[@]}"
  fi

  if [[ "${2:-}" != --preset-user ]] && command -v homectl >/dev/null 2>&1 && homectl inspect "$target_user" >/dev/null 2>&1; then
    echo "Warning: account '$target_user' is managed by systemd-homed; its home may not unlock with passwordless autologin." >&2
  fi

  validate_override_paths 1 || exit 1
  publish_autologin "$target_user" "${2:-}" "${3:-}" || return 1
  if [[ "${2:-}" == --preset-user ]]; then
    echo "TTY1 asks only for the password of $target_user. Change will take effect at the next login or reboot."
    return 0
  fi
  echo "Autologin enabled for user $target_user on tty1. Change will take effect at the next login or reboot."
  # publish_autologin has just removed lightXDM's keyring lines and warned about any other.
  if [[ "${2:-}" != --remove-keyring ]]; then
    warn_keyring_unlock
  fi
  # After the switch, whose rollback could not bring the initramfs images back.
  disable_disk_password
}

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
  main "$@"
fi
