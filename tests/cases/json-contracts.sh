#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2025-2026 Eser KUBALI
# SPDX-License-Identifier: GPL-3.0-or-later
# Cross-mode --json contract: parse, exit code and exact top-level keys for the eight JSON surfaces (sourced right after diagnostics-cases.sh).
# shellcheck shell=bash source-path=SCRIPTDIR/../..
# shellcheck disable=SC2034,SC2154

# The exact top-level keys of each --json surface, by its "mode" value.
json_contract_keys=(
  "status|mode install_choices session_template tty1 shell_hook dotfiles pam getty_tty1_state disabled_display_managers autologin disk_password gpg_setup machine_owner"
  "preflight|mode ready status blockers warnings detected_desktops detected_custom_sessions enabled_display_managers display_manager_autologin display_manager_session next_step summary checks"
  "doctor|mode healthy status issues warnings de summary checks"
  "list-sessions|mode count ready_count directories sessions warnings"
  "check-keyring|mode backend collection state unlocked locked reason bus_exit_code"
  "verify-session|mode ok status failures de session_id session_id_source session keyring checks"
  "autologin-status|mode state user file preset_user override_dir login_file keyring_configured dropin_files warnings notes"
  "uninstall-dry-run|mode keyring_only machine_owner_uid target_home login_file needs_root pam gnome_session_type pam_keyring_state pam_login_base_state polkit autologin display_managers dotfiles shell_hooks state_files actions warnings notes"
)

# json_contract_check <label> <want-mode> <want-rc> <rc> <out-file> <err-file>: stdout is one JSON object whose
# "mode" is <want-mode> and whose top-level keys are exactly the <label> entry of json_contract_keys, every --doctor
# and --preflight check status is a known one, the run exited <want-rc>, and stderr is empty.
json_contract_check() {
  local label="$1" want_mode="$2" want_rc="$3" rc="$4" out="$5" err="$6" entry keys=""
  for entry in "${json_contract_keys[@]}"; do
    [[ "${entry%%|*}" != "$label" ]] || keys="${entry#*|}"
  done
  JC_LABEL="$label" JC_MODE="$want_mode" JC_KEYS="$keys" PYTHONDONTWRITEBYTECODE=1 python3 -B - "$out" <<'PY' || return 1
import json
import os
import sys

with open(sys.argv[1], encoding="utf-8") as f:
    d = json.load(f)
assert isinstance(d, dict), f"not a JSON object: {d!r}"
assert d.get("mode") == os.environ["JC_MODE"], f"mode {d.get('mode')!r}, want {os.environ['JC_MODE']!r}"
want = set(os.environ["JC_KEYS"].split())
assert set(d) == want, f"extra keys {sorted(set(d) - want)}, missing keys {sorted(want - set(d))}"
label = os.environ["JC_LABEL"]
if label in ("doctor", "preflight"):
    known = {"ok", "info", "warn", "fail", "skipped"} | ({"unknown"} if label == "preflight" else set())
    bad = [c for c in d["checks"] if c.get("status") not in known]
    assert not bad, f"unknown check statuses: {bad}"
PY
  if [[ "$rc" != "$want_rc" ]]; then
    echo "exit code $rc, want $want_rc"
    return 1
  fi
  if [[ -s "$err" ]]; then
    echo "stderr: $(cat -- "$err")"
    return 1
  fi
}

# json_contract_run <mode> <state> <want-rc> <command...>: run the command into <state>.out and <state>.err in the
# mode's case directory, fail when it reached sudo or a suite stub, then check its output.
json_contract_run() {
  local mode="$1" state="$2" want_rc="$3" root="$TMP_DIR/json_contracts/$1" rc=0
  shift 3
  : >"$STUB_LOG"
  "$@" </dev/null >"$root/$state.out" 2>"$root/$state.err" || rc=$?
  if [[ -s "$STUB_LOG" || -s "$root/sudo.log" ]]; then
    echo "$state: reached sudo or a stub: stubs=[$(cat -- "$STUB_LOG")] sudo=[$(cat -- "$root/sudo.log" 2>/dev/null || true)]"
    return 1
  fi
  json_contract_check "$mode" "$mode" "$want_rc" "$rc" "$root/$state.out" "$root/$state.err" 2>&1 |
    sed "s/^/$state: /"
  [[ ${PIPESTATUS[0]} -eq 0 ]] || {
    echo "$state: out=[$(cat -- "$root/$state.out")]"
    return 1
  }
}

# json_contract_case <mode>: run the mode's --json surface in a clean and a degraded state.
json_contract_case() (
  local mode="$1" root="$TMP_DIR/json_contracts/$1"
  local -a jc_env
  rm -rf -- "$root"
  mkdir -p "$root/home/.local/state/lightxdm" "$root/etc/pam.d" "$root/etc/lightxdm" "$root/etc/systemd/system" "$root/bin"
  jc_env=(
    HOME="$root/home"
    XDG_STATE_HOME="$root/home/.local/state"
    XDG_DATA_HOME="$root/home/.local/share"
    LOGIN_FILE="$root/etc/pam.d/login"
    GNOME_SESSION_TYPE_DEST="$root/etc/lightxdm/gnome-session-type.conf"
    PAM_KEYRING_STATE="$root/etc/lightxdm/pam-keyring"
    PAM_LOGIN_BASE_STATE="$root/etc/lightxdm/pam-login-base"
    DM_STATE_FILE="$root/etc/lightxdm/disabled-display-managers"
    DISPLAY_MANAGER_LINK="$root/etc/systemd/system/display-manager.service"
    AUTOLOGIN_DROPIN_DIR="$root/etc/getty@tty1.service.d"
    OVERRIDE_DIR="$root/etc/getty@tty1.service.d"
    POLKIT_RULE="$root/etc/49-nopasswd.rules"
  )
  case "$mode" in
    status | doctor)
      # The doctor fixture, built in this case directory.
      doctor_dir="$root" doctor_home="$root/home" doctor_state="$root/state" doctor_etc="$root/etc"
      reset_doctor_gnome_fixture
      export OVERRIDE_DIR="$root/etc/getty@tty1.service.d" POLKIT_RULE="$root/etc/49-nopasswd.rules"
      DOCTOR_DM_STATE_FILE="$root/etc/lightxdm/disabled-display-managers"
      if [[ "$mode" == status ]]; then
        json_contract_run status clean 0 run_doctor_cmd --status --json || return 1
        ln -s "$root/missing-dm-state" "$root/dm-state-link"
        DOCTOR_DM_STATE_FILE="$root/dm-state-link"
        json_contract_run status symlinked-dm-state 0 run_doctor_cmd --status --json || return 1
      else
        json_contract_run doctor clean 0 run_doctor_cmd --doctor --json || return 1
        doctor_home="$root/fresh-home" doctor_state="$root/fresh-state"
        mkdir -p "$doctor_home" "$doctor_state"
        json_contract_run doctor fresh-uninstalled 1 run_doctor_cmd --doctor --json || return 1
      fi
      ;;
    preflight)
      # The preflight cases have changed the shared fixture directory by now: rebuild its stubs and point every path
      # the clean state reads at this case directory (env -i drops every other PREFLIGHT_* variable).
      init_preflight_fixture
      mkdir -p "$root/pacman_db/sync" "$root/session_root/usr/share/xsessions" "$root/session_root/usr/share/wayland-sessions"
      : >"$root/pacman_db/sync/core.db"
      write_stock_login "$root/etc/pam.d/login"
      preflight_env+=("${jc_env[@]}" SESSION_ROOT="$root/session_root" PACMAN_DB_DIR="$root/pacman_db")
      json_contract_run preflight clean 0 env -i USER=testuser PATH="$preflight_bin" \
        PREFLIGHT_SHELL=/usr/bin/zsh PREFLIGHT_PKG=xfce4-session PREFLIGHT_DM=lightdm.service PREFLIGHT_GETTY=static \
        "${preflight_env[@]}" "$preflight_bash" "$REPO_ROOT/install.sh" --preflight --json || return 1
      json_contract_run preflight masked-getty 1 env -i USER=testuser PATH="$preflight_bin" \
        PREFLIGHT_SHELL=/usr/bin/zsh PREFLIGHT_PKG=xfce4-session PREFLIGHT_DM=lightdm.service PREFLIGHT_GETTY=masked \
        "${preflight_env[@]}" "$preflight_bash" "$REPO_ROOT/install.sh" --preflight --json || return 1
      ;;
    list-sessions)
      mkdir -p "$root/session_root/usr/share/wayland-sessions"
      printf '[Desktop Entry]\nName=JSON Contract\nExec=bash\nType=Application\n' \
        >"$root/session_root/usr/share/wayland-sessions/json-contract.desktop"
      json_contract_run list-sessions ready 0 env -u XSESSIONS_DIR -u WAYLAND_SESSIONS_DIR -u USER_XSESSIONS_DIR \
        -u USER_WAYLAND_SESSIONS_DIR "${jc_env[@]}" SESSION_ROOT="$root/session_root" \
        bash "$REPO_ROOT/install.sh" --list-sessions --json || return 1
      printf '[Desktop Entry]\nName=JSON Contract\nExec=lightxdm-json-contract-missing\nType=Application\n' \
        >"$root/session_root/usr/share/wayland-sessions/json-contract.desktop"
      json_contract_run list-sessions missing-exec 0 env -u XSESSIONS_DIR -u WAYLAND_SESSIONS_DIR -u USER_XSESSIONS_DIR \
        -u USER_WAYLAND_SESSIONS_DIR "${jc_env[@]}" SESSION_ROOT="$root/session_root" \
        bash "$REPO_ROOT/install.sh" --list-sessions --json || return 1
      ;;
    check-keyring)
      json_contract_run check-keyring unlocked 0 env -u SHELLOPTS "${jc_env[@]}" PATH="$ck_dir/bin:$PATH" \
        KEYRING_CHECK_LOG="$root/busctl.log" KEYRING_CHECK_RESULT=unlocked \
        bash "$REPO_ROOT/install.sh" --check-keyring gnome --json || return 1
      json_contract_run check-keyring locked 1 env -u SHELLOPTS "${jc_env[@]}" PATH="$ck_dir/bin:$PATH" \
        KEYRING_CHECK_LOG="$root/busctl.log" KEYRING_CHECK_RESULT=locked \
        bash "$REPO_ROOT/install.sh" --check-keyring gnome --json || return 1
      ;;
    verify-session)
      # As the "--verify-session --json reports skipped keyring when PAM keyring unlock is not configured" row runs it.
      printf 'de=plasma\nno_packages=0\nno_keyring=0\n' >"$root/home/.local/state/lightxdm/install-choices"
      printf 'auth required pam_unix.so\nsession required pam_unix.so\n' >"$root/etc/pam.d/login"
      json_contract_run verify-session tty1 0 env -u SHELLOPTS -u WAYLAND_DISPLAY -u DISPLAY SSH_AUTH_SOCK= \
        "${jc_env[@]}" PATH="$vs_dir/bin:$ck_dir/bin:$PATH" XDG_SESSION_ID=2 \
        LOGINCTL_LOG="$root/loginctl.log" LOGINCTL_OUTPUT=$'TTY=tty1\nType=wayland\nClass=user' \
        KEYRING_CHECK_LOG="$root/busctl.log" KEYRING_CHECK_RESULT=locked \
        bash "$REPO_ROOT/install.sh" --verify-session --json || return 1
      json_contract_run verify-session tty2 1 env -u SHELLOPTS -u WAYLAND_DISPLAY -u DISPLAY SSH_AUTH_SOCK= \
        "${jc_env[@]}" PATH="$vs_dir/bin:$ck_dir/bin:$PATH" XDG_SESSION_ID=2 \
        LOGINCTL_LOG="$root/loginctl.log" LOGINCTL_OUTPUT=$'TTY=tty2\nType=wayland\nClass=user' \
        KEYRING_CHECK_LOG="$root/busctl.log" KEYRING_CHECK_RESULT=locked \
        bash "$REPO_ROOT/install.sh" --verify-session --json || return 1
      ;;
    autologin-status)
      # Any account is a valid login account: never ask the host's passwd database.
      cat >"$root/bin/getent" <<'EOF'
#!/usr/bin/env bash
[[ "${1:-}" == passwd ]] || exit 2
printf '%s:x:1000:1000::/home/%s:/bin/bash\n' "$2" "$2"
EOF
      chmod +x "$root/bin/getent"
      printf '# PAM login\n' >"$root/etc/pam.d/login"
      mkdir -p "$root/etc/getty@tty1.service.d"
      json_contract_run autologin-status empty 0 env "${jc_env[@]}" PATH="$root/bin:$PATH" \
        bash "$REPO_ROOT/enable-autologin.sh" --status --json || return 1
      printf '[Service]\n  ExecStart = /usr/bin/agetty --autologin foreignuser tty1\n' \
        >"$root/etc/getty@tty1.service.d/00-foreign.conf"
      json_contract_run autologin-status foreign-dropin 0 env "${jc_env[@]}" PATH="$root/bin:$PATH" \
        bash "$REPO_ROOT/enable-autologin.sh" --status --json || return 1
      ;;
    uninstall-dry-run)
      json_contract_run uninstall-dry-run clean 0 env -u TARGET_HOME -u SUDO_USER "${jc_env[@]}" \
        DOCTOR_SUDO_LOG="$root/sudo.log" PATH="$doctor_bin:$PATH" bash "$REPO_ROOT/uninstall.sh" --dry-run --json || return 1
      mkdir -p "$root/etc/lightxdm/disabled-display-managers"
      json_contract_run uninstall-dry-run dm-state-directory 0 env -u TARGET_HOME -u SUDO_USER "${jc_env[@]}" \
        DOCTOR_SUDO_LOG="$root/sudo.log" PATH="$doctor_bin:$PATH" bash "$REPO_ROOT/uninstall.sh" --dry-run --json || return 1
      ;;
  esac
)

for json_contract_entry in "${json_contract_keys[@]}"; do
  json_contract_mode="${json_contract_entry%%|*}"
  case "$json_contract_mode" in
    check-keyring) json_contract_cmd="install.sh --check-keyring gnome --json" ;;
    autologin-status) json_contract_cmd="enable-autologin.sh --status --json" ;;
    uninstall-dry-run) json_contract_cmd="uninstall.sh --dry-run --json" ;;
    *) json_contract_cmd="install.sh --$json_contract_mode --json" ;;
  esac
  json_contract_row="JSON contract: $json_contract_cmd (clean and degraded states)"
  if [[ $EUID -eq 0 && ( "$json_contract_mode" == check-keyring || "$json_contract_mode" == verify-session ) ]]; then
    skip "$json_contract_row (requires a non-root user)"
  elif json_contract_out="$(json_contract_case "$json_contract_mode" 2>&1)"; then
    pass "$json_contract_row"
  else
    fail "$json_contract_row: $json_contract_out"
  fi
done
rm -rf -- "$TMP_DIR/json_contracts"
