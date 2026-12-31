#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2025-2026 Eser KUBALI
# SPDX-License-Identifier: GPL-3.0-or-later
# Doctor, session-log, and recovery checks for the system and the user's session.
# shellcheck shell=bash source-path=SCRIPTDIR/../..
# shellcheck disable=SC2030,SC2031,SC2034,SC2153,SC2154

doctor_dir="$TMP_DIR/doctor_test"
doctor_home="$doctor_dir/home"
doctor_state="$doctor_dir/state"
doctor_bin="$doctor_dir/bin"
doctor_etc="$doctor_dir/etc"
doctor_root="$doctor_dir/sysroot"
rm -rf "$doctor_dir"
mkdir -p "$doctor_home/.config/lightxdm" "$doctor_state" "$doctor_bin" "$doctor_etc/pam.d" "$doctor_etc/lightxdm" "$doctor_etc/systemd/system" "$doctor_etc/getty@tty1.service.d" "$doctor_root/usr/bin" "$doctor_root/usr/lib/security"
touch "$doctor_root/usr/lib/security/"{pam_unix.so,pam_nologin.so,pam_permit.so,pam_deny.so}

ln -sf "$STUB_BIN/stat" "$doctor_bin/stat"
# In a chroot the installed findmnt tells that this system has not booted, and --doctor leaves out the kernel check.
ln -sf "$STUB_BIN/findmnt" "$doctor_bin/findmnt"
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
  case "${2:-}" in
    oldname) set -- passwd newname ;;
    nologinuser) FAKE_SHELL=/usr/bin/nologin ;;
    gituser) FAKE_SHELL=/usr/bin/git-shell ;;
  esac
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
cp "$STUB_BIN/X" "$doctor_bin/"
# The same commands without an X server, whatever the host has.
doctor_nox_bin="$doctor_dir/nox_bin"
mkdir -p "$doctor_nox_bin"
cp "$doctor_bin/"* "$doctor_nox_bin/"
rm "$doctor_nox_bin/X"
for doc_nox_tool in awk basename bash cat cmp cut date dirname env find grep head ls od readlink rm sed sha256sum sort stat tr uname wc; do
  [[ -e "$doctor_nox_bin/$doc_nox_tool" ]] || ln -s "$(PATH=/usr/bin:/bin command -v "$doc_nox_tool")" "$doctor_nox_bin/$doc_nox_tool"
done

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
    KBD_KEYMAPS_DIR="${DOCTOR_KBD_KEYMAPS_DIR:-$KBD_KEYMAPS_DIR}" \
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
auth       [default=ignore]   pam_gnome_keyring.so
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

# The update command the doctor's remedies name.
doctor_update_cmd="$CMD_INSTALL --update"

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

# With a display manager enabled, as before the first install or after an uninstall: named as --preflight does, no failure
# more and no command, because uninstall.sh gives back only what an install has recorded. For a second account of a
# computer that runs lightXDM it is a failure, and an install is what records it.
doc_verdict="${doc_out##*$'\n'}"
doc_rc=0 doc_js_rc=0
doc_out="$(MACHINE_OWNER_FILE="$doctor_dir/no-owner" FAKE_LIGHTDM_STATE=enabled run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
doc_js_dm_fresh="$(MACHINE_OWNER_FILE="$doctor_dir/no-owner" FAKE_LIGHTDM_STATE=enabled run_doctor_cmd --doctor --json 2>&1)" || doc_js_rc=$?
if [[ $doc_rc -ne 1 || "$doc_out" != *$'\nDisplay managers: lightdm enabled (install will disable cleanly; uninstall restores)\n'* ||
  "${doc_out##*$'\n'}" != "$doc_verdict" || $doc_js_rc -ne 1 ||
  "$doc_js_dm_fresh" != *'"name": "Display managers", "status": "info", "detail": "lightdm enabled (install will disable cleanly; uninstall restores)"'* ]]; then
  doctor_ok=0
  doctor_report+=" fresh-dm rc=$doc_rc/$doc_js_rc out=[$doc_out] json=[$doc_js_dm_fresh];"
fi
printf '4242\n' >"$doctor_dir/other-owner"
doc_rc=0
doc_out="$(MACHINE_OWNER_FILE="$doctor_dir/other-owner" FAKE_LIGHTDM_STATE=enabled run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 1 || "$doc_out" != *"Display managers: FAIL (lightdm enabled — disable with: $CMD_INSTALL --de <id> (the install records each one for uninstall.sh) — owner-managed: "* ]]; then
  doctor_ok=0
  doctor_report+=" second-account-dm rc=$doc_rc out=[$doc_out];"
fi
rm -f -- "$doctor_dir/other-owner"

# Healthy GNOME Wayland install
reset_doctor_gnome_fixture
doc_rc=0
doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 0 || "$doc_out" != *"Doctor: PASS" || "$doc_out" == *"warning(s)"* || "$doc_out" == *"WARN"* || -e "$doctor_dir/sudo.log" ||
  "$doc_out" != *"Auto-start status: ok (not paused)"* ]]; then
  doctor_ok=0
  doctor_report+=" healthy-gnome rc=$doc_rc out=[$doc_out];"
fi

# A Wayland desktop needs no X server
doc_rc=0
doc_out="$(DOCTOR_PATH="$doctor_nox_bin" run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 0 || "$doc_out" != *"Doctor: PASS" || "$doc_out" == *"X11 starter"* ]]; then
  doctor_ok=0
  doctor_report+=" wayland-no-x-server rc=$doc_rc out=[$doc_out];"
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

# Invalid bash syntax in ~/.xinitrc names --recover, with --de while no desktop is recorded.
printf '#!/bin/bash\nif true; then\nexec startxfce4\n' >"$doctor_home/.xinitrc"
doc_out="$(run_doctor_cmd --doctor 2>&1)" || true
mv "$doctor_state/lightxdm/install-choices" "$doctor_dir/x-case-choices"
doc_nodesk_out="$(run_doctor_cmd --doctor 2>&1)" || true
mv "$doctor_dir/x-case-choices" "$doctor_state/lightxdm/install-choices"
if [[ "$doc_out" != *"Session syntax: FAIL (Invalid Bash syntax in $doctor_home/.xinitrc: "*" — inspect or restore with: $CMD_INSTALL --recover)"* ||
  "$doc_nodesk_out" != *"Session syntax: FAIL (Invalid Bash syntax in $doctor_home/.xinitrc: "*" — inspect or restore with: $CMD_INSTALL --recover --de <id>)"* ]]; then
  doctor_ok=0
  doctor_report+=" bad-syntax-x11 out=[$doc_out] without choices=[$doc_nodesk_out];"
fi
cp "$REPO_ROOT/dotfiles/.xinitrc-xfce" "$doctor_home/.xinitrc"

# startx without an X server starts nothing, with or without a recorded desktop; ~/.xserverrc may name another server.
for doc_x_case in none none-no-choices unreadable X Xorg xserverrc; do
  [[ "$doc_x_case" != unreadable || $EUID -ne 0 ]] || continue
  case "$doc_x_case" in
    none-no-choices) mv "$doctor_state/lightxdm/install-choices" "$doctor_dir/x-case-choices" ;;
    unreadable) install -m000 /dev/null "$doctor_home/.xserverrc" ;;
    X | Xorg) cp "$STUB_BIN/X" "$doctor_nox_bin/$doc_x_case" ;;
    xserverrc) printf '#!/bin/sh\nexec /opt/other-server "$@"\n' >"$doctor_home/.xserverrc" ;;
  esac
  doc_rc=0
  doc_out="$(DOCTOR_PATH="$doctor_nox_bin" run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
  doc_ra_rc=0
  doc_ra_out="$(DOCTOR_PATH="$doctor_nox_bin" run_doctor_cmd --resume-autostart --dry-run 2>&1)" || doc_ra_rc=$?
  rm -f "$doctor_nox_bin/"{X,Xorg} "$doctor_home/.xserverrc"
  [[ "$doc_x_case" != none-no-choices ]] || mv "$doctor_dir/x-case-choices" "$doctor_state/lightxdm/install-choices"
  case "$doc_x_case" in
    none* | unreadable)
      [[ $doc_rc -eq 1 && "$doc_out" == *"X11 starter: FAIL (X server not found — install xorg-server)"* && "$doc_out" != *"Session launcher: ok"* &&
        $doc_ra_rc -eq 1 && ( "$doc_x_case" == none-no-choices || "$doc_ra_out" == *"X server not found (normally provided by xorg-server)."* ) ]]
      ;;
    *)
      [[ $doc_rc -eq 0 && "$doc_out" == *"Session launcher: ok"* && "$doc_out" == *"Doctor: PASS"* && $doc_ra_rc -eq 0 ]]
      ;;
  esac || {
    doctor_ok=0
    doctor_report+=" x-server($doc_x_case) rc=$doc_rc out=[$doc_out] resume rc=$doc_ra_rc out=[$doc_ra_out];"
  }
done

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
assert d["warnings"] == sum(1 for c in d["checks"] if c["status"] == "warn")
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
if [[ $EUID -ne 0 ]]; then
  : >"$doctor_home/.config/lightxdm/no-autostart"
  mv "$doctor_nox_bin/startx" "$doctor_dir/startx"
  doc_rc=0
  doc_out="$(DOCTOR_PATH="$doctor_nox_bin" run_doctor_cmd --resume-autostart 2>&1)" || doc_rc=$?
  mv "$doctor_dir/startx" "$doctor_nox_bin/startx"
  if [[ $doc_rc -ne 1 || "$doc_out" != *"Active launcher fails its check"*"--recover"* ||
    ! -f "$doctor_home/.config/lightxdm/no-autostart" ]]; then
    doctor_ok=0
    doctor_report+=" resume non-executable Wayland launcher rc=$doc_rc out=[$doc_out];"
  fi
fi

# Invalid bash syntax in ~/.wayland-session
reset_doctor_gnome_fixture
printf '#!/usr/bin/env bash\nif true; then\nexec /usr/bin/gnome-session\n' >"$doctor_home/.wayland-session"
chmod 755 "$doctor_home/.wayland-session"
doc_rc=0
doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 1 || "$doc_out" != *"Session syntax: FAIL (Invalid Bash syntax in $doctor_home/.wayland-session: "*" — inspect or restore with: $CMD_INSTALL --recover)"* ]]; then
  doctor_ok=0
  doctor_report+=" bad-syntax rc=$doc_rc out=[$doc_out];"
fi
# --recover would stop on a missing program and on a broken user template, so the row does not name it there.
mv "$doctor_root/usr/bin/gnome-session" "$doctor_root/usr/bin/gnome-session.away"
doc_out="$(run_doctor_cmd --doctor 2>&1)" || true
mv "$doctor_root/usr/bin/gnome-session.away" "$doctor_root/usr/bin/gnome-session"
mkdir -p "$doctor_home/.config/lightxdm"
cp "$doctor_home/.wayland-session" "$doctor_home/.config/lightxdm/.wayland-session-gnome"
doc_tmpl_out="$(run_doctor_cmd --doctor 2>&1)" || true
rm "$doctor_home/.config/lightxdm/.wayland-session-gnome"
if [[ "$doc_out" != *"Session syntax: FAIL (Invalid Bash syntax in "* || "$doc_out" == *"--recover"* ||
  "$doc_tmpl_out" != *"Session syntax: FAIL (Invalid Bash syntax in "*"move the user template aside: "* || "$doc_tmpl_out" == *"--recover"* ]]; then
  doctor_ok=0
  doctor_report+=" bad-syntax-no-recover missing program=[$doc_out] broken template=[$doc_tmpl_out];"
fi
if [[ $EUID -ne 0 ]]; then
  doc_rec_out="$(run_doctor_cmd --recover 2>&1)" || true
  doc_out="$(run_doctor_cmd --doctor 2>&1)" || true
  if [[ "$doc_out" != *"Session checks: ok (syntax and command verified for $doctor_home/.wayland-session)"* ]]; then
    doctor_ok=0
    doctor_report+=" bad-syntax-recovered recover=[$doc_rec_out] doctor=[$doc_out];"
  fi
fi

# A launcher with no session command needs home recovery.
reset_doctor_gnome_fixture
printf '#!/bin/bash\n' >"$doctor_home/.wayland-session"
doc_rc=0
doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
doc_fix_rc=0
doc_fix_out="$(run_doctor_cmd --fix --dry-run 2>&1)" || doc_fix_rc=$?
if [[ $doc_rc -ne 1 || "$doc_out" != *"Session command: FAIL (No session command in $doctor_home/.wayland-session — inspect or restore with: $CMD_INSTALL --recover)"* ||
  "$doc_out" == *"Session checks: ok"* || $doc_fix_rc -ne 0 ||
  "$doc_fix_out" != *"Recovering lightXDM home session for de=gnome (dry run; no files changed)"* ]]; then
  doctor_ok=0
  doctor_report+=" empty-wayland-launcher rc=$doc_rc out=[$doc_out] fix rc=$doc_fix_rc out=[$doc_fix_out];"
fi

# Missing Wayland session binary
reset_doctor_gnome_fixture
rm -f "$doctor_root/usr/bin/gnome-session"
doc_rc=0
doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 1 || "$doc_out" != *"Session command: FAIL (Missing command: /usr/bin/gnome-session (normally provided by gnome-session). Install gnome-session and re-run.)"* ]]; then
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

# A zshenv file that sets ZDOTDIR sends zsh to another .zprofile, which this shell cannot see unless it is exported.
for doc_zshenv in 'ZDOTDIR=~/.config/zsh' '  typeset -g ZDOTDIR=~/.config/zsh' 'export ZDOTDIR=~/.config/zsh' $'ZDOTDIR=~\nZDOTDIR=~/.config/zsh'; do
  for doc_zshenv_file in "$doctor_home/.zshenv" "$doctor_dir/etc-zshenv"; do
    printf '%s\n' '# zsh environment' "$doc_zshenv" >"$doc_zshenv_file"
    doc_rc=0
    doc_out="$(FAKE_SHELL=/usr/bin/zsh ZSHENV_FILE="$doctor_dir/etc-zshenv" run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
    doc_env_out="$(ZDOTDIR="$doctor_home" FAKE_SHELL=/usr/bin/zsh ZSHENV_FILE="$doctor_dir/etc-zshenv" run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
    rm -f -- "$doc_zshenv_file"
    if [[ $doc_rc -ne 0 || "$doc_env_out" != *"Login shell auto-start: ok (/usr/bin/zsh via ~/.zprofile)"* ||
      "$doc_out" != *"Login shell auto-start: WARN ($doc_zshenv_file sets ZDOTDIR, so zsh reads another .zprofile than ~/.zprofile — export ZDOTDIR in that file, log in again, then run: $CMD_INSTALL --setup-shell zsh)"* ]]; then
      doctor_ok=0
      doctor_report+=" zshenv-zdotdir ($doc_zshenv_file: $doc_zshenv) rc=$doc_rc out=[$doc_out] env=[$doc_env_out];"
    fi
  done
done
# One that does not set it, or sets it to the home folder, leaves zsh with ~/.zprofile.
for doc_zshenv in $'# ZDOTDIR=~/.config/zsh\nexport EDITOR=vim' 'ZDOTDIR=~' 'ZDOTDIR=~/' "export ZDOTDIR=\"\$HOME\" # here" \
  "ZDOTDIR=\${ZDOTDIR:-\$HOME}" "ZDOTDIR=\${ZDOTDIR:=~}"; do
  printf '%s\n' "$doc_zshenv" >"$doctor_home/.zshenv"
  doc_rc=0
  doc_out="$(FAKE_SHELL=/usr/bin/zsh run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
  rm -f -- "$doctor_home/.zshenv"
  if [[ $doc_rc -ne 0 || "$doc_out" != *"Login shell auto-start: ok (/usr/bin/zsh via ~/.zprofile)"* ]]; then
    doctor_ok=0
    doctor_report+=" zshenv-no-zdotdir ($doc_zshenv) rc=$doc_rc out=[$doc_out];"
  fi
done

mkdir -p "$doctor_home/.config/fish"
bash "$REPO_ROOT/install.sh" --shell-snippet fish >"$doctor_home/.config/fish/config.fish"
doc_rc=0
doc_out="$(FAKE_SHELL=/usr/bin/fish run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 0 || "$doc_out" != *"Login shell auto-start: ok (/usr/bin/fish via ~/.config/fish/config.fish)"* ]]; then
  doctor_ok=0
  doctor_report+=" valid-fish rc=$doc_rc out=[$doc_out];"
fi

# A syntax error in the login file of zsh or fish is named in that shell's own words, with or without lightXDM's block and through
# a link; a sound file, a file zsh does not read and a machine without the shell get no such row.
for doc_syntax in "zsh|.zprofile|if true; then|runs nothing from there on" \
  "fish|.config/fish/config.fish|if [ -f ~/.bashrc ]; then|runs nothing of the file"; do
  IFS='|' read -r doc_syntax_shell doc_syntax_rel doc_syntax_line doc_syntax_effect <<<"$doc_syntax"
  command -v "$doc_syntax_shell" >/dev/null 2>&1 || continue
  doc_syntax_file="$doctor_home/$doc_syntax_rel"
  doc_syntax_parse=("$doc_syntax_shell" -f -n)
  [[ "$doc_syntax_shell" != fish ]] || doc_syntax_parse=(fish --no-config -n)
  for doc_syntax_form in own block link sound helper unread no-shell; do
    [[ "$doc_syntax_form" != unread || "$doc_syntax_shell" == zsh ]] || continue
    reset_doctor_gnome_fixture
    mkdir -p "$doctor_home/.config/fish"
    [[ "$doc_syntax_form" != block ]] || FAKE_SHELL="/usr/bin/$doc_syntax_shell" run_doctor_cmd --setup-shell "$doc_syntax_shell" >/dev/null 2>&1
    if [[ "$doc_syntax_form" == sound ]]; then
      bash "$REPO_ROOT/install.sh" --shell-snippet "$doc_syntax_shell" >"$doc_syntax_file"
    else
      printf '%s\n' "$doc_syntax_line" >>"$doc_syntax_file"
    fi
    if [[ "$doc_syntax_form" == link ]]; then
      mv -- "$doc_syntax_file" "$doctor_home/linked-login-file"
      ln -s -- "$doctor_home/linked-login-file" "$doc_syntax_file"
    fi
    [[ "$doc_syntax_form" != helper ]] || printf 'if true; then\n' >"$doctor_home/.gpg-agent-gnome"
    [[ "$doc_syntax_form" != unread ]] || printf 'ZDOTDIR=~/.config/zsh\n' >"$doctor_home/.zshenv"
    doc_syntax_path=""
    [[ "$doc_syntax_form" != no-shell ]] || doc_syntax_path="$doctor_nox_bin"
    doc_rc=0
    doc_out="$(DOCTOR_PATH="$doc_syntax_path" FAKE_SHELL="/usr/bin/$doc_syntax_shell" run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
    doc_syntax_got="$(grep '^Shell syntax:' <<<"$doc_out")" || :
    doc_syntax_err="$(LC_ALL=C "${doc_syntax_parse[@]}" "$doc_syntax_file" 2>&1)" || :
    doc_syntax_want="Invalid $doc_syntax_shell syntax in $doc_syntax_file: ${doc_syntax_err//$'\n'/ } — repair the line it names; until then $doc_syntax_shell $doc_syntax_effect)"
    case "$doc_syntax_form" in
      sound | unread | no-shell) doc_syntax_want="" ;;
      helper)
        # One row for both: --recover repairs the first file and not the second.
        [[ "$doc_syntax_got" != "Shell syntax: FAIL (Invalid Bash syntax in $doctor_home/.gpg-agent-gnome: "*" — inspect or restore with: $CMD_INSTALL --recover; $doc_syntax_want" ]] ||
          doc_syntax_got="$doc_syntax_want"
        ;;
      *) doc_syntax_want="Shell syntax: FAIL ($doc_syntax_want" ;;
    esac
    if [[ "$doc_syntax_got" != "$doc_syntax_want" || ( -n "$doc_syntax_want" && ( $doc_rc -ne 1 || -z "$doc_syntax_err" ) ) ||
      ( "$doc_syntax_form" == block && "$doc_out" != *"Doctor: FAIL (1 issue(s)"* ) ]]; then
      doctor_ok=0
      doctor_report+=" syntax-$doc_syntax_shell-$doc_syntax_form rc=$doc_rc want=[$doc_syntax_want] out=[$doc_out];"
    fi
  done
done
reset_doctor_gnome_fixture
mkdir -p "$doctor_home/.config/fish"

# A start block of the user's own is not cleared by a second one: the advice names the file and what to remove first. For
# bash nothing has to go first, as --recover replaces the whole file and keeps the present one.
printf 'eval "exec startx"\n' | tee "$doctor_home/.zprofile" "$doctor_home/.config/fish/config.fish" >"$doctor_home/.bash_profile"
for doc_ambiguous in "zsh|~/.zprofile — remove your own TTY1 start block there, or move your own code that names startx (such as a function) to another file, then run: $CMD_INSTALL --setup-shell zsh)" \
  "fish|~/.config/fish/config.fish — remove your own TTY1 start block there, or move your own code that names startx (such as a function) to another file, then run: $CMD_INSTALL --setup-shell fish)" \
  "bash|~/.bash_profile — it holds a start block of your own, code of your own that lightXDM cannot follow (such as a function), or a changed line inside lightXDM's block; restore with: $CMD_INSTALL --recover (it keeps the present file beside the new one, so you can copy your own lines back))"; do
  doc_rc=0
  doc_out="$(FAKE_SHELL="/usr/bin/${doc_ambiguous%%|*}" run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
  if [[ $doc_rc -ne 1 || "$doc_out" != *"Login shell auto-start: FAIL (/usr/bin/${doc_ambiguous%%|*}: ambiguous TTY1 trigger in ${doc_ambiguous#*|}"* ||
    "$doc_out" == *"--shell-snippet"* ]]; then
    doctor_ok=0
    doctor_report+=" ambiguous-${doc_ambiguous%%|*} rc=$doc_rc out=[$doc_out];"
  fi
done
# One that never runs what starts the saved desktop is named with the way to lightXDM's block, for each shell and behind a link: the
# login would start another desktop or none. What a comment names is not run, but a # inside quotes starts none. Without a saved
# desktop there is nothing to compare.
for doc_own in 'gnome|zsh||exec startx|~/.wayland-session' 'gnome|fish||# exec ~/.wayland-session\nexec startx|~/.wayland-session' \
  'gnome|bash||exec startx|~/.wayland-session' 'gnome|zsh|link|exec startx|~/.wayland-session' \
  'gnome|bash|link|exec startx|~/.wayland-session' 'xfce|zsh||exec ~/.wayland-session # startx is for TTY2|startx' \
  'gnome|zsh||exec ~/.wayland-session|' 'gnome|bash|link|exec ~/.wayland-session|' 'xfce|fish||echo " # X "; exec startx|' '|zsh||exec ~/.wayland-session|'; do
  IFS='|' read -r doc_own_de doc_own_shell doc_own_link doc_own_lines doc_own_runs <<<"$doc_own"
  reset_doctor_gnome_fixture
  mkdir -p "$doctor_home/.config/fish"
  printf 'de=%s\nno_packages=1\n' "$doc_own_de" >"$doctor_state/lightxdm/install-choices"
  [[ -n "$doc_own_de" ]] || rm -f -- "$doctor_state/lightxdm/install-choices"
  case "$doc_own_shell" in
    bash) doc_own_rel=.bash_profile ;;
    zsh) doc_own_rel=.zprofile ;;
    fish) doc_own_rel=.config/fish/config.fish ;;
  esac
  rm -f -- "$doctor_home/$doc_own_rel"
  [[ -z "$doc_own_link" ]] || ln -s -- "$doctor_home/linked-login-file" "$doctor_home/$doc_own_rel"
  printf '%b\n' "$doc_own_lines" >"$doctor_home/$doc_own_rel"
  case "$doc_own_shell$doc_own_link" in
    bash*) doc_own_way="restore lightXDM's with: $CMD_INSTALL --recover (it keeps the present file beside the new one)" ;;
    *link) doc_own_way="remove any TTY1 start block of your own from the file behind the link, then add the output of '$CMD_INSTALL --shell-snippet $doc_own_shell' there (or replace the link with a real file or folder and run '$CMD_INSTALL --setup-shell $doc_own_shell')" ;;
    *) doc_own_way="remove that block, then run '$CMD_INSTALL --setup-shell $doc_own_shell'" ;;
  esac
  doc_own_want="ok (/usr/bin/$doc_own_shell via ~/$doc_own_rel${doc_own_link:+, behind a link that lightXDM does not change})"
  [[ -z "$doc_own_runs" ]] ||
    doc_own_want="FAIL (/usr/bin/$doc_own_shell: ~/$doc_own_rel — your own start block there never runs $doc_own_runs, which starts $doc_own_de; $doc_own_way)"
  doc_rc=0
  doc_out="$(FAKE_SHELL="/usr/bin/$doc_own_shell" run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
  if [[ $'\n'"$doc_out"$'\n' != *$'\n'"Login shell auto-start: $doc_own_want"$'\n'* || ( -n "$doc_own_runs" && $doc_rc -ne 1 ) ]]; then
    doctor_ok=0
    doctor_report+=" own-block ($doc_own) rc=$doc_rc want=[$doc_own_want] out=[$doc_out];"
  fi
done
reset_doctor_gnome_fixture
mkdir -p "$doctor_home/.config/fish"
# The start block of v1.1.0 with lines of the user's own after it, also ones that name startx, still starts the desktop: --doctor passes it and --fix goes on.
write_v110_bash_profile "$doctor_home/.bash_profile"
printf 'export EDITOR=vim\nalias sx=startx\nll() {\n  ls -l\n}\n' >>"$doctor_home/.bash_profile"
doc_rc=0
doc_out="$(FAKE_SHELL=/usr/bin/bash run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
doc_fix_rc=0
doc_fix_out="$(FAKE_SHELL=/usr/bin/bash run_doctor_cmd --fix --dry-run 2>&1)" || doc_fix_rc=$?
if [[ $doc_rc -ne 0 || "$doc_out" != *"Login shell auto-start: ok (/usr/bin/bash via ~/.bash_profile)"* ||
  $doc_fix_rc -ne 0 || "$doc_fix_out" == *ERROR* || "$(head -n 1 "$doctor_home/.bash_profile")" != '# shellcheck shell=bash'* ]]; then
  doctor_ok=0
  doctor_report+=" v110-own-line rc=$doc_rc out=[$doc_out] fix_rc=$doc_fix_rc fix=[$doc_fix_out];"
fi
doc_tcsh="$doctor_root/usr/bin/tcsh"
install -m755 /dev/null "$doc_tcsh"
doc_out="$(FAKE_SHELL="$doc_tcsh" run_doctor_cmd --doctor 2>&1)" || :
if [[ "$doc_out" != *"Login shell auto-start: WARN ($doc_tcsh does not read ~/.bash_profile — verify TTY1 auto-start block per \"Other login shells\" in $REPO_ROOT/docs/startx-autologin.md)"* ]] ||
  ! grep -Eq '^#+ Other login shells$' "$REPO_ROOT/docs/startx-autologin.md"; then
  doctor_ok=0
  doctor_report+=" other-shell-heading out=[$doc_out];"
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
doc_wrapper_hint="suspect the session wrapper (disable it: $(move_aside_cmd "$doc_wrapper" .off)); "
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
  "$doc_out" != *"Nothing to fix for de=gnome (dry run); what --fix does not repair is listed by: $CMD_INSTALL --doctor"* ]]; then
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
# --doctor fails "Auto-start pause" and offers --resume-autostart; each repair removes only the marker link.
reset_doctor_gnome_fixture
: >"$doctor_dir/real-no-autostart"
ln -s "$doctor_dir/real-no-autostart" "$doctor_home/.config/lightxdm/no-autostart"
doc_rc=0
doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 1 || "$doc_out" != *"Auto-start pause: FAIL"* ||
  "$doc_out" != *"then resume: rm ~/.config/lightxdm/no-autostart (or: $CMD_INSTALL --resume-autostart, which checks the launcher first))"* ]]; then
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

for doc_pause_op in --resume-autostart --fix --recover; do
  doc_marker="$doctor_home/.config/lightxdm/no-autostart"
  [[ -L "$doc_marker" ]] || ln -s "$doctor_dir/real-no-autostart" "$doc_marker"
  doc_rc=0 doc_live_rc=0
  doc_out="$(run_doctor_cmd "$doc_pause_op" --dry-run 2>&1)" || doc_rc=$?
  doc_dry_link="$(readlink -- "$doc_marker" || true)"
  doc_live_out="$(run_doctor_cmd "$doc_pause_op" 2>&1)" || doc_live_rc=$?
  if [[ $doc_rc -eq 0 && $doc_live_rc -eq 0 && "$doc_out" == *"Remove auto-start pause marker: $doc_marker"* &&
    "$doc_dry_link" == "$doctor_dir/real-no-autostart" && ! -L "$doc_marker" && -f "$doc_dry_link" &&
    ! -s "$doc_dry_link" && ! -e "$doctor_dir/sudo.log" ]]; then
    pass "$doc_pause_op unlinks a live pause marker and preserves its target"
  else
    fail "$doc_pause_op linked pause marker (rc=$doc_rc/$doc_live_rc, dry=$doc_out, live=$doc_live_out)"
  fi
done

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
      x11 | x11-nodesk | plasma | gnome) rm -f "$doc_pause_home/.wayland-session" ;;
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
      # --resume-autostart stops when no desktop is saved, so the row does not offer it then.
      doc_pause_resume_alt=" (or: $CMD_INSTALL --resume-autostart, which checks the launcher first)"
      [[ $doc_pause_branch != *-nodesk ]] || doc_pause_resume_alt=""
      printf -v doc_pause_want 'Auto-start pause: FAIL (~/.config/lightxdm/no-autostart disables TTY1 auto-start and %s is not writable — first fix permissions on %s (chmod u+rwx -- %q); %s, then resume: rm ~/.config/lightxdm/no-autostart%s)' \
        "${doc_pause_marker%/*}" "${doc_pause_marker%/*}" "${doc_pause_marker%/*}" "$doc_pause_log" "$doc_pause_resume_alt"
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
  local out="" err="" rc=0 head_line="" snap_before="" snap_after="" extra_case="" tool="" paused=0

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
# Without a file it only takes the last line of a pipe.
[[ $# -le 2 ]] || printf '%s\n' "$*" >>"$SL_TAIL_LOG"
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
  # (marker 1700000100, window 60 => since = 1700000100 - 60 - 30 = 1700000010, until = 1700000105).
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
    "$(<"$jctl_log")" != "--no-pager -o short-iso -t lightxdm _UID=$EUID --since @1700000010 --until @1700000105" ||
    "$head_line" != "Session log: journalctl -t lightxdm ("*"2023-11-14T22:13:30Z..2023-11-14T22:15:05Z"*"crash window 60s)" ||
    "$out" != *$'\n'"STUB_JOURNAL: --no-pager -o short-iso -t lightxdm _UID=$EUID --since @1700000010 --until @1700000105" ]]; then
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
    "$(<"$jctl_log")" != "--user --no-pager --since @1700000140 --until @1700000205" ||
    "$head_line" != "Session log: journalctl --user ("*"2023-11-14T22:15:40Z..2023-11-14T22:16:45Z"*"crash window 30s)" ||
    "$out" != *$'\n'"STUB_JOURNAL: --user --no-pager --since @1700000140 --until @1700000205" ]]; then
    echo "(b1) plasma failed: rc=$rc jctl=[$(<"$jctl_log")] head=[$head_line] err=[$err]"
    return 1
  fi

  # The symlink's own timestamp anchors the crash, independently of its target.
  mv -- "$home/.config/lightxdm/no-autostart" "$root/pause-target"
  touch -d '@1700000000' "$root/pause-target"
  ln -s "$root/pause-target" "$home/.config/lightxdm/no-autostart"
  touch -h -d '@1700000200' "$home/.config/lightxdm/no-autostart"
  run_sl --session-log
  if [[ $rc -ne 0 || -n "$err" || "$(<"$jctl_log")" != "--user --no-pager --since @1700000140 --until @1700000205" ]]; then
    echo "(b1 link) rc=$rc jctl=[$(<"$jctl_log")] head=[$head_line] err=[$err]"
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
    "$(<"$jctl_log")" != "--user --no-pager --since @1700000240 --until @1700000305" ||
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

  # (c4) --recover --de xfce leaves a Wayland desktop saved but puts Xfce's ~/.xinitrc in place.
  printf 'xorg-current-line\n' >"$xdg_data/xorg/Xorg.0.log"
  for extra_case in plasma gnome budgie; do
    printf 'de=%s\nno_packages=1\n' "$extra_case" >"$state/lightxdm/install-choices"
    run_sl --session-log
    if [[ $rc -ne 0 || -s "$sudo_log" || -s "$jctl_log" || -n "$err" ||
      "$(<"$tail_log")" != "-n 50 -- $xdg_data/xorg/Xorg.0.log" || "$out" != *$'\n'"xorg-current-line" ]]; then
      echo "(c4) Xfce recovery with $extra_case saved failed: rc=$rc out=[$out] err=[$err]"
      return 1
    fi
  done

  # startx alone does not make a saved Wayland desktop an X11 session.
  rm -f -- "$home/.xinitrc"
  run_sl --session-log
  if [[ $rc -ne 1 || -s "$sudo_log" || -s "$jctl_log" || -s "$tail_log" || -n "$out" ||
    "$err" != *"No session log source applies"* || "$err" != *"--session-journal on"* ]]; then
    echo "(c5) Budgie without a launcher failed: rc=$rc out=[$out] err=[$err]"
    return 1
  fi

  # (c6) A start script of the user's own can call the saved desktop by another name.
  for extra_case in gnome:gnome-classic plasma:plasmawayland; do
    printf 'de=%s\nno_packages=1\n' "${extra_case%:*}" >"$state/lightxdm/install-choices"
    printf '%s\n' '#!/bin/bash' "export DESKTOP_SESSION=${extra_case#*:}" 'exec my-session' >"$home/.wayland-session"
    chmod 755 "$home/.wayland-session"
    run_sl --session-log
    if [[ $rc -ne 0 || "$(<"$jctl_log")" != "--user "* || -n "$err" ]]; then
      echo "(c6) $extra_case failed: rc=$rc out=[$out] err=[$err] jctl=[$(<"$jctl_log")]"
      return 1
    fi
  done

  # After a recovery to another Wayland desktop its launcher decides: Budgie writes to no journal, Plasma to the user's.
  for extra_case in gnome:budgie xfce:plasma; do
    printf 'de=%s\nno_packages=1\n' "${extra_case%:*}" >"$state/lightxdm/install-choices"
    install -m755 "$REPO_ROOT/dotfiles/.wayland-session-${extra_case#*:}" "$home/.wayland-session"
    run_sl --session-log
    if [[ "$extra_case" == *:plasma ]]; then
      [[ $rc -eq 0 && "$(<"$jctl_log")" == "--user "* && -z "$err" ]]
    else
      [[ $rc -eq 1 && ! -s "$jctl_log" && "$err" == *"No session log source applies"* ]]
    fi || {
      echo "(c6) $extra_case failed: rc=$rc out=[$out] err=[$err] jctl=[$(<"$jctl_log")]"
      return 1
    }
  done

  # (c7) Sway under uwsm crashed, and an older ~/.xinitrc and its log are still there. Sway's launcher, here a link into a
  # dotfiles folder, was switched off after the pause: the user journal. One that was off before the pause leaves the crash
  # to Xfce, and without a pause the next login starts Xfce as well.
  cp "$REPO_ROOT/dotfiles/.xinitrc-xfce" "$home/.xinitrc"
  printf 'de=sway\nno_packages=1\n' >"$state/lightxdm/install-choices"
  rm -- "$home/.wayland-session"
  printf '#!/bin/bash\nexec uwsm start -- sway\n' >"$home/sway-session"
  chmod 755 "$home/sway-session"
  ln -s sway-session "$home/.wayland-session"
  paused="$(stat -c %Z -- "$home/.wayland-session")"
  sleep 1
  chmod a-x "$home/.wayland-session"
  : >"$home/.config/lightxdm/no-autostart"
  for extra_case in "@$paused" '+1 hour' none; do
    if [[ "$extra_case" == none ]]; then
      rm -- "$home/.config/lightxdm/no-autostart"
    else
      touch -d "$extra_case" "$home/.config/lightxdm/no-autostart"
    fi
    run_sl --session-log
    if [[ "$extra_case" == @* ]]; then
      [[ "$(<"$jctl_log")" == "--user --no-pager --since @$((paused - 60)) --until @$((paused + 5))" && ! -s "$tail_log" ]]
    else
      [[ ! -s "$jctl_log" && "$(<"$tail_log")" == "-n 50 -- "*"$xdg_data/xorg/Xorg.0.log" ]]
    fi && [[ $rc -eq 0 && -z "$err" ]] || {
      echo "(c7) pause at $extra_case failed: rc=$rc out=[$out] err=[$err] jctl=[$(<"$jctl_log")] tail=[$(<"$tail_log")]"
      return 1
    }
  done

  # (d) No marker gives the current-boot form (-b -n 50 for journalctl; last 50 lines for Xorg.0.log)
  reset_sl_home
  printf 'de=gnome\nno_packages=1\n' >"$state/lightxdm/install-choices"
  : >"$home/.config/lightxdm/session-journal"
  run_sl --session-log
  if [[ $rc -ne 0 || -s "$sudo_log" || -s "$tail_log" || -n "$err" ||
    "$(<"$jctl_log")" != "--no-pager -o short-iso -t lightxdm _UID=$EUID -b -n 50" ||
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
# --update, which refuses while a switch to another desktop is unfinished, is not named then.
printf 'de=i3\nupdate=0\n' >"$doctor_state/lightxdm/install-pending"
doc_switch_out="$(run_doctor_cmd --doctor 2>&1)" || true
rm "$doctor_state/lightxdm/install-pending"
if [[ "$doc_out" != *"exists — restore with: $doctor_update_cmd or $CMD_INSTALL --pam-only --de gnome)"* ||
  "$doc_switch_out" != *"exists — restore with: $CMD_INSTALL --pam-only --de gnome)"* ]]; then
  doctor_ok=0
  doctor_report+=" pacnew-replaced-switch out=[$doc_switch_out] without the marker=[$doc_out];"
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
auth       [default=ignore]   pam_gnome_keyring.so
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
auth       [default=ignore]   pam_gnome_keyring.so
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

# GNOME session-type PAM block gated on another user fails with that user's name and the --pam-only fix
reset_doctor_gnome_fixture
sed -i 's/user != testuser/user != otheruser/' "$doctor_etc/pam.d/login"
doc_rc=0
doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 1 ||
  "$doc_out" != *"PAM GNOME session type: FAIL (configured for otheruser ($doctor_etc/lightxdm/gnome-session-type.conf) — rewrite for testuser with: "*"install.sh --pam-only --de gnome)"* ||
  "$doc_out" != *"Doctor: FAIL (1 issue(s) found above)"* ]]; then
  doctor_ok=0
  doctor_report+=" other-user-gnome-block rc=$doc_rc out=[$doc_out];"
fi
doc_rc=0
doc_js_other_gnome="$(run_doctor_cmd --doctor --json 2>"$doctor_dir/doc_js_other_gnome.err")" || doc_rc=$?
if [[ $doc_rc -ne 1 || -s "$doctor_dir/doc_js_other_gnome.err" ]] ||
  ! JSON_OUT="$doc_js_other_gnome" PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
d = json.loads(os.environ["JSON_OUT"])
assert d["healthy"] is False and d["status"] == "fail", d
assert d["issues"] == 1 and d["warnings"] == 0, d
checks = {c["name"]: c for c in d["checks"]}
assert checks["PAM GNOME session type"]["status"] == "fail", checks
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
# without a saved desktop --fix cannot run, so the hint names the install, which records it as well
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
if [[ $doc_rc -ne 1 || "$doc_out" != *"Display managers: FAIL (lightdm enabled — disable with: $CMD_INSTALL --de <id> (the install records each one for uninstall.sh))"* ]]; then
  doctor_ok=0
  doctor_report+=" no-de-dm-install-hint rc=$doc_rc out=[$doc_out];"
fi
# An enabled sddm.service whose unit file is linked in from outside the unit path (systemctl enable /path for a WantedBy=
# unit, no display-manager.service): the hand command links it back after the disable.
reset_doctor_gnome_fixture
mkdir -p "$doctor_dir/opt"
printf '[Service]\nExecStart=/usr/bin/sddm --patched\n[Install]\nWantedBy=graphical.target\n' >"$doctor_dir/opt/sddm.service"
ln -s -- "$doctor_dir/opt/sddm.service" "$doctor_etc/systemd/system/sddm.service"
doc_dm_want="sudo systemctl disable sddm.service && sudo systemctl link -- $doctor_dir/opt/sddm.service"
doc_rc=0
doc_out="$(SYSTEMD_UNIT_DIRS="$doctor_etc/systemd/system" FAKE_SDDM_STATE=enabled run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 1 || "$doc_out" != *"Display managers: FAIL (sddm enabled — disable with: $CMD_INSTALL --fix (or: $doc_dm_want))"* ]]; then
  doctor_ok=0
  doctor_report+=" linked-dm-hand-hint rc=$doc_rc out=[$doc_out];"
fi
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

# enable-autologin.sh finds no keyring rule to warn about here, so the warning must come from the pam_expected
# that doctor_check_pam shares with doctor_check_boot
printf '#%%PAM-1.0\nauth include system-local-login\nsession include system-local-login\n' >"$doctor_etc/pam.d/login"
doc_rc=0
doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 1 ||
  "$doc_out" != *"Autologin: WARN (enabled for testuser while PAM keyring is configured; autologin leaves keyring locked — disable with: $CMD_AUTOLOGIN --disable)"* ]]; then
  doctor_ok=0
  doctor_report+=" autologin-recorded-keyring rc=$doc_rc out=[$doc_out];"
fi

# Autologin with no PAM keyring configured: OK for a plain account, WARN for a homed one
rm -f "$doctor_etc/lightxdm/pam-keyring"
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
  "$doc_out" != *"Autologin: FAIL (enabled for missinguser — autologin account 'missinguser' does not exist; TTY1 cannot log in — disable with: $CMD_AUTOLOGIN --disable)"* ||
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
    f"TTY1 cannot log in — disable with: {os.environ['EXP_CMD']} --disable"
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

doc_preset_dir="$doctor_etc/getty@tty1.service.d"
for doc_preset_case in "missinguser|2|FAIL|does not exist" "oldname|0|FAIL|does not match passwd entry 'newname'" \
  "nologinuser|0|FAIL|has non-interactive shell '/usr/bin/nologin'" \
  "gituser|0|FAIL|has non-interactive shell '/usr/bin/git-shell'" "missinguser|3|WARN|" "testuser|0|ok|"; do
  IFS='|' read -r doc_user doc_getent_rc doc_level doc_problem <<<"$doc_preset_case"
  cat >"$doc_preset_dir/lightxdm-autologin.conf" <<EOF
[Service]
ExecStart=
ExecStart=-/usr/bin/agetty --skip-login -o '-- $doc_user' --noclear %I \$TERM
EOF
  doc_detail="disabled (TTY1 asks only for the password of $doc_user)"
  doc_want_rc=0
  if [[ "$doc_level" == FAIL ]]; then
    doc_detail="disabled — preset user '$doc_user' $doc_problem, so TTY1 cannot log it in; repair the account or switch the preset user on again with: $CMD_AUTOLOGIN --preset-user <username>"
    doc_want_rc=1
  elif [[ "$doc_level" == WARN ]]; then
    doc_detail="disabled — could not verify preset user '$doc_user' (getent exited 3)."
  fi
  doc_rc=0 doc_js_rc=0
  doc_out="$(DOCTOR_GETENT_FAIL_USER=missinguser DOCTOR_GETENT_FAIL_RC="$doc_getent_rc" run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
  doc_js_out="$(DOCTOR_GETENT_FAIL_USER=missinguser DOCTOR_GETENT_FAIL_RC="$doc_getent_rc" run_doctor_cmd --doctor --json)" || doc_js_rc=$?
  if [[ $doc_rc -eq $doc_want_rc && $doc_js_rc -eq $doc_want_rc && "$doc_out" == *"Autologin: $doc_level ($doc_detail)"* ]] &&
    python3 -B - "$doc_js_out" "$doc_level" "$doc_detail" <<'PY'
import json, sys
d = json.loads(sys.argv[1])
row = next(c for c in d["checks"] if c["name"] == "Autologin")
assert row["status"] == sys.argv[2].lower() and row["detail"] == sys.argv[3], row
assert d["issues"] == int(row["status"] == "fail") and d["warnings"] == int(row["status"] == "warn"), d
PY
  then
    pass "--doctor checks the preset user in text and JSON ($doc_user, $doc_level)"
  else
    fail "--doctor preset user ($doc_user, $doc_level, rc=$doc_rc/$doc_js_rc, out=$doc_out, json=$doc_js_out)"
  fi
done

# Visible wrong-type records tell every reader what is wrong, even with no read permission.
for doc_record_type in directory fifo; do
  reset_doctor_gnome_fixture
  doc_record="$doctor_etc/lightxdm/pam-keyring"
  rm -- "$doc_record"
  if [[ "$doc_record_type" == directory ]]; then
    mkdir -m 000 "$doc_record"
  else
    mkfifo -m 000 "$doc_record"
  fi
  doc_rc=0 doc_status_rc=0
  doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
  doc_status_out="$(run_doctor_cmd --status 2>&1)" || doc_status_rc=$?
  chmod 755 "$doc_record"
  if [[ $doc_rc -eq 1 && $doc_status_rc -eq 0 && ! -e "$doctor_dir/sudo.log" &&
    "$doc_out" == *"PAM keyring state: FAIL ($doc_record is not a regular file)"* &&
    "$doc_status_out" == *"PAM keyring record: $doc_record is not a regular file"* ]]; then
    pass "doctor and status identify a visible non-regular PAM record ($doc_record_type)"
  else
    fail "visible PAM record ($doc_record_type, rc=$doc_rc/$doc_status_rc, doctor=$doc_out, status=$doc_status_out)"
  fi
done

# Root-only unreadable PAM/autologin degrade softly to unknown (needs root)
if [[ $EUID -ne 0 ]]; then
  reset_doctor_gnome_fixture
  chmod 000 "$doctor_etc/pam.d/login" "$doctor_etc/lightxdm/pam-keyring" "$doctor_etc/lightxdm/gnome-session-type.conf" "$doctor_etc/getty@tty1.service.d"
  doc_rc=0
  doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
  chmod 755 "$doctor_etc/getty@tty1.service.d"
  chmod 644 "$doctor_etc/pam.d/login" "$doctor_etc/lightxdm/pam-keyring" "$doctor_etc/lightxdm/gnome-session-type.conf"
  if [[ $doc_rc -ne 0 || -e "$doctor_dir/sudo.log" ||
    "$doc_out" != *"unknown (needs root)"* || "$doc_out" == *"Permission denied"* ]]; then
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
auth       [default=ignore]   pam_gnome_keyring.so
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
  if [[ $doc_rc -ne 0 || -e "$doctor_dir/sudo.log" || -s "$doctor_dir/doc_js_auto2.err" ]] ||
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
assert d["warnings"] == sum(1 for c in d["checks"] if c["status"] == "warn")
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
# directly. With no enabled display manager the no-op --fix preview reports the doctor's invalid-record failure.
# Install/preflight and update previews keep their handover behavior.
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
        invalid-unit:"--fix --dry-run --de gnome":disabled)
          if [[ $dm_rec_rc -ne 1 || "$dm_rec_out" != *"Display managers: FAIL ($dm_rec_case_detail)"* ||
            -e "$doctor_dir/sudo.log" ]]; then
            doctor_ok=0
            doctor_report+=" dm-record-invalid-unit-fix-preview rc=$dm_rec_rc out=[$dm_rec_out];"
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

# --doctor judges records with valid_dm_unit, uninstall.sh with load_dm_state_records, which calls it: both must accept
# the lines before -- and refuse the ones after it
dm_rule_rec="$(mktemp "$doctor_dir/dm_rule_rec.XXXXXX")"
dm_rule_mismatch="$(DM_STATE_FILE="$dm_rule_rec" bash -c '
  source "$1/lib/common.sh" && source "$1/lib/display-managers.sh" &&
    source "$1/lib/uninstall-display-managers.sh" || exit 1
  shift
  printf -v tab "\t"
  want=1
  for line in "$@"; do
    if [[ "$line" == -- ]]; then want=0; continue; fi
    printf "%s\n" "$line" >"$DM_STATE_FILE"
    unit="${line%%"$tab"*}"
    un_ok=0
    if load_dm_state_records && [[ ${#dm_units[@]} -eq 1 && "${dm_units[0]}" == "$unit" ]]; then un_ok=1; fi
    dm_ok=0
    if valid_dm_unit "$unit"; then dm_ok=1; fi
    [[ $un_ok -eq $want && $dm_ok -eq $want ]] ||
      printf " %q:want=%s,doctor=%s,uninstall=%s" "$line" "$want" "$dm_ok" "$un_ok"
  done
' _ "$REPO_ROOT" sddm.service ly@tty1.service Ii.service a:b_c-d.e.service 'a\b.service' \
  $'sddm.service\t/x/sddm.service' -- \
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

# The same failures the pacman hook names appear in the normal doctor rows.
reset_doctor_gnome_fixture
printf 'auth required pam_tally2.so\n' >"$doctor_etc/pam.d/system-local-login"
doc_login_want="$doctor_etc/pam.d/system-local-login needs the module pam_tally2.so, which is not installed."
doc_shell_want="The login shell $doctor_root/removed-shell is missing or not executable."
doc_login_rc=0 doc_login_json_rc=0
doc_login_out="$(FAKE_SHELL="$doctor_root/removed-shell" run_doctor_cmd --doctor 2>&1)" || doc_login_rc=$?
doc_login_json="$(FAKE_SHELL="$doctor_root/removed-shell" run_doctor_cmd --doctor --json 2>"$doctor_dir/login-check.err")" || doc_login_json_rc=$?
if [[ $doc_login_rc -eq 1 && $doc_login_json_rc -eq 1 && ! -s "$doctor_dir/login-check.err" &&
  "$doc_login_out" == *"PAM login: FAIL ($doc_login_want)"* &&
  "$doc_login_out" == *"Login shell auto-start: FAIL ($doc_shell_want)"* ]] &&
  JSON_OUT="$doc_login_json" PAM_WANT="$doc_login_want" SHELL_WANT="$doc_shell_want" python3 -B - <<'PY'
import json, os
checks = json.loads(os.environ["JSON_OUT"])["checks"]
for name, expected in (("PAM login", "PAM_WANT"), ("Login shell auto-start", "SHELL_WANT")):
    assert [row for row in checks if row["name"] == name] == [
        {"name": name, "status": "fail", "detail": os.environ[expected]}
    ]
PY
then
  pass "--doctor reports the hook's missing module and shell in prose and JSON"
else
  fail "--doctor TTY1 login failures: rc=$doc_login_rc/$doc_login_json_rc out=$doc_login_out json=$doc_login_json"
fi

# The row of the start file tells when a program of it cannot open, and stays as it is when all of them can.
reset_doctor_gnome_fixture
cat >"$doctor_bin/ldd" <<'EOF'
#!/usr/bin/env bash
[[ "$1" == -d && ! -e "${0%/*}/ldd-healthy" ]] || exec /usr/bin/ldd "$@"
printf '\tlibgone.so.5 => not found\n'
EOF
printf '#!/usr/bin/env bash\n' | tee "$doctor_root/usr/bin/login" >"$doctor_bin/gnome-shell"
chmod +x "$doctor_bin/"{ldd,gnome-shell} "$doctor_root/usr/bin/login"
doc_programs_ok=1
# --undo-update helps only when a good login is on record and a package changed since then.
mkdir -p "$doctor_dir/updated-bin"
cat >"$doctor_dir/updated-bin/pacman" <<'EOF'
#!/usr/bin/env bash
case "${1:-}" in
  -Q) echo 'mesa 2-1' ;;
  -Sl) echo 'extra mesa 2-1 [installed]' ;;
  *) exec "${0%/*/*}/bin/pacman" "$@" ;;
esac
EOF
chmod +x "$doctor_dir/updated-bin/pacman"
printf '%s\n' '[2026-12-29T12:00:00+0000] [ALPM] transaction completed' \
  '[2026-12-30T12:00:00+0000] [ALPM] upgraded mesa (1-1 -> 2-1)' >"$doctor_dir/updated.log"
for doc_programs_case in broken unchanged updated healthy; do
  doc_programs_want=$'fail\tlogin, bash and gnome-shell need libgone.so.5, which is not installed.'
  doc_programs_good='2026-12-30 11:00Z'
  [[ "$doc_programs_case" != unchanged ]] || doc_programs_good='2026-12-30 13:00Z'
  [[ "$doc_programs_case" == broken ]] ||
    date -d "$doc_programs_good" '+good %s 0f7c0b3e-8a57-4d0e-9a55-0d6b3f2f0c11 gnome-shell' >"$doctor_state/lightxdm/logins"
  if [[ "$doc_programs_case" == updated ]]; then
    doc_programs_want+=" — take the packages back to the last good login with: $CMD_INSTALL --undo-update"
  elif [[ "$doc_programs_case" == healthy ]]; then
    touch "$doctor_bin/ldd-healthy"
    doc_programs_want=$'ok\tsyntax and command verified for '"$doctor_home/.wayland-session"
  fi
  doc_rc=0 doc_json_rc=0
  doc_out="$(PACMAN_LOG_FILE="$doctor_dir/updated.log" DOCTOR_PATH="$doctor_dir/updated-bin:$doctor_bin:/usr/bin:/bin" \
    run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
  doc_json="$(PACMAN_LOG_FILE="$doctor_dir/updated.log" DOCTOR_PATH="$doctor_dir/updated-bin:$doctor_bin:/usr/bin:/bin" \
    run_doctor_cmd --doctor --json 2>/dev/null)" || doc_json_rc=$?
  doc_programs_row="Session checks: ok (${doc_programs_want#*$'\t'})"
  [[ "$doc_programs_case" == healthy ]] || doc_programs_row="Session checks: FAIL (${doc_programs_want#*$'\t'})"
  doc_programs_rc=1
  [[ "$doc_programs_case" != healthy ]] || doc_programs_rc=0
  if [[ $doc_rc -ne $doc_programs_rc || $doc_json_rc -ne $doc_programs_rc || "$doc_out" != *"$doc_programs_row"* ]] ||
    ! JSON_OUT="$doc_json" WANT="$doc_programs_want" python3 -B - <<'PY'
import json, os
checks = json.loads(os.environ["JSON_OUT"])["checks"]
assert [(row["status"], row["detail"]) for row in checks if row["name"].startswith("Session c")] == [
    tuple(os.environ["WANT"].split("\t"))
]
PY
  then
    doc_programs_ok=0
    fail "--doctor with $doc_programs_case programs: rc=$doc_rc/$doc_json_rc out=$doc_out json=$doc_json"
  fi
done
rm "$doctor_bin/"{ldd,ldd-healthy,gnome-shell} "$doctor_root/usr/bin/login"
[[ $doc_programs_ok -eq 0 ]] || pass "--doctor names a program of the start file that cannot open, and --undo-update when it can help, in prose and JSON"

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
# The same rule in the login file itself
sed -i '1a auth sufficient pam_fprintd.so' "$doctor_etc/pam.d/login"
doc_out="$(run_doctor_cmd --doctor 2>&1)" || :
if [[ "$doc_out" != *"PAM password-less login: WARN ($doctor_etc/pam.d/login: pam_fprintd.so "* ]]; then
  doctor_ok=0
  doctor_report+=" pam-pwless-login-itself out=[$doc_out];"
fi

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
auth       [default=ignore]   pam_gnome_keyring.so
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
auth       [default=ignore]   pam_gnome_keyring.so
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
# A session line without force_run skips a TTY login. Expected verdict, then the login file's session rules.
for doc_kw_case in "ok $PAM_KWALLET_SESSION" \
  'ok session optional pam_kwallet5.so auto_start force_run' \
  $'ok -session\t[success=ok default=ignore]\t/usr/lib/security/pam_kwallet5.so force_run' \
  'WARN session optional pam_kwallet5.so auto_start' \
  $'WARN -session\t[success=ok default=ignore]\t/usr/lib/security/pam_kwallet5.so auto_start' \
  'WARN session optional pam_kwallet5.so auto_start # force_run' \
  $'WARN session optional pam_kwallet5.so auto_start\nauth optional pam_kwallet5.so force_run\nsession optional pam_other.so force_run'; do
  printf '#%%PAM-1.0\nauth include system-local-login\n%s\n%s\n' "$PAM_KWALLET_AUTH" "${doc_kw_case#* }" >"$doctor_etc/pam.d/login"
  doc_kw_rc=0
  doc_kw_out="$(run_doctor_cmd --doctor 2>&1)" || doc_kw_rc=$?
  doc_kw_want="PAM keyring: ok ($doctor_etc/pam.d/login)"
  [[ "$doc_kw_case" == ok* ]] ||
    doc_kw_want="PAM keyring: WARN (the pam_kwallet5.so session line in $doctor_etc/pam.d/login has no force_run, so KWallet stays locked after a TTY1 login — add force_run to that line)"
  if [[ $doc_kw_rc -ne 0 || "$(grep '^PAM keyring:' <<<"$doc_kw_out")" != "$doc_kw_want" ]]; then
    doctor_ok=0
    doctor_report+=" pam-kwallet-force-run($doc_kw_case) rc=$doc_kw_rc out=[$doc_kw_out];"
  fi
done
doc_kw_rc=0
doc_kw_out="$(run_doctor_cmd --doctor --json 2>&1)" || doc_kw_rc=$?
if [[ $doc_kw_rc -ne 0 ]] || ! JSON_OUT="$doc_kw_out" PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
d = json.loads(os.environ["JSON_OUT"])
rows = [c for c in d["checks"] if c["name"] == "PAM keyring"]
assert len(rows) == 1 and rows[0]["status"] == "warn" and "add force_run to that line" in rows[0]["detail"], rows
assert d["warnings"] == sum(1 for c in d["checks"] if c["status"] == "warn"), d
PY
then
  doctor_ok=0
  doctor_report+=" pam-kwallet-force-run-js rc=$doc_kw_rc out=[$doc_kw_out];"
fi
# GNOME Keyring unlocks this desktop; KWallet lines beside it are not its keyring.
doc_kw_choices="$(<"$doctor_state/lightxdm/install-choices")"
printf 'de=gnome\nno_packages=1\n' >"$doctor_state/lightxdm/install-choices"
printf 'gnome\n' >"$doctor_etc/lightxdm/pam-keyring"
printf '%s\n' "$PAM_GNOME_KEYRING_AUTH" "$PAM_GNOME_KEYRING_SESSION" >>"$doctor_etc/pam.d/login"
doc_kw_out="$(run_doctor_cmd --doctor 2>&1)" || :
if [[ "$doc_kw_out" != *"PAM keyring: ok ("* ]]; then
  doctor_ok=0
  doctor_report+=" pam-kwallet-force-run-gnome rc=- out=[$doc_kw_out];"
fi
printf '%s\n' "$doc_kw_choices" >"$doctor_state/lightxdm/install-choices"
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

for doc_keyring in on off; do
  reset_doctor_gnome_fixture
  rm -f "$doctor_home/.wayland-session" "$doctor_etc/lightxdm/pam-keyring" "$doctor_etc/lightxdm/gnome-session-type.conf"
  printf 'de=xfce\nno_packages=1\n' >"$doctor_state/lightxdm/install-choices"
  [[ "$doc_keyring" != off ]] || printf 'no_keyring=1\n' >>"$doctor_state/lightxdm/install-choices"
  install -m755 "$REPO_ROOT/dotfiles/.xinitrc-xfce" "$doctor_home/.xinitrc"
  doc_login="$doctor_etc/pam.d/login"
  write_stock_login "$doc_login"
  doc_rc=0
  doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
  if [[ $doc_rc -ne 0 || "$doc_out" == *"PAM login:"* ]]; then
    doctor_ok=0
    doctor_report+=" login-stock(keyring=$doc_keyring) rc=$doc_rc out=[$doc_out];"
  fi

  : >"$doc_login"
  doc_rc=0
  doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
  doc_js_rc=0
  doc_js_out="$(run_doctor_cmd --doctor --json 2>"$doctor_dir/doc_login_empty.err")" || doc_js_rc=$?
  printf -v doc_restore 'sudo cp -- %q %q' "$doc_login.lightxdm.bak" "$doc_login"
  if [[ $doc_rc -ne 1 || "$doc_out" != *"PAM login: FAIL ($doc_login is empty"*"$doc_restore"* ||
    $doc_js_rc -ne 1 || -s "$doctor_dir/doc_login_empty.err" ]] ||
    ! JSON_OUT="$doc_js_out" DOC_LOGIN="$doc_login" DOC_RESTORE="$doc_restore" PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
d = json.loads(os.environ["JSON_OUT"])
checks = {c["name"]: c for c in d["checks"]}
assert checks["PAM login"]["status"] == "fail", checks
assert os.environ["DOC_LOGIN"] + " is empty" in checks["PAM login"]["detail"], checks
assert os.environ["DOC_RESTORE"] in checks["PAM login"]["detail"], checks
PY
  then
    doctor_ok=0
    doctor_report+=" login-empty(keyring=$doc_keyring) rc=$doc_rc/$doc_js_rc err=$(cat "$doctor_dir/doc_login_empty.err") out=[$doc_out] js=[$doc_js_out];"
  fi

  write_stock_login "$doctor_dir/bak_target"
  for doc_bad_bak in dir symlink; do
    rm -rf -- "$doc_login.lightxdm.bak"
    if [[ "$doc_bad_bak" == dir ]]; then
      mkdir -p -- "$doc_login.lightxdm.bak"
    else
      ln -s -- "$doctor_dir/bak_target" "$doc_login.lightxdm.bak"
    fi
    doc_rc=0
    doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
    doc_login_row="$(grep '^PAM login:' <<<"$doc_out" || true)"
    doc_js_rc=0
    doc_js_out="$(run_doctor_cmd --doctor --json 2>"$doctor_dir/doc_login_badbak.err")" || doc_js_rc=$?
    if [[ $doc_rc -ne 1 || "$doc_login_row" != "PAM login: FAIL ($doc_login is empty)" ||
      "$doc_login_row" == *"sudo cp"* ||
      $doc_js_rc -ne 1 || -s "$doctor_dir/doc_login_badbak.err" ]] ||
      ! JSON_OUT="$doc_js_out" DOC_LOGIN="$doc_login" PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
d = json.loads(os.environ["JSON_OUT"])
checks = {c["name"]: c for c in d["checks"]}
assert checks["PAM login"]["status"] == "fail", checks
assert checks["PAM login"]["detail"] == os.environ["DOC_LOGIN"] + " is empty", checks
assert "sudo cp" not in checks["PAM login"]["detail"], checks
PY
    then
      doctor_ok=0
      doctor_report+=" login-empty-badbak($doc_bad_bak,keyring=$doc_keyring) rc=$doc_rc/$doc_js_rc err=$(cat "$doctor_dir/doc_login_badbak.err") row=[$doc_login_row] js=[$doc_js_out];"
    fi
  done

  rm -rf -- "$doc_login.lightxdm.bak" "$doctor_dir/bak_target"
  printf '%s\n' "$PAM_GNOME_KEYRING_AUTH" "$PAM_GNOME_KEYRING_SESSION" >"$doc_login"
  doc_rc=0
  doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
  doc_login_row="$(grep '^PAM login:' <<<"$doc_out" || true)"
  if [[ $doc_rc -ne 1 || "$doc_login_row" != "PAM login: FAIL ($doc_login is missing an active authentication rule"* ||
    "$doc_login_row" == *"sudo cp"* ]]; then
    doctor_ok=0
    doctor_report+=" login-keyring-only(keyring=$doc_keyring) rc=$doc_rc out=[$doc_out];"
  fi
done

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
reset_doctor_gnome_fixture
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

# A pending update is only a warning. A linked dotfile needs a manual merge even in a mixed review.
doc_regular="$doctor_home/.bash_profile.lightxdm-new"
doc_link="$doctor_home/.xinitrc"
doc_original="$doctor_dir/xinitrc"
for doc_pending in regular linked mixed; do
  doc_files="" doc_answers="" doc_choices="or accept/dismiss/interactive"
  if [[ "$doc_pending" != linked ]]; then
    : >"$doc_regular"
    doc_files="$doc_regular"
    doc_answers=$'skip\n'
  fi
  if [[ "$doc_pending" != regular ]]; then
    printf '# local\n' >"$doc_original"
    ln -s "$doc_original" "$doc_link"
    printf 'exec startxfce4\n' >"$doc_link.lightxdm-new"
    doc_files="${doc_files:+$doc_files }$doc_link.lightxdm-new"
    doc_choices="for links, compare and merge by hand, then choose dismiss in --dotfile-updates interactive"
  fi
  doc_detail="$doc_files — review with: $CMD_INSTALL --dotfile-updates diff ($doc_choices)"
  if doc_out="$(run_doctor_cmd --doctor 2>&1)" &&
    doc_js_warn="$(run_doctor_cmd --doctor --json 2>"$doctor_dir/doc_js_warn.err")" &&
    [[ ! -s "$doctor_dir/doc_js_warn.err" && "$doc_out" == *"Pending dotfile updates: WARN ($doc_detail)"* ]] &&
    JSON_OUT="$doc_js_warn" WANT="$doc_detail" python3 -B - <<'PY'
import json, os
d = json.loads(os.environ["JSON_OUT"])
assert d["healthy"] is True and d["status"] == "warn"
assert d["issues"] == 0 and d["warnings"] == 1
row = next(c for c in d["checks"] if c["name"] == "Pending dotfile updates")
assert row["status"] == "warn" and row["detail"] == os.environ["WANT"], row
PY
  then
    pass "--doctor gives matching text and JSON advice for $doc_pending dotfile updates"
  else
    fail "--doctor advice for $doc_pending dotfile updates (out=$doc_out, json=$doc_js_warn)"
  fi
  if [[ "$doc_pending" != regular ]]; then
    doc_diff="$(run_doctor_cmd --dotfile-updates diff 2>&1)"
    cat "$doc_link.lightxdm-new" >>"$doc_original"
    if [[ "$doc_diff" == *"symlink -> $doc_original"* ]] &&
      run_doctor_cmd --dotfile-updates interactive <<<"${doc_answers}keep" >/dev/null 2>&1 &&
      [[ -L "$doc_link" && "$(readlink "$doc_link")" == "$doc_original" && ! -e "$doc_link.lightxdm-new" &&
        "$(<"$doc_original")" == $'# local\nexec startxfce4' && ( "$doc_pending" != mixed || -f "$doc_regular" ) ]]; then
      pass "--dotfile-updates interactive keeps the merged link ($doc_pending)"
    else
      fail "--dotfile-updates interactive keep ($doc_pending, diff=$doc_diff)"
    fi
    rm -f "$doc_link"
  fi
  rm -f "$doc_regular"
done

# The waiting file can itself be the merged launcher.
doc_waiting="$doc_link.lightxdm-new"
doc_merged=$'#!/bin/sh\n# local\nexec startxfce4'
printf -v doc_want_move 'mv -Tf -- %q %q' "$doc_waiting" "$doc_link"
for doc_action in keep d dismiss "dismiss --dry-run"; do
  printf '%s\n' "$doc_merged" >"$doc_waiting"
  chmod 755 "$doc_waiting"
  ln -s "${doc_waiting##*/}" "$doc_link"
  doc_args=(interactive)
  [[ "$doc_action" != dismiss* ]] || read -r -a doc_args <<<"$doc_action"
  doc_rc=0
  doc_out="$(run_doctor_cmd --dotfile-updates "${doc_args[@]}" <<<"$doc_action" 2>&1)" || doc_rc=$?
  doc_move="${doc_out##*$'\n'}"
  if [[ $doc_rc -eq 1 && "$doc_out" == *"WARNING: "*"$doc_link links to $doc_waiting"* &&
    -L "$doc_link" && "$doc_link" -ef "$doc_waiting" && "$doc_move" == "$doc_want_move" ]] &&
    bash -c "$doc_move" && [[ -f "$doc_link" && ! -L "$doc_link" && -x "$doc_link" &&
      ! -e "$doc_waiting" && "$(<"$doc_link")" == "$doc_merged" ]]; then
    pass "--dotfile-updates protects a launcher linked to its waiting file ($doc_action)"
  else
    fail "--dotfile-updates linked launcher ($doc_action, rc=$doc_rc, out=$doc_out)"
  fi
  rm -f -- "$doc_link" "$doc_waiting"
done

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
assert d["issues"] == sum(1 for c in d["checks"] if c["status"] == "fail")
checks = {c["name"]: c for c in d["checks"]}
assert len(checks) == len(d["checks"])
assert tricky_home in checks["Session launcher"]["detail"]
assert checks["Auto-start pause"]["status"] == "fail"
assert checks["getty@tty1.service"]["status"] == "fail"
PY
then
  doctor_ok=0
  doctor_report+=" masked-getty-json issues rc=$doc_rc err=$(cat "$doctor_dir/doc_js_fail.err") out=[$doc_js_fail];"
fi

# Dual missing PAM keyring modules must emit a single unique "PAM keyring module" check in --doctor --json
reset_doctor_gnome_fixture
cat >>"$doctor_etc/pam.d/login" <<'EOF'
auth       [default=ignore]   pam_kwallet5.so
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
assert d["warnings"] == sum(1 for c in d["checks"] if c["status"] == "warn")
PY
then
  doctor_ok=0
  doctor_report+=" doc-json-dual-mod rc=$doc_rc err=$(cat "$doctor_dir/doc_js_mods.err") out=[$doc_js_mods];"
fi

# Shell-hook parity (managed current vs outdated vs malformed vs symlink) + helper dotfiles / PAM backup / dotfile record
reset_doctor_gnome_fixture
{
  printf '# >>> lightXDM TTY1 auto-start >>>\n# lightXDM rewrites this block; keep your own lines outside it.\n'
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
printf 'echo hello\n' >"$doctor_dir/zprofile_sym_target"
ln -s "$doctor_dir/zprofile_sym_target" "$doctor_home/.zprofile"
doc_rc=0
doc_out="$(FAKE_SHELL=/usr/bin/zsh run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 1 || "$doc_out" != *"Login shell auto-start: FAIL"* || "$doc_out" != *"(symlink)"* ]]; then
  doctor_ok=0
  doctor_report+=" doc-symlink-zsh rc=$doc_rc out=[$doc_out];"
fi

reset_doctor_gnome_fixture
rm -f "$doctor_home/.bash_profile"
printf 'echo hello\n' >"$doctor_dir/bp_sym_target"
ln -s "$doctor_dir/bp_sym_target" "$doctor_home/.bash_profile"
doc_rc=0
doc_out="$(FAKE_SHELL=/usr/bin/bash run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 1 || "$doc_out" != *"Login shell auto-start: FAIL"*"(symlink)"*"restore with: $CMD_INSTALL --recover"* ]]; then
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
  "$doc_out" != *"console keymap 'de' differs from desktop layout 'tr' — fix: set the line KEYMAP=tr in /etc/vconsole.conf as root, then restart"* ||
  "$doc_out" != *"Doctor: PASS (0 issue(s), 1 warning(s))"* ]]; then
  doctor_ok=0
  doctor_report+=" doc-keymap-diff rc=$doc_rc out=[$doc_out];"
fi

doc_rc=0
doc_out="$(DOCTOR_VCONSOLE_CONF="$doctor_km_dir/vconsole_de.conf" DOCTOR_X11_KEYBOARD_CONF="$doctor_km_dir/x11_gb.conf" run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 0 || "$doc_out" != *"Console keymap: WARN"* ||
  "$doc_out" != *"console keymap 'de' differs from desktop layout 'gb' — fix: set the line KEYMAP=uk in /etc/vconsole.conf as root, then restart"* ||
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
assert "console keymap 'us' differs from desktop layout 'tr' — fix: set the line KEYMAP=tr in /etc/vconsole.conf as root, then restart" in checks["Console keymap"]["detail"]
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

# The fix names the keymap called like the layout before other map entries, the -latin1 form of de, fr and sg, and only one that is installed.
printf 'es es -\nes-dvorak es -\nro-std ro -\nro ro -\nko kr -\nsg ch -\nus us -\nfr fr -\nno no -\n' >"$doctor_km_dir/model-map"
mkdir -p "$doctor_km_dir/keymaps/i386/qwerty"
touch "$doctor_km_dir/keymaps/i386/qwerty/"{de,de-latin1-nodeadkeys,es,fr,fr-latin1,no,no-latin1,ro,sg,sg-latin1,us}.map.gz
# KEYMAP:layout:keymap the fix names, none for no warning
for doc_km_case in us:es:es us:ro:ro us:de:de us:fr:fr-latin1 us:no:no us:ch:sg-latin1 us:kr: colemak:us: dvorak-l:us: neo:de: bone:de: \
  koy:de: adnw:de: de_CH-latin1:ch: de:us:us; do
  IFS=: read -r doc_km_console doc_km_layout doc_km_want <<<"$doc_km_case"
  printf 'KEYMAP=%s\n' "$doc_km_console" >"$doctor_km_dir/vconsole_case.conf"
  printf 'Section "InputClass"\n  Option "XkbLayout" "%s"\nEndSection\n' "$doc_km_layout" >"$doctor_km_dir/x11_case.conf"
  doc_rc=0
  doc_out="$(DOCTOR_VCONSOLE_CONF="$doctor_km_dir/vconsole_case.conf" DOCTOR_X11_KEYBOARD_CONF="$doctor_km_dir/x11_case.conf" \
    DOCTOR_KBD_MODEL_MAP="$doctor_km_dir/model-map" DOCTOR_KBD_KEYMAPS_DIR="$doctor_km_dir/keymaps" run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
  doc_km_got="$(sed -n 's/^.*Console keymap: WARN.*KEYMAP=\([^ )]*\).*$/\1/p' <<<"$doc_out")"
  if [[ $doc_rc -ne 0 || "$doc_out" != *"Doctor: PASS"* || "$doc_km_got" != "$doc_km_want" ]] ||
    [[ -z "$doc_km_want" && "$doc_out" == *"Console keymap"* ]]; then
    doctor_ok=0
    doctor_report+=" doc-keymap-suggest($doc_km_case) rc=$doc_rc out=[$doc_out];"
  fi
done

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
  "$doc_out" != *"console keymap 'us' differs from desktop layout 'de' — fix: set the line KEYMAP=de in /etc/vconsole.conf as root, then restart"* ||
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
  "$doc_out" != *"console keymap 'us' differs from desktop layout 'de' — fix: set the line KEYMAP=de in /etc/vconsole.conf as root, then restart"* ||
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
  "$doc_out" != *"console keymap 'us' differs from desktop layout 'fr' — fix: set the line KEYMAP=fr in /etc/vconsole.conf as root, then restart"* ||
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
  "$doc_out" != *"console keymap 'us' differs from desktop layout 'de' — fix: set the line KEYMAP=de in /etc/vconsole.conf as root, then restart"* ||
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
  "$doc_out" != *"console keymap 'us' differs from desktop layout 'de' — fix: set the line KEYMAP=de in /etc/vconsole.conf as root, then restart"* ||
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
  "$doc_out" != *"console keymap 'us' differs from desktop layout 'de' — fix: set the line KEYMAP=de in /etc/vconsole.conf as root, then restart"* ||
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
  "$doc_out" != *"console keymap 'us' differs from desktop layout 'de' — fix: set the line KEYMAP=de in /etc/vconsole.conf as root, then restart"* ||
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
  "$doc_out" != *"console keymap 'us' differs from desktop layout 'de' — fix: set the line KEYMAP=de in /etc/vconsole.conf as root, then restart"* ||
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
  "$doc_out" != *"console keymap 'us' differs from desktop layout 'de' — fix: set the line KEYMAP=de in /etc/vconsole.conf as root, then restart"* ||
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
  "$doc_out" != *"console keymap 'us' differs from desktop layout 'de' — fix: set the line KEYMAP=de in /etc/vconsole.conf as root, then restart"* ||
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
doc_out="$(SYSTEMD_RUN_DIR="$doctor_kmod_dir" DOCTOR_KERNEL_MODULES_DIR="$doctor_kmod_dir/updated" run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 0 || "$doc_out" != *"Kernel modules: WARN"* ||
  "$doc_out" != *"running kernel 6.12.1-arch1-1 has no modules in $doctor_kmod_dir/updated (kernel updated without a reboot) — reboot before starting the desktop"* ||
  "$doc_out" != *"Doctor: PASS (0 issue(s), 1 warning(s))"* ]]; then
  doctor_ok=0
  doctor_report+=" doc-kmod-warn rc=$doc_rc out=[$doc_out];"
fi

doc_rc=0
doc_kmod_js="$(SYSTEMD_RUN_DIR="$doctor_kmod_dir" DOCTOR_KERNEL_MODULES_DIR="$doctor_kmod_dir/updated" run_doctor_cmd --doctor --json 2>"$doctor_dir/doc_kmod_js.err")" || doc_rc=$?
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
doc_out="$(SYSTEMD_RUN_DIR="$doctor_kmod_dir" DOCTOR_KERNEL_MODULES_DIR="$doctor_kmod_dir/present" run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 0 || "$doc_out" == *"Kernel modules"* || "$doc_out" != *"Doctor: PASS"* || "$doc_out" == *"warning(s)"* ]]; then
  doctor_ok=0
  doctor_report+=" doc-kmod-present rc=$doc_rc out=[$doc_out];"
fi

doc_rc=0
doc_out="$(SYSTEMD_RUN_DIR="$doctor_kmod_dir" DOCTOR_KERNEL_MODULES_DIR="$doctor_kmod_dir/empty" run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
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

# GNOME's block serves the machine login owner alone, so --pam-only cannot give it to another account, whoever runs it.
# --doctor and --status name the transfer to that account, and played as named it ends with the block of that account. The
# owner, and a caller whose owner record cannot be used, keep the --pam-only remedy.
doctor_second_account_case() (
  local actor="$((EUID == 0 ? 1000 : EUID))" login="$doctor_etc/pam.d/login" conf="$doctor_etc/lightxdm/gnome-session-type.conf"
  local bin="$doctor_dir/second_bin" other state nk head shown old steps played report=""
  local -a states=(other-user "missing --no-keyring" file-only)
  other="$((actor + 1))"
  export MACHINE_OWNER_FILE="$doctor_dir/second_owner/owner-uid" DOCTOR_PATH="$bin:$doctor_bin:/usr/bin:/bin"
  [[ $EUID -ne 0 ]] || export SUDO_UID="$actor"
  [[ $EUID -eq 0 ]] || states+=(needs-root)
  install -d -m755 -- "$bin" "${MACHINE_OWNER_FILE%/*}"
  # shellcheck disable=SC2016  # the stand-ins expand their own arguments
  printf '#!/usr/bin/env bash\n[[ "$*" != -v ]] || exit 0\nexec "$@"\n' >"$bin/sudo"
  # shellcheck disable=SC2016  # as above
  printf '#!/usr/bin/env bash\n[[ "$1 $2" == "passwd testuser" ]] || exit 2\nprintf "testuser:x:%s:%s::%%s:/bin/bash\\n" "$HOME"\n' \
    "$actor" "$actor" >"$bin/getent"
  chmod +x "$bin/sudo" "$bin/getent"
  # unshare -r maps one UID only, so the real chown cannot hand the lock file over.
  cp "$STUB_BIN/chown" "$bin/chown"
  # $1: owner UID to record; $2: row of --doctor; $3: row of --status
  expect_rows() {
    local got json
    printf '%s\n' "$1" >"$MACHINE_OWNER_FILE"
    chmod 644 "$MACHINE_OWNER_FILE"
    got="$(run_doctor_cmd --doctor 2>&1)" || true
    [[ $'\n'"$got"$'\n' == *$'\n'"PAM GNOME session type: $2"$'\n'* ]] || report+=" [$state, owner $1: want=$2 doctor=$got]"
    json="$(run_doctor_cmd --doctor --json 2>&1 | python3 -B -c '
import json, sys
for c in json.load(sys.stdin)["checks"]:
    if c["name"] == "PAM GNOME session type":
        print(c["status"].upper() + " (" + c["detail"] + ")")
')" || true
    [[ "$json" == "$2" || "$json" == "OK (${2#ok (}" ]] || report+=" [$state, owner $1: want=$2 json=$json]"
    got="$(run_doctor_cmd --status 2>&1)" || true
    [[ $'\n'"$got"$'\n' == *$'\n'"PAM GNOME session type: $3"$'\n'* ]] || report+=" [$state, owner $1: want=$3 status=$got]"
  }
  for state in "${states[@]}"; do
    nk="${state#"${state%% *}"}"
    reset_doctor_gnome_fixture
    [[ -z "$nk" ]] || printf 'no_keyring=1\n' >>"$doctor_state/lightxdm/install-choices"
    steps="GNOME's block serves the machine login owner (UID $other) alone. Moving it to testuser is a decision for both accounts: UID $other can then no longer change the shared login and loses a GNOME block of their own. If both agree, run: sudo $CMD_INSTALL --set-owner testuser, then as testuser: $CMD_INSTALL --pam-only --de gnome$nk"
    old="fix with: $CMD_INSTALL --pam-only --de gnome$nk"
    if [[ "$state" == other-user ]]; then
      sed -i 's/user != testuser/user != otheruser/' "$login"
      shown="configured for otheruser ($conf)"
      head="FAIL ($shown"
      old="rewrite for testuser with: ${old#fix with: }"
    else
      sed -i '/^# lightXDM: GNOME on TTY1/,+3d' "$login"
      head="FAIL (GNOME Wayland session-type PAM block missing from $login"
      shown="not configured"
    fi
    case "$state" in
      missing*) rm -f -- "$conf" ;;
      file-only)
        shown="session-type file present without PAM block ($conf)"
        head="FAIL ($shown"
        old="restore PAM block with: ${old#fix with: }"
        ;;
      needs-root)
        chmod 000 "$doctor_etc/lightxdm"
        shown="unknown (needs root)"
        head+="; $conf: $shown"
        ;;
    esac
    expect_rows "$other" "$head — $steps)" "$shown — $steps"
    if [[ "$state" == file-only ]]; then
      # Without a saved desktop only --doctor names a remedy.
      mv -- "$doctor_state/lightxdm/install-choices" "$doctor_dir/second_choices"
      expect_rows "$other" "WARN ($shown — $steps)" "$shown"
      mv -- "$doctor_dir/second_choices" "$doctor_state/lightxdm/install-choices"
    fi
    [[ "$state" != other-user ]] || shown+=" — $old"
    expect_rows "$actor" "$head — $old)" "$shown"
    [[ "$state" != missing* ]] || expect_rows "no uid" "$head — $old — see Machine login owner first: lightXDM changes no shared login settings until that check passes)" "$shown"
    [[ "$state" != needs-root ]] || chmod 755 "$doctor_etc/lightxdm"
    printf '%s\n' "$other" >"$MACHINE_OWNER_FILE"
    if [[ $can_unshare -eq 1 ]]; then
      played="$(HOME="$doctor_home" PATH="$DOCTOR_PATH" unshare -r bash "$REPO_ROOT/install.sh" --set-owner testuser 2>&1)" ||
        report+=" [$state: --set-owner: $played]"
    else
      printf '%s\n' "$actor" >"$MACHINE_OWNER_FILE"
    fi
    # shellcheck disable=SC2086  # $nk is one option or nothing
    played="$(run_doctor_cmd --pam-only --de gnome $nk 2>&1)" || report+=" [$state: --pam-only: $played]"
    expect_rows "$(<"$MACHINE_OWNER_FILE")" "ok ($conf)" "configured ($conf)"
  done
  [[ -z "$report" ]] || printf 'report:%s\n' "$report"
  [[ -z "$report" ]]
)
if doc_out="$(doctor_second_account_case 2>&1)"; then
  pass "--doctor and --status name the transfer of the machine login to a second GNOME account, and it repairs the row"
else
  fail "--doctor and --status for a second GNOME account: ${doc_out##*report:}"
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
cp "$doctor_home/.bash_profile" "$doctor_home/.bash_profile.lightxdm-new"
if ! rec_install="$(run_doctor_cmd --de gnome --dry-run 2>&1)" ||
  [[ "$(grep -Fxc -- "Remove pending update: $doctor_home/.bash_profile.lightxdm-new" <<<"$rec_install")" != 1 ||
    ! -e "$doctor_home/.bash_profile.lightxdm-new" ]]; then
  recover_ok=0
  recover_report+=" install preview of pending .bash_profile out=[$rec_install];"
fi
printf '#!/usr/bin/env bash\nif broken; then\n' >"$doctor_home/.wayland-session"
chmod 644 "$doctor_home/.wayland-session"
: >"$doctor_home/.wayland-session.lightxdm-new"
: >"$doctor_home/.config/lightxdm/no-autostart"
printf '100\n101\n102\n' >"$doctor_state/lightxdm/startx-attempts"
printf 'start 1700000200 0f7c0b3e-8a57-4d0e-9a55-0d6b3f2f0c11 2\n' >"$doctor_state/lightxdm/logins"
before_wl_sum="$(sha256sum <"$doctor_home/.wayland-session")"
rec_rc=0
rec_out="$(run_doctor_cmd --recover --dry-run 2>&1)" || rec_rc=$?
after_wl_sum="$(sha256sum <"$doctor_home/.wayland-session")"
if [[ $rec_rc -ne 0 || "$before_wl_sum" != "$after_wl_sum" ||
  ! -e "$doctor_home/.config/lightxdm/no-autostart" ||
  ! -e "$doctor_home/.wayland-session.lightxdm-new" ||
  "$(grep -Fxc -- "Remove pending update: $doctor_home/.bash_profile.lightxdm-new" <<<"$rec_out")" != 1 ||
  "$(grep -Fxc -- "Remove pending update: $doctor_home/.wayland-session.lightxdm-new" <<<"$rec_out")" != 1 ||
  "$rec_out" != *"Remove auto-start pause marker:"* ||
  "$rec_out" != *"Clear crash-loop attempt counter:"* || ! -e "$doctor_state/lightxdm/logins" ||
  "$rec_out" != *"Forget the starts after the last good login: $doctor_state/lightxdm/logins"* ]]; then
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
  -e "$doctor_state/lightxdm/logins" || -e "$doctor_state/lightxdm/startx-attempts" ]]; then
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

# A zsh or fish login gets its start block as well; where --setup-shell refuses the file, a note names the way on.
reset_doctor_gnome_fixture
rec_rc=0
rec_out="$(FAKE_SHELL=/usr/bin/zsh run_doctor_cmd --recover 2>&1)" || rec_rc=$?
if [[ $rec_rc -ne 0 || "$rec_out" != *"Installed lightXDM shell hook (zsh) in $doctor_home/.zprofile."* || "$rec_out" == *"Note: Login shell"* ||
  ! -s "$doctor_home/.zprofile" ]]; then
  recover_ok=0
  recover_report+=" zsh-note rc=$rec_rc out=[$rec_out];"
fi
rec_rc=0
rec_out="$(FAKE_SHELL=/usr/bin/fish run_doctor_cmd --recover 2>&1)" || rec_rc=$?
if [[ $rec_rc -ne 0 || "$rec_out" != *"Installed lightXDM shell hook (fish) in $doctor_home/.config/fish/config.fish."* ||
  "$rec_out" == *"Note: Login shell"* || ! -s "$doctor_home/.config/fish/config.fish" ]]; then
  recover_ok=0
  recover_report+=" fish-note rc=$rec_rc out=[$rec_out];"
fi
reset_doctor_gnome_fixture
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
