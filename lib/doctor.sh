#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2025-2026 Eser KUBALI
# SPDX-License-Identifier: GPL-3.0-or-later
# lib/doctor.sh: Installer doctor reporting and check helpers

# Emit a diagnostic check as prose immediately when $1==0, or buffer (name, status, detail) when $1==1.
diag_record_check() {
  local json_mode="$1" name="$2" status="$3" detail="$4" prose_override="${5-}"
  # run_doctor sets DIAG_OWNER_SCOPE for a secondary user, as only the machine login owner can apply shared-state remedies,
  # and while an installed machine has no owner or an owner record that lightXDM cannot use, as nobody can apply them then.
  if [[ -n "${DIAG_OWNER_SCOPE:-}" && ( "$status" == warn || "$status" == fail ) ]]; then
    case "$name" in
      # gnome_pam_transfer_steps names the owner itself, and sudo runs its first step.
      "PAM GNOME session type") [[ "$detail" == *" --set-owner "* ]] || detail+="$DIAG_OWNER_SCOPE" ;;
      # Their sudo rm / sudo mv remedies are not gated by the owner check.
      "PAM rollback copy" | "PAM earlier rollback copy") ;;
      "PAM "* | "Display managers" | Autologin | "Disk password")
        detail+="$DIAG_OWNER_SCOPE"
        [[ -z "$prose_override" ]] || prose_override+="$DIAG_OWNER_SCOPE"
        ;;
    esac
  fi
  # --fix stops where --recover does; then the unfinished install does what the row asks for.
  if [[ -n "${DIAG_UNFINISHED_DE:-}" && "$detail" == *"$install_cmd --fix"* && "$recover_cmd" != "$install_cmd --recover"* ]]; then
    detail="${detail//"$install_cmd --fix$fix_de_arg"/"$install_cmd --de <id>"}"
  fi
  # While no saved desktop fills a remedy's --de <id>, the desktop of an unfinished install does. A plain install finishes
  # that one, so it carries the note of the Install state row.
  if [[ -n "${DIAG_UNFINISHED_DE:-}" && "$detail" == *"--de <id>"* ]]; then
    detail="${detail//"$install_cmd --de <id>"/"$(install_de_command "$install_cmd" "$DIAG_UNFINISHED_DE") $PENDING_OPTIONS_NOTE"}"
    detail="${detail//"--de <id>"/"--de $DIAG_UNFINISHED_DE"}"
  fi
  if [[ $json_mode -eq 1 ]]; then
    _DIAG_CHECKS+=("$name" "$status" "$detail")
    return 0
  fi
  [[ "${DIAG_PROBLEMS_ONLY:-0}" == 0 || "$status" == warn || "$status" == fail ]] || return 0
  if [[ -n "$prose_override" ]]; then
    printf '%s: %s\n' "$name" "$prose_override"
    return 0
  fi
  local label="$status"
  case "$status" in
    warn) label="WARN" ;;
    fail) label="FAIL" ;;
  esac
  if [[ -n "$detail" ]]; then
    printf '%s: %s (%s)\n' "$name" "$label" "$detail"
  else
    printf '%s: %s\n' "$name" "$label"
  fi
}

# Record the same next-boot check for --preflight and --doctor.
diag_tty1_getty() {
  local state="" detail=""
  if tty1_getty_ready state detail; then
    diag_record_check "$1" "getty@tty1.service" "ok" "$state"
  else
    diag_record_check "$1" "getty@tty1.service" "fail" "$state — $detail"
    return 1
  fi
}

# Record the same system-locale warning for --preflight and --doctor.
diag_system_locale() {
  local missing_locale="" msg=""
  if ! check_system_locale missing_locale; then
    printf -v msg "locale '%s' not generated — uncomment it in /etc/locale.gen, then sudo locale-gen" "$missing_locale"
    diag_record_check "$1" "System locale" "warn" "$msg"
    return 1
  fi
}

# Record the same kernel-module warning for --preflight and --doctor.
diag_kernel_modules() {
  local msg=""
  if ! check_kernel_modules msg; then
    diag_record_check "$1" "Kernel modules" "warn" "$msg"
    return 1
  fi
}

# Record the same NVIDIA DRM modeset warning for --preflight and --doctor.
diag_nvidia_drm_modeset() {
  if nvidia_drm_modeset_is_off; then
    diag_record_check "$1" "NVIDIA DRM modeset" "warn" \
      'nvidia_drm modeset is off — add nvidia_drm.modeset=1 to the kernel command line or an options line in /etc/modprobe.d'
    return 1
  fi
}

# Print "checks" JSON array property from flat (name, status, detail) triples in $@.
print_diag_checks_json() {
  local count=0 comma=""
  printf '  "checks": [\n'
  while [[ $# -ge 3 ]]; do
    json_printf "$comma"'    {"name": %s, "status": %s, "detail": %s}' "$1" "$2" "$3"
    comma=$',\n'
    shift 3
    count=$((count + 1))
  done
  if [[ $count -gt 0 ]]; then
    printf '\n'
  fi
  printf '  ]\n'
}

# Warn-only environment checks (session wrapper, auto-start delay, crash window, keymap, locale, kernel modules,
# NVIDIA DRM modeset and Xauthority), updating run_doctor's locals through dynamic scope.
doctor_check_environment() {
  # The login hooks skip a session wrapper, delay, or crash-window file they cannot trust with a stderr warning the desktop covers at
  # once, so the feature silently stays off or defaults; wrapper and crash-window checks run below real, searchable directories, and
  # a present autostart-delay under a symlinked parent is warned here too so --doctor matches the hook's classification.
  local delay_file="${HOME:-}/.config/lightxdm/autostart-delay" delay_fix=""
  if [[ -n "${HOME:-}" && -d "$HOME/.config" && ! -L "$HOME/.config" && -x "$HOME/.config" &&
    -d "$HOME/.config/lightxdm" && ! -L "$HOME/.config/lightxdm" && -x "$HOME/.config/lightxdm" ]]; then
    local wrapper_file="$HOME/.config/lightxdm/session-wrapper" wrapper_fix=""
    if [[ "$(session_wrapper_state)" == ignored ]]; then
      if [[ -L "$wrapper_file" ]]; then
        wrapper_fix="replace the link with the file it points to"
      elif [[ ! -f "$wrapper_file" ]]; then
        wrapper_fix="move it aside: $(move_aside_cmd "$wrapper_file" .off)"
      else
        perm_fix u+x "$wrapper_file"
        wrapper_fix="$PERM_ADVICE"
      fi
      printf -v diag_msg '%s is not a regular executable file you own, so the login hooks skip it — %s' "$wrapper_file" "$wrapper_fix"
      diag_record_check "$json_mode" "Session wrapper" "warn" "$diag_msg"
      warnings=$((warnings + 1))
    fi
    if [[ "$(autostart_delay_state)" == ignored ]]; then
      if [[ -L "$delay_file" ]]; then
        delay_fix="replace the link: $install_cmd --autostart-delay off$home_wait, then $install_cmd --autostart-delay 5"
      elif [[ ! -f "$delay_file" ]]; then
        delay_fix="move it aside: $(move_aside_cmd "$delay_file" .off)"
      elif [[ ! -r "$delay_file" ]]; then
        perm_fix u+r "$delay_file"
        delay_fix="$PERM_ADVICE"
      else
        delay_fix="fix with: $install_cmd --autostart-delay 5$home_wait (or --autostart-delay off)"
      fi
      printf -v diag_msg '%s is ignored: its first line must be a whole number of seconds from 1 to 30 — %s' "$delay_file" "$delay_fix"
      diag_record_check "$json_mode" "Auto-start delay" "warn" "$diag_msg"
      warnings=$((warnings + 1))
    fi
    local window_file="$HOME/.config/lightxdm/crash-window" window_fix=""
    if [[ "$(crash_window_state)" == ignored ]]; then
      if [[ -L "$window_file" ]]; then
        window_fix="replace the link: $install_cmd --crash-window default$home_wait, then $install_cmd --crash-window 60"
      elif [[ ! -f "$window_file" ]]; then
        window_fix="move it aside: $(move_aside_cmd "$window_file" .off)"
      elif [[ ! -r "$window_file" ]]; then
        perm_fix u+r "$window_file"
        window_fix="$PERM_ADVICE"
      else
        window_fix="fix with: $install_cmd --crash-window 60$home_wait (or --crash-window default)"
      fi
      printf -v diag_msg '%s is ignored (using 30s): its first line must be a whole number of seconds from 30 to 300 — %s' "$window_file" "$window_fix"
      diag_record_check "$json_mode" "Crash window" "warn" "$diag_msg"
      warnings=$((warnings + 1))
    fi
  elif [[ -n "${HOME:-}" && ( -L "$HOME/.config" || -L "$HOME/.config/lightxdm" ) ]]; then
    local delay_sym_parent="$HOME/.config/lightxdm"
    [[ ! -L "$HOME/.config" ]] || delay_sym_parent="$HOME/.config"
    if [[ "$(autostart_delay_state)" == ignored ]]; then
      printf -v diag_msg '%s is ignored: %s is a symlink — make %s a real directory, then re-run' \
        "$delay_file" "$delay_sym_parent" "$delay_sym_parent"
      diag_record_check "$json_mode" "Auto-start delay" "warn" "$diag_msg"
      warnings=$((warnings + 1))
    fi
  fi

  if ! check_console_keymap diag_msg "$de" "$expected_mode"; then
    diag_record_check "$json_mode" "Console keymap" "warn" "$diag_msg"
    warnings=$((warnings + 1))
  fi

  diag_system_locale "$json_mode" || warnings=$((warnings + 1))

  diag_kernel_modules "$json_mode" || warnings=$((warnings + 1))

  local doctor_wayland_target=0
  if [[ -n "$de" ]]; then
    is_wayland_target "$de" && doctor_wayland_target=1
  elif [[ "$active_launcher" == "$wl" ]]; then
    doctor_wayland_target=1
  fi
  if [[ $doctor_wayland_target -eq 1 ]]; then
    diag_nvidia_drm_modeset "$json_mode" || warnings=$((warnings + 1))
  fi

  local doctor_x11_target=0
  if [[ -n "$de" ]]; then
    is_x11_target "$de" && doctor_x11_target=1
  elif [[ "$expected_mode" == x11 || "$active_launcher" == "$xi" ]]; then
    doctor_x11_target=1
  fi
  if [[ $doctor_x11_target -eq 1 ]] && ! check_xauthority diag_msg; then
    local xauth_wait="${dm_wait:-$home_wait}"
    if [[ -n "$fix_de_arg" || -n "$xauth_wait" ]]; then
      local xauth_fix_from=" — run $install_cmd --fix to "
      if [[ "$diag_msg" == *"$xauth_fix_from"* ]]; then
        diag_msg="${diag_msg%"$xauth_fix_from"*} — run $install_cmd --fix$fix_de_arg to ${diag_msg##*"$xauth_fix_from"}$xauth_wait"
      fi
    fi
    if [[ "$recover_cmd" != "$install_cmd --recover"* ]]; then
      # --fix stops until the unfinished install is finished, and that install leaves the lock alone.
      diag_msg="${diag_msg/"run $install_cmd --fix$fix_de_arg to "/"finish the install that Install state says to re-run, then run $install_cmd --doctor again to "}"
    fi
    diag_record_check "$json_mode" "Xauthority" "warn" "$diag_msg"
    warnings=$((warnings + 1))
  fi
  # Info, not warn: an installed light-locker need not be the locker in use.
  if light_locker_target "$de" && light_locker_note diag_msg; then
    diag_record_check "$json_mode" "Screen lock note" "info" "$diag_msg" "$diag_msg"
  fi
}

# Resolve which log source the TTY1 desktop setup writes to:
#   SESSION_LOG_KIND: tag | user | xorg | none
#   SESSION_LOG_PATH: XDG_DATA_HOME-aware Xorg.0.log path when SESSION_LOG_KIND=xorg, else empty
#   SESSION_LOG_USER_JOURNAL: 1 when Plasma, GNOME, or uwsm start logs to the systemd user journal, else 0
session_log_source() {
  local de="${1:-}" active_launcher="${2:-}" expected_mode="${3:-}"
  local wl="$HOME/.wayland-session" xi="$HOME/.xinitrc"
  local journal_marker="$HOME/.config/lightxdm/session-journal"
  local exec_line="" words=() names=""

  SESSION_LOG_KIND="none"
  SESSION_LOG_PATH=""
  SESSION_LOG_USER_JOURNAL=0

  # Plasma, GNOME and a uwsm-managed compositor run as systemd user services, so a crash is in the user journal
  # already. The desktop's name (gnome-classic in a start script is GNOME too) or the active launcher's last exec command
  # tells: a bundled launcher's command names its desktop when none is saved, and uwsm start counts with any target
  # (unwrap_uwsm_start_exec fails on default and select). As in the other exec-line parsers, read -a joins a path's
  # printf %q escapes as the shell does (it fails on a trailing backslash, but keeps the words).
  if [[ "$active_launcher" == "$wl" && -f "$wl" && -r "$wl" ]]; then
    exec_line="$(template_session_exec "$wl")"
  fi
  # shellcheck disable=SC2162
  read -a words <<<"$exec_line" || :
  names=" ${words[*]##*/} "
  if [[ "$de" == plasma* || "$de" == gnome* || "$names" == *" gnome-session "* || "$names" == *" startplasma-wayland "* ||
    ( ( "${words[0]:-}" == uwsm || "${words[0]:-}" == */uwsm ) && "${words[1]:-}" == start ) ]]; then
    SESSION_LOG_USER_JOURNAL=1
  fi

  if home_target_parent_is_safe "$journal_marker" && [[ -e "$journal_marker" ]]; then
    SESSION_LOG_KIND="tag"
  elif [[ $SESSION_LOG_USER_JOURNAL -eq 1 ]]; then
    SESSION_LOG_KIND="user"
  elif [[ "$expected_mode" == x11 || ( -z "$expected_mode" && ( "$active_launcher" == "$xi" || "$active_launcher" == startx ) ) ]]; then
    SESSION_LOG_KIND="xorg"
    if [[ -n "${XDG_DATA_HOME:-}" && "${XDG_DATA_HOME}" == /* ]]; then
      SESSION_LOG_PATH="${XDG_DATA_HOME%/}/xorg/Xorg.0.log"
    else
      SESSION_LOG_PATH="${HOME%/}/.local/share/xorg/Xorg.0.log"
    fi
  fi
}

# An active marker has a timestamp when it is a regular file or a link with an existing target.
pause_marker_has_timestamp() {
  [[ -e "$1" && ( -L "$1" || -f "$1" ) ]]
}

# Set the caller's de, active_launcher and expected_mode to the desktop whose start file TTY1 runs now. The saved one can be
# another: --recover --de leaves it as it is. Without a start file nothing changes.
tty1_started_desktop() {
  local named="" marker="$HOME/.config/lightxdm/no-autostart"
  # A ~/.wayland-session switched off after the pause is the start file that crashed.
  if [[ -f "$HOME/.wayland-session" ]] &&
    { [[ -x "$HOME/.wayland-session" ]] || { pause_marker_has_timestamp "$marker" &&
      [[ $(stat -Lc %Z -- "$HOME/.wayland-session" 2>/dev/null || echo 0) -gt $(stat -c %Y -- "$marker" 2>/dev/null || echo 0) ]]; }; }; then
    active_launcher="$HOME/.wayland-session"
    expected_mode="wayland"
    named="$(start_script_de "$active_launcher" 2>/dev/null)" || named=""
    de="${named:-$de}"
  elif [[ -f "$HOME/.xinitrc" ]] && command -v startx >/dev/null 2>&1; then
    active_launcher="$HOME/.xinitrc"
    expected_mode="x11"
    de=""
  fi
}

# Print the log of the last TTY1 desktop start from the source this setup writes to,
# anchored on ~/.config/lightxdm/no-autostart when present, else this boot's last 50 lines.
# Read-only, needs no sudo, writes nothing, and exits 0 when a log was printed or 1 otherwise.
run_session_log() {
  local LC_ALL=C
  check_home_dir_safe || return 1

  local config_dir="${HOME%/}/.config"
  local lightxdm_dir="$config_dir/lightxdm"
  local marker="$lightxdm_dir/no-autostart"
  local parent_rc=0
  home_target_parent_is_safe "$marker" || parent_rc=$?
  if [[ $parent_rc -eq 1 ]]; then
    log "Refusing unsafe directory path: $PATH_ISSUE_AT is a symlink; lightXDM skips symlinks there."
    return 1
  elif [[ $parent_rc -eq 2 ]]; then
    log "Refusing unsafe directory path: $PATH_ISSUE_AT is not a directory."
    return 1
  fi
  if [[ -d "$config_dir" && ! -x "$config_dir" ]]; then
    log "Refusing unsafe directory path: $config_dir is not searchable."
    return 1
  fi
  if [[ -d "$lightxdm_dir" && ! -x "$lightxdm_dir" ]]; then
    log "Refusing unsafe directory path: $lightxdm_dir is not searchable."
    return 1
  fi

  local de="" template="" expected_mode="" active_launcher=""
  de="$(saved_install_de 2>/dev/null)" || de=""
  tty1_started_desktop
  if [[ -z "$active_launcher" ]] && command -v startx >/dev/null 2>&1; then
    active_launcher="startx"
  fi
  if [[ -z "$expected_mode" && -n "$de" ]] && template="$(xinitrc_template "$de" 2>/dev/null)"; then
    if [[ "${template##*/}" == .wayland-session-* ]]; then
      expected_mode="wayland"
    else
      expected_mode="x11"
    fi
  fi

  local SESSION_LOG_KIND="" SESSION_LOG_PATH=""
  # shellcheck disable=SC2034  # scoped for session_log_source
  local SESSION_LOG_USER_JOURNAL=0
  session_log_source "$de" "$active_launcher" "$expected_mode"

  if [[ "$SESSION_LOG_KIND" == none ]]; then
    log "No session log source applies for this setup; enable journal capture for next start: $(script_cmd install.sh) --session-journal on"
    return 1
  fi

  local has_marker=0 marker_mtime="" crash_window=30 since=0 until=0
  local since_iso="" until_iso="" marker_iso=""
  # For a live link, stat the link itself: its target can be shared or older than this pause.
  if pause_marker_has_timestamp "$marker"; then
    marker_mtime="$(stat -c %Y -- "$marker" 2>/dev/null)" || marker_mtime=""
    if [[ "$marker_mtime" =~ ^[0-9]+$ ]]; then
      has_marker=1
      crash_window="$(crash_window_seconds)"
      # The start block counts 25 s longer after a login without a graphics device.
      since=$((marker_mtime - crash_window - 30))
      (( since >= 0 )) || since=0
      until=$((marker_mtime + 5))
      since_iso="$(date -u -d "@$since" +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || printf '@%s' "$since")"
      until_iso="$(date -u -d "@$until" +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || printf '@%s' "$until")"
      marker_iso="$(date -u -d "@$marker_mtime" +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || printf '@%s' "$marker_mtime")"
    fi
  fi

  case "$SESSION_LOG_KIND" in
    tag)
      if ! command -v journalctl >/dev/null 2>&1; then
        log "journalctl is not available on PATH."
        return 1
      fi
      if [[ $has_marker -eq 1 ]]; then
        printf 'Session log: journalctl -t lightxdm (window %s..%s, anchored on %s, crash window %ss)\n' \
          "$since_iso" "$until_iso" "$marker" "$crash_window"
        # Every account can write to the journal under this tag.
        journalctl --no-pager -o short-iso -t lightxdm _UID="$EUID" --since "@$since" --until "@$until" || return 1
      else
        printf 'Session log: journalctl -t lightxdm (current boot, last 50 lines)\n'
        journalctl --no-pager -o short-iso -t lightxdm _UID="$EUID" -b -n 50 || return 1
      fi
      ;;
    user)
      if ! command -v journalctl >/dev/null 2>&1; then
        log "journalctl is not available on PATH."
        return 1
      fi
      if [[ $has_marker -eq 1 ]]; then
        printf 'Session log: journalctl --user (window %s..%s, anchored on %s, crash window %ss)\n' \
          "$since_iso" "$until_iso" "$marker" "$crash_window"
        journalctl --user --no-pager --since "@$since" --until "@$until" || return 1
      else
        printf 'Session log: journalctl --user (current boot, last 50 lines)\n'
        journalctl --user --no-pager -b -n 50 || return 1
      fi
      ;;
    xorg)
      if [[ "$SESSION_LOG_PATH" == *$'\n'* || "$SESSION_LOG_PATH/" == */../* ]]; then
        log "Refusing unsafe Xorg log path: $SESSION_LOG_PATH"
        return 1
      fi
      if [[ "$SESSION_LOG_PATH" == "${HOME%/}/"* ]]; then
        local xorg_parent_rc=0
        home_target_parent_is_safe "$SESSION_LOG_PATH" || xorg_parent_rc=$?
        if [[ $xorg_parent_rc -eq 1 ]]; then
          log "Refusing unsafe directory path: $PATH_ISSUE_AT is a symlink; lightXDM skips symlinks there."
          return 1
        elif [[ $xorg_parent_rc -eq 2 ]]; then
          log "Refusing unsafe directory path: $PATH_ISSUE_AT is not a directory."
          return 1
        fi
      elif [[ -n "${XDG_DATA_HOME:-}" && -L "${XDG_DATA_HOME%/}" ]]; then
        log "Refusing unsafe directory path: ${XDG_DATA_HOME%/} is a symlink; lightXDM skips symlinks there."
        return 1
      elif [[ -L "${SESSION_LOG_PATH%/*}" ]]; then
        log "Refusing unsafe directory path: ${SESSION_LOG_PATH%/*} is a symlink; lightXDM skips symlinks there."
        return 1
      fi
      if [[ -L "$SESSION_LOG_PATH" ]]; then
        log "Refusing unsafe Xorg log path: $SESSION_LOG_PATH is a symlink."
        return 1
      elif [[ ! -e "$SESSION_LOG_PATH" ]]; then
        log "No Xorg log found at $SESSION_LOG_PATH."
        return 1
      elif [[ ! -f "$SESSION_LOG_PATH" ]]; then
        log "Refusing unsafe Xorg log path: $SESSION_LOG_PATH is not a regular file."
        return 1
      elif [[ ! -r "$SESSION_LOG_PATH" ]]; then
        log "Cannot read Xorg log: $SESSION_LOG_PATH."
        return 1
      fi
      if ! command -v tail >/dev/null 2>&1; then
        log "tail is not available on PATH."
        return 1
      fi
      local xorg_old="${SESSION_LOG_PATH}.old" xorg_mtime=""
      local -a xorg_files=("$SESSION_LOG_PATH")
      if [[ $has_marker -eq 1 ]]; then
        xorg_mtime="$(stat -c %Y -- "$SESSION_LOG_PATH" 2>/dev/null)" || xorg_mtime=""
        if [[ "$xorg_mtime" =~ ^[0-9]+$ ]] && (( marker_mtime < xorg_mtime )); then
          if [[ -L "$xorg_old" ]]; then
            log "Refusing unsafe Xorg log path: $xorg_old is a symlink."
            return 1
          elif [[ -f "$xorg_old" && -r "$xorg_old" ]]; then
            xorg_files=("$xorg_old" "$SESSION_LOG_PATH")
          fi
        fi
      fi
      if [[ $has_marker -eq 1 ]]; then
        if [[ ${#xorg_files[@]} -gt 1 ]]; then
          printf 'Session log: %s, %s (last 50 lines each; marker %s at %s predates %s)\n' \
            "$xorg_old" "$SESSION_LOG_PATH" "$marker" "$marker_iso" "$SESSION_LOG_PATH"
        else
          printf 'Session log: %s (last 50 lines; anchored on %s at %s)\n' \
            "$SESSION_LOG_PATH" "$marker" "$marker_iso"
        fi
      else
        printf 'Session log: %s (last 50 lines)\n' "$SESSION_LOG_PATH"
      fi
      tail -n 50 -- "${xorg_files[@]}" || return 1
      ;;
  esac
}

# Auto-start pause and status checks (config directories, no-autostart marker, kernel skip and
# recent launch attempts), updating run_doctor's locals through dynamic scope.
doctor_check_autostart() {
  # shellcheck disable=SC2034  # session_log_source also sets SESSION_LOG_PATH, which only --session-log reads
  local SESSION_LOG_KIND="" SESSION_LOG_PATH="" SESSION_LOG_USER_JOURNAL=0 pause_user_log="" pause_log_alt=""
  local de="$de" active_launcher="$active_launcher" expected_mode="$expected_mode"
  tty1_started_desktop
  session_log_source "$de" "$active_launcher" "$expected_mode"
  if [[ $SESSION_LOG_USER_JOURNAL -eq 1 ]]; then
    pause_user_log="check journalctl --user -b (-b -1 after a reboot); "
  fi
  if [[ "$SESSION_LOG_KIND" != none ]]; then
    pause_log_alt=" (or read it: $install_cmd --session-log$home_wait)"
  fi
  # shellcheck disable=SC2088 # literal home-relative display path for user instructions
  local pause_xorg_log='~/.local/share/xorg/Xorg.0.log'
  if [[ -n "${XDG_DATA_HOME:-}" && "${XDG_DATA_HOME}" == /* ]]; then
    pause_xorg_log="${XDG_DATA_HOME%/}/xorg/Xorg.0.log"
  fi

  if [[ -L "$HOME/.config" || ( -e "$HOME/.config" && ! -d "$HOME/.config" ) ]]; then
    diag_record_check "$json_mode" "Auto-start pause" "fail" "$HOME/.config is not a real directory; lightXDM skips symlinks there"
    issues=$((issues + 1))
  elif [[ -d "$HOME/.config" && ! -x "$HOME/.config" ]]; then
    perm_fix u+rx "$HOME/.config"
    diag_record_check "$json_mode" "Auto-start pause" "fail" "$HOME/.config is unsearchable$PERM_OWNER — $PERM_ADVICE"
    issues=$((issues + 1))
  elif [[ -L "$HOME/.config/lightxdm" || ( -e "$HOME/.config/lightxdm" && ! -d "$HOME/.config/lightxdm" ) ]]; then
    diag_record_check "$json_mode" "Auto-start pause" "fail" "$HOME/.config/lightxdm is not a real directory; lightXDM skips symlinks there"
    issues=$((issues + 1))
  elif [[ -d "$HOME/.config/lightxdm" && ! -x "$HOME/.config/lightxdm" ]]; then
    perm_fix u+rx "$HOME/.config/lightxdm"
    diag_record_check "$json_mode" "Auto-start pause" "fail" "$HOME/.config/lightxdm is unsearchable$PERM_OWNER — $PERM_ADVICE"
    issues=$((issues + 1))
  elif [[ -e "$HOME/.config/lightxdm/no-autostart" ]]; then
    # The remedy --recover and --fix give when they refuse a marker they cannot delete (check_pause_marker_removable);
    # the permission fix comes first, as --session-journal on needs it too.
    # shellcheck disable=SC2088 # literal home-relative display path for user instructions
    local PAUSE_RESUME="" PAUSE_FIRST="" pause_head='~/.config/lightxdm/no-autostart disables TTY1 auto-start' pause_first=""
    pause_marker_remedy
    if [[ -n "$PAUSE_FIRST" ]]; then
      pause_head+=" and $HOME/.config/lightxdm is not writable$PERM_OWNER"
      pause_first="first $PAUSE_FIRST; "
    fi
    # A wrapper the login hooks run in front of the launcher can be what crashed, so the advice names it too.
    if [[ "$(session_wrapper_state)" == usable ]]; then
      pause_first+="suspect the session wrapper (disable it: $(move_aside_cmd "$HOME/.config/lightxdm/session-wrapper" .off)); "
    fi
    # The advice keeps its own order (journal capture, then X11's Xorg log); --session-log prefers the user journal.
    # --resume-autostart checks the launcher of the saved desktop, so it stops when none is saved.
    local pause_resume_alt=""
    if [[ -n "$saved_de" ]] && pause_marker_has_timestamp "$HOME/.config/lightxdm/no-autostart"; then
      pause_resume_alt=" (or: $install_cmd --resume-autostart$home_wait, which checks the launcher first)"
    fi
    if [[ -e "$HOME/.config/lightxdm/session-journal" ]]; then
      diag_record_check "$json_mode" "Auto-start pause" "fail" "$pause_head — ${pause_first}${pause_user_log}check logs: journalctl -b -t lightxdm$pause_log_alt, then resume: $PAUSE_RESUME$pause_resume_alt"
    elif [[ "$expected_mode" == x11 || ( -z "$expected_mode" && "$active_launcher" == "$xi" ) ]]; then
      printf -v diag_msg '%s — %scheck %s%s (or enable journal capture for next start: %s --session-journal on%s), then resume: %s%s' "$pause_head" "$pause_first" "$pause_xorg_log" "$pause_log_alt" "$install_cmd" "$home_wait" "$PAUSE_RESUME" "$pause_resume_alt"
      diag_record_check "$json_mode" "Auto-start pause" "fail" "$diag_msg"
    else
      diag_record_check "$json_mode" "Auto-start pause" "fail" "$pause_head — ${pause_first}${pause_user_log}session journal capture is off (enable for next start: $install_cmd --session-journal on$home_wait)$pause_log_alt, then resume: $PAUSE_RESUME$pause_resume_alt"
    fi
    issues=$((issues + 1))
  else
    local crash_window=30 recent_count=0
    crash_window="$(crash_window_seconds)"
    recent_count="$(recent_launch_attempts_count "$crash_window")"
    if kernel_autostart_skipped; then
      diag_record_check "$json_mode" "Auto-start status" "warn" "lightxdm.autostart=0 is on this boot's kernel command line, so TTY1 starts no desktop — boot without it (remove it from the boot loader entry if it is saved there)"
      warnings=$((warnings + 1))
    elif [[ $recent_count -gt 0 ]]; then
      if [[ -e "$HOME/.config/lightxdm/session-journal" ]]; then
        printf -v diag_msg '%d launch attempt(s) in last %ss — %scheck logs: journalctl -b -t lightxdm%s' "$recent_count" "$crash_window" "$pause_user_log" "$pause_log_alt"
      elif [[ "$expected_mode" == x11 || ( -z "$expected_mode" && "$active_launcher" == "$xi" ) ]]; then
        printf -v diag_msg '%d launch attempt(s) in last %ss — check %s%s (or enable journal capture for next start: %s --session-journal on%s)' "$recent_count" "$crash_window" "$pause_xorg_log" "$pause_log_alt" "$install_cmd" "$home_wait"
      else
        printf -v diag_msg '%d launch attempt(s) in last %ss — %ssession journal capture is off (enable for next start: %s --session-journal on%s)%s' "$recent_count" "$crash_window" "$pause_user_log" "$install_cmd" "$home_wait" "$pause_log_alt"
      fi
      diag_record_check "$json_mode" "Auto-start status" "warn" "$diag_msg"
      warnings=$((warnings + 1))
    else
      diag_record_check "$json_mode" "Auto-start status" "ok" "not paused"
    fi
  fi
}

# Boot and login checks (getty@tty1.service, display managers, systemd availability, autologin
# and return-to-shell marker), updating run_doctor's locals through dynamic scope.
doctor_check_boot() {
  if command -v systemctl >/dev/null 2>&1; then
    diag_tty1_getty "$json_mode" || issues=$((issues + 1))

    if [[ -n "$dm_state_bad" ]]; then
      if [[ ${#enabled_dms[@]} -gt 0 ]]; then
        printf -v diag_msg '%s enabled (%s)' "${enabled_dms[*]}" "$dm_state_bad"
      else
        diag_msg="$dm_state_bad"
      fi
      diag_record_check "$json_mode" "Display managers" "fail" "$diag_msg"
      issues=$((issues + 1))
    elif [[ -n "$dm_unit_what" ]]; then
      # --fix stops until the unit file, mask or unrestorable link has been dealt with.
      printf -v diag_msg '%s — %s' "$dm_unit_what" "$dm_unit_fix"
      diag_record_check "$json_mode" "Display managers" "fail" "$diag_msg"
      issues=$((issues + 1))
    elif [[ ${#enabled_dms[@]} -gt 0 && $installed_any -eq 0 && -z "$DIAG_OWNER_SCOPE" ]]; then
      # Right before the first install, and after the uninstall that gave it back: --preflight's words, and no command.
      printf -v diag_msg '%s enabled (install will disable cleanly; uninstall restores)' "${enabled_dms[*]}"
      diag_record_check "$json_mode" "Display managers" "info" "$diag_msg" "$diag_msg"
    elif [[ ${#enabled_dms[@]} -gt 0 ]]; then
      local dm_disable_units="" dm_relink="" dm_relink_unit dm_relink_target=""
      printf -v dm_disable_units '%s.service ' "${enabled_dms[@]}"
      # Like --fix, the manual command links external unit files back after disabling them.
      # Only the install and --fix record the units for uninstall.
      for dm_relink_unit in "${enabled_dms[@]}"; do
        ! linked_unit_file "$dm_relink_unit.service" "" dm_relink_target || printf -v dm_relink '%s %q' "$dm_relink" "$dm_relink_target"
      done
      [[ -z "$dm_relink" ]] || dm_relink=" && sudo systemctl link --$dm_relink"
      # --fix records the unit so uninstall.sh can re-enable it; without a matching saved desktop, name --de.
      if [[ -n "$de" && "$recover_cmd" == "$install_cmd --recover"* ]]; then
        printf -v diag_msg '%s enabled — disable with: %s --fix%s%s (or: sudo systemctl disable %s%s)' "${enabled_dms[*]}" "$install_cmd" "$fix_de_arg" "$home_wait" "${dm_disable_units% }" "$dm_relink"
      elif [[ -n "$DIAG_UNFINISHED_DE" ]]; then
        # A manual disable now would leave the unit out of the record that the install writes for uninstall.sh.
        printf -v diag_msg '%s enabled — the install that Install state says to re-run disables each enabled display manager and records it for uninstall.sh' "${enabled_dms[*]}"
      else
        # So would one while no desktop is recorded.
        printf -v diag_msg '%s enabled — disable with: %s --de <id>%s (the install records each one for uninstall.sh)' "${enabled_dms[*]}" "$install_cmd" "$home_wait"
      fi
      diag_record_check "$json_mode" "Display managers" "fail" "$diag_msg"
      issues=$((issues + 1))
    elif [[ $dm_state_unreadable -eq 1 ]]; then
      printf -v diag_msg '%s: unknown (needs root)' "$DM_STATE_FILE"
      diag_record_check "$json_mode" "Display managers" "warn" "$diag_msg"
      warnings=$((warnings + 1))
    else
      diag_record_check "$json_mode" "Display managers" "ok" "none enabled"
    fi
  else
    diag_record_check "$json_mode" "systemd checks" "warn" "systemctl not available"
    warnings=$((warnings + 1))
  fi

  # As --status words it: no mv, since only uninstall.sh knows whether a re-enabled display manager takes the link.
  local dm_moved="$DISPLAY_MANAGER_LINK.lightxdm-moved"
  if [[ -f "$dm_moved" && -s "$dm_moved" ]]; then
    if [[ ! -e "$DISPLAY_MANAGER_LINK" && ! -L "$DISPLAY_MANAGER_LINK" ]]; then
      printf -v diag_msg '%s (to use that display manager again, uninstall lightXDM; uninstall.sh prints the command that moves it back when no other display manager takes its place; to drop it instead: sudo rm -- %q)' "$dm_moved" "$dm_moved"
    else
      printf -v diag_msg '%s (display-manager.service now exists, so do not move this one back over it; to drop it: sudo rm -- %q)' "$dm_moved" "$dm_moved"
    fi
    diag_record_check "$json_mode" "Display manager moved aside" "info" "$diag_msg" "$diag_msg"
  fi

  local autologin_out auto_line auto_state="disabled" auto_user="" auto_warnings=() auto_notes=()
  local auto_needs_root=0 auto_login_needs_root=0 auto_account_fail=0 auto_other_notes=() auto_warn auto_preset_user=""
  autologin_out="$(env OVERRIDE_DIR="$AUTOLOGIN_DROPIN_DIR" LOGIN_FILE="$LOGIN_FILE" bash "$SCRIPT_DIR/enable-autologin.sh" --status 2>&1 || true)"
  while IFS= read -r auto_line || [[ -n "$auto_line" ]]; do
    [[ -n "$auto_line" ]] || continue
    if [[ "$auto_line" =~ ^enabled\ for\ ([^[:space:]]+)\ \(.*\)$ ]]; then
      auto_state="enabled"
      auto_user="${BASH_REMATCH[1]}"
    elif [[ "$auto_line" == disabled ]]; then
      auto_state="disabled"
    elif [[ "$auto_line" == "preset user "* ]]; then
      read -r _ _ auto_preset_user _ <<<"$auto_line"
    elif [[ "$auto_line" == "Warning: autologin account "* || "$auto_line" == "Warning: "*"switch the preset user on again with: "* ]]; then
      auto_warnings+=("${auto_line#Warning: }")
      auto_account_fail=1
    elif [[ "$auto_line" == Warning:\ * ]]; then
      auto_warnings+=("${auto_line#Warning: }")
    elif [[ "$auto_line" == Note:\ * ]]; then
      auto_notes+=("$auto_line")
    fi
  done <<<"$autologin_out"
  local note_item
  for note_item in "${auto_notes[@]}"; do
    if autologin_note_needs_root "$note_item"; then
      auto_needs_root=1
    elif [[ "$note_item" == "Note: cannot read $LOGIN_FILE;"* ]]; then
      auto_login_needs_root=1
    else
      auto_other_notes+=("${note_item#Note: }")
    fi
  done
  local has_keyring_auto_warn=0
  for auto_warn in "${auto_warnings[@]}"; do
    if [[ "$auto_warn" == *"PAM keyring"* ]]; then
      has_keyring_auto_warn=1
      break
    fi
  done
  local auto_details=("${auto_warnings[@]}")
  if [[ "$auto_state" == enabled ]]; then
    # An encrypted systemd-homed home is unlocked by the login password, which
    # passwordless autologin never supplies; flag it even for drop-ins written
    # before enable-autologin.sh learned to warn about it.
    if [[ -n "$auto_user" ]] && command -v homectl >/dev/null 2>&1 && homectl inspect "$auto_user" >/dev/null 2>&1; then
      local homed_cmd="$install_cmd --login-mode password$fix_de_arg$home_wait"
      auto_details+=("managed by systemd-homed; its home may not unlock with passwordless autologin — switch with: $homed_cmd")
    fi
    if [[ $has_keyring_auto_warn -eq 0 && ( -n "$pam_expected" || $keyring_configured -eq 1 ) ]]; then
      if [[ ${#auto_details[@]} -eq 0 && $auto_needs_root -eq 0 && ${#auto_other_notes[@]} -eq 0 ]]; then
        printf -v diag_msg 'enabled for %s while PAM keyring is configured; autologin leaves keyring locked — disable with: %s --disable' "$auto_user" "$(script_cmd enable-autologin.sh)"
        diag_record_check "$json_mode" "Autologin" "warn" "$diag_msg"
        warnings=$((warnings + 1))
        auto_state="handled"
      else
        auto_details+=("PAM keyring is configured; autologin leaves keyring locked — disable with: $(script_cmd enable-autologin.sh) --disable")
      fi
    fi
    if [[ "$auto_state" == enabled ]]; then
      [[ $auto_needs_root -eq 1 ]] && auto_details+=("$AUTOLOGIN_DROPIN_DIR: unknown (needs root)")
      [[ $auto_login_needs_root -eq 1 && -z "$pam_expected" && $keyring_configured -eq 0 ]] && auto_details+=("$LOGIN_FILE: unknown (needs root)")
      [[ ${#auto_other_notes[@]} -gt 0 ]] && auto_details+=("${auto_other_notes[@]}")
      if [[ ${#auto_details[@]} -gt 0 ]]; then
        local auto_joined=""
        printf -v auto_joined '%s; ' "${auto_details[@]}"
        printf -v diag_msg 'enabled for %s — %s' "$auto_user" "${auto_joined%; }"
        if [[ $auto_account_fail -eq 1 ]]; then
          diag_record_check "$json_mode" "Autologin" "fail" "$diag_msg"
          issues=$((issues + 1))
        else
          diag_record_check "$json_mode" "Autologin" "warn" "$diag_msg"
          warnings=$((warnings + 1))
        fi
      else
        printf -v diag_msg 'enabled for %s' "$auto_user"
        diag_record_check "$json_mode" "Autologin" "ok" "$diag_msg"
      fi
    fi
  elif [[ ${#auto_details[@]} -eq 0 && $auto_needs_root -eq 1 && $auto_login_needs_root -eq 0 && ${#auto_other_notes[@]} -eq 0 ]]; then
    printf -v diag_msg '%s: unknown (needs root)' "$AUTOLOGIN_DROPIN_DIR"
    diag_record_check "$json_mode" "Autologin" "warn" "$diag_msg"
    warnings=$((warnings + 1))
  else
    [[ $auto_needs_root -eq 1 ]] && auto_details+=("$AUTOLOGIN_DROPIN_DIR: unknown (needs root)")
    [[ $auto_login_needs_root -eq 1 ]] && auto_details+=("$LOGIN_FILE: unknown (needs root)")
    [[ ${#auto_other_notes[@]} -gt 0 ]] && auto_details+=("${auto_other_notes[@]}")
    if [[ ${#auto_details[@]} -gt 0 ]]; then
      local auto_joined=""
      printf -v auto_joined '%s; ' "${auto_details[@]}"
      printf -v diag_msg 'disabled — %s' "${auto_joined%; }"
      if [[ $auto_account_fail -eq 1 ]]; then
        diag_record_check "$json_mode" "Autologin" "fail" "$diag_msg"
        issues=$((issues + 1))
      else
        diag_record_check "$json_mode" "Autologin" "warn" "$diag_msg"
        warnings=$((warnings + 1))
      fi
    else
      diag_msg="disabled"
      [[ -z "$auto_preset_user" ]] || diag_msg+=" (TTY1 asks only for the password of $auto_preset_user)"
      diag_record_check "$json_mode" "Autologin" "ok" "$diag_msg"
    fi
  fi

  # The login hooks test the marker with -e. Under password login the shell it keeps is already
  # authenticated, so a crashed screen locker or compositor exits to it; autologin opens one anyway.
  if [[ -e "$HOME/.config/lightxdm/return-to-shell" && "$auto_state" == disabled && $auto_needs_root -eq 0 ]]; then
    # shellcheck disable=SC2088 # literal home-relative display path for user instructions
    diag_record_check "$json_mode" "Return to shell" "warn" '~/.config/lightxdm/return-to-shell keeps TTY1 logged in after the desktop exits while TTY1 uses password login: a crashed screen locker or compositor exits to that authenticated shell — remove it unless you accept this: rm ~/.config/lightxdm/return-to-shell'
    warnings=$((warnings + 1))
  fi

  if start_locked_dropin_leftover; then
    local sl_dropin=""
    sl_dropin="$(start_locked_dropin_path)"
    printf -v diag_msg 'leftover runtime drop-in %s from an interrupted --start-locked run — remove it with: sudo rm -rf -- %q %q && sudo systemctl daemon-reload' \
      "$sl_dropin" "$sl_dropin" "$START_LOCKED_RUN_DIR"
    diag_record_check "$json_mode" "Start locked" "warn" "$diag_msg"
    warnings=$((warnings + 1))
  fi
  return 0
}

# Return 0 when the backend's encrypted keyring file was last written on a day strictly earlier
# than the account's last password change, writing the path and ISO dates into $3, $4 and $5.
keyring_predates_password_change() {
  local _kp_backend="$1" _kp_user="$2" _kp_out_file="${3:-}" _kp_out_file_day="${4:-}" _kp_out_change_day="${5:-}"
  local LC_ALL=C _kp_data_home="${XDG_DATA_HOME:-}" _kp_file="" _kp_magic=""
  local _kp_chage_out="" _kp_line="" _kp_pw_change="" _kp_change_day="" _kp_mtime="" _kp_file_day=""
  local _kp_re='^Last password change[[:space:]]*:[[:space:]]*(.*)$'

  [[ -n "$_kp_user" && "$_kp_user" != -* ]] || return 1
  if [[ -z "$_kp_data_home" ]]; then
    [[ -n "${HOME:-}" && -d "$HOME" ]] || return 1
    _kp_data_home="${HOME%/}/.local/share"
  fi
  case "$_kp_backend" in
    gnome) _kp_file="${_kp_data_home%/}/keyrings/login.keyring" ;;
    kwallet) _kp_file="${_kp_data_home%/}/kwalletd/kdewallet.kwl" ;;
    *) return 1 ;;
  esac
  [[ ! -L "$_kp_file" && -f "$_kp_file" && -r "$_kp_file" ]] || return 1

  _kp_magic="$(od -An -vtx1 -N 16 -- "$_kp_file" 2>/dev/null)" || return 1
  _kp_magic="${_kp_magic//[[:space:]]/}"
  case "$_kp_backend" in
    # Encrypted GNOME keyring magic: "GnomeKeyring\n\r\0\n" (16 bytes).
    gnome)
      [[ "$_kp_magic" == "476e6f6d654b657972696e670a0d000a" ]] || return 1
      ;;
    # Encrypted KWallet header: "KWALLET\n\r\0\r\n" (12 bytes) + major, minor, cipher (0x00/0x03 Blowfish), hash.
    kwallet)
      [[ "$_kp_magic" == 4b57414c4c45540a0d000d0a????0[03]?? ]] || return 1
      ;;
  esac

  command -v chage >/dev/null 2>&1 || return 1
  _kp_chage_out="$(LC_ALL=C chage -l "$_kp_user" 2>/dev/null)" || return 1
  while IFS= read -r _kp_line || [[ -n "$_kp_line" ]]; do
    _kp_line="${_kp_line%$'\r'}"
    if [[ "$_kp_line" =~ $_kp_re ]]; then
      _kp_pw_change="${BASH_REMATCH[1]}"
      _kp_pw_change="${_kp_pw_change%"${_kp_pw_change##*[![:space:]]}"}"
      break
    fi
  done <<<"$_kp_chage_out"
  case "${_kp_pw_change,,}" in
    "" | never | "password must be changed") return 1 ;;
  esac
  if [[ ! "$_kp_pw_change" =~ ^[A-Za-z]+[[:space:]]+[0-9]{1,2},[[:space:]]*[0-9]{4}$ &&
    ! "$_kp_pw_change" =~ ^[0-9]{1,2}[[:space:]]+[A-Za-z]+[[:space:]]+[0-9]{4}$ &&
    ! "$_kp_pw_change" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}$ ]]; then
    return 1
  fi

  _kp_change_day="$(TZ=UTC0 LC_ALL=C date -d "$_kp_pw_change" +%Y-%m-%d 2>/dev/null)" || return 1
  [[ "$_kp_change_day" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}$ ]] || return 1
  _kp_mtime="$(stat -c %Y -- "$_kp_file" 2>/dev/null)" || return 1
  [[ "$_kp_mtime" =~ ^[0-9]+$ ]] || return 1
  # chage prints UTC days, so format the keyring file mtime in UTC too.
  _kp_file_day="$(LC_ALL=C date -u -d "@$_kp_mtime" +%Y-%m-%d 2>/dev/null)" || return 1
  [[ "$_kp_file_day" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}$ ]] || return 1
  [[ "$_kp_file_day" < "$_kp_change_day" ]] || return 1

  [[ -z "$_kp_out_file" ]] || printf -v "$_kp_out_file" '%s' "$_kp_file"
  [[ -z "$_kp_out_file_day" ]] || printf -v "$_kp_out_file_day" '%s' "$_kp_file_day"
  [[ -z "$_kp_out_change_day" ]] || printf -v "$_kp_out_change_day" '%s' "$_kp_change_day"
  return 0
}

# Helper Bash syntax and login-shell auto-start hook checks, updating run_doctor's locals
# through dynamic scope.
doctor_check_login_hooks() {
  local syntax_file="" syntax_err="" syntax_issues=() syntax_detail=""
  for syntax_file in "$HOME/.bash_profile" "$HOME/.gpg-agent-gnome" "$HOME/.gpg-agent-kwallet"; do
    if [[ -f "$syntax_file" && -r "$syntax_file" ]]; then
      if ! syntax_err="$(LC_ALL=C bash -O extglob -n -- "$syntax_file" 2>&1)"; then
        syntax_issues+=("Invalid Bash syntax in $syntax_file: ${syntax_err//$'\n'/ }")
      fi
    fi
  done
  if [[ ${#syntax_issues[@]} -gt 0 ]]; then
    local syntax_joined=""
    printf -v syntax_joined '%s; ' "${syntax_issues[@]}"
    printf -v syntax_detail '%s — inspect or restore with: %s' "${syntax_joined%; }" "$recover_cmd"
  fi

  local SHELL_HOOK_STATUS_LOGIN_SHELL="" SHELL_HOOK_STATUS_KIND="" SHELL_HOOK_STATUS_PATH=""
  local SHELL_HOOK_STATUS_DISPLAY="" SHELL_HOOK_STATUS_STATE="" SHELL_HOOK_STATUS_TEXT=""
  inspect_shell_hook_status
  local login_shell="$SHELL_HOOK_STATUS_LOGIN_SHELL"
  # The zsh or fish login file belongs to the user and --recover never touches it, so its part names the line to repair.
  # shortcut: zsh accepts some open constructs without a word, such as a here-document without its end; only zsh could tell.
  local parser=() syntax_effect=""
  case "$SHELL_HOOK_STATUS_KIND" in
    zsh)
      # When a zshenv file sets ZDOTDIR, zsh reads another file than this one.
      unseen_zdotdir_note >/dev/null || parser=(zsh -f -n)
      syntax_effect="zsh runs nothing from there on"
      ;;
    fish) parser=(fish --no-config -n) syntax_effect="fish runs nothing of the file" ;;
  esac
  if [[ ${#parser[@]} -gt 0 && -f "$SHELL_HOOK_STATUS_PATH" && -r "$SHELL_HOOK_STATUS_PATH" ]] &&
    command -v "${parser[0]}" >/dev/null 2>&1 &&
    ! syntax_err="$(LC_ALL=C "${parser[@]}" "$SHELL_HOOK_STATUS_PATH" 2>&1)"; then
    printf -v diag_msg 'Invalid %s syntax in %s: %s — repair the line it names; until then %s' \
      "${parser[0]}" "$SHELL_HOOK_STATUS_PATH" "${syntax_err//$'\n'/ }" "$syntax_effect"
    syntax_detail+="${syntax_detail:+; }$diag_msg"
  fi
  if [[ -n "$syntax_detail" ]]; then
    diag_record_check "$json_mode" "Shell syntax" "fail" "$syntax_detail"
    issues=$((issues + 1))
  fi
  local shell_problem=""
  if [[ -n "$login_shell" ]] && shell_problem="$(pam_login_shell_problem "$login_shell")" && [[ -n "$shell_problem" ]]; then
    diag_record_check "$json_mode" "Login shell auto-start" "fail" "$shell_problem"
    issues=$((issues + 1))
  elif [[ $installed_any -eq 1 ]]; then
    local doc_hook_kind="$SHELL_HOOK_STATUS_KIND" doc_env_name="" doc_env_val="" doc_hook_display="$SHELL_HOOK_STATUS_DISPLAY"
    # For a refused home (unset, not a directory, or a link main did not follow) the Home directory check says
    # why, and --recover, --fix and --setup-shell, the remedies this check would name, refuse that home too.
    if [[ -n "$home_wait" ]]; then
      doc_hook_kind="refused-home"
    elif [[ "$doc_hook_kind" == zsh ]] && diag_msg="$(unseen_zdotdir_note)"; then
      doc_hook_kind="unseen-zdotdir"
    elif [[ "$SHELL_HOOK_STATUS_STATE" == ambiguous ]]; then
      doc_hook_kind="ambiguous"
    elif [[ -n "$expected_mode" ]] && diag_msg="$(own_start_block_note "$de" "$expected_mode" "$recover_cmd")"; then
      doc_hook_kind="own-block"
    fi
    case "$doc_hook_kind" in
      refused-home)
        diag_record_check "$json_mode" "Login shell auto-start" "skipped" "home directory refused; see Home directory"
        ;;
      unseen-zdotdir)
        diag_record_check "$json_mode" "Login shell auto-start" "warn" "$diag_msg"
        warnings=$((warnings + 1))
        ;;
      own-block)
        diag_record_check "$json_mode" "Login shell auto-start" "fail" "$login_shell: $doc_hook_display — $diag_msg"
        issues=$((issues + 1))
        ;;
      ambiguous)
        # A second block would not help: the user's own one runs first, or the setup refuses the file.
        # --recover replaces the bash file as a whole, so nothing has to be removed from it first.
        if [[ "$SHELL_HOOK_STATUS_KIND" == bash ]]; then
          printf -v diag_msg "%s: ambiguous TTY1 trigger in %s — it holds a start block of your own, code of your own that lightXDM cannot follow (such as a function), or a changed line inside lightXDM's block; restore with: %s (it keeps the present file beside the new one, so you can copy your own lines back)" \
            "$login_shell" "$doc_hook_display" "$recover_cmd"
        else
          printf -v diag_msg '%s: ambiguous TTY1 trigger in %s — remove your own TTY1 start block there, or move your own code that names startx (such as a function) to another file, then run: %s --setup-shell %s' \
            "$login_shell" "$doc_hook_display" "$install_cmd" "$SHELL_HOOK_STATUS_KIND"
        fi
        diag_record_check "$json_mode" "Login shell auto-start" "fail" "$diag_msg"
        issues=$((issues + 1))
        ;;
      bash)
        case "$SHELL_HOOK_STATUS_STATE" in
          configured | custom)
            printf -v diag_msg '%s via ~/.bash_profile' "$login_shell"
            [[ "$SHELL_HOOK_STATUS_STATE" == configured ]] || diag_msg+=", behind a link that lightXDM does not change"
            diag_record_check "$json_mode" "Login shell auto-start" "ok" "$diag_msg"
            ;;
          missing | missing-trigger)
            # shellcheck disable=SC2088 # literal home-relative display path for user instructions
            printf -v diag_msg '~/.bash_profile is missing or lacks TTY1 auto-start trigger — restore with: %s' "$recover_cmd"
            diag_record_check "$json_mode" "Login shell auto-start" "fail" "$diag_msg"
            issues=$((issues + 1))
            ;;
          not-regular)
            # --recover refuses it until it is moved aside.
            printf -v diag_msg '%s (%s) — move ~/.bash_profile aside, then run: %s' "$SHELL_HOOK_STATUS_TEXT" "$SHELL_HOOK_STATUS_STATE" "$recover_cmd"
            diag_record_check "$json_mode" "Login shell auto-start" "fail" "$diag_msg"
            issues=$((issues + 1))
            ;;
          unreadable)
            # --recover refuses it too; once it is readable, the trigger and Shell syntax checks name
            # --recover if it still needs restoring.
            perm_fix u+r "$HOME/.bash_profile"
            printf -v diag_msg '%s (%s)%s — %s' "$SHELL_HOOK_STATUS_TEXT" "$SHELL_HOOK_STATUS_STATE" "$PERM_OWNER" "$PERM_ADVICE"
            diag_record_check "$json_mode" "Login shell auto-start" "fail" "$diag_msg"
            issues=$((issues + 1))
            ;;
          *)
            printf -v diag_msg '%s (%s) — inspect ~/.bash_profile or restore with: %s' "$SHELL_HOOK_STATUS_TEXT" "$SHELL_HOOK_STATUS_STATE" "$recover_cmd"
            diag_record_check "$json_mode" "Login shell auto-start" "fail" "$diag_msg"
            issues=$((issues + 1))
            ;;
        esac
        ;;
      zsh | fish)
        if [[ "$doc_hook_kind" == "zsh" ]]; then
          doc_env_name="ZDOTDIR"
          doc_env_val="${ZDOTDIR:-}"
        else
          doc_env_name="XDG_CONFIG_HOME"
          doc_env_val="${XDG_CONFIG_HOME:-}"
        fi
        case "$SHELL_HOOK_STATUS_STATE" in
          outside-home)
            printf -v diag_msg '%s uses %s (%s) outside HOME — move %s inside HOME to manage or detect automatically' "$doc_hook_kind" "$doc_env_name" "$doc_env_val" "$doc_env_name"
            diag_record_check "$json_mode" "Login shell auto-start" "fail" "$diag_msg"
            issues=$((issues + 1))
            ;;
          managed)
            if managed_shell_hook_is_current "$doc_hook_kind" "$SHELL_HOOK_STATUS_PATH"; then
              printf -v diag_msg '%s via %s' "$login_shell" "$doc_hook_display"
              diag_record_check "$json_mode" "Login shell auto-start" "ok" "$diag_msg"
            else
              if [[ -n "$de" && "$recover_cmd" == "$install_cmd --recover"* ]]; then
                printf -v diag_msg '%s TTY1 auto-start block in %s is outdated — refresh with: %s --fix%s%s (or: %s --setup-shell %s)' \
                  "$doc_hook_kind" "$doc_hook_display" "$install_cmd" "$fix_de_arg" "$dm_wait" "$install_cmd" "$doc_hook_kind"
              else
                printf -v diag_msg '%s TTY1 auto-start block in %s is outdated — refresh with: %s --setup-shell %s' \
                  "$doc_hook_kind" "$doc_hook_display" "$install_cmd" "$doc_hook_kind"
              fi
              diag_record_check "$json_mode" "Login shell auto-start" "warn" "$diag_msg"
              warnings=$((warnings + 1))
            fi
            ;;
          custom)
            printf -v diag_msg '%s via %s' "$login_shell" "$doc_hook_display"
            ! shell_hook_link_remedy >/dev/null || diag_msg+=", behind a link that lightXDM does not change"
            diag_record_check "$json_mode" "Login shell auto-start" "ok" "$diag_msg"
            ;;
          malformed)
            printf -v diag_msg '%s TTY1 auto-start markers in %s are incomplete or malformed — remove broken markers in %s before running: %s --setup-shell %s' \
              "$doc_hook_kind" "$doc_hook_display" "$doc_hook_display" "$install_cmd" "$doc_hook_kind"
            diag_record_check "$json_mode" "Login shell auto-start" "fail" "$diag_msg"
            issues=$((issues + 1))
            ;;
          symlink | refused-symlink-dir)
            printf -v diag_msg '%s shell hook at %s cannot be trusted or read (%s) — inspect %s and %s' \
              "$doc_hook_kind" "$doc_hook_display" "$SHELL_HOOK_STATUS_STATE" "$doc_hook_display" "$(shell_hook_link_remedy)"
            diag_record_check "$json_mode" "Login shell auto-start" "fail" "$diag_msg"
            issues=$((issues + 1))
            ;;
          not-regular | unreadable | unsearchable)
            printf -v diag_msg '%s shell hook at %s cannot be trusted or read (%s) — inspect %s and configure with: %s --setup-shell %s' \
              "$doc_hook_kind" "$doc_hook_display" "$SHELL_HOOK_STATUS_STATE" "$doc_hook_display" "$install_cmd" "$doc_hook_kind"
            diag_record_check "$json_mode" "Login shell auto-start" "fail" "$diag_msg"
            issues=$((issues + 1))
            ;;
          *)
            if validate_setup_shell "$doc_hook_kind" 0 >/dev/null 2>&1; then
              if [[ -n "$de" && "$recover_cmd" == "$install_cmd --recover"* ]]; then
                printf -v diag_msg '%s login shell lacks TTY1 auto-start block in %s — run: %s --setup-shell %s (or: %s --fix%s%s)' \
                  "$doc_hook_kind" "$doc_hook_display" "$install_cmd" "$doc_hook_kind" "$install_cmd" "$fix_de_arg" "$dm_wait"
              else
                printf -v diag_msg '%s login shell lacks TTY1 auto-start block in %s — run: %s --setup-shell %s' \
                  "$doc_hook_kind" "$doc_hook_display" "$install_cmd" "$doc_hook_kind"
              fi
            else
              printf -v diag_msg '%s login shell lacks TTY1 auto-start block in %s — add the block printed by: %s --shell-snippet %s' \
                "$doc_hook_kind" "$doc_hook_display" "$install_cmd" "$doc_hook_kind"
            fi
            diag_record_check "$json_mode" "Login shell auto-start" "fail" "$diag_msg"
            issues=$((issues + 1))
            ;;
        esac
        ;;
      unknown)
        if [[ ! -L "$HOME/.bash_profile" ]] && shell_has_tty1_hook bash; then
          # shellcheck disable=SC2088 # literal home-relative display path for user instructions
          diag_record_check "$json_mode" "Login shell auto-start" "ok" "~/.bash_profile present"
        elif [[ -L "$HOME/.bash_profile" ]]; then
          # shellcheck disable=SC2088 # literal home-relative display path for user instructions
          diag_record_check "$json_mode" "Login shell auto-start" "warn" "~/.bash_profile is a symlink; could not verify non-symlinked hook"
          warnings=$((warnings + 1))
        else
          diag_record_check "$json_mode" "Login shell auto-start" "warn" "login shell unknown; could not verify TTY1 shell auto-start hook"
          warnings=$((warnings + 1))
        fi
        ;;
      unsupported)
        printf -v diag_msg '%s does not read ~/.bash_profile — verify TTY1 auto-start block per "Other login shells" in %s' "$login_shell" "$(doc_path startx-autologin.md)"
        diag_record_check "$json_mode" "Login shell auto-start" "warn" "$diag_msg"
        warnings=$((warnings + 1))
        ;;
    esac
  fi
}

# Dotfile and GPG setup checks (pending updates, outdated dotfiles, helper dotfiles, dotfile record
# and GPG agent setup), updating run_doctor's locals through dynamic scope.
doctor_check_dotfiles() {
  local pending_files=() candidates=() candidate_dot gpg_entry entry_error=""
  local review="or accept/dismiss/interactive"
  gpg_entry="$(gpg_autostart_file 2>&1)" || { entry_error="${gpg_entry#=> }"; gpg_entry=""; }
  dotfile_update_targets candidates "${HOME%/}" "$gpg_entry"
  for candidate_dot in "${candidates[@]}"; do
    home_target_parent_is_safe "$candidate_dot" || continue
    if [[ -e "${candidate_dot}.lightxdm-new" || -L "${candidate_dot}.lightxdm-new" ]]; then
      pending_files+=("${candidate_dot}.lightxdm-new")
      [[ ! -L "$candidate_dot" ]] || review="for links, compare and merge by hand, then choose dismiss in --dotfile-updates interactive"
    fi
  done
  if [[ ${#pending_files[@]} -gt 0 ]]; then
    printf -v diag_msg '%s — review with: %s --dotfile-updates diff%s (%s)' "${pending_files[*]}" "$install_cmd" "$home_wait" "$review"
    diag_record_check "$json_mode" "Pending dotfile updates" "warn" "$diag_msg"
    warnings=$((warnings + 1))
  fi

  local outdated_files=() doc_gpg_helper
  doc_gpg_helper="$(gpg_helper_file "$de")"
  local doc_dot_targets=("$HOME/.bash_profile")
  local doc_dot_sources=("$SCRIPT_DIR/dotfiles/.bash_profile")
  if [[ -n "$active_launcher" && -n "$template" && -f "$template" && "$template" != "$HOME/.config/lightxdm/"* ]]; then
    doc_dot_targets+=("$active_launcher")
    doc_dot_sources+=("$template")
  fi
  doc_dot_targets+=("$doc_gpg_helper" ${gpg_entry:+"$gpg_entry"})
  doc_dot_sources+=("$SCRIPT_DIR/dotfiles/.gpg-agent-gnome" "$SCRIPT_DIR/dotfiles/lightxdm-gpg-agent-tty.desktop")
  # shellcheck disable=SC2034  # scoped for inspect_dotfile_status in lib/status.sh
  local doc_dot_idx DOTFILE_STATUS_STATE="" DOTFILE_STATUS_SYMLINK_TARGET=""
  # shellcheck disable=SC2034  # scoped for inspect_dotfile_status in lib/status.sh
  local DOTFILE_STATUS_PENDING_UPDATE="" DOTFILE_STATUS_BACKUP=""
  for ((doc_dot_idx = 0; doc_dot_idx < ${#doc_dot_targets[@]}; doc_dot_idx++)); do
    inspect_dotfile_status "${doc_dot_targets[$doc_dot_idx]}" "${doc_dot_sources[$doc_dot_idx]}"
    case "$DOTFILE_STATUS_STATE" in
      matches-recorded | matches-past-template)
        outdated_files+=("${doc_dot_targets[$doc_dot_idx]}")
        ;;
    esac
  done
  if [[ ${#outdated_files[@]} -gt 0 ]]; then
    printf -v diag_msg '%s — refresh with: %s' "${outdated_files[*]}" "$refresh_cmd"
    diag_record_check "$json_mode" "Outdated dotfiles" "warn" "$diag_msg"
    warnings=$((warnings + 1))
  fi

  local helper_dot helper_issues=() helper_warns=() helper_bad_dir=0 helper_move=() helper_steps=() helper_fixes=() helper_dir=""
  local helper_restore_cmd="$recover_cmd"
  if [[ $installed_any -eq 1 ]]; then
    # --recover installs the autostart entry only into a real directory there, and --fix refuses to run until then.
    if [[ -n "$entry_error" ]]; then
      diag_record_check "$json_mode" "GPG autostart directory" "fail" "$entry_error"
      issues=$((issues + 1))
    elif ! home_target_parent_is_safe "$gpg_entry"; then
      helper_bad_dir=1
      helper_warns+=("$PATH_ISSUE_AT is not a real directory; lightXDM skips symlinks there")
      helper_steps+=("make $PATH_ISSUE_AT a real directory (--fix refuses it until then)")
    elif [[ -z "$home_wait" ]] && ! check_dotfile_dir_writable "$gpg_entry" search 2>/dev/null; then
      helper_bad_dir=1
      helper_dir="$PATH_ISSUE_AT"
    fi
  fi
  if [[ -n "$helper_dir" ]]; then
    helper_issues+=("$helper_dir is unsearchable$PERM_OWNER")
    helper_steps+=("fix permissions on $helper_dir${PERM_FIX:+ ($PERM_FIX)}")
    [[ -z "$PERM_FIX" ]] || helper_fixes+=("$PERM_FIX")
  fi
  for helper_dot in "$HOME/.gpg-agent-gnome" "$HOME/.gpg-agent-kwallet" ${gpg_entry:+"$gpg_entry"}; do
    if [[ "$helper_dot" == "$gpg_entry" ]] && { [[ $helper_bad_dir -eq 1 ]] || ! home_target_parent_is_safe "$helper_dot"; }; then
      continue
    fi
    if [[ -L "$helper_dot" ]]; then
      if [[ ! -e "$helper_dot" ]]; then
        helper_issues+=("$helper_dot is a broken symlink")
      elif [[ ! -f "$helper_dot" ]]; then
        helper_issues+=("$helper_dot is a symlink to a non-regular file")
      else
        helper_warns+=("$helper_dot is a symlink; lightXDM skips symlinks")
      fi
    elif [[ -e "$helper_dot" && ! -f "$helper_dot" ]]; then
      helper_issues+=("$helper_dot is not a regular file")
      helper_move+=("$helper_dot")
    elif [[ -f "$helper_dot" && ! -r "$helper_dot" ]]; then
      perm_fix u+r "$helper_dot"
      helper_issues+=("$helper_dot is unreadable$PERM_OWNER")
      helper_steps+=("fix permissions on $helper_dot${PERM_FIX:+ ($PERM_FIX)}")
      [[ -z "$PERM_FIX" ]] || helper_fixes+=("$PERM_FIX")
    elif [[ ! -e "$helper_dot" && $installed_any -eq 1 && -z "$home_wait" &&
      ( "$helper_dot" == "$gpg_entry" || ( -n "$de" && "$helper_dot" == "$doc_gpg_helper" ) ) ]]; then
      helper_issues+=("$helper_dot is missing")
      # --fix stops where --recover does.
      [[ "$recover_cmd" != "$install_cmd --recover"* ]] || helper_restore_cmd="$install_cmd --fix$fix_de_arg$dm_wait"
    fi
  done
  if [[ ${#helper_issues[@]} -gt 0 ]]; then
    local helper_joined="" helper_advice=""
    printf -v helper_joined '%s; ' "${helper_issues[@]}" "${helper_warns[@]}"
    # --recover refuses a helper that is not a regular file until it is moved aside, and an unreadable
    # helper or a directory it cannot search until its permissions are fixed; when only permissions are
    # wrong (no symlink either), the files are intact once they are fixed and need no --recover, so the
    # fix commands, joined with && to paste as one line, are the advice (when each path has one).
    [[ ${#helper_move[@]} -eq 0 ]] || helper_steps=("move ${helper_move[*]} aside" "${helper_steps[@]}")
    if [[ ${#helper_fixes[@]} -eq ${#helper_issues[@]} && ${#helper_warns[@]} -eq 0 ]]; then
      printf -v helper_advice '%s && ' "${helper_fixes[@]}"
      helper_advice="fix with: ${helper_advice% && }"
    elif [[ ${#helper_steps[@]} -eq 0 ]]; then
      helper_advice="inspect or restore with: $helper_restore_cmd"
    else
      printf -v helper_advice '%s and ' "${helper_steps[@]}"
      helper_advice="${helper_advice% and }, then run: $helper_restore_cmd"
    fi
    printf -v diag_msg '%s — %s' "${helper_joined%; }" "$helper_advice"
    diag_record_check "$json_mode" "Helper dotfiles" "fail" "$diag_msg"
    issues=$((issues + 1))
  elif [[ ${#helper_warns[@]} -gt 0 ]]; then
    local helper_joined="" helper_advice="inspect or restore with: $recover_cmd"
    printf -v helper_joined '%s; ' "${helper_warns[@]}"
    # With no issue, the one step there can be is making a directory real.
    [[ ${#helper_steps[@]} -eq 0 ]] || helper_advice="${helper_steps[0]}, then run: $recover_cmd"
    printf -v diag_msg '%s — %s' "${helper_joined%; }" "$helper_advice"
    diag_record_check "$json_mode" "Helper dotfiles" "warn" "$diag_msg"
    warnings=$((warnings + 1))
  fi

  local record_file="" record_dir="" record_parent_rc=0
  record_file="$(dotfile_record_file)"
  record_dir="${record_file%/*}"
  state_path_is_safe "$record_file" || record_parent_rc=$?
  # Name the path at fault: PATH_ISSUE_AT can be ~/.local, ~/.local/state, $XDG_STATE_HOME, the lightxdm directory
  # or, when XDG_STATE_HOME lies outside HOME, any directory above it from /.
  if [[ $record_parent_rc -eq 1 ]]; then
    printf -v diag_msg '%s is a symlink; lightXDM keeps its state only in real directories — %s, then re-run' \
      "$PATH_ISSUE_AT" "$(symlinked_state_remedy "$record_file")"
    diag_record_check "$json_mode" "Dotfile record" "fail" "$diag_msg"
    issues=$((issues + 1))
  elif [[ -L "$record_file" ]]; then
    # read_record_lines never reads through the link and record_dotfile replaces it, so removing it loses nothing.
    printf -v diag_msg '%s is a symlink; lightXDM ignores symlinks — remove it (rm -- %q), then re-run %s --fix%s%s' \
      "$record_file" "$record_file" "$install_cmd" "$fix_de_arg" "${dm_wait:-$home_wait}"
    diag_record_check "$json_mode" "Dotfile record" "fail" "$diag_msg"
    issues=$((issues + 1))
  elif [[ $record_parent_rc -eq 2 || ( -e "$record_dir" && ! -d "$record_dir" ) ]]; then
    printf -v diag_msg '%s is not a directory; make it a real directory, then re-run' "${PATH_ISSUE_AT:-$record_dir}"
    diag_record_check "$json_mode" "Dotfile record" "fail" "$diag_msg"
    issues=$((issues + 1))
  elif ! check_dotfile_dir_writable "$record_file" search 2>/dev/null; then
    # The record's directory, or one above it ($XDG_STATE_HOME, ~/.local/state), that lightXDM cannot search, in the
    # doctor's own form: the walk-up ran in this shell, so PATH_ISSUE_AT and its PERM_* name it and the remedy (for
    # $XDG_STATE_HOME or a directory above it the user cannot fix, pointing XDG_STATE_HOME elsewhere). A file the
    # walk-up finds instead (above $XDG_STATE_HOME) keeps the writers' sentence: the Install choices check prints no
    # row there, so this is the doctor's only remedy for it.
    if [[ -d "$PATH_ISSUE_AT" ]]; then
      diag_msg="$PATH_ISSUE_AT is unsearchable$PERM_OWNER — $PERM_ADVICE"
    else
      diag_msg="$PATH_ISSUE_AT is not a directory; make it a real directory, then re-run."
    fi
    diag_record_check "$json_mode" "Dotfile record" "fail" "$diag_msg"
    issues=$((issues + 1))
  elif [[ -e "$record_file" && ! -f "$record_file" ]]; then
    printf -v diag_msg '%s is not a regular file' "$record_file"
    diag_record_check "$json_mode" "Dotfile record" "fail" "$diag_msg"
    issues=$((issues + 1))
  elif [[ -f "$record_file" && ! -r "$record_file" ]]; then
    perm_fix u+r "$record_file"
    printf -v diag_msg '%s is unreadable%s; fix permissions on %s%s' "$record_file" "$PERM_OWNER" "$record_file" "${PERM_FIX:+ ($PERM_FIX)}"
    diag_record_check "$json_mode" "Dotfile record" "fail" "$diag_msg"
    issues=$((issues + 1))
  fi

  # shellcheck disable=SC2034  # scoped for inspect_gpg_setup_status in lib/status.sh
  local GPG_SETUP_STATUS_PATH="" GPG_SETUP_STATUS_DISPLAY="" GPG_SETUP_STATUS_STATE=""
  # shellcheck disable=SC2034  # scoped for inspect_gpg_setup_status in lib/status.sh
  local GPG_SETUP_STATUS_PINENTRY="" GPG_SETUP_STATUS_PINENTRY_OK="null" GPG_SETUP_STATUS_SSH="null"
  # shellcheck disable=SC2034  # scoped for inspect_gpg_setup_status in lib/status.sh
  local GPG_SETUP_STATUS_TEXT="" GPG_SETUP_STATUS_BACKEND="" GPG_SETUP_STATUS_PIN_OUTSIDE=0 GPG_SETUP_STATUS_PIN_OVERRIDDEN=0
  local GPG_SETUP_STATUS_PIN_BARE=0 GPG_SETUP_STATUS_PIN_OUTSIDE_OK=0 GPG_SETUP_STATUS_SSH_BAD=0
  local gpg_lacks="" gpg_ssh_opt=""
  inspect_gpg_setup_status
  [[ "$GPG_SETUP_STATUS_SSH" != true ]] || gpg_ssh_opt=" --gpg-ssh"
  case "$GPG_SETUP_STATUS_STATE" in
    managed)
      if [[ "$GPG_SETUP_STATUS_SSH_BAD" == 1 ]]; then
        # gpg-agent refuses the whole file while an enable-ssh-support line with trailing text is in it, wherever it lies.
        printf -v diag_msg '%s has an enable-ssh-support line with trailing text — fix or remove that line (gpg-agent does not start with it)' \
          "$GPG_SETUP_STATUS_PATH"
        diag_record_check "$json_mode" "GPG agent setup" "fail" "$diag_msg"
        issues=$((issues + 1))
      elif [[ "$GPG_SETUP_STATUS_PINENTRY_OK" == "true" ]]; then
        diag_record_check "$json_mode" "GPG agent setup" "ok" "$GPG_SETUP_STATUS_TEXT"
      elif [[ "$GPG_SETUP_STATUS_PIN_BARE" == 1 ]]; then
        # gpg-agent refuses the whole file while a value-less pinentry-program line is in it, wherever the line lies.
        printf -v diag_msg '%s has a pinentry-program line without a value — fix or remove that line (gpg-agent does not start with it)' \
          "$GPG_SETUP_STATUS_PATH"
        diag_record_check "$json_mode" "GPG agent setup" "fail" "$diag_msg"
        issues=$((issues + 1))
      elif gpg_lacks="$(_gpg_pinentry_lacks "$GPG_SETUP_STATUS_PINENTRY")" && [[ -n "$gpg_lacks" ]]; then
        printf -v diag_msg '%s pinentry-program cannot start because a library it needs is missing (%s) — run: sudo pacman -S %s' \
          "$GPG_SETUP_STATUS_PATH" "$GPG_SETUP_STATUS_PINENTRY" "$gpg_lacks"
        diag_record_check "$json_mode" "GPG agent setup" "fail" "$diag_msg"
        issues=$((issues + 1))
      else
        local gpg_fix="rerun: $install_cmd --setup-gpg auto$gpg_ssh_opt$home_wait"
        # --setup-gpg leaves the file untouched while any pinentry-program line lies outside the block unless
        # --gpg-replace-pinentry is given. While the block's own line is the one gpg-agent runs, that outside
        # line applies only once the block is gone, which helps only when it names an executable file.
        if [[ "$GPG_SETUP_STATUS_PIN_OVERRIDDEN" == 0 && "$GPG_SETUP_STATUS_PIN_OUTSIDE_OK" == 1 ]]; then
          gpg_fix="drop lightXDM's block ($install_cmd --setup-gpg remove$home_wait) so the pinentry-program line outside it applies"
        elif [[ "$GPG_SETUP_STATUS_PIN_OUTSIDE" == 1 ]]; then
          gpg_fix="rerun: $install_cmd --setup-gpg auto --gpg-replace-pinentry$gpg_ssh_opt$home_wait (or fix or remove the pinentry-program line outside the lightXDM block)"
        fi
        printf -v diag_msg '%s pinentry-program missing or not executable (%s) — install pinentry or %s' \
          "$GPG_SETUP_STATUS_PATH" "${GPG_SETUP_STATUS_PINENTRY:-unset}" "$gpg_fix"
        diag_record_check "$json_mode" "GPG agent setup" "fail" "$diag_msg"
        issues=$((issues + 1))
      fi
      ;;
    malformed)
      printf -v diag_msg 'incomplete lightXDM GPG markers in %s — remove them before rerunning: %s --setup-gpg auto%s' \
        "$GPG_SETUP_STATUS_PATH" "$install_cmd" "$gpg_ssh_opt$home_wait"
      diag_record_check "$json_mode" "GPG agent setup" "fail" "$diag_msg"
      issues=$((issues + 1))
      ;;
    not-regular | unreadable | unsearchable)
      diag_record_check "$json_mode" "GPG agent setup" "fail" "$GPG_SETUP_STATUS_TEXT"
      issues=$((issues + 1))
      ;;
    symlink | refused-symlink-dir | outside-home)
      diag_record_check "$json_mode" "GPG agent setup" "warn" "$GPG_SETUP_STATUS_TEXT"
      warnings=$((warnings + 1))
      ;;
  esac
}

# Install choices and unfinished-install state checks (install-choices and install-pending),
# updating run_doctor's locals through dynamic scope.
doctor_check_choices() {
  local choices_file no_packages="" choices_kind="not-recorded" choices_parent_rc=0
  # shellcheck disable=SC2034  # scoped for read_install_choices in lib/choices.sh
  local SAVED_CHOICES_DE="" SAVED_CHOICES_NO_PACKAGES="" SAVED_CHOICES_PACKAGES="" SAVED_CHOICES_KEYRING="" SAVED_CHOICES_NO_KEYRING=""
  local pending_file pending_present=0 pending_de="" pending_update=""
  # shellcheck disable=SC2034  # scoped for read_install_pending in lib/choices.sh
  local INSTALL_PENDING_DE="" INSTALL_PENDING_UPDATE="" INSTALL_PENDING_STARTED=""
  pending_file="$(install_pending_file)"
  if read_install_pending "$pending_file"; then
    pending_present=1
    pending_de="$INSTALL_PENDING_DE"
    pending_update="$INSTALL_PENDING_UPDATE"
  fi
  [[ "$pending_update" == 1 ]] || DIAG_UNFINISHED_DE="$pending_de"
  choices_file="$(install_choices_file)"
  state_path_is_safe "$choices_file" || choices_parent_rc=$?
  if read_install_choices "$choices_file"; then
    choices_kind="readable"
    de="$SAVED_CHOICES_DE"
    no_packages="$SAVED_CHOICES_NO_PACKAGES"
    saved_keyring="$SAVED_CHOICES_KEYRING"
    [[ "$SAVED_CHOICES_NO_KEYRING" != 1 ]] || choices_no_keyring=1
  elif [[ $choices_parent_rc -eq 1 || -L "$choices_file" ]]; then
    choices_kind="symlink-ignored"
    # A re-run replaces a symlinked install-choices file in a state directory lightXDM can write (one it cannot write,
    # where every reader stops as well, is named first with its remedy), but save_install_choices refuses a symlinked
    # or non-directory parent, so those need fixing by hand first. A state path made a real directory again can bring
    # back the choices kept behind the link, so that remedy names --update, the narrow re-run, which does not stop on
    # display-manager.service; only the install's mv -T replaces a symlinked install-choices, which --update never
    # reads through.
    if [[ $choices_parent_rc -eq 1 ]]; then
      printf -v diag_msg '%s is a symlink; lightXDM keeps its state only in real directories — %s, then re-run %s%s' \
        "$PATH_ISSUE_AT" "$(symlinked_state_remedy "$choices_file")" "$update_cmd" "$home_wait"
    elif check_dotfile_dir_writable "$choices_file" 2>/dev/null; then
      printf -v diag_msg '%s is a symlink; re-run %s --de <id>%s' "$choices_file" "$install_cmd" "${dm_wait:-$home_wait}"
    else
      printf -v diag_msg '%s is a symlink and %s is not writable%s, so the install choices cannot be saved — %s, then re-run %s --de <id>%s' \
        "$choices_file" "$PATH_ISSUE_AT" "$PERM_OWNER" "$PERM_ADVICE" "$install_cmd" "${dm_wait:-$home_wait}"
    fi
    diag_record_check "$json_mode" "Install choices" "fail" "$diag_msg"
    issues=$((issues + 1))
  elif [[ $choices_parent_rc -eq 2 ]]; then
    choices_kind="not-dir"
    printf -v diag_msg '%s is not a directory; make it a real directory, then re-run %s --de <id>%s' "$PATH_ISSUE_AT" "$install_cmd" "${dm_wait:-$home_wait}"
    diag_record_check "$json_mode" "Install choices" "fail" "$diag_msg"
    issues=$((issues + 1))
  elif [[ -e "$choices_file" && ! -f "$choices_file" ]]; then
    choices_kind="not-regular"
    # The re-run's mv -T cannot replace a directory here, and removing it needs the state directory writable first.
    if check_dotfile_dir_writable "$choices_file" 2>/dev/null; then
      printf -v diag_msg '%s is not a regular file; remove it, then re-run %s --de <id>%s' "$choices_file" "$install_cmd" "${dm_wait:-$home_wait}"
    else
      printf -v diag_msg '%s is not writable%s, so the install choices cannot be saved — %s, then remove %s (not a regular file) and re-run %s --de <id>%s' \
        "$PATH_ISSUE_AT" "$PERM_OWNER" "$PERM_ADVICE" "$choices_file" "$install_cmd" "${dm_wait:-$home_wait}"
    fi
    diag_record_check "$json_mode" "Install choices" "fail" "$diag_msg"
    issues=$((issues + 1))
  elif [[ -e "$choices_file" ]]; then
    choices_kind="unreadable"
    perm_fix u+r "$choices_file"
    printf -v diag_msg '%s is unreadable%s; fix permissions on %s%s' "$choices_file" "$PERM_OWNER" "$choices_file" "${PERM_FIX:+ ($PERM_FIX)}"
    diag_record_check "$json_mode" "Install choices" "fail" "$diag_msg"
    issues=$((issues + 1))
  elif [[ -d "${HOME:-}" || "$choices_file" != "${HOME:-}"/* ]] && check_dotfile_dir_writable "$choices_file" search 2>/dev/null &&
    ! check_dotfile_dir_writable "$choices_file" 2>/dev/null; then
    # A missing install-choices in a state directory lightXDM can search but not write, where --update and the other
    # readers stop: the install that saves the choices needs the directory writable first. Under a home that is no
    # directory the walk-up would climb out of it to a parent such as /home, which the Home directory check covers.
    printf -v diag_msg '%s is not writable%s, so the install choices cannot be saved — %s, then re-run %s --de <id>%s' \
      "$PATH_ISSUE_AT" "$PERM_OWNER" "$PERM_ADVICE" "$install_cmd" "${dm_wait:-$home_wait}"
    diag_record_check "$json_mode" "Install choices" "fail" "$diag_msg"
    issues=$((issues + 1))
  fi
  if [[ "$choices_kind" != "not-recorded" || $pending_present -eq 1 || -e "$HOME/.wayland-session" || -L "$HOME/.wayland-session" ||
    -e "$HOME/.xinitrc" || -L "$HOME/.xinitrc" ]]; then
    installed_any=1
  fi
  if [[ $installed_any -eq 0 ]]; then
    printf -v diag_msg 'lightXDM is not installed for %s — run: %s --preflight' "$HOME" "$install_cmd"
    diag_record_check "$json_mode" "Install state" "fail" "$diag_msg"
    issues=$((issues + 1))
  elif [[ "$choices_kind" == "readable" && -n "$de" ]]; then
    if [[ "$no_packages" == 1 ]]; then
      printf -v diag_msg 'de=%s, --no-packages' "$de"
    else
      printf -v diag_msg 'de=%s' "$de"
    fi
    if check_dotfile_dir_writable "$choices_file" 2>/dev/null; then
      diag_record_check "$json_mode" "Install choices" "ok" "$diag_msg"
    else
      printf -v diag_msg '%s, but %s is not writable%s, so installs, --update, --recover and --fix stop — %s' \
        "$diag_msg" "$PATH_ISSUE_AT" "$PERM_OWNER" "$PERM_ADVICE"
      diag_record_check "$json_mode" "Install choices" "fail" "$diag_msg"
      issues=$((issues + 1))
    fi
  elif [[ "$choices_kind" == "readable" ]] && ! check_dotfile_dir_writable "$choices_file" 2>/dev/null; then
    # Every reader stops on a state directory lightXDM cannot write, where an install could not record a desktop either.
    printf -v diag_msg '%s has no desktop recorded and %s is not writable%s, so the install choices cannot be saved — %s, then re-run %s --de <id>%s' \
      "$choices_file" "$PATH_ISSUE_AT" "$PERM_OWNER" "$PERM_ADVICE" "$install_cmd" "${dm_wait:-$home_wait}"
    diag_record_check "$json_mode" "Install choices" "fail" "$diag_msg"
    issues=$((issues + 1))
  elif [[ "$choices_kind" == "readable" ]]; then
    printf -v diag_msg '%s has no desktop recorded' "$choices_file"
    diag_record_check "$json_mode" "Install choices" "warn" "$diag_msg"
    warnings=$((warnings + 1))
  fi
  if [[ $pending_present -eq 1 ]]; then
    if [[ "$pending_update" == 1 ]]; then
      printf -v diag_msg '%s did not finish — re-run it%s (if it still runs in another window, wait for it)' "$update_cmd" "$home_wait"
    elif [[ -n "$pending_de" ]]; then
      local pending_cmd="" pending_keep="" saved_cmd=""
      pending_cmd="$(install_de_command "$install_cmd" "$pending_de")"
      if [[ "$choices_kind" == "readable" && -n "$de" && "$de" != "$pending_de" ]]; then
        saved_cmd="$(saved_install_command "$install_cmd" "$de")"
        printf -v pending_keep ', or keep de=%s: %s' "$de" "$saved_cmd"
      fi
      printf -v diag_msg 'an install for de=%s did not finish — re-run: %s %s%s%s' "$pending_de" "$pending_cmd" "$PENDING_OPTIONS_NOTE" "$pending_keep" "${dm_wait:-$home_wait}"
    else
      printf -v diag_msg 'an install did not finish (%s) — re-run: %s --de <id> %s%s' "$pending_file" "$install_cmd" "$PENDING_OPTIONS_NOTE" "${dm_wait:-$home_wait}"
    fi
    diag_record_check "$json_mode" "Install state" "fail" "$diag_msg"
    issues=$((issues + 1))
  fi
}

# Session template and launcher checks (template resolution, installed launcher, X11 starter, launcher
# syntax and command, user template drift), updating run_doctor's locals through dynamic scope.
doctor_check_session() {
  if [[ -n "$de" ]]; then
    if template="$(xinitrc_template "$de" 2>/dev/null)"; then
      if [[ "${template##*/}" == .wayland-session-* ]]; then
        expected_mode="wayland"
      else
        expected_mode="x11"
      fi
      if [[ ! -f "$template" ]]; then
        local init_cmd
        init_cmd="$(init_template_command "$install_cmd" "$de" "$template")"
        # An earlier desktop's ~/.xinitrc makes xinitrc_template guess X11; the session entry behind --wayland knows better.
        # The command that copies ~/.wayland-session back ends with its template (and a quote when %q wrote $'...').
        if [[ ( "$init_cmd" == *" --init-template --wayland --de $de" || "$init_cmd" == *"/.wayland-session-$de"?(\') ) &&
          -f "$wl" && -x "$wl" ]]; then
          expected_mode="wayland"
        fi
        printf -v diag_msg 'missing %s for de=%s — run: %s%s' "$template" "$de" "$init_cmd" "$home_wait"
        diag_record_check "$json_mode" "Session template" "fail" "$diag_msg"
        issues=$((issues + 1))
      fi
    else
      printf -v diag_msg 'cannot resolve template for de=%s — check ~/.config/lightxdm/ for conflicting .wayland-session-%s and .xinitrc-%s' "$de" "$de" "$de"
      diag_record_check "$json_mode" "Session template" "fail" "$diag_msg"
      issues=$((issues + 1))
    fi
  fi

  if [[ "$expected_mode" == wayland ]]; then
    if [[ -L "$wl" ]]; then
      if [[ ! -e "$wl" ]]; then
        printf -v diag_msg 'broken symlink %s — restore with: %s' "$wl" "$recover_cmd"
        diag_record_check "$json_mode" "Session launcher" "fail" "$diag_msg"
        issues=$((issues + 1))
      elif [[ ! -f "$wl" ]]; then
        printf -v diag_msg '%s is a symlink to a non-regular file — restore with: %s' "$wl" "$recover_cmd"
        diag_record_check "$json_mode" "Session launcher" "fail" "$diag_msg"
        issues=$((issues + 1))
      elif [[ ! -x "$wl" ]]; then
        printf -v diag_msg '%s is not executable — fix with: chmod +x ~/.wayland-session' "$wl"
        diag_record_check "$json_mode" "Session launcher" "fail" "$diag_msg"
        issues=$((issues + 1))
      else
        printf -v diag_msg '%s is a symlink; --update ignores symlinks' "$wl"
        diag_record_check "$json_mode" "Session launcher" "warn" "$diag_msg"
        warnings=$((warnings + 1))
        active_launcher="$wl"
      fi
    elif [[ -e "$wl" && ! -f "$wl" ]]; then
      printf -v diag_msg '%s is not a regular file — move it aside, then run: %s' "$wl" "$recover_cmd"
      diag_record_check "$json_mode" "Session launcher" "fail" "$diag_msg"
      issues=$((issues + 1))
    elif [[ ! -f "$wl" ]]; then
      printf -v diag_msg 'missing %s for de=%s — restore with: %s' "$wl" "$de" "$recover_cmd"
      diag_record_check "$json_mode" "Session launcher" "fail" "$diag_msg"
      issues=$((issues + 1))
    elif [[ ! -x "$wl" ]]; then
      printf -v diag_msg '%s exists but is not executable — fix with: chmod +x ~/.wayland-session' "$wl"
      diag_record_check "$json_mode" "Session launcher" "fail" "$diag_msg"
      issues=$((issues + 1))
    else
      printf -v diag_msg '%s, Wayland for de=%s' "$wl" "$de"
      diag_record_check "$json_mode" "Session launcher" "ok" "$diag_msg"
      active_launcher="$wl"
    fi
  elif [[ "$expected_mode" == x11 ]]; then
    if [[ -f "$wl" && -x "$wl" ]]; then
      printf -v diag_msg '%s is executable and shadows X11 %s for de=%s — remove %s or run: chmod -x ~/.wayland-session' "$wl" "$xi" "$de" "$wl"
      diag_record_check "$json_mode" "Wayland launcher shadow" "fail" "$diag_msg"
      issues=$((issues + 1))
    elif [[ -e "$wl" && ! -L "$wl" && ! -f "$wl" ]]; then
      printf -v diag_msg '%s is not a regular file, so --recover and installs stop on it — move it aside' "$wl"
      diag_record_check "$json_mode" "Wayland launcher" "fail" "$diag_msg"
      issues=$((issues + 1))
    fi
    if [[ -L "$xi" ]]; then
      if [[ ! -e "$xi" ]]; then
        printf -v diag_msg 'broken symlink %s — restore with: %s' "$xi" "$recover_cmd"
        diag_record_check "$json_mode" "Session launcher" "fail" "$diag_msg"
        issues=$((issues + 1))
      elif [[ ! -f "$xi" ]]; then
        printf -v diag_msg '%s is a symlink to a non-regular file — restore with: %s' "$xi" "$recover_cmd"
        diag_record_check "$json_mode" "Session launcher" "fail" "$diag_msg"
        issues=$((issues + 1))
      else
        printf -v diag_msg '%s is a symlink; --update ignores symlinks' "$xi"
        diag_record_check "$json_mode" "Session launcher" "warn" "$diag_msg"
        warnings=$((warnings + 1))
        active_launcher="$xi"
      fi
    elif [[ -e "$xi" && ! -f "$xi" ]]; then
      printf -v diag_msg '%s is not a regular file — move it aside, then run: %s' "$xi" "$recover_cmd"
      diag_record_check "$json_mode" "Session launcher" "fail" "$diag_msg"
      issues=$((issues + 1))
    elif [[ ! -f "$xi" ]]; then
      printf -v diag_msg 'missing %s for de=%s — restore with: %s' "$xi" "$de" "$recover_cmd"
      diag_record_check "$json_mode" "Session launcher" "fail" "$diag_msg"
      issues=$((issues + 1))
    else
      active_launcher="$xi"
    fi
    if ! session_command_exists startx; then
      diag_record_check "$json_mode" "X11 starter" "fail" "startx not found on PATH — install xorg-xinit"
      issues=$((issues + 1))
    elif ! x_server_exists; then
      diag_record_check "$json_mode" "X11 starter" "fail" "X server not found — install xorg-server"
      issues=$((issues + 1))
    elif [[ -n "$active_launcher" && ! -L "$xi" ]]; then
      printf -v diag_msg '%s via startx for de=%s' "$xi" "$de"
      diag_record_check "$json_mode" "Session launcher" "ok" "$diag_msg"
    fi
  elif [[ $installed_any -eq 1 ]]; then
    if [[ -L "$wl" && ! -e "$wl" ]]; then
      printf -v diag_msg 'broken symlink %s — remove or run: %s --de <id>%s' "$wl" "$install_cmd" "${dm_wait:-$home_wait}"
      diag_record_check "$json_mode" "Session launcher" "fail" "$diag_msg"
      issues=$((issues + 1))
    elif [[ -L "$wl" && ! -f "$wl" ]]; then
      printf -v diag_msg '%s is a symlink to a non-regular file — remove or run: %s --de <id>%s' "$wl" "$install_cmd" "${dm_wait:-$home_wait}"
      diag_record_check "$json_mode" "Session launcher" "fail" "$diag_msg"
      issues=$((issues + 1))
    elif [[ -e "$wl" && ! -f "$wl" ]]; then
      printf -v diag_msg '%s is not a regular file — move it aside, then run: %s --de <id>%s' "$wl" "$install_cmd" "${dm_wait:-$home_wait}"
      diag_record_check "$json_mode" "Session launcher" "fail" "$diag_msg"
      issues=$((issues + 1))
    elif [[ -f "$wl" && -x "$wl" ]]; then
      if [[ -L "$wl" ]]; then
        printf -v diag_msg '%s is a symlink; --update ignores symlinks' "$wl"
        diag_record_check "$json_mode" "Session launcher" "warn" "$diag_msg"
        warnings=$((warnings + 1))
      else
        printf -v diag_msg '%s, Wayland' "$wl"
        diag_record_check "$json_mode" "Session launcher" "ok" "$diag_msg"
      fi
      active_launcher="$wl"
    elif [[ -f "$wl" && ! -f "$xi" ]]; then
      printf -v diag_msg '%s exists but is not executable — fix with: chmod +x ~/.wayland-session' "$wl"
      diag_record_check "$json_mode" "Session launcher" "fail" "$diag_msg"
      issues=$((issues + 1))
    elif [[ -L "$xi" && ! -e "$xi" ]]; then
      printf -v diag_msg 'broken symlink %s — restore with: %s --de <id>%s' "$xi" "$install_cmd" "${dm_wait:-$home_wait}"
      diag_record_check "$json_mode" "Session launcher" "fail" "$diag_msg"
      issues=$((issues + 1))
    elif [[ -L "$xi" && ! -f "$xi" ]]; then
      printf -v diag_msg '%s is a symlink to a non-regular file — restore with: %s --de <id>%s' "$xi" "$install_cmd" "${dm_wait:-$home_wait}"
      diag_record_check "$json_mode" "Session launcher" "fail" "$diag_msg"
      issues=$((issues + 1))
    elif [[ -e "$xi" && ! -f "$xi" ]]; then
      printf -v diag_msg '%s is not a regular file — move it aside, then run: %s --de <id>%s' "$xi" "$install_cmd" "${dm_wait:-$home_wait}"
      diag_record_check "$json_mode" "Session launcher" "fail" "$diag_msg"
      issues=$((issues + 1))
    elif [[ -f "$xi" ]]; then
      if ! session_command_exists startx; then
        diag_record_check "$json_mode" "X11 starter" "fail" "startx not found on PATH — install xorg-xinit"
        issues=$((issues + 1))
      elif ! x_server_exists; then
        diag_record_check "$json_mode" "X11 starter" "fail" "X server not found — install xorg-server"
        issues=$((issues + 1))
      else
        if [[ -L "$xi" ]]; then
          printf -v diag_msg '%s is a symlink; --update ignores symlinks' "$xi"
          diag_record_check "$json_mode" "Session launcher" "warn" "$diag_msg"
          warnings=$((warnings + 1))
        else
          printf -v diag_msg '%s via startx' "$xi"
          diag_record_check "$json_mode" "Session launcher" "ok" "$diag_msg"
        fi
        active_launcher="$xi"
      fi
    else
      printf -v diag_msg 'missing %s or %s — re-run %s --de <id>%s' "$wl" "$xi" "$install_cmd" "${dm_wait:-$home_wait}"
      diag_record_check "$json_mode" "Session launcher" "fail" "$diag_msg"
      issues=$((issues + 1))
    fi
  fi

  if [[ -n "$active_launcher" ]]; then
    if [[ ! -r "$active_launcher" ]]; then
      perm_fix u+r "$active_launcher"
      printf -v diag_msg '%s is not readable%s — %s' "$active_launcher" "$PERM_OWNER" "$PERM_ADVICE"
      diag_record_check "$json_mode" "Session checks" "fail" "$diag_msg"
      issues=$((issues + 1))
    else
      local diag_err="" cmd_ok=1 program_problems=() good_login=""
      if ! diag_err="$(check_template_syntax "$active_launcher" 2>&1)"; then
        # --recover stops on a template that is broken itself (Session template) or whose programs are missing.
        if [[ -z "$de" ]] || (validate_repair_target_de --recover "$de") >/dev/null 2>&1; then
          diag_err+=" — inspect or restore with: $recover_cmd"
        fi
        diag_record_check "$json_mode" "Session syntax" "fail" "${diag_err#=> }"
        issues=$((issues + 1))
        cmd_ok=0
      fi
      if ! diag_err="$(check_session_commands "$active_launcher" 2>&1)"; then
        if [[ "$diag_err" == "=> No session command in "* ]] &&
          { [[ -z "$de" ]] || (validate_repair_target_de --recover "$de") >/dev/null 2>&1; }; then
          diag_err="${diag_err%.} — inspect or restore with: $recover_cmd"
        fi
        diag_record_check "$json_mode" "Session command" "fail" "${diag_err#=> }"
        issues=$((issues + 1))
        cmd_ok=0
      fi
      [[ $cmd_ok -eq 0 ]] || mapfile -t program_problems < <(login_program_problems "$active_launcher")
      if [[ ${#program_problems[@]} -gt 0 ]]; then
        diag_msg="${program_problems[0]}"
        [[ ${#program_problems[@]} -eq 1 ]] || diag_msg+=" (and $((${#program_problems[@]} - 1)) more)"
        if good_login="$(last_good_login)" && [[ -n "$(package_changes_since "$good_login" 2>/dev/null)" ]]; then
          diag_msg+=" — take the packages back to the last good login with: $install_cmd --undo-update$home_wait"
        fi
        diag_record_check "$json_mode" "Session checks" "fail" "$diag_msg"
        issues=$((issues + 1))
      elif [[ $cmd_ok -eq 1 ]]; then
        printf -v diag_msg 'syntax and command verified for %s' "$active_launcher"
        diag_record_check "$json_mode" "Session checks" "ok" "$diag_msg"
      fi
    fi
  fi

  if [[ -f "$template" && "$template" == "$HOME/.config/lightxdm/"* ]]; then
    local tmpl_err=""
    if ! tmpl_err="$(check_template_syntax "$template" 2>&1)" ||
      ! tmpl_err="$(check_template_not_self "$de" "$template" 2>&1)" ||
      ! tmpl_err="$(check_session_commands "$template" 2>&1)"; then
      if is_builtin_de_id "$de"; then
        printf -v diag_msg '%s — To fall back to the bundled %s template, move the user template aside: %s' \
          "${tmpl_err#=> }" "$de" "$(move_aside_cmd "$template" .broken)"
      else
        printf -v diag_msg '%s — Fix %s (custom desktop %s has no bundled fallback).' \
          "${tmpl_err#=> }" "$template" "$de"
      fi
      diag_record_check "$json_mode" "Session template" "fail" "$diag_msg"
      issues=$((issues + 1))
    elif [[ -n "$active_launcher" && -r "$active_launcher" ]] &&
      [[ "$(sha256sum <"$active_launcher")" != "$(sha256sum <"$template")" ]] &&
      dotfile_unchanged "$active_launcher" "$template"; then
      printf -v diag_msg '%s differs from %s — apply with: %s' "$template" "$active_launcher" "$refresh_cmd"
      diag_record_check "$json_mode" "Session template" "warn" "$diag_msg"
      warnings=$((warnings + 1))
    fi
  fi
}

# When keyring unlock is off for the login file, print what takes the lines of module $1 out of $login_content (fails when it is on):
# uninstall.sh --keyring-only removes only lightXDM's exact lines, and only those the backup shows it added.
keyring_off_remedy() {
  local module="$1" removable=""
  [[ ${lines_no_keyring:-0} -eq 1 ]] || return 1
  removable="$(pam_lines_to_remove "" "" 1 2>/dev/null)" || removable=""
  printf 'keyring unlock is off (--no-keyring), so remove the %s lines ' "$module"
  if pam_has_keyring_rule "$module" <<<"$(grep -Fvx -- "$removable" <<<"$login_content")"; then
    printf 'by hand\n'
  else
    printf 'with: %s --keyring-only\n' "$(script_cmd uninstall.sh)"
  fi
}

doctor_check_pam() {
  local pam_record="" pam_record_dir pam_mismatch=0 builtin_backend=""
  # The owner decides about the lines in the shared login file: a second account's own --no-keyring still says that it misses
  # none, but a row about lines that are there names their repair, not their removal.
  # So does the row in an unfinished switch that run_doctor judges by its new desktop: that install added the lines.
  local lines_no_keyring="${choices_no_keyring:-0}" lines_expected=""
  [[ "${MACHINE_OWNER_STATUS_CALLER:-}" != secondary && ( -n "$saved_de" || -z "$DIAG_UNFINISHED_DE" ) ]] || lines_no_keyring=0
  builtin_backend="$(builtin_de_keyring_backend "$de" 2>/dev/null || true)"
  # For a second account the record alone says which lines belong there, and the owner runs the repairs: neither this home nor
  # the desktop that this account saved, left unfinished or passed to --fix counts there.
  local second=0 own_backend="" lines_for="de=$de"
  if [[ "${MACHINE_OWNER_STATUS_CALLER:-}" == secondary ]]; then
    second=1 own_backend="${de:+${builtin_backend:-$saved_keyring}}" builtin_backend="" lines_for="the owner's keyring"
    local saved_keyring="" home_wait="" fix_de_arg="" DIAG_UNFINISHED_DE=""
  fi
  set_parent_dir pam_record_dir "$PAM_KEYRING_STATE"
  if pam_record="$(read_pam_state_file "$PAM_KEYRING_STATE" 1 2>/dev/null)"; then
    case "$pam_record" in
      gnome | kwallet)
        [[ $second -eq 0 ]] || builtin_backend="$pam_record"
        # A --no-keyring install keeps the record while keyring lines stay; as in saved_install_args, it asks for no lines then.
        if [[ ${choices_no_keyring:-0} -eq 1 ]]; then
          :
        elif [[ -n "$builtin_backend" && "$pam_record" != "$builtin_backend" ]]; then
          printf -v diag_msg '%s records %s, expected %s for de=%s — repair with: %s %s' \
            "$PAM_KEYRING_STATE" "$pam_record" "$builtin_backend" "$de" "$install_cmd" "$(pam_restore_hint "$de" "$builtin_backend")"
          diag_record_check "$json_mode" "PAM keyring state" "warn" "$diag_msg"
          warnings=$((warnings + 1))
          pam_mismatch=1
          pam_expected="$builtin_backend"
        else
          pam_expected="$pam_record"
        fi
        ;;
      *)
        printf -v diag_msg '%s has unexpected value %s' "$PAM_KEYRING_STATE" "${pam_record:-empty}"
        diag_record_check "$json_mode" "PAM keyring state" "warn" "$diag_msg"
        warnings=$((warnings + 1))
        ;;
    esac
  elif [[ -L "$pam_record_dir" || -L "$PAM_KEYRING_STATE" ]]; then
    printf -v diag_msg '%s or its directory is a symlink; lightXDM ignores symlinks' "$PAM_KEYRING_STATE"
    diag_record_check "$json_mode" "PAM keyring state" "fail" "$diag_msg"
    issues=$((issues + 1))
  elif diag_msg="$(state_file_type_problem "$PAM_KEYRING_STATE")"; then
    diag_record_check "$json_mode" "PAM keyring state" "fail" "$diag_msg"
    issues=$((issues + 1))
  elif pam_path_needs_sudo "$PAM_KEYRING_STATE" 1; then
    printf -v diag_msg '%s: unknown (needs root)' "$PAM_KEYRING_STATE"
    diag_record_check "$json_mode" "PAM keyring state" "warn" "$diag_msg"
    warnings=$((warnings + 1))
  fi

  local login_content="" LOGIN_PATH_STATE="" LOGIN_PATH_REASON=""
  inspect_login_pam_path 1
  if [[ "$LOGIN_PATH_STATE" == "ok" ]] && login_content="$(read_pam_file "$LOGIN_FILE" 1 2>/dev/null)"; then
    local login_problem="" login_detail="" pam_backup="${LOGIN_FILE}.lightxdm.bak"
    if login_problem="$(printf '%s' "$login_content" | pam_auth_stack_problem)" && [[ -n "$login_problem" ]]; then
      printf -v diag_msg '%s is %s' "$LOGIN_FILE" "$login_problem"
      if [[ -f "$pam_backup" && ! -L "$pam_backup" ]]; then
        printf -v diag_msg '%s — restore it from the backup with: sudo cp -- %q %q' "$diag_msg" "$pam_backup" "$LOGIN_FILE"
      fi
      login_detail="$diag_msg"
    fi

    while IFS= read -r login_problem; do
      login_detail+="${login_detail:+ — }$login_problem"
    done < <(pam_login_problems)
    if [[ -n "$login_detail" ]]; then
      diag_record_check "$json_mode" "PAM login" "fail" "$login_detail"
      issues=$((issues + 1))
    fi

    local missing_gnome missing_kwallet has_gnome_line=0 has_kwallet_line=0 has_gnome_session_line=0
    missing_gnome="$(pam_lines_to_add "pam_gnome_keyring.so" "$PAM_GNOME_KEYRING_AUTH" "$PAM_GNOME_KEYRING_SESSION" "" 1 || true)"
    missing_kwallet="$(pam_lines_to_add "pam_kwallet5.so" "$PAM_KWALLET_AUTH" "$PAM_KWALLET_SESSION" "" 1 || true)"
    pam_has_keyring_rule pam_gnome_keyring.so <<<"$login_content" && has_gnome_line=1
    pam_has_keyring_rule pam_kwallet5.so <<<"$login_content" && has_kwallet_line=1
    if grep -Fxq -- "$GNOME_PAM_MARKER" <<<"$login_content" ||
      grep -Fxq -- "$GNOME_PAM_TTY_GATE" <<<"$login_content" ||
      grep -Fxq -- "$GNOME_PAM_ENV_LINE" <<<"$login_content"; then
      has_gnome_session_line=1
    fi
    local owner_lines=0
    lines_expected="$pam_expected"
    if [[ ${choices_no_keyring:-0} -ne $lines_no_keyring && ( $has_gnome_line -eq 1 || $has_kwallet_line -eq 1 ) ]]; then
      owner_lines=1
      [[ "$pam_record" != @(gnome|kwallet) ]] || lines_expected="${builtin_backend:-$pam_record}"
    fi

    if [[ -e "${LOGIN_FILE}.pacnew" || -L "${LOGIN_FILE}.pacnew" ]] &&
      { [[ -n "$pam_expected" || $has_gnome_line -eq 1 || $has_kwallet_line -eq 1 || $has_gnome_session_line -eq 1 ||
        -e "$GNOME_SESSION_TYPE_DEST" || -L "$GNOME_SESSION_TYPE_DEST" ]] || disk_password_pam_present 1; }; then
      # As --update decides (start_update_run): pacman's log can rule out a merge.
      if login_file_replaced_by_package 1 && { login_pacnew_logged 1 || [[ $? -ne 1 ]]; }; then
        if [[ -n "$saved_de" && "$de" == "$saved_de" && -z "$DIAG_UNFINISHED_DE" ]]; then
          printf -v diag_msg '%s appears replaced by package upgrade while %s.pacnew exists — restore with: %s%s or %s %s' \
            "$LOGIN_FILE" "$LOGIN_FILE" "$update_cmd" "$home_wait" "$install_cmd" "$(pam_restore_hint "$de" "$lines_expected")"
        else
          printf -v diag_msg '%s appears replaced by package upgrade while %s.pacnew exists — restore with: %s %s' \
            "$LOGIN_FILE" "$LOGIN_FILE" "$install_cmd" "$(pam_restore_hint "$de" "$lines_expected")"
        fi
        diag_record_check "$json_mode" "PAM .pacnew" "fail" "$diag_msg"
        issues=$((issues + 1))
      else
        local take_opts="" pacnew_de_arg=""
        [[ -n "$saved_de" ]] || pacnew_de_arg="$fix_de_arg"
        take_opts="$(take_pacnew_preview_opts "$pacnew_de_arg")"
        # A takeover without keyring unlock drops the lines.
        [[ $owner_lines -eq 0 ]] || take_opts="${take_opts/ --no-keyring/}"
        printf -v diag_msg '%s.pacnew waiting — merge carefully without dropping lightXDM PAM lines, or preview automatic takeover with: %s %s' "$LOGIN_FILE" "$install_cmd" "$take_opts"
        diag_record_check "$json_mode" "PAM .pacnew" "warn" "$diag_msg"
        warnings=$((warnings + 1))
      fi
    fi

    local keyring_issue=0
    if [[ $lines_no_keyring -eq 1 ]]; then
      local partial_mod partial_mods=()
      [[ $has_gnome_line -eq 0 || -z "$missing_gnome" ]] || partial_mods+=(pam_gnome_keyring.so)
      [[ $has_kwallet_line -eq 0 || -z "$missing_kwallet" ]] || partial_mods+=(pam_kwallet5.so)
      for partial_mod in "${partial_mods[@]}"; do
        printf -v diag_msg 'partial keyring PAM lines in %s — missing auth or session line; %s' "$LOGIN_FILE" "$(keyring_off_remedy "$partial_mod")"
        diag_record_check "$json_mode" "PAM keyring" "warn" "$diag_msg"
        warnings=$((warnings + 1))
        keyring_issue=1
      done
    elif [[ "$pam_expected" == gnome && -n "$missing_gnome" ]]; then
      if [[ $pam_mismatch -eq 1 ]]; then
        printf -v diag_msg 'expected gnome keyring lines for de=%s missing from %s — restore with: %s %s' "$de" "$LOGIN_FILE" "$install_cmd" "$(pam_restore_hint "$de" gnome)"
      else
        printf -v diag_msg 'recorded gnome keyring lines missing from %s — restore with: %s %s' "$LOGIN_FILE" "$install_cmd" "$(pam_restore_hint "$de" gnome)"
      fi
      diag_record_check "$json_mode" "PAM keyring" "fail" "$diag_msg"
      issues=$((issues + 1))
      keyring_issue=1
    elif [[ "$pam_expected" == kwallet && -n "$missing_kwallet" ]]; then
      if [[ $pam_mismatch -eq 1 ]]; then
        printf -v diag_msg 'expected kwallet5 lines for de=%s missing from %s — restore with: %s %s' "$de" "$LOGIN_FILE" "$install_cmd" "$(pam_restore_hint "$de" kwallet)"
      else
        printf -v diag_msg 'recorded kwallet5 lines missing from %s — restore with: %s %s' "$LOGIN_FILE" "$install_cmd" "$(pam_restore_hint "$de" kwallet)"
      fi
      diag_record_check "$json_mode" "PAM keyring" "fail" "$diag_msg"
      issues=$((issues + 1))
      keyring_issue=1
    elif [[ -n "$builtin_backend" ]]; then
      if { [[ "$builtin_backend" == gnome && $has_gnome_line -eq 1 && -n "$missing_gnome" ]]; } ||
        { [[ "$builtin_backend" == kwallet && $has_kwallet_line -eq 1 && -n "$missing_kwallet" ]]; }; then
        printf -v diag_msg 'partial keyring PAM lines in %s — missing auth or session line; restore with: %s %s' "$LOGIN_FILE" "$install_cmd" "$(pam_restore_hint "$de" "$builtin_backend")"
        diag_record_check "$json_mode" "PAM keyring" "fail" "$diag_msg"
        issues=$((issues + 1))
        keyring_issue=1
      fi
    elif { [[ $has_gnome_line -eq 1 && -n "$missing_gnome" ]]; } || { [[ $has_kwallet_line -eq 1 && -n "$missing_kwallet" ]]; }; then
      local partial_backend="$lines_expected"
      if [[ -z "$partial_backend" ]]; then
        if [[ $has_kwallet_line -eq 1 && -n "$missing_kwallet" && $has_gnome_line -eq 0 ]]; then
          partial_backend="kwallet"
        elif [[ $has_gnome_line -eq 1 && -n "$missing_gnome" && $has_kwallet_line -eq 0 ]]; then
          partial_backend="gnome"
        fi
      fi
      printf -v diag_msg 'partial keyring PAM lines in %s — missing auth or session line; restore with: %s %s' "$LOGIN_FILE" "$install_cmd" "$(pam_restore_hint "$de" "$partial_backend")"
      diag_record_check "$json_mode" "PAM keyring" "fail" "$diag_msg"
      issues=$((issues + 1))
      keyring_issue=1
    fi

    if [[ -n "$builtin_backend" && $lines_no_keyring -ne 1 ]]; then
      if [[ "$builtin_backend" != gnome && $has_gnome_line -eq 1 && -n "$missing_gnome" ]]; then
        printf -v diag_msg 'partial gnome PAM lines in %s do not belong to %s (%s) — remove or complete them manually if unneeded' \
          "$LOGIN_FILE" "$lines_for" "$builtin_backend"
        diag_record_check "$json_mode" "PAM foreign keyring" "warn" "$diag_msg"
        warnings=$((warnings + 1))
      fi
      if [[ "$builtin_backend" != kwallet && $has_kwallet_line -eq 1 && -n "$missing_kwallet" ]]; then
        printf -v diag_msg 'partial kwallet PAM lines in %s do not belong to %s (%s) — remove or complete them manually if unneeded' \
          "$LOGIN_FILE" "$lines_for" "$builtin_backend"
        diag_record_check "$json_mode" "PAM foreign keyring" "warn" "$diag_msg"
        warnings=$((warnings + 1))
      fi
    fi

    local missing_keyring_mods=()
    if [[ -z "$missing_gnome" ]]; then
      keyring_configured=1
      if [[ ! -e "${SESSION_ROOT:-}/usr/lib/security/pam_gnome_keyring.so" ]]; then
        missing_keyring_mods+=("${SESSION_ROOT:-}/usr/lib/security/pam_gnome_keyring.so missing — $(keyring_off_remedy pam_gnome_keyring.so || echo "install gnome-keyring")")
      fi
    fi
    if [[ -z "$missing_kwallet" ]]; then
      keyring_configured=1
      if [[ ! -e "${SESSION_ROOT:-}/usr/lib/security/pam_kwallet5.so" ]]; then
        missing_keyring_mods+=("${SESSION_ROOT:-}/usr/lib/security/pam_kwallet5.so missing — $(keyring_off_remedy pam_kwallet5.so || echo "install kwallet-pam")")
      fi
    fi
    if [[ ${#missing_keyring_mods[@]} -gt 0 ]]; then
      diag_msg="${missing_keyring_mods[0]}"
      if [[ ${#missing_keyring_mods[@]} -gt 1 ]]; then
        printf -v diag_msg '%s; %s' "${missing_keyring_mods[0]}" "${missing_keyring_mods[1]}"
      fi
      diag_record_check "$json_mode" "PAM keyring module" "fail" "$diag_msg"
      issues=$((issues + 1))
      keyring_issue=1
    fi
    local locked_note=""
    if [[ $second -eq 1 && $keyring_configured -eq 1 ]]; then
      # From here on pam_expected is the keyring of this account that the lines unlock.
      if [[ -n "$missing_kwallet" ]]; then
        pam_expected=gnome
      elif [[ -n "$missing_gnome" ]]; then
        pam_expected=kwallet
      else
        pam_expected="${own_backend:-$pam_expected}"
      fi
      if [[ ${choices_no_keyring:-0} -ne 1 && -n "$own_backend" && "$own_backend" != "$pam_expected" ]]; then
        local unlocked="GNOME Keyring" locked=KWallet
        [[ "$pam_expected" == gnome ]] || unlocked=KWallet locked="GNOME Keyring"
        printf -v locked_note "%s unlocks %s, as the owner's desktop needs, so the %s that de=%s uses stays locked after a TTY1 login" \
          "$LOGIN_FILE" "$unlocked" "$locked" "$de"
      fi
    fi
    local keyring_mod="pam_gnome_keyring.so"
    if [[ -z "$missing_kwallet" && ( -n "$missing_gnome" || "${pam_expected:-${saved_keyring:-$builtin_backend}}" == kwallet ) ]]; then
      keyring_mod="pam_kwallet5.so"
    fi
    # lightXDM replaces the GNOME auth line of an earlier release only when the backup shows a login file without it.
    local old_auth="" old_backup="${LOGIN_FILE}.lightxdm.bak"
    [[ -e "$old_backup" || -L "$old_backup" ]] || old_backup="$(legacy_pam_backup_candidate 1)" || old_backup=""
    [[ ! -L "$old_backup" ]] || old_backup=""
    if old_auth="$(old_gnome_auth_line "$login_content")"; then
      printf -v diag_msg '%s has a keyring line of an older lightXDM (%s), which accepts a wrong password when no other rule decides' \
        "$LOGIN_FILE" "$old_auth"
      if [[ $lines_no_keyring -eq 1 ]]; then
        diag_msg+=" — $(keyring_off_remedy pam_gnome_keyring.so)"
      elif [[ -n "$old_backup" ]] && ! grep -Fxq -- "$old_auth" "$old_backup" 2>/dev/null; then
        diag_msg+=" — replace it with: $install_cmd $(pam_restore_hint "$de" "${lines_expected:-gnome}")"
      else
        diag_msg+=" — change it by hand to: $PAM_GNOME_KEYRING_AUTH"
      fi
      diag_record_check "$json_mode" "PAM keyring" "warn" "$diag_msg"
      warnings=$((warnings + 1))
    elif [[ $keyring_issue -eq 0 && $keyring_configured -eq 1 ]]; then
      # A line of the user's own: lightXDM adds force_run to its line and keeps an existing one as it is.
      if [[ "$keyring_mod" == pam_kwallet5.so && $lines_no_keyring -ne 1 ]] && ! pam_rules_awk '
        parse_rule() && type == "session" && module == "pam_kwallet5.so" {
          for (i = 1; i <= NF; i++) if ($i == "force_run") found = 1
        }
        END { exit !found }
      ' <<<"$login_content"; then
        printf -v diag_msg 'the pam_kwallet5.so session line in %s has no force_run, so KWallet stays locked after a TTY1 login — add force_run to that line' "$LOGIN_FILE"
        diag_record_check "$json_mode" "PAM keyring" "warn" "$diag_msg"
        warnings=$((warnings + 1))
      elif [[ -n "$locked_note" ]]; then
        diag_record_check "$json_mode" "PAM keyring" "info" "$locked_note" "$locked_note"
      else
        diag_record_check "$json_mode" "PAM keyring" "ok" "$LOGIN_FILE"
      fi
    fi
    if [[ $keyring_configured -eq 1 && ${choices_no_keyring:-0} -ne 1 ]] && ! keyring_unlock_removed; then
      local passwordless_hit=""
      if passwordless_hit="$(pam_passwordless_auth_before_keyring)" &&
        [[ "$passwordless_hit" =~ ^(.*):\ (pam_[a-z0-9_]+\.so)\ \((.*)\)$ ]]; then
        local pw_file="${BASH_REMATCH[1]}" pw_mod="${BASH_REMATCH[2]}"
        printf -v diag_msg '%s: %s can finish TTY1 login without the password %s needs; after a fingerprint or key login the keyring stays locked — type the password at TTY1 (skip the scan) or unlock it in the desktop' \
          "$pw_file" "$pw_mod" "$keyring_mod"
        diag_record_check "$json_mode" "PAM password-less login" "warn" "$diag_msg"
        warnings=$((warnings + 1))
      fi
    fi

    local expected_backend=""
    if ! keyring_unlock_removed; then
      if [[ "${choices_no_keyring:-0}" -ne 1 ]]; then
        expected_backend="${pam_expected:-${saved_keyring:-$builtin_backend}}"
        if [[ -z "$expected_backend" ]]; then
          if [[ $has_kwallet_line -eq 1 && $has_gnome_line -eq 0 ]]; then
            expected_backend="kwallet"
          elif [[ $has_gnome_line -eq 1 && $has_kwallet_line -eq 0 ]]; then
            expected_backend="gnome"
          fi
        fi
      elif [[ $keyring_configured -eq 1 && ( "$pam_record" == gnome || "$pam_record" == kwallet ) ]]; then
        # The recorded lines can still be there, and then they still unlock.
        expected_backend=gnome
        [[ "$keyring_mod" != pam_kwallet5.so ]] || expected_backend=kwallet
      fi
    fi
    local keyring_file="" keyring_day="" pw_change_day=""
    if [[ "$expected_backend" == gnome ]]; then
      local gnome_default_file="${XDG_DATA_HOME:-$HOME/.local/share}/keyrings/default"
      if [[ -e "$gnome_default_file" || -L "$gnome_default_file" ]]; then
        local gnome_def=""
        if [[ -f "$gnome_default_file" && -r "$gnome_default_file" ]]; then
          IFS=$' \t\r\n' read -r gnome_def <"$gnome_default_file" || true
        fi
        if [[ "$gnome_def" != "login" ]]; then
          printf -v diag_msg 'default keyring is "%s" (PAM unlocks login) — make login the default (seahorse, or echo login > %q)' \
            "${gnome_def:-empty}" "$gnome_default_file"
          diag_record_check "$json_mode" "Default keyring" "warn" "$diag_msg"
          warnings=$((warnings + 1))
        fi
      fi
      if keyring_predates_password_change gnome "$real_user" keyring_file keyring_day pw_change_day; then
        printf -v diag_msg '%s was last written on %s, before the last password change on %s; PAM cannot unlock it if it still uses the old password — open seahorse, select the Login keyring, choose Change Password, and enter the old password first, then the login password' \
          "$keyring_file" "$keyring_day" "$pw_change_day"
        diag_record_check "$json_mode" "Keyring password" "warn" "$diag_msg"
        warnings=$((warnings + 1))
      fi
    elif [[ "$expected_backend" == kwallet ]]; then
      local kwallet_rc="${XDG_CONFIG_HOME:-$HOME/.config}/kwalletrc"
      if [[ -f "$kwallet_rc" && -r "$kwallet_rc" ]]; then
        local in_wallet=0 kwallet_def="" has_kwallet_def=0 kwallet_enabled="" kline=""
        while IFS= read -r kline || [[ -n "$kline" ]]; do
          kline="${kline%$'\r'}"
          case "$kline" in
            "[Wallet]"* | "[wallet]"*) in_wallet=1 ;;
            "["*"]"*) in_wallet=0 ;;
            "Default Wallet="* | "Default Wallet ="* | "default wallet="* | "default wallet ="*)
              if [[ $in_wallet -eq 1 ]]; then
                has_kwallet_def=1
                kwallet_def="${kline#*=}"
                kwallet_def="${kwallet_def#"${kwallet_def%%[![:space:]]*}"}"
                kwallet_def="${kwallet_def%"${kwallet_def##*[![:space:]]}"}"
              fi
              ;;
            "Enabled="* | "Enabled ="* | "enabled="* | "enabled ="*)
              if [[ $in_wallet -eq 1 ]]; then
                kwallet_enabled="${kline#*=}"
                kwallet_enabled="${kwallet_enabled#"${kwallet_enabled%%[![:space:]]*}"}"
                kwallet_enabled="${kwallet_enabled%"${kwallet_enabled##*[![:space:]]}"}"
              fi
              ;;
          esac
        done <"$kwallet_rc"
        case "$kwallet_enabled" in
          [fF][aA][lL][sS][eE] | 0)
            printf -v diag_msg 'KDE Wallet is disabled (PAM unlocks kdewallet) — enable KDE Wallet (kwalletmanager / System Settings, or set Enabled=true in %s)' \
              "$kwallet_rc"
            diag_record_check "$json_mode" "Default keyring" "warn" "$diag_msg"
            warnings=$((warnings + 1))
            ;;
        esac
        if [[ $has_kwallet_def -eq 1 && "$kwallet_def" != "kdewallet" ]]; then
          printf -v diag_msg 'default wallet is "%s" (PAM unlocks kdewallet) — make kdewallet the default (kwalletmanager, or set Default Wallet=kdewallet in %s)' \
            "${kwallet_def:-empty}" "$kwallet_rc"
          diag_record_check "$json_mode" "Default keyring" "warn" "$diag_msg"
          warnings=$((warnings + 1))
        fi
      fi
      if keyring_predates_password_change kwallet "$real_user" keyring_file keyring_day pw_change_day; then
        printf -v diag_msg '%s was last written on %s, before the last password change on %s; PAM cannot unlock it if it still uses the old password — open kwalletmanager and use Change Password on kdewallet to match the login password' \
          "$keyring_file" "$keyring_day" "$pw_change_day"
        diag_record_check "$json_mode" "Keyring password" "warn" "$diag_msg"
        warnings=$((warnings + 1))
      fi
    fi

    local GNOME_PAM_STATUS_ID="" GNOME_PAM_STATUS_MSG="" GNOME_PAM_REQUIRED=0 gnome_transfer=""
    inspect_gnome_pam_status "$login_content" "$real_user" "$de"
    gnome_transfer="$(gnome_pam_transfer_steps "$real_user" "$de")"
    case "$GNOME_PAM_STATUS_ID" in
      configured)
        diag_record_check "$json_mode" "PAM GNOME session type" "ok" "$GNOME_SESSION_TYPE_DEST"
        ;;
      stale-non-gnome)
        # The message ends with its --fix remedy.
        diag_record_check "$json_mode" "PAM GNOME session type" "warn" "$GNOME_PAM_STATUS_MSG$fix_de_arg${dm_wait:-$home_wait}"
        warnings=$((warnings + 1))
        ;;
      other-user)
        if [[ $GNOME_PAM_REQUIRED -eq 1 ]]; then
          diag_record_check "$json_mode" "PAM GNOME session type" "fail" "$GNOME_PAM_STATUS_MSG"
          issues=$((issues + 1))
        elif [[ -z "$de" ]]; then
          diag_record_check "$json_mode" "PAM GNOME session type" "warn" "$GNOME_PAM_STATUS_MSG"
          warnings=$((warnings + 1))
        else
          diag_record_check "$json_mode" "PAM GNOME session type" "ok" "$GNOME_SESSION_TYPE_DEST"
        fi
        ;;
      symlink-ignored)
        printf -v diag_msg '%s or its directory is a symlink; lightXDM ignores symlinks' "$GNOME_SESSION_TYPE_DEST"
        diag_record_check "$json_mode" "PAM GNOME session type" "fail" "$diag_msg"
        issues=$((issues + 1))
        ;;
      not-regular)
        diag_record_check "$json_mode" "PAM GNOME session type" "fail" "$GNOME_PAM_STATUS_MSG"
        issues=$((issues + 1))
        ;;
      block-present-needs-root)
        diag_record_check "$json_mode" "PAM GNOME session type" "warn" "$GNOME_PAM_STATUS_MSG"
        warnings=$((warnings + 1))
        ;;
      late-block | invalid-session-type)
        diag_record_check "$json_mode" "PAM GNOME session type" "fail" "$GNOME_PAM_STATUS_MSG — restore with: $install_cmd $(gnome_pam_restore_cmd "$de")"
        issues=$((issues + 1))
        ;;
      block-present-missing-file)
        if [[ -z "$de" || $GNOME_PAM_REQUIRED -eq 1 ]]; then
          printf -v diag_msg 'missing %s referenced by %s — restore with: %s %s' "$GNOME_SESSION_TYPE_DEST" "$LOGIN_FILE" "$install_cmd" "$(gnome_pam_restore_cmd "$de")"
        else
          printf -v diag_msg 'missing %s referenced by %s — fix with: %s --fix%s%s' "$GNOME_SESSION_TYPE_DEST" "$LOGIN_FILE" "$install_cmd" "$fix_de_arg" "${dm_wait:-$home_wait}"
        fi
        diag_record_check "$json_mode" "PAM GNOME session type" "fail" "$diag_msg"
        issues=$((issues + 1))
        ;;
      edited-block)
        if [[ -z "$de" || $GNOME_PAM_REQUIRED -eq 1 ]]; then
          printf -v diag_msg "incomplete GNOME session-type block in %s — remove lightXDM's GNOME lines by hand or restore %s.lightxdm.bak, then restore with: %s %s" \
            "$LOGIN_FILE" "$LOGIN_FILE" "$install_cmd" "$(gnome_pam_restore_cmd "$de")"
        else
          printf -v diag_msg "incomplete GNOME session-type block in %s — remove lightXDM's GNOME lines by hand or restore %s.lightxdm.bak, then fix with: %s --fix%s%s" \
            "$LOGIN_FILE" "$LOGIN_FILE" "$install_cmd" "$fix_de_arg" "${dm_wait:-$home_wait}"
        fi
        diag_record_check "$json_mode" "PAM GNOME session type" "fail" "$diag_msg"
        issues=$((issues + 1))
        ;;
      file-without-block)
        if [[ $GNOME_PAM_REQUIRED -eq 1 ]]; then
          diag_msg="$GNOME_PAM_STATUS_MSG — ${gnome_transfer:-restore PAM block with: $install_cmd $(gnome_pam_restore_cmd "$de")}"
          diag_record_check "$json_mode" "PAM GNOME session type" "fail" "$diag_msg"
          issues=$((issues + 1))
        elif [[ -z "$de" ]]; then
          diag_msg="$GNOME_PAM_STATUS_MSG — ${gnome_transfer:-restore PAM block with: $install_cmd $(gnome_pam_restore_cmd "$de")}"
          diag_record_check "$json_mode" "PAM GNOME session type" "warn" "$diag_msg"
          warnings=$((warnings + 1))
        else
          printf -v diag_msg '%s — fix with: %s --fix%s%s' "$GNOME_PAM_STATUS_MSG" "$install_cmd" "$fix_de_arg" "${dm_wait:-$home_wait}"
          diag_record_check "$json_mode" "PAM GNOME session type" "warn" "$diag_msg"
          warnings=$((warnings + 1))
        fi
        ;;
      unknown-needs-root)
        if [[ $GNOME_PAM_REQUIRED -eq 1 ]]; then
          printf -v diag_msg 'GNOME Wayland session-type PAM block missing from %s; %s: %s — %s' \
            "$LOGIN_FILE" "$GNOME_SESSION_TYPE_DEST" "$GNOME_PAM_STATUS_MSG" "${gnome_transfer:-fix with: $install_cmd $(gnome_pam_restore_cmd "$de")}"
          diag_record_check "$json_mode" "PAM GNOME session type" "fail" "$diag_msg"
          issues=$((issues + 1))
        else
          printf -v diag_msg '%s: %s' "$GNOME_SESSION_TYPE_DEST" "$GNOME_PAM_STATUS_MSG"
          diag_record_check "$json_mode" "PAM GNOME session type" "warn" "$diag_msg"
          warnings=$((warnings + 1))
        fi
        ;;
      not-configured)
        if [[ $GNOME_PAM_REQUIRED -eq 1 ]]; then
          diag_msg="GNOME Wayland session-type PAM block missing from $LOGIN_FILE — ${gnome_transfer:-fix with: $install_cmd $(gnome_pam_restore_cmd "$de")}"
          diag_record_check "$json_mode" "PAM GNOME session type" "fail" "$diag_msg"
          issues=$((issues + 1))
        fi
        ;;
    esac

    if [[ -L "$pam_backup" ]]; then
      if [[ ! -e "$pam_backup" ]]; then
        printf -v diag_msg '%s is a broken symlink; lightXDM ignores symlinks' "$pam_backup"
      else
        printf -v diag_msg '%s is a symlink; lightXDM refuses symlinked PAM backups' "$pam_backup"
      fi
      diag_record_check "$json_mode" "PAM backup" "fail" "$diag_msg"
      issues=$((issues + 1))
    elif pam_path_needs_sudo "$pam_backup" 2; then
      printf -v diag_msg '%s: unknown (needs root) — inspect separately with sudo' "$pam_backup"
      diag_record_check "$json_mode" "PAM backup" "warn" "$diag_msg"
      warnings=$((warnings + 1))
    elif [[ -e "$pam_backup" && ! -f "$pam_backup" ]]; then
      printf -v diag_msg '%s is not a regular file' "$pam_backup"
      diag_record_check "$json_mode" "PAM backup" "fail" "$diag_msg"
      issues=$((issues + 1))
    fi
  elif [[ "$LOGIN_PATH_STATE" == "invalid" ]]; then
    printf -v diag_msg '%s — remove or fix it so %s is a regular file again (reinstall util-linux with sudo pacman -S util-linux, or restore %s.lightxdm.bak), then re-run %s %s' "$LOGIN_PATH_REASON" "$LOGIN_FILE" "$LOGIN_FILE" "$install_cmd" "$(pam_restore_hint "$de" "$pam_expected")"
    diag_record_check "$json_mode" "PAM login" "fail" "$diag_msg"
    issues=$((issues + 1))
  elif [[ "$LOGIN_PATH_STATE" == "missing" ]]; then
    printf -v diag_msg '%s is missing — reinstall util-linux (sudo pacman -S util-linux) or restore %s.lightxdm.bak, then re-run %s %s' "$LOGIN_FILE" "$LOGIN_FILE" "$install_cmd" "$(pam_restore_hint "$de" "$pam_expected")"
    diag_record_check "$json_mode" "PAM login" "fail" "$diag_msg"
    issues=$((issues + 1))
  else
    printf -v diag_msg '%s: unknown (needs root) — inspect PAM lines separately with sudo' "$LOGIN_FILE"
    diag_record_check "$json_mode" "PAM login" "warn" "$diag_msg"
    warnings=$((warnings + 1))
  fi

  # The rollback copy and earlier copies --pam-only --take-pacnew leaves beside LOGIN_FILE, as --status words them.
  local rollback_copy="${LOGIN_FILE}.lightxdm-pre-pacnew" rollback_dir="${LOGIN_FILE%/*}" rollback_prev
  [[ "$LOGIN_FILE" == */* ]] || rollback_dir=.
  case "$(pacnew_rollback_copy_state)" in
    regular)
      printf -v diag_msg '%s (kept by --pam-only --take-pacnew; once %s works, remove it with: sudo rm -- %q)' "$rollback_copy" "$LOGIN_FILE" "$rollback_copy"
      diag_record_check "$json_mode" "PAM rollback copy" "info" "$diag_msg" "$diag_msg"
      ;;
    symlink)
      printf -v diag_msg '%s is a symlink; --take-pacnew refuses it (remove it with: sudo rm -- %q)' "$rollback_copy" "$rollback_copy"
      diag_record_check "$json_mode" "PAM rollback copy" "fail" "$diag_msg"
      issues=$((issues + 1))
      ;;
    not-regular)
      printf -v diag_msg '%s is not a regular file; --take-pacnew refuses it (move it aside with: sudo %s)' "$rollback_copy" "$(move_aside_cmd "$rollback_copy" .lightxdm-moved)"
      diag_record_check "$json_mode" "PAM rollback copy" "fail" "$diag_msg"
      issues=$((issues + 1))
      ;;
    unknown-needs-root)
      diag_record_check "$json_mode" "PAM rollback copy" "warn" "unknown (needs root to inspect $rollback_dir)"
      warnings=$((warnings + 1))
      ;;
  esac
  while IFS= read -r rollback_prev; do
    printf -v diag_msg '%s (left by a failed --take-pacnew restore; compare it with %s, then remove it with: sudo rm -- %q)' "$rollback_prev" "$LOGIN_FILE" "$rollback_prev"
    diag_record_check "$json_mode" "PAM earlier rollback copy" "warn" "$diag_msg"
    warnings=$((warnings + 1))
  done < <(pacnew_rollback_prev_copies)

  local dp_word="" dp_dev="" dp_problem="" dp_files=() dp_file
  if [[ "$LOGIN_PATH_STATE" == "ok" ]] && disk_password_is_on 1; then
    # What the setting needs can go missing later. Only the owner's login uses it.
    if [[ "$MACHINE_OWNER_STATUS_CALLER" == owner ]] && dp_problem="$(disk_password_problem "$real_user")" &&
      [[ "$(disk_password_initramfs_kind)" == busybox ]]; then
      initcpio_hook_files dp_files
      for dp_file in "${dp_files[@]}"; do
        [[ -e "$dp_file" ]] || dp_problem="$dp_file is missing; put it back with: $install_cmd --disk-password on"
      done
    fi
    dp_word="$(disk_password_result_word 2>/dev/null || true)"
    [[ -z "$dp_problem" ]] || dp_word=problem
    case "$dp_word" in
      problem)
        diag_record_check "$json_mode" "Disk password" "warn" "enabled, but the next start will not use it: $dp_problem"
        warnings=$((warnings + 1))
        ;;
      used)
        diag_record_check "$json_mode" "Disk password" "ok" "enabled (last boot: used)"
        ;;
      other)
        dp_dev="$(root_luks_device 2>/dev/null || true)"
        printf -v diag_msg "enabled, but the passphrase typed last at this start was not the account password (%s says 'other') — nothing to do after a typing mistake; with several encrypted disks give them one passphrase or a key file; if the two differ, add the account password to the disk with: sudo cryptsetup luksAddKey %s" \
          "$DISK_PASSWORD_RESULT_FILE" "${dp_dev:-<LUKS-device>}"
        diag_record_check "$json_mode" "Disk password" "warn" "$diag_msg"
        warnings=$((warnings + 1))
        ;;
      none)
        printf -v diag_msg "enabled, but last boot left 'none' in %s (no disk passphrase arrived from the initramfs) — check the initramfs or turn it off with: %s --disk-password off" \
          "$DISK_PASSWORD_RESULT_FILE" "$install_cmd"
        diag_record_check "$json_mode" "Disk password" "warn" "$diag_msg"
        warnings=$((warnings + 1))
        ;;
      *)
        diag_record_check "$json_mode" "Disk password" "info" "enabled, waits for a restart" "enabled, waits for a restart"
        ;;
    esac
  elif [[ "$LOGIN_PATH_STATE" == "ok" ]]; then
    if disk_password_hook_present; then
      printf -v diag_msg 'initramfs hook files are present although the disk password lines are missing from %s (a package update or manual merge may have removed them) — re-enable with: %s --disk-password on, or remove the hook with: %s --disk-password off' \
        "$LOGIN_FILE" "$install_cmd" "$install_cmd"
      diag_record_check "$json_mode" "Disk password" "warn" "$diag_msg"
      warnings=$((warnings + 1))
    elif disk_password_pam_present 1; then
      printf -v diag_msg 'only one of the two disk password lines is in %s — restore both with: %s --disk-password on, or remove it with: %s --disk-password off' \
        "$LOGIN_FILE" "$install_cmd" "$install_cmd"
      diag_record_check "$json_mode" "Disk password" "warn" "$diag_msg"
      warnings=$((warnings + 1))
    fi
  elif disk_password_hook_present; then
    printf -v diag_msg 'initramfs hook files are present, but %s cannot be read without root to check the disk password lines' "$LOGIN_FILE"
    diag_record_check "$json_mode" "Disk password" "warn" "$diag_msg"
    warnings=$((warnings + 1))
  fi
}

# Verify post-install session, shell trigger, PAM, and systemd boot-recovery health without sudo or changes.
run_doctor() {
  local json_mode=0
  [[ "${1:-}" == "--json" ]] && json_mode=1
  _DIAG_CHECKS=()

  local LC_ALL=C issues=0 warnings=0 diag_msg=""
  local install_cmd update_cmd recover_cmd
  install_cmd="$(script_cmd install.sh)"
  update_cmd="$(script_cmd install.sh --update)"

  local real_user
  real_user="$(desktop_user)" || real_user=""
  # The writers' verdict: an unset or non-directory HOME, or a home link root alone does not control.
  local home_reason="" home_wait=""
  if ! home_reason="$(check_home_dir_safe 2>&1)"; then
    diag_record_check "$json_mode" "Home directory" "fail" "${home_reason#=> Refusing unsafe home directory: }"
    issues=$((issues + 1))
    # Every writer command refuses that same home, so a remedy naming one applies only after it is fixed.
    home_wait=" once the Home directory check passes"
  fi
  # The install and --fix stop as well while display-manager.service is a unit file or link the Display managers check
  # below fails on, or while an enabled display manager is blocked by an invalid DM_STATE_FILE line, so a remedy naming
  # either applies once that check passes too; ${dm_wait:-$home_wait} words it. When that check's remedy unmasks a
  # display manager masked for this boot only, they run once it is unmasked: the unit is then enabled, which they
  # disable (and the check fails until they do).
  local dm_unit_what="" dm_unit_fix="" dm_unmask="" dm_wait="" dm_record_blocks=0
  if command -v systemctl >/dev/null 2>&1; then
    local enabled_dms=() dm_unit dm_state_content dm_state_unreadable=0 dm_state_bad="" dm_state_dir=""
    set_parent_dir dm_state_dir "$DM_STATE_FILE"
    mapfile -t enabled_dms < <(detect_enabled_dms)
    if [[ -L "$dm_state_dir" || -L "$DM_STATE_FILE" ]]; then
      dm_state_bad="$DM_STATE_FILE or its directory is a symlink; lightXDM ignores symlinks"
    elif dm_state_bad="$(state_file_type_problem "$DM_STATE_FILE")"; then
      :
    elif [[ -f "$DM_STATE_FILE" && -r "$DM_STATE_FILE" ]]; then
      dm_state_content="$(cat -- "$DM_STATE_FILE")"
      # uninstall.sh refuses the whole record on the first line whose unit fails valid_dm_unit.
      if dm_unit="$(first_invalid_dm_record_unit "$dm_state_content")"; then
        printf -v dm_state_bad '%s records the invalid unit name %q, so uninstall.sh refuses the file — edit or remove that line with sudo' "$DM_STATE_FILE" "$dm_unit"
        dm_record_blocks=1
      fi
      while IFS= read -r dm_unit || [[ -n "$dm_unit" ]]; do
        [[ -n "$dm_unit" ]] || continue
        local dm_short="${dm_unit%.service}"
        if [[ " ${enabled_dms[*]} " != *" $dm_short "* ]] &&
          [[ "$(systemctl is-enabled "$dm_unit" 2>/dev/null || true)" == "enabled" ]]; then
          enabled_dms+=("$dm_short")
        fi
      done < <(recorded_dm_units "$dm_state_content")
      [[ ${#enabled_dms[@]} -gt 0 ]] || dm_record_blocks=0
    elif pam_path_needs_sudo "$DM_STATE_FILE" 1; then
      dm_state_unreadable=1
    fi
    if ! display_manager_unit_file dm_unit_what dm_unit_fix "" dm_unmask; then
      display_manager_losses dm_unit_what "${enabled_dms[@]}"
      dm_unit_fix="point the unit link directly at a regular file with the same unit name before retrying"
    fi
  fi
  if [[ -n "$dm_unit_what" || $dm_record_blocks -eq 1 ]]; then
    dm_wait=" once the Display managers check passes"
    [[ -z "$home_wait" ]] || dm_wait=" once the Home directory and Display managers checks pass"
    [[ $dm_record_blocks -eq 1 || -z "$dm_unmask" ]] || dm_wait=" once ${home_wait:+the Home directory check passes and }$dm_unmask is unmasked"
  fi

  local de="" saved_keyring="" choices_no_keyring=0 installed_any=0 DIAG_UNFINISHED_DE=""
  doctor_check_choices

  local saved_de="$de"
  # From here on it names only a desktop other than the saved one: --update refuses until that install is finished.
  [[ "$DIAG_UNFINISHED_DE" != "$saved_de" ]] || DIAG_UNFINISHED_DE=""
  # --fix passes its resolved desktop in $2, which can differ from the install choice reported above.
  de="${2:-$de}"
  local fix_de_arg="" refresh_cmd="$update_cmd$home_wait"
  # --recover, --fix and --update target the saved desktop; without a matching one, name --de or fall back to a plain install.
  recover_cmd="$install_cmd --recover"
  if [[ -z "$saved_de" || "$de" != "$saved_de" ]]; then
    fix_de_arg=" --de ${de:-<id>}"
    recover_cmd+="$fix_de_arg"
    refresh_cmd="$install_cmd --no-packages$fix_de_arg${dm_wait:-$home_wait}"
  fi
  recover_cmd+="$home_wait"
  if [[ -n "$DIAG_UNFINISHED_DE" ]]; then
    # --recover takes the saved desktop first. It stops while the programs of its desktop are missing, as after a stopped
    # package step or once they were removed in a switch; the unfinished install works in both.
    if ! (validate_repair_target_de --recover "${de:-$DIAG_UNFINISHED_DE}") >/dev/null 2>&1; then
      recover_cmd="$install_cmd --de <id>${dm_wait:-$home_wait}"
      # The rows below are about the desktop that install brings, as nothing starts the saved one any more. While none is
      # saved, they have forms of their own.
      if [[ -n "$saved_de" ]]; then
        de="$DIAG_UNFINISHED_DE" saved_de="" saved_keyring=""
        fix_de_arg=" --de $de"
      fi
    fi
    refresh_cmd="$recover_cmd"
  fi
  local template="" expected_mode="" active_launcher=""
  local wl="$HOME/.wayland-session" xi="$HOME/.xinitrc"
  doctor_check_session

  doctor_check_login_hooks

  doctor_check_autostart

  doctor_check_dotfiles

  local pam_expected="" keyring_configured=0
  local MACHINE_OWNER_UID="" OWNER_NOTE="" MACHINE_OWNER_STATUS_STATE="" MACHINE_OWNER_STATUS_CALLER="" DIAG_OWNER_SCOPE=""
  local owner_path="" owner_fresh_rc=0
  inspect_machine_owner_status
  case "$MACHINE_OWNER_STATUS_STATE" in
    assigned)
      if [[ "$MACHINE_OWNER_STATUS_CALLER" == secondary ]]; then
        diag_msg="$OWNER_NOTE You are UID $(login_actor_uid 2>/dev/null); only the owner can apply shared PAM, display-manager and autologin remedies."
        # The prose row already starts with the name OWNER_NOTE opens with.
        diag_record_check "$json_mode" "Machine login owner" "info" "$diag_msg" "${diag_msg#Machine login owner: }"
        DIAG_OWNER_SCOPE=" — owner-managed: only the machine login owner (UID $MACHINE_OWNER_UID) can apply this"
      fi
      ;;
    unassigned)
      machine_login_is_fresh 0 || owner_fresh_rc=$?
      if [[ $owner_fresh_rc -eq 1 || -n "$saved_de" ]]; then
        if [[ $owner_fresh_rc -eq 1 ]]; then
          diag_msg="unassigned while lightXDM state is present; adopt it with: sudo $install_cmd --set-owner <user>"
        else
          printf -v diag_msg "this computer's login settings are not set up for lightXDM — run %s%s" \
            "$(saved_install_command "$install_cmd" "$saved_de")$(missing_hook_option)" "$home_wait"
        fi
        diag_record_check "$json_mode" "Machine login owner" "warn" "$diag_msg"
        warnings=$((warnings + 1))
        # True for a remedy that needs no owner too (sudo systemctl disable).
        DIAG_OWNER_SCOPE=" — see Machine login owner first: lightXDM changes no shared login settings until an owner is recorded"
      fi
      ;;
    unknown-needs-root)
      diag_record_check "$json_mode" "Machine login owner" "warn" "unknown (needs root to inspect $MACHINE_OWNER_FILE); check it with: sudo $install_cmd --set-owner <user> --dry-run; the same command without --dry-run also makes the record readable for that user"
      warnings=$((warnings + 1))
      ;;
    unsafe-directory | unsafe-record)
      owner_path="$MACHINE_OWNER_FILE"
      [[ "$MACHINE_OWNER_STATUS_STATE" == unsafe-record ]] || owner_path="${MACHINE_OWNER_FILE%/*}"
      if [[ ! -L "$owner_path" ]] && { [[ "$MACHINE_OWNER_STATUS_STATE" == unsafe-directory && -d "$owner_path" ]] ||
        [[ "$MACHINE_OWNER_STATUS_STATE" == unsafe-record && -f "$owner_path" ]]; }; then
        printf -v diag_msg '%s Fix it with: sudo chown root:root -- %q && sudo chmod go-w -- %q, then check it with: sudo %s --set-owner <user> --dry-run' \
          "$OWNER_NOTE" "$owner_path" "$owner_path" "$install_cmd"
      else
        diag_msg="$OWNER_NOTE Replace it with a real directory (or regular file) owned by root, then check it with: sudo $install_cmd --set-owner <user> --dry-run"
      fi
      diag_record_check "$json_mode" "Machine login owner" "fail" "$diag_msg"
      issues=$((issues + 1))
      ;;
    invalid-record)
      printf -v diag_msg '%s Remove it with: sudo rm -- %q, then run: sudo %s --set-owner <user>' "$OWNER_NOTE" "$MACHINE_OWNER_FILE" "$install_cmd"
      diag_record_check "$json_mode" "Machine login owner" "fail" "$diag_msg"
      issues=$((issues + 1))
      ;;
  esac
  case "$MACHINE_OWNER_STATUS_STATE" in
    assigned | unassigned) ;;
    *) DIAG_OWNER_SCOPE=" — see Machine login owner first: lightXDM changes no shared login settings until that check passes" ;;
  esac
  doctor_check_pam

  doctor_check_boot

  doctor_check_environment

  local summary_msg=""
  if [[ $issues -eq 0 && $warnings -eq 0 ]]; then
    summary_msg="Doctor: PASS"
  elif [[ $issues -eq 0 ]]; then
    printf -v summary_msg 'Doctor: PASS (0 issue(s), %d warning(s))' "$warnings"
  elif [[ $warnings -gt 0 ]]; then
    printf -v summary_msg 'Doctor: FAIL (%d issue(s), %d warning(s) found above)' "$issues" "$warnings"
  else
    printf -v summary_msg 'Doctor: FAIL (%d issue(s) found above)' "$issues"
  fi

  if [[ $json_mode -eq 1 ]]; then
    local healthy_bool="false" doc_status="fail" json_out=""
    if [[ $issues -eq 0 ]]; then
      healthy_bool="true"
      if [[ $warnings -gt 0 ]]; then
        doc_status="warn"
      else
        doc_status="pass"
      fi
    fi
    json_out="$(
      printf '{\n'
      printf '  "mode": "doctor",\n'
      printf '  "healthy": %s,\n' "$healthy_bool"
      json_printf '  "status": %s,\n' "$doc_status"
      printf '  "issues": %d,\n' "$issues"
      printf '  "warnings": %d,\n' "$warnings"
      json_printf_or_null '  "de": %s,\n' "$de"
      json_printf '  "summary": %s,\n' "$summary_msg"
      if [[ ${#_DIAG_CHECKS[@]} -gt 0 ]]; then
        print_diag_checks_json "${_DIAG_CHECKS[@]}"
      else
        print_diag_checks_json
      fi
      printf '}\n'
    )"
    printf '%s\n' "$json_out" || return 1
  else
    printf '%s\n' "$summary_msg"
  fi
  [[ $issues -eq 0 ]]
}

# End a finished --update with the --doctor checks: only the warn and fail rows and the verdict. The update keeps its own
# status, because it leaves alone what the user chose and --doctor fails on, such as a display manager enabled again.
check_after_update() {
  local DIAG_PROBLEMS_ONLY=1
  log "Checking the setup ($(script_cmd install.sh) --doctor lists every check)..."
  run_doctor || true
}
