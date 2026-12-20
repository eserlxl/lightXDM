#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2025-2026 Eser KUBALI
# SPDX-License-Identifier: GPL-3.0-or-later
# Preflight, doctor, and recovery checks for the system and the user's session.
# shellcheck shell=bash source-path=SCRIPTDIR/../..
# shellcheck disable=SC2030,SC2031,SC2034,SC2153,SC2154

# Keep the ownership preview and unit lookups on fixture paths even under env -i.
# The minimal onboarding PATH cannot run the Bash stat stub for an existing owner directory.
# These keys belong with the diagnostics preflight cases and move with them, never into init_preflight_fixture.
preflight_env+=(
  MACHINE_OWNER_FILE="$preflight_dir/missing-owner/owner-uid" SYSTEMD_UNIT_DIRS="$SYSTEMD_UNIT_DIRS"
  PAM_LOGIN_BASE_STATE="$preflight_dir/pam-login-base" GNOME_SESSION_TYPE_DEST="$preflight_dir/gnome-session-type.conf"
  POLKIT_RULE="$preflight_dir/polkit.rules"
)

# --preflight blocks on a home symlink that root alone does not control, and through one it does reports what it
# reports for the real directory. The seam makes $preflight_dir stand in for / and its owner for root.
pf_link_report=""
ln -s "$preflight_home" "$preflight_dir/home_link"
chmod 755 "$preflight_dir"
pf_link_real="$(readlink -f "$preflight_home")"
pf_link_top="$(readlink -f "$preflight_dir")"
run_pf_link() {
  env -i HOME="$1" USER=testuser PATH="$preflight_bin" LIGHTXDM_TRUSTED_ROOT="$preflight_dir" \
    PREFLIGHT_SHELL=/usr/bin/zsh PREFLIGHT_PKG=xfce4-session PREFLIGHT_DM=lightdm.service \
    "${preflight_env[@]}" "$preflight_bash" "$REPO_ROOT/install.sh" "${@:2}" 2>&1
}
chmod g+w "$preflight_dir"
pf_link_rc=0
pf_link_out="$(run_pf_link "$preflight_dir/home_link" --preflight)" || pf_link_rc=$?
pf_link_js_rc=0
pf_link_js="$(run_pf_link "$preflight_dir/home_link" --preflight --json)" || pf_link_js_rc=$?
chmod g-w "$preflight_dir"
if [[ $pf_link_rc -ne 1 || $pf_link_js_rc -ne 1 || "$pf_link_out" != *"Preflight: FAIL (1 blocker(s)"* ||
  "$pf_link_out" != *"Home directory: FAIL ($preflight_dir/home_link is a symlink to $pf_link_real, and $pf_link_top is writable by group or others;"* ]] ||
  ! JSON_OUT="$pf_link_js" PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
d = json.loads(os.environ["JSON_OUT"])
assert d["ready"] is False, d
assert [c["status"] for c in d["checks"] if c["name"] == "Home directory"] == ["fail"], d["checks"]
PY
then
  pf_link_report+=" [untrusted rc=$pf_link_rc/$pf_link_js_rc out=$pf_link_out json=$pf_link_js]"
fi
for pf_link_args in "--preflight" "--preflight --json"; do
  # shellcheck disable=SC2086 # intentional word splitting over literal flag combinations
  pf_link_out="$(run_pf_link "$preflight_dir/home_link" $pf_link_args)" || true
  # shellcheck disable=SC2086 # intentional word splitting over literal flag combinations
  pf_link_want="$(run_pf_link "$pf_link_real" $pf_link_args)" || true
  if [[ -z "$pf_link_want" || "$pf_link_out" != "$pf_link_want" ]]; then
    pf_link_report+=" [trusted $pf_link_args: out=$pf_link_out want=$pf_link_want]"
  fi
done
rm -f "$preflight_dir/home_link"
if [[ -z "$pf_link_report" ]]; then
  pass "install.sh --preflight blocks on a home symlink root alone does not control and follows one it does"
else
  fail "install.sh --preflight home symlink:$pf_link_report"
fi
# With no seam, /bin -> usr/bin leads outside the user's ownership. In a user namespace the
# ownership check may already fail on an ancestor of /usr/bin.
if [[ $EUID -ne 0 && -L /bin && "$(readlink -f /bin)" == /usr/bin && ! -O /usr/bin ]]; then
  pf_link_problem="/bin is a symlink to /usr/bin, and "
  if [[ "$(stat -c %u /usr/bin)" == 0 ]]; then
    pf_link_problem+="/usr/bin is owned by uid 0, not uid $EUID;"
  fi
  pf_link_rc=0 pf_link_un_rc=0
  pf_link_out="$(timeout 60 env -i HOME=/bin USER=testuser PATH="$preflight_bin" "${preflight_env[@]}" \
    "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)" || pf_link_rc=$?
  pf_link_un="$(timeout 60 env -u TARGET_HOME -u SUDO_USER HOME=/bin USER=testuser bash "$REPO_ROOT/uninstall.sh" --dry-run 2>&1)" || pf_link_un_rc=$?
  if [[ $pf_link_rc -eq 1 && $pf_link_un_rc -eq 1 &&
    "$pf_link_out" == *"Home directory: FAIL ($pf_link_problem"* && "$pf_link_un" == *"$pf_link_problem"* ]] &&
    has_home_correction_advice "$pf_link_out" && has_home_correction_advice "$pf_link_un"; then
    pass "install.sh --preflight and uninstall.sh --dry-run refuse HOME=/bin and advise correcting the account's home"
  else
    fail "HOME=/bin: rc=$pf_link_rc/$pf_link_un_rc preflight=$pf_link_out uninstall=$pf_link_un"
  fi
else
  skip "HOME=/bin correction advice (needs a non-root run and /bin -> usr/bin owned by another user)"
fi
# --preflight blocks, with no next step, on a HOME the writers refuse: missing, a regular file, empty or unset. The
# install record stays readable through XDG_STATE_HOME and, with no passwd entry, the login shell is unknown: the
# --update and --setup-shell hints, which refuse that home as well, apply once the Home directory check passes.
pf_home_report=""
pf_home_bin="$preflight_dir/no_passwd_bin" pf_home_state="$preflight_dir/home_state"
mkdir -p "$pf_home_bin" "$pf_home_state/lightxdm"
printf '#!/bin/sh\nexit 2\n' >"$pf_home_bin/getent"
chmod +x "$pf_home_bin/getent"
printf 'de=gnome\nno_packages=0\n' >"$pf_home_state/lightxdm/install-choices"
: >"$preflight_dir/home_file"
run_pf_home() {
  env -i ${pf_home_case:+"$pf_home_case"} USER=testuser PATH="$pf_home_bin:$preflight_bin" XDG_STATE_HOME="$pf_home_state" \
    PREFLIGHT_PKG=xfce4-session PREFLIGHT_DM=lightdm.service \
    "${preflight_env[@]}" "$preflight_bash" ${pf_home_xtrace:+-x} "$REPO_ROOT/install.sh" "$@"
}
for pf_home_case in "HOME=$preflight_dir/missing_home" "HOME=$preflight_dir/home_file" "HOME=" ""; do
  pf_home_want="${pf_home_case#HOME=}"
  pf_home_want="${pf_home_want:-<unset>}"
  pf_home_rc=0
  pf_home_out="$(run_pf_home --preflight 2>&1)" || pf_home_rc=$?
  pf_home_js_rc=0
  pf_home_js="$(run_pf_home --preflight --json 2>&1)" || pf_home_js_rc=$?
  if [[ $pf_home_rc -ne 1 || $pf_home_js_rc -ne 1 || "$pf_home_out" != *"Home directory: FAIL ($pf_home_want)"* ||
    "$pf_home_out" != *"Preflight: FAIL (1 blocker(s)"* || "$pf_home_out" == *"Next step:"* ||
    "$pf_home_out" != *"Login shell: unknown (non-bash users see: $CMD_INSTALL --setup-shell <zsh|fish> once the Home directory check passes (or: $CMD_INSTALL --shell-snippet <zsh|fish>))"* ||
    "$pf_home_out" != *"Existing setup: recorded for gnome — run: $CMD_INSTALL --update --dry-run once the Home directory check passes (or $CMD_INSTALL --status / --doctor)"* ]] ||
    ! JSON_OUT="$pf_home_js" WANT="$pf_home_want" CMD="$CMD_INSTALL" PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
d = json.loads(os.environ["JSON_OUT"])
assert d["ready"] is False and d["blockers"] == 1 and d["next_step"] is None, d
assert [c["detail"] for c in d["checks"] if c["name"] == "Home directory"] == [os.environ["WANT"]], d["checks"]
cmd, wait = os.environ["CMD"], " once the Home directory check passes"
details = {c["name"]: c["detail"] for c in d["checks"]}
assert details["Login shell"] == f"non-bash users see: {cmd} --setup-shell <zsh|fish>{wait} (or: {cmd} --shell-snippet <zsh|fish>)", details
assert details["Existing setup"] == f"recorded for gnome — run: {cmd} --update --dry-run{wait} (or {cmd} --status / --doctor)", details
PY
  then
    pf_home_report+=" [${pf_home_case:-HOME unset}: rc=$pf_home_rc/$pf_home_js_rc out=$pf_home_out json=$pf_home_js]"
  fi
done
# A safe home keeps both hints plain under bash -x too: install.sh traces to its own descriptor, so the Home directory
# check's captured output holds no trace lines.
pf_home_out="$(pf_home_case="HOME=$preflight_home" pf_home_xtrace=1 run_pf_home --preflight 2>/dev/null)" || true
pf_home_js="$(pf_home_case="HOME=$preflight_home" run_pf_home --preflight --json 2>&1)" || true
if [[ "$pf_home_out" != *"Login shell: unknown (non-bash users see: $CMD_INSTALL --setup-shell <zsh|fish> (or: $CMD_INSTALL --shell-snippet <zsh|fish>))"* ||
  "$pf_home_out" != *"Existing setup: recorded for gnome — run: $CMD_INSTALL --update --dry-run (or $CMD_INSTALL --status / --doctor)"* ]] ||
  ! JSON_OUT="$pf_home_js" CMD="$CMD_INSTALL" PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
d = json.loads(os.environ["JSON_OUT"])
cmd = os.environ["CMD"]
details = {c["name"]: c["detail"] for c in d["checks"]}
assert details["Login shell"] == f"non-bash users see: {cmd} --setup-shell <zsh|fish> (or: {cmd} --shell-snippet <zsh|fish>)", details
assert details["Existing setup"] == f"recorded for gnome — run: {cmd} --update --dry-run (or {cmd} --status / --doctor)", details
PY
then
  pf_home_report+=" [safe home: out=$pf_home_out json=$pf_home_js]"
fi
# Named with two trailing slashes, a home link root alone does not control fails the Home directory check, while the
# shell hook checks, which strip one slash, accept it: the --setup-shell hint for a missing or an outdated zsh hook
# waits as well, and stays plain once the link is trusted (run_pf_link's seam, as in the home symlink test above).
pf_home_hooks="$preflight_dir/slash_home"
mkdir -p "$pf_home_hooks"
ln -s "$pf_home_hooks" "$preflight_dir/slash_link"
for pf_home_hook in missing outdated; do
  pf_home_want="Login shell: WARN (/usr/bin/zsh does not read ~/.bash_profile — run: $CMD_INSTALL --setup-shell zsh (or: $CMD_INSTALL --shell-snippet zsh >> ~/.zprofile))"
  if [[ "$pf_home_hook" == outdated ]]; then
    printf '%s\n' '# >>> lightXDM TTY1 auto-start >>>' 'exec startx' '# <<< lightXDM TTY1 auto-start <<<' >"$pf_home_hooks/.zprofile"
    pf_home_want="Login shell: WARN (/usr/bin/zsh — managed TTY1 hook in ~/.zprofile is outdated — update with: $CMD_INSTALL --setup-shell zsh)"
  fi
  chmod g+w "$preflight_dir"
  pf_home_out="$(run_pf_link "$preflight_dir/slash_link//" --preflight)" || true
  chmod g-w "$preflight_dir"
  pf_home_safe="$(run_pf_link "$preflight_dir/slash_link//" --preflight)" || true
  # Every --setup-shell left after dropping the qualified ones is a hint that does not wait.
  pf_home_plain="${pf_home_out//"--setup-shell zsh once the Home directory check passes"/}"
  if [[ "$pf_home_out" != *"Home directory: FAIL ($preflight_dir/slash_link// is a symlink to "* ||
    "$pf_home_out" != *"Login shell: WARN (/usr/bin/zsh "* || "$pf_home_plain" == *--setup-shell* ||
    "$pf_home_safe" != *"$pf_home_want"* || "$pf_home_safe" == *"once the Home directory check passes"* ]]; then
    pf_home_report+=" [untrusted home link// with a $pf_home_hook zsh hook: out=$pf_home_out trusted=$pf_home_safe]"
  fi
done
rm -rf "$preflight_dir/home_file" "$pf_home_bin" "$pf_home_state" "$pf_home_hooks" "$preflight_dir/slash_link"
if [[ -z "$pf_home_report" ]]; then
  pass "install.sh --preflight blocks with no next step on a missing, non-directory, empty or unset HOME, as the writers do, and words its --update and --setup-shell hints for after the Home directory check passes"
else
  fail "install.sh --preflight unsafe HOME:$pf_home_report"
fi

# --preflight warns (or reports info when install-choices records no_keyring=1) when a TTY1 autologin drop-in is active
pf_auto_dir="$preflight_dir/autologin_fixtures"
pf_auto_home_plain="$pf_auto_dir/home_plain"
pf_auto_home_keyring="$pf_auto_dir/home_keyring"
pf_auto_home_nokeyring="$pf_auto_dir/home_nokeyring"
pf_auto_dropin_lxdm="$pf_auto_dir/getty_lxdm.d"
pf_auto_dropin_foreign="$pf_auto_dir/getty_foreign.d"
pf_auto_dropin_reset="$pf_auto_dir/getty_reset.d"
mkdir -p "$pf_auto_home_plain" "$pf_auto_home_keyring/.local/state/lightxdm" "$pf_auto_home_nokeyring/.local/state/lightxdm" \
  "$pf_auto_dropin_lxdm" "$pf_auto_dropin_foreign" "$pf_auto_dropin_reset"
printf 'de=xfce\nno_packages=0\nkeyring=gnome\nno_keyring=0\n' >"$pf_auto_home_keyring/.local/state/lightxdm/install-choices"
printf 'de=xfce\nno_packages=0\nno_keyring=1\n' >"$pf_auto_home_nokeyring/.local/state/lightxdm/install-choices"
printf "[Service]\nExecStart=\nExecStart=-/usr/bin/agetty --autologin testuser --noclear %%I \$TERM\n" >"$pf_auto_dropin_lxdm/lightxdm-autologin.conf"
printf "[Service]\nExecStart=\nExecStart=-/usr/bin/agetty --autologin testuser --noclear %%I \$TERM\n" >"$pf_auto_dropin_foreign/autologin.conf"
printf "[Service]\nExecStart=\nExecStart=-/usr/bin/agetty --autologin testuser --noclear %%I \$TERM\nExecStart=-/usr/bin/agetty --noclear %%I \$TERM\n" >"$pf_auto_dropin_reset/autologin.conf"

pf_auto_ok=1
pf_auto_report=""
set +e
pf_auto_lxdm_out="$(env -i HOME="$pf_auto_home_plain" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG=xfce4-session PREFLIGHT_DM= \
  "${preflight_env[@]}" AUTOLOGIN_DROPIN_DIR="$pf_auto_dropin_lxdm" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)"
pf_auto_lxdm_rc=$?
pf_auto_lxdm_js="$(env -i HOME="$pf_auto_home_keyring" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG=xfce4-session PREFLIGHT_DM= \
  "${preflight_env[@]}" AUTOLOGIN_DROPIN_DIR="$pf_auto_dropin_lxdm" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight --json 2>"$pf_auto_dir/js_lxdm.err")"
pf_auto_lxdm_js_rc=$?

pf_auto_foreign_out="$(env -i HOME="$pf_auto_home_plain" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG=xfce4-session PREFLIGHT_DM= \
  "${preflight_env[@]}" AUTOLOGIN_DROPIN_DIR="$pf_auto_dropin_foreign" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)"
pf_auto_foreign_rc=$?
pf_auto_foreign_js="$(env -i HOME="$pf_auto_home_plain" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG=xfce4-session PREFLIGHT_DM= \
  "${preflight_env[@]}" AUTOLOGIN_DROPIN_DIR="$pf_auto_dropin_foreign" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight --json 2>"$pf_auto_dir/js_foreign.err")"
pf_auto_foreign_js_rc=$?

pf_auto_info_lxdm_out="$(env -i HOME="$pf_auto_home_nokeyring" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG=xfce4-session PREFLIGHT_DM= \
  "${preflight_env[@]}" AUTOLOGIN_DROPIN_DIR="$pf_auto_dropin_lxdm" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)"
pf_auto_info_lxdm_rc=$?
pf_auto_info_lxdm_js="$(env -i HOME="$pf_auto_home_nokeyring" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG=xfce4-session PREFLIGHT_DM= \
  "${preflight_env[@]}" AUTOLOGIN_DROPIN_DIR="$pf_auto_dropin_lxdm" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight --json 2>"$pf_auto_dir/js_info_lxdm.err")"
pf_auto_info_lxdm_js_rc=$?

pf_auto_info_foreign_out="$(env -i HOME="$pf_auto_home_nokeyring" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG=xfce4-session PREFLIGHT_DM= \
  "${preflight_env[@]}" AUTOLOGIN_DROPIN_DIR="$pf_auto_dropin_foreign" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)"
pf_auto_info_foreign_rc=$?
pf_auto_info_foreign_js="$(env -i HOME="$pf_auto_home_nokeyring" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG=xfce4-session PREFLIGHT_DM= \
  "${preflight_env[@]}" AUTOLOGIN_DROPIN_DIR="$pf_auto_dropin_foreign" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight --json 2>"$pf_auto_dir/js_info_foreign.err")"
pf_auto_info_foreign_js_rc=$?

pf_auto_reset_out="$(env -i HOME="$pf_auto_home_plain" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG=xfce4-session PREFLIGHT_DM= \
  "${preflight_env[@]}" AUTOLOGIN_DROPIN_DIR="$pf_auto_dropin_reset" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)"
pf_auto_reset_rc=$?
# A legacy install-choices (no no_keyring= line) whose keyring unlock was removed by hand reports info.
mkdir -p "$pf_auto_dir/home_removed/.local/state/lightxdm"
printf 'de=xfce\nno_packages=0\n' >"$pf_auto_dir/home_removed/.local/state/lightxdm/install-choices"
printf '#%%PAM-1.0\nauth       include      system-local-login\n' >"$pf_auto_dir/login_removed"
pf_auto_removed_out="$(env -i HOME="$pf_auto_dir/home_removed" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG=xfce4-session PREFLIGHT_DM= \
  "${preflight_env[@]}" AUTOLOGIN_DROPIN_DIR="$pf_auto_dropin_foreign" \
  LOGIN_FILE="$pf_auto_dir/login_removed" PAM_KEYRING_STATE="$pf_auto_dir/missing-pam-keyring" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)"
pf_auto_removed_rc=$?
set -e

if [[ $pf_auto_lxdm_rc -ne 0 ||
  "$pf_auto_lxdm_out" != *"TTY1 autologin: WARN ("*"$pf_auto_dropin_lxdm/lightxdm-autologin.conf"*"sudo $CMD_AUTOLOGIN --disable"* ||
  "$pf_auto_lxdm_out" != *"Preflight: PASS"* ||
  $pf_auto_foreign_rc -ne 0 ||
  "$pf_auto_foreign_out" != *"TTY1 autologin: WARN ("*"$pf_auto_dropin_foreign/autologin.conf"*"sudo rm $pf_auto_dropin_foreign/autologin.conf && sudo systemctl daemon-reload"* ||
  "$pf_auto_foreign_out" != *"Preflight: PASS"* ||
  $pf_auto_info_lxdm_rc -ne 0 ||
  "$pf_auto_info_lxdm_out" == *"TTY1 autologin: WARN"* ||
  "$pf_auto_info_lxdm_out" != *"TTY1 autologin: "*"$pf_auto_dropin_lxdm/lightxdm-autologin.conf"*"sudo $CMD_AUTOLOGIN --disable"* ||
  $pf_auto_info_foreign_rc -ne 0 ||
  "$pf_auto_info_foreign_out" == *"TTY1 autologin: WARN"* ||
  "$pf_auto_info_foreign_out" != *"TTY1 autologin: "*"$pf_auto_dropin_foreign/autologin.conf"*"sudo rm $pf_auto_dropin_foreign/autologin.conf && sudo systemctl daemon-reload"* ||
  $pf_auto_reset_rc -ne 0 ||
  "$pf_auto_reset_out" == *"TTY1 autologin"* ||
  $pf_auto_removed_rc -ne 0 ||
  "$pf_auto_removed_out" == *"TTY1 autologin: WARN"* ||
  "$pf_auto_removed_out" != *"TTY1 autologin: "*"$pf_auto_dropin_foreign/autologin.conf"* ||
  $pf_auto_lxdm_js_rc -ne 0 || -s "$pf_auto_dir/js_lxdm.err" ||
  $pf_auto_foreign_js_rc -ne 0 || -s "$pf_auto_dir/js_foreign.err" ||
  $pf_auto_info_lxdm_js_rc -ne 0 || -s "$pf_auto_dir/js_info_lxdm.err" ||
  $pf_auto_info_foreign_js_rc -ne 0 || -s "$pf_auto_dir/js_info_foreign.err" ]] ||
  ! LXDM_JSON="$pf_auto_lxdm_js" FOREIGN_JSON="$pf_auto_foreign_js" \
    INFO_LXDM_JSON="$pf_auto_info_lxdm_js" INFO_FOREIGN_JSON="$pf_auto_info_foreign_js" \
    LXDM_FILE="$pf_auto_dropin_lxdm/lightxdm-autologin.conf" \
    FOREIGN_FILE="$pf_auto_dropin_foreign/autologin.conf" \
    EXP_CMD="$CMD_AUTOLOGIN" \
    PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
lxdm = json.loads(os.environ["LXDM_JSON"])
foreign = json.loads(os.environ["FOREIGN_JSON"])
info_lxdm = json.loads(os.environ["INFO_LXDM_JSON"])
info_foreign = json.loads(os.environ["INFO_FOREIGN_JSON"])
lxdm_file = os.environ["LXDM_FILE"]
foreign_file = os.environ["FOREIGN_FILE"]
exp_cmd = os.environ["EXP_CMD"]

assert lxdm["ready"] is True and lxdm["status"] == "warn" and lxdm["warnings"] == 1, lxdm
lxdm_chk = {c["name"]: c for c in lxdm["checks"]}["TTY1 autologin"]
assert lxdm_chk["status"] == "warn" and lxdm_file in lxdm_chk["detail"] and f"sudo {exp_cmd} --disable" in lxdm_chk["detail"], lxdm_chk

assert foreign["ready"] is True and foreign["status"] == "warn" and foreign["warnings"] == 1, foreign
for_chk = {c["name"]: c for c in foreign["checks"]}["TTY1 autologin"]
assert for_chk["status"] == "warn" and foreign_file in for_chk["detail"] and f"sudo rm {foreign_file} && sudo systemctl daemon-reload" in for_chk["detail"], for_chk

assert info_lxdm["ready"] is True and info_lxdm["status"] == "pass" and info_lxdm["warnings"] == 0, info_lxdm
info_lxdm_chk = {c["name"]: c for c in info_lxdm["checks"]}["TTY1 autologin"]
assert info_lxdm_chk["status"] == "info" and lxdm_file in info_lxdm_chk["detail"] and f"sudo {exp_cmd} --disable" in info_lxdm_chk["detail"], info_lxdm_chk

assert info_foreign["ready"] is True and info_foreign["status"] == "pass" and info_foreign["warnings"] == 0, info_foreign
info_for_chk = {c["name"]: c for c in info_foreign["checks"]}["TTY1 autologin"]
assert info_for_chk["status"] == "info" and foreign_file in info_for_chk["detail"] and f"sudo rm {foreign_file} && sudo systemctl daemon-reload" in info_for_chk["detail"], info_for_chk
PY
then
  pf_auto_ok=0
  pf_auto_report+=" [lxdm=$pf_auto_lxdm_rc:$pf_auto_lxdm_out | foreign=$pf_auto_foreign_rc:$pf_auto_foreign_out | info_lxdm=$pf_auto_info_lxdm_rc:$pf_auto_info_lxdm_out | info_foreign=$pf_auto_info_foreign_rc:$pf_auto_info_foreign_out | reset=$pf_auto_reset_rc:$pf_auto_reset_out | removed=$pf_auto_removed_rc:$pf_auto_removed_out]"
fi

if [[ $pf_auto_ok -eq 1 ]]; then
  pass "install.sh --preflight warns (or reports info with no_keyring=1) when a lightXDM or foreign TTY1 autologin drop-in is active"
else
  fail "install.sh --preflight autologin drop-in check:$pf_auto_report"
fi

# --preflight and --preflight --json report an enabled display manager's autologin only when it matches the current user,
# reading only regular, non-symlink, readable files in the configured order without sudo.
pf_dm_autologin_case() (
  local root="$preflight_dir/dm_autologin_fixtures"
  local sddm_dir="$root/sddm.conf.d" sddm_dir2="$root/sddm2.conf.d" sddm_file="$root/sddm.conf"
  local lightdm_dir="$root/lightdm.conf.d" lightdm_dir2="$root/lightdm2.conf.d"
  local lightdm_file="$root/lightdm.conf" gdm_file="$root/custom.conf" lxdm_file="$root/lxdm.conf"
  local out="" js="" rc=0 jrc=0 err="" home_only=0
  rm -rf "$root"
  mkdir -p "$sddm_dir" "$sddm_dir2" "$lightdm_dir" "$lightdm_dir2"
  : >"$preflight_log"
  preflight_env+=(MACHINE_OWNER_FILE="$FIXTURE_OWNER_FILE")

  run_pf_dm() {
    local mode="$1" dm="$2"
    shift 2
    if [[ "$mode" == json ]]; then
      env -i HOME="$preflight_home" USER=testuser PATH="$preflight_bin" \
        PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG=xfce4-session PREFLIGHT_DM="$dm" \
        "${preflight_env[@]}" "$@" \
        "$preflight_bash" "$REPO_ROOT/install.sh" --preflight --json 2>"$root/json.err"
    else
      env -i HOME="$preflight_home" USER=testuser PATH="$preflight_bin" \
        PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG=xfce4-session PREFLIGHT_DM="$dm" \
        "${preflight_env[@]}" "$@" \
        "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1
    fi
  }

  assert_dm_match() {
    local label="$1" dm="$2" want_detail="" want_managers=""
    shift 2
    if [[ $home_only -eq 1 ]]; then
      want_detail="$dm logs testuser in without a password. TTY1 login stays unchanged."
      want_managers="$dm enabled. This install changes home files only and leaves shared login settings unchanged."
    else
      want_detail="$dm logs testuser in without a password; to keep that on TTY1: $CMD_INSTALL --de <id> --no-keyring --autologin (the keyring will not unlock by itself); the default password login unlocks it"
      want_managers="$dm enabled (install will disable cleanly; uninstall restores)"
    fi
    rc=0 jrc=0
    out="$(run_pf_dm prose "${dm}.service" "$@")" || rc=$?
    js="$(run_pf_dm json "${dm}.service" "$@")" || jrc=$?
    err="$(cat "$root/json.err" 2>/dev/null || true)"
    if [[ $rc -ne 0 || $jrc -ne 0 || -n "$err" || -s "$preflight_log" ||
      "$out" != *"Display managers: $want_managers"* || "$out" != *"Display manager autologin: $want_detail"* ||
      "$out" != *"Preflight: PASS"* ||
      ( $home_only -eq 1 && ( "$out$js" == *"install will disable"* || "$out$js" == *"--autologin"* ||
        "$out" != *"Display manager session: $dm starts xfce — suggested --de xfce"* ) ) ]] ||
      ! JSON_OUT="$js" WANT_DM="$dm" WANT_DETAIL="$want_detail" WANT_MANAGERS="$want_managers" HOME_ONLY="$home_only" \
        PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
d = json.loads(os.environ["JSON_OUT"])
dm = os.environ["WANT_DM"]
assert d["ready"] is True and d["status"] == "pass" and d["warnings"] == 0, d
assert d["enabled_display_managers"] == [dm], d
assert d["display_manager_autologin"] == {"display_manager": dm, "user": "testuser"}, d
checks = {c["name"]: c for c in d["checks"]}
chk = checks["Display manager autologin"]
assert chk["status"] == "info" and chk["detail"] == os.environ["WANT_DETAIL"], chk
managers = checks["Display managers"]
assert managers["status"] == "info" and managers["detail"].startswith(os.environ["WANT_MANAGERS"]), managers
if os.environ["HOME_ONLY"] == "1":
    assert d["blockers"] == 0 and "--dry-run --de xfce" in d["next_step"], d
    assert d["display_manager_session"] == {"display_manager": dm, "id": "xfce", "entry": None}, d
PY
    then
      echo "$label failed: rc=$rc/$jrc err=$err sudo=$(cat "$preflight_log") out=$out json=$js"
      return 1
    fi
  }

  assert_dm_none() {
    local label="$1" dm_unit="$2"
    shift 2
    rc=0 jrc=0
    out="$(run_pf_dm prose "$dm_unit" "$@")" || rc=$?
    js="$(run_pf_dm json "$dm_unit" "$@")" || jrc=$?
    err="$(cat "$root/json.err" 2>/dev/null || true)"
    if [[ $rc -ne 0 || $jrc -ne 0 || -n "$err" || -s "$preflight_log" ||
      "$out" == *"Display manager autologin"* || "$out" == *"Permission denied"* || "$out" != *"Preflight: PASS"* ]] ||
      ! JSON_OUT="$js" PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
d = json.loads(os.environ["JSON_OUT"])
assert d["ready"] is True and d["status"] == "pass" and d["warnings"] == 0, d
assert d["display_manager_autologin"] is None, d
assert all(c["name"] != "Display manager autologin" for c in d["checks"]), d["checks"]
PY
    then
      echo "$label failed: rc=$rc/$jrc err=$err sudo=$(cat "$preflight_log") out=$out json=$js"
      return 1
    fi
  }

  # 1. The owner and a possible first install can both take over the matching SDDM login.
  printf '[Autologin]\nUser=testuser\nSession=xfce.desktop\n' >"$sddm_dir/autologin.conf"
  local -a sddm_env=(SDDM_CONF_DIRS="$sddm_dir" SDDM_CONF="$root/no-sddm.conf")
  assert_dm_match "sddm-current-user" sddm "${sddm_env[@]}" || return 1
  assert_dm_match "sddm-first-install" sddm "${sddm_env[@]}" MACHINE_OWNER_FILE="$root/fresh/owner-uid" || return 1

  # Secondary accounts and unowned existing installs keep the session match without a handover.
  local owner="$root/owner-uid" record="$root/disabled-display-managers"
  printf '%s\n' "$((EUID + 1))" >"$owner"
  chmod 755 "$root"
  chmod 644 "$owner"
  sddm_env+=(MACHINE_OWNER_FILE="$owner" DM_STATE_FILE="$record")
  home_only=1 assert_dm_match "sddm-secondary" sddm "${sddm_env[@]}" || return 1
  printf 'bad name\n' >"$record"
  home_only=1 assert_dm_match "sddm-secondary-invalid-record" sddm "${sddm_env[@]}" || return 1
  if [[ "$out" != *"invalid unit name"* || "$js" != *"invalid unit name"* ||
    -e "$root/fresh" || -n "$(ls -A "$preflight_home")" || "$(<"$owner")" != "$((EUID + 1))" || "$(<"$record")" != "bad name" ]]; then
    echo "secondary handover report or preview side effects: out=$out json=$js"
    return 1
  fi
  rm -f "$record"
  mkdir "$record"
  home_only=1 assert_dm_match "sddm-secondary-dir-record" sddm "${sddm_env[@]}" || return 1
  if [[ "$out" != *"A handover would fail because $record is a directory, so lightXDM cannot save rollback records."* ||
    -e "$root/fresh" || -n "$(ls -A "$preflight_home")" || "$(<"$owner")" != "$((EUID + 1))" || ! -d "$record" || -L "$record" ]] ||
    ! JSON_OUT="$js" RECORD_PATH="$record" PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
d = json.loads(os.environ["JSON_OUT"])
checks = {c["name"]: c for c in d["checks"]}
want = f"A handover would fail because {os.environ['RECORD_PATH']} is a directory, so lightXDM cannot save rollback records."
assert checks["Display managers"]["status"] == "info", checks["Display managers"]
assert want in checks["Display managers"]["detail"], checks["Display managers"]
PY
  then
    echo "secondary directory handover report or preview side effects: out=$out json=$js"
    return 1
  fi
  rmdir "$record"
  printf 'bad name\n' >"$record"
  rc=0
  out="$(run_pf_dm prose sddm.service "${sddm_env[@]}" HOME="$root/missing-home")" || rc=$?
  if [[ $rc -ne 1 || "$out" != *"Home directory: FAIL"* || "$out" != *"Preflight: FAIL (1 blocker(s)"* ||
    "$out" == *"Next step:"* || -s "$preflight_log" ]]; then
    echo "secondary missing home failed: rc=$rc out=$out"
    return 1
  fi
  home_only=1 assert_dm_match "sddm-unowned-existing" sddm "${sddm_env[@]}" MACHINE_OWNER_FILE="$root/unassigned" || return 1

  # 2. SDDM DM not enabled -> file is not read and dm_autologin_user is not called.
  assert_dm_none "sddm-not-enabled" "" SDDM_CONF_DIRS="$sddm_dir" SDDM_CONF="$root/no-sddm.conf" || return 1
  assert_dm_none "sddm-other-dm-enabled" lightdm.service SDDM_CONF_DIRS="$sddm_dir" SDDM_CONF="$root/no-sddm.conf" || return 1
  local trace_file="$root/no_dm.trace"
  env -i HOME="$preflight_home" USER=testuser PATH="$preflight_bin" \
    PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG=xfce4-session PREFLIGHT_DM="" \
    "${preflight_env[@]}" SDDM_CONF_DIRS="$sddm_dir" SDDM_CONF="$root/no-sddm.conf" \
    PS4='+ ' "$preflight_bash" -x "$REPO_ROOT/install.sh" --preflight >/dev/null 2>"$trace_file" || return 1
  if grep -Fq 'dm_autologin_user' "$trace_file"; then
    echo "sddm-not-enabled trace unexpectedly called dm_autologin_user"
    return 1
  fi

  # 3. Another user's name -> no row, JSON null, no leak of other username.
  printf '[Autologin]\nUser=otheruser\n' >"$sddm_dir/autologin.conf"
  assert_dm_none "sddm-other-user" sddm.service SDDM_CONF_DIRS="$sddm_dir" SDDM_CONF="$root/no-sddm.conf" || return 1
  if [[ "$out" == *"otheruser"* || "$js" == *"otheruser"* ]]; then
    echo "sddm-other-user leaked username: out=$out json=$js"
    return 1
  fi

  # 4. SDDM last-value-wins across lexical drop-ins, multiple conf dirs, and sddm.conf (plus empty clear & section isolation).
  rm -f "$sddm_dir"/*.conf "$sddm_dir2"/*.conf "$sddm_file"
  printf '[Autologin]\nUser=otheruser\n' >"$sddm_dir/10-first.conf"
  printf '[Autologin]\nUser=testuser\n' >"$sddm_dir/20-second.conf"
  printf '[Theme]\nCurrent=breeze\nUser=wronguser\n' >"$sddm_file"
  assert_dm_match "sddm-lexical-last-wins" sddm SDDM_CONF_DIRS="$sddm_dir" SDDM_CONF="$sddm_file" || return 1

  printf '[Autologin]\nUser=otheruser\n' >"$sddm_dir2/05-override.conf"
  assert_dm_none "sddm-second-dir-wins" sddm.service SDDM_CONF_DIRS="$sddm_dir $sddm_dir2" SDDM_CONF="$sddm_file" || return 1

  printf '[Autologin]\nUser=testuser\n' >"$sddm_file"
  assert_dm_match "sddm-conf-overrides-dirs" sddm SDDM_CONF_DIRS="$sddm_dir $sddm_dir2" SDDM_CONF="$sddm_file" || return 1

  printf '[Autologin]\nUser=\n' >"$sddm_file"
  assert_dm_none "sddm-empty-clears" sddm.service SDDM_CONF_DIRS="$sddm_dir" SDDM_CONF="$sddm_file" || return 1

  rm -f "$sddm_dir"/*.conf "$sddm_file"
  printf '[Autologin]\nUser=otheruser\nUser=testuser\n[Theme]\nUser=wronguser\n' >"$sddm_dir/10-multi.conf"
  assert_dm_match "sddm-same-file-last-wins" sddm SDDM_CONF_DIRS="$sddm_dir" SDDM_CONF="$root/no-sddm.conf" || return 1

  # 5. Symlinked file, symlinked dir, unreadable file, and malformed config -> no row and no error.
  local real_src="$root/real-autologin.conf" sym_dir="$root/sym_sddm.conf.d"
  printf '[Autologin]\nUser=testuser\n' >"$real_src"
  rm -f "$sddm_dir"/*.conf
  ln -s "$real_src" "$sddm_dir/autologin.conf"
  assert_dm_none "sddm-symlink-dropin" sddm.service SDDM_CONF_DIRS="$sddm_dir" SDDM_CONF="$root/no-sddm.conf" || return 1
  rm -f "$sddm_dir/autologin.conf"

  ln -s "$real_src" "$root/sddm-link.conf"
  assert_dm_none "sddm-symlink-conf" sddm.service SDDM_CONF_DIRS="$root/empty-sddm.d" SDDM_CONF="$root/sddm-link.conf" || return 1

  mkdir -p "$root/real-dir"
  printf '[Autologin]\nUser=testuser\n' >"$root/real-dir/autologin.conf"
  ln -s "$root/real-dir" "$sym_dir"
  assert_dm_none "sddm-symlink-dir" sddm.service SDDM_CONF_DIRS="$sym_dir" SDDM_CONF="$root/no-sddm.conf" || return 1
  assert_dm_none "sddm-symlink-dir-slash" sddm.service SDDM_CONF_DIRS="$sym_dir/" SDDM_CONF="$root/no-sddm.conf" || return 1

  if [[ $EUID -ne 0 ]]; then
    printf '[Autologin]\nUser=testuser\n' >"$sddm_dir/unreadable.conf"
    chmod 000 "$sddm_dir/unreadable.conf"
    assert_dm_none "sddm-unreadable-dropin" sddm.service SDDM_CONF_DIRS="$sddm_dir" SDDM_CONF="$root/no-sddm.conf" || {
      chmod 600 "$sddm_dir/unreadable.conf"
      return 1
    }
    chmod 600 "$sddm_dir/unreadable.conf"
    rm -f "$sddm_dir/unreadable.conf"

    printf '[Autologin]\nUser=testuser\n' >"$sddm_file"
    chmod 000 "$sddm_file"
    assert_dm_none "sddm-unreadable-conf" sddm.service SDDM_CONF_DIRS="$sddm_dir" SDDM_CONF="$sddm_file" || {
      chmod 600 "$sddm_file"
      return 1
    }
    chmod 600 "$sddm_file"
    rm -f "$sddm_file"
  fi

  printf '[Autologin\nUser=testuser\n' >"$sddm_dir/malformed.conf"
  assert_dm_none "sddm-malformed-section" sddm.service SDDM_CONF_DIRS="$sddm_dir" SDDM_CONF="$root/no-sddm.conf" || return 1
  printf '[Autologin]\nUser=testuser;evil\n' >"$sddm_dir/malformed.conf"
  assert_dm_none "sddm-malformed-user" sddm.service SDDM_CONF_DIRS="$sddm_dir" SDDM_CONF="$root/no-sddm.conf" || return 1

  # 6. LightDM ([Seat:*] and [SeatDefaults], ignoring autologin-user-timeout and comments).
  printf '[Seat:*]\n#autologin-user=otheruser\nautologin-user=testuser\nautologin-user-timeout=0\n' >"$lightdm_file"
  assert_dm_match "lightdm-seat-star" lightdm LIGHTDM_CONF="$lightdm_file" || return 1
  printf '[SeatDefaults]\nautologin-user = testuser\n' >"$lightdm_file"
  assert_dm_match "lightdm-seat-defaults" lightdm LIGHTDM_CONF="$lightdm_file" || return 1
  printf '[Seat:*]\n#autologin-user=testuser\n' >"$lightdm_file"
  assert_dm_none "lightdm-commented" lightdm.service LIGHTDM_CONF="$lightdm_file" || return 1

  # 6b. LightDM drop-ins, lightdm.conf override, [Seat:seat0] precedence, and symlink safety.
  printf '[Seat:*]\nautologin-user=testuser\n' >"$lightdm_dir/50-autologin.conf"
  assert_dm_match "lightdm-dropin-only" lightdm LIGHTDM_CONF_DIRS="$lightdm_dir" LIGHTDM_CONF="$root/no-lightdm.conf" || return 1

  rm -f "$lightdm_dir"/*.conf "$lightdm_dir2"/*.conf
  printf '[Seat:*]\nautologin-user=otheruser\n' >"$lightdm_dir/10-first.conf"
  printf '[Seat:*]\nautologin-user=testuser\n' >"$lightdm_dir/20-second.conf"
  assert_dm_match "lightdm-dropin-lexical" lightdm LIGHTDM_CONF_DIRS="$lightdm_dir" LIGHTDM_CONF="$root/no-lightdm.conf" || return 1

  printf '[Seat:*]\nautologin-user=otheruser\n' >"$lightdm_dir2/05-override.conf"
  assert_dm_none "lightdm-second-dir-wins" lightdm.service LIGHTDM_CONF_DIRS="$lightdm_dir $lightdm_dir2" LIGHTDM_CONF="$root/no-lightdm.conf" || return 1

  printf '[Seat:*]\nautologin-user=testuser\n' >"$lightdm_file"
  assert_dm_match "lightdm-conf-overrides-dropin" lightdm LIGHTDM_CONF_DIRS="$lightdm_dir $lightdm_dir2" LIGHTDM_CONF="$lightdm_file" || return 1

  rm -f "$lightdm_dir"/*.conf "$lightdm_dir2"/*.conf
  printf '[Seat:*]\nautologin-user=testuser\n' >"$lightdm_dir/50-autologin.conf"
  printf '[Seat:*]\nautologin-user=otheruser\n' >"$lightdm_file"
  assert_dm_none "lightdm-conf-overrides-dropin-other" lightdm.service LIGHTDM_CONF_DIRS="$lightdm_dir" LIGHTDM_CONF="$lightdm_file" || return 1

  printf '[Seat:*]\nautologin-user=otheruser\n[Seat:seat0]\nautologin-user=testuser\n' >"$lightdm_file"
  assert_dm_match "lightdm-seat0-overrides-seat-star" lightdm LIGHTDM_CONF="$lightdm_file" || return 1

  rm -f "$lightdm_dir"/*.conf
  printf '[Seat:seat0]\nautologin-user=testuser\n' >"$lightdm_dir/50-seat0.conf"
  printf '[Seat:*]\nautologin-user=otheruser\n' >"$lightdm_file"
  assert_dm_match "lightdm-dropin-seat0-overrides-conf-seat-star" lightdm LIGHTDM_CONF_DIRS="$lightdm_dir" LIGHTDM_CONF="$lightdm_file" || return 1

  printf '[Seat:*]\nautologin-user=testuser\n[Seat:seat0]\nautologin-user=otheruser\n' >"$lightdm_file"
  assert_dm_none "lightdm-seat0-overrides-seat-star-other" lightdm.service LIGHTDM_CONF="$lightdm_file" || return 1

  printf '[Seat:*]\nautologin-user=testuser\n[Seat:seat0]\nautologin-user=\n' >"$lightdm_file"
  assert_dm_none "lightdm-seat0-empty-clears-seat-star" lightdm.service LIGHTDM_CONF="$lightdm_file" || return 1

  local real_lightdm_dir="$root/real-lightdm-dir" sym_lightdm_dir="$root/sym_lightdm.conf.d"
  mkdir -p "$real_lightdm_dir"
  printf '[Seat:*]\nautologin-user=testuser\n' >"$real_lightdm_dir/50-autologin.conf"
  ln -s "$real_lightdm_dir" "$sym_lightdm_dir"
  assert_dm_none "lightdm-symlink-dir" lightdm.service LIGHTDM_CONF_DIRS="$sym_lightdm_dir" LIGHTDM_CONF="$root/no-lightdm.conf" || return 1
  assert_dm_none "lightdm-symlink-dir-slash" lightdm.service LIGHTDM_CONF_DIRS="$sym_lightdm_dir/" LIGHTDM_CONF="$root/no-lightdm.conf" || return 1

  rm -f "$lightdm_dir"/*.conf
  ln -s "$real_lightdm_dir/50-autologin.conf" "$lightdm_dir/50-autologin.conf"
  assert_dm_none "lightdm-symlink-dropin" lightdm.service LIGHTDM_CONF_DIRS="$lightdm_dir" LIGHTDM_CONF="$root/no-lightdm.conf" || return 1
  rm -f "$lightdm_dir/50-autologin.conf"

  # 6c. LightDM default drop-in search order (/usr/share < /usr/local/share < /etc/xdg < /etc/lightdm) under a fixture root.
  local dm_cf_body="" dm_cf_prefix="\${LIGHTDM_CONF_DIRS:-" default_lightdm_dirs="" default_dir default_dirs_arg=""
  local -a default_lightdm_arr=() prefixed_lightdm_dirs=()
  local local_root="$root/lightdm_default_root"
  mkdir -p \
    "$local_root/usr/share/lightdm/lightdm.conf.d" \
    "$local_root/usr/local/share/lightdm/lightdm.conf.d" \
    "$local_root/etc/xdg/lightdm/lightdm.conf.d" \
    "$local_root/etc/lightdm/lightdm.conf.d"
  dm_cf_body="$(declare -f _dm_config_files)"
  if [[ "$dm_cf_body" == *"$dm_cf_prefix"*'}'* ]]; then
    default_lightdm_dirs="${dm_cf_body#*"$dm_cf_prefix"}"
    default_lightdm_dirs="${default_lightdm_dirs%%\}*}"
  fi
  if [[ -z "$default_lightdm_dirs" ]]; then
    echo "lightdm-default-dirs: could not read default LIGHTDM_CONF_DIRS from _dm_config_files"
    return 1
  fi
  read -r -a default_lightdm_arr <<<"$default_lightdm_dirs"
  for default_dir in "${default_lightdm_arr[@]}"; do
    prefixed_lightdm_dirs+=("${local_root}${default_dir}")
  done
  default_dirs_arg="${prefixed_lightdm_dirs[*]}"

  printf '[Seat:*]\nautologin-user=testuser\n' >"$local_root/usr/local/share/lightdm/lightdm.conf.d/50-autologin.conf"
  assert_dm_match "lightdm-usr-local-share-dropin" lightdm \
    LIGHTDM_CONF_DIRS="$default_dirs_arg" LIGHTDM_CONF="$root/no-lightdm.conf" || return 1

  printf '[Seat:*]\nautologin-user=otheruser\n' >"$local_root/usr/share/lightdm/lightdm.conf.d/50-autologin.conf"
  assert_dm_match "lightdm-usr-local-share-overrides-usr-share" lightdm \
    LIGHTDM_CONF_DIRS="$default_dirs_arg" LIGHTDM_CONF="$root/no-lightdm.conf" || return 1

  printf '[Seat:*]\nautologin-user=otheruser\n' >"$local_root/etc/xdg/lightdm/lightdm.conf.d/50-autologin.conf"
  assert_dm_none "lightdm-etc-xdg-overrides-usr-local-share" lightdm.service \
    LIGHTDM_CONF_DIRS="$default_dirs_arg" LIGHTDM_CONF="$root/no-lightdm.conf" || return 1

  printf '[Seat:*]\nautologin-user=testuser\n' >"$local_root/etc/lightdm/lightdm.conf.d/50-autologin.conf"
  assert_dm_match "lightdm-etc-lightdm-overrides-etc-xdg" lightdm \
    LIGHTDM_CONF_DIRS="$default_dirs_arg" LIGHTDM_CONF="$root/no-lightdm.conf" || return 1

  # 7. GDM ([daemon] AutomaticLoginEnable=true/True/1 + AutomaticLogin=, either order; false/0/missing ignored).
  printf '[daemon]\nAutomaticLoginEnable=True\nAutomaticLogin=testuser\n' >"$gdm_file"
  assert_dm_match "gdm-enabled" gdm GDM_CUSTOM_CONF="$gdm_file" || return 1
  printf '[daemon]\nAutomaticLogin=testuser\nAutomaticLoginEnable=true\n' >"$gdm_file"
  assert_dm_match "gdm-reverse-order" gdm GDM_CUSTOM_CONF="$gdm_file" || return 1
  printf '[daemon]\nAutomaticLoginEnable=false\nAutomaticLogin=testuser\n' >"$gdm_file"
  assert_dm_none "gdm-disabled" gdm.service GDM_CUSTOM_CONF="$gdm_file" || return 1
  printf '[daemon]\nAutomaticLogin=testuser\n' >"$gdm_file"
  assert_dm_none "gdm-missing-enable" gdm.service GDM_CUSTOM_CONF="$gdm_file" || return 1
  printf '[daemon]\nAutomaticLoginEnable=1\nAutomaticLogin=testuser\n' >"$gdm_file"
  assert_dm_match "gdm-enabled-numeric-1" gdm GDM_CUSTOM_CONF="$gdm_file" || return 1
  printf '[daemon]\nAutomaticLoginEnable=0\nAutomaticLogin=testuser\n' >"$gdm_file"
  assert_dm_none "gdm-disabled-numeric-0" gdm.service GDM_CUSTOM_CONF="$gdm_file" || return 1

  # 8. LXDM ([base] autologin=, ignoring comments).
  printf '[base]\n# autologin=otheruser\nautologin=testuser\n' >"$lxdm_file"
  assert_dm_match "lxdm-enabled" lxdm LXDM_CONF="$lxdm_file" || return 1
  printf '[base]\n# autologin=testuser\n' >"$lxdm_file"
  assert_dm_none "lxdm-commented" lxdm.service LXDM_CONF="$lxdm_file" || return 1
)
if pf_dm_auto_out="$(pf_dm_autologin_case 2>&1)"; then
  pass "install.sh --preflight and --preflight --json match the current user's display-manager autologin and limit handover advice to shared installs"
else
  fail "install.sh --preflight display-manager autologin: $pf_dm_auto_out"
fi

# --preflight and --preflight --json prefer an enabled display manager's default/autologin session
# (or user-owned regular ~/.dmrc fallback) when it maps to a detected desktop or ready custom session.
pf_dm_session_case() (
  local root="$preflight_dir/dm_session_fixtures"
  local home="$root/home" bin="$root/bin" sess="$root/sess"
  local sddm_dir="$root/sddm.conf.d" sddm_file="$root/sddm.conf"
  local lightdm_dir="$root/lightdm.conf.d" lightdm_file="$root/lightdm.conf" gdm_file="$root/custom.conf" lxdm_file="$root/lxdm.conf"
  local dm_state="$root/disabled-display-managers"
  local out="" js="" rc=0 jrc=0 err="" want_detail=""
  rm -rf "$root"
  mkdir -p "$home" "$bin" "$sddm_dir" "$root/empty-sddm.d" "$lightdm_dir" "$root/empty-lightdm.d" \
    "$root/empty_sess/usr/share/xsessions" \
    "$root/empty_sess/usr/share/wayland-sessions" \
    "$sess/usr/share/wayland-sessions" "$sess/usr/share/xsessions" "$sess/usr/bin"
  : >"$preflight_log"

  cat >"$bin/pacman" <<'EOF'
#!/bin/sh
if [ "${1:-}" = "-T" ] && [ -n "${PREFLIGHT_PKGS:-}" ]; then
  case " ${PREFLIGHT_PKGS} " in
    *" ${3:-} "*) exit 0 ;;
  esac
fi
exit 1
EOF
  printf '#!/bin/sh\nexit 0\n' >"$bin/startx"
  chmod +x "$bin/pacman" "$bin/startx"

  printf '#!/bin/sh\nexit 0\n' >"$sess/usr/bin/fake-alpha"
  printf '#!/bin/sh\nexit 0\n' >"$sess/usr/bin/fake-hyprland"
  chmod +x "$sess/usr/bin/fake-alpha" "$sess/usr/bin/fake-hyprland"
  printf '%s\n' '[Desktop Entry]' 'Name=Alpha WM' 'Exec=/usr/bin/fake-alpha' \
    >"$sess/usr/share/wayland-sessions/alpha.desktop"
  printf '%s\n' '[Desktop Entry]' 'Name=Hyprland' 'Exec=/usr/bin/fake-hyprland' \
    >"$sess/usr/share/wayland-sessions/hyprland.desktop"

  run_pf_sess() {
    local mode="$1" dm="$2" pkgs="$3"
    shift 3
    local -a base_env=(
      HOME="$home" USER=testuser PATH="$bin:$preflight_bin"
      PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKGS="$pkgs" PREFLIGHT_DM="$dm"
      "${preflight_env[@]}"
      DM_STATE_FILE="$dm_state"
      SESSION_ROOT="$root/empty_sess"
      SDDM_CONF_DIRS="$root/empty-sddm.d" SDDM_CONF="$root/no-sddm.conf"
      LIGHTDM_CONF_DIRS="$root/empty-lightdm.d" LIGHTDM_CONF="$root/no-lightdm.conf"
      GDM_CUSTOM_CONF="$root/no-gdm.conf"
      LXDM_CONF="$root/no-lxdm.conf"
    )
    if [[ "$mode" == json ]]; then
      env -i "${base_env[@]}" "$@" \
        "$preflight_bash" "$REPO_ROOT/install.sh" --preflight --json 2>"$root/json.err"
    else
      env -i "${base_env[@]}" "$@" \
        "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1
    fi
  }

  assert_dm_sess_builtin() {
    local label="$1" dm="$2" want_id="$3" pkgs="$4"
    shift 4
    want_detail="$dm starts $want_id — suggested --de $want_id"
    rc=0 jrc=0
    out="$(run_pf_sess prose "${dm}.service" "$pkgs" "$@")" || rc=$?
    js="$(run_pf_sess json "${dm}.service" "$pkgs" "$@")" || jrc=$?
    err="$(cat "$root/json.err" 2>/dev/null || true)"
    if [[ $rc -ne 0 || $jrc -ne 0 || -n "$err" || -s "$preflight_log" ||
      "$out" != *"Display manager session: $want_detail"* ||
      "$out" != *"Next step: $CMD_INSTALL --dry-run --de $want_id"* ||
      "$out" != *"Preflight: PASS"* ]] ||
      ! JSON_OUT="$js" WANT_DM="$dm" WANT_ID="$want_id" WANT_DETAIL="$want_detail" \
        PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
d = json.loads(os.environ["JSON_OUT"])
dm, want_id = os.environ["WANT_DM"], os.environ["WANT_ID"]
assert d["ready"] is True and d["status"] == "pass" and d["warnings"] == 0, d
assert d["enabled_display_managers"] == [dm], d
assert d["display_manager_session"] == {"display_manager": dm, "id": want_id, "entry": None}, d
assert f"--dry-run --de {want_id}" in (d["next_step"] or ""), d
chk = {c["name"]: c for c in d["checks"]}["Display manager session"]
assert chk["status"] == "info" and chk["detail"] == os.environ["WANT_DETAIL"], chk
PY
    then
      echo "$label failed: rc=$rc/$jrc err=$err sudo=$(cat "$preflight_log") out=$out json=$js"
      return 1
    fi
  }

  assert_dm_sess_none() {
    local label="$1" dm_unit="$2" pkgs="$3" want_default="$4"
    shift 4
    rc=0 jrc=0
    out="$(run_pf_sess prose "$dm_unit" "$pkgs" "$@")" || rc=$?
    js="$(run_pf_sess json "$dm_unit" "$pkgs" "$@")" || jrc=$?
    err="$(cat "$root/json.err" 2>/dev/null || true)"
    if [[ $rc -ne 0 || $jrc -ne 0 || -n "$err" || -s "$preflight_log" ||
      "$out" == *"Display manager session"* || "$out" == *"Permission denied"* ||
      "$out" != *"Next step: $CMD_INSTALL --dry-run --de $want_default"* ||
      "$out" != *"Preflight: PASS"* ]] ||
      ! JSON_OUT="$js" WANT_DEFAULT="$want_default" PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
d = json.loads(os.environ["JSON_OUT"])
assert d["ready"] is True and d["status"] == "pass" and d["warnings"] == 0, d
assert d["display_manager_session"] is None, d
assert f"--dry-run --de {os.environ['WANT_DEFAULT']}" in (d["next_step"] or ""), d
assert all(c["name"] != "Display manager session" for c in d["checks"]), d["checks"]
PY
    then
      echo "$label failed: rc=$rc/$jrc err=$err sudo=$(cat "$preflight_log") out=$out json=$js"
      return 1
    fi
  }

  # 1. SDDM Session=i3.desktop with plasma+i3 detected -> next_step names --de i3, row present, JSON set.
  printf '[Autologin]\nSession=i3.desktop\n' >"$sddm_dir/autologin.conf"
  assert_dm_sess_builtin "sddm-i3-over-plasma" sddm i3 "plasma-desktop i3-wm" \
    SDDM_CONF_DIRS="$sddm_dir" SDDM_CONF="$root/no-sddm.conf" || return 1

  # 2. LightDM user-session, autologin-session gated on autologin-user, and [SeatDefaults].
  printf '[Seat:*]\nuser-session=i3.desktop\n' >"$lightdm_file"
  assert_dm_sess_builtin "lightdm-user-session-i3" lightdm i3 "plasma-desktop i3-wm" \
    LIGHTDM_CONF="$lightdm_file" || return 1

  printf '[Seat:*]\nautologin-user=testuser\nautologin-session=i3-with-shmlog.desktop\nuser-session=plasmawayland.desktop\n' >"$lightdm_file"
  assert_dm_sess_builtin "lightdm-autologin-session-beats-user" lightdm i3 "plasma-desktop i3-wm" \
    LIGHTDM_CONF="$lightdm_file" || return 1

  printf '[Seat:*]\nautologin-session=plasmawayland.desktop\nuser-session=i3.desktop\n' >"$lightdm_file"
  assert_dm_sess_builtin "lightdm-autologin-session-without-user-uses-user-session" lightdm i3 "plasma-desktop i3-wm" \
    LIGHTDM_CONF="$lightdm_file" || return 1

  printf '[Seat:*]\nautologin-session=i3.desktop\n' >"$lightdm_file"
  assert_dm_sess_none "lightdm-autologin-session-without-user-no-user-session" lightdm.service "plasma-desktop i3-wm" plasma \
    LIGHTDM_CONF="$lightdm_file" || return 1

  printf '[SeatDefaults]\nuser-session=LXDE.desktop\n' >"$lightdm_file"
  assert_dm_sess_builtin "lightdm-seatdefaults-lxde" lightdm lxde "plasma-desktop lxde-common" \
    LIGHTDM_CONF="$lightdm_file" || return 1

  # 2b. LightDM drop-ins, lightdm.conf override, [Seat:seat0] precedence, and symlinked drop-in dir.
  printf '[Seat:*]\nuser-session=i3.desktop\n' >"$lightdm_dir/50-session.conf"
  assert_dm_sess_builtin "lightdm-dropin-user-session-i3" lightdm i3 "plasma-desktop i3-wm" \
    LIGHTDM_CONF_DIRS="$lightdm_dir" || return 1

  printf '[Seat:*]\nuser-session=plasmawayland.desktop\n' >"$lightdm_dir/50-session.conf"
  printf '[Seat:*]\nuser-session=i3.desktop\n' >"$lightdm_file"
  assert_dm_sess_builtin "lightdm-conf-overrides-dropin-session" lightdm i3 "plasma-desktop i3-wm" \
    LIGHTDM_CONF_DIRS="$lightdm_dir" LIGHTDM_CONF="$lightdm_file" || return 1

  printf '[Seat:*]\nuser-session=plasmawayland.desktop\n[Seat:seat0]\nuser-session=i3.desktop\n' >"$lightdm_file"
  assert_dm_sess_builtin "lightdm-seat0-user-session-overrides-star" lightdm i3 "plasma-desktop i3-wm" \
    LIGHTDM_CONF="$lightdm_file" || return 1

  printf '[Seat:*]\nautologin-user=testuser\nautologin-session=plasmawayland.desktop\n[Seat:seat0]\nautologin-session=i3.desktop\n' >"$lightdm_file"
  assert_dm_sess_builtin "lightdm-seat0-autologin-session-overrides-star" lightdm i3 "plasma-desktop i3-wm" \
    LIGHTDM_CONF="$lightdm_file" || return 1

  printf '[Seat:*]\nautologin-user=testuser\nautologin-session=plasmawayland.desktop\nuser-session=i3.desktop\n[Seat:seat0]\nautologin-session=\n' >"$lightdm_file"
  assert_dm_sess_builtin "lightdm-seat0-empty-autologin-falls-back-user" lightdm i3 "plasma-desktop i3-wm" \
    LIGHTDM_CONF="$lightdm_file" || return 1

  printf '[Seat:*]\nautologin-user=testuser\nautologin-session=plasmawayland.desktop\nuser-session=i3.desktop\n[Seat:seat0]\nautologin-user=\n' >"$lightdm_file"
  assert_dm_sess_builtin "lightdm-seat0-cleared-autologin-user-uses-user-session" lightdm i3 "plasma-desktop i3-wm" \
    LIGHTDM_CONF="$lightdm_file" || return 1

  mkdir -p "$root/real-lightdm-sess.d"
  printf '[Seat:*]\nuser-session=i3.desktop\n' >"$root/real-lightdm-sess.d/50-session.conf"
  ln -s "$root/real-lightdm-sess.d" "$root/sym-lightdm-sess.d"
  assert_dm_sess_none "lightdm-symlink-dir-session" lightdm.service "plasma-desktop i3-wm" plasma \
    LIGHTDM_CONF_DIRS="$root/sym-lightdm-sess.d" || return 1

  # 3. Direct mapping table check across all built-in stems and non-portable rejections.
  local pair raw_stem want_id got_id="" got_entry=""
  local -a _CUSTOM_SESSION_ENTRIES=()
  for pair in \
    plasma:plasma plasmax11:plasma plasmawayland.desktop:plasma \
    gnome:gnome gnome-xorg:gnome gnome-wayland.desktop:gnome \
    budgie-desktop.desktop:budgie budgie:budgie \
    LXDE.desktop:lxde lxde:lxde \
    cinnamon:cinnamon cinnamon2d.desktop:cinnamon \
    i3:i3 i3-with-shmlog.desktop:i3 \
    xfce.desktop:xfce lxqt:lxqt mate.desktop:mate; do
    raw_stem="${pair%%:*}"
    want_id="${pair#*:}"
    printf '[Autologin]\nSession=%s\n' "$raw_stem" >"$sddm_file"
    if ! HOME="$home" SDDM_CONF_DIRS="$root/empty-sddm.d" SDDM_CONF="$sddm_file" \
      dm_default_session sddm got_id got_entry || [[ "$got_id" != "$want_id" || -n "$got_entry" ]]; then
      echo "mapping failed for $raw_stem: got_id=$got_id want_id=$want_id got_entry=$got_entry"
      return 1
    fi
  done
  for raw_stem in 'i3;evil' '../i3' '/usr/share/xsessions/i3.desktop' '-i3' '.desktop' 'unknown-wm.desktop'; do
    printf '[Autologin]\nSession=%s\n' "$raw_stem" >"$sddm_file"
    if HOME="$home" SDDM_CONF_DIRS="$root/empty-sddm.d" SDDM_CONF="$sddm_file" \
      dm_default_session sddm got_id got_entry; then
      echo "expected rejection for $raw_stem, got id=$got_id entry=$got_entry"
      return 1
    fi
  done
  rm -f "$sddm_file"

  # 4. GDM and LXDM contribute only through a user-owned regular ~/.dmrc (not GDM_CUSTOM_CONF/LXDM_CONF).
  printf '[Desktop]\nSession=i3.desktop\n' >"$gdm_file"
  printf '[Desktop]\nSession=i3.desktop\n' >"$lxdm_file"
  assert_dm_sess_none "gdm-ignores-custom-conf" gdm.service "plasma-desktop i3-wm" plasma \
    GDM_CUSTOM_CONF="$gdm_file" || return 1
  assert_dm_sess_none "lxdm-ignores-lxdm-conf" lxdm.service "plasma-desktop i3-wm" plasma \
    LXDM_CONF="$lxdm_file" || return 1

  printf '[Desktop]\nSession=i3.desktop\n' >"$home/.dmrc"
  assert_dm_sess_builtin "gdm-dmrc-fallback" gdm i3 "plasma-desktop i3-wm" \
    GDM_CUSTOM_CONF="$gdm_file" || return 1
  assert_dm_sess_builtin "lxdm-dmrc-fallback" lxdm i3 "plasma-desktop i3-wm" \
    LXDM_CONF="$lxdm_file" || return 1
  rm -f "$home/.dmrc"

  # 5. Ready custom session match (both alone with another custom session and alongside built-in plasma).
  local hypr_entry="$sess/usr/share/wayland-sessions/hyprland.desktop"
  printf '[Autologin]\nSession=hyprland.desktop\n' >"$sddm_dir/autologin.conf"
  local custom_pkgs
  for custom_pkgs in "" "plasma-desktop"; do
    rc=0 jrc=0
    out="$(run_pf_sess prose sddm.service "$custom_pkgs" \
      SESSION_ROOT="$sess" SDDM_CONF_DIRS="$sddm_dir" SDDM_CONF="$root/no-sddm.conf")" || rc=$?
    js="$(run_pf_sess json sddm.service "$custom_pkgs" \
      SESSION_ROOT="$sess" SDDM_CONF_DIRS="$sddm_dir" SDDM_CONF="$root/no-sddm.conf")" || jrc=$?
    err="$(cat "$root/json.err" 2>/dev/null || true)"
    if [[ $rc -ne 0 || $jrc -ne 0 || -n "$err" || -s "$preflight_log" ||
      "$out" != *"Display manager session: sddm starts hyprland — suggested --install-session $hypr_entry --wayland"* ||
      "$out" != *"Next step: $CMD_INSTALL --install-session $hypr_entry --wayland --dry-run"* ]] ||
      ! JSON_OUT="$js" WANT_ENTRY="$hypr_entry" PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
d = json.loads(os.environ["JSON_OUT"])
entry = os.environ["WANT_ENTRY"]
assert d["ready"] is True and d["status"] == "pass" and d["warnings"] == 0, d
assert d["display_manager_session"] == {"display_manager": "sddm", "id": "hyprland", "entry": entry}, d
assert f"--install-session {entry} --wayland --dry-run" in (d["next_step"] or ""), d
chk = {c["name"]: c for c in d["checks"]}["Display manager session"]
assert chk["status"] == "info" and entry in chk["detail"], chk
PY
    then
      echo "sddm-custom-hyprland (pkgs='$custom_pkgs') failed: rc=$rc/$jrc err=$err out=$out json=$js"
      return 1
    fi
  done

  # 6. Unknown session, un-detected built-in, symlinked ~/.dmrc, symlinked/unreadable DM config, non-enabled DM.
  printf '[Autologin]\nSession=unknown-wm.desktop\n' >"$sddm_dir/autologin.conf"
  assert_dm_sess_none "sddm-unknown-session" sddm.service "plasma-desktop i3-wm" plasma \
    SDDM_CONF_DIRS="$sddm_dir" SDDM_CONF="$root/no-sddm.conf" || return 1

  printf '[Autologin]\nSession=xfce.desktop\n' >"$sddm_dir/autologin.conf"
  assert_dm_sess_none "sddm-uninstalled-builtin" sddm.service "plasma-desktop i3-wm" plasma \
    SDDM_CONF_DIRS="$sddm_dir" SDDM_CONF="$root/no-sddm.conf" || return 1

  printf '[Desktop]\nSession=i3.desktop\n' >"$root/real-dmrc"
  ln -s "$root/real-dmrc" "$home/.dmrc"
  assert_dm_sess_none "symlinked-dmrc-gdm" gdm.service "plasma-desktop i3-wm" plasma || return 1
  assert_dm_sess_none "symlinked-dmrc-sddm" sddm.service "plasma-desktop i3-wm" plasma || return 1
  rm -f "$home/.dmrc"

  rm -f "$sddm_dir"/*.conf
  printf '[Autologin]\nSession=i3.desktop\n' >"$root/real-sddm-sess.conf"
  ln -s "$root/real-sddm-sess.conf" "$sddm_dir/autologin.conf"
  assert_dm_sess_none "sddm-symlink-session-conf" sddm.service "plasma-desktop i3-wm" plasma \
    SDDM_CONF_DIRS="$sddm_dir" SDDM_CONF="$root/no-sddm.conf" || return 1
  rm -f "$sddm_dir/autologin.conf"

  if [[ $EUID -ne 0 ]]; then
    printf '[Seat:*]\nuser-session=i3.desktop\n' >"$lightdm_file"
    chmod 000 "$lightdm_file"
    assert_dm_sess_none "lightdm-unreadable-conf" lightdm.service "plasma-desktop i3-wm" plasma \
      LIGHTDM_CONF="$lightdm_file" || {
      chmod 600 "$lightdm_file"
      return 1
    }
    chmod 600 "$lightdm_file"
  fi

  printf '[Autologin]\nSession=i3.desktop\n' >"$sddm_dir/autologin.conf"
  printf '[Desktop]\nSession=i3.desktop\n' >"$home/.dmrc"
  assert_dm_sess_none "non-enabled-dm-none" "" "plasma-desktop i3-wm" plasma \
    SDDM_CONF_DIRS="$sddm_dir" SDDM_CONF="$root/no-sddm.conf" || return 1
  rm -f "$home/.dmrc"
  assert_dm_sess_none "non-enabled-dm-other" lightdm.service "plasma-desktop i3-wm" plasma \
    SDDM_CONF_DIRS="$sddm_dir" SDDM_CONF="$root/no-sddm.conf" || return 1

  # Trace check: with no enabled DM, neither dm_autologin_user nor dm_default_session is called.
  local trace_file="$root/no_dm_sess.trace"
  env -i HOME="$home" USER=testuser PATH="$bin:$preflight_bin" \
    PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKGS="plasma-desktop i3-wm" PREFLIGHT_DM="" \
    "${preflight_env[@]}" DM_STATE_FILE="$dm_state" SESSION_ROOT="$root/empty_sess" \
    SDDM_CONF_DIRS="$sddm_dir" SDDM_CONF="$root/no-sddm.conf" \
    LIGHTDM_CONF_DIRS="$root/empty-lightdm.d" LIGHTDM_CONF="$root/no-lightdm.conf" \
    GDM_CUSTOM_CONF="$root/no-gdm.conf" LXDM_CONF="$root/no-lxdm.conf" \
    PS4='+ ' "$preflight_bash" -x "$REPO_ROOT/install.sh" --preflight >/dev/null 2>"$trace_file" || return 1
  if grep -Eq 'dm_autologin_user|dm_default_session' "$trace_file"; then
    echo "no-dm trace unexpectedly called dm_autologin_user or dm_default_session"
    return 1
  fi
)
if pf_dm_sess_out="$(pf_dm_session_case 2>&1)"; then
  pass "install.sh --preflight and --preflight --json prefer enabled display-manager default session (built-in, custom, ~/.dmrc fallback, safety checks)"
else
  fail "install.sh --preflight display-manager session: $pf_dm_sess_out"
fi

# --preflight (prose and --json) and --guided name the unfinished install (with saved choices,
# replacing --update when install-pending differs, or without saved choices for an unfinished
# first install) and stay byte-identical with no marker, update=1, same-desktop, invalid, or symlink.
pf_install_pending_case() (
  local root="$preflight_dir/install_pending_fixtures"
  local home="$root/home" state="$root/state" bin="$root/bin" sess="$root/sess" sddm_dir="$root/sddm.conf.d"
  local choices="$state/lightxdm/install-choices" pending="$state/lightxdm/install-pending"
  local hypr_entry="$sess/usr/share/wayland-sessions/hyprland.desktop"
  local out="" js="" guided_out="" base_out="" base_js="" base_guided=""
  local rc=0 jrc=0 grc=0 err="" want_existing="" want_next="" pending_before=""
  rm -rf "$root"
  mkdir -p "$home" "$state/lightxdm" "$bin" "$sddm_dir" "$root/empty-sddm.d" "$root/empty-lightdm.d" \
    "$root/empty_sess/usr/share/xsessions" "$root/empty_sess/usr/share/wayland-sessions" \
    "$sess/usr/share/wayland-sessions" "$sess/usr/share/xsessions" "$sess/usr/bin"
  : >"$preflight_log"

  cat >"$bin/pacman" <<'EOF'
#!/bin/sh
if [ "${1:-}" = "-T" ] && [ -n "${PREFLIGHT_PKGS:-}" ]; then
  case " ${PREFLIGHT_PKGS} " in
    *" ${3:-} "*) exit 0 ;;
  esac
fi
exit 1
EOF
  printf '#!/bin/sh\nexit 0\n' >"$bin/startx"
  chmod +x "$bin/pacman" "$bin/startx"

  printf '#!/bin/sh\nexit 0\n' >"$sess/usr/bin/fake-hyprland"
  chmod +x "$sess/usr/bin/fake-hyprland"
  printf '%s\n' '[Desktop Entry]' 'Name=Hyprland' 'Exec=/usr/bin/fake-hyprland' >"$hypr_entry"
  printf '[Autologin]\nSession=hyprland.desktop\n' >"$sddm_dir/autologin.conf"

  run_pf_pend() {
    local mode="$1" pkgs="$2" shell_path="$3" dm="$4"
    shift 4
    local -a base_env=(
      HOME="$home" XDG_STATE_HOME="$state" USER=testuser PATH="$bin:$preflight_bin"
      PREFLIGHT_SHELL="$shell_path" PREFLIGHT_PKGS="$pkgs" PREFLIGHT_DM="$dm"
      "${preflight_env[@]}"
      SESSION_ROOT="$root/empty_sess"
      SDDM_CONF_DIRS="$root/empty-sddm.d" SDDM_CONF="$root/no-sddm.conf"
      LIGHTDM_CONF_DIRS="$root/empty-lightdm.d" LIGHTDM_CONF="$root/no-lightdm.conf"
      GDM_CUSTOM_CONF="$root/no-gdm.conf"
      LXDM_CONF="$root/no-lxdm.conf"
    )
    if [[ "$mode" == json ]]; then
      env -i "${base_env[@]}" "$@" \
        "$preflight_bash" "$REPO_ROOT/install.sh" --preflight --json 2>"$root/json.err"
    elif [[ "$mode" == guided ]]; then
      printf 'q\n' | env -i "${base_env[@]}" "$@" \
        "$preflight_bash" "$REPO_ROOT/install.sh" --guided --dry-run 2>&1
    else
      env -i "${base_env[@]}" "$@" \
        "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1
    fi
  }

  assert_pf_pend() {
    local label="$1" pkgs="$2" shell_path="$3" dm="$4" want_ex="$5" want_nx="$6"
    shift 6
    pending_before="$(<"$pending")"
    rc=0 jrc=0
    out="$(run_pf_pend prose "$pkgs" "$shell_path" "$dm" "$@")" || rc=$?
    js="$(run_pf_pend json "$pkgs" "$shell_path" "$dm" "$@")" || jrc=$?
    err="$(cat "$root/json.err" 2>/dev/null || true)"
    if [[ $rc -ne 0 || $jrc -ne 0 || -n "$err" || -s "$preflight_log" ||
      ! -f "$pending" || "$(<"$pending")" != "$pending_before" ||
      "$out" != *"Existing setup: $want_ex"* ||
      "$out" != *"Next step: $want_nx"* ||
      "$out" == *"--update --dry-run"* ||
      "$out" != *"Preflight: PASS"* ]] ||
      ! JSON_OUT="$js" WANT_EX="$want_ex" WANT_NX="$want_nx" PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
raw = os.environ["JSON_OUT"]
assert "--update --dry-run" not in raw, raw
d = json.loads(raw)
assert d["ready"] is True, d
assert d["next_step"] == os.environ["WANT_NX"], (d["next_step"], os.environ["WANT_NX"])
chk = {c["name"]: c for c in d["checks"]}["Existing setup"]
assert chk == {"name": "Existing setup", "status": "info", "detail": os.environ["WANT_EX"]}, chk
PY
    then
      echo "$label failed: rc=$rc/$jrc err=$err sudo=$(cat "$preflight_log") out=$out json=$js"
      return 1
    fi
  }

  # 1. Baseline with saved de=xfce and no install-pending marker.
  printf 'de=xfce\nno_packages=1\n' >"$choices"
  rc=0 jrc=0 grc=0
  base_out="$(run_pf_pend prose "xfce4-session" /bin/bash "")" || rc=$?
  base_js="$(run_pf_pend json "xfce4-session" /bin/bash "")" || jrc=$?
  base_guided="$(run_pf_pend guided "xfce4-session" /bin/bash "")" || grc=$?
  err="$(cat "$root/json.err" 2>/dev/null || true)"
  if [[ $rc -ne 0 || $jrc -ne 0 || $grc -ne 0 || -n "$err" || -s "$preflight_log" ||
    "$base_out" != *"Existing setup: recorded for xfce — run: $CMD_INSTALL --update --dry-run (or $CMD_INSTALL --status / --doctor)"* ||
    "$base_out" != *"Next step: $CMD_INSTALL --update --dry-run   (or $CMD_INSTALL --dry-run --de xfce)"* ||
    "$base_guided" != *"Note: existing lightXDM setup detected for xfce (press 'q' to quit if you meant --update)."* ]]; then
    echo "baseline failed: rc=$rc/$jrc/$grc err=$err out=$base_out guided=$base_guided"
    return 1
  fi

  # 2. Built-in pending de=i3 (update=0) vs saved de=xfce (no_packages=1) across all three next_step branches, hook_flag, and --guided.
  printf 'de=i3\nupdate=0\nstarted=1700000000\n' >"$pending"
  want_existing="an install for de=i3 did not finish (saved: de=xfce) — finish: $CMD_INSTALL --de i3 --dry-run, or keep de=xfce: $CMD_INSTALL --de xfce --no-packages --dry-run"
  assert_pf_pend "builtin-detected-xfce" "xfce4-session" /bin/bash "" "$want_existing" \
    "$CMD_INSTALL --de i3 --dry-run   (or $CMD_INSTALL --dry-run --de xfce)" || return 1
  assert_pf_pend "builtin-detected-i3" "i3-wm" /bin/bash "" "$want_existing" \
    "$CMD_INSTALL --de i3 --dry-run   (or $CMD_INSTALL --de xfce --no-packages --dry-run)" || return 1
  assert_pf_pend "builtin-detected-zsh" "xfce4-session" /usr/bin/zsh "" "$want_existing" \
    "$CMD_INSTALL --de i3 --dry-run --setup-shell zsh   (or $CMD_INSTALL --dry-run --de xfce --setup-shell zsh)" || return 1
  assert_pf_pend "builtin-no-detected-bash" "" /bin/bash "" "$want_existing" \
    "$CMD_INSTALL --de i3 --dry-run   (or $CMD_INSTALL --list-sessions)" || return 1
  assert_pf_pend "builtin-no-detected-zsh" "" /usr/bin/zsh "" "$want_existing" \
    "$CMD_INSTALL --de i3 --dry-run --setup-shell zsh   (or $CMD_INSTALL --list-sessions)" || return 1
  assert_pf_pend "builtin-dm-custom-bash" "xfce4-session" /bin/bash "sddm.service" "$want_existing" \
    "$CMD_INSTALL --de i3 --dry-run   (or $CMD_INSTALL --install-session $hypr_entry --wayland --dry-run)" \
    SESSION_ROOT="$sess" SDDM_CONF_DIRS="$sddm_dir" || return 1
  assert_pf_pend "builtin-dm-custom-zsh" "xfce4-session" /usr/bin/zsh "sddm.service" "$want_existing" \
    "$CMD_INSTALL --de i3 --dry-run --setup-shell zsh   (or $CMD_INSTALL --install-session $hypr_entry --wayland --dry-run --setup-shell zsh)" \
    SESSION_ROOT="$sess" SDDM_CONF_DIRS="$sddm_dir" || return 1

  pending_before="$(<"$pending")"
  grc=0
  guided_out="$(run_pf_pend guided "xfce4-session" /bin/bash "")" || grc=$?
  if [[ $grc -ne 0 || -s "$preflight_log" || ! -f "$pending" || "$(<"$pending")" != "$pending_before" ||
    "$guided_out" != *"Note: an install for de=i3 did not finish (saved: de=xfce); press 'q' to quit and finish: $CMD_INSTALL --de i3, or keep de=xfce: $CMD_INSTALL --de xfce --no-packages."* ||
    "$guided_out" == *"--update"* ]]; then
    echo "guided builtin-pending failed: rc=$grc sudo=$(cat "$preflight_log") out=$guided_out"
    return 1
  fi

  # 3. Custom pending de=sway (update=0) vs built-in saved de=xfce (no_packages=1): finish uses install_de_command for sway, keep preserves xfce's saved flags.
  printf 'de=sway\nupdate=0\nstarted=1700000000\n' >"$pending"
  want_existing="an install for de=sway did not finish (saved: de=xfce) — finish: $CMD_INSTALL --no-packages --de sway --dry-run, or keep de=xfce: $CMD_INSTALL --de xfce --no-packages --dry-run"
  assert_pf_pend "custom-detected-xfce" "xfce4-session" /bin/bash "" "$want_existing" \
    "$CMD_INSTALL --no-packages --de sway --dry-run   (or $CMD_INSTALL --dry-run --de xfce)" || return 1
  assert_pf_pend "custom-no-detected" "" /bin/bash "" "$want_existing" \
    "$CMD_INSTALL --no-packages --de sway --dry-run   (or $CMD_INSTALL --list-sessions)" || return 1
  grc=0
  guided_out="$(run_pf_pend guided "xfce4-session" /bin/bash "")" || grc=$?
  if [[ $grc -ne 0 || -s "$preflight_log" || ! -f "$pending" ||
    "$guided_out" != *"Note: an install for de=sway did not finish (saved: de=xfce); press 'q' to quit and finish: $CMD_INSTALL --no-packages --de sway, or keep de=xfce: $CMD_INSTALL --de xfce --no-packages."* ||
    "$guided_out" == *"--update"* ]]; then
    echo "guided custom-pending failed: rc=$grc out=$guided_out"
    return 1
  fi

  # 4. Built-in pending de=i3 (update=0) vs custom saved de=sway (no_packages=1) keeps saved_install_args order.
  printf 'de=sway\nno_packages=1\n' >"$choices"
  printf 'de=i3\nupdate=0\nstarted=1700000000\n' >"$pending"
  want_existing="an install for de=i3 did not finish (saved: de=sway) — finish: $CMD_INSTALL --de i3 --dry-run, or keep de=sway: $CMD_INSTALL --de sway --no-packages --dry-run"
  assert_pf_pend "custom-saved-detected-i3" "i3-wm" /bin/bash "" "$want_existing" \
    "$CMD_INSTALL --de i3 --dry-run   (or $CMD_INSTALL --de sway --no-packages --dry-run)" || return 1

  # 4b. Saved --no-keyring, no-flags built-in, and custom keyring=kwallet (without no_packages=1) propagate to --preflight and --guided.
  printf 'de=xfce\nno_packages=1\nno_keyring=1\n' >"$choices"
  want_existing="an install for de=i3 did not finish (saved: de=xfce) — finish: $CMD_INSTALL --de i3 --dry-run, or keep de=xfce: $CMD_INSTALL --de xfce --no-packages --no-keyring --dry-run"
  assert_pf_pend "builtin-saved-no-keyring" "i3-wm" /bin/bash "" "$want_existing" \
    "$CMD_INSTALL --de i3 --dry-run   (or $CMD_INSTALL --de xfce --no-packages --no-keyring --dry-run)" || return 1
  grc=0
  guided_out="$(run_pf_pend guided "xfce4-session" /bin/bash "")" || grc=$?
  if [[ $grc -ne 0 || -s "$preflight_log" ||
    "$guided_out" != *"Note: an install for de=i3 did not finish (saved: de=xfce); press 'q' to quit and finish: $CMD_INSTALL --de i3, or keep de=xfce: $CMD_INSTALL --de xfce --no-packages --no-keyring."* ]]; then
    echo "guided no-keyring failed: rc=$grc out=$guided_out"
    return 1
  fi

  printf 'de=xfce\n' >"$choices"
  want_existing="an install for de=i3 did not finish (saved: de=xfce) — finish: $CMD_INSTALL --de i3 --dry-run, or keep de=xfce: $CMD_INSTALL --de xfce --dry-run"
  assert_pf_pend "builtin-saved-no-flags" "i3-wm" /bin/bash "" "$want_existing" \
    "$CMD_INSTALL --de i3 --dry-run   (or $CMD_INSTALL --de xfce --dry-run)" || return 1
  grc=0
  guided_out="$(run_pf_pend guided "xfce4-session" /bin/bash "")" || grc=$?
  if [[ $grc -ne 0 || -s "$preflight_log" ||
    "$guided_out" != *"Note: an install for de=i3 did not finish (saved: de=xfce); press 'q' to quit and finish: $CMD_INSTALL --de i3, or keep de=xfce: $CMD_INSTALL --de xfce."* ]]; then
    echo "guided no-flags failed: rc=$grc out=$guided_out"
    return 1
  fi

  printf 'de=sway\nkeyring=kwallet\n' >"$choices"
  want_existing="an install for de=i3 did not finish (saved: de=sway) — finish: $CMD_INSTALL --de i3 --dry-run, or keep de=sway: $CMD_INSTALL --de sway --no-packages --keyring kwallet --dry-run"
  assert_pf_pend "custom-saved-kwallet" "i3-wm" /bin/bash "" "$want_existing" \
    "$CMD_INSTALL --de i3 --dry-run   (or $CMD_INSTALL --de sway --no-packages --keyring kwallet --dry-run)" || return 1
  grc=0
  guided_out="$(run_pf_pend guided "xfce4-session" /bin/bash "")" || grc=$?
  if [[ $grc -ne 0 || -s "$preflight_log" ||
    "$guided_out" != *"Note: an install for de=i3 did not finish (saved: de=sway); press 'q' to quit and finish: $CMD_INSTALL --de i3, or keep de=sway: $CMD_INSTALL --de sway --no-packages --keyring kwallet."* ]]; then
    echo "guided custom-kwallet failed: rc=$grc out=$guided_out"
    return 1
  fi
  printf 'de=xfce\nno_packages=1\n' >"$choices"

  # 5. update=1 pending, same-desktop pending, and symlinked pending stay byte-identical to baseline.
  local unchanged_case=""
  for unchanged_case in update1 same_de symlink; do
    rm -f -- "$pending"
    case "$unchanged_case" in
      update1) printf 'de=i3\nupdate=1\nstarted=1700000001\n' >"$pending" ;;
      same_de) printf 'de=xfce\nupdate=0\nstarted=1700000002\n' >"$pending" ;;
      symlink)
        printf 'de=i3\nupdate=0\nstarted=1700000003\n' >"$root/outside_pending"
        ln -s "$root/outside_pending" "$pending"
        ;;
    esac
    rc=0 jrc=0 grc=0
    out="$(run_pf_pend prose "xfce4-session" /bin/bash "")" || rc=$?
    js="$(run_pf_pend json "xfce4-session" /bin/bash "")" || jrc=$?
    guided_out="$(run_pf_pend guided "xfce4-session" /bin/bash "")" || grc=$?
    err="$(cat "$root/json.err" 2>/dev/null || true)"
    if [[ $rc -ne 0 || $jrc -ne 0 || $grc -ne 0 || -n "$err" || -s "$preflight_log" ||
      "$out" != "$base_out" || "$js" != "$base_js" || "$guided_out" != "$base_guided" ]]; then
      echo "unchanged-$unchanged_case drifted: rc=$rc/$jrc/$grc err=$err out=[$out] want=[$base_out] js=[$js] want_js=[$base_js] guided=[$guided_out] want_guided=[$base_guided]"
      return 1
    fi
  done

  # 6. Baseline with no install-choices and no install-pending marker.
  rm -f -- "$choices" "$pending"
  local noc_out="" noc_js="" noc_guided="" noc_next="$CMD_INSTALL --dry-run --de xfce   (or $CMD_INSTALL)"
  rc=0 jrc=0 grc=0
  noc_out="$(run_pf_pend prose "xfce4-session" /bin/bash "")" || rc=$?
  noc_js="$(run_pf_pend json "xfce4-session" /bin/bash "")" || jrc=$?
  noc_guided="$(run_pf_pend guided "xfce4-session" /bin/bash "")" || grc=$?
  err="$(cat "$root/json.err" 2>/dev/null || true)"
  if [[ $rc -ne 0 || $jrc -ne 0 || $grc -ne 0 || -n "$err" || -s "$preflight_log" ||
    "$noc_out" == *"Existing setup:"* ||
    "$noc_out" != *"Next step: $noc_next"* ||
    "$noc_out" != *"Preflight: PASS"* ||
    "$noc_guided" == *"did not finish"* ]] ||
    ! JSON_OUT="$noc_js" WANT_NX="$noc_next" PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
d = json.loads(os.environ["JSON_OUT"])
assert d["ready"] is True and d["status"] == "pass" and d["blockers"] == 0 and d["warnings"] == 0, d
assert d["next_step"] == os.environ["WANT_NX"], (d["next_step"], os.environ["WANT_NX"])
assert all(c["name"] != "Existing setup" for c in d["checks"]), d["checks"]
PY
  then
    echo "no-choices baseline failed: rc=$rc/$jrc/$grc err=$err out=$noc_out json=$noc_js guided=$noc_guided"
    return 1
  fi

  assert_pf_first_pend() {
    local label="$1" want_ex="$2" want_note="$3"
    pending_before="$(<"$pending")"
    rc=0 jrc=0 grc=0
    out="$(run_pf_pend prose "xfce4-session" /bin/bash "")" || rc=$?
    js="$(run_pf_pend json "xfce4-session" /bin/bash "")" || jrc=$?
    guided_out="$(run_pf_pend guided "xfce4-session" /bin/bash "")" || grc=$?
    err="$(cat "$root/json.err" 2>/dev/null || true)"
    if [[ $rc -ne 0 || $jrc -ne 0 || $grc -ne 0 || -n "$err" || -s "$preflight_log" ||
      ! -f "$pending" || "$(<"$pending")" != "$pending_before" ||
      "$out" != *"Existing setup: $want_ex"* ||
      "$out" == *"choices file present"* ||
      "$out" != *"Next step: $noc_next"* ||
      "$out" != *"Preflight: PASS"* ||
      "$guided_out" != *"--- lightXDM Guided Onboarding ---"*"Note: $want_note"*"Step 1 — Select a desktop or custom session:"* ]] ||
      ! JSON_OUT="$js" WANT_EX="$want_ex" WANT_NX="$noc_next" PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
d = json.loads(os.environ["JSON_OUT"])
assert d["ready"] is True and d["status"] == "pass" and d["blockers"] == 0 and d["warnings"] == 0, d
assert d["next_step"] == os.environ["WANT_NX"], (d["next_step"], os.environ["WANT_NX"])
rows = [c for c in d["checks"] if c["name"] == "Existing setup"]
assert rows == [{"name": "Existing setup", "status": "info", "detail": os.environ["WANT_EX"]}], rows
PY
    then
      echo "$label failed: rc=$rc/$jrc/$grc err=$err sudo=$(cat "$preflight_log") out=$out json=$js guided=$guided_out"
      return 1
    fi
  }

  # 7. Unfinished first install (update=0) with no install-choices (built-in and custom ids) and with no-de install-choices.
  printf 'de=i3\nupdate=0\nstarted=1700000010\n' >"$pending"
  assert_pf_first_pend "first-builtin" \
    "an install for de=i3 did not finish — finish: $CMD_INSTALL --de i3 --dry-run" \
    "an install for de=i3 did not finish; press 'q' to quit and finish: $CMD_INSTALL --de i3." || return 1

  printf 'de=sway\nupdate=0\nstarted=1700000011\n' >"$pending"
  assert_pf_first_pend "first-custom" \
    "an install for de=sway did not finish — finish: $CMD_INSTALL --no-packages --de sway --dry-run" \
    "an install for de=sway did not finish; press 'q' to quit and finish: $CMD_INSTALL --no-packages --de sway." || return 1

  printf 'no_packages=1\n' >"$choices"
  printf 'de=i3\nupdate=0\nstarted=1700000012\n' >"$pending"
  assert_pf_first_pend "first-no-de-choices" \
    "an install for de=i3 did not finish — finish: $CMD_INSTALL --de i3 --dry-run" \
    "an install for de=i3 did not finish; press 'q' to quit and finish: $CMD_INSTALL --de i3." || return 1
  rm -f -- "$choices"

  # 8. Unsafe HOME appends home_wait; unwritable state dir (choices_path_ok=0) suppresses the Existing setup row.
  want_existing="an install for de=i3 did not finish — finish: $CMD_INSTALL --de i3 --dry-run once the Home directory check passes"
  rc=0 jrc=0
  out="$(run_pf_pend prose "xfce4-session" /bin/bash "" HOME="$root/missing_home")" || rc=$?
  js="$(run_pf_pend json "xfce4-session" /bin/bash "" HOME="$root/missing_home")" || jrc=$?
  err="$(cat "$root/json.err" 2>/dev/null || true)"
  if [[ $rc -ne 1 || $jrc -ne 1 || -n "$err" || -s "$preflight_log" ||
    "$out" != *"Existing setup: $want_existing"* ]] ||
    ! JSON_OUT="$js" WANT_EX="$want_existing" PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
d = json.loads(os.environ["JSON_OUT"])
assert d["ready"] is False and d["blockers"] == 1 and d["warnings"] == 0, d
rows = [c for c in d["checks"] if c["name"] == "Existing setup"]
assert rows == [{"name": "Existing setup", "status": "info", "detail": os.environ["WANT_EX"]}], rows
PY
  then
    echo "first-unsafe-home failed: rc=$rc/$jrc err=$err out=$out json=$js"
    return 1
  fi

  if [[ $EUID -ne 0 ]]; then
    chmod 0500 "$state/lightxdm"
    rc=0 jrc=0
    out="$(run_pf_pend prose "xfce4-session" /bin/bash "")" || rc=$?
    js="$(run_pf_pend json "xfce4-session" /bin/bash "")" || jrc=$?
    chmod 0755 "$state/lightxdm"
    err="$(cat "$root/json.err" 2>/dev/null || true)"
    if [[ $rc -ne 1 || $jrc -ne 1 || -n "$err" || -s "$preflight_log" ||
      "$out" != *"State directory: FAIL"* || "$out" == *"Existing setup:"* ]] ||
      ! JSON_OUT="$js" PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
d = json.loads(os.environ["JSON_OUT"])
assert d["ready"] is False and d["blockers"] == 1 and d["warnings"] == 0, d
assert any(c["name"] == "State directory" and c["status"] == "fail" for c in d["checks"]), d["checks"]
assert all(c["name"] != "Existing setup" for c in d["checks"]), d["checks"]
PY
    then
      echo "first-unwritable-state failed: rc=$rc/$jrc err=$err out=$out json=$js"
      return 1
    fi
  fi

  # 8b. Symlinked install-choices with an unfinished first-install marker (update=0) keeps the symlink-ignored Existing setup row.
  printf 'de=xfce\n' >"$root/outside_choices"
  ln -s "$root/outside_choices" "$choices"
  pending_before=$'de=i3\nupdate=0\nstarted=1700000016\n'
  printf '%s' "$pending_before" >"$pending"
  want_existing="symlink ignored at $choices — inspect with: $CMD_INSTALL --status"
  rc=0 jrc=0
  out="$(run_pf_pend prose "xfce4-session" /bin/bash "")" || rc=$?
  js="$(run_pf_pend json "xfce4-session" /bin/bash "")" || jrc=$?
  err="$(cat "$root/json.err" 2>/dev/null || true)"
  rm -f -- "$choices" "$root/outside_choices"
  if [[ $rc -ne 0 || $jrc -ne 0 || -n "$err" || -s "$preflight_log" ||
    ! -f "$pending" || -L "$pending" ||
    $'\n'"$out"$'\n' != *$'\n'"Existing setup: $want_existing"$'\n'* ||
    "$out" == *"did not finish"* || "$js" == *"did not finish"* ||
    "$out" != *"Next step: $noc_next"* ||
    "$out" != *"Preflight: PASS"* ]] ||
    ! printf '%s' "$pending_before" | cmp -s -- "$pending" - ||
    ! JSON_OUT="$js" WANT_EX="$want_existing" WANT_NX="$noc_next" PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
raw = os.environ["JSON_OUT"]
assert "did not finish" not in raw, raw
d = json.loads(raw)
assert d["ready"] is True and d["status"] == "pass" and d["blockers"] == 0 and d["warnings"] == 0, d
assert d["next_step"] == os.environ["WANT_NX"], (d["next_step"], os.environ["WANT_NX"])
rows = [c for c in d["checks"] if c["name"] == "Existing setup"]
assert rows == [{"name": "Existing setup", "status": "info", "detail": os.environ["WANT_EX"]}], rows
PY
  then
    echo "first-symlinked-choices failed: rc=$rc/$jrc err=$err sudo=$(cat "$preflight_log") out=$out json=$js"
    return 1
  fi

  # 9. Without install-choices, update=1, invalid de, and symlinked pending stay byte-identical to the no-choices baseline.
  for unchanged_case in update1 bad_de symlink; do
    rm -f -- "$pending"
    case "$unchanged_case" in
      update1) printf 'de=i3\nupdate=1\nstarted=1700000013\n' >"$pending" ;;
      bad_de) printf 'de=x/../y\nupdate=0\nstarted=1700000014\n' >"$pending" ;;
      symlink)
        printf 'de=i3\nupdate=0\nstarted=1700000015\n' >"$root/outside_pending"
        ln -s "$root/outside_pending" "$pending"
        ;;
    esac
    rc=0 jrc=0 grc=0
    out="$(run_pf_pend prose "xfce4-session" /bin/bash "")" || rc=$?
    js="$(run_pf_pend json "xfce4-session" /bin/bash "")" || jrc=$?
    guided_out="$(run_pf_pend guided "xfce4-session" /bin/bash "")" || grc=$?
    err="$(cat "$root/json.err" 2>/dev/null || true)"
    if [[ $rc -ne 0 || $jrc -ne 0 || $grc -ne 0 || -n "$err" || -s "$preflight_log" ||
      "$out" != "$noc_out" || "$js" != "$noc_js" || "$guided_out" != "$noc_guided" ]]; then
      echo "first-unchanged-$unchanged_case drifted: rc=$rc/$jrc/$grc err=$err out=[$out] want=[$noc_out] js=[$js] want_js=[$noc_js] guided=[$guided_out] want_guided=[$noc_guided]"
      return 1
    fi
  done
)
if pf_pend_out="$(pf_install_pending_case 2>&1)"; then
  pass "install.sh --preflight (prose and --json) and --guided name unfinished installs with or without saved choices, and stay byte-identical for update=1, same-desktop, invalid, or symlinked markers"
else
  fail "install.sh --preflight/--guided install-pending: $pf_pend_out"
fi
rm -rf "$preflight_dir/install_pending_fixtures"

doctor_dir="$TMP_DIR/doctor_test"
doctor_home="$doctor_dir/home"
doctor_state="$doctor_dir/state"
doctor_bin="$doctor_dir/bin"
doctor_etc="$doctor_dir/etc"
doctor_root="$doctor_dir/sysroot"
rm -rf "$doctor_dir"
mkdir -p "$doctor_home/.config/lightxdm" "$doctor_state" "$doctor_bin" "$doctor_etc/pam.d" "$doctor_etc/lightxdm" "$doctor_etc/systemd/system" "$doctor_etc/getty@tty1.service.d" "$doctor_root/usr/bin" "$doctor_root/usr/lib/security"

ln -sf "$STUB_BIN/stat" "$doctor_bin/stat"
cat >"$doctor_bin/id" <<'EOF'
#!/bin/sh
case "${1:-}" in
  -un) echo testuser ;;
  -nG) echo "${PREFLIGHT_GROUPS:-testuser wheel}" ;;
  *) echo 1000 ;;
esac
EOF
cat >"$doctor_bin/sudo" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"${DOCTOR_SUDO_LOG:?}"
exit 1
EOF
cat >"$doctor_bin/systemctl" <<'EOF'
#!/usr/bin/env bash
case "${1:-}:${2:-}" in
  is-enabled:getty@tty1.service) printf '%s\n' "${FAKE_GETTY_STATE:-enabled}" ;;
  is-enabled:sddm.service) printf '%s\n' "${FAKE_SDDM_STATE:-disabled}" ;;
  is-enabled:lightdm.service) printf '%s\n' "${FAKE_LIGHTDM_STATE:-disabled}" ;;
  is-enabled:greetd.service) printf '%s\n' "${FAKE_GREETD_STATE:-disabled}" ;;
  list-unit-files:) printf 'getty@tty1.service enabled\nsddm.service disabled\nlightdm.service disabled\n' ;;
esac
EOF
cat >"$doctor_bin/getent" <<'EOF'
#!/usr/bin/env bash
if [[ "${1:-}" == passwd ]]; then
  if [[ -n "${DOCTOR_GETENT_FAIL_USER:-}" && "${2:-}" == "$DOCTOR_GETENT_FAIL_USER" ]]; then
    exit "${DOCTOR_GETENT_FAIL_RC:-2}"
  fi
  printf '%s:x:1000:1000::%s:%s\n' "${2:-testuser}" "${HOME:-/tmp}" "${FAKE_SHELL:-/bin/bash}"
fi
EOF
cat >"$doctor_bin/pacman" <<'EOF'
#!/usr/bin/env bash
case "${1:-}" in
  -Qqo) printf 'pambase\n' ;;
  -Qii) printf '%s [unmodified]\n' "${LOGIN_FILE:-/etc/pam.d/login}" ;;
esac
EOF
cat >"$doctor_bin/startx" <<'EOF'
#!/usr/bin/env bash
exit 0
EOF
cat >"$doctor_bin/startxfce4" <<'EOF'
#!/usr/bin/env bash
exit 0
EOF
# Shadows any real homectl: accounts are not homed unless DOCTOR_HOMECTL_HOMED=1.
cat >"$doctor_bin/homectl" <<'EOF'
#!/usr/bin/env bash
if [[ "${DOCTOR_HOMECTL_HOMED:-0}" == 1 && "$1" == inspect ]]; then
  echo "User $2 (60001)"
  exit 0
fi
exit 1
EOF
# Shadows any real chage: fails unless DOCTOR_CHAGE_LAST_CHANGE is set (never touches /etc/shadow).
cat >"$doctor_bin/chage" <<'EOF'
#!/usr/bin/env bash
if [[ "${DOCTOR_CHAGE_EXIT:-0}" != 0 ]]; then
  exit "$DOCTOR_CHAGE_EXIT"
fi
if [[ "${1:-}" == -l && "${2:-}" == testuser && -n "${DOCTOR_CHAGE_LAST_CHANGE+x}" ]]; then
  printf 'Last password change\t\t\t\t\t: %s\n' "$DOCTOR_CHAGE_LAST_CHANGE"
  exit 0
fi
exit 1
EOF
cat >"$doctor_root/usr/bin/gnome-session" <<'EOF'
#!/usr/bin/env bash
exit 0
EOF
touch "$doctor_root/usr/lib/security/pam_gnome_keyring.so"
cat >"$doctor_bin/locale" <<'EOF'
#!/usr/bin/env bash
if [[ "${1:-}" == "-a" ]]; then
  if [[ -n "${DOCTOR_LOCALE_A:-}" ]]; then
    printf '%s\n' "$DOCTOR_LOCALE_A"
  else
    printf 'C\nC.utf8\nPOSIX\nen_US.utf8\ntr_TR.utf8\n'
  fi
  exit 0
fi
exit 1
EOF
chmod +x "$doctor_bin/id" "$doctor_bin/sudo" "$doctor_bin/systemctl" "$doctor_bin/getent" "$doctor_bin/pacman" "$doctor_bin/startx" "$doctor_bin/startxfce4" "$doctor_bin/homectl" "$doctor_bin/chage" "$doctor_bin/locale" "$doctor_root/usr/bin/gnome-session"

run_doctor_cmd() {
  local -a doctor_runtime_env=(-u XDG_RUNTIME_DIR)
  if [[ -n "${DOCTOR_RUNTIME_DIR+x}" ]]; then
    doctor_runtime_env=(XDG_RUNTIME_DIR="$DOCTOR_RUNTIME_DIR")
  fi
  # DOCTOR_TIMEOUT bounds a run that could block on a FIFO launcher.
  ${DOCTOR_TIMEOUT:+timeout "$DOCTOR_TIMEOUT"} env -u SUDO_USER -u DISPLAY -u WAYLAND_DISPLAY \
    "${doctor_runtime_env[@]}" \
    HOME="$doctor_home" \
    USER="testuser" \
    XDG_STATE_HOME="$doctor_state" \
    SESSION_ROOT="$doctor_root" \
    LOGIN_FILE="$doctor_etc/pam.d/login" \
    GNOME_SESSION_TYPE_DEST="$doctor_etc/lightxdm/gnome-session-type.conf" \
    PAM_KEYRING_STATE="$doctor_etc/lightxdm/pam-keyring" \
    PAM_LOGIN_BASE_STATE="$doctor_etc/lightxdm/pam-login-base" \
    DM_STATE_FILE="${DOCTOR_DM_STATE_FILE:-$doctor_etc/lightxdm/disabled-display-managers}" \
    DISPLAY_MANAGER_LINK="$doctor_etc/systemd/system/display-manager.service" \
    AUTOLOGIN_DROPIN_DIR="$doctor_etc/getty@tty1.service.d" \
    DOCTOR_SUDO_LOG="$doctor_dir/sudo.log" \
    LOCALE_CONF="${DOCTOR_LOCALE_CONF:-$LOCALE_CONF}" \
    NVIDIA_DRM_MODESET="${DOCTOR_NVIDIA_DRM_MODESET:-$NVIDIA_DRM_MODESET}" \
    XAUTHORITY_FILE="${DOCTOR_XAUTHORITY_FILE:-${XAUTHORITY_FILE:-}}" \
    KERNEL_MODULES_DIR="${DOCTOR_KERNEL_MODULES_DIR:-$KERNEL_MODULES_DIR}" \
    KBD_MODEL_MAP="${DOCTOR_KBD_MODEL_MAP:-$KBD_MODEL_MAP}" \
    VCONSOLE_CONF="${DOCTOR_VCONSOLE_CONF:-${VCONSOLE_CONF:-/nonexistent}}" \
    X11_KEYBOARD_CONF="${DOCTOR_X11_KEYBOARD_CONF:-${X11_KEYBOARD_CONF:-/nonexistent}}" \
    KXKB_CONF="${DOCTOR_KXKB_CONF-${KXKB_CONF:-/nonexistent}}" \
    GSETTINGS_BIN="${DOCTOR_GSETTINGS_BIN-${GSETTINGS_BIN:-/nonexistent}}" \
    XFCE_KEYBOARD_CONF="${DOCTOR_XFCE_KEYBOARD_CONF-${XFCE_KEYBOARD_CONF:-/nonexistent}}" \
    LXQT_KEYBOARD_CONF="${DOCTOR_LXQT_KEYBOARD_CONF-${LXQT_KEYBOARD_CONF:-/nonexistent}}" \
    SWAY_CONF="${DOCTOR_SWAY_CONF-${SWAY_CONF:-/nonexistent}}" \
    HYPRLAND_CONF="${DOCTOR_HYPRLAND_CONF-${HYPRLAND_CONF:-/nonexistent}}" \
    PATH="${DOCTOR_PATH:-$doctor_bin:/usr/bin:/bin}" \
    ${DOCTOR_UNSET_HOME:+env -u HOME} bash ${DOCTOR_XTRACE:+-x} "$REPO_ROOT/install.sh" "$@"
}

reset_doctor_gnome_fixture() {
  rm -rf "$doctor_home" "$doctor_state" "$doctor_etc" "$doctor_dir/sudo.log"
  mkdir -p "$doctor_home/.config/lightxdm" "$doctor_state/lightxdm" "$doctor_etc/pam.d" "$doctor_etc/lightxdm" "$doctor_etc/systemd/system" "$doctor_etc/getty@tty1.service.d"
  mkdir -p "$doctor_root/usr/bin" "$doctor_root/usr/lib/security"
  printf '#!/usr/bin/env bash\nexit 0\n' >"$doctor_root/usr/bin/gnome-session"
  chmod +x "$doctor_root/usr/bin/gnome-session"
  : >"$doctor_root/usr/lib/security/pam_gnome_keyring.so"

  cat >"$doctor_state/lightxdm/install-choices" <<'EOF'
de=gnome
no_packages=1
EOF
  cp "$REPO_ROOT/dotfiles/.bash_profile" "$doctor_home/.bash_profile"
  cp "$REPO_ROOT/dotfiles/.wayland-session-gnome" "$doctor_home/.wayland-session"
  install -m744 "$REPO_ROOT/dotfiles/.gpg-agent-gnome" "$doctor_home/.gpg-agent-gnome"
  install -Dm644 "$REPO_ROOT/dotfiles/lightxdm-gpg-agent-tty.desktop" "$doctor_home/$gpg_tty_entry"
  chmod 755 "$doctor_home/.wayland-session"
  printf 'gnome\n' >"$doctor_etc/lightxdm/pam-keyring"
  cp "$REPO_ROOT/pam/gnome-session-type.conf" "$doctor_etc/lightxdm/gnome-session-type.conf"
  cat >"$doctor_etc/pam.d/login" <<EOF
#%PAM-1.0
auth       include      system-local-login
auth       optional   pam_gnome_keyring.so
# lightXDM: GNOME on TTY1 needs a wayland session type (uninstall.sh removes this)
session    [success=2 default=ignore] pam_succeed_if.so quiet tty notin tty1:/dev/tty1
session    [success=1 default=ignore] pam_succeed_if.so quiet user != testuser
session    optional   pam_env.so readenv=0 user_readenv=0 conffile=$doctor_etc/lightxdm/gnome-session-type.conf
session    include      system-local-login
session    optional   pam_gnome_keyring.so auto_start
EOF
  sha256sum <"$doctor_etc/pam.d/login" | awk '{print $1}' >"$doctor_etc/lightxdm/pam-login-base"
  cat >"$doctor_etc/pam.d/login.lightxdm.bak" <<'EOF'
#%PAM-1.0
auth       include      system-local-login
session    include      system-local-login
EOF
}
# The update command the doctor's remedies name: lightxdm-update when its PATH has the package's command.
doctor_update_cmd="$CMD_INSTALL --update"
if PATH="$doctor_bin:/usr/bin:/bin" command -v lightxdm-update >/dev/null 2>&1; then
  doctor_update_cmd=lightxdm-update
fi

doctor_ok=1
doctor_report=""

help_doc_out="$(bash "$REPO_ROOT/install.sh" --help 2>&1 || true)"
if [[ "$help_doc_out" != *"--doctor"* ]]; then
  doctor_ok=0
  doctor_report+=" missing --doctor from --help;"
fi

# Fresh uninstalled tree must fail cleanly without sudo
doc_rc=0
doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 1 || "$doc_out" != *"Install state: FAIL"* || "$doc_out" != *"Doctor: FAIL"* || "$doc_out" == *"active on TTY1"* ]]; then
  doctor_ok=0
  doctor_report+=" fresh-uninstalled rc=$doc_rc out=[$doc_out];"
fi

# Healthy GNOME Wayland install
reset_doctor_gnome_fixture
doc_rc=0
doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 0 || "$doc_out" != *"Doctor: PASS" || "$doc_out" == *"warning(s)"* || "$doc_out" == *"WARN"* || -e "$doctor_dir/sudo.log" ||
  "$doc_out" != *"Auto-start status: ok (not paused)"* ]]; then
  doctor_ok=0
  doctor_report+=" healthy-gnome rc=$doc_rc out=[$doc_out];"
fi

# Healthy X11 xfce install
reset_doctor_gnome_fixture
rm -f "$doctor_home/.wayland-session" "$doctor_etc/lightxdm/pam-keyring" "$doctor_etc/lightxdm/gnome-session-type.conf"
cat >"$doctor_etc/pam.d/login" <<'EOF'
#%PAM-1.0
auth       include      system-local-login
session    include      system-local-login
EOF
printf 'de=xfce\nno_packages=1\n' >"$doctor_state/lightxdm/install-choices"
cp "$REPO_ROOT/dotfiles/.xinitrc-xfce" "$doctor_home/.xinitrc"
chmod 755 "$doctor_home/.xinitrc"
doc_rc=0
doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 0 || "$doc_out" != *"Session launcher: ok"* || "$doc_out" != *"Doctor: PASS"* ]]; then
  doctor_ok=0
  doctor_report+=" healthy-x11 rc=$doc_rc out=[$doc_out];"
fi

# X11 shadowed by executable ~/.wayland-session
cp "$REPO_ROOT/dotfiles/.wayland-session-gnome" "$doctor_home/.wayland-session"
chmod 755 "$doctor_home/.wayland-session"
doc_rc=0
doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 1 || "$doc_out" != *"Wayland launcher shadow: FAIL"* || "$doc_out" != *"shadows X11"* || "$doc_out" != *"Session launcher: ok"* || "$doc_out" != *"Doctor: FAIL"* ]]; then
  doctor_ok=0
  doctor_report+=" x11-shadowed rc=$doc_rc out=[$doc_out];"
fi
doc_rc=0
doc_js_shadow="$(run_doctor_cmd --doctor --json 2>"$doctor_dir/doc_js_shadow.err")" || doc_rc=$?
if [[ $doc_rc -ne 1 || -s "$doctor_dir/doc_js_shadow.err" ]] ||
  ! JSON_OUT="$doc_js_shadow" PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
d = json.loads(os.environ["JSON_OUT"])
names = [c["name"] for c in d["checks"]]
assert len(names) == len(set(names)), names
checks = {c["name"]: c for c in d["checks"]}
assert checks["Wayland launcher shadow"]["status"] == "fail"
assert "shadows X11" in checks["Wayland launcher shadow"]["detail"]
assert checks["Session launcher"]["status"] == "ok"
assert d["issues"] == sum(1 for c in d["checks"] if c["status"] == "fail")
PY
then
  doctor_ok=0
  doctor_report+=" x11-shadowed-json rc=$doc_rc err=$(cat "$doctor_dir/doc_js_shadow.err") out=[$doc_js_shadow];"
fi

# A FIFO or an executable directory ~/.wayland-session shadows nothing (the login hooks need a regular file),
# but --recover and installs stop on it
for doc_wl_kind in fifo dir; do
  rm -f "$doctor_home/.wayland-session"
  if [[ "$doc_wl_kind" == fifo ]]; then
    mkfifo "$doctor_home/.wayland-session"
  else
    mkdir -m 755 "$doctor_home/.wayland-session"
  fi
  doc_rc=0
  doc_out="$(DOCTOR_TIMEOUT=60 run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
  rm -rf "$doctor_home/.wayland-session"
  if [[ $doc_rc -ne 1 || "$doc_out" != *"Wayland launcher: FAIL ($doctor_home/.wayland-session is not a regular file, so --recover and installs stop on it — move it aside)"* ||
    "$doc_out" == *"shadows X11"* || "$doc_out" != *"Session launcher: ok"* || "$doc_out" != *"Doctor: FAIL"* ]]; then
    doctor_ok=0
    doctor_report+=" x11-$doc_wl_kind-wl rc=$doc_rc out=[$doc_out];"
  fi
done

# Non-executable ~/.wayland-session for Wayland
reset_doctor_gnome_fixture
chmod 644 "$doctor_home/.wayland-session"
doc_rc=0
doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 1 || "$doc_out" != *"not executable"* || "$doc_out" != *"chmod +x ~/.wayland-session"* ]]; then
  doctor_ok=0
  doctor_report+=" nonexec-wayland rc=$doc_rc out=[$doc_out];"
fi

# Invalid bash syntax in ~/.wayland-session
reset_doctor_gnome_fixture
printf '#!/usr/bin/env bash\nif true; then\nexec /usr/bin/gnome-session\n' >"$doctor_home/.wayland-session"
chmod 755 "$doctor_home/.wayland-session"
doc_rc=0
doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 1 || "$doc_out" != *"Session syntax: FAIL"* ]]; then
  doctor_ok=0
  doctor_report+=" bad-syntax rc=$doc_rc out=[$doc_out];"
fi

# Missing Wayland session binary
reset_doctor_gnome_fixture
rm -f "$doctor_root/usr/bin/gnome-session"
doc_rc=0
doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 1 || "$doc_out" != *"Session command: FAIL"* ]]; then
  doctor_ok=0
  doctor_report+=" missing-session-bin rc=$doc_rc out=[$doc_out];"
fi

# Missing keyring .so module
reset_doctor_gnome_fixture
rm -f "$doctor_root/usr/lib/security/pam_gnome_keyring.so"
doc_rc=0
doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 1 || "$doc_out" != *"PAM keyring module: FAIL"* ]]; then
  doctor_ok=0
  doctor_report+=" missing-so rc=$doc_rc out=[$doc_out];"
fi

# zsh and fish login shell checks (missing vs without install-choices vs unsafe/read-only fallback vs snippet-present)
reset_doctor_gnome_fixture
doc_rc=0
doc_out="$(FAKE_SHELL=/usr/bin/zsh run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 1 || "$doc_out" != *"--setup-shell zsh (or:"*"--fix)"* || "$doc_out" == *"--shell-snippet"* ]]; then
  doctor_ok=0
  doctor_report+=" missing-zsh rc=$doc_rc out=[$doc_out];"
fi
doc_rc=0
doc_out="$(FAKE_SHELL=/usr/bin/fish run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 1 || "$doc_out" != *"--setup-shell fish (or:"*"--fix)"* || "$doc_out" == *"--shell-snippet"* ]]; then
  doctor_ok=0
  doctor_report+=" missing-fish rc=$doc_rc out=[$doc_out];"
fi
rm -f "$doctor_state/lightxdm/install-choices"
doc_rc=0
doc_out="$(FAKE_SHELL=/usr/bin/zsh run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 1 || "$doc_out" != *"lacks TTY1 auto-start block in ~/.zprofile — run:"*"--setup-shell zsh)"* ||
  "$doc_out" == *"--fix"* || "$doc_out" == *"--shell-snippet"* ]]; then
  doctor_ok=0
  doctor_report+=" missing-zsh-no-choices rc=$doc_rc out=[$doc_out];"
fi
reset_doctor_gnome_fixture
doc_rc=0
# shellcheck disable=SC2016 # $1 is intentionally evaluated by the inner bash -c process
doc_out="$(env -u SUDO_USER -u DISPLAY -u WAYLAND_DISPLAY \
  HOME="$doctor_home" USER="testuser" FAKE_SHELL=/usr/bin/zsh \
  XDG_STATE_HOME="$doctor_state" SESSION_ROOT="$doctor_root" \
  LOGIN_FILE="$doctor_etc/pam.d/login" GNOME_SESSION_TYPE_DEST="$doctor_etc/lightxdm/gnome-session-type.conf" \
  PAM_KEYRING_STATE="$doctor_etc/lightxdm/pam-keyring" PAM_LOGIN_BASE_STATE="$doctor_etc/lightxdm/pam-login-base" \
  DM_STATE_FILE="$doctor_etc/lightxdm/disabled-display-managers" DISPLAY_MANAGER_LINK="$doctor_etc/systemd/system/display-manager.service" \
  AUTOLOGIN_DROPIN_DIR="$doctor_etc/getty@tty1.service.d" DOCTOR_SUDO_LOG="$doctor_dir/sudo.log" \
  LOCALE_CONF="$LOCALE_CONF" NVIDIA_DRM_MODESET="$NVIDIA_DRM_MODESET" KERNEL_MODULES_DIR="$KERNEL_MODULES_DIR" \
  KBD_MODEL_MAP="$KBD_MODEL_MAP" VCONSOLE_CONF=/nonexistent X11_KEYBOARD_CONF=/nonexistent KXKB_CONF=/nonexistent \
  GSETTINGS_BIN=/nonexistent XFCE_KEYBOARD_CONF=/nonexistent LXQT_KEYBOARD_CONF=/nonexistent SWAY_CONF=/nonexistent HYPRLAND_CONF=/nonexistent PATH="$doctor_bin:/usr/bin:/bin" \
  bash -c 'source "$1/install.sh"; validate_setup_shell() { return 1; }; run_doctor 0' _ "$REPO_ROOT" 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 1 || "$doc_out" != *"add the block printed by:"*"--shell-snippet zsh"* ||
  "$doc_out" == *">>"* || "$doc_out" == *"--setup-shell zsh"* ]]; then
  doctor_ok=0
  doctor_report+=" missing-zsh-fallback rc=$doc_rc out=[$doc_out];"
fi
if [[ $EUID -ne 0 ]]; then
  printf '# read-only zprofile without trigger\n' >"$doctor_home/.zprofile"
  chmod 444 "$doctor_home/.zprofile"
  doc_rc=0
  doc_out="$(FAKE_SHELL=/usr/bin/zsh run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
  chmod 644 "$doctor_home/.zprofile"
  rm -f "$doctor_home/.zprofile"
  if [[ $doc_rc -ne 1 || "$doc_out" != *"add the block printed by:"*"--shell-snippet zsh"* ||
    "$doc_out" == *">>"* || "$doc_out" == *"--setup-shell zsh"* ]]; then
    doctor_ok=0
    doctor_report+=" readonly-zsh-fallback rc=$doc_rc out=[$doc_out];"
  fi
fi
bash "$REPO_ROOT/install.sh" --shell-snippet zsh >"$doctor_home/.zprofile"
doc_rc=0
doc_out="$(FAKE_SHELL=/usr/bin/zsh run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 0 || "$doc_out" != *"Login shell auto-start: ok (/usr/bin/zsh via ~/.zprofile)"* ]]; then
  doctor_ok=0
  doctor_report+=" valid-zsh rc=$doc_rc out=[$doc_out];"
fi

mkdir -p "$doctor_home/.config/fish"
bash "$REPO_ROOT/install.sh" --shell-snippet fish >"$doctor_home/.config/fish/config.fish"
doc_rc=0
doc_out="$(FAKE_SHELL=/usr/bin/fish run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 0 || "$doc_out" != *"Login shell auto-start: ok (/usr/bin/fish via ~/.config/fish/config.fish)"* ]]; then
  doctor_ok=0
  doctor_report+=" valid-fish rc=$doc_rc out=[$doc_out];"
fi

# no-autostart pause detection (Wayland/X11 with and without session-journal); GNOME runs as systemd user services,
# so without capture its advice names the user journal, not the lightxdm tag
reset_doctor_gnome_fixture
: >"$doctor_home/.config/lightxdm/no-autostart"
doc_rc=0
doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 1 || "$doc_out" != *"Auto-start pause: FAIL"* ||
  "$doc_out" != *"$CMD_INSTALL --session-journal on) (or read it: $CMD_INSTALL --session-log)"* ||
  "$doc_out" == *"touch ~/.config/lightxdm/session-journal"* ||
  "$doc_out" != *"rm ~/.config/lightxdm/no-autostart"* || "$doc_out" != *"journalctl --user -b"* ||
  "$doc_out" == *"journalctl -b -t lightxdm"* || "$doc_out" == *"Xorg.0.log"* ]]; then
  doctor_ok=0
  doctor_report+=" pause-marker-wayland-no-journal rc=$doc_rc out=[$doc_out];"
fi

: >"$doctor_home/.config/lightxdm/session-journal"
doc_rc=0
doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 1 || "$doc_out" != *"Auto-start pause: FAIL"* ||
  "$doc_out" != *"journalctl -b -t lightxdm (or read it: $CMD_INSTALL --session-log)"* ||
  "$doc_out" != *"rm ~/.config/lightxdm/no-autostart"* ||
  "$doc_out" == *"--session-journal on"* ||
  "$doc_out" == *"touch ~/.config/lightxdm/session-journal"* ||
  "$doc_out" == *"Xorg.0.log"* ]]; then
  doctor_ok=0
  doctor_report+=" pause-marker-wayland-with-journal rc=$doc_rc out=[$doc_out];"
fi

# A usable session wrapper is named as a suspect in the pause advice; one the login hooks ignore is not.
doc_wrapper="$doctor_home/.config/lightxdm/session-wrapper"
doc_wrapper_hint='suspect the session wrapper (disable it: mv ~/.config/lightxdm/session-wrapper{,.off}); '
printf '#!/bin/sh\nexec "$@"\n' >"$doc_wrapper"
chmod 755 "$doc_wrapper"
doc_rc=0
doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 1 || "$doc_out" != *"Auto-start pause: FAIL (~/.config/lightxdm/no-autostart disables TTY1 auto-start — ${doc_wrapper_hint}check journalctl --user -b"* ]]; then
  doctor_ok=0
  doctor_report+=" pause-marker-wayland-wrapper rc=$doc_rc out=[$doc_out];"
fi
chmod 644 "$doc_wrapper"
doc_rc=0
doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 1 || "$doc_out" != *"Auto-start pause: FAIL"* || "$doc_out" == *"suspect the session wrapper"* ]]; then
  doctor_ok=0
  doctor_report+=" pause-marker-wayland-ignored-wrapper rc=$doc_rc out=[$doc_out];"
fi
rm -f "$doc_wrapper"

reset_doctor_gnome_fixture
rm -f "$doctor_home/.wayland-session" "$doctor_etc/lightxdm/pam-keyring" "$doctor_etc/lightxdm/gnome-session-type.conf"
cat >"$doctor_etc/pam.d/login" <<'EOF'
#%PAM-1.0
auth       include      system-local-login
session    include      system-local-login
EOF
printf 'de=xfce\nno_packages=1\n' >"$doctor_state/lightxdm/install-choices"
cp "$REPO_ROOT/dotfiles/.xinitrc-xfce" "$doctor_home/.xinitrc"
chmod 755 "$doctor_home/.xinitrc"
: >"$doctor_home/.config/lightxdm/no-autostart"

doc_rc=0
doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 1 || "$doc_out" != *"Auto-start pause: FAIL"* ||
  "$doc_out" != *"~/.local/share/xorg/Xorg.0.log (or read it: $CMD_INSTALL --session-log)"* ||
  "$doc_out" != *"$CMD_INSTALL --session-journal on"* ||
  "$doc_out" == *"touch ~/.config/lightxdm/session-journal"* ||
  "$doc_out" != *"rm ~/.config/lightxdm/no-autostart"* ||
  "$doc_out" == *"journalctl"* ]]; then
  doctor_ok=0
  doctor_report+=" pause-marker-x11-no-journal rc=$doc_rc out=[$doc_out];"
fi

printf '#!/bin/sh\nexec "$@"\n' >"$doc_wrapper"
chmod 755 "$doc_wrapper"
doc_rc=0
doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 1 || "$doc_out" != *"Auto-start pause: FAIL (~/.config/lightxdm/no-autostart disables TTY1 auto-start — ${doc_wrapper_hint}check ~/.local/share/xorg/Xorg.0.log"* ]]; then
  doctor_ok=0
  doctor_report+=" pause-marker-x11-wrapper rc=$doc_rc out=[$doc_out];"
fi
rm -f "$doc_wrapper"

doc_rc=0
doc_out="$( ( export XDG_DATA_HOME="$doctor_dir/custom_x11_data"; run_doctor_cmd --doctor 2>&1 ) )" || doc_rc=$?
if [[ $doc_rc -ne 1 || "$doc_out" != *"Auto-start pause: FAIL"* ||
  "$doc_out" != *"$doctor_dir/custom_x11_data/xorg/Xorg.0.log (or read it: $CMD_INSTALL --session-log)"* ||
  "$doc_out" != *"$CMD_INSTALL --session-journal on"* ||
  "$doc_out" == *"touch ~/.config/lightxdm/session-journal"* ||
  "$doc_out" != *"rm ~/.config/lightxdm/no-autostart"* ||
  "$doc_out" == *"journalctl"* ]]; then
  doctor_ok=0
  doctor_report+=" pause-marker-x11-custom-xdg rc=$doc_rc out=[$doc_out];"
fi

: >"$doctor_home/.config/lightxdm/session-journal"
doc_rc=0
doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 1 || "$doc_out" != *"Auto-start pause: FAIL"* ||
  "$doc_out" != *"journalctl -b -t lightxdm (or read it: $CMD_INSTALL --session-log)"* ||
  "$doc_out" != *"rm ~/.config/lightxdm/no-autostart"* ||
  "$doc_out" == *"--session-journal on"* ||
  "$doc_out" == *"touch ~/.config/lightxdm/session-journal"* ||
  "$doc_out" == *"Xorg.0.log"* ]]; then
  doctor_ok=0
  doctor_report+=" pause-marker-x11-with-journal rc=$doc_rc out=[$doc_out];"
fi

# A dangling no-autostart link pauses nothing (the shipped gates test -e): --doctor reports auto-start as not paused
# with no "Auto-start pause" check in text or --json, and --fix --dry-run finds nothing to fix
reset_doctor_gnome_fixture
ln -s "$doctor_dir/missing-no-autostart" "$doctor_home/.config/lightxdm/no-autostart"
doc_rc=0
doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 0 || "$doc_out" != *"Doctor: PASS" || "$doc_out" != *"Auto-start status: ok (not paused)"* ||
  "$doc_out" == *"Auto-start pause"* ]]; then
  doctor_ok=0
  doctor_report+=" pause-marker-dangling-link rc=$doc_rc out=[$doc_out];"
fi
doc_rc=0
doc_js_dangling="$(run_doctor_cmd --doctor --json 2>"$doctor_dir/doc_js_dangling.err")" || doc_rc=$?
if [[ $doc_rc -ne 0 || -s "$doctor_dir/doc_js_dangling.err" ]] ||
  ! JSON_OUT="$doc_js_dangling" PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
d = json.loads(os.environ["JSON_OUT"])
checks = {c["name"]: c for c in d["checks"]}
assert d["healthy"] is True, d
assert "Auto-start pause" not in checks, checks
assert checks["Auto-start status"]["status"] == "ok", checks
PY
then
  doctor_ok=0
  doctor_report+=" pause-marker-dangling-link-json rc=$doc_rc err=$(cat "$doctor_dir/doc_js_dangling.err") out=[$doc_js_dangling];"
fi
doc_rc=0
doc_out="$(run_doctor_cmd --fix --dry-run 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 0 || -e "$doctor_dir/sudo.log" ||
  "$doc_out" != *"Nothing to fix for de=gnome (dry run; system is healthy)"* ]]; then
  doctor_ok=0
  doctor_report+=" pause-marker-dangling-link-fix rc=$doc_rc out=[$doc_out];"
fi

# lightxdm.autostart=0 on this boot's kernel command line makes the login hooks skip every launch: --doctor warns
# "Auto-start status" in text and --json and still passes. Near-miss words keep the ok row, and a pause marker wins.
doc_ks_warn="Auto-start status: WARN (lightxdm.autostart=0 is on this boot's kernel command line, so TTY1 starts no desktop — boot without it (remove it from the boot loader entry if it is saved there))"
for doc_ks_case in skip near01 nearx near1 paused; do
  reset_doctor_gnome_fixture
  doc_ks_line="rw lightxdm.autostart=0 quiet" doc_ks_status=warn doc_ks_rc_want=0
  case "$doc_ks_case" in
    near01) doc_ks_line="rw lightxdm.autostart=01 quiet" doc_ks_status=ok ;;
    nearx) doc_ks_line="rw xlightxdm.autostart=0 quiet" doc_ks_status=ok ;;
    near1) doc_ks_line="rw lightxdm.autostart=1 quiet" doc_ks_status=ok ;;
    paused)
      doc_ks_status=absent doc_ks_rc_want=1
      : >"$doctor_home/.config/lightxdm/no-autostart"
      ;;
  esac
  printf '%s\n' "$doc_ks_line" >"$doctor_dir/ks-cmdline"
  doc_rc=0
  doc_out="$(KERNEL_CMDLINE_FILE="$doctor_dir/ks-cmdline" run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
  doc_ks_bad=0
  case "$doc_ks_status" in
    warn) [[ "$doc_out" == *"$doc_ks_warn"* && "$doc_out" == *"Doctor: PASS (0 issue(s), 1 warning(s))" ]] || doc_ks_bad=1 ;;
    ok) [[ "$doc_out" == *"Auto-start status: ok (not paused)"* && "$doc_out" == *"Doctor: PASS" ]] || doc_ks_bad=1 ;;
    absent) [[ "$doc_out" == *"Auto-start pause: FAIL"* && "$doc_out" != *"Auto-start status"* ]] || doc_ks_bad=1 ;;
  esac
  if [[ $doc_rc -ne $doc_ks_rc_want || $doc_ks_bad -ne 0 ]]; then
    doctor_ok=0
    doctor_report+=" kernel-autostart-skip-$doc_ks_case rc=$doc_rc out=[$doc_out];"
  fi
  doc_rc=0
  doc_js_ks="$(KERNEL_CMDLINE_FILE="$doctor_dir/ks-cmdline" run_doctor_cmd --doctor --json 2>"$doctor_dir/doc_js_ks.err")" || doc_rc=$?
  if [[ $doc_rc -ne $doc_ks_rc_want || -s "$doctor_dir/doc_js_ks.err" ]] ||
    ! JSON_OUT="$doc_js_ks" WANT="$doc_ks_status" PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
d = json.loads(os.environ["JSON_OUT"])
checks = {c["name"]: c for c in d["checks"]}
want = os.environ["WANT"]
if want == "absent":
    assert "Auto-start status" not in checks, checks
    assert checks["Auto-start pause"]["status"] == "fail", checks
else:
    assert d["healthy"] is True, d
    assert checks["Auto-start status"]["status"] == want, checks
    assert ("lightxdm.autostart=0" in checks["Auto-start status"]["detail"]) is (want == "warn"), checks
PY
  then
    doctor_ok=0
    doctor_report+=" kernel-autostart-skip-$doc_ks_case-json rc=$doc_rc err=$(cat "$doctor_dir/doc_js_ks.err") out=[$doc_js_ks];"
  fi
done

# A link to an existing no-autostart (a stow-managed marker, say) still pauses auto-start, as the gates follow it:
# --doctor fails "Auto-start pause" (without offering --resume-autostart, which refuses symlinks) and --fix --dry-run
# plans the marker's removal
reset_doctor_gnome_fixture
: >"$doctor_dir/real-no-autostart"
ln -s "$doctor_dir/real-no-autostart" "$doctor_home/.config/lightxdm/no-autostart"
doc_rc=0
doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 1 || "$doc_out" != *"Auto-start pause: FAIL"* ||
  "$doc_out" != *"then resume: rm ~/.config/lightxdm/no-autostart)"* ||
  "$doc_out" == *"--resume-autostart"* ]]; then
  doctor_ok=0
  doctor_report+=" pause-marker-target-link rc=$doc_rc out=[$doc_out];"
fi
doc_rc=0
doc_out="$(run_doctor_cmd --fix --dry-run 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 0 || -e "$doctor_dir/sudo.log" ||
  "$doc_out" != *"Remove auto-start pause marker: $doctor_home/.config/lightxdm/no-autostart"* ]]; then
  doctor_ok=0
  doctor_report+=" pause-marker-target-link-fix rc=$doc_rc out=[$doc_out];"
fi

# A pause marker --recover cannot delete gets the remedy --recover gives, in the Wayland, session-journal and X11
# advice alike: a directory is moved aside (the home has a space, so the pin checks the quoting), and a read-only
# ~/.config/lightxdm gets its permission fix first, as touching session-journal needs it too (root can write it). With
# no desktop saved, the active ~/.xinitrc gives the X11 advice and an active ~/.wayland-session the Wayland one.
# Plasma, GNOME and uwsm sessions run as systemd user services, so their advice names the user journal after that
# fix: a saved plasma or gnome desktop (their rows have no ~/.wayland-session left, so the saved desktop alone tells),
# or with none saved the active launcher's last exec line (the bundled Plasma one names startplasma-wayland second, and
# uwsm start default is a uwsm start that unwrap_uwsm_start_exec refuses, also through an absolute path in
# uwsm-path-nodesk or a printf %q escaped one in uwsm-escaped-nodesk, which joins as the shell joins it); sway and
# uwsm app (uwsm-app-nodesk) keep the plain Wayland advice (without --session-log, since no log source applies).
# Every branch that has a log source (journal capture, X11, or user journal) also offers --session-log right after
# its log hint. Only the active launcher counts: x11-journal (an X11
# desktop with capture on) keeps the plain capture advice with GNOME's ~/.wayland-session made non-executable, as the
# doctor's shadow remedy leaves it. The recent case has no marker but two launches in the last 30 s: the doctor's
# recent-launch warning mirrors the pause row's log advice for each branch, naming the user journal for the same
# sessions and appending --session-log whenever a source applies.
doc_pause_home="$doctor_dir/home sp"
doc_pause_marker="$doc_pause_home/.config/lightxdm/no-autostart"
for doc_pause_branch in wayland journal x11 x11-nodesk x11-journal wayland-nodesk gnome plasma plasma-nodesk uwsm-nodesk \
  uwsm-path-nodesk uwsm-escaped-nodesk uwsm-app-nodesk sway-nodesk; do
  for doc_pause_case in dir read-only recent; do
    [[ $doc_pause_case != read-only || $EUID -ne 0 ]] || continue
    doctor_home="$doc_pause_home" reset_doctor_gnome_fixture
    doc_pause_log_alt=""
    [[ $doc_pause_branch == sway-nodesk || $doc_pause_branch == uwsm-app-nodesk ]] ||
      doc_pause_log_alt=" (or read it: $CMD_INSTALL --session-log)"
    doc_pause_log="session journal capture is off (enable for next start: $CMD_INSTALL --session-journal on)$doc_pause_log_alt"
    if [[ $doc_pause_branch == x11* ]]; then
      printf 'de=xfce\nno_packages=1\n' >"$doctor_state/lightxdm/install-choices"
      doc_pause_log="check ~/.local/share/xorg/Xorg.0.log$doc_pause_log_alt (or enable journal capture for next start: $CMD_INSTALL --session-journal on)"
    elif [[ $doc_pause_branch == plasma ]]; then
      printf 'de=plasma\nno_packages=1\n' >"$doctor_state/lightxdm/install-choices"
      mv "$doc_pause_home/.gpg-agent-gnome" "$doc_pause_home/.gpg-agent-kwallet"
    fi
    if [[ $doc_pause_branch == *journal ]]; then
      : >"${doc_pause_marker%/*}/session-journal"
      doc_pause_log="check logs: journalctl -b -t lightxdm$doc_pause_log_alt"
    fi
    doc_pause_hint=""
    [[ $doc_pause_branch == x11* || $doc_pause_branch == sway-nodesk || $doc_pause_branch == uwsm-app-nodesk ]] ||
      doc_pause_hint='check journalctl --user -b (-b -1 after a reboot); '
    doc_pause_log="$doc_pause_hint$doc_pause_log"
    # With no desktop saved, the active launcher picks the advice. The nodesk branches get xfce's ~/.xinitrc: x11-nodesk
    # removes the reset's ~/.wayland-session so the ~/.xinitrc is active, and in the others the executable
    # ~/.wayland-session shadows it, so an ~/.xinitrc that is only present cannot pass for the active one. Paths are
    # named in full: the reset set doctor_home for its own call only.
    if [[ $doc_pause_branch == *-nodesk ]]; then
      rm -f "$doctor_state/lightxdm/install-choices"
      cp "$REPO_ROOT/dotfiles/.xinitrc-xfce" "$doc_pause_home/.xinitrc"
    fi
    case $doc_pause_branch in
      x11-nodesk | plasma | gnome) rm -f "$doc_pause_home/.wayland-session" ;;
      x11-journal) chmod a-x "$doc_pause_home/.wayland-session" ;;
      plasma-nodesk) cp "$REPO_ROOT/dotfiles/.wayland-session-plasma" "$doc_pause_home/.wayland-session" ;;
      uwsm-nodesk) printf '#!/bin/bash\nexec uwsm start default\n' >"$doc_pause_home/.wayland-session" ;;
      uwsm-path-nodesk) printf '#!/bin/bash\nexec /usr/bin/uwsm start default\n' >"$doc_pause_home/.wayland-session" ;;
      uwsm-escaped-nodesk) printf '#!/bin/bash\nexec /opt/my\\ apps/uwsm start default\n' >"$doc_pause_home/.wayland-session" ;;
      uwsm-app-nodesk) printf '#!/bin/bash\nexec uwsm app -- sway\n' >"$doc_pause_home/.wayland-session" ;;
      sway-nodesk) printf '#!/bin/bash\nexec sway\n' >"$doc_pause_home/.wayland-session" ;;
    esac
    if [[ $doc_pause_case == dir ]]; then
      mkdir "$doc_pause_marker"
      printf -v doc_pause_want 'Auto-start pause: FAIL (~/.config/lightxdm/no-autostart disables TTY1 auto-start — %s, then resume: mv -- %q %q)' \
        "$doc_pause_log" "$doc_pause_marker" "$doc_pause_marker.lightxdm-moved"
    elif [[ $doc_pause_case == read-only ]]; then
      : >"$doc_pause_marker"
      chmod 555 "${doc_pause_marker%/*}"
      printf -v doc_pause_want 'Auto-start pause: FAIL (~/.config/lightxdm/no-autostart disables TTY1 auto-start and %s is not writable — first fix permissions on %s (chmod u+rwx -- %q); %s, then resume: rm ~/.config/lightxdm/no-autostart (or: %s --resume-autostart, which checks the launcher first))' \
        "${doc_pause_marker%/*}" "${doc_pause_marker%/*}" "${doc_pause_marker%/*}" "$doc_pause_log" "$CMD_INSTALL"
    else
      printf -v doc_pause_now '%(%s)T' -1
      printf '%s\n' "$((doc_pause_now - 1))" "$doc_pause_now" >"$doctor_state/lightxdm/startx-attempts"
      printf -v doc_pause_want 'Auto-start status: WARN (2 launch attempt(s) in last 30s — %s)' \
        "$doc_pause_log"
    fi
    doc_rc=0
    doc_out="$(doctor_home="$doc_pause_home" run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
    chmod 755 "${doc_pause_marker%/*}"
    # A warning leaves the exit code to the other rows, which some of these fixtures fail.
    if [[ $doc_rc -gt 1 || ( $doc_pause_case != recent && $doc_rc -ne 1 ) || "$doc_out" != *"$doc_pause_want"* ]]; then
      doctor_ok=0
      doctor_report+=" pause-marker-$doc_pause_branch-$doc_pause_case rc=$doc_rc out=[$doc_out];"
    fi
  done
done
rm -rf "$doc_pause_home"

# --session-log prints a source+window header and runs the matching read-only log source
# (journalctl -t lightxdm, journalctl --user, or Xorg.0.log/.old), anchored on no-autostart
# with crash-window seconds when present, without sudo or writes, refusing unsafe paths,
# extra options, and root.
session_log_case() (
  local root="$TMP_DIR/session_log_case"
  local home="$root/home"
  local state="$root/state"
  local xdg_data="$root/xdg_data"
  local bin="$root/bin"
  local nojctl_bin="$root/nojctl_bin"
  local sudo_log="$root/sudo.log"
  local jctl_log="$root/journalctl.log"
  local tail_log="$root/tail.log"
  local SL_XDG_DATA_HOME="" SL_PATH=""
  local out="" err="" rc=0 head_line="" snap_before="" snap_after="" extra_case="" tool=""

  rm -rf -- "$root"
  mkdir -p "$home/.config/lightxdm" "$state/lightxdm" "$xdg_data/xorg" "$bin" "$nojctl_bin"

  cat >"$bin/sudo" <<'EOF'
#!/usr/bin/env bash
printf 'sudo %s\n' "$*" >>"$SL_SUDO_LOG"
exit 99
EOF
  cat >"$bin/journalctl" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"$SL_JOURNALCTL_LOG"
printf 'STUB_JOURNAL: %s\n' "$*"
EOF
  cat >"$bin/tail" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"$SL_TAIL_LOG"
command -p tail "$@"
EOF
  cat >"$bin/startx" <<'EOF'
#!/usr/bin/env bash
exit 0
EOF
  chmod +x "$bin/sudo" "$bin/journalctl" "$bin/tail" "$bin/startx"

  for tool in env bash awk cat date dirname grep id readlink sed stat tr; do
    if command -v "$tool" >/dev/null 2>&1; then
      ln -sf "$(command -v "$tool")" "$nojctl_bin/$tool"
    fi
  done
  for tool in sudo tail startx; do
    ln -sf "$bin/$tool" "$nojctl_bin/$tool"
  done

  sl_snapshot() {
    (
      cd "$root" || exit 1
      find home state xdg_data -printf '%p %y %s %T@\n' 2>/dev/null | LC_ALL=C sort
    )
  }

  run_sl() {
    : >"$sudo_log"
    : >"$jctl_log"
    : >"$tail_log"
    rc=0
    out="$(
      env -u SUDO_USER -u SUDO_UID -u DISPLAY -u WAYLAND_DISPLAY \
        HOME="$home" \
        USER="testuser" \
        XDG_STATE_HOME="$state" \
        XDG_DATA_HOME="${SL_XDG_DATA_HOME:-$xdg_data}" \
        SL_SUDO_LOG="$sudo_log" \
        SL_JOURNALCTL_LOG="$jctl_log" \
        SL_TAIL_LOG="$tail_log" \
        PATH="${SL_PATH:-$bin:/usr/bin:/bin}" \
        bash "$REPO_ROOT/install.sh" "$@" 2>"$root/err"
    )" || rc=$?
    err="$(<"$root/err")"
    head_line="${out%%$'\n'*}"
  }

  reset_sl_home() {
    rm -rf -- "$home" "$state" "$xdg_data"
    mkdir -p "$home/.config/lightxdm" "$state/lightxdm" "$xdg_data/xorg"
  }

  if [[ $EUID -ne 0 ]]; then
  # (a) session-journal on + marker + 60s crash-window file -> -t lightxdm --since @S --until @U
  # (marker 1700000100, window 60 => since = 1700000100 - 60 - 5 = 1700000035, until = 1700000105).
  reset_sl_home
  printf 'de=gnome\nno_packages=1\n' >"$state/lightxdm/install-choices"
  cp "$REPO_ROOT/dotfiles/.wayland-session-gnome" "$home/.wayland-session"
  chmod 755 "$home/.wayland-session"
  : >"$home/.config/lightxdm/session-journal"
  printf '60\n' >"$home/.config/lightxdm/crash-window"
  : >"$home/.config/lightxdm/no-autostart"
  touch -d '@1700000100' "$home/.config/lightxdm/no-autostart"
  snap_before="$(sl_snapshot)"
  run_sl --session-log
  snap_after="$(sl_snapshot)"
  if [[ $rc -ne 0 || -s "$sudo_log" || -s "$tail_log" || -n "$err" || "$snap_before" != "$snap_after" ||
    "$(<"$jctl_log")" != "--no-pager -o short-iso -t lightxdm --since @1700000035 --until @1700000105" ||
    "$head_line" != "Session log: journalctl -t lightxdm ("*"2023-11-14T22:13:55Z..2023-11-14T22:15:05Z"*"crash window 60s)" ||
    "$out" != *$'\n'"STUB_JOURNAL: --no-pager -o short-iso -t lightxdm --since @1700000035 --until @1700000105" ]]; then
    echo "(a) tag+marker+60s failed: rc=$rc jctl=[$(<"$jctl_log")] head=[$head_line] err=[$err] out=[$out]"
    return 1
  fi

  # (b1) Plasma without session-journal + marker (default 30s crash window) -> --user
  reset_sl_home
  printf 'de=plasma\nno_packages=1\n' >"$state/lightxdm/install-choices"
  : >"$home/.config/lightxdm/no-autostart"
  touch -d '@1700000200' "$home/.config/lightxdm/no-autostart"
  snap_before="$(sl_snapshot)"
  run_sl --session-log
  snap_after="$(sl_snapshot)"
  if [[ $rc -ne 0 || -s "$sudo_log" || -s "$tail_log" || -n "$err" || "$snap_before" != "$snap_after" ||
    "$(<"$jctl_log")" != "--user --no-pager --since @1700000165 --until @1700000205" ||
    "$head_line" != "Session log: journalctl --user ("*"2023-11-14T22:16:05Z..2023-11-14T22:16:45Z"*"crash window 30s)" ||
    "$out" != *$'\n'"STUB_JOURNAL: --user --no-pager --since @1700000165 --until @1700000205" ]]; then
    echo "(b1) plasma failed: rc=$rc jctl=[$(<"$jctl_log")] head=[$head_line] err=[$err]"
    return 1
  fi

  # (b2) uwsm launcher without saved desktop or session-journal + marker -> --user
  reset_sl_home
  printf '#!/bin/bash\nexec uwsm start -- sway\n' >"$home/.wayland-session"
  chmod 755 "$home/.wayland-session"
  : >"$home/.config/lightxdm/no-autostart"
  touch -d '@1700000300' "$home/.config/lightxdm/no-autostart"
  run_sl --session-log
  if [[ $rc -ne 0 || -s "$sudo_log" || -s "$tail_log" || -n "$err" ||
    "$(<"$jctl_log")" != "--user --no-pager --since @1700000265 --until @1700000305" ||
    "$head_line" != "Session log: journalctl --user ("* ]]; then
    echo "(b2) uwsm failed: rc=$rc jctl=[$(<"$jctl_log")] head=[$head_line] err=[$err]"
    return 1
  fi

  # (c1) X11 without session-journal tails the XDG_DATA_HOME Xorg.0.log
  reset_sl_home
  printf 'de=xfce\nno_packages=1\n' >"$state/lightxdm/install-choices"
  cp "$REPO_ROOT/dotfiles/.xinitrc-xfce" "$home/.xinitrc"
  chmod 755 "$home/.xinitrc"
  printf 'xorg-current-line\n' >"$xdg_data/xorg/Xorg.0.log"
  touch -d '@1700000400' "$xdg_data/xorg/Xorg.0.log"
  : >"$home/.config/lightxdm/no-autostart"
  touch -d '@1700000405' "$home/.config/lightxdm/no-autostart"
  snap_before="$(sl_snapshot)"
  run_sl --session-log
  snap_after="$(sl_snapshot)"
  if [[ $rc -ne 0 || -s "$sudo_log" || -s "$jctl_log" || -n "$err" || "$snap_before" != "$snap_after" ||
    "$(<"$tail_log")" != "-n 50 -- $xdg_data/xorg/Xorg.0.log" ||
    "$head_line" != "Session log: $xdg_data/xorg/Xorg.0.log (last 50 lines; anchored on $home/.config/lightxdm/no-autostart at 2023-11-14T22:20:05Z)" ||
    "$out" != *$'\n'"xorg-current-line" ]]; then
    echo "(c1) xorg failed: rc=$rc tail=[$(<"$tail_log")] head=[$head_line] err=[$err] out=[$out]"
    return 1
  fi

  # (c2) When marker predates Xorg.0.log, also tail Xorg.0.log.old
  printf 'xorg-old-line\n' >"$xdg_data/xorg/Xorg.0.log.old"
  touch -d '@1700000500' "$xdg_data/xorg/Xorg.0.log"
  run_sl --session-log
  if [[ $rc -ne 0 || -s "$sudo_log" || -s "$jctl_log" || -n "$err" ||
    "$(<"$tail_log")" != "-n 50 -- $xdg_data/xorg/Xorg.0.log.old $xdg_data/xorg/Xorg.0.log" ||
    "$head_line" != "Session log: $xdg_data/xorg/Xorg.0.log.old, $xdg_data/xorg/Xorg.0.log ("* ||
    "$out" != *"xorg-old-line"* || "$out" != *"xorg-current-line"* ]]; then
    echo "(c2) xorg+old failed: rc=$rc tail=[$(<"$tail_log")] head=[$head_line] err=[$err] out=[$out]"
    return 1
  fi

  # (c3) X11 with missing Xorg.0.log exits 1 without invoking tail
  rm -f -- "$xdg_data/xorg/Xorg.0.log" "$xdg_data/xorg/Xorg.0.log.old"
  run_sl --session-log
  if [[ $rc -ne 1 || -s "$sudo_log" || -s "$jctl_log" || -s "$tail_log" || -n "$out" ||
    "$err" != *"No Xorg log found at $xdg_data/xorg/Xorg.0.log."* ]]; then
    echo "(c3) missing xorg failed: rc=$rc tail=[$(<"$tail_log")] out=[$out] err=[$err]"
    return 1
  fi

  # (d) No marker gives the current-boot form (-b -n 50 for journalctl; last 50 lines for Xorg.0.log)
  reset_sl_home
  printf 'de=gnome\nno_packages=1\n' >"$state/lightxdm/install-choices"
  : >"$home/.config/lightxdm/session-journal"
  run_sl --session-log
  if [[ $rc -ne 0 || -s "$sudo_log" || -s "$tail_log" || -n "$err" ||
    "$(<"$jctl_log")" != "--no-pager -o short-iso -t lightxdm -b -n 50" ||
    "$head_line" != "Session log: journalctl -t lightxdm (current boot, last 50 lines)" ]]; then
    echo "(d1) no-marker tag failed: rc=$rc jctl=[$(<"$jctl_log")] head=[$head_line] err=[$err]"
    return 1
  fi

  rm -f -- "$home/.config/lightxdm/session-journal"
  printf 'de=plasma\nno_packages=1\n' >"$state/lightxdm/install-choices"
  run_sl --session-log
  if [[ $rc -ne 0 || -s "$sudo_log" || -s "$tail_log" || -n "$err" ||
    "$(<"$jctl_log")" != "--user --no-pager -b -n 50" ||
    "$head_line" != "Session log: journalctl --user (current boot, last 50 lines)" ]]; then
    echo "(d2) no-marker user failed: rc=$rc jctl=[$(<"$jctl_log")] head=[$head_line] err=[$err]"
    return 1
  fi

  # No applicable source (plain Wayland compositor without session-journal) exits 1
  reset_sl_home
  printf '#!/bin/bash\nexec sway\n' >"$home/.wayland-session"
  chmod 755 "$home/.wayland-session"
  run_sl --session-log
  if [[ $rc -ne 1 || -s "$sudo_log" || -s "$jctl_log" || -s "$tail_log" || -n "$out" ||
    "$err" != *"No session log source applies"* || "$err" != *"--session-journal on"* ]]; then
    echo "(d3) none source failed: rc=$rc out=[$out] err=[$err]"
    return 1
  fi

  # (e) Symlinked ~/.config/lightxdm gives a refusal row without running journalctl, tail, or sudo
  reset_sl_home
  mkdir -p "$root/outside_cfg"
  : >"$root/outside_cfg/session-journal"
  : >"$root/outside_cfg/no-autostart"
  rm -rf -- "$home/.config/lightxdm"
  ln -s "$root/outside_cfg" "$home/.config/lightxdm"
  run_sl --session-log
  if [[ $rc -ne 1 || -s "$sudo_log" || -s "$jctl_log" || -s "$tail_log" || -n "$out" ||
    "$err" != *"Refusing unsafe directory path: $home/.config/lightxdm is a symlink"* ]]; then
    echo "(e) symlinked config dir failed: rc=$rc jctl=[$(<"$jctl_log")] out=[$out] err=[$err]"
    return 1
  fi

  # (e1) Symlinked Xorg.0.log pointing to a regular file is refused without running tail, journalctl, or sudo
  reset_sl_home
  printf 'de=xfce\nno_packages=1\n' >"$state/lightxdm/install-choices"
  cp "$REPO_ROOT/dotfiles/.xinitrc-xfce" "$home/.xinitrc"
  chmod 755 "$home/.xinitrc"
  printf 'outside-xorg-line\n' >"$root/outside_xorg.log"
  ln -s "$root/outside_xorg.log" "$xdg_data/xorg/Xorg.0.log"
  run_sl --session-log
  if [[ $rc -ne 1 || -s "$sudo_log" || -s "$jctl_log" || -s "$tail_log" || -n "$out" ||
    "$err" != "=> Refusing unsafe Xorg log path: $xdg_data/xorg/Xorg.0.log is a symlink." ]]; then
    echo "(e1) symlinked Xorg.0.log failed: rc=$rc tail=[$(<"$tail_log")] jctl=[$(<"$jctl_log")] out=[$out] err=[$err]"
    return 1
  fi

  # (e2) Non-regular (directory) Xorg.0.log is refused without running tail, journalctl, or sudo
  reset_sl_home
  printf 'de=xfce\nno_packages=1\n' >"$state/lightxdm/install-choices"
  cp "$REPO_ROOT/dotfiles/.xinitrc-xfce" "$home/.xinitrc"
  chmod 755 "$home/.xinitrc"
  mkdir -p "$xdg_data/xorg/Xorg.0.log"
  run_sl --session-log
  if [[ $rc -ne 1 || -s "$sudo_log" || -s "$jctl_log" || -s "$tail_log" || -n "$out" ||
    "$err" != "=> Refusing unsafe Xorg log path: $xdg_data/xorg/Xorg.0.log is not a regular file." ]]; then
    echo "(e2) directory Xorg.0.log failed: rc=$rc tail=[$(<"$tail_log")] jctl=[$(<"$jctl_log")] out=[$out] err=[$err]"
    return 1
  fi

  # (e3) Unreadable (mode 000) Xorg.0.log is refused (skipped under root by the enclosing EUID check)
  reset_sl_home
  printf 'de=xfce\nno_packages=1\n' >"$state/lightxdm/install-choices"
  cp "$REPO_ROOT/dotfiles/.xinitrc-xfce" "$home/.xinitrc"
  chmod 755 "$home/.xinitrc"
  printf 'unreadable-xorg-line\n' >"$xdg_data/xorg/Xorg.0.log"
  chmod 000 "$xdg_data/xorg/Xorg.0.log"
  run_sl --session-log
  chmod 644 "$xdg_data/xorg/Xorg.0.log"
  if [[ $rc -ne 1 || -s "$sudo_log" || -s "$jctl_log" || -s "$tail_log" || -n "$out" ||
    "$err" != "=> Cannot read Xorg log: $xdg_data/xorg/Xorg.0.log." ]]; then
    echo "(e3) unreadable Xorg.0.log failed: rc=$rc tail=[$(<"$tail_log")] jctl=[$(<"$jctl_log")] out=[$out] err=[$err]"
    return 1
  fi

  # (e4) Symlinked outside XDG_DATA_HOME and symlinked outside Xorg log directory are refused
  reset_sl_home
  printf 'de=xfce\nno_packages=1\n' >"$state/lightxdm/install-choices"
  cp "$REPO_ROOT/dotfiles/.xinitrc-xfce" "$home/.xinitrc"
  chmod 755 "$home/.xinitrc"
  printf 'xorg-current-line\n' >"$xdg_data/xorg/Xorg.0.log"
  rm -f -- "$root/xdg_data_link"
  ln -s "$xdg_data" "$root/xdg_data_link"
  SL_XDG_DATA_HOME="$root/xdg_data_link" run_sl --session-log
  rm -f -- "$root/xdg_data_link"
  if [[ $rc -ne 1 || -s "$sudo_log" || -s "$jctl_log" || -s "$tail_log" || -n "$out" ||
    "$err" != "=> Refusing unsafe directory path: $root/xdg_data_link is a symlink; lightXDM skips symlinks there." ]]; then
    echo "(e4a) symlinked XDG_DATA_HOME failed: rc=$rc tail=[$(<"$tail_log")] jctl=[$(<"$jctl_log")] out=[$out] err=[$err]"
    return 1
  fi

  reset_sl_home
  printf 'de=xfce\nno_packages=1\n' >"$state/lightxdm/install-choices"
  cp "$REPO_ROOT/dotfiles/.xinitrc-xfce" "$home/.xinitrc"
  chmod 755 "$home/.xinitrc"
  rm -rf -- "$root/outside_xorg_dir" "$xdg_data/xorg"
  mkdir -p "$root/outside_xorg_dir"
  printf 'xorg-current-line\n' >"$root/outside_xorg_dir/Xorg.0.log"
  ln -s "$root/outside_xorg_dir" "$xdg_data/xorg"
  run_sl --session-log
  if [[ $rc -ne 1 || -s "$sudo_log" || -s "$jctl_log" || -s "$tail_log" || -n "$out" ||
    "$err" != "=> Refusing unsafe directory path: $xdg_data/xorg is a symlink; lightXDM skips symlinks there." ]]; then
    echo "(e4b) symlinked outside xorg dir failed: rc=$rc tail=[$(<"$tail_log")] jctl=[$(<"$jctl_log")] out=[$out] err=[$err]"
    return 1
  fi

  # (e5) Symlinked Xorg.0.log.old when the marker predates Xorg.0.log is refused without running tail
  reset_sl_home
  printf 'de=xfce\nno_packages=1\n' >"$state/lightxdm/install-choices"
  cp "$REPO_ROOT/dotfiles/.xinitrc-xfce" "$home/.xinitrc"
  chmod 755 "$home/.xinitrc"
  printf 'xorg-current-line\n' >"$xdg_data/xorg/Xorg.0.log"
  touch -d '@1700000500' "$xdg_data/xorg/Xorg.0.log"
  printf 'outside-old-line\n' >"$root/outside_xorg_old.log"
  ln -s "$root/outside_xorg_old.log" "$xdg_data/xorg/Xorg.0.log.old"
  : >"$home/.config/lightxdm/no-autostart"
  touch -d '@1700000405' "$home/.config/lightxdm/no-autostart"
  run_sl --session-log
  if [[ $rc -ne 1 || -s "$sudo_log" || -s "$jctl_log" || -s "$tail_log" || -n "$out" ||
    "$err" != "=> Refusing unsafe Xorg log path: $xdg_data/xorg/Xorg.0.log.old is a symlink." ]]; then
    echo "(e5) symlinked Xorg.0.log.old failed: rc=$rc tail=[$(<"$tail_log")] jctl=[$(<"$jctl_log")] out=[$out] err=[$err]"
    return 1
  fi

  # (e6) Missing journalctl on PATH refuses both tag and user kinds without running stubs
  reset_sl_home
  printf 'de=gnome\nno_packages=1\n' >"$state/lightxdm/install-choices"
  : >"$home/.config/lightxdm/session-journal"
  SL_PATH="$nojctl_bin" run_sl --session-log
  if [[ $rc -ne 1 || -s "$sudo_log" || -s "$jctl_log" || -s "$tail_log" || -n "$out" ||
    "$err" != "=> journalctl is not available on PATH." ]]; then
    echo "(e6a) missing journalctl (tag) failed: rc=$rc jctl=[$(<"$jctl_log")] tail=[$(<"$tail_log")] out=[$out] err=[$err]"
    return 1
  fi

  reset_sl_home
  printf 'de=plasma\nno_packages=1\n' >"$state/lightxdm/install-choices"
  SL_PATH="$nojctl_bin" run_sl --session-log
  if [[ $rc -ne 1 || -s "$sudo_log" || -s "$jctl_log" || -s "$tail_log" || -n "$out" ||
    "$err" != "=> journalctl is not available on PATH." ]]; then
    echo "(e6b) missing journalctl (user) failed: rc=$rc jctl=[$(<"$jctl_log")] tail=[$(<"$tail_log")] out=[$out] err=[$err]"
    return 1
  fi
  fi

  # Extra options are refused before running any log command or sudo
  reset_sl_home
  printf 'de=plasma\nno_packages=1\n' >"$state/lightxdm/install-choices"
  for extra_case in "--session-log --json" "--session-log --doctor" "--session-log --session-log" "--de xfce --session-log"; do
    local -a extra_argv=()
    read -r -a extra_argv <<<"$extra_case"
    run_sl "${extra_argv[@]}"
    if [[ $rc -ne 1 || -s "$sudo_log" || -s "$jctl_log" || -s "$tail_log" || -n "$out" ]]; then
      echo "extra option [$extra_case] not refused cleanly: rc=$rc out=[$out] err=[$err]"
      return 1
    fi
  done

  # (f) Root gives a refusal (via unshare -r when running non-root)
  if [[ $EUID -eq 0 ]] || unshare -r true >/dev/null 2>&1; then
    local -a root_prefix=()
    [[ $EUID -eq 0 ]] || root_prefix=(unshare -r)
    : >"$sudo_log"
    : >"$jctl_log"
    : >"$tail_log"
    rc=0
    out="$(
      env -u SUDO_USER -u SUDO_UID -u DISPLAY -u WAYLAND_DISPLAY \
        HOME="$home" \
        USER="testuser" \
        XDG_STATE_HOME="$state" \
        XDG_DATA_HOME="$xdg_data" \
        SL_SUDO_LOG="$sudo_log" \
        SL_JOURNALCTL_LOG="$jctl_log" \
        SL_TAIL_LOG="$tail_log" \
        PATH="$bin:/usr/bin:/bin" \
        "${root_prefix[@]}" bash "$REPO_ROOT/install.sh" --session-log 2>"$root/err"
    )" || rc=$?
    err="$(<"$root/err")"
    if [[ $rc -ne 1 || -s "$sudo_log" || -s "$jctl_log" || -s "$tail_log" || -n "$out" ||
      "$err" != *"Do not run --session-log as root"* ]]; then
      echo "(f) root refusal failed: rc=$rc out=[$out] err=[$err]"
      return 1
    fi
  fi

  # --help and bash completion expose --session-log dynamically
  local help_out="" comp_out=""
  help_out="$(bash "$REPO_ROOT/install.sh" --help 2>&1)" || { echo "--help failed"; return 1; }
  if [[ "$help_out" != *$'\n'"  --session-log "* || "$help_out" != *"[--session-log]"* ]]; then
    echo "--help missing --session-log"
    return 1
  fi
  comp_out="$(
    export HOME="$home" LIGHTXDM_DIR="$REPO_ROOT" PATH="$REPO_ROOT/bin:$PATH"
    # shellcheck source=completions/bash/lightxdm-install disable=SC1091
    source "$REPO_ROOT/completions/bash/lightxdm-install"
    COMP_WORDS=(lightxdm-install --session-l)
    COMP_CWORD=1
    _lightxdm_complete lightxdm-install
    printf '%s\n' "${COMPREPLY[*]}"
  )" || { echo "bash completion failed"; return 1; }
  if [[ "$comp_out" != "--session-log" ]]; then
    echo "bash completion missed --session-log: got [$comp_out]"
    return 1
  fi
)
if session_log_out="$(session_log_case 2>&1)"; then
  pass "install.sh --session-log prints anchored or current-boot logs from the matching source without sudo or writes and refuses unsafe paths, extra options, and root"
else
  fail "install.sh --session-log: $session_log_out"
fi
rm -rf "$TMP_DIR/session_log_case"

# PAM login.pacnew package replacement + dropped keyring lines
reset_doctor_gnome_fixture
cat >"$doctor_etc/pam.d/login" <<'EOF'
#%PAM-1.0
# updated pambase
auth       include      system-local-login
session    include      system-local-login
EOF
: >"$doctor_etc/pam.d/login.pacnew"
doc_rc=0
doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 1 || "$doc_out" != *"PAM .pacnew: FAIL"* || "$doc_out" != *"PAM keyring: FAIL"* || "$doc_out" != *"PAM GNOME session type: FAIL"* ]]; then
  doctor_ok=0
  doctor_report+=" pacnew-replaced rc=$doc_rc out=[$doc_out];"
fi
# As --update decides: a pacman log that reaches back past the backup and pam-login-base, shows no .pacnew since and
# shows an upgrade of the login file's package (the stub's pambase) logged within a minute after the file's ctime (a
# silent upgrade of a file cleaned by hand) leaves only the waiting .pacnew; a .pacnew logged since, an earlier one
# with no package change since, or an earlier one merged after the upgrade the hook's reminder followed keeps the
# failure. The login file changes 2 s or more after the backup (reset_doctor_gnome_fixture writes pam-login-base
# before it), so the hook-reminder log can put an upgrade between them.
if ! touch_past "$doctor_etc/pam.d/login" "$(stat -c %Z -- "$doctor_etc/pam.d/login.lightxdm.bak")"; then
  doctor_ok=0
  doctor_report+=" pacnew-replaced: the login file's ctime stayed within 2 s of the backup's;"
fi
for doc_log_case in "silent-upgrade|c+1:upgraded" "logged-merge|b+50:pacnew b+50:upgraded" \
  "earlier-pacnew|b-100:pacnew b-100:upgraded" "hook-reminder|b-100:pacnew b-100:upgraded c-2:upgraded"; do
  read -r -a doc_log_events <<<"${doc_log_case#*|}"
  write_pacman_log "$doctor_dir/pacman.log" "$doctor_etc/pam.d/login" pambase 2000 "${doc_log_events[@]}"
  doc_rc=0
  doc_out="$(PACMAN_LOG_FILE="$doctor_dir/pacman.log" run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
  if [[ "$doc_log_case" == silent-upgrade\|* ]]; then
    if [[ $doc_rc -ne 1 || "$doc_out" == *"appears replaced by package upgrade"* ||
      "$doc_out" != *"PAM .pacnew: WARN ($doctor_etc/pam.d/login.pacnew waiting — merge carefully without dropping lightXDM PAM lines, or preview automatic takeover with: "*"install.sh --pam-only --take-pacnew --dry-run)"* ]]; then
      doctor_ok=0
      doctor_report+=" pacnew-replaced-${doc_log_case%%|*} rc=$doc_rc out=[$doc_out];"
    fi
  elif [[ $doc_rc -ne 1 || "$doc_out" != *"PAM .pacnew: FAIL ($doctor_etc/pam.d/login appears replaced by package upgrade"* ]]; then
    doctor_ok=0
    doctor_report+=" pacnew-replaced-${doc_log_case%%|*} rc=$doc_rc out=[$doc_out];"
  fi
done
rm -f "$doctor_dir/pacman.log"

# PAM login.pacnew package replacement without PAM keyring record (--no-keyring GNOME)
reset_doctor_gnome_fixture
rm -f "$doctor_etc/lightxdm/pam-keyring"
cat >"$doctor_etc/pam.d/login" <<'EOF'
#%PAM-1.0
# updated pambase
auth       include      system-local-login
session    include      system-local-login
EOF
: >"$doctor_etc/pam.d/login.pacnew"
doc_rc=0
doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 1 || "$doc_out" != *"PAM .pacnew: FAIL"* || "$doc_out" != *"PAM GNOME session type: FAIL"* || "$doc_out" != *"--pam-only --de gnome --no-keyring"* ]]; then
  doctor_ok=0
  doctor_report+=" pacnew-replaced-no-keyring rc=$doc_rc out=[$doc_out];"
fi

# PAM login.pacnew package replacement without saved desktop drops --update from hint
reset_doctor_gnome_fixture
: >"$doctor_state/lightxdm/install-choices"
cat >"$doctor_etc/pam.d/login" <<'EOF'
#%PAM-1.0
# updated pambase
auth       include      system-local-login
session    include      system-local-login
EOF
: >"$doctor_etc/pam.d/login.pacnew"
doc_rc=0
doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 1 || "$doc_out" != *"PAM .pacnew: FAIL"* ||
  "$doc_out" != *"restore with: "*"install.sh --pam-only --de gnome)"* ||
  "$doc_out" == *"--update"* || "$doc_out" == *"lightxdm-update"* ]]; then
  doctor_ok=0
  doctor_report+=" pacnew-replaced-no-saved-de rc=$doc_rc out=[$doc_out];"
fi

# Waiting login.pacnew on a no-keyring xfce install stays silent (even with a review backup and stock login), while a keyring install still warns
reset_doctor_gnome_fixture
rm -f "$doctor_home/.wayland-session" "$doctor_etc/lightxdm/pam-keyring" "$doctor_etc/lightxdm/gnome-session-type.conf"
printf 'de=xfce\nno_packages=1\nno_keyring=1\n' >"$doctor_state/lightxdm/install-choices"
cp "$REPO_ROOT/dotfiles/.xinitrc-xfce" "$doctor_home/.xinitrc"
chmod 755 "$doctor_home/.xinitrc"
cat >"$doctor_etc/pam.d/login" <<'EOF'
#%PAM-1.0
# updated pambase
auth       include      system-local-login
session    include      system-local-login
EOF
: >"$doctor_etc/pam.d/login.pacnew"
doc_rc=0
doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 0 || "$doc_out" != *"Doctor: PASS" || "$doc_out" == *"PAM .pacnew"* || "$doc_out" == *"WARN"* || "$doc_out" == *"FAIL"* ]]; then
  doctor_ok=0
  doctor_report+=" pacnew-waiting-no-keyring-xfce rc=$doc_rc out=[$doc_out];"
fi

printf 'de=xfce\nno_packages=1\n' >"$doctor_state/lightxdm/install-choices"
printf 'gnome\n' >"$doctor_etc/lightxdm/pam-keyring"
cat >"$doctor_etc/pam.d/login" <<'EOF'
#%PAM-1.0
auth       include      system-local-login
auth       optional   pam_gnome_keyring.so
session    include      system-local-login
session    optional   pam_gnome_keyring.so auto_start
EOF
sha256sum <"$doctor_etc/pam.d/login" | awk '{print $1}' >"$doctor_etc/lightxdm/pam-login-base"
doc_rc=0
doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 0 ||
  "$doc_out" != *"PAM .pacnew: WARN ($doctor_etc/pam.d/login.pacnew waiting — merge carefully without dropping lightXDM PAM lines, or preview automatic takeover with: "*"install.sh --pam-only --take-pacnew --dry-run)"* ||
  "$doc_out" != *"Doctor: PASS (0 issue(s), 1 warning(s))"* ]]; then
  doctor_ok=0
  doctor_report+=" pacnew-waiting-keyring-xfce rc=$doc_rc out=[$doc_out];"
fi

# Missing GNOME session-type conf file while block present (keyring install: hint omits --no-keyring; no_keyring=1 install: hint carries --no-keyring)
reset_doctor_gnome_fixture
rm -f "$doctor_etc/lightxdm/gnome-session-type.conf"
doc_rc=0
doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 1 || "$doc_out" != *"PAM GNOME session type: FAIL"* ||
  "$doc_out" != *"--pam-only --de gnome)"* || "$doc_out" == *"--no-keyring"* ]]; then
  doctor_ok=0
  doctor_report+=" missing-gnome-conf rc=$doc_rc out=[$doc_out];"
fi

printf 'de=gnome\nno_packages=1\nno_keyring=1\n' >"$doctor_state/lightxdm/install-choices"
doc_rc=0
doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 1 || "$doc_out" != *"PAM GNOME session type: FAIL"* ||
  "$doc_out" != *"--pam-only --de gnome --no-keyring)"* ]]; then
  doctor_ok=0
  doctor_report+=" missing-gnome-conf-no-keyring rc=$doc_rc out=[$doc_out];"
fi

: >"$doctor_state/lightxdm/install-choices"
doc_rc=0
doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 1 || "$doc_out" != *"PAM GNOME session type: FAIL"* ||
  "$doc_out" != *"--pam-only --de gnome)"* ]]; then
  doctor_ok=0
  doctor_report+=" missing-gnome-conf-unknown-de rc=$doc_rc out=[$doc_out];"
fi

rm -f "$doctor_home/.wayland-session"
printf 'de=xfce\nno_packages=1\n' >"$doctor_state/lightxdm/install-choices"
cp "$REPO_ROOT/dotfiles/.xinitrc-xfce" "$doctor_home/.xinitrc"
chmod 755 "$doctor_home/.xinitrc"
doc_rc=0
doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 1 || "$doc_out" != *"PAM GNOME session type: FAIL"* ||
  "$doc_out" != *"install.sh --fix)"* || "$doc_out" == *"--pam-only --de gnome"* ]]; then
  doctor_ok=0
  doctor_report+=" missing-gnome-conf-non-gnome rc=$doc_rc out=[$doc_out];"
fi

# Edited GNOME session-type PAM block requires manual removal or backup restore before running the restore/fix command
reset_doctor_gnome_fixture
sed -i '/gnome-session-type\.conf/d' "$doctor_etc/pam.d/login"
doc_rc=0
doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 1 || "$doc_out" != *"PAM GNOME session type: FAIL"* ||
  "$doc_out" != *"remove lightXDM's GNOME lines by hand or restore $doctor_etc/pam.d/login.lightxdm.bak"* ||
  "$doc_out" != *"install.sh --pam-only --de gnome)"* || "$doc_out" == *"--no-keyring"* ]]; then
  doctor_ok=0
  doctor_report+=" edited-gnome-block rc=$doc_rc out=[$doc_out];"
fi

printf 'de=gnome\nno_packages=1\nno_keyring=1\n' >"$doctor_state/lightxdm/install-choices"
doc_rc=0
doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 1 || "$doc_out" != *"PAM GNOME session type: FAIL"* ||
  "$doc_out" != *"remove lightXDM's GNOME lines by hand or restore $doctor_etc/pam.d/login.lightxdm.bak"* ||
  "$doc_out" != *"install.sh --pam-only --de gnome --no-keyring)"* ]]; then
  doctor_ok=0
  doctor_report+=" edited-gnome-block-no-keyring rc=$doc_rc out=[$doc_out];"
fi

rm -f "$doctor_home/.wayland-session"
printf 'de=xfce\nno_packages=1\n' >"$doctor_state/lightxdm/install-choices"
cp "$REPO_ROOT/dotfiles/.xinitrc-xfce" "$doctor_home/.xinitrc"
chmod 755 "$doctor_home/.xinitrc"
doc_rc=0
doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 1 || "$doc_out" != *"PAM GNOME session type: FAIL"* ||
  "$doc_out" != *"remove lightXDM's GNOME lines by hand or restore $doctor_etc/pam.d/login.lightxdm.bak"* ||
  "$doc_out" != *"install.sh --fix)"* || "$doc_out" == *"--pam-only --de gnome"* ]]; then
  doctor_ok=0
  doctor_report+=" edited-gnome-block-non-gnome rc=$doc_rc out=[$doc_out];"
fi

# GNOME session-type conf file without PAM block fails on gnome, warns with gnome restore on unknown de, and warns with --fix on non-GNOME de
reset_doctor_gnome_fixture
cat >"$doctor_etc/pam.d/login" <<'EOF'
#%PAM-1.0
auth       include      system-local-login
auth       optional   pam_gnome_keyring.so
session    include      system-local-login
session    optional   pam_gnome_keyring.so auto_start
EOF
doc_rc=0
doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 1 || "$doc_out" != *"PAM GNOME session type: FAIL (session-type file present without PAM block ($doctor_etc/lightxdm/gnome-session-type.conf)"* ||
  "$doc_out" != *"install.sh --pam-only --de gnome)"* || "$doc_out" == *"--no-keyring"* ]]; then
  doctor_ok=0
  doctor_report+=" file-without-block-gnome rc=$doc_rc out=[$doc_out];"
fi

: >"$doctor_state/lightxdm/install-choices"
doc_rc=0
doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 0 || "$doc_out" != *"PAM GNOME session type: WARN (session-type file present without PAM block ($doctor_etc/lightxdm/gnome-session-type.conf)"* ||
  "$doc_out" != *"install.sh --pam-only --de gnome)"* ]]; then
  doctor_ok=0
  doctor_report+=" file-without-block-unknown-de rc=$doc_rc out=[$doc_out];"
fi

rm -f "$doctor_home/.wayland-session"
printf 'de=xfce\nno_packages=1\n' >"$doctor_state/lightxdm/install-choices"
cp "$REPO_ROOT/dotfiles/.xinitrc-xfce" "$doctor_home/.xinitrc"
chmod 755 "$doctor_home/.xinitrc"
doc_rc=0
doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 0 || "$doc_out" != *"PAM GNOME session type: WARN (session-type file present without PAM block ($doctor_etc/lightxdm/gnome-session-type.conf)"* ||
  "$doc_out" != *"install.sh --fix)"* || "$doc_out" == *"--pam-only --de gnome"* ||
  "$doc_out" != *"Doctor: PASS (0 issue(s), 1 warning(s))"* ]]; then
  doctor_ok=0
  doctor_report+=" file-without-block-non-gnome rc=$doc_rc out=[$doc_out];"
fi

# GNOME session-type PAM block gated on another user warns with that user's name and the --pam-only fix
reset_doctor_gnome_fixture
sed -i 's/user != testuser/user != otheruser/' "$doctor_etc/pam.d/login"
doc_rc=0
doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 0 ||
  "$doc_out" != *"PAM GNOME session type: WARN (configured for otheruser ($doctor_etc/lightxdm/gnome-session-type.conf) — rewrite for testuser with: "*"install.sh --pam-only --de gnome)"* ||
  "$doc_out" != *"Doctor: PASS (0 issue(s), 1 warning(s))"* ]]; then
  doctor_ok=0
  doctor_report+=" other-user-gnome-block rc=$doc_rc out=[$doc_out];"
fi
doc_rc=0
doc_js_other_gnome="$(run_doctor_cmd --doctor --json 2>"$doctor_dir/doc_js_other_gnome.err")" || doc_rc=$?
if [[ $doc_rc -ne 0 || -s "$doctor_dir/doc_js_other_gnome.err" ]] ||
  ! JSON_OUT="$doc_js_other_gnome" PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
d = json.loads(os.environ["JSON_OUT"])
assert d["healthy"] is True and d["status"] == "warn", d
assert d["issues"] == 0 and d["warnings"] == 1, d
checks = {c["name"]: c for c in d["checks"]}
assert checks["PAM GNOME session type"]["status"] == "warn", checks
assert "otheruser" in checks["PAM GNOME session type"]["detail"], checks
assert "--pam-only --de gnome" in checks["PAM GNOME session type"]["detail"], checks
PY
then
  doctor_ok=0
  doctor_report+=" other-user-gnome-block-json rc=$doc_rc err=$(cat "$doctor_dir/doc_js_other_gnome.err") out=[$doc_js_other_gnome];"
fi

# Non-GNOME install (xfce) with another user's GNOME PAM block treats it as configured without warning
rm -f "$doctor_home/.wayland-session"
printf 'de=xfce\nno_packages=1\n' >"$doctor_state/lightxdm/install-choices"
cp "$REPO_ROOT/dotfiles/.xinitrc-xfce" "$doctor_home/.xinitrc"
chmod 755 "$doctor_home/.xinitrc"
doc_rc=0
doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 0 ||
  "$doc_out" != *"PAM GNOME session type: ok ($doctor_etc/lightxdm/gnome-session-type.conf)"* ||
  "$doc_out" == *"WARN"* || "$doc_out" == *"otheruser"* || "$doc_out" == *"--pam-only --de gnome"* ||
  "$doc_out" != *"Doctor: PASS" ]]; then
  doctor_ok=0
  doctor_report+=" other-user-xfce-block rc=$doc_rc out=[$doc_out];"
fi
doc_rc=0
doc_js_other_xfce="$(run_doctor_cmd --doctor --json 2>"$doctor_dir/doc_js_other_xfce.err")" || doc_rc=$?
if [[ $doc_rc -ne 0 || -s "$doctor_dir/doc_js_other_xfce.err" ]] ||
  ! JSON_OUT="$doc_js_other_xfce" PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
d = json.loads(os.environ["JSON_OUT"])
assert d["healthy"] is True and d["status"] == "pass", d
assert d["issues"] == 0 and d["warnings"] == 0, d
checks = {c["name"]: c for c in d["checks"]}
assert checks["PAM GNOME session type"]["status"] == "ok", checks
assert "otheruser" not in checks["PAM GNOME session type"]["detail"], checks
PY
then
  doctor_ok=0
  doctor_report+=" other-user-xfce-block-json rc=$doc_rc err=$(cat "$doctor_dir/doc_js_other_xfce.err") out=[$doc_js_other_xfce];"
fi

# Non-GNOME install (xfce) carrying a GNOME PAM block for the current user warns with --fix
reset_doctor_gnome_fixture
rm -f "$doctor_home/.wayland-session"
printf 'de=xfce\nno_packages=1\n' >"$doctor_state/lightxdm/install-choices"
cp "$REPO_ROOT/dotfiles/.xinitrc-xfce" "$doctor_home/.xinitrc"
chmod 755 "$doctor_home/.xinitrc"
doc_rc=0
doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 0 ||
  "$doc_out" != *"PAM GNOME session type: WARN ("*"fix with: "*"install.sh --fix)"* ||
  "$doc_out" == *"--pam-only --de gnome"* ||
  "$doc_out" != *"Doctor: PASS (0 issue(s), 1 warning(s))"* ]]; then
  doctor_ok=0
  doctor_report+=" stale-non-gnome-xfce-block rc=$doc_rc out=[$doc_out];"
fi
doc_rc=0
doc_js_stale_xfce="$(run_doctor_cmd --doctor --json 2>"$doctor_dir/doc_js_stale_xfce.err")" || doc_rc=$?
if [[ $doc_rc -ne 0 || -s "$doctor_dir/doc_js_stale_xfce.err" ]] ||
  ! JSON_OUT="$doc_js_stale_xfce" PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
d = json.loads(os.environ["JSON_OUT"])
assert d["healthy"] is True and d["status"] == "warn", d
assert d["issues"] == 0 and d["warnings"] == 1, d
checks = {c["name"]: c for c in d["checks"]}
assert checks["PAM GNOME session type"]["status"] == "warn", checks
assert "fix with:" in checks["PAM GNOME session type"]["detail"], checks
assert "--fix" in checks["PAM GNOME session type"]["detail"], checks
PY
then
  doctor_ok=0
  doctor_report+=" stale-non-gnome-xfce-block-json rc=$doc_rc err=$(cat "$doctor_dir/doc_js_stale_xfce.err") out=[$doc_js_stale_xfce];"
fi

# Masked getty@tty1 + re-enabled DM
reset_doctor_gnome_fixture
doc_rc=0
doc_out="$(FAKE_GETTY_STATE=masked FAKE_SDDM_STATE=enabled run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 1 || "$doc_out" != *"getty@tty1.service: FAIL (masked"* || "$doc_out" != *"Display managers: FAIL (sddm enabled — disable with: $CMD_INSTALL --fix (or: sudo systemctl disable sddm.service))"* ]]; then
  doctor_ok=0
  doctor_report+=" masked-getty-dm rc=$doc_rc out=[$doc_out];"
fi

# Two enabled display managers name all units in disable hint
reset_doctor_gnome_fixture
doc_rc=0
doc_out="$(FAKE_SDDM_STATE=enabled FAKE_LIGHTDM_STATE=enabled run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 1 || "$doc_out" != *"Display managers: FAIL (sddm lightdm enabled — disable with: $CMD_INSTALL --fix (or: sudo systemctl disable sddm.service lightdm.service))"* ]]; then
  doctor_ok=0
  doctor_report+=" two-dms-disable-hint rc=$doc_rc out=[$doc_out];"
fi

# An enabled sddm.service whose linked unit file systemctl link cannot put back (its target, opt/sddm.service, is itself
# a link), with no display-manager.service: the hint names the link the disable deletes for good, as --preflight does.
reset_doctor_gnome_fixture
mkdir -p "$doctor_dir/opt" "$doctor_dir/opt-1.2"
printf '[Service]\nExecStart=/usr/bin/sddm --patched\n[Install]\nWantedBy=graphical.target\n' >"$doctor_dir/opt-1.2/sddm.service"
ln -s -- "$doctor_dir/opt-1.2/sddm.service" "$doctor_dir/opt/sddm.service"
ln -s -- "$doctor_dir/opt/sddm.service" "$doctor_etc/systemd/system/sddm.service"
doc_rc=0
doc_out="$(SYSTEMD_UNIT_DIRS="$doctor_etc/systemd/system" FAKE_SDDM_STATE=enabled run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 1 || "$doc_out" != *"Display managers: FAIL (disabling sddm.service deletes $doctor_etc/systemd/system/sddm.service -> $doctor_dir/opt/sddm.service for good, which systemctl link cannot restore"* ||
  "$doc_out" == *"sudo systemctl disable sddm.service"* ]]; then
  doctor_ok=0
  doctor_report+=" chained-dm-hand-hint rc=$doc_rc out=[$doc_out];"
fi
rm -rf -- "${doctor_dir:?}/opt" "${doctor_dir:?}/opt-1.2"

# An enabled lightdm with no state file: --fix records the unit for uninstall.sh, so the hint names it;
# without a saved desktop --fix cannot run, so only the hand command is offered
reset_doctor_gnome_fixture
doc_rc=0
doc_out="$(FAKE_LIGHTDM_STATE=enabled run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 1 || -e "$doctor_etc/lightxdm/disabled-display-managers" ||
  "$doc_out" != *"Display managers: FAIL (lightdm enabled — disable with: $CMD_INSTALL --fix (or: sudo systemctl disable lightdm.service))"* ]]; then
  doctor_ok=0
  doctor_report+=" unrecorded-dm-fix-hint rc=$doc_rc out=[$doc_out];"
fi
printf 'no_packages=1\n' >"$doctor_state/lightxdm/install-choices"
doc_rc=0
doc_out="$(FAKE_LIGHTDM_STATE=enabled run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 1 || "$doc_out" != *"Display managers: FAIL (lightdm enabled — disable with: sudo systemctl disable lightdm.service)"* ]]; then
  doctor_ok=0
  doctor_report+=" no-de-dm-hand-hint rc=$doc_rc out=[$doc_out];"
fi
# An enabled sddm.service whose unit file is linked in from outside the unit path (systemctl enable /path for a WantedBy=
# unit, no display-manager.service): the hand command links it back after the disable, with a saved desktop or not.
for doc_dm_case in de no-de; do
  reset_doctor_gnome_fixture
  mkdir -p "$doctor_dir/opt"
  printf '[Service]\nExecStart=/usr/bin/sddm --patched\n[Install]\nWantedBy=graphical.target\n' >"$doctor_dir/opt/sddm.service"
  ln -s -- "$doctor_dir/opt/sddm.service" "$doctor_etc/systemd/system/sddm.service"
  doc_dm_want="sudo systemctl disable sddm.service && sudo systemctl link -- $doctor_dir/opt/sddm.service"
  if [[ "$doc_dm_case" == de ]]; then
    doc_dm_want="disable with: $CMD_INSTALL --fix (or: $doc_dm_want)"
  else
    printf 'no_packages=1\n' >"$doctor_state/lightxdm/install-choices"
    doc_dm_want="disable with: $doc_dm_want"
  fi
  doc_rc=0
  doc_out="$(SYSTEMD_UNIT_DIRS="$doctor_etc/systemd/system" FAKE_SDDM_STATE=enabled run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
  if [[ $doc_rc -ne 1 || "$doc_out" != *"Display managers: FAIL (sddm enabled — $doc_dm_want)"* ]]; then
    doctor_ok=0
    doctor_report+=" linked-dm-hand-hint-$doc_dm_case rc=$doc_rc out=[$doc_out];"
  fi
done
rm -rf -- "${doctor_dir:?}/opt"

# A non-empty regular display-manager.service is a unit of its own that graphical.target starts next to TTY1: the
# Display managers check fails with the move-aside remedy
reset_doctor_gnome_fixture
printf '[Service]\nExecStart=/usr/bin/true\n' >"$doctor_etc/systemd/system/display-manager.service"
printf -v doc_dm_remedy 'sudo mv -T --backup=numbered -- %q %q && sudo systemctl daemon-reload' \
  "$doctor_etc/systemd/system/display-manager.service" "$doctor_etc/systemd/system/display-manager.service.lightxdm-moved"
doc_rc=0
doc_js_dm_unit="$(run_doctor_cmd --doctor --json 2>"$doctor_dir/doc_js_dm_unit.err")" || doc_rc=$?
if [[ $doc_rc -ne 1 || -s "$doctor_dir/doc_js_dm_unit.err" ]] ||
  ! JSON_OUT="$doc_js_dm_unit" REMEDY="$doc_dm_remedy" PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
d = json.loads(os.environ["JSON_OUT"])
assert d["healthy"] is False and d["status"] == "fail", d
dm = {c["name"]: c for c in d["checks"]}["Display managers"]
assert dm["status"] == "fail" and "display-manager.service is a unit file" in dm["detail"], dm
assert dm["detail"].endswith("move it aside with: " + os.environ["REMEDY"]), dm
PY
then
  doctor_ok=0
  doctor_report+=" dm-unit-file-json rc=$doc_rc err=$(cat "$doctor_dir/doc_js_dm_unit.err") out=[$doc_js_dm_unit];"
fi
rm -f -- "$doctor_etc/systemd/system/display-manager.service"
# While that check fails the install and --fix stop as well, so the --fix remedies for a GNOME PAM block left on an
# xfce install and for a zsh login shell without the auto-start block or with an outdated one apply once it passes,
# and with a refused home too once both checks pass (--recover waits for the Home directory check alone). A link
# systemd starts at boot to a unit not enabled as a display manager fails it the same way, naming the target, and a
# link to a stock display manager masked for this boot only (its file declares the alias) fails it with the unmask that
# makes it an enabled unit --fix disables, text and JSON alike, so those remedies apply once it is unmasked (with a
# refused home, once the Home directory check passes too); so does a link to sddm.service linked in from outside the
# unit path and masked for this boot only, as the install links that file back after its disable. A link out of the unit
# path to a copy of that enabled display manager, which disabling it would delete for good, fails it with the move: its
# remedies wait for the check.
printf '[Service]\nExecStart=/usr/bin/true\n' >"$doctor_dir/kiosk.service"
mkdir -p "$doctor_dir/units"
printf '[Service]\nExecStart=/usr/bin/sddm\n[Install]\nAlias=display-manager.service\n' >"$doctor_dir/units/sddm.service"
printf '[Service]\nExecStart=/usr/bin/sddm --patched\n[Install]\nAlias=display-manager.service\n' >"$doctor_dir/sddm.service"
for doc_dm_row in file:home:bash link:home:zsh file:home:zsh-old file:missing_home:bash mask:home:bash mask:missing_home:bash \
  copy:home:bash linked-mask:home:bash; do
  IFS=: read -r doc_dm_kind doc_dm_home doc_dm_shell <<<"$doc_dm_row"
  reset_doctor_gnome_fixture
  rm -f "$doctor_home/.wayland-session"
  printf 'de=xfce\nno_packages=1\n' >"$doctor_state/lightxdm/install-choices"
  cp "$REPO_ROOT/dotfiles/.xinitrc-xfce" "$doctor_home/.xinitrc"
  chmod 755 "$doctor_home/.xinitrc"
  doc_dm_what="$doctor_etc/systemd/system/display-manager.service is a unit file of its own that graphical.target starts at boot next to TTY1"
  doc_dm_fix="move it aside with: $doc_dm_remedy" doc_dm_units="$SYSTEMD_UNIT_DIRS" doc_dm_sddm=disabled
  if [[ "$doc_dm_kind" == link ]]; then
    ln -s -- "$doctor_dir/kiosk.service" "$doctor_etc/systemd/system/display-manager.service"
    doc_dm_what="$doctor_etc/systemd/system/display-manager.service links to $doctor_dir/kiosk.service, which is not enabled as a display manager but which graphical.target still starts at boot next to TTY1"
  elif [[ "$doc_dm_kind" == mask ]]; then
    ln -s -- "$doctor_dir/units/sddm.service" "$doctor_etc/systemd/system/display-manager.service"
    doc_dm_what="$doctor_etc/systemd/system/display-manager.service links to sddm.service, which is masked for this boot only and starts again at the next boot"
    doc_dm_fix="unmask it with: sudo systemctl unmask --runtime sddm.service (or reboot without systemd.mask=sddm.service)"
    doc_dm_units="$doctor_dir/units" doc_dm_sddm=masked-runtime
  elif [[ "$doc_dm_kind" == copy ]]; then
    ln -s -- "$doctor_dir/sddm.service" "$doctor_etc/systemd/system/display-manager.service"
    doc_dm_what="$doctor_etc/systemd/system/display-manager.service links to $doctor_dir/sddm.service, a unit file outside systemd's unit directories that graphical.target starts at boot next to TTY1"
    doc_dm_units="$doctor_dir/units" doc_dm_sddm=enabled
  elif [[ "$doc_dm_kind" == linked-mask ]]; then
    ln -s -- "$doctor_dir/sddm.service" "$doctor_etc/systemd/system/sddm.service"
    ln -s -- "$doctor_etc/systemd/system/sddm.service" "$doctor_etc/systemd/system/display-manager.service"
    doc_dm_what="$doctor_etc/systemd/system/display-manager.service links to sddm.service, which is masked for this boot only and starts again at the next boot"
    doc_dm_fix="unmask it with: sudo systemctl unmask --runtime sddm.service (or reboot without systemd.mask=sddm.service)"
    doc_dm_units="$doctor_etc/systemd/system:$doctor_dir/units" doc_dm_sddm=masked-runtime
  else
    printf '[Service]\nExecStart=/usr/bin/true\n' >"$doctor_etc/systemd/system/display-manager.service"
  fi
  doc_dm_wait=" once the Display managers check passes" doc_dm_also=""
  [[ "$doc_dm_kind" != *mask ]] || doc_dm_wait=" once sddm.service is unmasked"
  if [[ "$doc_dm_home" != home ]]; then
    doc_dm_wait=" once the Home directory and Display managers checks pass"
    [[ "$doc_dm_kind" != *mask ]] || doc_dm_wait=" once the Home directory check passes and sddm.service is unmasked"
    doc_dm_also="--recover once the Home directory check passes)"
  elif [[ "$doc_dm_shell" == zsh ]]; then
    doc_dm_also="--setup-shell zsh (or: $CMD_INSTALL --fix$doc_dm_wait)"
  elif [[ "$doc_dm_shell" == zsh-old ]]; then
    printf '# >>> lightXDM TTY1 auto-start >>>\nexec startx\n# <<< lightXDM TTY1 auto-start <<<\n' >"$doctor_home/.zprofile"
    doc_dm_also="refresh with: $CMD_INSTALL --fix$doc_dm_wait (or: $CMD_INSTALL --setup-shell zsh)"
  fi
  doc_rc=0
  doc_out="$(SYSTEMD_UNIT_DIRS="$doc_dm_units" FAKE_SDDM_STATE="$doc_dm_sddm" FAKE_SHELL="/usr/bin/${doc_dm_shell%-old}" \
    doctor_home="$doctor_dir/$doc_dm_home" run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
  if [[ $doc_rc -ne 1 || "$doc_out" != *"Display managers: FAIL ($doc_dm_what — $doc_dm_fix)"* ||
    "$doc_out" != *"PAM GNOME session type: WARN ("*"— fix with: $CMD_INSTALL --fix$doc_dm_wait)"* || "$doc_out" != *"$doc_dm_also"* ]]; then
    doctor_ok=0
    doctor_report+=" dm-unit-file-wait $doc_dm_row rc=$doc_rc out=[$doc_out];"
  fi
done
reset_doctor_gnome_fixture
ln -s -- "$doctor_dir/units/sddm.service" "$doctor_etc/systemd/system/display-manager.service"
doc_rc=0
doc_js_dm_mask="$(SYSTEMD_UNIT_DIRS="$doctor_dir/units" FAKE_SDDM_STATE=masked-runtime run_doctor_cmd --doctor --json \
  2>"$doctor_dir/doc_js_dm_mask.err")" || doc_rc=$?
if [[ $doc_rc -ne 1 || -s "$doctor_dir/doc_js_dm_mask.err" ]] ||
  ! JSON_OUT="$doc_js_dm_mask" LINK="$doctor_etc/systemd/system/display-manager.service" PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
d = json.loads(os.environ["JSON_OUT"])
dm = {c["name"]: c for c in d["checks"]}["Display managers"]
assert dm["status"] == "fail", dm
assert dm["detail"].startswith(os.environ["LINK"] + " links to sddm.service, which is masked for this boot only and starts again at the next boot "), dm
assert dm["detail"].endswith(" unmask it with: sudo systemctl unmask --runtime sddm.service (or reboot without systemd.mask=sddm.service)"), dm
PY
then
  doctor_ok=0
  doctor_report+=" dm-masked-runtime-json rc=$doc_rc err=$(cat "$doctor_dir/doc_js_dm_mask.err") out=[$doc_js_dm_mask];"
fi
# Without a saved desktop, a broken ~/.xinitrc link and an outdated ~/.bash_profile name a plain install, which waits
# for that check too. So do the other install re-run remedies, those of the Install choices check and of a launcher
# without a saved desktop, and the --fix remedies for the GNOME PAM lines left on an xfce install: a block without its
# type file, a block without its user gate, and a type file left without the block. A symlinked state path names
# --update instead, which does not stop on display-manager.service, so its remedy waits for the Home directory check
# alone. Every row runs with a safe home, then with a home symlink root alone does not control (a missing home would
# hide the launcher fixtures from the doctor), where the remedies wait for both checks; the no-desktop row, the four
# rows of a state directory lightXDM cannot write and the five launcher rows run a third time on that home without
# display-manager.service, where they wait for the Home directory check alone.
for doc_dm_case in {safe,refused}:{no-desktop,state-link,choices-link,state-file,choices-dir,state-ro,state-ro-link,state-ro-no-desktop,state-ro-dir,wl-link,wl-dir-link,wl-dir,xi-dir-link,xi-dir,no-launcher,pam-no-type-file,pam-no-user-gate,pam-no-block} \
  refused-no-unit:{no-desktop,state-ro,state-ro-link,state-ro-no-desktop,state-ro-dir,wl-link,wl-dir-link,wl-dir,xi-dir-link,xi-dir}; do
  IFS=: read -r doc_dm_home doc_dm_row <<<"$doc_dm_case"
  reset_doctor_gnome_fixture
  [[ "$doc_dm_home" == refused-no-unit ]] ||
    printf '[Service]\nExecStart=/usr/bin/true\n' >"$doctor_etc/systemd/system/display-manager.service"
  case "$doc_dm_home" in
    safe) doc_dm_wait=" once the Display managers check passes" doc_dm_home_wait="" ;;
    refused) doc_dm_wait=" once the Home directory and Display managers checks pass" doc_dm_home_wait=" once the Home directory check passes" ;;
    *) doc_dm_wait=" once the Home directory check passes" doc_dm_home_wait=" once the Home directory check passes" ;;
  esac
  doc_dm_also=""
  case "$doc_dm_row" in
    no-desktop | wl-* | xi-* | no-launcher) rm -f "$doctor_home/.wayland-session" "$doctor_state/lightxdm/install-choices" ;;
    pam-*) printf 'de=xfce\nno_packages=1\n' >"$doctor_state/lightxdm/install-choices" ;;
  esac
  case "$doc_dm_row" in
    no-desktop)
      ln -s -- "$doctor_home/.xinitrc-missing" "$doctor_home/.xinitrc"
      printf '\n# older recorded bundled bash_profile version\n' >>"$doctor_home/.bash_profile"
      doc_dm_sum="$(sha256sum <"$doctor_home/.bash_profile")"
      printf '%s  .bash_profile\n' "${doc_dm_sum%% *}" >"$doctor_state/lightxdm/installed-dotfiles"
      doc_dm_want="broken symlink $doctor_home/.xinitrc — restore with: $CMD_INSTALL --de <id>"
      doc_dm_also="Outdated dotfiles: WARN ($doctor_home/.bash_profile — refresh with: $CMD_INSTALL --no-packages --de <id>"
      ;;
    state-link)
      mv "$doctor_state/lightxdm" "$doctor_dir/state_target"
      ln -s "$doctor_dir/state_target" "$doctor_state/lightxdm"
      doc_dm_want="Install choices: FAIL ($doctor_state/lightxdm is a symlink; lightXDM keeps its state only in real directories — make it a real directory, then re-run $doctor_update_cmd"
      doc_dm_wait="$doc_dm_home_wait"
      ;;
    choices-link)
      mv "$doctor_state/lightxdm/install-choices" "$doctor_dir/choices_target"
      ln -s "$doctor_dir/choices_target" "$doctor_state/lightxdm/install-choices"
      doc_dm_want="Install choices: FAIL ($doctor_state/lightxdm/install-choices is a symlink; re-run $CMD_INSTALL --de <id>"
      ;;
    state-file)
      rm -r "$doctor_state/lightxdm"
      : >"$doctor_state/lightxdm"
      doc_dm_want="Install choices: FAIL ($doctor_state/lightxdm is not a directory; make it a real directory, then re-run $CMD_INSTALL --de <id>"
      ;;
    choices-dir)
      rm "$doctor_state/lightxdm/install-choices"
      mkdir "$doctor_state/lightxdm/install-choices"
      doc_dm_want="Install choices: FAIL ($doctor_state/lightxdm/install-choices is not a regular file; remove it, then re-run $CMD_INSTALL --de <id>"
      ;;
    state-ro)
      # Root writes any directory, so this row runs as a user only. Left empty, the directory goes with the next reset.
      [[ $EUID -ne 0 ]] || continue
      rm "$doctor_state/lightxdm/install-choices"
      chmod 555 "$doctor_state/lightxdm"
      printf -v doc_dm_want 'Install choices: FAIL (%s is not writable, so the install choices cannot be saved — fix with: chmod u+rwx -- %q, then re-run %s --de <id>' \
        "$doctor_state/lightxdm" "$doctor_state/lightxdm" "$CMD_INSTALL"
      ;;
    state-ro-link)
      # As a user only too. The mode goes back after the run: the next reset's rm -rf could not empty the directory.
      [[ $EUID -ne 0 ]] || continue
      mv "$doctor_state/lightxdm/install-choices" "$doctor_dir/choices_target"
      ln -s "$doctor_dir/choices_target" "$doctor_state/lightxdm/install-choices"
      chmod 555 "$doctor_state/lightxdm"
      printf -v doc_dm_want 'Install choices: FAIL (%s/install-choices is a symlink and %s is not writable, so the install choices cannot be saved — fix with: chmod u+rwx -- %q, then re-run %s --de <id>' \
        "$doctor_state/lightxdm" "$doctor_state/lightxdm" "$doctor_state/lightxdm" "$CMD_INSTALL"
      ;;
    state-ro-no-desktop)
      [[ $EUID -ne 0 ]] || continue
      printf 'no_packages=0\n' >"$doctor_state/lightxdm/install-choices"
      chmod 555 "$doctor_state/lightxdm"
      printf -v doc_dm_want 'Install choices: FAIL (%s/install-choices has no desktop recorded and %s is not writable, so the install choices cannot be saved — fix with: chmod u+rwx -- %q, then re-run %s --de <id>' \
        "$doctor_state/lightxdm" "$doctor_state/lightxdm" "$doctor_state/lightxdm" "$CMD_INSTALL"
      ;;
    state-ro-dir)
      # As a user only too; the mode goes back after the run, as the next reset's rm -rf could not empty the directory.
      # The re-run's mv -T cannot replace a directory, so the remedy names its removal.
      [[ $EUID -ne 0 ]] || continue
      rm "$doctor_state/lightxdm/install-choices"
      mkdir "$doctor_state/lightxdm/install-choices"
      chmod 555 "$doctor_state/lightxdm"
      printf -v doc_dm_want 'Install choices: FAIL (%s is not writable, so the install choices cannot be saved — fix with: chmod u+rwx -- %q, then remove %s/install-choices (not a regular file) and re-run %s --de <id>' \
        "$doctor_state/lightxdm" "$doctor_state/lightxdm" "$doctor_state/lightxdm" "$CMD_INSTALL"
      ;;
    wl-link)
      ln -s -- "$doctor_home/.wayland-session-missing" "$doctor_home/.wayland-session"
      doc_dm_want="Session launcher: FAIL (broken symlink $doctor_home/.wayland-session — remove or run: $CMD_INSTALL --de <id>"
      ;;
    wl-dir-link)
      ln -s -- "$doctor_home/.config" "$doctor_home/.wayland-session"
      doc_dm_want="Session launcher: FAIL ($doctor_home/.wayland-session is a symlink to a non-regular file — remove or run: $CMD_INSTALL --de <id>"
      ;;
    wl-dir)
      mkdir "$doctor_home/.wayland-session"
      doc_dm_want="Session launcher: FAIL ($doctor_home/.wayland-session is not a regular file — move it aside, then run: $CMD_INSTALL --de <id>"
      ;;
    xi-dir-link)
      ln -s -- "$doctor_home/.config" "$doctor_home/.xinitrc"
      doc_dm_want="Session launcher: FAIL ($doctor_home/.xinitrc is a symlink to a non-regular file — restore with: $CMD_INSTALL --de <id>"
      ;;
    xi-dir)
      mkdir "$doctor_home/.xinitrc"
      doc_dm_want="Session launcher: FAIL ($doctor_home/.xinitrc is not a regular file — move it aside, then run: $CMD_INSTALL --de <id>"
      ;;
    no-launcher)
      printf 'no_packages=1\n' >"$doctor_state/lightxdm/install-choices"
      doc_dm_want="Session launcher: FAIL (missing $doctor_home/.wayland-session or $doctor_home/.xinitrc — re-run $CMD_INSTALL --de <id>"
      ;;
    pam-no-type-file)
      rm "$doctor_etc/lightxdm/gnome-session-type.conf"
      doc_dm_want="PAM GNOME session type: FAIL (missing $doctor_etc/lightxdm/gnome-session-type.conf referenced by $doctor_etc/pam.d/login — fix with: $CMD_INSTALL --fix"
      ;;
    pam-no-user-gate)
      sed -i '/quiet user != testuser$/d' "$doctor_etc/pam.d/login"
      doc_dm_want="PAM GNOME session type: FAIL (incomplete GNOME session-type block in $doctor_etc/pam.d/login — remove lightXDM's GNOME lines by hand or restore $doctor_etc/pam.d/login.lightxdm.bak, then fix with: $CMD_INSTALL --fix"
      ;;
    pam-no-block)
      sed -i '/^# lightXDM: GNOME on TTY1/,/pam_env\.so/d' "$doctor_etc/pam.d/login"
      doc_dm_want="PAM GNOME session type: WARN (session-type file present without PAM block ($doctor_etc/lightxdm/gnome-session-type.conf) — fix with: $CMD_INSTALL --fix"
      ;;
  esac
  doc_dm_root=""
  if [[ "$doc_dm_home" != safe ]]; then
    # A home link in a directory others can write, as the symlinked-home rows build it: the doctor refuses that home
    # but still reads the fixtures through it.
    doc_dm_mode="$(stat -c %a -- "$doctor_dir")"
    mv "$doctor_home" "$doctor_dir/home_real"
    ln -s "$doctor_dir/home_real" "$doctor_home"
    chmod g+w "$doctor_dir"
    doc_dm_root="$doctor_dir"
  fi
  doc_rc=0
  doc_out="$(LIGHTXDM_TRUSTED_ROOT="$doc_dm_root" run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
  if [[ "$doc_dm_home" != safe ]]; then
    chmod "$doc_dm_mode" "$doctor_dir"
    rm -f "$doctor_home"
    mv "$doctor_dir/home_real" "$doctor_home"
  fi
  [[ "$doc_dm_row" != state-ro-* ]] || chmod 755 "$doctor_state/lightxdm"
  rm -rf "$doctor_dir/state_target" "$doctor_dir/choices_target"
  if [[ $doc_rc -ne 1 || "$doc_out" != *"$doc_dm_want$doc_dm_wait)"* ||
    ( -n "$doc_dm_also" && "$doc_out" != *"$doc_dm_also$doc_dm_wait)"* ) ]]; then
    doctor_ok=0
    doctor_report+=" dm-unit-file-wait-$doc_dm_home-$doc_dm_row rc=$doc_rc out=[$doc_out];"
  fi
done
rm -rf -- "$doctor_etc/systemd/system/display-manager.service" "$doctor_dir/kiosk.service" "$doctor_dir/sddm.service" "$doctor_dir/units"

# Autologin enabled alongside configured PAM keyring emits warning
reset_doctor_gnome_fixture
cat >"$doctor_etc/getty@tty1.service.d/lightxdm-autologin.conf" <<'EOF'
[Service]
ExecStart=
ExecStart=-/sbin/agetty -o '-p -f -- \u' --noclear --autologin testuser %I $TERM
EOF
doc_rc=0
doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 0 || "$doc_out" != *"Autologin: WARN"* || "$doc_out" != *"Doctor: PASS (0 issue(s), 1 warning(s))"* ]]; then
  doctor_ok=0
  doctor_report+=" autologin-warn rc=$doc_rc out=[$doc_out];"
fi
if [[ "$doc_out" == *"systemd-homed"* ]]; then
  doctor_ok=0
  doctor_report+=" autologin-non-homed-default rc=$doc_rc out=[$doc_out];"
fi

# Autologin for a systemd-homed account names homed and the --login-mode password switch
doc_rc=0
doc_out="$(DOCTOR_HOMECTL_HOMED=1 run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 0 ||
  "$doc_out" != *"Autologin: WARN (enabled for testuser — "*"managed by systemd-homed; its home may not unlock with passwordless autologin — switch with: bash "*"install.sh --login-mode password"* ||
  "$doc_out" != *"Doctor: PASS (0 issue(s), 1 warning(s))"* ]]; then
  doctor_ok=0
  doctor_report+=" autologin-homed-warn rc=$doc_rc out=[$doc_out];"
fi

# homectl present but inspect fails (not a homed account): autologin report unchanged
doc_rc=0
doc_out="$(DOCTOR_HOMECTL_HOMED=0 run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 0 || "$doc_out" == *"systemd-homed"* ||
  "$doc_out" != *"Autologin: WARN (enabled for testuser"* ||
  "$doc_out" != *"Doctor: PASS (0 issue(s), 1 warning(s))"* ]]; then
  doctor_ok=0
  doctor_report+=" autologin-non-homed rc=$doc_rc out=[$doc_out];"
fi

# Autologin with no PAM keyring configured: OK for a plain account, WARN for a homed one
rm -f "$doctor_etc/lightxdm/pam-keyring"
printf '#%%PAM-1.0\nauth include system-local-login\nsession include system-local-login\n' >"$doctor_etc/pam.d/login"
doc_rc=0
doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
doc_homed_rc=0
doc_homed_out="$(DOCTOR_HOMECTL_HOMED=1 run_doctor_cmd --doctor 2>&1)" || doc_homed_rc=$?
if [[ "$doc_out" != *"Autologin: ok (enabled for testuser)"* || "$doc_out" == *"systemd-homed"* ]]; then
  doctor_ok=0
  doctor_report+=" autologin-plain-no-keyring rc=$doc_rc out=[$doc_out];"
fi
if [[ "$doc_homed_out" != *"Autologin: WARN (enabled for testuser — managed by systemd-homed; its home may not unlock with passwordless autologin — switch with: bash "*"install.sh --login-mode password)"* ]]; then
  doctor_ok=0
  doctor_report+=" autologin-homed-no-keyring rc=$doc_homed_rc out=[$doc_homed_out];"
fi

# return-to-shell stays quiet under lightXDM autologin and warns once TTY1 uses password login. The GNOME
# session-type file left without its PAM block above keeps one unrelated issue, so these rows skip the exit status.
: >"$doctor_home/.config/lightxdm/return-to-shell"
doc_rc=0
doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ "$doc_out" != *"Autologin: ok (enabled for testuser)"* || "$doc_out" == *"Return to shell"* ]]; then
  doctor_ok=0
  doctor_report+=" return-to-shell-autologin rc=$doc_rc out=[$doc_out];"
fi
rm -f "$doctor_etc/getty@tty1.service.d/lightxdm-autologin.conf"
doc_rc=0
doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
doc_rts_row="Return to shell: WARN (~/.config/lightxdm/return-to-shell keeps TTY1 logged in after the desktop exits while TTY1 uses password login: a crashed screen locker or compositor exits to that authenticated shell — remove it unless you accept this: rm ~/.config/lightxdm/return-to-shell)"
if [[ "$doc_out" != *"Autologin: ok (disabled)"* || "$doc_out" != *"$doc_rts_row"* ]]; then
  doctor_ok=0
  doctor_report+=" return-to-shell-password rc=$doc_rc out=[$doc_out];"
fi
rm -f "$doctor_home/.config/lightxdm/return-to-shell"
doc_rc=0
doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ "$doc_out" != *"Autologin: ok (disabled)"* || "$doc_out" == *"Return to shell"* ]]; then
  doctor_ok=0
  doctor_report+=" return-to-shell-absent rc=$doc_rc out=[$doc_out];"
fi

# Autologin targeting a missing account (getent rc 2) fails the Autologin check and exits 1;
# an unreachable directory service (getent rc 3) warns without failing.
reset_doctor_gnome_fixture
rm -f "$doctor_home/.wayland-session" "$doctor_etc/lightxdm/pam-keyring" "$doctor_etc/lightxdm/gnome-session-type.conf"
printf 'de=xfce\nno_packages=1\n' >"$doctor_state/lightxdm/install-choices"
cp "$REPO_ROOT/dotfiles/.xinitrc-xfce" "$doctor_home/.xinitrc"
chmod 755 "$doctor_home/.xinitrc"
printf '#%%PAM-1.0\nauth include system-local-login\nsession include system-local-login\n' >"$doctor_etc/pam.d/login"
cat >"$doctor_etc/getty@tty1.service.d/lightxdm-autologin.conf" <<'EOF'
[Service]
ExecStart=
ExecStart=-/sbin/agetty --noclear --autologin missinguser %I $TERM
EOF
doc_rc=0
doc_out="$(DOCTOR_GETENT_FAIL_USER=missinguser DOCTOR_GETENT_FAIL_RC=2 run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
doc_js_rc=0
doc_js_out="$(DOCTOR_GETENT_FAIL_USER=missinguser DOCTOR_GETENT_FAIL_RC=2 run_doctor_cmd --doctor --json 2>"$doctor_dir/doc_auto_miss.err")" || doc_js_rc=$?
if [[ $doc_rc -ne 1 || $doc_js_rc -ne 1 || -s "$doctor_dir/doc_auto_miss.err" ||
  "$doc_out" != *"Autologin: FAIL (enabled for missinguser — autologin account 'missinguser' does not exist; TTY1 cannot log in — disable with: sudo $CMD_AUTOLOGIN --disable)"* ||
  "$doc_out" != *"Doctor: FAIL (1 issue(s) found above)"* ]] ||
  ! JSON_OUT="$doc_js_out" EXP_CMD="$CMD_AUTOLOGIN" PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
d = json.loads(os.environ["JSON_OUT"])
assert d["healthy"] is False and d["status"] == "fail" and d["issues"] == 1 and d["warnings"] == 0, d
checks = {c["name"]: c for c in d["checks"]}
auto = checks["Autologin"]
assert auto["status"] == "fail", auto
assert auto["detail"] == (
    f"enabled for missinguser — autologin account 'missinguser' does not exist; "
    f"TTY1 cannot log in — disable with: sudo {os.environ['EXP_CMD']} --disable"
), auto
PY
then
  doctor_ok=0
  doctor_report+=" autologin-missing-account rc=$doc_rc/$doc_js_rc err=$(cat "$doctor_dir/doc_auto_miss.err") out=[$doc_out] js=[$doc_js_out];"
fi

doc_rc=0
doc_out="$(DOCTOR_GETENT_FAIL_USER=missinguser DOCTOR_GETENT_FAIL_RC=3 run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 0 ||
  "$doc_out" != *"Autologin: WARN (enabled for missinguser — could not verify autologin account 'missinguser' (getent exited 3).)"* ||
  "$doc_out" != *"Doctor: PASS (0 issue(s), 1 warning(s))"* ]]; then
  doctor_ok=0
  doctor_report+=" autologin-getent-rc3 rc=$doc_rc out=[$doc_out];"
fi

# Root-only unreadable PAM/autologin degrade softly to unknown (needs root)
if [[ $EUID -ne 0 ]]; then
  reset_doctor_gnome_fixture
  chmod 000 "$doctor_etc/pam.d/login" "$doctor_etc/lightxdm/pam-keyring" "$doctor_etc/lightxdm/gnome-session-type.conf" "$doctor_etc/getty@tty1.service.d"
  doc_rc=0
  doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
  chmod 755 "$doctor_etc/getty@tty1.service.d"
  chmod 644 "$doctor_etc/pam.d/login" "$doctor_etc/lightxdm/pam-keyring" "$doctor_etc/lightxdm/gnome-session-type.conf"
  if [[ $doc_rc -ne 0 || "$doc_out" != *"unknown (needs root)"* || "$doc_out" == *"Permission denied"* ]]; then
    doctor_ok=0
    doctor_report+=" unreadable-root-soft rc=$doc_rc out=[$doc_out];"
  fi

  reset_doctor_gnome_fixture
  chmod 000 "$doctor_etc/lightxdm"
  doc_rc=0
  doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
  chmod 755 "$doctor_etc/lightxdm"
  if [[ $doc_rc -ne 0 ||
    "$doc_out" != *"PAM GNOME session type: WARN (block present ($doctor_etc/lightxdm/gnome-session-type.conf: unknown, needs root))"* ||
    "$doc_out" != *"Display managers: WARN ($doctor_etc/lightxdm/disabled-display-managers: unknown (needs root))"* ||
    "$doc_out" != *"Doctor: PASS (0 issue(s),"* || "$doc_out" == *"Permission denied"* ]]; then
    doctor_ok=0
    doctor_report+=" block-present-needs-root rc=$doc_rc out=[$doc_out];"
  fi

  # unknown-needs-root: readable LOGIN_FILE without GNOME block + chmod 000 lightxdm dir
  reset_doctor_gnome_fixture
  cat >"$doctor_etc/pam.d/login" <<'EOF'
#%PAM-1.0
auth       include      system-local-login
auth       optional   pam_gnome_keyring.so
session    include      system-local-login
session    optional   pam_gnome_keyring.so auto_start
EOF
  chmod 000 "$doctor_etc/lightxdm"
  doc_rc=0
  doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
  chmod 755 "$doctor_etc/lightxdm"
  if [[ $doc_rc -ne 1 ||
    "$doc_out" != *"PAM GNOME session type: FAIL (GNOME Wayland session-type PAM block missing from $doctor_etc/pam.d/login; $doctor_etc/lightxdm/gnome-session-type.conf: unknown (needs root)"* ||
    "$doc_out" != *"--pam-only --de gnome)"* ||
    "$doc_out" != *"Doctor: FAIL"* || "$doc_out" == *"Permission denied"* ]]; then
    doctor_ok=0
    doctor_report+=" unknown-needs-root-gnome rc=$doc_rc out=[$doc_out];"
  fi

  rm -f "$doctor_home/.wayland-session"
  printf 'de=xfce\nno_packages=1\n' >"$doctor_state/lightxdm/install-choices"
  cp "$REPO_ROOT/dotfiles/.xinitrc-xfce" "$doctor_home/.xinitrc"
  chmod 755 "$doctor_home/.xinitrc"
  chmod 000 "$doctor_etc/lightxdm"
  doc_rc=0
  doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
  chmod 755 "$doctor_etc/lightxdm"
  if [[ $doc_rc -ne 0 ||
    "$doc_out" != *"PAM GNOME session type: WARN ($doctor_etc/lightxdm/gnome-session-type.conf: unknown (needs root))"* ||
    "$doc_out" != *"Doctor: PASS (0 issue(s),"* || "$doc_out" == *"Permission denied"* ]]; then
    doctor_ok=0
    doctor_report+=" unknown-needs-root-xfce rc=$doc_rc out=[$doc_out];"
  fi

  # Unreadable foreign autologin drop-in without lightxdm-autologin.conf warns instead of reporting disabled
  reset_doctor_gnome_fixture
  printf '[Service]\nExecStart=-/usr/bin/agetty --autologin alice --noclear %%I %s\n' "\$TERM" >"$doctor_etc/getty@tty1.service.d/99-custom.conf"
  chmod 000 "$doctor_etc/getty@tty1.service.d/99-custom.conf"
  doc_rc=0
  doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
  chmod 644 "$doctor_etc/getty@tty1.service.d/99-custom.conf"
  if [[ $doc_rc -ne 0 ||
    "$doc_out" != *"Autologin: WARN ($doctor_etc/getty@tty1.service.d: unknown (needs root))"* ||
    "$doc_out" != *"Doctor: PASS (0 issue(s), 1 warning(s))"* ||
    "$doc_out" == *"Autologin: ok"* || "$doc_out" == *"Permission denied"* ]]; then
    doctor_ok=0
    doctor_report+=" unreadable-foreign-autologin rc=$doc_rc out=[$doc_out];"
  fi

  # Enabled autologin without PAM keyring still warns when a foreign drop-in or LOGIN_FILE is unreadable
  reset_doctor_gnome_fixture
  rm -f "$doctor_home/.wayland-session" "$doctor_etc/lightxdm/pam-keyring" "$doctor_etc/lightxdm/gnome-session-type.conf"
  printf 'de=xfce\nno_packages=1\n' >"$doctor_state/lightxdm/install-choices"
  cp "$REPO_ROOT/dotfiles/.xinitrc-xfce" "$doctor_home/.xinitrc"
  chmod 755 "$doctor_home/.xinitrc"
  cat >"$doctor_etc/pam.d/login" <<'EOF'
#%PAM-1.0
auth       include      system-local-login
session    include      system-local-login
EOF
  cat >"$doctor_etc/getty@tty1.service.d/lightxdm-autologin.conf" <<'EOF'
[Service]
ExecStart=
ExecStart=-/sbin/agetty --noclear --autologin testuser %I $TERM
EOF
  printf '[Service]\nExecStart=\n' >"$doctor_etc/getty@tty1.service.d/99-custom.conf"
  chmod 000 "$doctor_etc/getty@tty1.service.d/99-custom.conf"
  doc_rc=0
  doc_js_auto="$(run_doctor_cmd --doctor --json 2>"$doctor_dir/doc_js_auto1.err")" || doc_rc=$?
  chmod 644 "$doctor_etc/getty@tty1.service.d/99-custom.conf"
  if [[ $doc_rc -ne 0 || -s "$doctor_dir/doc_js_auto1.err" ]] ||
    ! JSON_OUT="$doc_js_auto" PYTHONDONTWRITEBYTECODE=1 python3 -B - "$doctor_etc" <<'PY'
import json, os, sys
etc = sys.argv[1]
d = json.loads(os.environ["JSON_OUT"])
checks = {c["name"]: c for c in d["checks"]}
auto = checks["Autologin"]
assert auto["status"] == "warn", auto
assert "enabled for testuser" in auto["detail"], auto
assert f"{etc}/getty@tty1.service.d: unknown (needs root)" in auto["detail"], auto
PY
  then
    doctor_ok=0
    doctor_report+=" enabled-unreadable-dropin rc=$doc_rc err=$(cat "$doctor_dir/doc_js_auto1.err") out=[$doc_js_auto];"
  fi

  rm -f "$doctor_etc/getty@tty1.service.d/99-custom.conf"
  chmod 000 "$doctor_etc/pam.d/login"
  doc_rc=0
  doc_js_auto="$(run_doctor_cmd --doctor --json 2>"$doctor_dir/doc_js_auto2.err")" || doc_rc=$?
  chmod 644 "$doctor_etc/pam.d/login"
  if [[ $doc_rc -ne 0 || -s "$doctor_dir/doc_js_auto2.err" ]] ||
    ! JSON_OUT="$doc_js_auto" PYTHONDONTWRITEBYTECODE=1 python3 -B - "$doctor_etc" <<'PY'
import json, os, sys
etc = sys.argv[1]
d = json.loads(os.environ["JSON_OUT"])
checks = {c["name"]: c for c in d["checks"]}
auto = checks["Autologin"]
assert auto["status"] == "warn", auto
assert "enabled for testuser" in auto["detail"], auto
assert f"{etc}/pam.d/login: unknown (needs root)" in auto["detail"], auto
PY
  then
    doctor_ok=0
    doctor_report+=" enabled-unreadable-login rc=$doc_rc err=$(cat "$doctor_dir/doc_js_auto2.err") out=[$doc_js_auto];"
  fi

  # Disabled lightXDM autologin preserves foreign drop-in warnings alongside unreadable drop-ins
  reset_doctor_gnome_fixture
  printf '[Service]\nExecStart=-/usr/bin/agetty --autologin alice --noclear %%I %s\n' "\$TERM" >"$doctor_etc/getty@tty1.service.d/01-foreign.conf"
  printf '[Service]\nExecStart=\n' >"$doctor_etc/getty@tty1.service.d/98-other.conf"
  chmod 000 "$doctor_etc/getty@tty1.service.d/98-other.conf"
  doc_rc=0
  doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
  chmod 644 "$doctor_etc/getty@tty1.service.d/98-other.conf"
  if [[ $doc_rc -ne 0 ||
    "$doc_out" != *"still enables autologin."* ||
    "$doc_out" != *"$doctor_etc/getty@tty1.service.d: unknown (needs root)"* ||
    "$doc_out" == *"Permission denied"* ]]; then
    doctor_ok=0
    doctor_report+=" disabled-foreign-and-unreadable rc=$doc_rc out=[$doc_out];"
  fi

  # Isolated unsearchable DM_STATE_FILE parent directory warns instead of reporting ok (none enabled)
  reset_doctor_gnome_fixture
  mkdir -p "$doctor_etc/dm_priv"
  printf 'custom-dm.service\n' >"$doctor_etc/dm_priv/disabled-display-managers"
  chmod 000 "$doctor_etc/dm_priv"
  doc_rc=0
  doc_out="$(DOCTOR_DM_STATE_FILE="$doctor_etc/dm_priv/disabled-display-managers" run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
  chmod 755 "$doctor_etc/dm_priv"
  if [[ $doc_rc -ne 0 ||
    "$doc_out" != *"Display managers: WARN ($doctor_etc/dm_priv/disabled-display-managers: unknown (needs root))"* ||
    "$doc_out" != *"Doctor: PASS (0 issue(s), 1 warning(s))"* ||
    "$doc_out" == *"Display managers: ok"* || "$doc_out" == *"Permission denied"* ]]; then
    doctor_ok=0
    doctor_report+=" unreadable-dm-state-dir rc=$doc_rc out=[$doc_out];"
  fi
fi

# A DM_STATE_FILE line whose unit uninstall.sh refuses fails Display managers instead of reporting ok (none enabled),
# and uninstall.sh --dry-run refuses the same file; valid records with a tab target and blank lines stay ok
reset_doctor_gnome_fixture
dm_rec_file="$doctor_etc/lightxdm/disabled-display-managers"
printf 'sddm.service\nbad name\n' >"$dm_rec_file"
dm_rec_want="Display managers: FAIL ($dm_rec_file records the invalid unit name bad\\ name, so uninstall.sh refuses the file — edit or remove that line with sudo)"
doc_rc=0
doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 1 || "$doc_out" != *"$dm_rec_want"* || "$doc_out" == *"Display managers: ok"* ]]; then
  doctor_ok=0
  doctor_report+=" dm-record-invalid-unit rc=$doc_rc out=[$doc_out];"
fi
doc_rc=0
doc_js_dm_rec="$(run_doctor_cmd --doctor --json 2>"$doctor_dir/doc_js_dm_rec.err")" || doc_rc=$?
if [[ $doc_rc -ne 1 || -s "$doctor_dir/doc_js_dm_rec.err" ]] ||
  ! JSON_OUT="$doc_js_dm_rec" DM_REC_FILE="$dm_rec_file" PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
d = json.loads(os.environ["JSON_OUT"])
checks = {c["name"]: c for c in d["checks"]}
assert checks["Display managers"]["status"] == "fail", checks["Display managers"]
assert checks["Display managers"]["detail"] == os.environ["DM_REC_FILE"] + " records the invalid unit name bad\\ name, so uninstall.sh refuses the file — edit or remove that line with sudo", checks["Display managers"]
assert d["issues"] == sum(1 for c in d["checks"] if c["status"] == "fail")
PY
then
  doctor_ok=0
  doctor_report+=" dm-record-invalid-unit-json rc=$doc_rc err=$(cat "$doctor_dir/doc_js_dm_rec.err") out=[$doc_js_dm_rec];"
fi
dm_rec_un_rc=0
dm_rec_un_out="$(env -u SUDO_USER HOME="$doctor_home" TARGET_HOME="$doctor_home" XDG_STATE_HOME="$doctor_state" \
  LOGIN_FILE="$doctor_etc/pam.d/login" GNOME_SESSION_TYPE_DEST="$doctor_etc/lightxdm/gnome-session-type.conf" \
  PAM_KEYRING_STATE="$doctor_etc/lightxdm/pam-keyring" PAM_LOGIN_BASE_STATE="$doctor_etc/lightxdm/pam-login-base" \
  DM_STATE_FILE="$dm_rec_file" DISPLAY_MANAGER_LINK="$doctor_etc/systemd/system/display-manager.service" \
  OVERRIDE_DIR="$doctor_etc/getty@tty1.service.d" POLKIT_RULE="$doctor_etc/missing-polkit.rules" \
  DOCTOR_SUDO_LOG="$doctor_dir/sudo.log" PATH="$doctor_bin:/usr/bin:/bin" bash "$REPO_ROOT/uninstall.sh" --dry-run 2>&1)" || dm_rec_un_rc=$?
if [[ $dm_rec_un_rc -ne 0 ||
  "$dm_rec_un_out" != *"Warning: Invalid display manager unit name in $dm_rec_file. Uninstall would stop before making changes."* ]]; then
  doctor_ok=0
  doctor_report+=" dm-record-invalid-unit-uninstall rc=$dm_rec_un_rc out=[$dm_rec_un_out];"
fi
# While that line is there (or a real directory occupies DM_STATE_FILE), the install, its dry run and --preflight
# refuse to hand an enabled display manager over (before sudo and any disable), --fix refuses non-regular records
# directly, none of the install/preflight runs refuses on or mentions the record with no enabled display manager, and
# --update --dry-run stays unchanged because --update disables no display manager.
dm_rec_detail="$dm_rec_file records the invalid unit name bad\\ name, so uninstall.sh refuses the file — edit or remove that line with sudo"
dm_rec_refuse="=> $dm_rec_detail"
dm_rec_dir_detail="$dm_rec_file is a directory, so lightXDM cannot save rollback records — move it aside with: sudo $(move_aside_cmd "$dm_rec_file" .lightxdm-moved)"
dm_rec_dir_refuse="=> $dm_rec_dir_detail"
for dm_rec_kind in invalid-unit directory; do
  rm -rf "$dm_rec_file"
  if [[ "$dm_rec_kind" == invalid-unit ]]; then
    printf 'bad name\ngdm.service\n' >"$dm_rec_file"
    dm_rec_case_detail="$dm_rec_detail"
    dm_rec_case_refuse="$dm_rec_refuse"
    dm_rec_case_token="invalid unit name"
  else
    mkdir "$dm_rec_file"
    dm_rec_case_detail="$dm_rec_dir_detail"
    dm_rec_case_refuse="$dm_rec_dir_refuse"
    dm_rec_case_token="is a directory"
  fi
  for dm_rec_args in \
    "--fix --de gnome" \
    "--fix --dry-run --de gnome" \
    "--non-interactive --no-packages --de gnome" \
    "--non-interactive --no-packages --dry-run --de gnome" \
    "--preflight" \
    "--preflight --json" \
    "--update --dry-run"; do
    for dm_rec_lightdm in enabled disabled; do
      rm -f "$doctor_dir/sudo.log" "$doctor_dir/dm_rec.err"
      dm_rec_rc=0
      if [[ "$dm_rec_args" == "--preflight --json" ]]; then
        dm_rec_out="$(FAKE_LIGHTDM_STATE="$dm_rec_lightdm" run_doctor_cmd --preflight --json 2>"$doctor_dir/dm_rec.err")" || dm_rec_rc=$?
      else
        # shellcheck disable=SC2086  # dm_rec_args is a word list
        dm_rec_out="$(FAKE_LIGHTDM_STATE="$dm_rec_lightdm" run_doctor_cmd $dm_rec_args 2>&1)" || dm_rec_rc=$?
      fi
      case "$dm_rec_kind:$dm_rec_args:$dm_rec_lightdm" in
        *:"--update --dry-run":enabled)
          if [[ $dm_rec_rc -ne 0 || "$dm_rec_out" != *"Display manager: lightdm.service (stays enabled: --update)"* ||
            "$dm_rec_out" == *"$dm_rec_case_detail"* || "$dm_rec_out" == *"$dm_rec_case_token"* || -e "$doctor_dir/sudo.log" ]]; then
            doctor_ok=0
            doctor_report+=" dm-record-$dm_rec_kind-update[$dm_rec_args] rc=$dm_rec_rc sudo=[$(cat "$doctor_dir/sudo.log" 2>/dev/null || true)] out=[$dm_rec_out];"
          fi
          ;;
        *:"--update --dry-run":disabled)
          if [[ $dm_rec_rc -ne 0 || "$dm_rec_out" != *"Display managers: none enabled"* ||
            "$dm_rec_out" == *"$dm_rec_case_detail"* || "$dm_rec_out" == *"$dm_rec_case_token"* || -e "$doctor_dir/sudo.log" ]]; then
            doctor_ok=0
            doctor_report+=" dm-record-$dm_rec_kind-update-no-dm[$dm_rec_args] rc=$dm_rec_rc out=[$dm_rec_out];"
          fi
          ;;
        *:"--preflight":enabled)
          if [[ $dm_rec_rc -eq 0 || "$dm_rec_out" != *"Display managers: FAIL ($dm_rec_case_detail)"* ||
            "$dm_rec_out" == *"install will disable cleanly"* || "$dm_rec_out" != *"Preflight: FAIL ("* ||
            -e "$doctor_dir/sudo.log" ]]; then
            doctor_ok=0
            doctor_report+=" dm-record-$dm_rec_kind-refuse[$dm_rec_args] rc=$dm_rec_rc sudo=[$(cat "$doctor_dir/sudo.log" 2>/dev/null || true)] out=[$dm_rec_out];"
          fi
          ;;
        *:"--preflight":disabled)
          if [[ ( $EUID -ne 0 && $dm_rec_rc -ne 0 ) || "$dm_rec_out" != *"Display managers: ok (none enabled)"* ||
            "$dm_rec_out" == *"$dm_rec_file"* || "$dm_rec_out" == *"$dm_rec_case_token"* || -e "$doctor_dir/sudo.log" ]]; then
            doctor_ok=0
            doctor_report+=" dm-record-$dm_rec_kind-no-dm[$dm_rec_args] rc=$dm_rec_rc out=[$dm_rec_out];"
          fi
          ;;
        *:"--preflight --json":enabled)
          if [[ $dm_rec_rc -eq 0 || -s "$doctor_dir/dm_rec.err" || -e "$doctor_dir/sudo.log" ]] ||
            ! JSON_OUT="$dm_rec_out" DM_REC_DETAIL="$dm_rec_case_detail" PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
d = json.loads(os.environ["JSON_OUT"])
assert d["mode"] == "preflight", d
assert d["ready"] is False and d["status"] == "fail", d
assert d["next_step"] is None, d
checks = {c["name"]: c for c in d["checks"]}
assert checks["Display managers"]["status"] == "fail", checks["Display managers"]
assert checks["Display managers"]["detail"] == os.environ["DM_REC_DETAIL"], checks["Display managers"]
assert d["blockers"] == sum(1 for c in d["checks"] if c["status"] == "fail") >= 1, d
PY
          then
            doctor_ok=0
            doctor_report+=" dm-record-$dm_rec_kind-refuse[$dm_rec_args] rc=$dm_rec_rc err=$(cat "$doctor_dir/dm_rec.err" 2>/dev/null || true) sudo=[$(cat "$doctor_dir/sudo.log" 2>/dev/null || true)] out=[$dm_rec_out];"
          fi
          ;;
        *:"--preflight --json":disabled)
          if [[ ( $EUID -ne 0 && $dm_rec_rc -ne 0 ) || -s "$doctor_dir/dm_rec.err" || -e "$doctor_dir/sudo.log" ||
            "$dm_rec_out" == *"$dm_rec_file"* || "$dm_rec_out" == *"$dm_rec_case_token"* ]] ||
            ! JSON_OUT="$dm_rec_out" PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
d = json.loads(os.environ["JSON_OUT"])
assert d["mode"] == "preflight", d
checks = {c["name"]: c for c in d["checks"]}
assert checks["Display managers"]["status"] == "ok", checks["Display managers"]
assert checks["Display managers"]["detail"] == "none enabled", checks["Display managers"]
PY
          then
            doctor_ok=0
            doctor_report+=" dm-record-$dm_rec_kind-no-dm[$dm_rec_args] rc=$dm_rec_rc err=$(cat "$doctor_dir/dm_rec.err" 2>/dev/null || true) out=[$dm_rec_out];"
          fi
          ;;
        directory:"--fix "*:*)
          if [[ $dm_rec_rc -eq 0 || "$dm_rec_out" != *"=> ERROR: $dm_rec_file exists and is not a regular file."* ||
            -e "$doctor_dir/sudo.log" ]]; then
            doctor_ok=0
            doctor_report+=" dm-record-directory-fix[$dm_rec_args:$dm_rec_lightdm] rc=$dm_rec_rc sudo=[$(cat "$doctor_dir/sudo.log" 2>/dev/null || true)] out=[$dm_rec_out];"
          fi
          ;;
        *:*:enabled)
          if [[ $dm_rec_rc -eq 0 || "$dm_rec_out" != *"$dm_rec_case_refuse"* || -e "$doctor_dir/sudo.log" ]]; then
            doctor_ok=0
            doctor_report+=" dm-record-$dm_rec_kind-refuse[$dm_rec_args] rc=$dm_rec_rc sudo=[$(cat "$doctor_dir/sudo.log" 2>/dev/null || true)] out=[$dm_rec_out];"
          fi
          ;;
        *:*:disabled)
          if [[ "$dm_rec_out" == *"$dm_rec_case_refuse"* ||
            ( "$dm_rec_args" != "--fix --de gnome" && "$dm_rec_out" == *"$dm_rec_case_token"* ) ||
            ( "$dm_rec_args" == *"--dry-run"* && ( $dm_rec_rc -ne 0 || -e "$doctor_dir/sudo.log" ) ) ]]; then
            doctor_ok=0
            doctor_report+=" dm-record-$dm_rec_kind-no-dm[$dm_rec_args] rc=$dm_rec_rc sudo=[$(cat "$doctor_dir/sudo.log" 2>/dev/null || true)] out=[$dm_rec_out];"
          fi
          ;;
      esac
    done
  done
done
# With an established owner, enabled LightDM, and a directory at DM_STATE_FILE, live installation stops before
# sudo, package installation, install-pending, home writes, or PAM edits.
dm_dir_live="$doctor_dir/dm_dir_live"
rm -rf "$dm_dir_live" "$doctor_dir/sudo.log"
mkdir -p "$dm_dir_live/bin" "$dm_dir_live/home" "$dm_dir_live/state"
cat >"$dm_dir_live/bin/sudo" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"${DOCTOR_SUDO_LOG:?}"
[[ "${1:-}" != -n ]] || shift
[[ "${1:-}" != -v ]] || exit 0
exec "$@"
EOF
cat >"$dm_dir_live/bin/pacman" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"${DM_DIR_PACMAN_LOG:?}"
case "${1:-}" in
  -T) printf '%s\n' "${@:2}"; exit 127 ;;
  -Qqo) printf 'pambase\n' ;;
  -Qii) printf '%s [unmodified]\n' "${LOGIN_FILE:-/etc/pam.d/login}" ;;
esac
exit 0
EOF
chmod +x "$dm_dir_live/bin/sudo" "$dm_dir_live/bin/pacman"
cp -- "$doctor_etc/pam.d/login" "$dm_dir_live/login.orig"
cat >"$doctor_etc/pam.d/login" <<'EOF'
#%PAM-1.0
auth       include      system-local-login
session    include      system-local-login
EOF
cp -- "$doctor_etc/pam.d/login" "$dm_dir_live/login.before"
dm_rec_rc=0
dm_rec_out="$(DM_DIR_PACMAN_LOG="$dm_dir_live/pacman.log" FAKE_LIGHTDM_STATE=enabled \
  DOCTOR_PATH="$dm_dir_live/bin:$doctor_bin:/usr/bin:/bin" \
  doctor_home="$dm_dir_live/home" doctor_state="$dm_dir_live/state" \
  run_doctor_cmd --non-interactive --de gnome 2>&1)" || dm_rec_rc=$?
if [[ $dm_rec_rc -eq 0 || "$dm_rec_out" != *"$dm_rec_dir_refuse"* ||
  -e "$doctor_dir/sudo.log" || -e "$dm_dir_live/pacman.log" ||
  -e "$dm_dir_live/state/lightxdm/install-pending" ||
  -n "$(ls -A "$dm_dir_live/home")" ||
  ! -d "$dm_rec_file" || -L "$dm_rec_file" ]] ||
  ! cmp -s "$doctor_etc/pam.d/login" "$dm_dir_live/login.before"; then
  doctor_ok=0
  doctor_report+=" dm-record-directory-live-stop rc=$dm_rec_rc sudo=[$(cat "$doctor_dir/sudo.log" 2>/dev/null || true)] pkg=[$(cat "$dm_dir_live/pacman.log" 2>/dev/null || true)] home=[$(ls -A "$dm_dir_live/home")] out=[$dm_rec_out];"
fi
mv -- "$dm_dir_live/login.orig" "$doctor_etc/pam.d/login"
rm -rf "$dm_dir_live" "$doctor_dir/sudo.log"
# Unit-file and linked-unit handover blockers still rank ahead of a directory at DM_STATE_FILE.
printf '[Service]\nExecStart=/usr/bin/true\n' >"$doctor_etc/systemd/system/display-manager.service"
for dm_rec_args in "--preflight" "--non-interactive --no-packages --dry-run --de gnome"; do
  dm_rec_rc=0
  # shellcheck disable=SC2086  # dm_rec_args is a word list
  dm_rec_out="$(FAKE_LIGHTDM_STATE=enabled run_doctor_cmd $dm_rec_args 2>&1)" || dm_rec_rc=$?
  if [[ $dm_rec_rc -eq 0 || "$dm_rec_out" != *"$doctor_etc/systemd/system/display-manager.service is a unit file of its own"* ||
    "$dm_rec_out" == *"is a directory"* ]]; then
    doctor_ok=0
    doctor_report+=" dm-record-dir-rank-unit-file[$dm_rec_args] rc=$dm_rec_rc out=[$dm_rec_out];"
  fi
done
rm -f "$doctor_etc/systemd/system/display-manager.service"
mkdir -p "$doctor_dir/dm_dir_units" "$doctor_dir/dm_dir_ext"
printf '[Service]\nExecStart=/usr/bin/lightdm\n' >"$doctor_dir/dm_dir_ext/other.service"
ln -s -- "$doctor_dir/dm_dir_ext/other.service" "$doctor_dir/dm_dir_units/lightdm.service"
for dm_rec_args in "--preflight" "--non-interactive --no-packages --dry-run --de gnome"; do
  dm_rec_rc=0
  # shellcheck disable=SC2086  # dm_rec_args is a word list
  dm_rec_out="$(SYSTEMD_UNIT_DIRS="$doctor_dir/dm_dir_units" FAKE_LIGHTDM_STATE=enabled run_doctor_cmd $dm_rec_args 2>&1)" || dm_rec_rc=$?
  if [[ $dm_rec_rc -eq 0 || "$dm_rec_out" != *"systemctl link cannot restore"* ||
    "$dm_rec_out" == *"is a directory"* ]]; then
    doctor_ok=0
    doctor_report+=" dm-record-dir-rank-linked-unit[$dm_rec_args] rc=$dm_rec_rc out=[$dm_rec_out];"
  fi
done
rm -rf "$doctor_dir/dm_dir_units" "$doctor_dir/dm_dir_ext"
rmdir "$dm_rec_file"
printf 'bad name\ngdm.service\n' >"$dm_rec_file"
# Preflight's display-manager unit-file check still ranks ahead of an invalid DM_STATE_FILE record.
printf '[Service]\nExecStart=/usr/bin/true\n' >"$doctor_etc/systemd/system/display-manager.service"
dm_rec_rc=0
dm_rec_out="$(FAKE_LIGHTDM_STATE=enabled run_doctor_cmd --preflight 2>&1)" || dm_rec_rc=$?
rm -f "$doctor_etc/systemd/system/display-manager.service"
if [[ $dm_rec_rc -eq 0 || "$dm_rec_out" != *"Display managers: FAIL ($doctor_etc/systemd/system/display-manager.service is a unit file of its own"* ||
  "$dm_rec_out" == *"invalid unit name"* ]]; then
  doctor_ok=0
  doctor_report+=" dm-record-preflight-rank-unit-file rc=$dm_rec_rc out=[$dm_rec_out];"
fi
rm -f "$doctor_dir/sudo.log" "$doctor_dir/dm_rec.err"
# While the invalid DM_STATE_FILE line blocks a handover (with an enabled display manager), --doctor's --fix and
# install remedies wait for the Display managers check (and combine with the Home directory check when refused); with
# no enabled display manager they do not.
rm -f "$doctor_home/.gpg-agent-gnome"
for dm_rec_lightdm in enabled disabled; do
  doc_rc=0
  doc_out="$(FAKE_LIGHTDM_STATE="$dm_rec_lightdm" run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
  if [[ "$dm_rec_lightdm" == enabled ]]; then
    if [[ $doc_rc -ne 1 ||
      "$doc_out" != *"Display managers: FAIL (lightdm enabled ($dm_rec_detail))"* ||
      "$doc_out" != *"Helper dotfiles: FAIL ($doctor_home/.gpg-agent-gnome is missing — inspect or restore with: $CMD_INSTALL --fix once the Display managers check passes)"* ]]; then
      doctor_ok=0
      doctor_report+=" dm-record-invalid-unit-wait-enabled rc=$doc_rc out=[$doc_out];"
    fi
  else
    if [[ $doc_rc -ne 1 ||
      "$doc_out" != *"Display managers: FAIL ($dm_rec_detail)"* ||
      "$doc_out" != *"Helper dotfiles: FAIL ($doctor_home/.gpg-agent-gnome is missing — inspect or restore with: $CMD_INSTALL --fix)"* ||
      "$doc_out" == *" once the Display managers check passes"* ]]; then
      doctor_ok=0
      doctor_report+=" dm-record-invalid-unit-wait-disabled rc=$doc_rc out=[$doc_out];"
    fi
  fi
done
# An invalid DM_STATE_FILE line beside a re-enabled recorded unit outside DM_LIST still causes --fix (and its dry
# run) to refuse before sudo, and keeps --doctor's wait clause on remedies.
printf 'bad name\ngreetd.service\n' >"$dm_rec_file"
for dm_rec_args in \
  "--fix --dry-run --de gnome" \
  "--fix --de gnome"; do
  rm -f "$doctor_dir/sudo.log"
  dm_rec_rc=0
  # shellcheck disable=SC2086  # dm_rec_args is a word list
  dm_rec_out="$(FAKE_GREETD_STATE=enabled FAKE_LIGHTDM_STATE=disabled run_doctor_cmd $dm_rec_args 2>&1)" || dm_rec_rc=$?
  if [[ $dm_rec_rc -eq 0 || "$dm_rec_out" != *"$dm_rec_refuse"* || -e "$doctor_dir/sudo.log" ]]; then
    doctor_ok=0
    doctor_report+=" dm-record-invalid-unit-extra-refuse[$dm_rec_args] rc=$dm_rec_rc sudo=[$(cat "$doctor_dir/sudo.log" 2>/dev/null || true)] out=[$dm_rec_out];"
  fi
done
rm -f "$doctor_dir/sudo.log"
doc_rc=0
doc_out="$(FAKE_GREETD_STATE=enabled FAKE_LIGHTDM_STATE=disabled run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 1 ||
  "$doc_out" != *"Display managers: FAIL (greetd enabled ($dm_rec_detail))"* ||
  "$doc_out" != *"Helper dotfiles: FAIL ($doctor_home/.gpg-agent-gnome is missing — inspect or restore with: $CMD_INSTALL --fix once the Display managers check passes)"* ]]; then
  doctor_ok=0
  doctor_report+=" dm-record-invalid-unit-extra-wait rc=$doc_rc out=[$doc_out];"
fi
printf 'bad name\ngdm.service\n' >"$dm_rec_file"
# With a runtime-masked display-manager.service link alongside a blocking invalid record, remedies still wait for the
# Display managers check rather than unmasking alone.
mkdir -p "$doctor_dir/dm_rec_units"
printf '[Service]\nExecStart=/usr/bin/sddm\n[Install]\nAlias=display-manager.service\n' >"$doctor_dir/dm_rec_units/sddm.service"
ln -s -- "$doctor_dir/dm_rec_units/sddm.service" "$doctor_etc/systemd/system/display-manager.service"
doc_rc=0
doc_out="$(SYSTEMD_UNIT_DIRS="$doctor_dir/dm_rec_units" FAKE_SDDM_STATE=masked-runtime FAKE_LIGHTDM_STATE=enabled run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
rm -rf "$doctor_dir/dm_rec_units" "$doctor_etc/systemd/system/display-manager.service"
if [[ $doc_rc -ne 1 ||
  "$doc_out" != *"Display managers: FAIL (lightdm enabled ($dm_rec_detail))"* ||
  "$doc_out" != *"Helper dotfiles: FAIL ($doctor_home/.gpg-agent-gnome is missing — inspect or restore with: $CMD_INSTALL --fix once the Display managers check passes)"* ||
  "$doc_out" == *"sddm.service is unmasked"* ]]; then
  doctor_ok=0
  doctor_report+=" dm-record-invalid-unit-wait-mask rc=$doc_rc out=[$doc_out];"
fi
install -m744 "$REPO_ROOT/dotfiles/.gpg-agent-gnome" "$doctor_home/.gpg-agent-gnome"
mv "$doctor_state/lightxdm/install-choices" "$doctor_dir/dm_rec_choices_target"
ln -s "$doctor_dir/dm_rec_choices_target" "$doctor_state/lightxdm/install-choices"
for dm_rec_lightdm in enabled disabled; do
  doc_rc=0
  doc_out="$(FAKE_LIGHTDM_STATE="$dm_rec_lightdm" doctor_home="$doctor_dir/missing_home" run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
  if [[ "$dm_rec_lightdm" == enabled ]]; then
    dm_rec_wait=" once the Home directory and Display managers checks pass"
  else
    dm_rec_wait=" once the Home directory check passes"
  fi
  if [[ $doc_rc -ne 1 ||
    "$doc_out" != *"Install choices: FAIL ($doctor_state/lightxdm/install-choices is a symlink; re-run $CMD_INSTALL --de <id>$dm_rec_wait)"* ]]; then
    doctor_ok=0
    doctor_report+=" dm-record-invalid-unit-home-wait-$dm_rec_lightdm rc=$doc_rc out=[$doc_out];"
  fi
done
rm -f "$doctor_state/lightxdm/install-choices"
mv "$doctor_dir/dm_rec_choices_target" "$doctor_state/lightxdm/install-choices"
printf 'sddm.service\t%s\n\nlightdm.service\n' "$doctor_etc/sddm.service" >"$dm_rec_file"
doc_rc=0
doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 0 || "$doc_out" != *"Display managers: ok (none enabled)"* || "$doc_out" == *"invalid unit name"* ]]; then
  doctor_ok=0
  doctor_report+=" dm-record-valid-tab-blank rc=$doc_rc out=[$doc_out];"
fi
# A symlinked record keeps its symlink row in --doctor and is ignored by --preflight even when its target holds an invalid unit
mkdir -p "$doctor_dir/dm_rec_real"
printf 'bad name\n' >"$doctor_dir/dm_rec_real/disabled-display-managers"
rm -f "$dm_rec_file"
ln -s "$doctor_dir/dm_rec_real/disabled-display-managers" "$dm_rec_file"
doc_rc=0
doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
dm_rec_pf_rc=0
dm_rec_pf_out="$(FAKE_LIGHTDM_STATE=enabled run_doctor_cmd --preflight 2>&1)" || dm_rec_pf_rc=$?
rm -rf "$dm_rec_file" "$doctor_dir/dm_rec_real"
if [[ $doc_rc -ne 1 ||
  "$doc_out" != *"Display managers: FAIL ($dm_rec_file or its directory is a symlink; lightXDM ignores symlinks)"* ||
  "$doc_out" == *"invalid unit name"* ||
  ( $EUID -ne 0 && $dm_rec_pf_rc -ne 0 ) ||
  "$dm_rec_pf_out" != *"Display managers: lightdm enabled (install will disable cleanly; uninstall restores)"* ||
  "$dm_rec_pf_out" == *"invalid unit name"* ]]; then
  doctor_ok=0
  doctor_report+=" dm-record-symlink-invalid-unit rc=$doc_rc pf_rc=$dm_rec_pf_rc out=[$doc_out] pf_out=[$dm_rec_pf_out];"
fi
# A leaf symlink pointing at a directory keeps its --doctor symlink row and existing leaf-symlink replacement semantics.
mkdir -p "$doctor_dir/dm_rec_real_dir"
ln -s "$doctor_dir/dm_rec_real_dir" "$dm_rec_file"
doc_rc=0
doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
dm_rec_pf_rc=0
dm_rec_pf_out="$(FAKE_LIGHTDM_STATE=enabled run_doctor_cmd --preflight 2>&1)" || dm_rec_pf_rc=$?
rm -f "$doctor_dir/sudo.log"
dm_rec_dr_rc=0
dm_rec_dr_out="$(FAKE_LIGHTDM_STATE=enabled run_doctor_cmd --non-interactive --no-packages --dry-run --de gnome 2>&1)" || dm_rec_dr_rc=$?
if [[ $doc_rc -ne 1 ||
  "$doc_out" != *"Display managers: FAIL ($dm_rec_file or its directory is a symlink; lightXDM ignores symlinks)"* ||
  ( $EUID -ne 0 && $dm_rec_pf_rc -ne 0 ) ||
  "$dm_rec_pf_out" != *"Display managers: lightdm enabled (install will disable cleanly; uninstall restores)"* ||
  "$dm_rec_pf_out" == *"is a directory"* ||
  $dm_rec_dr_rc -ne 0 || "$dm_rec_dr_out" == *"is a directory"* || -e "$doctor_dir/sudo.log" ]]; then
  doctor_ok=0
  doctor_report+=" dm-record-symlink-dir rc=$doc_rc pf_rc=$dm_rec_pf_rc dr_rc=$dm_rec_dr_rc out=[$doc_out] pf_out=[$dm_rec_pf_out] dr_out=[$dm_rec_dr_out];"
fi
rm -rf "$dm_rec_file" "$doctor_dir/dm_rec_real_dir" "$doctor_dir/sudo.log"

# --doctor judges records with valid_dm_unit, uninstall.sh with load_dm_state_records: both must accept the same lines
dm_rule_rec="$(mktemp "$doctor_dir/dm_rule_rec.XXXXXX")"
dm_rule_mismatch="$(DM_STATE_FILE="$dm_rule_rec" bash -c '
  source "$1/lib/display-managers.sh" && source "$1/lib/uninstall-display-managers.sh" || exit 1
  shift
  printf -v tab "\t"
  for line in "$@"; do
    printf "%s\n" "$line" >"$DM_STATE_FILE"
    unit="${line%%"$tab"*}"
    un_ok=0
    if load_dm_state_records && [[ ${#dm_units[@]} -eq 1 && "${dm_units[0]}" == "$unit" ]]; then un_ok=1; fi
    dm_ok=0
    if valid_dm_unit "$unit"; then dm_ok=1; fi
    [[ $un_ok -eq $dm_ok ]] || printf " %q:doctor=%s,uninstall=%s" "$line" "$dm_ok" "$un_ok"
  done
' _ "$REPO_ROOT" sddm.service ly@tty1.service a:b_c-d.e.service 'a\b.service' $'sddm.service\t/x/sddm.service' \
  .service -x.service x.socket x.service.bak 'a b.service' x/y.service ä.service $'x\r.service' 2>&1)" ||
  dm_rule_mismatch+=" rc=$?"
rm -f "$dm_rule_rec"
if [[ -z "$dm_rule_mismatch" ]]; then
  pass "valid_dm_unit and uninstall.sh's load_dm_state_records accept and refuse the same display-manager record lines"
else
  fail "valid_dm_unit vs load_dm_state_records disagree:$dm_rule_mismatch"
fi

# Valid regular-file LOGIN_FILE symlinks and searchable symlinked /etc/pam.d dirs pass; broken/non-regular symlinks fail
reset_doctor_gnome_fixture
mv "$doctor_etc/pam.d/login" "$doctor_etc/real_login"
ln -s "$doctor_etc/real_login" "$doctor_etc/pam.d/login"
doc_rc=0
doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 0 || "$doc_out" != *"Doctor: PASS" || "$doc_out" == *"warning(s)"* || "$doc_out" == *"WARN"* ||
  "$doc_out" != *"PAM keyring: ok ($doctor_etc/pam.d/login)"* ||
  "$doc_out" != *"PAM GNOME session type: ok ($doctor_etc/lightxdm/gnome-session-type.conf)"* ]]; then
  doctor_ok=0
  doctor_report+=" sym-login-regular rc=$doc_rc out=[$doc_out];"
fi

reset_doctor_gnome_fixture
mv "$doctor_etc/pam.d" "$doctor_etc/real_pamd"
ln -s "$doctor_etc/real_pamd" "$doctor_etc/pam.d"
doc_rc=0
doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 0 || "$doc_out" != *"Doctor: PASS" || "$doc_out" == *"warning(s)"* || "$doc_out" == *"WARN"* ||
  "$doc_out" != *"PAM keyring: ok ($doctor_etc/pam.d/login)"* ]]; then
  doctor_ok=0
  doctor_report+=" sym-pamd-dir rc=$doc_rc out=[$doc_out];"
fi

# Password-less PAM auth rules (sufficient or bracketed success=done/jump) before the keyring rule warn in --doctor
# (a) sufficient pam_fprintd.so in included system-local-login warns in both text and --json without failing --doctor
reset_doctor_gnome_fixture
printf '#%%PAM-1.0\nauth sufficient pam_fprintd.so\nauth include system-login\n' >"$doctor_etc/pam.d/system-local-login"
printf '#%%PAM-1.0\nauth required pam_unix.so\n' >"$doctor_etc/pam.d/system-login"
doc_pwless_detail="$doctor_etc/pam.d/system-local-login: pam_fprintd.so can finish TTY1 login without the password pam_gnome_keyring.so needs; after a fingerprint or key login the keyring stays locked — type the password at TTY1 (skip the scan) or unlock it in the desktop"
doc_rc=0
doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
doc_js_rc=0
doc_js_pwless="$(run_doctor_cmd --doctor --json 2>"$doctor_dir/doc_pwless_a.err")" || doc_js_rc=$?
if [[ $doc_rc -ne 0 || $doc_js_rc -ne 0 || -s "$doctor_dir/doc_pwless_a.err" || -e "$doctor_dir/sudo.log" ||
  "$doc_out" != *"PAM password-less login: WARN ($doc_pwless_detail)"* ||
  "$doc_out" != *"Doctor: PASS (0 issue(s), 1 warning(s))"* ]] ||
  ! JSON_OUT="$doc_js_pwless" WANT_DETAIL="$doc_pwless_detail" PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
d = json.loads(os.environ["JSON_OUT"])
assert d["healthy"] is True and d["status"] == "warn", d
assert d["issues"] == 0 and d["warnings"] == 1, d
hits = [c for c in d["checks"] if c["name"] == "PAM password-less login"]
assert hits == [{"name": "PAM password-less login", "status": "warn", "detail": os.environ["WANT_DETAIL"]}], hits
PY
then
  doctor_ok=0
  doctor_report+=" pam-pwless-fprintd rc=$doc_rc js_rc=$doc_js_rc err=$(cat "$doctor_dir/doc_pwless_a.err") out=[$doc_out] js=[$doc_js_pwless];"
fi
rm -f "$doctor_dir/doc_pwless_a.err"

# (b) optional pam_fprintd.so cannot finish login alone: no warning row
reset_doctor_gnome_fixture
printf '#%%PAM-1.0\nauth optional pam_fprintd.so\nauth include system-login\n' >"$doctor_etc/pam.d/system-local-login"
printf '#%%PAM-1.0\nauth required pam_unix.so\n' >"$doctor_etc/pam.d/system-login"
doc_rc=0
doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 0 || -e "$doctor_dir/sudo.log" || "$doc_out" != *"Doctor: PASS" ||
  "$doc_out" == *"warning(s)"* || "$doc_out" == *"WARN"* || "$doc_out" == *"PAM password-less login"* ]]; then
  doctor_ok=0
  doctor_report+=" pam-pwless-optional rc=$doc_rc out=[$doc_out];"
fi

# (c) bracketed jump control [success=1 default=ignore] pam_u2f.so before pam_unix.so warns naming pam_u2f.so
reset_doctor_gnome_fixture
printf '#%%PAM-1.0\nauth [success=1 default=ignore] pam_u2f.so\nauth required pam_unix.so\n' >"$doctor_etc/pam.d/system-local-login"
doc_rc=0
doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 0 || -e "$doctor_dir/sudo.log" ||
  "$doc_out" != *"PAM password-less login: WARN ($doctor_etc/pam.d/system-local-login: pam_u2f.so can finish TTY1 login without the password pam_gnome_keyring.so needs;"* ||
  "$doc_out" != *"Doctor: PASS (0 issue(s), 1 warning(s))"* ]]; then
  doctor_ok=0
  doctor_report+=" pam-pwless-u2f-jump rc=$doc_rc out=[$doc_out];"
fi

# (d) self-including system-local-login terminates via the visited set and emits no warning row
reset_doctor_gnome_fixture
printf '#%%PAM-1.0\nauth include system-local-login\n' >"$doctor_etc/pam.d/system-local-login"
doc_rc=0
doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 0 || -e "$doctor_dir/sudo.log" || "$doc_out" != *"Doctor: PASS" ||
  "$doc_out" == *"warning(s)"* || "$doc_out" == *"WARN"* || "$doc_out" == *"PAM password-less login"* ]]; then
  doctor_ok=0
  doctor_report+=" pam-pwless-self-include rc=$doc_rc out=[$doc_out];"
fi

# (e) no_keyring=1 in install-choices suppresses the password-less login warning row
reset_doctor_gnome_fixture
printf 'no_keyring=1\n' >>"$doctor_state/lightxdm/install-choices"
printf '#%%PAM-1.0\nauth sufficient pam_fprintd.so\nauth include system-login\n' >"$doctor_etc/pam.d/system-local-login"
printf '#%%PAM-1.0\nauth required pam_unix.so\n' >"$doctor_etc/pam.d/system-login"
doc_rc=0
doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 0 || -e "$doctor_dir/sudo.log" || "$doc_out" != *"Doctor: PASS" ||
  "$doc_out" == *"warning(s)"* || "$doc_out" == *"WARN"* || "$doc_out" == *"PAM password-less login"* ]]; then
  doctor_ok=0
  doctor_report+=" pam-pwless-no-keyring rc=$doc_rc out=[$doc_out];"
fi

# (f) stop-at-keyring same-file return: sufficient pam_fprintd.so placed after login's keyring auth line gives no warning row
reset_doctor_gnome_fixture
printf '#%%PAM-1.0\nauth required pam_unix.so\n' >"$doctor_etc/pam.d/system-local-login"
cat >"$doctor_etc/pam.d/login" <<EOF
#%PAM-1.0
auth       include      system-local-login
auth       optional   pam_gnome_keyring.so
auth       sufficient pam_fprintd.so
# lightXDM: GNOME on TTY1 needs a wayland session type (uninstall.sh removes this)
session    [success=2 default=ignore] pam_succeed_if.so quiet tty notin tty1:/dev/tty1
session    [success=1 default=ignore] pam_succeed_if.so quiet user != testuser
session    optional   pam_env.so readenv=0 user_readenv=0 conffile=$doctor_etc/lightxdm/gnome-session-type.conf
session    include      system-local-login
session    optional   pam_gnome_keyring.so auto_start
EOF
doc_rc=0
doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 0 || -e "$doctor_dir/sudo.log" || "$doc_out" != *"Doctor: PASS" ||
  "$doc_out" == *"warning(s)"* || "$doc_out" == *"WARN"* || "$doc_out" == *"PAM password-less login"* ]]; then
  doctor_ok=0
  doctor_report+=" pam-pwless-after-keyring rc=$doc_rc out=[$doc_out];"
fi

# (g) stop-at-keyring stopped=1 propagation: keyring auth rule in included file stops walking later sufficient pam_fprintd.so in login
reset_doctor_gnome_fixture
printf '#%%PAM-1.0\nauth required pam_unix.so\nauth optional pam_gnome_keyring.so\n' >"$doctor_etc/pam.d/system-local-login"
cat >"$doctor_etc/pam.d/login" <<EOF
#%PAM-1.0
auth       include      system-local-login
auth       sufficient pam_fprintd.so
auth       optional   pam_gnome_keyring.so
# lightXDM: GNOME on TTY1 needs a wayland session type (uninstall.sh removes this)
session    [success=2 default=ignore] pam_succeed_if.so quiet tty notin tty1:/dev/tty1
session    [success=1 default=ignore] pam_succeed_if.so quiet user != testuser
session    optional   pam_env.so readenv=0 user_readenv=0 conffile=$doctor_etc/lightxdm/gnome-session-type.conf
session    include      system-local-login
session    optional   pam_gnome_keyring.so auto_start
EOF
doc_rc=0
doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 0 || -e "$doctor_dir/sudo.log" || "$doc_out" != *"Doctor: PASS" ||
  "$doc_out" == *"warning(s)"* || "$doc_out" == *"WARN"* || "$doc_out" == *"PAM password-less login"* ]]; then
  doctor_ok=0
  doctor_report+=" pam-pwless-stopped-include rc=$doc_rc out=[$doc_out];"
fi

# (h) success=done control: [success=done default=ignore] pam_howdy.so warns naming pam_howdy.so
reset_doctor_gnome_fixture
printf '#%%PAM-1.0\nauth [success=done default=ignore] pam_howdy.so\nauth required pam_unix.so\n' >"$doctor_etc/pam.d/system-local-login"
doc_rc=0
doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 0 || -e "$doctor_dir/sudo.log" ||
  "$doc_out" != *"PAM password-less login: WARN ($doctor_etc/pam.d/system-local-login: pam_howdy.so can finish TTY1 login without the password pam_gnome_keyring.so needs;"* ||
  "$doc_out" != *"Doctor: PASS (0 issue(s), 1 warning(s))"* ]]; then
  doctor_ok=0
  doctor_report+=" pam-pwless-success-done rc=$doc_rc out=[$doc_out];"
fi

# (i) success=0 guard: [success=0 default=ignore] pam_u2f.so is not flagged and gives no warning row
reset_doctor_gnome_fixture
printf '#%%PAM-1.0\nauth [success=0 default=ignore] pam_u2f.so\nauth required pam_unix.so\n' >"$doctor_etc/pam.d/system-local-login"
doc_rc=0
doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 0 || -e "$doctor_dir/sudo.log" || "$doc_out" != *"Doctor: PASS" ||
  "$doc_out" == *"warning(s)"* || "$doc_out" == *"WARN"* || "$doc_out" == *"PAM password-less login"* ]]; then
  doctor_ok=0
  doctor_report+=" pam-pwless-success-zero rc=$doc_rc out=[$doc_out];"
fi

# (j) -auth prefix strip: -auth sufficient pam_fprintd.so warns naming pam_fprintd.so
reset_doctor_gnome_fixture
printf '#%%PAM-1.0\n-auth sufficient pam_fprintd.so\nauth required pam_unix.so\n' >"$doctor_etc/pam.d/system-local-login"
doc_rc=0
doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 0 || -e "$doctor_dir/sudo.log" ||
  "$doc_out" != *"PAM password-less login: WARN ($doctor_etc/pam.d/system-local-login: pam_fprintd.so can finish TTY1 login without the password pam_gnome_keyring.so needs;"* ||
  "$doc_out" != *"Doctor: PASS (0 issue(s), 1 warning(s))"* ]]; then
  doctor_ok=0
  doctor_report+=" pam-pwless-dash-auth rc=$doc_rc out=[$doc_out];"
fi

# (k) substack include branch: auth substack system-login reaches sufficient pam_fprintd.so in system-login
reset_doctor_gnome_fixture
printf '#%%PAM-1.0\nauth substack system-login\n' >"$doctor_etc/pam.d/system-local-login"
printf '#%%PAM-1.0\nauth sufficient pam_fprintd.so\nauth required pam_unix.so\n' >"$doctor_etc/pam.d/system-login"
doc_rc=0
doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 0 || -e "$doctor_dir/sudo.log" ||
  "$doc_out" != *"PAM password-less login: WARN ($doctor_etc/pam.d/system-login: pam_fprintd.so can finish TTY1 login without the password pam_gnome_keyring.so needs;"* ||
  "$doc_out" != *"Doctor: PASS (0 issue(s), 1 warning(s))"* ]]; then
  doctor_ok=0
  doctor_report+=" pam-pwless-substack rc=$doc_rc out=[$doc_out];"
fi

# (l) @include directive branch: @include system-login reaches sufficient pam_fprintd.so in system-login
reset_doctor_gnome_fixture
printf '#%%PAM-1.0\n@include system-login\n' >"$doctor_etc/pam.d/system-local-login"
printf '#%%PAM-1.0\nauth sufficient pam_fprintd.so\nauth required pam_unix.so\n' >"$doctor_etc/pam.d/system-login"
doc_rc=0
doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 0 || -e "$doctor_dir/sudo.log" ||
  "$doc_out" != *"PAM password-less login: WARN ($doctor_etc/pam.d/system-login: pam_fprintd.so can finish TTY1 login without the password pam_gnome_keyring.so needs;"* ||
  "$doc_out" != *"Doctor: PASS (0 issue(s), 1 warning(s))"* ]]; then
  doctor_ok=0
  doctor_report+=" pam-pwless-at-include rc=$doc_rc out=[$doc_out];"
fi

# (m) backslash continuation branch: rule split with a trailing backslash warns naming pam_fprintd.so
reset_doctor_gnome_fixture
cat >"$doctor_etc/pam.d/system-local-login" <<'EOF'
#%PAM-1.0
auth sufficient \
  pam_fprintd.so
auth required pam_unix.so
EOF
doc_rc=0
doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 0 || -e "$doctor_dir/sudo.log" ||
  "$doc_out" != *"PAM password-less login: WARN ($doctor_etc/pam.d/system-local-login: pam_fprintd.so can finish TTY1 login without the password pam_gnome_keyring.so needs;"* ||
  "$doc_out" != *"Doctor: PASS (0 issue(s), 1 warning(s))"* ]]; then
  doctor_ok=0
  doctor_report+=" pam-pwless-continuation rc=$doc_rc out=[$doc_out];"
fi

# (n) absolute module path strip: /usr/lib/security/pam_u2f.so is reported as pam_u2f.so
reset_doctor_gnome_fixture
printf '#%%PAM-1.0\nauth sufficient /usr/lib/security/pam_u2f.so\nauth required pam_unix.so\n' >"$doctor_etc/pam.d/system-local-login"
doc_rc=0
doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 0 || -e "$doctor_dir/sudo.log" ||
  "$doc_out" != *"PAM password-less login: WARN ($doctor_etc/pam.d/system-local-login: pam_u2f.so can finish TTY1 login without the password pam_gnome_keyring.so needs;"* ||
  "$doc_out" == *"/usr/lib/security/pam_u2f.so"* ||
  "$doc_out" != *"Doctor: PASS (0 issue(s), 1 warning(s))"* ]]; then
  doctor_ok=0
  doctor_report+=" pam-pwless-abs-module rc=$doc_rc out=[$doc_out];"
fi

# (o) kwallet keyring detail branch: kwallet login fixture warns naming pam_kwallet5.so
reset_doctor_gnome_fixture
mv "$doctor_home/.gpg-agent-gnome" "$doctor_home/.gpg-agent-kwallet"
rm -f "$doctor_home/.wayland-session" "$doctor_etc/lightxdm/gnome-session-type.conf"
printf 'de=plasma\nno_packages=1\n' >"$doctor_state/lightxdm/install-choices"
cp "$REPO_ROOT/dotfiles/.wayland-session-plasma" "$doctor_home/.wayland-session"
chmod 755 "$doctor_home/.wayland-session"
mkdir -p "$doctor_root/usr/lib"
printf '#!/usr/bin/env bash\nexit 0\n' >"$doctor_root/usr/lib/plasma-dbus-run-session-if-needed"
printf '#!/usr/bin/env bash\nexit 0\n' >"$doctor_root/usr/bin/startplasma-wayland"
chmod +x "$doctor_root/usr/lib/plasma-dbus-run-session-if-needed" "$doctor_root/usr/bin/startplasma-wayland"
: >"$doctor_root/usr/lib/security/pam_kwallet5.so"
printf 'kwallet\n' >"$doctor_etc/lightxdm/pam-keyring"
cat >"$doctor_etc/pam.d/login" <<EOF
#%PAM-1.0
auth       include      system-local-login
$PAM_KWALLET_AUTH
session    include      system-local-login
$PAM_KWALLET_SESSION
EOF
printf '#%%PAM-1.0\nauth sufficient pam_fprintd.so\nauth required pam_unix.so\n' >"$doctor_etc/pam.d/system-local-login"
doc_rc=0
doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
rm -f "$doctor_root/usr/lib/security/pam_kwallet5.so" "$doctor_root/usr/lib/plasma-dbus-run-session-if-needed" "$doctor_root/usr/bin/startplasma-wayland"
if [[ $doc_rc -ne 0 || -e "$doctor_dir/sudo.log" ||
  "$doc_out" != *"PAM password-less login: WARN ($doctor_etc/pam.d/system-local-login: pam_fprintd.so can finish TTY1 login without the password pam_kwallet5.so needs;"* ||
  "$doc_out" == *"pam_gnome_keyring.so"* ||
  "$doc_out" != *"Doctor: PASS (0 issue(s), 1 warning(s))"* ]]; then
  doctor_ok=0
  doctor_report+=" pam-pwless-kwallet rc=$doc_rc out=[$doc_out];"
fi

# (p) visited-set guard: two-file include cycle with sufficient pam_fprintd.so after the cycle's include warns once
reset_doctor_gnome_fixture
printf '#%%PAM-1.0\nauth include login\nauth sufficient pam_fprintd.so\n' >"$doctor_etc/pam.d/system-local-login"
doc_rc=0
doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 0 || -e "$doctor_dir/sudo.log" ||
  "$doc_out" != *"PAM password-less login: WARN ($doctor_etc/pam.d/system-local-login: pam_fprintd.so can finish TTY1 login without the password pam_gnome_keyring.so needs;"* ||
  "${doc_out#*"PAM password-less login:"}" == *"PAM password-less login:"* ||
  "$doc_out" != *"Doctor: PASS (0 issue(s), 1 warning(s))"* ]]; then
  doctor_ok=0
  doctor_report+=" pam-pwless-visited-cycle rc=$doc_rc out=[$doc_out];"
fi

if [[ $EUID -ne 0 ]]; then
  reset_doctor_gnome_fixture
  mkdir -p "$doctor_etc/priv_pamd"
  mv "$doctor_etc/pam.d/login" "$doctor_etc/priv_pamd/login"
  ln -s "$doctor_etc/priv_pamd/login" "$doctor_etc/pam.d/login"
  chmod 000 "$doctor_etc/priv_pamd"
  doc_rc=0
  doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
  chmod 755 "$doctor_etc/priv_pamd"
  if [[ $doc_rc -ne 0 || "$doc_out" != *"PAM login: WARN ($doctor_etc/pam.d/login: unknown (needs root)"* ||
    "$doc_out" == *"ignores symlinks"* || "$doc_out" == *"Permission denied"* ]]; then
    doctor_ok=0
    doctor_report+=" sym-login-priv-dir rc=$doc_rc out=[$doc_out];"
  fi
fi

reset_doctor_gnome_fixture
rm -f "$doctor_etc/pam.d/login"
ln -s "$doctor_etc/missing_login_target" "$doctor_etc/pam.d/login"
doc_rc=0
doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 1 || "$doc_out" != *"PAM login: FAIL"* || "$doc_out" != *"broken symlink"* ||
  "$doc_out" != *"remove or fix it so $doctor_etc/pam.d/login is a regular file again (reinstall util-linux"* ||
  "$doc_out" == *"pambase"* ]]; then
  doctor_ok=0
  doctor_report+=" sym-login-broken rc=$doc_rc out=[$doc_out];"
fi

# A missing login file points at its owner, util-linux (pambase ships only the system-* files).
reset_doctor_gnome_fixture
rm -f "$doctor_etc/pam.d/login"
doc_rc=0
doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 1 ||
  "$doc_out" != *"PAM login: FAIL ($doctor_etc/pam.d/login is missing — reinstall util-linux (sudo pacman -S util-linux) or restore $doctor_etc/pam.d/login.lightxdm.bak, then re-run "* ||
  "$doc_out" == *"pambase"* ]]; then
  doctor_ok=0
  doctor_report+=" login-missing rc=$doc_rc out=[$doc_out];"
fi

reset_doctor_gnome_fixture
rm -f "$doctor_etc/pam.d/login"
mkdir -p "$doctor_etc/login_is_dir"
ln -s "$doctor_etc/login_is_dir" "$doctor_etc/pam.d/login"
doc_rc=0
doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 1 || "$doc_out" != *"PAM login: FAIL"* || "$doc_out" != *"not a regular file"* ]]; then
  doctor_ok=0
  doctor_report+=" sym-login-dir-target rc=$doc_rc out=[$doc_out];"
fi

reset_doctor_gnome_fixture
rm -rf "$doctor_etc/pam.d"
ln -s "$doctor_etc/missing_pamd_dir" "$doctor_etc/pam.d"
doc_rc=0
doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 1 || "$doc_out" != *"PAM login: FAIL"* || "$doc_out" != *"broken symlink"* ]]; then
  doctor_ok=0
  doctor_report+=" sym-pamd-broken rc=$doc_rc out=[$doc_out];"
fi

# Combining --doctor with other options exits 1 (except --json)
for combo in "--doctor --dry-run" "--status --doctor" "--doctor --preflight" "--doctor --json --dry-run" "--doctor --json --de i3" "--doctor --preflight --json"; do
  doc_rc=0
  read -r -a combo_args <<<"$combo"
  run_doctor_cmd "${combo_args[@]}" >/dev/null 2>&1 || doc_rc=$?
  if [[ $doc_rc -ne 1 ]]; then
    doctor_ok=0
    doctor_report+=" combo($combo) rc=$doc_rc;"
  fi
done

# --doctor --json and --json --doctor emit valid structured JSON across pass, warn, fail, and special HOME paths
reset_doctor_gnome_fixture
for doc_js_args in "--doctor --json" "--json --doctor"; do
  read -r -a doc_js_argv <<<"$doc_js_args"
  doc_rc=0
  doc_js_pass="$(run_doctor_cmd "${doc_js_argv[@]}" 2>"$doctor_dir/doc_js_pass.err")" || doc_rc=$?
  if [[ $doc_rc -ne 0 || -s "$doctor_dir/doc_js_pass.err" ]] ||
    ! JSON_OUT="$doc_js_pass" PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
d = json.loads(os.environ["JSON_OUT"])
assert d["mode"] == "doctor"
assert d["healthy"] is True and d["status"] == "pass"
assert d["issues"] == 0 and d["warnings"] == 0
assert d["de"] == "gnome"
assert d["summary"] == "Doctor: PASS"
checks = {c["name"]: c for c in d["checks"]}
assert len(checks) == len(d["checks"])
assert checks["Install choices"]["status"] == "ok" and checks["Install choices"]["detail"] == "de=gnome, --no-packages"
assert checks["PAM keyring"]["status"] == "ok"
assert checks["Autologin"]["status"] == "ok" and checks["Autologin"]["detail"] == "disabled"
PY
  then
    doctor_ok=0
    doctor_report+=" doc-json-pass($doc_js_args) rc=$doc_rc err=$(cat "$doctor_dir/doc_js_pass.err") out=[$doc_js_pass];"
  fi
done

# Warning-only state (status=warn, healthy=true, rc=0)
: >"$doctor_home/.bash_profile.lightxdm-new"
doc_rc=0
doc_js_warn="$(run_doctor_cmd --doctor --json 2>"$doctor_dir/doc_js_warn.err")" || doc_rc=$?
if [[ $doc_rc -ne 0 || -s "$doctor_dir/doc_js_warn.err" ]] ||
  ! JSON_OUT="$doc_js_warn" PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
d = json.loads(os.environ["JSON_OUT"])
assert d["healthy"] is True and d["status"] == "warn"
assert d["issues"] == 0 and d["warnings"] == 1
assert any(c["name"] == "Pending dotfile updates" and c["status"] == "warn" for c in d["checks"])
PY
then
  doctor_ok=0
  doctor_report+=" doc-json-warn rc=$doc_rc err=$(cat "$doctor_dir/doc_js_warn.err") out=[$doc_js_warn];"
fi
rm -f "$doctor_home/.bash_profile.lightxdm-new"

# A session wrapper, autostart-delay, or crash-window file the login hooks ignore gets one warn row with its remedy
# (text and JSON); a usable, absent or valid one adds none, and the run still passes either way.
doc_hook_wrapper="$doctor_home/.config/lightxdm/session-wrapper"
doc_hook_delay="$doctor_home/.config/lightxdm/autostart-delay"
doc_hook_window="$doctor_home/.config/lightxdm/crash-window"
doc_hook_target="$doctor_dir/hook_target"
printf -v doc_hook_wrapper_q '%q' "$doc_hook_wrapper"
printf -v doc_hook_delay_q '%q' "$doc_hook_delay"
printf -v doc_hook_window_q '%q' "$doc_hook_window"
doc_hook_wrapper_head="$doc_hook_wrapper is not a regular executable file you own, so the login hooks skip it — "
doc_hook_delay_head="$doc_hook_delay is ignored: its first line must be a whole number of seconds from 1 to 30 — "
doc_hook_window_head="$doc_hook_window is ignored (using 30s): its first line must be a whole number of seconds from 30 to 300 — "
for doc_hook_case in wrapper-0644 wrapper-symlink wrapper-dir delay-0 delay-31 delay-unreadable delay-symlink delay-dir window-29 window-301 window-unreadable window-symlink window-dir wrapper-usable delay-valid window-valid absent; do
  rm -rf "$doc_hook_wrapper" "$doc_hook_delay" "$doc_hook_window" "$doc_hook_target"
  doc_hook_name="" doc_hook_detail=""
  case "$doc_hook_case" in
    wrapper-0644)
      printf '#!/bin/sh\nexec "$@"\n' >"$doc_hook_wrapper"
      chmod 644 "$doc_hook_wrapper"
      doc_hook_name="Session wrapper" doc_hook_detail="${doc_hook_wrapper_head}fix with: chmod u+x -- $doc_hook_wrapper_q"
      ;;
    wrapper-symlink)
      printf '#!/bin/sh\nexec "$@"\n' >"$doc_hook_target"
      chmod 755 "$doc_hook_target"
      ln -s "$doc_hook_target" "$doc_hook_wrapper"
      doc_hook_name="Session wrapper" doc_hook_detail="${doc_hook_wrapper_head}replace the link with the file it points to"
      ;;
    wrapper-dir)
      mkdir "$doc_hook_wrapper"
      doc_hook_name="Session wrapper" doc_hook_detail="${doc_hook_wrapper_head}move it aside: mv -T --backup=numbered -- $doc_hook_wrapper_q $doc_hook_wrapper_q.off"
      ;;
    delay-0 | delay-31)
      printf '%s\n' "${doc_hook_case#delay-}" >"$doc_hook_delay"
      doc_hook_name="Auto-start delay" doc_hook_detail="${doc_hook_delay_head}fix with: $CMD_INSTALL --autostart-delay 5 (or --autostart-delay off)"
      ;;
    delay-unreadable)
      [[ $EUID -ne 0 ]] || continue
      printf '5\n' >"$doc_hook_delay"
      chmod 000 "$doc_hook_delay"
      doc_hook_name="Auto-start delay" doc_hook_detail="${doc_hook_delay_head}fix with: chmod u+r -- $doc_hook_delay_q"
      ;;
    delay-symlink)
      printf '5\n' >"$doc_hook_target"
      ln -s "$doc_hook_target" "$doc_hook_delay"
      doc_hook_name="Auto-start delay" doc_hook_detail="${doc_hook_delay_head}replace the link: $CMD_INSTALL --autostart-delay off, then $CMD_INSTALL --autostart-delay 5"
      ;;
    delay-dir)
      mkdir "$doc_hook_delay"
      doc_hook_name="Auto-start delay" doc_hook_detail="${doc_hook_delay_head}move it aside: mv -T --backup=numbered -- $doc_hook_delay_q $doc_hook_delay_q.off"
      ;;
    window-29 | window-301)
      printf '%s\n' "${doc_hook_case#window-}" >"$doc_hook_window"
      doc_hook_name="Crash window" doc_hook_detail="${doc_hook_window_head}fix with: $CMD_INSTALL --crash-window 60 (or --crash-window default)"
      ;;
    window-unreadable)
      [[ $EUID -ne 0 ]] || continue
      printf '60\n' >"$doc_hook_window"
      chmod 000 "$doc_hook_window"
      doc_hook_name="Crash window" doc_hook_detail="${doc_hook_window_head}fix with: chmod u+r -- $doc_hook_window_q"
      ;;
    window-symlink)
      printf '60\n' >"$doc_hook_target"
      ln -s "$doc_hook_target" "$doc_hook_window"
      doc_hook_name="Crash window" doc_hook_detail="${doc_hook_window_head}replace the link: $CMD_INSTALL --crash-window default, then $CMD_INSTALL --crash-window 60"
      ;;
    window-dir)
      mkdir "$doc_hook_window"
      doc_hook_name="Crash window" doc_hook_detail="${doc_hook_window_head}move it aside: mv -T --backup=numbered -- $doc_hook_window_q $doc_hook_window_q.off"
      ;;
    wrapper-usable)
      printf '#!/bin/sh\nexec "$@"\n' >"$doc_hook_wrapper"
      chmod 755 "$doc_hook_wrapper"
      ;;
    delay-valid) printf '30\n' >"$doc_hook_delay" ;;
    window-valid) printf '60\n' >"$doc_hook_window" ;;
  esac
  doc_rc=0
  doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
  if [[ -n "$doc_hook_name" ]]; then
    doc_hook_ok=0
    [[ $doc_rc -eq 0 && "$doc_out" == *$'\n'"$doc_hook_name: WARN ($doc_hook_detail)"$'\n'* &&
      "$doc_out" == *"Doctor: PASS (0 issue(s), 1 warning(s))"* ]] && doc_hook_ok=1
  else
    doc_hook_ok=0
    [[ $doc_rc -eq 0 && "$doc_out" != *"Session wrapper"* && "$doc_out" != *"Auto-start delay"* &&
      "$doc_out" != *"Crash window"* && "$doc_out" == *"Doctor: PASS"* && "$doc_out" != *"warning(s)"* ]] && doc_hook_ok=1
  fi
  if [[ $doc_hook_ok -ne 1 ]]; then
    doctor_ok=0
    doctor_report+=" login-hook-ignored-text($doc_hook_case) rc=$doc_rc out=[$doc_out];"
  fi
  doc_rc=0
  doc_js_hook="$(run_doctor_cmd --doctor --json 2>"$doctor_dir/doc_js_hook.err")" || doc_rc=$?
  [[ "$doc_hook_case" != delay-unreadable ]] || chmod 644 "$doc_hook_delay"
  [[ "$doc_hook_case" != window-unreadable ]] || chmod 644 "$doc_hook_window"
  if [[ $doc_rc -ne 0 || -s "$doctor_dir/doc_js_hook.err" ]] ||
    ! JSON_OUT="$doc_js_hook" WANT_NAME="$doc_hook_name" WANT_DETAIL="$doc_hook_detail" PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
d = json.loads(os.environ["JSON_OUT"])
name, detail = os.environ["WANT_NAME"], os.environ["WANT_DETAIL"]
rows = [c for c in d["checks"] if c["name"] in ("Session wrapper", "Auto-start delay", "Crash window")]
assert d["healthy"] is True and d["issues"] == 0, d
if name:
    assert rows == [{"name": name, "status": "warn", "detail": detail}], rows
    assert d["status"] == "warn" and d["warnings"] == 1, d
else:
    assert rows == [], rows
    assert d["status"] == "pass" and d["warnings"] == 0, d
PY
  then
    doctor_ok=0
    doctor_report+=" login-hook-ignored-json($doc_hook_case) rc=$doc_rc err=$(cat "$doctor_dir/doc_js_hook.err") out=[$doc_js_hook];"
  fi
done
rm -rf "$doc_hook_wrapper" "$doc_hook_delay" "$doc_hook_window" "$doc_hook_target" "$doctor_dir/doc_js_hook.err"

# --doctor uses ~/.config/lightxdm/crash-window in its Auto-start status recent-launch count and message.
doc_cw_attempts="$doctor_state/lightxdm/startx-attempts"
printf -v doc_cw_now '%(%s)T' -1
printf '%s\n%s\n' "$((doc_cw_now - 45))" "$((doc_cw_now - 40))" >"$doc_cw_attempts"
doc_rc=0
doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 0 || "$doc_out" != *$'\n'"Auto-start status: ok (not paused)"$'\n'* || "$doc_out" == *"warning(s)"* ]]; then
  doctor_ok=0
  doctor_report+=" crash-window-absent-attempts rc=$doc_rc out=[$doc_out];"
fi
printf '60\n' >"$doc_hook_window"
doc_rc=0
doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
doc_js_cw="$(run_doctor_cmd --doctor --json 2>"$doctor_dir/doc_js_cw.err")" || doc_rc=$?
if [[ $doc_rc -ne 0 || -s "$doctor_dir/doc_js_cw.err" ||
  "$doc_out" != *$'\n'"Auto-start status: WARN (2 launch attempt(s) in last 60s — "* ||
  "$doc_out" != *"Doctor: PASS (0 issue(s), 1 warning(s))"* ]] ||
  ! JSON_OUT="$doc_js_cw" PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
d = json.loads(os.environ["JSON_OUT"])
rows = [c for c in d["checks"] if c["name"] == "Auto-start status"]
assert len(rows) == 1 and rows[0]["status"] == "warn" and rows[0]["detail"].startswith("2 launch attempt(s) in last 60s — "), rows
assert d["warnings"] == 1 and d["issues"] == 0, d
PY
then
  doctor_ok=0
  doctor_report+=" crash-window-60-attempts rc=$doc_rc err=$(cat "$doctor_dir/doc_js_cw.err") out=[$doc_out] json=[$doc_js_cw];"
fi
rm -f "$doc_cw_attempts" "$doc_hook_window" "$doctor_dir/doc_js_cw.err"

# Failing state with tricky quotes/backslash/UTF-8 HOME path, pause marker, and masked getty
tricky_doc_home="$doctor_dir/home_\"q\"\\türü"
mkdir -p "$tricky_doc_home/.config/lightxdm" "$tricky_doc_home/.local/state/lightxdm"
printf 'de=gnome\nno_packages=1\n' >"$tricky_doc_home/.local/state/lightxdm/install-choices"
cp "$REPO_ROOT/dotfiles/.bash_profile" "$tricky_doc_home/.bash_profile"
cp "$REPO_ROOT/dotfiles/.wayland-session-gnome" "$tricky_doc_home/.wayland-session"
chmod 755 "$tricky_doc_home/.wayland-session"
: >"$tricky_doc_home/.config/lightxdm/no-autostart"
doc_rc=0
doc_js_fail="$(
  env -u SUDO_USER -u DISPLAY -u WAYLAND_DISPLAY \
    HOME="$tricky_doc_home" \
    USER="testuser" \
    XDG_STATE_HOME="$tricky_doc_home/.local/state" \
    SESSION_ROOT="$doctor_root" \
    LOGIN_FILE="$doctor_etc/pam.d/login" \
    GNOME_SESSION_TYPE_DEST="$doctor_etc/lightxdm/gnome-session-type.conf" \
    PAM_KEYRING_STATE="$doctor_etc/lightxdm/pam-keyring" \
    PAM_LOGIN_BASE_STATE="$doctor_etc/lightxdm/pam-login-base" \
    DM_STATE_FILE="$doctor_etc/lightxdm/disabled-display-managers" \
    DISPLAY_MANAGER_LINK="$doctor_etc/systemd/system/display-manager.service" \
    AUTOLOGIN_DROPIN_DIR="$doctor_etc/getty@tty1.service.d" \
    DOCTOR_SUDO_LOG="$doctor_dir/sudo.log" \
    FAKE_GETTY_STATE=masked \
    PATH="$doctor_bin:/usr/bin:/bin" \
    bash "$REPO_ROOT/install.sh" --doctor --json 2>"$doctor_dir/doc_js_fail.err"
)" || doc_rc=$?
if [[ $doc_rc -ne 1 || -s "$doctor_dir/doc_js_fail.err" ]] ||
  ! JSON_OUT="$doc_js_fail" PYTHONDONTWRITEBYTECODE=1 python3 -B - "$tricky_doc_home" <<'PY'
import json, os, sys
tricky_home = sys.argv[1]
d = json.loads(os.environ["JSON_OUT"])
assert d["healthy"] is False and d["status"] == "fail"
assert d["issues"] >= 2
checks = {c["name"]: c for c in d["checks"]}
assert len(checks) == len(d["checks"])
assert tricky_home in checks["Session launcher"]["detail"]
assert checks["Auto-start pause"]["status"] == "fail"
assert checks["getty@tty1.service"]["status"] == "fail"
PY
then
  doctor_ok=0
  doctor_report+=" doc-json-fail rc=$doc_rc err=$(cat "$doctor_dir/doc_js_fail.err") out=[$doc_js_fail];"
fi

# Dual missing PAM keyring modules must emit a single unique "PAM keyring module" check in --doctor --json
reset_doctor_gnome_fixture
cat >>"$doctor_etc/pam.d/login" <<'EOF'
auth       optional   pam_kwallet5.so
session    optional   pam_kwallet5.so auto_start
EOF
rm -f "$doctor_root/usr/lib/security/pam_gnome_keyring.so" "$doctor_root/usr/lib/security/pam_kwallet5.so"
doc_rc=0
doc_js_mods="$(run_doctor_cmd --doctor --json 2>"$doctor_dir/doc_js_mods.err")" || doc_rc=$?
if [[ $doc_rc -ne 1 || -s "$doctor_dir/doc_js_mods.err" ]] ||
  ! JSON_OUT="$doc_js_mods" PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
d = json.loads(os.environ["JSON_OUT"])
names = [c["name"] for c in d["checks"]]
assert len(names) == len(set(names)), names
checks = {c["name"]: c for c in d["checks"]}
mod = checks["PAM keyring module"]
assert mod["status"] == "fail"
assert "pam_gnome_keyring.so" in mod["detail"] and "pam_kwallet5.so" in mod["detail"]
assert d["issues"] == sum(1 for c in d["checks"] if c["status"] == "fail")
PY
then
  doctor_ok=0
  doctor_report+=" doc-json-dual-mod rc=$doc_rc err=$(cat "$doctor_dir/doc_js_mods.err") out=[$doc_js_mods];"
fi

# Shell-hook parity (managed current vs outdated vs malformed vs symlink) + helper dotfiles / PAM backup / dotfile record
reset_doctor_gnome_fixture
{
  printf '# >>> lightXDM TTY1 auto-start >>>\n'
  bash "$REPO_ROOT/install.sh" --shell-snippet zsh
  printf '# <<< lightXDM TTY1 auto-start <<<\n'
} >"$doctor_home/.zprofile"
doc_rc=0
doc_out="$(FAKE_SHELL=/usr/bin/zsh run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 0 || "$doc_out" != *"Doctor: PASS"* || "$doc_out" == *"warning(s)"* || "$doc_out" == *"WARN"* ]]; then
  doctor_ok=0
  doctor_report+=" doc-managed-current-zsh rc=$doc_rc out=[$doc_out];"
fi

cat >"$doctor_home/.zprofile" <<'EOF'
# >>> lightXDM TTY1 auto-start >>>
exec startx
# <<< lightXDM TTY1 auto-start <<<
EOF
doc_rc=0
doc_js_stale="$(FAKE_SHELL=/usr/bin/zsh run_doctor_cmd --doctor --json 2>"$doctor_dir/doc_js_stale.err")" || doc_rc=$?
if [[ $doc_rc -ne 0 || -s "$doctor_dir/doc_js_stale.err" ]] ||
  ! JSON_OUT="$doc_js_stale" PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
d = json.loads(os.environ["JSON_OUT"])
names = [c["name"] for c in d["checks"]]
assert len(names) == len(set(names)), names
checks = {c["name"]: c for c in d["checks"]}
assert d["warnings"] == 1 and d["issues"] == 0, d
assert checks["Login shell auto-start"]["status"] == "warn", checks
assert "outdated" in checks["Login shell auto-start"]["detail"], checks
assert "--fix (or: " in checks["Login shell auto-start"]["detail"], checks
PY
then
  doctor_ok=0
  doctor_report+=" doc-managed-stale-zsh rc=$doc_rc err=$(cat "$doctor_dir/doc_js_stale.err") out=[$doc_js_stale];"
fi

cat >"$doctor_home/.zprofile" <<'EOF'
# >>> lightXDM TTY1 auto-start >>>
exec startx
EOF
doc_rc=0
doc_out="$(FAKE_SHELL=/usr/bin/zsh run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 1 || "$doc_out" != *"Login shell auto-start: FAIL"* || "$doc_out" != *"incomplete or malformed"* ]]; then
  doctor_ok=0
  doctor_report+=" doc-malformed-zsh rc=$doc_rc out=[$doc_out];"
fi

rm -f "$doctor_home/.zprofile"
printf 'exec startx\n' >"$doctor_dir/zprofile_sym_target"
ln -s "$doctor_dir/zprofile_sym_target" "$doctor_home/.zprofile"
doc_rc=0
doc_out="$(FAKE_SHELL=/usr/bin/zsh run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 1 || "$doc_out" != *"Login shell auto-start: FAIL"* || "$doc_out" != *"(symlink)"* ]]; then
  doctor_ok=0
  doctor_report+=" doc-symlink-zsh rc=$doc_rc out=[$doc_out];"
fi

reset_doctor_gnome_fixture
rm -f "$doctor_home/.bash_profile"
printf 'exec ~/.wayland-session\n' >"$doctor_dir/bp_sym_target"
ln -s "$doctor_dir/bp_sym_target" "$doctor_home/.bash_profile"
doc_rc=0
doc_out="$(FAKE_SHELL=/usr/bin/bash run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 1 || "$doc_out" != *"Login shell auto-start: FAIL"* ]]; then
  doctor_ok=0
  doctor_report+=" doc-symlink-bash rc=$doc_rc out=[$doc_out];"
fi

reset_doctor_gnome_fixture
mkdir -p "$doctor_home/.config/autostart"
printf 'kept helper\n' >"$doctor_dir/real_gpg_helper"
rm -f "$doctor_home/.gpg-agent-gnome" "$doctor_home/.config/autostart/lightxdm-gpg-agent-tty.desktop" \
  "$doctor_state/lightxdm/installed-dotfiles" "$doctor_etc/pam.d/login.lightxdm.bak"
ln -s "$doctor_dir/real_gpg_helper" "$doctor_home/.gpg-agent-gnome"
ln -s "$doctor_dir/missing_desktop_entry" "$doctor_home/.config/autostart/lightxdm-gpg-agent-tty.desktop"
ln -s "$doctor_dir/missing_record_file" "$doctor_state/lightxdm/installed-dotfiles"
ln -s "$doctor_etc/real_pam_bak" "$doctor_etc/pam.d/login.lightxdm.bak"
doc_rc=0
doc_js_integrity="$(run_doctor_cmd --doctor --json 2>"$doctor_dir/doc_js_integrity.err")" || doc_rc=$?
if [[ $doc_rc -ne 1 || -s "$doctor_dir/doc_js_integrity.err" ]] ||
  ! JSON_OUT="$doc_js_integrity" PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
d = json.loads(os.environ["JSON_OUT"])
names = [c["name"] for c in d["checks"]]
assert len(names) == len(set(names)), names
checks = {c["name"]: c for c in d["checks"]}
assert checks["Helper dotfiles"]["status"] == "fail", checks
assert "broken symlink" in checks["Helper dotfiles"]["detail"], checks
assert "symlink" in checks["Helper dotfiles"]["detail"], checks
assert checks["Dotfile record"]["status"] == "fail", checks
assert checks["PAM backup"]["status"] == "fail", checks
PY
then
  doctor_ok=0
  doctor_report+=" doc-integrity-fail rc=$doc_rc err=$(cat "$doctor_dir/doc_js_integrity.err") out=[$doc_js_integrity];"
fi

if [[ $EUID -ne 0 ]]; then
  reset_doctor_gnome_fixture
  printf '%s\n' '#%PAM-1.0' >"$doctor_etc/pam.d/login.lightxdm.bak"
  chmod 000 "$doctor_etc/pam.d/login.lightxdm.bak"
  doc_rc=0
  doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
  chmod 644 "$doctor_etc/pam.d/login.lightxdm.bak"
  if [[ $doc_rc -ne 0 || "$doc_out" != *"PAM backup: WARN"* || "$doc_out" != *"unknown (needs root)"* ]]; then
    doctor_ok=0
    doctor_report+=" doc-pam-bak-unreadable rc=$doc_rc out=[$doc_out];"
  fi
fi

reset_doctor_gnome_fixture
rm -f "$doctor_etc/lightxdm/disabled-display-managers" "$doctor_etc/lightxdm/gnome-session-type.conf"
ln -s "$doctor_etc/sym_dm_target" "$doctor_etc/lightxdm/disabled-display-managers"
ln -s "$doctor_etc/sym_gnome_target" "$doctor_etc/lightxdm/gnome-session-type.conf"
doc_rc=0
doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 1 || "$doc_out" != *"Display managers: FAIL"* || "$doc_out" != *"PAM GNOME session type: FAIL"* || "$doc_out" == *"Doctor: PASS"* ]]; then
  doctor_ok=0
  doctor_report+=" doc-dm-gnome-symlink rc=$doc_rc out=[$doc_out];"
fi
mkdir -p "$doctor_etc/real_dm_dir"
printf 'custom.service\n' >"$doctor_etc/real_dm_dir/disabled-display-managers"
printf 'WAYLAND=gnome\n' >"$doctor_etc/real_dm_dir/gnome-session-type.conf"
ln -s "$doctor_etc/real_dm_dir" "$doctor_etc/sym_etc_lightxdm"
doc_rc=0
doc_out="$(
  DOCTOR_DM_STATE_FILE="$doctor_etc/sym_etc_lightxdm/disabled-display-managers" \
    env -u SUDO_USER -u DISPLAY -u WAYLAND_DISPLAY \
    HOME="$doctor_home" USER="testuser" XDG_STATE_HOME="$doctor_state" SESSION_ROOT="$doctor_root" \
    LOGIN_FILE="$doctor_etc/pam.d/login" GNOME_SESSION_TYPE_DEST="$doctor_etc/sym_etc_lightxdm/gnome-session-type.conf" \
    PAM_KEYRING_STATE="$doctor_etc/lightxdm/pam-keyring" PAM_LOGIN_BASE_STATE="$doctor_etc/lightxdm/pam-login-base" \
    DM_STATE_FILE="$doctor_etc/sym_etc_lightxdm/disabled-display-managers" \
    DISPLAY_MANAGER_LINK="$doctor_etc/systemd/system/display-manager.service" \
    AUTOLOGIN_DROPIN_DIR="$doctor_etc/getty@tty1.service.d" DOCTOR_SUDO_LOG="$doctor_dir/sudo.log" \
    PATH="$doctor_bin:/usr/bin:/bin" bash "$REPO_ROOT/install.sh" --doctor 2>&1
)" || doc_rc=$?
if [[ $doc_rc -ne 1 || "$doc_out" != *"Display managers: FAIL"* || "$doc_out" != *"PAM GNOME session type: FAIL"* || "$doc_out" == *"Doctor: PASS"* ]]; then
  doctor_ok=0
  doctor_report+=" doc-dm-gnome-dir-symlink rc=$doc_rc out=[$doc_out];"
fi
rm -rf "$doctor_etc/sym_etc_lightxdm" "$doctor_etc/real_dm_dir"

reset_doctor_gnome_fixture
mkdir -p "$doctor_dir/sym_lxdm_cfg_target"
: >"$doctor_dir/sym_lxdm_cfg_target/no-autostart"
rmdir "$doctor_home/.config/lightxdm"
ln -s "$doctor_dir/sym_lxdm_cfg_target" "$doctor_home/.config/lightxdm"
doc_rc=0
doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
rm -rf "$doctor_home/.config/lightxdm" "$doctor_dir/sym_lxdm_cfg_target"
if [[ $doc_rc -ne 1 || "$doc_out" != *"Auto-start pause: FAIL"* || "$doc_out" == *"Doctor: PASS"* ]]; then
  doctor_ok=0
  doctor_report+=" doc-config-lightxdm-symlink rc=$doc_rc out=[$doc_out];"
fi
if [[ $EUID -ne 0 ]]; then
  # An unsearchable ~/.config/lightxdm or ~/.config, and an unreadable launcher (mode 100 keeps it the active
  # one), get the chmod that fixes them; the home has a space, so the exact pins check the quoting too.
  doc_perm_home="$doctor_dir/home sp"
  for doc_perm_dir in "$doc_perm_home/.config/lightxdm" "$doc_perm_home/.config"; do
    doctor_home="$doc_perm_home" reset_doctor_gnome_fixture
    : >"$doc_perm_home/.config/lightxdm/no-autostart"
    chmod 000 "$doc_perm_dir"
    doc_rc=0
    doc_out="$(doctor_home="$doc_perm_home" run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
    chmod 755 "$doc_perm_dir"
    printf -v doc_perm_want 'Auto-start pause: FAIL (%s is unsearchable — fix with: chmod u+rx -- %q)' "$doc_perm_dir" "$doc_perm_dir"
    if [[ $doc_rc -ne 1 || "$doc_out" != *"$doc_perm_want"* || "$doc_out" == *"Doctor: PASS"* ]]; then
      doctor_ok=0
      doctor_report+=" doc-config-unsearchable [$doc_perm_dir] rc=$doc_rc out=[$doc_out];"
    fi
  done
  doctor_home="$doc_perm_home" reset_doctor_gnome_fixture
  chmod 100 "$doc_perm_home/.wayland-session"
  doc_rc=0
  doc_out="$(doctor_home="$doc_perm_home" run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
  printf -v doc_perm_want 'Session checks: FAIL (%s is not readable — fix with: chmod u+r -- %q)' "$doc_perm_home/.wayland-session" "$doc_perm_home/.wayland-session"
  if [[ $doc_rc -ne 1 || "$doc_out" != *"$doc_perm_want"* ]]; then
    doctor_ok=0
    doctor_report+=" doc-launcher-unreadable rc=$doc_rc out=[$doc_out];"
  fi
  rm -rf "$doc_perm_home"
fi

reset_doctor_gnome_fixture

# With no recorded desktop, a single configured layout is enough to compare with the console.
rm -f "$doctor_state/lightxdm/install-choices"
doctor_km_dir="$doctor_dir/km_fixtures"
mkdir -p "$doctor_km_dir"
printf 'KEYMAP=de\n' >"$doctor_km_dir/vconsole_de.conf"
printf 'KEYMAP=tr\n' >"$doctor_km_dir/vconsole_tr.conf"
printf 'KEYMAP=trq\n' >"$doctor_km_dir/vconsole_trq.conf"
printf 'KEYMAP=uk\n' >"$doctor_km_dir/vconsole_uk.conf"
: >"$doctor_km_dir/vconsole_empty.conf"
printf 'Section "InputClass"\n  Option "XkbLayout" "tr"\nEndSection\n' >"$doctor_km_dir/x11_tr.conf"
printf 'Section "InputClass"\n  Option "XkbLayout" "gb"\nEndSection\n' >"$doctor_km_dir/x11_gb.conf"

doc_rc=0
doc_out="$(DOCTOR_VCONSOLE_CONF="$doctor_km_dir/vconsole_de.conf" DOCTOR_X11_KEYBOARD_CONF="$doctor_km_dir/x11_tr.conf" run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 0 || "$doc_out" != *"Console keymap: WARN"* ||
  "$doc_out" != *"console keymap 'de' differs from desktop layout 'tr' — fix with: sudo localectl --no-convert set-keymap tr"* ||
  "$doc_out" != *"Doctor: PASS (0 issue(s), 1 warning(s))"* ]]; then
  doctor_ok=0
  doctor_report+=" doc-keymap-diff rc=$doc_rc out=[$doc_out];"
fi

doc_rc=0
doc_out="$(DOCTOR_VCONSOLE_CONF="$doctor_km_dir/vconsole_de.conf" DOCTOR_X11_KEYBOARD_CONF="$doctor_km_dir/x11_gb.conf" run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 0 || "$doc_out" != *"Console keymap: WARN"* ||
  "$doc_out" != *"console keymap 'de' differs from desktop layout 'gb' — fix with: sudo localectl --no-convert set-keymap uk"* ||
  "$doc_out" != *"Doctor: PASS (0 issue(s), 1 warning(s))"* ]]; then
  doctor_ok=0
  doctor_report+=" doc-keymap-diff-map-suggest rc=$doc_rc out=[$doc_out];"
fi

doc_rc=0
doc_km_js="$(DOCTOR_VCONSOLE_CONF="$doctor_km_dir/vconsole_empty.conf" DOCTOR_X11_KEYBOARD_CONF="$doctor_km_dir/x11_tr.conf" run_doctor_cmd --doctor --json 2>"$doctor_dir/doc_km_js.err")" || doc_rc=$?
if [[ $doc_rc -ne 0 || -s "$doctor_dir/doc_km_js.err" ]] ||
  ! JSON_OUT="$doc_km_js" PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
d = json.loads(os.environ["JSON_OUT"])
assert d["mode"] == "doctor"
assert d["healthy"] is True
assert d["status"] == "warn"
assert d["issues"] == 0
assert d["warnings"] == 1
checks = {c["name"]: c for c in d["checks"]}
assert checks["Console keymap"]["status"] == "warn"
assert "console keymap 'us' differs from desktop layout 'tr' — fix with: sudo localectl --no-convert set-keymap tr" in checks["Console keymap"]["detail"]
PY
then
  doctor_ok=0
  doctor_report+=" doc-keymap-diff-js rc=$doc_rc err=$(cat "$doctor_dir/doc_km_js.err") out=[$doc_km_js];"
fi

for doc_km_pair in \
  "$doctor_km_dir/vconsole_tr.conf:$doctor_km_dir/x11_tr.conf" \
  "$doctor_km_dir/vconsole_trq.conf:$doctor_km_dir/x11_tr.conf" \
  "$doctor_km_dir/vconsole_uk.conf:$doctor_km_dir/x11_gb.conf"; do
  doc_rc=0
  doc_out="$(DOCTOR_VCONSOLE_CONF="${doc_km_pair%%:*}" DOCTOR_X11_KEYBOARD_CONF="${doc_km_pair#*:}" run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
  if [[ $doc_rc -ne 0 || "$doc_out" == *"Console keymap"* || "$doc_out" != *"Doctor: PASS"* || "$doc_out" == *"warning(s)"* ]]; then
    doctor_ok=0
    doctor_report+=" doc-keymap-match($doc_km_pair) rc=$doc_rc out=[$doc_out];"
  fi
done

doc_rc=0
doc_km_match_js="$(DOCTOR_VCONSOLE_CONF="$doctor_km_dir/vconsole_tr.conf" DOCTOR_X11_KEYBOARD_CONF="$doctor_km_dir/x11_tr.conf" run_doctor_cmd --doctor --json 2>"$doctor_dir/doc_km_match_js.err")" || doc_rc=$?
if [[ $doc_rc -ne 0 || -s "$doctor_dir/doc_km_match_js.err" ]] ||
  ! JSON_OUT="$doc_km_match_js" PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
d = json.loads(os.environ["JSON_OUT"])
assert d["mode"] == "doctor"
assert d["healthy"] is True
assert d["status"] == "pass"
assert d["issues"] == 0
assert d["warnings"] == 0
checks = {c["name"]: c for c in d["checks"]}
assert "Console keymap" not in checks
PY
then
  doctor_ok=0
  doctor_report+=" doc-keymap-match-js rc=$doc_rc err=$(cat "$doctor_dir/doc_km_match_js.err") out=[$doc_km_match_js];"
fi

cat >"$doctor_km_dir/kxkb_de.conf" <<'EOF'
[Layout]
LayoutList=de
EOF
cat >"$doctor_km_dir/kxkb_tr.conf" <<'EOF'
[Layout]
LayoutList=tr,us
EOF
cat >"$doctor_km_dir/kxkb_use_false.conf" <<'EOF'
[Layout]
LayoutList=de
Use=false
EOF

doc_rc=0
doc_out="$(DOCTOR_VCONSOLE_CONF="$doctor_km_dir/vconsole_empty.conf" DOCTOR_KXKB_CONF="$doctor_km_dir/kxkb_de.conf" run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 0 || "$doc_out" != *"Console keymap: WARN"* ||
  "$doc_out" != *"console keymap 'us' differs from desktop layout 'de' — fix with: sudo localectl --no-convert set-keymap de"* ||
  "$doc_out" != *"Doctor: PASS (0 issue(s), 1 warning(s))"* ]]; then
  doctor_ok=0
  doctor_report+=" doc-keymap-kxkb-de rc=$doc_rc out=[$doc_out];"
fi

doc_rc=0
doc_out="$(DOCTOR_VCONSOLE_CONF="$doctor_km_dir/vconsole_trq.conf" DOCTOR_KXKB_CONF="$doctor_km_dir/kxkb_tr.conf" run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 0 || "$doc_out" == *"Console keymap"* || "$doc_out" != *"Doctor: PASS"* || "$doc_out" == *"warning(s)"* ]]; then
  doctor_ok=0
  doctor_report+=" doc-keymap-kxkb-trq rc=$doc_rc out=[$doc_out];"
fi

doc_rc=0
doc_out="$(DOCTOR_VCONSOLE_CONF="$doctor_km_dir/vconsole_empty.conf" DOCTOR_KXKB_CONF="$doctor_km_dir/kxkb_use_false.conf" run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 0 || "$doc_out" == *"Console keymap"* || "$doc_out" != *"Doctor: PASS"* || "$doc_out" == *"warning(s)"* ]]; then
  doctor_ok=0
  doctor_report+=" doc-keymap-kxkb-use-false rc=$doc_rc out=[$doc_out];"
fi

reset_doctor_gnome_fixture
: >"$gsettings_stub_log"
doc_rc=0
doc_out="$(DOCTOR_X11_KEYBOARD_CONF="$doctor_km_dir/x11_tr.conf" GSETTINGS_BIN="$TMP_DIR/gsettings_stub_de" run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 0 || "$doc_out" != *"Console keymap: WARN"* ||
  "$doc_out" != *"console keymap 'us' differs from desktop layout 'de' — fix with: sudo localectl --no-convert set-keymap de"* ||
  "$doc_out" != *"Doctor: PASS (0 issue(s), 1 warning(s))"* ||
  "$(cat "$gsettings_stub_log")" != "get org.gnome.desktop.input-sources sources" ]]; then
  doctor_ok=0
  doctor_report+=" doc-keymap-gs-de rc=$doc_rc log=[$(cat "$gsettings_stub_log")] out=[$doc_out];"
fi

: >"$gsettings_stub_log"
doc_rc=0
doc_out="$(GSETTINGS_BIN="$TMP_DIR/gsettings_stub_us" run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 0 || "$doc_out" == *"Console keymap"* || "$doc_out" != *"Doctor: PASS"* || "$doc_out" == *"warning(s)"* ||
  "$(cat "$gsettings_stub_log")" != "get org.gnome.desktop.input-sources sources" ]]; then
  doctor_ok=0
  doctor_report+=" doc-keymap-gs-us rc=$doc_rc log=[$(cat "$gsettings_stub_log")] out=[$doc_out];"
fi

: >"$gsettings_stub_log"
doc_rc=0
doc_out="$(GSETTINGS_BIN="$TMP_DIR/gsettings_stub_empty" run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 0 || "$doc_out" == *"Console keymap"* || "$doc_out" != *"Doctor: PASS"* || "$doc_out" == *"warning(s)"* ||
  "$(cat "$gsettings_stub_log")" != "get org.gnome.desktop.input-sources sources" ]]; then
  doctor_ok=0
  doctor_report+=" doc-keymap-gs-empty rc=$doc_rc log=[$(cat "$gsettings_stub_log")] out=[$doc_out];"
fi

: >"$gsettings_stub_log"
doc_rc=0
doc_out="$(GSETTINGS_BIN="$TMP_DIR/gsettings_stub_ibus_fr" run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 0 || "$doc_out" != *"Console keymap: WARN"* ||
  "$doc_out" != *"console keymap 'us' differs from desktop layout 'fr' — fix with: sudo localectl --no-convert set-keymap fr"* ||
  "$doc_out" != *"Doctor: PASS (0 issue(s), 1 warning(s))"* ||
  "$(cat "$gsettings_stub_log")" != "get org.gnome.desktop.input-sources sources" ]]; then
  doctor_ok=0
  doctor_report+=" doc-keymap-gs-fr rc=$doc_rc log=[$(cat "$gsettings_stub_log")] out=[$doc_out];"
fi

rm -f "$doctor_state/lightxdm/install-choices"
gs_all_queries=$'get org.gnome.desktop.input-sources sources\nget org.cinnamon.desktop.input-sources sources\nget org.mate.peripherals-keyboard-xkb.kbd layouts'
: >"$gsettings_stub_log"
doc_rc=0
doc_out="$(GSETTINGS_BIN="$TMP_DIR/gsettings_stub_cinnamon_de" run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 0 || "$doc_out" != *"Console keymap: WARN"* ||
  "$doc_out" != *"console keymap 'us' differs from desktop layout 'de' — fix with: sudo localectl --no-convert set-keymap de"* ||
  "$doc_out" != *"Doctor: PASS (0 issue(s), 1 warning(s))"* ||
  "$(cat "$gsettings_stub_log")" != "$gs_all_queries" ]]; then
  doctor_ok=0
  doctor_report+=" doc-keymap-gs-cinn-de rc=$doc_rc log=[$(cat "$gsettings_stub_log")] out=[$doc_out];"
fi

: >"$gsettings_stub_log"
doc_rc=0
doc_out="$(GSETTINGS_BIN="$TMP_DIR/gsettings_stub_cinnamon_us" run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 0 || "$doc_out" == *"Console keymap"* || "$doc_out" != *"Doctor: PASS"* || "$doc_out" == *"warning(s)"* ||
  "$(cat "$gsettings_stub_log")" != "$gs_all_queries" ]]; then
  doctor_ok=0
  doctor_report+=" doc-keymap-gs-cinn-us rc=$doc_rc log=[$(cat "$gsettings_stub_log")] out=[$doc_out];"
fi

: >"$gsettings_stub_log"
doc_rc=0
doc_out="$(GSETTINGS_BIN="$TMP_DIR/gsettings_stub_mate_de" run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 0 || "$doc_out" != *"Console keymap: WARN"* ||
  "$doc_out" != *"console keymap 'us' differs from desktop layout 'de' — fix with: sudo localectl --no-convert set-keymap de"* ||
  "$doc_out" != *"Doctor: PASS (0 issue(s), 1 warning(s))"* ||
  "$(cat "$gsettings_stub_log")" != "$gs_all_queries" ]]; then
  doctor_ok=0
  doctor_report+=" doc-keymap-gs-mate-de rc=$doc_rc log=[$(cat "$gsettings_stub_log")] out=[$doc_out];"
fi

: >"$gsettings_stub_log"
doc_rc=0
doc_out="$(GSETTINGS_BIN="$TMP_DIR/gsettings_stub_mate_us" run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 0 || "$doc_out" == *"Console keymap"* || "$doc_out" != *"Doctor: PASS"* || "$doc_out" == *"warning(s)"* ||
  "$(cat "$gsettings_stub_log")" != "$gs_all_queries" ]]; then
  doctor_ok=0
  doctor_report+=" doc-keymap-gs-mate-us rc=$doc_rc log=[$(cat "$gsettings_stub_log")] out=[$doc_out];"
fi

: >"$gsettings_stub_log"
doc_rc=0
doc_out="$(GSETTINGS_BIN="$TMP_DIR/gsettings_stub_mate_empty" run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 0 || "$doc_out" == *"Console keymap"* || "$doc_out" != *"Doctor: PASS"* || "$doc_out" == *"warning(s)"* ||
  "$(cat "$gsettings_stub_log")" != "$gs_all_queries" ]]; then
  doctor_ok=0
  doctor_report+=" doc-keymap-gs-mate-empty rc=$doc_rc log=[$(cat "$gsettings_stub_log")] out=[$doc_out];"
fi

: >"$gsettings_stub_log"
doc_rc=0
doc_out="$(GSETTINGS_BIN=/nonexistent run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 0 || "$doc_out" == *"Console keymap"* || "$doc_out" != *"Doctor: PASS"* || "$doc_out" == *"warning(s)"* || -s "$gsettings_stub_log" ]]; then
  doctor_ok=0
  doctor_report+=" doc-keymap-gs-missing rc=$doc_rc out=[$doc_out];"
fi

doc_rc=0
doc_out="$(XFCE_KEYBOARD_CONF="$TMP_DIR/xfce_keyboard_de.xml" run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 0 || "$doc_out" != *"Console keymap: WARN"* ||
  "$doc_out" != *"console keymap 'us' differs from desktop layout 'de' — fix with: sudo localectl --no-convert set-keymap de"* ||
  "$doc_out" != *"Doctor: PASS (0 issue(s), 1 warning(s))"* ]]; then
  doctor_ok=0
  doctor_report+=" doc-keymap-xfce-de rc=$doc_rc out=[$doc_out];"
fi

doc_rc=0
doc_out="$(XFCE_KEYBOARD_CONF="$TMP_DIR/xfce_keyboard_us.xml" run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 0 || "$doc_out" == *"Console keymap"* || "$doc_out" != *"Doctor: PASS"* || "$doc_out" == *"warning(s)"* ]]; then
  doctor_ok=0
  doctor_report+=" doc-keymap-xfce-us rc=$doc_rc out=[$doc_out];"
fi

doc_rc=0
doc_out="$(XFCE_KEYBOARD_CONF="$TMP_DIR/xfce_keyboard_disabled.xml" run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 0 || "$doc_out" == *"Console keymap"* || "$doc_out" != *"Doctor: PASS"* || "$doc_out" == *"warning(s)"* ]]; then
  doctor_ok=0
  doctor_report+=" doc-keymap-xfce-disabled rc=$doc_rc out=[$doc_out];"
fi

doc_rc=0
doc_out="$(XFCE_KEYBOARD_CONF=/nonexistent run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 0 || "$doc_out" == *"Console keymap"* || "$doc_out" != *"Doctor: PASS"* || "$doc_out" == *"warning(s)"* ]]; then
  doctor_ok=0
  doctor_report+=" doc-keymap-xfce-missing rc=$doc_rc out=[$doc_out];"
fi

doc_rc=0
doc_out="$(LXQT_KEYBOARD_CONF="$TMP_DIR/lxqt_session_de.conf" run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 0 || "$doc_out" != *"Console keymap: WARN"* ||
  "$doc_out" != *"console keymap 'us' differs from desktop layout 'de' — fix with: sudo localectl --no-convert set-keymap de"* ||
  "$doc_out" != *"Doctor: PASS (0 issue(s), 1 warning(s))"* ]]; then
  doctor_ok=0
  doctor_report+=" doc-keymap-lxqt-de rc=$doc_rc out=[$doc_out];"
fi

doc_rc=0
doc_out="$(LXQT_KEYBOARD_CONF="$TMP_DIR/lxqt_session_us.conf" run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 0 || "$doc_out" == *"Console keymap"* || "$doc_out" != *"Doctor: PASS"* || "$doc_out" == *"warning(s)"* ]]; then
  doctor_ok=0
  doctor_report+=" doc-keymap-lxqt-us rc=$doc_rc out=[$doc_out];"
fi

doc_rc=0
doc_out="$(LXQT_KEYBOARD_CONF="$TMP_DIR/lxqt_session_empty.conf" run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 0 || "$doc_out" == *"Console keymap"* || "$doc_out" != *"Doctor: PASS"* || "$doc_out" == *"warning(s)"* ]]; then
  doctor_ok=0
  doctor_report+=" doc-keymap-lxqt-empty rc=$doc_rc out=[$doc_out];"
fi

doc_rc=0
doc_out="$(LXQT_KEYBOARD_CONF=/nonexistent run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 0 || "$doc_out" == *"Console keymap"* || "$doc_out" != *"Doctor: PASS"* || "$doc_out" == *"warning(s)"* ]]; then
  doctor_ok=0
  doctor_report+=" doc-keymap-lxqt-missing rc=$doc_rc out=[$doc_out];"
fi

mkdir -p "$doctor_home/.config/sway"
cat >"$doctor_home/.config/sway/config" <<'EOF'
# input * xkb_layout fr
input * xkb_layout de,us # inline comment
EOF
doc_rc=0
doc_out="$(DOCTOR_SWAY_CONF="" run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 0 || "$doc_out" != *"Console keymap: WARN"* ||
  "$doc_out" != *"console keymap 'us' differs from desktop layout 'de' — fix with: sudo localectl --no-convert set-keymap de"* ||
  "$doc_out" != *"Doctor: PASS (0 issue(s), 1 warning(s))"* ]]; then
  doctor_ok=0
  doctor_report+=" doc-keymap-sway-inline-de rc=$doc_rc out=[$doc_out];"
fi

cat >"$doctor_home/.config/sway/config" <<'EOF'
input * {
    # xkb_layout fr
    xkb_layout de, us
}
EOF
doc_rc=0
doc_out="$(DOCTOR_SWAY_CONF="" run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 0 || "$doc_out" != *"Console keymap: WARN"* ||
  "$doc_out" != *"console keymap 'us' differs from desktop layout 'de' — fix with: sudo localectl --no-convert set-keymap de"* ||
  "$doc_out" != *"Doctor: PASS (0 issue(s), 1 warning(s))"* ]]; then
  doctor_ok=0
  doctor_report+=" doc-keymap-sway-block-de rc=$doc_rc out=[$doc_out];"
fi

cat >"$doctor_home/.config/sway/config" <<'EOF'
input * {
    xkb_layout us
}
EOF
doc_rc=0
doc_out="$(DOCTOR_SWAY_CONF="" run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 0 || "$doc_out" == *"Console keymap"* || "$doc_out" != *"Doctor: PASS"* || "$doc_out" == *"warning(s)"* ]]; then
  doctor_ok=0
  doctor_report+=" doc-keymap-sway-us rc=$doc_rc out=[$doc_out];"
fi

cat >"$doctor_home/.config/sway/config" <<'EOF'
set $kbl de
input * xkb_layout $kbl
EOF
doc_rc=0
doc_out="$(DOCTOR_SWAY_CONF="" run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 0 || "$doc_out" == *"\$kbl"* || "$doc_out" != *"Doctor: PASS"* ]]; then
  doctor_ok=0
  doctor_report+=" doc-keymap-sway-var rc=$doc_rc out=[$doc_out];"
fi
rm -rf "$doctor_home/.config/sway"

mkdir -p "$doctor_home/.config/hypr"
cat >"$doctor_home/.config/hypr/hyprland.conf" <<'EOF'
input {
    # kb_layout = fr
    kb_layout = de,us # inline comment
}
EOF
doc_rc=0
doc_out="$(DOCTOR_HYPRLAND_CONF="" run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 0 || "$doc_out" != *"Console keymap: WARN"* ||
  "$doc_out" != *"console keymap 'us' differs from desktop layout 'de' — fix with: sudo localectl --no-convert set-keymap de"* ||
  "$doc_out" != *"Doctor: PASS (0 issue(s), 1 warning(s))"* ]]; then
  doctor_ok=0
  doctor_report+=" doc-keymap-hypr-de rc=$doc_rc out=[$doc_out];"
fi

cat >"$doctor_home/.config/hypr/hyprland.conf" <<'EOF'
input {
    kb_layout = us,de
}
EOF
doc_rc=0
doc_out="$(DOCTOR_HYPRLAND_CONF="" run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 0 || "$doc_out" == *"Console keymap"* || "$doc_out" != *"Doctor: PASS"* || "$doc_out" == *"warning(s)"* ]]; then
  doctor_ok=0
  doctor_report+=" doc-keymap-hypr-us rc=$doc_rc out=[$doc_out];"
fi

cat >"$doctor_home/.config/hypr/hyprland.conf" <<'EOF'
$kbl = de
input {
    kb_layout = $kbl
}
EOF
doc_rc=0
doc_out="$(DOCTOR_HYPRLAND_CONF="" run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 0 || "$doc_out" == *"\$kbl"* || "$doc_out" != *"Doctor: PASS"* ]]; then
  doctor_ok=0
  doctor_report+=" doc-keymap-hypr-var rc=$doc_rc out=[$doc_out];"
fi
rm -rf "$doctor_home/.config/hypr"

# Doctor warns on missing system locale
doctor_loc_dir="$doctor_dir/loc_fixtures"
mkdir -p "$doctor_loc_dir"
printf 'LANG=fr_FR.UTF-8\n' >"$doctor_loc_dir/locale_missing.conf"
printf 'LANG="en_US.UTF-8"\n' >"$doctor_loc_dir/locale_en.conf"
printf 'LANG=C\n' >"$doctor_loc_dir/locale_c.conf"

reset_doctor_gnome_fixture
doc_rc=0
doc_out="$(DOCTOR_LOCALE_CONF="$doctor_loc_dir/locale_missing.conf" DOCTOR_LOCALE_A="$(printf 'C\nC.utf8\nPOSIX\n')" run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 0 || "$doc_out" != *"System locale: WARN"* ||
  "$doc_out" != *"locale 'fr_FR.UTF-8' not generated — uncomment it in /etc/locale.gen, then sudo locale-gen"* ||
  "$doc_out" != *"Doctor: PASS (0 issue(s), 1 warning(s))"* ]]; then
  doctor_ok=0
  doctor_report+=" doc-locale-warn rc=$doc_rc out=[$doc_out];"
fi

doc_rc=0
doc_loc_js="$(DOCTOR_LOCALE_CONF="$doctor_loc_dir/locale_missing.conf" DOCTOR_LOCALE_A="$(printf 'C\nC.utf8\nPOSIX\n')" run_doctor_cmd --doctor --json 2>"$doctor_dir/doc_loc_js.err")" || doc_rc=$?
if [[ $doc_rc -ne 0 || -s "$doctor_dir/doc_loc_js.err" ]] ||
  ! JSON_OUT="$doc_loc_js" PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
d = json.loads(os.environ["JSON_OUT"])
assert d["mode"] == "doctor"
assert d["healthy"] is True
assert d["status"] == "warn"
assert d["issues"] == 0
assert d["warnings"] == 1
checks = {c["name"]: c for c in d["checks"]}
assert checks["System locale"]["status"] == "warn"
assert "fr_FR.UTF-8" in checks["System locale"]["detail"]
assert "uncomment it in /etc/locale.gen, then sudo locale-gen" in checks["System locale"]["detail"]
PY
then
  doctor_ok=0
  doctor_report+=" doc-locale-warn-js rc=$doc_rc err=$(cat "$doctor_dir/doc_loc_js.err") out=[$doc_loc_js];"
fi

doc_rc=0
doc_out="$(DOCTOR_LOCALE_CONF="$doctor_loc_dir/locale_en.conf" DOCTOR_LOCALE_A="$(printf 'C\nPOSIX\nen_us.utf8\n')" run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 0 || "$doc_out" == *"System locale"* || "$doc_out" != *"Doctor: PASS"* || "$doc_out" == *"warning(s)"* ]]; then
  doctor_ok=0
  doctor_report+=" doc-locale-match rc=$doc_rc out=[$doc_out];"
fi

doc_rc=0
doc_out="$(DOCTOR_LOCALE_CONF="$doctor_loc_dir/locale_c.conf" DOCTOR_LOCALE_A="$(printf 'C\nPOSIX\n')" run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 0 || "$doc_out" == *"System locale"* || "$doc_out" != *"Doctor: PASS"* || "$doc_out" == *"warning(s)"* ]]; then
  doctor_ok=0
  doctor_report+=" doc-locale-c rc=$doc_rc out=[$doc_out];"
fi

doc_rc=0
doc_out="$(DOCTOR_LOCALE_CONF="$doctor_loc_dir/nonexistent.conf" DOCTOR_LOCALE_A="$(printf 'C\nPOSIX\n')" run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 0 || "$doc_out" == *"System locale"* || "$doc_out" != *"Doctor: PASS"* || "$doc_out" == *"warning(s)"* ]]; then
  doctor_ok=0
  doctor_report+=" doc-locale-absent rc=$doc_rc out=[$doc_out];"
fi

doctor_nvidia_dir="$doctor_dir/nvidia_fixtures"
mkdir -p "$doctor_nvidia_dir"
printf 'N\n' >"$doctor_nvidia_dir/modeset_n"
printf '0\n' >"$doctor_nvidia_dir/modeset_0"
printf 'Y\n' >"$doctor_nvidia_dir/modeset_y"

reset_doctor_gnome_fixture
doc_rc=0
doc_out="$(DOCTOR_NVIDIA_DRM_MODESET="$doctor_nvidia_dir/modeset_n" run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 0 || "$doc_out" != *"NVIDIA DRM modeset: WARN"* ||
  "$doc_out" != *"nvidia_drm.modeset=1 to the kernel command line or an options line in /etc/modprobe.d"* ||
  "$doc_out" != *"Doctor: PASS (0 issue(s), 1 warning(s))"* ]]; then
  doctor_ok=0
  doctor_report+=" doc-nvidia-warn rc=$doc_rc out=[$doc_out];"
fi

doc_rc=0
doc_nv_js="$(DOCTOR_NVIDIA_DRM_MODESET="$doctor_nvidia_dir/modeset_n" run_doctor_cmd --doctor --json 2>"$doctor_dir/doc_nv_js.err")" || doc_rc=$?
if [[ $doc_rc -ne 0 || -s "$doctor_dir/doc_nv_js.err" ]] ||
  ! JSON_OUT="$doc_nv_js" PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
d = json.loads(os.environ["JSON_OUT"])
assert d["mode"] == "doctor"
assert d["healthy"] is True
assert d["status"] == "warn"
assert d["issues"] == 0
assert d["warnings"] == 1
checks = {c["name"]: c for c in d["checks"]}
assert checks["NVIDIA DRM modeset"]["status"] == "warn"
assert "nvidia_drm.modeset=1 to the kernel command line or an options line in /etc/modprobe.d" in checks["NVIDIA DRM modeset"]["detail"]
PY
then
  doctor_ok=0
  doctor_report+=" doc-nvidia-warn-js rc=$doc_rc err=$(cat "$doctor_dir/doc_nv_js.err") out=[$doc_nv_js];"
fi

doc_rc=0
doc_out="$(DOCTOR_NVIDIA_DRM_MODESET="$doctor_nvidia_dir/modeset_0" run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 0 || "$doc_out" != *"NVIDIA DRM modeset: WARN"* ||
  "$doc_out" != *"Doctor: PASS (0 issue(s), 1 warning(s))"* ]]; then
  doctor_ok=0
  doctor_report+=" doc-nvidia-0 rc=$doc_rc out=[$doc_out];"
fi

doc_rc=0
doc_out="$(DOCTOR_NVIDIA_DRM_MODESET="$doctor_nvidia_dir/modeset_y" run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 0 || "$doc_out" == *"NVIDIA DRM modeset"* || "$doc_out" != *"Doctor: PASS"* || "$doc_out" == *"warning(s)"* ]]; then
  doctor_ok=0
  doctor_report+=" doc-nvidia-y rc=$doc_rc out=[$doc_out];"
fi

doc_rc=0
doc_out="$(DOCTOR_NVIDIA_DRM_MODESET="$doctor_nvidia_dir/nonexistent" run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 0 || "$doc_out" == *"NVIDIA DRM modeset"* || "$doc_out" != *"Doctor: PASS"* || "$doc_out" == *"warning(s)"* ]]; then
  doctor_ok=0
  doctor_report+=" doc-nvidia-absent rc=$doc_rc out=[$doc_out];"
fi

# X11 desktop (xfce) with modeset=N is quiet
rm -f "$doctor_home/.wayland-session" "$doctor_etc/lightxdm/pam-keyring" "$doctor_etc/lightxdm/gnome-session-type.conf"
cat >"$doctor_etc/pam.d/login" <<'EOF'
#%PAM-1.0
auth       include      system-local-login
session    include      system-local-login
EOF
printf 'de=xfce\nno_packages=1\n' >"$doctor_state/lightxdm/install-choices"
cp "$REPO_ROOT/dotfiles/.xinitrc-xfce" "$doctor_home/.xinitrc"
chmod 755 "$doctor_home/.xinitrc"
doc_rc=0
doc_out="$(DOCTOR_NVIDIA_DRM_MODESET="$doctor_nvidia_dir/modeset_n" run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 0 || "$doc_out" == *"NVIDIA DRM modeset"* || "$doc_out" != *"Doctor: PASS"* || "$doc_out" == *"warning(s)"* ]]; then
  doctor_ok=0
  doctor_report+=" doc-nvidia-x11 rc=$doc_rc out=[$doc_out];"
fi

# Custom Wayland session with modeset=N warns
mkdir -p "$doctor_home/.config/lightxdm"
printf 'de=swaycustom\nno_packages=1\n' >"$doctor_state/lightxdm/install-choices"
printf '#!/bin/sh\nexit 0\n' >"$doctor_home/.config/lightxdm/.wayland-session-swaycustom"
chmod 755 "$doctor_home/.config/lightxdm/.wayland-session-swaycustom"
cp "$doctor_home/.config/lightxdm/.wayland-session-swaycustom" "$doctor_home/.wayland-session"
doc_rc=0
doc_out="$(DOCTOR_NVIDIA_DRM_MODESET="$doctor_nvidia_dir/modeset_n" run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 0 || "$doc_out" != *"NVIDIA DRM modeset: WARN"* ||
  "$doc_out" != *"Doctor: PASS (0 issue(s), 1 warning(s))"* ]]; then
  doctor_ok=0
  doctor_report+=" doc-nvidia-custom-wayland rc=$doc_rc out=[$doc_out];"
fi
rm -f "$doctor_home/.config/lightxdm/.wayland-session-swaycustom"

# No desktop recorded, but an executable ~/.wayland-session is the launcher: modeset=N still warns
rm -f "$doctor_state/lightxdm/install-choices" "$doctor_home/.xinitrc"
cp "$REPO_ROOT/dotfiles/.wayland-session-plasma" "$doctor_home/.wayland-session"
chmod 755 "$doctor_home/.wayland-session"
printf '#!/usr/bin/env bash\nexit 0\n' >"$doctor_root/usr/lib/plasma-dbus-run-session-if-needed"
printf '#!/usr/bin/env bash\nexit 0\n' >"$doctor_root/usr/bin/startplasma-wayland"
chmod +x "$doctor_root/usr/lib/plasma-dbus-run-session-if-needed" "$doctor_root/usr/bin/startplasma-wayland"
doc_rc=0
doc_out="$(DOCTOR_NVIDIA_DRM_MODESET="$doctor_nvidia_dir/modeset_n" run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
rm -f "$doctor_root/usr/lib/plasma-dbus-run-session-if-needed" "$doctor_root/usr/bin/startplasma-wayland"
if [[ $doc_rc -ne 0 || "$doc_out" != *"Session launcher: ok ($doctor_home/.wayland-session, Wayland)"* ||
  "$doc_out" != *"NVIDIA DRM modeset: WARN"* || "$doc_out" != *"Doctor: PASS (0 issue(s), 1 warning(s))"* ]]; then
  doctor_ok=0
  doctor_report+=" doc-nvidia-no-de-wayland rc=$doc_rc out=[$doc_out];"
fi

doctor_xauth_dir="$doctor_dir/xauth_fixtures"
mkdir -p "$doctor_xauth_dir" "$doctor_xauth_dir/nonregular_xauth"
: >"$doctor_xauth_dir/valid_xauth"
chmod 600 "$doctor_xauth_dir/valid_xauth"
: >"$doctor_xauth_dir/locked_xauth"
chmod 600 "$doctor_xauth_dir/locked_xauth"
age_xauthority_lock "$doctor_xauth_dir/locked_xauth-c"
: >"$doctor_xauth_dir/locked_l_xauth-l"

# Wayland desktop (gnome) with locked or unusable Xauthority is silent
reset_doctor_gnome_fixture
doc_rc=0
doc_out="$(DOCTOR_XAUTHORITY_FILE="$doctor_xauth_dir/locked_xauth" run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 0 || "$doc_out" == *"Xauthority"* || "$doc_out" != *"Doctor: PASS"* || "$doc_out" == *"warning(s)"* ]]; then
  doctor_ok=0
  doctor_report+=" doc-xauth-wayland rc=$doc_rc out=[$doc_out];"
fi

# X11 desktop (xfce) with valid or absent Xauthority is silent, and warns on stale lock or unusable file
rm -f "$doctor_home/.wayland-session" "$doctor_etc/lightxdm/pam-keyring" "$doctor_etc/lightxdm/gnome-session-type.conf"
cat >"$doctor_etc/pam.d/login" <<'EOF'
#%PAM-1.0
auth       include      system-local-login
session    include      system-local-login
EOF
printf 'de=xfce\nno_packages=1\n' >"$doctor_state/lightxdm/install-choices"
cp "$REPO_ROOT/dotfiles/.xinitrc-xfce" "$doctor_home/.xinitrc"
chmod 755 "$doctor_home/.xinitrc"

doc_rc=0
doc_out="$(XAUTHORITY="$doctor_xauth_dir/locked_xauth" DOCTOR_XAUTHORITY_FILE="$doctor_xauth_dir/valid_xauth" run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 0 || "$doc_out" == *"Xauthority"* || "$doc_out" != *"Doctor: PASS"* || "$doc_out" == *"warning(s)"* ]]; then
  doctor_ok=0
  doctor_report+=" doc-xauth-valid rc=$doc_rc out=[$doc_out];"
fi

doc_rc=0
doc_out="$(DOCTOR_XAUTHORITY_FILE="$doctor_xauth_dir/absent_xauth" run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 0 || "$doc_out" == *"Xauthority"* || "$doc_out" != *"Doctor: PASS"* || "$doc_out" == *"warning(s)"* ]]; then
  doctor_ok=0
  doctor_report+=" doc-xauth-absent rc=$doc_rc out=[$doc_out];"
fi

doc_rc=0
doc_out="$(DOCTOR_XAUTHORITY_FILE="$doctor_xauth_dir/locked_xauth" run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 0 || "$doc_out" != *"Xauthority: WARN"* ||
  "$doc_out" != *"stale xauth lock $doctor_xauth_dir/locked_xauth-c — run $CMD_INSTALL --fix"* ||
  "$doc_out" != *"Doctor: PASS (0 issue(s), 1 warning(s))"* ]]; then
  doctor_ok=0
  doctor_report+=" doc-xauth-lock-c rc=$doc_rc out=[$doc_out];"
fi

doc_rc=0
doc_out="$(DOCTOR_XAUTHORITY_FILE="$doctor_xauth_dir/locked_l_xauth" run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 0 || "$doc_out" != *"Xauthority: WARN"* ||
  "$doc_out" != *"$doctor_xauth_dir/locked_l_xauth is busy — retry"* || "$doc_out" == *"rm -f $doctor_xauth_dir/locked_l_xauth-l"* ||
  "$doc_out" != *"Doctor: PASS (0 issue(s), 1 warning(s))"* ]]; then
  doctor_ok=0
  doctor_report+=" doc-xauth-lock-l rc=$doc_rc out=[$doc_out];"
fi

doc_rc=0
doc_xauth_js="$(DOCTOR_XAUTHORITY_FILE="$doctor_xauth_dir/locked_xauth" run_doctor_cmd --doctor --json 2>"$doctor_dir/doc_xauth_js.err")" || doc_rc=$?
if [[ $doc_rc -ne 0 || -s "$doctor_dir/doc_xauth_js.err" ]] ||
  ! JSON_OUT="$doc_xauth_js" EXP_LOCK="$doctor_xauth_dir/locked_xauth-c" PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
d = json.loads(os.environ["JSON_OUT"])
assert d["mode"] == "doctor"
assert d["healthy"] is True
assert d["status"] == "warn"
assert d["issues"] == 0
assert d["warnings"] == 1
checks = {c["name"]: c for c in d["checks"]}
assert checks["Xauthority"]["status"] == "warn"
assert f"stale xauth lock {os.environ['EXP_LOCK']}" in checks["Xauthority"]["detail"]
PY
then
  doctor_ok=0
  doctor_report+=" doc-xauth-lock-js rc=$doc_rc err=$(cat "$doctor_dir/doc_xauth_js.err") out=[$doc_xauth_js];"
fi

doc_rc=0
doc_out="$(DOCTOR_XAUTHORITY_FILE="$doctor_xauth_dir/nonregular_xauth" run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
printf -v doc_xauth_move 'sudo mv -T --backup=numbered -- %q %q' \
  "$doctor_xauth_dir/nonregular_xauth" "$doctor_xauth_dir/nonregular_xauth.lightxdm-moved"
if [[ $doc_rc -ne 0 || "$doc_out" != *"Xauthority: WARN"* ||
  "$doc_out" != *"is a directory, not a file — move it aside with: $doc_xauth_move)"* ||
  "$doc_out" != *"Doctor: PASS (0 issue(s), 1 warning(s))"* ]]; then
  doctor_ok=0
  doctor_report+=" doc-xauth-nonreg rc=$doc_rc out=[$doc_out];"
fi

if [[ $EUID -ne 0 ]]; then
  : >"$doctor_xauth_dir/unreadable_xauth"
  chmod 000 "$doctor_xauth_dir/unreadable_xauth"
  doc_rc=0
  doc_out="$(DOCTOR_XAUTHORITY_FILE="$doctor_xauth_dir/unreadable_xauth" run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
  chmod 600 "$doctor_xauth_dir/unreadable_xauth"
  if [[ $doc_rc -ne 0 || "$doc_out" != *"Xauthority: WARN"* ||
    "$doc_out" != *"chmod 600 $doctor_xauth_dir/unreadable_xauth"* ||
    "$doc_out" != *"Doctor: PASS (0 issue(s), 1 warning(s))"* ]]; then
    doctor_ok=0
    doctor_report+=" doc-xauth-unreadable rc=$doc_rc out=[$doc_out];"
  fi
fi

reset_doctor_gnome_fixture

doctor_kmod_dir="$doctor_dir/kmod_fixtures"
mkdir -p "$doctor_kmod_dir/present/6.12.1-arch1-1" "$doctor_kmod_dir/updated/6.12.2-arch1-1" "$doctor_kmod_dir/empty"
cat >"$doctor_bin/uname" <<'EOF'
#!/usr/bin/env bash
if [[ "${1:-}" == "-r" ]]; then
  printf '%s\n' "${DOCTOR_UNAME_R:-6.12.1-arch1-1}"
  exit 0
fi
exit 1
EOF
chmod +x "$doctor_bin/uname"

doc_rc=0
doc_out="$(DOCTOR_KERNEL_MODULES_DIR="$doctor_kmod_dir/updated" run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 0 || "$doc_out" != *"Kernel modules: WARN"* ||
  "$doc_out" != *"running kernel 6.12.1-arch1-1 has no modules in $doctor_kmod_dir/updated (kernel updated without a reboot) — reboot before starting the desktop"* ||
  "$doc_out" != *"Doctor: PASS (0 issue(s), 1 warning(s))"* ]]; then
  doctor_ok=0
  doctor_report+=" doc-kmod-warn rc=$doc_rc out=[$doc_out];"
fi

doc_rc=0
doc_kmod_js="$(DOCTOR_KERNEL_MODULES_DIR="$doctor_kmod_dir/updated" run_doctor_cmd --doctor --json 2>"$doctor_dir/doc_kmod_js.err")" || doc_rc=$?
if [[ $doc_rc -ne 0 || -s "$doctor_dir/doc_kmod_js.err" ]] ||
  ! JSON_OUT="$doc_kmod_js" EXP_DIR="$doctor_kmod_dir/updated" PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
d = json.loads(os.environ["JSON_OUT"])
exp_dir = os.environ["EXP_DIR"]
assert d["mode"] == "doctor"
assert d["healthy"] is True
assert d["status"] == "warn"
assert d["issues"] == 0
assert d["warnings"] == 1
checks = {c["name"]: c for c in d["checks"]}
assert checks["Kernel modules"]["status"] == "warn"
assert checks["Kernel modules"]["detail"] == (
    f"running kernel 6.12.1-arch1-1 has no modules in {exp_dir} "
    "(kernel updated without a reboot) — reboot before starting the desktop"
)
PY
then
  doctor_ok=0
  doctor_report+=" doc-kmod-warn-js rc=$doc_rc err=$(cat "$doctor_dir/doc_kmod_js.err") out=[$doc_kmod_js];"
fi

doc_rc=0
doc_out="$(DOCTOR_KERNEL_MODULES_DIR="$doctor_kmod_dir/present" run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 0 || "$doc_out" == *"Kernel modules"* || "$doc_out" != *"Doctor: PASS"* || "$doc_out" == *"warning(s)"* ]]; then
  doctor_ok=0
  doctor_report+=" doc-kmod-present rc=$doc_rc out=[$doc_out];"
fi

doc_rc=0
doc_out="$(DOCTOR_KERNEL_MODULES_DIR="$doctor_kmod_dir/empty" run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 0 || "$doc_out" == *"Kernel modules"* || "$doc_out" != *"Doctor: PASS"* || "$doc_out" == *"warning(s)"* ]]; then
  doctor_ok=0
  doctor_report+=" doc-kmod-empty rc=$doc_rc out=[$doc_out];"
fi

rm -f "$doctor_bin/uname"

if [[ -e "$doctor_dir/sudo.log" ]]; then
  doctor_ok=0
  doctor_report+=" sudo-invoked;"
fi

if [[ $doctor_ok -eq 1 ]]; then
  pass "install.sh --doctor diagnoses session, shell, PAM, and systemd boot health cleanly without sudo or side effects"
else
  fail "install.sh --doctor:$doctor_report"
fi

recover_ok=1
recover_report=""

help_rec_out="$(bash "$REPO_ROOT/install.sh" --help 2>&1 || true)"
if [[ "$help_rec_out" != *"--recover"* ]]; then
  recover_ok=0
  recover_report+=" missing --recover from --help;"
fi

# Dry-run previews restoration, pending .lightxdm-new removal, and pause clearing without modifying files
reset_doctor_gnome_fixture
printf '#!/usr/bin/env bash\nif broken; then\n' >"$doctor_home/.wayland-session"
chmod 644 "$doctor_home/.wayland-session"
: >"$doctor_home/.wayland-session.lightxdm-new"
: >"$doctor_home/.config/lightxdm/no-autostart"
printf '100\n101\n102\n' >"$doctor_state/lightxdm/startx-attempts"
before_wl_sum="$(sha256sum <"$doctor_home/.wayland-session")"
rec_rc=0
rec_out="$(run_doctor_cmd --recover --dry-run 2>&1)" || rec_rc=$?
after_wl_sum="$(sha256sum <"$doctor_home/.wayland-session")"
if [[ $rec_rc -ne 0 || "$before_wl_sum" != "$after_wl_sum" ||
  ! -e "$doctor_home/.config/lightxdm/no-autostart" ||
  ! -e "$doctor_home/.wayland-session.lightxdm-new" ||
  "$rec_out" != *"Remove pending update:"* ||
  "$rec_out" != *"Remove auto-start pause marker:"* ||
  "$rec_out" != *"Clear crash-loop attempt counter:"* ]]; then
  recover_ok=0
  recover_report+=" dry-run rc=$rec_rc out=[$rec_out];"
fi

# Live --recover preserves user edits, restores executable template, cleans .lightxdm-new & pause markers, and passes --doctor
: >"$doctor_home/.wayland-session.lightxdm.absent"
: >"$doctor_home/.xinitrc.lightxdm.absent"
rec_rc=0
rec_out="$(run_doctor_cmd --recover 2>&1)" || rec_rc=$?
if [[ $rec_rc -ne 0 || -e "$doctor_dir/sudo.log" ||
  ! -x "$doctor_home/.wayland-session" ||
  ! -e "$doctor_home/.wayland-session.lightxdm-edited" ||
  -e "$doctor_home/.wayland-session.lightxdm-new" ||
  -e "$doctor_home/.config/lightxdm/no-autostart" ||
  -e "$doctor_state/lightxdm/startx-attempts" ]]; then
  recover_ok=0
  recover_report+=" live-gnome rc=$rec_rc out=[$rec_out];"
fi
if ! cmp -s "$doctor_home/.wayland-session" "$REPO_ROOT/dotfiles/.wayland-session-gnome"; then
  recover_ok=0
  recover_report+=" restored-gnome-mismatch;"
fi
doc_after_rec=0
doc_after_out="$(run_doctor_cmd --doctor 2>&1)" || doc_after_rec=$?
if [[ $doc_after_rec -ne 0 || "$doc_after_out" != *"Doctor: PASS" ]]; then
  recover_ok=0
  recover_report+=" doctor-after-recover rc=$doc_after_rec out=[$doc_after_out];"
fi

# A dangling no-autostart link pauses nothing, but a recovery still cleans it up
reset_doctor_gnome_fixture
ln -s "$doctor_dir/missing-no-autostart" "$doctor_home/.config/lightxdm/no-autostart"
rec_rc=0
rec_out="$(run_doctor_cmd --recover 2>&1)" || rec_rc=$?
if [[ $rec_rc -ne 0 || -L "$doctor_home/.config/lightxdm/no-autostart" ||
  "$rec_out" != *"Removed auto-start pause marker $doctor_home/.config/lightxdm/no-autostart"* ]]; then
  recover_ok=0
  recover_report+=" dangling-pause-link rc=$rec_rc out=[$rec_out];"
fi

# A pause marker --recover cannot delete stops the preview and the live run alike, with the same remedy, before any
# dotfile is written: a directory there is moved aside (rm -f refuses it), and a read-only ~/.config/lightxdm gets
# its permission fix (root can write it)
rec_pause_marker="$doctor_home/.config/lightxdm/no-autostart"
for rec_pause_case in dir read-only; do
  [[ $rec_pause_case == dir || $EUID -ne 0 ]] || continue
  reset_doctor_gnome_fixture
  rm -f "$doctor_home/.gpg-agent-gnome"
  if [[ $rec_pause_case == dir ]]; then
    mkdir "$rec_pause_marker"
    printf -v rec_pause_want 'ERROR: %s is a directory; move it aside, then re-run: mv -- %q %q' \
      "$rec_pause_marker" "$rec_pause_marker" "$rec_pause_marker.lightxdm-moved"
  else
    : >"$rec_pause_marker"
    chmod 555 "${rec_pause_marker%/*}"
    printf -v rec_pause_want 'Cannot search or write %s for %s; fix permissions on %s (chmod u+rwx -- %q) and re-run.' \
      "${rec_pause_marker%/*}" "$rec_pause_marker" "${rec_pause_marker%/*}" "${rec_pause_marker%/*}"
  fi
  for rec_pause_dry in --dry-run ""; do
    rec_rc=0
    rec_out="$(run_doctor_cmd --recover ${rec_pause_dry:+"$rec_pause_dry"} 2>&1)" || rec_rc=$?
    if [[ $rec_rc -ne 1 || "$rec_out" != *"$rec_pause_want"* || ! -e "$rec_pause_marker" ||
      -e "$doctor_home/.gpg-agent-gnome" || -e "$doctor_home/.gpg-agent-gnome.lightxdm.absent" ]]; then
      recover_ok=0
      recover_report+=" undeletable-pause-marker [$rec_pause_case ${rec_pause_dry:-live}] rc=$rec_rc out=[$rec_out];"
    fi
  done
  chmod 755 "${rec_pause_marker%/*}"
done

# Recover X11 setup preserves & removes shadowing executable ~/.wayland-session and restores ~/.xinitrc
reset_doctor_gnome_fixture
printf 'de=xfce\nno_packages=1\n' >"$doctor_state/lightxdm/install-choices"
printf '#!/usr/bin/env bash\n# custom wayland launcher\n' >"$doctor_home/.wayland-session"
chmod 755 "$doctor_home/.wayland-session"
: >"$doctor_home/.xinitrc.lightxdm.absent"
printf '# broken xinitrc\n' >"$doctor_home/.xinitrc"
: >"$doctor_home/.config/lightxdm/no-autostart"
rm -f "$doctor_etc/lightxdm/pam-keyring" "$doctor_etc/lightxdm/gnome-session-type.conf"
cat >"$doctor_etc/pam.d/login" <<'EOF'
#%PAM-1.0
auth       include      system-local-login
session    include      system-local-login
EOF
rec_rc=0
rec_out="$(run_doctor_cmd --recover 2>&1)" || rec_rc=$?
if [[ $rec_rc -ne 0 || -e "$doctor_home/.wayland-session" ||
  ! -e "$doctor_home/.wayland-session.lightxdm.bak" ||
  ! -x "$doctor_home/.xinitrc" ||
  ! -e "$doctor_home/.xinitrc.lightxdm-edited" ||
  -e "$doctor_home/.config/lightxdm/no-autostart" ]]; then
  recover_ok=0
  recover_report+=" x11-unshadow rc=$rec_rc out=[$rec_out];"
fi
doc_x11_rc=0
doc_x11_out="$(run_doctor_cmd --doctor 2>&1)" || doc_x11_rc=$?
if [[ $doc_x11_rc -ne 0 || "$doc_x11_out" != *"Doctor: PASS" ]]; then
  recover_ok=0
  recover_report+=" x11-doctor-after rc=$doc_x11_rc out=[$doc_x11_out];"
fi

# Missing install-choices without --de fails cleanly; with --de xfce recovers cleanly
rm -f "$doctor_state/lightxdm/install-choices"
printf '# gone\n' >"$doctor_home/.xinitrc"
rec_rc=0
run_doctor_cmd --recover >/dev/null 2>&1 || rec_rc=$?
if [[ $rec_rc -ne 1 ]]; then
  recover_ok=0
  recover_report+=" missing-choices-no-de rc=$rec_rc;"
fi
rec_rc=0
rec_out="$(run_doctor_cmd --recover --de xfce 2>&1)" || rec_rc=$?
if [[ $rec_rc -ne 0 ]] || ! cmp -s "$doctor_home/.xinitrc" "$REPO_ROOT/dotfiles/.xinitrc-xfce"; then
  recover_ok=0
  recover_report+=" explicit-de rc=$rec_rc out=[$rec_out];"
fi

# A FIFO ~/.xinitrc stops --recover with move-aside advice instead of blocking in its backup copy
reset_doctor_gnome_fixture
printf 'de=xfce\nno_packages=1\n' >"$doctor_state/lightxdm/install-choices"
mkfifo "$doctor_home/.xinitrc"
rec_rc=0
rec_out="$(DOCTOR_TIMEOUT=60 run_doctor_cmd --recover 2>&1)" || rec_rc=$?
rm -f "$doctor_home/.xinitrc"
if [[ $rec_rc -ne 1 || "$rec_out" != *"ERROR: $doctor_home/.xinitrc is not a regular file; move it aside, then re-run."* ]]; then
  recover_ok=0
  recover_report+=" fifo-xinitrc rc=$rec_rc out=[$rec_out];"
fi
# The dry runs stop at the same refusal: --recover --dry-run on that FIFO, and an install --dry-run on a
# directory ~/.wayland-session, which an X11 install moves aside
mkfifo "$doctor_home/.xinitrc"
rec_rc=0
rec_out="$(DOCTOR_TIMEOUT=60 run_doctor_cmd --recover --dry-run 2>&1)" || rec_rc=$?
rm -f "$doctor_home/.xinitrc"
if [[ $rec_rc -ne 1 || "$rec_out" != *"ERROR: $doctor_home/.xinitrc is not a regular file; move it aside, then re-run."* ||
  "$rec_out" == *"Remove dotfile"* ]]; then
  recover_ok=0
  recover_report+=" fifo-xinitrc-dry-run rc=$rec_rc out=[$rec_out];"
fi
rm -f "$doctor_home/.wayland-session"
mkdir -m 755 "$doctor_home/.wayland-session"
rec_rc=0
rec_out="$(DOCTOR_TIMEOUT=60 run_doctor_cmd --dry-run --de xfce --no-packages 2>&1)" || rec_rc=$?
rmdir "$doctor_home/.wayland-session"
if [[ $rec_rc -ne 1 || "$rec_out" != *"ERROR: $doctor_home/.wayland-session is not a regular file; move it aside, then re-run."* ||
  "$rec_out" == *"Remove dotfile"* ]]; then
  recover_ok=0
  recover_report+=" dir-wayland-session-install-dry-run rc=$rec_rc out=[$rec_out];"
fi

# Bad custom template aborts before clearing no-autostart or modifying dotfiles and prints fix-it note
reset_doctor_gnome_fixture
mkdir -p "$doctor_home/.config/lightxdm" "$doctor_state/lightxdm"
: >"$doctor_home/.config/lightxdm/no-autostart"
printf '#!/usr/bin/env bash\nif broken; then\nexec startxfce4\n' >"$doctor_home/.config/lightxdm/.xinitrc-badtm"
printf 'de=badtm\nno_packages=1\n' >"$doctor_state/lightxdm/install-choices"
before_bp_sum="$(sha256sum <"$doctor_home/.bash_profile")"
rec_rc=0
rec_out="$(run_doctor_cmd --recover 2>&1)" || rec_rc=$?
after_bp_sum="$(sha256sum <"$doctor_home/.bash_profile")"
if [[ $rec_rc -ne 1 || ! -e "$doctor_home/.config/lightxdm/no-autostart" || "$before_bp_sum" != "$after_bp_sum" ||
  "$rec_out" != *"Fix $doctor_home/.config/lightxdm/.xinitrc-badtm and re-run --recover (custom desktop badtm has no bundled fallback)."* ||
  "$rec_out" == *"mv "* ]]; then
  recover_ok=0
  recover_report+=" bad-template-abort rc=$rec_rc out=[$rec_out];"
fi

# Two broken overrides in a home with a space both survive following the printed fallback command.
builtin_home="$doctor_dir/recover home"
doctor_home="$builtin_home" reset_doctor_gnome_fixture
: >"$builtin_home/.config/lightxdm/no-autostart"
builtin_user_tmpl="$builtin_home/.config/lightxdm/.wayland-session-gnome"
printf -v builtin_move 'mv -T --backup=numbered -- %q %q' "$builtin_user_tmpl" "$builtin_user_tmpl.broken"
for rec_version in first second; do
  printf '#!/usr/bin/env bash\nif %s; then\nexec gnome-session\n' "$rec_version" >"$builtin_home/$rec_version"
  cp -- "$builtin_home/$rec_version" "$builtin_user_tmpl"
  rec_rc=0
  rec_out="$(doctor_home="$builtin_home" run_doctor_cmd --recover 2>&1)" || rec_rc=$?
  rec_move="${rec_out##*"move the user template aside and re-run --recover: "}"
  if [[ $rec_rc -ne 1 || ! -e "$builtin_home/.config/lightxdm/no-autostart" || "$rec_move" != "$builtin_move" ]] ||
    ! bash -c "$rec_move"; then
    recover_ok=0
    recover_report+=" bad-builtin-template-hint ($rec_version) rc=$rec_rc out=[$rec_out];"
    break
  fi
done
rec_rc=0
rec_out="$(doctor_home="$builtin_home" run_doctor_cmd --recover 2>&1)" || rec_rc=$?
if [[ $rec_rc -ne 0 || -e "$builtin_home/.config/lightxdm/no-autostart" || -e "$builtin_user_tmpl" ||
  "$rec_out" == *"mv "* || "$rec_out" == *"bundled fallback"* ]] ||
  ! cmp -s -- "$builtin_home/first" "$builtin_user_tmpl.broken.~1~" ||
  ! cmp -s -- "$builtin_home/second" "$builtin_user_tmpl.broken"; then
  recover_ok=0
  recover_report+=" bad-builtin-template-fallback rc=$rec_rc out=[$rec_out];"
fi

# Healthy user template for a built-in desktop prints no fallback or fix-it hint
reset_doctor_gnome_fixture
mkdir -p "$doctor_home/.config/lightxdm"
cp "$REPO_ROOT/dotfiles/.wayland-session-gnome" "$doctor_home/.config/lightxdm/.wayland-session-gnome"
rec_rc=0
rec_out="$(run_doctor_cmd --recover 2>&1)" || rec_rc=$?
if [[ $rec_rc -ne 0 || "$rec_out" == *"mv "* || "$rec_out" == *".broken"* || "$rec_out" == *"bundled fallback"* ]]; then
  recover_ok=0
  recover_report+=" healthy-user-template-extra-msg rc=$rec_rc out=[$rec_out];"
fi

# Non-bash shell reminder does not alter user shell rc
reset_doctor_gnome_fixture
rec_rc=0
rec_out="$(FAKE_SHELL=/usr/bin/zsh run_doctor_cmd --recover 2>&1)" || rec_rc=$?
if [[ $rec_rc -ne 0 || "$rec_out" != *"without a TTY1 trigger in ~/.zprofile; run:"*"--setup-shell zsh"* || "$rec_out" == *"--shell-snippet"* || -e "$doctor_home/.zprofile" ]]; then
  recover_ok=0
  recover_report+=" zsh-note rc=$rec_rc out=[$rec_out];"
fi
rec_rc=0
rec_out="$(FAKE_SHELL=/usr/bin/fish run_doctor_cmd --recover 2>&1)" || rec_rc=$?
if [[ $rec_rc -ne 0 || "$rec_out" != *"without a TTY1 trigger in ~/.config/fish/config.fish; run:"*"--setup-shell fish"* || "$rec_out" == *"--shell-snippet"* || -e "$doctor_home/.config/fish" ]]; then
  recover_ok=0
  recover_report+=" fish-note rc=$rec_rc out=[$rec_out];"
fi
rec_rc=0
# shellcheck disable=SC2016 # $1 is intentionally evaluated by the inner bash -c process
rec_out="$(env -u SUDO_USER -u DISPLAY -u WAYLAND_DISPLAY \
  HOME="$doctor_home" USER="testuser" FAKE_SHELL=/usr/bin/zsh \
  XDG_STATE_HOME="$doctor_state" SESSION_ROOT="$doctor_root" \
  LOGIN_FILE="$doctor_etc/pam.d/login" GNOME_SESSION_TYPE_DEST="$doctor_etc/lightxdm/gnome-session-type.conf" \
  PAM_KEYRING_STATE="$doctor_etc/lightxdm/pam-keyring" PAM_LOGIN_BASE_STATE="$doctor_etc/lightxdm/pam-login-base" \
  DM_STATE_FILE="$doctor_etc/lightxdm/disabled-display-managers" DISPLAY_MANAGER_LINK="$doctor_etc/systemd/system/display-manager.service" \
  AUTOLOGIN_DROPIN_DIR="$doctor_etc/getty@tty1.service.d" DOCTOR_SUDO_LOG="$doctor_dir/sudo.log" \
  PATH="$doctor_bin:/usr/bin:/bin" \
  bash -c 'source "$1/install.sh"; validate_setup_shell() { return 1; }; run_recover "" 0 ""' _ "$REPO_ROOT" 2>&1)" || rec_rc=$?
if [[ $rec_rc -ne 0 || "$rec_out" != *"without a TTY1 trigger in ~/.zprofile; add the block printed by:"*"--shell-snippet zsh"* ||
  "$rec_out" == *">>"* || "$rec_out" == *"--setup-shell zsh"* || -e "$doctor_home/.zprofile" ]]; then
  recover_ok=0
  recover_report+=" zsh-note-fallback rc=$rec_rc out=[$rec_out];"
fi
if [[ $EUID -ne 0 ]]; then
  printf '# read-only zprofile without trigger\n' >"$doctor_home/.zprofile"
  chmod 444 "$doctor_home/.zprofile"
  rec_rc=0
  rec_out="$(FAKE_SHELL=/usr/bin/zsh run_doctor_cmd --recover 2>&1)" || rec_rc=$?
  chmod 644 "$doctor_home/.zprofile"
  rm -f "$doctor_home/.zprofile"
  if [[ $rec_rc -ne 0 || "$rec_out" != *"without a TTY1 trigger in ~/.zprofile; add the block printed by:"*"--shell-snippet zsh"* ||
    "$rec_out" == *">>"* || "$rec_out" == *"--setup-shell zsh"* ]]; then
    recover_ok=0
    recover_report+=" zsh-readonly-fallback rc=$rec_rc out=[$rec_out];"
  fi
fi

# Disallowed flag combinations exit 1 without side effects
for combo in "--recover --update" "--recover --no-keyring" "--recover --autologin" "--recover --doctor" "--recover --pam-only" "--status --recover"; do
  rec_rc=0
  read -r -a combo_args <<<"$combo"
  run_doctor_cmd "${combo_args[@]}" >/dev/null 2>&1 || rec_rc=$?
  if [[ $rec_rc -ne 1 ]]; then
    recover_ok=0
    recover_report+=" combo($combo) rc=$rec_rc;"
  fi
done

if [[ $EUID -eq 0 ]]; then
  rec_rc=0
  run_doctor_cmd --recover >/dev/null 2>&1 || rec_rc=$?
  if [[ $rec_rc -ne 1 ]]; then
    recover_ok=0
    recover_report+=" root-refused rc=$rec_rc;"
  fi
fi

if [[ -e "$doctor_dir/sudo.log" ]]; then
  recover_ok=0
  recover_report+=" sudo-invoked;"
fi

if [[ $recover_ok -eq 1 ]]; then
  pass "install.sh --recover restores session dotfiles, preserves edits, clears crash pauses, and guards options cleanly without sudo"
else
  fail "install.sh --recover:$recover_report"
fi

# ---------------------------------------------------------------------------
# install.sh --resume-autostart checks the active launcher and clears pause state
# without rewriting home dotfiles
# ---------------------------------------------------------------------------
resume_autostart_case() (
  local ra_dir="$TMP_DIR/resume_autostart_case"
  local doctor_home="$ra_dir/home"
  local doctor_state="$ra_dir/state"
  local doctor_etc="$ra_dir/etc"
  local ra_runtime="$ra_dir/runtime"
  local ra_marker="$doctor_home/.config/lightxdm/no-autostart"
  local ra_empty_cmdline="$ra_dir/empty-cmdline"
  local ra_skip_cmdline="$ra_dir/skip-cmdline"
  local rc=0 out="" js_out="" before_bp="" before_xi="" before_gpg="" before_desk=""
  local ra_dir_want="" dry_flag="" help_out="" comp_out="" snap_before="" snap_after=""
  local -a edited_files=()

  rm -rf -- "$ra_dir"
  mkdir -p "$ra_dir"
  : >"$ra_empty_cmdline"
  printf 'rw lightxdm.autostart=0 quiet\n' >"$ra_skip_cmdline"

  ra_snapshot() {
    find "$doctor_home" "$doctor_state" "$ra_runtime" -printf '%p %y %s %m %T@\n' | LC_ALL=C sort
  }

  reset_ra_xfce() {
    reset_doctor_gnome_fixture
    rm -rf -- "$ra_runtime"
    mkdir -m 700 "$ra_runtime"
    rm -f -- "$doctor_home/.wayland-session" "$doctor_etc/lightxdm/pam-keyring" "$doctor_etc/lightxdm/gnome-session-type.conf"
    cat >"$doctor_etc/pam.d/login" <<'EOF'
#%PAM-1.0
auth       include      system-local-login
session    include      system-local-login
EOF
    printf 'de=xfce\nno_packages=1\n' >"$doctor_state/lightxdm/install-choices"
    cp -- "$REPO_ROOT/dotfiles/.xinitrc-xfce" "$doctor_home/.xinitrc"
    printf '\n# user custom tweak\n' >>"$doctor_home/.xinitrc"
    chmod 755 "$doctor_home/.xinitrc"
    : >"$ra_marker"
    touch -d '@1700000000' "$ra_marker"
    printf '100\n101\n102\n' >"$doctor_state/lightxdm/startx-attempts"
    printf '100\n101\n102\n' >"$ra_runtime/lightxdm-startx-attempts"
  }

  if [[ $EUID -ne 0 ]]; then
    # (a) Valid edited ~/.xinitrc plus marker -> exit 0, marker and counters gone,
    # launcher and home dotfiles byte-identical, no *.lightxdm-edited* file.
    reset_ra_xfce
    before_bp="$(sha256sum <"$doctor_home/.bash_profile")"
    before_xi="$(sha256sum <"$doctor_home/.xinitrc")"
    before_gpg="$(sha256sum <"$doctor_home/.gpg-agent-gnome")"
    before_desk="$(sha256sum <"$doctor_home/$gpg_tty_entry")"
    rc=0
    out="$(DOCTOR_RUNTIME_DIR="$ra_runtime" KERNEL_CMDLINE_FILE="$ra_empty_cmdline" run_doctor_cmd --resume-autostart 2>&1)" || rc=$?
    shopt -s dotglob nullglob
    edited_files=("$doctor_home"/*.lightxdm-edited*)
    shopt -u dotglob nullglob
    if [[ $rc -ne 0 || -e "$doctor_dir/sudo.log" || -e "$ra_marker" || -L "$ra_marker" ||
      -e "$doctor_state/lightxdm/startx-attempts" || -e "$ra_runtime/lightxdm-startx-attempts" ||
      "$(sha256sum <"$doctor_home/.bash_profile")" != "$before_bp" ||
      "$(sha256sum <"$doctor_home/.xinitrc")" != "$before_xi" ||
      "$(sha256sum <"$doctor_home/.gpg-agent-gnome")" != "$before_gpg" ||
      "$(sha256sum <"$doctor_home/$gpg_tty_entry")" != "$before_desk" ||
      ${#edited_files[@]} -ne 0 ]]; then
      echo "(a) valid edited ~/.xinitrc failed: rc=$rc edited=(${edited_files[*]}) out=[$out]"
      return 1
    fi

    # (b) Launcher with a missing command -> exit 1 naming --recover, marker and counters kept.
    reset_ra_xfce
    printf '#!/usr/bin/env bash\nexec missing-lightxdm-wm\n' >"$doctor_home/.xinitrc"
    chmod 755 "$doctor_home/.xinitrc"
    before_xi="$(sha256sum <"$doctor_home/.xinitrc")"
    rc=0
    out="$(DOCTOR_RUNTIME_DIR="$ra_runtime" KERNEL_CMDLINE_FILE="$ra_empty_cmdline" run_doctor_cmd --resume-autostart 2>&1)" || rc=$?
    if [[ $rc -ne 1 || -e "$doctor_dir/sudo.log" || ! -f "$ra_marker" ||
      ! -f "$doctor_state/lightxdm/startx-attempts" || ! -f "$ra_runtime/lightxdm-startx-attempts" ||
      "$(sha256sum <"$doctor_home/.xinitrc")" != "$before_xi" ||
      "$out" != *"launcher fails its check — restore it: $CMD_INSTALL --recover"* ]]; then
      echo "(b) missing command launcher failed: rc=$rc out=[$out]"
      return 1
    fi

    # (b2) An X11 setup with a valid ~/.xinitrc but an executable ~/.wayland-session: the bash_profile gate starts
    # the Wayland launcher first, so the X11 launcher check must fail and keep the pause.
    reset_ra_xfce
    printf '#!/usr/bin/env bash\nexec true\n' >"$doctor_home/.wayland-session"
    chmod 755 "$doctor_home/.wayland-session"
    rc=0
    out="$(DOCTOR_RUNTIME_DIR="$ra_runtime" KERNEL_CMDLINE_FILE="$ra_empty_cmdline" run_doctor_cmd --resume-autostart 2>&1)" || rc=$?
    rm -f -- "$doctor_home/.wayland-session"
    if [[ $rc -ne 1 || ! -f "$ra_marker" || ! -f "$doctor_state/lightxdm/startx-attempts" ||
      "$out" != *"launcher fails its check — restore it: $CMD_INSTALL --recover"* ]]; then
      echo "(b2) executable ~/.wayland-session on an X11 setup failed: rc=$rc out=[$out]"
      return 1
    fi

    # Usable session-wrapper and kernel lightxdm.autostart=0 notes are printed on resume.
    reset_ra_xfce
    printf '#!/bin/sh\nexec "$@"\n' >"$doctor_home/.config/lightxdm/session-wrapper"
    chmod 755 "$doctor_home/.config/lightxdm/session-wrapper"
    rc=0
    out="$(DOCTOR_RUNTIME_DIR="$ra_runtime" KERNEL_CMDLINE_FILE="$ra_skip_cmdline" run_doctor_cmd --resume-autostart 2>&1)" || rc=$?
    if [[ $rc -ne 0 || -e "$ra_marker" ||
      "$out" != *'suspect the session wrapper (disable it: mv ~/.config/lightxdm/session-wrapper{,.off})'* ||
      "$out" != *"lightxdm.autostart=0 is on this boot's kernel command line"* ]]; then
      echo "wrapper/kernel notes failed: rc=$rc out=[$out]"
      return 1
    fi
  fi

  # (c) --dry-run prints "Remove auto-start pause marker" and changes nothing.
  reset_ra_xfce
  before_xi="$(sha256sum <"$doctor_home/.xinitrc")"
  snap_before="$(ra_snapshot)"
  rc=0
  out="$(DOCTOR_RUNTIME_DIR="$ra_runtime" KERNEL_CMDLINE_FILE="$ra_empty_cmdline" run_doctor_cmd --resume-autostart --dry-run 2>&1)" || rc=$?
  snap_after="$(ra_snapshot)"
  if [[ $rc -ne 0 || -e "$doctor_dir/sudo.log" || ! -f "$ra_marker" ||
    ! -f "$doctor_state/lightxdm/startx-attempts" || ! -f "$ra_runtime/lightxdm-startx-attempts" ||
    "$(sha256sum <"$doctor_home/.xinitrc")" != "$before_xi" ||
    "$snap_before" != "$snap_after" ||
    "$out" != *"Remove auto-start pause marker: $ra_marker"* ||
    "$out" != *"Clear crash-loop attempt counter: $doctor_state/lightxdm/startx-attempts"* ||
    "$out" != *"Clear crash-loop attempt counter: $ra_runtime/lightxdm-startx-attempts"* ]]; then
    echo "(c) dry-run failed: rc=$rc out=[$out]"
    return 1
  fi

  # (d) Marker that is a directory -> check_pause_marker_removable refusal.
  reset_ra_xfce
  rm -f -- "$ra_marker"
  mkdir "$ra_marker"
  printf -v ra_dir_want 'ERROR: %s is a directory; move it aside, then re-run: mv -- %q %q' \
    "$ra_marker" "$ra_marker" "$ra_marker.lightxdm-moved"
  for dry_flag in --dry-run ""; do
    [[ -n "$dry_flag" || $EUID -ne 0 ]] || continue
    rc=0
    out="$(DOCTOR_RUNTIME_DIR="$ra_runtime" KERNEL_CMDLINE_FILE="$ra_empty_cmdline" run_doctor_cmd --resume-autostart ${dry_flag:+"$dry_flag"} 2>&1)" || rc=$?
    if [[ $rc -ne 1 || ! -d "$ra_marker" || ! -f "$doctor_state/lightxdm/startx-attempts" ||
      "$out" != *"$ra_dir_want"* ]]; then
      echo "(d) directory marker (${dry_flag:-live}) failed: rc=$rc out=[$out]"
      return 1
    fi
  done

  # Symlinked marker and symlinked ~/.config/lightxdm are never removed.
  reset_ra_xfce
  rm -f -- "$ra_marker"
  : >"$ra_dir/sym-target"
  ln -s "$ra_dir/sym-target" "$ra_marker"
  for dry_flag in --dry-run ""; do
    [[ -n "$dry_flag" || $EUID -ne 0 ]] || continue
    rc=0
    out="$(DOCTOR_RUNTIME_DIR="$ra_runtime" KERNEL_CMDLINE_FILE="$ra_empty_cmdline" run_doctor_cmd --resume-autostart ${dry_flag:+"$dry_flag"} 2>&1)" || rc=$?
    if [[ $rc -ne 1 || ! -L "$ra_marker" || ! -f "$ra_dir/sym-target" || ! -f "$doctor_state/lightxdm/startx-attempts" ]]; then
      echo "symlinked marker (${dry_flag:-live}) failed: rc=$rc out=[$out]"
      return 1
    fi
  done

  reset_ra_xfce
  rm -rf -- "$doctor_home/.config/lightxdm" "$ra_dir/real-lightxdm"
  mkdir -p "$ra_dir/real-lightxdm"
  : >"$ra_dir/real-lightxdm/no-autostart"
  ln -s "$ra_dir/real-lightxdm" "$doctor_home/.config/lightxdm"
  for dry_flag in --dry-run ""; do
    [[ -n "$dry_flag" || $EUID -ne 0 ]] || continue
    rc=0
    out="$(DOCTOR_RUNTIME_DIR="$ra_runtime" KERNEL_CMDLINE_FILE="$ra_empty_cmdline" run_doctor_cmd --resume-autostart ${dry_flag:+"$dry_flag"} 2>&1)" || rc=$?
    if [[ $rc -ne 1 || ! -f "$ra_dir/real-lightxdm/no-autostart" ||
      "$out" != *"Refusing to modify $ra_marker inside a symlinked config directory."* ]]; then
      echo "symlinked config dir (${dry_flag:-live}) failed: rc=$rc out=[$out]"
      return 1
    fi
  done

  # (e) Root without --dry-run refused (via unshare -r when running non-root).
  if [[ $EUID -eq 0 ]] || unshare -r true >/dev/null 2>&1; then
    local -a root_prefix=()
    [[ $EUID -eq 0 ]] || root_prefix=(unshare -r)
    reset_ra_xfce
    rc=0
    out="$(
      env -u SUDO_USER -u SUDO_UID -u DISPLAY -u WAYLAND_DISPLAY \
        HOME="$doctor_home" \
        USER="testuser" \
        XDG_STATE_HOME="$doctor_state" \
        XDG_RUNTIME_DIR="$ra_runtime" \
        SESSION_ROOT="$doctor_root" \
        KERNEL_CMDLINE_FILE="$ra_empty_cmdline" \
        DOCTOR_SUDO_LOG="$doctor_dir/sudo.log" \
        PATH="$doctor_bin:/usr/bin:/bin" \
        "${root_prefix[@]}" bash "$REPO_ROOT/install.sh" --resume-autostart 2>&1
    )" || rc=$?
    if [[ $rc -ne 1 || -e "$doctor_dir/sudo.log" || ! -f "$ra_marker" ||
      "$out" != *"Do not run --resume-autostart as root"* ]]; then
      echo "(e) root refusal failed: rc=$rc out=[$out]"
      return 1
    fi
    snap_before="$(ra_snapshot)"
    rc=0
    out="$(
      env -u SUDO_USER -u SUDO_UID -u DISPLAY -u WAYLAND_DISPLAY \
        HOME="$doctor_home" \
        USER="testuser" \
        XDG_STATE_HOME="$doctor_state" \
        XDG_RUNTIME_DIR="$ra_runtime" \
        SESSION_ROOT="$doctor_root" \
        KERNEL_CMDLINE_FILE="$ra_empty_cmdline" \
        DOCTOR_SUDO_LOG="$doctor_dir/sudo.log" \
        PATH="$doctor_bin:/usr/bin:/bin" \
        "${root_prefix[@]}" bash "$REPO_ROOT/install.sh" --resume-autostart --dry-run 2>&1
    )" || rc=$?
    snap_after="$(ra_snapshot)"
    if [[ $rc -ne 0 || -e "$doctor_dir/sudo.log" || ! -f "$ra_marker" ||
      "$snap_before" != "$snap_after" ||
      "$out" != *"Remove auto-start pause marker: $ra_marker"* ]]; then
      echo "(e) root --dry-run failed: rc=$rc out=[$out]"
      return 1
    fi
  fi

  # (f) Not paused -> exit 0 with "not paused".
  reset_ra_xfce
  rm -f -- "$ra_marker"
  for dry_flag in --dry-run ""; do
    [[ -n "$dry_flag" || $EUID -ne 0 ]] || continue
    [[ "$dry_flag" != --dry-run ]] || snap_before="$(ra_snapshot)"
    rc=0
    out="$(DOCTOR_RUNTIME_DIR="$ra_runtime" KERNEL_CMDLINE_FILE="$ra_empty_cmdline" run_doctor_cmd --resume-autostart ${dry_flag:+"$dry_flag"} 2>&1)" || rc=$?
    [[ "$dry_flag" != --dry-run ]] || snap_after="$(ra_snapshot)"
    if [[ $rc -ne 0 || -e "$doctor_dir/sudo.log" || "$out" != *"not paused"* ||
      ( "$dry_flag" == --dry-run && "$snap_before" != "$snap_after" ) ]]; then
      echo "(f) not paused (${dry_flag:-live}) failed: rc=$rc out=[$out]"
      return 1
    fi
  done

  # (g) A --doctor pause row containing --resume-autostart while keeping PAUSE_RESUME,
  # and omitting --resume-autostart when the pause marker is a symlink to an existing regular file.
  reset_ra_xfce
  rc=0
  out="$(KERNEL_CMDLINE_FILE="$ra_empty_cmdline" run_doctor_cmd --doctor 2>&1)" || rc=$?
  if [[ $rc -ne 1 || -e "$doctor_dir/sudo.log" ||
    "$out" != *"Auto-start pause: FAIL"* ||
    "$out" != *"then resume: rm ~/.config/lightxdm/no-autostart (or: $CMD_INSTALL --resume-autostart, which checks the launcher first)"* ]]; then
    echo "(g) --doctor pause row failed: rc=$rc out=[$out]"
    return 1
  fi
  rc=0
  js_out="$(KERNEL_CMDLINE_FILE="$ra_empty_cmdline" run_doctor_cmd --doctor --json 2>"$ra_dir/doc_reg.err")" || rc=$?
  if [[ $rc -ne 1 || -s "$ra_dir/doc_reg.err" || -e "$doctor_dir/sudo.log" ]] ||
    ! JSON_OUT="$js_out" WANT="then resume: rm ~/.config/lightxdm/no-autostart (or: $CMD_INSTALL --resume-autostart, which checks the launcher first)" PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
d = json.loads(os.environ["JSON_OUT"])
checks = {c["name"]: c for c in d["checks"]}
assert checks["Auto-start pause"]["status"] == "fail", checks
assert checks["Auto-start pause"]["detail"].endswith(os.environ["WANT"]), checks["Auto-start pause"]
PY
  then
    echo "(g) --doctor --json regular marker failed: rc=$rc err=$(cat "$ra_dir/doc_reg.err") out=[$js_out]"
    return 1
  fi

  # Symlinked pause marker (pointing to an existing regular file) keeps PAUSE_RESUME without --resume-autostart.
  rm -f -- "$ra_marker"
  : >"$ra_dir/sym-target"
  ln -s "$ra_dir/sym-target" "$ra_marker"
  rc=0
  out="$(KERNEL_CMDLINE_FILE="$ra_empty_cmdline" run_doctor_cmd --doctor 2>&1)" || rc=$?
  if [[ $rc -ne 1 || -e "$doctor_dir/sudo.log" ||
    "$out" != *"Auto-start pause: FAIL"* ||
    "$out" != *"then resume: rm ~/.config/lightxdm/no-autostart)"* ||
    "$out" == *"--resume-autostart"* ]]; then
    echo "(g) --doctor symlinked marker (x11) failed: rc=$rc out=[$out]"
    return 1
  fi
  rc=0
  js_out="$(KERNEL_CMDLINE_FILE="$ra_empty_cmdline" run_doctor_cmd --doctor --json 2>"$ra_dir/doc_sym.err")" || rc=$?
  if [[ $rc -ne 1 || -s "$ra_dir/doc_sym.err" || -e "$doctor_dir/sudo.log" ]] ||
    ! JSON_OUT="$js_out" PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
d = json.loads(os.environ["JSON_OUT"])
checks = {c["name"]: c for c in d["checks"]}
assert checks["Auto-start pause"]["status"] == "fail", checks
detail = checks["Auto-start pause"]["detail"]
assert detail.endswith("then resume: rm ~/.config/lightxdm/no-autostart"), detail
assert "--resume-autostart" not in detail, detail
PY
  then
    echo "(g) --doctor --json symlinked marker failed: rc=$rc err=$(cat "$ra_dir/doc_sym.err") out=[$js_out]"
    return 1
  fi
  : >"$doctor_home/.config/lightxdm/session-journal"
  rc=0
  out="$(KERNEL_CMDLINE_FILE="$ra_empty_cmdline" run_doctor_cmd --doctor 2>&1)" || rc=$?
  if [[ $rc -ne 1 || -e "$doctor_dir/sudo.log" ||
    "$out" != *"Auto-start pause: FAIL"* ||
    "$out" != *"then resume: rm ~/.config/lightxdm/no-autostart)"* ||
    "$out" == *"--resume-autostart"* ]]; then
    echo "(g) --doctor symlinked marker (journal) failed: rc=$rc out=[$out]"
    return 1
  fi

  # --help and bash completion expose --resume-autostart dynamically.
  help_out="$(bash "$REPO_ROOT/install.sh" --help 2>&1)" || { echo "--help failed"; return 1; }
  if [[ "$help_out" != *$'\n'"  --resume-autostart "* || "$help_out" != *"[--resume-autostart [--dry-run]]"* ]]; then
    echo "--help missing --resume-autostart"
    return 1
  fi
  comp_out="$(
    export HOME="$doctor_home" LIGHTXDM_DIR="$REPO_ROOT" PATH="$REPO_ROOT/bin:$PATH"
    # shellcheck source=completions/bash/lightxdm-install disable=SC1091
    source "$REPO_ROOT/completions/bash/lightxdm-install"
    COMP_WORDS=(lightxdm-install --re)
    COMP_CWORD=1
    _lightxdm_complete lightxdm-install
    printf '%s\n' "${COMPREPLY[*]}"
  )" || { echo "bash completion failed"; return 1; }
  if [[ "$comp_out" != "--recover --resume-autostart" ]]; then
    echo "bash completion missed --resume-autostart: got [$comp_out]"
    return 1
  fi
)
if ra_out="$(resume_autostart_case 2>&1)"; then
  pass "install.sh --resume-autostart validates the active launcher, clears pause marker and counters without rewriting dotfiles, refuses unsafe/root/broken cases, and appears in --doctor pause advice"
else
  fail "install.sh --resume-autostart: $ra_out"
fi
rm -rf "$TMP_DIR/resume_autostart_case"

# ---------------------------------------------------------------------------
# install.sh --doctor directs broken/missing session dotfiles to --recover
# ---------------------------------------------------------------------------
doctor_hints_ok=1
doctor_hints_report=""

# Missing ~/.wayland-session (Wayland de=gnome)
reset_doctor_gnome_fixture
rm -f "$doctor_home/.wayland-session"
doc_rc=0
doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 1 || "$doc_out" != *"Session launcher: FAIL"* || "$doc_out" != *"--recover"* || "$doc_out" == *"--update"* || "$doc_out" == *"lightxdm-update"* ]]; then
  doctor_hints_ok=0
  doctor_hints_report+=" missing-wl rc=$doc_rc out=[$doc_out];"
fi

# Broken symlink ~/.wayland-session
reset_doctor_gnome_fixture
rm -f "$doctor_home/.wayland-session"
ln -s /nonexistent "$doctor_home/.wayland-session"
doc_rc=0
doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 1 || "$doc_out" != *"broken symlink"* || "$doc_out" != *"--recover"* || "$doc_out" == *"--update"* || "$doc_out" == *"lightxdm-update"* ]]; then
  doctor_hints_ok=0
  doctor_hints_report+=" broken-wl-symlink rc=$doc_rc out=[$doc_out];"
fi

# Broken symlink and missing ~/.xinitrc (X11 de=xfce)
reset_doctor_gnome_fixture
rm -f "$doctor_home/.wayland-session" "$doctor_etc/lightxdm/pam-keyring" "$doctor_etc/lightxdm/gnome-session-type.conf"
cat >"$doctor_etc/pam.d/login" <<'EOF'
#%PAM-1.0
auth       include      system-local-login
session    include      system-local-login
EOF
printf 'de=xfce\nno_packages=1\n' >"$doctor_state/lightxdm/install-choices"
ln -s /nonexistent "$doctor_home/.xinitrc"
doc_rc=0
doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 1 || "$doc_out" != *"broken symlink"* || "$doc_out" != *"--recover"* || "$doc_out" == *"--update"* || "$doc_out" == *"lightxdm-update"* ]]; then
  doctor_hints_ok=0
  doctor_hints_report+=" broken-xi-symlink rc=$doc_rc out=[$doc_out];"
fi

rm -f "$doctor_home/.xinitrc"
doc_rc=0
doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 1 || "$doc_out" != *"missing"* || "$doc_out" != *"de=xfce"* || "$doc_out" != *"--recover"* || "$doc_out" == *"--update"* || "$doc_out" == *"lightxdm-update"* ]]; then
  doctor_hints_ok=0
  doctor_hints_report+=" missing-xi rc=$doc_rc out=[$doc_out];"
fi

# A directory at ~/.xinitrc is not a regular file, not missing: --recover cannot back it up in place
mkdir "$doctor_home/.xinitrc"
doc_rc=0
doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
rmdir "$doctor_home/.xinitrc"
if [[ $doc_rc -ne 1 || "$doc_out" != *"Session launcher: FAIL ($doctor_home/.xinitrc is not a regular file — move it aside"* ||
  "$doc_out" == *"missing $doctor_home/.xinitrc for de=xfce"* ]]; then
  doctor_hints_ok=0
  doctor_hints_report+=" dir-xi rc=$doc_rc out=[$doc_out];"
fi

# A directory at ~/.wayland-session (Wayland de=gnome) is not a regular file, not missing
reset_doctor_gnome_fixture
rm -f "$doctor_home/.wayland-session"
mkdir "$doctor_home/.wayland-session"
doc_rc=0
doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 1 || "$doc_out" != *"Session launcher: FAIL ($doctor_home/.wayland-session is not a regular file — move it aside"* ||
  "$doc_out" == *"missing $doctor_home/.wayland-session for de=gnome"* ]]; then
  doctor_hints_ok=0
  doctor_hints_report+=" dir-wl rc=$doc_rc out=[$doc_out];"
fi

# Stripped and missing ~/.bash_profile
reset_doctor_gnome_fixture
printf '# empty\n' >"$doctor_home/.bash_profile"
doc_rc=0
doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 1 || "$doc_out" != *"Login shell auto-start: FAIL"* || "$doc_out" != *"--recover"* || "$doc_out" == *"--update"* || "$doc_out" == *"lightxdm-update"* ]]; then
  doctor_hints_ok=0
  doctor_hints_report+=" stripped-bash-profile rc=$doc_rc out=[$doc_out];"
fi
if [[ "$(grep -F 'Login shell auto-start:' <<<"$doc_out" || true)" != "Login shell auto-start: FAIL ("*"install.sh --recover)" ]]; then
  doctor_hints_ok=0
  doctor_hints_report+=" saved-de-plain-recover out=[$doc_out];"
fi

rm -f "$doctor_home/.bash_profile"
doc_rc=0
doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 1 || "$doc_out" != *"Login shell auto-start: FAIL"* || "$doc_out" != *"--recover"* || "$doc_out" == *"--update"* || "$doc_out" == *"lightxdm-update"* ]]; then
  doctor_hints_ok=0
  doctor_hints_report+=" missing-bash-profile rc=$doc_rc out=[$doc_out];"
fi

# No saved desktop: plain --recover would exit "No saved install choices", so the hints name --de
# (bash) or drop --fix for --setup-shell (outdated zsh block)
reset_doctor_gnome_fixture
rm -f "$doctor_state/lightxdm/install-choices" "$doctor_home/.wayland-session"
cp "$REPO_ROOT/dotfiles/.xinitrc-xfce" "$doctor_home/.xinitrc"
printf '# empty\n' >"$doctor_home/.bash_profile"
doc_rc=0
doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 1 || "$(grep -F 'Login shell auto-start:' <<<"$doc_out" || true)" != "Login shell auto-start: FAIL ("*"install.sh --recover --de <id>)" ]]; then
  doctor_hints_ok=0
  doctor_hints_report+=" no-saved-de-recover rc=$doc_rc out=[$doc_out];"
fi
printf '# >>> lightXDM TTY1 auto-start >>>\nexec startx\n# <<< lightXDM TTY1 auto-start <<<\n' >"$doctor_home/.zprofile"
doc_out="$(FAKE_SHELL=/usr/bin/zsh run_doctor_cmd --doctor 2>&1)" || true
if [[ "$(grep -F 'Login shell auto-start:' <<<"$doc_out" || true)" != "Login shell auto-start: WARN ("*"is outdated — refresh with: "*"install.sh --setup-shell zsh)" ]]; then
  doctor_hints_ok=0
  doctor_hints_report+=" no-saved-de-outdated-zsh out=[$doc_out];"
fi

if [[ $doctor_hints_ok -eq 1 ]]; then
  pass "install.sh --doctor directs broken/missing session dotfiles and stripped ~/.bash_profile to --recover"
else
  fail "install.sh --doctor repair hints:$doctor_hints_report"
fi

# ---------------------------------------------------------------------------
# install.sh --doctor preserves --keyring kwallet on custom sessions and avoids duplicate symlink ok output
# ---------------------------------------------------------------------------
doctor_diag_ok=1
doctor_diag_report=""

# 1) Custom desktop installed with kwallet gets --keyring kwallet in .pacnew and missing-kwallet hints
reset_doctor_gnome_fixture
rm -f "$doctor_home/.wayland-session" "$doctor_etc/lightxdm/gnome-session-type.conf"
printf 'de=customwm\nno_packages=1\n' >"$doctor_state/lightxdm/install-choices"
printf '#!/bin/bash\nexec startxfce4\n' >"$doctor_home/.config/lightxdm/.wayland-session-customwm"
cp "$doctor_home/.config/lightxdm/.wayland-session-customwm" "$doctor_home/.wayland-session"
chmod 755 "$doctor_home/.wayland-session"
printf 'kwallet\n' >"$doctor_etc/lightxdm/pam-keyring"
cat >"$doctor_etc/pam.d/login" <<'EOF'
#%PAM-1.0
# updated pambase
auth       include      system-local-login
session    include      system-local-login
EOF
: >"$doctor_etc/pam.d/login.pacnew"
doc_rc=0
doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 1 ||
  "$doc_out" != *"PAM .pacnew: FAIL"* ||
  "$doc_out" != *"PAM keyring: FAIL"* ||
  "$doc_out" != *"--pam-only --de customwm --keyring kwallet"* ]]; then
  doctor_diag_ok=0
  doctor_diag_report+=" custom-kwallet-pacnew rc=$doc_rc out=[$doc_out];"
fi

# 2) Partial kwallet PAM lines without pam-keyring state file still include --keyring kwallet for custom id
rm -f "$doctor_etc/pam.d/login.pacnew" "$doctor_etc/lightxdm/pam-keyring"
cat >"$doctor_etc/pam.d/login" <<'EOF'
#%PAM-1.0
auth       include      system-local-login
auth       optional   pam_kwallet5.so
session    include      system-local-login
EOF
doc_rc=0
doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 1 || "$doc_out" != *"partial keyring PAM lines"* || "$doc_out" != *"--pam-only --de customwm --keyring kwallet"* ]]; then
  doctor_diag_ok=0
  doctor_diag_report+=" partial-kwallet rc=$doc_rc out=[$doc_out];"
fi

# 3) Built-in plasma missing kwallet PAM lines emits --pam-only --de plasma without --keyring
printf 'de=plasma\nno_packages=1\n' >"$doctor_state/lightxdm/install-choices"
mv "$doctor_home/.gpg-agent-gnome" "$doctor_home/.gpg-agent-kwallet"
printf 'kwallet\n' >"$doctor_etc/lightxdm/pam-keyring"
cat >"$doctor_etc/pam.d/login" <<'EOF'
#%PAM-1.0
auth       include      system-local-login
session    include      system-local-login
EOF
cp "$REPO_ROOT/dotfiles/.wayland-session-plasma" "$doctor_home/.wayland-session"
chmod 755 "$doctor_home/.wayland-session"
mkdir -p "$doctor_root/usr/lib"
printf '#!/usr/bin/env bash\nexit 0\n' >"$doctor_root/usr/lib/plasma-dbus-run-session-if-needed"
printf '#!/usr/bin/env bash\nexit 0\n' >"$doctor_root/usr/bin/startplasma-wayland"
chmod +x "$doctor_root/usr/lib/plasma-dbus-run-session-if-needed" "$doctor_root/usr/bin/startplasma-wayland"
doc_rc=0
doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 1 || "$doc_out" != *"--pam-only --de plasma)"* || "$doc_out" == *"--keyring"* ]]; then
  doctor_diag_ok=0
  doctor_diag_report+=" builtin-plasma-no-keyring rc=$doc_rc out=[$doc_out];"
fi

# 4) Valid ~/.xinitrc symlink emits only WARN (never contradictory Session launcher: ok) and directory symlinks FAIL
reset_doctor_gnome_fixture
rm -f "$doctor_home/.wayland-session" "$doctor_etc/lightxdm/pam-keyring" "$doctor_etc/lightxdm/gnome-session-type.conf"
cat >"$doctor_etc/pam.d/login" <<'EOF'
#%PAM-1.0
auth       include      system-local-login
session    include      system-local-login
EOF
printf 'de=xfce\nno_packages=1\n' >"$doctor_state/lightxdm/install-choices"
cp "$REPO_ROOT/dotfiles/.xinitrc-xfce" "$doctor_home/real-xinitrc"
ln -s "$doctor_home/real-xinitrc" "$doctor_home/.xinitrc"
doc_rc=0
doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 0 || "$doc_out" != *"Session launcher: WARN"* || "$doc_out" == *"Session launcher: ok"* || "$doc_out" != *"Doctor: PASS (0 issue(s), 1 warning(s))"* ]]; then
  doctor_diag_ok=0
  doctor_diag_report+=" valid-xi-symlink rc=$doc_rc out=[$doc_out];"
fi

rm -f "$doctor_home/.xinitrc"
mkdir -p "$doctor_home/dir-launcher"
ln -s "$doctor_home/dir-launcher" "$doctor_home/.xinitrc"
doc_rc=0
doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 1 || "$doc_out" != *"symlink to a non-regular file"* || "$doc_out" == *"Session launcher: ok"* ]]; then
  doctor_diag_ok=0
  doctor_diag_report+=" dir-xi-symlink rc=$doc_rc out=[$doc_out];"
fi

# 5) Built-in desktops with mismatched pam-keyring or partial foreign PAM lines warn accurately without contradictory --pam-only hints
reset_doctor_gnome_fixture
mv "$doctor_home/.gpg-agent-gnome" "$doctor_home/.gpg-agent-kwallet"
rm -f "$doctor_home/.wayland-session" "$doctor_etc/lightxdm/gnome-session-type.conf"
printf 'de=plasma\nno_packages=1\n' >"$doctor_state/lightxdm/install-choices"
cp "$REPO_ROOT/dotfiles/.wayland-session-plasma" "$doctor_home/.wayland-session"
chmod 755 "$doctor_home/.wayland-session"
mkdir -p "$doctor_root/usr/lib"
printf '#!/usr/bin/env bash\nexit 0\n' >"$doctor_root/usr/lib/plasma-dbus-run-session-if-needed"
printf '#!/usr/bin/env bash\nexit 0\n' >"$doctor_root/usr/bin/startplasma-wayland"
chmod +x "$doctor_root/usr/lib/plasma-dbus-run-session-if-needed" "$doctor_root/usr/bin/startplasma-wayland"
: >"$doctor_root/usr/lib/security/pam_kwallet5.so"
printf 'gnome\n' >"$doctor_etc/lightxdm/pam-keyring"
cat >"$doctor_etc/pam.d/login" <<'EOF'
#%PAM-1.0
auth       include      system-local-login
session    include      system-local-login
EOF
doc_rc=0
doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 1 || "$doc_out" != *"PAM keyring state: WARN"* ||
  "$doc_out" != *"PAM keyring: FAIL (expected kwallet5 lines for de=plasma missing"* ||
  "$doc_out" != *"--pam-only --de plasma)"* ||
  "$doc_out" == *"recorded gnome keyring lines missing"* ||
  "$doc_out" == *"--keyring"* ]]; then
  doctor_diag_ok=0
  doctor_diag_report+=" plasma-mismatch-missing-kwallet rc=$doc_rc out=[$doc_out];"
fi

cat >"$doctor_etc/pam.d/login" <<EOF
#%PAM-1.0
auth       include      system-local-login
$PAM_KWALLET_AUTH
session    include      system-local-login
$PAM_KWALLET_SESSION
EOF
doc_rc=0
doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 0 || "$doc_out" != *"PAM keyring state: WARN"* ||
  "$doc_out" != *"PAM keyring: ok"* ||
  "$doc_out" == *"PAM keyring: FAIL"* ]]; then
  doctor_diag_ok=0
  doctor_diag_report+=" plasma-mismatch-has-kwallet rc=$doc_rc out=[$doc_out];"
fi

rm -f "$doctor_etc/lightxdm/pam-keyring"
cat >"$doctor_etc/pam.d/login" <<EOF
#%PAM-1.0
auth       include      system-local-login
$PAM_GNOME_KEYRING_AUTH
session    include      system-local-login
EOF
doc_rc=0
doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 0 || "$doc_out" != *"PAM foreign keyring: WARN (partial gnome PAM lines"* ||
  "$doc_out" == *"PAM keyring: FAIL"* || "$doc_out" == *"--pam-only"* ]]; then
  doctor_diag_ok=0
  doctor_diag_report+=" plasma-partial-foreign-gnome rc=$doc_rc out=[$doc_out];"
fi

reset_doctor_gnome_fixture
rm -f "$doctor_home/.wayland-session" "$doctor_etc/lightxdm/gnome-session-type.conf"
printf 'de=xfce\nno_packages=1\n' >"$doctor_state/lightxdm/install-choices"
cp "$REPO_ROOT/dotfiles/.xinitrc-xfce" "$doctor_home/.xinitrc"
printf 'kwallet\n' >"$doctor_etc/lightxdm/pam-keyring"
cat >"$doctor_etc/pam.d/login" <<'EOF'
#%PAM-1.0
auth       include      system-local-login
session    include      system-local-login
EOF
doc_rc=0
doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 1 || "$doc_out" != *"PAM keyring state: WARN"* ||
  "$doc_out" != *"PAM keyring: FAIL (expected gnome keyring lines for de=xfce missing"* ||
  "$doc_out" != *"--pam-only --de xfce)"* ||
  "$doc_out" == *"recorded kwallet5 lines missing"* ||
  "$doc_out" == *"--keyring"* ]]; then
  doctor_diag_ok=0
  doctor_diag_report+=" xfce-mismatch-missing-gnome rc=$doc_rc out=[$doc_out];"
fi

if [[ $doctor_diag_ok -eq 1 ]]; then
  pass "install.sh --doctor preserves --keyring kwallet hints for custom sessions and diagnoses X11/directory symlink launchers cleanly"
else
  fail "install.sh --doctor custom kwallet/symlink diagnostics:$doctor_diag_report"
fi

# ---------------------------------------------------------------------------
# preserve_dotfile / dotfile_unchanged unreadable-file safety and run_recover parent-symlink guards
# ---------------------------------------------------------------------------
dot_guard_ok=1
dot_guard_report=""

if [[ $EUID -ne 0 ]]; then
  # 1) Unreadable dotfile in --recover fails cleanly with actionable message and leaves target intact
  reset_doctor_gnome_fixture
  printf '# secret bash_profile\n' >"$doctor_home/.bash_profile"
  chmod 000 "$doctor_home/.bash_profile"
  rec_rc=0
  rec_out="$(run_doctor_cmd --recover 2>&1)" || rec_rc=$?
  chmod 644 "$doctor_home/.bash_profile"
  if [[ $rec_rc -ne 1 || "$rec_out" != *"Cannot read $doctor_home/.bash_profile to preserve it"* ||
    "$(cat "$doctor_home/.bash_profile")" != "# secret bash_profile" ]]; then
    dot_guard_ok=0
    dot_guard_report+=" unreadable-target rc=$rec_rc out=[$rec_out];"
  fi

  # 1b) --recover --dry-run stops on an unreadable dotfile with the same message instead of previewing it, and
  # the command it names, pasted as printed, lets the next dry run preview the file
  reset_doctor_gnome_fixture
  rec_dot="$doctor_home/.gpg-agent-gnome"
  printf '# private helper\n' >"$rec_dot"
  chmod 000 "$rec_dot"
  printf -v rec_fix_want 'chmod u+r -- %q' "$rec_dot"
  printf -v rec_msg 'Cannot read %s to preserve it; fix permissions on %s (chmod u+r -- %q) and re-run.' "$rec_dot" "$rec_dot" "$rec_dot"
  rec_rc=0
  rec_out="$(run_doctor_cmd --recover --dry-run 2>&1)" || rec_rc=$?
  rec_fix="${rec_out##*"fix permissions on $rec_dot ("}"
  rec_fix="${rec_fix%%") and re-run."*}"
  rec_fix_rc=1 rec_after_rc=1 rec_after=""
  if [[ "$rec_fix" == "$rec_fix_want" ]]; then
    rec_fix_rc=0
    eval "$rec_fix" || rec_fix_rc=$?
    rec_after_rc=0
    rec_after="$(run_doctor_cmd --recover --dry-run 2>&1)" || rec_after_rc=$?
  fi
  chmod 644 "$rec_dot"
  if [[ $rec_rc -ne 1 || "$rec_out" == *"Dotfile: $rec_dot"* || "$rec_out" != *"$rec_msg"* ||
    $rec_fix_rc -ne 0 || $rec_after_rc -ne 0 || "$rec_after" != *"Dotfile: $rec_dot"* ]]; then
    dot_guard_ok=0
    dot_guard_report+=" unreadable-target-dry-run rc=$rec_rc fix=[$rec_fix] fix-rc=$rec_fix_rc after-rc=$rec_after_rc out=[$rec_out] after=[$rec_after];"
  fi

  # 1c) A dotfile directory lightXDM cannot search (600) or write (500), or with no ~/.config/autostart
  # such a ~/.config, stops the dry runs and the live --recover with one message naming it, before the
  # live run writes there (no raw shell error). Start with no ~/.config/autostart; the mode
  # goes back before each reset (rm -rf).
  dot_dir="$doctor_home/.config/autostart"
  printf -v dot_dir_msg 'Cannot search or write %s for %s/lightxdm-gpg-agent-tty.desktop; fix permissions on %s (chmod u+rwx -- %q) and re-run.' \
    "$dot_dir" "$dot_dir" "$dot_dir" "$dot_dir"
  for dot_dir_at in "$dot_dir" "$doctor_home/.config"; do
    printf -v dot_dir_at_msg 'Cannot search or write %s for %s/lightxdm-gpg-agent-tty.desktop; fix permissions on %s (chmod u+rwx -- %q) and re-run.' \
      "$dot_dir_at" "$dot_dir" "$dot_dir_at" "$dot_dir_at"
    for dot_dir_mode in 600 500; do
      reset_doctor_gnome_fixture
      rm -rf "$dot_dir"
      mkdir -p "$dot_dir_at"
      chmod "$dot_dir_mode" "$dot_dir_at"
      for dot_dir_args in "--recover --dry-run" "--dry-run --de xfce --no-packages" "--recover"; do
        rec_rc=0
        # shellcheck disable=SC2086 # intentional word splitting over literal flag combinations
        rec_out="$(run_doctor_cmd $dot_dir_args 2>&1)" || rec_rc=$?
        if [[ $rec_rc -ne 1 || "$rec_out" == *"Permission denied"* || "$rec_out" == *"Dotfile: $dot_dir/lightxdm-gpg-agent-tty.desktop"* ||
          "$rec_out" != *"$dot_dir_at_msg"* ]]; then
          dot_guard_ok=0
          dot_guard_report+=" unusable-dir-$dot_dir_mode [$dot_dir_at] [$dot_dir_args] rc=$rec_rc out=[$rec_out];"
        fi
      done
      chmod 755 "$dot_dir_at"
    done
  done
  # --update of an unchanged copy (refreshed) and an edited one (template beside it), and --dotfile-updates
  # accept and dismiss (which keep the pending copy), stop the same way in a read-only directory, in the
  # previews as in the live runs; so does --update when an unsearchable directory hides an installed
  # (recorded) entry, which is not gone.
  reset_doctor_gnome_fixture
  mkdir -p "$dot_dir"
  cp "$REPO_ROOT/dotfiles/lightxdm-gpg-agent-tty.desktop" "$dot_dir/"
  for dot_dir_case in update-dry-run update-live edited-update-dry-run edited-update-live accept-dry-run accept-live \
    dismiss-dry-run dismiss-live hidden-update-dry-run hidden-update-live; do
    case "$dot_dir_case" in
      edited-update-dry-run) printf '# edited\n' >>"$dot_dir/lightxdm-gpg-agent-tty.desktop" ;;
      accept-dry-run) cp "$REPO_ROOT/dotfiles/lightxdm-gpg-agent-tty.desktop" "$dot_dir/lightxdm-gpg-agent-tty.desktop.lightxdm-new" ;;
      hidden-update-dry-run) sha256sum <"$REPO_ROOT/dotfiles/lightxdm-gpg-agent-tty.desktop" |
        awk '{print $1 "  .config/autostart/lightxdm-gpg-agent-tty.desktop"}' >"$doctor_state/lightxdm/installed-dotfiles" ;;
    esac
    chmod 500 "$dot_dir"
    [[ "$dot_dir_case" != hidden-* ]] || chmod 600 "$dot_dir"
    rec_rc=0
    case "$dot_dir_case" in
      *update-dry-run) rec_out="$(run_doctor_cmd --update --dry-run 2>&1)" || rec_rc=$? ;;
      *update-live)
        # run_doctor_cmd's sudo fails before a live --update reaches the dotfiles: run that step directly.
        # shellcheck disable=SC2016 # expand inside the child shell
        rec_out="$(HOME="$doctor_home" XDG_STATE_HOME="$doctor_state" UPDATE_RUN=1 bash -c 'source "$1/install.sh" &&
          copy_dotfile 0 644 "$1/dotfiles/lightxdm-gpg-agent-tty.desktop" "$2"' _ "$REPO_ROOT" "$dot_dir/lightxdm-gpg-agent-tty.desktop" 2>&1)" || rec_rc=$?
        ;;
      accept-dry-run) rec_out="$(run_doctor_cmd --dotfile-updates accept --dry-run 2>&1)" || rec_rc=$? ;;
      accept-live) rec_out="$(run_doctor_cmd --dotfile-updates accept 2>&1)" || rec_rc=$? ;;
      dismiss-dry-run) rec_out="$(run_doctor_cmd --dotfile-updates dismiss --dry-run 2>&1)" || rec_rc=$? ;;
      dismiss-live) rec_out="$(run_doctor_cmd --dotfile-updates dismiss 2>&1)" || rec_rc=$? ;;
    esac
    chmod 755 "$dot_dir"
    if [[ $rec_rc -ne 1 || "$rec_out" != *"$dot_dir_msg"* || "$rec_out" == *"Permission denied"* ||
      "$rec_out" == *"Dotfile: $dot_dir/lightxdm-gpg-agent-tty.desktop"* || "$rec_out" == *"Would adopt"* ||
      "$rec_out" == *"Would dismiss"* || ( "$dot_dir_case" == dismiss-* && ! -f "$dot_dir/lightxdm-gpg-agent-tty.desktop.lightxdm-new" ) ]]; then
      dot_guard_ok=0
      dot_guard_report+=" dir-$dot_dir_case rc=$rec_rc out=[$rec_out];"
    fi
  done
  # ...but with that record, an entry gone from a read-only directory stays removed, as nothing is written.
  rm -f "$dot_dir"/lightxdm-gpg-agent-tty.desktop*
  chmod 500 "$dot_dir"
  rec_rc=0
  rec_out="$(run_doctor_cmd --update --dry-run 2>&1)" || rec_rc=$?
  chmod 755 "$dot_dir"
  if [[ $rec_rc -ne 0 || "$rec_out" != *"Dotfile: $dot_dir/lightxdm-gpg-agent-tty.desktop (stays removed: --update)"* ]]; then
    dot_guard_ok=0
    dot_guard_report+=" dir-removed-update-dry-run rc=$rec_rc out=[$rec_out];"
  fi

  # 2) Unreadable .lightxdm.bak does not crash preserve_dotfile; user edit is saved to .lightxdm-edited
  reset_doctor_gnome_fixture
  printf '# original backup\n' >"$doctor_home/.wayland-session.lightxdm.bak"
  chmod 000 "$doctor_home/.wayland-session.lightxdm.bak"
  printf '#!/bin/bash\n# edited launcher\n' >"$doctor_home/.wayland-session"
  chmod 755 "$doctor_home/.wayland-session"
  rec_rc=0
  rec_out="$(run_doctor_cmd --recover 2>&1)" || rec_rc=$?
  chmod 644 "$doctor_home/.wayland-session.lightxdm.bak"
  if [[ $rec_rc -ne 0 || ! -e "$doctor_home/.wayland-session.lightxdm-edited" ||
    "$(cat "$doctor_home/.wayland-session.lightxdm.bak")" != "# original backup" ]]; then
    dot_guard_ok=0
    dot_guard_report+=" unreadable-backup rc=$rec_rc out=[$rec_out];"
  fi

  # 3) dotfile_unchanged treats unreadable dotfile as modified without leaking Permission denied stderr
  unr_upd_home="$doctor_dir/unreadable_upd_home"
  mkdir -p "$unr_upd_home"
  printf '#!/bin/bash\n# locked\n' >"$unr_upd_home/.wayland-session"
  chmod 000 "$unr_upd_home/.wayland-session"
  unr_err="$doctor_dir/unreadable_upd.err"
  unr_rc=0
  env \
    HOME="$unr_upd_home" \
    XDG_STATE_HOME="$doctor_dir/unreadable_state" \
    UPDATE_RUN=1 \
    bash -s "$REPO_ROOT" "$unr_upd_home" >/dev/null 2>"$unr_err" <<'EOF' || unr_rc=$?
      set -euo pipefail
      # shellcheck source=/dev/null
      source "$1/install.sh"
      copy_dotfile 0 755 "$1/dotfiles/.wayland-session-gnome" "$2/.wayland-session"
EOF
  chmod 644 "$unr_upd_home/.wayland-session"
  unr_err_text="$(cat "$unr_err" 2>/dev/null || true)"
  if [[ $unr_rc -ne 0 || "$unr_err_text" == *"Permission denied"* || "$unr_err_text" != *"has your own edits"* || ! -f "$unr_upd_home/.wayland-session.lightxdm-new" ]]; then
    dot_guard_ok=0
    dot_guard_report+=" dotfile-unchanged-unreadable rc=$unr_rc err=$unr_err_text;"
  fi
fi

# 4) run_recover refuses symlinked ~/.config and default ~/.local/state parent paths
rec_sym_home="$doctor_dir/rec_sym_home"
rec_outside="$doctor_dir/rec_outside"
mkdir -p "$rec_sym_home/.config_target/autostart" "$rec_sym_home/.local_target/state/lightxdm" "$rec_outside"
ln -s "$rec_outside" "$rec_sym_home/.config"
mkdir -p "$rec_outside/autostart"
: >"$rec_outside/autostart/lightxdm-gpg-agent-tty.desktop.lightxdm-new"
ln -s "$rec_sym_home/.local_target" "$rec_sym_home/.local"
printf '100\n' >"$rec_sym_home/.local_target/state/lightxdm/startx-attempts"
rec_rc=0
rec_out="$(
  env -u SUDO_USER -u XDG_STATE_HOME HOME="$rec_sym_home" PATH="$doctor_bin:/usr/bin:/bin" \
    bash "$REPO_ROOT/install.sh" --recover --de xfce 2>&1
)" || rec_rc=$?
if [[ $rec_rc -ne 0 ||
  -e "$rec_outside/autostart/lightxdm-gpg-agent-tty.desktop" ||
  ! -e "$rec_outside/autostart/lightxdm-gpg-agent-tty.desktop.lightxdm-new" ||
  ! -e "$rec_sym_home/.local_target/state/lightxdm/startx-attempts" ||
  "$rec_out" != *"Refusing to modify $rec_sym_home/.config/autostart/lightxdm-gpg-agent-tty.desktop.lightxdm-new"* ||
  "$rec_out" != *"Refusing to clear $rec_sym_home/.local/state/lightxdm/startx-attempts"* ]]; then
  dot_guard_ok=0
  dot_guard_report+=" recover-parent-symlinks rc=$rec_rc out=[$rec_out];"
fi

# 5) --doctor rejects symlinked ~/.local and custom XDG_STATE_HOME ancestor dirs and, like --fix, names them
reset_doctor_gnome_fixture
printf 'de=xfce\nno_packages=1\n' >"$rec_sym_home/.local_target/state/lightxdm/install-choices"
printf '%s  .xinitrc\n' "$(sha256sum <"$REPO_ROOT/dotfiles/.xinitrc-xfce" | awk '{print $1}')" >"$rec_sym_home/.local_target/state/lightxdm/installed-dotfiles"
doc_rc=0
doc_out="$(
  env -u SUDO_USER -u XDG_STATE_HOME HOME="$rec_sym_home" SESSION_ROOT="$doctor_root" \
    LOGIN_FILE="$doctor_etc/pam.d/login" GNOME_SESSION_TYPE_DEST="$doctor_etc/lightxdm/gnome-session-type.conf" \
    PAM_KEYRING_STATE="$doctor_etc/lightxdm/pam-keyring" PAM_LOGIN_BASE_STATE="$doctor_etc/lightxdm/pam-login-base" \
    DM_STATE_FILE="$doctor_etc/lightxdm/disabled-display-managers" DISPLAY_MANAGER_LINK="$doctor_etc/systemd/system/display-manager.service" \
    AUTOLOGIN_DROPIN_DIR="$doctor_etc/getty@tty1.service.d" PATH="$doctor_bin:/usr/bin:/bin" \
    bash "$REPO_ROOT/install.sh" --doctor 2>&1
)" || doc_rc=$?
if [[ $doc_rc -ne 1 || "$doc_out" != *"Install choices: FAIL"* ||
  "$doc_out" != *"Dotfile record: FAIL ($rec_sym_home/.local is a symlink; lightXDM keeps its state only in real directories — make it a real directory, then re-run)"* ]]; then
  dot_guard_ok=0
  dot_guard_report+=" doctor-local-symlink rc=$doc_rc out=[$doc_out];"
fi
ln -s "$doctor_state" "$doctor_dir/xdg_state_sym"
doc_rc=0
doc_out="$(
  env -u SUDO_USER HOME="$doctor_home" XDG_STATE_HOME="$doctor_dir/xdg_state_sym" SESSION_ROOT="$doctor_root" \
    LOGIN_FILE="$doctor_etc/pam.d/login" GNOME_SESSION_TYPE_DEST="$doctor_etc/lightxdm/gnome-session-type.conf" \
    PAM_KEYRING_STATE="$doctor_etc/lightxdm/pam-keyring" PAM_LOGIN_BASE_STATE="$doctor_etc/lightxdm/pam-login-base" \
    DM_STATE_FILE="$doctor_etc/lightxdm/disabled-display-managers" DISPLAY_MANAGER_LINK="$doctor_etc/systemd/system/display-manager.service" \
    AUTOLOGIN_DROPIN_DIR="$doctor_etc/getty@tty1.service.d" PATH="$doctor_bin:/usr/bin:/bin" \
    bash "$REPO_ROOT/install.sh" --doctor 2>&1
)" || doc_rc=$?
fx_rc=0
fx_out="$(doctor_state="$doctor_dir/xdg_state_sym" run_doctor_cmd --fix --de gnome --dry-run 2>&1)" || fx_rc=$?
if [[ $doc_rc -ne 1 || "$doc_out" != *"Install choices: FAIL ($doctor_dir/xdg_state_sym is a symlink; lightXDM keeps its state only in real directories"* ||
  "$doc_out" != *"Dotfile record: FAIL ($doctor_dir/xdg_state_sym is a symlink; lightXDM keeps its state only in real directories — point XDG_STATE_HOME at a directory reached without symlinks, then re-run)"* ||
  $fx_rc -ne 1 || "$fx_out" != *"=> ERROR: $doctor_dir/xdg_state_sym is a symlink; lightXDM keeps its state only in real directories — point XDG_STATE_HOME at a directory reached without symlinks, then re-run."* || -e "$doctor_dir/sudo.log" ]]; then
  dot_guard_ok=0
  dot_guard_report+=" doctor-xdg-symlink rc=$doc_rc/$fx_rc out=[$doc_out] fix=[$fx_out];"
fi
rm -f "$doctor_dir/xdg_state_sym"

if [[ $dot_guard_ok -eq 1 ]]; then
  pass "preserve_dotfile, dotfile_unchanged, and --recover guard unreadable files and symlinked parent directories cleanly"
else
  fail "dotfile readability and recover symlink guards:$dot_guard_report"
fi

# dotfile_unchanged treats a dotfile it cannot hash as edited: an empty sum must not match a missing record.
sum_fail_home="$TMP_DIR/sha256sum_fail_home"
mkdir -p "$sum_fail_home"
printf '# user edit\n' >"$sum_fail_home/.bash_profile"
sum_fail_rc=0
# shellcheck disable=SC2016  # expand inside the child shell; set +e so a failing sha256sum cannot exit it
env -u XDG_STATE_HOME HOME="$sum_fail_home" bash -c 'source "$1/install.sh"; set +e; sha256sum() { return 1; }
  dotfile_unchanged "$HOME/.bash_profile" "$1/dotfiles/.bash_profile"' _ "$REPO_ROOT" >/dev/null 2>&1 || sum_fail_rc=$?
if [[ $sum_fail_rc -eq 1 ]]; then
  pass "dotfile_unchanged returns 1 when sha256sum fails on a dotfile with no record"
else
  fail "dotfile_unchanged with a failing sha256sum (rc=$sum_fail_rc, want 1)"
fi

# A symlinked $HOME: every writer follows one that root alone controls, and refuses any other before sudo or any
# write, naming the directory at fault. Only a safe destination warrants a usermod hint.
# LIGHTXDM_TRUSTED_ROOT makes the case directory stand in for / and its owner for root.
sym_home_dir="$TMP_DIR/symlinked_home"
mkdir -p "$sym_home_dir/home" "$sym_home_dir/data/u" "$sym_home_dir/bin"
chmod 755 "$sym_home_dir" "$sym_home_dir/home" "$sym_home_dir/data"
ln -s "$sym_home_dir/data/u" "$sym_home_dir/home/u"
sym_home_link="$sym_home_dir/home/u"
sym_home_top="$(readlink -f "$sym_home_dir")"
sym_home_real="$(readlink -f "$sym_home_dir/data/u")"
cat >"$sym_home_dir/bin/sudo" <<'EOF'
#!/usr/bin/env bash
printf 'sudo %s\n' "$*" >>"${SYM_HOME_SUDO_LOG:?}"
exit 1
EOF
# Records the HOME and GNUPGHOME gpgconf asks with, and derives agent-ssh-socket from GNUPGHOME.
cat >"$sym_home_dir/bin/gpgconf" <<'EOF'
#!/usr/bin/env bash
printf '%s|%s|%s\n' "$*" "$HOME" "${GNUPGHOME-unset}" >>"${SYM_HOME_GPGCONF_LOG:?}"
if [[ "${1:-}" == "--list-dirs" && "${2:-}" == "agent-ssh-socket" ]]; then
  printf '%s/S.gpg-agent.ssh\n' "${GNUPGHOME:-$HOME/.gnupg}"
fi
EOF
# Records the HOME and GNUPGHOME gpg-connect-agent asks with and answers only when GNUPGHOME matches SSH_AUTH_SOCK.
cat >"$sym_home_dir/bin/gpg-connect-agent" <<'EOF'
#!/usr/bin/env bash
printf '%s|%s|%s\n' "$*" "$HOME" "${GNUPGHOME-unset}" >>"${SYM_HOME_GPG_AGENT_LOG:?}"
if [[ "${GNUPGHOME:-$HOME/.gnupg}/S.gpg-agent.ssh" != "${SSH_AUTH_SOCK:-}" ]]; then
  exit 1
fi
printf 'D GPG_TTY=/dev/tty1\000\nD WAYLAND_DISPLAY=wayland-1\000\nOK\n'
EOF
printf '%s\n' '#!/usr/bin/env bash' 'exit 1' >"$sym_home_dir/bin/loginctl"
printf '%s\n' '#!/usr/bin/env bash' 'exit 0' >"$sym_home_dir/bin/pinentry-gnome3"
chmod +x "$sym_home_dir/bin/sudo" "$sym_home_dir/bin/gpgconf" "$sym_home_dir/bin/gpg-connect-agent" \
  "$sym_home_dir/bin/loginctl" "$sym_home_dir/bin/pinentry-gnome3"
# install.sh as testuser through the link; SYM_HOME_HOME and SYM_HOME_SEAM (empty: none) replace HOME and the seam.
run_sym_home() {
  env -u SUDO_USER HOME="${SYM_HOME_HOME:-$sym_home_link}" USER=testuser LIGHTXDM_TRUSTED_ROOT="${SYM_HOME_SEAM-$sym_home_dir}" \
    SYM_HOME_SUDO_LOG="$sym_home_dir/sudo.log" SYM_HOME_GPGCONF_LOG="$sym_home_dir/gpgconf.log" \
    SYM_HOME_GPG_AGENT_LOG="$sym_home_dir/gpg-agent.log" \
    LOGIN_FILE="${SYM_HOME_LOGIN_FILE:-$LOGIN_FILE}" PAM_KEYRING_STATE="${SYM_HOME_PAM_KEYRING_STATE:-$PAM_KEYRING_STATE}" \
    PATH="$sym_home_dir/bin:$PATH" bash "$REPO_ROOT/install.sh" "$@" 2>&1
}
sym_home_report=""
for sym_home_bad in "data g" "home o"; do
  read -r sym_home_bad_dir sym_home_bad_who <<<"$sym_home_bad"
  chmod "$sym_home_bad_who+w" "$sym_home_dir/$sym_home_bad_dir"
  for sym_home_args in "--no-packages --de i3" "--dry-run --no-packages --de i3" "--recover --de i3" "--fix" "--update" \
    "--setup-shell zsh" "--setup-shell remove" "--setup-gpg gnome" "--dotfile-updates accept" "--init-template --de dwm"; do
    sym_home_rc=0
    # shellcheck disable=SC2086 # intentional word splitting over literal flag combinations
    sym_home_out="$(run_sym_home $sym_home_args)" || sym_home_rc=$?
    if [[ $sym_home_rc -ne 1 || -e "$sym_home_dir/sudo.log" || -n "$(ls -A "$sym_home_real")" ||
      "$sym_home_out" != *"Refusing unsafe home directory: $sym_home_link is a symlink to $sym_home_real, and $sym_home_top/$sym_home_bad_dir is writable by group or others;"* ||
      ( "$sym_home_bad_dir" == home && "$sym_home_out" != *"run as root: usermod -d $sym_home_real testuser"* ) ]] ||
      { [[ "$sym_home_bad_dir" == data ]] && ! has_home_correction_advice "$sym_home_out"; }; then
      sym_home_report+=" [$sym_home_bad_who+w $sym_home_bad_dir, $sym_home_args: rc=$sym_home_rc, out=$sym_home_out]"
    fi
  done
  chmod "$sym_home_bad_who-w" "$sym_home_dir/$sym_home_bad_dir"
done
# Every directory on the way counts: one holding a second link (chain -> w/l -> data/u), one above the directory
# above the real home (deep -> a/data/u), and one a '..' returns to, where the name it leaves was looked up
# (dotdot -> a/b/../../data/u and reldotdot -> ../a/b/../../data/u); install.sh and uninstall.sh refuse each.
mkdir -p "$sym_home_dir/w" "$sym_home_dir/a/data/u" "$sym_home_dir/a/b"
chmod 755 "$sym_home_dir/w" "$sym_home_dir/a" "$sym_home_dir/a/data" "$sym_home_dir/a/b"
ln -s "$sym_home_dir/data/u" "$sym_home_dir/w/l"
ln -s "$sym_home_dir/w/l" "$sym_home_dir/home/chain"
ln -s "$sym_home_dir/a/data/u" "$sym_home_dir/home/deep"
ln -s "$sym_home_dir/a/b/../../data/u" "$sym_home_dir/home/dotdot"
ln -s ../a/b/../../data/u "$sym_home_dir/home/reldotdot"
for sym_home_case in "chain w data/u" "deep a a/data/u" "dotdot a data/u" "reldotdot a data/u"; do
  read -r sym_home_name sym_home_bad_dir sym_home_to <<<"$sym_home_case"
  chmod g+w "$sym_home_dir/$sym_home_bad_dir"
  sym_home_rc=0
  sym_home_out="$(SYM_HOME_HOME="$sym_home_dir/home/$sym_home_name" run_sym_home --dry-run --no-packages --de i3)" || sym_home_rc=$?
  sym_home_un_rc=0
  sym_home_un_out="$(LIGHTXDM_TRUSTED_ROOT="$sym_home_dir" TARGET_HOME="$sym_home_dir/home/$sym_home_name" \
    bash "$REPO_ROOT/uninstall.sh" --dry-run 2>&1)" || sym_home_un_rc=$?
  chmod g-w "$sym_home_dir/$sym_home_bad_dir"
  if [[ $sym_home_rc -ne 1 ||
    "$sym_home_out" != *" is a symlink to $sym_home_top/$sym_home_to, and $sym_home_top/$sym_home_bad_dir is writable by group or others;"* ]]; then
    sym_home_report+=" [$sym_home_name with g+w $sym_home_bad_dir: rc=$sym_home_rc, out=$sym_home_out]"
  fi
  if [[ $sym_home_un_rc -ne 1 ||
    "$sym_home_un_out" != *"Refusing symlinked target home directory: $sym_home_dir/home/$sym_home_name is a symlink to $sym_home_top/$sym_home_to, and $sym_home_top/$sym_home_bad_dir is writable by group or others;"* ||
    ( $EUID -ne 0 && "$sym_home_name" == chain && "$sym_home_un_out" != *"set TARGET_HOME=$sym_home_real."* ) ]] ||
    { [[ "$sym_home_name" == deep ]] && ! has_home_correction_advice "$sym_home_un_out"; }; then
    sym_home_report+=" [uninstall.sh $sym_home_name with g+w $sym_home_bad_dir: rc=$sym_home_un_rc, out=$sym_home_un_out]"
  fi
done
# A '..' that leaves a writable b inside a safe a is no risk, since only a writer of a could redirect b: that link
# stays trusted, and so does a plain relative one (rel -> ../data/u).
chmod 777 "$sym_home_dir/a/b"
ln -s ../data/u "$sym_home_dir/home/rel"
for sym_home_name in dotdot rel; do
  sym_home_rc=0
  sym_home_out="$(SYM_HOME_HOME="$sym_home_dir/home/$sym_home_name" run_sym_home --dry-run --no-packages --de i3)" || sym_home_rc=$?
  if [[ $sym_home_rc -ne 0 || "$sym_home_out" != *"Dotfile: $sym_home_real/.bash_profile"* ]]; then
    sym_home_report+=" [trusted $sym_home_name with mode 777 a/b: rc=$sym_home_rc, out=$sym_home_out]"
  fi
done
chmod 755 "$sym_home_dir/a/b"
# A dangling or looping link leads to no directory: the plain refusal, with no usermod remedy.
ln -s "$sym_home_dir/nowhere" "$sym_home_dir/home/dangling"
ln -s "$sym_home_dir/home/loop2" "$sym_home_dir/home/loop1"
ln -s "$sym_home_dir/home/loop1" "$sym_home_dir/home/loop2"
for sym_home_name in dangling loop1; do
  sym_home_rc=0
  sym_home_out="$(SYM_HOME_HOME="$sym_home_dir/home/$sym_home_name" run_sym_home --dry-run --no-packages --de i3)" || sym_home_rc=$?
  if [[ $sym_home_rc -ne 1 || "$sym_home_out" != *"Refusing unsafe home directory: $sym_home_dir/home/$sym_home_name"* ||
    "$sym_home_out" == *"usermod"* || "$sym_home_out" == *" is a symlink to "* ]]; then
    sym_home_report+=" [$sym_home_name: rc=$sym_home_rc, out=$sym_home_out]"
  fi
done
rm -f "$sym_home_dir/home/dangling" "$sym_home_dir/home/loop1" "$sym_home_dir/home/loop2"
if [[ $EUID -ne 0 ]]; then
  # The case directory belongs to this user. The link target must belong to
  # another UID; a rootless test environment can map / to this user.
  foreign_home=/
  [[ ! -O / && ! -w / ]] || foreign_home=/usr
  foreign_uid="$(stat -c %u -- "$foreign_home")"
  sym_home_rc=0
  sym_home_out="$(SYM_HOME_SEAM="" run_sym_home --dry-run --no-packages --de i3)" || sym_home_rc=$?
  if [[ $sym_home_rc -ne 1 || "$sym_home_out" != *", and $sym_home_top/data is owned by uid $EUID, not by root;"* ]]; then
    sym_home_report+=" [no seam: rc=$sym_home_rc, out=$sym_home_out]"
  fi
  ln -s "$foreign_home" "$sym_home_dir/home/root"
  sym_home_rc=0
  sym_home_out="$(SYM_HOME_HOME="$sym_home_dir/home/root" run_sym_home --dry-run --no-packages --de i3)" || sym_home_rc=$?
  # A writable link parent hides the ownership failure. An explicit target cannot supply its own expected UID.
  chmod g+w "$sym_home_dir/home"
  sym_home_un_rc=0
  sym_home_un_out="$(LIGHTXDM_TRUSTED_ROOT="$sym_home_dir" TARGET_HOME="$sym_home_dir/home/root" \
    bash "$REPO_ROOT/uninstall.sh" --dry-run 2>&1)" || sym_home_un_rc=$?
  # The same parent also holds a link to testuser's real home. A stale USER must not name the account to change.
  sym_home_account_rc=0
  sym_home_account_out="$(env -u TARGET_HOME HOME="$sym_home_link" USER=otheruser STUB_ID_USER=testuser \
    LIGHTXDM_TRUSTED_ROOT="$sym_home_dir" bash "$REPO_ROOT/uninstall.sh" --dry-run 2>&1)" || sym_home_account_rc=$?
  chmod g-w "$sym_home_dir/home"
  rm -f "$sym_home_dir/home/root"
  if [[ $sym_home_rc -ne 1 || "$sym_home_out" != *" is a symlink to $foreign_home, and $foreign_home is owned by uid $foreign_uid, not uid $EUID;"* ]] ||
    ! has_home_correction_advice "$sym_home_out"; then
    sym_home_report+=" [link to $foreign_home: rc=$sym_home_rc, out=$sym_home_out]"
  fi
  if [[ $sym_home_un_rc -ne 1 || "$sym_home_un_out" != *", and $sym_home_top/home is writable by group or others;"* ]] ||
    ! has_home_correction_advice "$sym_home_un_out"; then
    sym_home_report+=" [explicit target owned by another user: rc=$sym_home_un_rc, out=$sym_home_un_out]"
  fi
  if [[ $sym_home_account_rc -ne 1 || "$sym_home_account_out" != *"with testuser logged out, run as root: usermod -d $sym_home_real testuser."* ]]; then
    sym_home_report+=" [account home with stale USER: rc=$sym_home_account_rc, out=$sym_home_account_out]"
  fi
fi
if [[ -z "$sym_home_report" ]]; then
  pass "every writer refuses an unsafe home symlink before sudo or any write and recommends only a verified destination"
else
  fail "untrusted symlinked \$HOME refusal:$sym_home_report"
fi

# The same link with nothing a non-root user could change: every mode works on the real directory.
sym_home_report=""
sym_home_rc=0
sym_home_out="$(run_sym_home --dry-run --no-packages --de i3)" || sym_home_rc=$?
if [[ $sym_home_rc -ne 0 || "$sym_home_out" != *"Dotfile: $sym_home_real/.bash_profile"* || -n "$(ls -A "$sym_home_real")" ]]; then
  sym_home_report+=" [--dry-run: rc=$sym_home_rc, out=$sym_home_out]"
fi
sym_home_out="$(run_sym_home --no-packages --de i3)" || true
if [[ ! -s "$sym_home_dir/sudo.log" || "$sym_home_out" == *"Refusing unsafe home directory"* ]]; then
  sym_home_report+=" [live install does not reach sudo: out=$sym_home_out]"
fi
rm -f "$sym_home_dir/sudo.log"
# A direct check_home_dir_safe call, before main's own follow, follows the link too.
# shellcheck disable=SC2016 # expand inside the child shell
sym_home_out="$(HOME="$sym_home_link" LIGHTXDM_TRUSTED_ROOT="$sym_home_dir" bash -c 'source "$1/install.sh" && check_home_dir_safe &&
  printf "HOME=%s\n" "$HOME"' _ "$REPO_ROOT" 2>&1)" || true
if [[ "$sym_home_out" != "HOME=$sym_home_real" ]]; then
  sym_home_report+=" [check_home_dir_safe: out=$sym_home_out]"
fi
mkdir -p "$sym_home_real/.local/state/lightxdm"
printf 'de=i3\nno_packages=1\n' >"$sym_home_real/.local/state/lightxdm/install-choices"
for sym_home_args in "--update --dry-run" "--recover --dry-run" "--fix --dry-run"; do
  sym_home_rc=0
  # shellcheck disable=SC2086 # intentional word splitting over literal flag combinations
  sym_home_out="$(run_sym_home $sym_home_args)" || sym_home_rc=$?
  if [[ $sym_home_rc -ne 0 || "$sym_home_out" != *"Dotfile: $sym_home_real/"* ||
    ("$sym_home_args" == --update* && "$sym_home_out" != *"Updating with the saved choices"*) ]]; then
    sym_home_report+=" [$sym_home_args: rc=$sym_home_rc, out=$sym_home_out]"
  fi
done
sym_home_rc=0
sym_home_out="$(run_sym_home --setup-shell zsh)" || sym_home_rc=$?
if [[ $sym_home_rc -ne 0 ]] || ! grep -Fqx '# >>> lightXDM TTY1 auto-start >>>' "$sym_home_real/.zprofile"; then
  sym_home_report+=" [--setup-shell zsh: rc=$sym_home_rc, out=$sym_home_out]"
fi
sym_home_rc=0
sym_home_out="$(run_sym_home --setup-shell remove)" || sym_home_rc=$?
if [[ $sym_home_rc -ne 0 || -e "$sym_home_real/.zprofile" ]]; then
  sym_home_report+=" [--setup-shell remove: rc=$sym_home_rc, out=$sym_home_out]"
fi
sym_home_rc=0
sym_home_out="$(run_sym_home --setup-gpg gnome --dry-run)" || sym_home_rc=$?
if [[ $sym_home_rc -ne 0 || "$sym_home_out" != *"would create $sym_home_real/.gnupg/gpg-agent.conf"* ]]; then
  sym_home_report+=" [--setup-gpg --dry-run: rc=$sym_home_rc, out=$sym_home_out]"
fi
# Values under the link follow HOME to the real directory.
for sym_home_case in \
  "ZDOTDIR|.zdot|--setup-shell zsh --dry-run|would create $sym_home_real/.zdot/.zprofile" \
  "XDG_CONFIG_HOME|.config|--setup-shell fish --dry-run|would create $sym_home_real/.config/fish/config.fish" \
  "GNUPGHOME|.gnupg|--setup-gpg gnome --dry-run|would create $sym_home_real/.gnupg/gpg-agent.conf"; do
  IFS='|' read -r sym_home_var sym_home_sub sym_home_args sym_home_want <<<"$sym_home_case"
  sym_home_rc=0
  # shellcheck disable=SC2086 # intentional word splitting over literal flag combinations
  sym_home_out="$(export "$sym_home_var=$sym_home_link/$sym_home_sub" && run_sym_home $sym_home_args)" || sym_home_rc=$?
  if [[ $sym_home_rc -ne 0 || "$sym_home_out" != *"$sym_home_want"* ]]; then
    sym_home_report+=" [$sym_home_var $sym_home_args: rc=$sym_home_rc, out=$sym_home_out]"
  fi
done
sym_home_out="$(export XDG_STATE_HOME="$sym_home_link/.local/state" && run_sym_home --status)" || true
sym_home_want="$(export XDG_STATE_HOME="$sym_home_real/.local/state" && SYM_HOME_HOME="$sym_home_real" run_sym_home --status)" || true
if [[ -z "$sym_home_want" || "$sym_home_out" != "$sym_home_want" ]]; then
  sym_home_report+=" [XDG_STATE_HOME --status: out=$sym_home_out, want=$sym_home_want]"
fi
mkdir -p "$sym_home_real/.local/share/wayland-sessions"
printf '%s\n' '[Desktop Entry]' 'Name=LinkWM' 'Exec=i3' 'Type=Application' >"$sym_home_real/.local/share/wayland-sessions/linkwm.desktop"
# The user session directories come from XDG_DATA_HOME only when SESSION_ROOT is empty.
sym_home_out="$(export XDG_DATA_HOME="$sym_home_link/.local/share" && SESSION_ROOT="" run_sym_home --list-sessions)" || true
if [[ "$sym_home_out" != *"[wayland] LinkWM ($sym_home_real/.local/share/wayland-sessions/linkwm.desktop) — ready; scope: user"* ]]; then
  sym_home_report+=" [XDG_DATA_HOME --list-sessions: out=$sym_home_out]"
fi
printf '# user edit\n' >"$sym_home_real/.bash_profile"
cp "$REPO_ROOT/dotfiles/.bash_profile" "$sym_home_real/.bash_profile.lightxdm-new"
sym_home_rc=0
sym_home_out="$(run_sym_home --dotfile-updates diff)" || sym_home_rc=$?
if [[ $sym_home_rc -ne 0 || "$sym_home_out" != *"$sym_home_real/.bash_profile.lightxdm-new"* ]]; then
  sym_home_report+=" [--dotfile-updates diff: rc=$sym_home_rc, out=$sym_home_out]"
fi
sym_home_rc=0
sym_home_out="$(run_sym_home --init-template --de dwm)" || sym_home_rc=$?
if [[ $sym_home_rc -ne 0 || "$sym_home_out" != *"Created $sym_home_real/.config/lightxdm/.xinitrc-dwm"* ]]; then
  sym_home_report+=" [--init-template: rc=$sym_home_rc, out=$sym_home_out]"
fi
sym_home_out="$(run_sym_home --status)" || true
if [[ "$sym_home_out" != *"$sym_home_real/.bash_profile"* || "$sym_home_out" == *"symlinked directory"* ]]; then
  sym_home_report+=" [--status: out=$sym_home_out]"
fi
# gpg finds the session's agent from the HOME and GNUPGHOME strings: the reload asks with the session's.
sym_home_rc=0
sym_home_out="$(export GNUPGHOME="$sym_home_link/.gnupg" PINENTRY_GNOME_BIN="$sym_home_dir/bin/pinentry-gnome3" && run_sym_home --setup-gpg gnome)" || sym_home_rc=$?
if [[ $sym_home_rc -ne 0 || ! -f "$sym_home_real/.gnupg/gpg-agent.conf" ]] ||
  ! grep -Fqx -- "--kill gpg-agent|$sym_home_link|$sym_home_link/.gnupg" "$sym_home_dir/gpgconf.log"; then
  sym_home_report+=" [--setup-gpg reload: rc=$sym_home_rc, out=$sym_home_out, gpgconf=$(cat "$sym_home_dir/gpgconf.log" 2>/dev/null || true)]"
fi
if [[ -z "$sym_home_report" ]]; then
  pass "every mode follows a symlinked \$HOME root alone controls to the real directory, with the variables under it"
else
  fail "trusted symlinked \$HOME:$sym_home_report"
fi

# --verify-session's gpg-agent display check asks gpgconf and gpg-connect-agent with the session's HOME and GNUPGHOME.
if [[ $EUID -eq 0 ]]; then
  skip "--verify-session gpg-agent display check under a trusted home link (requires a non-root user)"
else
  sym_vs_report=""
  : >"$sym_home_dir/no-pam-login"
  sym_vs_before="$(ls -A "$sym_home_real")"
  : >"$sym_home_dir/gpgconf.log"
  : >"$sym_home_dir/gpg-agent.log"
  sym_vs_sock="$sym_home_link/.gnupg-custom/S.gpg-agent.ssh"
  sym_vs_rc=0
  sym_vs_out="$(
    unset XDG_SESSION_ID DISPLAY
    export GNUPGHOME="$sym_home_link/.gnupg-custom" SSH_AUTH_SOCK="$sym_vs_sock" WAYLAND_DISPLAY=wayland-1 \
      SYM_HOME_LOGIN_FILE="$sym_home_dir/no-pam-login" SYM_HOME_PAM_KEYRING_STATE="$sym_home_dir/no-pam-keyring" \
      PKCHECK_BIN=/nonexistent STUB_SYSTEMCTL_EXIT=1
    run_sym_home --verify-session
  )" || sym_vs_rc=$?
  sym_vs_gc="$(cat "$sym_home_dir/gpgconf.log")"
  sym_vs_ga="$(cat "$sym_home_dir/gpg-agent.log")"
  sym_vs_after="$(ls -A "$sym_home_real")"
  if [[ $sym_vs_rc -ne 0 || "$sym_vs_out" != *"GPG agent display: ok (startup env has WAYLAND_DISPLAY=wayland-1)"* ||
    "$sym_vs_out" == *"GPG agent display: skip"* || "$sym_vs_after" != "$sym_vs_before" ||
    -e "$sym_home_real/.gnupg-custom" || -e "$sym_home_dir/sudo.log" ||
    "$sym_vs_gc" != "--list-dirs agent-ssh-socket|$sym_home_link|$sym_home_link/.gnupg-custom" ||
    "$sym_vs_ga" != "--no-autostart GETINFO std_startup_env /bye|$sym_home_link|$sym_home_link/.gnupg-custom" ]]; then
    sym_vs_report+=" [GNUPGHOME custom: rc=$sym_vs_rc, out=$sym_vs_out, gpgconf=$sym_vs_gc, agent=$sym_vs_ga]"
  fi
  : >"$sym_home_dir/gpgconf.log"
  : >"$sym_home_dir/gpg-agent.log"
  sym_vs_rc=0
  sym_vs_out="$(
    unset XDG_SESSION_ID DISPLAY GNUPGHOME
    export SSH_AUTH_SOCK="$sym_home_link/.gnupg/S.gpg-agent.ssh" WAYLAND_DISPLAY=wayland-1 \
      SYM_HOME_LOGIN_FILE="$sym_home_dir/no-pam-login" SYM_HOME_PAM_KEYRING_STATE="$sym_home_dir/no-pam-keyring" \
      PKCHECK_BIN=/nonexistent STUB_SYSTEMCTL_EXIT=1
    run_sym_home --verify-session
  )" || sym_vs_rc=$?
  sym_vs_gc="$(cat "$sym_home_dir/gpgconf.log")"
  sym_vs_ga="$(cat "$sym_home_dir/gpg-agent.log")"
  sym_vs_after="$(ls -A "$sym_home_real")"
  if [[ $sym_vs_rc -ne 0 || "$sym_vs_out" != *"GPG agent display: ok (startup env has WAYLAND_DISPLAY=wayland-1)"* ||
    "$sym_vs_out" == *"GPG agent display: skip"* || "$sym_vs_after" != "$sym_vs_before" ||
    -e "$sym_home_dir/sudo.log" ||
    "$sym_vs_gc" != "--list-dirs agent-ssh-socket|$sym_home_link|unset" ||
    "$sym_vs_ga" != "--no-autostart GETINFO std_startup_env /bye|$sym_home_link|unset" ]]; then
    sym_vs_report+=" [GNUPGHOME unset: rc=$sym_vs_rc, out=$sym_vs_out, gpgconf=$sym_vs_gc, agent=$sym_vs_ga]"
  fi
  if [[ -z "$sym_vs_report" ]]; then
    pass "--verify-session queries gpg-agent display with the session's HOME and GNUPGHOME under a trusted home link"
  else
    fail "--verify-session gpg-agent display under trusted home link:$sym_vs_report"
  fi
fi

# Symlinked ancestors along $HOME and $TARGET_HOME follow the same trust policy as a final home link:
# writable link or destination parents and wrong destination UIDs are refused before writes, while a
# root-controlled intermediate link resolves to the real home for installer paths and uninstall previews.
anc_home_dir="$TMP_DIR/symlinked_home_ancestor"
mkdir -p "$anc_home_dir/links" "$anc_home_dir/data/u" "$anc_home_dir/etc/pam.d" "$anc_home_dir/etc/lightxdm" \
  "$anc_home_dir/etc/getty.d" "$anc_home_dir/etc/polkit" "$anc_home_dir/bin"
chmod 755 "$anc_home_dir" "$anc_home_dir/links" "$anc_home_dir/data" "$anc_home_dir/etc/lightxdm"
ln -s "$anc_home_dir/data" "$anc_home_dir/links/home_link"
anc_home_path="$anc_home_dir/links/home_link/u"
anc_home_top="$(readlink -f "$anc_home_dir")"
anc_home_real="$(readlink -f "$anc_home_dir/data/u")"
printf '%s\n' '#%PAM-1.0' 'auth include system-local-login' >"$anc_home_dir/etc/pam.d/login"
printf 'backup\n' >"$anc_home_dir/etc/pam.d/login.lightxdm.bak"
cp "$sym_home_dir/bin/sudo" "$sym_home_dir/bin/gpgconf" "$sym_home_dir/bin/pinentry-gnome3" "$anc_home_dir/bin/"

run_anc_install() {
  env -u SUDO_USER HOME="${ANC_HOME_HOME:-$anc_home_path}" USER=testuser LIGHTXDM_TRUSTED_ROOT="${ANC_HOME_SEAM-$anc_home_dir}" \
    SYM_HOME_SUDO_LOG="$anc_home_dir/sudo.log" SYM_HOME_GPGCONF_LOG="$anc_home_dir/gpgconf.log" \
    LOGIN_FILE="$anc_home_dir/etc/pam.d/login" \
    GNOME_SESSION_TYPE_DEST="$anc_home_dir/etc/lightxdm/gnome-session-type.conf" \
    PAM_KEYRING_STATE="$anc_home_dir/etc/lightxdm/pam-keyring" \
    PAM_LOGIN_BASE_STATE="$anc_home_dir/etc/lightxdm/pam-login-base" \
    DM_STATE_FILE="$anc_home_dir/etc/lightxdm/disabled-display-managers" \
    AUTOLOGIN_DROPIN_DIR="$anc_home_dir/etc/getty.d" \
    MACHINE_OWNER_FILE="$anc_home_dir/etc/lightxdm/owner-uid" \
    PATH="$anc_home_dir/bin:$PATH" bash "$REPO_ROOT/install.sh" "$@" 2>&1
}
run_anc_preflight() {
  env -i HOME="$1" USER=testuser PATH="$preflight_bin" LIGHTXDM_TRUSTED_ROOT="$anc_home_dir" \
    PREFLIGHT_SHELL=/usr/bin/zsh PREFLIGHT_PKG=xfce4-session PREFLIGHT_DM=lightdm.service \
    "${preflight_env[@]}" "$preflight_bash" "$REPO_ROOT/install.sh" "${@:2}" 2>&1
}
run_anc_uninstall() {
  env -u SUDO_USER LIGHTXDM_TRUSTED_ROOT="${ANC_HOME_SEAM-$anc_home_dir}" \
    LOGIN_FILE="$anc_home_dir/etc/pam.d/login" \
    GNOME_SESSION_TYPE_DEST="$anc_home_dir/etc/lightxdm/gnome-session-type.conf" \
    PAM_KEYRING_STATE="$anc_home_dir/etc/lightxdm/pam-keyring" \
    PAM_LOGIN_BASE_STATE="$anc_home_dir/etc/lightxdm/pam-login-base" \
    DM_STATE_FILE="$anc_home_dir/etc/lightxdm/disabled-display-managers" \
    OVERRIDE_DIR="$anc_home_dir/etc/getty.d" \
    POLKIT_RULE="$anc_home_dir/etc/polkit/49-nopasswd.rules" \
    MACHINE_OWNER_FILE="$anc_home_dir/etc/lightxdm/owner-uid" \
    bash "$REPO_ROOT/uninstall.sh" "$@" 2>&1
}

anc_refuse_report=""
for anc_bad in "links g" "data g"; do
  read -r anc_bad_dir anc_bad_who <<<"$anc_bad"
  chmod "$anc_bad_who+w" "$anc_home_dir/$anc_bad_dir"
  for anc_args in "--no-packages --de i3" "--dry-run --no-packages --de i3" "--setup-shell zsh --dry-run" \
    "--pam-only" "--login-mode password --dry-run"; do
    anc_rc=0
    # shellcheck disable=SC2086 # intentional word splitting over literal flag combinations
    anc_out="$(run_anc_install $anc_args)" || anc_rc=$?
    if [[ $anc_rc -ne 1 || -e "$anc_home_dir/sudo.log" || -n "$(ls -A "$anc_home_real")" ||
      "$anc_out" != *"Refusing unsafe home directory: $anc_home_path resolves through a symlink to $anc_home_real, and $anc_home_top/$anc_bad_dir is writable by group or others;"* ||
      ( $EUID -ne 0 && "$anc_bad_dir" == links && "$anc_out" != *"run as root: usermod -d $anc_home_real testuser"* ) ]] ||
      { [[ "$anc_bad_dir" == data ]] && ! has_home_correction_advice "$anc_out"; }; then
      anc_refuse_report+=" [install $anc_bad_who+w $anc_bad_dir, $anc_args: rc=$anc_rc, out=$anc_out]"
    fi
  done
  anc_pf_rc=0
  anc_pf_out="$(run_anc_preflight "$anc_home_path" --preflight)" || anc_pf_rc=$?
  if [[ $anc_pf_rc -ne 1 ||
    "$anc_pf_out" != *"Home directory: FAIL ($anc_home_path resolves through a symlink to $anc_home_real, and $anc_home_top/$anc_bad_dir is writable by group or others;"* ]]; then
    anc_refuse_report+=" [preflight $anc_bad_who+w $anc_bad_dir: rc=$anc_pf_rc, out=$anc_pf_out]"
  fi
  anc_un_exp_rc=0
  anc_un_exp_out="$(TARGET_HOME="$anc_home_path" run_anc_uninstall --dry-run)" || anc_un_exp_rc=$?
  if [[ $anc_un_exp_rc -ne 1 ||
    "$anc_un_exp_out" != *"Error: Refusing symlinked target home directory: $anc_home_path resolves through a symlink to $anc_home_real, and $anc_home_top/$anc_bad_dir is writable by group or others;"* ||
    ( $EUID -ne 0 && "$anc_bad_dir" == links && "$anc_un_exp_out" != *"set TARGET_HOME=$anc_home_real."* ) ]] ||
    { [[ "$anc_bad_dir" == data ]] && ! has_home_correction_advice "$anc_un_exp_out"; }; then
    anc_refuse_report+=" [uninstall explicit $anc_bad_who+w $anc_bad_dir: rc=$anc_un_exp_rc, out=$anc_un_exp_out]"
  fi
  if [[ $EUID -ne 0 ]]; then
    anc_un_rc=0
    anc_un_out="$(unset TARGET_HOME; HOME="$anc_home_path" USER=otheruser STUB_ID_USER=testuser run_anc_uninstall --dry-run)" || anc_un_rc=$?
    if [[ $anc_un_rc -ne 1 ||
      "$anc_un_out" != *"Error: Refusing symlinked target home directory: $anc_home_path resolves through a symlink to $anc_home_real, and $anc_home_top/$anc_bad_dir is writable by group or others;"* ||
      ( "$anc_bad_dir" == links && "$anc_un_out" != *"with testuser logged out, run as root: usermod -d $anc_home_real testuser."* ) ]] ||
      { [[ "$anc_bad_dir" == data ]] && ! has_home_correction_advice "$anc_un_out"; }; then
      anc_refuse_report+=" [uninstall HOME $anc_bad_who+w $anc_bad_dir: rc=$anc_un_rc, out=$anc_un_out]"
    fi
  fi
  chmod "$anc_bad_who-w" "$anc_home_dir/$anc_bad_dir"
done
ln -s "$anc_home_dir/nowhere" "$anc_home_dir/links/dangling"
anc_rc=0
anc_out="$(ANC_HOME_HOME="$anc_home_dir/links/dangling/u" run_anc_install --dry-run --no-packages --de i3)" || anc_rc=$?
anc_un_rc=0
anc_un_out="$(TARGET_HOME="$anc_home_dir/links/dangling/u" run_anc_uninstall --dry-run)" || anc_un_rc=$?
rm -f "$anc_home_dir/links/dangling"
if [[ $anc_rc -ne 1 || "$anc_out" != *"Refusing unsafe home directory: $anc_home_dir/links/dangling/u"* ||
  "$anc_out" == *"usermod"* || "$anc_out" == *"resolves through"* ||
  $anc_un_rc -ne 1 || "$anc_un_out" != "Error: Refusing symlinked target home directory: $anc_home_dir/links/dangling/u" ]]; then
  anc_refuse_report+=" [dangling ancestor: rc=$anc_rc/$anc_un_rc out=$anc_out un=$anc_un_out]"
fi
if [[ $EUID -ne 0 ]]; then
  anc_rc=0
  anc_out="$(ANC_HOME_SEAM="" run_anc_install --dry-run --no-packages --de i3)" || anc_rc=$?
  if [[ $anc_rc -ne 1 || "$anc_out" != *", and $anc_home_top/data is owned by uid $EUID, not by root;"* ]]; then
    anc_refuse_report+=" [no seam: rc=$anc_rc, out=$anc_out]"
  fi
  if [[ -d /usr && ! -O /usr ]]; then
    anc_foreign_uid="$(stat -c %u -- /usr)"
    ln -s / "$anc_home_dir/links/to_root"
    anc_rc=0
    anc_out="$(ANC_HOME_HOME="$anc_home_dir/links/to_root/usr" run_anc_install --dry-run --no-packages --de i3)" || anc_rc=$?
    anc_un_rc=0
    anc_un_out="$(unset TARGET_HOME; HOME="$anc_home_dir/links/to_root/usr" run_anc_uninstall --dry-run)" || anc_un_rc=$?
    rm -f "$anc_home_dir/links/to_root"
    if [[ $anc_rc -ne 1 ||
      "$anc_out" != *"$anc_home_dir/links/to_root/usr resolves through a symlink to /usr, and /usr is owned by uid $anc_foreign_uid, not uid $EUID;"* ]] ||
      ! has_home_correction_advice "$anc_out"; then
      anc_refuse_report+=" [wrong uid install: rc=$anc_rc, out=$anc_out]"
    fi
    if [[ $anc_un_rc -ne 1 ||
      "$anc_un_out" != *"$anc_home_dir/links/to_root/usr resolves through a symlink to /usr, and /usr is owned by uid $anc_foreign_uid, not uid $EUID;"* ]] ||
      ! has_home_correction_advice "$anc_un_out"; then
      anc_refuse_report+=" [wrong uid uninstall: rc=$anc_un_rc, out=$anc_un_out]"
    fi
  fi
fi
if [[ $can_unshare -eq 1 ]]; then
  cp "$REPO_ROOT/dotfiles/.bash_profile" "$anc_home_real/.bash_profile"
  : >"$anc_home_real/.bash_profile.lightxdm.absent"
  mkdir -p "$anc_home_dir/sudo_bin"
  cat >"$anc_home_dir/sudo_bin/getent" <<EOF
#!/usr/bin/env bash
[[ "\${1:-}" == passwd && "\${2:-}" == testuser ]] || exit 2
printf 'testuser:x:4242:4242::%s:/bin/bash\n' "$anc_home_path"
EOF
  chmod +x "$anc_home_dir/sudo_bin/getent"
  anc_un_rc=0
  anc_un_out="$(
    env -u TARGET_HOME PATH="$anc_home_dir/sudo_bin:$STUB_BIN:$PATH" \
      SUDO_USER=testuser LIGHTXDM_TRUSTED_ROOT="$anc_home_dir" \
      LOGIN_FILE="$anc_home_dir/etc/pam.d/login" \
      GNOME_SESSION_TYPE_DEST="$anc_home_dir/etc/lightxdm/gnome-session-type.conf" \
      PAM_KEYRING_STATE="$anc_home_dir/etc/lightxdm/pam-keyring" \
      PAM_LOGIN_BASE_STATE="$anc_home_dir/etc/lightxdm/pam-login-base" \
      DM_STATE_FILE="$anc_home_dir/etc/lightxdm/disabled-display-managers" \
      OVERRIDE_DIR="$anc_home_dir/etc/getty.d" \
      POLKIT_RULE="$anc_home_dir/etc/polkit/49-nopasswd.rules" \
      MACHINE_OWNER_FILE="$anc_home_dir/etc/lightxdm/owner-uid" \
      unshare -r bash "$REPO_ROOT/uninstall.sh" 2>&1
  )" || anc_un_rc=$?
  if [[ $anc_un_rc -ne 1 || ! -f "$anc_home_real/.bash_profile" || ! -f "$anc_home_dir/etc/pam.d/login.lightxdm.bak" ||
    "$anc_un_out" != *"$anc_home_path resolves through a symlink to $anc_home_real, and $anc_home_real is owned by uid 0, not uid 4242;"* ]] ||
    ! has_home_correction_advice "$anc_un_out"; then
    anc_refuse_report+=" [sudo wrong uid live uninstall: rc=$anc_un_rc, out=$anc_un_out]"
  fi
  chmod g+w "$anc_home_dir/links"
  anc_un_rc=0
  anc_un_out="$(
    env PATH="$STUB_BIN:$PATH" \
      TARGET_HOME="$anc_home_path" LIGHTXDM_TRUSTED_ROOT="$anc_home_dir" \
      LOGIN_FILE="$anc_home_dir/etc/pam.d/login" \
      GNOME_SESSION_TYPE_DEST="$anc_home_dir/etc/lightxdm/gnome-session-type.conf" \
      PAM_KEYRING_STATE="$anc_home_dir/etc/lightxdm/pam-keyring" \
      PAM_LOGIN_BASE_STATE="$anc_home_dir/etc/lightxdm/pam-login-base" \
      DM_STATE_FILE="$anc_home_dir/etc/lightxdm/disabled-display-managers" \
      OVERRIDE_DIR="$anc_home_dir/etc/getty.d" \
      POLKIT_RULE="$anc_home_dir/etc/polkit/49-nopasswd.rules" \
      MACHINE_OWNER_FILE="$anc_home_dir/etc/lightxdm/owner-uid" \
      unshare -r bash "$REPO_ROOT/uninstall.sh" 2>&1
  )" || anc_un_rc=$?
  chmod g-w "$anc_home_dir/links"
  if [[ $anc_un_rc -ne 1 || ! -f "$anc_home_real/.bash_profile" || ! -f "$anc_home_dir/etc/pam.d/login.lightxdm.bak" ||
    "$anc_un_out" != *"$anc_home_top/links is writable by group or others;"* ]]; then
    anc_refuse_report+=" [writable ancestor live uninstall: rc=$anc_un_rc, out=$anc_un_out]"
  fi
  rm -f "$anc_home_real/.bash_profile" "$anc_home_real/.bash_profile.lightxdm.absent"
fi
if [[ -z "$anc_refuse_report" ]]; then
  pass "install.sh and uninstall.sh refuse untrusted symlinked home ancestors and wrong destination UIDs before writes"
else
  fail "untrusted symlinked home ancestor refusal:$anc_refuse_report"
fi

anc_trust_report=""
anc_rc=0
anc_out="$(run_anc_install --dry-run --no-packages --de i3)" || anc_rc=$?
if [[ $anc_rc -ne 0 || "$anc_out" != *"Dotfile: $anc_home_real/.bash_profile"* || -n "$(ls -A "$anc_home_real")" ]]; then
  anc_trust_report+=" [--dry-run: rc=$anc_rc, out=$anc_out]"
fi
if [[ $EUID -ne 0 ]]; then
  anc_rc=0
  anc_out="$(run_anc_install --init-template --de dwm)" || anc_rc=$?
  if [[ $anc_rc -ne 0 || "$anc_out" != *"Created $anc_home_real/.config/lightxdm/.xinitrc-dwm"* ||
    ! -f "$anc_home_real/.config/lightxdm/.xinitrc-dwm" ]]; then
    anc_trust_report+=" [--init-template: rc=$anc_rc, out=$anc_out]"
  fi
  anc_rc=0
  anc_out="$(run_anc_install --setup-shell zsh)" || anc_rc=$?
  if [[ $anc_rc -ne 0 ]] || ! grep -Fqx '# >>> lightXDM TTY1 auto-start >>>' "$anc_home_real/.zprofile"; then
    anc_trust_report+=" [--setup-shell zsh: rc=$anc_rc, out=$anc_out]"
  fi
  rm -f "$anc_home_real/.zprofile"
fi
anc_rc=0
anc_out="$(export ZDOTDIR="$anc_home_path/.zdot" && run_anc_install --setup-shell zsh --dry-run)" || anc_rc=$?
if [[ $anc_rc -ne 0 || "$anc_out" != *"would create $anc_home_real/.zdot/.zprofile"* ]]; then
  anc_trust_report+=" [ZDOTDIR --setup-shell --dry-run: rc=$anc_rc, out=$anc_out]"
fi
mkdir -p "$anc_home_real/.local/state/lightxdm" "$anc_home_real/.zdot"
printf 'de=i3\nno_packages=1\n' >"$anc_home_real/.local/state/lightxdm/install-choices"
cp "$REPO_ROOT/dotfiles/.bash_profile" "$anc_home_real/.bash_profile"
: >"$anc_home_real/.bash_profile.lightxdm.absent"
printf '%s\n' '# >>> lightXDM TTY1 auto-start >>>' 'true' '# <<< lightXDM TTY1 auto-start <<<' >"$anc_home_real/.zdot/.zprofile"
anc_st_out="$(export XDG_STATE_HOME="$anc_home_path/.local/state" && run_anc_install --status)" || true
anc_st_want="$(export XDG_STATE_HOME="$anc_home_real/.local/state" && ANC_HOME_HOME="$anc_home_real" run_anc_install --status)" || true
if [[ -z "$anc_st_want" || "$anc_st_out" != "$anc_st_want" ]]; then
  anc_trust_report+=" [XDG_STATE_HOME --status: out=$anc_st_out want=$anc_st_want]"
fi
for anc_pf_args in "--preflight" "--preflight --json"; do
  # shellcheck disable=SC2086 # intentional word splitting over literal flag combinations
  anc_pf_out="$(run_anc_preflight "$anc_home_path" $anc_pf_args)" || true
  # shellcheck disable=SC2086 # intentional word splitting over literal flag combinations
  anc_pf_want="$(run_anc_preflight "$anc_home_real" $anc_pf_args)" || true
  if [[ -z "$anc_pf_want" || "$anc_pf_out" != "$anc_pf_want" ]]; then
    anc_trust_report+=" [preflight $anc_pf_args: out=$anc_pf_out want=$anc_pf_want]"
  fi
done
for anc_un_args in "--dry-run" "--dry-run --json"; do
  # shellcheck disable=SC2086 # intentional word splitting over literal flag combinations
  anc_un_out="$(TARGET_HOME="$anc_home_path" ZDOTDIR="$anc_home_path/.zdot" run_anc_uninstall $anc_un_args)" || true
  # shellcheck disable=SC2086 # intentional word splitting over literal flag combinations
  anc_un_want="$(TARGET_HOME="$anc_home_real" ZDOTDIR="$anc_home_real/.zdot" run_anc_uninstall $anc_un_args)" || true
  if [[ -z "$anc_un_want" || "$anc_un_out" != "$anc_un_want" ||
    "$anc_un_out" != *"$anc_home_real/.bash_profile"* || "$anc_un_out" != *"$anc_home_real/.zdot/.zprofile"* ]]; then
    anc_trust_report+=" [uninstall $anc_un_args: out=$anc_un_out want=$anc_un_want]"
  fi
done
if [[ $EUID -ne 0 ]]; then
  anc_un_js="$(unset TARGET_HOME; HOME="$anc_home_path" ZDOTDIR="$anc_home_path/.zdot" run_anc_uninstall --dry-run --json)" || true
  anc_un_js_want="$(unset TARGET_HOME; HOME="$anc_home_real" ZDOTDIR="$anc_home_real/.zdot" run_anc_uninstall --dry-run --json)" || true
  if [[ -z "$anc_un_js_want" || "$anc_un_js" != "$anc_un_js_want" ]] ||
    ! JSON_OUT="$anc_un_js" WANT_HOME="$anc_home_real" PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
d = json.loads(os.environ["JSON_OUT"])
assert d["target_home"] == os.environ["WANT_HOME"], d
PY
  then
    anc_trust_report+=" [uninstall HOME --dry-run --json: out=$anc_un_js want=$anc_un_js_want]"
  fi
  anc_un_live_rc=0
  anc_un_live_out="$(unset TARGET_HOME; HOME="$anc_home_path" ZDOTDIR="$anc_home_path/.zdot" run_anc_uninstall)" || anc_un_live_rc=$?
  if [[ $anc_un_live_rc -ne 0 || -e "$anc_home_real/.bash_profile" || -e "$anc_home_real/.zdot/.zprofile" ||
    ! -L "$anc_home_dir/links/home_link" ]]; then
    anc_trust_report+=" [uninstall live HOME: rc=$anc_un_live_rc, out=$anc_un_live_out]"
  fi
fi
if [[ $can_unshare -eq 1 ]]; then
  cp "$REPO_ROOT/dotfiles/.bash_profile" "$anc_home_real/.bash_profile"
  : >"$anc_home_real/.bash_profile.lightxdm.absent"
  printf '1000\n' >"$anc_home_dir/etc/lightxdm/owner-uid"
  chmod 644 "$anc_home_dir/etc/lightxdm/owner-uid"
  anc_un_root_rc=0
  anc_un_root_out="$(
    env PATH="$STUB_BIN:$PATH" \
      TARGET_HOME="$anc_home_path" LIGHTXDM_TRUSTED_ROOT="$anc_home_dir" \
      LOGIN_FILE="$anc_home_dir/etc/pam.d/login" \
      GNOME_SESSION_TYPE_DEST="$anc_home_dir/etc/lightxdm/gnome-session-type.conf" \
      PAM_KEYRING_STATE="$anc_home_dir/etc/lightxdm/pam-keyring" \
      PAM_LOGIN_BASE_STATE="$anc_home_dir/etc/lightxdm/pam-login-base" \
      DM_STATE_FILE="$anc_home_dir/etc/lightxdm/disabled-display-managers" \
      OVERRIDE_DIR="$anc_home_dir/etc/getty.d" \
      POLKIT_RULE="$anc_home_dir/etc/polkit/49-nopasswd.rules" \
      MACHINE_OWNER_FILE="$anc_home_dir/etc/lightxdm/owner-uid" \
      unshare -r bash "$REPO_ROOT/uninstall.sh" 2>&1
  )" || anc_un_root_rc=$?
  if [[ $anc_un_root_rc -ne 0 || -e "$anc_home_real/.bash_profile" || ! -L "$anc_home_dir/links/home_link" ]]; then
    anc_trust_report+=" [uninstall live root TARGET_HOME: rc=$anc_un_root_rc, out=$anc_un_root_out]"
  fi
fi
# Ordinary directory homes without LIGHTXDM_TRUSTED_ROOT still work for both install and uninstall.
anc_ord_rc=0
anc_ord_out="$(ANC_HOME_HOME="$anc_home_real" ANC_HOME_SEAM="" run_anc_install --dry-run --no-packages --de i3)" || anc_ord_rc=$?
anc_ord_un_rc=0
anc_ord_un_out="$(ANC_HOME_SEAM="" TARGET_HOME="$anc_home_real" run_anc_uninstall --dry-run --json)" || anc_ord_un_rc=$?
if [[ $anc_ord_rc -ne 0 || "$anc_ord_out" != *"Dotfile: $anc_home_real/.bash_profile"* ||
  $anc_ord_un_rc -ne 0 || "$anc_ord_un_out" != *"\"target_home\": \"$anc_home_real\""* ]]; then
  anc_trust_report+=" [ordinary home: rc=$anc_ord_rc/$anc_ord_un_rc out=$anc_ord_out un=$anc_ord_un_out]"
fi
if [[ -z "$anc_trust_report" ]]; then
  pass "root-controlled symlinked home ancestors resolve to the real home across install.sh and uninstall.sh while ordinary directory homes still work"
else
  fail "trusted symlinked home ancestor:$anc_trust_report"
fi

# --doctor reports a home symlink root alone does not control as a Home directory failure for every login shell, and
# through one it does prints what it prints for the real directory; a symlinked ~/.bash_profile or ~/.config keeps its
# own text. The seam makes $doctor_dir stand in for / and its owner for root.
sym_doc_report=""
chmod 755 "$doctor_dir"
sym_doc_top="$(readlink -f "$doctor_dir")"
for sym_doc_shell in /usr/bin/bash /usr/bin/zsh /usr/bin/tcsh; do
  reset_doctor_gnome_fixture
  mv "$doctor_home" "$doctor_dir/home_real"
  ln -s "$doctor_dir/home_real" "$doctor_home"
  sym_doc_real="$(readlink -f "$doctor_dir/home_real")"
  chmod g+w "$doctor_dir"
  sym_doc_rc=0
  sym_doc_out="$(FAKE_SHELL="$sym_doc_shell" LIGHTXDM_TRUSTED_ROOT="$doctor_dir" run_doctor_cmd --doctor 2>&1)" || sym_doc_rc=$?
  chmod g-w "$doctor_dir"
  if [[ $sym_doc_rc -ne 1 || "$sym_doc_out" == *"--recover"* || "$sym_doc_out" == *"--setup-shell"* ||
    "$sym_doc_out" != *"Home directory: FAIL ($doctor_home is a symlink to $sym_doc_real, and $sym_doc_top is writable by group or others;"* ||
    "$sym_doc_out" != *"Login shell auto-start: skipped (home directory refused; see Home directory)"* ]] ||
    ! has_home_correction_advice "$sym_doc_out"; then
    sym_doc_report+=" [$sym_doc_shell untrusted: rc=$sym_doc_rc, out=$sym_doc_out]"
  fi
  for sym_doc_args in "--doctor" "--doctor --json"; do
    # shellcheck disable=SC2086 # intentional word splitting over literal flag combinations
    sym_doc_out="$(FAKE_SHELL="$sym_doc_shell" LIGHTXDM_TRUSTED_ROOT="$doctor_dir" run_doctor_cmd $sym_doc_args 2>&1)" || true
    # shellcheck disable=SC2086 # intentional word splitting over literal flag combinations
    sym_doc_want="$(FAKE_SHELL="$sym_doc_shell" LIGHTXDM_TRUSTED_ROOT="$doctor_dir" doctor_home="$sym_doc_real" run_doctor_cmd $sym_doc_args 2>&1)" || true
    if [[ -z "$sym_doc_want" || "$sym_doc_out" != "$sym_doc_want" ]]; then
      sym_doc_report+=" [$sym_doc_shell trusted $sym_doc_args: out=$sym_doc_out, want=$sym_doc_want]"
    fi
  done
  # Without ~/.wayland-session the Session launcher names --recover, which refuses that home as well.
  rm -f "$doctor_dir/home_real/.wayland-session"
  chmod g+w "$doctor_dir"
  sym_doc_wl_out="$(FAKE_SHELL="$sym_doc_shell" LIGHTXDM_TRUSTED_ROOT="$doctor_dir" run_doctor_cmd --doctor 2>&1)" || true
  chmod g-w "$doctor_dir"
  if [[ "$sym_doc_wl_out" != *"Session launcher: FAIL (missing $doctor_home/.wayland-session for de=gnome — restore with: $CMD_INSTALL --recover once the Home directory check passes)"* ]]; then
    sym_doc_report+=" [$sym_doc_shell untrusted without ~/.wayland-session: out=$sym_doc_wl_out]"
  fi
  rm -f "$doctor_home"
  mv "$doctor_dir/home_real" "$doctor_home"
done
# Also when nothing is installed.
mkdir -p "$doctor_dir/empty_real" "$doctor_dir/empty_state" "$doctor_dir/empty_etc"
ln -s "$doctor_dir/empty_real" "$doctor_dir/empty_link"
chmod g+w "$doctor_dir"
sym_doc_rc=0
sym_doc_out="$(LIGHTXDM_TRUSTED_ROOT="$doctor_dir" doctor_home="$doctor_dir/empty_link" doctor_state="$doctor_dir/empty_state" \
  doctor_etc="$doctor_dir/empty_etc" run_doctor_cmd --doctor 2>&1)" || sym_doc_rc=$?
chmod g-w "$doctor_dir"
rm -rf -- "$doctor_dir/empty_link" "$doctor_dir/empty_real" "$doctor_dir/empty_state" "$doctor_dir/empty_etc"
if [[ $sym_doc_rc -ne 1 ||
  "$sym_doc_out" != *"Home directory: FAIL ($doctor_dir/empty_link is a symlink to $sym_doc_top/empty_real, and $sym_doc_top is writable by group or others;"* ]]; then
  sym_doc_report+=" [empty home: rc=$sym_doc_rc, out=$sym_doc_out]"
fi
reset_doctor_gnome_fixture
mv "$doctor_home/.bash_profile" "$doctor_dir/bash_profile_target"
ln -s "$doctor_dir/bash_profile_target" "$doctor_home/.bash_profile"
sym_doc_out="$(FAKE_SHELL=/usr/bin/bash run_doctor_cmd --doctor 2>&1)" || true
[[ "$sym_doc_out" == *"Login shell auto-start: FAIL"*"restore with: $CMD_INSTALL --recover"* && "$sym_doc_out" != *"usermod"* ]] ||
  sym_doc_report+=" [symlinked ~/.bash_profile: out=$sym_doc_out]"
reset_doctor_gnome_fixture
mv "$doctor_home/.config" "$doctor_dir/config_target"
ln -s "$doctor_dir/config_target" "$doctor_home/.config"
sym_doc_out="$(FAKE_SHELL=/usr/bin/fish run_doctor_cmd --doctor 2>&1)" || true
[[ "$sym_doc_out" == *"(refused-symlink-dir) — inspect"*"--setup-shell fish"* && "$sym_doc_out" != *"usermod"* ]] ||
  sym_doc_report+=" [symlinked ~/.config: out=$sym_doc_out]"
reset_doctor_gnome_fixture
rm -rf -- "$doctor_dir/bash_profile_target" "$doctor_dir/config_target"
if [[ -z "$sym_doc_report" ]]; then
  pass "--doctor fails the Home directory check for a home symlink root alone does not control and follows one it does"
else
  fail "--doctor symlinked home:$sym_doc_report"
fi
# --doctor fails the Home directory check for a missing, regular-file, empty or unset home, as the writers refuse it,
# skips the Login shell check for every login shell, and words each remedy that names a writer command as applying
# once that check passes. The install record stays readable through XDG_STATE_HOME; an enabled display manager adds
# a --fix remedy, and a de=xfce record next to the GNOME PAM block another.
miss_doc_report=""
for miss_doc_row in missing:bash:gnome file:bash:gnome empty:bash:gnome unset:bash:gnome missing:zsh:xfce; do
  IFS=: read -r miss_doc_kind miss_doc_shell miss_doc_de <<<"$miss_doc_row"
  reset_doctor_gnome_fixture
  [[ "$miss_doc_de" == gnome ]] || printf 'de=%s\nno_packages=1\n' "$miss_doc_de" >"$doctor_state/lightxdm/install-choices"
  miss_doc_home="$doctor_dir/missing_home" miss_doc_shown="$doctor_dir/missing_home" miss_doc_unset=""
  case "$miss_doc_kind" in
    file)
      miss_doc_home="$doctor_dir/file_home" miss_doc_shown="$doctor_dir/file_home"
      : >"$miss_doc_home"
      ;;
    empty) miss_doc_home="" miss_doc_shown="<unset>" ;;
    unset) miss_doc_shown="<unset>" miss_doc_unset=1 ;;
  esac
  miss_doc_rc=0
  miss_doc_out="$(DOCTOR_UNSET_HOME="$miss_doc_unset" FAKE_SHELL="/usr/bin/$miss_doc_shell" FAKE_SDDM_STATE=enabled \
    doctor_home="$miss_doc_home" run_doctor_cmd --doctor 2>&1)" || miss_doc_rc=$?
  rm -f "$doctor_dir/file_home"
  # With the qualified remedies taken out, no writer command may be left.
  miss_doc_rest="${miss_doc_out//--recover once the Home directory check passes/}"
  miss_doc_rest="${miss_doc_rest//--fix once the Home directory check passes/}"
  if [[ $miss_doc_rc -ne 1 || "$miss_doc_out" != *"Home directory: FAIL ($miss_doc_shown)"* ||
    "$miss_doc_out" != *"Login shell auto-start: skipped (home directory refused; see Home directory)"* ||
    "$miss_doc_out" != *"Session launcher: FAIL (missing "*" — restore with: $CMD_INSTALL --recover once the Home directory check passes)"* ||
    "$miss_doc_out" != *"Display managers: FAIL (sddm enabled — disable with: $CMD_INSTALL --fix once the Home directory check passes (or: "* ||
    "$miss_doc_rest" == *"--recover"* || "$miss_doc_rest" == *"--fix"* ]]; then
    miss_doc_report+=" [$miss_doc_row: rc=$miss_doc_rc, out=$miss_doc_out]"
  fi
done
# The remedies below name a writer command as well: one row each, on a missing home.
for miss_doc_row in state-link:gnome choices-link:gnome state-file:gnome choices-dir:gnome template:mywm pacnew:gnome \
  no-type-file:xfce no-user-gate:xfce no-block:xfce; do
  IFS=: read -r miss_doc_kind miss_doc_de <<<"$miss_doc_row"
  reset_doctor_gnome_fixture
  [[ "$miss_doc_de" == gnome ]] || printf 'de=%s\nno_packages=1\n' "$miss_doc_de" >"$doctor_state/lightxdm/install-choices"
  miss_doc_also=""
  case "$miss_doc_kind" in
    state-link)
      mv "$doctor_state/lightxdm" "$doctor_dir/state_target"
      ln -s "$doctor_dir/state_target" "$doctor_state/lightxdm"
      miss_doc_want="Install choices: FAIL ($doctor_state/lightxdm is a symlink; lightXDM keeps its state only in real directories — make it a real directory, then re-run $doctor_update_cmd once the Home directory check passes)"
      ;;
    choices-link)
      mv "$doctor_state/lightxdm/install-choices" "$doctor_dir/choices_target"
      ln -s "$doctor_dir/choices_target" "$doctor_state/lightxdm/install-choices"
      miss_doc_want="Install choices: FAIL ($doctor_state/lightxdm/install-choices is a symlink; re-run $CMD_INSTALL --de <id> once the Home directory check passes)"
      ;;
    state-file)
      rm -r "$doctor_state/lightxdm"
      : >"$doctor_state/lightxdm"
      miss_doc_want="Install choices: FAIL ($doctor_state/lightxdm is not a directory; make it a real directory, then re-run $CMD_INSTALL --de <id> once the Home directory check passes)"
      ;;
    choices-dir)
      rm "$doctor_state/lightxdm/install-choices"
      mkdir "$doctor_state/lightxdm/install-choices"
      miss_doc_want="Install choices: FAIL ($doctor_state/lightxdm/install-choices is not a regular file; remove it, then re-run $CMD_INSTALL --de <id> once the Home directory check passes)"
      miss_doc_also="Session launcher: FAIL (missing $doctor_dir/missing_home/.wayland-session or $doctor_dir/missing_home/.xinitrc — re-run $CMD_INSTALL --de <id> once the Home directory check passes)"
      ;;
    template)
      miss_doc_want="Session template: FAIL (missing $REPO_ROOT/dotfiles/.xinitrc-mywm for de=mywm — run: $CMD_INSTALL --init-template --de mywm once the Home directory check passes)"
      ;;
    pacnew)
      # The login now differs from both its backup and the recorded pam-login-base.
      printf '# updated pambase\n' >>"$doctor_etc/pam.d/login"
      : >"$doctor_etc/pam.d/login.pacnew"
      miss_doc_want="PAM .pacnew: FAIL ($doctor_etc/pam.d/login appears replaced by package upgrade while $doctor_etc/pam.d/login.pacnew exists — restore with: $doctor_update_cmd once the Home directory check passes or $CMD_INSTALL --pam-only --de gnome)"
      ;;
    no-type-file)
      rm "$doctor_etc/lightxdm/gnome-session-type.conf"
      miss_doc_want="PAM GNOME session type: FAIL (missing $doctor_etc/lightxdm/gnome-session-type.conf referenced by $doctor_etc/pam.d/login — fix with: $CMD_INSTALL --fix once the Home directory check passes)"
      ;;
    no-user-gate)
      sed -i '/quiet user != testuser$/d' "$doctor_etc/pam.d/login"
      miss_doc_want="PAM GNOME session type: FAIL (incomplete GNOME session-type block in $doctor_etc/pam.d/login — remove lightXDM's GNOME lines by hand or restore $doctor_etc/pam.d/login.lightxdm.bak, then fix with: $CMD_INSTALL --fix once the Home directory check passes)"
      ;;
    no-block)
      sed -i '/^# lightXDM: GNOME on TTY1/,/pam_env\.so/d' "$doctor_etc/pam.d/login"
      miss_doc_want="PAM GNOME session type: WARN (session-type file present without PAM block ($doctor_etc/lightxdm/gnome-session-type.conf) — fix with: $CMD_INSTALL --fix once the Home directory check passes)"
      ;;
  esac
  miss_doc_out="$(doctor_home="$doctor_dir/missing_home" run_doctor_cmd --doctor 2>&1)" || true
  if [[ "$miss_doc_out" != *"$miss_doc_want"* || "$miss_doc_out" != *"$miss_doc_also"* ]]; then
    miss_doc_report+=" [$miss_doc_row: out=$miss_doc_out]"
  fi
done
rm -rf "$doctor_dir/state_target" "$doctor_dir/choices_target"
# A safe home keeps the Login shell check and the plain remedies under bash -x too, and a missing one a Home directory
# row with the check's message alone: install.sh traces to its own descriptor, so captured output holds no trace lines,
# while the trace, main's call included, still goes to standard error.
reset_doctor_gnome_fixture
miss_doc_out="$(DOCTOR_XTRACE=1 FAKE_SDDM_STATE=enabled run_doctor_cmd --doctor 2>/dev/null)" || true
if [[ "$miss_doc_out" == *"home directory refused"* || "$miss_doc_out" == *" once the Home directory check passes"* ||
  "$miss_doc_out" != *"Display managers: FAIL (sddm enabled — disable with: $CMD_INSTALL --fix (or: "* ]]; then
  miss_doc_report+=" [safe home under bash -x: out=$miss_doc_out]"
fi
miss_doc_out="$(PS4='+ ' DOCTOR_XTRACE=1 doctor_home="$doctor_dir/missing_home" run_doctor_cmd --doctor 2>"$doctor_dir/trace.err")" ||
  true
if [[ $'\n'"$miss_doc_out"$'\n' != *$'\n'"Home directory: FAIL ($doctor_dir/missing_home)"$'\n'* ]] ||
  ! grep -qxF -e '+ main --doctor' "$doctor_dir/trace.err"; then
  miss_doc_report+=" [missing home under bash -x: trace lines=$(grep -c -e '^+' "$doctor_dir/trace.err" || true) out=$miss_doc_out]"
fi
rm -f "$doctor_dir/trace.err"
if [[ -z "$miss_doc_report" ]]; then
  pass "--doctor fails the Home directory check for an unset, empty, missing or non-directory home and words writer remedies for after it passes"
else
  fail "--doctor refused home:$miss_doc_report"
fi

# --recover refuses a ~/.bash_profile or GPG helper that is not a regular file, so --doctor says to move it
# aside first; the symlinked ~/.bash_profile above keeps its restore advice.
reset_doctor_gnome_fixture
rm -f "$doctor_home/.bash_profile" "$doctor_home/.gpg-agent-gnome"
mkdir "$doctor_home/.bash_profile" "$doctor_home/.gpg-agent-gnome"
nonreg_doc_rc=0
nonreg_doc_out="$(FAKE_SHELL=/usr/bin/bash run_doctor_cmd --doctor 2>&1)" || nonreg_doc_rc=$?
reset_doctor_gnome_fixture
if [[ $nonreg_doc_rc -eq 1 &&
  "$nonreg_doc_out" == *"Login shell auto-start: FAIL (/usr/bin/bash — not a regular file ($doctor_home/.bash_profile) (not-regular) — move ~/.bash_profile aside, then run: $CMD_INSTALL --recover)"* &&
  "$nonreg_doc_out" == *"Helper dotfiles: FAIL ($doctor_home/.gpg-agent-gnome is not a regular file — move $doctor_home/.gpg-agent-gnome aside, then run: $CMD_INSTALL --recover)"* &&
  "$nonreg_doc_out" != *"restore with:"* ]]; then
  pass "--doctor tells to move a non-regular ~/.bash_profile or GPG helper aside before the --recover that refuses it"
else
  fail "--doctor non-regular ~/.bash_profile or GPG helper advice (rc=$nonreg_doc_rc, out=$nonreg_doc_out)"
fi

# --recover refuses an unreadable ~/.bash_profile too, so --doctor says to fix its permissions instead; once it
# is readable, the doctor checks it again.
if [[ $EUID -ne 0 ]]; then
  reset_doctor_gnome_fixture
  chmod 000 "$doctor_home/.bash_profile"
  unr_doc_rc=0
  unr_doc_out="$(FAKE_SHELL=/usr/bin/bash run_doctor_cmd --doctor 2>&1)" || unr_doc_rc=$?
  chmod 644 "$doctor_home/.bash_profile"
  reset_doctor_gnome_fixture
  printf -v unr_doc_fix 'chmod u+r -- %q' "$doctor_home/.bash_profile"
  if [[ $unr_doc_rc -eq 1 &&
    "$unr_doc_out" == *"Login shell auto-start: FAIL (/usr/bin/bash — unreadable ($doctor_home/.bash_profile) (unreadable) — fix with: $unr_doc_fix)"* ]]; then
    pass "--doctor tells to fix the permissions of an unreadable ~/.bash_profile instead of the --recover that refuses it"
  else
    fail "--doctor unreadable ~/.bash_profile advice (rc=$unr_doc_rc, out=$unr_doc_out)"
  fi
fi

# ---------------------------------------------------------------------------
# install.sh --doctor says what to fix by hand when a re-run cannot save install-choices
# ---------------------------------------------------------------------------
doc_cpath_ok=1
doc_cpath_report=""
home_state="$doctor_home/.local/state"

# 1) ~/.local/state/lightxdm symlinked elsewhere: save_install_choices refuses it, so name it and ask for a real dir,
# then --update (the choices kept behind the link come back with that directory)
reset_doctor_gnome_fixture
mkdir -p "$home_state" "$doctor_dir/state_elsewhere"
cp "$doctor_state/lightxdm/install-choices" "$doctor_dir/state_elsewhere/install-choices"
ln -s "$doctor_dir/state_elsewhere" "$home_state/lightxdm"
doc_rc=0
doc_out="$(doctor_state="$home_state" run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 1 || "$doc_out" != *"Install choices: FAIL ($home_state/lightxdm is a symlink; lightXDM keeps its state only in real directories — make it a real directory, then re-run $doctor_update_cmd)"* ]]; then
  doc_cpath_ok=0
  doc_cpath_report+=" symlinked-state-dir rc=$doc_rc out=[$doc_out];"
fi
rm -rf "$doctor_dir/state_elsewhere"

# 2) ~/.local/state is a regular file: name it, not the missing lightxdm dir below it, in the Dotfile record row and
# in --fix (before any sudo) too
reset_doctor_gnome_fixture
mkdir -p "$doctor_home/.local"
: >"$home_state"
doc_rc=0
doc_out="$(doctor_state="$home_state" run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
fx_rc=0
fx_out="$(doctor_state="$home_state" run_doctor_cmd --fix --de gnome --dry-run 2>&1)" || fx_rc=$?
if [[ $doc_rc -ne 1 || "$doc_out" != *"Install choices: FAIL ($home_state is not a directory; make it a real directory, then re-run $CMD_INSTALL --de <id>)"* ||
  "$doc_out" != *"Dotfile record: FAIL ($home_state is not a directory; make it a real directory, then re-run)"* ||
  $fx_rc -ne 1 || "$fx_out" != *"=> ERROR: $home_state is not a directory; make it a real directory, then re-run."* || -e "$doctor_dir/sudo.log" ]]; then
  doc_cpath_ok=0
  doc_cpath_report+=" file-state-root rc=$doc_rc/$fx_rc out=[$doc_out] fix=[$fx_out];"
fi

# 2b) ~/.local is a regular file: the same, one level up
reset_doctor_gnome_fixture
: >"$doctor_home/.local"
doc_rc=0
doc_out="$(doctor_state="$home_state" run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
fx_rc=0
fx_out="$(doctor_state="$home_state" run_doctor_cmd --fix --de gnome --dry-run 2>&1)" || fx_rc=$?
if [[ $doc_rc -ne 1 || "$doc_out" != *"Install choices: FAIL ($doctor_home/.local is not a directory; make it a real directory, then re-run $CMD_INSTALL --de <id>)"* ||
  "$doc_out" != *"Dotfile record: FAIL ($doctor_home/.local is not a directory; make it a real directory, then re-run)"* ||
  $fx_rc -ne 1 || "$fx_out" != *"=> ERROR: $doctor_home/.local is not a directory; make it a real directory, then re-run."* || -e "$doctor_dir/sudo.log" ]]; then
  doc_cpath_ok=0
  doc_cpath_report+=" file-local rc=$doc_rc/$fx_rc out=[$doc_out] fix=[$fx_out];"
fi

# 3) A symlinked install-choices file under real directories: the re-run's mv -T replaces it
reset_doctor_gnome_fixture
mv "$doctor_state/lightxdm/install-choices" "$doctor_dir/choices-target"
ln -s "$doctor_dir/choices-target" "$doctor_state/lightxdm/install-choices"
doc_rc=0
doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 1 || "$doc_out" != *"Install choices: FAIL ($doctor_state/lightxdm/install-choices is a symlink; re-run $CMD_INSTALL --de <id>)"* ]]; then
  doc_cpath_ok=0
  doc_cpath_report+=" symlinked-choices-file rc=$doc_rc out=[$doc_out];"
fi
rm -f "$doctor_dir/choices-target"

# 4) install-choices is a directory: mv -T cannot replace it, so it must go first
reset_doctor_gnome_fixture
rm -f "$doctor_state/lightxdm/install-choices"
mkdir "$doctor_state/lightxdm/install-choices"
doc_rc=0
doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 1 || "$doc_out" != *"Install choices: FAIL ($doctor_state/lightxdm/install-choices is not a regular file; remove it, then re-run $CMD_INSTALL --de <id>)"* ]]; then
  doc_cpath_ok=0
  doc_cpath_report+=" dir-choices-file rc=$doc_rc out=[$doc_out];"
fi

# 5)-7) XDG_STATE_HOME outside HOME: name the lightxdm dir or XDG_STATE_HOME itself, with its remedy (the Dotfile
# record row and --fix too when the lightxdm dir is the symlink)
reset_doctor_gnome_fixture
rm -rf "$doctor_state/lightxdm"
: >"$doctor_state/lightxdm"
doc_rc=0
doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 1 || "$doc_out" != *"Install choices: FAIL ($doctor_state/lightxdm is not a directory; make it a real directory, then re-run $CMD_INSTALL --de <id>)"* ||
  "$doc_out" != *"Dotfile record: FAIL ($doctor_state/lightxdm is not a directory; make it a real directory, then re-run)"* ]]; then
  doc_cpath_ok=0
  doc_cpath_report+=" file-xdg-lightxdm-dir rc=$doc_rc out=[$doc_out];"
fi

reset_doctor_gnome_fixture
mv "$doctor_state/lightxdm" "$doctor_dir/lightxdm_elsewhere"
ln -s "$doctor_dir/lightxdm_elsewhere" "$doctor_state/lightxdm"
doc_rc=0
doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
fx_rc=0
fx_out="$(run_doctor_cmd --fix --de gnome --dry-run 2>&1)" || fx_rc=$?
if [[ $doc_rc -ne 1 || "$doc_out" != *"Install choices: FAIL ($doctor_state/lightxdm is a symlink; lightXDM keeps its state only in real directories"* ||
  "$doc_out" != *"Dotfile record: FAIL ($doctor_state/lightxdm is a symlink; lightXDM keeps its state only in real directories — make it a real directory, then re-run)"* ||
  $fx_rc -ne 1 || "$fx_out" != *"=> ERROR: $doctor_state/lightxdm is a symlink; lightXDM keeps its state only in real directories — make it a real directory, then re-run."* ||
  -e "$doctor_dir/sudo.log" ]]; then
  doc_cpath_ok=0
  doc_cpath_report+=" symlinked-xdg-lightxdm-dir rc=$doc_rc/$fx_rc out=[$doc_out] fix=[$fx_out];"
fi
rm -rf "$doctor_dir/lightxdm_elsewhere"

# The installed-dotfiles record itself is the symlink: lightXDM never reads through it and replaces it, so removing
# the link is the remedy, and --fix stops with it before sudo.
reset_doctor_gnome_fixture
rm -f "$doctor_state/lightxdm/installed-dotfiles"
ln -s "$doctor_dir/record_link_target" "$doctor_state/lightxdm/installed-dotfiles"
doc_rc=0
doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
fx_rc=0
fx_out="$(run_doctor_cmd --fix --de gnome --dry-run 2>&1)" || fx_rc=$?
printf -v doc_rec_rm 'rm -- %q' "$doctor_state/lightxdm/installed-dotfiles"
if [[ $doc_rc -ne 1 || "$doc_out" != *"Dotfile record: FAIL ($doctor_state/lightxdm/installed-dotfiles is a symlink; lightXDM ignores symlinks — remove it ($doc_rec_rm), then re-run $CMD_INSTALL --fix)"* ||
  $fx_rc -ne 1 || "$fx_out" != *"=> ERROR: $doctor_state/lightxdm/installed-dotfiles is a symlink; lightXDM ignores symlinks — remove it ($doc_rec_rm), then re-run $CMD_INSTALL --fix."* ||
  -e "$doctor_dir/sudo.log" || -e "$doctor_dir/record_link_target" ]]; then
  doc_cpath_ok=0
  doc_cpath_report+=" symlinked-dotfile-record rc=$doc_rc/$fx_rc out=[$doc_out] fix=[$fx_out];"
fi
rm -f "$doctor_state/lightxdm/installed-dotfiles"

reset_doctor_gnome_fixture
: >"$doctor_dir/state_file"
doc_rc=0
doc_out="$(doctor_state="$doctor_dir/state_file" run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
fx_rc=0
fx_out="$(doctor_state="$doctor_dir/state_file" run_doctor_cmd --fix --de gnome --dry-run 2>&1)" || fx_rc=$?
if [[ $doc_rc -ne 1 || "$doc_out" != *"Install choices: FAIL ($doctor_dir/state_file is not a directory; make it a real directory"* ||
  "$doc_out" != *"Dotfile record: FAIL ($doctor_dir/state_file is not a directory; make it a real directory, then re-run)"* ||
  $fx_rc -ne 1 || "$fx_out" != *"=> ERROR: $doctor_dir/state_file is not a directory; make it a real directory, then re-run."* || -e "$doctor_dir/sudo.log" ]]; then
  doc_cpath_ok=0
  doc_cpath_report+=" file-xdg-state-home rc=$doc_rc/$fx_rc out=[$doc_out] fix=[$fx_out];"
fi
rm -f "$doctor_dir/state_file"

# 8) XDG_STATE_HOME outside HOME three levels below a symlinked directory: state_path_is_safe walks it from /, where
# the link can be a system path the user cannot make a real directory, so --doctor, --fix and the install ask to
# point XDG_STATE_HOME elsewhere and write nothing behind the link. run_doctor_cmd's own install-choices write
# fails there, as a/b/c is missing behind the link.
reset_doctor_gnome_fixture
rm -rf "$doctor_dir/state_anc_target" "$doctor_dir/state_anc"
mkdir -p "$doctor_dir/state_anc_target"
ln -s "$doctor_dir/state_anc_target" "$doctor_dir/state_anc"
anc_state="$doctor_dir/state_anc/a/b/c"
anc_msg="$doctor_dir/state_anc is a symlink; lightXDM keeps its state only in real directories — point XDG_STATE_HOME at a directory reached without symlinks"
doc_rc=0
doc_out="$(doctor_state="$anc_state" run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
fx_rc=0
fx_out="$(doctor_state="$anc_state" run_doctor_cmd --fix --de gnome 2>&1)" || fx_rc=$?
in_rc=0
in_out="$(doctor_state="$anc_state" run_doctor_cmd --non-interactive --no-packages --de gnome 2>&1)" || in_rc=$?
if [[ $doc_rc -ne 1 || "$doc_out" != *"Install choices: FAIL ($anc_msg, then re-run $doctor_update_cmd)"* ||
  "$doc_out" != *"Dotfile record: FAIL ($anc_msg, then re-run)"* ||
  $fx_rc -ne 1 || "$fx_out" != *"=> ERROR: $anc_msg, then re-run."* ||
  $in_rc -ne 1 || "$in_out" != *"=> $anc_msg, then re-run."* ||
  -n "$(find "$doctor_dir/state_anc_target" -mindepth 1 -print -quit)" || -e "$doctor_dir/sudo.log" ||
  -e "$doctor_home/.lightxdm-state-home" || -L "$doctor_home/.lightxdm-state-home" ]]; then
  doc_cpath_ok=0
  doc_cpath_report+=" symlinked-xdg-state-ancestor rc=$doc_rc/$fx_rc/$in_rc out=[$doc_out] fix=[$fx_out] install=[$in_out];"
fi
rm -rf "$doctor_dir/state_anc_target" "$doctor_dir/state_anc"

# 9) The same walk through the commands users run, three levels below a symlinked ancestor whose target holds a valid
# state (what a reader would take if the walk stopped at the nearest parent) and below a regular file: --status names
# the ancestor in its Install choices row, and --doctor, --fix and a live install fail naming it. Nothing is written
# behind the link or into the file, and no ~/.lightxdm-state-home is left. The remedy wording is not pinned here.
for anc_kind in sym_anc file_anc; do
  reset_doctor_gnome_fixture
  anc_path="$doctor_dir/$anc_kind"
  rm -rf "$doctor_dir/sym_anc_target" "$anc_path"
  if [[ "$anc_kind" == sym_anc ]]; then
    mkdir -p "$doctor_dir/sym_anc_target/a/b/c/lightxdm"
    cp -- "$doctor_state/lightxdm/install-choices" "$doctor_dir/sym_anc_target/a/b/c/lightxdm/install-choices"
    ln -s "$doctor_dir/sym_anc_target" "$anc_path"
    anc_issue="$anc_path is a symlink"
    anc_status="symlink ignored: $anc_issue"
    anc_before="$(find "$doctor_dir/sym_anc_target" -printf '%P %y %s %T@\n' | LC_ALL=C sort)"
  else
    printf 'not a directory\n' >"$anc_path"
    anc_issue="$anc_path is not a directory"
    anc_status="unsafe state path: $anc_issue"
    anc_before="$(cat -- "$anc_path")"
  fi
  anc_state="$anc_path/a/b/c"
  st_rc=0
  st_out="$(doctor_state="$anc_state" run_doctor_cmd --status 2>&1)" || st_rc=$?
  doc_rc=0
  doc_out="$(doctor_state="$anc_state" run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
  fx_rc=0
  fx_out="$(doctor_state="$anc_state" run_doctor_cmd --fix --de gnome 2>&1)" || fx_rc=$?
  in_rc=0
  in_out="$(doctor_state="$anc_state" run_doctor_cmd --non-interactive --no-packages --de gnome 2>&1)" || in_rc=$?
  if [[ "$anc_kind" == sym_anc ]]; then
    anc_after="$(find "$doctor_dir/sym_anc_target" -printf '%P %y %s %T@\n' | LC_ALL=C sort)"
  else
    anc_after="$( [[ -f "$anc_path" && ! -L "$anc_path" ]] && cat -- "$anc_path")" || anc_after="<not a regular file>"
  fi
  if [[ $st_rc -ne 0 || $'\n'"$st_out" != *$'\n'"Install choices: $anc_status ($anc_state/lightxdm/install-choices)"$'\n'* ||
    $doc_rc -ne 1 || "$doc_out" != *"Install choices: FAIL ($anc_issue"* || "$doc_out" != *"Doctor: FAIL"* ||
    $fx_rc -ne 1 || "$fx_out" != *"=> ERROR: $anc_issue"* ||
    $in_rc -ne 1 || "$in_out" != *"=> $anc_issue"* ||
    "$anc_after" != "$anc_before" || -e "$doctor_dir/sudo.log" ||
    -e "$doctor_home/.lightxdm-state-home" || -L "$doctor_home/.lightxdm-state-home" ]]; then
    doc_cpath_ok=0
    doc_cpath_report+=" $anc_kind-xdg-state-ancestor rc=$st_rc/$doc_rc/$fx_rc/$in_rc status=[$st_out] out=[$doc_out] fix=[$fx_out] install=[$in_out] before=[$anc_before] after=[$anc_after];"
  fi
  rm -rf "$doctor_dir/sym_anc_target" "$anc_path"
done

if [[ $doc_cpath_ok -eq 1 ]]; then
  pass "install.sh --doctor names a symlinked or non-directory state path (as its Dotfile record row and --fix do) and a directory install-choices instead of only suggesting a re-run"
else
  fail "install.sh --doctor install-choices and dotfile record path hints:$doc_cpath_report"
fi

# ---------------------------------------------------------------------------
# --update, --recover and --fix without --de name the state path that keeps install-choices from being read (as
# --status does once), and then a state directory lightXDM cannot write it in, with its remedy, instead of asking
# for an install (which replaces edited dotfiles, and could not save the choices there either) or for the removal of
# a non-regular install-choices there; --status names that directory and --doctor fails on it, for a missing, symlinked
# or desktop-less install-choices alike, and --doctor and --fix fail on a state directory lightXDM cannot search.
# Where that directory is XDG_STATE_HOME or one above it the user cannot fix (/, /root), the remedy points
# XDG_STATE_HOME elsewhere instead of a chmod of a system directory.
# ---------------------------------------------------------------------------
state_fault_ok=1
state_fault_report=""
# With install-choices under state root $2, each command stops before sudo with message $3 (and without text $5,
# when given), and the --status row reads "$4 (<install-choices>)".
check_state_fault() {
  local label="$1" root="$2" want="$3" status_want="$4" unwanted="${5:-}" args out rc
  for args in "--update --dry-run" "--recover --dry-run" "--fix --dry-run"; do
    rc=0
    # shellcheck disable=SC2086 # intentional word splitting over literal flag combinations
    out="$(doctor_state="$root" run_doctor_cmd $args 2>&1)" || rc=$?
    if [[ $rc -ne 1 || "$out" != *"=> $want"* || "$out" == *"No saved install choices"* || -e "$doctor_dir/sudo.log" ||
      (-n "$unwanted" && "$out" == *"$unwanted"*) ]]; then
      state_fault_ok=0
      state_fault_report+=" $label [$args] rc=$rc out=[$out];"
    fi
  done
  rc=0
  out="$(doctor_state="$root" run_doctor_cmd --status 2>&1)" || rc=$?
  if [[ $rc -ne 0 || $'\n'"$out" != *$'\n'"Install choices: $status_want ($root/lightxdm/install-choices)"$'\n'* ]]; then
    state_fault_ok=0
    state_fault_report+=" $label [--status] rc=$rc out=[$out];"
  fi
}
# True when --status --json output $1 gives install_choices.state $2.
state_choices_json_is() {
  JSON_OUT="$1" WANT="$2" PYTHONDONTWRITEBYTECODE=1 python3 -B -c \
    'import json, os, sys; sys.exit(json.loads(os.environ["JSON_OUT"])["install_choices"]["state"] != os.environ["WANT"])' 2>/dev/null
}

reset_doctor_gnome_fixture
mkdir -p "$doctor_dir/local_elsewhere/state/lightxdm"
cp "$doctor_state/lightxdm/install-choices" "$doctor_dir/local_elsewhere/state/lightxdm/"
ln -s "$doctor_dir/local_elsewhere" "$doctor_home/.local"
state_fault_msg="$doctor_home/.local is a symlink; lightXDM keeps its state only in real directories — make it a real directory, then re-run."
check_state_fault symlinked-local "$home_state" "$state_fault_msg" "symlink ignored: $doctor_home/.local is a symlink"
# --fix --de, which reads the dotfile record there, refuses it with the same remedy.
fx_rc=0
fx_out="$(doctor_state="$home_state" run_doctor_cmd --fix --de gnome --dry-run 2>&1)" || fx_rc=$?
if [[ $fx_rc -ne 1 || "$fx_out" != *"=> ERROR: $state_fault_msg"* || -e "$doctor_dir/sudo.log" ]]; then
  state_fault_ok=0
  state_fault_report+=" symlinked-local [--fix --de gnome] rc=$fx_rc out=[$fx_out];"
fi
rm -rf "$doctor_dir/local_elsewhere"

reset_doctor_gnome_fixture
: >"$doctor_home/.local"
check_state_fault file-local "$home_state" "$doctor_home/.local is not a directory; make it a real directory, then re-run." \
  "unsafe state path: $doctor_home/.local is not a directory"

reset_doctor_gnome_fixture
rm -f "$doctor_state/lightxdm/install-choices"
mkdir "$doctor_state/lightxdm/install-choices"
check_state_fault dir-choices "$doctor_state" \
  "$doctor_state/lightxdm/install-choices is not a regular file; remove it, then re-run." "unreadable"

# A regular file above XDG_STATE_HOME is named as not a directory, in --doctor's Dotfile record and Install choices
# rows and --fix --de too, with no chmod: that would only make the file executable and hide the fault.
reset_doctor_gnome_fixture
: >"$doctor_dir/state_parent_file"
state_fault_msg="$doctor_dir/state_parent_file is not a directory; make it a real directory, then re-run."
check_state_fault file-above-state "$doctor_dir/state_parent_file/state" "$state_fault_msg" \
  "unsafe state path: $doctor_dir/state_parent_file is not a directory"
doc_rc=0
doc_out="$(doctor_state="$doctor_dir/state_parent_file/state" run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
fx_rc=0
fx_out="$(doctor_state="$doctor_dir/state_parent_file/state" run_doctor_cmd --fix --de gnome --dry-run 2>&1)" || fx_rc=$?
# Under bash -x the message keeps a line of its own: the walk-up's trace lines stay out of the text --fix captures.
fx_x_rc=0
fx_x_out="$(DOCTOR_XTRACE=1 doctor_state="$doctor_dir/state_parent_file/state" run_doctor_cmd --fix --de gnome --dry-run 2>&1)" ||
  fx_x_rc=$?
rm -f "$doctor_dir/state_parent_file"
if [[ $doc_rc -ne 1 || "$doc_out" != *"Dotfile record: FAIL ($doctor_dir/state_parent_file is not a directory; make it a real directory, then re-run)"* ||
  "$doc_out" != *"Install choices: FAIL ($doctor_dir/state_parent_file is not a directory; make it a real directory, then re-run"* ||
  $fx_rc -ne 1 || "$fx_out" != *"=> ERROR: $state_fault_msg"* || "$doc_out$fx_out" == *chmod* || -e "$doctor_dir/sudo.log" ]]; then
  state_fault_ok=0
  state_fault_report+=" file-above-state [--doctor, --fix --de gnome] rc=$doc_rc/$fx_rc out=[$doc_out] fix=[$fx_out];"
fi
if [[ $fx_x_rc -ne 1 || $'\n'"$fx_x_out"$'\n' != *$'\n'"=> ERROR: $state_fault_msg"$'\n'* ]]; then
  state_fault_ok=0
  state_fault_report+=" file-above-state [traced --fix --de gnome] rc=$fx_x_rc messages=[$(grep -e '^=> ' <<<"$fx_x_out" || true)];"
fi

# A quoted tilde makes XDG_STATE_HOME relative. Even a valid record there must be ignored.
reset_doctor_gnome_fixture
# shellcheck disable=SC2088 # the literal tilde is the case under test
state_fault_rel='~/.local/state'
mkdir -p "$doctor_dir/$state_fault_rel/lightxdm"
cp -- "$doctor_state/lightxdm/install-choices" "$doctor_dir/$state_fault_rel/lightxdm/install-choices"
for state_fault_args in "--update --dry-run" "--recover --dry-run" "--fix --dry-run"; do
  up_rc=0
  # shellcheck disable=SC2086 # intentional word splitting over literal flag combinations
  up_out="$(cd "$doctor_dir" && doctor_state="$state_fault_rel" run_doctor_cmd $state_fault_args 2>&1)" || up_rc=$?
  if [[ $up_rc -ne 1 ||
    "$up_out" != *"=> No saved install choices in $home_state/lightxdm/install-choices; run $CMD_INSTALL with your options first."* ]]; then
    state_fault_ok=0
    state_fault_report+=" relative-state [$state_fault_args] rc=$up_rc out=[$up_out];"
  fi
done
st_out="$(cd "$doctor_dir" && doctor_state="$state_fault_rel" run_doctor_cmd --status 2>&1)" || true
doc_rc=0
doc_out="$(cd "$doctor_dir" && doctor_state="$state_fault_rel" run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
fx_rc=0
fx_out="$(cd "$doctor_dir" && doctor_state="$state_fault_rel" run_doctor_cmd --fix --de gnome --dry-run 2>&1)" || fx_rc=$?
if [[ $'\n'"$st_out" != *$'\n'"Install choices: not recorded ($home_state/lightxdm/install-choices)"$'\n'* ||
  "$doc_out" == *"Dotfile record: FAIL"* || $fx_rc -ne 0 || -e "$doctor_dir/sudo.log" ]]; then
  state_fault_ok=0
  state_fault_report+=" relative-state [--status, --doctor, --fix --de gnome] rc=$doc_rc/$fx_rc status=[$st_out] out=[$doc_out] fix=[$fx_out];"
fi

if [[ $EUID -ne 0 ]]; then
  # A custom XDG_STATE_HOME at 0600 and ~/.local/state at 0644 hide valid records: the walk-up names the
  # directory, in --doctor's Dotfile record row (in the doctor's own form, with no Install choices row) and --fix
  # --de too. The modes go back before each reset (rm -rf).
  for state_fault_case in "$doctor_state 600" "$home_state 644"; do
    read -r state_fault_dir state_fault_mode <<<"$state_fault_case"
    reset_doctor_gnome_fixture
    if [[ "$state_fault_dir" == "$home_state" ]]; then
      mkdir -p "$home_state/lightxdm"
      cp "$doctor_state/lightxdm/install-choices" "$home_state/lightxdm/"
    fi
    chmod "$state_fault_mode" "$state_fault_dir"
    printf -v state_fault_msg 'Cannot search or write %s for %s/lightxdm/install-choices; fix permissions on %s (chmod u+rwx -- %q) and re-run.' \
      "$state_fault_dir" "$state_fault_dir" "$state_fault_dir" "$state_fault_dir"
    check_state_fault "unsearchable-$state_fault_mode" "$state_fault_dir" "$state_fault_msg" \
      "unsafe state path: $state_fault_dir cannot be searched"
    state_fault_msg="${state_fault_msg/install-choices/installed-dotfiles}"
    printf -v state_fault_doc 'Dotfile record: FAIL (%s is unsearchable — fix with: chmod u+rwx -- %q)' "$state_fault_dir" "$state_fault_dir"
    doc_rc=0
    doc_out="$(doctor_state="$state_fault_dir" run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
    fx_rc=0
    fx_out="$(doctor_state="$state_fault_dir" run_doctor_cmd --fix --de gnome --dry-run 2>&1)" || fx_rc=$?
    # Under bash -x too, with the message on a line of its own.
    fx_x_rc=0
    fx_x_out="$(DOCTOR_XTRACE=1 doctor_state="$state_fault_dir" run_doctor_cmd --fix --de gnome --dry-run 2>&1)" || fx_x_rc=$?
    chmod 755 "$state_fault_dir"
    if [[ $doc_rc -ne 1 || $'\n'"$doc_out"$'\n' != *$'\n'"$state_fault_doc"$'\n'* || "$doc_out" == *"Install choices:"* ||
      $fx_rc -ne 1 || "$fx_out" != *"=> ERROR: $state_fault_msg"* || -e "$doctor_dir/sudo.log" ]]; then
      state_fault_ok=0
      state_fault_report+=" unsearchable-$state_fault_mode [--doctor, --fix --de gnome] rc=$doc_rc/$fx_rc out=[$doc_out] fix=[$fx_out];"
    fi
    if [[ $fx_x_rc -ne 1 || $'\n'"$fx_x_out"$'\n' != *$'\n'"=> ERROR: $state_fault_msg"$'\n'* ]]; then
      state_fault_ok=0
      state_fault_report+=" unsearchable-$state_fault_mode [traced --fix --de gnome] rc=$fx_x_rc messages=[$(grep -e '^=> ' <<<"$fx_x_out" || true)];"
    fi
  done

  reset_doctor_gnome_fixture
  chmod 000 "$doctor_state/lightxdm/install-choices"
  printf -v state_fault_msg 'Cannot read %s; fix permissions on %s (chmod u+r -- %q) and re-run.' \
    "$doctor_state/lightxdm/install-choices" "$doctor_state/lightxdm/install-choices" "$doctor_state/lightxdm/install-choices"
  check_state_fault unreadable-choices "$doctor_state" "$state_fault_msg" "unreadable"
  # In a state directory lightXDM cannot write too: the unreadable check runs before the write-mode walk-up, so the
  # remedy stays chmod u+r, which is all the commands need to read the saved choices.
  chmod 555 "$doctor_state/lightxdm"
  check_state_fault unreadable-in-readonly "$doctor_state" "$state_fault_msg" "unreadable" "Cannot search or write"
  chmod 755 "$doctor_state/lightxdm"
  # --doctor's Install choices row gives the same paste-ready chmod as the writers.
  doc_rc=0
  doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
  chmod 644 "$doctor_state/lightxdm/install-choices"
  printf -v state_fault_doc 'Install choices: FAIL (%s is unreadable; fix permissions on %s (chmod u+r -- %q))' \
    "$doctor_state/lightxdm/install-choices" "$doctor_state/lightxdm/install-choices" "$doctor_state/lightxdm/install-choices"
  if [[ $doc_rc -ne 1 || $'\n'"$doc_out"$'\n' != *$'\n'"$state_fault_doc"$'\n'* ]]; then
    state_fault_ok=0
    state_fault_report+=" unreadable-choices [--doctor] rc=$doc_rc out=[$doc_out];"
  fi

  # An unreadable installed-dotfiles gets the same chmod in --doctor's Dotfile record row and from --fix --de,
  # which stops on it before sudo.
  reset_doctor_gnome_fixture
  printf '%s  .bash_profile\n' "$(sha256sum <"$doctor_home/.bash_profile" | awk '{print $1}')" \
    >"$doctor_state/lightxdm/installed-dotfiles"
  chmod 000 "$doctor_state/lightxdm/installed-dotfiles"
  doc_rc=0
  doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
  fx_rc=0
  fx_out="$(run_doctor_cmd --fix --de gnome --dry-run 2>&1)" || fx_rc=$?
  chmod 644 "$doctor_state/lightxdm/installed-dotfiles"
  printf -v state_fault_doc 'Dotfile record: FAIL (%s is unreadable; fix permissions on %s (chmod u+r -- %q))' \
    "$doctor_state/lightxdm/installed-dotfiles" "$doctor_state/lightxdm/installed-dotfiles" "$doctor_state/lightxdm/installed-dotfiles"
  printf -v state_fault_msg 'ERROR: %s is unreadable; fix permissions on %s (chmod u+r -- %q) before running --fix.' \
    "$doctor_state/lightxdm/installed-dotfiles" "$doctor_state/lightxdm/installed-dotfiles" "$doctor_state/lightxdm/installed-dotfiles"
  if [[ $doc_rc -ne 1 || $'\n'"$doc_out"$'\n' != *$'\n'"$state_fault_doc"$'\n'* ||
    $fx_rc -ne 1 || "$fx_out" != *"=> $state_fault_msg"* || -e "$doctor_dir/sudo.log" ]]; then
    state_fault_ok=0
    state_fault_report+=" unreadable-record [--doctor, --fix --de gnome] rc=$doc_rc/$fx_rc out=[$doc_out] fix=[$fx_out];"
  fi

  # A symlinked install-choices, even to an unreadable file, gets no chmod (it would follow the link): it is left
  # to the ask for an install, which replaces it.
  reset_doctor_gnome_fixture
  mv "$doctor_state/lightxdm/install-choices" "$doctor_dir/choices-target"
  chmod 000 "$doctor_dir/choices-target"
  ln -s "$doctor_dir/choices-target" "$doctor_state/lightxdm/install-choices"
  up_rc=0
  up_out="$(run_doctor_cmd --update --dry-run 2>&1)" || up_rc=$?
  st_out="$(run_doctor_cmd --status 2>&1)" || true
  chmod 644 "$doctor_dir/choices-target"
  rm -f "$doctor_dir/choices-target"
  if [[ $up_rc -ne 1 || "$up_out" == *chmod* ||
    "$up_out" != *"=> No saved install choices in $doctor_state/lightxdm/install-choices; run $CMD_INSTALL with your options first."* ||
    $'\n'"$st_out" != *$'\n'"Install choices: symlink ignored ($doctor_state/lightxdm/install-choices)"$'\n'* ]]; then
    state_fault_ok=0
    state_fault_report+=" symlinked-choices rc=$up_rc out=[$up_out] status=[$st_out];"
  fi

  # A state directory lightXDM cannot write is named before any ask for an install, which could not save the
  # choices there either; --pam-only and --login-mode read them too. --status names it, and --doctor fails on it
  # with the remedy and the install that saves the choices. The mode goes back before the next reset.
  reset_doctor_gnome_fixture
  rm -f "$doctor_state/lightxdm/install-choices"
  chmod 555 "$doctor_state/lightxdm"
  printf -v state_fault_msg 'Cannot search or write %s for %s/install-choices; fix permissions on %s (chmod u+rwx -- %q) and re-run.' \
    "$doctor_state/lightxdm" "$doctor_state/lightxdm" "$doctor_state/lightxdm" "$doctor_state/lightxdm"
  printf -v state_fault_doc 'Install choices: FAIL (%s is not writable, so the install choices cannot be saved — fix with: chmod u+rwx -- %q, then re-run %s --de <id>)' \
    "$doctor_state/lightxdm" "$doctor_state/lightxdm" "$CMD_INSTALL"
  for state_fault_args in "--update --dry-run" "--recover --dry-run" "--fix --dry-run" "--pam-only --dry-run" \
    "--login-mode password --dry-run"; do
    up_rc=0
    # shellcheck disable=SC2086 # intentional word splitting over literal flag combinations
    up_out="$(run_doctor_cmd $state_fault_args 2>&1)" || up_rc=$?
    if [[ $up_rc -ne 1 || "$up_out" != *"=> $state_fault_msg"* || "$up_out" == *"No saved install choices"* ||
      -e "$doctor_dir/sudo.log" ]]; then
      state_fault_ok=0
      state_fault_report+=" unwritable-state [$state_fault_args] rc=$up_rc out=[$up_out];"
    fi
  done
  doc_rc=0
  doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
  st_rc=0
  st_out="$(run_doctor_cmd --status 2>&1)" || st_rc=$?
  st_js="$(run_doctor_cmd --status --json 2>/dev/null)" || st_rc=$?
  chmod 755 "$doctor_state/lightxdm"
  if [[ $doc_rc -ne 1 || "$doc_out" != *"$state_fault_doc"* || "$doc_out" != *"Doctor: FAIL"* || $st_rc -ne 0 ||
    $'\n'"$st_out" != *$'\n'"Install choices: not recorded; $doctor_state/lightxdm cannot be written ($doctor_state/lightxdm/install-choices)"$'\n'* ]] ||
    ! state_choices_json_is "$st_js" not-recorded; then
    state_fault_ok=0
    state_fault_report+=" unwritable-state [--doctor, --status] rc=$doc_rc/$st_rc out=[$doc_out] status=[$st_out] json=[$st_js];"
  fi

  # The same with the state under the home, where the walk-up stays inside the home. Only the runs get that state: the
  # reset keeps its own. The mode goes back before the next reset.
  reset_doctor_gnome_fixture
  mkdir -p "$home_state/lightxdm"
  chmod 555 "$home_state/lightxdm"
  printf -v state_fault_doc 'Install choices: FAIL (%s is not writable, so the install choices cannot be saved — fix with: chmod u+rwx -- %q, then re-run %s --de <id>)' \
    "$home_state/lightxdm" "$home_state/lightxdm" "$CMD_INSTALL"
  doc_rc=0
  doc_out="$(doctor_state="$home_state" run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
  st_rc=0
  st_out="$(doctor_state="$home_state" run_doctor_cmd --status 2>&1)" || st_rc=$?
  chmod 755 "$home_state/lightxdm"
  if [[ $doc_rc -ne 1 || "$doc_out" != *"$state_fault_doc"* || $st_rc -ne 0 ||
    $'\n'"$st_out" != *$'\n'"Install choices: not recorded; $home_state/lightxdm cannot be written ($home_state/lightxdm/install-choices)"$'\n'* ]]; then
    state_fault_ok=0
    state_fault_report+=" unwritable-home-state [--doctor, --status] rc=$doc_rc/$st_rc out=[$doc_out] status=[$st_out];"
  fi

  # A symlinked install-choices, or one with no desktop recorded, there: the readers stop on that directory too, and
  # the install that replaces the link or records a desktop could not save the choices, so --doctor fails naming the
  # file's condition, then the directory with its remedy, and --status names the directory; the --json states stay.
  # The mode goes back before the next reset, whose rm -rf could not empty the directory otherwise.
  for state_fault_case in "symlink-ignored|is a symlink|symlink ignored" \
    "readable|has no desktop recorded|readable, no desktop recorded"; do
    IFS='|' read -r state_fault_kind state_fault_what state_fault_st <<<"$state_fault_case"
    reset_doctor_gnome_fixture
    if [[ "$state_fault_kind" == symlink-ignored ]]; then
      mv "$doctor_state/lightxdm/install-choices" "$doctor_dir/choices-target"
      ln -s "$doctor_dir/choices-target" "$doctor_state/lightxdm/install-choices"
    else
      printf 'no_packages=0\n' >"$doctor_state/lightxdm/install-choices"
    fi
    chmod 555 "$doctor_state/lightxdm"
    printf -v state_fault_doc 'Install choices: FAIL (%s %s and %s is not writable, so the install choices cannot be saved — fix with: chmod u+rwx -- %q, then re-run %s --de <id>)' \
      "$doctor_state/lightxdm/install-choices" "$state_fault_what" "$doctor_state/lightxdm" "$doctor_state/lightxdm" "$CMD_INSTALL"
    doc_rc=0
    doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
    st_rc=0
    st_out="$(run_doctor_cmd --status 2>&1)" || st_rc=$?
    st_js="$(run_doctor_cmd --status --json 2>/dev/null)" || st_rc=$?
    chmod 755 "$doctor_state/lightxdm"
    rm -f "$doctor_dir/choices-target"
    if [[ $doc_rc -ne 1 || "$doc_out" != *"$state_fault_doc"* || "$doc_out" != *"Doctor: FAIL"* || $st_rc -ne 0 ||
      $'\n'"$st_out" != *$'\n'"Install choices: $state_fault_st; $doctor_state/lightxdm cannot be written ($doctor_state/lightxdm/install-choices)"$'\n'* ]] ||
      ! state_choices_json_is "$st_js" "$state_fault_kind"; then
      state_fault_ok=0
      state_fault_report+=" unwritable-state-$state_fault_kind [--doctor, --status] rc=$doc_rc/$st_rc out=[$doc_out] status=[$st_out] json=[$st_js];"
    fi
  done

  # A symlinked state directory keeps its own --status row, with no unwritable directory after it, even when the
  # directory it points to cannot be written: it must become a real directory first. The mode goes back, and the
  # target goes, before the next reset, whose rm -rf removes only the link.
  reset_doctor_gnome_fixture
  mv "$doctor_state/lightxdm" "$doctor_dir/ro-state-target"
  ln -s "$doctor_dir/ro-state-target" "$doctor_state/lightxdm"
  chmod 555 "$doctor_dir/ro-state-target"
  st_rc=0
  st_out="$(run_doctor_cmd --status 2>&1)" || st_rc=$?
  chmod 755 "$doctor_dir/ro-state-target"
  rm -rf "$doctor_dir/ro-state-target"
  if [[ $st_rc -ne 0 ||
    $'\n'"$st_out" != *$'\n'"Install choices: symlink ignored: $doctor_state/lightxdm is a symlink ($doctor_state/lightxdm/install-choices)"$'\n'* ]]; then
    state_fault_ok=0
    state_fault_report+=" symlinked-unwritable-state [--status] rc=$st_rc status=[$st_out];"
  fi

  # A directory install-choices there: rm cannot remove it from that directory, so the five commands name the
  # directory first, with no ask to remove the file (a re-run asks once the directory can be written), and --doctor
  # names the directory before the removal, which the install it names needs to save the choices (its mv -T cannot
  # replace a directory). The mode goes back before the next reset, whose rm -rf could not empty the directory otherwise.
  reset_doctor_gnome_fixture
  rm -f "$doctor_state/lightxdm/install-choices"
  mkdir "$doctor_state/lightxdm/install-choices"
  chmod 555 "$doctor_state/lightxdm"
  printf -v state_fault_doc 'Install choices: FAIL (%s is not writable, so the install choices cannot be saved — fix with: chmod u+rwx -- %q, then remove %s (not a regular file) and re-run %s --de <id>)' \
    "$doctor_state/lightxdm" "$doctor_state/lightxdm" "$doctor_state/lightxdm/install-choices" "$CMD_INSTALL"
  for state_fault_args in "--update --dry-run" "--recover --dry-run" "--fix --dry-run" "--pam-only --dry-run" \
    "--login-mode password --dry-run" --doctor; do
    state_fault_want="=> $state_fault_msg"
    [[ "$state_fault_args" != --doctor ]] || state_fault_want="$state_fault_doc"
    up_rc=0
    # shellcheck disable=SC2086 # intentional word splitting over literal flag combinations
    up_out="$(run_doctor_cmd $state_fault_args 2>&1)" || up_rc=$?
    if [[ $up_rc -ne 1 || "$up_out" != *"$state_fault_want"* || "$up_out" == *"remove it"* || -e "$doctor_dir/sudo.log" ]]; then
      state_fault_ok=0
      state_fault_report+=" dir-choices-in-readonly [$state_fault_args] rc=$up_rc out=[$up_out];"
    fi
  done
  chmod 755 "$doctor_state/lightxdm"

  # XDG_STATE_HOME at / (unwritable) or below /root (unsearchable), neither of which the user can chown back, gets no
  # chmod of that system directory: the remedy points XDG_STATE_HOME at a directory they can write. Each call sets
  # the state alone, as reset_doctor_gnome_fixture removes $doctor_state.
  if [[ ! -w / && ! -e /lightxdm && ! -L /lightxdm ]]; then
    for state_fault_args in "--update --dry-run" "--recover --dry-run" "--fix --dry-run" "--pam-only --dry-run" \
      "--login-mode password --dry-run"; do
      up_rc=0
      # shellcheck disable=SC2086 # intentional word splitting over literal flag combinations
      up_out="$(doctor_state=/ run_doctor_cmd $state_fault_args 2>&1)" || up_rc=$?
      if [[ $up_rc -ne 1 || "$up_out" == *"fix permissions on /"* ||
        "$up_out" != *"=> Cannot search or write / (owned by root) for //lightxdm/install-choices; point XDG_STATE_HOME at a directory you can write, then re-run."* ]]; then
        state_fault_ok=0
        state_fault_report+=" root-state [$state_fault_args] rc=$up_rc out=[$up_out];"
      fi
    done
    doc_rc=0
    doc_out="$(doctor_state=/ run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
    if [[ $doc_rc -ne 1 ||
      "$doc_out" != *"Install choices: FAIL (/ is not writable (owned by root), so the install choices cannot be saved — point XDG_STATE_HOME at a directory you can write, then re-run $CMD_INSTALL --de <id>)"* ]]; then
      state_fault_ok=0
      state_fault_report+=" root-state [--doctor] rc=$doc_rc out=[$doc_out];"
    fi
    # A missing home with no XDG_STATE_HOME: the write-mode walk-up would climb out of the home to /, which the Home
    # directory check covers, so --doctor names no state directory and --status keeps "not recorded".
    doc_out="$(doctor_state="" doctor_home=/lightxdm/home run_doctor_cmd --doctor 2>&1)" || true
    st_out="$(doctor_state="" doctor_home=/lightxdm/home run_doctor_cmd --status 2>&1)" || true
    if [[ "$doc_out" != *"Home directory: FAIL (/lightxdm/home)"* || "$doc_out" == *"Install choices:"* ||
      $'\n'"$st_out" != *$'\n'"Install choices: not recorded (/lightxdm/home/.local/state/lightxdm/install-choices)"$'\n'* ]]; then
      state_fault_ok=0
      state_fault_report+=" missing-home-state [--doctor, --status] out=[$doc_out] status=[$st_out];"
    fi
  else
    skip "an XDG_STATE_HOME at / pointed elsewhere, and no state directory named for a missing home (/ is writable or /lightxdm exists)"
  fi
  if [[ -d /root && ! -x /root ]]; then
    doc_rc=0
    doc_out="$(doctor_state=/root/state run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
    fx_rc=0
    fx_out="$(doctor_state=/root/state run_doctor_cmd --fix --de gnome --dry-run 2>&1)" || fx_rc=$?
    if [[ $doc_rc -ne 1 ||
      "$doc_out" != *"Dotfile record: FAIL (/root is unsearchable (owned by root) — point XDG_STATE_HOME at a directory you can write)"* ||
      $fx_rc -ne 1 || "$fx_out" != *"=> ERROR: Cannot search or write /root (owned by root) for /root/state/lightxdm/installed-dotfiles; point XDG_STATE_HOME at a directory you can write, then re-run."* ]]; then
      state_fault_ok=0
      state_fault_report+=" state-below-root [--doctor, --fix --de gnome] rc=$doc_rc/$fx_rc out=[$doc_out] fix=[$fx_out];"
    fi
  else
    skip "an XDG_STATE_HOME below /root pointed elsewhere (/root is missing or searchable)"
  fi
else
  skip "install-choices in a state directory lightXDM cannot search or write, and an unreadable or symlinked one (running as root)"
fi

# A symlinked install-choices, even to a directory, is left to the ask for an install (which replaces it), not
# taken for a directory install-choices.
reset_doctor_gnome_fixture
rm -f "$doctor_state/lightxdm/install-choices"
mkdir "$doctor_dir/choices-dir"
ln -s "$doctor_dir/choices-dir" "$doctor_state/lightxdm/install-choices"
for state_fault_args in "--update --dry-run" "--recover --dry-run" "--fix --dry-run"; do
  up_rc=0
  # shellcheck disable=SC2086 # intentional word splitting over literal flag combinations
  up_out="$(run_doctor_cmd $state_fault_args 2>&1)" || up_rc=$?
  if [[ $up_rc -ne 1 || "$up_out" == *"is not a regular file"* ||
    "$up_out" != *"=> No saved install choices in $doctor_state/lightxdm/install-choices; run $CMD_INSTALL with your options first."* ]]; then
    state_fault_ok=0
    state_fault_report+=" symlinked-choices-dir [$state_fault_args] rc=$up_rc out=[$up_out];"
  fi
done
rmdir "$doctor_dir/choices-dir"

if [[ $state_fault_ok -eq 1 ]]; then
  pass "--update, --recover and a bare --fix name a symlinked, non-directory or unsearchable state path and a non-regular or unreadable install-choices (as --status does once), and then a state directory they cannot write, before a non-regular install-choices in it (as --pam-only, --login-mode and --doctor do, and --status, also with a symlinked or desktop-less install-choices there and under the home); --doctor and --fix fail on an unsearchable state directory or a file in its place (--fix with the same message line under bash -x); an XDG_STATE_HOME at or below a system directory the user cannot fix (/, /root) is pointed elsewhere; a relative XDG_STATE_HOME uses the home default, and a symlinked install-choices, even to a directory, an ask for an install"
else
  fail "hidden install-choices paths:$state_fault_report"
fi

# --login-mode password --dry-run plans to disable a lightXDM autologin drop-in whose account is missing
# (getent exit 2) and suppresses the "autologin account" warning because --disable removes the drop-in.
reset_doctor_gnome_fixture
chmod 755 "$doctor_etc/lightxdm"
printf '%s\n' "$((EUID == 0 ? 1000 : EUID))" >"$doctor_etc/lightxdm/owner-uid"
chmod 644 "$doctor_etc/lightxdm/owner-uid"
cat >"$doctor_etc/getty@tty1.service.d/lightxdm-autologin.conf" <<'EOF'
[Service]
ExecStart=
ExecStart=-/sbin/agetty --noclear --autologin missinguser %I $TERM
EOF
lm_miss_rc=0
lm_miss_out="$(MACHINE_OWNER_FILE="$doctor_etc/lightxdm/owner-uid" DOCTOR_GETENT_FAIL_USER=missinguser \
  DOCTOR_GETENT_FAIL_RC=2 run_doctor_cmd --login-mode password --dry-run 2>&1)" || lm_miss_rc=$?
if [[ $lm_miss_rc -eq 0 && ! -e "$doctor_dir/sudo.log" &&
  "$lm_miss_out" == *"TTY1 autologin: disable ($doctor_etc/getty@tty1.service.d/lightxdm-autologin.conf)"* &&
  "$lm_miss_out" != *"autologin account"* ]]; then
  pass "install.sh --login-mode password --dry-run disables a missing-account autologin drop-in without warning about the account"
else
  fail "install.sh --login-mode password --dry-run missing autologin account (rc=$lm_miss_rc): $lm_miss_out"
fi

# ---------------------------------------------------------------------------
# A saved de= outside the desktop-id character set reads as no saved desktop everywhere
# ---------------------------------------------------------------------------
bad_de_ok=1
bad_de_report=""
bad_de_file="$doctor_state/lightxdm/install-choices"
# The last de= line wins: a corrupted one after a valid one leaves no desktop.
for bad_de_content in 'de=x/../y\nno_packages=1\n' 'de=gnome\nde=x/../y\nno_packages=1\n'; do
  reset_doctor_gnome_fixture
  printf '%b' "$bad_de_content" >"$bad_de_file"
  doc_out="$(run_doctor_cmd --doctor 2>&1)" || true
  st_out="$(run_doctor_cmd --status 2>&1)" || true
  up_rc=0
  up_out="$(run_doctor_cmd --update --non-interactive 2>&1)" || up_rc=$?
  pf_out="$(run_doctor_cmd --preflight 2>&1)" || true
  if [[ "$doc_out" != *"Install choices: WARN ($bad_de_file has no desktop recorded)"* || "$doc_out" == *"Session template:"* ||
    $'\n'"$st_out" != *$'\n'"Install choices: readable, no desktop recorded ($bad_de_file)"$'\n'* ||
    $up_rc -ne 1 || "$up_out" != *"=> No saved install choices in $bad_de_file; run $CMD_INSTALL with your options first."* ||
    "$pf_out" != *"Existing setup: choices file present at $bad_de_file — inspect with: $CMD_INSTALL --status"* ||
    "$pf_out" == *"recorded for"* ||
    "$doc_out$st_out$up_out$pf_out" == *"x/../y"* || -e "$doctor_dir/sudo.log" ]]; then
    bad_de_ok=0
    bad_de_report+=" [$bad_de_content] rc=$up_rc doctor=[$doc_out] status=[$st_out] update=[$up_out] preflight=[$pf_out];"
  fi
done
# Valid built-in and custom ids still read as saved, and a valid last de= wins over a corrupted earlier one.
for bad_de_case in 'gnome|de=x/../y\nde=gnome\nno_packages=1\n' 'gnome|de=gnome\nno_packages=1\n' 'my-wm_2|de=my-wm_2\nno_packages=1\n'; do
  IFS='|' read -r bad_de_want bad_de_content <<<"$bad_de_case"
  reset_doctor_gnome_fixture
  printf '%b' "$bad_de_content" >"$bad_de_file"
  st_out="$(run_doctor_cmd --status 2>&1)" || true
  pf_out="$(run_doctor_cmd --preflight 2>&1)" || true
  if [[ $'\n'"$st_out" != *$'\n'"Install choices: de=$bad_de_want, --no-packages ($bad_de_file)"$'\n'* ||
    "$pf_out" != *"Existing setup: recorded for $bad_de_want"* ]]; then
    bad_de_ok=0
    bad_de_report+=" [$bad_de_content] status=[$st_out] preflight=[$pf_out];"
  fi
done
reset_doctor_gnome_fixture
if [[ $bad_de_ok -eq 1 ]]; then
  pass "a saved de= outside the desktop-id character set reads as no saved desktop: --doctor warns with no Session template row, --status shows no desktop, and --update stops with No saved install choices before any sudo, and --preflight names the choices file for --status instead of a recorded desktop; valid ids are unchanged"
else
  fail "corrupted saved de=:$bad_de_report"
fi

# ---------------------------------------------------------------------------
# install.sh --doctor reports non-regular and missing launchers when install-choices lacks de
# ---------------------------------------------------------------------------
doc_node_ok=1
doc_node_report=""

# 1) Missing install-choices + ~/.wayland-session symlink to a directory fails loudly
reset_doctor_gnome_fixture
rm -f "$doctor_state/lightxdm/install-choices" "$doctor_home/.wayland-session" "$doctor_etc/lightxdm/pam-keyring" "$doctor_etc/lightxdm/gnome-session-type.conf"
cat >"$doctor_etc/pam.d/login" <<'EOF'
#%PAM-1.0
auth       include      system-local-login
session    include      system-local-login
EOF
mkdir -p "$doctor_home/dir-launcher"
ln -s "$doctor_home/dir-launcher" "$doctor_home/.wayland-session"
doc_rc=0
doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 1 || "$doc_out" != *"Session launcher: FAIL"* || "$doc_out" != *"symlink to a non-regular file"* || "$doc_out" == *"Doctor: PASS"* ]]; then
  doc_node_ok=0
  doc_node_report+=" dir-wl-symlink-node rc=$doc_rc out=[$doc_out];"
fi

# 2) Missing install-choices + ~/.xinitrc directory fails as non-regular file
rm -rf "$doctor_home/.wayland-session" "$doctor_home/.xinitrc"
mkdir -p "$doctor_home/.xinitrc"
doc_rc=0
doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
rmdir "$doctor_home/.xinitrc"
if [[ $doc_rc -ne 1 || "$doc_out" != *"Session launcher: FAIL ($doctor_home/.xinitrc is not a regular file — move it aside, then run: $CMD_INSTALL --de <id>)"* ||
  "$doc_out" == *"restore with:"* || "$doc_out" == *"Doctor: PASS"* ]]; then
  doc_node_ok=0
  doc_node_report+=" dir-xi-node rc=$doc_rc out=[$doc_out];"
fi

# 2b) The same advice for a FIFO ~/.xinitrc and a FIFO ~/.wayland-session, which an install would block on
for doc_node_fifo in .xinitrc .wayland-session; do
  mkfifo "$doctor_home/$doc_node_fifo"
  doc_rc=0
  doc_out="$(DOCTOR_TIMEOUT=60 run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
  rm -f "$doctor_home/$doc_node_fifo"
  if [[ $doc_rc -ne 1 || "$doc_out" != *"Session launcher: FAIL ($doctor_home/$doc_node_fifo is not a regular file — move it aside, then run: $CMD_INSTALL --de <id>)"* ||
    "$doc_out" == *"Doctor: PASS"* ]]; then
    doc_node_ok=0
    doc_node_report+=" fifo-$doc_node_fifo-node rc=$doc_rc out=[$doc_out];"
  fi
done

# 3) install-choices without de= and no launchers reports missing launcher FAIL
printf 'no_packages=1\n' >"$doctor_state/lightxdm/install-choices"
doc_rc=0
doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 1 || "$doc_out" != *"Install choices: WARN"* || "$doc_out" != *"Session launcher: FAIL (missing"* ]]; then
  doc_node_ok=0
  doc_node_report+=" empty-de-missing-launchers rc=$doc_rc out=[$doc_out];"
fi

# 4) Missing install-choices + valid ~/.xinitrc still passes cleanly
rm -f "$doctor_state/lightxdm/install-choices"
cp "$REPO_ROOT/dotfiles/.xinitrc-xfce" "$doctor_home/.xinitrc"
chmod 755 "$doctor_home/.xinitrc"
doc_rc=0
doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 0 || "$doc_out" != *"Session launcher: ok ($doctor_home/.xinitrc via startx)"* || "$doc_out" != *"Doctor: PASS"* ]]; then
  doc_node_ok=0
  doc_node_report+=" valid-xi-node rc=$doc_rc out=[$doc_out];"
fi

# 4b) A non-executable ~/.wayland-session beside a valid ~/.xinitrc: the login hook runs startx, so no chmod +x advice
cp "$REPO_ROOT/dotfiles/.wayland-session-gnome" "$doctor_home/.wayland-session"
chmod 644 "$doctor_home/.wayland-session"
doc_rc=0
doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 0 || "$doc_out" != *"Session launcher: ok ($doctor_home/.xinitrc via startx)"* || "$doc_out" == *"chmod +x"* || "$doc_out" != *"Doctor: PASS"* ]]; then
  doc_node_ok=0
  doc_node_report+=" nonexec-wl-valid-xi-node rc=$doc_rc out=[$doc_out];"
fi

# 5) Directory symlink at ~/.gpg-agent-gnome fails --doctor cleanly and keeps the restore advice (--recover
# replaces a symlink)
reset_doctor_gnome_fixture
rm -f "$doctor_home/.gpg-agent-gnome"
mkdir -p "$doctor_home/dir-gpg-helper"
ln -s "$doctor_home/dir-gpg-helper" "$doctor_home/.gpg-agent-gnome"
doc_rc=0
doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 1 || "$doc_out" != *"Helper dotfiles: FAIL"* ||
  "$doc_out" != *"symlink to a non-regular file — inspect or restore with: $CMD_INSTALL --recover)"* || "$doc_out" == *"Doctor: PASS"* ]]; then
  doc_node_ok=0
  doc_node_report+=" dir-helper-symlink rc=$doc_rc out=[$doc_out];"
fi
rm -rf "$doctor_home/dir-gpg-helper"

if [[ $doc_node_ok -eq 1 ]]; then
  pass "install.sh --doctor detects non-regular and missing session launchers even when install-choices lacks de"
else
  fail "install.sh --doctor empty-de launcher checks:$doc_node_report"
fi

# ---------------------------------------------------------------------------
# install.sh --doctor default keyring / wallet mismatch warnings and quiet matches
# ---------------------------------------------------------------------------
doctor_default_ok=1
doctor_default_report=""

# 1) GNOME backend: absent ~/.local/share/keyrings/default adds no warning
reset_doctor_gnome_fixture
rm -rf "$doctor_home/.local/share/keyrings"
doc_rc=0
doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 0 || "$doc_out" == *"Default keyring"* || "$doc_out" == *"WARN"* ]]; then
  doctor_default_ok=0
  doctor_default_report+=" gnome-absent rc=$doc_rc out=[$doc_out];"
fi

# 2) GNOME backend: matching 'login' collection stays quiet (no warning)
reset_doctor_gnome_fixture
mkdir -p "$doctor_home/.local/share/keyrings"
printf 'login\n' >"$doctor_home/.local/share/keyrings/default"
doc_rc=0
doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 0 || "$doc_out" == *"Default keyring"* || "$doc_out" == *"WARN"* ]]; then
  doctor_default_ok=0
  doctor_default_report+=" gnome-match rc=$doc_rc out=[$doc_out];"
fi

# 3) GNOME backend: mismatched default keyring emits WARN with fix instructions
printf 'Default_keyring\n' >"$doctor_home/.local/share/keyrings/default"
doc_rc=0
doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 0 || "$doc_out" != *"Default keyring: WARN"* ||
  "$doc_out" != *"default keyring is \"Default_keyring\""* ||
  "$doc_out" != *"PAM unlocks login"* ||
  "$doc_out" != *"seahorse"* ||
  "$doc_out" != *"echo login > $doctor_home/.local/share/keyrings/default"* ||
  "$doc_out" != *"Doctor: PASS (0 issue(s), 1 warning(s))"* ]]; then
  doctor_default_ok=0
  doctor_default_report+=" gnome-mismatch rc=$doc_rc out=[$doc_out];"
fi

# 4) GNOME backend with custom XDG_DATA_HOME: mismatched keyring respects XDG_DATA_HOME
mkdir -p "$doctor_dir/custom_data/keyrings"
printf 'other_keyring\n' >"$doctor_dir/custom_data/keyrings/default"
doc_rc=0
doc_out="$( ( export XDG_DATA_HOME="$doctor_dir/custom_data"; run_doctor_cmd --doctor 2>&1 ) )" || doc_rc=$?
if [[ $doc_rc -ne 0 || "$doc_out" != *"Default keyring: WARN"* ||
  "$doc_out" != *"default keyring is \"other_keyring\""* ||
  "$doc_out" != *"echo login > $doctor_dir/custom_data/keyrings/default"* ]]; then
  doctor_default_ok=0
  doctor_default_report+=" gnome-xdg-mismatch rc=$doc_rc out=[$doc_out];"
fi

# 5) GNOME backend --doctor --json structured output
doc_rc=0
doc_js="$(run_doctor_cmd --doctor --json 2>"$doctor_dir/doc_js_gnome.err")" || doc_rc=$?
if [[ $doc_rc -ne 0 || -s "$doctor_dir/doc_js_gnome.err" ]] ||
  ! JSON_OUT="$doc_js" PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
d = json.loads(os.environ["JSON_OUT"])
assert d["healthy"] is True
assert d["warnings"] == 1
assert d["issues"] == 0
checks = {c["name"]: c for c in d["checks"]}
assert "Default keyring" in checks
assert checks["Default keyring"]["status"] == "warn"
assert "seahorse" in checks["Default keyring"]["detail"]
assert "echo login >" in checks["Default keyring"]["detail"]
PY
then
  doctor_default_ok=0
  doctor_default_report+=" gnome-json rc=$doc_rc err=$(cat "$doctor_dir/doc_js_gnome.err" 2>/dev/null) out=[$doc_js];"
fi

# 6) An unknown saved keyring= is dropped, as --update drops it, so de=gnome still checks the GNOME default
reset_doctor_gnome_fixture
rm -f "$doctor_etc/lightxdm/pam-keyring"
printf 'de=gnome\nno_packages=1\nkeyring=bogus\n' >"$doctor_state/lightxdm/install-choices"
mkdir -p "$doctor_home/.local/share/keyrings"
printf 'other\n' >"$doctor_home/.local/share/keyrings/default"
doc_rc=0
doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 0 || "$doc_out" != *"Default keyring: WARN (default keyring is \"other\" (PAM unlocks login)"* ]]; then
  doctor_default_ok=0
  doctor_default_report+=" unknown-saved-keyring rc=$doc_rc out=[$doc_out];"
fi

# Helper to set up clean KWallet fixture
reset_doctor_gnome_fixture
mv "$doctor_home/.gpg-agent-gnome" "$doctor_home/.gpg-agent-kwallet"
rm -f "$doctor_home/.wayland-session" "$doctor_etc/lightxdm/gnome-session-type.conf"
printf 'de=plasma\nno_packages=1\n' >"$doctor_state/lightxdm/install-choices"
cp "$REPO_ROOT/dotfiles/.wayland-session-plasma" "$doctor_home/.wayland-session"
chmod 755 "$doctor_home/.wayland-session"
mkdir -p "$doctor_root/usr/lib"
printf '#!/usr/bin/env bash\nexit 0\n' >"$doctor_root/usr/lib/plasma-dbus-run-session-if-needed"
printf '#!/usr/bin/env bash\nexit 0\n' >"$doctor_root/usr/bin/startplasma-wayland"
chmod +x "$doctor_root/usr/lib/plasma-dbus-run-session-if-needed" "$doctor_root/usr/bin/startplasma-wayland"
: >"$doctor_root/usr/lib/security/pam_kwallet5.so"
printf 'kwallet\n' >"$doctor_etc/lightxdm/pam-keyring"
cat >"$doctor_etc/pam.d/login" <<EOF
#%PAM-1.0
auth       include      system-local-login
$PAM_KWALLET_AUTH
session    include      system-local-login
$PAM_KWALLET_SESSION
EOF

# 6) KWallet backend: absent ~/.config/kwalletrc adds no warning
rm -f "$doctor_home/.config/kwalletrc"
doc_rc=0
doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 0 || "$doc_out" == *"Default keyring"* || "$doc_out" == *"WARN"* ]]; then
  doctor_default_ok=0
  doctor_default_report+=" kwallet-absent rc=$doc_rc out=[$doc_out];"
fi

# 7) KWallet backend: kwalletrc without Default Wallet stays quiet
cat >"$doctor_home/.config/kwalletrc" <<'EOF'
[Wallet]
First Use=false
EOF
doc_rc=0
doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 0 || "$doc_out" == *"Default keyring"* || "$doc_out" == *"WARN"* ]]; then
  doctor_default_ok=0
  doctor_default_report+=" kwallet-no-key rc=$doc_rc out=[$doc_out];"
fi

# 8) KWallet backend: matching 'Default Wallet=kdewallet' (with Enabled=true or absent) stays quiet
cat >"$doctor_home/.config/kwalletrc" <<'EOF'
[Wallet]
Default Wallet=kdewallet
First Use=false
EOF
doc_rc=0
doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 0 || "$doc_out" == *"Default keyring"* || "$doc_out" == *"WARN"* ]]; then
  doctor_default_ok=0
  doctor_default_report+=" kwallet-match rc=$doc_rc out=[$doc_out];"
fi

cat >"$doctor_home/.config/kwalletrc" <<'EOF'
[Wallet]
Enabled=true
Default Wallet=kdewallet
First Use=false
[Auto Allow]
Enabled=false
EOF
doc_rc=0
doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 0 || "$doc_out" == *"Default keyring"* || "$doc_out" == *"WARN"* ]]; then
  doctor_default_ok=0
  doctor_default_report+=" kwallet-enabled-true rc=$doc_rc out=[$doc_out];"
fi

# 8b) KWallet backend: 'Enabled=false' (any case) or 'Enabled=0' in [Wallet] emits WARN with fix instructions
for kw_disabled_val in "false" "FALSE" "0"; do
  cat >"$doctor_home/.config/kwalletrc" <<EOF
[Wallet]
Enabled=$kw_disabled_val
First Use=false
EOF
  doc_rc=0
  doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
  if [[ $doc_rc -ne 0 || "$doc_out" != *"Default keyring: WARN"* ||
    "$doc_out" != *"KDE Wallet is disabled"* ||
    "$doc_out" != *"kwalletmanager"* ||
    "$doc_out" != *"System Settings"* ||
    "$doc_out" != *"Enabled=true"* ||
    "$doc_out" != *"$doctor_home/.config/kwalletrc"* ||
    "$doc_out" != *"Doctor: PASS (0 issue(s), 1 warning(s))"* ]]; then
    doctor_default_ok=0
    doctor_default_report+=" kwallet-disabled-$kw_disabled_val rc=$doc_rc out=[$doc_out];"
  fi
done

# 9) KWallet backend: mismatched 'Default Wallet=mywallet' emits WARN with fix instructions
cat >"$doctor_home/.config/kwalletrc" <<'EOF'
[Wallet]
Default Wallet=mywallet
First Use=false
EOF
doc_rc=0
doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 0 || "$doc_out" != *"Default keyring: WARN"* ||
  "$doc_out" != *"default wallet is \"mywallet\""* ||
  "$doc_out" != *"PAM unlocks kdewallet"* ||
  "$doc_out" != *"kwalletmanager"* ||
  "$doc_out" != *"set Default Wallet=kdewallet in $doctor_home/.config/kwalletrc"* ||
  "$doc_out" != *"Doctor: PASS (0 issue(s), 1 warning(s))"* ]]; then
  doctor_default_ok=0
  doctor_default_report+=" kwallet-mismatch rc=$doc_rc out=[$doc_out];"
fi

# 10) KWallet backend with custom XDG_CONFIG_HOME: mismatched wallet respects XDG_CONFIG_HOME
mkdir -p "$doctor_dir/custom_conf/autostart"
cp "$doctor_home/$gpg_tty_entry" "$doctor_dir/custom_conf/autostart/"
cat >"$doctor_dir/custom_conf/kwalletrc" <<'EOF'
[Wallet]
Default Wallet=otherwallet
EOF
doc_rc=0
doc_out="$( ( export XDG_CONFIG_HOME="$doctor_dir/custom_conf"; run_doctor_cmd --doctor 2>&1 ) )" || doc_rc=$?
if [[ $doc_rc -ne 0 || "$doc_out" != *"Default keyring: WARN"* ||
  "$doc_out" != *"default wallet is \"otherwallet\""* ||
  "$doc_out" != *"set Default Wallet=kdewallet in $doctor_dir/custom_conf/kwalletrc"* ]]; then
  doctor_default_ok=0
  doctor_default_report+=" kwallet-xdg-mismatch rc=$doc_rc out=[$doc_out];"
fi

# 11) KWallet backend --doctor --json structured output
doc_rc=0
doc_js="$(run_doctor_cmd --doctor --json 2>"$doctor_dir/doc_js_kwallet.err")" || doc_rc=$?
if [[ $doc_rc -ne 0 || -s "$doctor_dir/doc_js_kwallet.err" ]] ||
  ! JSON_OUT="$doc_js" PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
d = json.loads(os.environ["JSON_OUT"])
assert d["healthy"] is True
assert d["warnings"] == 1
assert d["issues"] == 0
checks = {c["name"]: c for c in d["checks"]}
assert "Default keyring" in checks
assert checks["Default keyring"]["status"] == "warn"
assert "kwalletmanager" in checks["Default keyring"]["detail"]
assert "Default Wallet=kdewallet" in checks["Default keyring"]["detail"]
PY
then
  doctor_default_ok=0
  doctor_default_report+=" kwallet-json rc=$doc_rc err=$(cat "$doctor_dir/doc_js_kwallet.err" 2>/dev/null) out=[$doc_js];"
fi

# 12) GNOME with no_keyring=0 after uninstall.sh --keyring-only (no PAM keyring lines, PAM_KEYRING_STATE absent): skips Default keyring warning
reset_doctor_gnome_fixture
printf 'de=gnome\nno_packages=1\nno_keyring=0\n' >"$doctor_state/lightxdm/install-choices"
rm -f "$doctor_etc/lightxdm/pam-keyring"
cat >"$doctor_etc/pam.d/login" <<EOF
#%PAM-1.0
auth       include      system-local-login
# lightXDM: GNOME on TTY1 needs a wayland session type (uninstall.sh removes this)
session    [success=2 default=ignore] pam_succeed_if.so quiet tty notin tty1:/dev/tty1
session    [success=1 default=ignore] pam_succeed_if.so quiet user != testuser
session    optional   pam_env.so readenv=0 user_readenv=0 conffile=$doctor_etc/lightxdm/gnome-session-type.conf
session    include      system-local-login
EOF
mkdir -p "$doctor_home/.local/share/keyrings"
printf 'other\n' >"$doctor_home/.local/share/keyrings/default"
doc_rc=0
doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 0 || "$doc_out" == *"Default keyring"* || "$doc_out" == *"WARN"* ]]; then
  doctor_default_ok=0
  doctor_default_report+=" gnome-keyring-removed rc=$doc_rc out=[$doc_out];"
fi

# 13) Same fixture with PAM_KEYRING_STATE present (gnome) still emits the Default keyring warning
printf 'gnome\n' >"$doctor_etc/lightxdm/pam-keyring"
doc_rc=0
doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 1 || "$doc_out" != *"Default keyring: WARN"* ||
  "$doc_out" != *"default keyring is \"other\""* ||
  "$doc_out" != *"PAM unlocks login"* ]]; then
  doctor_default_ok=0
  doctor_default_report+=" gnome-record-present-warns rc=$doc_rc out=[$doc_out];"
fi

# Cleanup custom test directories
rm -rf "$doctor_dir/custom_data" "$doctor_dir/custom_conf"

if [[ $doctor_default_ok -eq 1 ]]; then
  pass "install.sh --doctor warns when default GNOME keyring or KWallet wallet differs from PAM unlock collection"
else
  fail "install.sh --doctor default keyring/wallet checks:$doctor_default_report"
fi

# ---------------------------------------------------------------------------
# install.sh --doctor warns when an encrypted login keyring or Blowfish kdewallet
# was last written before the account's last password change
# ---------------------------------------------------------------------------
doctor_kpw_ok=1
doctor_kpw_report=""

# 1) GNOME backend: older encrypted login.keyring warns in prose and --json (warn-only, exit 0)
reset_doctor_gnome_fixture
mkdir -p "$doctor_home/.local/share/keyrings"
gnome_login_keyring="$doctor_home/.local/share/keyrings/login.keyring"
printf 'GnomeKeyring\n\r\0\n\0\0\0\0' >"$gnome_login_keyring"
touch -d '@1790856000' "$gnome_login_keyring" # 2026-10-01T12:00:00Z
doc_rc=0
doc_out="$( ( export TZ=UTC; DOCTOR_CHAGE_LAST_CHANGE='Nov 29, 2026' run_doctor_cmd --doctor 2>&1 ) )" || doc_rc=$?
if [[ $doc_rc -ne 0 || "$doc_out" != *"Keyring password: WARN"* ||
  "$doc_out" != *"$gnome_login_keyring"* ||
  "$doc_out" != *"2026-10-01"* || "$doc_out" != *"2026-11-29"* ||
  "$doc_out" != *"seahorse"* || "$doc_out" != *"Login keyring"* ||
  "$doc_out" != *"Change Password"* || "$doc_out" != *"old password first"* ||
  "$doc_out" != *"login password"* ||
  "$doc_out" != *"Doctor: PASS (0 issue(s), 1 warning(s))"* ]]; then
  doctor_kpw_ok=0
  doctor_kpw_report+=" gnome-older-prose rc=$doc_rc out=[$doc_out];"
fi

doc_rc=0
doc_js="$( ( export TZ=UTC; DOCTOR_CHAGE_LAST_CHANGE='Nov 29, 2026' run_doctor_cmd --doctor --json 2>"$doctor_dir/doc_js_kpw_gnome.err" ) )" || doc_rc=$?
if [[ $doc_rc -ne 0 || -s "$doctor_dir/doc_js_kpw_gnome.err" ]] ||
  ! JSON_OUT="$doc_js" KEYRING_PATH="$gnome_login_keyring" PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
d = json.loads(os.environ["JSON_OUT"])
assert d["healthy"] is True, d
assert d["status"] == "warn", d
assert d["issues"] == 0, d
assert d["warnings"] == 1, d
checks = {c["name"]: c for c in d["checks"]}
assert "Keyring password" in checks, checks
assert "Default keyring" not in checks, checks
row = checks["Keyring password"]
assert row["status"] == "warn", row
for needle in (os.environ["KEYRING_PATH"], "2026-10-01", "2026-11-29", "seahorse", "Login keyring", "Change Password", "old password first", "login password"):
    assert needle in row["detail"], (needle, row["detail"])
PY
then
  doctor_kpw_ok=0
  doctor_kpw_report+=" gnome-older-json rc=$doc_rc err=$(cat "$doctor_dir/doc_js_kpw_gnome.err" 2>/dev/null) out=[$doc_js];"
fi

# 2) GNOME backend: custom XDG_DATA_HOME is respected
mkdir -p "$doctor_dir/custom_pw_data/keyrings"
printf 'GnomeKeyring\n\r\0\n\0\0\0\0' >"$doctor_dir/custom_pw_data/keyrings/login.keyring"
touch -d '@1790942400' "$doctor_dir/custom_pw_data/keyrings/login.keyring" # 2026-10-02T12:00:00Z
doc_rc=0
doc_out="$( ( export TZ=UTC XDG_DATA_HOME="$doctor_dir/custom_pw_data"; DOCTOR_CHAGE_LAST_CHANGE='Nov 29, 2026' run_doctor_cmd --doctor 2>&1 ) )" || doc_rc=$?
if [[ $doc_rc -ne 0 || "$doc_out" != *"Keyring password: WARN"* ||
  "$doc_out" != *"$doctor_dir/custom_pw_data/keyrings/login.keyring"* ||
  "$doc_out" != *"2026-10-02"* || "$doc_out" != *"2026-11-29"* ]]; then
  doctor_kpw_ok=0
  doctor_kpw_report+=" gnome-xdg-older rc=$doc_rc out=[$doc_out];"
fi

# 3) GNOME backend: same-day (including midnight) and newer encrypted keyrings give no row
for kpw_ts in '@1795910400' '@1795953600' '@1796472000'; do # 2026-11-29T00:00:00Z, 2026-11-29T12:00:00Z, 2026-12-05T12:00:00Z
  touch -d "$kpw_ts" "$gnome_login_keyring"
  doc_rc=0
  doc_out="$( ( export TZ=UTC; DOCTOR_CHAGE_LAST_CHANGE='Nov 29, 2026' run_doctor_cmd --doctor 2>&1 ) )" || doc_rc=$?
  if [[ $doc_rc -ne 0 || "$doc_out" == *"Keyring password"* || "$doc_out" == *"WARN"* || "$doc_out" != *"Doctor: PASS" ]]; then
    doctor_kpw_ok=0
    doctor_kpw_report+=" gnome-not-older($kpw_ts) rc=$doc_rc out=[$doc_out];"
  fi
done

# 4) GNOME backend: older encrypted keyring with failing, missing, never, must-change or unparsable chage gives no row
touch -d '@1790856000' "$gnome_login_keyring"
doc_rc=0
doc_out="$( ( export TZ=UTC; DOCTOR_CHAGE_EXIT=1 DOCTOR_CHAGE_LAST_CHANGE='Nov 29, 2026' run_doctor_cmd --doctor 2>&1 ) )" || doc_rc=$?
if [[ $doc_rc -ne 0 || "$doc_out" == *"Keyring password"* || "$doc_out" == *"WARN"* ]]; then
  doctor_kpw_ok=0
  doctor_kpw_report+=" gnome-chage-fail rc=$doc_rc out=[$doc_out];"
fi
for kpw_bad_chage in "never" "password must be changed" "not-a-date" "" "---" "2026"; do
  doc_rc=0
  doc_out="$( ( export TZ=UTC; DOCTOR_CHAGE_LAST_CHANGE="$kpw_bad_chage" run_doctor_cmd --doctor 2>&1 ) )" || doc_rc=$?
  if [[ $doc_rc -ne 0 || "$doc_out" == *"Keyring password"* || "$doc_out" == *"WARN"* ]]; then
    doctor_kpw_ok=0
    doctor_kpw_report+=" gnome-chage-bad($kpw_bad_chage) rc=$doc_rc out=[$doc_out];"
  fi
done

kpw_no_chage_bin="$doctor_dir/no_chage_bin"
rm -rf "$kpw_no_chage_bin"
mkdir -p "$kpw_no_chage_bin"
for kpw_stub in "$doctor_bin"/*; do
  [[ "${kpw_stub##*/}" == chage ]] && continue
  ln -s "$kpw_stub" "$kpw_no_chage_bin/${kpw_stub##*/}"
done
for kpw_tool in awk basename bash cat cmp cut date dirname env find grep head ls od readlink sed sha256sum sort stat tr uname wc; do
  if [[ ! -e "$kpw_no_chage_bin/$kpw_tool" ]] && kpw_tool_path="$(PATH=/usr/bin:/bin command -v "$kpw_tool" 2>/dev/null)"; then
    ln -s "$kpw_tool_path" "$kpw_no_chage_bin/$kpw_tool"
  fi
done
doc_rc=0
doc_out="$( ( export TZ=UTC; DOCTOR_PATH="$kpw_no_chage_bin" DOCTOR_CHAGE_LAST_CHANGE='Nov 29, 2026' run_doctor_cmd --doctor 2>&1 ) )" || doc_rc=$?
if [[ $doc_rc -ne 0 || "$doc_out" == *"Keyring password"* || "$doc_out" == *"WARN"* || "$doc_out" != *"Doctor: PASS" ]]; then
  doctor_kpw_ok=0
  doctor_kpw_report+=" gnome-chage-missing rc=$doc_rc out=[$doc_out];"
fi

# 5) GNOME backend: older plaintext keyring, symlinked keyring and absent keyring give no row
printf '[keyring]\ndisplay-name=Login\n' >"$gnome_login_keyring"
touch -d '@1790856000' "$gnome_login_keyring"
doc_rc=0
doc_out="$( ( export TZ=UTC; DOCTOR_CHAGE_LAST_CHANGE='Nov 29, 2026' run_doctor_cmd --doctor 2>&1 ) )" || doc_rc=$?
if [[ $doc_rc -ne 0 || "$doc_out" == *"Keyring password"* || "$doc_out" == *"WARN"* ]]; then
  doctor_kpw_ok=0
  doctor_kpw_report+=" gnome-plaintext rc=$doc_rc out=[$doc_out];"
fi

printf 'GnomeKeyring\n\r\0\n\0\0\0\0' >"$doctor_dir/target_login.keyring"
touch -d '@1790856000' "$doctor_dir/target_login.keyring"
rm -f "$gnome_login_keyring"
ln -s "$doctor_dir/target_login.keyring" "$gnome_login_keyring"
doc_rc=0
doc_out="$( ( export TZ=UTC; DOCTOR_CHAGE_LAST_CHANGE='Nov 29, 2026' run_doctor_cmd --doctor 2>&1 ) )" || doc_rc=$?
if [[ $doc_rc -ne 0 || "$doc_out" == *"Keyring password"* || "$doc_out" == *"WARN"* ]]; then
  doctor_kpw_ok=0
  doctor_kpw_report+=" gnome-symlink rc=$doc_rc out=[$doc_out];"
fi

rm -f "$gnome_login_keyring"
doc_rc=0
doc_out="$( ( export TZ=UTC; DOCTOR_CHAGE_LAST_CHANGE='Nov 29, 2026' run_doctor_cmd --doctor 2>&1 ) )" || doc_rc=$?
if [[ $doc_rc -ne 0 || "$doc_out" == *"Keyring password"* || "$doc_out" == *"WARN"* ]]; then
  doctor_kpw_ok=0
  doctor_kpw_report+=" gnome-absent rc=$doc_rc out=[$doc_out];"
fi

# 6) KWallet backend fixture: older Blowfish CBC (0x03) and Blowfish ECB (0x00) kdewallet.kwl warn (prose + --json)
reset_doctor_gnome_fixture
mv "$doctor_home/.gpg-agent-gnome" "$doctor_home/.gpg-agent-kwallet"
rm -f "$doctor_home/.wayland-session" "$doctor_etc/lightxdm/gnome-session-type.conf"
printf 'de=plasma\nno_packages=1\n' >"$doctor_state/lightxdm/install-choices"
cp "$REPO_ROOT/dotfiles/.wayland-session-plasma" "$doctor_home/.wayland-session"
chmod 755 "$doctor_home/.wayland-session"
mkdir -p "$doctor_root/usr/lib" "$doctor_home/.local/share/kwalletd"
printf '#!/usr/bin/env bash\nexit 0\n' >"$doctor_root/usr/lib/plasma-dbus-run-session-if-needed"
printf '#!/usr/bin/env bash\nexit 0\n' >"$doctor_root/usr/bin/startplasma-wayland"
chmod +x "$doctor_root/usr/lib/plasma-dbus-run-session-if-needed" "$doctor_root/usr/bin/startplasma-wayland"
: >"$doctor_root/usr/lib/security/pam_kwallet5.so"
printf 'kwallet\n' >"$doctor_etc/lightxdm/pam-keyring"
cat >"$doctor_etc/pam.d/login" <<EOF
#%PAM-1.0
auth       include      system-local-login
$PAM_KWALLET_AUTH
session    include      system-local-login
$PAM_KWALLET_SESSION
EOF

kwallet_file="$doctor_home/.local/share/kwalletd/kdewallet.kwl"
printf 'KWALLET\n\r\0\r\n\0\0\3\2\0\0\0\0' >"$kwallet_file"
touch -d '@1790856000' "$kwallet_file"
doc_rc=0
doc_out="$( ( export TZ=UTC; DOCTOR_CHAGE_LAST_CHANGE='Nov 29, 2026' run_doctor_cmd --doctor 2>&1 ) )" || doc_rc=$?
if [[ $doc_rc -ne 0 || "$doc_out" != *"Keyring password: WARN"* ||
  "$doc_out" != *"$kwallet_file"* ||
  "$doc_out" != *"2026-10-01"* || "$doc_out" != *"2026-11-29"* ||
  "$doc_out" != *"kwalletmanager"* || "$doc_out" != *"Change Password"* ||
  "$doc_out" != *"Doctor: PASS (0 issue(s), 1 warning(s))"* ]]; then
  doctor_kpw_ok=0
  doctor_kpw_report+=" kwallet-cbc-older-prose rc=$doc_rc out=[$doc_out];"
fi

doc_rc=0
doc_js="$( ( export TZ=UTC; DOCTOR_CHAGE_LAST_CHANGE='Nov 29, 2026' run_doctor_cmd --doctor --json 2>"$doctor_dir/doc_js_kpw_kwallet.err" ) )" || doc_rc=$?
if [[ $doc_rc -ne 0 || -s "$doctor_dir/doc_js_kpw_kwallet.err" ]] ||
  ! JSON_OUT="$doc_js" KEYRING_PATH="$kwallet_file" PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
d = json.loads(os.environ["JSON_OUT"])
assert d["healthy"] is True, d
assert d["status"] == "warn", d
assert d["issues"] == 0, d
assert d["warnings"] == 1, d
checks = {c["name"]: c for c in d["checks"]}
assert "Keyring password" in checks, checks
assert "Default keyring" not in checks, checks
row = checks["Keyring password"]
assert row["status"] == "warn", row
for needle in (os.environ["KEYRING_PATH"], "2026-10-01", "2026-11-29", "kwalletmanager", "Change Password"):
    assert needle in row["detail"], (needle, row["detail"])
PY
then
  doctor_kpw_ok=0
  doctor_kpw_report+=" kwallet-cbc-older-json rc=$doc_rc err=$(cat "$doctor_dir/doc_js_kpw_kwallet.err" 2>/dev/null) out=[$doc_js];"
fi

# Blowfish ECB (0x00) legacy header also warns
printf 'KWALLET\n\r\0\r\n\0\0\0\0\0\0\0\0' >"$kwallet_file"
touch -d '@1790856000' "$kwallet_file"
doc_rc=0
doc_out="$( ( export TZ=UTC; DOCTOR_CHAGE_LAST_CHANGE='Nov 29, 2026' run_doctor_cmd --doctor 2>&1 ) )" || doc_rc=$?
if [[ $doc_rc -ne 0 || "$doc_out" != *"Keyring password: WARN"* ||
  "$doc_out" != *"kwalletmanager"* || "$doc_out" != *"Doctor: PASS (0 issue(s), 1 warning(s))"* ]]; then
  doctor_kpw_ok=0
  doctor_kpw_report+=" kwallet-ecb-older rc=$doc_rc out=[$doc_out];"
fi

# 7) KWallet backend: GPG-encrypted (cipher 0x02), plaintext, symlink, same-day, newer and failing chage give no row
printf 'KWALLET\n\r\0\r\n\0\0\2\0\0\0\0\0' >"$kwallet_file"
touch -d '@1790856000' "$kwallet_file"
doc_rc=0
doc_out="$( ( export TZ=UTC; DOCTOR_CHAGE_LAST_CHANGE='Nov 29, 2026' run_doctor_cmd --doctor 2>&1 ) )" || doc_rc=$?
if [[ $doc_rc -ne 0 || "$doc_out" == *"Keyring password"* || "$doc_out" == *"WARN"* ]]; then
  doctor_kpw_ok=0
  doctor_kpw_report+=" kwallet-gpg rc=$doc_rc out=[$doc_out];"
fi

printf 'not a kwallet file\n' >"$kwallet_file"
touch -d '@1790856000' "$kwallet_file"
doc_rc=0
doc_out="$( ( export TZ=UTC; DOCTOR_CHAGE_LAST_CHANGE='Nov 29, 2026' run_doctor_cmd --doctor 2>&1 ) )" || doc_rc=$?
if [[ $doc_rc -ne 0 || "$doc_out" == *"Keyring password"* || "$doc_out" == *"WARN"* ]]; then
  doctor_kpw_ok=0
  doctor_kpw_report+=" kwallet-plaintext rc=$doc_rc out=[$doc_out];"
fi

printf 'KWALLET\n\r\0\r\n\0\0\3\2\0\0\0\0' >"$doctor_dir/target_kdewallet.kwl"
touch -d '@1790856000' "$doctor_dir/target_kdewallet.kwl"
rm -f "$kwallet_file"
ln -s "$doctor_dir/target_kdewallet.kwl" "$kwallet_file"
doc_rc=0
doc_out="$( ( export TZ=UTC; DOCTOR_CHAGE_LAST_CHANGE='Nov 29, 2026' run_doctor_cmd --doctor 2>&1 ) )" || doc_rc=$?
if [[ $doc_rc -ne 0 || "$doc_out" == *"Keyring password"* || "$doc_out" == *"WARN"* ]]; then
  doctor_kpw_ok=0
  doctor_kpw_report+=" kwallet-symlink rc=$doc_rc out=[$doc_out];"
fi

rm -f "$kwallet_file"
printf 'KWALLET\n\r\0\r\n\0\0\3\2\0\0\0\0' >"$kwallet_file"
for kpw_ts in '@1795910400' '@1796472000'; do # 2026-11-29T00:00:00Z, 2026-12-05T12:00:00Z
  touch -d "$kpw_ts" "$kwallet_file"
  doc_rc=0
  doc_out="$( ( export TZ=UTC; DOCTOR_CHAGE_LAST_CHANGE='Nov 29, 2026' run_doctor_cmd --doctor 2>&1 ) )" || doc_rc=$?
  if [[ $doc_rc -ne 0 || "$doc_out" == *"Keyring password"* || "$doc_out" == *"WARN"* ]]; then
    doctor_kpw_ok=0
    doctor_kpw_report+=" kwallet-not-older($kpw_ts) rc=$doc_rc out=[$doc_out];"
  fi
done

touch -d '@1790856000' "$kwallet_file"
doc_rc=0
doc_out="$( ( export TZ=UTC; DOCTOR_CHAGE_EXIT=1 DOCTOR_CHAGE_LAST_CHANGE='Nov 29, 2026' run_doctor_cmd --doctor 2>&1 ) )" || doc_rc=$?
if [[ $doc_rc -ne 0 || "$doc_out" == *"Keyring password"* || "$doc_out" == *"WARN"* ]]; then
  doctor_kpw_ok=0
  doctor_kpw_report+=" kwallet-chage-fail rc=$doc_rc out=[$doc_out];"
fi

# 8) --no-keyring setup (no expected keyring backend) emits no Keyring password row even with an older keyring
reset_doctor_gnome_fixture
printf 'de=gnome\nno_packages=1\nno_keyring=1\n' >"$doctor_state/lightxdm/install-choices"
rm -f "$doctor_etc/lightxdm/pam-keyring"
cat >"$doctor_etc/pam.d/login" <<EOF
#%PAM-1.0
auth       include      system-local-login
# lightXDM: GNOME on TTY1 needs a wayland session type (uninstall.sh removes this)
session    [success=2 default=ignore] pam_succeed_if.so quiet tty notin tty1:/dev/tty1
session    [success=1 default=ignore] pam_succeed_if.so quiet user != testuser
session    optional   pam_env.so readenv=0 user_readenv=0 conffile=$doctor_etc/lightxdm/gnome-session-type.conf
session    include      system-local-login
EOF
mkdir -p "$doctor_home/.local/share/keyrings"
printf 'GnomeKeyring\n\r\0\n\0\0\0\0' >"$gnome_login_keyring"
touch -d '@1790856000' "$gnome_login_keyring"
doc_rc=0
doc_out="$( ( export TZ=UTC; DOCTOR_CHAGE_LAST_CHANGE='Nov 29, 2026' run_doctor_cmd --doctor 2>&1 ) )" || doc_rc=$?
if [[ $doc_rc -ne 0 || "$doc_out" == *"Keyring password"* || "$doc_out" == *"WARN"* ]]; then
  doctor_kpw_ok=0
  doctor_kpw_report+=" no-keyring-skips rc=$doc_rc out=[$doc_out];"
fi

# 9) Timezone boundaries: chage reports UTC days, so keyring mtime is compared in UTC
reset_doctor_gnome_fixture
mkdir -p "$doctor_home/.local/share/keyrings"
printf 'GnomeKeyring\n\r\0\n\0\0\0\0' >"$gnome_login_keyring"
# 2026-11-29T02:00:00Z is still 2026-11-28 locally west of UTC (UTC-10 16:00, America/New_York 21:00): no row
touch -d '@1795917600' "$gnome_login_keyring"
for kpw_tz in Pacific/Honolulu America/New_York; do
  doc_rc=0
  doc_out="$( ( export TZ="$kpw_tz"; DOCTOR_CHAGE_LAST_CHANGE='Nov 29, 2026' run_doctor_cmd --doctor 2>&1 ) )" || doc_rc=$?
  if [[ $doc_rc -ne 0 || "$doc_out" == *"Keyring password"* || "$doc_out" == *"WARN"* || "$doc_out" != *"Doctor: PASS" ]]; then
    doctor_kpw_ok=0
    doctor_kpw_report+=" tz-west-same-utc-day($kpw_tz) rc=$doc_rc out=[$doc_out];"
  fi
done
# 2026-11-28T23:00:00Z is already 2026-11-29 locally east of UTC (UTC+13 12:00, Asia/Tokyo 08:00): warns naming 2026-11-28
touch -d '@1795906800' "$gnome_login_keyring"
for kpw_tz in Pacific/Tongatapu Asia/Tokyo; do
  doc_rc=0
  doc_out="$( ( export TZ="$kpw_tz"; DOCTOR_CHAGE_LAST_CHANGE='Nov 29, 2026' run_doctor_cmd --doctor 2>&1 ) )" || doc_rc=$?
  if [[ $doc_rc -ne 0 || "$doc_out" != *"Keyring password: WARN"* ||
    "$doc_out" != *"$gnome_login_keyring"* ||
    "$doc_out" != *"2026-11-28"* || "$doc_out" != *"2026-11-29"* ||
    "$doc_out" != *"Doctor: PASS (0 issue(s), 1 warning(s))"* ]]; then
    doctor_kpw_ok=0
    doctor_kpw_report+=" tz-east-earlier-utc-day($kpw_tz) rc=$doc_rc out=[$doc_out];"
  fi
done
# 2026-03-08 00:00 does not exist in America/Havana (DST springs forward at midnight): chage's day must be parsed in UTC
if kpw_havana_z="$(TZ=America/Havana date -d '2026-03-08 01:00' +%z 2>/dev/null)" && [[ "$kpw_havana_z" == "-0400" ]]; then
  touch -d '@1772884800' "$gnome_login_keyring" # 2026-03-07T12:00:00Z
  doc_rc=0
  doc_out="$( ( export TZ=America/Havana; DOCTOR_CHAGE_LAST_CHANGE='Mar 08, 2026' run_doctor_cmd --doctor 2>&1 ) )" || doc_rc=$?
  if [[ $doc_rc -ne 0 || "$doc_out" != *"Keyring password: WARN"* ||
    "$doc_out" != *"$gnome_login_keyring"* ||
    "$doc_out" != *"2026-03-07"* || "$doc_out" != *"2026-03-08"* ||
    "$doc_out" != *"Doctor: PASS (0 issue(s), 1 warning(s))"* ]]; then
    doctor_kpw_ok=0
    doctor_kpw_report+=" tz-dst-midnight(America/Havana) rc=$doc_rc out=[$doc_out];"
  fi
else
  skip "install.sh --doctor keyring password DST-at-midnight check (America/Havana tzdata unavailable)"
fi

rm -rf "$doctor_dir/custom_pw_data" "$kpw_no_chage_bin" "$doctor_dir/target_login.keyring" "$doctor_dir/target_kdewallet.kwl"

if [[ $doctor_kpw_ok -eq 1 ]]; then
  pass "install.sh --doctor warns when encrypted login keyring or Blowfish kdewallet predates the last password change"
else
  fail "install.sh --doctor keyring password age checks:$doctor_kpw_report"
fi

# ---------------------------------------------------------------------------
# install.sh --doctor checks ~/.bash_profile and ~/.gpg-agent-* for Bash syntax
# ---------------------------------------------------------------------------
doc_shell_syntax_ok=1
doc_shell_syntax_report=""

# 1) Valid ~/.bash_profile (no shebang, with extglob) and valid shebangless ~/.gpg-agent-gnome keep --doctor unchanged
reset_doctor_gnome_fixture
{
  cat "$REPO_ROOT/dotfiles/.bash_profile"
  # shellcheck disable=SC2016  # literal template text written to a fixture
  printf '\n# extglob test\nif [[ "${XDG_SESSION_TYPE:-}" == @(wayland|x11) ]]; then\n  :\nfi\n'
} >"$doctor_home/.bash_profile"
printf '# valid shebangless gpg helper\nexport GPG_TEST_VAR=1\n' >"$doctor_home/.gpg-agent-gnome"
doc_rc=0
doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 0 || "$doc_out" != *"Doctor: PASS" || "$doc_out" == *"WARN"* || "$doc_out" == *"FAIL"* || "$doc_out" == *"Shell syntax"* ]]; then
  doc_shell_syntax_ok=0
  doc_shell_syntax_report+=" valid-bp-and-helper rc=$doc_rc out=[$doc_out];"
fi

# 2) Syntax-broken ~/.bash_profile (even without shebang and with TTY1 trigger) fails with parse error and --recover
reset_doctor_gnome_fixture
{
  cat "$REPO_ROOT/dotfiles/.bash_profile"
  printf '\nif true; then\n'
} >"$doctor_home/.bash_profile"
doc_rc=0
doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 1 || "$doc_out" != *"Shell syntax: FAIL"* ||
  "$doc_out" != *"$doctor_home/.bash_profile"* ||
  "$doc_out" != *"syntax error"* ||
  "$doc_out" != *"--recover"* ||
  "$doc_out" == *"--update"* ||
  "$doc_out" == *"lightxdm-update"* ]]; then
  doc_shell_syntax_ok=0
  doc_shell_syntax_report+=" broken-bash-profile rc=$doc_rc out=[$doc_out];"
fi

# 3) Syntax-broken shebangless ~/.gpg-agent-gnome fails with parse error and --recover
reset_doctor_gnome_fixture
printf '# broken helper without shebang\nif true; then\n' >"$doctor_home/.gpg-agent-gnome"
doc_rc=0
doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 1 || "$doc_out" != *"Shell syntax: FAIL"* ||
  "$doc_out" != *"$doctor_home/.gpg-agent-gnome"* ||
  "$doc_out" != *"syntax error"* ||
  "$doc_out" != *"--recover"* ]]; then
  doc_shell_syntax_ok=0
  doc_shell_syntax_report+=" broken-gpg-gnome rc=$doc_rc out=[$doc_out];"
fi

# 4) Syntax-broken shebangless ~/.gpg-agent-kwallet fails with parse error and --recover
reset_doctor_gnome_fixture
printf '# broken kwallet helper without shebang\nif true; then\n' >"$doctor_home/.gpg-agent-kwallet"
doc_rc=0
doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 1 || "$doc_out" != *"Shell syntax: FAIL"* ||
  "$doc_out" != *"$doctor_home/.gpg-agent-kwallet"* ||
  "$doc_out" != *"syntax error"* ||
  "$doc_out" != *"--recover"* ]]; then
  doc_shell_syntax_ok=0
  doc_shell_syntax_report+=" broken-gpg-kwallet rc=$doc_rc out=[$doc_out];"
fi

# 5) Multiple broken shell/helper files emit a single unique "Shell syntax" check in --doctor --json
reset_doctor_gnome_fixture
{
  cat "$REPO_ROOT/dotfiles/.bash_profile"
  printf '\nif true; then\n'
} >"$doctor_home/.bash_profile"
printf 'if true; then\n' >"$doctor_home/.gpg-agent-gnome"
doc_rc=0
doc_js_syntax="$(run_doctor_cmd --doctor --json 2>"$doctor_dir/doc_js_syntax.err")" || doc_rc=$?
if [[ $doc_rc -ne 1 || -s "$doctor_dir/doc_js_syntax.err" ]] ||
  ! JSON_OUT="$doc_js_syntax" BP_PATH="$doctor_home/.bash_profile" GPG_PATH="$doctor_home/.gpg-agent-gnome" PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
d = json.loads(os.environ["JSON_OUT"])
names = [c["name"] for c in d["checks"]]
assert len(names) == len(set(names)), names
checks = {c["name"]: c for c in d["checks"]}
assert checks["Shell syntax"]["status"] == "fail", checks
detail = checks["Shell syntax"]["detail"]
assert os.environ["BP_PATH"] in detail, detail
assert os.environ["GPG_PATH"] in detail, detail
assert "syntax error" in detail, detail
assert "--recover" in detail, detail
assert d["issues"] == sum(1 for c in d["checks"] if c["status"] == "fail"), d
PY
then
  doc_shell_syntax_ok=0
  doc_shell_syntax_report+=" broken-multi-json rc=$doc_rc err=$(cat "$doctor_dir/doc_js_syntax.err" 2>/dev/null) out=[$doc_js_syntax];"
fi

# 6) Unreadable GPG helpers are skipped by bash -n and handled by Helper dotfiles, which says to fix their
# permissions: --recover refuses the active one (~/.gpg-agent-gnome here) and leaves the inactive one as it is
if [[ $EUID -ne 0 ]]; then
  printf -v doc_q_gnome '%q' "$doctor_home/.gpg-agent-gnome"
  printf -v doc_q_kwallet '%q' "$doctor_home/.gpg-agent-kwallet"
  reset_doctor_gnome_fixture
  printf 'if true; then\n' >"$doctor_home/.gpg-agent-gnome"
  printf 'if true; then\n' >"$doctor_home/.gpg-agent-kwallet"
  chmod 000 "$doctor_home/.gpg-agent-gnome" "$doctor_home/.gpg-agent-kwallet"
  doc_rc=0
  doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
  chmod 744 "$doctor_home/.gpg-agent-gnome" "$doctor_home/.gpg-agent-kwallet" 2>/dev/null || true
  if [[ $doc_rc -ne 1 || "$doc_out" == *"Shell syntax"* ||
    "$doc_out" != *"Helper dotfiles: FAIL ($doctor_home/.gpg-agent-gnome is unreadable; $doctor_home/.gpg-agent-kwallet is unreadable — fix with: chmod u+r -- $doc_q_gnome && chmod u+r -- $doc_q_kwallet)"* ]]; then
    doc_shell_syntax_ok=0
    doc_shell_syntax_report+=" unreadable-gpg-gnome rc=$doc_rc out=[$doc_out];"
  fi

  # 7) A helper that is not a regular file next to an unreadable one gets both remedies on one line
  reset_doctor_gnome_fixture
  rm -f "$doctor_home/.gpg-agent-gnome"
  mkdir "$doctor_home/.gpg-agent-gnome"
  printf '# kwallet helper\n' >"$doctor_home/.gpg-agent-kwallet"
  chmod 000 "$doctor_home/.gpg-agent-kwallet"
  doc_rc=0
  doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
  chmod 744 "$doctor_home/.gpg-agent-kwallet"
  if [[ $doc_rc -ne 1 || "$doc_out" != *"Helper dotfiles: FAIL ($doctor_home/.gpg-agent-gnome is not a regular file; $doctor_home/.gpg-agent-kwallet is unreadable — move $doctor_home/.gpg-agent-gnome aside and fix permissions on $doctor_home/.gpg-agent-kwallet (chmod u+r -- $doc_q_kwallet), then run: $CMD_INSTALL --recover)"* ]]; then
    doc_shell_syntax_ok=0
    doc_shell_syntax_report+=" non-regular-and-unreadable-gpg rc=$doc_rc out=[$doc_out];"
  fi
  # ...and a symlinked one keeps its --recover advice there
  reset_doctor_gnome_fixture
  printf '# gnome helper\n' >"$doctor_home/.gpg-agent-gnome"
  chmod 000 "$doctor_home/.gpg-agent-gnome"
  printf '# kwallet helper\n' >"$doctor_dir/kwallet_target"
  ln -s "$doctor_dir/kwallet_target" "$doctor_home/.gpg-agent-kwallet"
  doc_rc=0
  doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
  chmod 744 "$doctor_home/.gpg-agent-gnome"
  rm -f "$doctor_dir/kwallet_target"
  if [[ $doc_rc -ne 1 || "$doc_out" != *"Helper dotfiles: FAIL ($doctor_home/.gpg-agent-gnome is unreadable; $doctor_home/.gpg-agent-kwallet is a symlink; lightXDM skips symlinks — fix permissions on $doctor_home/.gpg-agent-gnome (chmod u+r -- $doc_q_gnome), then run: $CMD_INSTALL --recover)"* ]]; then
    doc_shell_syntax_ok=0
    doc_shell_syntax_report+=" unreadable-and-symlinked-gpg rc=$doc_rc out=[$doc_out];"
  fi

  # 8) An unsearchable ~/.config/autostart or ~/.config, which --recover refuses too, gets the chmod that fixes it
  for doc_helper_dir in "$doctor_home/.config/autostart" "$doctor_home/.config"; do
    reset_doctor_gnome_fixture
    mkdir -p "$doc_helper_dir"
    chmod 600 "$doc_helper_dir"
    doc_rc=0
    doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
    chmod 755 "$doc_helper_dir"
    printf -v doc_q_dir '%q' "$doc_helper_dir"
    if [[ $doc_rc -ne 1 || "$doc_out" != *"Helper dotfiles: FAIL ($doc_helper_dir is unsearchable — fix with: chmod u+rwx -- $doc_q_dir)"* ]]; then
      doc_shell_syntax_ok=0
      doc_shell_syntax_report+=" unsearchable-dir rc=$doc_rc out=[$doc_out];"
    fi
  done
  # ...and --fix (live and --dry-run) refuses each before sudo with the same remedy: the u+rx chmod --doctor gives
  # for ~/.config and ~/.config/lightxdm, and check_dotfile_dir_writable's line for the autostart directory, also
  # under an XDG_CONFIG_HOME outside the home (a space in it checks the quoting).
  doc_fix_xdg="$doctor_dir/xdg conf"
  for doc_fix_dir in "$doctor_home/.config/lightxdm" "$doctor_home/.config" "$doctor_home/.config/autostart" "$doc_fix_xdg/autostart"; do
    printf -v doc_q_dir '%q' "$doc_fix_dir"
    if [[ "$doc_fix_dir" == */autostart ]]; then
      printf -v doc_fix_want 'ERROR: Cannot search or write %s for %s/lightxdm-gpg-agent-tty.desktop; fix permissions on %s (chmod u+rwx -- %s) and re-run.' \
        "$doc_fix_dir" "$doc_fix_dir" "$doc_fix_dir" "$doc_q_dir"
    else
      doc_fix_want="ERROR: $doc_fix_dir is unsearchable — fix with: chmod u+rx -- $doc_q_dir, then re-run --fix."
    fi
    for doc_fix_mode in --dry-run ""; do
      reset_doctor_gnome_fixture
      mkdir -p "$doc_fix_dir"
      chmod 600 "$doc_fix_dir"
      doc_fix_rc=0
      if [[ "$doc_fix_dir" == "$doc_fix_xdg"/* ]]; then
        doc_fix_out="$( (export XDG_CONFIG_HOME="$doc_fix_xdg"; run_doctor_cmd --fix ${doc_fix_mode:+"$doc_fix_mode"} 2>&1) )" || doc_fix_rc=$?
      else
        doc_fix_out="$(run_doctor_cmd --fix ${doc_fix_mode:+"$doc_fix_mode"} 2>&1)" || doc_fix_rc=$?
      fi
      chmod 755 "$doc_fix_dir"
      if [[ $doc_fix_rc -ne 1 || -e "$doctor_dir/sudo.log" || "$doc_fix_out" != *"$doc_fix_want"* ]]; then
        doc_shell_syntax_ok=0
        doc_shell_syntax_report+=" fix-unsearchable-dir [$doc_fix_dir${doc_fix_mode:+ $doc_fix_mode}] rc=$doc_fix_rc out=[$doc_fix_out];"
      fi
    done
  done
  rm -rf "$doc_fix_xdg"
  # ...and under a home with a space, the text after 'fix with:' pastes as is: it makes an unreadable helper
  # readable and ~/.config/autostart searchable, with no sudo for paths the user owns, and --doctor then
  # passes them.
  doc_sp_home="$doctor_dir/home sp"
  doctor_home="$doc_sp_home" reset_doctor_gnome_fixture
  printf '# gnome helper\n' >"$doc_sp_home/.gpg-agent-gnome"
  mkdir -p "$doc_sp_home/.config/autostart"
  chmod 000 "$doc_sp_home/.gpg-agent-gnome"
  chmod 600 "$doc_sp_home/.config/autostart"
  doc_rc=0
  doc_out="$(doctor_home="$doc_sp_home" run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
  doc_sp_fix="$(sed -n 's/^Helper dotfiles: FAIL (.* — fix with: \(.*\))$/\1/p' <<<"$doc_out")"
  doc_sp_rc=0
  doc_sp_eval="$(eval "$doc_sp_fix" 2>&1)" || doc_sp_rc=$?
  doc_sp_after="$(doctor_home="$doc_sp_home" run_doctor_cmd --doctor 2>&1)" || true
  if [[ $doc_rc -ne 1 || -z "$doc_sp_fix" || "$doc_sp_fix" == *sudo* || $doc_sp_rc -ne 0 || ! -r "$doc_sp_home/.gpg-agent-gnome" ||
    ! -x "$doc_sp_home/.config/autostart" || "$doc_sp_after" == *"Helper dotfiles"* ]]; then
    doc_shell_syntax_ok=0
    doc_shell_syntax_report+=" paste-fix-space-home rc=$doc_rc fix=[$doc_sp_fix] eval-rc=$doc_sp_rc eval=[$doc_sp_eval] out=[$doc_out] after=[$doc_sp_after];"
  fi
  chmod 755 "$doc_sp_home/.config/autostart"
  rm -rf "$doc_sp_home"
fi
# 9) A symlinked ~/.config/autostart or ~/.config stays a warning, whose advice is to make it a real directory and
# then run --recover (which skips it until then); --fix refuses it. A symlinked ~/.config fails Auto-start pause too.
for doc_link_dir in "$doctor_home/.config/autostart" "$doctor_home/.config"; do
  reset_doctor_gnome_fixture
  rm -rf "$doc_link_dir"
  mkdir -p "$doctor_dir/dir_link_target"
  ln -s "$doctor_dir/dir_link_target" "$doc_link_dir"
  doc_rc=0
  doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
  doc_fix_rc=0
  doc_fix_out="$(run_doctor_cmd --fix --dry-run 2>&1)" || doc_fix_rc=$?
  rm -rf "$doc_link_dir" "$doctor_dir/dir_link_target"
  doc_link_rc=0
  [[ $doc_link_dir != "$doctor_home/.config" ]] || doc_link_rc=1
  if [[ $doc_rc -ne $doc_link_rc || $doc_fix_rc -ne 1 ||
    "$doc_out" != *"Helper dotfiles: WARN ($doc_link_dir is not a real directory; lightXDM skips symlinks there — make $doc_link_dir a real directory (--fix refuses it until then), then run: $CMD_INSTALL --recover)"* ||
    "$doc_fix_out" != *"ERROR: $doc_link_dir is not a real directory; lightXDM skips symlinks there."* ]]; then
    doc_shell_syntax_ok=0
    doc_shell_syntax_report+=" symlinked-dir [$doc_link_dir] rc=$doc_rc fix-rc=$doc_fix_rc out=[$doc_out] fix=[$doc_fix_out];"
  fi
done
# ...and next to a helper issue (an unreadable ~/.gpg-agent-gnome), making it real is the first step of the FAIL advice
if [[ $EUID -ne 0 ]]; then
  reset_doctor_gnome_fixture
  printf '# gnome helper\n' >"$doctor_home/.gpg-agent-gnome"
  chmod 000 "$doctor_home/.gpg-agent-gnome"
  mkdir -p "$doctor_dir/dir_link_target"
  rm -rf "$doctor_home/.config/autostart"
  ln -s "$doctor_dir/dir_link_target" "$doctor_home/.config/autostart"
  doc_rc=0
  doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
  chmod 744 "$doctor_home/.gpg-agent-gnome"
  rm -rf "$doctor_home/.config/autostart" "$doctor_dir/dir_link_target"
  if [[ $doc_rc -ne 1 || "$doc_out" != *"Helper dotfiles: FAIL ($doctor_home/.gpg-agent-gnome is unreadable; $doctor_home/.config/autostart is not a real directory; lightXDM skips symlinks there — make $doctor_home/.config/autostart a real directory (--fix refuses it until then) and fix permissions on $doctor_home/.gpg-agent-gnome (chmod u+r -- $doc_q_gnome), then run: $CMD_INSTALL --recover)"* ]]; then
    doc_shell_syntax_ok=0
    doc_shell_syntax_report+=" symlinked-autostart-unreadable-gpg rc=$doc_rc out=[$doc_out];"
  fi
fi

if [[ $doc_shell_syntax_ok -eq 1 ]]; then
  pass "install.sh --doctor checks ~/.bash_profile and ~/.gpg-agent-* for Bash syntax without shebangs and says how to fix unreadable helpers, and --fix refuses an unsearchable ~/.config, ~/.config/lightxdm or autostart directory before sudo with the chmod that fixes it"
else
  fail "install.sh --doctor shell/helper syntax checks:$doc_shell_syntax_report"
fi

# ---------------------------------------------------------------------------
# A path someone else owns gets its owner named: a chown back when it lies below a home the user owns, and
# no chown for $HOME itself, a path outside it or a symlink
# ---------------------------------------------------------------------------
if [[ $EUID -ne 0 ]]; then
  own_report=""
  reset_doctor_gnome_fixture
  rm -rf "$doctor_home/.config/autostart"
  ln -s /usr/share "$doctor_home/.config/autostart"
  # A foreign home, a directory below it, and paths inside and outside this user's home.
  # The owner shown by stat can be nobody on a rootless mount.
  for own_row in "$foreign_home|$foreign_home/.config/autostart/x.desktop" "/usr|/usr/share/x.desktop" \
    "$doctor_home|$doctor_home/.config/autostart/x.desktop" "$doctor_home|/usr/share/x.desktop"; do
    own_row_rc=0
    own_dir=/usr/share
    [[ "${own_row#*|}" != "$foreign_home/.config/autostart/x.desktop" ]] || own_dir="$foreign_home"
    own_expected="$(stat -c %U -- "$own_dir")"
    # shellcheck disable=SC2016 # expand inside the child shell
    own_row_out="$(HOME="${own_row%%|*}" USER=testuser XDG_STATE_HOME="$doctor_state" bash -c 'source "$1/install.sh" && check_dotfile_dir_writable "$2"' \
      _ "$REPO_ROOT" "${own_row#*|}" 2>&1)" || own_row_rc=$?
    if [[ $own_row_rc -ne 1 || "$own_row_out" == *chown* ||
      "$own_row_out" != *" (owned by $own_expected) for ${own_row#*|}; fix permissions on "*" and re-run." ]]; then
      own_report+=" [$own_row: rc=$own_row_rc out=$own_row_out]"
    fi
  done
  rm -f "$doctor_home/.config/autostart"
  # With no install recorded, --doctor names no chmod or chown for an unreadable autostart entry under a
  # ~/.config or ~/.config/autostart symlinked out of the home: the remedy would act on the file there.
  for own_link in "$doctor_home/.config" "$doctor_home/.config/autostart"; do
    reset_doctor_gnome_fixture
    rm -f "$doctor_state/lightxdm/install-choices" "$doctor_home/.wayland-session"
    mkdir -p "$doctor_dir/own_out/autostart"
    : >"$doctor_dir/own_out/autostart/lightxdm-gpg-agent-tty.desktop"
    chmod 000 "$doctor_dir/own_out/autostart/lightxdm-gpg-agent-tty.desktop"
    rm -rf "$own_link"
    ln -s "$doctor_dir/own_out${own_link#"$doctor_home/.config"}" "$own_link"
    own_link_rc=0
    own_link_out="$(run_doctor_cmd --doctor 2>&1)" || own_link_rc=$?
    rm -rf "$own_link" "$doctor_dir/own_out"
    if [[ $own_link_rc -ne 1 || "$own_link_out" != *"Install state: FAIL"* || "$own_link_out" == *chmod* || "$own_link_out" == *chown* ]]; then
      own_report+=" [unreadable entry under symlinked $own_link, no install: rc=$own_link_rc out=$own_link_out]"
    fi
  done
  if command -v bwrap >/dev/null 2>&1 && bwrap --dev-bind / / true >/dev/null 2>&1 && [[ -d /root && ! -x /root ]]; then
    # run_doctor_cmd's env runs install.sh in bwrap, with the root-owned /root over ~/.config/autostart and
    # ~/.config/lightxdm, and for --doctor and --update over $doctor_state/lightxdm as well; the home has a space, so
    # the exact chown pins check the quoting too.
    own_home="$doctor_dir/home sp"
    own_dir="$own_home/.config/autostart"
    own_lxdm="$own_home/.config/lightxdm"
    doctor_home="$own_home" reset_doctor_gnome_fixture
    mkdir -p "$own_dir" "$doctor_dir/bwrap_bin" "$doctor_dir/bwrap_state_bin"
    printf '#!/bin/bash\nexec bwrap --dev-bind / / --ro-bind /root %q --ro-bind /root %q /usr/bin/env "$@"\n' "$own_dir" "$own_lxdm" >"$doctor_dir/bwrap_bin/env"
    printf '#!/bin/bash\nexec bwrap --dev-bind / / --ro-bind /root %q --ro-bind /root %q --ro-bind /root %q /usr/bin/env "$@"\n' \
      "$own_dir" "$own_lxdm" "$doctor_state/lightxdm" >"$doctor_dir/bwrap_state_bin/env"
    chmod +x "$doctor_dir/bwrap_bin/env" "$doctor_dir/bwrap_state_bin/env"
    own_owner="$(bwrap --dev-bind / / --ro-bind /root "$own_dir" stat -c %U -- "$own_dir")" || own_owner=""
    printf -v own_cmd 'sudo chown testuser: -- %q && chmod u+rwx -- %q' "$own_dir" "$own_dir"
    printf -v own_lxdm_cmd 'sudo chown testuser: -- %q && chmod u+rx -- %q' "$own_lxdm" "$own_lxdm"
    own_rc=0
    own_out="$(doctor_home="$own_home" PATH="$doctor_dir/bwrap_bin:$PATH" run_doctor_cmd --recover --dry-run 2>&1)" || own_rc=$?
    own_doc_rc=0
    own_doc_out="$(doctor_home="$own_home" PATH="$doctor_dir/bwrap_state_bin:$PATH" run_doctor_cmd --doctor 2>&1)" || own_doc_rc=$?
    if [[ -z "$own_owner" || $own_rc -ne 1 || $own_doc_rc -ne 1 ||
      "$own_out" != *"Cannot search or write $own_dir (owned by $own_owner) for $own_dir/lightxdm-gpg-agent-tty.desktop; fix permissions on $own_dir ($own_cmd) and re-run."* ||
      "$own_doc_out" != *"Helper dotfiles: FAIL ($own_dir is unsearchable (owned by $own_owner) — fix with: $own_cmd)"* ||
      "$own_doc_out" != *"Auto-start pause: FAIL ($own_lxdm is unsearchable (owned by $own_owner) — fix with: $own_lxdm_cmd)"* ||
      "$own_doc_out" != *"Dotfile record: FAIL ($doctor_state/lightxdm is unsearchable (owned by $own_owner) — fix permissions on $doctor_state/lightxdm)"* ]]; then
      own_report+=" [root-owned ~/.config/autostart, ~/.config/lightxdm and state directory: owner=$own_owner rc=$own_rc/$own_doc_rc out=$own_out doctor=$own_doc_out]"
    fi
    # lightXDM's own state directory keeps its permission remedy in --update too: only XDG_STATE_HOME and the
    # directories above it are pointed elsewhere.
    own_st_rc=0
    own_st_out="$(doctor_home="$own_home" PATH="$doctor_dir/bwrap_state_bin:$PATH" run_doctor_cmd --update --dry-run 2>&1)" || own_st_rc=$?
    if [[ -z "$own_owner" || $own_st_rc -ne 1 ||
      "$own_st_out" != *"=> Cannot search or write $doctor_state/lightxdm (owned by $own_owner) for $doctor_state/lightxdm/install-choices; fix permissions on $doctor_state/lightxdm and re-run."* ]]; then
      own_report+=" [root-owned state directory: owner=$own_owner rc=$own_st_rc out=$own_st_out]"
    fi
    rm -rf "$doctor_dir/bwrap_bin" "$doctor_dir/bwrap_state_bin" "$own_home"
  else
    skip "install.sh names the owner of a root-owned ~/.config/autostart and chowns it back, and keeps the permission remedy for a root-owned lightXDM state directory (needs bwrap, unprivileged user namespaces and an unsearchable /root)"
  fi
  # A system file the user cannot read (root's, so nobody's in bwrap), bound over ~/.bash_profile: --recover
  # --dry-run and --fix --dry-run name its owner and the chown that makes it readable, quoted for the space.
  own_src=""
  for own_try in /etc/shadow /etc/gshadow /etc/sudoers; do
    if [[ -f "$own_try" && ! -r "$own_try" ]]; then
      own_src="$own_try"
      break
    fi
  done
  if [[ -n "$own_src" ]] && command -v bwrap >/dev/null 2>&1 && bwrap --dev-bind / / true >/dev/null 2>&1; then
    own_home="$doctor_dir/home sp"
    own_bp="$own_home/.bash_profile"
    doctor_home="$own_home" reset_doctor_gnome_fixture
    mkdir -p "$doctor_dir/bwrap_bin"
    printf '#!/bin/bash\nexec bwrap --dev-bind / / --ro-bind %q %q /usr/bin/env "$@"\n' "$own_src" "$own_bp" >"$doctor_dir/bwrap_bin/env"
    chmod +x "$doctor_dir/bwrap_bin/env"
    own_bp_owner="$(bwrap --dev-bind / / --ro-bind "$own_src" "$own_bp" stat -c %U -- "$own_bp")" || own_bp_owner=""
    printf -v own_bp_cmd 'sudo chown testuser: -- %q && chmod u+r -- %q' "$own_bp" "$own_bp"
    own_bp_rc=0
    own_bp_out="$(doctor_home="$own_home" PATH="$doctor_dir/bwrap_bin:$PATH" run_doctor_cmd --recover --dry-run 2>&1)" || own_bp_rc=$?
    own_bp_fix_rc=0
    own_bp_fix_out="$(doctor_home="$own_home" PATH="$doctor_dir/bwrap_bin:$PATH" run_doctor_cmd --fix --dry-run 2>&1)" || own_bp_fix_rc=$?
    if [[ -z "$own_bp_owner" || $own_bp_rc -ne 1 || $own_bp_fix_rc -ne 1 ||
      "$own_bp_out" != *"Cannot read $own_bp (owned by $own_bp_owner) to preserve it; fix permissions on $own_bp ($own_bp_cmd) and re-run."* ||
      "$own_bp_fix_out" != *"ERROR: $own_bp is unreadable (owned by $own_bp_owner); fix permissions on $own_bp ($own_bp_cmd) before running --fix."* ]]; then
      own_report+=" [$own_src over ~/.bash_profile: owner=$own_bp_owner rc=$own_bp_rc/$own_bp_fix_rc recover=$own_bp_out fix=$own_bp_fix_out]"
    fi
    rm -rf "$doctor_dir/bwrap_bin" "$own_home"
  else
    skip "install.sh names the owner of a root-owned ~/.bash_profile and chowns it back (needs an unreadable /etc/shadow, /etc/gshadow or /etc/sudoers, bwrap and unprivileged user namespaces)"
  fi
  if [[ -z "$own_report" ]]; then
    pass "permission remedies name another owner, chown such a path back below a home the user owns, and never chown \$HOME, a path outside it or a symlink"
  else
    fail "permission remedies for paths another user owns:$own_report"
  fi
fi

# ---------------------------------------------------------------------------
# install.sh --doctor validates ~/.config/lightxdm user template and warns on unapplied edits
# ---------------------------------------------------------------------------
doc_user_tmpl_ok=1
doc_user_tmpl_report=""

# 1) Broken user template fails Session template with fallback hint even when active launcher is valid
reset_doctor_gnome_fixture
mkdir -p "$doctor_home/.config/lightxdm"
doc_user_tmpl="$doctor_home/.config/lightxdm/.wayland-session-gnome"
printf -v doc_tmpl_move 'mv -T --backup=numbered -- %q %q' "$doc_user_tmpl" "$doc_user_tmpl.broken"
printf '#!/usr/bin/env bash\nif broken; then\nexec /usr/bin/gnome-session\n' >"$doc_user_tmpl"
chmod 755 "$doc_user_tmpl"
doc_rc=0
doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 1 || "$doc_out" != *"Session template: FAIL"* ||
  "$doc_out" != *"Invalid Bash syntax in $doc_user_tmpl"* ||
  "$doc_out" != *"To fall back to the bundled gnome template, move the user template aside"* ||
  "$doc_out" != *"$doc_tmpl_move)"* ||
  "$doc_out" != *"Doctor: FAIL"* ]]; then
  doc_user_tmpl_ok=0
  doc_user_tmpl_report+=" broken-syntax-user-tmpl rc=$doc_rc out=[$doc_out];"
fi

# Broken command in user template also fails Session template with fallback hint
printf '#!/usr/bin/env bash\nexec /usr/bin/missing-gnome-session\n' >"$doc_user_tmpl"
chmod 755 "$doc_user_tmpl"
doc_rc=0
doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 1 || "$doc_out" != *"Session template: FAIL"* ||
  "$doc_out" != *"Missing command: /usr/bin/missing-gnome-session"* ||
  "$doc_out" != *"move the user template aside"* ||
  "$doc_out" != *"$doc_tmpl_move)"* ]]; then
  doc_user_tmpl_ok=0
  doc_user_tmpl_report+=" broken-cmd-user-tmpl rc=$doc_rc out=[$doc_out];"
fi

# 2) Valid user template differing from active launcher warns with update command
cp "$REPO_ROOT/dotfiles/.wayland-session-gnome" "$doc_user_tmpl"
printf '\n# unapplied user template edit\n' >>"$doc_user_tmpl"
chmod 755 "$doc_user_tmpl"
doc_rc=0
doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 0 || "$doc_out" != *"Session template: WARN"* ||
  "$doc_out" != *"$doc_user_tmpl"* ||
  "$doc_out" != *"$doctor_home/.wayland-session"* ||
  ( "$doc_out" != *"--update"* && "$doc_out" != *"lightxdm-update"* ) ||
  "$doc_out" != *"Doctor: PASS (0 issue(s), 1 warning(s))"* ]]; then
  doc_user_tmpl_ok=0
  doc_user_tmpl_report+=" unapplied-user-tmpl rc=$doc_rc out=[$doc_out];"
fi

# 3) Matching user template and active launcher passes without Session template check or warning
cp "$doc_user_tmpl" "$doctor_home/.wayland-session"
chmod 755 "$doctor_home/.wayland-session"
doc_rc=0
doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 0 || "$doc_out" != *"Doctor: PASS" ||
  "$doc_out" == *"Session template"* || "$doc_out" == *"WARN"* || "$doc_out" == *"FAIL"* ]]; then
  doc_user_tmpl_ok=0
  doc_user_tmpl_report+=" matching-user-tmpl rc=$doc_rc out=[$doc_out];"
fi

# 4) User-edited launcher differing from user template does not warn (since --update leaves edited launchers alone)
printf '\n# direct user edit to launcher\n' >>"$doctor_home/.wayland-session"
doc_rc=0
doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 0 || "$doc_out" != *"Doctor: PASS" ||
  "$doc_out" == *"Session template"* || "$doc_out" == *"WARN"* || "$doc_out" == *"FAIL"* ]]; then
  doc_user_tmpl_ok=0
  doc_user_tmpl_report+=" edited-launcher-no-warn rc=$doc_rc out=[$doc_out];"
fi

# 5) Unchanged launcher recorded in installed-dotfiles behind a newer user template warns with update command
mkdir -p "$doctor_state/lightxdm"
doc_recorded_sum="$(sha256sum <"$doctor_home/.wayland-session")"
printf '%s  .wayland-session\n' "${doc_recorded_sum%% *}" >"$doctor_state/lightxdm/installed-dotfiles"
printf '\n# newer user template edit\n' >>"$doc_user_tmpl"
doc_rc=0
doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 0 || "$doc_out" != *"Session template: WARN"* ||
  "$doc_out" != *"$doc_user_tmpl"* ||
  "$doc_out" != *"$doctor_home/.wayland-session"* ||
  ( "$doc_out" != *"--update"* && "$doc_out" != *"lightxdm-update"* ) ||
  "$doc_out" != *"Doctor: PASS (0 issue(s), 1 warning(s))"* ]]; then
  doc_user_tmpl_ok=0
  doc_user_tmpl_report+=" recorded-unchanged-launcher-warn rc=$doc_rc out=[$doc_out];"
fi

# 6) User template symlinked to the active launcher itself fails Session template
ln -sf "$doctor_home/.wayland-session" "$doc_user_tmpl"
doc_rc=0
doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 1 || "$doc_out" != *"Session template: FAIL"* ||
  "$doc_out" != *"The template for gnome is ~/.wayland-session itself: $doc_user_tmpl"* ||
  "$doc_out" != *"move the user template aside"* ||
  "$doc_out" != *"$doc_tmpl_move)"* ||
  "$doc_out" != *"Doctor: FAIL"* ]]; then
  doc_user_tmpl_ok=0
  doc_user_tmpl_report+=" self-linked-user-tmpl rc=$doc_rc out=[$doc_out];"
fi

# 7) Custom Wayland install without its user template resolves as Wayland (no shadow FAIL, no chmod -x advice, hint has --wayland)
reset_doctor_gnome_fixture
rm -f "$doctor_etc/lightxdm/gnome-session-type.conf" "$doctor_home/.config/lightxdm/.wayland-session-sway" "$doctor_home/.config/lightxdm/.xinitrc-sway" "$doctor_home/.xinitrc"
cat >"$doctor_etc/pam.d/login" <<'EOF'
#%PAM-1.0
auth       include      system-local-login
auth       optional   pam_gnome_keyring.so
session    include      system-local-login
session    optional   pam_gnome_keyring.so auto_start
EOF
sha256sum <"$doctor_etc/pam.d/login" | awk '{print $1}' >"$doctor_etc/lightxdm/pam-login-base"
printf 'de=sway\nno_packages=1\n' >"$doctor_state/lightxdm/install-choices"
printf '#!/usr/bin/env bash\nexit 0\n' >"$doctor_home/.wayland-session"
chmod 755 "$doctor_home/.wayland-session"
doc_resolved_sway="$(HOME="$doctor_home" XDG_STATE_HOME="$doctor_state" xinitrc_template sway)"
# Another custom id (an X11 window manager the user may try next) must not inherit sway's ~/.wayland-session.
doc_resolved_dwm="$(HOME="$doctor_home" XDG_STATE_HOME="$doctor_state" xinitrc_template dwm)"
if [[ "$doc_resolved_dwm" != "$REPO_ROOT/dotfiles/.xinitrc-dwm" ]]; then
  doc_user_tmpl_ok=0
  doc_user_tmpl_report+=" other-custom-id-under-wayland resolved=$doc_resolved_dwm;"
fi
doc_rc=0
doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ "$doc_resolved_sway" != "$REPO_ROOT/dotfiles/.wayland-session-sway" ||
  $doc_rc -ne 1 || "$doc_out" != *"Session template: FAIL"* ||
  "$doc_out" != *"--init-template --wayland --de sway"* ||
  "$doc_out" != *"Session launcher: ok ($doctor_home/.wayland-session, Wayland for de=sway)"* ||
  "$doc_out" == *"Wayland launcher shadow"* ||
  "$doc_out" == *"chmod -x ~/.wayland-session"* ||
  "$doc_out" != *"Doctor: FAIL"* ]]; then
  doc_user_tmpl_ok=0
  doc_user_tmpl_report+=" custom-wayland-no-user-tmpl resolved=$doc_resolved_sway rc=$doc_rc out=[$doc_out];"
fi

# 8) Custom X11 install without its user template stays X11 (hint omits --wayland, shadow FAIL preserved when ~/.wayland-session is executable)
rm -f "$doctor_home/.wayland-session" "$doctor_home/.config/lightxdm/.wayland-session-dwm" "$doctor_home/.config/lightxdm/.xinitrc-dwm"
printf 'de=dwm\nno_packages=1\n' >"$doctor_state/lightxdm/install-choices"
cp "$REPO_ROOT/dotfiles/.xinitrc-xfce" "$doctor_home/.xinitrc"
chmod 755 "$doctor_home/.xinitrc"
doc_resolved_dwm="$(HOME="$doctor_home" xinitrc_template dwm)"
doc_rc=0
doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ "$doc_resolved_dwm" != "$REPO_ROOT/dotfiles/.xinitrc-dwm" ||
  $doc_rc -ne 1 || "$doc_out" != *"Session template: FAIL"* ||
  "$doc_out" != *"--init-template --de dwm"* ||
  "$doc_out" == *"--wayland"* ||
  "$doc_out" != *"Session launcher: ok ($doctor_home/.xinitrc via startx for de=dwm)"* ||
  "$doc_out" == *"Wayland launcher shadow"* ||
  "$doc_out" != *"Doctor: FAIL"* ]]; then
  doc_user_tmpl_ok=0
  doc_user_tmpl_report+=" custom-x11-no-user-tmpl resolved=$doc_resolved_dwm rc=$doc_rc out=[$doc_out];"
fi
printf '#!/usr/bin/env bash\nexit 0\n' >"$doctor_home/.wayland-session"
chmod 755 "$doctor_home/.wayland-session"
doc_resolved_dwm_shadow="$(HOME="$doctor_home" xinitrc_template dwm)"
doc_rc=0
doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ "$doc_resolved_dwm_shadow" != "$REPO_ROOT/dotfiles/.xinitrc-dwm" ||
  $doc_rc -ne 1 || "$doc_out" != *"Session template: FAIL"* ||
  "$doc_out" != *"--init-template --de dwm"* ||
  "$doc_out" == *"--init-template --wayland"* ||
  "$doc_out" != *"Wayland launcher shadow: FAIL"* ||
  "$doc_out" != *"chmod -x ~/.wayland-session"* ]]; then
  doc_user_tmpl_ok=0
  doc_user_tmpl_report+=" custom-x11-shadow-no-user-tmpl resolved=$doc_resolved_dwm_shadow rc=$doc_rc out=[$doc_out];"
fi

if [[ $doc_user_tmpl_ok -eq 1 ]]; then
  pass "install.sh --doctor validates ~/.config/lightxdm user template and warns when edits are not applied"
else
  fail "install.sh --doctor user template checks:$doc_user_tmpl_report"
fi

# ---------------------------------------------------------------------------
# install.sh --doctor warns on outdated unchanged bundled dotfiles and stays silent on up-to-date or user-edited files
# ---------------------------------------------------------------------------
doc_outdated_ok=1
doc_outdated_report=""

# 1) Up-to-date bundled dotfiles (~/.bash_profile, active launcher, GPG helper, autostart entry) give no Outdated dotfiles warning
reset_doctor_gnome_fixture
doc_rc=0
doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 0 || "$doc_out" != *"Doctor: PASS" || "$doc_out" == *"Outdated dotfiles"* || "$doc_out" == *"WARN"* ]]; then
  doc_outdated_ok=0
  doc_outdated_report+=" up-to-date-silent rc=$doc_rc out=[$doc_out];"
fi

# 2) User-edited (modified) dotfiles stay silent in both prose and --json
printf '\n# user custom bash_profile line\n' >>"$doctor_home/.bash_profile"
printf '\n# user custom wayland launcher line\n' >>"$doctor_home/.wayland-session"
printf '\n# user custom gpg helper line\n' >>"$doctor_home/.gpg-agent-gnome"
printf '\n# user custom desktop entry comment\n' >>"$doctor_home/.config/autostart/lightxdm-gpg-agent-tty.desktop"
doc_rc=0
doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
doc_js_mod="$(run_doctor_cmd --doctor --json 2>"$doctor_dir/doc_js_mod_dots.err")" || doc_rc=$?
if [[ $doc_rc -ne 0 || -s "$doctor_dir/doc_js_mod_dots.err" ||
  "$doc_out" != *"Doctor: PASS" || "$doc_out" == *"Outdated dotfiles"* || "$doc_out" == *"WARN"* ]] ||
  ! JSON_OUT="$doc_js_mod" PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
d = json.loads(os.environ["JSON_OUT"])
assert d["healthy"] is True and d["status"] == "pass", d
assert d["issues"] == 0 and d["warnings"] == 0, d
assert all(c["name"] != "Outdated dotfiles" for c in d["checks"]), d["checks"]
PY
then
  doc_outdated_ok=0
  doc_outdated_report+=" modified-silent rc=$doc_rc out=[$doc_out] js=[$doc_js_mod];"
fi

# 3) Unchanged older bundled ~/.bash_profile (matches-recorded) emits one Outdated dotfiles warning with update_cmd
reset_doctor_gnome_fixture
{
  cat "$REPO_ROOT/dotfiles/.bash_profile"
  printf '\n# older recorded bundled bash_profile version\n'
} >"$doctor_home/.bash_profile"
old_bp_sum="$(sha256sum <"$doctor_home/.bash_profile")"
printf '%s  .bash_profile\n' "${old_bp_sum%% *}" >"$doctor_state/lightxdm/installed-dotfiles"
# The hint names lightxdm-update only when this PATH has it; pin that form so the git-clone
# install.sh --update branch stays tested on a host without the AUR package.
doc_update_hint="install.sh --update)"
if PATH="$doctor_bin:/usr/bin:/bin" command -v lightxdm-update >/dev/null 2>&1; then
  doc_update_hint="lightxdm-update)"
fi
doc_rc=0
doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
doc_js_bp="$(run_doctor_cmd --doctor --json 2>"$doctor_dir/doc_js_bp_outdated.err")" || doc_rc=$?
if [[ $doc_rc -ne 0 || -s "$doctor_dir/doc_js_bp_outdated.err" ||
  "$doc_out" != *"Outdated dotfiles: WARN ($doctor_home/.bash_profile — "* ||
  "$doc_out" != *"$doc_update_hint"* ||
  "$doc_out" != *"Doctor: PASS (0 issue(s), 1 warning(s))"* ]] ||
  ! JSON_OUT="$doc_js_bp" BP_PATH="$doctor_home/.bash_profile" PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
d = json.loads(os.environ["JSON_OUT"])
assert d["healthy"] is True and d["status"] == "warn", d
assert d["issues"] == 0 and d["warnings"] == 1, d
outdated = [c for c in d["checks"] if c["name"] == "Outdated dotfiles"]
assert len(outdated) == 1, outdated
assert outdated[0]["status"] == "warn", outdated[0]
assert os.environ["BP_PATH"] in outdated[0]["detail"], outdated[0]
assert ("--update" in outdated[0]["detail"] or "lightxdm-update" in outdated[0]["detail"]), outdated[0]
PY
then
  doc_outdated_ok=0
  doc_outdated_report+=" recorded-old-bp rc=$doc_rc out=[$doc_out] js=[$doc_js_bp];"
fi

# 3b) Without a saved desktop --update cannot run, so the hint names a plain install instead
mv "$doctor_state/lightxdm/install-choices" "$doctor_state/lightxdm/install-choices.moved"
doc_rc=0
doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
mv "$doctor_state/lightxdm/install-choices.moved" "$doctor_state/lightxdm/install-choices"
if [[ "$doc_out" != *"Outdated dotfiles: WARN ($doctor_home/.bash_profile — refresh with: "*"install.sh --no-packages --de <id>)"* ||
  "$doc_out" == *"Outdated dotfiles: WARN"*"--update)"* || "$doc_out" == *"Outdated dotfiles: WARN"*"lightxdm-update)"* ]]; then
  doc_outdated_ok=0
  doc_outdated_report+=" no-saved-de-hint rc=$doc_rc out=[$doc_out];"
fi

# 4) Multiple outdated bundled dotfiles (launcher, active GPG helper for plasma, autostart entry) emit one combined warning;
# lightxdm-update on PATH is named as update_cmd
reset_doctor_gnome_fixture
rm -f "$doctor_etc/lightxdm/gnome-session-type.conf"
printf 'de=plasma\nno_packages=1\n' >"$doctor_state/lightxdm/install-choices"
printf 'kwallet\n' >"$doctor_etc/lightxdm/pam-keyring"
cat >"$doctor_etc/pam.d/login" <<EOF
#%PAM-1.0
auth       include      system-local-login
$PAM_KWALLET_AUTH
session    include      system-local-login
$PAM_KWALLET_SESSION
EOF
mkdir -p "$doctor_root/usr/lib" "$doctor_home/.config/autostart"
printf '#!/usr/bin/env bash\nexit 0\n' >"$doctor_root/usr/lib/plasma-dbus-run-session-if-needed"
printf '#!/usr/bin/env bash\nexit 0\n' >"$doctor_root/usr/bin/startplasma-wayland"
chmod +x "$doctor_root/usr/lib/plasma-dbus-run-session-if-needed" "$doctor_root/usr/bin/startplasma-wayland"
: >"$doctor_root/usr/lib/security/pam_kwallet5.so"
{
  cat "$REPO_ROOT/dotfiles/.wayland-session-plasma"
  printf '\n# older recorded bundled plasma launcher\n'
} >"$doctor_home/.wayland-session"
chmod 755 "$doctor_home/.wayland-session"
{
  cat "$REPO_ROOT/dotfiles/.gpg-agent-gnome"
  printf '\n# older recorded bundled kwallet gpg helper\n'
} >"$doctor_home/.gpg-agent-kwallet"
chmod 744 "$doctor_home/.gpg-agent-kwallet"
{
  cat "$REPO_ROOT/dotfiles/lightxdm-gpg-agent-tty.desktop"
  printf '\n# older recorded bundled autostart entry\n'
} >"$doctor_home/.config/autostart/lightxdm-gpg-agent-tty.desktop"
old_wl_sum="$(sha256sum <"$doctor_home/.wayland-session")"
old_gpg_sum="$(sha256sum <"$doctor_home/.gpg-agent-kwallet")"
old_autostart_sum="$(sha256sum <"$doctor_home/.config/autostart/lightxdm-gpg-agent-tty.desktop")"
cat >"$doctor_state/lightxdm/installed-dotfiles" <<EOF
${old_wl_sum%% *}  .wayland-session
${old_gpg_sum%% *}  .gpg-agent-kwallet
${old_autostart_sum%% *}  .config/autostart/lightxdm-gpg-agent-tty.desktop
EOF
printf '#!/usr/bin/env bash\nexit 0\n' >"$doctor_bin/lightxdm-update"
chmod +x "$doctor_bin/lightxdm-update"
doc_rc=0
doc_js_multi="$(run_doctor_cmd --doctor --json 2>"$doctor_dir/doc_js_multi_outdated.err")" || doc_rc=$?
rm -f "$doctor_bin/lightxdm-update"
if [[ $doc_rc -ne 0 || -s "$doctor_dir/doc_js_multi_outdated.err" ]] ||
  ! JSON_OUT="$doc_js_multi" DOC_HOME="$doctor_home" PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
d = json.loads(os.environ["JSON_OUT"])
h = os.environ["DOC_HOME"]
assert d["healthy"] is True and d["status"] == "warn", d
assert d["issues"] == 0 and d["warnings"] == 1, d
outdated = [c for c in d["checks"] if c["name"] == "Outdated dotfiles"]
assert len(outdated) == 1, outdated
detail = outdated[0]["detail"]
expected_paths = f"{h}/.wayland-session {h}/.gpg-agent-kwallet {h}/.config/autostart/lightxdm-gpg-agent-tty.desktop"
assert expected_paths in detail, detail
assert "lightxdm-update" in detail, detail
PY
then
  doc_outdated_ok=0
  doc_outdated_report+=" recorded-multi-plasma rc=$doc_rc js=[$doc_js_multi];"
fi

# 5) Unchanged older bundled ~/.bash_profile matching template-history.sha256 (matches-past-template, no installed-dotfiles) warns
doc_past_repo="$doctor_dir/past_repo"
rm -rf "$doc_past_repo"
mkdir -p "$doc_past_repo"
cp -- "$REPO_ROOT/install.sh" "$REPO_ROOT/enable-autologin.sh" "$doc_past_repo/"
cp -R -- "$REPO_ROOT/dotfiles" "$REPO_ROOT/lib" "$doc_past_repo/"
reset_doctor_gnome_fixture
{
  cat "$doc_past_repo/dotfiles/.bash_profile"
  printf '\n# historical lightXDM template version\n'
} >"$doctor_home/.bash_profile"
past_bp_sum="$(sha256sum <"$doctor_home/.bash_profile")"
printf '%s  dotfiles/.bash_profile\n' "${past_bp_sum%% *}" >>"$doc_past_repo/dotfiles/template-history.sha256"
rm -f "$doctor_state/lightxdm/installed-dotfiles"
# lightxdm-update on PATH, as on a host with the AUR package: the hint names it instead of install.sh --update
printf '#!/usr/bin/env bash\nexit 0\n' >"$doctor_bin/lightxdm-update"
chmod +x "$doctor_bin/lightxdm-update"
doc_rc=0
doc_out="$(
  env -u SUDO_USER -u DISPLAY -u WAYLAND_DISPLAY \
    HOME="$doctor_home" \
    USER="testuser" \
    XDG_STATE_HOME="$doctor_state" \
    SESSION_ROOT="$doctor_root" \
    LOGIN_FILE="$doctor_etc/pam.d/login" \
    GNOME_SESSION_TYPE_DEST="$doctor_etc/lightxdm/gnome-session-type.conf" \
    PAM_KEYRING_STATE="$doctor_etc/lightxdm/pam-keyring" \
    PAM_LOGIN_BASE_STATE="$doctor_etc/lightxdm/pam-login-base" \
    DM_STATE_FILE="$doctor_etc/lightxdm/disabled-display-managers" \
    DISPLAY_MANAGER_LINK="$doctor_etc/systemd/system/display-manager.service" \
    AUTOLOGIN_DROPIN_DIR="$doctor_etc/getty@tty1.service.d" \
    DOCTOR_SUDO_LOG="$doctor_dir/sudo.log" \
    LOCALE_CONF="$LOCALE_CONF" \
    NVIDIA_DRM_MODESET="$NVIDIA_DRM_MODESET" \
    KERNEL_MODULES_DIR="$KERNEL_MODULES_DIR" \
    KBD_MODEL_MAP="$KBD_MODEL_MAP" \
    VCONSOLE_CONF=/nonexistent \
    X11_KEYBOARD_CONF=/nonexistent \
    KXKB_CONF=/nonexistent \
    GSETTINGS_BIN=/nonexistent \
    XFCE_KEYBOARD_CONF=/nonexistent \
    LXQT_KEYBOARD_CONF=/nonexistent \
    SWAY_CONF=/nonexistent \
    HYPRLAND_CONF=/nonexistent \
    PATH="$doctor_bin:/usr/bin:/bin" \
    bash "$doc_past_repo/install.sh" --doctor 2>&1
)" || doc_rc=$?
rm -rf "$doc_past_repo"
rm -f "$doctor_bin/lightxdm-update"
if [[ $doc_rc -ne 0 ||
  "$doc_out" != *"Outdated dotfiles: WARN ($doctor_home/.bash_profile — "* ||
  ( "$doc_out" != *"install.sh --update)"* && "$doc_out" != *"lightxdm-update)"* ) ||
  "$doc_out" != *"Doctor: PASS (0 issue(s), 1 warning(s))"* ]]; then
  doc_outdated_ok=0
  doc_outdated_report+=" past-template-bp rc=$doc_rc out=[$doc_out];"
fi

if [[ $doc_outdated_ok -eq 1 ]]; then
  pass "install.sh --doctor warns when unchanged bundled dotfiles are outdated and stays silent when up-to-date or user-edited"
else
  fail "install.sh --doctor outdated bundled dotfiles:$doc_outdated_report"
fi

# ---------------------------------------------------------------------------
# tests/fixtures.sh unsets inherited XDG_RUNTIME_DIR so --recover/--fix rows cannot touch host state
# ---------------------------------------------------------------------------
rt_env_rc=0
# shellcheck disable=SC2016 # LIGHTXDM_FIXTURES and XDG_RUNTIME_DIR expand inside the child shell
rt_env_out="$(
  env XDG_RUNTIME_DIR="$TMP_DIR/rt_canary" LIGHTXDM_FIXTURES="$REPO_ROOT/tests/fixtures.sh" \
    bash -c 'source "$LIGHTXDM_FIXTURES"; printf "%s" "${XDG_RUNTIME_DIR-unset}"' 2>&1
)" || rt_env_rc=$?
if [[ $rt_env_rc -eq 0 && "$rt_env_out" == "unset" ]]; then
  pass "tests/fixtures.sh unsets inherited XDG_RUNTIME_DIR"
else
  fail "tests/fixtures.sh unsets inherited XDG_RUNTIME_DIR (rc=$rt_env_rc out=$rt_env_out)"
fi

# ---------------------------------------------------------------------------
# tests/fixtures.sh unsets inherited recovery and session-directory overrides
# ---------------------------------------------------------------------------
ov_env_rc=0
# shellcheck disable=SC2016 # LIGHTXDM_FIXTURES and override variables expand inside the child shell
ov_env_out="$(
  env \
    DOCTOR_RUNTIME_DIR="$TMP_DIR/doctor_rt_canary" \
    XSESSIONS_DIR="$TMP_DIR/xsessions_canary" \
    WAYLAND_SESSIONS_DIR="$TMP_DIR/wayland_sessions_canary" \
    USER_XSESSIONS_DIR="$TMP_DIR/user_xsessions_canary" \
    USER_WAYLAND_SESSIONS_DIR="$TMP_DIR/user_wayland_sessions_canary" \
    LIGHTXDM_FIXTURES="$REPO_ROOT/tests/fixtures.sh" \
    bash -c '
      set -euo pipefail
      source "$LIGHTXDM_FIXTURES"
      printf "%s|%s|%s|%s|%s" \
        "${DOCTOR_RUNTIME_DIR-unset}" \
        "${XSESSIONS_DIR-unset}" \
        "${WAYLAND_SESSIONS_DIR-unset}" \
        "${USER_XSESSIONS_DIR-unset}" \
        "${USER_WAYLAND_SESSIONS_DIR-unset}"
    ' 2>&1
)" || ov_env_rc=$?
if [[ $ov_env_rc -eq 0 && "$ov_env_out" == "unset|unset|unset|unset|unset" ]]; then
  pass "tests/fixtures.sh unsets inherited recovery and session-directory overrides"
else
  fail "tests/fixtures.sh unsets inherited recovery and session-directory overrides (rc=$ov_env_rc out=$ov_env_out)"
fi

# ---------------------------------------------------------------------------
# Runtime launch counter ($XDG_RUNTIME_DIR/lightxdm-startx-attempts) in --doctor, --recover, and --fix
# ---------------------------------------------------------------------------
rt_diag_dir="$doctor_dir/runtime_attempts"
rt_diag_valid="$rt_diag_dir/runtime_700"
rt_diag_badmode="$rt_diag_dir/runtime_badmode"
rt_diag_sym_parent_real="$rt_diag_dir/parent_real"
rt_diag_sym_parent="$rt_diag_dir/parent_link"
rt_diag_sym_rt="$rt_diag_dir/runtime_link"
rt_diag_sym_target_dir="$rt_diag_dir/runtime_sym_target"
rt_diag_dangling_dir="$rt_diag_dir/runtime_dangling"
rt_diag_dir_target="$rt_diag_dir/runtime_dir_target"
rt_diag_report=""

rm -rf "$rt_diag_dir"
mkdir -p "$rt_diag_sym_parent_real" "$rt_diag_dir/target_store"
mkdir -m 700 "$rt_diag_valid" "$rt_diag_badmode" "$rt_diag_sym_parent_real/runtime" \
  "$rt_diag_sym_target_dir" "$rt_diag_dangling_dir" "$rt_diag_dir_target"
ln -s "$rt_diag_sym_parent_real" "$rt_diag_sym_parent"
ln -s "$rt_diag_valid" "$rt_diag_sym_rt"
printf -v rt_diag_now '%(%s)T' -1

# 1) Recent timestamps only in valid mode-700 XDG_RUNTIME_DIR warn in --doctor and --doctor --json
reset_doctor_gnome_fixture
printf '%s\n%s\n%s\n' "$((rt_diag_now - 600))" "$((rt_diag_now - 4))" "$rt_diag_now" >"$rt_diag_valid/lightxdm-startx-attempts"
rt_rc=0
rt_out="$(DOCTOR_RUNTIME_DIR="$rt_diag_valid" run_doctor_cmd --doctor 2>&1)" || rt_rc=$?
rt_js_rc=0
rt_js_out="$(DOCTOR_RUNTIME_DIR="$rt_diag_valid" run_doctor_cmd --doctor --json 2>"$rt_diag_dir/doc.err")" || rt_js_rc=$?
if [[ $rt_rc -ne 0 || $rt_js_rc -ne 0 || -s "$rt_diag_dir/doc.err" || -e "$doctor_dir/sudo.log" ||
  "$rt_out" != *"Auto-start status: WARN (2 launch attempt(s) in last 30s"* ||
  "$rt_out" != *"Doctor: PASS (0 issue(s), 1 warning(s))"* ]] ||
  ! JSON_OUT="$rt_js_out" PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
d = json.loads(os.environ["JSON_OUT"])
checks = {c["name"]: c for c in d["checks"]}
assert d["healthy"] is True and d["issues"] == 0 and d["warnings"] == 1, d
assert checks["Auto-start status"]["status"] == "warn", checks
assert "2 launch attempt(s) in last 30s" in checks["Auto-start status"]["detail"], checks
PY
then
  rt_diag_report+=" [doctor-runtime-only rc=$rt_rc/$rt_js_rc out=$rt_out js=$rt_js_out]"
fi

# 2) Combined persistent + runtime timestamps (with trailing slash on XDG_RUNTIME_DIR)
printf '%s\n%s\n' "$((rt_diag_now - 120))" "$((rt_diag_now - 1))" >"$doctor_state/lightxdm/startx-attempts"
rt_rc=0
rt_out="$(DOCTOR_RUNTIME_DIR="$rt_diag_valid/" run_doctor_cmd --doctor 2>&1)" || rt_rc=$?
rt_js_rc=0
rt_js_out="$(DOCTOR_RUNTIME_DIR="$rt_diag_valid/" run_doctor_cmd --doctor --json 2>"$rt_diag_dir/doc_comb.err")" || rt_js_rc=$?
if [[ $rt_rc -ne 0 || $rt_js_rc -ne 0 || -s "$rt_diag_dir/doc_comb.err" ||
  "$rt_out" != *"Auto-start status: WARN (3 launch attempt(s) in last 30s"* ]] ||
  ! JSON_OUT="$rt_js_out" PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
d = json.loads(os.environ["JSON_OUT"])
checks = {c["name"]: c for c in d["checks"]}
assert checks["Auto-start status"]["status"] == "warn", checks
assert "3 launch attempt(s) in last 30s" in checks["Auto-start status"]["detail"], checks
PY
then
  rt_diag_report+=" [doctor-combined rc=$rt_rc/$rt_js_rc out=$rt_out js=$rt_js_out]"
fi

# 3) --recover --dry-run previews clearing the runtime file, and live --recover removes it
rm -f "$doctor_state/lightxdm/startx-attempts"
rt_rc=0
rt_out="$(DOCTOR_RUNTIME_DIR="$rt_diag_valid" run_doctor_cmd --recover --dry-run 2>&1)" || rt_rc=$?
if [[ $rt_rc -ne 0 || -e "$doctor_dir/sudo.log" || ! -f "$rt_diag_valid/lightxdm-startx-attempts" ||
  "$rt_out" != *"Clear crash-loop attempt counter: $rt_diag_valid/lightxdm-startx-attempts"* ]]; then
  rt_diag_report+=" [recover-dry rc=$rt_rc out=$rt_out]"
fi
rt_rc=0
rt_out="$(DOCTOR_RUNTIME_DIR="$rt_diag_valid" run_doctor_cmd --recover 2>&1)" || rt_rc=$?
rt_doc_rc=0
rt_doc_out="$(DOCTOR_RUNTIME_DIR="$rt_diag_valid" run_doctor_cmd --doctor 2>&1)" || rt_doc_rc=$?
if [[ $rt_rc -ne 0 || $rt_doc_rc -ne 0 || -e "$doctor_dir/sudo.log" || -e "$rt_diag_valid/lightxdm-startx-attempts" ||
  "$rt_doc_out" != *"Auto-start status: ok (not paused)"* || "$rt_doc_out" != *"Doctor: PASS" ]]; then
  rt_diag_report+=" [recover-live rc=$rt_rc/$rt_doc_rc out=$rt_out doc=$rt_doc_out]"
fi

# 4) --fix --dry-run previews and live --fix removes runtime-only recent counter without overwriting valid user edits
reset_doctor_gnome_fixture
printf '# user custom comment\n' >>"$doctor_home/.wayland-session"
printf -v rt_diag_now '%(%s)T' -1
printf '%s\n%s\n' "$((rt_diag_now - 3))" "$rt_diag_now" >"$rt_diag_valid/lightxdm-startx-attempts"
rt_rc=0
rt_out="$(DOCTOR_RUNTIME_DIR="$rt_diag_valid" run_doctor_cmd --fix --dry-run 2>&1)" || rt_rc=$?
if [[ $rt_rc -ne 0 || -e "$doctor_dir/sudo.log" || ! -f "$rt_diag_valid/lightxdm-startx-attempts" ||
  "$rt_out" != *"Fix plan for de=gnome"* ||
  "$rt_out" != *"Clear crash-loop attempt counter: $rt_diag_valid/lightxdm-startx-attempts"* ]]; then
  rt_diag_report+=" [fix-runtime-only-dry rc=$rt_rc out=$rt_out]"
fi
rt_rc=0
rt_out="$(DOCTOR_RUNTIME_DIR="$rt_diag_valid" run_doctor_cmd --fix 2>&1)" || rt_rc=$?
if [[ $rt_rc -ne 0 || -e "$doctor_dir/sudo.log" || -e "$rt_diag_valid/lightxdm-startx-attempts" ||
  "$rt_out" != *"Auto-start status: ok (not paused)"* || "$rt_out" != *"Doctor: PASS" ]] ||
  ! grep -Fq '# user custom comment' "$doctor_home/.wayland-session"; then
  rt_diag_report+=" [fix-runtime-only-live rc=$rt_rc out=$rt_out]"
fi

# 5) --fix with pause marker + runtime-only counter previews and clears both
reset_doctor_gnome_fixture
: >"$doctor_home/.config/lightxdm/no-autostart"
printf -v rt_diag_now '%(%s)T' -1
printf '%s\n%s\n' "$((rt_diag_now - 3))" "$rt_diag_now" >"$rt_diag_valid/lightxdm-startx-attempts"
rt_rc=0
rt_out="$(DOCTOR_RUNTIME_DIR="$rt_diag_valid" run_doctor_cmd --fix --dry-run 2>&1)" || rt_rc=$?
if [[ $rt_rc -ne 0 || -e "$doctor_dir/sudo.log" || ! -e "$doctor_home/.config/lightxdm/no-autostart" ||
  ! -f "$rt_diag_valid/lightxdm-startx-attempts" ||
  "$rt_out" != *"Remove auto-start pause marker: $doctor_home/.config/lightxdm/no-autostart"* ||
  "$rt_out" != *"Clear crash-loop attempt counter: $rt_diag_valid/lightxdm-startx-attempts"* ]]; then
  rt_diag_report+=" [fix-paused-dry rc=$rt_rc out=$rt_out]"
fi
rt_rc=0
rt_out="$(DOCTOR_RUNTIME_DIR="$rt_diag_valid" run_doctor_cmd --fix 2>&1)" || rt_rc=$?
if [[ $rt_rc -ne 0 || -e "$doctor_dir/sudo.log" || -e "$doctor_home/.config/lightxdm/no-autostart" ||
  -e "$rt_diag_valid/lightxdm-startx-attempts" ||
  "$rt_out" != *"Auto-start status: ok (not paused)"* || "$rt_out" != *"Doctor: PASS" ]]; then
  rt_diag_report+=" [fix-paused-live rc=$rt_rc out=$rt_out]"
fi

# 6) Unsafe runtime directories and targets are ignored without error or deletion across --doctor, --recover, and --fix
printf -v rt_diag_now '%(%s)T' -1
printf '%s\n%s\n' "$((rt_diag_now - 2))" "$rt_diag_now" >"$rt_diag_valid/lightxdm-startx-attempts"
printf '%s\n%s\n' "$((rt_diag_now - 2))" "$rt_diag_now" >"$rt_diag_badmode/lightxdm-startx-attempts"
printf '%s\n%s\n' "$((rt_diag_now - 2))" "$rt_diag_now" >"$rt_diag_sym_parent_real/runtime/lightxdm-startx-attempts"
printf '%s\n%s\n' "$((rt_diag_now - 2))" "$rt_diag_now" >"$rt_diag_dir/target_store/attempts"
ln -s "$rt_diag_dir/target_store/attempts" "$rt_diag_sym_target_dir/lightxdm-startx-attempts"
ln -s "$rt_diag_dir/missing_attempts" "$rt_diag_dangling_dir/lightxdm-startx-attempts"
mkdir -p "$rt_diag_dir_target/lightxdm-startx-attempts"

check_rt_diag_unsafe() {
  local label="$1" rt_val="$2" keep_path="${3:-}"
  local doc_rc=0 doc_out doc_js_rc=0 doc_js_out
  local rec_dry_rc=0 rec_dry_out rec_rc=0 rec_out
  local fix_dry_rc=0 fix_dry_out fix_rc=0 fix_out
  if [[ -n "$keep_path" && -f "$keep_path" && ! -L "$keep_path" ]]; then
    printf -v rt_diag_now '%(%s)T' -1
    printf '%s\n%s\n' "$((rt_diag_now - 2))" "$rt_diag_now" >"$keep_path"
  fi
  reset_doctor_gnome_fixture
  doc_out="$(DOCTOR_RUNTIME_DIR="$rt_val" run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
  doc_js_out="$(DOCTOR_RUNTIME_DIR="$rt_val" run_doctor_cmd --doctor --json 2>"$rt_diag_dir/unsafe_doc.err")" || doc_js_rc=$?
  rec_dry_out="$(DOCTOR_RUNTIME_DIR="$rt_val" run_doctor_cmd --recover --dry-run 2>&1)" || rec_dry_rc=$?
  rec_out="$(DOCTOR_RUNTIME_DIR="$rt_val" run_doctor_cmd --recover 2>&1)" || rec_rc=$?
  fix_dry_out="$(DOCTOR_RUNTIME_DIR="$rt_val" run_doctor_cmd --fix --dry-run 2>&1)" || fix_dry_rc=$?
  fix_out="$(DOCTOR_RUNTIME_DIR="$rt_val" run_doctor_cmd --fix 2>&1)" || fix_rc=$?
  if [[ $doc_rc -ne 0 || $doc_js_rc -ne 0 || -s "$rt_diag_dir/unsafe_doc.err" ||
    $rec_dry_rc -ne 0 || $rec_rc -ne 0 || $fix_dry_rc -ne 0 || $fix_rc -ne 0 ||
    -e "$doctor_dir/sudo.log" ||
    "$doc_out" != *"Auto-start status: ok (not paused)"* || "$doc_out" != *"Doctor: PASS" ||
    "$rec_dry_out" == *"Clear crash-loop attempt counter:"* ||
    "$fix_dry_out" != *"Nothing to fix for de=gnome (dry run; system is healthy)"* ||
    "$fix_out" != *"Auto-start status: ok (not paused)"* || "$fix_out" != *"Doctor: PASS" ]] ||
    ! JSON_OUT="$doc_js_out" PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
d = json.loads(os.environ["JSON_OUT"])
checks = {c["name"]: c for c in d["checks"]}
assert d["healthy"] is True and d["issues"] == 0 and d["warnings"] == 0, d
assert checks["Auto-start status"]["status"] == "ok", checks
PY
  then
    rt_diag_report+=" [unsafe-$label rc=$doc_rc/$doc_js_rc/$rec_dry_rc/$rec_rc/$fix_dry_rc/$fix_rc doc=$doc_out rec=$rec_dry_out/$rec_out fix=$fix_dry_out/$fix_out]"
  fi
  if [[ -n "$keep_path" && ! ( -e "$keep_path" || -L "$keep_path" ) ]]; then
    rt_diag_report+=" [unsafe-$label deleted $keep_path]"
  fi
}

for rt_diag_mode in 755 777 750 1700; do
  chmod "$rt_diag_mode" "$rt_diag_badmode"
  check_rt_diag_unsafe "mode-$rt_diag_mode" "$rt_diag_badmode" "$rt_diag_badmode/lightxdm-startx-attempts"
done
chmod 700 "$rt_diag_badmode"
check_rt_diag_unsafe "symlink-dir" "$rt_diag_sym_rt" "$rt_diag_valid/lightxdm-startx-attempts"
check_rt_diag_unsafe "symlink-dir-slash" "$rt_diag_sym_rt/" "$rt_diag_valid/lightxdm-startx-attempts"
check_rt_diag_unsafe "symlink-ancestor" "$rt_diag_sym_parent/runtime" "$rt_diag_sym_parent_real/runtime/lightxdm-startx-attempts"
printf -v rt_diag_now '%(%s)T' -1
printf '%s\n%s\n' "$((rt_diag_now - 2))" "$rt_diag_now" >"$rt_diag_dir/target_store/attempts"
check_rt_diag_unsafe "symlink-target" "$rt_diag_sym_target_dir" "$rt_diag_sym_target_dir/lightxdm-startx-attempts"
check_rt_diag_unsafe "dangling-target" "$rt_diag_dangling_dir" "$rt_diag_dangling_dir/lightxdm-startx-attempts"
check_rt_diag_unsafe "dir-target" "$rt_diag_dir_target" "$rt_diag_dir_target/lightxdm-startx-attempts"
check_rt_diag_unsafe "relative-path" "relative_runtime_dir" ""
check_rt_diag_unsafe "newline-path" "$rt_diag_valid"$'\n'"extra" "$rt_diag_valid/lightxdm-startx-attempts"
if [[ $EUID -eq 0 ]]; then
  rt_diag_other="$rt_diag_dir/runtime_other_owner"
  mkdir -m 700 "$rt_diag_other"
  printf '%s\n%s\n' "$((rt_diag_now - 2))" "$rt_diag_now" >"$rt_diag_other/lightxdm-startx-attempts"
  chown 65534:65534 "$rt_diag_other"
  check_rt_diag_unsafe "wrong-owner-root" "$rt_diag_other" "$rt_diag_other/lightxdm-startx-attempts"
else
  for rt_diag_foreign in /root /tmp /usr; do
    if [[ -d "$rt_diag_foreign" && ! -O "$rt_diag_foreign" ]]; then
      check_rt_diag_unsafe "foreign-$rt_diag_foreign" "$rt_diag_foreign" ""
    fi
  done
fi
rm -rf "$rt_diag_dir"

if [[ -z "$rt_diag_report" ]]; then
  pass "install.sh --doctor, --recover, and --fix handle safe mode-700 XDG_RUNTIME_DIR launch counters and ignore unsafe runtime paths"
else
  fail "install.sh runtime launch counter diagnostics/recovery:$rt_diag_report"
fi

# ---------------------------------------------------------------------------
# Machine-login ownership in --status [--json] reproduce arguments
# ---------------------------------------------------------------------------
status_owner_reproduce_case() (
  local root="$TMP_DIR/status_owner_reproduce"
  local bin_dir="$root/bin" etc_dir="$root/etc" getty_dir="$root/getty.d"
  local nonowner_home="$root/nonowner_home" nonowner_nokey_home="$root/nonowner_nokey_home"
  local nonowner_xfce_home="$root/nonowner_xfce_home" owner_sway_home="$root/owner_sway_home"
  local owner_gnome_home="$root/owner_gnome_home"
  local owner_file="$etc_dir/lightxdm/owner-uid" sudo_log="$root/sudo.log"
  local caller_uid="$((EUID == 0 ? 1000 : EUID))"
  local other_uid="$((caller_uid + 1))"
  local -a actor_env=(-u SUDO_UID)
  if [[ $EUID -eq 0 ]]; then
    actor_env=(SUDO_UID="$caller_uid")
  fi

  rm -rf -- "$root"
  mkdir -p "$bin_dir" "$etc_dir/pam.d" "$etc_dir/lightxdm" "$getty_dir" \
    "$nonowner_home/.config/lightxdm" "$nonowner_home/.local/state/lightxdm" \
    "$nonowner_nokey_home/.config/lightxdm" "$nonowner_nokey_home/.local/state/lightxdm" \
    "$nonowner_xfce_home/.local/state/lightxdm" \
    "$owner_sway_home/.config/lightxdm" "$owner_sway_home/.local/state/lightxdm" \
    "$owner_gnome_home/.local/state/lightxdm"
  chmod 755 "$etc_dir/lightxdm"

  cat >"$bin_dir/sudo" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"${STATUS_OWN_SUDO_LOG:?}"
exit 1
EOF
  cat >"$bin_dir/systemctl" <<'EOF'
#!/usr/bin/env bash
case "${1:-}:${2:-}" in
  is-enabled:getty@tty1.service) printf 'enabled\n' ;;
  *) printf 'disabled\n'; exit 1 ;;
esac
EOF
  cat >"$bin_dir/getent" <<'EOF'
#!/usr/bin/env bash
if [[ "${1:-}" == passwd && "${2:-}" == testuser ]]; then
  printf 'testuser:x:%s:%s::%s:/bin/bash\n' "${STATUS_OWN_UID:-1000}" "${STATUS_OWN_UID:-1000}" "${HOME:-/tmp}"
  exit 0
fi
exit 2
EOF
  chmod +x "$bin_dir/sudo" "$bin_dir/systemctl" "$bin_dir/getent"

  # Machine owner's shared PAM keyring state: configured for gnome-keyring.
  printf 'gnome\n' >"$etc_dir/lightxdm/pam-keyring"
  cat >"$etc_dir/pam.d/login" <<EOF
#%PAM-1.0
auth       include      system-local-login
$PAM_GNOME_KEYRING_AUTH
session    include      system-local-login
$PAM_GNOME_KEYRING_SESSION
EOF
  cat >"$etc_dir/pam.d/login-nokey" <<'EOF'
#%PAM-1.0
auth       include      system-local-login
session    include      system-local-login
EOF

  # Custom sway template and saved choices for non-owner (kwallet / no_keyring) and owner (kwallet / gnome).
  printf '#!/usr/bin/env bash\nexec sway\n' >"$nonowner_home/.config/lightxdm/.wayland-session-sway"
  cp "$nonowner_home/.config/lightxdm/.wayland-session-sway" "$nonowner_nokey_home/.config/lightxdm/.wayland-session-sway"
  cp "$nonowner_home/.config/lightxdm/.wayland-session-sway" "$owner_sway_home/.config/lightxdm/.wayland-session-sway"
  chmod 755 "$nonowner_home/.config/lightxdm/.wayland-session-sway" \
    "$nonowner_nokey_home/.config/lightxdm/.wayland-session-sway" \
    "$owner_sway_home/.config/lightxdm/.wayland-session-sway"

  printf 'de=sway\nno_packages=1\nkeyring=kwallet\n' >"$nonowner_home/.local/state/lightxdm/install-choices"
  printf 'de=sway\nno_packages=1\nno_keyring=1\n' >"$nonowner_nokey_home/.local/state/lightxdm/install-choices"
  printf 'de=xfce\nno_packages=1\n' >"$nonowner_xfce_home/.local/state/lightxdm/install-choices"
  printf 'de=sway\nno_packages=1\nkeyring=kwallet\n' >"$owner_sway_home/.local/state/lightxdm/install-choices"
  printf 'de=gnome\nno_packages=1\n' >"$owner_gnome_home/.local/state/lightxdm/install-choices"

  run_status_own() {
    local home="$1" login_file="$2" pam_state="$3"
    shift 3
    env -u SUDO_USER -u XDG_STATE_HOME -u XDG_CONFIG_HOME -u ZDOTDIR -u GNUPGHOME -u XDG_RUNTIME_DIR \
      "${actor_env[@]}" \
      HOME="$home" \
      USER="testuser" \
      STATUS_OWN_UID="$caller_uid" \
      STATUS_OWN_SUDO_LOG="$sudo_log" \
      MACHINE_OWNER_FILE="$owner_file" \
      LOGIN_FILE="$login_file" \
      PAM_KEYRING_STATE="$pam_state" \
      PAM_LOGIN_BASE_STATE="$etc_dir/lightxdm/missing-pam-login-base" \
      GNOME_SESSION_TYPE_DEST="$etc_dir/lightxdm/missing-gnome.conf" \
      DM_STATE_FILE="$etc_dir/lightxdm/missing-dm-state" \
      AUTOLOGIN_DROPIN_DIR="$getty_dir" \
      PATH="$bin_dir:$STUB_BIN:$PATH" \
      bash "$REPO_ROOT/install.sh" "$@"
  }

  local txt_out="" js_out="" txt_rc=0 js_rc=0 err_file="$root/json.err"

  # 1. Non-owner with a saved kwallet choice on a gnome-keyring machine sees --keyring kwallet.
  printf '%s\n' "$other_uid" >"$owner_file"
  chmod 644 "$owner_file"
  : >"$sudo_log"
  txt_rc=0
  txt_out="$(run_status_own "$nonowner_home" "$etc_dir/pam.d/login" "$etc_dir/lightxdm/pam-keyring" --status 2>&1)" || txt_rc=$?
  js_rc=0
  js_out="$(run_status_own "$nonowner_home" "$etc_dir/pam.d/login" "$etc_dir/lightxdm/pam-keyring" --status --json 2>"$err_file")" || js_rc=$?
  if [[ $txt_rc -ne 0 || $js_rc -ne 0 || -s "$sudo_log" || -s "$err_file" ||
    "$txt_out" != *$'\n'"Reproduce with: bash install.sh --de sway --no-packages --keyring kwallet"$'\n'* ||
    "$txt_out" == *"Reproduce with:"*"--keyring gnome"* ||
    "$txt_out" != *"PAM keyring record: gnome"* ||
    "$txt_out" != *"PAM keyring ($etc_dir/pam.d/login): configured (gnome)"* ]] ||
    ! JSON_OUT="$js_out" PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
d = json.loads(os.environ["JSON_OUT"])
assert d["install_choices"]["reproduce_args"] == ["--de", "sway", "--no-packages", "--keyring", "kwallet"], d["install_choices"]
assert d["pam"]["keyring_record"] == "gnome", d["pam"]
assert d["pam"]["keyring_status"] == "configured-gnome", d["pam"]
PY
  then
    echo "non-owner kwallet on gnome-keyring machine failed (rc=$txt_rc/$js_rc, sudo=$(<"$sudo_log"), err=$(<"$err_file")): txt=$txt_out json=$js_out"
    return 1
  fi

  # 2. Non-owner with no_keyring=1 on a gnome-keyring machine sees --no-keyring, and non-owner
  #    without no_keyring=1 on a no-keyring machine does not inherit --no-keyring from PAM.
  : >"$sudo_log"
  txt_rc=0
  txt_out="$(run_status_own "$nonowner_nokey_home" "$etc_dir/pam.d/login" "$etc_dir/lightxdm/pam-keyring" --status 2>&1)" || txt_rc=$?
  js_rc=0
  js_out="$(run_status_own "$nonowner_nokey_home" "$etc_dir/pam.d/login" "$etc_dir/lightxdm/pam-keyring" --status --json 2>"$err_file")" || js_rc=$?
  if [[ $txt_rc -ne 0 || $js_rc -ne 0 || -s "$sudo_log" || -s "$err_file" ||
    "$txt_out" != *$'\n'"Reproduce with: bash install.sh --de sway --no-packages --no-keyring"$'\n'* ]] ||
    ! JSON_OUT="$js_out" PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
d = json.loads(os.environ["JSON_OUT"])
assert d["install_choices"]["reproduce_args"] == ["--de", "sway", "--no-packages", "--no-keyring"], d["install_choices"]
PY
  then
    echo "non-owner no_keyring=1 failed (rc=$txt_rc/$js_rc): txt=$txt_out json=$js_out"
    return 1
  fi

  : >"$sudo_log"
  txt_rc=0
  txt_out="$(run_status_own "$nonowner_xfce_home" "$etc_dir/pam.d/login-nokey" "$etc_dir/lightxdm/missing-pam-keyring" --status 2>&1)" || txt_rc=$?
  js_rc=0
  js_out="$(run_status_own "$nonowner_xfce_home" "$etc_dir/pam.d/login-nokey" "$etc_dir/lightxdm/missing-pam-keyring" --status --json 2>"$err_file")" || js_rc=$?
  if [[ $txt_rc -ne 0 || $js_rc -ne 0 || -s "$sudo_log" || -s "$err_file" ||
    "$txt_out" != *$'\n'"Reproduce with: bash install.sh --de xfce --no-packages"$'\n'* ||
    "$txt_out" == *"Reproduce with:"*"--no-keyring"* ]] ||
    ! JSON_OUT="$js_out" PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
d = json.loads(os.environ["JSON_OUT"])
assert d["install_choices"]["reproduce_args"] == ["--de", "xfce", "--no-packages"], d["install_choices"]
PY
  then
    echo "non-owner on no-keyring machine failed (rc=$txt_rc/$js_rc): txt=$txt_out json=$js_out"
    return 1
  fi

  # 3. Owner on the same gnome-keyring machine keeps the PAM-derived reproduce args and JSON shape.
  printf '%s\n' "$caller_uid" >"$owner_file"
  chmod 644 "$owner_file"
  : >"$sudo_log"
  txt_rc=0
  txt_out="$(run_status_own "$owner_sway_home" "$etc_dir/pam.d/login" "$etc_dir/lightxdm/pam-keyring" --status 2>&1)" || txt_rc=$?
  js_rc=0
  js_out="$(run_status_own "$owner_sway_home" "$etc_dir/pam.d/login" "$etc_dir/lightxdm/pam-keyring" --status --json 2>"$err_file")" || js_rc=$?
  if [[ $txt_rc -ne 0 || $js_rc -ne 0 || -s "$sudo_log" || -s "$err_file" ||
    "$txt_out" != *$'\n'"Reproduce with: bash install.sh --de sway --no-packages --keyring gnome"$'\n'* ]] ||
    ! JSON_OUT="$js_out" EXPECTED_FILE="$owner_sway_home/.local/state/lightxdm/install-choices" PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
d = json.loads(os.environ["JSON_OUT"])
assert set(d.keys()) == {
    "install_choices", "session_template", "tty1", "shell_hook", "dotfiles",
    "pam", "getty_tty1_state", "disabled_display_managers", "autologin", "gpg_setup",
}, sorted(d.keys())
assert d["install_choices"] == {
    "file": os.environ["EXPECTED_FILE"],
    "state": "readable",
    "de": "sway",
    "no_packages": True,
    "reproduce_args": ["--de", "sway", "--no-packages", "--keyring", "gnome"],
    "pending": None,
}, d["install_choices"]
PY
  then
    echo "owner custom-de output failed (rc=$txt_rc/$js_rc): txt=$txt_out json=$js_out"
    return 1
  fi

  : >"$sudo_log"
  txt_rc=0
  txt_out="$(run_status_own "$owner_gnome_home" "$etc_dir/pam.d/login" "$etc_dir/lightxdm/pam-keyring" --status 2>&1)" || txt_rc=$?
  js_rc=0
  js_out="$(run_status_own "$owner_gnome_home" "$etc_dir/pam.d/login" "$etc_dir/lightxdm/pam-keyring" --status --json 2>"$err_file")" || js_rc=$?
  if [[ $txt_rc -ne 0 || $js_rc -ne 0 || -s "$sudo_log" || -s "$err_file" ||
    "$txt_out" != *$'\n'"Reproduce with: bash install.sh --de gnome --no-packages"$'\n'* ]] ||
    ! JSON_OUT="$js_out" EXPECTED_FILE="$owner_gnome_home/.local/state/lightxdm/install-choices" PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
d = json.loads(os.environ["JSON_OUT"])
assert d["install_choices"] == {
    "file": os.environ["EXPECTED_FILE"],
    "state": "readable",
    "de": "gnome",
    "no_packages": True,
    "reproduce_args": ["--de", "gnome", "--no-packages"],
    "pending": None,
}, d["install_choices"]
PY
  then
    echo "owner builtin-de output failed (rc=$txt_rc/$js_rc): txt=$txt_out json=$js_out"
    return 1
  fi
)
if status_owner_repro_out="$(status_owner_reproduce_case 2>&1)"; then
  pass "install.sh --status [--json] uses saved keyring choices for non-owners and keeps owner reproduce output unchanged"
else
  fail "install.sh --status machine-login ownership reproduce args: $status_owner_repro_out"
fi
rm -rf "$TMP_DIR/status_owner_reproduce"

# ---------------------------------------------------------------------------
# --fix --de xfce without saved install-choices or against a different saved
# desktop names --de xfce in every remedy and drops lightxdm-update, while
# runs against a matching saved desktop keep existing output
# ---------------------------------------------------------------------------
fix_no_choices_remedies_case() (
  local foreign_saved_de="${1:-}"
  local case_label="without choices"
  [[ -z "$foreign_saved_de" ]] || case_label="with saved de=$foreign_saved_de"
  local root="$TMP_DIR/fix_no_choices_remedies"
  local home="$root/home" state="$root/state" etc="$root/etc" sysroot="$root/sysroot" bin="$root/bin"
  local owner_file="$etc/lightxdm/owner-uid" sudo_log="$root/sudo.log"
  local login_file="$etc/pam.d/login" gnome_conf="$etc/lightxdm/gnome-session-type.conf"
  local caller_uid="$((EUID == 0 ? 1000 : EUID))"
  local other_uid="$((caller_uid + 1))"
  local -a actor_env=(-u SUDO_UID)
  if [[ $EUID -eq 0 ]]; then
    actor_env=(SUDO_UID="$caller_uid")
  fi

  rm -rf -- "$root"
  mkdir -p "$sysroot/usr/lib/security" "$bin"
  : >"$sysroot/usr/lib/security/pam_gnome_keyring.so"

  ln -sf "$STUB_BIN/stat" "$bin/stat"
  cat >"$bin/id" <<'EOF'
#!/usr/bin/env bash
case "${1:-}" in
  -un) printf 'testuser\n' ;;
  -gn) printf 'users\n' ;;
  -nG) printf 'users wheel\n' ;;
  *) printf '%s\n' "${FIX_NC_UID:-1000}" ;;
esac
EOF
  cat >"$bin/sudo" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"${FIX_NC_SUDO_LOG:?}"
exit 1
EOF
  cat >"$bin/systemctl" <<'EOF'
#!/usr/bin/env bash
case "${1:-}:${2:-}" in
  is-enabled:getty@tty1.service) printf 'enabled\n' ;;
  is-enabled:sddm.service) printf '%s\n' "${FIX_NC_SDDM_STATE:-disabled}" ;;
  is-enabled:*) printf 'disabled\n' ;;
  list-unit-files:) printf 'getty@tty1.service enabled\nsddm.service %s\n' "${FIX_NC_SDDM_STATE:-disabled}" ;;
esac
EOF
  cat >"$bin/getent" <<'EOF'
#!/usr/bin/env bash
if [[ "${1:-}" == passwd ]]; then
  printf '%s:x:%s:%s::%s:%s\n' "${2:-testuser}" "${FIX_NC_UID:-1000}" "${FIX_NC_UID:-1000}" "${HOME:-/tmp}" "${FIX_NC_SHELL:-/bin/bash}"
  exit 0
fi
exit 2
EOF
  cat >"$bin/pacman" <<'EOF'
#!/usr/bin/env bash
case "${1:-}" in
  -Qqo) printf 'pambase\n' ;;
  -Qii) printf '%s [unmodified]\n' "${LOGIN_FILE:-/etc/pam.d/login}" ;;
  -T) exit 0 ;;
esac
EOF
  printf '#!/usr/bin/env bash\nexit 0\n' >"$bin/startx"
  printf '#!/usr/bin/env bash\nexit 0\n' >"$bin/startxfce4"
  cat >"$bin/homectl" <<'EOF'
#!/usr/bin/env bash
if [[ "${FIX_NC_HOMED:-0}" == 1 && "${1:-}" == inspect ]]; then
  echo "User $2 (60001)"
  exit 0
fi
exit 1
EOF
  cat >"$bin/locale" <<'EOF'
#!/usr/bin/env bash
if [[ "${1:-}" == "-a" ]]; then
  printf 'C\nC.utf8\nPOSIX\nen_US.utf8\n'
  exit 0
fi
exit 1
EOF
  printf '#!/usr/bin/env bash\nexit 0\n' >"$bin/lightxdm-update"
  chmod +x "$bin/id" "$bin/sudo" "$bin/systemctl" "$bin/getent" "$bin/pacman" \
    "$bin/startx" "$bin/startxfce4" "$bin/homectl" "$bin/locale" "$bin/lightxdm-update"

  restore_nonmatching_choices() {
    if [[ -n "$foreign_saved_de" ]]; then
      printf 'de=%s\nno_packages=1\n' "$foreign_saved_de" >"$state/lightxdm/install-choices"
    else
      rm -f "$state/lightxdm/install-choices"
    fi
  }

  reset_fix_nc_fixture() {
    rm -rf -- "$home" "$state" "$etc" "$sudo_log" "$root/gpg-target" "$root/xauth"
    mkdir -p "$home/.config/lightxdm" "$home/.config/autostart" "$state/lightxdm" \
      "$etc/pam.d" "$etc/lightxdm" "$etc/systemd/system" "$etc/getty@tty1.service.d"
    chmod 755 "$etc/lightxdm"
    printf '%s\n' "$other_uid" >"$owner_file"
    chmod 644 "$owner_file"
    cp "$REPO_ROOT/dotfiles/.bash_profile" "$home/.bash_profile"
    cp "$REPO_ROOT/dotfiles/.xinitrc-xfce" "$home/.xinitrc"
    chmod 755 "$home/.xinitrc"
    install -m744 "$REPO_ROOT/dotfiles/.gpg-agent-gnome" "$home/.gpg-agent-gnome"
    install -Dm644 "$REPO_ROOT/dotfiles/lightxdm-gpg-agent-tty.desktop" "$home/$gpg_tty_entry"
    printf 'gnome\n' >"$etc/lightxdm/pam-keyring"
    cp "$REPO_ROOT/pam/gnome-session-type.conf" "$gnome_conf"
    cat >"$login_file" <<EOF
#%PAM-1.0
auth       include      system-local-login
auth       optional   pam_gnome_keyring.so
# lightXDM: GNOME on TTY1 needs a wayland session type (uninstall.sh removes this)
session    [success=2 default=ignore] pam_succeed_if.so quiet tty notin tty1:/dev/tty1
session    [success=1 default=ignore] pam_succeed_if.so quiet user != testuser
session    optional   pam_env.so readenv=0 user_readenv=0 conffile=$gnome_conf
session    include      system-local-login
session    optional   pam_gnome_keyring.so auto_start
EOF
    sha256sum <"$login_file" | awk '{print $1}' >"$etc/lightxdm/pam-login-base"
    cat >"$login_file.lightxdm.bak" <<'EOF'
#%PAM-1.0
auth       include      system-local-login
session    include      system-local-login
EOF
    restore_nonmatching_choices
  }

  run_fix_nc() {
    env -u SUDO_USER -u DISPLAY -u WAYLAND_DISPLAY -u XDG_RUNTIME_DIR \
      -u XDG_CONFIG_HOME -u XDG_DATA_HOME -u ZDOTDIR -u GNUPGHOME -u XAUTHORITY \
      "${actor_env[@]}" \
      HOME="$home" \
      USER="testuser" \
      XDG_STATE_HOME="$state" \
      SESSION_ROOT="$sysroot" \
      MACHINE_OWNER_FILE="$owner_file" \
      LOGIN_FILE="$login_file" \
      GNOME_SESSION_TYPE_DEST="$gnome_conf" \
      PAM_KEYRING_STATE="$etc/lightxdm/pam-keyring" \
      PAM_LOGIN_BASE_STATE="$etc/lightxdm/pam-login-base" \
      DM_STATE_FILE="$etc/lightxdm/disabled-display-managers" \
      DISPLAY_MANAGER_LINK="$etc/systemd/system/display-manager.service" \
      AUTOLOGIN_DROPIN_DIR="$etc/getty@tty1.service.d" \
      OVERRIDE_DIR="$etc/getty@tty1.service.d" \
      FIX_NC_UID="$caller_uid" \
      FIX_NC_SUDO_LOG="$sudo_log" \
      XAUTHORITY_FILE="${FIX_NC_XAUTH:-}" \
      LOCALE_CONF="$LOCALE_CONF" \
      NVIDIA_DRM_MODESET="$NVIDIA_DRM_MODESET" \
      KERNEL_MODULES_DIR="$KERNEL_MODULES_DIR" \
      KBD_MODEL_MAP="$KBD_MODEL_MAP" \
      VCONSOLE_CONF=/nonexistent \
      X11_KEYBOARD_CONF=/nonexistent \
      KXKB_CONF=/nonexistent \
      GSETTINGS_BIN=/nonexistent \
      XFCE_KEYBOARD_CONF=/nonexistent \
      LXQT_KEYBOARD_CONF=/nonexistent \
      SWAY_CONF=/nonexistent \
      HYPRLAND_CONF=/nonexistent \
      LIGHT_LOCKER_BIN=/nonexistent \
      PACMAN_LOG_FILE="$root/nonexistent-pacman.log" \
      PATH="$bin:/usr/bin:/bin" \
      bash "$REPO_ROOT/install.sh" "$@"
  }

  run_fix_nc_doctor() {
    # shellcheck disable=SC2016 # $1 and $2 are expanded by the inner bash -c shell
    env -u SUDO_USER -u DISPLAY -u WAYLAND_DISPLAY -u XDG_RUNTIME_DIR \
      -u XDG_CONFIG_HOME -u XDG_DATA_HOME -u ZDOTDIR -u GNUPGHOME -u XAUTHORITY \
      "${actor_env[@]}" \
      HOME="$home" \
      USER="testuser" \
      XDG_STATE_HOME="$state" \
      SESSION_ROOT="$sysroot" \
      MACHINE_OWNER_FILE="$owner_file" \
      LOGIN_FILE="$login_file" \
      GNOME_SESSION_TYPE_DEST="$gnome_conf" \
      PAM_KEYRING_STATE="$etc/lightxdm/pam-keyring" \
      PAM_LOGIN_BASE_STATE="$etc/lightxdm/pam-login-base" \
      DM_STATE_FILE="$etc/lightxdm/disabled-display-managers" \
      DISPLAY_MANAGER_LINK="$etc/systemd/system/display-manager.service" \
      AUTOLOGIN_DROPIN_DIR="$etc/getty@tty1.service.d" \
      OVERRIDE_DIR="$etc/getty@tty1.service.d" \
      FIX_NC_UID="$caller_uid" \
      FIX_NC_SUDO_LOG="$sudo_log" \
      XAUTHORITY_FILE="${FIX_NC_XAUTH:-}" \
      LOCALE_CONF="$LOCALE_CONF" \
      NVIDIA_DRM_MODESET="$NVIDIA_DRM_MODESET" \
      KERNEL_MODULES_DIR="$KERNEL_MODULES_DIR" \
      KBD_MODEL_MAP="$KBD_MODEL_MAP" \
      VCONSOLE_CONF=/nonexistent \
      X11_KEYBOARD_CONF=/nonexistent \
      KXKB_CONF=/nonexistent \
      GSETTINGS_BIN=/nonexistent \
      XFCE_KEYBOARD_CONF=/nonexistent \
      LXQT_KEYBOARD_CONF=/nonexistent \
      SWAY_CONF=/nonexistent \
      HYPRLAND_CONF=/nonexistent \
      LIGHT_LOCKER_BIN=/nonexistent \
      PACMAN_LOG_FILE="$root/nonexistent-pacman.log" \
      PATH="$bin:/usr/bin:/bin" \
      bash -c 'source "$1/install.sh"; run_doctor "" "$2"' _ "$REPO_ROOT" "$1"
  }

  local out="" rc=0 bp_sum="" xi_sum="" dry_spec="" dry_args="" dry_expect="" dry_out="" dry_rc=0

  # 1. End-to-end --fix --de xfce without matching install-choices: session template, outdated dotfiles,
  #    symlinked helper, stale non-GNOME PAM, enabled DM, and systemd-homed autologin all print
  #    remedies with --de xfce (never bare --fix, --recover, --login-mode password, or lightxdm-update).
  reset_fix_nc_fixture
  printf '\n# older recorded bundled bash_profile version\n' >>"$home/.bash_profile"
  bp_sum="$(sha256sum <"$home/.bash_profile")"
  xi_sum="$(sha256sum <"$home/.xinitrc")"
  printf '%s  .bash_profile\n%s  .xinitrc\n' "${bp_sum%% *}" "${xi_sum%% *}" >"$state/lightxdm/installed-dotfiles"
  cp "$REPO_ROOT/dotfiles/.xinitrc-xfce" "$home/.config/lightxdm/.xinitrc-xfce"
  printf '\n# unapplied user template edit\n' >>"$home/.config/lightxdm/.xinitrc-xfce"
  chmod 755 "$home/.config/lightxdm/.xinitrc-xfce"
  cp "$REPO_ROOT/dotfiles/.gpg-agent-gnome" "$root/gpg-target"
  chmod 744 "$root/gpg-target"
  ln -sf "$root/gpg-target" "$home/.gpg-agent-gnome"
  cat >"$etc/getty@tty1.service.d/lightxdm-autologin.conf" <<'EOF'
[Service]
ExecStart=
ExecStart=-/sbin/agetty -o '-p -f -- \u' --noclear --autologin testuser %I $TERM
EOF

  rc=0
  out="$(FIX_NC_SDDM_STATE=enabled FIX_NC_HOMED=1 run_fix_nc --fix --de xfce 2>&1)" || rc=$?
  if [[ $rc -ne 1 || -s "$sudo_log" ||
    "$out" != *"Session template: WARN ($home/.config/lightxdm/.xinitrc-xfce differs from $home/.xinitrc — apply with: $CMD_INSTALL --no-packages --de xfce)"* ||
    "$out" != *"Outdated dotfiles: WARN ($home/.bash_profile — refresh with: $CMD_INSTALL --no-packages --de xfce)"* ||
    "$out" != *"Helper dotfiles: WARN ($home/.gpg-agent-gnome is a symlink; lightXDM skips symlinks — inspect or restore with: $CMD_INSTALL --recover --de xfce)"* ||
    "$out" != *"PAM GNOME session type: WARN (configured for testuser on de=xfce ($gnome_conf) — fix with: $CMD_INSTALL --fix --de xfce)"* ||
    "$out" != *"Display managers: FAIL (sddm enabled — disable with: $CMD_INSTALL --fix --de xfce (or: sudo systemctl disable sddm.service))"* ||
    "$out" != *"Autologin: WARN (enabled for testuser — "*"managed by systemd-homed; its home may not unlock with passwordless autologin — switch with: $CMD_INSTALL --login-mode password --de xfce)"* ||
    "$out" == *"lightxdm-update"* || "$out" == *"--update"* || "$out" == *"--de <id>"* ||
    "$out" == *"--fix)"* || "$out" == *"--fix ("* ||
    "$out" == *"--recover)"* || "$out" == *"--login-mode password)"* ||
    ( -n "$foreign_saved_de" && ( "$out" != *"Install choices: ok (de=$foreign_saved_de, --no-packages)"* || "$out" == *"--de $foreign_saved_de"* ) ) ]]; then
    echo "fix $case_label failed (rc=$rc): $out"
    return 1
  fi

  # Every remedy printed above runs cleanly and targets xfce (--dry-run).
  for dry_spec in \
    "--no-packages --de xfce --dry-run|Desktop: xfce" \
    "--recover --de xfce --dry-run|Recovering lightXDM home session for de=xfce (dry run; no files changed)" \
    "--fix --de xfce --dry-run|Nothing to fix for de=xfce (dry run; system is healthy)"; do
    dry_args="${dry_spec%%|*}"
    dry_expect="${dry_spec#*|}"
    dry_rc=0
    # shellcheck disable=SC2086 # intentional word splitting over literal flag combinations
    dry_out="$(run_fix_nc $dry_args 2>&1)" || dry_rc=$?
    if [[ $dry_rc -ne 0 || "$dry_out" == *"No saved install choices"* || "$dry_out" != *"$dry_expect"* ]]; then
      echo "printed remedy [$dry_args] failed $case_label (rc=$dry_rc): $dry_out"
      return 1
    fi
  done
  printf '%s\n' "$caller_uid" >"$owner_file"
  dry_rc=0
  dry_out="$(run_fix_nc --login-mode password --de xfce --dry-run 2>&1)" || dry_rc=$?
  printf '%s\n' "$other_uid" >"$owner_file"
  if [[ $dry_rc -ne 0 || "$dry_out" == *"No saved install choices"* ||
    "$dry_out" != *"Login mode: password (de=xfce,"* ]]; then
    echo "printed remedy [--login-mode password --de xfce --dry-run] failed $case_label (rc=$dry_rc): $dry_out"
    return 1
  fi

  # Same fixture with saved install-choices keeps the existing bare commands and lightxdm-update.
  printf 'de=xfce\nno_packages=1\n' >"$state/lightxdm/install-choices"
  rc=0
  out="$(FIX_NC_SDDM_STATE=enabled FIX_NC_HOMED=1 run_fix_nc --fix --de xfce 2>&1)" || rc=$?
  if [[ $rc -ne 1 || -s "$sudo_log" ||
    "$out" != *"Session template: WARN ($home/.config/lightxdm/.xinitrc-xfce differs from $home/.xinitrc — apply with: lightxdm-update)"* ||
    "$out" != *"Outdated dotfiles: WARN ($home/.bash_profile — refresh with: lightxdm-update)"* ||
    "$out" != *"Helper dotfiles: WARN ($home/.gpg-agent-gnome is a symlink; lightXDM skips symlinks — inspect or restore with: $CMD_INSTALL --recover)"* ||
    "$out" != *"PAM GNOME session type: WARN (configured for testuser on de=xfce ($gnome_conf) — fix with: $CMD_INSTALL --fix)"* ||
    "$out" != *"Display managers: FAIL (sddm enabled — disable with: $CMD_INSTALL --fix (or: sudo systemctl disable sddm.service))"* ||
    "$out" != *"Autologin: WARN (enabled for testuser — "*"managed by systemd-homed; its home may not unlock with passwordless autologin — switch with: $CMD_INSTALL --login-mode password)"* ||
    "$out" == *"--de xfce"* ]]; then
    echo "fix with saved choices changed output (rc=$rc): $out"
    return 1
  fi

  # 2. Remaining PAM GNOME session-type variants and PAM .pacnew via --fix --de xfce.
  reset_fix_nc_fixture
  rm -f "$gnome_conf"
  rc=0
  out="$(run_fix_nc --fix --de xfce 2>&1)" || rc=$?
  if [[ $rc -ne 1 || "$out" != *"PAM GNOME session type: FAIL (missing $gnome_conf referenced by $login_file — fix with: $CMD_INSTALL --fix --de xfce)"* ]]; then
    echo "block-present-missing-file $case_label failed (rc=$rc): $out"
    return 1
  fi
  printf 'de=xfce\nno_packages=1\n' >"$state/lightxdm/install-choices"
  rc=0
  out="$(run_fix_nc --fix --de xfce 2>&1)" || rc=$?
  if [[ $rc -ne 1 || "$out" != *"PAM GNOME session type: FAIL (missing $gnome_conf referenced by $login_file — fix with: $CMD_INSTALL --fix)"* ]]; then
    echo "block-present-missing-file with choices failed (rc=$rc): $out"
    return 1
  fi

  reset_fix_nc_fixture
  sed -i '/gnome-session-type\.conf/d' "$login_file"
  rc=0
  out="$(run_fix_nc --fix --de xfce 2>&1)" || rc=$?
  if [[ $rc -ne 1 || "$out" != *"PAM GNOME session type: FAIL (incomplete GNOME session-type block in $login_file — remove lightXDM's GNOME lines by hand or restore $login_file.lightxdm.bak, then fix with: $CMD_INSTALL --fix --de xfce)"* ]]; then
    echo "edited-block $case_label failed (rc=$rc): $out"
    return 1
  fi
  printf 'de=xfce\nno_packages=1\n' >"$state/lightxdm/install-choices"
  rc=0
  out="$(run_fix_nc --fix --de xfce 2>&1)" || rc=$?
  if [[ $rc -ne 1 || "$out" != *"PAM GNOME session type: FAIL (incomplete GNOME session-type block in $login_file — remove lightXDM's GNOME lines by hand or restore $login_file.lightxdm.bak, then fix with: $CMD_INSTALL --fix)"* ]]; then
    echo "edited-block with choices failed (rc=$rc): $out"
    return 1
  fi

  reset_fix_nc_fixture
  sed -i '/^# lightXDM: GNOME on TTY1/,/pam_env\.so/d' "$login_file"
  rc=0
  out="$(run_fix_nc --fix --de xfce 2>&1)" || rc=$?
  if [[ $rc -ne 0 || "$out" != *"PAM GNOME session type: WARN (session-type file present without PAM block ($gnome_conf) — fix with: $CMD_INSTALL --fix --de xfce)"* ]]; then
    echo "file-without-block $case_label failed (rc=$rc): $out"
    return 1
  fi
  printf 'de=xfce\nno_packages=1\n' >"$state/lightxdm/install-choices"
  rc=0
  out="$(run_fix_nc --fix --de xfce 2>&1)" || rc=$?
  if [[ $rc -ne 0 || "$out" != *"PAM GNOME session type: WARN (session-type file present without PAM block ($gnome_conf) — fix with: $CMD_INSTALL --fix)"* ]]; then
    echo "file-without-block with choices failed (rc=$rc): $out"
    return 1
  fi

  reset_fix_nc_fixture
  cat >"$login_file" <<'EOF'
#%PAM-1.0
# updated pambase
auth       include      system-local-login
session    include      system-local-login
EOF
  : >"$login_file.pacnew"
  rc=0
  out="$(run_fix_nc --fix --de xfce 2>&1)" || rc=$?
  if [[ $rc -ne 1 ||
    "$out" != *"PAM .pacnew: FAIL ($login_file appears replaced by package upgrade while $login_file.pacnew exists — restore with: $CMD_INSTALL --pam-only --de xfce)"* ||
    "$out" == *"lightxdm-update"* || "$out" == *"--update"* ]]; then
    echo "pacnew $case_label failed (rc=$rc): $out"
    return 1
  fi
  printf '%s\n' "$caller_uid" >"$owner_file"
  dry_rc=0
  dry_out="$(run_fix_nc --pam-only --de xfce --dry-run 2>&1)" || dry_rc=$?
  printf '%s\n' "$other_uid" >"$owner_file"
  if [[ $dry_rc -ne 0 || "$dry_out" == *"No saved install choices"* ||
    "$dry_out" != *"Desktop: xfce (--pam-only:"* ]]; then
    echo "printed remedy [--pam-only --de xfce --dry-run] failed $case_label (rc=$dry_rc): $dry_out"
    return 1
  fi
  printf 'de=xfce\nno_packages=1\n' >"$state/lightxdm/install-choices"
  rc=0
  out="$(run_fix_nc --fix --de xfce 2>&1)" || rc=$?
  if [[ $rc -ne 1 ||
    "$out" != *"PAM .pacnew: FAIL ($login_file appears replaced by package upgrade while $login_file.pacnew exists — restore with: lightxdm-update or $CMD_INSTALL --pam-only --de xfce)"* ]]; then
    echo "pacnew with choices failed (rc=$rc): $out"
    return 1
  fi

  # 3. Direct run_doctor "" xfce for branches --fix repairs upfront (missing/outdated zsh hook,
  #    missing helper dotfile, and stale Xauthority lock).
  reset_fix_nc_fixture
  rc=0
  out="$(FIX_NC_SHELL=/usr/bin/zsh run_fix_nc_doctor xfce 2>&1)" || rc=$?
  if [[ $rc -ne 1 || "$out" != *"Login shell auto-start: FAIL (zsh login shell lacks TTY1 auto-start block in ~/.zprofile — run: $CMD_INSTALL --setup-shell zsh (or: $CMD_INSTALL --fix --de xfce))"* ]]; then
    echo "missing zsh $case_label failed (rc=$rc): $out"
    return 1
  fi
  printf 'de=xfce\nno_packages=1\n' >"$state/lightxdm/install-choices"
  rc=0
  out="$(FIX_NC_SHELL=/usr/bin/zsh run_fix_nc_doctor xfce 2>&1)" || rc=$?
  if [[ $rc -ne 1 || "$out" != *"Login shell auto-start: FAIL (zsh login shell lacks TTY1 auto-start block in ~/.zprofile — run: $CMD_INSTALL --setup-shell zsh (or: $CMD_INSTALL --fix))"* ]]; then
    echo "missing zsh with choices failed (rc=$rc): $out"
    return 1
  fi

  restore_nonmatching_choices
  printf '%s\n' '# >>> lightXDM TTY1 auto-start >>>' 'exec startx' '# <<< lightXDM TTY1 auto-start <<<' >"$home/.zprofile"
  rc=0
  out="$(FIX_NC_SHELL=/usr/bin/zsh run_fix_nc_doctor xfce 2>&1)" || rc=$?
  if [[ $rc -ne 0 || "$out" != *"Login shell auto-start: WARN (zsh TTY1 auto-start block in ~/.zprofile is outdated — refresh with: $CMD_INSTALL --fix --de xfce (or: $CMD_INSTALL --setup-shell zsh))"* ]]; then
    echo "outdated zsh $case_label failed (rc=$rc): $out"
    return 1
  fi
  printf 'de=xfce\nno_packages=1\n' >"$state/lightxdm/install-choices"
  rc=0
  out="$(FIX_NC_SHELL=/usr/bin/zsh run_fix_nc_doctor xfce 2>&1)" || rc=$?
  if [[ $rc -ne 0 || "$out" != *"Login shell auto-start: WARN (zsh TTY1 auto-start block in ~/.zprofile is outdated — refresh with: $CMD_INSTALL --fix (or: $CMD_INSTALL --setup-shell zsh))"* ]]; then
    echo "outdated zsh with choices failed (rc=$rc): $out"
    return 1
  fi

  reset_fix_nc_fixture
  rm -f "$home/.gpg-agent-gnome"
  rc=0
  out="$(run_fix_nc_doctor xfce 2>&1)" || rc=$?
  if [[ $rc -ne 1 || "$out" != *"Helper dotfiles: FAIL ($home/.gpg-agent-gnome is missing — inspect or restore with: $CMD_INSTALL --fix --de xfce)"* ]]; then
    echo "missing helper $case_label failed (rc=$rc): $out"
    return 1
  fi
  printf 'de=xfce\nno_packages=1\n' >"$state/lightxdm/install-choices"
  rc=0
  out="$(run_fix_nc_doctor xfce 2>&1)" || rc=$?
  if [[ $rc -ne 1 || "$out" != *"Helper dotfiles: FAIL ($home/.gpg-agent-gnome is missing — inspect or restore with: $CMD_INSTALL --fix)"* ]]; then
    echo "missing helper with choices failed (rc=$rc): $out"
    return 1
  fi

  if [[ $EUID -ne 0 ]]; then
    reset_fix_nc_fixture
    mkdir -p "$root/xauth"
    : >"$root/xauth/locked_xauth-c"
    age_xauthority_lock "$root/xauth/locked_xauth-c"
    rc=0
    out="$(FIX_NC_XAUTH="$root/xauth/locked_xauth" run_fix_nc_doctor xfce 2>&1)" || rc=$?
    if [[ $rc -ne 0 || "$out" != *"Xauthority: WARN (possibly stale xauth lock $root/xauth/locked_xauth-c — run $CMD_INSTALL --fix --de xfce to recheck before removal)"* ]]; then
      echo "stale xauth $case_label failed (rc=$rc): $out"
      return 1
    fi
    printf 'de=xfce\nno_packages=1\n' >"$state/lightxdm/install-choices"
    rc=0
    out="$(FIX_NC_XAUTH="$root/xauth/locked_xauth" run_fix_nc_doctor xfce 2>&1)" || rc=$?
    if [[ $rc -ne 0 || "$out" != *"Xauthority: WARN (possibly stale xauth lock $root/xauth/locked_xauth-c — run $CMD_INSTALL --fix to recheck before removal)"* ]]; then
      echo "stale xauth with choices failed (rc=$rc): $out"
      return 1
    fi
  fi

  if [[ -s "$sudo_log" ]]; then
    echo "unexpected sudo invocation: $(<"$sudo_log")"
    return 1
  fi
)
if fix_no_choices_out="$(fix_no_choices_remedies_case "" 2>&1)"; then
  pass "install.sh --fix --de xfce without saved install-choices prints only remedies that run as printed and keeps output with saved choices unchanged"
else
  fail "install.sh --fix without saved install-choices remedies: $fix_no_choices_out"
fi
rm -rf "$TMP_DIR/fix_no_choices_remedies"

if fix_override_out="$(fix_no_choices_remedies_case "gnome" 2>&1)"; then
  pass "install.sh --fix --de xfce against saved de=gnome names --de xfce in every remedy, drops lightxdm-update, and keeps matching-desktop output unchanged"
else
  fail "install.sh --fix --de xfce against saved de=gnome remedies: $fix_override_out"
fi
rm -rf "$TMP_DIR/fix_no_choices_remedies"

# ---------------------------------------------------------------------------
# Standalone --doctor without install-choices names --de <id> on a stale
# Xauthority lock, and keeps bare --fix when saved install-choices matches
# ---------------------------------------------------------------------------
doctor_no_choices_xauth_case() (
  local xauth_dir="$doctor_dir/no_choices_xauth"
  local out="" js="" rc=0 js_rc=0 err_file="$xauth_dir/json.err"
  rm -rf -- "$xauth_dir"
  reset_doctor_gnome_fixture
  rm -f "$doctor_state/lightxdm/install-choices" \
    "$doctor_home/.wayland-session" \
    "$doctor_etc/lightxdm/pam-keyring" \
    "$doctor_etc/lightxdm/gnome-session-type.conf"
  cat >"$doctor_etc/pam.d/login" <<'EOF'
#%PAM-1.0
auth       include      system-local-login
session    include      system-local-login
EOF
  cp "$REPO_ROOT/dotfiles/.xinitrc-xfce" "$doctor_home/.xinitrc"
  chmod 755 "$doctor_home/.xinitrc"
  mkdir -p "$xauth_dir"
  : >"$xauth_dir/locked_xauth"
  chmod 600 "$xauth_dir/locked_xauth"
  : >"$xauth_dir/locked_xauth-c"
  age_xauthority_lock "$xauth_dir/locked_xauth-c"

  rc=0
  out="$(DOCTOR_XAUTHORITY_FILE="$xauth_dir/locked_xauth" run_doctor_cmd --doctor 2>&1)" || rc=$?
  js_rc=0
  js="$(DOCTOR_XAUTHORITY_FILE="$xauth_dir/locked_xauth" run_doctor_cmd --doctor --json 2>"$err_file")" || js_rc=$?
  if [[ $rc -ne 0 || $js_rc -ne 0 || -s "$err_file" || -e "$doctor_dir/sudo.log" ||
    "$out" != *"Xauthority: WARN (possibly stale xauth lock $xauth_dir/locked_xauth-c — run $CMD_INSTALL --fix --de <id> to recheck before removal)"* ||
    "$out" == *"--fix to recheck"* ||
    "$out" != *"Doctor: PASS (0 issue(s), 1 warning(s))"* ]] ||
    ! JSON_OUT="$js" EXP_DETAIL="possibly stale xauth lock $xauth_dir/locked_xauth-c — run $CMD_INSTALL --fix --de <id> to recheck before removal" \
      PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
d = json.loads(os.environ["JSON_OUT"])
assert d["mode"] == "doctor" and d["healthy"] is True and d["status"] == "warn", d
assert d["issues"] == 0 and d["warnings"] == 1 and d["de"] is None, d
checks = {c["name"]: c for c in d["checks"]}
assert checks["Xauthority"] == {"name": "Xauthority", "status": "warn", "detail": os.environ["EXP_DETAIL"]}, checks
PY
  then
    echo "standalone doctor without install-choices failed (rc=$rc/$js_rc, err=$(<"$err_file")): out=$out json=$js"
    return 1
  fi

  printf 'de=xfce\nno_packages=1\n' >"$doctor_state/lightxdm/install-choices"
  rc=0
  out="$(DOCTOR_XAUTHORITY_FILE="$xauth_dir/locked_xauth" run_doctor_cmd --doctor 2>&1)" || rc=$?
  if [[ $rc -ne 0 || -e "$doctor_dir/sudo.log" ||
    "$out" != *"Xauthority: WARN (possibly stale xauth lock $xauth_dir/locked_xauth-c — run $CMD_INSTALL --fix to recheck before removal)"* ||
    "$out" == *"--fix --de "* ||
    "$out" != *"Doctor: PASS (0 issue(s), 1 warning(s))"* ]]; then
    echo "standalone doctor with saved xfce changed output (rc=$rc): out=$out"
    return 1
  fi
)
if [[ $EUID -ne 0 ]]; then
  if doc_nc_xauth_out="$(doctor_no_choices_xauth_case 2>&1)"; then
    pass "install.sh --doctor without saved install-choices names --de <id> in the stale Xauthority lock remedy and keeps bare --fix when saved choices match"
  else
    fail "install.sh --doctor without saved install-choices stale Xauthority lock: $doc_nc_xauth_out"
  fi
  rm -rf "$doctor_dir/no_choices_xauth"
else
  skip "install.sh --doctor without saved install-choices stale Xauthority lock remedy (check_xauthority skips EUID 0)"
fi

# ---------------------------------------------------------------------------
# --doctor appends the Home / Display managers wait clause to stale
# Xauthority lock remedies, and leaves non---fix Xauthority remedies and
# healthy output unchanged
# ---------------------------------------------------------------------------
doctor_xauth_wait_clause_case() (
  local xauth_dir="$doctor_dir/wait_clause_xauth"
  local out="" js="" rc=0 js_rc=0 err_file="$xauth_dir/json.err" home_mode="" badmode_q=""

  reset_xauth_wait_fixture() {
    reset_doctor_gnome_fixture
    rm -f "$doctor_home/.wayland-session" \
      "$doctor_etc/lightxdm/pam-keyring" \
      "$doctor_etc/lightxdm/gnome-session-type.conf"
    cat >"$doctor_etc/pam.d/login" <<'EOF'
#%PAM-1.0
auth       include      system-local-login
session    include      system-local-login
EOF
    printf 'de=xfce\nno_packages=1\n' >"$doctor_state/lightxdm/install-choices"
    cp "$REPO_ROOT/dotfiles/.xinitrc-xfce" "$doctor_home/.xinitrc"
    chmod 755 "$doctor_home/.xinitrc"
    rm -rf -- "$xauth_dir"
    mkdir -p "$xauth_dir"
    : >"$xauth_dir/locked_xauth"
    chmod 600 "$xauth_dir/locked_xauth"
    : >"$xauth_dir/locked_xauth-c"
    age_xauthority_lock "$xauth_dir/locked_xauth-c"
  }

  # 1. Refused (missing) home with saved de=xfce -> Home wait clause (text and JSON).
  reset_xauth_wait_fixture
  rc=0
  out="$(doctor_home="$doctor_dir/missing_home" DOCTOR_XAUTHORITY_FILE="$xauth_dir/locked_xauth" run_doctor_cmd --doctor 2>&1)" || rc=$?
  js_rc=0
  js="$(doctor_home="$doctor_dir/missing_home" DOCTOR_XAUTHORITY_FILE="$xauth_dir/locked_xauth" run_doctor_cmd --doctor --json 2>"$err_file")" || js_rc=$?
  if [[ $rc -ne 1 || $js_rc -ne 1 || -s "$err_file" || -e "$doctor_dir/sudo.log" ||
    "$out" != *"Xauthority: WARN (possibly stale xauth lock $xauth_dir/locked_xauth-c — run $CMD_INSTALL --fix to recheck before removal once the Home directory check passes)"* ]] ||
    ! JSON_OUT="$js" EXP_DETAIL="possibly stale xauth lock $xauth_dir/locked_xauth-c — run $CMD_INSTALL --fix to recheck before removal once the Home directory check passes" \
      PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
d = json.loads(os.environ["JSON_OUT"])
checks = {c["name"]: c for c in d["checks"]}
assert checks["Home directory"]["status"] == "fail", checks
assert checks["Xauthority"] == {"name": "Xauthority", "status": "warn", "detail": os.environ["EXP_DETAIL"]}, checks
PY
  then
    echo "stale xauth refused home failed (rc=$rc/$js_rc, err=$(<"$err_file")): out=$out json=$js"
    return 1
  fi

  # 2. Blocking Display managers check (display-manager.service unit file) with healthy home -> DM wait clause (text and JSON).
  reset_xauth_wait_fixture
  printf '[Service]\nExecStart=/usr/bin/true\n' >"$doctor_etc/systemd/system/display-manager.service"
  rc=0
  out="$(DOCTOR_XAUTHORITY_FILE="$xauth_dir/locked_xauth" run_doctor_cmd --doctor 2>&1)" || rc=$?
  js_rc=0
  js="$(DOCTOR_XAUTHORITY_FILE="$xauth_dir/locked_xauth" run_doctor_cmd --doctor --json 2>"$err_file")" || js_rc=$?
  if [[ $rc -ne 1 || $js_rc -ne 1 || -s "$err_file" || -e "$doctor_dir/sudo.log" ||
    "$out" != *"Xauthority: WARN (possibly stale xauth lock $xauth_dir/locked_xauth-c — run $CMD_INSTALL --fix to recheck before removal once the Display managers check passes)"* ]] ||
    ! JSON_OUT="$js" EXP_DETAIL="possibly stale xauth lock $xauth_dir/locked_xauth-c — run $CMD_INSTALL --fix to recheck before removal once the Display managers check passes" \
      PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
d = json.loads(os.environ["JSON_OUT"])
checks = {c["name"]: c for c in d["checks"]}
assert checks["Display managers"]["status"] == "fail", checks
assert checks["Xauthority"] == {"name": "Xauthority", "status": "warn", "detail": os.environ["EXP_DETAIL"]}, checks
PY
  then
    echo "stale xauth blocking DM failed (rc=$rc/$js_rc, err=$(<"$err_file")): out=$out json=$js"
    return 1
  fi

  # 3. Both refused home and blocking Display managers check -> combined wait clause.
  rc=0
  out="$(doctor_home="$doctor_dir/missing_home" DOCTOR_XAUTHORITY_FILE="$xauth_dir/locked_xauth" run_doctor_cmd --doctor 2>&1)" || rc=$?
  if [[ $rc -ne 1 || -e "$doctor_dir/sudo.log" ||
    "$out" != *"Xauthority: WARN (possibly stale xauth lock $xauth_dir/locked_xauth-c — run $CMD_INSTALL --fix to recheck before removal once the Home directory and Display managers checks pass)"* ]]; then
    echo "stale xauth refused home + blocking DM failed (rc=$rc): out=$out"
    return 1
  fi

  # 4. Runtime-masked display manager -> unmask wait clause.
  reset_xauth_wait_fixture
  mkdir -p "$xauth_dir/units"
  printf '[Service]\nExecStart=/usr/bin/sddm\n[Install]\nAlias=display-manager.service\n' >"$xauth_dir/units/sddm.service"
  ln -s -- "$xauth_dir/units/sddm.service" "$doctor_etc/systemd/system/display-manager.service"
  rc=0
  out="$(SYSTEMD_UNIT_DIRS="$xauth_dir/units" FAKE_SDDM_STATE=masked-runtime DOCTOR_XAUTHORITY_FILE="$xauth_dir/locked_xauth" run_doctor_cmd --doctor 2>&1)" || rc=$?
  if [[ $rc -ne 1 || -e "$doctor_dir/sudo.log" ||
    "$out" != *"Xauthority: WARN (possibly stale xauth lock $xauth_dir/locked_xauth-c — run $CMD_INSTALL --fix to recheck before removal once sddm.service is unmasked)"* ]]; then
    echo "stale xauth runtime-masked DM failed (rc=$rc): out=$out"
    return 1
  fi

  # 5. Refused (untrusted symlink) home without saved install-choices -> both --de <id> and Home wait clause.
  reset_xauth_wait_fixture
  rm -f "$doctor_state/lightxdm/install-choices"
  home_mode="$(stat -c %a -- "$doctor_dir")"
  mv "$doctor_home" "$doctor_dir/home_real"
  ln -s "$doctor_dir/home_real" "$doctor_home"
  chmod g+w "$doctor_dir"
  rc=0
  out="$(LIGHTXDM_TRUSTED_ROOT="$doctor_dir" DOCTOR_XAUTHORITY_FILE="$xauth_dir/locked_xauth" run_doctor_cmd --doctor 2>&1)" || rc=$?
  chmod "$home_mode" "$doctor_dir"
  rm -f "$doctor_home"
  mv "$doctor_dir/home_real" "$doctor_home"
  if [[ $rc -ne 1 || -e "$doctor_dir/sudo.log" ||
    "$out" != *"Xauthority: WARN (possibly stale xauth lock $xauth_dir/locked_xauth-c — run $CMD_INSTALL --fix --de <id> to recheck before removal once the Home directory check passes)"* ]]; then
    echo "stale xauth refused home without choices failed (rc=$rc): out=$out"
    return 1
  fi

  # 6. Non---fix Xauthority warning keeps no wait clause; compound warning adds it only to the stale-lock sentence.
  reset_xauth_wait_fixture
  printf '[Service]\nExecStart=/usr/bin/true\n' >"$doctor_etc/systemd/system/display-manager.service"
  : >"$xauth_dir/badmode_xauth"
  chmod 000 "$xauth_dir/badmode_xauth"
  printf -v badmode_q '%q' "$xauth_dir/badmode_xauth"
  rc=0
  out="$(doctor_home="$doctor_dir/missing_home" DOCTOR_XAUTHORITY_FILE="$xauth_dir/badmode_xauth" run_doctor_cmd --doctor 2>&1)" || rc=$?
  chmod 600 "$xauth_dir/badmode_xauth"
  if [[ $rc -ne 1 || -e "$doctor_dir/sudo.log" ||
    "$out" != *"Xauthority: WARN ($xauth_dir/badmode_xauth needs owner read/write access and no group or other permissions — fix with: chmod 600 $badmode_q)"* ]]; then
    echo "non-fix xauth warning unexpectedly got wait clause (rc=$rc): out=$out"
    return 1
  fi
  chmod 000 "$xauth_dir/badmode_xauth"
  : >"$xauth_dir/badmode_xauth-c"
  age_xauthority_lock "$xauth_dir/badmode_xauth-c"
  rc=0
  out="$(doctor_home="$doctor_dir/missing_home" DOCTOR_XAUTHORITY_FILE="$xauth_dir/badmode_xauth" run_doctor_cmd --doctor 2>&1)" || rc=$?
  chmod 600 "$xauth_dir/badmode_xauth"
  if [[ $rc -ne 1 || -e "$doctor_dir/sudo.log" ||
    "$out" != *"Xauthority: WARN ($xauth_dir/badmode_xauth needs owner read/write access and no group or other permissions — fix with: chmod 600 $badmode_q; possibly stale xauth lock $xauth_dir/badmode_xauth-c — run $CMD_INSTALL --fix to recheck before removal once the Home directory and Display managers checks pass)"* ]]; then
    echo "compound badmode + stale xauth failed (rc=$rc): out=$out"
    return 1
  fi

  # 7. Healthy checks (and a plain enabled display manager that --fix itself disables) keep the remedy unchanged.
  reset_xauth_wait_fixture
  rc=0
  out="$(DOCTOR_XAUTHORITY_FILE="$xauth_dir/locked_xauth" run_doctor_cmd --doctor 2>&1)" || rc=$?
  if [[ $rc -ne 0 || -e "$doctor_dir/sudo.log" ||
    "$out" != *"Xauthority: WARN (possibly stale xauth lock $xauth_dir/locked_xauth-c — run $CMD_INSTALL --fix to recheck before removal)"* ||
    "$out" == *"once the "* ||
    "$out" != *"Doctor: PASS (0 issue(s), 1 warning(s))"* ]]; then
    echo "stale xauth healthy checks failed (rc=$rc): out=$out"
    return 1
  fi
  rc=0
  out="$(FAKE_SDDM_STATE=enabled DOCTOR_XAUTHORITY_FILE="$xauth_dir/locked_xauth" run_doctor_cmd --doctor 2>&1)" || rc=$?
  if [[ $rc -ne 1 || -e "$doctor_dir/sudo.log" ||
    "$out" != *"Xauthority: WARN (possibly stale xauth lock $xauth_dir/locked_xauth-c — run $CMD_INSTALL --fix to recheck before removal)"* ||
    "$out" == *"once the "* ]]; then
    echo "stale xauth plain enabled DM failed (rc=$rc): out=$out"
    return 1
  fi
)
if [[ $EUID -ne 0 ]]; then
  if doc_xauth_wait_out="$(doctor_xauth_wait_clause_case 2>&1)"; then
    pass "install.sh --doctor appends Home and Display managers wait clauses to stale Xauthority lock remedies and keeps non---fix and healthy output unchanged"
  else
    fail "install.sh --doctor Xauthority wait clause: $doc_xauth_wait_out"
  fi
  rm -rf "$doctor_dir/wait_clause_xauth"
else
  skip "install.sh --doctor Xauthority wait clause (check_xauthority skips EUID 0)"
fi

# ---------------------------------------------------------------------------
# --doctor appends the Home directory wait clause to systemd-homed autologin
# remedies when the Home directory check fails, and keeps output unchanged
# when Home passes (including when Display managers fails)
# ---------------------------------------------------------------------------
doctor_homed_wait_clause_case() (
  local homed_dir="$doctor_dir/wait_clause_homed"
  local out="" js="" rc=0 js_rc=0 err_file="$homed_dir/json.err"

  reset_homed_wait_fixture() {
    reset_doctor_gnome_fixture
    rm -f "$doctor_home/.wayland-session" \
      "$doctor_etc/lightxdm/pam-keyring" \
      "$doctor_etc/lightxdm/gnome-session-type.conf"
    cat >"$doctor_etc/pam.d/login" <<'EOF'
#%PAM-1.0
auth       include      system-local-login
session    include      system-local-login
EOF
    printf 'de=xfce\nno_packages=1\n' >"$doctor_state/lightxdm/install-choices"
    cp "$REPO_ROOT/dotfiles/.xinitrc-xfce" "$doctor_home/.xinitrc"
    chmod 755 "$doctor_home/.xinitrc"
    cat >"$doctor_etc/getty@tty1.service.d/lightxdm-autologin.conf" <<'EOF'
[Service]
ExecStart=
ExecStart=-/sbin/agetty -o '-p -f -- \u' --noclear --autologin testuser %I $TERM
EOF
    rm -rf -- "$homed_dir"
    mkdir -p "$homed_dir"
  }

  # 1. Refused (missing) home with saved de=xfce -> Home wait clause (text and JSON).
  reset_homed_wait_fixture
  rc=0
  out="$(DOCTOR_HOMECTL_HOMED=1 doctor_home="$doctor_dir/missing_home" run_doctor_cmd --doctor 2>&1)" || rc=$?
  js_rc=0
  js="$(DOCTOR_HOMECTL_HOMED=1 doctor_home="$doctor_dir/missing_home" run_doctor_cmd --doctor --json 2>"$err_file")" || js_rc=$?
  if [[ $rc -ne 1 || $js_rc -ne 1 || -s "$err_file" || -e "$doctor_dir/sudo.log" ||
    "$out" != *"Autologin: WARN (enabled for testuser — managed by systemd-homed; its home may not unlock with passwordless autologin — switch with: $CMD_INSTALL --login-mode password once the Home directory check passes)"* ]] ||
    ! JSON_OUT="$js" EXP_DETAIL="enabled for testuser — managed by systemd-homed; its home may not unlock with passwordless autologin — switch with: $CMD_INSTALL --login-mode password once the Home directory check passes" \
      PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
d = json.loads(os.environ["JSON_OUT"])
checks = {c["name"]: c for c in d["checks"]}
assert checks["Home directory"]["status"] == "fail", checks
assert checks["Autologin"] == {"name": "Autologin", "status": "warn", "detail": os.environ["EXP_DETAIL"]}, checks
PY
  then
    echo "homed autologin refused home failed (rc=$rc/$js_rc, err=$(<"$err_file")): out=$out json=$js"
    return 1
  fi

  # 2. Refused (missing) home without saved install-choices -> both --de <id> and Home wait clause.
  rm -f "$doctor_state/lightxdm/install-choices"
  rc=0
  out="$(DOCTOR_HOMECTL_HOMED=1 doctor_home="$doctor_dir/missing_home" run_doctor_cmd --doctor 2>&1)" || rc=$?
  if [[ $rc -ne 1 || -e "$doctor_dir/sudo.log" ||
    "$out" != *"Autologin: WARN (enabled for testuser — managed by systemd-homed; its home may not unlock with passwordless autologin — switch with: $CMD_INSTALL --login-mode password --de <id> once the Home directory check passes)"* ]]; then
    echo "homed autologin refused home without choices failed (rc=$rc): out=$out"
    return 1
  fi

  # 3. Blocking Display managers check with healthy home -> --login-mode password does not stop on DM, so no wait clause.
  reset_homed_wait_fixture
  printf '[Service]\nExecStart=/usr/bin/true\n' >"$doctor_etc/systemd/system/display-manager.service"
  rc=0
  out="$(DOCTOR_HOMECTL_HOMED=1 run_doctor_cmd --doctor 2>&1)" || rc=$?
  if [[ $rc -ne 1 || -e "$doctor_dir/sudo.log" ||
    "$out" != *"Autologin: WARN (enabled for testuser — managed by systemd-homed; its home may not unlock with passwordless autologin — switch with: $CMD_INSTALL --login-mode password)"* ]]; then
    echo "homed autologin with blocking DM only failed (rc=$rc): out=$out"
    return 1
  fi

  # 4. Healthy checks keep the homed remedy unchanged.
  reset_homed_wait_fixture
  rc=0
  out="$(DOCTOR_HOMECTL_HOMED=1 run_doctor_cmd --doctor 2>&1)" || rc=$?
  if [[ $rc -ne 0 || -e "$doctor_dir/sudo.log" ||
    "$out" != *"Autologin: WARN (enabled for testuser — managed by systemd-homed; its home may not unlock with passwordless autologin — switch with: $CMD_INSTALL --login-mode password)"* ||
    "$out" == *"once the Home directory check passes"* ||
    "$out" != *"Doctor: PASS (0 issue(s), 1 warning(s))"* ]]; then
    echo "homed autologin healthy checks failed (rc=$rc): out=$out"
    return 1
  fi
)
if doc_homed_wait_out="$(doctor_homed_wait_clause_case 2>&1)"; then
  pass "install.sh --doctor appends the Home directory wait clause to systemd-homed autologin remedies when Home fails and keeps healthy output unchanged"
else
  fail "install.sh --doctor systemd-homed autologin wait clause: $doc_homed_wait_out"
fi
rm -rf "$doctor_dir/wait_clause_homed"

# ---------------------------------------------------------------------------
# --status and --status --json include --autostart-delay <n> in reproduce_args
# only when ~/.config/lightxdm/autostart-delay is a valid regular file (1-30),
# and --doctor's Auto-start delay row behaves unchanged.
# ---------------------------------------------------------------------------
status_autostart_delay_reproduce_case() (
  local root="$TMP_DIR/status_autostart_delay_reproduce"
  local home="$root/home" etc="$root/etc" bin="$root/bin" sysroot="$root/sysroot"
  local sudo_log="$root/sudo.log" err_file="$root/json.err"
  local delay_file="$home/.config/lightxdm/autostart-delay"
  local caller_uid="$((EUID == 0 ? 1000 : EUID))"
  local txt="" js="" rc=0 jrc=0 doc_out="" doc_rc=0

  rm -rf -- "$root"
  mkdir -p "$home/.config/lightxdm" "$home/.local/state/lightxdm" \
    "$etc/pam.d" "$etc/lightxdm" "$etc/systemd/system" "$etc/getty@tty1.service.d" \
    "$bin" "$sysroot/usr/lib/security"
  chmod 755 "$etc/lightxdm"
  : >"$sysroot/usr/lib/security/pam_gnome_keyring.so"
  printf '%s\n' "$caller_uid" >"$etc/lightxdm/owner-uid"
  chmod 644 "$etc/lightxdm/owner-uid"
  printf 'de=i3\nno_packages=1\nno_keyring=1\n' >"$home/.local/state/lightxdm/install-choices"
  cp "$REPO_ROOT/dotfiles/.bash_profile" "$home/.bash_profile"
  cp "$REPO_ROOT/dotfiles/.xinitrc-i3" "$home/.xinitrc"
  chmod 755 "$home/.xinitrc"
  install -m744 "$REPO_ROOT/dotfiles/.gpg-agent-gnome" "$home/.gpg-agent-gnome"
  install -Dm644 "$REPO_ROOT/dotfiles/lightxdm-gpg-agent-tty.desktop" "$home/.config/autostart/lightxdm-gpg-agent-tty.desktop"
  printf '#%%PAM-1.0\nauth       include      system-local-login\nsession    include      system-local-login\n' >"$etc/pam.d/login"

  ln -sf "$STUB_BIN/stat" "$bin/stat"
  cat >"$bin/id" <<'EOF'
#!/usr/bin/env bash
case "${1:-}" in
  -un) printf 'testuser\n' ;;
  -nG) printf 'testuser wheel\n' ;;
  *) printf '%s\n' "${SD_UID:-1000}" ;;
esac
EOF
  cat >"$bin/getent" <<'EOF'
#!/usr/bin/env bash
if [[ "${1:-}" == passwd ]]; then
  printf '%s:x:%s:%s::%s:%s\n' "${2:-testuser}" "${SD_UID:-1000}" "${SD_UID:-1000}" "${HOME:-/tmp}" "${SD_SHELL:-/bin/bash}"
  exit 0
fi
exit 2
EOF
  cat >"$bin/sudo" <<'EOF'
#!/usr/bin/env bash
printf 'sudo %s\n' "$*" >>"${SD_SUDO_LOG:?}"
exit 1
EOF
  cat >"$bin/systemctl" <<'EOF'
#!/usr/bin/env bash
case "${1:-}:${2:-}" in
  is-enabled:getty@tty1.service) printf 'enabled\n' ;;
  is-enabled:*) printf 'disabled\n'; exit 1 ;;
  list-unit-files:) printf 'getty@tty1.service enabled\n' ;;
esac
EOF
  printf '#!/usr/bin/env bash\nexit 0\n' >"$bin/startx"
  printf '#!/usr/bin/env bash\nexit 0\n' >"$bin/i3"
  printf '#!/usr/bin/env bash\nexit 0\n' >"$bin/pinentry-gnome3"
  cat >"$bin/locale" <<'EOF'
#!/usr/bin/env bash
[[ "${1:-}" == "-a" ]] && printf 'C\nC.utf8\nPOSIX\n'
EOF
  cat >"$bin/homectl" <<'EOF'
#!/usr/bin/env bash
exit 1
EOF
  chmod +x "$bin/"{id,getent,sudo,systemctl,startx,i3,pinentry-gnome3,locale,homectl}

  run_sd() {
    env -u SUDO_USER -u SUDO_UID -u XDG_STATE_HOME -u XDG_CONFIG_HOME -u ZDOTDIR -u GNUPGHOME -u XDG_RUNTIME_DIR \
      HOME="$home" \
      USER="testuser" \
      SD_UID="$caller_uid" \
      SD_SUDO_LOG="$sudo_log" \
      SD_SHELL="${SD_SHELL:-/bin/bash}" \
      PINENTRY_GNOME_BIN="$bin/pinentry-gnome3" \
      SESSION_ROOT="$sysroot" \
      MACHINE_OWNER_FILE="$etc/lightxdm/owner-uid" \
      LOGIN_FILE="$etc/pam.d/login" \
      PAM_KEYRING_STATE="$etc/lightxdm/missing-pam-keyring" \
      PAM_LOGIN_BASE_STATE="$etc/lightxdm/missing-pam-login-base" \
      GNOME_SESSION_TYPE_DEST="$etc/lightxdm/missing-gnome.conf" \
      DM_STATE_FILE="$etc/lightxdm/missing-dm-state" \
      DISPLAY_MANAGER_LINK="$etc/systemd/system/display-manager.service" \
      AUTOLOGIN_DROPIN_DIR="$etc/getty@tty1.service.d" \
      PATH="$bin:/usr/bin:/bin" \
      bash "$REPO_ROOT/install.sh" "$@"
  }

  # 1. After --autostart-delay 5: --status and --status --json carry --autostart-delay 5, and --doctor passes cleanly.
  : >"$sudo_log"
  run_sd --autostart-delay 5 >/dev/null 2>&1 || { echo "apply --autostart-delay 5 failed"; return 1; }
  rc=0 jrc=0
  txt="$(run_sd --status 2>&1)" || rc=$?
  js="$(run_sd --status --json 2>"$err_file")" || jrc=$?
  doc_rc=0
  doc_out="$(run_sd --doctor 2>&1)" || doc_rc=$?
  if [[ $rc -ne 0 || $jrc -ne 0 || $doc_rc -ne 0 || -s "$sudo_log" || -s "$err_file" ||
    "$txt" != *"Auto-start delay: 5 s ($delay_file)"* ||
    "$txt" != *$'\n'"Reproduce with: bash install.sh --de i3 --no-packages --no-keyring --autostart-delay 5"$'\n'* ||
    "$doc_out" == *"Auto-start delay:"* || "$doc_out" != *"Doctor: PASS"* ]] ||
    ! JSON_OUT="$js" PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
d = json.loads(os.environ["JSON_OUT"])
assert d["tty1"]["autostart_delay_seconds"] == 5, d["tty1"]
assert d["install_choices"]["reproduce_args"] == [
    "--de", "i3", "--no-packages", "--no-keyring", "--autostart-delay", "5",
], d["install_choices"]
PY
  then
    echo "valid 5 failed (rc=$rc/$jrc/$doc_rc): txt=$txt json=$js doc=$doc_out"
    return 1
  fi

  # 2. Range bounds (1, 30) and hand-written leading-zero (07 -> 7) normalize cleanly in reproduce_args.
  local spec raw want_n
  for spec in "1:1" "30:30" "07:7"; do
    raw="${spec%%:*}"
    want_n="${spec#*:}"
    printf '%s\n' "$raw" >"$delay_file"
    rc=0 jrc=0
    txt="$(run_sd --status 2>&1)" || rc=$?
    js="$(run_sd --status --json 2>"$err_file")" || jrc=$?
    if [[ $rc -ne 0 || $jrc -ne 0 || -s "$err_file" ||
      "$txt" != *$'\n'"Reproduce with: bash install.sh --de i3 --no-packages --no-keyring --autostart-delay $want_n"$'\n'* ]] ||
      ! JSON_OUT="$js" WANT_N="$want_n" PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
d = json.loads(os.environ["JSON_OUT"])
n = os.environ["WANT_N"]
assert d["tty1"]["autostart_delay_seconds"] == int(n), d["tty1"]
assert d["install_choices"]["reproduce_args"] == [
    "--de", "i3", "--no-packages", "--no-keyring", "--autostart-delay", n,
], d["install_choices"]
PY
    then
      echo "bound $spec failed (rc=$rc/$jrc): txt=$txt json=$js"
      return 1
    fi
  done

  # 3. After --autostart-delay off: absent file omits --autostart-delay from reproduce_args.
  run_sd --autostart-delay off >/dev/null 2>&1 || { echo "apply --autostart-delay off failed"; return 1; }
  rc=0 jrc=0
  txt="$(run_sd --status 2>&1)" || rc=$?
  js="$(run_sd --status --json 2>"$err_file")" || jrc=$?
  if [[ $rc -ne 0 || $jrc -ne 0 || -s "$err_file" || -e "$delay_file" ||
    "$txt" == *"Auto-start delay:"* ||
    "$txt" != *$'\n'"Reproduce with: bash install.sh --de i3 --no-packages --no-keyring"$'\n'* ]] ||
    ! JSON_OUT="$js" PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
d = json.loads(os.environ["JSON_OUT"])
assert d["tty1"]["autostart_delay_seconds"] is None, d["tty1"]
assert d["install_choices"]["reproduce_args"] == ["--de", "i3", "--no-packages", "--no-keyring"], d["install_choices"]
PY
  then
    echo "after off failed (rc=$rc/$jrc): txt=$txt json=$js"
    return 1
  fi

  # 4. Invalid content, symlinked file, directory target, and symlinked parent omit --autostart-delay from reproduce_args.
  printf '5\n' >"$root/delay_link_target"
  local bad_kind
  for bad_kind in zero over30 alpha empty symlink dir; do
    rm -rf -- "$delay_file"
    case "$bad_kind" in
      zero) printf '0\n' >"$delay_file" ;;
      over30) printf '31\n' >"$delay_file" ;;
      alpha) printf 'abc\n' >"$delay_file" ;;
      empty) : >"$delay_file" ;;
      symlink) ln -s "$root/delay_link_target" "$delay_file" ;;
      dir) mkdir -p "$delay_file" ;;
    esac
    rc=0 jrc=0
    txt="$(run_sd --status 2>&1)" || rc=$?
    js="$(run_sd --status --json 2>"$err_file")" || jrc=$?
    doc_rc=0
    doc_out="$(run_sd --doctor 2>&1)" || doc_rc=$?
    if [[ $rc -ne 0 || $jrc -ne 0 || $doc_rc -ne 0 || -s "$err_file" ||
      "$txt" != *"Auto-start delay: ignored"* ||
      "$txt" != *$'\n'"Reproduce with: bash install.sh --de i3 --no-packages --no-keyring"$'\n'* ||
      "$txt" == *"--autostart-delay"* ||
      "$doc_out" != *"Auto-start delay: WARN"* ]] ||
      ! JSON_OUT="$js" PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
d = json.loads(os.environ["JSON_OUT"])
assert d["tty1"]["autostart_delay_seconds"] is None, d["tty1"]
assert d["install_choices"]["reproduce_args"] == ["--de", "i3", "--no-packages", "--no-keyring"], d["install_choices"]
PY
    then
      echo "invalid $bad_kind failed (rc=$rc/$jrc/$doc_rc): txt=$txt json=$js doc=$doc_out"
      return 1
    fi
  done

  # Symlinked ~/.config/lightxdm omits --autostart-delay from reproduce_args even if target holds a valid file.
  rm -rf -- "$home/.config/lightxdm"
  mkdir -p "$root/sym_lxdm"
  printf '5\n' >"$root/sym_lxdm/autostart-delay"
  ln -s "$root/sym_lxdm" "$home/.config/lightxdm"
  rc=0 jrc=0
  txt="$(run_sd --status 2>&1)" || rc=$?
  js="$(run_sd --status --json 2>"$err_file")" || jrc=$?
  if [[ $rc -ne 0 || $jrc -ne 0 || -s "$err_file" ||
    "$txt" != *"Auto-start delay: unknown"* ||
    "$txt" != *$'\n'"Reproduce with: bash install.sh --de i3 --no-packages --no-keyring"$'\n'* ||
    "$txt" == *"--autostart-delay"* ]] ||
    ! JSON_OUT="$js" PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
d = json.loads(os.environ["JSON_OUT"])
assert d["tty1"]["autostart_delay_seconds"] is None, d["tty1"]
assert d["install_choices"]["reproduce_args"] == ["--de", "i3", "--no-packages", "--no-keyring"], d["install_choices"]
PY
  then
    echo "symlinked parent failed (rc=$rc/$jrc): txt=$txt json=$js"
    return 1
  fi
  rm -f -- "$home/.config/lightxdm"
  mkdir -p "$home/.config/lightxdm"

  # 5. Combined with managed --setup-shell and --setup-gpg --gpg-ssh in reproduce_args.
  run_sd --setup-shell zsh >/dev/null 2>&1 || { echo "setup-shell zsh failed"; return 1; }
  run_sd --setup-gpg gnome --gpg-ssh >/dev/null 2>&1 || { echo "setup-gpg gnome failed"; return 1; }
  run_sd --autostart-delay 5 >/dev/null 2>&1 || { echo "autostart-delay 5 failed"; return 1; }
  rc=0 jrc=0
  txt="$(SD_SHELL=/usr/bin/zsh run_sd --status 2>&1)" || rc=$?
  js="$(SD_SHELL=/usr/bin/zsh run_sd --status --json 2>"$err_file")" || jrc=$?
  if [[ $rc -ne 0 || $jrc -ne 0 || -s "$err_file" ||
    "$txt" != *$'\n'"Reproduce with: bash install.sh --de i3 --no-packages --no-keyring --setup-shell zsh --setup-gpg gnome --gpg-ssh --autostart-delay 5"$'\n'* ]] ||
    ! JSON_OUT="$js" PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
d = json.loads(os.environ["JSON_OUT"])
assert d["install_choices"]["reproduce_args"] == [
    "--de", "i3", "--no-packages", "--no-keyring",
    "--setup-shell", "zsh", "--setup-gpg", "gnome", "--gpg-ssh",
    "--autostart-delay", "5",
], d["install_choices"]
PY
  then
    echo "combined reproduce_args failed (rc=$rc/$jrc): txt=$txt json=$js"
    return 1
  fi

  # 6. Without install-choices, reproduce_args stays null even with a valid delay file.
  rm -f -- "$home/.local/state/lightxdm/install-choices"
  rc=0 jrc=0
  txt="$(run_sd --status 2>&1)" || rc=$?
  js="$(run_sd --status --json 2>"$err_file")" || jrc=$?
  if [[ $rc -ne 0 || $jrc -ne 0 || -s "$err_file" || -s "$sudo_log" ||
    "$txt" != *"Auto-start delay: 5 s ($delay_file)"* || "$txt" == *"Reproduce with:"* ]] ||
    ! JSON_OUT="$js" PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
d = json.loads(os.environ["JSON_OUT"])
assert d["tty1"]["autostart_delay_seconds"] == 5, d["tty1"]
assert d["install_choices"]["reproduce_args"] is None, d["install_choices"]
PY
  then
    echo "no install-choices failed (rc=$rc/$jrc): txt=$txt json=$js"
    return 1
  fi
)
if status_delay_repro_out="$(status_autostart_delay_reproduce_case 2>&1)"; then
  pass "install.sh --status [--json] carries --autostart-delay in reproduce_args only for a valid delay file and keeps --doctor unchanged"
else
  fail "install.sh --status autostart-delay reproduce_args: $status_delay_repro_out"
fi
rm -rf "$TMP_DIR/status_autostart_delay_reproduce"

# ---------------------------------------------------------------------------
# --status and --status --json include --session-journal on in reproduce_args
# only when ~/.config/lightxdm/session-journal is enabled below real dirs.
# ---------------------------------------------------------------------------
status_session_journal_reproduce_case() (
  local root="$TMP_DIR/status_session_journal_reproduce"
  local home="$root/home" etc="$root/etc" bin="$root/bin" sysroot="$root/sysroot"
  local sudo_log="$root/sudo.log" err_file="$root/json.err"
  local journal_file="$home/.config/lightxdm/session-journal"
  local caller_uid="$((EUID == 0 ? 1000 : EUID))"
  local txt="" js="" rc=0 jrc=0 doc_out="" doc_rc=0

  rm -rf -- "$root"
  mkdir -p "$home/.config/lightxdm" "$home/.local/state/lightxdm" \
    "$etc/pam.d" "$etc/lightxdm" "$etc/systemd/system" "$etc/getty@tty1.service.d" \
    "$bin" "$sysroot/usr/lib/security"
  chmod 755 "$etc/lightxdm"
  : >"$sysroot/usr/lib/security/pam_gnome_keyring.so"
  printf '%s\n' "$caller_uid" >"$etc/lightxdm/owner-uid"
  chmod 644 "$etc/lightxdm/owner-uid"
  printf 'de=i3\nno_packages=1\nno_keyring=1\n' >"$home/.local/state/lightxdm/install-choices"
  cp "$REPO_ROOT/dotfiles/.bash_profile" "$home/.bash_profile"
  cp "$REPO_ROOT/dotfiles/.xinitrc-i3" "$home/.xinitrc"
  chmod 755 "$home/.xinitrc"
  install -m744 "$REPO_ROOT/dotfiles/.gpg-agent-gnome" "$home/.gpg-agent-gnome"
  install -Dm644 "$REPO_ROOT/dotfiles/lightxdm-gpg-agent-tty.desktop" "$home/.config/autostart/lightxdm-gpg-agent-tty.desktop"
  printf '#%%PAM-1.0\nauth       include      system-local-login\nsession    include      system-local-login\n' >"$etc/pam.d/login"

  ln -sf "$STUB_BIN/stat" "$bin/stat"
  cat >"$bin/id" <<'EOF'
#!/usr/bin/env bash
case "${1:-}" in
  -un) printf 'testuser\n' ;;
  -nG) printf 'testuser wheel\n' ;;
  *) printf '%s\n' "${SJR_UID:-1000}" ;;
esac
EOF
  cat >"$bin/getent" <<'EOF'
#!/usr/bin/env bash
if [[ "${1:-}" == passwd ]]; then
  printf '%s:x:%s:%s::%s:%s\n' "${2:-testuser}" "${SJR_UID:-1000}" "${SJR_UID:-1000}" "${HOME:-/tmp}" "${SJR_SHELL:-/bin/bash}"
  exit 0
fi
exit 2
EOF
  cat >"$bin/sudo" <<'EOF'
#!/usr/bin/env bash
printf 'sudo %s\n' "$*" >>"${SJR_SUDO_LOG:?}"
exit 1
EOF
  cat >"$bin/systemctl" <<'EOF'
#!/usr/bin/env bash
case "${1:-}:${2:-}" in
  is-enabled:getty@tty1.service) printf 'enabled\n' ;;
  is-enabled:*) printf 'disabled\n'; exit 1 ;;
  list-unit-files:) printf 'getty@tty1.service enabled\n' ;;
esac
EOF
  printf '#!/usr/bin/env bash\nexit 0\n' >"$bin/startx"
  printf '#!/usr/bin/env bash\nexit 0\n' >"$bin/i3"
  printf '#!/usr/bin/env bash\nexit 0\n' >"$bin/pinentry-gnome3"
  cat >"$bin/locale" <<'EOF'
#!/usr/bin/env bash
[[ "${1:-}" == "-a" ]] && printf 'C\nC.utf8\nPOSIX\n'
EOF
  cat >"$bin/homectl" <<'EOF'
#!/usr/bin/env bash
exit 1
EOF
  chmod +x "$bin/"{id,getent,sudo,systemctl,startx,i3,pinentry-gnome3,locale,homectl}

  run_sjr() {
    env -u SUDO_USER -u SUDO_UID -u XDG_STATE_HOME -u XDG_CONFIG_HOME -u ZDOTDIR -u GNUPGHOME -u XDG_RUNTIME_DIR \
      HOME="$home" \
      USER="testuser" \
      SJR_UID="$caller_uid" \
      SJR_SUDO_LOG="$sudo_log" \
      SJR_SHELL="${SJR_SHELL:-/bin/bash}" \
      PINENTRY_GNOME_BIN="$bin/pinentry-gnome3" \
      SESSION_ROOT="$sysroot" \
      MACHINE_OWNER_FILE="$etc/lightxdm/owner-uid" \
      LOGIN_FILE="$etc/pam.d/login" \
      PAM_KEYRING_STATE="$etc/lightxdm/missing-pam-keyring" \
      PAM_LOGIN_BASE_STATE="$etc/lightxdm/missing-pam-login-base" \
      GNOME_SESSION_TYPE_DEST="$etc/lightxdm/missing-gnome.conf" \
      DM_STATE_FILE="$etc/lightxdm/missing-dm-state" \
      DISPLAY_MANAGER_LINK="$etc/systemd/system/display-manager.service" \
      AUTOLOGIN_DROPIN_DIR="$etc/getty@tty1.service.d" \
      PATH="$bin:/usr/bin:/bin" \
      bash "$REPO_ROOT/install.sh" "$@"
  }

  # 1. After --session-journal on: --status and --status --json carry --session-journal on, and --doctor passes cleanly.
  : >"$sudo_log"
  run_sjr --session-journal on >/dev/null 2>&1 || { echo "apply --session-journal on failed"; return 1; }
  rc=0 jrc=0
  txt="$(run_sjr --status 2>&1)" || rc=$?
  js="$(run_sjr --status --json 2>"$err_file")" || jrc=$?
  doc_rc=0
  doc_out="$(run_sjr --doctor 2>&1)" || doc_rc=$?
  if [[ $rc -ne 0 || $jrc -ne 0 || $doc_rc -ne 0 || -s "$sudo_log" || -s "$err_file" ||
    "$txt" != *"Session journal: enabled ($journal_file exists)"* ||
    "$txt" != *$'\n'"Reproduce with: bash install.sh --de i3 --no-packages --no-keyring --session-journal on"$'\n'* ||
    "$doc_out" != *"Doctor: PASS"* ]] ||
    ! JSON_OUT="$js" PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
d = json.loads(os.environ["JSON_OUT"])
assert d["tty1"]["session_journal"] is True, d["tty1"]
assert d["install_choices"]["reproduce_args"] == [
    "--de", "i3", "--no-packages", "--no-keyring", "--session-journal", "on",
], d["install_choices"]
PY
  then
    echo "on reproduce failed (rc=$rc/$jrc/$doc_rc): txt=$txt json=$js doc=$doc_out"
    return 1
  fi

  # 2. After --session-journal off: absent file omits --session-journal from reproduce_args.
  run_sjr --session-journal off >/dev/null 2>&1 || { echo "apply --session-journal off failed"; return 1; }
  rc=0 jrc=0
  txt="$(run_sjr --status 2>&1)" || rc=$?
  js="$(run_sjr --status --json 2>"$err_file")" || jrc=$?
  if [[ $rc -ne 0 || $jrc -ne 0 || -s "$err_file" || -e "$journal_file" ||
    "$txt" != *"Session journal: disabled"* ||
    "$txt" != *$'\n'"Reproduce with: bash install.sh --de i3 --no-packages --no-keyring"$'\n'* ||
    "$txt" == *"--session-journal"* ]] ||
    ! JSON_OUT="$js" PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
d = json.loads(os.environ["JSON_OUT"])
assert d["tty1"]["session_journal"] is False, d["tty1"]
assert d["install_choices"]["reproduce_args"] == ["--de", "i3", "--no-packages", "--no-keyring"], d["install_choices"]
PY
  then
    echo "after off failed (rc=$rc/$jrc): txt=$txt json=$js"
    return 1
  fi

  # 3. Dangling symlink at session-journal and symlinked ~/.config/lightxdm omit --session-journal from reproduce_args.
  ln -s "$root/missing-journal-target" "$journal_file"
  rc=0 jrc=0
  txt="$(run_sjr --status 2>&1)" || rc=$?
  js="$(run_sjr --status --json 2>"$err_file")" || jrc=$?
  if [[ $rc -ne 0 || $jrc -ne 0 || -s "$err_file" ||
    "$txt" != *"Session journal: disabled"* ||
    "$txt" == *"--session-journal"* ]] ||
    ! JSON_OUT="$js" PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
d = json.loads(os.environ["JSON_OUT"])
assert d["tty1"]["session_journal"] is False, d["tty1"]
assert d["install_choices"]["reproduce_args"] == ["--de", "i3", "--no-packages", "--no-keyring"], d["install_choices"]
PY
  then
    echo "dangling symlink failed (rc=$rc/$jrc): txt=$txt json=$js"
    return 1
  fi
  rm -rf -- "$home/.config/lightxdm"
  mkdir -p "$root/sym_lxdm"
  : >"$root/sym_lxdm/session-journal"
  ln -s "$root/sym_lxdm" "$home/.config/lightxdm"
  rc=0 jrc=0
  txt="$(run_sjr --status 2>&1)" || rc=$?
  js="$(run_sjr --status --json 2>"$err_file")" || jrc=$?
  if [[ $rc -ne 0 || $jrc -ne 0 || -s "$err_file" ||
    "$txt" != *"Session journal: unknown"* ||
    "$txt" == *"--session-journal"* ]] ||
    ! JSON_OUT="$js" PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
d = json.loads(os.environ["JSON_OUT"])
assert d["tty1"]["session_journal"] is None, d["tty1"]
assert d["install_choices"]["reproduce_args"] == ["--de", "i3", "--no-packages", "--no-keyring"], d["install_choices"]
PY
  then
    echo "symlinked parent failed (rc=$rc/$jrc): txt=$txt json=$js"
    return 1
  fi
  rm -f -- "$home/.config/lightxdm"
  mkdir -p "$home/.config/lightxdm"

  # 4. Combined with managed --setup-shell, --setup-gpg --gpg-ssh, and --autostart-delay in reproduce_args.
  run_sjr --setup-shell zsh >/dev/null 2>&1 || { echo "setup-shell zsh failed"; return 1; }
  run_sjr --setup-gpg gnome --gpg-ssh >/dev/null 2>&1 || { echo "setup-gpg gnome failed"; return 1; }
  run_sjr --autostart-delay 5 >/dev/null 2>&1 || { echo "autostart-delay 5 failed"; return 1; }
  run_sjr --session-journal on >/dev/null 2>&1 || { echo "session-journal on failed"; return 1; }
  rc=0 jrc=0
  txt="$(SJR_SHELL=/usr/bin/zsh run_sjr --status 2>&1)" || rc=$?
  js="$(SJR_SHELL=/usr/bin/zsh run_sjr --status --json 2>"$err_file")" || jrc=$?
  if [[ $rc -ne 0 || $jrc -ne 0 || -s "$err_file" ||
    "$txt" != *$'\n'"Reproduce with: bash install.sh --de i3 --no-packages --no-keyring --setup-shell zsh --setup-gpg gnome --gpg-ssh --autostart-delay 5 --session-journal on"$'\n'* ]] ||
    ! JSON_OUT="$js" PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
d = json.loads(os.environ["JSON_OUT"])
assert d["install_choices"]["reproduce_args"] == [
    "--de", "i3", "--no-packages", "--no-keyring",
    "--setup-shell", "zsh", "--setup-gpg", "gnome", "--gpg-ssh",
    "--autostart-delay", "5", "--session-journal", "on",
], d["install_choices"]
PY
  then
    echo "combined reproduce_args failed (rc=$rc/$jrc): txt=$txt json=$js"
    return 1
  fi

  # 5. Without install-choices, reproduce_args stays null even when session-journal is enabled.
  rm -f -- "$home/.local/state/lightxdm/install-choices"
  rc=0 jrc=0
  txt="$(run_sjr --status 2>&1)" || rc=$?
  js="$(run_sjr --status --json 2>"$err_file")" || jrc=$?
  if [[ $rc -ne 0 || $jrc -ne 0 || -s "$err_file" || -s "$sudo_log" ||
    "$txt" != *"Session journal: enabled ($journal_file exists)"* || "$txt" == *"Reproduce with:"* ]] ||
    ! JSON_OUT="$js" PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
d = json.loads(os.environ["JSON_OUT"])
assert d["tty1"]["session_journal"] is True, d["tty1"]
assert d["install_choices"]["reproduce_args"] is None, d["install_choices"]
PY
  then
    echo "no install-choices failed (rc=$rc/$jrc): txt=$txt json=$js"
    return 1
  fi
)
if status_journal_repro_out="$(status_session_journal_reproduce_case 2>&1)"; then
  pass "install.sh --status [--json] carries --session-journal on in reproduce_args only when enabled below real directories"
else
  fail "install.sh --status session-journal reproduce_args: $status_journal_repro_out"
fi
rm -rf "$TMP_DIR/status_session_journal_reproduce"

# ---------------------------------------------------------------------------
# --doctor Auto-start delay remedies name --autostart-delay for symlink and
# invalid-line files, keep unreadable/non-regular remedies unchanged, append
# the Home directory wait clause when Home fails, and applying the printed
# commands clears the warning while keeping exit status 0.
# ---------------------------------------------------------------------------
doctor_autostart_delay_remedy_case() (
  local root="$TMP_DIR/doctor_autostart_delay_remedy"
  local home="$root/home" etc="$root/etc" bin="$root/bin" sysroot="$root/sysroot"
  local sudo_log="$root/sudo.log" err_file="$root/json.err"
  local delay_file="$home/.config/lightxdm/autostart-delay"
  local delay_target="$root/delay_target"
  local delay_file_q="" delay_head="" home_mode=""
  local caller_uid="$((EUID == 0 ? 1000 : EUID))"
  local doc_out="" doc_js="" doc_rc=0 js_rc=0 apply_rc=0 apply_out=""
  local row_line="" want_detail="" printed_cmd="" printed_pair="" cmd1="" cmd2=""

  rm -rf -- "$root"
  mkdir -p "$home/.config/lightxdm" "$home/.local/state/lightxdm" \
    "$etc/pam.d" "$etc/lightxdm" "$etc/systemd/system" "$etc/getty@tty1.service.d" \
    "$bin" "$sysroot/usr/lib/security"
  chmod 755 "$etc/lightxdm"
  : >"$sysroot/usr/lib/security/pam_gnome_keyring.so"
  printf '%s\n' "$caller_uid" >"$etc/lightxdm/owner-uid"
  chmod 644 "$etc/lightxdm/owner-uid"
  printf 'de=i3\nno_packages=1\nno_keyring=1\n' >"$home/.local/state/lightxdm/install-choices"
  cp "$REPO_ROOT/dotfiles/.bash_profile" "$home/.bash_profile"
  cp "$REPO_ROOT/dotfiles/.xinitrc-i3" "$home/.xinitrc"
  chmod 755 "$home/.xinitrc"
  install -m744 "$REPO_ROOT/dotfiles/.gpg-agent-gnome" "$home/.gpg-agent-gnome"
  install -Dm644 "$REPO_ROOT/dotfiles/lightxdm-gpg-agent-tty.desktop" "$home/.config/autostart/lightxdm-gpg-agent-tty.desktop"
  printf '#%%PAM-1.0\nauth       include      system-local-login\nsession    include      system-local-login\n' >"$etc/pam.d/login"

  ln -sf "$STUB_BIN/stat" "$bin/stat"
  cat >"$bin/id" <<'EOF'
#!/usr/bin/env bash
case "${1:-}" in
  -un) printf 'testuser\n' ;;
  -nG) printf 'testuser wheel\n' ;;
  *) printf '%s\n' "${DAR_UID:-1000}" ;;
esac
EOF
  cat >"$bin/getent" <<'EOF'
#!/usr/bin/env bash
if [[ "${1:-}" == passwd ]]; then
  printf '%s:x:%s:%s::%s:/bin/bash\n' "${2:-testuser}" "${DAR_UID:-1000}" "${DAR_UID:-1000}" "${HOME:-/tmp}"
  exit 0
fi
exit 2
EOF
  cat >"$bin/sudo" <<'EOF'
#!/usr/bin/env bash
printf 'sudo %s\n' "$*" >>"${DAR_SUDO_LOG:?}"
exit 1
EOF
  cat >"$bin/systemctl" <<'EOF'
#!/usr/bin/env bash
case "${1:-}:${2:-}" in
  is-enabled:getty@tty1.service) printf 'enabled\n' ;;
  is-enabled:*) printf 'disabled\n'; exit 1 ;;
  list-unit-files:) printf 'getty@tty1.service enabled\n' ;;
esac
EOF
  printf '#!/usr/bin/env bash\nexit 0\n' >"$bin/startx"
  printf '#!/usr/bin/env bash\nexit 0\n' >"$bin/i3"
  printf '#!/usr/bin/env bash\nexit 0\n' >"$bin/pinentry-gnome3"
  cat >"$bin/locale" <<'EOF'
#!/usr/bin/env bash
[[ "${1:-}" == "-a" ]] && printf 'C\nC.utf8\nPOSIX\n'
EOF
  cat >"$bin/homectl" <<'EOF'
#!/usr/bin/env bash
exit 1
EOF
  chmod +x "$bin/"{id,getent,sudo,systemctl,startx,i3,pinentry-gnome3,locale,homectl}

  run_dar() {
    env -u SUDO_USER -u SUDO_UID -u XDG_STATE_HOME -u XDG_CONFIG_HOME -u ZDOTDIR -u GNUPGHOME -u XDG_RUNTIME_DIR \
      HOME="$home" \
      USER="testuser" \
      DAR_UID="$caller_uid" \
      DAR_SUDO_LOG="$sudo_log" \
      PINENTRY_GNOME_BIN="$bin/pinentry-gnome3" \
      SESSION_ROOT="$sysroot" \
      MACHINE_OWNER_FILE="$etc/lightxdm/owner-uid" \
      LOGIN_FILE="$etc/pam.d/login" \
      PAM_KEYRING_STATE="$etc/lightxdm/missing-pam-keyring" \
      PAM_LOGIN_BASE_STATE="$etc/lightxdm/missing-pam-login-base" \
      GNOME_SESSION_TYPE_DEST="$etc/lightxdm/missing-gnome.conf" \
      DM_STATE_FILE="$etc/lightxdm/missing-dm-state" \
      DISPLAY_MANAGER_LINK="$etc/systemd/system/display-manager.service" \
      AUTOLOGIN_DROPIN_DIR="$etc/getty@tty1.service.d" \
      PATH="$bin:/usr/bin:/bin" \
      bash "$REPO_ROOT/install.sh" "$@"
  }

  run_printed_cmd() {
    env -u SUDO_USER -u SUDO_UID -u XDG_STATE_HOME -u XDG_CONFIG_HOME -u ZDOTDIR -u GNUPGHOME -u XDG_RUNTIME_DIR \
      HOME="$home" \
      USER="testuser" \
      DAR_UID="$caller_uid" \
      DAR_SUDO_LOG="$sudo_log" \
      PATH="$bin:/usr/bin:/bin" \
      bash -c "$1"
  }

  assert_doctor_clean() {
    local label="$1"
    doc_rc=0 js_rc=0
    doc_out="$(run_dar --doctor 2>&1)" || doc_rc=$?
    doc_js="$(run_dar --doctor --json 2>"$err_file")" || js_rc=$?
    if [[ $doc_rc -ne 0 || $js_rc -ne 0 || -s "$err_file" || -s "$sudo_log" ||
      "$doc_out" == *"Auto-start delay"* || "$doc_out" != *"Doctor: PASS"* || "$doc_out" == *"warning(s)"* ]] ||
      ! JSON_OUT="$doc_js" PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
d = json.loads(os.environ["JSON_OUT"])
assert d["healthy"] is True and d["status"] == "pass" and d["issues"] == 0 and d["warnings"] == 0, d
assert not any(c["name"] == "Auto-start delay" for c in d["checks"]), d["checks"]
PY
    then
      echo "$label doctor-clean failed (rc=$doc_rc/$js_rc): out=[$doc_out] json=[$doc_js]"
      return 1
    fi
  }

  printf -v delay_file_q '%q' "$delay_file"
  delay_head="$delay_file is ignored: its first line must be a whole number of seconds from 1 to 30 — "
  : >"$sudo_log"

  # 1. Invalid-line file: printed primary command sets delay to 5 and clears the Auto-start delay warning.
  printf '0\n' >"$delay_file"
  want_detail="${delay_head}fix with: $CMD_INSTALL --autostart-delay 5 (or --autostart-delay off)"
  doc_rc=0 js_rc=0
  doc_out="$(run_dar --doctor 2>&1)" || doc_rc=$?
  doc_js="$(run_dar --doctor --json 2>"$err_file")" || js_rc=$?
  row_line="$(grep '^Auto-start delay: WARN (' <<<"$doc_out" || true)"
  printed_cmd="${row_line#"Auto-start delay: WARN (${delay_head}fix with: "}"
  printed_cmd="${printed_cmd%" (or --autostart-delay off))"}"
  if [[ $doc_rc -ne 0 || $js_rc -ne 0 || -s "$err_file" || -s "$sudo_log" ||
    "$row_line" != "Auto-start delay: WARN ($want_detail)" ||
    "$doc_out" != *"Doctor: PASS (0 issue(s), 1 warning(s))"* ||
    "$printed_cmd" != "$CMD_INSTALL --autostart-delay 5" ]] ||
    ! JSON_OUT="$doc_js" WANT_DETAIL="$want_detail" PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
d = json.loads(os.environ["JSON_OUT"])
rows = [c for c in d["checks"] if c["name"] == "Auto-start delay"]
assert d["healthy"] is True and d["status"] == "warn" and d["issues"] == 0 and d["warnings"] == 1, d
assert rows == [{"name": "Auto-start delay", "status": "warn", "detail": os.environ["WANT_DETAIL"]}], rows
PY
  then
    echo "invalid-line warn failed (rc=$doc_rc/$js_rc): out=[$doc_out] json=[$doc_js]"
    return 1
  fi
  apply_rc=0
  apply_out="$(run_printed_cmd "$printed_cmd" 2>&1)" || apply_rc=$?
  if [[ $apply_rc -ne 0 || -s "$sudo_log" || -L "$delay_file" || ! -f "$delay_file" || "$(cat -- "$delay_file")" != "5" ]]; then
    echo "invalid-line apply failed (rc=$apply_rc): out=[$apply_out]"
    return 1
  fi
  assert_doctor_clean "invalid-line-set-5" || return 1

  # 2. Invalid-line file: alternative --autostart-delay off removes it and clears the warning.
  printf '31\n' >"$delay_file"
  doc_rc=0
  doc_out="$(run_dar --doctor 2>&1)" || doc_rc=$?
  if [[ $doc_rc -ne 0 || "$doc_out" != *$'\n'"Auto-start delay: WARN ($want_detail)"$'\n'* ]]; then
    echo "invalid-line-31 warn failed (rc=$doc_rc): out=[$doc_out]"
    return 1
  fi
  apply_rc=0
  apply_out="$(run_printed_cmd "$CMD_INSTALL --autostart-delay off" 2>&1)" || apply_rc=$?
  if [[ $apply_rc -ne 0 || -s "$sudo_log" || -e "$delay_file" || -L "$delay_file" ]]; then
    echo "invalid-line off apply failed (rc=$apply_rc): out=[$apply_out]"
    return 1
  fi
  assert_doctor_clean "invalid-line-off" || return 1

  # 3. Symlinked delay file: running both printed commands replaces the link and clears the warning.
  printf '5\n' >"$delay_target"
  ln -s "$delay_target" "$delay_file"
  want_detail="${delay_head}replace the link: $CMD_INSTALL --autostart-delay off, then $CMD_INSTALL --autostart-delay 5"
  doc_rc=0 js_rc=0
  doc_out="$(run_dar --doctor 2>&1)" || doc_rc=$?
  doc_js="$(run_dar --doctor --json 2>"$err_file")" || js_rc=$?
  row_line="$(grep '^Auto-start delay: WARN (' <<<"$doc_out" || true)"
  printed_pair="${row_line#"Auto-start delay: WARN (${delay_head}replace the link: "}"
  printed_pair="${printed_pair%")"}"
  cmd1="${printed_pair%%, then *}"
  cmd2="${printed_pair#*, then }"
  if [[ $doc_rc -ne 0 || $js_rc -ne 0 || -s "$err_file" || -s "$sudo_log" ||
    "$row_line" != "Auto-start delay: WARN ($want_detail)" ||
    "$doc_out" != *"Doctor: PASS (0 issue(s), 1 warning(s))"* ||
    "$cmd1" != "$CMD_INSTALL --autostart-delay off" ||
    "$cmd2" != "$CMD_INSTALL --autostart-delay 5" ]] ||
    ! JSON_OUT="$doc_js" WANT_DETAIL="$want_detail" PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
d = json.loads(os.environ["JSON_OUT"])
rows = [c for c in d["checks"] if c["name"] == "Auto-start delay"]
assert d["healthy"] is True and d["status"] == "warn" and d["issues"] == 0 and d["warnings"] == 1, d
assert rows == [{"name": "Auto-start delay", "status": "warn", "detail": os.environ["WANT_DETAIL"]}], rows
PY
  then
    echo "symlink warn failed (rc=$doc_rc/$js_rc): out=[$doc_out] json=[$doc_js]"
    return 1
  fi
  apply_rc=0
  apply_out="$(run_printed_cmd "$cmd1" 2>&1)" || apply_rc=$?
  if [[ $apply_rc -ne 0 || -s "$sudo_log" || -L "$delay_file" || -e "$delay_file" || "$(cat -- "$delay_target")" != "5" ]]; then
    echo "symlink step 1 failed (rc=$apply_rc): out=[$apply_out]"
    return 1
  fi
  apply_rc=0
  apply_out="$(run_printed_cmd "$cmd2" 2>&1)" || apply_rc=$?
  if [[ $apply_rc -ne 0 || -s "$sudo_log" || -L "$delay_file" || ! -f "$delay_file" || "$(cat -- "$delay_file")" != "5" ]]; then
    echo "symlink step 2 failed (rc=$apply_rc): out=[$apply_out]"
    return 1
  fi
  assert_doctor_clean "symlink-replaced" || return 1

  # 4. Unreadable and non-regular remedies stay unchanged (exit status 0).
  if [[ $EUID -ne 0 ]]; then
    printf '5\n' >"$delay_file"
    chmod 000 "$delay_file"
    want_detail="${delay_head}fix with: chmod u+r -- $delay_file_q"
    doc_rc=0
    doc_out="$(run_dar --doctor 2>&1)" || doc_rc=$?
    chmod 644 "$delay_file"
    if [[ $doc_rc -ne 0 || "$doc_out" != *$'\n'"Auto-start delay: WARN ($want_detail)"$'\n'* ]]; then
      echo "unreadable remedy failed (rc=$doc_rc): out=[$doc_out]"
      return 1
    fi
  fi
  rm -rf -- "$delay_file"
  mkdir -p "$delay_file"
  want_detail="${delay_head}move it aside: mv -T --backup=numbered -- $delay_file_q $delay_file_q.off"
  doc_rc=0
  doc_out="$(run_dar --doctor 2>&1)" || doc_rc=$?
  if [[ $doc_rc -ne 0 || "$doc_out" != *$'\n'"Auto-start delay: WARN ($want_detail)"$'\n'* ]]; then
    echo "dir remedy failed (rc=$doc_rc): out=[$doc_out]"
    return 1
  fi
  rm -rf -- "$delay_file"

  # 5. Refused symlinked HOME appends the Home directory wait clause to both --autostart-delay remedies only.
  home_mode="$(stat -c %a -- "$root")"
  mv "$home" "$root/home_real"
  ln -s "$root/home_real" "$home"
  chmod g+w "$root"

  printf '0\n' >"$delay_file"
  want_detail="${delay_head}fix with: $CMD_INSTALL --autostart-delay 5 once the Home directory check passes (or --autostart-delay off)"
  doc_rc=0 js_rc=0
  doc_out="$(LIGHTXDM_TRUSTED_ROOT="$root" run_dar --doctor 2>&1)" || doc_rc=$?
  doc_js="$(LIGHTXDM_TRUSTED_ROOT="$root" run_dar --doctor --json 2>"$err_file")" || js_rc=$?
  if [[ $doc_rc -ne 1 || $js_rc -ne 1 || -s "$err_file" ||
    "$doc_out" != *$'\n'"Auto-start delay: WARN ($want_detail)"$'\n'* ]] ||
    ! JSON_OUT="$doc_js" WANT_DETAIL="$want_detail" PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
d = json.loads(os.environ["JSON_OUT"])
checks = {c["name"]: c for c in d["checks"]}
assert checks["Home directory"]["status"] == "fail", checks
assert checks["Auto-start delay"] == {"name": "Auto-start delay", "status": "warn", "detail": os.environ["WANT_DETAIL"]}, checks
PY
  then
    chmod "$home_mode" "$root"
    echo "unsafe-home invalid-line wait clause failed (rc=$doc_rc/$js_rc): out=[$doc_out] json=[$doc_js]"
    return 1
  fi

  rm -f -- "$delay_file"
  ln -s "$delay_target" "$delay_file"
  want_detail="${delay_head}replace the link: $CMD_INSTALL --autostart-delay off once the Home directory check passes, then $CMD_INSTALL --autostart-delay 5"
  doc_rc=0 js_rc=0
  doc_out="$(LIGHTXDM_TRUSTED_ROOT="$root" run_dar --doctor 2>&1)" || doc_rc=$?
  doc_js="$(LIGHTXDM_TRUSTED_ROOT="$root" run_dar --doctor --json 2>"$err_file")" || js_rc=$?
  if [[ $doc_rc -ne 1 || $js_rc -ne 1 || -s "$err_file" ||
    "$doc_out" != *$'\n'"Auto-start delay: WARN ($want_detail)"$'\n'* ]] ||
    ! JSON_OUT="$doc_js" WANT_DETAIL="$want_detail" PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
d = json.loads(os.environ["JSON_OUT"])
checks = {c["name"]: c for c in d["checks"]}
assert checks["Home directory"]["status"] == "fail", checks
assert checks["Auto-start delay"] == {"name": "Auto-start delay", "status": "warn", "detail": os.environ["WANT_DETAIL"]}, checks
PY
  then
    chmod "$home_mode" "$root"
    echo "unsafe-home symlink wait clause failed (rc=$doc_rc/$js_rc): out=[$doc_out] json=[$doc_js]"
    return 1
  fi

  rm -f -- "$delay_file"
  mkdir -p "$delay_file"
  want_detail="${delay_head}move it aside: mv -T --backup=numbered -- $delay_file_q $delay_file_q.off"
  doc_rc=0
  doc_out="$(LIGHTXDM_TRUSTED_ROOT="$root" run_dar --doctor 2>&1)" || doc_rc=$?
  chmod "$home_mode" "$root"
  rm -f "$home"
  mv "$root/home_real" "$home"
  if [[ $doc_rc -ne 1 || "$doc_out" != *$'\n'"Auto-start delay: WARN ($want_detail)"$'\n'* ]]; then
    echo "unsafe-home dir unexpectedly changed (rc=$doc_rc): out=[$doc_out]"
    return 1
  fi
)
if doc_delay_remedy_out="$(doctor_autostart_delay_remedy_case 2>&1)"; then
  pass "install.sh --doctor Auto-start delay remedies name --autostart-delay, keep unreadable/non-regular unchanged, and clear the warning when applied"
else
  fail "install.sh --doctor Auto-start delay remedies: $doc_delay_remedy_out"
fi
rm -rf "$TMP_DIR/doctor_autostart_delay_remedy"

# --doctor reports an unfinished install or --update recorded in install-pending.
doctor_install_pending_case() (
  local root="$TMP_DIR/doctor_install_pending"
  local home="$root/home" state="$root/state" etc="$root/etc" bin="$root/bin"
  local sudo_log="$root/sudo.log" err_file="$root/json.err"
  local pending="$state/lightxdm/install-pending"
  local doc_rc doc_out js_rc doc_js want_detail update_cmd
  mkdir -p "$home" "$state/lightxdm" "$etc/pam.d" "$etc/lightxdm" "$root/getty.d" "$root/dm" "$bin"
  cat >"$bin/sudo" <<EOF
#!/usr/bin/env bash
echo "sudo \$*" >>"$sudo_log"
exit 99
EOF
  cat >"$bin/id" <<'EOF'
#!/usr/bin/env bash
case "${1:-}" in
  -u) echo 1000 ;;
  -un) echo testuser ;;
  *) echo 1000 ;;
esac
EOF
  cat >"$bin/getent" <<'EOF'
#!/usr/bin/env bash
printf '%s:x:1000:1000::%s:/bin/bash\n' "${2:-testuser}" "$HOME"
EOF
  cat >"$bin/systemctl" <<'EOF'
#!/usr/bin/env bash
case "${1:-}" in
  is-enabled)
    [[ "${2:-}" == getty@tty1.service ]] && { echo enabled; exit 0; }
    echo disabled
    exit 1
    ;;
  list-unit-files) ;;
esac
EOF
  printf '#!/usr/bin/env bash\nexit 0\n' >"$bin/startx"
  printf '#!/usr/bin/env bash\nexit 0\n' >"$bin/startxfce4"
  chmod +x "$bin"/{sudo,id,getent,systemctl,startx,startxfce4}
  cat >"$etc/pam.d/login" <<'EOF'
#%PAM-1.0
auth       include      system-local-login
session    include      system-local-login
EOF

  run_dip() {
    env -u SHELLOPTS -u SUDO_USER -u SUDO_UID -u XDG_CONFIG_HOME -u ZDOTDIR -u XDG_RUNTIME_DIR \
      HOME="$home" XDG_STATE_HOME="$state" USER=testuser PATH="$bin:/usr/bin:/bin" \
      LOGIN_FILE="$etc/pam.d/login" \
      PAM_KEYRING_STATE="$etc/lightxdm/pam-keyring" \
      PAM_LOGIN_BASE_STATE="$etc/lightxdm/pam-login-base" \
      GNOME_SESSION_TYPE_DEST="$etc/lightxdm/gnome-session-type.conf" \
      DM_STATE_FILE="$etc/lightxdm/disabled-display-managers" \
      DISPLAY_MANAGER_LINK="$root/dm/display-manager.service" \
      AUTOLOGIN_DROPIN_DIR="$root/getty.d" \
      bash "$REPO_ROOT/install.sh" "$@"
  }

  update_cmd="$CMD_INSTALL --update"
  if PATH="$bin:/usr/bin:/bin" command -v lightxdm-update >/dev/null 2>&1; then
    update_cmd="lightxdm-update"
  fi

  # 1. Pending install marker with no dotfiles and no install-choices reports Install state FAIL (not "not installed").
  printf 'de=i3\nupdate=0\nstarted=1700000000\n' >"$pending"
  want_detail="an install for de=i3 did not finish — re-run: $CMD_INSTALL --de i3"
  doc_rc=0 js_rc=0
  doc_out="$(run_dip --doctor 2>&1)" || doc_rc=$?
  doc_js="$(run_dip --doctor --json 2>"$err_file")" || js_rc=$?
  if [[ $doc_rc -ne 1 || $js_rc -ne 1 || -s "$err_file" || -e "$sudo_log" ||
    "$doc_out" == *"lightXDM is not installed"* ||
    "$doc_out" != *"Install state: FAIL ($want_detail)"* ||
    "$doc_out" != *"Doctor: FAIL"* ]] ||
    { command -v python3 >/dev/null 2>&1 && ! JSON_OUT="$doc_js" WANT_DETAIL="$want_detail" PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
d = json.loads(os.environ["JSON_OUT"])
assert d["status"] == "fail" and d["healthy"] is False, d
rows = [c for c in d["checks"] if c["name"] == "Install state"]
assert rows == [{"name": "Install state", "status": "fail", "detail": os.environ["WANT_DETAIL"]}], rows
PY
    }; then
    echo "pending no-dotfiles failed (rc=$doc_rc/$js_rc): out=[$doc_out] json=[$doc_js] err=[$(cat "$err_file")]"
    return 1
  fi

  # 1b. Blocking display-manager.service appends dm_wait to update=0 pending install remedy.
  printf '[Unit]\nDescription=custom\n' >"$root/dm/display-manager.service"
  want_detail="an install for de=i3 did not finish — re-run: $CMD_INSTALL --de i3 once the Display managers check passes"
  doc_rc=0
  doc_out="$(run_dip --doctor 2>&1)" || doc_rc=$?
  rm -f -- "$root/dm/display-manager.service"
  if [[ $doc_rc -ne 1 || "$doc_out" != *"Install state: FAIL ($want_detail)"* ]]; then
    echo "pending dm_wait failed (rc=$doc_rc): out=[$doc_out]"
    return 1
  fi

  # 1c. Readable install-choices with no desktop recorded keeps the update=0 text unchanged.
  printf 'no_packages=1\n' >"$state/lightxdm/install-choices"
  want_detail="an install for de=i3 did not finish — re-run: $CMD_INSTALL --de i3"
  doc_rc=0 js_rc=0
  doc_out="$(run_dip --doctor 2>&1)" || doc_rc=$?
  doc_js="$(run_dip --doctor --json 2>"$err_file")" || js_rc=$?
  if [[ $doc_rc -ne 1 || $js_rc -ne 1 || -s "$err_file" || -e "$sudo_log" ||
    "$doc_out" != *"Install state: FAIL ($want_detail)"* ]] ||
    { command -v python3 >/dev/null 2>&1 && ! JSON_OUT="$doc_js" WANT_DETAIL="$want_detail" PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
d = json.loads(os.environ["JSON_OUT"])
assert d["status"] == "fail" and d["healthy"] is False, d
rows = [c for c in d["checks"] if c["name"] == "Install state"]
assert rows == [{"name": "Install state", "status": "fail", "detail": os.environ["WANT_DETAIL"]}], rows
PY
    }; then
    echo "pending no-saved-de failed (rc=$doc_rc/$js_rc): out=[$doc_out] json=[$doc_js]"
    return 1
  fi

  # 2. Healthy xfce install with update=0 pending marker for another desktop names both remedies (and before dm_wait).
  mkdir -p "$home/.config/autostart"
  printf 'de=xfce\nno_packages=1\n' >"$state/lightxdm/install-choices"
  cp "$REPO_ROOT/dotfiles/.bash_profile" "$home/.bash_profile"
  cp "$REPO_ROOT/dotfiles/.xinitrc-xfce" "$home/.xinitrc"
  cp "$REPO_ROOT/dotfiles/.gpg-agent-gnome" "$home/.gpg-agent-gnome"
  cp "$REPO_ROOT/dotfiles/lightxdm-gpg-agent-tty.desktop" "$home/.config/autostart/lightxdm-gpg-agent-tty.desktop"
  chmod 755 "$home/.xinitrc"
  chmod 744 "$home/.gpg-agent-gnome"
  printf 'de=i3\nupdate=0\nstarted=1700000001\n' >"$pending"
  want_detail="an install for de=i3 did not finish — re-run: $CMD_INSTALL --de i3, or keep de=xfce: $CMD_INSTALL --de xfce --no-packages"
  doc_rc=0 js_rc=0
  doc_out="$(run_dip --doctor 2>&1)" || doc_rc=$?
  doc_js="$(run_dip --doctor --json 2>"$err_file")" || js_rc=$?
  if [[ $doc_rc -ne 1 || $js_rc -ne 1 || -s "$err_file" || -e "$sudo_log" ||
    "$doc_out" != *"Install choices: ok (de=xfce, --no-packages)"* ||
    "$doc_out" != *"Install state: FAIL ($want_detail)"* ]] ||
    { command -v python3 >/dev/null 2>&1 && ! JSON_OUT="$doc_js" WANT_DETAIL="$want_detail" PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
d = json.loads(os.environ["JSON_OUT"])
assert d["status"] == "fail" and d["healthy"] is False, d
rows = [c for c in d["checks"] if c["name"] == "Install state"]
assert rows == [{"name": "Install state", "status": "fail", "detail": os.environ["WANT_DETAIL"]}], rows
PY
    }; then
    echo "pending different-de failed (rc=$doc_rc/$js_rc): out=[$doc_out] json=[$doc_js]"
    return 1
  fi

  # 2b. Blocking display-manager.service places dm_wait after the keep-saved remedy.
  printf '[Unit]\nDescription=custom\n' >"$root/dm/display-manager.service"
  want_detail="an install for de=i3 did not finish — re-run: $CMD_INSTALL --de i3, or keep de=xfce: $CMD_INSTALL --de xfce --no-packages once the Display managers check passes"
  doc_rc=0 js_rc=0
  doc_out="$(run_dip --doctor 2>&1)" || doc_rc=$?
  doc_js="$(run_dip --doctor --json 2>"$err_file")" || js_rc=$?
  rm -f -- "$root/dm/display-manager.service"
  if [[ $doc_rc -ne 1 || $js_rc -ne 1 || -s "$err_file" ||
    "$doc_out" != *"Install state: FAIL ($want_detail)"* ]] ||
    { command -v python3 >/dev/null 2>&1 && ! JSON_OUT="$doc_js" WANT_DETAIL="$want_detail" PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
d = json.loads(os.environ["JSON_OUT"])
rows = [c for c in d["checks"] if c["name"] == "Install state"]
assert rows == [{"name": "Install state", "status": "fail", "detail": os.environ["WANT_DETAIL"]}], rows
PY
    }; then
    echo "pending different-de dm_wait failed (rc=$doc_rc/$js_rc): out=[$doc_out] json=[$doc_js]"
    return 1
  fi

  # 2c. Pending update=0 naming the same desktop as install-choices keeps today's text unchanged.
  printf 'de=xfce\nupdate=0\nstarted=1700000002\n' >"$pending"
  want_detail="an install for de=xfce did not finish — re-run: $CMD_INSTALL --de xfce"
  doc_rc=0 js_rc=0
  doc_out="$(run_dip --doctor 2>&1)" || doc_rc=$?
  doc_js="$(run_dip --doctor --json 2>"$err_file")" || js_rc=$?
  if [[ $doc_rc -ne 1 || $js_rc -ne 1 || -s "$err_file" || -e "$sudo_log" ||
    "$doc_out" != *"Install state: FAIL ($want_detail)"* ]] ||
    { command -v python3 >/dev/null 2>&1 && ! JSON_OUT="$doc_js" WANT_DETAIL="$want_detail" PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
d = json.loads(os.environ["JSON_OUT"])
assert d["status"] == "fail" and d["healthy"] is False, d
rows = [c for c in d["checks"] if c["name"] == "Install state"]
assert rows == [{"name": "Install state", "status": "fail", "detail": os.environ["WANT_DETAIL"]}], rows
PY
    }; then
    echo "pending same-de failed (rc=$doc_rc/$js_rc): out=[$doc_out] json=[$doc_js]"
    return 1
  fi

  # 2d. Pending custom de=sway (update=0) against built-in saved de=xfce (no_packages=1): finish uses install_de_command for sway, keep preserves xfce's saved flags.
  printf 'de=sway\nupdate=0\nstarted=1700000002\n' >"$pending"
  want_detail="an install for de=sway did not finish — re-run: $CMD_INSTALL --no-packages --de sway, or keep de=xfce: $CMD_INSTALL --de xfce --no-packages"
  doc_rc=0 js_rc=0
  doc_out="$(run_dip --doctor 2>&1)" || doc_rc=$?
  doc_js="$(run_dip --doctor --json 2>"$err_file")" || js_rc=$?
  if [[ $doc_rc -ne 1 || $js_rc -ne 1 || -s "$err_file" || -e "$sudo_log" ||
    "$doc_out" != *"Install state: FAIL ($want_detail)"* ]] ||
    { command -v python3 >/dev/null 2>&1 && ! JSON_OUT="$doc_js" WANT_DETAIL="$want_detail" PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
d = json.loads(os.environ["JSON_OUT"])
assert d["status"] == "fail" and d["healthy"] is False, d
rows = [c for c in d["checks"] if c["name"] == "Install state"]
assert rows == [{"name": "Install state", "status": "fail", "detail": os.environ["WANT_DETAIL"]}], rows
PY
    }; then
    echo "pending custom-de failed (rc=$doc_rc/$js_rc): out=[$doc_out] json=[$doc_js]"
    return 1
  fi

  # 2e. Saved custom de=sway (no_packages=1) against built-in pending de=i3 (update=0) keeps saved_install_args order.
  printf 'de=sway\nno_packages=1\n' >"$state/lightxdm/install-choices"
  printf 'de=i3\nupdate=0\nstarted=1700000002\n' >"$pending"
  want_detail="an install for de=i3 did not finish — re-run: $CMD_INSTALL --de i3, or keep de=sway: $CMD_INSTALL --de sway --no-packages"
  doc_rc=0 js_rc=0
  doc_out="$(run_dip --doctor 2>&1)" || doc_rc=$?
  doc_js="$(run_dip --doctor --json 2>"$err_file")" || js_rc=$?
  if [[ $doc_rc -ne 1 || $js_rc -ne 1 || -s "$err_file" || -e "$sudo_log" ||
    "$doc_out" != *"Install state: FAIL ($want_detail)"* ]] ||
    { command -v python3 >/dev/null 2>&1 && ! JSON_OUT="$doc_js" WANT_DETAIL="$want_detail" PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
d = json.loads(os.environ["JSON_OUT"])
assert d["status"] == "fail" and d["healthy"] is False, d
rows = [c for c in d["checks"] if c["name"] == "Install state"]
assert rows == [{"name": "Install state", "status": "fail", "detail": os.environ["WANT_DETAIL"]}], rows
PY
    }; then
    echo "pending custom-saved-de failed (rc=$doc_rc/$js_rc): out=[$doc_out] json=[$doc_js]"
    return 1
  fi

  # 2f. Saved --no-keyring, no-flags built-in, and custom keyring=kwallet (lacking no_packages=1) match saved_install_args in --doctor [--json].
  local dip_case="" dip_choices=""
  for dip_case in "no-keyring" "no-flags" "custom-kwallet"; do
    case "$dip_case" in
      no-keyring)
        dip_choices=$'de=xfce\nno_packages=1\nno_keyring=1\n'
        want_detail="an install for de=i3 did not finish — re-run: $CMD_INSTALL --de i3, or keep de=xfce: $CMD_INSTALL --de xfce --no-packages --no-keyring"
        ;;
      no-flags)
        dip_choices=$'de=xfce\n'
        want_detail="an install for de=i3 did not finish — re-run: $CMD_INSTALL --de i3, or keep de=xfce: $CMD_INSTALL --de xfce"
        ;;
      custom-kwallet)
        dip_choices=$'de=sway\nkeyring=kwallet\n'
        want_detail="an install for de=i3 did not finish — re-run: $CMD_INSTALL --de i3, or keep de=sway: $CMD_INSTALL --de sway --no-packages --keyring kwallet"
        ;;
    esac
    printf '%s' "$dip_choices" >"$state/lightxdm/install-choices"
    doc_rc=0 js_rc=0
    doc_out="$(run_dip --doctor 2>&1)" || doc_rc=$?
    doc_js="$(run_dip --doctor --json 2>"$err_file")" || js_rc=$?
    if [[ $doc_rc -ne 1 || $js_rc -ne 1 || -s "$err_file" || -e "$sudo_log" ||
      "$doc_out" != *"Install state: FAIL ($want_detail)"* ]] ||
      { command -v python3 >/dev/null 2>&1 && ! JSON_OUT="$doc_js" WANT_DETAIL="$want_detail" PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
d = json.loads(os.environ["JSON_OUT"])
assert d["status"] == "fail" and d["healthy"] is False, d
rows = [c for c in d["checks"] if c["name"] == "Install state"]
assert rows == [{"name": "Install state", "status": "fail", "detail": os.environ["WANT_DETAIL"]}], rows
PY
      }; then
      echo "pending $dip_case failed (rc=$doc_rc/$js_rc): out=[$doc_out] json=[$doc_js]"
      return 1
    fi
  done
  printf 'de=xfce\nno_packages=1\n' >"$state/lightxdm/install-choices"

  # 3. Healthy xfce install with update=1 pending marker reports Install state FAIL naming the update command.
  printf 'de=xfce\nupdate=1\nstarted=1700000003\n' >"$pending"
  want_detail="$update_cmd did not finish — re-run it"
  doc_rc=0 js_rc=0
  doc_out="$(run_dip --doctor 2>&1)" || doc_rc=$?
  doc_js="$(run_dip --doctor --json 2>"$err_file")" || js_rc=$?
  if [[ $doc_rc -ne 1 || $js_rc -ne 1 || -s "$err_file" || -e "$sudo_log" ||
    "$doc_out" != *"Install choices: ok (de=xfce, --no-packages)"* ||
    "$doc_out" != *"Install state: FAIL ($want_detail)"* ]] ||
    { command -v python3 >/dev/null 2>&1 && ! JSON_OUT="$doc_js" WANT_DETAIL="$want_detail" PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
d = json.loads(os.environ["JSON_OUT"])
assert d["status"] == "fail" and d["healthy"] is False, d
rows = [c for c in d["checks"] if c["name"] == "Install state"]
assert rows == [{"name": "Install state", "status": "fail", "detail": os.environ["WANT_DETAIL"]}], rows
PY
    }; then
    echo "pending update=1 failed (rc=$doc_rc/$js_rc): out=[$doc_out] json=[$doc_js]"
    return 1
  fi

  # 4. Symlinked pending marker is ignored and clearing the marker restores Doctor: PASS.
  printf 'de=i3\nupdate=0\nstarted=1700000004\n' >"$root/outside_pending"
  rm -f -- "$pending"
  ln -s "$root/outside_pending" "$pending"
  doc_rc=0
  doc_out="$(run_dip --doctor 2>&1)" || doc_rc=$?
  if [[ $doc_rc -ne 0 || "$doc_out" == *"Install state:"* || "$doc_out" != *"Doctor: PASS"* ]]; then
    echo "symlinked pending marker not ignored (rc=$doc_rc): out=[$doc_out]"
    return 1
  fi
)
if doc_pending_out="$(doctor_install_pending_case 2>&1)"; then
  pass "install.sh --doctor reports unfinished install and --update markers in prose and --json (naming the saved desktop when different) and ignores symlinks"
else
  fail "install.sh --doctor install-pending: $doc_pending_out"
fi
rm -rf "$TMP_DIR/doctor_install_pending"

# --recover and --fix note an unfinished install (install-pending with update=0) for another desktop
# when no --de is given, without refusing, changing exit code, or altering the marker, and stay
# byte-identical with no marker, an update=1 marker, a same-desktop marker, a symlink, or explicit --de.
repair_install_pending_case() (
  local root="$TMP_DIR/repair_install_pending"
  local home="$root/home" state="$root/state" etc="$root/etc" bin="$root/bin"
  local sudo_log="$root/sudo.log" owner_file="$etc/lightxdm/owner-uid"
  local choices="$state/lightxdm/install-choices" pending="$state/lightxdm/install-pending"
  local rc=0 out="" want_rec="" want_fix="" pending_before="" xinit_before=""
  local base_rec_dry="" base_fix_dry="" base_fix_healthy_dry="" base_rec_de_dry="" base_fix_de_dry=""
  local base_rec_live="" base_fix_de_live="" unchanged_case=""
  mkdir -p "$home/.config/lightxdm" "$home/.config/autostart" "$state/lightxdm" "$etc/pam.d" "$etc/lightxdm" "$root/getty.d" "$root/dm" "$bin"
  chmod 755 "$etc/lightxdm"
  ln -sf "$STUB_BIN/stat" "$bin/stat"
  cat >"$bin/sudo" <<EOF
#!/usr/bin/env bash
echo "sudo \$*" >>"$sudo_log"
exit 99
EOF
  cat >"$bin/id" <<'EOF'
#!/usr/bin/env bash
case "${1:-}" in
  -u) echo 1000 ;;
  -un) echo testuser ;;
  *) echo 1000 ;;
esac
EOF
  cat >"$bin/getent" <<'EOF'
#!/usr/bin/env bash
printf '%s:x:1000:1000::%s:/bin/bash\n' "${2:-testuser}" "$HOME"
EOF
  cat >"$bin/systemctl" <<'EOF'
#!/usr/bin/env bash
case "${1:-}" in
  is-enabled)
    [[ "${2:-}" == getty@tty1.service ]] && { echo enabled; exit 0; }
    echo disabled
    exit 1
    ;;
  list-unit-files) ;;
esac
EOF
  printf '#!/usr/bin/env bash\nexit 0\n' >"$bin/startx"
  printf '#!/usr/bin/env bash\nexit 0\n' >"$bin/startxfce4"
  printf '#!/usr/bin/env bash\nexit 0\n' >"$bin/i3"
  printf '#!/usr/bin/env bash\nexit 0\n' >"$bin/sway"
  chmod +x "$bin"/{sudo,id,getent,systemctl,startx,startxfce4,i3,sway}
  cat >"$etc/pam.d/login" <<'EOF'
#%PAM-1.0
auth       include      system-local-login
session    include      system-local-login
EOF
  printf '%s\n' "$((EUID + 2000))" >"$owner_file"
  chmod 644 "$owner_file"

  reset_rip_home() {
    local broken="${1:-0}"
    rm -rf "$home"
    mkdir -p "$home/.config/lightxdm" "$home/.config/autostart"
    printf 'de=xfce\nno_packages=1\nno_keyring=1\n' >"$choices"
    cp "$REPO_ROOT/dotfiles/.bash_profile" "$home/.bash_profile"
    cp "$REPO_ROOT/dotfiles/.xinitrc-xfce" "$home/.xinitrc"
    cp "$REPO_ROOT/dotfiles/.gpg-agent-gnome" "$home/.gpg-agent-gnome"
    cp "$REPO_ROOT/dotfiles/lightxdm-gpg-agent-tty.desktop" "$home/.config/autostart/lightxdm-gpg-agent-tty.desktop"
    chmod 755 "$home/.xinitrc"
    chmod 744 "$home/.gpg-agent-gnome"
    if [[ $broken -eq 1 ]]; then
      printf '#!/usr/bin/env bash\nif broken; then\n' >"$home/.xinitrc"
      : >"$home/.config/lightxdm/no-autostart"
    fi
  }

  count_note_lines() {
    local text="$1" line n=0
    while IFS= read -r line; do
      [[ "$line" == "=> Note: an install for de="* ]] && n=$((n + 1))
    done <<<"$text"
    printf '%s\n' "$n"
  }

  run_rip() {
    rm -f -- "$sudo_log"
    rc=0
    out="$(
      env -u SHELLOPTS -u SUDO_USER -u SUDO_UID -u DISPLAY -u WAYLAND_DISPLAY \
        -u XDG_CONFIG_HOME -u XDG_DATA_HOME -u ZDOTDIR -u GNUPGHOME -u XDG_RUNTIME_DIR \
        -u XAUTHORITY -u XAUTHORITY_FILE \
        HOME="$home" XDG_STATE_HOME="$state" USER=testuser PATH="$bin:/usr/bin:/bin" \
        MACHINE_OWNER_FILE="$owner_file" \
        LOGIN_FILE="$etc/pam.d/login" \
        PAM_KEYRING_STATE="$etc/lightxdm/pam-keyring" \
        PAM_LOGIN_BASE_STATE="$etc/lightxdm/pam-login-base" \
        GNOME_SESSION_TYPE_DEST="$etc/lightxdm/gnome-session-type.conf" \
        DM_STATE_FILE="$etc/lightxdm/disabled-display-managers" \
        DISPLAY_MANAGER_LINK="$root/dm/display-manager.service" \
        AUTOLOGIN_DROPIN_DIR="$root/getty.d" \
        bash "$REPO_ROOT/install.sh" "$@" 2>&1
    )" || rc=$?
  }

  # 1. Baselines with saved de=xfce and no install-pending marker.
  reset_rip_home 0
  run_rip --fix --dry-run
  if [[ $rc -ne 0 || -e "$sudo_log" || "$out" != *"Nothing to fix for de=xfce"* || "$(count_note_lines "$out")" -ne 0 ]]; then
    echo "baseline healthy --fix --dry-run failed (rc=$rc): out=[$out]"
    return 1
  fi
  base_fix_healthy_dry="$out"

  reset_rip_home 1
  run_rip --recover --dry-run
  if [[ $rc -ne 0 || -e "$sudo_log" || "$out" != *"Recovering lightXDM home session for de=xfce"* || "$(count_note_lines "$out")" -ne 0 ]]; then
    echo "baseline --recover --dry-run failed (rc=$rc): out=[$out]"
    return 1
  fi
  base_rec_dry="$out"

  run_rip --fix --dry-run
  if [[ $rc -ne 0 || -e "$sudo_log" || "$out" != *"Recovering lightXDM home session for de=xfce"* || "$(count_note_lines "$out")" -ne 0 ]]; then
    echo "baseline --fix --dry-run failed (rc=$rc): out=[$out]"
    return 1
  fi
  base_fix_dry="$out"

  run_rip --recover --dry-run --de xfce
  if [[ $rc -ne 0 || -e "$sudo_log" || "$(count_note_lines "$out")" -ne 0 ]]; then
    echo "baseline --recover --dry-run --de xfce failed (rc=$rc): out=[$out]"
    return 1
  fi
  base_rec_de_dry="$out"

  run_rip --fix --dry-run --de xfce
  if [[ $rc -ne 0 || -e "$sudo_log" || "$(count_note_lines "$out")" -ne 0 ]]; then
    echo "baseline --fix --dry-run --de xfce failed (rc=$rc): out=[$out]"
    return 1
  fi
  base_fix_de_dry="$out"

  # 2. Built-in pending de=i3 (update=0) vs saved de=xfce: --recover --dry-run and --fix --dry-run print
  #    the note once (including when --fix delegates to run_recover) and otherwise match baseline.
  printf 'de=i3\nupdate=0\nstarted=1700000000\n' >"$pending"
  pending_before="$(<"$pending")"
  xinit_before="$(sha256sum <"$home/.xinitrc")"
  want_rec="=> Note: an install for de=i3 did not finish; --recover restores the saved de=xfce. To finish the switch instead: $CMD_INSTALL --de i3"
  want_fix="=> Note: an install for de=i3 did not finish; --fix restores the saved de=xfce. To finish the switch instead: $CMD_INSTALL --de i3"

  run_rip --recover --dry-run
  if [[ $rc -ne 0 || -e "$sudo_log" || ! -f "$pending" || "$(<"$pending")" != "$pending_before" ||
    "$(sha256sum <"$home/.xinitrc")" != "$xinit_before" ||
    "$(count_note_lines "$out")" -ne 1 || "$out" != "$want_rec"$'\n'"$base_rec_dry" ]]; then
    echo "builtin pending --recover --dry-run failed (rc=$rc): out=[$out]"
    return 1
  fi

  run_rip --fix --dry-run
  if [[ $rc -ne 0 || -e "$sudo_log" || ! -f "$pending" || "$(<"$pending")" != "$pending_before" ||
    "$(sha256sum <"$home/.xinitrc")" != "$xinit_before" ||
    "$(count_note_lines "$out")" -ne 1 || "$out" != "$want_fix"$'\n'"$base_fix_dry" ]]; then
    echo "builtin pending --fix --dry-run failed (rc=$rc): out=[$out]"
    return 1
  fi

  # Explicit --de stays byte-identical (no note) for both saved and pending ids.
  run_rip --recover --dry-run --de xfce
  if [[ $rc -ne 0 || -e "$sudo_log" || ! -f "$pending" || "$(<"$pending")" != "$pending_before" ||
    "$out" != "$base_rec_de_dry" ]]; then
    echo "explicit --de xfce --recover --dry-run drifted (rc=$rc): out=[$out]"
    return 1
  fi
  run_rip --fix --dry-run --de xfce
  if [[ $rc -ne 0 || -e "$sudo_log" || ! -f "$pending" || "$(<"$pending")" != "$pending_before" ||
    "$out" != "$base_fix_de_dry" ]]; then
    echo "explicit --de xfce --fix --dry-run drifted (rc=$rc): out=[$out]"
    return 1
  fi
  run_rip --recover --dry-run --de i3
  if [[ $rc -ne 0 || -e "$sudo_log" || "$(count_note_lines "$out")" -ne 0 ]]; then
    echo "explicit --de i3 --recover --dry-run printed note (rc=$rc): out=[$out]"
    return 1
  fi
  run_rip --fix --dry-run --de i3
  if [[ $rc -ne 0 || -e "$sudo_log" || "$(count_note_lines "$out")" -ne 0 ]]; then
    echo "explicit --de i3 --fix --dry-run printed note (rc=$rc): out=[$out]"
    return 1
  fi

  reset_rip_home 0
  run_rip --fix --dry-run
  if [[ $rc -ne 0 || -e "$sudo_log" || ! -f "$pending" || "$(<"$pending")" != "$pending_before" ||
    "$(count_note_lines "$out")" -ne 1 || "$out" != "$want_fix"$'\n'"$base_fix_healthy_dry" ]]; then
    echo "builtin pending healthy --fix --dry-run failed (rc=$rc): out=[$out]"
    return 1
  fi

  # 3. Custom pending de=sway (update=0) vs saved de=xfce adds --no-packages via install_de_command.
  reset_rip_home 1
  printf 'de=sway\nupdate=0\nstarted=1700000001\n' >"$pending"
  pending_before="$(<"$pending")"
  want_rec="=> Note: an install for de=sway did not finish; --recover restores the saved de=xfce. To finish the switch instead: $CMD_INSTALL --no-packages --de sway"
  want_fix="=> Note: an install for de=sway did not finish; --fix restores the saved de=xfce. To finish the switch instead: $CMD_INSTALL --no-packages --de sway"

  run_rip --recover --dry-run
  if [[ $rc -ne 0 || -e "$sudo_log" || ! -f "$pending" || "$(<"$pending")" != "$pending_before" ||
    "$(count_note_lines "$out")" -ne 1 || "$out" != "$want_rec"$'\n'"$base_rec_dry" ]]; then
    echo "custom pending --recover --dry-run failed (rc=$rc): out=[$out]"
    return 1
  fi

  run_rip --fix --dry-run
  if [[ $rc -ne 0 || -e "$sudo_log" || ! -f "$pending" || "$(<"$pending")" != "$pending_before" ||
    "$(count_note_lines "$out")" -ne 1 || "$out" != "$want_fix"$'\n'"$base_fix_dry" ]]; then
    echo "custom pending --fix --dry-run failed (rc=$rc): out=[$out]"
    return 1
  fi

  # 4. update=1, same-desktop, symlinked, and malformed markers stay byte-identical to baseline.
  for unchanged_case in update1 same_de symlink corrupt; do
    rm -f -- "$pending"
    case "$unchanged_case" in
      update1) printf 'de=i3\nupdate=1\nstarted=1700000002\n' >"$pending" ;;
      same_de) printf 'de=xfce\nupdate=0\nstarted=1700000003\n' >"$pending" ;;
      symlink)
        printf 'de=i3\nupdate=0\nstarted=1700000004\n' >"$root/outside_pending"
        ln -s "$root/outside_pending" "$pending"
        ;;
      corrupt) printf 'de=i3\nstarted=1700000005\n' >"$pending" ;;
    esac
    run_rip --recover --dry-run
    if [[ $rc -ne 0 || -e "$sudo_log" || "$out" != "$base_rec_dry" ]]; then
      echo "unchanged-$unchanged_case --recover --dry-run drifted (rc=$rc): out=[$out] want=[$base_rec_dry]"
      return 1
    fi
    run_rip --fix --dry-run
    if [[ $rc -ne 0 || -e "$sudo_log" || "$out" != "$base_fix_dry" ]]; then
      echo "unchanged-$unchanged_case --fix --dry-run drifted (rc=$rc): out=[$out] want=[$base_fix_dry]"
      return 1
    fi
  done

  # 5. Live --recover and --fix (non-root) print the note once, restore saved dotfiles, keep exit code and marker.
  if [[ $EUID -ne 0 ]]; then
    rm -f -- "$pending"
    reset_rip_home 1
    run_rip --recover
    if [[ $rc -ne 0 || -e "$sudo_log" || "$(count_note_lines "$out")" -ne 0 || -e "$home/.config/lightxdm/no-autostart" ]] ||
      ! cmp -s "$home/.xinitrc" "$REPO_ROOT/dotfiles/.xinitrc-xfce"; then
      echo "baseline live --recover failed (rc=$rc): out=[$out]"
      return 1
    fi
    base_rec_live="$out"

    reset_rip_home 1
    run_rip --fix
    if [[ $rc -ne 0 || -e "$sudo_log" || "$(count_note_lines "$out")" -ne 0 ||
      "$out" != *"Doctor: PASS"* || -e "$home/.config/lightxdm/no-autostart" ]] ||
      ! cmp -s "$home/.xinitrc" "$REPO_ROOT/dotfiles/.xinitrc-xfce"; then
      echo "baseline live --fix failed (rc=$rc): out=[$out]"
      return 1
    fi

    printf 'de=i3\nupdate=0\nstarted=1700000006\n' >"$pending"
    pending_before="$(<"$pending")"
    want_rec="=> Note: an install for de=i3 did not finish; --recover restores the saved de=xfce. To finish the switch instead: $CMD_INSTALL --de i3"
    want_fix="=> Note: an install for de=i3 did not finish; --fix restores the saved de=xfce. To finish the switch instead: $CMD_INSTALL --de i3"

    reset_rip_home 1
    run_rip --recover
    if [[ $rc -ne 0 || -e "$sudo_log" || ! -f "$pending" || "$(<"$pending")" != "$pending_before" ||
      "$(count_note_lines "$out")" -ne 1 || "$out" != "$want_rec"$'\n'"$base_rec_live" ||
      -e "$home/.config/lightxdm/no-autostart" ]] ||
      ! cmp -s "$home/.xinitrc" "$REPO_ROOT/dotfiles/.xinitrc-xfce"; then
      echo "pending live --recover failed (rc=$rc): out=[$out]"
      return 1
    fi

    reset_rip_home 1
    run_rip --fix --de xfce
    if [[ $rc -ne 1 || -e "$sudo_log" || ! -f "$pending" || "$(<"$pending")" != "$pending_before" ||
      "$(count_note_lines "$out")" -ne 0 ||
      "$out" != *"Install state: FAIL (an install for de=i3 did not finish"* ||
      -e "$home/.config/lightxdm/no-autostart" ]] ||
      ! cmp -s "$home/.xinitrc" "$REPO_ROOT/dotfiles/.xinitrc-xfce"; then
      echo "pending live --fix --de xfce failed (rc=$rc): out=[$out]"
      return 1
    fi
    base_fix_de_live="$out"

    reset_rip_home 1
    run_rip --fix
    if [[ $rc -ne 1 || -e "$sudo_log" || ! -f "$pending" || "$(<"$pending")" != "$pending_before" ||
      "$(count_note_lines "$out")" -ne 1 || "$out" != "$want_fix"$'\n'"$base_fix_de_live" ||
      -e "$home/.config/lightxdm/no-autostart" ]] ||
      ! cmp -s "$home/.xinitrc" "$REPO_ROOT/dotfiles/.xinitrc-xfce"; then
      echo "pending live --fix failed (rc=$rc): out=[$out]"
      return 1
    fi

    # Live --recover with update=1 stays byte-identical to baseline live --recover.
    printf 'de=i3\nupdate=1\nstarted=1700000007\n' >"$pending"
    reset_rip_home 1
    run_rip --recover
    if [[ $rc -ne 0 || -e "$sudo_log" || "$out" != "$base_rec_live" ]]; then
      echo "update=1 live --recover drifted (rc=$rc): out=[$out]"
      return 1
    fi
  fi
)
if rep_pending_out="$(repair_install_pending_case 2>&1)"; then
  pass "install.sh --recover and --fix note an unfinished install for another desktop once without changing behavior or marker, and stay byte-identical otherwise"
else
  fail "install.sh --recover/--fix install-pending: $rep_pending_out"
fi
rm -rf "$TMP_DIR/repair_install_pending"

# ---------------------------------------------------------------------------
# --doctor Auto-start pause and recent-attempts advice name --session-log
# whenever session_log_source finds a log source (journal capture, X11, or
# GNOME/Plasma/uwsm user journal), propagate install_cmd and home_wait, keep
# kind=none Wayland rows byte-identical, and preserve --json details and exit
# codes.
# ---------------------------------------------------------------------------
doctor_pause_session_log_hint_case() (
  local root="$TMP_DIR/doctor_pause_session_log_hint"
  local home="$root/home" etc="$root/etc" bin="$root/bin" sysroot="$root/sysroot"
  local sudo_log="$root/sudo.log" jctl_log="$root/journalctl.log" err_file="$root/json.err"
  local empty_cmdline="$root/empty_cmdline"
  local caller_uid="$((EUID == 0 ? 1000 : EUID))"
  local home_mode="" now_ts=""
  local doc_out="" doc_js="" doc_rc=0 js_rc=0 sl_out="" sl_rc=0
  # shellcheck disable=SC2088 # literal home-relative display path in expected doctor output
  local want_detail="" pause_head='~/.config/lightxdm/no-autostart disables TTY1 auto-start'
  local resume_tail="" resume_tail_wait="" wait_clause=" once the Home directory check passes"
  local log_alt=" (or read it: $CMD_INSTALL --session-log)"
  local log_alt_wait=" (or read it: $CMD_INSTALL --session-log$wait_clause)"
  local user_hint='check journalctl --user -b (-b -1 after a reboot); '
  local custom_xdg="$root/custom_xdg_data"
  local psl_xdg_data="" psl_trusted_root=""

  resume_tail=", then resume: rm ~/.config/lightxdm/no-autostart (or: $CMD_INSTALL --resume-autostart, which checks the launcher first)"
  resume_tail_wait=", then resume: rm ~/.config/lightxdm/no-autostart (or: $CMD_INSTALL --resume-autostart$wait_clause, which checks the launcher first)"

  rm -rf -- "$root"
  mkdir -p "$bin" "$sysroot/usr/bin" "$sysroot/usr/lib" "$sysroot/usr/lib/security"
  : >"$empty_cmdline"
  : >"$sysroot/usr/lib/security/pam_gnome_keyring.so"
  printf '#!/usr/bin/env bash\nexit 0\n' >"$sysroot/usr/bin/gnome-session"
  printf '#!/usr/bin/env bash\nexit 0\n' >"$sysroot/usr/bin/startplasma-wayland"
  printf '#!/usr/bin/env bash\nexit 0\n' >"$sysroot/usr/bin/sway"
  printf '#!/usr/bin/env bash\nexit 0\n' >"$sysroot/usr/bin/uwsm"
  printf '#!/usr/bin/env bash\nexit 0\n' >"$sysroot/usr/lib/plasma-dbus-run-session-if-needed"
  chmod +x "$sysroot/usr/bin/"{gnome-session,startplasma-wayland,sway,uwsm} "$sysroot/usr/lib/plasma-dbus-run-session-if-needed"

  ln -sf "$STUB_BIN/stat" "$bin/stat"
  cat >"$bin/id" <<'EOF'
#!/usr/bin/env bash
case "${1:-}" in
  -un) printf 'testuser\n' ;;
  -nG) printf 'testuser wheel\n' ;;
  *) printf '%s\n' "${PSL_UID:-1000}" ;;
esac
EOF
  cat >"$bin/getent" <<'EOF'
#!/usr/bin/env bash
if [[ "${1:-}" == passwd ]]; then
  printf '%s:x:%s:%s::%s:/bin/bash\n' "${2:-testuser}" "${PSL_UID:-1000}" "${PSL_UID:-1000}" "${HOME:-/tmp}"
  exit 0
fi
exit 2
EOF
  cat >"$bin/sudo" <<'EOF'
#!/usr/bin/env bash
printf 'sudo %s\n' "$*" >>"${PSL_SUDO_LOG:?}"
exit 1
EOF
  cat >"$bin/systemctl" <<'EOF'
#!/usr/bin/env bash
case "${1:-}:${2:-}" in
  is-enabled:getty@tty1.service) printf 'enabled\n' ;;
  is-enabled:*) printf 'disabled\n'; exit 1 ;;
  list-unit-files:) printf 'getty@tty1.service enabled\n' ;;
esac
EOF
  cat >"$bin/journalctl" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"${PSL_JCTL_LOG:?}"
printf 'STUB_JOURNAL: %s\n' "$*"
EOF
  printf '#!/usr/bin/env bash\nexit 0\n' >"$bin/startx"
  printf '#!/usr/bin/env bash\nexit 0\n' >"$bin/startxfce4"
  printf '#!/usr/bin/env bash\nexit 0\n' >"$bin/sway"
  printf '#!/usr/bin/env bash\nexit 0\n' >"$bin/uwsm"
  printf '#!/usr/bin/env bash\nexit 0\n' >"$bin/pinentry-gnome3"
  cat >"$bin/locale" <<'EOF'
#!/usr/bin/env bash
[[ "${1:-}" == "-a" ]] && printf 'C\nC.utf8\nPOSIX\n'
EOF
  cat >"$bin/homectl" <<'EOF'
#!/usr/bin/env bash
exit 1
EOF
  chmod +x "$bin/"{id,getent,sudo,systemctl,journalctl,startx,startxfce4,sway,uwsm,pinentry-gnome3,locale,homectl}

  setup_psl_fixture() {
    local kind="$1"
    rm -rf -- "$home" "$etc"
    mkdir -p "$home/.config/lightxdm" "$home/.local/state/lightxdm" \
      "$etc/pam.d" "$etc/lightxdm" "$etc/systemd/system" "$etc/getty@tty1.service.d"
    chmod 755 "$etc/lightxdm"
    printf '%s\n' "$caller_uid" >"$etc/lightxdm/owner-uid"
    chmod 644 "$etc/lightxdm/owner-uid"
    cp "$REPO_ROOT/dotfiles/.bash_profile" "$home/.bash_profile"
    cat >"$etc/pam.d/login" <<'EOF'
#%PAM-1.0
auth       include      system-local-login
session    include      system-local-login
EOF
    case "$kind" in
      gnome)
        printf 'de=gnome\nno_packages=1\n' >"$home/.local/state/lightxdm/install-choices"
        cp "$REPO_ROOT/dotfiles/.wayland-session-gnome" "$home/.wayland-session"
        chmod 755 "$home/.wayland-session"
        install -m744 "$REPO_ROOT/dotfiles/.gpg-agent-gnome" "$home/.gpg-agent-gnome"
        install -Dm644 "$REPO_ROOT/dotfiles/lightxdm-gpg-agent-tty.desktop" "$home/.config/autostart/lightxdm-gpg-agent-tty.desktop"
        printf 'gnome\n' >"$etc/lightxdm/pam-keyring"
        cp "$REPO_ROOT/pam/gnome-session-type.conf" "$etc/lightxdm/gnome-session-type.conf"
        cat >"$etc/pam.d/login" <<EOF
#%PAM-1.0
auth       include      system-local-login
auth       optional   pam_gnome_keyring.so
# lightXDM: GNOME on TTY1 needs a wayland session type (uninstall.sh removes this)
session    [success=2 default=ignore] pam_succeed_if.so quiet tty notin tty1:/dev/tty1
session    [success=1 default=ignore] pam_succeed_if.so quiet user != testuser
session    optional   pam_env.so readenv=0 user_readenv=0 conffile=$etc/lightxdm/gnome-session-type.conf
session    include      system-local-login
session    optional   pam_gnome_keyring.so auto_start
EOF
        sha256sum <"$etc/pam.d/login" | awk '{print $1}' >"$etc/lightxdm/pam-login-base"
        cat >"$etc/pam.d/login.lightxdm.bak" <<'EOF'
#%PAM-1.0
auth       include      system-local-login
session    include      system-local-login
EOF
        ;;
      plasma)
        printf 'de=plasma\nno_packages=1\nno_keyring=1\n' >"$home/.local/state/lightxdm/install-choices"
        cp "$REPO_ROOT/dotfiles/.wayland-session-plasma" "$home/.wayland-session"
        chmod 755 "$home/.wayland-session"
        install -m744 "$REPO_ROOT/dotfiles/.gpg-agent-gnome" "$home/.gpg-agent-kwallet"
        install -Dm644 "$REPO_ROOT/dotfiles/lightxdm-gpg-agent-tty.desktop" "$home/.config/autostart/lightxdm-gpg-agent-tty.desktop"
        ;;
      uwsm)
        printf 'de=uwsm-sway\nno_packages=1\nno_keyring=1\n' >"$home/.local/state/lightxdm/install-choices"
        printf '#!/bin/bash\nexec uwsm start default\n' >"$home/.config/lightxdm/.wayland-session-uwsm-sway"
        cp "$home/.config/lightxdm/.wayland-session-uwsm-sway" "$home/.wayland-session"
        chmod 755 "$home/.wayland-session"
        install -m744 "$REPO_ROOT/dotfiles/.gpg-agent-gnome" "$home/.gpg-agent-gnome"
        install -Dm644 "$REPO_ROOT/dotfiles/lightxdm-gpg-agent-tty.desktop" "$home/.config/autostart/lightxdm-gpg-agent-tty.desktop"
        ;;
      xfce)
        printf 'de=xfce\nno_packages=1\nno_keyring=1\n' >"$home/.local/state/lightxdm/install-choices"
        cp "$REPO_ROOT/dotfiles/.xinitrc-xfce" "$home/.xinitrc"
        chmod 755 "$home/.xinitrc"
        install -m744 "$REPO_ROOT/dotfiles/.gpg-agent-gnome" "$home/.gpg-agent-gnome"
        install -Dm644 "$REPO_ROOT/dotfiles/lightxdm-gpg-agent-tty.desktop" "$home/.config/autostart/lightxdm-gpg-agent-tty.desktop"
        ;;
      sway)
        printf 'de=sway\nno_packages=1\nno_keyring=1\n' >"$home/.local/state/lightxdm/install-choices"
        printf '#!/bin/bash\nexec sway\n' >"$home/.config/lightxdm/.wayland-session-sway"
        cp "$home/.config/lightxdm/.wayland-session-sway" "$home/.wayland-session"
        chmod 755 "$home/.wayland-session"
        install -m744 "$REPO_ROOT/dotfiles/.gpg-agent-gnome" "$home/.gpg-agent-gnome"
        install -Dm644 "$REPO_ROOT/dotfiles/lightxdm-gpg-agent-tty.desktop" "$home/.config/autostart/lightxdm-gpg-agent-tty.desktop"
        ;;
      uwsm-app)
        printf 'de=uwsm-app\nno_packages=1\nno_keyring=1\n' >"$home/.local/state/lightxdm/install-choices"
        printf '#!/bin/bash\nexec uwsm app -- sway\n' >"$home/.config/lightxdm/.wayland-session-uwsm-app"
        cp "$home/.config/lightxdm/.wayland-session-uwsm-app" "$home/.wayland-session"
        chmod 755 "$home/.wayland-session"
        install -m744 "$REPO_ROOT/dotfiles/.gpg-agent-gnome" "$home/.gpg-agent-gnome"
        install -Dm644 "$REPO_ROOT/dotfiles/lightxdm-gpg-agent-tty.desktop" "$home/.config/autostart/lightxdm-gpg-agent-tty.desktop"
        ;;
    esac
  }

  run_psl() {
    local -a extra_env=(-u XDG_DATA_HOME -u LIGHTXDM_TRUSTED_ROOT)
    [[ -z "$psl_xdg_data" ]] || extra_env+=(XDG_DATA_HOME="$psl_xdg_data")
    [[ -z "$psl_trusted_root" ]] || extra_env+=(LIGHTXDM_TRUSTED_ROOT="$psl_trusted_root")
    env -u SUDO_USER -u SUDO_UID -u DISPLAY -u WAYLAND_DISPLAY \
      -u XDG_STATE_HOME -u XDG_CONFIG_HOME -u ZDOTDIR -u GNUPGHOME -u XDG_RUNTIME_DIR \
      "${extra_env[@]}" \
      HOME="$home" \
      USER="testuser" \
      PSL_UID="$caller_uid" \
      PSL_SUDO_LOG="$sudo_log" \
      PSL_JCTL_LOG="$jctl_log" \
      KERNEL_CMDLINE_FILE="$empty_cmdline" \
      PINENTRY_GNOME_BIN="$bin/pinentry-gnome3" \
      SESSION_ROOT="$sysroot" \
      MACHINE_OWNER_FILE="$etc/lightxdm/owner-uid" \
      LOGIN_FILE="$etc/pam.d/login" \
      PAM_KEYRING_STATE="$etc/lightxdm/pam-keyring" \
      PAM_LOGIN_BASE_STATE="$etc/lightxdm/pam-login-base" \
      GNOME_SESSION_TYPE_DEST="$etc/lightxdm/gnome-session-type.conf" \
      DM_STATE_FILE="$etc/lightxdm/missing-dm-state" \
      DISPLAY_MANAGER_LINK="$etc/systemd/system/display-manager.service" \
      AUTOLOGIN_DROPIN_DIR="$etc/getty@tty1.service.d" \
      PATH="$bin:/usr/bin:/bin" \
      bash "$REPO_ROOT/install.sh" "$@"
  }

  assert_psl_row() {
    local label="$1" row_name="$2" want_status="$3" want_rc="$4" want_detail="$5"
    local text_tag="FAIL"
    [[ "$want_status" != warn ]] || text_tag="WARN"
    : >"$sudo_log"
    doc_rc=0 js_rc=0
    doc_out="$(run_psl --doctor 2>&1)" || doc_rc=$?
    doc_js="$(run_psl --doctor --json 2>"$err_file")" || js_rc=$?
    if [[ $doc_rc -ne $want_rc || $js_rc -ne $want_rc || -s "$err_file" || -s "$sudo_log" ||
      "$doc_out" != *$'\n'"$row_name: $text_tag ($want_detail)"$'\n'* ]] ||
      ! JSON_OUT="$doc_js" ROW_NAME="$row_name" WANT_STATUS="$want_status" WANT_RC="$want_rc" WANT_DETAIL="$want_detail" \
        PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
d = json.loads(os.environ["JSON_OUT"])
row_name = os.environ["ROW_NAME"]
want_status = os.environ["WANT_STATUS"]
want_rc = int(os.environ["WANT_RC"])
want_detail = os.environ["WANT_DETAIL"]
rows = [c for c in d["checks"] if c["name"] == row_name]
assert rows == [{"name": row_name, "status": want_status, "detail": want_detail}], rows
if want_rc == 0:
    assert d["healthy"] is True and d["issues"] == 0 and d["warnings"] == 1, d
else:
    assert d["healthy"] is False and d["issues"] >= 1, d
PY
    then
      echo "$label failed (rc=$doc_rc/$js_rc, want=$want_rc): out=[$doc_out] json=[$doc_js] err=[$(cat "$err_file" 2>/dev/null || true)]"
      return 1
    fi
  }

  # 1. Paused rows: user-journal (GNOME, Plasma, uwsm), journal capture, X11 (default and custom XDG_DATA_HOME),
  #    and Wayland kind=none (sway and uwsm app, byte-identical without --session-log).
  for kind in gnome plasma uwsm; do
    setup_psl_fixture "$kind"
    : >"$home/.config/lightxdm/no-autostart"
    want_detail="$pause_head — ${user_hint}session journal capture is off (enable for next start: $CMD_INSTALL --session-journal on)${log_alt}${resume_tail}"
    assert_psl_row "paused-$kind" "Auto-start pause" "fail" 1 "$want_detail" || return 1
  done

  setup_psl_fixture gnome
  : >"$home/.config/lightxdm/no-autostart"
  : >"$home/.config/lightxdm/session-journal"
  want_detail="$pause_head — ${user_hint}check logs: journalctl -b -t lightxdm${log_alt}${resume_tail}"
  assert_psl_row "paused-gnome-journal" "Auto-start pause" "fail" 1 "$want_detail" || return 1

  for kind in xfce sway; do
    setup_psl_fixture "$kind"
    : >"$home/.config/lightxdm/no-autostart"
    : >"$home/.config/lightxdm/session-journal"
    want_detail="$pause_head — check logs: journalctl -b -t lightxdm${log_alt}${resume_tail}"
    assert_psl_row "paused-$kind-journal" "Auto-start pause" "fail" 1 "$want_detail" || return 1
  done

  setup_psl_fixture xfce
  : >"$home/.config/lightxdm/no-autostart"
  want_detail="$pause_head — check ~/.local/share/xorg/Xorg.0.log${log_alt} (or enable journal capture for next start: $CMD_INSTALL --session-journal on)${resume_tail}"
  assert_psl_row "paused-x11" "Auto-start pause" "fail" 1 "$want_detail" || return 1

  psl_xdg_data="$custom_xdg"
  want_detail="$pause_head — check $custom_xdg/xorg/Xorg.0.log${log_alt} (or enable journal capture for next start: $CMD_INSTALL --session-journal on)${resume_tail}"
  assert_psl_row "paused-x11-custom-xdg" "Auto-start pause" "fail" 1 "$want_detail" || return 1
  psl_xdg_data=""

  for kind in sway uwsm-app; do
    setup_psl_fixture "$kind"
    : >"$home/.config/lightxdm/no-autostart"
    want_detail="$pause_head — session journal capture is off (enable for next start: $CMD_INSTALL --session-journal on)${resume_tail}"
    assert_psl_row "paused-$kind-none" "Auto-start pause" "fail" 1 "$want_detail" || return 1
  done

  # 2. Recent-attempts warn rows (exit 0, 1 warning): user-journal, journal capture, X11 (default and custom XDG_DATA_HOME),
  #    and Wayland kind=none (sway and uwsm app, without --session-log).
  printf -v now_ts '%(%s)T' -1
  for kind in gnome plasma uwsm; do
    setup_psl_fixture "$kind"
    printf '%s\n%s\n' "$((now_ts - 1))" "$now_ts" >"$home/.local/state/lightxdm/startx-attempts"
    want_detail="2 launch attempt(s) in last 30s — ${user_hint}session journal capture is off (enable for next start: $CMD_INSTALL --session-journal on)${log_alt}"
    assert_psl_row "recent-$kind" "Auto-start status" "warn" 0 "$want_detail" || return 1
  done

  setup_psl_fixture gnome
  : >"$home/.config/lightxdm/session-journal"
  printf '%s\n%s\n' "$((now_ts - 1))" "$now_ts" >"$home/.local/state/lightxdm/startx-attempts"
  want_detail="2 launch attempt(s) in last 30s — ${user_hint}check logs: journalctl -b -t lightxdm${log_alt}"
  assert_psl_row "recent-gnome-journal" "Auto-start status" "warn" 0 "$want_detail" || return 1

  for kind in xfce sway; do
    setup_psl_fixture "$kind"
    : >"$home/.config/lightxdm/session-journal"
    printf '%s\n%s\n' "$((now_ts - 1))" "$now_ts" >"$home/.local/state/lightxdm/startx-attempts"
    want_detail="2 launch attempt(s) in last 30s — check logs: journalctl -b -t lightxdm${log_alt}"
    assert_psl_row "recent-$kind-journal" "Auto-start status" "warn" 0 "$want_detail" || return 1
  done

  setup_psl_fixture xfce
  printf -v now_ts '%(%s)T' -1
  printf '%s\n%s\n' "$((now_ts - 1))" "$now_ts" >"$home/.local/state/lightxdm/startx-attempts"
  want_detail="2 launch attempt(s) in last 30s — check ~/.local/share/xorg/Xorg.0.log${log_alt} (or enable journal capture for next start: $CMD_INSTALL --session-journal on)"
  assert_psl_row "recent-x11" "Auto-start status" "warn" 0 "$want_detail" || return 1

  psl_xdg_data="$custom_xdg"
  want_detail="2 launch attempt(s) in last 30s — check $custom_xdg/xorg/Xorg.0.log${log_alt} (or enable journal capture for next start: $CMD_INSTALL --session-journal on)"
  assert_psl_row "recent-x11-custom-xdg" "Auto-start status" "warn" 0 "$want_detail" || return 1
  psl_xdg_data=""

  for kind in sway uwsm-app; do
    setup_psl_fixture "$kind"
    printf '%s\n%s\n' "$((now_ts - 1))" "$now_ts" >"$home/.local/state/lightxdm/startx-attempts"
    want_detail="2 launch attempt(s) in last 30s — session journal capture is off (enable for next start: $CMD_INSTALL --session-journal on)"
    assert_psl_row "recent-$kind-none" "Auto-start status" "warn" 0 "$want_detail" || return 1
  done

  # 3. Refused symlinked HOME appends home_wait to --session-log across all paused and recent branches,
  #    while kind=none sway still omits --session-log.
  check_home_wait_branch() {
    local label="$1" kind="$2" mode="$3" row_name="$4" want_status="$5" want_detail="$6"
    setup_psl_fixture "$kind"
    case "$mode" in
      paused) : >"$home/.config/lightxdm/no-autostart" ;;
      paused-journal)
        : >"$home/.config/lightxdm/no-autostart"
        : >"$home/.config/lightxdm/session-journal"
        ;;
      recent)
        printf -v now_ts '%(%s)T' -1
        printf '%s\n%s\n' "$((now_ts - 1))" "$now_ts" >"$home/.local/state/lightxdm/startx-attempts"
        ;;
      recent-journal)
        : >"$home/.config/lightxdm/session-journal"
        printf -v now_ts '%(%s)T' -1
        printf '%s\n%s\n' "$((now_ts - 1))" "$now_ts" >"$home/.local/state/lightxdm/startx-attempts"
        ;;
    esac
    home_mode="$(stat -c %a -- "$root")"
    rm -rf -- "$root/home_real"
    mv "$home" "$root/home_real"
    ln -s "$root/home_real" "$home"
    chmod g+w "$root"
    psl_trusted_root="$root"
    local check_rc=0
    assert_psl_row "$label" "$row_name" "$want_status" 1 "$want_detail" || check_rc=$?
    psl_trusted_root=""
    chmod "$home_mode" "$root"
    rm -f "$home"
    mv "$root/home_real" "$home"
    return "$check_rc"
  }

  check_home_wait_branch "home-wait-journal" sway paused-journal "Auto-start pause" "fail" \
    "$pause_head — check logs: journalctl -b -t lightxdm${log_alt_wait}${resume_tail_wait}" || return 1
  check_home_wait_branch "home-wait-x11" xfce paused "Auto-start pause" "fail" \
    "$pause_head — check ~/.local/share/xorg/Xorg.0.log${log_alt_wait} (or enable journal capture for next start: $CMD_INSTALL --session-journal on$wait_clause)${resume_tail_wait}" || return 1
  check_home_wait_branch "home-wait-gnome" gnome paused "Auto-start pause" "fail" \
    "$pause_head — ${user_hint}session journal capture is off (enable for next start: $CMD_INSTALL --session-journal on$wait_clause)${log_alt_wait}${resume_tail_wait}" || return 1
  check_home_wait_branch "home-wait-recent-journal" sway recent-journal "Auto-start status" "warn" \
    "2 launch attempt(s) in last 30s — check logs: journalctl -b -t lightxdm${log_alt_wait}" || return 1
  check_home_wait_branch "home-wait-recent-x11" xfce recent "Auto-start status" "warn" \
    "2 launch attempt(s) in last 30s — check ~/.local/share/xorg/Xorg.0.log${log_alt_wait} (or enable journal capture for next start: $CMD_INSTALL --session-journal on$wait_clause)" || return 1
  check_home_wait_branch "home-wait-recent-gnome" gnome recent "Auto-start status" "warn" \
    "2 launch attempt(s) in last 30s — ${user_hint}session journal capture is off (enable for next start: $CMD_INSTALL --session-journal on$wait_clause)${log_alt_wait}" || return 1
  check_home_wait_branch "home-wait-paused-sway-none" sway paused "Auto-start pause" "fail" \
    "$pause_head — session journal capture is off (enable for next start: $CMD_INSTALL --session-journal on$wait_clause)${resume_tail_wait}" || return 1
  check_home_wait_branch "home-wait-recent-sway-none" sway recent "Auto-start status" "warn" \
    "2 launch attempt(s) in last 30s — session journal capture is off (enable for next start: $CMD_INSTALL --session-journal on$wait_clause)" || return 1

  # 4. Command name follows script_cmd (e.g. lightxdm-install) in both paused and recent rows.
  setup_psl_fixture xfce
  : >"$home/.config/lightxdm/no-autostart"
  want_detail="$pause_head — check ~/.local/share/xorg/Xorg.0.log (or read it: lightxdm-install --session-log) (or enable journal capture for next start: lightxdm-install --session-journal on), then resume: rm ~/.config/lightxdm/no-autostart (or: lightxdm-install --resume-autostart, which checks the launcher first)"
  doc_rc=0
  doc_out="$(
    env -u SUDO_USER -u SUDO_UID -u DISPLAY -u WAYLAND_DISPLAY -u XDG_DATA_HOME \
      -u XDG_STATE_HOME -u XDG_CONFIG_HOME -u ZDOTDIR -u GNUPGHOME -u XDG_RUNTIME_DIR \
      HOME="$home" USER="testuser" PSL_UID="$caller_uid" PSL_SUDO_LOG="$sudo_log" \
      KERNEL_CMDLINE_FILE="$empty_cmdline" PINENTRY_GNOME_BIN="$bin/pinentry-gnome3" \
      SESSION_ROOT="$sysroot" MACHINE_OWNER_FILE="$etc/lightxdm/owner-uid" \
      LOGIN_FILE="$etc/pam.d/login" PAM_KEYRING_STATE="$etc/lightxdm/pam-keyring" \
      PAM_LOGIN_BASE_STATE="$etc/lightxdm/pam-login-base" GNOME_SESSION_TYPE_DEST="$etc/lightxdm/gnome-session-type.conf" \
      DM_STATE_FILE="$etc/lightxdm/missing-dm-state" DISPLAY_MANAGER_LINK="$etc/systemd/system/display-manager.service" \
      AUTOLOGIN_DROPIN_DIR="$etc/getty@tty1.service.d" PATH="$bin:/usr/bin:/bin" \
      bash -c 'source "$1/install.sh"; script_cmd() { printf "%s" "lightxdm-install"; }; run_doctor' _ "$REPO_ROOT" 2>&1
  )" || doc_rc=$?
  if [[ $doc_rc -ne 1 || "$doc_out" != *$'\n'"Auto-start pause: FAIL ($want_detail)"$'\n'* ]]; then
    echo "custom-cmd-name paused failed (rc=$doc_rc): out=[$doc_out]"
    return 1
  fi

  # 5. Stubbed --session-log succeeds where advertised and fails where omitted (non-root).
  if [[ $EUID -ne 0 ]]; then
    setup_psl_fixture gnome
    : >"$home/.config/lightxdm/no-autostart"
    : >"$jctl_log"
    sl_rc=0
    sl_out="$(run_psl --session-log 2>&1)" || sl_rc=$?
    if [[ $sl_rc -ne 0 || "$sl_out" != *"Session log: journalctl --user ("* || "$(<"$jctl_log")" != "--user --no-pager --since @"* ]]; then
      echo "advertised --session-log failed (rc=$sl_rc): out=[$sl_out] jctl=[$(<"$jctl_log")]"
      return 1
    fi

    setup_psl_fixture sway
    : >"$home/.config/lightxdm/no-autostart"
    : >"$jctl_log"
    sl_rc=0
    sl_out="$(run_psl --session-log 2>&1)" || sl_rc=$?
    if [[ $sl_rc -ne 1 || "$sl_out" != *"No session log source applies"* || -s "$jctl_log" ]]; then
      echo "kind=none --session-log failed (rc=$sl_rc): out=[$sl_out] jctl=[$(<"$jctl_log")]"
      return 1
    fi
  fi
)
if psl_out="$(doctor_pause_session_log_hint_case 2>&1)"; then
  pass "--doctor pause and recent-attempts advice name --session-log with install_cmd and home_wait when a source applies, keeping kind=none byte-identical"
else
  fail "--doctor pause/recent --session-log advice: $psl_out"
fi
rm -rf "$TMP_DIR/doctor_pause_session_log_hint"

# --- Write-error exit status for --doctor --json and --preflight --json ---
diag_json_write_error_case() (
  local root="$TMP_DIR/diag_json_write_errors"
  local ok_out="$root/ok.out" ok_err="$root/ok.err"
  local ok_rc=0 rc=0

  rm -rf -- "$root"
  mkdir -p "$root"

  # 1) Healthy --doctor --json fixture ("healthy": true): control exits 0 with non-empty JSON, /dev/full exits non-zero.
  reset_doctor_gnome_fixture
  ok_rc=0
  run_doctor_cmd --doctor --json </dev/null >"$ok_out" 2>"$ok_err" || ok_rc=$?
  if [[ $ok_rc -ne 0 || ! -s "$ok_out" || -s "$ok_err" ]] ||
    ! grep -Fq '"healthy": true' "$ok_out"; then
    printf 'control failed for --doctor --json: rc=%d err=[%s]\n' "$ok_rc" "$(cat -- "$ok_err" 2>/dev/null || true)"
    return 1
  fi
  rc=0
  run_doctor_cmd --doctor --json </dev/null >/dev/full 2>/dev/null || rc=$?
  if [[ $rc -eq 0 ]]; then
    printf '%s exited 0 with stdout on /dev/full\n' "--doctor --json"
    return 1
  fi

  # 2) Ready --preflight --json fixture ("ready": true): control exits 0 with non-empty JSON, /dev/full exits non-zero.
  if [[ $EUID -ne 0 ]]; then
    ok_rc=0
    env -i HOME="$preflight_home" USER=testuser PATH="$preflight_bin" \
      PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG=xfce4-session PREFLIGHT_DM= \
      "${preflight_env[@]}" \
      "$preflight_bash" "$REPO_ROOT/install.sh" --preflight --json </dev/null >"$ok_out" 2>"$ok_err" || ok_rc=$?
    if [[ $ok_rc -ne 0 || ! -s "$ok_out" || -s "$ok_err" ]] ||
      ! grep -Fq '"ready": true' "$ok_out"; then
      printf 'control failed for --preflight --json: rc=%d err=[%s]\n' "$ok_rc" "$(cat -- "$ok_err" 2>/dev/null || true)"
      return 1
    fi
    rc=0
    env -i HOME="$preflight_home" USER=testuser PATH="$preflight_bin" \
      PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG=xfce4-session PREFLIGHT_DM= \
      "${preflight_env[@]}" \
      "$preflight_bash" "$REPO_ROOT/install.sh" --preflight --json </dev/null >/dev/full 2>/dev/null || rc=$?
    if [[ $rc -eq 0 ]]; then
      printf '%s exited 0 with stdout on /dev/full\n' "--preflight --json"
      return 1
    fi
  fi
)
if [[ ! -w /dev/full ]]; then
  skip "install.sh --doctor --json and --preflight --json write-error exit status (/dev/full unavailable)"
elif diag_js_err_out="$(diag_json_write_error_case 2>&1)"; then
  pass "install.sh --doctor --json and --preflight --json exit non-zero when stdout fails (/dev/full)"
else
  fail "install.sh --doctor --json and --preflight --json write-error exit status (output=$diag_js_err_out)"
fi
rm -rf "$TMP_DIR/diag_json_write_errors"
