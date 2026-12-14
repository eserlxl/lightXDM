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
  output="$(busctl --user --auto-start=no get-property org.freedesktop.secrets \
    "/org/freedesktop/secrets/collection/$collection" org.freedesktop.Secret.Collection Locked 2>&1)" || status=$?
  if [[ $status -eq 0 ]]; then
    case "$output" in
      'b false')
        state="unlocked"
        unlocked_json="true"
        locked_json="false"
        result=0
        ;;
      'b true')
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
    local LC_ALL=C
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

# Verify the live desktop session (TTY1, session type against saved template, and keyring unlock).
run_verify_session() {
  local LC_ALL=C json_mode=0
  [[ "${1:-}" == "--json" ]] && json_mode=1

  local install_cmd
  install_cmd="$(script_cmd install.sh)"

  # shellcheck disable=SC2034  # scoped for read_install_choices in lib/choices.sh
  local SAVED_CHOICES_DE="" SAVED_CHOICES_NO_PACKAGES="" SAVED_CHOICES_PACKAGES="" SAVED_CHOICES_KEYRING="" SAVED_CHOICES_NO_KEYRING=""
  local de="" template="" expected_type="" template_err=0
  if read_install_choices; then
    de="$SAVED_CHOICES_DE"
  fi
  if [[ -n "$de" ]]; then
    if template="$(xinitrc_template "$de" 2>/dev/null)"; then
      if [[ "${template##*/}" == .wayland-session-* ]]; then
        expected_type="wayland"
      else
        expected_type="x11"
      fi
    else
      template_err=1
    fi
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
      failures=$((failures + 2))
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
        failures=$((failures + 1))
      fi

      local de_note=""
      [[ -z "$de" ]] || de_note=" for $de"
      if [[ $template_err -eq 1 ]]; then
        type_status="fail"
        type_detail="cannot resolve saved template${de_note}"
        type_fix="keep only one of ~/.config/lightxdm/.wayland-session-$de or .xinitrc-$de, then run: $install_cmd --doctor"
        failures=$((failures + 1))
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
          type_fix="restore GNOME's TTY1 Wayland PAM block with: $install_cmd $(gnome_pam_restore_cmd "$de") (or: $install_cmd --fix), then log in on TTY1 again"
        elif [[ "$expected_type" == "wayland" ]]; then
          type_fix="check ~/.wayland-session and TTY1 launcher with: $install_cmd --doctor (or restore with: $install_cmd --recover)"
        else
          type_fix="check ~/.xinitrc and ensure no executable ~/.wayland-session shadows startx with: $install_cmd --doctor (or restore with: $install_cmd --recover)"
        fi
        failures=$((failures + 1))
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
      failures=$((failures + 1))
      ;;
    *)
      keyring_reason="${keyring_out#*unavailable: }"
      keyring_reason="${keyring_reason//$'\r'/}"
      keyring_reason="${keyring_reason//$'\n'/ }"
      keyring_status="fail"
      keyring_detail="$keyring_backend collection '$keyring_collection' is unavailable: ${keyring_reason:-unknown error}"
      keyring_fix="check the D-Bus user session and PAM keyring setup with: $install_cmd --doctor (restore with: $install_cmd $(pam_restore_hint "$de" "$keyring_backend"))"
      failures=$((failures + 1))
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
      failures=$((failures + 1))
    fi
  fi

  if [[ $json_mode -eq 1 ]]; then
    local ok_bool="false" overall_status="fail"
    if [[ $failures -eq 0 ]]; then
      ok_bool="true"
      overall_status="pass"
    fi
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
    printf '    {"name": "power_off", "status": %s, "detail": %s, "fix": %s}\n' \
      "$(json_str "$power_status")" "$(json_str "$power_detail")" "$(json_str_or_null "$power_fix")"
    printf '  ]\n'
    printf '}\n'
    if [[ $failures -eq 0 ]]; then
      return 0
    fi
    return 1
  fi

  local label check_status check_detail check_fix idx
  local -a check_labels=("TTY" "Session type" "Keyring" "Power-off")
  local -a check_statuses=("$tty_status" "$type_status" "$keyring_status" "$power_status")
  local -a check_details=("$tty_detail" "$type_detail" "$keyring_detail" "$power_detail")
  local -a check_fixes=("$tty_fix" "$type_fix" "$keyring_fix" "$power_fix")
  for idx in 0 1 2 3; do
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
