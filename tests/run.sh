#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2025-2026 Eser KUBALI
# SPDX-License-Identifier: GPL-3.0-or-later
# tests/run.sh: Behavior test harness for lightXDM scripts
# Test cases change HOME/USER inside subshells on purpose, to keep each case isolated.
# The onboarding preflight case reads its own commands from this file.
# shellcheck shell=bash source-path=SCRIPTDIR
# shellcheck source-path=SCRIPTDIR/.. disable=SC1091,SC2034,SC2154
# shellcheck disable=SC2030,SC2031
set -euo pipefail

# The host's default gpg-agent socket, read before fixtures.sh moves HOME: the last row fails if a case stopped or
# restarted that agent (a temporary HOME still maps to it, so the host gpgconf --kill would lock the user's keys).
host_gpg_agent_socket="$(gpgconf --list-dirs agent-socket 2>/dev/null || true)"
source "$(dirname -- "${BASH_SOURCE[0]}")/fixtures.sh"
host_gpg_agent_start="$(host_gpg_agent_fingerprint "$host_gpg_agent_socket")"

# Case 1: install_packages rejects an unknown DE
set +e
output="$(install_packages "nonexistent-de" 2>&1)"
status=$?
set -e
if [[ $status -eq 1 && "$output" == *"Unsupported desktop environment: nonexistent-de"* ]]; then
  pass "install_packages rejects unknown DE"
else
  fail "install_packages rejects unknown DE (status=$status, output=$output)"
fi

# Case 2: install_packages installs base and DE packages via stubbed sudo/pacman
: >"$STUB_LOG"
i3_pkgs="$(list_packages i3 | tr '\n' ' ')"
i3_pkgs="${i3_pkgs% }"
i3_members="i3-wm i3blocks i3lock i3status"
set +e
output="$(STUB_PACMAN_MISSING="$i3_pkgs $i3_members" STUB_PACMAN_GROUP_MEMBERS="i3=${i3_members// /,}" \
  install_packages "i3" 2>&1)"
status=$?
set -e
log_content="$(cat "$STUB_LOG")"
if [[ $status -eq 0 && "$i3_pkgs" == *" i3 xterm dex gnome-keyring polkit-gnome" ]] &&
  grep -Fxq -- "pacman -S --needed --noconfirm ${i3_pkgs/ i3 / $i3_members }" "$STUB_LOG"; then
  pass "install_packages invokes pacman for i3"
else
  fail "install_packages invokes pacman for i3 (status=$status, log=$log_content)"
fi

# Case 3: prompt_de_selection maps "1" to "plasma" without log or PS3 leakage
unset PS3
prompt_out="$TMP_DIR/prompt_out"
set +e
prompt_de_selection <<<"1" >"$prompt_out" 2>/dev/null
status=$?
set -e
output="$(cat "$prompt_out")"
if [[ $status -eq 0 && "$output" == "plasma" && -z "${PS3+x}" ]]; then
  pass "prompt_de_selection maps option 1 to plasma without leaking log or PS3"
else
  fail "prompt_de_selection option 1 (status=$status, output=$output, PS3=${PS3-<unset>})"
fi

# Case 4: prompt_de_selection returns 2 with empty stdout on Quit ("10")
set +e
output="$(prompt_de_selection <<<"10" 2>/dev/null)"
status=$?
set -e
if [[ $status -eq 2 && -z "$output" ]]; then
  pass "prompt_de_selection returns 2 on Quit"
else
  fail "prompt_de_selection Quit (status=$status, output=$output)"
fi

# Case 5: prompt_de_selection returns 1 with empty stdout on EOF
set +e
output="$(prompt_de_selection </dev/null 2>/dev/null)"
status=$?
set -e
if [[ $status -eq 1 && -z "$output" ]]; then
  pass "prompt_de_selection returns 1 on EOF"
else
  fail "prompt_de_selection EOF (status=$status, output=$output)"
fi

source tests/cases/pam.sh

# Case 9: main gets past sudo checks when sudo -n fails but sudo -v succeeds
sudo_pw_dir="$TMP_DIR/sudo_pw"
mkdir -p "$sudo_pw_dir"
cat >"$sudo_pw_dir/sudo" <<'EOF'
#!/usr/bin/env bash
if [[ "${1:-}" == "-n" ]]; then
  exit 1
elif [[ "${1:-}" == "-v" ]]; then
  echo "sudo -v" >>"${STUB_LOG:-/dev/null}"
  exit 0
fi
exec "$@"
EOF
chmod +x "$sudo_pw_dir/sudo"

# shellcheck disable=SC2317,SC2329  # overrides are called indirectly through main
run_main_with_stubs() (
  export PATH="$1:$PATH"
  shift
  export USER="${USER:-testuser}"
  unset SUDO_USER
  detect_de() {
    echo "detect_de" >>"$STUB_LOG"
    printf '%s\n' "${STUB_DETECTED_DE:-i3}"
  }
  if [[ "${STUB_REAL_PROMPT:-0}" != "1" ]]; then
    prompt_de_selection() {
      echo "prompt_de_selection" >>"$STUB_LOG"
      return "${STUB_PROMPT_RC:-1}"
    }
    prompt_detected_de_selection() {
      echo "prompt_detected_de_selection $*" >>"$STUB_LOG"
      if [[ -n "${STUB_PROMPT_DE:-}" ]]; then
        printf '%s\n' "$STUB_PROMPT_DE"
      fi
      return "${STUB_PROMPT_RC:-1}"
    }
  fi
  stub_install_step() {
    echo "$*" >>"$STUB_LOG"
    if [[ "${STUB_CHECK_SUDO:-0}" == 1 ]]; then
      ( sudo true ) || return
    fi
    if [[ "$1" == "${STUB_FAIL_STEP:-}" ]]; then
      return "${STUB_FAIL_STATUS:-1}"
    fi
  }
  if [[ "${STUB_REAL_INSTALL_PACKAGES:-0}" != 1 ]]; then
    install_packages() { stub_install_step install_packages "$@"; }
  fi
  if [[ "${STUB_REAL_TTY1_CHECK:-0}" != 1 ]]; then
    check_tty1_getty() { :; }
  fi
  if [[ "${STUB_REAL_COPY_DOTFILES:-0}" != 1 ]]; then
    copy_dotfiles() { stub_install_step copy_dotfiles "$1"; }
  fi
  configure_pam() { stub_install_step configure_pam "$1"; }
  configure_gnome_session_type() {
    [[ "${5:-}" != --check ]] || return 0
    if [[ "${STUB_RECORD_GNOME_STEP:-0}" == 1 || "${STUB_FAIL_STEP:-}" == configure_gnome_session_type ]]; then
      stub_install_step configure_gnome_session_type "$@"
    fi
  }
  disable_display_managers() {
    stub_install_step disable_display_managers || return
    # shellcheck disable=SC2034  # main's summary reads it through bash's dynamic scope
    display_manager_disabled="${STUB_DM_DISABLED:-0}"
  }
  enable_autologin() { stub_install_step enable_autologin "$1"; }
  main "$@"
)

source tests/cases/uninstall.sh

source tests/cases/install-options.sh

source tests/cases/options-rollback.sh

source tests/cases/rollback-guards.sh

source tests/cases/sessions.sh

source tests/cases/templates-and-keyring.sh

source tests/cases/verify-session.sh

source tests/cases/packages.sh

source tests/cases/update-and-pam-only.sh

source tests/cases/state-and-owner.sh

source tests/cases/cli.sh

source tests/cases/status-and-previews.sh

source tests/cases/completions.sh

source tests/cases/preflight.sh

source tests/cases/diagnostics.sh

source tests/cases/diagnostics-paths.sh

source tests/cases/diagnostics-cases.sh

source tests/cases/json-contracts.sh

source tests/cases/home-files.sh

onb_case="$TMP_DIR/preflight_list_onboarding"
onb_pacman_db="$onb_case/pacman_db"
mkdir -p "$onb_case/bin" "$onb_case/home/.local/state/lightxdm" "$onb_case/dm" "$onb_pacman_db/sync" \
  "$onb_case/sess/usr/share/wayland-sessions" "$onb_case/sess/usr/share/xsessions" "$onb_case/sess/usr/bin"
touch "$onb_pacman_db/sync/core.db"
write_stock_login "$onb_case/login"
for onb_tool in awk cat cut dirname grep readlink stat date find uname; do
  onb_path="$(command -p -v "$onb_tool")"
  ln -s "$onb_path" "$onb_case/bin/$onb_tool"
done
cat >"$onb_case/bin/id" <<'EOF'
#!/bin/bash
case "${1:-}" in
  -u) echo 1000 ;;
  -un) echo testuser ;;
  -nG) echo "testuser wheel" ;;
  *) echo 1000 ;;
esac
EOF
cat >"$onb_case/bin/getent" <<'EOF'
#!/bin/bash
printf '%s:x:1000:1000::%s:%s\n' "${2:-testuser}" "$HOME" "${ONB_SHELL:-/bin/bash}"
EOF
cat >"$onb_case/bin/sudo" <<'EOF'
#!/bin/bash
echo "sudo should not be called by --preflight" >&2
exit 99
EOF
cat >"$onb_case/bin/pacman" <<'EOF'
#!/bin/bash
if [[ "${1:-}" == "-T" ]]; then
  # Like pacman, name each package that is not there.
  rc=0
  for name in "${@:3}"; do
    [[ " ${ONB_PKGS:-} " == *" $name "* ]] || { echo "$name"; rc=127; }
  done
  exit $rc
fi
exit 1
EOF
cat >"$onb_case/bin/systemctl" <<'EOF'
#!/bin/bash
case "${1:-}" in
  is-enabled)
    case "${2:-}" in
      getty@tty1.service)
        echo "enabled"
        exit 0
        ;;
      *)
        echo "disabled"
        exit 1
        ;;
    esac
    ;;
  list-unit-files) ;;
esac
EOF
# X11 entries count as ready only with startx and an X server on PATH.
cp "$STUB_BIN/X" "$onb_case/bin/"
printf '#!/bin/bash\nexit 0\n' >"$onb_case/bin/startx"
chmod +x "$onb_case/bin"/{id,getent,sudo,pacman,systemctl,startx}
printf '#!/bin/bash\nexit 0\n' >"$onb_case/sess/usr/bin/fake-hyprland"
printf '#!/bin/bash\nexit 0\n' >"$onb_case/sess/usr/bin/fake-openbox"
printf '#!/bin/bash\nexit 0\n' >"$onb_case/sess/usr/bin/fake-xfce"
chmod +x "$onb_case/sess/usr/bin"/{fake-hyprland,fake-openbox,fake-xfce}

cat >"$onb_case/sess/usr/share/wayland-sessions/hyprland.desktop" <<'EOF'
[Desktop Entry]
Name=Hyprland
Exec=/usr/bin/fake-hyprland
TryExec=/usr/bin/fake-hyprland
DesktopNames=Hyprland
EOF
cat >"$onb_case/sess/usr/share/xsessions/openbox.desktop" <<'EOF'
[Desktop Entry]
Name=Openbox
Exec=/usr/bin/fake-openbox
DesktopNames=Openbox
EOF
cat >"$onb_case/sess/usr/share/xsessions/xfce.desktop" <<'EOF'
[Desktop Entry]
Name=Xfce Session
Exec=/usr/bin/fake-xfce
DesktopNames=XFCE
EOF
cat >"$onb_case/sess/usr/share/xsessions/broken.desktop" <<'EOF'
[Desktop Entry]
Name=Broken WM
Exec=/nonexistent/missing-wm-bin
EOF
cat >"$onb_case/sess/usr/share/xsessions/hidden.desktop" <<'EOF'
[Desktop Entry]
Name=Hidden WM
Exec=/usr/bin/fake-openbox
Hidden=true
EOF

onb_bash="$(command -v bash)"
onb_ok=1
onb_report=""
set +e
onb_custom_out="$(env -i HOME="$onb_case/home" USER=testuser PATH="$onb_case/bin" \
  ONB_SHELL=/usr/bin/zsh ONB_PKGS="" "${preflight_env[@]}" SESSION_ROOT="$onb_case/sess" \
  DISPLAY_MANAGER_LINK="$onb_case/dm/display-manager.service" AUTOLOGIN_DROPIN_DIR="$onb_case/getty.d" LOGIN_FILE="$onb_case/login" PACMAN_DB_DIR="$onb_pacman_db" \
  "$onb_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)"
onb_custom_rc=$?
onb_custom_json_err="$onb_case/custom_json.err"
onb_custom_json="$(env -i HOME="$onb_case/home" USER=testuser PATH="$onb_case/bin" \
  ONB_SHELL=/usr/bin/zsh ONB_PKGS="" "${preflight_env[@]}" SESSION_ROOT="$onb_case/sess" \
  DISPLAY_MANAGER_LINK="$onb_case/dm/display-manager.service" AUTOLOGIN_DROPIN_DIR="$onb_case/getty.d" LOGIN_FILE="$onb_case/login" PACMAN_DB_DIR="$onb_pacman_db" \
  "$onb_bash" "$REPO_ROOT/install.sh" --preflight --json 2>"$onb_custom_json_err")"
onb_custom_json_rc=$?
set -e

onb_hypr="$onb_case/sess/usr/share/wayland-sessions/hyprland.desktop"
onb_openbox="$onb_case/sess/usr/share/xsessions/openbox.desktop"
if [[ $onb_custom_rc -ne 0 || "$onb_custom_out" != *"Detected desktop(s): none installed"* ||
  "$onb_custom_out" != *"Detected custom session(s): Openbox ($onb_openbox), Hyprland ($onb_hypr)"* ||
  "$onb_custom_out" == *"Broken WM"* || "$onb_custom_out" == *"Hidden WM"* ||
  "$onb_custom_out" == *"Xfce Session ($onb_case"* ||
  "$onb_custom_out" != *"--setup-shell zsh (or:"*"--shell-snippet zsh >> ~/.zprofile"* ||
  "$onb_custom_out" != *"--install-session "*"openbox.desktop --dry-run --setup-shell zsh"* ||
  "$onb_custom_out" != *"--list-sessions"* ]]; then
  onb_ok=0
  onb_report+=" [custom preflight prose rc=$onb_custom_rc out=$onb_custom_out]"
fi
set +e
onb_way_out="$(env -i HOME="$onb_case/home" USER=testuser PATH="$onb_case/bin" \
  ONB_SHELL=/usr/bin/fish ONB_PKGS="" "${preflight_env[@]}" SESSION_ROOT="$onb_case/sess" XSESSIONS_DIR="$onb_case/no_xsess" \
  DISPLAY_MANAGER_LINK="$onb_case/dm/display-manager.service" AUTOLOGIN_DROPIN_DIR="$onb_case/getty.d" LOGIN_FILE="$onb_case/login" PACMAN_DB_DIR="$onb_pacman_db" \
  "$onb_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)"
onb_way_rc=$?
set -e
if [[ $onb_way_rc -ne 0 ||
  "$onb_way_out" != *"--install-session "*"hyprland.desktop --wayland --dry-run --setup-shell fish"* ]]; then
  onb_ok=0
  onb_report+=" [wayland custom preflight rc=$onb_way_rc out=$onb_way_out]"
fi
onb_have_python=0
if command -v python3 >/dev/null 2>&1; then
  onb_have_python=1
fi

if [[ $onb_custom_json_rc -ne 0 || -s "$onb_custom_json_err" ]] ||
  { [[ $onb_have_python -eq 1 ]] && ! PYTHONDONTWRITEBYTECODE=1 python3 -B -c '
import json, sys
d = json.loads(sys.argv[1])
openbox, hypr = sys.argv[2], sys.argv[3]
assert d["ready"] is True, d
assert d["status"] == "warn", d
assert d["warnings"] == 1, d
assert d["detected_desktops"] == [], d
assert d["detected_custom_sessions"] == [openbox, hypr], d
assert "--install-session" in d["next_step"] and "openbox.desktop" in d["next_step"], d
assert "--setup-shell zsh" in d["next_step"] and "--list-sessions" in d["next_step"], d
checks = {c["name"]: c for c in d["checks"]}
assert checks["Detected custom session(s)"]["status"] == "info", checks
assert "--setup-shell zsh" in checks["Login shell"]["detail"], checks
assert "--shell-snippet zsh >> ~/.zprofile" in checks["Login shell"]["detail"], checks
' "$onb_custom_json" "$onb_openbox" "$onb_hypr"; }; then
  onb_ok=0
  onb_report+=" [custom preflight json rc=$onb_custom_json_rc err=$(cat "$onb_custom_json_err") json=$onb_custom_json]"
fi

printf 'de=gnome\nno_packages=0\n' >"$onb_case/home/.local/state/lightxdm/install-choices"
write_stock_login "$onb_case/login.lightxdm.bak"
set +e
onb_gnome_out="$(env -i HOME="$onb_case/home" USER=testuser PATH="$onb_case/bin" \
  ONB_SHELL=/bin/bash ONB_PKGS=gnome-shell "${preflight_env[@]}" SESSION_ROOT="$onb_case/sess" \
  DISPLAY_MANAGER_LINK="$onb_case/dm/display-manager.service" AUTOLOGIN_DROPIN_DIR="$onb_case/getty.d" LOGIN_FILE="$onb_case/login" PACMAN_DB_DIR="$onb_pacman_db" \
  "$onb_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)"
onb_gnome_rc=$?
onb_gnome_json="$(env -i HOME="$onb_case/home" USER=testuser PATH="$onb_case/bin" \
  ONB_SHELL=/bin/bash ONB_PKGS=gnome-shell "${preflight_env[@]}" SESSION_ROOT="$onb_case/sess" \
  DISPLAY_MANAGER_LINK="$onb_case/dm/display-manager.service" AUTOLOGIN_DROPIN_DIR="$onb_case/getty.d" LOGIN_FILE="$onb_case/login" PACMAN_DB_DIR="$onb_pacman_db" \
  "$onb_bash" "$REPO_ROOT/install.sh" --preflight --json 2>&1)"
onb_gnome_json_rc=$?
set -e

if [[ $onb_gnome_rc -ne 0 || "$onb_gnome_out" != *"Existing setup: recorded for gnome"* ||
  "$onb_gnome_out" != *"--update --dry-run"* ||
  "$onb_gnome_out" != *"GNOME note: GNOME cannot lock the screen without GDM (see $REPO_ROOT/docs/installation.md)"* ||
  $onb_gnome_json_rc -ne 0 ]] ||
  { [[ $onb_have_python -eq 1 ]] && ! PYTHONDONTWRITEBYTECODE=1 python3 -B -c '
import json, sys
d = json.loads(sys.argv[1])
assert d["status"] == "pass" and d["warnings"] == 0, d
assert d["detected_desktops"] == ["gnome"], d
assert "--update --dry-run" in d["next_step"], d
checks = {c["name"]: c for c in d["checks"]}
assert checks["Existing setup"]["status"] == "info" and "recorded for gnome" in checks["Existing setup"]["detail"], checks
assert checks["GNOME note"]["status"] == "info" and "GDM" in checks["GNOME note"]["detail"], checks
' "$onb_gnome_json"; }; then
  onb_ok=0
  onb_report+=" [gnome/existing preflight rc=$onb_gnome_rc jrc=$onb_gnome_json_rc out=$onb_gnome_out json=$onb_gnome_json]"
fi

set +e
onb_ls_out="$(env -i HOME="$onb_case/home" USER=testuser PATH="$onb_case/bin" \
  SESSION_ROOT="$onb_case/sess" \
  "$onb_bash" "$REPO_ROOT/install.sh" --list-sessions 2>&1)"
onb_ls_rc=$?
set -e
if [[ $onb_ls_rc -ne 0 || "$onb_ls_out" != *"  init: "* || "$onb_ls_out" != *"  install: "* ]] ||
  { [[ $onb_have_python -eq 1 ]] && ! PYTHONDONTWRITEBYTECODE=1 python3 -B -c '
import sys
lines = sys.argv[1].splitlines()
def section(marker):
    idx = next(i for i, l in enumerate(lines) if marker in l)
    out = [lines[idx]]
    for l in lines[idx + 1:]:
        if l.startswith("[") or not l.startswith("  "):
            break
        out.append(l)
    return out
hypr_sec = section("hyprland.desktop")
assert len(hypr_sec) >= 3 and hypr_sec[1].startswith("  init: ") and "--wayland --de hyprland" in hypr_sec[1], hypr_sec
assert hypr_sec[2].startswith("  install: ") and "--install-session " in hypr_sec[2] and "--wayland" in hypr_sec[2], hypr_sec
xfce_sec = section("xfce.desktop")
assert len(xfce_sec) >= 3 and xfce_sec[2].startswith("  install: ") and "--de xfce" in xfce_sec[2] and "--de xfce-custom" in xfce_sec[2], xfce_sec
broken_sec = section("broken.desktop")
assert len(broken_sec) == 1, broken_sec
' "$onb_ls_out"; }; then
  onb_ok=0
  onb_report+=" [list-sessions onboarding prose rc=$onb_ls_rc out=$onb_ls_out]"
fi

mkdir -p "$onb_case/sym_home" "$onb_case/inc_home" "$onb_case/reg_home" "$onb_case/ro_home"
: >"$onb_case/sym_home/ztarget"
ln -s ztarget "$onb_case/sym_home/.zprofile"
printf '# >>> lightXDM TTY1 auto-start >>>\n' >"$onb_case/inc_home/.zprofile"
printf '# regular zsh profile without hook\n' >"$onb_case/reg_home/.zprofile"
printf '# read-only zsh profile without hook\n' >"$onb_case/ro_home/.zprofile"
chmod 444 "$onb_case/ro_home/.zprofile"
touch -d "9 days ago" "$onb_pacman_db/sync/core.db"

set +e
onb_sym_out="$(env -i HOME="$onb_case/sym_home" USER=testuser PATH="$onb_case/bin" \
  ONB_SHELL=/usr/bin/zsh ONB_PKGS="xfce4-session" "${preflight_env[@]}" SESSION_ROOT="$onb_case/sess" \
  DISPLAY_MANAGER_LINK="$onb_case/dm/display-manager.service" AUTOLOGIN_DROPIN_DIR="$onb_case/getty.d" LOGIN_FILE="$onb_case/login" PACMAN_DB_DIR="$onb_pacman_db" \
  "$onb_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)"
onb_sym_rc=$?
onb_sym_json_err="$onb_case/sym_json.err"
onb_sym_json="$(env -i HOME="$onb_case/sym_home" USER=testuser PATH="$onb_case/bin" \
  ONB_SHELL=/usr/bin/zsh ONB_PKGS="xfce4-session" "${preflight_env[@]}" SESSION_ROOT="$onb_case/sess" \
  DISPLAY_MANAGER_LINK="$onb_case/dm/display-manager.service" AUTOLOGIN_DROPIN_DIR="$onb_case/getty.d" LOGIN_FILE="$onb_case/login" PACMAN_DB_DIR="$onb_pacman_db" \
  "$onb_bash" "$REPO_ROOT/install.sh" --preflight --json 2>"$onb_sym_json_err")"
onb_sym_json_rc=$?
onb_inc_out="$(env -i HOME="$onb_case/inc_home" USER=testuser PATH="$onb_case/bin" \
  ONB_SHELL=/usr/bin/zsh ONB_PKGS="xfce4-session" "${preflight_env[@]}" SESSION_ROOT="$onb_case/sess" \
  DISPLAY_MANAGER_LINK="$onb_case/dm/display-manager.service" AUTOLOGIN_DROPIN_DIR="$onb_case/getty.d" LOGIN_FILE="$onb_case/login" PACMAN_DB_DIR="$onb_pacman_db" \
  "$onb_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)"
onb_inc_rc=$?
onb_reg_out="$(env -i HOME="$onb_case/reg_home" USER=testuser PATH="$onb_case/bin" \
  ONB_SHELL=/usr/bin/zsh ONB_PKGS="xfce4-session" "${preflight_env[@]}" SESSION_ROOT="$onb_case/sess" \
  DISPLAY_MANAGER_LINK="$onb_case/dm/display-manager.service" AUTOLOGIN_DROPIN_DIR="$onb_case/getty.d" LOGIN_FILE="$onb_case/login" PACMAN_DB_DIR="$onb_pacman_db" \
  "$onb_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)"
onb_reg_rc=$?
onb_ro_out="$(env -i HOME="$onb_case/ro_home" USER=testuser PATH="$onb_case/bin" \
  ONB_SHELL=/usr/bin/zsh ONB_PKGS="xfce4-session" "${preflight_env[@]}" SESSION_ROOT="$onb_case/sess" \
  DISPLAY_MANAGER_LINK="$onb_case/dm/display-manager.service" AUTOLOGIN_DROPIN_DIR="$onb_case/getty.d" LOGIN_FILE="$onb_case/login" PACMAN_DB_DIR="$onb_pacman_db" \
  "$onb_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)"
onb_ro_rc=$?
set -e
chmod 644 "$onb_case/ro_home/.zprofile"
if [[ $onb_sym_rc -ne 0 || $onb_sym_json_rc -ne 0 || -s "$onb_sym_json_err" ||
  "$onb_sym_out" != *"Pacman sync database: WARN"*"older than 7 days"* ||
  "$onb_sym_out" != *"cannot be auto-configured"* ||
  "$onb_sym_out" != *"--shell-snippet zsh"* ||
  "$onb_sym_out" == *"--setup-shell zsh"* ||
  "$onb_sym_out" == *">> ~/.zprofile"* ||
  $onb_inc_rc -ne 0 || "$onb_inc_out" != *"cannot be auto-configured"* ||
  "$onb_inc_out" != *"--shell-snippet zsh"* ||
  "$onb_inc_out" == *"--setup-shell zsh"* ||
  $onb_reg_rc -ne 0 || "$onb_reg_out" != *"--setup-shell zsh"* ||
  ( $EUID -ne 0 && ( $onb_ro_rc -ne 0 || "$onb_ro_out" != *"cannot be auto-configured"* ||
    "$onb_ro_out" != *"--shell-snippet zsh"* || "$onb_ro_out" == *"--setup-shell zsh"* ||
    "$onb_ro_out" == *">> ~/.zprofile"* ) ) ]] ||
  { [[ $onb_have_python -eq 1 ]] && ! PYTHONDONTWRITEBYTECODE=1 python3 -B -c '
import json, sys
d = json.loads(sys.argv[1])
assert d["ready"] is True and d["status"] == "warn" and d["warnings"] >= 1, d
assert "--setup-shell" not in (d["next_step"] or ""), d
checks = {c["name"]: c for c in d["checks"]}
detail = checks["Login shell"]["detail"]
assert checks["Login shell"]["status"] == "warn", checks
assert "cannot be auto-configured" in detail and "--shell-snippet zsh" in detail and "--setup-shell" not in detail, detail
' "$onb_sym_json"; }; then
  onb_ok=0
  onb_report+=" [unsafe/marker preflight sym=$onb_sym_rc:$onb_sym_out inc=$onb_inc_rc:$onb_inc_out reg=$onb_reg_rc:$onb_reg_out ro=$onb_ro_rc:$onb_ro_out err=$(cat "$onb_sym_json_err") json=$onb_sym_json]"
fi

if [[ $onb_have_python -eq 0 ]]; then
  skip "onboarding preflight/list-sessions JSON and Python assertions (python3 unavailable)"
fi

if [[ $onb_ok -eq 1 ]]; then
  pass "--preflight and --list-sessions onboarding awareness (custom sessions, --setup-shell, GNOME note, existing setup, no-tr PATH)"
else
  fail "onboarding preflight/list-sessions checks:$onb_report"
fi

# Each onboarding --preflight run above starts from preflight_env, so an override added there reaches it too.
onb_pf_drift="$(awk '
  /^onb_bash=/ { on = 1 }
  /^onb_ro_rc=/ { on = 0 }
  !on { next }
  { cmd = cmd $0 }
  /\\$/ { next }
  cmd ~ /install\.sh" --preflight/ { runs++; if (!index(cmd, "\"${preflight_env[@]}\"")) printf " line %d", NR }
  { cmd = "" }
  END { if (!runs) printf " no --preflight runs found" }
' "$REPO_ROOT/tests/run.sh")"
if [[ -z "$onb_pf_drift" ]]; then
  pass "onboarding --preflight runs start from preflight_env"
else
  fail "onboarding --preflight runs without \"\${preflight_env[@]}\":$onb_pf_drift"
fi

source tests/cases/login.sh

source tests/cases/start-guard.sh

source tests/cases/disk-initramfs.sh

if ! command -v python3 >/dev/null 2>&1; then
  skip "Python VM driver unit tests (python3 unavailable)"
else
  set +e
  py_vm_output="$(PYTHONDONTWRITEBYTECODE=1 python3 -B -m unittest discover -v -s "$REPO_ROOT/tests" -p "test_*.py" 2>&1)"
  py_vm_status=$?
  set -e
  py_pycache="$(find "$REPO_ROOT/tests" -type d -name '__pycache__' 2>/dev/null || true)"
  if [[ $py_vm_status -eq 0 && -z "$py_pycache" && "$py_vm_output" == *"OK"* && "$py_vm_output" != *"Ran 0 tests"* ]]; then
    pass "Python VM driver unit tests pass without leaving __pycache__"
  else
    fail "Python VM driver unit tests (status=$py_vm_status, pycache=$py_pycache, output=$(grep -v ' \.\.\. ok$' <<<"$py_vm_output" || true))"
  fi
  # unittest still says OK when tests skipped themselves.
  if [[ "$py_vm_output" =~ skipped=([0-9]+) ]]; then
    py_vm_skips="${BASH_REMATCH[1]}"
    py_vm_reasons="$(sed -nE "s/.* \.\.\. skipped ['\"](.*)['\"]\$/\1/p" <<<"$py_vm_output" | LC_ALL=C sort -u | paste -sd ';')"
    skip "$py_vm_skips Python VM driver unit tests skipped themselves ($py_vm_reasons)"
  fi
fi


host_gpg_agent_end="$(host_gpg_agent_fingerprint "$host_gpg_agent_socket")"
if [[ "$host_gpg_agent_end" == "$host_gpg_agent_start" ]]; then
  pass "the host gpg-agent socket is unchanged after the suite"
else
  fail "the host gpg-agent socket is unchanged after the suite ($host_gpg_agent_socket: start=$host_gpg_agent_start end=$host_gpg_agent_end; a case reached the host gpgconf or gpg-connect-agent, or the agent was restarted outside the suite; bash tests/gpg-isolation-check.sh names the case)"
fi

finish_harness
