#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2025-2026 Eser KUBALI
# SPDX-License-Identifier: GPL-3.0-or-later
# lib/verify-session.sh: session and keyring verification

# Read the existing collection without activating the secret service or prompting.
check_keyring_unlocked() {
  local backend="$1" collection output reason="" state="unavailable" unlocked_json="null" locked_json="null"
  local json_mode=0 status=0 result=2
  [[ "${2:-}" == "--json" ]] && json_mode=1
  case "$backend" in
    gnome) collection="login" ;;
    kwallet) collection="kdewallet" ;;
  esac
  # busctl reads --auto-start only for call and emit; get-property would start a stopped service.
  output="$(busctl --user --auto-start=no call org.freedesktop.secrets \
    "/org/freedesktop/secrets/collection/$collection" org.freedesktop.DBus.Properties Get ss \
    org.freedesktop.Secret.Collection Locked 2>&1)" || status=$?
  if [[ $status -eq 0 ]]; then
    case "$output" in
      'v b false')
        state="unlocked"
        unlocked_json="true"
        locked_json="false"
        result=0
        ;;
      'v b true')
        state="locked"
        unlocked_json="false"
        locked_json="true"
        result=1
        ;;
    esac
  fi
  if [[ "$state" == "unavailable" ]]; then
    reason="${output:-busctl returned no output (status $status)}"
  fi
  if [[ $json_mode -eq 1 ]]; then
    local LC_ALL=C json_out=""
    json_out="$(
      printf '{\n'
      printf '  "mode": "check-keyring",\n'
      printf '  "backend": %s,\n' "$(json_str "$backend")"
      printf '  "collection": %s,\n' "$(json_str "$collection")"
      printf '  "state": %s,\n' "$(json_str "$state")"
      printf '  "unlocked": %s,\n' "$unlocked_json"
      printf '  "locked": %s,\n' "$locked_json"
      printf '  "reason": %s,\n' "$(json_str_or_null "$reason")"
      printf '  "bus_exit_code": %d\n' "$status"
      printf '}\n'
    )"
    printf '%s\n' "$json_out" || return 1
    return "$result"
  fi
  case "$state" in
    unlocked)
      echo "Keyring collection '$collection' is unlocked."
      ;;
    locked)
      echo "Keyring collection '$collection' is locked."
      ;;
    *)
      log "Keyring collection '$collection' is unavailable: $reason"
      ;;
  esac
  return "$result"
}

# Query gpgconf or gpg-connect-agent with the session's HOME and GNUPGHOME.
_verify_session_gpg_query() {
  # gpg finds the session's agent socket from the HOME and GNUPGHOME strings, so ask with the session's,
  # not with the ones follow_home_link moved to the real directory (a local of an exported name stays exported).
  local HOME="${HOME_LINK_SESSION_HOME:-$HOME}" GNUPGHOME="${HOME_LINK_SESSION_GNUPGHOME-${GNUPGHOME-}}"
  case "$1" in
    ssh-socket)
      gpgconf --list-dirs agent-ssh-socket 2>/dev/null
      ;;
    startup-env)
      (
        set -o pipefail
        gpg-connect-agent --no-autostart 'GETINFO std_startup_env' /bye </dev/null 2>/dev/null | tr '\0' '\n'
      )
      ;;
    updatestartuptty)
      local reply
      reply="$(gpg-connect-agent --no-autostart updatestartuptty /bye </dev/null 2>/dev/null)" || return $?
      [[ "$reply" == OK* ]]
      ;;
    *)
      return 1
      ;;
  esac
}

# Succeed when two values of WAYLAND_DISPLAY or DISPLAY ($1 names the variable) mean the same display.
_verify_session_same_display() {
  local var="$1" left="$2" right="$3"
  # An X11 display name without a screen number means screen 0, and some desktops start programs with :0.0.
  if [[ "$var" == "DISPLAY" ]]; then
    [[ ! "$left" =~ :[0-9]+\.0$ ]] || left="${left%.0}"
    [[ ! "$right" =~ :[0-9]+\.0$ ]] || right="${right%.0}"
  fi
  [[ "$left" == "$right" ]]
}

# Check whether gpg-agent's startup environment matches the live display (sets run_verify_session locals).
_verify_session_check_gpg() {
  gpg_status="ok"
  gpg_detail=""
  gpg_fix=""
  if ! command -v gpgconf >/dev/null 2>&1; then
    gpg_status="skip"
    gpg_detail="gpgconf not found"
  elif ! command -v gpg-connect-agent >/dev/null 2>&1; then
    gpg_status="skip"
    gpg_detail="gpg-connect-agent not found"
  elif [[ -z "${SSH_AUTH_SOCK:-}" ]]; then
    gpg_status="skip"
    gpg_detail="SSH_AUTH_SOCK is not set to gpg-agent's SSH socket"
  else
    local gpg_ssh_sock="" gpg_var="" gpg_expected_val=""
    gpg_ssh_sock="$(_verify_session_gpg_query ssh-socket)" || gpg_ssh_sock=""
    gpg_ssh_sock="${gpg_ssh_sock%$'\r'}"
    if [[ -z "$gpg_ssh_sock" ]]; then
      gpg_status="skip"
      gpg_detail="SSH_AUTH_SOCK is not gpg-agent's SSH socket"
    elif [[ "$SSH_AUTH_SOCK" != "$gpg_ssh_sock" ]]; then
      gpg_status="skip"
      gpg_detail="SSH_AUTH_SOCK is $SSH_AUTH_SOCK, not gpg-agent's SSH socket ($gpg_ssh_sock)"
    elif [[ -n "${WAYLAND_DISPLAY:-}" ]]; then
      gpg_var="WAYLAND_DISPLAY"
      gpg_expected_val="$WAYLAND_DISPLAY"
    elif [[ -n "${DISPLAY:-}" ]]; then
      gpg_var="DISPLAY"
      gpg_expected_val="$DISPLAY"
    else
      gpg_status="skip"
      gpg_detail="neither WAYLAND_DISPLAY nor DISPLAY is set"
    fi

    if [[ -n "$gpg_var" ]]; then
      local gpg_out="" gpg_rc=0
      gpg_out="$(_verify_session_gpg_query startup-env)" || gpg_rc=$?
      if [[ $gpg_rc -ne 0 || -z "$gpg_out" ]]; then
        gpg_status="skip"
        gpg_detail="gpg-agent is not running"
      else
        local gpg_line="" gpg_field="" gpg_in_data=0 gpg_matched=0 gpg_seen=0 gpg_seen_val=""
        while IFS= read -r gpg_line || [[ -n "$gpg_line" ]]; do
          gpg_line="${gpg_line%$'\r'}"
          if [[ "$gpg_line" == "D "* ]]; then
            gpg_in_data=1
            gpg_field="${gpg_line#D }"
          elif [[ $gpg_in_data -eq 1 && -n "$gpg_line" ]]; then
            case "$gpg_line" in
              OK | "OK "* | "ERR "* | "S "* | "INQUIRE "* | "#"* )
                gpg_in_data=0
                continue
                ;;
              *)
                gpg_field="$gpg_line"
                ;;
            esac
          else
            gpg_in_data=0
            continue
          fi
          if [[ "$gpg_field" == "${gpg_var}="* ]]; then
            gpg_seen=1
            gpg_seen_val="${gpg_field#"${gpg_var}="}"
            if _verify_session_same_display "$gpg_var" "$gpg_seen_val" "$gpg_expected_val"; then
              gpg_matched=1
              break
            fi
          fi
        done <<<"$gpg_out"

        if [[ $gpg_matched -eq 1 ]]; then
          gpg_detail="startup env has ${gpg_var}=${gpg_seen_val}"
        else
          gpg_status="fail"
          if [[ $gpg_seen -eq 1 ]]; then
            gpg_detail="startup env has ${gpg_var}=${gpg_seen_val}, expected ${gpg_expected_val}"
          else
            gpg_detail="startup env is missing ${gpg_var} (expected ${gpg_expected_val})"
          fi
          gpg_fix="gpg-connect-agent updatestartuptty /bye (for a compositor without XDG autostart, add it to its startup; see $(doc_path gpg-agent.md))"
        fi
      fi
    fi
  fi
  return 0
}

# Check whether systemd's user environment matches the live display (sets run_verify_session locals).
_verify_session_check_activation() {
  activation_status="ok"
  activation_detail=""
  activation_fix=""
  activation_var=""
  local activation_expected_val=""
  if ! command -v systemctl >/dev/null 2>&1; then
    activation_status="skip"
    activation_detail="systemctl not found"
  elif [[ -n "${WAYLAND_DISPLAY:-}" ]]; then
    activation_var="WAYLAND_DISPLAY"
    activation_expected_val="$WAYLAND_DISPLAY"
  elif [[ -n "${DISPLAY:-}" ]]; then
    activation_var="DISPLAY"
    activation_expected_val="$DISPLAY"
  else
    activation_status="skip"
    activation_detail="neither WAYLAND_DISPLAY nor DISPLAY is set"
  fi

  if [[ -n "$activation_var" ]]; then
    local activation_out="" activation_rc=0
    activation_out="$(systemctl --user show-environment </dev/null 2>/dev/null)" || activation_rc=$?
    if [[ $activation_rc -ne 0 ]]; then
      activation_status="skip"
      activation_detail="systemd user manager is not reachable"
    else
      local activation_line="" activation_matched=0 activation_seen=0 activation_seen_val=""
      while IFS= read -r activation_line || [[ -n "$activation_line" ]]; do
        activation_line="${activation_line%$'\r'}"
        if [[ "$activation_line" == "${activation_var}="* ]]; then
          activation_seen=1
          activation_seen_val="${activation_line#"${activation_var}="}"
          if _verify_session_same_display "$activation_var" "$activation_seen_val" "$activation_expected_val"; then
            activation_matched=1
            break
          fi
        fi
      done <<<"$activation_out"

      if [[ $activation_matched -eq 1 ]]; then
        activation_detail="systemd user environment has ${activation_var}=${activation_seen_val}"
      else
        activation_status="fail"
        if [[ $activation_seen -eq 1 ]]; then
          activation_detail="systemd user environment has ${activation_var}=${activation_seen_val}, expected ${activation_expected_val}"
        else
          activation_detail="systemd user environment is missing ${activation_var} (expected ${activation_expected_val})"
        fi
        if [[ "$activation_var" == "WAYLAND_DISPLAY" ]]; then
          activation_fix="dbus-update-activation-environment --systemd WAYLAND_DISPLAY XDG_CURRENT_DESKTOP (run from the compositor's own startup, e.g. exec in sway or Hyprland config)"
        else
          activation_fix="dbus-update-activation-environment --systemd DISPLAY XAUTHORITY (run from ~/.xinitrc or your window manager's startup)"
        fi
      fi
    fi
  fi
  return 0
}

# Verify the live desktop session (TTY1, session type against saved template, keyring unlock, power-off, gpg-agent display, and activation display).
run_verify_session() {
  local LC_ALL=C json_mode=0 sync_mode=0 dry_run=0 arg=""
  for arg in "$@"; do
    case "$arg" in
      --json) json_mode=1 ;;
      --sync-env | sync) sync_mode=1 ;;
      --dry-run) dry_run=1 ;;
    esac
  done
  if [[ $sync_mode -eq 1 && $json_mode -eq 1 ]]; then
    log "--sync-env cannot be combined with --json."
    return 1
  fi
  if [[ $sync_mode -eq 1 && ( -n "${SSH_CONNECTION:-}" || -n "${SSH_TTY:-}" ) ]]; then
    log "Refusing --sync-env over SSH (SSH_CONNECTION or SSH_TTY is set); run it from a terminal inside the desktop session."
    return 1
  fi

  local install_cmd
  install_cmd="$(script_cmd install.sh)"

  # shellcheck disable=SC2034  # scoped for read_install_choices in lib/choices.sh
  local SAVED_CHOICES_DE="" SAVED_CHOICES_NO_PACKAGES="" SAVED_CHOICES_PACKAGES="" SAVED_CHOICES_KEYRING="" SAVED_CHOICES_NO_KEYRING=""
  local de="" template="" expected_type="" template_err=0
  if read_install_choices; then
    de="$SAVED_CHOICES_DE"
  fi
  if [[ -n "$de" ]] && ! template="$(xinitrc_template "$de" 2>/dev/null)"; then
    template_err=1
  # The template of a custom desktop can be gone; then the start files in the home tell the type.
  elif [[ -f "$template" && "${template##*/}" == .wayland-session-* ]]; then
    expected_type="wayland"
  elif [[ -f "$template" ]]; then
    expected_type="x11"
  elif [[ -f "$HOME/.wayland-session" && -x "$HOME/.wayland-session" ]]; then
    expected_type="wayland"
  elif [[ -f "$HOME/.xinitrc" ]]; then
    expected_type="x11"
  fi

  local needs_gnome=0
  needs_gnome_session_type "$de" && needs_gnome=1
  local session_id="${XDG_SESSION_ID:-}" session_id_source="" session_resolved=0
  if [[ -n "$session_id" ]]; then
    session_id_source="env"
  elif command -v loginctl >/dev/null 2>&1; then
    local auto_out="" auto_line="" auto_id=""
    if auto_out="$(loginctl show-session auto -p Id 2>/dev/null)"; then
      while IFS= read -r auto_line || [[ -n "$auto_line" ]]; do
        case "$auto_line" in
          Id=*)
            auto_id="${auto_line#Id=}"
            if [[ -n "$auto_id" && "$auto_id" =~ ^[[:alnum:]_.-]+$ ]]; then
              session_id="$auto_id"
              session_id_source="loginctl"
              session_resolved=1
            fi
            ;;
        esac
      done <<<"$auto_out"
    fi
  fi
  local session_tty="" session_type="" logind_type="" session_class="" type_source=""
  local tty_status="ok" tty_detail="" tty_fix=""
  local type_status="ok" type_detail="" type_fix=""
  local failures=0

  if [[ -z "$session_id" ]]; then
    tty_status="skip"
    tty_detail="XDG_SESSION_ID is unset; run from inside the desktop session"
    type_status="skip"
    type_detail="XDG_SESSION_ID is unset; run from inside the desktop session"
  else
    local loginctl_out="" loginctl_rc=0 loginctl_err="" line=""
    if ! command -v loginctl >/dev/null 2>&1; then
      loginctl_rc=127
      loginctl_err="loginctl not found"
    else
      loginctl_out="$(loginctl show-session "$session_id" -p TTY -p Type -p Class 2>&1)" || loginctl_rc=$?
      if [[ $loginctl_rc -ne 0 ]]; then
        loginctl_err="${loginctl_out//$'\r'/}"
        loginctl_err="${loginctl_err//$'\n'/ }"
        loginctl_err="${loginctl_err:-loginctl show-session exited $loginctl_rc}"
      fi
    fi

    if [[ $loginctl_rc -ne 0 ]]; then
      tty_status="fail"
      tty_detail="could not read session '$session_id': $loginctl_err"
      tty_fix="run from inside a systemd-logind desktop session or inspect: loginctl session-status"
      type_status="fail"
      type_detail="could not read session '$session_id': $loginctl_err"
      type_fix="$tty_fix"
    else
      while IFS= read -r line || [[ -n "$line" ]]; do
        case "$line" in
          TTY=*) session_tty="${line#TTY=}" ;;
          Type=*) session_type="${line#Type=}" ;;
          Class=*) session_class="${line#Class=}" ;;
        esac
      done <<<"$loginctl_out"
      logind_type="$session_type"
      if [[ "$session_type" == "tty" && $needs_gnome -eq 0 ]]; then
        if [[ -n "${WAYLAND_DISPLAY:-}" ]]; then
          session_type="wayland"
          type_source="WAYLAND_DISPLAY"
        elif [[ -n "${DISPLAY:-}" ]]; then
          session_type="x11"
          type_source="DISPLAY"
        fi
      fi

      local class_note=""
      [[ -z "$session_class" ]] || class_note=", class=$session_class"
      if [[ "$session_tty" == "tty1" ]]; then
        tty_detail="tty1${class_note}"
      else
        tty_status="fail"
        tty_detail="got ${session_tty:-none}, expected tty1${class_note}"
        tty_fix="log in on TTY1 (Ctrl+Alt+F1) and check disabled display managers with: $install_cmd --doctor"
      fi

      local de_note=""
      [[ -z "$de" ]] || de_note=" for $de"
      if [[ $template_err -eq 1 ]]; then
        type_status="fail"
        type_detail="cannot resolve saved template${de_note}"
        type_fix="keep only one of ~/.config/lightxdm/.wayland-session-$de or .xinitrc-$de, then run: $install_cmd --doctor"
      elif [[ -z "$expected_type" && -n "$de" && "$session_type" != x11 && "$session_type" != wayland ]]; then
        type_status="fail"
        type_detail="got ${session_type:-none}, expected a desktop session${de_note}; no usable template or start file is left"
        type_fix="see what is missing with: $install_cmd --doctor"
      elif [[ -z "$expected_type" ]]; then
        type_status="skip"
        type_detail="got ${session_type:-none}; no saved install choices or session launcher to infer expected type"
      elif [[ "$session_type" == "$expected_type" ]]; then
        type_detail="${session_type}${de_note}"
        [[ -z "$type_source" ]] || type_detail+=" (logind type $logind_type; from $type_source)"
      else
        type_status="fail"
        type_detail="got ${session_type:-none}, expected ${expected_type}${de_note}"
        if [[ $needs_gnome -eq 1 && "$expected_type" == "wayland" ]]; then
          type_fix="restore GNOME's TTY1 Wayland PAM block with: $install_cmd $(gnome_pam_restore_cmd "$de")"
          [[ ! -f "$template" ]] || type_fix+=" (or: $install_cmd --fix)"
          type_fix+=", then log in on TTY1 again"
        elif [[ ! -f "$template" ]]; then
          type_fix="see what is missing with: $install_cmd --doctor"
        elif [[ "$expected_type" == "wayland" ]]; then
          type_fix="check ~/.wayland-session and TTY1 launcher with: $install_cmd --doctor (or restore with: $install_cmd --recover)"
        else
          type_fix="check ~/.xinitrc and ensure no executable ~/.wayland-session shadows startx with: $install_cmd --doctor (or restore with: $install_cmd --recover)"
        fi
      fi
    fi
    [[ $session_resolved -eq 0 ]] || tty_detail+="; session $session_id resolved by loginctl (XDG_SESSION_ID unset)"
  fi

  local keyring_backend="" keyring_collection="login" keyring_out="" keyring_rc=0
  local keyring_state="unavailable" keyring_unlocked="null" keyring_locked="null"
  local keyring_status="ok" keyring_detail="" keyring_fix="" keyring_reason=""
  keyring_backend="$(resolve_setup_gpg auto "" "")" || keyring_backend="gnome"
  [[ "$keyring_backend" != "kwallet" ]] || keyring_collection="kdewallet"
  # A --no-keyring install (autologin) leaves the keyring locked on purpose.
  if [[ "$SAVED_CHOICES_NO_KEYRING" == 1 ]]; then
    keyring_rc=3
  elif keyring_unlock_removed; then
    keyring_rc=4
  else
    keyring_out="$(check_keyring_unlocked "$keyring_backend" 2>&1)" || keyring_rc=$?
  fi
  case "$keyring_rc" in
    3)
      keyring_state="skipped"
      keyring_status="skip"
      keyring_detail="keyring unlock is off for this install (--no-keyring)"
      ;;
    4)
      keyring_state="skipped"
      keyring_status="skip"
      keyring_detail="keyring unlock is not configured in $LOGIN_FILE"
      ;;
    0)
      keyring_state="unlocked"
      keyring_unlocked="true"
      keyring_locked="false"
      keyring_detail="$keyring_backend collection '$keyring_collection' is unlocked"
      ;;
    1)
      keyring_state="locked"
      keyring_unlocked="false"
      keyring_locked="true"
      keyring_status="fail"
      keyring_detail="$keyring_backend collection '$keyring_collection' is locked"
      keyring_fix="check PAM keyring setup with: $install_cmd --doctor (restore with: $install_cmd $(pam_restore_hint "$de" "$keyring_backend")), log in with your password on TTY1, and match the keyring password to your login password"
      ;;
    *)
      keyring_reason="${keyring_out#*unavailable: }"
      keyring_reason="${keyring_reason//$'\r'/}"
      keyring_reason="${keyring_reason//$'\n'/ }"
      keyring_status="fail"
      keyring_detail="$keyring_backend collection '$keyring_collection' is unavailable: ${keyring_reason:-unknown error}"
      if [[ "$keyring_backend" == kwallet && -n "${PAM_KWALLET5_LOGIN:-}" ]] && ! is_builtin_de_id "$de"; then
        # PAM did its part and waits for this program, which many sessions do not start; Plasma starts it itself.
        keyring_fix="start /usr/lib/pam_kwallet_init in this session (to start it at every login, see $(doc_path kwallet-autounlock.md))"
      else
        keyring_fix="check the D-Bus user session and PAM keyring setup with: $install_cmd --doctor (restore with: $install_cmd $(pam_restore_hint "$de" "$keyring_backend"))"
      fi
      ;;
  esac

  local power_status="ok" power_detail="" power_fix=""
  local pkcheck_bin="${PKCHECK_BIN:-pkcheck}"
  if [[ -z "$session_id" ]]; then
    power_status="skip"
    power_detail="XDG_SESSION_ID is unset; run from inside the desktop session"
  elif ! command -v "$pkcheck_bin" >/dev/null 2>&1; then
    power_status="skip"
    power_detail="pkcheck not found (install polkit to check power-off authorization)"
  else
    local pkcheck_out="" pkcheck_rc=0 pkcheck_err=""
    pkcheck_out="$("$pkcheck_bin" --action-id org.freedesktop.login1.power-off --process $$ 2>&1)" || pkcheck_rc=$?
    if [[ $pkcheck_rc -eq 0 ]]; then
      power_detail="org.freedesktop.login1.power-off is allowed without a password"
    else
      power_status="fail"
      pkcheck_err="${pkcheck_out//$'\r'/}"
      pkcheck_err="${pkcheck_err//$'\n'/ }"
      power_detail="org.freedesktop.login1.power-off needs authentication (pkcheck exited $pkcheck_rc)"
      [[ -z "$pkcheck_err" ]] || power_detail+=": $pkcheck_err"
      power_fix="log in on TTY1 so the session is active and local (check with: loginctl session-status), then see $(doc_path polkit-support.md)"
    fi
  fi

  local gpg_status="ok" gpg_detail="" gpg_fix=""
  local activation_status="ok" activation_detail="" activation_fix="" activation_var=""
  _verify_session_check_gpg
  _verify_session_check_activation

  if [[ $sync_mode -eq 1 ]]; then
    local synced_any=0 sync_gpg_rc=0 sync_act_rc=0 sync_act_note=""
    local sync_gpg_cmd="gpg-connect-agent --no-autostart updatestartuptty /bye"
    local -a sync_act_vars=()
    local sync_act_cmd="" sync_var=""

    if [[ "$gpg_status" == "fail" ]]; then
      if [[ $dry_run -eq 1 ]]; then
        printf 'would run: %s\n' "$sync_gpg_cmd"
      else
        sync_gpg_rc=0
        _verify_session_gpg_query updatestartuptty || sync_gpg_rc=$?
        synced_any=1
        if [[ $sync_gpg_rc -eq 0 ]]; then
          printf 'synced: gpg_agent_display (%s)\n' "$sync_gpg_cmd"
        else
          printf 'sync failed: gpg_agent_display (%s; exited %d)\n' "$sync_gpg_cmd" "$sync_gpg_rc"
        fi
      fi
    fi

    if [[ "$activation_status" == "fail" ]]; then
      if [[ "$activation_var" == "WAYLAND_DISPLAY" ]]; then
        for sync_var in WAYLAND_DISPLAY XDG_CURRENT_DESKTOP; do
          [[ -z "${!sync_var:-}" ]] || sync_act_vars+=("$sync_var")
        done
      elif [[ "$activation_var" == "DISPLAY" ]]; then
        for sync_var in DISPLAY XAUTHORITY; do
          [[ -z "${!sync_var:-}" ]] || sync_act_vars+=("$sync_var")
        done
      fi
      if ! command -v dbus-update-activation-environment >/dev/null 2>&1; then
        sync_act_note="dbus-update-activation-environment not found (cannot sync activation environment)"
      elif (( ${#sync_act_vars[@]} > 0 )); then
        sync_act_cmd="dbus-update-activation-environment --systemd ${sync_act_vars[*]}"
        if [[ $dry_run -eq 1 ]]; then
          printf 'would run: %s\n' "$sync_act_cmd"
        else
          sync_act_rc=0
          dbus-update-activation-environment --systemd "${sync_act_vars[@]}" </dev/null >/dev/null 2>&1 || sync_act_rc=$?
          synced_any=1
          if [[ $sync_act_rc -eq 0 ]]; then
            printf 'synced: activation_display (%s)\n' "$sync_act_cmd"
          else
            printf 'sync failed: activation_display (%s; exited %d)\n' "$sync_act_cmd" "$sync_act_rc"
          fi
        fi
      fi
    fi

    if [[ $synced_any -eq 1 ]]; then
      _verify_session_check_gpg
      _verify_session_check_activation
    fi
    if [[ -n "$sync_act_note" && "$activation_status" == "fail" ]]; then
      activation_detail="${activation_detail}; ${sync_act_note}"
    fi
  fi

  failures=0
  local status_item=""
  for status_item in "$tty_status" "$type_status" "$keyring_status" "$power_status" "$gpg_status" "$activation_status"; do
    if [[ "$status_item" == "fail" ]]; then
      failures=$((failures + 1))
    fi
  done

  if [[ $json_mode -eq 1 ]]; then
    local ok_bool="false" overall_status="fail" json_out=""
    if [[ $failures -eq 0 ]]; then
      ok_bool="true"
      overall_status="pass"
    fi
    json_out="$(
      printf '{\n'
      printf '  "mode": "verify-session",\n'
      printf '  "ok": %s,\n' "$ok_bool"
      printf '  "status": %s,\n' "$(json_str "$overall_status")"
      printf '  "failures": %d,\n' "$failures"
      printf '  "de": %s,\n' "$(json_str_or_null "$de")"
      printf '  "session_id": %s,\n' "$(json_str_or_null "$session_id")"
      printf '  "session_id_source": %s,\n' "$(json_str_or_null "$session_id_source")"
      printf '  "session": {\n'
      printf '    "tty": %s,\n' "$(json_str_or_null "$session_tty")"
      printf '    "expected_tty": "tty1",\n'
      printf '    "type": %s,\n' "$(json_str_or_null "$session_type")"
      printf '    "logind_type": %s,\n' "$(json_str_or_null "$logind_type")"
      printf '    "expected_type": %s,\n' "$(json_str_or_null "$expected_type")"
      printf '    "class": %s\n' "$(json_str_or_null "$session_class")"
      printf '  },\n'
      printf '  "keyring": {\n'
      printf '    "backend": %s,\n' "$(json_str "$keyring_backend")"
      printf '    "collection": %s,\n' "$(json_str "$keyring_collection")"
      printf '    "state": %s,\n' "$(json_str "$keyring_state")"
      printf '    "unlocked": %s,\n' "$keyring_unlocked"
      printf '    "locked": %s\n' "$keyring_locked"
      printf '  },\n'
      printf '  "checks": [\n'
      printf '    {"name": "tty", "status": %s, "detail": %s, "fix": %s},\n' \
        "$(json_str "$tty_status")" "$(json_str "$tty_detail")" "$(json_str_or_null "$tty_fix")"
      printf '    {"name": "type", "status": %s, "detail": %s, "fix": %s},\n' \
        "$(json_str "$type_status")" "$(json_str "$type_detail")" "$(json_str_or_null "$type_fix")"
      printf '    {"name": "keyring", "status": %s, "detail": %s, "fix": %s},\n' \
        "$(json_str "$keyring_status")" "$(json_str "$keyring_detail")" "$(json_str_or_null "$keyring_fix")"
      printf '    {"name": "power_off", "status": %s, "detail": %s, "fix": %s},\n' \
        "$(json_str "$power_status")" "$(json_str "$power_detail")" "$(json_str_or_null "$power_fix")"
      printf '    {"name": "gpg_agent_display", "status": %s, "detail": %s, "fix": %s},\n' \
        "$(json_str "$gpg_status")" "$(json_str "$gpg_detail")" "$(json_str_or_null "$gpg_fix")"
      printf '    {"name": "activation_display", "status": %s, "detail": %s, "fix": %s}\n' \
        "$(json_str "$activation_status")" "$(json_str "$activation_detail")" "$(json_str_or_null "$activation_fix")"
      printf '  ]\n'
      printf '}\n'
    )"
    printf '%s\n' "$json_out" || return 1
    if [[ $failures -eq 0 ]]; then
      return 0
    fi
    return 1
  fi

  local label check_status check_detail check_fix idx
  local -a check_labels=("TTY" "Session type" "Keyring" "Power-off" "GPG agent display" "Activation display")
  local -a check_statuses=("$tty_status" "$type_status" "$keyring_status" "$power_status" "$gpg_status" "$activation_status")
  local -a check_details=("$tty_detail" "$type_detail" "$keyring_detail" "$power_detail" "$gpg_detail" "$activation_detail")
  local -a check_fixes=("$tty_fix" "$type_fix" "$keyring_fix" "$power_fix" "$gpg_fix" "$activation_fix")
  for idx in 0 1 2 3 4 5; do
    label="${check_labels[$idx]}"
    check_status="${check_statuses[$idx]}"
    check_detail="${check_details[$idx]}"
    check_fix="${check_fixes[$idx]}"
    if [[ -n "$check_fix" ]]; then
      printf '%s: %s (%s) — fix: %s\n' "$label" "$check_status" "$check_detail" "$check_fix"
    else
      printf '%s: %s (%s)\n' "$label" "$check_status" "$check_detail"
    fi
  done
  if [[ $failures -eq 0 ]]; then
    return 0
  fi
  return 1
}
