#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2025-2026 Eser KUBALI
# SPDX-License-Identifier: GPL-3.0-or-later
# lightXDM install script for Arch Linux
# Installs a desktop and its TTY1 session, with PAM keyring unlock and optional autologin
# shellcheck source-path=SCRIPTDIR
set -e

# --- Configuration ---
SCRIPT_DIR="$(CDPATH='' cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
readonly DM_LIST=(sddm lightdm gdm lxdm)
readonly DISPLAY_MANAGER_LINK="${DISPLAY_MANAGER_LINK:-/etc/systemd/system/display-manager.service}"
# systemd's unit path, searched in this order; SYSTEMD_UNIT_DIRS replaces it.
readonly SYSTEMD_DEFAULT_UNIT_DIRS="/etc/systemd/system:/run/systemd/system:/usr/local/lib/systemd/system:/usr/lib/systemd/system"
readonly DM_STATE_FILE="${DM_STATE_FILE:-/etc/lightxdm/disabled-display-managers}"
readonly LOGIN_FILE="${LOGIN_FILE:-/etc/pam.d/login}"
readonly GNOME_SESSION_TYPE_DEST="${GNOME_SESSION_TYPE_DEST:-/etc/lightxdm/gnome-session-type.conf}"
readonly PAM_KEYRING_STATE="${PAM_KEYRING_STATE:-/etc/lightxdm/pam-keyring}"
readonly PAM_LOGIN_BASE_STATE="${PAM_LOGIN_BASE_STATE:-/etc/lightxdm/pam-login-base}"
readonly AUTOLOGIN_DROPIN_DIR="${AUTOLOGIN_DROPIN_DIR:-/etc/systemd/system/getty@tty1.service.d}"
readonly PAM_KWALLET_AUTH="auth       optional   pam_kwallet5.so"
readonly PAM_KWALLET_SESSION="session    optional   pam_kwallet5.so force_run"
readonly PAM_GNOME_KEYRING_AUTH="auth       optional   pam_gnome_keyring.so"
readonly PAM_GNOME_KEYRING_SESSION="session    optional   pam_gnome_keyring.so auto_start"
# Every keyring line lightXDM ever appended to the login file: the four above and the auth line
# installs before 2026-11-03 wrote. uninstall.sh keeps an identical list.
readonly LIGHTXDM_KEYRING_LINES=(
  "auth       optional   pam_kwallet5.so"
  "session    optional   pam_kwallet5.so force_run"
  "auth       optional   pam_gnome_keyring.so"
  "auth       optional   pam_gnome_keyring.so auto_start"
  "session    optional   pam_gnome_keyring.so auto_start"
)
readonly SESSION_SOURCE_PREFIX='# lightXDM source entry: '

# --- Functions ---

. "$(dirname "${BASH_SOURCE[0]}")/lib/common.sh"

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

# Start empty even if exported. A guided install shares the resolved account between preview and apply.
DESKTOP_USER=""
desktop_user() {
  local name="$DESKTOP_USER"
  if [[ -z "$name" && $EUID -eq 0 ]]; then
    name="${SUDO_USER:-}"
  fi
  if [[ -z "$name" ]]; then
    # id -un looks up the effective UID and can print the numeric UID on failure.
    name="$(id -un 2>/dev/null)" || return 1
    [[ -n "$name" ]] || return 1
  fi
  printf '%s\n' "$name"
}

resolve_desktop_user() {
  if ! DESKTOP_USER="$(desktop_user)"; then
    log "Cannot resolve the account name for effective UID $EUID."
    return 1
  fi
}

# Without a UID record, even a saved desktop or a username in PAM does not
# identify who may roll back the machine. Only a fresh full install claims it.
machine_login_is_fresh() {
  local file choices login_dir
  choices="$(install_choices_file)"
  [[ ! -e "$choices" && ! -L "$choices" ]] || return 1
  for file in "$DM_STATE_FILE" "$PAM_KEYRING_STATE" "$PAM_LOGIN_BASE_STATE" "$GNOME_SESSION_TYPE_DEST" \
    "${LOGIN_FILE}.lightxdm.bak" "${LOGIN_FILE}".lightxde.bak.* "$AUTOLOGIN_DROPIN_DIR/lightxdm-autologin.conf"; do
    [[ ! -e "$file" && ! -L "$file" ]] && ! pam_path_needs_sudo "$file" || return 1
  done
  local legacy="$AUTOLOGIN_DROPIN_DIR/override.conf"
  ! pam_path_needs_sudo "$legacy" && ! is_legacy_autologin_override "$legacy" &&
    ! pam_path_needs_sudo "$LOGIN_FILE" || return 1
  login_dir="${LOGIN_FILE%/*}"
  [[ ! -d "$login_dir" || -r "$login_dir" ]] || return 1
  if [[ -f "$LOGIN_FILE" ]]; then
    # A missing backup or backend record does not make existing managed lines safe to adopt.
    local marker='# lightXDM: GNOME on TTY1 needs a wayland session type (uninstall.sh removes this)'
    local rc=0
    grep -Fxq -f <(printf '%s\n' "$marker" "${LIGHTXDM_KEYRING_LINES[@]}") -- "$LOGIN_FILE" || rc=$?
    [[ $rc -eq 1 ]]
  fi
}

plan_install_owner() {
  local allow_claim="$1" preview="$2" dir="${MACHINE_OWNER_FILE%/*}"
  # --update reuses this decision and descriptor when it applies the saved choices.
  [[ -z "${install_uid:-}" ]] || return 0
  resolve_desktop_user || return 1
  install_uid="$(login_actor_uid)" || return 1
  inspect_machine_owner
  if [[ "$MACHINE_OWNER_UID" != none || "${UPDATE_RUN:-0}" == 1 || ! "$install_uid" =~ ^[1-9][0-9]*$ ]]; then
    allow_claim=0
  fi
  if [[ $preview -eq 0 ]]; then
    if [[ $allow_claim -eq 1 && ! -d "$dir" ]]; then
      # A configured home cannot claim the machine. For a possible first install,
      # create the lock directory before reading PAM or the rollback records.
      local choices
      choices="$(install_choices_file)"
      if [[ -e "$choices" || -L "$choices" ]]; then
        allow_claim=0
      else
        check_root || return 1
        authenticate_sudo "$non_interactive" "$DESKTOP_USER"
        sudo_ready=1
        sudo install -d -m755 -- "$dir" || return 1
      fi
    fi
    if machine_owner_matches "$install_uid" || [[ $allow_claim -eq 1 ]]; then
      lock_machine_owner || return 1
    fi
  fi
  shared_login=0 claim_owner=0
  if machine_owner_matches "$install_uid"; then
    shared_login=1
  elif [[ "$MACHINE_OWNER_UID" == none && $allow_claim -eq 1 ]] && machine_login_is_fresh; then
    shared_login=1 claim_owner=1
    OWNER_NOTE="Machine login owner: this install would assign $DESKTOP_USER (UID $install_uid)."
  else
    OWNER_NOTE+=" Shared login configuration is skipped for $DESKTOP_USER (UID $install_uid)."
  fi
}

# Publish the UID while holding the exclusive lock. Stage the complete record on
# the same filesystem so previews can always read either the old or the new UID.
write_machine_owner() (
  local uid="$1" staged
  shift
  staged="$("$@" mktemp -- "${MACHINE_OWNER_FILE%/*}/.owner-uid.XXXXXX")" || return 1
  trap '"$@" rm -f -- "$staged"' EXIT
  printf '%s\n' "$uid" | "$@" tee -- "$staged" >/dev/null &&
    "$@" chmod 644 -- "$staged" && "$@" mv -Tf -- "$staged" "$MACHINE_OWNER_FILE" || return 1
  trap - EXIT
)

set_machine_owner() {
  local user="$1" preview="$2" entry name uid dir="${MACHINE_OWNER_FILE%/*}"
  if ! entry="$(getent passwd "$user")" ||
    ! IFS=: read -r name _ uid _ <<<"$entry" || [[ "$name" != "$user" || ! "$uid" =~ ^[1-9][0-9]*$ ]]; then
    log "Choose an existing non-root account for --set-owner."
    return 1
  fi
  if [[ $preview -eq 0 && $EUID -eq 0 ]]; then
    if [[ ! -e "$dir" && ! -L "$dir" ]]; then
      install -d -m755 -- "$dir" || return 1
    fi
    lock_machine_owner || return 1
  else
    inspect_machine_owner
  fi
  log "$OWNER_NOTE"
  [[ -n "$MACHINE_OWNER_UID" && "$MACHINE_OWNER_UID" != unknown ]] || return 1
  if [[ "$preview" == 1 ]]; then
    printf 'Would assign machine login configuration to %s (UID %s).\n' "$name" "$uid"
    return 0
  fi
  if [[ $EUID -ne 0 ]]; then
    log "Run sudo $(script_cmd install.sh) --set-owner $(printf '%q' "$name") to assign the machine login configuration."
    return 1
  fi
  if [[ "$MACHINE_OWNER_UID" != "$uid" ]]; then
    write_machine_owner "$uid" || return 1
  fi
  log "Machine login owner: UID $uid."
}

# Keyring unlock was removed (uninstall.sh --keyring-only): no PAM keyring line and no lightXDM keyring record.
keyring_unlock_removed() {
  [[ -f "$LOGIN_FILE" && -r "$LOGIN_FILE" ]] &&
    ! pam_has_keyring_rule <"$LOGIN_FILE" &&
    ! pam_path_needs_sudo "$PAM_KEYRING_STATE" 1 && [[ ! -e "$PAM_KEYRING_STATE" && ! -L "$PAM_KEYRING_STATE" ]]
}

# Verify the live desktop session (TTY1, session type against saved template, and keyring unlock).
run_verify_session() {
  local LC_ALL=C json_mode=0
  [[ "${1:-}" == "--json" ]] && json_mode=1

  local install_cmd
  install_cmd="$(script_cmd install.sh)"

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

# Print dependencies no installed package provides. pacman returns 0 when all are satisfied and 127 when any are missing.
check_package_dependencies() {
  pacman -T -- "$@" 2>/dev/null
}

# Detect the installed desktop environment
detect_de() {
  local pair pkg de found=0
  local pairs=(
    plasma-desktop:plasma
    gnome-shell:gnome
    xfce4-session:xfce
    lxqt-session:lxqt
    lxde-common:lxde
    mate-session-manager:mate
    cinnamon:cinnamon
    budgie-desktop:budgie
    i3-wm:i3
  )
  for pair in "${pairs[@]}"; do
    pkg="${pair%%:*}"
    de="${pair#*:}"
    if check_package_dependencies "$pkg" >/dev/null; then
      echo "$de"
      found=1
    fi
  done
  if [[ $found -eq 0 ]]; then
    echo "unknown"
  fi
}

# Map a desktop id to its menu label
de_label() {
  case "$1" in
    plasma) echo "KDE Plasma" ;;
    gnome) echo "GNOME" ;;
    budgie) echo "Budgie" ;;
    xfce) echo "XFCE" ;;
    lxqt) echo "LXQt" ;;
    lxde) echo "LXDE" ;;
    mate) echo "MATE" ;;
    cinnamon) echo "Cinnamon" ;;
    i3) echo "i3" ;;
    *) echo "$1" ;;
  esac
}

# Run an interactive select menu for the given desktop ids
select_de_from_menu() {
  local prompt="$1"
  shift
  local ids=("$@")
  local options=() id label PS3 opt i
  for id in "${ids[@]}"; do
    label="$(de_label "$id")"
    options+=("$label")
  done
  options+=("Quit")

  PS3="$prompt"
  select opt in "${options[@]}"; do
    case "$opt" in
      "Quit")
        return 2
        ;;
      "")
        log "Invalid option $REPLY"
        ;;
      *)
        # Map the chosen label, not REPLY: select also accepts " 1" or "+1".
        for i in "${!ids[@]}"; do
          if [[ "${options[i]}" == "$opt" ]]; then
            echo "${ids[i]}"
            return 0
          fi
        done
        return 1
        ;;
    esac
  done
  return 1
}

# Prompt user to select a DE
prompt_de_selection() {
  log "No supported desktop environment detected."
  select_de_from_menu "Please select a desktop environment to install: " \
    xfce lxqt lxde mate cinnamon i3 plasma gnome budgie
}

# Prompt user to select among multiple detected DEs
prompt_detected_de_selection() {
  log "Multiple supported desktop environments detected: $*"
  select_de_from_menu "Please select a desktop environment to configure: " "$@"
}

# Print required packages for a desktop environment, one per line
list_packages() {
  local de="${1:-}" no_keyring=0
  if [[ "${2:-}" == "1" || "${2:-}" == "--no-keyring" ]]; then
    no_keyring=1
  fi
  local pkgs=()
  local base_pkgs=(xorg-server xorg-xinit udisks2 polkit gvfs gvfs-mtp gvfs-gphoto2 gvfs-afc)

  case "$de" in
    plasma)
      base_pkgs=(udisks2 polkit gvfs gvfs-mtp gvfs-gphoto2 gvfs-afc)
      pkgs=(plasma-desktop konsole dolphin kwallet-pam polkit-kde-agent)
      ;;
    gnome)
      base_pkgs=(udisks2 polkit gvfs gvfs-mtp gvfs-gphoto2 gvfs-afc)
      pkgs=(gnome-shell gnome-session gnome-control-center nautilus gnome-terminal gnome-keyring)
      ;;
    xfce)
      pkgs=(xfce4 xfce4-session xfce4-terminal gnome-keyring polkit-gnome)
      ;;
    lxqt)
      pkgs=(lxqt xdg-utils lxterminal gnome-keyring lxqt-policykit)
      ;;
    lxde)
      pkgs=(lxde-common lxsession lxpanel openbox pcmanfm lxterminal gnome-keyring)
      ;;
    mate)
      pkgs=(mate mate-terminal gnome-keyring)
      ;;
    cinnamon)
      pkgs=(cinnamon gnome-terminal gnome-keyring)
      ;;
    budgie)
      base_pkgs=(udisks2 polkit gvfs gvfs-mtp gvfs-gphoto2 gvfs-afc)
      pkgs=(budgie-desktop gnome-terminal gnome-keyring)
      ;;
    i3)
      pkgs=(i3 xterm dex gnome-keyring polkit-gnome)
      ;;
    *)
      log "Unsupported desktop environment: $de"
      return 1
      ;;
  esac

  if [[ $no_keyring -eq 1 ]]; then
    local pkg filtered_pkgs=()
    for pkg in "${pkgs[@]}"; do
      case "$pkg" in
        gnome-keyring | kwallet-pam) ;;
        *) filtered_pkgs+=("$pkg") ;;
      esac
    done
    pkgs=("${filtered_pkgs[@]}")
  fi

  printf '%s\n' "${base_pkgs[@]}" "${pkgs[@]}"
}

# Return 0 if the newest sync database in PACMAN_DB_DIR is older than 7 days
pacman_sync_db_stale() {
  local pacman_db_dir="${1:-${PACMAN_DB_DIR:-/var/lib/pacman}}"
  local -a sync_dbs=()
  local db_f newest_mtime=0 db_mtime=0 now=0
  for db_f in "$pacman_db_dir/sync/"*.db; do
    [[ -f "$db_f" ]] && sync_dbs+=("$db_f")
  done
  [[ ${#sync_dbs[@]} -gt 0 ]] || return 1
  for db_f in "${sync_dbs[@]}"; do
    db_mtime="$(stat -c %Y "$db_f" 2>/dev/null || echo 0)"
    (( db_mtime > newest_mtime )) && newest_mtime="$db_mtime"
  done
  now="$(date +%s 2>/dev/null || echo 0)"
  if (( now > 0 && newest_mtime > 0 && now - newest_mtime > 604800 )); then
    return 0
  fi
  return 1
}

# Expand unsatisfied targets in the caller's array. A group can include members satisfied by an
# installed provider (i3lock-color for i3lock). Keep the original targets if either query fails.
resolve_package_groups() {
  local -n targets="$1"
  local resolved_out resolved_pkgs=() deptest_out deptest_status=0
  if [[ ${#targets[@]} -gt 0 ]] &&
    resolved_out="$(pacman -Sp -dd --needed --noconfirm --print-format %n -- "${targets[@]}" 2>/dev/null)"; then
    mapfile -t resolved_pkgs < <(printf '%s' "$resolved_out")
    deptest_out="$(check_package_dependencies "${resolved_pkgs[@]}")" || deptest_status=$?
    case $deptest_status in
      0) targets=() ;;
      127) mapfile -t targets <<<"$deptest_out" ;;
    esac
  fi
}

# Install required packages
install_packages() {
  local de="${1:-}" pkg_output pkgs=()
  pkg_output="$(list_packages "$@")" || exit 1
  mapfile -t pkgs <<<"$pkg_output"
  if [[ "${UPDATE_RUN:-0}" == 1 ]]; then
    update_packages "$de" "${pkgs[@]}"
    return
  fi

  log "Installing required packages for $de..."
  # --needed skips only same-name packages; one an installed provider satisfies (budgie-desktop-git
  # for budgie-desktop) would make the --noconfirm transaction fail on the conflict. A failed
  # deptest falls back to the full list.
  local todo=() deptest_out deptest_status=0
  deptest_out="$(check_package_dependencies "${pkgs[@]}")" || deptest_status=$?
  case $deptest_status in
    0) ;;
    127) mapfile -t todo <<<"$deptest_out" ;;
    *) todo=("${pkgs[@]}") ;;
  esac
  resolve_package_groups todo
  if [[ ${#todo[@]} -gt 0 ]]; then
    sudo pacman -S --needed --noconfirm "${todo[@]}" || {
      local pacman_status=$?
      if pacman_sync_db_stale; then
        log "sync database is older than 7 days — run sudo pacman -Syu, then re-run"
      fi
      return "$pacman_status"
    }
  fi
  RECORDED_PACKAGES=("${pkgs[@]}")
}

# Print "install <pkg>" for unsatisfied packages from newly listed targets, including group members.
# Print "missing <pkg>" for previously listed targets left uninstalled. With no saved list, only
# report missing targets.
update_package_plan() {
  local choices_file recorded_line="" pkg deptest_out deptest_status=0
  local -a recorded=() unsatisfied=() added=()
  choices_file="$(install_choices_file)"
  if install_choices_readable "$choices_file"; then
    recorded_line="$(sed -n 's/^packages=//p' "$choices_file" 2>/dev/null | tail -n 1)"
  fi
  read -r -a recorded <<<"$recorded_line"
  deptest_out="$(check_package_dependencies "$@")" || deptest_status=$?
  mapfile -t unsatisfied <<<"$deptest_out"
  for pkg in "$@"; do
    if [[ -n "$recorded_line" && " ${recorded[*]} " != *" $pkg "* ]]; then
      if [[ $deptest_status -ne 0 && ( $deptest_status -ne 127 || " ${unsatisfied[*]} " == *" $pkg "* ) ]]; then
        added+=("$pkg")
      fi
    elif [[ " ${unsatisfied[*]} " == *" $pkg "* ]] && ! pacman -Qg -- "$pkg" >/dev/null 2>&1; then
      printf 'missing %s\n' "$pkg"
    fi
  done
  resolve_package_groups added
  for pkg in "${added[@]}"; do
    # A member of a new group may itself be a previously listed package the user removed.
    if [[ " ${recorded[*]} " != *" $pkg "* ]]; then
      printf 'install %s\n' "$pkg"
    fi
  done
}

# --update installs only the packages this lightXDM version adds and never reinstalls one the user
# removed; it says which ones it leaves out and how to install them.
update_packages() {
  local de="$1" what pkg
  shift
  local -a added=() missing=()
  while read -r what pkg; do
    case "$what" in
      install) added+=("$pkg") ;;
      missing) missing+=("$pkg") ;;
    esac
  done < <(update_package_plan "$@")
  if [[ ${#missing[@]} -gt 0 ]]; then
    log "Not installed, so --update leaves them out: ${missing[*]} (lightXDM lists them for $de). Install them again with: sudo pacman -S --needed ${missing[*]}"
  fi
  if [[ ${#added[@]} -gt 0 ]]; then
    log "Installing the packages this lightXDM version adds for $de: ${added[*]}"
    sudo pacman -S --needed --noconfirm "${added[@]}" || {
      local pacman_status=$?
      if pacman_sync_db_stale; then
        log "sync database is older than 7 days — run sudo pacman -Syu, then re-run"
      fi
      return "$pacman_status"
    }
  else
    log "No new packages for $de."
  fi
  RECORDED_PACKAGES=("$@")
  local choices_file recorded_line="" full_pkg
  local -a recorded=() full_pkgs=()
  choices_file="$(install_choices_file)"
  if install_choices_readable "$choices_file"; then
    recorded_line="$(sed -n 's/^packages=//p' "$choices_file" 2>/dev/null | tail -n 1)"
  fi
  if [[ -n "$recorded_line" ]]; then
    read -r -a recorded <<<"$recorded_line"
    mapfile -t full_pkgs < <(list_packages "$de" 2>/dev/null || true)
    for full_pkg in "${full_pkgs[@]}"; do
      case "$full_pkg" in
        gnome-keyring | kwallet-pam)
          if [[ " ${recorded[*]} " == *" $full_pkg "* && " ${RECORDED_PACKAGES[*]} " != *" $full_pkg "* ]]; then
            RECORDED_PACKAGES+=("$full_pkg")
          fi
          ;;
      esac
    done
  fi
}

# True when $1 is a regular file equal to any version of the bundled template for home dotfile $2
# (a file an older lightXDM installed), as pinned in dotfiles/template-history.sha256.
is_past_lightxdm_template() {
  local file="$1" pathspec hash
  case "$2" in
    .bash_profile) pathspec='dotfiles/.bash_profile' ;;
    .xinitrc) pathspec='dotfiles/.xinitrc*' ;;
    .wayland-session) pathspec='dotfiles/.wayland-session-*' ;;
    autostart/lightxdm-gpg-agent-tty.desktop | */autostart/lightxdm-gpg-agent-tty.desktop) pathspec='dotfiles/lightxdm-gpg-agent-tty.desktop' ;;
    .gpg-agent-*) pathspec='dotfiles/.gpg-agent-*' ;;
    *) return 1 ;;
  esac
  [[ -f "$file" && ! -L "$file" ]] || return 1
  hash="$(sha256sum <"$file")" || return 1
  grep -Fqx -- "${hash%% *}  $pathspec" "$SCRIPT_DIR/dotfiles/template-history.sha256" 2>/dev/null
}

# Check parent directories of $1 top-down without following symlinks.
# When $2 == "state", also checks dir and state_root (${dir%/*}, e.g. $XDG_STATE_HOME).
# Returns 0 if safe, 1 if any checked parent is a symlink, 2 if any exists as a non-directory;
# on 1 or 2, PATH_ISSUE_AT names that parent.
_path_parent_issue() {
  local target="$1" kind="${2:-home}" home="${HOME%/}" dir="" parent="" rel_dir="" check="" seg=""
  PATH_ISSUE_AT=""
  [[ -n "$home" ]] || home="/"
  if [[ "$target" == */* ]]; then
    dir="${target%/*}"
    while [[ "$dir" == */ && "$dir" != "/" ]]; do
      dir="${dir%/}"
    done
    [[ -n "$dir" ]] || dir="/"
  else
    dir="."
  fi
  if [[ "$dir" != "$home" ]]; then
    if [[ "$home" == "/" && "$dir" == /* ]]; then
      rel_dir="${dir#/}"
    elif [[ "$dir" == "$home/"* ]]; then
      rel_dir="${dir#"$home"/}"
    fi
  fi
  if [[ -n "$rel_dir" ]]; then
    check="$home"
    while [[ -n "$rel_dir" ]]; do
      if [[ "$rel_dir" == */* ]]; then
        seg="${rel_dir%%/*}"
        rel_dir="${rel_dir#*/}"
      else
        seg="$rel_dir"
        rel_dir=""
      fi
      [[ -n "$seg" ]] || continue
      [[ "$check" == "/" ]] && check="/$seg" || check="$check/$seg"
      if [[ -L "$check" ]]; then
        PATH_ISSUE_AT="$check"
        return 1
      elif [[ -e "$check" && ! -d "$check" ]]; then
        PATH_ISSUE_AT="$check"
        return 2
      fi
    done
  fi
  if [[ "$kind" == "state" ]]; then
    if [[ "$dir" == */* ]]; then
      parent="${dir%/*}"
      while [[ "$parent" == */ && "$parent" != "/" ]]; do
        parent="${parent%/}"
      done
      [[ -n "$parent" ]] || parent="/"
    else
      parent="."
    fi
    if [[ -L "$parent" ]]; then
      PATH_ISSUE_AT="$parent"
      return 1
    elif [[ -e "$parent" && ! -d "$parent" ]]; then
      PATH_ISSUE_AT="$parent"
      return 2
    fi
    if [[ -L "$dir" ]]; then
      PATH_ISSUE_AT="$dir"
      return 1
    elif [[ -e "$dir" && ! -d "$dir" ]]; then
      PATH_ISSUE_AT="$dir"
      return 2
    fi
  fi
  return 0
}

home_target_parent_is_safe() {
  # An absolute XDG config directory can live outside HOME. Walk its parents from / in that case.
  if [[ "$1" == /* && "$1" == */autostart/lightxdm-gpg-agent-tty.desktop && "$1" != "${HOME%/}/"* ]]; then
    HOME=/ _path_parent_issue "$1" home
    return
  fi
  _path_parent_issue "$1" home
}

state_path_is_safe() {
  _path_parent_issue "$1" state
}

# Print target $1 relative to HOME. Callers join "$HOME/x" with HOME as it is, so HOME=/ or HOME=/home/u/
# gives //x or /home/u//x: strip HOME's trailing slashes, then the HOME prefix and every slash after it.
_home_relpath() {
  local target="$1" home="$HOME"
  while [[ "$home" == */ ]]; do
    home="${home%/}"
  done
  if [[ "$target" == "$home/"* ]]; then
    target="${target#"$home/"}"
    while [[ "$target" == /* ]]; do
      target="${target#/}"
    done
  fi
  printf '%s\n' "$target"
}

# Refuse home dotfile $1 when preserve_dotfile could not back it up: cp would block reading a FIFO and
# refuses a directory, an unreadable file cannot be compared or copied, and in a directory lightXDM
# cannot search or write it can neither back the file up, note its absence nor install it
# (check_dotfile_dir_writable). The dry-run previews call it too, so they stop where the live run does.
check_dotfile_copyable() {
  local target="$1"
  if [[ -e "$target" && ! -L "$target" && ! -f "$target" ]]; then
    log "ERROR: $target is not a regular file; move it aside, then re-run."
    return 1
  fi
  if [[ -f "$target" && ! -L "$target" && ! -r "$target" ]]; then
    perm_fix u+r "$target"
    log "Cannot read $target$PERM_OWNER to preserve it; fix permissions on $target${PERM_FIX:+ ($PERM_FIX)} and re-run."
    return 1
  fi
  check_dotfile_dir_writable "$target"
}

# Give the remedy for path $2, which the user needs mode $1 on, ready to paste (path and user shell-quoted):
# PERM_FIX is the command and PERM_ADVICE "fix with: <command>". When someone else owns the path, chmod
# alone fails: PERM_OWNER names the owner (" (owned by <owner>)"), and the command chowns the path back
# first only when it is no symlink (chown follows one) and lies below a $HOME the user owns (callers refuse
# symlinked directories there first). $HOME itself, a path outside it or a symlink gets no command (and
# PERM_ADVICE "fix permissions on <path>"), so a remedy never chowns / or /home; for $XDG_STATE_HOME or a
# directory above it, check_dotfile_dir_writable then points XDG_STATE_HOME elsewhere instead.
perm_fix() {
  local home="${HOME:-}" user owner=""
  home="${home%/}"
  PERM_FIX="" PERM_OWNER="" PERM_ADVICE="fix permissions on $2"
  if [[ -O "$2" ]]; then
    printf -v PERM_FIX 'chmod %s -- %q' "$1" "$2"
  else
    owner="$(stat -L -c %U -- "$2" 2>/dev/null)" || owner=""
    PERM_OWNER="${owner:+ (owned by $owner)}"
    user="$(desktop_user)" || user=""
    if [[ -n "$user" && ! -L "$2" && "$2" == "$home"/?* && -O "${home:-/}" ]]; then
      printf -v PERM_FIX 'sudo chown %q: -- %q && chmod %s -- %q' "$user" "$2" "$1" "$2"
    fi
  fi
  [[ -z "$PERM_FIX" ]] || PERM_ADVICE="fix with: $PERM_FIX"
}

# Refuse home dotfile $1 when the nearest existing directory at or above its parent is not searchable or
# not writable, so a run stops with this message instead of a raw shell error from the write. With $2 =
# search only searchability counts, for a caller that writes nothing but must see whether $1 is there.
# On failure PATH_ISSUE_AT names that directory, or the non-directory found in its place, and perm_fix's PERM_*
# its remedy. A state file whose directory at fault is $XDG_STATE_HOME or one above it, with no command to fix it
# (/, /var/lib, /root), gets no chmod of a system directory: the user points XDG_STATE_HOME at one they can write.
check_dotfile_dir_writable() {
  local dir="${1%/*}"
  [[ "$1" == */* ]] || dir="."
  while [[ "$dir" == */* && ! -e "$dir" && ! -L "$dir" ]]; do
    dir="${dir%/*}"
  done
  [[ -n "$dir" ]] || dir="/"
  # A relative path's missing first component lies in the current directory.
  [[ -e "$dir" || -L "$dir" ]] || dir=.
  # A file or a dangling symlink there cannot hold $1, and a chmod would only hide that.
  if [[ ! -d "$dir" ]]; then
    PATH_ISSUE_AT="$dir"
    log "$dir is not a directory; make it a real directory, then re-run."
    return 1
  fi
  if [[ ! -x "$dir" || ( "${2:-}" != search && ! -w "$dir" ) ]]; then
    PATH_ISSUE_AT="$dir"
    perm_fix u+rwx "$dir"
    if [[ -z "$PERM_FIX" && -n "${XDG_STATE_HOME:-}" && "$1" == "$XDG_STATE_HOME"/lightxdm/* &&
      "$dir" != "${XDG_STATE_HOME%/}"/?* ]]; then
      PERM_ADVICE="point XDG_STATE_HOME at a directory you can write"
      log "Cannot search or write $dir$PERM_OWNER for $1; $PERM_ADVICE, then re-run."
    else
      log "Cannot search or write $dir$PERM_OWNER for $1; fix permissions on $dir${PERM_FIX:+ ($PERM_FIX)} and re-run."
    fi
    return 1
  fi
}

# Back up a pre-existing dotfile once, or save post-install user edits before overwriting
preserve_dotfile() {
  local target="$1"
  shift
  if ! home_target_parent_is_safe "$target"; then
    log "Refusing unsafe parent directory for $target (lightXDM skips symlinks there)."
    return 1
  fi
  check_dotfile_copyable "$target" || return 1
  local backup="${target}.lightxdm.bak"
  local absent="${target}.lightxdm.absent"
  if [[ ! -e "$target" && ! -L "$target" ]]; then
    if [[ ! -e "$backup" && ! -L "$backup" && ! -e "$absent" && ! -L "$absent" ]]; then
      if [[ "$absent" == */* && ! -d "${absent%/*}" ]]; then
        mkdir -p -- "${absent%/*}" || return 1
      fi
      : > "$absent" || return 1
    fi
    return 0
  fi

  local tmpl target_sum="" recorded_sum=""
  if [[ -f "$target" && ! -L "$target" ]]; then
    target_sum="$(sha256sum < "$target")" || return 1
    for tmpl in "$@"; do
      [[ "$tmpl" -ef "$target" ]] && continue
      if [[ -f "$tmpl" && -r "$tmpl" && "$target_sum" == "$(sha256sum < "$tmpl")" ]]; then
        return 0
      fi
    done
    if [[ -e "$backup" || -L "$backup" || -e "$absent" || -L "$absent" ]]; then
      recorded_sum="$(recorded_dotfile_sum "$target")"
      if [[ -n "$recorded_sum" && "${target_sum%% *}" == "$recorded_sum" ]]; then
        return 0
      fi
    fi
    if is_past_lightxdm_template "$target" "$(_home_relpath "$target")"; then
      return 0
    fi
  fi

  if [[ ! -e "$absent" && ! -L "$absent" ]]; then
    if [[ ! -e "$backup" && ! -L "$backup" ]]; then
      log "Backing up $target to $backup"
      cp -P --preserve=mode,timestamps -- "$target" "$backup" || { rm -f -- "$backup"; return 1; }
      return 0
    fi

    if [[ -L "$target" && -L "$backup" ]]; then
      if [[ "$(readlink "$target")" == "$(readlink "$backup")" ]]; then
        return 0
      fi
    elif [[ -f "$target" && ! -L "$target" && -f "$backup" && ! -L "$backup" && -r "$backup" ]]; then
      if [[ "$target_sum" == "$(sha256sum < "$backup")" ]]; then
        return 0
      fi
    fi
  fi

  local edited="${target}.lightxdm-edited" n=1
  if [[ -e "$edited" || -L "$edited" ]]; then
    while [[ -e "${edited}.${n}" || -L "${edited}.${n}" ]]; do
      n=$((n + 1))
    done
    edited="${edited}.${n}"
  fi
  log "Saving edited $target to $edited"
  cp -P --preserve=mode,timestamps -- "$target" "$edited" || { rm -f -- "$edited"; return 1; }
}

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
  local entry="$1" exec_group="${2:-[Desktop Entry]}" group="" line key value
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
          SESSION_ENTRY_DESKTOP="${value%%;*}"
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
  printf -v SESSION_ENTRY_EXEC_LINE '%q ' "${exec_args[@]}"
  SESSION_ENTRY_EXEC_LINE="exec ${SESSION_ENTRY_EXEC_LINE% }"
}

# True when command $1 (absolute path under SESSION_ROOT or command name on PATH) is executable.
session_command_exists() {
  local cmd="$1" path
  case "$cmd" in
    /*) path="${SESSION_ROOT:-}$cmd" ;;
    '' | */*) return 1 ;;
    *) path="$(PATH="$HOME/.local/bin:$PATH" type -P -- "$cmd")" || return 1 ;;
  esac
  [[ -f "$path" && -x "$path" ]]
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

# Return 0 when $1 is one of lightXDM's built-in desktop ids.
is_builtin_de_id() {
  case "$1" in
    plasma | gnome | budgie | xfce | lxqt | lxde | mate | cinnamon | i3)
      return 0
      ;;
  esac
  return 1
}

# Print a matching built-in id. A Wayland entry named gnome.desktop may launch a custom variant.
builtin_session_entry_id() {
  local LC_ALL=C name="${1##*/}"
  [[ "$name" == *.desktop ]] || return 1
  name="${name%.desktop}"
  name="${name,,}"
  is_builtin_de_id "$name" || return 1
  if [[ "$2:$name" == wayland:gnome ]]; then
    [[ ( "$SESSION_ENTRY_EXEC_LINE" == 'exec gnome-session' || "$SESSION_ENTRY_EXEC_LINE" == 'exec /usr/bin/gnome-session' ) &&
      ( -z "$SESSION_ENTRY_DESKTOP" || "$SESSION_ENTRY_DESKTOP" == GNOME ) ]] || return 1
  fi
  printf '%s\n' "$name"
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
# in the current directory, stay literal paths as before.
resolve_session_name_arg() {
  local arg="$1" option="${2:-session}" prefer_wayland="${3:-0}" stem idx dir candidate first_x11="" first_wayland="" searched=""
  local matches=()
  RESOLVED_SESSION_ENTRY="$arg"
  [[ "$arg" == */* ]] && return 0
  if [[ "$arg" == *.desktop && ( -e "$arg" || -L "$arg" ) ]]; then
    return 0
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
  RESOLVED_SESSION_ENTRY="${first_x11:-$first_wayland}"
}

# Unwrap "uwsm start [opts] [--] <target>" from an Exec command line ($1, without leading "exec ").
# Returns 1 when $1 is not a "uwsm start ..." invocation (or uwsm picks the target: default/select); otherwise returns 0 and populates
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
      case "$tok" in
        -D | --desktop | --desktop-names | -N | --name | -C | --comment | -G | --generic-name)
          if [[ $((idx + 1)) -lt ${#tokens[@]} && "${tokens[$((idx + 1))]}" != "--" ]]; then
            idx=$((idx + 1))
          fi
          ;;
      esac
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
  # "uwsm start default" and "uwsm start select" let uwsm pick the session (uwsm select); only uwsm itself is checked.
  [[ "$target" != default && "$target" != select ]] || return 1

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
  printf -v _UWSM_WRAPPED_EXEC_LINE '%q ' "$target" "${tokens[@]:idx+1}"
  _UWSM_WRAPPED_EXEC_LINE="${_UWSM_WRAPPED_EXEC_LINE% }"
  return 0
}

# Check TryExec and Exec readiness for a parsed SESSION_ENTRY_* entry into _SESSION_MISSING_{CMD,REASON};
# an unsafe $HOME (check_home_dir_safe) also returns 1.
# X11 entries ($1) also need startx. Check the program a new template would launch or, when template $2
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

  local idx session_type scope dir entry label raw_stem suggested_id status_note init_cmd install_session_cmd existing_tmpl other_tmpl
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
          printf -v install_session_cmd '%s --install-session %q%s' "$install_cmd" "$entry" "$wayland_flag"
          if [[ "$tmpl_exists_json" == false ]]; then
            printf -v init_cmd '%s --init-template%s --de %q --from-session %q' \
              "$install_cmd" "$wayland_flag" "$suggested_id" "$entry"
          fi
        fi
        if [[ $json_mode -eq 0 ]]; then
          printf '[%s] %s (%s) — %s\n' "$session_type" "$label" "$entry" "$status_note"
          if [[ "$entry_ready" == true ]]; then
            if [[ -n "$init_cmd" ]]; then
              printf '  init: %s\n' "$init_cmd"
            fi
            if [[ -n "$builtin_id" && "$builtin_id" != "$suggested_id" && -n "$install_session_cmd" ]]; then
              printf '  install: %s --de %s   (or custom: %s --de %s)\n' \
                "$install_cmd" "$builtin_id" "$install_session_cmd" "$suggested_id"
            elif [[ -n "$builtin_id" ]]; then
              printf '  install: %s --de %s\n' "$install_cmd" "$builtin_id"
            elif [[ -n "$install_session_cmd" ]]; then
              printf '  install: %s\n' "$install_session_cmd"
            fi
          elif [[ -n "$builtin_id" && "$missing_cmd" == startx ]]; then
            # The built-in install adds xorg-xinit before it checks startx.
            printf '  install: %s --de %s\n' "$install_cmd" "$builtin_id"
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
          "$(json_str_or_null "$install_session_cmd")"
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

# Succeed when LINK resolves, through symlinks and directories only root can change, to a directory owned
# by uid WANT_UID: the directory above the resolved one, each directory holding a symlink met on the way,
# and each directory a '..' on the way returns to (the name it leaves was looked up there), with every
# directory above them, must be owned by root and not writable by group or others.
# Sets HOME_LINK_REAL to the resolved path and, on a refusal, HOME_LINK_ISSUE to the reason. The test
# seam LIGHTXDM_TRUSTED_ROOT names a directory that stands in for /, and its owner for root.
# uninstall.sh keeps an identical copy.
home_link_is_trusted() {
  local rest="$1" want_uid="$2" top=/ root_uid=0 real="" comp target owner dir hops=0
  local -a dirs=()
  HOME_LINK_REAL="" HOME_LINK_ISSUE=""
  if [[ -n "${LIGHTXDM_TRUSTED_ROOT:-}" ]]; then
    if ! top="$(readlink -f -- "$LIGHTXDM_TRUSTED_ROOT" 2>/dev/null)" || ! root_uid="$(stat -c %u -- "$top" 2>/dev/null)"; then
      HOME_LINK_ISSUE="$LIGHTXDM_TRUSTED_ROOT cannot be read"
      return 1
    fi
  fi
  [[ "$rest" == /* ]] || rest="$PWD/$rest"
  # Resolve one component at a time, as the kernel does, to meet every symlink on the way.
  while [[ -n "$rest" ]]; do
    comp="${rest%%/*}"
    rest="${rest#"$comp"}"
    rest="${rest#/}"
    if [[ -z "$comp" || "$comp" == . ]]; then
      continue
    elif [[ "$comp" == .. ]]; then
      real="${real%/*}"
      dirs+=("${real:-/}")
    elif [[ -L "$real/$comp" ]]; then
      if ((++hops > 40)) || ! target="$(readlink -- "$real/$comp" 2>/dev/null)"; then
        HOME_LINK_ISSUE="it does not resolve to a directory"
        return 1
      fi
      dirs+=("${real:-/}")
      [[ "$target" != /* ]] || real=""
      rest="$target/$rest"
    elif [[ -d "$real/$comp" || -z "$rest" ]]; then
      real+="/$comp"
    else
      HOME_LINK_ISSUE="it does not resolve to a directory"
      return 1
    fi
  done
  HOME_LINK_REAL="${real:-/}"
  if [[ ! -d "$HOME_LINK_REAL" ]]; then
    HOME_LINK_ISSUE="it does not resolve to a directory"
    return 1
  fi
  dir="${HOME_LINK_REAL%/*}"
  for dir in "${dir:-/}" "${dirs[@]}"; do
    # Up to / (or the seam), checking / once and nothing above the seam.
    until [[ "$dir" != "$top" && "$top" == "${dir%/}/"* ]]; do
      if ! owner="$(stat -c '%u %a' -- "$dir" 2>/dev/null)"; then
        HOME_LINK_ISSUE="$dir cannot be read"
      elif [[ "${owner% *}" != "$root_uid" ]]; then
        HOME_LINK_ISSUE="$dir is owned by uid ${owner% *}, not by root"
      elif ((8#${owner#* } & 8#022)); then
        HOME_LINK_ISSUE="$dir is writable by group or others"
      fi
      [[ -z "$HOME_LINK_ISSUE" ]] || return 1
      if [[ "$dir" == / ]]; then dir=""; else dir="${dir%/*}"; dir="${dir:-/}"; fi
    done
  done
  if ! owner="$(stat -c %u -- "$HOME_LINK_REAL" 2>/dev/null)"; then
    HOME_LINK_ISSUE="$HOME_LINK_REAL cannot be read"
    return 1
  elif [[ "$owner" != "$want_uid" ]]; then
    HOME_LINK_ISSUE="$HOME_LINK_REAL is owned by uid $owner, not uid $want_uid"
    return 1
  fi
}

# Follow a symlinked $HOME that root alone controls (home_link_is_trusted): HOME, and the ZDOTDIR,
# XDG_CONFIG_HOME, XDG_STATE_HOME, XDG_DATA_HOME and GNUPGHOME values that name the link or lie under
# it, move to the real directory, so every path lightXDM uses, prints or records is the real one, as in
# uninstall.sh. Returns 0 when HOME is no symlink, and 1, changing nothing, when the link is not trusted.
follow_home_link() {
  local home="${HOME:-}" name value
  while [[ "$home" == */ ]]; do
    home="${home%/}"
  done
  [[ -n "$home" && -L "$home" ]] || return 0
  home_link_is_trusted "$home" "$EUID" || return 1
  HOME_LINK_SESSION_HOME="$HOME" HOME_LINK_SESSION_GNUPGHOME="${GNUPGHOME-}"
  for name in ZDOTDIR XDG_CONFIG_HOME XDG_STATE_HOME XDG_DATA_HOME GNUPGHOME; do
    value="${!name-}"
    if [[ "$value" == "$home" || "$value" == "$home/"* ]]; then
      printf -v "$name" '%s' "$HOME_LINK_REAL${value#"$home"}"
    fi
  done
  HOME="$HOME_LINK_REAL"
}

# Say why follow_home_link refused $HOME. Check the destination on its own before recommending it.
home_link_refusal() {
  local user
  if [[ ! -d "$HOME_LINK_REAL" ]]; then
    printf '%s\n' "$HOME"
    return 0
  fi
  printf '%s is a symlink to %s, and %s; lightXDM follows a home symlink only when root alone controls it. ' \
    "$HOME" "$HOME_LINK_REAL" "$HOME_LINK_ISSUE"
  if [[ $EUID -ne 0 ]] && (home_link_is_trusted "$HOME_LINK_REAL" "$EUID") && user="$(desktop_user)"; then
    printf 'Fix that, or point HOME at the real directory: with %s logged out, run as root: usermod -d %q %q\n' "$user" "$HOME_LINK_REAL" "$user"
  else
    printf '%s\n' "Correct the account's home directory to one owned by that user with parent directories controlled by root."
  fi
}

# Refuse an unset or non-directory $HOME, and a symlinked one that root alone does not control, before
# lightXDM writes anything under it; a trusted home symlink is followed (follow_home_link), so lightXDM
# writes through no link that a non-root user could move, and uninstall.sh finds what it wrote.
check_home_dir_safe() {
  local home
  follow_home_link || {
    log "Refusing unsafe home directory: $(home_link_refusal)"
    return 1
  }
  home="${HOME:-}"
  while [[ "$home" == */ ]]; do
    home="${home%/}"
  done
  [[ -n "$home" ]] || home="/"
  if [[ -z "${HOME:-}" || -L "$home" || ! -d "$home" ]]; then
    log "Refusing unsafe home directory: ${HOME:-<unset>}"
    return 1
  fi
}

# Refuse an unsafe $HOME (check_home_dir_safe) and a symlinked or non-directory ~/.config or
# ~/.config/lightxdm, so a user session template is never written outside $HOME.
check_user_template_dirs() {
  local home="${HOME%/}"
  [[ -n "$home" ]] || home="/"
  check_home_dir_safe || return 1
  if [[ -L "$home/.config" ]] || [[ -e "$home/.config" && ! -d "$home/.config" ]]; then
    log "Refusing unsafe directory path: $home/.config"
    return 1
  fi
  if [[ -L "$home/.config/lightxdm" ]] || [[ -e "$home/.config/lightxdm" && ! -d "$home/.config/lightxdm" ]]; then
    log "Refusing unsafe directory path: $home/.config/lightxdm"
    return 1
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

# Create ~/.config/lightxdm/.xinitrc-<id> (or .wayland-session-<id>) to edit: a copy of the
# built-in template, or a custom X11 (from i3) or minimal Wayland template.
init_xinitrc_template() {
  local id="$1" wayland="${2:-0}" dest
  local from_session="${3:-}" dest_override="${4:-}" quiet="${5:-0}" uwsm="${6:-0}"
  local SESSION_ENTRY_NAME="" SESSION_ENTRY_EXEC_LINE="" SESSION_ENTRY_EXEC_CMD=""
  local SESSION_ENTRY_DESKTOP="" SESSION_ENTRY_TRY_EXEC=""
  local SESSION_ENTRY_HIDDEN=0 SESSION_ENTRY_NO_DISPLAY=0 SESSION_ENTRY_ERROR=""
  if [[ -n "$from_session" ]]; then
    case "$id" in
      plasma | gnome | budgie | xfce | lxqt | lxde | mate | cinnamon | i3)
        log "--from-session is only for custom ids; $id has a built-in template."
        return 1
        ;;
    esac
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
  # Explicit character list: [a-z] ranges miss "i" under some locales (for example tr_TR).
  if [[ -z "$id" || "$id" == *[!abcdefghijklmnopqrstuvwxyz0123456789_-]* ]]; then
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
    case "$id" in
      plasma | gnome | budgie | xfce | lxqt | lxde | mate | cinnamon | i3) ;;
      *)
        # install.sh refuses a custom id with both templates, so never create the second one.
        local sibling="$HOME/.config/lightxdm/.wayland-session-$id"
        [[ $wayland -eq 1 ]] && sibling="$HOME/.config/lightxdm/.xinitrc-$id"
        if [[ -e "$sibling" || -L "$sibling" ]]; then
          log "$sibling already exists for $id; a custom id uses one session template: edit it, or remove it to switch."
          return 1
        fi
        ;;
    esac
  fi
  if [[ $uwsm -eq 1 && ( "$SESSION_ENTRY_EXEC_CMD" == "uwsm" || "$SESSION_ENTRY_EXEC_CMD" == */uwsm ) ]]; then
    log "Session entry already starts uwsm: $from_session (rerun with --wayland instead of --uwsm)."
    return 1
  fi
  if [[ -n "$dest_override" ]]; then
    mkdir -p -- "${dest%/*}" || return 1
  else
    mkdir -p -- "$HOME/.config/lightxdm" || return 1
  fi
  case "$id" in
    plasma | gnome | budgie)
      cp -- "$SCRIPT_DIR/dotfiles/.wayland-session-$id" "$dest" || { rm -f -- "$dest"; return 1; }
      chmod 755 "$dest" || { rm -f -- "$dest"; return 1; }
      [[ $quiet -eq 1 ]] || log "Created $dest from the built-in $id template. Edit it, then run: $(script_cmd install.sh) --de $id"
      ;;
    xfce | lxqt | lxde | mate | cinnamon | i3)
      cp -- "$SCRIPT_DIR/dotfiles/.xinitrc-$id" "$dest" || { rm -f -- "$dest"; return 1; }
      chmod 755 "$dest" || { rm -f -- "$dest"; return 1; }
      [[ $quiet -eq 1 ]] || log "Created $dest from the built-in $id template. Edit it, then run: $(script_cmd install.sh) --de $id"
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
          cat >"$dest" <<EOF || { rm -f -- "$dest"; return 1; }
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
          cat >"$dest" <<EOF || { rm -f -- "$dest"; return 1; }
#!/bin/bash
${source_comment}# Wayland session for lightXDM: start $id

# Session variables from ~/.config/environment.d, like a display manager session; lightXDM's own
# exports below win.
lightxdm_envgen=/usr/lib/systemd/user-environment-generators/30-systemd-environment-d-generator
if [ -x "\$lightxdm_envgen" ]; then
  set -a
  eval "\$("\$lightxdm_envgen")"
  set +a
fi

export DESKTOP_SESSION=$id
export XDG_CURRENT_DESKTOP=$quoted_desktop
export XDG_SESSION_TYPE=wayland

if [[ -f ~/.gpg-agent-gnome ]]; then
  source ~/.gpg-agent-gnome
fi

$exec_line
EOF
        fi
      else
        local template_line
        while IFS= read -r template_line || [[ -n "$template_line" ]]; do
          case "$template_line" in
            '# .xinitrc for lightXDM: start i3 '*)
              printf '%s# .xinitrc for lightXDM: start %s%s\n' "$source_comment" "$id" "${template_line#'# .xinitrc for lightXDM: start i3'}" ;;
            'export XDG_CURRENT_DESKTOP=i3') printf 'export XDG_CURRENT_DESKTOP=%q\n' "$current_desktop" ;;
            # Like the earlier sed rule: every other `export NAME=i3` names the session after the id.
            'export '*'=i3') printf '%s=%s\n' "${template_line%=i3}" "$id" ;;
            '# i3 does not update the activation environment itself, unlike full desktops.')
              printf '%s\n' '# Window managers often do not update the activation environment themselves.' ;;
            'exec i3') printf '%s\n' "$exec_line" ;;
            *) printf '%s\n' "$template_line" ;;
          esac
        done <"$SCRIPT_DIR/dotfiles/.xinitrc-i3" >"$dest" || { rm -f -- "$dest"; return 1; }
      fi
      chmod 755 "$dest" || { rm -f -- "$dest"; return 1; }
      [[ $quiet -eq 1 ]] || log "Created $dest for $id. Check its exec line, then run: $(script_cmd install.sh) --no-packages --de $id"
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
    if [[ -z "$target_de" || "$target_de" == *[!abcdefghijklmnopqrstuvwxyz0123456789_-]* ]]; then
      log "Invalid desktop id: $target_de (use lowercase letters, digits, _ and -)"
      return 1
    fi
    case "$target_de" in
      plasma | gnome | budgie | xfce | lxqt | lxde | mate | cinnamon | i3)
        log "--install-session is only for custom ids; $target_de has a built-in template."
        return 1
        ;;
    esac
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
      if [[ "$SESSION_ENTRY_DESKTOP" == GNOME || "$SESSION_ENTRY_DESKTOP" == GNOME-Classic ]] || starts_gnome_session "$exec_line"; then
        INSTALL_SESSION_GNOME_TEMPLATE="$dest"
      fi
      # The install refuses a template whose uwsm is missing, so refuse before writing anything.
      if [[ $uwsm -eq 1 ]] && ! session_command_exists uwsm; then
        log "Missing command: uwsm. Install uwsm and re-run, or rerun with --wayland instead of --uwsm."
        return 1
      fi
    elif ! session_command_exists startx; then
      log "Missing command: startx (normally provided by xorg-xinit). Install xorg-xinit and re-run."
      return 1
    fi
  fi

  INSTALL_SESSION_DE="$target_de"
  INSTALL_SESSION_WAYLAND="$is_wl"
  INSTALL_SESSION_DEST="$dest"
  INSTALL_SESSION_TEMPLATE_EXISTS="$resolved_entry_check"
  return 0
}

# Parse Bash templates without executing them, before installing packages or previewing changes.
check_template_syntax() {
  local template="$1"
  # Leave unreadable templates to check_session_commands and the preview's existing reporting.
  [[ -r "$template" ]] || return 0
  local first_line="" parse_error
  IFS= read -r first_line < "$template" || true
  if [[ "$first_line" =~ ^('#!/bin/bash'|'#!/usr/bin/bash'|'#!/usr/bin/env bash')[[:blank:]]*$ ]]; then
    # Templates may enable extglob before using it; -n never runs that shopt, so enable it here.
    if ! parse_error="$(bash -O extglob -n -- "$template" 2>&1)"; then
      log "Invalid Bash syntax in $template: ${parse_error//$'\n'/ }"
      return 1
    fi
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

# Print the last literal exec line's command and arguments without running the template.
template_session_exec() {
  local line session_line=""
  while IFS= read -r line || [[ -n "$line" ]]; do
    [[ "$line" != "exec "* ]] || session_line="${line#exec }"
  done < "$1" || return 1
  printf '%s\n' "$session_line"
}

# Check startup commands before changing the user's session configuration
check_session_commands() {
  local template="$1" base="${1##*/}" session_line session_command package="" install_package=""
  if [[ ! -r "$template" ]]; then
    log "Cannot read $template; fix its permissions and re-run."
    return 1
  fi
  if [[ "$base" != .wayland-session && "$base" != .wayland-session-* ]] && ! session_command_exists startx; then
    log "Missing command: startx (normally provided by xorg-xinit). Install xorg-xinit and re-run."
    return 1
  fi

  session_line="$(template_session_exec "$template")" || return 1
  local _UWSM_WRAPPED_ENTRY="" _UWSM_WRAPPED_TRY_EXEC="" _UWSM_WRAPPED_CMD=""
  local _UWSM_WRAPPED_EXEC_LINE="" _UWSM_WRAPPED_MISSING_CMD="" _UWSM_WRAPPED_MISSING_REASON=""
  local uwsm_cmd uwsm_args
  if read_session_program "$session_line" uwsm_cmd uwsm_args && [[ "${uwsm_cmd##*/}" == uwsm ]] &&
    unwrap_uwsm_start_exec "uwsm $uwsm_args"; then
    if ! session_command_exists "$uwsm_cmd"; then
      log "Missing command: $uwsm_cmd. Install uwsm (or remove the uwsm start wrapper from $template), then re-run."
      return 1
    fi
    if [[ -n "$_UWSM_WRAPPED_MISSING_REASON" ]]; then
      log "uwsm start target unavailable in $template ($_UWSM_WRAPPED_MISSING_REASON). Install your session or fix $template, then re-run."
      return 1
    fi
    if [[ -n "$_UWSM_WRAPPED_TRY_EXEC" ]] && ! session_command_exists "$_UWSM_WRAPPED_TRY_EXEC"; then
      log "Missing command: $_UWSM_WRAPPED_TRY_EXEC (missing TryExec: $_UWSM_WRAPPED_TRY_EXEC in $_UWSM_WRAPPED_ENTRY). Install your session and ensure $_UWSM_WRAPPED_TRY_EXEC is available, then re-run."
      return 1
    fi
    session_line="$_UWSM_WRAPPED_EXEC_LINE"
  fi
  session_command="$(missing_session_program "$session_line")" || return 0
  case "$base:$session_command" in
    .wayland-session-plasma:/*) package="plasma-workspace"; install_package="plasma-desktop" ;;
    .wayland-session-gnome:/*) package="gnome-session" ;;
    .wayland-session-budgie:/*) package="budgie-desktop" ;;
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
  return 1
}

# Keep state independent of the working directory. The standalone login guard uses the same rule.
user_state_file() {
  local root="${XDG_STATE_HOME:-}"
  if [[ "$root" != /* || "$root" == *$'\n'* || "$root/" == */../* ]]; then
    root="${HOME%/}/.local/state"
  fi
  printf '%s/lightxdm/%s\n' "$root" "$1"
}

# sudo can clear XDG_STATE_HOME. Keep the location with the target user, independently of the
# machine owner and of whether the default state directory is writable.
remember_state_home() {
  local root="${1%/lightxdm}" record="${HOME%/}/.lightxdm-state-home" tmp="" saved_root=()
  if [[ "$root" == "${HOME%/}/.local/state" ]]; then
    [[ ! -f "$record" || -L "$record" ]] || rm -f -- "$record"
  elif [[ ! -L "$record" && -f "$record" && -r "$record" ]] && mapfile -t -n 2 saved_root <"$record" &&
    [[ ${#saved_root[@]} -eq 1 && "${saved_root[0]}" == "$root" ]]; then
    return 0
  elif ! { tmp="$(mktemp -- "$record.XXXXXX")" &&
    printf '%s\n' "$root" >"$tmp" && mv -Tf -- "$tmp" "$record"; }; then
    [[ -z "$tmp" ]] || rm -f -- "$tmp"
    log "WARNING: Could not save the state location in $record. Supply XDG_STATE_HOME when uninstalling."
  fi
}

# Where lightXDM keeps the hash of what it last wrote into each home dotfile, so --update can tell
# its own unchanged copy from the user's edit.
dotfile_record_file() {
  user_state_file installed-dotfiles
}

# Print the recorded hash of what lightXDM last wrote into home dotfile $1, if there is one.
recorded_dotfile_sum() {
  local rel file line sum="" LC_ALL=C
  rel="$(_home_relpath "$1")"
  file="$(dotfile_record_file)"
  state_path_is_safe "$file" && [[ -f "$file" && ! -L "$file" && -r "$file" ]] || return 0
  while IFS= read -r line || [[ -n "$line" ]]; do
    if [[ "${line:66}" == "$rel" && "${line:64:2}" == "  " && "${line:0:64}" =~ ^[0-9a-f]{64}$ ]]; then
      sum="${line:0:64}"
    fi
  done <"$file"
  [[ -z "$sum" ]] || printf '%s\n' "$sum"
}

# Load a regular record into the caller's empty array $2. Check cat's status because mapfile treats read errors as EOF.
read_record_lines() {
  [[ ! -L "$1" && -f "$1" ]] || return 0
  mapfile -t "$2" < <(cat -- "$1" 2>/dev/null) || return 1
  wait "$!"
}

# Record "<sha256>  <path>" per line. Paths under HOME stay relative, including the legacy
# .config/autostart entry. An XDG autostart entry outside HOME keeps its absolute path.
record_dotfile() {
  local target="$1" file dir rel sum line lines=() kept=() tmp="" LC_ALL=C
  file="$(dotfile_record_file)"
  dir="${file%/*}"
  state_path_is_safe "$file" || return 1
  rel="$(_home_relpath "$target")"
  sum="$(sha256sum <"$target")" || return 1
  read_record_lines "$file" lines || return 1
  for line in "${lines[@]}"; do
    [[ "${line:66}" == "$rel" ]] || kept+=("$line")
  done
  mkdir -p -- "$dir" || return 1
  state_path_is_safe "$file" || return 1
  if ! { tmp="$(mktemp "$dir/.installed-dotfiles.XXXXXX")" &&
    printf '%s\n' "${kept[@]}" "${sum%% *}  $rel" >"$tmp" &&
    chmod 644 -- "$tmp" &&
    mv -Tf -- "$tmp" "$file"; }; then
    [[ -z "$tmp" ]] || rm -f -- "$tmp" 2>/dev/null || true
    return 1
  fi
  remember_state_home "$dir"
}

# True when lightXDM put home dotfile $1 there before: it recorded what it wrote, or it backed up the
# user's original or noted there was none (installs from before the record).
dotfile_installed_before() {
  local target="$1"
  home_target_parent_is_safe "$target" || return 1
  [[ -n "$(recorded_dotfile_sum "$target")" || -e "${target}.lightxdm.bak" || -L "${target}.lightxdm.bak" ||
    -e "${target}.lightxdm.absent" || -L "${target}.lightxdm.absent" ]]
}

# Print the match for a readable regular home dotfile, or fail if the user changed it.
dotfile_match_state() {
  local target="$1" source="$2" rel sum recorded_sum
  rel="$(_home_relpath "$target")"
  # TTY1 tests -x, and lightXDM installs this launcher executable even from a non-executable template.
  [[ "$rel" != .wayland-session || -x "$target" ]] || return 1
  sum="$(sha256sum <"$target")" || return 1
  if [[ -f "$source" && -r "$source" && "$sum" == "$(sha256sum <"$source")" ]]; then
    echo "up-to-date"
    return 0
  fi
  # A per-path record wins over the historical templates: a restored older copy is the user's choice.
  recorded_sum="$(recorded_dotfile_sum "$target")"
  if [[ -n "$recorded_sum" ]]; then
    [[ "${sum%% *}" == "$recorded_sum" ]] || return 1
    echo "matches-recorded"
  elif is_past_lightxdm_template "$target" "$rel"; then
    echo "matches-past-template"
  else
    return 1
  fi
}

# True when home dotfile $1 is an unchanged copy eligible for update from template $2.
dotfile_unchanged() {
  local target="$1" source="$2"
  home_target_parent_is_safe "$target" && [[ -f "$target" && ! -L "$target" && -r "$target" && -f "$source" && -r "$source" ]] || return 1
  dotfile_match_state "$target" "$source" >/dev/null
}

# --update refreshes a dotfile only while it is lightXDM's own unchanged copy. An edited file (or a
# symlink) stays, with the current template beside it as *.lightxdm-new; a path that is not a regular
# file (a FIFO, a directory) stays with none, since accept cannot replace it; a dotfile the user removed
# stays removed; one this lightXDM version adds for the first time is installed.
update_dotfile() {
  local preview="$1" mode="$2" source="$3" target="$4"
  local new="${target}.lightxdm-new"
  if ! home_target_parent_is_safe "$target"; then
    if [[ "$preview" == 1 ]]; then
      printf 'Dotfile: %s (skipped: unsafe parent directory; --update)\n' "$target"
    else
      log "WARNING: Refusing to modify $target inside an unsafe parent directory (lightXDM skips symlinks there)."
    fi
    return 0
  fi
  if [[ ! -e "$target" && ! -L "$target" ]] && dotfile_installed_before "$target"; then
    # A directory lightXDM cannot search hides the file without proving it gone; a read-only one is
    # fine, as nothing is written here.
    check_dotfile_dir_writable "$target" search || return
    if [[ "$preview" == 1 ]]; then
      printf 'Dotfile: %s (stays removed: --update)\n' "$target"
    else
      log "$target is gone, so --update leaves it out; to put it back, run: $(printf 'install -Dm%s %q %q' "$mode" "$source" "$target")"
    fi
    return 0
  fi
  if [[ ! -e "$target" && ! -L "$target" ]] || dotfile_unchanged "$target" "$source"; then
    check_dotfile_copyable "$target" || return
    if [[ "$preview" == 1 ]]; then
      printf 'Dotfile: %s\n' "$target"
      return 0
    fi
    if [[ ! -e "$target" ]]; then
      preserve_dotfile "$target" "$source" || return
    fi
    install -TDm"$mode" "$source" "$target" || return
    record_dotfile "$target" || log "WARNING: Could not record $target in $(dotfile_record_file)."
    rm -f -- "$new"
    return 0
  fi
  # Not the user's edits: a diff of it would block on a FIFO, and accept refuses to replace it.
  if [[ -e "$target" && ! -L "$target" && ! -f "$target" ]]; then
    if [[ "$preview" == 1 ]]; then
      printf 'Dotfile: %s (stays: not a regular file; --update)\n' "$target"
    else
      log "$target is not a regular file, so --update leaves it alone; move it aside, then run: $(script_cmd install.sh) --recover"
    fi
    return 0
  fi
  # An unreadable file counts as edited and stays, so only its directory must take the new copy.
  check_dotfile_dir_writable "$target" || return
  if [[ "$preview" == 1 ]]; then
    printf 'Dotfile: %s (stays: your own edits; current template to %s)\n' "$target" "$new"
    return 0
  fi
  install -TDm"$mode" "$source" "$new" || return
  log "$target has your own edits, so --update leaves it alone; the current template is in $new (compare: $(printf 'diff -u %q %q' "$target" "$new"))."
}

# Preview or preserve and install a dotfile, using the same destination and templates.
copy_dotfile() {
  local preview="$1" mode="$2" source="$3" target="$4"
  shift 4
  if [[ "${UPDATE_RUN:-0}" == 1 ]]; then
    update_dotfile "$preview" "$mode" "$source" "$target"
    return
  fi
  if ! home_target_parent_is_safe "$target"; then
    if [[ "$preview" == 1 ]]; then
      printf 'Dotfile: %s (skipped: unsafe parent directory)\n' "$target"
    else
      log "WARNING: Refusing to modify $target inside an unsafe parent directory (lightXDM skips symlinks there)."
    fi
    return 0
  fi
  if [[ "$preview" == 1 ]]; then
    check_dotfile_copyable "$target" || return
    printf 'Dotfile: %s\n' "$target"
    return 0
  fi
  if [[ $# -eq 0 ]]; then
    preserve_dotfile "$target" "$source" || return
  else
    preserve_dotfile "$target" "$@" || return
  fi
  if [[ -L "$target" ]]; then
    rm -f -- "$target" || return
  fi
  install -TDm"$mode" "$source" "$target" || return
  # A pending --update copy of the old template would undo this install if accepted later.
  rm -f -- "${target}.lightxdm-new" || log "WARNING: could not remove ${target}.lightxdm-new; remove it by hand."
  record_dotfile "$target" || log "WARNING: Could not record $target in $(dotfile_record_file); --update will treat it as edited."
}

# XDG ignores relative config roots. An empty argument selects the legacy default explicitly.
# Keep the path lexical so the dotfile guards can see symlinks.
gpg_autostart_file() {
  local dir="${1-${XDG_CONFIG_HOME:-}}"
  [[ "$dir" == /* ]] || dir="${HOME%/}/.config"
  if [[ "$dir" == /* ]] && { [[ "$dir" == *$'\n'* ]] || ! dir="$(_normalize_abs_dir_path "$dir")"; }; then
    log "Cannot resolve the GPG autostart directory: use a configuration path without newlines or '..' components."
    return 1
  fi
  printf '%s/autostart/lightxdm-gpg-agent-tty.desktop\n' "${dir%/}"
}

# A pending update from before XDG_CONFIG_HOME support can still be waiting in ~/.config.
dotfile_update_targets() {
  local -n result="$1"
  local home="$2" entry="$3" legacy
  result=("$home/.bash_profile" "$home/.wayland-session" "$home/.xinitrc" "$home/.gpg-agent-gnome" "$home/.gpg-agent-kwallet")
  [[ -z "$entry" ]] || result+=("$entry")
  if [[ "${XDG_CONFIG_HOME:-}" == /* ]] && legacy="$(gpg_autostart_file '' 2>/dev/null)" &&
    [[ "$entry" != "$legacy" ]] && home_target_parent_is_safe "$legacy" &&
    [[ -e "$legacy.lightxdm-new" || -L "$legacy.lightxdm-new" ]]; then
    result+=("$legacy")
  fi
}

# The launcher sources the helper for its installed desktop. With no saved desktop, status can
# still recognize a Plasma installation by its helper.
gpg_helper_file() {
  if [[ "$1" == plasma ]] || { [[ -z "$1" && ( -e "$HOME/.gpg-agent-kwallet" || -L "$HOME/.gpg-agent-kwallet" ) ]] &&
    [[ ! -e "$HOME/.gpg-agent-gnome" && ! -L "$HOME/.gpg-agent-gnome" ]]; }; then
    printf '%s\n' "$HOME/.gpg-agent-kwallet"
  else
    printf '%s\n' "$HOME/.gpg-agent-gnome"
  fi
}

# Install or preview just the GPG files requested by the caller.
copy_gpg_dotfiles() {
  local preview="$1" target
  shift
  for target do
    case "${target##*/}" in
      lightxdm-gpg-agent-tty.desktop) copy_dotfile "$preview" 644 "$SCRIPT_DIR/dotfiles/lightxdm-gpg-agent-tty.desktop" "$target" || return ;;
      .gpg-agent-*) copy_dotfile "$preview" 744 "$SCRIPT_DIR/dotfiles/.gpg-agent-gnome" "$target" || return ;;
    esac
  done
}

# Copy dotfiles to the user's home directory (or print destinations with preview=1).
copy_dotfiles() {
  local de preview="${2:-0}"
  de=$1
  local user_home gpg_entry
  user_home=$HOME
  gpg_entry="$(gpg_autostart_file)" || return

  if [[ $preview -eq 0 ]]; then
    log "Copying dotfiles to $user_home..."
  fi
  copy_dotfile "$preview" 644 "$SCRIPT_DIR/dotfiles/.bash_profile" "$user_home/.bash_profile" || return

  # The helper runs before a Wayland compositor starts; this re-runs its refresh inside the session.
  copy_gpg_dotfiles "$preview" "$(gpg_helper_file "$de")" "$gpg_entry" || return

  local template base
  template="$(xinitrc_template "$de")" || return
  base="${template##*/}"
  if [[ -f "$template" ]]; then
    if [[ $preview -eq 0 && "$template" == "$user_home/.config/lightxdm/"* ]]; then
      log "Using your session template $template"
    fi
    if [[ "$base" == .wayland-session-* ]]; then
      local wayland_templates=("$SCRIPT_DIR"/dotfiles/.wayland-session-*)
      if [[ -e "$user_home/.wayland-session.lightxdm.bak" || -L "$user_home/.wayland-session.lightxdm.bak" ||
        -e "$user_home/.wayland-session.lightxdm.absent" || -L "$user_home/.wayland-session.lightxdm.absent" ]]; then
        wayland_templates=("$user_home"/.config/lightxdm/.wayland-session-* "${wayland_templates[@]}")
      fi
      copy_dotfile "$preview" 755 "$template" "$user_home/.wayland-session" "${wayland_templates[@]}" || return
    else
      local xinitrc_templates=("$SCRIPT_DIR"/dotfiles/.xinitrc-*)
      if [[ -e "$user_home/.xinitrc.lightxdm.bak" || -L "$user_home/.xinitrc.lightxdm.bak" ||
        -e "$user_home/.xinitrc.lightxdm.absent" || -L "$user_home/.xinitrc.lightxdm.absent" ]]; then
        xinitrc_templates=("$HOME"/.config/lightxdm/.xinitrc-* "${xinitrc_templates[@]}")
      fi
      copy_dotfile "$preview" 755 "$template" "$user_home/.xinitrc" "${xinitrc_templates[@]}" || return

      local wl_session="$user_home/.wayland-session"
      # An executable ~/.wayland-session would start instead of startx, so move it aside like
      # ~/.xinitrc; skip absent files so X11-only homes get no .lightxdm.absent marker.
      if [[ -e "$wl_session" || -L "$wl_session" ]]; then
        local wl_templates=("$SCRIPT_DIR"/dotfiles/.wayland-session-*)
        if [[ -e "${wl_session}.lightxdm.bak" || -L "${wl_session}.lightxdm.bak" ||
          -e "${wl_session}.lightxdm.absent" || -L "${wl_session}.lightxdm.absent" ]]; then
          wl_templates=("$user_home"/.config/lightxdm/.wayland-session-* "${wl_templates[@]}")
        fi
        if [[ "${UPDATE_RUN:-0}" == 1 ]]; then
          # Only an explicit install moves the user's file away; --update says what it changes.
          if [[ -f "$wl_session" && -x "$wl_session" && $preview -eq 1 ]]; then
            printf 'Dotfile: %s (stays: it starts instead of startx; --update)\n' "$wl_session"
          elif [[ -f "$wl_session" && -x "$wl_session" ]]; then
            log "$wl_session is executable, so TTY1 starts it instead of startx; --update leaves it alone. Remove it, or make it non-executable, to start $de on TTY1."
          fi
        elif [[ $preview -eq 1 ]]; then
          check_dotfile_copyable "$wl_session" || return
          printf 'Remove dotfile (preserving existing content): %s\n' "$wl_session"
        else
          preserve_dotfile "$wl_session" "${wl_templates[@]}" || return
          rm -f -- "$wl_session" || return 1
          log "Removed $wl_session so $de can start on TTY1 (originals: ${wl_session}.lightxdm.bak; saved edits: ${wl_session}.lightxdm-edited*)."
        fi
      fi
      # An explicit install drops the launcher's pending update even when ~/.wayland-session is gone:
      # accepting it later would install an executable ~/.wayland-session that starts instead of startx.
      if [[ "${UPDATE_RUN:-0}" != 1 && $preview -eq 0 ]]; then
        rm -f -- "${wl_session}.lightxdm-new" || log "WARNING: could not remove ${wl_session}.lightxdm-new; remove it by hand."
      fi
    fi
  else
    if [[ "$base" == .wayland-session-* ]]; then
      log "No Wayland session template for $de. Please create $template for proper session startup."
    else
      log "No .xinitrc template for $de. Please create $template for proper session startup."
    fi
    return 1
  fi
}

# Resolve $1 through symlinks and print the deepest existing (or symlink) component at or above its parent dir.
pam_resolve_probe_dir() {
  local resolved probe
  resolved="$(readlink -m -- "$1" 2>/dev/null || printf '%s\n' "$1")"
  probe="$(dirname -- "$resolved")"
  while [[ "$probe" != "/" && "$probe" != "." && ! -e "$probe" && ! -L "$probe" ]]; do
    probe="$(dirname -- "$probe")"
  done
  printf '%s\n' "$probe"
}

# True when inspecting $1 ($2 == 1 for strict state files, $2 == 2 for PAM backups allowing symlinked parent dirs) cannot be settled without sudo.
pam_path_needs_sudo() {
  local file="$1" no_symlink="${2:-0}" dir probe=""
  dir="$(dirname -- "$file")"
  if [[ ( $no_symlink -eq 1 && ( -L "$dir" || -L "$file" ) ) || ( $no_symlink -eq 2 && -L "$file" ) ]]; then
    return 1
  fi
  if [[ -f "$file" && -r "$file" ]] ||
    [[ ! -e "$dir" && ! -L "$dir" && -x "$(dirname -- "$dir")" ]]; then
    return 1
  fi
  if [[ -d "$dir" && -x "$dir" && ! -e "$file" ]]; then
    if [[ ! -L "$file" ]]; then
      return 1
    fi
    probe="$(pam_resolve_probe_dir "$file")"
    if [[ -d "$probe" && -x "$probe" ]]; then
      return 1
    fi
  elif [[ -L "$dir" && ! -e "$dir" ]]; then
    probe="$(pam_resolve_probe_dir "$file")"
    if [[ -d "$probe" && -x "$probe" ]]; then
      return 1
    fi
  fi
  return 0
}

# Validate $LOGIN_FILE, permitting valid symlinks to regular files and searchable symlinked dirs
# while rejecting broken symlinks or non-regular targets. Sets LOGIN_PATH_STATE (ok|needs-root|missing|invalid)
# and LOGIN_PATH_REASON when invalid. When preview=$1 is 0, probes root-restricted paths with sudo.
inspect_login_pam_path() {
  local preview="${1:-1}" probe login_dir
  LOGIN_PATH_STATE="ok"
  LOGIN_PATH_REASON=""

  if [[ -f "$LOGIN_FILE" ]]; then
    if [[ -r "$LOGIN_FILE" || $preview -eq 0 ]]; then
      return 0
    fi
    LOGIN_PATH_STATE="needs-root"
    return 0
  fi

  if [[ -e "$LOGIN_FILE" ]]; then
    LOGIN_PATH_STATE="invalid"
    LOGIN_PATH_REASON="$LOGIN_FILE is not a regular file"
    return 0
  fi

  probe="$(pam_resolve_probe_dir "$LOGIN_FILE")"
  if [[ -d "$probe" && ! -x "$probe" ]]; then
    if [[ $preview -eq 1 ]]; then
      LOGIN_PATH_STATE="needs-root"
      return 0
    fi
    if sudo test -f "$LOGIN_FILE"; then
      LOGIN_PATH_STATE="ok"
    elif sudo test -e "$LOGIN_FILE"; then
      LOGIN_PATH_STATE="invalid"
      LOGIN_PATH_REASON="$LOGIN_FILE is not a regular file"
    elif sudo test -L "$LOGIN_FILE"; then
      LOGIN_PATH_STATE="invalid"
      LOGIN_PATH_REASON="$LOGIN_FILE is a broken symlink"
    else
      LOGIN_PATH_STATE="missing"
    fi
    return 0
  fi

  login_dir="$(dirname -- "$LOGIN_FILE")"
  if [[ -e "$probe" && ! -d "$probe" ]]; then
    LOGIN_PATH_STATE="invalid"
    LOGIN_PATH_REASON="$login_dir is not a directory"
  elif [[ -L "$LOGIN_FILE" || -L "$probe" ]]; then
    LOGIN_PATH_STATE="invalid"
    LOGIN_PATH_REASON="$LOGIN_FILE is a broken symlink"
  elif [[ -L "$login_dir" ]]; then
    LOGIN_PATH_STATE="invalid"
    LOGIN_PATH_REASON="$login_dir is a broken symlink"
  else
    LOGIN_PATH_STATE="missing"
  fi
}

# Require the existing login stack before a live PAM change, including in a root-only PAM directory.
require_login_pam_file() {
  local LOGIN_PATH_STATE="" LOGIN_PATH_REASON=""
  inspect_login_pam_path 0
  case "$LOGIN_PATH_STATE" in
    ok) return 0 ;;
    invalid) log "ERROR: $LOGIN_PATH_REASON; lightXDM will not create it." ;;
    *)
      log "ERROR: $LOGIN_FILE is missing; lightXDM will not create it."
      if [[ -e "${LOGIN_FILE}.lightxdm.bak" ]] ||
        { pam_path_needs_sudo "${LOGIN_FILE}.lightxdm.bak" 2 && sudo test -e "${LOGIN_FILE}.lightxdm.bak"; }; then
        log "Restore it from the backup first: sudo cp ${LOGIN_FILE}.lightxdm.bak $LOGIN_FILE"
      fi
      ;;
  esac
  return 1
}

# Print PAM file $1; use sudo only during a real run ($2 == 0) when $1 is not user-readable.
read_pam_file() {
  local file="$1" preview="${2:-0}"
  if [[ -f "$file" && -r "$file" ]]; then
    cat -- "$file"
  elif [[ $preview -eq 0 ]] && pam_path_needs_sudo "$file" 0 && sudo test -f "$file"; then
    sudo cat -- "$file"
  else
    return 1
  fi
}

# Check the login file (or its readable copy in $2) for authentication independent of the keyring hooks.
# Return 1 for a missing authentication rule and 2 for a read failure.
check_login_pam_auth() (
  local preview="$1" file="${2:-$LOGIN_FILE}" problem
  set -o pipefail
  if ! problem="$(read_pam_file "$file" "$preview" | pam_rules_awk '
    !found && parse_rule() {
      if (type == "@include" || (type == "auth" && !(control == "optional" && is_keyring(module)))) found = 1
    }
    END { if (!found) print (NR ? "missing an active authentication rule" : "empty") }
  ')"; then
    if [[ $preview -eq 1 ]]; then
      printf '  unknown (needs root)\n'
    else
      log "ERROR: Could not read $LOGIN_FILE."
    fi
    return 2
  fi
  [[ -n "$problem" ]] || return 0
  if [[ $preview -eq 1 ]]; then
    printf '  %s (installation would stop)\n' "$problem"
  else
    log "ERROR: $LOGIN_FILE is $problem; lightXDM will not add lines to it."
    [[ ! -e "${LOGIN_FILE}.lightxdm.bak" ]] || log "Restore it from the backup first: sudo cp ${LOGIN_FILE}.lightxdm.bak $LOGIN_FILE"
  fi
  return 1
)

# Print regular non-symlink PAM backup or state file $1; use sudo only during a real run ($2 == 0).
read_pam_state_file() {
  local file="$1" preview="${2:-0}" dir
  dir="$(dirname -- "$file")"
  if [[ -L "$dir" || -L "$file" ]]; then
    return 1
  fi
  if [[ -f "$file" && -r "$file" ]]; then
    cat -- "$file"
  elif [[ $preview -eq 0 ]] && pam_path_needs_sudo "$file" 1 &&
    ! sudo test -L "$dir" && ! sudo test -L "$file" && sudo test -f "$file"; then
    sudo cat -- "$file"
  else
    return 1
  fi
}

# Print regular non-symlink PAM backup file $1 (permitting symlinked PAM parent dirs); use sudo only when $2 == 0.
read_pam_backup_file() {
  local file="$1" preview="${2:-0}"
  if [[ -L "$file" ]]; then
    return 1
  fi
  if [[ -f "$file" && -r "$file" ]]; then
    cat -- "$file"
  elif [[ $preview -eq 0 ]] && pam_path_needs_sudo "$file" 2 &&
    ! sudo test -L "$file" && sudo test -f "$file"; then
    sudo cat -- "$file"
  else
    return 1
  fi
}

# Back up $LOGIN_FILE to ${LOGIN_FILE}.lightxdm.bak once before editing it, replacing any
# symlink backup (even inside a root-only or symlinked PAM directory) without clobbering a real backup.
# --check verifies the backup the install will reuse without creating, adopting or replacing one.
backup_login_pam_file() (
  local backup="${LOGIN_FILE}.lightxdm.bak" action="${1:-create}" staged
  if [[ "$action" == --check ]]; then
    local legacy
    legacy="$(legacy_pam_backup_candidate 0)" || return 1
    backup="${legacy:-$backup}"
  fi
  if [[ -L "$backup" ]] || { pam_path_needs_sudo "$backup" 2 && sudo test -L "$backup"; }; then
    [[ "$action" != --check ]] || return 0
    sudo rm -f -- "$backup" || return 1
  fi
  if [[ -e "$backup" ]] || { pam_path_needs_sudo "$backup" 2 && sudo test -e "$backup"; }; then
    read_pam_backup_file "$backup" 0 >/dev/null && return 0
    log "ERROR: $backup must be a readable regular file before changing $LOGIN_FILE."
    return 1
  fi
  [[ "$action" != --check ]] || return 0

  log "Backing up $LOGIN_FILE to $backup"
  [[ "$backup" == */* ]] || backup="./$backup"
  staged="$(sudo mktemp -- "${backup%/*}/.lightxdm-login.XXXXXX")" || return 1
  trap 'sudo rm -f -- "$staged"' EXIT
  sudo cp -p -- "$LOGIN_FILE" "$staged" || return 1
  sudo mv -Tn -- "$staged" "$backup" || return 1
  # mv -n can report success when another writer has already claimed the backup name.
  sudo test ! -e "$staged" || { log "ERROR: Could not publish $backup."; return 1; }
  trap - EXIT
)

# Create the state directory when requested ($2 == 1), or make an existing one searchable.
ensure_safe_state_dir() {
  local target="$1" create="${2:-0}" dir parent_dir
  check_state_file_parents "$target" 1 || return 1
  IFS= read -r -d '' dir < <(dirname -z -- "$target") || return 1
  IFS= read -r -d '' parent_dir < <(dirname -z -- "$dir") || return 1
  if [[ -d "$dir" ]] || { [[ ! -x "$parent_dir" ]] && sudo test -d "$dir"; }; then
    if [[ ! -x "$dir" ]] && { [[ -x "$parent_dir" ]] || ! sudo test -x "$dir"; }; then
      sudo chmod 755 -- "$dir" || return 1
    fi
  elif [[ $create -eq 1 ]]; then
    sudo install -d -m755 -- "$dir" || return 1
  fi
}

# Installs before 2026-11-03 backed up to .lightxde.bak.<epoch>; adopt the oldest one as the
# original so a re-install does not back up a login file that already holds old keyring lines.
legacy_pam_backup_candidate() {
  local preview="${1:-0}" backup_file="${LOGIN_FILE}.lightxdm.bak" old_backup epoch oldest_epoch="" login_content login_dir=""
  if [[ -e "$backup_file" || -L "$backup_file" ]] ||
    { [[ $preview -eq 0 ]] && pam_path_needs_sudo "$backup_file" 2 && { sudo test -e "$backup_file" || sudo test -L "$backup_file"; }; }; then
    return 0
  fi
  # Without old keyring lines in the login file, an uninstall already restored the original;
  # a newer leftover backup may hold keyring lines and must not become the original.
  login_content="$(read_pam_file "$LOGIN_FILE" "$preview")" || return 1
  grep -Fxq -f <(printf '%s\n' "${LIGHTXDM_KEYRING_LINES[@]}") <<<"$login_content" || return 0
  login_dir="$(dirname -- "$LOGIN_FILE")"
  local candidates=()
  if [[ -r "$login_dir" && -x "$login_dir" ]]; then
    for old_backup in "${LOGIN_FILE}".lightxde.bak.*; do
      if [[ -f "$old_backup" && ! -L "$old_backup" ]]; then
        candidates+=("$old_backup")
      fi
    done
  elif [[ $preview -eq 0 ]]; then
    # shellcheck disable=SC2016  # expanded by the inner root shell after globbing the restricted dir
    mapfile -t candidates < <(sudo sh -c 'for f in "$1".lightxde.bak.*; do [ -f "$f" ] && [ ! -L "$f" ] && printf "%s\n" "$f"; done' _ "$LOGIN_FILE" 2>/dev/null || true)
  fi
  for old_backup in "${candidates[@]}"; do
    epoch="${old_backup##*.lightxde.bak.}"
    if [[ "$epoch" =~ ^[0-9]+$ ]] && { [[ -z "$oldest_epoch" ]] || ((10#$epoch < 10#$oldest_epoch)); }; then
      oldest_epoch="$epoch"
    fi
  done
  if [[ -n "$oldest_epoch" ]]; then
    printf '%s\n' "${LOGIN_FILE}.lightxde.bak.${oldest_epoch}"
  fi
}

adopt_legacy_pam_backup() {
  local old_backup
  old_backup="$(legacy_pam_backup_candidate 0)" || return 1
  if [[ -n "$old_backup" ]]; then
    log "Using $old_backup as the original $LOGIN_FILE backup."
    sudo mv -- "$old_backup" "${LOGIN_FILE}.lightxdm.bak" || return 1
    if [[ -r "$LOGIN_FILE" && ! -r "${LOGIN_FILE}.lightxdm.bak" ]]; then
      sudo chmod --reference="$LOGIN_FILE" -- "${LOGIN_FILE}.lightxdm.bak" || return 1
    fi
  fi
}

# Print only the keyring rules missing from the current login stack; the lines in $4 (one per line)
# do not count, because configure_pam removes them first.
pam_lines_to_add() {
  local module="$1" auth_line="$2" session_line="$3" removed="${4:-}" preview="${5:-0}" login_content stack
  login_content="$(read_pam_file "$LOGIN_FILE" "$preview")" || return 1
  stack="$(grep -Fvx -f <(grep -v '^$' <<<"$removed") <<<"$login_content" || true)"
  if ! pam_has_keyring_rule "$module" auth <<<"$stack"; then
    printf '%s\n' "$auth_line"
  fi
  if ! pam_has_keyring_rule "$module" session <<<"$stack"; then
    printf '%s\n' "$session_line"
  fi
}

# Print the lightXDM keyring lines to remove: each line lightXDM ever appended that the login file
# has, the original backup lacks, and the chosen backend ($1 auth, $2 session line) no longer uses.
pam_lines_to_remove() {
  local keep_auth="$1" keep_session="$2" preview="${3:-0}" backup_file="${LOGIN_FILE}.lightxdm.bak" line module="" login_content backup_content
  # backup_login_pam_file replaces a symlink before editing, so it supplies no removal history.
  if [[ -L "$backup_file" ]] ||
    { [[ $preview -eq 0 && ! -e "$backup_file" ]] && pam_path_needs_sudo "$backup_file" 2 && sudo test -L "$backup_file"; }; then
    return 0
  fi
  if [[ ! -e "$backup_file" ]] &&
    { [[ $preview -ne 0 ]] || ! pam_path_needs_sudo "$backup_file" 2 || ! sudo test -e "$backup_file"; }; then
    backup_file="$(legacy_pam_backup_candidate "$preview")" || return 1
  fi
  [[ -n "$backup_file" ]] || return 0
  if ! backup_content="$(read_pam_backup_file "$backup_file" "$preview" 2>/dev/null)"; then
    log "ERROR: Could not read $backup_file."
    return 1
  fi
  login_content="$(read_pam_file "$LOGIN_FILE" "$preview")" || return 1
  [[ ! "$keep_auth" =~ (pam_[[:alnum:]_]+\.so) ]] || module="${BASH_REMATCH[1]}"
  for line in "${LIGHTXDM_KEYRING_LINES[@]}"; do
    # --update refreshes only an older form of the backend's own lines: the other backend's lines are
    # the user's, since only an explicit install switches desktops.
    if [[ "${UPDATE_RUN:-0}" == 1 && "$line" != *" $module"* ]]; then
      continue
    fi
    if [[ "$line" != "$keep_auth" && "$line" != "$keep_session" ]] &&
      grep -Fxq -- "$line" <<<"$login_content" && ! grep -Fxq -- "$line" <<<"$backup_content"; then
      printf '%s\n' "$line"
    fi
  done
}

# Print the fixed keyring backend for a built-in desktop id, returning 1 for custom ids.
builtin_de_keyring_backend() {
  case "${1:-}" in
    plasma) printf 'kwallet\n' ;;
    gnome | xfce | lxqt | lxde | mate | cinnamon | budgie | i3) printf 'gnome\n' ;;
    *) return 1 ;;
  esac
}

# Format `--pam-only --de <id> [--keyring <backend>]` for remediation hints, keeping built-ins
# free of --keyring while preserving the backend for custom desktop ids.
pam_restore_hint() {
  local de="${1:-}" backend="${2:-}" target_de="" hint=""
  if [[ -n "$de" ]]; then
    target_de="$de"
  elif [[ "$backend" == kwallet ]]; then
    target_de="plasma"
  elif [[ ( -z "$backend" || "$backend" == gnome ) && -e "$GNOME_SESSION_TYPE_DEST" ]]; then
    # Many desktops use gnome-keyring; only GNOME's session-type conf proves the desktop is GNOME.
    target_de="gnome"
  else
    target_de="<id>"
  fi
  hint="--pam-only --de $target_de"
  if [[ -n "$de" && -n "$backend" ]] && ! builtin_de_keyring_backend "$de" >/dev/null 2>&1; then
    hint+=" --keyring $backend"
  elif [[ ( -n "$de" || "$target_de" == gnome ) && -z "$backend" ]]; then
    hint+=" --no-keyring"
  fi
  printf '%s\n' "$hint"
}

# Keep the desktop id and its keyring policy in GNOME session-type repair hints.
gnome_pam_restore_cmd() {
  local hint="--pam-only --de ${1:-gnome}"
  local SAVED_CHOICES_DE="" SAVED_CHOICES_NO_PACKAGES="" SAVED_CHOICES_PACKAGES="" SAVED_CHOICES_KEYRING="" SAVED_CHOICES_NO_KEYRING=""
  read_install_choices || true
  if [[ "$SAVED_CHOICES_NO_KEYRING" == 1 ]] || keyring_unlock_removed; then
    hint+=" --no-keyring"
  fi
  printf '%s\n' "$hint"
}

pam_write_failed() {
  log "ERROR: could not update $LOGIN_FILE."
}

# Apply the backend switch in one edit, including the separator after an unterminated last line.
write_keyring_pam_lines() (
  local removals="$1" additions="$2" line tmp last
  local pam_sed=(-e '')
  while IFS= read -r line; do
    [[ -z "$line" ]] || pam_sed+=(-e "/^${line//./\\.}\$/d")
  done <<<"$removals"
  tmp="$(mktemp)" || return 1
  trap 'rm -f -- "$tmp"' EXIT
  # shellcheck disable=SC2024  # the temporary output file belongs to the calling user
  sudo sed "${pam_sed[@]}" -- "$LOGIN_FILE" > "$tmp" || return 1
  if [[ -n "$additions" ]]; then
    last="$(tail -c 1 -- "$tmp")" || return 1
    if [[ -n "$last" ]]; then
      printf '\n' >> "$tmp" || return 1
    fi
    printf '%s\n' "$additions" >> "$tmp" || return 1
  fi
  publish_login_pam_file edit "$tmp" sudo
)

# Resolve the keyring rules once for both planning and applying a backend change.
select_keyring_pam_rules() {
  backend="$(builtin_de_keyring_backend "$1")" || backend="${2:-gnome}"
  if [[ "$backend" == kwallet ]]; then
    module="pam_kwallet5.so"
    auth_line="$PAM_KWALLET_AUTH"
    session_line="$PAM_KWALLET_SESSION"
  else
    backend=gnome
    module="pam_gnome_keyring.so"
    auth_line="$PAM_GNOME_KEYRING_AUTH"
    session_line="$PAM_GNOME_KEYRING_SESSION"
  fi
}

plan_keyring_pam_edits() {
  local preview="$1"
  removals="$(pam_lines_to_remove "$auth_line" "$session_line" "$preview")" || return 1
  additions="$(pam_lines_to_add "$module" "$auth_line" "$session_line" "$removals" "$preview")"
}

# Configure PAM for KWallet/GNOME Keyring auto-unlock, or preview the missing lines.
configure_pam() {
  local de preview="${2:-0}" keyring="${3:-gnome}" warn_autologin="${4:-1}"
  de=$1

  if [[ $preview -eq 1 ]]; then
    printf 'PAM keyring: %s\n' "$LOGIN_FILE"
    local LOGIN_PATH_STATE="" LOGIN_PATH_REASON=""
    inspect_login_pam_path 1
    case "$LOGIN_PATH_STATE" in
      ok) ;;
      missing)
        printf '  missing (installation would stop)\n'
        return 0
        ;;
      invalid)
        log "ERROR: $LOGIN_PATH_REASON; lightXDM will not create it."
        return 1
        ;;
      needs-root)
        printf '  unknown (needs root)\n'
        local autologin_note=""
        if [[ $warn_autologin -eq 1 ]] && check_active_autologin_dropin autologin_note; then
          printf '  note: TTY1 autologin is %s\n' "$autologin_note"
        fi
        return 0
        ;;
    esac
  else
    log "Configuring PAM for $de..."
    require_login_pam_file || return 1
  fi
  check_login_pam_auth "$preview" || {
    [[ $? -eq 1 && $preview -eq 1 ]] && return 0
    return 1
  }
  local module auth_line session_line backend
  select_keyring_pam_rules "$de" "$keyring"

  if [[ $preview -eq 1 ]]; then
    local additions="" removals removal preview_backup="${LOGIN_FILE}.lightxdm.bak"
    if [[ ! -e "$preview_backup" && ! -L "$preview_backup" ]]; then
      preview_backup="$(legacy_pam_backup_candidate 1)" || return 1
    fi
    if [[ -n "$preview_backup" && -f "$preview_backup" && ! -L "$preview_backup" && ! -r "$preview_backup" ]]; then
      printf '  removals: unknown (needs root)\n  additions: unknown (needs root)\n'
    else
      plan_keyring_pam_edits 1 || return 1
      while IFS= read -r removal; do
        [[ -n "$removal" ]] && printf '  remove: %s\n' "$removal"
      done <<<"$removals"
      printf '%s\n' "${additions:-  no lines to add (already configured)}"
    fi
    printf '  record: %s (%s)\n' "$PAM_KEYRING_STATE" "$backend"
    if [[ -n "$additions" ]]; then
      prepare_login_base_record 1 || return 1
      if [[ -n "${UPDATE_LOGIN_SUM:-}" ]]; then
        printf '  record: %s (the version the .pacnew merge brought)\n' "$PAM_LOGIN_BASE_STATE"
      fi
    fi
    if [[ "${PREVIEW_INSTALLS_PACKAGES:-0}" != 1 && ! -e "${SESSION_ROOT:-}/usr/lib/security/$module" ]]; then
      local module_package=gnome-keyring
      [[ "$module" == pam_kwallet5.so ]] && module_package=kwallet-pam
      printf '  note: %s is not installed (/usr/lib/security/%s); install %s or the keyring will not unlock at login\n' "$module" "$module" "$module_package"
    fi
    local autologin_note=""
    if [[ $warn_autologin -eq 1 ]] && check_active_autologin_dropin autologin_note; then
      printf '  note: TTY1 autologin is %s\n' "$autologin_note"
    fi
    return 0
  fi
  if [[ "${UPDATE_RUN:-0}" == 1 && "${UPDATE_RESTORE_PAM:-0}" != 1 && ! -r "$LOGIN_FILE" ]]; then
    local deferred_missing deferred_record="" deferred_login
    deferred_record="$(read_pam_state_file "$PAM_KEYRING_STATE" 0 2>/dev/null)" || deferred_record=""
    deferred_missing="$(pam_lines_to_add "$module" "$auth_line" "$session_line" "" 0)" || return 1
    if [[ -n "$deferred_missing" ]]; then
      deferred_login="$(read_pam_file "$LOGIN_FILE" 0)" || return 1
      if [[ "$deferred_record" == gnome || "$deferred_record" == kwallet ]] ||
        pam_has_keyring_rule "$module" <<<"$deferred_login"; then
        local deferred_hint
        deferred_hint="$(pam_restore_hint "$de" "$backend")"
        log "Some or all of lightXDM's $backend keyring lines are not in $LOGIN_FILE (removed or commented out), which has your own edits, so --update leaves it alone. Add them back with $(script_cmd install.sh) $deferred_hint, or turn keyring unlock off with sudo $(script_cmd uninstall.sh) --keyring-only."
      fi
      return 0
    fi
  fi
  ensure_safe_state_dir "$PAM_KEYRING_STATE" || return 1
  if [[ -n "${UPDATE_LOGIN_SUM:-}" ]]; then
    ensure_safe_state_dir "$PAM_LOGIN_BASE_STATE" || return 1
  fi
  local package
  if [[ "$module" == "pam_kwallet5.so" ]]; then
    package="kwallet-pam"
  else
    package="gnome-keyring"
  fi
  if [[ ! -e "${SESSION_ROOT:-}/usr/lib/security/$module" ]]; then
    log "WARNING: $module is not installed (/usr/lib/security/$module); install $package or the keyring will not unlock at login."
  fi

  local removals additions stale_line
  plan_keyring_pam_edits 0 || return 1
  adopt_legacy_pam_backup || return 1
  if [[ -n "$additions" ]]; then
    prepare_login_base_record 0 || return 1
  fi
  if [[ -n "$removals" || -n "$additions" ]]; then
    backup_login_pam_file || return 1
    write_keyring_pam_lines "$removals" "$additions" || { pam_write_failed; return 1; }
    while IFS= read -r stale_line; do
      [[ -z "$stale_line" ]] || log "Removed '$stale_line' from $LOGIN_FILE."
    done <<<"$removals"
  fi
  if [[ -n "$additions" ]]; then
    log "Configured $module in $LOGIN_FILE."
    record_login_base || return 1
  else
    log "PAM configuration for $module already exists. Skipping."
  fi
  # --update reads this record to tell keyring lines a .pacnew merge dropped from lines removed on purpose.
  if [[ ! -f "$PAM_KEYRING_STATE" || -L "$PAM_KEYRING_STATE" || ! -r "$PAM_KEYRING_STATE" ||
    "$(stat -c %a -- "$PAM_KEYRING_STATE" 2>/dev/null)" != 644 ||
    "$(cat -- "$PAM_KEYRING_STATE" 2>/dev/null)" != "$backend" ]]; then
    printf '%s\n' "$backend" | sudo install -TDm644 /dev/stdin "$PAM_KEYRING_STATE" || return 1
  fi

  # Autologin passes no password, so keyring unlock cannot work alongside it.
  [[ $warn_autologin -eq 1 ]] || return 0
  local drop_in
  for drop_in in "$AUTOLOGIN_DROPIN_DIR"/*.conf; do
    if dropin_enables_autologin "$drop_in"; then
      # enable-autologin.sh --disable removes only its own drop-ins; a foreign one is removed by hand.
      local disable_cmd
      disable_cmd="sudo $(script_cmd enable-autologin.sh) --disable"
      case "${drop_in##*/}" in
        lightxdm-autologin.conf) ;;
        override.conf) is_legacy_autologin_override "$drop_in" || disable_cmd="sudo rm $(printf '%q' "$drop_in") && sudo systemctl daemon-reload" ;;
        *) disable_cmd="sudo rm $(printf '%q' "$drop_in") && sudo systemctl daemon-reload" ;;
      esac
      log "WARNING: TTY1 autologin is enabled ($drop_in); it cannot unlock the keyring. Disable it with '$disable_cmd', or keep autologin and remove the keyring lines with 'sudo $(script_cmd uninstall.sh) --keyring-only'."
      break
    fi
  done
}

# True when $1 is the exact three-line override.conf older lightXDM versions wrote (as enable-autologin.sh checks).
is_legacy_autologin_override() {
  local file="$1" lines=() exec_re='^ExecStart=-/usr/bin/agetty --autologin [^-[:space:]:][^[:space:]:]* --noclear %I ([$]TERM|[^-[:space:]$][^[:space:]$]*)?$'
  [[ -f "$file" && ! -L "$file" && -r "$file" ]] || return 1
  mapfile -t lines <"$file"
  [[ ${#lines[@]} -eq 3 && "${lines[0]}" == "[Service]" && "${lines[1]}" == "ExecStart=" && "${lines[2]}" =~ $exec_re ]]
}

# True when systemd drop-in $1 leaves an autologin ExecStart= active at end of file.
dropin_enables_autologin() {
  local file="$1" line enabled=0 LC_ALL=C
  local autologin_re='^[[:space:]]*ExecStart[[:space:]]*=.*([[:space:]]--autologin([[:space:]]+|=)|[[:space:]]-a[[:space:]]+)([^-[:space:]][^[:space:]]*)'
  [[ -f "$file" && -r "$file" ]] || return 1
  while IFS= read -r line || [[ -n "$line" ]]; do
    if [[ "$line" =~ $autologin_re ]]; then
      enabled=1
    elif [[ "$line" =~ ^[[:space:]]*ExecStart[[:space:]]*= ]]; then
      enabled=0
    fi
  done < "$file"
  [[ $enabled -eq 1 ]]
}

# Inspect active TTY1 autologin drop-ins through enable-autologin.sh --status and format a
# remediation note for --preflight and --dry-run keyring previews. Returns 0 when an active
# autologin drop-in is found (writing the note to $1 or stdout), 1 otherwise.
check_active_autologin_dropin() {
  local out_var="${1:-}" autologin_out="" auto_line="" auto_user="" auto_file="" foreign_file=""
  local -a notes=()
  # Run with this bash and no PATH lookup: --preflight may run with a minimal PATH (env -i).
  autologin_out="$(export OVERRIDE_DIR="$AUTOLOGIN_DROPIN_DIR" LOGIN_FILE; "${BASH:-/bin/bash}" "$SCRIPT_DIR/enable-autologin.sh" --status 2>&1 || true)"
  while IFS= read -r auto_line || [[ -n "$auto_line" ]]; do
    [[ -n "$auto_line" ]] || continue
    if [[ "$auto_line" =~ ^enabled\ for\ ([^[:space:]]+)\ \((.*)\)$ ]]; then
      auto_user="${BASH_REMATCH[1]}"
      auto_file="${BASH_REMATCH[2]}"
      notes+=("enabled for $auto_user ($auto_file); autologin logs in without a password and cannot unlock the keyring — disable with: sudo $(script_cmd enable-autologin.sh) --disable")
    elif [[ "$auto_line" =~ ^Warning:\ (.*)\ still\ enables\ autologin\.$ ]]; then
      foreign_file="${BASH_REMATCH[1]}"
      notes+=("enabled by $foreign_file; autologin logs in without a password and cannot unlock the keyring — disable with: sudo rm $(printf '%q' "$foreign_file") && sudo systemctl daemon-reload")
    fi
  done <<<"$autologin_out"
  [[ ${#notes[@]} -gt 0 ]] || return 1

  local joined=""
  printf -v joined '%s; ' "${notes[@]}"
  joined="${joined%; }"
  if [[ -n "$out_var" ]]; then
    printf -v "$out_var" '%s' "$joined"
  else
    printf '%s\n' "$joined"
  fi
  return 0
}

# Print the block shared by the GNOME configuration and its preview.
gnome_session_type_block() {
  printf '%s\n' \
    '# lightXDM: GNOME on TTY1 needs a wayland session type (uninstall.sh removes this)' \
    'session    [success=2 default=ignore] pam_succeed_if.so quiet tty notin tty1:/dev/tty1' \
    "session    [success=1 default=ignore] pam_succeed_if.so quiet user != $1" \
    "session    optional   pam_env.so readenv=0 user_readenv=0 conffile=$GNOME_SESSION_TYPE_DEST"
}

# A fresh install uses its selected launcher. Maintenance uses the saved requirement for that
# custom id, falling back to the launcher for templates imported before the choice was recorded.
needs_gnome_session_type() (
  local LC_ALL=C id="$1" template="${installing_template:-}" session_line
  [[ "$id" != gnome ]] || return 0
  [[ -n "$id" && "$id" != *[!abcdefghijklmnopqrstuvwxyz0123456789_-]* ]] && ! is_builtin_de_id "$id" || return 1
  # The importer's DesktopNames and Exec identify a new GNOME launcher before its first home write.
  if [[ -n "$template" && "$template" == "${INSTALL_SESSION_GNOME_TEMPLATE:-}" && ! -e "$template" ]]; then
    return 0
  fi
  if [[ -z "$template" || "${UPDATE_RUN:-0}" == 1 ]]; then
    if read_install_choices && [[ "$SAVED_CHOICES_DE" == "$id" && "$SAVED_CHOICES_GNOME_SESSION_TYPE" == 1 ]]; then
      return 0
    fi
    template="$(xinitrc_template "$id" 2>/dev/null)" || return 1
  fi
  [[ "${template##*/}" == .wayland-session-* && -f "$template" && -r "$template" ]] || return 1
  # An imported DesktopNames value can identify GNOME even when Exec names a session wrapper.
  if grep -Eq '^export XDG_CURRENT_DESKTOP=(GNOME|GNOME-Classic)$' "$template"; then
    return 0
  fi
  session_line="$(template_session_exec "$template")" || return 1
  local _UWSM_WRAPPED_ENTRY="" _UWSM_WRAPPED_TRY_EXEC="" _UWSM_WRAPPED_CMD=""
  local _UWSM_WRAPPED_EXEC_LINE="" _UWSM_WRAPPED_MISSING_CMD="" _UWSM_WRAPPED_MISSING_REASON=""
  if unwrap_uwsm_start_exec "$session_line"; then
    session_line="$_UWSM_WRAPPED_EXEC_LINE"
  fi
  starts_gnome_session "$session_line"
)

starts_gnome_session() (
  local LC_ALL=C
  local args=()
  # Read the literal words emitted by the importer, including env NAME=value before gnome-session.
  # shellcheck disable=SC2162
  read -a args <<< "$1"
  set -- "${args[@]}"
  case "${1:-}" in
    env | */env)
      shift
      [[ "${1:-}" != -- ]] || shift
      while [[ "${1:-}" =~ ^[a-zA-Z_][a-zA-Z0-9_]*= ]]; do shift; done
      ;;
  esac
  [[ "${1:-}" == gnome-session || "${1:-}" == */gnome-session ]]
)

# Register GNOME's TTY1 login as Wayland before the session stack runs pam_systemd.
# --check uses live read privileges and stops before changing PAM or its supporting files.
configure_gnome_session_type() (
  local LC_ALL=C
  local de="$1" user="$2" preview="${3:-0}" no_keyring="${4:-0}" action="${5:-apply}"
  local needs_gnome=0
  needs_gnome_session_type "$de" && needs_gnome=1
  if [[ -z "$user" || "$user" == -* || "$user" == *[!abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._-]* ]]; then
    log "ERROR: Invalid user name: $user (use letters, digits, ., _ and -; do not start with -)"
    return 1
  fi

  local block=()
  mapfile -t block < <(gnome_session_type_block "$user")
  local marker="${block[0]}"
  local session_rule_re='^[[:space:]]*(-?session|@include)[[:space:]]'
  local user_re='[abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._][abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._-]*'
  # A numeric jump in PAM means "ok" plus a jump, so a failed condition would fail the whole
  # session stack. Each gate therefore jumps when it does NOT match and ignores its own result
  # otherwise; login passes the tty as "tty1" or "/dev/tty1".
  local tty_gate="${block[1]}"
  local user_gate_re="^session    \\[success=1 default=ignore\\] pam_succeed_if\\.so quiet user != ${user_re}$"
  local env_line="${block[3]}"
  local tmp="" login_copy="" login_src="$LOGIN_FILE" login_readable=0 has_block=0
  trap '[[ -z "$tmp$login_copy" ]] || rm -f -- ${tmp:+"$tmp"} ${login_copy:+"$login_copy"}' EXIT
  if [[ -f "$LOGIN_FILE" ]]; then
    if [[ -r "$LOGIN_FILE" ]]; then
      login_readable=1
    elif [[ $preview -eq 0 ]]; then
      login_copy="$(mktemp)" || return 1
      # shellcheck disable=SC2024  # the temporary output file belongs to the calling user
      sudo cat -- "$LOGIN_FILE" > "$login_copy" || return 1
      login_src="$login_copy"
      login_readable=1
    fi
  elif [[ $preview -eq 0 ]] && pam_path_needs_sudo "$LOGIN_FILE" 0 && sudo test -f "$LOGIN_FILE"; then
    login_copy="$(mktemp)" || return 1
    # shellcheck disable=SC2024  # the temporary output file belongs to the calling user
    sudo cat -- "$LOGIN_FILE" > "$login_copy" || return 1
    login_src="$login_copy"
    login_readable=1
  fi
  if [[ $login_readable -eq 1 ]] && grep -Fxq -- "$marker" "$login_src"; then
    has_block=1
  fi
  # An update must not undo a hand edit: it puts a missing block back only into a login file a
  # .pacnew merge replaced (start_update_run decided that before configure_pam ran).
  block_removed_by_user() {
    [[ $login_readable -eq 1 && $needs_gnome -eq 1 && $has_block -eq 0 && "${UPDATE_RUN:-0}" == 1 && "${UPDATE_RESTORE_PAM:-0}" != 1 ]]
  }
  # An update leaves a block the user edited (a line removed or commented out) as it is; an explicit
  # install refuses to touch it (validate_gnome_block).
  block_edited_on_update() {
    [[ "${UPDATE_RUN:-0}" == 1 && $has_block -eq 1 ]] && ! validate_gnome_block >/dev/null 2>&1
  }
  validate_gnome_block() {
    if [[ $has_block -eq 1 ]]; then
      local check_line check_tty check_user check_env
      while IFS= read -r check_line || [[ -n "$check_line" ]]; do
        [[ "$check_line" == "$marker" ]] || continue
        if ! {
          IFS= read -r check_tty && [[ "$check_tty" == "$tty_gate" ]] &&
            IFS= read -r check_user && [[ "$check_user" =~ $user_gate_re ]] &&
            { IFS= read -r check_env || [[ -n "$check_env" ]]; } && [[ "$check_env" == "$env_line" ]]
        }; then
          log "ERROR: Edited lightXDM GNOME block in $LOGIN_FILE; remove lightXDM's GNOME lines by hand or restore ${LOGIN_FILE}.lightxdm.bak."
          return 1
        fi
      done < "$login_src"
    fi
  }
  if [[ $preview -eq 1 ]]; then
    if block_edited_on_update; then
      printf 'GNOME session type: %s\n  left alone: lightXDM'"'"'s block has your own edits (--update)\n' "$LOGIN_FILE"
      return 0
    fi
    validate_gnome_block || return 1
    if [[ $needs_gnome -eq 1 && $no_keyring -eq 1 && $login_readable -eq 1 ]] &&
      ! grep -Eiq "$session_rule_re" "$login_src"; then
      log "ERROR: No session line in $LOGIN_FILE; lightXDM will not change it."
      return 1
    fi
    local preview_login_state="ok"
    if [[ $login_readable -eq 0 ]]; then
      local LOGIN_PATH_STATE="" LOGIN_PATH_REASON=""
      inspect_login_pam_path 1
      preview_login_state="$LOGIN_PATH_STATE"
      if [[ $needs_gnome -eq 1 ]]; then
        case "$preview_login_state" in
          invalid)
            log "ERROR: $LOGIN_PATH_REASON; lightXDM will not create it."
            return 1
            ;;
          missing)
            printf 'GNOME session type: %s\n  missing (installation would stop)\n' "$LOGIN_FILE"
            return 0
            ;;
        esac
      fi
    fi
    printf 'GNOME session type: %s\n' "$LOGIN_FILE"
    if [[ $login_readable -eq 0 && "$preview_login_state" == "needs-root" ]]; then
      printf '  existing block: unknown (needs root)\n'
    elif [[ $login_readable -eq 0 && "$preview_login_state" == "missing" ]]; then
      printf '  existing block: missing (%s)\n' "$LOGIN_FILE"
    elif [[ $login_readable -eq 0 && "$preview_login_state" == "invalid" ]]; then
      printf '  existing block: none (%s)\n' "$LOGIN_PATH_REASON"
    fi
    if block_removed_by_user; then
      printf '  left alone: the block is not in %s, which has your own edits (--update); add only the block back with: %s --pam-only --de %s --no-keyring\n' "$LOGIN_FILE" "$(script_cmd install.sh)" "$de"
    elif [[ $needs_gnome -eq 1 && $login_readable -eq 1 ]]; then
      check_login_pam_auth 1 "$login_src" || return 0
      printf '%s\n' "${block[@]}"
      printf 'Session-type file: %s (from %s)\n' "$GNOME_SESSION_TYPE_DEST" "$SCRIPT_DIR/pam/gnome-session-type.conf"
      if [[ $has_block -eq 0 ]]; then
        prepare_login_base_record 1 || return 1
        if [[ -n "${UPDATE_LOGIN_SUM:-}" ]]; then
          printf '  record: %s (the version the .pacnew merge brought)\n' "$PAM_LOGIN_BASE_STATE"
        fi
      fi
    elif [[ $needs_gnome -eq 0 ]]; then
      if [[ $has_block -eq 1 ]]; then
        printf '  remove the lightXDM GNOME block\n'
      fi
      if [[ -e "$GNOME_SESSION_TYPE_DEST" || -L "$GNOME_SESSION_TYPE_DEST" ]]; then
        printf '  remove %s\n' "$GNOME_SESSION_TYPE_DEST"
      fi
      if [[ $has_block -eq 0 && ( $login_readable -eq 1 || "$preview_login_state" == "missing" || "$preview_login_state" == "invalid" ) && ! -e "$GNOME_SESSION_TYPE_DEST" && ! -L "$GNOME_SESSION_TYPE_DEST" ]]; then
        printf '  no GNOME configuration to remove\n'
      fi
    fi
    return 0
  fi
  if [[ $needs_gnome -eq 1 && $login_readable -eq 0 ]]; then
    require_login_pam_file || return 1
  fi
  if block_edited_on_update; then
    [[ "$action" == --check ]] || log "lightXDM's GNOME session-type block in $LOGIN_FILE has your own edits, so --update leaves it alone."
    return 0
  fi
  validate_gnome_block || return 1
  if block_removed_by_user; then
    [[ "$action" == --check ]] || log "lightXDM's GNOME session-type block is not in $LOGIN_FILE, which has your own edits, so --update leaves it alone; GNOME on TTY1 needs it to start on Wayland. Add only the block back with $(script_cmd install.sh) --pam-only --de $de --no-keyring."
    return 0
  fi
  if [[ $needs_gnome -eq 1 && ( "$action" != --check || $no_keyring -eq 1 ) ]]; then
    check_login_pam_auth 0 "$login_src" || return 1
  fi
  if [[ "$action" == --check ]]; then
    if [[ $needs_gnome -eq 1 || -e "$GNOME_SESSION_TYPE_DEST" || -L "$GNOME_SESSION_TYPE_DEST" ]]; then
      check_install_pam_state_target "$GNOME_SESSION_TYPE_DEST" || return 1
    fi
  fi
  if [[ $needs_gnome -eq 0 && $has_block -eq 0 ]]; then
    [[ "$action" != --check ]] || return 0
    if [[ -e "$GNOME_SESSION_TYPE_DEST" || -L "$GNOME_SESSION_TYPE_DEST" ]]; then
      ensure_safe_state_dir "$GNOME_SESSION_TYPE_DEST" || return 1
      sudo rm -f -- "$GNOME_SESSION_TYPE_DEST" || return 1
    fi
    return 0
  fi

  local line newline inserted=0 block_line=0
  tmp="$(mktemp)" || return 1
  # Preserve each original line, including whether the last line has a newline.
  while :; do
    if IFS= read -r line; then
      newline=$'\n'
    elif [[ -n "$line" ]]; then
      newline=""
    else
      break
    fi
    if [[ $has_block -eq 1 ]]; then
      if [[ "$line" == "$marker" ]]; then
        block_line=1
        continue
      elif [[ $block_line -eq 1 && "$line" == "$tty_gate" ]]; then
        block_line=2
        continue
      elif [[ $block_line -eq 2 && "$line" =~ $user_gate_re ]]; then
        block_line=3
        continue
      elif [[ $block_line -eq 3 && "$line" == "$env_line" ]]; then
        block_line=0
        continue
      fi
      block_line=0
    fi
    if [[ $needs_gnome -eq 1 && $inserted -eq 0 && "${line,,}" =~ $session_rule_re ]]; then
      printf '%s\n' "${block[@]}" || return 1
      inserted=1
    fi
    printf '%s%s' "$line" "$newline" || return 1
  done < "$login_src" > "$tmp" || return 1

  # A keyring install can supply the first session rule before GNOME is configured.
  if [[ $needs_gnome -eq 1 && $inserted -eq 0 && ( "$action" != --check || $no_keyring -eq 1 ) ]]; then
    log "ERROR: No session line in $LOGIN_FILE; lightXDM will not change it."
    return 1
  fi
  local changed=0 original_sum staged_sum
  original_sum="$(sha256sum < "$login_src")" && staged_sum="$(sha256sum < "$tmp")" || return 1
  if [[ "$staged_sum" != "$original_sum" || ( $needs_gnome -eq 1 && $inserted -eq 0 ) ]]; then
    changed=1
  fi
  if [[ "$action" == --check ]]; then
    if [[ $changed -eq 1 ]]; then
      backup_login_pam_file --check && check_login_pam_edit_dirs || return 1
    fi
    return 0
  fi
  adopt_legacy_pam_backup || return 1
  if [[ $needs_gnome -eq 1 || -e "$GNOME_SESSION_TYPE_DEST" || -L "$GNOME_SESSION_TYPE_DEST" ]]; then
    ensure_safe_state_dir "$GNOME_SESSION_TYPE_DEST" || return 1
  fi
  if [[ $needs_gnome -eq 1 && -n "${UPDATE_LOGIN_SUM:-}" ]]; then
    ensure_safe_state_dir "$PAM_LOGIN_BASE_STATE" || return 1
  fi
  if [[ $needs_gnome -eq 1 && $has_block -eq 0 ]]; then
    prepare_login_base_record 0 || return 1
  fi
  if [[ $changed -eq 1 ]]; then
    backup_login_pam_file || return 1
  fi
  if [[ $needs_gnome -eq 1 ]]; then
    local src="$SCRIPT_DIR/pam/gnome-session-type.conf"
    if [[ ! -f "$GNOME_SESSION_TYPE_DEST" || -L "$GNOME_SESSION_TYPE_DEST" || ! -r "$GNOME_SESSION_TYPE_DEST" ]] ||
      [[ "$(sha256sum < "$src")" != "$(sha256sum < "$GNOME_SESSION_TYPE_DEST")" || "$(stat -c %a "$GNOME_SESSION_TYPE_DEST")" != 644 ]]; then
      sudo install -TDm644 "$src" "$GNOME_SESSION_TYPE_DEST" || return 1
    fi
  fi
  if [[ $changed -eq 1 ]]; then
    publish_login_pam_file edit "$tmp" sudo || { pam_write_failed; return 1; }
    log "Configured GNOME session type in $LOGIN_FILE for $de."
    if [[ $needs_gnome -eq 1 ]]; then
      record_login_base || return 1
    fi
  fi
  if [[ $needs_gnome -eq 0 && ( -e "$GNOME_SESSION_TYPE_DEST" || -L "$GNOME_SESSION_TYPE_DEST" ) ]]; then
    sudo rm -f -- "$GNOME_SESSION_TYPE_DEST" || return 1
  fi
)

# Find unit $1's linked unit file: its entry in the first unit directory (/etc/systemd/system), which systemctl disable
# deletes along with the unit's other links, when that is a link whose target, read as systemd reads it (made absolute
# against the link's directory, the directories on its way resolved, its last component kept), lies outside the unit
# path (systemctl link, or systemctl enable /path). A unit whose first file lies further down the unit path (linked
# there by hand) keeps it through the disable, so the uninstall's enable finds it: it has none. Writes the link to $2
# and its target, made absolute, to $3, when given; returns 0 when systemctl link can put it back (the target is named
# after the unit and is not itself a link, as link refuses a linked unit file), 2 when it cannot, and 1 when the unit
# has no linked unit file. A template instance has none of its own: its disable keeps the template's file, which the
# uninstall's enable reuses.
# shortcut: an instance linked by hand with no template file in the unit path counts too; check for that file if such a
# layout turns up.
linked_unit_file() {
  local unit="$1" link_var="${2:-}" target_var="${3:-}" unit_dir unit_dirs=() link target resolved
  [[ "$unit" != *@?*.service ]] || return 1
  IFS=: read -r -a unit_dirs <<<"${SYSTEMD_UNIT_DIRS:-$SYSTEMD_DEFAULT_UNIT_DIRS}"
  link="${unit_dirs[0]}/$unit"
  [[ -L "$link" ]] || return 1
  IFS= read -r -d '' target < <(readlink -z -- "$link") || return 2
  [[ "$target" == /* ]] || target="${link%/*}/$target"
  IFS= read -r -d '' resolved < <(readlink -mz -- "${target%/*}/") || return 2
  resolved="${resolved%/}/${target##*/}"
  for unit_dir in "${unit_dirs[@]}"; do
    [[ "$resolved" != "$unit_dir"/* ]] || return 1
    # systemctl link refuses a path under the unit path, as a relative target joined to the link's directory always is:
    # such a target is given as systemd reads it.
    [[ "$target" != "$unit_dir"/* ]] || target="$resolved"
  done
  [[ -z "$link_var" ]] || printf -v "$link_var" '%s' "$link"
  [[ -z "$target_var" ]] || printf -v "$target_var" '%s' "$target"
  # The rollback record is one line per unit, with a tab before an optional absolute target.
  [[ "$target" == /* && "$target" != *[[:cntrl:]]* && "${target##*/}" == "$unit" &&
    -f "$target" && -s "$target" && ! -L "$target" ]] || return 2
}

# Only service names from the record are passed to systemctl. Keep this check in sync with uninstall.sh.
valid_dm_unit() {
  local LC_ALL=C
  [[ "$1" == ?*.service && "$1" != -* && "$1" != *[!a-zA-Z0-9:_.@\\-]* ]]
}

recorded_dm_units() {
  local record unit
  while IFS= read -r record; do
    unit="${record%%$'\t'*}"
    if valid_dm_unit "$unit"; then
      printf '%s\n' "$unit"
    fi
  done <<<"$1"
}

# What disabling the enabled display managers among $2... deletes for good: each linked unit file that
# systemctl link cannot put back (linked_unit_file), written to $1 as 'disabling <unit> deletes <link> -> <target> for
# good, which systemctl link cannot restore', joined by '; '; empty when there is none.
display_manager_losses() {
  local losses_var="$1" lost_dm lost_link="" lost_target="" lost_rc lost=""
  shift
  for lost_dm in "$@"; do
    lost_rc=0
    linked_unit_file "$lost_dm.service" lost_link lost_target || lost_rc=$?
    if [[ $lost_rc -eq 2 && "$(systemctl is-enabled "$lost_dm.service" 2>/dev/null || true)" == enabled ]]; then
      lost+="${lost:+; }disabling $lost_dm.service deletes $lost_link -> $lost_target for good, which systemctl link cannot restore"
    fi
  done
  printf -v "$losses_var" '%s' "$lost"
}

check_display_manager_losses() {
  local dm_lost=""
  display_manager_losses dm_lost "$@"
  if [[ -n "$dm_lost" ]]; then
    log "Refusing display-manager handover: $dm_lost."
    return 1
  fi
}

# Upgrade a name-only record in place when disabling a linked unit. Publish the complete file
# before the disable so a failed write also preserves any earlier rollback entries.
record_disabled_unit() (
  local unit="$1" target="$2" record="$1" existing="" line found=0 kept=() content dir staged
  ensure_safe_state_dir "$DM_STATE_FILE" 1 || return 1
  [[ -z "$target" ]] || record+=$'\t'"$target"
  if ! sudo test -L "$DM_STATE_FILE" && sudo test -f "$DM_STATE_FILE"; then
    existing="$(sudo cat -- "$DM_STATE_FILE")" || return 1
    while IFS= read -r line; do
      [[ -n "$line" ]] || continue
      if [[ "${line%%$'\t'*}" == "$unit" ]]; then
        found=1
        [[ -z "$target" ]] || line="$record"
      fi
      kept+=("$line")
    done <<<"$existing"
  fi
  [[ $found -eq 1 ]] || kept+=("$record")
  printf -v content '%s\n' "${kept[@]}"
  content="${content%$'\n'}"
  if [[ "$content" == "$existing" && -r "$DM_STATE_FILE" && "$(stat -c %a -- "$DM_STATE_FILE")" == 644 ]]; then
    return 0
  fi
  IFS= read -r -d '' dir < <(dirname -z -- "$DM_STATE_FILE") || return 1
  staged="$(sudo mktemp -- "$dir/.disabled-display-managers.XXXXXX")" || return 1
  trap 'sudo rm -f -- "$staged"' EXIT
  sudo install -Tm644 /dev/stdin "$staged" <<<"$content" || return 1
  sudo mv -Tf -- "$staged" "$DM_STATE_FILE" || return 1
  trap - EXIT
)

# Record a display manager before disabling it
record_and_disable_unit() {
  local unit="$1" unit_link="" unit_linked="" linked_rc=0
  valid_dm_unit "$unit" || { log "ERROR: Invalid display manager unit name: $unit"; return 1; }
  linked_unit_file "$unit" unit_link unit_linked || linked_rc=$?
  if [[ "${UPDATE_RUN:-0}" == 1 ]]; then
    # --update never undoes the user's choice: a display manager enabled again stays enabled.
    if [[ "${2:-0}" == 1 ]]; then
      printf 'Display manager: %s (stays enabled: --update)\n' "$unit"
    else
      # The command that turns the unit off, as the install would: the move of a display-manager.service link this
      # disable would delete for good or that is display-manager.service itself (the install stops on both); else the
      # disable, followed by the link-back of the unit's linked unit file when systemctl link can put it back.
      # Uninstall can re-enable the unit only if the install or --fix recorded it.
      local dm_off="run: sudo systemctl disable $unit" dm_fix="" dm_why=""
      if display_manager_unit_file "" dm_fix dm_why && [[ "$dm_why" == "disabling $unit "* ]]; then
        dm_why="disabling $unit would delete its link for good"
        [[ "$unit" != display-manager.service || $linked_rc -ne 0 ]] ||
          dm_why='graphical.target starts it by that name, so a disable and link-back would start it again'
        dm_off="move display-manager.service aside ($dm_why): ${dm_fix#move it aside with: }"
      elif [[ $linked_rc -eq 0 ]]; then
        printf -v dm_off 'run: sudo systemctl disable %s && sudo systemctl link -- %q' "$unit" "$unit_linked"
      elif [[ $linked_rc -eq 2 ]]; then
        dm_off="first point $unit_link directly at a regular unit file named $unit. systemctl link cannot restore $unit_link -> $unit_linked"
      fi
      log "$unit is enabled, so --update leaves it alone; while it is enabled, its login screen takes the display at boot instead of lightXDM's TTY1 login. To use lightXDM's login again, $dm_off"
    fi
    return 0
  fi
  if [[ $linked_rc -eq 2 ]]; then
    log "Refusing to disable $unit because systemctl link cannot restore $unit_link -> $unit_linked."
    return 1
  fi
  if [[ "${2:-0}" == 1 ]]; then
    if [[ $linked_rc -eq 0 ]]; then
      printf 'Display manager: %s (its linked unit file is linked back after the disable: sudo systemctl link -- %q)\n' "$unit" "$unit_linked"
    else
      printf 'Display manager: %s\n' "$unit"
    fi
    return 0
  fi
  record_disabled_unit "$unit" "$unit_linked" || return 1
  sudo systemctl disable "$unit" || return
  # The disable deleted the unit's link to its linked unit file in /etc/systemd/system too: linked back, uninstall.sh's
  # systemctl enable restores the unit.
  if [[ $linked_rc -eq 0 ]] && ! sudo systemctl link -- "$unit_linked"; then
    log "ERROR: Could not link $unit_linked back for $unit. Run sudo $(script_cmd uninstall.sh) to retry using $DM_STATE_FILE."
    return 1
  fi
  return 0
}

# Disable any installed display managers
enable_autologin() {
  log "Enabling TTY1 autologin for $1..."
  _login_mode_sudo_script "$SCRIPT_DIR/enable-autologin.sh" "$1"
}

# Print a move to a sibling with suffix $2. GNU mv numbers earlier saves and -T treats a directory as the destination itself.
move_aside_cmd() {
  printf 'mv -T --backup=numbered -- %q %q' "$1" "$1$2"
}

# A non-empty regular file at display-manager.service (a copied sddm.service, a hand-written kiosk unit) is a unit
# of its own that graphical.target starts at boot next to TTY1, as uninstall.sh reads it; no display manager can be
# disabled to stop it. An empty one is systemd's mask. A link there counts as well when systemd starts its target and
# that target is not enabled: disable_display_managers disables only an enabled target (whose systemctl disable
# removes every link that resolves to its name), as uninstall.sh's systemctl enable cannot recreate a link that no
# [Install] section names. That enable links back only the unit's own file in the unit path, so an enabled target counts
# as well when the disable would delete a link it could not restore: the link points out of the unit path to a file
# that is not the own file of the unit it resolves to (-ef, as uninstall.sh tests it), where the enable links the unit's
# own file instead, or nothing; or the unit's own file is a linked unit file (systemctl link, or systemctl enable /path)
# that systemctl link cannot put back once the disable deletes it (linked_unit_file). One it can put back is no stop:
# record_and_disable_unit links it back right after the disable, so the enable finds it; but display-manager.service
# itself counts as well, with its own reason: graphical.target wants that name, so linked back it would start again.
# systemd reads the link by its own target, made absolute, with the directories on its way resolved (links followed) and
# its last component kept. Inside the unit path that target is an alias, resolved by its name there: a plain .service
# name (systemd rejects a template or instance as this alias) that is not masked. A runtime mask ('masked-runtime') is
# gone at the next boot: when the unit's file declares Alias=display-manager.service (and is no linked unit file
# systemctl link cannot put back), unmasking it makes the unit enabled, which the install disables and uninstall.sh
# restores, so that is the remedy; every other target is moved aside. Outside the unit path, the link is a linked unit
# file that systemd loads as display-manager.service itself, whatever the target is named and however a unit of that
# name is masked. Writes what is there to $1, the remedy to $2, why disabling display managers does not settle it to $3
# and the unit that remedy unmasks to $4 (left as it is for a move), when given, for the messages.
display_manager_unit_file() {
  local out_var="${1:-}" fix_var="${2:-}" why_var="${3:-}" unmask_var="${4:-}" unit_target unit_final unit_name unit_dir
  local unit_dirs=() unit_file="" unit_state="" unit_linked="" in_path=0 relink=0 handover=0 linked_rc=0
  # Moved aside to a sibling with no unit suffix, which systemd ignores: systemctl disable and mask cannot change a unit
  # file there, and a link moved aside keeps its target on record for moving it back (uninstall.sh names that move).
  # systemd ignores the numbered .lightxdm-moved.~N~ backups too.
  [[ -z "$fix_var" ]] || printf -v "$fix_var" 'move it aside with: sudo %s && sudo systemctl daemon-reload' \
    "$(move_aside_cmd "$DISPLAY_MANAGER_LINK" .lightxdm-moved)"
  [[ -z "$why_var" ]] || printf -v "$why_var" 'disabling display managers cannot stop it'
  if [[ ! -L "$DISPLAY_MANAGER_LINK" ]]; then
    [[ -f "$DISPLAY_MANAGER_LINK" && -s "$DISPLAY_MANAGER_LINK" ]] || return 1
    [[ -z "$out_var" ]] || printf -v "$out_var" '%s is a unit file of its own that graphical.target starts at boot next to TTY1' "$DISPLAY_MANAGER_LINK"
    return 0
  fi
  unit_target="$(readlink -- "$DISPLAY_MANAGER_LINK" 2>/dev/null)" || return 1
  [[ "$unit_target" == /* ]] || unit_target="${DISPLAY_MANAGER_LINK%/*}/$unit_target"
  # A target right under / has an empty parent, which readlink fails on with no output: '/<name>' then.
  unit_target="$(readlink -m -- "${unit_target%/*}")/${unit_target##*/}"
  unit_final="$(readlink -f -- "$DISPLAY_MANAGER_LINK" 2>/dev/null || true)"
  IFS=: read -r -a unit_dirs <<<"${SYSTEMD_UNIT_DIRS:-$SYSTEMD_DEFAULT_UNIT_DIRS}"
  for unit_dir in "${unit_dirs[@]}"; do
    [[ "$unit_target" != "$unit_dir"/* ]] || in_path=1
  done
  # The unit: in the unit path, the alias's, by its target's name; out of it, the one systemctl is-enabled is asked
  # about below and disable_display_managers disables, by the name the link fully resolves to.
  unit_name="${unit_target##*/}"
  [[ $in_path -eq 1 ]] || unit_name="${unit_final##*/}"
  for unit_dir in "${unit_dirs[@]}"; do
    # -f and -s follow a link of that name out of the unit path, as systemd does; the first one is the unit's file.
    [[ -n "$unit_file" || ! -f "$unit_dir/$unit_name" || ! -s "$unit_dir/$unit_name" ]] || unit_file="$unit_dir/$unit_name"
  done
  linked_unit_file "$unit_name" "" unit_linked || linked_rc=$?
  [[ $linked_rc -ne 2 ]] || relink=1
  [[ "$unit_name" != display-manager.service ]] || relink=1
  if [[ $in_path -eq 0 ]]; then
    [[ -f "$DISPLAY_MANAGER_LINK" && -s "$DISPLAY_MANAGER_LINK" ]] || return 1
    [[ "$DISPLAY_MANAGER_LINK" -ef "$unit_file" ]] || relink=1
  else
    [[ -n "$unit_file" && "$unit_name" == *.service && "$unit_name" != *@* ]] || return 1
    unit_state="$(systemctl is-enabled "$unit_name" 2>/dev/null || true)"
    [[ "$unit_state" != masked ]] || return 1
  fi
  # An enabled target is disable_display_managers' to disable, by the name it and detect_enabled_dms test (1), and so is
  # one masked for this boot only once unmasked (2), when uninstall.sh can link it back.
  if [[ "$(systemctl is-enabled "${unit_final##*/}" 2>/dev/null || true)" == enabled ]]; then
    handover=1
  elif [[ "$unit_state" == masked-runtime ]] &&
    grep -Eq -- '^[[:space:]]*Alias[[:space:]]*=(.*[[:space:]])?display-manager\.service([[:space:]]|$)' "$unit_file" 2>/dev/null; then
    handover=2
  fi
  if [[ $handover -ne 0 && $relink -eq 1 ]]; then
    # Worded by what systemd starts: in the unit path, the unit's linked file, which systemctl link cannot put back.
    [[ $in_path -eq 0 ]] || printf -v unit_target '%s, whose unit file %s links to %s' "$unit_name" "$unit_file" "$unit_linked"
    [[ -z "$out_var" ]] || printf -v "$out_var" "%s links to %s, a unit file outside systemd's unit directories that graphical.target starts at boot next to TTY1" \
      "$DISPLAY_MANAGER_LINK" "$unit_target"
    [[ -z "$why_var" ]] || printf -v "$why_var" 'disabling %s would delete that link, and uninstall.sh could not link it back' "$unit_name"
    [[ -z "$why_var" || "$unit_name" != display-manager.service ]] ||
      printf -v "$why_var" 'disabling display-manager.service cannot hand the display over: graphical.target wants that name, so linked back it would start again'
    return 0
  fi
  [[ $handover -ne 1 ]] || return 1
  if [[ $handover -eq 2 ]]; then
    [[ -z "$out_var" ]] || printf -v "$out_var" '%s links to %s, which is masked for this boot only and starts again at the next boot' \
      "$DISPLAY_MANAGER_LINK" "$unit_name"
    [[ -z "$fix_var" ]] || printf -v "$fix_var" 'unmask it with: sudo systemctl unmask --runtime %q (or reboot without systemd.mask=%s)' \
      "$unit_name" "$unit_name"
    [[ -z "$unmask_var" ]] || printf -v "$unmask_var" '%s' "$unit_name"
    return 0
  fi
  [[ -z "$out_var" ]] || printf -v "$out_var" '%s links to %s, which is not enabled as a display manager but which graphical.target still starts at boot next to TTY1' \
    "$DISPLAY_MANAGER_LINK" "$unit_target"
  return 0
}

# Stop the install, its --dry-run and --fix before any change while that unit file or link is there; --update disables
# no display manager.
check_display_manager_unit_file() {
  local dm_unit_what="" dm_unit_fix="" dm_unit_why=""
  [[ "${UPDATE_RUN:-0}" != 1 ]] || return 0
  if display_manager_unit_file dm_unit_what dm_unit_fix dm_unit_why; then
    log "$dm_unit_what; $dm_unit_why."
    log "Re-run the installer once you $dm_unit_fix"
    return 1
  fi
  check_display_manager_losses "${DM_LIST[@]}"
}

disable_display_managers() {
  local preview="${1:-0}"
  if [[ $preview -eq 0 && "${UPDATE_RUN:-0}" != 1 ]]; then
    log "Disabling any installed display managers..."
    ensure_safe_state_dir "$DM_STATE_FILE" 1 || return 1
  fi
  local dm dm_unit recorded_units unit_files
  local disabled_dms=()
  unit_files="$(systemctl list-unit-files || true)"
  for dm in "${DM_LIST[@]}"; do
    if [[ -n "$unit_files" ]] && grep -E -- "^[[:space:]]*${dm}\.service([[:space:]]|$)" <<<"$unit_files" >/dev/null; then
      if [[ "$(systemctl is-enabled "${dm}.service" 2>/dev/null || true)" == "enabled" ]]; then
        record_and_disable_unit "${dm}.service" "$preview" || return
        disabled_dms+=("$dm")
      fi
    fi
  done
  if [[ -L "$DISPLAY_MANAGER_LINK" ]] && dm_unit="$(readlink -f "$DISPLAY_MANAGER_LINK")"; then
    dm_unit="${dm_unit##*/}"
    dm="${dm_unit%.service}"
    if [[ " ${disabled_dms[*]} " != *" $dm "* ]] && [[ "$(systemctl is-enabled "$dm_unit" 2>/dev/null || true)" == "enabled" ]]; then
      record_and_disable_unit "$dm_unit" "$preview" || return
      disabled_dms+=("$dm")
    fi
  fi
  if [[ " ${disabled_dms[*]} " != *" ly@tty1 "* ]] && [[ "$(systemctl is-enabled ly@tty1.service 2>/dev/null || true)" == "enabled" ]]; then
    record_and_disable_unit "ly@tty1.service" "$preview" || return
    disabled_dms+=("ly@tty1")
  fi
  if [[ $preview -eq 1 ]]; then
    if [[ ${#disabled_dms[@]} -eq 0 ]]; then
      printf 'Display managers: none enabled\n'
    fi
    if [[ "${UPDATE_RUN:-0}" != 1 ]]; then
      printf 'Display-manager state file: %s\n' "$DM_STATE_FILE"
      if [[ -e "$DM_STATE_FILE" && ! -r "$DM_STATE_FILE" ]] ||
        { [[ ! -L "$(dirname -- "$DM_STATE_FILE")" && ! -L "$DM_STATE_FILE" ]] && pam_path_needs_sudo "$DM_STATE_FILE" 1; }; then
        printf '  existing records: unknown (needs root)\n'
      fi
    fi
    return 0
  fi
  # --update disabled nothing (record_and_disable_unit printed each enabled unit instead).
  if [[ "${UPDATE_RUN:-0}" == 1 ]]; then
    return 0
  fi
  if [[ ${#disabled_dms[@]} -gt 0 ]]; then
    display_manager_disabled=1
    log "Disabled display manager(s): ${disabled_dms[*]}"
    log "Your current session will not be interrupted."
  else
    log "No enabled display managers found."
  fi
  recorded_units=""
  if ! sudo test -L "$DM_STATE_FILE" && sudo test -f "$DM_STATE_FILE"; then
    recorded_units="$(sudo cat -- "$DM_STATE_FILE" 2>/dev/null)" || recorded_units=""
  fi
  while IFS= read -r dm_unit || [[ -n "$dm_unit" ]]; do
    if [[ -n "$dm_unit" ]] && systemctl is-active --quiet "$dm_unit"; then
      display_manager_disabled=1
      break
    fi
  done < <(recorded_dm_units "$recorded_units")
}

# Preview a --pam-only run: only lightXDM's lines in /etc/pam.d/login and GNOME's session-type file.
preview_pam_only() {
  local de="$1" no_keyring="$2" keyring="$3" real_user="$4"
  printf '%s\n' "$OWNER_NOTE"
  printf 'Desktop: %s (--pam-only: no packages, dotfiles or display managers; saved choices record the keyring only for the saved desktop)\n' "$de"
  if [[ $no_keyring -eq 1 ]]; then
    printf 'PAM keyring: skipped (--no-keyring)\n'
  else
    configure_pam "$de" 1 "$keyring" || return 1
  fi
  configure_gnome_session_type "$de" "$real_user" 1 "$no_keyring"
}

# Resolve the install using the configuration helpers' read-only preview paths.
preview_install() {
  local de="$1" no_packages="$2" no_keyring="$3" install_login="$4" keyring="$5" real_user="$6" template
  # configure_pam's preview skips its missing-module note when this run installs the desktop packages.
  local PREVIEW_INSTALLS_PACKAGES=0 update_plan=""
  template="$(xinitrc_template "$de")" || return 1
  local installing_template="$template"
  check_template_syntax "$template" || return 1
  if [[ $shared_login -eq 1 ]]; then
    check_tty1_getty "${UPDATE_RUN:-0}" || return 1
    check_display_manager_unit_file || return 1
  fi
  check_template_not_self "$de" "$template" || return 1
  if [[ $shared_login -eq 1 && $no_packages -eq 0 ]]; then
    if [[ "${UPDATE_RUN:-0}" == 1 ]]; then
      local pkg_list
      local -a pkgs=()
      pkg_list="$(list_packages "$de" "$no_keyring")" || return 1
      mapfile -t pkgs <<<"$pkg_list"
      update_plan="$(update_package_plan "${pkgs[@]}")" || return 1
    else
      PREVIEW_INSTALLS_PACKAGES=1
    fi
  fi
  # An update can list missing packages that it will leave uninstalled.
  if [[ $PREVIEW_INSTALLS_PACKAGES -eq 0 ]] && ! grep -q '^install ' <<<"$update_plan"; then
    check_session_commands "$template" || return 1
  fi
  printf '%s\n' "$OWNER_NOTE"
  printf 'Desktop: %s\nTemplate: %s\n' "$de" "${SESSION_PREVIEW_DEST:-$template}"
  if [[ ! -r "$template" ]]; then
    printf '  template contents: unknown (needs root)\n'
  fi
  copy_dotfiles "$de" 1 || return 1
  if [[ "${UPDATE_RUN:-0}" == 1 ]]; then
    refresh_managed_shell_hooks_on_update 1
  fi
  if [[ $shared_login -eq 0 ]]; then
    printf 'Packages: skipped (home files only)\n'
    printf 'Install choices: %s\nDotfile record: %s\n' "$(install_choices_file)" "$(dotfile_record_file)"
    return 0
  elif [[ $no_packages -eq 1 ]]; then
    printf 'Packages: skipped (--no-packages)\n'
  elif [[ "${UPDATE_RUN:-0}" == 1 ]]; then
    local what pkg
    printf 'Packages (--update installs only the ones this lightXDM version adds):\n'
    while read -r what pkg; do
      case "$what" in
        install) printf '  install: %s\n' "$pkg" ;;
        missing) printf '  left out, not installed: %s\n' "$pkg" ;;
      esac
    done <<<"$update_plan"
  else
    printf 'Packages:\n'
    list_packages "$de" "$no_keyring" || return 1
  fi
  if [[ "$install_login" == --password-login ]]; then
    configure_password_login "$de" "$real_user" "$keyring" "$no_keyring" 1 || return 1
  elif [[ $no_keyring -eq 1 ]]; then
    printf 'PAM keyring: skipped (--no-keyring)\n'
  else
    configure_pam "$de" 1 "$keyring" || return 1
  fi
  configure_gnome_session_type "$de" "$real_user" 1 "$no_keyring" || return 1
  disable_display_managers 1 || return 1
  if [[ "$install_login" == --autologin ]]; then
    printf 'TTY1 autologin: enable for %s (--autologin)\n' "$real_user"
  elif [[ -z "$install_login" ]]; then
    printf 'TTY1 autologin: unchanged (--autologin not requested)\n'
  fi
  printf 'Install choices: %s\n' "$(install_choices_file)"
  printf 'Dotfile record: %s\n' "$(dotfile_record_file)"
}
# Where a finished install keeps the choices that --update reuses
install_choices_file() {
  user_state_file install-choices
}
install_choices_readable() {
  local file="$1"
  state_path_is_safe "$file" && [[ -f "$file" && ! -L "$file" && -r "$file" ]]
}
read_install_choices() {
  local file="${1:-$(install_choices_file)}" line
  SAVED_CHOICES_DE=""
  SAVED_CHOICES_NO_PACKAGES=""
  SAVED_CHOICES_PACKAGES=""
  SAVED_CHOICES_KEYRING=""
  SAVED_CHOICES_NO_KEYRING=""
  SAVED_CHOICES_GNOME_SESSION_TYPE=0
  install_choices_readable "$file" || return 1
  while IFS= read -r line || [[ -n "$line" ]]; do
    case "$line" in
      de=*) SAVED_CHOICES_DE="${line#de=}" ;;
      no_packages=1) SAVED_CHOICES_NO_PACKAGES=1 ;;
      no_packages=0) SAVED_CHOICES_NO_PACKAGES=0 ;;
      packages=*) SAVED_CHOICES_PACKAGES="${line#packages=}" ;;
      keyring=gnome | keyring=kwallet) SAVED_CHOICES_KEYRING="${line#keyring=}" ;;
      keyring=*) SAVED_CHOICES_KEYRING="" ;;
      no_keyring=1) SAVED_CHOICES_NO_KEYRING=1 ;;
      no_keyring=0) SAVED_CHOICES_NO_KEYRING=0 ;;
      no_keyring=*) SAVED_CHOICES_NO_KEYRING="" ;;
      gnome_session_type=1) SAVED_CHOICES_GNOME_SESSION_TYPE=1 ;;
      gnome_session_type=*) SAVED_CHOICES_GNOME_SESSION_TYPE=0 ;;
    esac
  done <"$file"
}
# Save the desktop id ($1), --no-packages ($2), keyring backend ($3), --no-keyring ($4),
# requested packages (the rest), and any custom GNOME session-type requirement for --update.
save_install_choices() {
  local file dir content tmp=""
  file="$(install_choices_file)"
  dir="${file%/*}"
  printf -v content 'de=%s\nno_packages=%s\n' "$1" "$2"
  if [[ $# -gt 4 ]]; then
    content+="packages=${*:5}"$'\n'
  fi
  [[ -z "${3:-}" ]] || content+="keyring=$3"$'\n'
  [[ -z "${4:-}" ]] || content+="no_keyring=$4"$'\n'
  if ! is_builtin_de_id "$1" && needs_gnome_session_type "$1"; then
    content+=$'gnome_session_type=1\n'
  fi
  if ! { state_path_is_safe "$file" && mkdir -p -- "$dir" && state_path_is_safe "$file" &&
    tmp="$(mktemp "$dir/.install-choices.XXXXXX")" &&
    printf '%s' "$content" >"$tmp" && chmod 644 -- "$tmp" && mv -Tf -- "$tmp" "$file"; } 2>/dev/null; then
    [[ -z "$tmp" ]] || rm -f -- "$tmp" 2>/dev/null || true
    log "ERROR: Could not save the install choices for --update in $file."
    return 1
  fi
  remember_state_home "$dir"
}
# Update keyring= ($1 when non-empty, else keep existing) and no_keyring= ($2) in install-choices in place.
# When target_de ($3) is given and differs from the saved de=, leave install-choices unchanged with a note.
update_install_choices_keyring() {
  local new_keyring="${1:-}" new_no_keyring="${2:-}" target_de="${3:-}" file
  local SAVED_CHOICES_DE="" SAVED_CHOICES_NO_PACKAGES="" SAVED_CHOICES_PACKAGES="" SAVED_CHOICES_KEYRING="" SAVED_CHOICES_NO_KEYRING=""
  local -a saved_pkgs=()
  file="$(install_choices_file)"
  read_install_choices "$file" && [[ -n "$SAVED_CHOICES_DE" ]] || return 0
  if [[ -n "$target_de" && "$target_de" != "$SAVED_CHOICES_DE" ]]; then
    log "Note: leaving saved install choices ($file, de=$SAVED_CHOICES_DE) unchanged because this run targeted $target_de."
    return 0
  fi
  [[ -n "$new_keyring" ]] && SAVED_CHOICES_KEYRING="$new_keyring"
  SAVED_CHOICES_NO_KEYRING="$new_no_keyring"
  if [[ -n "$SAVED_CHOICES_PACKAGES" ]]; then
    read -r -a saved_pkgs <<<"$SAVED_CHOICES_PACKAGES"
  fi
  save_install_choices "$SAVED_CHOICES_DE" "${SAVED_CHOICES_NO_PACKAGES:-0}" "$SAVED_CHOICES_KEYRING" "$SAVED_CHOICES_NO_KEYRING" "${saved_pkgs[@]}"
}
# True when a .pacnew merge replaced $LOGIN_FILE: pacman sees the version its package ships (an
# unmodified backup file), and that version is neither lightXDM's backup of the original nor the
# packaged version lightXDM already put its lines back into after an earlier merge. Removing only
# lightXDM's lines by hand brings back one of those two, which this check leaves alone; but a later
# package upgrade replaces that unmodified file without a .pacnew, and this check cannot tell that from
# a merge (login_pacnew_logged can, from pacman's log). Without a backup there is no proof either way,
# so the answer is no.
login_file_replaced_by_package() {
  local preview="${1:-0}" backup="${LOGIN_FILE}.lightxdm.bak" sum backup_sum base="" owner
  sum="$(set -o pipefail; read_pam_file "$LOGIN_FILE" "$preview" 2>/dev/null | sha256sum)" || return 1
  backup_sum="$(set -o pipefail; read_pam_backup_file "$backup" "$preview" 2>/dev/null | sha256sum)" || return 1
  base="$(read_pam_state_file "$PAM_LOGIN_BASE_STATE" "$preview" 2>/dev/null)" || base=""
  [[ "$sum" != "$backup_sum" && "${sum%% *}" != "$base" ]] || return 1
  owner="$(pacman -Qqo -- "$LOGIN_FILE" 2>/dev/null)" && [[ -n "$owner" ]] || return 1
  if [[ -r "$LOGIN_FILE" ]]; then
    LC_ALL=C pacman -Qii -- "$owner" 2>/dev/null | grep -Fq -- "$LOGIN_FILE [unmodified]"
  elif [[ $preview -eq 0 ]]; then
    sudo env LC_ALL=C pacman -Qii -- "$owner" 2>/dev/null | grep -Fq -- "$LOGIN_FILE [unmodified]"
  else
    return 1
  fi
}

# Print the epoch seconds of the [stamp] that starts pacman log line $1; fail without one GNU date reads.
pacman_log_time() {
  local stamp="${1#\[}"
  [[ "$1" == \[*\]* ]] || return 1
  stamp="${stamp%%\]*}"
  # date reads an empty string as today's midnight.
  [[ -n "$stamp" ]] && stamp="$(date -d "$stamp" +%s 2>/dev/null)" && [[ "$stamp" =~ ^-?[0-9]+$ ]] || return 1
  printf '%s\n' "$stamp"
}

# Tell whether pacman's log shows a .pacnew of $LOGIN_FILE since lightXDM last set its lines there: 0 yes, 1 the
# log reaches back to that time and shows none, but an upgrade, reinstall, downgrade or install of the file's
# package since then that wrote the file, 2 it cannot tell (no regular readable log, no such package change, a
# stamp, time or owner it cannot read, an odd pam-login-base). libalpm logs "warning: <file> installed as
# <file>.pacnew" for each .pacnew it writes, so a merge leaves that line, while an upgrade that replaced an
# unmodified login file (one the user cleaned by hand) leaves none. That upgrade wrote the file just before libalpm
# logged the package change (stamps are whole seconds), so the file's ctime (pacman keeps the package's mtime) lies
# within [stamp - 60, stamp + 1]; a file written at another time came from merging a .pacnew (such as one waiting at
# install time, which lightXDM's pacman hook brings up after the next util-linux transaction) or a hand copy. That
# time is the later of the backup's ctime (cp -p kept the original's mtime) and the mtime of the pam-login-base
# record_login_base writes after each merge it handles. Uses sudo only in a live run ($1 == 0) where that record
# needs root; the backup's and the login file's ctimes need no read access, only a PAM directory the user can search
# (one the user cannot search answers 2).
login_pacnew_logged() {
  local preview="${1:-0}" backup="${LOGIN_FILE}.lightxdm.bak" base="$PAM_LOGIN_BASE_STATE" log_file since
  local base_time log_time login_time line lines owner rc=0 as_root=()
  log_file="${PACMAN_LOG_FILE:-$(pacman-conf LogFile 2>/dev/null || true)}"
  [[ -n "$log_file" ]] || log_file=/var/log/pacman.log
  # A FIFO would block --status and --doctor.
  [[ -f "$log_file" && -r "$log_file" ]] || return 2
  # A PAM directory the user cannot search hides the login file's ctime below as well: no answer there.
  [[ -f "$backup" && ! -L "$backup" ]] && since="$(stat -c %Z -- "$backup" 2>/dev/null)" || return 2
  if pam_path_needs_sudo "$base" 1; then
    [[ $preview -eq 0 ]] || return 2
    as_root=(sudo)
  fi
  if "${as_root[@]}" test -L "$(dirname -- "$base")" || "${as_root[@]}" test -L "$base"; then
    return 2
  elif "${as_root[@]}" test -f "$base"; then
    base_time="$("${as_root[@]}" stat -c %Y -- "$base" 2>/dev/null)" || return 2
    (( base_time <= since )) || since="$base_time"
  elif "${as_root[@]}" test -e "$base"; then
    return 2
  fi
  # The full path keeps out lines such as "installed asciidoc"; -a reads a log with stray binary bytes.
  lines="$(LC_ALL=C grep -aF -- "$LOGIN_FILE installed as $LOGIN_FILE.pacnew" "$log_file")" || rc=$?
  [[ $rc -le 1 ]] || return 2
  if [[ -n "$lines" ]]; then
    log_time="$(pacman_log_time "${lines##*$'\n'}")" || return 2
    (( log_time < since )) || return 0
  fi
  log_time="$(pacman_log_time "$(head -n 1 -- "$log_file")")" || return 2
  (( log_time <= since )) || return 2
  owner="$(pacman -Qqo -- "$LOGIN_FILE" 2>/dev/null)" && [[ -n "$owner" ]] || return 2
  login_time="$(stat -c %Z -- "$LOGIN_FILE" 2>/dev/null)" || return 2
  rc=0
  lines="$(LC_ALL=C grep -aF -e "] [ALPM] upgraded $owner (" -e "] [ALPM] reinstalled $owner (" \
    -e "] [ALPM] downgraded $owner (" -e "] [ALPM] installed $owner (" -- "$log_file")" || rc=$?
  [[ $rc -le 1 && -n "$lines" ]] || return 2
  # Every such change counts, not only the last: a later one may have left the file alone.
  rc=2
  while IFS= read -r line; do
    log_time="$(pacman_log_time "$line")" || return 2
    (( log_time < since || login_time < log_time - 60 || login_time > log_time + 1 )) || rc=1
  done <<<"$lines"
  return "$rc"
}

# Set UPDATE_LOGIN_SUM to the checksum of $LOGIN_FILE when a .pacnew merge replaced it
# (login_file_replaced_by_package), else clear it; fail only when that file cannot be read again.
capture_replaced_login_sum() {
  local preview="${1:-0}" sum
  UPDATE_LOGIN_SUM=""
  login_file_replaced_by_package "$preview" || return 0
  sum="$(set -o pipefail; read_pam_file "$LOGIN_FILE" "$preview" 2>/dev/null | sha256sum)" || return 1
  UPDATE_LOGIN_SUM="${sum%% *}"
}

# --update decides once, before any step changes $LOGIN_FILE, whether a .pacnew merge replaced it;
# only then do lightXDM's missing PAM lines go back in (saved_install_args, configure_gnome_session_type).
# A package change that replaced the file without a .pacnew since lightXDM last set its lines (pacman's
# log reaches back to then, shows no .pacnew, and shows that change logged within a minute after the
# file's ctime) replaced a file the user had cleaned by hand: that stays (login_pacnew_logged).
start_update_run() {
  local preview="${1:-0}"
  UPDATE_RUN=1
  UPDATE_RESTORE_PAM=0
  capture_replaced_login_sum "$preview" || return 1
  if [[ -n "$UPDATE_LOGIN_SUM" ]] && { login_pacnew_logged "$preview" || [[ $? -ne 1 ]]; }; then
    UPDATE_RESTORE_PAM=1
  else
    UPDATE_LOGIN_SUM=""
  fi
}

# Outside --update (install, --pam-only, --fix, --login-mode password), lightXDM's lines can go back
# into a login file a .pacnew merge replaced too, for example when the user follows --update's own
# --pam-only hint. Just before they go in, take that packaged version's checksum for
# record_login_base, and check its state directory while $LOGIN_FILE is still unchanged. pacman's log
# is not read here: the lines go in on request either way, and the record tells a later hand removal
# apart. --update decided this already (start_update_run), and a checksum taken earlier in this run is kept.
prepare_login_base_record() {
  local preview="${1:-0}"
  [[ "${UPDATE_RUN:-0}" != 1 && -z "${UPDATE_LOGIN_SUM:-}" ]] || return 0
  # A plain --dry-run queries no package owner; only the live run records the base.
  [[ $preview -eq 0 ]] || return 0
  capture_replaced_login_sum 0 || return 1
  if [[ -n "$UPDATE_LOGIN_SUM" ]]; then
    ensure_safe_state_dir "$PAM_LOGIN_BASE_STATE" || return 1
  fi
}

# After lightXDM's lines went back into a login file a .pacnew merge replaced, remember that packaged
# version, so a later removal of the lines by hand is not taken for another merge.
record_login_base() {
  [[ -n "${UPDATE_LOGIN_SUM:-}" ]] || return 0
  ensure_safe_state_dir "$PAM_LOGIN_BASE_STATE" || return 1
  if [[ ! -f "$PAM_LOGIN_BASE_STATE" || -L "$PAM_LOGIN_BASE_STATE" || ! -r "$PAM_LOGIN_BASE_STATE" ||
    "$(stat -c %a -- "$PAM_LOGIN_BASE_STATE" 2>/dev/null)" != 644 ||
    "$(cat -- "$PAM_LOGIN_BASE_STATE" 2>/dev/null)" != "$UPDATE_LOGIN_SUM" ]]; then
    printf '%s\n' "$UPDATE_LOGIN_SUM" | sudo install -TDm644 /dev/stdin "$PAM_LOGIN_BASE_STATE" || return 1
  fi
}
# Refuse install-choices $1 when lightXDM cannot read it where it is, naming the path at fault with its remedy (for
# $XDG_STATE_HOME or a directory above it the user cannot fix, pointing XDG_STATE_HOME elsewhere):
# a symlinked or non-directory state path, a directory on it lightXDM cannot search, a non-regular file (once the
# state directory can be written, as removing the file needs that) or an unreadable one, and last a state directory
# lightXDM cannot write, where the install the caller asks for could not save the choices either. A missing file, or
# a symlinked one (an install with options replaces it, and a chmod would follow the link), in a writable state
# directory passes, so the caller asks for that install. For a keyring update ($2 supplied), only a record for
# the requested desktop needs a writable directory. An empty desktop matches any saved desktop.
check_install_choices_path() {
  local file="$1" rc=0
  state_path_is_safe "$file" || rc=$?
  if [[ $rc -eq 1 ]]; then
    log "$PATH_ISSUE_AT is a symlink; lightXDM keeps its state only in real directories — make it a real directory, then re-run."
    return 1
  elif [[ $rc -eq 2 ]]; then
    log "$PATH_ISSUE_AT is not a directory; make it a real directory, then re-run."
    return 1
  fi
  check_dotfile_dir_writable "$file" search || return 1
  if [[ -e "$file" && ! -L "$file" && ! -f "$file" ]]; then
    check_dotfile_dir_writable "$file" || return 1
    log "$file is not a regular file; remove it, then re-run."
    return 1
  fi
  if [[ -f "$file" && ! -L "$file" && ! -r "$file" ]]; then
    perm_fix u+r "$file"
    log "Cannot read $file$PERM_OWNER; fix permissions on $file${PERM_FIX:+ ($PERM_FIX)} and re-run."
    return 1
  fi
  if [[ $# -gt 1 ]]; then
    (
      read_install_choices "$file" &&
        [[ -n "$SAVED_CHOICES_DE" && ( -z "$2" || "$2" == "$SAVED_CHOICES_DE" ) ]]
    ) || return 0
  fi
  check_dotfile_dir_writable "$file"
}

# Print the desktop id saved in install-choices, or fail with the --update guidance.
saved_install_de() {
  local file SAVED_CHOICES_DE="" SAVED_CHOICES_NO_PACKAGES="" SAVED_CHOICES_PACKAGES="" SAVED_CHOICES_KEYRING="" SAVED_CHOICES_NO_KEYRING=""
  file="$(install_choices_file)"
  read_install_choices "$file" || true
  if [[ -z "$SAVED_CHOICES_DE" ]]; then
    check_install_choices_path "$file" &&
      log "No saved install choices in $file; run $(script_cmd install.sh) with your options first."
    return 1
  fi
  printf '%s\n' "$SAVED_CHOICES_DE"
}

# Request sudo credentials upfront; sudoers may grant sudo without wheel, so sudo -v decides.
authenticate_sudo() {
  local non_interactive="$1" real_user="$2"
  # Defined after check_root, whose `command -v sudo` must still find the real binary.
  if [[ $non_interactive -eq 1 ]]; then
    sudo() { command sudo -n "$@"; }
  fi
  log "Requesting sudo credentials upfront (sudo -v)..."
  if ! sudo -v; then
    log "ERROR: Failed to authenticate with sudo. Exiting."
    if ! grep -qx wheel < <(id -nG "$real_user" | tr ' ' '\n'); then
      log "User '$real_user' is not in the 'wheel' group. Add the user to the wheel group as root, then log out and back in: su -c 'usermod -aG wheel $real_user'"
    fi
    log "On Arch the wheel rule in /etc/sudoers ships commented out: run visudo as root (for example su -c 'EDITOR=nano visudo') and uncomment %wheel ALL=(ALL:ALL) ALL"
    exit 1
  fi
}

# Print the options --update re-runs, one per line: the saved desktop and package choice, and the
# keyring backend recorded in $PAM_KEYRING_STATE, else the one the active keyring lines in
# $LOGIN_FILE use. Autologin is never passed.
saved_install_args() {
  local preview="${1:-0}" file de="" no_packages=0 recorded_packages="" no_keyring="" has_gnome=0 has_kwallet=0
  local login_content="" login_readable=0 login_absent=0
  local SAVED_CHOICES_DE="" SAVED_CHOICES_NO_PACKAGES="" SAVED_CHOICES_PACKAGES="" SAVED_CHOICES_KEYRING="" SAVED_CHOICES_NO_KEYRING=""
  file="$(install_choices_file)"
  if read_install_choices "$file"; then
    de="$SAVED_CHOICES_DE"
    [[ -n "$SAVED_CHOICES_NO_PACKAGES" ]] && no_packages="$SAVED_CHOICES_NO_PACKAGES"
    recorded_packages="$SAVED_CHOICES_PACKAGES"
    no_keyring="$SAVED_CHOICES_NO_KEYRING"
  fi
  if [[ -z "$de" ]]; then
    check_install_choices_path "$file" &&
      log "No saved install choices in $file; run $(script_cmd install.sh) with your options first."
    return 1
  fi
  printf '%s\n' --de "$de"
  if [[ $no_packages -eq 1 ]]; then
    printf '%s\n' --no-packages
  fi
  if [[ "${shared_login:-1}" == 0 ]]; then
    if [[ "$no_keyring" == 1 ]]; then
      printf '%s\n' --no-keyring
    elif [[ -n "$SAVED_CHOICES_KEYRING" ]] && ! is_builtin_de_id "$de"; then
      printf '%s\n' --keyring "$SAVED_CHOICES_KEYRING"
    fi
    return 0
  fi
  local record="" backend="" module auth_line session_line builtin_backend=""
  record="$(read_pam_state_file "$PAM_KEYRING_STATE" "$preview" 2>/dev/null)" || record=""
  case "$record" in
    gnome | kwallet) ;;
    *) record="" ;;
  esac
  if [[ "$no_keyring" == 1 ]]; then
    printf '%s\n' --no-keyring
    return 0
  fi
  if login_content="$(read_pam_file "$LOGIN_FILE" "$preview" 2>/dev/null)"; then
    login_readable=1
    if pam_has_keyring_rule pam_gnome_keyring.so <<<"$login_content"; then
      has_gnome=1
    fi
    if pam_has_keyring_rule pam_kwallet5.so <<<"$login_content"; then
      has_kwallet=1
    fi
  else
    local LOGIN_PATH_STATE="" LOGIN_PATH_REASON=""
    inspect_login_pam_path "$preview"
    if [[ "$LOGIN_PATH_STATE" == "missing" ]]; then
      login_absent=1
    fi
  fi
  # The record tells keyring lines a .pacnew merge dropped from lines removed with uninstall.sh
  # --keyring-only; installs from before the record fall back to the lines themselves.
  builtin_backend="$(builtin_de_keyring_backend "$de" 2>/dev/null || true)"
  case "$record" in
    gnome | kwallet)
      if [[ -n "$builtin_backend" && "$record" != "$builtin_backend" ]]; then
        log "Warning: $PAM_KEYRING_STATE records $record, which does not match built-in desktop $de ($builtin_backend); ignoring mismatched keyring record."
        record=""
      else
        backend="$record"
      fi
      ;;
  esac
  if [[ -z "$backend" ]]; then
    record=""
    case "$builtin_backend" in
      kwallet)
        [[ $has_kwallet -eq 1 ]] && backend=kwallet
        ;;
      gnome)
        [[ $has_gnome -eq 1 ]] && backend=gnome
        ;;
      *)
        if [[ $has_gnome -eq 1 ]]; then
          backend=gnome
        elif [[ $has_kwallet -eq 1 ]]; then
          backend=kwallet
        fi
        ;;
    esac
  fi
  if [[ -z "$backend" ]]; then
    if [[ $login_readable -eq 1 || $login_absent -eq 1 ]] ||
      { [[ -n "$recorded_packages" && " $recorded_packages " != *" gnome-keyring "* && " $recorded_packages " != *" kwallet-pam "* ]] &&
        ! pam_path_needs_sudo "$PAM_KEYRING_STATE" 1 && [[ ! -f "$PAM_KEYRING_STATE" || -L "$PAM_KEYRING_STATE" ]]; }; then
      printf '%s\n' --no-keyring
    fi
    return 0
  fi
  if [[ "$backend" == kwallet ]]; then
    module=pam_kwallet5.so auth_line="$PAM_KWALLET_AUTH" session_line="$PAM_KWALLET_SESSION"
  else
    module=pam_gnome_keyring.so auth_line="$PAM_GNOME_KEYRING_AUTH" session_line="$PAM_GNOME_KEYRING_SESSION"
  fi
  # A keyring line the user removed or commented out stays that way, even when the other one is still
  # there: only a login file a .pacnew merge replaced lost lightXDM's lines without the user.
  if [[ $login_readable -eq 1 && -n "$(pam_lines_to_add "$module" "$auth_line" "$session_line" "" "$preview")" ]]; then
    if [[ -z "$record" || "${UPDATE_RESTORE_PAM:-0}" != 1 ]]; then
      local hint
      hint="$(pam_restore_hint "$de" "$backend")"
      log "Some or all of lightXDM's $backend keyring lines are not in $LOGIN_FILE (removed or commented out), which has your own edits, so --update leaves it alone. Add them back with $(script_cmd install.sh) $hint, or turn keyring unlock off with sudo $(script_cmd uninstall.sh) --keyring-only."
      printf '%s\n' --no-keyring
      return 0
    fi
    log "lightXDM's $backend keyring lines are missing from $LOGIN_FILE, which a .pacnew merge replaced with the version its package ships; adding them back."
  fi
  if [[ -z "$builtin_backend" ]]; then
    printf '%s\n' --keyring "$backend"
  fi
}

# Escape $1 for a double-quoted JSON string value (without surrounding quotes).
json_escape() {
  local s="$1" out="" i ch code LC_ALL=C
  s="${s//\\/\\\\}"
  s="${s//\"/\\\"}"
  s="${s//$'\b'/\\b}"
  s="${s//$'\f'/\\f}"
  s="${s//$'\n'/\\n}"
  s="${s//$'\r'/\\r}"
  s="${s//$'\t'/\\t}"
  if [[ "$s" == *[$'\001'-$'\037']* ]]; then
    for ((i = 0; i < ${#s}; i++)); do
      ch="${s:i:1}"
      if [[ "$ch" == [$'\001'-$'\037'] ]]; then
        printf -v code '%d' "'$ch"
        printf -v ch '\\u%04x' "$code"
      fi
      out+="$ch"
    done
    printf '%s' "$out"
    return 0
  fi
  printf '%s' "$s"
}

json_str() {
  printf '"%s"' "$(json_escape "$1")"
}

json_str_or_null() {
  if [[ -n "${1-}" ]]; then
    json_str "$1"
  else
    printf 'null'
  fi
}

# Print JSON string array property named $1 with remaining arguments as elements (no trailing newline).
print_json_string_array() {
  local key="$1" i comma=""
  shift
  printf '  %s: [' "$(json_str "$key")"
  for i in "$@"; do
    printf '%s%s' "$comma" "$(json_str "$i")"
    comma=", "
  done
  printf ']'
}

_DIAG_CHECKS=()

# Emit a diagnostic check as prose immediately when $1==0, or buffer (name, status, detail) when $1==1.
diag_record_check() {
  local json_mode="$1" name="$2" status="$3" detail="$4" prose_override="${5-}"
  if [[ $json_mode -eq 1 ]]; then
    _DIAG_CHECKS+=("$name" "$status" "$detail")
    return 0
  fi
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

# Print "checks" JSON array property from flat (name, status, detail) triples in $@.
print_diag_checks_json() {
  local count=0 comma=""
  printf '  "checks": [\n'
  while [[ $# -ge 3 ]]; do
    printf '%s    {"name": %s, "status": %s, "detail": %s}' \
      "$comma" "$(json_str "$1")" "$(json_str "$2")" "$(json_str "$3")"
    comma=$',\n'
    shift 3
    count=$((count + 1))
  done
  if [[ $count -gt 0 ]]; then
    printf '\n'
  fi
  printf '  ]\n'
}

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
  if [[ -L "$target" ]]; then
    DOTFILE_STATUS_STATE="symlink"
    DOTFILE_STATUS_SYMLINK_TARGET="$(readlink "$target" 2>/dev/null || echo '?')"
    return 0
  fi
  if [[ ! -e "$target" ]]; then
    DOTFILE_STATUS_STATE="missing"
    if [[ -e "${target}.lightxdm.bak" || -L "${target}.lightxdm.bak" ]]; then
      DOTFILE_STATUS_BACKUP="${target}.lightxdm.bak"
    fi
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

# Inspect the GNOME TTY1 block for desktop user $2 and optional DE $3. Only live repair ($4=0) may use sudo.
inspect_gnome_pam_status() {
  local login_content="$1" real_user="$2" target_de="${3:-}" preview="${4:-1}" session_type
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

  gnome_dest_dir="$(dirname -- "$GNOME_SESSION_TYPE_DEST")"
  if [[ -L "$gnome_dest_dir" || -L "$GNOME_SESSION_TYPE_DEST" ]]; then
    GNOME_PAM_STATUS_ID="symlink-ignored"
    GNOME_PAM_STATUS_MSG="symlink ignored ($GNOME_SESSION_TYPE_DEST)"
    return 0
  fi
  if [[ -e "$gnome_dest_dir" && ! -d "$gnome_dest_dir" ]]; then
    GNOME_PAM_STATUS_ID="not-regular"
    GNOME_PAM_STATUS_MSG="$gnome_dest_dir is not a directory"
    return 0
  fi
  if [[ -e "$GNOME_SESSION_TYPE_DEST" && ! -f "$GNOME_SESSION_TYPE_DEST" ]]; then
    GNOME_PAM_STATUS_ID="not-regular"
    GNOME_PAM_STATUS_MSG="$GNOME_SESSION_TYPE_DEST is not a regular file"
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
          GNOME_PAM_STATUS_MSG="configured for $gated_user ($GNOME_SESSION_TYPE_DEST) — rewrite for $real_user with: $(script_cmd install.sh) $(gnome_pam_restore_cmd "$target_de")"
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
# An alias or abbr definition starts nothing.
# shellcheck disable=SC2016  # The patterns match literal shell text.
shell_file_has_trigger() {
  local file="$1" profile bundled=""
  profile=$'\n'"$(<"$file")"$'\n' || return 2
  # The shipped hooks dispatch through a variable. Treat a complete copy as a launch at its
  # original position so a copy inside a string, function or here-document still has that context.
  if [[ "$profile" == *'exec "$_lightxdm_launcher"'* ]]; then
    case "${file##*/}" in
      .bash_profile) bundled="$(<"$SCRIPT_DIR/dotfiles/.bash_profile")" || return 2 ;;
      .zprofile) bundled="$(print_shell_snippet zsh 2>/dev/null)" || bundled="" ;;
      config.fish) bundled="$(print_shell_snippet fish 2>/dev/null)" || bundled="" ;;
    esac
    if [[ -n "$bundled" && "$profile" == *$'\n'"$bundled"$'\n'* ]]; then
      profile="${profile//$'\n'"$bundled"$'\n'/$'\n'startx$'\n'}"
    elif [[ "${file##*/}" == .bash_profile ]] && is_past_lightxdm_template "$file" .bash_profile; then
      return 0
    fi
  fi

  local LC_ALL=C line rest word head brackets=0 compound=0 found=1
  local launcher='^(/([[:alnum:]_.+-]+/)*)?(startx|xinit|\.wayland-session)$'
  local home_var='\$(HOME|\{HOME\})'
  local wayland="^(([.~]|${home_var}|\"${home_var}\")/\\.wayland-session|\"${home_var}/\\.wayland-session\")$"
  local mention='(^|[^[:alnum:]_.-])(startx|xinit|\.wayland-session)([^[:alnum:]_.-]|$)'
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
      if [[ -z "$head" && ( "$word" =~ ^(then|do)$ || "$word" =~ ^[a-zA-Z_][a-zA-Z_0-9]*= ) ]]; then
        continue
      elif [[ -z "$head" || "$head" == exec ]]; then
        head="$word"
        if [[ "$word" =~ $launcher || "$word" =~ $wayland ]]; then
          [[ $compound -eq 0 ]] || return 2
          found=0
          head=: # remaining words are launcher arguments
        elif [[ "$word" == eval || "$word" == '$'* || "$word" == '"$'* || "$word" =~ $mention ]]; then
          return 2
        else
          case "$word" in
            '[[') brackets=1 ;;
            # Function bodies and case patterns can look like commands on later lines.
            function | case | switch | *'()'*) compound=1 ;;
          esac
        fi
      elif [[ "$head" == command && "$word" =~ ^-[vVq]$ ]]; then
        head='test'
      elif [[ "$head" =~ ^(command|builtin)$ && "${word##*/}" =~ ^(echo|printf)$ ]]; then
        head="$word"
      else
        case "${head##*/}" in
          : | echo | printf | alias | abbr | test | '[' | export | set | for) ;;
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
      [[ $quiet -eq 1 ]] || log "Ambiguous TTY1 trigger in $file. Please inspect the profile before running --setup-shell."
      echo ambiguous
      ;;
  esac
}

# Inspect the regular user's login shell and TTY1 shell hook state into SHELL_HOOK_STATUS_*.
inspect_shell_hook_status() {
  local shell_user="${1-$(desktop_user)}" passwd_line="" login_shell=""
  local rel="" home="${HOME%/}" target="" parent="" seg segs=() dir_check="" detail=""
  if [[ -n "$shell_user" ]] && command -v getent >/dev/null 2>&1; then
    passwd_line="$(getent passwd "$shell_user" 2>/dev/null || true)"
    login_shell="${passwd_line##*:}"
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
        SHELL_HOOK_STATUS_TEXT="$login_shell — symlinked directory ($target)"
        return 0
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

  if [[ -L "$target" ]]; then
    SHELL_HOOK_STATUS_STATE="symlink"
    SHELL_HOOK_STATUS_TEXT="$login_shell — symlink ($target)"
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

# Return 0 when managed shell hook file $2 contains the current snippet for shell $1 (zsh|fish).
managed_shell_hook_is_current() {
  local shell_kind="$1" target="$2" expected="" actual="" line="" inside=0 found=0
  [[ -f "$target" && ! -L "$target" && -r "$target" ]] || return 1
  expected="$(print_shell_snippet "$shell_kind" 2>/dev/null && printf .)" || return 1
  while IFS= read -r line || [[ -n "$line" ]]; do
    if [[ "$line" == "$SHELL_HOOK_BEGIN" ]]; then
      inside=1
      found=1
    elif [[ "$line" == "$SHELL_HOOK_END" ]]; then
      break
    elif [[ $inside -eq 1 ]]; then
      actual+="${line}"$'\n'
    fi
  done <"$target" || return 1
  [[ $found -eq 1 && "${actual}." == "$expected" ]]
}

# Inspect the regular user's GPG agent pinentry/SSH configuration into GPG_SETUP_STATUS_* without writing or using sudo.
inspect_gpg_setup_status() {
  local rel="" home="${HOME%/}" target="" parent="" seg segs=() dir_check="" marker_rc=0
  local line="" inside=0 gnome_pin="" qt_pin="" managed_pin=""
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
    # An outside pinentry-program is never replaced by --setup-gpg.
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
      elif [[ -f "$GPG_SETUP_STATUS_PINENTRY" && -x "$GPG_SETUP_STATUS_PINENTRY" ]]; then
        GPG_SETUP_STATUS_PIN_OUTSIDE_OK=1
      else
        GPG_SETUP_STATUS_PIN_OUTSIDE_OK=0
      fi
    elif [[ "$line" =~ ^[[:space:]]*pinentry-program[[:space:]]*$ ]]; then
      GPG_SETUP_STATUS_PIN_BARE=1
    fi
  done <"$target"

  if [[ -n "$GPG_SETUP_STATUS_PINENTRY" ]]; then
    if [[ -f "$GPG_SETUP_STATUS_PINENTRY" && -x "$GPG_SETUP_STATUS_PINENTRY" ]]; then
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

# Report the current lightXDM installation state without modifying files or invoking sudo.
show_install_status() {
  local LC_ALL=C json_mode=0
  [[ "${1:-}" == "--json" ]] && json_mode=1

  local real_user
  real_user="$(desktop_user)" || real_user=""
  local SHELL_HOOK_STATUS_LOGIN_SHELL="" SHELL_HOOK_STATUS_KIND="" SHELL_HOOK_STATUS_PATH=""
  local SHELL_HOOK_STATUS_DISPLAY="" SHELL_HOOK_STATUS_STATE="" SHELL_HOOK_STATUS_TEXT=""
  inspect_shell_hook_status "$real_user"

  local GPG_SETUP_STATUS_PATH="" GPG_SETUP_STATUS_DISPLAY="" GPG_SETUP_STATUS_STATE=""
  local GPG_SETUP_STATUS_PINENTRY="" GPG_SETUP_STATUS_PINENTRY_OK="null" GPG_SETUP_STATUS_SSH="null"
  local GPG_SETUP_STATUS_TEXT="" GPG_SETUP_STATUS_BACKEND="" GPG_SETUP_STATUS_PIN_OUTSIDE=0 GPG_SETUP_STATUS_PIN_OVERRIDDEN=0
  local GPG_SETUP_STATUS_PIN_BARE=0 GPG_SETUP_STATUS_PIN_OUTSIDE_OK=0 GPG_SETUP_STATUS_SSH_BAD=0
  inspect_gpg_setup_status

  local choices_file de="" no_packages="" choices_kind="not-recorded" choices_state="not recorded"
  local choices_parent_rc=0
  local SAVED_CHOICES_DE="" SAVED_CHOICES_NO_PACKAGES="" SAVED_CHOICES_PACKAGES="" SAVED_CHOICES_KEYRING="" SAVED_CHOICES_NO_KEYRING=""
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
    choices_state="unsafe state path: $PATH_ISSUE_AT cannot be searched"
    [[ -d "$PATH_ISSUE_AT" ]] || choices_state="unsafe state path: $PATH_ISSUE_AT is not a directory"
  elif [[ -d "${HOME:-}" || "$choices_file" != "${HOME:-}"/* ]] && ! check_dotfile_dir_writable "$choices_file" 2>/dev/null; then
    # Where --update and the other readers stop: an install could not save the choices there either (as --doctor
    # words it, not for a parent of a home that is no directory).
    choices_state="not recorded; $PATH_ISSUE_AT cannot be written"
  fi

  local template="" template_source="" template_text="" session_dotfile="" session_source=""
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

  local launcher_type="none" launcher_path="" launcher="none (~/.wayland-session not executable and startx not on PATH)"
  if [[ -f "$HOME/.wayland-session" && -x "$HOME/.wayland-session" ]]; then
    launcher_type="wayland"
    launcher_path="$HOME/.wayland-session"
    launcher="$HOME/.wayland-session (Wayland)"
  elif session_command_exists startx; then
    launcher_type="x11"
    launcher_path="$HOME/.xinitrc"
    launcher="startx ($HOME/.xinitrc)"
  fi

  # Both markers share the ~/.config/lightxdm parents. A symlinked parent (rc 1) is skipped, so their
  # state is unknown; a non-directory parent (rc 2) means neither marker can exist.
  local autostart_paused=0 session_journal=0 config_parent_rc=0 config_skipped_at=""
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
  fi

  local attempts_file
  attempts_file="$(user_state_file startx-attempts)"
  local recent_count=0
  if state_path_is_safe "$attempts_file" && [[ -f "$attempts_file" && ! -L "$attempts_file" && -r "$attempts_file" ]]; then
    local now attempt_lines=() attempt_ts
    printf -v now '%(%s)T' -1
    mapfile -t attempt_lines 2>/dev/null <"$attempts_file" || :
    for attempt_ts in "${attempt_lines[@]}"; do
      if [[ -n "$attempt_ts" && ${#attempt_ts} -le 18 && "$attempt_ts" != *[!0123456789]* ]] &&
        ((now - 10#$attempt_ts >= 0 && now - 10#$attempt_ts <= 30)); then
        recent_count=$((recent_count + 1))
      fi
    done
  fi

  local dotfile_targets=("$HOME/.bash_profile")
  local dotfile_sources=("$SCRIPT_DIR/dotfiles/.bash_profile")
  if [[ -n "$session_dotfile" ]]; then
    dotfile_targets+=("$session_dotfile")
    dotfile_sources+=("$session_source")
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

  local pam_record="" pam_record_kind="none" pam_record_raw="" pam_record_state="none" login_content=""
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
  elif [[ -L "$(dirname -- "$PAM_KEYRING_STATE")" || -L "$PAM_KEYRING_STATE" ]]; then
    pam_record_kind="symlink-ignored"
    pam_record_state="symlink ignored"
  elif pam_path_needs_sudo "$PAM_KEYRING_STATE" 1; then
    pam_record_kind="unknown-needs-root"
    pam_record_state="unknown (needs root)"
  fi

  local keyring_status_id="none" keyring_status="none"
  local gnome_status_id="not-configured" gnome_status="not configured"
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

    local GNOME_PAM_STATUS_ID="" GNOME_PAM_STATUS_MSG="" GNOME_PAM_REQUIRED=0
    inspect_gnome_pam_status "$login_content" "$real_user" "$de"
    gnome_status_id="$GNOME_PAM_STATUS_ID"
    gnome_status="$GNOME_PAM_STATUS_MSG"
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

  local pacnew_waiting=0 pacnew_replaced=0
  if [[ -e "${LOGIN_FILE}.pacnew" || -L "${LOGIN_FILE}.pacnew" ]]; then
    pacnew_waiting=1
  fi
  # As --update decides (start_update_run): pacman's log can rule out a merge.
  if [[ ( ( "$pam_record_kind" == gnome || "$pam_record_kind" == kwallet ) && "$keyring_status_id" == none ) ||
    $pacnew_waiting -eq 1 ]] && login_file_replaced_by_package 1 && { login_pacnew_logged 1 || [[ $? -ne 1 ]]; }; then
    pacnew_replaced=1
  fi

  local getty_state
  getty_state="$(systemctl is-enabled getty@tty1.service 2>/dev/null || true)"
  [[ -n "$getty_state" ]] || getty_state="unknown"

  local dm_mode="none" dm_state_content="" dm_unit dm_state dm_units=() dm_unit_states=() dm_list=()
  if [[ -L "$(dirname -- "$DM_STATE_FILE")" || -L "$DM_STATE_FILE" ]]; then
    dm_mode="symlink-ignored"
  elif [[ -f "$DM_STATE_FILE" && -r "$DM_STATE_FILE" ]]; then
    dm_state_content="$(cat -- "$DM_STATE_FILE")"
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

  local autologin_out
  autologin_out="$(env OVERRIDE_DIR="$AUTOLOGIN_DROPIN_DIR" LOGIN_FILE="$LOGIN_FILE" bash "$SCRIPT_DIR/enable-autologin.sh" --status 2>&1 || true)"

  # The install command that makes the saved choices again: the arguments --update reruns with
  # (read-only preview, no sudo), plus --autologin when this user's lightXDM autologin drop-in is
  # active and keyring unlock is off (install.sh refuses --autologin without --no-keyring),
  # --setup-shell <zsh|fish> when the shell hook state is managed, and --setup-gpg <backend>
  # (plus --gpg-ssh when ssh support is on) when the GPG block is lightXDM-managed.
  local reproduce_output="" reproduce_text="" reproduce_arg reproduce_line reproduce_no_keyring=0
  local reproduce_args=()
  if [[ "$choices_kind" == readable && -n "$de" ]] &&
    reproduce_output="$(
      (
        UPDATE_RESTORE_PAM="$pacnew_replaced"
        saved_install_args 1
      ) 2>/dev/null
    )" && [[ -n "$reproduce_output" ]]; then
    mapfile -t reproduce_args <<<"$reproduce_output"
    for reproduce_arg in "${reproduce_args[@]}"; do
      [[ "$reproduce_arg" == --no-keyring ]] && reproduce_no_keyring=1
    done
    if [[ $reproduce_no_keyring -eq 1 ]]; then
      while IFS= read -r reproduce_line || [[ -n "$reproduce_line" ]]; do
        if [[ "$reproduce_line" =~ ^enabled\ for\ ([^[:space:]]+)\ \((.*)\)$ && "${BASH_REMATCH[1]}" == "$real_user" ]]; then
          reproduce_args+=(--autologin)
          break
        fi
      done <<<"$autologin_out"
    fi
    if [[ "$SHELL_HOOK_STATUS_STATE" == "managed" && ( "$SHELL_HOOK_STATUS_KIND" == "zsh" || "$SHELL_HOOK_STATUS_KIND" == "fish" ) ]]; then
      reproduce_args+=(--setup-shell "$SHELL_HOOK_STATUS_KIND")
    fi
    if [[ "$GPG_SETUP_STATUS_STATE" == "managed" && -n "$GPG_SETUP_STATUS_BACKEND" ]]; then
      reproduce_args+=(--setup-gpg "$GPG_SETUP_STATUS_BACKEND")
      if [[ "$GPG_SETUP_STATUS_SSH" == "true" ]]; then
        reproduce_args+=(--gpg-ssh)
      fi
    fi
    printf -v reproduce_text ' %q' "${reproduce_args[@]}"
  fi

  if [[ $json_mode -eq 1 ]]; then
    local no_pkg_json="null" autostart_json="false" journal_json="false"
    local pacnew_json="false" pacnew_replaced_json="false"
    [[ "$no_packages" == 1 ]] && no_pkg_json="true"
    [[ "$no_packages" == 0 ]] && no_pkg_json="false"
    [[ $autostart_paused -eq 1 ]] && autostart_json="true"
    [[ $session_journal -eq 1 ]] && journal_json="true"
    # A skipped symlinked parent leaves both markers unknown, as the text says; a non-directory one holds neither.
    [[ -n "$config_skipped_at" ]] && autostart_json="null" journal_json="null"
    [[ $pacnew_waiting -eq 1 ]] && pacnew_json="true"
    [[ $pacnew_replaced -eq 1 ]] && pacnew_replaced_json="true"

    local auto_state="unknown" auto_user="" auto_file="" auto_line
    local auto_warnings=() auto_notes=()
    while IFS= read -r auto_line || [[ -n "$auto_line" ]]; do
      [[ -n "$auto_line" ]] || continue
      if [[ "$auto_line" =~ ^enabled\ for\ ([^[:space:]]+)\ \((.*)\)$ ]]; then
        auto_state="enabled"
        auto_user="${BASH_REMATCH[1]}"
        auto_file="${BASH_REMATCH[2]}"
      elif [[ "$auto_line" == disabled ]]; then
        auto_state="disabled"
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
    printf '  "install_choices": {\n'
    printf '    "file": %s,\n' "$(json_str "$choices_file")"
    printf '    "state": %s,\n' "$(json_str "$choices_kind")"
    printf '    "de": %s,\n' "$(json_str_or_null "$de")"
    printf '    "no_packages": %s,\n' "$no_pkg_json"
    if [[ ${#reproduce_args[@]} -gt 0 ]]; then
      printf '    "reproduce_args": ['
      local reproduce_idx
      for ((reproduce_idx = 0; reproduce_idx < ${#reproduce_args[@]}; reproduce_idx++)); do
        [[ $reproduce_idx -gt 0 ]] && printf ', '
        json_str "${reproduce_args[$reproduce_idx]}"
      done
      printf ']\n'
    else
      printf '    "reproduce_args": null\n'
    fi
    printf '  },\n'

    printf '  "session_template": {\n'
    printf '    "de": %s,\n' "$(json_str_or_null "$de")"
    printf '    "source": %s,\n' "$(json_str_or_null "$template_source")"
    printf '    "path": %s,\n' "$(json_str_or_null "$template")"
    printf '    "dotfile": %s\n' "$(json_str_or_null "$session_dotfile")"
    printf '  },\n'

    printf '  "tty1": {\n'
    printf '    "launcher_type": %s,\n' "$(json_str "$launcher_type")"
    printf '    "launcher_path": %s,\n' "$(json_str_or_null "$launcher_path")"
    printf '    "autostart_paused": %s,\n' "$autostart_json"
    printf '    "session_journal": %s,\n' "$journal_json"
    printf '    "recent_launch_attempts_30s": %d\n' "$recent_count"
    printf '  },\n'

    printf '  "shell_hook": {\n'
    printf '    "login_shell": %s,\n' "$(json_str_or_null "$SHELL_HOOK_STATUS_LOGIN_SHELL")"
    printf '    "kind": %s,\n' "$(json_str "$SHELL_HOOK_STATUS_KIND")"
    printf '    "path": %s,\n' "$(json_str_or_null "$SHELL_HOOK_STATUS_PATH")"
    printf '    "display_path": %s,\n' "$(json_str_or_null "$SHELL_HOOK_STATUS_DISPLAY")"
    printf '    "state": %s\n' "$(json_str "$SHELL_HOOK_STATUS_STATE")"
    printf '  },\n'

    printf '  "dotfiles": [\n'
    local idx DOTFILE_STATUS_STATE="" DOTFILE_STATUS_SYMLINK_TARGET="" DOTFILE_STATUS_PENDING_UPDATE="" DOTFILE_STATUS_BACKUP=""
    for ((idx = 0; idx < ${#dotfile_targets[@]}; idx++)); do
      inspect_dotfile_status "${dotfile_targets[$idx]}" "${dotfile_sources[$idx]}"
      [[ $idx -gt 0 ]] && printf ',\n'
      printf '    {\n'
      printf '      "path": %s,\n' "$(json_str "${dotfile_targets[$idx]}")"
      printf '      "state": %s,\n' "$(json_str "$DOTFILE_STATUS_STATE")"
      printf '      "symlink_target": %s,\n' "$(json_str_or_null "$DOTFILE_STATUS_SYMLINK_TARGET")"
      printf '      "pending_update": %s,\n' "$(json_str_or_null "$DOTFILE_STATUS_PENDING_UPDATE")"
      printf '      "backup": %s\n' "$(json_str_or_null "$DOTFILE_STATUS_BACKUP")"
      printf '    }'
    done
    printf '\n  ],\n'

    printf '  "pam": {\n'
    printf '    "login_file": %s,\n' "$(json_str "$LOGIN_FILE")"
    printf '    "keyring_record_file": %s,\n' "$(json_str "$PAM_KEYRING_STATE")"
    printf '    "keyring_record": %s,\n' "$(json_str "$pam_record_kind")"
    if [[ "$pam_record_kind" == invalid ]]; then
      printf '    "keyring_record_raw": %s,\n' "$(json_str "$pam_record_raw")"
    else
      printf '    "keyring_record_raw": null,\n'
    fi
    printf '    "keyring_status": %s,\n' "$(json_str "$keyring_status_id")"
    printf '    "gnome_session_type_file": %s,\n' "$(json_str "$GNOME_SESSION_TYPE_DEST")"
    printf '    "gnome_session_type": %s,\n' "$(json_str "$gnome_status_id")"
    printf '    "pacnew_waiting": %s,\n' "$pacnew_json"
    printf '    "pacnew_package_replaced": %s\n' "$pacnew_replaced_json"
    printf '  },\n'

    printf '  "getty_tty1_state": %s,\n' "$(json_str "$getty_state")"

    printf '  "disabled_display_managers": {\n'
    printf '    "state_file": %s,\n' "$(json_str "$DM_STATE_FILE")"
    printf '    "state": %s,\n' "$(json_str "$dm_mode")"
    printf '    "units": ['
    for ((idx = 0; idx < ${#dm_units[@]}; idx++)); do
      [[ $idx -gt 0 ]] && printf ', '
      printf '{"unit": %s, "state": %s}' "$(json_str "${dm_units[$idx]}")" "$(json_str "${dm_unit_states[$idx]}")"
    done
    printf ']\n'
    printf '  },\n'

    printf '  "autologin": {\n'
    printf '    "state": %s,\n' "$(json_str "$auto_state")"
    printf '    "user": %s,\n' "$(json_str_or_null "$auto_user")"
    printf '    "file": %s,\n' "$(json_str_or_null "$auto_file")"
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

    printf '  "gpg_setup": {\n'
    printf '    "path": %s,\n' "$(json_str_or_null "$GPG_SETUP_STATUS_PATH")"
    printf '    "display_path": %s,\n' "$(json_str_or_null "$GPG_SETUP_STATUS_DISPLAY")"
    printf '    "state": %s,\n' "$(json_str "$GPG_SETUP_STATUS_STATE")"
    printf '    "pinentry_program": %s,\n' "$(json_str_or_null "$GPG_SETUP_STATUS_PINENTRY")"
    printf '    "pinentry_executable": %s,\n' "$GPG_SETUP_STATUS_PINENTRY_OK"
    printf '    "ssh_support": %s\n' "$GPG_SETUP_STATUS_SSH"
    printf '  }\n'
    printf '}\n'
    return 0
  fi

  printf 'Install choices: %s (%s)\n' "$choices_state" "$choices_file"
  [[ -z "$reproduce_text" ]] || printf 'Reproduce with: bash install.sh%s\n' "$reproduce_text"
  [[ -z "$de" ]] || printf 'Session template: %s\n' "$template_text"
  printf 'TTY1 launcher: %s\n' "$launcher"
  if [[ $autostart_paused -eq 1 ]]; then
    printf 'TTY1 auto-start: paused (%s exists)\n' "$HOME/.config/lightxdm/no-autostart"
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
  if ((recent_count > 0)); then
    printf 'Recent TTY1 launch attempts (30s): %s\n' "$recent_count"
  fi
  printf 'Login shell: %s\n' "$SHELL_HOOK_STATUS_TEXT"
  printf 'GPG agent setup: %s\n' "$GPG_SETUP_STATUS_TEXT"
  printf 'Dotfiles:\n'
  local idx
  for ((idx = 0; idx < ${#dotfile_targets[@]}; idx++)); do
    dotfile_status_line "${dotfile_targets[$idx]}" "${dotfile_sources[$idx]}"
  done
  printf 'PAM keyring record: %s (%s)\n' "$pam_record_state" "$PAM_KEYRING_STATE"
  printf 'PAM keyring (%s): %s\n' "$LOGIN_FILE" "$keyring_status"
  printf 'PAM GNOME session type: %s\n' "$gnome_status"
  if [[ $pacnew_waiting -eq 1 || $pacnew_replaced -eq 1 ]]; then
    # Name lightxdm-update only where the AUR package installed it; a git clone runs install.sh --update.
    local pacnew_update_cmd
    if command -v lightxdm-update >/dev/null 2>&1; then
      pacnew_update_cmd="lightxdm-update"
    else
      pacnew_update_cmd="$(script_cmd install.sh) --update"
    fi
    if [[ $pacnew_waiting -eq 1 && $pacnew_replaced -eq 1 ]]; then
      printf 'PAM pacnew: %s.pacnew waiting; %s looks package-replaced (run %s)\n' "$LOGIN_FILE" "$LOGIN_FILE" "$pacnew_update_cmd"
    elif [[ $pacnew_replaced -eq 1 ]]; then
      printf 'PAM pacnew: %s looks package-replaced (run %s)\n' "$LOGIN_FILE" "$pacnew_update_cmd"
    else
      printf 'PAM pacnew: %s.pacnew waiting (run %s after merging if needed)\n' "$LOGIN_FILE" "$pacnew_update_cmd"
    fi
  fi
  if [[ "$getty_state" == masked ]]; then
    printf 'getty@tty1.service: masked (unmask with: sudo systemctl unmask getty@tty1.service)\n'
  else
    printf 'getty@tty1.service: %s\n' "$getty_state"
  fi
  case "$dm_mode" in
    symlink-ignored) printf 'Disabled display managers: symlink ignored (%s)\n' "$DM_STATE_FILE" ;;
    recorded) printf 'Disabled display managers: %s\n' "${dm_list[*]}" ;;
    unknown-needs-root) printf 'Disabled display managers: unknown (needs root)\n' ;;
    none) printf 'Disabled display managers: none recorded\n' ;;
  esac
  if [[ -n "$autologin_out" ]]; then
    printf 'TTY1 autologin: %s\n' "${autologin_out//$'\n'/$'\n  '}"
  else
    printf 'TTY1 autologin: unknown\n'
  fi
}

# Emit enabled display manager ids checked via systemctl (one per line).
detect_enabled_dms() {
  local dm dm_unit unit_files="" enabled_dms=()
  unit_files="$(systemctl list-unit-files 2>/dev/null || true)"
  for dm in "${DM_LIST[@]}"; do
    if [[ -n "$unit_files" ]] && grep -E -- "^[[:space:]]*${dm}\.service([[:space:]]|$)" <<<"$unit_files" >/dev/null; then
      if [[ "$(systemctl is-enabled "${dm}.service" 2>/dev/null || true)" == "enabled" ]]; then
        enabled_dms+=("$dm")
      fi
    fi
  done
  if [[ -L "$DISPLAY_MANAGER_LINK" ]] && dm_unit="$(readlink -f "$DISPLAY_MANAGER_LINK" 2>/dev/null || true)"; then
    dm_unit="${dm_unit##*/}"
    dm="${dm_unit%.service}"
    if [[ -n "$dm_unit" && " ${enabled_dms[*]} " != *" $dm "* ]] && [[ "$(systemctl is-enabled "$dm_unit" 2>/dev/null || true)" == "enabled" ]]; then
      enabled_dms+=("$dm")
    fi
  fi
  if [[ " ${enabled_dms[*]} " != *" ly@tty1 "* ]] && [[ "$(systemctl is-enabled ly@tty1.service 2>/dev/null || true)" == "enabled" ]]; then
    enabled_dms+=("ly@tty1")
  fi
  if [[ ${#enabled_dms[@]} -gt 0 ]]; then
    printf '%s\n' "${enabled_dms[@]}"
  fi
}

# Normalize an absolute directory path without resolving symlinks; return 1 if relative or containing '..'.
_normalize_abs_dir_path() {
  local raw="$1" seg out=""
  local -a segs=()
  [[ "$raw" == /* ]] || return 1
  IFS=/ read -r -a segs <<<"$raw"
  for seg in "${segs[@]}"; do
    [[ -n "$seg" && "$seg" != "." ]] || continue
    [[ "$seg" != ".." ]] || return 1
    out+="/$seg"
  done
  [[ -n "$out" ]] || out="/"
  printf '%s\n' "$out"
}

# Resolve HOME-relative path for an env override ($1=val, $2=var name, $3=default rel, $4=file rel, $5=strict 0|1).
_resolve_env_shell_hook_relpath() {
  local env_val="$1" env_name="$2" default_rel="$3" file_rel="$4" strict="${5:-0}"
  local home norm_env base_rel
  if [[ -z "$env_val" || "$env_val" != /* ]]; then
    printf '%s\n' "$default_rel"
    return 0
  fi
  if [[ -z "${HOME:-}" ]]; then
    [[ $strict -eq 1 ]] && log "HOME is unset; cannot validate $env_name."
    return 1
  fi
  if ! home="$(_normalize_abs_dir_path "$HOME")"; then
    [[ $strict -eq 1 ]] && log "Refusing unsafe HOME path: $HOME"
    return 1
  fi
  if ! norm_env="$(_normalize_abs_dir_path "$env_val")"; then
    [[ $strict -eq 1 ]] && log "Refusing unsafe $env_name path ($env_val): '..' segments are not allowed."
    return 1
  fi
  if [[ "$norm_env" == "$home" ]]; then
    base_rel=""
  elif [[ "$home" == "/" ]]; then
    base_rel="${norm_env#/}"
  elif [[ "$norm_env" == "$home/"* ]]; then
    base_rel="${norm_env#"$home"/}"
  else
    [[ $strict -eq 1 ]] && log "Refusing $env_name outside HOME ($home): $env_val"
    return 1
  fi
  if [[ -n "$base_rel" ]]; then
    printf '%s/%s\n' "$base_rel" "$file_rel"
  else
    printf '%s\n' "$file_rel"
  fi
}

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

shell_hook_record_file() {
  user_state_file installed-shell-hooks
}

record_shell_hook() {
  local rel="$1" file dir line tmp="" parent_rc=0 LC_ALL=C
  local -a lines=() kept=()
  file="$(shell_hook_record_file)"
  dir="${file%/*}"
  # Even a default or already recorded hook writes its launch counter under this root.
  remember_state_home "$dir"
  [[ "$rel" != ".zprofile" && "$rel" != ".config/fish/config.fish" ]] || return 0
  state_path_is_safe "$file" || parent_rc=$?
  if [[ $parent_rc -eq 1 ]]; then
    log "WARNING: Refusing symlinked state directory for shell hook record: $dir"
    return 0
  elif [[ $parent_rc -eq 2 ]]; then
    log "WARNING: Refusing non-directory state path for shell hook record: $dir"
    return 0
  fi
  read_record_lines "$file" lines || return 1
  for line in "${lines[@]}"; do
    [[ -n "$line" ]] || continue
    [[ "$line" != "$rel" ]] || return 0
    kept+=("$line")
  done
  if ! { mkdir -p -- "$dir" && state_path_is_safe "$file" &&
    tmp="$(mktemp "$dir/.installed-shell-hooks.XXXXXX")" &&
    { if [[ ${#kept[@]} -gt 0 ]]; then printf '%s\n' "${kept[@]}" "$rel"; else printf '%s\n' "$rel"; fi; } >"$tmp" &&
    chmod 644 -- "$tmp" && mv -Tf -- "$tmp" "$file"; } 2>/dev/null; then
    [[ -z "$tmp" ]] || rm -f -- "$tmp" 2>/dev/null || true
    return 1
  fi
}

record_shell_hook_or_warn() {
  record_shell_hook "$1" || log "WARNING: Could not save custom shell hook path in $(shell_hook_record_file)."
}

unrecord_shell_hooks() {
  local file dir line drop_rel match=0 changed=0 tmp="" parent_rc=0 LC_ALL=C
  local -a kept=()
  [[ $# -gt 0 ]] || return 0
  file="$(shell_hook_record_file)"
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

# Collect ready non-builtin custom .desktop sessions into _CUSTOM_SESSION_{ENTRIES,TYPES,NAMES,LABELS}.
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
        desktop_session_missing_reason "$s_type" "$s_tmpl" "$s_entry" || continue
        s_label="${SESSION_ENTRY_NAME:-${s_entry##*/}}"
        _CUSTOM_SESSION_ENTRIES+=("$s_entry")
        _CUSTOM_SESSION_TYPES+=("$s_type")
        _CUSTOM_SESSION_NAMES+=("$s_label")
        _CUSTOM_SESSION_LABELS+=("$s_label ($s_entry)")
      fi
    done
  done
}

# Read the first configured layout from source $1 into $2. An unavailable or disabled source leaves it empty.
# shellcheck disable=SC2034  # parsed_layout is a nameref to the caller's variable.
read_desktop_keyboard_layout() {
  local -n parsed_layout="$2"
  local kb_line
  parsed_layout=""
  case "$1" in
    X11)
      local x11_file="${X11_KEYBOARD_CONF:-/etc/X11/xorg.conf.d/00-keyboard.conf}"
      [[ -f "$x11_file" && -r "$x11_file" ]] || return 0
      while IFS= read -r kb_line || [[ -n "$kb_line" ]]; do
        [[ "$kb_line" =~ ^[[:space:]]*Option[[:space:]]+\"XkbLayout\"[[:space:]]+\"([^\",]+) ]] && parsed_layout="${BASH_REMATCH[1]}"
      done <"$x11_file"
      ;;
    Plasma)
      local kxkb_file="${KXKB_CONF:-${XDG_CONFIG_HOME:-$HOME/.config}/kxkbrc}"
      [[ -f "$kxkb_file" && -r "$kxkb_file" ]] || return 0
      local in_layout=0 kxkb_layout="" kxkb_use=""
      while IFS= read -r kb_line || [[ -n "$kb_line" ]]; do
        kb_line="${kb_line%$'\r'}"
        case "$kb_line" in
          "[Layout]"* | "[layout]"*) in_layout=1 ;;
          "["*"]"*) in_layout=0 ;;
          "LayoutList="* | "LayoutList ="* | "layoutlist="* | "layoutlist ="*)
            if [[ $in_layout -eq 1 ]]; then
              kxkb_layout="${kb_line#*=}"
              kxkb_layout="${kxkb_layout%%,*}"
              kxkb_layout="${kxkb_layout#"${kxkb_layout%%[![:space:]]*}"}"
              kxkb_layout="${kxkb_layout%"${kxkb_layout##*[![:space:]]}"}"
            fi
            ;;
          "Use="* | "Use ="* | "use="* | "use ="*)
            if [[ $in_layout -eq 1 ]]; then
              kxkb_use="${kb_line#*=}"
              kxkb_use="${kxkb_use#"${kxkb_use%%[![:space:]]*}"}"
              kxkb_use="${kxkb_use%"${kxkb_use##*[![:space:]]}"}"
            fi
            ;;
        esac
      done <"$kxkb_file"
      case "$kxkb_use" in
        false | False | FALSE) ;;
        *) parsed_layout="$kxkb_layout" ;;
      esac
      ;;
    GNOME | Cinnamon | MATE)
      # gsettings as root would read root's dconf, or leave root-owned dconf files in a preserved $HOME.
      local gsettings_bin="${GSETTINGS_BIN:-gsettings}" gs_schema gs_key=sources gs_out
      local gs_re="\\('xkb',[[:space:]]*'([^'+]+)"
      [[ $EUID -ne 0 ]] && command -v "$gsettings_bin" >/dev/null 2>&1 || return 0
      case "$1" in
        GNOME) gs_schema=org.gnome.desktop.input-sources ;;
        Cinnamon) gs_schema=org.cinnamon.desktop.input-sources ;;
        MATE)
          gs_schema=org.mate.peripherals-keyboard-xkb.kbd
          gs_key=layouts
          gs_re="\\[[[:space:]]*'([^'+[:space:],\\\\]+)"
          ;;
      esac
      gs_out="$("$gsettings_bin" get "$gs_schema" "$gs_key" 2>/dev/null)" || return 0
      [[ "$gs_out" =~ $gs_re ]] && parsed_layout="${BASH_REMATCH[1]}"
      ;;
    XFCE)
      local xfce_file="${XFCE_KEYBOARD_CONF:-${XDG_CONFIG_HOME:-$HOME/.config}/xfce4/xfconf/xfce-perchannel-xml/keyboard-layout.xml}"
      [[ -f "$xfce_file" && -r "$xfce_file" ]] || return 0
      local xfce_layout="" xfce_disable=0 xfce_re='name="XkbLayout"[^>]*value="([^",]*)'
      while IFS= read -r kb_line || [[ -n "$kb_line" ]]; do
        kb_line="${kb_line%$'\r'}"
        [[ "$kb_line" == *'name="XkbDisable"'* && "$kb_line" == *'value="true"'* ]] && xfce_disable=1
        if [[ "$kb_line" =~ $xfce_re ]]; then
          xfce_layout="${BASH_REMATCH[1]}"
          xfce_layout="${xfce_layout#"${xfce_layout%%[![:space:]]*}"}"
          xfce_layout="${xfce_layout%"${xfce_layout##*[![:space:]]}"}"
        fi
      done <"$xfce_file"
      [[ $xfce_disable -eq 0 ]] && parsed_layout="$xfce_layout"
      ;;
    LXQt)
      local lxqt_file="${LXQT_KEYBOARD_CONF:-${XDG_CONFIG_HOME:-$HOME/.config}/lxqt/session.conf}"
      [[ -f "$lxqt_file" && -r "$lxqt_file" ]] || return 0
      local in_keyboard=0 lxqt_layout=""
      while IFS= read -r kb_line || [[ -n "$kb_line" ]]; do
        kb_line="${kb_line%$'\r'}"
        kb_line="${kb_line#"${kb_line%%[![:space:]]*}"}"
        case "$kb_line" in
          "[Keyboard]"* | "[keyboard]"*) in_keyboard=1 ;;
          "["*"]"*) in_keyboard=0 ;;
          "layout="* | "layout ="* | "Layout="* | "Layout ="*)
            if [[ $in_keyboard -eq 1 ]]; then
              lxqt_layout="${kb_line#*=}"
              lxqt_layout="${lxqt_layout#"${lxqt_layout%%[![:space:]\"\']*}"}"
              lxqt_layout="${lxqt_layout%%,*}"
              lxqt_layout="${lxqt_layout%"${lxqt_layout##*[![:space:]\"\']}"}"
            fi
            ;;
        esac
      done <"$lxqt_file"
      parsed_layout="$lxqt_layout"
      ;;
    Sway)
      local sway_file="${SWAY_CONF:-${XDG_CONFIG_HOME:-$HOME/.config}/sway/config}"
      [[ -f "$sway_file" && -r "$sway_file" ]] || return 0
      local in_input=0 sway_val=""
      local sway_inline_re="^input[[:space:]]+(\"[^\"]+\"|'[^']+'|[^[:space:]\\{]+)([[:space:]]+|[[:space:]]*\\{[[:space:]]*)xkb_layout[[:space:]]+(.+)$"
      local sway_block_re="^input[[:space:]]+(\"[^\"]+\"|'[^']+'|[^[:space:]\\{]+)[[:space:]]*\\{(.*)$"
      local sway_key_re="^xkb_layout[[:space:]]+(.+)$"
      while IFS= read -r kb_line || [[ -n "$kb_line" ]]; do
        kb_line="${kb_line%$'\r'}"
        kb_line="${kb_line%%#*}"
        kb_line="${kb_line#"${kb_line%%[![:space:]]*}"}"
        kb_line="${kb_line%"${kb_line##*[![:space:]]}"}"
        [[ -n "$kb_line" ]] || continue
        sway_val=""
        if [[ "$kb_line" =~ $sway_inline_re ]]; then
          sway_val="${BASH_REMATCH[3]}"
        elif [[ $in_input -eq 0 && "$kb_line" =~ $sway_block_re ]]; then
          in_input=1
          kb_line="${BASH_REMATCH[2]}"
          kb_line="${kb_line#"${kb_line%%[![:space:]]*}"}"
          [[ "$kb_line" =~ $sway_key_re ]] && sway_val="${BASH_REMATCH[1]}"
        elif [[ $in_input -eq 1 && "$kb_line" =~ $sway_key_re ]]; then
          sway_val="${BASH_REMATCH[1]}"
        fi
        if [[ -n "$sway_val" ]]; then
          sway_val="${sway_val%%\}*}"
          sway_val="${sway_val#"${sway_val%%[![:space:]\"\']*}"}"
          sway_val="${sway_val%%,*}"
          sway_val="${sway_val%"${sway_val##*[![:space:]\"\']}"}"
          sway_val="${sway_val%%[[:space:]]*}"
          # A $variable layout (set $kbl de) is not resolved: skip it rather than name it.
          [[ "$sway_val" != \$* ]] || sway_val=""
          if [[ -n "$sway_val" ]]; then
            parsed_layout="$sway_val"
            break
          fi
        fi
        [[ $in_input -eq 1 && "$kb_line" == *"}"* ]] && in_input=0
      done <"$sway_file"
      ;;
    Hyprland)
      local hypr_file="${HYPRLAND_CONF:-${XDG_CONFIG_HOME:-$HOME/.config}/hypr/hyprland.conf}"
      [[ -f "$hypr_file" && -r "$hypr_file" ]] || return 0
      local in_input=0 hypr_val=""
      local hypr_block_re="^input[[:space:]]*\\{(.*)$"
      local hypr_key_re="^kb_layout[[:space:]]*=(.*)$"
      while IFS= read -r kb_line || [[ -n "$kb_line" ]]; do
        kb_line="${kb_line%$'\r'}"
        kb_line="${kb_line%%#*}"
        kb_line="${kb_line#"${kb_line%%[![:space:]]*}"}"
        kb_line="${kb_line%"${kb_line##*[![:space:]]}"}"
        [[ -n "$kb_line" ]] || continue
        if [[ $in_input -eq 0 ]]; then
          if [[ "$kb_line" =~ $hypr_block_re ]]; then
            in_input=1
            kb_line="${BASH_REMATCH[1]}"
            kb_line="${kb_line#"${kb_line%%[![:space:]]*}"}"
          else
            continue
          fi
        elif [[ "$kb_line" == *"{"* ]]; then
          in_input=$((in_input + 1))
        fi
        if [[ $in_input -eq 1 && "$kb_line" =~ $hypr_key_re ]]; then
          hypr_val="${BASH_REMATCH[1]}"
          hypr_val="${hypr_val%%\}*}"
          hypr_val="${hypr_val#"${hypr_val%%[![:space:]\"\']*}"}"
          hypr_val="${hypr_val%%,*}"
          hypr_val="${hypr_val%"${hypr_val##*[![:space:]\"\']}"}"
          hypr_val="${hypr_val%%[[:space:]]*}"
          # A $variable layout ($kbl = de) is not resolved: skip it rather than name it.
          [[ "$hypr_val" != \$* ]] || hypr_val=""
          if [[ -n "$hypr_val" ]]; then
            parsed_layout="$hypr_val"
            break
          fi
        fi
        if [[ "$kb_line" == *"}"* ]]; then
          in_input=$((in_input - 1))
          ((in_input < 0)) && in_input=0
        fi
      done <"$hypr_file"
      ;;
  esac
  return 0
}

# Compare the TTY1 keymap with the target desktop ($2, optional session type $3).
# Set $1 (or print) a warning on a mismatch or conflicting sources for an unknown target.
check_console_keymap() {
  local target_de="${2:-}" sources=()
  case "$target_de" in
    "") sources=(X11 Plasma GNOME Cinnamon MATE XFCE LXQt Sway Hyprland) ;;
    plasma) sources=(Plasma) ;;
    gnome | budgie) sources=(GNOME) ;;
    sway) sources=(Sway) ;;
    hyprland) sources=(Hyprland) ;;
    cinnamon) sources=(Cinnamon X11) ;;
    mate) sources=(MATE X11) ;;
    xfce) sources=(XFCE X11) ;;
    lxqt) sources=(LXQt X11) ;;
    *)
      if [[ "${3:-}" == x11 ]] || { [[ -z "${3:-}" ]] && is_x11_target "$target_de"; }; then
        sources=(X11)
      fi
      ;;
  esac

  local source layout desktop_layout="" details="" conflict=0
  for source in "${sources[@]}"; do
    read_desktop_keyboard_layout "$source" layout
    [[ -n "$layout" ]] || continue
    [[ -z "$desktop_layout" || "$desktop_layout" == "$layout" ]] || conflict=1
    desktop_layout="$layout"
    [[ -z "$target_de" ]] || break
    details+="${details:+, }$source '$layout'"
  done
  [[ -n "$desktop_layout" ]] || return 0

  local km_msg=""
  if [[ $conflict -eq 1 ]]; then
    km_msg="desktop keyboard layouts disagree ($details) — confirm the intended desktop layout"
  else
    local vconsole_file="${VCONSOLE_CONF:-/etc/vconsole.conf}" effective_keymap=us kb_line
    if [[ -f "$vconsole_file" && -r "$vconsole_file" ]]; then
      while IFS= read -r kb_line || [[ -n "$kb_line" ]]; do
        [[ "$kb_line" =~ ^[[:space:]]*KEYMAP=[\"\']?([^\"\'[:space:]#]+) ]] && effective_keymap="${BASH_REMATCH[1]}"
      done <"$vconsole_file"
    fi
    # Console keymaps extend layout names (trq for tr) or use a name from systemd's kbd-model-map (uk for gb).
    [[ "$effective_keymap" != "$desktop_layout"* ]] || return 0
    local suggest_keymap="$desktop_layout" km_console km_layouts _
    if [[ -r "${KBD_MODEL_MAP:-/usr/share/systemd/kbd-model-map}" ]]; then
      while read -r km_console km_layouts _; do
        [[ -n "$km_console" && "$km_console" != "#"* && "${km_layouts%%,*}" == "$desktop_layout" ]] || continue
        [[ "$km_console" != "$effective_keymap" ]] || return 0
        [[ "$suggest_keymap" != "$desktop_layout" ]] || suggest_keymap="$km_console"
      done <"${KBD_MODEL_MAP:-/usr/share/systemd/kbd-model-map}"
    fi
    # Without --no-convert, set-keymap also rewrites the X11 keyboard config from kbd-model-map.
    printf -v km_msg "console keymap '%s' differs from desktop layout '%s' — fix with: sudo localectl --no-convert set-keymap %s" \
      "$effective_keymap" "$desktop_layout" "$suggest_keymap"
  fi
  if [[ -n "${1:-}" ]]; then
    printf -v "$1" '%s' "$km_msg"
  else
    printf '%s\n' "$km_msg"
  fi
  return 1
}

# Check if LANG in /etc/locale.conf is generated in `locale -a`.
# Sets $1 (or prints) the missing locale and returns 1 when not generated; returns 0 when valid, C/POSIX, or absent.
check_system_locale() {
  local LC_ALL=C
  local locale_conf="${LOCALE_CONF:-/etc/locale.conf}"
  [[ -f "$locale_conf" && -r "$locale_conf" ]] || return 0

  local lang="" line
  while IFS= read -r line || [[ -n "$line" ]]; do
    [[ "$line" =~ ^[[:space:]]*LANG=[\"\']?([^\"\'[:space:]#;]+) ]] && lang="${BASH_REMATCH[1]}"
  done <"$locale_conf"

  [[ -z "$lang" ]] && return 0
  local target="${lang,,}"
  target="${target//-/}"
  target="${target//[[:space:]]/}"
  case "$target" in
    c | posix | c.utf8 | posix.utf8) return 0 ;;
  esac

  command -v locale >/dev/null 2>&1 || return 0

  local loc
  while IFS= read -r loc || [[ -n "$loc" ]]; do
    loc="${loc,,}"
    loc="${loc//-/}"
    loc="${loc//[[:space:]]/}"
    [[ "$loc" == "$target" ]] && return 0
  done < <(locale -a 2>/dev/null || true)

  if [[ -n "${1:-}" ]]; then
    printf -v "$1" '%s' "$lang"
  else
    printf '%s\n' "$lang"
  fi
  return 1
}

# Return 0 when $1 is a Wayland target: built-in plasma/gnome/budgie or a custom id with a .wayland-session template.
is_wayland_target() {
  local target="${1:-}"
  [[ -n "$target" ]] || return 1
  case "$target" in
    plasma | gnome | budgie) return 0 ;;
  esac
  is_builtin_de_id "$target" && return 1
  local tmpl=""
  if tmpl="$(xinitrc_template "$target" 2>/dev/null)"; then
    if [[ "${tmpl##*/}" == .wayland-session-* ]]; then
      return 0
    fi
  fi
  return 1
}

# Resolve whether a Wayland target is active:
# 1) $1 (existing_de) when non-empty
# 2) any candidate in "$@" (e.g. detected_des)
# 3) an existing ~/.config/lightxdm/.wayland-session-* template when no candidates are provided
resolve_wayland_target() {
  local existing="$1"
  shift || true
  if [[ -n "$existing" ]]; then
    is_wayland_target "$existing" && return 0
    return 1
  fi
  local cand
  for cand in "$@"; do
    is_wayland_target "$cand" && return 0
  done
  if [[ $# -eq 0 ]]; then
    local tmpl_file
    for tmpl_file in "$HOME/.config/lightxdm"/.wayland-session-*; do
      [[ -f "$tmpl_file" ]] && return 0
    done
  fi
  return 1
}

# Return 0 when $1 is an X11 target: built-in xfce/lxqt/lxde/mate/cinnamon/i3 or a custom id with an .xinitrc template.
is_x11_target() {
  local target="${1:-}"
  [[ -n "$target" ]] || return 1
  case "$target" in
    plasma | gnome | budgie) return 1 ;;
  esac
  is_builtin_de_id "$target" && return 0
  local tmpl=""
  if tmpl="$(xinitrc_template "$target" 2>/dev/null)"; then
    if [[ "${tmpl##*/}" == .xinitrc-* ]]; then
      return 0
    fi
  fi
  return 1
}

# Resolve whether an X11 target is active:
# 1) $1 (existing_de) when non-empty
# 2) any candidate in "$@" (e.g. detected_des)
# 3) an existing ~/.config/lightxdm/.xinitrc-* template when no candidates are provided
resolve_x11_target() {
  local existing="$1"
  shift || true
  if [[ -n "$existing" ]]; then
    is_x11_target "$existing" && return 0
    return 1
  fi
  local cand
  for cand in "$@"; do
    is_x11_target "$cand" && return 0
  done
  if [[ $# -eq 0 ]]; then
    local tmpl_file
    for tmpl_file in "$HOME/.config/lightxdm"/.xinitrc-*; do
      [[ -f "$tmpl_file" ]] && return 0
    done
  fi
  return 1
}

# True when light-locker's note applies to target $1: an X11 target other than Cinnamon, whose cinnamon-screensaver (a
# dependency of the cinnamon package) locks without a display manager.
light_locker_target() { [[ ${1:-} != cinnamon ]] && is_x11_target "${1:-}"; }

# light-locker locks the screen only under LightDM (it exits at session start without LightDM's XDG_SESSION_PATH), and
# XFCE's lock action falls back to it; a lock command set in XFCE's session settings (/general/LockCommand) runs alone,
# so one that runs light-locker keeps the lock broken even with xfce4-screensaver installed. For a light_locker_target,
# write the note naming a locker that works without a display manager to $1 when light-locker is installed; return 1
# when it is not. Wayland desktops use their own lockers.
light_locker_note() {
  command -v "${LIGHT_LOCKER_BIN:-light-locker}" >/dev/null 2>&1 || return 1
  printf -v "$1" 'light-locker locks the screen only under LightDM, which the TTY1 login replaces; use a locker that works without a display manager: xfce4-screensaver on XFCE (and clear an XFCE lock command that runs light-locker: xfconf-query -c xfce4-session -p /general/LockCommand -r), mate-screensaver on MATE, xscreensaver elsewhere (see %s)' \
    "$(doc_path installation.md)"
}

# Check whether the running kernel's module directory exists in /usr/lib/modules.
# Sets $1 (or prints) the warning message and returns 1 when missing; returns 0 when present.
check_kernel_modules() {
  command -v uname >/dev/null 2>&1 || return 0
  local kver=""
  kver="$(uname -r 2>/dev/null || true)"
  [[ -n "$kver" ]] || return 0

  local modules_dir="${KERNEL_MODULES_DIR:-/usr/lib/modules}"
  [[ -d "$modules_dir/$kver" ]] && return 0

  local has_any_kdir=0 kdir=""
  for kdir in "$modules_dir"/*/; do
    if [[ -d "$kdir" ]]; then
      has_any_kdir=1
      break
    fi
  done
  [[ $has_any_kdir -eq 1 ]] || return 0

  local mod_msg=""
  printf -v mod_msg 'running kernel %s has no modules in %s (kernel updated without a reboot) — reboot before starting the desktop' \
    "$kver" "$modules_dir"
  if [[ -n "${1:-}" ]]; then
    printf -v "$1" '%s' "$mod_msg"
  else
    printf '%s\n' "$mod_msg"
  fi
  return 1
}

# Check whether nvidia_drm modesetting is off: reads N or 0 from parameter file.
# Returns 0 when modeset parameter file exists and reads N or 0; 1 otherwise.
nvidia_drm_modeset_is_off() {
  local modeset_file="${NVIDIA_DRM_MODESET:-/sys/module/nvidia_drm/parameters/modeset}"
  [[ -f "$modeset_file" && -r "$modeset_file" ]] || return 1

  local val=""
  read -r val <"$modeset_file" || true
  case "$val" in
    N | n | 0) return 0 ;;
  esac
  return 1
}

# XAUTHORITY_FILE overrides the path X clients select from XAUTHORITY and HOME.
resolve_xauthority_file() {
  printf -v "$1" '%s' "${XAUTHORITY_FILE:-${XAUTHORITY:-$HOME/.Xauthority}}"
}

# Return 0 when $1 is owned by the current effective user.
xauthority_file_is_owned() {
  [[ -O "$1" ]]
}

xauthority_permissions_ok() {
  # Follow a link for inspection. The last two octal digits cover all group and other access.
  [[ -r "$1" && -w "$1" && "$(stat -Lc %a -- "$1" 2>/dev/null)" == *00 ]]
}

xauthority_can_chown() {
  [[ "$1" == "$HOME/.Xauthority" && -f "$1" && ! -L "$1" ]]
}

xauthority_lock_stat() {
  if [[ -e "$1" || -L "$1" ]]; then
    LC_ALL=C stat -c '%F|%d:%i:%w:%y|%Y|%Z:%z' -- "$1" 2>/dev/null || printf 'unknown\n'
  fi
}

# Inspect both names without acquiring the lock (even a read-only xauth command can remove locks).
# xauth expires the create file by ctime after ten minutes. A recent change to either name
# defers the whole repair. Keep the device, inode and timestamps for the check at cleanup.
inspect_xauthority_locks() {
  local file="$1" lock attrs kind mtime changed ctime note
  XAUTH_LOCK_STAMPS=() XAUTH_LOCK_ADVICE="" XAUTH_LOCK_BUSY=0 XAUTH_STALE_LOCKS=()
  for lock in "${file}-c" "${file}-l"; do
    attrs="$(xauthority_lock_stat "$lock")"
    XAUTH_LOCK_STAMPS+=("$attrs")
    [[ -n "$attrs" ]] || continue
    IFS='|' read -r kind _ mtime changed <<<"$attrs"
    ctime="${changed%%:*}"
    case "$kind" in
      'regular file' | 'regular empty file')
        if [[ "$mtime" =~ ^[0-9]+$ && "$ctime" =~ ^[0-9]+$ ]] &&
          (( EPOCHSECONDS - mtime > 600 && EPOCHSECONDS - ctime > 600 )); then
          XAUTH_STALE_LOCKS+=("$lock")
        else
          XAUTH_LOCK_BUSY=1
        fi
        continue
        ;;
      unknown) XAUTH_LOCK_BUSY=1; continue ;;
      directory) printf -v note 'xauth lock directory %s — move it aside with: %s' "$lock" "$(move_aside_cmd "$lock" .lightxdm-moved)" ;;
      *) printf -v note 'non-regular xauth lock %s — inspect with: ls -ld %q' "$lock" "$lock" ;;
    esac
    XAUTH_LOCK_ADVICE+="${XAUTH_LOCK_ADVICE:+; }$note"
  done
  if [[ $XAUTH_LOCK_BUSY -eq 1 ]]; then
    XAUTH_LOCK_ADVICE="$file is busy — retry after the Xauthority writer finishes"
  fi
  if [[ -n "$XAUTH_LOCK_ADVICE" ]]; then
    XAUTH_STALE_LOCKS=()
  fi
}

# Called immediately before changing Xauthority, after any sudo prompt. Return 2 if a writer
# may be active. A normal xauth quit acquires and releases the lock without saving credentials.
clear_xauthority_locks() {
  local file="$1" create_stamp="$2" link_stamp="$3" current
  inspect_xauthority_locks "$file"
  [[ $XAUTH_LOCK_BUSY -eq 0 && "${XAUTH_LOCK_STAMPS[0]}" == "$create_stamp" &&
    "${XAUTH_LOCK_STAMPS[1]}" == "$link_stamp" ]] || return 2
  [[ ${#XAUTH_STALE_LOCKS[@]} -gt 0 ]] || return 0
  if [[ -n "$create_stamp" && ! -L "$file" && ( ! -e "$file" || ( -f "$file" && -r "$file" ) ) ]] &&
    command -v xauth >/dev/null 2>&1; then
    xauth -f "$file" quit </dev/null >/dev/null 2>&1 || return 2
  else
    # xauth cannot expire a lone -l, and opening an unusable credential file can fail after
    # locking it. Keep -c in place until last so a writer cannot acquire it between unlinks.
    if [[ -n "$link_stamp" ]]; then
      [[ "$(xauthority_lock_stat "$file-c")" == "$create_stamp" &&
        "$(xauthority_lock_stat "$file-l")" == "$link_stamp" ]] || return 2
      rm -f -- "$file-l" || return 1
    fi
    if [[ -n "$create_stamp" ]]; then
      [[ ! -e "$file-l" && ! -L "$file-l" ]] || return 2
      current="$(xauthority_lock_stat "$file-c")"
      if [[ "$create_stamp" == "$link_stamp" ]]; then
        # Unlinking the other hard link just changed ctime on this inode.
        create_stamp="${create_stamp%|*}" current="${current%|*}"
      fi
      [[ "$current" == "$create_stamp" ]] || return 2
      rm -f -- "$file-c" || return 1
    fi
  fi
  [[ ! -e "$file-c" && ! -L "$file-c" && ! -e "$file-l" && ! -L "$file-l" ]] || return 2
}

# Check whether the active Xauthority file is private, usable by the target user and free of locks.
# Sets $1 (or prints the warning) and returns 1 when a problem is found.
check_xauthority() {
  # -O, -r and -w test the effective user; as root they say nothing about the desktop user's file.
  [[ $EUID -ne 0 ]] || return 0
  local xauth_file
  resolve_xauthority_file xauth_file
  # Not root here, so the file belongs to the effective user; SUDO_USER is whoever ran sudo -u.
  local xauth_user
  # shellcheck disable=SC2016 # literal $USER fallback when username cannot be resolved
  xauth_user="$(desktop_user)" || xauth_user='$USER'

  local xauth_problems=() msg_part=""
  local XAUTH_LOCK_STAMPS=() XAUTH_LOCK_ADVICE="" XAUTH_LOCK_BUSY=0 XAUTH_STALE_LOCKS=()
  inspect_xauthority_locks "$xauth_file"
  # Commands get %q paths so a pasted path with spaces stays one word; the text keeps the plain path.
  if [[ $XAUTH_LOCK_BUSY -eq 1 ]]; then
    xauth_problems+=("$XAUTH_LOCK_ADVICE")
  elif [[ -L "$xauth_file" && ! -e "$xauth_file" ]]; then
    printf -v msg_part '%s is a broken symlink — remove it with: rm -f %q' "$xauth_file" "$xauth_file"
    xauth_problems+=("$msg_part")
  elif [[ -e "$xauth_file" && ! -f "$xauth_file" ]]; then
    if [[ -d "$xauth_file" && ! -L "$xauth_file" ]]; then
      printf -v msg_part '%s is a directory, not a file — move it aside with: sudo %s' \
        "$xauth_file" "$(move_aside_cmd "$xauth_file" .lightxdm-moved)"
    else
      printf -v msg_part '%s is not a regular file — remove it with: rm -f %q' "$xauth_file" "$xauth_file"
    fi
    xauth_problems+=("$msg_part")
  elif [[ -e "$xauth_file" ]]; then
    if [[ -L "$xauth_file" ]] && { ! xauthority_file_is_owned "$xauth_file" || [[ ! -r "$xauth_file" || ! -w "$xauth_file" ]]; }; then
      printf -v msg_part '%s links to a file %s cannot use — replace the link with: rm -f %q' \
        "$xauth_file" "$xauth_user" "$xauth_file"
      xauth_problems+=("$msg_part")
    elif ! xauthority_file_is_owned "$xauth_file"; then
      if xauthority_can_chown "$xauth_file"; then
        printf -v msg_part '%s is not owned by %s — fix with: sudo chown %s: %q' \
          "$xauth_file" "$xauth_user" "$xauth_user" "$xauth_file"
      else
        printf -v msg_part '%s is not owned by %s — verify the configured Xauthority path and its owner' "$xauth_file" "$xauth_user"
      fi
      xauth_problems+=("$msg_part")
    elif ! xauthority_permissions_ok "$xauth_file"; then
      if [[ -L "$xauth_file" ]]; then
        printf -v msg_part '%s links to a file with unsafe permissions — verify its target and set the target mode to 0600' "$xauth_file"
      else
        printf -v msg_part '%s needs owner read/write access and no group or other permissions — fix with: chmod 600 %q' \
          "$xauth_file" "$xauth_file"
      fi
      xauth_problems+=("$msg_part")
    fi
  fi

  if [[ ${#XAUTH_STALE_LOCKS[@]} -gt 0 ]]; then
    xauth_problems+=("possibly stale xauth lock ${XAUTH_STALE_LOCKS[*]} — run $(script_cmd install.sh) --fix to recheck before removal")
  elif [[ $XAUTH_LOCK_BUSY -eq 0 && -n "$XAUTH_LOCK_ADVICE" ]]; then
    xauth_problems+=("$XAUTH_LOCK_ADVICE")
  fi

  [[ ${#xauth_problems[@]} -eq 0 ]] && return 0

  local xauth_msg=""
  printf -v xauth_msg '%s; ' "${xauth_problems[@]}"
  xauth_msg="${xauth_msg%; }"
  if [[ -n "${1:-}" ]]; then
    printf -v "$1" '%s' "$xauth_msg"
  else
    printf '%s\n' "$xauth_msg"
  fi
  return 1
}

# Run pre-install onboarding readiness checks cleanly without sudo or side effects
run_preflight() {
  local json_mode=0
  [[ "${1:-}" == "--json" ]] && json_mode=1
  _DIAG_CHECKS=()

  local blockers=0 warnings=0 diag_msg="" install_cmd=""
  install_cmd="$(script_cmd install.sh)"
  local current_user
  current_user="$(desktop_user)" || current_user=""

  if [[ $EUID -eq 0 ]]; then
    diag_record_check "$json_mode" "User/sudo" "fail" "running as root; run as a regular user, not root or sudo"
    blockers=$((blockers + 1))
  elif ! command -v sudo >/dev/null 2>&1; then
    diag_record_check "$json_mode" "User/sudo" "fail" "sudo not found; install as root: su -c 'pacman -S sudo'"
    blockers=$((blockers + 1))
  else
    local groups_out="" group_note=""
    groups_out="$(id -nG 2>/dev/null || true)"
    if [[ -n "$groups_out" && " $groups_out " != *" wheel "* ]]; then
      group_note="; not in wheel; sudo must be granted another way"
    fi
    printf -v diag_msg '%s, sudo available%s' "${current_user:-regular user}" "$group_note"
    diag_record_check "$json_mode" "User/sudo" "ok" "$diag_msg"
  fi
  # The writers' verdict: an unset or non-directory HOME, or a home link root alone does not control.
  local home_reason="" home_wait=""
  if ! home_reason="$(check_home_dir_safe 2>&1)"; then
    diag_record_check "$json_mode" "Home directory" "fail" "${home_reason#=> Refusing unsafe home directory: }"
    blockers=$((blockers + 1))
    # --update and --setup-shell refuse that same home, so a hint naming one applies only after it is fixed.
    home_wait=" once the Home directory check passes"
  fi

  local have_pacman=0 have_systemctl=0 missing_tools=()
  if command -v pacman >/dev/null 2>&1; then
    have_pacman=1
  else
    missing_tools+=("pacman")
  fi
  if command -v systemctl >/dev/null 2>&1; then
    have_systemctl=1
  else
    missing_tools+=("systemctl")
  fi
  if [[ ${#missing_tools[@]} -eq 0 ]]; then
    diag_record_check "$json_mode" "System tools" "ok" "pacman, systemctl"
  else
    printf -v diag_msg 'missing: %s' "${missing_tools[*]}"
    diag_record_check "$json_mode" "System tools" "fail" "$diag_msg"
    blockers=$((blockers + 1))
  fi

  local pacman_db_dir="${PACMAN_DB_DIR:-/var/lib/pacman}"
  if [[ $have_pacman -eq 1 ]]; then
    if [[ -e "$pacman_db_dir/db.lck" ]]; then
      printf -v diag_msg "%s/db.lck exists (pacman busy or stale lock) — wait for pacman or remove lock, then run: sudo pacman -Syu" "$pacman_db_dir"
      diag_record_check "$json_mode" "Pacman lock" "warn" "$diag_msg"
      warnings=$((warnings + 1))
    fi

    local -a sync_dbs=()
    local db_f
    for db_f in "$pacman_db_dir/sync/"*.db; do
      [[ -f "$db_f" ]] && sync_dbs+=("$db_f")
    done
    if [[ ${#sync_dbs[@]} -eq 0 ]]; then
      printf -v diag_msg "sync database missing in %s/sync — run: sudo pacman -Syu" "$pacman_db_dir"
      diag_record_check "$json_mode" "Pacman sync database" "warn" "$diag_msg"
      warnings=$((warnings + 1))
    elif pacman_sync_db_stale "$pacman_db_dir"; then
      printf -v diag_msg "sync database in %s/sync is older than 7 days — run: sudo pacman -Syu" "$pacman_db_dir"
      diag_record_check "$json_mode" "Pacman sync database" "warn" "$diag_msg"
      warnings=$((warnings + 1))
    fi
  fi

  local choices_file="" existing_de="" existing_no_keyring=0 choices_readable=0 choices_parent_rc=0
  local SAVED_CHOICES_DE="" SAVED_CHOICES_NO_PACKAGES="" SAVED_CHOICES_PACKAGES="" SAVED_CHOICES_KEYRING="" SAVED_CHOICES_NO_KEYRING=""
  choices_file="$(install_choices_file)"
  state_path_is_safe "$choices_file" || choices_parent_rc=$?
  if read_install_choices "$choices_file"; then
    choices_readable=1
    existing_de="$SAVED_CHOICES_DE"
    [[ "$SAVED_CHOICES_NO_KEYRING" != 1 ]] || existing_no_keyring=1
  fi

  local enabled_dms=()
  if [[ $have_systemctl -eq 1 ]]; then
    diag_tty1_getty "$json_mode" || blockers=$((blockers + 1))

    if [[ -n "$current_user" ]] && command -v homectl >/dev/null 2>&1 && homectl inspect "$current_user" >/dev/null 2>&1; then
      printf -v diag_msg "account '%s' is managed by systemd-homed; its home may not unlock with passwordless autologin" "$current_user"
      diag_record_check "$json_mode" "systemd-homed" "warn" "$diag_msg"
      warnings=$((warnings + 1))
    fi

    if check_active_autologin_dropin diag_msg; then
      if [[ $existing_no_keyring -eq 1 ]] || { [[ -n "$existing_de" ]] && keyring_unlock_removed; }; then
        diag_record_check "$json_mode" "TTY1 autologin" "info" "$diag_msg" "$diag_msg"
      else
        diag_record_check "$json_mode" "TTY1 autologin" "warn" "$diag_msg"
        warnings=$((warnings + 1))
      fi
    fi

    local dm_unit_what="" dm_unit_fix="" dm_lost=""
    mapfile -t enabled_dms < <(detect_enabled_dms)
    display_manager_losses dm_lost "${enabled_dms[@]}"
    if display_manager_unit_file dm_unit_what dm_unit_fix; then
      printf -v diag_msg '%s — %s' "$dm_unit_what" "$dm_unit_fix"
      diag_record_check "$json_mode" "Display managers" "fail" "$diag_msg"
      blockers=$((blockers + 1))
    elif [[ -n "$dm_lost" ]]; then
      diag_record_check "$json_mode" "Display managers" "fail" "$dm_lost"
      blockers=$((blockers + 1))
    elif [[ ${#enabled_dms[@]} -gt 0 ]]; then
      printf -v diag_msg '%s enabled (install will disable cleanly; uninstall restores)' "${enabled_dms[*]}"
      diag_record_check "$json_mode" "Display managers" "info" "$diag_msg" "$diag_msg"
    else
      diag_record_check "$json_mode" "Display managers" "ok" "none enabled"
    fi
  else
    diag_record_check "$json_mode" "getty@tty1.service" "skipped" "systemctl unavailable"
  fi

  local missing_locale=""
  if ! check_system_locale missing_locale; then
    printf -v diag_msg "locale '%s' not generated — uncomment it in /etc/locale.gen, then sudo locale-gen" "$missing_locale"
    diag_record_check "$json_mode" "System locale" "warn" "$diag_msg"
    warnings=$((warnings + 1))
  fi

  if ! check_kernel_modules diag_msg; then
    diag_record_check "$json_mode" "Kernel modules" "warn" "$diag_msg"
    warnings=$((warnings + 1))
  fi

  if [[ -n "${WAYLAND_DISPLAY:-}" || -n "${DISPLAY:-}" ]]; then
    printf -v diag_msg 'graphical (%s — safe to install; current session will stay running)' "${WAYLAND_DISPLAY:-$DISPLAY}"
    diag_record_check "$json_mode" "Current session" "info" "$diag_msg" "$diag_msg"
  else
    diag_record_check "$json_mode" "Current session" "info" "TTY/non-graphical" "TTY/non-graphical"
  fi

  local SHELL_HOOK_STATUS_LOGIN_SHELL="" SHELL_HOOK_STATUS_KIND="" SHELL_HOOK_STATUS_PATH=""
  local SHELL_HOOK_STATUS_DISPLAY="" SHELL_HOOK_STATUS_STATE="" SHELL_HOOK_STATUS_TEXT=""
  inspect_shell_hook_status
  local login_shell="$SHELL_HOOK_STATUS_LOGIN_SHELL" missing_hook_kind=""
  local hook_kind="$SHELL_HOOK_STATUS_KIND" hook_display="$SHELL_HOOK_STATUS_DISPLAY"
  case "$hook_kind" in
    unknown)
      printf -v diag_msg 'non-bash users see: %s --setup-shell <zsh|fish>%s (or: %s --shell-snippet <zsh|fish>)' "$install_cmd" "$home_wait" "$install_cmd"
      diag_record_check "$json_mode" "Login shell" "unknown" "$diag_msg"
      ;;
    bash)
      printf -v diag_msg '%s — reads ~/.bash_profile' "$login_shell"
      diag_record_check "$json_mode" "Login shell" "ok" "$diag_msg"
      ;;
    zsh | fish)
      local hook_env_name="ZDOTDIR" hook_env_val="${ZDOTDIR:-}"
      if [[ "$hook_kind" == "fish" ]]; then
        hook_env_name="XDG_CONFIG_HOME"
        hook_env_val="${XDG_CONFIG_HOME:-}"
      fi
      case "$SHELL_HOOK_STATUS_STATE" in
        outside-home)
          printf -v diag_msg '%s uses %s (%s) outside HOME — move %s inside HOME to manage or detect automatically' "$login_shell" "$hook_env_name" "$hook_env_val" "$hook_env_name"
          diag_record_check "$json_mode" "Login shell" "warn" "$diag_msg"
          warnings=$((warnings + 1))
          ;;
        custom)
          printf -v diag_msg '%s — TTY1 hook present in %s' "$login_shell" "$hook_display"
          diag_record_check "$json_mode" "Login shell" "ok" "$diag_msg"
          ;;
        managed)
          if managed_shell_hook_is_current "$hook_kind" "$SHELL_HOOK_STATUS_PATH"; then
            printf -v diag_msg '%s — TTY1 hook present in %s' "$login_shell" "$hook_display"
            diag_record_check "$json_mode" "Login shell" "ok" "$diag_msg"
          else
            printf -v diag_msg '%s — managed TTY1 hook in %s is outdated — update with: %s --setup-shell %s%s' \
              "$login_shell" "$hook_display" "$install_cmd" "$hook_kind" "$home_wait"
            missing_hook_kind="$hook_kind"
            diag_record_check "$json_mode" "Login shell" "warn" "$diag_msg"
            warnings=$((warnings + 1))
          fi
          ;;
        missing | missing-trigger)
          if validate_setup_shell "$hook_kind" 0 >/dev/null 2>&1; then
            printf -v diag_msg '%s does not read ~/.bash_profile — run: %s --setup-shell %s%s (or: %s --shell-snippet %s >> %s)' \
              "$login_shell" "$install_cmd" "$hook_kind" "$home_wait" "$install_cmd" "$hook_kind" "$hook_display"
            missing_hook_kind="$hook_kind"
          else
            printf -v diag_msg '%s does not read ~/.bash_profile and %s cannot be auto-configured (symlink, permissions, or incomplete markers) — inspect %s and add snippet via: %s --shell-snippet %s' \
              "$login_shell" "$hook_display" "$hook_display" "$install_cmd" "$hook_kind"
          fi
          diag_record_check "$json_mode" "Login shell" "warn" "$diag_msg"
          warnings=$((warnings + 1))
          ;;
        *)
          printf -v diag_msg '%s does not read ~/.bash_profile and %s cannot be auto-configured (%s) — inspect %s and add snippet via: %s --shell-snippet %s' \
            "$login_shell" "$hook_display" "$SHELL_HOOK_STATUS_STATE" "$hook_display" "$install_cmd" "$hook_kind"
          diag_record_check "$json_mode" "Login shell" "warn" "$diag_msg"
          warnings=$((warnings + 1))
          ;;
      esac
      ;;
    unsupported)
      printf -v diag_msg '%s does not read ~/.bash_profile — add TTY1 auto-start block per %s' "$login_shell" "$(doc_path startx-autologin.md)"
      diag_record_check "$json_mode" "Login shell" "warn" "$diag_msg"
      warnings=$((warnings + 1))
      ;;
  esac

  if [[ $choices_readable -eq 1 ]]; then
    if [[ -n "$existing_de" ]]; then
      printf -v diag_msg 'recorded for %s — run: %s --update --dry-run%s (or %s --status / --doctor)' \
        "$existing_de" "$install_cmd" "$home_wait" "$install_cmd"
    else
      printf -v diag_msg 'choices file present at %s — inspect with: %s --status' "$choices_file" "$install_cmd"
    fi
    diag_record_check "$json_mode" "Existing setup" "info" "$diag_msg" "$diag_msg"
  elif [[ $choices_parent_rc -eq 1 || -L "$choices_file" ]]; then
    printf -v diag_msg 'symlink ignored at %s — inspect with: %s --status' "$choices_file" "$install_cmd"
    diag_record_check "$json_mode" "Existing setup" "info" "$diag_msg" "$diag_msg"
  elif [[ -e "$choices_file" ]]; then
    printf -v diag_msg 'choices file unreadable at %s — inspect with: %s --status' "$choices_file" "$install_cmd"
    diag_record_check "$json_mode" "Existing setup" "info" "$diag_msg" "$diag_msg"
  fi

  local _CUSTOM_SESSION_ENTRIES=() _CUSTOM_SESSION_TYPES=() _CUSTOM_SESSION_NAMES=() _CUSTOM_SESSION_LABELS=()
  collect_ready_custom_sessions
  local custom_session_entries=() custom_session_labels=() first_custom_type="" first_custom_entry=""
  if [[ ${#_CUSTOM_SESSION_ENTRIES[@]} -gt 0 ]]; then
    custom_session_entries=("${_CUSTOM_SESSION_ENTRIES[@]}")
    custom_session_labels=("${_CUSTOM_SESSION_LABELS[@]}")
    first_custom_entry="${_CUSTOM_SESSION_ENTRIES[0]}"
    first_custom_type="${_CUSTOM_SESSION_TYPES[0]}"
  fi

  local custom_summary="" ci=0
  for ((ci = 0; ci < ${#custom_session_labels[@]}; ci++)); do
    [[ $ci -eq 0 ]] || custom_summary+=", "
    custom_summary+="${custom_session_labels[$ci]}"
  done

  local detected_raw="" detected_des=() first_de="" next_step="" hook_flag=""
  [[ -n "$missing_hook_kind" ]] && hook_flag=" --setup-shell $missing_hook_kind"
  if [[ $have_pacman -eq 1 ]]; then
    detected_raw="$(detect_de 2>/dev/null || true)"
    if [[ -n "$detected_raw" && "$detected_raw" != "unknown" ]]; then
      mapfile -t detected_des <<<"$detected_raw"
      first_de="${detected_des[0]}"
      diag_record_check "$json_mode" "Detected desktop(s)" "info" "${detected_des[*]}" "${detected_des[*]}"
      if [[ " ${detected_des[*]} " == *" gnome "* ]]; then
        diag_msg="GNOME cannot lock the screen without GDM (see $(doc_path installation.md))"
        diag_record_check "$json_mode" "GNOME note" "info" "$diag_msg" "$diag_msg"
      fi
      if [[ $blockers -eq 0 ]]; then
        if [[ -n "$existing_de" ]]; then
          printf -v next_step '%s --update --dry-run   (or %s --dry-run --de %s%s)' \
            "$install_cmd" "$install_cmd" "$first_de" "$hook_flag"
        else
          printf -v next_step '%s --dry-run --de %s%s   (or %s)' "$install_cmd" "$first_de" "$hook_flag" "$install_cmd"
        fi
      fi
    else
      diag_record_check "$json_mode" "Detected desktop(s)" "info" "none installed" "none installed"
      if [[ $blockers -eq 0 ]]; then
        if [[ -n "$existing_de" ]]; then
          printf -v next_step '%s --update --dry-run   (or %s --list-sessions)' "$install_cmd" "$install_cmd"
        elif [[ -n "$first_custom_entry" ]]; then
          local custom_wayland_flag=""
          [[ "$first_custom_type" == wayland ]] && custom_wayland_flag=" --wayland"
          printf -v next_step '%s --install-session %q%s --dry-run%s   (or %s --list-sessions, or %s)' \
            "$install_cmd" "$first_custom_entry" "$custom_wayland_flag" "$hook_flag" "$install_cmd" "$install_cmd"
        elif [[ -n "$hook_flag" ]]; then
          printf -v next_step '%s --list-sessions   (or %s; include%s)' "$install_cmd" "$install_cmd" "$hook_flag"
        else
          printf -v next_step '%s --list-sessions   (or %s to pick a desktop)' "$install_cmd" "$install_cmd"
        fi
      fi
    fi
    [[ -n "$custom_summary" ]] && diag_record_check "$json_mode" "Detected custom session(s)" "info" "$custom_summary" "$custom_summary"
    local pf_wayland_target=0
    resolve_wayland_target "$existing_de" "${detected_des[@]}" && pf_wayland_target=1
    if [[ $pf_wayland_target -eq 0 && -z "$existing_de" && ${#detected_des[@]} -eq 0 && "$first_custom_type" == wayland ]]; then
      pf_wayland_target=1
    fi
    if [[ $pf_wayland_target -eq 1 ]] && nvidia_drm_modeset_is_off; then
      printf -v diag_msg 'nvidia_drm modeset is off — add nvidia_drm.modeset=1 to the kernel command line or an options line in /etc/modprobe.d'
      diag_record_check "$json_mode" "NVIDIA DRM modeset" "warn" "$diag_msg"
      warnings=$((warnings + 1))
    fi
    local pf_x11_target=0
    resolve_x11_target "$existing_de" "${detected_des[@]}" && pf_x11_target=1
    if [[ $pf_x11_target -eq 0 && -z "$existing_de" && ${#detected_des[@]} -eq 0 && "$first_custom_type" == x11 ]]; then
      pf_x11_target=1
    fi
    if [[ $pf_x11_target -eq 1 ]] && ! check_xauthority diag_msg; then
      diag_record_check "$json_mode" "Xauthority" "warn" "$diag_msg"
      warnings=$((warnings + 1))
    fi
    # The light-locker note needs an X11 target other than Cinnamon: the recorded one, else any detected one, else the
    # custom session or template above.
    local pf_lock_target=$pf_x11_target pf_de
    if [[ -n "$existing_de" ]]; then
      light_locker_target "$existing_de" || pf_lock_target=0
    elif [[ ${#detected_des[@]} -gt 0 ]]; then
      pf_lock_target=0
      for pf_de in "${detected_des[@]}"; do
        light_locker_target "$pf_de" && pf_lock_target=1
      done
    fi
    if [[ $pf_lock_target -eq 1 ]] && light_locker_note diag_msg; then
      diag_record_check "$json_mode" "Screen lock note" "info" "$diag_msg" "$diag_msg"
    fi
  else
    [[ -n "$custom_summary" ]] && diag_record_check "$json_mode" "Detected custom session(s)" "info" "$custom_summary" "$custom_summary"
    diag_record_check "$json_mode" "Detected desktop(s)" "skipped" "pacman unavailable"
    local pf_wayland_target=0
    resolve_wayland_target "$existing_de" && pf_wayland_target=1
    if [[ $pf_wayland_target -eq 0 && -z "$existing_de" && "$first_custom_type" == wayland ]]; then
      pf_wayland_target=1
    fi
    if [[ $pf_wayland_target -eq 1 ]] && nvidia_drm_modeset_is_off; then
      printf -v diag_msg 'nvidia_drm modeset is off — add nvidia_drm.modeset=1 to the kernel command line or an options line in /etc/modprobe.d'
      diag_record_check "$json_mode" "NVIDIA DRM modeset" "warn" "$diag_msg"
      warnings=$((warnings + 1))
    fi
    local pf_x11_target=0
    resolve_x11_target "$existing_de" && pf_x11_target=1
    if [[ $pf_x11_target -eq 0 && -z "$existing_de" && "$first_custom_type" == x11 ]]; then
      pf_x11_target=1
    fi
    if [[ $pf_x11_target -eq 1 ]] && ! check_xauthority diag_msg; then
      diag_record_check "$json_mode" "Xauthority" "warn" "$diag_msg"
      warnings=$((warnings + 1))
    fi
    if [[ $pf_x11_target -eq 1 ]] && { [[ -z "$existing_de" ]] || light_locker_target "$existing_de"; } &&
      light_locker_note diag_msg; then
      diag_record_check "$json_mode" "Screen lock note" "info" "$diag_msg" "$diag_msg"
    fi
  fi

  local keymap_de="$existing_de" keymap_session_type=""
  if [[ -z "$keymap_de" && $have_pacman -eq 1 ]]; then
    if [[ ${#detected_des[@]} -eq 1 && ${#custom_session_entries[@]} -eq 0 ]]; then
      keymap_de="$first_de"
    elif [[ ${#detected_des[@]} -eq 0 && ${#custom_session_entries[@]} -eq 1 ]]; then
      keymap_de="$(suggest_custom_session_id "$first_custom_entry")"
      keymap_session_type="$first_custom_type"
    fi
  fi
  if ! check_console_keymap diag_msg "$keymap_de" "$keymap_session_type"; then
    diag_record_check "$json_mode" "Console keymap" "warn" "$diag_msg"
    warnings=$((warnings + 1))
  fi
  if [[ $json_mode -eq 0 && -n "$next_step" ]]; then
    printf 'Next step: %s\n' "$next_step"
  fi

  local summary_msg=""
  if [[ $blockers -eq 0 ]]; then
    summary_msg="Preflight: PASS (ready to run lightXDM installer)"
  else
    printf -v summary_msg 'Preflight: FAIL (%d blocker(s) found above)' "$blockers"
  fi

  if [[ $json_mode -eq 1 ]]; then
    local ready_bool="false" pf_status="fail"
    if [[ $blockers -eq 0 ]]; then
      ready_bool="true"
      if [[ $warnings -gt 0 ]]; then
        pf_status="warn"
      else
        pf_status="pass"
      fi
    fi
    printf '{\n'
    printf '  "mode": "preflight",\n'
    printf '  "ready": %s,\n' "$ready_bool"
    printf '  "status": %s,\n' "$(json_str "$pf_status")"
    printf '  "blockers": %d,\n' "$blockers"
    printf '  "warnings": %d,\n' "$warnings"
    if [[ ${#detected_des[@]} -gt 0 ]]; then
      print_json_string_array "detected_desktops" "${detected_des[@]}"
    else
      print_json_string_array "detected_desktops"
    fi
    printf ',\n'
    if [[ ${#custom_session_entries[@]} -gt 0 ]]; then
      print_json_string_array "detected_custom_sessions" "${custom_session_entries[@]}"
    else
      print_json_string_array "detected_custom_sessions"
    fi
    printf ',\n'
    if [[ ${#enabled_dms[@]} -gt 0 ]]; then
      print_json_string_array "enabled_display_managers" "${enabled_dms[@]}"
    else
      print_json_string_array "enabled_display_managers"
    fi
    printf ',\n'
    printf '  "next_step": %s,\n' "$(json_str_or_null "$next_step")"
    printf '  "summary": %s,\n' "$(json_str "$summary_msg")"
    if [[ ${#_DIAG_CHECKS[@]} -gt 0 ]]; then
      print_diag_checks_json "${_DIAG_CHECKS[@]}"
    else
      print_diag_checks_json
    fi
    printf '}\n'
  else
    printf '%s\n' "$summary_msg"
  fi
  [[ $blockers -eq 0 ]]
}

# Interactive first-run guided onboarding wizard: preflight -> desktop/custom session -> keyring/autologin -> shell hook -> dry-run preview -> confirm.
run_guided_wizard() {
  local dry_run="${1:-0}"
  resolve_desktop_user || return 1
  local preflight_rc=0
  run_preflight || preflight_rc=$?
  if [[ $preflight_rc -ne 0 ]]; then
    log "Preflight checks failed; resolve the blocker(s) above before running --guided."
    return 1
  fi

  local existing_de=""
  local SAVED_CHOICES_DE="" SAVED_CHOICES_NO_PACKAGES="" SAVED_CHOICES_PACKAGES="" SAVED_CHOICES_KEYRING="" SAVED_CHOICES_NO_KEYRING=""
  if read_install_choices; then
    existing_de="$SAVED_CHOICES_DE"
  fi

  local detected_raw="" detected_des=() cand=""
  detected_raw="$(detect_de 2>/dev/null || true)"
  if [[ -n "$detected_raw" && "$detected_raw" != "unknown" ]]; then
    while IFS= read -r cand || [[ -n "$cand" ]]; do
      [[ -n "$cand" && "$cand" != "unknown" ]] || continue
      detected_des+=("$cand")
    done <<<"$detected_raw"
  fi

  local _CUSTOM_SESSION_ENTRIES=() _CUSTOM_SESSION_TYPES=() _CUSTOM_SESSION_NAMES=() _CUSTOM_SESSION_LABELS=()
  collect_ready_custom_sessions

  local -a builtin_ids=(plasma gnome budgie xfce lxqt lxde mate cinnamon i3)
  local -a builtin_descs=(
    "plasma (Wayland)"
    "gnome (Wayland — note: cannot lock screen without GDM)"
    "budgie (Wayland)"
    "xfce (X11)"
    "lxqt (X11)"
    "lxde (X11)"
    "mate (X11)"
    "cinnamon (X11)"
    "i3 (X11)"
  )

  printf '\n--- lightXDM Guided Onboarding ---\n'
  if [[ -n "$existing_de" ]]; then
    log "Note: existing lightXDM setup detected for $existing_de (press 'q' to quit if you meant --update)."
  fi

  local chosen_kind="" chosen_de="" chosen_entry="" chosen_type=""
  local -a menu_kinds=() menu_values=() menu_types=() menu_labels=()
  local idx=0

  for ((idx = 0; idx < ${#detected_des[@]}; idx++)); do
    cand="${detected_des[$idx]}"
    menu_kinds+=(builtin)
    menu_values+=("$cand")
    menu_types+=("")
    if [[ "$cand" == gnome ]]; then
      menu_labels+=("$cand (detected built-in desktop; note: cannot lock screen without GDM)")
    else
      menu_labels+=("$cand (detected built-in desktop)")
    fi
  done

  for ((idx = 0; idx < ${#_CUSTOM_SESSION_ENTRIES[@]}; idx++)); do
    menu_kinds+=(custom)
    menu_values+=("${_CUSTOM_SESSION_ENTRIES[$idx]}")
    menu_types+=("${_CUSTOM_SESSION_TYPES[$idx]}")
    menu_labels+=("${_CUSTOM_SESSION_NAMES[$idx]} (${_CUSTOM_SESSION_ENTRIES[$idx]} — ready custom ${_CUSTOM_SESSION_TYPES[$idx]} session)")
  done

  local has_discovered=0
  if [[ ${#menu_kinds[@]} -gt 0 ]]; then
    has_discovered=1
    menu_kinds+=(choose-builtin)
    menu_values+=("")
    menu_types+=("")
    menu_labels+=("Choose another built-in desktop to install packages for")
  else
    for ((idx = 0; idx < ${#builtin_ids[@]}; idx++)); do
      menu_kinds+=(builtin)
      menu_values+=("${builtin_ids[$idx]}")
      menu_types+=("")
      menu_labels+=("${builtin_descs[$idx]}")
    done
  fi

  local reply="" pick_idx=0 gnome_confirm=""
  while true; do
    printf '\nStep 1 — Select a desktop or custom session:\n'
    for ((idx = 0; idx < ${#menu_labels[@]}; idx++)); do
      printf '  %d) %s\n' "$((idx + 1))" "${menu_labels[$idx]}"
    done
    printf '  q) Quit\n'
    printf 'Choice [1-%d, or q]: ' "${#menu_labels[@]}"
    if ! IFS= read -r reply; then
      log "Input closed (EOF) during guided setup; no changes were made."
      return 1
    fi
    case "$reply" in
      q | Q | quit | QUIT)
        log "Cancelled by user; no changes were made."
        return 0
        ;;
      "" | *[!0123456789]*)
        printf 'Invalid selection (%s); enter 1-%d or q.\n' "$reply" "${#menu_labels[@]}"
        continue
        ;;
    esac
    if [[ ${#reply} -gt 9 ]]; then
      printf 'Selection out of range (%s); enter 1-%d or q.\n' "$reply" "${#menu_labels[@]}"
      continue
    fi
    pick_idx=$((10#$reply))
    if ((pick_idx < 1 || pick_idx > ${#menu_labels[@]})); then
      printf 'Selection out of range (%s); enter 1-%d or q.\n' "$reply" "${#menu_labels[@]}"
      continue
    fi
    pick_idx=$((pick_idx - 1))
    chosen_kind="${menu_kinds[$pick_idx]}"
    if [[ "$chosen_kind" == choose-builtin ]]; then
      local bi_picked=0 bi_hint=" or q"
      [[ $has_discovered -eq 1 ]] && bi_hint=", b, or q"
      while true; do
        printf '\nBuilt-in desktops:\n'
        for ((idx = 0; idx < ${#builtin_ids[@]}; idx++)); do
          printf '  %d) %s\n' "$((idx + 1))" "${builtin_descs[$idx]}"
        done
        [[ $has_discovered -eq 1 ]] && printf '  b) Back\n'
        printf '  q) Quit\n'
        printf 'Choice [1-%d%s]: ' "${#builtin_ids[@]}" "$([[ $has_discovered -eq 1 ]] && printf ', b, q' || printf ', q')"
        if ! IFS= read -r reply; then
          log "Input closed (EOF) during guided setup; no changes were made."
          return 1
        fi
        case "$reply" in
          q | Q | quit | QUIT)
            log "Cancelled by user; no changes were made."
            return 0
            ;;
          b | B | back | BACK)
            if [[ $has_discovered -eq 1 ]]; then
              bi_picked=2
              break
            fi
            ;;
          "" | *[!0123456789]*)
            printf 'Invalid selection (%s); enter 1-%d%s.\n' "$reply" "${#builtin_ids[@]}" "$bi_hint"
            continue
            ;;
          *)
            if [[ ${#reply} -gt 9 ]]; then
              printf 'Selection out of range (%s); enter 1-%d%s.\n' "$reply" "${#builtin_ids[@]}" "$bi_hint"
              continue
            fi
            local bi_idx=$((10#$reply))
            if ((bi_idx >= 1 && bi_idx <= ${#builtin_ids[@]})); then
              chosen_kind="builtin"
              chosen_de="${builtin_ids[$((bi_idx - 1))]}"
              chosen_entry=""
              chosen_type=""
              bi_picked=1
              break
            fi
            printf 'Selection out of range (%s); enter 1-%d%s.\n' "$reply" "${#builtin_ids[@]}" "$bi_hint"
            continue
            ;;
        esac
      done
      [[ $bi_picked -eq 2 ]] && continue
    elif [[ "$chosen_kind" == builtin ]]; then
      chosen_de="${menu_values[$pick_idx]}"
      chosen_entry=""
      chosen_type=""
    else
      chosen_entry="${menu_values[$pick_idx]}"
      chosen_type="${menu_types[$pick_idx]}"
      chosen_de=""
    fi

    if [[ "$chosen_kind" == builtin && "$chosen_de" == gnome ]]; then
      printf '\nNote: GNOME cannot lock the screen without GDM (see %s).\n' "$(doc_path installation.md)"
      while true; do
        printf 'Continue with gnome? [Y/n]: '
        if ! IFS= read -r gnome_confirm; then
          log "Input closed (EOF) during guided setup; no changes were made."
          return 1
        fi
        case "$gnome_confirm" in
          "" | y | Y | yes | YES) break ;;
          n | N | no | NO) chosen_kind=""; break ;;
          q | Q | quit | QUIT)
            log "Cancelled by user; no changes were made."
            return 0
            ;;
          *) printf 'Please enter y or n.\n' ;;
        esac
      done
      [[ -n "$chosen_kind" ]] || continue
    fi
    break
  done
  local lock_note=""
  if { [[ "$chosen_type" == x11 ]] || light_locker_target "$chosen_de"; } && light_locker_note lock_note; then
    printf '\nNote: %s.\n' "$lock_note"
  fi

  local chosen_uwsm=0
  if [[ "$chosen_kind" == custom && "$chosen_type" == wayland ]] && session_command_exists uwsm; then
    local custom_id="" custom_tmpl=""
    local SESSION_ENTRY_NAME="" SESSION_ENTRY_EXEC_LINE="" SESSION_ENTRY_EXEC_CMD=""
    local SESSION_ENTRY_DESKTOP="" SESSION_ENTRY_TRY_EXEC=""
    local SESSION_ENTRY_HIDDEN=0 SESSION_ENTRY_NO_DISPLAY=0 SESSION_ENTRY_ERROR=""
    custom_id="$(suggest_custom_session_id "$chosen_entry")"
    custom_tmpl="$HOME/.config/lightxdm/.wayland-session-$custom_id"
    if [[ ! -e "$custom_tmpl" && ! -L "$custom_tmpl" ]] &&
      parse_desktop_session_entry "$chosen_entry" &&
      [[ "$SESSION_ENTRY_EXEC_CMD" != "uwsm" && "$SESSION_ENTRY_EXEC_CMD" != */uwsm ]]; then
      while true; do
        printf 'Start the compositor through uwsm (--uwsm)? [y/N]: '
        if ! IFS= read -r reply; then
          log "Input closed (EOF) during guided setup; no changes were made."
          return 1
        fi
        case "$reply" in
          y | Y | yes | YES) chosen_uwsm=1; break ;;
          "" | n | N | no | NO) chosen_uwsm=0; break ;;
          q | Q | quit | QUIT)
            log "Cancelled by user; no changes were made."
            return 0
            ;;
          *) printf 'Please enter y or n.\n' ;;
        esac
      done
    fi
  fi

  local chosen_keyring="" chosen_no_keyring=0 chosen_login=--password-login
  if [[ "$chosen_kind" == custom ]]; then
    while true; do
      printf '\nStep 2 — Login and keyring unlock for %s:\n' "$chosen_entry"
      printf '  1) Password login at TTY1 + GNOME Keyring auto-unlock (default)\n'
      printf '  2) Password login at TTY1 + KWallet auto-unlock (--keyring kwallet)\n'
      printf '  3) Password login at TTY1 without keyring PAM setup (--no-keyring)\n'
      printf '  4) Passwordless TTY1 autologin (--no-keyring --autologin; keyring cannot auto-unlock)\n'
      printf 'Choice [1-4, default 1, q to quit]: '
      if ! IFS= read -r reply; then
        log "Input closed (EOF) during guided setup; no changes were made."
        return 1
      fi
      case "$reply" in
        "" | 1) break ;;
        2) chosen_keyring="kwallet"; break ;;
        3) chosen_no_keyring=1; break ;;
        4) chosen_no_keyring=1; chosen_login=--autologin; break ;;
        q | Q | quit | QUIT)
          log "Cancelled by user; no changes were made."
          return 0
          ;;
        *) printf 'Invalid choice (%s); enter 1-4 or q.\n' "$reply" ;;
      esac
    done
  else
    local unlock_label="GNOME Keyring"
    [[ "$chosen_de" == plasma ]] && unlock_label="KWallet"
    while true; do
      printf '\nStep 2 — Login and keyring unlock for %s:\n' "$chosen_de"
      printf '  1) Password login at TTY1 + %s auto-unlock (recommended)\n' "$unlock_label"
      printf '  2) Password login at TTY1 without keyring PAM setup (--no-keyring)\n'
      printf '  3) Passwordless TTY1 autologin (--no-keyring --autologin; keyring cannot auto-unlock)\n'
      printf 'Choice [1-3, default 1, q to quit]: '
      if ! IFS= read -r reply; then
        log "Input closed (EOF) during guided setup; no changes were made."
        return 1
      fi
      case "$reply" in
        "" | 1) break ;;
        2) chosen_no_keyring=1; break ;;
        3) chosen_no_keyring=1; chosen_login=--autologin; break ;;
        q | Q | quit | QUIT)
          log "Cancelled by user; no changes were made."
          return 0
          ;;
        *) printf 'Invalid choice (%s); enter 1-3 or q.\n' "$reply" ;;
      esac
    done
  fi

  local chosen_setup_shell="" login_shell="" hook_kind="" hook_display="" hook_action="Configure"
  local SHELL_HOOK_STATUS_LOGIN_SHELL="" SHELL_HOOK_STATUS_KIND="" SHELL_HOOK_STATUS_PATH=""
  local SHELL_HOOK_STATUS_DISPLAY="" SHELL_HOOK_STATUS_STATE="" SHELL_HOOK_STATUS_TEXT=""
  inspect_shell_hook_status "$DESKTOP_USER"
  login_shell="$SHELL_HOOK_STATUS_LOGIN_SHELL"
  case "$SHELL_HOOK_STATUS_KIND" in
    zsh | fish) hook_kind="$SHELL_HOOK_STATUS_KIND" ;;
  esac
  if [[ -n "$hook_kind" ]]; then
    if [[ "$SHELL_HOOK_STATUS_STATE" == "outside-home" ]]; then
      printf '\nNote: %s uses an out-of-home config directory; add TTY1 snippet manually with %s --shell-snippet %s\n' \
        "$login_shell" "$(script_cmd install.sh)" "$hook_kind"
    elif [[ "$SHELL_HOOK_STATUS_STATE" == "custom" ]] ||
      { [[ "$SHELL_HOOK_STATUS_STATE" == "managed" ]] && managed_shell_hook_is_current "$hook_kind" "$SHELL_HOOK_STATUS_PATH"; }; then
      printf '\nLogin shell TTY1 hook already present in %s.\n' "$SHELL_HOOK_STATUS_DISPLAY"
    else
      hook_display="$SHELL_HOOK_STATUS_DISPLAY"
      [[ "$SHELL_HOOK_STATUS_STATE" == "managed" ]] && hook_action="Update older"
      local shell_validate_err=""
      if shell_validate_err="$(validate_setup_shell "$hook_kind" "$dry_run" 2>&1)"; then
        printf '\nStep 3 — Login shell TTY1 hook (%s):\n' "$login_shell"
        while true; do
          printf '%s auto-start hook in %s (--setup-shell %s)? [Y/n]: ' "$hook_action" "$hook_display" "$hook_kind"
          if ! IFS= read -r reply; then
            log "Input closed (EOF) during guided setup; no changes were made."
            return 1
          fi
          case "$reply" in
            "" | y | Y | yes | YES) chosen_setup_shell="$hook_kind"; break ;;
            n | N | no | NO) chosen_setup_shell=""; break ;;
            q | Q | quit | QUIT)
              log "Cancelled by user; no changes were made."
              return 0
              ;;
            *) printf 'Please enter y or n.\n' ;;
          esac
        done
      else
        printf '\n'
        [[ -n "$shell_validate_err" ]] && printf '%s\n' "$shell_validate_err" >&2
        printf 'Note: cannot auto-configure %s (see warning above); add TTY1 snippet manually with %s --shell-snippet %s\n' \
          "$hook_display" "$(script_cmd install.sh)" "$hook_kind"
      fi
    fi
  fi

  local -a guided_args=()
  if [[ "$chosen_kind" == custom ]]; then
    guided_args+=(--install-session "$chosen_entry")
    [[ "$chosen_type" == wayland ]] && guided_args+=(--wayland)
    [[ $chosen_uwsm -eq 1 ]] && guided_args+=(--uwsm)
    [[ -n "$chosen_keyring" ]] && guided_args+=(--keyring "$chosen_keyring")
  else
    guided_args+=(--de "$chosen_de")
  fi
  [[ $chosen_no_keyring -eq 1 ]] && guided_args+=(--no-keyring)
  guided_args+=("$chosen_login")
  [[ -n "$chosen_setup_shell" ]] && guided_args+=(--setup-shell "$chosen_setup_shell")

  local cmd_preview="" arg=""
  cmd_preview="$(script_cmd install.sh)"
  for arg in "${guided_args[@]}"; do
    printf -v cmd_preview '%s %q' "$cmd_preview" "$arg"
  done

  printf '\n--- Review & Preview ---\n'
  printf 'Equivalent command: %s\n\n' "$cmd_preview"
  local preview_rc=0
  main "${guided_args[@]}" --dry-run || preview_rc=$?
  [[ $preview_rc -eq 0 ]] || return "$preview_rc"

  if [[ $dry_run -eq 1 ]]; then
    log "Guided dry run complete; no changes were made."
    return 0
  fi

  printf '\nApply these changes now? [y/N]: '
  if ! IFS= read -r reply; then
    log "Cancelled by user; no changes were made."
    return 0
  fi
  case "$reply" in
    y | Y | yes | YES)
      log "Running: $cmd_preview"
      main "${guided_args[@]}"
      return $?
      ;;
    *)
      log "Cancelled by user; no changes were made."
      return 0
      ;;
  esac
}

# Verify post-install session, shell trigger, PAM, and systemd boot-recovery health without sudo or changes.
run_doctor() {
  local json_mode=0
  [[ "${1:-}" == "--json" ]] && json_mode=1
  _DIAG_CHECKS=()

  local LC_ALL=C issues=0 warnings=0 diag_msg=""
  local install_cmd update_cmd recover_cmd
  install_cmd="$(script_cmd install.sh)"
  if command -v lightxdm-update >/dev/null 2>&1; then
    update_cmd="lightxdm-update"
  else
    update_cmd="$install_cmd --update"
  fi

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
  # below fails on, so a remedy naming either applies once that check passes too; ${dm_wait:-$home_wait} words it. When
  # that check's remedy unmasks a display manager masked for this boot only, they run once it is unmasked: the unit is
  # then enabled, which they disable (and the check fails until they do).
  local dm_unit_what="" dm_unit_fix="" dm_unmask="" dm_wait=""
  if command -v systemctl >/dev/null 2>&1; then
    local enabled_dms=() dm_unit dm_state_content dm_state_unreadable=0 dm_state_bad="" dm_state_dir=""
    dm_state_dir="$(dirname -- "$DM_STATE_FILE")"
    mapfile -t enabled_dms < <(detect_enabled_dms)
    if [[ -L "$dm_state_dir" || -L "$DM_STATE_FILE" ]]; then
      dm_state_bad="$DM_STATE_FILE or its directory is a symlink; lightXDM ignores symlinks"
    elif [[ -e "$dm_state_dir" && ! -d "$dm_state_dir" ]]; then
      dm_state_bad="$dm_state_dir is not a directory"
    elif [[ -e "$DM_STATE_FILE" && ! -f "$DM_STATE_FILE" ]]; then
      dm_state_bad="$DM_STATE_FILE is not a regular file"
    elif [[ -f "$DM_STATE_FILE" && -r "$DM_STATE_FILE" ]]; then
      dm_state_content="$(cat -- "$DM_STATE_FILE")"
      while IFS= read -r dm_unit || [[ -n "$dm_unit" ]]; do
        [[ -n "$dm_unit" ]] || continue
        local dm_short="${dm_unit%.service}"
        if [[ " ${enabled_dms[*]} " != *" $dm_short "* ]] &&
          [[ "$(systemctl is-enabled "$dm_unit" 2>/dev/null || true)" == "enabled" ]]; then
          enabled_dms+=("$dm_short")
        fi
      done < <(recorded_dm_units "$dm_state_content")
    elif pam_path_needs_sudo "$DM_STATE_FILE" 1; then
      dm_state_unreadable=1
    fi
    if ! display_manager_unit_file dm_unit_what dm_unit_fix "" dm_unmask; then
      display_manager_losses dm_unit_what "${enabled_dms[@]}"
      dm_unit_fix="point the unit link directly at a regular file with the same unit name before retrying"
    fi
  fi
  if [[ -n "$dm_unit_what" ]]; then
    dm_wait=" once the Display managers check passes"
    [[ -z "$home_wait" ]] || dm_wait=" once the Home directory and Display managers checks pass"
    [[ -z "$dm_unmask" ]] || dm_wait=" once ${home_wait:+the Home directory check passes and }$dm_unmask is unmasked"
  fi

  local choices_file de="" no_packages="" saved_keyring="" choices_no_keyring=0 choices_kind="not-recorded" choices_parent_rc=0
  local SAVED_CHOICES_DE="" SAVED_CHOICES_NO_PACKAGES="" SAVED_CHOICES_PACKAGES="" SAVED_CHOICES_KEYRING="" SAVED_CHOICES_NO_KEYRING=""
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
      printf -v diag_msg '%s is a symlink; lightXDM keeps its state only in real directories — make it a real directory, then re-run %s%s' "$PATH_ISSUE_AT" "$update_cmd" "$home_wait"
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
    printf -v diag_msg '%s is unreadable; fix permissions on %s' "$choices_file" "$choices_file"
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
  # --recover needs a saved desktop; without one it exits "No saved install choices", so name --de.
  recover_cmd="$install_cmd --recover"
  [[ -n "$de" ]] || recover_cmd+=" --de <id>"
  recover_cmd+="$home_wait"

  local installed_any=0
  if [[ "$choices_kind" != "not-recorded" || -e "$HOME/.wayland-session" || -L "$HOME/.wayland-session" ||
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
    diag_record_check "$json_mode" "Install choices" "ok" "$diag_msg"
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

  # --fix passes its resolved desktop in $2, which can differ from the install choice reported above.
  de="${2:-$de}"
  local template="" expected_mode="" active_launcher=""
  if [[ -n "$de" ]]; then
    if template="$(xinitrc_template "$de" 2>/dev/null)"; then
      local init_wayland_flag=""
      if [[ "${template##*/}" == .wayland-session-* ]]; then
        expected_mode="wayland"
        is_builtin_de_id "$de" || init_wayland_flag=" --wayland"
      else
        expected_mode="x11"
      fi
      if [[ ! -f "$template" ]]; then
        printf -v diag_msg 'missing %s for de=%s — run: %s --init-template%s --de %s%s' "$template" "$de" "$install_cmd" "$init_wayland_flag" "$de" "$home_wait"
        diag_record_check "$json_mode" "Session template" "fail" "$diag_msg"
        issues=$((issues + 1))
      fi
    else
      printf -v diag_msg 'cannot resolve template for de=%s — check ~/.config/lightxdm/ for conflicting .wayland-session-%s and .xinitrc-%s' "$de" "$de" "$de"
      diag_record_check "$json_mode" "Session template" "fail" "$diag_msg"
      issues=$((issues + 1))
    fi
  fi

  local wl="$HOME/.wayland-session" xi="$HOME/.xinitrc"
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
      local diag_err="" cmd_ok=1
      if ! diag_err="$(check_template_syntax "$active_launcher" 2>&1)"; then
        diag_record_check "$json_mode" "Session syntax" "fail" "${diag_err#=> }"
        issues=$((issues + 1))
        cmd_ok=0
      fi
      if ! diag_err="$(check_session_commands "$active_launcher" 2>&1)"; then
        diag_record_check "$json_mode" "Session command" "fail" "${diag_err#=> }"
        issues=$((issues + 1))
        cmd_ok=0
      fi
      if [[ $cmd_ok -eq 1 ]]; then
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
      case "$de" in
        plasma | gnome | xfce | lxqt | lxde | mate | cinnamon | budgie | i3)
          printf -v diag_msg '%s — To fall back to the bundled %s template, move the user template aside: %s' \
            "${tmpl_err#=> }" "$de" "$(move_aside_cmd "$template" .broken)"
          ;;
        *)
          printf -v diag_msg '%s — Fix %s (custom desktop %s has no bundled fallback).' \
            "${tmpl_err#=> }" "$template" "$de"
          ;;
      esac
      diag_record_check "$json_mode" "Session template" "fail" "$diag_msg"
      issues=$((issues + 1))
    elif [[ -n "$active_launcher" && -r "$active_launcher" ]] &&
      [[ "$(sha256sum <"$active_launcher")" != "$(sha256sum <"$template")" ]] &&
      dotfile_unchanged "$active_launcher" "$template"; then
      printf -v diag_msg '%s differs from %s — apply with: %s%s' "$template" "$active_launcher" "$update_cmd" "$home_wait"
      diag_record_check "$json_mode" "Session template" "warn" "$diag_msg"
      warnings=$((warnings + 1))
    fi
  fi

  local syntax_file="" syntax_err="" syntax_issues=()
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
    printf -v diag_msg '%s — inspect or restore with: %s' "${syntax_joined%; }" "$recover_cmd"
    diag_record_check "$json_mode" "Shell syntax" "fail" "$diag_msg"
    issues=$((issues + 1))
  fi

  local SHELL_HOOK_STATUS_LOGIN_SHELL="" SHELL_HOOK_STATUS_KIND="" SHELL_HOOK_STATUS_PATH=""
  local SHELL_HOOK_STATUS_DISPLAY="" SHELL_HOOK_STATUS_STATE="" SHELL_HOOK_STATUS_TEXT=""
  inspect_shell_hook_status
  local login_shell="$SHELL_HOOK_STATUS_LOGIN_SHELL"
  if [[ $installed_any -eq 1 ]]; then
    local doc_hook_kind="$SHELL_HOOK_STATUS_KIND" doc_env_name="" doc_env_val="" doc_hook_display="$SHELL_HOOK_STATUS_DISPLAY"
    # For a refused home (unset, not a directory, or a link main did not follow) the Home directory check says
    # why, and --recover, --fix and --setup-shell, the remedies this check would name, refuse that home too.
    if [[ -n "$home_wait" ]]; then
      doc_hook_kind="refused-home"
    elif [[ "$SHELL_HOOK_STATUS_STATE" == ambiguous ]]; then
      doc_hook_kind="ambiguous"
    fi
    case "$doc_hook_kind" in
      refused-home)
        diag_record_check "$json_mode" "Login shell auto-start" "skipped" "home directory refused; see Home directory"
        ;;
      ambiguous)
        diag_record_check "$json_mode" "Login shell auto-start" "fail" "$SHELL_HOOK_STATUS_TEXT"
        issues=$((issues + 1))
        ;;
      bash)
        case "$SHELL_HOOK_STATUS_STATE" in
          configured)
            printf -v diag_msg '%s via ~/.bash_profile' "$login_shell"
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
              if [[ -n "$de" ]]; then
                printf -v diag_msg '%s TTY1 auto-start block in %s is outdated — refresh with: %s --fix%s (or: %s --setup-shell %s)' \
                  "$doc_hook_kind" "$doc_hook_display" "$install_cmd" "$dm_wait" "$install_cmd" "$doc_hook_kind"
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
            diag_record_check "$json_mode" "Login shell auto-start" "ok" "$diag_msg"
            ;;
          malformed)
            printf -v diag_msg '%s TTY1 auto-start markers in %s are incomplete or malformed — remove broken markers in %s before running: %s --setup-shell %s' \
              "$doc_hook_kind" "$doc_hook_display" "$doc_hook_display" "$install_cmd" "$doc_hook_kind"
            diag_record_check "$json_mode" "Login shell auto-start" "fail" "$diag_msg"
            issues=$((issues + 1))
            ;;
          symlink | not-regular | unreadable | unsearchable | refused-symlink-dir)
            printf -v diag_msg '%s shell hook at %s cannot be trusted or read (%s) — inspect %s and configure with: %s --setup-shell %s' \
              "$doc_hook_kind" "$doc_hook_display" "$SHELL_HOOK_STATUS_STATE" "$doc_hook_display" "$install_cmd" "$doc_hook_kind"
            diag_record_check "$json_mode" "Login shell auto-start" "fail" "$diag_msg"
            issues=$((issues + 1))
            ;;
          *)
            if validate_setup_shell "$doc_hook_kind" 0 >/dev/null 2>&1; then
              if [[ -n "$de" ]]; then
                printf -v diag_msg '%s login shell lacks TTY1 auto-start block in %s — run: %s --setup-shell %s (or: %s --fix%s)' \
                  "$doc_hook_kind" "$doc_hook_display" "$install_cmd" "$doc_hook_kind" "$install_cmd" "$dm_wait"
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
        printf -v diag_msg '%s does not read ~/.bash_profile — verify TTY1 auto-start block per %s' "$login_shell" "$(doc_path startx-autologin.md)"
        diag_record_check "$json_mode" "Login shell auto-start" "warn" "$diag_msg"
        warnings=$((warnings + 1))
        ;;
    esac
  fi

  # Plasma, GNOME and a uwsm-managed compositor run as systemd user services, so a crash is in the user journal
  # already: the pause advice and the recent-launch warning name it for them. The saved desktop or the active
  # launcher's last exec line tells: a bundled launcher's command names its desktop when none is saved, and uwsm start
  # counts with any target (unwrap_uwsm_start_exec fails on default and select). As in the other exec-line parsers,
  # read -a joins a path's printf %q escapes as the shell does (it fails on a trailing backslash, but keeps the words).
  local pause_line="" pause_exec="" pause_words=() pause_names pause_user_log=""
  if [[ "$active_launcher" == "$wl" && -r "$wl" ]]; then
    while IFS= read -r pause_line || [[ -n "$pause_line" ]]; do
      [[ "$pause_line" != "exec "* ]] || pause_exec="${pause_line#exec }"
    done <"$wl"
  fi
  # shellcheck disable=SC2162
  read -a pause_words <<<"$pause_exec" || :
  pause_names=" ${pause_words[*]##*/} "
  if [[ "$de" == plasma || "$de" == gnome || "$pause_names" == *" gnome-session "* || "$pause_names" == *" startplasma-wayland "* ||
    ( ( "${pause_words[0]:-}" == uwsm || "${pause_words[0]:-}" == */uwsm ) && "${pause_words[1]:-}" == start ) ]]; then
    pause_user_log="check journalctl --user -b (-b -1 after a reboot); "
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
    # the permission fix comes first, as touching session-journal needs it too.
    # shellcheck disable=SC2088 # literal home-relative display path for user instructions
    local PAUSE_RESUME="" PAUSE_FIRST="" pause_head='~/.config/lightxdm/no-autostart disables TTY1 auto-start' pause_first=""
    pause_marker_remedy
    if [[ -n "$PAUSE_FIRST" ]]; then
      pause_head+=" and $HOME/.config/lightxdm is not writable$PERM_OWNER"
      pause_first="first $PAUSE_FIRST; "
    fi
    if [[ -e "$HOME/.config/lightxdm/session-journal" ]]; then
      diag_record_check "$json_mode" "Auto-start pause" "fail" "$pause_head — ${pause_first}${pause_user_log}check logs: journalctl -b -t lightxdm, then resume: $PAUSE_RESUME"
    elif [[ "$expected_mode" == x11 || ( -z "$expected_mode" && "$active_launcher" == "$xi" ) ]]; then
      # shellcheck disable=SC2088 # literal home-relative display path for user instructions
      local pause_xorg_log='~/.local/share/xorg/Xorg.0.log'
      if [[ -n "${XDG_DATA_HOME:-}" && "${XDG_DATA_HOME}" == /* ]]; then
        pause_xorg_log="${XDG_DATA_HOME%/}/xorg/Xorg.0.log"
      fi
      printf -v diag_msg '%s — %scheck %s (or enable journal capture for next start: touch ~/.config/lightxdm/session-journal), then resume: %s' "$pause_head" "$pause_first" "$pause_xorg_log" "$PAUSE_RESUME"
      diag_record_check "$json_mode" "Auto-start pause" "fail" "$diag_msg"
    else
      diag_record_check "$json_mode" "Auto-start pause" "fail" "$pause_head — ${pause_first}${pause_user_log}session journal capture is off (enable for next start: touch ~/.config/lightxdm/session-journal), then resume: $PAUSE_RESUME"
    fi
    issues=$((issues + 1))
  else
    local attempts_file
    attempts_file="$(user_state_file startx-attempts)"
    local recent_count=0
    if state_path_is_safe "$attempts_file" && [[ -f "$attempts_file" && ! -L "$attempts_file" && -r "$attempts_file" ]]; then
      local now attempt_lines=() attempt_ts
      printf -v now '%(%s)T' -1
      mapfile -t attempt_lines 2>/dev/null <"$attempts_file" || :
      for attempt_ts in "${attempt_lines[@]}"; do
        if [[ -n "$attempt_ts" && ${#attempt_ts} -le 18 && "$attempt_ts" != *[!0123456789]* ]] &&
          ((now - 10#$attempt_ts >= 0 && now - 10#$attempt_ts <= 30)); then
          recent_count=$((recent_count + 1))
        fi
      done
    fi
    if [[ $recent_count -gt 0 ]]; then
      printf -v diag_msg '%d launch attempt(s) in last 30s — %scheck journalctl -b -t lightxdm or touch ~/.config/lightxdm/session-journal' "$recent_count" "$pause_user_log"
      diag_record_check "$json_mode" "Auto-start status" "warn" "$diag_msg"
      warnings=$((warnings + 1))
    else
      diag_record_check "$json_mode" "Auto-start status" "ok" "not paused"
    fi
  fi

  local pending_files=() candidates=() candidate_dot gpg_entry entry_error=""
  gpg_entry="$(gpg_autostart_file 2>&1)" || { entry_error="${gpg_entry#=> }"; gpg_entry=""; }
  dotfile_update_targets candidates "${HOME%/}" "$gpg_entry"
  for candidate_dot in "${candidates[@]}"; do
    home_target_parent_is_safe "$candidate_dot" || continue
    if [[ -e "${candidate_dot}.lightxdm-new" || -L "${candidate_dot}.lightxdm-new" ]]; then
      pending_files+=("${candidate_dot}.lightxdm-new")
    fi
  done
  if [[ ${#pending_files[@]} -gt 0 ]]; then
    printf -v diag_msg '%s — review with: %s --dotfile-updates diff%s (or accept/dismiss/interactive)' "${pending_files[*]}" "$install_cmd" "$home_wait"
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
  local doc_dot_idx DOTFILE_STATUS_STATE="" DOTFILE_STATUS_SYMLINK_TARGET=""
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
    # --update needs a saved desktop; without one, a plain install records it and refreshes the same files.
    local outdated_cmd="$update_cmd$home_wait"
    [[ -n "$de" ]] || outdated_cmd="$install_cmd --no-packages --de <id>${dm_wait:-$home_wait}"
    printf -v diag_msg '%s — refresh with: %s' "${outdated_files[*]}" "$outdated_cmd"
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
      helper_restore_cmd="$install_cmd --fix"
      [[ -n "$de" ]] || helper_restore_cmd+=" --de <id>"
      helper_restore_cmd+="$dm_wait"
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
  # Name the path at fault: PATH_ISSUE_AT can be ~/.local, ~/.local/state or $XDG_STATE_HOME above the record's dir.
  if [[ $record_parent_rc -eq 1 && "$PATH_ISSUE_AT" != "$record_dir" ]]; then
    printf -v diag_msg '%s is a symlink; lightXDM ignores symlinks' "$PATH_ISSUE_AT"
    diag_record_check "$json_mode" "Dotfile record" "fail" "$diag_msg"
    issues=$((issues + 1))
  elif [[ $record_parent_rc -eq 1 || -L "$record_file" ]]; then
    printf -v diag_msg '%s or its directory is a symlink; lightXDM ignores symlinks' "$record_file"
    diag_record_check "$json_mode" "Dotfile record" "fail" "$diag_msg"
    issues=$((issues + 1))
  elif [[ $record_parent_rc -eq 2 || ( -e "$record_dir" && ! -d "$record_dir" ) ]]; then
    printf -v diag_msg '%s is not a directory' "${PATH_ISSUE_AT:-$record_dir}"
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
    printf -v diag_msg '%s is unreadable' "$record_file"
    diag_record_check "$json_mode" "Dotfile record" "fail" "$diag_msg"
    issues=$((issues + 1))
  fi

  local GPG_SETUP_STATUS_PATH="" GPG_SETUP_STATUS_DISPLAY="" GPG_SETUP_STATUS_STATE=""
  local GPG_SETUP_STATUS_PINENTRY="" GPG_SETUP_STATUS_PINENTRY_OK="null" GPG_SETUP_STATUS_SSH="null"
  local GPG_SETUP_STATUS_TEXT="" GPG_SETUP_STATUS_BACKEND="" GPG_SETUP_STATUS_PIN_OUTSIDE=0 GPG_SETUP_STATUS_PIN_OVERRIDDEN=0
  local GPG_SETUP_STATUS_PIN_BARE=0 GPG_SETUP_STATUS_PIN_OUTSIDE_OK=0 GPG_SETUP_STATUS_SSH_BAD=0
  inspect_gpg_setup_status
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
      else
        local gpg_fix="rerun: $install_cmd --setup-gpg auto$home_wait"
        # --setup-gpg leaves the file untouched while any pinentry-program line lies outside the block. While the
        # block's own line is the one gpg-agent runs, that outside line applies only once the block is gone, which
        # helps only when it names an executable file.
        if [[ "$GPG_SETUP_STATUS_PIN_OVERRIDDEN" == 0 && "$GPG_SETUP_STATUS_PIN_OUTSIDE_OK" == 1 ]]; then
          gpg_fix="drop lightXDM's block ($install_cmd --setup-gpg remove$home_wait) so the pinentry-program line outside it applies"
        elif [[ "$GPG_SETUP_STATUS_PIN_OUTSIDE" == 1 ]]; then
          gpg_fix="fix or remove the pinentry-program line outside the lightXDM block"
        fi
        printf -v diag_msg '%s pinentry-program missing or not executable (%s) — install pinentry or %s' \
          "$GPG_SETUP_STATUS_PATH" "${GPG_SETUP_STATUS_PINENTRY:-unset}" "$gpg_fix"
        diag_record_check "$json_mode" "GPG agent setup" "fail" "$diag_msg"
        issues=$((issues + 1))
      fi
      ;;
    malformed)
      printf -v diag_msg 'incomplete lightXDM GPG markers in %s — remove them before rerunning: %s --setup-gpg auto%s' \
        "$GPG_SETUP_STATUS_PATH" "$install_cmd" "$home_wait"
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

  local pam_record="" pam_expected="" pam_mismatch=0 keyring_configured=0 builtin_backend=""
  builtin_backend="$(builtin_de_keyring_backend "$de" 2>/dev/null || true)"
  if pam_record="$(read_pam_state_file "$PAM_KEYRING_STATE" 1 2>/dev/null)"; then
    case "$pam_record" in
      gnome | kwallet)
        if [[ -n "$builtin_backend" && "$pam_record" != "$builtin_backend" ]]; then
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
  elif [[ -L "$(dirname -- "$PAM_KEYRING_STATE")" || -L "$PAM_KEYRING_STATE" ]]; then
    printf -v diag_msg '%s or its directory is a symlink; lightXDM ignores symlinks' "$PAM_KEYRING_STATE"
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
    local missing_gnome missing_kwallet has_gnome_line=0 has_kwallet_line=0 has_gnome_session_line=0
    missing_gnome="$(pam_lines_to_add "pam_gnome_keyring.so" "$PAM_GNOME_KEYRING_AUTH" "$PAM_GNOME_KEYRING_SESSION" "" 1 || true)"
    missing_kwallet="$(pam_lines_to_add "pam_kwallet5.so" "$PAM_KWALLET_AUTH" "$PAM_KWALLET_SESSION" "" 1 || true)"
    pam_has_keyring_rule pam_gnome_keyring.so <<<"$login_content" && has_gnome_line=1
    pam_has_keyring_rule pam_kwallet5.so <<<"$login_content" && has_kwallet_line=1
    if grep -Fxq -- '# lightXDM: GNOME on TTY1 needs a wayland session type (uninstall.sh removes this)' <<<"$login_content" ||
      grep -Fxq -- 'session    [success=2 default=ignore] pam_succeed_if.so quiet tty notin tty1:/dev/tty1' <<<"$login_content" ||
      grep -Fxq -- "session    optional   pam_env.so readenv=0 user_readenv=0 conffile=$GNOME_SESSION_TYPE_DEST" <<<"$login_content"; then
      has_gnome_session_line=1
    fi

    if [[ -e "${LOGIN_FILE}.pacnew" || -L "${LOGIN_FILE}.pacnew" ]] &&
      { [[ -n "$pam_expected" || $has_gnome_line -eq 1 || $has_kwallet_line -eq 1 || $has_gnome_session_line -eq 1 ||
        -e "$GNOME_SESSION_TYPE_DEST" || -L "$GNOME_SESSION_TYPE_DEST" ]]; }; then
      # As --update decides (start_update_run): pacman's log can rule out a merge.
      if login_file_replaced_by_package 1 && { login_pacnew_logged 1 || [[ $? -ne 1 ]]; }; then
        if [[ -n "$de" ]]; then
          printf -v diag_msg '%s appears replaced by package upgrade while %s.pacnew exists — restore with: %s%s or %s %s' \
            "$LOGIN_FILE" "$LOGIN_FILE" "$update_cmd" "$home_wait" "$install_cmd" "$(pam_restore_hint "$de" "$pam_expected")"
        else
          printf -v diag_msg '%s appears replaced by package upgrade while %s.pacnew exists — restore with: %s %s' \
            "$LOGIN_FILE" "$LOGIN_FILE" "$install_cmd" "$(pam_restore_hint "$de" "$pam_expected")"
        fi
        diag_record_check "$json_mode" "PAM .pacnew" "fail" "$diag_msg"
        issues=$((issues + 1))
      else
        printf -v diag_msg '%s.pacnew waiting — merge carefully without dropping lightXDM PAM lines' "$LOGIN_FILE"
        diag_record_check "$json_mode" "PAM .pacnew" "warn" "$diag_msg"
        warnings=$((warnings + 1))
      fi
    fi

    local keyring_issue=0
    if [[ "$pam_expected" == gnome && -n "$missing_gnome" ]]; then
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
      local partial_backend="$pam_expected"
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

    if [[ -n "$builtin_backend" ]]; then
      if [[ "$builtin_backend" != gnome && $has_gnome_line -eq 1 && -n "$missing_gnome" ]]; then
        printf -v diag_msg 'partial gnome PAM lines in %s do not belong to de=%s (%s) — remove or complete them manually if unneeded' \
          "$LOGIN_FILE" "$de" "$builtin_backend"
        diag_record_check "$json_mode" "PAM foreign keyring" "warn" "$diag_msg"
        warnings=$((warnings + 1))
      fi
      if [[ "$builtin_backend" != kwallet && $has_kwallet_line -eq 1 && -n "$missing_kwallet" ]]; then
        printf -v diag_msg 'partial kwallet PAM lines in %s do not belong to de=%s (%s) — remove or complete them manually if unneeded' \
          "$LOGIN_FILE" "$de" "$builtin_backend"
        diag_record_check "$json_mode" "PAM foreign keyring" "warn" "$diag_msg"
        warnings=$((warnings + 1))
      fi
    fi

    local missing_keyring_mods=()
    if [[ -z "$missing_gnome" ]]; then
      keyring_configured=1
      if [[ ! -e "${SESSION_ROOT:-}/usr/lib/security/pam_gnome_keyring.so" ]]; then
        missing_keyring_mods+=("${SESSION_ROOT:-}/usr/lib/security/pam_gnome_keyring.so missing — install gnome-keyring")
      fi
    fi
    if [[ -z "$missing_kwallet" ]]; then
      keyring_configured=1
      if [[ ! -e "${SESSION_ROOT:-}/usr/lib/security/pam_kwallet5.so" ]]; then
        missing_keyring_mods+=("${SESSION_ROOT:-}/usr/lib/security/pam_kwallet5.so missing — install kwallet-pam")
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
    if [[ $keyring_issue -eq 0 && $keyring_configured -eq 1 ]]; then
      diag_record_check "$json_mode" "PAM keyring" "ok" "$LOGIN_FILE"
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
      elif [[ -n "$pam_expected" ]]; then
        expected_backend="$pam_expected"
      fi
    fi
    if [[ "$expected_backend" == gnome ]]; then
      local gnome_default_file="${XDG_DATA_HOME:-$HOME/.local/share}/keyrings/default"
      if [[ -e "$gnome_default_file" || -L "$gnome_default_file" ]]; then
        local gnome_def=""
        if [[ -f "$gnome_default_file" && -r "$gnome_default_file" ]]; then
          IFS=$' \t\r\n' read -r gnome_def <"$gnome_default_file" || true
        fi
        if [[ "$gnome_def" != "login" ]]; then
          printf -v diag_msg 'default keyring is "%s" (PAM unlocks login) — make login the default (seahorse, or echo login > %s)' \
            "${gnome_def:-empty}" "$gnome_default_file"
          diag_record_check "$json_mode" "Default keyring" "warn" "$diag_msg"
          warnings=$((warnings + 1))
        fi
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
    fi

    local GNOME_PAM_STATUS_ID="" GNOME_PAM_STATUS_MSG="" GNOME_PAM_REQUIRED=0
    inspect_gnome_pam_status "$login_content" "$real_user" "$de"
    case "$GNOME_PAM_STATUS_ID" in
      configured)
        diag_record_check "$json_mode" "PAM GNOME session type" "ok" "$GNOME_SESSION_TYPE_DEST"
        ;;
      stale-non-gnome)
        # The message ends with its --fix remedy.
        diag_record_check "$json_mode" "PAM GNOME session type" "warn" "$GNOME_PAM_STATUS_MSG${dm_wait:-$home_wait}"
        warnings=$((warnings + 1))
        ;;
      other-user)
        if [[ -z "$de" || $GNOME_PAM_REQUIRED -eq 1 ]]; then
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
          printf -v diag_msg 'missing %s referenced by %s — fix with: %s --fix%s' "$GNOME_SESSION_TYPE_DEST" "$LOGIN_FILE" "$install_cmd" "${dm_wait:-$home_wait}"
        fi
        diag_record_check "$json_mode" "PAM GNOME session type" "fail" "$diag_msg"
        issues=$((issues + 1))
        ;;
      edited-block)
        if [[ -z "$de" || $GNOME_PAM_REQUIRED -eq 1 ]]; then
          printf -v diag_msg "incomplete GNOME session-type block in %s — remove lightXDM's GNOME lines by hand or restore %s.lightxdm.bak, then restore with: %s %s" \
            "$LOGIN_FILE" "$LOGIN_FILE" "$install_cmd" "$(gnome_pam_restore_cmd "$de")"
        else
          printf -v diag_msg "incomplete GNOME session-type block in %s — remove lightXDM's GNOME lines by hand or restore %s.lightxdm.bak, then fix with: %s --fix%s" \
            "$LOGIN_FILE" "$LOGIN_FILE" "$install_cmd" "${dm_wait:-$home_wait}"
        fi
        diag_record_check "$json_mode" "PAM GNOME session type" "fail" "$diag_msg"
        issues=$((issues + 1))
        ;;
      file-without-block)
        if [[ $GNOME_PAM_REQUIRED -eq 1 ]]; then
          printf -v diag_msg '%s — restore PAM block with: %s %s' "$GNOME_PAM_STATUS_MSG" "$install_cmd" "$(gnome_pam_restore_cmd "$de")"
          diag_record_check "$json_mode" "PAM GNOME session type" "fail" "$diag_msg"
          issues=$((issues + 1))
        elif [[ -z "$de" ]]; then
          printf -v diag_msg '%s — restore PAM block with: %s %s' "$GNOME_PAM_STATUS_MSG" "$install_cmd" "$(gnome_pam_restore_cmd "$de")"
          diag_record_check "$json_mode" "PAM GNOME session type" "warn" "$diag_msg"
          warnings=$((warnings + 1))
        else
          printf -v diag_msg '%s — fix with: %s --fix%s' "$GNOME_PAM_STATUS_MSG" "$install_cmd" "${dm_wait:-$home_wait}"
          diag_record_check "$json_mode" "PAM GNOME session type" "warn" "$diag_msg"
          warnings=$((warnings + 1))
        fi
        ;;
      unknown-needs-root)
        if [[ $GNOME_PAM_REQUIRED -eq 1 ]]; then
          printf -v diag_msg 'GNOME Wayland session-type PAM block missing from %s; %s: %s — fix with: %s %s' \
            "$LOGIN_FILE" "$GNOME_SESSION_TYPE_DEST" "$GNOME_PAM_STATUS_MSG" "$install_cmd" "$(gnome_pam_restore_cmd "$de")"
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
          printf -v diag_msg 'GNOME Wayland session-type PAM block missing from %s — fix with: %s %s' "$LOGIN_FILE" "$install_cmd" "$(gnome_pam_restore_cmd "$de")"
          diag_record_check "$json_mode" "PAM GNOME session type" "fail" "$diag_msg"
          issues=$((issues + 1))
        fi
        ;;
    esac

    local pam_backup="${LOGIN_FILE}.lightxdm.bak"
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
    elif [[ ${#enabled_dms[@]} -gt 0 ]]; then
      local dm_disable_units="" dm_relink="" dm_relink_unit dm_relink_target=""
      printf -v dm_disable_units '%s.service ' "${enabled_dms[@]}"
      # Like --fix, the manual command links external unit files back after disabling them.
      # Only the install and --fix record the units for uninstall.
      for dm_relink_unit in "${enabled_dms[@]}"; do
        ! linked_unit_file "$dm_relink_unit.service" "" dm_relink_target || printf -v dm_relink '%s %q' "$dm_relink" "$dm_relink_target"
      done
      [[ -z "$dm_relink" ]] || dm_relink=" && sudo systemctl link --$dm_relink"
      # --fix records the unit so uninstall.sh can re-enable it; it needs a saved desktop.
      if [[ -n "$de" ]]; then
        printf -v diag_msg '%s enabled — disable with: %s --fix%s (or: sudo systemctl disable %s%s)' "${enabled_dms[*]}" "$install_cmd" "$home_wait" "${dm_disable_units% }" "$dm_relink"
      else
        printf -v diag_msg '%s enabled — disable with: sudo systemctl disable %s%s' "${enabled_dms[*]}" "${dm_disable_units% }" "$dm_relink"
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

  local autologin_out auto_line auto_state="disabled" auto_user="" auto_warnings=() auto_notes=()
  local auto_needs_root=0 auto_login_needs_root=0 auto_other_notes=() auto_warn
  autologin_out="$(env OVERRIDE_DIR="$AUTOLOGIN_DROPIN_DIR" LOGIN_FILE="$LOGIN_FILE" bash "$SCRIPT_DIR/enable-autologin.sh" --status 2>&1 || true)"
  while IFS= read -r auto_line || [[ -n "$auto_line" ]]; do
    [[ -n "$auto_line" ]] || continue
    if [[ "$auto_line" =~ ^enabled\ for\ ([^[:space:]]+)\ \(.*\)$ ]]; then
      auto_state="enabled"
      auto_user="${BASH_REMATCH[1]}"
    elif [[ "$auto_line" == disabled ]]; then
      auto_state="disabled"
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
      auto_details+=("managed by systemd-homed; its home may not unlock with passwordless autologin — switch with: $(script_cmd install.sh) --login-mode password")
    fi
    if [[ $has_keyring_auto_warn -eq 0 && ( -n "$pam_expected" || $keyring_configured -eq 1 ) ]]; then
      if [[ ${#auto_details[@]} -eq 0 && $auto_needs_root -eq 0 && ${#auto_other_notes[@]} -eq 0 ]]; then
        printf -v diag_msg 'enabled for %s while PAM keyring is configured; autologin leaves keyring locked — disable with: sudo %s --disable' "$auto_user" "$(script_cmd enable-autologin.sh)"
        diag_record_check "$json_mode" "Autologin" "warn" "$diag_msg"
        warnings=$((warnings + 1))
        auto_state="handled"
      else
        auto_details+=("PAM keyring is configured; autologin leaves keyring locked — disable with: sudo $(script_cmd enable-autologin.sh) --disable")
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
        diag_record_check "$json_mode" "Autologin" "warn" "$diag_msg"
        warnings=$((warnings + 1))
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
      diag_record_check "$json_mode" "Autologin" "warn" "$diag_msg"
      warnings=$((warnings + 1))
    else
      diag_record_check "$json_mode" "Autologin" "ok" "disabled"
    fi
  fi

  if ! check_console_keymap diag_msg "$de" "$expected_mode"; then
    diag_record_check "$json_mode" "Console keymap" "warn" "$diag_msg"
    warnings=$((warnings + 1))
  fi

  local missing_locale=""
  if ! check_system_locale missing_locale; then
    printf -v diag_msg "locale '%s' not generated — uncomment it in /etc/locale.gen, then sudo locale-gen" "$missing_locale"
    diag_record_check "$json_mode" "System locale" "warn" "$diag_msg"
    warnings=$((warnings + 1))
  fi

  if ! check_kernel_modules diag_msg; then
    diag_record_check "$json_mode" "Kernel modules" "warn" "$diag_msg"
    warnings=$((warnings + 1))
  fi

  local doctor_wayland_target=0
  if [[ -n "$de" ]]; then
    is_wayland_target "$de" && doctor_wayland_target=1
  elif [[ "$active_launcher" == "$wl" ]]; then
    doctor_wayland_target=1
  fi
  if [[ $doctor_wayland_target -eq 1 ]] && nvidia_drm_modeset_is_off; then
    printf -v diag_msg 'nvidia_drm modeset is off — add nvidia_drm.modeset=1 to the kernel command line or an options line in /etc/modprobe.d'
    diag_record_check "$json_mode" "NVIDIA DRM modeset" "warn" "$diag_msg"
    warnings=$((warnings + 1))
  fi

  local doctor_x11_target=0
  if [[ -n "$de" ]]; then
    is_x11_target "$de" && doctor_x11_target=1
  elif [[ "$expected_mode" == x11 || "$active_launcher" == "$xi" ]]; then
    doctor_x11_target=1
  fi
  if [[ $doctor_x11_target -eq 1 ]] && ! check_xauthority diag_msg; then
    diag_record_check "$json_mode" "Xauthority" "warn" "$diag_msg"
    warnings=$((warnings + 1))
  fi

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
    local healthy_bool="false" doc_status="fail"
    if [[ $issues -eq 0 ]]; then
      healthy_bool="true"
      if [[ $warnings -gt 0 ]]; then
        doc_status="warn"
      else
        doc_status="pass"
      fi
    fi
    printf '{\n'
    printf '  "mode": "doctor",\n'
    printf '  "healthy": %s,\n' "$healthy_bool"
    printf '  "status": %s,\n' "$(json_str "$doc_status")"
    printf '  "issues": %d,\n' "$issues"
    printf '  "warnings": %d,\n' "$warnings"
    printf '  "de": %s,\n' "$(json_str_or_null "$de")"
    printf '  "summary": %s,\n' "$(json_str "$summary_msg")"
    if [[ ${#_DIAG_CHECKS[@]} -gt 0 ]]; then
      print_diag_checks_json "${_DIAG_CHECKS[@]}"
    else
      print_diag_checks_json
    fi
    printf '}\n'
  else
    printf '%s\n' "$summary_msg"
  fi
  [[ $issues -eq 0 ]]
}

# Resolve and validate the target desktop and session template for --recover and --fix.
validate_repair_target_de() {
  local caller_flag="$1" target_de="$2" template="" is_builtin=0
  if [[ -z "$target_de" ]]; then
    target_de="$(saved_install_de)" || return 1
  fi
  case "$target_de" in
    plasma | gnome | xfce | lxqt | lxde | mate | cinnamon | budgie | i3) is_builtin=1 ;;
    *)
      if [[ -z "$target_de" || "$target_de" == *[!abcdefghijklmnopqrstuvwxyz0123456789_-]* ]]; then
        log "Unsupported desktop environment for $caller_flag: $target_de"
        return 1
      fi
      ;;
  esac

  template="$(xinitrc_template "$target_de")" || return 1
  if [[ ! -f "$template" ]]; then
    local init_wayland_flag=""
    [[ "${template##*/}" == .wayland-session-* ]] && ! is_builtin_de_id "$target_de" && init_wayland_flag=" --wayland"
    log "Missing session template for $target_de: $template"
    log "Create a custom template first with: $(script_cmd install.sh) --init-template${init_wayland_flag} --de $target_de"
    return 1
  fi
  if ! check_template_syntax "$template" ||
    ! check_template_not_self "$target_de" "$template" ||
    ! check_session_commands "$template"; then
    if [[ "$template" == "$HOME/.config/lightxdm/"* ]]; then
      if [[ $is_builtin -eq 1 ]]; then
        log "To fall back to the bundled $target_de template, move the user template aside and re-run $caller_flag: $(move_aside_cmd "$template" .broken)"
      else
        log "Fix $template and re-run $caller_flag (custom desktop $target_de has no bundled fallback)."
      fi
    fi
    return 1
  fi
  REPAIR_TARGET_DE="$target_de"
  REPAIR_TEMPLATE="$template"
}

# Set PAUSE_RESUME to the command that clears the TTY1 pause marker and PAUSE_FIRST to the permission fix it needs
# first ("" when none): rm cannot delete a real directory there, so it is moved aside, empty or not, and neither works
# in a ~/.config/lightxdm lightXDM cannot write (perm_fix also sets PERM_OWNER).
pause_marker_remedy() {
  local marker="$HOME/.config/lightxdm/no-autostart"
  PAUSE_RESUME="rm ~/.config/lightxdm/no-autostart" PAUSE_FIRST=""
  if [[ -d "$marker" && ! -L "$marker" ]]; then
    printf -v PAUSE_RESUME 'mv -- %q %q' "$marker" "$marker.lightxdm-moved"
  fi
  if [[ ! -w "${marker%/*}" ]]; then
    perm_fix u+rwx "${marker%/*}"
    PAUSE_FIRST="fix permissions on ${marker%/*}${PERM_FIX:+ ($PERM_FIX)}"
  fi
}

# Refuse a pause marker run_recover could not delete before --recover or --fix changes anything, naming the remedy
# --doctor gives. run_recover leaves a marker in a symlinked config directory alone, so that one passes.
check_pause_marker_removable() {
  local marker="$HOME/.config/lightxdm/no-autostart" PAUSE_RESUME="" PAUSE_FIRST=""
  [[ ( -e "$marker" || -L "$marker" ) && ! -L "$HOME/.config" && ! -L "$HOME/.config/lightxdm" ]] || return 0
  check_dotfile_dir_writable "$marker" || return 1
  if [[ -d "$marker" && ! -L "$marker" ]]; then
    pause_marker_remedy
    log "ERROR: $marker is a directory; move it aside, then re-run: $PAUSE_RESUME"
    return 1
  fi
}

# Recover user session dotfiles and clear boot-loop pauses cleanly without sudo or package changes.
run_recover() {
  local LC_ALL=C target_de="$1" preview="${2:-0}" setup_shell="${3:-}" resolved_setup_shell=""
  local REPAIR_TARGET_DE="" REPAIR_TEMPLATE=""
  validate_repair_target_de "--recover" "$target_de" || return 1
  target_de="$REPAIR_TARGET_DE"
  if [[ -n "$setup_shell" ]]; then
    if [[ "$setup_shell" == "remove" ]]; then
      log "--setup-shell remove must be run standalone (not combined with --recover)."
      return 1
    fi
    validate_setup_shell "$setup_shell" "$preview" || return 1
    resolved_setup_shell="$(resolve_setup_shell "$setup_shell")" || return 1
  fi
  check_pause_marker_removable || return 1

  # Force fresh preservation/restoration semantics in copy_dotfile rather than --update skipping edits.
  local UPDATE_RUN=0
  if [[ $preview -eq 1 ]]; then
    printf 'Recovering lightXDM home session for de=%s (dry run; no files changed)\n' "$target_de"
  else
    log "Recovering lightXDM home session dotfiles for $target_de (preserving any existing originals/edits)..."
  fi
  copy_dotfiles "$target_de" "$preview" || return 1

  local candidates=() candidate_dot gpg_entry
  gpg_entry="$(gpg_autostart_file)" || return 1
  dotfile_update_targets candidates "${HOME%/}" "$gpg_entry"
  for candidate_dot in "${candidates[@]}"; do
    if ! home_target_parent_is_safe "$candidate_dot"; then
      log "WARNING: Refusing to modify ${candidate_dot}.lightxdm-new inside unsafe directory $PATH_ISSUE_AT."
      continue
    fi
    if [[ -e "${candidate_dot}.lightxdm-new" || -L "${candidate_dot}.lightxdm-new" ]]; then
      if [[ $preview -eq 1 ]]; then
        printf 'Remove pending update: %s.lightxdm-new\n' "$candidate_dot"
      else
        rm -f -- "${candidate_dot}.lightxdm-new" || log "WARNING: could not remove ${candidate_dot}.lightxdm-new; remove it by hand."
      fi
    fi
  done

  local pause_marker="$HOME/.config/lightxdm/no-autostart"
  if [[ -e "$pause_marker" || -L "$pause_marker" ]]; then
    if [[ -L "$HOME/.config" || -L "$HOME/.config/lightxdm" ]]; then
      log "WARNING: Refusing to modify $pause_marker inside a symlinked config directory."
    elif [[ $preview -eq 1 ]]; then
      printf 'Remove auto-start pause marker: %s\n' "$pause_marker"
    else
      rm -f -- "$pause_marker" || return 1
      log "Removed auto-start pause marker $pause_marker"
    fi
  fi

  local attempts_file attempts_parent_rc=0
  attempts_file="$(user_state_file startx-attempts)"
  if [[ -e "$attempts_file" || -L "$attempts_file" ]]; then
    state_path_is_safe "$attempts_file" || attempts_parent_rc=$?
    if [[ $attempts_parent_rc -eq 1 ]]; then
      log "WARNING: Refusing to clear $attempts_file inside a symlinked state directory."
    elif [[ $attempts_parent_rc -eq 2 ]]; then
      log "WARNING: Refusing to clear $attempts_file inside a non-directory state path."
    elif [[ $preview -eq 1 ]]; then
      printf 'Clear crash-loop attempt counter: %s\n' "$attempts_file"
    else
      rm -f -- "$attempts_file" || log "WARNING: could not clear the crash-loop attempt counter $attempts_file; remove it by hand."
    fi
  fi

  if [[ -n "$setup_shell" ]]; then
    apply_shell_hook "$setup_shell" "$preview" || return 1
  fi

  local SHELL_HOOK_STATUS_LOGIN_SHELL="" SHELL_HOOK_STATUS_KIND="" SHELL_HOOK_STATUS_PATH=""
  local SHELL_HOOK_STATUS_DISPLAY="" SHELL_HOOK_STATUS_STATE="" SHELL_HOOK_STATUS_TEXT=""
  inspect_shell_hook_status
  local login_shell="$SHELL_HOOK_STATUS_LOGIN_SHELL"
  if [[ ( "$SHELL_HOOK_STATUS_KIND" == "zsh" || "$SHELL_HOOK_STATUS_KIND" == "fish" ) && "$resolved_setup_shell" != "$SHELL_HOOK_STATUS_KIND" ]]; then
    case "$SHELL_HOOK_STATUS_STATE" in
      outside-home)
        log "Note: Login shell is $login_shell with configured shell directory outside \$HOME; move it inside \$HOME or add the TTY1 snippet manually ($(script_cmd install.sh) --shell-snippet $SHELL_HOOK_STATUS_KIND)."
        ;;
      custom) ;;
      ambiguous) log "Note: $SHELL_HOOK_STATUS_TEXT" ;;
      managed)
        if ! managed_shell_hook_is_current "$SHELL_HOOK_STATUS_KIND" "$SHELL_HOOK_STATUS_PATH"; then
          log "Note: Login shell is $login_shell with an older managed TTY1 hook in $SHELL_HOOK_STATUS_DISPLAY; update it with: $(script_cmd install.sh) --setup-shell $SHELL_HOOK_STATUS_KIND"
        fi
        ;;
      symlink | malformed | not-regular | unreadable | unsearchable | refused-symlink-dir)
        log "Note: Login shell is $login_shell and shell hook at $SHELL_HOOK_STATUS_DISPLAY cannot be trusted or read ($SHELL_HOOK_STATUS_STATE); inspect it and update with: $(script_cmd install.sh) --setup-shell $SHELL_HOOK_STATUS_KIND"
        ;;
      *)
        if validate_setup_shell "$SHELL_HOOK_STATUS_KIND" 0 >/dev/null 2>&1; then
          log "Note: Login shell is $login_shell without a TTY1 trigger in $SHELL_HOOK_STATUS_DISPLAY; run: $(script_cmd install.sh) --setup-shell $SHELL_HOOK_STATUS_KIND"
        else
          log "Note: Login shell is $login_shell without a TTY1 trigger in $SHELL_HOOK_STATUS_DISPLAY; add the block printed by: $(script_cmd install.sh) --shell-snippet $SHELL_HOOK_STATUS_KIND"
        fi
        ;;
    esac
  fi

  if [[ $preview -eq 0 ]]; then
    log "Home recovery complete for $target_de. Run '$(script_cmd install.sh) --doctor' to verify PAM and systemd health."
  fi
}

# Read-only ($1=1) or sudo-enabled ($1=0) PAM inspection for --fix, setting FIX_* caller state.
inspect_fix_pam_state() {
  local probe_preview="${1:-1}" target_de="$2" real_user="$3"
  FIX_NEED_PAM_KEYRING=0
  FIX_PAM_BACKEND=""
  FIX_NEED_GNOME_PAM=0
  FIX_NEED_PAM_PROBE=0

  if [[ -L "$(dirname -- "$PAM_KEYRING_STATE")" || -L "$PAM_KEYRING_STATE" ]]; then
    log "ERROR: $PAM_KEYRING_STATE or its directory is a symlink; lightXDM ignores symlinks."
    return 1
  fi
  if [[ -L "$(dirname -- "$GNOME_SESSION_TYPE_DEST")" || -L "$GNOME_SESSION_TYPE_DEST" ]]; then
    log "ERROR: $GNOME_SESSION_TYPE_DEST or its directory is a symlink; lightXDM ignores symlinks."
    return 1
  fi

  local pam_record="" pam_expected="" pam_mismatch=0 builtin_backend=""
  builtin_backend="$(builtin_de_keyring_backend "$target_de" 2>/dev/null || true)"
  if pam_record="$(read_pam_state_file "$PAM_KEYRING_STATE" "$probe_preview" 2>/dev/null)"; then
    case "$pam_record" in
      gnome | kwallet)
        if [[ -n "$builtin_backend" && "$pam_record" != "$builtin_backend" ]]; then
          pam_mismatch=1
          pam_expected="$builtin_backend"
        else
          pam_expected="$pam_record"
        fi
        ;;
    esac
  elif [[ $probe_preview -eq 1 ]] && pam_path_needs_sudo "$PAM_KEYRING_STATE" 1; then
    FIX_NEED_PAM_PROBE=1
  fi

  local login_content="" LOGIN_PATH_STATE="" LOGIN_PATH_REASON=""
  inspect_login_pam_path "$probe_preview"
  if [[ "$LOGIN_PATH_STATE" == "ok" ]] && login_content="$(read_pam_file "$LOGIN_FILE" "$probe_preview" 2>/dev/null)"; then
    local missing_gnome="" missing_kwallet="" has_gnome_line=0 has_kwallet_line=0
    missing_gnome="$(pam_lines_to_add "pam_gnome_keyring.so" "$PAM_GNOME_KEYRING_AUTH" "$PAM_GNOME_KEYRING_SESSION" "" "$probe_preview" || true)"
    missing_kwallet="$(pam_lines_to_add "pam_kwallet5.so" "$PAM_KWALLET_AUTH" "$PAM_KWALLET_SESSION" "" "$probe_preview" || true)"
    pam_has_keyring_rule pam_gnome_keyring.so <<<"$login_content" && has_gnome_line=1
    pam_has_keyring_rule pam_kwallet5.so <<<"$login_content" && has_kwallet_line=1
    if [[ -n "$builtin_backend" ]]; then
      if [[ $pam_mismatch -eq 1 ]] ||
        { [[ "$builtin_backend" == gnome ]] && { [[ "$pam_expected" == gnome && -n "$missing_gnome" ]] || [[ $has_gnome_line -eq 1 && -n "$missing_gnome" ]]; }; } ||
        { [[ "$builtin_backend" == kwallet ]] && { [[ "$pam_expected" == kwallet && -n "$missing_kwallet" ]] || [[ $has_kwallet_line -eq 1 && -n "$missing_kwallet" ]]; }; }; then
        FIX_NEED_PAM_KEYRING=1
        FIX_PAM_BACKEND="$builtin_backend"
      fi
    elif [[ "$pam_expected" == gnome && -n "$missing_gnome" ]]; then
      FIX_NEED_PAM_KEYRING=1
      FIX_PAM_BACKEND="gnome"
    elif [[ "$pam_expected" == kwallet && -n "$missing_kwallet" ]]; then
      FIX_NEED_PAM_KEYRING=1
      FIX_PAM_BACKEND="kwallet"
    elif { [[ $has_gnome_line -eq 1 && -n "$missing_gnome" ]]; } || { [[ $has_kwallet_line -eq 1 && -n "$missing_kwallet" ]]; }; then
      FIX_NEED_PAM_KEYRING=1
      if [[ -n "$pam_expected" ]]; then
        FIX_PAM_BACKEND="$pam_expected"
      elif [[ $has_kwallet_line -eq 1 && -n "$missing_kwallet" && $has_gnome_line -eq 0 ]]; then
        FIX_PAM_BACKEND="kwallet"
      else
        FIX_PAM_BACKEND="gnome"
      fi
    fi

    local GNOME_PAM_STATUS_ID="" GNOME_PAM_STATUS_MSG="" GNOME_PAM_REQUIRED=0
    inspect_gnome_pam_status "$login_content" "$real_user" "$target_de" "$probe_preview"
    case "$GNOME_PAM_STATUS_ID" in
      configured | other-user) ;;
      stale-non-gnome | late-block | invalid-session-type)
        FIX_NEED_GNOME_PAM=1
        ;;
      block-present-needs-root)
        if [[ $probe_preview -eq 1 ]]; then
          FIX_NEED_PAM_PROBE=1
        elif sudo test -L "$GNOME_SESSION_TYPE_DEST"; then
          log "ERROR: $GNOME_SESSION_TYPE_DEST is a symlink; lightXDM ignores symlinks."
          return 1
        elif ! sudo test -f "$GNOME_SESSION_TYPE_DEST"; then
          FIX_NEED_GNOME_PAM=1
        else
          log "ERROR: Could not read $GNOME_SESSION_TYPE_DEST."
          return 1
        fi
        ;;
      block-present-missing-file)
        FIX_NEED_GNOME_PAM=1
        ;;
      edited-block)
        log "ERROR: Edited lightXDM GNOME block in $LOGIN_FILE; remove lightXDM's GNOME lines by hand or restore ${LOGIN_FILE}.lightxdm.bak."
        return 1
        ;;
      not-regular)
        log "ERROR: $GNOME_PAM_STATUS_MSG; inspect or remove it before running --fix."
        return 1
        ;;
      file-without-block)
        FIX_NEED_GNOME_PAM=1
        ;;
      unknown-needs-root)
        if [[ $GNOME_PAM_REQUIRED -eq 1 ]]; then
          FIX_NEED_GNOME_PAM=1
        elif [[ $probe_preview -eq 1 ]]; then
          FIX_NEED_PAM_PROBE=1
        elif sudo test -L "$GNOME_SESSION_TYPE_DEST"; then
          log "ERROR: $GNOME_SESSION_TYPE_DEST is a symlink; lightXDM ignores symlinks."
          return 1
        elif sudo test -e "$GNOME_SESSION_TYPE_DEST"; then
          FIX_NEED_GNOME_PAM=1
        fi
        ;;
      not-configured)
        if [[ $GNOME_PAM_REQUIRED -eq 1 ]]; then
          FIX_NEED_GNOME_PAM=1
        fi
        ;;
    esac
  elif [[ "$LOGIN_PATH_STATE" == "needs-root" ]]; then
    FIX_NEED_PAM_PROBE=1
  elif [[ "$LOGIN_PATH_STATE" == "invalid" ]]; then
    log "ERROR: $LOGIN_PATH_REASON; lightXDM requires a valid regular file."
    return 1
  elif [[ "$LOGIN_PATH_STATE" == "missing" ]]; then
    log "ERROR: $LOGIN_FILE is missing; lightXDM will not create it. Reinstall util-linux (sudo pacman -S util-linux) or restore ${LOGIN_FILE}.lightxdm.bak."
    return 1
  fi
  return 0
}

# Diagnose and automatically repair home dotfiles, non-bash shell hooks, PAM rules, and systemd/DM state.
run_fix() {
  local LC_ALL=C target_de="$1" preview="${2:-0}" non_interactive="${3:-0}"
  local REPAIR_TARGET_DE="" REPAIR_TEMPLATE="" UPDATE_RUN=0 display_manager_disabled=0
  plan_install_owner 0 "$preview" || return 1
  validate_repair_target_de "--fix" "$target_de" || return 1
  target_de="$REPAIR_TARGET_DE"
  local real_user="$DESKTOP_USER"
  log "$OWNER_NOTE"
  [[ $shared_login -eq 0 ]] || check_display_manager_unit_file || return 1

  local template="$REPAIR_TEMPLATE" expected_mode="x11"
  if [[ "${template##*/}" == .wayland-session-* ]]; then
    expected_mode="wayland"
  fi

  local need_home_recover=0 need_shell_hook=""
  local wl="$HOME/.wayland-session" xi="$HOME/.xinitrc"

  if [[ "$expected_mode" == wayland ]]; then
    if [[ ( -L "$wl" && ( ! -e "$wl" || ! -f "$wl" ) ) || ! -f "$wl" || ! -x "$wl" || ! -r "$wl" ]] ||
      ! check_template_syntax "$wl" >/dev/null 2>&1 ||
      ! check_session_commands "$wl" >/dev/null 2>&1; then
      need_home_recover=1
    fi
  else
    if [[ -f "$wl" && -x "$wl" ]]; then
      need_home_recover=1
    elif [[ ( -L "$xi" && ( ! -e "$xi" || ! -f "$xi" ) ) || ! -f "$xi" || ! -r "$xi" ]] ||
      ! check_template_syntax "$xi" >/dev/null 2>&1 ||
      ! check_session_commands "$xi" >/dev/null 2>&1; then
      need_home_recover=1
    fi
  fi

  local SHELL_HOOK_STATUS_LOGIN_SHELL="" SHELL_HOOK_STATUS_KIND="" SHELL_HOOK_STATUS_PATH=""
  local SHELL_HOOK_STATUS_DISPLAY="" SHELL_HOOK_STATUS_STATE="" SHELL_HOOK_STATUS_TEXT=""
  inspect_shell_hook_status
  if [[ "$SHELL_HOOK_STATUS_STATE" == ambiguous ]]; then
    log "ERROR: $SHELL_HOOK_STATUS_TEXT"
    return 1
  fi
  case "$SHELL_HOOK_STATUS_KIND" in
    bash) [[ "$SHELL_HOOK_STATUS_STATE" == configured ]] || need_home_recover=1 ;;
    unknown)
      local trigger_rc=0
      if [[ -L "$HOME/.bash_profile" ]]; then
        need_home_recover=1
      else
        shell_has_tty1_hook bash || trigger_rc=$?
        if [[ $trigger_rc -gt 1 ]]; then
          log "ERROR: Ambiguous TTY1 trigger in $HOME/.bash_profile. Please inspect the profile before running --fix."
          return 1
        fi
        [[ $trigger_rc -eq 0 ]] || need_home_recover=1
      fi
      ;;
    zsh | fish)
      case "$SHELL_HOOK_STATUS_STATE" in
        outside-home)
          log "ERROR: $SHELL_HOOK_STATUS_TEXT; move $SHELL_HOOK_STATUS_DISPLAY inside HOME or configure manually before running --fix."
          return 1
          ;;
        managed)
          if ! managed_shell_hook_is_current "$SHELL_HOOK_STATUS_KIND" "$SHELL_HOOK_STATUS_PATH"; then
            need_shell_hook="$SHELL_HOOK_STATUS_KIND"
          fi
          ;;
        custom) ;;
        *)
          need_shell_hook="$SHELL_HOOK_STATUS_KIND"
          ;;
      esac
      ;;
  esac

  # A dangling marker link pauses nothing (the gates test -e), so it starts no recovery; --recover still removes it.
  if [[ -e "$HOME/.config/lightxdm/no-autostart" ]]; then
    need_home_recover=1
  fi

  if [[ -n "$need_shell_hook" ]]; then
    validate_setup_shell "$need_shell_hook" "$preview" || return 1
  fi

  local fix_dir="" gpg_entry
  gpg_entry="$(gpg_autostart_file)" || return 1
  for fix_dir in "$HOME/.config" "$HOME/.config/lightxdm"; do
    if [[ -L "$fix_dir" || ( -e "$fix_dir" && ! -d "$fix_dir" ) ]]; then
      log "ERROR: $fix_dir is not a real directory; lightXDM skips symlinks there."
      return 1
    elif [[ -d "$fix_dir" && ! -x "$fix_dir" ]]; then
      log "ERROR: $fix_dir is unsearchable; fix permissions before running --fix."
      return 1
    fi
  done
  if ! home_target_parent_is_safe "$gpg_entry"; then
    log "ERROR: $PATH_ISSUE_AT is not a real directory; lightXDM skips symlinks there."
    return 1
  elif ! check_dotfile_dir_writable "$gpg_entry" search 2>/dev/null; then
    log "ERROR: $PATH_ISSUE_AT is unsearchable; fix permissions before running --fix."
    return 1
  fi

  local fix_record="" fix_record_dir="" fix_record_parent_rc=0 fix_msg=""
  fix_record="$(dotfile_record_file)"
  fix_record_dir="${fix_record%/*}"
  state_path_is_safe "$fix_record" || fix_record_parent_rc=$?
  # Name the path at fault as --doctor does: ~/.local, ~/.local/state or $XDG_STATE_HOME can be it. A symlink or a
  # non-directory there, and a directory lightXDM cannot search, get the remedy --update and a bare --fix give.
  if [[ $fix_record_parent_rc -eq 1 && "$PATH_ISSUE_AT" != "$fix_record_dir" ]]; then
    log "ERROR: $PATH_ISSUE_AT is a symlink; lightXDM keeps its state only in real directories — make it a real directory, then re-run."
    return 1
  elif [[ $fix_record_parent_rc -eq 1 || -L "$fix_record" ]]; then
    log "ERROR: $fix_record or its directory is a symlink; lightXDM ignores symlinks."
    return 1
  elif [[ $fix_record_parent_rc -eq 2 || ( -e "$fix_record_dir" && ! -d "$fix_record_dir" ) ]]; then
    log "ERROR: ${PATH_ISSUE_AT:-$fix_record_dir} is not a directory; make it a real directory, then re-run."
    return 1
  elif ! fix_msg="$(check_dotfile_dir_writable "$fix_record" search 2>&1)"; then
    log "ERROR: ${fix_msg#=> }"
    return 1
  elif [[ -e "$fix_record" && ! -f "$fix_record" ]]; then
    log "ERROR: $fix_record is not a regular file."
    return 1
  elif [[ -f "$fix_record" && ! -r "$fix_record" ]]; then
    log "ERROR: $fix_record is unreadable; fix permissions before running --fix."
    return 1
  fi

  local active_gpg_helper inactive_gpg_helper="$HOME/.gpg-agent-kwallet" missing_gpg=()
  active_gpg_helper="$(gpg_helper_file "$target_de")"
  if [[ "$target_de" == plasma ]]; then
    inactive_gpg_helper="$HOME/.gpg-agent-gnome"
  fi
  # Only X11 mode reads ~/.xinitrc; both modes read an existing ~/.wayland-session (X11 moves it aside).
  local fix_dot="" fix_launchers=("$wl")
  [[ "$expected_mode" == wayland ]] || fix_launchers+=("$xi")
  for fix_dot in \
    "${fix_launchers[@]}" "$HOME/.bash_profile" \
    "$active_gpg_helper" "$inactive_gpg_helper" "$gpg_entry"; do
    if [[ -f "$fix_dot" && ! -L "$fix_dot" && ! -r "$fix_dot" ]]; then
      perm_fix u+r "$fix_dot"
      log "ERROR: $fix_dot is unreadable$PERM_OWNER; fix permissions on $fix_dot${PERM_FIX:+ ($PERM_FIX)} before running --fix."
      return 1
    elif [[ -e "$fix_dot" && ! -L "$fix_dot" && ! -f "$fix_dot" ]]; then
      log "ERROR: $fix_dot is not a regular file; inspect or remove it before running --fix."
      return 1
    fi
  done
  if [[ -L "$inactive_gpg_helper" && ( ! -e "$inactive_gpg_helper" || ! -f "$inactive_gpg_helper" ) ]]; then
    log "ERROR: $inactive_gpg_helper is a broken or non-regular symlink; inspect or remove it before running --fix."
    return 1
  elif [[ -f "$inactive_gpg_helper" && -r "$inactive_gpg_helper" ]] &&
    ! LC_ALL=C bash -O extglob -n -- "$inactive_gpg_helper" >/dev/null 2>&1; then
    log "ERROR: Invalid Bash syntax in $inactive_gpg_helper; inspect or remove it before running --fix."
    return 1
  fi
  for fix_dot in "$HOME/.bash_profile" "$active_gpg_helper" "$gpg_entry"; do
    if [[ -L "$fix_dot" && ( ! -e "$fix_dot" || ! -f "$fix_dot" ) ]]; then
      need_home_recover=1
    elif [[ "$fix_dot" != "$HOME/.bash_profile" && ! -e "$fix_dot" ]]; then
      check_dotfile_copyable "$fix_dot" || return 1
      missing_gpg+=("$fix_dot")
    fi
  done
  for fix_dot in "$HOME/.bash_profile" "$active_gpg_helper"; do
    if [[ -f "$fix_dot" && -r "$fix_dot" ]] &&
      ! LC_ALL=C bash -O extglob -n -- "$fix_dot" >/dev/null 2>&1; then
      need_home_recover=1
    fi
  done
  # run_recover stops at a pause marker it cannot delete: refuse it here, before sudo and the Xauthority repairs.
  if [[ $need_home_recover -eq 1 ]]; then
    check_pause_marker_removable || return 1
  fi

  local FIX_NEED_PAM_KEYRING=0 FIX_PAM_BACKEND="" FIX_NEED_GNOME_PAM=0
  local FIX_NEED_PAM_PROBE=0
  [[ $shared_login -eq 0 ]] || inspect_fix_pam_state 1 "$target_de" "$real_user" || return 1

  local need_getty_unmask=0 need_getty_enable=0 need_disable_dms=0 need_dm_state_probe=0
  local enabled_dms=() extra_dm_units=() dm_unit dm_state_content
  if [[ $shared_login -eq 1 ]] && command -v systemctl >/dev/null 2>&1; then
    mapfile -t enabled_dms < <(detect_enabled_dms)
    if [[ ${#enabled_dms[@]} -gt 0 ]]; then
      need_disable_dms=1
    fi
    _login_mode_check_state_target "$DM_STATE_FILE" 0 || return 1
    if [[ -f "$DM_STATE_FILE" && -r "$DM_STATE_FILE" ]]; then
      dm_state_content="$(cat -- "$DM_STATE_FILE")"
      while IFS= read -r dm_unit || [[ -n "$dm_unit" ]]; do
        [[ -n "$dm_unit" ]] || continue
        local dm_short="${dm_unit%.service}"
        if [[ " ${enabled_dms[*]} " != *" $dm_short "* ]] &&
          [[ "$(systemctl is-enabled "$dm_unit" 2>/dev/null || true)" == "enabled" ]]; then
          extra_dm_units+=("$dm_unit")
        fi
      done < <(recorded_dm_units "$dm_state_content")
    elif { [[ ! -e "$DM_STATE_FILE" || -f "$DM_STATE_FILE" ]] && pam_path_needs_sudo "$DM_STATE_FILE" 1; }; then
      need_dm_state_probe=1
    fi
    if [[ ${#extra_dm_units[@]} -gt 0 ]]; then
      check_display_manager_losses "${extra_dm_units[@]%.service}" || return 1
      need_disable_dms=1
    fi
    local getty_state="" getty_detail=""
    if ! tty1_getty_ready getty_state getty_detail; then
      case "$getty_state" in
        masked) need_getty_unmask=1 ;;
        disabled) need_getty_enable=1 ;;
        *)
          if [[ $need_disable_dms -eq 1 ]]; then
            log "getty@tty1.service: $getty_state — $getty_detail"
            return 1
          fi
          ;;
      esac
    fi
  fi

  local xauth_file=""
  local xauth_rm_broken=0 xauth_chmod=0 xauth_chown=0 xauth_has_unrepairable=0 need_xauth_fix=0
  local XAUTH_LOCK_STAMPS=() XAUTH_LOCK_ADVICE="" XAUTH_LOCK_BUSY=0 XAUTH_STALE_LOCKS=()
  if [[ "$expected_mode" == x11 && $EUID -ne 0 ]]; then
    resolve_xauthority_file xauth_file
    inspect_xauthority_locks "$xauth_file"
    if [[ $XAUTH_LOCK_BUSY -eq 1 ]]; then
      xauth_has_unrepairable=1
    elif [[ -L "$xauth_file" && ! -e "$xauth_file" ]]; then
      xauth_rm_broken=1
    elif [[ -L "$xauth_file" ]]; then
      # Inspect the link target for diagnostics. Its owner handles repairs manually.
      if [[ ! -f "$xauth_file" ]] || ! xauthority_file_is_owned "$xauth_file" || ! xauthority_permissions_ok "$xauth_file"; then
        xauth_has_unrepairable=1
      fi
    elif [[ -e "$xauth_file" && ! -f "$xauth_file" ]]; then
      # Directory, FIFO, socket, or device: never touch it; print check_xauthority's advice.
      xauth_has_unrepairable=1
    elif [[ -f "$xauth_file" ]]; then
      if xauthority_file_is_owned "$xauth_file"; then
        if ! xauthority_permissions_ok "$xauth_file"; then
          xauth_chmod=1
        fi
      elif [[ -n "$real_user" ]] && xauthority_can_chown "$xauth_file"; then
        xauth_chown=1
      else
        xauth_has_unrepairable=1
      fi
    fi

    [[ -z "$XAUTH_LOCK_ADVICE" ]] || xauth_has_unrepairable=1

    if [[ $xauth_rm_broken -eq 1 || $xauth_chmod -eq 1 || $xauth_chown -eq 1 || ${#XAUTH_STALE_LOCKS[@]} -gt 0 ]]; then
      need_xauth_fix=1
    fi
  fi

  local need_sudo=0
  if [[ $FIX_NEED_PAM_KEYRING -eq 1 || $FIX_NEED_GNOME_PAM -eq 1 || $FIX_NEED_PAM_PROBE -eq 1 ||
    $need_getty_unmask -eq 1 || $need_getty_enable -eq 1 || $need_disable_dms -eq 1 ||
    $need_dm_state_probe -eq 1 || $xauth_chown -eq 1 ]]; then
    need_sudo=1
  fi

  if [[ $preview -eq 1 ]]; then
    if [[ $need_home_recover -eq 0 && ${#missing_gpg[@]} -eq 0 && -z "$need_shell_hook" && $need_sudo -eq 0 &&
      $need_xauth_fix -eq 0 && $xauth_has_unrepairable -eq 0 ]]; then
      printf 'Nothing to fix for de=%s (dry run; system is healthy)\n' "$target_de"
      return 0
    fi
    printf 'Fix plan for de=%s (dry run; no files changed):\n' "$target_de"
    if [[ $xauth_rm_broken -eq 1 ]]; then
      printf 'Xauthority: remove broken symlink (rm -f %q)\n' "$xauth_file"
    elif [[ $xauth_chmod -eq 1 ]]; then
      printf 'Xauthority: fix permissions (chmod 600 %q)\n' "$xauth_file"
    elif [[ $xauth_chown -eq 1 ]]; then
      printf 'Xauthority: fix ownership (sudo chown %s: %q)\n' "$real_user" "$xauth_file"
    fi
    if [[ ${#XAUTH_STALE_LOCKS[@]} -gt 0 ]]; then
      local q_locks=""
      printf -v q_locks ' %q' "${XAUTH_STALE_LOCKS[@]}"
      printf 'Xauthority: recheck stale lock(s) before removal:%s\n' "$q_locks"
    fi
    if [[ $xauth_has_unrepairable -eq 1 ]]; then
      local xauth_advice=""
      check_xauthority xauth_advice || true
      if [[ -n "$xauth_advice" ]]; then
        printf 'Xauthority: manual action needed — %s\n' "$xauth_advice"
      fi
    fi
    if [[ $need_home_recover -eq 1 ]]; then
      run_recover "$target_de" 1 "$need_shell_hook" || return 1
    else
      copy_gpg_dotfiles 1 "${missing_gpg[@]}" || return 1
      if [[ -n "$need_shell_hook" ]]; then
        apply_shell_hook "$need_shell_hook" 1 || return 1
      fi
    fi
    if [[ $FIX_NEED_PAM_PROBE -eq 1 ]]; then
      printf 'PAM probe: unknown (needs root — sudo required during live --fix to inspect %s)\n' "$LOGIN_FILE"
    else
      if [[ $FIX_NEED_PAM_KEYRING -eq 1 ]]; then
        configure_pam "$target_de" 1 "${FIX_PAM_BACKEND:-gnome}" || return 1
      fi
      if [[ $FIX_NEED_GNOME_PAM -eq 1 ]]; then
        configure_gnome_session_type "$target_de" "$real_user" 1 1 || return 1
      fi
    fi
    if [[ $need_getty_unmask -eq 1 ]]; then
      printf 'Systemd: sudo systemctl unmask getty@tty1.service\n'
    fi
    if [[ $need_getty_unmask -eq 1 || $need_getty_enable -eq 1 ]]; then
      printf 'Systemd: ensure getty@tty1.service is enabled (sudo systemctl enable getty@tty1.service)\n'
    fi
    if [[ $need_disable_dms -eq 1 ]]; then
      if [[ ${#enabled_dms[@]} -gt 0 ]]; then
        disable_display_managers 1 || return 1
      fi
      for dm_unit in "${extra_dm_units[@]}"; do
        record_and_disable_unit "$dm_unit" 1 || return 1
      done
    fi
    if [[ $need_dm_state_probe -eq 1 ]]; then
      printf 'Display-manager state: unknown (needs root — sudo required during live --fix to inspect %s)\n' "$DM_STATE_FILE"
    fi
    return 0
  fi

  if [[ $need_home_recover -eq 0 && ${#missing_gpg[@]} -eq 0 && -z "$need_shell_hook" && $need_sudo -eq 0 && $need_xauth_fix -eq 0 ]]; then
    if [[ $xauth_has_unrepairable -eq 1 ]]; then
      local xauth_advice=""
      check_xauthority xauth_advice || true
      [[ -n "$xauth_advice" ]] && log "Xauthority: manual action needed — $xauth_advice"
    fi
    log "Nothing to fix for $target_de; verifying with doctor..."
    local healthy_status=0
    run_doctor "" "$target_de" || healthy_status=$?
    return "$healthy_status"
  fi

  if [[ $need_sudo -eq 1 ]]; then
    check_root || return $?
    authenticate_sudo "$non_interactive" "$real_user"
    if [[ $FIX_NEED_PAM_PROBE -eq 1 ]]; then
      inspect_fix_pam_state 0 "$target_de" "$real_user" || return 1
    fi
    if [[ $need_dm_state_probe -eq 1 ]]; then
      _login_mode_check_state_target "$DM_STATE_FILE" 1 || return 1
      if sudo test -f "$DM_STATE_FILE"; then
        dm_state_content="$(sudo cat -- "$DM_STATE_FILE" 2>/dev/null)" || return 1
        while IFS= read -r dm_unit || [[ -n "$dm_unit" ]]; do
          [[ -n "$dm_unit" ]] || continue
          local dm_short="${dm_unit%.service}"
          if [[ " ${enabled_dms[*]} " != *" $dm_short "* ]] &&
            [[ "$(systemctl is-enabled "$dm_unit" 2>/dev/null || true)" == "enabled" ]]; then
            extra_dm_units+=("$dm_unit")
          fi
        done < <(recorded_dm_units "$dm_state_content")
        if [[ ${#extra_dm_units[@]} -gt 0 ]]; then
          check_display_manager_losses "${extra_dm_units[@]%.service}" || return 1
          need_disable_dms=1
        fi
      fi
    fi
  fi

  local xauth_lock_rc=0
  if [[ $need_xauth_fix -eq 1 ]]; then
    clear_xauthority_locks "$xauth_file" "${XAUTH_LOCK_STAMPS[@]}" || xauth_lock_rc=$?
  fi
  if [[ $xauth_lock_rc -eq 2 ]]; then
    log "Xauthority: $xauth_file is busy or its locks changed — retry after the writer finishes"
  elif [[ $xauth_lock_rc -ne 0 ]]; then
    return "$xauth_lock_rc"
  elif [[ $xauth_rm_broken -eq 1 && -L "$xauth_file" && ! -e "$xauth_file" ]]; then
    log "Removing broken Xauthority symlink $xauth_file..."
    rm -f -- "$xauth_file" || return 1
  elif [[ $xauth_chmod -eq 1 || $xauth_chown -eq 1 ]]; then
    # Recheck after a possible sudo prompt and lock cleanup, including ownership after chown.
    if [[ $xauth_chown -eq 1 ]] && xauthority_can_chown "$xauth_file" && ! xauthority_file_is_owned "$xauth_file"; then
      log "Fixing ownership of $xauth_file..."
      sudo chown -h -- "${real_user}:" "$xauth_file" || return 1
    fi
    if [[ -f "$xauth_file" && ! -L "$xauth_file" ]] && xauthority_file_is_owned "$xauth_file" && ! xauthority_permissions_ok "$xauth_file"; then
      log "Fixing permissions on $xauth_file..."
      chmod -h 600 -- "$xauth_file" || return 1
    fi
  fi
  if [[ $xauth_has_unrepairable -eq 1 ]]; then
    local xauth_advice=""
    check_xauthority xauth_advice || true
    [[ -n "$xauth_advice" ]] && log "Xauthority: manual action needed — $xauth_advice"
  fi

  if [[ $need_home_recover -eq 1 ]]; then
    run_recover "$target_de" 0 "$need_shell_hook" || return 1
  else
    for fix_dot in "${missing_gpg[@]}"; do
      if [[ ! -e "$fix_dot" && ! -L "$fix_dot" ]]; then
        log "Restoring missing $fix_dot"
        copy_gpg_dotfiles 0 "$fix_dot" || return 1
      fi
    done
    if [[ -n "$need_shell_hook" ]]; then
      apply_shell_hook "$need_shell_hook" 0 || return 1
    fi
  fi

  if [[ $FIX_NEED_PAM_KEYRING -eq 1 ]]; then
    configure_pam "$target_de" 0 "${FIX_PAM_BACKEND:-gnome}" || return 1
  fi
  if [[ $FIX_NEED_GNOME_PAM -eq 1 ]]; then
    configure_gnome_session_type "$target_de" "$real_user" 0 1 || return 1
  fi
  if [[ $need_getty_unmask -eq 1 ]]; then
    log "Unmasking getty@tty1.service..."
    sudo systemctl unmask getty@tty1.service || return 1
    if ! tty1_getty_ready getty_state getty_detail; then
      if [[ "$getty_state" != disabled ]]; then
        log "getty@tty1.service: $getty_state — $getty_detail"
        return 1
      fi
      need_getty_enable=1
    fi
  fi
  if [[ $need_getty_enable -eq 1 ]]; then
    log "Enabling getty@tty1.service..."
    sudo systemctl enable getty@tty1.service || return 1
  fi
  if [[ $need_disable_dms -eq 1 ]]; then
    # The repair or privileged state-file probe may have changed what the preview could verify.
    check_tty1_getty || return 1
    if [[ ${#enabled_dms[@]} -gt 0 ]]; then
      disable_display_managers 0 || return 1
    fi
    for dm_unit in "${extra_dm_units[@]}"; do
      if [[ "$(systemctl is-enabled "$dm_unit" 2>/dev/null || true)" == "enabled" ]]; then
        record_and_disable_unit "$dm_unit" 0 || return 1
      fi
    done
  fi

  local doctor_status=0
  run_doctor "" "$target_de" || doctor_status=$?
  return "$doctor_status"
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
  if [[ -n $_lightxdm_launcher ]] &&
    XDG_STATE_HOME="${XDG_STATE_HOME:-}" XDG_RUNTIME_DIR="${XDG_RUNTIME_DIR:-}" @record_attempt@; then
    if [[ -e $HOME/.config/lightxdm/session-journal ]] && command -v systemd-cat >/dev/null 2>&1; then
      exec systemd-cat -t lightxdm "$_lightxdm_launcher"
    fi
    exec "$_lightxdm_launcher"
  fi
  unset _lightxdm_launcher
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
  if test -n "$_lightxdm_launcher"; and XDG_STATE_HOME="$XDG_STATE_HOME" XDG_RUNTIME_DIR="$XDG_RUNTIME_DIR" @record_attempt@
    if test -e "$HOME/.config/lightxdm/session-journal"; and command -q systemd-cat
      exec systemd-cat -t lightxdm "$_lightxdm_launcher"
    end
    exec "$_lightxdm_launcher"
  end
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

SHELL_HOOK_BEGIN="# >>> lightXDM TTY1 auto-start >>>"
SHELL_HOOK_END="# <<< lightXDM TTY1 auto-start <<<"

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

_check_home_relpath_safe() {
  local home="${HOME%/}" rel="$1" preview="${2:-0}" dir_label="${3:-shell hook}" file_label="${4:-shell configuration file}"
  local target parent="" seg segs=() writable_parent=""
  if [[ -z "${HOME:-}" ]]; then
    log "HOME is unset; cannot locate ${file_label}."
    return 1
  fi
  [[ -n "$home" ]] || home="/"
  if [[ -L "$home" || ! -d "$home" ]]; then
    log "Refusing unsafe home directory for ${dir_label}: $HOME"
    return 1
  fi
  if [[ ! -x "$home" ]]; then
    log "Cannot search home directory for ${dir_label}: $home"
    return 1
  fi
  writable_parent="$home"
  if [[ "$rel" == */* ]]; then
    IFS=/ read -ra segs <<<"${rel%/*}"
    for seg in "${segs[@]}"; do
      [[ -n "$seg" ]] || continue
      parent+="/$seg"
      local check_dir
      [[ "$home" == "/" ]] && check_dir="$parent" || check_dir="${home}${parent}"
      if [[ -L "$check_dir" ]]; then
        log "Refusing symlinked directory for ${dir_label}: $check_dir"
        return 1
      fi
      if [[ -e "$check_dir" && ! -d "$check_dir" ]]; then
        log "Refusing non-directory path for ${dir_label}: $check_dir"
        return 1
      fi
      if [[ -d "$check_dir" ]]; then
        if [[ ! -x "$check_dir" ]]; then
          log "Cannot search directory for ${dir_label}: $check_dir"
          return 1
        fi
        writable_parent="$check_dir"
      fi
    done
  fi
  [[ "$home" == "/" ]] && target="/${rel}" || target="${home}/${rel}"
  if [[ -L "$target" ]]; then
    log "Refusing symlinked ${file_label}: $target"
    return 1
  fi
  if [[ -e "$target" && ! -f "$target" ]]; then
    log "Refusing non-regular ${file_label}: $target"
    return 1
  fi
  if [[ -f "$target" && ! -r "$target" ]]; then
    log "Cannot read existing ${file_label}: $target"
    return 1
  fi
  if [[ $preview -eq 0 && -f "$target" && ! -w "$target" ]]; then
    log "Cannot write ${file_label}: $target"
    return 1
  fi
  if [[ $preview -eq 0 && ! -w "$writable_parent" ]]; then
    log "Cannot write directory for ${dir_label}: $writable_parent"
    return 1
  fi
  return 0
}

check_shell_hook_path_safe() {
  _check_home_relpath_safe "$1" "${2:-0}" "shell hook" "shell configuration file"
}

_check_fenced_block_markers() {
  local target="$1" begin_marker="$2" end_marker="$3" quiet="${4:-0}" err_msg="${5:-}"
  local line="" nr=0 bc=0 ec=0 bl=0 el=0
  while IFS= read -r line || [[ -n "$line" ]]; do
    nr=$((nr + 1))
    if [[ "$line" == "$begin_marker" ]]; then
      bc=$((bc + 1))
      [[ $bl -ne 0 ]] || bl=$nr
    elif [[ "$line" == "$end_marker" ]]; then
      ec=$((ec + 1))
      [[ $el -ne 0 ]] || el=$nr
    fi
  done < "$target" || return 1
  if [[ $bc -eq 0 && $ec -eq 0 ]]; then
    return 0
  fi
  if [[ $bc -ne 1 || $ec -ne 1 || $bl -ge $el ]]; then
    [[ $quiet -eq 1 ]] || log "$err_msg"
    return 1
  fi
  return 2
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
# _SHELL_HOOK_REMOVE_RELS, _SHELL_HOOK_REMOVE_RECORD_FILE, and _SHELL_HOOK_REMOVE_RECORD_PRESENT.
_collect_shell_hook_remove_candidates() {
  local home="${HOME%/}" env_rel="" rec_file="" rec_dir="" rec_parent_rc=0 rec_line=""
  _SHELL_HOOK_REMOVE_RELS=()
  _SHELL_HOOK_REMOVE_RECORD_FILE=""
  _SHELL_HOOK_REMOVE_RECORD_PRESENT=0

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

  rec_file="$(shell_hook_record_file)"
  _SHELL_HOOK_REMOVE_RECORD_FILE="$rec_file"
  rec_dir="${rec_file%/*}"
  state_path_is_safe "$rec_file" || rec_parent_rc=$?
  if [[ $rec_parent_rc -eq 1 ]]; then
    log "Refusing symlinked state directory for shell hook record: $rec_file"
    return 1
  elif [[ $rec_parent_rc -eq 2 ]]; then
    log "Refusing non-directory state path for shell hook record: $rec_file"
    return 1
  fi
  if [[ -d "$rec_dir" && ! -x "$rec_dir" ]]; then
    log "Cannot search directory for shell hook record: $rec_dir"
    return 1
  fi
  if [[ -e "$rec_file" || -L "$rec_file" ]]; then
    if [[ -L "$rec_file" ]]; then
      log "Refusing symlinked shell hook record: $rec_file"
      return 1
    elif [[ ! -f "$rec_file" ]]; then
      log "Refusing non-regular shell hook record: $rec_file"
      return 1
    elif [[ ! -r "$rec_file" ]]; then
      log "Cannot read shell hook record: $rec_file"
      return 1
    fi
    _SHELL_HOOK_REMOVE_RECORD_PRESENT=1
    while IFS= read -r rec_line || [[ -n "$rec_line" ]]; do
      [[ -n "$rec_line" ]] || continue
      if ! _is_safe_shell_hook_relpath "$rec_line"; then
        log "WARNING: Ignoring unsafe shell hook record entry in ${rec_file}: $rec_line"
        continue
      fi
      _add_remove_hook_candidate "$rec_line"
    done <"$rec_file"
  fi
  return 0
}

_validate_shell_hook_remove_candidates() {
  local preview="${1:-0}" home="${HOME%/}" rel="" target="" marker_rc=0 rec_needs_write=0 probe=""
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
        if [[ $_SHELL_HOOK_REMOVE_RECORD_PRESENT -eq 1 ]] &&
          grep -Fxq -- "$rel" "$_SHELL_HOOK_REMOVE_RECORD_FILE" 2>/dev/null; then
          rec_needs_write=1
        fi
      fi
    fi
  done
  if [[ $preview -eq 0 && $rec_needs_write -eq 1 && ! -w "${_SHELL_HOOK_REMOVE_RECORD_FILE%/*}" ]]; then
    log "Cannot write directory for shell hook record: ${_SHELL_HOOK_REMOVE_RECORD_FILE%/*}"
    return 1
  fi
  return 0
}

validate_setup_shell() {
  local spec="$1" preview="${2:-0}" resolved rel target home="${HOME%/}"
  resolved="$(resolve_setup_shell "$spec")" || return 1
  if [[ "$resolved" == "bash" ]]; then
    return 0
  fi
  if [[ "$resolved" == "remove" ]]; then
    local -a _SHELL_HOOK_REMOVE_RELS=()
    local _SHELL_HOOK_REMOVE_RECORD_FILE="" _SHELL_HOOK_REMOVE_RECORD_PRESENT=0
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

# Replace (or remove when block file is empty) a fenced block inside $1, writing result to $5.
_write_managed_fenced_block() {
  local target="$1" begin_marker="$2" end_marker="$3" block_file="$4" out_file="$5" line="" b_line="" skip=0 read_rc=0
  : >"$out_file" || return 1
  while :; do
    read_rc=0
    IFS= read -r line || read_rc=$?
    if [[ $read_rc -ne 0 && -z "$line" ]]; then
      break
    fi
    if [[ "$line" == "$begin_marker" ]]; then
      if [[ -n "$block_file" && -s "$block_file" ]]; then
        while IFS= read -r b_line || [[ -n "$b_line" ]]; do
          printf '%s\n' "$b_line" || return 1
        done <"$block_file" || return 1
      fi
      skip=1
      continue
    elif [[ "$line" == "$end_marker" ]]; then
      skip=0
      continue
    fi
    if [[ $skip -eq 0 ]]; then
      if [[ $read_rc -eq 0 ]]; then
        printf '%s\n' "$line" || return 1
      else
        printf '%s' "$line" || return 1
      fi
    fi
  done <"$target" >"$out_file" || return 1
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

  local rec_file="" rec_parent_rc=0 rec_line=""
  rec_file="$(shell_hook_record_file)"
  state_path_is_safe "$rec_file" || rec_parent_rc=$?
  if [[ $rec_parent_rc -eq 1 || -L "$rec_file" ]]; then
    log "WARNING: Refusing symlinked shell hook record $rec_file; skipping custom shell hook update lookup."
  elif [[ $rec_parent_rc -eq 2 ]]; then
    log "WARNING: Refusing non-directory state path for shell hook record $rec_file; skipping custom shell hook update lookup."
  elif [[ -f "$rec_file" ]]; then
    if [[ ! -r "$rec_file" ]]; then
      log "WARNING: Cannot read $rec_file; skipping custom shell hook update lookup."
    else
      while IFS= read -r rec_line || [[ -n "$rec_line" ]]; do
        [[ -n "$rec_line" ]] || continue
        if ! _is_safe_shell_hook_relpath "$rec_line"; then
          log "WARNING: Ignoring unsafe shell hook record entry in ${rec_file}: $rec_line"
          continue
        fi
        _add_update_hook_candidate "$rec_line" "" 1
      done <"$rec_file"
    fi
  elif [[ -e "$rec_file" ]]; then
    log "WARNING: Ignoring non-regular shell hook record $rec_file."
  fi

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
    if [[ $preview -eq 1 ]]; then
      printf 'Shell hook (%s): would update managed block in %s\n' "$kind" "$target"
      continue
    fi

    local target_parent="${target%/*}"
    if [[ ! -w "$target" || ! -w "$target_parent" ]]; then
      log "WARNING: Cannot write shell hook $target during --update; leaving untouched."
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
    if ! {
      printf '%s\n' "$SHELL_HOOK_BEGIN" &&
        print_shell_snippet "$kind" &&
        printf '%s\n' "$SHELL_HOOK_END"
    } >"$block_file"; then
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
    local -a _SHELL_HOOK_REMOVE_RELS=() removed_rels=()
    local _SHELL_HOOK_REMOVE_RECORD_FILE="" _SHELL_HOOK_REMOVE_RECORD_PRESENT=0
    _collect_shell_hook_remove_candidates || return 1
    _validate_shell_hook_remove_candidates "$preview" || return 1
    [[ -n "$home" ]] || home="/"
    local found_any=0 marker_rc=0 rm_tmp="" dest_tmp="" rec_would_drop=0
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
      if [[ $_SHELL_HOOK_REMOVE_RECORD_PRESENT -eq 1 ]]; then
        for rel in "${removed_rels[@]}"; do
          if grep -Fxq -- "$rel" "$_SHELL_HOOK_REMOVE_RECORD_FILE" 2>/dev/null; then
            rec_would_drop=1
            break
          fi
        done
        if [[ $rec_would_drop -eq 1 ]]; then
          printf 'Shell hook record: would drop removed entries from %s\n' "$_SHELL_HOOK_REMOVE_RECORD_FILE"
        fi
      fi
      return 0
    fi
    if [[ ${#removed_rels[@]} -gt 0 ]]; then
      unrecord_shell_hooks "${removed_rels[@]}" || return 1
    fi
    return 0
  fi

  [[ -n "$home" ]] || home="/"
  rel="$(shell_hook_relpath "$resolved" 1)" || return 1
  check_shell_hook_path_safe "$rel" "$preview" || return 1
  [[ "$home" == "/" ]] && target="/${rel}" || target="${home}/${rel}"
  parent_dir="${target%/*}"

  local block_file tmp="" dest_tmp=""
  block_file="$(mktemp)" || return 1
  if ! {
    printf '%s\n' "$SHELL_HOOK_BEGIN" &&
      print_shell_snippet "$resolved" &&
      printf '%s\n' "$SHELL_HOOK_END"
  } >"$block_file"; then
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
      if [[ $preview -eq 1 ]]; then
        printf 'Shell hook (%s): existing TTY1 trigger found in %s (leaving untouched)\n' "$resolved" "$target"
      else
        log "Existing TTY1 auto-start trigger already present in $target; leaving untouched."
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

GPG_CONF_BEGIN="# >>> lightXDM GPG setup >>>"
GPG_CONF_END="# <<< lightXDM GPG setup <<<"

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

resolve_setup_gpg() {
  local spec="$1" context_de="${2:-}" context_keyring="${3:-}"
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
      local choices_file="" saved_de="" line="" pam_state=""
      choices_file="$(install_choices_file)"
      if install_choices_readable "$choices_file"; then
        while IFS= read -r line || [[ -n "$line" ]]; do
          case "$line" in
            de=*) saved_de="${line#de=}" ;;
          esac
        done <"$choices_file"
      fi
      local pam_txt="" pam_login_backend=""
      if [[ -f "$LOGIN_FILE" && ! -L "$LOGIN_FILE" && -r "$LOGIN_FILE" ]]; then
        pam_txt="$(cat "$LOGIN_FILE" 2>/dev/null || true)"
        if pam_has_keyring_rule pam_kwallet5.so <<<"$pam_txt" &&
          ! pam_has_keyring_rule pam_gnome_keyring.so <<<"$pam_txt"; then
          pam_login_backend="kwallet"
        elif pam_has_keyring_rule pam_gnome_keyring.so <<<"$pam_txt" &&
          ! pam_has_keyring_rule pam_kwallet5.so <<<"$pam_txt"; then
          pam_login_backend="gnome"
        fi
      fi
      if [[ -n "$saved_de" ]]; then
        if builtin_de_keyring_backend "$saved_de"; then
          return 0
        fi
        pam_state="$(read_pam_state_file "$PAM_KEYRING_STATE" 1 2>/dev/null || true)"
        if [[ "$pam_state" == "kwallet" ]]; then
          printf 'kwallet\n'
        elif [[ "$pam_state" == "gnome" ]]; then
          printf 'gnome\n'
        elif read_install_choices && [[ "$SAVED_CHOICES_KEYRING" == "gnome" || "$SAVED_CHOICES_KEYRING" == "kwallet" ]]; then
          printf '%s\n' "$SAVED_CHOICES_KEYRING"
        elif [[ "$pam_login_backend" == "kwallet" ]]; then
          printf 'kwallet\n'
        else
          printf 'gnome\n'
        fi
        return 0
      fi
      pam_state="$(read_pam_state_file "$PAM_KEYRING_STATE" 1 2>/dev/null || true)"
      if [[ "$pam_state" == "kwallet" || "$pam_state" == "gnome" ]]; then
        printf '%s\n' "$pam_state"
        return 0
      fi
      if [[ "$pam_login_backend" == "kwallet" || "$pam_login_backend" == "gnome" ]]; then
        printf '%s\n' "$pam_login_backend"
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

# Store the edit in the caller's associative array before a combined install can write or use sudo.
validate_setup_gpg() {
  local -n edit="$1"
  local spec="$2" preview="$3" gpg_ssh="$4" context_de="${5:-}" context_keyring="${6:-}"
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
  rel="$(_gpg_conf_relpath)" || return 1
  _check_home_relpath_safe "$rel" "$preview" "GPG configuration" "GPG agent config" || return 1
  [[ -n "$home" ]] || home="/"
  [[ "$home" == "/" ]] && target="/${rel}" || target="${home}/${rel}"
  edit=([kind]=managed [rel]="$rel" [target]="$target" ["checked_sum"]="" [note]="" [include_ssh]=0)
  if [[ -f "$target" ]]; then
    edit["checked_sum"]="$(sha256sum <"$target")" || return 1
    _check_fenced_block_markers "$target" "$GPG_CONF_BEGIN" "$GPG_CONF_END" 0 \
      "Found incomplete lightXDM GPG markers in $target; remove them before rerunning --setup-gpg." || marker_rc=$?
    [[ $marker_rc -eq 0 || $marker_rc -eq 2 ]] || return 1
  fi
  edit[marker_rc]="$marker_rc"
  if [[ "$spec" == "remove" ]]; then
    edit[kind]=remove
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
        edit[kind]=unmanaged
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
  edit[backend]="$(resolve_setup_gpg "$spec" "$context_de" "$context_keyring")" || return 1
  if [[ "${edit[kind]}" == unmanaged ]]; then
    if [[ -n "${refused_line[1]}" ]]; then
      edit[note]="; $target has ${refused_line[1]} in lightXDM's block — fix or remove that line (gpg-agent does not start with it)"
    fi
    if [[ $gpg_ssh -eq 1 && ${ssh_support[0]} -eq 0 && ${ssh_support[1]} -eq 0 ]]; then
      edit[note]+="; --gpg-ssh not applied: add enable-ssh-support to $target yourself"
    fi
    return 0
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
  if [[ $gpg_ssh -eq 1 ]]; then
    if [[ ${ssh_support[0]} -eq 1 ]]; then
      edit[note]=" (enable-ssh-support already configured outside managed block)"
    else
      edit[include_ssh]=1
      edit[note]=" + enable-ssh-support"
    fi
  fi
  return 0
}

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
    if [[ $marker_rc -eq 0 ]]; then
      if [[ $preview -eq 1 ]]; then
        printf 'GPG configuration: no managed lightXDM block in %s (leaving untouched)\n' "$target"
      else
        log "No managed lightXDM GPG block found in $target; leaving untouched."
      fi
      return 0
    fi
    local rm_tmp="" dest_tmp=""
    rm_tmp="$(mktemp)" || return 1
    if ! _write_managed_fenced_block "$target" "$GPG_CONF_BEGIN" "$GPG_CONF_END" "" "$rm_tmp"; then
      rm -f -- "$rm_tmp"
      return 1
    fi
    if ! grep -Eq '[^[:space:]]' "$rm_tmp"; then
      rm -f -- "$rm_tmp"
      if [[ $preview -eq 1 ]]; then
        printf 'GPG configuration: would remove %s (only managed lightXDM block present)\n' "$target"
        return 0
      fi
      rm -f -- "$target" || return 1
      _reload_gpg_agent
      log "Removed lightXDM GPG configuration ($target removed cleanly)."
      return 0
    fi
    if [[ $preview -eq 1 ]]; then
      rm -f -- "$rm_tmp"
      printf 'GPG configuration: would remove managed lightXDM block from %s\n' "$target"
      return 0
    fi
    dest_tmp="$(mktemp "${parent_dir}/.${target##*/}.lightxdm.XXXXXX")" || {
      rm -f -- "$rm_tmp"
      return 1
    }
    if ! { cat "$rm_tmp" >"$dest_tmp" && chmod --reference="$target" -- "$dest_tmp" && mv -Tf -- "$dest_tmp" "$target"; }; then
      rm -f -- "$rm_tmp" "$dest_tmp"
      log "Failed removing lightXDM GPG block from $target."
      return 1
    fi
    rm -f -- "$rm_tmp"
    _reload_gpg_agent
    log "Removed lightXDM GPG setup block from $target."
    return 0
  fi

  local resolved="${gpg_plan[backend]}" pinentry_bin="${gpg_plan[pinentry_bin]}" include_ssh="${gpg_plan[include_ssh]}"
  _check_gpg_pinentry_bin "$pinentry_bin" "$preview" || return 1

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
          log "GPG configuration ($resolved) is already up to date in $target."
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
      _reload_gpg_agent
      log "Updated lightXDM GPG setup ($resolved: $pinentry_bin${ssh_note}) in $target."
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
    _reload_gpg_agent
    log "Configured lightXDM GPG setup ($resolved: $pinentry_bin${ssh_note}) in $target."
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
  _reload_gpg_agent
  log "Configured lightXDM GPG setup ($resolved: $pinentry_bin${ssh_note}) in $target."
  return 0
}

_login_mode_has_custom_env() {
  [[ "$MACHINE_OWNER_FILE" != "/etc/lightxdm/owner-uid" || "$LOGIN_FILE" != "/etc/pam.d/login" ||
    "$PAM_KEYRING_STATE" != "/etc/lightxdm/pam-keyring" ||
    "$PAM_LOGIN_BASE_STATE" != "/etc/lightxdm/pam-login-base" ||
    "$GNOME_SESSION_TYPE_DEST" != "/etc/lightxdm/gnome-session-type.conf" ||
    "$AUTOLOGIN_DROPIN_DIR" != "/etc/systemd/system/getty@tty1.service.d" ||
    "$DM_STATE_FILE" != "/etc/lightxdm/disabled-display-managers" ||
    "${POLKIT_RULE:-/etc/polkit-1/rules.d/49-nopasswd.rules}" != "/etc/polkit-1/rules.d/49-nopasswd.rules" ||
    -n "${SYSTEMD_RUN_DIR:-}" ]]
}

# Show uninstall.sh --keyring-only --dry-run output inside a --login-mode preview: drop its own dry-run
# headers and autologin hint, and point its needs-root note at a command that inspects as root.
_login_mode_print_keyring_only_preview() {
  local ko_line=""
  while IFS= read -r ko_line || [[ -n "$ko_line" ]]; do
    case "$ko_line" in
      "" | "Machine login owner:"* | "Dry run: no files or systemd units will be modified." | \
        "Dry run complete: no files or systemd units were modified." | \
        "Dry run (--keyring-only):"* | \
        "To log in on TTY1 without a password, run:"*) ;;
      "PAM ($LOGIN_FILE): unknown (needs root"*)
        printf 'PAM (%s): unknown (needs root — inspect with: sudo %s --keyring-only --dry-run).\n' "$LOGIN_FILE" "$(script_cmd uninstall.sh)"
        ;;
      *) printf '%s\n' "$ko_line" ;;
    esac
  done <<<"$1"
}

# Run uninstall.sh --keyring-only for a --login-mode switch. Its "autologin unchanged" summary and
# enable-autologin.sh hint describe a standalone run; this run is changing the login mode itself.
_login_mode_keyring_only() {
  local ko_out="" ko_rc=0
  ko_out="$(_login_mode_sudo_script "$SCRIPT_DIR/uninstall.sh" --keyring-only 2>&1)" || ko_rc=$?
  grep -Ev '^(To log in on TTY1 without a password, run:|Done \(--keyring-only\):)' <<<"$ko_out" || true
  return "$ko_rc"
}

_login_mode_sudo_script() {
  if _login_mode_has_custom_env; then
    local -a env_vars=(
      "MACHINE_OWNER_FILE=$MACHINE_OWNER_FILE"
      "LOGIN_FILE=$LOGIN_FILE"
      "PAM_KEYRING_STATE=$PAM_KEYRING_STATE"
      "PAM_LOGIN_BASE_STATE=$PAM_LOGIN_BASE_STATE"
      "GNOME_SESSION_TYPE_DEST=$GNOME_SESSION_TYPE_DEST"
      "OVERRIDE_DIR=$AUTOLOGIN_DROPIN_DIR"
      "DM_STATE_FILE=$DM_STATE_FILE"
      "POLKIT_RULE=${POLKIT_RULE:-/etc/polkit-1/rules.d/49-nopasswd.rules}"
    )
    [[ -n "${SYSTEMD_RUN_DIR:-}" ]] && env_vars+=("SYSTEMD_RUN_DIR=$SYSTEMD_RUN_DIR")
    sudo env "${env_vars[@]}" bash "$@" <&"${owner_lock_fd:-0}"
  else
    sudo bash "$@" <&"${owner_lock_fd:-0}"
  fi
}

_lm_test_path() {
  local use_sudo="$1" flag="$2" path="$3" probe
  probe="$(dirname -- "$path")"
  while [[ "$probe" != "/" && "$probe" != "." && ! -e "$probe" && ! -L "$probe" ]]; do
    probe="$(dirname -- "$probe")"
  done
  if [[ -d "$probe" && -x "$probe" ]]; then
    test "$flag" "$path"
  elif [[ -L "$probe" || ( -e "$probe" && ! -d "$probe" ) ]]; then
    return 1
  elif [[ $use_sudo -eq 1 ]]; then
    sudo test "$flag" "$path"
  else
    return 1
  fi
}

# A missing directory can be created only beneath an existing directory.
check_install_directory() {
  local dir="$1"
  while ! _lm_test_path 1 -d "$dir"; do
    if _lm_test_path 1 -e "$dir" || _lm_test_path 1 -L "$dir"; then
      log "ERROR: $dir is not a directory."
      return 1
    fi
    [[ "$dir" != / && "$dir" != . ]] || return 1
    dir="$(dirname -- "$dir")" || return 1
  done
  if [[ "${2:-}" == --writable && ( ! -w "$dir" || ! -x "$dir" ) ]] &&
    ! { sudo test -w "$dir" && sudo test -x "$dir"; }; then
    log "ERROR: Cannot write to $dir."
    return 1
  fi
}

# PAM publishes beside the resolved login file. A new backup goes beside the original path.
check_login_pam_edit_dirs() {
  local target="$LOGIN_FILE" backup="${LOGIN_FILE}.lightxdm.bak"
  if [[ -L "$target" || ! -f "$target" ]]; then
    if ! _lm_test_path 1 -f "$backup" || _lm_test_path 1 -L "$backup"; then
      check_install_directory "$(dirname -- "$backup")" --writable || return 1
    fi
    IFS= read -r -d '' target < <(sudo readlink -ez -- "$LOGIN_FILE") || return 1
  fi
  check_install_directory "$(dirname -- "$target")" --writable
}

_login_mode_check_dropin_paths() {
  local use_sudo="${1:-0}" check_legacy="${2:-0}" drop_in="" dir
  dir="$(normalize_dir_path "$AUTOLOGIN_DROPIN_DIR")"
  if _lm_test_path "$use_sudo" -L "$dir" ||
    { _lm_test_path "$use_sudo" -e "$dir" && ! _lm_test_path "$use_sudo" -d "$dir"; }; then
    log "ERROR: $dir must be a directory (refusing symlink or non-directory path)."
    return 1
  fi
  if _lm_test_path "$use_sudo" -d "$AUTOLOGIN_DROPIN_DIR"; then
    drop_in="$AUTOLOGIN_DROPIN_DIR/lightxdm-autologin.conf"
    if _lm_test_path "$use_sudo" -d "$drop_in" && ! _lm_test_path "$use_sudo" -L "$drop_in"; then
      log "ERROR: $drop_in is a directory; expected a systemd drop-in file."
      return 1
    fi
    if [[ $check_legacy -eq 1 ]]; then
      drop_in="$AUTOLOGIN_DROPIN_DIR/override.conf"
      if _lm_test_path "$use_sudo" -d "$drop_in" && ! _lm_test_path "$use_sudo" -L "$drop_in"; then
        log "ERROR: $drop_in is a directory; expected a systemd drop-in file."
        return 1
      fi
    fi
  elif [[ $check_legacy -eq 1 && $use_sudo -eq 1 ]]; then
    check_install_directory "$dir" --writable || return 1
  fi
}

_login_mode_check_state_target() {
  local target="$1" use_sudo="${2:-0}" dir
  dir="$(dirname -- "$target")"
  if _lm_test_path "$use_sudo" -L "$dir" || _lm_test_path "$use_sudo" -L "$target"; then
    log "ERROR: $target or its directory is a symlink; lightXDM ignores symlinks."
    return 1
  fi
  if _lm_test_path "$use_sudo" -e "$dir" && ! _lm_test_path "$use_sudo" -d "$dir"; then
    log "ERROR: $dir exists and is not a directory."
    return 1
  fi
  if _lm_test_path "$use_sudo" -e "$target" && ! _lm_test_path "$use_sudo" -f "$target"; then
    log "ERROR: $target exists and is not a regular file."
    return 1
  fi
}

# Resolve the keyring backend for --login-mode password or --pam-only:
# built-in desktop backend, explicit --keyring, install-choices (its keyring for the saved desktop,
# or gnome when install-choices names another desktop or records no_keyring), PAM_KEYRING_STATE,
# active login PAM lines, or default gnome.
_resolve_password_keyring_backend() {
  local target_de="$1" explicit_keyring="${2:-}" probe_preview="${3:-1}"
  local builtin_backend="" rec="" pam_txt=""
  local SAVED_CHOICES_DE="" SAVED_CHOICES_NO_PACKAGES="" SAVED_CHOICES_PACKAGES="" SAVED_CHOICES_KEYRING="" SAVED_CHOICES_NO_KEYRING=""
  builtin_backend="$(builtin_de_keyring_backend "$target_de" 2>/dev/null || true)"
  if [[ -n "$builtin_backend" ]]; then
    printf '%s\n' "$builtin_backend"
    return 0
  fi
  if [[ -n "$explicit_keyring" ]]; then
    printf '%s\n' "$explicit_keyring"
    return 0
  fi
  if read_install_choices; then
    if [[ -n "$SAVED_CHOICES_DE" && "$SAVED_CHOICES_DE" != "$target_de" ]]; then
      printf 'gnome\n'
      return 0
    fi
    if [[ -n "$SAVED_CHOICES_KEYRING" ]]; then
      printf '%s\n' "$SAVED_CHOICES_KEYRING"
      return 0
    fi
    if [[ -n "$SAVED_CHOICES_NO_KEYRING" ]]; then
      printf 'gnome\n'
      return 0
    fi
  fi
  rec="$(read_pam_state_file "$PAM_KEYRING_STATE" "$probe_preview" 2>/dev/null || true)"
  if [[ "$rec" == "gnome" || "$rec" == "kwallet" ]]; then
    printf '%s\n' "$rec"
    return 0
  fi
  pam_txt="$(read_pam_file "$LOGIN_FILE" "$probe_preview" 2>/dev/null || true)"
  if pam_has_keyring_rule pam_kwallet5.so <<<"$pam_txt" &&
    ! pam_has_keyring_rule pam_gnome_keyring.so <<<"$pam_txt"; then
    printf 'kwallet\n'
    return 0
  fi
  printf 'gnome\n'
}

# Switch an existing lightXDM setup between password+PAM keyring unlock and passwordless TTY1 autologin
# without modifying dotfiles, packages, shell hooks, or display managers.
run_login_mode() {
  local LC_ALL=C target_mode="$1" target_de="$2" de_specified="$3" keyring="$4" preview="${5:-0}" non_interactive="${6:-0}" no_keyring="${7:-0}"
  if [[ $preview -eq 0 ]]; then
    check_root || return $?
  fi
  plan_install_owner 0 "$preview" || return 1
  local real_user="$DESKTOP_USER"
  if [[ -z "$real_user" || "$real_user" == -* || "$real_user" == *[!abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._-]* ]]; then
    log "ERROR: Invalid user name: $real_user"
    return 1
  fi
  log "$OWNER_NOTE"
  [[ $shared_login -eq 1 ]] || return 1
  check_install_choices_path "$(install_choices_file)" "$target_de" || return 1

  if [[ "$target_mode" == "autologin" ]]; then
    check_tty1_getty || return 1
    if command -v getent >/dev/null 2>&1; then
      local passwd_entry="" pw_name="" pw_uid="" pw_shell=""
      passwd_entry="$(getent passwd "$real_user" 2>/dev/null || true)"
      passwd_entry="${passwd_entry%%$'\n'*}"
      if [[ -z "$passwd_entry" ]]; then
        log "User '$real_user' does not exist."
        return 1
      fi
      IFS=: read -r pw_name _ pw_uid _ _ _ pw_shell <<<"$passwd_entry"
      if [[ "$pw_name" != "$real_user" ]]; then
        log "User '$real_user' does not exist."
        return 1
      fi
      if [[ ! "$pw_uid" =~ ^[0-9]+$ || "$pw_uid" =~ ^0+$ ]]; then
        log "Refusing to enable autologin for root (UID 0)."
        return 1
      fi
      if [[ "$pw_shell" == *nologin || "$pw_shell" == *false ]]; then
        log "User '$real_user' has non-interactive shell '$pw_shell'."
        return 1
      fi
    fi
    if [[ ! -f "$SCRIPT_DIR/uninstall.sh" || ! -f "$SCRIPT_DIR/enable-autologin.sh" ]]; then
      log "ERROR: Missing uninstall.sh or enable-autologin.sh under $SCRIPT_DIR."
      return 1
    fi
    _login_mode_check_dropin_paths 0 1 || return 1
    if [[ -d "$PAM_KEYRING_STATE" && ! -L "$PAM_KEYRING_STATE" ]]; then
      log "ERROR: $PAM_KEYRING_STATE is a directory; expected a regular state file."
      return 1
    fi
    if [[ $preview -eq 1 ]]; then
      printf 'Login mode: autologin (dry run; no files or systemd units changed)\n'
      local ko_preview_out=""
      ko_preview_out="$(env \
        MACHINE_OWNER_FILE="$MACHINE_OWNER_FILE" \
        LOGIN_FILE="$LOGIN_FILE" \
        PAM_KEYRING_STATE="$PAM_KEYRING_STATE" \
        PAM_LOGIN_BASE_STATE="$PAM_LOGIN_BASE_STATE" \
        GNOME_SESSION_TYPE_DEST="$GNOME_SESSION_TYPE_DEST" \
        OVERRIDE_DIR="$AUTOLOGIN_DROPIN_DIR" \
        DM_STATE_FILE="$DM_STATE_FILE" \
        POLKIT_RULE="${POLKIT_RULE:-/etc/polkit-1/rules.d/49-nopasswd.rules}" \
        bash "$SCRIPT_DIR/uninstall.sh" --keyring-only --dry-run 2>&1)" || return 1
      _login_mode_print_keyring_only_preview "$ko_preview_out"
      printf 'Note: dotfiles, packages, shell hooks, GNOME session-type config, and display managers stay unchanged.\n'
      printf 'TTY1 autologin: enable for %s (%s/lightxdm-autologin.conf)\n' "$real_user" "$AUTOLOGIN_DROPIN_DIR"
      if [[ -d "$AUTOLOGIN_DROPIN_DIR" && ! ( -r "$AUTOLOGIN_DROPIN_DIR" && -x "$AUTOLOGIN_DROPIN_DIR" ) ]]; then
        printf 'TTY1 autologin overrides: unknown (needs root — inspect %s with sudo)\n' "$AUTOLOGIN_DROPIN_DIR"
      else
        local legacy_override="$AUTOLOGIN_DROPIN_DIR/override.conf" drop_in="" remove_legacy=0
        if [[ -f "$legacy_override" && ! -L "$legacy_override" ]]; then
          if [[ ! -r "$legacy_override" ]]; then
            printf 'TTY1 autologin override %s: unknown (needs root — inspect with sudo)\n' "$legacy_override"
          elif is_legacy_autologin_override "$legacy_override"; then
            printf 'Would remove legacy autologin override: %s\n' "$legacy_override"
            remove_legacy=1
          fi
        fi
        for drop_in in "$AUTOLOGIN_DROPIN_DIR"/*.conf; do
          # enable-autologin.sh removes the legacy file before it scans for later ExecStart= drop-ins.
          [[ $remove_legacy -eq 1 && "$drop_in" == "$legacy_override" ]] && continue
          if [[ -f "$drop_in" ]]; then
            if [[ ! -r "$drop_in" ]]; then
              if [[ ( "$drop_in" != "$legacy_override" || -L "$drop_in" ) && "$drop_in" != "$AUTOLOGIN_DROPIN_DIR/lightxdm-autologin.conf" ]]; then
                printf 'TTY1 autologin override %s: unknown (needs root — inspect with sudo)\n' "$drop_in"
              fi
            elif [[ "$drop_in" > "$AUTOLOGIN_DROPIN_DIR/lightxdm-autologin.conf" ]] &&
              grep -Eq '^[[:space:]]*ExecStart[[:space:]]*=' "$drop_in"; then
              printf 'Warning: %s overrides autologin with a later ExecStart= setting.\n' "$drop_in"
            fi
          fi
        done
      fi
      return 0
    fi

    authenticate_sudo "$non_interactive" "$real_user"
    _login_mode_check_dropin_paths 1 1 || return 1
    if _lm_test_path 1 -d "$PAM_KEYRING_STATE" && ! _lm_test_path 1 -L "$PAM_KEYRING_STATE"; then
      log "ERROR: $PAM_KEYRING_STATE is a directory; expected a regular state file."
      return 1
    fi
    local prior_keyring=""
    local SAVED_CHOICES_DE="" SAVED_CHOICES_NO_PACKAGES="" SAVED_CHOICES_PACKAGES="" SAVED_CHOICES_KEYRING="" SAVED_CHOICES_NO_KEYRING=""
    if read_install_choices && [[ -n "$SAVED_CHOICES_DE" && ( -z "$target_de" || "$target_de" == "$SAVED_CHOICES_DE" ) && -z "$SAVED_CHOICES_KEYRING" && -z "$SAVED_CHOICES_NO_KEYRING" ]]; then
      # Read while the record and the keyring lines are still there (installs before the record have only the lines).
      prior_keyring="$(_resolve_password_keyring_backend "$SAVED_CHOICES_DE" "" 0)"
    fi
    # Run the owner-checked writer and PAM cleanup together under the inherited machine lock.
    # shellcheck disable=SC2016  # Expand the arguments in the privileged shell.
    _login_mode_sudo_script -c '
      source "$1/uninstall.sh" && source "$1/enable-autologin.sh" &&
        change_autologin "$2" --remove-keyring
    ' bash "$SCRIPT_DIR" "$real_user" || return 1
    update_install_choices_keyring "$prior_keyring" 1 "$target_de" || return 1
    log "Login mode switched to autologin for $real_user (dotfiles, packages, shell hooks, and display managers unchanged)."
    return 0
  fi

  if [[ $de_specified -eq 1 ]]; then
    case "$target_de" in
      plasma | gnome | xfce | lxqt | lxde | mate | cinnamon | budgie | i3) ;;
      *)
        if [[ -z "$target_de" || "$target_de" == *[!abcdefghijklmnopqrstuvwxyz0123456789_-]* ]]; then
          log "Unsupported desktop environment: $target_de (valid ids: plasma gnome xfce lxqt lxde mate cinnamon budgie i3)"
          return 1
        fi
        local custom_template=""
        custom_template="$(xinitrc_template "$target_de")" || return 1
        if [[ ! -f "$custom_template" ]]; then
          local init_wayland_flag=""
          [[ "${custom_template##*/}" == .wayland-session-* ]] && init_wayland_flag=" --wayland"
          log "No custom session template found for $target_de: $custom_template"
          log "Create its template first with: $(script_cmd install.sh) --init-template${init_wayland_flag} --de $target_de"
          return 1
        fi
        ;;
    esac
  else
    target_de="$(saved_install_de)" || return 1
  fi

  local builtin_backend=""
  builtin_backend="$(builtin_de_keyring_backend "$target_de" 2>/dev/null || true)"
  if [[ -n "$keyring" && -n "$builtin_backend" ]]; then
    log "--keyring is only for custom ids; $target_de already has a keyring backend."
    return 1
  fi

  check_tty1_getty || return 1
  if [[ $preview -eq 0 ]]; then
    check_password_login_paths "$target_de" "$no_keyring" 0 || return 1
    authenticate_sudo "$non_interactive" "$real_user"
  fi
  local resolved_keyring=""
  if [[ $no_keyring -eq 0 ]]; then
    resolved_keyring="$(_resolve_password_keyring_backend "$target_de" "$keyring" "$preview")"
  elif [[ $preview -eq 0 ]]; then
    local SAVED_CHOICES_DE="" SAVED_CHOICES_NO_PACKAGES="" SAVED_CHOICES_PACKAGES="" SAVED_CHOICES_KEYRING="" SAVED_CHOICES_NO_KEYRING=""
    if read_install_choices && [[ "$target_de" == "$SAVED_CHOICES_DE" && -z "$SAVED_CHOICES_KEYRING" && -z "$SAVED_CHOICES_NO_KEYRING" ]]; then
      # Older installs record the backend only in PAM. Read it before removing the keyring lines.
      resolved_keyring="$(_resolve_password_keyring_backend "$target_de" "" 0)"
    fi
  fi
  if [[ $preview -eq 1 ]]; then
    printf 'Login mode: password (de=%s, keyring=%s; dry run; no files or systemd units changed)\n' \
      "$target_de" "${resolved_keyring:-none (--no-keyring)}"
  fi
  configure_password_login "$target_de" "$real_user" "$resolved_keyring" "$no_keyring" "$preview" || return 1
  if needs_gnome_session_type "$target_de"; then
    configure_gnome_session_type "$target_de" "$real_user" "$preview" "$no_keyring" || return 1
  fi
  [[ $preview -eq 0 ]] || return 0
  update_install_choices_keyring "$resolved_keyring" "$no_keyring" "$target_de" || return 1
  if [[ $no_keyring -eq 1 ]]; then
    log "Login mode switched to password login without PAM keyring unlock (--no-keyring) for $target_de (dotfiles, packages, shell hooks, and display managers unchanged)."
  else
    log "Login mode switched to password login with $resolved_keyring keyring unlock for $target_de (dotfiles, packages, shell hooks, and display managers unchanged)."
  fi
}

check_password_login_paths() {
  local target_de="$1" no_keyring="$2" use_sudo="$3"
  if [[ ! -f "$SCRIPT_DIR/enable-autologin.sh" || ( $no_keyring -eq 1 && ! -f "$SCRIPT_DIR/uninstall.sh" ) ]]; then
    log "ERROR: Missing uninstall.sh or enable-autologin.sh under $SCRIPT_DIR."
    return 1
  fi
  _login_mode_check_dropin_paths "$use_sudo" 0 || return 1
  _login_mode_check_state_target "$PAM_KEYRING_STATE" "$use_sudo" || return 1
  if needs_gnome_session_type "$target_de"; then
    _login_mode_check_state_target "$GNOME_SESSION_TYPE_DEST" "$use_sudo" || return 1
  fi
}

# Check only the system destinations this install will use, after sudo authentication.
check_install_login_paths() {
  local de="$1" no_keyring="$2" install_login="$3" user="$4" keyring="${5:-}"
  case "$install_login" in
    --autologin) _login_mode_check_dropin_paths 1 1 || return 1 ;;
    --password-login) check_password_login_paths "$de" "$no_keyring" 1 || return 1 ;;
  esac
  if [[ $no_keyring -eq 0 || "$install_login" == --password-login ]]; then
    require_login_pam_file || return 1
    if [[ $no_keyring -eq 0 ]]; then
      check_login_pam_auth 0 || return 1
      check_install_pam_state_target "$PAM_KEYRING_STATE" || return 1
      local module auth_line session_line backend removals additions
      select_keyring_pam_rules "$de" "$keyring"
      plan_keyring_pam_edits 0 || return 1
      if [[ -n "$removals$additions" ]]; then
        check_login_pam_edit_dirs || return 1
      fi
    fi
    backup_login_pam_file --check || return 1
  fi
  configure_gnome_session_type "$de" "$user" 0 "$no_keyring" --check
}

# The PAM writers replace a symlink at the final path, but never write through a linked directory.
check_install_pam_state_target() {
  local target="$1"
  check_state_file_parents "$target" 1 || return 1
  check_install_directory "$(dirname -- "$target")" || return 1
  if _lm_test_path 1 -d "$target" && ! _lm_test_path 1 -L "$target"; then
    log "ERROR: $target is a directory; expected a regular file."
    return 1
  fi
}

# Remove managed autologin and verify the loaded getty before changing keyring PAM.
configure_password_login() {
  local LC_ALL=C target_de="$1" real_user="$2" keyring="$3" no_keyring="$4" preview="$5"
  if [[ $preview -eq 1 ]]; then
    check_password_login_paths "$target_de" "$no_keyring" 0 || return 1
    local auto_status_out="" auto_line="" auto_file="" auto_needs_root=0
    local -a auto_warnings=() auto_notes=()
    auto_status_out="$(env OVERRIDE_DIR="$AUTOLOGIN_DROPIN_DIR" LOGIN_FILE="$LOGIN_FILE" bash "$SCRIPT_DIR/enable-autologin.sh" --status 2>&1 || true)"
    while IFS= read -r auto_line || [[ -n "$auto_line" ]]; do
      [[ -n "$auto_line" ]] || continue
      if [[ "$auto_line" =~ ^enabled\ for\ [^[:space:]]+\ \((.*)\)$ ]]; then
        auto_file="${BASH_REMATCH[1]}"
      elif [[ "$auto_line" == Warning:\ * ]]; then
        # --disable removes these drop-ins, and a later ExecStart= only matters while autologin stays on.
        [[ "$auto_line" == *"PAM keyring unlock is configured"* ||
          "$auto_line" == *"overrides autologin with a later ExecStart="* ||
          "$auto_line" == "Warning: $AUTOLOGIN_DROPIN_DIR/lightxdm-autologin.conf still enables autologin." ]] && continue
        if [[ "$auto_line" == "Warning: $AUTOLOGIN_DROPIN_DIR/override.conf still enables autologin." ]] &&
          is_legacy_autologin_override "$AUTOLOGIN_DROPIN_DIR/override.conf"; then
          continue
        fi
        auto_warnings+=("$auto_line")
      elif [[ "$auto_line" == Note:\ * ]] && autologin_note_needs_root "$auto_line"; then
        [[ "$auto_line" == *"cannot read $LOGIN_FILE;"* ]] || auto_notes+=("$auto_line")
        auto_needs_root=1
      fi
    done <<<"$auto_status_out"
    if [[ -n "$auto_file" ]]; then
      printf 'TTY1 autologin: disable (%s)\n' "$auto_file"
    elif [[ -L "$AUTOLOGIN_DROPIN_DIR/lightxdm-autologin.conf" && ! -e "$AUTOLOGIN_DROPIN_DIR/lightxdm-autologin.conf" ]]; then
      printf 'TTY1 autologin: remove broken symlink (%s/lightxdm-autologin.conf)\n' "$AUTOLOGIN_DROPIN_DIR"
    elif [[ $auto_needs_root -eq 1 ]]; then
      printf 'TTY1 autologin: unknown (needs root — inspect %s live)\n' "$AUTOLOGIN_DROPIN_DIR"
    else
      printf 'TTY1 autologin: already disabled (no lightXDM drop-in)\n'
    fi
    local note_item=""
    for note_item in "${auto_notes[@]}"; do
      printf '%s\n' "$note_item"
    done
    local warn_item=""
    for warn_item in "${auto_warnings[@]}"; do
      printf '%s\n' "$warn_item"
    done
    if [[ $no_keyring -eq 1 ]]; then
      printf 'PAM keyring: skipped (--no-keyring)\n'
      local LOGIN_PATH_STATE="" LOGIN_PATH_REASON=""
      inspect_login_pam_path 1
      if [[ "$LOGIN_PATH_STATE" == "invalid" ]]; then
        log "ERROR: $LOGIN_PATH_REASON; lightXDM will not create it."
        return 1
      elif [[ "$LOGIN_PATH_STATE" == "missing" ]]; then
        log "ERROR: $LOGIN_FILE is missing; lightXDM will not create it."
        return 1
      fi
      local ko_preview_out=""
      ko_preview_out="$(env \
        MACHINE_OWNER_FILE="$MACHINE_OWNER_FILE" \
        LOGIN_FILE="$LOGIN_FILE" \
        PAM_KEYRING_STATE="$PAM_KEYRING_STATE" \
        PAM_LOGIN_BASE_STATE="$PAM_LOGIN_BASE_STATE" \
        GNOME_SESSION_TYPE_DEST="$GNOME_SESSION_TYPE_DEST" \
        OVERRIDE_DIR="$AUTOLOGIN_DROPIN_DIR" \
        DM_STATE_FILE="$DM_STATE_FILE" \
        POLKIT_RULE="${POLKIT_RULE:-/etc/polkit-1/rules.d/49-nopasswd.rules}" \
        bash "$SCRIPT_DIR/uninstall.sh" --keyring-only --dry-run 2>&1)" || return 1
      _login_mode_print_keyring_only_preview "$ko_preview_out"
    else
      configure_pam "$target_de" 1 "$keyring" 0 || return 1
    fi
    return 0
  fi

  require_login_pam_file || return 1
  if [[ $no_keyring -eq 0 ]] || needs_gnome_session_type "$target_de"; then
    check_login_pam_auth 0 || return 1
  fi
  if [[ $no_keyring -eq 0 ]]; then
    ensure_safe_state_dir "$PAM_KEYRING_STATE" 0 || return 1
  fi
  if needs_gnome_session_type "$target_de"; then
    ensure_safe_state_dir "$GNOME_SESSION_TYPE_DEST" 0 || return 1
    local login_check_txt=""
    login_check_txt="$(read_pam_file "$LOGIN_FILE" 0)" || return 1
    local GNOME_PAM_STATUS_ID="" GNOME_PAM_STATUS_MSG="" GNOME_PAM_REQUIRED=0
    inspect_gnome_pam_status "$login_check_txt" "$real_user" "$target_de"
    if [[ "$GNOME_PAM_STATUS_ID" == "edited-block" ]]; then
      log "ERROR: Edited lightXDM GNOME block in $LOGIN_FILE; remove lightXDM's GNOME lines by hand or restore ${LOGIN_FILE}.lightxdm.bak."
      return 1
    elif [[ "$GNOME_PAM_STATUS_ID" == "not-regular" || "$GNOME_PAM_STATUS_ID" == "symlink-ignored" ]]; then
      log "ERROR: $GNOME_PAM_STATUS_MSG"
      return 1
    fi
  fi
  check_password_login_paths "$target_de" "$no_keyring" 1 || return 1
  _login_mode_sudo_script "$SCRIPT_DIR/enable-autologin.sh" --disable --require-password || return 1
  if [[ $no_keyring -eq 1 ]]; then
    _login_mode_keyring_only
  else
    configure_pam "$target_de" 0 "$keyring" 0
  fi
}

# Inspect, adopt, or dismiss pending *.lightxdm-new dotfile updates safely without sudo.
run_dotfile_updates() {
  local LC_ALL=C action="$1" preview="${2:-0}" home="${HOME:-}" had_error=0 pending_count=0
  if [[ -z "$home" ]]; then
    log "ERROR: HOME is unset; cannot inspect pending dotfile updates."
    return 1
  fi
  while [[ "$home" == */ ]]; do
    home="${home%/}"
  done
  [[ -n "$home" ]] || home="/"
  if [[ -L "$home" || ! -d "$home" ]]; then
    log "ERROR: Refusing unsafe home directory: $HOME"
    return 1
  fi
  if [[ ! -x "$home" ]]; then
    log "ERROR: Home directory is unsearchable: $home"
    return 1
  fi
  if [[ $EUID -eq 0 && $preview -eq 0 && "$action" != "diff" ]]; then
    log "Do not run --dotfile-updates $action as root or with sudo; run it as the user who logs in."
    return 1
  fi

  local targets=() gpg_entry
  gpg_entry="$(gpg_autostart_file)" || return 1
  dotfile_update_targets targets "$home" "$gpg_entry"

  _print_dotfile_update_diff() {
    local target="$1" new_file="$2"
    if [[ -L "$target" ]]; then
      printf 'Pending update: %s -> %s (current file is a symlink -> %s)\n' \
        "$new_file" "$target" "$(readlink "$target" 2>/dev/null || echo '?')"
    elif [[ ! -e "$target" ]]; then
      local -a new_lines=()
      mapfile -t new_lines <"$new_file"
      printf 'Pending update: %s -> %s (current file missing; new template has %d line(s))\n' \
        "$new_file" "$target" "${#new_lines[@]}"
    elif [[ ! -f "$target" ]]; then
      printf 'Pending update: %s -> %s (current path is not a regular file)\n' "$new_file" "$target"
    elif [[ ! -r "$target" ]]; then
      printf 'Pending update: %s -> %s (current file is unreadable)\n' "$new_file" "$target"
    elif [[ "$(sha256sum <"$target")" == "$(sha256sum <"$new_file")" ]]; then
      printf 'Pending update: %s -> %s (contents match current file)\n' "$new_file" "$target"
    elif command -v diff >/dev/null 2>&1; then
      local diff_rc=0
      diff -u -- "$target" "$new_file" || diff_rc=$?
      if [[ $diff_rc -gt 1 ]]; then
        return 1
      fi
    else
      printf 'Pending update: %s -> %s (differs from current file; diff unavailable)\n' "$new_file" "$target"
    fi
    return 0
  }

  _adopt_dotfile_update() {
    local target="$1" new_file="$2" mode="$3" is_preview="$4"
    if [[ -L "$target" ]]; then
      log "WARNING: Refusing to replace symlinked dotfile $target with $new_file."
      return 1
    fi
    if [[ -e "$target" && ! -f "$target" ]]; then
      log "WARNING: Refusing to replace non-regular path $target with $new_file."
      return 1
    fi
    case "$target" in
      "$home/.xinitrc" | "$home/.wayland-session" | "$home/.gpg-agent-gnome" | "$home/.gpg-agent-kwallet")
        check_template_syntax "$new_file" || return 1
        ;;
      "$home/.bash_profile")
        # A sourced profile has no shebang, so check_template_syntax would skip it.
        local profile_error=""
        if ! profile_error="$(LC_ALL=C bash -O extglob -n -- "$new_file" 2>&1)"; then
          log "Invalid Bash syntax in $new_file: ${profile_error//$'\n'/ }"
          return 1
        fi
        ;;
    esac
    check_dotfile_copyable "$target" || return 1
    if [[ $is_preview -eq 1 ]]; then
      if [[ -f "$target" ]] && [[ "$(sha256sum <"$target")" != "$(sha256sum <"$new_file")" ]]; then
        printf 'Would adopt %s -> %s (mode %s; preserving existing file before replacing)\n' "$new_file" "$target" "$mode"
      else
        printf 'Would adopt %s -> %s (mode %s) and remove %s\n' "$new_file" "$target" "$mode" "$new_file"
      fi
      return 0
    fi
    local parent_dir="${target%/*}" tmp_dest=""
    mkdir -p -- "$parent_dir" || return 1
    if [[ ! -w "$parent_dir" ]]; then
      log "WARNING: Cannot write parent directory $parent_dir for $target."
      return 1
    fi
    if [[ -f "$target" ]] || [[ ! -e "$target" && ! -L "$target" ]]; then
      preserve_dotfile "$target" "$new_file" || return 1
    fi
    tmp_dest="$(mktemp "${parent_dir}/.${target##*/}.lightxdm.XXXXXX")" || return 1
    if ! { cat -- "$new_file" >"$tmp_dest" && chmod "$mode" -- "$tmp_dest" && mv -Tf -- "$tmp_dest" "$target"; }; then
      rm -f -- "$tmp_dest" 2>/dev/null || true
      log "ERROR: Failed adopting $new_file to $target."
      return 1
    fi
    if state_path_is_safe "$(dotfile_record_file)"; then
      record_dotfile "$target" || log "WARNING: Could not record $target in $(dotfile_record_file)."
    else
      log "WARNING: Unsafe dotfile record state path; skipped recording $target in $(dotfile_record_file)."
    fi
    rm -f -- "$new_file" || return 1
    log "Adopted $new_file -> $target (mode $mode)."
  }

  _dismiss_dotfile_update() {
    local target="$1" new_file="$2" is_preview="$3"
    # Removing the pending copy needs its directory writable, so the preview stops where the live run does.
    check_dotfile_dir_writable "$target" || return 1
    if [[ $is_preview -eq 1 ]]; then
      printf 'Would dismiss %s (keeping %s unchanged)\n' "$new_file" "$target"
      return 0
    fi
    rm -f -- "$new_file" || return 1
    log "Dismissed $new_file (kept $target unchanged)."
  }

  local -a pending_targets=() pending_news=() pending_modes=()
  local idx=0 target="" new_file="" mode=""
  for target in "${targets[@]}"; do
    new_file="${target}.lightxdm-new"
    if ! home_target_parent_is_safe "$target" || ! check_dotfile_dir_writable "$target" search 2>/dev/null; then
      log "WARNING: Skipping pending update check for $target (unsafe or unsearchable parent directory)."
      had_error=1
      continue
    fi
    [[ -e "$new_file" || -L "$new_file" ]] || continue
    pending_count=$((pending_count + 1))
    if [[ -L "$new_file" ]]; then
      log "WARNING: Refusing symlinked pending update file: $new_file"
      had_error=1
      continue
    fi
    if [[ ! -f "$new_file" ]]; then
      log "WARNING: Refusing non-regular pending update file: $new_file"
      had_error=1
      continue
    fi
    if [[ ! -r "$new_file" ]]; then
      log "WARNING: Cannot read pending update file: $new_file"
      had_error=1
      continue
    fi
    case "${target##*/}" in
      .xinitrc | .wayland-session) mode=755 ;;
      .gpg-agent-*) mode=744 ;;
      *) mode=644 ;;
    esac
    pending_targets+=("$target")
    pending_news+=("$new_file")
    pending_modes+=("$mode")
  done

  if [[ $pending_count -eq 0 ]]; then
    if [[ $had_error -eq 0 ]]; then
      printf 'No pending *.lightxdm-new dotfile updates found.\n'
    fi
    return "$had_error"
  fi

  if [[ ${#pending_targets[@]} -eq 0 ]]; then
    return "$had_error"
  fi

  if [[ $preview -eq 1 && "$action" != "diff" ]]; then
    printf 'Dotfile updates (%s; dry run; no files changed):\n' "$action"
  fi

  local reply="" stopped=0
  for ((idx = 0; idx < ${#pending_targets[@]}; idx++)); do
    target="${pending_targets[$idx]}"
    new_file="${pending_news[$idx]}"
    mode="${pending_modes[$idx]}"
    case "$action" in
      diff)
        _print_dotfile_update_diff "$target" "$new_file" || had_error=1
        ;;
      accept)
        _adopt_dotfile_update "$target" "$new_file" "$mode" "$preview" || had_error=1
        ;;
      dismiss)
        _dismiss_dotfile_update "$target" "$new_file" "$preview" || had_error=1
        ;;
      interactive)
        _print_dotfile_update_diff "$target" "$new_file" || had_error=1
        while true; do
          printf 'Action for %s ([a]dopt new / [k]eep current / [s]kip / [q]uit): ' "$target"
          if ! IFS= read -r reply; then
            log "Input closed (EOF); remaining pending updates left untouched."
            stopped=1
            break
          fi
          case "$reply" in
            a | A | adopt)
              _adopt_dotfile_update "$target" "$new_file" "$mode" "$preview" || had_error=1
              break
              ;;
            k | K | keep | d | D | dismiss)
              _dismiss_dotfile_update "$target" "$new_file" "$preview" || had_error=1
              break
              ;;
            s | S | skip | "")
              printf 'Skipped %s\n' "$new_file"
              break
              ;;
            q | Q | quit)
              printf 'Stopped; remaining pending updates left untouched.\n'
              stopped=1
              break
              ;;
            *)
              printf 'Invalid choice (%s); enter a, k, s, or q.\n' "$reply"
              ;;
          esac
        done
        [[ $stopped -eq 1 ]] && break
        ;;
    esac
  done
  return "$had_error"
}

# --- Main ---

main() {
  local install_uid="" shared_login=1 claim_owner=0 owner_lock_fd="" sudo_ready=0 rc
  install_main "$@"
  rc=$?
  [[ -z "$owner_lock_fd" ]] || exec {owner_lock_fd}<&-
  return "$rc"
}

install_main() {
  local DESKTOP_USER="$DESKTOP_USER" set_owner=""
  local installing_template=""
  local display_manager_disabled=0
  local de=""
  local de_specified=0
  local list_only=0
  local dry_run=0
  local non_interactive=0
  local no_packages=0
  local no_keyring=0
  local keyring=""
  local check_keyring=""
  local verify_session=0
  local argument_count=$#
  local no_polkit_rule=0
  local install_login=""
  local update=0
  local status_only=0
  local json_output=0
  local list_sessions=0
  local shell_snippet=""
  local setup_shell=""
  local setup_gpg=""
  local gpg_ssh=0
  # shellcheck disable=SC2034  # Filled and read by name in validate_setup_gpg and apply_gpg_setup.
  local -A gpg_edit
  local preflight_only=0
  local guided=0
  local doctor_only=0
  local recover=0
  local fix_mode=0
  local init_template=0
  local wayland=0
  local uwsm=0
  local from_session=""
  local install_session=""
  local install_session_wayland=0
  local install_session_dest=""
  local install_session_template_exists=0
  local INSTALL_SESSION_GNOME_TEMPLATE=""
  local pam_only=0
  local pam_only_saved=0
  local login_mode=""
  local dotfile_updates=""
  local usage="Usage: bash $0 [-h|--help] [--guided [--dry-run]] [--status [--json]] [--list-sessions [--json]] [--shell-snippet <zsh|fish>] [--setup-shell <zsh|fish|auto|remove> [--dry-run]] [--setup-gpg <gnome|kwallet|auto|remove> [--gpg-ssh] [--dry-run]] [--preflight [--json]] [--doctor [--json]] [--recover [--dry-run] [--de <id>] [--setup-shell <zsh|fish|auto>]] [--fix [--dry-run] [--non-interactive] [--de <id>]] [--login-mode <password|autologin> [--dry-run] [--non-interactive] [--de <id>] [--keyring <gnome|kwallet>] [--no-keyring]] [--dotfile-updates <diff|accept|dismiss|interactive> [--dry-run]] [--install-session <path> [--de <custom-id>] [--wayland] [--uwsm]] [--de <id>] [--list-packages] [--dry-run] [--non-interactive] [--init-template [--wayland] [--uwsm] [--from-session <path>]] [--no-packages] [--keyring <gnome|kwallet>] [--check-keyring <gnome|kwallet|auto> [--json]] [--verify-session [--json]] [--no-keyring] [--autologin|--password-login] [--update] [--pam-only] [--set-owner <user> [--dry-run]]"

  while [[ $# -gt 0 ]]; do
    case "$1" in
      -h | --help)
        echo "$usage"
        cat <<'EOF'

Sets up a desktop from a TTY1 login instead of a display manager: X11 desktops start with startx and Plasma, GNOME and Budgie start on Wayland.
A default run, as your regular user, asks for your sudo password up front (again only if the package download outlasts sudo's timeout):
  - installs the packages for the desktop (detected, chosen from a menu, or --de)
  - copies ~/.bash_profile and ~/.xinitrc (or ~/.wayland-session for Wayland sessions), backing up or saving any existing copies
  - appends keyring unlock lines to /etc/pam.d/login (backup at /etc/pam.d/login.lightxdm.bak)
  - for GNOME, adds a TTY1-only PAM line to register the login session as Wayland
  - disables installed display managers (uninstall.sh re-enables them)

Options:
  --set-owner <user> as root, assign the machine login configuration to this account (optional --dry-run).
                    Use it to adopt an older install or transfer ownership before the new owner's install.
  --de <id>         configure this desktop: plasma gnome xfce lxqt lxde mate cinnamon budgie i3, or a custom
                    id with a ~/.config/lightxdm/.xinitrc-<id> or .wayland-session-<id> template
                    (requires --no-packages; defaults to GNOME Keyring; refuses if both templates exist)
  --list-packages   print the packages for --de <id> and exit; changes nothing
  --dry-run         preview the resolved install for --de <id> and exit; no sudo or file changes
  --non-interactive require --de and fail instead of prompting for sudo credentials
  --init-template   create ~/.config/lightxdm/.xinitrc-<id> (or .wayland-session-<id> for Plasma, GNOME and Budgie) for --de <id> to edit, and exit
                    (any lowercase id: a custom one starts from the i3 template unless --wayland is used)
  --from-session <path> with --init-template [--de <custom-id>], use a session entry's Exec and first DesktopNames entry
                    (infers Wayland for wayland-sessions; derives the id from the entry filename unless --de is given;
                    literal arguments or plain double-quoted words only; no field codes or backslash escapes)
  --install-session <path> validate a custom X11/Wayland .desktop entry, create ~/.config/lightxdm/ template if missing,
                    and run the custom install (--no-packages implied; infers Wayland for wayland-sessions or --wayland;
                    optional --de <custom-id>, --wayland, --uwsm, --dry-run, --non-interactive, --keyring, --no-keyring, --autologin, --password-login, --setup-shell, --setup-gpg, --gpg-ssh)
                    the stock GNOME Wayland entry defaults to the built-in gnome launcher
                    --install-session and --from-session also take a session name without a slash (sway or sway.desktop),
                    looked up in the directories --list-sessions scans; a name that is both X11 and Wayland is refused unless --wayland or --uwsm picks the Wayland entry
  --wayland         with --init-template --de <custom-id>, create a minimal Wayland template (default command: exec <id>); also accepted with --install-session <path>
  --uwsm            with --init-template (--wayland or a wayland-sessions entry) or --install-session <path> for a Wayland entry, start the
                    compositor through uwsm (exec uwsm start -- <command>) so graphical-session.target user services follow it
  --no-packages     skip package installation
  --keyring <gnome|kwallet> choose the PAM keyring backend for a custom id (requires --no-packages;
                    cannot combine with --no-keyring or --init-template)
  --check-keyring <gnome|kwallet|auto> report the existing collection's state from your desktop session and exit
                    (use alone or with --json, without sudo; no service activation or prompts; 0=unlocked, 1=locked, 2=unavailable;
                    auto picks the backend as --setup-gpg auto does and names it on stderr)
  --verify-session  verify the live desktop session (TTY1, session type vs template, keyring unlock, power-off via pkcheck)
                    and exit (use alone or with --json, without sudo; uses loginctl if XDG_SESSION_ID is unset; skips
                    keyring on --no-keyring or unconfigured PAM and power-off if pkcheck is missing; 0=ok, 1=mismatch)
  --no-keyring      skip keyring packages and keyring PAM lines (use with autologin)
  --autologin       also log in on TTY1 without a password (requires --no-keyring)
  --password-login  remove lightXDM's TTY1 autologin override and verify password login before configuring PAM
                    (with --no-keyring, remove lightXDM's keyring PAM setup)
  --update          apply a newer lightXDM to the last finished install with its saved choices, changing
                    only what lightXDM installed and you left as it was: edited dotfiles stay (the template
                    goes beside them as *.lightxdm-new), removed packages stay removed, display managers you
                    enabled stay enabled, PAM lines you removed stay removed (ones a .pacnew merge removed
                    come back); autologin stays as it is (combinable with --dry-run and --non-interactive)
  --pam-only        only add lightXDM's lines (for --de <id>, or the saved desktop) to /etc/pam.d/login
                    (keyring unlock, and GNOME's session-type block); no packages, dotfiles or display
                    managers change, and the saved choices only record the keyring it turns on when
                    targeting the saved desktop (with --no-keyring, only GNOME's block).
                    An explicit built-in --de with --no-keyring works without a home directory
  --status          show the current lightXDM configuration, login-shell hook state, dotfile state, PAM state (including
                    stale-non-gnome in --json when a current-user GNOME block remains on a non-GNOME desktop), disabled
                    display managers and TTY1 autologin status without sudo or changes (use alone, or with --json)
  --json            with --status, --preflight, --doctor, --list-sessions, --check-keyring, or --verify-session, print the read-only result as structured JSON on stdout
  --list-sessions   scan installed X11 and Wayland session entries (system /usr/share and user ~/.local/share),
                    check executables, and suggest --init-template --from-session commands without sudo or changes (use alone, or with --json)
  --shell-snippet <zsh|fish> print the non-bash TTY1 auto-start block for ~/.zprofile ($ZDOTDIR/.zprofile) or
                    ~/.config/fish/config.fish ($XDG_CONFIG_HOME/fish/config.fish) without sudo or changes (use alone)
  --setup-shell <zsh|fish|auto|remove> install, update, or remove the managed TTY1 auto-start hook in ~/.zprofile ($ZDOTDIR/.zprofile)
                    or ~/.config/fish/config.fish ($XDG_CONFIG_HOME/fish/config.fish), when inside $HOME
                    (standalone with optional --dry-run; zsh/fish/auto may also combine with install or --recover)
  --setup-gpg <gnome|kwallet|auto|remove> configure (or remove) a fenced keyring-backed pinentry-program block in
                    ~/.gnupg/gpg-agent.conf ($GNUPGHOME/gpg-agent.conf when inside $HOME) and reload gpg-agent
                    (standalone with optional --gpg-ssh and --dry-run, or combined with install); gnome, kwallet and
                    auto leave gpg-agent.conf as it is, with no reload, when a pinentry-program line outside the block exists
                    (--gpg-ssh then adds nothing)
  --gpg-ssh         with --setup-gpg <gnome|kwallet|auto>, also write enable-ssh-support in the managed block
  --preflight       check user/sudo, the home directory (an unset, missing or non-directory $HOME, or a symlinked one
                    root alone does not control, is a blocker, as the installer refuses it),
                    pacman/systemctl, pacman lock and sync database freshness, getty@tty1.service, display managers,
                    console keymap vs desktop layout, system locale, running kernel modules, NVIDIA modesetting for Wayland, login shell,
                    systemd-homed account, and installed desktops without sudo or changes,
                    then suggest the next command (use alone, or with --json)
  --guided          interactive first-run onboarding wizard: runs --preflight first, helps pick a detected or custom
                    .desktop session or built-in desktop, keyring/autologin mode, --uwsm for a custom Wayland session,
                    and zsh/fish shell hook, prints the
                    equivalent command and --dry-run preview, and asks confirmation before sudo/changes (optional --dry-run)
  --doctor          verify the home directory (an unset, missing or non-directory $HOME, or a symlinked one root alone
                    does not control, fails, as the installer refuses it),
                    post-install session launcher, shell hooks, PAM keyring/GNOME rules (warning on another user or a
                    current-user GNOME block left on a non-GNOME desktop, stale-non-gnome), default keyring/wallet, .pacnew drift,
                    console keymap vs desktop layout, system locale, running kernel modules, NVIDIA modesetting for Wayland,
                    and systemd boot health without sudo or changes, with fix commands (use alone, or with --json)
  --recover         restore broken or paused home session dotfiles from validated templates without sudo or
                    package/PAM/systemd changes, saving any edits as *.lightxdm-edited* and clearing
                    ~/.config/lightxdm/no-autostart (optional --dry-run, --de <id>, and --setup-shell <zsh|fish|auto>)
  --fix             automatically diagnose and repair broken/paused home dotfiles, missing non-bash shell hooks,
                    missing/partial PAM keyring or GNOME rules (and remove a stale-non-gnome current-user GNOME block left
                    on a non-GNOME desktop), masked/disabled getty@tty1.service, and re-enabled display
                    managers; preserves valid user-edited templates, elevates with sudo only when system
                    state needs repair or inspection, and re-runs --doctor
                    (optional --dry-run, --non-interactive, and --de <id>)
  --login-mode <password|autologin> switch an existing setup between password login with PAM keyring unlock
                    (or without keyring unlock with --no-keyring) and passwordless TTY1 autologin without touching
                    dotfiles, packages, shell hooks, or display managers (optional --dry-run, --non-interactive,
                    and for password: --de <id>, --keyring <gnome|kwallet>, --no-keyring)
  --dotfile-updates <diff|accept|dismiss|interactive> inspect, adopt (preserving *.lightxdm-edited* backups,
                    permissions, and installed-dotfiles hashes), or dismiss pending *.lightxdm-new updates
                    left by --update without sudo (optional --dry-run)

uninstall.sh reverts these changes; installed packages stay.
EOF
        exit 0
        ;;
      --list-packages)
        list_only=1
        shift
        ;;
      --set-owner)
        if [[ -z "${2:-}" || "$2" == -* ]]; then
          log "--set-owner requires an account name."
          exit 1
        fi
        set_owner="$2"
        shift 2
        ;;
      --list-sessions)
        list_sessions=1
        shift
        ;;
      --preflight)
        preflight_only=1
        shift
        ;;
      --guided)
        guided=1
        shift
        ;;
      --doctor)
        doctor_only=1
        shift
        ;;
      --shell-snippet)
        if [[ $# -lt 2 || -z "$2" || "$2" == -* ]]; then
          log "Missing argument for --shell-snippet (valid shells: zsh fish)"
          echo "$usage" >&2
          exit 1
        fi
        case "$2" in
          zsh | fish) shell_snippet="$2" ;;
          *)
            log "Invalid shell for --shell-snippet: $2 (valid shells: zsh fish)"
            exit 1
            ;;
        esac
        shift 2
        ;;
      --setup-shell)
        if [[ $# -lt 2 || -z "$2" || "$2" == -* ]]; then
          log "Missing argument for --setup-shell (valid options: zsh fish auto remove)"
          echo "$usage" >&2
          exit 1
        fi
        case "$2" in
          zsh | fish | auto | remove) setup_shell="$2" ;;
          *)
            log "Invalid option for --setup-shell: $2 (valid options: zsh fish auto remove)"
            exit 1
            ;;
        esac
        shift 2
        ;;
      --setup-gpg)
        if [[ $# -lt 2 || -z "$2" || "$2" == -* ]]; then
          log "Missing argument for --setup-gpg (valid options: gnome kwallet auto remove)"
          echo "$usage" >&2
          exit 1
        fi
        case "$2" in
          gnome | kwallet | auto | remove) setup_gpg="$2" ;;
          *)
            log "Invalid option for --setup-gpg: $2 (valid options: gnome kwallet auto remove)"
            exit 1
            ;;
        esac
        shift 2
        ;;
      --gpg-ssh)
        gpg_ssh=1
        shift
        ;;
      --dry-run)
        dry_run=1
        shift
        ;;
      --non-interactive)
        non_interactive=1
        shift
        ;;
      --no-packages)
        no_packages=1
        shift
        ;;
      --no-keyring)
        no_keyring=1
        shift
        ;;
      --keyring)
        if [[ $# -lt 2 || "$2" == -* ]]; then
          log "Missing argument for --keyring (valid backends: gnome kwallet)"
          echo "$usage" >&2
          exit 1
        fi
        case "$2" in
          gnome | kwallet) keyring="$2" ;;
          *)
            log "Invalid keyring backend: $2 (valid backends: gnome kwallet)"
            exit 1
            ;;
        esac
        shift 2
        ;;
      --check-keyring)
        if [[ $# -lt 2 || "$2" == -* ]]; then
          log "Missing argument for --check-keyring (valid backends: gnome kwallet auto)"
          echo "$usage" >&2
          exit 1
        fi
        case "$2" in
          gnome | kwallet | auto) check_keyring="$2" ;;
          *)
            log "Invalid keyring backend: $2 (valid backends: gnome kwallet auto)"
            exit 1
            ;;
        esac
        shift 2
        ;;
      --verify-session)
        verify_session=1
        shift
        ;;
      --no-polkit-rule)
        no_polkit_rule=1
        shift
        ;;
      --autologin | --password-login)
        if [[ -n "$install_login" && "$install_login" != "$1" ]]; then
          log "--autologin and --password-login cannot be combined."
          exit 1
        fi
        install_login="$1"
        shift
        ;;
      --update)
        update=1
        shift
        ;;
      --recover)
        recover=1
        shift
        ;;
      --fix)
        fix_mode=1
        shift
        ;;
      --login-mode)
        if [[ $# -lt 2 || -z "$2" || "$2" == -* ]]; then
          log "Missing argument for --login-mode (valid modes: password autologin)"
          echo "$usage" >&2
          exit 1
        fi
        case "$2" in
          password | autologin) login_mode="$2" ;;
          *)
            log "Invalid login mode: $2 (valid modes: password autologin)"
            exit 1
            ;;
        esac
        shift 2
        ;;
      --dotfile-updates)
        if [[ $# -lt 2 || -z "$2" || "$2" == -* ]]; then
          log "Missing argument for --dotfile-updates (valid actions: diff accept dismiss interactive)"
          echo "$usage" >&2
          exit 1
        fi
        case "$2" in
          diff | accept | dismiss | interactive) dotfile_updates="$2" ;;
          *)
            log "Invalid action for --dotfile-updates: $2 (valid actions: diff accept dismiss interactive)"
            exit 1
            ;;
        esac
        shift 2
        ;;
      --status)
        status_only=1
        shift
        ;;
      --pam-only)
        pam_only=1
        shift
        ;;
      --init-template)
        init_template=1
        shift
        ;;
      --wayland)
        wayland=1
        shift
        ;;
      --uwsm)
        uwsm=1
        shift
        ;;
      --json)
        json_output=1
        shift
        ;;
      --from-session)
        if [[ $# -lt 2 || -z "$2" || "$2" == -* ]]; then
          log "Missing argument for --from-session"
          echo "$usage" >&2
          exit 1
        fi
        from_session="$2"
        shift 2
        ;;
      --install-session)
        if [[ $# -lt 2 || -z "$2" || "$2" == -* ]]; then
          log "Missing argument for --install-session"
          echo "$usage" >&2
          exit 1
        fi
        install_session="$2"
        shift 2
        ;;
      --de)
        if [[ $# -lt 2 || "$2" == -* ]]; then
          log "Missing argument for --de (valid ids: plasma gnome xfce lxqt lxde mate cinnamon budgie i3)"
          echo "$usage" >&2
          exit 1
        fi
        de="$2"
        de_specified=1
        shift 2
        ;;
      *)
        log "Unknown option: $1"
        echo "$usage" >&2
        exit 1
        ;;
    esac
  done

  if [[ -n "$set_owner" ]]; then
    if [[ $argument_count -ne $((2 + dry_run)) ]]; then
      log "--set-owner takes only the account name and optional --dry-run."
      return 1
    fi
    set_machine_owner "$set_owner" "$dry_run"
    return
  fi

  if [[ $json_output -eq 1 && $status_only -eq 0 && $preflight_only -eq 0 && $doctor_only -eq 0 && $list_sessions -eq 0 && -z "$check_keyring" && $verify_session -eq 0 ]]; then
    log "--json requires --status, --preflight, --doctor, --list-sessions, --check-keyring, or --verify-session."
    echo "$usage" >&2
    exit 1
  fi

  if [[ $gpg_ssh -eq 1 && ( -z "$setup_gpg" || "$setup_gpg" == "remove" ) ]]; then
    log "--gpg-ssh requires --setup-gpg <gnome|kwallet|auto>."
    echo "$usage" >&2
    exit 1
  fi

  # PAM and login modes check the home below when they need user state.
  # Other modes follow a trusted link here so diagnostics also see the real home.
  if [[ $pam_only -eq 0 && -z "$login_mode" ]]; then
    follow_home_link || true
  fi

  if [[ $status_only -eq 1 ]]; then
    if [[ $de_specified -eq 1 || $list_only -eq 1 || $list_sessions -eq 1 || -n "$shell_snippet" || -n "$setup_shell" || -n "$setup_gpg" || $gpg_ssh -eq 1 ||
      -n "$install_session" || $preflight_only -eq 1 || $guided -eq 1 || $doctor_only -eq 1 || $recover -eq 1 || $fix_mode -eq 1 || -n "$login_mode" || -n "$dotfile_updates" || $dry_run -eq 1 ||
      $non_interactive -eq 1 || $no_packages -eq 1 || $no_keyring -eq 1 || -n "$keyring" || -n "$check_keyring" || $verify_session -eq 1 ||
      $no_polkit_rule -eq 1 || -n "$install_login" || $update -eq 1 || $init_template -eq 1 || $wayland -eq 1 || $uwsm -eq 1 ||
      -n "$from_session" || $pam_only -eq 1 ]]; then
      log "--status cannot be combined with any other option."
      echo "$usage" >&2
      exit 1
    fi
    if [[ $json_output -eq 1 ]]; then
      show_install_status --json
    else
      show_install_status
    fi
    return 0
  fi

  if [[ $list_sessions -eq 1 ]]; then
    if [[ $de_specified -eq 1 || $list_only -eq 1 || -n "$shell_snippet" || -n "$setup_shell" || -n "$setup_gpg" || $gpg_ssh -eq 1 ||
      -n "$install_session" || $preflight_only -eq 1 || $guided -eq 1 || $doctor_only -eq 1 || $recover -eq 1 || $fix_mode -eq 1 || -n "$login_mode" || -n "$dotfile_updates" ||
      $dry_run -eq 1 || $non_interactive -eq 1 || $no_packages -eq 1 || $no_keyring -eq 1 ||
      -n "$keyring" || -n "$check_keyring" || $verify_session -eq 1 || $no_polkit_rule -eq 1 || -n "$install_login" ||
      $update -eq 1 || $status_only -eq 1 || $init_template -eq 1 ||
      $wayland -eq 1 || $uwsm -eq 1 || -n "$from_session" || $pam_only -eq 1 ]]; then
      log "--list-sessions cannot be combined with any other option (except --json)."
      echo "$usage" >&2
      exit 1
    fi
    if [[ $json_output -eq 1 ]]; then
      list_desktop_sessions --json
    else
      list_desktop_sessions
    fi
    return 0
  fi

  if [[ -n "$shell_snippet" ]]; then
    if [[ $argument_count -ne 2 ]]; then
      log "--shell-snippet cannot be combined with any other option."
      echo "$usage" >&2
      exit 1
    fi
    print_shell_snippet "$shell_snippet"
    return
  fi

  if [[ $preflight_only -eq 1 ]]; then
    if [[ $de_specified -eq 1 || $list_only -eq 1 || $list_sessions -eq 1 || -n "$shell_snippet" || -n "$setup_shell" || -n "$setup_gpg" || $gpg_ssh -eq 1 ||
      -n "$install_session" || $guided -eq 1 || $doctor_only -eq 1 || $recover -eq 1 || $fix_mode -eq 1 || -n "$login_mode" || -n "$dotfile_updates" || $dry_run -eq 1 ||
      $non_interactive -eq 1 || $no_packages -eq 1 || $no_keyring -eq 1 || -n "$keyring" || -n "$check_keyring" || $verify_session -eq 1 ||
      $no_polkit_rule -eq 1 || -n "$install_login" || $update -eq 1 || $status_only -eq 1 || $init_template -eq 1 ||
      $wayland -eq 1 || $uwsm -eq 1 || -n "$from_session" || $pam_only -eq 1 ]]; then
      log "--preflight cannot be combined with any other option (except --json)."
      echo "$usage" >&2
      exit 1
    fi
    local preflight_status=0
    if [[ $json_output -eq 1 ]]; then
      run_preflight --json || preflight_status=$?
    else
      run_preflight || preflight_status=$?
    fi
    return "$preflight_status"
  fi

  if [[ $doctor_only -eq 1 ]]; then
    if [[ $de_specified -eq 1 || $list_only -eq 1 || $list_sessions -eq 1 || -n "$shell_snippet" || -n "$setup_shell" || -n "$setup_gpg" || $gpg_ssh -eq 1 ||
      -n "$install_session" || $preflight_only -eq 1 || $guided -eq 1 || $recover -eq 1 || $fix_mode -eq 1 || -n "$login_mode" || -n "$dotfile_updates" || $dry_run -eq 1 ||
      $non_interactive -eq 1 || $no_packages -eq 1 || $no_keyring -eq 1 || -n "$keyring" || -n "$check_keyring" || $verify_session -eq 1 ||
      $no_polkit_rule -eq 1 || -n "$install_login" || $update -eq 1 || $status_only -eq 1 || $init_template -eq 1 ||
      $wayland -eq 1 || $uwsm -eq 1 || -n "$from_session" || $pam_only -eq 1 ]]; then
      log "--doctor cannot be combined with any other option (except --json)."
      echo "$usage" >&2
      exit 1
    fi
    local doctor_status=0
    if [[ $json_output -eq 1 ]]; then
      run_doctor --json || doctor_status=$?
    else
      run_doctor || doctor_status=$?
    fi
    return "$doctor_status"
  fi

  if [[ $recover -eq 1 ]]; then
    if [[ $list_only -eq 1 || $list_sessions -eq 1 || -n "$shell_snippet" || -n "$setup_gpg" || $gpg_ssh -eq 1 || -n "$install_session" || $preflight_only -eq 1 ||
      $guided -eq 1 || $doctor_only -eq 1 || $fix_mode -eq 1 || -n "$login_mode" || -n "$dotfile_updates" || $non_interactive -eq 1 || $no_packages -eq 1 || $no_keyring -eq 1 ||
      -n "$keyring" || -n "$check_keyring" || $verify_session -eq 1 || $no_polkit_rule -eq 1 || -n "$install_login" ||
      $update -eq 1 || $init_template -eq 1 || $wayland -eq 1 || $uwsm -eq 1 || -n "$from_session" ||
      $pam_only -eq 1 || $status_only -eq 1 || $json_output -eq 1 ]]; then
      log "--recover takes only optional --dry-run, --de <id>, and --setup-shell <zsh|fish|auto>."
      echo "$usage" >&2
      exit 1
    fi
    if [[ "$setup_shell" == "remove" ]]; then
      log "--setup-shell remove must be run standalone (not combined with --recover)."
      echo "$usage" >&2
      exit 1
    fi
    if [[ $de_specified -eq 1 && -z "$de" ]]; then
      log "--de requires a desktop id."
      echo "$usage" >&2
      exit 1
    fi
    if [[ $EUID -eq 0 && $dry_run -eq 0 ]]; then
      log "Do not run --recover as root or with sudo; run it as the user who logs in."
      exit 1
    fi
    check_home_dir_safe || exit 1
    local recover_status=0
    run_recover "$de" "$dry_run" "$setup_shell" || recover_status=$?
    return "$recover_status"
  fi

  if [[ $fix_mode -eq 1 ]]; then
    if [[ $list_only -eq 1 || $list_sessions -eq 1 || -n "$shell_snippet" || -n "$setup_shell" || -n "$setup_gpg" || $gpg_ssh -eq 1 ||
      -n "$install_session" || $preflight_only -eq 1 || $guided -eq 1 || $doctor_only -eq 1 || $recover -eq 1 || -n "$login_mode" || -n "$dotfile_updates" ||
      $no_packages -eq 1 || $no_keyring -eq 1 || -n "$keyring" || -n "$check_keyring" || $verify_session -eq 1 ||
      $no_polkit_rule -eq 1 || -n "$install_login" || $update -eq 1 || $init_template -eq 1 ||
      $wayland -eq 1 || $uwsm -eq 1 || -n "$from_session" || $pam_only -eq 1 || $status_only -eq 1 || $json_output -eq 1 ]]; then
      log "--fix takes only optional --dry-run, --non-interactive, and --de <id>."
      echo "$usage" >&2
      exit 1
    fi
    if [[ $de_specified -eq 1 && -z "$de" ]]; then
      log "--de requires a desktop id."
      echo "$usage" >&2
      exit 1
    fi
    if [[ $EUID -eq 0 && $dry_run -eq 0 ]]; then
      log "Do not run --fix as root or with sudo; run it as the user who logs in."
      exit 1
    fi
    check_home_dir_safe || exit 1
    local fix_status=0
    run_fix "$de" "$dry_run" "$non_interactive" || fix_status=$?
    return "$fix_status"
  fi

  if [[ $update -eq 1 ]]; then
    if [[ $de_specified -eq 1 || $list_only -eq 1 || $list_sessions -eq 1 || -n "$shell_snippet" || -n "$setup_shell" || -n "$setup_gpg" || $gpg_ssh -eq 1 || -n "$install_session" ||
      $preflight_only -eq 1 || $guided -eq 1 || $doctor_only -eq 1 || $recover -eq 1 || $fix_mode -eq 1 || -n "$login_mode" || -n "$dotfile_updates" || $no_packages -eq 1 || $no_keyring -eq 1 || -n "$keyring" ||
      -n "$check_keyring" || $verify_session -eq 1 || $no_polkit_rule -eq 1 || -n "$install_login" || $init_template -eq 1 ||
      $wayland -eq 1 || $uwsm -eq 1 || -n "$from_session" || $pam_only -eq 1 || $status_only -eq 1 ||
      $json_output -eq 1 ]]; then
      log "--update reuses the saved choices and takes only --dry-run and --non-interactive; to change a choice, run $(script_cmd install.sh) with its options."
      exit 1
    fi
    plan_install_owner 0 "$dry_run" || return 1
    if [[ $dry_run -eq 0 && ( $EUID -eq 0 || $shared_login -eq 1 ) ]]; then
      check_root || exit $?
    fi
    check_home_dir_safe || exit 1
    saved_install_de >/dev/null || exit 1
    check_install_choices_path "$(install_choices_file)" || exit 1
    if [[ $shared_login -eq 1 && $dry_run -eq 0 ]] && {
      pam_path_needs_sudo "$LOGIN_FILE" 0 ||
        pam_path_needs_sudo "${LOGIN_FILE}.lightxdm.bak" 2 ||
        pam_path_needs_sudo "$PAM_KEYRING_STATE" 1 ||
        pam_path_needs_sudo "$PAM_LOGIN_BASE_STATE" 1
    }; then
      authenticate_sudo "$non_interactive" "$DESKTOP_USER"
      sudo_ready=1
    fi
    if [[ $shared_login -eq 1 ]]; then
      start_update_run "$dry_run"
    else
      UPDATE_RUN=1
    fi
    local saved_output saved_args=()
    saved_output="$(saved_install_args "$dry_run")" || exit 1
    mapfile -t saved_args <<<"$saved_output"
    if [[ $dry_run -eq 1 ]]; then
      saved_args+=(--dry-run)
    fi
    if [[ $non_interactive -eq 1 ]]; then
      saved_args+=(--non-interactive)
    fi
    log "Updating with the saved choices: ${saved_args[*]}"
    install_main "${saved_args[@]}"
    return
  fi
  if [[ -n "$check_keyring" ]]; then
    if [[ $argument_count -ne $((2 + json_output)) ]]; then
      log "--check-keyring cannot be combined with any other option."
      exit 1
    fi
    if [[ $EUID -eq 0 ]]; then
      log "Do not run --check-keyring as root or with sudo; run it in the desktop user's session."
      exit 1
    fi
    if [[ "$check_keyring" == "auto" ]]; then
      # Same resolution as --setup-gpg auto: saved install choices, PAM state, then the detected
      # desktop, falling back to gnome. The note goes to stderr so --json stdout stays valid JSON.
      check_keyring="$(resolve_setup_gpg auto "" "")" || exit 1
      log "--check-keyring auto: using $check_keyring"
    fi
    local check_status=0
    if [[ $json_output -eq 1 ]]; then
      check_keyring_unlocked "$check_keyring" --json || check_status=$?
    else
      check_keyring_unlocked "$check_keyring" || check_status=$?
    fi
    exit "$check_status"
  fi
  if [[ $verify_session -eq 1 ]]; then
    if [[ $argument_count -ne $((1 + json_output)) ]]; then
      log "--verify-session cannot be combined with any other option."
      exit 1
    fi
    if [[ $EUID -eq 0 ]]; then
      log "Do not run --verify-session as root or with sudo; run it in the desktop user's session."
      exit 1
    fi
    local verify_status=0
    if [[ $json_output -eq 1 ]]; then
      run_verify_session --json || verify_status=$?
    else
      run_verify_session || verify_status=$?
    fi
    exit "$verify_status"
  fi

  if [[ $guided -eq 1 ]]; then
    if [[ $argument_count -ne $((1 + dry_run)) ]]; then
      log "--guided takes only optional --dry-run."
      echo "$usage" >&2
      exit 1
    fi
    run_guided_wizard "$dry_run"
    return
  fi

  if [[ -n "$login_mode" ]]; then
    if [[ $list_only -eq 1 || $list_sessions -eq 1 || -n "$shell_snippet" || -n "$setup_shell" || -n "$setup_gpg" || $gpg_ssh -eq 1 ||
      -n "$install_session" || $preflight_only -eq 1 || $guided -eq 1 || $doctor_only -eq 1 || $recover -eq 1 || $fix_mode -eq 1 || -n "$dotfile_updates" ||
      $no_packages -eq 1 || -n "$check_keyring" || $verify_session -eq 1 ||
      $no_polkit_rule -eq 1 || -n "$install_login" || $update -eq 1 || $init_template -eq 1 ||
      $wayland -eq 1 || $uwsm -eq 1 || -n "$from_session" || $pam_only -eq 1 || $status_only -eq 1 || $json_output -eq 1 ]]; then
      log "--login-mode takes only optional --dry-run, --non-interactive, and (with password) --de <id> / --keyring <gnome|kwallet> / --no-keyring."
      echo "$usage" >&2
      exit 1
    fi
    if [[ "$login_mode" == "autologin" && ( $de_specified -eq 1 || -n "$keyring" || $no_keyring -eq 1 ) ]]; then
      log "--login-mode autologin does not take --de, --keyring, or --no-keyring."
      echo "$usage" >&2
      exit 1
    fi
    if [[ -n "$keyring" && $no_keyring -eq 1 ]]; then
      log "--keyring cannot be combined with --no-keyring."
      echo "$usage" >&2
      exit 1
    fi
    if [[ $de_specified -eq 1 && -z "$de" ]]; then
      log "--de requires a desktop id."
      echo "$usage" >&2
      exit 1
    fi
    check_home_dir_safe || exit 1
    local login_mode_status=0
    run_login_mode "$login_mode" "$de" "$de_specified" "$keyring" "$dry_run" "$non_interactive" "$no_keyring" || login_mode_status=$?
    return "$login_mode_status"
  fi

  if [[ -n "$dotfile_updates" ]]; then
    if [[ $de_specified -eq 1 || $list_only -eq 1 || $list_sessions -eq 1 || -n "$shell_snippet" || -n "$setup_shell" || -n "$setup_gpg" || $gpg_ssh -eq 1 ||
      -n "$install_session" || $preflight_only -eq 1 || $guided -eq 1 || $doctor_only -eq 1 || $recover -eq 1 || $fix_mode -eq 1 ||
      $non_interactive -eq 1 || $no_packages -eq 1 || $no_keyring -eq 1 || -n "$keyring" || -n "$check_keyring" || $verify_session -eq 1 ||
      $no_polkit_rule -eq 1 || -n "$install_login" || $update -eq 1 || $init_template -eq 1 ||
      $wayland -eq 1 || $uwsm -eq 1 || -n "$from_session" || $pam_only -eq 1 || $status_only -eq 1 || $json_output -eq 1 ]]; then
      log "--dotfile-updates takes only optional --dry-run."
      echo "$usage" >&2
      exit 1
    fi
    check_home_dir_safe || exit 1
    local dotfile_updates_status=0
    run_dotfile_updates "$dotfile_updates" "$dry_run" || dotfile_updates_status=$?
    return "$dotfile_updates_status"
  fi

  if [[ -n "$from_session" ]]; then
    if [[ $init_template -eq 0 || ( $de_specified -eq 1 && -z "$de" ) ]]; then
      log "--from-session requires --init-template --de <custom-id>."
      echo "$usage" >&2
      exit 1
    fi
    case "$de" in
      plasma | gnome | budgie | xfce | lxqt | lxde | mate | cinnamon | i3)
        log "--from-session is only for custom ids; $de has a built-in template."
        exit 1
        ;;
    esac
  fi

  if [[ $wayland -eq 1 && $init_template -eq 0 && -z "$install_session" ]]; then
    log "--wayland requires --init-template --de <custom-id> or --install-session <path>."
    echo "$usage" >&2
    exit 1
  fi

  if [[ $uwsm -eq 1 ]]; then
    if [[ $init_template -eq 0 && -z "$install_session" ]]; then
      log "--uwsm requires --init-template --wayland --de <custom-id> or --install-session <path>."
      echo "$usage" >&2
      exit 1
    fi
    if [[ $init_template -eq 1 ]] && is_builtin_de_id "$de"; then
      log "--uwsm is only for custom ids; $de has a built-in template."
      exit 1
    fi
  fi

  if [[ "$install_login" == --autologin && $no_keyring -eq 0 ]]; then
    log "--autologin requires --no-keyring: autologin passes no password, so PAM cannot unlock the keyring."
    echo "$usage" >&2
    exit 1
  fi

  if [[ $pam_only -eq 1 ]]; then
    if [[ -n "$install_login" || $list_only -eq 1 || $init_template -eq 1 || -n "$setup_shell" || -n "$setup_gpg" || $gpg_ssh -eq 1 || -n "$install_session" ]]; then
      log "--pam-only changes only $LOGIN_FILE and cannot be combined with --autologin, --password-login, --list-packages, --init-template, --setup-shell, --setup-gpg or --install-session."
      echo "$usage" >&2
      exit 1
    fi
    # Enabling a keyring updates matching choices. Even with --no-keyring, a custom
    # desktop can get its GNOME session type from saved choices or a home template.
    if [[ $no_keyring -eq 0 ]] || ! is_builtin_de_id "$de"; then
      check_home_dir_safe || exit 1
      plan_install_owner 0 "$dry_run" || return 1
      # The saved desktop still works after its session template is gone.
      if [[ $de_specified -eq 0 ]]; then
        de="$(saved_install_de)" || exit 1
        de_specified=1
        pam_only_saved=1
      elif [[ -n "$de" && "$de" == "$(saved_install_de 2>/dev/null)" ]]; then
        pam_only_saved=1
      fi
    fi
    # A PAM-only run installs no packages (custom ids need --no-packages anyway).
    no_packages=1
  fi

  if [[ $init_template -eq 1 ]]; then
    if [[ $list_only -eq 1 || $dry_run -eq 1 || $non_interactive -eq 1 || $no_packages -eq 1 || $no_keyring -eq 1 || -n "$keyring" || $no_polkit_rule -eq 1 || -n "$install_login" || -n "$setup_shell" || -n "$setup_gpg" || $gpg_ssh -eq 1 || -n "$install_session" ]]; then
      log "--init-template takes only --de <id> and optional --wayland, --uwsm and --from-session <path> for custom ids; it creates the template and exits without installing."
      echo "$usage" >&2
      exit 1
    fi
    if [[ $de_specified -eq 0 && -z "$from_session" ]]; then
      log "--init-template requires --de <id>"
      echo "$usage" >&2
      exit 1
    fi
    # The template belongs in the desktop user's home, not root's.
    if [[ $EUID -eq 0 ]]; then
      log "Do not run --init-template as root or with sudo; run it as the user who will log in."
      exit 1
    fi
    if [[ -n "$from_session" ]]; then
      local RESOLVED_SESSION_ENTRY=""
      resolve_session_name_arg "$from_session" --from-session "$((wayland || uwsm))" || exit 1
      from_session="$RESOLVED_SESSION_ENTRY"
      if [[ $wayland -eq 0 ]] && session_entry_is_wayland "$from_session"; then
        wayland=1
      fi
    fi
    if [[ $uwsm -eq 1 && $wayland -eq 0 ]]; then
      log "--uwsm with --init-template requires --wayland or a wayland-sessions entry: uwsm starts Wayland compositors, not X11 sessions."
      echo "$usage" >&2
      exit 1
    fi
    init_xinitrc_template "$de" "$wayland" "$from_session" "" 0 "$uwsm"
    exit $?
  fi

  if [[ -n "$install_session" ]]; then
    if [[ $list_only -eq 1 ]]; then
      log "--list-packages cannot be combined with --install-session."
      echo "$usage" >&2
      exit 1
    fi
    if [[ "$setup_shell" == "remove" ]]; then
      log "--setup-shell remove must be run standalone (not combined with install)."
      echo "$usage" >&2
      exit 1
    fi
    if [[ -n "$keyring" && $no_keyring -eq 1 ]]; then
      log "--keyring cannot be combined with --no-keyring."
      exit 1
    fi
    local RESOLVED_SESSION_ENTRY=""
    resolve_session_name_arg "$install_session" --install-session "$((wayland || uwsm))" || exit 1
    install_session="$RESOLVED_SESSION_ENTRY"
    local INSTALL_SESSION_DE="" INSTALL_SESSION_WAYLAND=0 INSTALL_SESSION_DEST="" INSTALL_SESSION_TEMPLATE_EXISTS=0
    prepare_install_session "$install_session" "$de" "$de_specified" "$wayland" "$uwsm" "$keyring" || exit 1
    de="$INSTALL_SESSION_DE"
    if [[ "$de" == gnome ]]; then
      install_session=""
    fi
    de_specified=1
    no_packages=1
    install_session_wayland="$INSTALL_SESSION_WAYLAND"
    install_session_dest="$INSTALL_SESSION_DEST"
    install_session_template_exists="$INSTALL_SESSION_TEMPLATE_EXISTS"
  fi

  if [[ -n "$keyring" ]]; then
    if [[ $no_keyring -eq 1 ]]; then
      log "--keyring cannot be combined with --no-keyring."
      exit 1
    fi
    if [[ $de_specified -eq 0 ]]; then
      log "--keyring requires --de <custom-id>."
      exit 1
    fi
    case "$de" in
      plasma | gnome | xfce | lxqt | lxde | mate | cinnamon | budgie | i3)
        log "--keyring is only for custom ids; $de already has a keyring backend."
        exit 1
        ;;
    esac
  fi

  if [[ $non_interactive -eq 1 && $de_specified -eq 0 ]]; then
    log "--non-interactive requires --de <id>"
    echo "$usage" >&2
    exit 1
  fi

  if [[ $no_polkit_rule -eq 1 ]]; then
    log "--no-polkit-rule is no longer needed: lightXDM does not install a Polkit rule."
  fi

  if [[ -n "$setup_shell" && $de_specified -eq 0 ]]; then
    if [[ $list_only -eq 1 || $no_packages -eq 1 || $no_keyring -eq 1 || $no_polkit_rule -eq 1 || -n "$install_login" || -n "$setup_gpg" || $gpg_ssh -eq 1 ]]; then
      log "Standalone --setup-shell takes only optional --dry-run (or combine zsh/fish/auto with --recover or --de <id>)."
      echo "$usage" >&2
      exit 1
    fi
    if [[ $EUID -eq 0 && $dry_run -eq 0 ]]; then
      log "Do not run --setup-shell standalone as root or with sudo; run it as the user who logs in."
      exit 1
    fi
    check_home_dir_safe || exit 1
    local setup_shell_status=0
    apply_shell_hook "$setup_shell" "$dry_run" || setup_shell_status=$?
    return "$setup_shell_status"
  fi

  if [[ "$setup_shell" == "remove" ]]; then
    log "--setup-shell remove must be run standalone (not combined with install)."
    echo "$usage" >&2
    exit 1
  fi

  if [[ -n "$setup_gpg" && $de_specified -eq 0 ]]; then
    if [[ $list_only -eq 1 || $non_interactive -eq 1 || $no_packages -eq 1 || $no_keyring -eq 1 || -n "$keyring" || $no_polkit_rule -eq 1 || -n "$install_login" || $wayland -eq 1 || $uwsm -eq 1 || -n "$from_session" ]]; then
      log "Standalone --setup-gpg takes only optional --gpg-ssh and --dry-run (or combine with --de <id> / --install-session)."
      echo "$usage" >&2
      exit 1
    fi
    if [[ $EUID -eq 0 && $dry_run -eq 0 ]]; then
      log "Do not run --setup-gpg standalone as root or with sudo; run it as the user who logs in."
      exit 1
    fi
    check_home_dir_safe || exit 1
    validate_setup_gpg gpg_edit "$setup_gpg" "$dry_run" "$gpg_ssh" || return 1
    local setup_gpg_status=0
    apply_gpg_setup gpg_edit "$dry_run" || setup_gpg_status=$?
    return "$setup_gpg_status"
  fi

  if [[ -n "$setup_gpg" ]]; then
    if [[ "$setup_gpg" == "remove" ]]; then
      log "--setup-gpg remove must be run standalone (not combined with install)."
      echo "$usage" >&2
      exit 1
    fi
    if [[ $no_keyring -eq 1 && "$setup_gpg" == "auto" ]]; then
      log "--setup-gpg auto cannot be combined with --no-keyring; remove --no-keyring or pass --setup-gpg gnome/kwallet explicitly."
      echo "$usage" >&2
      exit 1
    fi
  fi

  if [[ $dry_run -eq 1 ]]; then
    if [[ $de_specified -eq 0 ]]; then
      log "--dry-run requires --de <id>"
      echo "$usage" >&2
      exit 1
    fi
    if [[ $list_only -eq 1 ]]; then
      log "Use either --dry-run or --list-packages."
      exit 1
    fi
  fi

  if [[ $list_only -eq 1 ]]; then
    if [[ -n "$setup_shell" || -n "$setup_gpg" || $gpg_ssh -eq 1 || "$install_login" == --password-login ]]; then
      log "--list-packages cannot be combined with --setup-shell, --setup-gpg or --password-login."
      echo "$usage" >&2
      exit 1
    fi
    if [[ $de_specified -eq 0 ]]; then
      log "--list-packages requires --de <id> (valid ids: plasma gnome xfce lxqt lxde mate cinnamon budgie i3)"
      echo "$usage" >&2
      exit 1
    fi
    case "$de" in
      plasma | gnome | xfce | lxqt | lxde | mate | cinnamon | budgie | i3)
        if [[ $no_keyring -eq 1 ]]; then
          list_packages "$de" --no-keyring
        else
          list_packages "$de"
        fi
        exit 0
        ;;
      *)
        log "Unsupported desktop environment: $de; --list-packages requires a built-in desktop id (valid ids: plasma gnome xfce lxqt lxde mate cinnamon budgie i3)"
        exit 1
        ;;
    esac
  fi

  if [[ $de_specified -eq 1 && -z "$install_session" && $pam_only_saved -eq 0 ]]; then
    case "$de" in
      plasma | gnome | xfce | lxqt | lxde | mate | cinnamon | budgie | i3) ;;
      *)
        # Explicit character list: [a-z] ranges miss "i" under some locales (for example tr_TR).
        local custom_template=""
        if [[ -n "$de" && "$de" != *[!abcdefghijklmnopqrstuvwxyz0123456789_-]* ]]; then
          custom_template="$(xinitrc_template "$de")" || exit 1
        fi
        if [[ $no_packages -ne 1 || -z "$de" || "$de" == *[!abcdefghijklmnopqrstuvwxyz0123456789_-]* || ! -f "$custom_template" ]]; then
          log "Unsupported desktop environment: $de (valid ids: plasma gnome xfce lxqt lxde mate cinnamon budgie i3)"
          if [[ -n "$de" && "$de" != *[!abcdefghijklmnopqrstuvwxyz0123456789_-]* ]]; then
            if [[ ! -f "$custom_template" ]]; then
              local init_wayland_flag=""
              [[ "${custom_template##*/}" == .wayland-session-* ]] && init_wayland_flag=" --wayland"
              log "For a custom session, create its template first: $(script_cmd install.sh) --init-template${init_wayland_flag} --de $de"
            else
              log "Custom sessions need --no-packages (install their packages yourself): $(script_cmd install.sh) --no-packages --de $de"
            fi
          fi
          exit 1
        fi
        ;;
    esac
  fi

  # The install writes dotfiles under $HOME: refuse an unsafe one before the preview and before sudo.
  if [[ $pam_only -eq 0 ]]; then
    check_home_dir_safe || exit 1
    check_install_choices_path "$(install_choices_file)" || exit 1
  elif [[ $no_keyring -eq 0 ]]; then
    check_install_choices_path "$(install_choices_file)" "$de" || exit 1
  fi
  if [[ -n "$setup_gpg" ]]; then
    validate_setup_gpg gpg_edit "$setup_gpg" "$dry_run" "$gpg_ssh" "$de" "$keyring" || return 1
  fi
  plan_install_owner "$((pam_only == 0))" "$dry_run" || return 1
  local real_user="$DESKTOP_USER"
  if [[ $shared_login -eq 0 && ( $pam_only -eq 1 || -n "$install_login" ) ]]; then
    log "$OWNER_NOTE The requested login change requires the machine login owner."
    return 1
  fi
  if [[ $dry_run -eq 1 ]]; then
    if [[ $pam_only -eq 1 ]]; then
      local pam_only_keyring="$keyring"
      if [[ $no_keyring -eq 0 && -z "$pam_only_keyring" ]]; then
        pam_only_keyring="$(_resolve_password_keyring_backend "$de" "" 1)"
      fi
      preview_pam_only "$de" "$no_keyring" "$pam_only_keyring" "$real_user"
    elif [[ -n "$install_session" ]]; then
      local mode_label="x11" template_action="create" preview_rc=0 preview_tmpl_dir=""
      local SESSION_PREVIEW_TEMPLATE="" SESSION_PREVIEW_DEST=""
      [[ $install_session_wayland -eq 1 ]] && mode_label="wayland"
      [[ $install_session_template_exists -eq 1 ]] && template_action="reuse"
      printf 'Session entry: %s (de=%s, mode=%s, template=%s %s)\n' \
        "$install_session" "$de" "$mode_label" "$template_action" "$install_session_dest"
      if [[ $install_session_template_exists -eq 0 ]]; then
        local preview_tmpl_name=".xinitrc-$de"
        [[ $install_session_wayland -eq 1 ]] && preview_tmpl_name=".wayland-session-$de"
        preview_tmpl_dir="$(mktemp -d)" || return 1
        SESSION_PREVIEW_TEMPLATE="$preview_tmpl_dir/$preview_tmpl_name"
        SESSION_PREVIEW_DEST="$install_session_dest (would create from $install_session)"
        if ! init_xinitrc_template "$de" "$install_session_wayland" "$install_session" "$SESSION_PREVIEW_TEMPLATE" 1 "$uwsm"; then
          SESSION_PREVIEW_TEMPLATE=""
          SESSION_PREVIEW_DEST=""
          rm -rf -- "$preview_tmpl_dir"
          return 1
        fi
      fi
      preview_install "$de" "$no_packages" "$no_keyring" "$install_login" "$keyring" "$real_user" || preview_rc=$?
      if [[ -n "$preview_tmpl_dir" ]]; then
        SESSION_PREVIEW_TEMPLATE=""
        SESSION_PREVIEW_DEST=""
        rm -rf -- "$preview_tmpl_dir"
      fi
      [[ $preview_rc -eq 0 ]] || return "$preview_rc"
      if [[ -n "$setup_shell" ]]; then
        apply_shell_hook "$setup_shell" 1 || return $?
      fi
      if [[ -n "$setup_gpg" ]]; then
        apply_gpg_setup gpg_edit 1 || return $?
      fi
    else
      preview_install "$de" "$no_packages" "$no_keyring" "$install_login" "$keyring" "$real_user" || return $?
      if [[ -n "$setup_shell" ]]; then
        apply_shell_hook "$setup_shell" 1 || return $?
      fi
      if [[ -n "$setup_gpg" ]]; then
        apply_gpg_setup gpg_edit 1 || return $?
      fi
    fi
    return $?
  fi

  if [[ -n "$setup_shell" ]]; then
    validate_setup_shell "$setup_shell" || exit 1
  fi
  # Before sudo: --pam-only disables no display manager.
  if [[ $shared_login -eq 1 && $pam_only -eq 0 ]]; then
    check_display_manager_unit_file || exit 1
  fi

  log "$OWNER_NOTE"
  if [[ $sudo_ready -ne 1 && ( $shared_login -eq 1 || $EUID -eq 0 ) ]]; then
    check_root
    authenticate_sudo "$non_interactive" "$real_user"
  fi

  if [[ -z "$de" ]]; then
    local detected_output detected_des=()
    detected_output="$(detect_de)"
    if [[ -n "$detected_output" ]]; then
      mapfile -t detected_des <<<"$detected_output"
    fi

    if [[ ${#detected_des[@]} -le 1 ]]; then
      de="${detected_des[0]:-unknown}"
      if [[ "$de" == "unknown" ]]; then
        de=$(prompt_de_selection) || {
          local menu_rc=$?
          if [[ $menu_rc -eq 2 ]]; then
            exit 0
          fi
          log "No desktop environment was chosen. Pass --de <id> to select one (plasma, gnome, budgie, xfce, lxqt, lxde, mate, cinnamon, i3). Exiting."
          exit 1
        }
      else
        log "Detected desktop environment: $de"
      fi
    else
      local candidate supported_des=()
      for candidate in "${detected_des[@]}"; do
        case "$candidate" in
          unknown | "") ;;
          *)
            supported_des+=("$candidate")
            ;;
        esac
      done

      if [[ ${#supported_des[@]} -eq 0 ]]; then
        de="${detected_des[0]}"
        log "Detected desktop environment: $de"
      else
        if [[ ${#supported_des[@]} -eq 1 ]]; then
          de="${supported_des[0]}"
          log "Detected desktop environment: $de"
        else
          de=$(prompt_detected_de_selection "${supported_des[@]}") || {
            local menu_rc=$?
            if [[ $menu_rc -eq 2 ]]; then
              exit 0
            fi
            log "No desktop environment was chosen. Pass --de <id> to select one (detected: ${supported_des[*]}). Exiting."
            exit 1
          }
        fi
      fi
    fi
  fi

  installing_template="$install_session_dest"
  if [[ $pam_only -eq 0 && -z "$installing_template" ]]; then
    installing_template="$(xinitrc_template "$de")" || exit 1
  fi
  if [[ $shared_login -eq 1 ]]; then
    if [[ $pam_only -eq 0 ]]; then
      check_tty1_getty "${UPDATE_RUN:-0}" || exit 1
    elif [[ $no_keyring -eq 0 ]]; then
      keyring="$(_resolve_password_keyring_backend "$de" "$keyring" 0)" || exit 1
    fi
    check_install_login_paths "$de" "$no_keyring" "$install_login" "$real_user" "$keyring" || exit 1
  fi

  if [[ $pam_only -eq 1 ]]; then
    if [[ $no_keyring -eq 1 ]]; then
      log "Skipping keyring PAM configuration (--no-keyring)."
    else
      configure_pam "$de" 0 "$keyring"
      update_install_choices_keyring "$keyring" 0 "$de" || return 1
    fi
    configure_gnome_session_type "$de" "$real_user"
    log "Done (--pam-only): only $LOGIN_FILE and GNOME's session-type file were set up; packages, dotfiles and display managers are unchanged, and the saved choices change only to record the keyring now in use."
    return 0
  fi

  if [[ -n "$install_session" ]]; then
    if [[ $install_session_template_exists -eq 0 ]]; then
      # quiet: its "then run: --no-packages --de" hint names the install this run is already doing.
      init_xinitrc_template "$de" "$install_session_wayland" "$install_session" "" 1 "$uwsm" || exit 1
      log "Created session template $install_session_dest from $install_session."
    else
      log "Using existing session template $install_session_dest (preserving customizations)."
    fi
  fi

  local template="$installing_template" is_wayland=0 session_dotfile=".xinitrc" manual_start="startx"
  install_step="check_template_syntax"
  check_template_syntax "$template" || exit 1
  if [[ "${template##*/}" == .wayland-session-* ]]; then
    is_wayland=1
    session_dotfile=".wayland-session"
    # shellcheck disable=SC2088  # shown to the user as text, never expanded
    manual_start="~/.wayland-session"
  fi
  if [[ ! -f "$template" ]]; then
    if [[ $is_wayland -eq 1 ]]; then
      log "No Wayland session template for $de: $template. Installation aborted."
    else
      log "No .xinitrc template for $de: $template. Installation aborted."
    fi
    exit 1
  fi
  check_template_not_self "$de" "$template" || exit 1

  # Globals, not locals: the EXIT trap runs after main's locals are gone.
  install_step=""
  completed_steps=()
  # shellcheck disable=SC2154  # install_status is assigned inside the trap string
  trap '
    install_status=$?
    if [[ $install_status -ne 0 && -n "${install_step:-}" ]]; then
      log "Install stopped during $install_step; already done: ${completed_steps[*]:-none}"
      log "After fixing the error, rerunning install.sh is safe; uninstall.sh reverts configuration changes (installed packages stay)."
    fi
    exit "$install_status"
  ' EXIT

  if [[ $claim_owner -eq 1 ]]; then
    write_machine_owner "$install_uid" sudo || exit 1
    log "Machine login owner: UID $install_uid."
  fi
  RECORDED_PACKAGES=()
  if [[ $shared_login -eq 0 ]]; then
    log "Configuring home files only."
  elif [[ $no_packages -eq 1 ]]; then
    log "Skipping package installation (--no-packages)."
  else
    install_step="install_packages"
    if [[ $no_keyring -eq 1 ]]; then
      install_packages "$de" --no-keyring
    else
      install_packages "$de"
    fi
    completed_steps+=("$install_step")
  fi
  install_step="check_session_commands"
  check_session_commands "$template" || exit 1
  install_step="copy_dotfiles"
  copy_dotfiles "$de"
  completed_steps+=("$install_step")
  if [[ "${UPDATE_RUN:-0}" == 1 ]]; then
    install_step="refresh_shell_hooks"
    refresh_managed_shell_hooks_on_update 0
    completed_steps+=("$install_step")
  fi
  local resolved_setup_shell=""
  if [[ -n "$setup_shell" ]]; then
    install_step="apply_shell_hook"
    apply_shell_hook "$setup_shell" 0 || exit 1
    resolved_setup_shell="$(resolve_setup_shell "$setup_shell")" || exit 1
    completed_steps+=("$install_step")
  fi
  if [[ -n "$setup_gpg" ]]; then
    install_step="apply_gpg_setup"
    apply_gpg_setup gpg_edit 0 || exit 1
    completed_steps+=("$install_step")
  fi
  local login_shell shell_profile="" shell_hint="" shell_hook_configured=0
  local SHELL_HOOK_STATUS_LOGIN_SHELL="" SHELL_HOOK_STATUS_KIND="" SHELL_HOOK_STATUS_PATH=""
  local SHELL_HOOK_STATUS_DISPLAY="" SHELL_HOOK_STATUS_STATE="" SHELL_HOOK_STATUS_TEXT=""
  inspect_shell_hook_status "$real_user"
  login_shell="$SHELL_HOOK_STATUS_LOGIN_SHELL"
  if [[ -n "$login_shell" && "$login_shell" != *bash && "$SHELL_HOOK_STATUS_STATE" != ambiguous ]]; then
    local main_hook_kind="" main_env_outside=0 main_hook_problem=0
    case "$login_shell" in
      *zsh) main_hook_kind="zsh" ;;
      *fish) main_hook_kind="fish" ;;
    esac
    if [[ -n "$main_hook_kind" ]]; then
      if [[ "$resolved_setup_shell" == "$main_hook_kind" ]]; then
        shell_hook_configured=1
      else
        case "$SHELL_HOOK_STATUS_STATE" in
          outside-home)
            main_env_outside=1
            case "$main_hook_kind" in
              zsh) shell_profile="\$ZDOTDIR/.zprofile" ;;
              fish) shell_profile="\$XDG_CONFIG_HOME/fish/config.fish" ;;
            esac
            shell_hint="configured shell directory is outside \$HOME; move it inside \$HOME or add the TTY1 snippet manually with '$(script_cmd install.sh) --shell-snippet $main_hook_kind'"
            ;;
          custom)
            shell_hook_configured=1
            ;;
          managed)
            shell_hook_configured=1
            if ! managed_shell_hook_is_current "$main_hook_kind" "$SHELL_HOOK_STATUS_PATH"; then
              log "WARNING: $SHELL_HOOK_STATUS_DISPLAY has an older lightXDM TTY1 auto-start block; update it with '$(script_cmd install.sh) --setup-shell $main_hook_kind'."
            fi
            ;;
          symlink | malformed | not-regular | unreadable | unsearchable | refused-symlink-dir)
            main_hook_problem=1
            shell_profile="$SHELL_HOOK_STATUS_DISPLAY"
            shell_hint="run '$(script_cmd install.sh) --setup-shell $main_hook_kind' or '$(script_cmd install.sh) --shell-snippet $main_hook_kind' (see $(doc_path startx-autologin.md))"
            log "WARNING: Login shell for $real_user is $login_shell, and shell hook at $shell_profile cannot be trusted or read ($SHELL_HOOK_STATUS_STATE). Inspect $shell_profile and update with $shell_hint."
            ;;
          *)
            shell_profile="$SHELL_HOOK_STATUS_DISPLAY"
            shell_hint="run '$(script_cmd install.sh) --setup-shell $main_hook_kind' or '$(script_cmd install.sh) --shell-snippet $main_hook_kind' (see $(doc_path startx-autologin.md))"
            ;;
        esac
      fi
    else
      # shellcheck disable=SC2088 # literal home-relative display path for user instructions
      shell_profile="~/.profile"
      shell_hint="see $(doc_path startx-autologin.md)"
    fi
    if [[ $shell_hook_configured -eq 0 && $main_hook_problem -eq 0 ]]; then
      if [[ $main_env_outside -eq 1 ]]; then
        log "WARNING: Login shell for $real_user is $login_shell, which does not read ~/.bash_profile ($shell_hint)."
      else
        log "WARNING: Login shell for $real_user is $login_shell, which does not read ~/.bash_profile. Add the TTY1 auto-start block to $shell_profile ($shell_hint)."
      fi
    fi
  fi
  if [[ $shared_login -eq 1 ]]; then
    if [[ "$install_login" == --password-login ]]; then
      install_step="configure_password_login"
      configure_password_login "$de" "$real_user" "$keyring" "$no_keyring" 0 || exit 1
      completed_steps+=("$install_step")
    elif [[ $no_keyring -eq 1 ]]; then
      log "Skipping keyring PAM configuration (--no-keyring)."
    else
      install_step="configure_pam"
      configure_pam "$de" 0 "$keyring"
      completed_steps+=("$install_step")
    fi
    install_step="configure_gnome_session_type"
    configure_gnome_session_type "$de" "$real_user"
    completed_steps+=("$install_step")
    install_step="disable_display_managers"
    disable_display_managers
    completed_steps+=("$install_step")
    if [[ "$install_login" == --autologin ]]; then
      install_step="enable_autologin"
      enable_autologin "$real_user"
      completed_steps+=("$install_step")
    fi
  fi

  local unlock_summary="Auto-unlock is set"
  local test_summary="Reboot or log out to test"
  local test_summary_after_then="reboot or log out to test"
  if [[ $display_manager_disabled -eq 1 ]]; then
    test_summary="Reboot to test (the disabled display manager keeps running until then, so logging out returns to it)"
    test_summary_after_then="reboot to test (the disabled display manager keeps running until then, so logging out returns to it)"
  fi
  if [[ $no_keyring -eq 1 ]]; then
    unlock_summary="Keyring setup skipped"
  fi

  if [[ "$install_login" == --autologin ]]; then
    unlock_summary+="; TTY1 autologin is enabled (sudo $(script_cmd enable-autologin.sh) --disable reverts it)"
  elif [[ "$install_login" == --password-login ]]; then
    [[ $no_keyring -eq 0 ]] || unlock_summary="lightXDM keyring unlock is off"
    unlock_summary+="; TTY1 requires a password"
  fi

  install_step="save_install_choices"
  local saved_keyring="" saved_no_keyring="$no_keyring"
  if [[ "${UPDATE_RUN:-0}" == 1 ]]; then
    local SAVED_CHOICES_DE="" SAVED_CHOICES_NO_PACKAGES="" SAVED_CHOICES_PACKAGES="" SAVED_CHOICES_KEYRING="" SAVED_CHOICES_NO_KEYRING=""
    if read_install_choices; then
      saved_keyring="$SAVED_CHOICES_KEYRING"
      saved_no_keyring="$SAVED_CHOICES_NO_KEYRING"
      if [[ $shared_login -eq 0 ]]; then
        read -r -a RECORDED_PACKAGES <<<"$SAVED_CHOICES_PACKAGES"
      fi
    else
      saved_no_keyring=""
    fi
  elif [[ $no_keyring -eq 0 ]]; then
    saved_keyring="$(builtin_de_keyring_backend "$de" 2>/dev/null || printf '%s\n' "${keyring:-gnome}")"
  fi
  save_install_choices "$de" "$no_packages" "$saved_keyring" "$saved_no_keyring" "${RECORDED_PACKAGES[@]}" || exit $?
  trap - EXIT
  if [[ $shared_login -eq 0 ]]; then
    printf 'Configured the %s home files for %s.\n' "$de" "$real_user"
    return 0
  fi
  if [[ "$SHELL_HOOK_STATUS_STATE" == ambiguous ]]; then
    printf '\nlightXDM install complete!\n- %s is configured in ~/%s for %s\n- %s\n- %s\n' \
      "$de" "$session_dotfile" "$real_user" "$unlock_summary" "$SHELL_HOOK_STATUS_TEXT"
  elif [[ -z "$shell_profile" && -e "$HOME/.config/lightxdm/no-autostart" ]]; then
    local PAUSE_RESUME="" PAUSE_FIRST="" pause_run
    pause_marker_remedy
    pause_run="Run '$PAUSE_RESUME'"
    [[ -z "$PAUSE_FIRST" ]] || pause_run="First $PAUSE_FIRST, then run '$PAUSE_RESUME'"
    cat <<EOF

lightXDM install complete!
- $de is configured in ~/$session_dotfile for $real_user
- $unlock_summary
- Desktop auto-start on TTY1 stays paused because ~/.config/lightxdm/no-autostart exists

$pause_run to start $de automatically at the next TTY1 login, then $test_summary_after_then.
EOF
  elif [[ -z "$shell_profile" && $is_wayland -eq 1 ]]; then
    cat <<EOF

lightXDM install complete!
- $de will auto-start on TTY1 for $real_user
- $unlock_summary
- $test_summary

On next boot, after logging in, your desktop environment will start automatically on TTY1.
EOF
  elif [[ -z "$shell_profile" ]]; then
    cat <<EOF

lightXDM install complete!
- $de will auto-start on TTY1 for $real_user
- $unlock_summary
- $test_summary

On next boot, after logging in, your desktop environment will start automatically on TTY1. No need to run 'startx'.
EOF
  else
    cat <<EOF

lightXDM install complete!
- $de is configured in ~/$session_dotfile for $real_user (auto-start requires $shell_profile)
- $unlock_summary
- Add the TTY1 auto-start block to $shell_profile ($shell_hint), then $test_summary_after_then

Your login shell ($login_shell) does not read ~/.bash_profile, so $de will not auto-start on TTY1 until you add the auto-start block to $shell_profile (or run '$manual_start' manually).
EOF
  fi

  local lock_note=""
  if [[ "$de" == gnome ]]; then
    log "WARNING: GNOME cannot lock the screen without GDM (see $(doc_path installation.md))."
  elif light_locker_target "$de" && light_locker_note lock_note; then
    log "WARNING: $lock_note."
  fi
}

# Run only when executed directly, so tests can source the functions.
if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
  # Under bash -x, trace to a copy of standard error, so the messages captured with $(fn 2>&1) hold no trace lines.
  [[ $- != *x* ]] || { exec {xtrace_fd}>&2; BASH_XTRACEFD=$xtrace_fd; }
  main "$@"
fi
