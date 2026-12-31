#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2025-2026 Eser KUBALI
# SPDX-License-Identifier: GPL-3.0-or-later
# Guided installs, password and autologin modes, dotfile updates, and GPG setup.
# shellcheck shell=bash source-path=SCRIPTDIR/../..
# shellcheck disable=SC2030,SC2031,SC2034,SC2153,SC2154

guided_case="$TMP_DIR/guided_onboarding"
mkdir -p "$guided_case/bin" "$guided_case/home/.config" "$guided_case/sess/usr/share/wayland-sessions" \
  "$guided_case/sess/usr/share/xsessions" "$guided_case/sess/usr/bin" "$guided_case/dm"
: >"$guided_case/sudo.log"
guided_owner_uid="$((EUID == 0 ? 1000 : EUID))"
cat >"$guided_case/bin/id" <<EOF
#!/bin/bash
case "\${1:-}" in
  -u) echo "$guided_owner_uid" ;;
  -un)
    [[ -z "\${GUIDED_LOG:-}" ]] || echo 'id -un' >>"\$GUIDED_LOG"
    echo testuser
    ;;
  -nG) echo "testuser wheel" ;;
  *) echo "$guided_owner_uid" ;;
esac
EOF
cat >"$guided_case/bin/getent" <<EOF
#!/bin/bash
uid="\$EUID"
[[ \$uid -ne 0 ]] || uid="\${SUDO_UID:-$guided_owner_uid}"
[[ "\$uid" =~ ^[1-9][0-9]*\$ ]] || uid="$guided_owner_uid"
printf '%s:x:%s:%s::%s:%s\n' "\${2:-testuser}" "\$uid" "\$uid" "\$HOME" "\${GUIDED_SHELL:-/bin/bash}"
EOF
cat >"$guided_case/bin/sudo" <<EOF
#!/bin/bash
printf '%s\n' "\$*" >>"$guided_case/sudo.log"
exit 99
EOF
cat >"$guided_case/bin/pacman" <<'EOF'
#!/bin/bash
if [[ "${1:-}" == "-T" ]]; then
  # Like pacman, name each package that is not there.
  rc=0
  for name in "${@:3}"; do
    [[ " ${GUIDED_PKGS:-} " == *" $name "* ]] || { echo "$name"; rc=127; }
  done
  exit $rc
fi
if [[ "${1:-}" == "-S" && -n "${GUIDED_LOG:-}" ]]; then
  printf 'pacman:%s\n' "$1" >>"$GUIDED_LOG"
fi
exit 1
EOF
cat >"$guided_case/bin/systemctl" <<'EOF'
#!/bin/bash
case "${1:-}" in
  is-enabled)
    case "${2:-}" in
      getty@tty1.service)
        echo "${GUIDED_GETTY:-enabled}"
        [[ "${GUIDED_GETTY:-enabled}" == "enabled" ]]
        ;;
      "${GUIDED_DM:-}")
        if [[ -n "${GUIDED_DM:-}" ]]; then
          echo enabled
          exit 0
        fi
        echo disabled
        exit 1
        ;;
      *)
        echo disabled
        exit 1
        ;;
    esac
    ;;
  list-unit-files)
    if [[ -n "${GUIDED_DM:-}" ]]; then
      printf '%s enabled -\n' "$GUIDED_DM"
    fi
    ;;
esac
EOF
chmod +x "$guided_case/bin"/{id,getent,sudo,pacman,systemctl}
ln -s "$STUB_BIN/stat" "$guided_case/bin/stat"
for guided_tool in bash env dirname tr readlink cat date rm mkdir grep cut mktemp chmod cp mv sha256sum awk flock; do
  if guided_tool_path="$(PATH="/usr/bin:/bin" command -v "$guided_tool" 2>/dev/null)"; then
    ln -sf "$guided_tool_path" "$guided_case/bin/$guided_tool"
  fi
done
rm -f "$guided_case/bin/uwsm"
printf '#!/bin/bash\nexit 0\n' >"$guided_case/sess/usr/bin/fake-hyprland"
chmod +x "$guided_case/sess/usr/bin/fake-hyprland"
cat >"$guided_case/sess/usr/share/wayland-sessions/hyprland.desktop" <<'EOF'
[Desktop Entry]
Name=Hyprland
Exec=/usr/bin/fake-hyprland
TryExec=/usr/bin/fake-hyprland
DesktopNames=Hyprland
EOF

guided_ok=1
guided_report=""
set +e
for bad_args in \
  "--guided --de xfce" \
  "--guided --json" \
  "--guided --guided" \
  "--guided --autologin" \
  "--status --guided" \
  "--preflight --guided" \
  "--dry-run --guided --non-interactive"; do
  # shellcheck disable=SC2086 # intentional word splitting for flag pairs
  bad_out="$(env HOME="$guided_case/home" USER=testuser PATH="$guided_case/bin:$PATH" \
    bash "$REPO_ROOT/install.sh" $bad_args </dev/null 2>&1)"
  bad_rc=$?
  if [[ $bad_rc -ne 1 ]]; then
    guided_ok=0
    guided_report+=" [bad combo '$bad_args' rc=$bad_rc out=$bad_out]"
  fi
done

guided_blk_out="$(env HOME="$guided_case/home" USER=testuser PATH="$guided_case/bin:$PATH" \
  GUIDED_GETTY=masked GUIDED_PKGS="" SESSION_ROOT="$guided_case/empty_sess" \
  DISPLAY_MANAGER_LINK="$guided_case/dm/display-manager.service" \
  bash "$REPO_ROOT/install.sh" --guided --dry-run </dev/null 2>&1)"
guided_blk_rc=$?
if [[ $guided_blk_rc -ne 1 || "$guided_blk_out" != *"getty@tty1.service: FAIL (masked"* || -s "$guided_case/sudo.log" ]]; then
  guided_ok=0
  guided_report+=" [blocker rc=$guided_blk_rc out=$guided_blk_out]"
fi

guided_custom_out="$(printf '1\n4\n\n' | env HOME="$guided_case/home" USER=testuser PATH="$guided_case/bin" \
  GUIDED_SHELL=/usr/bin/zsh GUIDED_PKGS="" SESSION_ROOT="$guided_case/sess" \
  DISPLAY_MANAGER_LINK="$guided_case/dm/display-manager.service" \
  bash "$REPO_ROOT/install.sh" --dry-run --guided 2>&1)"
guided_custom_rc=$?
if [[ $guided_custom_rc -ne 0 ||
  "$guided_custom_out" == *"Start the compositor through uwsm"* ||
  "$guided_custom_out" == *"--uwsm"* ||
  "$guided_custom_out" != *"only for your password + GNOME Keyring auto-unlock (default)"* ||
  "$guided_custom_out" != *"4) As 3, but with KWallet auto-unlock (--keyring kwallet)"* ||
  "$guided_custom_out" != *"Equivalent command:"*"--install-session "*"hyprland.desktop --wayland --keyring kwallet --password-login --setup-shell zsh"* ||
  "$guided_custom_out" != *"Session entry: $guided_case/sess/usr/share/wayland-sessions/hyprland.desktop (de=hyprland, mode=wayland"* ||
  "$guided_custom_out" != *"Shell hook (zsh): would create $guided_case/home/.zprofile"* ||
  "$guided_custom_out" != *"Guided dry run complete; no changes were made."* ||
  -s "$guided_case/sudo.log" || -e "$guided_case/home/.config/lightxdm/.wayland-session-hyprland" ]]; then
  guided_ok=0
  guided_report+=" [custom wayland+kwallet+zsh (no uwsm) rc=$guided_custom_rc out=$guided_custom_out]"
fi

# A custom session can start Plasma from the entry or from the template the install reuses.
guided_keyring_case() (
  local root="$guided_case/keyring" entry="$guided_case/keyring/usr/share/wayland-sessions/local.desktop"
  local template="$root/home/.config/lightxdm/.wayland-session-local" out choice keyring args
  mkdir -p "${entry%/*}" "$root/usr/bin" "${template%/*}"
  cp "$guided_case/sess/usr/bin/fake-hyprland" "$root/usr/bin/startplasma-wayland"
  printf '[Desktop Entry]\nName=Local\nExec=/usr/bin/startplasma-wayland\n' >"$entry"
  for choice in 1 4; do
    if [[ $choice == 1 ]]; then
      keyring=kwallet args="--password-login --picture arch"
    else
      keyring=gnome args="--keyring gnome --password-login"
      printf 'exec /usr/bin/startplasma-wayland\n' >"$template"
      cp "$guided_case/sess/usr/bin/fake-hyprland" "$root/usr/bin/"
      cp "$guided_case/sess/usr/share/wayland-sessions/hyprland.desktop" "$entry"
    fi
    out="$(printf '1\n%s\n' "$choice" | env HOME="$root/home" USER=testuser PATH="$guided_case/bin" \
      SESSION_ROOT="$root" bash "$REPO_ROOT/install.sh" --guided --dry-run 2>&1)" || { echo "$out"; return 1; }
    [[ "$out" == *"only for your password + KWallet auto-unlock (default)"* &&
      "$out" == *"3) TTY1 asks for user name and password + KWallet auto-unlock"* &&
      "$out" == *"4) As 3, but with GNOME Keyring auto-unlock (--keyring gnome)"* &&
      "$out" == *"Equivalent command: $CMD_INSTALL --install-session $entry --wayland $args"$'\n'* &&
      "$out" == *"record: $PAM_KEYRING_STATE ($keyring)"* ]] || { echo "choice $choice: $out"; return 1; }
  done
)
if output="$(guided_keyring_case 2>&1)"; then
  pass "--guided offers KWallet first and GNOME Keyring fourth for a custom Plasma session"
else
  fail "--guided custom Plasma keyring: $output"
fi

printf '#!/bin/bash\nexit 0\n' >"$guided_case/bin/uwsm"
chmod +x "$guided_case/bin/uwsm"
guided_uwsm_yes_out="$(printf '1\ny\n4\n\n' | env HOME="$guided_case/home" USER=testuser PATH="$guided_case/bin" \
  GUIDED_SHELL=/usr/bin/zsh GUIDED_PKGS="" SESSION_ROOT="$guided_case/sess" \
  DISPLAY_MANAGER_LINK="$guided_case/dm/display-manager.service" \
  bash "$REPO_ROOT/install.sh" --dry-run --guided 2>&1)"
guided_uwsm_yes_rc=$?
guided_uwsm_no_out="$(printf '1\nn\n4\n\n' | env HOME="$guided_case/home" USER=testuser PATH="$guided_case/bin" \
  GUIDED_SHELL=/usr/bin/zsh GUIDED_PKGS="" SESSION_ROOT="$guided_case/sess" \
  DISPLAY_MANAGER_LINK="$guided_case/dm/display-manager.service" \
  bash "$REPO_ROOT/install.sh" --dry-run --guided 2>&1)"
guided_uwsm_no_rc=$?
rm -f "$guided_case/bin/uwsm"
# The answer no stands in the equivalent command, which would write the block without it.
guided_hook_no_out="$(printf '1\n4\nn\n' | env HOME="$guided_case/home" USER=testuser PATH="$guided_case/bin" \
  GUIDED_SHELL=/usr/bin/zsh GUIDED_PKGS="" SESSION_ROOT="$guided_case/sess" \
  DISPLAY_MANAGER_LINK="$guided_case/dm/display-manager.service" \
  bash "$REPO_ROOT/install.sh" --dry-run --guided 2>&1)"
guided_hook_no_rc=$?
if [[ $guided_hook_no_rc -ne 0 || "$guided_hook_no_out" == *"Shell hook (zsh):"* ||
  "$guided_hook_no_out" != *"Equivalent command:"*" --keyring kwallet --password-login --setup-shell none"$'\n'* ]]; then
  guided_ok=0
  guided_report+=" [start block declined rc=$guided_hook_no_rc out=$guided_hook_no_out]"
fi
if [[ $guided_uwsm_yes_rc -ne 0 ||
  "$guided_uwsm_yes_out" != *"Start the compositor through uwsm (--uwsm)? [y/N]:"* ||
  "$guided_uwsm_yes_out" != *"Equivalent command:"*"--install-session "*"hyprland.desktop --wayland --uwsm --keyring kwallet --password-login --setup-shell zsh"* ||
  $guided_uwsm_no_rc -ne 0 ||
  "$guided_uwsm_no_out" != *"Start the compositor through uwsm (--uwsm)? [y/N]:"* ||
  "$guided_uwsm_no_out" == *"--uwsm --keyring"* ||
  "$guided_uwsm_no_out" != *"Equivalent command:"*"--install-session "*"hyprland.desktop --wayland --keyring kwallet --password-login --setup-shell zsh"* ||
  -s "$guided_case/sudo.log" || -e "$guided_case/home/.config/lightxdm/.wayland-session-hyprland" ]]; then
  guided_ok=0
  guided_report+=" [custom wayland uwsm dry yes=$guided_uwsm_yes_rc:$guided_uwsm_yes_out no=$guided_uwsm_no_rc:$guided_uwsm_no_out]"
fi

guided_gnome_out="$(printf '1\nn\n2\n4\n5\n' | env HOME="$guided_case/home" USER=testuser PATH="$guided_case/bin:$PATH" \
  GUIDED_SHELL=/bin/bash GUIDED_PKGS=gnome-shell SESSION_ROOT="$guided_case/empty_sess" \
  DISPLAY_MANAGER_LINK="$guided_case/dm/display-manager.service" \
  bash "$REPO_ROOT/install.sh" --guided --dry-run 2>&1)"
guided_gnome_rc=$?
if [[ $guided_gnome_rc -ne 0 ||
  "$guided_gnome_out" != *"Note: GNOME cannot lock the screen without GDM (see $REPO_ROOT/docs/installation.md)."* ||
  "$guided_gnome_out" != *"Equivalent command:"*"--de xfce --no-keyring --autologin"* ||
  "$guided_gnome_out" != *"TTY1 autologin:"* ||
  -s "$guided_case/sudo.log" ]]; then
  guided_ok=0
  guided_report+=" [gnome decline->xfce autologin rc=$guided_gnome_rc out=$guided_gnome_out]"
fi

# With light-locker installed, choosing an X11 desktop (xfce) or a discovered custom X11 session shows the note that it
# locks only under LightDM, which the TTY1 login replaces, with the XFCE lock command to clear; choosing a Wayland one
# (plasma) or Cinnamon, whose cinnamon-screensaver locks, does not, even when --preflight notes it for XFCE detected
# next to Cinnamon. The input of those ends at the login step. The X11 session has a session root of its own, so the
# hyprland runs above keep their choice 1.
printf '#!/bin/sh\nexit 0\n' >"$guided_case/light-locker"
chmod +x "$guided_case/light-locker"
mkdir -p "$guided_case/x11_sess/usr/share/xsessions" "$guided_case/x11_sess/usr/bin"
printf '#!/bin/bash\nexit 0\n' >"$guided_case/x11_sess/usr/bin/fake-x11wm"
chmod +x "$guided_case/x11_sess/usr/bin/fake-x11wm"
printf '%s\n' '[Desktop Entry]' 'Name=Fake X11 WM' 'Exec=/usr/bin/fake-x11wm' 'TryExec=/usr/bin/fake-x11wm' \
  >"$guided_case/x11_sess/usr/share/xsessions/fakewm.desktop"
guided_ll_run() {
  local input="$1" pkgs="$2" sess="$3"
  printf '%b' "$input" | env HOME="$guided_case/home" USER=testuser PATH="$guided_case/bin:$PATH" \
    GUIDED_SHELL=/bin/bash GUIDED_PKGS="$pkgs" SESSION_ROOT="$guided_case/$sess" LIGHT_LOCKER_BIN="$guided_case/light-locker" \
    DISPLAY_MANAGER_LINK="$guided_case/dm/display-manager.service" \
    bash "$REPO_ROOT/install.sh" --guided --dry-run 2>&1
}
guided_ll_x11_out="$(guided_ll_run '4\n1\n' "" empty_sess)"
guided_ll_x11_rc=$?
guided_ll_wayland_out="$(guided_ll_run '1\n' "" empty_sess)"
guided_ll_wayland_rc=$?
guided_ll_cin_out="$(guided_ll_run '8\n' "" empty_sess)"
guided_ll_cin_rc=$?
# Detected: 1) xfce, 2) cinnamon.
guided_ll_mixed_out="$(guided_ll_run '2\n' "cinnamon xfce4-session" empty_sess)"
guided_ll_mixed_rc=$?
guided_ll_custom_out="$(guided_ll_run '1\n' "" x11_sess)"
guided_ll_custom_rc=$?
if [[ $guided_ll_x11_rc -ne 0 ||
  "$guided_ll_x11_out" != *$'\nNote: light-locker locks the screen only under LightDM, which the TTY1 login replaces; use a locker that works without a display manager: xfce4-screensaver on XFCE (and clear an XFCE lock command that runs light-locker: xfconf-query -c xfce4-session -p /general/LockCommand -r), mate-screensaver on MATE, xscreensaver elsewhere (see '"$REPO_ROOT/docs/installation.md)."$'\n'* ||
  "$guided_ll_x11_out" != *"Guided dry run complete; no changes were made."* ||
  $guided_ll_wayland_rc -ne 1 || "$guided_ll_wayland_out" != *"Step 2 — Login and keyring unlock for plasma:"* ||
  "$guided_ll_wayland_out" == *$'\nNote: light-locker'* ||
  $guided_ll_cin_rc -ne 1 || "$guided_ll_cin_out" != *"Step 2 — Login and keyring unlock for cinnamon:"* ||
  "$guided_ll_cin_out" == *"light-locker"* ||
  $guided_ll_mixed_rc -ne 1 || "$guided_ll_mixed_out" != *"Step 2 — Login and keyring unlock for cinnamon:"* ||
  "$guided_ll_mixed_out" != *"Screen lock note: light-locker locks the screen only under LightDM"* ||
  "$guided_ll_mixed_out" == *$'\nNote: light-locker'* ||
  $guided_ll_custom_rc -ne 1 || "$guided_ll_custom_out" != *$'\nNote: light-locker locks the screen only under LightDM'* ||
  "$guided_ll_custom_out" != *"Step 2 — Login and keyring unlock for $guided_case/x11_sess/usr/share/xsessions/fakewm.desktop:"* ||
  -s "$guided_case/sudo.log" ]]; then
  guided_ok=0
  guided_report+=" [light-locker note x11=$guided_ll_x11_rc:$guided_ll_x11_out wayland=$guided_ll_wayland_rc:$guided_ll_wayland_out cinnamon=$guided_ll_cin_rc:$guided_ll_cin_out mixed=$guided_ll_mixed_rc:$guided_ll_mixed_out custom x11=$guided_ll_custom_rc:$guided_ll_custom_out]"
fi
unset -f guided_ll_run

# Quit at the first menu so the trace counts only discovery, before any selected-session checks.
guided_quit_trace="$guided_case/quit.trace"
guided_quit_out="$(printf 'q\n' | env HOME="$guided_case/home" USER=testuser PATH="$guided_case/bin" \
  GUIDED_SHELL=/bin/bash GUIDED_PKGS="xfce4-session i3-wm" SESSION_ROOT="$guided_case/sess" \
  DISPLAY_MANAGER_LINK="$guided_case/dm/display-manager.service" \
  PS4='+ ' bash -x "$REPO_ROOT/install.sh" --guided 2>"$guided_quit_trace")"
guided_quit_rc=$?
guided_pkg_queries="$(grep -Ec '^[+]+ pacman -T -- .* xfce4-session ' "$guided_quit_trace")"
guided_session_scans="$(grep -Ec '^[+]+ resolve_session_scan_dirs$' "$guided_quit_trace")"
guided_entry="$guided_case/sess/usr/share/wayland-sessions/hyprland.desktop"
guided_quit_menu="  1) xfce (detected built-in desktop)
  2) i3 (detected built-in desktop)
  3) Hyprland ($guided_entry — ready custom wayland session)
  4) Choose another built-in desktop to install packages for"
if [[ $guided_pkg_queries == 1 && $guided_session_scans == 1 &&
  "$guided_quit_out" == *"Detected desktop(s): xfce i3"* &&
  "$guided_quit_out" == *"Detected custom session(s): Hyprland ($guided_entry)"* &&
  "$guided_quit_out" == *"$guided_quit_menu"* ]]; then
  pass "--guided discovers desktops and custom sessions once for preflight and the selection menu"
else
  fail "--guided discovery (package queries=$guided_pkg_queries session scans=$guided_session_scans output=$guided_quit_out)"
fi
mkdir -p "$guided_case/getty.d"
guided_override="$guided_case/getty.d/lightxdm-autologin.conf"
printf '[Service]\nExecStart=\nExecStart=-/usr/bin/agetty --autologin testuser tty1\n' >"$guided_override"
guided_override_before="$(sha256sum <"$guided_override")"
guided_decline_out="$(printf '4\n3\nn\n' | env HOME="$guided_case/home" USER=testuser PATH="$guided_case/bin:$PATH" \
  GUIDED_SHELL=/bin/bash GUIDED_PKGS="" SESSION_ROOT="$guided_case/empty_sess" \
  AUTOLOGIN_DROPIN_DIR="$guided_case/getty.d" DISPLAY_MANAGER_LINK="$guided_case/dm/display-manager.service" \
  bash "$REPO_ROOT/install.sh" --guided 2>&1)"
guided_decline_rc=$?
guided_eof_out="$(printf '4\n' | env HOME="$guided_case/home" USER=testuser PATH="$guided_case/bin:$PATH" \
  GUIDED_SHELL=/bin/bash GUIDED_PKGS="" SESSION_ROOT="$guided_case/empty_sess" \
  DISPLAY_MANAGER_LINK="$guided_case/dm/display-manager.service" \
  bash "$REPO_ROOT/install.sh" --guided 2>&1)"
guided_eof_rc=$?
if [[ $guided_quit_rc -ne 0 ||
  $guided_decline_rc -ne 0 || "$guided_decline_out" != *"Equivalent command:"*"--de xfce --password-login"* ||
  "$guided_decline_out" != *"TTY1 autologin: disable ($guided_override)"* ||
  "$(sha256sum <"$guided_override")" != "$guided_override_before" ||
  "$guided_decline_out" != *"Cancelled by user; no changes were made."* ||
  $guided_eof_rc -ne 1 || "$guided_eof_out" != *"Input closed (EOF)"* ||
  -s "$guided_case/sudo.log" ]] || ! grep -Fxq '=> Cancelled by user; no changes were made.' "$guided_quit_trace"; then
  guided_ok=0
  guided_report+=" [cancel/eof quit=$guided_quit_rc:$guided_quit_out decline=$guided_decline_rc:$guided_decline_out eof=$guided_eof_rc:$guided_eof_out]"
fi

# Change the selected entry after the preview succeeds and the user confirms the live install.
cp -R "$guided_case/sess" "$guided_case/changed_sess"
guided_changed_entry="$guided_case/changed_sess/usr/share/wayland-sessions/hyprland.desktop"
# shellcheck disable=SC2016  # Expand the entry path in the child shell at confirmation.
guided_changed_out="$(printf '1\n1\ny\n' | env HOME="$guided_case/home" USER=testuser PATH="$guided_case/bin" \
  GUIDED_SHELL=/bin/bash GUIDED_PKGS="" SESSION_ROOT="$guided_case/changed_sess" \
  DISPLAY_MANAGER_LINK="$guided_case/dm/display-manager.service" GUIDED_ENTRY="$guided_changed_entry" \
  bash -c '
    source "$1"
    log() {
      echo "=> $1" >&2
      if [[ $1 == "Running: "* ]]; then
        printf "%s\n" "[Desktop Entry]" "Exec=/usr/bin/missing-after-preview" >"$GUIDED_ENTRY"
      fi
    }
    main --guided
  ' _ "$REPO_ROOT/install.sh" 2>&1)"
guided_changed_rc=$?
if [[ $guided_changed_rc -eq 1 && "$guided_changed_out" == *"Apply these changes now? [y/N]:"* &&
  "$guided_changed_out" == *"Session entry command not found: /usr/bin/missing-after-preview ($guided_changed_entry)"* &&
  ! -e "$guided_case/home/.config/lightxdm/.wayland-session-hyprland" && ! -s "$guided_case/sudo.log" ]]; then
  pass "--guided revalidates the selected session before applying changes"
else
  fail "--guided changed session (status=$guided_changed_rc output=$guided_changed_out)"
fi

guided_live_log="$guided_case/live.log"
cat >"$guided_case/run_live.sh" <<'EOF'
#!/bin/bash
source "$1/install.sh"
check_root() { :; }
authenticate_sudo() { printf 'sudo:%s\n' "${2:-}" >>"$GUIDED_LOG"; }
check_template_syntax() { :; }
check_tty1_getty() { :; }
check_template_not_self() { :; }
if [[ "${GUIDED_REAL_PKG:-0}" == "1" ]]; then
  sudo() { "$@"; }
  disable_display_managers() { printf 'dm\n' >>"$GUIDED_LOG"; }
else
  install_packages() { printf 'pkg:%s\n' "$1" >>"$GUIDED_LOG"; }
  disable_display_managers() { :; }
fi
check_session_commands() { :; }
copy_dotfiles() { printf 'copy:%s\n' "$1" >>"$GUIDED_LOG"; }
apply_shell_hook() {
  if [[ "${2:-0}" == 1 ]]; then
    printf 'Would install lightXDM shell hook (%s)\n' "$1"
  else
    printf 'hook:%s:%s\n' "$1" "$2" >>"$GUIDED_LOG"
  fi
}
_login_mode_sudo_script() { printf 'login:%s\n' "${*:2}" >>"$GUIDED_LOG"; }
configure_pam() { printf 'pam:%s\n' "$1" >>"$GUIDED_LOG"; }
configure_gnome_session_type() { :; }
save_install_choices() { printf 'save:%s\n' "$1" >>"$GUIDED_LOG"; }
main --guided
EOF
guided_live_out="$(printf '4\n3\ny\ny\n' | env HOME="$guided_case/home" USER=otheruser PATH="$guided_case/bin:$PATH" \
  GUIDED_SHELL=/usr/bin/fish GUIDED_PKGS="" SESSION_ROOT="$guided_case/empty_sess" \
  DISPLAY_MANAGER_LINK="$guided_case/dm/display-manager.service" \
  GUIDED_LOG="$guided_live_log" \
  bash "$guided_case/run_live.sh" "$REPO_ROOT" 2>&1)"
guided_live_rc=$?
: >"$guided_live_log.picture"
mkdir -p "$guided_case/live_picture_home"
guided_picture_out="$(printf '4\n2\ny\ny\n' | env HOME="$guided_case/live_picture_home" USER=testuser PATH="$guided_case/bin:$PATH" \
  GUIDED_SHELL=/usr/bin/fish GUIDED_PKGS="" SESSION_ROOT="$guided_case/empty_sess" \
  DISPLAY_MANAGER_LINK="$guided_case/dm/display-manager.service" \
  GUIDED_LOG="$guided_live_log.picture" \
  bash "$guided_case/run_live.sh" "$REPO_ROOT" 2>&1)"
guided_picture_rc=$?
guided_pkg_fail_log="$guided_case/live_pkg_fail.log"
: >"$guided_pkg_fail_log"
mkdir -p "$guided_case/pkg_fail_home" "$guided_case/empty_db"
guided_pkg_fail_out="$(printf '4\n1\ny\ny\n' | env HOME="$guided_case/pkg_fail_home" USER=testuser PATH="$guided_case/bin:$PATH" \
  GUIDED_SHELL=/usr/bin/fish GUIDED_PKGS="" SESSION_ROOT="$guided_case/empty_sess" \
  DISPLAY_MANAGER_LINK="$guided_case/dm/display-manager.service" \
  PACMAN_DB_DIR="$guided_case/empty_db" GUIDED_REAL_PKG=1 GUIDED_LOG="$guided_pkg_fail_log" \
  bash "$guided_case/run_live.sh" "$REPO_ROOT" 2>&1)"
guided_pkg_fail_rc=$?
set -e
guided_live_steps="$(cat "$guided_live_log" 2>/dev/null || true)"
if [[ $guided_live_rc -ne 0 || "$guided_live_out" != *"Running:"*"--de xfce --password-login --setup-shell fish"* ||
  "$guided_live_out" != *"lightXDM install complete!"* ||
  "$(grep -Fxc 'id -un' "$guided_live_log")" != 1 ||
  "$guided_live_steps" != *$'sudo:testuser\npkg:xfce\ncopy:xfce\nhook:fish:0\nlogin:--disable --require-password\npam:xfce\nsave:xfce'* ]]; then
  guided_ok=0
  guided_report+=" [live confirm rc=$guided_live_rc steps=$guided_live_steps out=$guided_live_out]"
fi
if [[ $guided_picture_rc -ne 0 || "$guided_picture_out" != *"TTY1 requires a password, but not your user name"* ]] ||
  ! grep -Fxq 'login:--preset-user testuser --picture tux' "$guided_live_log.picture"; then
  guided_ok=0
  guided_report+=" [live picture rc=$guided_picture_rc steps=$(<"$guided_live_log.picture") out=$guided_picture_out]"
fi
guided_pkg_fail_steps="$(cat "$guided_pkg_fail_log" 2>/dev/null || true)"
if [[ $guided_pkg_fail_rc -eq 0 ||
  "$guided_pkg_fail_out" != *"Installing required packages for xfce..."* ||
  "$guided_pkg_fail_out" != *"Install stopped during install_packages; already done: none"* ||
  "$guided_pkg_fail_out" == *"lightXDM install complete!"* ||
  "${guided_pkg_fail_steps##*sudo:testuser}" != $'\npacman:-S' ]]; then
  guided_ok=0
  guided_report+=" [live pacman fail rc=$guided_pkg_fail_rc steps=$guided_pkg_fail_steps out=$guided_pkg_fail_out]"
fi

printf '#!/bin/bash\nexit 0\n' >"$guided_case/bin/uwsm"
chmod +x "$guided_case/bin/uwsm"
mkdir -p "$guided_case/uwsm_yes_home" "$guided_case/uwsm_no_home" "$guided_case/uwsm_entry_sess/usr/share/wayland-sessions"
guided_uwsm_live_yes_log="$guided_case/uwsm_live_yes.log"
: >"$guided_uwsm_live_yes_log"
guided_uwsm_live_no_log="$guided_case/uwsm_live_no.log"
: >"$guided_uwsm_live_no_log"
set +e
guided_uwsm_live_yes_out="$(printf '1\ny\n1\ny\n' | env HOME="$guided_case/uwsm_yes_home" USER=testuser PATH="$guided_case/bin" \
  GUIDED_SHELL=/bin/bash GUIDED_PKGS="" SESSION_ROOT="$guided_case/sess" \
  DISPLAY_MANAGER_LINK="$guided_case/dm/display-manager.service" \
  GUIDED_LOG="$guided_uwsm_live_yes_log" \
  bash "$guided_case/run_live.sh" "$REPO_ROOT" 2>&1)"
guided_uwsm_live_yes_rc=$?
guided_uwsm_existing_out="$(printf '1\n1\n' | env HOME="$guided_case/uwsm_yes_home" USER=testuser PATH="$guided_case/bin" \
  GUIDED_SHELL=/bin/bash GUIDED_PKGS="" SESSION_ROOT="$guided_case/sess" \
  DISPLAY_MANAGER_LINK="$guided_case/dm/display-manager.service" \
  bash "$REPO_ROOT/install.sh" --dry-run --guided 2>&1)"
guided_uwsm_existing_rc=$?
guided_uwsm_live_no_out="$(printf '1\nn\n1\ny\n' | env HOME="$guided_case/uwsm_no_home" USER=testuser PATH="$guided_case/bin" \
  GUIDED_SHELL=/bin/bash GUIDED_PKGS="" SESSION_ROOT="$guided_case/sess" \
  DISPLAY_MANAGER_LINK="$guided_case/dm/display-manager.service" \
  GUIDED_LOG="$guided_uwsm_live_no_log" \
  bash "$guided_case/run_live.sh" "$REPO_ROOT" 2>&1)"
guided_uwsm_live_no_rc=$?
mkdir -p "$guided_case/uwsm_entry_sess/usr/bin"
printf '#!/bin/bash\nexit 0\n' >"$guided_case/uwsm_entry_sess/usr/bin/fake-hyprland"
chmod +x "$guided_case/uwsm_entry_sess/usr/bin/fake-hyprland"
cat >"$guided_case/uwsm_entry_sess/usr/share/wayland-sessions/hyprland-uwsm.desktop" <<'EOF'
[Desktop Entry]
Name=Hyprland (uwsm)
Exec=uwsm start -- /usr/bin/fake-hyprland
DesktopNames=Hyprland
EOF
guided_uwsm_already_out="$(printf '1\n1\n' | env HOME="$guided_case/home" USER=testuser PATH="$guided_case/bin" \
  GUIDED_SHELL=/bin/bash GUIDED_PKGS="" SESSION_ROOT="$guided_case/uwsm_entry_sess" \
  DISPLAY_MANAGER_LINK="$guided_case/dm/display-manager.service" \
  bash "$REPO_ROOT/install.sh" --dry-run --guided 2>&1)"
guided_uwsm_already_rc=$?
set -e
rm -f "$guided_case/bin/uwsm"
if [[ $guided_uwsm_live_yes_rc -ne 0 ||
  "$guided_uwsm_live_yes_out" != *"Start the compositor through uwsm (--uwsm)? [y/N]:"* ||
  "$guided_uwsm_live_yes_out" != *"Running:"*"--install-session "*"hyprland.desktop --wayland --uwsm"* ]] ||
  ! grep -Fxq 'exec uwsm start -- /usr/bin/fake-hyprland' "$guided_case/uwsm_yes_home/.config/lightxdm/.wayland-session-hyprland" ||
  [[ $guided_uwsm_existing_rc -ne 0 ||
  "$guided_uwsm_existing_out" == *"Start the compositor through uwsm"* ||
  "$guided_uwsm_existing_out" == *"--uwsm"* ||
  "$guided_uwsm_existing_out" != *"template=reuse $guided_case/uwsm_yes_home/.config/lightxdm/.wayland-session-hyprland"* ||
  $guided_uwsm_live_no_rc -ne 0 ||
  "$guided_uwsm_live_no_out" != *"Start the compositor through uwsm (--uwsm)? [y/N]:"* ||
  "$guided_uwsm_live_no_out" == *"--wayland --uwsm"* ]] ||
  ! grep -Fxq 'exec /usr/bin/fake-hyprland' "$guided_case/uwsm_no_home/.config/lightxdm/.wayland-session-hyprland" ||
  [[ $guided_uwsm_already_rc -ne 0 ||
  "$guided_uwsm_already_out" != *"hyprland-uwsm.desktop"* ||
  "$guided_uwsm_already_out" == *"Start the compositor through uwsm"* ||
  "$guided_uwsm_already_out" == *"--uwsm"* ]]; then
  guided_ok=0
  guided_report+=" [live uwsm yes=$guided_uwsm_live_yes_rc existing=$guided_uwsm_existing_rc no=$guided_uwsm_live_no_rc already=$guided_uwsm_already_rc]"
fi

mkdir -p "$guided_case/edge_ovf" "$guided_case/edge_sym" "$guided_case/edge_inc" "$guided_case/edge_ro"
set +e
guided_ovf_out="$(printf '18446744073709551617\n4\n3\nn\n' | env HOME="$guided_case/edge_ovf" USER=testuser PATH="$guided_case/bin:$PATH" \
  GUIDED_SHELL=/bin/bash GUIDED_PKGS="" SESSION_ROOT="$guided_case/empty_sess" \
  DISPLAY_MANAGER_LINK="$guided_case/dm/display-manager.service" \
  bash "$REPO_ROOT/install.sh" --guided --dry-run 2>&1)"
guided_ovf_rc=$?
set -e
if [[ $guided_ovf_rc -ne 0 || "$guided_ovf_out" != *"Selection out of range (18446744073709551617)"* ||
  "$guided_ovf_out" != *"Equivalent command: $CMD_INSTALL --de xfce --password-login"$'\n'* ]]; then
  guided_ok=0
  guided_report+=" [step1 overflow rc=$guided_ovf_rc out=$guided_ovf_out]"
fi

: >"$guided_case/edge_sym/ztarget"
ln -s ztarget "$guided_case/edge_sym/.zprofile"
set +e
guided_sym_out="$(printf '1\n3\n' | env HOME="$guided_case/edge_sym" USER=testuser PATH="$guided_case/bin:$PATH" \
  GUIDED_SHELL=/usr/bin/zsh GUIDED_PKGS="" SESSION_ROOT="$guided_case/empty_sess" \
  DISPLAY_MANAGER_LINK="$guided_case/dm/display-manager.service" \
  bash "$REPO_ROOT/install.sh" --guided --dry-run 2>&1)"
guided_sym_rc=$?
set -e
if [[ $guided_sym_rc -ne 0 || "$guided_sym_out" != *"Refusing symlinked shell configuration file"* ||
  "$guided_sym_out" != *"--shell-snippet zsh"* ||
  "$guided_sym_out" != *"Guided dry run complete"* ||
  "$guided_sym_out" == *"Configure auto-start hook"* ||
  "$guided_sym_out" != *"Equivalent command: $CMD_INSTALL --de plasma --password-login"$'\n'* ]]; then
  guided_ok=0
  guided_report+=" [symlink zprofile fallback rc=$guided_sym_rc out=$guided_sym_out]"
fi

printf '# >>> lightXDM TTY1 auto-start >>>\n' >"$guided_case/edge_inc/.zprofile"
set +e
guided_inc_out="$(printf '1\n3\n' | env HOME="$guided_case/edge_inc" USER=testuser PATH="$guided_case/bin:$PATH" \
  GUIDED_SHELL=/usr/bin/zsh GUIDED_PKGS="" SESSION_ROOT="$guided_case/empty_sess" \
  DISPLAY_MANAGER_LINK="$guided_case/dm/display-manager.service" \
  bash "$REPO_ROOT/install.sh" --guided --dry-run 2>&1)"
guided_inc_rc=$?
set -e
if [[ $guided_inc_rc -ne 0 || "$guided_inc_out" != *"Found incomplete lightXDM hook markers"* ||
  "$guided_inc_out" != *"--shell-snippet zsh"* ||
  "$guided_inc_out" != *"Guided dry run complete"* ||
  "$guided_inc_out" == *"Configure auto-start hook"* ||
  "$guided_inc_out" != *"Equivalent command: $CMD_INSTALL --de plasma --password-login"$'\n'* ]]; then
  guided_ok=0
  guided_report+=" [incomplete markers fallback rc=$guided_inc_rc out=$guided_inc_out]"
fi

: >"$guided_case/edge_ro/.zprofile"
chmod 444 "$guided_case/edge_ro/.zprofile"
guided_ro_log="$guided_case/live_ro.log"
set +e
guided_ro_out="$(printf '4\n3\ny\n' | env HOME="$guided_case/edge_ro" USER=testuser PATH="$guided_case/bin:$PATH" \
  GUIDED_SHELL=/usr/bin/zsh GUIDED_PKGS="" SESSION_ROOT="$guided_case/empty_sess" \
  DISPLAY_MANAGER_LINK="$guided_case/dm/display-manager.service" \
  GUIDED_LOG="$guided_ro_log" \
  bash "$guided_case/run_live.sh" "$REPO_ROOT" 2>&1)"
guided_ro_rc=$?
set -e
guided_ro_steps="$(cat "$guided_ro_log" 2>/dev/null || true)"
chmod 644 "$guided_case/edge_ro/.zprofile" 2>/dev/null || true
if [[ $guided_ro_rc -ne 0 || "$guided_ro_out" != *"Cannot write shell configuration file"* ||
  "$guided_ro_out" != *"--shell-snippet zsh"* ||
  "$guided_ro_out" != *"Equivalent command: $CMD_INSTALL --de xfce --password-login"$'\n'* ||
  "$guided_ro_out" != *"=> Running: $CMD_INSTALL --de xfce --password-login"$'\n'* ||
  "$guided_ro_out" != *"lightXDM install complete!"* ||
  "$guided_ro_steps" != *$'sudo:testuser\npkg:xfce\ncopy:xfce\nlogin:--disable --require-password\npam:xfce\nsave:xfce'* ||
  "$guided_ro_steps" == *"hook:"* ]]; then
  guided_ok=0
  guided_report+=" [readonly zprofile live rc=$guided_ro_rc steps=$guided_ro_steps out=$guided_ro_out]"
fi

if [[ $guided_ok -eq 1 ]]; then
  pass "install.sh --guided interactive onboarding (preflight gate, custom/built-in menus, GNOME confirm, shell hook, preview, cancel/EOF, live confirm)"
else
  fail "install.sh --guided onboarding checks:$guided_report"
fi

# --guided Step 2 flags the autologin option with a note only when an enabled DM logs DESKTOP_USER in without a password,
# keeping default choice 1 -> --password-login --picture arch and leaving secondary-account Step 2 skip untouched.
guided_dm_autologin_case() (
  local root="$guided_case/dm_autologin" sddm_dir="$guided_case/dm_autologin/sddm.conf.d"
  local out="" rc=0
  rm -rf "$root"
  mkdir -p "$sddm_dir" "$root/home" "$root/sec/etc/lightxdm" "$root/sec/etc/pam.d" "$root/sec/getty.d" "$root/sec/home"
  : >"$guided_case/sudo.log"

  run_guided_dm() {
    local input="$1" sess="$2"
    shift 2
    printf '%b' "$input" | env HOME="$root/home" USER=testuser PATH="$guided_case/bin" \
      GUIDED_SHELL=/bin/bash GUIDED_PKGS="" SESSION_ROOT="$guided_case/$sess" \
      DISPLAY_MANAGER_LINK="$guided_case/dm/display-manager.service" \
      SDDM_CONF_DIRS="$sddm_dir" SDDM_CONF="$root/no-sddm.conf" \
      DM_STATE_FILE="$root/sec/etc/lightxdm/disabled-display-managers" \
      "$@" bash "$REPO_ROOT/install.sh" --guided --dry-run 2>&1
  }

  printf '[Autologin]\nUser=testuser\n' >"$sddm_dir/autologin.conf"

  # 1. Built-in desktop with matching SDDM autologin: Step 2 carries label and note, default "1" and empty still ask for the password.
  for choice in "1" ""; do
    rc=0
    out="$(run_guided_dm "4\n${choice}\n" empty_sess GUIDED_DM=sddm.service)" || rc=$?
    if [[ $rc -ne 0 ||
      "$out" != *"Display manager autologin: sddm logs testuser in without a password;"* ||
      "$out" != *"Note: sddm currently logs testuser in without a password; pick 5 to keep that on TTY1"* ||
      "$out" != *"  5) Passwordless TTY1 autologin (--no-keyring --autologin; keyring cannot auto-unlock) (matches your current sddm autologin)"* ||
      "$out" != *"Equivalent command: $CMD_INSTALL --de xfce --password-login --picture arch"$'\n'* ||
      "$out" == *"--autologin"$'\n'* || -s "$guided_case/sudo.log" ]]; then
      echo "builtin default (${choice:-empty}) failed (rc=$rc): $out"
      return 1
    fi
  done

  # 2. Built-in desktop choosing option 5 selects --no-keyring --autologin.
  rc=0
  out="$(run_guided_dm '4\n5\n' empty_sess GUIDED_DM=sddm.service)" || rc=$?
  if [[ $rc -ne 0 ||
    "$out" != *"Equivalent command: $CMD_INSTALL --de xfce --no-keyring --autologin"$'\n'* ||
    -s "$guided_case/sudo.log" ]]; then
    echo "builtin option 5 failed (rc=$rc): $out"
    return 1
  fi

  # The first two options choose a picture for TTY1, the third asks for the user name.
  local pick=""
  for pick in "4\n1\n|empty_sess|--de xfce|arch" "4\n2\n|empty_sess|--de xfce|tux" "1\n1\n|sess|hyprland.desktop --wayland|arch" "1\n2\n|sess|hyprland.desktop --wayland|tux"; do
    IFS='|' read -r -a pick <<<"$pick"
    rc=0
    out="$(run_guided_dm "${pick[0]}" "${pick[1]}")" || rc=$?
    if [[ $rc -ne 0 || "$out" != *"Equivalent command: $CMD_INSTALL "*"${pick[2]} --password-login --picture ${pick[3]}"$'\n'* ||
      "$out" != *"TTY1 login: ask only for the password of testuser, picture ${pick[3]} ("* ]]; then
      echo "picture choice ${pick[*]} failed (rc=$rc): $out"
      return 1
    fi
  done
  for pick in "4\n3\n|empty_sess|--de xfce" "1\n3\n|sess|hyprland.desktop --wayland"; do
    IFS='|' read -r -a pick <<<"$pick"
    rc=0
    out="$(run_guided_dm "${pick[0]}" "${pick[1]}")" || rc=$?
    if [[ $rc -ne 0 || "$out" != *"Equivalent command: $CMD_INSTALL "*"${pick[2]} --password-login"$'\n'* ||
      "$out" == *"TTY1 login: ask only for the password"* ]]; then
      echo "user name choice ${pick[*]} failed (rc=$rc): $out"
      return 1
    fi
  done

  # 3. Custom session with matching SDDM autologin: Step 2 option 6 carries label and note, default "1" still asks for the password.
  rc=0
  out="$(run_guided_dm '1\n1\n' sess GUIDED_DM=sddm.service)" || rc=$?
  if [[ $rc -ne 0 ||
    "$out" != *"Note: sddm currently logs testuser in without a password; pick 6 to keep that on TTY1"* ||
    "$out" != *"  6) Passwordless TTY1 autologin (--no-keyring --autologin; keyring cannot auto-unlock) (matches your current sddm autologin)"* ||
    "$out" != *"Equivalent command:"*"hyprland.desktop --wayland --password-login --picture arch"$'\n'* ||
    -s "$guided_case/sudo.log" ]]; then
    echo "custom default 1 failed (rc=$rc): $out"
    return 1
  fi

  # 4. Another user in SDDM config -> no label and no note in Step 2.
  printf '[Autologin]\nUser=otheruser\n' >"$sddm_dir/autologin.conf"
  rc=0
  out="$(run_guided_dm '4\n1\n' empty_sess GUIDED_DM=sddm.service)" || rc=$?
  if [[ $rc -ne 0 || "$out" == *"matches your current"* || "$out" == *"currently logs"* ||
    "$out" == *"Display manager autologin"* ||
    "$out" != *"Equivalent command: $CMD_INSTALL --de xfce --password-login --picture arch"$'\n'* ]]; then
    echo "other-user case failed (rc=$rc): $out"
    return 1
  fi

  # 5. A secondary account keeps its SDDM session choice even when a handover would be unsafe.
  printf '[Autologin]\nUser=testuser\nSession=xfce.desktop\n' >"$sddm_dir/autologin.conf"
  chmod 755 "$root/sec/etc/lightxdm"
  printf '%s\n' "$((EUID + 1))" >"$root/sec/etc/lightxdm/owner-uid"
  chmod 644 "$root/sec/etc/lightxdm/owner-uid"
  printf 'bad name\n' >"$root/sec/etc/lightxdm/disabled-display-managers"
  printf '#%%PAM-1.0\nauth include system-local-login\nsession include system-local-login\n' >"$root/sec/etc/pam.d/login"
  local before
  before="$(sha256sum "$root/sec/etc/lightxdm/"* "$root/sec/etc/pam.d/login")"
  rc=0
  out="$(printf '1\n' | env -u SUDO_USER -u XDG_STATE_HOME -u XDG_CONFIG_HOME -u ZDOTDIR \
    HOME="$root/sec/home" USER=testuser PATH="$guided_case/bin:$PATH" \
    GUIDED_SHELL=/bin/bash GUIDED_PKGS="plasma-desktop xfce4-session" GUIDED_DM=sddm.service GUIDED_GETTY=masked \
    SESSION_ROOT="$guided_case/empty_sess" \
    DISPLAY_MANAGER_LINK="$guided_case/dm/display-manager.service" \
    SDDM_CONF_DIRS="$sddm_dir" SDDM_CONF="$root/no-sddm.conf" \
    MACHINE_OWNER_FILE="$root/sec/etc/lightxdm/owner-uid" \
    LOGIN_FILE="$root/sec/etc/pam.d/login" \
    DM_STATE_FILE="$root/sec/etc/lightxdm/disabled-display-managers" \
    PAM_KEYRING_STATE="$root/sec/etc/lightxdm/pam-keyring" \
    PAM_LOGIN_BASE_STATE="$root/sec/etc/lightxdm/pam-login-base" \
    GNOME_SESSION_TYPE_DEST="$root/sec/etc/lightxdm/gnome-session-type.conf" \
    AUTOLOGIN_DROPIN_DIR="$root/sec/getty.d" OVERRIDE_DIR="$root/sec/getty.d" \
    bash "$REPO_ROOT/install.sh" --guided --dry-run 2>&1)" || rc=$?
  if [[ $rc -ne 0 || "$out" == *"Step 2"* || "$out" == *"matches your current"* ||
    "$out" != *"getty@tty1.service: WARN (masked"* || "$out" != *"Preflight: PASS"* ||
    "$out" != *"Display managers: sddm enabled"*"shared login settings unchanged"* ||
    "$out" != *"Display manager autologin: sddm logs testuser in without a password"* ||
    "$out" != *"  1) xfce (detected built-in desktop) (your current sddm session)"* ||
    "$out" == *"install will disable"* || "$out" == *"--autologin"* ||
    "$out" != *"Skipping login and keyring settings (home files only)."* ||
    "$out" != *"Equivalent command: $CMD_INSTALL --de xfce"$'\n'* ||
    "$out" != *"Guided dry run complete"* || -s "$guided_case/sudo.log" || -n "$(ls -A "$root/sec/home")" ||
    "$(sha256sum "$root/sec/etc/lightxdm/"* "$root/sec/etc/pam.d/login")" != "$before" ]]; then
    echo "secondary-account case failed (rc=$rc): $out"
    return 1
  fi
)
if guided_dm_auto_out="$(guided_dm_autologin_case 2>&1)"; then
  pass "install.sh --guided labels matching autologin with password login as the default and lets secondary accounts continue without a handover"
else
  fail "install.sh --guided display-manager autologin: $guided_dm_auto_out"
fi

# --guided Step 1 moves the enabled DM's mapped built-in or custom session to position 1 with "(your current <dm> session)".
guided_dm_session_case() (
  local root="$guided_case/dm_session"
  local home="$root/home" sddm_dir="$root/sddm.conf.d" lightdm_file="$root/lightdm.conf"
  local dm_state="$root/disabled-display-managers"
  local out="" rc=0
  rm -rf "$root"
  mkdir -p "$home" "$sddm_dir" "$root/empty-sddm.d"
  : >"$guided_case/sudo.log"

  run_guided_dm_sess() {
    local input="$1" sess="$2" pkgs="$3" dm="$4"
    shift 4
    printf '%b' "$input" | env HOME="$home" USER=testuser PATH="$guided_case/bin" \
      GUIDED_SHELL=/bin/bash GUIDED_PKGS="$pkgs" GUIDED_DM="$dm" \
      SESSION_ROOT="$guided_case/$sess" \
      DISPLAY_MANAGER_LINK="$guided_case/dm/display-manager.service" \
      DM_STATE_FILE="$dm_state" \
      SDDM_CONF_DIRS="$root/empty-sddm.d" SDDM_CONF="$root/no-sddm.conf" \
      LIGHTDM_CONF="$root/no-lightdm.conf" \
      GDM_CUSTOM_CONF="$root/no-gdm.conf" \
      LXDM_CONF="$root/no-lxdm.conf" \
      "$@" bash "$REPO_ROOT/install.sh" --guided --dry-run 2>&1
  }

  # 1. SDDM Session=i3.desktop with plasma+i3 detected -> entry 1 is i3 with suffix, picking 1 selects --de i3.
  printf '[Autologin]\nSession=i3.desktop\n' >"$sddm_dir/autologin.conf"
  local want_sddm_menu="  1) i3 (detected built-in desktop) (your current sddm session)
  2) plasma (detected built-in desktop)
  3) Choose another built-in desktop to install packages for"
  rc=0
  out="$(run_guided_dm_sess '1\n3\n' empty_sess "plasma-desktop i3-wm" sddm.service \
    SDDM_CONF_DIRS="$sddm_dir")" || rc=$?
  if [[ $rc -ne 0 || "$out" != *"$want_sddm_menu"* ||
    "$out" != *"Display manager session: sddm starts i3 — suggested --de i3"* ||
    "$out" != *"Equivalent command: $CMD_INSTALL --de i3 --password-login"$'\n'* ||
    -s "$guided_case/sudo.log" ]]; then
    echo "sddm i3 reorder failed (rc=$rc): $out"
    return 1
  fi

  # 2. LightDM user-session=i3.desktop -> entry 1 is i3 with "(your current lightdm session)".
  printf '[Seat:*]\nuser-session=i3.desktop\n' >"$lightdm_file"
  local want_lightdm_menu="  1) i3 (detected built-in desktop) (your current lightdm session)
  2) plasma (detected built-in desktop)
  3) Choose another built-in desktop to install packages for"
  rc=0
  out="$(run_guided_dm_sess 'q\n' empty_sess "plasma-desktop i3-wm" lightdm.service \
    LIGHTDM_CONF="$lightdm_file")" || rc=$?
  if [[ $rc -ne 0 || "$out" != *"$want_lightdm_menu"* || -s "$guided_case/sudo.log" ]]; then
    echo "lightdm i3 reorder failed (rc=$rc): $out"
    return 1
  fi

  # 3. Custom session promoted ahead of built-in desktops with suffix; picking 1 selects --install-session.
  printf '[Autologin]\nSession=hyprland.desktop\n' >"$sddm_dir/autologin.conf"
  local hypr_entry="$guided_case/sess/usr/share/wayland-sessions/hyprland.desktop"
  local want_custom_menu="  1) Hyprland ($hypr_entry — ready custom wayland session) (your current sddm session)
  2) plasma (detected built-in desktop)
  3) i3 (detected built-in desktop)
  4) Choose another built-in desktop to install packages for"
  rc=0
  out="$(run_guided_dm_sess '1\n3\n' sess "plasma-desktop i3-wm" sddm.service \
    SDDM_CONF_DIRS="$sddm_dir")" || rc=$?
  if [[ $rc -ne 0 || "$out" != *"$want_custom_menu"* ||
    "$out" != *"Equivalent command:"*"--install-session "*"hyprland.desktop --wayland --password-login"$'\n'* ||
    -s "$guided_case/sudo.log" ]]; then
    echo "sddm custom hyprland reorder failed (rc=$rc): $out"
    return 1
  fi

  # 4. Unknown session, symlinked ~/.dmrc, and non-enabled DM keep plasma first without suffix.
  local want_default_menu="  1) plasma (detected built-in desktop)
  2) i3 (detected built-in desktop)
  3) Choose another built-in desktop to install packages for"
  printf '[Autologin]\nSession=unknown-wm.desktop\n' >"$sddm_dir/autologin.conf"
  rc=0
  out="$(run_guided_dm_sess 'q\n' empty_sess "plasma-desktop i3-wm" sddm.service \
    SDDM_CONF_DIRS="$sddm_dir")" || rc=$?
  if [[ $rc -ne 0 || "$out" != *"$want_default_menu"* || "$out" == *"your current"* ]]; then
    echo "unknown session changed guided menu (rc=$rc): $out"
    return 1
  fi

  printf '[Desktop]\nSession=i3.desktop\n' >"$root/real-dmrc"
  ln -s "$root/real-dmrc" "$home/.dmrc"
  rc=0
  out="$(run_guided_dm_sess 'q\n' empty_sess "plasma-desktop i3-wm" gdm.service)" || rc=$?
  rm -f "$home/.dmrc"
  if [[ $rc -ne 0 || "$out" != *"$want_default_menu"* || "$out" == *"your current"* ]]; then
    echo "symlinked dmrc changed guided menu (rc=$rc): $out"
    return 1
  fi

  printf '[Autologin]\nSession=i3.desktop\n' >"$sddm_dir/autologin.conf"
  rc=0
  out="$(run_guided_dm_sess 'q\n' empty_sess "plasma-desktop i3-wm" "" \
    SDDM_CONF_DIRS="$sddm_dir")" || rc=$?
  if [[ $rc -ne 0 || "$out" != *"$want_default_menu"* || "$out" == *"your current"* ]]; then
    echo "non-enabled dm changed guided menu (rc=$rc): $out"
    return 1
  fi
)
if guided_dm_sess_out="$(guided_dm_session_case 2>&1)"; then
  pass "install.sh --guided Step 1 promotes enabled display-manager session to position 1 with suffix"
else
  fail "install.sh --guided display-manager session: $guided_dm_sess_out"
fi

# Non-owner and unowned --guided runs skip Step 2 and shared login flags while fresh-machine installs keep them.
guided_owner_case() (
  local root="$guided_case/owner_cases" other_uid="$((EUID + 1))"
  local sec="$root/secondary" unowned="$root/unowned" fresh="$root/fresh"
  local out="" rc=0
  mkdir -p "$sec"/{etc/lightxdm,etc/pam.d,getty.d,home_dry,home_custom,home_live} \
    "$unowned"/{etc/lightxdm,etc/pam.d,getty.d,home_dry,home_live} \
    "$fresh"/{etc/pam.d,getty.d,home}
  chmod 755 "$sec/etc/lightxdm" "$unowned/etc/lightxdm"
  printf '%s\n' "$other_uid" >"$sec/etc/lightxdm/owner-uid"
  chmod 644 "$sec/etc/lightxdm/owner-uid"
  printf '#%%PAM-1.0\nauth include system-local-login\nsession include system-local-login\n' >"$sec/etc/pam.d/login"
  cp "$sec/etc/pam.d/login" "$unowned/etc/pam.d/login"
  cp "$sec/etc/pam.d/login" "$unowned/etc/pam.d/login.lightxdm.bak"
  # The auth line of lightXDM 1.1.0, whose installations have no owner record.
  printf 'auth       optional   pam_gnome_keyring.so\n' >>"$unowned/etc/pam.d/login"
  local old_line_note="=> WARNING: $unowned/etc/pam.d/login has a keyring line of an older lightXDM (auth       optional   pam_gnome_keyring.so), which accepts a wrong password when no other rule decides. This run does not change that file; the machine login owner replaces the line with: $CMD_INSTALL --update"
  printf 'gnome\n' >"$unowned/etc/lightxdm/pam-keyring"
  cp "$sec/etc/pam.d/login" "$fresh/etc/pam.d/login"
  local sec_before="" unowned_before=""
  sec_before="$(sha256sum -- "$sec/etc/lightxdm/owner-uid" "$sec/etc/pam.d/login")"
  unowned_before="$(sha256sum -- "$unowned/etc/pam.d/login" "$unowned/etc/pam.d/login.lightxdm.bak" "$unowned/etc/lightxdm/pam-keyring")"
  : >"$guided_case/sudo.log"

  local -a sec_env=(
    env -u SUDO_USER -u XDG_STATE_HOME -u XDG_CONFIG_HOME -u ZDOTDIR
    USER=testuser PATH="$guided_case/bin:$PATH"
    GUIDED_PKGS="" DISPLAY_MANAGER_LINK="$guided_case/dm/display-manager.service"
    MACHINE_OWNER_FILE="$sec/etc/lightxdm/owner-uid"
    LOGIN_FILE="$sec/etc/pam.d/login"
    DM_STATE_FILE="$sec/etc/lightxdm/disabled-display-managers"
    PAM_KEYRING_STATE="$sec/etc/lightxdm/pam-keyring"
    PAM_LOGIN_BASE_STATE="$sec/etc/lightxdm/pam-login-base"
    GNOME_SESSION_TYPE_DEST="$sec/etc/lightxdm/gnome-session-type.conf"
    AUTOLOGIN_DROPIN_DIR="$sec/getty.d" OVERRIDE_DIR="$sec/getty.d"
  )
  # 1. Secondary account: built-in desktop --guided --dry-run (input only for Step 1).
  rc=0
  out="$(printf '4\n' | "${sec_env[@]}" HOME="$sec/home_dry" GUIDED_SHELL=/bin/bash \
    SESSION_ROOT="$guided_case/empty_sess" bash "$REPO_ROOT/install.sh" --guided --dry-run 2>&1)" || rc=$?
  if [[ $rc -ne 0 || "$out" == *"Step 2"* ||
    "$out" != *"Machine login owner: UID $other_uid"* ||
    "$out" != *"Shared login configuration is skipped for testuser (UID $EUID)."* ||
    "$out" != *"Skipping login and keyring settings (home files only)."* ||
    "$out" != *"Equivalent command: $CMD_INSTALL --de xfce"$'\n'* ||
    "$out" != *"Packages: skipped (home files only)"* ||
    "$out" != *"Guided dry run complete; no changes were made."* ||
    -e "$sec/home_dry/.xinitrc" || -s "$guided_case/sudo.log" ]]; then
    echo "secondary builtin dry-run failed (rc=$rc): $out"
    return 1
  fi

  # 2. Secondary account: custom Wayland session + zsh hook --guided --dry-run (input for Step 1 and Step 3 only).
  rc=0
  out="$(printf '1\n\n' | "${sec_env[@]}" HOME="$sec/home_custom" PATH="$guided_case/bin" \
    GUIDED_SHELL=/usr/bin/zsh SESSION_ROOT="$guided_case/sess" \
    bash "$REPO_ROOT/install.sh" --guided --dry-run 2>&1)" || rc=$?
  if [[ $rc -ne 0 || "$out" == *"Step 2"* ||
    "$out" != *"Shared login configuration is skipped for testuser (UID $EUID)."* ||
    "$out" != *"Equivalent command: $CMD_INSTALL --install-session $guided_case/sess/usr/share/wayland-sessions/hyprland.desktop --wayland --setup-shell zsh"$'\n'* ||
    "$out" != *"Packages: skipped (home files only)"* ||
    "$out" != *"Shell hook (zsh): would create $sec/home_custom/.zprofile"* ||
    "$out" != *"Guided dry run complete; no changes were made."* ||
    -e "$sec/home_custom/.config/lightxdm/.wayland-session-hyprland" || -s "$guided_case/sudo.log" ]]; then
    echo "secondary custom dry-run failed (rc=$rc): $out"
    return 1
  fi

  # 3. Secondary account: live --guided home-only install (Step 1 + confirm 'y', zero sudo).
  rc=0
  out="$(printf '4\ny\n' | "${sec_env[@]}" HOME="$sec/home_live" GUIDED_SHELL=/bin/bash \
    SESSION_ROOT="$guided_case/empty_sess" bash "$REPO_ROOT/install.sh" --guided 2>&1)" || rc=$?
  if [[ $rc -ne 0 || "$out" == *"Step 2"* ||
    "$out" != *"Equivalent command: $CMD_INSTALL --de xfce"$'\n'* ||
    "$out" != *"=> Running: $CMD_INSTALL --de xfce"$'\n'* ||
    "$out" != *"Configured the xfce home files for testuser."* || "$out" == *"accepts a wrong password"* ||
    ! -f "$sec/home_live/.xinitrc" || ! -f "$sec/home_live/.bash_profile" ||
    ! -f "$sec/home_live/.local/state/lightxdm/install-choices" ||
    "$(sha256sum -- "$sec/etc/lightxdm/owner-uid" "$sec/etc/pam.d/login")" != "$sec_before" ||
    -s "$guided_case/sudo.log" ]]; then
    echo "secondary live failed (rc=$rc): $out"
    return 1
  fi

  # 4. Unowned existing install: --guided --dry-run and live --guided stay home-only without writing owner-uid.
  local -a unowned_env=(
    env -u SUDO_USER -u XDG_STATE_HOME -u XDG_CONFIG_HOME -u ZDOTDIR
    USER=testuser PATH="$guided_case/bin:$PATH"
    GUIDED_SHELL=/bin/bash GUIDED_PKGS="" SESSION_ROOT="$guided_case/empty_sess"
    DISPLAY_MANAGER_LINK="$guided_case/dm/display-manager.service"
    MACHINE_OWNER_FILE="$unowned/etc/lightxdm/owner-uid"
    LOGIN_FILE="$unowned/etc/pam.d/login"
    DM_STATE_FILE="$unowned/etc/lightxdm/disabled-display-managers"
    PAM_KEYRING_STATE="$unowned/etc/lightxdm/pam-keyring"
    PAM_LOGIN_BASE_STATE="$unowned/etc/lightxdm/pam-login-base"
    GNOME_SESSION_TYPE_DEST="$unowned/etc/lightxdm/gnome-session-type.conf"
    AUTOLOGIN_DROPIN_DIR="$unowned/getty.d" OVERRIDE_DIR="$unowned/getty.d"
  )
  rc=0
  out="$(printf '4\n' | "${unowned_env[@]}" HOME="$unowned/home_dry" \
    bash "$REPO_ROOT/install.sh" --guided --dry-run 2>&1)" || rc=$?
  if [[ $rc -ne 0 || "$out" == *"Step 2"* ||
    "$out" != *"Machine login owner: unassigned."* || "$out" != *"$old_line_note"$'\n'* ||
    "$out" != *"Shared login configuration is skipped for testuser (UID $EUID)."* ||
    "$out" != *"Skipping login and keyring settings (home files only)."* ||
    "$out" != *"Equivalent command: $CMD_INSTALL --de xfce"$'\n'* ||
    "$out" != *"Packages: skipped (home files only)"* ||
    -e "$unowned/etc/lightxdm/owner-uid" || -s "$guided_case/sudo.log" ]]; then
    echo "unowned dry-run failed (rc=$rc): $out"
    return 1
  fi
  rc=0
  out="$(printf '4\ny\n' | "${unowned_env[@]}" HOME="$unowned/home_live" \
    bash "$REPO_ROOT/install.sh" --guided 2>&1)" || rc=$?
  if [[ $rc -ne 0 || "$out" == *"Step 2"* ||
    "$out" != *"Configured the xfce home files for testuser."* ||
    "$out" != *"$old_line_note"$'\n'*"=> Running: "*"$old_line_note"$'\n'* ||
    ! -f "$unowned/home_live/.xinitrc" || ! -f "$unowned/home_live/.local/state/lightxdm/install-choices" ||
    -e "$unowned/etc/lightxdm/owner-uid" ||
    "$(sha256sum -- "$unowned/etc/pam.d/login" "$unowned/etc/pam.d/login.lightxdm.bak" "$unowned/etc/lightxdm/pam-keyring")" != "$unowned_before" ||
    -s "$guided_case/sudo.log" ]]; then
    echo "unowned live failed (rc=$rc): $out"
    return 1
  fi

  # 5. Fresh-machine first install: keeps Step 2 with the picture as its default, and writes no owner record during the wizard.
  rc=0
  out="$(printf '4\n1\n' | env -u SUDO_USER -u XDG_STATE_HOME -u XDG_CONFIG_HOME -u ZDOTDIR \
    HOME="$fresh/home" USER=testuser PATH="$guided_case/bin:$PATH" \
    GUIDED_SHELL=/bin/bash GUIDED_PKGS="" SESSION_ROOT="$guided_case/empty_sess" \
    DISPLAY_MANAGER_LINK="$guided_case/dm/display-manager.service" \
    MACHINE_OWNER_FILE="$fresh/etc/lightxdm/owner-uid" \
    LOGIN_FILE="$fresh/etc/pam.d/login" \
    DM_STATE_FILE="$fresh/etc/lightxdm/disabled-display-managers" \
    PAM_KEYRING_STATE="$fresh/etc/lightxdm/pam-keyring" \
    PAM_LOGIN_BASE_STATE="$fresh/etc/lightxdm/pam-login-base" \
    GNOME_SESSION_TYPE_DEST="$fresh/etc/lightxdm/gnome-session-type.conf" \
    AUTOLOGIN_DROPIN_DIR="$fresh/getty.d" OVERRIDE_DIR="$fresh/getty.d" \
    bash "$REPO_ROOT/install.sh" --guided --dry-run 2>&1)" || rc=$?
  if [[ $rc -ne 0 ||
    "$out" != *"Step 2 — Login and keyring unlock for xfce:"* ||
    "$out" == *"Skipping login and keyring"* ||
    "$out" != *"Equivalent command: $CMD_INSTALL --de xfce --password-login --picture arch"$'\n'* ||
    "$out" != *"Machine login owner: this install would assign testuser (UID $EUID)."* ||
    "$out" != *"Guided dry run complete; no changes were made."* ||
    -e "$fresh/etc/lightxdm" || -e "$fresh/etc/lightxdm/owner-uid" || -s "$guided_case/sudo.log" ]]; then
    echo "fresh machine dry-run failed (rc=$rc): $out"
    return 1
  fi
)
if guided_owner_out="$(guided_owner_case 2>&1)"; then
  pass "install.sh --guided skips Step 2 and shared login flags for secondary/unowned accounts while keeping them on fresh installs"
else
  fail "install.sh --guided ownership handling: $guided_owner_out"
fi

# --guided Step 4 offers --setup-gpg and --gpg-ssh only when gpg exists, GNUPGHOME/.gnupg is a directory,
# and validate_setup_gpg reports managed without an existing lightXDM block for the target backend;
# skips Step 4 with a one-line replacement note when an unmanaged pinentry-program exists outside the block;
# passes explicit backend instead of auto under --no-keyring, leaves gpg-agent.conf untouched on --dry-run,
# and applies GPG config after copy_dotfiles on live runs.
guided_gpg_case() (
  local root="$guided_case/gpg_step"
  local out="" err="" rc=0 conf="" sha_before="" steps="" want_note=""
  rm -rf "$root"
  mkdir -p "$root/bin_gpg" "$root/bin_tools" "$root/etc/pam.d" "$root/etc/lightxdm" "$root/getty.d" "$root/dm" \
    "$root/home_dry/.gnupg" "$root/home_unm/.gnupg" "$root/home_no_gnupg" "$root/home_no_gpg/.gnupg" \
    "$root/home_same/.gnupg" "$root/home_other/.gnupg" "$root/home_refused/.gnupg" "$root/home_unsafe/.gnupg" \
    "$root/home_nokr/.gnupg" "$root/home_live/.gnupg"
  chmod 755 "$root/etc/lightxdm"
  printf '%s\n' "$((EUID == 0 ? 1000 : EUID))" >"$root/etc/lightxdm/owner-uid"
  chmod 644 "$root/etc/lightxdm/owner-uid"
  printf '#%%PAM-1.0\nauth include system-local-login\nsession include system-local-login\n' >"$root/etc/pam.d/login"
  printf '#!/bin/bash\nexit 0\n' >"$root/bin_gpg/gpg"
  cat >"$root/bin_gpg/gpgconf" <<EOF
#!/bin/bash
printf '%s\n' "\$*" >>"$root/gpgconf.log"
exit 0
EOF
  printf '#!/bin/bash\nexit 0\n' >"$root/bin_tools/pinentry-gnome3"
  printf '#!/bin/bash\nexit 0\n' >"$root/bin_tools/pinentry-qt"
  chmod +x "$root/bin_gpg/gpg" "$root/bin_gpg/gpgconf" "$root/bin_tools/pinentry-gnome3" "$root/bin_tools/pinentry-qt"
  local tool="" tool_path=""
  for tool in tail wc sed; do
    if tool_path="$(PATH="/usr/bin:/bin" command -v "$tool" 2>/dev/null)"; then
      ln -sf "$tool_path" "$root/bin_tools/$tool"
    fi
  done
  : >"$guided_case/sudo.log"
  : >"$root/gpgconf.log"

  run_guided_gpg() {
    local input="$1" home="$2" sess="$3" with_gpg="$4"
    shift 4
    local run_path="$root/bin_tools:$guided_case/bin"
    [[ "$with_gpg" == 1 ]] && run_path="$root/bin_gpg:$run_path"
    printf '%b' "$input" | env -u SUDO_USER -u XDG_STATE_HOME -u XDG_CONFIG_HOME -u XDG_DATA_HOME -u ZDOTDIR -u GNUPGHOME \
      HOME="$home" USER=testuser PATH="$run_path" \
      GUIDED_SHELL=/bin/bash GUIDED_PKGS="" SESSION_ROOT="$guided_case/$sess" \
      DISPLAY_MANAGER_LINK="$root/dm/display-manager.service" \
      SYSTEMD_UNIT_DIRS="$root/systemd-units" \
      MACHINE_OWNER_FILE="$root/etc/lightxdm/owner-uid" \
      LOGIN_FILE="$root/etc/pam.d/login" \
      DM_STATE_FILE="$root/etc/lightxdm/disabled-display-managers" \
      PAM_KEYRING_STATE="$root/etc/lightxdm/pam-keyring" \
      PAM_LOGIN_BASE_STATE="$root/etc/lightxdm/pam-login-base" \
      GNOME_SESSION_TYPE_DEST="$root/etc/lightxdm/gnome-session-type.conf" \
      AUTOLOGIN_DROPIN_DIR="$root/getty.d" OVERRIDE_DIR="$root/getty.d" \
      SDDM_CONF_DIRS="$root/no-sddm.conf.d" SDDM_CONF="$root/no-sddm.conf" \
      LIGHTDM_CONF="$root/no-lightdm.conf" GDM_CUSTOM_CONF="$root/no-gdm-custom.conf" \
      LXDM_CONF="$root/no-lxdm.conf" \
      PINENTRY_GNOME_BIN="$root/bin_tools/pinentry-gnome3" \
      PINENTRY_QT_BIN="$root/bin_tools/pinentry-qt" \
      "$@"
  }

  # 1. Home with .gnupg/ + stub gpg + PINENTRY_GNOME_BIN, xfce/1/Y/y -> --setup-gpg auto --gpg-ssh and dry-run GPG line.
  rc=0
  out="$(run_guided_gpg '4\n3\nY\ny\n' "$root/home_dry" empty_sess 1 bash "$REPO_ROOT/install.sh" --guided --dry-run 2>&1)" || rc=$?
  if [[ $rc -ne 0 ||
    "$out" != *"Step 4 — GPG passphrase prompts:"* ||
    "$out" != *"Equivalent command: $CMD_INSTALL --de xfce --password-login --setup-gpg auto --gpg-ssh"$'\n'* ||
    "$out" != *"GPG configuration (gnome): would create $root/home_dry/.gnupg/gpg-agent.conf ($root/bin_tools/pinentry-gnome3 + enable-ssh-support)"* ||
    "$out" != *"Guided dry run complete; no changes were made."* ||
    -e "$root/home_dry/.gnupg/gpg-agent.conf" || -s "$guided_case/sudo.log" || -s "$root/gpgconf.log" ]]; then
    echo "row 1 (xfce/1/Y/y dry-run) failed (rc=$rc): $out"
    return 1
  fi

  # 1b. Empty defaults accept --setup-gpg and decline --gpg-ssh; n declines Step 4; q cancels at either prompt.
  rc=0
  out="$(run_guided_gpg '4\n3\n\n\n' "$root/home_dry" empty_sess 1 bash "$REPO_ROOT/install.sh" --guided --dry-run 2>&1)" || rc=$?
  if [[ $rc -ne 0 ||
    "$out" != *"Equivalent command: $CMD_INSTALL --de xfce --password-login --setup-gpg auto"$'\n'* ||
    "$out" == *"enable-ssh-support"* ||
    "$out" != *"GPG configuration (gnome): would create $root/home_dry/.gnupg/gpg-agent.conf ($root/bin_tools/pinentry-gnome3)"* ]]; then
    echo "row 1b (defaults Y/N) failed (rc=$rc): $out"
    return 1
  fi
  rc=0
  out="$(run_guided_gpg '4\n3\nn\n' "$root/home_dry" empty_sess 1 bash "$REPO_ROOT/install.sh" --guided --dry-run 2>&1)" || rc=$?
  if [[ $rc -ne 0 || "$out" == *"--gpg-ssh"* || "$out" == *"GPG configuration"* ||
    "$out" != *"Equivalent command: $CMD_INSTALL --de xfce --password-login"$'\n'* ]]; then
    echo "row 1b (decline) failed (rc=$rc): $out"
    return 1
  fi
  for q_in in '4\n3\nq\n' '4\n3\nY\nq\n'; do
    rc=0
    out="$(run_guided_gpg "$q_in" "$root/home_dry" empty_sess 1 bash "$REPO_ROOT/install.sh" --guided --dry-run 2>&1)" || rc=$?
    if [[ $rc -ne 0 || "$out" != *"Cancelled by user; no changes were made."* || "$out" == *"Equivalent command:"* ]]; then
      echo "row 1b (quit $q_in) failed (rc=$rc): $out"
      return 1
    fi
  done

  # 2a. Unmanaged pinentry-program outside the block -> Step 4 skipped with one-line stdout note naming the replacement CLI,
  # no new prompt, no GPG flag in the summary/command, and gpg-agent.conf stays byte-identical.
  conf="$root/home_unm/.gnupg/gpg-agent.conf"
  printf 'pinentry-program /usr/bin/pinentry-curses\n' >"$conf"
  sha_before="$(sha256sum <"$conf")"
  want_note="Step 4 skipped: ~/.gnupg/gpg-agent.conf already sets pinentry-program /usr/bin/pinentry-curses; to replace it, run: $CMD_INSTALL --setup-gpg gnome --gpg-replace-pinentry"
  rc=0
  out="$(run_guided_gpg '4\n3\n' "$root/home_unm" empty_sess 1 bash "$REPO_ROOT/install.sh" --guided --dry-run 2>"$root/unm.err")" || rc=$?
  err="$(cat "$root/unm.err" 2>/dev/null || true)"
  if [[ $rc -ne 0 || "$out" == *"Step 4 —"* || "$out" == *"GPG configuration"* ||
    "$out" != *$'\n'"$want_note"$'\n\n--- Review & Preview ---\n'* ||
    "$(grep -Fxc "$want_note" <<<"$out")" -ne 1 ||
    "$(grep -Fc -- '--setup-gpg' <<<"$out")" -ne 1 ||
    "$(grep -Fc -- '--gpg-replace-pinentry' <<<"$out")" -ne 1 ||
    "$err" == *"Step 4"* || "$err" == *"--setup-gpg"* || "$err" == *"--gpg-replace-pinentry"* ||
    "$out" != *"Equivalent command: $CMD_INSTALL --de xfce --password-login"$'\n'* ||
    "$(sha256sum <"$conf")" != "$sha_before" || -s "$guided_case/sudo.log" || -s "$root/gpgconf.log" ]]; then
    echo "row 2a (unmanaged pinentry-program, gnome) failed (rc=$rc err=$err): $out"
    return 1
  fi
  printf '%s\n' "$GPG_CONF_BEGIN" 'pinentry-program /nonexistent/pinentry' 'enable-ssh-support' "$GPG_CONF_END" >>"$conf"
  sha_before="$(sha256sum <"$conf")"
  want_note="Step 4 skipped: ~/.gnupg/gpg-agent.conf already sets pinentry-program /usr/bin/pinentry-curses; to replace it, run: $CMD_INSTALL --setup-gpg kwallet --gpg-ssh --gpg-replace-pinentry"
  rc=0
  out="$(run_guided_gpg '1\n3\n' "$root/home_unm" empty_sess 1 bash "$REPO_ROOT/install.sh" --guided --dry-run 2>"$root/unm.err")" || rc=$?
  err="$(cat "$root/unm.err" 2>/dev/null || true)"
  if [[ $rc -ne 0 || "$out" == *"Step 4 —"* || "$out" == *"GPG configuration"* ||
    "$out" != *$'\n'"$want_note"$'\n\n--- Review & Preview ---\n'* ||
    "$(grep -Fxc "$want_note" <<<"$out")" -ne 1 ||
    "$(grep -Fc -- '--setup-gpg' <<<"$out")" -ne 1 ||
    "$(grep -Fc -- '--gpg-replace-pinentry' <<<"$out")" -ne 1 ||
    "$err" == *"Step 4"* || "$err" == *"--setup-gpg"* || "$err" == *"--gpg-replace-pinentry"* ||
    "$out" != *"Equivalent command: $CMD_INSTALL --de plasma --password-login"$'\n'* ||
    "$(sha256sum <"$conf")" != "$sha_before" || -s "$guided_case/sudo.log" || -s "$root/gpgconf.log" ]]; then
    echo "row 2a (unmanaged pinentry-program, kwallet) failed (rc=$rc err=$err): $out"
    return 1
  fi

  # 2b. Fresh home without .gnupg/ (even with gpg on PATH) -> no Step 4 and no skip note.
  rc=0
  out="$(run_guided_gpg '4\n3\n' "$root/home_no_gnupg" empty_sess 1 bash "$REPO_ROOT/install.sh" --guided --dry-run 2>&1)" || rc=$?
  if [[ $rc -ne 0 || "$out" == *"Step 4"* || "$out" == *"--setup-gpg"* || "$out" == *"--gpg-replace-pinentry"* ||
    "$out" != *"Equivalent command: $CMD_INSTALL --de xfce --password-login"$'\n'* ||
    -e "$root/home_no_gnupg/.gnupg" ]]; then
    echo "row 2b (no .gnupg) failed (rc=$rc): $out"
    return 1
  fi

  # 2c. .gnupg/ present but gpg absent from PATH -> no Step 4 and no skip note.
  rc=0
  out="$(run_guided_gpg '4\n3\n' "$root/home_no_gpg" empty_sess 0 bash "$REPO_ROOT/install.sh" --guided --dry-run 2>&1)" || rc=$?
  if [[ $rc -ne 0 || "$out" == *"Step 4"* || "$out" == *"--setup-gpg"* || "$out" == *"--gpg-replace-pinentry"* ||
    "$out" != *"Equivalent command: $CMD_INSTALL --de xfce --password-login"$'\n'* ]]; then
    echo "row 2c (no gpg binary) failed (rc=$rc): $out"
    return 1
  fi

  # 2d. Control: existing lightXDM managed block already matching target backend (gnome) -> no Step 4 and no skip note.
  conf="$root/home_same/.gnupg/gpg-agent.conf"
  printf '# >>> lightXDM GPG setup >>>\npinentry-program %s\n# <<< lightXDM GPG setup <<<\n' \
    "$root/bin_tools/pinentry-gnome3" >"$conf"
  sha_before="$(sha256sum <"$conf")"
  rc=0
  out="$(run_guided_gpg '4\n3\n' "$root/home_same" empty_sess 1 bash "$REPO_ROOT/install.sh" --guided --dry-run 2>&1)" || rc=$?
  if [[ $rc -ne 0 || "$out" == *"Step 4"* || "$out" == *"--setup-gpg"* || "$out" == *"--gpg-replace-pinentry"* ||
    "$out" != *"Equivalent command: $CMD_INSTALL --de xfce --password-login"$'\n'* ||
    "$(sha256sum <"$conf")" != "$sha_before" ]]; then
    echo "row 2d (managed block already target backend) failed (rc=$rc): $out"
    return 1
  fi

  # 2e. Control: existing lightXDM managed block with the other backend (kwallet while selecting xfce) -> offers Step 4 without skip note and leaves file untouched on dry-run.
  conf="$root/home_other/.gnupg/gpg-agent.conf"
  printf '# >>> lightXDM GPG setup >>>\npinentry-program %s\n# <<< lightXDM GPG setup <<<\n' \
    "$root/bin_tools/pinentry-qt" >"$conf"
  sha_before="$(sha256sum <"$conf")"
  rc=0
  out="$(run_guided_gpg '4\n3\nY\nn\n' "$root/home_other" empty_sess 1 bash "$REPO_ROOT/install.sh" --guided --dry-run 2>&1)" || rc=$?
  if [[ $rc -ne 0 || "$out" != *"Step 4 — GPG passphrase prompts:"* ||
    "$out" == *"Step 4 skipped"* || "$out" == *"--gpg-replace-pinentry"* ||
    "$out" != *"Equivalent command: $CMD_INSTALL --de xfce --password-login --setup-gpg auto"$'\n'* ||
    "$out" != *"GPG configuration (gnome): would update managed block in $conf"* ||
    "$(sha256sum <"$conf")" != "$sha_before" ]]; then
    echo "row 2e (managed block other backend) failed (rc=$rc): $out"
    return 1
  fi
  # A block with SSH support keeps it, so there is nothing to ask.
  sed -i '2a enable-ssh-support' "$conf"
  rc=0
  out="$(run_guided_gpg '4\n3\nY\n' "$root/home_other" empty_sess 1 bash "$REPO_ROOT/install.sh" --guided --dry-run 2>&1)" || rc=$?
  if [[ $rc -ne 0 || "$out" == *"Also use gpg-agent as your SSH agent"* ||
    "$out" != *"GPG configuration (gnome): would update managed block in $conf"*"+ enable-ssh-support as before"* ]]; then
    echo "row 2e (managed block with SSH support) failed (rc=$rc): $out"
    return 1
  fi

  # 2f. Refused/malformed or unsafe gpg-agent.conf -> gate closed silently (no skip note) and file untouched.
  conf="$root/home_refused/.gnupg/gpg-agent.conf"
  printf 'enable-ssh-support # note\n' >"$conf"
  sha_before="$(sha256sum <"$conf")"
  rc=0
  out="$(run_guided_gpg '4\n3\n' "$root/home_refused" empty_sess 1 bash "$REPO_ROOT/install.sh" --guided --dry-run 2>&1)" || rc=$?
  if [[ $rc -ne 0 || "$out" == *"Step 4"* || "$out" == *"--setup-gpg"* || "$out" == *"--gpg-replace-pinentry"* || "$out" == *"trailing text"* ||
    "$out" != *"Equivalent command: $CMD_INSTALL --de xfce --password-login"$'\n'* ||
    "$(sha256sum <"$conf")" != "$sha_before" ]]; then
    echo "row 2f (refused line outside block) failed (rc=$rc): $out"
    return 1
  fi
  printf 'pinentry-program /usr/bin/pinentry-curses\nenable-ssh-support # note\n' >"$conf"
  sha_before="$(sha256sum <"$conf")"
  rc=0
  out="$(run_guided_gpg '4\n3\n' "$root/home_refused" empty_sess 1 bash "$REPO_ROOT/install.sh" --guided --dry-run 2>&1)" || rc=$?
  if [[ $rc -ne 0 || "$out" == *"Step 4"* || "$out" == *"--setup-gpg"* || "$out" == *"--gpg-replace-pinentry"* || "$out" == *"trailing text"* ||
    "$out" != *"Equivalent command: $CMD_INSTALL --de xfce --password-login"$'\n'* ||
    "$(sha256sum <"$conf")" != "$sha_before" ]]; then
    echo "row 2f (malformed config with unmanaged pinentry) failed (rc=$rc): $out"
    return 1
  fi
  ln -sf "$root/home_unm/.gnupg/gpg-agent.conf" "$root/home_unsafe/.gnupg/gpg-agent.conf"
  rc=0
  out="$(run_guided_gpg '4\n3\n' "$root/home_unsafe" empty_sess 1 bash "$REPO_ROOT/install.sh" --guided --dry-run 2>&1)" || rc=$?
  if [[ $rc -ne 0 || "$out" == *"Step 4"* || "$out" == *"--setup-gpg"* || "$out" == *"--gpg-replace-pinentry"* ||
    "$out" != *"Equivalent command: $CMD_INSTALL --de xfce --password-login"$'\n'* ]]; then
    echo "row 2f (symlinked gpg-agent.conf) failed (rc=$rc): $out"
    return 1
  fi

  # 3. --no-keyring passes explicit backend (gnome for xfce/custom, kwallet for plasma), never auto.
  rc=0
  out="$(run_guided_gpg '4\n4\nY\nn\n' "$root/home_nokr" empty_sess 1 bash "$REPO_ROOT/install.sh" --guided --dry-run 2>&1)" || rc=$?
  if [[ $rc -ne 0 || "$out" == *"--setup-gpg auto"* ||
    "$out" != *"Equivalent command: $CMD_INSTALL --de xfce --no-keyring --password-login --setup-gpg gnome"$'\n'* ||
    "$out" != *"GPG configuration (gnome): would create $root/home_nokr/.gnupg/gpg-agent.conf ($root/bin_tools/pinentry-gnome3)"* ]]; then
    echo "row 3a (xfce --no-keyring) failed (rc=$rc): $out"
    return 1
  fi
  rc=0
  out="$(run_guided_gpg '4\n5\nY\ny\n' "$root/home_nokr" empty_sess 1 bash "$REPO_ROOT/install.sh" --guided --dry-run 2>&1)" || rc=$?
  if [[ $rc -ne 0 || "$out" == *"--setup-gpg auto"* ||
    "$out" != *"Equivalent command: $CMD_INSTALL --de xfce --no-keyring --autologin --setup-gpg gnome --gpg-ssh"$'\n'* ||
    "$out" != *"GPG configuration (gnome): would create $root/home_nokr/.gnupg/gpg-agent.conf ($root/bin_tools/pinentry-gnome3 + enable-ssh-support)"* ]]; then
    echo "row 3b (xfce --no-keyring --autologin) failed (rc=$rc): $out"
    return 1
  fi
  rc=0
  out="$(run_guided_gpg '1\n4\nY\nn\n' "$root/home_nokr" empty_sess 1 bash "$REPO_ROOT/install.sh" --guided --dry-run 2>&1)" || rc=$?
  if [[ $rc -ne 0 || "$out" == *"--setup-gpg auto"* ||
    "$out" != *"Equivalent command: $CMD_INSTALL --de plasma --no-keyring --password-login --setup-gpg kwallet"$'\n'* ||
    "$out" != *"GPG configuration (kwallet): would create $root/home_nokr/.gnupg/gpg-agent.conf ($root/bin_tools/pinentry-qt)"* ]]; then
    echo "row 3c (plasma --no-keyring) failed (rc=$rc): $out"
    return 1
  fi
  rc=0
  out="$(run_guided_gpg '1\n4\nY\nn\n' "$root/home_nokr" sess 1 bash "$REPO_ROOT/install.sh" --guided --dry-run 2>&1)" || rc=$?
  if [[ $rc -ne 0 ||
    "$out" != *"Equivalent command: $CMD_INSTALL --install-session $guided_case/sess/usr/share/wayland-sessions/hyprland.desktop --wayland --keyring kwallet --password-login --setup-gpg auto"$'\n'* ||
    "$out" != *"GPG configuration (kwallet): would create $root/home_nokr/.gnupg/gpg-agent.conf ($root/bin_tools/pinentry-qt)"* ]]; then
    echo "row 3d (custom --keyring kwallet) failed (rc=$rc): $out"
    return 1
  fi
  rc=0
  out="$(run_guided_gpg '1\n5\nY\nn\n' "$root/home_nokr" sess 1 bash "$REPO_ROOT/install.sh" --guided --dry-run 2>&1)" || rc=$?
  if [[ $rc -ne 0 || "$out" == *"--setup-gpg auto"* ||
    "$out" != *"Equivalent command: $CMD_INSTALL --install-session $guided_case/sess/usr/share/wayland-sessions/hyprland.desktop --wayland --no-keyring --password-login --setup-gpg gnome"$'\n'* ||
    "$out" != *"GPG configuration (gnome): would create $root/home_nokr/.gnupg/gpg-agent.conf ($root/bin_tools/pinentry-gnome3)"* ]]; then
    echo "row 3e (custom --no-keyring) failed (rc=$rc): $out"
    return 1
  fi
  # The session of guided_keyring_case with a template that starts Plasma.
  mkdir -p "$root/home_nokr/.config/lightxdm"
  printf 'exec /usr/bin/startplasma-wayland\n' >"$root/home_nokr/.config/lightxdm/.wayland-session-local"
  printf '%s\n' "$((EUID + 4321))" >"$root/etc/lightxdm/other-owner-uid"
  chmod 644 "$root/etc/lightxdm/other-owner-uid"
  local owner="" args=""
  for owner in owner-uid other-owner-uid; do
    # Another account than the owner gets no question about the login.
    steps='1\n5\nY\nn\n' args=" --wayland --no-keyring --password-login --setup-gpg kwallet"
    [[ $owner == owner-uid ]] || steps='1\nY\nn\n' args=" --wayland --setup-gpg auto"
    rc=0
    out="$(run_guided_gpg "$steps" "$root/home_nokr" keyring 1 env MACHINE_OWNER_FILE="$root/etc/lightxdm/$owner" \
      bash "$REPO_ROOT/install.sh" --guided --dry-run 2>&1)" || rc=$?
    if [[ $rc -ne 0 || "$out" != *"Configure kwallet pinentry in "* || "$out" != *"$args"$'\n'* ||
      "$out" != *"GPG configuration (kwallet): would create $root/home_nokr/.gnupg/gpg-agent.conf ($root/bin_tools/pinentry-qt)"* ]]; then
      echo "row 3e (custom Plasma, $owner) failed (rc=$rc): $out"
      return 1
    fi
  done
  rm -r "$root/home_nokr/.config"

  # 3f. A program that lacks a library is not offered while no keyring brings it (--no-keyring, a custom session, or a
  # second account that sets up its home files only); with a keyring Step 4 stays, and the preview warns.
  mkdir "$root/bin_lib"
  cat >"$root/bin_lib/ldd" <<'EOF'
#!/bin/bash
case "$*" in
  */pinentry-gnome3) printf '\tlibgcr-base-3.so.1 => not found\n' ;;
  *) echo "ldd stand-in: unexpected $*" >&2; exit 99 ;;
esac
EOF
  chmod +x "$root/bin_lib/ldd"
  local lib_path="$root/bin_lib:$root/bin_gpg:$root/bin_tools:$guided_case/bin"
  rc=0
  out="$(run_guided_gpg '4\n4\n' "$root/home_nokr" empty_sess 1 env PATH="$lib_path" bash "$REPO_ROOT/install.sh" --guided --dry-run 2>&1)" || rc=$?
  if [[ $rc -ne 0 || "$out" == *"Step 4"* || "$out" == *"GPG configuration"* ||
    "$out" != *"Equivalent command: $CMD_INSTALL --de xfce --no-keyring --password-login"$'\n'* ]]; then
    echo "row 3f (no library, --no-keyring) failed (rc=$rc): $out"
    return 1
  fi
  rc=0
  out="$(run_guided_gpg '1\n' "$root/home_nokr" sess 1 env PATH="$lib_path" MACHINE_OWNER_FILE="$root/etc/lightxdm/other-owner-uid" \
    bash "$REPO_ROOT/install.sh" --guided --dry-run 2>&1)" || rc=$?
  if [[ $rc -ne 0 || "$out" != *"Skipping login and keyring settings (home files only)."* || "$out" == *"Step 4"* ||
    "$out" != *"Equivalent command: $CMD_INSTALL --install-session $guided_case/sess/usr/share/wayland-sessions/hyprland.desktop --wayland"$'\n'* ]]; then
    echo "row 3f (no library, home files only) failed (rc=$rc): $out"
    return 1
  fi
  rc=0
  out="$(run_guided_gpg '1\n3\n' "$root/home_nokr" sess 1 env PATH="$lib_path" bash "$REPO_ROOT/install.sh" --guided --dry-run 2>&1)" || rc=$?
  if [[ $rc -ne 0 || "$out" == *"Step 4"* ||
    "$out" != *"Equivalent command: $CMD_INSTALL --install-session $guided_case/sess/usr/share/wayland-sessions/hyprland.desktop --wayland --password-login"$'\n'* ]]; then
    echo "row 3f (no library, custom session) failed (rc=$rc): $out"
    return 1
  fi
  rc=0
  out="$(run_guided_gpg '4\n3\nY\nn\n' "$root/home_nokr" empty_sess 1 env PATH="$lib_path" bash "$REPO_ROOT/install.sh" --guided --dry-run 2>&1)" || rc=$?
  if [[ $rc -ne 0 || "$out" != *"Step 4 — GPG passphrase prompts:"* ||
    "$out" != *"Equivalent command: $CMD_INSTALL --de xfce --password-login --setup-gpg auto"$'\n'* ||
    "$out" != *"WARNING: $root/bin_tools/pinentry-gnome3 cannot start now because a library it needs is missing."* ]]; then
    echo "row 3f (no library, with a keyring) failed (rc=$rc): $out"
    return 1
  fi
  if [[ -e "$root/home_nokr/.gnupg/gpg-agent.conf" || -s "$guided_case/sudo.log" || -s "$root/gpgconf.log" ]]; then
    echo "row 3 side effects detected (sudo=$(cat "$guided_case/sudo.log") gpgconf=$(cat "$root/gpgconf.log"))"
    return 1
  fi

  # 4. Live run: step log records GPG apply right after copy_dotfiles, writes gpg-agent.conf (mode 600), and reloads gpg-agent.
  local live_log="$root/live.log"
  : >"$live_log"
  cat >"$root/run_live_gpg.sh" <<'EOF'
#!/bin/bash
source "$1/install.sh"
_orig_apply_gpg_body="$(declare -f apply_gpg_setup)"
eval "_orig_${_orig_apply_gpg_body}"
check_root() { :; }
authenticate_sudo() { printf 'sudo:%s\n' "${2:-}" >>"$GUIDED_LOG"; }
check_template_syntax() { :; }
check_tty1_getty() { :; }
check_template_not_self() { :; }
install_packages() { printf 'pkg:%s\n' "$1" >>"$GUIDED_LOG"; }
disable_display_managers() { :; }
check_session_commands() { :; }
copy_dotfiles() { printf 'copy:%s\n' "$1" >>"$GUIDED_LOG"; }
apply_gpg_setup() {
  local -n _wrap_gpg="$1"
  if [[ "${2:-0}" == 0 ]]; then
    printf 'gpg:%s:%s:%s\n' "${_wrap_gpg[backend]}" "${_wrap_gpg[include_ssh]}" "$2" >>"$GUIDED_LOG"
  fi
  _orig_apply_gpg_setup "$1" "$2"
}
_login_mode_sudo_script() { printf 'login:%s\n' "${*:2}" >>"$GUIDED_LOG"; }
configure_pam() { printf 'pam:%s\n' "$1" >>"$GUIDED_LOG"; }
configure_gnome_session_type() { :; }
save_install_choices() { printf 'save:%s\n' "$1" >>"$GUIDED_LOG"; }
main --guided
EOF
  conf="$root/home_live/.gnupg/gpg-agent.conf"
  rc=0
  out="$(run_guided_gpg '4\n3\nY\ny\ny\n' "$root/home_live" empty_sess 1 env GUIDED_LOG="$live_log" bash "$root/run_live_gpg.sh" "$REPO_ROOT" 2>&1)" || rc=$?
  steps="$(cat "$live_log" 2>/dev/null || true)"
  if [[ $rc -ne 0 ||
    "$out" != *"=> Running: $CMD_INSTALL --de xfce --password-login --setup-gpg auto --gpg-ssh"$'\n'* ||
    "$out" != *"lightXDM install complete!"* ||
    "$steps" != *$'sudo:testuser\npkg:xfce\ncopy:xfce\ngpg:gnome:1:0\nlogin:--disable --require-password\npam:xfce\nsave:xfce'* ||
    ! -f "$conf" || "$(stat -c %a "$conf")" != "600" ]] ||
    ! grep -Fxq "pinentry-program $root/bin_tools/pinentry-gnome3" "$conf" ||
    ! grep -Fxq "enable-ssh-support" "$conf" ||
    ! grep -Fxq -- "--kill gpg-agent" "$root/gpgconf.log"; then
    echo "row 4 (live gpg apply) failed (rc=$rc steps=$steps gpgconf=$(cat "$root/gpgconf.log") out=$out)"
    return 1
  fi
)
if guided_gpg_out="$(guided_gpg_case 2>&1)"; then
  pass "install.sh --guided Step 4 offers --setup-gpg/--gpg-ssh under the .gnupg gate, passes explicit backend with --no-keyring, and applies GPG config after dotfiles"
else
  fail "install.sh --guided GPG step: $guided_gpg_out"
fi

# --login-mode <password|preset-user|autologin>: option validation, dry-run previews, preflight guards, and live password <-> autologin round-trips
lm_case="$TMP_DIR/login_mode"
mkdir -p "$lm_case/home/.config/lightxdm" "$lm_case/home/.local/state/lightxdm" \
  "$lm_case/etc/pam.d" "$lm_case/etc/lightxdm" "$lm_case/getty.d" "$lm_case/bin" "$lm_case/systemd_run"
lm_sudo_log="$lm_case/sudo.log"
: >"$lm_sudo_log"

cat >"$lm_case/bin/sudo" <<'EOF'
#!/usr/bin/env bash
echo "sudo $*" >>"${LM_SUDO_LOG:-/dev/null}"
if [[ "${1:-}" == "-n" ]]; then
  shift
  if [[ "${LM_SUDO_FAIL:-0}" == "1" ]]; then
    exit 1
  fi
fi
if [[ "${1:-}" == "-v" ]]; then
  exit 0
fi
if [[ -n "${LM_SUDO_FAIL_CMD:-}" && "${1:-}" == "$LM_SUDO_FAIL_CMD" ]]; then
  exit 1
fi
if [[ "${LM_USE_UNSHARE:-0}" == "1" ]]; then
  exec unshare -r "$@"
fi
exec "$@"
EOF

cat >"$lm_case/bin/id" <<'EOF'
#!/usr/bin/env bash
if [[ "${1:-}" == "-nG" ]]; then
  echo "wheel testuser"
  exit 0
fi
if [[ "${1:-}" == "-un" ]]; then
  echo "testuser"
  exit 0
fi
exec /usr/bin/id "$@"
EOF

lm_owner_uid="$((EUID == 0 ? 1000 : EUID))"
cat >"$lm_case/bin/getent" <<EOF
#!/usr/bin/env bash
uid="\$EUID"
[[ \$uid -ne 0 ]] || uid="\${SUDO_UID:-$lm_owner_uid}"
[[ "\$uid" =~ ^[1-9][0-9]*\$ ]] || uid="$lm_owner_uid"
if [[ "\${1:-}" == "passwd" && "\${2:-}" == "testuser" ]]; then
  printf 'testuser:x:%s:%s:Test User:/home/testuser:/bin/bash\n' "\$uid" "\$uid"
  exit 0
fi
if [[ "\${1:-}" == "passwd" && "\${2:-}" == "otheruser" ]]; then
  printf 'otheruser:x:%s:%s:Other User:/home/otheruser:/bin/bash\n' "\$((uid + 2))" "\$((uid + 2))"
  exit 0
fi
if [[ "\${1:-}" == "passwd" && "\${2:-}" == "rootuser" ]]; then
  echo 'rootuser:x:0:0::/root:/bin/bash'
  exit 0
fi
if [[ "\${1:-}" == "passwd" && "\${2:-}" == "nologinuser" ]]; then
  printf 'nologinuser:x:%s:%s:Locked:/home/nologinuser:/usr/bin/nologin\n' "\$((uid + 1))" "\$((uid + 1))"
  exit 0
fi
exit 2
EOF

cat >"$lm_case/bin/systemctl" <<'EOF'
#!/usr/bin/env bash
echo "systemctl $*" >>"${LM_SYSCTL_LOG:-/dev/null}"
if [[ "${1:-}" == "is-enabled" && "${2:-}" == "getty@tty1.service" ]]; then
  echo "${LM_GETTY_STATE:-enabled}"
  [[ "${LM_GETTY_STATE:-enabled}" == "masked" ]] && exit 0
  exit 0
fi
if [[ "$1" == daemon-reload ]]; then
  exit "${LM_GETTY_RELOAD_RC:-0}"
fi
if [[ "$*" == "show --property=NeedDaemonReload getty@tty1.service" ]]; then
  echo "NeedDaemonReload=${LM_GETTY_NEED_RELOAD:-no}"
  exit 0
fi
if [[ "$1" == show && " $* " == *" getty@tty1.service "* ]]; then
  if [[ -n "${LM_GETTY_SHOW_RAW+x}" ]]; then
    printf '%s' "$LM_GETTY_SHOW_RAW"
    exit "${LM_GETTY_SHOW_RC:-0}"
  fi
  dropins="${LM_GETTY_DROPINS:-}"
  if [[ -n "${LM_GETTY_EXEC+x}" ]]; then
    exec_start="$LM_GETTY_EXEC"
  else
    exec_start='/usr/bin/agetty --noreset --noclear - linux'
    if [[ -n "${OVERRIDE_DIR:-}" && -f "$OVERRIDE_DIR/lightxdm-autologin.conf" ]]; then
      while IFS= read -r line || [[ -n "$line" ]]; do
        if [[ "$line" == ExecStart=* ]]; then
          val="${line#ExecStart=}"
          val="${val#-}"
          val="${val//%I/tty1}"
          exec_start="${val//\'/}"
        fi
      done <"$OVERRIDE_DIR/lightxdm-autologin.conf"
      [[ -n "$dropins" ]] || dropins="$OVERRIDE_DIR/lightxdm-autologin.conf"
    fi
  fi
  printf 'LoadState=%s\nFragmentPath=%s/getty@.service\nDropInPaths=%s\n' \
    "${LM_GETTY_LOAD_STATE:-loaded}" "$SYSTEMD_RUN_DIR" "$dropins"
  if [[ -n "$exec_start" ]]; then
    printf 'ExecStart={ path=%s ; argv[]=%s ; ignore_errors=yes ; start_time=[n/a] ; stop_time=[n/a] ; pid=0 ; code=(null) ; status=0/0 }\n' \
      "${exec_start%% *}" "$exec_start"
  else
    echo 'ExecStart='
  fi
  exit "${LM_GETTY_SHOW_RC:-0}"
fi
if [[ "$1" == cat && "$2" == getty@tty1.service && -n "${LM_GETTY_CAT:-}" ]]; then
  cat -- "$LM_GETTY_CAT"
fi
exit 0
EOF

chmod +x "$lm_case/bin/sudo" "$lm_case/bin/id" "$lm_case/bin/getent" "$lm_case/bin/systemctl"

lm_ok=1
lm_report=""

run_lm_cmd() {
  env -u SUDO_USER \
    HOME="$lm_case/home" \
    USER="${LM_USER:-testuser}" \
    XDG_STATE_HOME="$lm_case/home/.local/state" \
    PATH="$lm_case/bin:$PATH" \
    LOGIN_FILE="$lm_case/etc/pam.d/login" \
    PAM_KEYRING_STATE="$lm_case/etc/lightxdm/pam-keyring" \
    PAM_LOGIN_BASE_STATE="$lm_case/etc/lightxdm/pam-login-base" \
    GNOME_SESSION_TYPE_DEST="$lm_case/etc/lightxdm/gnome-session-type.conf" \
    AUTOLOGIN_DROPIN_DIR="$lm_case/getty.d" \
    DM_STATE_FILE="$lm_case/etc/lightxdm/disabled-display-managers" \
    POLKIT_RULE="$lm_case/etc/polkit-1/rules.d/49-nopasswd.rules" \
    SYSTEMD_RUN_DIR="$lm_case/systemd_run" \
    LM_SUDO_LOG="$lm_sudo_log" \
    bash "$REPO_ROOT/install.sh" "$@"
}

printf '#%%PAM-1.0\nauth       include      system-local-login\nsession    include      system-local-login\n' >"$lm_case/etc/pam.d/login"
cp "$lm_case/etc/pam.d/login" "$lm_case/etc/pam.d/login.lightxdm.bak"
printf 'de=gnome\nno_packages=1\n' >"$lm_case/home/.local/state/lightxdm/install-choices"

# "<arguments>|<part of the refusal>": the text where a later check of the fixture would refuse as well.
for bad_lm in \
  "--login-mode" \
  "--login-mode bogus" \
  "--login-mode --dry-run" \
  "--login-mode autologin --de xfce" \
  "--login-mode autologin --keyring gnome" \
  "--login-mode autologin --no-keyring" \
  "--login-mode password --keyring gnome --no-keyring|--keyring cannot be combined with --no-keyring." \
  "--login-mode password --autologin" \
  "--login-mode preset-user --autologin" \
  "--login-mode preset-user --keyring gnome --no-keyring|--keyring cannot be combined with --no-keyring." \
  "--login-mode password --password-login" \
  "--de xfce --dry-run --no-keyring --password-login --autologin" \
  "--de xfce --dry-run --no-keyring --autologin --password-login" \
  "--login-mode password --pam-only --de xfce" \
  "--login-mode password --update" \
  "--login-mode password --fix" \
  "--login-mode password --recover" \
  "--login-mode password --guided" \
  "--login-mode password --status" \
  "--login-mode password --json" \
  "--login-mode password --no-packages" \
  "--login-mode password --setup-shell zsh" \
  "--status --login-mode password" \
  "--update --login-mode password" \
  "--login-mode password --de xfce --keyring gnome"; do
  : >"$lm_sudo_log"
  IFS='|' read -r bad_lm bad_lm_want <<<"$bad_lm"
  read -r -a bad_lm_argv <<<"$bad_lm"
  set +e
  bad_lm_out="$(run_lm_cmd "${bad_lm_argv[@]}" 2>&1)"
  bad_lm_rc=$?
  set -e
  if [[ $bad_lm_rc -eq 0 || -s "$lm_sudo_log" || "$bad_lm_out" != *"$bad_lm_want"* ]]; then
    lm_ok=0
    lm_report+=" [bad_combo($bad_lm) rc=$bad_lm_rc sudo=$(cat "$lm_sudo_log") out=$bad_lm_out]"
  fi
done

# --login-mode password without saved install-choices or --de fails cleanly before sudo
rm -f "$lm_case/home/.local/state/lightxdm/install-choices"
: >"$lm_sudo_log"
set +e
lm_nochoices_out="$(run_lm_cmd --login-mode password --dry-run 2>&1)"
lm_nochoices_rc=$?
set -e
if [[ $lm_nochoices_rc -eq 0 || -s "$lm_sudo_log" || "$lm_nochoices_out" != *"No saved install choices"* ]]; then
  lm_ok=0
  lm_report+=" [no-choices rc=$lm_nochoices_rc out=$lm_nochoices_out]"
fi

# Dry-run previews for both directions leave files untouched and invoke zero sudo
printf 'de=gnome\nno_packages=1\n' >"$lm_case/home/.local/state/lightxdm/install-choices"
printf 'gnome\n' >"$lm_case/etc/lightxdm/pam-keyring"
cat >>"$lm_case/etc/pam.d/login" <<'EOF'
auth       [default=ignore]   pam_gnome_keyring.so
session    optional   pam_gnome_keyring.so auto_start
EOF
lm_login_before="$(sha256sum <"$lm_case/etc/pam.d/login")"
: >"$lm_sudo_log"
set +e
lm_dry_auto_out="$(LM_USER=otheruser run_lm_cmd --login-mode autologin --dry-run 2>&1)"
lm_dry_auto_rc=$?
set -e
if [[ $lm_dry_auto_rc -ne 0 || -s "$lm_sudo_log" ||
  "$(sha256sum <"$lm_case/etc/pam.d/login")" != "$lm_login_before" ||
  "$lm_dry_auto_out" != *"Login mode: autologin (dry run"* ||
  "$lm_dry_auto_out" != *"Would restore $lm_case/etc/pam.d/login from backup"* ||
  "$lm_dry_auto_out" != *"Would remove $lm_case/etc/lightxdm/pam-keyring"* ||
  "$lm_dry_auto_out" != *"Note: dotfiles, packages, shell hooks, GNOME session-type config, and display managers stay unchanged."* ||
  "$lm_dry_auto_out" != *"TTY1 autologin: enable for testuser ($lm_case/getty.d/lightxdm-autologin.conf)"* ||
  -e "$lm_case/getty.d/lightxdm-autologin.conf" ]]; then
  lm_ok=0
  lm_report+=" [dry-autologin rc=$lm_dry_auto_rc out=$lm_dry_auto_out]"
fi

# A legacy lightXDM override.conf is previewed as removed, not as a later ExecStart= override.
mkdir -p "$lm_case/getty.d"
printf "[Service]\nExecStart=\nExecStart=-/usr/bin/agetty --autologin testuser --noclear %%I \$TERM\n" >"$lm_case/getty.d/override.conf"
set +e
lm_dry_legacy_out="$(run_lm_cmd --login-mode autologin --dry-run 2>&1)"
lm_dry_legacy_rc=$?
set -e
rm -f "$lm_case/getty.d/override.conf"
if [[ $lm_dry_legacy_rc -ne 0 ||
  "$lm_dry_legacy_out" != *"Would remove legacy autologin override: $lm_case/getty.d/override.conf"* ||
  "$lm_dry_legacy_out" == *"override.conf overrides autologin with a later ExecStart= setting"* ]]; then
  lm_ok=0
  lm_report+=" [dry-autologin-legacy rc=$lm_dry_legacy_rc out=$lm_dry_legacy_out]"
fi

printf "[Service]\nExecStart=\nExecStart=-/usr/bin/agetty --autologin testuser --noclear %%I \$TERM\n" >"$lm_case/getty.d/lightxdm-autologin.conf"
printf '[Service]\nExecStart=/usr/bin/agetty --autologin foreignuser tty1\n' >"$lm_case/getty.d/00-foreign.conf"
: >"$lm_sudo_log"
set +e
lm_dry_pw_out="$(run_lm_cmd --login-mode password --dry-run 2>&1)"
lm_dry_pw_rc=$?
set -e
if [[ $lm_dry_pw_rc -ne 0 || -s "$lm_sudo_log" ||
  "$lm_dry_pw_out" != *"Login mode: password (de=gnome, keyring=gnome; dry run"* ||
  "$lm_dry_pw_out" != *"TTY1 autologin: disable ($lm_case/getty.d/lightxdm-autologin.conf)"* ||
  "$lm_dry_pw_out" != *"Warning: $lm_case/getty.d/00-foreign.conf still enables autologin."* ||
  "$lm_dry_pw_out" != *"PAM keyring: $lm_case/etc/pam.d/login"* ||
  "$lm_dry_pw_out" != *"GNOME session type: $lm_case/etc/pam.d/login"* ||
  ! -f "$lm_case/getty.d/lightxdm-autologin.conf" ]]; then
  lm_ok=0
  lm_report+=" [dry-password rc=$lm_dry_pw_rc out=$lm_dry_pw_out]"
fi
: >"$lm_sudo_log"
set +e
lm_dry_pw_nk_out="$(run_lm_cmd --login-mode password --no-keyring --dry-run 2>&1)"
lm_dry_pw_nk_rc=$?
set -e
if [[ $lm_dry_pw_nk_rc -ne 0 || -s "$lm_sudo_log" ||
  "$(sha256sum <"$lm_case/etc/pam.d/login")" != "$lm_login_before" ||
  "$lm_dry_pw_nk_out" != *"Login mode: password (de=gnome, keyring=none (--no-keyring); dry run"* ||
  "$lm_dry_pw_nk_out" != *"TTY1 autologin: disable ($lm_case/getty.d/lightxdm-autologin.conf)"* ||
  "$lm_dry_pw_nk_out" != *"PAM keyring: skipped (--no-keyring)"* ||
  "$lm_dry_pw_nk_out" != *"Would restore $lm_case/etc/pam.d/login from backup"* ||
  "$lm_dry_pw_nk_out" != *"Would remove $lm_case/etc/lightxdm/pam-keyring"* ||
  "$lm_dry_pw_nk_out" != *"GNOME session type: $lm_case/etc/pam.d/login"* ||
  ! -f "$lm_case/getty.d/lightxdm-autologin.conf" ]]; then
  lm_ok=0
  lm_report+=" [dry-password-no-keyring rc=$lm_dry_pw_nk_rc out=$lm_dry_pw_nk_out]"
fi

# The keyring preview checks state directory ancestors even when the login-mode path checks pass.
mv -- "$lm_case/etc" "$lm_case/etc.real"
ln -s etc.real "$lm_case/etc"
for lm_preview_args in autologin "password --no-keyring"; do
  read -r -a lm_preview_argv <<<"$lm_preview_args"
  lm_preview_rc=0
  lm_preview_out="$(run_lm_cmd --login-mode "${lm_preview_argv[@]}" --dry-run 2>"$lm_case/keyring-preview.err")" || lm_preview_rc=$?
  lm_preview_err="$(<"$lm_case/keyring-preview.err")"
  lm_preview_error="=> ERROR: $lm_case/etc is a symlink; lightXDM ignores symlinked state directories."
  if [[ $lm_preview_rc -ne 1 || "$lm_preview_err" != *"$lm_preview_error"* || "$lm_preview_out" == *"$lm_preview_error"* ]]; then
    lm_ok=0
    lm_report+=" [keyring preview failure ($lm_preview_args) rc=$lm_preview_rc stdout=$lm_preview_out stderr=$lm_preview_err]"
  fi
done
rm -- "$lm_case/etc"
mv -- "$lm_case/etc.real" "$lm_case/etc"

# A later plain ExecStart= drop-in masks lightXDM's: the preview still plans the removal and stays quiet about the mask.
# shellcheck disable=SC2016  # the drop-in holds a literal $TERM
printf '[Service]\nExecStart=\nExecStart=-/sbin/agetty --noclear %%I $TERM\n' >"$lm_case/getty.d/zz-custom.conf"
set +e
lm_dry_pw_mask_out="$(run_lm_cmd --login-mode password --dry-run 2>&1)"
lm_dry_pw_mask_rc=$?
set -e
rm -f "$lm_case/getty.d/zz-custom.conf"
if [[ $lm_dry_pw_mask_rc -ne 0 ||
  "$lm_dry_pw_mask_out" != *"TTY1 autologin: disable ($lm_case/getty.d/lightxdm-autologin.conf)"* ||
  "$lm_dry_pw_mask_out" == *"overrides autologin with a later ExecStart="* ||
  "$lm_dry_pw_mask_out" == *"lightxdm-autologin.conf still enables autologin"* ]]; then
  lm_ok=0
  lm_report+=" [dry-password-masked-dropin rc=$lm_dry_pw_mask_rc out=$lm_dry_pw_mask_out]"
fi
chmod 000 "$lm_case/etc/pam.d/login"
set +e
lm_dry_pw_nk_root_out="$(run_lm_cmd --login-mode password --no-keyring --dry-run 2>&1)"
lm_dry_pw_nk_root_rc=$?
set -e
chmod 644 "$lm_case/etc/pam.d/login"
if [[ $EUID -ne 0 && ( $lm_dry_pw_nk_root_rc -ne 0 || "$lm_dry_pw_nk_root_out" == *"is missing"* ||
  "$lm_dry_pw_nk_root_out" == *"rerun with sudo --dry-run"* ||
  "$lm_dry_pw_nk_root_out" != *"unknown (needs root — inspect with: sudo bash "*"/uninstall.sh --keyring-only --dry-run)."* ) ]]; then
  lm_ok=0
  lm_report+=" [dry-password-no-keyring-root-only-login rc=$lm_dry_pw_nk_root_rc out=$lm_dry_pw_nk_root_out]"
fi
mv "$lm_case/etc/pam.d/login" "$lm_case/etc/pam.d/login.moved"
set +e
lm_dry_pw_nk_missing_out="$(run_lm_cmd --login-mode password --no-keyring --dry-run 2>&1)"
lm_dry_pw_nk_missing_rc=$?
set -e
mv "$lm_case/etc/pam.d/login.moved" "$lm_case/etc/pam.d/login"
if [[ $lm_dry_pw_nk_missing_rc -ne 1 || "$lm_dry_pw_nk_missing_out" != *"ERROR: $lm_case/etc/pam.d/login is missing; lightXDM will not create it."* ||
  "$lm_dry_pw_nk_missing_out" == *"Would restore"* ]]; then
  lm_ok=0
  lm_report+=" [dry-password-no-keyring-missing-login rc=$lm_dry_pw_nk_missing_rc out=$lm_dry_pw_nk_missing_out]"
fi
rm -f "$lm_case/getty.d/00-foreign.conf"

# Masked or disabled getty@tty1.service aborts before touching PAM or autologin
: >"$lm_sudo_log"
set +e
lm_masked_out="$(LM_GETTY_STATE=masked run_lm_cmd --login-mode autologin 2>&1)"
lm_masked_rc=$?
lm_disabled_out="$(LM_GETTY_STATE=disabled run_lm_cmd --login-mode autologin 2>&1)"
lm_disabled_rc=$?
set -e
if [[ $lm_masked_rc -eq 0 || -s "$lm_sudo_log" || "$lm_masked_out" != *"getty@tty1.service is masked"* ]]; then
  lm_ok=0
  lm_report+=" [masked-getty rc=$lm_masked_rc out=$lm_masked_out]"
fi
if [[ $lm_disabled_rc -eq 0 || -s "$lm_sudo_log" || "$lm_disabled_out" != *"getty@tty1.service is disabled"* || "$lm_disabled_out" != *"sudo systemctl enable getty@tty1.service"* ]]; then
  lm_ok=0
  lm_report+=" [disabled-getty rc=$lm_disabled_rc out=$lm_disabled_out]"
fi

# Non-interactive sudo failure aborts cleanly without mutating PAM or autologin
: >"$lm_sudo_log"
set +e
lm_ni_fail_out="$(LM_SUDO_FAIL=1 run_lm_cmd --login-mode password --non-interactive 2>&1)"
lm_ni_fail_rc=$?
set -e
if [[ $lm_ni_fail_rc -eq 0 || ! -f "$lm_case/getty.d/lightxdm-autologin.conf" || "$lm_ni_fail_out" != *"Failed to authenticate with sudo"* ]]; then
  lm_ok=0
  lm_report+=" [ni-fail rc=$lm_ni_fail_rc out=$lm_ni_fail_out]"
fi

# Password login needs authentication even when neither keyring nor GNOME setup needs PAM.
lm_login="$lm_case/etc/pam.d/login"
lm_override="$lm_case/getty.d/lightxdm-autologin.conf"
lm_choices="$lm_case/home/.local/state/lightxdm/install-choices"
mv "$lm_login" "$lm_login.saved"
mv "$lm_choices" "$lm_case/choices.saved"
printf 'de=xfce\nno_packages=1\n' >"$lm_choices"
cp "$lm_choices" "$lm_case/choices.before"
cp "$lm_override" "$lm_case/override.before"
for lm_stack in missing empty comments keyring-only; do
  lm_pam_error='missing an active authentication rule'
  case "$lm_stack" in
    missing) lm_pam_error='missing; lightXDM will not create it' ;;
    empty) : >"$lm_login"; lm_pam_error=empty ;;
    comments) printf '#%%PAM-1.0\n# auth include system-local-login\n' >"$lm_login" ;;
    keyring-only) printf '%s\n' "$PAM_GNOME_KEYRING_AUTH" "$PAM_KWALLET_AUTH" >"$lm_login" ;;
  esac
  if [[ "$lm_stack" != missing ]]; then
    : >"$lm_sudo_log"
    if ! lm_preview_out="$(run_lm_cmd --login-mode password --no-keyring --dry-run 2>&1)" ||
      [[ -s "$lm_sudo_log" || "$lm_preview_out" != *"$lm_login"*"$lm_pam_error (installation would stop)"* ]]; then
      lm_ok=0
      lm_report+=" [$lm_stack password preview out=$lm_preview_out]"
    fi
  fi
  for lm_unlock in keyring no-keyring; do
    lm_pw_flags=()
    [[ "$lm_unlock" != no-keyring ]] || lm_pw_flags+=(--no-keyring)
    : >"$lm_sudo_log"
    lm_missing_pam_rc=0
    lm_missing_pam_out="$(run_lm_cmd --login-mode password "${lm_pw_flags[@]}" --non-interactive 2>&1)" || lm_missing_pam_rc=$?
    if [[ $lm_missing_pam_rc -eq 0 || "$lm_missing_pam_out" != *"$lm_login is $lm_pam_error"* ]] ||
      grep -Fq -- '--disable' "$lm_sudo_log" || ! cmp -s "$lm_override" "$lm_case/override.before" ||
      ! cmp -s "$lm_choices" "$lm_case/choices.before"; then
      lm_ok=0
      lm_report+=" [$lm_stack before disable ($lm_unlock) rc=$lm_missing_pam_rc out=$lm_missing_pam_out]"
    fi
  done
done
mv "$lm_login.saved" "$lm_login"
mv "$lm_case/choices.saved" "$lm_choices"

# Symlinked /etc/lightxdm aborts --login-mode password before disabling autologin
mv "$lm_case/etc/lightxdm" "$lm_case/etc/lightxdm.real"
ln -s "$lm_case/etc/lightxdm.real" "$lm_case/etc/lightxdm"
set +e
lm_sym_dir_out="$(run_lm_cmd --login-mode password --non-interactive 2>&1)"
lm_sym_dir_rc=$?
set -e
rm -f "$lm_case/etc/lightxdm"
mv "$lm_case/etc/lightxdm.real" "$lm_case/etc/lightxdm"
if [[ $lm_sym_dir_rc -eq 0 || ! -f "$lm_case/getty.d/lightxdm-autologin.conf" ||
  "$lm_sym_dir_out" != *"or its directory is a symlink"* ]]; then
  lm_ok=0
  lm_report+=" [symlink-state-dir rc=$lm_sym_dir_rc out=$lm_sym_dir_out]"
fi

# Unreadable PAM/drop-in preview shows unknown (needs root) cleanly
chmod 000 "$lm_case/etc/pam.d/login" "$lm_case/getty.d"
set +e
lm_unread_out="$(run_lm_cmd --login-mode password --dry-run 2>&1)"
lm_unread_rc=$?
set -e
chmod 644 "$lm_case/etc/pam.d/login"
chmod 755 "$lm_case/getty.d"
if [[ $lm_unread_rc -ne 0 || "$lm_unread_out" != *"unknown (needs root"* ]]; then
  lm_ok=0
  lm_report+=" [unreadable-dry rc=$lm_unread_rc out=$lm_unread_out]"
fi

# Non-root live round-trip simulation using copied scripts (covers real configure_pam, configure_gnome_session_type, uninstall --keyring-only, enable-autologin)
mkdir -p "$lm_case/sim/pam" "$lm_case/sim/dotfiles"
cp "$REPO_ROOT/install.sh" "$lm_case/sim/install.sh"
cp -R "$REPO_ROOT/lib" "$lm_case/sim/"
cp "$REPO_ROOT/pam/gnome-session-type.conf" "$lm_case/sim/pam/gnome-session-type.conf"
sed 's/EUID -ne 0/EUID -lt 0/g' "$REPO_ROOT/uninstall.sh" >"$lm_case/sim/uninstall.sh"
sed 's/EUID -ne 0/EUID -lt 0/g' "$REPO_ROOT/enable-autologin.sh" >"$lm_case/sim/enable-autologin.sh"
chmod +x "$lm_case/sim/install.sh" "$lm_case/sim/uninstall.sh" "$lm_case/sim/enable-autologin.sh"

# Pause a live update at its first PAM snapshot. All other writers must see a
# busy machine, and killing the update must allow a new install to finish.
machine_login_lock_case() (
  local machine="$TMP_DIR/machine-lock" holder ready out
  local state="$machine/etc/lightxdm" login="$machine/etc/login"
  local fixture=(env HOME="$machine/home" USER=testuser XDG_STATE_HOME="$machine/home/.local/state"
    MACHINE_OWNER_FILE="$state/owner-uid" DM_STATE_FILE="$state/disabled-display-managers"
    LOGIN_FILE="$login" PAM_KEYRING_STATE="$state/pam-keyring" PAM_LOGIN_BASE_STATE="$state/pam-login-base"
    GNOME_SESSION_TYPE_DEST="$state/gnome-session-type.conf" OVERRIDE_DIR="$machine/getty.d"
    AUTOLOGIN_DROPIN_DIR="$machine/getty.d" DISPLAY_MANAGER_LINK="$machine/display-manager.service"
    POLKIT_RULE="$machine/polkit" STUB_LOG="$machine/log" PATH="$machine/bin:$sudo_pw_dir:$PATH")
  mkdir -p "$machine"/{bin,etc,home}
  cp "$TMP_DIR/gnome-original" "$login"
  cat >"$machine/bin/systemctl" <<'EOF'
#!/bin/bash
case "$1" in
  list-unit-files) echo "$TEST_DM enabled" ;;
  is-enabled) [[ "$2" == "$TEST_DM" || "$2" == getty@tty1.service ]] && echo enabled ;;
  disable) echo "$2" >>"$STUB_LOG" ;;
esac
EOF
  chmod +x "$machine/bin/systemctl"
  local install=(bash "$REPO_ROOT/install.sh")
  "${fixture[@]}" TEST_DM=sddm.service "${install[@]}" --de xfce --no-packages || return 1
  # Every account can open the directory and lock it. Only the lock file counts, and it is closed to them.
  [[ "$(command -p stat -c %a -- "$state/lock")" == 600 ]] || return 1
  "${fixture[@]}" TEST_DM=sddm.service flock -x "$state" "${install[@]}" --pam-only --de xfce || return 1

  # exec makes the coprocess PID the installer itself. The pipes synchronize
  # at start_update_run without sleeps or a child process holding the lock.
  # shellcheck disable=SC2016
  coproc { exec "${fixture[@]}" TEST_DM=gdm.service bash -c '
    source "$1"
    start_update_run() { echo ready; IFS= read -r -t 30 _ || exit 1; }
    main --update
  ' _ "$REPO_ROOT/install.sh"; }
  holder=$!
  trap 'kill "$holder" 2>/dev/null || true; wait "$holder" 2>/dev/null || true' EXIT
  IFS= read -r -t 10 -u "${COPROC[0]}" ready && [[ "$ready" == ready ]] || return 1

  expect_busy() {
    # The refusal must be the whole output: a writer that logs it and then carries on
    # (such as --update falling through into the live install) must fail here.
    if out="$("${fixture[@]}" TEST_DM=gdm.service "$@" 2>&1)" || [[ "$out" != "=> Machine login configuration is busy. Retry the command." ]]; then
      echo "Expected busy from $*: $out"
      return 1
    fi
  }
  expect_busy "${install[@]}" --de gnome --no-packages --no-keyring || return 1
  expect_busy "${install[@]}" --update </dev/null || return 1
  expect_busy "${install[@]}" --fix --de gnome || return 1
  expect_busy "${install[@]}" --pam-only --de gnome || return 1
  expect_busy "${install[@]}" --login-mode autologin || return 1
  # An independently opened lock file on stdin confers no lock.
  expect_busy bash "$lm_case/sim/enable-autologin.sh" --disable <"$state/lock" || return 1
  expect_busy bash "$lm_case/sim/uninstall.sh" --keyring-only || return 1
  if [[ $can_unshare -eq 1 ]]; then
    expect_busy TARGET_HOME="$machine/home" STUB_HOME_UID="$EUID" unshare -r bash "$REPO_ROOT/uninstall.sh" || return 1
    expect_busy unshare -r bash "$REPO_ROOT/install.sh" --set-owner "$(command -p id -un)" || return 1
  fi

  kill -TERM "$holder" || return 1
  wait "$holder" && return 1
  trap - EXIT
  "${fixture[@]}" TEST_DM=gdm.service "${install[@]}" --de gnome --no-packages --no-keyring || return 1
  [[ "$(<"$state/disabled-display-managers")" == $'sddm.service\ngdm.service' && "$(<"$state/pam-keyring")" == gnome ]] &&
    grep -Fxq "$PAM_GNOME_KEYRING_AUTH" "$login" && grep -Fxq "$gnome_marker" "$login" &&
    cmp -s "$login.lightxdm.bak" "$TMP_DIR/gnome-original"
)
# A first install that stopped early leaves the lock file to its account. Another account's first install puts a new
# file in its place through sudo, but not while somebody holds the old one, and not once an owner is recorded.
machine_lock_takeover_case() (
  local machine="$TMP_DIR/machine-lock-takeover" state out kind rc
  mkdir -p "$machine/bin"
  # Root is not bound by the modes that stand for "belongs to another account" here.
  cat >"$machine/bin/sudo" <<'EOF'
#!/usr/bin/env bash
[[ "${1:-}" != -n ]] || shift
if [[ "${1:-}" == -v ]]; then
  # The other account finishes its own install while this prompt waits.
  [[ "$LOCK_DIR" != */finished/* ]] || (chmod u+w "$LOCK_DIR"; umask 022; echo 2001 >"$LOCK_DIR/owner-uid"; chmod u-w "$LOCK_DIR")
  exit 0
fi
[[ "$*" != *"$LOCK_DIR/lock"* ]] || chmod u+rwx "$LOCK_DIR" "$LOCK_DIR/lock"
rc=0
"$@" || rc=$?
[[ -s "$LOCK_DIR.chown" ]] || chmod 000 "$LOCK_DIR/lock"
exit "$rc"
EOF
  cat >"$machine/bin/chown" <<'EOF'
#!/usr/bin/env bash
[[ "$*" != "-- $STUB_UID $LOCK_DIR/lock"* ]] || echo taken >>"$LOCK_DIR.chown"
EOF
  cat >"$machine/bin/flock" <<'EOF'
#!/usr/bin/env bash
# A third account's first install replaces the file after this one opened it.
[[ "$* $LOCK_DIR" != "-xn 9 "*/swapped/* ]] || { : >"$LOCK_DIR/new" && mv -f "$LOCK_DIR/new" "$LOCK_DIR/lock"; }
PATH="${PATH#*:}"
exec flock "$@"
EOF
  cat >"$machine/bin/systemctl" <<'EOF'
#!/bin/bash
[[ "$1" != is-enabled || "$2" != getty@tty1.service ]] || echo enabled
EOF
  chmod +x "$machine/bin"/*
  for kind in free open held swapped finished; do
    state="$machine/$kind/etc/lightxdm"
    mkdir -p "$state" "$machine/$kind/home"
    cp "$TMP_DIR/gnome-original" "$machine/$kind/etc/login"
    : >"$state/lock"
    # The other account still has its file open; a lock on it must not count any more once the file is replaced.
    exec 9<"$state/lock"
    [[ "$kind" != held ]] || flock -xn 9 || return 1
    # The other account can open its file to everybody ("open").
    [[ "$kind" == open ]] || chmod 000 "$state/lock"
    chmod 555 "$state"
    rc=0
    out="$(env -u SUDO_USER -u SUDO_UID HOME="$machine/$kind/home" USER=testuser XDG_STATE_HOME="$machine/$kind/home/.local/state" \
      MACHINE_OWNER_FILE="$state/owner-uid" DM_STATE_FILE="$state/disabled-display-managers" \
      LOGIN_FILE="$machine/$kind/etc/login" PAM_KEYRING_STATE="$state/pam-keyring" PAM_LOGIN_BASE_STATE="$state/pam-login-base" \
      GNOME_SESSION_TYPE_DEST="$state/gnome-session-type.conf" OVERRIDE_DIR="$machine/$kind/getty.d" \
      AUTOLOGIN_DROPIN_DIR="$machine/$kind/getty.d" DISPLAY_MANAGER_LINK="$machine/$kind/display-manager.service" \
      POLKIT_RULE="$machine/$kind/polkit" LOCK_DIR="$state" STUB_UID="$EUID" PATH="$machine/bin:$STUB_BIN:$PATH" \
      bash "$REPO_ROOT/install.sh" --de xfce --no-packages </dev/null 9<&- 2>&1)" || rc=$?
    chmod u+rwx "$state"
    case "$kind" in
      free | open)
        [[ $rc -eq 0 && -s "$state.chown" && "$(<"$state/owner-uid")" == "$EUID" && ! "$state/lock" -ef /dev/fd/9 &&
          "$(command -p stat -c %a -- "$state/lock")" == 600 ]]
        ;;
      held | swapped)
        [[ $rc -eq 1 && ! -e "$state.chown" && ! -e "$state/owner-uid" &&
          "$out" == *"Cannot lock the machine login configuration in $state."*"--set-owner <user>"* ]]
        ;;
      finished)
        [[ $rc -eq 0 && ! -e "$state.chown" && "$(<"$state/owner-uid")" == 2001 && "$state/lock" -ef /dev/fd/9 &&
          "$out" == *"Shared login configuration is skipped for "* && "$out" != *"Cannot lock"* ]]
        ;;
    esac || { echo "$kind: rc=$rc out=$out"; return 1; }
    [[ -z "$(find "$state" -name 'lock.*')" ]] || { echo "$kind: a staged lock file stays"; return 1; }
  done
)
if output="$(machine_lock_takeover_case 2>&1)"; then
  pass "a first install replaces the lock file another account left behind, but not one that is held or belongs to an owner"
else
  fail "lock file of a stopped first install (output=$output)"
fi

if output="$(machine_login_lock_case 2>&1)"; then
  pass "a live update excludes machine login changes and releases its lock on termination, preserving PAM and rollback records"
else
  fail "overlapping machine login commands (output=$output)"
fi

# A failing start_update_run ends --update (live and --dry-run) with its own
# exit status before saved choices are replayed or the install path runs.
update_start_failure_case() (
  local mode="$1" machine="$TMP_DIR/update-start-failure-$1" setup_out out rc=0
  local state="$machine/etc/lightxdm" login="$machine/etc/login"
  local choices="$machine/home/.local/state/lightxdm/install-choices"
  local pending="$machine/home/.local/state/lightxdm/install-pending"
  local sudo_log="$machine/sudo.log"
  local fixture=(env -u SUDO_USER -u SUDO_UID HOME="$machine/home" USER=testuser
    XDG_STATE_HOME="$machine/home/.local/state"
    MACHINE_OWNER_FILE="$state/owner-uid" DM_STATE_FILE="$state/disabled-display-managers"
    LOGIN_FILE="$login" PAM_KEYRING_STATE="$state/pam-keyring" PAM_LOGIN_BASE_STATE="$state/pam-login-base"
    GNOME_SESSION_TYPE_DEST="$state/gnome-session-type.conf" OVERRIDE_DIR="$machine/getty.d"
    AUTOLOGIN_DROPIN_DIR="$machine/getty.d" DISPLAY_MANAGER_LINK="$machine/display-manager.service"
    POLKIT_RULE="$machine/polkit" POLKIT_RULE_DEST="$machine/polkit"
    STUB_LOG="$machine/log" SUDO_LOG="$sudo_log" PATH="$machine/bin:$PATH")
  mkdir -p "$machine"/{bin,etc,home}
  printf '#%%PAM-1.0\nauth       include      system-local-login\nsession    include      system-local-login\n' >"$login"
  cat >"$machine/bin/getent" <<'EOF'
#!/usr/bin/env bash
if [[ "${1:-}" == passwd && ( "${2:-}" == testuser || "${2:-}" == "$EUID" ) ]]; then
  printf 'testuser:x:%s:1000::%s:/bin/bash\n' "$EUID" "$HOME"
  exit 0
fi
exit 2
EOF
  cat >"$machine/bin/sudo" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"$SUDO_LOG"
if [[ "${1:-}" == -n ]]; then
  shift
fi
if [[ "${1:-}" == -v ]]; then
  exit 0
fi
exec "$@"
EOF
  cat >"$machine/bin/systemctl" <<'EOF'
#!/bin/bash
case "$1" in
  list-unit-files) echo "$TEST_DM enabled" ;;
  is-enabled) [[ "$2" == "$TEST_DM" || "$2" == getty@tty1.service ]] && echo enabled ;;
  disable) echo "$2" >>"$STUB_LOG" ;;
esac
EOF
  chmod +x "$machine/bin/getent" "$machine/bin/sudo" "$machine/bin/systemctl"
  : >"$sudo_log"
  if ! setup_out="$("${fixture[@]}" TEST_DM=sddm.service bash "$REPO_ROOT/install.sh" --de xfce --no-packages </dev/null 2>&1)"; then
    echo "setup failed: $setup_out"
    return 1
  fi
  [[ -f "$state/owner-uid" ]] || return 1
  cp -- "$choices" "$machine/choices.before" || return 1
  : >"$sudo_log"

  # shellcheck disable=SC2016
  local update_cmd='source "$1"; start_update_run() { return 7; }; main --update'
  if [[ "$mode" == dry-run ]]; then
    update_cmd+=' --dry-run'
  fi
  out="$("${fixture[@]}" TEST_DM=gdm.service bash -c "$update_cmd" _ "$REPO_ROOT/install.sh" </dev/null 2>&1)" || rc=$?

  if [[ $rc -ne 7 ||
    "$out" == *"Updating with the saved choices"* ||
    "$out" == *"lightXDM install complete!"* ||
    "$out" == *"Configured the "* ||
    "$out" == *"Desktop: "* ||
    "$out" == *"Install choices: "* ||
    ( "$mode" == dry-run && -s "$sudo_log" ) ||
    -e "$pending" || -L "$pending" ]] ||
    grep -Evxq '(-n )?-v' "$sudo_log" ||
    ! cmp -s -- "$choices" "$machine/choices.before"; then
    echo "mode=$mode rc=$rc sudo=$(cat "$sudo_log") out=$out"
    return 1
  fi
)
for update_fail_mode in live dry-run; do
  if output="$(update_start_failure_case "$update_fail_mode" 2>&1)"; then
    pass "--update ($update_fail_mode) stops with start_update_run's status without replaying choices or installing"
  else
    fail "--update ($update_fail_mode) with failing start_update_run (output=$output)"
  fi
done

run_lm_sim_cmd() {
  env -u SUDO_USER \
    HOME="$lm_case/home" \
    USER="${LM_USER:-testuser}" \
    XDG_STATE_HOME="$lm_case/home/.local/state" \
    PATH="$lm_case/bin:$PATH" \
    LOGIN_FILE="$lm_case/etc/pam.d/login" \
    PAM_KEYRING_STATE="$lm_case/etc/lightxdm/pam-keyring" \
    PAM_LOGIN_BASE_STATE="$lm_case/etc/lightxdm/pam-login-base" \
    GNOME_SESSION_TYPE_DEST="$lm_case/etc/lightxdm/gnome-session-type.conf" \
    AUTOLOGIN_DROPIN_DIR="$lm_case/getty.d" \
    DM_STATE_FILE="$lm_case/etc/lightxdm/disabled-display-managers" \
    POLKIT_RULE="$lm_case/etc/polkit-1/rules.d/49-nopasswd.rules" \
    SYSTEMD_RUN_DIR="$lm_case/systemd_run" \
    LM_SUDO_LOG="$lm_sudo_log" \
    bash ${LM_XTRACE:+-x} "$lm_case/sim/${LM_SCRIPT:-install.sh}" "$@"
}

# A refused home holds a matching record. Trace file paths even inside quiet desktop lookups.
login_choices_home_case() (
  local original="$lm_case" lm_case="$TMP_DIR/login-choices-home" args
  local choices="$lm_case/users/testuser/.local/state/lightxdm/install-choices"
  local login="$lm_case/etc/pam.d/login" lm_sudo_log="$lm_case/sudo.log" trace="$lm_case/trace"
  local before=$'de=gnome\nno_packages=1\nno_keyring=1' argv=()
  mkdir -p "${choices%/*}" "${login%/*}" "$lm_case/etc/lightxdm" "$lm_case/getty.d" "$lm_case/systemd_run"
  ln -s "$original/bin" "$lm_case/bin"
  ln -s "$original/sim" "$lm_case/sim"
  ln -s users/testuser "$lm_case/home"
  chmod 755 "$lm_case"
  chmod 775 "$lm_case/users"
  export LIGHTXDM_TRUSTED_ROOT="$lm_case"
  cp "$TMP_DIR/gnome-original" "$login"
  printf '%s\n' "$before" >"$choices"
  for args in "--pam-only" "--pam-only --de gnome --dry-run" "--pam-only --no-keyring" "--pam-only --de sway --no-keyring" \
    "--login-mode password --dry-run" "--login-mode password --de gnome --no-keyring" "--login-mode autologin"; do
    read -r -a argv <<<"$args"
    if LM_XTRACE=1 run_lm_sim_cmd "${argv[@]}" >"$trace" 2>&1 ||
      ! grep -Fq "=> Refusing unsafe home directory: $lm_case/home" "$trace" ||
      grep -Fq '/lightxdm/install-choices' "$trace" || [[ -s "$lm_sudo_log" ]]; then
      echo "$args"
      grep '^=> ' "$trace"
      return 1
    fi
  done
  if ! LM_XTRACE=1 run_lm_sim_cmd --pam-only --de gnome --no-keyring >"$trace" 2>&1 ||
    grep -Fq '/lightxdm/install-choices' "$trace" || [[ "$(<"$choices")" != "$before" ]] || ! grep -Fxq "$gnome_marker" "$login"; then
    echo "--pam-only --de gnome --no-keyring"
    grep '^=> ' "$trace"
    return 1
  fi

  chmod 755 "$lm_case/users"
  run_lm_sim_cmd --pam-only || return 1
  [[ "$(<"$choices")" == *$'keyring=gnome\nno_keyring=0' ]] || return 1
  run_lm_sim_cmd --login-mode autologin || return 1
  [[ "$(<"$choices")" == *$'keyring=gnome\nno_keyring=1' ]]
)
if output="$(login_choices_home_case 2>&1)"; then
  pass "PAM and login modes use choices only through a trusted home and explicit built-in PAM repair skips user state"
else
  fail "PAM and login modes with a linked home (output=$output)"
fi

# The user's own keyring lines, in the backup too, stay: the switch says so and does not advise the removal it has just
# run, while a plain enable still names it.
autologin_own_lines_case() (
  local original="$lm_case" lm_case="$TMP_DIR/autologin-own-lines" out
  local login="$lm_case/etc/pam.d/login" lm_sudo_log="$lm_case/sudo.log" advice="To remove the keyring lines lightXDM added"
  mkdir -p "${login%/*}" "$lm_case/home/.local/state/lightxdm" "$lm_case/etc/lightxdm" "$lm_case/getty.d" "$lm_case/systemd_run"
  ln -s "$original/bin" "$lm_case/bin"
  ln -s "$original/sim" "$lm_case/sim"
  printf 'de=xfce\nno_packages=1\n' >"$lm_case/home/.local/state/lightxdm/install-choices"
  cp "$TMP_DIR/gnome-original" "$login"
  printf '%s\n' "$PAM_GNOME_KEYRING_AUTH" "$PAM_GNOME_KEYRING_SESSION" >>"$login"
  cp "$login" "$login.lightxdm.bak"
  cp "$login" "$lm_case/login.before"
  if ! out="$(run_lm_sim_cmd --login-mode autologin --non-interactive 2>&1)" ||
    [[ "$out" != *"lines lightXDM did not add"* || "$out" == *"$advice"* ]] || ! cmp -s "$login" "$lm_case/login.before"; then
    echo "switch: $out"
    return 1
  fi
  if ! out="$(env -u SUDO_USER HOME="$lm_case/home" PATH="$lm_case/bin:$PATH" LM_SUDO_LOG="$lm_sudo_log" LOGIN_FILE="$login" \
    OVERRIDE_DIR="$lm_case/getty.d" SYSTEMD_RUN_DIR="$lm_case/systemd_run" bash "$lm_case/sim/enable-autologin.sh" testuser 2>&1)" ||
    [[ "$out" != *"$advice"* ]]; then
    echo "plain enable: $out"
    return 1
  fi
)
if output="$(autologin_own_lines_case 2>&1)"; then
  pass "the switch to autologin keeps the user's own keyring lines without advising the removal it has just run"
else
  fail "autologin with the user's own keyring lines (output=$output)"
fi

# Without a backup nothing tells whose lightXDM's exact lines are: the switch says that, as its preview does. A line in
# other words is the user's own.
autologin_unproven_lines_case() (
  local original="$lm_case" lm_case="$TMP_DIR/autologin-unproven-lines" lines verb want not out mode
  local login="$lm_case/etc/pam.d/login" lm_sudo_log="$lm_case/sudo.log"
  mkdir -p "${login%/*}" "$lm_case/home/.local/state/lightxdm" "$lm_case/etc/lightxdm" "$lm_case/getty.d" "$lm_case/systemd_run"
  ln -s "$original/bin" "$lm_case/bin"
  ln -s "$original/sim" "$lm_case/sim"
  printf 'de=xfce\nno_packages=1\n' >"$lm_case/home/.local/state/lightxdm/install-choices"
  for lines in "$PAM_GNOME_KEYRING_AUTH"$'\n'"$PAM_GNOME_KEYRING_SESSION" $'auth optional pam_gnome_keyring.so\nsession optional pam_gnome_keyring.so'; do
    { cat "$TMP_DIR/gnome-original"; printf '%s\n' "$lines"; } >"$login"
    cp "$login" "$lm_case/login.before"
    for mode in --dry-run --non-interactive; do
      verb=keeps want="(lines lightXDM did not add)" not="without a backup lightXDM cannot tell"
      [[ "$mode" != --dry-run ]] || verb="would keep"
      if [[ "$lines" == "$PAM_GNOME_KEYRING_AUTH"* ]]; then
        not="lightXDM did not add"
        want="Warning: $login $verb the keyring lines '$PAM_GNOME_KEYRING_AUTH', '$PAM_GNOME_KEYRING_SESSION': without a backup lightXDM cannot tell whether they were there before"
      fi
      if ! out="$(run_lm_sim_cmd --login-mode autologin "$mode" 2>&1)" || [[ "$out" != *"$want"* || "$out" == *"$not"* ]] ||
        ! cmp -s "$login" "$lm_case/login.before"; then
        echo "$mode [$lines]: $out"
        return 1
      fi
    done
  done
)
if output="$(autologin_unproven_lines_case 2>&1)"; then
  pass "without a backup, the switch to autologin and its preview give the same reason for the keyring lines that stay"
else
  fail "autologin with keyring lines and no backup (output=$output)"
fi

lm_back_line="The switch to autologin did not complete; everything it had changed is back as it was."
# Fail real switch operations in the simulated-root fixture, including cleanup after
# PAM was published and its original backup consumed. Compare the entire prior setup.
autologin_switch_failure_case() (
  local original="$lm_case" lm_case="$TMP_DIR/autologin-switch-$1" fault="$1" output
  local pam="$lm_case/etc/pam.d" record_dir="$lm_case/etc/lightxdm" dropins="$lm_case/getty.d"
  local choices="$lm_case/home/.local/state/lightxdm/install-choices"
  mkdir -p "$pam" "$record_dir" "$dropins" "${choices%/*}" "$lm_case/bin"
  mkdir "$lm_case/systemd_run"
  ln -s "$original/sim" "$lm_case/sim"
  ln -s "$original/bin/"{sudo,id,getent} "$lm_case/bin/"
  printf 'de=xfce\nno_packages=1\n' >"$choices"
  cp -- "$choices" "$lm_case/choices.before"
  printf 'auth include system-local-login\nsession include system-local-login\n' >"$pam/stack"
  ln -s stack "$pam/login"
  local backup="$pam/login.lightxdm.bak"
  if [[ "$fault" == pam ]]; then
    backup="$pam/login.lightxde.bak.100"
    printf 'later backup\n' >"$pam/login.lightxde.bak.200"
  fi
  cp -- "$pam/stack" "$backup"
  printf '%s\n' "$PAM_GNOME_KEYRING_AUTH" "$PAM_GNOME_KEYRING_SESSION" >>"$pam/stack"
  chmod 640 "$pam/stack"
  ln "$pam/stack" "$lm_case/original-stack"
  printf 'gnome\n' >"$record_dir/pam-keyring"
  if [[ "$fault" == rmdir ]]; then
    : # The run makes the folder itself.
  elif [[ "$fault" == pam* || "$fault" == *reload ]]; then
    printf '[Service]\nEnvironment=LANG=C\n' >"$dropins/override.conf"
  else
    printf '[Service]\nExecStart=/usr/bin/agetty --autologin olduser tty1\n' >"$lm_case/etc/old-getty"
    ln -s ../etc/old-getty "$dropins/lightxdm-autologin.conf"
    # shellcheck disable=SC2016  # systemd expands $TERM.
    printf '%s\n' '[Service]' 'ExecStart=' 'ExecStart=-/usr/bin/agetty --autologin legacy --noclear %I $TERM' >"$dropins/override.conf"
  fi
  cp -a -- "$lm_case/etc" "$lm_case/etc.before"
  cp -a -- "$dropins" "$lm_case/getty.before"
  [[ "$fault" != rmdir ]] || rmdir -- "$dropins"

  cat >"$lm_case/bin/fault" <<'EOF'
#!/usr/bin/env bash
cmd="${0##*/}"
fail=0
case "$cmd:$LM_FAULT" in
  chmod:stage) [[ "$1" != 644 || "${!#}" != "$OVERRIDE_DIR/"* ]] || fail=1 ;;
  mv:rename) [[ "${!#}" != "$OVERRIDE_DIR/lightxdm-autologin.conf" ]] || fail=1 ;;
  mv:pam-rename) [[ "${!#}" != "${LOGIN_FILE%/*}/stack" ]] || fail=1 ;;
  # The rollback and its mv both get the signal, as from a Ctrl-C to the foreground group.
  mv:second-signal) [[ ! -e "$LM_INJECTED" ]] || kill -s TERM "$PPID" "$$" ;;
  mv:restore) [[ ! -e "$LM_INJECTED" || "${!#}" != "$OVERRIDE_DIR/lightxdm-autologin.conf" ]] || fail=1 ;;
  mv:restore-login) [[ ! -e "$LM_INJECTED" || "${!#}" != "${LOGIN_FILE%/*}/stack" ]] || fail=1 ;;
  rmdir:rmdir) [[ "${!#}" != "$OVERRIDE_DIR" ]] || fail=1 ;;
  rm:pam) [[ "${!#}" != "$PAM_KEYRING_STATE" ]] || fail=1 ;;
  systemctl:sigterm | systemctl:second-signal) if [[ "$1" == daemon-reload ]]; then echo reload >>"$LM_RELOADS"; if [[ ! -e "$LM_INJECTED" ]]; then touch "$LM_INJECTED"; kill -s TERM "$PPID"; fi; fi ;;
  systemctl:*reload | systemctl:rollback | systemctl:restore* | systemctl:rmdir)
    if [[ "$1" == daemon-reload ]]; then
      echo reload >>"$LM_RELOADS"
      [[ "$LM_FAULT" == rollback || ! -e "$LM_INJECTED" ]] && fail=1
    fi
    ;;
esac
if [[ "$fail" == 1 ]]; then
  echo "Injected $LM_FAULT failure" >&2
  touch "$LM_INJECTED"
  exit 1
fi
if [[ "$cmd" == systemctl ]]; then exec "$LM_SYSTEMCTL" "$@"; fi
exec "/usr/bin/$cmd" "$@"
EOF
  chmod +x "$lm_case/bin/fault"
  local cmd
  for cmd in chmod mv rm rmdir systemctl; do ln -s fault "$lm_case/bin/$cmd"; done
  export LM_FAULT="$fault" LM_INJECTED="$lm_case/injected" LM_RELOADS="$lm_case/reloads" LM_SYSTEMCTL="$original/bin/systemctl"
  if output="$(run_lm_sim_cmd --login-mode autologin --non-interactive 2>&1)" ||
    [[ ! -f "$LM_INJECTED" || "$output" == *"Login mode switched"* || "$output" == *"Autologin enabled for"* ]]; then
    echo "$output"
    return 1
  fi
  case "$fault" in
    # Nothing had been changed yet, or the rollback failed.
    stage | rename | rollback | restore* | rmdir) [[ "$output" != *"did not complete"* ]] ;;
    *) [[ "$output" == *$'\n'"$lm_back_line" ]] ;;
  esac || {
    echo "$output"
    return 1
  }
  if [[ "$fault" == *reload || "$fault" == rollback || "$fault" == sigterm || "$fault" == second-signal ]]; then
    [[ "$(<"$LM_RELOADS")" == $'reload\nreload' ]] || { echo "$output"; return 1; }
    if [[ "$fault" == rollback && "$output" != *"rollback failed to reload"* ]]; then
      echo "$output"
      return 1
    fi
  fi
  if [[ "$fault" == rmdir && "$output" != *"rollback failed removing $dropins."* ]]; then
    echo "$output"
    return 1
  fi
  if [[ "$fault" == restore* ]]; then
    local unrestored="$dropins/lightxdm-autologin.conf" reloads=reload
    if [[ "$fault" == restore-login ]]; then
      unrestored="$pam/stack" reloads=$'reload\nreload'
    fi
    local originals=("${unrestored%/*}"/.lightxdm-rollback.*)
    if [[ ${#originals[@]} -ne 1 || ( "$fault" == restore && ! -L "${originals[0]}" ) || "$output" != *"rollback failed restoring $unrestored"* ||
      "$output" != *"${originals[0]}"* || "$(<"$LM_RELOADS")" != "$reloads" ]]; then
      echo "$output"
      return 1
    fi
    # The reported snapshot must recover the exact previous file.
    mv -Tf -- "${originals[0]}" "$unrestored" || return 1
  fi
  diff -r --no-dereference -- "$lm_case/etc.before" "$lm_case/etc" &&
    diff -r --no-dereference -- "$lm_case/getty.before" "$dropins" &&
    [[ "$pam/stack" -ef "$lm_case/original-stack" && "$(stat -c %a -- "$pam/stack")" == 640 ]] &&
    cmp -- "$choices" "$lm_case/choices.before"
)
for lm_fault in stage rename pam-rename pam reload rollback restore restore-login rmdir sigterm second-signal; do
  if output="$(autologin_switch_failure_case "$lm_fault" 2>&1)"; then
    if [[ "$lm_fault" == restore ]]; then
      pass "autologin rollback reports the saved original when it cannot restore the drop-in"
    elif [[ "$lm_fault" == restore-login ]]; then
      pass "autologin rollback reports the saved original when it cannot restore the login file"
    else
      pass "autologin switch preserves the previous login files and saved choices on $lm_fault failure"
    fi
  else
    fail "autologin switch with $lm_fault failure (output=$output)"
  fi
done

# "<answer for PID 1>|<answer for this shell>|<folder of the running systemd>|<offline><SYSTEMD_OFFLINE>": hidepid= can hide
# PID 1 from an ordinary user, and a chroot into a folder that is no mount point has no / of its own. "real" asks the
# installed findmnt about this process in both calls and adds the first field to the answer for PID 1.
system_offline_case() {
  local item="" init="" own="" run="" want="" got="" dir="$TMP_DIR/system-offline"
  mkdir -p "$dir/bin" "$dir/run"
  cat >"$dir/bin/findmnt" <<'EOF'
#!/usr/bin/env bash
if [[ "$OWN_ROOT" == real ]]; then
  [[ "$1" == -N ]] || exec "$REAL_FINDMNT" "$@"
  reply="$("$REAL_FINDMNT" -N "$$" "${@:3}")" && echo "$reply$INIT_ROOT"
  exit
fi
[[ "$1" == -N ]] && reply="$INIT_ROOT" || reply="$OWN_ROOT"
[[ -n "$reply" ]] && echo "$reply"
EOF
  chmod +x "$dir/bin/findmnt"
  for item in "0:30 /|0:30 /|run|no" "0:30 /@|0:30 /@old|run|yes1" "0:30 /|0:56 /|run|yes1" "0:30 /||run|yes1" "|0:56 /|run|no" \
    "0:30 /|0:30 /|none|yes" "|real|run|no" "x|real|run|yes1"; do
    IFS='|' read -r init own run want <<<"$item"
    # shellcheck disable=SC2016  # the child shell expands it.
    got="$(env -u SYSTEMD_OFFLINE INIT_ROOT="$init" OWN_ROOT="$own" REAL_FINDMNT="$(PATH=/usr/bin:/bin type -P findmnt)" \
      PATH="$dir/bin:$PATH" SYSTEMD_RUN_DIR="$dir/$run" \
      bash -c 'source "$1/lib/common.sh"; if system_is_offline; then echo "yes${SYSTEMD_OFFLINE:-}"; else echo "no${SYSTEMD_OFFLINE:-}"; fi' _ "$REPO_ROOT")"
    [[ "$got" == "$want" ]] || { echo "[$item]: $got"; return 1; }
  done
}
if output="$(system_offline_case 2>&1)"; then
  pass "a system counts as not booted when its / is not that of PID 1, and systemctl then reads its disk"
else
  fail "system_is_offline (output=$output)"
fi

# The command of the first boot comes from the files on the disk, read as systemd does.
# "<expected account, or - for a password login>|<status> <part of the answer>|<file>=<lines>|..."; @ stands for the command that logs root in.
offline_unit_case() {
  local item="" part="" want="" out="" rc=0 dir="$TMP_DIR/offline-unit" root_login='ExecStart=-/usr/bin/agetty --autologin root - linux'
  local -a parts=() argv=()
  for item in \
    '-|0 ' \
    '-|1 still enables autologin|etc/getty@tty1.service.d/a.conf=[Service]\nExecStart=\n@' \
    '-|1 still enables autologin|etc/getty@.service.d/a.conf=[Service]\nExecStart=\n@' \
    '-|1 still enables autologin|lib/service.d/a.conf=[Service]\nExecStart=\n@' \
    '-|1 still enables autologin|etc/getty@tty1.service=[Service]\n@' \
    '-|1 still enables autologin|etc/getty@tty1.service.d/a.conf=[Service]\nExecStart=\nExecStart=-/usr/bin/agetty \\\n# note\n  --autologin root - linux' \
    '-|1 still enables autologin|etc/getty@tty1.service.d/a.conf=[Service]\nExecStart=\n# note \\\n@' \
    '-|1 still enables autologin|etc/getty@tty1.service.d/a.conf=[Service]\nExecStart=\nExecStart=-/usr/bin/agetty --autologin root - linux \\\n' \
    '-|0 |etc/getty@tty1.service.d/a.conf=[Service]\nEnvironment=A=b \\\n@' \
    '-|0 |etc/getty@tty1.service.d/a.conf=[Install]\nExecStart=\n@' \
    '-|0 |etc/getty@tty1.service.d/a.conf=ExecStart=\n@' \
    '-|0 |etc/getty@tty1.service.d/a.conf=[Service]\nExecStart=\n@|lib/getty@.service.d/b.conf=[Service]\nExecStart=\nExecStart=-/sbin/agetty -o "-p -- \\\\u" --noclear %i linux' \
    '-|0 |lib/getty@tty1.service.d/a.conf=[Service]\nExecStart=\n@|etc/getty@.service.d/a.conf=[Service]' \
    '-|1 still enables autologin|lib/getty@.service.d/a.conf=[Service]\nExecStart=\n@|etc/service.d/a.conf=[Service]' \
    '-|0 |run/getty@tty1.service.d/a.conf=[Service]\nExecStart=\n@|run/getty@tty1.service=[Service]\n@' \
    '-|1 Cannot verify TTY1 password login|etc/getty@tty1.service.d/a.conf=[Service]\nExecStart=\nExecStart=/usr/local/bin/tty-login tty1' \
    '-|1 Cannot verify TTY1 password login|etc/getty@tty1.service.d/a.conf=[Service]\nExecStart=-/usr/bin/agetty --noclear - linux' \
    '-|1 could not inspect|etc/getty@.service=' \
    'testuser|0 |etc/getty@tty1.service.d/a.conf=[Service]\nExecStart=\nExecStart=-/usr/bin/agetty --autologin testuser - linux' \
    'testuser|1 for root instead of testuser|etc/getty@tty1.service.d/a.conf=[Service]\nExecStart=\n@' \
    '--preset testuser|1 does not ask only for the password|etc/getty@tty1.service.d/a.conf=[Service]\nExecStart=\nExecStart=-/usr/bin/agetty --skip-login -o "-- testuser" - linux|etc/getty@tty1.service.d/b.conf=[Service]\nExecStart=\n@'; do
    rm -rf -- "$dir"
    mkdir -p "$dir"/{etc,run,lib}/{getty@tty1.service.d,getty@.service.d,service.d}
    cp -- "$SYSTEMD_UNIT_DIRS/getty@.service" "$dir/lib/"
    IFS='|' read -r -a parts <<<"$item"
    want="${parts[1]}"
    for part in "${parts[@]:2}"; do
      printf '%b' "${part#*=}" >"$dir/${part%%=*}"
      sed -i "s,^@,$root_login," "$dir/${part%%=*}"
    done
    read -r -a argv <<<"${parts[0]#-}"
    [[ "${parts[0]}" != --preset* ]] || argv=(--preset testuser)
    rc=0
    # shellcheck disable=SC2016  # the child shell expands it.
    out="$(SYSTEMD_RUN_DIR="$dir/run" SYSTEMD_UNIT_DIRS="$dir/etc:$dir/run:$dir/lib" OVERRIDE_DIR="$dir/etc/getty@tty1.service.d" \
      bash -c 'source "$1/enable-autologin.sh"; system_is_offline() { :; }; shift; verify_tty1_login "$@"' _ "$REPO_ROOT" "${argv[@]}" 2>&1)" || rc=$?
    [[ "$rc" == "${want%% *}" && ( "$out" == *"${want#* }"* && -n "${want#* }" || "$out$want" == "0 " ) ]] || { echo "[$item]: $rc $out"; return 1; }
  done
}
if output="$(offline_unit_case 2>&1)"; then
  pass "before the first boot the TTY1 command is read from the units on the disk as systemd reads them"
else
  fail "TTY1 command on the disk (output=$output)"
fi

# Before the first boot no unit is loaded, so every mode is written to the disk and checked there. arch-chroot shares /run
# with the installation medium: there the / of PID 1 tells, systemctl answers root with nothing and status 0, and an ordinary user
# with the units of the medium unless SYSTEMD_OFFLINE is set.
offline_login_mode_case() (
  local original="$lm_case" where="$1" lm_case="$TMP_DIR/offline-login-mode-$1" mode="" out="" want="" foreign=""
  local login="$lm_case/etc/pam.d/login" dropins="$lm_case/getty.d" lm_sudo_log="$lm_case/sudo.log"
  mkdir -p "${login%/*}" "$dropins" "$lm_case/etc/lightxdm" "$lm_case/home/.local/state/lightxdm" "$lm_case/bin"
  chmod 755 "$lm_case/etc/lightxdm"
  ln -s "$original/sim" "$lm_case/sim"
  ln -s "$original/bin/"{sudo,id,getent} "$lm_case/bin/"
  if [[ "$where" == chroot ]]; then
    mkdir "$lm_case/systemd_run"
    # shellcheck disable=SC2016  # the stand-in expands its own argument.
    printf '#!/usr/bin/env bash\n[[ "$1" == -N ]] && echo "0:30 /" || echo "0:56 /"\n' >"$lm_case/bin/findmnt"
    chmod +x "$lm_case/bin/findmnt"
  fi
  export OFFLINE_CASE="$where"
  cat >"$lm_case/bin/systemctl" <<'EOF'
#!/usr/bin/env bash
case "$*" in
  "is-enabled getty@tty1.service") echo enabled ;;
  list-unit-files | "is-enabled sddm.service")
    if [[ "$OFFLINE_CASE" == chroot && "${SYSTEMD_OFFLINE:-}" != 1 ]]; then echo not-found && exit 1; fi
    [[ "$1" == is-enabled ]] && echo enabled || echo "sddm.service enabled disabled"
    ;;
  is-enabled*) echo not-found && exit 1 ;;
  "disable sddm.service") ;;
  *)
    [[ "$OFFLINE_CASE" == chroot ]] || { echo "System has not been booted with systemd as init system (PID 1)." >&2; exit 1; }
    echo "Running in chroot, ignoring command '$1'" >&2
    ;;
esac
EOF
  cat >"$lm_case/bin/busctl" <<EOF
#!/usr/bin/env bash
printf '%s\n' "\$*" >>"$lm_case/busctl.log"
EOF
  chmod +x "$lm_case/bin/systemctl" "$lm_case/bin/busctl"
  : >"$lm_case/busctl.log"
  cp "$TMP_DIR/gnome-original" "$login"
  cp "$login" "$login.lightxdm.bak"
  printf 'de=xfce\nno_packages=1\n' >"$lm_case/home/.local/state/lightxdm/install-choices"
  out="$(run_lm_cmd --de xfce --no-packages --password-login --dry-run 2>&1)" || { echo "preview: $out"; return 1; }
  [[ "$out" == *"sddm"* && "$out" != *"would stop here"* ]] || { echo "preview: $out"; return 1; }
  # Nothing runs yet, so the summary must not send the user back to a display manager that keeps running.
  # shellcheck disable=SC2016  # the child shell expands it.
  out="$(env PATH="$lm_case/bin:$PATH" SYSTEMD_RUN_DIR="$lm_case/systemd_run" DM_STATE_FILE="$lm_case/etc/lightxdm/disabled-display-managers" \
    bash -c 'source "$1/install.sh"; disable_display_managers; echo "running=$display_manager_disabled"' _ "$REPO_ROOT" 2>&1)" &&
    [[ "$out" == *"Disabled display manager(s): sddm"* && "$out" == *"running=0" ]] || { echo "display manager: $out"; return 1; }
  for mode in autologin preset-user password; do
    out="$(run_lm_sim_cmd --login-mode "$mode" --non-interactive 2>&1)" && [[ "$out" != *"not been booted with systemd"* && "$out" != *"Running in chroot"* ]] ||
      { echo "$mode: $out"; return 1; }
    want=2
    case "$mode" in
      autologin) want=0 && grep -q -- '--autologin testuser ' "$dropins/lightxdm-autologin.conf" &&
        [[ "$(stat -c %a -- "$dropins/10-lightxdm-prompt.conf")" == 644 ]] &&
        is_lightxdm_prompt_dropin "$dropins/10-lightxdm-prompt.conf" ;;
      preset-user) grep -q -- "--skip-login .*-- testuser' " "$dropins/lightxdm-autologin.conf" &&
        [[ "$(stat -c %a -- "$dropins/10-lightxdm-prompt.conf")" == 644 ]] &&
        is_lightxdm_prompt_dropin "$dropins/10-lightxdm-prompt.conf" ;;
      password) [[ ! -e "$dropins/lightxdm-autologin.conf" && ! -e "$dropins/10-lightxdm-prompt.conf" && ! -s "$lm_case/busctl.log" ]] ;;
    esac && [[ "$(grep -c pam_gnome_keyring "$login")" == "$want" ]] || { echo "$mode: $out"; cat "$login" "$dropins"/*; return 1; }
  done
  # Another drop-in that sorts later still logs somebody in without a password: no mode may promise its own login.
  foreign="$dropins/zz-admin.conf"
  printf '[Service]\nExecStart=\nExecStart=-/usr/bin/agetty --autologin admin tty1\n' >"$foreign"
  cp "$login" "$lm_case/login.before"
  out="$(run_lm_sim_cmd --login-mode password --dry-run 2>&1)" && [[ "$out" == *"would stop here"*"still enables autologin."*"$foreign"* ]] ||
    { echo "preview beside $foreign: $out"; return 1; }
  for mode in autologin preset-user password; do
    if out="$(run_lm_sim_cmd --login-mode "$mode" --non-interactive 2>&1)" ||
      [[ "$out" != *"Error: The effective ExecStart of getty@tty1.service "*"$foreign"* ||
        -e "$dropins/lightxdm-autologin.conf" || -e "$dropins/10-lightxdm-prompt.conf" ||
        -e "$lm_case/etc/lightxdm/tty1-login" || -s "$lm_case/busctl.log" ]] || ! cmp -s "$login" "$lm_case/login.before"; then
      echo "$mode beside $foreign: $out"
      ls "$dropins"
      return 1
    fi
  done
)
for lm_where in no-systemd chroot; do
  if output="$(offline_login_mode_case "$lm_where" 2>&1)"; then
    pass "every login mode is written to the disk of a system that has not booted ($lm_where)"
  else
    fail "login modes before the first boot ($lm_where) (output=$output)"
  fi
done

# A password switch must check the loaded command after removing the managed file, including on retry.
lm_instance="$lm_case/getty.d/10-admin.conf"
lm_template="$lm_case/getty@.service.d/20-admin login.conf"
lm_terminal="$lm_case/getty.d/90-terminal.conf"
lm_choices="$lm_case/home/.local/state/lightxdm/install-choices"
mkdir -p "${lm_template%/*}"
cat >"$lm_terminal" <<'EOF'
[Service]
Environment=LANG=C \
  ExecStart=example
EOF
cp "$lm_case/etc/pam.d/login" "$lm_case/login.before"
printf 'de=xfce\nno_packages=1\n' >"$lm_case/choices.before"
for lm_check in instance template reload-error query-error empty custom login-options bad-unit; do
  lm_pw_flags=()
  lm_exec='/usr/bin/agetty --noclear tty1'
  lm_source="" lm_paths="" lm_reload_rc=0 lm_show_rc=0 lm_load_state=loaded
  lm_calls=$'systemctl daemon-reload\nsystemctl show'
  case "$lm_check" in
    instance) lm_source="$lm_instance"; lm_exec='/usr/bin/agetty --autologin=admin tty1' ;;
    template) lm_source="$lm_template"; lm_exec='/sbin/agetty -a admin tty1'; lm_pw_flags=(--no-keyring) ;;
    reload-error) lm_reload_rc=1; lm_calls='systemctl daemon-reload' ;;
    query-error) lm_show_rc=1 ;;
    empty) lm_exec=""; lm_pw_flags=(--no-keyring) ;;
    custom) lm_exec='/usr/local/bin/tty-login tty1' ;;
    login-options) lm_exec='/usr/bin/agetty -o -f admin tty1' ;;
    bad-unit) lm_load_state=bad-setting ;;
  esac
  if [[ -n "$lm_source" ]]; then
    printf '[Service]\nExecStart=\nExecStart=-%s\n' "$lm_exec" >"$lm_source"
    lm_paths="\"$lm_source\" $lm_terminal"
    for lm_file in "$lm_source" "$lm_terminal"; do
      printf '# %s\n' "$lm_file"
      cat -- "$lm_file"
    done >"$lm_case/getty.cat"
  fi
  if [[ "$lm_check" != template ]]; then
    printf '[Service]\nExecStart=\nExecStart=-/usr/bin/agetty --autologin testuser tty1\n' >"$lm_case/getty.d/lightxdm-autologin.conf"
  fi
  cp "$lm_case/choices.before" "$lm_choices"
  : >"$lm_case/getty.log"
  lm_pw_rc=0
  lm_pw_out="$(LM_GETTY_EXEC="$lm_exec" LM_GETTY_DROPINS="$lm_paths" LM_GETTY_CAT="$lm_case/getty.cat" LM_GETTY_SHOW_RC="$lm_show_rc" \
    LM_GETTY_LOAD_STATE="$lm_load_state" LM_GETTY_RELOAD_RC="$lm_reload_rc" LM_SYSCTL_LOG="$lm_case/getty.log" \
    run_lm_sim_cmd --login-mode password "${lm_pw_flags[@]}" --non-interactive 2>&1)" || lm_pw_rc=$?
  if [[ $lm_pw_rc -eq 0 || "$lm_pw_out" == *"Login mode switched"* || "$lm_pw_out" == *"Autologin disabled."* ||
    "$lm_pw_out" != *"getty@tty1.service"* || -e "$lm_case/getty.d/lightxdm-autologin.conf" ||
    ( -n "$lm_source" && ( ! -f "$lm_source" || "$lm_pw_out" != *"still enables autologin"* ||
      "$lm_pw_out" != *"$lm_source"* || "$lm_pw_out" == *"$lm_terminal"* ) ) ||
    ( -z "$lm_source" && "$lm_pw_out" != *"Cannot verify TTY1 password login"* ) ||
    "$(cat "$lm_case/getty.log")" != *"$lm_calls"* ]] ||
    ! cmp -s "$lm_choices" "$lm_case/choices.before" || ! cmp -s "$lm_case/etc/pam.d/login" "$lm_case/login.before"; then
    fail "password switch with $lm_check (rc=$lm_pw_rc, choices=$(cat "$lm_choices"), output=$lm_pw_out)"
  else
    pass "password switch verification ($lm_check) stops before changing PAM or saving choices"
  fi
  [[ -z "$lm_source" ]] || rm -f "$lm_source"
done

# A later password command wins even when an applicable file still contains --autologin.
printf '[Service]\nExecStart=\nExecStart=-/usr/bin/agetty --autologin admin tty1\n' >"$lm_instance"
cat >"$lm_template" <<'EOF'
[Service]
ExecStart=
ExecStart=-/sbin/agetty -o '-p -- \\u' --noclear - ${TERM}
EOF
lm_pw_rc=0
# shellcheck disable=SC2016  # systemd's argv contains literal \u and ${TERM}.
lm_pw_out="$(LM_GETTY_EXEC='/sbin/agetty -o -p -- \u --noclear - ${TERM}' LM_GETTY_DROPINS="$lm_instance $lm_template" \
  run_lm_sim_cmd --login-mode password --non-interactive 2>&1)" || lm_pw_rc=$?
if [[ $lm_pw_rc -eq 0 && "$lm_pw_out" == *"Login mode switched to password login"* && "$lm_pw_out" != *"$lm_instance"* &&
  -f "$lm_instance" && -f "$lm_template" ]] && grep -Fxq 'no_keyring=0' "$lm_choices"; then
  pass "password switch accepts the effective password getty when it overrides autologin"
else
  fail "password switch with overridden autologin (rc=$lm_pw_rc, output=$lm_pw_out)"
fi
rm -f "$lm_instance" "$lm_template" "$lm_terminal"

# An autologin switch must verify the loaded command and target account before committing PAM removal or saving choices.
autologin_verify_case() (
  local original="$lm_case" lm_case="$TMP_DIR/autologin-verify-$1" check="$1"
  local pam="$lm_case/etc/pam.d" record_dir="$lm_case/etc/lightxdm" dropins="$lm_case/getty.d"
  local choices="$lm_case/home/.local/state/lightxdm/install-choices"
  local instance="$dropins/zz-override.conf" template="$lm_case/getty@.service.d/zz-override login.conf"
  local terminal="$dropins/90-terminal.conf" source="" paths="" exec_cmd="" show_rc=0 load_state=loaded
  local expect_msg="" out="" rc=0 use_raw=0 raw_reply="" f=""
  mkdir -p "$pam" "$record_dir" "$dropins" "${choices%/*}" "${template%/*}" "$lm_case/systemd_run"
  ln -s "$original/sim" "$lm_case/sim"
  ln -s "$original/bin" "$lm_case/bin"
  printf 'de=xfce\nno_packages=1\n' >"$choices"
  cp -- "$choices" "$lm_case/choices.before"
  printf 'auth include system-local-login\nsession include system-local-login\n' >"$pam/stack"
  ln -s stack "$pam/login"
  cp -- "$pam/stack" "$pam/login.lightxdm.bak"
  printf '%s\n' "$PAM_GNOME_KEYRING_AUTH" "$PAM_GNOME_KEYRING_SESSION" >>"$pam/stack"
  chmod 640 "$pam/stack"
  ln "$pam/stack" "$lm_case/original-stack"
  printf 'gnome\n' >"$record_dir/pam-keyring"
  cat >"$terminal" <<'EOF'
[Service]
Environment=LANG=C \
  ExecStart=example
EOF
  # shellcheck disable=SC2016  # systemd expands $TERM.
  printf '%s\n' '[Service]' 'ExecStart=' 'ExecStart=-/usr/bin/agetty --autologin legacy --noclear %I $TERM' >"$dropins/override.conf"
  if [[ "$check" == password-template ]]; then
    printf '[Service]\nExecStart=\nExecStart=-/usr/bin/agetty --autologin olduser tty1\n' >"$dropins/lightxdm-autologin.conf"
  fi
  case "$check" in
    password-instance)
      source="$instance"
      exec_cmd='/usr/bin/agetty --noreset --noclear - linux'
      expect_msg='still requests a password instead of autologin for testuser'
      ;;
    password-template)
      source="$template"
      # shellcheck disable=SC2016  # systemd argv contains literal \u and ${TERM}.
      exec_cmd='/sbin/agetty -o -p -- \u --noclear - ${TERM}'
      expect_msg='still requests a password instead of autologin for testuser'
      ;;
    other-user-eq)
      source="$instance"
      # shellcheck disable=SC2016  # systemd expands $TERM.
      exec_cmd='/usr/bin/agetty --autologin=admin --noclear tty1 $TERM'
      expect_msg='enables autologin for admin instead of testuser'
      ;;
    other-user-short)
      source="$template"
      exec_cmd='/sbin/agetty -a otheruser tty1'
      expect_msg='enables autologin for otheruser instead of testuser'
      ;;
    query-error)
      show_rc=1
      expect_msg='Cannot verify TTY1 autologin for testuser because systemctl could not inspect getty@tty1.service'
      ;;
    unreadable-reply)
      use_raw=1
      raw_reply=$'Failed to connect to bus\n'
      expect_msg='Cannot verify TTY1 autologin for testuser because systemctl could not inspect getty@tty1.service'
      ;;
    empty-reply)
      use_raw=1
      raw_reply=""
      expect_msg='Cannot verify TTY1 autologin for testuser because systemctl could not inspect getty@tty1.service'
      ;;
    empty-exec)
      exec_cmd=""
      expect_msg='Cannot verify TTY1 autologin for testuser from the effective ExecStart of getty@tty1.service'
      ;;
    custom-wrapper)
      exec_cmd='/usr/local/bin/tty-login --autologin testuser tty1'
      expect_msg='Cannot verify TTY1 autologin for testuser from the effective ExecStart of getty@tty1.service'
      ;;
    login-options-no-f)
      # shellcheck disable=SC2016  # systemd argv contains literal \u and ${TERM}.
      exec_cmd='/sbin/agetty -o -p -- \u --noclear --autologin testuser - ${TERM}'
      expect_msg='Cannot verify TTY1 autologin for testuser from the effective ExecStart of getty@tty1.service'
      ;;
    duplicate-flag)
      exec_cmd='/usr/bin/agetty --autologin testuser --autologin admin tty1'
      expect_msg='Cannot verify TTY1 autologin for testuser from the effective ExecStart of getty@tty1.service'
      ;;
    bad-unit)
      # shellcheck disable=SC2016  # systemd expands $TERM.
      exec_cmd='/usr/bin/agetty --autologin testuser --noclear tty1 $TERM'
      load_state=bad-setting
      expect_msg='Cannot verify TTY1 autologin for testuser from the effective ExecStart of getty@tty1.service'
      ;;
    match-override)
      source="$template"
      # shellcheck disable=SC2016  # systemd argv contains literal \u and ${TERM}.
      exec_cmd='/sbin/agetty -o -p -f -- \u --noclear --autologin=testuser - ${TERM}'
      printf '[Service]\nExecStart=\nExecStart=-/usr/bin/agetty --autologin admin tty1\n' >"$instance"
      ;;
  esac
  if [[ -n "$source" ]]; then
    printf '[Service]\nExecStart=\nExecStart=-%s\n' "$exec_cmd" >"$source"
    paths="\"$source\" $terminal"
    for f in "$source" "$terminal"; do
      printf '# %s\n' "$f"
      cat -- "$f"
    done >"$lm_case/getty.cat"
  fi
  cp -a -- "$lm_case/etc" "$lm_case/etc.before"
  cp -a -- "$dropins" "$lm_case/getty.before"
  : >"$lm_case/getty.log"
  export LM_GETTY_DROPINS="$paths" LM_GETTY_CAT="$lm_case/getty.cat" \
    LM_GETTY_SHOW_RC="$show_rc" LM_GETTY_LOAD_STATE="$load_state" LM_SYSCTL_LOG="$lm_case/getty.log"
  if [[ $use_raw -eq 1 ]]; then
    unset LM_GETTY_EXEC
    export LM_GETTY_SHOW_RAW="$raw_reply"
  else
    unset LM_GETTY_SHOW_RAW
    export LM_GETTY_EXEC="$exec_cmd"
  fi
  out="$(run_lm_sim_cmd --login-mode autologin --non-interactive 2>&1)" || rc=$?
  if [[ "$check" == match-override ]]; then
    if ! { [[ $rc -eq 0 && "$out" == *"Login mode switched to autologin for testuser"* &&
      "$out" != *"overrides autologin"* && "$out" != *"did not complete"* && -f "$dropins/lightxdm-autologin.conf" &&
      ! -e "$dropins/override.conf" && ! -e "$record_dir/pam-keyring" ]] &&
      ! grep -Fq 'pam_gnome_keyring.so' "$pam/login" &&
      grep -Fxq 'no_keyring=1' "$choices"; }; then
      echo "rc=$rc out=$out"
      return 1
    fi
    return 0
  fi
  local log_lines
  log_lines="$(cat "$lm_case/getty.log")"
  if [[ $rc -eq 0 || "$out" == *"Login mode switched"* || "$out" == *"Autologin enabled for"* ||
    "$out" != *"$expect_msg"* || "$out" != *$'\n'"$lm_back_line" ||
    ( -n "$source" && ( "$out" != *"ExecStart is set in $source"* || "$out" == *"$terminal"* ) ) ||
    "$log_lines" != *$'systemctl daemon-reload\nsystemctl show'*$'systemctl daemon-reload'* ]]; then
    echo "rc=$rc log=$log_lines out=$out"
    return 1
  fi
  if [[ "$check" == password-template ]]; then
    cp -- "$lm_case/getty.before/lightxdm-autologin.conf" "$lm_case/getty.before/lightxdm-autologin.conf.lightxdm-edited"
  fi
  diff -r --no-dereference -- "$lm_case/etc.before" "$lm_case/etc" &&
    diff -r --no-dereference -- "$lm_case/getty.before" "$dropins" &&
    [[ "$pam/stack" -ef "$lm_case/original-stack" && "$(stat -c %a -- "$pam/stack")" == 640 ]] &&
    cmp -- "$choices" "$lm_case/choices.before"
)
# With the default paths, the switch runs its scripts through sudo alone.
# shellcheck disable=SC2016  # expand inside the child shell
lm_plain="$(bash -c 'source "$1/install.sh" || exit 1
  _login_mode_has_custom_env() { return 1; }
  sudo() { printf "sudo %s\n" "$*"; }
  _login_mode_sudo_script script --option' _ "$REPO_ROOT" 2>&1)" || true
if [[ "$lm_plain" == "sudo bash script --option" ]]; then
  pass "the login mode switch runs its scripts as root with the default paths"
else
  fail "login mode switch with the default paths: $lm_plain"
fi

for lm_auto_check in password-instance password-template other-user-eq other-user-short query-error unreadable-reply empty-reply empty-exec custom-wrapper login-options-no-f duplicate-flag bad-unit match-override; do
  if output="$(autologin_verify_case "$lm_auto_check" 2>&1)"; then
    if [[ "$lm_auto_check" == match-override ]]; then
      pass "autologin switch succeeds when the effective getty matches the target account"
    else
      pass "autologin switch verification ($lm_auto_check) fails and restores prior managed files and choices"
    fi
  else
    fail "autologin switch verification ($lm_auto_check): $output"
  fi
done

rm -f "$lm_case/getty.d/lightxdm-autologin.conf"
cat >"$lm_case/etc/pam.d/login" <<EOF
#%PAM-1.0
# lightXDM: GNOME on TTY1 needs a wayland session type (uninstall.sh removes this)
session    [success=2 default=ignore] pam_succeed_if.so quiet tty notin tty1:/dev/tty1
session    [success=1 default=ignore] pam_succeed_if.so quiet user != testuser
session    optional   pam_env.so readenv=0 user_readenv=0 conffile=$lm_case/etc/lightxdm/gnome-session-type.conf
auth       include      system-local-login
session    include      system-local-login
auth       [default=ignore]   pam_gnome_keyring.so
session    optional   pam_gnome_keyring.so auto_start
EOF
printf 'XDG_SESSION_TYPE DEFAULT=wayland\n' >"$lm_case/etc/lightxdm/gnome-session-type.conf"
printf 'gnome\n' >"$lm_case/etc/lightxdm/pam-keyring"
printf 'de=gnome\nno_packages=1\n' >"$lm_case/home/.local/state/lightxdm/install-choices"
printf 'custom-edited-wayland\n' >"$lm_case/home/.wayland-session"
chmod 755 "$lm_case/home/.wayland-session"

set +e
lm_sim_auto_out="$(LM_USER=otheruser run_lm_sim_cmd --login-mode autologin --non-interactive 2>&1)"
lm_sim_auto_rc=$?
set -e
if [[ $lm_sim_auto_rc -ne 0 ||
  ! -f "$lm_case/getty.d/lightxdm-autologin.conf" ||
  -e "$lm_case/etc/lightxdm/pam-keyring" ||
  ! -f "$lm_case/etc/lightxdm/gnome-session-type.conf" ||
  "$(cat "$lm_case/home/.wayland-session")" != "custom-edited-wayland" ]] ||
  ! grep -Fq -- '--autologin testuser ' "$lm_case/getty.d/lightxdm-autologin.conf" ||
  grep -Fq 'pam_gnome_keyring.so' "$lm_case/etc/pam.d/login" ||
  ! grep -Fq 'conffile='"$lm_case/etc/lightxdm/gnome-session-type.conf" "$lm_case/etc/pam.d/login"; then
  lm_ok=0
  lm_report+=" [sim-to-autologin rc=$lm_sim_auto_rc out=$lm_sim_auto_out pam=$(cat "$lm_case/etc/pam.d/login")]"
fi

# After a rename or a change of the owner GNOME's block still names the former account, and the switch gives it the present
# one. It leaves an edited block and the block beside another desktop alone. That step comes last, so a switch that stops
# before it leaves the former account's login whole, and it says when it cannot write.
cp -- "$lm_case/etc/pam.d/login" "$lm_case/login.block"
for lm_former_case in preview hidden-preview hidden-xfce-preview live no-settings edited xfce refused blocked; do
  sed 's/user != testuser$/user != formername/' "$lm_case/login.block" >"$lm_case/etc/pam.d/login"
  rm -f "$lm_case/getty.d/lightxdm-autologin.conf"
  lm_former_args=(--login-mode autologin --non-interactive)
  lm_former_want=formername lm_former_want_rc=0 lm_former_fail_cmd=""
  case "$lm_former_case" in
    *preview)
      lm_former_args=(--login-mode autologin --dry-run)
      [[ "$lm_former_case" == preview ]] || chmod 000 "$lm_case/etc/pam.d/login"
      [[ "$lm_former_case" != *xfce* ]] || printf 'de=xfce\nno_packages=1\n' >"$lm_case/home/.local/state/lightxdm/install-choices"
      ;;
    live) lm_former_want=testuser ;;
    no-settings)
      rm -- "$lm_case/etc/lightxdm/gnome-session-type.conf"
      lm_former_want=testuser
      ;;
    edited) sed -i 's/quiet user != formername$/user != formername/' "$lm_case/etc/pam.d/login" ;;
    xfce) printf 'de=xfce\nno_packages=1\n' >"$lm_case/home/.local/state/lightxdm/install-choices" ;;
    refused) lm_former_want_rc=1 lm_former_fail_cmd=env ;; # the writer of the drop-in runs as "sudo env ... bash"
    blocked)
      mv -- "$lm_case/etc/pam.d/login.lightxdm.bak" "$lm_case/login.bak"
      mkdir -- "$lm_case/etc/pam.d/login.lightxdm.bak"
      lm_former_want_rc=1
      ;;
  esac
  set +e
  lm_former_out="$(LM_SUDO_FAIL_CMD="$lm_former_fail_cmd" run_lm_sim_cmd "${lm_former_args[@]}" 2>&1)"
  lm_former_rc=$?
  set -e
  chmod 644 "$lm_case/etc/pam.d/login"
  lm_former_ok=1
  [[ $lm_former_rc -eq $lm_former_want_rc ]] &&
    grep -Eq "^session +\\[success=1 default=ignore\\] pam_succeed_if.so (quiet )?user != $lm_former_want\$" "$lm_case/etc/pam.d/login" &&
    [[ "$(grep -Fc 'pam_succeed_if.so' "$lm_case/etc/pam.d/login")" -eq 2 ]] || lm_former_ok=0
  case "$lm_former_case" in
    hidden-preview)
      [[ $EUID -eq 0 || ( "$lm_former_out" == *"GNOME session type: $lm_case/etc/pam.d/login"$'\n''  existing block: unknown (needs root)'$'\n'* &&
        "$lm_former_out" == *"Note: dotfiles, packages, shell hooks, and display managers stay unchanged."* ) ]] || lm_former_ok=0
      ;;
    hidden-xfce-preview)
      [[ "$lm_former_out" != *"GNOME session type:"* && "$lm_former_out" == *", GNOME session-type config, and display managers stay unchanged."* ]] ||
        lm_former_ok=0
      printf 'de=gnome\nno_packages=1\n' >"$lm_case/home/.local/state/lightxdm/install-choices"
      ;;
    preview)
      [[ "$lm_former_out" == *$'\n''session    [success=1 default=ignore] pam_succeed_if.so quiet user != testuser'$'\n'* &&
        "$lm_former_out" == *"Note: dotfiles, packages, shell hooks, and display managers stay unchanged."* &&
        ! -e "$lm_case/getty.d/lightxdm-autologin.conf" ]] || lm_former_ok=0
      ;;
    refused) [[ ! -e "$lm_case/getty.d/lightxdm-autologin.conf" ]] || lm_former_ok=0 ;;
    blocked)
      rmdir -- "$lm_case/etc/pam.d/login.lightxdm.bak"
      mv -- "$lm_case/login.bak" "$lm_case/etc/pam.d/login.lightxdm.bak"
      [[ "$lm_former_out" == *"ERROR: $lm_case/etc/pam.d/login.lightxdm.bak must be"* && "$lm_former_out" != *"Login mode switched"* ]] ||
        lm_former_ok=0
      ;;
    *)
      grep -Fq -- '--autologin testuser ' "$lm_case/getty.d/lightxdm-autologin.conf" 2>/dev/null &&
        [[ -f "$lm_case/etc/lightxdm/gnome-session-type.conf" ]] || lm_former_ok=0
      printf 'de=gnome\nno_packages=1\n' >"$lm_case/home/.local/state/lightxdm/install-choices"
      ;;
  esac
  if [[ $lm_former_ok -eq 0 ]]; then
    lm_ok=0
    lm_report+=" [former-account $lm_former_case rc=$lm_former_rc out=$lm_former_out pam=$(cat "$lm_case/etc/pam.d/login")]"
  fi
done
cp -- "$lm_case/login.block" "$lm_case/etc/pam.d/login"

# The login file lost GNOME's block, as after a .pacnew merge; the switch brings it back.
cp -- "$lm_case/etc/pam.d/login.lightxdm.bak" "$lm_case/etc/pam.d/login"
rm -f -- "$lm_case/etc/lightxdm/gnome-session-type.conf"
set +e
lm_sim_pw_out="$(LM_USER=otheruser run_lm_sim_cmd --login-mode password --non-interactive 2>&1)"
lm_sim_pw_rc=$?
set -e
if [[ $lm_sim_pw_rc -ne 0 ||
  -e "$lm_case/getty.d/lightxdm-autologin.conf" ||
  "$(cat "$lm_case/etc/lightxdm/pam-keyring" 2>/dev/null || true)" != "gnome" ||
  ! -f "$lm_case/etc/lightxdm/gnome-session-type.conf" ||
  "$(cat "$lm_case/home/.wayland-session")" != "custom-edited-wayland" ]] ||
  ! grep -Fxq 'session    [success=1 default=ignore] pam_succeed_if.so quiet user != testuser' "$lm_case/etc/pam.d/login" ||
  ! grep -Fq 'auth       [default=ignore]   pam_gnome_keyring.so' "$lm_case/etc/pam.d/login" ||
  ! grep -Fq 'session    optional   pam_gnome_keyring.so auto_start' "$lm_case/etc/pam.d/login"; then
  lm_ok=0
  lm_report+=" [sim-to-password-gnome rc=$lm_sim_pw_rc out=$lm_sim_pw_out pam=$(cat "$lm_case/etc/pam.d/login")]"
fi

# Idempotent re-run of password mode and custom sway --keyring kwallet switch
set +e
lm_sim_pw2_out="$(run_lm_sim_cmd --login-mode password --non-interactive 2>&1)"
lm_sim_pw2_rc=$?
set -e
if [[ $lm_sim_pw2_rc -ne 0 || "$lm_sim_pw2_out" != *"already exists. Skipping."* ]]; then
  lm_ok=0
  lm_report+=" [sim-password-idempotent rc=$lm_sim_pw2_rc out=$lm_sim_pw2_out]"
fi

printf '#!/bin/bash\nexec sway\n' >"$lm_case/home/.config/lightxdm/.wayland-session-sway"
ln -sf /bin/true "$lm_case/bin/sway"
cp "$lm_case/etc/pam.d/login.lightxdm.bak" "$lm_case/etc/pam.d/login"
rm -f "$lm_case/etc/lightxdm/pam-keyring" "$lm_case/etc/lightxdm/gnome-session-type.conf"
set +e
printf 'de=sway\nno_packages=1\n' >"$lm_case/home/.local/state/lightxdm/install-choices"
lm_sim_sway_inst_out="$(run_lm_sim_cmd --login-mode password --de sway --keyring kwallet --non-interactive 2>&1)"
lm_sim_sway_inst_rc=$?
set -e
if [[ $lm_sim_sway_inst_rc -ne 0 ||
  "$(cat "$lm_case/home/.local/state/lightxdm/install-choices" 2>/dev/null || true)" != $'de=sway\nno_packages=1\nkeyring=kwallet\nno_keyring=0' ||
  "$(cat "$lm_case/etc/lightxdm/pam-keyring" 2>/dev/null || true)" != "kwallet" ]] ||
  ! grep -Fq 'pam_kwallet5.so' "$lm_case/etc/pam.d/login"; then
  lm_ok=0
  lm_report+=" [sim-custom-kwallet-setup rc=$lm_sim_sway_inst_rc choices=$(cat "$lm_case/home/.local/state/lightxdm/install-choices" 2>&1) out=$lm_sim_sway_inst_out]"
fi
set +e
lm_sim_sway_auto_out="$(run_lm_sim_cmd --login-mode autologin --non-interactive 2>&1)"
lm_sim_sway_auto_rc=$?
lm_sim_sway_pw_out="$(run_lm_sim_cmd --login-mode password --non-interactive 2>&1)"
lm_sim_sway_pw_rc=$?
set -e
if [[ $lm_sim_sway_auto_rc -ne 0 || $lm_sim_sway_pw_rc -ne 0 ||
  -e "$lm_case/getty.d/lightxdm-autologin.conf" ||
  "$(cat "$lm_case/home/.local/state/lightxdm/install-choices" 2>/dev/null || true)" != $'de=sway\nno_packages=1\nkeyring=kwallet\nno_keyring=0' ||
  "$(cat "$lm_case/etc/lightxdm/pam-keyring" 2>/dev/null || true)" != "kwallet" ]] ||
  grep -Fq 'pam_gnome_keyring.so' "$lm_case/etc/pam.d/login" ||
  ! grep -Fq 'auth       [default=ignore]   pam_kwallet5.so' "$lm_case/etc/pam.d/login" ||
  ! grep -Fq 'session    optional   pam_kwallet5.so force_run' "$lm_case/etc/pam.d/login"; then
  lm_ok=0
  lm_report+=" [sim-custom-kwallet-roundtrip auto_rc=$lm_sim_sway_auto_rc pw_rc=$lm_sim_sway_pw_rc choices=$(cat "$lm_case/home/.local/state/lightxdm/install-choices" 2>&1) pam=$(cat "$lm_case/etc/pam.d/login") auto_out=$lm_sim_sway_auto_out out=$lm_sim_sway_pw_out]"
fi
# Old install-choices without keyring= plus a kwallet record keeps KWallet across autologin then password.
printf 'de=sway\nno_packages=1\n' >"$lm_case/home/.local/state/lightxdm/install-choices"
printf 'kwallet\n' >"$lm_case/etc/lightxdm/pam-keyring"
set +e
lm_sim_old_kw_auto_out="$(run_lm_sim_cmd --login-mode autologin --non-interactive 2>&1)"
lm_sim_old_kw_auto_rc=$?
lm_sim_old_kw_pw_out="$(run_lm_sim_cmd --login-mode password --non-interactive 2>&1)"
lm_sim_old_kw_pw_rc=$?
set -e
if [[ $lm_sim_old_kw_auto_rc -ne 0 || $lm_sim_old_kw_pw_rc -ne 0 ||
  -e "$lm_case/getty.d/lightxdm-autologin.conf" ||
  "$(cat "$lm_case/home/.local/state/lightxdm/install-choices" 2>/dev/null || true)" != $'de=sway\nno_packages=1\nkeyring=kwallet\nno_keyring=0' ||
  "$(cat "$lm_case/etc/lightxdm/pam-keyring" 2>/dev/null || true)" != "kwallet" ]] ||
  grep -Fq 'pam_gnome_keyring.so' "$lm_case/etc/pam.d/login" ||
  ! grep -Fq 'auth       [default=ignore]   pam_kwallet5.so' "$lm_case/etc/pam.d/login" ||
  ! grep -Fq 'session    optional   pam_kwallet5.so force_run' "$lm_case/etc/pam.d/login"; then
  lm_ok=0
  lm_report+=" [sim-old-choices-kwallet-record-roundtrip auto_rc=$lm_sim_old_kw_auto_rc pw_rc=$lm_sim_old_kw_pw_rc choices=$(cat "$lm_case/home/.local/state/lightxdm/install-choices" 2>&1) pam=$(cat "$lm_case/etc/pam.d/login") auto_out=$lm_sim_old_kw_auto_out out=$lm_sim_old_kw_pw_out]"
fi
# An install from before the pam-keyring record (no record, no keyring=) whose login file holds only
# lightXDM's kwallet lines keeps KWallet across autologin then password: the lines name the backend.
printf 'de=sway\nno_packages=1\n' >"$lm_case/home/.local/state/lightxdm/install-choices"
rm -f "$lm_case/etc/lightxdm/pam-keyring"
cp "$lm_case/etc/pam.d/login.lightxdm.bak" "$lm_case/etc/pam.d/login"
printf '%s\n' "$PAM_KWALLET_AUTH" "$PAM_KWALLET_SESSION" >>"$lm_case/etc/pam.d/login"
set +e
lm_sim_v1_kw_auto_out="$(run_lm_sim_cmd --login-mode autologin --non-interactive 2>&1)"
lm_sim_v1_kw_auto_rc=$?
lm_sim_v1_kw_pw_out="$(run_lm_sim_cmd --login-mode password --non-interactive 2>&1)"
lm_sim_v1_kw_pw_rc=$?
set -e
if [[ $lm_sim_v1_kw_auto_rc -ne 0 || $lm_sim_v1_kw_pw_rc -ne 0 ]] ||
  grep -Fq 'pam_gnome_keyring.so' "$lm_case/etc/pam.d/login" ||
  ! grep -Fxq -- "$PAM_KWALLET_AUTH" "$lm_case/etc/pam.d/login" ||
  ! grep -Fxq -- "$PAM_KWALLET_SESSION" "$lm_case/etc/pam.d/login"; then
  lm_ok=0
  lm_report+=" [sim-pre-record-kwallet-lines-roundtrip auto_rc=$lm_sim_v1_kw_auto_rc pw_rc=$lm_sim_v1_kw_pw_rc choices=$(cat "$lm_case/home/.local/state/lightxdm/install-choices" 2>&1) pam=$(cat "$lm_case/etc/pam.d/login") auto_out=$lm_sim_v1_kw_auto_out out=$lm_sim_v1_kw_pw_out]"
fi
# The same install switched by --login-mode password --no-keyring records keyring=kwallet from the
# lines before it removes them, so a later --login-mode password brings the KWallet lines back.
printf 'de=sway\nno_packages=1\n' >"$lm_case/home/.local/state/lightxdm/install-choices"
rm -f "$lm_case/etc/lightxdm/pam-keyring"
cp "$lm_case/etc/pam.d/login.lightxdm.bak" "$lm_case/etc/pam.d/login"
printf '%s\n' "$PAM_KWALLET_AUTH" "$PAM_KWALLET_SESSION" >>"$lm_case/etc/pam.d/login"
set +e
lm_sim_v1_kw_nk_out="$(run_lm_sim_cmd --login-mode password --no-keyring --non-interactive 2>&1)"
lm_sim_v1_kw_nk_rc=$?
lm_sim_v1_kw_nk_choices="$(cat "$lm_case/home/.local/state/lightxdm/install-choices" 2>&1)"
lm_sim_v1_kw_nk_pam="$(cat "$lm_case/etc/pam.d/login" 2>&1)"
lm_sim_v1_kw_nk_pw_out="$(run_lm_sim_cmd --login-mode password --non-interactive 2>&1)"
lm_sim_v1_kw_nk_pw_rc=$?
set -e
if [[ $lm_sim_v1_kw_nk_rc -ne 0 || $lm_sim_v1_kw_nk_pw_rc -ne 0 ||
  "$lm_sim_v1_kw_nk_choices" != $'de=sway\nno_packages=1\nkeyring=kwallet\nno_keyring=1' ||
  "$lm_sim_v1_kw_nk_pam" == *pam_kwallet5.so* ]] ||
  grep -Fq 'pam_gnome_keyring.so' "$lm_case/etc/pam.d/login" ||
  ! grep -Fxq -- "$PAM_KWALLET_AUTH" "$lm_case/etc/pam.d/login" ||
  ! grep -Fxq -- "$PAM_KWALLET_SESSION" "$lm_case/etc/pam.d/login"; then
  lm_ok=0
  lm_report+=" [sim-pre-record-kwallet-lines-no-keyring-roundtrip nk_rc=$lm_sim_v1_kw_nk_rc pw_rc=$lm_sim_v1_kw_nk_pw_rc nk_choices=$lm_sim_v1_kw_nk_choices nk_pam=$lm_sim_v1_kw_nk_pam pam=$(cat "$lm_case/etc/pam.d/login") nk_out=$lm_sim_v1_kw_nk_out out=$lm_sim_v1_kw_nk_pw_out]"
fi
# Old install-choices without keyring= / no_keyring= still falls back to gnome when PAM has no kwallet record or lines.
printf 'de=sway\nno_packages=1\n' >"$lm_case/home/.local/state/lightxdm/install-choices"
cp "$lm_case/etc/pam.d/login.lightxdm.bak" "$lm_case/etc/pam.d/login"
rm -f "$lm_case/etc/lightxdm/pam-keyring" "$lm_case/etc/lightxdm/gnome-session-type.conf"
set +e
lm_sim_old_out="$(run_lm_sim_cmd --login-mode password --dry-run 2>&1)"
lm_sim_old_rc=$?
set -e
if [[ $lm_sim_old_rc -ne 0 || "$lm_sim_old_out" != *"Login mode: password (de=sway, keyring=gnome; dry run"* ]]; then
  lm_ok=0
  lm_report+=" [sim-old-choices-fallback rc=$lm_sim_old_rc out=$lm_sim_old_out]"
fi
# --login-mode password targeting another desktop than install-choices leaves install-choices unchanged with a note.
printf 'de=i3\nno_packages=1\nkeyring=gnome\nno_keyring=0\n' >"$lm_case/home/.local/state/lightxdm/install-choices"
cp "$lm_case/etc/pam.d/login.lightxdm.bak" "$lm_case/etc/pam.d/login"
rm -f "$lm_case/etc/lightxdm/pam-keyring" "$lm_case/etc/lightxdm/gnome-session-type.conf"
set +e
lm_sim_other_de_out="$(run_lm_sim_cmd --login-mode password --de plasma --non-interactive 2>&1)"
lm_sim_other_de_rc=$?
set -e
if [[ $lm_sim_other_de_rc -ne 0 ||
  "$(cat "$lm_case/home/.local/state/lightxdm/install-choices" 2>/dev/null || true)" != $'de=i3\nno_packages=1\nkeyring=gnome\nno_keyring=0' ||
  "$(cat "$lm_case/etc/lightxdm/pam-keyring" 2>/dev/null || true)" != "kwallet" ||
  "$lm_sim_other_de_out" != *"leaving saved install choices"* ||
  "$lm_sim_other_de_out" != *"de=i3"* || "$lm_sim_other_de_out" != *"targeted plasma"* ]] ||
  ! grep -Fq 'pam_kwallet5.so' "$lm_case/etc/pam.d/login"; then
  lm_ok=0
  lm_report+=" [sim-other-de-preserves-choices rc=$lm_sim_other_de_rc choices=$(cat "$lm_case/home/.local/state/lightxdm/install-choices" 2>&1) out=$lm_sim_other_de_out]"
fi

# Clobber sequence and foreign kwallet record in --login-mode password:
# 1) Saved custom kwallet desktop keeps kwallet after a run for another desktop rewrote pam-keyring to gnome.
printf 'de=sway\nno_packages=1\nkeyring=kwallet\nno_keyring=0\n' >"$lm_case/home/.local/state/lightxdm/install-choices"
cp "$lm_case/etc/pam.d/login.lightxdm.bak" "$lm_case/etc/pam.d/login"
printf 'kwallet\n' >"$lm_case/etc/lightxdm/pam-keyring"
set +e
lm_sim_clob_other_out="$(run_lm_sim_cmd --login-mode password --de i3 --non-interactive 2>&1)"
lm_sim_clob_other_rc=$?
lm_sim_clob_saved_out="$(run_lm_sim_cmd --login-mode password --non-interactive 2>&1)"
lm_sim_clob_saved_rc=$?
set -e
if [[ $lm_sim_clob_other_rc -ne 0 || $lm_sim_clob_saved_rc -ne 0 ||
  "$(cat "$lm_case/home/.local/state/lightxdm/install-choices" 2>/dev/null || true)" != $'de=sway\nno_packages=1\nkeyring=kwallet\nno_keyring=0' ||
  "$(cat "$lm_case/etc/lightxdm/pam-keyring" 2>/dev/null || true)" != "kwallet" ]] ||
  grep -Fq 'pam_gnome_keyring.so' "$lm_case/etc/pam.d/login" ||
  ! grep -Fq 'pam_kwallet5.so' "$lm_case/etc/pam.d/login"; then
  lm_ok=0
  lm_report+=" [sim-clobber-custom-kwallet other_rc=$lm_sim_clob_other_rc saved_rc=$lm_sim_clob_saved_rc choices=$(cat "$lm_case/home/.local/state/lightxdm/install-choices" 2>&1) rec=$(cat "$lm_case/etc/lightxdm/pam-keyring" 2>&1) pam=$(cat "$lm_case/etc/pam.d/login") out=$lm_sim_clob_other_out/$lm_sim_clob_saved_out]"
fi
# 2) Unsaved custom desktop defaults to gnome even when pam-keyring and login have kwallet from the saved desktop.
printf '#!/bin/bash\nexec river\n' >"$lm_case/home/.config/lightxdm/.wayland-session-river"
ln -sf /bin/true "$lm_case/bin/river"
set +e
lm_sim_unsaved_custom_out="$(run_lm_sim_cmd --login-mode password --de river --non-interactive 2>&1)"
lm_sim_unsaved_custom_rc=$?
set -e
if [[ $lm_sim_unsaved_custom_rc -ne 0 ||
  "$(cat "$lm_case/home/.local/state/lightxdm/install-choices" 2>/dev/null || true)" != $'de=sway\nno_packages=1\nkeyring=kwallet\nno_keyring=0' ||
  "$(cat "$lm_case/etc/lightxdm/pam-keyring" 2>/dev/null || true)" != "gnome" ||
  "$lm_sim_unsaved_custom_out" != *"leaving saved install choices"* ]] ||
  grep -Fq 'pam_kwallet5.so' "$lm_case/etc/pam.d/login" ||
  ! grep -Fq 'pam_gnome_keyring.so' "$lm_case/etc/pam.d/login"; then
  lm_ok=0
  lm_report+=" [sim-unsaved-custom-defaults-gnome rc=$lm_sim_unsaved_custom_rc choices=$(cat "$lm_case/home/.local/state/lightxdm/install-choices" 2>&1) rec=$(cat "$lm_case/etc/lightxdm/pam-keyring" 2>&1) pam=$(cat "$lm_case/etc/pam.d/login") out=$lm_sim_unsaved_custom_out]"
fi
# 3) Saved custom no_keyring=1 desktop defaults to gnome instead of inheriting a foreign kwallet record.
printf 'de=sway\nno_packages=1\nno_keyring=1\n' >"$lm_case/home/.local/state/lightxdm/install-choices"
cp "$lm_case/etc/pam.d/login.lightxdm.bak" "$lm_case/etc/pam.d/login"
printf '%s\n%s\n' 'auth       [default=ignore]   pam_kwallet5.so' 'session    optional   pam_kwallet5.so force_run' >>"$lm_case/etc/pam.d/login"
printf 'kwallet\n' >"$lm_case/etc/lightxdm/pam-keyring"
set +e
lm_sim_foreign_kw_out="$(run_lm_sim_cmd --login-mode password --non-interactive 2>&1)"
lm_sim_foreign_kw_rc=$?
set -e
if [[ $lm_sim_foreign_kw_rc -ne 0 ||
  "$(cat "$lm_case/home/.local/state/lightxdm/install-choices" 2>/dev/null || true)" != $'de=sway\nno_packages=1\nkeyring=gnome\nno_keyring=0' ||
  "$(cat "$lm_case/etc/lightxdm/pam-keyring" 2>/dev/null || true)" != "gnome" ]] ||
  grep -Fq 'pam_kwallet5.so' "$lm_case/etc/pam.d/login" ||
  ! grep -Fq 'pam_gnome_keyring.so' "$lm_case/etc/pam.d/login"; then
  lm_ok=0
  lm_report+=" [sim-foreign-kwallet-no-keyring rc=$lm_sim_foreign_kw_rc choices=$(cat "$lm_case/home/.local/state/lightxdm/install-choices" 2>&1) rec=$(cat "$lm_case/etc/lightxdm/pam-keyring" 2>&1) pam=$(cat "$lm_case/etc/pam.d/login") out=$lm_sim_foreign_kw_out]"
fi
# 4) Saved custom gnome desktop (or no_keyring=1 desktop) keeps gnome across autologin -> password even when pam-keyring says kwallet.
printf 'de=sway\nno_packages=1\nkeyring=gnome\nno_keyring=0\n' >"$lm_case/home/.local/state/lightxdm/install-choices"
cp "$lm_case/etc/pam.d/login.lightxdm.bak" "$lm_case/etc/pam.d/login"
printf '%s\n%s\n' 'auth       [default=ignore]   pam_kwallet5.so' 'session    optional   pam_kwallet5.so force_run' >>"$lm_case/etc/pam.d/login"
printf 'kwallet\n' >"$lm_case/etc/lightxdm/pam-keyring"
set +e
lm_sim_sway_gn_auto_out="$(run_lm_sim_cmd --login-mode autologin --non-interactive 2>&1)"
lm_sim_sway_gn_auto_rc=$?
lm_sim_sway_gn_auto_choices="$(cat "$lm_case/home/.local/state/lightxdm/install-choices" 2>/dev/null || true)"
lm_sim_sway_gn_pw_out="$(run_lm_sim_cmd --login-mode password --non-interactive 2>&1)"
lm_sim_sway_gn_pw_rc=$?
set -e
if [[ $lm_sim_sway_gn_auto_rc -ne 0 || $lm_sim_sway_gn_pw_rc -ne 0 ||
  "$lm_sim_sway_gn_auto_choices" != $'de=sway\nno_packages=1\nkeyring=gnome\nno_keyring=1' ||
  "$(cat "$lm_case/home/.local/state/lightxdm/install-choices" 2>/dev/null || true)" != $'de=sway\nno_packages=1\nkeyring=gnome\nno_keyring=0' ||
  "$(cat "$lm_case/etc/lightxdm/pam-keyring" 2>/dev/null || true)" != "gnome" ]] ||
  grep -Fq 'pam_kwallet5.so' "$lm_case/etc/pam.d/login" ||
  ! grep -Fq 'pam_gnome_keyring.so' "$lm_case/etc/pam.d/login"; then
  lm_ok=0
  lm_report+=" [sim-custom-gnome-foreign-kwallet-autologin auto_rc=$lm_sim_sway_gn_auto_rc pw_rc=$lm_sim_sway_gn_pw_rc auto_choices=$lm_sim_sway_gn_auto_choices choices=$(cat "$lm_case/home/.local/state/lightxdm/install-choices" 2>&1) rec=$(cat "$lm_case/etc/lightxdm/pam-keyring" 2>&1) pam=$(cat "$lm_case/etc/pam.d/login") out=$lm_sim_sway_gn_auto_out/$lm_sim_sway_gn_pw_out]"
fi
printf 'de=sway\nno_packages=1\nno_keyring=1\n' >"$lm_case/home/.local/state/lightxdm/install-choices"
cp "$lm_case/etc/pam.d/login.lightxdm.bak" "$lm_case/etc/pam.d/login"
printf '%s\n%s\n' 'auth       [default=ignore]   pam_kwallet5.so' 'session    optional   pam_kwallet5.so force_run' >>"$lm_case/etc/pam.d/login"
printf 'kwallet\n' >"$lm_case/etc/lightxdm/pam-keyring"
set +e
lm_sim_sway_nk_auto_out="$(run_lm_sim_cmd --login-mode autologin --non-interactive 2>&1)"
lm_sim_sway_nk_auto_rc=$?
lm_sim_sway_nk_auto_choices="$(cat "$lm_case/home/.local/state/lightxdm/install-choices" 2>/dev/null || true)"
lm_sim_sway_nk_pw_out="$(run_lm_sim_cmd --login-mode password --non-interactive 2>&1)"
lm_sim_sway_nk_pw_rc=$?
set -e
if [[ $lm_sim_sway_nk_auto_rc -ne 0 || $lm_sim_sway_nk_pw_rc -ne 0 ||
  "$lm_sim_sway_nk_auto_choices" != $'de=sway\nno_packages=1\nno_keyring=1' ||
  "$(cat "$lm_case/home/.local/state/lightxdm/install-choices" 2>/dev/null || true)" != $'de=sway\nno_packages=1\nkeyring=gnome\nno_keyring=0' ||
  "$(cat "$lm_case/etc/lightxdm/pam-keyring" 2>/dev/null || true)" != "gnome" ]] ||
  grep -Fq 'pam_kwallet5.so' "$lm_case/etc/pam.d/login" ||
  ! grep -Fq 'pam_gnome_keyring.so' "$lm_case/etc/pam.d/login"; then
  lm_ok=0
  lm_report+=" [sim-custom-nokeyring-foreign-kwallet-autologin auto_rc=$lm_sim_sway_nk_auto_rc pw_rc=$lm_sim_sway_nk_pw_rc auto_choices=$lm_sim_sway_nk_auto_choices choices=$(cat "$lm_case/home/.local/state/lightxdm/install-choices" 2>&1) rec=$(cat "$lm_case/etc/lightxdm/pam-keyring" 2>&1) pam=$(cat "$lm_case/etc/pam.d/login") out=$lm_sim_sway_nk_auto_out/$lm_sim_sway_nk_pw_out]"
fi
# 5) --login-mode password --no-keyring removes existing lightXDM keyring lines and pam-keyring state, disables autologin, and records no_keyring=1.
printf 'de=sway\nno_packages=1\nkeyring=kwallet\nno_keyring=0\n' >"$lm_case/home/.local/state/lightxdm/install-choices"
cp "$lm_case/etc/pam.d/login.lightxdm.bak" "$lm_case/etc/pam.d/login"
printf '%s\n%s\n' 'auth       [default=ignore]   pam_kwallet5.so' 'session    optional   pam_kwallet5.so force_run' >>"$lm_case/etc/pam.d/login"
printf 'kwallet\n' >"$lm_case/etc/lightxdm/pam-keyring"
printf "[Service]\nExecStart=\nExecStart=-/usr/bin/agetty --autologin testuser --noclear %%I \$TERM\n" >"$lm_case/getty.d/lightxdm-autologin.conf"
set +e
lm_sim_pwnk_out="$(run_lm_sim_cmd --login-mode password --no-keyring --non-interactive 2>&1)"
lm_sim_pwnk_rc=$?
set -e
if [[ $lm_sim_pwnk_rc -ne 0 ||
  -e "$lm_case/getty.d/lightxdm-autologin.conf" ||
  -e "$lm_case/etc/lightxdm/pam-keyring" ||
  "$(cat "$lm_case/home/.local/state/lightxdm/install-choices" 2>/dev/null || true)" != $'de=sway\nno_packages=1\nkeyring=kwallet\nno_keyring=1' ]] ||
  grep -Eq 'pam_kwallet5\.so|pam_gnome_keyring\.so' "$lm_case/etc/pam.d/login"; then
  lm_ok=0
  lm_report+=" [sim-password-no-keyring rc=$lm_sim_pwnk_rc choices=$(cat "$lm_case/home/.local/state/lightxdm/install-choices" 2>&1) pam=$(cat "$lm_case/etc/pam.d/login") out=$lm_sim_pwnk_out]"
fi
cp "$lm_case/etc/pam.d/login" "$lm_case/etc/pam.d/login.lightxdm.bak"
# 6) --no-keyring --autologin setup switching to --login-mode password --no-keyring (no backup file) disables autologin and leaves no keyring PAM lines.
printf 'de=xfce\nno_packages=1\nno_keyring=1\n' >"$lm_case/home/.local/state/lightxdm/install-choices"
rm -f "$lm_case/etc/pam.d/login.lightxdm.bak" "$lm_case/etc/lightxdm/pam-keyring"
printf "[Service]\nExecStart=\nExecStart=-/usr/bin/agetty --autologin testuser --noclear %%I \$TERM\n" >"$lm_case/getty.d/lightxdm-autologin.conf"
set +e
lm_sim_autonk_pwnk_out="$(run_lm_sim_cmd --login-mode password --no-keyring --non-interactive 2>&1)"
lm_sim_autonk_pwnk_rc=$?
set -e
if [[ $lm_sim_autonk_pwnk_rc -ne 0 ||
  -e "$lm_case/getty.d/lightxdm-autologin.conf" ||
  -e "$lm_case/etc/lightxdm/pam-keyring" ||
  "$(cat "$lm_case/home/.local/state/lightxdm/install-choices" 2>/dev/null || true)" != $'de=xfce\nno_packages=1\nno_keyring=1' ]] ||
  grep -Eq 'pam_kwallet5\.so|pam_gnome_keyring\.so' "$lm_case/etc/pam.d/login"; then
  lm_ok=0
  lm_report+=" [sim-autologin-nokeyring-to-password-nokeyring rc=$lm_sim_autonk_pwnk_rc choices=$(cat "$lm_case/home/.local/state/lightxdm/install-choices" 2>&1) pam=$(cat "$lm_case/etc/pam.d/login") out=$lm_sim_autonk_pwnk_out]"
fi
cp "$lm_case/etc/pam.d/login" "$lm_case/etc/pam.d/login.lightxdm.bak"

# Live round-trip with real uninstall.sh --keyring-only and enable-autologin.sh via unshare -r (if available)
if unshare -r true >/dev/null 2>&1; then
  rm -f "$lm_case/getty.d/lightxdm-autologin.conf"
  cp "$lm_case/etc/pam.d/login.lightxdm.bak" "$lm_case/etc/pam.d/login"
  cat >"$lm_case/etc/pam.d/login" <<EOF
#%PAM-1.0
# lightXDM: GNOME on TTY1 needs a wayland session type (uninstall.sh removes this)
session    [success=2 default=ignore] pam_succeed_if.so quiet tty notin tty1:/dev/tty1
session    [success=1 default=ignore] pam_succeed_if.so quiet user != testuser
session    optional   pam_env.so readenv=0 user_readenv=0 conffile=$lm_case/etc/lightxdm/gnome-session-type.conf
auth       include      system-local-login
session    include      system-local-login
auth       [default=ignore]   pam_gnome_keyring.so
session    optional   pam_gnome_keyring.so auto_start
EOF
  printf 'XDG_SESSION_TYPE DEFAULT=wayland\n' >"$lm_case/etc/lightxdm/gnome-session-type.conf"
  printf 'gnome\n' >"$lm_case/etc/lightxdm/pam-keyring"
  printf 'de=gnome\nno_packages=1\n' >"$lm_case/home/.local/state/lightxdm/install-choices"
  printf 'custom-edited-wayland\n' >"$lm_case/home/.wayland-session"
  chmod 755 "$lm_case/home/.wayland-session"

  set +e
  lm_live_auto_out="$(LM_USE_UNSHARE=1 run_lm_cmd --login-mode autologin --non-interactive 2>&1)"
  lm_live_auto_rc=$?
  set -e
  if [[ $lm_live_auto_rc -ne 0 || "$lm_live_auto_out" == *"Done (--keyring-only)"* || "$lm_live_auto_out" == *"To log in on TTY1 without a password"* ||
    ! -f "$lm_case/getty.d/lightxdm-autologin.conf" ||
    -e "$lm_case/etc/lightxdm/pam-keyring" ||
    ! -f "$lm_case/etc/lightxdm/gnome-session-type.conf" ||
    "$(cat "$lm_case/home/.wayland-session")" != "custom-edited-wayland" ]] ||
    grep -Fq 'pam_gnome_keyring.so' "$lm_case/etc/pam.d/login" ||
    ! grep -Fq 'conffile='"$lm_case/etc/lightxdm/gnome-session-type.conf" "$lm_case/etc/pam.d/login"; then
    lm_ok=0
    lm_report+=" [live-to-autologin rc=$lm_live_auto_rc out=$lm_live_auto_out pam=$(cat "$lm_case/etc/pam.d/login")]"
  fi

  # Only root can read this login file, whose GNOME block still names a former account.
  sed -i 's/user != testuser$/user != formername/' "$lm_case/etc/pam.d/login"
  chmod 000 "$lm_case/etc/pam.d/login"
  set +e
  lm_live_former_out="$(LM_USE_UNSHARE=1 run_lm_cmd --login-mode autologin --non-interactive 2>&1)"
  lm_live_former_rc=$?
  set -e
  chmod 644 "$lm_case/etc/pam.d/login"
  if [[ $lm_live_former_rc -ne 0 ]] || grep -Fq formername "$lm_case/etc/pam.d/login" ||
    ! grep -Eq '^session .* user != testuser$' "$lm_case/etc/pam.d/login"; then
    lm_ok=0
    lm_report+=" [live-former-account rc=$lm_live_former_rc out=$lm_live_former_out pam=$(cat "$lm_case/etc/pam.d/login")]"
  fi

  # Switch back from autologin -> password (auto-resolving de=gnome from install-choices)
  set +e
  lm_live_pw_out="$(LM_USE_UNSHARE=1 run_lm_cmd --login-mode password --non-interactive 2>&1)"
  lm_live_pw_rc=$?
  set -e
  if [[ $lm_live_pw_rc -ne 0 ||
    -e "$lm_case/getty.d/lightxdm-autologin.conf" ||
    "$(cat "$lm_case/etc/lightxdm/pam-keyring" 2>/dev/null || true)" != "gnome" ||
    ! -f "$lm_case/etc/lightxdm/gnome-session-type.conf" ||
    "$(cat "$lm_case/home/.wayland-session")" != "custom-edited-wayland" ]] ||
    ! grep -Fq 'auth       [default=ignore]   pam_gnome_keyring.so' "$lm_case/etc/pam.d/login" ||
    ! grep -Fq 'session    optional   pam_gnome_keyring.so auto_start' "$lm_case/etc/pam.d/login"; then
    lm_ok=0
    lm_report+=" [live-to-password-gnome rc=$lm_live_pw_rc out=$lm_live_pw_out pam=$(cat "$lm_case/etc/pam.d/login")]"
  fi

  # Switch password+keyring -> password --no-keyring under unshare -r (keeps GNOME block, drops keyring lines, records no_keyring=1)
  printf "[Service]\nExecStart=\nExecStart=-/usr/bin/agetty --autologin testuser --noclear %%I \$TERM\n" >"$lm_case/getty.d/lightxdm-autologin.conf"
  set +e
  lm_live_pwnk_out="$(LM_USE_UNSHARE=1 run_lm_cmd --login-mode password --no-keyring --non-interactive 2>&1)"
  lm_live_pwnk_rc=$?
  set -e
  if [[ $lm_live_pwnk_rc -ne 0 || "$lm_live_pwnk_out" == *"To log in on TTY1 without a password"* || "$lm_live_pwnk_out" == *"Done (--keyring-only)"* ||
    -e "$lm_case/getty.d/lightxdm-autologin.conf" ||
    -e "$lm_case/etc/lightxdm/pam-keyring" ||
    ! -f "$lm_case/etc/lightxdm/gnome-session-type.conf" ||
    "$(cat "$lm_case/home/.local/state/lightxdm/install-choices" 2>/dev/null || true)" != *$'\nno_keyring=1' ]] ||
    grep -Fq 'pam_gnome_keyring.so' "$lm_case/etc/pam.d/login" ||
    ! grep -Fq 'conffile='"$lm_case/etc/lightxdm/gnome-session-type.conf" "$lm_case/etc/pam.d/login"; then
    lm_ok=0
    lm_report+=" [live-to-password-no-keyring-gnome rc=$lm_live_pwnk_rc choices=$(cat "$lm_case/home/.local/state/lightxdm/install-choices" 2>&1) out=$lm_live_pwnk_out pam=$(cat "$lm_case/etc/pam.d/login")]"
  fi

  # Custom session round-trip with --keyring kwallet -> autologin -> password (auto-resolving kwallet from install-choices)
  printf '#!/bin/bash\nexec sway\n' >"$lm_case/home/.config/lightxdm/.wayland-session-sway"
  printf 'de=sway\nno_packages=1\n' >"$lm_case/home/.local/state/lightxdm/install-choices"
  cp "$lm_case/etc/pam.d/login.lightxdm.bak" "$lm_case/etc/pam.d/login"
  rm -f "$lm_case/etc/lightxdm/pam-keyring" "$lm_case/etc/lightxdm/gnome-session-type.conf"
  set +e
  lm_sway_pw_out="$(LM_USE_UNSHARE=1 run_lm_cmd --login-mode password --de sway --keyring kwallet --non-interactive 2>&1)"
  lm_sway_pw_rc=$?
  lm_sway_rt_auto_out="$(LM_USE_UNSHARE=1 run_lm_cmd --login-mode autologin --non-interactive 2>&1)"
  lm_sway_rt_auto_rc=$?
  lm_sway_rt_pw_out="$(LM_USE_UNSHARE=1 run_lm_cmd --login-mode password --non-interactive 2>&1)"
  lm_sway_rt_pw_rc=$?
  set -e
  if [[ $lm_sway_pw_rc -ne 0 || $lm_sway_rt_auto_rc -ne 0 || $lm_sway_rt_pw_rc -ne 0 ||
    -e "$lm_case/getty.d/lightxdm-autologin.conf" ||
    "$(cat "$lm_case/home/.local/state/lightxdm/install-choices" 2>/dev/null || true)" != $'de=sway\nno_packages=1\nkeyring=kwallet\nno_keyring=0' ||
    "$(cat "$lm_case/etc/lightxdm/pam-keyring" 2>/dev/null || true)" != "kwallet" ]] ||
    grep -Fq 'pam_gnome_keyring.so' "$lm_case/etc/pam.d/login" ||
    ! grep -Fq 'pam_kwallet5.so' "$lm_case/etc/pam.d/login"; then
    lm_ok=0
    lm_report+=" [live-custom-kwallet pw_rc=$lm_sway_pw_rc auto_rc=$lm_sway_rt_auto_rc rt_pw_rc=$lm_sway_rt_pw_rc out=$lm_sway_pw_out/$lm_sway_rt_auto_out/$lm_sway_rt_pw_out]"
  fi

  # Non-interactive root invocation refused without --dry-run
  set +e
  lm_root_out="$(env -u SUDO_USER HOME="$lm_case/home" USER="$(PATH=/usr/bin:/bin id -un)" unshare -r bash "$REPO_ROOT/install.sh" --login-mode autologin 2>&1)"
  lm_root_rc=$?
  set -e
  if [[ $lm_root_rc -eq 0 || "$lm_root_out" != *"Do not run this script as root"* ]]; then
    lm_ok=0
    lm_report+=" [root-refused rc=$lm_root_rc out=$lm_root_out]"
  fi

  # Under sudo --dry-run (EUID 0 + SUDO_USER=testuser), resolve target user from SUDO_USER
  set +e
  lm_sudo_dry_out="$(
    env \
      SUDO_USER=testuser SUDO_UID="$lm_owner_uid" \
      HOME="$lm_case/home" \
      USER=root \
      XDG_STATE_HOME="$lm_case/home/.local/state" \
      PATH="$lm_case/bin:$PATH" \
      LOGIN_FILE="$lm_case/etc/pam.d/login" \
      PAM_KEYRING_STATE="$lm_case/etc/lightxdm/pam-keyring" \
      PAM_LOGIN_BASE_STATE="$lm_case/etc/lightxdm/pam-login-base" \
      GNOME_SESSION_TYPE_DEST="$lm_case/etc/lightxdm/gnome-session-type.conf" \
      AUTOLOGIN_DROPIN_DIR="$lm_case/getty.d" \
      DM_STATE_FILE="$lm_case/etc/lightxdm/disabled-display-managers" \
      POLKIT_RULE="$lm_case/etc/polkit-1/rules.d/49-nopasswd.rules" \
      unshare -r bash "$REPO_ROOT/install.sh" --login-mode autologin --dry-run 2>&1
  )"
  lm_sudo_dry_rc=$?
  set -e
  if [[ $lm_sudo_dry_rc -ne 0 || "$lm_sudo_dry_out" != *"TTY1 autologin: enable for testuser"* ]]; then
    lm_ok=0
    lm_report+=" [sudo-dry-autologin rc=$lm_sudo_dry_rc out=$lm_sudo_dry_out]"
  fi
fi

# Unreadable 0600 drop-ins in dry-run + broken symlink drop-in preview (non-root)
if [[ $EUID -ne 0 ]]; then
  printf '[Service]\nExecStart=/usr/bin/agetty --autologin testuser\n' >"$lm_case/getty.d/lightxdm-autologin.conf"
  printf '[Service]\nExecStart=/bin/true\n' >"$lm_case/getty.d/00-foreign.conf"
  printf '[Service]\nExecStart=/bin/true\n' >"$lm_case/getty.d/override.conf"
  chmod 000 "$lm_case/getty.d/00-foreign.conf" "$lm_case/getty.d/override.conf"
  set +e
  lm_unread_auto_dry="$(run_lm_cmd --login-mode autologin --dry-run 2>&1)"
  lm_unread_auto_rc=$?
  lm_unread_pw_dry="$(run_lm_cmd --login-mode password --dry-run 2>&1)"
  lm_unread_pw_rc=$?
  set -e
  chmod 644 "$lm_case/getty.d/00-foreign.conf" "$lm_case/getty.d/override.conf"
  rm -f "$lm_case/getty.d/00-foreign.conf" "$lm_case/getty.d/override.conf" "$lm_case/getty.d/lightxdm-autologin.conf"
  if [[ $lm_unread_auto_rc -ne 0 ||
    "$lm_unread_auto_dry" != *"00-foreign.conf: unknown (needs root"* ||
    "$lm_unread_auto_dry" != *"override.conf: unknown (needs root"* ]]; then
    lm_ok=0
    lm_report+=" [unread-auto-dropin rc=$lm_unread_auto_rc out=$lm_unread_auto_dry]"
  fi
  if [[ $lm_unread_pw_rc -ne 0 ||
    "$lm_unread_pw_dry" != *"TTY1 autologin: disable ($lm_case/getty.d/lightxdm-autologin.conf)"* ||
    "$lm_unread_pw_dry" != *"Note: cannot read $lm_case/getty.d/00-foreign.conf"* ]]; then
    lm_ok=0
    lm_report+=" [unread-pw-dropin rc=$lm_unread_pw_rc out=$lm_unread_pw_dry]"
  fi
fi

# Broken symlink lightxdm-autologin.conf preview in password mode
ln -s "$lm_case/nonexistent-dropin-target" "$lm_case/getty.d/lightxdm-autologin.conf"
: >"$lm_sudo_log"
set +e
lm_broken_drop_out="$(run_lm_cmd --login-mode password --dry-run 2>&1)"
lm_broken_drop_rc=$?
set -e
if [[ $lm_broken_drop_rc -ne 0 || -s "$lm_sudo_log" ||
  "$lm_broken_drop_out" != *"TTY1 autologin: remove broken symlink ($lm_case/getty.d/lightxdm-autologin.conf)"* ||
  ! -L "$lm_case/getty.d/lightxdm-autologin.conf" ]]; then
  lm_ok=0
  lm_report+=" [broken-dropin-dry rc=$lm_broken_drop_rc out=$lm_broken_drop_out]"
fi
rm -f "$lm_case/getty.d/lightxdm-autologin.conf"

# Reset current override, valid symlink, both managed files, foreign override, and unreadable override previews in password mode
# shellcheck disable=SC2016  # drop-ins hold literal $TERM
lm_reset_dropin_body=$'[Service]\nExecStart=\nExecStart=-/usr/bin/agetty --autologin testuser --noclear %I $TERM\nExecStart=\nExecStart=-/usr/bin/agetty --noclear %I $TERM\n'
# shellcheck disable=SC2016  # drop-ins hold literal $TERM
lm_legacy_dropin_body=$'[Service]\nExecStart=\nExecStart=-/usr/bin/agetty --autologin legacyuser --noclear %I $TERM\n'
# shellcheck disable=SC2016  # drop-ins hold literal $TERM
lm_foreign_override_body=$'[Service]\n# local custom override\nExecStart=\nExecStart=-/usr/bin/agetty --autologin foreignuser --noclear %I $TERM\n'
# shellcheck disable=SC2016  # drop-ins hold literal $TERM
lm_active_dropin_body=$'[Service]\nExecStart=\nExecStart=-/usr/bin/agetty --autologin testuser --noclear %I $TERM\n'

# Reset current override alone: enable-autologin.sh --status reports disabled, yet --disable removes it
printf '%s' "$lm_reset_dropin_body" >"$lm_case/getty.d/lightxdm-autologin.conf"
: >"$lm_sudo_log"
set +e
lm_reset_pw_out="$(run_lm_cmd --login-mode password --dry-run 2>&1)"
lm_reset_pw_rc=$?
set -e
if [[ $lm_reset_pw_rc -ne 0 || -s "$lm_sudo_log" ||
  "$lm_reset_pw_out" != *"TTY1 autologin: disable ($lm_case/getty.d/lightxdm-autologin.conf)"* ||
  "$lm_reset_pw_out" == *"already disabled"* ||
  ! -f "$lm_case/getty.d/lightxdm-autologin.conf" ]] ||
  ! cmp -s -- "$lm_case/getty.d/lightxdm-autologin.conf" <(printf '%s' "$lm_reset_dropin_body"); then
  lm_ok=0
  lm_report+=" [reset-current-dry rc=$lm_reset_pw_rc out=$lm_reset_pw_out]"
fi

# Reset current override + accepted legacy override: both managed files are named for removal
printf '%s' "$lm_legacy_dropin_body" >"$lm_case/getty.d/override.conf"
: >"$lm_sudo_log"
set +e
lm_reset_both_out="$(run_lm_cmd --login-mode password --dry-run 2>&1)"
lm_reset_both_rc=$?
set -e
if [[ $lm_reset_both_rc -ne 0 || -s "$lm_sudo_log" ||
  "$lm_reset_both_out" != *"TTY1 autologin: disable ($lm_case/getty.d/lightxdm-autologin.conf, $lm_case/getty.d/override.conf)"* ||
  "$lm_reset_both_out" == *"still enables autologin"* ||
  ! -f "$lm_case/getty.d/lightxdm-autologin.conf" || ! -f "$lm_case/getty.d/override.conf" ]] ||
  ! cmp -s -- "$lm_case/getty.d/lightxdm-autologin.conf" <(printf '%s' "$lm_reset_dropin_body") ||
  ! cmp -s -- "$lm_case/getty.d/override.conf" <(printf '%s' "$lm_legacy_dropin_body"); then
  lm_ok=0
  lm_report+=" [reset-both-dry rc=$lm_reset_both_rc out=$lm_reset_both_out]"
fi

# Active current override + accepted legacy override: both managed files are named for removal
printf '%s' "$lm_active_dropin_body" >"$lm_case/getty.d/lightxdm-autologin.conf"
: >"$lm_sudo_log"
set +e
lm_active_both_out="$(run_lm_cmd --login-mode password --dry-run 2>&1)"
lm_active_both_rc=$?
set -e
if [[ $lm_active_both_rc -ne 0 || -s "$lm_sudo_log" ||
  "$lm_active_both_out" != *"TTY1 autologin: disable ($lm_case/getty.d/lightxdm-autologin.conf, $lm_case/getty.d/override.conf)"* ||
  "$lm_active_both_out" == *"still enables autologin"* ||
  ! -f "$lm_case/getty.d/lightxdm-autologin.conf" || ! -f "$lm_case/getty.d/override.conf" ]]; then
  lm_ok=0
  lm_report+=" [active-both-dry rc=$lm_active_both_rc out=$lm_active_both_out]"
fi

# Broken symlink current override + accepted legacy override: both managed files are named for removal
rm -f "$lm_case/getty.d/lightxdm-autologin.conf"
ln -s "$lm_case/nonexistent-dropin-target" "$lm_case/getty.d/lightxdm-autologin.conf"
: >"$lm_sudo_log"
set +e
lm_broken_both_out="$(run_lm_cmd --login-mode password --dry-run 2>&1)"
lm_broken_both_rc=$?
set -e
if [[ $lm_broken_both_rc -ne 0 || -s "$lm_sudo_log" ||
  "$lm_broken_both_out" != *"TTY1 autologin: disable ($lm_case/getty.d/lightxdm-autologin.conf, $lm_case/getty.d/override.conf)"* ||
  ! -L "$lm_case/getty.d/lightxdm-autologin.conf" || ! -f "$lm_case/getty.d/override.conf" ]]; then
  lm_ok=0
  lm_report+=" [broken-both-dry rc=$lm_broken_both_rc out=$lm_broken_both_out]"
fi

# Valid symlink to a reset drop-in alone: listed for removal independently of enabled-for status
rm -f "$lm_case/getty.d/lightxdm-autologin.conf" "$lm_case/getty.d/override.conf"
printf '%s' "$lm_reset_dropin_body" >"$lm_case/valid-dropin-target"
ln -s "$lm_case/valid-dropin-target" "$lm_case/getty.d/lightxdm-autologin.conf"
: >"$lm_sudo_log"
set +e
lm_symlink_reset_out="$(run_lm_cmd --login-mode password --dry-run 2>&1)"
lm_symlink_reset_rc=$?
set -e
if [[ $lm_symlink_reset_rc -ne 0 || -s "$lm_sudo_log" ||
  "$lm_symlink_reset_out" != *"TTY1 autologin: disable ($lm_case/getty.d/lightxdm-autologin.conf)"* ||
  ! -L "$lm_case/getty.d/lightxdm-autologin.conf" ]]; then
  lm_ok=0
  lm_report+=" [symlink-reset-dry rc=$lm_symlink_reset_rc out=$lm_symlink_reset_out]"
fi
rm -f "$lm_case/getty.d/lightxdm-autologin.conf" "$lm_case/valid-dropin-target"

# Reset current override + foreign override.conf: only current file is listed for removal and foreign warning stays
printf '%s' "$lm_reset_dropin_body" >"$lm_case/getty.d/lightxdm-autologin.conf"
printf '%s' "$lm_foreign_override_body" >"$lm_case/getty.d/override.conf"
: >"$lm_sudo_log"
set +e
lm_reset_foreign_out="$(run_lm_cmd --login-mode password --dry-run 2>&1)"
lm_reset_foreign_rc=$?
set -e
if [[ $lm_reset_foreign_rc -ne 0 || -s "$lm_sudo_log" ||
  "$lm_reset_foreign_out" != *"TTY1 autologin: disable ($lm_case/getty.d/lightxdm-autologin.conf)"* ||
  "$lm_reset_foreign_out" == *"TTY1 autologin: disable ($lm_case/getty.d/lightxdm-autologin.conf, $lm_case/getty.d/override.conf)"* ||
  "$lm_reset_foreign_out" != *"Warning: $lm_case/getty.d/override.conf still enables autologin."* ||
  ! -f "$lm_case/getty.d/lightxdm-autologin.conf" || ! -f "$lm_case/getty.d/override.conf" ]] ||
  ! cmp -s -- "$lm_case/getty.d/override.conf" <(printf '%s' "$lm_foreign_override_body"); then
  lm_ok=0
  lm_report+=" [reset-foreign-dry rc=$lm_reset_foreign_rc out=$lm_reset_foreign_out]"
fi

# Foreign override.conf alone: reported as already disabled (untouched) with foreign warning
rm -f "$lm_case/getty.d/lightxdm-autologin.conf"
: >"$lm_sudo_log"
set +e
lm_foreign_only_out="$(run_lm_cmd --login-mode password --dry-run 2>&1)"
lm_foreign_only_rc=$?
set -e
if [[ $lm_foreign_only_rc -ne 0 || -s "$lm_sudo_log" ||
  "$lm_foreign_only_out" != *"TTY1 autologin: already disabled (no lightXDM drop-in)"* ||
  "$lm_foreign_only_out" != *"Warning: $lm_case/getty.d/override.conf still enables autologin."* ||
  ! -f "$lm_case/getty.d/override.conf" ]]; then
  lm_ok=0
  lm_report+=" [foreign-only-dry rc=$lm_foreign_only_rc out=$lm_foreign_only_out]"
fi

# An own drop-in that the live run's getty check refuses: both previews name it and say that the live run would stop.
# A drop-in that the check accepts and a command that systemd has yet to reload leave the preview as it is without one.
lm_own_dropin="$lm_case/getty.d/own.conf"
lm_own_state() { find "$lm_case/home" "$lm_case/etc" "$lm_case/getty.d" -type f -exec sha256sum {} + | sort; }
rm -f "$lm_case/getty.d/override.conf"
for lm_own_args in '--login-mode password --dry-run' '--de xfce --password-login --dry-run'; do
  read -ra lm_own_argv <<<"$lm_own_args"
  : >"$lm_sudo_log"
  set +e
  lm_own_stock_out="$(run_lm_cmd "${lm_own_argv[@]}" 2>&1)"
  lm_own_stock_rc=$?
  set -e
  if [[ $lm_own_stock_rc -ne 0 || "$lm_own_stock_out" != *"TTY1 autologin: already disabled (no lightXDM drop-in)"* ||
    "$lm_own_stock_out" == *"would stop"* ]]; then
    lm_ok=0
    lm_report+=" [own-dropin-dry stock $lm_own_args rc=$lm_own_stock_rc out=$lm_own_stock_out]"
  fi
  for lm_own_check in program noclear reload managed; do
    lm_own_exec='/usr/bin/agetty --login-program /usr/local/bin/tty-login --noclear tty1 linux'
    lm_own_reload=no
    lm_own_want="$lm_own_stock_out"
    case "$lm_own_check" in
      program)
        lm_own_line='TTY1 autologin: already disabled (no lightXDM drop-in)'
        lm_own_want="${lm_own_stock_out/"$lm_own_line"/"$lm_own_line
TTY1 password login: the live run would stop here
Error: Cannot verify TTY1 password login from the effective ExecStart of getty@tty1.service.
ExecStart is set in $lm_own_dropin"}"
        ;;
      noclear) lm_own_exec='/usr/bin/agetty --noclear tty1 linux' ;;
      reload) lm_own_reload=yes ;;
      managed)
        printf '%s' "$lm_active_dropin_body" >"$lm_case/getty.d/lightxdm-autologin.conf"
        lm_own_want="${lm_own_stock_out/"already disabled (no lightXDM drop-in)"/"disable ($lm_override)
  (saved as $lm_override.lightxdm-edited if you edited it)"}"
        ;;
    esac
    printf '[Service]\nExecStart=\nExecStart=-%s\n' "$lm_own_exec" >"$lm_own_dropin"
    printf '# %s\n' "$lm_own_dropin" | cat - "$lm_own_dropin" >"$lm_case/getty.cat"
    lm_own_before="$(lm_own_state)"
    set +e
    lm_own_out="$(LM_GETTY_EXEC="$lm_own_exec" LM_GETTY_DROPINS="$lm_own_dropin" LM_GETTY_CAT="$lm_case/getty.cat" \
      LM_GETTY_NEED_RELOAD="$lm_own_reload" run_lm_cmd "${lm_own_argv[@]}" 2>&1)"
    lm_own_rc=$?
    set -e
    if [[ $lm_own_rc -ne 0 || -s "$lm_sudo_log" || "$lm_own_out" != "$lm_own_want" || "$(lm_own_state)" != "$lm_own_before" ]]; then
      lm_ok=0
      lm_report+=" [own-dropin-dry $lm_own_check $lm_own_args rc=$lm_own_rc out=$lm_own_out]"
    fi
    rm -f "$lm_own_dropin" "$lm_case/getty.d/lightxdm-autologin.conf" "$lm_case/getty.cat"
  done
done
printf '%s' "$lm_foreign_override_body" >"$lm_case/getty.d/override.conf"

# Unreadable override.conf alone (non-root) retains the pinned unknown-needs-root message
if [[ $EUID -ne 0 ]]; then
  chmod 000 "$lm_case/getty.d/override.conf"
  : >"$lm_sudo_log"
  set +e
  lm_unread_legacy_only_out="$(run_lm_cmd --login-mode password --dry-run 2>&1)"
  lm_unread_legacy_only_rc=$?
  set -e
  chmod 644 "$lm_case/getty.d/override.conf"
  if [[ $lm_unread_legacy_only_rc -ne 0 || -s "$lm_sudo_log" ||
    "$lm_unread_legacy_only_out" != *"TTY1 autologin: unknown (needs root — inspect $lm_case/getty.d live)"* ||
    "$lm_unread_legacy_only_out" != *"Note: cannot read $lm_case/getty.d/override.conf"* ]]; then
    lm_ok=0
    lm_report+=" [unread-override-only-dry rc=$lm_unread_legacy_only_rc out=$lm_unread_legacy_only_out]"
  fi
fi
rm -f "$lm_case/getty.d/override.conf"

# Phase-2 blockers abort before Phase-1 mutations in autologin and password modes
printf 'gnome\n' >"$lm_case/etc/lightxdm/pam-keyring"
mkdir -p "$lm_case/getty.d/lightxdm-autologin.conf"
set +e
lm_blk_auto_out="$(run_lm_sim_cmd --login-mode autologin --non-interactive 2>&1)"
lm_blk_auto_rc=$?
set -e
rmdir "$lm_case/getty.d/lightxdm-autologin.conf"
if [[ $lm_blk_auto_rc -eq 0 || ! -f "$lm_case/etc/lightxdm/pam-keyring" ||
  "$lm_blk_auto_out" != *"is a directory; expected a systemd drop-in file"* ]]; then
  lm_ok=0
  lm_report+=" [block-auto-phase1 rc=$lm_blk_auto_rc out=$lm_blk_auto_out]"
fi

printf "[Service]\nExecStart=\nExecStart=-/usr/bin/agetty --autologin testuser --noclear %%I \$TERM\n" >"$lm_case/getty.d/lightxdm-autologin.conf"
rm -f "$lm_case/etc/lightxdm/pam-keyring"
ln -s "$lm_case/nonexistent-keyring-state" "$lm_case/etc/lightxdm/pam-keyring"
set +e
lm_blk_pw_out="$(run_lm_sim_cmd --login-mode password --non-interactive 2>&1)"
lm_blk_pw_rc=$?
set -e
if [[ $lm_blk_pw_rc -eq 0 || ! -f "$lm_case/getty.d/lightxdm-autologin.conf" ]]; then
  lm_ok=0
  lm_report+=" [block-pw-sym-phase1 rc=$lm_blk_pw_rc out=$lm_blk_pw_out]"
fi
rm -f "$lm_case/getty.d/lightxdm-autologin.conf" "$lm_case/etc/lightxdm/pam-keyring"
# Also verify hidden symlink inside 000 state dir and directory PAM_KEYRING_STATE abort before disabling autologin
if [[ $EUID -ne 0 ]]; then
  printf "[Service]\nExecStart=\nExecStart=-/usr/bin/agetty --autologin testuser --noclear %%I \$TERM\n" >"$lm_case/getty.d/lightxdm-autologin.conf"
  ln -s "$lm_case/nonexistent-keyring-state" "$lm_case/etc/lightxdm/pam-keyring"
  chmod 000 "$lm_case/etc/lightxdm"
  set +e
  lm_blk_hidden_out="$(run_lm_sim_cmd --login-mode password --non-interactive 2>&1)"
  lm_blk_hidden_rc=$?
  set -e
  chmod 755 "$lm_case/etc/lightxdm"
  if [[ $lm_blk_hidden_rc -eq 0 || ! -f "$lm_case/getty.d/lightxdm-autologin.conf" ||
    "$lm_blk_hidden_out" != *"or its directory is a symlink"* ]]; then
    lm_ok=0
    lm_report+=" [block-pw-hidden-sym rc=$lm_blk_hidden_rc out=$lm_blk_hidden_out]"
  fi
  rm -f "$lm_case/getty.d/lightxdm-autologin.conf" "$lm_case/etc/lightxdm/pam-keyring"
fi
printf "[Service]\nExecStart=\nExecStart=-/usr/bin/agetty --autologin testuser --noclear %%I \$TERM\n" >"$lm_case/getty.d/lightxdm-autologin.conf"
mkdir -p "$lm_case/etc/lightxdm/pam-keyring"
set +e
lm_blk_pw_dir_out="$(run_lm_sim_cmd --login-mode password --non-interactive 2>&1)"
lm_blk_pw_dir_rc=$?
set -e
if [[ $lm_blk_pw_dir_rc -eq 0 || ! -f "$lm_case/getty.d/lightxdm-autologin.conf" ||
  "$lm_blk_pw_dir_out" != *"exists and is not a regular file"* ]]; then
  lm_ok=0
  lm_report+=" [block-pw-dir-phase1 rc=$lm_blk_pw_dir_rc out=$lm_blk_pw_dir_out]"
fi
rmdir "$lm_case/etc/lightxdm/pam-keyring"
rm -f "$lm_case/getty.d/lightxdm-autologin.conf"

# Failed sudo tee or sudo sed during --login-mode password propagates non-zero exit without reporting success
cp "$lm_case/etc/pam.d/login.lightxdm.bak" "$lm_case/etc/pam.d/login"
rm -f "$lm_case/etc/lightxdm/pam-keyring"
printf 'de=xfce\nno_packages=1\n' >"$lm_case/home/.local/state/lightxdm/install-choices"
set +e
lm_fail_tee_out="$(LM_SUDO_FAIL_CMD="tee" run_lm_sim_cmd --login-mode password --de xfce --non-interactive 2>&1)"
lm_fail_tee_rc=$?
set -e
if [[ $lm_fail_tee_rc -eq 0 ||
  "$lm_fail_tee_out" == *"Configured pam_gnome_keyring.so"* ||
  "$lm_fail_tee_out" == *"Login mode switched to password login"* ||
  "$lm_fail_tee_out" != *"could not update $lm_case/etc/pam.d/login"* ]]; then
  lm_ok=0
  lm_report+=" [fail-sudo-tee rc=$lm_fail_tee_rc out=$lm_fail_tee_out]"
fi

cat >"$lm_case/etc/pam.d/login" <<'EOF'
#%PAM-1.0
auth       include      system-local-login
session    include      system-local-login
auth       [default=ignore]   pam_kwallet5.so
session    optional   pam_kwallet5.so force_run
EOF
set +e
lm_fail_sed_out="$(LM_SUDO_FAIL_CMD="sed" run_lm_sim_cmd --login-mode password --de xfce --non-interactive 2>&1)"
lm_fail_sed_rc=$?
set -e
if [[ $lm_fail_sed_rc -eq 0 ||
  "$lm_fail_sed_out" == *"Removed '"* ||
  "$lm_fail_sed_out" == *"Login mode switched to password login"* ]]; then
  lm_ok=0
  lm_report+=" [fail-sudo-sed rc=$lm_fail_sed_rc out=$lm_fail_sed_out]"
fi

if [[ $lm_ok -eq 1 ]]; then
  pass "install.sh --login-mode <password|autologin> validation, dry-run, preflight guards, and round-trip switching"
else
  fail "install.sh --login-mode checks:$lm_report"
fi

# A preset user: TTY1 shows a picture and asks only for the password of one account.
preset_user_case() (
  local original="$lm_case" part="$1" lm_case="$TMP_DIR/preset-user-$1" out="" rc=0 item="" args="" cmd="" want="" argv=()
  local dropins="$lm_case/getty.d" state="$lm_case/etc/lightxdm" login="$lm_case/etc/pam.d/login" lm_sudo_log="$lm_case/sudo.log"
  local dropin="$dropins/lightxdm-autologin.conf" picture="$state/tty1.issue" start="$state/tty1-login" json="" files=""
  local cache="$state/tty1-cache"
  local choices="$lm_case/home/.local/state/lightxdm/install-choices"
  # shellcheck disable=SC2016  # systemd expands $TERM.
  local legacy=$'[Service]\nExecStart=\nExecStart=-/usr/bin/agetty --autologin legacy --noclear %I $TERM'
  export MACHINE_OWNER_FILE="$state/owner-uid"
  mkdir -p "$dropins" "$state" "${login%/*}" "${choices%/*}" "$lm_case/home/.config/lightxdm" "$lm_case/systemd_run"
  chmod 755 "$state"
  ln -s "$original/bin" "$lm_case/bin"
  if [[ "$part" == script || "$part" == installer || "$part" == cache-uninstall ]]; then
    cp -a -- "$original/sim" "$lm_case/sim"
  else
    ln -s "$original/sim" "$lm_case/sim"
  fi
  printf '%s\n' "$lm_owner_uid" >"$MACHINE_OWNER_FILE"
  printf '#%%PAM-1.0\nauth include system-local-login\nsession include system-local-login\n' >"$login"
  cp -- "$login" "$login.lightxdm.bak"
  printf 'de=xfce\nno_packages=1\n' >"$choices"
  : >"$lm_sudo_log"
  getty() {
    rc=0
    out="$(env -u SUDO_USER SUDO_UID="$lm_owner_uid" PATH="$lm_case/bin:$PATH" OVERRIDE_DIR="$dropins" LOGIN_FILE="$login" \
      SYSTEMD_RUN_DIR="${LM_RUN_DIR:-$lm_case/systemd_run}" bash "$lm_case/sim/enable-autologin.sh" "$@" 2>&"${getty_err:-1}")" || rc=$?
  }
  uninstall_fixture() {
    local uninstall_script="$1"
    shift
    rc=0
    out="$(env -u SUDO_USER HOME="$lm_case/home" USER=testuser PATH="$lm_case/bin:$PATH" OVERRIDE_DIR="$dropins" LOGIN_FILE="$login" \
      PAM_KEYRING_STATE="$state/pam-keyring" PAM_LOGIN_BASE_STATE="$state/pam-login-base" \
      GNOME_SESSION_TYPE_DEST="$state/gnome-session-type.conf" DM_STATE_FILE="$state/disabled-display-managers" \
      POLKIT_RULE="$lm_case/etc/polkit-1/rules.d/49-nopasswd.rules" bash "$uninstall_script" "$@" 2>&1)" || rc=$?
  }
  uninstall_preview() {
    uninstall_fixture "$REPO_ROOT/uninstall.sh" --dry-run "$@"
  }
  broken() {
    printf '%s: rc=%s out=%s sudo=%s\n' "$1" "$rc" "$out" "$(<"$lm_sudo_log")"
    tail -n +1 -- "$dropins"/*.conf 2>&1 || true
    ls -la -- "$state"
    exit 1
  }
  # The drop-in names the start script, which is the one of the repository with picture $1.
  is_preset() {
    # shellcheck disable=SC2016  # systemd expands $TERM.
    local expected=$'[Service]\nExecStart=\nExecStart=-/usr/bin/agetty --skip-login --login-program '"$start"$' -o \'-- testuser\' --noclear --issue-file '"$picture"' %I $TERM'
    [[ "$(<"$dropin")" == "$expected" && "$(stat -c %a -- "$start")" == 755 && "$(grep -c "^picture=${1:-arch}\$" "$start")" -eq 1 ]] &&
      diff <(grep -v '^picture=' "$REPO_ROOT/lib/tty1-login.sh") <(grep -v '^picture=' "$start")
  }
  # The picture that v1.4.0 wrote for testuser.
  old_picture() {
    sed 's/ACCOUNT/testuser/' >"$picture" <<'EOF'

              \e{bold}.---.\e{reset}
             \e{bold}/ o o \\\e{reset}
             \e{bold}\\\e{reset}  \e{yellow}v\e{reset}  \e{bold}/\e{reset}
            \e{bold}/ '---' \\\e{reset}          \e{bold}lightXDM\e{reset}
           \e{bold}/ |     | \\\e{reset}         ACCOUNT on \n
          \e{bold}(  |     |  )\e{reset}        other accounts: Ctrl+Alt+F2
           \e{bold}\\_|     |_/\e{reset}
            \e{yellow}(_)\e{reset}\e{bold}---\e{reset}\e{yellow}(_)\e{reset}

EOF
  }

  if [[ "$part" == screen || "$part" == screen-cache ]]; then
    # The framebuffer and cache belong to the test. Allow more time on a busy test host.
    sed "s|^exec /usr/bin/login |exec printf '<%s>' |; s|sys=/sys/class fb=/dev/fb0 |sys='$lm_case/sys' fb='$lm_case/fb0' |; s|cache=/var/cache/lightxdm |cache='$lm_case/cache' |; s/ timeout 3 / timeout \"\${fb_limit:-20}\" /" \
      "$REPO_ROOT/lib/tty1-login.sh" >"$lm_case/arch"
    [[ "$(grep -cF -e "$lm_case/sys" -e fb_limit "$lm_case/arch")" -eq 2 ]] || broken "stand-ins"
    sed 's/^picture=arch$/picture=tux/' "$lm_case/arch" >"$lm_case/tux"
    chmod 755 -- "$lm_case/tux" "$lm_case/arch"
  fi

  case "$part" in
    script)
      printf '%s\n' "$legacy" >"$dropins/override.conf"
      getty --preset-user testuser
      [[ $rc -eq 0 && "$out" == *"TTY1 asks only for the password of testuser."* && ! -e "$dropins/override.conf" &&
        "$(stat -c %a -- "$dropin")" == 644 && ! -e "$picture" ]] || broken "switch on"
      is_preset || broken "files of the switch on"
      getty --status
      [[ $rc -eq 0 && "$out" == "disabled"$'\n'"preset user testuser ($dropin)" ]] || broken status
      json="$(env PATH="$lm_case/bin:$PATH" OVERRIDE_DIR="$dropins" LOGIN_FILE="$login" bash "$REPO_ROOT/enable-autologin.sh" --status --json)"
      [[ "$json" == *$'\n  "state": "disabled",\n'* && "$json" == *$'\n  "preset_user": "testuser",\n'* ]] || broken "status JSON $json"
      # shellcheck disable=SC2016  # systemd expands $TERM.
      printf '[Service]\nExecStart=\nExecStart=-/usr/bin/agetty --noclear %%I $TERM\n' >"$dropins/zz-later.conf"
      getty --status
      [[ "$out" == *"Warning: $dropins/zz-later.conf overrides the preset user with a later ExecStart= setting."* ]] || broken "status with a later drop-in"
      rm -- "$dropins/zz-later.conf"
      chmod 644 -- "$start"
      getty --status
      [[ "$out" == *$'\n'"Warning: $start is missing, broken or cannot be executed, so TTY1 cannot ask for a password; switch the preset user on again with: bash $lm_case/sim/enable-autologin.sh --preset-user testuser" ]] ||
        broken "status without an executable start script"
      # A drop-in of v1.4.0 needs no start script.
      cp -- "$dropin" "$lm_case/dropin"
      sed -i "s| --login-program $start||" "$dropin"
      getty --status
      [[ "$out" == "disabled"$'\n'"preset user testuser ($dropin)" ]] || broken "status with the drop-in of v1.4.0"
      mv -- "$lm_case/dropin" "$dropin"
      # The command that the warning names writes the start script again.
      getty --preset-user testuser
      { [[ $rc -eq 0 ]] && is_preset; } || broken "switch on again without an executable start script"
      # A new switch drops the picture of v1.4.0 and keeps one of the user's own.
      old_picture
      sed -i '2i# Older TTY1 start script' "$start"
      local old_sum
      old_sum="$(sed 's/^picture=arch$/picture=tux/' "$start" | sha256sum)"
      printf '%s  lib/tty1-login.sh\n' "${old_sum%% *}" >>"$lm_case/sim/dotfiles/template-history.sha256"
      getty --preset-user testuser --picture arch
      { [[ $rc -eq 0 && ! -e "$picture" && ! -e "$start.lightxdm-edited" ]] && is_preset arch; } ||
        broken "switch on over the shipped script and picture of an older version"
      printf 'mine\n' >"$picture"
      sed -i 's/other accounts:/switch accounts:/' "$start"
      cp -p -- "$start" "$lm_case/edited"
      printf 'draft\n' >"$start.lightxdm-edited.new"
      getty --preset-user testuser --picture tux
      { [[ "$out" == *"TTY1 keeps showing your own picture $picture. "* && "$(<"$picture")" == mine ]] && is_preset tux; } || broken "switch on again"
      { [[ "$out" == *"Saving edited $start to $start.lightxdm-edited"* ]] &&
        cmp -s -- "$lm_case/edited" "$start.lightxdm-edited"; } || broken "switch did not save the edited TTY1 script"
      [[ "$(compgen -G "$start.lightxdm-edited.*")" == "$start.lightxdm-edited.new" &&
        "$(<"$start.lightxdm-edited.new")" == draft ]] || broken "switch lost the TTY1 draft or left a temporary copy"
      chmod 644 -- "$start"
      getty --status
      [[ "$out" == *" --preset-user testuser --picture tux" ]] || broken "status does not name the chosen picture"
      cp -p -- "$lm_case/edited" "$start"
      getty --preset-user testuser --picture tux
      { [[ $rc -eq 0 && "$out" == *"Saving edited $start to $start.lightxdm-edited"* &&
        ! -e "$start.lightxdm-edited.~1~" ]] && is_preset tux && cmp -s -- "$lm_case/edited" "$start.lightxdm-edited"; } ||
        broken "retry saved the same TTY1 script twice"
      printf '# Another edit\n' >>"$start"
      cp -- "$start" "$lm_case/edited-again"
      getty --preset-user testuser
      { [[ $rc -eq 0 ]] && is_preset arch && cmp -s -- "$lm_case/edited-again" "$start.lightxdm-edited" &&
        cmp -s -- "$lm_case/edited" "$start.lightxdm-edited.~1~"; } || broken "switch did not keep both TTY1 edits"
      getty --picture tux --preset-user testuser
      { [[ $rc -eq 0 ]] && is_preset tux; } || broken "--picture before --preset-user"
      mkdir -- "$cache"
      touch -- "$cache/frame"
      getty testuser
      [[ $rc -eq 0 && "$out" == *"Autologin enabled for user testuser on tty1."* && "$out" == *"Removing the TTY1 picture $picture..."* && ! -e "$picture" && ! -e "$start" &&
        ! -e "$cache" && "$(<"$dropin")" == *"--autologin testuser "* ]] || broken "switch to autologin"
      getty --preset-user testuser
      is_preset || broken "switch from autologin"
      printf 'mine\n' >"$picture"
      printf '[Service]\nExecStart=\nExecStart=-/usr/bin/agetty --login-program %s.old tty1\n' "$start" >"$dropins/10-other.conf"
      mkdir -- "$cache"
      touch -- "$cache/frame"
      getty --disable
      [[ $rc -eq 0 && "$out" == "Removing the preset user testuser from the TTY1 login..."$'\n'"Removing the TTY1 picture $picture..."$'\n'"TTY1 asks for the user name again."* &&
        ! -e "$dropin" && ! -e "$picture" && ! -e "$start" && ! -e "$cache" ]] || broken "switch off"
      printf 'mine\n' >"$picture"
      getty --disable
      [[ $rc -eq 0 && "$out" == *"Removing the TTY1 picture $picture..."* && ! -e "$picture" ]] || broken "switch off with nothing but a picture"
      ;;
    dropin-picture|dropin-password)
      argv=(--preset-user testuser --picture tux)
      [[ "$part" != dropin-password ]] || argv=(--disable --require-password)
      for item in autologin old current edited own-picture; do
        getty --preset-user testuser
        is_preset arch || broken "prepare the $item drop-in"
        case "$item" in
          autologin) printf '%s\n' "$legacy" >"$dropin" ;;
          old) sed -i "s| --login-program $start||" "$dropin" ;;
          edited) printf 'Type=simple\n' >>"$dropin" ;;
          own-picture) sed -i "s|--issue-file $picture |--issue-file $lm_case/own.issue |" "$dropin" ;;
        esac
        cp -- "$dropin" "$lm_case/edited"
        getty "${argv[@]}"
        [[ $rc -eq 0 ]] || broken "switch with the $item drop-in"
        if [[ "$part" == dropin-picture ]]; then
          is_preset tux || broken "picture after the switch"
        else
          [[ ! -e "$dropin" ]] || broken "drop-in left after the switch"
        fi
        if [[ "$item" == edited || "$item" == own-picture ]]; then
          { [[ "$out" == *"Saving edited $dropin to $dropin.lightxdm-edited"* ]] &&
            cmp -s -- "$lm_case/edited" "$dropin.lightxdm-edited"; } || broken "$item drop-in was not saved"
        else
          [[ ! -e "$dropin.lightxdm-edited" && "$out" != *"Saving edited $dropin"* ]] || broken "saved the $item drop-in"
        fi
      done
      ;;
    keep-disable|keep-template|keep-password|keep-autologin|keep-preview|keep-uninstall|missing-uninstall)
      getty --preset-user testuser
      { [[ $rc -eq 0 ]] && is_preset; } || broken "switch on"
      printf 'mine\n' >"$picture"
      mkdir -- "$cache"
      touch -- "$cache/frame"
      local custom="$dropins/override.conf"
      if [[ "$part" == keep-template ]]; then
        custom="${dropins%/*}/getty@.service.d/30-local.conf"
        mkdir -- "${custom%/*}"
      fi
      # The command goes on in the next line, as systemd allows, before the path and right after it.
      sed "s/-- testuser/-- otheruser/; s| --login-program $start | \\\\\n  --login-program $start\\\\\n  |" "$dropin" >"$custom"
      want="because $custom still uses $start"
      case "$part" in
        keep-disable | keep-template) getty --disable ;;
        keep-password)
          LM_GETTY_EXEC="/usr/bin/agetty --skip-login --login-program $start -o -- otheruser --noclear tty1 linux" \
            LM_GETTY_DROPINS="$custom" getty --disable --require-password
          [[ "$out" == *"asks only for the password of otheruser."* ]] || broken "loaded preset user"
          ;;
        keep-autologin) LM_GETTY_EXEC="/usr/bin/agetty --autologin testuser tty1" getty testuser ;;
        keep-preview)
          for args in "--login-mode password" "--login-mode autologin" "--de xfce --no-packages --no-keyring --autologin"; do
            read -r -a argv <<<"$args"
            rc=0
            out="$(run_lm_cmd "${argv[@]}" --dry-run 2>&1)" || rc=$?
            [[ $rc -eq 0 && "$out" == *"keep $start $want"* && "$out" == *"keep $picture $want"* &&
              "$out" == *"keep $cache $want"* && "$out" != *"ask for the user name again"* &&
              "$out" != *"TTY1 picture: remove"* ]] || broken "$args"
          done
          ;;
        keep-uninstall)
          for item in "" --json; do
            uninstall_preview ${item:+"$item"}
            [[ $rc -eq 0 && "$out" == *"Would remove the TTY1 preset-user drop-in $dropin."* &&
              "$out" == *"Would keep the TTY1 picture $start $want"* &&
              "$out" == *"Would keep the TTY1 picture $picture $want"* &&
              "$out" == *"Would keep the TTY1 picture $cache $want"* &&
              "$out" != *"ask for the user name again"* && "$out" != *"Would remove the TTY1 picture"* ]] ||
              broken "uninstall preview $item"
          done
          json="$(tr -d ' \n' <<<"$out")"
          [[ "$json" == *'"remove_files":["'"$dropin"'","'"$dropins/10-lightxdm-prompt.conf"'"]'* &&
            "$json" == *'"keep_files":["'"$start"'","'"$picture"'","'"$cache"'","'"$custom"'"]'* ]] || broken "kept files in the JSON preview"
          ;;
        missing-uninstall)
          rm -- "$start"
          for item in "" --json; do
            uninstall_preview ${item:+"$item"}
            [[ $rc -eq 0 && "$out" == *"$dropin"* && "$out" != *"switch the preset user on again"* ]] ||
              broken "uninstall preview without the start script $item"
          done
          ;;
      esac
      case "$part" in
        keep-disable|keep-template|keep-password|keep-autologin)
          [[ $rc -eq 0 && "$out" == *"$want"* && "$out" != *"asks for the user name again"* &&
            -x "$start" && -f "$picture" && -f "$custom" && -f "$cache/frame" ]] || broken "retained TTY1 files"
          if [[ "$part" == keep-autologin ]]; then
            [[ "$(<"$dropin")" == *"--autologin testuser "* ]] || broken "managed autologin"
          else
            [[ ! -e "$dropin" ]] || broken "managed drop-in still present"
          fi
          ;;
      esac
      ;;
    failure)
      # shellcheck disable=SC2317,SC2329  # called by the preset-user script
      cp() {
        command cp "$@" || return 1
        [[ "${!#}" == *.lightxdm-edited* ]] || return 0
        truncate -s "$(( $(stat -c %s -- "${!#}") / 2 ))" -- "${!#}"
        return 1
      }
      for item in none edited; do
        if [[ "$item" == edited ]]; then
          getty --preset-user testuser --picture tux
          sed -i 's/other accounts:/switch accounts:/' "$start"
          old_picture
          printf '%s\n' "$legacy" >"$dropins/override.conf"
        fi
        cp -a -- "$dropins" "$lm_case/getty.$item"
        cp -a -- "$state" "$lm_case/state.$item"
        for cmd in command reload rename; do
          case "$cmd" in
            command)
              # shellcheck disable=SC2317,SC2329  # called by the preset-user script
              ln() { [[ "$1" != -fPT || "$3" != */tty1-login ]] && command ln "$@"; }
              export -f ln
              LM_GETTY_EXEC='/usr/bin/agetty --noreset --noclear - linux' getty --preset-user testuser
              unset -f ln
              ;;
            reload) LM_GETTY_RELOAD_RC=1 getty --preset-user testuser ;;
            rename)
              [[ "$item" == edited ]] || continue
              # shellcheck disable=SC2317,SC2329  # called by the preset-user script
              mv() { [[ "${!#}" != "$OVERRIDE_DIR/lightxdm-autologin.conf" ]] && command mv "$@"; }
              export -f mv
              getty --preset-user testuser --picture arch
              unset -f mv
              ;;
          esac
          [[ $rc -eq 1 && "$out" != *"TTY1 asks only for the password"* ]] || broken "$cmd failure ($item)"
          [[ "$cmd" != command || ( "$out" == *"does not ask only for the password of testuser."* &&
            "$out" == *$'\n'"The switch to a preset user did not complete; everything it had changed is back as it was." ) ]] || broken "text of a $cmd failure ($item)"
          diff -r --no-dereference -- "$lm_case/getty.$item" "$dropins" || broken "drop-ins after a $cmd failure ($item)"
          diff -r --no-dereference -x lock -x 'tty1-login.lightxdm-edited*' -- "$lm_case/state.$item" "$state" ||
            broken "start script and picture after a $cmd failure ($item)"
          [[ "$item" != edited ]] || { [[ "$(stat -c %a -- "$start")" == 755 ]] && cmp -s -- "$start" "$start.lightxdm-edited"; } ||
            broken "start script after a $cmd failure"
        done
      done
      printf '# Another edit\n' >>"$start"
      cp -- "$start" "$lm_case/edited-again"
      printf 'draft\n' >"$start.lightxdm-edited.new"
      export -f cp
      getty --preset-user testuser
      { [[ $rc -eq 1 && "$(compgen -G "$start.lightxdm-edited.*")" == "$start.lightxdm-edited.new" &&
        "$(<"$start.lightxdm-edited.new")" == draft ]] && cmp -s -- "$start" "$lm_case/edited-again" &&
        cmp -s -- "$lm_case/state.edited/tty1-login" "$start.lightxdm-edited"; } ||
        broken "partial TTY1 copy or lost draft or edit after a failed save"
      cp -- "$REPO_ROOT/lib/tty1-login.sh" "$start"
      printf 'Type=simple\n' >>"$dropin"
      cp -a -- "$dropins" "$lm_case/before-save"
      cp -a -- "$state" "$lm_case/before-state"
      for args in "--preset-user testuser" "--disable"; do
        read -r -a argv <<<"$args"
        getty "${argv[@]}"
        { [[ $rc -eq 1 && "$out" == *"Saving edited $dropin "* ]] &&
          diff -r -- "$lm_case/before-save" "$dropins" && diff -r -- "$lm_case/before-state" "$state"; } ||
          broken "files changed after the drop-in save failed ($args)"
      done
      unset -f cp
      ;;
    command)
      : >"$start"
      chmod 755 -- "$start"
      # "<status>|<arguments of verify_tty1_login>|<loaded command>|<text>"
      # shellcheck disable=SC2016  # systemd's argv contains a literal \u, $TERM and ${TERM}.
      for item in \
        '0|--preset testuser|/usr/bin/agetty --skip-login -o -- testuser --noclear --issue-file /etc/lightxdm/tty1.issue tty1 $TERM|' \
        '0|--preset testuser|agetty -o -p -- testuser --noreset --noclear --skip-login - ${TERM}|' \
        "0|--preset testuser|/usr/bin/agetty --skip-login --login-program $start -o -- testuser --noclear --issue-file $picture tty1 \$TERM|" \
        "0||/usr/bin/agetty --skip-login --login-program $start -o -- otheruser --noclear tty1 \$TERM|Note: getty@tty1.service asks only for the password of otheruser." \
        "1|--preset testuser|/usr/bin/agetty --skip-login --login-program $start.old -o -- testuser --noclear tty1 \$TERM|does not ask only for the password of testuser." \
        "1|--preset testuser|/usr/bin/agetty --skip-login --login-program $start --login-program /bin/sh -o -- testuser tty1 \$TERM|does not ask only for the password of testuser." \
        "1|--preset testuser|/usr/bin/agetty --skip-login --login-program $start -o -f -- testuser --noclear tty1 \$TERM|does not ask only for the password of testuser." \
        "1|--preset testuser|/usr/bin/agetty --skip-login --issue-file x--login-program $start --login-program=/bin/sh -o -- testuser tty1 \$TERM|does not ask only for the password of testuser." \
        "1||/usr/bin/agetty --skip-login --issue-file x--login-program $start --autologin=root --issue-file y -o -- testuser tty1 \$TERM|still enables autologin" \
        "1||/usr/bin/agetty --skip-login -o -- testuser--login-program $start --login-program=/bin/sh tty1 \$TERM|Cannot verify TTY1 password login" \
        "1||/usr/bin/agetty --login-program $start --noclear tty1 \$TERM|Cannot verify TTY1 password login" \
        '1|--preset testuser|/usr/bin/agetty --skip-login -o -- otheruser --noclear tty1 $TERM|asks for the password of otheruser instead of testuser.' \
        '1|--preset testuser|/usr/bin/agetty -o -- testuser --noclear tty1 $TERM|does not ask only for the password of testuser.' \
        '1|--preset testuser|/usr/bin/agetty --skip-login -o -f -- testuser --noclear tty1 $TERM|does not ask only for the password of testuser.' \
        '1|--preset testuser|/usr/bin/agetty --skip-login -o -f testuser --noclear tty1 $TERM|does not ask only for the password of testuser.' \
        '1|--preset testuser|/usr/bin/agetty -o -- testuser --issue-file /x--skip-login tty1 $TERM|does not ask only for the password of testuser.' \
        '1|--preset testuser|/usr/bin/agetty --issue-file /x--skip-login -nl/bin/sh -o -- testuser tty1 $TERM|does not ask only for the password of testuser.' \
        '1|--preset testuser|/usr/bin/agetty -o -- testuser --issue-file /x--skip-login --login-options=-f tty1 $TERM|does not ask only for the password of testuser.' \
        '1|--preset testuser|/usr/bin/agetty -o -- --skip-login testuser --noclear tty1 $TERM|does not ask only for the password of testuser.' \
        '1|--preset testuser|/usr/bin/agetty --skip-login -o -- testuser --issue-file $MORE tty1 $TERM|does not ask only for the password of testuser.' \
        '1|--preset testuser|/usr/bin/agetty --skip-login -o -- testuser --issue-file=/x$MORE tty1 $TERM|does not ask only for the password of testuser.' \
        '1||/usr/bin/agetty --skip-login -o -- $MORE --noclear tty1 $TERM|Cannot verify TTY1 password login' \
        '1||/usr/bin/agetty --skip-login -o -- testuser$MORE --noclear tty1 $TERM|Cannot verify TTY1 password login' \
        '1|--preset testuser|/usr/bin/agetty --skip-login --autologin testuser -o -- testuser tty1 $TERM|does not ask only for the password of testuser.' \
        '1|--preset testuser|/usr/bin/agetty --skip-login --login-program /bin/true -o -- testuser tty1 $TERM|does not ask only for the password of testuser.' \
        '1|--preset testuser|/usr/bin/agetty --skip-login -o -- \u --noclear tty1 $TERM|does not ask only for the password of testuser.' \
        '1|--preset testuser|/usr/bin/agetty --noreset --noclear - linux|does not ask only for the password of testuser.' \
        '0||/usr/bin/agetty --skip-login -o -- otheruser --noclear tty1 $TERM|Note: getty@tty1.service asks only for the password of otheruser.' \
        '1||/usr/bin/agetty --skip-login -o -f -- testuser --noclear tty1 $TERM|Cannot verify TTY1 password login' \
        '1||/usr/bin/agetty --issue-file /x--skip-login -nl/bin/sh -o -- testuser tty1 $TERM|Cannot verify TTY1 password login' \
        '1|testuser|/usr/bin/agetty --skip-login -o -- testuser --noclear tty1 $TERM|still requests a password instead of autologin for testuser.'; do
        IFS='|' read -r rc args cmd want <<<"$item"
        read -r -a argv <<<"$args"
        want="$rc $want"
        rc=0
        # shellcheck disable=SC2016  # Expanded in the child shell.
        out="$(LM_GETTY_EXEC="$cmd" SYSTEMD_RUN_DIR="$lm_case/systemd_run" PATH="$lm_case/bin:$PATH" bash -c 'source "$1"; shift; verify_tty1_login "$@"' _ "$REPO_ROOT/enable-autologin.sh" "${argv[@]}" 2>&1)" || rc=$?
        [[ "$rc" == "${want%% *}" && ( "$out" == *"${want#* }"* && -n "${want#* }" || "$out$want" == "0 " ) ]] || broken "$item"
      done
      for item in file executable link; do
        rm -f -- "$start"
        case "$item" in
          executable) : >"$start" ;;
          link) ln -s /bin/true "$start" ;;
        esac
        rc=0
        # shellcheck disable=SC2016  # Expanded in the child shell.
        out="$(LM_GETTY_EXEC="/usr/bin/agetty --skip-login --login-program $start -o -- testuser tty1 linux" SYSTEMD_RUN_DIR="$lm_case/systemd_run" PATH="$lm_case/bin:$PATH" bash -c 'source "$1"; verify_tty1_login --preset testuser' _ "$REPO_ROOT/enable-autologin.sh" 2>&1)" || rc=$?
        [[ $rc -eq 1 ]] || broken "start script: $item"
      done
      ;;
    order)
      # TTY1 can start the script at any time: it is complete before the drop-in names it, and stays until systemd has
      # forgotten the command.
      mkdir "$lm_case/order"
      for cmd in mv sed chmod systemctl; do
        printf '%s\n' '#!/bin/bash' "name=$cmd" "start=$start dropin=$dropin" "next=$(PATH="$lm_case/bin:$PATH" command -v "$cmd")" >"$lm_case/order/$cmd"
        cat >>"$lm_case/order/$cmd" <<'EOF'
named="$(grep -c "login-program $start " "$dropin" 2>/dev/null)"
if [[ "$name $1" == "systemctl daemon-reload" ]]; then
  [[ ! -e "${start%/*}/loaded" || ( -x "$start" && -s "$start" ) ]] || echo "reload without the script" >>"${start%/*}/order.log"
elif [[ "$named" == 1 || -e "${start%/*}/loaded" ]]; then
  [[ -x "$start" && "$(tail -n 1 "$start")" == "exec /usr/bin/login"* ]] || echo "$name while the script is not ready" >>"${start%/*}/order.log"
fi
if [[ "$name $1" == "systemctl daemon-reload" ]]; then
  # 1: every reload fails, 2: only the one of the rollback
  [[ "${FAIL_RELOAD:-0}" == 0 || "$FAIL_RELOAD$named" == 21 ]] || exit 1
  if [[ "$named" == 1 ]]; then : >"${start%/*}/loaded"; else rm -f -- "${start%/*}/loaded"; fi
  [[ "${STOP_RELOAD:-0}$named" != 11 ]] || kill -TERM "$PPID"
fi
exec "$next" "$@"
EOF
        chmod 755 "$lm_case/order/$cmd"
      done
      rm -- "$lm_case/bin"
      cp -a -- "$original/bin" "$lm_case/bin"
      for cmd in mv sed chmod systemctl; do
        sed -i "s|^next=$lm_case/bin/|next=$original/bin/|" "$lm_case/order/$cmd"
        rm -f -- "$lm_case/bin/$cmd"
        cp -- "$lm_case/order/$cmd" "$lm_case/bin/$cmd"
      done
      LM_GETTY_EXEC='/usr/bin/agetty --noclear tty1 linux' getty --preset-user testuser
      [[ $rc -eq 1 && ! -e "$start" && ! -e "$dropin" ]] || broken "failed check"
      FAIL_RELOAD=2 LM_GETTY_EXEC='/usr/bin/agetty --noclear tty1 linux' getty --preset-user testuser
      [[ $rc -eq 1 && -x "$start" && ! -e "$dropin" && "$out" == *"failed to reload the previous getty configuration."* ]] || broken "failed check and rollback"
      rm -f -- "$start" "$state/loaded"
      STOP_RELOAD=1 FAIL_RELOAD=2 getty --preset-user testuser
      [[ $rc -eq 1 && -x "$start" && ! -e "$dropin" ]] || broken "stopped during the reload"
      getty --preset-user testuser
      { [[ $rc -eq 0 ]] && is_preset; } || broken "switch on"
      getty --preset-user testuser --picture arch
      { [[ $rc -eq 0 ]] && is_preset arch; } || broken "other picture"
      LM_GETTY_EXEC='/usr/bin/agetty --noclear tty1 linux' getty testuser
      { [[ $rc -eq 1 ]] && is_preset arch; } || broken "autologin with a failed check"
      FAIL_RELOAD=1 getty testuser
      { [[ $rc -eq 1 ]] && is_preset arch; } || broken "autologin with a failed reload"
      printf 'mine\n' >"$picture"
      FAIL_RELOAD=1 getty --disable --require-password
      [[ $rc -eq 1 && -x "$start" && -f "$picture" ]] || broken "switch off with a failed reload"
      LM_GETTY_EXEC="/usr/bin/agetty --login-program $start --noclear tty1 linux" getty --disable --require-password
      [[ $rc -eq 1 && -x "$start" && -f "$picture" && "$out" == *"Cannot verify TTY1 password login"* ]] ||
        broken "switch off with a failed check"
      getty --disable --require-password
      [[ $rc -eq 0 && ! -e "$start" && ! -e "$picture" ]] || broken "switch off"
      [[ ! -e "$state/order.log" ]] || broken "$(<"$state/order.log")"
      [[ -z "$(find "$state" -name 'tty1-login.*')" ]] || broken "staged script left behind"
      ;;
    refusals)
      getty --preset-user testuser
      files="$(cat -- "$dropin" "$start")"
      local getty_cmd getty_err
      printf -v getty_cmd 'bash %q' "$lm_case/sim/enable-autologin.sh"
      # "<arguments>|<text>"
      for item in "--preset-user|. See $getty_cmd --help" "--preset-user testuser more|. See $getty_cmd --help" "--preset-user testuser --picture|. See $getty_cmd --help" "--preset-user testuser --picture bsd|. See $getty_cmd --help" "testuser --picture arch|. See $getty_cmd --help" "testuser --preset-user|. See $getty_cmd --help" "--preset-user --disable|. See $getty_cmd --help" \
        "--disable --preset-user|. See $getty_cmd --help" "--preset-user bad%name|Invalid username: 'bad%name'." "--preset-user nobodyhere|User 'nobodyhere' does not exist." \
        "--preset-user nologinuser|User 'nologinuser' has non-interactive shell" "--preset-user rootuser|Refusing to set a preset user for root (UID 0)." \
        "--preset-user otheruser|Shared login changes require the owner."; do
        IFS='|' read -r args want <<<"$item"
        read -r -a argv <<<"$args"
        getty "${argv[@]}"
        [[ $rc -eq 1 && "$out" == *"$want"* && "$(cat -- "$dropin" "$start")" == "$files" ]] || broken "$args"
        getty_err=9 getty "${argv[@]}" 9>/dev/null
        [[ -z "$out" ]] || broken "$args: on standard output: $out"
      done
      ;;
    installer)
      installer() {
        rc=0
        : >"$lm_sudo_log"
        out="$(run_lm_sim_cmd "$@" 2>&1)" || rc=$?
      }
      printf '%s\n' "$legacy" >"$dropins/override.conf"
      printf '[Service]\nExecStart=\nExecStart=-/usr/bin/agetty tty1\n' >"$dropins/zz-later.conf"
      installer --login-mode preset-user --dry-run
      [[ $rc -eq 0 && ! -s "$lm_sudo_log" && "$out" == *"Login mode: preset-user (de=xfce, keyring=gnome; dry run"* &&
        "$out" == *"TTY1 login: ask only for the password of testuser, picture arch ($dropin)"* && "$out" == *"PAM keyring: $login"* &&
        "$out" == *"Would remove legacy autologin override: $dropins/override.conf"* &&
        "$out" == *"Warning: $dropins/zz-later.conf overrides the preset user with a later ExecStart= setting."* &&
        "$out" != *"TTY1 picture"* && "$out" != *"TTY1 start script:"* && ! -e "$dropin" && ! -e "$start" ]] || broken "preview"
      rm -- "$dropins"/*.conf
      installer --login-mode preset-user --non-interactive
      [[ $rc -eq 0 && "$out" == *"Login mode switched to password login with the preset user testuser with gnome keyring unlock for xfce "* &&
        "$(<"$login")" == *"$PAM_GNOME_KEYRING_AUTH"* && "$(<"$choices")" == *no_keyring=0* ]] || broken "live switch"
      is_preset || broken "files of the live switch"
      installer --status
      [[ $rc -eq 0 && "$out" == *$'\n'"Reproduce with: bash install.sh --de xfce --no-packages --password-login --picture arch"$'\n'* &&
        "$out" == *"TTY1 autologin: disabled"$'\n'"  preset user testuser ($dropin)" ]] || broken "--status"
      installer --status --json
      grep -Fxq '    "preset_user": "testuser",' <<<"$out" || broken "--status --json"
      cp -- "$REPO_ROOT"/dotfiles/{.xinitrc-xfce,.bash_profile,.gpg-agent-gnome,lightxdm-gpg-agent-tty.desktop} \
        "$lm_case/sim/dotfiles/"
      cp -- "$REPO_ROOT/dotfiles/.xinitrc-xfce" "$lm_case/home/.xinitrc"
      cp -- "$REPO_ROOT"/dotfiles/{.bash_profile,.gpg-agent-gnome} "$lm_case/home/"
      mkdir -p -- "$lm_case/home/.config/autostart"
      cp -- "$REPO_ROOT/dotfiles/lightxdm-gpg-agent-tty.desktop" "$lm_case/home/.config/autostart/"
      sed -i 's/other accounts:/switch accounts:/; s|^exec /usr/bin/login "$@"$|exec /usr/bin/login -p "$@" # keep LANG|' "$start"
      installer --doctor
      [[ $rc -eq 0 && "$out" == *"disabled (TTY1 asks only for the password of testuser)"* ]] ||
        broken "--doctor with a working edited TTY1 script"
      cp -p -- "$start" "$lm_case/edited"
      for item in syntax-error missing-login; do
        case "$item" in
          syntax-error) sed '2i)' "$lm_case/edited" >"$start" ;;
          missing-login) sed '$d' "$lm_case/edited" >"$start" ;;
        esac
        installer --status
        [[ "$out" == *"TTY1 cannot ask for a password"* ]] || files+=" [--status missed $item]"
        installer --doctor
        [[ $rc -eq 1 && "$out" == *"Autologin: FAIL "*"TTY1 cannot ask for a password"* ]] ||
          files+=" [--doctor missed $item]"
      done
      [[ -z "$files" ]] || broken "broken TTY1 scripts:$files"
      rm -- "$start"
      installer --doctor
      grep -q "^Autologin: FAIL .*$start is missing, broken or cannot be executed" <<<"$out" ||
        broken "--doctor without the start script"
      installer --login-mode password --dry-run
      [[ $rc -eq 0 && "$out" == *"(remove $dropin, $dropins/10-lightxdm-prompt.conf)"* && "$out" != *"switch the preset user on again"* ]] ||
        broken "password preview without the start script"
      cp -p -- "$lm_case/edited" "$start"
      # Every switch says before it what happens to an edited picture.
      printf 'mine\n' >"$picture"
      mkdir -- "$cache"
      touch -- "$cache/frame"
      for item in "password|remove $picture" "preset-user|keep $picture if you edited it" "autologin|remove $picture"; do
        installer --login-mode "${item%%|*}" --dry-run
        [[ "$out" == *"(saved as $dropin.lightxdm-edited if you edited it)"* ]] || broken "drop-in preview for ${item%%|*}"
        [[ $rc -eq 0 && "$out"$'\n' == *$'\n'"TTY1 picture: ${item#*|}"$'\n'* ]] || broken "picture in the preview of ${item%%|*}"
        if [[ "${item%%|*}" != preset-user ]]; then
          [[ "$out" == *"TTY1 picture: remove $cache"* && -f "$cache/frame" ]] || broken "cache in the preview of ${item%%|*}"
        fi
      done
      # Both ways back remove the drop-in, so a later one no longer matters.
      printf '[Service]\nExecStart=\nExecStart=-/usr/bin/agetty tty1\n' >"$dropins/zz-later.conf"
      installer --login-mode password --dry-run
      [[ $rc -eq 0 && "$out" == *"TTY1 login: ask for the user name again, not only for the password of testuser (remove $dropin, $dropins/10-lightxdm-prompt.conf)"* &&
        "$out" != *"TTY1 autologin"* && "$out" != *"later ExecStart="* ]] || broken "preview of the way back"
      for item in "" --json; do
        uninstall_preview ${item:+"$item"}
        [[ $rc -eq 0 && "$out" == *"Would make TTY1 ask for the user name again (remove $dropin)."* &&
          "$out" == *"Would remove TTY1 prompt drop-in: $dropins/10-lightxdm-prompt.conf."* &&
          "$out" == *"Would first save $dropin as $dropin.lightxdm-edited if you edited it."* &&
          "$out" == *"Would remove the TTY1 picture $picture."* && "$out" == *"Would remove the TTY1 picture $cache."* &&
          -f "$cache/frame" && "$out" != *"later ExecStart="* ]] ||
          broken "uninstall preview $item"
      done
      [[ "$(tr -d ' \n' <<<"$out")" == *'"remove_files":["'"$dropin"'","'"$dropins/10-lightxdm-prompt.conf"'","'"$start"'","'"$picture"'","'"$cache"'"]'* ]] || broken "removed files in the JSON preview"
      rm -- "$dropins/zz-later.conf" "$picture"
      installer --login-mode preset-user --picture tux --dry-run
      { [[ $rc -eq 0 && "$out" == *"TTY1 start script: replace $start (saved as $start.lightxdm-edited if you edited it)"* &&
        ! -e "$start.lightxdm-edited" ]] && cmp -s -- "$lm_case/edited" "$start"; } || broken "preview of the TTY1 script copy"
      installer --login-mode preset-user --no-keyring --picture tux --non-interactive
      [[ $rc -eq 0 && "$out" == *"with the preset user testuser without PAM keyring unlock"* &&
        "$(<"$login")" != *pam_gnome_keyring* && "$(<"$choices")" == *no_keyring=1* ]] || broken "live switch without a keyring"
      is_preset tux || broken "files of the live switch without a keyring"
      { [[ "$out" == *"Saving edited $start to $start.lightxdm-edited"* ]] &&
        cmp -s -- "$lm_case/edited" "$start.lightxdm-edited"; } || broken "login-mode switch did not save the edited TTY1 script"
      installer --status
      [[ $rc -eq 0 && "$out" == *$'\n'"Reproduce with: bash install.sh --de xfce --no-packages --no-keyring --password-login --picture tux"$'\n'* ]] || broken "--status without a keyring"
      installer --login-mode password --non-interactive
      [[ $rc -eq 0 && "$out" == *"Login mode switched to password login with gnome keyring unlock for xfce "* &&
        ! -e "$dropin" && ! -e "$start" && ! -e "$cache" ]] ||
        broken "live switch back"
      for item in "1|0|arch" "|0|arch" "x\n2|0|tux" "q|1|"; do
        IFS='|' read -r args cmd want <<<"$item"
        rc=0
        # shellcheck disable=SC2016  # Expanded in the child shell.
        out="$(printf '%b\n' "$args" | bash -c 'log() { :; }; source "$1"; picture=""; ask_tty1_picture >/dev/null; rc=$?; printf "%s" "$picture"; exit "$rc"' _ "$REPO_ROOT/lib/login-mode.sh")" || rc=$?
        [[ "$rc|$out" == "$cmd|$want" ]] || broken "question for the picture: $args"
      done
      for item in "--picture" "--picture bsd" "--picture tux" "--login-mode password --picture tux" "--login-mode autologin --picture tux" "--no-keyring --autologin --picture tux"; do
        read -r -a argv <<<"$item"
        installer "${argv[@]}" --dry-run
        [[ $rc -eq 1 && "$out" == "=> "*"--picture "*". See bash "*"/sim/install.sh --help" && ! -e "$dropin" ]] || broken "$item"
      done
      ;;
    screen)
      # "<rows>|<columns>|<picture>|<lines of the picture>|<column of the prompt>"
      for item in "56|180|tux|36|77" "56|180|arch|36|77" "112|360|tux|72|167" "48|64|tux|36|19" "47|180|tux|18|77" "48|71|arch|18|23" "25|32|tux|18|3" \
        "24|80|tux|0|27" "24|80|arch|0|27" "56|31|tux|0|3" "24|20|tux|0|1"; do
        IFS='|' read -r -a argv <<<"$item"
        rc=0
        out="$(script -qec "stty rows ${argv[0]} cols ${argv[1]}; exec '$lm_case/${argv[2]}' -- testuser" /dev/null </dev/null)" || rc=$?
        [[ $rc -eq 0 && "$out" == *$'\e'"[${argv[4]}G<--><testuser>" && "$(grep -c '[█▀▄]' <<<"$out")" -le "${argv[3]}" &&
          "$(grep -c '[█▀▄]' <<<"$out")" -ge $((argv[3] - argv[3] / 18)) && "$out" == *"testuser on "* && "$(wc -l <<<"$out")" -le "${argv[0]}" ]] || broken "$item"
        # The name is in the middle, and the lines below it start where the prompt does.
        [[ "$out" == *$'\e'"[$(((argv[1] - 8) / 2 + 1))G"$'\e[1mlightXDM'* &&
          "$out" == *$'\e'"[${argv[4]}Gtestuser on "*$'\e'"[${argv[4]}Gother accounts"* ]] || broken "$item: text"
        want=""
        [[ "${argv[2]}" != arch || ${argv[3]} -eq 0 ]] || want=']P6008bc7]Pe04e4f5'
        [[ "$(grep -o $'\e]P.......' <<<"$out" | tr -d '\033\n')" == "$want" ]] || broken "$item: colors"
      done
      # The smooth picture covers the lines of the blocks and nothing else.
      mkdir -p -- "$lm_case/sys/graphics/fb0" "$lm_case/sys/graphics/fbcon" "$lm_case/sys/tty/tty0" "$lm_case/bin"
      # "<name>|<picture>|<bits per pixel>|<rotation>|<console on the screen>|<rows>|<columns>|<width in pixels>|<color in the middle, - for no picture>[|<mode flag>|<LANG>]"
      # The job in the background inherits the lock, so taking it here waits for its end.
      local -a fb_rows=(
        "logo|arch|32|0||56|180|720|c78b00ff" "Tux|tux|32|0||56|180|720|f6f6f6ff" "few rows|tux|32|0||28|90|720|f6f6f6ff"
        "repeated Arch logo|arch|32|0||96|160|1280|c78b00ff"
        "narrow|arch|32|0||56|72|288|c78b00ff" "16 bits|tux|16|0||56|180|720|-" "turned|tux|32|1||56|180|720|-"
        "short stride|tux|32|0||56|180|900|-"
        "other rows|tux|32|0||50|180|720|-" "other columns|tux|32|0||56|170|720|-" "other console|tux|32|0|tty2|56|180|720|-"
        "switched|tux|32|0||56|180|720|-" "gawk fails|tux|32|0||56|180|720|-" "gawk hangs|tux|32|0||56|180|720|-"
      )
      ! tr_locale_available || fb_rows+=("interlaced Turkish|tux|32|0||56|180|720|f6f6f6ff|i|tr_TR.UTF-8")
      local -a run_env=()
      local stride yres height blank
      for item in "${fb_rows[@]}"; do
        IFS='|' read -r -a argv <<<"$item"
        rc=0
        stride=3072 yres=448 top=$((argv[5] == 28 ? 0 : 32)) height=288
        if [[ "${argv[0]}" == "repeated Arch logo" ]]; then
          stride=5120 yres=768 top=48 height=576
        fi
        blank="$lm_case/blank.$stride"
        [[ -f "$blank" ]] || head -c $((stride * yres)) /dev/zero | tr '\0' '\252' >"$blank"
        cp -- "$blank" "$lm_case/fb0"
        rm -rf -- "$lm_case/cache"
        printf '%s\n' "$stride" >"$lm_case/sys/graphics/fb0/stride"
        printf 'U:%sx%s%s-0\n' "${argv[7]}" "$yres" "${argv[9]:-p}" >"$lm_case/sys/graphics/fb0/modes"
        printf '%s\n' "${argv[2]}" >"$lm_case/sys/graphics/fb0/bits_per_pixel"
        printf '%s\n' "${argv[3]}" >"$lm_case/sys/graphics/fbcon/rotate"
        rm -f -- "$lm_case/bin/gawk"
        case "${argv[0]}" in
          switched) printf '#!/bin/sh\necho tty2 >"%s"\nexec /usr/bin/gawk "$@"\n' "$lm_case/sys/tty/tty0/active" >"$lm_case/bin/gawk" ;;
          "gawk fails") printf '#!/bin/sh\nexit 1\n' >"$lm_case/bin/gawk" ;;
          "gawk hangs") printf '#!/bin/sh\nexec sleep 30\n' >"$lm_case/bin/gawk" ;;
        esac
        [[ ! -e "$lm_case/bin/gawk" ]] || chmod 755 -- "$lm_case/bin/gawk"
        run_env=(env PATH="$lm_case/bin:$PATH")
        [[ "${argv[0]}" != "gawk hangs" ]] || run_env+=(fb_limit=3)
        [[ -z "${argv[10]:-}" ]] || run_env=(env -u LC_ALL -u LC_CTYPE "LANG=${argv[10]}" PATH="$lm_case/bin:$PATH")
        out="$("${run_env[@]}" script -qec "stty rows ${argv[5]} cols ${argv[6]}; t=\$(tty); echo '${argv[4]}' | sed \"s|^\$|\${t#/dev/}|\" >'$lm_case/sys/tty/tty0/active'
          exec 9>'$lm_case/lock'; flock 9
          exec '$lm_case/${argv[1]}' -- testuser" /dev/null </dev/null)" || rc=$?
        [[ "${argv[0]}" != "gawk hangs" ]] || ! flock -n "$lm_case/lock" true || broken "login waits for the picture"
        flock -w 30 "$lm_case/lock" true || broken "${argv[0]}: the job does not end"
        [[ $rc -eq 0 && "$out" == *$'\e'"[$(((argv[6] - 27) / 2 + 1))G<--><testuser>" && "$(grep -c '[█▀▄]' <<<"$out")" -ge 17 ]] || broken "${argv[0]}: login"
        if [[ "${argv[8]}" == - ]]; then
          cmp -s "$blank" "$lm_case/fb0" || broken "${argv[0]}: drawn"
          continue
        fi
        # The middle of the picture, its first left corner and the end of its last line; then the lines above and below.
        pixels=""
        for i in $((stride * (top + 120) + 2 * argv[7])) $((stride * top)) $((stride * (top + height) - 4)); do
          pixels+="$(od -An -tx1 -j "$i" -N 4 "$lm_case/fb0" | tr -d ' ')"
        done
        [[ "$pixels" == "${argv[8]}000000ff000000ff" ]] || broken "${argv[0]}: pixels $pixels"
        if ! cmp -s -n $((stride * top)) "$blank" "$lm_case/fb0" ||
          ! cmp -s -i $((stride * (top + height))) "$blank" "$lm_case/fb0"; then
          broken "${argv[0]}: outside"
        fi
        # The tip of the logo reaches the last pixel of a line.
        [[ "${argv[0]}" != narrow || "$(od -An -tx1 -j $((3072 * (top + 283) + 4 * 287)) -N 4 "$lm_case/fb0")" != *"00 00 00 ff" ]] || broken "narrow: cut off"
      done
      # Without a terminal, or under the user's own picture, it only starts login.
      out="$("$lm_case/tux" -- testuser </dev/null 2>&1)" || rc=$?
      [[ "$rc $out" == "0 <--><testuser>" ]] || broken "no terminal"
      printf 'mine\n' >"$lm_case/tty1.issue"
      out="$(script -qec "stty rows 56 cols 180; exec '$lm_case/tux' -- testuser" /dev/null </dev/null)" || rc=$?
      [[ "$rc $out" == "0 <--><testuser>" ]] || broken "own picture"
      ;;
    cache-uninstall)
      getty --preset-user testuser
      { [[ $rc -eq 0 ]] && is_preset; } || broken "switch on"
      mkdir -- "$cache"
      touch -- "$cache/frame"
      # Keep home discovery active in the non-root simulation.
      # shellcheck disable=SC2016  # Match the literal variable names in the script.
      sed -i '/if \[\[ -z "${TARGET_HOME:-}" && \$EUID -lt 0 \]\]; then/s/-lt 0/-ne 0/' "$lm_case/sim/uninstall.sh"
      SYSTEMD_RUN_DIR="$lm_case/systemd_run" uninstall_fixture "$lm_case/sim/uninstall.sh" --keyring-only
      [[ $rc -eq 0 && -f "$cache/frame" && -x "$start" ]] || broken "keyring-only uninstall"
      SYSTEMD_RUN_DIR="$lm_case/systemd_run" uninstall_fixture "$lm_case/sim/uninstall.sh"
      [[ $rc -eq 0 && "$out" == *"Uninstall complete."* && ! -e "$cache" && ! -e "$start" ]] || broken "full uninstall"
      ;;
    screen-cache)
      cache="$lm_case/cache"
      local sys="$lm_case/sys" bin="$lm_case/fb-bin" blank="$lm_case/blank" frame
      mkdir -p -- "$sys/graphics/fb0" "$sys/graphics/fbcon" "$sys/tty/tty0" "$bin"
      printf '3072\n' >"$sys/graphics/fb0/stride"
      printf 'U:720x448p-0\n' >"$sys/graphics/fb0/modes"
      printf '32\n' >"$sys/graphics/fb0/bits_per_pixel"
      printf '0\n' >"$sys/graphics/fbcon/rotate"
      printf 'tty1\n' >"$sys/tty/tty0/active"
      truncate -s $((3072 * 448)) -- "$blank"
      printf '#!/bin/sh\necho "56 180"\n' >"$bin/stty"
      printf '#!/bin/sh\necho /dev/tty1\n' >"$bin/tty"
      printf '#!/bin/sh\necho render >>"%s"\nexec /usr/bin/gawk "$@"\n' "$lm_case/renders" >"$bin/gawk"
      chmod 755 -- "$bin/"*
      start_screen() {
        cp -- "$blank" "$lm_case/fb0"
        rc=0
        # shellcheck disable=SC2016  # The worker inherits the lock, even after login starts.
        out="$(PATH="$bin:$PATH" bash -c 'exec 9>"$1/lock"; flock 9; exec "$1/$2" -- testuser' bash "$lm_case" "$1" 2>&1)" || rc=$?
        flock -w 30 "$lm_case/lock" true || broken "$*: background drawing"
        [[ $rc -eq 0 && "$out" == *$'\e'"[77G<--><testuser>" && "$out" != *"tee:"* ]] || broken "$*: login"
      }
      start_screen arch
      frame="$(echo "$cache"/*)"
      [[ "$frame" == "$cache"/arch-720-3072-36-8-72-* && "$(stat -c %s -- "$frame")" -eq $((3072 * 36 * 8)) &&
        "$(<"$lm_case/renders")" == render ]] || broken "first start did not store the complete frame"
      cmp -s -n $((3072 * 36 * 8)) -i "0:$((3072 * 32))" "$frame" "$lm_case/fb0" || broken "stored pixels"
      cp -- "$lm_case/fb0" "$lm_case/arch.before"
      start_screen arch
      { [[ "$(<"$lm_case/renders")" == render ]] && cmp -s -- "$lm_case/arch.before" "$lm_case/fb0"; } || broken "warm start"
      printf 'tty2\n' >"$sys/tty/tty0/active"
      start_screen arch
      { [[ "$(<"$lm_case/renders")" == render ]] && cmp -s -- "$blank" "$lm_case/fb0"; } || broken "warm start on another console"
      printf 'tty1\n' >"$sys/tty/tty0/active"
      # An update puts a new script in place by rename.
      cp -p -- "$lm_case/arch" "$lm_case/arch.new"
      mv -- "$lm_case/arch.new" "$lm_case/arch"
      start_screen arch
      { [[ "$(wc -l <"$lm_case/renders")" -eq 2 && ! -e "$frame" ]] && cmp -s -- "$lm_case/arch.before" "$lm_case/fb0"; } || broken "renewed script"
      truncate -s 1 -- "$cache"/arch-*
      start_screen arch
      { [[ "$(wc -l <"$lm_case/renders")" -eq 3 ]] && cmp -s -- "$lm_case/arch.before" "$lm_case/fb0"; } || broken "truncated frame"
      start_screen tux
      [[ "$(ls -A -- "$cache")" == tux-720-3072-36-8-64-* ]] || broken "another picture"
      printf 'U:900x448p-0\n' >"$sys/graphics/fb0/modes"
      printf '4096\n' >"$sys/graphics/fb0/stride"
      truncate -s $((4096 * 448)) -- "$blank"
      start_screen tux
      [[ "$(ls -A -- "$cache")" == tux-900-4096-36-8-64-* ]] || broken "another screen"
      cp -- "$lm_case/fb0" "$lm_case/tux.before"
      # Another console comes to the screen while the picture for a changed screen is made: the stored one stays.
      frame="$(echo "$cache"/*)"
      printf 'U:904x448p-0\n' >"$sys/graphics/fb0/modes"
      printf '#!/bin/sh\necho tty2 >"%s"\nexec /usr/bin/gawk "$@"\n' "$sys/tty/tty0/active" >"$bin/gawk.switch"
      mv -- "$bin/gawk" "$bin/gawk.count"
      install -m 755 -- "$bin/gawk.switch" "$bin/gawk"
      start_screen tux
      [[ "$(echo "$cache"/*)" == "$frame" ]] || broken "switch of the console: $(ls -lA -- "$cache")"
      printf 'tty1\n' >"$sys/tty/tty0/active"
      # A second prompt is faster: it removes the copy of the first one, whose end leaves the finished picture alone.
      frame="$cache/tux-904-4096-36-8-64-$(stat -Lc %i-%Y -- "$lm_case/tux")"
      printf '#!/bin/sh\n/usr/bin/gawk "$@" || exit\nrm -f -- "%s"/*\ntruncate -s %s -- "%s"\n' \
        "$cache" "$((4096 * 36 * 8))" "$frame" >"$bin/gawk"
      start_screen tux
      { [[ "$(echo "$cache"/*)" == "$frame" ]] && ! cmp -s -- "$blank" "$lm_case/fb0"; } || broken "two prompts: $(ls -lA -- "$cache")"
      mv -- "$bin/gawk.count" "$bin/gawk"
      printf 'U:900x448p-0\n' >"$sys/graphics/fb0/modes"
      rm -- "$cache"/tux-*
      # The disk is full: only tee's file is cut short, not its pipe to the framebuffer.
      cat >"$bin/tee" <<'EOF'
#!/bin/bash
trap '' XFSZ
ulimit -f 1
exec /usr/bin/tee "$@"
EOF
      chmod 755 -- "$bin/tee"
      start_screen tux
      { [[ -z "$(ls -A -- "$cache")" ]] && cmp -s -- "$lm_case/tux.before" "$lm_case/fb0"; } || broken "full disk: $(ls -lA -- "$cache")"
      rm -- "$bin/tee"
      start_screen tux
      { [[ "$(stat -c %s -- "$cache"/*)" -eq $((4096 * 36 * 8)) ]] && cmp -s -- "$lm_case/tux.before" "$lm_case/fb0"; } || broken "start after the full disk"
      rm -r -- "$cache"
      : >"$cache"
      start_screen tux
      cmp -s -- "$lm_case/tux.before" "$lm_case/fb0" || broken "no cache folder"
      ;;
  esac
)
for lm_preset_spec in \
  "script|enable-autologin.sh --preset-user writes the login command and the picture, and --status, autologin and --disable know them" \
  "dropin-picture|a picture switch saves only an edited TTY1 drop-in" \
  "dropin-password|a switch to password login saves only an edited TTY1 drop-in" \
  "keep-disable|--disable keeps the TTY1 start script and picture used by an administrator's drop-in" \
  "keep-template|--disable keeps them for a drop-in of every console as well" \
  "keep-password|--disable --require-password keeps the TTY1 start script and picture used by an administrator's drop-in" \
  "keep-autologin|a switch to autologin keeps the TTY1 start script and picture used by an administrator's drop-in" \
  "keep-preview|install and login-mode previews explain why the TTY1 start script and picture stay" \
  "keep-uninstall|uninstall text and JSON previews keep the TTY1 start script and picture used by an administrator's drop-in" \
  "missing-uninstall|uninstall previews omit the warning to switch the outgoing preset user on again" \
  "failure|a failed switch to a preset user leaves the login command and the picture as they were" \
  "command|the check of the loaded TTY1 command tells a preset user from a login without a password" \
  "order|TTY1 never names a start script that is missing or incomplete" \
  "refusals|--preset-user refuses bad arguments and unusable accounts without changing the TTY1 login" \
  "installer|install.sh --login-mode preset-user previews, switches on and off, and shows in --status, --doctor and the uninstall preview" \
  "cache-uninstall|full uninstall removes the preset-user frame cache and keyring-only uninstall keeps it" \
  "screen|the start script of a preset user centers the picture that fits the screen and always starts login" \
  "screen-cache|the preset-user framebuffer cache reuses only a complete frame of the same script and screen, and a full disk or a missing folder costs only the cache"; do
  if output="$(preset_user_case "${lm_preset_spec%%|*}" 2>&1)"; then
    pass "${lm_preset_spec#*|}"
  else
    fail "${lm_preset_spec#*|}: $output"
  fi
done
tr_locale_available || skip "smooth framebuffer picture for an interlaced mode under Turkish LANG (tr_TR.UTF-8 locale not installed)"

# A command that names no login. The first install shows the picture, or says why TTY1 stays as it is. A finished setup is
# asked on a terminal, and nothing else changes TTY1.
mkdir "$TMP_DIR/default-login"
cp -a -- "$lm_case/sim" "$TMP_DIR/default-login/sim"
cp -a -- "$REPO_ROOT/dotfiles/." "$TMP_DIR/default-login/sim/dotfiles/"
default_login_case() (
  local original="$lm_case" part="$1" out="" rc=0 item="" args="" want="" argv=() dropins="" state="" login="" saved="" switch=""
  local install=(--de xfce --no-packages)
  local question="TTY1 asks for a user name and a password. Show the Arch Linux logo there and ask only for the password of testuser? Other accounts then log in on Ctrl+Alt+F2. [Y/n]: "
  local would_ask="TTY1 login: the install asks on a terminal whether to show the Arch Linux logo and ask only for the password of testuser"
  local shown="- TTY1 shows the Arch Linux logo and asks only for the password of testuser; other accounts log in on Ctrl+Alt+F2"
  local stays="Note: This install leaves the login on TTY1 as it is ("
  export lm_case lm_sudo_log MACHINE_OWNER_FILE
  export -f run_lm_sim_cmd
  # Machine $1 has no record of lightXDM (first), an owner without an install of their own (old) or a finished one (finished).
  new_machine() {
    lm_case="$TMP_DIR/default-login/$1" lm_sudo_log="$TMP_DIR/default-login/$1/sudo.log"
    dropins="$lm_case/getty.d" state="$lm_case/etc/lightxdm" login="$lm_case/etc/pam.d/login"
    switch="bash $lm_case/sim/enable-autologin.sh"
    saved="$lm_case/home/.local/state/lightxdm" MACHINE_OWNER_FILE="$lm_case/etc/lightxdm/owner-uid"
    mkdir -p -- "$dropins" "$state" "${login%/*}" "$saved" "$lm_case/systemd_run"
    chmod 755 -- "$state"
    ln -s "$original/bin" "$lm_case/bin"
    ln -s ../sim "$lm_case/sim"
    printf '#%%PAM-1.0\nauth include system-local-login\nsession include system-local-login\n' >"$login"
    [[ "$2" == first ]] || printf '%s\n' "$lm_owner_uid" >"$MACHINE_OWNER_FILE"
    [[ "$2" != finished ]] || printf 'de=xfce\nno_packages=1\n' >"$saved/install-choices"
    : >"$lm_sudo_log"
  }
  installer() {
    rc=0
    out="$(run_lm_sim_cmd "$@" </dev/null 2>&1)" || rc=$?
  }
  # Give the answer $1 on a terminal.
  on_terminal() {
    rc=0
    # shellcheck disable=SC2016  # Expand the arguments in the child shell.
    out="$(answer_on_terminal "$question" "$1" bash -c 'run_lm_sim_cmd "$@"' _ "${@:2}")" || rc=$?
  }
  has_picture() {
    [[ "$(<"$dropins/lightxdm-autologin.conf")" == *" --login-program $state/tty1-login -o '-- testuser' "* ]] &&
      grep -Fxq picture=arch "$state/tty1-login"
  }
  untouched() {
    [[ -z "$(ls -A -- "$dropins")" && ! -e "$state/tty1-login" ]]
  }
  # The packages cannot be installed.
  stops() {
    STUB_PACMAN_MISSING=xfce4-session STUB_PACMAN_EXIT=1 installer --de xfce --non-interactive
    { [[ $rc -ne 0 && "$out" == *"Install stopped during install_packages; already done: none"* && -e "$saved/install-pending" ]] && untouched; } ||
      broken "stop $1"
  }
  broken() {
    printf '%s: rc=%s out=%s\n' "$1" "$rc" "$out"
    ls -lA -- "$dropins" "$state"
    exit 1
  }

  case "$part" in
    first)
      for args in "" --no-keyring; do
        new_machine "first$args" first
        read -r -a argv <<<"$args"
        installer "${install[@]}" "${argv[@]}" --dry-run
        { [[ $rc -eq 0 && "$out" == *"TTY1 login: ask only for the password of testuser, picture arch ($dropins/lightxdm-autologin.conf)"$'\n'* &&
          "$out" == *"TTY1 login: other accounts log in on Ctrl+Alt+F2 (--password-login keeps the user name prompt)"* &&
          "$out" != *"$would_ask"* && ! -s "$lm_sudo_log" ]] && untouched; } || broken "preview $args"
        on_terminal "" "${install[@]}" "${argv[@]}"
        { [[ $rc -eq 0 && "$out" != *"$question"* && "$out" == *$'\n'"$shown"$'\n'"- To ask for a user name on TTY1 again: $switch --disable"$'\n'* &&
          "$out" != *"TTY1 autologin cannot unlock"* && "$out" != *"$stays"* && "$(<"$MACHINE_OWNER_FILE")" == "$lm_owner_uid" ]] &&
          has_picture; } || broken "install $args"
        [[ "$(grep -c pam_gnome_keyring "$login")" -eq $([[ -z "$args" ]] && echo 2 || echo 0) ]] || broken "keyring lines $args"
        installer --status
        [[ "$out" == *$'\n'"Reproduce with: bash install.sh --de xfce --no-packages${args:+ $args} --password-login --picture arch"$'\n'* ]] ||
          broken "status $args"
        # The way back that the summary names leaves the keyring lines and the saved choices alone, too.
        want="$(cat -- "$login" "$saved/install-choices")"
        LM_SCRIPT=enable-autologin.sh OVERRIDE_DIR="$dropins" installer --disable
        { [[ $rc -eq 0 && "$(cat -- "$login" "$saved/install-choices")" == "$want" ]] && untouched; } || broken "the way back $args"
      done
      new_machine first-name first
      installer "${install[@]}" --password-login --non-interactive
      { [[ $rc -eq 0 && "$out" != *"$shown"* ]] && untouched; } || broken "--password-login"
      installer --status
      [[ "$out" == *$'\n'"Reproduce with: bash install.sh --de xfce --no-packages --password-login"$'\n'* ]] || broken "status with a user name prompt"
      # Only root can read this drop-in. It sets no command.
      new_machine first-private first
      printf '[Service]\nLimitNOFILE=1024\n' >"$dropins/limits.conf"
      chmod 000 "$dropins/limits.conf"
      installer "${install[@]}" --non-interactive
      { [[ $rc -eq 0 && "$out" != *"$stays"* ]] && has_picture; } || broken "a drop-in that only root can read"
      ;;
    stopped)
      new_machine stopped first
      printf 'de=xfce\nno_packages=1\n' >"$saved/install-choices"
      stops first
      stops again
      installer "${install[@]}" --non-interactive
      { [[ $rc -eq 0 && "$out" == *$'\n'"$shown"$'\n'* ]] && has_picture; } || broken install
      # The next one stops after the picture.
      rm -- "$saved/install-choices"
      printf 'de=xfce\nupdate=0\nstarted=1\nfirst=1\n' >"$saved/install-pending"
      installer "${install[@]}" --non-interactive
      { [[ $rc -eq 0 && "$out" != *"$stays"* ]] && has_picture; } || broken "install with the picture"
      ;;
    own)
      for item in "LM_GETTY_EXEC=/usr/bin/agetty --autologin otheruser tty1 linux|The effective ExecStart of getty@tty1.service still enables autologin." \
        "LM_GETTY_SHOW_RC=1|Cannot verify TTY1 password login because systemctl could not inspect getty@tty1.service." \
        "LM_GETTY_NEED_RELOAD=yes|The effective ExecStart of getty@tty1.service still enables autologin."; do
        new_machine "own-${item%%=*}" first
        export "${item%%|*}"
        # What systemd has loaded is still its own command, but it has not read the file of an autologin yet.
        if [[ "$item" == LM_GETTY_NEED_RELOAD=* ]]; then
          printf '[Service]\nExecStart=\nExecStart=-/usr/bin/agetty --autologin otheruser --noclear %%I linux\n' >"$dropins/autologin.conf"
          { echo "# $SYSTEMD_UNIT_DIRS/getty@.service" && cat -- "$SYSTEMD_UNIT_DIRS/getty@.service"; } >"$lm_case/loaded"
          export LM_GETTY_CAT="$lm_case/loaded"
          item+=" Unit file: $SYSTEMD_UNIT_DIRS/getty@.service Applicable drop-ins: $dropins/autologin.conf"
        fi
        for args in --dry-run --non-interactive; do
          installer "${install[@]}" "$args"
          { [[ $rc -eq 0 && "$out" == *"$stays${item#*|}"*"). For the Arch Linux logo and a login that asks only for your password, run afterwards: $switch --preset-user testuser"* &&
            "$out" != *"$shown"* && "$out" != *"picture arch"* && "$(grep -cF "$stays" <<<"$out")" -eq 1 &&
            ! -e "$dropins/lightxdm-autologin.conf" && ! -e "$state/tty1-login" ]]; } || broken "$item $args"
        done
        # Another computer would refuse --password-login beside such a login.
        installer --status
        [[ "$out" == *$'\n'"Reproduce with: bash install.sh --de xfce --no-packages"$'\n'* ]] || broken "status, $item"
        unset "${item%%=*}" LM_GETTY_CAT
      done
      ;;
    instance | reload | unit)
      new_machine "own-$part" first
      local file cmd="/usr/bin/agetty --noissue --noclear --noreset - linux"
      case "$part" in
        instance)
          # The later password command takes back the autologin. The last drop-in sets no command.
          file="$dropins/b.conf"
          printf '[Service]\nExecStart=\nExecStart=-/usr/bin/agetty --autologin otheruser --noclear %%I linux\n' >"$dropins/autologin.conf"
          printf '[Service]\nEnvironment=LANG=C \\\n  ExecStart=example\n' >"$dropins/c.conf"
          printf '[Service]\nExecStart=\nExecStart=-%s\n' "$cmd" >"$file"
          export LM_GETTY_EXEC="$cmd" LM_GETTY_DROPINS="$dropins/autologin.conf $file $dropins/c.conf"
          ;;
        reload)
          export LM_GETTY_NEED_RELOAD=yes SYSTEMD_UNIT_DIRS="$lm_case/systemd_run:$SYSTEMD_UNIT_DIRS"
          file="$lm_case/systemd_run/getty@.service.d/local.conf"
          mkdir -p "${file%/*}"
          printf '[Service]\nExecStart=\nExecStart=-%s\n' "$cmd" >"$file"
          ;;
        unit)
          rmdir "$lm_case/systemd_run"
          export SYSTEMD_UNIT_DIRS="$lm_case/etc:$SYSTEMD_UNIT_DIRS"
          file="$lm_case/etc/getty@.service"
          printf '[Service]\nExecStart=-%s\n' "$cmd" >"$file"
          ;;
      esac
      for args in --dry-run --non-interactive; do
        installer "${install[@]}" "$args"
        [[ $rc -eq 0 && "$out" == *"${stays}ExecStart is set in $file). "* && "$out" != *"picture arch"* &&
          "$out" != *"TTY1 autologin cannot unlock"* && ! -e "$dropins/lightxdm-autologin.conf" && ! -e "$state/tty1-login" ]] ||
          broken "$part $args"
      done
      installer --status
      [[ "$out" == *$'\n'"Reproduce with: bash install.sh --de xfce --no-packages --password-login"$'\n'* ]] || broken "status, $part"
      on_terminal $'y\n' "${install[@]}"
      [[ $rc -eq 0 && "$out" != *"$question"* && "$out" != *"$stays"* && ! -e "$state/tty1-login" ]] || broken "again, $part"
      ;;
    again)
      new_machine yes finished
      # The keyring lines of the earlier install stay beside --no-keyring.
      installer "${install[@]}"
      want="$(<"$login")"
      [[ $rc -eq 0 && "$want" == *pam_gnome_keyring* ]] || broken "the install before"
      on_terminal $'y\n' "${install[@]}" --no-keyring
      { [[ $rc -eq 0 && "$out" == *"$question"* && "$out" == *$'\n'"$shown"$'\n'* && "$(<"$login")" == "$want" ]] && has_picture; } || broken yes
      new_machine old old
      stops "a setup without saved choices"
      installer "${install[@]}"
      { [[ $rc -eq 0 && "$out" != *"$shown"* ]] && untouched; } || broken "a setup without saved choices"
      new_machine again finished
      installer "${install[@]}" --dry-run
      [[ $rc -eq 0 && "$out" == *"$would_ask"* && "$out" != *"picture arch"* ]] || broken "preview"
      installer "${install[@]}" --dry-run --non-interactive
      [[ $rc -eq 0 && "$out" != *"$would_ask"* && "$out" != *"picture arch"* ]] || broken "preview of an unattended run"
      installer "${install[@]}"
      { [[ $rc -eq 0 && "$out" != *"$question"* && "$out" != *"$shown"* ]] && untouched; } || broken "no terminal"
      # A record that the first install could not remove does not make this another first one.
      printf 'de=xfce\nupdate=0\nstarted=1\nfirst=1\n' >"$saved/install-pending"
      touch -d @1 "$saved/install-pending"
      installer "${install[@]}"
      { [[ $rc -eq 0 && "$out" != *"$shown"* ]] && untouched; } || broken "a record left behind"
      for args in "${install[*]} --non-interactive" --update "--pam-only --de xfce"; do
        read -r -a argv <<<"$args"
        on_terminal $'y\n' "${argv[@]}"
        { [[ $rc -eq 0 && "$out" != *"$question"* && "$out" != *"$shown"* ]] && untouched; } || broken "$args"
      done
      for item in $'n\n' $'\004' $'maybe\nno\n'; do
        on_terminal "$item" "${install[@]}"
        { [[ $rc -eq 0 && "$out" == *"$question"* && "$out" != *"$shown"* ]] && untouched; } || broken "answer $item"
      done
      [[ "$out" == *"Please enter y or n."*"$question"* ]] || broken "another answer"
      # Any other login of a finished setup stays without a word.
      LM_GETTY_EXEC="/usr/bin/agetty --autologin otheruser tty1 linux" on_terminal $'y\n' "${install[@]}"
      { [[ $rc -eq 0 && "$out" != *"$question"* && "$out" != *"$shown"* && "$out" != *"$stays"* ]] && untouched; } || broken "another login"
      # Nobody types the answer, or nobody sees the question.
      # shellcheck disable=SC2016  # Expand the arguments in the child shell.
      for item in '<<<y' '2>"$lm_case/stderr"'; do
        rc=0
        out="$(answer_on_terminal "$question" "" bash -c 'run_lm_sim_cmd "$@" '"$item" _ "${install[@]}")" || rc=$?
        { [[ $rc -eq 0 && "$out" != *"$question"* && "$out" != *"$shown"* ]] && untouched; } || broken "half a terminal, $item"
      done
      on_terminal $'\n' "${install[@]}"
      { [[ $rc -eq 0 && "$out" == *"$question"* && "$out" == *$'\n'"$shown"$'\n'* ]] && has_picture; } || broken Enter
      # The picture is there now, so nothing is left to ask.
      for args in "${install[*]}" "${install[*]} --non-interactive" --update; do
        read -r -a argv <<<"$args"
        on_terminal "" "${argv[@]}"
        { [[ $rc -eq 0 && "$out" != *"$question"* && "$out" != *"$stays"* ]] && has_picture; } || broken "$args with the picture"
      done
      ;;
    other)
      new_machine other finished
      printf '%s\n' $((lm_owner_uid + 1)) >"$MACHINE_OWNER_FILE"
      for args in --dry-run --no-keyring; do
        on_terminal $'y\n' "${install[@]}" "$args"
        { [[ $rc -eq 0 && "$out" != *"$question"* && "$out" != *"$would_ask"* && "$out" != *"$shown"* ]] && untouched; } || broken "install $args"
      done
      ;;
    failed)
      new_machine failed first
      LM_GETTY_RELOAD_RC=1 installer "${install[@]}" --non-interactive
      { [[ $rc -eq 0 && "$out" == *"WARNING: The Arch Linux logo could not be set up on TTY1 (the reason stands above). TTY1 keeps asking for a user name and a password. To try again, run: $switch --preset-user testuser"* &&
        "$out" == *"lightXDM install complete!"* && "$out" != *"$shown"* && "$(<"$saved/install-choices")" == *de=xfce* ]] && untouched; } || broken install
      ;;
    late)
      # Another run of the same account ends while the password is asked.
      new_machine late-twice first
      rmdir -- "$state"
      rm -- "$lm_case/bin"
      cp -a -- "$original/bin" "$lm_case/bin"
      cat >"$lm_case/bin/sudo" <<EOF
#!/usr/bin/env bash
if [[ " \$* " == *" -v "* && ! -e "$MACHINE_OWNER_FILE" ]]; then
  mkdir -p -- "$state"
  printf '%s\n' "$lm_owner_uid" >"$MACHINE_OWNER_FILE"
  printf 'de=xfce\nno_packages=1\n' >"$saved/install-choices"
fi
exec "$original/bin/sudo" "\$@"
EOF
      installer "${install[@]}" --non-interactive
      { [[ $rc -eq 0 && "$out" == *"Machine login owner: UID $lm_owner_uid"* && "$out" != *"$shown"* ]] && untouched; } || broken "install beside another"
      # Another account becomes the owner while the password is asked.
      for item in "" "/usr/bin/agetty --autologin otheruser tty1 linux"; do
        new_machine "late${item:+-own}" first
        rmdir -- "$state"
        rm -- "$lm_case/bin"
        cp -a -- "$original/bin" "$lm_case/bin"
        cat >"$lm_case/bin/sudo" <<EOF
#!/usr/bin/env bash
if [[ " \$* " == *" -v "* ]]; then
  mkdir -p -- "$state"
  printf '%s\n' $((lm_owner_uid + 1)) >"$MACHINE_OWNER_FILE"
fi
exec "$original/bin/sudo" "\$@"
EOF
        [[ -z "$item" ]] || export LM_GETTY_EXEC="$item"
        installer "${install[@]}" --non-interactive
        { [[ $rc -eq 0 && "$out" == *"Shared login configuration is skipped for testuser "* && "$out" != *"$shown"* && "$out" != *"$stays"* ]] &&
          untouched; } || broken "install $item"
      done
      ;;
  esac
)
for lm_default_spec in \
  "first|a first install shows the Arch picture without a question, with and without a keyring, unless --password-login is given" \
  "stopped|a first install still shows the Arch picture after two stops with an old home" \
  "own|a first install leaves an unusual TTY1 login as it is and says why, in the preview too" \
  "instance|a loaded local password command on TTY1 stays and its drop-in is named" \
  "reload|a password command waiting for reload stays and its runtime getty drop-in is named" \
  "unit|before first boot a local password command stays and its unit file is named" \
  "again|a repeated install changes the TTY1 login only after a yes on a terminal, and --update and --pam-only never do" \
  "other|the install of another account asks nothing about TTY1 and leaves it alone" \
  "failed|a first install goes on with the user name prompt when the picture cannot be set up" \
  "late|an install that does not become the owner leaves TTY1 alone and says nothing about its login"; do
  if output="$(default_login_case "${lm_default_spec%%|*}" 2>&1)"; then
    pass "${lm_default_spec#*|}"
  else
    fail "${lm_default_spec#*|}: $output"
  fi
done

# 10-lightxdm-prompt.conf: written for autologin and preset-user (never plain password), removed with SetShowStatus on
# --disable / --login-mode password / full uninstall, named in previews, kept when edited or linked to /dev/null, and
# rolled back cleanly on failed switches.
prompt_dropin_case() (
  local original="$lm_case" part="$1" lm_case="$TMP_DIR/prompt-dropin-$1" out="" rc=0 item="" json=""
  local dropins="$lm_case/getty.d" state="$lm_case/etc/lightxdm" login="$lm_case/etc/pam.d/login" lm_sudo_log="$lm_case/sudo.log"
  local dropin="$dropins/lightxdm-autologin.conf" prompt="$dropins/10-lightxdm-prompt.conf" busctl_log="$lm_case/busctl.log"
  local choices="$lm_case/home/.local/state/lightxdm/install-choices"
  local expected_busctl='--timeout=2 call org.freedesktop.systemd1 /org/freedesktop/systemd1 org.freedesktop.systemd1.Manager SetShowStatus s '
  export MACHINE_OWNER_FILE="$state/owner-uid"
  mkdir -p "$dropins" "$state" "${login%/*}" "${choices%/*}" "$lm_case/home/.config/lightxdm" "$lm_case/systemd_run"
  chmod 755 "$state"
  cp -a -- "$original/bin" "$lm_case/bin"
  cp -a -- "$original/sim" "$lm_case/sim"
  # Keep home discovery active in the non-root simulation.
  # shellcheck disable=SC2016  # Match the literal variable names in the script.
  sed -i '/if \[\[ -z "${TARGET_HOME:-}" && \$EUID -lt 0 \]\]; then/s/-lt 0/-ne 0/' "$lm_case/sim/uninstall.sh"
  cat >"$lm_case/bin/busctl" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"${PROMPT_BUSCTL_LOG:-/dev/null}"
if [[ "${PROMPT_BUSCTL_FAIL:-0}" == 1 ]]; then
  echo "busctl failure should stay silent" >&2
  exit 1
fi
exit 0
EOF
  chmod 755 -- "$lm_case/bin/busctl"
  printf '%s\n' "$lm_owner_uid" >"$MACHINE_OWNER_FILE"
  printf '#%%PAM-1.0\nauth include system-local-login\nsession include system-local-login\n' >"$login"
  cp -- "$login" "$login.lightxdm.bak"
  printf 'de=xfce\nno_packages=1\n' >"$choices"
  : >"$lm_sudo_log"
  : >"$busctl_log"
  getty() {
    rc=0
    out="$(env -u SUDO_USER SUDO_UID="$lm_owner_uid" PATH="$lm_case/bin:$PATH" OVERRIDE_DIR="$dropins" LOGIN_FILE="$login" \
      SYSTEMD_RUN_DIR="${LM_RUN_DIR:-$lm_case/systemd_run}" PROMPT_BUSCTL_LOG="$busctl_log" \
      bash "$lm_case/sim/enable-autologin.sh" "$@" 2>&1)" || rc=$?
  }
  installer() {
    rc=0
    : >"$lm_sudo_log"
    out="$(PROMPT_BUSCTL_LOG="$busctl_log" run_lm_sim_cmd "$@" 2>&1)" || rc=$?
  }
  uninstall_run() {
    local script="$1"
    shift
    rc=0
    out="$(env -u SUDO_USER HOME="$lm_case/home" USER=testuser PATH="$lm_case/bin:$PATH" OVERRIDE_DIR="$dropins" LOGIN_FILE="$login" \
      SYSTEMD_RUN_DIR="${LM_RUN_DIR:-$lm_case/systemd_run}" PROMPT_BUSCTL_LOG="$busctl_log" \
      PAM_KEYRING_STATE="$state/pam-keyring" PAM_LOGIN_BASE_STATE="$state/pam-login-base" \
      GNOME_SESSION_TYPE_DEST="$state/gnome-session-type.conf" DM_STATE_FILE="$state/disabled-display-managers" \
      POLKIT_RULE="$lm_case/etc/polkit-1/rules.d/49-nopasswd.rules" bash "$script" "$@" 2>&1)" || rc=$?
  }
  broken() {
    printf '%s: rc=%s out=%s busctl=%s sudo=%s\n' "$1" "$rc" "$out" "$(<"$busctl_log")" "$(<"$lm_sudo_log")"
    ls -la -- "$dropins" 2>&1 || true
    exit 1
  }

  case "$part" in
    modes)
      # Plain password mode writes neither drop-in.
      installer --login-mode password --non-interactive
      [[ $rc -eq 0 && ! -e "$dropin" && ! -e "$prompt" && ! -s "$busctl_log" ]] || broken "password mode"
      # Autologin writes 10-lightxdm-prompt.conf (0644, exact text) and --status --json lists both.
      installer --login-mode autologin --non-interactive
      { [[ $rc -eq 0 && "$(stat -c %a -- "$prompt")" == 644 && ! -s "$busctl_log" ]] &&
        is_lightxdm_prompt_dropin "$prompt" && cmp -s -- "$prompt" <(tty1_prompt_dropin_text); } || broken "autologin"
      getty --status --json
      [[ $rc -eq 0 && "$(tr -d ' \n' <<<"$out")" == *'"dropin_files":["'"$prompt"'","'"$dropin"'"]'* ]] || broken "status json"
      # Switching autologin -> preset-user -> autologin keeps one copy and never calls busctl.
      installer --login-mode preset-user --non-interactive
      { [[ $rc -eq 0 && "$(stat -c %a -- "$prompt")" == 644 && ! -e "$prompt.lightxdm-edited" && ! -s "$busctl_log" ]] &&
        is_lightxdm_prompt_dropin "$prompt" && [[ "$(find "$dropins" -mindepth 1 -maxdepth 1 | wc -l)" -eq 2 ]]; } || broken "switch to preset-user"
      installer --login-mode autologin --non-interactive
      { [[ $rc -eq 0 && "$(stat -c %a -- "$prompt")" == 644 && ! -e "$prompt.lightxdm-edited" && ! -s "$busctl_log" ]] &&
        is_lightxdm_prompt_dropin "$prompt" && [[ "$(find "$dropins" -mindepth 1 -maxdepth 1 | wc -l)" -eq 2 ]]; } || broken "switch back to autologin"
      ;;
    remove)
      # --disable, --login-mode password and full uninstall remove 10-lightxdm-prompt.conf and restore SetShowStatus once.
      for item in disable password uninstall; do
        : >"$busctl_log"
        printf '%s\n' "$lm_owner_uid" >"$MACHINE_OWNER_FILE"
        cp -- "$login.lightxdm.bak" "$login"
        if [[ "$item" == password ]]; then
          installer --login-mode autologin --non-interactive
        else
          installer --login-mode preset-user --non-interactive
        fi
        [[ $rc -eq 0 && -f "$prompt" ]] || broken "seed $item"
        if [[ "$item" == uninstall ]]; then
          # --keyring-only leaves 10-lightxdm-prompt.conf and never calls busctl.
          uninstall_run "$lm_case/sim/uninstall.sh" --keyring-only
          [[ $rc -eq 0 && -f "$prompt" && ! -s "$busctl_log" ]] || broken "keyring-only uninstall"
          uninstall_run "$lm_case/sim/uninstall.sh"
        elif [[ "$item" == password ]]; then
          installer --login-mode password --non-interactive
        else
          getty --disable
        fi
        [[ $rc -eq 0 && ! -e "$dropin" && ! -e "$prompt" && "$(<"$busctl_log")" == "$expected_busctl" ]] || broken "$item"
      done
      # A failing busctl says nothing and changes no result.
      printf '%s\n' "$lm_owner_uid" >"$MACHINE_OWNER_FILE"
      getty testuser
      [[ $rc -eq 0 && -f "$prompt" ]] || broken "seed busctl fail"
      : >"$busctl_log"
      PROMPT_BUSCTL_FAIL=1 getty --disable
      [[ $rc -eq 0 && ! -e "$prompt" && "$out" != *"busctl failure"* && "$(<"$busctl_log")" == "$expected_busctl" ]] ||
        broken "busctl failure"
      # The prompt drop-in is gone although the check after it fails, so the status display comes back here as well.
      getty testuser
      [[ $rc -eq 0 && -f "$prompt" ]] || broken "seed failing check"
      : >"$busctl_log"
      LM_GETTY_EXEC='/usr/bin/agetty --autologin testuser --noclear - linux' getty --disable --require-password
      [[ $rc -ne 0 && ! -e "$prompt" && "$(<"$busctl_log")" == "$expected_busctl" ]] || broken "failing check"
      ;;
    previews)
      # Previews for autologin, preset-user, --autologin install, password and uninstall name 10-lightxdm-prompt.conf and change nothing.
      for item in "--login-mode autologin" "--login-mode preset-user" "--de xfce --no-packages --no-keyring --autologin"; do
        read -r -a argv <<<"$item"
        rc=0
        : >"$lm_sudo_log"
        out="$(PROMPT_BUSCTL_LOG="$busctl_log" run_lm_cmd "${argv[@]}" --dry-run 2>&1)" || rc=$?
        [[ $rc -eq 0 && ! -s "$lm_sudo_log" && ! -s "$busctl_log" && ! -e "$prompt" && ! -e "$dropin" &&
          "$out" == *"TTY1 prompt drop-in: write $prompt"* ]] || broken "preview absent ($item)"
      done
      installer --login-mode autologin --non-interactive
      [[ $rc -eq 0 && -f "$prompt" ]] || broken "seed preview present"
      installer --login-mode preset-user --dry-run
      [[ $rc -eq 0 && ! -s "$lm_sudo_log" && ! -s "$busctl_log" && "$out" == *"TTY1 prompt drop-in: keep $prompt"* ]] ||
        broken "preview present (preset-user)"
      installer --login-mode password --dry-run
      [[ $rc -eq 0 && ! -s "$lm_sudo_log" && ! -s "$busctl_log" && -f "$prompt" &&
        "$out" == *"TTY1 autologin: disable ($dropin, $prompt)"* ]] || broken "preview password"
      for item in "" --json; do
        uninstall_run "$REPO_ROOT/uninstall.sh" --dry-run ${item:+"$item"}
        [[ $rc -eq 0 && ! -s "$busctl_log" && -f "$prompt" &&
          "$out" == *"Would remove TTY1 prompt drop-in: $prompt."* ]] || broken "uninstall preview $item"
      done
      [[ "$(tr -d ' \n' <<<"$out")" == *'"remove_files":["'"$dropin"'","'"$prompt"'"]'* ]] || broken "uninstall preview json"
      ;;
    user-owned)
      # A file with another text or a link to /dev/null stays untouched in every mode, preview, removal and ownership check.
      for item in custom masked; do
        rm -rf -- "${dropins:?}"/*
        mkdir -p "${choices%/*}"
        printf '%s\n' "$lm_owner_uid" >"$MACHINE_OWNER_FILE"
        printf '#%%PAM-1.0\nauth include system-local-login\nsession include system-local-login\n' >"$login"
        cp -- "$login" "$login.lightxdm.bak"
        printf 'de=xfce\nno_packages=1\n' >"$choices"
        if [[ "$item" == custom ]]; then
          printf '[Service]\nType=idle\n' >"$prompt"
        else
          ln -s /dev/null "$prompt"
        fi
        cp -a -- "$prompt" "$lm_case/prompt.$item"
        check_kept() {
          if [[ "$item" == masked ]]; then
            [[ -L "$prompt" && "$(readlink -- "$prompt")" == /dev/null ]]
          else
            [[ -f "$prompt" && ! -L "$prompt" ]] && cmp -s -- "$lm_case/prompt.$item" "$prompt"
          fi
        }
        # machine_login_is_fresh and shared_login_state_present treat user files as clean, lightXDM's exact file as state.
        # shellcheck disable=SC2016  # Expand arguments in the child shell.
        out="$(env MACHINE_OWNER_FILE="$MACHINE_OWNER_FILE" AUTOLOGIN_DROPIN_DIR="$dropins" OVERRIDE_DIR="$dropins" \
          LOGIN_FILE="$lm_case/no-login" DM_STATE_FILE="$lm_case/no-dm" PAM_KEYRING_STATE="$lm_case/no-kr" \
          PAM_LOGIN_BASE_STATE="$lm_case/no-base" GNOME_SESSION_TYPE_DEST="$lm_case/no-gn" POLKIT_RULE="$lm_case/no-pk" \
          bash -c '
            (source "$1/install.sh" && machine_login_is_fresh 0); f=$?
            (source "$1/uninstall.sh" && shared_login_state_present); s=$?
            printf "%s:%s\n" "$f" "$s"
          ' _ "$REPO_ROOT" 2>&1)"
        [[ "$out" == "0:1" ]] || broken "freshness ($item): $out"

        installer --login-mode autologin --dry-run
        { [[ $rc -eq 0 && "$out" == *"TTY1 prompt drop-in: keep $prompt (not written by lightXDM)"* ]] && check_kept; } ||
          broken "autologin preview ($item)"
        installer --login-mode autologin --non-interactive
        { [[ $rc -eq 0 && -f "$dropin" && ! -s "$busctl_log" ]] && check_kept; } || broken "autologin live ($item)"
        installer --login-mode preset-user --dry-run
        { [[ $rc -eq 0 && "$out" == *"TTY1 prompt drop-in: keep $prompt (not written by lightXDM)"* ]] && check_kept; } ||
          broken "preset-user preview ($item)"
        installer --login-mode preset-user --non-interactive
        { [[ $rc -eq 0 && -f "$dropin" && ! -s "$busctl_log" ]] && check_kept; } || broken "preset-user live ($item)"
        installer --login-mode password --dry-run
        { [[ $rc -eq 0 && "$out" == *"(remove $dropin)"* && "$out" == *"TTY1 prompt drop-in: keep $prompt (not written by lightXDM)"* ]] && check_kept; } ||
          broken "password preview ($item)"
        for json in "" --json; do
          uninstall_run "$REPO_ROOT/uninstall.sh" --dry-run ${json:+"$json"}
          { [[ $rc -eq 0 && "$out" == *"Would keep $prompt (not written by lightXDM)."* ]] && check_kept; } ||
            broken "uninstall preview ($item $json)"
        done
        [[ "$(tr -d ' \n' <<<"$out")" == *'"remove_files":["'"$dropin"'","'"$state/tty1-login"'"],"keep_files":["'"$prompt"'"]'* ]] ||
          broken "uninstall preview json ($item)"
        getty --disable
        { [[ $rc -eq 0 && ! -e "$dropin" && "$out" == *"Keeping $prompt (not written by lightXDM)."* && ! -s "$busctl_log" ]] && check_kept; } ||
          broken "disable ($item)"
        installer --login-mode autologin --non-interactive
        installer --login-mode password --non-interactive
        { [[ $rc -eq 0 && ! -e "$dropin" && ! -s "$busctl_log" ]] && check_kept; } || broken "password live ($item)"
        installer --login-mode autologin --non-interactive
        uninstall_run "$lm_case/sim/uninstall.sh"
        { [[ $rc -eq 0 && ! -e "$dropin" && ! -s "$busctl_log" ]] && check_kept; } || broken "full uninstall ($item)"
      done
      ;;
    alone)
      # A leftover prompt does not block a first install. Uninstall still recognizes it.
      rm -- "$MACHINE_OWNER_FILE"
      tty1_prompt_dropin_text >"$prompt"
      # shellcheck disable=SC2016  # Expand arguments in the child shell.
      out="$(env MACHINE_OWNER_FILE="$MACHINE_OWNER_FILE" AUTOLOGIN_DROPIN_DIR="$dropins" OVERRIDE_DIR="$dropins" \
        LOGIN_FILE="$lm_case/no-login" DM_STATE_FILE="$lm_case/no-dm" PAM_KEYRING_STATE="$lm_case/no-kr" \
        PAM_LOGIN_BASE_STATE="$lm_case/no-base" GNOME_SESSION_TYPE_DEST="$lm_case/no-gn" POLKIT_RULE="$lm_case/no-pk" \
        bash -c '
          (source "$1/install.sh" && machine_login_is_fresh 0); f=$?
          (source "$1/uninstall.sh" && shared_login_state_present); s=$?
          printf "%s:%s\n" "$f" "$s"
        ' _ "$REPO_ROOT" 2>&1)"
      [[ "$out" == "0:0" ]] || broken "freshness (lightxdm copy): $out"
      ;;
    rollback)
      # Failed switch without an old copy (both missing dir and existing empty dir) leaves no prompt drop-in or temp file.
      rmdir -- "$dropins"
      LM_GETTY_EXEC='/usr/bin/agetty --noclear tty1 linux' getty testuser
      [[ $rc -eq 1 && ! -e "$dropins" ]] || broken "rollback missing dir"
      mkdir -p -- "$dropins"
      # shellcheck disable=SC2317,SC2329  # called by the autologin script
      mv() { [[ "${!#}" != "$OVERRIDE_DIR/10-lightxdm-prompt.conf" ]] && command mv "$@"; }
      export -f mv
      getty testuser
      unset -f mv
      [[ $rc -eq 1 && ! -e "$dropin" && ! -e "$prompt" && -z "$(ls -A -- "$dropins")" ]] || broken "rollback prompt mv failure"
      # Failed switch with an old copy puts back both lightxdm-autologin.conf and 10-lightxdm-prompt.conf.
      getty --preset-user testuser
      [[ $rc -eq 0 && -f "$dropin" && -f "$prompt" ]] || broken "seed rollback with old copy"
      cp -a -- "$dropins" "$lm_case/getty.before"
      for item in verify reload; do
        if [[ "$item" == verify ]]; then
          LM_GETTY_EXEC='/usr/bin/agetty --noclear tty1 linux' getty testuser
        else
          LM_GETTY_RELOAD_RC=1 getty testuser
        fi
        { [[ $rc -eq 1 ]] && diff -r --no-dereference -- "$lm_case/getty.before" "$dropins"; } ||
          broken "rollback with old copy ($item)"
      done
      ;;
  esac
)
for lm_prompt_spec in \
  "modes|autologin and preset-user write 10-lightxdm-prompt.conf, password mode does not, and switching keeps one copy" \
  "remove|--disable, --login-mode password and full uninstall remove 10-lightxdm-prompt.conf and restore SetShowStatus silently" \
  "previews|login-mode, install and uninstall previews name 10-lightxdm-prompt.conf and change nothing" \
  "user-owned|a custom or /dev/null 10-lightxdm-prompt.conf stays untouched across modes, removals, previews and freshness checks" \
  "alone|a lone prompt allows a first install and is still recognized by uninstall" \
  "rollback|a failed switch restores 10-lightxdm-prompt.conf to its prior state with and without an old copy"; do
  if output="$(prompt_dropin_case "${lm_prompt_spec%%|*}" 2>&1)"; then
    pass "${lm_prompt_spec#*|}"
  else
    fail "${lm_prompt_spec#*|}: $output"
  fi
done

# Password-less PAM auth rules before the appended keyring line note on --login-mode password --dry-run
# and log WARNING on live --login-mode password while still appending keyring lines; optional rules print nothing.
lm_passwordless_case() (
  local mode="$1" original="$lm_case" lm_case="$TMP_DIR/login-mode-passwordless-$1"
  local pam="$lm_case/etc/pam.d" record_dir="$lm_case/etc/lightxdm" dropins="$lm_case/getty.d"
  local choices="$lm_case/home/.local/state/lightxdm/install-choices"
  local lm_sudo_log="$lm_case/sudo.log"
  local want_msg="" out="" opt_out="" rc=0 opt_rc=0
  mkdir -p "$pam" "$record_dir" "$dropins" "${choices%/*}" "$lm_case/systemd_run"
  ln -s "$original/sim" "$lm_case/sim"
  ln -s "$original/bin" "$lm_case/bin"
  printf 'de=xfce\nno_packages=1\nno_keyring=1\n' >"$choices"
  printf '#%%PAM-1.0\nauth       include      system-local-login\nsession    include      system-local-login\n' >"$pam/login"
  cp "$pam/login" "$pam/login.lightxdm.bak"
  printf '[Service]\nExecStart=\nExecStart=-/usr/bin/agetty --autologin testuser tty1\n' >"$dropins/lightxdm-autologin.conf"
  printf '#%%PAM-1.0\nauth sufficient pam_fprintd.so\nauth required pam_unix.so\n' >"$pam/system-local-login"
  want_msg="$pam/system-local-login: pam_fprintd.so (sufficient) can finish TTY1 login before pam_gnome_keyring.so gets the password; type the password at TTY1 to unlock it"
  : >"$lm_sudo_log"

  if [[ "$mode" == preview ]]; then
    out="$(run_lm_sim_cmd --login-mode password --dry-run 2>&1)" || rc=$?
    if [[ $rc -ne 0 || -s "$lm_sudo_log" || "$out" != *"  note: $want_msg"* ||
      ! -f "$dropins/lightxdm-autologin.conf" ]] ||
      grep -q 'pam_gnome_keyring\.so' "$pam/login"; then
      echo "sufficient dry-run failed (rc=$rc): $out"
      return 1
    fi
    printf '#%%PAM-1.0\nauth optional pam_fprintd.so\nauth required pam_unix.so\n' >"$pam/system-local-login"
    opt_out="$(run_lm_sim_cmd --login-mode password --dry-run 2>&1)" || opt_rc=$?
    if [[ $opt_rc -ne 0 || -s "$lm_sudo_log" ||
      "$opt_out" != *"$PAM_GNOME_KEYRING_AUTH"* ||
      "$opt_out" == *"can finish TTY1 login before"* || "$opt_out" == *"pam_fprintd.so"* ]]; then
      echo "optional dry-run failed (rc=$opt_rc): $opt_out"
      return 1
    fi
    return 0
  fi

  out="$(run_lm_sim_cmd --login-mode password --non-interactive 2>&1)" || rc=$?
  if [[ $rc -ne 0 || "$out" != *"WARNING: $want_msg."* ||
    -e "$dropins/lightxdm-autologin.conf" ||
    "$(cat "$record_dir/pam-keyring" 2>/dev/null || true)" != "gnome" ]] ||
    ! grep -Fxq -- "$PAM_GNOME_KEYRING_AUTH" "$pam/login" ||
    ! grep -Fxq -- "$PAM_GNOME_KEYRING_SESSION" "$pam/login"; then
    echo "sufficient live failed (rc=$rc): $out"
    return 1
  fi
  cp "$pam/login.lightxdm.bak" "$pam/login"
  rm -f "$record_dir/pam-keyring"
  printf 'de=xfce\nno_packages=1\nno_keyring=1\n' >"$choices"
  printf '[Service]\nExecStart=\nExecStart=-/usr/bin/agetty --autologin testuser tty1\n' >"$dropins/lightxdm-autologin.conf"
  printf '#%%PAM-1.0\nauth optional pam_fprintd.so\nauth required pam_unix.so\n' >"$pam/system-local-login"
  opt_out="$(run_lm_sim_cmd --login-mode password --non-interactive 2>&1)" || opt_rc=$?
  if [[ $opt_rc -ne 0 ||
    "$opt_out" == *"can finish TTY1 login before"* || "$opt_out" == *"pam_fprintd.so"* ||
    -e "$dropins/lightxdm-autologin.conf" ]] ||
    ! grep -Fxq -- "$PAM_GNOME_KEYRING_AUTH" "$pam/login" ||
    ! grep -Fxq -- "$PAM_GNOME_KEYRING_SESSION" "$pam/login"; then
    echo "optional live failed (rc=$opt_rc): $opt_out"
    return 1
  fi
)
if lm_pwless_out="$(lm_passwordless_case preview 2>&1)"; then
  pass "--login-mode password --dry-run notes sufficient pam_fprintd.so (lib/pam.sh preview passwordless_hit block) and skips optional"
else
  fail "--login-mode password --dry-run (lib/pam.sh preview passwordless_hit block): $lm_pwless_out"
fi
if lm_pwless_out="$(lm_passwordless_case live 2>&1)"; then
  pass "--login-mode password warns on sufficient pam_fprintd.so while appending keyring lines (lib/pam.sh live passwordless_hit block) and skips optional"
else
  fail "--login-mode password live (lib/pam.sh live passwordless_hit block): $lm_pwless_out"
fi

# A non-regular PAM backup (directory or FIFO) or an unwritable PAM directory stops a live
# --login-mode password keyring switch before invoking --disable, reloading systemd, changing PAM
# or updating choices; preview stays sudo-free, and legacy backup and --no-keyring cleanup keep working.
lm_backup_blocker_case() (
  local kind="$1" original="$lm_case" lm_case="$TMP_DIR/login-mode-backup-blocker-$1"
  local pam="$lm_case/etc/pam.d" record_dir="$lm_case/etc/lightxdm" dropins="$lm_case/getty.d"
  local choices="$lm_case/home/.local/state/lightxdm/install-choices"
  local lm_sudo_log="$lm_case/sudo.log" sysctl_log="$lm_case/systemctl.log"
  local out="" rc=0 dry_out="" dry_rc=0
  mkdir -p "$pam" "$record_dir" "$dropins" "${choices%/*}" "$lm_case/systemd_run"
  trap 'chmod 755 -- "$pam" 2>/dev/null || true' EXIT
  ln -s "$original/sim" "$lm_case/sim"
  ln -s "$original/bin" "$lm_case/bin"
  printf '#%%PAM-1.0\nauth       include      system-local-login\nsession    include      system-local-login\n' >"$pam/login"
  printf '[Service]\nExecStart=\nExecStart=-/usr/bin/agetty --autologin testuser tty1\n' >"$dropins/lightxdm-autologin.conf"
  printf 'de=xfce\nno_packages=1\nno_keyring=1\n' >"$choices"
  cp -- "$pam/login" "$lm_case/login.before"
  cp -- "$dropins/lightxdm-autologin.conf" "$lm_case/override.before"
  cp -- "$choices" "$lm_case/choices.before"

  case "$kind" in
    dir)
      mkdir "$pam/login.lightxdm.bak"
      ;;
    fifo)
      mkfifo "$pam/login.lightxdm.bak"
      ;;
    readonly-pam-dir | readonly-kwallet-removal)
      cp -- "$pam/login" "$pam/login.lightxdm.bak"
      if [[ "$kind" == readonly-kwallet-removal ]]; then
        printf '%s\n' "$PAM_GNOME_KEYRING_AUTH" "$PAM_GNOME_KEYRING_SESSION" \
          "$PAM_KWALLET_AUTH" "$PAM_KWALLET_SESSION" >>"$pam/login"
        cp -- "$pam/login" "$lm_case/login.before"
      fi
      chmod 555 "$pam"
      ;;
    legacy)
      printf 'de=plasma\nno_packages=1\nno_keyring=1\n' >"$choices"
      cp -- "$pam/login" "$pam/login.lightxde.bak.1700000000"
      printf '%s\n%s\n' "$PAM_GNOME_KEYRING_AUTH" "$PAM_GNOME_KEYRING_SESSION" >>"$pam/login"
      : >"$lm_sudo_log"
      : >"$sysctl_log"
      dry_out="$(LM_SYSCTL_LOG="$sysctl_log" run_lm_sim_cmd --login-mode password --dry-run 2>&1)" || dry_rc=$?
      if [[ $dry_rc -ne 0 || -s "$lm_sudo_log" || ! -f "$pam/login.lightxde.bak.1700000000" ||
        -e "$pam/login.lightxdm.bak" || "$dry_out" != *"$PAM_KWALLET_AUTH"* ]]; then
        echo "legacy preview failed (rc=$dry_rc sudo=$(cat "$lm_sudo_log") out=$dry_out)"
        return 1
      fi
      : >"$lm_sudo_log"
      : >"$sysctl_log"
      out="$(LM_SYSCTL_LOG="$sysctl_log" run_lm_sim_cmd --login-mode password --non-interactive 2>&1)" || rc=$?
      if [[ $rc -ne 0 || -e "$dropins/lightxdm-autologin.conf" || -e "$pam/login.lightxde.bak.1700000000" ||
        ! -f "$pam/login.lightxdm.bak" || "$(cat "$record_dir/pam-keyring" 2>/dev/null || true)" != "kwallet" ||
        "$(cat "$choices" 2>/dev/null || true)" != $'de=plasma\nno_packages=1\nkeyring=kwallet\nno_keyring=0' ]] ||
        ! cmp -s -- "$pam/login.lightxdm.bak" "$lm_case/login.before" ||
        grep -Fq 'pam_gnome_keyring.so' "$pam/login" ||
        ! grep -Fxq -- "$PAM_KWALLET_AUTH" "$pam/login" ||
        ! grep -Fxq -- "$PAM_KWALLET_SESSION" "$pam/login"; then
        echo "legacy live failed (rc=$rc choices=$(cat "$choices" 2>&1) out=$out pam=$(cat "$pam/login"))"
        return 1
      fi
      return 0
      ;;
    no-keyring-dir)
      mkdir "$pam/login.lightxdm.bak"
      printf 'gnome\n' >"$record_dir/pam-keyring"
      : >"$lm_sudo_log"
      : >"$sysctl_log"
      dry_out="$(LM_SYSCTL_LOG="$sysctl_log" run_lm_sim_cmd --login-mode password --no-keyring --dry-run 2>&1)" || dry_rc=$?
      if [[ $dry_rc -ne 0 || -s "$lm_sudo_log" || ! -f "$dropins/lightxdm-autologin.conf" ||
        "$dry_out" != *"PAM keyring: skipped (--no-keyring)"* ]]; then
        echo "no-keyring preview failed (rc=$dry_rc sudo=$(cat "$lm_sudo_log") out=$dry_out)"
        return 1
      fi
      : >"$lm_sudo_log"
      : >"$sysctl_log"
      out="$(LM_SYSCTL_LOG="$sysctl_log" run_lm_sim_cmd --login-mode password --no-keyring --non-interactive 2>&1)" || rc=$?
      if [[ $rc -ne 0 || -e "$dropins/lightxdm-autologin.conf" || -e "$record_dir/pam-keyring" ||
        ! -d "$pam/login.lightxdm.bak" || "$out" != *"Login mode switched to password login without PAM keyring unlock (--no-keyring)"* ]] ||
        ! cmp -s -- "$pam/login" "$lm_case/login.before" ||
        ! cmp -s -- "$choices" "$lm_case/choices.before"; then
        echo "no-keyring live failed (rc=$rc out=$out)"
        return 1
      fi
      return 0
      ;;
  esac

  : >"$lm_sudo_log"
  : >"$sysctl_log"
  dry_out="$(LM_SYSCTL_LOG="$sysctl_log" run_lm_sim_cmd --login-mode password --dry-run 2>&1)" || dry_rc=$?
  if [[ -s "$lm_sudo_log" ]] ||
    grep -Fq -- 'daemon-reload' "$sysctl_log" ||
    ! cmp -s -- "$dropins/lightxdm-autologin.conf" "$lm_case/override.before" ||
    ! cmp -s -- "$pam/login" "$lm_case/login.before" ||
    ! cmp -s -- "$choices" "$lm_case/choices.before"; then
    echo "$kind preview touched state or sudo (rc=$dry_rc sudo=$(cat "$lm_sudo_log") sysctl=$(cat "$sysctl_log") out=$dry_out)"
    return 1
  fi
  if [[ "$kind" == readonly-* ]]; then
    if [[ $dry_rc -ne 0 ]]; then
      echo "$kind preview failed (rc=$dry_rc out=$dry_out)"
      return 1
    fi
  elif [[ $dry_rc -eq 0 || "$dry_out" != *"Could not read $pam/login.lightxdm.bak"* ]]; then
    echo "$kind preview unexpected result (rc=$dry_rc out=$dry_out)"
    return 1
  fi

  : >"$lm_sudo_log"
  : >"$sysctl_log"
  out="$(LM_SYSCTL_LOG="$sysctl_log" run_lm_sim_cmd --login-mode password --non-interactive 2>&1)" || rc=$?
  chmod 755 -- "$pam" 2>/dev/null || true
  if [[ $rc -eq 0 || "$out" == *"Login mode switched"* || "$out" == *"Autologin disabled."* ||
    "$out" == *"Removing autologin drop-in"* || -e "$record_dir/pam-keyring" ]] ||
    grep -Fq -- '--disable' "$lm_sudo_log" ||
    grep -Fq -- 'enable-autologin.sh' "$lm_sudo_log" ||
    grep -Eq -- 'daemon-reload|^systemctl show' "$sysctl_log" ||
    ! cmp -s -- "$dropins/lightxdm-autologin.conf" "$lm_case/override.before" ||
    ! cmp -s -- "$pam/login" "$lm_case/login.before" ||
    ! cmp -s -- "$choices" "$lm_case/choices.before"; then
    echo "$kind live mutated or ran disable (rc=$rc sudo=$(cat "$lm_sudo_log") sysctl=$(cat "$sysctl_log") out=$out)"
    return 1
  fi
  case "$kind" in
    dir)
      [[ -d "$pam/login.lightxdm.bak" && "$out" == *"$pam/login.lightxdm.bak must be a readable regular file before changing $pam/login"* ]] || {
        echo "dir unexpected output/state (out=$out)"
        return 1
      }
      ;;
    fifo)
      [[ -p "$pam/login.lightxdm.bak" && "$out" == *"$pam/login.lightxdm.bak must be a readable regular file before changing $pam/login"* ]] || {
        echo "fifo unexpected output/state (out=$out)"
        return 1
      }
      ;;
    readonly-*)
      [[ $rc -eq 1 && "$out" == *"Cannot write to $pam"* ]] || {
        echo "$kind unexpected output (rc=$rc out=$out)"
        return 1
      }
      ;;
  esac
)
lm_backup_kinds=(dir fifo legacy no-keyring-dir)
[[ $EUID -eq 0 ]] || lm_backup_kinds+=(readonly-pam-dir readonly-kwallet-removal)
for lm_backup_kind in "${lm_backup_kinds[@]}"; do
  if lm_backup_out="$(lm_backup_blocker_case "$lm_backup_kind" 2>&1)"; then
    pass "--login-mode password PAM backup/edit-dir precheck ($lm_backup_kind)"
  else
    fail "--login-mode password PAM backup/edit-dir precheck ($lm_backup_kind): $lm_backup_out"
  fi
done

# Apply each guided password choice with the real login-mode helpers in the fixture.
cp "$REPO_ROOT/dotfiles"/{.bash_profile,.xinitrc-xfce,.xinitrc-i3,.gpg-agent-gnome,lightxdm-gpg-agent-tty.desktop} "$lm_case/sim/dotfiles/"
lm_login="$lm_case/etc/pam.d/login"
lm_record="$lm_case/etc/lightxdm/pam-keyring"
lm_override="$lm_case/getty.d/lightxdm-autologin.conf"
printf 'auth       include      system-local-login\nsession    include      system-local-login\n' >"$lm_case/stock-login"
cp "$lm_case/stock-login" "$lm_login"
cp "$lm_case/stock-login" "$lm_login.lightxdm.bak"
guided_missing_desktops="$(printf '%s\n' "${de_pkg_specs[@]}" | cut -d'|' -f2 | paste -sd ' ')"
for guided_policy in 'xfce 3 gnome' 'xfce 4 none' 'fakewm 4 kwallet' 'fakewm 3 gnome' 'fakewm 5 none'; do
  read -r guided_de guided_choice guided_backend <<<"$guided_policy"
  guided_pick=4 guided_sessions="$guided_case/empty_sess"
  if [[ "$guided_de" == fakewm ]]; then
    guided_pick=1 guided_sessions="$guided_case/x11_sess"
  fi
  printf '[Service]\nExecStart=\nExecStart=-/usr/bin/agetty --autologin testuser tty1\n' >"$lm_override"
  cp "$lm_case/stock-login" "$lm_case/expected-login"
  guided_no_keyring=0
  case "$guided_backend" in
    gnome) printf '%s\n' "$PAM_GNOME_KEYRING_AUTH" "$PAM_GNOME_KEYRING_SESSION" >>"$lm_case/expected-login" ;;
    kwallet) printf '%s\n' "$PAM_KWALLET_AUTH" "$PAM_KWALLET_SESSION" >>"$lm_case/expected-login" ;;
    none) guided_no_keyring=1 ;;
  esac
  guided_pw_rc=0
  guided_pw_out="$(printf '%s\n' "$guided_pick" "$guided_choice" y |
    STUB_PACMAN_MISSING="$guided_missing_desktops" SESSION_ROOT="$guided_sessions" run_lm_sim_cmd --guided 2>&1)" || guided_pw_rc=$?
  if [[ $guided_pw_rc -eq 0 && "$guided_pw_out" == *"TTY1 autologin: disable ($lm_override)"* && ! -e "$lm_override" &&
    ( ( $guided_no_keyring -eq 1 && ! -e "$lm_record" ) ||
      ( $guided_no_keyring -eq 0 && "$(cat "$lm_record" 2>/dev/null)" == "$guided_backend" ) ) ]] &&
    grep -Eq '^Equivalent command: .* --password-login$' <<<"$guided_pw_out" &&
    cmp -s "$lm_login" "$lm_case/expected-login" &&
    grep -Fxq "de=$guided_de" "$lm_choices" && grep -Fxq "no_keyring=$guided_no_keyring" "$lm_choices"; then
    pass "guided password login for $guided_de previews and removes managed autologin with keyring=$guided_backend"
  else
    fail "guided password login for $guided_de with keyring=$guided_backend (rc=$guided_pw_rc, output=$guided_pw_out)"
  fi
done

# The managed drop-in can disappear while another effective getty command still bypasses the password prompt.
cp "$lm_choices" "$lm_case/choices.before"
cp "$lm_login" "$lm_case/login.before"
guided_pw_rc=0
guided_pw_out="$(printf '4\n3\ny\n' | LM_GETTY_EXEC='/usr/bin/agetty --autologin admin tty1' \
  STUB_PACMAN_MISSING="$guided_missing_desktops" SESSION_ROOT="$guided_case/empty_sess" run_lm_sim_cmd --guided 2>&1)" || guided_pw_rc=$?
# The preview names the same command, so the refusal of the install itself is looked for after it.
if [[ $guided_pw_rc -ne 0 && "$guided_pw_out" == *"=> Running: "*"still enables autologin"* && "$guided_pw_out" != *"install complete!"* ]] &&
  cmp -s "$lm_choices" "$lm_case/choices.before" && cmp -s "$lm_login" "$lm_case/login.before"; then
  pass "guided password login checks the effective getty before changing PAM or saving choices"
else
  fail "guided password login with effective autologin (rc=$guided_pw_rc, output=$guided_pw_out)"
fi

# The wizard's own preview says so before it asks.
: >"$lm_sudo_log"
guided_pw_rc=0
guided_pw_out="$(printf '4\n3\n' | LM_GETTY_EXEC='/usr/bin/agetty --login-program /usr/local/bin/tty-login --noclear tty1 linux' \
  LM_GETTY_DROPINS="$lm_case/getty.d/own.conf" STUB_PACMAN_MISSING="$guided_missing_desktops" SESSION_ROOT="$guided_case/empty_sess" \
  run_lm_sim_cmd --guided --dry-run 2>&1)" || guided_pw_rc=$?
if [[ $guided_pw_rc -eq 0 && ! -s "$lm_sudo_log" && "$guided_pw_out" == *"--password-login"* &&
  "$guided_pw_out" == *$'\nTTY1 password login: the live run would stop here\nError: Cannot verify TTY1 password login '*"$lm_case/getty.d/own.conf"* ]]; then
  pass "guided password login preview names a getty drop-in that would stop the install"
else
  fail "guided password login preview with an own getty drop-in (rc=$guided_pw_rc, sudo=$(cat "$lm_sudo_log"), output=$guided_pw_out)"
fi

# --dotfile-updates <diff|accept|dismiss|interactive>: option validation, diff, dry-run, accept, dismiss, interactive, and safety checks
du_case="$TMP_DIR/dotfile_updates"
mkdir -p "$du_case/home/.config/autostart" "$du_case/home/.local/state/lightxdm" "$du_case/nodiff_bin"
du_ok=1
du_report=""

run_du_cmd() {
  env -u SUDO_USER \
    HOME="$du_case/home" \
    USER="testuser" \
    XDG_STATE_HOME="$du_case/home/.local/state" \
    bash "$REPO_ROOT/install.sh" "$@"
}

for bad_du in \
  "--dotfile-updates" \
  "--dotfile-updates bogus" \
  "--dotfile-updates --dry-run" \
  "--dotfile-updates diff --de xfce" \
  "--dotfile-updates accept --json" \
  "--dotfile-updates accept --non-interactive" \
  "--dotfile-updates accept --login-mode password" \
  "--status --dotfile-updates diff"; do
  read -r -a bad_du_argv <<<"$bad_du"
  set +e
  bad_du_out="$(run_du_cmd "${bad_du_argv[@]}" 2>&1)"
  bad_du_rc=$?
  set -e
  if [[ $bad_du_rc -eq 0 ]]; then
    du_ok=0
    du_report+=" [bad_combo($bad_du) rc=$bad_du_rc out=$bad_du_out]"
  fi
done

# Empty state
set +e
du_empty_out="$(run_du_cmd --dotfile-updates diff 2>&1)"
du_empty_rc=$?
set -e
if [[ $du_empty_rc -ne 0 || "$du_empty_out" != *"No pending *.lightxdm-new dotfile updates found."* ]]; then
  du_ok=0
  du_report+=" [empty rc=$du_empty_rc out=$du_empty_out]"
fi

for du_launcher in .xinitrc .wayland-session; do
  du_launcher_case="$du_case/command-$du_launcher"
  du_target="$du_launcher_case/home/$du_launcher"
  du_waiting="$du_target.lightxdm-new"
  du_program=i3
  [[ "$du_launcher" != .wayland-session ]] || du_program=sway
  mkdir -p "${du_target%/*}"
  printf '#!/bin/bash\nexec %s\n' "$du_program" >"$du_target"
  chmod 755 "$du_target"
  printf '#!/bin/bash\n\n  # No session command\n' >"$du_waiting"
  for du_mode in dry-run live; do
    du_args=(--dotfile-updates accept)
    [[ "$du_mode" != dry-run ]] || du_args+=(--dry-run)
    du_rc=0
    du_out="$(du_case="$du_launcher_case" run_du_cmd "${du_args[@]}" 2>&1)" || du_rc=$?
    if [[ $du_rc -eq 1 && "$du_out" == *"No session command in $du_waiting."* &&
      "$du_out" != *"Would adopt"* && ! -e "$du_target.lightxdm-edited" ]] &&
      cmp -s "$du_target" <(printf '#!/bin/bash\nexec %s\n' "$du_program") &&
      cmp -s "$du_waiting" <(printf '#!/bin/bash\n\n  # No session command\n'); then
      pass "dotfile adoption refuses a comment-only $du_launcher update ($du_mode)"
    else
      fail "dotfile adoption of comment-only $du_launcher ($du_mode, rc=$du_rc, output=$du_out)"
    fi
  done

  printf '#!/bin/bash\nexec /usr/bin/gnome-session\n' >"$du_waiting"
  du_error="Missing command: /usr/bin/gnome-session."
  if [[ "$du_launcher" == .wayland-session ]]; then
    du_error="Missing command: /usr/bin/gnome-session (normally provided by gnome-session)"
  fi
  for du_mode in dry-run live; do
    du_args=(--dotfile-updates accept)
    [[ "$du_mode" != dry-run ]] || du_args+=(--dry-run)
    du_rc=0
    du_out="$(SESSION_ROOT="$du_launcher_case" du_case="$du_launcher_case" run_du_cmd "${du_args[@]}" 2>&1)" || du_rc=$?
    if [[ $du_rc -eq 1 && "$du_out" == *"$du_error"* && "$du_out" != *"Would adopt"* &&
      -f "$du_waiting" && ! -e "$du_target.lightxdm-edited" ]] &&
      cmp -s "$du_target" <(printf '#!/bin/bash\nexec %s\n' "$du_program"); then
      pass "dotfile adoption refuses a missing command in $du_launcher ($du_mode)"
    else
      fail "dotfile adoption of $du_launcher with a missing command ($du_mode, rc=$du_rc, output=$du_out)"
    fi
  done

  cat >"$du_waiting" <<'EOF'
#!/bin/bash
case $session in
  gnome)
    exec /usr/bin/gnome-session ;;
  other)
    exec /missing-session ;;
esac
EOF
  du_branches="$(<"$du_waiting")"
  if du_out="$(du_case="$du_launcher_case" run_du_cmd --dotfile-updates accept 2>&1)" &&
    [[ ! -e "$du_waiting" && "$(<"$du_target")" == "$du_branches" ]]; then
    pass "dotfile adoption accepts $du_launcher with a missing command in an optional case branch"
  else
    fail "dotfile adoption of $du_launcher with an optional case branch (output=$du_out)"
  fi
done

# Setup edited dotfiles + pending .lightxdm-new files
printf '#!/bin/bash\n# user edited xinitrc\nexec i3\n' >"$du_case/home/.xinitrc"
printf '# original xinitrc\n' >"$du_case/home/.xinitrc.lightxdm.bak"
printf '#!/bin/bash\n# new xinitrc template\nexec i3\n' >"$du_case/home/.xinitrc.lightxdm-new"
printf '# user gpg\n' >"$du_case/home/.gpg-agent-gnome"
printf '# new gpg\n' >"$du_case/home/.gpg-agent-gnome.lightxdm-new"
printf '[Desktop Entry]\nName=new\n' >"$du_case/home/.config/autostart/lightxdm-gpg-agent-tty.desktop.lightxdm-new"

set +e
du_diff_out="$(run_du_cmd --dotfile-updates diff 2>&1)"
du_diff_rc=$?
set -e
if [[ $du_diff_rc -ne 0 ||
  "$du_diff_out" != *"+# new xinitrc template"* ||
  "$du_diff_out" != *"current file missing"* ||
  ! -f "$du_case/home/.xinitrc.lightxdm-new" ]]; then
  du_ok=0
  du_report+=" [diff rc=$du_diff_rc out=$du_diff_out]"
fi

# Fallback when diff binary is unavailable
for tool in env bash cat chmod dirname grep id mkdir mktemp mv readlink rm sed sha256sum stat tr; do
  if command -v "$tool" >/dev/null 2>&1; then
    ln -sf "$(command -v "$tool")" "$du_case/nodiff_bin/$tool"
  fi
done
set +e
du_nodiff_out="$(PATH="$du_case/nodiff_bin" run_du_cmd --dotfile-updates diff 2>&1)"
du_nodiff_rc=$?
set -e
if [[ $du_nodiff_rc -ne 0 || "$du_nodiff_out" != *"differs from current file; diff unavailable"* ]]; then
  du_ok=0
  du_report+=" [nodiff rc=$du_nodiff_rc out=$du_nodiff_out]"
fi

# Accept --dry-run leaves everything untouched
set +e
du_acc_dry_out="$(run_du_cmd --dotfile-updates accept --dry-run 2>&1)"
du_acc_dry_rc=$?
set -e
if [[ $du_acc_dry_rc -ne 0 ||
  "$du_acc_dry_out" != *"Would adopt $du_case/home/.xinitrc.lightxdm-new"* ||
  -e "$du_case/home/.xinitrc.lightxdm-edited" ||
  ! -f "$du_case/home/.xinitrc.lightxdm-new" ]]; then
  du_ok=0
  du_report+=" [accept-dry rc=$du_acc_dry_rc out=$du_acc_dry_out]"
fi

# Bad bash syntax in .xinitrc.lightxdm-new aborts that file without clobbering .xinitrc
printf '#!/bin/bash\nif true; then\n' >"$du_case/home/.xinitrc.lightxdm-new"
set +e
du_bad_syn_out="$(run_du_cmd --dotfile-updates accept 2>&1)"
du_bad_syn_rc=$?
set -e
if [[ $du_bad_syn_rc -eq 0 ||
  "$du_bad_syn_out" != *"Invalid Bash syntax"* ||
  "$(cat "$du_case/home/.xinitrc")" != *"# user edited xinitrc"* ||
  ! -f "$du_case/home/.xinitrc.lightxdm-new" ]]; then
  du_ok=0
  du_report+=" [bad-syntax rc=$du_bad_syn_rc out=$du_bad_syn_out]"
fi

# A sourced ~/.bash_profile has no shebang; bad syntax in its .lightxdm-new still aborts the adoption
du_profile_before="$(cat "$du_case/home/.bash_profile" 2>/dev/null || true)"
printf '# shellcheck shell=bash\nif true; then\n' >"$du_case/home/.bash_profile.lightxdm-new"
set +e
du_bad_prof_out="$(run_du_cmd --dotfile-updates accept 2>&1)"
du_bad_prof_rc=$?
set -e
if [[ $du_bad_prof_rc -eq 0 ||
  "$du_bad_prof_out" != *"Invalid Bash syntax in $du_case/home/.bash_profile.lightxdm-new"* ||
  "$(cat "$du_case/home/.bash_profile" 2>/dev/null || true)" != "$du_profile_before" ]]; then
  du_ok=0
  du_report+=" [bad-profile-syntax rc=$du_bad_prof_rc out=$du_bad_prof_out]"
fi
rm -f "$du_case/home/.bash_profile.lightxdm-new"

# Live accept preserves .lightxdm-edited, sets exact modes (755/744/644), updates installed-dotfiles, and removes .lightxdm-new
cp "$REPO_ROOT/dotfiles/.xinitrc-i3" "$du_case/home/.xinitrc.lightxdm-new"
cp "$REPO_ROOT/dotfiles/.gpg-agent-gnome" "$du_case/home/.gpg-agent-gnome.lightxdm-new"
cp "$REPO_ROOT/dotfiles/lightxdm-gpg-agent-tty.desktop" "$du_case/home/$gpg_tty_entry.lightxdm-new"

du_unlink="$du_case/unlink"
du_x="$du_unlink/home/.xinitrc" du_gpg="$du_unlink/home/.gpg-agent-gnome"
du_record="$du_unlink/home/.local/state/lightxdm/installed-dotfiles"
mkdir -p "$du_unlink/bin" "${du_record%/*}"
cp -- "$du_case/home"/{.xinitrc,.xinitrc.lightxdm-new,.gpg-agent-gnome.lightxdm-new} "$du_unlink/home/"
du_old="$(sha256sum <"$REPO_ROOT/dotfiles/.xinitrc-xfce")"
printf '%s  .xinitrc\n' "${du_old%% *}" >"$du_record"
cat >"$du_unlink/bin/rm" <<'EOF'
#!/bin/bash
[[ "${!#}" != "$HOME/.xinitrc.lightxdm-new" ]] || exit 1
exec /usr/bin/rm "$@"
EOF
chmod +x "$du_unlink/bin/rm"
du_rc=0
du_out="$(du_case="$du_unlink" PATH="$du_unlink/bin:$PATH" run_du_cmd --dotfile-updates accept 2>&1)" || du_rc=$?
if [[ $du_rc -ne 1 || "$du_out" == *"Adopted $du_x.lightxdm-new"* ||
  "$(grep -F '  .xinitrc' "$du_record")" != "${du_old%% *}  .xinitrc" || -e "$du_gpg.lightxdm-new" ]] ||
  ! cmp -s "$du_x" "$REPO_ROOT/dotfiles/.xinitrc-i3" || ! cmp -s "$du_x" "$du_x.lightxdm-new" ||
  ! cmp -s "$du_x.lightxdm-edited" "$du_case/home/.xinitrc" || ! cmp -s "$du_gpg" "$REPO_ROOT/dotfiles/.gpg-agent-gnome"; then
  du_ok=0
  du_report+=" [failed removal of pending .xinitrc after adoption rc=$du_rc out=$du_out]"
fi

set +e
du_acc_out="$(run_du_cmd --dotfile-updates accept 2>&1)"
du_acc_rc=$?
set -e
du_rec_file="$du_case/home/.local/state/lightxdm/installed-dotfiles"
if [[ $du_acc_rc -ne 0 ||
  -e "$du_case/home/.xinitrc.lightxdm-new" ||
  -e "$du_case/home/.gpg-agent-gnome.lightxdm-new" ||
  -e "$du_case/home/.config/autostart/lightxdm-gpg-agent-tty.desktop.lightxdm-new" ||
  "$(cat "$du_case/home/.xinitrc")" != "$(cat "$REPO_ROOT/dotfiles/.xinitrc-i3")" ||
  "$(cat "$du_case/home/.xinitrc.lightxdm-edited")" != *"# user edited xinitrc"* ||
  "$(stat -c %a "$du_case/home/.xinitrc")" != "755" ||
  "$(stat -c %a "$du_case/home/.gpg-agent-gnome")" != "744" ||
  "$(stat -c %a "$du_case/home/.config/autostart/lightxdm-gpg-agent-tty.desktop")" != "644" ||
  ! -f "$du_rec_file" ]] ||
  ! grep -Fq "  .xinitrc" "$du_rec_file" ||
  ! grep -Fq "  .gpg-agent-gnome" "$du_rec_file"; then
  du_ok=0
  du_report+=" [accept-live rc=$du_acc_rc out=$du_acc_out]"
fi

# A waiting update closed to group and others stays closed when it is accepted.
printf '#!/bin/bash\n# private template\nexec i3\n' >"$du_case/home/.xinitrc.lightxdm-new"
chmod 700 "$du_case/home/.xinitrc.lightxdm-new"
du_priv_rc=0
du_priv_out="$(run_du_cmd --dotfile-updates accept 2>&1)" || du_priv_rc=$?
if [[ $du_priv_rc -ne 0 || "$du_priv_out" != *"(mode 700)"* || "$(stat -c %a "$du_case/home/.xinitrc")" != 700 ]] ||
  ! grep -Fxq '# private template' "$du_case/home/.xinitrc"; then
  du_ok=0
  du_report+=" [accept-private rc=$du_priv_rc out=$du_priv_out]"
fi

# Dismiss --dry-run and live dismiss. People merge into the waiting file: one with text of their own is saved first, and
# stays when that fails.
printf '# custom bp\n' >"$du_case/home/.bash_profile"
du_dis_new="$du_case/home/.bash_profile.lightxdm-new"
printf '# new bp\n' >"$du_dis_new"
mkdir -p "$du_case/nocp_bin"
printf '#!/bin/sh\nexit 1\n' >"$du_case/nocp_bin/cp"
chmod +x "$du_case/nocp_bin/cp"
set +e
du_dis_dry_out="$(run_du_cmd --dotfile-updates dismiss --dry-run 2>&1)"
du_dis_dry_rc=$?
set -e
if [[ $du_dis_dry_rc -ne 0 || "$du_dis_dry_out" != *"Would dismiss $du_dis_new"* ||
  "$du_dis_dry_out" != *"Save edited $du_dis_new to $du_dis_new.lightxdm-edited"* || -e "$du_dis_new.lightxdm-edited" ||
  ! -f "$du_dis_new" ]]; then
  du_ok=0
  du_report+=" [dismiss-dry rc=$du_dis_dry_rc out=$du_dis_dry_out]"
fi

du_dis_rc=0
du_dis_out="$(PATH="$du_case/nocp_bin:$PATH" run_du_cmd --dotfile-updates dismiss 2>&1)" || du_dis_rc=$?
if [[ $du_dis_rc -eq 0 || ! -f "$du_dis_new" || "$(<"$du_dis_new")" != '# new bp' || -e "$du_dis_new.lightxdm-edited" ||
  "$du_dis_out" != *"could not save your own text in $du_dis_new; it stays as it was."* ]]; then
  du_ok=0
  du_report+=" [dismiss-unsaved rc=$du_dis_rc out=$du_dis_out]"
fi

# A second dismiss at the same moment finds the file saved and removed: that copy stays.
cat >"$du_case/nocp_bin/cp" <<'EOF'
#!/bin/sh
for arg; do from=$to to=$arg; done
/usr/bin/cp -- "$from" "$to" && /usr/bin/rm -- "$from"
exit 1
EOF
du_dis_rc=0
du_dis_out="$(PATH="$du_case/nocp_bin:$PATH" run_du_cmd --dotfile-updates dismiss 2>&1)" || du_dis_rc=$?
if [[ $du_dis_rc -eq 0 || -e "$du_dis_new" || ! -f "$du_dis_new.lightxdm-edited" ||
  "$(<"$du_dis_new.lightxdm-edited")" != '# new bp' ]]; then
  du_ok=0
  du_report+=" [dismiss-twice rc=$du_dis_rc out=$du_dis_out]"
fi
rm -f -- "$du_dis_new.lightxdm-edited"
printf '# new bp\n' >"$du_dis_new"

set +e
du_dis_out="$(run_du_cmd --dotfile-updates dismiss 2>&1)"
du_dis_rc=$?
set -e
if [[ $du_dis_rc -ne 0 || -e "$du_dis_new" || ! -f "$du_dis_new.lightxdm-edited" ||
  "$(<"$du_dis_new.lightxdm-edited")" != '# new bp' || "$(cat "$du_case/home/.bash_profile")" != "# custom bp" ]]; then
  du_ok=0
  du_report+=" [dismiss-live rc=$du_dis_rc out=$du_dis_out]"
fi

# Interactive mode: [a]ccept, [d]ismiss, [s]kip, [q]uit + dry-run. Older versions asked for adopt and keep.
printf '# bp v1\n' >"$du_case/home/.bash_profile"
printf '# bp v2\n' >"$du_case/home/.bash_profile.lightxdm-new"
printf '#!/bin/bash\nexec sway\n' >"$du_case/home/.wayland-session.lightxdm-new"
printf '# gpg v2\n' >"$du_case/home/.gpg-agent-gnome.lightxdm-new"
printf '[Desktop Entry]\nName=v2\n' >"$du_case/home/.config/autostart/lightxdm-gpg-agent-tty.desktop.lightxdm-new"

set +e
du_int_dry_out="$(printf 'a\nk\ns\nq\n' | run_du_cmd --dotfile-updates interactive --dry-run 2>&1)"
du_int_dry_rc=$?
set -e
for du_int_words in 'accept\ndismiss' 'a\nd' 'adopt\nkeep'; do
  du_int_word_out="$(printf '%b\ns\nq\n' "$du_int_words" | run_du_cmd --dotfile-updates interactive --dry-run 2>&1)" || :
  [[ "$du_int_word_out" == "$du_int_dry_out" ]] || { du_ok=0; du_report+=" [interactive answers $du_int_words: $du_int_word_out]"; }
done
if [[ $du_int_dry_rc -ne 0 ||
  "$du_int_dry_out" != *"Would adopt $du_case/home/.bash_profile.lightxdm-new"* ||
  "$du_int_dry_out" != *"Would dismiss $du_case/home/.wayland-session.lightxdm-new"* ||
  "$du_int_dry_out" != *"Action for $du_case/home/.bash_profile ([a]ccept the new file / [d]ismiss it / [s]kip / [q]uit): "* ||
  ! -f "$du_case/home/.bash_profile.lightxdm-new" ||
  ! -f "$du_case/home/.wayland-session.lightxdm-new" ]]; then
  du_ok=0
  du_report+=" [interactive-dry rc=$du_int_dry_rc out=$du_int_dry_out]"
fi

set +e
du_int_out="$(printf 'invalid\na\nk\ns\nq\n' | run_du_cmd --dotfile-updates interactive 2>&1)"
du_int_rc=$?
set -e
if [[ $du_int_rc -ne 0 ||
  "$du_int_out" != *"Invalid choice (invalid); enter a, d, s, or q."* ||
  "$(cat "$du_case/home/.bash_profile")" != "# bp v2" ||
  -e "$du_case/home/.bash_profile.lightxdm-new" ||
  -e "$du_case/home/.wayland-session.lightxdm-new" ||
  "$(tail -n 1 "$du_case/home/.wayland-session.lightxdm-new.lightxdm-edited" 2>&1)" != 'exec sway' ||
  -e "$du_case/home/.wayland-session" ||
  ! -f "$du_case/home/.gpg-agent-gnome.lightxdm-new" ||
  ! -f "$du_case/home/.config/autostart/lightxdm-gpg-agent-tty.desktop.lightxdm-new" ]]; then
  du_ok=0
  du_report+=" [interactive-live rc=$du_int_rc out=$du_int_out]"
fi

du_int_rc=0
du_int_out="$(printf 's\na\n' | run_du_cmd --dotfile-updates interactive 2>&1)" || du_int_rc=$?
if [[ $du_int_rc -eq 0 && ! -e "$du_case/home/$gpg_tty_entry.lightxdm-new" ]] &&
  cmp -s "$du_case/home/.gpg-agent-gnome" "$REPO_ROOT/dotfiles/.gpg-agent-gnome" &&
  cmp -s "$du_case/home/.gpg-agent-gnome.lightxdm-new" <(printf '# gpg v2\n') &&
  cmp -s "$du_case/home/$gpg_tty_entry" <(printf '[Desktop Entry]\nName=v2\n'); then
  pass "--dotfile-updates interactive skips the helper and adopts the next file"
else
  fail "--dotfile-updates interactive skips the helper and adopts the next file (rc=$du_int_rc out=$du_int_out)"
fi

# Safety: symlinked .lightxdm-new, non-regular .lightxdm-new, symlinked/unreadable targets, symlinked ~/.config/autostart, and root gating
rm -f "$du_case/home/.gpg-agent-gnome.lightxdm-new" "$du_case/home/.config/autostart/lightxdm-gpg-agent-tty.desktop.lightxdm-new"
ln -s "$du_case/home/.bash_profile" "$du_case/home/.bash_profile.lightxdm-new"
set +e
du_sym_new_out="$(run_du_cmd --dotfile-updates dismiss 2>&1)"
du_sym_new_rc=$?
set -e
rm -f "$du_case/home/.bash_profile.lightxdm-new"
if [[ $du_sym_new_rc -eq 0 || "$du_sym_new_out" != *"Refusing symlinked pending update file"* ]]; then
  du_ok=0
  du_report+=" [symlink-new rc=$du_sym_new_rc out=$du_sym_new_out]"
fi

mkdir -p "$du_case/home/.bash_profile.lightxdm-new"
set +e
du_dir_new_out="$(run_du_cmd --dotfile-updates dismiss 2>&1)"
du_dir_new_rc=$?
set -e
rmdir "$du_case/home/.bash_profile.lightxdm-new"
if [[ $du_dir_new_rc -eq 0 || "$du_dir_new_out" != *"Refusing non-regular pending update file"* ]]; then
  du_ok=0
  du_report+=" [nonregular-new rc=$du_dir_new_rc out=$du_dir_new_out]"
fi

mkdir -p "$du_case/outside_autostart"
printf '[Desktop Entry]\nName=outside\n' >"$du_case/outside_autostart/lightxdm-gpg-agent-tty.desktop.lightxdm-new"
rm -rf "$du_case/home/.config/autostart"
ln -s "$du_case/outside_autostart" "$du_case/home/.config/autostart"
set +e
du_sym_dir_out="$(run_du_cmd --dotfile-updates accept 2>&1)"
du_sym_dir_rc=$?
set -e
rm -f "$du_case/home/.config/autostart"
mkdir -p "$du_case/home/.config/autostart"
if [[ $du_sym_dir_rc -eq 0 || "$du_sym_dir_out" != *"unsafe or unsearchable parent directory"* ||
  -e "$du_case/outside_autostart/lightxdm-gpg-agent-tty.desktop" ||
  ! -f "$du_case/outside_autostart/lightxdm-gpg-agent-tty.desktop.lightxdm-new" ]]; then
  du_ok=0
  du_report+=" [symlink-autostart rc=$du_sym_dir_rc out=$du_sym_dir_out]"
fi

mv "$du_case/home/.xinitrc" "$du_case/home/.xinitrc.real"
ln -s "$du_case/home/.xinitrc.real" "$du_case/home/.xinitrc"
printf '#!/bin/bash\nexec i3\n' >"$du_case/home/.xinitrc.lightxdm-new"
set +e
du_sym_diff_out="$(run_du_cmd --dotfile-updates diff 2>&1)"
du_sym_diff_rc=$?
du_sym_tgt_out="$(run_du_cmd --dotfile-updates accept 2>&1)"
du_sym_tgt_rc=$?
set -e
rm -f "$du_case/home/.xinitrc" "$du_case/home/.xinitrc.lightxdm-new"
mv "$du_case/home/.xinitrc.real" "$du_case/home/.xinitrc"
if [[ $du_sym_diff_rc -ne 0 || "$du_sym_diff_out" != *"current file is a symlink -> $du_case/home/.xinitrc.real"* ||
  $du_sym_tgt_rc -eq 0 || "$du_sym_tgt_out" != *"Refusing to replace symlinked dotfile"* ]]; then
  du_ok=0
  du_report+=" [symlink-target rc=$du_sym_diff_rc/$du_sym_tgt_rc out=$du_sym_diff_out|$du_sym_tgt_out]"
fi

if [[ $EUID -ne 0 ]]; then
  chmod 000 "$du_case/home/.xinitrc"
  printf '#!/bin/bash\nexec i3\n' >"$du_case/home/.xinitrc.lightxdm-new"
  set +e
  du_unr_diff_out="$(run_du_cmd --dotfile-updates diff 2>&1)"
  du_unr_diff_rc=$?
  du_unr_acc_out="$(run_du_cmd --dotfile-updates accept 2>&1)"
  du_unr_acc_rc=$?
  set -e
  chmod 755 "$du_case/home/.xinitrc"
  rm -f "$du_case/home/.xinitrc.lightxdm-new"
  printf -v du_unr_msg 'Cannot read %s to preserve it; fix permissions on %s (chmod u+r -- %q) and re-run.' \
    "$du_case/home/.xinitrc" "$du_case/home/.xinitrc" "$du_case/home/.xinitrc"
  if [[ $du_unr_diff_rc -ne 0 || "$du_unr_diff_out" != *"current file is unreadable"* ||
    $du_unr_acc_rc -eq 0 || "$du_unr_acc_out" != *"$du_unr_msg"* ]]; then
    du_ok=0
    du_report+=" [unreadable-diff-accept rc=$du_unr_diff_rc/$du_unr_acc_rc out=$du_unr_diff_out|$du_unr_acc_out]"
  fi
fi

if [[ $can_unshare -eq 1 ]]; then
  printf '#!/bin/bash\nexec i3\n' >"$du_case/home/.xinitrc.lightxdm-new"
  set +e
  du_root_acc_out="$(unshare -r env -u SUDO_USER HOME="$du_case/home" USER="testuser" XDG_STATE_HOME="$du_case/home/.local/state" \
    bash "$REPO_ROOT/install.sh" --dotfile-updates accept 2>&1)"
  du_root_acc_rc=$?
  du_root_diff_out="$(unshare -r env -u SUDO_USER HOME="$du_case/home" USER="testuser" XDG_STATE_HOME="$du_case/home/.local/state" \
    bash "$REPO_ROOT/install.sh" --dotfile-updates diff 2>&1)"
  du_root_diff_rc=$?
  set -e
  rm -f "$du_case/home/.xinitrc.lightxdm-new"
  if [[ $du_root_acc_rc -eq 0 || "$du_root_acc_out" != *"Do not run --dotfile-updates accept as root"* ||
    $du_root_diff_rc -ne 0 || ( "$du_root_diff_out" != *"+++"* && "$du_root_diff_out" != *"Pending update:"* ) ]]; then
    du_ok=0
    du_report+=" [root-gate rc=$du_root_acc_rc/$du_root_diff_rc out=$du_root_acc_out|$du_root_diff_out]"
  fi
fi

# Missing-target adoption writes .lightxdm.absent, .gpg-agent-* syntax check runs, empty dry-run header omitted, trailing-slash HOME normalized
rm -f "$du_case/home/.bash_profile" "$du_case/home/.bash_profile.lightxdm.bak" "$du_case/home/.bash_profile.lightxdm.absent"
printf '# adopted bp\n' >"$du_case/home/.bash_profile.lightxdm-new"
set +e
du_abs_out="$(run_du_cmd --dotfile-updates accept 2>&1)"
du_abs_rc=$?
set -e
if [[ $du_abs_rc -ne 0 || ! -f "$du_case/home/.bash_profile.lightxdm.absent" ||
  "$(cat "$du_case/home/.bash_profile")" != "# adopted bp" ]]; then
  du_ok=0
  du_report+=" [missing-absent rc=$du_abs_rc out=$du_abs_out]"
fi

printf '# orig gpg\n' >"$du_case/home/.gpg-agent-gnome"
printf '#!/bin/bash\nif true; then\n' >"$du_case/home/.gpg-agent-gnome.lightxdm-new"
set +e
du_gpg_syn_out="$(run_du_cmd --dotfile-updates accept 2>&1)"
du_gpg_syn_rc=$?
set -e
rm -f "$du_case/home/.gpg-agent-gnome.lightxdm-new"
if [[ $du_gpg_syn_rc -eq 0 || "$du_gpg_syn_out" != *"Invalid Bash syntax"* ||
  "$(cat "$du_case/home/.gpg-agent-gnome")" != "# orig gpg" ]]; then
  du_ok=0
  du_report+=" [gpg-bad-syntax rc=$du_gpg_syn_rc out=$du_gpg_syn_out]"
fi

ln -s "$du_case/home/.bash_profile" "$du_case/home/.bash_profile.lightxdm-new"
set +e
du_empty_hdr_out="$(run_du_cmd --dotfile-updates accept --dry-run 2>&1)"
du_empty_hdr_rc=$?
set -e
rm -f "$du_case/home/.bash_profile.lightxdm-new"
if [[ $du_empty_hdr_rc -eq 0 || "$du_empty_hdr_out" == *"Dotfile updates (accept; dry run"* ]]; then
  du_ok=0
  du_report+=" [empty-dry-header rc=$du_empty_hdr_rc out=$du_empty_hdr_out]"
fi

cp "$REPO_ROOT/dotfiles/.xinitrc-xfce" "$du_case/home/.xinitrc.lightxdm-new"
cp "$REPO_ROOT/dotfiles/lightxdm-gpg-agent-tty.desktop" "$du_case/home/$gpg_tty_entry.lightxdm-new"
: >"$du_rec_file"
set +e
du_slash_out="$(HOME="$du_case/home///" USER="testuser" XDG_STATE_HOME="$du_case/home/.local/state" \
  bash "$REPO_ROOT/install.sh" --dotfile-updates accept 2>&1)"
du_slash_rc=$?
set -e
if [[ $du_slash_rc -ne 0 || -e "$du_case/home/$gpg_tty_entry.lightxdm-new" ]] ||
  ! grep -Fqx "$(sha256sum <"$du_case/home/.xinitrc" | awk '{print $1}')  .xinitrc" "$du_rec_file" ||
  ! grep -Fqx "$(sha256sum <"$REPO_ROOT/dotfiles/lightxdm-gpg-agent-tty.desktop" | awk '{print $1}')  $gpg_tty_entry" "$du_rec_file"; then
  du_ok=0
  du_report+=" [trailing-slash-home rc=$du_slash_rc rec=$(cat "$du_rec_file") out=$du_slash_out]"
fi

# Combined --update --dotfile-updates <action> (and lightxdm-update --dotfile-updates <action>):
# (a) accept, (b) dismiss, (c) interactive, (d) dry-run, (e) interactive + --non-interactive refusal, (f) failed update skips review.
du_upd_root="$du_case/update_combo"
mkdir -p "$du_upd_root/etc/pam.d" "$du_upd_root/etc/lightxdm" "$du_upd_root/ok_bin" "$du_upd_root/fail_bin"
printf '#%%PAM-1.0\nauth       include      system-local-login\nsession    include      system-local-login\n' >"$du_upd_root/etc/pam.d/login"
printf '%s\n' "$((EUID == 0 ? 1000 : EUID))" >"$du_upd_root/etc/lightxdm/owner-uid"
chmod 755 "$du_upd_root/etc/lightxdm"
chmod 644 "$du_upd_root/etc/lightxdm/owner-uid"

du_upd_sudo_log="$du_upd_root/sudo.log"
cat >"$du_upd_root/ok_bin/sudo" <<'EOF'
#!/usr/bin/env bash
printf 'sudo %s\n' "$*" >>"${DU_UPD_SUDO_LOG:-/dev/null}"
while [[ $# -gt 0 ]]; do
  case "$1" in
    -v | -n) shift ;;
    *) break ;;
  esac
done
[[ $# -gt 0 ]] || exit 0
exec "$@"
EOF
cat >"$du_upd_root/fail_bin/sudo" <<'EOF'
#!/usr/bin/env bash
printf 'sudo %s\n' "$*" >>"${DU_UPD_SUDO_LOG:-/dev/null}"
exit 1
EOF
chmod +x "$du_upd_root/ok_bin/sudo" "$du_upd_root/fail_bin/sudo"

setup_du_upd_home() {
  local h="$1"
  rm -rf -- "$h"
  mkdir -p "$h/.local/state/lightxdm" "$h/.config/autostart"
  HOME="$h" XDG_STATE_HOME="$h/.local/state" copy_dotfiles i3 >/dev/null 2>&1
  printf 'de=i3\nno_packages=1\nno_keyring=1\n' >"$h/.local/state/lightxdm/install-choices"
  # The recorded copies predate the bundled templates used in this review.
  sed -i '/  \.\(xinitrc\|bash_profile\)$/s/^[0-9a-f]\{64\}/0000000000000000000000000000000000000000000000000000000000000000/' \
    "$h/.local/state/lightxdm/installed-dotfiles"
  printf '# user custom xinitrc edit\n' >>"$h/.xinitrc"
}

run_du_upd_cmd() {
  local h="$1" sudo_dir="$2"
  shift 2
  env -u SHELLOPTS -u SUDO_USER -u SUDO_UID -u XDG_CONFIG_HOME -u ZDOTDIR \
    PATH="$sudo_dir:$PATH" \
    HOME="$h" \
    USER="testuser" \
    XDG_STATE_HOME="$h/.local/state" \
    MACHINE_OWNER_FILE="$du_upd_root/etc/lightxdm/owner-uid" \
    LOGIN_FILE="$du_upd_root/etc/pam.d/login" \
    PAM_KEYRING_STATE="$du_upd_root/etc/lightxdm/pam-keyring" \
    PAM_LOGIN_BASE_STATE="$du_upd_root/etc/lightxdm/pam-login-base" \
    DM_STATE_FILE="$du_upd_root/etc/lightxdm/disabled-display-managers" \
    GNOME_SESSION_TYPE_DEST="$du_upd_root/etc/lightxdm/gnome-session-type.conf" \
    AUTOLOGIN_DROPIN_DIR="$du_upd_root/getty.d" \
    OVERRIDE_DIR="$du_upd_root/getty.d" \
    DISPLAY_MANAGER_LINK="$du_upd_root/display-manager.service" \
    DU_UPD_SUDO_LOG="$du_upd_sudo_log" \
    bash "$REPO_ROOT/install.sh" "$@"
}

# (a) --dotfile-updates accept --update adopts the new template, keeps *.lightxdm-edited*, records hash, and leaves no .lightxdm-new
du_upd_a="$du_upd_root/home_a"
setup_du_upd_home "$du_upd_a"
cp "$du_upd_a/.xinitrc" "$du_upd_a/xinitrc.edited.expected"
: >"$du_upd_sudo_log"
set +e
du_upd_a_out="$(run_du_upd_cmd "$du_upd_a" "$du_upd_root/ok_bin" --dotfile-updates accept --update 2>&1)"
du_upd_a_rc=$?
set -e
if [[ $du_upd_a_rc -ne 0 || -e "$du_upd_a/.xinitrc.lightxdm-new" ||
  "$(stat -c %a "$du_upd_a/.xinitrc")" != "755" ]] ||
  ! cmp -s "$du_upd_a/.xinitrc" "$REPO_ROOT/dotfiles/.xinitrc-i3" ||
  ! cmp -s "$du_upd_a/.xinitrc.lightxdm-edited" "$du_upd_a/xinitrc.edited.expected" ||
  ! grep -Fqx "$(sha256sum <"$REPO_ROOT/dotfiles/.xinitrc-i3" | awk '{print $1}')  .xinitrc" "$du_upd_a/.local/state/lightxdm/installed-dotfiles"; then
  du_ok=0
  du_report+=" [update-accept rc=$du_upd_a_rc out=$du_upd_a_out]"
fi

# lightxdm-update --dotfile-updates diff runs the update and shows the unified diff without replacing ~/.xinitrc
du_upd_diff="$du_upd_root/home_diff"
setup_du_upd_home "$du_upd_diff"
cp "$du_upd_diff/.xinitrc" "$du_upd_diff/xinitrc.before"
set +e
du_upd_diff_out="$(
  env -u SHELLOPTS -u SUDO_USER -u SUDO_UID -u XDG_CONFIG_HOME -u ZDOTDIR \
    PATH="$du_upd_root/ok_bin:$PATH" \
    HOME="$du_upd_diff" \
    USER="testuser" \
    XDG_STATE_HOME="$du_upd_diff/.local/state" \
    LIGHTXDM_DIR="$REPO_ROOT" \
    MACHINE_OWNER_FILE="$du_upd_root/etc/lightxdm/owner-uid" \
    LOGIN_FILE="$du_upd_root/etc/pam.d/login" \
    PAM_KEYRING_STATE="$du_upd_root/etc/lightxdm/pam-keyring" \
    PAM_LOGIN_BASE_STATE="$du_upd_root/etc/lightxdm/pam-login-base" \
    DM_STATE_FILE="$du_upd_root/etc/lightxdm/disabled-display-managers" \
    GNOME_SESSION_TYPE_DEST="$du_upd_root/etc/lightxdm/gnome-session-type.conf" \
    AUTOLOGIN_DROPIN_DIR="$du_upd_root/getty.d" \
    OVERRIDE_DIR="$du_upd_root/getty.d" \
    DISPLAY_MANAGER_LINK="$du_upd_root/display-manager.service" \
    DU_UPD_SUDO_LOG="$du_upd_sudo_log" \
    "$REPO_ROOT/bin/lightxdm-update" --dotfile-updates diff 2>&1
)"
du_upd_diff_rc=$?
set -e
if [[ $du_upd_diff_rc -ne 0 || "$du_upd_diff_out" != *"-# user custom xinitrc edit"* ||
  ! -f "$du_upd_diff/.xinitrc.lightxdm-new" ]] ||
  ! cmp -s "$du_upd_diff/.xinitrc" "$du_upd_diff/xinitrc.before"; then
  du_ok=0
  du_report+=" [update-launcher-diff rc=$du_upd_diff_rc out=$du_upd_diff_out]"
fi

# A failed review of the waiting launcher still ends with the doctor's verdict.
du_upd_waiting="$(stat -c '%i %z' -- "$du_upd_diff/.xinitrc.lightxdm-new" 2>/dev/null || :)"
cat >"$du_upd_root/ok_bin/diff" <<'EOF'
#!/bin/bash
if [[ "$3" == "$HOME/.xinitrc" && "$4" == "$HOME/.xinitrc.lightxdm-new" ]]; then
  echo "Could not compare $4" >&2
  exit 2
fi
exec /usr/bin/diff "$@"
EOF
chmod +x "$du_upd_root/ok_bin/diff"
du_rc=0
du_out="$(run_du_upd_cmd "$du_upd_diff" "$du_upd_root/ok_bin" --update --dotfile-updates diff 2>&1)" || du_rc=$?
rm -- "$du_upd_root/ok_bin/diff"
if [[ $du_rc -ne 1 || -e "$du_upd_diff/.local/state/lightxdm/install-pending" ||
  "$du_out" != *"Could not compare $du_upd_diff/.xinitrc.lightxdm-new"*"Checking the setup ("*"Doctor: "* ||
  "$du_upd_waiting" != "$(stat -c '%i %z' -- "$du_upd_diff/.xinitrc.lightxdm-new" 2>/dev/null || :)" ]] ||
  ! cmp -s "$du_upd_diff/.xinitrc" "$du_upd_diff/xinitrc.before" ||
  ! cmp -s "$du_upd_diff/.xinitrc.lightxdm-new" "$REPO_ROOT/dotfiles/.xinitrc-i3"; then
  du_ok=0
  du_report+=" [failed launcher diff after update rc=$du_rc out=$du_out]"
fi

# (b) --update --dotfile-updates dismiss keeps the edited file and removes .lightxdm-new, without a copy of a template
du_upd_b="$du_upd_root/home_b"
setup_du_upd_home "$du_upd_b"
cp "$du_upd_b/.xinitrc" "$du_upd_b/xinitrc.before"
set +e
du_upd_b_out="$(run_du_upd_cmd "$du_upd_b" "$du_upd_root/ok_bin" --update --dotfile-updates dismiss 2>&1)"
du_upd_b_rc=$?
set -e
if [[ $du_upd_b_rc -ne 0 || -e "$du_upd_b/.xinitrc.lightxdm-new" || -e "$du_upd_b/.xinitrc.lightxdm-edited" ||
  -e "$du_upd_b/.xinitrc.lightxdm-new.lightxdm-edited" ]] ||
  ! cmp -s "$du_upd_b/.xinitrc" "$du_upd_b/xinitrc.before"; then
  du_ok=0
  du_report+=" [update-dismiss rc=$du_upd_b_rc out=$du_upd_b_out]"
fi

# (c) --update --dotfile-updates interactive with piped answers keeps ~/.bash_profile and adopts ~/.xinitrc
du_upd_c="$du_upd_root/home_c"
setup_du_upd_home "$du_upd_c"
printf '# custom bash_profile edit\n' >>"$du_upd_c/.bash_profile"
cp "$du_upd_c/.bash_profile" "$du_upd_c/bp.before"
cp "$du_upd_c/.xinitrc" "$du_upd_c/xinitrc.before"
set +e
du_upd_c_out="$(printf 'k\na\n' | run_du_upd_cmd "$du_upd_c" "$du_upd_root/ok_bin" --update --dotfile-updates interactive 2>&1)"
du_upd_c_rc=$?
set -e
if [[ $du_upd_c_rc -ne 0 || -e "$du_upd_c/.bash_profile.lightxdm-new" || -e "$du_upd_c/.xinitrc.lightxdm-new" ]] ||
  ! cmp -s "$du_upd_c/.bash_profile" "$du_upd_c/bp.before" ||
  ! cmp -s "$du_upd_c/.xinitrc" "$REPO_ROOT/dotfiles/.xinitrc-i3" ||
  ! cmp -s "$du_upd_c/.xinitrc.lightxdm-edited" "$du_upd_c/xinitrc.before"; then
  du_ok=0
  du_report+=" [update-interactive rc=$du_upd_c_rc out=$du_upd_c_out]"
fi

# (d) --update --dotfile-updates accept --dry-run writes nothing, uses no sudo, and notes edited files joining review
du_upd_d="$du_upd_root/home_d"
setup_du_upd_home "$du_upd_d"
cp "$du_upd_d/.xinitrc" "$du_upd_d/xinitrc.before"
: >"$du_upd_sudo_log"
set +e
du_upd_d_out="$(run_du_upd_cmd "$du_upd_d" "$du_upd_root/fail_bin" --update --dotfile-updates accept --dry-run 2>&1)"
du_upd_d_rc=$?
set -e
if [[ $du_upd_d_rc -ne 0 || -s "$du_upd_sudo_log" ||
  -e "$du_upd_d/.xinitrc.lightxdm-new" || -e "$du_upd_d/.xinitrc.lightxdm-edited" ||
  "$du_upd_d_out" != *"stays: your own edits"* ||
  "$du_upd_d_out" != *'files marked "current template to" above would join this review'* ||
  "$du_upd_d_out" != *"No pending *.lightxdm-new dotfile updates found."* ]] ||
  ! cmp -s "$du_upd_d/.xinitrc" "$du_upd_d/xinitrc.before"; then
  du_ok=0
  du_report+=" [update-dry-run rc=$du_upd_d_rc sudo=$(cat "$du_upd_sudo_log") out=$du_upd_d_out]"
fi
# Dry-run also previews already-pending *.lightxdm-new files without changing anything
cp "$REPO_ROOT/dotfiles/.xinitrc-i3" "$du_upd_d/.xinitrc.lightxdm-new"
set +e
du_upd_d2_out="$(run_du_upd_cmd "$du_upd_d" "$du_upd_root/fail_bin" --update --dotfile-updates accept --dry-run 2>&1)"
du_upd_d2_rc=$?
set -e
if [[ $du_upd_d2_rc -ne 0 || -s "$du_upd_sudo_log" ||
  ! -f "$du_upd_d/.xinitrc.lightxdm-new" || -e "$du_upd_d/.xinitrc.lightxdm-edited" ||
  "$du_upd_d2_out" != *"Would adopt $du_upd_d/.xinitrc.lightxdm-new"* ]] ||
  ! cmp -s "$du_upd_d/.xinitrc" "$du_upd_d/xinitrc.before"; then
  du_ok=0
  du_report+=" [update-dry-run-existing rc=$du_upd_d2_rc out=$du_upd_d2_out]"
fi

# (e) --update --dotfile-updates interactive --non-interactive refuses before sudo or writing anything
du_upd_e="$du_upd_root/home_e"
setup_du_upd_home "$du_upd_e"
cp "$du_upd_e/.xinitrc" "$du_upd_e/xinitrc.before"
: >"$du_upd_sudo_log"
set +e
du_upd_e_out="$(printf 'a\n' | run_du_upd_cmd "$du_upd_e" "$du_upd_root/fail_bin" --update --dotfile-updates interactive --non-interactive 2>&1)"
du_upd_e_rc=$?
set -e
if [[ $du_upd_e_rc -eq 0 || -s "$du_upd_sudo_log" ||
  -e "$du_upd_e/.xinitrc.lightxdm-new" || -e "$du_upd_e/.xinitrc.lightxdm-edited" ||
  "$du_upd_e_out" != *"--dotfile-updates interactive cannot be combined with --non-interactive"* ]] ||
  ! cmp -s "$du_upd_e/.xinitrc" "$du_upd_e/xinitrc.before"; then
  du_ok=0
  du_report+=" [update-interactive-noninteractive rc=$du_upd_e_rc sudo=$(cat "$du_upd_sudo_log") out=$du_upd_e_out]"
fi

# (f) a failed update (sudo stub refuses inside the recursive install_main) skips the dotfile review completely
du_upd_f="$du_upd_root/home_f"
setup_du_upd_home "$du_upd_f"
cp "$du_upd_f/.xinitrc" "$du_upd_f/xinitrc.before"
cp "$REPO_ROOT/dotfiles/.xinitrc-i3" "$du_upd_f/.xinitrc.lightxdm-new"
: >"$du_upd_sudo_log"
set +e
du_upd_f_out="$(run_du_upd_cmd "$du_upd_f" "$du_upd_root/fail_bin" --update --dotfile-updates accept 2>&1)"
du_upd_f_rc=$?
set -e
if [[ $du_upd_f_rc -eq 0 || ! -s "$du_upd_sudo_log" ||
  ! -f "$du_upd_f/.xinitrc.lightxdm-new" || -e "$du_upd_f/.xinitrc.lightxdm-edited" ||
  "$du_upd_f_out" == *"Adopted "* ]] ||
  ! cmp -s "$du_upd_f/.xinitrc" "$du_upd_f/xinitrc.before"; then
  du_ok=0
  du_report+=" [update-failed-skips-review rc=$du_upd_f_rc sudo=$(cat "$du_upd_sudo_log") out=$du_upd_f_out]"
fi

if [[ $can_unshare -eq 1 ]]; then
  du_upd_r="$du_upd_root/home_root"
  setup_du_upd_home "$du_upd_r"
  cp "$du_upd_r/.xinitrc" "$du_upd_r/xinitrc.before"
  cp "$REPO_ROOT/dotfiles/.xinitrc-i3" "$du_upd_r/.xinitrc.lightxdm-new"
  set +e
  du_upd_r_out="$(
    env -u SHELLOPTS -u SUDO_USER -u SUDO_UID -u XDG_CONFIG_HOME -u ZDOTDIR \
      PATH="$du_upd_root/ok_bin:$PATH" \
      HOME="$du_upd_r" \
      USER="testuser" \
      XDG_STATE_HOME="$du_upd_r/.local/state" \
      MACHINE_OWNER_FILE="$du_upd_root/etc/lightxdm/owner-uid" \
      LOGIN_FILE="$du_upd_root/etc/pam.d/login" \
      unshare -r bash "$REPO_ROOT/install.sh" --update --dotfile-updates accept 2>&1
  )"
  du_upd_r_rc=$?
  set -e
  if [[ $du_upd_r_rc -eq 0 || "$du_upd_r_out" != *"Do not run --dotfile-updates accept as root or with sudo"* ||
    ! -f "$du_upd_r/.xinitrc.lightxdm-new" || -e "$du_upd_r/.xinitrc.lightxdm-edited" ]] ||
    ! cmp -s "$du_upd_r/.xinitrc" "$du_upd_r/xinitrc.before"; then
    du_ok=0
    du_report+=" [update-root-refused rc=$du_upd_r_rc out=$du_upd_r_out]"
  fi
fi

# Restored Plasma launcher over a recorded GNOME launcher, disabled mode-644 Wayland launcher,
# and failed preservation (target and pending candidate left untouched).
du_wl_rb="$du_case/wayland_rollback_home"
mkdir -p "$du_wl_rb/.local/state/lightxdm"
printf '#!/bin/sh\n# original user wayland launcher\n' >"$du_wl_rb/.wayland-session"
chmod 755 "$du_wl_rb/.wayland-session"
HOME="$du_wl_rb" XDG_STATE_HOME="$du_wl_rb/.local/state" \
  copy_dotfile 0 755 "$REPO_ROOT/dotfiles/.wayland-session-gnome" "$du_wl_rb/.wayland-session" >/dev/null 2>&1
install -m 755 "$REPO_ROOT/dotfiles/.wayland-session-plasma" "$du_wl_rb/.wayland-session"
install -m 755 "$REPO_ROOT/dotfiles/.wayland-session-gnome" "$du_wl_rb/.wayland-session.lightxdm-new"
set +e
du_wl_rb_dry_out="$(env -u SUDO_USER HOME="$du_wl_rb" USER="testuser" XDG_STATE_HOME="$du_wl_rb/.local/state" \
  bash "$REPO_ROOT/install.sh" --dotfile-updates accept --dry-run 2>&1)"
du_wl_rb_dry_rc=$?
set -e
if [[ $du_wl_rb_dry_rc -ne 0 ||
  "$du_wl_rb_dry_out" != *"Would adopt $du_wl_rb/.wayland-session.lightxdm-new -> $du_wl_rb/.wayland-session (mode 755; preserving existing file before replacing)"* ||
  -e "$du_wl_rb/.wayland-session.lightxdm-edited" || ! -f "$du_wl_rb/.wayland-session.lightxdm-new" ]] ||
  ! cmp -s "$du_wl_rb/.wayland-session" "$REPO_ROOT/dotfiles/.wayland-session-plasma"; then
  du_ok=0
  du_report+=" [wl-rollback-dry rc=$du_wl_rb_dry_rc out=$du_wl_rb_dry_out]"
fi
set +e
du_wl_rb_out="$(env -u SUDO_USER HOME="$du_wl_rb" USER="testuser" XDG_STATE_HOME="$du_wl_rb/.local/state" \
  bash "$REPO_ROOT/install.sh" --dotfile-updates accept 2>&1)"
du_wl_rb_rc=$?
set -e
if [[ $du_wl_rb_rc -ne 0 || -e "$du_wl_rb/.wayland-session.lightxdm-new" ||
  ! -f "$du_wl_rb/.wayland-session" || ! -f "$du_wl_rb/.wayland-session.lightxdm-edited" ||
  ! -f "$du_wl_rb/.wayland-session.lightxdm.bak" ||
  "$(stat -c %a "$du_wl_rb/.wayland-session")" != "755" ||
  "$(stat -c %a "$du_wl_rb/.wayland-session.lightxdm-edited")" != "755" ||
  "$(cat "$du_wl_rb/.wayland-session.lightxdm.bak")" != *"# original user wayland launcher"* ]] ||
  ! cmp -s "$du_wl_rb/.wayland-session" "$REPO_ROOT/dotfiles/.wayland-session-gnome" ||
  ! cmp -s "$du_wl_rb/.wayland-session.lightxdm-edited" "$REPO_ROOT/dotfiles/.wayland-session-plasma"; then
  du_ok=0
  du_report+=" [wl-rollback-accept rc=$du_wl_rb_rc out=$du_wl_rb_out]"
fi

du_wl_dis="$du_case/wayland_disabled_home"
mkdir -p "$du_wl_dis/.local/state/lightxdm"
HOME="$du_wl_dis" XDG_STATE_HOME="$du_wl_dis/.local/state" \
  copy_dotfile 0 755 "$REPO_ROOT/dotfiles/.wayland-session-gnome" "$du_wl_dis/.wayland-session" >/dev/null 2>&1
chmod 644 "$du_wl_dis/.wayland-session"
install -m 755 "$REPO_ROOT/dotfiles/.wayland-session-gnome" "$du_wl_dis/.wayland-session.lightxdm-new"
printf '# prior disabled edit\n' >"$du_wl_dis/.wayland-session.lightxdm-edited"
chmod 600 "$du_wl_dis/.wayland-session.lightxdm-edited"
set +e
du_wl_dis_dry_out="$(env -u SUDO_USER HOME="$du_wl_dis" USER="testuser" XDG_STATE_HOME="$du_wl_dis/.local/state" \
  bash "$REPO_ROOT/install.sh" --dotfile-updates accept --dry-run 2>&1)"
du_wl_dis_dry_rc=$?
du_wl_dis_out="$(printf 'a\n' | env -u SUDO_USER HOME="$du_wl_dis" USER="testuser" XDG_STATE_HOME="$du_wl_dis/.local/state" \
  bash "$REPO_ROOT/install.sh" --dotfile-updates interactive 2>&1)"
du_wl_dis_rc=$?
set -e
if [[ $du_wl_dis_dry_rc -ne 0 ||
  "$du_wl_dis_dry_out" != *"Would adopt $du_wl_dis/.wayland-session.lightxdm-new -> $du_wl_dis/.wayland-session (mode 755; preserving existing file before replacing)"* ||
  $du_wl_dis_rc -ne 0 || -e "$du_wl_dis/.wayland-session.lightxdm-new" ||
  ! -f "$du_wl_dis/.wayland-session.lightxdm.absent" || -e "$du_wl_dis/.wayland-session.lightxdm.bak" ||
  "$(stat -c %a "$du_wl_dis/.wayland-session")" != "755" ||
  ! -f "$du_wl_dis/.wayland-session.lightxdm-edited" || ! -f "$du_wl_dis/.wayland-session.lightxdm-edited.1" ||
  "$(cat "$du_wl_dis/.wayland-session.lightxdm-edited")" != "# prior disabled edit" ||
  "$(stat -c %a "$du_wl_dis/.wayland-session.lightxdm-edited")" != "600" ||
  "$(stat -c %a "$du_wl_dis/.wayland-session.lightxdm-edited.1")" != "644" ]] ||
  ! cmp -s "$du_wl_dis/.wayland-session" "$REPO_ROOT/dotfiles/.wayland-session-gnome" ||
  ! cmp -s "$du_wl_dis/.wayland-session.lightxdm-edited.1" "$REPO_ROOT/dotfiles/.wayland-session-gnome"; then
  du_ok=0
  du_report+=" [wl-disabled-interactive rc=$du_wl_dis_dry_rc/$du_wl_dis_rc dry=$du_wl_dis_dry_out out=$du_wl_dis_out]"
fi

du_wl_fail="$du_case/wayland_fail_preserve_home"
mkdir -p "$du_wl_fail/.local/state/lightxdm" "$du_case/failcp_bin"
cat >"$du_case/failcp_bin/cp" <<'EOF'
#!/usr/bin/env bash
printf 'partial\n' >"${@: -1}" 2>/dev/null || true
exit 1
EOF
chmod +x "$du_case/failcp_bin/cp"
HOME="$du_wl_fail" XDG_STATE_HOME="$du_wl_fail/.local/state" \
  copy_dotfile 0 755 "$REPO_ROOT/dotfiles/.wayland-session-gnome" "$du_wl_fail/.wayland-session" >/dev/null 2>&1
install -m 644 "$REPO_ROOT/dotfiles/.wayland-session-plasma" "$du_wl_fail/.wayland-session"
install -m 755 "$REPO_ROOT/dotfiles/.wayland-session-gnome" "$du_wl_fail/.wayland-session.lightxdm-new"
printf '# prior edit before failure\n' >"$du_wl_fail/.wayland-session.lightxdm-edited"
chmod 600 "$du_wl_fail/.wayland-session.lightxdm-edited"
du_wl_fail_rec_before="$(cat "$du_wl_fail/.local/state/lightxdm/installed-dotfiles")"
set +e
du_wl_fail_acc_out="$(env -u SUDO_USER PATH="$du_case/failcp_bin:$PATH" HOME="$du_wl_fail" USER="testuser" \
  XDG_STATE_HOME="$du_wl_fail/.local/state" bash "$REPO_ROOT/install.sh" --dotfile-updates accept 2>&1)"
du_wl_fail_acc_rc=$?
du_wl_fail_int_out="$(printf 'a\n' | env -u SUDO_USER PATH="$du_case/failcp_bin:$PATH" HOME="$du_wl_fail" USER="testuser" \
  XDG_STATE_HOME="$du_wl_fail/.local/state" bash "$REPO_ROOT/install.sh" --dotfile-updates interactive 2>&1)"
du_wl_fail_int_rc=$?
set -e
if [[ $du_wl_fail_acc_rc -eq 0 || $du_wl_fail_int_rc -eq 0 ||
  "$(stat -c %a "$du_wl_fail/.wayland-session")" != "644" ||
  ! -f "$du_wl_fail/.wayland-session.lightxdm-new" ||
  ! -f "$du_wl_fail/.wayland-session.lightxdm.absent" ||
  "$(cat "$du_wl_fail/.wayland-session.lightxdm-edited")" != "# prior edit before failure" ||
  -e "$du_wl_fail/.wayland-session.lightxdm-edited.1" ||
  "$(cat "$du_wl_fail/.local/state/lightxdm/installed-dotfiles")" != "$du_wl_fail_rec_before" ]] ||
  ! cmp -s "$du_wl_fail/.wayland-session" "$REPO_ROOT/dotfiles/.wayland-session-plasma" ||
  ! cmp -s "$du_wl_fail/.wayland-session.lightxdm-new" "$REPO_ROOT/dotfiles/.wayland-session-gnome"; then
  du_ok=0
  du_report+=" [wl-fail-preserve rc=$du_wl_fail_acc_rc/$du_wl_fail_int_rc out=$du_wl_fail_acc_out|$du_wl_fail_int_out]"
fi

if [[ $du_ok -eq 1 ]]; then
  pass "install.sh --dotfile-updates <diff|accept|dismiss|interactive> resolution, dry-run, mode/backup/record handling, and symlink safety"
else
  fail "install.sh --dotfile-updates checks:$du_report"
fi

# --setup-gpg <gnome|kwallet|auto|remove> [--gpg-ssh]: validation, auto resolution, permissions, reload, remove, and safety
sg_case="$TMP_DIR/setup_gpg"
mkdir -p "$sg_case/home/.local/state/lightxdm" "$sg_case/etc/lightxdm" "$sg_case/etc/pam.d" "$sg_case/bin"
sg_ok=1
sg_report=""

printf '%s\n' '#!/usr/bin/env bash' 'exit 0' >"$sg_case/bin/pinentry-gnome3"
printf '%s\n' '#!/usr/bin/env bash' 'exit 0' >"$sg_case/bin/pinentry-qt"
printf '%s\n' '#!/usr/bin/env bash' "printf '%s\n' \"\$*\" >>\"$sg_case/gpgconf.log\"" 'exit 0' >"$sg_case/bin/gpgconf"
cat <<'EOF' >"$sg_case/bin/pacman"
#!/usr/bin/env bash
if [[ "${1:-}" == "-T" ]]; then
  # Like pacman, name each package that is not there.
  rc=0
  for name in "${@:3}"; do
    [[ "$name" == "${FAKE_PACMAN_PKG:-}" ]] || { echo "$name"; rc=127; }
  done
  exit $rc
fi
if [[ "$1" == "-S" && -n "${SG_LIB_READY:-}" ]]; then
  : >"$SG_LIB_READY"
  exit 0
fi
exit 1
EOF
cat <<'EOF' >"$sg_case/bin/sudo"
#!/usr/bin/env bash
printf '%s\n' "$*" >>"${SG_SUDO_LOG:-/dev/null}"
[[ -z "${SG_SUDO_APPEND:-}" ]] || printf '# edited during install\n' >>"$SG_SUDO_APPEND"
while [[ $# -gt 0 ]]; do
  case "$1" in
    -v | -k | -K | -n | -S) shift ;;
    -p) shift 2 ;;
    --)
      shift
      break
      ;;
    -*) shift ;;
    *) break ;;
  esac
done
if [[ $# -eq 0 ]]; then
  exit 0
fi
"$@"
EOF
printf '%s\n' '#!/usr/bin/env bash' 'exit 0' >"$sg_case/bin/sway"
chmod +x "$sg_case/bin/pinentry-gnome3" "$sg_case/bin/pinentry-qt" "$sg_case/bin/gpgconf" "$sg_case/bin/pacman" "$sg_case/bin/sudo" "$sg_case/bin/sway"
: >"$sg_case/sudo.log"
printf '%s\n' '#%PAM-1.0' >"$sg_case/etc/pam.d/login"
: >"$sg_case/gpgconf.log"

run_sg_cmd() {
  local sg_pinentry_gnome="$sg_case/bin/pinentry-gnome3"
  local sg_pinentry_qt="$sg_case/bin/pinentry-qt"
  if [[ -n "${PINENTRY_GNOME_BIN:-}" && "$PINENTRY_GNOME_BIN" != "$DEFAULT_PINENTRY_GNOME_BIN" ]]; then
    sg_pinentry_gnome="$PINENTRY_GNOME_BIN"
  fi
  if [[ -n "${PINENTRY_QT_BIN:-}" && "$PINENTRY_QT_BIN" != "$DEFAULT_PINENTRY_QT_BIN" ]]; then
    sg_pinentry_qt="$PINENTRY_QT_BIN"
  fi
  env -u SUDO_USER -u GNUPGHOME \
    PATH="$sg_case/bin:$PATH" \
    HOME="$sg_case/home" \
    USER="testuser" \
    XDG_STATE_HOME="$sg_case/home/.local/state" \
    LOGIN_FILE="$sg_case/etc/pam.d/login" \
    PAM_KEYRING_STATE="$sg_case/etc/lightxdm/pam-keyring" \
    PAM_LOGIN_BASE_STATE="$sg_case/etc/lightxdm/pam-login-base" \
    DM_STATE_FILE="$sg_case/etc/lightxdm/disabled-display-managers" \
    GNOME_SESSION_TYPE_DEST="$sg_case/etc/lightxdm/gnome-session-type.conf" \
    DISPLAY_MANAGER_LINK="$sg_case/etc/systemd/system/display-manager.service" \
    AUTOLOGIN_DROPIN_DIR="$sg_case/etc/systemd/system/getty@tty1.service.d" \
    SYSTEMD_RUN_DIR="$sg_case/run/systemd" \
    PINENTRY_GNOME_BIN="$sg_pinentry_gnome" \
    PINENTRY_QT_BIN="$sg_pinentry_qt" \
    bash "${SG_ENTRY:-$REPO_ROOT/install.sh}" "$@"
}

# "<arguments>|<part of the refusal>": the text where a later check of the fixture would refuse as well.
for bad_sg in \
  "--setup-gpg" \
  "--setup-gpg bogus" \
  "--gpg-ssh" \
  "--setup-gpg remove --gpg-ssh" \
  "--status --setup-gpg gnome" \
  "--doctor --setup-gpg gnome" \
  "--setup-shell zsh --setup-gpg gnome" \
  "--pam-only --de i3 --setup-gpg gnome" \
  "--list-packages --de plasma --setup-gpg gnome" \
  "--de i3 --setup-gpg remove|--setup-gpg remove must be run standalone" \
  "--de i3 --no-keyring --setup-gpg auto|--setup-gpg auto cannot be combined with --no-keyring"; do
  IFS='|' read -r bad_sg bad_sg_want <<<"$bad_sg"
  read -r -a bad_sg_argv <<<"$bad_sg"
  set +e
  bad_sg_out="$(run_sg_cmd "${bad_sg_argv[@]}" 2>&1)"
  bad_sg_rc=$?
  set -e
  if [[ $bad_sg_rc -eq 0 || "$bad_sg_out" != *"$bad_sg_want"* ]]; then
    sg_ok=0
    sg_report+=" [bad_combo($bad_sg) rc=$bad_sg_rc out=$bad_sg_out]"
  fi
done

# Missing pinentry fails live before touching ~/.gnupg; --dry-run warns cleanly without creating ~/.gnupg
set +e
sg_miss_out="$(PINENTRY_GNOME_BIN="$sg_case/no-such-pinentry" run_sg_cmd --setup-gpg gnome 2>&1)"
sg_miss_rc=$?
set -e
if [[ $sg_miss_rc -eq 0 || "$sg_miss_out" != *"Pinentry executable not found"* || -e "$sg_case/home/.gnupg" || -s "$sg_case/gpgconf.log" ]]; then
  sg_ok=0
  sg_report+=" [missing-live rc=$sg_miss_rc out=$sg_miss_out]"
fi

set +e
sg_miss_dry_out="$(PINENTRY_GNOME_BIN="$sg_case/no-such-pinentry" run_sg_cmd --setup-gpg gnome --dry-run 2>&1)"
sg_miss_dry_rc=$?
set -e
if [[ $sg_miss_dry_rc -ne 0 || "$sg_miss_dry_out" != *"WARNING: Pinentry executable not found"* || "$sg_miss_dry_out" != *"would create"* || -e "$sg_case/home/.gnupg" ]]; then
  sg_ok=0
  sg_report+=" [missing-dry rc=$sg_miss_dry_rc out=$sg_miss_dry_out]"
fi

# Live create, 0700/0600 permissions, reload, and idempotent rerun
set +e
sg_cr_out="$(run_sg_cmd --setup-gpg gnome 2>&1)"
sg_cr_rc=$?
set -e
sg_conf="$sg_case/home/.gnupg/gpg-agent.conf"
if [[ $sg_cr_rc -ne 0 || ! -f "$sg_conf" ||
  "$(stat -c %a "$sg_case/home/.gnupg")" != "700" ||
  "$(stat -c %a "$sg_conf")" != "600" ||
  "$sg_cr_out" != *"saves in the password manager"*/docs/gpg-agent.md* ||
  "$(wc -l <"$sg_case/gpgconf.log")" -ne 1 ]] ||
  ! grep -Fxq "pinentry-program $sg_case/bin/pinentry-gnome3" "$sg_conf" ||
  grep -Fq "enable-ssh-support" "$sg_conf"; then
  sg_ok=0
  sg_report+=" [create rc=$sg_cr_rc out=$sg_cr_out]"
fi

set +e
sg_idem_out="$(run_sg_cmd --setup-gpg gnome 2>&1)"
sg_idem_rc=$?
set -e
if [[ $sg_idem_rc -ne 0 || "$sg_idem_out" != *"already up to date"* || "$sg_idem_out" == *"password manager"* || "$(wc -l <"$sg_case/gpgconf.log")" -ne 1 ]]; then
  sg_ok=0
  sg_report+=" [idempotent rc=$sg_idem_rc out=$sg_idem_out]"
fi

# Switch to kwallet + --gpg-ssh. Repeating the setup without --gpg-ssh, with this or another pinentry, keeps the SSH
# support and says how to turn it off; remove and a new setup do that.
set +e
sg_kw_out="$(run_sg_cmd --setup-gpg kwallet --gpg-ssh 2>&1)"
sg_kw_rc=$?
set -e
if [[ $sg_kw_rc -ne 0 || "$(wc -l <"$sg_case/gpgconf.log")" -ne 2 ]] ||
  ! grep -Fxq "pinentry-program $sg_case/bin/pinentry-qt" "$sg_conf" ||
  ! grep -Fxq "enable-ssh-support" "$sg_conf" ||
  grep -Fq "pinentry-gnome3" "$sg_conf"; then
  sg_ok=0
  sg_report+=" [kwallet-ssh rc=$sg_kw_rc out=$sg_kw_out]"
fi

sg_keep_note=" + enable-ssh-support as before; to turn it off, run --setup-gpg remove first)"
sg_keep_dry="$(run_sg_cmd --setup-gpg gnome --dry-run 2>&1)" || sg_keep_dry+=" [failed]"
sg_keep_out="$(run_sg_cmd --setup-gpg kwallet 2>&1)" || sg_keep_out+=" [failed]"
sg_keep_other_out="$(run_sg_cmd --setup-gpg gnome 2>&1)" || sg_keep_other_out+=" [failed]"
if [[ "$sg_keep_dry" != *"($sg_case/bin/pinentry-gnome3$sg_keep_note"* || "$sg_keep_dry" == *"[failed]" ||
  "$sg_keep_out" != *"is already up to date in $sg_conf ($sg_case/bin/pinentry-qt$sg_keep_note"* || "$sg_keep_out" == *"[failed]" ||
  "$sg_keep_other_out" != *"(gnome: $sg_case/bin/pinentry-gnome3$sg_keep_note"* || "$sg_keep_other_out" == *"[failed]" ||
  "$(wc -l <"$sg_case/gpgconf.log")" -ne 3 || "$(grep -Fxc "enable-ssh-support" "$sg_conf")" -ne 1 ]] ||
  ! grep -Fxq "pinentry-program $sg_case/bin/pinentry-gnome3" "$sg_conf"; then
  sg_ok=0
  sg_report+=" [keep-ssh dry=$sg_keep_dry out=$sg_keep_out other=$sg_keep_other_out]"
fi
sg_nossh_out="$(run_sg_cmd --setup-gpg remove 2>&1 && run_sg_cmd --setup-gpg kwallet 2>&1)" || sg_nossh_out+=" [failed]"
if [[ "$sg_nossh_out" == *"[failed]" || "$sg_nossh_out" == *enable-ssh-support* ]] ||
  ! grep -Fxq "pinentry-program $sg_case/bin/pinentry-qt" "$sg_conf" || grep -Fq "enable-ssh-support" "$sg_conf"; then
  sg_ok=0
  sg_report+=" [drop-ssh out=$sg_nossh_out]"
fi
sed -i '4,$d' "$sg_case/gpgconf.log" # the rows below count on from three reloads

# Auto resolution via install-choices / pam-keyring / pacman
printf 'de=plasma\n' >"$sg_case/home/.local/state/lightxdm/install-choices"
set +e
sg_auto_pl_out="$(run_sg_cmd --setup-gpg auto --dry-run 2>&1)"
sg_auto_pl_rc=$?
set -e
printf 'de=sway\n' >"$sg_case/home/.local/state/lightxdm/install-choices"
printf 'kwallet\n' >"$sg_case/etc/lightxdm/pam-keyring"
set +e
sg_auto_ck_out="$(run_sg_cmd --setup-gpg auto --dry-run 2>&1)"
sg_auto_ck_rc=$?
set -e
printf 'gnome\n' >"$sg_case/etc/lightxdm/pam-keyring"
set +e
sg_auto_cg_out="$(run_sg_cmd --setup-gpg auto --dry-run 2>&1)"
sg_auto_cg_rc=$?
set -e
rm -f "$sg_case/home/.local/state/lightxdm/install-choices" "$sg_case/etc/lightxdm/pam-keyring"
set +e
sg_auto_pac_out="$(FAKE_PACMAN_PKG=plasma-desktop run_sg_cmd --setup-gpg auto --dry-run 2>&1)"
sg_auto_pac_rc=$?
set -e
if [[ $sg_auto_pl_rc -ne 0 || "$sg_auto_pl_out" != *"GPG configuration (kwallet):"* ||
  $sg_auto_ck_rc -ne 0 || "$sg_auto_ck_out" != *"GPG configuration (kwallet):"* ||
  $sg_auto_cg_rc -ne 0 || "$sg_auto_cg_out" != *"GPG configuration (gnome):"* ||
  $sg_auto_pac_rc -ne 0 || "$sg_auto_pac_out" != *"GPG configuration (kwallet):"* ]]; then
  sg_ok=0
  sg_report+=" [auto pl=$sg_auto_pl_rc ck=$sg_auto_ck_rc cg=$sg_auto_cg_rc pac=$sg_auto_pac_rc]"
fi

# A failed copy of the existing file while appending fails the run, keeps it byte-identical, and skips the reload
sg_cat_fail_bin="$sg_case/cat_fail_bin"
sg_real_cat="$(command -v cat)"
mkdir -p "$sg_cat_fail_bin"
cat >"$sg_cat_fail_bin/cat" <<SHIM
#!/bin/bash
[[ "\${1:-}" != "$sg_conf" ]] || exit 1
exec "$sg_real_cat" "\$@"
SHIM
chmod +x "$sg_cat_fail_bin/cat"
printf 'default-cache-ttl 3600\n' >"$sg_conf"
sg_keep_sha="$(sha256sum <"$sg_conf")"
sg_keep_reloads="$(wc -l <"$sg_case/gpgconf.log")"
set +e
sg_cpfail_out="$(PATH="$sg_cat_fail_bin:$PATH" run_sg_cmd --setup-gpg gnome 2>&1)"
sg_cpfail_rc=$?
set -e
if [[ $sg_cpfail_rc -eq 0 || "$sg_cpfail_out" != *"Failed writing GPG configuration to $sg_conf"* ||
  "$(sha256sum <"$sg_conf")" != "$sg_keep_sha" ||
  "$(wc -l <"$sg_case/gpgconf.log")" -ne "$sg_keep_reloads" ]]; then
  sg_ok=0
  sg_report+=" [append-copy-fail rc=$sg_cpfail_rc out=$sg_cpfail_out conf=$(cat "$sg_conf")]"
fi

# Preserve non-managed lines on update and remove, plus complete unlink when file had only managed block
printf 'default-cache-ttl 3600' >"$sg_conf"
chmod 640 "$sg_conf"
set +e
sg_app_out="$(run_sg_cmd --setup-gpg gnome 2>&1)"
sg_app_rc=$?
set -e
if [[ $sg_app_rc -ne 0 || "$(stat -c %a "$sg_conf")" != 600 ||
  "$(wc -l <"$sg_case/gpgconf.log")" -ne $((sg_keep_reloads + 1)) ]] ||
  ! cmp -s "$sg_conf" <(printf '%s\n' 'default-cache-ttl 3600' "$GPG_CONF_BEGIN" \
    "pinentry-program $sg_case/bin/pinentry-gnome3" "$GPG_CONF_END"); then
  sg_ok=0
  sg_report+=" [append after unterminated setting rc=$sg_app_rc out=$sg_app_out]"
fi

set +e
sg_rm_dry_out="$(run_sg_cmd --setup-gpg remove --dry-run 2>&1)"
sg_rm_dry_rc=$?
set -e
if [[ $sg_rm_dry_rc -ne 0 || "$sg_rm_dry_out" != *"would remove managed lightXDM block"* || "$(wc -l <"$sg_case/gpgconf.log")" -ne 4 ]]; then
  sg_ok=0
  sg_report+=" [remove-dry rc=$sg_rm_dry_rc out=$sg_rm_dry_out]"
fi

# A failed remainder-content probe during remove fails both --dry-run and live without deleting,
# reporting removal, changing mode, reloading gpg-agent, or leaking temporary files
sg_grep_fail_bin="$sg_case/grep_fail_bin"
sg_probe_tmp="$sg_case/probe_tmp"
sg_real_grep="$(command -v grep)"
mkdir -p "$sg_grep_fail_bin" "$sg_probe_tmp"
cat >"$sg_grep_fail_bin/grep" <<SHIM
#!/bin/bash
for sg_arg in "\$@"; do
  [[ "\$sg_arg" != '[^[:space:]]' ]] || exit 2
done
exec "$sg_real_grep" "\$@"
SHIM
chmod +x "$sg_grep_fail_bin/grep"
chmod 640 "$sg_conf"
sg_probe_sha="$(sha256sum <"$sg_conf")"
sg_probe_reloads="$(wc -l <"$sg_case/gpgconf.log")"
set +e
sg_rm_probe_dry_out="$(TMPDIR="$sg_probe_tmp" PATH="$sg_grep_fail_bin:$PATH" run_sg_cmd --setup-gpg remove --dry-run 2>&1)"
sg_rm_probe_dry_rc=$?
set -e
if [[ $sg_rm_probe_dry_rc -eq 0 || "$sg_rm_probe_dry_out" != *"Failed inspecting remaining GPG configuration in $sg_conf"* ||
  "$sg_rm_probe_dry_out" == *"would remove"* || "$sg_rm_probe_dry_out" == *"Removed"* ||
  ! -f "$sg_conf" || "$(sha256sum <"$sg_conf")" != "$sg_probe_sha" || "$(stat -c %a "$sg_conf")" != "640" ||
  "$(wc -l <"$sg_case/gpgconf.log")" -ne "$sg_probe_reloads" ||
  -n "$(ls -A "$sg_probe_tmp")" || "$(ls -A "$sg_case/home/.gnupg")" != "gpg-agent.conf" ]]; then
  sg_ok=0
  sg_report+=" [remove-probe-fail-dry rc=$sg_rm_probe_dry_rc out=$sg_rm_probe_dry_out mode=$(stat -c %a "$sg_conf" 2>/dev/null || echo missing) reloads=$(wc -l <"$sg_case/gpgconf.log") tmp=$(ls -A "$sg_probe_tmp")]"
fi
set +e
sg_rm_probe_out="$(TMPDIR="$sg_probe_tmp" PATH="$sg_grep_fail_bin:$PATH" run_sg_cmd --setup-gpg remove 2>&1)"
sg_rm_probe_rc=$?
set -e
if [[ $sg_rm_probe_rc -eq 0 || "$sg_rm_probe_out" != *"Failed inspecting remaining GPG configuration in $sg_conf"* ||
  "$sg_rm_probe_out" == *"would remove"* || "$sg_rm_probe_out" == *"Removed"* ||
  ! -f "$sg_conf" || "$(sha256sum <"$sg_conf")" != "$sg_probe_sha" || "$(stat -c %a "$sg_conf")" != "640" ||
  "$(wc -l <"$sg_case/gpgconf.log")" -ne "$sg_probe_reloads" ||
  -n "$(ls -A "$sg_probe_tmp")" || "$(ls -A "$sg_case/home/.gnupg")" != "gpg-agent.conf" ]]; then
  sg_ok=0
  sg_report+=" [remove-probe-fail-live rc=$sg_rm_probe_rc out=$sg_rm_probe_out mode=$(stat -c %a "$sg_conf" 2>/dev/null || echo missing) reloads=$(wc -l <"$sg_case/gpgconf.log") tmp=$(ls -A "$sg_probe_tmp")]"
fi

set +e
sg_rm_out="$(run_sg_cmd --setup-gpg remove 2>&1)"
sg_rm_rc=$?
set -e
if [[ $sg_rm_rc -ne 0 || ! -f "$sg_conf" || "$(wc -l <"$sg_case/gpgconf.log")" -ne 5 ]] ||
  ! grep -Fxq "default-cache-ttl 3600" "$sg_conf" ||
  grep -Fq "pinentry-program" "$sg_conf"; then
  sg_ok=0
  sg_report+=" [remove-partial rc=$sg_rm_rc out=$sg_rm_out]"
fi

rm -f "$sg_conf"
run_sg_cmd --setup-gpg gnome >/dev/null 2>&1
set +e
sg_rm_full_dry_out="$(run_sg_cmd --setup-gpg remove --dry-run 2>&1)"
sg_rm_full_dry_rc=$?
set -e
if [[ $sg_rm_full_dry_rc -ne 0 || "$sg_rm_full_dry_out" != *"would remove $sg_conf (only managed lightXDM block present)"* ||
  ! -f "$sg_conf" || "$(wc -l <"$sg_case/gpgconf.log")" -ne 6 ]]; then
  sg_ok=0
  sg_report+=" [remove-full-dry rc=$sg_rm_full_dry_rc out=$sg_rm_full_dry_out]"
fi
set +e
sg_rm_full_out="$(run_sg_cmd --setup-gpg remove 2>&1)"
sg_rm_full_rc=$?
set -e
if [[ $sg_rm_full_rc -ne 0 || -e "$sg_conf" || "$(wc -l <"$sg_case/gpgconf.log")" -ne 7 ]]; then
  sg_ok=0
  sg_report+=" [remove-full rc=$sg_rm_full_rc out=$sg_rm_full_out]"
fi

# An unmanaged pinentry stays untouched even when the proposed replacement is missing.
printf 'pinentry-program %s/bin/pinentry-qt\n' "$sg_case" >"$sg_conf"
sg_unm_sha="$(sha256sum <"$sg_conf")"
set +e
sg_unm_out="$(PINENTRY_GNOME_BIN="$sg_case/no-such-pinentry" run_sg_cmd --setup-gpg gnome 2>&1)"
sg_unm_rc=$?
set -e
if [[ $sg_unm_rc -ne 0 || "$sg_unm_out" != *"Existing unmanaged pinentry-program already configured"* ||
  "$(sha256sum <"$sg_conf")" != "$sg_unm_sha" ||
  "$(wc -l <"$sg_case/gpgconf.log")" -ne 7 ]]; then
  sg_ok=0
  sg_report+=" [unmanaged rc=$sg_unm_rc out=$sg_unm_out]"
fi

# --gpg-ssh says it was not applied when that unmanaged pinentry-program leaves the file untouched
sg_unm_reloads="$(wc -l <"$sg_case/gpgconf.log")"
set +e
sg_unm_gssh_out="$(run_sg_cmd --setup-gpg gnome --gpg-ssh 2>&1)"
sg_unm_gssh_rc=$?
sg_unm_gssh_dry_out="$(PINENTRY_GNOME_BIN="$sg_case/no-such-pinentry" run_sg_cmd --setup-gpg gnome --gpg-ssh --dry-run 2>&1)"
sg_unm_gssh_dry_rc=$?
set -e
if [[ $sg_unm_gssh_rc -ne 0 || "$sg_unm_gssh_out" != *"leaving untouched; --gpg-ssh not applied: add enable-ssh-support to $sg_conf yourself"* ||
  $sg_unm_gssh_dry_rc -ne 0 || "$sg_unm_gssh_dry_out" != *"(leaving untouched); --gpg-ssh not applied: add enable-ssh-support to $sg_conf yourself"* ||
  "$sg_unm_gssh_dry_out" == *"Pinentry executable not found"* || "$(sha256sum <"$sg_conf")" != "$sg_unm_sha" ||
  "$(wc -l <"$sg_case/gpgconf.log")" -ne "$sg_unm_reloads" ]]; then
  sg_ok=0
  sg_report+=" [unmanaged-gpg-ssh rc=$sg_unm_gssh_rc out=$sg_unm_gssh_out dry_rc=$sg_unm_gssh_dry_rc dry=$sg_unm_gssh_dry_out]"
fi

# No such note, nor a refused-line one, when the managed block already enables SSH support next to an unmanaged
# pinentry-program
printf '# >>> lightXDM GPG setup >>>\npinentry-program /usr/bin/pinentry-qt\nenable-ssh-support\n# <<< lightXDM GPG setup <<<\npinentry-program /usr/bin/pinentry-curses\n' >"$sg_conf"
sg_unm_mssh_sha="$(sha256sum <"$sg_conf")"
set +e
sg_unm_mssh_out="$(run_sg_cmd --setup-gpg gnome --gpg-ssh 2>&1)"
sg_unm_mssh_rc=$?
set -e
if [[ $sg_unm_mssh_rc -ne 0 || "$sg_unm_mssh_out" != *"Existing unmanaged pinentry-program already configured"* ||
  "$sg_unm_mssh_out" == *"not applied"* || "$sg_unm_mssh_out" == *"fix or remove"* ||
  "$(sha256sum <"$sg_conf")" != "$sg_unm_mssh_sha" ]]; then
  sg_ok=0
  sg_report+=" [unmanaged-managed-ssh rc=$sg_unm_mssh_rc out=$sg_unm_mssh_out]"
fi

# Nor when an unmanaged enable-ssh-support line sits next to that unmanaged pinentry-program
printf 'pinentry-program /usr/bin/pinentry-curses\nenable-ssh-support\n' >"$sg_conf"
sg_unm_ossh_sha="$(sha256sum <"$sg_conf")"
set +e
sg_unm_ossh_out="$(run_sg_cmd --setup-gpg gnome --gpg-ssh 2>&1)"
sg_unm_ossh_rc=$?
set -e
if [[ $sg_unm_ossh_rc -ne 0 || "$sg_unm_ossh_out" != *"Existing unmanaged pinentry-program already configured"* ||
  "$sg_unm_ossh_out" == *"not applied"* || "$(sha256sum <"$sg_conf")" != "$sg_unm_ossh_sha" ]]; then
  sg_ok=0
  sg_report+=" [unmanaged-outside-ssh rc=$sg_unm_ossh_rc out=$sg_unm_ossh_out]"
fi

# --setup-gpg <gnome|kwallet|auto> --gpg-replace-pinentry and restore on --setup-gpg remove
setup_gpg_replace_pinentry_case() (
  local root="$TMP_DIR/setup_gpg_replace_pinentry"
  local gnupghome="$root/home/.custom-gnupg"
  local conf="$gnupghome/gpg-agent.conf"
  local out="" rc=0 orig_sha="" cur_sha="" reloads=0 uid=""
  rm -rf -- "$root"
  mkdir -p "$root/home/.local/state/lightxdm" "$root/etc/lightxdm" "$root/etc/pam.d" "$root/bin"
  mkdir -m 0700 "$gnupghome"

  printf '%s\n' '#!/usr/bin/env bash' 'exit 0' >"$root/bin/pinentry-gnome3"
  printf '%s\n' '#!/usr/bin/env bash' 'exit 0' >"$root/bin/pinentry-qt"
  printf '%s\n' '#!/usr/bin/env bash' "printf '%s\n' \"\$*\" >>\"$root/gpgconf.log\"" 'exit 0' >"$root/bin/gpgconf"
  printf '%s\n' '#!/usr/bin/env bash' "printf '%s\n' \"\$*\" >>\"$root/gpg-connect-agent.log\"" 'exit 0' >"$root/bin/gpg-connect-agent"
  printf '%s\n' '#!/usr/bin/env bash' 'exit 1' >"$root/bin/pacman"
  cat >"$root/bin/sudo" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"${RP_SUDO_LOG:-/dev/null}"
[[ -z "${RP_SUDO_APPEND:-}" ]] || printf '# edited during install\n' >>"$RP_SUDO_APPEND"
while [[ $# -gt 0 ]]; do
  case "$1" in
    -v | -k | -K | -n | -S) shift ;;
    -p) shift 2 ;;
    --) shift; break ;;
    -*) shift ;;
    *) break ;;
  esac
done
if [[ $# -eq 0 ]]; then
  exit 0
fi
"$@"
EOF
  chmod +x "$root/bin/pinentry-gnome3" "$root/bin/pinentry-qt" "$root/bin/gpgconf" \
    "$root/bin/gpg-connect-agent" "$root/bin/pacman" "$root/bin/sudo"
  printf '%s\n%s\n%s\n' '#%PAM-1.0' 'auth       include      system-local-login' 'session    include      system-local-login' >"$root/etc/pam.d/login"
  : >"$root/gpgconf.log"
  : >"$root/gpg-connect-agent.log"
  : >"$root/sudo.log"
  uid="$(id -u)"

  run_rp_cmd() {
    env -u SUDO_USER \
      GNUPGHOME="$gnupghome" \
      PATH="$root/bin:$PATH" \
      HOME="$root/home" \
      USER="testuser" \
      XDG_STATE_HOME="$root/home/.local/state" \
      LOGIN_FILE="$root/etc/pam.d/login" \
      PAM_KEYRING_STATE="$root/etc/lightxdm/pam-keyring" \
      PAM_LOGIN_BASE_STATE="$root/etc/lightxdm/pam-login-base" \
      DM_STATE_FILE="$root/etc/lightxdm/disabled-display-managers" \
      GNOME_SESSION_TYPE_DEST="$root/etc/lightxdm/gnome-session-type.conf" \
      DISPLAY_MANAGER_LINK="$root/etc/systemd/system/display-manager.service" \
      AUTOLOGIN_DROPIN_DIR="$root/etc/systemd/system/getty@tty1.service.d" \
      SYSTEMD_RUN_DIR="$root/run/systemd" \
      RP_SUDO_LOG="$root/sudo.log" \
      PINENTRY_GNOME_BIN="$root/bin/pinentry-gnome3" \
      PINENTRY_QT_BIN="$root/bin/pinentry-qt" \
      bash "$REPO_ROOT/install.sh" "$@"
  }

  printf 'default-cache-ttl 600\npinentry-program /usr/bin/pinentry-curses\n' >"$conf"
  chmod 640 "$conf"
  cp -- "$conf" "$root/orig.conf"
  orig_sha="$(sha256sum <"$conf")"

  # (b) --dry-run previews commenting out 1 line and leaves the file untouched with no reload or sudo
  rc=0
  out="$(run_rp_cmd --setup-gpg gnome --gpg-replace-pinentry --dry-run 2>&1)" || rc=$?
  if [[ $rc -ne 0 || "$out" != *"would comment out 1 pinentry-program line(s) and add the managed block"* ||
    "$(sha256sum <"$conf")" != "$orig_sha" || "$(stat -c %a "$conf")" != "640" ||
    -s "$root/gpgconf.log" || -s "$root/sudo.log" ]]; then
    echo "row(b) dry-run failed: rc=$rc out=$out mode=$(stat -c %a "$conf") gpgconf=$(cat "$root/gpgconf.log")"
    return 1
  fi

  # (g) without --gpg-replace-pinentry, unmanaged file stays untouched with the original message
  rc=0
  out="$(run_rp_cmd --setup-gpg gnome 2>&1)" || rc=$?
  if [[ $rc -ne 0 || "$out" != *"Existing unmanaged pinentry-program already configured"* ||
    "$out" != *"leaving untouched"* || "$(sha256sum <"$conf")" != "$orig_sha" ||
    -s "$root/gpgconf.log" || -s "$root/sudo.log" ]]; then
    echo "row(g) without-flag failed: rc=$rc out=$out gpgconf=$(cat "$root/gpgconf.log")"
    return 1
  fi

  # (a) live replace comments out the unmanaged line under '# lightXDM replaced: ', adds block, keeps mode/owner, reloads agent
  rc=0
  out="$(run_rp_cmd --setup-gpg gnome --gpg-replace-pinentry 2>&1)" || rc=$?
  if [[ $rc -ne 0 || "$(stat -c %a "$conf")" != "640" || "$(stat -c %u "$conf")" != "$uid" ||
    "$(cat "$root/gpgconf.log")" != "--kill gpg-agent" || -s "$root/sudo.log" ||
    "$(ls -A "$gnupghome")" != "gpg-agent.conf" ]] ||
    ! grep -Fxq "default-cache-ttl 600" "$conf" ||
    ! grep -Fxq "# lightXDM replaced: pinentry-program /usr/bin/pinentry-curses" "$conf" ||
    ! grep -Fxq "# >>> lightXDM GPG setup >>>" "$conf" ||
    ! grep -Fxq "pinentry-program $root/bin/pinentry-gnome3" "$conf" ||
    ! grep -Fxq "# <<< lightXDM GPG setup <<<" "$conf"; then
    echo "row(a) live replace failed: rc=$rc out=$out mode=$(stat -c %a "$conf") gpgconf=$(cat "$root/gpgconf.log") conf=$(cat "$conf")"
    return 1
  fi

  # (c) --setup-gpg remove restores the original line byte-for-byte, removes the block, keeps mode, and reloads agent
  cur_sha="$(sha256sum <"$conf")"
  rc=0
  out="$(run_rp_cmd --setup-gpg remove --dry-run 2>&1)" || rc=$?
  if [[ $rc -ne 0 || "$out" != *"restore 1 replaced pinentry-program line(s)"* ||
    "$(sha256sum <"$conf")" != "$cur_sha" || "$(wc -l <"$root/gpgconf.log")" -ne 1 ]]; then
    echo "row(c) remove dry-run failed: rc=$rc out=$out"
    return 1
  fi

  rc=0
  out="$(run_rp_cmd --setup-gpg remove 2>&1)" || rc=$?
  if [[ $rc -ne 0 || "$(stat -c %a "$conf")" != "640" ||
    "$(wc -l <"$root/gpgconf.log")" -ne 2 || "$(tail -n 1 "$root/gpgconf.log")" != "--kill gpg-agent" ||
    -s "$root/sudo.log" ]] ||
    ! cmp -s "$conf" "$root/orig.conf"; then
    echo "row(c) remove restore failed: rc=$rc out=$out mode=$(stat -c %a "$conf") conf=$(cat "$conf")"
    return 1
  fi

  # Multiple unmanaged lines (including leading whitespace) are all commented out and restored byte-for-byte
  printf 'pinentry-program /usr/bin/pinentry-tty\n  pinentry-program /usr/bin/pinentry-curses\n' >"$conf"
  chmod 640 "$conf"
  cp -- "$conf" "$root/multi.conf"
  reloads="$(wc -l <"$root/gpgconf.log")"
  rc=0
  out="$(run_rp_cmd --setup-gpg gnome --gpg-replace-pinentry --dry-run 2>&1)" || rc=$?
  if [[ $rc -ne 0 || "$out" != *"would comment out 2 pinentry-program line(s) and add the managed block"* ]] ||
    ! cmp -s "$conf" "$root/multi.conf"; then
    echo "multi-line dry-run failed: rc=$rc out=$out"
    return 1
  fi
  rc=0
  out="$(run_rp_cmd --setup-gpg gnome --gpg-replace-pinentry 2>&1)" || rc=$?
  if [[ $rc -ne 0 || "$(wc -l <"$root/gpgconf.log")" -ne $((reloads + 1)) ]] ||
    ! grep -Fxq "# lightXDM replaced: pinentry-program /usr/bin/pinentry-tty" "$conf" ||
    ! grep -Fxq "# lightXDM replaced:   pinentry-program /usr/bin/pinentry-curses" "$conf"; then
    echo "multi-line replace failed: rc=$rc out=$out conf=$(cat "$conf")"
    return 1
  fi
  rc=0
  out="$(run_rp_cmd --setup-gpg remove 2>&1)" || rc=$?
  if [[ $rc -ne 0 || "$(stat -c %a "$conf")" != "640" ]] || ! cmp -s "$conf" "$root/multi.conf"; then
    echo "multi-line remove restore failed: rc=$rc out=$out conf=$(cat "$conf")"
    return 1
  fi

  # A last line without a newline stays a line of its own in front of the managed block
  printf 'pinentry-program /usr/bin/pinentry-curses\nmax-cache-ttl 7200' >"$conf"
  rc=0
  out="$(run_rp_cmd --setup-gpg gnome --gpg-replace-pinentry 2>&1)" || rc=$?
  if [[ $rc -ne 0 ]] || ! grep -Fxq "max-cache-ttl 7200" "$conf" || ! grep -Fxq "# >>> lightXDM GPG setup >>>" "$conf"; then
    echo "replace without a final newline failed: rc=$rc out=$out conf=$(cat "$conf")"
    return 1
  fi
  cp -- "$root/orig.conf" "$conf"
  chmod 640 "$conf"

  # (d) remove while a new uncommented pinentry-program line exists keeps '# lightXDM replaced:' commented and logs a note
  rc=0
  out="$(run_rp_cmd --setup-gpg gnome --gpg-replace-pinentry 2>&1)" || rc=$?
  if [[ $rc -ne 0 ]]; then
    echo "row(d) setup failed: rc=$rc out=$out"
    return 1
  fi
  printf 'pinentry-program /usr/bin/pinentry-tty\n' >>"$conf"
  cur_sha="$(sha256sum <"$conf")"
  reloads="$(wc -l <"$root/gpgconf.log")"
  rc=0
  out="$(run_rp_cmd --setup-gpg remove --dry-run 2>&1)" || rc=$?
  if [[ $rc -ne 0 || "$out" != *"commented because another pinentry-program line is present"* ||
    "$(sha256sum <"$conf")" != "$cur_sha" || "$(wc -l <"$root/gpgconf.log")" -ne "$reloads" ]]; then
    echo "row(d) remove-with-other dry-run failed: rc=$rc out=$out"
    return 1
  fi

  rc=0
  out="$(run_rp_cmd --setup-gpg remove 2>&1)" || rc=$?
  if [[ $rc -ne 0 || "$out" != *"Note: leaving 1 '# lightXDM replaced:' line(s) commented"* ||
    "$(stat -c %a "$conf")" != "640" || "$(wc -l <"$root/gpgconf.log")" -ne $((reloads + 1)) ||
    -s "$root/sudo.log" ]] ||
    ! grep -Fxq "# lightXDM replaced: pinentry-program /usr/bin/pinentry-curses" "$conf" ||
    ! grep -Fxq "pinentry-program /usr/bin/pinentry-tty" "$conf" ||
    grep -Fq "# >>> lightXDM GPG setup >>>" "$conf"; then
    echo "row(d) remove-with-other failed: rc=$rc out=$out conf=$(cat "$conf")"
    return 1
  fi

  # Hand-written '# lightXDM replaced: ' lines that do not wrap pinentry-program stay commented and uncounted on remove
  printf 'pinentry-program /usr/bin/pinentry-curses\n# lightXDM replaced: use-standard-socket\n' >"$conf"
  chmod 640 "$conf"
  cp -- "$conf" "$root/non-pinentry.conf"
  rc=0
  out="$(run_rp_cmd --setup-gpg gnome --gpg-replace-pinentry 2>&1)" || rc=$?
  if [[ $rc -ne 0 ]] ||
    ! grep -Fxq "# lightXDM replaced: pinentry-program /usr/bin/pinentry-curses" "$conf" ||
    ! grep -Fxq "# lightXDM replaced: use-standard-socket" "$conf"; then
    echo "non-pinentry-prefix setup failed: rc=$rc out=$out conf=$(cat "$conf")"
    return 1
  fi
  cur_sha="$(sha256sum <"$conf")"
  reloads="$(wc -l <"$root/gpgconf.log")"
  rc=0
  out="$(run_rp_cmd --setup-gpg remove --dry-run 2>&1)" || rc=$?
  if [[ $rc -ne 0 || "$out" != *"restore 1 replaced pinentry-program line(s)"* ||
    "$(sha256sum <"$conf")" != "$cur_sha" || "$(wc -l <"$root/gpgconf.log")" -ne "$reloads" ]]; then
    echo "non-pinentry-prefix remove dry-run failed: rc=$rc out=$out"
    return 1
  fi
  rc=0
  out="$(run_rp_cmd --setup-gpg remove 2>&1)" || rc=$?
  if [[ $rc -ne 0 || "$out" != *"restored 1 replaced pinentry-program line(s)"* ||
    "$(stat -c %a "$conf")" != "640" || "$(wc -l <"$root/gpgconf.log")" -ne $((reloads + 1)) ||
    -s "$root/sudo.log" ]] || ! cmp -s "$conf" "$root/non-pinentry.conf"; then
    echo "non-pinentry-prefix remove failed: rc=$rc out=$out mode=$(stat -c %a "$conf") conf=$(cat "$conf")"
    return 1
  fi

  # A conf with only a non-pinentry '# lightXDM replaced: ' line restores nothing (none 0) and leaves it commented byte-for-byte
  printf '# lightXDM replaced: use-standard-socket\n# >>> lightXDM GPG setup >>>\npinentry-program %s\n# <<< lightXDM GPG setup <<<\n' \
    "$root/bin/pinentry-gnome3" >"$conf"
  printf '# lightXDM replaced: use-standard-socket\n' >"$root/only-non-pinentry.conf"
  chmod 640 "$conf"
  cur_sha="$(sha256sum <"$conf")"
  reloads="$(wc -l <"$root/gpgconf.log")"
  rc=0
  out="$(run_rp_cmd --setup-gpg remove --dry-run 2>&1)" || rc=$?
  if [[ $rc -ne 0 || "$out" != *"would remove managed lightXDM block from $conf"* ||
    "$out" == *"restore"* || "$out" == *"commented because"* ||
    "$(sha256sum <"$conf")" != "$cur_sha" || "$(wc -l <"$root/gpgconf.log")" -ne "$reloads" ]]; then
    echo "only-non-pinentry-prefix remove dry-run failed: rc=$rc out=$out"
    return 1
  fi
  rc=0
  out="$(run_rp_cmd --setup-gpg remove 2>&1)" || rc=$?
  if [[ $rc -ne 0 || "$out" != *"Removed lightXDM GPG setup block from $conf."* ||
    "$out" == *"restored"* || "$out" == *"Note: leaving"* ||
    "$(stat -c %a "$conf")" != "640" || "$(wc -l <"$root/gpgconf.log")" -ne $((reloads + 1)) ||
    -s "$root/sudo.log" ]] || ! cmp -s "$conf" "$root/only-non-pinentry.conf"; then
    echo "only-non-pinentry-prefix remove failed: rc=$rc out=$out mode=$(stat -c %a "$conf") conf=$(cat "$conf")"
    return 1
  fi

  # Block-less file with a '# lightXDM replaced:' pinentry line: --dry-run previews "would restore" untouched,
  # and live --setup-gpg remove restores it byte-for-byte, keeps its mode, and reloads gpg-agent
  printf 'default-cache-ttl 600\n# lightXDM replaced: pinentry-program /usr/bin/pinentry-curses\n' >"$conf"
  chmod 640 "$conf"
  cur_sha="$(sha256sum <"$conf")"
  reloads="$(wc -l <"$root/gpgconf.log")"
  rc=0
  out="$(run_rp_cmd --setup-gpg remove --dry-run 2>&1)" || rc=$?
  if [[ $rc -ne 0 || "$out" != *"no managed lightXDM block in $conf; would restore 1 replaced pinentry-program line(s)"* ||
    "$(sha256sum <"$conf")" != "$cur_sha" || "$(stat -c %a "$conf")" != "640" ||
    "$(wc -l <"$root/gpgconf.log")" -ne "$reloads" || -s "$root/sudo.log" ]]; then
    echo "blockless-restore dry-run failed: rc=$rc out=$out mode=$(stat -c %a "$conf")"
    return 1
  fi
  rc=0
  out="$(run_rp_cmd --setup-gpg remove 2>&1)" || rc=$?
  if [[ $rc -ne 0 || "$out" != *"No managed lightXDM GPG block found in $conf; restored 1 replaced pinentry-program line(s)."* ||
    "$(stat -c %a "$conf")" != "640" || "$(stat -c %u "$conf")" != "$uid" ||
    "$(wc -l <"$root/gpgconf.log")" -ne $((reloads + 1)) || "$(tail -n 1 "$root/gpgconf.log")" != "--kill gpg-agent" ||
    "$(ls -A "$gnupghome")" != "gpg-agent.conf" || -s "$root/sudo.log" ]] ||
    ! cmp -s "$conf" "$root/orig.conf"; then
    echo "blockless-restore live failed: rc=$rc out=$out mode=$(stat -c %a "$conf") conf=$(cat "$conf")"
    return 1
  fi

  # Block-less file with a '# lightXDM replaced:' pinentry line and another uncommented pinentry-program line
  # stays untouched with no reload and logs the note (both --dry-run and live)
  printf 'default-cache-ttl 600\n# lightXDM replaced: pinentry-program /usr/bin/pinentry-curses\npinentry-program /usr/bin/pinentry-tty\n' >"$conf"
  chmod 640 "$conf"
  cur_sha="$(sha256sum <"$conf")"
  reloads="$(wc -l <"$root/gpgconf.log")"
  rc=0
  out="$(run_rp_cmd --setup-gpg remove --dry-run 2>&1)" || rc=$?
  if [[ $rc -ne 0 || "$out" != *"no managed lightXDM block in $conf"* ||
    "$out" != *"leaving 1 '# lightXDM replaced:' line(s) commented because another pinentry-program line is present"* ||
    "$(sha256sum <"$conf")" != "$cur_sha" || "$(stat -c %a "$conf")" != "640" ||
    "$(wc -l <"$root/gpgconf.log")" -ne "$reloads" || -s "$root/sudo.log" ]]; then
    echo "blockless-skipped dry-run failed: rc=$rc out=$out"
    return 1
  fi
  rc=0
  out="$(run_rp_cmd --setup-gpg remove 2>&1)" || rc=$?
  if [[ $rc -ne 0 || "$out" != *"Note: leaving 1 '# lightXDM replaced:' line(s) commented in $conf because another pinentry-program line is present."* ||
    "$out" != *"No managed lightXDM GPG block found in $conf; leaving untouched."* ||
    "$(sha256sum <"$conf")" != "$cur_sha" || "$(stat -c %a "$conf")" != "640" ||
    "$(wc -l <"$root/gpgconf.log")" -ne "$reloads" || -s "$root/sudo.log" ]]; then
    echo "blockless-skipped live failed: rc=$rc out=$out conf=$(cat "$conf")"
    return 1
  fi

  # Block-less file with only a non-pinentry '# lightXDM replaced:' line stays untouched with today's message and no reload
  printf '# lightXDM replaced: use-standard-socket\n' >"$conf"
  chmod 640 "$conf"
  cur_sha="$(sha256sum <"$conf")"
  reloads="$(wc -l <"$root/gpgconf.log")"
  rc=0
  out="$(run_rp_cmd --setup-gpg remove --dry-run 2>&1)" || rc=$?
  if [[ $rc -ne 0 || "$out" != *"no managed lightXDM block in $conf (leaving untouched)"* ||
    "$out" == *"would restore"* || "$out" == *"commented because"* ||
    "$(sha256sum <"$conf")" != "$cur_sha" || "$(wc -l <"$root/gpgconf.log")" -ne "$reloads" ]]; then
    echo "blockless-non-pinentry dry-run failed: rc=$rc out=$out"
    return 1
  fi
  rc=0
  out="$(run_rp_cmd --setup-gpg remove 2>&1)" || rc=$?
  if [[ $rc -ne 0 || "$out" != *"No managed lightXDM GPG block found in $conf; leaving untouched."* ||
    "$out" == *"restored"* || "$out" == *"Note: leaving"* ||
    "$(sha256sum <"$conf")" != "$cur_sha" || "$(stat -c %a "$conf")" != "640" ||
    "$(wc -l <"$root/gpgconf.log")" -ne "$reloads" || -s "$root/sudo.log" ]]; then
    echo "blockless-non-pinentry live failed: rc=$rc out=$out conf=$(cat "$conf")"
    return 1
  fi

  # Existing managed block + outside unmanaged line + --gpg-ssh updates the block in place and comments out the outside line
  printf '# >>> lightXDM GPG setup >>>\npinentry-program /nonexistent/pinentry\n# <<< lightXDM GPG setup <<<\npinentry-program /nonexistent/pinentry-curses\n' >"$conf"
  chmod 640 "$conf"
  reloads="$(wc -l <"$root/gpgconf.log")"
  rc=0
  out="$(run_rp_cmd --setup-gpg kwallet --gpg-replace-pinentry --gpg-ssh 2>&1)" || rc=$?
  if [[ $rc -ne 0 || "$(stat -c %a "$conf")" != "640" ||
    "$(wc -l <"$root/gpgconf.log")" -ne $((reloads + 1)) ||
    "$(grep -Fxc "# >>> lightXDM GPG setup >>>" "$conf")" -ne 1 ]] ||
    ! grep -Fxq "# lightXDM replaced: pinentry-program /nonexistent/pinentry-curses" "$conf" ||
    ! grep -Fxq "pinentry-program $root/bin/pinentry-qt" "$conf" ||
    ! grep -Fxq "enable-ssh-support" "$conf"; then
    echo "replace-with-existing-block failed: rc=$rc out=$out conf=$(cat "$conf")"
    return 1
  fi

  # (e) --gpg-replace-pinentry alone or with remove is refused before touching files or reloading
  cur_sha="$(sha256sum <"$conf")"
  reloads="$(wc -l <"$root/gpgconf.log")"
  for bad_args in "--gpg-replace-pinentry" "--setup-gpg remove --gpg-replace-pinentry"; do
    read -r -a bad_argv <<<"$bad_args"
    rc=0
    out="$(run_rp_cmd "${bad_argv[@]}" 2>&1)" || rc=$?
    if [[ $rc -eq 0 || "$out" != *"--gpg-replace-pinentry requires --setup-gpg <gnome|kwallet|auto>."* ||
      "$(sha256sum <"$conf")" != "$cur_sha" || "$(wc -l <"$root/gpgconf.log")" -ne "$reloads" ||
      -s "$root/sudo.log" ]]; then
      echo "row(e) refusal($bad_args) failed: rc=$rc out=$out"
      return 1
    fi
  done

  # Symlinked gpg-agent.conf is still refused even with --gpg-replace-pinentry
  rm -f -- "$conf"
  printf 'pinentry-program /usr/bin/pinentry-curses\n' >"$root/symlink-target"
  ln -s "$root/symlink-target" "$conf"
  reloads="$(wc -l <"$root/gpgconf.log")"
  rc=0
  out="$(run_rp_cmd --setup-gpg gnome --gpg-replace-pinentry 2>&1)" || rc=$?
  rm -f -- "$conf"
  if [[ $rc -eq 0 || "$out" != *"Refusing symlinked GPG agent config"* ||
    "$(cat "$root/symlink-target")" != "pinentry-program /usr/bin/pinentry-curses" ||
    "$(wc -l <"$root/gpgconf.log")" -ne "$reloads" ]]; then
    echo "symlink refusal failed: rc=$rc out=$out"
    return 1
  fi

  # (f) file modified between validation and write hits the checksum guard and refuses without overwriting or reloading
  printf 'pinentry-program /usr/bin/pinentry-curses\n' >"$conf"
  chmod 640 "$conf"
  reloads="$(wc -l <"$root/gpgconf.log")"
  rc=0
  out="$(RP_SUDO_APPEND="$conf" run_rp_cmd --de plasma --no-packages --setup-gpg auto --gpg-replace-pinentry 2>&1)" || rc=$?
  if [[ $rc -eq 0 || "$out" != *"GPG configuration changed since validation"* ||
    "$(wc -l <"$root/gpgconf.log")" -ne "$reloads" ]] ||
    ! grep -Fxq "pinentry-program /usr/bin/pinentry-curses" "$conf" ||
    ! grep -Fxq "# edited during install" "$conf" ||
    grep -Fq "# lightXDM replaced:" "$conf" ||
    grep -Fq "# >>> lightXDM GPG setup >>>" "$conf"; then
    echo "row(f) checksum-guard failed: rc=$rc out=$out conf=$(cat "$conf")"
    return 1
  fi
  return 0
)
if sg_rp_out="$(setup_gpg_replace_pinentry_case 2>&1)"; then
  pass "install.sh --setup-gpg --gpg-replace-pinentry comments out unmanaged pinentry-program lines, preserves mode, guards checksum/symlinks, and restores on remove"
else
  fail "install.sh --setup-gpg --gpg-replace-pinentry: $sg_rp_out"
fi
rm -rf -- "$TMP_DIR/setup_gpg_replace_pinentry"

printf '# >>> lightXDM GPG setup >>>\npinentry-program /usr/bin/pinentry-qt\n' >"$sg_conf"
sg_mal_sudo_log="$sg_case/sudo-malformed.log"
: >"$sg_mal_sudo_log"
set +e
sg_mal_out="$(SG_SUDO_LOG="$sg_mal_sudo_log" run_sg_cmd --setup-gpg gnome </dev/null 2>&1)"
sg_mal_rc=$?
set -e
sg_mal_want="incomplete lightXDM GPG markers"
sg_mal_hits="$(grep -Fc -- "$sg_mal_want" <<<"$sg_mal_out" || true)"
if [[ $sg_mal_rc -eq 0 || "$sg_mal_out" != *"$sg_mal_want"* || $sg_mal_hits -ne 1 || -s "$sg_mal_sudo_log" ]]; then
  sg_ok=0
  sg_report+=" [malformed rc=$sg_mal_rc hits=$sg_mal_hits sudo=$(cat "$sg_mal_sudo_log") out=$sg_mal_out]"
fi
rm -f "$sg_conf"

# gpg-agent refuses the whole file for an enable-ssh-support line with trailing text or a pinentry-program line without
# a value, so --setup-gpg and its --dry-run stop on one outside the block, leaving the file and the agent alone
for sg_ref_name in ssh-only ssh-block bare-only; do
  sg_ref_what="an enable-ssh-support line with trailing text"
  sg_ref_args=(--setup-gpg kwallet --gpg-ssh)
  case "$sg_ref_name" in
    ssh-only) printf 'enable-ssh-support # for ssh keys\n' >"$sg_conf" ;;
    ssh-block)
      printf '# >>> lightXDM GPG setup >>>\npinentry-program %s/bin/pinentry-qt\n# <<< lightXDM GPG setup <<<\nenable-ssh-support # for ssh keys\n' \
        "$sg_case" >"$sg_conf"
      ;;
    bare-only)
      printf 'pinentry-program\n' >"$sg_conf"
      sg_ref_what="a pinentry-program line without a value"
      sg_ref_args=(--setup-gpg kwallet)
      ;;
  esac
  sg_ref_sha="$(sha256sum <"$sg_conf")"
  sg_ref_reloads="$(wc -l <"$sg_case/gpgconf.log")"
  sg_ref_sudo_log="$sg_case/sudo-refused-${sg_ref_name}.log"
  sg_ref_dry_sudo_log="$sg_case/sudo-refused-${sg_ref_name}-dry.log"
  : >"$sg_ref_sudo_log"
  : >"$sg_ref_dry_sudo_log"
  set +e
  sg_ref_out="$(SG_SUDO_LOG="$sg_ref_sudo_log" run_sg_cmd "${sg_ref_args[@]}" </dev/null 2>&1)"
  sg_ref_rc=$?
  sg_ref_dry_out="$(SG_SUDO_LOG="$sg_ref_dry_sudo_log" run_sg_cmd "${sg_ref_args[@]}" --dry-run </dev/null 2>&1)"
  sg_ref_dry_rc=$?
  set -e
  sg_ref_want="$sg_conf has $sg_ref_what — fix or remove that line (gpg-agent does not start with it)."
  sg_ref_hits="$(grep -Fc -- "$sg_ref_want" <<<"$sg_ref_out" || true)"
  sg_ref_dry_hits="$(grep -Fc -- "$sg_ref_want" <<<"$sg_ref_dry_out" || true)"
  if [[ $sg_ref_rc -ne 1 || "$sg_ref_out" != *"$sg_ref_want"* || $sg_ref_hits -ne 1 || -s "$sg_ref_sudo_log" ||
    $sg_ref_dry_rc -ne 1 || "$sg_ref_dry_out" != *"$sg_ref_want"* || $sg_ref_dry_hits -ne 1 || -s "$sg_ref_dry_sudo_log" ||
    "$(sha256sum <"$sg_conf")" != "$sg_ref_sha" || "$(wc -l <"$sg_case/gpgconf.log")" -ne "$sg_ref_reloads" ]]; then
    sg_ok=0
    sg_report+=" [refused-line($sg_ref_name) rc=$sg_ref_rc hits=$sg_ref_hits sudo=$(cat "$sg_ref_sudo_log") out=$sg_ref_out dry_rc=$sg_ref_dry_rc dry_hits=$sg_ref_dry_hits dry_sudo=$(cat "$sg_ref_dry_sudo_log") dry=$sg_ref_dry_out]"
  fi
done

# Next to an unmanaged pinentry-program line the block stays as it is too, so --setup-gpg names a block line gpg-agent
# refuses, with --doctor's remedy; an enable-ssh-support line with trailing text enables no SSH support either, so
# --gpg-ssh still says it was not applied
printf '# >>> lightXDM GPG setup >>>\npinentry-program /usr/bin/pinentry-qt\nenable-ssh-support # x\n# <<< lightXDM GPG setup <<<\npinentry-program /usr/bin/pinentry-curses\n' >"$sg_conf"
sg_unm_bssh_sha="$(sha256sum <"$sg_conf")"
sg_unm_bssh_reloads="$(wc -l <"$sg_case/gpgconf.log")"
set +e
sg_unm_bssh_out="$(run_sg_cmd --setup-gpg kwallet --gpg-ssh 2>&1)"
sg_unm_bssh_rc=$?
set -e
sg_unm_bssh_want="leaving untouched; $sg_conf has an enable-ssh-support line with trailing text in lightXDM's block — fix or remove that line (gpg-agent does not start with it); --gpg-ssh not applied: add enable-ssh-support to $sg_conf yourself."
if [[ $sg_unm_bssh_rc -ne 0 || "$sg_unm_bssh_out" != *"$sg_unm_bssh_want"* ||
  "$(sha256sum <"$sg_conf")" != "$sg_unm_bssh_sha" || "$(wc -l <"$sg_case/gpgconf.log")" -ne "$sg_unm_bssh_reloads" ]]; then
  sg_ok=0
  sg_report+=" [unmanaged-block-ssh-trailing rc=$sg_unm_bssh_rc out=$sg_unm_bssh_out]"
fi

# The same for a value-less pinentry-program line in the block, live, in --dry-run and with --gpg-ssh
printf '# >>> lightXDM GPG setup >>>\npinentry-program\n# <<< lightXDM GPG setup <<<\npinentry-program /usr/bin/pinentry-curses\n' >"$sg_conf"
sg_unm_bare_sha="$(sha256sum <"$sg_conf")"
sg_unm_bare_reloads="$(wc -l <"$sg_case/gpgconf.log")"
sg_unm_bare_note="$sg_conf has a pinentry-program line without a value in lightXDM's block — fix or remove that line (gpg-agent does not start with it)"
for sg_unm_bare_mode in live dry-run gpg-ssh; do
  sg_unm_bare_args=(--setup-gpg kwallet)
  sg_unm_bare_want="leaving untouched; $sg_unm_bare_note."
  case "$sg_unm_bare_mode" in
    dry-run)
      sg_unm_bare_args+=(--dry-run)
      sg_unm_bare_want="(leaving untouched); $sg_unm_bare_note"
      ;;
    gpg-ssh)
      sg_unm_bare_args+=(--gpg-ssh)
      sg_unm_bare_want="leaving untouched; $sg_unm_bare_note; --gpg-ssh not applied: add enable-ssh-support to $sg_conf yourself."
      ;;
  esac
  set +e
  sg_unm_bare_out="$(run_sg_cmd "${sg_unm_bare_args[@]}" 2>&1)"
  sg_unm_bare_rc=$?
  set -e
  if [[ $sg_unm_bare_rc -ne 0 || "$sg_unm_bare_out" != *"$sg_unm_bare_want"* ||
    "$(sha256sum <"$sg_conf")" != "$sg_unm_bare_sha" || "$(wc -l <"$sg_case/gpgconf.log")" -ne "$sg_unm_bare_reloads" ]]; then
    sg_ok=0
    sg_report+=" [unmanaged-block-bare-pinentry($sg_unm_bare_mode) rc=$sg_unm_bare_rc out=$sg_unm_bare_out]"
  fi
done
rm -f "$sg_conf"

# GNUPGHOME containment & symlink safety
# These runs are live: run them from $sg_case so the relative and refused paths stay in the sandbox, and fail on any write there.
for bad_gnupg in "gnupg" "$sg_case/outside-gnupg" "$sg_case/home/.gnupg/../other"; do
  set +e
  sg_env_out="$(cd "$sg_case" && GNUPGHOME="$bad_gnupg" PATH="$sg_case/bin:$PATH" HOME="$sg_case/home" USER=testuser \
    PINENTRY_GNOME_BIN="$sg_case/bin/pinentry-gnome3" bash "$REPO_ROOT/install.sh" --setup-gpg gnome 2>&1)"
  sg_env_rc=$?
  set -e
  if [[ $sg_env_rc -eq 0 || -e "$sg_case/outside-gnupg" || -e "$sg_case/gnupg" || -e "$sg_case/home/other" ]]; then
    sg_ok=0
    sg_report+=" [bad_gnupg($bad_gnupg) rc=$sg_env_rc out=$sg_env_out]"
  fi
done

set +e
sg_custom_dir_out="$(GNUPGHOME="$sg_case/home/.config/custom-gnupg" PATH="$sg_case/bin:$PATH" HOME="$sg_case/home" USER=testuser \
  PINENTRY_GNOME_BIN="$sg_case/bin/pinentry-gnome3" bash "$REPO_ROOT/install.sh" --setup-gpg gnome 2>&1)"
sg_custom_dir_rc=$?
sg_custom_slash_out="$(GNUPGHOME="$sg_case/home/.config/custom-gnupg/" PATH="$sg_case/bin:$PATH" HOME="$sg_case/home" USER=testuser \
  PINENTRY_GNOME_BIN="$sg_case/bin/pinentry-gnome3" bash "$REPO_ROOT/install.sh" --setup-gpg gnome 2>&1)"
sg_custom_slash_rc=$?
set -e
if [[ $sg_custom_dir_rc -ne 0 || $sg_custom_slash_rc -ne 0 || "$sg_custom_slash_out" != *"already up to date"* ||
  "$(stat -c %a "$sg_case/home/.config/custom-gnupg")" != "700" ||
  "$(stat -c %a "$sg_case/home/.config/custom-gnupg/gpg-agent.conf")" != "600" ]]; then
  sg_ok=0
  sg_report+=" [custom-gnupghome rc=$sg_custom_dir_rc slash_rc=$sg_custom_slash_rc out=$sg_custom_dir_out slash_out=$sg_custom_slash_out]"
fi

# Multiline GNUPGHOME with a valid nondefault in-home prefix must never create, replace, delete, or propose the prefix
sg_ml_prefix="$sg_case/home/.config/custom-gnupg"
sg_ml_conf="$sg_ml_prefix/gpg-agent.conf"
sg_ml_env="$sg_ml_prefix"$'\n'"extra"
sg_ml_sha="$(sha256sum <"$sg_ml_conf")"
sg_ml_reloads="$(wc -l <"$sg_case/gpgconf.log")"
for sg_ml_args in \
  "--setup-gpg remove --dry-run" \
  "--setup-gpg remove" \
  "--setup-gpg kwallet --dry-run" \
  "--setup-gpg kwallet"; do
  read -r -a sg_ml_argv <<<"$sg_ml_args"
  set +e
  sg_ml_out="$(GNUPGHOME="$sg_ml_env" PATH="$sg_case/bin:$PATH" HOME="$sg_case/home" USER=testuser \
    PINENTRY_GNOME_BIN="$sg_case/bin/pinentry-gnome3" PINENTRY_QT_BIN="$sg_case/bin/pinentry-qt" \
    bash "$REPO_ROOT/install.sh" "${sg_ml_argv[@]}" 2>&1)"
  sg_ml_rc=$?
  set -e
  if [[ $sg_ml_rc -eq 0 || "$sg_ml_out" != *"Refusing unsafe GNUPGHOME path: newlines are not allowed."* ||
    "$sg_ml_out" == *"'..' segments"* || "$sg_ml_out" == *"would "* || ! -f "$sg_ml_conf" ||
    "$(sha256sum <"$sg_ml_conf")" != "$sg_ml_sha" || "$(wc -l <"$sg_case/gpgconf.log")" -ne "$sg_ml_reloads" ]]; then
    sg_ok=0
    sg_report+=" [multiline-gnupghome-managed($sg_ml_args) rc=$sg_ml_rc out=$sg_ml_out]"
  fi
done

printf 'default-cache-ttl 900\npinentry-program /usr/bin/pinentry-curses\n' >"$sg_ml_conf"
sg_ml_unm_sha="$(sha256sum <"$sg_ml_conf")"
for sg_ml_args in \
  "--setup-gpg kwallet --gpg-replace-pinentry --dry-run" \
  "--setup-gpg kwallet --gpg-replace-pinentry"; do
  read -r -a sg_ml_argv <<<"$sg_ml_args"
  set +e
  sg_ml_out="$(GNUPGHOME="$sg_ml_env" PATH="$sg_case/bin:$PATH" HOME="$sg_case/home" USER=testuser \
    PINENTRY_GNOME_BIN="$sg_case/bin/pinentry-gnome3" PINENTRY_QT_BIN="$sg_case/bin/pinentry-qt" \
    bash "$REPO_ROOT/install.sh" "${sg_ml_argv[@]}" 2>&1)"
  sg_ml_rc=$?
  set -e
  if [[ $sg_ml_rc -eq 0 || "$sg_ml_out" != *"Refusing unsafe GNUPGHOME path: newlines are not allowed."* ||
    "$sg_ml_out" == *"'..' segments"* || "$sg_ml_out" == *"would "* ||
    "$(sha256sum <"$sg_ml_conf")" != "$sg_ml_unm_sha" || "$(wc -l <"$sg_case/gpgconf.log")" -ne "$sg_ml_reloads" ]]; then
    sg_ok=0
    sg_report+=" [multiline-gnupghome-replace($sg_ml_args) rc=$sg_ml_rc out=$sg_ml_out]"
  fi
done

sg_ml_new_prefix="$sg_case/home/.config/ml-gnupg-new"
for sg_ml_args in "--setup-gpg gnome --dry-run" "--setup-gpg gnome"; do
  read -r -a sg_ml_argv <<<"$sg_ml_args"
  set +e
  sg_ml_out="$(GNUPGHOME="$sg_ml_new_prefix"$'\n'"extra" PATH="$sg_case/bin:$PATH" HOME="$sg_case/home" USER=testuser \
    PINENTRY_GNOME_BIN="$sg_case/bin/pinentry-gnome3" bash "$REPO_ROOT/install.sh" "${sg_ml_argv[@]}" 2>&1)"
  sg_ml_rc=$?
  set -e
  if [[ $sg_ml_rc -eq 0 || "$sg_ml_out" != *"Refusing unsafe GNUPGHOME path: newlines are not allowed."* ||
    "$sg_ml_out" == *"would "* || -e "$sg_ml_new_prefix" || "$(wc -l <"$sg_case/gpgconf.log")" -ne "$sg_ml_reloads" ]]; then
    sg_ok=0
    sg_report+=" [multiline-gnupghome-create($sg_ml_args) rc=$sg_ml_rc out=$sg_ml_out]"
  fi
done

set +e
sg_ml_st_out="$(env -u SUDO_USER GNUPGHOME="$sg_ml_env" PATH="$sg_case/bin:$PATH" HOME="$sg_case/home" USER=testuser \
  XDG_STATE_HOME="$sg_case/home/.local/state" LOGIN_FILE="$sg_case/etc/pam.d/login" \
  PAM_KEYRING_STATE="$sg_case/etc/lightxdm/pam-keyring" DM_STATE_FILE="$sg_case/etc/lightxdm/disabled-display-managers" \
  AUTOLOGIN_DROPIN_DIR="$sg_case/etc/systemd/system/getty@tty1.service.d" \
  bash "$REPO_ROOT/install.sh" --status --json 2>"$sg_case/ml_st.err")"
sg_ml_st_rc=$?
sg_ml_doc_out="$(env -u SUDO_USER GNUPGHOME="$sg_ml_env" PATH="$sg_case/bin:$PATH" HOME="$sg_case/home" USER=testuser \
  XDG_STATE_HOME="$sg_case/home/.local/state" LOGIN_FILE="$sg_case/etc/pam.d/login" \
  PAM_KEYRING_STATE="$sg_case/etc/lightxdm/pam-keyring" DM_STATE_FILE="$sg_case/etc/lightxdm/disabled-display-managers" \
  AUTOLOGIN_DROPIN_DIR="$sg_case/etc/systemd/system/getty@tty1.service.d" \
  bash "$REPO_ROOT/install.sh" --doctor --json 2>"$sg_case/ml_doc.err")"
set -e
if [[ $sg_ml_st_rc -ne 0 || -s "$sg_case/ml_st.err" || -s "$sg_case/ml_doc.err" ]] ||
  ! ST="$sg_ml_st_out" DOC="$sg_ml_doc_out" PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
st = json.loads(os.environ["ST"])["gpg_setup"]
assert st["state"] == "outside-home" and st["path"] is None, st
doc = {c["name"]: c for c in json.loads(os.environ["DOC"])["checks"]}
assert doc["GPG agent setup"]["status"] == "warn" and "outside HOME" in doc["GPG agent setup"]["detail"], doc
PY
then
  sg_ok=0
  sg_report+=" [multiline-gnupghome-quiet rc=$sg_ml_st_rc st_err=$(cat "$sg_case/ml_st.err") doc_err=$(cat "$sg_case/ml_doc.err") st=$sg_ml_st_out doc=$sg_ml_doc_out]"
fi

printf 'keep\n' >"$sg_case/symlink-target"
ln -s "$sg_case/symlink-target" "$sg_conf"
set +e
sg_sym_f_out="$(run_sg_cmd --setup-gpg gnome 2>&1)"
sg_sym_f_rc=$?
set -e
rm -f "$sg_conf"
if [[ $sg_sym_f_rc -eq 0 || "$sg_sym_f_out" != *"Refusing symlinked GPG agent config"* || "$(cat "$sg_case/symlink-target")" != "keep" ]]; then
  sg_ok=0
  sg_report+=" [symlink-file rc=$sg_sym_f_rc out=$sg_sym_f_out]"
fi

rmdir "$sg_case/home/.gnupg"
ln -s "$sg_case/bin" "$sg_case/home/.gnupg"
set +e
sg_sym_d_out="$(run_sg_cmd --setup-gpg gnome 2>&1)"
sg_sym_d_rc=$?
set -e
rm -f "$sg_case/home/.gnupg"
if [[ $sg_sym_d_rc -eq 0 || "$sg_sym_d_out" != *"Refusing symlinked directory for GPG configuration"* ]]; then
  sg_ok=0
  sg_report+=" [symlink-dir rc=$sg_sym_d_rc out=$sg_sym_d_out]"
fi

# Combined --dry-run --de plasma --setup-gpg auto --gpg-ssh previews without side effects
set +e
sg_comb_dry_out="$(run_sg_cmd --dry-run --de plasma --setup-gpg auto --gpg-ssh 2>&1)"
sg_comb_dry_rc=$?
set -e
if [[ $sg_comb_dry_rc -ne 0 || "$sg_comb_dry_out" != *"GPG configuration (kwallet): would create"* ||
  "$sg_comb_dry_out" != *"+ enable-ssh-support"* || -e "$sg_case/home/.gnupg" ]]; then
  sg_ok=0
  sg_report+=" [combined-dry rc=$sg_comb_dry_rc out=$sg_comb_dry_out]"
fi

# --setup-gpg remove no-ops, unmanaged enable-ssh-support preservation, root refusal, and combined live installs
rm -rf "$sg_case/home/.gnupg"
set +e
sg_rm_missing_out="$(run_sg_cmd --setup-gpg remove 2>&1)"
sg_rm_missing_rc=$?
set -e
if [[ $sg_rm_missing_rc -ne 0 || "$sg_rm_missing_out" != *"No GPG configuration found"* || -e "$sg_case/home/.gnupg" ]]; then
  sg_ok=0
  sg_report+=" [remove-missing rc=$sg_rm_missing_rc out=$sg_rm_missing_out]"
fi

mkdir -m 0700 "$sg_case/home/.gnupg"
printf 'default-cache-ttl 3600\n' >"$sg_conf"
set +e
sg_rm_unm_out="$(run_sg_cmd --setup-gpg remove 2>&1)"
sg_rm_unm_rc=$?
set -e
if [[ $sg_rm_unm_rc -ne 0 || "$sg_rm_unm_out" != *"No managed lightXDM GPG block found"* ||
  "$(cat "$sg_conf")" != "default-cache-ttl 3600" ]]; then
  sg_ok=0
  sg_report+=" [remove-unmanaged rc=$sg_rm_unm_rc out=$sg_rm_unm_out]"
fi

printf 'enable-ssh-support\n' >"$sg_conf"
set +e
sg_unm_ssh_out="$(run_sg_cmd --setup-gpg gnome --gpg-ssh 2>&1)"
sg_unm_ssh_rc=$?
set -e
if [[ $sg_unm_ssh_rc -ne 0 || "$sg_unm_ssh_out" != *"enable-ssh-support already configured outside managed block"* ||
  "$(grep -Fc 'enable-ssh-support' "$sg_conf")" -ne 1 ]] ||
  ! grep -Fxq "pinentry-program $sg_case/bin/pinentry-gnome3" "$sg_conf"; then
  sg_ok=0
  sg_report+=" [unmanaged-ssh rc=$sg_unm_ssh_rc out=$sg_unm_ssh_out conf=$(cat "$sg_conf")]"
fi

if [[ $can_unshare -eq 1 ]]; then
  set +e
  sg_root_out="$(unshare -r env -u SUDO_USER -u GNUPGHOME PATH="$sg_case/bin:$PATH" HOME="$sg_case/home" USER=testuser \
    PINENTRY_GNOME_BIN="$sg_case/bin/pinentry-gnome3" bash "$REPO_ROOT/install.sh" --setup-gpg gnome 2>&1)"
  sg_root_rc=$?
  set -e
  if [[ $sg_root_rc -eq 0 || "$sg_root_out" != *"Do not run --setup-gpg standalone as root"* ]]; then
    sg_ok=0
    sg_report+=" [standalone-root rc=$sg_root_rc out=$sg_root_out]"
  fi
fi

# Combined live --de plasma --no-packages --setup-gpg auto --gpg-ssh: pre-sudo failure aborts before sudo; valid pinentry applies both
rm -rf "$sg_case/home/.gnupg" "$sg_case/home/.wayland-session" "$sg_case/home/.bash_profile"
printf '%s\n%s\n%s\n' '#%PAM-1.0' 'auth       include      system-local-login' 'session    include      system-local-login' >"$sg_case/etc/pam.d/login"
: >"$sg_case/sudo.log"
set +e
sg_comb_presudo_out="$(MACHINE_OWNER_FILE="$sg_case/etc/new-owner/owner-uid" SG_SUDO_LOG="$sg_case/sudo.log" PINENTRY_QT_BIN="$sg_case/no-such-pinentry-qt" \
  run_sg_cmd --de plasma --no-packages --setup-gpg auto --gpg-ssh 2>&1)"
sg_comb_presudo_rc=$?
set -e
if [[ $sg_comb_presudo_rc -eq 0 || "$sg_comb_presudo_out" != *"Pinentry executable not found"* ||
  -s "$sg_case/sudo.log" || -e "$sg_case/etc/new-owner" || -e "$sg_case/home/.gnupg" || -e "$sg_case/home/.wayland-session" ]]; then
  sg_ok=0
  sg_report+=" [combined-presudo rc=$sg_comb_presudo_rc sudo=$(cat "$sg_case/sudo.log") out=$sg_comb_presudo_out]"
fi

# A line outside the block that gpg-agent refuses also aborts it before sudo, not at the --setup-gpg step after the
# install steps
mkdir -p "$sg_case/home/.gnupg"
printf 'pinentry-program %s/bin/pinentry-gnome3\nenable-ssh-support # for ssh keys\n' "$sg_case" >"$sg_conf"
: >"$sg_case/sudo.log"
set +e
sg_comb_ref_out="$(SG_SUDO_LOG="$sg_case/sudo.log" PINENTRY_QT_BIN="$sg_case/no-such-pinentry-qt" \
  run_sg_cmd --de plasma --no-packages --setup-gpg kwallet 2>&1)"
sg_comb_ref_rc=$?
set -e
if [[ $sg_comb_ref_rc -eq 0 || -s "$sg_case/sudo.log" || -e "$sg_case/home/.wayland-session" ||
  "$sg_comb_ref_out" != *"$sg_conf has an enable-ssh-support line with trailing text — fix or remove that line (gpg-agent does not start with it)."* ]]; then
  sg_ok=0
  sg_report+=" [combined-presudo-refused-line rc=$sg_comb_ref_rc sudo=$(cat "$sg_case/sudo.log") out=$sg_comb_ref_out]"
fi
rm -rf "$sg_case/home/.gnupg"

: >"$sg_case/sudo.log"
set +e
sg_comb_live_out="$(SG_SUDO_LOG="$sg_case/sudo.log" run_sg_cmd --de plasma --no-packages --setup-gpg auto --gpg-ssh 2>&1)"
sg_comb_live_rc=$?
set -e
if [[ $sg_comb_live_rc -ne 0 || ! -s "$sg_case/sudo.log" || ! -f "$sg_conf" ]] ||
  ! grep -Fxq "pinentry-program $sg_case/bin/pinentry-qt" "$sg_conf" ||
  ! grep -Fxq "enable-ssh-support" "$sg_conf" ||
  ! grep -Fq "pam_kwallet5.so" "$sg_case/etc/pam.d/login"; then
  sg_ok=0
  sg_report+=" [combined-live rc=$sg_comb_live_rc out=$sg_comb_live_out]"
fi

# The desktop launcher is installed even when an unmanaged pinentry needs no Qt replacement.
rm -f "$sg_case/home/.wayland-session"
printf 'pinentry-program %s/bin/pinentry-gnome3\n' "$sg_case" >"$sg_conf"
sg_comb_unm_sha="$(sha256sum <"$sg_conf")"
sg_comb_unm_reloads="$(wc -l <"$sg_case/gpgconf.log")"
set +e
sg_comb_unm_out="$(PINENTRY_QT_BIN="$sg_case/no-such-pinentry-qt" run_sg_cmd --de plasma --no-packages --setup-gpg auto 2>&1)"
sg_comb_unm_rc=$?
set -e
if [[ $sg_comb_unm_rc -ne 0 || "$sg_comb_unm_out" != *"Existing unmanaged pinentry-program already configured"* ||
  ! -f "$sg_case/home/.wayland-session" || "$(sha256sum <"$sg_conf")" != "$sg_comb_unm_sha" ||
  "$(wc -l <"$sg_case/gpgconf.log")" -ne "$sg_comb_unm_reloads" ]]; then
  sg_ok=0
  sg_report+=" [combined-unmanaged rc=$sg_comb_unm_rc out=$sg_comb_unm_out]"
fi

# A GPG config edited after validation, while the install runs, is left as the user wrote it.
rm -f "$sg_case/home/.wayland-session"
printf 'default-cache-ttl 600\n' >"$sg_conf"
set +e
sg_comb_stale_out="$(SG_SUDO_APPEND="$sg_conf" run_sg_cmd --de plasma --no-packages --setup-gpg auto 2>&1)"
sg_comb_stale_rc=$?
set -e
if [[ $sg_comb_stale_rc -eq 0 || "$sg_comb_stale_out" != *"GPG configuration changed since validation"* ]] ||
  grep -q 'pinentry-program' "$sg_conf" || ! grep -Fxq '# edited during install' "$sg_conf"; then
  sg_ok=0
  sg_report+=" [combined-stale rc=$sg_comb_stale_rc out=$sg_comb_stale_out]"
fi

# Combined live --install-session --keyring kwallet --setup-gpg auto resolves context_keyring over default gnome
rm -rf "$sg_case/home/.gnupg" "$sg_case/home/.wayland-session" "$sg_case/home/.config" "$sg_case/etc/lightxdm/pam-keyring"
mkdir -p "$sg_case/wayland-sessions"
cat >"$sg_case/wayland-sessions/sway.desktop" <<'EOF'
[Desktop Entry]
Name=Sway
Exec=sway
DesktopNames=sway
Type=Application
EOF
printf '%s\n%s\n%s\n' '#%PAM-1.0' 'auth       include      system-local-login' 'session    include      system-local-login' >"$sg_case/etc/pam.d/login"
set +e
sg_isess_gpg_out="$(SG_SUDO_LOG="$sg_case/sudo.log" WAYLAND_SESSIONS_DIR="$sg_case/wayland-sessions" \
  run_sg_cmd --install-session "$sg_case/wayland-sessions/sway.desktop" --keyring kwallet --setup-gpg auto 2>&1)"
sg_isess_gpg_rc=$?
set -e
if [[ $sg_isess_gpg_rc -ne 0 || ! -f "$sg_conf" ]] ||
  ! grep -Fxq "pinentry-program $sg_case/bin/pinentry-qt" "$sg_conf" ||
  grep -Fq "enable-ssh-support" "$sg_conf" ||
  ! grep -Fq "pam_kwallet5.so" "$sg_case/etc/pam.d/login"; then
  sg_ok=0
  sg_report+=" [install-session-gpg rc=$sg_isess_gpg_rc out=$sg_isess_gpg_out]"
fi
rm -rf "$sg_case/home/.gnupg" "$sg_case/home/.wayland-session" "$sg_case/home/.bash_profile" "$sg_case/home/.config" \
  "$sg_case/home/.gpg-agent-gnome" "$sg_case/etc/lightxdm/pam-keyring" "$sg_case/etc/lightxdm/pam-login-base" \
  "$sg_case/home/.local/state/lightxdm/install-choices" "$sg_case/home/.local/state/lightxdm/installed-dotfiles" \
  "$sg_case/etc/pam.d/login.lightxdm.bak"
printf '%s\n' '#%PAM-1.0' >"$sg_case/etc/pam.d/login"

# Fallback to readable LOGIN_FILE pam_kwallet5.so when pam-keyring missing, and refuse directory pinentry
rm -f "$sg_case/etc/lightxdm/pam-keyring" "$sg_case/home/.local/state/lightxdm/install-choices"
printf '%s\n%s\n' '#%PAM-1.0' 'auth       [default=ignore]   pam_kwallet5.so' >"$sg_case/etc/pam.d/login"
set +e
sg_pam_kw_out="$(run_sg_cmd --setup-gpg auto --dry-run 2>&1)"
sg_pam_kw_rc=$?
printf 'de=sway\n' >"$sg_case/home/.local/state/lightxdm/install-choices"
sg_pam_sway_out="$(run_sg_cmd --setup-gpg auto --dry-run 2>&1)"
sg_pam_sway_rc=$?
sg_pin_dir_out="$(PINENTRY_GNOME_BIN="$sg_case/bin" run_sg_cmd --setup-gpg gnome 2>&1)"
sg_pin_dir_rc=$?
sg_pin_dir_dry_out="$(PINENTRY_GNOME_BIN="$sg_case/bin" run_sg_cmd --setup-gpg gnome --dry-run 2>&1)"
sg_pin_dir_dry_rc=$?
set -e
rm -f "$sg_case/home/.local/state/lightxdm/install-choices"
printf '%s\n' '#%PAM-1.0' >"$sg_case/etc/pam.d/login"
if [[ $sg_pam_kw_rc -ne 0 || "$sg_pam_kw_out" != *"GPG configuration (kwallet):"* ||
  $sg_pam_sway_rc -ne 0 || "$sg_pam_sway_out" != *"GPG configuration (kwallet):"* ||
  $sg_pin_dir_rc -eq 0 || "$sg_pin_dir_out" != *"Pinentry executable not found or not executable"* ||
  $sg_pin_dir_dry_rc -ne 0 || "$sg_pin_dir_dry_out" != *"WARNING: Pinentry executable not found"* ]]; then
  sg_ok=0
  sg_report+=" [pam-kwallet-or-dirpin kw_rc=$sg_pam_kw_rc sway_rc=$sg_pam_sway_rc dir_rc=$sg_pin_dir_rc]"
fi

# Read-only --status [--json] and --doctor [--json] GPG setup observability
rm -rf "$sg_case/home/.gnupg"
set +e
sg_st_miss="$(run_sg_cmd --status --json 2>"$sg_case/st_miss.err")"
sg_st_miss_rc=$?
sg_doc_miss="$(run_sg_cmd --doctor --json 2>"$sg_case/doc_miss.err")"
set -e
if [[ $sg_st_miss_rc -ne 0 || -s "$sg_case/st_miss.err" || -s "$sg_case/doc_miss.err" ]] ||
  ! ST="$sg_st_miss" DOC="$sg_doc_miss" PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
s = json.loads(os.environ["ST"])
d = json.loads(os.environ["DOC"])
assert s["gpg_setup"]["state"] == "missing", s["gpg_setup"]
assert s["gpg_setup"]["pinentry_program"] is None
assert s["gpg_setup"]["pinentry_executable"] is None
assert s["gpg_setup"]["ssh_support"] is None
assert all(c["name"] != "GPG agent setup" for c in d["checks"]), d["checks"]
PY
then
  sg_ok=0
  sg_report+=" [status-doc-missing rc=$sg_st_miss_rc err=$(cat "$sg_case/st_miss.err")]"
fi

run_sg_cmd --setup-gpg kwallet --gpg-ssh >/dev/null 2>&1
set +e
sg_st_man="$(run_sg_cmd --status --json 2>"$sg_case/st_man.err")"
sg_st_man_rc=$?
sg_st_txt="$(run_sg_cmd --status 2>&1)"
sg_doc_man="$(run_sg_cmd --doctor --json 2>"$sg_case/doc_man.err")"
set -e
if [[ $sg_st_man_rc -ne 0 || -s "$sg_case/st_man.err" || -s "$sg_case/doc_man.err" ||
  "$sg_st_txt" != *"GPG agent setup: managed ("*"pinentry-qt; ssh-support=true)"* ]] ||
  ! ST="$sg_st_man" DOC="$sg_doc_man" BIN="$sg_case/bin/pinentry-qt" PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
s = json.loads(os.environ["ST"])
d = json.loads(os.environ["DOC"])
g = s["gpg_setup"]
assert g["state"] == "managed", g
assert g["pinentry_program"] == os.environ["BIN"], g
assert g["pinentry_executable"] is True, g
assert g["ssh_support"] is True, g
checks = {c["name"]: c for c in d["checks"]}
assert checks["GPG agent setup"]["status"] == "ok", checks
PY
then
  sg_ok=0
  sg_report+=" [status-doc-managed rc=$sg_st_man_rc err=$(cat "$sg_case/st_man.err")]"
fi

sed -i 's|^pinentry-program .*|pinentry-program /nonexistent/pinentry|' "$sg_conf"
sg_rerun="$(run_sg_cmd --doctor 2>&1 | grep '^GPG agent setup: FAIL ' || true)"
sg_fix="${sg_rerun#*"rerun: $CMD_INSTALL "}"
read -r -a sg_args <<<"${sg_fix%)}"
if [[ "$sg_fix" == "--setup-gpg auto"* ]] && run_sg_cmd "${sg_args[@]}" >"$sg_case/repair.log" 2>&1 &&
  grep -Fxq 'enable-ssh-support' "$sg_conf" && ! grep -Fq '/nonexistent/pinentry' "$sg_conf"; then
  pass "the doctor pinentry repair keeps GPG SSH support"
else
  fail "the doctor pinentry repair keeps GPG SSH support (advice=$sg_rerun, config=$(cat "$sg_conf"))"
fi

printf '# >>> lightXDM GPG setup >>>\npinentry-program /nonexistent/pinentry\n# <<< lightXDM GPG setup <<<\n' >"$sg_conf"
set +e
sg_doc_badpin="$(run_sg_cmd --doctor --json 2>"$sg_case/doc_badpin.err")"
set -e
printf '# >>> lightXDM GPG setup >>>\npinentry-program %s/bin/pinentry-qt\n' "$sg_case" >"$sg_conf"
set +e
sg_st_mal="$(run_sg_cmd --status --json 2>"$sg_case/st_mal.err")"
sg_doc_mal="$(run_sg_cmd --doctor --json 2>"$sg_case/doc_mal.err")"
sg_st_out="$(env -u SUDO_USER GNUPGHOME="$sg_case/outside-gnupg" PATH="$sg_case/bin:$PATH" HOME="$sg_case/home" USER="testuser" \
  XDG_STATE_HOME="$sg_case/home/.local/state" LOGIN_FILE="$sg_case/etc/pam.d/login" \
  PAM_KEYRING_STATE="$sg_case/etc/lightxdm/pam-keyring" DM_STATE_FILE="$sg_case/etc/lightxdm/disabled-display-managers" \
  AUTOLOGIN_DROPIN_DIR="$sg_case/etc/systemd/system/getty@tty1.service.d" \
  bash "$REPO_ROOT/install.sh" --status --json 2>"$sg_case/st_out.err")"
sg_doc_out="$(env -u SUDO_USER GNUPGHOME="$sg_case/outside-gnupg" PATH="$sg_case/bin:$PATH" HOME="$sg_case/home" USER="testuser" \
  XDG_STATE_HOME="$sg_case/home/.local/state" LOGIN_FILE="$sg_case/etc/pam.d/login" \
  PAM_KEYRING_STATE="$sg_case/etc/lightxdm/pam-keyring" DM_STATE_FILE="$sg_case/etc/lightxdm/disabled-display-managers" \
  AUTOLOGIN_DROPIN_DIR="$sg_case/etc/systemd/system/getty@tty1.service.d" \
  bash "$REPO_ROOT/install.sh" --doctor --json 2>"$sg_case/doc_out.err")"
set -e
rm -rf "$sg_case/home/.gnupg"
if [[ -s "$sg_case/doc_badpin.err" || -s "$sg_case/st_mal.err" || -s "$sg_case/doc_mal.err" ||
  -s "$sg_case/st_out.err" || -s "$sg_case/doc_out.err" ]] ||
  ! BP="$sg_doc_badpin" SM="$sg_st_mal" DM="$sg_doc_mal" SO="$sg_st_out" DO="$sg_doc_out" PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
bp = {c["name"]: c for c in json.loads(os.environ["BP"])["checks"]}
assert bp["GPG agent setup"]["status"] == "fail" and "missing or not executable" in bp["GPG agent setup"]["detail"], bp
assert "--setup-gpg auto" in bp["GPG agent setup"]["detail"], bp
sm = json.loads(os.environ["SM"])["gpg_setup"]
assert sm["state"] == "malformed", sm
dm = {c["name"]: c for c in json.loads(os.environ["DM"])["checks"]}
assert dm["GPG agent setup"]["status"] == "fail" and "incomplete lightXDM GPG markers" in dm["GPG agent setup"]["detail"], dm
so = json.loads(os.environ["SO"])["gpg_setup"]
assert so["state"] == "outside-home" and so["path"] is None, so
do = {c["name"]: c for c in json.loads(os.environ["DO"])["checks"]}
assert do["GPG agent setup"]["status"] == "warn" and "outside HOME" in do["GPG agent setup"]["detail"], do
PY
then
  sg_ok=0
  sg_report+=" [status-doc-errors]"
fi

# gpg-agent applies the last pinentry-program line, so --status must report that one
mkdir -p "$sg_case/home/.gnupg"
printf 'pinentry-program %s/bin/pinentry-curses\npinentry-program %s/bin/pinentry-qt\n' "$sg_case" "$sg_case" >"$sg_conf"
set +e
sg_st_last="$(run_sg_cmd --status --json 2>"$sg_case/st_last.err")"
sg_st_last_rc=$?
set -e
rm -rf "$sg_case/home/.gnupg"
if [[ $sg_st_last_rc -ne 0 || -s "$sg_case/st_last.err" ]] ||
  ! ST="$sg_st_last" BIN="$sg_case/bin/pinentry-qt" PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
g = json.loads(os.environ["ST"])["gpg_setup"]
assert g["state"] == "unmanaged", g
assert g["pinentry_program"] == os.environ["BIN"], g
assert g["pinentry_executable"] is True, g
PY
then
  sg_ok=0
  sg_report+=" [status-unmanaged-last-pinentry rc=$sg_st_last_rc err=$(cat "$sg_case/st_last.err") out=$sg_st_last]"
fi

# A pinentry-program line after the managed block is the one gpg-agent runs, so --status and --doctor report and
# check it and the Reproduce line keeps the block's backend; while any pinentry-program line lies outside the block,
# --setup-gpg leaves the file untouched unless --gpg-replace-pinentry is passed, so --doctor advises
# --setup-gpg auto --gpg-replace-pinentry (or fixing that line), or dropping the block when the block's own line runs
mkdir -p "$sg_case/home/.gnupg"
printf '# >>> lightXDM GPG setup >>>\npinentry-program %s/bin/pinentry-qt\nenable-ssh-support\n# <<< lightXDM GPG setup <<<\npinentry-program /nonexistent/pinentry-curses\n' "$sg_case" >"$sg_conf"
set +e
sg_st_ovr="$(run_sg_cmd --status --json 2>"$sg_case/st_ovr.err")"
sg_st_ovr_rc=$?
sg_st_ovr_txt="$(run_sg_cmd --status 2>&1)"
sg_doc_ovr="$(run_sg_cmd --doctor --json 2>"$sg_case/doc_ovr.err")"
printf 'de=plasma\n' >"$sg_case/home/.local/state/lightxdm/install-choices"
sg_st_ovr_repro="$(run_sg_cmd --status 2>&1)"
rm -f "$sg_case/home/.local/state/lightxdm/install-choices"
printf 'pinentry-program %s/bin/pinentry-gnome3\n# >>> lightXDM GPG setup >>>\npinentry-program /nonexistent/pinentry\n# <<< lightXDM GPG setup <<<\n' "$sg_case" >"$sg_conf"
sg_st_pre="$(run_sg_cmd --status --json 2>"$sg_case/st_pre.err")"
sg_st_pre_txt="$(run_sg_cmd --status 2>&1)"
sg_doc_pre="$(run_sg_cmd --doctor --json 2>"$sg_case/doc_pre.err")"
set -e
rm -rf "$sg_case/home/.gnupg"
sg_ovr_repro_line=""
while IFS= read -r sg_ovr_line; do
  [[ "$sg_ovr_line" != "Reproduce with: "* ]] || sg_ovr_repro_line="$sg_ovr_line"
done <<<"$sg_st_ovr_repro"
if [[ $sg_st_ovr_rc -ne 0 || -s "$sg_case/st_ovr.err" || -s "$sg_case/doc_ovr.err" || -s "$sg_case/st_pre.err" || -s "$sg_case/doc_pre.err" ||
  "$sg_st_ovr_txt" != *"GPG agent setup: managed, overridden by a pinentry-program line outside the block (/nonexistent/pinentry-curses; ssh-support=true)"* ||
  "$sg_st_pre_txt" != *"GPG agent setup: managed (/nonexistent/pinentry; ssh-support=false)"* ||
  "$sg_ovr_repro_line" != *" --setup-gpg kwallet --gpg-ssh"* ]] ||
  ! ST="$sg_st_ovr" DOC="$sg_doc_ovr" SP="$sg_st_pre" DP="$sg_doc_pre" PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
g = json.loads(os.environ["ST"])["gpg_setup"]
assert g["state"] == "managed", g
assert g["pinentry_program"] == "/nonexistent/pinentry-curses", g
assert g["pinentry_executable"] is False, g
d = {c["name"]: c for c in json.loads(os.environ["DOC"])["checks"]}["GPG agent setup"]
assert d["status"] == "fail" and "(/nonexistent/pinentry-curses)" in d["detail"], d
assert "install pinentry" in d["detail"] and "--setup-gpg auto --gpg-replace-pinentry --gpg-ssh" in d["detail"], d
assert "fix or remove the pinentry-program line outside the lightXDM block" in d["detail"], d
p = json.loads(os.environ["SP"])["gpg_setup"]
assert p["state"] == "managed" and p["pinentry_program"] == "/nonexistent/pinentry", p
dp = {c["name"]: c for c in json.loads(os.environ["DP"])["checks"]}["GPG agent setup"]
assert dp["status"] == "fail" and "(/nonexistent/pinentry)" in dp["detail"], dp
assert "--setup-gpg auto" not in dp["detail"], dp
assert "--setup-gpg remove) so the pinentry-program line outside it applies" in dp["detail"], dp
PY
then
  sg_ok=0
  sg_report+=" [status-doc-overridden-pinentry rc=$sg_st_ovr_rc txt=$sg_st_ovr_txt repro=$sg_ovr_repro_line doc=$sg_doc_ovr pre=$sg_st_pre pre_txt=$sg_st_pre_txt doc_pre=$sg_doc_pre]"
fi

# gpg-agent keeps '#' and inner spaces in a pinentry-program value, strips its surrounding double quotes, expands
# a leading ~/ to the home directory and runs its default pinentry (which gpgconf lists) for an empty "" value, so
# --status and --doctor check that path; it does not start at all with a pinentry-program line without a value, so
# --status names that line and --doctor fails on it without --setup-gpg advice
mkdir -p "$sg_case/home/.gnupg" "$sg_case/home/bin" "$sg_case/my tools"
printf '%s\n' '#!/usr/bin/env bash' 'exit 0' >"$sg_case/home/bin/pw"
printf '%s\n' '#!/usr/bin/env bash' 'exit 0' >"$sg_case/my tools/pinentry"
# Here gpgconf lists ~/bin/pw as gpg-agent's default pinentry.
mv "$sg_case/bin/gpgconf" "$sg_case/gpgconf.logging"
printf '%s\n' '#!/usr/bin/env bash' "echo 'pinentry:Passphrase Entry:$sg_case/home/bin/pw'" >"$sg_case/bin/gpgconf"
chmod +x "$sg_case/home/bin/pw" "$sg_case/my tools/pinentry" "$sg_case/bin/gpgconf"
for sg_val_name in tilde quoted space unmanaged-tilde comment empty bare; do
  sg_val_exec=true
  sg_val_want=ok
  case "$sg_val_name" in
    tilde | unmanaged-tilde) sg_val_line='pinentry-program ~/bin/pw' sg_val_bin="$sg_case/home/bin/pw" ;;
    quoted) sg_val_line="pinentry-program \"$sg_case/bin/pinentry-gnome3\"" sg_val_bin="$sg_case/bin/pinentry-gnome3" ;;
    space) sg_val_line="pinentry-program $sg_case/my tools/pinentry" sg_val_bin="$sg_case/my tools/pinentry" ;;
    comment) sg_val_line="pinentry-program $sg_case/bin/pinentry-gnome3 # note" sg_val_bin="$sg_case/bin/pinentry-gnome3 # note" sg_val_exec=false sg_val_want=fail ;;
    empty) sg_val_line='pinentry-program ""' sg_val_bin="$sg_case/home/bin/pw" ;;
    bare) sg_val_line='pinentry-program' sg_val_bin="$sg_case/bin/pinentry-qt" sg_val_exec=false sg_val_want=fail ;;
  esac
  if [[ "$sg_val_name" == unmanaged-* ]]; then
    printf '%s\n' "$sg_val_line" >"$sg_conf"
    sg_val_want=""
  else
    printf '# >>> lightXDM GPG setup >>>\npinentry-program %s/bin/pinentry-qt\n# <<< lightXDM GPG setup <<<\n%s\n' "$sg_case" "$sg_val_line" >"$sg_conf"
  fi
  set +e
  sg_val_st="$(run_sg_cmd --status --json 2>"$sg_case/st_val.err")"
  sg_val_st_rc=$?
  sg_val_txt="$(run_sg_cmd --status 2>&1)"
  sg_val_doc="$(run_sg_cmd --doctor --json 2>"$sg_case/doc_val.err")"
  set -e
  if [[ $sg_val_st_rc -ne 0 || -s "$sg_case/st_val.err" || -s "$sg_case/doc_val.err" ||
    ( "$sg_val_name" == tilde && "$sg_val_txt" != *"outside the block ($sg_case/home/bin/pw; ssh-support=false) (~/.gnupg/gpg-agent.conf)"$'\n'* ) ||
    ( "$sg_val_name" == bare && "$sg_val_txt" != *"managed ($sg_case/bin/pinentry-qt; ssh-support=false) (~/.gnupg/gpg-agent.conf) [pinentry-program line without a value]"$'\n'* ) ]] ||
    ! NAME="$sg_val_name" ST="$sg_val_st" DOC="$sg_val_doc" BIN="$sg_val_bin" EXEC="$sg_val_exec" WANT="$sg_val_want" PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
g = json.loads(os.environ["ST"])["gpg_setup"]
assert g["pinentry_program"] == (os.environ["BIN"] or None), g
assert g["pinentry_executable"] is (os.environ["EXEC"] == "true"), g
if os.environ["WANT"]:
    d = {c["name"]: c for c in json.loads(os.environ["DOC"])["checks"]}["GPG agent setup"]
    assert d["status"] == os.environ["WANT"], d
    if os.environ["NAME"] == "bare":
        assert "pinentry-program line without a value" in d["detail"] and "--setup-gpg" not in d["detail"], d
PY
  then
    sg_ok=0
    sg_report+=" [status-doc-pinentry-value($sg_val_name) rc=$sg_val_st_rc st=$sg_val_st txt=$sg_val_txt doc=$sg_val_doc]"
  fi
done
mv "$sg_case/gpgconf.logging" "$sg_case/bin/gpgconf"
# A value-less line after a block whose pinentry is missing: no rerun advice, and --setup-gpg and its --dry-run stop on
# that line, leaving the file alone
printf '# >>> lightXDM GPG setup >>>\npinentry-program /nonexistent/pinentry\n# <<< lightXDM GPG setup <<<\npinentry-program\n' >"$sg_conf"
sg_bare_sha="$(sha256sum <"$sg_conf")"
set +e
sg_doc_bare="$(run_sg_cmd --doctor --json 2>"$sg_case/doc_bare.err")"
sg_bare_set_out="$(run_sg_cmd --setup-gpg kwallet 2>&1)"
sg_bare_set_rc=$?
sg_bare_dry_out="$(run_sg_cmd --setup-gpg kwallet --dry-run 2>&1)"
sg_bare_dry_rc=$?
set -e
sg_bare_sha_after="$(sha256sum <"$sg_conf")"
rm -rf "$sg_case/home/.gnupg" "$sg_case/home/bin" "$sg_case/my tools"
sg_bare_want="$sg_conf has a pinentry-program line without a value — fix or remove that line (gpg-agent does not start with it)."
if [[ -s "$sg_case/doc_bare.err" || $sg_bare_set_rc -ne 1 || "$sg_bare_set_out" != *"$sg_bare_want"* ||
  $sg_bare_dry_rc -ne 1 || "$sg_bare_dry_out" != *"$sg_bare_want"* || "$sg_bare_sha_after" != "$sg_bare_sha" ]] ||
  ! DOC="$sg_doc_bare" PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
d = {c["name"]: c for c in json.loads(os.environ["DOC"])["checks"]}["GPG agent setup"]
assert d["status"] == "fail" and "--setup-gpg auto" not in d["detail"], d
PY
then
  sg_ok=0
  sg_report+=" [status-doc-bare-pinentry doc=$sg_doc_bare set_rc=$sg_bare_set_rc set=$sg_bare_set_out dry_rc=$sg_bare_dry_rc dry=$sg_bare_dry_out]"
fi

# gpg-agent does not start with an enable-ssh-support line with trailing text, so --status counts no SSH support, even
# with the block's own enable-ssh-support line, and names that line, and --doctor fails on it
mkdir -p "$sg_case/home/.gnupg"
for sg_sshv_name in note hash; do
  if [[ "$sg_sshv_name" == note ]]; then
    printf '# >>> lightXDM GPG setup >>>\npinentry-program %s/bin/pinentry-qt\nenable-ssh-support\n# <<< lightXDM GPG setup <<<\nenable-ssh-support # note\n' \
      "$sg_case" >"$sg_conf"
  else
    printf '# >>> lightXDM GPG setup >>>\npinentry-program %s/bin/pinentry-qt\n# <<< lightXDM GPG setup <<<\nenable-ssh-support#x\n' "$sg_case" >"$sg_conf"
  fi
  set +e
  sg_sshv_st="$(run_sg_cmd --status --json 2>"$sg_case/st_sshv.err")"
  sg_sshv_st_rc=$?
  sg_sshv_txt="$(run_sg_cmd --status 2>&1)"
  sg_sshv_doc="$(run_sg_cmd --doctor --json 2>"$sg_case/doc_sshv.err")"
  set -e
  if [[ $sg_sshv_st_rc -ne 0 || -s "$sg_case/st_sshv.err" || -s "$sg_case/doc_sshv.err" ||
    "$sg_sshv_txt" != *"GPG agent setup: managed ($sg_case/bin/pinentry-qt; ssh-support=false) (~/.gnupg/gpg-agent.conf) [enable-ssh-support line with trailing text]"$'\n'* ]] ||
    ! ST="$sg_sshv_st" DOC="$sg_sshv_doc" CONF="$sg_conf" PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
g = json.loads(os.environ["ST"])["gpg_setup"]
assert g["state"] == "managed" and g["ssh_support"] is False and g["pinentry_executable"] is True, g
d = {c["name"]: c for c in json.loads(os.environ["DOC"])["checks"]}["GPG agent setup"]
want = os.environ["CONF"] + " has an enable-ssh-support line with trailing text — fix or remove that line (gpg-agent does not start with it)"
assert d["status"] == "fail" and d["detail"] == want, d
PY
  then
    sg_ok=0
    sg_report+=" [status-doc-ssh-trailing($sg_sshv_name) rc=$sg_sshv_st_rc st=$sg_sshv_st txt=$sg_sshv_txt doc=$sg_sshv_doc]"
  fi
done

# gpg-agent takes enable-ssh-support with trailing blanks (spaces, a tab, or a CRLF file's CR), so --status, --doctor and
# --setup-gpg --gpg-ssh keep counting such a line as SSH support, outside the block and in it, and never name it refused
for sg_sshok_line in 'enable-ssh-support  ' $'enable-ssh-support\t' $'enable-ssh-support\r'; do
  printf '# >>> lightXDM GPG setup >>>\npinentry-program %s/bin/pinentry-qt\n# <<< lightXDM GPG setup <<<\n%s\n' "$sg_case" "$sg_sshok_line" >"$sg_conf"
  set +e
  sg_sshok_txt="$(run_sg_cmd --status 2>&1)"
  sg_sshok_doc="$(run_sg_cmd --doctor --json 2>"$sg_case/doc_sshok.err")"
  sg_sshok_out="$(run_sg_cmd --setup-gpg kwallet --gpg-ssh --dry-run 2>&1)"
  sg_sshok_rc=$?
  printf '# >>> lightXDM GPG setup >>>\npinentry-program /usr/bin/pinentry-qt\n%s\n# <<< lightXDM GPG setup <<<\npinentry-program /usr/bin/pinentry-curses\n' \
    "$sg_sshok_line" >"$sg_conf"
  sg_sshok_in_out="$(run_sg_cmd --setup-gpg kwallet --gpg-ssh --dry-run 2>&1)"
  sg_sshok_in_rc=$?
  set -e
  if [[ -s "$sg_case/doc_sshok.err" || $sg_sshok_rc -ne 0 || $sg_sshok_in_rc -ne 0 ||
    "$sg_sshok_txt" != *"GPG agent setup: managed ($sg_case/bin/pinentry-qt; ssh-support=true) (~/.gnupg/gpg-agent.conf)"$'\n'* ||
    "$sg_sshok_out" != *"(enable-ssh-support already configured outside managed block)"* ||
    "$sg_sshok_in_out" != *"(leaving untouched)"* || "$sg_sshok_in_out" == *"not applied"* ||
    "$sg_sshok_in_out" == *"fix or remove"* ]] ||
    ! DOC="$sg_sshok_doc" PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
d = {c["name"]: c for c in json.loads(os.environ["DOC"])["checks"]}["GPG agent setup"]
assert d["status"] == "ok", d
PY
  then
    sg_ok=0
    sg_report+=" [status-doc-ssh-blanks($(printf '%q' "$sg_sshok_line")) txt=$sg_sshok_txt doc=$sg_sshok_doc rc=$sg_sshok_rc out=$sg_sshok_out in_rc=$sg_sshok_in_rc in=$sg_sshok_in_out]"
  fi
done

# An outside pinentry-program line before the block that names no executable file would not run once the block is
# gone either (gpg-agent runs the last one), so --doctor advises --setup-gpg auto --gpg-replace-pinentry (or fixing
# that line) instead of dropping the block
for sg_preun_line in "pinentry-program $sg_case/bin/pinentry-gnome3 # GNOME" "pinentry-program /nonexistent/pinentry-gnome3" \
  "pinentry-program $sg_case/bin/pinentry-gnome3"$'\n'"pinentry-program /nonexistent/pinentry-gnome3"; do
  printf '%s\n# >>> lightXDM GPG setup >>>\npinentry-program /nonexistent/pinentry\n# <<< lightXDM GPG setup <<<\n' "$sg_preun_line" >"$sg_conf"
  set +e
  sg_preun_doc="$(run_sg_cmd --doctor --json 2>"$sg_case/doc_preun.err")"
  set -e
  if [[ -s "$sg_case/doc_preun.err" ]] ||
    ! DOC="$sg_preun_doc" PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
d = {c["name"]: c for c in json.loads(os.environ["DOC"])["checks"]}["GPG agent setup"]
assert d["status"] == "fail" and "(/nonexistent/pinentry)" in d["detail"], d
assert "fix or remove the pinentry-program line outside the lightXDM block" in d["detail"], d
assert "--setup-gpg auto --gpg-replace-pinentry" in d["detail"], d
PY
  then
    sg_ok=0
    sg_report+=" [status-doc-pre-pinentry-unusable($sg_preun_line) doc=$sg_preun_doc]"
  fi
done

# A passphrase program that is there but lacks a library (Arch's pinentry lists gcr and the KF6 packages as optional)
# is not chosen: the file stays as it was, standalone --setup-gpg ends with 1, an install goes on. The stand-in ldd logs
# each path it is given, knows only the two programs, and finds the library once SG_LIB_READY exists.
sg_lib="$sg_case/lib"
mkdir -p "$sg_lib/bin"
cat <<'EOF' >"$sg_lib/bin/ldd"
#!/usr/bin/env bash
printf '%s\n' "$*" >>"$SG_LDD_LOG"
gone="not found"
[[ "${LC_ALL:-}" == C ]] || gone="bulunamadı"
case "$*" in
  */pinentry-gnome3) lib=libgcr-base-3.so.1 ;;
  */pinentry-qt) lib=libKF6WindowSystem.so.6 ;;
  *) echo "ldd stand-in: unexpected $*" >&2; exit 99 ;;
esac
[[ -z "${SG_LIB_READY:-}" || ! -e "$SG_LIB_READY" ]] || gone="/usr/lib/$lib (0x00007f0000000000)"
printf '\tlibc.so.6 => /usr/lib/libc.so.6 (0x00007f0000000000)\n\t%s => %s\n' "$lib" "$gone"
EOF
# Runs install.sh as a sourced script whose last step fails, so that the EXIT trap lists the steps that are done.
cat <<EOF >"$sg_lib/last-step-fails.sh"
source "$REPO_ROOT/install.sh"
save_install_choices() { return 1; }
main "\$@"
EOF
chmod +x "$sg_lib/bin/ldd"
run_sg_lib() {
  PATH="$sg_lib/bin:$PATH" SG_LDD_LOG="$sg_lib/ldd.log" run_sg_cmd "$@"
}
sg_lib_reset() {
  rm -rf "$sg_case/home/.gnupg" "$sg_case/home/.wayland-session" "$sg_case/home/.bash_profile" "$sg_case/home/.config" \
    "$sg_case/etc/lightxdm/pam-keyring" "$sg_case/etc/lightxdm/pam-login-base" "$sg_case/etc/pam.d/login.lightxdm.bak" \
    "$sg_case/home/.local/state/lightxdm/install-choices" "$sg_case/home/.local/state/lightxdm/installed-dotfiles"
  printf '%s\n%s\n%s\n' '#%PAM-1.0' 'auth       include      system-local-login' 'session    include      system-local-login' >"$sg_case/etc/pam.d/login"
}

# "<name>|<arguments>|<program>|<packages>|<command that finishes>|<file before, %b; empty for none>"
sg_lib_reset
: >"$sg_case/gpgconf.log"
for sg_lib_row in \
  "gnome-new|--setup-gpg gnome|pinentry-gnome3|gcr|--setup-gpg gnome|" \
  "kwallet-ssh|--setup-gpg kwallet --gpg-ssh|pinentry-qt|kguiaddons kwindowsystem|--setup-gpg kwallet --gpg-ssh|default-cache-ttl 600" \
  "replace|--setup-gpg gnome --gpg-replace-pinentry|pinentry-gnome3|gcr|--setup-gpg gnome --gpg-replace-pinentry|pinentry-program /usr/bin/pinentry-curses\n"; do
  IFS='|' read -r sg_lib_name sg_lib_args sg_lib_pin sg_lib_pkgs sg_lib_cmd sg_lib_before <<<"$sg_lib_row"
  read -r -a sg_lib_argv <<<"$sg_lib_args"
  rm -rf "$sg_case/home/.gnupg"
  : >"$sg_lib/ldd.log"
  if [[ -n "$sg_lib_before" ]]; then
    mkdir -m 0700 "$sg_case/home/.gnupg"
    printf '%b' "$sg_lib_before" >"$sg_conf"
    cp "$sg_conf" "$sg_lib/before"
  fi
  sg_lib_finish="'sudo pacman -S $sg_lib_pkgs', then '$CMD_INSTALL $sg_lib_cmd'."
  set +e
  sg_lib_dry_out="$(run_sg_lib "${sg_lib_argv[@]}" --dry-run 2>&1)"
  sg_lib_dry_rc=$?
  sg_lib_out="$(run_sg_lib "${sg_lib_argv[@]}" 2>&1)"
  sg_lib_rc=$?
  sg_lib_same=1
  if [[ -n "$sg_lib_before" ]]; then
    cmp -s "$sg_conf" "$sg_lib/before" || sg_lib_same=0
  elif [[ -e "$sg_case/home/.gnupg" ]]; then
    sg_lib_same=0
  fi
  sg_lib_judged="$(sort -u "$sg_lib/ldd.log")"
  set -e
  if [[ $sg_lib_rc -ne 1 || $sg_lib_dry_rc -ne 0 || $sg_lib_same -ne 1 || -s "$sg_case/gpgconf.log" ||
    "$sg_lib_judged" != "$sg_case/bin/$sg_lib_pin" ||
    "$sg_lib_out" != *"GPG setup not done: $sg_case/bin/$sg_lib_pin cannot start because a library it needs is missing; $sg_conf stays as it was. To finish, run $sg_lib_finish"* ||
    "$sg_lib_dry_out" != *"WARNING: $sg_case/bin/$sg_lib_pin cannot start now because a library it needs is missing. If it is still missing when the setup is applied, $sg_conf stays as it is; to finish, run $sg_lib_finish"* ]]; then
    sg_ok=0
    sg_report+=" [no-library-$sg_lib_name rc=$sg_lib_rc dry_rc=$sg_lib_dry_rc same=$sg_lib_same judged=$sg_lib_judged out=$sg_lib_out dry=$sg_lib_dry_out]"
  fi
done

# An install without the library ends as usual, says it once, and does not count the step as done.
sg_lib_reset
set +e
sg_lib_inst_out="$(run_sg_lib --de plasma --no-packages --no-keyring --setup-gpg kwallet 2>&1)"
sg_lib_inst_rc=$?
sg_lib_inst_choices="$(cat "$sg_case/home/.local/state/lightxdm/install-choices" 2>&1)"
sg_lib_inst_conf=0
[[ ! -e "$sg_case/home/.gnupg" ]] || sg_lib_inst_conf=1
sg_lib_steps_out="$(SG_ENTRY="$sg_lib/last-step-fails.sh" run_sg_lib --de plasma --no-packages --no-keyring --setup-gpg kwallet 2>&1)"
sg_lib_steps_rc=$?
set -e
if [[ $sg_lib_inst_rc -ne 0 || $sg_lib_inst_conf -ne 0 || "$sg_lib_inst_out" != *"lightXDM install complete!"* ||
  "$(grep -Fc 'cannot start because a library it needs is missing' <<<"$sg_lib_inst_out")" -ne 1 ||
  $'\n'"$sg_lib_inst_choices"$'\n' != *$'\nde=plasma\n'* ||
  $sg_lib_steps_rc -eq 0 || "$sg_lib_steps_out" != *"already done: copy_dotfiles "* ||
  "${sg_lib_steps_out##*already done:}" == *apply_gpg_setup* ]]; then
  sg_ok=0
  sg_report+=" [no-library-install rc=$sg_lib_inst_rc conf=$sg_lib_inst_conf choices=$sg_lib_inst_choices out=$sg_lib_inst_out steps_rc=$sg_lib_steps_rc steps=$sg_lib_steps_out]"
fi

# The packages of the same install bring the library: judged only after them, the block is written as usual.
sg_lib_reset
rm -f "$sg_lib/ready"
set +e
sg_lib_pkg_out="$(SG_LIB_READY="$sg_lib/ready" run_sg_lib --de plasma --setup-gpg auto 2>&1)"
sg_lib_pkg_rc=$?
sg_lib_pkg_conf="$(cat "$sg_conf" 2>&1)"
set -e
if [[ $sg_lib_pkg_rc -ne 0 || ! -e "$sg_lib/ready" || "$sg_lib_pkg_out" == *"cannot start"* ||
  "$sg_lib_pkg_conf" != "# >>> lightXDM GPG setup >>>"$'\n'"pinentry-program $sg_case/bin/pinentry-qt"$'\n'"# <<< lightXDM GPG setup <<<" ]]; then
  sg_ok=0
  sg_report+=" [library-from-packages rc=$sg_lib_pkg_rc conf=$sg_lib_pkg_conf out=$sg_lib_pkg_out]"
fi

# --status, its JSON and --doctor call such a program unusable and name the packages, also when the working line would be
# the one outside the block; a program of the user's own is never given to ldd.
sg_lib_reset
mkdir -m 0700 "$sg_case/home/.gnupg"
printf '%s\n' '#!/usr/bin/env bash' 'exit 0' >"$sg_lib/own-pinentry"
chmod +x "$sg_lib/own-pinentry"
sg_lib_block=$'# >>> lightXDM GPG setup >>>\npinentry-program %s\n# <<< lightXDM GPG setup <<<\n'
# "<name>|<block's program>|<line before the block>|<packages, empty when usable>|<text the doctor must not have>"
for sg_lib_row in \
  "gnome|$sg_case/bin/pinentry-gnome3||gcr|missing or not executable" \
  "kwallet|$sg_case/bin/pinentry-qt||kguiaddons kwindowsystem|missing or not executable" \
  "own|$sg_lib/own-pinentry|||cannot start" \
  "outside|/nonexistent/pinentry|pinentry-program $sg_case/bin/pinentry-gnome3|-|drop lightXDM's block"; do
  IFS='|' read -r sg_lib_name sg_lib_pin sg_lib_before sg_lib_pkgs sg_lib_not <<<"$sg_lib_row"
  # shellcheck disable=SC2059  # the format is the block above
  printf "${sg_lib_before:+$sg_lib_before\n}$sg_lib_block" "$sg_lib_pin" >"$sg_conf"
  : >"$sg_lib/ldd.log"
  set +e
  sg_lib_txt="$(run_sg_lib --status 2>&1)"
  sg_lib_json="$(run_sg_lib --status --json 2>/dev/null)"
  sg_lib_doc="$(run_sg_lib --doctor --json 2>/dev/null)"
  # --doctor gives the PAM modules to ldd as well.
  sg_lib_judged="$(sort -u "$sg_lib/ldd.log" | grep -v '/usr/lib/security/')"
  set -e
  if ! TXT="$sg_lib_txt" ST="$sg_lib_json" DOC="$sg_lib_doc" PIN="$sg_lib_pin" PKGS="$sg_lib_pkgs" NOT="$sg_lib_not" \
    JUDGED="$sg_lib_judged" GNOME="$sg_case/bin/pinentry-gnome3" PYTHONDONTWRITEBYTECODE=1 python3 -B - 2>"$sg_lib/py.err" <<'PY'
import json, os
e = os.environ
g = json.loads(e["ST"])["gpg_setup"]
d = {c["name"]: c for c in json.loads(e["DOC"])["checks"]}["GPG agent setup"]
row = next(l for l in e["TXT"].splitlines() if "GPG agent setup: " in l)
pkgs = e["PKGS"]
assert g["pinentry_program"] == e["PIN"], g
assert g["pinentry_executable"] is (not pkgs), g
assert d["status"] == ("fail" if pkgs else "ok"), d
assert e["NOT"] not in d["detail"], d
if pkgs == "-":
    assert e["JUDGED"] == e["GNOME"], e["JUDGED"]
elif pkgs:
    assert d["detail"].endswith("cannot start because a library it needs is missing (%s) — run: sudo pacman -S %s" % (e["PIN"], pkgs)), d
    assert row.endswith(" [pinentry cannot start, a library is missing: sudo pacman -S %s]" % pkgs), row
    assert e["JUDGED"] == e["PIN"], e["JUDGED"]
else:
    assert "cannot start" not in row and "missing" not in row, row
    assert e["JUDGED"] == "", e["JUDGED"]
PY
  then
    sg_ok=0
    sg_lib_err="$(tail -n 1 "$sg_lib/py.err")"
    sg_report+=" [no-library-status-$sg_lib_name err=$sg_lib_err txt=$sg_lib_txt]"
  fi
done
sg_lib_reset
rm -rf "$sg_lib"
printf '%s\n' '#%PAM-1.0' >"$sg_case/etc/pam.d/login"

mkdir -m 700 "$sg_case/home/.gnupg"
sg_locales=(C)
! tr_locale_available || sg_locales+=(tr_TR.UTF-8)
for sg_locale in "${sg_locales[@]}"; do
  printf '%s\n' '# ş €' "$GPG_CONF_BEGIN" 'default-cache-ttl 600' "$GPG_CONF_END" >"$sg_conf"
  cp "$sg_conf" "$sg_case/before"
  if (
    # shellcheck disable=SC2162,SC2329  # called by the tested function, which passes its own options
    read() {
      [[ ${FUNCNAME[1]:-} != _write_managed_fenced_block ]] || return 1
      builtin read "$@"
    }
    export -f read
    LC_ALL="$sg_locale" run_sg_cmd --setup-gpg remove
  ) >/dev/null 2>&1 || ! cmp -s "$sg_case/before" "$sg_conf"; then
    fail "--setup-gpg remove preserves the configuration after a short read ($sg_locale)"
  elif LC_ALL="$sg_locale" run_sg_cmd --setup-gpg remove >/dev/null 2>&1 &&
    cmp -s <(printf '# ş €\n') "$sg_conf"; then
    pass "--setup-gpg remove checks every byte of the configuration ($sg_locale)"
  else
    fail "--setup-gpg remove changed the surrounding text ($sg_locale)"
  fi
done
# The steps that comment the user's own pinentry line out and in again read the file with loops of their own.
printf '# ş €\npinentry-program /usr/bin/pinentry-own\nmax-cache-ttl 7200' >"$sg_case/own"
printf '# ş €\n# lightXDM replaced: pinentry-program /usr/bin/pinentry-own\nmax-cache-ttl 7200' >"$sg_case/replaced"
for sg_spec in "_gpg_comment_out_pinentry own replaced" "_gpg_restore_replaced_pinentry replaced own"; do
  read -r sg_step sg_from sg_to <<<"$sg_spec"
  sg_short=""
  for sg_reads in {1..7}; do
    if (
      short_reads=0
      # shellcheck disable=SC2162,SC2329  # called by the tested function, which passes its own options
      read() {
        if ((++short_reads == sg_reads)); then builtin read "$@" </dev/null; else builtin read "$@"; fi
      }
      : >"$sg_case/out"
      "$sg_step" "$sg_case/$sg_from" "$sg_case/out"
    ) >/dev/null 2>&1 && ! cmp -s "$sg_case/$sg_to" "$sg_case/out"; then
      sg_short+=" $sg_reads"
    fi
  done
  if [[ -n "$sg_short" ]]; then
    fail "$sg_step takes a short read for the end of the file (read$sg_short)"
  elif "$sg_step" "$sg_case/$sg_from" "$sg_case/out" >/dev/null && cmp -s "$sg_case/$sg_to" "$sg_case/out"; then
    pass "$sg_step rewrites the whole file or fails"
  else
    fail "$sg_step changed the surrounding text"
  fi
done

if [[ $sg_ok -eq 1 ]]; then
  pass "install.sh --setup-gpg <gnome|kwallet|auto|remove> [--gpg-ssh] resolution, permissions, reload, and symlink safety"
else
  fail "install.sh --setup-gpg checks:$sg_report"
fi
