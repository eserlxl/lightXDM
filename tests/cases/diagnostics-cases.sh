#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2025-2026 Eser KUBALI
# SPDX-License-Identifier: GPL-3.0-or-later
# Self-contained status, doctor, and repair reproduce and remedy cases (sourced right after diagnostics-paths.sh).
# shellcheck shell=bash source-path=SCRIPTDIR/../..
# shellcheck disable=SC2030,SC2031,SC2034,SC2153,SC2154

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
    "$txt_out" != *$'\n'"Reproduce with: bash install.sh --de sway --no-packages --keyring gnome --password-login"$'\n'* ]] ||
    ! JSON_OUT="$js_out" EXPECTED_FILE="$owner_sway_home/.local/state/lightxdm/install-choices" PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
d = json.loads(os.environ["JSON_OUT"])
assert set(d.keys()) == {
    "install_choices", "session_template", "tty1", "shell_hook", "dotfiles",
    "pam", "getty_tty1_state", "disabled_display_managers", "autologin", "disk_password", "gpg_setup",
    "mode", "machine_owner",
}, sorted(d.keys())
assert d["install_choices"] == {
    "file": os.environ["EXPECTED_FILE"],
    "state": "readable",
    "de": "sway",
    "no_packages": True,
    "reproduce_args": ["--de", "sway", "--no-packages", "--keyring", "gnome", "--password-login"],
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
    "$txt_out" != *$'\n'"Reproduce with: bash install.sh --de gnome --no-packages --password-login"$'\n'* ]] ||
    ! JSON_OUT="$js_out" EXPECTED_FILE="$owner_gnome_home/.local/state/lightxdm/install-choices" PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
d = json.loads(os.environ["JSON_OUT"])
assert d["install_choices"] == {
    "file": os.environ["EXPECTED_FILE"],
    "state": "readable",
    "de": "gnome",
    "no_packages": True,
    "reproduce_args": ["--de", "gnome", "--no-packages", "--password-login"],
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
# desktop names --de xfce in every remedy and drops --update, while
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
  # Every run_fix_nc --fix below runs as a secondary user (the owner record names other_uid).
  local owner_scope=" — owner-managed: only the machine login owner (UID $other_uid) can apply this"
  local -a actor_env=(-u SUDO_UID)
  if [[ $EUID -eq 0 ]]; then
    actor_env=(SUDO_UID="$caller_uid")
  fi

  rm -rf -- "$root"
  mkdir -p "$sysroot/usr/lib/security" "$bin"
  touch "$sysroot/usr/lib/security/"{pam_gnome_keyring.so,pam_unix.so}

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
  cp "$STUB_BIN/X" "$bin/"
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
  chmod +x "$bin/id" "$bin/sudo" "$bin/systemctl" "$bin/getent" "$bin/pacman" \
    "$bin/startx" "$bin/startxfce4" "$bin/homectl" "$bin/locale"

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
auth       [default=ignore]   pam_gnome_keyring.so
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
  #    symlinked helper, enabled DM, and systemd-homed autologin all print remedies with --de xfce (never
  #    bare --fix, --recover, --login-mode password, or --update). The rows about the login file name
  #    no desktop: this is a secondary user, and for the owner the owner's saved desktop decides.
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
    "$out" != *"PAM GNOME session type: WARN (configured for testuser on de=xfce ($gnome_conf) — fix with: $CMD_INSTALL --fix$owner_scope)"* ||
    "$out" != *"Display managers: FAIL (sddm enabled — disable with: $CMD_INSTALL --fix --de xfce (or: sudo systemctl disable sddm.service)$owner_scope)"* ||
    "$out" != *"Autologin: WARN (enabled for testuser — "*"managed by systemd-homed; its home may not unlock with passwordless autologin — switch with: $CMD_INSTALL --login-mode password --de xfce$owner_scope)"* ||
    "$out" == *"--update"* || "$out" == *"--de <id>"* ||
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
    "--fix --de xfce --dry-run|Nothing to fix for de=xfce (dry run); what --fix does not repair is listed by: $CMD_INSTALL --doctor"; do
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

  # Same fixture with saved install-choices keeps the existing bare commands and --update.
  printf 'de=xfce\nno_packages=1\n' >"$state/lightxdm/install-choices"
  rc=0
  out="$(FIX_NC_SDDM_STATE=enabled FIX_NC_HOMED=1 run_fix_nc --fix --de xfce 2>&1)" || rc=$?
  if [[ $rc -ne 1 || -s "$sudo_log" ||
    "$out" != *"Session template: WARN ($home/.config/lightxdm/.xinitrc-xfce differs from $home/.xinitrc — apply with: $CMD_INSTALL --update)"* ||
    "$out" != *"Outdated dotfiles: WARN ($home/.bash_profile — refresh with: $CMD_INSTALL --update)"* ||
    "$out" != *"Helper dotfiles: WARN ($home/.gpg-agent-gnome is a symlink; lightXDM skips symlinks — inspect or restore with: $CMD_INSTALL --recover)"* ||
    "$out" != *"PAM GNOME session type: WARN (configured for testuser on de=xfce ($gnome_conf) — fix with: $CMD_INSTALL --fix$owner_scope)"* ||
    "$out" != *"Display managers: FAIL (sddm enabled — disable with: $CMD_INSTALL --fix (or: sudo systemctl disable sddm.service)$owner_scope)"* ||
    "$out" != *"Autologin: WARN (enabled for testuser — "*"managed by systemd-homed; its home may not unlock with passwordless autologin — switch with: $CMD_INSTALL --login-mode password$owner_scope)"* ||
    "$out" == *"--de xfce"* ]]; then
    echo "fix with saved choices changed output (rc=$rc): $out"
    return 1
  fi

  # 2. Remaining PAM GNOME session-type variants and PAM .pacnew via --fix --de xfce.
  reset_fix_nc_fixture
  rm -f "$gnome_conf"
  rc=0
  out="$(run_fix_nc --fix --de xfce 2>&1)" || rc=$?
  if [[ $rc -ne 1 || "$out" != *"PAM GNOME session type: FAIL (missing $gnome_conf referenced by $login_file — fix with: $CMD_INSTALL --fix$owner_scope)"* ]]; then
    echo "block-present-missing-file $case_label failed (rc=$rc): $out"
    return 1
  fi
  printf 'de=xfce\nno_packages=1\n' >"$state/lightxdm/install-choices"
  rc=0
  out="$(run_fix_nc --fix --de xfce 2>&1)" || rc=$?
  if [[ $rc -ne 1 || "$out" != *"PAM GNOME session type: FAIL (missing $gnome_conf referenced by $login_file — fix with: $CMD_INSTALL --fix$owner_scope)"* ]]; then
    echo "block-present-missing-file with choices failed (rc=$rc): $out"
    return 1
  fi

  reset_fix_nc_fixture
  sed -i '/gnome-session-type\.conf/d' "$login_file"
  rc=0
  out="$(run_fix_nc --fix --de xfce 2>&1)" || rc=$?
  if [[ $rc -ne 1 || "$out" != *"PAM GNOME session type: FAIL (incomplete GNOME session-type block in $login_file — remove lightXDM's GNOME lines by hand or restore $login_file.lightxdm.bak, then fix with: $CMD_INSTALL --fix$owner_scope)"* ]]; then
    echo "edited-block $case_label failed (rc=$rc): $out"
    return 1
  fi
  printf 'de=xfce\nno_packages=1\n' >"$state/lightxdm/install-choices"
  rc=0
  out="$(run_fix_nc --fix --de xfce 2>&1)" || rc=$?
  if [[ $rc -ne 1 || "$out" != *"PAM GNOME session type: FAIL (incomplete GNOME session-type block in $login_file — remove lightXDM's GNOME lines by hand or restore $login_file.lightxdm.bak, then fix with: $CMD_INSTALL --fix$owner_scope)"* ]]; then
    echo "edited-block with choices failed (rc=$rc): $out"
    return 1
  fi

  reset_fix_nc_fixture
  sed -i '/^# lightXDM: GNOME on TTY1/,/pam_env\.so/d' "$login_file"
  rc=0
  out="$(run_fix_nc --fix --de xfce 2>&1)" || rc=$?
  if [[ $rc -ne 0 || "$out" != *"PAM GNOME session type: WARN (session-type file present without PAM block ($gnome_conf) — fix with: $CMD_INSTALL --fix$owner_scope)"* ]]; then
    echo "file-without-block $case_label failed (rc=$rc): $out"
    return 1
  fi
  printf 'de=xfce\nno_packages=1\n' >"$state/lightxdm/install-choices"
  rc=0
  out="$(run_fix_nc --fix --de xfce 2>&1)" || rc=$?
  if [[ $rc -ne 0 || "$out" != *"PAM GNOME session type: WARN (session-type file present without PAM block ($gnome_conf) — fix with: $CMD_INSTALL --fix$owner_scope)"* ]]; then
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
    "$out" != *"PAM .pacnew: FAIL ($login_file appears replaced by package upgrade while $login_file.pacnew exists — restore with: $CMD_INSTALL --pam-only$owner_scope)"* ||
    "$out" == *"--update"* ]]; then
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
    "$out" != *"PAM .pacnew: FAIL ($login_file appears replaced by package upgrade while $login_file.pacnew exists — restore with: $CMD_INSTALL --update or $CMD_INSTALL --pam-only$owner_scope)"* ]]; then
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

  # A start line of the user's own that never starts this desktop.
  reset_fix_nc_fixture
  printf 'exec ~/.wayland-session\n' >"$home/.bash_profile"
  rc=0
  out="$(run_fix_nc_doctor xfce 2>&1)" || rc=$?
  if [[ $rc -ne 1 || "$out" != *"never runs startx, which starts xfce; restore lightXDM's with: $CMD_INSTALL --recover --de xfce (it keeps the present file beside the new one))"* ]]; then
    echo "own start line $case_label failed (rc=$rc): $out"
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
  pass "install.sh --fix --de xfce against saved de=gnome names --de xfce in every remedy, drops --update, and keeps matching-desktop output unchanged"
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
  touch "$sysroot/usr/lib/security/"{pam_gnome_keyring.so,pam_unix.so}
  printf '%s\n' "$caller_uid" >"$etc/lightxdm/owner-uid"
  chmod 644 "$etc/lightxdm/owner-uid"
  printf 'de=i3\nno_packages=1\nno_keyring=1\n' >"$home/.local/state/lightxdm/install-choices"
  cp "$REPO_ROOT/dotfiles/.bash_profile" "$home/.bash_profile"
  cp "$REPO_ROOT/dotfiles/.xinitrc-i3" "$home/.xinitrc"
  chmod 755 "$home/.xinitrc"
  install -m744 "$REPO_ROOT/dotfiles/.gpg-agent-gnome" "$home/.gpg-agent-gnome"
  install -Dm644 "$REPO_ROOT/dotfiles/lightxdm-gpg-agent-tty.desktop" "$home/.config/autostart/lightxdm-gpg-agent-tty.desktop"
  printf '#%%PAM-1.0\nauth       include      system-local-login\nsession    include      system-local-login\n' >"$etc/pam.d/login"

  link_gpg_stubs "$bin"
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
  cp "$STUB_BIN/X" "$bin/"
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
    "$txt" != *$'\n'"Reproduce with: bash install.sh --de i3 --no-packages --no-keyring --password-login --autostart-delay 5"$'\n'* ||
    "$doc_out" == *"Auto-start delay:"* || "$doc_out" != *"Doctor: PASS"* ]] ||
    ! JSON_OUT="$js" PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
d = json.loads(os.environ["JSON_OUT"])
assert d["tty1"]["autostart_delay_seconds"] == 5, d["tty1"]
assert d["install_choices"]["reproduce_args"] == [
    "--de", "i3", "--no-packages", "--no-keyring", "--password-login", "--autostart-delay", "5",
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
      "$txt" != *$'\n'"Reproduce with: bash install.sh --de i3 --no-packages --no-keyring --password-login --autostart-delay $want_n"$'\n'* ]] ||
      ! JSON_OUT="$js" WANT_N="$want_n" PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
d = json.loads(os.environ["JSON_OUT"])
n = os.environ["WANT_N"]
assert d["tty1"]["autostart_delay_seconds"] == int(n), d["tty1"]
assert d["install_choices"]["reproduce_args"] == [
    "--de", "i3", "--no-packages", "--no-keyring", "--password-login", "--autostart-delay", n,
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
    "$txt" != *$'\n'"Reproduce with: bash install.sh --de i3 --no-packages --no-keyring --password-login"$'\n'* ]] ||
    ! JSON_OUT="$js" PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
d = json.loads(os.environ["JSON_OUT"])
assert d["tty1"]["autostart_delay_seconds"] is None, d["tty1"]
assert d["install_choices"]["reproduce_args"] == ["--de", "i3", "--no-packages", "--no-keyring", "--password-login"], d["install_choices"]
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
      "$txt" != *$'\n'"Reproduce with: bash install.sh --de i3 --no-packages --no-keyring --password-login"$'\n'* ||
      "$txt" == *"--autostart-delay"* ||
      "$doc_out" != *"Auto-start delay: WARN"* ]] ||
      ! JSON_OUT="$js" PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
d = json.loads(os.environ["JSON_OUT"])
assert d["tty1"]["autostart_delay_seconds"] is None, d["tty1"]
assert d["install_choices"]["reproduce_args"] == ["--de", "i3", "--no-packages", "--no-keyring", "--password-login"], d["install_choices"]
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
    "$txt" != *$'\n'"Reproduce with: bash install.sh --de i3 --no-packages --no-keyring --password-login"$'\n'* ||
    "$txt" == *"--autostart-delay"* ]] ||
    ! JSON_OUT="$js" PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
d = json.loads(os.environ["JSON_OUT"])
assert d["tty1"]["autostart_delay_seconds"] is None, d["tty1"]
assert d["install_choices"]["reproduce_args"] == ["--de", "i3", "--no-packages", "--no-keyring", "--password-login"], d["install_choices"]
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
    "$txt" != *$'\n'"Reproduce with: bash install.sh --de i3 --no-packages --no-keyring --password-login --setup-shell zsh --setup-gpg gnome --gpg-ssh --autostart-delay 5"$'\n'* ]] ||
    ! JSON_OUT="$js" PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
d = json.loads(os.environ["JSON_OUT"])
assert d["install_choices"]["reproduce_args"] == [
    "--de", "i3", "--no-packages", "--no-keyring", "--password-login",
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
  touch "$sysroot/usr/lib/security/"{pam_gnome_keyring.so,pam_unix.so}
  printf '%s\n' "$caller_uid" >"$etc/lightxdm/owner-uid"
  chmod 644 "$etc/lightxdm/owner-uid"
  printf 'de=i3\nno_packages=1\nno_keyring=1\n' >"$home/.local/state/lightxdm/install-choices"
  cp "$REPO_ROOT/dotfiles/.bash_profile" "$home/.bash_profile"
  cp "$REPO_ROOT/dotfiles/.xinitrc-i3" "$home/.xinitrc"
  chmod 755 "$home/.xinitrc"
  install -m744 "$REPO_ROOT/dotfiles/.gpg-agent-gnome" "$home/.gpg-agent-gnome"
  install -Dm644 "$REPO_ROOT/dotfiles/lightxdm-gpg-agent-tty.desktop" "$home/.config/autostart/lightxdm-gpg-agent-tty.desktop"
  printf '#%%PAM-1.0\nauth       include      system-local-login\nsession    include      system-local-login\n' >"$etc/pam.d/login"

  link_gpg_stubs "$bin"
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
  cp "$STUB_BIN/X" "$bin/"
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
    "$txt" != *$'\n'"Reproduce with: bash install.sh --de i3 --no-packages --no-keyring --password-login --session-journal on"$'\n'* ||
    "$doc_out" != *"Doctor: PASS"* ]] ||
    ! JSON_OUT="$js" PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
d = json.loads(os.environ["JSON_OUT"])
assert d["tty1"]["session_journal"] is True, d["tty1"]
assert d["install_choices"]["reproduce_args"] == [
    "--de", "i3", "--no-packages", "--no-keyring", "--password-login", "--session-journal", "on",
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
    "$txt" != *$'\n'"Reproduce with: bash install.sh --de i3 --no-packages --no-keyring --password-login"$'\n'* ||
    "$txt" == *"--session-journal"* ]] ||
    ! JSON_OUT="$js" PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
d = json.loads(os.environ["JSON_OUT"])
assert d["tty1"]["session_journal"] is False, d["tty1"]
assert d["install_choices"]["reproduce_args"] == ["--de", "i3", "--no-packages", "--no-keyring", "--password-login"], d["install_choices"]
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
assert d["install_choices"]["reproduce_args"] == ["--de", "i3", "--no-packages", "--no-keyring", "--password-login"], d["install_choices"]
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
assert d["install_choices"]["reproduce_args"] == ["--de", "i3", "--no-packages", "--no-keyring", "--password-login"], d["install_choices"]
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
    "$txt" != *$'\n'"Reproduce with: bash install.sh --de i3 --no-packages --no-keyring --password-login --setup-shell zsh --setup-gpg gnome --gpg-ssh --autostart-delay 5 --session-journal on"$'\n'* ]] ||
    ! JSON_OUT="$js" PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
d = json.loads(os.environ["JSON_OUT"])
assert d["install_choices"]["reproduce_args"] == [
    "--de", "i3", "--no-packages", "--no-keyring", "--password-login",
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
  touch "$sysroot/usr/lib/security/"{pam_gnome_keyring.so,pam_unix.so}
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
  cp "$STUB_BIN/X" "$bin/"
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
  local doc_rc doc_out js_rc doc_js want_detail update_cmd tool
  mkdir -p "$home" "$state/lightxdm" "$etc/pam.d" "$etc/lightxdm" "$root/getty.d" "$root/dm" "$bin"
  for tool in awk basename bash cat chmod cmp cp cut date dirname env find flock grep head install mkdir mktemp \
    mv od readlink realpath rm sed sha256sum sort tail tr uname wc; do
    ln -s "$(command -v "$tool")" "$bin/$tool"
  done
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
printf '%s:x:1000:1000::%s:%s\n' "${2:-testuser}" "$HOME" "${DIP_SHELL:-/bin/bash}"
EOF
  cat >"$bin/systemctl" <<'EOF'
#!/usr/bin/env bash
case "${1:-}" in
  is-enabled)
    [[ "${2:-}" == getty@tty1.service || ( -n "${DIP_SDDM:-}" && "${2:-}" == sddm.service ) ]] && { echo enabled; exit 0; }
    echo disabled
    exit 1
    ;;
  list-unit-files) [[ -z "${DIP_SDDM:-}" ]] || echo 'sddm.service enabled' ;;
esac
EOF
  printf '#!/usr/bin/env bash\nexit 0\n' >"$bin/startx"
  cp "$STUB_BIN/X" "$bin/"
  printf '#!/usr/bin/env bash\nexit 0\n' >"$bin/startxfce4"
  chmod +x "$bin"/{sudo,id,getent,systemctl,startx,startxfce4}
  # The fixture owner stands in for root on the suite's machine login owner record.
  ln -sf "$STUB_BIN/stat" "$bin/stat"
  cat >"$etc/pam.d/login" <<'EOF'
#%PAM-1.0
auth       include      system-local-login
session    include      system-local-login
EOF

  run_dip() {
    env -u SHELLOPTS -u SUDO_USER -u SUDO_UID -u XDG_CONFIG_HOME -u ZDOTDIR -u XDG_RUNTIME_DIR \
      HOME="$home" XDG_STATE_HOME="$state" USER=testuser PATH="$bin" \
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

  # 1. Pending install marker with no dotfiles and no install-choices reports Install state FAIL (not "not installed").
  printf 'de=i3\nupdate=0\nstarted=1700000000\n' >"$pending"
  want_detail="an install for de=i3 did not finish — re-run: $CMD_INSTALL --de i3 $pending_note"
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

  # 1a. A marker that names no desktop says the same behind the <id> form.
  printf 'update=0\n' >"$pending"
  doc_rc=0
  doc_out="$(run_dip --doctor 2>&1)" || doc_rc=$?
  printf 'de=i3\nupdate=0\nstarted=1700000000\n' >"$pending"
  if [[ $doc_rc -ne 1 || "$doc_out" != *"Install state: FAIL (an install did not finish ($pending) — re-run: $CMD_INSTALL --de <id> $pending_note)"* ]]; then
    echo "pending without a desktop failed (rc=$doc_rc): out=[$doc_out]"
    return 1
  fi

  # 1b. Blocking display-manager.service appends dm_wait to update=0 pending install remedy.
  printf '[Unit]\nDescription=custom\n' >"$root/dm/display-manager.service"
  want_detail="an install for de=i3 did not finish — re-run: $CMD_INSTALL --de i3 $pending_note once the Display managers check passes"
  doc_rc=0
  doc_out="$(run_dip --doctor 2>&1)" || doc_rc=$?
  rm -f -- "$root/dm/display-manager.service"
  if [[ $doc_rc -ne 1 || "$doc_out" != *"Install state: FAIL ($want_detail)"* ]]; then
    echo "pending dm_wait failed (rc=$doc_rc): out=[$doc_out]"
    return 1
  fi

  # 1c. Readable install-choices with no desktop recorded keeps the update=0 text unchanged.
  printf 'no_packages=1\n' >"$state/lightxdm/install-choices"
  want_detail="an install for de=i3 did not finish — re-run: $CMD_INSTALL --de i3 $pending_note"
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
  want_detail="an install for de=i3 did not finish — re-run: $CMD_INSTALL --de i3 $pending_note, or keep de=xfce: $CMD_INSTALL --de xfce --no-packages"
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
  want_detail="an install for de=i3 did not finish — re-run: $CMD_INSTALL --de i3 $pending_note, or keep de=xfce: $CMD_INSTALL --de xfce --no-packages once the Display managers check passes"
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
  want_detail="an install for de=xfce did not finish — re-run: $CMD_INSTALL --de xfce $pending_note"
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
  want_detail="an install for de=sway did not finish — re-run: $CMD_INSTALL --no-packages --de sway $pending_note, or keep de=xfce: $CMD_INSTALL --de xfce --no-packages"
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
  want_detail="an install for de=i3 did not finish — re-run: $CMD_INSTALL --de i3 $pending_note, or keep de=sway: $CMD_INSTALL --de sway --no-packages"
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
  # lightXDM 1.1 saved the packages and no keyring choice: a list without a keyring's packages stands for --no-keyring,
  # unless a later run saved the choice or this computer has a record of the keyring.
  local dip_case="" dip_choices=""
  for dip_case in "no-keyring" "no-flags" "custom-kwallet" "1.1-no-keyring" "1.1-gnome" "1.1-kwallet" "keyring-later" "keyring-recorded"; do
    case "$dip_case" in
      no-keyring)
        dip_choices=$'de=xfce\nno_packages=1\nno_keyring=1\n'
        want_detail="an install for de=i3 did not finish — re-run: $CMD_INSTALL --de i3 $pending_note, or keep de=xfce: $CMD_INSTALL --de xfce --no-packages --no-keyring"
        ;;
      no-flags)
        dip_choices=$'de=xfce\n'
        want_detail="an install for de=i3 did not finish — re-run: $CMD_INSTALL --de i3 $pending_note, or keep de=xfce: $CMD_INSTALL --de xfce"
        ;;
      custom-kwallet)
        dip_choices=$'de=sway\nkeyring=kwallet\n'
        want_detail="an install for de=i3 did not finish — re-run: $CMD_INSTALL --de i3 $pending_note, or keep de=sway: $CMD_INSTALL --de sway --no-packages --keyring kwallet"
        ;;
      1.1-no-keyring)
        dip_choices=$'de=xfce\nno_packages=0\npackages=xfce4 polkit-gnome\n'
        want_detail="an install for de=i3 did not finish — re-run: $CMD_INSTALL --de i3 $pending_note, or keep de=xfce: $CMD_INSTALL --de xfce --no-keyring"
        ;;
      1.1-gnome)
        dip_choices=$'de=xfce\nno_packages=0\npackages=xfce4 gnome-keyring\n'
        want_detail="an install for de=i3 did not finish — re-run: $CMD_INSTALL --de i3 $pending_note, or keep de=xfce: $CMD_INSTALL --de xfce"
        ;;
      1.1-kwallet)
        dip_choices=$'de=plasma\nno_packages=0\npackages=plasma-desktop kwallet-pam\n'
        want_detail="an install for de=i3 did not finish — re-run: $CMD_INSTALL --de i3 $pending_note, or keep de=plasma: $CMD_INSTALL --de plasma"
        ;;
      keyring-later)
        dip_choices=$'de=xfce\nno_packages=0\npackages=xfce4 polkit-gnome\nkeyring=gnome\nno_keyring=0\n'
        want_detail="an install for de=i3 did not finish — re-run: $CMD_INSTALL --de i3 $pending_note, or keep de=xfce: $CMD_INSTALL --de xfce"
        ;;
      keyring-recorded)
        dip_choices=$'de=xfce\nno_packages=0\npackages=xfce4 polkit-gnome\n'
        want_detail="an install for de=i3 did not finish — re-run: $CMD_INSTALL --de i3 $pending_note, or keep de=xfce: $CMD_INSTALL --de xfce"
        printf 'gnome\n' >"$etc/lightxdm/pam-keyring"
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
  rm -f -- "$etc/lightxdm/pam-keyring"
  printf 'de=xfce\nno_packages=1\n' >"$state/lightxdm/install-choices"

  # 3. Healthy xfce install with update=1 pending marker reports Install state FAIL naming the update command.
  printf 'de=xfce\nupdate=1\nstarted=1700000003\n' >"$pending"
  want_detail="$update_cmd did not finish — re-run it (if it still runs in another window, wait for it)"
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

  # 5. A stopped first install: every row names its desktop. While its programs are missing --recover and --fix stop, so
  #    the rows for the home files name the install itself, which also disables and records the display manager.
  local rerun="$CMD_INSTALL --de i3 $pending_note" dip_entry="$home/.config/autostart/lightxdm-gpg-agent-tty.desktop" want_row="" dip_shell=""
  local -a want_rows=()
  check_dip_rows() {
    doc_out="$(DIP_SDDM=1 run_dip --doctor 2>&1)" || true
    doc_js="$(DIP_SDDM=1 run_dip --doctor --json 2>&1)" || true
    for want_row in "$@"; do
      if [[ $'\n'"$doc_out"$'\n' != *$'\n'"$want_row"$'\n'* ]]; then
        echo "$dip_case: no row [$want_row] in out=[$doc_out]"
        return 1
      fi
    done
    if [[ "$doc_out$doc_js" == *"<id>"* ]]; then
      echo "$dip_case: a placeholder although the desktop is known: out=[$doc_out] json=[$doc_js]"
      return 1
    fi
    if command -v python3 >/dev/null 2>&1 && ! JSON_OUT="$doc_js" DOC_OUT="$doc_out" PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
lines = os.environ["DOC_OUT"].splitlines()
for c in json.loads(os.environ["JSON_OUT"])["checks"]:
    if c["status"] in ("warn", "fail"):
        assert f"{c['name']}: {c['status'].upper()} ({c['detail']})" in lines, c
PY
    then
      echo "$dip_case: prose and JSON differ: out=[$doc_out] json=[$doc_js]"
      return 1
    fi
  }
  rm -rf -- "$home" "$pending"
  rm -f -- "$state/lightxdm/install-choices"
  mkdir -p "$home"
  printf 'de=i3\nupdate=0\nstarted=1700000005\n' >"$pending"
  dip_case="first install, programs missing"
  want_rows=("Session launcher: FAIL (missing $home/.wayland-session or $home/.xinitrc — re-run $rerun)"
    "Login shell auto-start: FAIL (~/.bash_profile is missing or lacks TTY1 auto-start trigger — restore with: $rerun)"
    "Helper dotfiles: FAIL ($dip_entry is missing — inspect or restore with: $rerun)"
    "Display managers: FAIL (sddm enabled — the install that Install state says to re-run disables each enabled display manager and records it for uninstall.sh)")
  check_dip_rows "${want_rows[@]}" || return 1
  # Model a host with i3 in the system search path without installing it there.
  mkdir "$root/host"
  cp "$bin/startxfce4" "$root/host/i3"
  # shellcheck disable=SC2016  # Bash reads the installer's PATH at startup.
  printf '[[ :$PATH: != *:/usr/bin:* && :$PATH: != *:/bin:* ]] || PATH=%q:$PATH\n' "$root/host" >"$root/host-path"
  dip_case="first install, symlinked install-choices"
  ln -s "$root/outside_pending" "$state/lightxdm/install-choices"
  BASH_ENV="$root/host-path" check_dip_rows "Install choices: FAIL ($state/lightxdm/install-choices is a symlink; re-run $rerun)" \
    "${want_rows[1]}" || return 1
  rm -f -- "$state/lightxdm/install-choices"
  dip_case="first install, custom desktop"
  printf 'de=sway\nupdate=0\nstarted=1700000005\n' >"$pending"
  check_dip_rows "Session launcher: FAIL (missing $home/.wayland-session or $home/.xinitrc — re-run $CMD_INSTALL --no-packages --de sway $pending_note)" || return 1

  # A pause marker there: the row names no --resume-autostart, which needs a saved desktop, and its command works.
  dip_case="first install, paused"
  mkdir -p "$home/.config/lightxdm"
  : >"$home/.config/lightxdm/no-autostart"
  check_dip_rows || return 1
  if [[ "$doc_out" != *"Auto-start pause: FAIL ("*", then resume: rm ~/.config/lightxdm/no-autostart)"* || "$doc_out$doc_js" == *"--resume-autostart"* ]]; then
    echo "$dip_case: out=[$doc_out]"
    return 1
  fi
  rm -- "$home/.config/lightxdm/no-autostart"
  check_dip_rows "Auto-start status: ok (not paused)" || return 1

  # 6. Once i3 runs, --recover and --fix work with its id, and the rows go away after them.
  printf 'de=i3\nupdate=0\nstarted=1700000005\n' >"$pending"
  cp "$bin/startxfce4" "$bin/i3"
  # The takeover preview of a waiting .pacnew stops without a desktop too, so the row names the one of this install.
  dip_case="first install, waiting .pacnew"
  cp "$etc/pam.d/login" "$etc/pam.d/login.pacnew"
  printf 'gnome\n' >"$etc/lightxdm/pam-keyring"
  check_dip_rows "PAM .pacnew: WARN ($etc/pam.d/login.pacnew waiting — merge carefully without dropping lightXDM PAM lines, or preview automatic takeover with: $CMD_INSTALL --pam-only --take-pacnew --de i3 --dry-run)" || return 1
  doc_out="$(run_dip --pam-only --take-pacnew --de i3 --dry-run 2>&1)" || true
  if [[ "$doc_out" != *"Desktop: i3 (--pam-only"* ]]; then
    echo "$dip_case: the preview stops before its desktop is known: out=[$doc_out]"
    return 1
  fi
  rm -- "$etc/pam.d/login.pacnew" "$etc/lightxdm/pam-keyring"
  dip_case="first install, programs present"
  want_rows=("Login shell auto-start: FAIL (~/.bash_profile is missing or lacks TTY1 auto-start trigger — restore with: $CMD_INSTALL --recover --de i3)"
    "Helper dotfiles: FAIL ($dip_entry is missing — inspect or restore with: $CMD_INSTALL --fix --de i3)")
  check_dip_rows "${want_rows[@]}" || return 1
  if [[ $EUID -ne 0 ]]; then
    dip_case="first install, after --recover"
    doc_out="$(run_dip --recover --de i3 2>&1)" || { echo "$dip_case: out=[$doc_out]"; return 1; }
    check_dip_rows "Login shell auto-start: ok (/bin/bash via ~/.bash_profile)" "Session launcher: ok ($home/.xinitrc via startx)" || return 1
    if [[ "$doc_out" == *"Helper dotfiles:"* ]]; then
      echo "$dip_case: the helper row stays: out=[$doc_out]"
      return 1
    fi
    rm -f -- "$dip_entry"
    doc_out="$(run_dip --fix --de i3 2>&1)" || true
    if [[ ! -f "$dip_entry" ]]; then
      echo "$dip_case: --fix --de i3 did not restore the helper: out=[$doc_out]"
      return 1
    fi
    # An older copy that lightXDM recorded: --update has no saved desktop to work with.
    dip_case="first install, older profile"
    echo '# older' >>"$home/.bash_profile"
    sed -i "s/^.*  \.bash_profile\$/$(sha256sum <"$home/.bash_profile" | cut -c1-64)  .bash_profile/" "$state/lightxdm/installed-dotfiles"
    check_dip_rows "Outdated dotfiles: WARN ($home/.bash_profile — refresh with: $CMD_INSTALL --recover --de i3)" || return 1

    # 7. A stopped switch from xfce to i3: --update refuses, so --recover is what refreshes the files of xfce.
    dip_case="stopped switch"
    run_dip --recover --de i3 >/dev/null 2>&1 || return 1
    rm -- "$bin/i3"
    printf 'de=xfce\nno_packages=1\n' >"$state/lightxdm/install-choices"
    check_dip_rows "Outdated dotfiles: WARN ($home/.xinitrc — refresh with: $CMD_INSTALL --recover)" \
      "Display managers: FAIL (sddm enabled — disable with: $CMD_INSTALL --fix (or: sudo systemctl disable sddm.service))" || return 1
    for dip_choices in $'de=xfce\nupdate=0\n' $'de=i3\nupdate=1\n'; do
      dip_case="--update runs with marker ${dip_choices//$'\n'/ }"
      printf '%s' "$dip_choices" >"$pending"
      check_dip_rows "Outdated dotfiles: WARN ($home/.xinitrc — refresh with: $update_cmd)" || return 1
    done
    dip_case="stopped switch"
    printf 'de=i3\nupdate=0\nstarted=1700000005\n' >"$pending"
    doc_out="$(run_dip --recover 2>&1)" || { echo "$dip_case: out=[$doc_out]"; return 1; }
    check_dip_rows "Session launcher: ok ($home/.xinitrc via startx for de=xfce)" || return 1
    if [[ "$doc_out" == *"Outdated dotfiles:"* ]] || ! cmp -s "$home/.xinitrc" "$REPO_ROOT/dotfiles/.xinitrc-xfce"; then
      echo "$dip_case: --recover left the files of i3: out=[$doc_out]"
      return 1
    fi

    # 8. The same switch once i3 is there and xfce is gone: --recover and --fix stop on the missing startxfce4, so no row
    #    names them, and the install that finishes the switch does what the rows ask for.
    dip_case="stopped switch, saved desktop gone"
    mv -- "$bin/startxfce4" "$bin/i3"
    echo '# older' >>"$home/.bash_profile"
    sed -i "s/^.*  \.bash_profile\$/$(sha256sum <"$home/.bash_profile" | cut -c1-64)  .bash_profile/" "$state/lightxdm/installed-dotfiles"
    rm -f -- "$dip_entry"
    : >"$etc/lightxdm/gnome-session-type.conf"
    : >"$home/.Xauthority-c"
    age_xauthority_lock "$home/.Xauthority-c"
    for dip_shell in "/bin/bash" "/usr/bin/zsh" "/usr/bin/zsh old-block"; do
      want_rows=("Outdated dotfiles: WARN ($home/.bash_profile $home/.xinitrc — refresh with: $rerun)"
        "Helper dotfiles: FAIL ($dip_entry is missing — inspect or restore with: $rerun)"
        "Display managers: FAIL (sddm enabled — the install that Install state says to re-run disables each enabled display manager and records it for uninstall.sh)"
        "Xauthority: WARN (possibly stale xauth lock $home/.Xauthority-c — finish the install that Install state says to re-run, then run $CMD_INSTALL --doctor again to recheck before removal)")
      case "$dip_shell" in
        */zsh) want_rows+=("Login shell auto-start: FAIL (zsh login shell lacks TTY1 auto-start block in ~/.zprofile — run: $CMD_INSTALL --setup-shell zsh)") ;;
        *old-block)
          printf '%s\n' '# >>> lightXDM TTY1 auto-start >>>' 'exec startx' '# <<< lightXDM TTY1 auto-start <<<' >"$home/.zprofile"
          want_rows+=("Login shell auto-start: WARN (zsh TTY1 auto-start block in ~/.zprofile is outdated — refresh with: $CMD_INSTALL --setup-shell zsh)")
          ;;
      esac
      DIP_SHELL="${dip_shell% *}" XAUTHORITY_FILE="$home/.Xauthority" check_dip_rows "${want_rows[@]}" || return 1
      if [[ "$doc_out$doc_js" == *"$CMD_INSTALL --recover"* || "$doc_out$doc_js" == *"$CMD_INSTALL --fix"* ||
        "$doc_out" != *"PAM GNOME session type: WARN ("*" — fix with: $rerun)"* ]]; then
        echo "$dip_case: a command that stops in this state, or no install for the GNOME file: out=[$doc_out]"
        return 1
      fi
    done
    # The owner of the shared login settings is another user here, so the install needs no sudo.
    printf '%s\n' "$((EUID + 2000))" >"$etc/lightxdm/owner-uid"
    chmod 644 "$etc/lightxdm/owner-uid"
    doc_out="$(MACHINE_OWNER_FILE="$etc/lightxdm/owner-uid" run_dip --de i3 --no-packages 2>&1)" ||
      { echo "$dip_case: the install failed: out=[$doc_out]"; return 1; }
    rm -f -- "$etc/lightxdm/owner-uid" "$home/.Xauthority-c"
    check_dip_rows "Install choices: ok (de=i3, --no-packages)" "Session launcher: ok ($home/.xinitrc via startx for de=i3)" || return 1
    if [[ "$doc_out" == *"Outdated dotfiles:"* || "$doc_out" == *"Helper dotfiles:"* || "$doc_out" == *"Install state:"* ]]; then
      echo "$dip_case: rows stay after the install: out=[$doc_out]"
      return 1
    fi

    # 8b. Once the files or the PAM lines of the new desktop are in place, the rows judge that one: nothing asks for the
    #     removal of its launcher or lines, and only the Install rows still name the desktop that is gone ($1).
    switch_rows() {
      local gone="$1" other_rows=""
      shift
      check_dip_rows "$@" || return 1
      other_rows="$(grep -v '^Install ' <<<"$doc_out")"
      if [[ "$other_rows" == *"--de $gone"* || "$other_rows" == *"de=$gone"* || "$doc_out$doc_js" == *"--resume-autostart"* ||
        "$doc_out" != *"Install choices: ok (de=$gone"*"Install state: FAIL ("*", or keep de=$gone: "* ]]; then
        echo "$dip_case: a row for the desktop that is gone, or no Install rows: out=[$doc_out]"
        return 1
      fi
    }
    dip_case="stopped switch to Wayland, saved desktop gone, paused"
    cp "$bin/i3" "$bin/startplasma-wayland"
    cp "$bin/i3" "$bin/dbus-run-session"
    cp "$REPO_ROOT/dotfiles/.xinitrc-xfce" "$home/.xinitrc"
    cp "$REPO_ROOT/dotfiles/.wayland-session-plasma" "$home/.wayland-session"
    chmod 755 "$home/.wayland-session"
    : >"$home/.config/lightxdm/no-autostart"
    rm -f -- "$etc/lightxdm/gnome-session-type.conf"
    printf 'kwallet\n' >"$etc/lightxdm/pam-keyring"
    cp "$etc/pam.d/login" "$root/login.plain"
    printf '%s\n' "$PAM_KWALLET_AUTH" "$PAM_KWALLET_SESSION" >>"$etc/pam.d/login"
    cp "$root/login.plain" "$etc/pam.d/login.pacnew"
    printf 'de=xfce\nno_packages=1\n' >"$state/lightxdm/install-choices"
    printf 'de=plasma\nupdate=0\nstarted=1700000005\n' >"$pending"
    want_row="PAM .pacnew: WARN ($etc/pam.d/login.pacnew waiting — merge carefully without dropping lightXDM PAM lines, or preview automatic takeover with: $CMD_INSTALL --pam-only --take-pacnew --de plasma --dry-run)"
    want_rows=("Session launcher: ok ($home/.wayland-session, Wayland for de=plasma)" "$want_row")
    switch_rows xfce "${want_rows[@]}" || return 1
    if [[ "$doc_out" != *"Auto-start pause: FAIL ("*", then resume: rm ~/.config/lightxdm/no-autostart)"* || "$doc_js" != *'"de": "plasma"'* ||
      "$doc_out" == *"PAM keyring state:"* || "$doc_out" == *"PAM keyring: FAIL"* ]]; then
      echo "$dip_case: out=[$doc_out] json=[$doc_js]"
      return 1
    fi
    # The saved --no-keyring says nothing about lines that the new install added: they are completed, not removed.
    dip_case="stopped switch, saved desktop gone, saved --no-keyring"
    printf 'de=xfce\nno_packages=1\nno_keyring=1\n' >"$state/lightxdm/install-choices"
    { cat "$root/login.plain"; printf '%s\n' "$PAM_KWALLET_AUTH"; } >"$etc/pam.d/login"
    switch_rows xfce "${want_rows[@]}" \
      "PAM keyring: FAIL (partial keyring PAM lines in $etc/pam.d/login — missing auth or session line; restore with: $CMD_INSTALL --pam-only --de plasma)" || return 1
    rm -f -- "$etc/pam.d/login.pacnew" "$home/.config/lightxdm/no-autostart" "$home/.wayland-session"

    # GNOME needs a session type in the login file; the desktop that follows it does not. An empty SESSION_ROOT hides a
    # GNOME of the host.
    dip_case="stopped switch from GNOME, GNOME gone"
    cp "$bin/i3" "$bin/startxfce4"
    printf 'gnome\n' >"$etc/lightxdm/pam-keyring"
    { cat "$root/login.plain"; printf '%s\n' "$PAM_GNOME_KEYRING_AUTH" "$PAM_GNOME_KEYRING_SESSION"; } >"$etc/pam.d/login"
    printf 'de=gnome\nno_packages=0\n' >"$state/lightxdm/install-choices"
    printf 'de=xfce\nupdate=0\nstarted=1700000005\n' >"$pending"
    SESSION_ROOT="$root/empty" switch_rows gnome "Session launcher: ok ($home/.xinitrc via startx for de=xfce)" "Auto-start status: ok (not paused)" || return 1
    # The keyring saved for a custom desktop is not the one of the desktop that follows it.
    dip_case="stopped switch from a custom desktop with KWallet, its template gone"
    rm -- "$etc/lightxdm/pam-keyring"
    mkdir -p "$home/.local/share/keyrings"
    echo other >"$home/.local/share/keyrings/default"
    printf 'de=customwm\nno_packages=1\nkeyring=kwallet\n' >"$state/lightxdm/install-choices"
    switch_rows customwm "Default keyring: WARN (default keyring is \"other\" (PAM unlocks login) — make login the default (seahorse, or echo login > $home/.local/share/keyrings/default))" || return 1
    printf 'de=gnome\nno_packages=0\n' >"$state/lightxdm/install-choices"
    dip_case="stopped switch from GNOME before its files, GNOME gone"
    cp "$root/login.plain" "$etc/pam.d/login"
    rm -- "$home/.xinitrc"
    SESSION_ROOT="$root/empty" switch_rows gnome "Session launcher: FAIL (missing $home/.xinitrc for de=xfce — restore with: $CMD_INSTALL --de xfce $pending_note)" || return 1

    # With the saved desktop still there, --recover brings it back and the rows stay about it.
    dip_case="stopped switch to Wayland, saved desktop present, paused"
    cp "$REPO_ROOT/dotfiles/.xinitrc-xfce" "$home/.xinitrc"
    cp "$REPO_ROOT/dotfiles/.wayland-session-plasma" "$home/.wayland-session"
    chmod 755 "$home/.wayland-session"
    : >"$home/.config/lightxdm/no-autostart"
    printf 'de=xfce\nno_packages=1\n' >"$state/lightxdm/install-choices"
    printf 'de=plasma\nupdate=0\nstarted=1700000005\n' >"$pending"
    check_dip_rows "Session launcher: ok ($home/.xinitrc via startx for de=xfce)" \
      "Wayland launcher shadow: FAIL ($home/.wayland-session is executable and shadows X11 $home/.xinitrc for de=xfce — remove $home/.wayland-session or run: chmod -x ~/.wayland-session)" || return 1
    if [[ "$doc_out" != *"(or: $CMD_INSTALL --resume-autostart, which checks the launcher first)"* ]]; then
      echo "$dip_case: no --resume-autostart: out=[$doc_out]"
      return 1
    fi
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
  local base_rec_dry="" base_fix_dry="" base_rec_de_dry="" base_fix_de_dry=""
  local base_rec_live="" base_fix_de_live="" unchanged_case="" switch_case="" saved_de="" pending_de="" lists_files="" launcher="" starts_de=""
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
  cp "$STUB_BIN/X" "$bin/"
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

  # The note of --fix for saved desktop $1, unfinished desktop $2 and the options $3 that finish its install.
  rip_fix_note() {
    printf '%s\n' "=> Note: an install for de=$2 did not finish; --fix repairs the saved de=$1: it puts the files of de=$1 back where --fix --dry-run lists them, and otherwise leaves the launcher as it is, even one that starts de=$2; to put them back in any case: $CMD_INSTALL --recover. To finish the switch instead: $CMD_INSTALL $3 $pending_note"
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
  want_rec="=> Note: an install for de=i3 did not finish; --recover restores the saved de=xfce. To finish the switch instead: $CMD_INSTALL --de i3 $pending_note"
  want_fix="$(rip_fix_note xfce i3 "--de i3")"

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
  if [[ $rc -ne 1 || -e "$sudo_log" || ! -f "$pending" || "$(<"$pending")" != "$pending_before" ||
    "$(count_note_lines "$out")" -ne 1 || "$out" != "$want_fix"$'\n'* ||
    "$out" != *"Install state: FAIL (an install for de=i3 did not finish"* ]]; then
    echo "builtin pending healthy --fix --dry-run failed (rc=$rc): out=[$out]"
    return 1
  fi

  run_rip --resume-autostart --dry-run
  if [[ $rc -ne 0 || "$out" != "=> Note: an install for de=i3 did not finish; --resume-autostart checks the launcher for the saved de=xfce and rewrites no dotfile. To finish the switch instead: $CMD_INSTALL --de i3 $pending_note"$'\n'"TTY1 auto-start is not paused"* ]]; then
    echo "builtin pending --resume-autostart --dry-run failed (rc=$rc): out=[$out]"
    return 1
  fi

  # 3. Custom pending de=sway (update=0) vs saved de=xfce adds --no-packages via install_de_command.
  reset_rip_home 1
  printf 'de=sway\nupdate=0\nstarted=1700000001\n' >"$pending"
  pending_before="$(<"$pending")"
  want_rec="=> Note: an install for de=sway did not finish; --recover restores the saved de=xfce. To finish the switch instead: $CMD_INSTALL --no-packages --de sway $pending_note"
  want_fix="$(rip_fix_note xfce sway "--no-packages --de sway")"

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
    want_rec="=> Note: an install for de=i3 did not finish; --recover restores the saved de=xfce. To finish the switch instead: $CMD_INSTALL --de i3 $pending_note"
    want_fix="$(rip_fix_note xfce i3 "--de i3")"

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

    # 6. A switch stopped after the home files were copied: --fix does what its note and --fix --dry-run say. It leaves
    #    only a launcher of the same kind (X11 or Wayland) in a home that needs no other repair.
    mkdir -p "$root/sess/usr/bin" "$root/sess/usr/lib"
    cp "$bin/i3" "$root/sess/usr/bin/startplasma-wayland"
    cp "$bin/i3" "$root/sess/usr/lib/plasma-dbus-run-session-if-needed"
    for switch_case in "xfce i3 0" "xfce plasma 1" "plasma xfce 1" "xfce i3 1 no-trigger"; do
      read -r saved_de pending_de lists_files _ <<<"$switch_case"
      reset_rip_home 0
      printf 'de=%s\nno_packages=1\nno_keyring=1\n' "$saved_de" >"$choices"
      printf 'de=%s\nupdate=0\nstarted=1700000008\n' "$pending_de" >"$pending"
      launcher=.xinitrc
      [[ "$pending_de" != plasma ]] || launcher=.wayland-session
      cp "$REPO_ROOT/dotfiles/$launcher-$pending_de" "$home/$launcher"
      chmod 755 "$home/$launcher"
      [[ "$switch_case" != *no-trigger ]] || echo '# no trigger' >"$home/.bash_profile"
      want_fix="$(rip_fix_note "$saved_de" "$pending_de" "--de $pending_de")"
      SESSION_ROOT="$root/sess" run_rip --fix --dry-run
      if [[ -e "$sudo_log" || "$out" != "$want_fix"$'\n'* ||
        ( $lists_files -eq 1 && ( $rc -ne 0 || "$out" != *"Recovering lightXDM home session for de=$saved_de (dry run"* ) ) ||
        ( $lists_files -eq 0 && ( $rc -ne 1 || "$out" != *"Install state: FAIL"* ) ) ]]; then
        echo "stopped switch [$switch_case] --fix --dry-run failed (rc=$rc): out=[$out]"
        return 1
      fi
      SESSION_ROOT="$root/sess" run_rip --fix
      starts_de="$saved_de" launcher=.xinitrc
      [[ $lists_files -eq 1 ]] || starts_de="$pending_de"
      [[ "$starts_de" != plasma ]] || launcher=.wayland-session
      if [[ $rc -ne 1 || -e "$sudo_log" || "$out" != "$want_fix"$'\n'* ||
        ( "$starts_de" != plasma && -e "$home/.wayland-session" ) ]] ||
        ! cmp -s "$home/$launcher" "$REPO_ROOT/dotfiles/$launcher-$starts_de"; then
        echo "stopped switch [$switch_case] live --fix failed (rc=$rc): out=[$out]"
        return 1
      fi
    done
  fi
)
if rep_pending_out="$(repair_install_pending_case 2>&1)"; then
  pass "install.sh --recover and --fix note an unfinished install once and retain the marker, and the no-repair preview reports the doctor failure"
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
  local home_mode=""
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
  touch "$sysroot/usr/lib/security/"{pam_gnome_keyring.so,pam_unix.so}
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
  cp "$STUB_BIN/X" "$bin/"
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
auth       [default=ignore]   pam_gnome_keyring.so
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
        # The start file of an earlier X11 desktop stays beside the launcher that TTY1 prefers.
        cp "$REPO_ROOT/dotfiles/.xinitrc-xfce" "$home/.xinitrc"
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

  # Every row takes the time again: a loaded host needs more than the 30-second window for all of them.
  stamp_psl_attempts() {
    local now_ts
    printf -v now_ts '%(%s)T' -1
    printf '%s\n%s\n' "$((now_ts - 1))" "$now_ts" >"$home/.local/state/lightxdm/startx-attempts"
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
  for kind in gnome plasma uwsm; do
    setup_psl_fixture "$kind"
    stamp_psl_attempts
    want_detail="2 launch attempt(s) in last 30s — ${user_hint}session journal capture is off (enable for next start: $CMD_INSTALL --session-journal on)${log_alt}"
    assert_psl_row "recent-$kind" "Auto-start status" "warn" 0 "$want_detail" || return 1
  done

  setup_psl_fixture gnome
  : >"$home/.config/lightxdm/session-journal"
  stamp_psl_attempts
  want_detail="2 launch attempt(s) in last 30s — ${user_hint}check logs: journalctl -b -t lightxdm${log_alt}"
  assert_psl_row "recent-gnome-journal" "Auto-start status" "warn" 0 "$want_detail" || return 1

  for kind in xfce sway; do
    setup_psl_fixture "$kind"
    : >"$home/.config/lightxdm/session-journal"
    stamp_psl_attempts
    want_detail="2 launch attempt(s) in last 30s — check logs: journalctl -b -t lightxdm${log_alt}"
    assert_psl_row "recent-$kind-journal" "Auto-start status" "warn" 0 "$want_detail" || return 1
  done

  setup_psl_fixture xfce
  stamp_psl_attempts
  want_detail="2 launch attempt(s) in last 30s — check ~/.local/share/xorg/Xorg.0.log${log_alt} (or enable journal capture for next start: $CMD_INSTALL --session-journal on)"
  assert_psl_row "recent-x11" "Auto-start status" "warn" 0 "$want_detail" || return 1

  psl_xdg_data="$custom_xdg"
  stamp_psl_attempts
  want_detail="2 launch attempt(s) in last 30s — check $custom_xdg/xorg/Xorg.0.log${log_alt} (or enable journal capture for next start: $CMD_INSTALL --session-journal on)"
  assert_psl_row "recent-x11-custom-xdg" "Auto-start status" "warn" 0 "$want_detail" || return 1
  psl_xdg_data=""

  for kind in sway uwsm-app; do
    setup_psl_fixture "$kind"
    stamp_psl_attempts
    want_detail="2 launch attempt(s) in last 30s — session journal capture is off (enable for next start: $CMD_INSTALL --session-journal on)"
    assert_psl_row "recent-$kind-none" "Auto-start status" "warn" 0 "$want_detail" || return 1
  done

  # After --recover --de xfce, TTY1 starts Xfce although a Wayland desktop is still the saved one.
  for kind in plasma sway; do
    setup_psl_fixture "$kind"
    rm -f -- "$home/.wayland-session"
    cp "$REPO_ROOT/dotfiles/.xinitrc-xfce" "$home/.xinitrc"
    stamp_psl_attempts
    want_detail="check ~/.local/share/xorg/Xorg.0.log${log_alt} (or enable journal capture for next start: $CMD_INSTALL --session-journal on)"
    assert_psl_row "recent-$kind-recovered" "Auto-start status" "warn" 1 "2 launch attempt(s) in last 30s — $want_detail" || return 1
    : >"$home/.config/lightxdm/no-autostart"
    assert_psl_row "paused-$kind-recovered" "Auto-start pause" "fail" 1 "$pause_head — $want_detail$resume_tail" || return 1
  done

  # Plasma's own launcher, switched off after the pause, is still the one that crashed.
  setup_psl_fixture plasma
  cp "$REPO_ROOT/dotfiles/.xinitrc-xfce" "$home/.xinitrc"
  : >"$home/.config/lightxdm/no-autostart"
  touch -d '@1700000700' "$home/.config/lightxdm/no-autostart"
  touch -d '@1700000100' "$home/.wayland-session"
  chmod a-x "$home/.wayland-session"
  want_detail="${user_hint}session journal capture is off (enable for next start: $CMD_INSTALL --session-journal on)$log_alt"
  assert_psl_row "paused-plasma-switched-off" "Auto-start pause" "fail" 1 "$pause_head — $want_detail$resume_tail" || return 1

  # The same after a recovery to a Wayland desktop. Budgie writes to no journal, also while Plasma is the saved desktop.
  for kind in xfce:plasma xfce:budgie plasma:budgie; do
    setup_psl_fixture "${kind%:*}"
    install -m755 "$REPO_ROOT/dotfiles/.wayland-session-${kind#*:}" "$home/.wayland-session"
    stamp_psl_attempts
    want_detail="session journal capture is off (enable for next start: $CMD_INSTALL --session-journal on)"
    [[ "$kind" == *:budgie ]] || want_detail="$user_hint$want_detail$log_alt"
    assert_psl_row "recent-$kind" "Auto-start status" "warn" 1 "2 launch attempt(s) in last 30s — $want_detail" || return 1
    : >"$home/.config/lightxdm/no-autostart"
    assert_psl_row "paused-$kind" "Auto-start pause" "fail" 1 "$pause_head — $want_detail$resume_tail" || return 1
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
        stamp_psl_attempts
        ;;
      recent-journal)
        : >"$home/.config/lightxdm/session-journal"
        stamp_psl_attempts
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

# --- A keyring auth line of an older release in the login file ---
doctor_old_keyring_case() {
  local login="$doctor_etc/pam.d/login" now="$PAM_GNOME_KEYRING_AUTH" old out rc want other
  local module="$doctor_root/usr/lib/security/pam_gnome_keyring.so"
  local -a hint=()
  mkdir -p "$doctor_dir/old_keyring_bin"
  cat >"$doctor_dir/old_keyring_bin/sudo" <<'EOF'
#!/usr/bin/env bash
[[ "$1" != -v ]] || exit 0
exec "$@"
EOF
  chmod +x "$doctor_dir/old_keyring_bin/sudo"
  # The older lines, each in the place of the current one.
  for old in "auth       optional   pam_gnome_keyring.so" "auth       optional   pam_gnome_keyring.so auto_start"; do
    reset_doctor_gnome_fixture
    out="$(<"$login")"
    printf '%s\n' "${out/"$now"/"$old"}" >"$login"
    want="$login has a keyring line of an older lightXDM ($old), which accepts a wrong password when no other rule decides — replace it with: $CMD_INSTALL --pam-only --de gnome"
    rc=0
    out="$(run_doctor_cmd --doctor 2>&1)" || rc=$?
    if [[ $rc -ne 0 || "$(grep '^PAM keyring:' <<<"$out")" != "PAM keyring: WARN ($want)" ||
      "$out" != *"Doctor: PASS (0 issue(s), 1 warning(s))"* ]]; then
      echo "[$old] rc=$rc out=[$out]"
      return 1
    fi
    if ! out="$(run_doctor_cmd --doctor --json 2>&1)" || ! JSON_OUT="$out" WANT="$want" python3 -B - 2>&1 <<'PY'; then
import json, os
d = json.loads(os.environ["JSON_OUT"])
rows = [c for c in d["checks"] if c["name"] == "PAM keyring"]
assert rows == [{"name": "PAM keyring", "status": "warn", "detail": os.environ["WANT"]}] and d["warnings"] == 1, d
PY
      echo "[$old] json=[$out]"
      return 1
    fi
    # The command it names, as printed, takes the line away and the warning with it.
    read -r -a hint <<<"${want#*"$CMD_INSTALL "}"
    if ! out="$(DOCTOR_PATH="$doctor_dir/old_keyring_bin:$doctor_bin:/usr/bin:/bin" run_doctor_cmd "${hint[@]}" </dev/null 2>&1)" ||
      grep -Fxq -- "$old" "$login" || ! grep -Fxq -- "$now" "$login"; then
      echo "[$old] ${hint[*]}: out=[$out] login=[$(<"$login")]"
      return 1
    fi
    out="$(run_doctor_cmd --doctor 2>&1)" || :
    if [[ "$(grep '^PAM keyring:' <<<"$out")" != "PAM keyring: ok ($login)" ]]; then
      echo "[$old] after ${hint[*]}: out=[$out]"
      return 1
    fi
  done

  # Another keyring row beside it, for a missing session line or module file, does not hide the warning.
  old="auth       optional   pam_gnome_keyring.so"
  for other in "PAM keyring: FAIL (recorded gnome keyring lines missing from $login — restore with: $CMD_INSTALL --pam-only --de gnome)" \
    "PAM keyring module: FAIL ($module missing — install gnome-keyring)"; do
    reset_doctor_gnome_fixture
    out="$(<"$login")"
    out="${out/"$now"/"$old"}"
    if [[ "$other" == "PAM keyring module:"* ]]; then
      rm -- "$module"
    else
      out="$(grep -Fvx -- "$PAM_GNOME_KEYRING_SESSION" <<<"$out")"
    fi
    printf '%s\n' "$out" >"$login"
    want="$other"$'\n'"PAM keyring: WARN ($login has a keyring line of an older lightXDM ($old), which accepts a wrong password when no other rule decides — replace it with: $CMD_INSTALL --pam-only --de gnome)"
    rc=0
    out="$(run_doctor_cmd --doctor 2>&1)" || rc=$?
    if [[ $rc -ne 1 || "$(grep '^PAM keyring' <<<"$out")" != "$want" || "$out" != *"Doctor: FAIL (1 issue(s), 1 warning(s) found above)"* ]]; then
      echo "beside [$other] rc=$rc out=[$out]"
      return 1
    fi
    out="$(run_doctor_cmd --doctor --json 2>&1)" || :
    if ! JSON_OUT="$out" WANT="$want" python3 -B - 2>&1 <<'PY'; then
import json, os
d = json.loads(os.environ["JSON_OUT"])
rows = [f'{c["name"]}: {c["status"].upper()} ({c["detail"]})' for c in d["checks"] if c["name"].startswith("PAM keyring")]
assert "\n".join(rows) == os.environ["WANT"] and (d["issues"], d["warnings"]) == (1, 1), d
PY
      echo "beside [$other] json=[$out]"
      return 1
    fi
    : >"$module"
  done

  # No warning: the older KWallet line, which never accepts a wrong password, and a line of the user's own.
  for old in "$now"$'\n'"auth       optional   pam_kwallet5.so" "auth optional pam_gnome_keyring.so"; do
    reset_doctor_gnome_fixture
    out="$(<"$login")"
    printf '%s\n' "${out/"$now"/"$old"}" >"$login"
    out="$(run_doctor_cmd --doctor 2>&1)" || :
    if [[ "$(grep '^PAM keyring:' <<<"$out")" != "PAM keyring: ok ($login)" ]]; then
      echo "none for [$old]: out=[$out]"
      return 1
    fi
  done
  # That command would leave the line without a backup, with a symlink for one, or when the backup holds the line too;
  # the backup of an install before 2026-11-03 serves it as well.
  reset_doctor_gnome_fixture
  out="$(<"$login")"
  printf '%s\n' "${out/"$now"/"auth       optional   pam_gnome_keyring.so"}" >"$login"
  for old in none symlink same legacy; do
    rm -f -- "$login.lightxdm.bak"
    want="change it by hand to: $now"
    case "$old" in
      symlink) ln -s -- "$login" "$login.lightxdm.bak" ;;
      same) cp -- "$login" "$login.lightxdm.bak" ;;
      legacy)
        printf '%s\n' '#%PAM-1.0' 'auth       include      system-local-login' >"$login.lightxde.bak.1751000000"
        want="replace it with: $CMD_INSTALL --pam-only --de gnome"
        ;;
    esac
    out="$(run_doctor_cmd --doctor 2>&1)" || :
    if [[ "$(grep '^PAM keyring:' <<<"$out")" != "PAM keyring: WARN ("*"no other rule decides — $want)" ]]; then
      echo "backup $old: out=[$out]"
      return 1
    fi
  done
  # A desktop of the user's own, without a keyring record: the command names the backend of the line.
  printf 'de=customwm\nno_packages=1\n' >"$doctor_state/lightxdm/install-choices"
  rm -- "$login.lightxde.bak.1751000000" "$doctor_etc/lightxdm/pam-keyring"
  printf '%s\n' '#%PAM-1.0' 'auth       include      system-local-login' "auth       optional   pam_gnome_keyring.so" \
    "$PAM_GNOME_KEYRING_SESSION" >"$login"
  printf '#%%PAM-1.0\n' >"$login.lightxdm.bak"
  out="$(run_doctor_cmd --doctor 2>&1)" || :
  if [[ "$(grep '^PAM keyring:' <<<"$out")" != *"no other rule decides — replace it with: $CMD_INSTALL --pam-only --de customwm --keyring gnome)" ]]; then
    echo "custom desktop: out=[$out]"
    return 1
  fi
}
if old_keyring_out="$(doctor_old_keyring_case)"; then
  pass "install.sh --doctor [--json] warns about a keyring auth line of an older release, and the command it names replaces the line"
else
  fail "install.sh --doctor with a keyring auth line of an older release: $old_keyring_out"
fi
rm -rf -- "$doctor_dir/old_keyring_bin"

# --- no_keyring=1 with the keyring record and lines that an earlier install left behind ---
doctor_keyring_off_case() {
  local login="$doctor_etc/pam.d/login" kw_module="$doctor_root/usr/lib/security/pam_kwallet5.so"
  local gnome_module="$doctor_root/usr/lib/security/pam_gnome_keyring.so" old_row
  local choices=$'de=gnome\nno_packages=1\nno_keyring=1' off="keyring unlock is off (--no-keyring), so remove the"
  local by_command="with: $CMD_UNINSTALL --keyring-only" state record lines active want out
  local -a remedy=()
  old_row="PAM keyring: WARN ($login has a keyring line of an older lightXDM (auth       optional   pam_gnome_keyring.so), which accepts a wrong password when no other rule decides — $off pam_gnome_keyring.so lines $by_command)"
  for state in none unreadable whole other half foreign-half old old-foreign-half old-half old-no-module no-module own-half own-kwallet; do
    [[ $EUID -ne 0 || "$state" != unreadable ]] || continue
    reset_doctor_gnome_fixture
    printf '%s\n' "$choices" >"$doctor_state/lightxdm/install-choices"
    mkdir -p "$doctor_home/.local/share/keyrings"
    printf 'other\n' >"$doctor_home/.local/share/keyrings/default"
    printf '[Wallet]\nDefault Wallet=other\n' >"$doctor_home/.config/kwalletrc"
    : >"$kw_module"
    : >"$gnome_module"
    # $active: what the recorded lines still unlock, so that its default keyring is checked.
    record=gnome lines="" active="" want=""
    case "$state" in
      unreadable) want="PAM keyring state: WARN ($doctor_etc/lightxdm/pam-keyring: unknown (needs root))" ;;
      whole)
        lines="$PAM_GNOME_KEYRING_AUTH"$'\n'"$PAM_GNOME_KEYRING_SESSION" active='default keyring is "other"'
        want="PAM keyring: ok ($login)"
        ;;
      other | no-module)
        record=kwallet lines="$PAM_KWALLET_AUTH"$'\n'"$PAM_KWALLET_SESSION" active='default wallet is "other"'
        want="PAM keyring: ok ($login)"
        if [[ "$state" == no-module ]]; then
          rm -- "$kw_module"
          want="PAM keyring module: FAIL ($kw_module missing — $off pam_kwallet5.so lines $by_command)"
        fi
        ;;
      half)
        lines="$PAM_GNOME_KEYRING_SESSION"
        want="PAM keyring: WARN (partial keyring PAM lines in $login — missing auth or session line; $off pam_gnome_keyring.so lines $by_command)"
        ;;
      foreign-half)
        record=kwallet lines="$PAM_KWALLET_AUTH"
        want="PAM keyring: WARN (partial keyring PAM lines in $login — missing auth or session line; $off pam_kwallet5.so lines $by_command)"
        ;;
      old | old-foreign-half | old-no-module)
        lines="auth       optional   pam_gnome_keyring.so"$'\n'"$PAM_GNOME_KEYRING_SESSION" active='default keyring is "other"'
        want="$old_row"
        if [[ "$state" == old-foreign-half ]]; then
          lines+=$'\n'"$PAM_KWALLET_AUTH"
          want="PAM keyring: WARN (partial keyring PAM lines in $login — missing auth or session line; $off pam_kwallet5.so lines $by_command)"$'\n'"$old_row"
        elif [[ "$state" == old-no-module ]]; then
          rm -- "$gnome_module"
          want="PAM keyring module: FAIL ($gnome_module missing — $off pam_gnome_keyring.so lines $by_command)"$'\n'"$old_row"
        fi
        ;;
      old-half)
        lines="auth       optional   pam_gnome_keyring.so"
        want="PAM keyring: WARN (partial keyring PAM lines in $login — missing auth or session line; $off pam_gnome_keyring.so lines $by_command)"$'\n'"$old_row"
        ;;
      own-half)
        lines="auth optional pam_gnome_keyring.so"
        want="PAM keyring: WARN (partial keyring PAM lines in $login — missing auth or session line; $off pam_gnome_keyring.so lines by hand)"
        ;;
      own-kwallet) # without force_run KWallet stays locked, as a user without keyring unlock wants it
        record=kwallet lines=$'auth optional pam_kwallet5.so\nsession optional pam_kwallet5.so' active='default wallet is "other"'
        want="PAM keyring: ok ($login)"
        ;;
    esac
    printf '%s\n' "$record" >"$doctor_etc/lightxdm/pam-keyring"
    [[ "$state" != unreadable ]] || chmod 000 -- "$doctor_etc/lightxdm/pam-keyring"
    out="$(grep -v pam_gnome_keyring "$login")"
    printf '%s\n' "$out" ${lines:+"$lines"} >"$login"
    cp -- "$login" "$doctor_dir/keyring_off_login"

    out="$(run_doctor_cmd --doctor 2>&1)" || :
    if [[ "$(grep '^PAM .*keyring' <<<"$out")" != "$want" || "$out" == *"--pam-only"* ||
      "$(grep -o '^Default keyring: WARN (default [a-z]* is "other"' <<<"$out")" != "${active:+Default keyring: WARN ($active}" ]]; then
      echo "[$state] out=[$out]"
      return 1
    fi
    out="$(run_doctor_cmd --doctor --json 2>&1)" || :
    if ! JSON_OUT="$out" WANT="$want" python3 -B - 2>&1 <<'PY'; then
import json, os
rows = [c for c in json.loads(os.environ["JSON_OUT"])["checks"] if c["name"].startswith("PAM ") and "keyring" in c["name"]]
text = [f'{c["name"]}: {"ok" if c["status"] == "ok" else c["status"].upper()} ({c["detail"]})' for c in rows]
assert "\n".join(text) == os.environ["WANT"], rows
PY
      echo "[$state] json=[$out]"
      return 1
    fi
    local dry_rc=0 want_dry_rc=0 want_dry="Nothing to fix for de=gnome (dry run)"
    if [[ "$want" == *"PAM keyring module: FAIL"* ]]; then
      want_dry_rc=1
      want_dry="Doctor: FAIL"
    fi
    out="$(run_doctor_cmd --fix --dry-run 2>&1)" || dry_rc=$?
    if [[ $dry_rc -ne $want_dry_rc || "$out" != *"$want_dry"* ]]; then
      echo "[$state] --fix --dry-run: out=[$out]"
      return 1
    fi
    out="$(run_doctor_cmd --fix --non-interactive </dev/null 2>&1)" || :
    if [[ "$out" != *"Nothing to fix for gnome"* || -e "$doctor_dir/sudo.log" ||
      "$(<"$doctor_state/lightxdm/install-choices")" != "$choices" ]] || ! cmp -s -- "$login" "$doctor_dir/keyring_off_login"; then
      echo "[$state] --fix: out=[$out] login=[$(<"$login")]"
      return 1
    fi

    # The command it names, as printed, ends the complaint and leaves the choice and GNOME's block alone.
    [[ $can_unshare -eq 1 && "$want" == *"$by_command)" ]] || continue
    read -r -a remedy <<<"${by_command#with: }"
    if ! out="$(env -u SUDO_USER TARGET_HOME= LOGIN_FILE="$login" PAM_KEYRING_STATE="$doctor_etc/lightxdm/pam-keyring" \
      PAM_LOGIN_BASE_STATE="$doctor_etc/lightxdm/pam-login-base" GNOME_SESSION_TYPE_DEST="$doctor_etc/lightxdm/gnome-session-type.conf" \
      OVERRIDE_DIR="$doctor_etc/getty@tty1.service.d" POLKIT_RULE="$doctor_etc/polkit.rules" \
      DM_STATE_FILE="$doctor_etc/lightxdm/disabled-display-managers" unshare -r "${remedy[@]}" </dev/null 2>&1)"; then
      echo "[$state] ${remedy[*]}: out=[$out]"
      return 1
    fi
    out="$(run_doctor_cmd --doctor 2>&1)" || :
    if grep -q '^PAM .*keyring' <<<"$out" || [[ "$(<"$doctor_state/lightxdm/install-choices")" != "$choices" ||
      "$out" != *"PAM GNOME session type: ok ("* ]]; then
      echo "[$state] after ${remedy[*]}: out=[$out] login=[$(<"$login")]"
      return 1
    fi
  done
}
if keyring_off_out="$(doctor_keyring_off_case)"; then
  pass "with no_keyring=1 saved, --doctor [--json] and --fix [--dry-run] ask for no keyring lines, and the command named for leftover lines removes them"
else
  fail "--doctor and --fix with no_keyring=1 and an older keyring record: $keyring_off_out"
fi
rm -f -- "$doctor_root/usr/lib/security/pam_kwallet5.so" "$doctor_dir/keyring_off_login"

# ---------------------------------------------------------------------------
# --take-pacnew rollback copies and a moved-aside display-manager.service in --status, --doctor and uninstall.sh --dry-run
# ---------------------------------------------------------------------------
pacnew_residue_copy="$doctor_etc/pam.d/login.lightxdm-pre-pacnew"
pacnew_residue_prev="$doctor_etc/pam.d/.lightxdm-pre-pacnew-prev.abc123"
pacnew_residue_moved="$doctor_etc/systemd/system/display-manager.service.lightxdm-moved"

# Run install.sh "$@" with the doctor fixture, or uninstall.sh --dry-run "${@:2}" when $1 is "uninstall", into
# residue_out and residue_rc with stderr in residue_err; fail when a sudo or suite stub ran.
pacnew_residue_run() {
  residue_err="$doctor_dir/residue.err"
  residue_rc=0
  : >"$STUB_LOG"
  if [[ "$1" == uninstall ]]; then
    residue_out="$(env -u TARGET_HOME -u SUDO_USER HOME="$doctor_home" XDG_STATE_HOME="$doctor_state" \
      LOGIN_FILE="$doctor_etc/pam.d/login" GNOME_SESSION_TYPE_DEST="$doctor_etc/lightxdm/gnome-session-type.conf" \
      PAM_KEYRING_STATE="$doctor_etc/lightxdm/pam-keyring" PAM_LOGIN_BASE_STATE="$doctor_etc/lightxdm/pam-login-base" \
      DM_STATE_FILE="$doctor_etc/lightxdm/disabled-display-managers" \
      DISPLAY_MANAGER_LINK="$doctor_etc/systemd/system/display-manager.service" \
      OVERRIDE_DIR="$doctor_etc/getty@tty1.service.d" POLKIT_RULE="$doctor_etc/polkit-49-nopasswd.rules" \
      DOCTOR_SUDO_LOG="$doctor_dir/sudo.log" MACHINE_OWNER_FILE="$FIXTURE_OWNER_FILE" \
      PATH="$doctor_bin:$STUB_BIN:/usr/bin:/bin" bash "$REPO_ROOT/uninstall.sh" --dry-run "${@:2}" 2>"$residue_err")" ||
      residue_rc=$?
  else
    residue_out="$(run_doctor_cmd "$@" 2>"$residue_err")" || residue_rc=$?
  fi
  if [[ -s "$doctor_dir/sudo.log" || -s "$STUB_LOG" ]]; then
    printf '%s reached sudo or a stub: sudo=[%s] stubs=[%s]\n' "$*" "$(cat -- "$doctor_dir/sudo.log" 2>/dev/null || true)" "$(cat -- "$STUB_LOG")"
    return 1
  fi
}

# Put the fixture in residue state $1: absent, regular, symlink, directory, unreadable, prev, moved, moved-link or
# moved-empty.
pacnew_residue_state() {
  reset_doctor_gnome_fixture
  case "$1" in
    regular) printf '#%%PAM-1.0\n' >"$pacnew_residue_copy" ;;
    symlink) ln -s login "$pacnew_residue_copy" ;;
    directory) mkdir "$pacnew_residue_copy" ;;
    unreadable) chmod 000 "$doctor_etc/pam.d" ;;
    prev) printf '#%%PAM-1.0\n' >"$pacnew_residue_prev" ;;
    moved) printf '[Unit]\n' >"$pacnew_residue_moved" ;;
    moved-link)
      printf '[Unit]\n' >"$pacnew_residue_moved"
      ln -s /usr/lib/systemd/system/lightxdm-test-dm.service "$doctor_etc/systemd/system/display-manager.service"
      ;;
    moved-empty) : >"$pacnew_residue_moved" ;;
  esac
}

status_pacnew_residue_case() (
  local login="$doctor_etc/pam.d/login" copy="$pacnew_residue_copy" prev="$pacnew_residue_prev" moved="$pacnew_residue_moved"
  local q_copy q_prev q_moved txt state want_state want_prev want_moved line
  printf -v q_copy '%q' "$copy"
  printf -v q_prev '%q' "$prev"
  printf -v q_moved '%q' "$moved"
  for state in absent regular symlink directory unreadable prev moved moved-link moved-empty; do
    [[ "$state" != unreadable || $EUID -ne 0 ]] || continue
    pacnew_residue_state "$state"
    pacnew_residue_run --status || { chmod 755 "$doctor_etc/pam.d"; return 1; }
    txt="$residue_out"
    if [[ $residue_rc -ne 0 ]]; then
      chmod 755 "$doctor_etc/pam.d"
      echo "$state: --status rc=$residue_rc out=[$txt]"
      return 1
    fi
    pacnew_residue_run --status --json || { chmod 755 "$doctor_etc/pam.d"; return 1; }
    chmod 755 "$doctor_etc/pam.d"
    if [[ $residue_rc -ne 0 || -s "$residue_err" ]]; then
      echo "$state: --status --json rc=$residue_rc err=[$(cat -- "$residue_err")] out=[$residue_out]"
      return 1
    fi
    want_state=absent want_prev="" want_moved="" line=""
    case "$state" in
      regular)
        want_state=regular
        line="PAM rollback copy: $copy (kept by --pam-only --take-pacnew; once $login works, remove it with: sudo rm -- $q_copy)"
        ;;
      symlink)
        want_state=symlink
        line="PAM rollback copy: $copy is a symlink; --take-pacnew refuses it (remove it with: sudo rm -- $q_copy)"
        ;;
      directory)
        want_state=not-regular
        line="PAM rollback copy: $copy is not a regular file; --take-pacnew refuses it (move it aside with: sudo mv -T --backup=numbered -- $q_copy $q_copy.lightxdm-moved)"
        ;;
      unreadable)
        want_state=unknown-needs-root
        line="PAM rollback copy: unknown (needs root to inspect $doctor_etc/pam.d)"
        ;;
      prev)
        want_prev="$prev"
        line="PAM earlier rollback copy: $prev (left by a failed --take-pacnew restore; compare it with $login, then remove it with: sudo rm -- $q_prev)"
        ;;
      moved)
        want_moved="$moved"
        line="Display manager moved aside: $moved (to use that display manager again, uninstall lightXDM; uninstall.sh prints the command that moves it back when no other display manager takes its place; to drop it instead: sudo rm -- $q_moved)"
        ;;
      moved-link)
        want_moved="$moved"
        line="Display manager moved aside: $moved (display-manager.service now exists, so do not move this one back over it; to drop it: sudo rm -- $q_moved)"
        ;;
    esac
    if [[ -n "$line" && "$txt" != *$'\n'"$line"$'\n'* ]]; then
      echo "$state: --status lacks [$line]: out=[$txt]"
      return 1
    fi
    if [[ -z "$line" && ( "$txt" == *"PAM rollback copy"* || "$txt" == *"PAM earlier rollback copy"* ||
      "$txt" == *"Display manager moved aside"* || "$txt" == *"rollback copy --pam-only"* ) ]]; then
      echo "$state: --status reports a residue it should not: out=[$txt]"
      return 1
    fi
    if [[ "$state" == moved* && ( "$txt" == *"mv "* || "$residue_out" == *"mv "* ) ]]; then
      echo "$state: --status prints an mv: out=[$txt] json=[$residue_out]"
      return 1
    fi
    if ! JSON_OUT="$residue_out" EXP_COPY="$copy" EXP_STATE="$want_state" EXP_PREV="$want_prev" EXP_MOVED="$want_moved" \
      PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json
import os

d = json.loads(os.environ["JSON_OUT"])
prev = [os.environ["EXP_PREV"]] if os.environ["EXP_PREV"] else []
want = {"path": os.environ["EXP_COPY"], "state": os.environ["EXP_STATE"], "kept_previous": prev}
assert d["pam"]["pre_pacnew_backup"] == want, d["pam"]["pre_pacnew_backup"]
assert d["disabled_display_managers"]["moved_unit"] == (os.environ["EXP_MOVED"] or None), d["disabled_display_managers"]
PY
    then
      echo "$state: --status --json out=[$residue_out]"
      return 1
    fi
  done
)
pacnew_residue_out=""
if pacnew_residue_out="$(status_pacnew_residue_case 2>&1)"; then
  pass "install.sh --status [--json] reports the --take-pacnew rollback copy, earlier copies and a moved-aside display-manager.service, and stays silent without them"
else
  fail "install.sh --status [--json] reports the --take-pacnew rollback copy, earlier copies and a moved-aside display-manager.service, and stays silent without them: $pacnew_residue_out"
fi

doctor_pacnew_residue_case() (
  local login="$doctor_etc/pam.d/login" copy="$pacnew_residue_copy" prev="$pacnew_residue_prev" moved="$pacnew_residue_moved"
  local q_copy q_prev q_moved txt txt_rc state want_rc rows prose detail
  printf -v q_copy '%q' "$copy"
  printf -v q_prev '%q' "$prev"
  printf -v q_moved '%q' "$moved"
  for state in absent regular symlink directory unreadable prev moved moved-link moved-empty; do
    [[ "$state" != unreadable || $EUID -ne 0 ]] || continue
    pacnew_residue_state "$state"
    pacnew_residue_run --doctor || { chmod 755 "$doctor_etc/pam.d"; return 1; }
    txt="$residue_out" txt_rc=$residue_rc
    pacnew_residue_run --doctor --json || { chmod 755 "$doctor_etc/pam.d"; return 1; }
    chmod 755 "$doctor_etc/pam.d"
    # want_rc "any" checks only the rows: an unreadable pam.d fails the PAM checks too.
    want_rc=0 rows="" prose=""
    case "$state" in
      regular)
        detail="$copy (kept by --pam-only --take-pacnew; once $login works, remove it with: sudo rm -- $q_copy)"
        rows="PAM rollback copy"$'\t'info$'\t'"$detail" prose="PAM rollback copy: $detail"
        ;;
      symlink)
        detail="$copy is a symlink; --take-pacnew refuses it (remove it with: sudo rm -- $q_copy)"
        want_rc=1 rows="PAM rollback copy"$'\t'fail$'\t'"$detail" prose="PAM rollback copy: FAIL ($detail)"
        ;;
      directory)
        detail="$copy is not a regular file; --take-pacnew refuses it (move it aside with: sudo mv -T --backup=numbered -- $q_copy $q_copy.lightxdm-moved)"
        want_rc=1 rows="PAM rollback copy"$'\t'fail$'\t'"$detail" prose="PAM rollback copy: FAIL ($detail)"
        ;;
      unreadable)
        detail="unknown (needs root to inspect $doctor_etc/pam.d)"
        want_rc=any rows="PAM rollback copy"$'\t'warn$'\t'"$detail" prose="PAM rollback copy: WARN ($detail)"
        ;;
      prev)
        detail="$prev (left by a failed --take-pacnew restore; compare it with $login, then remove it with: sudo rm -- $q_prev)"
        rows="PAM earlier rollback copy"$'\t'warn$'\t'"$detail" prose="PAM earlier rollback copy: WARN ($detail)"
        ;;
      moved)
        detail="$moved (to use that display manager again, uninstall lightXDM; uninstall.sh prints the command that moves it back when no other display manager takes its place; to drop it instead: sudo rm -- $q_moved)"
        rows="Display manager moved aside"$'\t'info$'\t'"$detail" prose="Display manager moved aside: $detail"
        ;;
      moved-link)
        detail="$moved (display-manager.service now exists, so do not move this one back over it; to drop it: sudo rm -- $q_moved)"
        want_rc=any rows="Display manager moved aside"$'\t'info$'\t'"$detail" prose="Display manager moved aside: $detail"
        ;;
    esac
    if [[ "$want_rc" != any && ( $txt_rc -ne $want_rc || $residue_rc -ne $want_rc ) ]] ||
      [[ "$want_rc" == 0 && "$txt" != *"Doctor: PASS"* ]]; then
      echo "$state: --doctor rc=$txt_rc --doctor --json rc=$residue_rc (want $want_rc): out=[$txt]"
      return 1
    fi
    if [[ -n "$prose" && "$txt" != *$'\n'"$prose"$'\n'* ]]; then
      echo "$state: --doctor lacks [$prose]: out=[$txt]"
      return 1
    fi
    if [[ -z "$prose" && ( "$txt" == *"PAM rollback copy"* || "$txt" == *"PAM earlier rollback copy"* ||
      "$txt" == *"Display manager moved aside"* || "$txt" == *"rollback copy --pam-only"* ) ]]; then
      echo "$state: --doctor reports a residue it should not: out=[$txt]"
      return 1
    fi
    if [[ "$state" == moved* && ( "$txt" == *"mv "* || "$residue_out" == *"mv "* ) ]]; then
      echo "$state: --doctor prints an mv: out=[$txt] json=[$residue_out]"
      return 1
    fi
    if ! JSON_OUT="$residue_out" EXP_ROWS="$rows" PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json
import os

d = json.loads(os.environ["JSON_OUT"])
names = ("PAM rollback copy", "PAM earlier rollback copy", "Display manager moved aside")
got = [[c["name"], c["status"], c["detail"]] for c in d["checks"] if c["name"] in names]
want = [row.split("\t") for row in os.environ["EXP_ROWS"].splitlines()]
assert got == want, got
assert d["issues"] == sum(1 for c in d["checks"] if c["status"] == "fail"), d
PY
    then
      echo "$state: --doctor --json out=[$residue_out]"
      return 1
    fi
  done
)
pacnew_residue_out=""
if pacnew_residue_out="$(doctor_pacnew_residue_case 2>&1)"; then
  pass "install.sh --doctor [--json] reports the --take-pacnew rollback copy, earlier copies and a moved-aside display-manager.service, and stays silent without them"
else
  fail "install.sh --doctor [--json] reports the --take-pacnew rollback copy, earlier copies and a moved-aside display-manager.service, and stays silent without them: $pacnew_residue_out"
fi

uninstall_pacnew_residue_case() (
  local login="$doctor_etc/pam.d/login" copy="$pacnew_residue_copy" prev="$pacnew_residue_prev"
  local q_copy q_prev txt state note
  printf -v q_copy '%q' "$copy"
  printf -v q_prev '%q' "$prev"
  for state in absent regular symlink directory prev; do
    pacnew_residue_state "$state"
    pacnew_residue_run uninstall || return 1
    txt="$residue_out"
    if [[ $residue_rc -ne 0 ]]; then
      echo "$state: uninstall.sh --dry-run rc=$residue_rc out=[$txt] err=[$(cat -- "$residue_err")]"
      return 1
    fi
    pacnew_residue_run uninstall --json || return 1
    if [[ $residue_rc -ne 0 ]]; then
      echo "$state: uninstall.sh --dry-run --json rc=$residue_rc out=[$residue_out] err=[$(cat -- "$residue_err")]"
      return 1
    fi
    note=""
    case "$state" in
      regular | symlink)
        note="Would keep $copy, the rollback copy --pam-only --take-pacnew left; once $login works, remove it with: sudo rm -- $q_copy"
        ;;
      directory)
        note="Would keep $copy, the rollback copy --pam-only --take-pacnew left; it is not a regular file, so move it aside with: sudo mv -T --backup=numbered -- $q_copy $q_copy.lightxdm-moved"
        ;;
      prev)
        note="Would keep $prev, an earlier rollback copy a failed --take-pacnew restore left; compare it with $login, then remove it with: sudo rm -- $q_prev"
        ;;
    esac
    if [[ -n "$note" && "$txt" != *$'\n'"$note"$'\n'* ]]; then
      echo "$state: uninstall.sh --dry-run lacks [$note]: out=[$txt]"
      return 1
    fi
    if [[ -z "$note" && ( "$txt" == *"rollback copy"* || "$residue_out" == *"rollback copy"* ) ]]; then
      echo "$state: uninstall.sh --dry-run notes a rollback copy it should not: out=[$txt] json=[$residue_out]"
      return 1
    fi
    if ! JSON_OUT="$residue_out" EXP_NOTE="$note" PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json
import os

d = json.loads(os.environ["JSON_OUT"])
got = [n for n in d["notes"] if "rollback copy" in n]
want = [os.environ["EXP_NOTE"]] if os.environ["EXP_NOTE"] else []
assert got == want, d["notes"]
PY
    then
      echo "$state: uninstall.sh --dry-run --json out=[$residue_out]"
      return 1
    fi
  done
)
pacnew_residue_out=""
if pacnew_residue_out="$(uninstall_pacnew_residue_case 2>&1)"; then
  pass "uninstall.sh --dry-run [--json] notes the kept --take-pacnew rollback copy and earlier copies, and stays silent without them"
else
  fail "uninstall.sh --dry-run [--json] notes the kept --take-pacnew rollback copy and earlier copies, and stays silent without them: $pacnew_residue_out"
fi
reset_doctor_gnome_fixture
rm -f -- "$doctor_dir/residue.err"

# --- --fix --de with saved choices that cannot be read, which could hold no_keyring=1 ---
# The fixture's sudo notes the call and fails, so a live run that would write the login file leaves sudo.log.
fix_unreadable_choices_case() {
  local login="$doctor_etc/pam.d/login" choices="$doctor_state/lightxdm/install-choices" state mode want out rc
  for state in unreadable not-a-file unreadable-in-readonly readable missing linked; do
    for mode in --non-interactive --dry-run; do
      [[ $EUID -ne 0 || "$state" != unreadable* ]] || continue
      reset_doctor_gnome_fixture
      out="$(grep -v pam_gnome_keyring "$login")"
      printf '%s\n' "$out" >"$login"
      cp -- "$login" "$doctor_dir/fix_choices_login"
      printf 'de=gnome\nno_packages=1\nno_keyring=1\n' >"$choices"
      want=""
      case "$state" in
        unreadable)
          chmod 000 "$choices"
          printf -v want '=> Cannot read %s; fix permissions on %s (chmod u+r -- %q) and re-run.' "$choices" "$choices" "$choices"
          ;;
        not-a-file)
          rm -- "$choices"
          mkdir "$choices"
          want="=> $choices is not a regular file; remove it, then re-run."
          ;;
        unreadable-in-readonly) # the state folder comes first, in the words --fix has for it, and alone
          chmod 000 "$choices"
          chmod 555 "${choices%/*}"
          printf -v want '=> ERROR: Cannot search or write %s for %s/installed-dotfiles; fix permissions on %s (chmod u+rwx -- %q) and re-run.' \
            "${choices%/*}" "${choices%/*}" "${choices%/*}" "${choices%/*}"
          ;;
        missing) rm -- "$choices" ;;
        linked)
          mv -- "$choices" "$doctor_dir/fix_choices_target"
          ln -s -- "$doctor_dir/fix_choices_target" "$choices"
          ;;
      esac
      rc=0
      out="$(run_doctor_cmd --fix --de gnome "$mode" </dev/null 2>&1)" || rc=$?
      chmod 755 "${choices%/*}"
      [[ ! -f "$choices" || -L "$choices" ]] || chmod 644 "$choices"
      case "$state$mode" in
        readable*) [[ $rc -eq 0 && "$out" == *"Nothing to fix for "* && ! -e "$doctor_dir/sudo.log" ]] ;;
        # Without a saved --no-keyring that --fix reads, it plans the missing keyring lines.
        missing--dry-run | linked--dry-run) [[ $rc -eq 0 && "$out" == *"PAM keyring"* && "$out" != *"Cannot read"* ]] ;;
        missing* | linked*) [[ -e "$doctor_dir/sudo.log" && "$out" != *"Cannot read"* ]] ;;
        *) [[ $rc -eq 1 && "$(grep -E 'ERROR|Cannot|regular file' <<<"$out")" == "$want" && ! -e "$doctor_dir/sudo.log" ]] ;;
      esac && cmp -s -- "$login" "$doctor_dir/fix_choices_login" && continue
      echo "[$state $mode] rc=$rc out=[$out] login=[$(<"$login")]"
      return 1
    done
  done
}
if fix_choices_out="$(fix_unreadable_choices_case)"; then
  pass "install.sh --fix --de [--dry-run] stops at saved choices it cannot read, names the repair once and leaves the login file alone"
else
  fail "install.sh --fix --de with saved choices that cannot be read: $fix_choices_out"
fi
rm -f -- "$doctor_dir/fix_choices_login" "$doctor_dir/fix_choices_target"

# ---------------------------------------------------------------------------
# Machine login owner state and caller role in --status [--json] and --doctor [--json]
# ---------------------------------------------------------------------------
owner_state_dir="$doctor_dir/owner_state"
owner_state_file="$owner_state_dir/etc/lightxdm/owner-uid"
owner_state_caller="$((EUID == 0 ? 1000 : EUID))"
owner_state_other="$((owner_state_caller + 1))"

# Put the doctor fixture and the per-case owner record in state $1: owner, secondary, unassigned, fresh,
# unsafe (directory), unsafe-record, invalid or unreadable. Exports FAKE_SDDM_STATE: the callers run in a subshell.
owner_state_setup() {
  reset_doctor_gnome_fixture
  rm -rf -- "$owner_state_dir"
  mkdir -p "${owner_state_file%/*}"
  chmod 755 "${owner_state_file%/*}"
  export FAKE_SDDM_STATE=disabled
  case "$1" in
    owner | unsafe | unsafe-record | unreadable) printf '%s\n' "$owner_state_caller" >"$owner_state_file" ;;
    secondary) printf '%s\n' "$owner_state_other" >"$owner_state_file" ;;
    invalid) printf 'abc\n' >"$owner_state_file" ;;
  esac
  case "$1" in
    secondary | unassigned | unsafe | unsafe-record | invalid | unreadable)
      [[ "$1" == secondary ]] || FAKE_SDDM_STATE=enabled
      # A broken shared PAM keyring line, a home-only Default keyring warning and a symlinked rollback copy.
      sed -i '/pam_gnome_keyring\.so auto_start/d' "$doctor_etc/pam.d/login"
      mkdir -p "$doctor_home/.local/share/keyrings"
      printf 'other\n' >"$doctor_home/.local/share/keyrings/default"
      ln -s login "$doctor_etc/pam.d/login.lightxdm-pre-pacnew"
      ;;
    fresh)
      rm -f -- "$doctor_state/lightxdm/install-choices" "$doctor_etc/lightxdm/pam-keyring" \
        "$doctor_etc/lightxdm/pam-login-base" "$doctor_etc/lightxdm/gnome-session-type.conf" \
        "$doctor_etc/pam.d/login.lightxdm.bak" "$doctor_etc/getty@tty1.service.d/lightxdm-autologin.conf"
      printf '#%%PAM-1.0\nauth       include      system-local-login\nsession    include      system-local-login\n' \
        >"$doctor_etc/pam.d/login"
      ;;
  esac
  [[ ! -f "$owner_state_file" ]] || chmod 644 "$owner_state_file"
  [[ "$1" != unsafe-record ]] || chmod 666 "$owner_state_file"
  [[ "$1" != unreadable ]] || chmod 000 "$owner_state_file"
}

# Run install.sh "$@" for state $1 into residue_out and residue_rc; the caller runs owner_state_actor first.
owner_state_run() {
  local state="$1" stub_uid=0 polkit_rule="$POLKIT_RULE"
  shift
  [[ "$state" != unsafe ]] || stub_uid=1000
  [[ "$state" != fresh ]] || polkit_rule="$owner_state_dir/49-nopasswd.rules"
  MACHINE_OWNER_FILE="$owner_state_file" STUB_OWNER_PATH_UID="$stub_uid" POLKIT_RULE="$polkit_rule" \
    XDG_DATA_HOME="$doctor_home/.local/share" pacnew_residue_run "$@"
}

# Run as the caller: SUDO_UID names it under root, as status_owner_reproduce_case does.
owner_state_actor() {
  if [[ $EUID -eq 0 ]]; then
    export SUDO_UID="$owner_state_caller"
  else
    unset SUDO_UID
  fi
}

# Check one state's --status or --doctor prose ($3) and JSON ($4) for state $2 in mode $1.
owner_state_check() {
  OS_MODE="$1" OS_STATE="$2" OS_TXT="$3" OS_JSON="$4" OS_FILE="$owner_state_file" OS_CALLER="$owner_state_caller" \
    OS_OTHER="$owner_state_other" OS_CMD="$CMD_INSTALL" PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json
import os
import re
import shlex

mode, state, txt = os.environ["OS_MODE"], os.environ["OS_STATE"], os.environ["OS_TXT"]
d = json.loads(os.environ["OS_JSON"])
f, caller, other, cmd = os.environ["OS_FILE"], os.environ["OS_CALLER"], os.environ["OS_OTHER"], os.environ["OS_CMD"]
dirname = os.path.dirname(f)
lines = txt.splitlines()
scopes = {
    "secondary": f" — owner-managed: only the machine login owner (UID {other}) can apply this",
    "unassigned": " — see Machine login owner first: lightXDM changes no shared login settings until an owner is recorded",
    **dict.fromkeys(("unsafe", "unsafe-record", "invalid", "unreadable"),
                    " — see Machine login owner first: lightXDM changes no shared login settings until that check passes"),
}

if mode == "status":
    uid = {"owner": int(caller), "secondary": int(other)}.get(state)
    note = d["machine_owner"]["note"]
    if uid is not None:
        assert re.fullmatch(rf"Machine login owner: UID {uid}( \([^)]*\))?\.", note), note
    else:
        assert note == {
            "unassigned": f"Machine login owner: unassigned. To adopt the shared configuration, run sudo {cmd} --set-owner <user>.",
            "unsafe": f"Unsafe machine login owner directory {dirname}. It must be a real directory controlled by root.",
            "unsafe-record": f"Unsafe machine login owner record {f}. It must be a regular file controlled by root.",
            "invalid": f"Cannot read a single non-root UID from {f}.",
            "unreadable": f"Machine login owner: unknown (needs root to inspect {f}).",
        }[state], note
    want = {
        "file": f,
        "state": {"owner": "assigned", "secondary": "assigned", "unassigned": "unassigned", "unsafe": "unsafe-directory",
                  "unsafe-record": "unsafe-record",
                  "invalid": "invalid-record", "unreadable": "unknown-needs-root"}[state],
        "uid": uid,
        "caller": {"owner": "owner", "secondary": "secondary"}.get(state, "unknown"),
        "note": note,
    }
    assert d["machine_owner"] == want, d["machine_owner"]
    keys = list(d)
    assert keys[0] == "mode" and d["mode"] == "status" and keys[-1] == "machine_owner", keys
    at = next(i for i, line in enumerate(lines) if line.startswith("PAM keyring record: "))
    shared = f"Shared login changes (PAM, display managers, TTY1 autologin) require the machine login owner (UID {other})."
    if state == "secondary":
        assert lines[at - 2:at] == [note, shared], lines
    else:
        assert lines[at - 1] == note and "Shared login changes" not in txt, lines
else:
    q_dir, q_file = shlex.quote(dirname), shlex.quote(f)
    rows = {
        "secondary": ("info", None),
        "unassigned": ("warn", f"unassigned while lightXDM state is present; adopt it with: sudo {cmd} --set-owner <user>"),
        "unsafe": ("fail", f"Unsafe machine login owner directory {dirname}. It must be a real directory controlled by root."
                   f" Fix it with: sudo chown root:root -- {q_dir} && sudo chmod go-w -- {q_dir},"
                   f" then check it with: sudo {cmd} --set-owner <user> --dry-run"),
        "unsafe-record": ("fail", f"Unsafe machine login owner record {f}. It must be a regular file controlled by root."
                          f" Fix it with: sudo chown root:root -- {q_file} && sudo chmod go-w -- {q_file},"
                          f" then check it with: sudo {cmd} --set-owner <user> --dry-run"),
        "invalid": ("fail", f"Cannot read a single non-root UID from {f}. Remove it with: sudo rm -- {q_file},"
                    f" then run: sudo {cmd} --set-owner <user>"),
        "unreadable": ("warn", f"unknown (needs root to inspect {f}); check it with: sudo {cmd} --set-owner <user> --dry-run;"
                       " the same command without --dry-run also makes the record readable for that user"),
    }
    got = [c for c in d["checks"] if c["name"] == "Machine login owner"]
    if state not in rows:
        assert got == [] and not any(line.startswith("Machine login owner:") for line in lines), got
    else:
        status, detail = rows[state]
        assert len(got) == 1 and got[0]["status"] == status, got
        if state == "secondary":
            detail = got[0]["detail"]
            assert re.fullmatch(rf"Machine login owner: UID {other}( \([^)]*\))?\. You are UID {caller}; only the owner can apply"
                                r" shared PAM, display-manager and autologin remedies\.", detail), detail
            assert detail in lines, lines
        else:
            assert got[0]["detail"] == detail, got
            assert f"Machine login owner: {status.upper()} ({detail})" in lines, lines
    shared_rows = [c for c in d["checks"] if c["status"] in ("warn", "fail")]
    for c in shared_rows:
        gated = c["name"] in ("Display managers", "Autologin") or (
            c["name"].startswith("PAM ") and c["name"] not in ("PAM rollback copy", "PAM earlier rollback copy"))
        for scope in scopes.values():
            assert c["detail"].endswith(scope) == (scope == scopes.get(state) and gated), c
    for scope in scopes.values():
        assert (scope in txt) == (scope == scopes.get(state)), txt
    if state in scopes and state != "secondary":
        dms = [c for c in d["checks"] if c["name"] == "Display managers" and c["status"] == "fail"]
        assert len(dms) == 1 and f"Display managers: FAIL ({dms[0]['detail']})" in lines, dms
    if state in scopes:
        scope = scopes[state]
        pam = [c for c in d["checks"] if c["name"] == "PAM keyring" and c["status"] == "fail"]
        assert len(pam) == 1 and f"PAM keyring: FAIL ({pam[0]['detail']})" in lines, pam
        names = {c["name"]: c for c in shared_rows}
        assert names["Default keyring"]["status"] == "warn", names
        assert names["PAM rollback copy"]["status"] == "fail", names
        assert not any(line.startswith(("Default keyring:", "PAM rollback copy:")) and scope in line for line in lines), lines
    assert d["issues"] == sum(1 for c in d["checks"] if c["status"] == "fail"), d
    assert state != "owner" or d["summary"] == "Doctor: PASS", d["summary"]
PY
}

status_owner_state_case() (
  local state
  owner_state_actor
  for state in owner secondary unassigned unsafe unsafe-record invalid unreadable; do
    [[ "$state" != unreadable || $EUID -ne 0 ]] || continue
    owner_state_setup "$state"
    owner_state_run "$state" --status || return 1
    local txt="$residue_out" txt_rc="$residue_rc"
    owner_state_run "$state" --status --json || return 1
    [[ ! -f "$owner_state_file" ]] || chmod 644 "$owner_state_file"
    if [[ $txt_rc -ne 0 || $residue_rc -ne 0 || -s "$doctor_dir/residue.err" ]]; then
      echo "$state: --status rc=$txt_rc --status --json rc=$residue_rc err=[$(cat -- "$doctor_dir/residue.err")] out=[$txt]"
      return 1
    fi
    if ! owner_state_check status "$state" "$txt" "$residue_out"; then
      echo "$state: --status out=[$txt] json=[$residue_out]"
      return 1
    fi
  done
)
owner_state_out=""
if owner_state_out="$(status_owner_state_case 2>&1)"; then
  pass "install.sh --status [--json] reports the machine login owner state and the caller role for owner, secondary, unassigned, unsafe and invalid records"
else
  fail "install.sh --status [--json] reports the machine login owner state and the caller role for owner, secondary, unassigned, unsafe and invalid records: $owner_state_out"
fi

doctor_owner_state_case() (
  local state want_rc
  owner_state_actor
  for state in owner secondary unassigned fresh unsafe unsafe-record invalid unreadable; do
    [[ "$state" != unreadable || $EUID -ne 0 ]] || continue
    owner_state_setup "$state"
    owner_state_run "$state" --doctor || return 1
    local txt="$residue_out" txt_rc="$residue_rc"
    owner_state_run "$state" --doctor --json || return 1
    [[ ! -f "$owner_state_file" ]] || chmod 644 "$owner_state_file"
    case "$state" in
      owner | fresh) want_rc=0 ;;
      *) want_rc=1 ;;
    esac
    if [[ $txt_rc -ne $want_rc || $residue_rc -ne $want_rc ]] ||
      [[ "$state" == owner && "$txt" != *$'\n'"Doctor: PASS" ]]; then
      echo "$state: --doctor rc=$txt_rc --doctor --json rc=$residue_rc (want $want_rc): out=[$txt]"
      return 1
    fi
    if ! owner_state_check doctor "$state" "$txt" "$residue_out"; then
      echo "$state: --doctor out=[$txt] json=[$residue_out]"
      return 1
    fi
  done
)
owner_state_out=""
if owner_state_out="$(doctor_owner_state_case 2>&1)"; then
  pass "install.sh --doctor [--json] reports the machine login owner state, scopes shared-state remedies for secondary users, sends them to the owner row first while no owner is recorded, and stays silent for the owner"
else
  fail "install.sh --doctor [--json] reports the machine login owner state, scopes shared-state remedies for secondary users, sends them to the owner row first while no owner is recorded, and stays silent for the owner: $owner_state_out"
fi
# --- A second account's own --no-keyring and the lines in the owner's login file ---
# Print the PAM keyring and .pacnew rows of --doctor for state $1 with keyring unlock $2 (on or off) as user $3 of the record.
# $4 is that account's own desktop, "<id> keyring=<backend>" for a custom one or "none" while none is saved: then the GNOME
# block names the owner (a late one the account), and an owner with the kwallet record has none. All rows go to
# $second_rows_file.
second_rows_file="$doctor_dir/second_rows"
second_account_rows() {
  local login="$doctor_etc/pam.d/login" conf="$doctor_etc/lightxdm/gnome-session-type.conf" de=gnome record=gnome lines="" content
  local block_re='lightXDM: GNOME|pam_succeed_if|pam_env[.]so readenv' block
  local gnome_lines="$PAM_GNOME_KEYRING_AUTH"$'\n'"$PAM_GNOME_KEYRING_SESSION"
  owner_state_setup "$3"
  reset_doctor_gnome_fixture
  : >"$doctor_root/usr/lib/security/pam_kwallet5.so"
  case "$1" in
    old) lines="${gnome_lines/"$PAM_GNOME_KEYRING_AUTH"/"auth       optional   pam_gnome_keyring.so"}" ;;
    old-custom) de=customwm lines="${gnome_lines/"$PAM_GNOME_KEYRING_AUTH"/"auth       optional   pam_gnome_keyring.so"}" ;;
    old-kwallet)
      de=customwm record=kwallet
      lines="${gnome_lines/"$PAM_GNOME_KEYRING_AUTH"/"auth       optional   pam_gnome_keyring.so"}"$'\n'"$PAM_KWALLET_AUTH"$'\n'"$PAM_KWALLET_SESSION"
      ;;
    half) lines="$PAM_GNOME_KEYRING_SESSION" ;;
    half-custom) de=customwm lines="$PAM_GNOME_KEYRING_SESSION"$'\n'"$PAM_KWALLET_AUTH"$'\n'"$PAM_KWALLET_SESSION" ;;
    foreign-half) lines="$gnome_lines"$'\n'"$PAM_KWALLET_AUTH" ;;
    half-kwallet) record=kwallet lines="$PAM_KWALLET_AUTH" ;;
    foreign-half-kwallet) record=kwallet lines="$PAM_GNOME_KEYRING_SESSION"$'\n'"$PAM_KWALLET_AUTH"$'\n'"$PAM_KWALLET_SESSION" ;;
    healthy | late | no-conf | edited) lines="$gnome_lines" ;;
    healthy-kwallet) record=kwallet lines="$PAM_KWALLET_AUTH"$'\n'"$PAM_KWALLET_SESSION" ;;
    both | both-kwallet)
      [[ "$1" == both ]] || record=kwallet
      lines="$gnome_lines"$'\n'"$PAM_KWALLET_AUTH"$'\n'"$PAM_KWALLET_SESSION"
      ;;
    healthy-off) record="" lines="$gnome_lines" ;;
    half-off) record="" lines="$PAM_GNOME_KEYRING_SESSION" ;;
    pacnew-off)
      record=""
      cp -- "$login.lightxdm.bak" "$login.pacnew"
      ;;
    *-off) record="" ;;
    no-module)
      lines="$gnome_lines"
      rm -- "$doctor_root/usr/lib/security/pam_gnome_keyring.so"
      ;;
    no-force-run) de=plasma record=kwallet lines=$'auth optional pam_kwallet5.so\nsession optional pam_kwallet5.so' ;;
    pacnew)
      lines="$gnome_lines"
      cp -- "$login.lightxdm.bak" "$login.pacnew"
      ;;
    # A file that a package put there has no line of lightXDM.
    replaced) cp -- "$login.lightxdm.bak" "$login.pacnew" ;;
  esac
  de="${4:-$de}"
  printf '%s\n' "$record" >"$doctor_etc/lightxdm/pam-keyring"
  [[ -n "$record" ]] || rm -- "$doctor_etc/lightxdm/pam-keyring"
  printf 'de=%s\nno_packages=1\n' "${de/ /$'\n'}" >"$doctor_state/lightxdm/install-choices"
  [[ "$2" == on ]] || printf 'no_keyring=1\n' >>"$doctor_state/lightxdm/install-choices"
  [[ "$de" != none ]] || rm -- "$doctor_state/lightxdm/install-choices"
  content="$(grep -v pam_gnome_keyring "$login")"
  if [[ -n "${4:-}" && "$record" == kwallet ]]; then
    content="$(grep -vE "$block_re" <<<"$content")"
    rm -- "$conf"
  elif [[ -n "${4:-}" && "$1" != late ]]; then
    content="${content/user != testuser/user != ownername}"
  fi
  case "$1" in
    late)
      block="$(grep -E "$block_re" <<<"$content")"
      content="$(grep -vE "$block_re" <<<"$content")"$'\n'"$block"
      ;;
    edited) content="$(grep -v 'pam_env[.]so readenv' <<<"$content")" ;;
    no-conf*) rm -- "$conf" ;;
    no-block) content="$(grep -vE "$block_re" <<<"$content")" ;;
    replaced) content="$(grep -vE "$block_re" <<<"$content")"$'\n# newer version of the package' ;;
  esac
  printf '%s\n' "$content" ${lines:+"$lines"} >"$login"
  # The file as lightXDM left it, unless a package put another one there.
  [[ "$1" == replaced ]] || sha256sum <"$login" | awk '{print $1}' >"$doctor_etc/lightxdm/pam-login-base"
  case "$1" in
    no-login*) rm -- "$login" ;;
    dir-login*)
      rm -- "$login"
      mkdir -- "$login"
      ;;
  esac
  { MACHINE_OWNER_FILE="$owner_state_file" run_doctor_cmd --doctor 2>&1 || :; } >"$second_rows_file"
  grep -E '^PAM (.*keyring|\.pacnew)' "$second_rows_file" || :
}
doctor_second_account_keyring_case() (
  local state want on off
  owner_state_actor
  for state in "old|replace it with: $CMD_INSTALL --pam-only" \
    "old-custom|replace it with: $CMD_INSTALL --pam-only" \
    "old-kwallet|replace it with: $CMD_INSTALL --pam-only" \
    "half|restore with: $CMD_INSTALL --pam-only" \
    "half-custom|restore with: $CMD_INSTALL --pam-only" \
    "foreign-half|remove or complete them manually if unneeded" "no-module|install gnome-keyring" \
    "no-force-run|add force_run to that line" "pacnew|preview automatic takeover with: $CMD_INSTALL --pam-only --take-pacnew --dry-run" \
    "replaced|or $CMD_INSTALL --pam-only"; do
    want="${state#*|} — owner-managed: only the machine login owner (UID $owner_state_other) can apply this)"
    state="${state%%|*}"
    on="$(second_account_rows "$state" on secondary)"
    off="$(second_account_rows "$state" off secondary)"
    # A half set is "missing" for an account that wants the lines and "partial" for one that does not: one remedy for both.
    # In a replaced file all lines are missing, which only an account that wants them hears about beside the replacement.
    if [[ "$on" != *"$want"* || "$off" != *"$want"* || "$off" == *"keyring unlock is off"* ||
      ( "$state" != half* && "$state" != replaced && "$off" != "$on" ) ]]; then
      echo "[$state] want=[$want] on=[$on] off=[$off]"
      return 1
    fi
  done
  # Its own choice still decides about lines that are missing, and without a recorded owner about those that are there too.
  on="$(second_account_rows missing on secondary)"
  off="$(second_account_rows missing off secondary)"
  if [[ "$on" != "PAM keyring: FAIL (recorded gnome keyring lines missing"* || -n "$off" ]]; then
    echo "[missing] on=[$on] off=[$off]"
    return 1
  fi
  for state in owner unassigned; do
    off="$(second_account_rows old off "$state")"
    if [[ "$off" != *"keyring unlock is off (--no-keyring), so remove the pam_gnome_keyring.so lines with: $CMD_UNINSTALL --keyring-only"* ]]; then
      echo "[$state] off=[$off]"
      return 1
    fi
  done
)
if second_account_out="$(doctor_second_account_keyring_case 2>&1)"; then
  pass "install.sh --doctor names the repair of the owner's keyring lines to a second account, whatever that account chose for its own keyring"
else
  fail "install.sh --doctor for a second account with its own --no-keyring: $second_account_out"
fi
# The same rows for each desktop a second account can have beside an owner with GNOME, or with the kwallet record: the record
# and the login file decide, not that account's choices, and played by a GNOME owner the named repair keeps the block and
# names no line of KWallet.
doctor_second_account_desktop_case() (
  local login="$doctor_etc/pam.d/login" conf="$doctor_etc/lightxdm/gnome-session-type.conf" fix="$CMD_INSTALL --pam-only"
  local own key state head want got uses ok scope block block_off update pkg="$doctor_dir/second_pkg"
  local -a args=()
  owner_state_actor
  scope=" — owner-managed: only the machine login owner (UID $owner_state_other) can apply this)"
  # The row of $second_rows_file that starts with $1 holds $2, and only the transfer names a choice of this account.
  expect_row() {
    got="$(grep -F -- "$1" "$second_rows_file")" || got=""
    if [[ "$got" != "$1"*"$2$scope" ]] ||
      grep -E '^PAM [^:]+: (WARN|FAIL)' "$second_rows_file" | grep -v -- ' --set-owner ' | grep -qE -- ' --(de|keyring)( |$)|de='; then
      echo "[$state, own=$own keyring=$key] want=[$1 ... $2$scope] got=[$(<"$second_rows_file")]"
      return 1
    fi
  }
  for own in "gnome|on" "gnome|off" "plasma|on" "plasma|off" "xfce|on" "customwm keyring=kwallet|on" "none|on"; do
    key="${own#*|}" own="${own%|*}"
    case "$own" in
      gnome | xfce) uses="GNOME Keyring" ;;
      none) uses="" ;;
      *) uses=KWallet ;;
    esac
    for state in "old|PAM keyring: WARN (|replace it with: $fix" "old-kwallet|PAM keyring: WARN (|replace it with: $fix" \
      "half|PAM keyring: FAIL (|restore with: $fix" "half-kwallet|PAM keyring: FAIL (|restore with: $fix" \
      "foreign-half|PAM foreign keyring: WARN (partial kwallet|belong to the owner's keyring (gnome) — remove or complete them manually if unneeded" \
      "foreign-half-kwallet|PAM foreign keyring: WARN (partial gnome|belong to the owner's keyring (kwallet) — remove or complete them manually if unneeded"; do
      IFS='|' read -r state head want <<<"$state"
      second_account_rows "$state" "$key" secondary "$own" >/dev/null
      expect_row "$head" "$want" || return 1
    done
    # Healthy lines are no fault; an account that wants the other keyring is told that they leave it locked.
    for state in healthy healthy-kwallet healthy-off both both-kwallet; do
      [[ "$state" == healthy || "$state" == healthy-kwallet || "$own $key" == "plasma on" ]] || continue
      ok="PAM keyring: ok ($login)"
      case "$key $state $uses" in
        "on healthy KWallet" | "on healthy-off KWallet") ok="PAM keyring: $login unlocks GNOME Keyring, as the owner's desktop needs, so the KWallet that de=${own%% *} uses stays locked after a TTY1 login" ;;
        "on healthy-kwallet GNOME Keyring") ok="PAM keyring: $login unlocks KWallet, as the owner's desktop needs, so the GNOME Keyring that de=$own uses stays locked after a TTY1 login" ;;
      esac
      second_account_rows "$state" "$key" secondary "$own" >/dev/null
      got="$(grep -E '^PAM (foreign )?keyring' "$second_rows_file")" || got=""
      if [[ "$got" != "$ok" ]]; then
        echo "[$state, own=$own keyring=$key] want=[$ok] got=[$got]"
        return 1
      fi
    done
    # --no-keyring stands only where the shared files show that keyring unlock is off, whatever this account chose.
    [[ "$own $key" == "plasma off" || "$own" == none ]] || continue
    # An account whose desktop needs no block reads --fix, for which the owner's saved desktop decides as well.
    block="$CMD_INSTALL --fix" block_off="$CMD_INSTALL --fix" update="$doctor_update_cmd or "
    [[ "$own" != none ]] || block="$fix" block_off="$fix --no-keyring" update=""
    for state in "no-conf|PAM GNOME session type: FAIL (missing $conf|with: $block" \
      "no-conf-off|PAM GNOME session type: FAIL (missing $conf|with: $block_off" \
      "edited|PAM GNOME session type: FAIL (incomplete|with: $block" \
      "no-login|PAM login: FAIL (|then re-run $fix" "no-login-off|PAM login: FAIL (|then re-run $fix --no-keyring" \
      "dir-login|PAM login: FAIL (|then re-run $fix" "dir-login-off|PAM login: FAIL (|then re-run $fix --no-keyring" \
      "half-off|PAM keyring: FAIL (partial|restore with: $fix" \
      "replaced|PAM .pacnew: FAIL (|restore with: $update$fix" \
      "pacnew|PAM .pacnew: WARN (|preview automatic takeover with: $fix --take-pacnew --dry-run" \
      "pacnew-off|PAM .pacnew: WARN (|preview automatic takeover with: $fix --take-pacnew --dry-run"; do
      IFS='|' read -r state head want <<<"$state"
      second_account_rows "$state" "$key" secondary "$own" >/dev/null
      expect_row "$head" "$want" || return 1
    done
  done
  # An unfinished switch of this account does not name its desktop for the owner either.
  own="plasma, unfinished switch to xfce" key=on state=no-block
  second_account_rows "$state" "$key" secondary plasma >/dev/null
  printf 'de=xfce\nupdate=0\n' >"$doctor_state/lightxdm/install-pending"
  MACHINE_OWNER_FILE="$owner_state_file" run_doctor_cmd --doctor >"$second_rows_file" 2>&1 || :
  expect_row "PAM GNOME session type: WARN (session-type file present without PAM block" "fix with: $CMD_INSTALL --fix" || return 1
  # The files of the keyring that the lines unlock are checked, and --json words the row of the locked one as the prose does.
  own=plasma state=healthy
  ok="$(second_account_rows "$state" "$key" secondary "$own")"
  mkdir -p "$doctor_home/.local/share/keyrings"
  printf 'other\n' >"$doctor_home/.local/share/keyrings/default"
  got="$(MACHINE_OWNER_FILE="$owner_state_file" XDG_DATA_HOME="$doctor_home/.local/share" run_doctor_cmd --doctor --json 2>&1 |
    python3 -B -c '
import json, sys
for c in json.load(sys.stdin)["checks"]:
    if c["name"] == "PAM keyring":
        print(c["status"], c["name"] + ": " + c["detail"])
    elif c["name"] == "Default keyring":
        print(c["status"], c["name"], "login" in c["detail"])
')" || :
  if [[ "$got" != "info $ok"$'\n'"warn Default keyring True" ]]; then
    echo "[$state --json] want=[info $ok] got=[$got]"
    return 1
  fi
  # Played by the owner, whose saved desktop is GNOME. Healthy lines name no command, so --pam-only itself runs there.
  # A takeover needs the checksum that the package recorded for the .pacnew.
  mkdir -p -- "$pkg/bin" "$pkg/local/pambase-1-1"
  # shellcheck disable=SC2016  # the stand-in expands its own arguments
  printf '#!/usr/bin/env bash\n[[ "$1" != -Q ]] || { echo "pambase 1-1"; exit 0; }\nexec %q "$@"\n' "$doctor_bin/pacman" >"$pkg/bin/pacman"
  chmod +x -- "$pkg/bin/pacman"
  printf '#mtree\n./%s sha256digest=%s\n' "${login#/}" "$(sha256sum <"$login.lightxdm.bak" | awk '{print $1}')" |
    gzip -c >"$pkg/local/pambase-1-1/mtree"
  key=off
  for own in gnome plasma; do
    for state in old half healthy late pacnew; do
      # Beside Plasma the late block of this fixture is a leftover of that account.
      [[ "$own $state" != "plasma late" ]] || continue
      second_account_rows "$state" "$key" secondary "$own" >/dev/null
      want="$(grep '^PAM ' "$second_rows_file" | grep -v -- ' --set-owner ' | grep -F -- "$CMD_INSTALL ")" || want=""
      if [[ "$state" == healthy && -n "$want" || "$state" != healthy && "$want" != *"$CMD_INSTALL --pam-only"* ]]; then
        echo "[$state, own=$own] command in [$want]"
        return 1
      fi
      want="${want##*"$CMD_INSTALL "}"
      read -r -a args <<<"${want%% — *}"
      [[ "$state" != healthy ]] || args=(--pam-only)
      [[ "$state" == pacnew ]] || args+=(--dry-run)
      printf '%s\n' "$owner_state_caller" >"$owner_state_file"
      printf 'de=gnome\nno_packages=1\n' >"$doctor_state/lightxdm/install-choices"
      sed -i 's/user != ownername/user != testuser/' "$login"
      sha256sum <"$login" | awk '{print $1}' >"$doctor_etc/lightxdm/pam-login-base"
      if ! got="$(MACHINE_OWNER_FILE="$owner_state_file" PACMAN_DB_DIR="$pkg" DOCTOR_PATH="$pkg/bin:$doctor_bin:/usr/bin:/bin" \
        run_doctor_cmd "${args[@]}" 2>&1)" ||
        [[ "$got" != *$'\nsession    [success=1 default=ignore] pam_succeed_if.so quiet user != testuser\n'* ||
          "$got" == *"remove the lightXDM GNOME block"* || "$got" == *pam_kwallet5* ]]; then
        echo "[$state, own=$own] the owner runs [${args[*]}]: $got"
        return 1
      fi
    done
  done
)
if second_account_out="$(doctor_second_account_desktop_case 2>&1)"; then
  pass "install.sh --doctor judges the owner's login file for a second account of any desktop by the file and the record, and the repairs it names work for the owner as they stand"
else
  fail "install.sh --doctor for a second account beside the owner's login file: $second_account_out"
fi
rm -rf -- "$second_rows_file" "$doctor_dir/second_pkg"
rm -f -- "$doctor_root/usr/lib/security/pam_kwallet5.so"
rm -rf -- "$owner_state_dir"
rm -f -- "$doctor_dir/residue.err"
reset_doctor_gnome_fixture
