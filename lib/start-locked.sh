#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2025-2026 Eser KUBALI
# SPDX-License-Identifier: GPL-3.0-or-later
# lib/start-locked.sh: Start a locked Plasma Wayland desktop on TTY1 from another login (--start-locked)

START_LOCKED_RUN_DIR="${START_LOCKED_RUN_DIR:-/run/lightxdm/start-locked}"
# These lines sit ahead of /etc/pam.d/login in the bind-mounted copy that only getty@tty1 sees.
PAM_START_LOCKED_LOAD='-auth      [default=ignore] pam_systemd_loadkey.so keyname=lightxdm-start'
PAM_START_LOCKED_PURGE='-auth      [default=ignore] pam_exec.so quiet type=auth /usr/bin/keyctl purge -s user lightxdm-start'
# Whoever sits at the computer could stop the login files with Ctrl+C and get an open shell. So the keyboard of TTY1 is off before
# the shell starts, or the login fails. The desktop takes it over, and systemd turns it on again for each prompt.
PAM_START_LOCKED_NO_KEYS='session    required    pam_exec.so quiet type=open_session /usr/bin/kbd_mode -f -d -C /dev/tty1'

# Print the runtime drop-in path for getty@tty1.service.
start_locked_dropin_path() {
  printf '%s/getty@tty1.service.d/zz-lightxdm-start-locked.conf\n' "${SYSTEMD_RUN_DIR:-/run/systemd/system}"
}

# Succeed when the runtime drop-in exists and no active --start-locked run holds its advisory lock.
start_locked_dropin_leftover() {
  local dropin=""
  dropin="$(start_locked_dropin_path)"
  [[ -e "$dropin" || -L "$dropin" ]] || return 1
  if [[ -f "$dropin" && ! -L "$dropin" && -r "$dropin" ]]; then
    # start_locked_root holds flock -xn on the drop-in while it runs; a killed run releases the lock.
    if ! (
      exec {sl_probe_fd}<"$dropin" && flock -sn "$sl_probe_fd"
    ) 2>/dev/null; then
      return 1
    fi
  fi
  return 0
}

# Set the variable named $1 to the current wall-clock time in milliseconds without forking.
_start_locked_now_ms() {
  local t="$EPOCHREALTIME" sec frac
  sec="${t%%[.,]*}"
  frac="${t#*[.,]}000"
  printf -v "$1" '%d' "$((10#$sec * 1000 + 10#${frac:0:3}))"
}

# Return 0 when Wayland launcher $1 executes startplasma-wayland (directly or through uwsm).
_start_locked_is_plasma_wayland() {
  local wl="$1" exec_line="" uwsm_cmd="" uwsm_args="" word=""
  local -a words=()
  local _UWSM_WRAPPED_ENTRY="" _UWSM_WRAPPED_TRY_EXEC="" _UWSM_WRAPPED_CMD=""
  local _UWSM_WRAPPED_EXEC_LINE="" _UWSM_WRAPPED_MISSING_CMD="" _UWSM_WRAPPED_MISSING_REASON=""
  [[ -f "$wl" && -r "$wl" ]] || return 1
  exec_line="$(template_session_exec "$wl")" || return 1
  if read_session_program "$exec_line" uwsm_cmd uwsm_args && [[ "${uwsm_cmd##*/}" == uwsm ]] &&
    unwrap_uwsm_start_exec "uwsm $uwsm_args"; then
    exec_line="$_UWSM_WRAPPED_EXEC_LINE"
  fi
  # shellcheck disable=SC2162
  read -a words <<<"${exec_line//[\'\"]/}" || return 1
  for word in "${words[@]}"; do
    [[ "${word##*/}" == startplasma-wayland ]] && return 0
  done
  return 1
}

# Print "<session_id> <user> <uid> <type>" for the first non-closing logind session on tty1.
# Return 0 if found, 1 if none, 2 if loginctl failed.
_start_locked_tty1_session() {
  local out="" sid="" uid="" suser="" k="" v="" tty="" state="" stype=""
  out="$(loginctl list-sessions --no-legend --no-pager 2>/dev/null)" || return 2
  while read -r sid uid suser _; do
    [[ -n "$sid" ]] || continue
    tty="" state="" stype=""
    while IFS='=' read -r k v; do
      case "$k" in
        TTY) tty="${v#/dev/}" ;;
        State) state="$v" ;;
        Type) stype="$v" ;;
        Name) [[ -z "$v" ]] || suser="$v" ;;
      esac
    done < <(loginctl show-session "$sid" -p TTY -p State -p Type -p Name 2>/dev/null)
    if [[ "$tty" == tty1 && "$state" != closing ]]; then
      printf '%s %s %s %s\n' "$sid" "$suser" "$uid" "${stype:-unknown}"
      return 0
    fi
  done <<<"$out"
  return 1
}

# Run busctl --user as account uid=$1 gid=$2 (dropping privileges with setpriv when running as root). No question may start the
# program that it is meant for: that one would answer in the place of the desktop.
_start_locked_user_busctl() {
  local uid="$1" gid="$2" runtime_dir="/run/user/$1" as_user=()
  shift 2
  if [[ $EUID -eq 0 ]]; then
    as_user=(setpriv --reuid "$uid" --regid "$gid" --init-groups --reset-env -- env PATH="$PATH" XDG_RUNTIME_DIR="$runtime_dir"
      DBUS_SESSION_BUS_ADDRESS="unix:path=$runtime_dir/bus")
  else
    as_user=(env XDG_RUNTIME_DIR="${XDG_RUNTIME_DIR:-$runtime_dir}"
      DBUS_SESSION_BUS_ADDRESS="${DBUS_SESSION_BUS_ADDRESS:-unix:path=$runtime_dir/bus}")
  fi
  "${as_user[@]}" busctl --user --auto-start=no "$@"
}

# Return 0 when a program of uid=$1 gid=$2 owns the name $3 (default: that of plasmashell) on the user session bus.
_start_locked_name_owned() {
  local ans=""
  ans="$(_start_locked_user_busctl "$1" "$2" call org.freedesktop.DBus /org/freedesktop/DBus org.freedesktop.DBus NameHasOwner s "${3:-org.kde.plasmashell}" 2>/dev/null)" || return 1
  [[ "$ans" == "b true" ]]
}

# Return 0 when the Plasma screen locker of uid=$1 gid=$2 says that the screen is locked, and 1 otherwise. One that says "not
# locked" is asked to lock: LockOnStart does not reach it when a login file of the person sets XDG_CONFIG_DIRS.
_start_locked_screen_is_locked() {
  local ans="" locker=(org.freedesktop.ScreenSaver /ScreenSaver org.freedesktop.ScreenSaver)
  ans="$(_start_locked_user_busctl "$1" "$2" call "${locker[@]}" GetActive 2>/dev/null)" || return 1
  [[ "$ans" != "b true" ]] || return 0
  _start_locked_user_busctl "$1" "$2" --timeout=2 call "${locker[@]}" Lock >/dev/null 2>&1 || true
  return 1
}

# Print one sentence explaining why --start-locked cannot run for account $1 (uid=$2, gid=$3) and return 1.
# Return 0 when all pre-flight requirements are met.
start_locked_problem() {
  local LC_ALL=C user="$1" uid="${2:-}" gid="${3:-}"
  local install_cmd="" wl="$HOME/.wayland-session" pause_marker="$HOME/.config/lightxdm/no-autostart"
  local return_marker="$HOME/.config/lightxdm/return-to-shell"
  local autologin_note="" zdotdir_note="" getty_state="" getty_detail="" sess_info="" sess_rc=0
  local sid="" suser="" stype=""
  # shellcheck disable=SC2034  # scoped for inspect_shell_hook_status
  local SHELL_HOOK_STATUS_LOGIN_SHELL="" SHELL_HOOK_STATUS_KIND="" SHELL_HOOK_STATUS_PATH="" \
    SHELL_HOOK_STATUS_DISPLAY="" SHELL_HOOK_STATUS_STATE="" SHELL_HOOK_STATUS_TEXT=""
  local -a enabled_dms=()
  install_cmd="$(script_cmd install.sh)"

  if [[ ! -e "$wl" && ! -L "$wl" ]]; then
    if [[ "$(saved_install_de 2>/dev/null)" == plasma ]]; then
      echo "Active launcher ~/.wayland-session is missing; restore it with: $install_cmd --recover"
    else
      echo "--start-locked only supports Plasma on Wayland (~/.wayland-session is missing); configure Plasma with: $install_cmd --de plasma"
    fi
    return 1
  fi
  if [[ ( -L "$wl" && ( ! -e "$wl" || ! -f "$wl" ) ) || ! -f "$wl" || ! -r "$wl" ]]; then
    echo "Active launcher ~/.wayland-session fails its check; restore it with: $install_cmd --recover"
    return 1
  fi
  if check_template_syntax "$wl" >/dev/null 2>&1 && ! _start_locked_is_plasma_wayland "$wl"; then
    echo "--start-locked only supports Plasma on Wayland, because only Plasma's LockOnStart was verified; configure Plasma with: $install_cmd --de plasma"
    return 1
  fi
  if active_launcher_fails wayland; then
    echo "Active launcher ~/.wayland-session fails its check; restore it with: $install_cmd --recover"
    return 1
  fi

  inspect_shell_hook_status "$user"
  if [[ "$SHELL_HOOK_STATUS_KIND" == zsh ]] && zdotdir_note="$(unseen_zdotdir_note)"; then
    echo "$zdotdir_note"
    return 1
  fi
  if [[ "$SHELL_HOOK_STATUS_STATE" != @(configured|custom|managed) ]]; then
    echo "lightXDM cannot see that the login shell of $user starts the desktop on TTY1; read what it found with: $install_cmd --doctor"
    return 1
  fi
  # When a start block of the user's own only calls the start file, an open shell waits behind the locked desktop for its end.
  if ! grep -Eqs '^[^#]*exec[^#]*([.]wayland-session|_lightxdm_)' -- "$SHELL_HOOK_STATUS_PATH"; then
    echo "Your start block in $SHELL_HOOK_STATUS_DISPLAY does not run 'exec ~/.wayland-session'. Without the exec a shell would stay open on TTY1 behind the locked desktop."
    return 1
  fi

  if [[ -e "$pause_marker" ]]; then
    echo "TTY1 auto-start is paused ($pause_marker); resume it with: $install_cmd --resume-autostart"
    return 1
  fi
  if kernel_autostart_skipped; then
    echo "TTY1 auto-start is skipped for this boot because lightxdm.autostart=0 is on the kernel command line; reboot without it."
    return 1
  fi
  if [[ -e "$return_marker" ]]; then
    echo "$return_marker is enabled, which would leave an open shell on TTY1 after the desktop exits; remove it with: rm ~/.config/lightxdm/return-to-shell"
    return 1
  fi

  if check_active_autologin_dropin autologin_note; then
    echo "TTY1 autologin is active ($autologin_note); switch to password login first with: $install_cmd --login-mode password"
    return 1
  fi

  if system_is_offline; then
    echo "--start-locked needs a booted system with getty@tty1.service running; boot the system first."
    return 1
  fi

  mapfile -t enabled_dms < <(detect_enabled_dms)
  if (( ${#enabled_dms[@]} > 0 )); then
    echo "Display manager enabled (${enabled_dms[*]}); disable it first with: $install_cmd --fix"
    return 1
  fi

  sess_info="$(_start_locked_tty1_session)" || sess_rc=$?
  if [[ $sess_rc -eq 2 ]]; then
    echo "Cannot inspect active TTY1 sessions (loginctl list-sessions failed); ensure systemd-logind is running."
    return 1
  elif [[ $sess_rc -eq 0 ]]; then
    read -r sid suser _ stype <<<"$sess_info"
    if [[ "$suser" == "$user" ]] &&
      { [[ "$stype" == wayland ]] || { [[ -n "$uid" && -n "$gid" ]] && _start_locked_name_owned "$uid" "$gid"; }; }; then
      echo "The desktop of $user already runs on TTY1 (session $sid); unlock it at the screen or with a remote desktop program."
    else
      echo "$suser is already logged in on TTY1 (session $sid); log out on TTY1 before running $install_cmd --start-locked."
    fi
    return 1
  fi
  # Another login keeps the parts of a crashed desktop alive, and a desktop can run on another console. A new one cannot start
  # beside them, and they would answer in its place when it is asked for its lock.
  if [[ -n "$uid" && -n "$gid" ]] &&
    { _start_locked_name_owned "$uid" "$gid" || _start_locked_name_owned "$uid" "$gid" org.kde.KWin ||
      _start_locked_name_owned "$uid" "$gid" org.freedesktop.ScreenSaver; }; then
    echo "Nobody is logged in on TTY1, but a desktop of $user, or parts of one that crashed, still run; end them first with: systemctl --user stop graphical-session.target"
    return 1
  fi

  if [[ "$(systemctl is-active getty@tty1.service 2>/dev/null)" != active ]]; then
    if ! tty1_getty_ready getty_state getty_detail; then
      echo "getty@tty1.service is not running ($getty_state); $getty_detail."
    else
      echo "getty@tty1.service is not running; start it with: sudo systemctl start getty@tty1.service"
    fi
    return 1
  fi

  if [[ -L "$LOGIN_FILE" ]]; then
    echo "$LOGIN_FILE is a symlink, not a regular file; --start-locked needs a regular login file (reinstall util-linux with: sudo pacman -S util-linux)."
    return 1
  fi
  pam_key_login_problem --start-locked "$user" "/usr/lib/kscreenlocker_greet kscreenlocker" || return 1
}

# Preview --start-locked without asking for a password or calling sudo.
preview_start_locked() {
  local user="$1" dropin="" auto_out="" auto_line=""
  dropin="$(start_locked_dropin_path)"
  printf 'Start locked (dry run; no password read, no sudo, no files or systemd units changed):\n'
  printf '  account: %s (TTY1, Plasma on Wayland)\n' "$user"
  if pam_path_needs_sudo "$LOGIN_FILE" 0; then
    printf '  PAM login (%s): unknown (needs root to read %s)\n' "$LOGIN_FILE" "$LOGIN_FILE"
  fi
  auto_out="$(export OVERRIDE_DIR="$AUTOLOGIN_DROPIN_DIR" LOGIN_FILE; "${BASH:-/bin/bash}" "$SCRIPT_DIR/enable-autologin.sh" --status 2>&1 || true)"
  while IFS= read -r auto_line || [[ -n "$auto_line" ]]; do
    if [[ "$auto_line" == Note:\ * ]] && autologin_note_needs_root "$auto_line" &&
      [[ "$auto_line" != *"cannot read $LOGIN_FILE;"* ]]; then
      printf '  TTY1 autologin overrides: unknown (needs root — inspect %s with sudo)\n' "$AUTOLOGIN_DROPIN_DIR"
      break
    fi
  done <<<"$auto_out"
  if [[ -e "$dropin" || -L "$dropin" ]]; then
    printf '  leftover runtime drop-in: would replace %s\n' "$dropin"
  fi
  printf '  would verify your password with /usr/bin/unix_chkpwd and store it in root'\''s user keyring (lightxdm-start, 20 s timeout)\n'
  # shellcheck disable=SC2016  # literal KConfig [$i] immutability marker
  printf '  would write %s/kscreenlockerrc (LockOnStart[$i]=true, mode 0644)\n' "$START_LOCKED_RUN_DIR"
  printf '  would write %s/login (load and purge lightxdm-start and turn the keyboard off ahead of %s, mode 0644)\n' "$START_LOCKED_RUN_DIR" "$LOGIN_FILE"
  printf '  would write %s (KeyringMode=shared, BindReadOnlyPaths, XDG_CONFIG_DIRS, LIGHTXDM_START_LOCKED=1, mode 0644)\n' "$dropin"
  printf '  would reload systemd, restart getty@tty1, wait up to 30 s for plasmashell and up to 20 s for the screen lock, then remove the runtime files and reload systemd\n'
}

# Run start_locked_root under sudo while preserving standard input for the password pipe.
_start_locked_sudo_script() {
  local user="$1" uid="$2" gid="$3" name=""
  local -a env_vars=()
  [[ "$MACHINE_OWNER_FILE" == /etc/lightxdm/owner-uid ]] || env_vars+=("MACHINE_OWNER_FILE=$MACHINE_OWNER_FILE")
  [[ "$LOGIN_FILE" == /etc/pam.d/login ]] || env_vars+=("LOGIN_FILE=$LOGIN_FILE")
  [[ "$START_LOCKED_RUN_DIR" == /run/lightxdm/start-locked ]] || env_vars+=("START_LOCKED_RUN_DIR=$START_LOCKED_RUN_DIR")
  for name in SYSTEMD_RUN_DIR SESSION_ROOT PAM_VENDOR_DIR \
    START_LOCKED_LOGIN_TIMEOUT START_LOCKED_LOCK_TIMEOUT START_LOCKED_POLL_INTERVAL; do
    [[ -z "${!name:-}" ]] || env_vars+=("$name=${!name}")
  done
  # Root takes the owner lock itself and must not find it taken.
  [[ -z "${owner_lock_fd:-}" ]] || exec {owner_lock_fd}<&-
  # shellcheck disable=SC2016  # expand inside the privileged shell
  local cmd='source "$1/lib/common.sh" && source "$1/lib/pam.sh" && source "$1/lib/disk-password.sh" && source "$1/lib/start-locked.sh" && start_locked_root "$2" "$3" "$4"'
  if (( ${#env_vars[@]} > 0 )); then
    exec sudo env "${env_vars[@]}" bash -c "$cmd" bash "$SCRIPT_DIR" "$user" "$uid" "$gid"
  else
    exec sudo bash -c "$cmd" bash "$SCRIPT_DIR" "$user" "$uid" "$gid"
  fi
}

# Privileged phase: read the password from stdin into root's user keyring, bind the temporary PAM
# login copy and kscreenlockerrc onto getty@tty1, wait for plasmashell and ScreenSaver GetActive,
# and always remove the runtime files and reload systemd (terminating an unlocked session on failure).
# Runs in the privileged bash -c process directly (not a nested subshell) so signals reach its traps.
# Cleanup state lives in _SL_* globals so the EXIT trap still sees it after start_locked_root returns.
start_locked_root() {
  local LC_ALL=C user="$1" uid="$2" gid="$3"
  local run_parent="${START_LOCKED_RUN_DIR%/*}"
  local systemd_run="${SYSTEMD_RUN_DIR:-/run/systemd/system}"
  local dropin_dir="" problem=""
  local login_timeout="${START_LOCKED_LOGIN_TIMEOUT:-30}"
  local lock_timeout="${START_LOCKED_LOCK_TIMEOUT:-20}"
  local poll_interval="${START_LOCKED_POLL_INTERVAL:-0.2}"
  local desktop_up=0 now_ms=0 deadline_ms=0 sess_info="" owner_lock_fd=""

  _SL_USER="$user"
  _SL_IDS=("$uid" "$gid")
  _SL_RUN_DIR="$START_LOCKED_RUN_DIR"
  _SL_DROPIN="$(start_locked_dropin_path)"
  _SL_FILES_CREATED=0
  _SL_KEY_SET=0
  _SL_RELOADED=0
  _SL_RESTARTED=0
  _SL_LOCKED=0
  _SL_TTY1_SID=""
  _SL_LOCK_FD=""
  _SL_CHILD_PID=""
  _SL_FINISHED=0

  umask 022
  dropin_dir="${_SL_DROPIN%/*}"

  if [[ -z "$user" || "$user" == -* || "$user" == *[!abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._-]* ]]; then
    echo "Error: Invalid account name: $user" >&2
    return 1
  fi
  lock_machine_owner || return 1
  # The password prompt can stand for a long time. The login can belong to somebody else by now, the restart below would end
  # the session of whoever logged in since, and a desktop on another console would answer in the place of the new one.
  if ! machine_owner_matches "$uid"; then
    echo "Error: $OWNER_NOTE Nothing was changed." >&2
    return 1
  fi
  if sess_info="$(_start_locked_tty1_session)"; then
    sess_info="${sess_info#* }"
    echo "Error: ${sess_info%% *} has logged in on TTY1 in the meantime; nothing was changed." >&2
    return 1
  fi
  if _start_locked_name_owned "$uid" "$gid"; then
    echo "Error: The desktop of $user has started on another console in the meantime; nothing was changed." >&2
    return 1
  fi
  if [[ -L "$LOGIN_FILE" || ! -f "$LOGIN_FILE" || ! -r "$LOGIN_FILE" ]]; then
    echo "Error: $LOGIN_FILE is missing or not a regular file." >&2
    return 1
  fi
  problem="$(pam_auth_stack_problem <"$LOGIN_FILE" 2>/dev/null)" || return 1
  if [[ -n "$problem" ]]; then
    echo "Error: $LOGIN_FILE is $problem; --start-locked needs a working login file." >&2
    return 1
  fi
  if problem="$(pam_passwordless_auth_before_keyring --appended 2>/dev/null)" && [[ -n "$problem" ]]; then
    echo "Error: The login has a passwordless rule before the keyring lines ($problem)." >&2
    return 1
  fi
  if [[ -L "$run_parent" || ( -e "$run_parent" && ! -d "$run_parent" ) ]]; then
    echo "Error: $run_parent is not a real directory." >&2
    return 1
  fi
  if [[ -L "$systemd_run" || ! -d "$systemd_run" || -L "$dropin_dir" || ( -e "$dropin_dir" && ! -d "$dropin_dir" ) ]]; then
    echo "Error: $dropin_dir is not a real directory." >&2
    return 1
  fi

  # The kernel lets only a process that reaches a key through its session keyring give it a time limit or purge it. Under
  # sudo that keyring is still the user's, so these commands get one of their own. Never link root's keys into the user's.
  _sl_with_root_keyring() {
    keyctl session - sh -c "keyctl link @u @s && $1" >/dev/null 2>&1
  }

  _sl_run_interruptible() {
    "$@" &
    _SL_CHILD_PID=$!
    local wait_rc=0
    wait "$_SL_CHILD_PID" || wait_rc=$?
    _SL_CHILD_PID=""
    return "$wait_rc"
  }

  # shellcheck disable=SC2329  # invoked by EXIT trap and success path
  _sl_cleanup_runtime() {
    if [[ $_SL_KEY_SET -eq 1 ]]; then
      _sl_with_root_keyring 'keyctl purge -s user lightxdm-start' || true
      _SL_KEY_SET=0
    fi
    if [[ $_SL_FILES_CREATED -eq 1 ]]; then
      rm -f -- "$_SL_DROPIN" 2>/dev/null || true
    fi
    if [[ $_SL_RELOADED -eq 1 ]]; then
      systemctl daemon-reload >/dev/null 2>&1 || true
      _SL_RELOADED=0
    fi
    # Until the reload the unit binds the login copy.
    if [[ $_SL_FILES_CREATED -eq 1 ]]; then
      rm -rf -- "$_SL_RUN_DIR" 2>/dev/null || true
      _SL_FILES_CREATED=0
    fi
    if [[ -n "$_SL_LOCK_FD" ]]; then
      exec {_SL_LOCK_FD}<&- 2>/dev/null || true
      _SL_LOCK_FD=""
    fi
  }

  # After its SSH connection broke, the next line that this script prints brings SIGHUP, so it comes just as the EXIT trap
  # starts. bash runs no second EXIT trap for it: the signal traps have to do all of this themselves.
  # shellcheck disable=SC2329  # invoked by the traps
  _sl_finish() {
    trap '' HUP INT TERM
    local rc="$1"
    [[ $_SL_FINISHED -eq 0 ]] || exit "$rc"
    _SL_FINISHED=1
    set +e
    if [[ -n "$_SL_CHILD_PID" ]]; then
      kill -TERM "$_SL_CHILD_PID" 2>/dev/null || true
      wait "$_SL_CHILD_PID" 2>/dev/null || true
      _SL_CHILD_PID=""
    fi
    if [[ $_SL_LOCKED -eq 0 && $_SL_RESTARTED -eq 1 ]]; then
      local s_info=""
      if [[ -z "$_SL_TTY1_SID" ]] && s_info="$(_start_locked_tty1_session)" && [[ "${s_info#* }" == "$_SL_USER "* ]]; then
        _SL_TTY1_SID="${s_info%% *}"
      fi
      if [[ -n "$_SL_TTY1_SID" ]]; then
        loginctl terminate-session "$_SL_TTY1_SID" >/dev/null 2>&1 || true
        # The SSH login keeps the service manager of the account alive, and with it the parts of the desktop.
        _start_locked_user_busctl "${_SL_IDS[@]}" --timeout=5 call org.freedesktop.systemd1 /org/freedesktop/systemd1 \
          org.freedesktop.systemd1.Manager StopUnit ss graphical-session.target replace >/dev/null 2>&1 || true
      fi
    fi
    _sl_cleanup_runtime
    if [[ $_SL_LOCKED -eq 0 && $_SL_RESTARTED -eq 1 ]]; then
      systemctl restart getty@tty1 >/dev/null 2>&1 || true
    fi
    exit "$rc"
  }

  trap '_sl_finish "$?"' EXIT
  trap '_sl_finish 129' HUP
  trap '_sl_finish 130' INT
  trap '_sl_finish 143' TERM

  # Clean any leftovers from a previous killed run before writing fresh files.
  rm -rf -- "$_SL_RUN_DIR" "$_SL_DROPIN" || return 1
  _SL_FILES_CREATED=1
  install -d -m 755 -- "$run_parent" "$_SL_RUN_DIR" "$dropin_dir" || return 1

  # shellcheck disable=SC2016  # literal KConfig [$i] immutability marker
  printf '[Daemon]\nLockOnStart[$i]=true\n' >"$_SL_RUN_DIR/kscreenlockerrc" &&
    chmod 644 -- "$_SL_RUN_DIR/kscreenlockerrc" || return 1

  {
    printf '%s\n' "$PAM_START_LOCKED_LOAD" "$PAM_START_LOCKED_PURGE" "$PAM_START_LOCKED_NO_KEYS"
    cat -- "$LOGIN_FILE"
  } >"$_SL_RUN_DIR/login" && chmod 644 -- "$_SL_RUN_DIR/login" || return 1

  # With the "-" the unit still starts when a failed reload leaves it with this line after the copy is gone.
  cat >"$_SL_DROPIN" <<EOF
[Service]
KeyringMode=shared
BindReadOnlyPaths=-$_SL_RUN_DIR/login:$LOGIN_FILE
Environment=XDG_CONFIG_DIRS=$_SL_RUN_DIR:/etc/xdg
Environment=LIGHTXDM_START_LOCKED=1
ExecStart=
ExecStart=-/usr/bin/agetty --skip-login --noclear --noissue -o '-p -- $user' %I \$TERM
EOF
  chmod 644 -- "$_SL_DROPIN" || return 1

  if [[ $EUID -eq 0 ]]; then
    chown 0:0 -- "$run_parent" "$_SL_RUN_DIR" "$_SL_RUN_DIR/kscreenlockerrc" "$_SL_RUN_DIR/login" "$dropin_dir" "$_SL_DROPIN" || return 1
  fi

  # Hold an advisory lock on the drop-in so --doctor stays quiet while this run is active.
  exec {_SL_LOCK_FD}<"$_SL_DROPIN" && flock -xn "$_SL_LOCK_FD" 2>/dev/null || true

  # The password arrives only on stdin and goes straight into root's keyring, never into a variable. The flag comes first,
  # because a signal can end this script as soon as the key is there.
  _SL_KEY_SET=1
  # shellcheck disable=SC2016  # expand in the shell that holds root's keyring
  if ! _sl_with_root_keyring 'id="$(keyctl padd user lightxdm-start @u)" && keyctl timeout "$id" 20'; then
    echo "Error: Cannot put the password into root's kernel keyring (keyctl)." >&2
    return 1
  fi
  exec </dev/null

  _SL_RELOADED=1
  _sl_run_interruptible systemctl daemon-reload || return 1
  _SL_RESTARTED=1
  _sl_run_interruptible systemctl restart getty@tty1 || return 1

  # Wait up to 30 s for the TTY1 login and plasmashell of the account.
  _start_locked_now_ms now_ms
  deadline_ms=$((now_ms + login_timeout * 1000))
  while :; do
    if [[ -z "$_SL_TTY1_SID" ]] && sess_info="$(_start_locked_tty1_session)" && [[ "${sess_info#* }" == "$user "* ]]; then
      _SL_TTY1_SID="${sess_info%% *}"
    fi
    # The locker answers before the panel is there.
    _start_locked_screen_is_locked "$uid" "$gid" || true
    if _start_locked_name_owned "$uid" "$gid"; then
      if [[ -z "$_SL_TTY1_SID" ]] && sess_info="$(_start_locked_tty1_session)" && [[ "${sess_info#* }" == "$user "* ]]; then
        _SL_TTY1_SID="${sess_info%% *}"
      fi
      desktop_up=1
      break
    fi
    _start_locked_now_ms now_ms
    (( now_ms < deadline_ms )) || break
    _sl_run_interruptible sleep "$poll_interval" || return $?
  done

  if [[ $desktop_up -eq 0 ]]; then
    if [[ -z "$_SL_TTY1_SID" ]] && sess_info="$(_start_locked_tty1_session)" && [[ "${sess_info#* }" == "$user "* ]]; then
      _SL_TTY1_SID="${sess_info%% *}"
    fi
    if [[ -n "$_SL_TTY1_SID" ]]; then
      log "Plasma did not start on TTY1 for $user within ${login_timeout}s, so that login was ended and the normal prompt is back. The option --doctor looks for the cause."
    else
      log "No TTY1 login completed for $user within ${login_timeout}s (check $LOGIN_FILE for another factor or an expired password); nothing runs."
    fi
    return 1
  fi

  # Wait up to 20 s for the screen lock to report active.
  _start_locked_now_ms now_ms
  deadline_ms=$((now_ms + lock_timeout * 1000))
  while :; do
    if _start_locked_screen_is_locked "$uid" "$gid"; then
      _SL_LOCKED=1
      break
    fi
    if [[ -z "$_SL_TTY1_SID" ]] && sess_info="$(_start_locked_tty1_session)" && [[ "${sess_info#* }" == "$user "* ]]; then
      _SL_TTY1_SID="${sess_info%% *}"
    fi
    _start_locked_now_ms now_ms
    (( now_ms < deadline_ms )) || break
    _sl_run_interruptible sleep "$poll_interval" || return $?
  done

  if [[ $_SL_LOCKED -eq 0 ]]; then
    if [[ -z "$_SL_TTY1_SID" ]] && sess_info="$(_start_locked_tty1_session)" && [[ "${sess_info#* }" == "$user "* ]]; then
      _SL_TTY1_SID="${sess_info%% *}"
    fi
    log "The desktop of $user started on TTY1 but did not say within ${lock_timeout}s that it is locked, so it was ended and the normal prompt is back."
    return 1
  fi

  trap '' HUP INT TERM
  _sl_cleanup_runtime
  _SL_FINISHED=1
  trap - EXIT HUP INT TERM
  printf 'The desktop of %s runs on TTY1 and is locked.\n' "$user"
  printf 'Unlock it at the screen or with a remote desktop program.\n'
  return 0
}

# lightxdm-install --start-locked [--dry-run] ($1 = 1 for dry run).
run_start_locked() {
  local preview="${1:-0}" user="" entry="" uid="" gid="" problem=""
  if [[ $preview -eq 0 ]]; then
    check_root || return $?
  fi
  plan_install_owner 0 "$preview" || return 1
  # shellcheck disable=SC2154  # shared_login is scoped in main and updated by plan_install_owner
  if [[ $shared_login -eq 0 ]]; then
    log "$OWNER_NOTE Starting the desktop on TTY1 requires the machine login owner."
    return 1
  fi
  user="$DESKTOP_USER"
  if [[ -z "$user" || "$user" == -* || "$user" == *[!abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._-]* ]]; then
    log "ERROR: Invalid account name: $user"
    return 1
  fi
  if entry="$(getent -s files passwd "$user" 2>/dev/null)"; then
    IFS=: read -r _ _ uid gid _ <<<"${entry%%$'\n'*}"
  fi
  if ! problem="$(start_locked_problem "$user" "$uid" "$gid")"; then
    log "$problem"
    return 1
  fi
  if [[ $preview -eq 1 ]]; then
    preview_start_locked "$user"
    return 0
  fi
  if [[ ! -t 0 ]]; then
    log "--start-locked needs an interactive terminal to read your password; run it from a terminal (for example ssh -t ...)."
    return 1
  fi
  if [[ ! "$uid" =~ ^[1-9][0-9]*$ || ! "$gid" =~ ^[0-9]+$ ]]; then
    log "Cannot resolve UID and GID for $user from /etc/passwd."
    return 1
  fi

  authenticate_sudo 0 "$user"

  local had_xtrace=0 pw="" read_rc=0 chkpwd="${SESSION_ROOT:-}/usr/bin/unix_chkpwd"
  local pw_fd=""
  [[ $- != *x* ]] || { had_xtrace=1; set +x; }
  IFS= read -r -s -p "Password for $user (starts Plasma on TTY1, unlocks keyring, locks screen): " pw || read_rc=$?
  printf '\n' >&2
  if [[ $read_rc -ne 0 || -z "$pw" ]]; then
    pw=""
    unset pw
    (( had_xtrace == 0 )) || set -x
    log "No password entered; nothing was changed."
    return 1
  fi
  if ! printf '%s\0' "$pw" | "$chkpwd" "$user" nonull 2>/dev/null; then
    pw=""
    unset pw
    (( had_xtrace == 0 )) || set -x
    log "Wrong password for $user; nothing was changed."
    return 1
  fi

  exec {pw_fd}< <(printf '%s' "$pw")
  pw=""
  unset pw
  (( had_xtrace == 0 )) || set -x

  # When run as the CLI script, replace this shell with sudo so HUP/INT/TERM go directly to
  # sudo and its privileged child without an unprivileged middle process.
  if [[ "${BASH_SOURCE[${#BASH_SOURCE[@]}-1]}" == "$0" ]]; then
    exec <&"$pw_fd" {pw_fd}<&-
    _start_locked_sudo_script "$user" "$uid" "$gid"
  else
    local root_rc=0
    ( _start_locked_sudo_script "$user" "$uid" "$gid" ) <&"$pw_fd" || root_rc=$?
    exec {pw_fd}<&-
    return "$root_rc"
  fi
}
