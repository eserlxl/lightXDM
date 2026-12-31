#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2025-2026 Eser KUBALI
# SPDX-License-Identifier: GPL-3.0-or-later
# Install-pending lifecycle, session templates, --list-packages, --check-keyring, --init-template, and autologin guards (sourced right after sessions.sh).
# shellcheck shell=bash source-path=SCRIPTDIR/../..
# shellcheck disable=SC2030,SC2031,SC2034,SC2153,SC2154

# Pending marker lifecycle: successful install and --install-session leave none; --dry-run, --list-packages
# and standalone modes never write it; write_install_pending is best-effort and read_install_pending rejects unsafe paths.
install_pending_lifecycle_case() (
  local root="$TMP_DIR/install_pending_lifecycle"
  local bin="$root/bin" ro_bin="$root/ro_bin" etc="$root/etc"
  local state="$root/xdg_state" home="$root/home" ro_home="$root/ro_home"
  local sess_dir="$root/xsessions" login="$root/login" owner_file="$root/owner-uid"
  local ro_owner_file="$etc/lightxdm/owner-uid" caller_uid="$((EUID == 0 ? 1000 : EUID))"
  local pending="$state/lightxdm/install-pending" rc out stub
  mkdir -p "$bin" "$ro_bin" "$home" "$ro_home" "$sess_dir" \
    "$etc/lightxdm" "$etc/systemd/system" "$etc/getty@tty1.service.d" \
    "$root/sess/usr/lib/security" "$root/pam-vendor" "$root/systemd-unit-path" \
    "$root/pacman_db/sync" "$root/kernel_modules/$(uname -r)" "$root/run/systemd"
  : >"$root/pacman_db/sync/core.db"
  : >"$root/empty-cmdline"
  : >"$etc/locale.conf"
  touch "$root/sess/usr/lib/security/pam_kwallet5.so" "$root/sess/usr/lib/security/pam_gnome_keyring.so"
  printf '#!/usr/bin/env bash\nexit 0\n' >"$bin/startx"
  printf '#!/usr/bin/env bash\nexit 0\n' >"$bin/i3"
  printf '#!/usr/bin/env bash\nexit 0\n' >"$bin/openbox-session"
  cat >"$bin/getent" <<'EOF'
#!/usr/bin/env bash
if [[ "${1:-}" == passwd && "${2:-}" == testuser ]]; then
  printf 'testuser:x:1000:1000::%s:/bin/bash\n' "${HOME:-/nonexistent}"
  exit 0
fi
exit 2
EOF
  chmod +x "$bin/startx" "$bin/i3" "$bin/openbox-session" "$bin/getent"
  cat >"$ro_bin/sudo" <<'EOF'
#!/usr/bin/env bash
echo "sudo should not be called" >&2
exit 99
EOF
  for stub in busctl loginctl gpgconf gpg-connect-agent pkcheck homectl journalctl chage dbus-update-activation-environment; do
    printf '#!/usr/bin/env bash\nexit 1\n' >"$ro_bin/$stub"
  done
  chmod +x "$ro_bin"/*
  cat >"$sess_dir/openbox.desktop" <<'EOF'
[Desktop Entry]
Name=Openbox
Exec=openbox-session
DesktopNames=Openbox
EOF
  printf '#%%PAM-1.0\nauth include system-local-login\nsession include system-local-login\n' >"$login"
  printf '%s\n' "$((EUID + 2000))" >"$owner_file"
  printf '%s\n' "$caller_uid" >"$ro_owner_file"
  chmod 755 "$etc/lightxdm"
  chmod 644 "$ro_owner_file"

  # 1. --dry-run, --list-packages and standalone modes never write install-pending.
  local -a ro_cmds=(
    "--dry-run --de i3"
    "--list-packages --de i3"
    "--status"
    "--preflight"
    "--doctor"
    "--init-template --de i3"
    "--autostart-delay 5"
    "--crash-window 60"
    "--crash-window default --dry-run"
    "--session-journal on"
    "--disk-password on --dry-run"
    "--disk-password off --dry-run"
    "--start-locked --dry-run"
    "--setup-shell zsh --dry-run"
    "--setup-gpg auto --dry-run"
    "--pam-only --dry-run --de i3"
    "--update --dry-run"
    "--undo-update"
    "--undo-update --dry-run"
    "--verify-session --sync-env"
    "--verify-session --sync-env --dry-run"
    "--session-log"
    "--resume-autostart"
    "--resume-autostart --dry-run"
    "--pam-only --take-pacnew --dry-run --de i3"
    "--list-sessions"
    "--check-keyring auto"
    "--shell-snippet zsh"
    "--recover --dry-run"
    "--fix --dry-run"
    "--dotfile-updates diff"
    "--login-mode password --dry-run"
    "--guided --dry-run"
  )
  local -a ro_env=(
    HOME="$ro_home"
    XDG_STATE_HOME="$root/ro_state"
    USER="testuser"
    PATH="$ro_bin:$bin:$STUB_BIN:/usr/bin:/bin"
    SESSION_ROOT="$root/sess"
    PAM_VENDOR_DIR="$root/pam-vendor"
    MACHINE_OWNER_FILE="$ro_owner_file"
    LOGIN_FILE="$login"
    GNOME_SESSION_TYPE_DEST="$etc/lightxdm/gnome-session-type.conf"
    PAM_KEYRING_STATE="$etc/lightxdm/pam-keyring"
    PAM_LOGIN_BASE_STATE="$etc/lightxdm/pam-login-base"
    DM_STATE_FILE="$etc/lightxdm/disabled-display-managers"
    DISPLAY_MANAGER_LINK="$etc/systemd/system/display-manager.service"
    SYSTEMD_UNIT_DIRS="$root/systemd-unit-path"
    AUTOLOGIN_DROPIN_DIR="$etc/getty@tty1.service.d"
    OVERRIDE_DIR="$etc/getty@tty1.service.d"
    POLKIT_RULE="$root/49-nopasswd.rules"
    PACMAN_DB_DIR="$root/pacman_db"
    PACMAN_LOG_FILE="$root/nonexistent-pacman.log"
    KBD_MODEL_MAP=/nonexistent
    VCONSOLE_CONF=/nonexistent
    X11_KEYBOARD_CONF=/nonexistent
    KXKB_CONF=/nonexistent
    GSETTINGS_BIN=/nonexistent
    LIGHT_LOCKER_BIN=/nonexistent
    XFCE_KEYBOARD_CONF=/nonexistent
    LXQT_KEYBOARD_CONF=/nonexistent
    SWAY_CONF=/nonexistent
    HYPRLAND_CONF=/nonexistent
    LOCALE_CONF="$etc/locale.conf"
    NVIDIA_DRM_MODESET=/nonexistent
    SDDM_CONF_DIRS=/nonexistent
    SDDM_CONF=/nonexistent
    LIGHTDM_CONF_DIRS=/nonexistent
    LIGHTDM_CONF=/nonexistent
    GDM_CUSTOM_CONF=/nonexistent
    LXDM_CONF=/nonexistent
    KERNEL_MODULES_DIR="$root/kernel_modules"
    SYSTEMD_RUN_DIR="$root/run/systemd"
    PINENTRY_GNOME_BIN=/nonexistent
    PINENTRY_QT_BIN=/nonexistent
    PKCHECK_BIN=/nonexistent
    KERNEL_CMDLINE_FILE="$root/empty-cmdline"
  )
  local cmd_str
  local -a cmd_argv=()
  for cmd_str in "${ro_cmds[@]}"; do
    read -r -a cmd_argv <<<"$cmd_str"
    env -i "${ro_env[@]}" \
      bash "$REPO_ROOT/install.sh" "${cmd_argv[@]}" </dev/null >/dev/null 2>&1 || true
    if [[ -e "$root/ro_state/lightxdm/install-pending" || -e "$ro_home/.local/state/lightxdm/install-pending" ]]; then
      echo "non-install command wrote install-pending: $cmd_str"
      return 1
    fi
  done

  # 2. Failed install under custom XDG_STATE_HOME leaves install-pending with de=i3; successful install clears it.
  rc=0
  # shellcheck disable=SC2016  # expand inside child shell so install.sh owns errexit
  out="$(
    env -u SHELLOPTS -u SUDO_USER HOME="$home" XDG_STATE_HOME="$state" \
      USER="testuser" PATH="$bin:$STUB_BIN:$PATH" \
      MACHINE_OWNER_FILE="$owner_file" LOGIN_FILE="$login" \
      bash -c '
        source "$1/install.sh"
        copy_dotfiles() { return 1; }
        main --de i3 --no-packages
      ' _ "$REPO_ROOT" 2>&1
  )" || rc=$?
  if [[ $rc -eq 0 || ! -f "$pending" ]] || ! grep -Fxq -- "de=i3" "$pending" || ! grep -Fxq -- "update=0" "$pending"; then
    echo "failed XDG_STATE_HOME install did not leave marker (rc=$rc, out=$out)"
    return 1
  fi

  rc=0
  out="$(
    env -u SHELLOPTS -u SUDO_USER HOME="$home" XDG_STATE_HOME="$state" \
      USER="testuser" PATH="$bin:$STUB_BIN:$PATH" \
      MACHINE_OWNER_FILE="$owner_file" LOGIN_FILE="$login" \
      bash "$REPO_ROOT/install.sh" --de i3 --no-packages 2>&1
  )" || rc=$?
  if [[ $rc -ne 0 || -e "$pending" || ! -f "$state/lightxdm/install-choices" ]]; then
    echo "successful install left marker or failed (rc=$rc, out=$out)"
    return 1
  fi

  # 3. Successful --install-session leaves no install-pending marker.
  rc=0
  out="$(
    env -u SHELLOPTS -u SUDO_USER HOME="$home" XDG_STATE_HOME="$state" \
      USER="testuser" PATH="$bin:$STUB_BIN:$PATH" \
      MACHINE_OWNER_FILE="$owner_file" LOGIN_FILE="$login" \
      bash "$REPO_ROOT/install.sh" --install-session "$sess_dir/openbox.desktop" 2>&1
  )" || rc=$?
  if [[ $rc -ne 0 || -e "$pending" || ! -f "$state/lightxdm/install-choices" ]] ||
    ! grep -Fxq -- "de=openbox" "$state/lightxdm/install-choices"; then
    echo "successful --install-session left marker or failed (rc=$rc, out=$out)"
    return 1
  fi

  # 4. write_install_pending is best-effort on unsafe state dir (WARNING, return 0); read_install_pending rejects symlink/dir.
  mkdir -p "$root/sym_target" "$root/bad_home/.local/state/lightxdm"
  ln -s "$root/sym_target" "$root/sym_state"
  rc=0
  out="$(HOME="$home" XDG_STATE_HOME="$root/sym_state" write_install_pending i3 0 2>&1)" || rc=$?
  if [[ $rc -ne 0 || "$out" != *"WARNING:"* || -e "$root/sym_target/lightxdm/install-pending" ]]; then
    echo "write_install_pending not best-effort on symlink state dir (rc=$rc, out=$out)"
    return 1
  fi
  printf 'de=i3\nupdate=0\nstarted=123\n' >"$root/outside_pending"
  ln -s "$root/outside_pending" "$root/bad_home/.local/state/lightxdm/install-pending"
  if HOME="$root/bad_home" XDG_STATE_HOME="" read_install_pending; then
    echo "read_install_pending accepted a symlink"
    return 1
  fi
  rm -f -- "$root/bad_home/.local/state/lightxdm/install-pending"
  mkdir -p "$root/bad_home/.local/state/lightxdm/install-pending"
  if HOME="$root/bad_home" XDG_STATE_HOME="" read_install_pending; then
    echo "read_install_pending accepted a directory"
    return 1
  fi
)
if pending_life_out="$(install_pending_lifecycle_case 2>&1)"; then
  pass "install-pending lifecycle: cleared on successful install/--install-session, skipped by read-only/standalone modes, best-effort write and safe read"
else
  fail "install-pending lifecycle: $pending_life_out"
fi
rm -rf "$TMP_DIR/install_pending_lifecycle"

# Case 72: ~/.config/lightxdm/.xinitrc-<id> supports custom sessions, overrides bundled templates, survives reruns, and is recognized by uninstall.sh
user_tmpl_dir="$TMP_DIR/user_templates"
ut_custom_home="$user_tmpl_dir/home_custom"
ut_override_home="$user_tmpl_dir/home_override"
ut_plain_home="$user_tmpl_dir/home_plain"
ut_reject_home="$user_tmpl_dir/home_reject"
ut_login="$user_tmpl_dir/login"
ut_polkit="$user_tmpl_dir/49-nopasswd.rules"
ut_dm_state="$user_tmpl_dir/state/disabled-display-managers"
mkdir -p "$ut_custom_home/.config/lightxdm" "$ut_override_home/.config/lightxdm" "$ut_plain_home" "$ut_reject_home/.config/lightxdm"

printf '#!/bin/sh\nexec dwm\n' >"$ut_custom_home/.config/lightxdm/.xinitrc-dwm"
ut_dwm_hash="$(sha256sum < "$ut_custom_home/.config/lightxdm/.xinitrc-dwm")"

ut_resolved_custom="$(HOME="$ut_custom_home" xinitrc_template "dwm")"
ut_resolved_fallback="$(HOME="$ut_custom_home" xinitrc_template "i3")"
if [[ "$ut_resolved_custom" == "$ut_custom_home/.config/lightxdm/.xinitrc-dwm" &&
  "$ut_resolved_fallback" == "$REPO_ROOT/dotfiles/.xinitrc-i3" ]]; then
  pass "xinitrc_template prefers ~/.config/lightxdm/.xinitrc-<id> and falls back to dotfiles/"
else
  fail "xinitrc_template resolution (custom=$ut_resolved_custom, fallback=$ut_resolved_fallback)"
fi

cp "$ut_custom_home/.config/lightxdm/.xinitrc-dwm" "$ut_reject_home/.config/lightxdm/.xinitrc-dwm"
cp "$ut_custom_home/.config/lightxdm/.xinitrc-dwm" "$ut_reject_home/.config/lightxdm/.xinitrc-Dwm"
for ut_reject_case in invalid-id missing-template; do
  ut_reject_args=(--no-packages --de dwm)
  case "$ut_reject_case" in
    invalid-id) ut_reject_args=(--no-packages --de Dwm) ;;
    missing-template) ut_reject_args=(--no-packages --de awesome) ;;
  esac
  : >"$STUB_LOG"
  set +e
  output="$(HOME="$ut_reject_home" run_main_with_stubs "$sudo_pw_dir" "${ut_reject_args[@]}" 2>&1)"
  status=$?
  set -e
  if [[ $status -eq 1 && "$output" == *"Unsupported desktop environment:"* && ! -s "$STUB_LOG" ]]; then
    pass "main rejects ~/.config/lightxdm custom session when $ut_reject_case"
  else
    fail "main ~/.config/lightxdm rejection ($ut_reject_case, status=$status, log=$(cat "$STUB_LOG"), output=$output)"
  fi
done

printf '#%%PAM-1.0\nauth       include      system-local-login\nsession    include      system-local-login\n' >"$ut_login"
set +e
output="$(
  env -u SHELLOPTS -u SUDO_USER \
    HOME="$ut_custom_home" \
    PATH="$sudo_pw_dir:$STUB_BIN:$PATH" \
    USER="testuser" \
    LOGIN_FILE="$ut_login" \
    POLKIT_RULE_DEST="$ut_polkit" \
    DISPLAY_MANAGER_LINK="$user_tmpl_dir/display-manager.service" \
    DM_STATE_FILE="$ut_dm_state" \
    bash "$REPO_ROOT/install.sh" --no-packages --de dwm 2>&1
)"
status=$?
set -e
if [[ $status -eq 0 && ! -e "$REPO_ROOT/dotfiles/.xinitrc-dwm" ]] &&
  [[ -x "$ut_custom_home/.xinitrc" && ! -L "$ut_custom_home/.xinitrc" ]] &&
  [[ ! -e "$ut_custom_home/.local/state/lightxdm/install-pending" ]] &&
  [[ "$(sha256sum < "$ut_custom_home/.xinitrc")" == "$ut_dwm_hash" ]] &&
  [[ -f "$ut_custom_home/.xinitrc.lightxdm.absent" && ! -e "$ut_custom_home/.xinitrc.lightxdm.bak" && ! -e "$ut_custom_home/.xinitrc.lightxdm-edited" ]] &&
  [[ "$(sha256sum < "$ut_custom_home/.config/lightxdm/.xinitrc-dwm")" == "$ut_dwm_hash" ]]; then
  pass "install.sh --no-packages --de dwm installs ~/.config/lightxdm/.xinitrc-dwm without touching checkout"
else
  fail "install.sh custom ~/.config/lightxdm/.xinitrc-dwm (status=$status, output=$output)"
fi

set +e
output="$(
  env -u SHELLOPTS -u SUDO_USER \
    HOME="$ut_custom_home" \
    PATH="$sudo_pw_dir:$STUB_BIN:$PATH" \
    USER="testuser" \
    LOGIN_FILE="$ut_login" \
    POLKIT_RULE_DEST="$ut_polkit" \
    DISPLAY_MANAGER_LINK="$user_tmpl_dir/display-manager.service" \
    DM_STATE_FILE="$ut_dm_state" \
    bash "$REPO_ROOT/install.sh" --de dwm --no-packages 2>&1
)"
status_rerun=$?
set -e
(
  export HOME="$ut_custom_home"
  export USER="testuser"
  copy_dotfiles "i3" 2>/dev/null
  copy_dotfiles "dwm" 2>/dev/null
)
if [[ $status_rerun -eq 0 ]] &&
  [[ "$(sha256sum < "$ut_custom_home/.xinitrc")" == "$ut_dwm_hash" ]] &&
  [[ ! -e "$ut_custom_home/.xinitrc.lightxdm-edited" && ! -e "$ut_custom_home/.xinitrc.lightxdm.bak" ]] &&
  [[ "$(sha256sum < "$ut_custom_home/.config/lightxdm/.xinitrc-dwm")" == "$ut_dwm_hash" ]]; then
  pass "rerunning install/copy_dotfiles with ~/.config/lightxdm template does not create .xinitrc.lightxdm-edited"
else
  fail "rerun with ~/.config/lightxdm template (status=$status_rerun, output=$output)"
fi

printf '# pre-existing user xinitrc\n' >"$ut_override_home/.xinitrc"
printf '#!/bin/sh\nexec i3 --shmlog-size=0\n' >"$ut_override_home/.config/lightxdm/.xinitrc-i3"
ut_i3_override_hash="$(sha256sum < "$ut_override_home/.config/lightxdm/.xinitrc-i3")"
ut_missing_bundled_dir="$user_tmpl_dir/missing_bundled"
mkdir -p "$ut_missing_bundled_dir"
cp -R "$REPO_ROOT/dotfiles" "$REPO_ROOT/polkit" "$ut_missing_bundled_dir/"
rm "$ut_missing_bundled_dir/dotfiles/.xinitrc-i3"

rm -f "$LOGIN_FILE" "${LOGIN_FILE}.lightxdm.bak" "$POLKIT_RULE_DEST" "${POLKIT_RULE_DEST}.lightxdm.bak" "${POLKIT_RULE_DEST}.lightxdm.absent"
write_stock_login
set +e
output="$(
  # shellcheck disable=SC2034  # main uses SCRIPT_DIR from the sourced installer
  SCRIPT_DIR="$ut_missing_bundled_dir"
  export HOME="$ut_override_home"
  export PATH="$sudo_pw_dir:$STUB_BIN:$PATH"
  export USER="testuser"
  unset SUDO_USER
  main --de i3 2>&1
)"
status_override_missing=$?
set -e
(
  export HOME="$ut_override_home"
  export USER="testuser"
  copy_dotfiles "i3" 2>/dev/null
)
(
  export HOME="$ut_plain_home"
  export USER="testuser"
  copy_dotfiles "i3" 2>/dev/null
)
if [[ $status_override_missing -eq 0 ]] &&
  [[ -x "$ut_override_home/.xinitrc" ]] &&
  [[ "$(sha256sum < "$ut_override_home/.xinitrc")" == "$ut_i3_override_hash" ]] &&
  [[ "$(sha256sum < "$ut_override_home/.xinitrc")" != "$(sha256sum < "$REPO_ROOT/dotfiles/.xinitrc-i3")" ]] &&
  [[ -f "$ut_override_home/.xinitrc.lightxdm.bak" && "$(cat "$ut_override_home/.xinitrc.lightxdm.bak")" == "# pre-existing user xinitrc" ]] &&
  [[ ! -e "$ut_override_home/.xinitrc.lightxdm-edited" ]] &&
  [[ ! -e "$ut_plain_home/.config/lightxdm" ]]; then
  pass "A user .config/lightxdm/.xinitrc-i3 overrides dotfiles/.xinitrc-i3 without creating ~/.config/lightxdm when absent"
else
  fail "user .config/lightxdm/.xinitrc-i3 override (status=$status_override_missing, output=$output)"
fi

if [[ $EUID -eq 0 ]]; then
  ut_uninstall_runner=(bash)
elif [[ $can_unshare -eq 1 ]]; then
  ut_uninstall_runner=(unshare -r bash)
else
  ut_uninstall_runner=()
fi
if [[ ${#ut_uninstall_runner[@]} -eq 0 ]]; then
  skip "uninstall.sh handles ~/.config/lightxdm templates (unshare -r unavailable)"
else
  set +e
  out_ut_custom="$(
    env TARGET_HOME="$ut_custom_home" \
      LOGIN_FILE="$user_tmpl_dir/u_login1" \
      OVERRIDE_DIR="$user_tmpl_dir/getty.d" \
      POLKIT_RULE="$user_tmpl_dir/u_polkit1" \
      DM_STATE_FILE="$user_tmpl_dir/u_dm1" \
      "${ut_uninstall_runner[@]}" "$REPO_ROOT/uninstall.sh" 2>&1
  )"
  st_ut_custom=$?
  out_ut_override="$(
    env TARGET_HOME="$ut_override_home" \
      LOGIN_FILE="$user_tmpl_dir/u_login2" \
      OVERRIDE_DIR="$user_tmpl_dir/getty.d" \
      POLKIT_RULE="$user_tmpl_dir/u_polkit2" \
      DM_STATE_FILE="$user_tmpl_dir/u_dm2" \
      "${ut_uninstall_runner[@]}" "$REPO_ROOT/uninstall.sh" 2>&1
  )"
  st_ut_override=$?
  set -e
  if [[ $st_ut_custom -eq 0 && $st_ut_override -eq 0 ]] &&
    [[ ! -e "$ut_custom_home/.xinitrc" && ! -L "$ut_custom_home/.xinitrc" ]] &&
    [[ ! -e "$ut_custom_home/.xinitrc.lightxdm.absent" && ! -e "$ut_custom_home/.xinitrc.lightxdm-edited" ]] &&
    [[ -f "$ut_custom_home/.config/lightxdm/.xinitrc-dwm" && "$(sha256sum < "$ut_custom_home/.config/lightxdm/.xinitrc-dwm")" == "$ut_dwm_hash" ]] &&
    [[ -f "$ut_override_home/.xinitrc" && "$(cat "$ut_override_home/.xinitrc")" == "# pre-existing user xinitrc" ]] &&
    [[ ! -e "$ut_override_home/.xinitrc.lightxdm.bak" && ! -e "$ut_override_home/.xinitrc.lightxdm-edited" ]] &&
    [[ -f "$ut_override_home/.config/lightxdm/.xinitrc-i3" && "$(sha256sum < "$ut_override_home/.config/lightxdm/.xinitrc-i3")" == "$ut_i3_override_hash" ]]; then
    pass "uninstall.sh removes or restores ~/.xinitrc installed from ~/.config/lightxdm and leaves ~/.config/lightxdm intact"
  else
    fail "uninstall.sh ~/.config/lightxdm templates (c=$st_ut_custom:$out_ut_custom | o=$st_ut_override:$out_ut_override)"
  fi
fi

# Case 72b: a user template pointing to ~/.xinitrc must not identify it as a lightXDM file
for ut_link_de in xfce dwm; do
  ut_link_dir="$user_tmpl_dir/link_$ut_link_de"
  ut_link_home="$ut_link_dir/home"
  mkdir -p "$ut_link_home/.config/lightxdm"
  printf '# user xinitrc\nexec dwm\n' >"$ut_link_home/.xinitrc"
  ut_link_hash="$(sha256sum < "$ut_link_home/.xinitrc")"
  ln -s ../../.xinitrc "$ut_link_home/.config/lightxdm/.xinitrc-dwm"
  write_stock_login "$ut_link_dir/login"
  set +e
  output="$(
    env -u SHELLOPTS -u SUDO_USER \
      HOME="$ut_link_home" \
      PATH="$sudo_pw_dir:$STUB_BIN:$PATH" \
      USER="testuser" \
      LOGIN_FILE="$ut_link_dir/login" \
      POLKIT_RULE_DEST="$ut_link_dir/polkit" \
      DISPLAY_MANAGER_LINK="$ut_link_dir/display-manager.service" \
      DM_STATE_FILE="$ut_link_dir/state/disabled-display-managers" \
      bash "$REPO_ROOT/install.sh" --no-packages --de "$ut_link_de" 2>&1
  )"
  status=$?
  set -e
  if [[ "$ut_link_de" == xfce ]]; then
    if [[ $status -eq 0 && -f "$ut_link_home/.xinitrc.lightxdm.bak" ]] &&
      [[ "$(sha256sum < "$ut_link_home/.xinitrc.lightxdm.bak")" == "$ut_link_hash" ]] &&
      [[ "$(sha256sum < "$ut_link_home/.xinitrc")" == "$(sha256sum < "$REPO_ROOT/dotfiles/.xinitrc-xfce")" ]]; then
      pass "install.sh backs up ~/.xinitrc when another session's user template links to it"
    else
      fail "install.sh backup with linked user template (status=$status, output=$output)"
    fi
  else
    if [[ $status -eq 1 && "$output" == *"template for dwm is ~/.xinitrc itself"* && ! -L "$ut_link_home/.xinitrc" ]] &&
      [[ "$(sha256sum < "$ut_link_home/.xinitrc")" == "$ut_link_hash" ]] &&
      [[ "$ut_link_home/.config/lightxdm/.xinitrc-dwm" -ef "$ut_link_home/.xinitrc" ]] &&
      [[ ! -e "$ut_link_home/.xinitrc.lightxdm.bak" && ! -e "$ut_link_home/.xinitrc.lightxdm.absent" && ! -e "$ut_link_home/.xinitrc.lightxdm-edited" ]]; then
      pass "install.sh rejects a user template pointing to ~/.xinitrc without changing ~/.xinitrc"
    else
      fail "install.sh rejects self template (status=$status, output=$output)"
    fi
  fi
done

if [[ ${#ut_uninstall_runner[@]} -eq 0 ]]; then
  skip "uninstall.sh keeps ~/.xinitrc when a user template links to it (unshare -r unavailable)"
else
  ut_link_keep_home="$user_tmpl_dir/home_link_keep"
  mkdir -p "$ut_link_keep_home/.config/lightxdm"
  printf '# user xinitrc\nexec dwm\n' >"$ut_link_keep_home/.xinitrc"
  ut_link_keep_hash="$(sha256sum < "$ut_link_keep_home/.xinitrc")"
  ln -s ../../.xinitrc "$ut_link_keep_home/.config/lightxdm/.xinitrc-dwm"
  set +e
  output="$(
    env TARGET_HOME="$ut_link_keep_home" \
      LOGIN_FILE="$user_tmpl_dir/u_link_login" \
      OVERRIDE_DIR="$user_tmpl_dir/getty.d" \
      POLKIT_RULE="$user_tmpl_dir/u_link_polkit" \
      DM_STATE_FILE="$user_tmpl_dir/u_link_dm" \
      "${ut_uninstall_runner[@]}" "$REPO_ROOT/uninstall.sh" 2>&1
  )"
  status=$?
  set -e
  if [[ $status -eq 0 && -f "$ut_link_keep_home/.xinitrc" ]] &&
    [[ "$(sha256sum < "$ut_link_keep_home/.xinitrc")" == "$ut_link_keep_hash" ]] &&
    [[ -L "$ut_link_keep_home/.config/lightxdm/.xinitrc-dwm" && "$ut_link_keep_home/.config/lightxdm/.xinitrc-dwm" -ef "$ut_link_keep_home/.xinitrc" ]]; then
    pass "uninstall.sh keeps ~/.xinitrc when a user template links to it"
  else
    fail "uninstall.sh with linked user template (status=$status, output=$output)"
  fi

  # With an install marker, user templates count; the linked one must still not match ~/.xinitrc itself.
  ut_link_marker_home="$user_tmpl_dir/home_link_marker"
  mkdir -p "$ut_link_marker_home/.config/lightxdm"
  printf '# user xinitrc\nexec dwm\n' >"$ut_link_marker_home/.xinitrc"
  : >"$ut_link_marker_home/.xinitrc.lightxdm.absent"
  ln -s ../../.xinitrc "$ut_link_marker_home/.config/lightxdm/.xinitrc-dwm"
  set +e
  output="$(
    env TARGET_HOME="$ut_link_marker_home" \
      LOGIN_FILE="$user_tmpl_dir/u_link_marker_login" \
      OVERRIDE_DIR="$user_tmpl_dir/getty.d" \
      POLKIT_RULE="$user_tmpl_dir/u_link_marker_polkit" \
      DM_STATE_FILE="$user_tmpl_dir/u_link_marker_dm" \
      "${ut_uninstall_runner[@]}" "$REPO_ROOT/uninstall.sh" 2>&1
  )"
  status=$?
  set -e
  if [[ $status -eq 0 && -f "$ut_link_marker_home/.xinitrc.lightxdm-edited" ]] &&
    [[ "$(sha256sum < "$ut_link_marker_home/.xinitrc.lightxdm-edited")" == "$ut_link_keep_hash" ]]; then
    pass "uninstall.sh saves a marker-backed ~/.xinitrc that a user template links to instead of deleting it"
  else
    fail "uninstall.sh with marker and linked user template (status=$status, output=$output)"
  fi
fi

# A ~/.xinitrc symlink to the selected user or bundled template is replaced and restored
for ut_selected_kind in user bundled; do
  ut_selected_dir="$user_tmpl_dir/selected_$ut_selected_kind"
  ut_selected_home="$ut_selected_dir/home"
  mkdir -p "$ut_selected_home/.config/lightxdm"
  if [[ "$ut_selected_kind" == user ]]; then
    ut_selected_de=dwm
    ut_selected_target=.config/lightxdm/.xinitrc-dwm
    printf '#!/bin/sh\nexec dwm\n' >"$ut_selected_home/$ut_selected_target"
    ut_selected_template="$ut_selected_home/$ut_selected_target"
  else
    ut_selected_de=xfce
    ut_selected_target="$REPO_ROOT/dotfiles/.xinitrc-xfce"
    ut_selected_template="$ut_selected_target"
  fi
  ut_selected_hash="$(sha256sum < "$ut_selected_template")"
  ln -s "$ut_selected_target" "$ut_selected_home/.xinitrc"
  write_stock_login "$ut_selected_dir/login"
  set +e
  output="$(
    env -u SHELLOPTS -u SUDO_USER \
      HOME="$ut_selected_home" \
      PATH="$sudo_pw_dir:$STUB_BIN:$PATH" \
      USER="testuser" \
      LOGIN_FILE="$ut_selected_dir/login" \
      POLKIT_RULE_DEST="$ut_selected_dir/polkit" \
      DISPLAY_MANAGER_LINK="$ut_selected_dir/display-manager.service" \
      DM_STATE_FILE="$ut_selected_dir/state/disabled-display-managers" \
      bash "$REPO_ROOT/install.sh" --no-packages --de "$ut_selected_de" 2>&1
  )"
  status=$?
  set -e
  if [[ $status -eq 0 && -x "$ut_selected_home/.xinitrc" && ! -L "$ut_selected_home/.xinitrc" ]] &&
    [[ "$(sha256sum < "$ut_selected_home/.xinitrc")" == "$ut_selected_hash" ]] &&
    [[ -L "$ut_selected_home/.xinitrc.lightxdm.bak" && "$(readlink "$ut_selected_home/.xinitrc.lightxdm.bak")" == "$ut_selected_target" ]] &&
    [[ "$(sha256sum < "$ut_selected_template")" == "$ut_selected_hash" ]]; then
    pass "install.sh replaces ~/.xinitrc linked to the selected $ut_selected_kind template and backs up the link"
  else
    fail "install.sh with ~/.xinitrc linked to selected $ut_selected_kind template (status=$status, output=$output)"
  fi
  if [[ ${#ut_uninstall_runner[@]} -eq 0 ]]; then
    skip "uninstall.sh restores ~/.xinitrc linked to selected $ut_selected_kind template (unshare -r unavailable)"
  else
    set +e
    output="$(
      env TARGET_HOME="$ut_selected_home" \
        LOGIN_FILE="$ut_selected_dir/u_login" \
        OVERRIDE_DIR="$ut_selected_dir/getty.d" \
        POLKIT_RULE="$ut_selected_dir/u_polkit" \
        DM_STATE_FILE="$ut_selected_dir/u_dm" \
        "${ut_uninstall_runner[@]}" "$REPO_ROOT/uninstall.sh" 2>&1
    )"
    status=$?
    set -e
    if [[ $status -eq 0 && -L "$ut_selected_home/.xinitrc" && "$(readlink "$ut_selected_home/.xinitrc")" == "$ut_selected_target" ]] &&
      [[ ! -e "$ut_selected_home/.xinitrc.lightxdm.bak" && ! -L "$ut_selected_home/.xinitrc.lightxdm.bak" ]] &&
      [[ "$(sha256sum < "$ut_selected_template")" == "$ut_selected_hash" ]]; then
      pass "uninstall.sh restores ~/.xinitrc linked to selected $ut_selected_kind template"
    else
      fail "uninstall.sh with ~/.xinitrc linked to selected $ut_selected_kind template (status=$status, output=$output)"
    fi
  fi
done

# Case 72c: a pre-existing ~/.xinitrc copied to ~/.config/lightxdm is backed up on first install, restored by uninstall, and kept without markers
for ut_copy_de in xfce dwm; do
  ut_copy_dir="$user_tmpl_dir/copy_$ut_copy_de"
  ut_copy_home="$ut_copy_dir/home"
  mkdir -p "$ut_copy_home/.config/lightxdm"
  printf '#!/bin/sh\nexec dwm\n' >"$ut_copy_home/.xinitrc"
  ut_copy_hash="$(sha256sum < "$ut_copy_home/.xinitrc")"
  cp "$ut_copy_home/.xinitrc" "$ut_copy_home/.config/lightxdm/.xinitrc-dwm"
  write_stock_login "$ut_copy_dir/login"
  set +e
  output="$(
    env -u SHELLOPTS -u SUDO_USER \
      HOME="$ut_copy_home" \
      PATH="$sudo_pw_dir:$STUB_BIN:$PATH" \
      USER="testuser" \
      LOGIN_FILE="$ut_copy_dir/login" \
      POLKIT_RULE_DEST="$ut_copy_dir/polkit" \
      DISPLAY_MANAGER_LINK="$ut_copy_dir/display-manager.service" \
      DM_STATE_FILE="$ut_copy_dir/state/disabled-display-managers" \
      bash "$REPO_ROOT/install.sh" --no-packages --de "$ut_copy_de" 2>&1
  )"
  status=$?
  set -e
  (
    export HOME="$ut_copy_home"
    export USER="testuser"
    copy_dotfiles "$ut_copy_de" 2>/dev/null
  )
  ut_expected_installed_hash="$ut_copy_hash"
  if [[ "$ut_copy_de" == "xfce" ]]; then
    ut_expected_installed_hash="$(sha256sum < "$REPO_ROOT/dotfiles/.xinitrc-xfce")"
  fi
  if [[ $status -eq 0 && -f "$ut_copy_home/.xinitrc.lightxdm.bak" ]] &&
    [[ "$(sha256sum < "$ut_copy_home/.xinitrc.lightxdm.bak")" == "$ut_copy_hash" ]] &&
    [[ "$(sha256sum < "$ut_copy_home/.xinitrc")" == "$ut_expected_installed_hash" ]] &&
    [[ ! -e "$ut_copy_home/.xinitrc.lightxdm.absent" && ! -e "$ut_copy_home/.xinitrc.lightxdm-edited" ]]; then
    pass "install.sh backs up pre-existing ~/.xinitrc equal to user template (--de $ut_copy_de)"
  else
    fail "install.sh backup with copied user template (--de $ut_copy_de, status=$status, output=$output)"
  fi

  if [[ ${#ut_uninstall_runner[@]} -eq 0 ]]; then
    skip "uninstall.sh restores ~/.xinitrc backed up despite matching user template (--de $ut_copy_de; unshare -r unavailable)"
  else
    set +e
    out_u1="$(
      env TARGET_HOME="$ut_copy_home" \
        LOGIN_FILE="$ut_copy_dir/u_login" \
        OVERRIDE_DIR="$ut_copy_dir/getty.d" \
        POLKIT_RULE="$ut_copy_dir/u_polkit" \
        DM_STATE_FILE="$ut_copy_dir/u_dm" \
        "${ut_uninstall_runner[@]}" "$REPO_ROOT/uninstall.sh" 2>&1
    )"
    st_u1=$?
    out_u2="$(
      env TARGET_HOME="$ut_copy_home" \
        LOGIN_FILE="$ut_copy_dir/u_login" \
        OVERRIDE_DIR="$ut_copy_dir/getty.d" \
        POLKIT_RULE="$ut_copy_dir/u_polkit" \
        DM_STATE_FILE="$ut_copy_dir/u_dm" \
        "${ut_uninstall_runner[@]}" "$REPO_ROOT/uninstall.sh" 2>&1
    )"
    st_u2=$?
    set -e
    if [[ $st_u1 -eq 0 && $st_u2 -eq 0 && -f "$ut_copy_home/.xinitrc" ]] &&
      [[ "$(sha256sum < "$ut_copy_home/.xinitrc")" == "$ut_copy_hash" ]] &&
      [[ ! -e "$ut_copy_home/.xinitrc.lightxdm.bak" && ! -e "$ut_copy_home/.xinitrc.lightxdm.absent" && ! -e "$ut_copy_home/.xinitrc.lightxdm-edited" ]] &&
      [[ -f "$ut_copy_home/.config/lightxdm/.xinitrc-dwm" && "$(sha256sum < "$ut_copy_home/.config/lightxdm/.xinitrc-dwm")" == "$ut_copy_hash" ]] &&
      [[ "$out_u2" == *"Keeping $ut_copy_home/.xinitrc"* ]]; then
      pass "uninstall.sh restores ~/.xinitrc equal to user template and keeps it on repeat uninstall (--de $ut_copy_de)"
    else
      fail "uninstall.sh restore/keep with copied user template (--de $ut_copy_de, s1=$st_u1:$out_u1 | s2=$st_u2:$out_u2)"
    fi
  fi
done

if [[ ${#ut_uninstall_runner[@]} -eq 0 ]]; then
  skip "uninstall.sh keeps pre-existing ~/.xinitrc copied to ~/.config/lightxdm when no markers exist (unshare -r unavailable)"
else
  ut_nomarker_home="$user_tmpl_dir/home_copy_nomarker"
  mkdir -p "$ut_nomarker_home/.config/lightxdm"
  printf '#!/bin/sh\nexec dwm\n' >"$ut_nomarker_home/.xinitrc"
  ut_nomarker_hash="$(sha256sum < "$ut_nomarker_home/.xinitrc")"
  cp "$ut_nomarker_home/.xinitrc" "$ut_nomarker_home/.config/lightxdm/.xinitrc-dwm"
  set +e
  output="$(
    env TARGET_HOME="$ut_nomarker_home" \
      LOGIN_FILE="$user_tmpl_dir/u_nm_login" \
      OVERRIDE_DIR="$user_tmpl_dir/getty.d" \
      POLKIT_RULE="$user_tmpl_dir/u_nm_polkit" \
      DM_STATE_FILE="$user_tmpl_dir/u_nm_dm" \
      "${ut_uninstall_runner[@]}" "$REPO_ROOT/uninstall.sh" 2>&1
  )"
  status=$?
  set -e
  if [[ $status -eq 0 && -f "$ut_nomarker_home/.xinitrc" ]] &&
    [[ "$(sha256sum < "$ut_nomarker_home/.xinitrc")" == "$ut_nomarker_hash" ]] &&
    [[ -f "$ut_nomarker_home/.config/lightxdm/.xinitrc-dwm" && "$(sha256sum < "$ut_nomarker_home/.config/lightxdm/.xinitrc-dwm")" == "$ut_nomarker_hash" ]] &&
    [[ ! -e "$ut_nomarker_home/.xinitrc.lightxdm-edited" ]] &&
    [[ "$output" == *"Keeping $ut_nomarker_home/.xinitrc"* ]]; then
    pass "uninstall.sh keeps ~/.xinitrc equal to user template when no markers exist"
  else
    fail "uninstall.sh no-marker copied user template (status=$status, output=$output)"
  fi
fi

# Case 73: --list-packages prints the package set one per line without sudo, root/wheel checks, or side effects
help_list_pkgs_out="$(HOME="$help_home" bash "$REPO_ROOT/install.sh" --help 2>&1)"
if [[ "$help_list_pkgs_out" == *"--list-packages"* ]]; then
  pass "install.sh --help documents --list-packages"
else
  fail "install.sh --help missing --list-packages (output=$help_list_pkgs_out)"
fi

lp_dir="$TMP_DIR/list_packages"
lp_home="$lp_dir/home"
lp_bin="$lp_dir/bin"
lp_no_sudo_bin="$lp_dir/no_sudo_bin"
lp_login="$lp_dir/login"
lp_polkit="$lp_dir/49-nopasswd.rules"
lp_dm_state="$lp_dir/state/disabled-display-managers"
lp_out_file="$lp_dir/stdout"
lp_err="$lp_dir/stderr"
mkdir -p "$lp_home/.config/lightxdm" "$lp_bin" "$lp_no_sudo_bin"
printf '#!/bin/sh\nexec dwm\n' >"$lp_home/.config/lightxdm/.xinitrc-dwm"
lp_dwm_hash="$(sha256sum < "$lp_home/.config/lightxdm/.xinitrc-dwm")"
printf '# untouched login\n' >"$lp_login"
lp_login_hash="$(sha256sum < "$lp_login")"

cat >"$lp_bin/sudo" <<'EOF'
#!/usr/bin/env bash
echo "sudo $*" >>"${STUB_LOG:-/dev/null}"
exit 1
EOF
cat >"$lp_bin/id" <<'EOF'
#!/usr/bin/env bash
echo "id $*" >>"${STUB_LOG:-/dev/null}"
echo "users"
EOF
chmod +x "$lp_bin/sudo" "$lp_bin/id"
for lp_tool in bash dirname; do
  ln -sf "$(command -v "$lp_tool")" "$lp_no_sudo_bin/$lp_tool"
done
ln -sf "$lp_bin/id" "$lp_no_sudo_bin/id"
ln -sf "$STUB_BIN/pacman" "$lp_no_sudo_bin/pacman"
ln -sf "$STUB_BIN/systemctl" "$lp_no_sudo_bin/systemctl"

for spec in "${de_pkg_specs[@]}"; do
  IFS='|' read -r lp_de _ lp_de_pkgs <<<"$spec"
  lp_base_pkgs="$expected_base_pkgs"
  case "$lp_de" in
    plasma | gnome | budgie) lp_base_pkgs="$expected_wayland_base_pkgs" ;;
  esac
  read -r -a lp_expected_arr <<<"$lp_base_pkgs $lp_de_pkgs"
  lp_expected_out="$(printf '%s\n' "${lp_expected_arr[@]}")"
  lp_expected_sum="$(printf '%s\n' "${lp_expected_arr[@]}" | sha256sum)"

  lp_no_kr_arr=()
  for lp_pkg in "${lp_expected_arr[@]}"; do
    case "$lp_pkg" in
      gnome-keyring | kwallet-pam) ;;
      *) lp_no_kr_arr+=("$lp_pkg") ;;
    esac
  done
  lp_expected_no_kr_out="$(printf '%s\n' "${lp_no_kr_arr[@]}")"
  lp_expected_no_kr_sum="$(printf '%s\n' "${lp_no_kr_arr[@]}" | sha256sum)"

  : >"$STUB_LOG"
  : >"$lp_out_file"
  : >"$lp_err"
  set +e
  env -u SHELLOPTS -u SUDO_USER \
    HOME="$lp_home" \
    PATH="$lp_bin:$STUB_BIN:$PATH" \
    USER="plainuser" \
    LOGIN_FILE="$lp_login" \
    POLKIT_RULE_DEST="$lp_polkit" \
    DISPLAY_MANAGER_LINK="$lp_dir/display-manager.service" \
    DM_STATE_FILE="$lp_dm_state" \
    bash "$REPO_ROOT/install.sh" --list-packages --de "$lp_de" >"$lp_out_file" 2>"$lp_err"
  lp_status=$?
  set -e
  lp_out="$(cat "$lp_out_file")"
  lp_stderr="$(cat "$lp_err")"
  if [[ $lp_status -eq 0 && "$lp_out" == "$lp_expected_out" &&
    "$(sha256sum < "$lp_out_file")" == "$lp_expected_sum" &&
    -z "$lp_stderr" && ! -s "$STUB_LOG" ]] &&
    [[ ! -e "$lp_home/.bash_profile" && ! -e "$lp_home/.xinitrc" && ! -e "$lp_polkit" && ! -e "$lp_dm_state" ]] &&
    [[ "$(sha256sum < "$lp_login")" == "$lp_login_hash" ]] &&
    [[ "$(sha256sum < "$lp_home/.config/lightxdm/.xinitrc-dwm")" == "$lp_dwm_hash" ]]; then
    pass "install.sh --list-packages --de $lp_de prints exact package list without stubs or side effects"
  else
    fail "install.sh --list-packages --de $lp_de (status=$lp_status, out=$lp_out, err=$lp_stderr, log=$(cat "$STUB_LOG"))"
  fi

  for lp_kr_flags in "--list-packages --no-keyring --de $lp_de" "--de $lp_de --no-keyring --list-packages"; do
    read -r -a lp_kr_args <<<"$lp_kr_flags"
    : >"$STUB_LOG"
    : >"$lp_out_file"
    : >"$lp_err"
    set +e
    env -u SHELLOPTS -u SUDO_USER \
      HOME="$lp_home" \
      PATH="$lp_bin:$STUB_BIN:$PATH" \
      USER="plainuser" \
      LOGIN_FILE="$lp_login" \
      POLKIT_RULE_DEST="$lp_polkit" \
      DISPLAY_MANAGER_LINK="$lp_dir/display-manager.service" \
      DM_STATE_FILE="$lp_dm_state" \
      bash "$REPO_ROOT/install.sh" "${lp_kr_args[@]}" >"$lp_out_file" 2>"$lp_err"
    lp_kr_status=$?
    set -e
    lp_kr_out="$(cat "$lp_out_file")"
    lp_kr_stderr="$(cat "$lp_err")"
    if [[ $lp_kr_status -eq 0 && "$lp_kr_out" == "$lp_expected_no_kr_out" &&
      "$(sha256sum < "$lp_out_file")" == "$lp_expected_no_kr_sum" &&
      "$lp_kr_out" != *"gnome-keyring"* && "$lp_kr_out" != *"kwallet-pam"* &&
      -z "$lp_kr_stderr" && ! -s "$STUB_LOG" ]]; then
      pass "install.sh $lp_kr_flags omits keyring packages and calls no stub"
    else
      fail "install.sh $lp_kr_flags (status=$lp_kr_status, out=$lp_kr_out, err=$lp_kr_stderr, log=$(cat "$STUB_LOG"))"
    fi
  done

  : >"$STUB_LOG"
  set +e
  STUB_PACMAN_MISSING="${lp_expected_arr[*]}" install_packages "$lp_de" 2>/dev/null
  lp_inst_status=$?
  set -e
  lp_inst_log="$(cat "$STUB_LOG")"
  if [[ $lp_inst_status -eq 0 ]] && grep -Fxq -- "pacman -S --needed --noconfirm ${lp_expected_arr[*]}" "$STUB_LOG"; then
    pass "install_packages $lp_de passes the exact listed packages to pacman"
  else
    fail "install_packages $lp_de vs list_packages (status=$lp_inst_status, log=$lp_inst_log)"
  fi
done

: >"$STUB_LOG"
: >"$lp_err"
set +e
lp_nosudo_out="$(
  env -u SHELLOPTS -u SUDO_USER \
    HOME="$lp_home" \
    PATH="$lp_no_sudo_bin" \
    USER="plainuser" \
    "$lp_no_sudo_bin/bash" "$REPO_ROOT/install.sh" --list-packages --de i3 2>"$lp_err"
)"
lp_nosudo_status=$?
lp_stub_main_out="$(STUB_DETECTED_DE=xfce run_main_with_stubs "$lp_bin" --list-packages --de i3 2>>"$lp_err")"
lp_stub_main_status=$?
set -e
lp_expected_i3="$(printf '%s\n' xorg-server xorg-xinit udisks2 polkit gvfs gvfs-mtp gvfs-gphoto2 gvfs-afc i3 xterm dex gnome-keyring polkit-gnome)"
if [[ $lp_nosudo_status -eq 0 && $lp_stub_main_status -eq 0 &&
  "$lp_nosudo_out" == "$lp_expected_i3" && "$lp_stub_main_out" == "$lp_expected_i3" &&
  ! -s "$lp_err" && ! -s "$STUB_LOG" ]]; then
  pass "--list-packages --de i3 succeeds without sudo or wheel membership and via main"
else
  fail "--list-packages without sudo/wheel (ns=$lp_nosudo_status:$lp_nosudo_out | main=$lp_stub_main_status:$lp_stub_main_out | err=$(cat "$lp_err") | log=$(cat "$STUB_LOG"))"
fi

if [[ $can_unshare -eq 0 ]]; then
  skip "--list-packages --de xfce exits 0 as root before check_root (unshare -r unavailable)"
else
  : >"$STUB_LOG"
  : >"$lp_err"
  set +e
  lp_root_out="$(PATH="$lp_bin:$STUB_BIN:$PATH" unshare -r bash "$REPO_ROOT/install.sh" --list-packages --de xfce 2>"$lp_err")"
  lp_root_status=$?
  set -e
  lp_expected_xfce="$(printf '%s\n' xorg-server xorg-xinit udisks2 polkit gvfs gvfs-mtp gvfs-gphoto2 gvfs-afc xfce4 xfce4-session xfce4-terminal gnome-keyring polkit-gnome)"
  if [[ $lp_root_status -eq 0 && "$lp_root_out" == "$lp_expected_xfce" && ! -s "$lp_err" && ! -s "$STUB_LOG" ]]; then
    pass "--list-packages --de xfce exits 0 before check_root even when EUID is 0"
  else
    fail "--list-packages as root (status=$lp_root_status, out=$lp_root_out, err=$(cat "$lp_err"), log=$(cat "$STUB_LOG"))"
  fi
fi

for lp_missing_de_flags in "--list-packages" "--list-packages --no-keyring"; do
  read -r -a lp_missing_de_args <<<"$lp_missing_de_flags"
  : >"$STUB_LOG"
  : >"$lp_err"
  set +e
  lp_miss_out="$(HOME="$lp_home" run_main_with_stubs "$sudo_pw_dir" "${lp_missing_de_args[@]}" 2>"$lp_err")"
  lp_miss_status=$?
  set -e
  lp_miss_err="$(cat "$lp_err")"
  if [[ $lp_miss_status -eq 1 && -z "$lp_miss_out" && "$lp_miss_err" == *"--de"* && ! -s "$STUB_LOG" ]]; then
    pass "main $lp_missing_de_flags fails without --de before running any checks or stubs"
  else
    fail "main $lp_missing_de_flags (status=$lp_miss_status, out=$lp_miss_out, err=$lp_miss_err, log=$(cat "$STUB_LOG"))"
  fi
done

for lp_wayland_de in gnome budgie; do
  : >"$STUB_LOG"
  : >"$lp_err"
  set +e
  lp_wl_out="$(HOME="$lp_home" run_main_with_stubs "$sudo_pw_dir" --list-packages --de "$lp_wayland_de" 2>"$lp_err")"
  lp_wl_status=$?
  set -e
  lp_wl_err="$(cat "$lp_err")"
  if [[ $lp_wl_status -eq 0 && "$lp_wl_out" == "$(list_packages "$lp_wayland_de")" &&
    -z "$lp_wl_err" && ! -s "$STUB_LOG" ]] &&
    ! grep -Eq '^xorg-(server|xinit)$' <<<"$lp_wl_out"; then
    pass "main --list-packages --de $lp_wayland_de lists Wayland packages before sudo -v"
  else
    fail "main --list-packages --de $lp_wayland_de (status=$lp_wl_status, out=$lp_wl_out, err=$lp_wl_err, log=$(cat "$STUB_LOG"))"
  fi
done

for lp_bad_case in custom custom-no-packages unknown empty; do
  lp_bad_args=(--list-packages --de dwm)
  case "$lp_bad_case" in
    custom-no-packages) lp_bad_args=(--list-packages --no-packages --de dwm) ;;
    unknown) lp_bad_args=(--list-packages --de bogus) ;;
    empty) lp_bad_args=(--list-packages --de "") ;;
  esac
  : >"$STUB_LOG"
  : >"$lp_err"
  set +e
  lp_bad_out="$(HOME="$lp_home" run_main_with_stubs "$sudo_pw_dir" "${lp_bad_args[@]}" 2>"$lp_err")"
  lp_bad_status=$?
  set -e
  lp_bad_err="$(cat "$lp_err")"
  if [[ $lp_bad_status -eq 1 && -z "$lp_bad_out" && "$lp_bad_err" == *"Unsupported desktop environment:"* && ! -s "$STUB_LOG" ]]; then
    pass "main rejects non-built-in --list-packages target ($lp_bad_case) before sudo -v"
  else
    fail "main --list-packages rejection ($lp_bad_case, status=$lp_bad_status, out=$lp_bad_out, err=$lp_bad_err, log=$(cat "$STUB_LOG"))"
  fi
done

# Dry-run resolves the same destinations as a real install without changing its inputs.
# Invalid backend options must stop before privilege checks or any changes.
kr_reject_dir="$dr_dir/keyring-validation"
mkdir -p "$kr_reject_dir/home/.config/lightxdm" "$kr_reject_dir/system"
printf '#!/bin/bash\nexec i3\n' >"$kr_reject_dir/home/.config/lightxdm/.xinitrc-custom-keyring"
printf '#%%PAM-1.0\n' >"$kr_reject_dir/system/login"
cp -a "$kr_reject_dir/home" "$kr_reject_dir/home-before"
cp -a "$kr_reject_dir/system" "$kr_reject_dir/system-before"
for kr_reject_case in plasma gnome xfce lxqt lxde mate cinnamon budgie i3 builtin-gnome builtin-list builtin-preview \
  conflict conflict-reversed no-id missing empty invalid init-template; do
  kr_reject_args=(--de custom-keyring --no-packages)
  case "$kr_reject_case" in
    plasma | gnome | xfce | lxqt | lxde | mate | cinnamon | budgie | i3)
      kr_reject_args=(--de "$kr_reject_case" --no-packages --keyring kwallet)
      kr_reject_message='--keyring is only for custom ids'
      ;;
    builtin-gnome | builtin-list | builtin-preview)
      kr_reject_args=(--de i3 --keyring gnome)
      case "$kr_reject_case" in
        builtin-list) kr_reject_args+=(--list-packages) ;;
        builtin-preview) kr_reject_args+=(--dry-run) ;;
      esac
      kr_reject_message='--keyring is only for custom ids'
      ;;
    conflict | conflict-reversed)
      if [[ "$kr_reject_case" == conflict ]]; then
        kr_reject_args+=(--keyring kwallet --no-keyring)
      else
        kr_reject_args+=(--no-keyring --keyring gnome)
      fi
      kr_reject_message='--keyring cannot be combined with --no-keyring'
      ;;
    no-id) kr_reject_args=(--no-packages --keyring kwallet); kr_reject_message='--keyring requires --de <custom-id>' ;;
    missing) kr_reject_args+=(--keyring); kr_reject_message='Missing argument for --keyring' ;;
    empty) kr_reject_args+=(--keyring ''); kr_reject_message='Invalid keyring backend:' ;;
    invalid) kr_reject_args+=(--keyring kde); kr_reject_message='Invalid keyring backend: kde' ;;
    init-template)
      kr_reject_args=(--init-template --de custom-keyring --keyring kwallet)
      kr_reject_message='--init-template takes only'
      ;;
  esac
  : >"$STUB_LOG"
  set +e
  # shellcheck disable=SC2016  # source and override check_root inside the isolated child
  kr_reject_out="$(env -u SHELLOPTS -u SUDO_USER HOME="$kr_reject_dir/home" USER=testuser \
    PATH="$dr_bin:$STUB_BIN:$PATH" LOGIN_FILE="$kr_reject_dir/system/login" \
    DM_STATE_FILE="$kr_reject_dir/system/dm-state" \
    GNOME_SESSION_TYPE_DEST="$kr_reject_dir/system/gnome-session-type.conf" \
    DISPLAY_MANAGER_LINK="$kr_reject_dir/system/display-manager.service" \
    AUTOLOGIN_DROPIN_DIR="$kr_reject_dir/system/getty.d" \
    bash -c 'source "$1/install.sh"; shift; check_root() { echo check_root >>"$STUB_LOG"; return 91; }; main "$@"' \
    _ "$REPO_ROOT" "${kr_reject_args[@]}" 2>&1)"
  kr_reject_status=$?
  set -e
  if [[ $kr_reject_status -eq 1 && "$kr_reject_out" == *"$kr_reject_message"* && ! -s "$STUB_LOG" ]] &&
    diff -r "$kr_reject_dir/home-before" "$kr_reject_dir/home" >/dev/null &&
    diff -r "$kr_reject_dir/system-before" "$kr_reject_dir/system" >/dev/null; then
    pass "--keyring rejects $kr_reject_case before privilege checks or changes"
  else
    fail "--keyring validation ($kr_reject_case, status=$kr_reject_status, output=$kr_reject_out, log=$(cat "$STUB_LOG"))"
  fi
done

# --check-keyring reads only the user's existing collection, without service activation.
if [[ $EUID -eq 0 ]]; then
  skip "--check-keyring session results (requires a non-root user)"
else
  for ck_backend in gnome kwallet; do
    ck_collection=login
    [[ "$ck_backend" != kwallet ]] || ck_collection=kdewallet
    for ck_result in unlocked locked unavailable unexpected empty; do
      case "$ck_result" in
        unlocked) ck_expected_status=0; ck_message="collection '$ck_collection' is unlocked." ;;
        locked) ck_expected_status=1; ck_message="collection '$ck_collection' is locked." ;;
        unavailable) ck_expected_status=2; ck_message="collection '$ck_collection' is unavailable: Unknown object" ;;
        unexpected) ck_expected_status=2; ck_message="collection '$ck_collection' is unavailable: s unexpected" ;;
        empty) ck_expected_status=2; ck_message="collection '$ck_collection' is unavailable: busctl returned no output" ;;
      esac
      : >"$ck_dir/busctl.log"
      : >"$STUB_LOG"
      set +e
      ck_output="$(env -u SHELLOPTS HOME="$ck_dir/home" PATH="$ck_dir/bin:$PATH" \
        KEYRING_CHECK_LOG="$ck_dir/busctl.log" KEYRING_CHECK_RESULT="$ck_result" \
        bash "$REPO_ROOT/install.sh" --check-keyring "$ck_backend" 2>&1)"
      ck_status=$?
      set -e
      ck_args="$(cat "$ck_dir/busctl.log")"
      if [[ $ck_status -eq $ck_expected_status && "$ck_output" == *"$ck_message"* &&
        "$ck_args" == "--user --auto-start=no call org.freedesktop.secrets /org/freedesktop/secrets/collection/$ck_collection org.freedesktop.DBus.Properties Get ss org.freedesktop.Secret.Collection Locked" &&
        ! -s "$STUB_LOG" ]]; then
        pass "--check-keyring $ck_backend reports $ck_result without activation or sudo"
      else
        fail "--check-keyring $ck_backend $ck_result (status=$ck_status, output=$ck_output, args=$ck_args, log=$(cat "$STUB_LOG"))"
      fi
    done

    for ck_result in unlocked locked unavailable unexpected empty; do
      case "$ck_result" in
        unlocked) ck_expected_status=0 ;;
        locked) ck_expected_status=1 ;;
        *) ck_expected_status=2 ;;
      esac
      for ck_order in forward reversed; do
        if [[ "$ck_order" == forward ]]; then
          ck_json_argv=(--check-keyring "$ck_backend" --json)
        else
          ck_json_argv=(--json --check-keyring "$ck_backend")
        fi
        : >"$ck_dir/busctl.log"
        : >"$STUB_LOG"
        set +e
        ck_output="$(env -u SHELLOPTS HOME="$ck_dir/home" PATH="$ck_dir/bin:$PATH" \
          KEYRING_CHECK_LOG="$ck_dir/busctl.log" KEYRING_CHECK_RESULT="$ck_result" \
          bash "$REPO_ROOT/install.sh" "${ck_json_argv[@]}" 2>"$ck_dir/json.err")"
        ck_status=$?
        set -e
        ck_args="$(cat "$ck_dir/busctl.log")"
        if [[ $ck_status -eq $ck_expected_status && ! -s "$ck_dir/json.err" &&
          "$ck_args" == "--user --auto-start=no call org.freedesktop.secrets /org/freedesktop/secrets/collection/$ck_collection org.freedesktop.DBus.Properties Get ss org.freedesktop.Secret.Collection Locked" &&
          ! -s "$STUB_LOG" ]] &&
          CK_BACKEND="$ck_backend" CK_COLLECTION="$ck_collection" CK_RESULT="$ck_result" python3 - "$ck_output" <<'PY'
import json, os, sys
d = json.loads(sys.argv[1])
backend = os.environ["CK_BACKEND"]
collection = os.environ["CK_COLLECTION"]
result = os.environ["CK_RESULT"]
assert d["mode"] == "check-keyring"
assert d["backend"] == backend
assert d["collection"] == collection
if result == "unlocked":
    assert d == {
        "mode": "check-keyring",
        "backend": backend,
        "collection": collection,
        "state": "unlocked",
        "unlocked": True,
        "locked": False,
        "reason": None,
        "bus_exit_code": 0,
    }, d
elif result == "locked":
    assert d == {
        "mode": "check-keyring",
        "backend": backend,
        "collection": collection,
        "state": "locked",
        "unlocked": False,
        "locked": True,
        "reason": None,
        "bus_exit_code": 0,
    }, d
else:
    assert d["state"] == "unavailable"
    assert d["unlocked"] is None and d["locked"] is None
    if result == "unavailable":
        assert d["reason"] == "Unknown object" and d["bus_exit_code"] == 1, d
    elif result == "unexpected":
        assert d["reason"] == "s unexpected" and d["bus_exit_code"] == 0, d
    else:
        assert "busctl returned no output" in d["reason"] and d["bus_exit_code"] == 0, d
PY
        then
          pass "--check-keyring $ck_backend --json ($ck_order) reports $ck_result with clean stderr"
        else
          fail "--check-keyring $ck_backend --json ($ck_order, $ck_result) (status=$ck_status, err=$(cat "$ck_dir/json.err"), out=$ck_output)"
        fi
      done
    done
  done

  # auto resolves the backend from the saved install choices, like --setup-gpg auto, and names it on stderr.
  for ck_saved_de in plasma gnome; do
    ck_backend=gnome
    ck_collection=login
    if [[ "$ck_saved_de" == plasma ]]; then
      ck_backend=kwallet
      ck_collection=kdewallet
    fi
    ck_auto_home="$ck_dir/auto-$ck_saved_de"
    mkdir -p "$ck_auto_home/state/lightxdm"
    printf 'de=%s\nno_packages=0\n' "$ck_saved_de" >"$ck_auto_home/state/lightxdm/install-choices"
    : >"$ck_dir/busctl.log"
    : >"$STUB_LOG"
    set +e
    ck_output="$(env -u SHELLOPTS HOME="$ck_auto_home" XDG_STATE_HOME="$ck_auto_home/state" PATH="$ck_dir/bin:$PATH" \
      LOGIN_FILE="$ck_auto_home/no-pam-login" PAM_KEYRING_STATE="$ck_auto_home/no-pam-keyring" \
      KEYRING_CHECK_LOG="$ck_dir/busctl.log" KEYRING_CHECK_RESULT=locked \
      bash "$REPO_ROOT/install.sh" --check-keyring auto 2>&1)"
    ck_status=$?
    set -e
    ck_args="$(cat "$ck_dir/busctl.log")"
    if [[ $ck_status -eq 1 && "$ck_output" == *"=> --check-keyring auto: using $ck_backend"* &&
      "$ck_output" == *"collection '$ck_collection' is locked."* &&
      "$ck_args" == "--user --auto-start=no call org.freedesktop.secrets /org/freedesktop/secrets/collection/$ck_collection org.freedesktop.DBus.Properties Get ss org.freedesktop.Secret.Collection Locked" &&
      ! -s "$STUB_LOG" ]]; then
      pass "--check-keyring auto resolves $ck_backend from a saved $ck_saved_de choice and names it"
    else
      fail "--check-keyring auto with saved $ck_saved_de (status=$ck_status, output=$ck_output, args=$ck_args, log=$(cat "$STUB_LOG"))"
    fi

    : >"$ck_dir/busctl.log"
    : >"$STUB_LOG"
    set +e
    ck_output="$(env -u SHELLOPTS HOME="$ck_auto_home" XDG_STATE_HOME="$ck_auto_home/state" PATH="$ck_dir/bin:$PATH" \
      LOGIN_FILE="$ck_auto_home/no-pam-login" PAM_KEYRING_STATE="$ck_auto_home/no-pam-keyring" \
      KEYRING_CHECK_LOG="$ck_dir/busctl.log" KEYRING_CHECK_RESULT=unlocked \
      bash "$REPO_ROOT/install.sh" --check-keyring auto --json 2>"$ck_dir/json.err")"
    ck_status=$?
    set -e
    if [[ $ck_status -eq 0 && "$(cat "$ck_dir/json.err")" == "=> --check-keyring auto: using $ck_backend" &&
      ! -s "$STUB_LOG" ]] &&
      CK_BACKEND="$ck_backend" CK_COLLECTION="$ck_collection" python3 - "$ck_output" <<'PY'
import json, os, sys
d = json.loads(sys.argv[1])
assert d["mode"] == "check-keyring", d
assert d["backend"] == os.environ["CK_BACKEND"], d
assert d["collection"] == os.environ["CK_COLLECTION"], d
assert d["state"] == "unlocked" and d["unlocked"] is True, d
PY
    then
      pass "--check-keyring auto --json resolves $ck_backend from a saved $ck_saved_de choice with the note on stderr"
    else
      fail "--check-keyring auto --json with saved $ck_saved_de (status=$ck_status, err=$(cat "$ck_dir/json.err"), out=$ck_output)"
    fi
  done

  # auto resolves the saved keyring=kwallet choice for a custom desktop without PAM record or lines.
  ck_saved_de=custom
  ck_backend=kwallet
  ck_collection=kdewallet
  ck_auto_home="$ck_dir/auto-$ck_saved_de"
  mkdir -p "$ck_auto_home/state/lightxdm"
  printf 'de=%s\nno_packages=0\nkeyring=%s\n' "$ck_saved_de" "$ck_backend" >"$ck_auto_home/state/lightxdm/install-choices"
  : >"$ck_dir/busctl.log"
  : >"$STUB_LOG"
  set +e
  ck_output="$(env -u SHELLOPTS HOME="$ck_auto_home" XDG_STATE_HOME="$ck_auto_home/state" PATH="$ck_dir/bin:$PATH" \
    LOGIN_FILE="$ck_auto_home/no-pam-login" PAM_KEYRING_STATE="$ck_auto_home/no-pam-keyring" \
    KEYRING_CHECK_LOG="$ck_dir/busctl.log" KEYRING_CHECK_RESULT=locked \
    bash "$REPO_ROOT/install.sh" --check-keyring auto 2>&1)"
  ck_status=$?
  set -e
  ck_args="$(cat "$ck_dir/busctl.log")"
  if [[ $ck_status -eq 1 && "$ck_output" == *"=> --check-keyring auto: using $ck_backend"* &&
    "$ck_output" == *"collection '$ck_collection' is locked."* &&
    "$ck_args" == "--user --auto-start=no call org.freedesktop.secrets /org/freedesktop/secrets/collection/$ck_collection org.freedesktop.DBus.Properties Get ss org.freedesktop.Secret.Collection Locked" &&
    ! -s "$STUB_LOG" ]]; then
    pass "--check-keyring auto resolves $ck_backend from a saved $ck_saved_de choice and names it"
  else
    fail "--check-keyring auto with saved $ck_saved_de (status=$ck_status, output=$ck_output, args=$ck_args, log=$(cat "$STUB_LOG"))"
  fi

  : >"$ck_dir/busctl.log"
  : >"$STUB_LOG"
  set +e
  ck_output="$(env -u SHELLOPTS HOME="$ck_auto_home" XDG_STATE_HOME="$ck_auto_home/state" PATH="$ck_dir/bin:$PATH" \
    LOGIN_FILE="$ck_auto_home/no-pam-login" PAM_KEYRING_STATE="$ck_auto_home/no-pam-keyring" \
    KEYRING_CHECK_LOG="$ck_dir/busctl.log" KEYRING_CHECK_RESULT=unlocked \
    bash "$REPO_ROOT/install.sh" --check-keyring auto --json 2>"$ck_dir/json.err")"
  ck_status=$?
  set -e
  if [[ $ck_status -eq 0 && "$(cat "$ck_dir/json.err")" == "=> --check-keyring auto: using $ck_backend" &&
    ! -s "$STUB_LOG" ]] &&
    CK_BACKEND="$ck_backend" CK_COLLECTION="$ck_collection" python3 - "$ck_output" <<'PY'
import json, os, sys
d = json.loads(sys.argv[1])
assert d["mode"] == "check-keyring", d
assert d["backend"] == os.environ["CK_BACKEND"], d
assert d["collection"] == os.environ["CK_COLLECTION"], d
assert d["state"] == "unlocked" and d["unlocked"] is True, d
PY
  then
    pass "--check-keyring auto --json resolves $ck_backend from a saved $ck_saved_de choice with the note on stderr"
  else
    fail "--check-keyring auto --json with saved $ck_saved_de (status=$ck_status, err=$(cat "$ck_dir/json.err"), out=$ck_output)"
  fi
fi

for ck_reject in missing flag-argument empty invalid combined combined-reversed duplicate \
  combined-json combined-json-reversed duplicate-json json-as-arg \
  --list-packages --dry-run --non-interactive --no-packages --keyring --no-keyring --no-polkit-rule --autologin \
  --init-template --wayland --from-session; do
  ck_reject_args=(--check-keyring gnome)
  ck_message='--check-keyring cannot be combined with any other option.'
  case "$ck_reject" in
    missing) ck_reject_args=(--check-keyring); ck_message='Missing argument for --check-keyring' ;;
    flag-argument) ck_reject_args=(--check-keyring --de xfce); ck_message='Missing argument for --check-keyring' ;;
    json-as-arg) ck_reject_args=(--check-keyring --json); ck_message='Missing argument for --check-keyring' ;;
    empty) ck_reject_args=(--check-keyring ''); ck_message='Invalid keyring backend:' ;;
    invalid) ck_reject_args=(--check-keyring kde); ck_message='Invalid keyring backend: kde' ;;
    combined) ck_reject_args+=(--de xfce) ;;
    combined-reversed) ck_reject_args=(--de xfce --check-keyring kwallet) ;;
    combined-json) ck_reject_args+=(--json --de xfce) ;;
    combined-json-reversed) ck_reject_args=(--de xfce --json --check-keyring kwallet) ;;
    duplicate) ck_reject_args+=(--check-keyring kwallet) ;;
    duplicate-json) ck_reject_args+=(--json --json) ;;
    --keyring) ck_reject_args+=(--keyring kwallet) ;;
    --from-session) ck_reject_args+=(--from-session /usr/share/xsessions/custom.desktop) ;;
    *) ck_reject_args+=("$ck_reject") ;;
  esac
  : >"$ck_dir/busctl.log"
  : >"$STUB_LOG"
  set +e
  ck_output="$(env -u SHELLOPTS HOME="$ck_dir/home" PATH="$ck_dir/bin:$PATH" \
    KEYRING_CHECK_LOG="$ck_dir/busctl.log" KEYRING_CHECK_RESULT=unlocked \
    bash "$REPO_ROOT/install.sh" "${ck_reject_args[@]}" 2>&1)"
  ck_status=$?
  set -e
  if [[ $ck_status -eq 1 && "$ck_output" == *"$ck_message"* && ! -s "$ck_dir/busctl.log" && ! -s "$STUB_LOG" ]]; then
    pass "--check-keyring rejects $ck_reject before busctl or sudo"
  else
    fail "--check-keyring rejection $ck_reject (status=$ck_status, output=$ck_output)"
  fi
done

# --help wins wherever it appears, as with every other option, and runs no check.
for ck_help_order in "--check-keyring gnome --help" "--help --check-keyring gnome"; do
  read -r -a ck_help_args <<<"$ck_help_order"
  : >"$ck_dir/busctl.log"
  set +e
  ck_output="$(env -u SHELLOPTS HOME="$ck_dir/home" PATH="$ck_dir/bin:$PATH" \
    KEYRING_CHECK_LOG="$ck_dir/busctl.log" KEYRING_CHECK_RESULT=unlocked \
    bash "$REPO_ROOT/install.sh" "${ck_help_args[@]}" 2>&1)"
  ck_status=$?
  set -e
  if [[ $ck_status -eq 0 && "$ck_output" == *"--check-keyring <gnome|kwallet|auto> [--json]"* && "$ck_output" == *"--check-keyring <gnome|kwallet|auto> report"* && ! -s "$ck_dir/busctl.log" ]]; then
    pass "--help with --check-keyring ($ck_help_order) prints usage without running the check"
  else
    fail "--help with --check-keyring ($ck_help_order) (status=$ck_status, output=$ck_output)"
  fi
done

if [[ $EUID -ne 0 && $can_unshare -eq 0 ]]; then
  skip "--check-keyring refuses root (unshare -r unavailable)"
else
  : >"$ck_dir/busctl.log"
  : >"$STUB_LOG"
  set +e
  ck_output="$(env -u SHELLOPTS HOME="$ck_dir/home" PATH="$ck_dir/bin:$PATH" \
    KEYRING_CHECK_LOG="$ck_dir/busctl.log" KEYRING_CHECK_RESULT=unlocked \
    "${ck_root_runner[@]}" bash "$REPO_ROOT/install.sh" --check-keyring gnome 2>&1)"
  ck_status=$?
  set -e
  if [[ $ck_status -eq 1 && "$ck_output" == *'Do not run --check-keyring as root'* &&
    ! -s "$ck_dir/busctl.log" && ! -s "$STUB_LOG" ]]; then
    pass "--check-keyring refuses root before busctl or sudo"
  else
    fail "--check-keyring root refusal (status=$ck_status, output=$ck_output)"
  fi
fi

for dr_de in xfce plasma gnome custom-x11 custom-wayland custom-gnome custom-kwallet-x11 custom-kwallet-wayland; do
  dr_case="$dr_dir/$dr_de"
  dr_preview_home="$dr_case/preview-home"
  dr_real_home="$dr_case/real-home"
  dr_flags=()
  dr_template=".xinitrc-$dr_de"
  case "$dr_de" in
    plasma | gnome) dr_template=".wayland-session-$dr_de" ;;
    custom-x11) dr_flags=(--no-packages) ;;
    custom-wayland) dr_flags=(--no-packages); dr_template=".wayland-session-$dr_de" ;;
    custom-gnome) dr_flags=(--no-packages --keyring gnome) ;;
    custom-kwallet-x11) dr_flags=(--no-packages --keyring kwallet) ;;
    custom-kwallet-wayland) dr_flags=(--no-packages --keyring kwallet); dr_template=".wayland-session-$dr_de" ;;
  esac
  for dr_home in "$dr_preview_home" "$dr_real_home"; do
    mkdir -p "$dr_home/.config/lightxdm"
    printf 'keep this file\n' >"$dr_home/keep"
    case "$dr_de" in
      custom-*) printf '#!/bin/bash\nexec i3\n' >"$dr_home/.config/lightxdm/$dr_template" ;;
      *) cp "$REPO_ROOT/dotfiles/$dr_template" "$dr_home/.config/lightxdm/$dr_template" ;;
    esac
  done
  mkdir -p "$dr_case/preview-system" "$dr_case/real-system"
  for dr_system in "$dr_case/preview-system" "$dr_case/real-system"; do
    printf '#%%PAM-1.0\nauth include system-local-login\nsession include system-local-login\n' >"$dr_system/login"
    printf 'previous.service\n' >"$dr_system/dm-state"
  done
  cp -a "$dr_preview_home" "$dr_case/home-before"
  cp -a "$dr_case/preview-system" "$dr_case/system-before"
  dr_home_tree="$(find "$dr_preview_home" -printf '%P %y %m %l\n' | sort)"
  find "$dr_real_home" -type f -printf '%P\n' | sort >"$dr_case/files-before"

  : >"$STUB_LOG"
  set +e
  dr_out="$(env -u SHELLOPTS -u SUDO_USER HOME="$dr_preview_home" USER=testuser \
    PATH="$dr_bin:$PATH" LOGIN_FILE="$dr_case/preview-system/login" \
    DM_STATE_FILE="$dr_case/preview-system/dm-state" \
    GNOME_SESSION_TYPE_DEST="$dr_case/preview-system/gnome-session-type.conf" \
    DISPLAY_MANAGER_LINK="$dr_case/preview-system/display-manager.service" \
    AUTOLOGIN_DROPIN_DIR="$dr_case/preview-system/getty.d" OVERRIDE_DIR="$dr_case/preview-system/getty.d" \
    bash "$REPO_ROOT/install.sh" --dry-run --de "$dr_de" "${dr_flags[@]}" 2>"$dr_case/preview.err")"
  dr_status=$?
  set -e
  if [[ $dr_status -eq 0 && ! -s "$dr_case/preview.err" &&
    "$dr_home_tree" == "$(find "$dr_preview_home" -printf '%P %y %m %l\n' | sort)" ]] &&
    diff -r "$dr_case/home-before" "$dr_preview_home" >/dev/null &&
    diff -r "$dr_case/system-before" "$dr_case/preview-system" >/dev/null &&
    ! grep -Eq '^(sudo |pacman -([^QTS]|S[^p])|systemctl (disable|enable|daemon-reload))' "$STUB_LOG"; then
    pass "--dry-run --de $dr_de leaves HOME, PAM and display-manager state untouched without sudo"
  else
    fail "--dry-run --de $dr_de changed inputs or failed (status=$dr_status, out=$dr_out, err=$(cat "$dr_case/preview.err"), log=$(cat "$STUB_LOG"))"
  fi

  # Use the real configuration helpers with command stubs and a separate home/system.
  # shellcheck disable=SC2016  # source and override check_root inside the isolated child
  if env -u SHELLOPTS -u SUDO_USER HOME="$dr_real_home" USER=testuser \
    PATH="$dr_bin:$STUB_BIN:$PATH" LOGIN_FILE="$dr_case/real-system/login" \
    DM_STATE_FILE="$dr_case/real-system/dm-state" \
    GNOME_SESSION_TYPE_DEST="$dr_case/real-system/gnome-session-type.conf" \
    DISPLAY_MANAGER_LINK="$dr_case/real-system/display-manager.service" \
    AUTOLOGIN_DROPIN_DIR="$dr_case/real-system/getty.d" OVERRIDE_DIR="$dr_case/real-system/getty.d" \
    bash -c 'source "$1/install.sh"; shift; check_root() { :; }; main "$@"' \
    _ "$REPO_ROOT" --de "$dr_de" "${dr_flags[@]}" >"$dr_case/install.out" 2>&1; then
    dr_destinations=()
    while IFS= read -r dr_line; do
      case "$dr_line" in
        "Dotfile: $dr_preview_home/"*) dr_destinations+=("${dr_line#"Dotfile: $dr_preview_home/"}") ;;
        "Install choices: $dr_preview_home/"*) dr_destinations+=("${dr_line#"Install choices: $dr_preview_home/"}") ;;
        "Dotfile record: $dr_preview_home/"*) dr_destinations+=("${dr_line#"Dotfile record: $dr_preview_home/"}") ;;
      esac
    done <<<"$dr_out"
    printf '%s\n' "${dr_destinations[@]}" | sort >"$dr_case/preview-files"
    # Preservation markers accompany the dotfiles; they are not dotfile destinations.
    find "$dr_real_home" -type f ! -name '*.lightxdm.absent' -printf '%P\n' | sort >"$dr_case/files-after"
    comm -13 "$dr_case/files-before" "$dr_case/files-after" >"$dr_case/created-files"
    dr_packages="$(sed -n 's/^Packages: //p' <<<"$dr_out")"
    if cmp -s "$dr_case/preview-files" "$dr_case/created-files" &&
      [[ "$dr_out" == *"Desktop: $dr_de"* && "$dr_out" == *"Template: $dr_preview_home/.config/lightxdm/$dr_template"* &&
      "$dr_out" == *'TTY1 autologin: unchanged'* ]] &&
      { [[ ${#dr_flags[@]} -gt 0 && "$dr_out" == *'Packages: skipped (--no-packages)'* ]] ||
        [[ "$dr_packages" == "all $(list_packages "$dr_de" | wc -l) are installed already" ]]; }; then
      pass "--dry-run --de $dr_de lists exactly the real install's dotfile destinations and counts its packages"
    else
      fail "--dry-run destinations/packages differ from the real $dr_de install (preview=$dr_out, created=$(cat "$dr_case/created-files"))"
    fi
    dr_units="$(sed -n 's/^Display manager: //p' <<<"$dr_out")"
    if [[ "$dr_units" == $'sddm.service\nlxdm.service' &&
      "$(cat "$dr_case/real-system/dm-state")" == $'previous.service\nsddm.service\nlxdm.service' ]] &&
      grep -Fxq -- "$(sed -n '/^auth.*default=ignore/p' <<<"$dr_out")" "$dr_case/real-system/login" &&
      grep -Fxq -- "$(sed -n '/^session.*optional.*pam_\(kwallet5\|gnome_keyring\)/p' <<<"$dr_out")" "$dr_case/real-system/login"; then
      pass "--dry-run --de $dr_de agrees with real PAM additions and enabled display managers"
    else
      fail "--dry-run --de $dr_de PAM/display-manager preview (out=$dr_out)"
    fi
    case "$dr_de" in
      custom-*)
        dr_expected_auth="$PAM_GNOME_KEYRING_AUTH"
        dr_expected_session="$PAM_GNOME_KEYRING_SESSION"
        dr_other_module=pam_kwallet5.so
        if [[ "$dr_de" == custom-kwallet-* ]]; then
          dr_expected_auth="$PAM_KWALLET_AUTH"
          dr_expected_session="$PAM_KWALLET_SESSION"
          dr_other_module=pam_gnome_keyring.so
        fi
        if grep -Fxq -- "$dr_expected_auth" <<<"$dr_out" &&
          grep -Fxq -- "$dr_expected_session" <<<"$dr_out" &&
          grep -Fxq -- "$dr_expected_auth" "$dr_case/real-system/login" &&
          grep -Fxq -- "$dr_expected_session" "$dr_case/real-system/login" &&
          ! grep -Fq -- "$dr_other_module" <<<"$dr_out" &&
          ! grep -Fq -- "$dr_other_module" "$dr_case/real-system/login"; then
          pass "$dr_de preview and installation use the expected keyring backend"
        else
          fail "$dr_de keyring backend (preview=$dr_out, login=$(cat "$dr_case/real-system/login"))"
        fi
        ;;
    esac
    if [[ "$dr_de" == gnome ]] &&
      ! grep -Fxq 'session    [success=1 default=ignore] pam_succeed_if.so quiet user != testuser' <<<"$dr_out"; then
      fail "GNOME dry-run omits the resolved session-type block"
    fi
  else
    fail "real stubbed install for dry-run comparison ($dr_de): $(cat "$dr_case/install.out")"
  fi
done

# --dry-run of a keyring install warns when an active TTY1 autologin drop-in is present (lightXDM or foreign)
dr_auto_case="$dr_dir/autologin_dropin_warn"
dr_auto_home="$dr_auto_case/home"
dr_auto_sys="$dr_auto_case/system"
dr_auto_dropin_dir="$dr_auto_sys/getty.d"
mkdir -p "$dr_auto_home/.config/lightxdm" "$dr_auto_dropin_dir"
cp "$REPO_ROOT/dotfiles/.xinitrc-xfce" "$dr_auto_home/.config/lightxdm/.xinitrc-xfce"
printf '#%%PAM-1.0\nauth include system-local-login\nsession include system-local-login\n' >"$dr_auto_sys/login"
printf 'previous.service\n' >"$dr_auto_sys/dm-state"

run_dr_auto_preview() {
  env -u SHELLOPTS -u SUDO_USER HOME="$dr_auto_home" USER=testuser \
    PATH="$dr_bin:$PATH" LOGIN_FILE="$dr_auto_sys/login" \
    PAM_KEYRING_STATE="$dr_auto_sys/pam-keyring" \
    PAM_LOGIN_BASE_STATE="$dr_auto_sys/pam-login-base" \
    DM_STATE_FILE="$dr_auto_sys/dm-state" \
    GNOME_SESSION_TYPE_DEST="$dr_auto_sys/gnome-session-type.conf" \
    DISPLAY_MANAGER_LINK="$dr_auto_sys/display-manager.service" \
    AUTOLOGIN_DROPIN_DIR="$dr_auto_dropin_dir" OVERRIDE_DIR="$dr_auto_dropin_dir" \
    bash "$REPO_ROOT/install.sh" --dry-run "$@" 2>&1
}

set +e
dr_auto_none_out="$(run_dr_auto_preview --de xfce)"
dr_auto_none_rc=$?

printf "[Service]\nExecStart=\nExecStart=-/usr/bin/agetty --autologin testuser --noclear %%I \$TERM\n" >"$dr_auto_dropin_dir/lightxdm-autologin.conf"
dr_auto_lxdm_out="$(run_dr_auto_preview --de xfce)"
dr_auto_lxdm_rc=$?
dr_auto_nokeyring_out="$(run_dr_auto_preview --de xfce --no-keyring)"
dr_auto_nokeyring_rc=$?

rm -f "$dr_auto_dropin_dir/lightxdm-autologin.conf"
printf "[Service]\nExecStart=\nExecStart=-/sbin/agetty --noclear --autologin testuser %%I \$TERM\n" >"$dr_auto_dropin_dir/autologin.conf"
dr_auto_foreign_out="$(run_dr_auto_preview --de xfce)"
dr_auto_foreign_rc=$?
dr_auto_pam_only_out="$(run_dr_auto_preview --pam-only --de xfce)"
dr_auto_pam_only_rc=$?
set -e

if [[ $dr_auto_none_rc -eq 0 && "$dr_auto_none_out" != *"autologin logs in without a password"* &&
  $dr_auto_lxdm_rc -eq 0 &&
  "$dr_auto_lxdm_out" == *"$dr_auto_dropin_dir/lightxdm-autologin.conf"* &&
  "$dr_auto_lxdm_out" == *"$CMD_AUTOLOGIN --disable"* &&
  $dr_auto_nokeyring_rc -eq 0 &&
  "$dr_auto_nokeyring_out" != *"autologin logs in without a password"* &&
  $dr_auto_foreign_rc -eq 0 &&
  "$dr_auto_foreign_out" == *"$dr_auto_dropin_dir/autologin.conf"* &&
  "$dr_auto_foreign_out" == *"sudo rm $dr_auto_dropin_dir/autologin.conf && sudo systemctl daemon-reload"* &&
  $dr_auto_pam_only_rc -eq 0 &&
  "$dr_auto_pam_only_out" == *"$dr_auto_dropin_dir/autologin.conf"* &&
  "$dr_auto_pam_only_out" == *"sudo rm $dr_auto_dropin_dir/autologin.conf && sudo systemctl daemon-reload"* ]]; then
  pass "--dry-run keyring preview names active lightXDM or foreign autologin drop-in and how to disable it"
else
  fail "--dry-run autologin drop-in warning (none=$dr_auto_none_rc:$dr_auto_none_out | lxdm=$dr_auto_lxdm_rc:$dr_auto_lxdm_out | nokeyring=$dr_auto_nokeyring_rc:$dr_auto_nokeyring_out | foreign=$dr_auto_foreign_rc:$dr_auto_foreign_out | pam_only=$dr_auto_pam_only_rc:$dr_auto_pam_only_out)"
fi


# Preview the exact GNOME rules a KWallet install removes, including the legacy auth rule.
for dr_remove_de in plasma custom-kwallet; do
  dr_remove_dir="$dr_dir/removals-$dr_remove_de"
  mkdir -p "$dr_remove_dir/home/.config/lightxdm" "$dr_remove_dir/system"
  dr_remove_flags=()
  if [[ "$dr_remove_de" == plasma ]]; then
    cp "$REPO_ROOT/dotfiles/.wayland-session-plasma" "$dr_remove_dir/home/.config/lightxdm/"
  else
    printf '#!/bin/bash\nexec i3\n' >"$dr_remove_dir/home/.config/lightxdm/.xinitrc-$dr_remove_de"
    dr_remove_flags=(--no-packages --keyring kwallet)
  fi
  write_stock_login "$dr_remove_dir/system/login.lightxdm.bak"
  {
    cat "$dr_remove_dir/system/login.lightxdm.bak"
    printf '%s\n' "$PAM_GNOME_KEYRING_AUTH" "$PAM_GNOME_KEYRING_SESSION" \
      'auth       optional   pam_gnome_keyring.so auto_start'
  } >"$dr_remove_dir/system/login"
  cp "$dr_remove_dir/system/login" "$dr_remove_dir/login-before"
  : >"$STUB_LOG"
  dr_remove_out="$(env -u SHELLOPTS -u SUDO_USER HOME="$dr_remove_dir/home" USER=testuser \
    PATH="$dr_bin:$STUB_BIN:$PATH" LOGIN_FILE="$dr_remove_dir/system/login" \
    DM_STATE_FILE="$dr_remove_dir/system/dm-state" AUTOLOGIN_DROPIN_DIR="$dr_remove_dir/system/getty.d" \
    DISPLAY_MANAGER_LINK="$dr_remove_dir/system/display-manager.service" \
    bash "$REPO_ROOT/install.sh" --dry-run --de "$dr_remove_de" "${dr_remove_flags[@]}")"
  # shellcheck disable=SC2016  # expand inside the child shell
  if cmp -s "$dr_remove_dir/login-before" "$dr_remove_dir/system/login" &&
    ! grep -q '^sudo ' "$STUB_LOG" &&
    env -u SHELLOPTS -u SUDO_USER HOME="$dr_remove_dir/home" USER=testuser \
      PATH="$dr_bin:$STUB_BIN:$PATH" LOGIN_FILE="$dr_remove_dir/system/login" \
      DM_STATE_FILE="$dr_remove_dir/system/dm-state" AUTOLOGIN_DROPIN_DIR="$dr_remove_dir/system/getty.d" \
      DISPLAY_MANAGER_LINK="$dr_remove_dir/system/display-manager.service" \
      bash -c 'source "$1/install.sh"; shift; check_root() { :; }; main "$@"' \
      _ "$REPO_ROOT" --de "$dr_remove_de" "${dr_remove_flags[@]}" >"$dr_remove_dir/install.out" 2>&1; then
    sed -n 's/^  remove: //p' <<<"$dr_remove_out" | sort >"$dr_remove_dir/preview-removals"
    comm -23 <(sort "$dr_remove_dir/login-before") <(sort "$dr_remove_dir/system/login") >"$dr_remove_dir/actual-removals"
    if [[ $(wc -l <"$dr_remove_dir/actual-removals") -eq 3 ]] &&
      cmp -s "$dr_remove_dir/preview-removals" "$dr_remove_dir/actual-removals" &&
      grep -Fxq -- "$PAM_KWALLET_AUTH" <<<"$dr_remove_out" &&
      grep -Fxq -- "$PAM_KWALLET_SESSION" <<<"$dr_remove_out" &&
      grep -Fxq -- "$PAM_KWALLET_AUTH" "$dr_remove_dir/system/login" &&
      grep -Fxq -- "$PAM_KWALLET_SESSION" "$dr_remove_dir/system/login" &&
      ! grep -q pam_gnome_keyring "$dr_remove_dir/system/login"; then
      pass "$dr_remove_de dry-run lists the GNOME keyring rules removed by the KWallet installation"
    else
      fail "$dr_remove_de dry-run PAM removals or KWallet setup differ from installation (preview=$dr_remove_out)"
    fi
  else
    fail "$dr_remove_de PAM removal preview changed the login file or installation failed"
  fi
done


# A legacy backup must produce the same removal preview without being adopted yet.
dr_legacy_dir="$dr_dir/legacy-removals"
mkdir -p "$dr_legacy_dir/home/.config/lightxdm" "$dr_legacy_dir/system"
write_stock_login "$dr_legacy_dir/system/login.lightxde.bak.1751000000"
{
  cat "$dr_legacy_dir/system/login.lightxde.bak.1751000000"
  printf '%s\n' "$PAM_KWALLET_AUTH" "$PAM_KWALLET_SESSION"
} >"$dr_legacy_dir/system/login"
cp "$dr_legacy_dir/system/login" "$dr_legacy_dir/login-before"
: >"$STUB_LOG"
dr_legacy_out="$(env -u SHELLOPTS -u SUDO_USER HOME="$dr_legacy_dir/home" USER=testuser \
  PATH="$dr_bin:$STUB_BIN:$PATH" LOGIN_FILE="$dr_legacy_dir/system/login" \
  DM_STATE_FILE="$dr_legacy_dir/system/dm-state" AUTOLOGIN_DROPIN_DIR="$dr_legacy_dir/system/getty.d" \
  DISPLAY_MANAGER_LINK="$dr_legacy_dir/system/display-manager.service" \
  bash "$REPO_ROOT/install.sh" --dry-run --de xfce)"
# shellcheck disable=SC2016  # expand inside the child shell
if cmp -s "$dr_legacy_dir/login-before" "$dr_legacy_dir/system/login" &&
  [[ -f "$dr_legacy_dir/system/login.lightxde.bak.1751000000" && ! -e "$dr_legacy_dir/system/login.lightxdm.bak" ]] &&
  ! grep -q '^sudo ' "$STUB_LOG" &&
  env -u SHELLOPTS -u SUDO_USER HOME="$dr_legacy_dir/home" USER=testuser \
    PATH="$dr_bin:$STUB_BIN:$PATH" LOGIN_FILE="$dr_legacy_dir/system/login" \
    DM_STATE_FILE="$dr_legacy_dir/system/dm-state" AUTOLOGIN_DROPIN_DIR="$dr_legacy_dir/system/getty.d" \
    DISPLAY_MANAGER_LINK="$dr_legacy_dir/system/display-manager.service" \
    bash -c 'source "$1/install.sh"; shift; check_root() { :; }; main "$@"' \
    _ "$REPO_ROOT" --de xfce >"$dr_legacy_dir/install.out" 2>&1; then
  sed -n 's/^  remove: //p' <<<"$dr_legacy_out" | sort >"$dr_legacy_dir/preview-removals"
  comm -23 <(sort "$dr_legacy_dir/login-before") <(sort "$dr_legacy_dir/system/login") >"$dr_legacy_dir/actual-removals"
  if [[ $(wc -l <"$dr_legacy_dir/actual-removals") -eq 2 ]] &&
    cmp -s "$dr_legacy_dir/preview-removals" "$dr_legacy_dir/actual-removals" &&
    [[ -f "$dr_legacy_dir/system/login.lightxdm.bak" && ! -e "$dr_legacy_dir/system/login.lightxde.bak.1751000000" ]]; then
    pass "Xfce dry-run lists KWallet rules removed using a legacy backup"
  else
    fail "Xfce legacy backup PAM removals differ from installation (preview=$dr_legacy_out)"
  fi
else
  fail "Xfce legacy backup preview changed files or used sudo, or installation failed"
fi

: >"$STUB_LOG"
set +e
dr_conflict_out="$(run_main_with_stubs "$dr_bin" --dry-run --init-template --de xfce 2>&1)"
dr_conflict_status=$?
set -e
if [[ $dr_conflict_status -eq 1 && "$dr_conflict_out" == *'--init-template takes only'* && ! -s "$STUB_LOG" ]]; then
  pass "--dry-run refuses template creation before checks or writes"
else
  fail "--dry-run argument validation ($dr_conflict_status:$dr_conflict_out)"
fi

# Without --de a preview takes the one desktop detected. It never asks: with none or two it names the ids and ends with 1.
dr_detect_report=""
for dr_detect_row in 'i3|0|Desktop: i3' 'unknown|1|--de <id> (plasma, gnome, budgie, xfce, lxqt, lxde, mate, cinnamon, i3)' \
  $'plasma\ni3|1|--de <id> (detected: plasma i3)'; do
  dr_detect_want="${dr_detect_row##*|}" dr_detect_rc="${dr_detect_row%|*}"
  dr_detected="${dr_detect_rc%|*}" dr_detect_rc="${dr_detect_rc##*|}"
  : >"$STUB_LOG"
  set +e
  dr_detect_out="$(STUB_DETECTED_DE="$dr_detected" STUB_REAL_PROMPT=1 run_main_with_stubs "$dr_bin" --dry-run <<<1 2>&1)"
  dr_detect_status=$?
  set -e
  if [[ $dr_detect_status -ne $dr_detect_rc || "$dr_detect_out" != *"$dr_detect_want"* || "$dr_detect_out" == *"Please select"* ]] ||
    grep -q '^sudo' "$STUB_LOG"; then
    dr_detect_report+=" [${dr_detected//$'\n'/+}: status=$dr_detect_status, log=$(<"$STUB_LOG"), output=$dr_detect_out]"
  fi
done
if [[ -z "$dr_detect_report" ]]; then
  pass "--dry-run without --de previews the one detected desktop and names the ids for none or two, without a question"
else
  fail "--dry-run without --de:$dr_detect_report"
fi

# The preview counts the installed packages and names what the live run would pass to pacman -S.
dr_pkg_report=""
dr_pkg_total="$(list_packages i3 | wc -l)"
dr_pkg_full="$(list_packages i3 | paste -sd ' ')"
for dr_pkg_row in "|i3=|all $dr_pkg_total are installed already" \
  "xterm dex||$((dr_pkg_total - 2)) of $dr_pkg_total are installed already; would install: xterm dex" \
  "i3 dex|i3=|$((dr_pkg_total - 1)) of $dr_pkg_total are installed already; would install: dex" \
  "i3 i3lock dex|i3=i3-wm,i3lock|$((dr_pkg_total - 2)) of $dr_pkg_total are installed already; would install: i3lock dex" \
  "i3|i3=|all $dr_pkg_total are installed already" \
  "broken||pacman cannot tell which are installed; would install the missing ones of these $dr_pkg_total: $dr_pkg_full"; do
  IFS='|' read -r dr_pkg_missing dr_pkg_group dr_pkg_want <<<"$dr_pkg_row"
  dr_pkg_broken=""
  [[ "$dr_pkg_missing" != broken ]] || dr_pkg_broken=xterm
  dr_pkg_out="$(STUB_PACMAN_MISSING="$dr_pkg_missing" STUB_PACMAN_GROUP_MEMBERS="$dr_pkg_group" \
    STUB_PACMAN_T_FAIL_ON="$dr_pkg_broken" preview_packages i3 2>&1)" || dr_pkg_out+=" (status $?)"
  : >"$STUB_LOG"
  STUB_PACMAN_MISSING="$dr_pkg_missing" STUB_PACMAN_GROUP_MEMBERS="$dr_pkg_group" STUB_PACMAN_T_FAIL_ON="$dr_pkg_broken" \
    install_packages i3 >/dev/null 2>&1 || true
  dr_pkg_live="$(sed -n 's/^pacman -S --needed --noconfirm //p' "$STUB_LOG")"
  if [[ "$dr_pkg_out" != "Packages: $dr_pkg_want" ||
    ( "$dr_pkg_out" == *": all "* && -n "$dr_pkg_live" ) || ( "$dr_pkg_out" != *": all "* && "$dr_pkg_out" != *": $dr_pkg_live" ) ]]; then
    dr_pkg_report+=" [$dr_pkg_missing/$dr_pkg_group: preview=$dr_pkg_out, live=$dr_pkg_live]"
  fi
done
mkdir -p "$TMP_DIR/no_programs"
dr_pkg_out="$(PATH="$TMP_DIR/no_programs" preview_packages i3 2>&1)" || dr_pkg_out+=" (status $?)"
[[ "$dr_pkg_out" == "Packages: pacman cannot tell "*" these $dr_pkg_total: $dr_pkg_full" ]] || dr_pkg_report+=" [no pacman: $dr_pkg_out]"
if [[ -z "$dr_pkg_report" && "$(STUB_PACMAN_MISSING=dex list_packages i3)" == "$(tr ' ' '\n' <<<"$dr_pkg_full")" ]]; then
  pass "the preview counts the installed packages and names the ones the install adds, with groups, with pacman failing and without pacman"
else
  fail "package preview:$dr_pkg_report"
fi

: >"$STUB_LOG"
set +e
dr_skip_out="$(env HOME="$dr_preview_home" USER=otheruser STUB_ID_USER=testuser PATH="$dr_bin:$tty1_bin:$PATH" \
  LOGIN_FILE="$dr_case/preview-system/login" DM_STATE_FILE="$dr_case/preview-system/dm-state" \
  DISPLAY_MANAGER_LINK="$dr_case/preview-system/display-manager.service" \
  GNOME_SESSION_TYPE_DEST="$dr_case/preview-system/gnome-session-type.conf" \
  bash "$REPO_ROOT/install.sh" --dry-run --de gnome --no-packages --no-keyring --autologin 2>&1)"
dr_skip_status=$?
set -e
if [[ $dr_skip_status -eq 0 && "$dr_skip_out" == *'Packages: skipped (--no-packages)'* &&
  "$dr_skip_out" == *'PAM keyring: skipped (--no-keyring)'* &&
  "$dr_skip_out" == *'pam_succeed_if.so quiet user != testuser'$'\n'* &&
  "$dr_skip_out" == *'pam_env.so readenv=0 user_readenv=0'* &&
  "$dr_skip_out" == *'TTY1 autologin: enable for testuser'* &&
  "$dr_skip_out" != *pam_gnome_keyring.so* ]] &&
  ! grep -Eq '^(sudo |pacman -[^Q]|systemctl (disable|enable|daemon-reload))' "$STUB_LOG" &&
  diff -r "$dr_case/home-before" "$dr_preview_home" >/dev/null &&
  diff -r "$dr_case/system-before" "$dr_case/preview-system" >/dev/null; then
  pass "GNOME dry-run respects skip flags and autologin while retaining its session-type block"
else
  fail "GNOME dry-run skip/autologin flags (status=$dr_skip_status, output=$dr_skip_out)"
fi

if [[ $EUID -ne 0 ]]; then
  chmod 000 "$dr_case/preview-system/login" "$dr_case/preview-system/dm-state"
  : >"$STUB_LOG"
  set +e
  dr_private_out="$(env HOME="$dr_preview_home" USER=testuser PATH="$dr_bin:$PATH" \
    LOGIN_FILE="$dr_case/preview-system/login" DM_STATE_FILE="$dr_case/preview-system/dm-state" \
    DISPLAY_MANAGER_LINK="$dr_case/preview-system/display-manager.service" \
    GNOME_SESSION_TYPE_DEST="$dr_case/preview-system/gnome-session-type.conf" \
    bash "$REPO_ROOT/install.sh" --dry-run --de xfce 2>&1)"
  dr_private_status=$?
  set -e
  chmod 644 "$dr_case/preview-system/login" "$dr_case/preview-system/dm-state"
  if [[ $dr_private_status -eq 0 && "$dr_private_out" == *'unknown (needs root)'* &&
    "$dr_private_out" == *'existing records: unknown (needs root)'* &&
    "$dr_private_out" != *pam_gnome_keyring.so* ]] &&
    ! grep -Eq '^(sudo |pacman -[^QT]|systemctl (disable|enable|daemon-reload))' "$STUB_LOG" &&
    diff -r "$dr_case/system-before" "$dr_case/preview-system" >/dev/null; then
    pass "--dry-run reports unreadable PAM and display-manager records as unknown without sudo"
  else
    fail "--dry-run with unreadable inputs (status=$dr_private_status, output=$dr_private_out)"
  fi

  mkdir -p "$dr_case/dm_priv"
  printf 'lightdm.service\n' >"$dr_case/dm_priv/dm-state"
  chmod 000 "$dr_case/dm_priv"
  : >"$STUB_LOG"
  set +e
  dr_dir_private_out="$(env HOME="$dr_preview_home" USER=testuser PATH="$dr_bin:$PATH" \
    LOGIN_FILE="$dr_case/preview-system/login" DM_STATE_FILE="$dr_case/dm_priv/dm-state" \
    DISPLAY_MANAGER_LINK="$dr_case/preview-system/display-manager.service" \
    GNOME_SESSION_TYPE_DEST="$dr_case/preview-system/gnome-session-type.conf" \
    bash "$REPO_ROOT/install.sh" --dry-run --de xfce 2>&1)"
  dr_dir_private_status=$?
  set -e
  chmod 755 "$dr_case/dm_priv"
  rm -rf "$dr_case/dm_priv"
  if [[ $dr_dir_private_status -eq 0 && "$dr_dir_private_out" == *'existing records: unknown (needs root)'* ]] &&
    ! grep -Eq '^(sudo |pacman -[^QT]|systemctl (disable|enable|daemon-reload))' "$STUB_LOG" &&
    diff -r "$dr_case/system-before" "$dr_case/preview-system" >/dev/null; then
    pass "--dry-run reports display-manager records in unsearchable parent dir as unknown without sudo"
  else
    fail "--dry-run with unsearchable DM_STATE_FILE dir (status=$dr_dir_private_status, output=$dr_dir_private_out)"
  fi
fi

# Case 74: multi-desktop detection lists all matches and offers Wayland and X11 desktops together
multi_detect_bin="$TMP_DIR/pacman_multi_detect"
mkdir -p "$multi_detect_bin"
cat >"$multi_detect_bin/pacman" <<'EOF'
#!/usr/bin/env bash
if [[ "${1:-}" == "-T" ]]; then
  # Like pacman, name each package that is not there.
  rc=0
  for name in "${@:3}"; do
    [[ "$name" == @(xfce4-session|i3-wm) ]] || { echo "$name"; rc=127; }
  done
  exit $rc
fi
exit 1
EOF
chmod +x "$multi_detect_bin/pacman"

multi_detect_out="$TMP_DIR/multi_detect_out"
set +e
(
  set -e
  export PATH="$multi_detect_bin:$PATH"
  detect_de
) >"$multi_detect_out"
status=$?
set -e
output="$(cat "$multi_detect_out")"
if [[ $status -eq 0 && "$output" == $'xfce\ni3' &&
  "$(sha256sum < "$multi_detect_out")" == "$(printf 'xfce\ni3\n' | sha256sum)" ]]; then
  pass "detect_de lists two installed desktops one per line"
else
  fail "detect_de two desktops (status=$status, output=$output)"
fi

unset PS3
multi_prompt_out="$TMP_DIR/multi_prompt_out"
multi_prompt_err="$TMP_DIR/multi_prompt_err"
set +e
prompt_detected_de_selection xfce i3 <<<$'99\n2\n' >"$multi_prompt_out" 2>"$multi_prompt_err"
status=$?
set -e
output="$(cat "$multi_prompt_out")"
err_output="$(cat "$multi_prompt_err")"
if [[ $status -eq 0 && "$output" == "i3" && -z "${PS3+x}" &&
  "$(sha256sum < "$multi_prompt_out")" == "$(printf 'i3\n' | sha256sum)" &&
  "$err_output" == *"1) xfce (detected built-in desktop)"* && "$err_output" == *"2) i3 (detected built-in desktop)"* &&
  "$err_output" == *"3) Choose another built-in desktop"* && "$err_output" == *"4) Quit"* &&
  "$err_output" != *"lxqt"* && "$err_output" == *"Invalid option 99"* ]]; then
  pass "prompt_detected_de_selection offers the detected desktops, the way to the others and Quit, and maps choice without leaking PS3"
else
  fail "prompt_detected_de_selection xfce i3 (status=$status, out=$output, err=$err_output, PS3=${PS3-<unset>})"
fi

: >"$STUB_LOG"
set +e
output="$(STUB_DETECTED_DE=$'gnome\nxfce' STUB_REAL_PROMPT=1 run_main_with_stubs "$sudo_pw_dir" <<<"2" 2>&1)"
status=$?
set -e
log_content="$(cat "$STUB_LOG")"
expected_px_log=$'detect_de\nsudo -v\ninstall_packages xfce\ncopy_dotfiles xfce\nconfigure_pam xfce\ndisable_display_managers'
if [[ $status -eq 0 && "$log_content" == "$expected_px_log" &&
  "$output" == *"1) gnome ("* && "$output" == *"2) xfce ("* && "$output" == *"4) Quit"* &&
  "$output" != *"Wayland-only"* &&
  "$output" == *"lightXDM install complete!"* && "$output" == *"- xfce "* ]]; then
  pass "main offers GNOME and XFCE and configures the selected XFCE"
else
  fail "main gnome+xfce (status=$status, log=$log_content, output=$output)"
fi

: >"$STUB_LOG"
set +e
output="$(STUB_DETECTED_DE=$'gnome\nbudgie\nlxqt' STUB_REAL_PROMPT=1 run_main_with_stubs "$sudo_pw_dir" <<<"3" 2>&1)"
status=$?
set -e
log_content="$(cat "$STUB_LOG")"
wayland_line_count="$(grep -Fc 'Wayland-only' <<<"$output" || true)"
expected_pgl_log=$'detect_de\nsudo -v\ninstall_packages lxqt\ncopy_dotfiles lxqt\nconfigure_pam lxqt\ndisable_display_managers'
if [[ $status -eq 0 && "$log_content" == "$expected_pgl_log" &&
  "$wayland_line_count" -eq 0 &&
  "$output" == *"1) gnome ("* && "$output" == *"2) budgie ("* &&
  "$output" == *"3) lxqt ("* && "$output" == *"5) Quit"* &&
  "$output" == *"lightXDM install complete!"* ]]; then
  pass "main offers GNOME, Budgie and LXQt and configures the selected LXQt"
else
  fail "main gnome+budgie+lxqt (status=$status, count=$wayland_line_count, log=$log_content, output=$output)"
fi

for all_wl_detected in $'gnome\nbudgie' $'budgie\ngnome'; do
  first_wl="${all_wl_detected%%$'\n'*}"
  : >"$STUB_LOG"
  set +e
  output="$(STUB_DETECTED_DE="$all_wl_detected" STUB_REAL_PROMPT=1 run_main_with_stubs "$sudo_pw_dir" <<<"1" 2>&1)"
  status=$?
  set -e
  log_content="$(cat "$STUB_LOG")"
  expected_wl_log=$'detect_de\nsudo -v\ninstall_packages '"$first_wl"$'\ncopy_dotfiles '"$first_wl"$'\nconfigure_pam '"$first_wl"$'\ndisable_display_managers'
  if [[ $status -eq 0 && "$log_content" == "$expected_wl_log" &&
    "$output" == *"1) $first_wl ("* && "$output" == *") gnome ("* && "$output" == *") budgie ("* &&
    "$output" == *"4) Quit"* && "$output" == *"lightXDM install complete!"* && "$output" != *"startx"* ]]; then
    pass "main offers both Wayland desktops and configures the selection (${all_wl_detected//$'\n'/+})"
  else
    fail "main all-Wayland multi-detect (${all_wl_detected//$'\n'/+}, status=$status, log=$log_content, output=$output)"
  fi
done

for multi_choice_detected in $'xfce\ni3' $'gnome\nxfce\ni3'; do
  multi_choice=2
  if [[ "$multi_choice_detected" == gnome* ]]; then
    multi_choice=3
  fi
  : >"$STUB_LOG"
  set +e
  output="$(STUB_DETECTED_DE="$multi_choice_detected" STUB_REAL_PROMPT=1 run_main_with_stubs "$sudo_pw_dir" <<<"$multi_choice" 2>&1)"
  status=$?
  set -e
  log_content="$(cat "$STUB_LOG")"
  expected_i3_log=$'detect_de\nsudo -v\ninstall_packages i3\ncopy_dotfiles i3\nconfigure_pam i3\ndisable_display_managers'
  menu_ok=0
  if [[ "$multi_choice_detected" == gnome* && "$output" == *"1) gnome ("* &&
    "$output" == *"2) xfce ("* && "$output" == *"3) i3 ("* && "$output" == *"5) Quit"* ]] ||
    [[ "$multi_choice_detected" != gnome* && "$output" == *"1) xfce ("* &&
      "$output" == *"2) i3 ("* && "$output" == *"4) Quit"* ]]; then
    menu_ok=1
  fi
  if [[ $status -eq 0 && $menu_ok -eq 1 && "$log_content" == "$expected_i3_log" &&
    "$output" != *"Wayland-only"* &&
    "$output" == *"lightXDM install complete!"* && "$output" == *"- i3 "* ]]; then
    pass "main configures i3 when selected from detected chooser (${multi_choice_detected//$'\n'/+})"
  else
    fail "main multi-detect select i3 (${multi_choice_detected//$'\n'/+}, status=$status, log=$log_content, output=$output)"
  fi
done

# plasma is a supported candidate in detection alongside X11 desktops and when paired with gnome
: >"$STUB_LOG"
set +e
output="$(STUB_DETECTED_DE=$'plasma\ngnome' STUB_REAL_PROMPT=1 run_main_with_stubs "$sudo_pw_dir" <<<"1" 2>&1)"
status=$?
set -e
log_content="$(cat "$STUB_LOG")"
expected_pg_log=$'detect_de\nsudo -v\ninstall_packages plasma\ncopy_dotfiles plasma\nconfigure_pam plasma\ndisable_display_managers'
if [[ $status -eq 0 && "$log_content" == "$expected_pg_log" &&
  "$output" == *"1) plasma ("* && "$output" == *"2) gnome ("* && "$output" == *"4) Quit"* &&
  "$output" != *"Wayland-only"* &&
  "$output" == *"lightXDM install complete!"* && "$output" == *"- plasma "* &&
  "$output" != *"No need to run 'startx'."* ]]; then
  pass "main offers KDE Plasma and GNOME and configures the selected Plasma"
else
  fail "main plasma+gnome (status=$status, log=$log_content, output=$output)"
fi

: >"$STUB_LOG"
set +e
output="$(STUB_DETECTED_DE=$'plasma\nxfce' STUB_REAL_PROMPT=1 run_main_with_stubs "$sudo_pw_dir" <<<"1" 2>&1)"
status=$?
set -e
log_content="$(cat "$STUB_LOG")"
if [[ $status -eq 0 && "$log_content" == "$expected_pg_log" &&
  "$output" != *"Wayland-only"* &&
  "$output" == *"1) plasma ("* && "$output" == *"2) xfce ("* && "$output" == *"4) Quit"* &&
  "$output" == *"- plasma "* ]]; then
  pass "main offers KDE Plasma as a normal candidate in multi-desktop detection"
else
  fail "main plasma+xfce chooser (status=$status, log=$log_content, output=$output)"
fi

: >"$STUB_LOG"
set +e
output="$(STUB_DETECTED_DE=$'xfce\ni3' STUB_REAL_PROMPT=1 run_main_with_stubs "$sudo_pw_dir" <<<"4" 2>&1)"
status=$?
set -e
log_content="$(cat "$STUB_LOG")"
if [[ $status -eq 0 && "$log_content" == detect_de &&
  "$output" != *"lightXDM install complete!"* ]]; then
  pass "main exits 0 without installing when Quit is chosen from detected chooser"
else
  fail "main detected chooser Quit via stdin (status=$status, log=$log_content, output=$output)"
fi

: >"$STUB_LOG"
set +e
output="$(STUB_DETECTED_DE=$'xfce\ni3' STUB_PROMPT_RC=2 run_main_with_stubs "$sudo_pw_dir" 2>&1)"
status=$?
set -e
log_content="$(cat "$STUB_LOG")"
if [[ $status -eq 0 && "$log_content" == $'detect_de\nprompt_detected_de_selection xfce i3' &&
  "$output" != *"lightXDM install complete!"* ]]; then
  pass "main exits 0 without installing when stubbed detected chooser returns 2"
else
  fail "main detected chooser Quit via STUB_PROMPT_RC=2 (status=$status, log=$log_content, output=$output)"
fi

: >"$STUB_LOG"
set +e
output="$(STUB_DETECTED_DE=$'xfce\ni3' STUB_REAL_PROMPT=1 run_main_with_stubs "$sudo_pw_dir" </dev/null 2>&1)"
status=$?
set -e
log_content="$(cat "$STUB_LOG")"
if [[ $status -eq 1 && "$log_content" == detect_de &&
  "$output" == *"No desktop environment was chosen"* && "$output" == *"--de"* &&
  "$output" != *"lightXDM install complete!"* ]]; then
  pass "main exits 1 with a --de hint on detected chooser EOF"
else
  fail "main detected chooser EOF (status=$status, log=$log_content, output=$output)"
fi

# --init-template writes an editable user template and exits before sudo or any system change
init_home="$TMP_DIR/init_home"
mkdir -p "$init_home"
: >"$STUB_LOG"
set +e
out_builtin="$(HOME="$init_home" PATH="$sudo_pw_dir:$PATH" bash "$REPO_ROOT/install.sh" --init-template --de xfce 2>&1)"
status_builtin=$?
out_again="$(HOME="$init_home" PATH="$sudo_pw_dir:$PATH" bash "$REPO_ROOT/install.sh" --init-template --de xfce 2>&1)"
status_again=$?
out_plasma_init="$(HOME="$init_home" PATH="$sudo_pw_dir:$PATH" bash "$REPO_ROOT/install.sh" --init-template --de plasma 2>&1)"
status_plasma_init=$?
out_plasma_again="$(HOME="$init_home" PATH="$sudo_pw_dir:$PATH" bash "$REPO_ROOT/install.sh" --init-template --de plasma 2>&1)"
status_plasma_again=$?
out_custom="$(HOME="$init_home" PATH="$sudo_pw_dir:$PATH" bash "$REPO_ROOT/install.sh" --init-template --de dwm 2>&1)"
status_custom=$?
out_badid="$(HOME="$init_home" PATH="$sudo_pw_dir:$PATH" bash "$REPO_ROOT/install.sh" --init-template --de Dwm 2>&1)"
status_badid=$?
out_asroot=""
status_asroot=1
if [[ $can_unshare -eq 1 ]]; then
  out_asroot="$(HOME="$init_home" PATH="$sudo_pw_dir:$PATH" unshare -r bash "$REPO_ROOT/install.sh" --init-template --de openbox 2>&1)"
  status_asroot=$?
fi
out_no_de="$(HOME="$init_home" PATH="$sudo_pw_dir:$PATH" bash "$REPO_ROOT/install.sh" --init-template 2>&1)"
status_no_de=$?
set -e
init_xfce="$init_home/.config/lightxdm/.xinitrc-xfce"
init_plasma="$init_home/.config/lightxdm/.wayland-session-plasma"
init_dwm="$init_home/.config/lightxdm/.xinitrc-dwm"
if [[ $status_builtin -eq 0 && "$out_builtin" == *"Created $init_xfce"* ]] && cmp -s "$init_xfce" "$REPO_ROOT/dotfiles/.xinitrc-xfce" &&
  [[ "$(stat -c '%a' "$init_xfce")" == 755 && $status_again -eq 1 && "$out_again" == *"already exists"* ]]; then
  pass "install.sh --init-template copies a built-in template once and refuses to overwrite it"
else
  fail "install.sh --init-template built-in (status=$status_builtin/$status_again, output=$out_builtin / $out_again)"
fi
# A printed command names the script by its shell-escaped absolute path, so it runs from any directory.
spaced_root="$TMP_DIR/dir with space/lightxdm"
spaced_home="$TMP_DIR/spaced_home"
mkdir -p "$spaced_root" "$spaced_home"
cp -- "$REPO_ROOT/install.sh" "$REPO_ROOT/uninstall.sh" "$REPO_ROOT/enable-autologin.sh" "$spaced_root/"
cp -R -- "$REPO_ROOT/dotfiles" "$REPO_ROOT/pam" "$REPO_ROOT/lib" "$spaced_root/"
set +e
spaced_out="$(cd / && HOME="$spaced_home" PATH="$sudo_pw_dir:$PATH" bash "$spaced_root/install.sh" --init-template --de plasma 2>&1)"
spaced_cmd="${spaced_out##*then run: }"
spaced_cmd="${spaced_cmd%% --de plasma*}"
spaced_help="$(cd / && eval "$spaced_cmd --help" 2>&1)"
spaced_status=$?
set -e
if [[ "$spaced_cmd" == 'bash '*'/dir\ with\ space/lightxdm/install.sh' && $spaced_status -eq 0 && "$spaced_help" == *"Usage:"* ]]; then
  pass "a printed command names the script by its shell-escaped absolute path and runs from another directory"
else
  fail "printed command from a path with a space (cmd=$spaced_cmd, status=$spaced_status)"
fi
# That tree has the package's shape, no docs/ beside install.sh: messages name the guide where the package installs it.
mkdir -p "$TMP_DIR/getent_tcsh"
cat >"$TMP_DIR/getent_tcsh/getent" <<'EOF'
#!/usr/bin/env bash
if [[ "${1:-}" == "passwd" && "${2:-}" == "testuser" ]]; then
  echo "testuser:x:1000:1000::/home/testuser:/usr/bin/tcsh"
  exit 0
fi
exit 2
EOF
chmod +x "$TMP_DIR/getent_tcsh/getent"
pkg_doc_out="$(cd / && HOME="$spaced_home" USER=testuser PATH="$TMP_DIR/getent_tcsh:$PATH" STUB_LOG=/dev/null \
  bash "$spaced_root/install.sh" --preflight 2>&1)" || true
if [[ "$pkg_doc_out" == *"Login shell: WARN (/usr/bin/tcsh does not read ~/.bash_profile — add TTY1 auto-start block per \"Other login shells\" in /usr/share/doc/lightxdm/docs/startx-autologin.md)"* ]]; then
  pass "--preflight run from the package layout names the guide under /usr/share/doc/lightxdm/docs"
else
  fail "--preflight package-layout guide path (out=$pkg_doc_out)"
fi
# LC_ALL=C: under tr_TR.UTF-8 the [a-z] range misses i, so docs/installation.md would not match.
if LC_ALL=C grep -nE 'docs/[a-z-]+\.md|README\.md' "$REPO_ROOT/install.sh" "$REPO_ROOT"/lib/*.sh; then
  fail "install.sh or lib/ names a guide by a checkout-relative path"
else
  pass "install.sh and lib/ name every guide through doc_path"
fi
rm -rf "$TMP_DIR/dir with space" "$spaced_home"
resolved_plasma_override="$(HOME="$init_home" xinitrc_template plasma)"
resolved_plasma_bundled="$(HOME="$TMP_DIR/empty_plasma_home" xinitrc_template plasma)"
if [[ $status_plasma_init -eq 0 && "$out_plasma_init" == *"Created $init_plasma"* &&
  "$out_plasma_init" == *"$CMD_INSTALL --de plasma"* ]] &&
  cmp -s "$init_plasma" "$REPO_ROOT/dotfiles/.wayland-session-plasma" &&
  [[ "$(stat -c '%a' "$init_plasma")" == 755 && ! -e "$init_home/.config/lightxdm/.xinitrc-plasma" &&
    $status_plasma_again -eq 1 && "$out_plasma_again" == *"already exists"* &&
    "$resolved_plasma_override" == "$init_plasma" &&
    "$resolved_plasma_bundled" == "$REPO_ROOT/dotfiles/.wayland-session-plasma" ]]; then
  pass "install.sh --init-template --de plasma creates ~/.config/lightxdm/.wayland-session-plasma (755), refuses overwrite, and xinitrc_template prefers it"
else
  fail "install.sh --init-template --de plasma (status=$status_plasma_init/$status_plasma_again, resolved=$resolved_plasma_override/$resolved_plasma_bundled, output=$out_plasma_init / $out_plasma_again)"
fi
if [[ $status_custom -eq 0 && "$(stat -c '%a' "$init_dwm" 2>/dev/null)" == 755 ]] && bash -n "$init_dwm" &&
  grep -qx 'exec dwm' "$init_dwm" && grep -qx 'export DESKTOP_SESSION=dwm' "$init_dwm" &&
  grep -qx 'export XDG_CURRENT_DESKTOP=dwm' "$init_dwm" && ! grep -q 'i3' "$init_dwm" &&
  [[ "$out_custom" == *"--no-packages --de dwm"* ]]; then
  pass "install.sh --init-template renders an executable launcher for a custom window manager"
else
  fail "install.sh --init-template custom (status=$status_custom, output=$out_custom, content=$(cat "$init_dwm" 2>/dev/null))"
fi
if [[ $status_no_de -eq 1 && "$out_no_de" == *"--init-template requires --de"* && ! -s "$STUB_LOG" ]]; then
  pass "install.sh --init-template requires --de and never calls sudo"
else
  fail "install.sh --init-template missing id (status=$status_no_de, log=$(cat "$STUB_LOG"), output=$out_no_de)"
fi
for init_wl_de in gnome budgie; do
  set +e
  out_wl_init="$(HOME="$init_home" PATH="$sudo_pw_dir:$PATH" bash "$REPO_ROOT/install.sh" --init-template --de "$init_wl_de" 2>&1)"
  status_wl_init=$?
  out_wl_again="$(HOME="$init_home" PATH="$sudo_pw_dir:$PATH" bash "$REPO_ROOT/install.sh" --init-template --de "$init_wl_de" 2>&1)"
  status_wl_again=$?
  set -e
  init_wl="$init_home/.config/lightxdm/.wayland-session-$init_wl_de"
  resolved_wl_override="$(HOME="$init_home" xinitrc_template "$init_wl_de")"
  resolved_wl_bundled="$(HOME="$TMP_DIR/empty_wayland_home" xinitrc_template "$init_wl_de")"
  if [[ $status_wl_init -eq 0 && "$out_wl_init" == *"Created $init_wl"* &&
    "$out_wl_init" == *"$CMD_INSTALL --de $init_wl_de"* ]] &&
    cmp -s "$init_wl" "$REPO_ROOT/dotfiles/.wayland-session-$init_wl_de" &&
    [[ "$(stat -c '%a' "$init_wl")" == 755 && ! -e "$init_home/.config/lightxdm/.xinitrc-$init_wl_de" &&
      $status_wl_again -eq 1 && "$out_wl_again" == *"already exists"* &&
      "$resolved_wl_override" == "$init_wl" &&
      "$resolved_wl_bundled" == "$REPO_ROOT/dotfiles/.wayland-session-$init_wl_de" && ! -s "$STUB_LOG" ]]; then
    pass "install.sh --init-template --de $init_wl_de creates a Wayland template (755), refuses overwrite, and xinitrc_template prefers it"
  else
    fail "install.sh --init-template --de $init_wl_de (status=$status_wl_init/$status_wl_again, resolved=$resolved_wl_override/$resolved_wl_bundled, output=$out_wl_init / $out_wl_again)"
  fi
done
if [[ $status_badid -eq 1 && "$out_badid" == *"Invalid desktop id: Dwm"* && ! -e "$init_home/.config/lightxdm/.xinitrc-Dwm" ]]; then
  pass "install.sh --init-template rejects an id with uppercase letters"
else
  fail "install.sh --init-template invalid id (status=$status_badid, output=$out_badid)"
fi
if [[ $can_unshare -eq 0 ]]; then
  skip "install.sh --init-template refuses root (unshare -r unavailable)"
elif [[ $status_asroot -eq 1 && "$out_asroot" == *"Do not run --init-template as root"* && ! -e "$init_home/.config/lightxdm/.xinitrc-openbox" ]]; then
  pass "install.sh --init-template refuses to run as root"
else
  fail "install.sh --init-template as root (status=$status_asroot, output=$out_asroot)"
fi

set +e
out_mixed="$(HOME="$init_home" PATH="$sudo_pw_dir:$PATH" bash "$REPO_ROOT/install.sh" --list-packages --init-template --de lxqt 2>&1)"
status_mixed=$?
set -e
if [[ $status_mixed -eq 1 && "$out_mixed" == *"--init-template takes only --de"* && ! -e "$init_home/.config/lightxdm/.xinitrc-lxqt" ]]; then
  pass "install.sh --init-template refuses other options before writing"
else
  fail "install.sh --init-template with --list-packages (status=$status_mixed, output=$out_mixed)"
fi

# --init-template refuses a symlinked or non-directory ~/.config or ~/.config/lightxdm, like --install-session
unsafe_init_home="$TMP_DIR/unsafe_init_home"
unsafe_init_target="$TMP_DIR/unsafe_init_target"
for unsafe_init_case in lightxdm-link config-link lightxdm-file; do
  rm -rf "$unsafe_init_home" "$unsafe_init_target"
  mkdir -p "$unsafe_init_home" "$unsafe_init_target"
  case "$unsafe_init_case" in
    lightxdm-link)
      mkdir -p "$unsafe_init_home/.config"
      ln -s "$unsafe_init_target" "$unsafe_init_home/.config/lightxdm"
      unsafe_init_path="$unsafe_init_home/.config/lightxdm"
      unsafe_init_written="$unsafe_init_target/.xinitrc-i3"
      ;;
    config-link)
      ln -s "$unsafe_init_target" "$unsafe_init_home/.config"
      unsafe_init_path="$unsafe_init_home/.config"
      unsafe_init_written="$unsafe_init_target/lightxdm"
      ;;
    lightxdm-file)
      mkdir -p "$unsafe_init_home/.config"
      : >"$unsafe_init_home/.config/lightxdm"
      unsafe_init_path="$unsafe_init_home/.config/lightxdm"
      unsafe_init_written="$unsafe_init_home/.config/lightxdm/.xinitrc-i3"
      ;;
  esac
  : >"$STUB_LOG"
  set +e
  out_unsafe_init="$(HOME="$unsafe_init_home" PATH="$sudo_pw_dir:$PATH" bash "$REPO_ROOT/install.sh" --init-template --de i3 2>&1)"
  status_unsafe_init=$?
  set -e
  if [[ $status_unsafe_init -ne 0 && "$out_unsafe_init" == *"Refusing unsafe directory path: $unsafe_init_path"* &&
    ! -e "$unsafe_init_written" && ! -L "$unsafe_init_written" && -z "$(ls -A "$unsafe_init_target")" && ! -s "$STUB_LOG" ]]; then
    pass "install.sh --init-template refuses an unsafe ~/.config path ($unsafe_init_case) and writes nothing"
  else
    fail "install.sh --init-template unsafe ~/.config path ($unsafe_init_case, status=$status_unsafe_init, output=$out_unsafe_init, target=$(ls -A "$unsafe_init_target"))"
  fi
done
rm -rf "$unsafe_init_home" "$unsafe_init_target"

# --from-session imports only [Desktop Entry], retaining literal arguments and every desktop name.
init_session_home="$TMP_DIR/init_session_home"
mkdir -p "$init_session_home"
init_session_entry="$TMP_DIR/import.desktop"
cat >"$init_session_entry" <<'EOF'
Exec=outside-group %U
DesktopNames=Outside;
[Desktop Entry]
Name=Openbox
Exec=openbox-session --config-file "session config" "$HOME;$(false)"
DesktopNames=Openbox;LXDE;
[Desktop Action Other]
Exec=ignored\command %f
DesktopNames=Ignored;
EOF
: >"$STUB_LOG"
set +e
output="$(HOME="$init_session_home" PATH="$sudo_pw_dir:$PATH" bash "$REPO_ROOT/install.sh" --init-template --de imported-wm --from-session "$init_session_entry" 2>&1)"
status=$?
set -e
init_session_template="$init_session_home/.config/lightxdm/.xinitrc-imported-wm"
# shellcheck disable=SC2016  # these shell characters must remain literal arguments
if [[ $status -eq 0 && "$(stat -c '%a' "$init_session_template" 2>/dev/null)" == 755 && ! -s "$STUB_LOG" ]] &&
  grep -Fxq 'exec openbox-session --config-file session\ config \$HOME\;\$\(false\)' "$init_session_template" &&
  grep -Fxq 'export DESKTOP_SESSION=imported-wm' "$init_session_template" &&
  grep -Fxq 'export XDG_CURRENT_DESKTOP=Openbox:LXDE' "$init_session_template" &&
  grep -Fxq 'export XDG_SESSION_TYPE=x11' "$init_session_template" &&
  grep -Fq 'dbus-update-activation-environment --systemd' "$init_session_template"; then
  pass "--from-session imports the session command, literal arguments and all DesktopNames from [Desktop Entry]"
else
  fail "init from session (status=$status, output=$output)"
fi

# Wayland entries can name a command and desktop independently of the custom id.
printf '%s\n' '[Desktop Entry]' 'Exec=Hyprland' 'DesktopNames=Hyprland Desktop;wlroots;' >"$init_session_entry"
set +e
output="$(HOME="$init_session_home" PATH="$sudo_pw_dir:$PATH" bash "$REPO_ROOT/install.sh" --init-template --wayland --de hyprland --from-session "$init_session_entry" 2>&1)"
status=$?
set -e
init_session_wayland="$init_session_home/.config/lightxdm/.wayland-session-hyprland"
if [[ $status -eq 0 && "$(stat -c '%a' "$init_session_wayland" 2>/dev/null)" == 755 && ! -s "$STUB_LOG" ]] &&
  grep -Fxq 'exec Hyprland' "$init_session_wayland" &&
  grep -Fxq 'export DESKTOP_SESSION=hyprland' "$init_session_wayland" &&
  grep -Fxq 'export XDG_CURRENT_DESKTOP=Hyprland\ Desktop:wlroots' "$init_session_wayland" &&
  grep -Fxq 'export XDG_SESSION_TYPE=wayland' "$init_session_wayland"; then
  pass "--from-session initializes a custom Wayland template from its entry"
else
  fail "Wayland init from session (status=$status, output=$output)"
fi

# Imported executable paths with spaces survive the Wayland preflight.
escaped_wayland_home="$TMP_DIR/escaped_wayland_home"
escaped_wayland_dir="$TMP_DIR/wm dir"
escaped_wayland_command="$escaped_wayland_dir/compositor"
mkdir -p "$escaped_wayland_home" "$escaped_wayland_dir"
printf '#!/bin/sh\nexit 0\n' >"$escaped_wayland_command"
chmod +x "$escaped_wayland_command"
printf '[Desktop Entry]\nExec="%s"\n' "$escaped_wayland_command" >"$init_session_entry"
output="$(HOME="$escaped_wayland_home" PATH="$sudo_pw_dir:$PATH" bash "$REPO_ROOT/install.sh" --init-template --wayland --de escaped-wm --from-session "$init_session_entry" 2>&1)" && status=0 || status=$?
escaped_wayland_template="$escaped_wayland_home/.config/lightxdm/.wayland-session-escaped-wm"
if [[ $status -eq 0 ]]; then
  output="$(HOME="$escaped_wayland_home" SESSION_ROOT='' bash -c 'source "$1/install.sh"; check_session_commands "$2"' bash "$REPO_ROOT" "$escaped_wayland_template" 2>&1)" && status=0 || status=$?
fi
if [[ $status -eq 0 ]]; then
  pass "Wayland preflight accepts an imported escaped executable path"
else
  fail "Wayland preflight imported escaped path (status=$status, output=$output)"
fi

missing_wayland_command="$TMP_DIR/no such/compositor"
missing_wayland_template="$escaped_wayland_home/.config/lightxdm/.wayland-session-missing-wm"
printf 'exec %q\n' "$missing_wayland_command" >"$missing_wayland_template"
output="$(HOME="$escaped_wayland_home" SESSION_ROOT='' bash -c 'source "$1/install.sh"; check_session_commands "$2"' bash "$REPO_ROOT" "$missing_wayland_template" 2>&1)" && status=0 || status=$?
if [[ $status -eq 1 && "$output" == *"Missing command: $missing_wayland_command."* ]]; then
  pass "Wayland preflight reports a missing escaped executable path"
else
  fail "Wayland preflight missing escaped path (status=$status, output=$output)"
fi

# Imported templates keep the existing overwrite refusal, including user edits.
printf '# user edit\n' >>"$init_session_template"
init_session_before="$(sha256sum < "$init_session_template")"
set +e
output="$(HOME="$init_session_home" PATH="$sudo_pw_dir:$PATH" bash "$REPO_ROOT/install.sh" --init-template --de imported-wm --from-session "$init_session_entry" 2>&1)"
status=$?
set -e
if [[ $status -eq 1 && "$output" == *"already exists"* && ! -s "$STUB_LOG" &&
  "$(sha256sum < "$init_session_template")" == "$init_session_before" ]]; then
  pass "--from-session refuses to overwrite an edited template"
else
  fail "init from session overwrite refusal (status=$status, output=$output)"
fi

# DesktopNames is optional; tabs split literal arguments and a final newline is optional.
printf '[Desktop Entry]\nExec=startfluxbox\t--no-slit' >"$init_session_entry"
set +e
output="$(HOME="$init_session_home" PATH="$sudo_pw_dir:$PATH" bash "$REPO_ROOT/install.sh" --from-session "$init_session_entry" --de fluxbox --init-template 2>&1)"
status=$?
set -e
if [[ $status -eq 0 && ! -s "$STUB_LOG" ]] &&
  grep -Fxq 'exec startfluxbox --no-slit' "$init_session_home/.config/lightxdm/.xinitrc-fluxbox" &&
  grep -Fxq 'export XDG_CURRENT_DESKTOP=fluxbox' "$init_session_home/.config/lightxdm/.xinitrc-fluxbox"; then
  pass "--from-session defaults XDG_CURRENT_DESKTOP to the id when DesktopNames is absent"
else
  fail "init from session desktop fallback (status=$status, output=$output)"
fi

# Unsupported entries fail before even creating the template directory.
for session_bad_case in field-file field-urls backslash single-quote unclosed-quote joined-quote unquoted-quote empty missing other-group duplicate; do
  case "$session_bad_case" in
    field-file) session_bad_lines=('Exec=startfluxbox %f') ;;
    field-urls) session_bad_lines=('Exec=startfluxbox "%U"') ;;
    backslash) session_bad_lines=('Exec=startfluxbox session\ config') ;;
    single-quote) session_bad_lines=("Exec=startfluxbox 'session config'") ;;
    unclosed-quote) session_bad_lines=('Exec=startfluxbox "session config') ;;
    joined-quote) session_bad_lines=('Exec=startfluxbox "session"config') ;;
    unquoted-quote) session_bad_lines=('Exec=startfluxbox session"config"') ;;
    empty) session_bad_lines=('Exec=   ') ;;
    missing) session_bad_lines=('Name=Missing Exec') ;;
    other-group) session_bad_lines=('[Desktop Action Other]' 'Exec=startfluxbox') ;;
    duplicate) session_bad_lines=('Exec=startfluxbox' 'Exec=other-command') ;;
  esac
  printf '%s\n' '[Desktop Entry]' "${session_bad_lines[@]}" >"$init_session_entry"
  session_bad_home="$TMP_DIR/session_bad_$session_bad_case"
  mkdir -p "$session_bad_home"
  set +e
  output="$(HOME="$session_bad_home" PATH="$sudo_pw_dir:$PATH" bash "$REPO_ROOT/install.sh" --init-template --de rejected --from-session "$init_session_entry" 2>&1)"
  status=$?
  set -e
  if [[ $status -eq 1 && "$output" == *Exec* && ! -e "$session_bad_home/.config" && ! -s "$STUB_LOG" ]]; then
    pass "--from-session refuses $session_bad_case before creating any template"
  else
    fail "init from session $session_bad_case refusal (status=$status, output=$output)"
  fi
done

# Every invalid option combination must stop before changes or privilege checks.
printf '%s\n' '[Desktop Entry]' 'Exec=startfluxbox' >"$init_session_entry"
session_reject_home="$TMP_DIR/session_reject_home"
mkdir -p "$session_reject_home"
for session_reject_case in no-init empty-id missing-path empty-path option-path \
  plasma gnome budgie xfce lxqt lxde mate cinnamon i3 \
  --list-packages --dry-run --non-interactive --no-packages --no-keyring --keyring --no-polkit-rule --autologin; do
  session_reject_args=(--init-template --de rejected --from-session "$init_session_entry")
  session_reject_message='--init-template takes only'
  case "$session_reject_case" in
    no-init)
      session_reject_args=(--de rejected --from-session "$init_session_entry")
      session_reject_message='--from-session requires --init-template --de'
      ;;
    empty-id)
      session_reject_args=(--init-template --de '' --from-session "$init_session_entry")
      session_reject_message='--from-session requires --init-template --de'
      ;;
    missing-path | empty-path | option-path)
      session_reject_args=(--init-template --de rejected --from-session)
      case "$session_reject_case" in
        empty-path) session_reject_args+=('') ;;
        option-path) session_reject_args+=(--wayland) ;;
      esac
      session_reject_message='Missing argument for --from-session'
      ;;
    plasma | gnome | budgie | xfce | lxqt | lxde | mate | cinnamon | i3)
      session_reject_args=(--init-template --de "$session_reject_case" --from-session "$init_session_entry")
      session_reject_message='--from-session is only for custom ids'
      ;;
    --keyring) session_reject_args+=(--keyring kwallet) ;;
    --autologin) session_reject_args+=(--autologin --no-keyring) ;;
    *) session_reject_args+=("$session_reject_case") ;;
  esac
  set +e
  output="$(HOME="$session_reject_home" PATH="$sudo_pw_dir:$PATH" bash "$REPO_ROOT/install.sh" "${session_reject_args[@]}" 2>&1)"
  status=$?
  set -e
  if [[ $status -eq 1 && "$output" == *"$session_reject_message"* &&
    ! -e "$session_reject_home/.config" && ! -s "$STUB_LOG" ]]; then
    pass "--from-session refuses $session_reject_case before changes"
  else
    fail "from-session option refusal ($session_reject_case, status=$status, output=$output)"
  fi
done

# --init-template --wayland creates an exact minimal custom template, mode 755.
init_wayland_home="$TMP_DIR/init_wayland_home"
mkdir -p "$init_wayland_home"
expected_sway_template="$TMP_DIR/expected_wayland_sway"
cat >"$expected_sway_template" <<'EOF'
#!/bin/bash
# Wayland session for lightXDM: start sway

# Session variables from ~/.config/environment.d, like a display manager session; the TTY's display
# variables stay and lightXDM's own exports below win.
lightxdm_envgen="${ENVIRONMENT_D_GENERATOR:-/usr/lib/systemd/user-environment-generators/30-systemd-environment-d-generator}"
if [ -x "$lightxdm_envgen" ]; then
  unset _lightxdm_display _lightxdm_xauthority _lightxdm_wayland_display
  _lightxdm_ifs="$IFS"
  if [ -n "${DISPLAY+x}" ]; then _lightxdm_display="$DISPLAY"; fi
  if [ -n "${XAUTHORITY+x}" ]; then _lightxdm_xauthority="$XAUTHORITY"; fi
  if [ -n "${WAYLAND_DISPLAY+x}" ]; then _lightxdm_wayland_display="$WAYLAND_DISPLAY"; fi
  set -a
  eval "$("$lightxdm_envgen")"
  set +a
  IFS="$_lightxdm_ifs"
  if [ -n "${_lightxdm_display+x}" ]; then export DISPLAY="$_lightxdm_display"; else unset DISPLAY; fi
  if [ -n "${_lightxdm_xauthority+x}" ]; then export XAUTHORITY="$_lightxdm_xauthority"; else unset XAUTHORITY; fi
  if [ -n "${_lightxdm_wayland_display+x}" ]; then export WAYLAND_DISPLAY="$_lightxdm_wayland_display"; else unset WAYLAND_DISPLAY; fi
  unset _lightxdm_display _lightxdm_xauthority _lightxdm_wayland_display _lightxdm_ifs
fi

export DESKTOP_SESSION=sway
export XDG_CURRENT_DESKTOP=sway
export XDG_SESSION_TYPE=wayland

if [[ -f ~/.gpg-agent-gnome ]]; then
  source ~/.gpg-agent-gnome
fi

# Compositors started from a TTY often do not update the activation environment themselves.
if command -v dbus-update-activation-environment >/dev/null 2>&1; then
  dbus-update-activation-environment --systemd XDG_CURRENT_DESKTOP DESKTOP_SESSION XDG_SESSION_TYPE ${SSH_AUTH_SOCK:+SSH_AUTH_SOCK}
fi

exec sway
EOF
: >"$STUB_LOG"
set +e
output="$(HOME="$init_wayland_home" PATH="$sudo_pw_dir:$PATH" bash "$REPO_ROOT/install.sh" --init-template --wayland --de sway 2>&1)"
status=$?
set -e
init_sway="$init_wayland_home/.config/lightxdm/.wayland-session-sway"
if [[ $status -eq 0 && "$output" == *"Created $init_sway"* &&
  "$output" == *"$CMD_INSTALL --no-packages --de sway"* && ! -s "$STUB_LOG" &&
  "$(stat -c '%a' "$init_sway")" == 755 && ! -e "$init_wayland_home/.config/lightxdm/.xinitrc-sway" ]] &&
  cmp -s "$init_sway" "$expected_sway_template"; then
  pass "--init-template --wayland --de sway creates the exact minimal template (755) without sudo"
else
  fail "init custom Wayland template (status=$status, output=$output)"
fi

printf '# user edit\n' >>"$init_sway"
init_sway_before="$(sha256sum < "$init_sway")"
set +e
output="$(HOME="$init_wayland_home" PATH="$sudo_pw_dir:$PATH" bash "$REPO_ROOT/install.sh" --init-template --wayland --de sway 2>&1)"
status=$?
set -e
if [[ $status -eq 1 && "$output" == *"$init_sway already exists"* && ! -s "$STUB_LOG" &&
  "$(sha256sum < "$init_sway")" == "$init_sway_before" && "$(stat -c '%a' "$init_sway")" == 755 ]]; then
  pass "--init-template --wayland refuses to overwrite an existing edited template"
else
  fail "init custom Wayland overwrite refusal (status=$status, output=$output)"
fi

# Custom Wayland templates without --uwsm include guarded environment.d generator and activation-environment update and pass bash -n; --uwsm templates include neither.
envgen_home="$TMP_DIR/envgen_wayland_home"
mkdir -p "$envgen_home"
set +e
output="$(HOME="$envgen_home" PATH="$sudo_pw_dir:$PATH" bash "$REPO_ROOT/install.sh" --init-template --wayland --de mywm 2>&1)"
status=$?
set -e
mywm_tmpl="$envgen_home/.config/lightxdm/.wayland-session-mywm"
mywm_syntax=0
if [[ -f "$mywm_tmpl" ]]; then
  bash -n "$mywm_tmpl" 2>/dev/null || mywm_syntax=$?
fi

uwsm_envgen_home="$TMP_DIR/uwsm_envgen_wayland_home"
mkdir -p "$uwsm_envgen_home"
set +e
output_uwsm="$(HOME="$uwsm_envgen_home" PATH="$sudo_pw_dir:$PATH" bash "$REPO_ROOT/install.sh" --init-template --wayland --de mywm --uwsm 2>&1)"
status_uwsm=$?
set -e
uwsm_mywm_tmpl="$uwsm_envgen_home/.config/lightxdm/.wayland-session-mywm"
uwsm_mywm_syntax=0
if [[ -f "$uwsm_mywm_tmpl" ]]; then
  bash -n "$uwsm_mywm_tmpl" 2>/dev/null || uwsm_mywm_syntax=$?
fi

# shellcheck disable=SC2016  # the template lines are matched literally
envgen_line='lightxdm_envgen="${ENVIRONMENT_D_GENERATOR:-/usr/lib/systemd/user-environment-generators/30-systemd-environment-d-generator}"'
# shellcheck disable=SC2016  # the template lines are matched literally
dbus_act_line='  dbus-update-activation-environment --systemd XDG_CURRENT_DESKTOP DESKTOP_SESSION XDG_SESSION_TYPE ${SSH_AUTH_SOCK:+SSH_AUTH_SOCK}'
mywm_gpg_ln="$(grep -Fxn -m1 -- '  source ~/.gpg-agent-gnome' "$mywm_tmpl" 2>/dev/null | cut -d: -f1 || true)"
mywm_dbus_ln="$(grep -Fxn -m1 -- "$dbus_act_line" "$mywm_tmpl" 2>/dev/null | cut -d: -f1 || true)"
mywm_exec_ln="$(grep -Fxn -m1 -- 'exec mywm' "$mywm_tmpl" 2>/dev/null | cut -d: -f1 || true)"
# shellcheck disable=SC2016  # the template lines are matched literally
if [[ $status -eq 0 && -f "$mywm_tmpl" && $mywm_syntax -eq 0 &&
  $status_uwsm -eq 0 && -f "$uwsm_mywm_tmpl" && $uwsm_mywm_syntax -eq 0 &&
  -n "$mywm_gpg_ln" && -n "$mywm_dbus_ln" && -n "$mywm_exec_ln" &&
  $mywm_gpg_ln -lt $mywm_dbus_ln && $mywm_dbus_ln -lt $mywm_exec_ln ]] &&
  grep -Fxq -- "$envgen_line" "$mywm_tmpl" &&
  grep -Fxq 'if [ -x "$lightxdm_envgen" ]; then' "$mywm_tmpl" &&
  grep -Fxq '  set -a' "$mywm_tmpl" &&
  grep -Fxq '  eval "$("$lightxdm_envgen")"' "$mywm_tmpl" &&
  grep -Fxq '  set +a' "$mywm_tmpl" &&
  grep -Fxq 'fi' "$mywm_tmpl" &&
  grep -Fxq 'if command -v dbus-update-activation-environment >/dev/null 2>&1; then' "$mywm_tmpl" &&
  grep -Fxq -- "$dbus_act_line" "$mywm_tmpl" &&
  ! grep -Fq -- "$envgen_line" "$uwsm_mywm_tmpl" &&
  ! grep -Fq '30-systemd-environment-d-generator' "$uwsm_mywm_tmpl" &&
  ! grep -Fq 'dbus-update-activation-environment' "$uwsm_mywm_tmpl"; then
  pass "custom Wayland template loads environment.d variables, updates activation environment before exec, and passes bash -n, while --uwsm does neither"
else
  fail "custom Wayland environment.d/activation template check (status=$status, syntax=$mywm_syntax, lines=$mywm_gpg_ln/$mywm_dbus_ln/$mywm_exec_ln, uwsm_status=$status_uwsm, uwsm_syntax=$uwsm_mywm_syntax, uwsm_out=$output_uwsm)"
fi

# Running a rendered custom Wayland template updates the activation environment (with SSH_AUTH_SOCK only when set) before exec'ing the compositor, and starts the compositor unchanged when dbus-update-activation-environment is absent.
wl_act_dir="$TMP_DIR/wayland_activation_env"
wl_act_home="$wl_act_dir/home"
wl_act_empty_home="$wl_act_dir/empty_home"
wl_act_nodbus_home="$wl_act_dir/nodbus_home"
wl_act_bin="$wl_act_dir/bin"
wl_act_nodbus_bin="$wl_act_dir/nodbus_bin"
wl_act_log="$wl_act_dir/calls.log"
wl_act_err="$wl_act_dir/stderr.log"
wl_act_pid_file="$wl_act_dir/subshell.pid"
mkdir -p "$wl_act_home/.config/environment.d" "$wl_act_empty_home/.config/environment.d" \
  "$wl_act_nodbus_home/.config/environment.d" "$wl_act_bin" "$wl_act_nodbus_bin"
cat >"$wl_act_home/.gpg-agent-gnome" <<'EOF'
export SSH_AUTH_SOCK="/tmp/wayland-gpg-ssh.sock"
echo "gpg-agent-gnome" >>"$WL_ACT_LOG"
EOF
cat >"$wl_act_bin/dbus-update-activation-environment" <<'EOF'
#!/bin/bash
printf 'dbus-update-activation-environment %s|DESKTOP_SESSION=%s|XDG_CURRENT_DESKTOP=%s|XDG_SESSION_TYPE=%s|SSH_AUTH_SOCK=%s\n' \
  "$*" \
  "${DESKTOP_SESSION-<unset>}" \
  "${XDG_CURRENT_DESKTOP-<unset>}" \
  "${XDG_SESSION_TYPE-<unset>}" \
  "${SSH_AUTH_SOCK-<unset>}" >>"$WL_ACT_LOG"
EOF
cat >"$wl_act_bin/mywm" <<'EOF'
#!/bin/bash
printf 'compositor:mywm|pid=%s|DESKTOP_SESSION=%s|XDG_CURRENT_DESKTOP=%s|XDG_SESSION_TYPE=%s|SSH_AUTH_SOCK=%s\n' \
  "$$" \
  "${DESKTOP_SESSION-<unset>}" \
  "${XDG_CURRENT_DESKTOP-<unset>}" \
  "${XDG_SESSION_TYPE-<unset>}" \
  "${SSH_AUTH_SOCK-<unset>}" >>"$WL_ACT_LOG"
EOF
chmod +x "$wl_act_bin/dbus-update-activation-environment" "$wl_act_bin/mywm"
ln -sf "$(command -v bash)" "$wl_act_bin/bash"
ln -sf "$(command -v bash)" "$wl_act_nodbus_bin/bash"
ln -sf "$wl_act_bin/mywm" "$wl_act_nodbus_bin/mywm"
# Keep our stub PATH even on hosts whose /etc/environment sets PATH and has systemd's environment.d generator.
printf 'PATH="%s"\n' "$wl_act_bin" >"$wl_act_home/.config/environment.d/zzzz-lightxdm-test.conf"
printf 'PATH="%s"\n' "$wl_act_bin" >"$wl_act_empty_home/.config/environment.d/zzzz-lightxdm-test.conf"
printf 'PATH="%s"\n' "$wl_act_nodbus_bin" >"$wl_act_nodbus_home/.config/environment.d/zzzz-lightxdm-test.conf"

# 1) SSH_AUTH_SOCK set by ~/.gpg-agent-gnome: stub receives SSH_AUTH_SOCK before compositor runs.
: >"$wl_act_log"
: >"$wl_act_err"
: >"$wl_act_pid_file"
set +e
(
  exec 2>"$wl_act_err"
  echo "$BASHPID" >"$wl_act_pid_file"
  export HOME="$wl_act_home"
  export XDG_CONFIG_HOME="$wl_act_home/.config"
  export PATH="$wl_act_bin"
  export WL_ACT_LOG="$wl_act_log"
  unset DESKTOP_SESSION XDG_CURRENT_DESKTOP XDG_SESSION_TYPE SSH_AUTH_SOCK
  exec bash "$mywm_tmpl"
)
wl_act_ssh_status=$?
set -e
wl_act_ssh_pid="$(cat "$wl_act_pid_file")"
wl_act_ssh_log="$(cat "$wl_act_log")"
wl_act_ssh_err="$(cat "$wl_act_err")"
wl_act_ssh_expected=$'gpg-agent-gnome\n'
wl_act_ssh_expected+='dbus-update-activation-environment --systemd XDG_CURRENT_DESKTOP DESKTOP_SESSION XDG_SESSION_TYPE SSH_AUTH_SOCK|DESKTOP_SESSION=mywm|XDG_CURRENT_DESKTOP=mywm|XDG_SESSION_TYPE=wayland|SSH_AUTH_SOCK=/tmp/wayland-gpg-ssh.sock'$'\n'
wl_act_ssh_expected+="compositor:mywm|pid=$wl_act_ssh_pid|DESKTOP_SESSION=mywm|XDG_CURRENT_DESKTOP=mywm|XDG_SESSION_TYPE=wayland|SSH_AUTH_SOCK=/tmp/wayland-gpg-ssh.sock"

# 2) SSH_AUTH_SOCK unset (no ~/.gpg-agent-gnome): stub omits SSH_AUTH_SOCK before compositor runs.
: >"$wl_act_log"
: >"$wl_act_err"
: >"$wl_act_pid_file"
set +e
(
  exec 2>"$wl_act_err"
  echo "$BASHPID" >"$wl_act_pid_file"
  export HOME="$wl_act_empty_home"
  export XDG_CONFIG_HOME="$wl_act_empty_home/.config"
  export PATH="$wl_act_bin"
  export WL_ACT_LOG="$wl_act_log"
  unset DESKTOP_SESSION XDG_CURRENT_DESKTOP XDG_SESSION_TYPE SSH_AUTH_SOCK
  exec bash "$mywm_tmpl"
)
wl_act_nossh_status=$?
set -e
wl_act_nossh_pid="$(cat "$wl_act_pid_file")"
wl_act_nossh_log="$(cat "$wl_act_log")"
wl_act_nossh_err="$(cat "$wl_act_err")"
wl_act_nossh_expected='dbus-update-activation-environment --systemd XDG_CURRENT_DESKTOP DESKTOP_SESSION XDG_SESSION_TYPE|DESKTOP_SESSION=mywm|XDG_CURRENT_DESKTOP=mywm|XDG_SESSION_TYPE=wayland|SSH_AUTH_SOCK=<unset>'$'\n'
wl_act_nossh_expected+="compositor:mywm|pid=$wl_act_nossh_pid|DESKTOP_SESSION=mywm|XDG_CURRENT_DESKTOP=mywm|XDG_SESSION_TYPE=wayland|SSH_AUTH_SOCK=<unset>"

# 3) Without dbus-update-activation-environment on PATH: compositor starts unchanged without error.
: >"$wl_act_log"
: >"$wl_act_err"
: >"$wl_act_pid_file"
set +e
(
  exec 2>"$wl_act_err"
  echo "$BASHPID" >"$wl_act_pid_file"
  export HOME="$wl_act_nodbus_home"
  export XDG_CONFIG_HOME="$wl_act_nodbus_home/.config"
  export PATH="$wl_act_nodbus_bin"
  export WL_ACT_LOG="$wl_act_log"
  unset DESKTOP_SESSION XDG_CURRENT_DESKTOP XDG_SESSION_TYPE SSH_AUTH_SOCK
  exec bash "$mywm_tmpl"
)
wl_act_nodbus_status=$?
set -e
wl_act_nodbus_pid="$(cat "$wl_act_pid_file")"
wl_act_nodbus_log="$(cat "$wl_act_log")"
wl_act_nodbus_err="$(cat "$wl_act_err")"
wl_act_nodbus_expected="compositor:mywm|pid=$wl_act_nodbus_pid|DESKTOP_SESSION=mywm|XDG_CURRENT_DESKTOP=mywm|XDG_SESSION_TYPE=wayland|SSH_AUTH_SOCK=<unset>"

if [[ $wl_act_ssh_status -eq 0 && -z "$wl_act_ssh_err" && "$wl_act_ssh_log" == "$wl_act_ssh_expected" &&
  $wl_act_nossh_status -eq 0 && -z "$wl_act_nossh_err" && "$wl_act_nossh_log" == "$wl_act_nossh_expected" &&
  $wl_act_nodbus_status -eq 0 && -z "$wl_act_nodbus_err" && "$wl_act_nodbus_log" == "$wl_act_nodbus_expected" ]]; then
  pass "custom Wayland template updates the activation environment (with SSH_AUTH_SOCK only when set) before exec and skips when dbus-update-activation-environment is absent"
else
  fail "custom Wayland activation environment runtime (ssh=$wl_act_ssh_status:$wl_act_ssh_err:$wl_act_ssh_log | nossh=$wl_act_nossh_status:$wl_act_nossh_err:$wl_act_nossh_log | nodbus=$wl_act_nodbus_status:$wl_act_nodbus_err:$wl_act_nodbus_log)"
fi

# Running a rendered custom Wayland template passes environment.d's other variables while keeping
# DISPLAY, XAUTHORITY and WAYLAND_DISPLAY as they were before launch, and lightXDM's session exports win.
wl_envd_dir="$TMP_DIR/wayland_envd_display"
wl_envd_home="$wl_envd_dir/home"
wl_envd_bin="$wl_envd_dir/bin"
wl_envd_gen="$wl_envd_dir/envgen"
wl_envd_out="$wl_envd_dir/env.out"
wl_envd_err="$wl_envd_dir/stderr.log"
mkdir -p "$wl_envd_home" "$wl_envd_bin"
set +e
wl_envd_init_out="$(HOME="$wl_envd_home" PATH="$sudo_pw_dir:$PATH" bash "$REPO_ROOT/install.sh" --init-template --wayland --de mywm 2>&1)"
wl_envd_init_status=$?
set -e
wl_envd_tmpl="$wl_envd_home/.config/lightxdm/.wayland-session-mywm"
wl_envd_syntax=0
if [[ -f "$wl_envd_tmpl" ]]; then
  bash -n "$wl_envd_tmpl" 2>/dev/null || wl_envd_syntax=$?
fi
cat >"$wl_envd_gen" <<'EOF'
#!/bin/bash
printf '%s\n' \
  'DISPLAY=:9' \
  'XAUTHORITY=/nonexistent/xauth' \
  'WAYLAND_DISPLAY=wayland-9' \
  'LIGHTXDM_T=1' \
  'DESKTOP_SESSION=wrong' \
  'XDG_CURRENT_DESKTOP=wrong' \
  'XDG_SESSION_TYPE=wrong'
EOF
cat >"$wl_envd_bin/mywm" <<'EOF'
#!/bin/bash
env >"$WL_ENVD_OUT"
EOF
chmod +x "$wl_envd_gen" "$wl_envd_bin/mywm"
ln -sf "$(command -v bash)" "$wl_envd_bin/bash"
ln -sf "$(command -v env)" "$wl_envd_bin/env"

wl_envd_ok=1
wl_envd_report=""
if [[ $wl_envd_init_status -ne 0 || ! -f "$wl_envd_tmpl" || $wl_envd_syntax -ne 0 ]]; then
  wl_envd_ok=0
  wl_envd_report+=" init(status=$wl_envd_init_status syntax=$wl_envd_syntax out=$wl_envd_init_out);"
else
  # 1) Unset display variables stay unset while environment.d's other variables and lightXDM's exports reach the compositor.
  : >"$wl_envd_out"
  : >"$wl_envd_err"
  set +e
  (
    exec 2>"$wl_envd_err"
    exec env -i \
      HOME="$wl_envd_home" \
      XDG_CONFIG_HOME="$wl_envd_home/.config" \
      PATH="$wl_envd_bin" \
      ENVIRONMENT_D_GENERATOR="$wl_envd_gen" \
      WL_ENVD_OUT="$wl_envd_out" \
      "$wl_envd_bin/bash" "$wl_envd_tmpl"
  )
  wl_envd_rc=$?
  set -e
  wl_envd_stderr="$(cat "$wl_envd_err")"
  if [[ $wl_envd_rc -ne 0 || -n "$wl_envd_stderr" ]] ||
    ! grep -Fxq 'LIGHTXDM_T=1' "$wl_envd_out" ||
    ! grep -Fxq 'DESKTOP_SESSION=mywm' "$wl_envd_out" ||
    ! grep -Fxq 'XDG_CURRENT_DESKTOP=mywm' "$wl_envd_out" ||
    ! grep -Fxq 'XDG_SESSION_TYPE=wayland' "$wl_envd_out" ||
    grep -q '^DISPLAY=' "$wl_envd_out" ||
    grep -q '^XAUTHORITY=' "$wl_envd_out" ||
    grep -q '^WAYLAND_DISPLAY=' "$wl_envd_out" ||
    grep -q '^_lightxdm_' "$wl_envd_out"; then
    wl_envd_ok=0
    wl_envd_report+=" unset(rc=$wl_envd_rc err=$wl_envd_stderr env=$(tr '\n' ' ' <"$wl_envd_out"));"
  fi

  # 2) Preset WAYLAND_DISPLAY=wayland-0 survives while DISPLAY and XAUTHORITY remain unset.
  : >"$wl_envd_out"
  : >"$wl_envd_err"
  set +e
  (
    exec 2>"$wl_envd_err"
    exec env -i \
      HOME="$wl_envd_home" \
      XDG_CONFIG_HOME="$wl_envd_home/.config" \
      PATH="$wl_envd_bin" \
      ENVIRONMENT_D_GENERATOR="$wl_envd_gen" \
      WL_ENVD_OUT="$wl_envd_out" \
      WAYLAND_DISPLAY="wayland-0" \
      "$wl_envd_bin/bash" "$wl_envd_tmpl"
  )
  wl_envd_rc=$?
  set -e
  wl_envd_stderr="$(cat "$wl_envd_err")"
  if [[ $wl_envd_rc -ne 0 || -n "$wl_envd_stderr" ]] ||
    ! grep -Fxq 'LIGHTXDM_T=1' "$wl_envd_out" ||
    ! grep -Fxq 'WAYLAND_DISPLAY=wayland-0' "$wl_envd_out" ||
    ! grep -Fxq 'DESKTOP_SESSION=mywm' "$wl_envd_out" ||
    ! grep -Fxq 'XDG_CURRENT_DESKTOP=mywm' "$wl_envd_out" ||
    ! grep -Fxq 'XDG_SESSION_TYPE=wayland' "$wl_envd_out" ||
    grep -q '^DISPLAY=' "$wl_envd_out" ||
    grep -q '^XAUTHORITY=' "$wl_envd_out" ||
    grep -q '^_lightxdm_' "$wl_envd_out"; then
    wl_envd_ok=0
    wl_envd_report+=" preset-wayland(rc=$wl_envd_rc err=$wl_envd_stderr env=$(tr '\n' ' ' <"$wl_envd_out"));"
  fi

  # 3) Preset DISPLAY, XAUTHORITY and empty WAYLAND_DISPLAY also survive across environment.d loading.
  : >"$wl_envd_out"
  : >"$wl_envd_err"
  set +e
  (
    exec 2>"$wl_envd_err"
    exec env -i \
      HOME="$wl_envd_home" \
      XDG_CONFIG_HOME="$wl_envd_home/.config" \
      PATH="$wl_envd_bin" \
      ENVIRONMENT_D_GENERATOR="$wl_envd_gen" \
      WL_ENVD_OUT="$wl_envd_out" \
      DISPLAY=":3" \
      XAUTHORITY="$wl_envd_dir/preset-xauth" \
      WAYLAND_DISPLAY="" \
      "$wl_envd_bin/bash" "$wl_envd_tmpl"
  )
  wl_envd_rc=$?
  set -e
  wl_envd_stderr="$(cat "$wl_envd_err")"
  if [[ $wl_envd_rc -ne 0 || -n "$wl_envd_stderr" ]] ||
    ! grep -Fxq 'LIGHTXDM_T=1' "$wl_envd_out" ||
    ! grep -Fxq 'DISPLAY=:3' "$wl_envd_out" ||
    ! grep -Fxq "XAUTHORITY=$wl_envd_dir/preset-xauth" "$wl_envd_out" ||
    ! grep -Fxq 'WAYLAND_DISPLAY=' "$wl_envd_out" ||
    ! grep -Fxq 'DESKTOP_SESSION=mywm' "$wl_envd_out" ||
    ! grep -Fxq 'XDG_CURRENT_DESKTOP=mywm' "$wl_envd_out" ||
    ! grep -Fxq 'XDG_SESSION_TYPE=wayland' "$wl_envd_out" ||
    grep -q '^_lightxdm_' "$wl_envd_out"; then
    wl_envd_ok=0
    wl_envd_report+=" preset-all(rc=$wl_envd_rc err=$wl_envd_stderr env=$(tr '\n' ' ' <"$wl_envd_out"));"
  fi
fi
if [[ $wl_envd_ok -eq 1 ]]; then
  pass "custom Wayland template loads environment.d without passing on its DISPLAY, XAUTHORITY or WAYLAND_DISPLAY"
else
  fail "custom Wayland environment.d display guard:$wl_envd_report"
fi

# A custom id keeps one session template: --init-template refuses to add the sibling.
for sib_case in "wayland-session-sway:xinitrc-sway::sway" "xinitrc-dwm:wayland-session-dwm:--wayland:dwm"; do
  IFS=: read -r sib_have sib_new sib_flag sib_id <<<"$sib_case"
  sib_home="$TMP_DIR/init_sibling_home_$sib_id"
  mkdir -p "$sib_home/.config/lightxdm"
  : >"$sib_home/.config/lightxdm/.$sib_have"
  : >"$STUB_LOG"
  set +e
  output="$(HOME="$sib_home" PATH="$sudo_pw_dir:$PATH" bash "$REPO_ROOT/install.sh" --init-template ${sib_flag:+"$sib_flag"} --de "$sib_id" 2>&1)"
  status=$?
  set -e
  if [[ $status -eq 1 && "$output" == *"/.config/lightxdm/.$sib_have already exists"* &&
    ! -e "$sib_home/.config/lightxdm/.$sib_new" && ! -s "$STUB_LOG" ]]; then
    pass "--init-template ${sib_flag:+$sib_flag }--de $sib_id refuses while .$sib_have exists"
  else
    fail "init-template sibling refusal for $sib_id (status=$status, output=$output)"
  fi
done

# --wayland requires template initialization and a custom id; refuse before writing.
reject_wayland_home="$TMP_DIR/reject_wayland_home"
mkdir -p "$reject_wayland_home"
: >"$STUB_LOG"
set +e
output="$(HOME="$reject_wayland_home" PATH="$sudo_pw_dir:$PATH" bash "$REPO_ROOT/install.sh" --wayland --no-packages --de sway 2>&1)"
status=$?
set -e
if [[ $status -eq 1 &&
  "$output" == *"--wayland requires --init-template --de <custom-id> or --install-session <path>."* &&
  "$output" == *"--wayland"*"--install-session"* &&
  "$output" == *". See $CMD_INSTALL --help" &&
  ! -s "$STUB_LOG" && ! -e "$reject_wayland_home/.config" ]]; then
  pass "--wayland without --init-template or --install-session names what it goes with before any changes"
else
  fail "--wayland without --init-template or --install-session (status=$status, output=$output)"
fi

for reject_wayland_de in plasma gnome budgie xfce lxqt lxde mate cinnamon i3; do
  set +e
  output="$(HOME="$reject_wayland_home" PATH="$sudo_pw_dir:$PATH" bash "$REPO_ROOT/install.sh" --init-template --wayland --de "$reject_wayland_de" 2>&1)"
  status=$?
  set -e
  if [[ $status -eq 1 && "$output" == *"--wayland is only for custom ids"* &&
    ! -s "$STUB_LOG" && ! -e "$reject_wayland_home/.config" ]]; then
    pass "--init-template --wayland refuses the built-in $reject_wayland_de id before writing"
  else
    fail "--init-template --wayland built-in rejection ($reject_wayland_de, status=$status, output=$output)"
  fi
done

# uninstall.sh --keyring-only removes lightXDM's PAM lines and leaves everything else in place
if [[ $can_unshare -eq 0 ]]; then
  skip "uninstall.sh --keyring-only (unshare -r unavailable)"
else
  ko_dir="$TMP_DIR/keyring_only"
  mkdir -p "$ko_dir/home" "$ko_dir/getty.d"
  printf '#%%PAM-1.0\nauth       include      system-local-login\n' >"$ko_dir/login.lightxdm.bak"
  cp "$ko_dir/login.lightxdm.bak" "$ko_dir/login"
  cp "$ko_dir/login.lightxdm.bak" "$ko_dir/login.expected"
  printf 'auth       [default=ignore]   pam_gnome_keyring.so\nsession    optional   pam_gnome_keyring.so auto_start\n' >>"$ko_dir/login"
  # shellcheck disable=SC2016  # the drop-in holds a literal $TERM
  printf '[Service]\nExecStart=-/sbin/agetty --autologin testuser --noclear %%I $TERM\n' >"$ko_dir/getty.d/lightxdm-autologin.conf"
  printf 'rule\n' >"$ko_dir/polkit.rules"
  printf 'xfce\n' >"$ko_dir/home/.xinitrc"
  printf 'sddm.service\n' >"$ko_dir/dm"
  : >"$STUB_LOG"
  set +e
  output="$(env -u SUDO_USER TARGET_HOME= LOGIN_FILE="$ko_dir/login" OVERRIDE_DIR="$ko_dir/getty.d" POLKIT_RULE="$ko_dir/polkit.rules" DM_STATE_FILE="$ko_dir/dm" GNOME_SESSION_TYPE_DEST="$ko_dir/gnome-session-type.conf" unshare -r bash "$REPO_ROOT/uninstall.sh" --keyring-only 2>&1)"
  status=$?
  set -e
  if [[ $status -eq 0 && "$output" == *"Done (--keyring-only)"* && "$output" != *"enable-autologin.sh"* && -f "$ko_dir/getty.d/lightxdm-autologin.conf" && -f "$ko_dir/polkit.rules" && -f "$ko_dir/home/.xinitrc" ]] &&
    cmp -s "$ko_dir/login" "$ko_dir/login.expected" && [[ "$(cat "$ko_dir/dm")" == sddm.service ]] && ! grep -q systemctl "$STUB_LOG"; then
    pass "uninstall.sh --keyring-only restores PAM and keeps autologin, Polkit, dotfiles and disabled display managers"
  else
    fail "uninstall.sh --keyring-only (status=$status, output=$output, login=$(cat "$ko_dir/login"))"
  fi
  rm -f "$ko_dir/getty.d/lightxdm-autologin.conf"
  set +e
  output="$(env -u SUDO_USER TARGET_HOME= LOGIN_FILE="$ko_dir/login" OVERRIDE_DIR="$ko_dir/getty.d" POLKIT_RULE="$ko_dir/polkit.rules" DM_STATE_FILE="$ko_dir/dm" GNOME_SESSION_TYPE_DEST="$ko_dir/gnome-session-type.conf" unshare -r bash "$REPO_ROOT/uninstall.sh" --keyring-only 2>&1)"
  status=$?
  set -e
  if [[ $status -eq 0 && "$output" == *"To log in on TTY1 without a password, run: $CMD_AUTOLOGIN <user>"* ]]; then
    pass "uninstall.sh --keyring-only suggests enabling autologin when disabled"
  else
    fail "uninstall.sh --keyring-only autologin hint (status=$status, output=$output)"
  fi
  printf '[Service]\nExecStart=/usr/bin/agetty --autologin foreignuser tty1\n' >"$ko_dir/getty.d/00-foreign.conf"
  set +e
  output="$(env -u SUDO_USER TARGET_HOME= LOGIN_FILE="$ko_dir/login" OVERRIDE_DIR="$ko_dir/getty.d" POLKIT_RULE="$ko_dir/polkit.rules" DM_STATE_FILE="$ko_dir/dm" GNOME_SESSION_TYPE_DEST="$ko_dir/gnome-session-type.conf" unshare -r bash "$REPO_ROOT/uninstall.sh" --keyring-only 2>&1)"
  status=$?
  set -e
  rm -f "$ko_dir/getty.d/00-foreign.conf"
  if [[ $status -eq 0 && "$output" != *"enable-autologin.sh"* ]]; then
    pass "uninstall.sh --keyring-only omits autologin hint when a foreign drop-in enables autologin"
  else
    fail "uninstall.sh --keyring-only foreign autologin hint (status=$status, output=$output)"
  fi
  # A keyring line lightXDM did not add stays, with a warning: the backup, kept because of a later edit, has it too
  printf '#%%PAM-1.0\nauth       [default=ignore]   pam_kwallet5.so\n' >"$ko_dir/login.lightxdm.bak"
  { cat "$ko_dir/login.lightxdm.bak"; printf '# later edit\n'; } >"$ko_dir/login"
  set +e
  output="$(env -u SUDO_USER TARGET_HOME= LOGIN_FILE="$ko_dir/login" OVERRIDE_DIR="$ko_dir/getty.d" POLKIT_RULE="$ko_dir/polkit.rules" DM_STATE_FILE="$ko_dir/dm" unshare -r bash "$REPO_ROOT/uninstall.sh" --keyring-only 2>&1)"
  status=$?
  # The backup is still needed here: only the full uninstall says how to remove it.
  dry_output="$(env -u SUDO_USER TARGET_HOME= LOGIN_FILE="$ko_dir/login" OVERRIDE_DIR="$ko_dir/getty.d" POLKIT_RULE="$ko_dir/polkit.rules" DM_STATE_FILE="$ko_dir/dm" unshare -r bash "$REPO_ROOT/uninstall.sh" --keyring-only --dry-run 2>&1)"
  # Restoring an equal backup removes it; the run still knew that the line was there before.
  cp "$ko_dir/login.lightxdm.bak" "$ko_dir/login"
  restore_output="$(env -u SUDO_USER TARGET_HOME= LOGIN_FILE="$ko_dir/login" OVERRIDE_DIR="$ko_dir/getty.d" POLKIT_RULE="$ko_dir/polkit.rules" DM_STATE_FILE="$ko_dir/dm" unshare -r bash "$REPO_ROOT/uninstall.sh" --keyring-only 2>&1)"
  set -e
  if [[ $status -eq 0 && ! -e "$ko_dir/login.lightxdm.bak" && "$restore_output" == *"(lines lightXDM did not add)"* &&
    "$output" == *"still configures PAM keyring unlock (lines lightXDM did not add)"* &&
    "$dry_output" == *"would still configure PAM keyring unlock (lines lightXDM did not add)"* &&
    "$output$dry_output" != *"a new install leaves"* ]] && grep -q pam_kwallet5 "$ko_dir/login"; then
    pass "uninstall.sh --keyring-only warns about keyring lines it did not add and keeps them"
  else
    fail "uninstall.sh --keyring-only foreign keyring line (status=$status, output=$output, dry=$dry_output, restore=$restore_output)"
  fi
fi

# uninstall.sh removes keyring lines an install before 2026-11-03 added and restores its .lightxde backup
if [[ $can_unshare -eq 0 ]]; then
  skip "uninstall.sh old .lightxde backup (unshare -r unavailable)"
  skip "root uninstall without an owner record before and after shared rollback (unshare -r unavailable)"
else
  old_dir="$TMP_DIR/old_lightxde"
  mkdir -p "$old_dir/home"
  old_stock='#%PAM-1.0\nauth       include      system-local-login\n'
  old_keyring='auth       optional   pam_gnome_keyring.so auto_start\nsession    optional   pam_gnome_keyring.so auto_start\n'
  old_uninstall_env=(env -u SUDO_USER TARGET_HOME="$old_dir/home" LOGIN_FILE="$old_dir/login" OVERRIDE_DIR="$old_dir/getty.d" POLKIT_RULE="$old_dir/polkit.rules" DM_STATE_FILE="$old_dir/dm" GNOME_SESSION_TYPE_DEST="$old_dir/gnome-session-type.conf")
  printf %b "$old_stock" >"$old_dir/login.expected"
  for old_mode in full keyring-only; do
    printf %b "$old_stock$old_keyring" >"$old_dir/login"
    printf %b "$old_stock" >"$old_dir/login.lightxde.bak.1751000000"
    old_args=()
    [[ $old_mode == keyring-only ]] && old_args=(--keyring-only)
    set +e
    output="$("${old_uninstall_env[@]}" unshare -r bash "$REPO_ROOT/uninstall.sh" "${old_args[@]}" 2>&1)"
    status=$?
    set -e
    if [[ $status -eq 0 && "$output" == *"Restoring $old_dir/login from backup"* && "$output" != *"lines lightXDM did not add"* && ! -e "$old_dir/login.lightxde.bak.1751000000" ]] &&
      cmp -s "$old_dir/login" "$old_dir/login.expected"; then
      pass "uninstall.sh ($old_mode) removes old keyring lines and restores the .lightxde backup"
    else
      fail "uninstall.sh ($old_mode) old .lightxde backup (status=$status, output=$output, login=$(cat "$old_dir/login"))"
    fi
  done
  # With two old backups the oldest is the original; the newer one is left alone.
  printf %b "$old_stock$old_keyring" >"$old_dir/login"
  printf %b "$old_stock" >"$old_dir/login.lightxde.bak.1751000000"
  printf %b "$old_stock$old_keyring" >"$old_dir/login.lightxde.bak.1752000000"
  set +e
  output="$("${old_uninstall_env[@]}" unshare -r bash "$REPO_ROOT/uninstall.sh" --keyring-only 2>&1)"
  status=$?
  set -e
  if [[ $status -eq 0 && "$output" == *"Restoring $old_dir/login from backup"* && ! -e "$old_dir/login.lightxde.bak.1751000000" && -f "$old_dir/login.lightxde.bak.1752000000" ]] &&
    cmp -s "$old_dir/login" "$old_dir/login.expected"; then
    pass "uninstall.sh uses and removes the oldest .lightxde backup and leaves newer ones"
  else
    fail "uninstall.sh two .lightxde backups (status=$status, output=$output, login=$(cat "$old_dir/login"))"
  fi
  # After that uninstall the login file has no keyring lines, so a re-install must not adopt the
  # newer backup (it holds the old keyring lines) and uninstall must restore the original again.
  rm -f -- "$old_dir"/login.*.bak*
  printf %b "$old_stock" >"$old_dir/login"
  printf %b "$old_stock$old_keyring" >"$old_dir/login.lightxde.bak.1752000000"
  # shellcheck disable=SC2016  # expand inside the child shell
  old_pam_log="$(env LOGIN_FILE="$old_dir/login" bash -c 'source "$1/install.sh" && configure_pam xfce' bash "$REPO_ROOT" 2>&1)"
  old_fresh=0
  cmp -s "$old_dir/login.lightxdm.bak" "$old_dir/login.expected" && old_fresh=1
  set +e
  output="$("${old_uninstall_env[@]}" unshare -r bash "$REPO_ROOT/uninstall.sh" 2>&1)"
  status=$?
  set -e
  if [[ $status -eq 0 && $old_fresh -eq 1 && "$old_pam_log" != *"as the original"* && -f "$old_dir/login.lightxde.bak.1752000000" ]] &&
    cmp -s "$old_dir/login" "$old_dir/login.expected"; then
    pass "configure_pam skips a .lightxde backup once the login file has no old keyring lines"
  else
    fail "configure_pam adopted a newer .lightxde backup (status=$status, log=$old_pam_log, output=$output, login=$(cat "$old_dir/login"))"
  fi
  # A re-install over an old install adopts the .lightxde backup, so uninstall still restores the original.
  rm -f -- "$old_dir/login" "$old_dir"/login.*.bak*
  printf %b "$old_stock" >"$old_dir/login.lightxde.bak.1751000000"
  printf %b "$old_stock$PAM_KWALLET_AUTH\n$PAM_KWALLET_SESSION\n" >"$old_dir/login"
  # shellcheck disable=SC2016  # expand inside the child shell
  old_pam_log="$(env LOGIN_FILE="$old_dir/login" bash -c 'source "$1/install.sh" && configure_pam xfce' bash "$REPO_ROOT" 2>&1)"
  if cmp -s "$old_dir/login.lightxdm.bak" "$old_dir/login.expected" && ! grep -q pam_kwallet5 "$old_dir/login" &&
    [[ ! -e "$old_dir/login.lightxde.bak.1751000000" && "$old_pam_log" == *"Using $old_dir/login.lightxde.bak.1751000000 as the original"* ]]; then
    pass "configure_pam adopts the oldest .lightxde backup and removes the old install's KWallet lines"
  else
    fail "configure_pam adopt .lightxde backup (log=$old_pam_log, login=$(cat "$old_dir/login"))"
  fi

  # A sudo uninstall on an older machine must leave this account's home for a later cleanup.
  old_other_home="$old_dir/other-home"
  mkdir -p "$old_other_home"
  cp "$REPO_ROOT/dotfiles/.bash_profile" "$old_other_home/.bash_profile"
  cp "$REPO_ROOT/dotfiles/.xinitrc-xfce" "$old_other_home/.xinitrc"
  printf 'sddm.service\n' >"$old_dir/dm"
  old_ownerless_uninstall=("${old_uninstall_env[@]}" MACHINE_OWNER_FILE="$old_dir/owner-uid" TARGET_HOME="$old_other_home"
    SUDO_UID=1000 unshare -r bash "$REPO_ROOT/uninstall.sh")
  old_files=("$old_other_home/.bash_profile" "$old_other_home/.xinitrc" "$old_dir/login" "$old_dir/login.lightxdm.bak" "$old_dir/dm")
  old_hashes="$(sha256sum -- "${old_files[@]}")"
  : >"$STUB_LOG"
  status=0
  output="$("${old_ownerless_uninstall[@]}" 2>&1)" || status=$?
  if [[ $status -ne 0 && "$output" == *"$old_dir/owner-uid"* && "$output" == *"Shared login settings are still installed"* &&
    "$output" == *"unassigned"*"sudo $CMD_INSTALL --set-owner <user>"*"run the uninstall again"* &&
    "$(sha256sum -- "${old_files[@]}" 2>/dev/null)" == "$old_hashes" ]] && ! grep -q '^systemctl enable ' "$STUB_LOG"; then
    pass "root uninstall refuses unassigned shared login settings before changing the home, PAM or display managers"
  else
    fail "root uninstall with unassigned shared login settings (status=$status, output=$output, log=$(cat "$STUB_LOG"))"
  fi

  # The owner rolls back the shared settings from the original home.
  printf '1000\n' >"$old_dir/owner-uid"
  set +e
  output="$("${old_uninstall_env[@]}" MACHINE_OWNER_FILE="$old_dir/owner-uid" unshare -r bash "$REPO_ROOT/uninstall.sh" 2>&1)"
  status=$?
  set -e
  if [[ $status -eq 0 && "$output" == *"Restoring $old_dir/login from backup"* && "$output" != *"lines lightXDM did not add"* && ! -e "$old_dir/login.lightxde.bak.1751000000" ]] &&
    cmp -s "$old_dir/login" "$old_dir/login.expected"; then
    pass "uninstall.sh after a re-install over an old install restores the pre-lightXDM login file"
  else
    fail "uninstall.sh after re-install over old install (status=$status, output=$output, login=$(cat "$old_dir/login"))"
  fi

  : >"$STUB_LOG"
  status=0
  output="$("${old_ownerless_uninstall[@]}" 2>&1)" || status=$?
  if [[ $status -eq 0 && "$output" == *"Removing $old_other_home/.xinitrc"*"Home uninstall complete."* &&
    ! -e "$old_other_home/.bash_profile" && ! -e "$old_other_home/.xinitrc" && ! -e "$old_dir/owner-uid" &&
    ! -e "$old_dir/login.lightxdm.bak" && ! -e "$old_dir/dm" ]] && cmp -s "$old_dir/login" "$old_dir/login.expected" &&
    ! grep -q '^systemctl enable ' "$STUB_LOG"; then
    pass "root uninstall cleans the remaining home after the owner releases the shared login settings"
  else
    fail "root home-only uninstall after shared rollback (status=$status, output=$output, log=$(cat "$STUB_LOG"))"
  fi

  # Switching an older GNOME keyring install to Plasma removes the legacy auth line alongside the session line.
  rm -f -- "$old_dir/login" "$old_dir"/login.*.bak*
  printf %b "$old_stock" >"$old_dir/login.lightxde.bak.1751000000"
  printf %b "$old_stock$old_keyring" >"$old_dir/login"
  # shellcheck disable=SC2016  # expand inside the child shell
  old_pam_log="$(env LOGIN_FILE="$old_dir/login" bash -c 'source "$1/install.sh" && configure_pam plasma' bash "$REPO_ROOT" 2>&1)"
  if cmp -s "$old_dir/login.lightxdm.bak" "$old_dir/login.expected" &&
    ! grep -q pam_gnome_keyring "$old_dir/login" &&
    grep -Fxq -- "$PAM_KWALLET_AUTH" "$old_dir/login" &&
    grep -Fxq -- "$PAM_KWALLET_SESSION" "$old_dir/login"; then
    pass "configure_pam plasma removes the legacy GNOME keyring auth line and adds KWallet lines"
  else
    fail "configure_pam plasma legacy GNOME keyring auth line (log=$old_pam_log, login=$(cat "$old_dir/login"))"
  fi
  # Staying on GNOME Keyring replaces the legacy auth line with the current one, as the preview says.
  rm -f -- "$old_dir/login" "$old_dir"/login.*.bak*
  printf %b "$old_stock" >"$old_dir/login.lightxde.bak.1751000000"
  printf %b "$old_stock$old_keyring" >"$old_dir/login"
  # shellcheck disable=SC2016  # expand inside the child shell
  old_preview="$(env LOGIN_FILE="$old_dir/login" bash -c 'source "$1/install.sh" && configure_pam gnome 1' bash "$REPO_ROOT" 2>&1)"
  # shellcheck disable=SC2016  # expand inside the child shell
  old_pam_log="$(env LOGIN_FILE="$old_dir/login" bash -c 'source "$1/install.sh" && configure_pam gnome' bash "$REPO_ROOT" 2>&1)"
  if grep -Fxq -- "  remove: auth       optional   pam_gnome_keyring.so auto_start" <<<"$old_preview" &&
    grep -Fxq -- "$PAM_GNOME_KEYRING_AUTH" <<<"$old_preview"; then
    pass "the GNOME preview over the legacy auth line lists its removal and the current auth line"
  else
    fail "configure_pam gnome preview of the legacy auth line refresh (preview=$old_preview)"
  fi
  if ! grep -Fxq -- "auth       optional   pam_gnome_keyring.so auto_start" "$old_dir/login" &&
    [[ "$(grep -Fxc -- "$PAM_GNOME_KEYRING_AUTH" "$old_dir/login")" -eq 1 &&
      "$(grep -Fxc -- "$PAM_GNOME_KEYRING_SESSION" "$old_dir/login")" -eq 1 ]] &&
    cmp -s "$old_dir/login.lightxdm.bak" "$old_dir/login.expected"; then
    pass "configure_pam gnome replaces the legacy GNOME keyring auth line with the current one"
  else
    fail "configure_pam gnome legacy auth line refresh (log=$old_pam_log, login=$(cat "$old_dir/login"))"
  fi
  # A legacy-looking line the original login file already had is the user's: it stays.
  rm -f -- "$old_dir/login" "$old_dir"/login.*.bak*
  printf %b "$old_stock$old_keyring" >"$old_dir/login.lightxdm.bak"
  printf %b "$old_stock$old_keyring" >"$old_dir/login"
  # shellcheck disable=SC2016  # expand inside the child shell
  old_pam_log="$(env LOGIN_FILE="$old_dir/login" bash -c 'source "$1/install.sh" && configure_pam gnome' bash "$REPO_ROOT" 2>&1)"
  if grep -Fxq -- "auth       optional   pam_gnome_keyring.so auto_start" "$old_dir/login" &&
    cmp -s "$old_dir/login" "$old_dir/login.lightxdm.bak"; then
    pass "configure_pam keeps a legacy-looking keyring line that the original login file already had"
  else
    fail "configure_pam user's own legacy-looking line (log=$old_pam_log, login=$(cat "$old_dir/login"))"
  fi
  # An existing .lightxdm.bak wins; the .lightxde backup is not moved.
  rm -f -- "$old_dir/login" "$old_dir"/login.*.bak*
  printf %b "$old_stock" >"$old_dir/login.lightxdm.bak"
  printf %b "$old_stock$old_keyring" >"$old_dir/login.lightxde.bak.1751000000"
  printf %b "$old_stock$old_keyring" >"$old_dir/login"
  # shellcheck disable=SC2016  # expand inside the child shell
  env LOGIN_FILE="$old_dir/login" bash -c 'source "$1/install.sh" && configure_pam xfce' bash "$REPO_ROOT" >/dev/null 2>&1 || true
  if [[ -f "$old_dir/login.lightxde.bak.1751000000" ]] && cmp -s "$old_dir/login.lightxdm.bak" "$old_dir/login.expected"; then
    pass "configure_pam leaves .lightxde backups alone when .lightxdm.bak exists"
  else
    fail "configure_pam moved a .lightxde backup despite .lightxdm.bak ($(ls "$old_dir"))"
  fi
  # configure_gnome_session_type adopts the .lightxde backup too, before it backs up the login file.
  rm -f -- "$old_dir/login" "$old_dir"/login.*.bak*
  printf %b "$old_stock" >"$old_dir/login.lightxde.bak.1751000000"
  printf %b "${old_stock}session    include      system-local-login\n$old_keyring" >"$old_dir/login"
  # shellcheck disable=SC2016  # expand inside the child shell
  old_pam_log="$(env LOGIN_FILE="$old_dir/login" GNOME_SESSION_TYPE_DEST="$old_dir/gnome-session-type.conf" bash -c 'source "$1/install.sh" && configure_gnome_session_type gnome old-user' bash "$REPO_ROOT" 2>&1)"
  if cmp -s "$old_dir/login.lightxdm.bak" "$old_dir/login.expected" && [[ ! -e "$old_dir/login.lightxde.bak.1751000000" &&
    "$old_pam_log" == *"Using $old_dir/login.lightxde.bak.1751000000 as the original"* ]]; then
    pass "configure_gnome_session_type adopts the oldest .lightxde backup"
  else
    fail "configure_gnome_session_type adopt .lightxde backup (log=$old_pam_log, $(ls "$old_dir"))"
  fi
  rm -rf -- "$old_dir"
fi

# uninstall.sh warns about an autologin drop-in it did not write
if [[ $can_unshare -eq 0 ]]; then
  skip "uninstall.sh warns about remaining autologin drop-ins (unshare -r unavailable)"
else
  ua_dir="$TMP_DIR/uninstall_autologin_warn"
  mkdir -p "$ua_dir/getty.d" "$ua_dir/home"
  # shellcheck disable=SC2016  # $TERM is literal systemd syntax
  printf '[Service]\nExecStart=\nExecStart=-/usr/bin/agetty --autologin someone --noclear %%I $TERM\n' >"$ua_dir/getty.d/lightxdm-autologin.conf"
  cp "$ua_dir/getty.d/lightxdm-autologin.conf" "$ua_dir/getty.d/zz-local.conf"
  printf '[Service]\nTTYVTDisallocate=no\n' >"$ua_dir/getty.d/plain.conf"
  set +e
  output="$(env TARGET_HOME="$ua_dir/home" LOGIN_FILE="$ua_dir/login" OVERRIDE_DIR="$ua_dir/getty.d" POLKIT_RULE="$ua_dir/polkit" DM_STATE_FILE="$ua_dir/dm" unshare -r bash "$REPO_ROOT/uninstall.sh" 2>&1)"
  status=$?
  set -e
  if [[ $status -eq 0 && ! -e "$ua_dir/getty.d/lightxdm-autologin.conf" && "$output" == *"Warning: $ua_dir/getty.d/zz-local.conf still enables autologin."* &&
    "$output" != *"plain.conf"* ]]; then
    pass "uninstall.sh warns by name about an autologin drop-in it did not write"
  else
    fail "uninstall.sh remaining autologin warning (status=$status, output=$output)"
  fi
fi


# uninstall.sh removes the respawn guard's startx-attempts state without following symlinks
if [[ $can_unshare -eq 0 ]]; then
  skip "uninstall.sh removes startx-attempts state (unshare -r unavailable)"
else
  sa_dir="$TMP_DIR/startx_attempts_cleanup"
  for sa_case in plain empty symlink nonempty; do
    sa_home="$sa_dir/$sa_case/home"
    mkdir -p "$sa_home/.local/state/lightxdm"
    sa_state="$sa_home/.local/state/lightxdm/startx-attempts"
    case "$sa_case" in
      plain) printf '1\n' >"$sa_state" ;;
      symlink)
        printf 'keep\n' >"$sa_dir/$sa_case/target"
        ln -s "$sa_dir/$sa_case/target" "$sa_state"
        ;;
      nonempty)
        printf '1\n' >"$sa_state"
        printf 'other\n' >"$sa_home/.local/state/lightxdm/other"
        ;;
    esac
    set +e
    output="$(env TARGET_HOME="$sa_home" LOGIN_FILE="$sa_dir/$sa_case/login" OVERRIDE_DIR="$sa_dir/$sa_case/getty.d" POLKIT_RULE="$sa_dir/$sa_case/polkit" DM_STATE_FILE="$sa_dir/$sa_case/dm/state" unshare -r bash "$REPO_ROOT/uninstall.sh" 2>&1)"
    status=$?
    set -e
    case "$sa_case" in
      plain | empty) [[ $status -eq 0 && ! -e "$sa_state" && ! -e "$sa_home/.local/state/lightxdm" ]] ;;
      symlink) [[ $status -eq 0 && -L "$sa_state" && "$(cat "$sa_dir/$sa_case/target")" == keep ]] ;;
      nonempty) [[ $status -eq 0 && ! -e "$sa_state" && -f "$sa_home/.local/state/lightxdm/other" ]] ;;
    esac && sa_ok=1 || sa_ok=0
    if [[ $sa_ok -eq 1 ]]; then
      pass "uninstall.sh startx-attempts cleanup ($sa_case)"
    else
      fail "uninstall.sh startx-attempts cleanup ($sa_case, status=$status, output=$output)"
    fi
  done
fi

# Case 75: --help states how X11 desktops and all three Wayland desktops start
help_wl_out="$(HOME="$help_home" bash "$REPO_ROOT/install.sh" --help 2>&1)"
if [[ "$help_wl_out" == *"X11 desktops start with startx and Plasma, GNOME and Budgie start on Wayland."* &&
  "$help_wl_out" == *"plasma gnome xfce lxqt lxde mate cinnamon budgie i3"* &&
  "$help_wl_out" == *".wayland-session-<id> for Plasma, GNOME and Budgie"* ]]; then
  pass "install.sh --help documents X11 startx and Plasma, GNOME and Budgie Wayland startup"
else
  fail "install.sh --help Wayland description (output=$help_wl_out)"
fi

# Case 76: check_session_commands validates Wayland templates' absolute exec paths without requiring startx
wl_chk_dir="$TMP_DIR/wayland_check_cmd"
wl_chk_nostartx_bin="$wl_chk_dir/nostartx_bin"
mkdir -p "$wl_chk_dir/bin" "$wl_chk_nostartx_bin"
for wl_tool in bash grep tail; do
  ln -sf "$(command -v "$wl_tool")" "$wl_chk_nostartx_bin/$wl_tool"
done

printf '#!/bin/bash\nexit 0\n' >"$wl_chk_dir/bin/plasma-dbus-run-session-if-needed"
cp "$wl_chk_dir/bin/plasma-dbus-run-session-if-needed" "$wl_chk_dir/bin/compositor"
chmod 755 "$wl_chk_dir/bin/plasma-dbus-run-session-if-needed" "$wl_chk_dir/bin/compositor"
printf '#!/bin/bash\nexit 0\n' >"$wl_chk_dir/bin/nonexec"
chmod 644 "$wl_chk_dir/bin/nonexec"
mkdir -p "$wl_chk_dir/bin/adir" "$wl_chk_dir/missing_dir" "$wl_chk_dir/nonexec_dir" "$wl_chk_dir/isdir_dir"

printf '#!/bin/bash\nexec %s %s\n' "$wl_chk_dir/bin/plasma-dbus-run-session-if-needed" "$wl_chk_dir/bin/compositor" >"$wl_chk_dir/.wayland-session-plasma"
printf '#!/bin/bash\nexec %s %s\n' "$wl_chk_dir/bin/plasma-dbus-run-session-if-needed" "$wl_chk_dir/bin/missing-plasma" >"$wl_chk_dir/missing_dir/.wayland-session-plasma"
printf '#!/bin/bash\nexec %s\n' "$wl_chk_dir/bin/nonexec" >"$wl_chk_dir/nonexec_dir/.wayland-session-plasma"
printf '#!/bin/bash\nexec %s\n' "$wl_chk_dir/bin/adir" >"$wl_chk_dir/isdir_dir/.wayland-session-plasma"
printf '#!/bin/bash\nexec %s --arg\n' "$wl_chk_dir/bin/compositor" >"$wl_chk_dir/.wayland-session-sway"
printf '#!/bin/bash\nexec %s\n' "$wl_chk_dir/bin/missing-sway" >"$wl_chk_dir/.wayland-session-sway-bad"

set +e
wl_ok_out="$(
  SESSION_ROOT="" PATH="$wl_chk_nostartx_bin" check_session_commands "$wl_chk_dir/.wayland-session-plasma" 2>&1
)"
wl_ok_st=$?
wl_bundled_ok_out="$(
  SESSION_ROOT="$SESSION_ROOT" PATH="$wl_chk_nostartx_bin" check_session_commands "$REPO_ROOT/dotfiles/.wayland-session-plasma" 2>&1
)"
wl_bundled_ok_st=$?
wl_custom_ok_out="$(
  SESSION_ROOT="" PATH="$wl_chk_nostartx_bin" check_session_commands "$wl_chk_dir/.wayland-session-sway" 2>&1
)"
wl_custom_ok_st=$?
wl_miss_out="$(
  SESSION_ROOT="" PATH="$wl_chk_nostartx_bin" check_session_commands "$wl_chk_dir/missing_dir/.wayland-session-plasma" 2>&1
)"
wl_miss_st=$?
wl_nonexec_out="$(
  SESSION_ROOT="" PATH="$wl_chk_nostartx_bin" check_session_commands "$wl_chk_dir/nonexec_dir/.wayland-session-plasma" 2>&1
)"
wl_nonexec_st=$?
wl_isdir_out="$(
  SESSION_ROOT="" PATH="$wl_chk_nostartx_bin" check_session_commands "$wl_chk_dir/isdir_dir/.wayland-session-plasma" 2>&1
)"
wl_isdir_st=$?
wl_generic_out="$(
  SESSION_ROOT="" PATH="$wl_chk_nostartx_bin" check_session_commands "$wl_chk_dir/.wayland-session-sway-bad" 2>&1
)"
wl_generic_st=$?
set -e

if [[ $wl_ok_st -eq 0 && -z "$wl_ok_out" &&
  $wl_bundled_ok_st -eq 0 && -z "$wl_bundled_ok_out" &&
  $wl_custom_ok_st -eq 0 && -z "$wl_custom_ok_out" ]]; then
  pass "check_session_commands accepts Wayland templates whose absolute exec paths exist without startx on PATH"
else
  fail "check_session_commands Wayland valid (ok=$wl_ok_st:$wl_ok_out | bundled=$wl_bundled_ok_st:$wl_bundled_ok_out | custom=$wl_custom_ok_st:$wl_custom_ok_out)"
fi

if [[ $wl_miss_st -eq 1 &&
  "$wl_miss_out" == *"Missing command: $wl_chk_dir/bin/missing-plasma (normally provided by plasma-workspace). Install plasma-desktop and re-run."* &&
  $wl_nonexec_st -eq 1 &&
  "$wl_nonexec_out" == *"Missing command: $wl_chk_dir/bin/nonexec (normally provided by plasma-workspace). Install plasma-desktop and re-run."* &&
  $wl_isdir_st -eq 1 &&
  "$wl_isdir_out" == *"Missing command: $wl_chk_dir/bin/adir (normally provided by plasma-workspace). Install plasma-desktop and re-run."* &&
  $wl_generic_st -eq 1 &&
  "$wl_generic_out" == *"Missing command: $wl_chk_dir/bin/missing-sway"* &&
  "$wl_generic_out" != *"plasma-workspace"* ]]; then
  pass "check_session_commands rejects missing, non-executable, or directory Wayland exec paths with plasma and generic messages"
else
  fail "check_session_commands Wayland rejection (miss=$wl_miss_st:$wl_miss_out | nonexec=$wl_nonexec_st:$wl_nonexec_out | dir=$wl_isdir_st:$wl_isdir_out | gen=$wl_generic_st:$wl_generic_out)"
fi

printf '#!/bin/bash\nexec compositor -C %s\n' "$wl_chk_dir/bin/adir" >"$wl_chk_dir/.wayland-session-labwc"
printf '#!/bin/bash\nexec %s %s\n' "$wl_chk_nostartx_bin/bash" "$wl_chk_dir/bin/nonexec" >"$wl_chk_dir/.wayland-session-script"
printf '#!/bin/bash\nexec %s -c x\n' "$wl_chk_dir/bin/missing-sway" >"$wl_chk_dir/.wayland-session-sway-opt-bad"

set +e
wl_opt_dir_out="$(
  SESSION_ROOT="" PATH="$wl_chk_dir/bin:$wl_chk_nostartx_bin" check_session_commands "$wl_chk_dir/.wayland-session-labwc" 2>&1
)"
wl_opt_dir_st=$?
wl_opt_file_out="$(
  SESSION_ROOT="" PATH="$wl_chk_nostartx_bin" check_session_commands "$wl_chk_dir/.wayland-session-script" 2>&1
)"
wl_opt_file_st=$?
wl_opt_miss_out="$(
  SESSION_ROOT="" PATH="$wl_chk_nostartx_bin" check_session_commands "$wl_chk_dir/.wayland-session-sway-opt-bad" 2>&1
)"
wl_opt_miss_st=$?
set -e

if [[ $wl_opt_dir_st -eq 0 && -z "$wl_opt_dir_out" &&
  $wl_opt_file_st -eq 0 && -z "$wl_opt_file_out" &&
  $wl_opt_miss_st -eq 1 &&
  "$wl_opt_miss_out" == *"Missing command: $wl_chk_dir/bin/missing-sway"* ]]; then
  pass "check_session_commands accepts a readable non-executable script passed to an interpreter and checks the Wayland program"
else
  fail "check_session_commands Wayland option arguments (dir=$wl_opt_dir_st:$wl_opt_dir_out | file=$wl_opt_file_st:$wl_opt_file_out | miss=$wl_opt_miss_st:$wl_opt_miss_out)"
fi

for wl_check_spec in "gnome|/usr/bin/gnome-session|gnome-session" "budgie|/usr/bin/startbudgielabwc|budgie-desktop"; do
  IFS='|' read -r wl_check_de wl_check_command wl_check_package <<<"$wl_check_spec"
  set +e
  wl_check_ok_out="$(SESSION_ROOT="$SESSION_ROOT" PATH="$wl_chk_nostartx_bin" check_session_commands "$REPO_ROOT/dotfiles/.wayland-session-$wl_check_de" 2>&1)"
  wl_check_ok_st=$?
  wl_check_miss_out="$(SESSION_ROOT="$wl_chk_dir/empty_root" PATH="$wl_chk_nostartx_bin" check_session_commands "$REPO_ROOT/dotfiles/.wayland-session-$wl_check_de" 2>&1)"
  wl_check_miss_st=$?
  set -e
  if [[ $wl_check_ok_st -eq 0 && -z "$wl_check_ok_out" && $wl_check_miss_st -eq 1 &&
    "$wl_check_miss_out" == "=> Missing command: $wl_check_command (normally provided by $wl_check_package). Install $wl_check_package and re-run." ]]; then
    pass "check_session_commands checks $wl_check_de absolute exec path without startx and names $wl_check_package when missing"
  else
    fail "check_session_commands $wl_check_de (ok=$wl_check_ok_st:$wl_check_ok_out, missing=$wl_check_miss_st:$wl_check_miss_out)"
  fi

  : >"$STUB_LOG"
  set +e
  output="$(SESSION_ROOT="$wl_chk_dir/empty_root" run_main_with_stubs "$sudo_pw_dir" --no-packages --de "$wl_check_de" 2>&1)"
  status=$?
  set -e
  if [[ $status -eq 1 && "$(cat "$STUB_LOG")" == "sudo -v" &&
    "$output" == *"Missing command: $wl_check_command (normally provided by $wl_check_package)."* &&
    "$output" == *"Install stopped during check_session_commands; already done: none"* &&
    "$output" != *"lightXDM install complete!"* ]]; then
    pass "main --no-packages --de $wl_check_de stops before configuration when its session command is missing"
  else
    fail "main missing $wl_check_de session command (status=$status, log=$(cat "$STUB_LOG"), output=$output)"
  fi
done

# The installed ~/.wayland-session names no desktop: the programs of the bundled templates still name their package, with
# the wrapper of Plasma there or not, and any other program keeps the generic text.
mkdir -p "$wl_chk_dir/installed" "$wl_chk_dir/wrapper_root/usr/lib"
cp "$wl_chk_dir/bin/compositor" "$wl_chk_dir/wrapper_root/usr/lib/plasma-dbus-run-session-if-needed"
wl_inst_report=""
for wl_check_spec in "plasma|empty_root|/usr/lib/plasma-dbus-run-session-if-needed (normally provided by plasma-workspace). Install plasma-desktop and re-run." \
  "plasma|wrapper_root|/usr/bin/startplasma-wayland (normally provided by plasma-workspace). Install plasma-desktop and re-run." \
  "gnome|empty_root|/usr/bin/gnome-session (normally provided by gnome-session). Install gnome-session and re-run." \
  "budgie|empty_root|/usr/bin/startbudgielabwc (normally provided by budgie-desktop). Install budgie-desktop and re-run." \
  "custom|empty_root|/usr/bin/sway. Install your session and ensure /usr/bin/sway exists and is executable, then re-run."; do
  IFS='|' read -r wl_check_de wl_check_root wl_check_want <<<"$wl_check_spec"
  if [[ "$wl_check_de" == custom ]]; then
    printf '#!/bin/bash\nexec /usr/bin/sway\n' >"$wl_chk_dir/installed/.wayland-session"
  else
    cp "$REPO_ROOT/dotfiles/.wayland-session-$wl_check_de" "$wl_chk_dir/installed/.wayland-session"
  fi
  wl_inst_out="$(SESSION_ROOT="$wl_chk_dir/$wl_check_root" PATH="$wl_chk_nostartx_bin" check_session_commands "$wl_chk_dir/installed/.wayland-session" 2>&1)" || true
  [[ "$wl_inst_out" == "=> Missing command: $wl_check_want" ]] || wl_inst_report+=" $wl_check_de/$wl_check_root: [$wl_inst_out];"
done
if [[ -z "$wl_inst_report" ]]; then
  pass "check_session_commands names the package of a bundled session's missing program for the installed ~/.wayland-session too"
else
  fail "check_session_commands installed ~/.wayland-session:$wl_inst_report"
fi

# Standalone CLI tests for enable-autologin.sh --disable --require-password.
autologin_require_password_case() (
  local root="$TMP_DIR/autologin_require_password" bin="$TMP_DIR/autologin_require_password/bin"
  local out_f="$TMP_DIR/autologin_require_password/stdout" err_f="$TMP_DIR/autologin_require_password/stderr"
  local owner_uid="$((EUID == 0 ? 1000 : EUID))"
  local owner_file="$root/etc/lightxdm/owner-uid"
  local out="" err="" rc=0 log_lines=""
  local case_dir="" dropins="" log="" fragment="/usr/lib/systemd/system/getty@.service"
  local cat_file="" foreign="" template="" env_dropin="" wrapper=""
  local bad_combo="" bad_raw=""
  local show_cmd="show --all --property=LoadState,FragmentPath,DropInPaths,ExecStart getty@tty1.service"
  local -a root_runner=() bad_argv=()
  rm -rf -- "$root"
  mkdir -p "$bin" "${owner_file%/*}" "$root/run"
  chmod 755 "${owner_file%/*}"
  printf '%s\n' "$owner_uid" >"$owner_file"
  chmod 644 "$owner_file"

  cat >"$bin/systemctl" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"${RP_SYSCTL_LOG:?}"
case "${1:-}" in
  daemon-reload)
    exit "${RP_RELOAD_RC:-0}"
    ;;
  show)
    if [[ -n "${RP_SHOW_RAW+x}" ]]; then
      printf '%s' "$RP_SHOW_RAW"
      exit "${RP_SHOW_RC:-0}"
    fi
    printf 'LoadState=%s\nFragmentPath=%s\nDropInPaths=%s\n' \
      "${RP_LOAD_STATE:-loaded}" "${RP_FRAGMENT:-/usr/lib/systemd/system/getty@.service}" "${RP_DROPINS:-}"
    if [[ -n "${RP_EXEC+x}" ]]; then
      if [[ -n "$RP_EXEC" ]]; then
        printf 'ExecStart={ path=%s ; argv[]=%s ; ignore_errors=yes ; start_time=[n/a] ; stop_time=[n/a] ; pid=0 ; code=(null) ; status=0/0 }\n' \
          "${RP_EXEC%% *}" "$RP_EXEC"
      else
        echo 'ExecStart='
      fi
    fi
    exit "${RP_SHOW_RC:-0}"
    ;;
  cat)
    if [[ "${RP_CAT_RC:-0}" -ne 0 ]]; then
      exit "$RP_CAT_RC"
    fi
    [[ -n "${RP_CAT:-}" && -f "$RP_CAT" ]] && cat -- "$RP_CAT"
    exit 0
    ;;
esac
exit 1
EOF
  chmod +x "$bin/systemctl"

  if [[ $EUID -eq 0 ]]; then
    root_runner=(bash "$REPO_ROOT/enable-autologin.sh")
  elif [[ $can_unshare -eq 1 ]]; then
    root_runner=(unshare -r bash "$REPO_ROOT/enable-autologin.sh")
  else
    mkdir -p "$root/sim"
    sed 's/EUID -ne 0/EUID -lt 0/g' "$REPO_ROOT/enable-autologin.sh" >"$root/sim/enable-autologin.sh"
    ln -s "$REPO_ROOT/lib" "$root/sim/lib"
    root_runner=(bash "$root/sim/enable-autologin.sh")
  fi

  run_rp() {
    local mode="$1" override_dir="$2" login_file="$3" run_dir="$4" sys_log="$5"
    shift 5
    : >"$sys_log"
    : >"$out_f"
    : >"$err_f"
    rc=0
    if [[ "$mode" == root ]]; then
      env -u SHELLOPTS -u SUDO_USER SUDO_UID="$owner_uid" \
        PATH="$bin:$STUB_BIN:$PATH" \
        MACHINE_OWNER_FILE="$owner_file" \
        OVERRIDE_DIR="$override_dir" \
        LOGIN_FILE="$login_file" \
        SYSTEMD_RUN_DIR="$run_dir" \
        RP_SYSCTL_LOG="$sys_log" \
        "${root_runner[@]}" "$@" >"$out_f" 2>"$err_f" || rc=$?
    else
      env -u SHELLOPTS -u SUDO_USER -u SUDO_UID \
        PATH="$bin:$STUB_BIN:$PATH" \
        MACHINE_OWNER_FILE="$owner_file" \
        OVERRIDE_DIR="$override_dir" \
        LOGIN_FILE="$login_file" \
        SYSTEMD_RUN_DIR="$run_dir" \
        RP_SYSCTL_LOG="$sys_log" \
        bash "$REPO_ROOT/enable-autologin.sh" "$@" >"$out_f" 2>"$err_f" || rc=$?
    fi
    out="$(<"$out_f")"
    err="$(<"$err_f")"
    log_lines="$(<"$sys_log")"
  }

  # 1. Invalid argument combinations are rejected before root checks without touching drop-ins or systemctl.
  case_dir="$root/invalid_args"
  dropins="$case_dir/getty.d"
  log="$case_dir/systemctl.log"
  mkdir -p "$dropins"
  printf '#%%PAM-1.0\n' >"$case_dir/login"
  # shellcheck disable=SC2016  # systemd expands $TERM.
  printf '%s\n' '[Service]' 'ExecStart=' 'ExecStart=-/usr/bin/agetty --autologin testuser --noclear %I $TERM' >"$dropins/lightxdm-autologin.conf"

  run_rp user "$dropins" "$case_dir/login" "$root/run" "$log" --require-password
  if [[ $rc -ne 1 || -n "$out" || "$err" != "=> Give only --disable, or --disable --require-password. See $CMD_AUTOLOGIN --help" ||
    ! -f "$dropins/lightxdm-autologin.conf" || -n "$log_lines" ]]; then
    echo "arg --require-password alone: rc=$rc out=$out err=$err log=$log_lines"
    return 1
  fi
  for bad_combo in \
    "--require-password --disable" \
    "--disable --require-password extra" \
    "--disable --unknown" \
    "testuser --require-password" \
    "--status --require-password" \
    "--disable --require-password --status" \
    "--disable --require-password --json"; do
    read -r -a bad_argv <<<"$bad_combo"
    run_rp user "$dropins" "$case_dir/login" "$root/run" "$log" "${bad_argv[@]}"
    if [[ $rc -ne 1 || -n "$out" || "$err" != "=> "*". See $CMD_AUTOLOGIN --help" || "$err" == *$'\n'* ||
      ( "$bad_combo" == *"--json"* && "$err" != *"--json requires --status."* ) ||
      ! -f "$dropins/lightxdm-autologin.conf" || -n "$log_lines" ]]; then
      echo "bad combo '$bad_combo': rc=$rc out=$out err=$err log=$log_lines"
      return 1
    fi
  done

  # 2. Non-root refusal leaves drop-ins untouched and never calls systemctl.
  if [[ $EUID -ne 0 ]]; then
    run_rp user "$dropins" "$case_dir/login" "$root/run" "$log" --disable --require-password
    if [[ $rc -ne 1 || -n "$out" || "$err" != "Please run as root (with sudo)." || ! -f "$dropins/lightxdm-autologin.conf" || -n "$log_lines" ]]; then
      echo "non-root refusal: rc=$rc out=$out err=$err log=$log_lines"
      return 1
    fi
  fi

  # Non-owner root refusal leaves drop-ins untouched and never calls systemctl.
  printf '%s\n' "$((owner_uid + 1))" >"$owner_file"
  run_rp root "$dropins" "$case_dir/login" "$root/run" "$log" --disable --require-password
  printf '%s\n' "$owner_uid" >"$owner_file"
  if [[ $rc -ne 1 || "$err" != *"Shared login changes require the owner."* ||
    ! -f "$dropins/lightxdm-autologin.conf" || -n "$log_lines" ]]; then
    echo "non-owner refusal: rc=$rc out=$out err=$err log=$log_lines"
    return 1
  fi

  # 3. Loaded password agetty succeeds (removing managed/legacy drop-ins) and retries cleanly when no drop-in remained.
  case_dir="$root/password_ok"
  dropins="$case_dir/getty.d"
  log="$case_dir/systemctl.log"
  mkdir -p "$dropins"
  printf '#%%PAM-1.0\n' >"$case_dir/login"
  # shellcheck disable=SC2016  # systemd expands $TERM.
  printf '%s\n' '[Service]' 'ExecStart=' 'ExecStart=-/usr/bin/agetty --autologin testuser --noclear %I $TERM' >"$dropins/lightxdm-autologin.conf"
  # shellcheck disable=SC2016  # systemd expands $TERM.
  printf '%s\n' '[Service]' 'ExecStart=' 'ExecStart=-/usr/bin/agetty --autologin legacy --noclear %I $TERM' >"$dropins/override.conf"

  # shellcheck disable=SC2016  # systemd argv contains literal \u and ${TERM}.
  RP_EXEC='/sbin/agetty -o -p -- \u --noclear - ${TERM}' RP_FRAGMENT="$fragment" \
    run_rp root "$dropins" "$case_dir/login" "$root/run" "$log" --disable --require-password
  if [[ $rc -ne 0 || -n "$err" || "$out" != *"Disabling TTY1 autologin..."* ||
    "$out" != *"Removing autologin drop-in..."* || "$out" != *"Removing legacy autologin override..."* ||
    -e "$dropins/lightxdm-autologin.conf" || -e "$dropins/override.conf" ||
    "$log_lines" != "daemon-reload"$'\n'"$show_cmd" ]]; then
    echo "password ok initial: rc=$rc out=$out err=$err log=$log_lines"
    return 1
  fi

  # Retry with no managed drop-in left and a non-lightXDM override.conf that must stay intact.
  printf '[Service]\nTTYVTDisallocate=no\n' >"$dropins/override.conf"
  RP_EXEC='/usr/bin/agetty --keep-baud 115200,38400 tty1 linux' RP_FRAGMENT="$fragment" \
    run_rp root "$dropins" "$case_dir/login" "$root/run" "$log" --disable --require-password
  if [[ $rc -ne 0 || -n "$err" || "$out" != *"Disabling TTY1 autologin..."* ||
    "$out" == *"Removing autologin drop-in..."* ||
    "$out" != *"Keeping $dropins/override.conf (not written by lightXDM)."* ||
    ! -f "$dropins/override.conf" ||
    "$log_lines" != "daemon-reload"$'\n'"$show_cmd" ]]; then
    echo "password ok retry: rc=$rc out=$out err=$err log=$log_lines"
    return 1
  fi

  # The unit of systemd 263 names agetty without its folder. A program that only ends in that name is another one.
  local bare_rc=0 bare_exec=""
  # shellcheck disable=SC2016  # systemd argv contains literal ${TERM}.
  for bare_exec in 'agetty --noreset --noclear - ${TERM}' 'my-agetty --noreset --noclear - ${TERM}'; do
    RP_EXEC="$bare_exec" RP_FRAGMENT="$fragment" \
      run_rp root "$dropins" "$case_dir/login" "$root/run" "$log" --disable --require-password
    if [[ $rc -ne $bare_rc || ( $rc -eq 0 && -n "$err" ) ]]; then
      echo "password with a bare program name ($bare_exec): rc=$rc out=$out err=$err log=$log_lines"
      return 1
    fi
    bare_rc=1
  done

  # 4. Remaining foreign autologin drop-in fails with "ExecStart is set in ..." attribution (and falls back when cat fails).
  case_dir="$root/foreign_autologin"
  dropins="$case_dir/getty.d"
  log="$case_dir/systemctl.log"
  foreign="$dropins/90-foreign.conf"
  env_dropin="$dropins/95-env.conf"
  template="$case_dir/getty@.service.d/20-admin login.conf"
  cat_file="$case_dir/getty.cat"
  mkdir -p "$dropins" "${template%/*}"
  printf '#%%PAM-1.0\n' >"$case_dir/login"
  # shellcheck disable=SC2016  # systemd expands $TERM.
  printf '%s\n' '[Service]' 'ExecStart=' 'ExecStart=-/usr/bin/agetty --autologin testuser --noclear %I $TERM' >"$dropins/lightxdm-autologin.conf"
  # shellcheck disable=SC2016  # systemd expands $TERM.
  printf '%s\n' '[Service]' 'ExecStart=' 'ExecStart=-/usr/bin/agetty --autologin admin --noclear tty1 $TERM' >"$foreign"
  cat >"$env_dropin" <<'EOF'
[Service]
Environment=LANG=C \
  ExecStart=ignored
EOF
  {
    printf '# %s\n' "$foreign"
    cat -- "$foreign"
    printf '# %s\n' "$env_dropin"
    cat -- "$env_dropin"
  } >"$cat_file"

  # shellcheck disable=SC2016  # systemd expands $TERM.
  RP_EXEC='/usr/bin/agetty --autologin admin --noclear tty1 $TERM' RP_FRAGMENT="$fragment" \
    RP_DROPINS="$foreign $env_dropin" RP_CAT="$cat_file" \
    run_rp root "$dropins" "$case_dir/login" "$root/run" "$log" --disable --require-password
  if [[ $rc -ne 1 || -e "$dropins/lightxdm-autologin.conf" || ! -f "$foreign" ||
    "$err" != *"Error: The effective ExecStart of getty@tty1.service still enables autologin."* ||
    "$err" != *"ExecStart is set in $foreign"* ||
    "$err" == *"$env_dropin"* || "$err" == *"Unit file:"* || "$err" == *"Applicable drop-ins:"* ||
    "$log_lines" != "daemon-reload"$'\n'"$show_cmd"$'\n'"cat getty@tty1.service" ]]; then
    echo "foreign autologin instance: rc=$rc out=$out err=$err log=$log_lines"
    return 1
  fi

  # Template drop-in with a space in its path (quoted in DropInPaths) and short -a flag on retry.
  printf '[Service]\nExecStart=\nExecStart=-/sbin/agetty -a admin tty1\n' >"$template"
  {
    printf '# %s\n' "$template"
    cat -- "$template"
    printf '# %s\n' "$env_dropin"
    cat -- "$env_dropin"
  } >"$cat_file"
  RP_EXEC='/sbin/agetty -a admin tty1' RP_FRAGMENT="$fragment" \
    RP_DROPINS="\"$template\" $env_dropin" RP_CAT="$cat_file" \
    run_rp root "$dropins" "$case_dir/login" "$root/run" "$log" --disable --require-password
  if [[ $rc -ne 1 || "$err" != *"Error: The effective ExecStart of getty@tty1.service still enables autologin."* ||
    "$err" != *"ExecStart is set in $template"* || "$err" == *"$env_dropin"* ]]; then
    echo "foreign autologin template space: rc=$rc out=$out err=$err log=$log_lines"
    return 1
  fi

  # When systemctl cat fails, verify_tty1_login falls back to Unit file and Applicable drop-ins.
  # shellcheck disable=SC2016  # systemd expands $TERM.
  RP_EXEC='/usr/bin/agetty --autologin=admin --noclear tty1 $TERM' RP_FRAGMENT="$fragment" \
    RP_DROPINS="$foreign" RP_CAT_RC=1 \
    run_rp root "$dropins" "$case_dir/login" "$root/run" "$log" --disable --require-password
  if [[ $rc -ne 1 || "$err" != *"Error: The effective ExecStart of getty@tty1.service still enables autologin."* ||
    "$err" == *"ExecStart is set in"* ||
    "$err" != *"Unit file: $fragment"* || "$err" != *"Applicable drop-ins: $foreign"* ]]; then
    echo "foreign autologin cat-fail fallback: rc=$rc out=$out err=$err log=$log_lines"
    return 1
  fi

  # 5. Non-agetty wrapper, non-password agetty options, bad load state, and empty ExecStart are rejected.
  case_dir="$root/wrapper_reject"
  dropins="$case_dir/getty.d"
  log="$case_dir/systemctl.log"
  wrapper="$dropins/50-wrapper.conf"
  cat_file="$case_dir/getty.cat"
  mkdir -p "$dropins"
  printf '#%%PAM-1.0\n' >"$case_dir/login"
  printf '[Service]\nExecStart=\nExecStart=-/usr/local/bin/tty-login tty1\n' >"$wrapper"
  {
    printf '# %s\n' "$wrapper"
    cat -- "$wrapper"
  } >"$cat_file"

  RP_EXEC='/usr/local/bin/tty-login tty1' RP_FRAGMENT="$fragment" \
    RP_DROPINS="$wrapper" RP_CAT="$cat_file" \
    run_rp root "$dropins" "$case_dir/login" "$root/run" "$log" --disable --require-password
  if [[ $rc -ne 1 || "$err" != *"Error: Cannot verify TTY1 password login from the effective ExecStart of getty@tty1.service."* ||
    "$err" == *"still enables autologin"* ||
    "$err" != *"ExecStart is set in $wrapper"* ]]; then
    echo "wrapper in drop-in: rc=$rc out=$out err=$err log=$log_lines"
    return 1
  fi

  # Non-agetty wrapper directly in the unit file (no drop-ins -> no systemctl cat).
  RP_EXEC='/usr/bin/login -f root' RP_FRAGMENT="$fragment" RP_DROPINS="" \
    run_rp root "$dropins" "$case_dir/login" "$root/run" "$log" --disable --require-password
  if [[ $rc -ne 1 || "$err" != *"Error: Cannot verify TTY1 password login from the effective ExecStart of getty@tty1.service."* ||
    "$err" != *"Unit file: $fragment"* || "$log_lines" != "daemon-reload"$'\n'"$show_cmd" ]]; then
    echo "wrapper in unit file: rc=$rc out=$out err=$err log=$log_lines"
    return 1
  fi

  # agetty with unsafe login option (-o -f admin) is rejected.
  RP_EXEC='/usr/bin/agetty -o -f admin tty1' RP_FRAGMENT="$fragment" RP_DROPINS="" \
    run_rp root "$dropins" "$case_dir/login" "$root/run" "$log" --disable --require-password
  if [[ $rc -ne 1 || "$err" != *"Error: Cannot verify TTY1 password login from the effective ExecStart of getty@tty1.service."* ]]; then
    echo "agetty bypass option: rc=$rc out=$out err=$err"
    return 1
  fi

  # Non-loaded unit state and empty ExecStart are rejected.
  RP_LOAD_STATE=bad-setting RP_EXEC='/usr/bin/agetty --noclear tty1 linux' RP_FRAGMENT="$fragment" RP_DROPINS="" \
    run_rp root "$dropins" "$case_dir/login" "$root/run" "$log" --disable --require-password
  if [[ $rc -ne 1 || "$err" != *"Error: Cannot verify TTY1 password login from the effective ExecStart of getty@tty1.service."* ]]; then
    echo "bad load state: rc=$rc out=$out err=$err"
    return 1
  fi
  RP_EXEC="" RP_FRAGMENT="$fragment" RP_DROPINS="" \
    run_rp root "$dropins" "$case_dir/login" "$root/run" "$log" --disable --require-password
  if [[ $rc -ne 1 || "$err" != *"Error: Cannot verify TTY1 password login from the effective ExecStart of getty@tty1.service."* ]]; then
    echo "empty ExecStart: rc=$rc out=$out err=$err"
    return 1
  fi

  # 6. daemon-reload failure aborts before systemctl show. Without a running systemd nothing is loaded and nothing asked.
  case_dir="$root/reload_fail"
  dropins="$case_dir/getty.d"
  log="$case_dir/systemctl.log"
  mkdir -p "$dropins"
  printf '#%%PAM-1.0\n' >"$case_dir/login"
  # shellcheck disable=SC2016  # systemd expands $TERM.
  printf '%s\n' '[Service]' 'ExecStart=' 'ExecStart=-/usr/bin/agetty --autologin testuser --noclear %I $TERM' >"$dropins/lightxdm-autologin.conf"

  RP_RELOAD_RC=1 run_rp root "$dropins" "$case_dir/login" "$root/run" "$log" --disable --require-password
  if [[ $rc -ne 1 || -e "$dropins/lightxdm-autologin.conf" ||
    "$err" != *"Error: Cannot verify TTY1 password login for getty@tty1.service because systemctl daemon-reload failed."* ||
    "$log_lines" != "daemon-reload" ]]; then
    echo "reload fail online: rc=$rc out=$out err=$err log=$log_lines"
    return 1
  fi

  RP_RELOAD_RC=1 run_rp root "$dropins" "$case_dir/login" "$case_dir/no-run" "$log" --disable --require-password
  if [[ $rc -ne 0 || "$err" == *Error* || "$log_lines" != "daemon-reload" ]]; then
    echo "offline retry: rc=$rc out=$out err=$err log=$log_lines"
    return 1
  fi

  # 7. systemctl show failure (non-zero exit and malformed/unknown replies).
  case_dir="$root/show_fail"
  dropins="$case_dir/getty.d"
  log="$case_dir/systemctl.log"
  mkdir -p "$dropins"
  printf '#%%PAM-1.0\n' >"$case_dir/login"

  RP_SHOW_RAW="" RP_SHOW_RC=1 \
    run_rp root "$dropins" "$case_dir/login" "$root/run" "$log" --disable --require-password
  if [[ $rc -ne 1 ||
    "$err" != *"Error: Cannot verify TTY1 password login because systemctl could not inspect getty@tty1.service."* ||
    "$log_lines" != "daemon-reload"$'\n'"$show_cmd" ]]; then
    echo "show rc=1: rc=$rc out=$out err=$err log=$log_lines"
    return 1
  fi

  for bad_raw in "" $'Access denied\n' $'LoadState=loaded\nUnknownProp=1\n'; do
    RP_SHOW_RAW="$bad_raw" RP_SHOW_RC=0 \
      run_rp root "$dropins" "$case_dir/login" "$root/run" "$log" --disable --require-password
    if [[ $rc -ne 1 ||
      "$err" != *"Error: Cannot verify TTY1 password login because systemctl could not inspect getty@tty1.service."* ]]; then
      echo "show malformed '$bad_raw': rc=$rc out=$out err=$err"
      return 1
    fi
  done
)
if output="$(autologin_require_password_case 2>&1)"; then
  pass "enable-autologin.sh --disable --require-password verifies password getty, attributes autologin/wrapper failures, handles reload/show failures, and enforces root/arg guards"
else
  fail "enable-autologin.sh --disable --require-password standalone CLI checks (output=$output)"
fi

# install.sh rejects combining --dry-run and --list-packages in either order without printing packages or touching state.
dry_list_packages_case() (
  local root="$TMP_DIR/install_dry_list_packages"
  local home="$root/home" bin="$root/bin" sudo_log="$root/sudo.log"
  local out_f="$root/stdout" err_f="$root/stderr" out="" err="" rc=0
  local order=""
  local -a argv=()

  rm -rf -- "$root"
  mkdir -p "$home" "$bin" || return 1
  printf 'unchanged\n' >"$home/sentinel" || return 1
  cat >"$bin/sudo" <<'EOF' || return 1
#!/usr/bin/env bash
printf '%s\n' "$*" >>"${DLP_SUDO_LOG:?}"
exit 99
EOF
  chmod +x "$bin/sudo" || return 1

  for order in dry-first list-first; do
    if [[ "$order" == dry-first ]]; then
      argv=(--dry-run --list-packages --de i3)
    else
      argv=(--list-packages --dry-run --de i3)
    fi
    : >"$sudo_log"
    : >"$STUB_LOG"
    : >"$out_f"
    : >"$err_f"
    rc=0
    env -u SHELLOPTS -u SUDO_USER -u SUDO_UID \
      HOME="$home" PATH="$bin:$STUB_BIN:$PATH" DLP_SUDO_LOG="$sudo_log" \
      bash "$REPO_ROOT/install.sh" "${argv[@]}" >"$out_f" 2>"$err_f" || rc=$?
    out="$(<"$out_f")"
    err="$(<"$err_f")"
    if [[ $rc -ne 1 || -n "$out" || "$err" != "=> Use either --dry-run or --list-packages. See $CMD_INSTALL --help" ||
      -s "$sudo_log" || -s "$STUB_LOG" || "$(<"$home/sentinel")" != unchanged ||
      "$(find "$home" -type f | wc -l)" -ne 1 ]]; then
      echo "$order: rc=$rc out=$out err=$err sudo=$(<"$sudo_log") stub=$(<"$STUB_LOG")"
      return 1
    fi
  done
)
if output="$(dry_list_packages_case 2>&1)"; then
  pass "install.sh rejects --dry-run combined with --list-packages in either order without output or changes"
else
  fail "install.sh --dry-run --list-packages guard (output=$output)"
fi

# enable-autologin.sh rejects numeric-UID usernames, getent lookup failures, and asymmetric owner/actor mismatches without touching drop-ins or systemd.
autologin_identity_guards_case() (
  local root="$TMP_DIR/autologin_identity_guards"
  local bin="$root/bin" dropins="$root/getty.d" owner_dir="$root/etc/lightxdm"
  local owner_file="$root/etc/lightxdm/owner-uid" login_file="$root/login"
  local sys_log="$root/systemctl.log" out_f="$root/stdout" err_f="$root/stderr"
  local out="" err="" rc=0 log_lines="" dropin_before="" owner_before=""
  local -a root_runner=()

  rm -rf -- "$root"
  mkdir -p "$bin" "$dropins" "$owner_dir" || return 1
  chmod 755 -- "$owner_dir" || return 1
  printf '1001\n' >"$owner_file" || return 1
  chmod 644 -- "$owner_file" || return 1
  printf '#%%PAM-1.0\n' >"$login_file" || return 1
  cat >"$dropins/lightxdm-autologin.conf" <<'EOF' || return 1
[Service]
ExecStart=
ExecStart=-/usr/bin/agetty --autologin existing --noclear %I $TERM
EOF
  dropin_before="$(sha256sum -- "$dropins/lightxdm-autologin.conf")" || return 1
  owner_before="$(sha256sum -- "$owner_file")" || return 1

  cat >"$bin/getent" <<'EOF' || return 1
#!/usr/bin/env bash
case "${1:-}:${2:-}" in
  passwd:alice | passwd:1001) printf 'alice:x:1001:1001::/home/alice:/bin/bash\n' ;;
  passwd:bob | passwd:1002) printf 'bob:x:1002:1002::/home/bob:/bin/bash\n' ;;
  passwd:root | passwd:0) printf 'root:x:0:0::/root:/bin/bash\n' ;;
  passwd:nssfail) exit 3 ;;
  *) exit 2 ;;
esac
EOF
  cat >"$bin/id" <<'EOF' || return 1
#!/usr/bin/env bash
if [[ "${1:-}" == "-u" && "${2:-}" == "--" ]]; then
  case "${3:-}" in
    alice) printf '1001\n'; exit 0 ;;
    bob) printf '1002\n'; exit 0 ;;
  esac
fi
exec "$AI_ORIG_STUB_BIN/id" "$@"
EOF
  cat >"$bin/systemctl" <<'EOF' || return 1
#!/usr/bin/env bash
printf '%s\n' "$*" >>"${AI_SYSCTL_LOG:?}"
case "${1:-}" in
  is-enabled)
    if [[ "${2:-}" == "getty@tty1.service" ]]; then
      printf 'enabled\n'
      exit 0
    fi
    exit 1
    ;;
  daemon-reload)
    exit 0
    ;;
esac
exit 1
EOF
  chmod +x "$bin/getent" "$bin/id" "$bin/systemctl" || return 1

  if [[ $EUID -eq 0 ]]; then
    root_runner=(bash "$REPO_ROOT/enable-autologin.sh")
  elif [[ $can_unshare -eq 1 ]]; then
    root_runner=(unshare -r bash "$REPO_ROOT/enable-autologin.sh")
  else
    mkdir -p "$root/sim/lib" || return 1
    # shellcheck disable=SC2016  # literal bash text matched in sed
    sed -e 's/\$EUID -eq 0/\$EUID -ge 0/g' -e 's/\$EUID -ne 0/\$EUID -lt 0/g' \
      "$REPO_ROOT/enable-autologin.sh" >"$root/sim/enable-autologin.sh" || return 1
    # shellcheck disable=SC2016  # literal bash text matched in sed
    sed -e 's/\$EUID -eq 0/\$EUID -ge 0/g' -e 's/\$EUID -ne 0/\$EUID -lt 0/g' \
      "$REPO_ROOT/lib/common.sh" >"$root/sim/lib/common.sh" || return 1
    ln -s "$REPO_ROOT/lib/disk-initramfs.sh" "$root/sim/lib/disk-initramfs.sh" || return 1
    ln -s "$REPO_ROOT/lib/disk-password.sh" "$root/sim/lib/disk-password.sh" || return 1
    root_runner=(bash "$root/sim/enable-autologin.sh")
  fi

  run_ai() {
    local sudo_uid="$1" sudo_user="$2"
    shift 2
    # env stops parsing options at the first NAME=value, so every -u goes before any assignment.
    local -a unset_env=() set_env=()
    if [[ -n "$sudo_uid" ]]; then
      set_env+=(SUDO_UID="$sudo_uid")
    else
      unset_env+=(-u SUDO_UID)
    fi
    if [[ -n "$sudo_user" ]]; then
      set_env+=(SUDO_USER="$sudo_user")
    else
      unset_env+=(-u SUDO_USER)
    fi
    : >"$sys_log"
    : >"$out_f"
    : >"$err_f"
    rc=0
    env -u SHELLOPTS "${unset_env[@]}" "${set_env[@]}" \
      PATH="$bin:$STUB_BIN:$PATH" \
      AI_ORIG_STUB_BIN="$STUB_BIN" \
      AI_SYSCTL_LOG="$sys_log" \
      MACHINE_OWNER_FILE="$owner_file" \
      OVERRIDE_DIR="$dropins" \
      LOGIN_FILE="$login_file" \
      SYSTEMD_RUN_DIR="$root/no-systemd" \
      "${root_runner[@]}" "$@" >"$out_f" 2>"$err_f" || rc=$?
    out="$(<"$out_f")"
    err="$(<"$err_f")"
    log_lines="$(<"$sys_log")"
  }

  # 1. Numeric-UID usernames (even when getent resolves them to the recorded owner or root) are rejected.
  run_ai 1001 alice 1001
  if [[ $rc -ne 1 || -n "$out" || "$err" != "User '1001' does not exist." || -n "$log_lines" ]] ||
    [[ "$(sha256sum -- "$dropins/lightxdm-autologin.conf" 2>/dev/null)" != "$dropin_before" ]] ||
    [[ "$(sha256sum -- "$owner_file" 2>/dev/null)" != "$owner_before" ]]; then
    echo "numeric UID 1001 (owner actor): rc=$rc out=$out err=$err log=$log_lines"
    return 1
  fi

  run_ai "" "" 1001
  if [[ $rc -ne 1 || -n "$out" || "$err" != "User '1001' does not exist." || -n "$log_lines" ]] ||
    [[ "$(sha256sum -- "$dropins/lightxdm-autologin.conf" 2>/dev/null)" != "$dropin_before" ]] ||
    [[ "$(sha256sum -- "$owner_file" 2>/dev/null)" != "$owner_before" ]]; then
    echo "numeric UID 1001 (direct root): rc=$rc out=$out err=$err log=$log_lines"
    return 1
  fi

  run_ai "" "" 0
  if [[ $rc -ne 1 || -n "$out" || "$err" != "User '0' does not exist." || -n "$log_lines" ]] ||
    [[ "$(sha256sum -- "$dropins/lightxdm-autologin.conf" 2>/dev/null)" != "$dropin_before" ]] ||
    [[ "$(sha256sum -- "$owner_file" 2>/dev/null)" != "$owner_before" ]]; then
    echo "numeric UID 0 (direct root): rc=$rc out=$out err=$err log=$log_lines"
    return 1
  fi

  # 2. A non-2 getent failure reports that the account could not be verified rather than missing.
  run_ai 1001 alice nssfail
  if [[ $rc -ne 1 || -n "$out" || "$err" != "Refusing to enable autologin: could not verify autologin account 'nssfail' (getent exited 3)." || -n "$log_lines" ]] ||
    [[ "$(sha256sum -- "$dropins/lightxdm-autologin.conf" 2>/dev/null)" != "$dropin_before" ]] ||
    [[ "$(sha256sum -- "$owner_file" 2>/dev/null)" != "$owner_before" ]]; then
    echo "getent exit 3 (nssfail): rc=$rc out=$out err=$err log=$log_lines"
    return 1
  fi

  # 3. Asymmetric owner/actor mismatches: owner actor targeting non-owner, non-owner actor targeting owner,
  # and direct root targeting non-owner are all refused without touching drop-ins or systemctl.
  local want_owner_err="=> Machine login owner: UID 1001 (alice). Shared login changes require the owner."

  run_ai 1001 alice bob
  if [[ $rc -ne 1 || -n "$out" || "$err" != "$want_owner_err" || -n "$log_lines" ]] ||
    [[ "$(sha256sum -- "$dropins/lightxdm-autologin.conf" 2>/dev/null)" != "$dropin_before" ]] ||
    [[ "$(sha256sum -- "$owner_file" 2>/dev/null)" != "$owner_before" ]]; then
    echo "owner actor -> non-owner target: rc=$rc out=$out err=$err log=$log_lines"
    return 1
  fi

  run_ai 1002 bob alice
  if [[ $rc -ne 1 || -n "$out" || "$err" != "$want_owner_err" || -n "$log_lines" ]] ||
    [[ "$(sha256sum -- "$dropins/lightxdm-autologin.conf" 2>/dev/null)" != "$dropin_before" ]] ||
    [[ "$(sha256sum -- "$owner_file" 2>/dev/null)" != "$owner_before" ]]; then
    echo "non-owner actor -> owner target: rc=$rc out=$out err=$err log=$log_lines"
    return 1
  fi

  run_ai "" "" bob
  if [[ $rc -ne 1 || -n "$out" || "$err" != "$want_owner_err" || -n "$log_lines" ]] ||
    [[ "$(sha256sum -- "$dropins/lightxdm-autologin.conf" 2>/dev/null)" != "$dropin_before" ]] ||
    [[ "$(sha256sum -- "$owner_file" 2>/dev/null)" != "$owner_before" ]]; then
    echo "direct root -> non-owner target: rc=$rc out=$out err=$err log=$log_lines"
    return 1
  fi

  # 4. Positive controls: owner actor and direct root both succeed for the recorded owner account.
  run_ai 1001 alice alice
  if [[ $rc -ne 0 || "$out" != *"Autologin enabled for user alice on tty1. "* ||
    -n "$err" || "$log_lines" != $'is-enabled getty@tty1.service\ndaemon-reload' ]] ||
    ! grep -Fq -- '--autologin alice ' "$dropins/lightxdm-autologin.conf"; then
    echo "owner actor -> owner target control: rc=$rc out=$out err=$err log=$log_lines"
    return 1
  fi

  run_ai "" "" alice
  if [[ $rc -ne 0 || "$out" != *"Autologin enabled for user alice on tty1. "* ||
    -n "$err" || "$log_lines" != $'is-enabled getty@tty1.service\ndaemon-reload' ]] ||
    ! grep -Fq -- '--autologin alice ' "$dropins/lightxdm-autologin.conf"; then
    echo "direct root -> owner target control: rc=$rc out=$out err=$err log=$log_lines"
    return 1
  fi
)
if output="$(autologin_identity_guards_case 2>&1)"; then
  pass "enable-autologin.sh rejects numeric-UID usernames, getent lookup failures, and asymmetric owner/actor mismatches while allowing the recorded owner"
else
  fail "enable-autologin.sh numeric-UID, getent-failure, and owner/actor guards (output=$output)"
fi

# Installs and mode switches must report unusable autologin accounts (including UID mismatches) before sudo.
login_mode_autologin_account_guards_case() (
  local root="$TMP_DIR/login_mode_autologin_account_guards"
  local bin="$root/bin" home_dir="$root/home" dropins="$root/getty.d"
  local owner_dir="$root/owner" owner_file="$root/owner/owner-uid"
  local fresh_owner_dir="$root/fresh-owner" fresh_owner_file="$root/fresh-owner/owner-uid"
  local fresh_home="$root/fresh-home"
  local login_file="$root/etc/pam.d/login" state_dir="$root/etc/lightxdm"
  local sudo_log="$root/sudo.log" out_f="$root/stdout" err_f="$root/stderr"
  local owner_uid="$((EUID == 0 ? 1000 : EUID))" other_uid=""
  local out="" err="" sudo_lines="" rc=0 root_name="" shell_user="" shell_path=""
  local want_uid_err="" login_before="" sim_file="" lib_file="" sudo_uid_case=""
  local -a root_runner=()
  other_uid="$((owner_uid + 1))"
  want_uid_err="Refusing to enable autologin for 'wronguid': account resolves to UID $other_uid, expected machine login owner UID $owner_uid (check 'id' and 'getent passwd', or run from the machine login owner account)."

  rm -rf -- "$root"
  mkdir -p "$bin" "$home_dir/.local/state" "$fresh_home/.local/state" "$dropins" "$owner_dir" "$root/etc/pam.d" "$root/etc/polkit-1/rules.d" "$state_dir" || return 1
  chmod 755 -- "$owner_dir" || return 1
  printf '%s\n' "$owner_uid" >"$owner_file" || return 1
  chmod 644 -- "$owner_file" || return 1
  printf '#%%PAM-1.0\nauth       include      system-local-login\nsession    include      system-local-login\n' >"$login_file" || return 1
  login_before="$(sha256sum -- "$login_file")" || return 1

  cat >"$bin/getent" <<'EOF' || return 1
#!/usr/bin/env bash
case "${1:-}:${2:-}" in
  passwd:alice | passwd:"$LM_AG_OWNER_UID")
    printf 'alice:x:%s:%s::/home/alice:/bin/bash\n' "$LM_AG_OWNER_UID" "$LM_AG_OWNER_UID"
    ;;
  passwd:wronguid)
    printf 'wronguid:x:%s:%s::/home/wronguid:/bin/bash\n' "$LM_AG_OTHER_UID" "$LM_AG_OTHER_UID"
    ;;
  passwd:root) printf 'root:x:0:0::/root:/bin/bash\n' ;;
  passwd:rootalias) printf 'rootalias:x:0:0::/root:/bin/bash\n' ;;
  passwd:nologinuser)
    printf 'nologinuser:x:%s:%s::/home/nologinuser:/usr/bin/nologin\n' "$LM_AG_OWNER_UID" "$LM_AG_OWNER_UID"
    ;;
  passwd:falseuser)
    printf 'falseuser:x:%s:%s::/home/falseuser:/bin/false\n' "$LM_AG_OWNER_UID" "$LM_AG_OWNER_UID"
    ;;
  passwd:nssfail) exit 3 ;;
  passwd:missinguser) exit 2 ;;
  *) exit 2 ;;
esac
EOF
  cat >"$bin/chage" <<'EOF' || return 1
#!/usr/bin/env bash
exit 1
EOF
  cat >"$bin/id" <<'EOF' || return 1
#!/usr/bin/env bash
if [[ "${1:-}" == "-un" ]]; then
  printf '%s\n' "${LM_AG_USER:?}"
  exit 0
fi
if [[ "${1:-}" == "-u" && "${2:-}" == "--" ]]; then
  printf '%s\n' "${LM_AG_OWNER_UID:?}"
  exit 0
fi
printf '%s\n' "${LM_AG_OWNER_UID:?}"
EOF
  cat >"$bin/sudo" <<'EOF' || return 1
#!/usr/bin/env bash
printf 'sudo %s\n' "$*" >>"${LM_AG_SUDO_LOG:?}"
exit 1
EOF
  cat >"$bin/systemctl" <<'EOF' || return 1
#!/usr/bin/env bash
if [[ "${1:-}" == "is-enabled" && "${2:-}" == "getty@tty1.service" ]]; then
  printf 'enabled\n'
  exit 0
fi
case "${1:-}" in
  disable | enable | daemon-reload) printf 'systemctl %s\n' "$*" >>"$STUB_LOG" ;;
esac
exit 1
EOF
  chmod +x "$bin/getent" "$bin/chage" "$bin/id" "$bin/sudo" "$bin/systemctl" || return 1

  if [[ $EUID -eq 0 ]]; then
    root_runner=(bash "$REPO_ROOT/install.sh")
  elif [[ $can_unshare -eq 1 ]]; then
    root_runner=(unshare -r bash "$REPO_ROOT/install.sh")
  else
    mkdir -p "$root/sim/lib" || return 1
    for sim_file in install.sh lib/common.sh lib/owner.sh; do
      # shellcheck disable=SC2016  # literal bash text matched in sed
      sed -e 's/\$EUID -eq 0/\$EUID -ge 0/g' -e 's/\$EUID -ne 0/\$EUID -lt 0/g' \
        "$REPO_ROOT/$sim_file" >"$root/sim/$sim_file" || return 1
    done
    for lib_file in "$REPO_ROOT"/lib/*.sh; do
      [[ -e "$root/sim/lib/${lib_file##*/}" ]] || ln -s "$lib_file" "$root/sim/lib/${lib_file##*/}" || return 1
    done
    for sim_file in dotfiles polkit uninstall.sh enable-autologin.sh; do
      ln -s "$REPO_ROOT/$sim_file" "$root/sim/$sim_file" || return 1
    done
    root_runner=(bash "$root/sim/install.sh")
  fi

  run_lm_ag() {
    local user="$1"
    shift
    local target_home="${LM_AG_HOME:-$home_dir}"
    local target_owner="${LM_AG_OWNER_FILE:-$owner_file}"
    local env_user="${LM_AG_ENV_USER:-$user}"
    local -a sudo_env=()
    if [[ $EUID -eq 0 ]]; then
      sudo_env=(SUDO_UID="$owner_uid" SUDO_USER="$user")
    else
      sudo_env=(-u SUDO_UID -u SUDO_USER)
    fi
    : >"$sudo_log"
    : >"$root/changes.log"
    : >"$out_f"
    : >"$err_f"
    rc=0
    env -u SHELLOPTS "${sudo_env[@]}" \
      HOME="$target_home" \
      USER="$env_user" \
      XDG_STATE_HOME="$target_home/.local/state" \
      PATH="$bin:$STUB_BIN:$PATH" \
      LM_AG_USER="$user" \
      LM_AG_OWNER_UID="$owner_uid" \
      LM_AG_OTHER_UID="$other_uid" \
      LM_AG_SUDO_LOG="$sudo_log" \
      STUB_LOG="$root/changes.log" \
      MACHINE_OWNER_FILE="$target_owner" \
      LOGIN_FILE="$login_file" \
      PAM_KEYRING_STATE="$state_dir/pam-keyring" \
      PAM_LOGIN_BASE_STATE="$state_dir/pam-login-base" \
      GNOME_SESSION_TYPE_DEST="$state_dir/gnome-session-type.conf" \
      AUTOLOGIN_DROPIN_DIR="$dropins" \
      DM_STATE_FILE="$state_dir/disabled-display-managers" \
      DISPLAY_MANAGER_LINK="$root/display-manager.service" \
      POLKIT_RULE="$root/etc/polkit-1/rules.d/49-nopasswd.rules" \
      SYSTEMD_RUN_DIR="$root/no-systemd" \
      bash "$REPO_ROOT/install.sh" "$@" >"$out_f" 2>"$err_f" || rc=$?
    out="$(<"$out_f")"
    err="$(<"$err_f")"
    sudo_lines="$(<"$sudo_log")"
  }

  run_lm_ag_sudo_preview() {
    local sudo_user="$1" sudo_uid="$2" target_owner="$3" target_home="$4"
    shift 4
    : >"$sudo_log"
    : >"$root/changes.log"
    : >"$out_f"
    : >"$err_f"
    rc=0
    env -u SHELLOPTS \
      SUDO_USER="$sudo_user" \
      SUDO_UID="$sudo_uid" \
      HOME="$target_home" \
      USER=root \
      XDG_STATE_HOME="$target_home/.local/state" \
      PATH="$bin:$STUB_BIN:$PATH" \
      LM_AG_USER=root \
      LM_AG_OWNER_UID="$owner_uid" \
      LM_AG_OTHER_UID="$other_uid" \
      LM_AG_SUDO_LOG="$sudo_log" \
      STUB_LOG="$root/changes.log" \
      MACHINE_OWNER_FILE="$target_owner" \
      LOGIN_FILE="$login_file" \
      PAM_KEYRING_STATE="$state_dir/pam-keyring" \
      PAM_LOGIN_BASE_STATE="$state_dir/pam-login-base" \
      GNOME_SESSION_TYPE_DEST="$state_dir/gnome-session-type.conf" \
      AUTOLOGIN_DROPIN_DIR="$dropins" \
      DM_STATE_FILE="$state_dir/disabled-display-managers" \
      DISPLAY_MANAGER_LINK="$root/display-manager.service" \
      POLKIT_RULE="$root/etc/polkit-1/rules.d/49-nopasswd.rules" \
      SYSTEMD_RUN_DIR="$root/no-systemd" \
      "${root_runner[@]}" "$@" >"$out_f" 2>"$err_f" || rc=$?
    out="$(<"$out_f")"
    err="$(<"$err_f")"
    sudo_lines="$(<"$sudo_log")"
  }

  # Leave packages enabled so a late check cannot pass by skipping installation.
  check_bad_install_account() {
    local user="$1" problem="$2" check_home="${LM_AG_HOME:-$home_dir}"
    run_lm_ag "$user" --de xfce --no-keyring --autologin --dry-run
    if [[ $rc -ne 0 || -n "$sudo_lines" || "$err" != *"$problem"* ||
      "$out" != *"TTY1 autologin: cannot enable for $user (installation would stop)"* ||
      "$out" == *"TTY1 autologin: enable"* ]]; then
      echo "install preview ($user): rc=$rc out=$out err=$err sudo=$sudo_lines"
      return 1
    fi
    run_lm_ag "$user" --de xfce --no-keyring --autologin --non-interactive
    if [[ $rc -ne 1 || -n "$sudo_lines" || "$err" != *"$problem"* || -s "$root/changes.log" ||
      -e "$check_home/.bash_profile" || -e "$check_home/.xinitrc" || -e "$check_home/.local/state/lightxdm" ||
      -e "$dropins/lightxdm-autologin.conf" ]]; then
      echo "live install ($user): rc=$rc out=$out err=$err sudo=$sudo_lines"
      return 1
    fi
  }

  # 1. getent exit 3 reports that the account could not be verified, with no sudo call.
  check_bad_install_account nssfail "could not verify autologin account 'nssfail' (getent exited 3)" || return 1
  run_lm_ag nssfail --login-mode autologin --dry-run
  if [[ $rc -ne 1 || -n "$out" || -n "$sudo_lines" || "$err" == *"does not exist"* ]] ||
    ! grep -Fxq -- "=> Refusing to switch to autologin: could not verify autologin account 'nssfail' (getent exited 3)." <<<"$err" ||
    [[ -e "$dropins/lightxdm-autologin.conf" ]]; then
    echo "getent exit 3 (--dry-run): rc=$rc out=$out err=$err sudo=$sudo_lines"
    return 1
  fi

  if [[ $EUID -ne 0 ]]; then
    run_lm_ag nssfail --login-mode autologin --non-interactive
    if [[ $rc -ne 1 || -n "$out" || -n "$sudo_lines" || "$err" == *"does not exist"* ]] ||
      ! grep -Fxq -- "=> Refusing to switch to autologin: could not verify autologin account 'nssfail' (getent exited 3)." <<<"$err" ||
      [[ -e "$dropins/lightxdm-autologin.conf" ]]; then
      echo "getent exit 3 (live): rc=$rc out=$out err=$err sudo=$sudo_lines"
      return 1
    fi
  fi

  # 2. getent exit 2 keeps the missing-account wording.
  check_bad_install_account missinguser "User 'missinguser' does not exist." || return 1
  run_lm_ag missinguser --login-mode autologin --dry-run
  if [[ $rc -ne 1 || -n "$out" || -n "$sudo_lines" || "$err" == *"could not verify"* ]] ||
    ! grep -Fxq -- "=> User 'missinguser' does not exist." <<<"$err"; then
    echo "getent exit 2: rc=$rc out=$out err=$err sudo=$sudo_lines"
    return 1
  fi

  # 3. Name mismatch (numeric UID resolving to another passwd name) keeps the missing-account wording.
  check_bad_install_account "$owner_uid" "User '$owner_uid' does not exist." || return 1
  run_lm_ag "$owner_uid" --login-mode autologin --dry-run
  if [[ $rc -ne 1 || -n "$out" || -n "$sudo_lines" || "$err" == *"could not verify"* ]] ||
    ! grep -Fxq -- "=> User '$owner_uid' does not exist." <<<"$err"; then
    echo "name mismatch ($owner_uid): rc=$rc out=$out err=$err sudo=$sudo_lines"
    return 1
  fi

  # 4. UID 0 keeps the root refusal wording.
  for root_name in root rootalias; do
    check_bad_install_account "$root_name" "Refusing to enable autologin for root (UID 0)." || return 1
    run_lm_ag "$root_name" --login-mode autologin --dry-run
    if [[ $rc -ne 1 || -n "$out" || -n "$sudo_lines" ]] ||
      ! grep -Fxq -- "=> Refusing to enable autologin for root (UID 0)." <<<"$err"; then
      echo "root ($root_name): rc=$rc out=$out err=$err sudo=$sudo_lines"
      return 1
    fi
  done

  # 5. Non-interactive shells keep their existing wording.
  while IFS=: read -r shell_user shell_path; do
    check_bad_install_account "$shell_user" "User '$shell_user' has non-interactive shell '$shell_path'." || return 1
    run_lm_ag "$shell_user" --login-mode autologin --dry-run
    if [[ $rc -ne 1 || -n "$out" || -n "$sudo_lines" ]] ||
      ! grep -Fxq -- "=> User '$shell_user' has non-interactive shell '$shell_path'." <<<"$err"; then
      echo "shell ($shell_user): rc=$rc out=$out err=$err sudo=$sudo_lines"
      return 1
    fi
  done <<'EOF'
nologinuser:/usr/bin/nologin
falseuser:/bin/false
EOF

  # 6. Matching username resolving to a different positive UID stops installs and mode switches before sudo or writes.
  check_bad_install_account wronguid "$want_uid_err" || return 1
  run_lm_ag wronguid --login-mode autologin --dry-run
  if [[ $rc -ne 1 || -n "$out" || -n "$sudo_lines" || "$err" == *"does not exist"* ]] ||
    ! grep -Fxq -- "=> $want_uid_err" <<<"$err" ||
    [[ -e "$dropins/lightxdm-autologin.conf" ]]; then
    echo "uid mismatch (--login-mode --dry-run): rc=$rc out=$out err=$err sudo=$sudo_lines"
    return 1
  fi
  if [[ $EUID -ne 0 ]]; then
    run_lm_ag wronguid --login-mode autologin --non-interactive
    if [[ $rc -ne 1 || -n "$out" || -n "$sudo_lines" || "$err" == *"does not exist"* ]] ||
      ! grep -Fxq -- "=> $want_uid_err" <<<"$err" ||
      [[ -e "$dropins/lightxdm-autologin.conf" || "$(sha256sum -- "$login_file")" != "$login_before" ]]; then
      echo "uid mismatch (--login-mode live): rc=$rc out=$out err=$err sudo=$sudo_lines"
      return 1
    fi
  fi

  # 7. Fresh claim: a mismatched positive UID stops preview and live installs against the planned actor before sudo or owner creation,
  # while a matching positive UID previews the first claim cleanly.
  LM_AG_OWNER_FILE="$fresh_owner_file" LM_AG_HOME="$fresh_home" \
    check_bad_install_account wronguid "$want_uid_err" || return 1
  if [[ -e "$fresh_owner_dir" ]]; then
    echo "uid mismatch (fresh claim): owner dir created ($fresh_owner_dir)"
    return 1
  fi
  LM_AG_OWNER_FILE="$fresh_owner_file" LM_AG_HOME="$fresh_home" \
    run_lm_ag alice --de xfce --no-packages --no-keyring --autologin --dry-run
  if [[ $rc -ne 0 || -n "$sudo_lines" || -e "$fresh_owner_dir" ||
    "$out" != *"Machine login owner: this install would assign alice (UID $owner_uid)."* ||
    "$out" != *"TTY1 autologin: enable for alice (--autologin)"* ||
    "$out" == *"installation would stop"* ]]; then
    echo "fresh claim positive (alice): rc=$rc out=$out err=$err sudo=$sudo_lines"
    return 1
  fi

  # 8. Positive controls: established owner, stale USER handling, and sudo previews.
  run_lm_ag alice --login-mode autologin --dry-run
  if [[ $rc -ne 0 || -n "$sudo_lines" ||
    "$out" != *"Login mode: autologin (dry run"* ||
    "$out" != *"TTY1 autologin: enable for alice ($dropins/lightxdm-autologin.conf)"* ||
    -e "$dropins/lightxdm-autologin.conf" ]]; then
    echo "positive control (alice --login-mode): rc=$rc out=$out err=$err sudo=$sudo_lines"
    return 1
  fi
  run_lm_ag alice --de xfce --no-packages --no-keyring --autologin --dry-run
  if [[ $rc -ne 0 || -n "$sudo_lines" ||
    "$out" != *"TTY1 autologin: enable for alice (--autologin)"* ||
    "$out" == *"installation would stop"* ]]; then
    echo "positive control (alice --autologin): rc=$rc out=$out err=$err sudo=$sudo_lines"
    return 1
  fi

  # Both previews name a legacy override.conf that would be removed and an own drop-in that replaces the autologin command.
  local legacy_file="$dropins/override.conf" own_file="$dropins/zz-own.conf" ag_args=""
  local -a ag_argv=()
  # shellcheck disable=SC2016  # the drop-ins hold a literal $TERM
  printf '[Service]\nExecStart=\nExecStart=-/usr/bin/agetty --autologin alice --noclear %%I $TERM\n' >"$legacy_file" || return 1
  # shellcheck disable=SC2016  # the drop-ins hold a literal $TERM
  printf '[Service]\nExecStart=\nExecStart=-/usr/bin/agetty --noclear %%I $TERM\n' >"$own_file" || return 1
  for ag_args in '--login-mode autologin --dry-run' '--de xfce --no-packages --no-keyring --autologin --dry-run'; do
    read -ra ag_argv <<<"$ag_args"
    run_lm_ag alice "${ag_argv[@]}"
    if [[ $rc -ne 0 || -n "$sudo_lines" || ! -f "$legacy_file" || ! -f "$own_file" || -e "$dropins/lightxdm-autologin.conf" ||
      "$out" != *$'\n'"Would remove legacy autologin override: $legacy_file"$'\n'"Warning: $own_file overrides autologin with a later ExecStart= setting."* ]]; then
      echo "own drop-ins ($ag_args): rc=$rc out=$out err=$err sudo=$sudo_lines"
      return 1
    fi
  done
  rm -f -- "$legacy_file" "$own_file"

  if [[ $EUID -ne 0 ]]; then
    LM_AG_ENV_USER=wronguid run_lm_ag alice --de xfce --no-packages --no-keyring --autologin --dry-run
    if [[ $rc -ne 0 || -n "$sudo_lines" ||
      "$out" != *"TTY1 autologin: enable for alice (--autologin)"* ||
      "$out" == *"wronguid"* ]]; then
      echo "stale USER (install preview): rc=$rc out=$out err=$err sudo=$sudo_lines"
      return 1
    fi
    LM_AG_ENV_USER=wronguid run_lm_ag alice --login-mode autologin --dry-run
    if [[ $rc -ne 0 || -n "$sudo_lines" ||
      "$out" != *"TTY1 autologin: enable for alice ($dropins/lightxdm-autologin.conf)"* ||
      "$out" == *"wronguid"* ]]; then
      echo "stale USER (--login-mode preview): rc=$rc out=$out err=$err sudo=$sudo_lines"
      return 1
    fi
  fi

  for sudo_uid_case in "$owner_uid" 0; do
    run_lm_ag_sudo_preview alice "$sudo_uid_case" "$owner_file" "$home_dir" --login-mode autologin --dry-run
    if [[ $rc -ne 0 || -n "$sudo_lines" ||
      "$out" != *"TTY1 autologin: enable for alice ($dropins/lightxdm-autologin.conf)"* ]]; then
      echo "sudo preview match (alice, SUDO_UID=$sudo_uid_case, --login-mode): rc=$rc out=$out err=$err sudo=$sudo_lines"
      return 1
    fi
    run_lm_ag_sudo_preview alice "$sudo_uid_case" "$owner_file" "$home_dir" --de xfce --no-packages --no-keyring --autologin --dry-run
    if [[ $rc -ne 0 || -n "$sudo_lines" ||
      "$out" != *"TTY1 autologin: enable for alice (--autologin)"* ]]; then
      echo "sudo preview match (alice, SUDO_UID=$sudo_uid_case, --autologin): rc=$rc out=$out err=$err sudo=$sudo_lines"
      return 1
    fi
    run_lm_ag_sudo_preview wronguid "$sudo_uid_case" "$owner_file" "$home_dir" --login-mode autologin --dry-run
    if [[ $rc -ne 1 || -n "$out" || -n "$sudo_lines" ]] ||
      ! grep -Fxq -- "=> $want_uid_err" <<<"$err"; then
      echo "sudo preview mismatch (wronguid, SUDO_UID=$sudo_uid_case, --login-mode): rc=$rc out=$out err=$err sudo=$sudo_lines"
      return 1
    fi
    run_lm_ag_sudo_preview wronguid "$sudo_uid_case" "$owner_file" "$home_dir" --de xfce --no-packages --no-keyring --autologin --dry-run
    if [[ $rc -ne 0 || -n "$sudo_lines" || "$err" != *"$want_uid_err"* ||
      "$out" != *"TTY1 autologin: cannot enable for wronguid (installation would stop)"* ||
      "$out" == *"TTY1 autologin: enable"* ]]; then
      echo "sudo preview mismatch (wronguid, SUDO_UID=$sudo_uid_case, --autologin): rc=$rc out=$out err=$err sudo=$sudo_lines"
      return 1
    fi
  done

  run_lm_ag_sudo_preview alice "$owner_uid" "$fresh_owner_file" "$fresh_home" --de xfce --no-packages --no-keyring --autologin --dry-run
  if [[ $rc -ne 0 || -n "$sudo_lines" || -e "$fresh_owner_dir" ||
    "$out" != *"Machine login owner: this install would assign alice (UID $owner_uid)."* ||
    "$out" != *"TTY1 autologin: enable for alice (--autologin)"* ]]; then
    echo "sudo preview fresh claim match (alice): rc=$rc out=$out err=$err sudo=$sudo_lines"
    return 1
  fi
  run_lm_ag_sudo_preview wronguid "$owner_uid" "$fresh_owner_file" "$fresh_home" --de xfce --no-packages --no-keyring --autologin --dry-run
  if [[ $rc -ne 0 || -n "$sudo_lines" || -e "$fresh_owner_dir" || "$err" != *"$want_uid_err"* ||
    "$out" != *"TTY1 autologin: cannot enable for wronguid (installation would stop)"* ||
    "$out" == *"TTY1 autologin: enable"* ]]; then
    echo "sudo preview fresh claim mismatch (wronguid): rc=$rc out=$out err=$err sudo=$sudo_lines"
    return 1
  fi
)
if output="$(login_mode_autologin_account_guards_case 2>&1)"; then
  pass "autologin installs and switches check lookup failures, missing accounts, name mismatches, root, shells and owner UID mismatches before sudo"
else
  fail "install.sh autologin account guards (output=$output)"
fi

# Built-in desktop id lists stay in sync across builtin_de_ids, is_builtin_de_id, --help and the menus,
# and no nine-id case arm or hand-typed valid-ids list remains outside lib/sessions.sh's helpers.
builtin_de_id_lists_case() (
  local builtin_raw="" is_builtin_raw="" help_out="" help_raw="" prompt_raw=""
  local set_builtin="" set_is_builtin="" set_help="" set_prompt=""
  local line="" id="" bad_id="" stray_arms="" hand_valid_ids=""
  local msg_home="$TMP_DIR/builtin_de_id_lists_home" msg_out="" msg_rc=0
  local want_ids="valid ids: plasma gnome xfce lxqt lxde mate cinnamon budgie i3"
  local msg_case="" want_msg=""
  local -a msg_args=() lm_env=()

  normalize_id_set() {
    local words_lines="" sorted="" deduped=""
    words_lines="$(printf '%s\n' "$1" | awk '{ for (i = 1; i <= NF; i++) print $i }')"
    [[ -n "$words_lines" ]] || return 1
    sorted="$(printf '%s\n' "$words_lines" | LC_ALL=C sort)"
    deduped="$(printf '%s\n' "$sorted" | LC_ALL=C uniq)"
    [[ "$sorted" == "$deduped" ]] || return 1
    printf '%s\n' "$sorted"
  }

  # 1. builtin_de_ids (pure bash: works with empty PATH)
  builtin_raw="$(PATH="" builtin_de_ids)" || {
    echo "builtin_de_ids failed with empty PATH"
    return 1
  }
  if [[ "$builtin_raw" == *$'\n'* ]]; then
    echo "builtin_de_ids returned multiple lines: $builtin_raw"
    return 1
  fi
  set_builtin="$(normalize_id_set "$builtin_raw")" || {
    echo "builtin_de_ids returned empty or duplicate ids: [$builtin_raw]"
    return 1
  }

  # 2. is_builtin_de_id (case pattern + pure-bash runtime checks)
  is_builtin_raw="$(
    declare -f is_builtin_de_id | awk '
      /^[[:space:]]*case[[:space:]]/ { in_case = 1; next }
      /^[[:space:]]*esac([[:space:];]|$)/ { in_case = 0; next }
      in_case && /\)/ {
        line = $0
        sub(/\).*$/, "", line)
        sub(/^[[:space:]]*\(?[[:space:]]*/, "", line)
        n = split(line, parts, /\|/)
        for (i = 1; i <= n; i++) {
          gsub(/^[[:space:]]+|[[:space:]]+$/, "", parts[i])
          if (parts[i] != "") print parts[i]
        }
      }
    '
  )"
  set_is_builtin="$(normalize_id_set "$is_builtin_raw")" || {
    echo "could not parse is_builtin_de_id case arms: [$is_builtin_raw]"
    return 1
  }
  while IFS= read -r id; do
    if ! ( PATH="" is_builtin_de_id "$id" ); then
      echo "is_builtin_de_id rejected built-in id: $id"
      return 1
    fi
  done <<<"$set_builtin"
  for bad_id in "" bogus sway plasma-custom PLASMA "plasma "; do
    if ( PATH="" is_builtin_de_id "$bad_id" ); then
      echo "is_builtin_de_id accepted non-built-in id: [$bad_id]"
      return 1
    fi
  done

  # 3. install.sh --help --de list (also defines builtin_de_ids' output order)
  help_out="$(bash "$REPO_ROOT/install.sh" --help)" || {
    echo "install.sh --help failed"
    return 1
  }
  while IFS= read -r line; do
    if [[ "$line" =~ ^[[:space:]]*--de[[:space:]]+\<id\>[[:space:]]+configure\ this\ desktop:\ ([^,]+), ]]; then
      help_raw="${BASH_REMATCH[1]}"
      break
    fi
  done <<<"$help_out"
  set_help="$(normalize_id_set "$help_raw")" || {
    echo "could not parse --help --de list: [$help_raw]"
    return 1
  }
  if [[ "$builtin_raw" != "$help_raw" ]]; then
    echo "builtin_de_ids order [$builtin_raw] differs from --help --de [$help_raw]"
    return 1
  fi

  # 4. list_desktop_choices (lib/desktops.sh), the list of the guided setup and of the typed install
  prompt_raw="$(
    # shellcheck disable=SC2030  # filled and read inside this subshell
    detected_des=() _CUSTOM_SESSION_ENTRIES=() menu_kinds=() menu_values=() menu_types=() menu_labels=()
    list_desktop_choices
    [[ "${builtin_ids[*]}" == "${menu_values[*]}" ]] || exit 1
    for id in "${!menu_values[@]}"; do
      [[ "${menu_kinds[id]}" == builtin && "${menu_labels[id]}" == "${menu_values[id]} ("* ]] || exit 1
    done
    echo "${menu_values[*]}"
  )" || {
    echo "list_desktop_choices failed"
    return 1
  }
  set_prompt="$(normalize_id_set "$prompt_raw")" || {
    echo "list_desktop_choices returned empty or duplicate ids: [$prompt_raw]"
    return 1
  }

  if ! [[ "$set_is_builtin" == "$set_builtin" && "$set_help" == "$set_builtin" && "$set_prompt" == "$set_builtin" ]]; then
    printf 'built-in desktop id set mismatch:\n  builtin_de_ids: %s\n  is_builtin_de_id: %s\n  --help --de: %s\n  list_desktop_choices: %s\n' \
      "${set_builtin//$'\n'/ }" "${set_is_builtin//$'\n'/ }" "${set_help//$'\n'/ }" "${set_prompt//$'\n'/ }"
    return 1
  fi

  # 5. No nine-id case arm remains outside is_builtin_de_id in production scripts
  stray_arms="$(
    awk -v ids="$builtin_raw" '
      BEGIN {
        n_ids = split(ids, id_list, /[[:space:]]+/)
        for (i = 1; i <= n_ids; i++) {
          if (id_list[i] != "") want[id_list[i]] = 1
        }
        want_count = 0
        for (k in want) want_count++
        seen_helper = 0
      }
      FNR == 1 {
        in_fn = ""
        pending = ""
        pending_line = 0
      }
      {
        raw = $0
        if (raw ~ /^[[:space:]]*#/) next
        if (pending == "" && raw ~ /^[A-Za-z_][A-Za-z0-9_]*[[:space:]]*\(\)[[:space:]]*[\{\(]/) {
          in_fn = raw
          sub(/[[:space:]]*\(\).*$/, "", in_fn)
        }
        if (pending == "") pending_line = FNR
        combined = (pending != "" ? pending " " raw : raw)
        trimmed = combined
        sub(/[[:space:]]+$/, "", trimmed)
        if (trimmed ~ /\\$/) {
          sub(/\\$/, "", trimmed)
          pending = trimmed
          next
        }
        if (trimmed ~ /\|$/) {
          pending = trimmed
          next
        }
        pending = ""
        if (combined ~ /\|/ && combined ~ /\)/) {
          pat = combined
          sub(/\).*$/, "", pat)
          sub(/^[[:space:]]*case[[:space:]][^;]*[[:space:]]in[[:space:]]+/, "", pat)
          sub(/^[[:space:]]*\(?[[:space:]]*/, "", pat)
          n_alt = split(pat, alts, /\|/)
          delete seen
          matched = 0
          for (i = 1; i <= n_alt; i++) {
            a = alts[i]
            gsub(/^[[:space:]]+|[[:space:]]+$/, "", a)
            if ((a in want) && !(a in seen)) {
              seen[a] = 1
              matched++
            }
          }
          if (matched == want_count && want_count > 0) {
            if ((FILENAME == "lib/sessions.sh" || FILENAME ~ /\/lib\/sessions\.sh$/) && in_fn == "is_builtin_de_id") {
              seen_helper++
            } else {
              printf "%s:%d:%s\n", FILENAME, pending_line, combined
            }
          }
        }
        if (raw ~ /^[\}\)]/) {
          in_fn = ""
        }
      }
      END {
        if (seen_helper != 1) {
          printf "expected 1 built-in case arm in is_builtin_de_id, found %d\n", seen_helper
        }
      }
    ' "$REPO_ROOT/install.sh" "$REPO_ROOT/uninstall.sh" "$REPO_ROOT/enable-autologin.sh" "$REPO_ROOT"/lib/*.sh
  )"
  if [[ -n "$stray_arms" ]]; then
    echo "built-in desktop id case arm(s) outside is_builtin_de_id:"
    printf '%s\n' "$stray_arms"
    return 1
  fi

  # 7. No hand-typed "valid ids: ..." list remains in production scripts, and every user-visible
  #    valid-ids and built-in template message stays byte-identical.
  hand_valid_ids="$(grep -Fn -- "valid ids: $builtin_raw" \
    "$REPO_ROOT/install.sh" "$REPO_ROOT/uninstall.sh" "$REPO_ROOT/enable-autologin.sh" "$REPO_ROOT"/lib/*.sh || true)"
  if [[ -n "$hand_valid_ids" ]]; then
    echo "hand-typed valid ids message(s) remain:"
    printf '%s\n' "$hand_valid_ids"
    return 1
  fi

  rm -rf -- "$msg_home"
  mkdir -p "$msg_home" "$msg_home/owner" || return 1
  chmod 755 -- "$msg_home/owner" || return 1
  printf '%s\n' "$((EUID == 0 ? 1000 : EUID))" >"$msg_home/owner/owner-uid" || return 1
  chmod 644 -- "$msg_home/owner/owner-uid" || return 1
  lm_env=(HOME="$msg_home" MACHINE_OWNER_FILE="$msg_home/owner/owner-uid")
  if [[ $EUID -eq 0 ]]; then
    lm_env+=(SUDO_UID=1000 SUDO_USER=testuser)
  fi
  for msg_case in missing-de list-no-de list-bad-de bad-de login-mode-bad-de from-session-builtin; do
    case "$msg_case" in
      missing-de)
        msg_args=(--de)
        want_msg="=> Missing argument for --de ($want_ids). See $CMD_INSTALL --help"
        ;;
      list-no-de)
        msg_args=(--list-packages)
        want_msg="=> --list-packages requires --de <id> ($want_ids). See $CMD_INSTALL --help"
        ;;
      list-bad-de)
        msg_args=(--list-packages --de bogus)
        want_msg="=> Unsupported desktop environment: bogus; --list-packages requires a built-in desktop id ($want_ids)"
        ;;
      bad-de)
        msg_args=(--de bogus)
        want_msg="=> Unsupported desktop environment: bogus ($want_ids)"
        ;;
      login-mode-bad-de)
        msg_args=(--login-mode password --dry-run --de BAD)
        want_msg="=> Unsupported desktop environment: BAD ($want_ids)"
        ;;
      from-session-builtin)
        msg_args=(--init-template --from-session "$msg_home/fake.desktop" --de plasma)
        want_msg="=> --from-session is only for custom ids; plasma has a built-in template. See $CMD_INSTALL --help"
        ;;
    esac
    msg_rc=0
    msg_out="$(env "${lm_env[@]}" bash "$REPO_ROOT/install.sh" "${msg_args[@]}" 2>&1)" || msg_rc=$?
    if [[ $msg_rc -ne 1 ]] || ! grep -Fxq -- "$want_msg" <<<"$msg_out"; then
      echo "$msg_case: rc=$msg_rc expected line [$want_msg], got [$msg_out]"
      return 1
    fi
  done

  msg_rc=0
  msg_out="$(HOME="$msg_home" init_xinitrc_template plasma 0 "$msg_home/fake.desktop" 2>&1)" || msg_rc=$?
  want_msg="=> --from-session is only for custom ids; plasma has a built-in template."
  if [[ $msg_rc -ne 1 || "$msg_out" != "$want_msg" ]]; then
    echo "init_xinitrc_template built-in: rc=$msg_rc expected [$want_msg], got [$msg_out]"
    return 1
  fi

  msg_rc=0
  msg_out="$(HOME="$msg_home" prepare_install_session "$msg_home/fake.desktop" plasma 1 2>&1)" || msg_rc=$?
  want_msg="=> --install-session is only for custom ids; plasma has a built-in template."
  if [[ $msg_rc -ne 1 || "$msg_out" != "$want_msg" ]]; then
    echo "prepare_install_session built-in: rc=$msg_rc expected [$want_msg], got [$msg_out]"
    return 1
  fi
)
if output="$(builtin_de_id_lists_case 2>&1)"; then
  pass "built-in desktop id lists stay in sync across helpers, --help, menus, and messages without duplicate case arms"
else
  fail "built-in desktop id lists consistency (output=$output)"
fi
