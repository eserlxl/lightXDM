#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2025-2026 Eser KUBALI
# SPDX-License-Identifier: GPL-3.0-or-later
# Live --verify-session checks (TTY1, session type, keyring, power-off, gpg-agent, activation, and --sync-env).
# shellcheck shell=bash source-path=SCRIPTDIR/../..
# shellcheck disable=SC2030,SC2031,SC2034,SC2153,SC2154

# --verify-session checks live TTY1, session type against saved template, keyring unlock, power-off, gpg-agent display, and activation display.
vs_dir="$TMP_DIR/verify-session"
mkdir -p "$vs_dir/bin"
cat >"$vs_dir/bin/loginctl" <<'EOF'
#!/usr/bin/env bash
if [[ "$*" == "show-session auto -p Id" ]]; then
  printf '%s\n' "$*" >>"${LOGINCTL_AUTO_LOG:-/dev/null}"
  printf '%s\n' "${LOGINCTL_AUTO_OUTPUT:-}"
  exit "${LOGINCTL_AUTO_EXIT:-0}"
fi
printf '%s\n' "$*" >>"$LOGINCTL_LOG"
if [[ -n "${LOGINCTL_EXIT:-}" && "$LOGINCTL_EXIT" != 0 ]]; then
  printf '%s\n' "${LOGINCTL_ERR:-Session error}" >&2
  exit "$LOGINCTL_EXIT"
fi
printf '%s\n' "${LOGINCTL_OUTPUT:-}"
EOF
chmod +x "$vs_dir/bin/loginctl"
cat >"$vs_dir/bin/systemctl" <<'EOF'
#!/usr/bin/env bash
if [[ -n "${SYSTEMCTL_LOG:-}" ]]; then
  printf '%s\n' "$*" >>"$SYSTEMCTL_LOG"
fi
if [[ "${1:-}" == "--user" && "${2:-}" == "show-environment" ]]; then
  if [[ -n "${SYSTEMCTL_EXIT:-}" ]]; then
    [[ "$SYSTEMCTL_EXIT" == 0 ]] || exit "$SYSTEMCTL_EXIT"
  elif [[ -z "${SYSTEMCTL_ENV_OUTPUT+x}" ]]; then
    exit 1
  fi
  if [[ -n "${SYSTEMCTL_ENV_OUTPUT:-}" ]]; then
    printf '%s\n' "$SYSTEMCTL_ENV_OUTPUT"
  fi
  exit 0
fi
exit "${SYSTEMCTL_EXIT:-1}"
EOF
chmod +x "$vs_dir/bin/systemctl"
cat >"$vs_dir/bin/pkcheck" <<'EOF'
#!/usr/bin/env bash
if [[ -n "${PKCHECK_LOG:-}" ]]; then
  printf '%s\n' "$*" >>"$PKCHECK_LOG"
fi
if [[ -n "${PKCHECK_OUTPUT:-}" ]]; then
  printf '%s\n' "$PKCHECK_OUTPUT"
fi
exit "${PKCHECK_EXIT:-0}"
EOF
chmod +x "$vs_dir/bin/pkcheck"
cat >"$vs_dir/bin/gpgconf" <<'EOF'
#!/usr/bin/env bash
if [[ -n "${GPGCONF_LOG:-}" ]]; then
  printf '%s\n' "$*" >>"$GPGCONF_LOG"
fi
if [[ "${1:-}" == "--list-dirs" && "${2:-}" == "agent-ssh-socket" ]]; then
  printf '%s\n' "${GPGCONF_SSH_SOCKET:-}"
  exit "${GPGCONF_EXIT:-0}"
fi
exit "${GPGCONF_EXIT:-0}"
EOF
chmod +x "$vs_dir/bin/gpgconf"
cat >"$vs_dir/bin/gpg-connect-agent" <<'EOF'
#!/usr/bin/env bash
if [[ -n "${GPG_AGENT_LOG:-}" ]]; then
  printf '%s\n' "$*" >>"$GPG_AGENT_LOG"
fi
if [[ -n "${GPG_AGENT_OUTPUT:-}" ]]; then
  printf '%b' "$GPG_AGENT_OUTPUT"
fi
exit "${GPG_AGENT_EXIT:-0}"
EOF
chmod +x "$vs_dir/bin/gpg-connect-agent"

if [[ $EUID -eq 0 ]]; then
  skip "--verify-session live session checks (requires a non-root user)"
else
  # 1) Matching Wayland TTY1 session (saved plasma -> wayland + kwallet/kdewallet) in prose and JSON.
  vs_plasma_home="$vs_dir/home-plasma"
  mkdir -p "$vs_plasma_home/state/lightxdm"
  printf 'de=plasma\nno_packages=0\n' >"$vs_plasma_home/state/lightxdm/install-choices"
  : >"$vs_dir/loginctl.log"
  : >"$ck_dir/busctl.log"
  : >"$STUB_LOG"
  set +e
  vs_output="$(env -u SHELLOPTS SSH_AUTH_SOCK= HOME="$vs_plasma_home" XDG_STATE_HOME="$vs_plasma_home/state" \
    PATH="$vs_dir/bin:$ck_dir/bin:$PATH" XDG_SESSION_ID=2 \
    LOGIN_FILE="$vs_plasma_home/no-pam-login" PAM_KEYRING_STATE="$vs_plasma_home/no-pam-keyring" \
    LOGINCTL_LOG="$vs_dir/loginctl.log" LOGINCTL_OUTPUT=$'TTY=tty1\nType=wayland\nClass=user' \
    KEYRING_CHECK_LOG="$ck_dir/busctl.log" KEYRING_CHECK_RESULT=unlocked \
    bash "$REPO_ROOT/install.sh" --verify-session 2>&1)"
  vs_status=$?
  set -e
  vs_largs="$(cat "$vs_dir/loginctl.log")"
  vs_bargs="$(cat "$ck_dir/busctl.log")"
  if [[ $vs_status -eq 0 && "$vs_output" == *"TTY: ok (tty1, class=user)"* &&
    "$vs_output" == *"Session type: ok (wayland for plasma)"* &&
    "$vs_output" == *"Keyring: ok (kwallet collection 'kdewallet' is unlocked)"* &&
    "$vs_largs" == "show-session 2 -p TTY -p Type -p Class" &&
    "$vs_bargs" == "--user --auto-start=no call org.freedesktop.secrets /org/freedesktop/secrets/collection/kdewallet org.freedesktop.DBus.Properties Get ss org.freedesktop.Secret.Collection Locked" &&
    ! -s "$STUB_LOG" ]]; then
    pass "--verify-session passes for a matching wayland tty1 session with unlocked kwallet"
  else
    fail "--verify-session matching wayland tty1 (status=$vs_status, out=$vs_output, loginctl=$vs_largs, busctl=$vs_bargs, stub=$(cat "$STUB_LOG"))"
  fi

  # A --no-keyring (autologin) install skips the keyring check instead of failing it.
  vs_nokey_home="$vs_dir/home-nokey"
  mkdir -p "$vs_nokey_home/state/lightxdm"
  printf 'de=plasma\nno_packages=0\nno_keyring=1\n' >"$vs_nokey_home/state/lightxdm/install-choices"
  : >"$ck_dir/busctl.log"
  set +e
  vs_output="$(env -u SHELLOPTS SSH_AUTH_SOCK= HOME="$vs_nokey_home" XDG_STATE_HOME="$vs_nokey_home/state" \
    PATH="$vs_dir/bin:$ck_dir/bin:$PATH" XDG_SESSION_ID=2 \
    LOGIN_FILE="$vs_nokey_home/no-pam-login" PAM_KEYRING_STATE="$vs_nokey_home/no-pam-keyring" \
    LOGINCTL_LOG="$vs_dir/loginctl.log" LOGINCTL_OUTPUT=$'TTY=tty1\nType=wayland\nClass=user' \
    KEYRING_CHECK_LOG="$ck_dir/busctl.log" KEYRING_CHECK_RESULT=locked \
    bash "$REPO_ROOT/install.sh" --verify-session 2>&1)"
  vs_status=$?
  set -e
  if [[ $vs_status -eq 0 && "$vs_output" == *"Keyring: skip (keyring unlock is off for this install (--no-keyring))"* &&
    ! -s "$ck_dir/busctl.log" ]]; then
    pass "--verify-session skips the keyring check for a --no-keyring install"
  else
    fail "--verify-session --no-keyring install (status=$vs_status, out=$vs_output, busctl=$(cat "$ck_dir/busctl.log"))"
  fi

  # After uninstall.sh --keyring-only removes PAM keyring lines and pam-keyring state (leaving no_keyring=0),
  # --verify-session skips the keyring check; if either PAM keyring line or pam-keyring state remains, it still fails.
  vs_konly_home="$vs_dir/home-keyring-only"
  mkdir -p "$vs_konly_home/state/lightxdm" "$vs_konly_home/etc"
  printf 'de=plasma\nno_packages=0\nno_keyring=0\n' >"$vs_konly_home/state/lightxdm/install-choices"
  vs_konly_login="$vs_konly_home/etc/pam-login"
  vs_konly_state="$vs_konly_home/etc/pam-keyring"
  printf 'auth required pam_unix.so\nsession required pam_unix.so\n' >"$vs_konly_login"
  : >"$vs_dir/loginctl.log"
  : >"$ck_dir/busctl.log"
  : >"$STUB_LOG"
  set +e
  vs_output="$(env -u SHELLOPTS -u WAYLAND_DISPLAY -u DISPLAY SSH_AUTH_SOCK= HOME="$vs_konly_home" XDG_STATE_HOME="$vs_konly_home/state" \
    PATH="$vs_dir/bin:$ck_dir/bin:$PATH" XDG_SESSION_ID=2 \
    LOGIN_FILE="$vs_konly_login" PAM_KEYRING_STATE="$vs_konly_state" \
    LOGINCTL_LOG="$vs_dir/loginctl.log" LOGINCTL_OUTPUT=$'TTY=tty1\nType=wayland\nClass=user' \
    KEYRING_CHECK_LOG="$ck_dir/busctl.log" KEYRING_CHECK_RESULT=locked \
    bash "$REPO_ROOT/install.sh" --verify-session 2>&1)"
  vs_status=$?
  set -e
  if [[ $vs_status -eq 0 &&
    "$vs_output" == *"Keyring: skip (keyring unlock is not configured in $vs_konly_login)"* &&
    ! -s "$ck_dir/busctl.log" ]]; then
    pass "--verify-session skips the keyring check when LOGIN_FILE has no PAM keyring lines and PAM_KEYRING_STATE is absent"
  else
    fail "--verify-session keyring-only skip (status=$vs_status, out=$vs_output, busctl=$(cat "$ck_dir/busctl.log"))"
  fi

  printf 'auth required pam_unix.so\n-auth optional pam_kwallet5.so\nsession required pam_unix.so\n' >"$vs_konly_login"
  : >"$ck_dir/busctl.log"
  set +e
  vs_output="$(env -u SHELLOPTS -u WAYLAND_DISPLAY -u DISPLAY SSH_AUTH_SOCK= HOME="$vs_konly_home" XDG_STATE_HOME="$vs_konly_home/state" \
    PATH="$vs_dir/bin:$ck_dir/bin:$PATH" XDG_SESSION_ID=2 \
    LOGIN_FILE="$vs_konly_login" PAM_KEYRING_STATE="$vs_konly_state" \
    LOGINCTL_LOG="$vs_dir/loginctl.log" LOGINCTL_OUTPUT=$'TTY=tty1\nType=wayland\nClass=user' \
    KEYRING_CHECK_LOG="$ck_dir/busctl.log" KEYRING_CHECK_RESULT=locked \
    bash "$REPO_ROOT/install.sh" --verify-session 2>&1)"
  vs_status=$?
  set -e
  if [[ $vs_status -eq 1 && "$vs_output" == *"Keyring: fail ("* ]]; then
    pass "--verify-session still fails a locked keyring when LOGIN_FILE configures pam_kwallet5.so"
  else
    fail "--verify-session remaining PAM keyring line (status=$vs_status, out=$vs_output)"
  fi

  printf 'auth required pam_unix.so\nsession required pam_unix.so\n' >"$vs_konly_login"
  printf 'kwallet\n' >"$vs_konly_state"
  : >"$ck_dir/busctl.log"
  set +e
  vs_output="$(env -u SHELLOPTS -u WAYLAND_DISPLAY -u DISPLAY SSH_AUTH_SOCK= HOME="$vs_konly_home" XDG_STATE_HOME="$vs_konly_home/state" \
    PATH="$vs_dir/bin:$ck_dir/bin:$PATH" XDG_SESSION_ID=2 \
    LOGIN_FILE="$vs_konly_login" PAM_KEYRING_STATE="$vs_konly_state" \
    LOGINCTL_LOG="$vs_dir/loginctl.log" LOGINCTL_OUTPUT=$'TTY=tty1\nType=wayland\nClass=user' \
    KEYRING_CHECK_LOG="$ck_dir/busctl.log" KEYRING_CHECK_RESULT=locked \
    bash "$REPO_ROOT/install.sh" --verify-session 2>&1)"
  vs_status=$?
  set -e
  if [[ $vs_status -eq 1 && "$vs_output" == *"Keyring: fail ("* ]]; then
    pass "--verify-session still fails a locked keyring when PAM_KEYRING_STATE is present"
  else
    fail "--verify-session remaining PAM_KEYRING_STATE (status=$vs_status, out=$vs_output)"
  fi

  rm -f "$vs_konly_state"
  : >"$ck_dir/busctl.log"
  set +e
  vs_output="$(env -u SHELLOPTS -u WAYLAND_DISPLAY -u DISPLAY SSH_AUTH_SOCK= HOME="$vs_konly_home" XDG_STATE_HOME="$vs_konly_home/state" \
    PATH="$vs_dir/bin:$ck_dir/bin:$PATH" XDG_SESSION_ID=2 \
    LOGIN_FILE="$vs_konly_login" PAM_KEYRING_STATE="$vs_konly_state" \
    LOGINCTL_LOG="$vs_dir/loginctl.log" LOGINCTL_OUTPUT=$'TTY=tty1\nType=wayland\nClass=user' \
    KEYRING_CHECK_LOG="$ck_dir/busctl.log" KEYRING_CHECK_RESULT=locked \
    bash "$REPO_ROOT/install.sh" --verify-session --json 2>"$vs_dir/json.err")"
  vs_status=$?
  set -e
  if [[ $vs_status -eq 0 && ! -s "$vs_dir/json.err" && ! -s "$ck_dir/busctl.log" ]] &&
    PYTHONDONTWRITEBYTECODE=1 python3 -B - "$vs_output" "$vs_konly_login" <<'PY'
import json, sys
d = json.loads(sys.argv[1])
assert d["ok"] is True and d["status"] == "pass" and d["failures"] == 0, d
assert d["keyring"]["state"] == "skipped" and d["keyring"]["unlocked"] is None and d["keyring"]["locked"] is None, d
checks = {c["name"]: c for c in d["checks"]}
assert checks["keyring"] == {
    "name": "keyring",
    "status": "skip",
    "detail": f"keyring unlock is not configured in {sys.argv[2]}",
    "fix": None,
}, checks
PY
  then
    pass "--verify-session --json reports skipped keyring when PAM keyring unlock is not configured"
  else
    fail "--verify-session --json keyring-only skip (status=$vs_status, err=$(cat "$vs_dir/json.err"), out=$vs_output)"
  fi

  for vs_order in forward reversed; do
    if [[ "$vs_order" == forward ]]; then
      vs_json_argv=(--verify-session --json)
    else
      vs_json_argv=(--json --verify-session)
    fi
    : >"$vs_dir/loginctl.log"
    : >"$ck_dir/busctl.log"
    : >"$STUB_LOG"
    set +e
    vs_output="$(env -u SHELLOPTS SSH_AUTH_SOCK= HOME="$vs_plasma_home" XDG_STATE_HOME="$vs_plasma_home/state" \
      PATH="$vs_dir/bin:$ck_dir/bin:$PATH" XDG_SESSION_ID=2 \
      LOGIN_FILE="$vs_plasma_home/no-pam-login" PAM_KEYRING_STATE="$vs_plasma_home/no-pam-keyring" \
      LOGINCTL_LOG="$vs_dir/loginctl.log" LOGINCTL_OUTPUT=$'TTY=tty1\nType=wayland\nClass=user' \
      KEYRING_CHECK_LOG="$ck_dir/busctl.log" KEYRING_CHECK_RESULT=unlocked \
      bash "$REPO_ROOT/install.sh" "${vs_json_argv[@]}" 2>"$vs_dir/json.err")"
    vs_status=$?
    set -e
    if [[ $vs_status -eq 0 && ! -s "$vs_dir/json.err" && ! -s "$STUB_LOG" ]] &&
      PYTHONDONTWRITEBYTECODE=1 python3 -B - "$vs_output" <<'PY'
import json, sys
d = json.loads(sys.argv[1])
assert d["mode"] == "verify-session", d
assert d["ok"] is True and d["status"] == "pass" and d["failures"] == 0, d
assert d["de"] == "plasma" and d["session_id"] == "2" and d["session_id_source"] == "env", d
assert d["session"] == {
    "tty": "tty1",
    "expected_tty": "tty1",
    "type": "wayland",
    "logind_type": "wayland",
    "expected_type": "wayland",
    "class": "user",
}, d
assert d["keyring"] == {
    "backend": "kwallet",
    "collection": "kdewallet",
    "state": "unlocked",
    "unlocked": True,
    "locked": False,
}, d
assert [(c["name"], c["status"], c["fix"]) for c in d["checks"]] == [
    ("tty", "ok", None),
    ("type", "ok", None),
    ("keyring", "ok", None),
    ("power_off", "ok", None),
    ("gpg_agent_display", "skip", None),
    ("activation_display", "skip", None),
], d
PY
    then
      pass "--verify-session --json ($vs_order) emits valid JSON with clean stderr for a matching session"
    else
      fail "--verify-session --json ($vs_order) (status=$vs_status, err=$(cat "$vs_dir/json.err"), out=$vs_output)"
    fi
  done

  # 2) TTY2 session fails the TTY check with a fix in both prose and JSON.
  : >"$vs_dir/loginctl.log"
  : >"$ck_dir/busctl.log"
  : >"$STUB_LOG"
  set +e
  vs_output="$(env -u SHELLOPTS SSH_AUTH_SOCK= HOME="$vs_plasma_home" XDG_STATE_HOME="$vs_plasma_home/state" \
    PATH="$vs_dir/bin:$ck_dir/bin:$PATH" XDG_SESSION_ID=3 \
    LOGIN_FILE="$vs_plasma_home/no-pam-login" PAM_KEYRING_STATE="$vs_plasma_home/no-pam-keyring" \
    LOGINCTL_LOG="$vs_dir/loginctl.log" LOGINCTL_OUTPUT=$'TTY=tty2\nType=wayland\nClass=user' \
    KEYRING_CHECK_LOG="$ck_dir/busctl.log" KEYRING_CHECK_RESULT=unlocked \
    bash "$REPO_ROOT/install.sh" --verify-session 2>&1)"
  vs_status=$?
  set -e
  if [[ $vs_status -eq 1 && "$vs_output" == *"TTY: fail (got tty2, expected tty1, class=user) — fix:"* &&
    "$vs_output" == *"TTY1"* && "$vs_output" == *"Session type: ok (wayland for plasma)"* &&
    "$vs_output" == *"Keyring: ok (kwallet collection 'kdewallet' is unlocked)"* && ! -s "$STUB_LOG" ]]; then
    pass "--verify-session fails on tty2 and names the TTY1 fix"
  else
    fail "--verify-session tty2 prose (status=$vs_status, out=$vs_output)"
  fi

  for vs_tty in tty2 tty10; do
    vs_status=0
    vs_output="$(env -u SHELLOPTS SSH_AUTH_SOCK= HOME="$vs_plasma_home" XDG_STATE_HOME="$vs_plasma_home/state" \
      PATH="$vs_dir/bin:$ck_dir/bin:$PATH" XDG_SESSION_ID=3 \
      LOGIN_FILE="$vs_plasma_home/no-pam-login" PAM_KEYRING_STATE="$vs_plasma_home/no-pam-keyring" \
      LOGINCTL_LOG="$vs_dir/loginctl.log" LOGINCTL_OUTPUT="TTY=$vs_tty"$'\nType=wayland\nClass=user' \
      KEYRING_CHECK_LOG="$ck_dir/busctl.log" KEYRING_CHECK_RESULT=unlocked \
      bash "$REPO_ROOT/install.sh" --verify-session --json 2>"$vs_dir/json.err")" || vs_status=$?
    if [[ $vs_status -eq 1 && ! -s "$vs_dir/json.err" ]] &&
      PYTHONDONTWRITEBYTECODE=1 python3 -B - "$vs_output" "$vs_tty" <<'PY'
import json, sys
d = json.loads(sys.argv[1])
assert d["ok"] is False and d["status"] == "fail" and d["failures"] == 1, d
assert d["session"]["tty"] == sys.argv[2] and d["session"]["expected_tty"] == "tty1", d
checks = {c["name"]: c for c in d["checks"]}
assert checks["tty"]["status"] == "fail" and checks["tty"]["fix"], checks
assert checks["type"]["status"] == "ok" and checks["keyring"]["status"] == "ok", checks
PY
    then
      pass "--verify-session --json reports $vs_tty failure with a fix"
    else
      fail "--verify-session --json $vs_tty (status=$vs_status, err=$(cat "$vs_dir/json.err"), out=$vs_output)"
    fi
  done

  # 3) x11-vs-wayland mismatch: saved GNOME (wayland) running as x11, and saved XFCE (x11) running as wayland with locked keyring.
  vs_gnome_home="$vs_dir/home-gnome"
  mkdir -p "$vs_gnome_home/state/lightxdm"
  printf 'de=gnome\nno_packages=0\n' >"$vs_gnome_home/state/lightxdm/install-choices"
  : >"$vs_dir/loginctl.log"
  : >"$ck_dir/busctl.log"
  : >"$STUB_LOG"
  set +e
  vs_output="$(env -u SHELLOPTS SSH_AUTH_SOCK= HOME="$vs_gnome_home" XDG_STATE_HOME="$vs_gnome_home/state" \
    PATH="$vs_dir/bin:$ck_dir/bin:$PATH" XDG_SESSION_ID=4 \
    LOGIN_FILE="$vs_gnome_home/no-pam-login" PAM_KEYRING_STATE="$vs_gnome_home/no-pam-keyring" \
    LOGINCTL_LOG="$vs_dir/loginctl.log" LOGINCTL_OUTPUT=$'TTY=tty1\nType=x11\nClass=user' \
    KEYRING_CHECK_LOG="$ck_dir/busctl.log" KEYRING_CHECK_RESULT=unlocked \
    bash "$REPO_ROOT/install.sh" --verify-session 2>&1)"
  vs_status=$?
  set -e
  if [[ $vs_status -eq 1 && "$vs_output" == *"TTY: ok (tty1, class=user)"* &&
    "$vs_output" == *"Session type: fail (got x11, expected wayland for gnome) — fix:"* &&
    "$vs_output" == *"--pam-only --de gnome (or:"* &&
    "$vs_output" != *"--no-keyring"* &&
    "$vs_output" == *"Keyring: ok (gnome collection 'login' is unlocked)"* && ! -s "$STUB_LOG" ]]; then
    pass "--verify-session flags x11-vs-wayland mismatch for GNOME with its PAM fix"
  else
    fail "--verify-session gnome x11 mismatch (status=$vs_status, out=$vs_output)"
  fi

  printf 'de=gnome\nno_packages=0\nno_keyring=1\n' >"$vs_gnome_home/state/lightxdm/install-choices"
  : >"$vs_dir/loginctl.log"
  : >"$ck_dir/busctl.log"
  : >"$STUB_LOG"
  set +e
  vs_output="$(env -u SHELLOPTS SSH_AUTH_SOCK= HOME="$vs_gnome_home" XDG_STATE_HOME="$vs_gnome_home/state" \
    PATH="$vs_dir/bin:$ck_dir/bin:$PATH" XDG_SESSION_ID=4 \
    LOGIN_FILE="$vs_gnome_home/no-pam-login" PAM_KEYRING_STATE="$vs_gnome_home/no-pam-keyring" \
    LOGINCTL_LOG="$vs_dir/loginctl.log" LOGINCTL_OUTPUT=$'TTY=tty1\nType=x11\nClass=user' \
    KEYRING_CHECK_LOG="$ck_dir/busctl.log" KEYRING_CHECK_RESULT=locked \
    bash "$REPO_ROOT/install.sh" --verify-session 2>&1)"
  vs_status=$?
  set -e
  if [[ $vs_status -eq 1 && "$vs_output" == *"TTY: ok (tty1, class=user)"* &&
    "$vs_output" == *"Session type: fail (got x11, expected wayland for gnome) — fix:"* &&
    "$vs_output" == *"--pam-only --de gnome --no-keyring (or:"* &&
    "$vs_output" == *"Keyring: skip (keyring unlock is off for this install (--no-keyring))"* && ! -s "$STUB_LOG" ]]; then
    pass "--verify-session includes --no-keyring in GNOME session-type PAM fix when no_keyring=1"
  else
    fail "--verify-session gnome no_keyring=1 x11 mismatch (status=$vs_status, out=$vs_output)"
  fi
  printf 'de=gnome\nno_packages=0\n' >"$vs_gnome_home/state/lightxdm/install-choices"

  vs_xfce_home="$vs_dir/home-xfce"
  mkdir -p "$vs_xfce_home/state/lightxdm"
  printf 'de=xfce\nno_packages=0\n' >"$vs_xfce_home/state/lightxdm/install-choices"
  set +e
  vs_output="$(env -u SHELLOPTS SSH_AUTH_SOCK= HOME="$vs_xfce_home" XDG_STATE_HOME="$vs_xfce_home/state" \
    PATH="$vs_dir/bin:$ck_dir/bin:$PATH" XDG_SESSION_ID=5 \
    LOGIN_FILE="$vs_xfce_home/no-pam-login" PAM_KEYRING_STATE="$vs_xfce_home/no-pam-keyring" \
    LOGINCTL_LOG="$vs_dir/loginctl.log" LOGINCTL_OUTPUT=$'TTY=tty1\nType=wayland\nClass=user' \
    KEYRING_CHECK_LOG="$ck_dir/busctl.log" KEYRING_CHECK_RESULT=locked \
    bash "$REPO_ROOT/install.sh" --verify-session --json 2>"$vs_dir/json.err")"
  vs_status=$?
  set -e
  if [[ $vs_status -eq 1 && ! -s "$vs_dir/json.err" ]] &&
    PYTHONDONTWRITEBYTECODE=1 python3 -B - "$vs_output" <<'PY'
import json, sys
d = json.loads(sys.argv[1])
assert d["ok"] is False and d["status"] == "fail" and d["failures"] == 2, d
assert d["session"]["type"] == "wayland" and d["session"]["expected_type"] == "x11", d
assert d["keyring"]["state"] == "locked" and d["keyring"]["locked"] is True and d["keyring"]["unlocked"] is False, d
checks = {c["name"]: c for c in d["checks"]}
assert checks["tty"]["status"] == "ok", checks
assert checks["type"]["status"] == "fail" and ".xinitrc" in checks["type"]["fix"], checks
assert checks["keyring"]["status"] == "fail" and "--pam-only --de xfce" in checks["keyring"]["fix"], checks
PY
  then
    pass "--verify-session --json flags wayland-vs-x11 mismatch and locked keyring together"
  else
    fail "--verify-session --json xfce mismatch + locked (status=$vs_status, err=$(cat "$vs_dir/json.err"), out=$vs_output)"
  fi

  # 3b) Non-GNOME TTY1 sessions with logind Type=tty derive session type from WAYLAND_DISPLAY / DISPLAY; GNOME stays strict.
  : >"$vs_dir/loginctl.log"
  : >"$ck_dir/busctl.log"
  : >"$STUB_LOG"
  set +e
  vs_output="$(env -u SHELLOPTS -u WAYLAND_DISPLAY -u DISPLAY WAYLAND_DISPLAY=wayland-1 SSH_AUTH_SOCK= \
    HOME="$vs_plasma_home" XDG_STATE_HOME="$vs_plasma_home/state" \
    PATH="$vs_dir/bin:$ck_dir/bin:$PATH" XDG_SESSION_ID=2 \
    LOGIN_FILE="$vs_plasma_home/no-pam-login" PAM_KEYRING_STATE="$vs_plasma_home/no-pam-keyring" \
    LOGINCTL_LOG="$vs_dir/loginctl.log" LOGINCTL_OUTPUT=$'TTY=tty1\nType=tty\nClass=user' \
    KEYRING_CHECK_LOG="$ck_dir/busctl.log" KEYRING_CHECK_RESULT=unlocked \
    bash "$REPO_ROOT/install.sh" --verify-session 2>&1)"
  vs_status=$?
  set -e
  if [[ $vs_status -eq 0 &&
    "$vs_output" == *"Session type: ok (wayland for plasma (logind type tty; from WAYLAND_DISPLAY))"* &&
    ! -s "$STUB_LOG" ]]; then
    pass "--verify-session accepts logind Type=tty for plasma when WAYLAND_DISPLAY is set"
  else
    fail "--verify-session plasma tty + WAYLAND_DISPLAY (status=$vs_status, out=$vs_output)"
  fi

  : >"$vs_dir/loginctl.log"
  : >"$ck_dir/busctl.log"
  : >"$STUB_LOG"
  set +e
  vs_output="$(env -u SHELLOPTS -u WAYLAND_DISPLAY -u DISPLAY WAYLAND_DISPLAY=wayland-1 SSH_AUTH_SOCK= \
    HOME="$vs_plasma_home" XDG_STATE_HOME="$vs_plasma_home/state" \
    PATH="$vs_dir/bin:$ck_dir/bin:$PATH" XDG_SESSION_ID=2 \
    LOGIN_FILE="$vs_plasma_home/no-pam-login" PAM_KEYRING_STATE="$vs_plasma_home/no-pam-keyring" \
    LOGINCTL_LOG="$vs_dir/loginctl.log" LOGINCTL_OUTPUT=$'TTY=tty1\nType=tty\nClass=user' \
    KEYRING_CHECK_LOG="$ck_dir/busctl.log" KEYRING_CHECK_RESULT=unlocked \
    bash "$REPO_ROOT/install.sh" --verify-session --json 2>"$vs_dir/json.err")"
  vs_status=$?
  set -e
  if [[ $vs_status -eq 0 && ! -s "$vs_dir/json.err" && ! -s "$STUB_LOG" ]] &&
    PYTHONDONTWRITEBYTECODE=1 python3 -B - "$vs_output" <<'PY'
import json, sys
d = json.loads(sys.argv[1])
assert d["ok"] is True and d["status"] == "pass" and d["failures"] == 0, d
assert d["session"]["type"] == "wayland" and d["session"]["logind_type"] == "tty", d
checks = {c["name"]: c for c in d["checks"]}
assert checks["type"]["status"] == "ok", checks
assert checks["type"]["detail"] == "wayland for plasma (logind type tty; from WAYLAND_DISPLAY)", checks
assert checks["type"]["fix"] is None, checks
PY
  then
    pass "--verify-session --json reports effective wayland type and logind_type tty for plasma"
  else
    fail "--verify-session --json plasma tty + WAYLAND_DISPLAY (status=$vs_status, err=$(cat "$vs_dir/json.err"), out=$vs_output)"
  fi

  printf 'de=xfce\nno_packages=0\n' >"$vs_xfce_home/state/lightxdm/install-choices"
  : >"$vs_dir/loginctl.log"
  : >"$ck_dir/busctl.log"
  : >"$STUB_LOG"
  set +e
  vs_output="$(env -u SHELLOPTS -u WAYLAND_DISPLAY -u DISPLAY DISPLAY=:0 SSH_AUTH_SOCK= \
    HOME="$vs_xfce_home" XDG_STATE_HOME="$vs_xfce_home/state" \
    PATH="$vs_dir/bin:$ck_dir/bin:$PATH" XDG_SESSION_ID=5 \
    LOGIN_FILE="$vs_xfce_home/no-pam-login" PAM_KEYRING_STATE="$vs_xfce_home/no-pam-keyring" \
    LOGINCTL_LOG="$vs_dir/loginctl.log" LOGINCTL_OUTPUT=$'TTY=tty1\nType=tty\nClass=user' \
    KEYRING_CHECK_LOG="$ck_dir/busctl.log" KEYRING_CHECK_RESULT=unlocked \
    bash "$REPO_ROOT/install.sh" --verify-session 2>&1)"
  vs_status=$?
  set -e
  if [[ $vs_status -eq 0 &&
    "$vs_output" == *"Session type: ok (x11 for xfce (logind type tty; from DISPLAY))"* &&
    ! -s "$STUB_LOG" ]]; then
    pass "--verify-session accepts logind Type=tty for xfce when DISPLAY is set"
  else
    fail "--verify-session xfce tty + DISPLAY (status=$vs_status, out=$vs_output)"
  fi

  : >"$vs_dir/loginctl.log"
  : >"$ck_dir/busctl.log"
  : >"$STUB_LOG"
  set +e
  vs_output="$(env -u SHELLOPTS -u WAYLAND_DISPLAY -u DISPLAY WAYLAND_DISPLAY=wayland-1 SSH_AUTH_SOCK= \
    HOME="$vs_gnome_home" XDG_STATE_HOME="$vs_gnome_home/state" \
    PATH="$vs_dir/bin:$ck_dir/bin:$PATH" XDG_SESSION_ID=4 \
    LOGIN_FILE="$vs_gnome_home/no-pam-login" PAM_KEYRING_STATE="$vs_gnome_home/no-pam-keyring" \
    LOGINCTL_LOG="$vs_dir/loginctl.log" LOGINCTL_OUTPUT=$'TTY=tty1\nType=tty\nClass=user' \
    KEYRING_CHECK_LOG="$ck_dir/busctl.log" KEYRING_CHECK_RESULT=unlocked \
    bash "$REPO_ROOT/install.sh" --verify-session 2>&1)"
  vs_status=$?
  set -e
  if [[ $vs_status -eq 1 &&
    "$vs_output" == *"Session type: fail (got tty, expected wayland for gnome) — fix:"* &&
    "$vs_output" == *"--pam-only --de gnome"* &&
    ! -s "$STUB_LOG" ]]; then
    pass "--verify-session rejects logind Type=tty for GNOME even when WAYLAND_DISPLAY is set"
  else
    fail "--verify-session gnome tty + WAYLAND_DISPLAY (status=$vs_status, out=$vs_output)"
  fi

  : >"$vs_dir/loginctl.log"
  : >"$ck_dir/busctl.log"
  : >"$STUB_LOG"
  set +e
  vs_output="$(env -u SHELLOPTS -u WAYLAND_DISPLAY -u DISPLAY SSH_AUTH_SOCK= \
    HOME="$vs_plasma_home" XDG_STATE_HOME="$vs_plasma_home/state" \
    PATH="$vs_dir/bin:$ck_dir/bin:$PATH" XDG_SESSION_ID=2 \
    LOGIN_FILE="$vs_plasma_home/no-pam-login" PAM_KEYRING_STATE="$vs_plasma_home/no-pam-keyring" \
    LOGINCTL_LOG="$vs_dir/loginctl.log" LOGINCTL_OUTPUT=$'TTY=tty1\nType=tty\nClass=user' \
    KEYRING_CHECK_LOG="$ck_dir/busctl.log" KEYRING_CHECK_RESULT=unlocked \
    bash "$REPO_ROOT/install.sh" --verify-session 2>&1)"
  vs_status=$?
  set -e
  if [[ $vs_status -eq 1 &&
    "$vs_output" == *"Session type: fail (got tty, expected wayland for plasma)"* &&
    ! -s "$STUB_LOG" ]]; then
    pass "--verify-session fails logind Type=tty for plasma when neither WAYLAND_DISPLAY nor DISPLAY is set"
  else
    fail "--verify-session plasma tty without display vars (status=$vs_status, out=$vs_output)"
  fi

  # 4) Unset XDG_SESSION_ID skips loginctl checks with a note and still checks keyring.
  : >"$vs_dir/loginctl.log"
  : >"$ck_dir/busctl.log"
  : >"$STUB_LOG"
  set +e
  vs_output="$(env -u SHELLOPTS -u XDG_SESSION_ID SSH_AUTH_SOCK= HOME="$vs_plasma_home" XDG_STATE_HOME="$vs_plasma_home/state" \
    PATH="$vs_dir/bin:$ck_dir/bin:$PATH" \
    LOGIN_FILE="$vs_plasma_home/no-pam-login" PAM_KEYRING_STATE="$vs_plasma_home/no-pam-keyring" \
    LOGINCTL_LOG="$vs_dir/loginctl.log" KEYRING_CHECK_LOG="$ck_dir/busctl.log" KEYRING_CHECK_RESULT=unlocked \
    bash "$REPO_ROOT/install.sh" --verify-session 2>&1)"
  vs_status=$?
  set -e
  if [[ $vs_status -eq 0 && ! -s "$vs_dir/loginctl.log" && ! -s "$STUB_LOG" &&
    "$vs_output" == *"TTY: skip (XDG_SESSION_ID is unset"* &&
    "$vs_output" == *"Session type: skip (XDG_SESSION_ID is unset"* &&
    "$vs_output" == *"Keyring: ok (kwallet collection 'kdewallet' is unlocked)"* ]]; then
    pass "--verify-session skips loginctl with a note when XDG_SESSION_ID is unset"
  else
    fail "--verify-session unset XDG_SESSION_ID (status=$vs_status, out=$vs_output, loginctl=$(cat "$vs_dir/loginctl.log"))"
  fi

  : >"$vs_dir/loginctl.log"
  set +e
  vs_output="$(env -u SHELLOPTS -u XDG_SESSION_ID SSH_AUTH_SOCK= HOME="$vs_plasma_home" XDG_STATE_HOME="$vs_plasma_home/state" \
    PATH="$vs_dir/bin:$ck_dir/bin:$PATH" \
    LOGIN_FILE="$vs_plasma_home/no-pam-login" PAM_KEYRING_STATE="$vs_plasma_home/no-pam-keyring" \
    LOGINCTL_LOG="$vs_dir/loginctl.log" KEYRING_CHECK_LOG="$ck_dir/busctl.log" KEYRING_CHECK_RESULT=unavailable \
    bash "$REPO_ROOT/install.sh" --verify-session --json 2>"$vs_dir/json.err")"
  vs_status=$?
  set -e
  if [[ $vs_status -eq 1 && ! -s "$vs_dir/loginctl.log" && ! -s "$vs_dir/json.err" ]] &&
    PYTHONDONTWRITEBYTECODE=1 python3 -B - "$vs_output" <<'PY'
import json, sys
d = json.loads(sys.argv[1])
assert d["ok"] is False and d["failures"] == 1 and d["session_id"] is None, d
assert d["keyring"]["state"] == "unavailable" and d["keyring"]["unlocked"] is None, d
checks = {c["name"]: c for c in d["checks"]}
assert checks["tty"]["status"] == "skip" and checks["type"]["status"] == "skip", checks
assert checks["keyring"]["status"] == "fail" and "Unknown object" in checks["keyring"]["detail"] and checks["keyring"]["fix"], checks
PY
  then
    pass "--verify-session --json skips logind checks when XDG_SESSION_ID is unset and fails on unavailable keyring"
  else
    fail "--verify-session --json unset + unavailable (status=$vs_status, err=$(cat "$vs_dir/json.err"), out=$vs_output)"
  fi

  # 4b) An unavailable KWallet: PAM_KWALLET5_LOGIN shows that PAM did its part, so the fix is the helper nobody started,
  # except on Plasma, which starts the helper itself.
  vs_custom_home="$vs_dir/home-sway"
  mkdir -p "$vs_custom_home/state/lightxdm" "$vs_custom_home/.config/lightxdm"
  printf 'de=sway\nno_packages=1\nkeyring=kwallet\n' >"$vs_custom_home/state/lightxdm/install-choices"
  printf '#!/usr/bin/env bash\nexec sway\n' >"$vs_custom_home/.config/lightxdm/.wayland-session-sway"
  vs_kw_ok=1
  vs_kw_report=""
  # Whether the fix names the helper, the home (its desktop's keyring), and the variable.
  for vs_kw_case in "10 $vs_custom_home PAM_KWALLET5_LOGIN=/run/user/1000/kwallet5.socket" "01 $vs_custom_home -uPAM_KWALLET5_LOGIN" \
    "01 $vs_plasma_home PAM_KWALLET5_LOGIN=/run/user/1000/kwallet5.socket" "01 $vs_plasma_home -uPAM_KWALLET5_LOGIN" \
    "01 $vs_gnome_home PAM_KWALLET5_LOGIN=/run/user/1000/kwallet5.socket"; do
    read -r vs_kw_want vs_kw_home vs_kw_env <<<"$vs_kw_case"
    for vs_kw_mode in "" --json; do
      set +e
      vs_output="$(env -u SHELLOPTS -u XDG_SESSION_ID "$vs_kw_env" SSH_AUTH_SOCK= HOME="$vs_kw_home" XDG_STATE_HOME="$vs_kw_home/state" \
        PATH="$vs_dir/bin:$ck_dir/bin:$PATH" \
        LOGIN_FILE="$vs_kw_home/no-pam-login" PAM_KEYRING_STATE="$vs_kw_home/no-pam-keyring" \
        LOGINCTL_LOG="$vs_dir/loginctl.log" KEYRING_CHECK_LOG="$ck_dir/busctl.log" KEYRING_CHECK_RESULT=unavailable \
        bash "$REPO_ROOT/install.sh" --verify-session ${vs_kw_mode:+"$vs_kw_mode"} 2>&1)"
      vs_status=$?
      set -e
      vs_kw_helper=0 vs_kw_doctor=0
      [[ "$vs_output" != *"start /usr/lib/pam_kwallet_init in this session"*"kwallet-autounlock.md"* ]] || vs_kw_helper=1
      [[ "$vs_output" != *"check the D-Bus user session and PAM keyring setup with: "* ]] || vs_kw_doctor=1
      if [[ $vs_status -ne 1 || "$vs_kw_helper$vs_kw_doctor" != "$vs_kw_want" ]]; then
        vs_kw_ok=0
        vs_kw_report+=" [$vs_kw_case $vs_kw_mode status=$vs_status out=$vs_output]"
      fi
    done
  done
  if [[ $vs_kw_ok -eq 1 ]]; then
    pass "--verify-session names pam_kwallet_init for an unavailable KWallet only in a custom session with PAM_KWALLET5_LOGIN set"
  else
    fail "--verify-session unavailable KWallet fix:$vs_kw_report"
  fi

  # 5) Custom .wayland-session template implies wayland and uses saved keyring=kwallet.
  : >"$vs_dir/loginctl.log"
  : >"$ck_dir/busctl.log"
  vs_sway_cmd=(env -u SHELLOPTS SSH_AUTH_SOCK= HOME="$vs_custom_home" XDG_STATE_HOME="$vs_custom_home/state" \
    PATH="$vs_dir/bin:$ck_dir/bin:$PATH" XDG_SESSION_ID=6 \
    LOGIN_FILE="$vs_custom_home/no-pam-login" PAM_KEYRING_STATE="$vs_custom_home/no-pam-keyring" \
    LOGINCTL_LOG="$vs_dir/loginctl.log" LOGINCTL_OUTPUT=$'TTY=tty1\nType=wayland\nClass=user' \
    KEYRING_CHECK_LOG="$ck_dir/busctl.log" KEYRING_CHECK_RESULT=unlocked \
    bash "$REPO_ROOT/install.sh" --verify-session --json)
  vs_status=0
  vs_output="$("${vs_sway_cmd[@]}" 2>"$vs_dir/json.err")" || vs_status=$?
  if [[ $vs_status -eq 0 && ! -s "$vs_dir/json.err" ]] &&
    PYTHONDONTWRITEBYTECODE=1 python3 -B - "$vs_output" <<'PY'
import json, sys
d = json.loads(sys.argv[1])
assert d["ok"] is True and d["de"] == "sway", d
assert d["session"]["expected_type"] == "wayland", d
assert d["keyring"]["backend"] == "kwallet" and d["keyring"]["collection"] == "kdewallet", d
PY
  then
    pass "--verify-session infers wayland from a custom .wayland-session template and resolves saved keyring"
  else
    fail "--verify-session custom wayland template (status=$vs_status, err=$(cat "$vs_dir/json.err"), out=$vs_output)"
  fi

  printf '#!/bin/bash\nexec sway\n' >"$vs_custom_home/.config/lightxdm/.xinitrc-sway"
  vs_status=0
  vs_output="$("${vs_sway_cmd[@]}" 2>"$vs_dir/json.err")" || vs_status=$?
  rm -f "$vs_custom_home/.config/lightxdm/.xinitrc-sway"
  if [[ $vs_status -eq 1 && ! -s "$vs_dir/json.err" ]] &&
    PYTHONDONTWRITEBYTECODE=1 python3 -B - "$vs_output" <<'PY'
import json, sys
d = json.loads(sys.argv[1])
checks = {c["name"]: c for c in d["checks"]}
assert d["failures"] == 1 and checks["type"]["status"] == "fail", d
assert checks["type"]["detail"] == "cannot resolve saved template for sway" and checks["type"]["fix"], checks
PY
  then
    pass "--verify-session rejects conflicting Sway templates on a Wayland session"
  else
    fail "--verify-session conflicting Sway templates (status=$vs_status, err=$(cat "$vs_dir/json.err"), out=$vs_output)"
  fi

  # The template of a custom desktop is gone: the start files name the type, not the X11 path of a template that is not there.
  vs_gone_home="$vs_dir/home-template-gone"
  mkdir -p "$vs_gone_home/state/lightxdm" "$vs_gone_home/.config/lightxdm"
  vs_choices="$vs_gone_home/state/lightxdm/install-choices"
  printf 'exec i3\n' >"$vs_gone_home/.xinitrc"
  vs_gone_cmd=(env -u SHELLOPTS -u WAYLAND_DISPLAY -u DISPLAY SSH_AUTH_SOCK=
    HOME="$vs_gone_home" XDG_STATE_HOME="$vs_gone_home/state"
    PATH="$vs_dir/bin:$ck_dir/bin:$PATH" XDG_SESSION_ID=6
    LOGIN_FILE="$vs_gone_home/no-pam-login" PAM_KEYRING_STATE="$vs_gone_home/no-pam-keyring"
    LOGINCTL_LOG="$vs_dir/loginctl.log" KEYRING_CHECK_LOG="$ck_dir/busctl.log" KEYRING_CHECK_RESULT=unlocked
    bash "$REPO_ROOT/install.sh" --verify-session)
  for vs_gone_case in "755 wayland x11 .wayland-session classic" "755 wayland x11 .wayland-session gnome" \
    "755 wayland x11 .wayland-session" "755 wayland x11 .wayland-session sway" "644 x11 wayland .xinitrc sway"; do
    read -r vs_mode vs_expected vs_type vs_launcher vs_de <<<"$vs_gone_case"
    vs_states=(missing restored)
    printf 'de=%s\nno_packages=1\n' "$vs_de" >"$vs_choices"
    printf '#!/bin/bash\nexec sway\n' >"$vs_gone_home/.wayland-session"
    case "$vs_de" in
      classic)
        printf 'gnome_session_type=1\n' >>"$vs_choices"
        printf '#!/bin/bash\nexec gnome-session --session=gnome-classic\n' >"$vs_gone_home/.wayland-session"
        write_stock_login "$vs_gone_home/login"
        if vs_pam_out="$(env -u SUDO_USER PATH="$dr_bin:$PATH" HOME="$vs_gone_home" XDG_STATE_HOME="$vs_gone_home/state" \
          LOGIN_FILE="$vs_gone_home/login" PAM_KEYRING_STATE="$vs_gone_home/pam-keyring" \
          PAM_LOGIN_BASE_STATE="$vs_gone_home/pam-login-base" GNOME_SESSION_TYPE_DEST="$vs_gone_home/gnome.conf" \
          bash "$REPO_ROOT/install.sh" --pam-only --de classic 2>&1)" &&
          grep -Fxq "$gnome_marker" "$vs_gone_home/login"; then
          pass "--pam-only restores the saved GNOME block without the classic template"
        else
          fail "--pam-only without the classic template (out=$vs_pam_out)"
        fi
        ;;
      gnome) vs_states=(bundled) ;;
      "") rm "$vs_choices"; vs_states=(unsaved) ;;
      sway) printf 'keyring=kwallet\n' >>"$vs_choices" ;;
    esac
    chmod "$vs_mode" "$vs_gone_home/.wayland-session"
    vs_status=0
    vs_output="$(LOGINCTL_OUTPUT=$'TTY=tty1\nType='"$vs_expected"$'\nClass=user' "${vs_gone_cmd[@]}" 2>&1)" || vs_status=$?
    if [[ $vs_status -eq 0 && "$vs_output" == *"Session type: ok ($vs_expected${vs_de:+ for $vs_de})"* ]]; then
      pass "--verify-session expects $vs_expected (${vs_de:-no saved desktop})"
    else
      fail "--verify-session without the template of a custom desktop ($vs_gone_case, status=$vs_status, out=$vs_output)"
    fi
    vs_template="$vs_gone_home/.config/lightxdm/$vs_launcher-$vs_de"
    vs_session=$'TTY=tty1\nType='"$vs_type"$'\nClass=user'
    for vs_state in "${vs_states[@]}"; do
      [[ "$vs_state" != restored ]] || cp "$vs_gone_home/$vs_launcher" "$vs_template"
      vs_status=0 vs_json_status=0
      vs_output="$(LOGINCTL_OUTPUT="$vs_session" "${vs_gone_cmd[@]}" 2>&1)" || vs_status=$?
      vs_json_output="$(LOGINCTL_OUTPUT="$vs_session" "${vs_gone_cmd[@]}" --json 2>"$vs_dir/json.err")" || vs_json_status=$?
      if [[ $vs_status -eq 1 && $vs_json_status -eq 1 && ! -s "$vs_dir/json.err" ]] &&
        python3 -B - "$vs_json_output" "$vs_output" "$vs_expected" "$vs_type" "$vs_state" "$CMD_INSTALL" <<'PY'
import json, sys
raw, text, expected, actual, state, cmd = sys.argv[1:]
d = json.loads(raw)
assert d["status"] == "fail" and d["failures"] == 1 and d["session"]["expected_type"] == expected, d
row = next(c for c in d["checks"] if c["name"] == "type")
de = d["de"]
assert row["status"] == "fail" and row["detail"] == f"got {actual}, expected {expected}" + (f" for {de}" if de else ""), row
assert f"Session type: fail ({row['detail']}) — fix: {row['fix']}" in text.splitlines(), text
if de == "classic" and state == "missing":
    assert f"{cmd} --pam-only --de classic, then log in on TTY1 again" in row["fix"] and "--fix" not in row["fix"], row
elif state in ("missing", "unsaved"):
    assert row["fix"] == f"see what is missing with: {cmd} --doctor", row
elif de in ("classic", "gnome"):
    assert f"{cmd} --pam-only --de {de} (or: {cmd} --fix)" in row["fix"], row
else:
    assert cmd + " --doctor" in row["fix"] and cmd + " --recover" in row["fix"], row
PY
      then
        pass "--verify-session suggests a repair for $vs_expected (${vs_de:-no desktop}, $vs_state)"
      else
        fail "--verify-session repair for $vs_expected (${vs_de:-no desktop}, $vs_state, out=$vs_output, json=$vs_json_output)"
      fi
    done
    rm -f "$vs_template"
  done

  # A saved desktop still needs evidence of a graphical session when the template and both launchers are gone.
  rm -f "$vs_gone_home/.wayland-session" "$vs_gone_home/.xinitrc"
  for vs_type in tty unspecified; do
    vs_session=$'TTY=tty1\nType='"$vs_type"$'\nClass=user'
    vs_status=0
    vs_output="$(LOGINCTL_OUTPUT="$vs_session" "${vs_gone_cmd[@]}" 2>&1)" || vs_status=$?
    vs_json_status=0
    vs_json_output="$(LOGINCTL_OUTPUT="$vs_session" "${vs_gone_cmd[@]}" --json 2>"$vs_dir/json.err")" || vs_json_status=$?
    if [[ $vs_status -eq 1 && $vs_json_status -eq 1 && ! -s "$vs_dir/json.err" &&
      "$vs_output" == *"Session type: fail (got $vs_type, expected a desktop session for sway"*") — fix: "*"--doctor"* ]] &&
      python3 -B - "$vs_json_output" "$vs_type" <<'PYTHON'
import json, sys
d = json.loads(sys.argv[1])
assert d["ok"] is False and d["status"] == "fail" and d["failures"] == 1 and d["de"] == "sway", d
assert d["session"]["type"] == d["session"]["logind_type"] == sys.argv[2] and d["session"]["expected_type"] is None, d
checks = {c["name"]: c for c in d["checks"]}
assert checks["type"]["status"] == "fail" and "sway" in checks["type"]["detail"] and checks["type"]["fix"], checks
assert "--doctor" in checks["type"]["fix"], checks
PYTHON
    then
      pass "--verify-session rejects $vs_type for a saved custom desktop when template and launchers are gone"
    else
      fail "--verify-session missing template and launchers on $vs_type (status=$vs_status, json=$vs_json_output, out=$vs_output)"
    fi
  done

  # 5b) Power-off Polkit authorization check (allow, deny in prose and JSON, missing pkcheck, --json allow, unset XDG_SESSION_ID).
  : >"$vs_dir/loginctl.log"
  : >"$ck_dir/busctl.log"
  : >"$vs_dir/pkcheck.log"
  : >"$STUB_LOG"
  set +e
  vs_output="$(env -u SHELLOPTS SSH_AUTH_SOCK= HOME="$vs_plasma_home" XDG_STATE_HOME="$vs_plasma_home/state" \
    PATH="$vs_dir/bin:$ck_dir/bin:$PATH" XDG_SESSION_ID=2 \
    LOGIN_FILE="$vs_plasma_home/no-pam-login" PAM_KEYRING_STATE="$vs_plasma_home/no-pam-keyring" \
    LOGINCTL_LOG="$vs_dir/loginctl.log" LOGINCTL_OUTPUT=$'TTY=tty1\nType=wayland\nClass=user' \
    KEYRING_CHECK_LOG="$ck_dir/busctl.log" KEYRING_CHECK_RESULT=unlocked \
    PKCHECK_LOG="$vs_dir/pkcheck.log" \
    bash "$REPO_ROOT/install.sh" --verify-session 2>&1)"
  vs_status=$?
  set -e
  vs_pargs="$(cat "$vs_dir/pkcheck.log")"
  vs_pk_re='^--action-id org\.freedesktop\.login1\.power-off --process [0-9]+$'
  if [[ $vs_status -eq 0 &&
    "$vs_output" == *"Power-off: ok (org.freedesktop.login1.power-off is allowed without a password)"* &&
    "$vs_pargs" =~ $vs_pk_re && ! -s "$STUB_LOG" ]]; then
    pass "--verify-session reports Power-off ok when pkcheck authorizes power-off without interaction"
  else
    fail "--verify-session power-off allow (status=$vs_status, out=$vs_output, pkcheck=$vs_pargs)"
  fi

  : >"$vs_dir/pkcheck.log"
  set +e
  vs_output="$(env -u SHELLOPTS SSH_AUTH_SOCK= HOME="$vs_plasma_home" XDG_STATE_HOME="$vs_plasma_home/state" \
    PATH="$vs_dir/bin:$ck_dir/bin:$PATH" XDG_SESSION_ID=2 \
    LOGIN_FILE="$vs_plasma_home/no-pam-login" PAM_KEYRING_STATE="$vs_plasma_home/no-pam-keyring" \
    LOGINCTL_LOG="$vs_dir/loginctl.log" LOGINCTL_OUTPUT=$'TTY=tty1\nType=wayland\nClass=user' \
    KEYRING_CHECK_LOG="$ck_dir/busctl.log" KEYRING_CHECK_RESULT=unlocked \
    PKCHECK_LOG="$vs_dir/pkcheck.log" PKCHECK_EXIT=2 PKCHECK_OUTPUT="Authorization requires authentication" \
    bash "$REPO_ROOT/install.sh" --verify-session 2>&1)"
  vs_status=$?
  set -e
  if [[ $vs_status -eq 1 &&
    "$vs_output" == *"Power-off: fail (org.freedesktop.login1.power-off needs authentication (pkcheck exited 2): Authorization requires authentication) — fix: log in on TTY1 so the session is active and local (check with: loginctl session-status), then see $REPO_ROOT/docs/polkit-support.md"* ]]; then
    pass "--verify-session fails Power-off with fix when pkcheck denies power-off"
  else
    fail "--verify-session power-off deny prose (status=$vs_status, out=$vs_output)"
  fi

  for vs_pk_exit in 1 2; do
    : >"$vs_dir/pkcheck.log"
    vs_status=0
    vs_output="$(env -u SHELLOPTS SSH_AUTH_SOCK= HOME="$vs_plasma_home" XDG_STATE_HOME="$vs_plasma_home/state" \
      PATH="$vs_dir/bin:$ck_dir/bin:$PATH" XDG_SESSION_ID=2 \
      LOGIN_FILE="$vs_plasma_home/no-pam-login" PAM_KEYRING_STATE="$vs_plasma_home/no-pam-keyring" \
      LOGINCTL_LOG="$vs_dir/loginctl.log" LOGINCTL_OUTPUT=$'TTY=tty1\nType=wayland\nClass=user' \
      KEYRING_CHECK_LOG="$ck_dir/busctl.log" KEYRING_CHECK_RESULT=unlocked \
      PKCHECK_LOG="$vs_dir/pkcheck.log" PKCHECK_EXIT="$vs_pk_exit" PKCHECK_OUTPUT="Authorization requires authentication" \
      bash "$REPO_ROOT/install.sh" --verify-session --json 2>"$vs_dir/json.err")" || vs_status=$?
    if [[ $vs_status -eq 1 && ! -s "$vs_dir/json.err" &&
      "$vs_output" == *'"ok": false'* &&
      "$vs_output" == *'"name": "power_off", "status": "fail"'* ]] &&
      PYTHONDONTWRITEBYTECODE=1 python3 -B - "$vs_output" "$vs_pk_exit" <<'PY'
import json, sys
d = json.loads(sys.argv[1])
assert d["ok"] is False and d["status"] == "fail" and d["failures"] == 1, d
checks = {c["name"]: c for c in d["checks"]}
assert checks["power_off"]["status"] == "fail", checks
assert f"pkcheck exited {sys.argv[2]}" in checks["power_off"]["detail"], checks
assert "Authorization requires authentication" in checks["power_off"]["detail"], checks
assert "docs/polkit-support.md" in checks["power_off"]["fix"], checks
PY
    then
      pass "--verify-session --json reports power_off fail when pkcheck denies power-off (exit $vs_pk_exit)"
    else
      fail "--verify-session --json power-off deny with pkcheck exit $vs_pk_exit (status=$vs_status, err=$(cat "$vs_dir/json.err"), out=$vs_output)"
    fi
  done

  : >"$vs_dir/pkcheck.log"
  set +e
  vs_output="$(env -u SHELLOPTS SSH_AUTH_SOCK= HOME="$vs_plasma_home" XDG_STATE_HOME="$vs_plasma_home/state" \
    PATH="$vs_dir/bin:$ck_dir/bin:$PATH" XDG_SESSION_ID=2 \
    LOGIN_FILE="$vs_plasma_home/no-pam-login" PAM_KEYRING_STATE="$vs_plasma_home/no-pam-keyring" \
    LOGINCTL_LOG="$vs_dir/loginctl.log" LOGINCTL_OUTPUT=$'TTY=tty1\nType=wayland\nClass=user' \
    KEYRING_CHECK_LOG="$ck_dir/busctl.log" KEYRING_CHECK_RESULT=unlocked \
    PKCHECK_BIN=/nonexistent/pkcheck PKCHECK_LOG="$vs_dir/pkcheck.log" \
    bash "$REPO_ROOT/install.sh" --verify-session 2>&1)"
  vs_status=$?
  set -e
  if [[ $vs_status -eq 0 && ! -s "$vs_dir/pkcheck.log" &&
    "$vs_output" == *"Power-off: skip (pkcheck not found (install polkit to check power-off authorization))"* ]]; then
    pass "--verify-session skips Power-off when pkcheck is missing"
  else
    fail "--verify-session missing pkcheck (status=$vs_status, out=$vs_output)"
  fi

  : >"$vs_dir/pkcheck.log"
  set +e
  vs_output="$(env -u SHELLOPTS SSH_AUTH_SOCK= HOME="$vs_plasma_home" XDG_STATE_HOME="$vs_plasma_home/state" \
    PATH="$vs_dir/bin:$ck_dir/bin:$PATH" XDG_SESSION_ID=2 \
    LOGIN_FILE="$vs_plasma_home/no-pam-login" PAM_KEYRING_STATE="$vs_plasma_home/no-pam-keyring" \
    LOGINCTL_LOG="$vs_dir/loginctl.log" LOGINCTL_OUTPUT=$'TTY=tty1\nType=wayland\nClass=user' \
    KEYRING_CHECK_LOG="$ck_dir/busctl.log" KEYRING_CHECK_RESULT=unlocked \
    PKCHECK_LOG="$vs_dir/pkcheck.log" \
    bash "$REPO_ROOT/install.sh" --verify-session --json 2>"$vs_dir/json.err")"
  vs_status=$?
  set -e
  if [[ $vs_status -eq 0 && ! -s "$vs_dir/json.err" &&
    "$vs_output" == *'"name": "power_off", "status": "ok"'* ]] &&
    PYTHONDONTWRITEBYTECODE=1 python3 -B - "$vs_output" <<'PY'
import json, sys
d = json.loads(sys.argv[1])
checks = {c["name"]: c for c in d["checks"]}
assert checks["power_off"] == {
    "name": "power_off",
    "status": "ok",
    "detail": "org.freedesktop.login1.power-off is allowed without a password",
    "fix": None,
}, checks
PY
  then
    pass "--verify-session --json reports power_off with status ok"
  else
    fail "--verify-session --json power-off allow (status=$vs_status, err=$(cat "$vs_dir/json.err"), out=$vs_output)"
  fi

  : >"$vs_dir/pkcheck.log"
  set +e
  vs_output="$(env -u SHELLOPTS -u XDG_SESSION_ID SSH_AUTH_SOCK= HOME="$vs_plasma_home" XDG_STATE_HOME="$vs_plasma_home/state" \
    PATH="$vs_dir/bin:$ck_dir/bin:$PATH" \
    LOGIN_FILE="$vs_plasma_home/no-pam-login" PAM_KEYRING_STATE="$vs_plasma_home/no-pam-keyring" \
    LOGINCTL_LOG="$vs_dir/loginctl.log" KEYRING_CHECK_LOG="$ck_dir/busctl.log" KEYRING_CHECK_RESULT=unlocked \
    PKCHECK_LOG="$vs_dir/pkcheck.log" \
    bash "$REPO_ROOT/install.sh" --verify-session 2>&1)"
  vs_status=$?
  set -e
  if [[ $vs_status -eq 0 && ! -s "$vs_dir/pkcheck.log" &&
    "$vs_output" == *"Power-off: skip (XDG_SESSION_ID is unset; run from inside the desktop session)"* ]]; then
    pass "--verify-session skips Power-off without calling pkcheck when XDG_SESSION_ID is unset"
  else
    fail "--verify-session power-off unset XDG_SESSION_ID (status=$vs_status, out=$vs_output, pkcheck=$(cat "$vs_dir/pkcheck.log"))"
  fi

  # 5b-gpg) GPG agent display check (Wayland ok, stale Wayland fail with fix, X11 ok, other socket skip, missing display skip, stopped agent skip, missing gpg-connect-agent skip without stub call, JSON order).
  vs_gpg_sock="$vs_dir/S.gpg-agent.ssh"
  : >"$vs_dir/gpgconf.log"
  : >"$vs_dir/gpg-agent.log"
  : >"$STUB_LOG"
  set +e
  vs_output="$(env -u SHELLOPTS -u WAYLAND_DISPLAY -u DISPLAY WAYLAND_DISPLAY=wayland-1 SSH_AUTH_SOCK="$vs_gpg_sock" \
    HOME="$vs_plasma_home" XDG_STATE_HOME="$vs_plasma_home/state" \
    PATH="$vs_dir/bin:$ck_dir/bin:$PATH" XDG_SESSION_ID=2 \
    LOGIN_FILE="$vs_plasma_home/no-pam-login" PAM_KEYRING_STATE="$vs_plasma_home/no-pam-keyring" \
    LOGINCTL_LOG="$vs_dir/loginctl.log" LOGINCTL_OUTPUT=$'TTY=tty1\nType=wayland\nClass=user' \
    KEYRING_CHECK_LOG="$ck_dir/busctl.log" KEYRING_CHECK_RESULT=unlocked \
    GPGCONF_LOG="$vs_dir/gpgconf.log" GPGCONF_SSH_SOCKET="$vs_gpg_sock" \
    GPG_AGENT_LOG="$vs_dir/gpg-agent.log" \
    GPG_AGENT_OUTPUT='D GPG_TTY=/dev/tty1\000\nD DISPLAY=:0\000\nD WAYLAND_DISPLAY=wayland-1\000\nOK\n' \
    bash "$REPO_ROOT/install.sh" --verify-session 2>&1)"
  vs_status=$?
  set -e
  vs_gcargs="$(cat "$vs_dir/gpgconf.log")"
  vs_gaargs="$(cat "$vs_dir/gpg-agent.log")"
  if [[ $vs_status -eq 0 &&
    "$vs_output" == *"GPG agent display: ok (startup env has WAYLAND_DISPLAY=wayland-1)"* &&
    "$vs_output" != *"ignored null byte"* &&
    "$vs_gcargs" == "--list-dirs agent-ssh-socket" &&
    "$vs_gaargs" == "--no-autostart GETINFO std_startup_env /bye" && ! -s "$STUB_LOG" ]]; then
    pass "--verify-session reports GPG agent display ok on Wayland using --no-autostart"
  else
    fail "--verify-session gpg-agent Wayland ok (status=$vs_status, out=$vs_output, gpgconf=$vs_gcargs, agent=$vs_gaargs)"
  fi

  : >"$vs_dir/gpgconf.log"
  : >"$vs_dir/gpg-agent.log"
  set +e
  vs_output="$(env -u SHELLOPTS -u WAYLAND_DISPLAY -u DISPLAY WAYLAND_DISPLAY=wayland-1 SSH_AUTH_SOCK="$vs_gpg_sock" \
    HOME="$vs_plasma_home" XDG_STATE_HOME="$vs_plasma_home/state" \
    PATH="$vs_dir/bin:$ck_dir/bin:$PATH" XDG_SESSION_ID=2 \
    LOGIN_FILE="$vs_plasma_home/no-pam-login" PAM_KEYRING_STATE="$vs_plasma_home/no-pam-keyring" \
    LOGINCTL_LOG="$vs_dir/loginctl.log" LOGINCTL_OUTPUT=$'TTY=tty1\nType=wayland\nClass=user' \
    KEYRING_CHECK_LOG="$ck_dir/busctl.log" KEYRING_CHECK_RESULT=unlocked \
    GPGCONF_LOG="$vs_dir/gpgconf.log" GPGCONF_SSH_SOCKET="$vs_gpg_sock" \
    GPG_AGENT_LOG="$vs_dir/gpg-agent.log" \
    GPG_AGENT_OUTPUT='D GPG_TTY=/dev/tty1\000\nD WAYLAND_DISPLAY=wayland-0\000\nOK\n' \
    bash "$REPO_ROOT/install.sh" --verify-session 2>&1)"
  vs_status=$?
  set -e
  if [[ $vs_status -eq 1 &&
    "$vs_output" == *"GPG agent display: fail (startup env has WAYLAND_DISPLAY=wayland-0, expected wayland-1) — fix: gpg-connect-agent updatestartuptty /bye (for a compositor without XDG autostart, add it to its startup; see $REPO_ROOT/docs/gpg-agent.md)"* ]]; then
    pass "--verify-session fails GPG agent display with fix when startup env names another WAYLAND_DISPLAY"
  else
    fail "--verify-session gpg-agent stale Wayland (status=$vs_status, out=$vs_output)"
  fi

  : >"$vs_dir/gpg-agent.log"
  set +e
  vs_output="$(env -u SHELLOPTS -u WAYLAND_DISPLAY -u DISPLAY DISPLAY=:0 SSH_AUTH_SOCK="$vs_gpg_sock" \
    HOME="$vs_xfce_home" XDG_STATE_HOME="$vs_xfce_home/state" \
    PATH="$vs_dir/bin:$ck_dir/bin:$PATH" XDG_SESSION_ID=5 \
    LOGIN_FILE="$vs_xfce_home/no-pam-login" PAM_KEYRING_STATE="$vs_xfce_home/no-pam-keyring" \
    LOGINCTL_LOG="$vs_dir/loginctl.log" LOGINCTL_OUTPUT=$'TTY=tty1\nType=x11\nClass=user' \
    KEYRING_CHECK_LOG="$ck_dir/busctl.log" KEYRING_CHECK_RESULT=unlocked \
    GPGCONF_SSH_SOCKET="$vs_gpg_sock" \
    GPG_AGENT_LOG="$vs_dir/gpg-agent.log" \
    GPG_AGENT_OUTPUT='D GPG_TTY=/dev/tty1\000\nD DISPLAY=:0\000\nOK\n' \
    bash "$REPO_ROOT/install.sh" --verify-session 2>&1)"
  vs_status=$?
  set -e
  if [[ $vs_status -eq 0 &&
    "$vs_output" == *"GPG agent display: ok (startup env has DISPLAY=:0)"* ]]; then
    pass "--verify-session reports GPG agent display ok on X11 when startup env matches DISPLAY"
  else
    fail "--verify-session gpg-agent X11 ok (status=$vs_status, out=$vs_output)"
  fi

  : >"$vs_dir/gpgconf.log"
  : >"$vs_dir/gpg-agent.log"
  set +e
  vs_output="$(env -u SHELLOPTS -u WAYLAND_DISPLAY -u DISPLAY WAYLAND_DISPLAY=wayland-1 SSH_AUTH_SOCK="$vs_dir/other-ssh.sock" \
    HOME="$vs_plasma_home" XDG_STATE_HOME="$vs_plasma_home/state" \
    PATH="$vs_dir/bin:$ck_dir/bin:$PATH" XDG_SESSION_ID=2 \
    LOGIN_FILE="$vs_plasma_home/no-pam-login" PAM_KEYRING_STATE="$vs_plasma_home/no-pam-keyring" \
    LOGINCTL_LOG="$vs_dir/loginctl.log" LOGINCTL_OUTPUT=$'TTY=tty1\nType=wayland\nClass=user' \
    KEYRING_CHECK_LOG="$ck_dir/busctl.log" KEYRING_CHECK_RESULT=unlocked \
    GPGCONF_LOG="$vs_dir/gpgconf.log" GPGCONF_SSH_SOCKET="$vs_gpg_sock" \
    GPG_AGENT_LOG="$vs_dir/gpg-agent.log" \
    bash "$REPO_ROOT/install.sh" --verify-session 2>&1)"
  vs_status=$?
  set -e
  if [[ $vs_status -eq 0 && ! -s "$vs_dir/gpg-agent.log" &&
    "$vs_output" == *"GPG agent display: skip (SSH_AUTH_SOCK is $vs_dir/other-ssh.sock, not gpg-agent's SSH socket ($vs_gpg_sock))"* ]]; then
    pass "--verify-session skips GPG agent display and names both sockets when SSH_AUTH_SOCK is another socket"
  else
    fail "--verify-session gpg-agent other socket (status=$vs_status, out=$vs_output, agent=$(cat "$vs_dir/gpg-agent.log"))"
  fi

  : >"$vs_dir/gpg-agent.log"
  set +e
  vs_output="$(env -u SHELLOPTS -u WAYLAND_DISPLAY -u DISPLAY SSH_AUTH_SOCK="$vs_gpg_sock" \
    HOME="$vs_plasma_home" XDG_STATE_HOME="$vs_plasma_home/state" \
    PATH="$vs_dir/bin:$ck_dir/bin:$PATH" XDG_SESSION_ID=2 \
    LOGIN_FILE="$vs_plasma_home/no-pam-login" PAM_KEYRING_STATE="$vs_plasma_home/no-pam-keyring" \
    LOGINCTL_LOG="$vs_dir/loginctl.log" LOGINCTL_OUTPUT=$'TTY=tty1\nType=wayland\nClass=user' \
    KEYRING_CHECK_LOG="$ck_dir/busctl.log" KEYRING_CHECK_RESULT=unlocked \
    GPGCONF_SSH_SOCKET="$vs_gpg_sock" GPG_AGENT_LOG="$vs_dir/gpg-agent.log" \
    bash "$REPO_ROOT/install.sh" --verify-session 2>&1)"
  vs_status=$?
  set -e
  if [[ $vs_status -eq 0 && ! -s "$vs_dir/gpg-agent.log" &&
    "$vs_output" == *"GPG agent display: skip (neither WAYLAND_DISPLAY nor DISPLAY is set)"* ]]; then
    pass "--verify-session skips GPG agent display when neither WAYLAND_DISPLAY nor DISPLAY is set"
  else
    fail "--verify-session gpg-agent missing display (status=$vs_status, out=$vs_output, agent=$(cat "$vs_dir/gpg-agent.log"))"
  fi

  : >"$vs_dir/gpg-agent.log"
  set +e
  vs_output="$(env -u SHELLOPTS -u WAYLAND_DISPLAY -u DISPLAY WAYLAND_DISPLAY=wayland-1 SSH_AUTH_SOCK="$vs_gpg_sock" \
    HOME="$vs_plasma_home" XDG_STATE_HOME="$vs_plasma_home/state" \
    PATH="$vs_dir/bin:$ck_dir/bin:$PATH" XDG_SESSION_ID=2 \
    LOGIN_FILE="$vs_plasma_home/no-pam-login" PAM_KEYRING_STATE="$vs_plasma_home/no-pam-keyring" \
    LOGINCTL_LOG="$vs_dir/loginctl.log" LOGINCTL_OUTPUT=$'TTY=tty1\nType=wayland\nClass=user' \
    KEYRING_CHECK_LOG="$ck_dir/busctl.log" KEYRING_CHECK_RESULT=unlocked \
    GPGCONF_SSH_SOCKET="$vs_gpg_sock" GPG_AGENT_LOG="$vs_dir/gpg-agent.log" GPG_AGENT_EXIT=0 \
    bash "$REPO_ROOT/install.sh" --verify-session 2>&1)"
  vs_status=$?
  set -e
  if [[ $vs_status -eq 0 &&
    "$vs_output" == *"GPG agent display: skip (gpg-agent is not running)"* &&
    "$(cat "$vs_dir/gpg-agent.log")" == "--no-autostart GETINFO std_startup_env /bye" ]]; then
    pass "--verify-session skips GPG agent display with a note when gpg-agent is not running"
  else
    fail "--verify-session gpg-agent stopped (status=$vs_status, out=$vs_output, agent=$(cat "$vs_dir/gpg-agent.log"))"
  fi

  vs_nogpg_bin="$vs_dir/nogpg-bin"
  mkdir -p "$vs_nogpg_bin"
  for vs_tool in env bash awk cat dirname grep id readlink sed stat tr; do
    if command -v "$vs_tool" >/dev/null 2>&1; then
      ln -sf "$(command -v "$vs_tool")" "$vs_nogpg_bin/$vs_tool"
    fi
  done
  ln -sf "$vs_dir/bin/loginctl" "$vs_nogpg_bin/loginctl"
  ln -sf "$vs_dir/bin/pkcheck" "$vs_nogpg_bin/pkcheck"
  ln -sf "$vs_dir/bin/gpgconf" "$vs_nogpg_bin/gpgconf"
  ln -sf "$ck_dir/bin/busctl" "$vs_nogpg_bin/busctl"
  : >"$vs_dir/gpgconf.log"
  : >"$vs_dir/gpg-agent.log"
  : >"$vs_dir/systemctl.log"
  set +e
  vs_output="$(env -u SHELLOPTS -u WAYLAND_DISPLAY -u DISPLAY WAYLAND_DISPLAY=wayland-1 SSH_AUTH_SOCK="$vs_gpg_sock" \
    HOME="$vs_plasma_home" XDG_STATE_HOME="$vs_plasma_home/state" \
    PATH="$vs_nogpg_bin" XDG_SESSION_ID=2 \
    LOGIN_FILE="$vs_plasma_home/no-pam-login" PAM_KEYRING_STATE="$vs_plasma_home/no-pam-keyring" \
    LOGINCTL_LOG="$vs_dir/loginctl.log" LOGINCTL_OUTPUT=$'TTY=tty1\nType=wayland\nClass=user' \
    KEYRING_CHECK_LOG="$ck_dir/busctl.log" KEYRING_CHECK_RESULT=unlocked \
    GPGCONF_LOG="$vs_dir/gpgconf.log" GPGCONF_SSH_SOCKET="$vs_gpg_sock" \
    GPG_AGENT_LOG="$vs_dir/gpg-agent.log" SYSTEMCTL_LOG="$vs_dir/systemctl.log" \
    bash "$REPO_ROOT/install.sh" --verify-session 2>&1)"
  vs_status=$?
  set -e
  if [[ $vs_status -eq 0 && ! -s "$vs_dir/gpgconf.log" && ! -s "$vs_dir/gpg-agent.log" && ! -s "$vs_dir/systemctl.log" &&
    "$vs_output" == *"GPG agent display: skip (gpg-connect-agent not found)"* &&
    "$vs_output" == *"Activation display: skip (systemctl not found)"* ]]; then
    pass "--verify-session skips GPG agent display and Activation display when gpg-connect-agent and systemctl are missing"
  else
    fail "--verify-session missing gpg-connect-agent/systemctl (status=$vs_status, out=$vs_output, gpgconf=$(cat "$vs_dir/gpgconf.log"), agent=$(cat "$vs_dir/gpg-agent.log"), systemctl=$(cat "$vs_dir/systemctl.log"))"
  fi

  set +e
  vs_output="$(env -u SHELLOPTS -u WAYLAND_DISPLAY -u DISPLAY WAYLAND_DISPLAY=wayland-1 SSH_AUTH_SOCK="$vs_gpg_sock" \
    HOME="$vs_plasma_home" XDG_STATE_HOME="$vs_plasma_home/state" \
    PATH="$vs_dir/bin:$ck_dir/bin:$PATH" XDG_SESSION_ID=2 \
    LOGIN_FILE="$vs_plasma_home/no-pam-login" PAM_KEYRING_STATE="$vs_plasma_home/no-pam-keyring" \
    LOGINCTL_LOG="$vs_dir/loginctl.log" LOGINCTL_OUTPUT=$'TTY=tty1\nType=wayland\nClass=user' \
    KEYRING_CHECK_LOG="$ck_dir/busctl.log" KEYRING_CHECK_RESULT=unlocked \
    GPGCONF_SSH_SOCKET="$vs_gpg_sock" \
    GPG_AGENT_OUTPUT='D GPG_TTY=/dev/tty1\000\nD WAYLAND_DISPLAY=wayland-1\000\nOK\n' \
    bash "$REPO_ROOT/install.sh" --verify-session --json 2>"$vs_dir/json.err")"
  vs_status=$?
  set -e
  if [[ $vs_status -eq 0 && ! -s "$vs_dir/json.err" ]] &&
    PYTHONDONTWRITEBYTECODE=1 python3 -B - "$vs_output" <<'PY'
import json, sys
d = json.loads(sys.argv[1])
assert d["ok"] is True and d["status"] == "pass" and d["failures"] == 0, d
assert [c["name"] for c in d["checks"]] == ["tty", "type", "keyring", "power_off", "gpg_agent_display", "activation_display"], d
assert d["checks"][4] == {
    "name": "gpg_agent_display",
    "status": "ok",
    "detail": "startup env has WAYLAND_DISPLAY=wayland-1",
    "fix": None,
}, d
PY
  then
    pass "--verify-session --json carries gpg_agent_display in order with status ok"
  else
    fail "--verify-session --json gpg_agent_display ok (status=$vs_status, err=$(cat "$vs_dir/json.err"), out=$vs_output)"
  fi

  set +e
  vs_output="$(env -u SHELLOPTS -u WAYLAND_DISPLAY -u DISPLAY WAYLAND_DISPLAY=wayland-1 SSH_AUTH_SOCK="$vs_gpg_sock" \
    HOME="$vs_plasma_home" XDG_STATE_HOME="$vs_plasma_home/state" \
    PATH="$vs_dir/bin:$ck_dir/bin:$PATH" XDG_SESSION_ID=2 \
    LOGIN_FILE="$vs_plasma_home/no-pam-login" PAM_KEYRING_STATE="$vs_plasma_home/no-pam-keyring" \
    LOGINCTL_LOG="$vs_dir/loginctl.log" LOGINCTL_OUTPUT=$'TTY=tty1\nType=wayland\nClass=user' \
    KEYRING_CHECK_LOG="$ck_dir/busctl.log" KEYRING_CHECK_RESULT=unlocked \
    GPGCONF_SSH_SOCKET="$vs_gpg_sock" \
    GPG_AGENT_OUTPUT='D GPG_TTY=/dev/tty1\000\nD WAYLAND_DISPLAY=wayland-0\000\nOK\n' \
    bash "$REPO_ROOT/install.sh" --verify-session --json 2>"$vs_dir/json.err")"
  vs_status=$?
  set -e
  if [[ $vs_status -eq 1 && ! -s "$vs_dir/json.err" ]] &&
    PYTHONDONTWRITEBYTECODE=1 python3 -B - "$vs_output" <<'PY'
import json, sys
d = json.loads(sys.argv[1])
assert d["ok"] is False and d["status"] == "fail" and d["failures"] == 1, d
assert [c["name"] for c in d["checks"]] == ["tty", "type", "keyring", "power_off", "gpg_agent_display", "activation_display"], d
gpg = d["checks"][4]
assert gpg["status"] == "fail", d
assert "WAYLAND_DISPLAY=wayland-0" in gpg["detail"] and "wayland-1" in gpg["detail"], d
assert "gpg-connect-agent updatestartuptty /bye" in gpg["fix"] and "docs/gpg-agent.md" in gpg["fix"], d
PY
  then
    pass "--verify-session --json carries gpg_agent_display in order with fail and fix on stale WAYLAND_DISPLAY"
  else
    fail "--verify-session --json gpg_agent_display fail (status=$vs_status, err=$(cat "$vs_dir/json.err"), out=$vs_output)"
  fi

  # 5b-activation) Systemd user activation display check (Wayland ok + precedence, stale Wayland fail, missing Wayland fail, X11 ok + missing fail, unreachable user manager skip, missing display skip, JSON last).
  : >"$vs_dir/systemctl.log"
  : >"$STUB_LOG"
  set +e
  vs_output="$(env -u SHELLOPTS -u WAYLAND_DISPLAY -u DISPLAY WAYLAND_DISPLAY=wayland-1 DISPLAY=:0 SSH_AUTH_SOCK= \
    HOME="$vs_plasma_home" XDG_STATE_HOME="$vs_plasma_home/state" \
    PATH="$vs_dir/bin:$ck_dir/bin:$PATH" XDG_SESSION_ID=2 \
    LOGIN_FILE="$vs_plasma_home/no-pam-login" PAM_KEYRING_STATE="$vs_plasma_home/no-pam-keyring" \
    LOGINCTL_LOG="$vs_dir/loginctl.log" LOGINCTL_OUTPUT=$'TTY=tty1\nType=wayland\nClass=user' \
    KEYRING_CHECK_LOG="$ck_dir/busctl.log" KEYRING_CHECK_RESULT=unlocked \
    SYSTEMCTL_LOG="$vs_dir/systemctl.log" \
    SYSTEMCTL_ENV_OUTPUT=$'HOME=/home/user\nDISPLAY=:99\nWAYLAND_DISPLAY=wayland-1' \
    bash "$REPO_ROOT/install.sh" --verify-session 2>&1)"
  vs_status=$?
  set -e
  vs_scargs="$(cat "$vs_dir/systemctl.log")"
  if [[ $vs_status -eq 0 &&
    "$vs_output" == *"Activation display: ok (systemd user environment has WAYLAND_DISPLAY=wayland-1)"* &&
    "$vs_scargs" == "--user show-environment" && ! -s "$STUB_LOG" ]]; then
    pass "--verify-session reports Activation display ok when systemd user environment matches WAYLAND_DISPLAY"
  else
    fail "--verify-session activation Wayland ok (status=$vs_status, out=$vs_output, systemctl=$vs_scargs, stub=$(cat "$STUB_LOG"))"
  fi

  : >"$vs_dir/systemctl.log"
  set +e
  vs_output="$(env -u SHELLOPTS -u WAYLAND_DISPLAY -u DISPLAY WAYLAND_DISPLAY=wayland-1 SSH_AUTH_SOCK= \
    HOME="$vs_plasma_home" XDG_STATE_HOME="$vs_plasma_home/state" \
    PATH="$vs_dir/bin:$ck_dir/bin:$PATH" XDG_SESSION_ID=2 \
    LOGIN_FILE="$vs_plasma_home/no-pam-login" PAM_KEYRING_STATE="$vs_plasma_home/no-pam-keyring" \
    LOGINCTL_LOG="$vs_dir/loginctl.log" LOGINCTL_OUTPUT=$'TTY=tty1\nType=wayland\nClass=user' \
    KEYRING_CHECK_LOG="$ck_dir/busctl.log" KEYRING_CHECK_RESULT=unlocked \
    SYSTEMCTL_LOG="$vs_dir/systemctl.log" \
    SYSTEMCTL_ENV_OUTPUT=$'HOME=/home/user\nWAYLAND_DISPLAY=wayland-0' \
    bash "$REPO_ROOT/install.sh" --verify-session 2>&1)"
  vs_status=$?
  set -e
  if [[ $vs_status -eq 1 &&
    "$vs_output" == *"Activation display: fail (systemd user environment has WAYLAND_DISPLAY=wayland-0, expected wayland-1) — fix: dbus-update-activation-environment --systemd WAYLAND_DISPLAY XDG_CURRENT_DESKTOP ("* ]]; then
    pass "--verify-session fails Activation display with fix when systemd user environment has stale WAYLAND_DISPLAY"
  else
    fail "--verify-session activation stale Wayland (status=$vs_status, out=$vs_output)"
  fi

  : >"$vs_dir/systemctl.log"
  set +e
  vs_output="$(env -u SHELLOPTS -u WAYLAND_DISPLAY -u DISPLAY WAYLAND_DISPLAY=wayland-1 SSH_AUTH_SOCK= \
    HOME="$vs_custom_home" XDG_STATE_HOME="$vs_custom_home/state" \
    PATH="$vs_dir/bin:$ck_dir/bin:$PATH" XDG_SESSION_ID=6 \
    LOGIN_FILE="$vs_custom_home/no-pam-login" PAM_KEYRING_STATE="$vs_custom_home/no-pam-keyring" \
    LOGINCTL_LOG="$vs_dir/loginctl.log" LOGINCTL_OUTPUT=$'TTY=tty1\nType=wayland\nClass=user' \
    KEYRING_CHECK_LOG="$ck_dir/busctl.log" KEYRING_CHECK_RESULT=unlocked \
    SYSTEMCTL_LOG="$vs_dir/systemctl.log" \
    SYSTEMCTL_ENV_OUTPUT=$'XDG_CURRENT_DESKTOP=sway\nXDG_SESSION_TYPE=wayland' \
    bash "$REPO_ROOT/install.sh" --verify-session 2>&1)"
  vs_status=$?
  set -e
  if [[ $vs_status -eq 1 &&
    "$vs_output" == *"Activation display: fail (systemd user environment is missing WAYLAND_DISPLAY (expected wayland-1)) — fix: dbus-update-activation-environment --systemd WAYLAND_DISPLAY XDG_CURRENT_DESKTOP ("* ]]; then
    pass "--verify-session fails Activation display with fix when systemd user environment is missing WAYLAND_DISPLAY"
  else
    fail "--verify-session activation missing Wayland (status=$vs_status, out=$vs_output)"
  fi

  : >"$vs_dir/systemctl.log"
  set +e
  vs_output="$(env -u SHELLOPTS -u WAYLAND_DISPLAY -u DISPLAY DISPLAY=:0 SSH_AUTH_SOCK= \
    HOME="$vs_xfce_home" XDG_STATE_HOME="$vs_xfce_home/state" \
    PATH="$vs_dir/bin:$ck_dir/bin:$PATH" XDG_SESSION_ID=5 \
    LOGIN_FILE="$vs_xfce_home/no-pam-login" PAM_KEYRING_STATE="$vs_xfce_home/no-pam-keyring" \
    LOGINCTL_LOG="$vs_dir/loginctl.log" LOGINCTL_OUTPUT=$'TTY=tty1\nType=x11\nClass=user' \
    KEYRING_CHECK_LOG="$ck_dir/busctl.log" KEYRING_CHECK_RESULT=unlocked \
    SYSTEMCTL_LOG="$vs_dir/systemctl.log" \
    SYSTEMCTL_ENV_OUTPUT=$'HOME=/home/user\nDISPLAY=:0' \
    bash "$REPO_ROOT/install.sh" --verify-session 2>&1)"
  vs_status=$?
  set -e
  if [[ $vs_status -eq 0 &&
    "$vs_output" == *"Activation display: ok (systemd user environment has DISPLAY=:0)"* ]]; then
    pass "--verify-session reports Activation display ok on X11 when systemd user environment matches DISPLAY"
  else
    fail "--verify-session activation X11 ok (status=$vs_status, out=$vs_output)"
  fi

  : >"$vs_dir/systemctl.log"
  set +e
  vs_output="$(env -u SHELLOPTS -u WAYLAND_DISPLAY -u DISPLAY DISPLAY=:0 SSH_AUTH_SOCK= \
    HOME="$vs_xfce_home" XDG_STATE_HOME="$vs_xfce_home/state" \
    PATH="$vs_dir/bin:$ck_dir/bin:$PATH" XDG_SESSION_ID=5 \
    LOGIN_FILE="$vs_xfce_home/no-pam-login" PAM_KEYRING_STATE="$vs_xfce_home/no-pam-keyring" \
    LOGINCTL_LOG="$vs_dir/loginctl.log" LOGINCTL_OUTPUT=$'TTY=tty1\nType=x11\nClass=user' \
    KEYRING_CHECK_LOG="$ck_dir/busctl.log" KEYRING_CHECK_RESULT=unlocked \
    SYSTEMCTL_LOG="$vs_dir/systemctl.log" \
    SYSTEMCTL_ENV_OUTPUT=$'HOME=/home/user' \
    bash "$REPO_ROOT/install.sh" --verify-session 2>&1)"
  vs_status=$?
  set -e
  if [[ $vs_status -eq 1 &&
    "$vs_output" == *"Activation display: fail (systemd user environment is missing DISPLAY (expected :0)) — fix: dbus-update-activation-environment --systemd DISPLAY XAUTHORITY ("* ]]; then
    pass "--verify-session fails Activation display with X11 fix when systemd user environment is missing DISPLAY"
  else
    fail "--verify-session activation X11 missing (status=$vs_status, out=$vs_output)"
  fi

  : >"$vs_dir/systemctl.log"
  set +e
  vs_output="$(env -u SHELLOPTS -u WAYLAND_DISPLAY -u DISPLAY WAYLAND_DISPLAY=wayland-1 SSH_AUTH_SOCK= \
    HOME="$vs_plasma_home" XDG_STATE_HOME="$vs_plasma_home/state" \
    PATH="$vs_dir/bin:$ck_dir/bin:$PATH" XDG_SESSION_ID=2 \
    LOGIN_FILE="$vs_plasma_home/no-pam-login" PAM_KEYRING_STATE="$vs_plasma_home/no-pam-keyring" \
    LOGINCTL_LOG="$vs_dir/loginctl.log" LOGINCTL_OUTPUT=$'TTY=tty1\nType=wayland\nClass=user' \
    KEYRING_CHECK_LOG="$ck_dir/busctl.log" KEYRING_CHECK_RESULT=unlocked \
    SYSTEMCTL_LOG="$vs_dir/systemctl.log" SYSTEMCTL_EXIT=1 \
    bash "$REPO_ROOT/install.sh" --verify-session 2>&1)"
  vs_status=$?
  set -e
  if [[ $vs_status -eq 0 &&
    "$vs_output" == *"Activation display: skip (systemd user manager is not reachable)"* &&
    "$(cat "$vs_dir/systemctl.log")" == "--user show-environment" ]]; then
    pass "--verify-session skips Activation display when systemd user manager is not reachable"
  else
    fail "--verify-session activation unreachable (status=$vs_status, out=$vs_output, systemctl=$(cat "$vs_dir/systemctl.log"))"
  fi

  : >"$vs_dir/systemctl.log"
  set +e
  vs_output="$(env -u SHELLOPTS -u WAYLAND_DISPLAY -u DISPLAY SSH_AUTH_SOCK= \
    HOME="$vs_plasma_home" XDG_STATE_HOME="$vs_plasma_home/state" \
    PATH="$vs_dir/bin:$ck_dir/bin:$PATH" XDG_SESSION_ID=2 \
    LOGIN_FILE="$vs_plasma_home/no-pam-login" PAM_KEYRING_STATE="$vs_plasma_home/no-pam-keyring" \
    LOGINCTL_LOG="$vs_dir/loginctl.log" LOGINCTL_OUTPUT=$'TTY=tty1\nType=wayland\nClass=user' \
    KEYRING_CHECK_LOG="$ck_dir/busctl.log" KEYRING_CHECK_RESULT=unlocked \
    SYSTEMCTL_LOG="$vs_dir/systemctl.log" \
    bash "$REPO_ROOT/install.sh" --verify-session 2>&1)"
  vs_status=$?
  set -e
  if [[ $vs_status -eq 0 && ! -s "$vs_dir/systemctl.log" &&
    "$vs_output" == *"Activation display: skip (neither WAYLAND_DISPLAY nor DISPLAY is set)"* ]]; then
    pass "--verify-session skips Activation display without calling systemctl when no display variable is set"
  else
    fail "--verify-session activation missing display (status=$vs_status, out=$vs_output, systemctl=$(cat "$vs_dir/systemctl.log"))"
  fi

  set +e
  vs_output="$(env -u SHELLOPTS -u WAYLAND_DISPLAY -u DISPLAY WAYLAND_DISPLAY=wayland-1 SSH_AUTH_SOCK= \
    HOME="$vs_plasma_home" XDG_STATE_HOME="$vs_plasma_home/state" \
    PATH="$vs_dir/bin:$ck_dir/bin:$PATH" XDG_SESSION_ID=2 \
    LOGIN_FILE="$vs_plasma_home/no-pam-login" PAM_KEYRING_STATE="$vs_plasma_home/no-pam-keyring" \
    LOGINCTL_LOG="$vs_dir/loginctl.log" LOGINCTL_OUTPUT=$'TTY=tty1\nType=wayland\nClass=user' \
    KEYRING_CHECK_LOG="$ck_dir/busctl.log" KEYRING_CHECK_RESULT=unlocked \
    SYSTEMCTL_ENV_OUTPUT=$'HOME=/home/user\nWAYLAND_DISPLAY=wayland-1' \
    bash "$REPO_ROOT/install.sh" --verify-session --json 2>"$vs_dir/json.err")"
  vs_status=$?
  set -e
  if [[ $vs_status -eq 0 && ! -s "$vs_dir/json.err" ]] &&
    PYTHONDONTWRITEBYTECODE=1 python3 -B - "$vs_output" <<'PY'
import json, sys
d = json.loads(sys.argv[1])
assert d["ok"] is True and d["status"] == "pass" and d["failures"] == 0, d
assert [c["name"] for c in d["checks"]] == ["tty", "type", "keyring", "power_off", "gpg_agent_display", "activation_display"], d
assert d["checks"][-1] == {
    "name": "activation_display",
    "status": "ok",
    "detail": "systemd user environment has WAYLAND_DISPLAY=wayland-1",
    "fix": None,
}, d
PY
  then
    pass "--verify-session --json puts activation_display last with status ok"
  else
    fail "--verify-session --json activation_display ok (status=$vs_status, err=$(cat "$vs_dir/json.err"), out=$vs_output)"
  fi

  set +e
  vs_output="$(env -u SHELLOPTS -u WAYLAND_DISPLAY -u DISPLAY WAYLAND_DISPLAY=wayland-1 SSH_AUTH_SOCK= \
    HOME="$vs_custom_home" XDG_STATE_HOME="$vs_custom_home/state" \
    PATH="$vs_dir/bin:$ck_dir/bin:$PATH" XDG_SESSION_ID=6 \
    LOGIN_FILE="$vs_custom_home/no-pam-login" PAM_KEYRING_STATE="$vs_custom_home/no-pam-keyring" \
    LOGINCTL_LOG="$vs_dir/loginctl.log" LOGINCTL_OUTPUT=$'TTY=tty1\nType=wayland\nClass=user' \
    KEYRING_CHECK_LOG="$ck_dir/busctl.log" KEYRING_CHECK_RESULT=unlocked \
    SYSTEMCTL_ENV_OUTPUT=$'XDG_CURRENT_DESKTOP=sway' \
    bash "$REPO_ROOT/install.sh" --verify-session --json 2>"$vs_dir/json.err")"
  vs_status=$?
  set -e
  if [[ $vs_status -eq 1 && ! -s "$vs_dir/json.err" ]] &&
    PYTHONDONTWRITEBYTECODE=1 python3 -B - "$vs_output" <<'PY'
import json, sys
d = json.loads(sys.argv[1])
assert d["ok"] is False and d["status"] == "fail" and d["failures"] == 1, d
assert [c["name"] for c in d["checks"]] == ["tty", "type", "keyring", "power_off", "gpg_agent_display", "activation_display"], d
last = d["checks"][-1]
assert last["status"] == "fail", d
assert last["detail"] == "systemd user environment is missing WAYLAND_DISPLAY (expected wayland-1)", d
assert "dbus-update-activation-environment --systemd WAYLAND_DISPLAY XDG_CURRENT_DESKTOP" in last["fix"], d
PY
  then
    pass "--verify-session --json puts activation_display last with fail and fix when WAYLAND_DISPLAY is missing"
  else
    fail "--verify-session --json activation_display fail (status=$vs_status, err=$(cat "$vs_dir/json.err"), out=$vs_output)"
  fi

  # 5b-same) DISPLAY values that differ only by the default screen number name one display; any other difference fails.
  # Usage: vs_display_run <VAR=session value> <gpg-agent's VAR=value> <user manager's VAR=value> [option...]
  vs_display_run() {
    local session="$1" agent="$2" manager="$3" home="$vs_xfce_home" type="x11"
    shift 3
    if [[ "$session" == WAYLAND_DISPLAY=* ]]; then
      home="$vs_plasma_home"
      type="wayland"
    fi
    vs_status=0
    vs_output="$(env -u SHELLOPTS -u WAYLAND_DISPLAY -u DISPLAY "$session" SSH_AUTH_SOCK="$vs_gpg_sock" \
      HOME="$home" XDG_STATE_HOME="$home/state" \
      PATH="$vs_dir/bin:$ck_dir/bin:$PATH" XDG_SESSION_ID=5 \
      LOGIN_FILE="$home/no-pam-login" PAM_KEYRING_STATE="$home/no-pam-keyring" \
      LOGINCTL_LOG="$vs_dir/loginctl.log" LOGINCTL_OUTPUT=$'TTY=tty1\nType='"$type"$'\nClass=user' \
      KEYRING_CHECK_LOG="$ck_dir/busctl.log" KEYRING_CHECK_RESULT=unlocked \
      GPGCONF_SSH_SOCKET="${VS_GPGCONF_SOCKET-$vs_gpg_sock}" \
      GPG_AGENT_OUTPUT="D GPG_TTY=/dev/tty1\\000\nD $agent\\000\nOK\n" \
      SYSTEMCTL_ENV_OUTPUT="$manager" \
      bash "$REPO_ROOT/install.sh" --verify-session "$@" 2>&1)" || vs_status=$?
  }

  for vs_pair in ":0 :0.0" ":0.0 :0" "host:10 host:10.0"; do
    read -r vs_live vs_other <<<"$vs_pair"
    vs_display_run "DISPLAY=$vs_live" "DISPLAY=$vs_other" "DISPLAY=$vs_live"
    if [[ $vs_status -eq 0 && "$vs_output" == *"GPG agent display: ok (startup env has DISPLAY=$vs_other)"* ]]; then
      pass "--verify-session accepts gpg-agent startup env DISPLAY=$vs_other in a session on $vs_live"
    else
      fail "--verify-session gpg-agent DISPLAY=$vs_other, session $vs_live (status=$vs_status, out=$vs_output)"
    fi

    vs_display_run "DISPLAY=$vs_live" "DISPLAY=$vs_live" "DISPLAY=$vs_other"
    if [[ $vs_status -eq 0 && "$vs_output" == *"Activation display: ok (systemd user environment has DISPLAY=$vs_other)"* ]]; then
      pass "--verify-session accepts systemd user environment DISPLAY=$vs_other in a session on $vs_live"
    else
      fail "--verify-session user manager DISPLAY=$vs_other, session $vs_live (status=$vs_status, out=$vs_output)"
    fi

    vs_display_run "DISPLAY=$vs_live" "DISPLAY=$vs_other" "DISPLAY=$vs_other" --json
    if [[ $vs_status -eq 0 ]] && PYTHONDONTWRITEBYTECODE=1 python3 -B - "$vs_output" "$vs_other" <<'PY'
import json, sys
d = json.loads(sys.argv[1])
assert d["ok"] is True and d["status"] == "pass" and d["failures"] == 0, d
assert d["checks"][4:] == [
    {"name": "gpg_agent_display", "status": "ok", "detail": "startup env has DISPLAY=" + sys.argv[2], "fix": None},
    {"name": "activation_display", "status": "ok", "detail": "systemd user environment has DISPLAY=" + sys.argv[2], "fix": None},
], d
PY
    then
      pass "--verify-session --json reports both display checks ok for DISPLAY=$vs_other in a session on $vs_live"
    else
      fail "--verify-session --json DISPLAY=$vs_other, session $vs_live (status=$vs_status, out=$vs_output)"
    fi
  done

  for vs_pair in "DISPLAY :0 :0.1" "DISPLAY :0 :1" "DISPLAY :1 :10" "DISPLAY /tmp/x11 /tmp/x11.0" \
    "WAYLAND_DISPLAY wayland-1 wayland-1.0"; do
    read -r vs_var vs_live vs_other <<<"$vs_pair"
    vs_display_run "$vs_var=$vs_live" "$vs_var=$vs_other" "$vs_var=$vs_other"
    if [[ $vs_status -eq 1 &&
      "$vs_output" == *"GPG agent display: fail (startup env has $vs_var=$vs_other, expected $vs_live) — fix: "* &&
      "$vs_output" == *"Activation display: fail (systemd user environment has $vs_var=$vs_other, expected $vs_live) — fix: "* ]]; then
      pass "--verify-session fails both display checks for $vs_var=$vs_other in a session on $vs_live"
    else
      fail "--verify-session $vs_var=$vs_other, session $vs_live (status=$vs_status, out=$vs_output)"
    fi
  done

  VS_GPGCONF_SOCKET="" vs_display_run DISPLAY=:0 DISPLAY=:0 DISPLAY=:0
  if [[ $vs_status -eq 0 && "$vs_output" == *"GPG agent display: skip (SSH_AUTH_SOCK is not gpg-agent's SSH socket)"* ]]; then
    pass "--verify-session names no socket in the GPG agent display skip when gpgconf gives none"
  else
    fail "--verify-session gpgconf without a socket (status=$vs_status, out=$vs_output)"
  fi

  # 5c) Unset XDG_SESSION_ID resolves the session via `loginctl show-session auto -p Id` when available.
  : >"$vs_dir/loginctl.log"
  : >"$vs_dir/loginctl-auto.log"
  : >"$ck_dir/busctl.log"
  : >"$vs_dir/pkcheck.log"
  : >"$STUB_LOG"
  set +e
  vs_output="$(env -u SHELLOPTS -u XDG_SESSION_ID -u WAYLAND_DISPLAY -u DISPLAY SSH_AUTH_SOCK= \
    HOME="$vs_plasma_home" XDG_STATE_HOME="$vs_plasma_home/state" \
    PATH="$vs_dir/bin:$ck_dir/bin:$PATH" \
    LOGIN_FILE="$vs_plasma_home/no-pam-login" PAM_KEYRING_STATE="$vs_plasma_home/no-pam-keyring" \
    LOGINCTL_AUTO_LOG="$vs_dir/loginctl-auto.log" LOGINCTL_AUTO_OUTPUT="Id=7" \
    LOGINCTL_LOG="$vs_dir/loginctl.log" LOGINCTL_OUTPUT=$'TTY=tty1\nType=wayland\nClass=user' \
    KEYRING_CHECK_LOG="$ck_dir/busctl.log" KEYRING_CHECK_RESULT=unlocked \
    PKCHECK_LOG="$vs_dir/pkcheck.log" \
    bash "$REPO_ROOT/install.sh" --verify-session 2>&1)"
  vs_status=$?
  set -e
  vs_largs="$(cat "$vs_dir/loginctl.log")"
  vs_aargs="$(cat "$vs_dir/loginctl-auto.log")"
  vs_pargs="$(cat "$vs_dir/pkcheck.log")"
  if [[ $vs_status -eq 0 &&
    "$vs_output" == *"TTY: ok (tty1, class=user; session 7 resolved by loginctl (XDG_SESSION_ID unset))"* &&
    "$vs_output" == *"Session type: ok (wayland for plasma)"* &&
    "$vs_output" == *"Keyring: ok (kwallet collection 'kdewallet' is unlocked)"* &&
    "$vs_output" == *"Power-off: ok (org.freedesktop.login1.power-off is allowed without a password)"* &&
    "$vs_aargs" == "show-session auto -p Id" &&
    "$vs_largs" == "show-session 7 -p TTY -p Type -p Class" &&
    -s "$vs_dir/pkcheck.log" && "$vs_pargs" =~ $vs_pk_re && ! -s "$STUB_LOG" ]]; then
    pass "--verify-session resolves session via loginctl show-session auto when XDG_SESSION_ID is unset"
  else
    fail "--verify-session loginctl auto resolve (status=$vs_status, out=$vs_output, auto=$vs_aargs, loginctl=$vs_largs, pkcheck=$vs_pargs)"
  fi

  : >"$vs_dir/loginctl.log"
  : >"$vs_dir/loginctl-auto.log"
  : >"$ck_dir/busctl.log"
  : >"$vs_dir/pkcheck.log"
  : >"$STUB_LOG"
  set +e
  vs_output="$(env -u SHELLOPTS -u XDG_SESSION_ID -u WAYLAND_DISPLAY -u DISPLAY SSH_AUTH_SOCK= \
    HOME="$vs_plasma_home" XDG_STATE_HOME="$vs_plasma_home/state" \
    PATH="$vs_dir/bin:$ck_dir/bin:$PATH" \
    LOGIN_FILE="$vs_plasma_home/no-pam-login" PAM_KEYRING_STATE="$vs_plasma_home/no-pam-keyring" \
    LOGINCTL_AUTO_LOG="$vs_dir/loginctl-auto.log" LOGINCTL_AUTO_EXIT=1 \
    LOGINCTL_LOG="$vs_dir/loginctl.log" LOGINCTL_OUTPUT=$'TTY=tty1\nType=wayland\nClass=user' \
    KEYRING_CHECK_LOG="$ck_dir/busctl.log" KEYRING_CHECK_RESULT=unlocked \
    PKCHECK_LOG="$vs_dir/pkcheck.log" \
    bash "$REPO_ROOT/install.sh" --verify-session 2>&1)"
  vs_status=$?
  set -e
  if [[ $vs_status -eq 0 && ! -s "$vs_dir/loginctl.log" && ! -s "$vs_dir/pkcheck.log" && ! -s "$STUB_LOG" &&
    "$vs_output" == *"TTY: skip (XDG_SESSION_ID is unset; run from inside the desktop session)"* &&
    "$vs_output" == *"Session type: skip (XDG_SESSION_ID is unset; run from inside the desktop session)"* &&
    "$vs_output" == *"Power-off: skip (XDG_SESSION_ID is unset; run from inside the desktop session)"* ]]; then
    pass "--verify-session skips TTY, Session type, and Power-off when loginctl show-session auto fails"
  else
    fail "--verify-session loginctl auto failure (status=$vs_status, out=$vs_output, loginctl=$(cat "$vs_dir/loginctl.log"), pkcheck=$(cat "$vs_dir/pkcheck.log"))"
  fi

  : >"$vs_dir/loginctl.log"
  : >"$vs_dir/loginctl-auto.log"
  : >"$ck_dir/busctl.log"
  : >"$vs_dir/pkcheck.log"
  : >"$STUB_LOG"
  set +e
  vs_output="$(env -u SHELLOPTS -u XDG_SESSION_ID -u WAYLAND_DISPLAY -u DISPLAY SSH_AUTH_SOCK= \
    HOME="$vs_plasma_home" XDG_STATE_HOME="$vs_plasma_home/state" \
    PATH="$vs_dir/bin:$ck_dir/bin:$PATH" \
    LOGIN_FILE="$vs_plasma_home/no-pam-login" PAM_KEYRING_STATE="$vs_plasma_home/no-pam-keyring" \
    LOGINCTL_AUTO_LOG="$vs_dir/loginctl-auto.log" LOGINCTL_AUTO_OUTPUT="Id=7" \
    LOGINCTL_LOG="$vs_dir/loginctl.log" LOGINCTL_OUTPUT=$'TTY=tty1\nType=wayland\nClass=user' \
    KEYRING_CHECK_LOG="$ck_dir/busctl.log" KEYRING_CHECK_RESULT=unlocked \
    PKCHECK_LOG="$vs_dir/pkcheck.log" \
    bash "$REPO_ROOT/install.sh" --verify-session --json 2>"$vs_dir/json.err")"
  vs_status=$?
  set -e
  if [[ $vs_status -eq 0 && ! -s "$vs_dir/json.err" && ! -s "$STUB_LOG" ]] &&
    PYTHONDONTWRITEBYTECODE=1 python3 -B - "$vs_output" <<'PY'
import json, sys
d = json.loads(sys.argv[1])
assert d["ok"] is True and d["status"] == "pass" and d["failures"] == 0, d
assert d["session_id"] == "7" and d["session_id_source"] == "loginctl", d
checks = {c["name"]: c for c in d["checks"]}
assert checks["tty"]["status"] == "ok", checks
assert checks["tty"]["detail"] == "tty1, class=user; session 7 resolved by loginctl (XDG_SESSION_ID unset)", checks
assert checks["type"]["status"] == "ok" and checks["power_off"]["status"] == "ok", checks
PY
  then
    pass "--verify-session --json reports session_id and session_id_source loginctl when resolved via show-session auto"
  else
    fail "--verify-session --json loginctl auto resolve (status=$vs_status, err=$(cat "$vs_dir/json.err"), out=$vs_output)"
  fi
fi

# 6) Mutual exclusion, --help precedence, and root refusal before calling loginctl, busctl, or sudo.
for vs_reject in combined combined-reversed combined-json combined-json-reversed duplicate duplicate-json \
  --dry-run --check-keyring --status --doctor; do
  vs_reject_args=(--verify-session)
  vs_message='--verify-session cannot be combined with any other option.'
  case "$vs_reject" in
    combined) vs_reject_args+=(--de xfce) ;;
    combined-reversed) vs_reject_args=(--de xfce --verify-session) ;;
    combined-json) vs_reject_args+=(--json --de xfce) ;;
    combined-json-reversed) vs_reject_args=(--de xfce --json --verify-session) ;;
    duplicate) vs_reject_args+=(--verify-session) ;;
    duplicate-json) vs_reject_args+=(--json --json) ;;
    --check-keyring) vs_reject_args+=(--check-keyring gnome); vs_message='--check-keyring cannot be combined with any other option.' ;;
    --status) vs_reject_args+=(--status); vs_message='--status cannot be combined with any other option.' ;;
    --doctor) vs_reject_args+=(--doctor); vs_message='--doctor cannot be combined with any other option (except --json).' ;;
    *) vs_reject_args+=("$vs_reject") ;;
  esac
  : >"$vs_dir/loginctl.log"
  : >"$vs_dir/systemctl.log"
  : >"$ck_dir/busctl.log"
  : >"$STUB_LOG"
  set +e
  vs_output="$(env -u SHELLOPTS SSH_AUTH_SOCK= HOME="$ck_dir/home" PATH="$vs_dir/bin:$ck_dir/bin:$PATH" XDG_SESSION_ID=2 \
    LOGINCTL_LOG="$vs_dir/loginctl.log" SYSTEMCTL_LOG="$vs_dir/systemctl.log" KEYRING_CHECK_LOG="$ck_dir/busctl.log" KEYRING_CHECK_RESULT=unlocked \
    bash "$REPO_ROOT/install.sh" "${vs_reject_args[@]}" 2>&1)"
  vs_status=$?
  set -e
  if [[ $vs_status -eq 1 && "$vs_output" == *"$vs_message"* &&
    ! -s "$vs_dir/loginctl.log" && ! -s "$vs_dir/systemctl.log" && ! -s "$ck_dir/busctl.log" && ! -s "$STUB_LOG" ]]; then
    pass "--verify-session rejects $vs_reject before loginctl, busctl, or sudo"
  else
    fail "--verify-session rejection $vs_reject (status=$vs_status, output=$vs_output)"
  fi
done

for vs_help_order in "--verify-session --help" "--help --verify-session"; do
  read -r -a vs_help_args <<<"$vs_help_order"
  : >"$vs_dir/loginctl.log"
  : >"$vs_dir/systemctl.log"
  : >"$ck_dir/busctl.log"
  set +e
  vs_output="$(env -u SHELLOPTS SSH_AUTH_SOCK= HOME="$ck_dir/home" PATH="$vs_dir/bin:$ck_dir/bin:$PATH" XDG_SESSION_ID=2 \
    LOGINCTL_LOG="$vs_dir/loginctl.log" SYSTEMCTL_LOG="$vs_dir/systemctl.log" KEYRING_CHECK_LOG="$ck_dir/busctl.log" KEYRING_CHECK_RESULT=unlocked \
    bash "$REPO_ROOT/install.sh" "${vs_help_args[@]}" 2>&1)"
  vs_status=$?
  set -e
  if [[ $vs_status -eq 0 && "$vs_output" == *"--verify-session [--json]"* &&
    "$vs_output" == *"--verify-session  verify"* &&
    ! -s "$vs_dir/loginctl.log" && ! -s "$vs_dir/systemctl.log" && ! -s "$ck_dir/busctl.log" ]]; then
    pass "--help with --verify-session ($vs_help_order) prints usage without running the checks"
  else
    fail "--help with --verify-session ($vs_help_order) (status=$vs_status, output=$vs_output)"
  fi
done

if [[ $EUID -ne 0 && $can_unshare -eq 0 ]]; then
  skip "--verify-session refuses root (unshare -r unavailable)"
else
  : >"$vs_dir/loginctl.log"
  : >"$vs_dir/systemctl.log"
  : >"$ck_dir/busctl.log"
  : >"$STUB_LOG"
  set +e
  vs_output="$(env -u SHELLOPTS SSH_AUTH_SOCK= HOME="$ck_dir/home" PATH="$vs_dir/bin:$ck_dir/bin:$PATH" XDG_SESSION_ID=2 \
    LOGINCTL_LOG="$vs_dir/loginctl.log" SYSTEMCTL_LOG="$vs_dir/systemctl.log" KEYRING_CHECK_LOG="$ck_dir/busctl.log" KEYRING_CHECK_RESULT=unlocked \
    "${ck_root_runner[@]}" bash "$REPO_ROOT/install.sh" --verify-session 2>&1)"
  vs_status=$?
  set -e
  if [[ $vs_status -eq 1 && "$vs_output" == *'Do not run --verify-session as root'* &&
    ! -s "$vs_dir/loginctl.log" && ! -s "$vs_dir/systemctl.log" && ! -s "$ck_dir/busctl.log" && ! -s "$STUB_LOG" ]]; then
    pass "--verify-session refuses root before loginctl, busctl, or sudo"
  else
    fail "--verify-session root refusal (status=$vs_status, output=$vs_output)"
  fi
fi

# 7) --verify-session --sync-env runs failing gpg-agent/activation fixes, skips empty vars, honors --dry-run, and refuses invalid/SSH/root calls.
verify_session_sync_env_case() (
  local root="$TMP_DIR/verify_session_sync_env"
  local bin="$root/bin" nodbus_bin="$root/nodbus-bin"
  local home="$root/home" gnupg="$root/gnupg" state="$root/state"
  local stub_state="$root/stub-state"
  local sudo_log="$root/sudo.log" loginctl_log="$root/loginctl.log" busctl_log="$root/busctl.log"
  local pkcheck_log="$root/pkcheck.log" gpgconf_log="$root/gpgconf.log"
  local gpg_all_log="$root/gpg-all.log" gpg_update_log="$root/gpg-update.log"
  local systemctl_log="$root/systemctl.log" dbus_log="$root/dbus.log"
  local gpg_state="$stub_state/gpg-env" act_state="$stub_state/act-env"
  local gpg_sock="$stub_state/S.gpg-agent.ssh"
  local tool="" out="" rc=0 before_tree="" after_tree=""

  rm -rf -- "$root"
  mkdir -p "$bin" "$nodbus_bin" "$home" "$gnupg" "$state/lightxdm" "$stub_state"
  printf 'de=plasma\nno_packages=0\n' >"$state/lightxdm/install-choices"

  cat >"$bin/sudo" <<'EOF'
#!/usr/bin/env bash
printf 'sudo %s\n' "$*" >>"$SYNC_SUDO_LOG"
exit 99
EOF
  cat >"$bin/loginctl" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"$SYNC_LOGINCTL_LOG"
if [[ -n "${SYNC_LOGINCTL_OUTPUT:-}" ]]; then
  printf '%s\n' "$SYNC_LOGINCTL_OUTPUT"
else
  printf 'TTY=tty1\nType=wayland\nClass=user\n'
fi
exit 0
EOF
  cat >"$bin/busctl" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"$SYNC_BUSCTL_LOG"
printf 'v b false\n'
exit 0
EOF
  cat >"$bin/pkcheck" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"$SYNC_PKCHECK_LOG"
exit 0
EOF
  cat >"$bin/gpgconf" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"$SYNC_GPGCONF_LOG"
if [[ "${1:-}" == "--list-dirs" && "${2:-}" == "agent-ssh-socket" ]]; then
  printf '%s\n' "$SYNC_GPG_SOCK"
fi
exit 0
EOF
  cat >"$bin/gpg-connect-agent" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"$SYNC_GPG_ALL_LOG"
has_no_autostart=0
is_update=0
is_startup_env=0
for arg in "$@"; do
  case "$arg" in
    --no-autostart) has_no_autostart=1 ;;
    updatestartuptty) is_update=1 ;;
    *"GETINFO std_startup_env"*) is_startup_env=1 ;;
  esac
done
if [[ $is_update -eq 1 ]]; then
  printf '%s\n' "$*" >>"$SYNC_GPG_UPDATE_LOG"
  if [[ "${SYNC_GPG_FAIL:-0}" == "1" ]]; then
    exit 3
  fi
  if [[ -v SYNC_GPG_REPLY && $has_no_autostart -eq 1 ]]; then
    printf '%s' "$SYNC_GPG_REPLY"
    exit 0
  fi
  if [[ "${SYNC_GPG_NO_UPDATE:-0}" != "1" ]]; then
    {
      printf 'GPG_TTY=/dev/tty1\n'
      [[ -z "${WAYLAND_DISPLAY:-}" ]] || printf 'WAYLAND_DISPLAY=%s\n' "$WAYLAND_DISPLAY"
      [[ -z "${DISPLAY:-}" ]] || printf 'DISPLAY=%s\n' "$DISPLAY"
    } >"$SYNC_GPG_STATE"
  fi
  printf 'OK\n'
  exit 0
fi
if [[ $is_startup_env -eq 1 ]]; then
  while IFS= read -r line || [[ -n "$line" ]]; do
    [[ -n "$line" ]] || continue
    printf 'D %s\000\n' "$line"
  done <"$SYNC_GPG_STATE"
  printf 'OK\n'
  exit 0
fi
printf 'OK\n'
exit 0
EOF
  cat >"$bin/systemctl" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"$SYNC_SYSTEMCTL_LOG"
if [[ "${1:-}" == "--user" && "${2:-}" == "show-environment" ]]; then
  cat -- "$SYNC_ACT_STATE"
  exit 0
fi
exit 1
EOF
  cat >"$bin/dbus-update-activation-environment" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"$SYNC_DBUS_LOG"
if [[ "${SYNC_DBUS_FAIL:-0}" == "1" ]]; then
  exit 4
fi
tmp_file="${SYNC_ACT_STATE}.tmp"
cp -- "$SYNC_ACT_STATE" "$tmp_file"
for arg in "$@"; do
  [[ "$arg" == "--systemd" ]] && continue
  if [[ "$arg" == *=* ]]; then
    key="${arg%%=*}"
    val="${arg#*=}"
  else
    key="$arg"
    val="${!arg-}"
  fi
  awk -v k="$key" 'index($0, k "=") != 1' "$tmp_file" >"${tmp_file}.next"
  printf '%s=%s\n' "$key" "$val" >>"${tmp_file}.next"
  mv -f -- "${tmp_file}.next" "$tmp_file"
done
mv -f -- "$tmp_file" "$SYNC_ACT_STATE"
exit 0
EOF
  chmod +x "$bin"/*

  for tool in env bash awk cat cp dirname grep id mv readlink sed stat tr; do
    if command -v "$tool" >/dev/null 2>&1; then
      ln -sf "$(command -v "$tool")" "$nodbus_bin/$tool"
    fi
  done
  for tool in sudo loginctl busctl pkcheck gpgconf gpg-connect-agent systemctl; do
    ln -sf "$bin/$tool" "$nodbus_bin/$tool"
  done

  reset_sync_logs() {
    : >"$sudo_log"
    : >"$loginctl_log"
    : >"$busctl_log"
    : >"$pkcheck_log"
    : >"$gpgconf_log"
    : >"$gpg_all_log"
    : >"$gpg_update_log"
    : >"$systemctl_log"
    : >"$dbus_log"
  }

  tree_snapshot() {
    (
      cd "$root" || exit 1
      find home gnupg state | LC_ALL=C sort
    )
  }

  before_tree="$(tree_snapshot)"

  # (f1) Invalid option combinations are refused before any stub runs.
  local bad_combo="" bad_expect=""
  local -a bad_argv=()
  for bad_combo in \
    "--verify-session --sync-env --json|--sync-env cannot be combined with --json." \
    "--sync-env --json|--json requires --status, --preflight, --doctor, --list-sessions, --check-keyring, or --verify-session." \
    "--sync-env|--sync-env requires --verify-session." \
    "--sync-env --dry-run|--sync-env requires --verify-session."; do
    read -r -a bad_argv <<<"${bad_combo%%|*}"
    bad_expect="${bad_combo#*|}"
    reset_sync_logs
    rc=0
    out="$(
      env -u SHELLOPTS -u SSH_CONNECTION -u SSH_TTY -u WAYLAND_DISPLAY -u DISPLAY -u XDG_CURRENT_DESKTOP -u XAUTHORITY \
        HOME="$home" GNUPGHOME="$gnupg" XDG_STATE_HOME="$state" PATH="$bin:$PATH" XDG_SESSION_ID=2 \
        LOGIN_FILE="$root/no-pam-login" PAM_KEYRING_STATE="$root/no-pam-keyring" \
        SYNC_SUDO_LOG="$sudo_log" SYNC_LOGINCTL_LOG="$loginctl_log" SYNC_BUSCTL_LOG="$busctl_log" \
        SYNC_PKCHECK_LOG="$pkcheck_log" SYNC_GPGCONF_LOG="$gpgconf_log" SYNC_GPG_ALL_LOG="$gpg_all_log" \
        SYNC_GPG_UPDATE_LOG="$gpg_update_log" SYNC_SYSTEMCTL_LOG="$systemctl_log" SYNC_DBUS_LOG="$dbus_log" \
        SYNC_GPG_SOCK="$gpg_sock" SYNC_GPG_STATE="$gpg_state" SYNC_ACT_STATE="$act_state" \
        bash "$REPO_ROOT/install.sh" "${bad_argv[@]}" 2>&1
    )" || rc=$?
    if [[ $rc -ne 1 || "$out" != *"$bad_expect"* || -s "$sudo_log" || -s "$loginctl_log" ||
      -s "$busctl_log" || -s "$gpg_all_log" || -s "$systemctl_log" || -s "$dbus_log" ]]; then
      echo "bad combo (${bad_argv[*]}): rc=$rc out=$out"
      return 1
    fi
  done

  # (f2) Root refusal (with and without --dry-run) via unshare -r when non-root.
  if [[ $EUID -eq 0 || $can_unshare -eq 1 ]]; then
    local -a root_runner=()
    [[ $EUID -eq 0 ]] || root_runner=(unshare -r)
    local root_combo=""
    local -a root_argv=()
    for root_combo in "--verify-session --sync-env" "--verify-session --sync-env --dry-run"; do
      read -r -a root_argv <<<"$root_combo"
      reset_sync_logs
      rc=0
      out="$(
        env -u SHELLOPTS -u SSH_CONNECTION -u SSH_TTY -u WAYLAND_DISPLAY -u DISPLAY -u XDG_CURRENT_DESKTOP -u XAUTHORITY \
          HOME="$home" GNUPGHOME="$gnupg" XDG_STATE_HOME="$state" PATH="$bin:$PATH" XDG_SESSION_ID=2 \
          LOGIN_FILE="$root/no-pam-login" PAM_KEYRING_STATE="$root/no-pam-keyring" \
          SYNC_SUDO_LOG="$sudo_log" SYNC_LOGINCTL_LOG="$loginctl_log" SYNC_BUSCTL_LOG="$busctl_log" \
          SYNC_PKCHECK_LOG="$pkcheck_log" SYNC_GPGCONF_LOG="$gpgconf_log" SYNC_GPG_ALL_LOG="$gpg_all_log" \
          SYNC_GPG_UPDATE_LOG="$gpg_update_log" SYNC_SYSTEMCTL_LOG="$systemctl_log" SYNC_DBUS_LOG="$dbus_log" \
          SYNC_GPG_SOCK="$gpg_sock" SYNC_GPG_STATE="$gpg_state" SYNC_ACT_STATE="$act_state" \
          "${root_runner[@]}" bash "$REPO_ROOT/install.sh" "${root_argv[@]}" 2>&1
      )" || rc=$?
      if [[ $rc -ne 1 || "$out" != *'Do not run --verify-session as root'* || -s "$sudo_log" ||
        -s "$loginctl_log" || -s "$busctl_log" || -s "$gpg_all_log" || -s "$systemctl_log" || -s "$dbus_log" ]]; then
        echo "root refusal (${root_argv[*]}): rc=$rc out=$out"
        return 1
      fi
    done
  fi

  if [[ $EUID -eq 0 ]]; then
    return 0
  fi

  # (f3) SSH refusal when SSH_CONNECTION or SSH_TTY is set (also with --dry-run).
  local ssh_case=""
  for ssh_case in conn tty tty-dry; do
    reset_sync_logs
    local -a ssh_env=() ssh_argv=(--verify-session --sync-env)
    case "$ssh_case" in
      conn) ssh_env=(SSH_CONNECTION="127.0.0.1 50000 127.0.0.1 22") ;;
      tty) ssh_env=(SSH_TTY="/dev/pts/0") ;;
      tty-dry) ssh_env=(SSH_TTY="/dev/pts/0"); ssh_argv+=(--dry-run) ;;
    esac
    rc=0
    out="$(
      env -u SHELLOPTS -u SSH_CONNECTION -u SSH_TTY -u WAYLAND_DISPLAY -u DISPLAY -u XDG_CURRENT_DESKTOP -u XAUTHORITY \
        "${ssh_env[@]}" WAYLAND_DISPLAY=wayland-1 XDG_CURRENT_DESKTOP=sway SSH_AUTH_SOCK="$gpg_sock" \
        HOME="$home" GNUPGHOME="$gnupg" XDG_STATE_HOME="$state" PATH="$bin:$PATH" XDG_SESSION_ID=2 \
        LOGIN_FILE="$root/no-pam-login" PAM_KEYRING_STATE="$root/no-pam-keyring" \
        SYNC_SUDO_LOG="$sudo_log" SYNC_LOGINCTL_LOG="$loginctl_log" SYNC_BUSCTL_LOG="$busctl_log" \
        SYNC_PKCHECK_LOG="$pkcheck_log" SYNC_GPGCONF_LOG="$gpgconf_log" SYNC_GPG_ALL_LOG="$gpg_all_log" \
        SYNC_GPG_UPDATE_LOG="$gpg_update_log" SYNC_SYSTEMCTL_LOG="$systemctl_log" SYNC_DBUS_LOG="$dbus_log" \
        SYNC_GPG_SOCK="$gpg_sock" SYNC_GPG_STATE="$gpg_state" SYNC_ACT_STATE="$act_state" \
        bash "$REPO_ROOT/install.sh" "${ssh_argv[@]}" 2>&1
    )" || rc=$?
    if [[ $rc -ne 1 || "$out" != *'Refusing --sync-env over SSH'* || -s "$sudo_log" ||
      -s "$loginctl_log" || -s "$busctl_log" || -s "$gpg_all_log" || -s "$systemctl_log" || -s "$dbus_log" ]]; then
      echo "ssh refusal ($ssh_case): rc=$rc out=$out"
      return 1
    fi
  done

  # (a) Stale Wayland gpg-agent startup env -> gpg stub logs --no-autostart updatestartuptty, recheck passes, exit 0.
  printf 'GPG_TTY=/dev/tty1\nWAYLAND_DISPLAY=wayland-0\n' >"$gpg_state"
  printf 'HOME=%s\nWAYLAND_DISPLAY=wayland-1\n' "$home" >"$act_state"
  reset_sync_logs
  rc=0
  out="$(
    env -u SHELLOPTS -u SSH_CONNECTION -u SSH_TTY -u WAYLAND_DISPLAY -u DISPLAY -u XDG_CURRENT_DESKTOP -u XAUTHORITY \
      WAYLAND_DISPLAY=wayland-1 XDG_CURRENT_DESKTOP=sway SSH_AUTH_SOCK="$gpg_sock" \
      HOME="$home" GNUPGHOME="$gnupg" XDG_STATE_HOME="$state" PATH="$bin:$PATH" XDG_SESSION_ID=2 \
      LOGIN_FILE="$root/no-pam-login" PAM_KEYRING_STATE="$root/no-pam-keyring" \
      SYNC_SUDO_LOG="$sudo_log" SYNC_LOGINCTL_LOG="$loginctl_log" SYNC_BUSCTL_LOG="$busctl_log" \
      SYNC_PKCHECK_LOG="$pkcheck_log" SYNC_GPGCONF_LOG="$gpgconf_log" SYNC_GPG_ALL_LOG="$gpg_all_log" \
      SYNC_GPG_UPDATE_LOG="$gpg_update_log" SYNC_SYSTEMCTL_LOG="$systemctl_log" SYNC_DBUS_LOG="$dbus_log" \
      SYNC_GPG_SOCK="$gpg_sock" SYNC_GPG_STATE="$gpg_state" SYNC_ACT_STATE="$act_state" \
      bash "$REPO_ROOT/install.sh" --verify-session --sync-env 2>&1
  )" || rc=$?
  if [[ $rc -ne 0 || "$(<"$gpg_update_log")" != "--no-autostart updatestartuptty /bye" || -s "$dbus_log" || -s "$sudo_log" ||
    "$(<"$gpg_all_log")" != $'--no-autostart GETINFO std_startup_env /bye\n--no-autostart updatestartuptty /bye\n--no-autostart GETINFO std_startup_env /bye' ||
    "$out" != *"synced: gpg_agent_display (gpg-connect-agent --no-autostart updatestartuptty /bye)"* ||
    "$out" != *"GPG agent display: ok (startup env has WAYLAND_DISPLAY=wayland-1)"* ||
    "$out" == *"synced: activation_display"* ||
    "$(wc -l <"$loginctl_log")" -ne 1 || "$(wc -l <"$busctl_log")" -ne 1 || "$(wc -l <"$pkcheck_log")" -ne 1 ]]; then
    echo "row (a) stale gpg Wayland failed: rc=$rc gpg_upd=$(<"$gpg_update_log") gpg_all=$(<"$gpg_all_log") dbus=$(<"$dbus_log") out=$out"
    return 1
  fi

  # (a2) If updatestartuptty does not fix the agent's startup env, recheck keeps fail + persistent-startup hint and exits 1.
  printf 'GPG_TTY=/dev/tty1\nWAYLAND_DISPLAY=wayland-0\n' >"$gpg_state"
  printf 'HOME=%s\nWAYLAND_DISPLAY=wayland-1\n' "$home" >"$act_state"
  reset_sync_logs
  rc=0
  out="$(
    env -u SHELLOPTS -u SSH_CONNECTION -u SSH_TTY -u WAYLAND_DISPLAY -u DISPLAY -u XDG_CURRENT_DESKTOP -u XAUTHORITY \
      WAYLAND_DISPLAY=wayland-1 XDG_CURRENT_DESKTOP=sway SSH_AUTH_SOCK="$gpg_sock" SYNC_GPG_NO_UPDATE=1 \
      HOME="$home" GNUPGHOME="$gnupg" XDG_STATE_HOME="$state" PATH="$bin:$PATH" XDG_SESSION_ID=2 \
      LOGIN_FILE="$root/no-pam-login" PAM_KEYRING_STATE="$root/no-pam-keyring" \
      SYNC_SUDO_LOG="$sudo_log" SYNC_LOGINCTL_LOG="$loginctl_log" SYNC_BUSCTL_LOG="$busctl_log" \
      SYNC_PKCHECK_LOG="$pkcheck_log" SYNC_GPGCONF_LOG="$gpgconf_log" SYNC_GPG_ALL_LOG="$gpg_all_log" \
      SYNC_GPG_UPDATE_LOG="$gpg_update_log" SYNC_SYSTEMCTL_LOG="$systemctl_log" SYNC_DBUS_LOG="$dbus_log" \
      SYNC_GPG_SOCK="$gpg_sock" SYNC_GPG_STATE="$gpg_state" SYNC_ACT_STATE="$act_state" \
      bash "$REPO_ROOT/install.sh" --verify-session --sync-env 2>&1
  )" || rc=$?
  if [[ $rc -ne 1 || "$(<"$gpg_update_log")" != "--no-autostart updatestartuptty /bye" ||
    "$out" != *"synced: gpg_agent_display (gpg-connect-agent --no-autostart updatestartuptty /bye)"* ||
    "$out" != *"GPG agent display: fail (startup env has WAYLAND_DISPLAY=wayland-0, expected wayland-1) — fix: gpg-connect-agent updatestartuptty /bye (for a compositor without XDG autostart"* ]]; then
    echo "row (a2) unfixed gpg recheck failed: rc=$rc gpg_upd=$(<"$gpg_update_log") out=$out"
    return 1
  fi

  # (a3) If updatestartuptty exits non-zero, print sync failed, recheck still fails with persistent-startup hint, and exit 1.
  printf 'GPG_TTY=/dev/tty1\nWAYLAND_DISPLAY=wayland-0\n' >"$gpg_state"
  printf 'HOME=%s\nWAYLAND_DISPLAY=wayland-1\n' "$home" >"$act_state"
  reset_sync_logs
  rc=0
  out="$(
    env -u SHELLOPTS -u SSH_CONNECTION -u SSH_TTY -u WAYLAND_DISPLAY -u DISPLAY -u XDG_CURRENT_DESKTOP -u XAUTHORITY \
      WAYLAND_DISPLAY=wayland-1 XDG_CURRENT_DESKTOP=sway SSH_AUTH_SOCK="$gpg_sock" SYNC_GPG_FAIL=1 \
      HOME="$home" GNUPGHOME="$gnupg" XDG_STATE_HOME="$state" PATH="$bin:$PATH" XDG_SESSION_ID=2 \
      LOGIN_FILE="$root/no-pam-login" PAM_KEYRING_STATE="$root/no-pam-keyring" \
      SYNC_SUDO_LOG="$sudo_log" SYNC_LOGINCTL_LOG="$loginctl_log" SYNC_BUSCTL_LOG="$busctl_log" \
      SYNC_PKCHECK_LOG="$pkcheck_log" SYNC_GPGCONF_LOG="$gpgconf_log" SYNC_GPG_ALL_LOG="$gpg_all_log" \
      SYNC_GPG_UPDATE_LOG="$gpg_update_log" SYNC_SYSTEMCTL_LOG="$systemctl_log" SYNC_DBUS_LOG="$dbus_log" \
      SYNC_GPG_SOCK="$gpg_sock" SYNC_GPG_STATE="$gpg_state" SYNC_ACT_STATE="$act_state" \
      bash "$REPO_ROOT/install.sh" --verify-session --sync-env 2>&1
  )" || rc=$?
  if [[ $rc -ne 1 || "$(<"$gpg_update_log")" != "--no-autostart updatestartuptty /bye" || -s "$dbus_log" || -s "$sudo_log" ||
    $'\n'"$out"$'\n' != *$'\n'"sync failed: gpg_agent_display (gpg-connect-agent --no-autostart updatestartuptty /bye; exited 3)"$'\n'* ||
    "$out" == *"synced:"* ||
    "$out" != *"GPG agent display: fail (startup env has WAYLAND_DISPLAY=wayland-0, expected wayland-1) — fix: gpg-connect-agent updatestartuptty /bye (for a compositor without XDG autostart"* ||
    "$out" != *"Activation display: ok (systemd user environment has WAYLAND_DISPLAY=wayland-1)"* ||
    "$(wc -l <"$gpg_all_log")" -ne 3 || "$(wc -l <"$systemctl_log")" -ne 2 ||
    "$(wc -l <"$loginctl_log")" -ne 1 || "$(wc -l <"$busctl_log")" -ne 1 || "$(wc -l <"$pkcheck_log")" -ne 1 ||
    "$(tree_snapshot)" != "$before_tree" ]]; then
    echo "row (a3) failed gpg updatestartuptty: rc=$rc gpg_upd=$(<"$gpg_update_log") dbus=$(<"$dbus_log") out=$out"
    return 1
  fi

  # (a4) An error or a stopped agent can leave gpg-connect-agent with exit status 0.
  local reply
  for reply in 'ERR 67108865 General error' ''; do
    printf 'GPG_TTY=/dev/tty1\nWAYLAND_DISPLAY=wayland-0\n' >"$gpg_state"
    printf 'HOME=%s\nWAYLAND_DISPLAY=wayland-1\n' "$home" >"$act_state"
    reset_sync_logs
    rc=0
    out="$(
      env -u SHELLOPTS -u SSH_CONNECTION -u SSH_TTY -u WAYLAND_DISPLAY -u DISPLAY -u XDG_CURRENT_DESKTOP -u XAUTHORITY \
        WAYLAND_DISPLAY=wayland-1 XDG_CURRENT_DESKTOP=sway SSH_AUTH_SOCK="$gpg_sock" SYNC_GPG_REPLY="$reply" \
        HOME="$home" GNUPGHOME="$gnupg" XDG_STATE_HOME="$state" PATH="$bin:$PATH" XDG_SESSION_ID=2 \
        LOGIN_FILE="$root/no-pam-login" PAM_KEYRING_STATE="$root/no-pam-keyring" \
        SYNC_SUDO_LOG="$sudo_log" SYNC_LOGINCTL_LOG="$loginctl_log" SYNC_BUSCTL_LOG="$busctl_log" \
        SYNC_PKCHECK_LOG="$pkcheck_log" SYNC_GPGCONF_LOG="$gpgconf_log" SYNC_GPG_ALL_LOG="$gpg_all_log" \
        SYNC_GPG_UPDATE_LOG="$gpg_update_log" SYNC_SYSTEMCTL_LOG="$systemctl_log" SYNC_DBUS_LOG="$dbus_log" \
        SYNC_GPG_SOCK="$gpg_sock" SYNC_GPG_STATE="$gpg_state" SYNC_ACT_STATE="$act_state" \
        bash "$REPO_ROOT/install.sh" --verify-session --sync-env 2>&1
    )" || rc=$?
    if [[ $rc -ne 1 || "$(<"$gpg_update_log")" != "--no-autostart updatestartuptty /bye" || -s "$dbus_log" || -s "$sudo_log" ||
      "$(<"$gpg_all_log")" != $'--no-autostart GETINFO std_startup_env /bye\n--no-autostart updatestartuptty /bye\n--no-autostart GETINFO std_startup_env /bye' ||
      "$(<"$gpg_state")" != $'GPG_TTY=/dev/tty1\nWAYLAND_DISPLAY=wayland-0' ||
      $'\n'"$out"$'\n' != *$'\n'"sync failed: gpg_agent_display (gpg-connect-agent --no-autostart updatestartuptty /bye; exited 1)"$'\n'* ||
      "$out" == *"synced:"* ||
      "$out" != *"GPG agent display: fail (startup env has WAYLAND_DISPLAY=wayland-0, expected wayland-1) — fix: gpg-connect-agent updatestartuptty /bye (for a compositor without XDG autostart"* ||
      "$out" != *"Activation display: ok (systemd user environment has WAYLAND_DISPLAY=wayland-1)"* ||
      "$(wc -l <"$systemctl_log")" -ne 2 ||
      "$(wc -l <"$loginctl_log")" -ne 1 || "$(wc -l <"$busctl_log")" -ne 1 || "$(wc -l <"$pkcheck_log")" -ne 1 ||
      "$(tree_snapshot)" != "$before_tree" ]]; then
      echo "row (a4) gpg sync reply '$reply': rc=$rc gpg_upd=$(<"$gpg_update_log") gpg_all=$(<"$gpg_all_log") state=$(<"$gpg_state") out=$out"
      return 1
    fi
  done

  # (b) Missing activation WAYLAND_DISPLAY -> dbus stub logs --systemd WAYLAND_DISPLAY XDG_CURRENT_DESKTOP, recheck passes, exit 0.
  printf 'GPG_TTY=/dev/tty1\nWAYLAND_DISPLAY=wayland-1\n' >"$gpg_state"
  printf 'HOME=%s\n' "$home" >"$act_state"
  reset_sync_logs
  rc=0
  out="$(
    env -u SHELLOPTS -u SSH_CONNECTION -u SSH_TTY -u WAYLAND_DISPLAY -u DISPLAY -u XDG_CURRENT_DESKTOP -u XAUTHORITY \
      WAYLAND_DISPLAY=wayland-1 XDG_CURRENT_DESKTOP=sway SSH_AUTH_SOCK="$gpg_sock" \
      HOME="$home" GNUPGHOME="$gnupg" XDG_STATE_HOME="$state" PATH="$bin:$PATH" XDG_SESSION_ID=2 \
      LOGIN_FILE="$root/no-pam-login" PAM_KEYRING_STATE="$root/no-pam-keyring" \
      SYNC_SUDO_LOG="$sudo_log" SYNC_LOGINCTL_LOG="$loginctl_log" SYNC_BUSCTL_LOG="$busctl_log" \
      SYNC_PKCHECK_LOG="$pkcheck_log" SYNC_GPGCONF_LOG="$gpgconf_log" SYNC_GPG_ALL_LOG="$gpg_all_log" \
      SYNC_GPG_UPDATE_LOG="$gpg_update_log" SYNC_SYSTEMCTL_LOG="$systemctl_log" SYNC_DBUS_LOG="$dbus_log" \
      SYNC_GPG_SOCK="$gpg_sock" SYNC_GPG_STATE="$gpg_state" SYNC_ACT_STATE="$act_state" \
      bash "$REPO_ROOT/install.sh" --verify-session --sync-env 2>&1
  )" || rc=$?
  if [[ $rc -ne 0 || "$(<"$dbus_log")" != "--systemd WAYLAND_DISPLAY XDG_CURRENT_DESKTOP" ||
    -s "$gpg_update_log" || -s "$sudo_log" ||
    "$out" != *"synced: activation_display (dbus-update-activation-environment --systemd WAYLAND_DISPLAY XDG_CURRENT_DESKTOP)"* ||
    "$out" != *"Activation display: ok (systemd user environment has WAYLAND_DISPLAY=wayland-1)"* ||
    "$out" == *"synced: gpg_agent_display"* ||
    "$(wc -l <"$loginctl_log")" -ne 1 || "$(wc -l <"$busctl_log")" -ne 1 || "$(wc -l <"$pkcheck_log")" -ne 1 ]]; then
    echo "row (b) missing activation Wayland failed: rc=$rc dbus=$(<"$dbus_log") gpg_upd=$(<"$gpg_update_log") out=$out"
    return 1
  fi

  # (b2) Empty variables in the current environment are skipped instead of pushed empty (Wayland and X11).
  printf 'GPG_TTY=/dev/tty1\nWAYLAND_DISPLAY=wayland-1\n' >"$gpg_state"
  printf 'HOME=%s\n' "$home" >"$act_state"
  reset_sync_logs
  rc=0
  out="$(
    env -u SHELLOPTS -u SSH_CONNECTION -u SSH_TTY -u WAYLAND_DISPLAY -u DISPLAY -u XDG_CURRENT_DESKTOP -u XAUTHORITY \
      WAYLAND_DISPLAY=wayland-1 XDG_CURRENT_DESKTOP= SSH_AUTH_SOCK="$gpg_sock" \
      HOME="$home" GNUPGHOME="$gnupg" XDG_STATE_HOME="$state" PATH="$bin:$PATH" XDG_SESSION_ID=2 \
      LOGIN_FILE="$root/no-pam-login" PAM_KEYRING_STATE="$root/no-pam-keyring" \
      SYNC_SUDO_LOG="$sudo_log" SYNC_LOGINCTL_LOG="$loginctl_log" SYNC_BUSCTL_LOG="$busctl_log" \
      SYNC_PKCHECK_LOG="$pkcheck_log" SYNC_GPGCONF_LOG="$gpgconf_log" SYNC_GPG_ALL_LOG="$gpg_all_log" \
      SYNC_GPG_UPDATE_LOG="$gpg_update_log" SYNC_SYSTEMCTL_LOG="$systemctl_log" SYNC_DBUS_LOG="$dbus_log" \
      SYNC_GPG_SOCK="$gpg_sock" SYNC_GPG_STATE="$gpg_state" SYNC_ACT_STATE="$act_state" \
      bash "$REPO_ROOT/install.sh" --verify-session --sync-env 2>&1
  )" || rc=$?
  if [[ $rc -ne 0 || "$(<"$dbus_log")" != "--systemd WAYLAND_DISPLAY" ||
    "$out" != *"synced: activation_display (dbus-update-activation-environment --systemd WAYLAND_DISPLAY)"* ]]; then
    echo "row (b2) empty XDG_CURRENT_DESKTOP skip failed: rc=$rc dbus=$(<"$dbus_log") out=$out"
    return 1
  fi

  local x11_state="$root/x11-state"
  mkdir -p "$x11_state/lightxdm"
  printf 'de=xfce\nno_packages=0\n' >"$x11_state/lightxdm/install-choices"
  printf 'GPG_TTY=/dev/tty1\nDISPLAY=:0\n' >"$gpg_state"
  printf 'HOME=%s\n' "$home" >"$act_state"
  reset_sync_logs
  rc=0
  out="$(
    env -u SHELLOPTS -u SSH_CONNECTION -u SSH_TTY -u WAYLAND_DISPLAY -u DISPLAY -u XDG_CURRENT_DESKTOP -u XAUTHORITY \
      DISPLAY=:0 XAUTHORITY= SSH_AUTH_SOCK="$gpg_sock" \
      HOME="$home" GNUPGHOME="$gnupg" XDG_STATE_HOME="$x11_state" PATH="$bin:$PATH" XDG_SESSION_ID=5 \
      LOGIN_FILE="$root/no-pam-login" PAM_KEYRING_STATE="$root/no-pam-keyring" \
      SYNC_LOGINCTL_OUTPUT=$'TTY=tty1\nType=x11\nClass=user' \
      SYNC_SUDO_LOG="$sudo_log" SYNC_LOGINCTL_LOG="$loginctl_log" SYNC_BUSCTL_LOG="$busctl_log" \
      SYNC_PKCHECK_LOG="$pkcheck_log" SYNC_GPGCONF_LOG="$gpgconf_log" SYNC_GPG_ALL_LOG="$gpg_all_log" \
      SYNC_GPG_UPDATE_LOG="$gpg_update_log" SYNC_SYSTEMCTL_LOG="$systemctl_log" SYNC_DBUS_LOG="$dbus_log" \
      SYNC_GPG_SOCK="$gpg_sock" SYNC_GPG_STATE="$gpg_state" SYNC_ACT_STATE="$act_state" \
      bash "$REPO_ROOT/install.sh" --verify-session --sync-env 2>&1
  )" || rc=$?
  if [[ $rc -ne 0 || "$(<"$dbus_log")" != "--systemd DISPLAY" ]]; then
    echo "row (b2) empty XAUTHORITY skip failed: rc=$rc dbus=$(<"$dbus_log") out=$out"
    return 1
  fi

  printf 'HOME=%s\n' "$home" >"$act_state"
  reset_sync_logs
  rc=0
  out="$(
    env -u SHELLOPTS -u SSH_CONNECTION -u SSH_TTY -u WAYLAND_DISPLAY -u DISPLAY -u XDG_CURRENT_DESKTOP -u XAUTHORITY \
      DISPLAY=:0 XAUTHORITY="$stub_state/Xauthority" SSH_AUTH_SOCK="$gpg_sock" \
      HOME="$home" GNUPGHOME="$gnupg" XDG_STATE_HOME="$x11_state" PATH="$bin:$PATH" XDG_SESSION_ID=5 \
      LOGIN_FILE="$root/no-pam-login" PAM_KEYRING_STATE="$root/no-pam-keyring" \
      SYNC_LOGINCTL_OUTPUT=$'TTY=tty1\nType=x11\nClass=user' \
      SYNC_SUDO_LOG="$sudo_log" SYNC_LOGINCTL_LOG="$loginctl_log" SYNC_BUSCTL_LOG="$busctl_log" \
      SYNC_PKCHECK_LOG="$pkcheck_log" SYNC_GPGCONF_LOG="$gpgconf_log" SYNC_GPG_ALL_LOG="$gpg_all_log" \
      SYNC_GPG_UPDATE_LOG="$gpg_update_log" SYNC_SYSTEMCTL_LOG="$systemctl_log" SYNC_DBUS_LOG="$dbus_log" \
      SYNC_GPG_SOCK="$gpg_sock" SYNC_GPG_STATE="$gpg_state" SYNC_ACT_STATE="$act_state" \
      bash "$REPO_ROOT/install.sh" --verify-session --sync-env 2>&1
  )" || rc=$?
  if [[ $rc -ne 0 || "$(<"$dbus_log")" != "--systemd DISPLAY XAUTHORITY" ]]; then
    echo "row (b2) X11 DISPLAY+XAUTHORITY failed: rc=$rc dbus=$(<"$dbus_log") out=$out"
    return 1
  fi

  # (b3) If dbus-update-activation-environment exits non-zero, print sync failed, recheck still fails with persistent-startup hint, and exit 1.
  printf 'GPG_TTY=/dev/tty1\nWAYLAND_DISPLAY=wayland-1\n' >"$gpg_state"
  printf 'HOME=%s\n' "$home" >"$act_state"
  reset_sync_logs
  rc=0
  out="$(
    env -u SHELLOPTS -u SSH_CONNECTION -u SSH_TTY -u WAYLAND_DISPLAY -u DISPLAY -u XDG_CURRENT_DESKTOP -u XAUTHORITY \
      WAYLAND_DISPLAY=wayland-1 XDG_CURRENT_DESKTOP=sway SSH_AUTH_SOCK="$gpg_sock" SYNC_DBUS_FAIL=1 \
      HOME="$home" GNUPGHOME="$gnupg" XDG_STATE_HOME="$state" PATH="$bin:$PATH" XDG_SESSION_ID=2 \
      LOGIN_FILE="$root/no-pam-login" PAM_KEYRING_STATE="$root/no-pam-keyring" \
      SYNC_SUDO_LOG="$sudo_log" SYNC_LOGINCTL_LOG="$loginctl_log" SYNC_BUSCTL_LOG="$busctl_log" \
      SYNC_PKCHECK_LOG="$pkcheck_log" SYNC_GPGCONF_LOG="$gpgconf_log" SYNC_GPG_ALL_LOG="$gpg_all_log" \
      SYNC_GPG_UPDATE_LOG="$gpg_update_log" SYNC_SYSTEMCTL_LOG="$systemctl_log" SYNC_DBUS_LOG="$dbus_log" \
      SYNC_GPG_SOCK="$gpg_sock" SYNC_GPG_STATE="$gpg_state" SYNC_ACT_STATE="$act_state" \
      bash "$REPO_ROOT/install.sh" --verify-session --sync-env 2>&1
  )" || rc=$?
  if [[ $rc -ne 1 || "$(<"$dbus_log")" != "--systemd WAYLAND_DISPLAY XDG_CURRENT_DESKTOP" ||
    -s "$gpg_update_log" || -s "$sudo_log" || "$(<"$act_state")" != "HOME=$home" ||
    $'\n'"$out"$'\n' != *$'\n'"sync failed: activation_display (dbus-update-activation-environment --systemd WAYLAND_DISPLAY XDG_CURRENT_DESKTOP; exited 4)"$'\n'* ||
    "$out" == *"synced:"* ||
    "$out" != *"Activation display: fail (systemd user environment is missing WAYLAND_DISPLAY (expected wayland-1)) — fix: dbus-update-activation-environment --systemd WAYLAND_DISPLAY XDG_CURRENT_DESKTOP (run from the compositor's own startup"* ||
    "$out" != *"GPG agent display: ok (startup env has WAYLAND_DISPLAY=wayland-1)"* ||
    "$(wc -l <"$gpg_all_log")" -ne 2 || "$(wc -l <"$systemctl_log")" -ne 2 ||
    "$(wc -l <"$loginctl_log")" -ne 1 || "$(wc -l <"$busctl_log")" -ne 1 || "$(wc -l <"$pkcheck_log")" -ne 1 ||
    "$(tree_snapshot)" != "$before_tree" ]]; then
    echo "row (b3) failed activation sync: rc=$rc dbus=$(<"$dbus_log") gpg_upd=$(<"$gpg_update_log") out=$out"
    return 1
  fi

  # (c) Both checks ok -> no updatestartuptty or dbus-update-activation-environment call, exit 0.
  printf 'GPG_TTY=/dev/tty1\nWAYLAND_DISPLAY=wayland-1\n' >"$gpg_state"
  printf 'HOME=%s\nWAYLAND_DISPLAY=wayland-1\n' "$home" >"$act_state"
  reset_sync_logs
  rc=0
  out="$(
    env -u SHELLOPTS -u SSH_CONNECTION -u SSH_TTY -u WAYLAND_DISPLAY -u DISPLAY -u XDG_CURRENT_DESKTOP -u XAUTHORITY \
      WAYLAND_DISPLAY=wayland-1 XDG_CURRENT_DESKTOP=sway SSH_AUTH_SOCK="$gpg_sock" \
      HOME="$home" GNUPGHOME="$gnupg" XDG_STATE_HOME="$state" PATH="$bin:$PATH" XDG_SESSION_ID=2 \
      LOGIN_FILE="$root/no-pam-login" PAM_KEYRING_STATE="$root/no-pam-keyring" \
      SYNC_SUDO_LOG="$sudo_log" SYNC_LOGINCTL_LOG="$loginctl_log" SYNC_BUSCTL_LOG="$busctl_log" \
      SYNC_PKCHECK_LOG="$pkcheck_log" SYNC_GPGCONF_LOG="$gpgconf_log" SYNC_GPG_ALL_LOG="$gpg_all_log" \
      SYNC_GPG_UPDATE_LOG="$gpg_update_log" SYNC_SYSTEMCTL_LOG="$systemctl_log" SYNC_DBUS_LOG="$dbus_log" \
      SYNC_GPG_SOCK="$gpg_sock" SYNC_GPG_STATE="$gpg_state" SYNC_ACT_STATE="$act_state" \
      bash "$REPO_ROOT/install.sh" --verify-session --sync-env 2>&1
  )" || rc=$?
  if [[ $rc -ne 0 || -s "$gpg_update_log" || -s "$dbus_log" || -s "$sudo_log" ||
    "$out" == *"synced:"* || "$out" == *"would run:"* ||
    "$out" != *"GPG agent display: ok (startup env has WAYLAND_DISPLAY=wayland-1)"* ||
    "$out" != *"Activation display: ok (systemd user environment has WAYLAND_DISPLAY=wayland-1)"* ]]; then
    echo "row (c) both ok failed: rc=$rc gpg_upd=$(<"$gpg_update_log") dbus=$(<"$dbus_log") out=$out"
    return 1
  fi

  # (c2) DISPLAY differs only by the default screen number -> nothing to repair, exit 0.
  printf 'GPG_TTY=/dev/tty1\nDISPLAY=:0.0\n' >"$gpg_state"
  printf 'HOME=%s\nDISPLAY=:0.0\n' "$home" >"$act_state"
  reset_sync_logs
  rc=0
  out="$(
    env -u SHELLOPTS -u SSH_CONNECTION -u SSH_TTY -u WAYLAND_DISPLAY -u DISPLAY -u XDG_CURRENT_DESKTOP -u XAUTHORITY \
      DISPLAY=:0 SSH_AUTH_SOCK="$gpg_sock" \
      HOME="$home" GNUPGHOME="$gnupg" XDG_STATE_HOME="$x11_state" PATH="$bin:$PATH" XDG_SESSION_ID=5 \
      LOGIN_FILE="$root/no-pam-login" PAM_KEYRING_STATE="$root/no-pam-keyring" \
      SYNC_LOGINCTL_OUTPUT=$'TTY=tty1\nType=x11\nClass=user' \
      SYNC_SUDO_LOG="$sudo_log" SYNC_LOGINCTL_LOG="$loginctl_log" SYNC_BUSCTL_LOG="$busctl_log" \
      SYNC_PKCHECK_LOG="$pkcheck_log" SYNC_GPGCONF_LOG="$gpgconf_log" SYNC_GPG_ALL_LOG="$gpg_all_log" \
      SYNC_GPG_UPDATE_LOG="$gpg_update_log" SYNC_SYSTEMCTL_LOG="$systemctl_log" SYNC_DBUS_LOG="$dbus_log" \
      SYNC_GPG_SOCK="$gpg_sock" SYNC_GPG_STATE="$gpg_state" SYNC_ACT_STATE="$act_state" \
      bash "$REPO_ROOT/install.sh" --verify-session --sync-env 2>&1
  )" || rc=$?
  if [[ $rc -ne 0 || -s "$gpg_update_log" || -s "$dbus_log" || -s "$sudo_log" || "$out" == *"synced:"* ||
    "$out" != *"GPG agent display: ok (startup env has DISPLAY=:0.0)"* ||
    "$out" != *"Activation display: ok (systemd user environment has DISPLAY=:0.0)"* ]]; then
    echo "row (c2) default screen number: rc=$rc gpg_upd=$(<"$gpg_update_log") dbus=$(<"$dbus_log") out=$out"
    return 1
  fi

  # (d) --dry-run -> prints would run lines for both failing checks, calls no sync stubs, keeps persistent-startup hints.
  printf 'GPG_TTY=/dev/tty1\nWAYLAND_DISPLAY=wayland-0\n' >"$gpg_state"
  printf 'HOME=%s\n' "$home" >"$act_state"
  reset_sync_logs
  rc=0
  out="$(
    env -u SHELLOPTS -u SSH_CONNECTION -u SSH_TTY -u WAYLAND_DISPLAY -u DISPLAY -u XDG_CURRENT_DESKTOP -u XAUTHORITY \
      WAYLAND_DISPLAY=wayland-1 XDG_CURRENT_DESKTOP=sway SSH_AUTH_SOCK="$gpg_sock" \
      HOME="$home" GNUPGHOME="$gnupg" XDG_STATE_HOME="$state" PATH="$bin:$PATH" XDG_SESSION_ID=2 \
      LOGIN_FILE="$root/no-pam-login" PAM_KEYRING_STATE="$root/no-pam-keyring" \
      SYNC_SUDO_LOG="$sudo_log" SYNC_LOGINCTL_LOG="$loginctl_log" SYNC_BUSCTL_LOG="$busctl_log" \
      SYNC_PKCHECK_LOG="$pkcheck_log" SYNC_GPGCONF_LOG="$gpgconf_log" SYNC_GPG_ALL_LOG="$gpg_all_log" \
      SYNC_GPG_UPDATE_LOG="$gpg_update_log" SYNC_SYSTEMCTL_LOG="$systemctl_log" SYNC_DBUS_LOG="$dbus_log" \
      SYNC_GPG_SOCK="$gpg_sock" SYNC_GPG_STATE="$gpg_state" SYNC_ACT_STATE="$act_state" \
      bash "$REPO_ROOT/install.sh" --verify-session --sync-env --dry-run 2>&1
  )" || rc=$?
  if [[ $rc -ne 1 || -s "$gpg_update_log" || -s "$dbus_log" || -s "$sudo_log" ||
    "$out" != *"would run: gpg-connect-agent --no-autostart updatestartuptty /bye"* ||
    "$out" != *"would run: dbus-update-activation-environment --systemd WAYLAND_DISPLAY XDG_CURRENT_DESKTOP"* ||
    "$out" == *"synced:"* ||
    "$out" != *"— fix: gpg-connect-agent updatestartuptty /bye (for a compositor without XDG autostart"* ||
    "$out" != *"run from the compositor's own startup"* ]]; then
    echo "row (d) dry-run failed: rc=$rc gpg_upd=$(<"$gpg_update_log") dbus=$(<"$dbus_log") out=$out"
    return 1
  fi

  # (e) dbus-update-activation-environment missing -> keeps Activation display fail with a note and persistent hint, exit 1.
  printf 'GPG_TTY=/dev/tty1\nWAYLAND_DISPLAY=wayland-1\n' >"$gpg_state"
  printf 'HOME=%s\n' "$home" >"$act_state"
  reset_sync_logs
  rc=0
  out="$(
    env -u SHELLOPTS -u SSH_CONNECTION -u SSH_TTY -u WAYLAND_DISPLAY -u DISPLAY -u XDG_CURRENT_DESKTOP -u XAUTHORITY \
      WAYLAND_DISPLAY=wayland-1 XDG_CURRENT_DESKTOP=sway SSH_AUTH_SOCK="$gpg_sock" \
      HOME="$home" GNUPGHOME="$gnupg" XDG_STATE_HOME="$state" PATH="$nodbus_bin" XDG_SESSION_ID=2 \
      LOGIN_FILE="$root/no-pam-login" PAM_KEYRING_STATE="$root/no-pam-keyring" \
      SYNC_SUDO_LOG="$sudo_log" SYNC_LOGINCTL_LOG="$loginctl_log" SYNC_BUSCTL_LOG="$busctl_log" \
      SYNC_PKCHECK_LOG="$pkcheck_log" SYNC_GPGCONF_LOG="$gpgconf_log" SYNC_GPG_ALL_LOG="$gpg_all_log" \
      SYNC_GPG_UPDATE_LOG="$gpg_update_log" SYNC_SYSTEMCTL_LOG="$systemctl_log" SYNC_DBUS_LOG="$dbus_log" \
      SYNC_GPG_SOCK="$gpg_sock" SYNC_GPG_STATE="$gpg_state" SYNC_ACT_STATE="$act_state" \
      bash "$REPO_ROOT/install.sh" --verify-session --sync-env 2>&1
  )" || rc=$?
  if [[ $rc -ne 1 || -s "$gpg_update_log" || -s "$dbus_log" || -s "$sudo_log" ||
    "$out" != *"Activation display: fail ("* ||
    "$out" != *"dbus-update-activation-environment not found"* ||
    "$out" != *"run from the compositor's own startup"* ||
    "$out" == *"synced: activation_display"* ]]; then
    echo "row (e) missing dbus binary failed: rc=$rc out=$out"
    return 1
  fi

  after_tree="$(tree_snapshot)"
  if [[ "$after_tree" != "$before_tree" ]]; then
    echo "sync-env modified files under home/gnupg/state: before=[$before_tree] after=[$after_tree]"
    return 1
  fi
)
if vs_sync_out="$(verify_session_sync_env_case 2>&1)"; then
  pass "--verify-session --sync-env runs failing gpg-agent and activation fixes, skips empty vars, repairs nothing for a default screen number, honors --dry-run, and refuses SSH, --json, bare --sync-env, and root"
else
  fail "--verify-session --sync-env: $vs_sync_out"
fi
rm -rf "$TMP_DIR/verify_session_sync_env"
