#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2025-2026 Eser KUBALI
# SPDX-License-Identifier: GPL-3.0-or-later
# Session discovery, shell snippets, and CLI option, doc, and mode-guard checks.
# shellcheck shell=bash source-path=SCRIPTDIR/../..
# shellcheck disable=SC2030,SC2031,SC2034,SC2153,SC2154

# Non-GNOME configure_gnome_session_type handles dangling symlinks at GNOME_SESSION_TYPE_DEST in preview and apply paths.
gnome_sym_dir="$TMP_DIR/gnome_dangling_symlink"
rm -rf "$gnome_sym_dir"
mkdir -p "$gnome_sym_dir"
gnome_sym_login="$gnome_sym_dir/login"
gnome_sym_dest="$gnome_sym_dir/gnome-session-type.conf"
gnome_sym_report=""

printf '%s\n' '#%PAM-1.0' 'auth       include      system-local-login' 'session    include      system-local-login' >"$gnome_sym_login"
ln -s "$gnome_sym_dir/missing-target" "$gnome_sym_dest"

set +e
gnome_sym_dry_out="$(
  # shellcheck disable=SC2016  # expand inside the child shell
  env LOGIN_FILE="$gnome_sym_login" GNOME_SESSION_TYPE_DEST="$gnome_sym_dest" PATH="$STUB_BIN:$PATH" \
    bash -c 'source "$1/install.sh" && configure_gnome_session_type xfce testuser 1' _ "$REPO_ROOT" 2>&1
)"
gnome_sym_dry_rc=$?
set -e
if [[ $gnome_sym_dry_rc -ne 0 ||
  "$gnome_sym_dry_out" != *"  remove $gnome_sym_dest"* ||
  "$gnome_sym_dry_out" == *"no GNOME configuration to remove"* ||
  ! -L "$gnome_sym_dest" ]]; then
  gnome_sym_report+=" [preview no-block dangling symlink: rc=$gnome_sym_dry_rc, link=$(test -L "$gnome_sym_dest" && echo yes || echo no), out=$gnome_sym_dry_out]"
fi

# Apply path without PAM block (has_block == 0) removes the dangling symlink.
set +e
gnome_sym_noblock_out="$(
  # shellcheck disable=SC2016  # expand inside the child shell
  env LOGIN_FILE="$gnome_sym_login" GNOME_SESSION_TYPE_DEST="$gnome_sym_dest" PATH="$STUB_BIN:$PATH" \
    bash -c 'source "$1/install.sh" && configure_gnome_session_type xfce testuser' _ "$REPO_ROOT" 2>&1
)"
gnome_sym_noblock_rc=$?
set -e
if [[ $gnome_sym_noblock_rc -ne 0 || -L "$gnome_sym_dest" || -e "$gnome_sym_dest" ]]; then
  gnome_sym_report+=" [apply no-block dangling symlink: rc=$gnome_sym_noblock_rc, out=$gnome_sym_noblock_out]"
fi

# Apply path with GNOME PAM block (has_block == 1) removes both the PAM block and a dangling symlink.
set +e
gnome_sym_setup_out="$(
  # shellcheck disable=SC2016  # expand inside the child shell
  env LOGIN_FILE="$gnome_sym_login" GNOME_SESSION_TYPE_DEST="$gnome_sym_dest" PATH="$STUB_BIN:$PATH" \
    bash -c 'source "$1/install.sh" && configure_gnome_session_type gnome testuser' _ "$REPO_ROOT" 2>&1
)"
gnome_sym_setup_rc=$?
set -e
rm -f -- "$gnome_sym_dest"
ln -s "$gnome_sym_dir/missing-target" "$gnome_sym_dest"
set +e
gnome_sym_block_out="$(
  # shellcheck disable=SC2016  # expand inside the child shell
  env LOGIN_FILE="$gnome_sym_login" GNOME_SESSION_TYPE_DEST="$gnome_sym_dest" PATH="$STUB_BIN:$PATH" \
    bash -c 'source "$1/install.sh" && configure_gnome_session_type xfce testuser' _ "$REPO_ROOT" 2>&1
)"
gnome_sym_block_rc=$?
set -e
if [[ $gnome_sym_setup_rc -ne 0 || $gnome_sym_block_rc -ne 0 || -L "$gnome_sym_dest" || -e "$gnome_sym_dest" ]] ||
  grep -Fq '# lightXDM: GNOME on TTY1 needs a wayland session type' "$gnome_sym_login"; then
  gnome_sym_report+=" [apply with-block dangling symlink: setup_rc=$gnome_sym_setup_rc, setup_out=$gnome_sym_setup_out, rc=$gnome_sym_block_rc, out=$gnome_sym_block_out]"
fi

if [[ -z "$gnome_sym_report" ]]; then
  pass "configure_gnome_session_type non-GNOME paths preview and remove dangling gnome-session-type.conf symlinks"
else
  fail "configure_gnome_session_type dangling symlink:$gnome_sym_report"
fi

# disable_display_managers queries systemctl list-unit-files once, ignores failures cleanly, and matches exact ${dm}.service tokens.
write_stock_login
dm_exact_dir="$TMP_DIR/dm_exact_match"
rm -rf "$dm_exact_dir"
mkdir -p "$dm_exact_dir/bin"
dm_exact_log="$dm_exact_dir/systemctl.log"
dm_exact_state="$dm_exact_dir/disabled-dms"
dm_exact_report=""

cat >"$dm_exact_dir/bin/systemctl" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"$DM_EXACT_LOG"
case "${1:-}" in
  list-unit-files)
    if [[ "${DM_EXACT_FAIL_LIST:-0}" == 1 ]]; then
      exit 1
    fi
    printf '%s\n' \
      'UNIT FILE                  STATE' \
      'custom-gdm.service         enabled' \
      'gdmXservice.socket         enabled' \
      'gdm.service-helper.service enabled' \
      'my-sddm.service            enabled' \
      '  lightdm.service          enabled'
    ;;
  is-enabled)
    case "${2:-}" in
      sddm.service | lightdm.service | gdm.service | lxdm.service)
        echo "enabled"
        exit 0
        ;;
      *)
        echo "disabled"
        exit 1
        ;;
    esac
    ;;
  disable)
    exit 0
    ;;
  *)
    exit 0
    ;;
esac
EOF
chmod +x "$dm_exact_dir/bin/systemctl"

: >"$dm_exact_log"
set +e
dm_exact_out="$(
  # shellcheck disable=SC2016  # expand inside the child shell
  env PATH="$dm_exact_dir/bin:$STUB_BIN:$PATH" \
    DM_EXACT_LOG="$dm_exact_log" \
    DM_STATE_FILE="$dm_exact_state" \
    DISPLAY_MANAGER_LINK="$dm_exact_dir/no-dm-link" \
    bash -c 'set -o pipefail; source "$1/install.sh"; disable_display_managers' _ "$REPO_ROOT" 2>&1
)"
dm_exact_rc=$?
set -e
list_calls="$(grep -cx -- 'list-unit-files' "$dm_exact_log" || true)"
if [[ $dm_exact_rc -ne 0 || "$list_calls" != "1" ]] ||
  [[ "$(cat "$dm_exact_state" 2>/dev/null)" != "lightdm.service" ]] ||
  grep -Eq -- '(is-enabled|disable) (gdm|sddm|lxdm)\.service' "$dm_exact_log" ||
  ! grep -Fxq -- 'disable lightdm.service' "$dm_exact_log"; then
  dm_exact_report+=" [exact match / single call: rc=$dm_exact_rc, list_calls=$list_calls, state=$(cat "$dm_exact_state" 2>/dev/null), log=$(tr '\n' ';' <"$dm_exact_log"), out=$dm_exact_out]"
fi

# Non-zero exit from systemctl list-unit-files does not abort under pipefail.
: >"$dm_exact_log"
rm -f -- "$dm_exact_state"
set +e
dm_fail_list_out="$(
  # shellcheck disable=SC2016  # expand inside the child shell
  env PATH="$dm_exact_dir/bin:$STUB_BIN:$PATH" \
    DM_EXACT_LOG="$dm_exact_log" \
    DM_EXACT_FAIL_LIST=1 \
    DM_STATE_FILE="$dm_exact_state" \
    DISPLAY_MANAGER_LINK="$dm_exact_dir/no-dm-link" \
    bash -c 'set -o pipefail; source "$1/install.sh"; disable_display_managers' _ "$REPO_ROOT" 2>&1
)"
dm_fail_list_rc=$?
set -e
fail_list_calls="$(grep -cx -- 'list-unit-files' "$dm_exact_log" || true)"
if [[ $dm_fail_list_rc -ne 0 || "$fail_list_calls" != "1" ||
  "$dm_fail_list_out" != *"No enabled display managers found."* ]] ||
  grep -Eq -- '(is-enabled|disable) (sddm|lightdm|gdm|lxdm)\.service' "$dm_exact_log"; then
  dm_exact_report+=" [failed list-unit-files: rc=$dm_fail_list_rc, calls=$fail_list_calls, out=$dm_fail_list_out]"
fi

if [[ -z "$dm_exact_report" ]]; then
  pass "disable_display_managers calls list-unit-files once, matches exact DM unit names, and handles list failure"
else
  fail "disable_display_managers list-unit-files matching:$dm_exact_report"
fi

# install.sh --list-sessions discovers X11 and Wayland freedesktop entries without root or side effects
ls_dir="$TMP_DIR/list_sessions"
rm -rf "$ls_dir"
mkdir -p "$ls_dir/home" "$ls_dir/bin" "$ls_dir/empty_x" "$ls_dir/empty_w" \
  "$ls_dir/root/usr/bin" "$ls_dir/root/usr/lib" "$ls_dir/root/usr/share/xsessions" "$ls_dir/root/usr/share/wayland-sessions"
cp "$SESSION_ROOT/usr/lib/plasma-dbus-run-session-if-needed" "$ls_dir/root/usr/lib/"
cat >"$ls_dir/bin/openbox" <<'EOF'
#!/usr/bin/env bash
exit 0
EOF
cat >"$ls_dir/bin/hyprland" <<'EOF'
#!/usr/bin/env bash
exit 0
EOF
cat >"$ls_dir/bin/gnome-session" <<'EOF'
#!/usr/bin/env bash
exit 0
EOF
cp "$ls_dir/bin/openbox" "$ls_dir/root/usr/bin/i3"
cp "$ls_dir/bin/openbox" "$ls_dir/bin/sway"
chmod +x "$ls_dir/bin/openbox" "$ls_dir/bin/hyprland" "$ls_dir/bin/gnome-session" "$ls_dir/bin/sway" "$ls_dir/root/usr/bin/i3"

ls_report=""

# 1) --help mentions --list-sessions and empty dirs exit 0 cleanly with no sudo
help_ls_out="$(bash "$REPO_ROOT/install.sh" --help)"
if [[ "$help_ls_out" != *"--list-sessions"* ]]; then
  ls_report+=" [missing from --help]"
fi
: >"$STUB_LOG"
set +e
empty_ls_out="$(HOME="$ls_dir/home" XSESSIONS_DIR="$ls_dir/missing_x" WAYLAND_SESSIONS_DIR="$ls_dir/empty_w" bash "$REPO_ROOT/install.sh" --list-sessions 2>&1)"
empty_ls_rc=$?
set -e
if [[ $empty_ls_rc -ne 0 || "$empty_ls_out" != *"No session entries found in $ls_dir/missing_x or $ls_dir/empty_w."* || -s "$STUB_LOG" || -e "$ls_dir/home/.config" ]]; then
  ls_report+=" [empty dirs: rc=$empty_ls_rc, out=$empty_ls_out]"
fi

# 2) Real discovery across SESSION_ROOT with ready, built-in collision, TryExec, missing cmd, Hidden, NoDisplay, unsupported Exec, and spaced name
cat >"$ls_dir/root/usr/share/xsessions/openbox.desktop" <<'EOF'
[Desktop Entry]
Name=Openbox
Exec=openbox --startup "hello world"
DesktopNames=OPENBOX;LXDE
EOF
cat >"$ls_dir/root/usr/share/xsessions/I3.desktop" <<'EOF'
[Desktop Entry]
Name=i3
Exec=/usr/bin/i3
EOF
cat >"$ls_dir/root/usr/share/xsessions/tryfail.desktop" <<'EOF'
[Desktop Entry]
Name=Missing Try
TryExec=missing-tryexec-bin
Exec=openbox
EOF
cat >"$ls_dir/root/usr/share/xsessions/badfield.desktop" <<'EOF'
[Desktop Entry]
Name=Bad Field
Exec=openbox %U
EOF
cat >"$ls_dir/root/usr/share/xsessions/hidden.desktop" <<'EOF'
[Desktop Entry]
Name=Hidden Session
Hidden=true
Exec=openbox %U
EOF
cat >"$ls_dir/root/usr/share/xsessions/nodisplay.desktop" <<'EOF'
[Desktop Entry]
Name=No Display Session
NoDisplay=true
Exec=openbox
EOF
cat >"$ls_dir/root/usr/share/wayland-sessions/-My Hypr.desktop" <<'EOF'
[Desktop Entry]
Name=Hypr Custom
TryExec=hyprland
Exec=hyprland
DesktopNames=Hyprland
EOF
cat >"$ls_dir/root/usr/share/wayland-sessions/gnome.desktop" <<'EOF'
[Desktop Entry]
Name=GNOME
Exec=gnome-session
DesktopNames=GNOME
EOF
cat >"$ls_dir/root/usr/share/wayland-sessions/missingcmd.desktop" <<'EOF'
[Desktop Entry]
Name=Missing Cmd
Exec=missing-wayland-wm-bin
EOF
cat >"$ls_dir/root/usr/share/wayland-sessions/sway-helper.desktop" <<'EOF'
[Desktop Entry]
Name=Sway Helper
Exec=/usr/lib/plasma-dbus-run-session-if-needed /usr/bin/missing-helper --flag
EOF

: >"$STUB_LOG"
set +e
full_ls_out="$(HOME="$ls_dir/home" PATH="$ls_dir/bin:$STUB_BIN:$PATH" SESSION_ROOT="$ls_dir/root" XSESSIONS_DIR="" WAYLAND_SESSIONS_DIR="" LC_ALL=C bash "$REPO_ROOT/install.sh" --list-sessions 2>&1)"
full_ls_rc=$?
set -e
if [[ $full_ls_rc -ne 0 || -s "$STUB_LOG" || -e "$ls_dir/home/.config" ]] ||
  [[ "$full_ls_out" != *"[x11] Openbox ($ls_dir/root/usr/share/xsessions/openbox.desktop) — ready; desktop: OPENBOX:LXDE"$'\n'* ||
    "$full_ls_out" != *"--init-template --de openbox --from-session $ls_dir/root/usr/share/xsessions/openbox.desktop"* ||
    "$full_ls_out" != *"[x11] i3 ($ls_dir/root/usr/share/xsessions/I3.desktop) — ready; built-in: --de i3"* ||
    "$full_ls_out" != *"--init-template --de i3-custom --from-session $ls_dir/root/usr/share/xsessions/I3.desktop"* ||
    "$full_ls_out" != *"[x11] Missing Try ($ls_dir/root/usr/share/xsessions/tryfail.desktop) — unavailable (missing TryExec: missing-tryexec-bin)"* ||
    "$full_ls_out" != *"[x11] Bad Field ($ls_dir/root/usr/share/xsessions/badfield.desktop) — unsupported (Missing or unsupported Exec"* ||
    "$full_ls_out" == *"Hidden Session"* ||
    "$full_ls_out" == *"No Display Session"* ||
    "$full_ls_out" != *"[wayland] Hypr Custom ($ls_dir/root/usr/share/wayland-sessions/-My Hypr.desktop) — ready; desktop: Hyprland"* ||
    "$full_ls_out" != *"--init-template --wayland --de my-hypr --from-session "* ||
    "$full_ls_out" != *"[wayland] GNOME ($ls_dir/root/usr/share/wayland-sessions/gnome.desktop) — ready; built-in: --de gnome; desktop: GNOME"$'\n'"  install: $CMD_INSTALL --de gnome"$'\n'* ||
    "$full_ls_out" == *"gnome-custom"* ||
    "$full_ls_out" != *"[wayland] Missing Cmd ($ls_dir/root/usr/share/wayland-sessions/missingcmd.desktop) — unavailable (missing command: missing-wayland-wm-bin)"* ]]; then
  ls_report+=" [discovery mismatch: rc=$full_ls_rc, out=$full_ls_out]"
fi

# Verify no init line is emitted for unavailable/unsupported entries
if grep -A1 -E 'Missing Try|Bad Field|Missing Cmd' <<<"$full_ls_out" | grep -q '^[[:space:]]*init:'; then
  ls_report+=" [unexpected init line on non-ready entry]"
fi

# A custom id without a template: the install, --recover, --fix, --login-mode and --doctor name --wayland in the command
# when the id's only session entry is a Wayland one, no --wayland for an X11 entry, and a note behind the command when
# there is no entry.
mkdir -p "$ls_dir/state/lightxdm"
for ls_init_case in "missingcmd| --wayland --de missingcmd" "openbox| --de openbox" \
  "no-such-wm| --de no-such-wm (add --wayland for a Wayland compositor)"; do
  ls_init_id="${ls_init_case%%|*}"
  printf 'de=%s\nno_packages=1\n' "$ls_init_id" >"$ls_dir/state/lightxdm/install-choices"
  for ls_init_mode in "=> For a custom session, create its template first: |--no-packages --de $ls_init_id" \
    "=> Create a custom template first with: |--recover --de $ls_init_id" "=> Create a custom template first with: |--fix --de $ls_init_id" \
    "=> Create its template first with: |--login-mode password --de $ls_init_id" " for de=$ls_init_id — run: |--doctor"; do
    read -r -a ls_init_args <<<"${ls_init_mode#*|}"
    ls_init_end="" ls_init_state="$ls_dir/no-state"
    [[ "${ls_init_args[0]}" != --doctor ]] || ls_init_end=")" ls_init_state="$ls_dir/state"
    ls_init_rc=0
    ls_init_out="$(HOME="$ls_dir/home" XDG_STATE_HOME="$ls_init_state" PATH="$ls_dir/bin:$STUB_BIN:$PATH" SESSION_ROOT="$ls_dir/root" XSESSIONS_DIR="" \
      WAYLAND_SESSIONS_DIR="" LC_ALL=C bash "$REPO_ROOT/install.sh" "${ls_init_args[@]}" 2>&1)" || ls_init_rc=$?
    # Only --doctor asks the systemctl stub, which logs that.
    if [[ $ls_init_rc -ne 1 || ( -s "$STUB_LOG" && -z "$ls_init_end" ) || -e "$ls_dir/home/.config" ||
      "$ls_init_out" == *"No session entry named"* ||
      "$ls_init_out"$'\n' != *"${ls_init_mode%%|*}$CMD_INSTALL --init-template${ls_init_case#*|}$ls_init_end"$'\n'* ]]; then
      ls_report+=" [missing template for $ls_init_id, ${ls_init_args[*]}: rc=$ls_init_rc, out=$ls_init_out]"
    fi
    : >"$STUB_LOG"
  done
done
# When a script of the saved custom desktop is still in the home folder, all five name the command that copies it back. The
# script names its desktop; one with another name or none counts when lightXDM wrote it for this session type and no template
# has its text any more. An update that waits beside the start file comes first, unless it is empty. Every other file keeps the
# --init-template text.
ls_start_home="$ls_dir/İş home"
mkdir -p "$ls_start_home"
for ls_start_case in own own-private waiting waiting-empty unnamed unnamed-not-recorded unnamed-wrong-type wayland-entry no-entry no-entry-both \
  no-entry-own-xinitrc no-entry-unnamed link unreadable other-desktop not-saved other-name other-name-waiting bundled \
  other-template unnamed-other-template stopped-switch old-xinitrc old-xinitrc-no-entry x11-entry x11-entry-other-pending \
  stopped-builtin stopped-builtin-launcher; do
  ls_start_id=openbox ls_start_saved="" ls_start_mode_bits=755 ls_start_file=.xinitrc ls_start_text=""
  ls_start_modes=("--recover") ls_start_own=""
  rm -f -- "$ls_start_home"/.xinitrc* "$ls_start_home/.wayland-session" "$ls_start_home/.config/lightxdm/.xinitrc-dwm"
  rm -f -- "$ls_dir/state/lightxdm/"{installed-dotfiles,install-pending}
  case "$ls_start_case" in
    unnamed | unnamed-wrong-type | unnamed-other-template | no-entry-unnamed | other-desktop | stopped-* | old-xinitrc* | x11-entry*)
      printf '%064d  .xinitrc\n%064d  .wayland-session\n' 0 0 >"$ls_dir/state/lightxdm/installed-dotfiles"
      ;;
  esac
  case "$ls_start_case" in
    unnamed-wrong-type | wayland-entry | old-xinitrc) ls_start_id=missingcmd ;;
    no-entry* | old-xinitrc-no-entry) ls_start_id=no-such-wm ;;
  esac
  printf '  export DESKTOP_SESSION=%s\r\n# my line\n' "$ls_start_id" >"$ls_start_home/.xinitrc"
  case "$ls_start_case" in
    own) ls_start_modes=("--no-packages" "--recover" "--fix" "--login-mode password" "--doctor") ;;
    own-private)
      ls_start_mode_bits=700
      chmod 600 "$ls_start_home/.xinitrc"
      ;;
    waiting)
      ls_start_file=.xinitrc.lightxdm-new ls_start_mode_bits=700
      printf '# the newer template, private\n' >"$ls_start_home/$ls_start_file"
      chmod 700 "$ls_start_home/$ls_start_file"
      ;;
    waiting-empty) : >"$ls_start_home/.xinitrc.lightxdm-new" ;;
    unnamed*)
      printf '# my line\n' >"$ls_start_home/.xinitrc"
      if [[ "$ls_start_case" == unnamed ]]; then
        printf 'de=openbox\nupdate=0\n' >"$ls_dir/state/lightxdm/install-pending"
      elif [[ "$ls_start_case" == unnamed-not-recorded ]]; then
        ls_start_text="--init-template --de openbox"
      elif [[ "$ls_start_case" == unnamed-wrong-type ]]; then
        ls_start_text="--init-template --wayland --de missingcmd"
      elif [[ "$ls_start_case" == unnamed-other-template ]]; then
        ls_start_text="--init-template --de openbox" ls_start_own=.xinitrc-dwm
      fi
      ;;
    wayland-entry | no-entry-own-xinitrc)
      ls_start_file=.wayland-session
      printf "export DESKTOP_SESSION='%s' # my line\n" "$ls_start_id" >"$ls_start_home/.wayland-session"
      printf '# a script that lightXDM did not write\n' >"$ls_start_home/.xinitrc"
      ;;
    no-entry | no-entry-both | no-entry-unnamed)
      cp "$ls_start_home/.xinitrc" "$ls_start_home/.wayland-session"
      if [[ "$ls_start_case" != no-entry ]]; then
        ls_start_file=.wayland-session
        chmod 755 "$ls_start_home/.wayland-session"
        [[ "$ls_start_case" == no-entry-both ]] || printf '# my line\n' >"$ls_start_home/.wayland-session"
      fi
      ;;
    link)
      ls_start_text="--init-template --de openbox"
      mv "$ls_start_home/.xinitrc" "$ls_start_home/own-script"
      ln -s own-script "$ls_start_home/.xinitrc"
      ;;
    unreadable)
      ls_start_text="--init-template --de openbox"
      chmod 000 "$ls_start_home/.xinitrc"
      ;;
    other-desktop)
      ls_start_text="--init-template --de openbox"
      cat "$REPO_ROOT/dotfiles/.xinitrc-i3" >>"$ls_start_home/.xinitrc"
      ;;
    not-saved) ls_start_saved=dwm ls_start_text="--init-template --de openbox" ;;
    # The user's own spelling, as in DESKTOP_SESSION=Hyprland for the desktop hyprland.
    other-name) printf 'export DESKTOP_SESSION=OpenBox\n' >"$ls_start_home/.xinitrc" ;;
    other-name-waiting)
      ls_start_file=.xinitrc.lightxdm-new
      printf 'export DESKTOP_SESSION=OpenBox\n' >"$ls_start_home/$ls_start_file"
      ;;
    bundled)
      ls_start_text="--init-template --de openbox"
      cp "$REPO_ROOT/dotfiles/.xinitrc-i3" "$ls_start_home/.xinitrc"
      ;;
    other-template)
      # As after --recover --de dwm.
      ls_start_text="--init-template --de openbox" ls_start_own=.xinitrc-dwm
      printf 'export DESKTOP_SESSION=dwm\n' >"$ls_start_home/.xinitrc"
      ;;
    stopped-switch)
      ls_start_text="--init-template --de openbox" ls_start_modes=("--no-packages")
      printf '# the script of dwm\n' >"$ls_start_home/.xinitrc"
      printf 'de=dwm\nupdate=0\n' >"$ls_dir/state/lightxdm/install-pending"
      ;;
    # A ~/.xinitrc that names the id is left from the X11 template the user had before, beside an edited Wayland launcher.
    old-xinitrc | old-xinitrc-no-entry)
      ls_start_text="--init-template --wayland --de $ls_start_id"
      cp "$ls_start_home/.xinitrc" "$ls_start_home/.xinitrc.lightxdm-new"
      printf 'export DESKTOP_SESSION=Other # my line\n' >"$ls_start_home/.wayland-session"
      chmod 755 "$ls_start_home/.wayland-session"
      ;;
    # The entry of openbox is for X11, but the last install was for Wayland. A stopped one for dwm proves nothing for openbox.
    x11-entry | x11-entry-other-pending)
      printf '# my line\n' >"$ls_start_home/.wayland-session"
      chmod 755 "$ls_start_home/.wayland-session"
      if [[ "$ls_start_case" == x11-entry ]]; then
        ls_start_file=.wayland-session
      else
        ls_start_text="--init-template --de openbox"
        printf '# my line\n' >"$ls_start_home/.xinitrc"
        printf 'de=dwm\nupdate=0\n' >"$ls_dir/state/lightxdm/install-pending"
      fi
      ;;
    # A stopped install for a built-in desktop left the script as it was, or put its own launcher beside it.
    stopped-builtin | stopped-builtin-launcher)
      printf '# my line\n' >"$ls_start_home/.xinitrc"
      printf 'de=plasma\nupdate=0\n' >"$ls_dir/state/lightxdm/install-pending"
      if [[ "$ls_start_case" == stopped-builtin-launcher ]]; then
        cp "$REPO_ROOT/dotfiles/.wayland-session-plasma" "$ls_start_home/.wayland-session"
        chmod 755 "$ls_start_home/.wayland-session"
      fi
      ;;
  esac
  case "$ls_start_case" in
    other-name | bundled | other-template)
      ls_start_sum="$(sha256sum <"$ls_start_home/.xinitrc")"
      printf '%s  .xinitrc\n' "${ls_start_sum%% *}" >"$ls_dir/state/lightxdm/installed-dotfiles"
      ;;
  esac
  if [[ -n "$ls_start_own" ]]; then
    mkdir -p "$ls_start_home/.config/lightxdm"
    cp "$ls_start_home/.xinitrc" "$ls_start_home/.config/lightxdm/$ls_start_own"
  fi
  if [[ -n "$ls_start_text" ]]; then
    ls_start_text="$CMD_INSTALL $ls_start_text"
  else
    LC_ALL=C.UTF-8 printf -v ls_start_text 'install -Dm%s -- %q %q' "$ls_start_mode_bits" "$ls_start_home/$ls_start_file" \
      "$ls_start_home/.config/lightxdm/${ls_start_file%.lightxdm-new}-$ls_start_id"
  fi
  printf 'de=%s\nno_packages=1\n' "${ls_start_saved:-$ls_start_id}" >"$ls_dir/state/lightxdm/install-choices"
  for ls_start_mode in "${ls_start_modes[@]}"; do
    read -r -a ls_start_args <<<"$ls_start_mode"
    ls_start_end=")"
    [[ "$ls_start_mode" == --doctor ]] || ls_start_end="" ls_start_args+=(--de "$ls_start_id")
    ls_start_rc=0
    ls_start_out="$(HOME="$ls_start_home" XDG_STATE_HOME="$ls_dir/state" PATH="$ls_dir/bin:$STUB_BIN:$PATH" SESSION_ROOT="$ls_dir/root" XSESSIONS_DIR="" \
      WAYLAND_SESSIONS_DIR="" LC_ALL=C bash "$REPO_ROOT/install.sh" "${ls_start_args[@]}" 2>&1)" || ls_start_rc=$?
    if [[ $ls_start_rc -ne 1 || "$ls_start_out"$'\n' != *": $ls_start_text$ls_start_end"$'\n'* ||
      "$(ls -A "$ls_start_home/.config/lightxdm" 2>/dev/null)" != "$ls_start_own" ]]; then
      ls_report+=" [lost template, start file $ls_start_case, ${ls_start_args[*]}: rc=$ls_start_rc, out=$ls_start_out]"
    fi
    : >"$STUB_LOG"
  done
done

# A new template for the saved desktop makes the installed script of the deleted one an older version, so --init-template saves
# that script first. A template of another desktop changes nothing for it. The command printed for the saved desktop keeps its choices.
for ls_init_case in saved xfce plasma other-custom other-built-in no-copy; do
  rm -f -- "$ls_start_home"/.xinitrc* "$ls_start_home/.config/lightxdm/"{.xinitrc,.wayland-session}-*
  printf '# my line\n' >"$ls_start_home/.xinitrc"
  : >"$ls_start_home/.xinitrc.lightxdm.absent"
  ls_start_sum="$(sha256sum <"$ls_start_home/.xinitrc")"
  printf '%s  .xinitrc\n' "${ls_start_sum%% *}" >"$ls_dir/state/lightxdm/installed-dotfiles"
  ls_init_id=openbox
  [[ "$ls_init_case" != @(xfce|plasma) ]] || ls_init_id="$ls_init_case"
  printf 'de=%s\nno_packages=1\nno_keyring=1\n' "$ls_init_id" >"$ls_dir/state/lightxdm/install-choices"
  ls_init_want="0 .xinitrc-$ls_init_id .xinitrc.lightxdm-edited" ls_init_run="--de $ls_init_id --no-packages --no-keyring"
  mkdir -p "$ls_dir/no-copy-bin"
  case "$ls_init_case" in
    plasma) ls_init_want="0 .wayland-session-plasma " ;;
    other-custom) ls_init_id=dwm ls_init_want="0 .xinitrc-dwm " ls_init_run="--no-packages --de dwm" ;;
    other-built-in) ls_init_id=i3 ls_init_want="0 .xinitrc-i3 " ls_init_run="--de i3" ;;
    no-copy)
      ls_init_want="1  "
      printf '#!/bin/sh\nexit 1\n' >"$ls_dir/no-copy-bin/cp"
      chmod 755 "$ls_dir/no-copy-bin/cp"
      ;;
  esac
  ls_init_rc=0
  ls_init_out="$(HOME="$ls_start_home" XDG_STATE_HOME="$ls_dir/state" PATH="$ls_dir/no-copy-bin:$STUB_BIN:$PATH" LC_ALL=C \
    bash "$REPO_ROOT/install.sh" --init-template --de "$ls_init_id" 2>&1)" || ls_init_rc=$?
  ls_init_copy="$(cd "$ls_start_home" && compgen -G '.xinitrc.lightxdm-edited*')" || true
  if [[ "$ls_init_rc $(ls -A "$ls_start_home/.config/lightxdm") $ls_init_copy" != "$ls_init_want" ]] ||
    { [[ -n "$ls_init_copy" ]] && ! cmp -s "$ls_start_home/$ls_init_copy" "$ls_start_home/.xinitrc"; } ||
    [[ "$ls_init_case" == no-copy && "$ls_init_out" != *"Could not save a copy of $ls_start_home/.xinitrc"* ]] ||
    [[ "$ls_init_case" != no-copy && "$ls_init_out" != *", then run: $CMD_INSTALL $ls_init_run" ]]; then
    ls_report+=" [new template, $ls_init_case: rc=$ls_init_rc, copy=$ls_init_copy, out=$ls_init_out]"
  fi
done

# 2b) As the --install-session gate does, a missing startx makes X11 entries unavailable (a built-in one
# keeps its --de hint) and a missing Plasma wrapper target makes a Wayland entry unavailable
ls_nostartx_bin="$ls_dir/nostartx_bin"
mkdir -p "$ls_nostartx_bin"
cp "$ls_dir/bin/"{openbox,hyprland,gnome-session,sway} "$ls_nostartx_bin/"
ln -sf "$(command -v dirname)" "$ls_nostartx_bin/dirname"
ls_bash="$(command -v bash)"
# The gate's syntax check of an existing template runs bash from PATH.
ln -sf "$ls_bash" "$ls_nostartx_bin/bash"
set +e
nx_ls_out="$(HOME="$ls_dir/home" PATH="$ls_nostartx_bin" SESSION_ROOT="$ls_dir/root" XSESSIONS_DIR="" WAYLAND_SESSIONS_DIR="" LC_ALL=C "$ls_bash" "$REPO_ROOT/install.sh" --list-sessions 2>&1)"
nx_ls_rc=$?
nx_ls_json="$(HOME="$ls_dir/home" PATH="$ls_nostartx_bin" SESSION_ROOT="$ls_dir/root" XSESSIONS_DIR="" WAYLAND_SESSIONS_DIR="" LC_ALL=C "$ls_bash" "$REPO_ROOT/install.sh" --list-sessions --json 2>&1)"
nx_ls_json_rc=$?
set -e
nx_ob_lines="$(grep -A1 -F -- "[x11] Openbox (" <<<"$nx_ls_out" || true)"
nx_i3_lines="$(grep -A1 -F -- "[x11] i3 (" <<<"$nx_ls_out" || true)"
nx_ob_json="$(grep -F -- "\"file\": \"$ls_dir/root/usr/share/xsessions/openbox.desktop\"" <<<"$nx_ls_json" || true)"
nx_gnome_json="$(grep -F -- "\"file\": \"$ls_dir/root/usr/share/wayland-sessions/gnome.desktop\"" <<<"$nx_ls_json" || true)"
nx_sway_json="$(grep -F -- "\"file\": \"$ls_dir/root/usr/share/wayland-sessions/sway-helper.desktop\"" <<<"$nx_ls_json" || true)"
nx_json_install="${CMD_INSTALL//\\/\\\\}" # JSON doubles the backslashes of an escaped path
if [[ $nx_ls_rc -ne 0 || $nx_ls_json_rc -ne 0 || -e "$ls_dir/home/.config" ||
  "$nx_ob_lines" != *"— unavailable (missing command: startx (xorg-xinit)); desktop: OPENBOX:LXDE"* ||
  "$nx_ob_lines" == *"  init: "* || "$nx_ob_lines" == *"  install: "* ||
  "$nx_i3_lines" != *"— unavailable (missing command: startx (xorg-xinit)); built-in: --de i3"$'\n'"  install: "*"install.sh --de i3" ||
  "$nx_ls_out" != *"[wayland] Sway Helper ($ls_dir/root/usr/share/wayland-sessions/sway-helper.desktop) — unavailable (missing command: /usr/bin/missing-helper)"* ||
  "$nx_ob_json" != *'"ready": false'* || "$nx_ob_json" != *'"missing_command": "startx"'* ||
  "$nx_gnome_json" != *'"suggested_id": "gnome"'* || "$nx_gnome_json" != *'"suggested_init_command": null'* ||
  "$nx_gnome_json" != *"\"suggested_install_command\": \"$nx_json_install --de gnome\""* ||
  "$nx_sway_json" != *'"ready": false'* || "$nx_sway_json" != *'"missing_command": "/usr/bin/missing-helper"'* ]]; then
  ls_report+=" [no startx or missing wrapped command: rc=$nx_ls_rc/$nx_ls_json_rc, out=$nx_ls_out, json=$nx_ls_json]"
fi
# The gate reuses an existing Wayland template and checks only that (check_reused_session_template), so
# Sway Helper is ready with one that passes (a separate HOME: 2b asserts that no ~/.config exists)
ls_tmpl_home="$ls_dir/tmpl_home"
mkdir -p "$ls_tmpl_home/.config/lightxdm"
printf '#!/bin/bash\nexec sway\n' >"$ls_tmpl_home/.config/lightxdm/.wayland-session-sway-helper"
set +e
tm_ls_out="$(HOME="$ls_tmpl_home" PATH="$ls_nostartx_bin" SESSION_ROOT="$ls_dir/root" XSESSIONS_DIR="" WAYLAND_SESSIONS_DIR="" LC_ALL=C "$ls_bash" "$REPO_ROOT/install.sh" --list-sessions 2>&1)"
tm_ls_rc=$?
set -e
if [[ $tm_ls_rc -ne 0 || "$tm_ls_out" != *"[wayland] Sway Helper ($ls_dir/root/usr/share/wayland-sessions/sway-helper.desktop) — ready; template exists: $ls_tmpl_home/.config/lightxdm/.wayland-session-sway-helper"* ||
  "$tm_ls_out" != *"possible session ID collision for sway-helper"* ]]; then
  ls_report+=" [existing Wayland template: rc=$tm_ls_rc, out=$tm_ls_out]"
fi
# A template that fails those checks leaves a custom entry unavailable, with no install: line and a null JSON
# command, as the gate refuses it: a missing command (Sway Helper), a symlink (Hypr Custom, whose Exec words
# exist), an X11 template naming a missing command with startx on PATH (Openbox), and in a second HOME a Bash
# syntax error (Sway Helper), a directory (Openbox) and a hard link to ~/.wayland-session, the launcher itself
# (Hypr Custom). A failing i3-custom template drops only the custom command: the built-in i3 keeps its --de hint.
ls_bad_home="$ls_dir/bad_tmpl_home"
ls_bad_tmpl="$ls_bad_home/.config/lightxdm"
ls_syntax_home="$ls_dir/syntax_tmpl_home"
mkdir -p "$ls_bad_tmpl" "$ls_syntax_home/.config/lightxdm"
printf '#!/bin/bash\nexec /usr/bin/missing-helper --flag\n' >"$ls_bad_tmpl/.wayland-session-sway-helper"
printf '#!/bin/bash\nexec hyprland\n' >"$ls_dir/my-hypr-template"
ln -s "$ls_dir/my-hypr-template" "$ls_bad_tmpl/.wayland-session-my-hypr"
printf '#!/bin/bash\nexec missing-x11-wm\n' >"$ls_bad_tmpl/.xinitrc-openbox"
cp "$ls_bad_tmpl/.xinitrc-openbox" "$ls_bad_tmpl/.xinitrc-i3-custom"
printf '#!/bin/bash\nif true; then\nexec sway\n' >"$ls_syntax_home/.config/lightxdm/.wayland-session-sway-helper"
mkdir "$ls_syntax_home/.config/lightxdm/.xinitrc-openbox"
printf '#!/bin/bash\nexec hyprland\n' >"$ls_syntax_home/.wayland-session"
ln "$ls_syntax_home/.wayland-session" "$ls_syntax_home/.config/lightxdm/.wayland-session-my-hypr"
set +e
bt_ls_out="$(HOME="$ls_bad_home" PATH="$ls_dir/bin:$STUB_BIN:$PATH" SESSION_ROOT="$ls_dir/root" XSESSIONS_DIR="" WAYLAND_SESSIONS_DIR="" LC_ALL=C bash "$REPO_ROOT/install.sh" --list-sessions 2>&1)"
bt_ls_rc=$?
bt_ls_json="$(HOME="$ls_bad_home" PATH="$ls_dir/bin:$STUB_BIN:$PATH" SESSION_ROOT="$ls_dir/root" XSESSIONS_DIR="" WAYLAND_SESSIONS_DIR="" LC_ALL=C bash "$REPO_ROOT/install.sh" --list-sessions --json 2>&1)"
bt_ls_json_rc=$?
st_ls_out="$(HOME="$ls_syntax_home" PATH="$ls_dir/bin:$STUB_BIN:$PATH" SESSION_ROOT="$ls_dir/root" XSESSIONS_DIR="" WAYLAND_SESSIONS_DIR="" LC_ALL=C bash "$REPO_ROOT/install.sh" --list-sessions 2>&1)"
st_ls_rc=$?
st_ls_json="$(HOME="$ls_syntax_home" PATH="$ls_dir/bin:$STUB_BIN:$PATH" SESSION_ROOT="$ls_dir/root" XSESSIONS_DIR="" WAYLAND_SESSIONS_DIR="" LC_ALL=C bash "$REPO_ROOT/install.sh" --list-sessions --json 2>&1)"
st_ls_json_rc=$?
st_is_out="$(HOME="$ls_syntax_home" PATH="$ls_dir/bin:$STUB_BIN:$PATH" SESSION_ROOT="$ls_dir/root" XSESSIONS_DIR="" WAYLAND_SESSIONS_DIR="" LC_ALL=C bash "$REPO_ROOT/install.sh" --install-session openbox --dry-run 2>&1)"
st_is_rc=$?
set -e
bt_sway_lines="$(grep -A1 -F -- "[wayland] Sway Helper (" <<<"$bt_ls_out" || true)"
bt_hypr_lines="$(grep -A1 -F -- "[wayland] Hypr Custom (" <<<"$bt_ls_out" || true)"
bt_ob_lines="$(grep -A1 -F -- "[x11] Openbox (" <<<"$bt_ls_out" || true)"
bt_i3_lines="$(grep -A1 -F -- "[x11] i3 (" <<<"$bt_ls_out" || true)"
st_sway_lines="$(grep -A1 -F -- "[wayland] Sway Helper (" <<<"$st_ls_out" || true)"
st_ob_lines="$(grep -A1 -F -- "[x11] Openbox (" <<<"$st_ls_out" || true)"
st_hypr_lines="$(grep -A1 -F -- "[wayland] Hypr Custom (" <<<"$st_ls_out" || true)"
if [[ $bt_ls_rc -ne 0 || $bt_ls_json_rc -ne 0 || $st_ls_rc -ne 0 || $st_ls_json_rc -ne 0 ||
  "$bt_sway_lines" != *"— unavailable (session template fails the --install-session checks: $ls_bad_tmpl/.wayland-session-sway-helper)"* ||
  "$bt_hypr_lines" != *"— unavailable (non-regular or symlinked session template: $ls_bad_tmpl/.wayland-session-my-hypr)"* ||
  "$bt_ob_lines" != *"— unavailable (session template fails the --install-session checks: $ls_bad_tmpl/.xinitrc-openbox)"* ||
  "$st_sway_lines" != *"— unavailable (session template fails the --install-session checks: $ls_syntax_home/.config/lightxdm/.wayland-session-sway-helper)"* ||
  "$st_ob_lines" != *"— unavailable (non-regular or symlinked session template: $ls_syntax_home/.config/lightxdm/.xinitrc-openbox)"* ||
  "$st_hypr_lines" != *"— unavailable (session template fails the --install-session checks: $ls_syntax_home/.config/lightxdm/.wayland-session-my-hypr)"* ||
  "$bt_sway_lines$bt_hypr_lines$bt_ob_lines$st_sway_lines$st_ob_lines$st_hypr_lines" == *"  install: "* ||
  $st_is_rc -ne 1 || "$st_is_out" != *"Refusing non-regular or symlinked session template: $ls_syntax_home/.config/lightxdm/.xinitrc-openbox"* ||
  "$bt_i3_lines" != *"— ready; built-in: --de i3; template exists: $ls_bad_tmpl/.xinitrc-i3-custom"$'\n'"  install: "*"install.sh --de i3" ]]; then
  ls_report+=" [failing reused templates: rc=$bt_ls_rc/$bt_ls_json_rc/$st_ls_rc/$st_ls_json_rc/$st_is_rc, out=$bt_ls_out, second out=$st_ls_out, gate=$st_is_out]"
fi
bt_sway_js="$(grep -F -- "\"file\": \"$ls_dir/root/usr/share/wayland-sessions/sway-helper.desktop\"" <<<"$bt_ls_json" || true)"
bt_hypr_js="$(grep -F -- "\"file\": \"$ls_dir/root/usr/share/wayland-sessions/-My Hypr.desktop\"" <<<"$bt_ls_json" || true)"
bt_ob_js="$(grep -F -- "\"file\": \"$ls_dir/root/usr/share/xsessions/openbox.desktop\"" <<<"$bt_ls_json" || true)"
bt_i3_js="$(grep -F -- "\"file\": \"$ls_dir/root/usr/share/xsessions/I3.desktop\"" <<<"$bt_ls_json" || true)"
st_sway_js="$(grep -F -- "\"file\": \"$ls_dir/root/usr/share/wayland-sessions/sway-helper.desktop\"" <<<"$st_ls_json" || true)"
st_ob_js="$(grep -F -- "\"file\": \"$ls_dir/root/usr/share/xsessions/openbox.desktop\"" <<<"$st_ls_json" || true)"
st_hypr_js="$(grep -F -- "\"file\": \"$ls_dir/root/usr/share/wayland-sessions/-My Hypr.desktop\"" <<<"$st_ls_json" || true)"
for ls_bad_js in "$bt_sway_js" "$bt_hypr_js" "$bt_ob_js" "$st_sway_js" "$st_ob_js" "$st_hypr_js"; do
  if [[ "$ls_bad_js" != *'"ready": false'* || "$ls_bad_js" != *'"suggested_install_command": null'* ]]; then
    ls_report+=" [failing reused template json: $ls_bad_js]"
  fi
done
if [[ "$bt_i3_js" != *'"ready": true'* || "$bt_i3_js" != *"\"suggested_install_command\": \"$nx_json_install --de i3\""* ||
  "$bt_i3_js" != *'"suggested_init_command": null'* ]]; then
  ls_report+=" [built-in i3 with a failing custom template json: $bt_i3_js]"
fi
# The gate refuses a symlinked ~/.config/lightxdm (a stow layout) before it reuses a template, so Sway Helper is
# unavailable with the gate's reason although its template there passes, and the built-in i3 keeps only its --de
# hint (startx on PATH, so only the directory decides). Readiness checks the directory only after the checks that
# make an entry unavailable, so Missing Try and Missing Cmd keep their own reasons.
ls_link_home="$ls_dir/link_tmpl_home"
mkdir -p "$ls_link_home/.config" "$ls_dir/stow_lightxdm"
printf '#!/bin/bash\nexec sway\n' >"$ls_dir/stow_lightxdm/.wayland-session-sway-helper"
ln -s "$ls_dir/stow_lightxdm" "$ls_link_home/.config/lightxdm"
set +e
lk_ls_out="$(HOME="$ls_link_home" PATH="$ls_dir/bin:$STUB_BIN:$PATH" SESSION_ROOT="$ls_dir/root" XSESSIONS_DIR="" WAYLAND_SESSIONS_DIR="" LC_ALL=C bash "$REPO_ROOT/install.sh" --list-sessions 2>&1)"
lk_ls_rc=$?
lk_ls_json="$(HOME="$ls_link_home" PATH="$ls_dir/bin:$STUB_BIN:$PATH" SESSION_ROOT="$ls_dir/root" XSESSIONS_DIR="" WAYLAND_SESSIONS_DIR="" LC_ALL=C bash "$REPO_ROOT/install.sh" --list-sessions --json 2>&1)"
lk_ls_json_rc=$?
lk_is_out="$(HOME="$ls_link_home" PATH="$ls_dir/bin:$STUB_BIN:$PATH" SESSION_ROOT="$ls_dir/root" XSESSIONS_DIR="" WAYLAND_SESSIONS_DIR="" LC_ALL=C bash "$REPO_ROOT/install.sh" --install-session sway-helper --dry-run 2>&1)"
lk_is_rc=$?
set -e
lk_sway_lines="$(grep -A1 -F -- "[wayland] Sway Helper (" <<<"$lk_ls_out" || true)"
lk_i3_lines="$(grep -A1 -F -- "[x11] i3 (" <<<"$lk_ls_out" || true)"
lk_sway_js="$(grep -F -- "\"file\": \"$ls_dir/root/usr/share/wayland-sessions/sway-helper.desktop\"" <<<"$lk_ls_json" || true)"
lk_i3_js="$(grep -F -- "\"file\": \"$ls_dir/root/usr/share/xsessions/I3.desktop\"" <<<"$lk_ls_json" || true)"
if [[ $lk_ls_rc -ne 0 || $lk_ls_json_rc -ne 0 ||
  "$lk_ls_out" != *"— unavailable (missing TryExec: missing-tryexec-bin)"* ||
  "$lk_ls_out" != *"— unavailable (missing command: missing-wayland-wm-bin)"* ||
  "$lk_sway_lines" != *"— unavailable (Refusing unsafe directory path: $ls_link_home/.config/lightxdm); template exists: "* ||
  "$lk_sway_lines" == *"  install: "* || "$lk_sway_lines" == *"  init: "* ||
  "$lk_i3_lines" != *"— ready; built-in: --de i3"$'\n'"  install: "*"install.sh --de i3" ||
  "$lk_sway_js" != *'"ready": false'* || "$lk_sway_js" != *'"suggested_init_command": null'* ||
  "$lk_sway_js" != *'"suggested_install_command": null'* ||
  "$lk_i3_js" != *'"ready": true'* || "$lk_i3_js" != *'"suggested_init_command": null'* ||
  "$lk_i3_js" != *"\"suggested_install_command\": \"$nx_json_install --de i3\""* ||
  $lk_is_rc -ne 1 || "$lk_is_out" != *"Refusing unsafe directory path: $ls_link_home/.config/lightxdm"* ]]; then
  ls_report+=" [symlinked template directory: rc=$lk_ls_rc/$lk_ls_json_rc/$lk_is_rc, out=$lk_ls_out, json=$lk_ls_json, gate=$lk_is_out]"
fi
# With ~/.config/lightxdm linked to an empty directory and no startx, Sway Helper (no template) stays unavailable
# for its missing wrapped command and the built-in i3 for startx: an unsafe directory makes neither ready.
ls_elink_home="$ls_dir/empty_link_home"
mkdir -p "$ls_elink_home/.config" "$ls_dir/stow_empty"
ln -s "$ls_dir/stow_empty" "$ls_elink_home/.config/lightxdm"
set +e
el_ls_out="$(HOME="$ls_elink_home" PATH="$ls_nostartx_bin" SESSION_ROOT="$ls_dir/root" XSESSIONS_DIR="" WAYLAND_SESSIONS_DIR="" LC_ALL=C "$ls_bash" "$REPO_ROOT/install.sh" --list-sessions 2>&1)"
el_ls_rc=$?
set -e
el_i3_lines="$(grep -A1 -F -- "[x11] i3 (" <<<"$el_ls_out" || true)"
if [[ $el_ls_rc -ne 0 ||
  "$el_ls_out" != *"[wayland] Sway Helper ($ls_dir/root/usr/share/wayland-sessions/sway-helper.desktop) — unavailable (missing command: /usr/bin/missing-helper)"* ||
  "$el_i3_lines" != *"— unavailable (missing command: startx (xorg-xinit)); built-in: --de i3"$'\n'"  install: "*"install.sh --de i3" ]]; then
  ls_report+=" [unavailable entry under a symlinked template directory: rc=$el_ls_rc, out=$el_ls_out]"
fi
# Every install path refuses a symlinked HOME, the built-in --de install included, so the built-in i3 is
# unavailable with the gate's reason and no install: line, even with no startx, whose miss alone keeps that hint
ln -s "$ls_dir/home" "$ls_dir/symlinked_home"
# check_home_dir_safe names a symlinked home's target.
ln -sf "$(command -v readlink)" "$ls_nostartx_bin/readlink"
set +e
sh_ls_out="$(HOME="$ls_dir/symlinked_home" PATH="$ls_nostartx_bin" SESSION_ROOT="$ls_dir/root" XSESSIONS_DIR="" WAYLAND_SESSIONS_DIR="" LC_ALL=C "$ls_bash" "$REPO_ROOT/install.sh" --list-sessions 2>&1)"
sh_ls_rc=$?
set -e
sh_i3_lines="$(grep -A1 -F -- "[x11] i3 (" <<<"$sh_ls_out" || true)"
if [[ $sh_ls_rc -ne 0 || "$sh_i3_lines" == *"  install: "* ||
  "$sh_i3_lines" != *"— unavailable (Refusing unsafe home directory: $ls_dir/symlinked_home is a symlink to "*"); built-in: --de i3"* ]]; then
  ls_report+=" [symlinked HOME: rc=$sh_ls_rc, out=$sh_ls_out]"
fi

# 3) Round-trip suggested init commands for Openbox X11 and spaced Wayland entry, then verify template exists note
# A missing line must reach the -z check below, not abort the suite under set -e and pipefail.
openbox_init_cmd="$(printf '%s\n' "$full_ls_out" | grep -F -- "--de openbox --from-session" | head -n1 | sed 's/^  init: //' || true)"
hypr_init_cmd="$(printf '%s\n' "$full_ls_out" | grep -F -- "--de my-hypr --from-session" | head -n1 | sed 's/^  init: //' || true)"
if [[ -z "$openbox_init_cmd" || -z "$hypr_init_cmd" ]]; then
  ls_report+=" [missing suggested init commands]"
else
  set +e
  HOME="$ls_dir/home" bash -c "$openbox_init_cmd" >/dev/null 2>&1
  ob_init_rc=$?
  HOME="$ls_dir/home" bash -c "$hypr_init_cmd" >/dev/null 2>&1
  hy_init_rc=$?
  set -e
  if [[ $ob_init_rc -ne 0 || $hy_init_rc -ne 0 ]] ||
    ! grep -Fq 'exec openbox --startup hello\ world' "$ls_dir/home/.config/lightxdm/.xinitrc-openbox" ||
    ! grep -Fxq 'export XDG_CURRENT_DESKTOP=OPENBOX:LXDE' "$ls_dir/home/.config/lightxdm/.xinitrc-openbox" ||
    ! grep -Fq 'export XDG_CURRENT_DESKTOP=Hyprland' "$ls_dir/home/.config/lightxdm/.wayland-session-my-hypr" ||
    ! grep -Fq 'exec hyprland' "$ls_dir/home/.config/lightxdm/.wayland-session-my-hypr"; then
    ls_report+=" [roundtrip init failed: ob=$ob_init_rc hy=$hy_init_rc]"
  fi
  after_ls_out="$(HOME="$ls_dir/home" PATH="$ls_dir/bin:$STUB_BIN:$PATH" SESSION_ROOT="$ls_dir/root" XSESSIONS_DIR="" WAYLAND_SESSIONS_DIR="" bash "$REPO_ROOT/install.sh" --list-sessions 2>&1)"
  if [[ "$after_ls_out" != *"; template exists: $ls_dir/home/.config/lightxdm/.xinitrc-openbox"* ||
    "$after_ls_out" != *"; template exists: $ls_dir/home/.config/lightxdm/.wayland-session-my-hypr"* ]]; then
    ls_report+=" [template exists note missing after init: $after_ls_out]"
  fi
fi

# 4) bin/lightxdm-install wrapper forwarding and tr_TR locale safety on uppercase I3
# Without tr_TR.UTF-8, bash warns on stderr and runs in C, so the --list-sessions runs below drop the locale.
tr_locale_env=()
if grep -qix 'tr_tr\.utf-\?8' <<<"$(locale -a 2>/dev/null)"; then
  tr_locale_env=(LANG=tr_TR.UTF-8 LC_ALL=tr_TR.UTF-8)
else
  skip "install.sh --list-sessions under tr_TR.UTF-8 (locale not installed)"
fi
tr_ls_out="$(HOME="$ls_dir/home" PATH="$ls_dir/bin:$STUB_BIN:$PATH" SESSION_ROOT="$ls_dir/root" XSESSIONS_DIR="" WAYLAND_SESSIONS_DIR="" LIGHTXDM_DIR="$REPO_ROOT" env "${tr_locale_env[@]}" "$REPO_ROOT/bin/lightxdm-install" --list-sessions 2>&1)"
if [[ "$tr_ls_out" != *"--init-template --de i3-custom --from-session "* ||
  "$tr_ls_out" != *"; built-in: --de i3"* ]]; then
  ls_report+=" [wrapper/tr_TR mismatch: $tr_ls_out]"
fi

# 5) Unreadable session directory/file fails softly when non-root
if [[ $EUID -ne 0 ]]; then
  mkdir -p "$ls_dir/priv_x" "$ls_dir/perm_w"
  printf '[Desktop Entry]\nName=Secret\nExec=openbox\n' >"$ls_dir/perm_w/unreadable.desktop"
  chmod 000 "$ls_dir/priv_x" "$ls_dir/perm_w/unreadable.desktop"
  set +e
  priv_ls_out="$(HOME="$ls_dir/home" PATH="$ls_dir/bin:$STUB_BIN:$PATH" XSESSIONS_DIR="$ls_dir/priv_x" WAYLAND_SESSIONS_DIR="$ls_dir/perm_w" bash "$REPO_ROOT/install.sh" --list-sessions 2>&1)"
  priv_ls_rc=$?
  set -e
  chmod 755 "$ls_dir/priv_x"
  chmod 644 "$ls_dir/perm_w/unreadable.desktop"
  if [[ $priv_ls_rc -ne 0 || "$priv_ls_out" == *"Permission denied"* ||
    "$priv_ls_out" != *"Note: cannot read session directory $ls_dir/priv_x."* ||
    "$priv_ls_out" != *"unsupported (Cannot read session entry)"* ]]; then
    ls_report+=" [unreadable handling: rc=$priv_ls_rc, out=$priv_ls_out]"
  fi
fi

# 6) Conflicting flag combinations exit 1 without side effects
for bad_ls_args in "--list-sessions --de i3" "--list-sessions --status" "--status --list-sessions" "--list-sessions --dry-run" "--list-sessions --json --de i3" "--list-sessions --json --dry-run" "--list-sessions --json --status"; do
  read -r -a bad_ls_argv <<<"$bad_ls_args"
  : >"$STUB_LOG"
  set +e
  bad_ls_out="$(HOME="$ls_dir/home" bash "$REPO_ROOT/install.sh" "${bad_ls_argv[@]}" 2>&1)"
  bad_ls_rc=$?
  set -e
  if [[ $bad_ls_rc -ne 1 || -s "$STUB_LOG" || "$bad_ls_out" != *"cannot be combined with any other option"* ]]; then
    ls_report+=" [bad combo '$bad_ls_args': rc=$bad_ls_rc, out=$bad_ls_out]"
  fi
done

if [[ -z "$ls_report" ]]; then
  pass "install.sh --list-sessions discovers X11/Wayland desktop entries safely and round-trips --init-template"
else
  fail "install.sh --list-sessions:$ls_report"
fi

# install.sh --list-sessions discovers user XDG directories and emits valid --json without sudo or side effects
if ! command -v python3 >/dev/null 2>&1; then
  skip "install.sh --list-sessions user XDG and --json tests (python3 unavailable)"
else
  ls_json_dir="$TMP_DIR/list_sessions_json"
  ls_json_home="$ls_json_dir/home_\"q\"\\türü"
  mkdir -p \
    "$ls_json_home/.config/lightxdm" \
    "$ls_json_dir/sys_x" "$ls_json_dir/sys_w" \
    "$ls_json_dir/user_x" "$ls_json_dir/user_w" \
    "$ls_json_dir/empty_x" "$ls_json_dir/empty_w" \
    "$ls_json_dir/missing_user_x" \
    "$ls_json_dir/bin" "$ls_json_dir/etc" \
    "$ls_json_dir/xdg_data/xsessions" "$ls_json_dir/xdg_data/wayland-sessions" \
    "$ls_json_home/.local/share/wayland-sessions"

  printf '#!/bin/bash\nexit 0\n' >"$ls_json_dir/bin/openbox"
  printf '#!/bin/bash\nexit 0\n' >"$ls_json_dir/bin/i3"
  printf '#!/bin/bash\nexit 0\n' >"$ls_json_dir/bin/my-way"
  printf '#!/bin/bash\nexit 0\n' >"$ls_json_dir/bin/my-xdg-sway"
  printf '#!/bin/bash\nexit 0\n' >"$ls_json_dir/bin/startx"
  cat >"$ls_json_dir/bin/systemctl" <<'EOF'
#!/bin/bash
case "$1" in is-enabled) echo "enabled"; exit 0 ;; esac
exit 0
EOF
  chmod +x "$ls_json_dir/bin/"{openbox,i3,my-way,my-xdg-sway,startx,systemctl}
  printf '#%%PAM-1.0\nauth include system-local-login\nsession include system-local-login\n' >"$ls_json_dir/etc/login"

  cat >"$ls_json_dir/sys_x/openbox.desktop" <<'EOF'
[Desktop Entry]
Name=Openbox
Exec=openbox --sm-disable
DesktopNames=OPENBOX
EOF
  cp "$ls_json_dir/sys_x/openbox.desktop" "$ls_json_dir/user_x/Özel.desktop"
  cat >"$ls_json_dir/user_x/I3.desktop" <<'EOF'
[Desktop Entry]
Name=i3 User
Exec=i3
DesktopNames=i3
EOF
  cat >"$ls_json_dir/user_x/bad-field.desktop" <<'EOF'
[Desktop Entry]
Name=Bad Field
Exec=openbox %F
EOF
  cat >"$ls_json_dir/user_x/hidden.desktop" <<'EOF'
[Desktop Entry]
Name=Hidden Entry
Exec=openbox
Hidden=true
EOF
  cat >"$ls_json_dir/user_x/nodisp.desktop" <<'EOF'
[Desktop Entry]
Name=NoDisplay Entry
Exec=openbox
NoDisplay=true
EOF
  cat >"$ls_json_dir/user_w/my-way.desktop" <<'EOF'
[Desktop Entry]
Name=My "Way" Session
Exec=my-way --flag
DesktopNames=MyWay;WL
EOF
  cat >"$ls_json_dir/user_w/missing-wl.desktop" <<'EOF'
[Desktop Entry]
Name=Missing Wayland
Exec=no-such-wl-cmd
EOF
  printf '#!/bin/bash\nexec my-way\n' >"$ls_json_home/.config/lightxdm/.wayland-session-my-way"
  chmod 755 "$ls_json_home/.config/lightxdm/.wayland-session-my-way"
  ln -s missing "$ls_json_home/.config/lightxdm/.wayland-session-i3-custom"

  cat >"$ls_json_dir/xdg_data/wayland-sessions/xdg-sway.desktop" <<'EOF'
[Desktop Entry]
Name=XDG Sway
Exec=my-xdg-sway
DesktopNames=sway
EOF
  cat >"$ls_json_home/.local/share/wayland-sessions/home-sway.desktop" <<'EOF'
[Desktop Entry]
Name=Home Local Sway
Exec=my-xdg-sway
DesktopNames=sway
EOF

  ls_json_ok=1
  ls_json_report=""

  if [[ "$help_ls_out" != *"--list-sessions [--json]"* || "$help_ls_out" != *"--list-sessions, --check-keyring, or --verify-session"* ]]; then
    ls_json_ok=0
    ls_json_report+=" [help missing --list-sessions --json]"
  fi
  # --verify-session's help names all six checks, the systemd user activation display included.
  if [[ "$help_ls_out" != *"systemd user activation display"* ]]; then
    ls_json_ok=0
    ls_json_report+=" [help missing the activation display check]"
  fi

  # Empty isolated --list-sessions --json
  : >"$STUB_LOG"
  set +e
  empty_ls_js_out="$(HOME="$ls_json_home" XSESSIONS_DIR="$ls_json_dir/missing_x" WAYLAND_SESSIONS_DIR="$ls_json_dir/empty_w" USER_XSESSIONS_DIR="" USER_WAYLAND_SESSIONS_DIR="" bash "$REPO_ROOT/install.sh" --list-sessions --json 2>"$ls_json_dir/empty.err")"
  empty_ls_js_rc=$?
  set -e
  if [[ $empty_ls_js_rc -ne 0 || -s "$ls_json_dir/empty.err" || -s "$STUB_LOG" ]] ||
    ! JSON_OUT="$empty_ls_js_out" python3 - "$ls_json_dir" <<'PY'
import json, os, sys
ls_dir = sys.argv[1]
d = json.loads(os.environ["JSON_OUT"])
assert d["mode"] == "list-sessions"
assert d["count"] == 0
assert d["ready_count"] == 0
assert d["sessions"] == []
assert d["warnings"] == []
assert d["directories"] == [
    {"session_type": "x11", "scope": "system", "path": os.path.join(ls_dir, "missing_x"), "exists": False, "readable": False},
    {"session_type": "wayland", "scope": "system", "path": os.path.join(ls_dir, "empty_w"), "exists": True, "readable": True},
]
PY
  then
    ls_json_ok=0
    ls_json_report+=" [empty json: rc=$empty_ls_js_rc err=$(cat "$ls_json_dir/empty.err") out=$empty_ls_js_out]"
  fi

  # Rich system + user XDG prose & JSON output under tr_TR.UTF-8 + tricky HOME
  : >"$STUB_LOG"
  set +e
  rich_ls_prose="$(HOME="$ls_json_home" PATH="$ls_json_dir/bin:$STUB_BIN:$PATH" XSESSIONS_DIR="$ls_json_dir/sys_x" WAYLAND_SESSIONS_DIR="$ls_json_dir/sys_w" USER_XSESSIONS_DIR="$ls_json_dir/user_x" USER_WAYLAND_SESSIONS_DIR="$ls_json_dir/user_w" env "${tr_locale_env[@]}" bash "$REPO_ROOT/install.sh" --list-sessions 2>"$ls_json_dir/prose.err")"
  rich_ls_prose_rc=$?
  rich_ls_js_out="$(HOME="$ls_json_home" PATH="$ls_json_dir/bin:$STUB_BIN:$PATH" XSESSIONS_DIR="$ls_json_dir/sys_x" WAYLAND_SESSIONS_DIR="$ls_json_dir/sys_w" USER_XSESSIONS_DIR="$ls_json_dir/user_x" USER_WAYLAND_SESSIONS_DIR="$ls_json_dir/user_w" env "${tr_locale_env[@]}" bash "$REPO_ROOT/install.sh" --list-sessions --json 2>"$ls_json_dir/rich.err")"
  rich_ls_js_rc=$?
  set -e
  if [[ $rich_ls_prose_rc -ne 0 || -s "$ls_json_dir/prose.err" ||
    "$rich_ls_prose" != *"— ready; built-in: --de i3; desktop: i3; scope: user; other template exists: $ls_json_home/.config/lightxdm/.wayland-session-i3-custom"$'\n'"  install: $CMD_INSTALL --de i3"$'\n'* ||
    "$rich_ls_prose" != *"; scope: user; template exists: $ls_json_home/.config/lightxdm/.wayland-session-my-way"* || "$rich_ls_prose" == *"Hidden Entry"* || "$rich_ls_prose" == *"NoDisplay Entry"* ]]; then
    ls_json_ok=0
    ls_json_report+=" [rich user prose: rc=$rich_ls_prose_rc err=$(cat "$ls_json_dir/prose.err") out=$rich_ls_prose]"
  fi
  if [[ $rich_ls_js_rc -ne 0 || -s "$ls_json_dir/rich.err" || -s "$STUB_LOG" ]] ||
    ! JSON_OUT="$rich_ls_js_out" python3 - "$ls_json_dir" "$ls_json_home" "$ls_json_dir/roundtrip.cmds" <<'PY'
import json, os, shlex, sys
ls_dir, ls_home, cmd_file = sys.argv[1], sys.argv[2], sys.argv[3]
d = json.loads(os.environ["JSON_OUT"])
assert d["mode"] == "list-sessions"
assert d["count"] == 6, d
assert d["ready_count"] == 4, d
assert len(d["warnings"]) == 1 and "possible session ID collision for my-way" in d["warnings"][0], d["warnings"]
by_file = {item["file"]: item for item in d["sessions"]}
assert len(by_file) == 6

ob = by_file[os.path.join(ls_dir, "sys_x/openbox.desktop")]
assert ob["session_type"] == "x11" and ob["scope"] == "system"
assert ob["valid"] is True and ob["ready"] is True and ob["status"] == "ready"
assert ob["exec"] == "openbox --sm-disable" and ob["desktop_names"] == "OPENBOX"
assert ob["builtin_id"] is None and ob["suggested_id"] == "openbox"
assert ob["template_exists"] is False
assert "--init-template --de openbox --from-session" in ob["suggested_init_command"]
assert "--install-session" in ob["suggested_install_command"]

i3u = by_file[os.path.join(ls_dir, "user_x/I3.desktop")]
assert i3u["session_type"] == "x11" and i3u["scope"] == "user"
assert i3u["ready"] is True and i3u["builtin_id"] == "i3" and i3u["suggested_id"] == "i3-custom"
assert i3u["other_template_path"] == os.path.join(ls_home, ".config/lightxdm/.wayland-session-i3-custom")
assert i3u["suggested_init_command"] is None and i3u["suggested_install_command"].endswith(" --de i3")

badf = by_file[os.path.join(ls_dir, "user_x/bad-field.desktop")]
assert badf["valid"] is False and badf["ready"] is False and badf["status"] == "unsupported"
assert badf["error"] and badf["suggested_init_command"] is None and badf["suggested_install_command"] is None

mw = by_file[os.path.join(ls_dir, "user_w/my-way.desktop")]
assert mw["session_type"] == "wayland" and mw["scope"] == "user"
assert mw["name"] == 'My "Way" Session' and mw["desktop_names"] == "MyWay:WL"
assert mw["template_path"] == os.path.join(ls_home, ".config/lightxdm/.wayland-session-my-way")
assert mw["template_exists"] is True
assert mw["suggested_init_command"] is None and "--wayland" in mw["suggested_install_command"]

mwl = by_file[os.path.join(ls_dir, "user_w/missing-wl.desktop")]
assert mwl["valid"] is True and mwl["ready"] is False and mwl["status"] == "unavailable"
assert mwl["missing_command"] == "no-such-wl-cmd"
assert mwl["suggested_init_command"] is None and mwl["suggested_install_command"] is None

with open(cmd_file + ".init", "w", encoding="utf-8") as f:
    for tok in shlex.split(ob["suggested_init_command"]):
        f.write(tok + "\n")
with open(cmd_file + ".inst", "w", encoding="utf-8") as f:
    for tok in shlex.split(mw["suggested_install_command"]) + ["--dry-run"]:
        f.write(tok + "\n")
ozel = by_file[os.path.join(ls_dir, "user_x/Özel.desktop")]
for action in ("install", "init"):
    with open(cmd_file + ".ozel." + action, "w", encoding="utf-8") as f:
        f.write(ozel[f"suggested_{action}_command"])
PY
  then
    ls_json_ok=0
    ls_json_report+=" [rich user json: rc=$rich_ls_js_rc err=$(cat "$ls_json_dir/rich.err") out=$rich_ls_js_out]"
  else
    mapfile -t rt_init_argv <"$ls_json_dir/roundtrip.cmds.init"
    mapfile -t rt_inst_argv <"$ls_json_dir/roundtrip.cmds.inst"
    rt_home="$ls_json_dir/rt_home"
    mkdir -p "$rt_home"
    set +e
    rt_init_out="$(env HOME="$rt_home" PATH="$ls_json_dir/bin:$STUB_BIN:$PATH" "${rt_init_argv[@]}" 2>&1)"
    rt_init_rc=$?
    rt_inst_out="$(env HOME="$ls_json_home" XDG_STATE_HOME="$ls_json_home/.local/state" PATH="$ls_json_dir/bin:$STUB_BIN:$PATH" LOGIN_FILE="$ls_json_dir/etc/login" PAM_KEYRING_STATE="$ls_json_dir/etc/pam-keyring" PAM_LOGIN_BASE_STATE="$ls_json_dir/etc/pam-login-base" GNOME_SESSION_TYPE_DEST="$ls_json_dir/etc/gnome-session-type.conf" DM_STATE_FILE="$ls_json_dir/etc/disabled-dm" AUTOLOGIN_DROPIN_DIR="$ls_json_dir/getty" "${rt_inst_argv[@]}" 2>&1)"
    rt_inst_rc=$?
    set -e
    if [[ $rt_init_rc -ne 0 || ! -x "$rt_home/.config/lightxdm/.xinitrc-openbox" ||
      $rt_inst_rc -ne 0 || "$rt_inst_out" != *"Session entry:"* || "$rt_inst_out" != *"template=reuse "* ]]; then
      ls_json_ok=0
      ls_json_report+=" [roundtrip failed: init_rc=$rt_init_rc init_out=[$rt_init_out] inst_rc=$rt_inst_rc inst_out=[$rt_inst_out]]"
    fi
    for rt_action in install init; do
      rt_cmd="$(<"$ls_json_dir/roundtrip.cmds.ozel.$rt_action")"
      rt_preview=""
      [[ "$rt_action" != install ]] || rt_preview=" --dry-run"
      if [[ "$rt_cmd" == "$CMD_INSTALL --"*Özel.desktop && "$rich_ls_prose"$'\n' == *"  $rt_action: $rt_cmd"$'\n'* ]] &&
        env HOME="$rt_home" PATH="$ls_json_dir/bin:$PATH" LOGIN_FILE="$ls_json_dir/etc/login" \
          bash -c "$rt_cmd$rt_preview" >/dev/null 2>&1 &&
        { ! command -v fish >/dev/null || HOME="$rt_home" fish --no-config -n -c "$rt_cmd$rt_preview"; }; then
        pass "--list-sessions $rt_action command for Özel.desktop in text and JSON works in Bash and parses in fish when installed"
      else
        fail "--list-sessions $rt_action command for Özel.desktop in text and JSON ($rt_cmd)"
      fi
    done
  fi

  # The budgie-desktop package's own Wayland entry is the built-in Budgie; an X11 entry of that name is not.
  mkdir -p "$ls_json_dir/budgie_x" "$ls_json_dir/budgie_w"
  printf '[Desktop Entry]\nName=Budgie\nExec=/usr/bin/startbudgielabwc\nDesktopNames=Budgie\n' |
    tee "$ls_json_dir/budgie_x/budgie-desktop.desktop" >"$ls_json_dir/budgie_w/budgie-desktop.desktop"
  budgie_ls_rc=0
  budgie_ls_js_out="$(HOME="$ls_json_home" PATH="$ls_json_dir/bin:$STUB_BIN:$PATH" XSESSIONS_DIR="$ls_json_dir/budgie_x" WAYLAND_SESSIONS_DIR="$ls_json_dir/budgie_w" bash "$REPO_ROOT/install.sh" --list-sessions --json 2>&1)" || budgie_ls_rc=$?
  if [[ $budgie_ls_rc -ne 0 ]] || ! JSON_OUT="$budgie_ls_js_out" python3 - <<'PY'
import json, os
d = json.loads(os.environ["JSON_OUT"])
got = {s["session_type"]: (s["ready"], s["builtin_id"], s["suggested_id"]) for s in d["sessions"]}
assert got == {"wayland": (True, "budgie", "budgie-desktop"), "x11": (True, None, "budgie-desktop")}, d
PY
  then
    ls_json_ok=0
    ls_json_report+=" [budgie-desktop entry: rc=$budgie_ls_rc out=$budgie_ls_js_out]"
  fi

  # Real un-isolated XDG_DATA_HOME and $HOME/.local/share discovery
  set +e
  xdg_ls_js_out="$(env -u SESSION_ROOT -u XSESSIONS_DIR -u WAYLAND_SESSIONS_DIR -u USER_XSESSIONS_DIR -u USER_WAYLAND_SESSIONS_DIR HOME="$ls_json_home" XDG_DATA_HOME="$ls_json_dir/xdg_data" PATH="$ls_json_dir/bin:$STUB_BIN:$PATH" bash "$REPO_ROOT/install.sh" --list-sessions --json 2>"$ls_json_dir/xdg.err")"
  xdg_ls_js_rc=$?
  default_xdg_js_out="$(env -u SESSION_ROOT -u XSESSIONS_DIR -u WAYLAND_SESSIONS_DIR -u USER_XSESSIONS_DIR -u USER_WAYLAND_SESSIONS_DIR -u XDG_DATA_HOME HOME="$ls_json_home" PATH="$ls_json_dir/bin:$STUB_BIN:$PATH" bash "$REPO_ROOT/install.sh" --list-sessions --json 2>"$ls_json_dir/default_xdg.err")"
  default_xdg_js_rc=$?
  set -e
  if [[ $xdg_ls_js_rc -ne 0 || -s "$ls_json_dir/xdg.err" ]] ||
    ! JSON_OUT="$xdg_ls_js_out" python3 - "$ls_json_dir" <<'PY'
import json, os, sys
ls_dir = sys.argv[1]
d = json.loads(os.environ["JSON_OUT"])
xdg_x = os.path.join(ls_dir, "xdg_data/xsessions")
xdg_w = os.path.join(ls_dir, "xdg_data/wayland-sessions")
dirs = {(x["scope"], x["path"]) for x in d["directories"]}
assert ("user", xdg_x) in dirs and ("user", xdg_w) in dirs, dirs
target = os.path.join(xdg_w, "xdg-sway.desktop")
matches = [s for s in d["sessions"] if s["file"] == target]
assert len(matches) == 1 and matches[0]["scope"] == "user" and matches[0]["ready"] is True, matches
PY
  then
    ls_json_ok=0
    ls_json_report+=" [xdg_data_home auto discovery: rc=$xdg_ls_js_rc err=$(cat "$ls_json_dir/xdg.err") out=$xdg_ls_js_out]"
  fi
  if [[ $default_xdg_js_rc -ne 0 || -s "$ls_json_dir/default_xdg.err" ]] ||
    ! JSON_OUT="$default_xdg_js_out" python3 - "$ls_json_home" <<'PY'
import json, os, sys
ls_home = sys.argv[1]
d = json.loads(os.environ["JSON_OUT"])
target = os.path.join(ls_home, ".local/share/wayland-sessions/home-sway.desktop")
matches = [s for s in d["sessions"] if s["file"] == target]
assert len(matches) == 1 and matches[0]["scope"] == "user" and matches[0]["ready"] is True, matches
PY
  then
    ls_json_ok=0
    ls_json_report+=" [home .local/share fallback: rc=$default_xdg_js_rc err=$(cat "$ls_json_dir/default_xdg.err") out=$default_xdg_js_out]"
  fi

  # Trailing slashes are stripped before dedup/formatting and relative XDG_DATA_HOME is ignored per XDG spec
  set +e
  slash_dedup_out="$(HOME="$ls_json_home" PATH="$ls_json_dir/bin:$STUB_BIN:$PATH" XSESSIONS_DIR="$ls_json_dir/sys_x///" WAYLAND_SESSIONS_DIR="$ls_json_dir/sys_w/" USER_XSESSIONS_DIR="$ls_json_dir/sys_x/" USER_WAYLAND_SESSIONS_DIR="$ls_json_dir/user_w///" bash "$REPO_ROOT/install.sh" --list-sessions --json 2>"$ls_json_dir/slash.err")"
  slash_dedup_rc=$?
  rel_xdg_out="$(env -u SESSION_ROOT -u XSESSIONS_DIR -u WAYLAND_SESSIONS_DIR -u USER_XSESSIONS_DIR -u USER_WAYLAND_SESSIONS_DIR HOME="$ls_json_home/" XDG_DATA_HOME="relative/xdg" PATH="$ls_json_dir/bin:$STUB_BIN:$PATH" bash "$REPO_ROOT/install.sh" --list-sessions --json 2>"$ls_json_dir/rel_xdg.err")"
  rel_xdg_rc=$?
  set -e
  if [[ $slash_dedup_rc -ne 0 || -s "$ls_json_dir/slash.err" ]] ||
    ! JSON_OUT="$slash_dedup_out" PYTHONDONTWRITEBYTECODE=1 python3 -B - "$ls_json_dir" <<'PY'
import json, os, sys
ls_dir = sys.argv[1]
d = json.loads(os.environ["JSON_OUT"])
expected = [
    ("x11", "system", os.path.join(ls_dir, "sys_x")),
    ("wayland", "system", os.path.join(ls_dir, "sys_w")),
    ("wayland", "user", os.path.join(ls_dir, "user_w")),
]
got = [(x["session_type"], x["scope"], x["path"]) for x in d["directories"]]
assert got == expected, got
assert all("//" not in s["file"] for s in d["sessions"]), d["sessions"]
assert len([s for s in d["sessions"] if s["file"].endswith("/openbox.desktop")]) == 1, d["sessions"]
PY
  then
    ls_json_ok=0
    ls_json_report+=" [slash dedup: rc=$slash_dedup_rc err=$(cat "$ls_json_dir/slash.err") out=$slash_dedup_out]"
  fi
  if [[ $rel_xdg_rc -ne 0 || -s "$ls_json_dir/rel_xdg.err" ]] ||
    ! JSON_OUT="$rel_xdg_out" PYTHONDONTWRITEBYTECODE=1 python3 -B - "$ls_json_home" <<'PY'
import json, os, sys
ls_home = sys.argv[1]
d = json.loads(os.environ["JSON_OUT"])
dirs = {(x["scope"], x["path"]) for x in d["directories"]}
assert ("user", os.path.join(ls_home, ".local/share/wayland-sessions")) in dirs, dirs
assert not any("relative/xdg" in x["path"] for x in d["directories"]), dirs
target = os.path.join(ls_home, ".local/share/wayland-sessions/home-sway.desktop")
assert any(s["file"] == target for s in d["sessions"]), d["sessions"]
PY
  then
    ls_json_ok=0
    ls_json_report+=" [relative xdg fallback: rc=$rel_xdg_rc err=$(cat "$ls_json_dir/rel_xdg.err") out=$rel_xdg_out]"
  fi

  # Unreadable user directory emits structured JSON warning with empty stderr
  if [[ $EUID -ne 0 ]]; then
    mkdir -p "$ls_json_dir/priv_user_x"
    chmod 000 "$ls_json_dir/priv_user_x"
    set +e
    priv_js_out="$(HOME="$ls_json_home" PATH="$ls_json_dir/bin:$STUB_BIN:$PATH" XSESSIONS_DIR="$ls_json_dir/empty_x" WAYLAND_SESSIONS_DIR="$ls_json_dir/empty_w" USER_XSESSIONS_DIR="$ls_json_dir/priv_user_x" USER_WAYLAND_SESSIONS_DIR="" bash "$REPO_ROOT/install.sh" --list-sessions --json 2>"$ls_json_dir/priv.err")"
    priv_js_rc=$?
    set -e
    chmod 755 "$ls_json_dir/priv_user_x"
    if [[ $priv_js_rc -ne 0 || -s "$ls_json_dir/priv.err" ]] ||
      ! JSON_OUT="$priv_js_out" python3 - "$ls_json_dir" <<'PY'
import json, os, sys
ls_dir = sys.argv[1]
d = json.loads(os.environ["JSON_OUT"])
px = os.path.join(ls_dir, "priv_user_x")
assert d["warnings"] == [f"cannot read session directory {px}."], d["warnings"]
assert any(x["path"] == px and x["scope"] == "user" and x["exists"] is True and x["readable"] is False for x in d["directories"]), d["directories"]
PY
    then
      ls_json_ok=0
      ls_json_report+=" [unreadable user json: rc=$priv_js_rc err=$(cat "$ls_json_dir/priv.err") out=$priv_js_out]"
    fi
  fi

  if [[ $ls_json_ok -eq 1 ]]; then
    pass "install.sh --list-sessions discovers user XDG directories and emits valid --json without sudo or side effects"
  else
    fail "install.sh --list-sessions user XDG/--json:$ls_json_report"
  fi
fi

# --- install.sh --shell-snippet ---
snippet_test_dir="$TMP_DIR/shell_snippet_test"
snippet_home="$snippet_test_dir/home"
snippet_bin="$snippet_test_dir/bin"
mkdir -p "$snippet_home" "$snippet_bin"
snippet_err="$snippet_test_dir/err"
# A parser regression that falls through to the install flow meets the STUB_BIN stubs, never the
# host's sudo, pacman or systemctl; this sudo and those stubs log to snippet_log.
snippet_log="$snippet_test_dir/stub.log"
cat >"$snippet_bin/sudo" <<'EOF'
#!/usr/bin/env bash
echo "sudo $*" >>"$STUB_LOG"
exit 1
EOF
chmod +x "$snippet_bin/sudo"
: >"$snippet_log"

snippet_mismatch=0
for sh_name in zsh fish; do
  awk -v fence="\`\`\`$sh_name" '$0 == fence { in_snippet = 1; next } in_snippet && $0 == "```" { exit } in_snippet { print }' \
    "$REPO_ROOT/docs/startx-autologin.md" >"$snippet_test_dir/doc_$sh_name"
  sh_out="$snippet_test_dir/cli_$sh_name"
  sh_rc=0
  HOME="$snippet_home" STUB_LOG="$snippet_log" PATH="$snippet_bin:$STUB_BIN:/usr/bin:/bin" bash "$REPO_ROOT/install.sh" --shell-snippet "$sh_name" >"$sh_out" 2>"$snippet_err" || sh_rc=$?
  if [[ $sh_rc -ne 0 ]] || [[ -s "$snippet_err" ]] || ! cmp -s "$sh_out" "$snippet_test_dir/doc_$sh_name"; then
    snippet_mismatch=1
    fail "install.sh --shell-snippet $sh_name mismatch (rc=$sh_rc, err=$(<"$snippet_err"))"
  fi
done
if [[ -n "$(ls -A "$snippet_home")" ]]; then
  fail "install.sh --shell-snippet wrote files to HOME"
elif [[ -s "$snippet_log" ]]; then
  fail "install.sh --shell-snippet zsh/fish ran stubs: $(<"$snippet_log")"
elif [[ $snippet_mismatch -eq 0 ]]; then
  pass "install.sh --shell-snippet zsh/fish matches docs/startx-autologin.md cleanly without sudo or side effects"
fi

snippet_bad_ok=1
: >"$snippet_log"
for bad_args in \
  "--shell-snippet" \
  "--shell-snippet bash" \
  "--shell-snippet --status" \
  "--shell-snippet zsh --dry-run" \
  "--status --shell-snippet zsh" \
  "--list-sessions --shell-snippet fish"; do
  # shellcheck disable=SC2086 # intentional word splitting over literal flag combinations
  if HOME="$snippet_home" STUB_LOG="$snippet_log" PATH="$snippet_bin:$STUB_BIN:/usr/bin:/bin" bash "$REPO_ROOT/install.sh" $bad_args >/dev/null 2>&1; then
    fail "install.sh $bad_args unexpectedly succeeded"
    snippet_bad_ok=0
  fi
  if [[ -s "$snippet_log" ]]; then
    fail "install.sh $bad_args ran stubs: $(<"$snippet_log")"
    : >"$snippet_log"
    snippet_bad_ok=0
  fi
done
if [[ $snippet_bad_ok -eq 1 ]]; then
  pass "install.sh --shell-snippet rejects missing, unsupported, and combined options"
fi

# --- install.sh --list-packages login-flag guard ---
lp_flag_dir="$TMP_DIR/list_packages_login_flags"
lp_flag_home="$lp_flag_dir/home"
lp_flag_bin="$lp_flag_dir/bin"
lp_flag_err="$lp_flag_dir/err"
lp_flag_log="$lp_flag_dir/stub.log"
mkdir -p "$lp_flag_home" "$lp_flag_bin"
cat >"$lp_flag_bin/sudo" <<'EOF'
#!/usr/bin/env bash
echo "sudo $*" >>"$STUB_LOG"
exit 1
EOF
chmod +x "$lp_flag_bin/sudo"

lp_flag_report=""
lp_flag_err_msg="--list-packages cannot be combined with --setup-shell, --setup-gpg, --autologin or --password-login."
for lp_flag_case in \
  "--list-packages --de i3 --no-keyring --autologin|$lp_flag_err_msg" \
  "--no-keyring --autologin --list-packages --de i3|$lp_flag_err_msg" \
  "--list-packages --de i3 --autologin|--autologin requires --no-keyring" \
  "--list-packages --de i3 --password-login|$lp_flag_err_msg" \
  "--list-packages --de i3 --no-keyring --password-login|$lp_flag_err_msg" \
  "--password-login --list-packages --de i3|$lp_flag_err_msg" \
  "--list-packages --de dwm --keyring gnome|--list-packages takes only --de <id>, --no-keyring, --no-packages, --no-polkit-rule and --non-interactive."; do
  IFS='|' read -r lp_flag_args_str lp_flag_expect_err <<<"$lp_flag_case"
  read -r -a lp_flag_argv <<<"$lp_flag_args_str"
  : >"$lp_flag_log"
  : >"$lp_flag_err"
  set +e
  lp_flag_out="$(
    HOME="$lp_flag_home" STUB_LOG="$lp_flag_log" PATH="$lp_flag_bin:$STUB_BIN:$PATH" \
      bash "$REPO_ROOT/install.sh" "${lp_flag_argv[@]}" 2>"$lp_flag_err"
  )"
  lp_flag_rc=$?
  set -e
  lp_flag_err_text="$(<"$lp_flag_err")"
  if [[ $lp_flag_rc -ne 1 || -n "$lp_flag_out" || -s "$lp_flag_log" ||
    -n "$(ls -A "$lp_flag_home")" ||
    "$lp_flag_err_text" != *"$lp_flag_expect_err"* ||
    "$lp_flag_err_text" != *". See $CMD_INSTALL --help" || "$lp_flag_err_text" == *$'\n'* ]]; then
    lp_flag_report+=" [reject($lp_flag_args_str): rc=$lp_flag_rc, out=$lp_flag_out, err=$lp_flag_err_text, log=$(<"$lp_flag_log")]"
  fi
done

for lp_flag_plain_case in \
  "--list-packages --de i3|i3" \
  "--list-packages --de i3 --no-keyring|i3 --no-keyring" \
  "--list-packages --de i3 --no-packages|i3" \
  "--list-packages --de i3 --non-interactive|i3"; do
  IFS='|' read -r lp_flag_args_str lp_flag_fn_args_str <<<"$lp_flag_plain_case"
  read -r -a lp_flag_argv <<<"$lp_flag_args_str"
  read -r -a lp_flag_fn_argv <<<"$lp_flag_fn_args_str"
  lp_flag_expected="$(list_packages "${lp_flag_fn_argv[@]}")"
  : >"$lp_flag_log"
  : >"$lp_flag_err"
  set +e
  lp_flag_out="$(
    HOME="$lp_flag_home" STUB_LOG="$lp_flag_log" PATH="$lp_flag_bin:$STUB_BIN:$PATH" \
      bash "$REPO_ROOT/install.sh" "${lp_flag_argv[@]}" 2>"$lp_flag_err"
  )"
  lp_flag_rc=$?
  set -e
  if [[ $lp_flag_rc -ne 0 || -s "$lp_flag_err" || -s "$lp_flag_log" ||
    -n "$(ls -A "$lp_flag_home")" || -z "$lp_flag_expected" ||
    "$lp_flag_out" != "$lp_flag_expected" ]]; then
    lp_flag_report+=" [plain($lp_flag_args_str): rc=$lp_flag_rc, out=$lp_flag_out, err=$(<"$lp_flag_err"), log=$(<"$lp_flag_log")]"
  fi
done

# --no-polkit-rule is an accepted no-op: same package list, only its notice on stderr.
lp_flag_expected="$(list_packages i3)"
: >"$lp_flag_log"
: >"$lp_flag_err"
set +e
lp_flag_out="$(
  HOME="$lp_flag_home" STUB_LOG="$lp_flag_log" PATH="$lp_flag_bin:$STUB_BIN:$PATH" \
    bash "$REPO_ROOT/install.sh" --list-packages --de i3 --no-polkit-rule 2>"$lp_flag_err"
)"
lp_flag_rc=$?
set -e
lp_flag_err_text="$(<"$lp_flag_err")"
if [[ $lp_flag_rc -ne 0 || "$lp_flag_out" != "$lp_flag_expected" || -z "$lp_flag_expected" || -s "$lp_flag_log" ||
  "$lp_flag_err_text" != "=> --no-polkit-rule is no longer needed: lightXDM does not install a Polkit rule." ]]; then
  lp_flag_report+=" [no-polkit-rule: rc=$lp_flag_rc, out=$lp_flag_out, err=$lp_flag_err_text, log=$(<"$lp_flag_log")]"
fi

if [[ -z "$lp_flag_report" ]]; then
  pass "install.sh --list-packages rejects --autologin and --password-login in one line on stderr and leaves plain calls unchanged"
else
  fail "install.sh --list-packages login-flag guard:$lp_flag_report"
fi

# --- Exclusive install modes refuse every other option from parse_install_args ---
excl_dir="$TMP_DIR/exclusive_mode_options"
excl_bin="$excl_dir/bin"
excl_err="$excl_dir/err"
excl_sudo_log="$excl_dir/sudo.log"
excl_cmd_log="$excl_dir/cmd.log"
rm -rf "$excl_dir"
mkdir -p "$excl_bin"
cat >"$excl_bin/sudo" <<'EOF'
#!/usr/bin/env bash
printf 'sudo %s\n' "$*" >>"$EXCL_SUDO_LOG"
exit 99
EOF
cat >"$excl_bin/pacman" <<'EOF'
#!/usr/bin/env bash
printf 'pacman %s\n' "$*" >>"$EXCL_CMD_LOG"
exit 99
EOF
cat >"$excl_bin/systemctl" <<'EOF'
#!/usr/bin/env bash
printf 'systemctl %s\n' "$*" >>"$EXCL_CMD_LOG"
exit 99
EOF
chmod +x "$excl_bin/sudo" "$excl_bin/pacman" "$excl_bin/systemctl"

# Derive the option list and placeholder values from parse_install_args so new options join automatically.
excl_opts=()
while IFS= read -r excl_spec; do
  [[ -n "$excl_spec" ]] || continue
  excl_name="${excl_spec%% *}"
  case "$excl_name" in
    -h | --help | --set-owner) continue ;;
  esac
  excl_opts+=("$excl_spec")
done < <(install_option_specs)

for excl_mode in --status --list-sessions --preflight --doctor; do
  excl_mode_home="$excl_dir/home-${excl_mode#--}"
  mkdir -p "$excl_mode_home"
  excl_report=""
  excl_checked=0
  excl_saw_self=0
  if [[ ${#excl_opts[@]} -lt 25 ]]; then
    excl_report+=" [extracted only ${#excl_opts[@]} options from parse_install_args (expected >= 25)]"
  fi
  case "$excl_mode" in
    --status) excl_mode_msg="--status cannot be combined with any other option." ;;
    --list-sessions) excl_mode_msg="--list-sessions cannot be combined with any other option (except --json)." ;;
    --preflight) excl_mode_msg="--preflight cannot be combined with any other option (except --json)." ;;
    --doctor) excl_mode_msg="--doctor cannot be combined with any other option (except --json)." ;;
  esac
  for excl_spec in "${excl_opts[@]}"; do
    excl_opt="${excl_spec%% *}"
    excl_val=""
    if [[ "$excl_spec" == *" "* ]]; then
      excl_val="${excl_spec#* }"
    fi
    if [[ "$excl_opt" == "--de" ]]; then
      excl_val="i3"
    fi
    if [[ "$excl_opt" == "$excl_mode" ]]; then
      excl_saw_self=1
      continue
    fi
    # All four exclusive modes allow --json.
    if [[ "$excl_opt" == "--json" ]]; then
      continue
    fi
    excl_argv=("$excl_mode" "$excl_opt")
    if [[ -n "$excl_val" ]]; then
      excl_argv+=("$excl_val")
    fi
    excl_checked=$((excl_checked + 1))

    # Earlier-dispatched exclusive modes in install_main report their own refusal first;
    # --gpg-ssh and --gpg-replace-pinentry also hit upfront --setup-gpg prerequisite checks before all four modes.
    excl_alt_msg=""
    case "$excl_mode:$excl_opt" in
      *:--gpg-ssh)
        excl_alt_msg="--gpg-ssh requires --setup-gpg <gnome|kwallet|auto>."
        ;;
      *:--gpg-replace-pinentry)
        excl_alt_msg="--gpg-replace-pinentry requires --setup-gpg <gnome|kwallet|auto>."
        ;;
      --list-sessions:--status | --preflight:--status | --doctor:--status)
        excl_alt_msg="--status cannot be combined with any other option."
        ;;
      --preflight:--list-sessions | --doctor:--list-sessions)
        excl_alt_msg="--list-sessions cannot be combined with any other option (except --json)."
        ;;
      --preflight:--shell-snippet | --doctor:--shell-snippet)
        excl_alt_msg="--shell-snippet cannot be combined with any other option."
        ;;
      --doctor:--preflight)
        excl_alt_msg="--preflight cannot be combined with any other option (except --json)."
        ;;
    esac

    : >"$excl_sudo_log"
    : >"$excl_cmd_log"
    : >"$excl_err"
    set +e
    excl_out="$(
      HOME="$excl_mode_home" USER=testuser PATH="$excl_bin:$STUB_BIN:$PATH" \
        EXCL_SUDO_LOG="$excl_sudo_log" EXCL_CMD_LOG="$excl_cmd_log" \
        bash "$REPO_ROOT/install.sh" "${excl_argv[@]}" 2>"$excl_err"
    )"
    excl_rc=$?
    set -e
    excl_err_text="$(<"$excl_err")"
    excl_msg_ok=0
    if [[ "$excl_err_text" == *"$excl_mode_msg"* ]] ||
      [[ -n "$excl_alt_msg" && "$excl_err_text" == *"$excl_alt_msg"* ]]; then
      excl_msg_ok=1
    fi
    if [[ $excl_rc -ne 1 || -n "$excl_out" || $excl_msg_ok -ne 1 ||
      "$excl_err_text" != *". See $CMD_INSTALL --help" || "$excl_err_text" == *$'\n'* || -s "$excl_sudo_log" || -s "$excl_cmd_log" ]]; then
      excl_report+=" [${excl_argv[*]}: rc=$excl_rc, out=$excl_out, err=$excl_err_text, sudo=$(<"$excl_sudo_log"), cmd=$(<"$excl_cmd_log")]"
    fi
  done
  if [[ $excl_saw_self -ne 1 ]]; then
    excl_report+=" [$excl_mode missing from extracted options]"
  fi
  if [[ -n "$(ls -A "$excl_mode_home")" ]]; then
    excl_report+=" [home modified: $(ls -A "$excl_mode_home")]"
  fi
  if [[ $excl_checked -lt 25 ]]; then
    excl_report+=" [checked only $excl_checked pairs (expected >= 25)]"
  fi
  if [[ -z "$excl_report" ]]; then
    pass "install.sh $excl_mode refuses all $excl_checked other parse_install_args options without sudo"
  else
    fail "install.sh $excl_mode exclusive-option refusal:$excl_report"
  fi
done

# docs/cli-reference.md covers every option in install.sh --help's Options section.
cli_ref_doc="$REPO_ROOT/docs/cli-reference.md"
cli_ref_report=""
set +e
cli_ref_help_out="$(bash "$REPO_ROOT/install.sh" --help 2>&1)"
cli_ref_help_rc=$?
set -e

cli_ref_help_opts=()
declare -A cli_ref_help_seen=()
cli_ref_in_options=0
cli_ref_re_opt='^  (--[[:alnum:]][[:alnum:]-]*)([[:space:]]|$)'
if [[ $cli_ref_help_rc -ne 0 ]]; then
  cli_ref_report+=" [install.sh --help rc=$cli_ref_help_rc]"
else
  while IFS= read -r cli_ref_line || [[ -n "$cli_ref_line" ]]; do
    if [[ "$cli_ref_line" =~ ^Options:[[:space:]]*$ ]]; then
      cli_ref_in_options=1
      continue
    fi
    if [[ $cli_ref_in_options -eq 1 ]]; then
      if [[ -z "$cli_ref_line" || "$cli_ref_line" != [[:space:]]* ]]; then
        cli_ref_in_options=0
        continue
      fi
      if [[ "$cli_ref_line" =~ $cli_ref_re_opt ]]; then
        cli_ref_opt="${BASH_REMATCH[1]}"
        if [[ -z "${cli_ref_help_seen["$cli_ref_opt"]+x}" ]]; then
          cli_ref_help_opts+=("$cli_ref_opt")
          cli_ref_help_seen["$cli_ref_opt"]=1
        fi
      fi
    fi
  done <<<"$cli_ref_help_out"
fi

if (( ${#cli_ref_help_opts[@]} < 25 )); then
  cli_ref_report+=" [found only ${#cli_ref_help_opts[@]} options in install.sh --help Options section; expected >= 25]"
fi

declare -A cli_ref_doc_opts=()
cli_ref_bt='`'
cli_ref_re_bullet="^-[[:space:]]+${cli_ref_bt}([^${cli_ref_bt}]+)${cli_ref_bt}"
if [[ ! -r "$cli_ref_doc" ]]; then
  cli_ref_report+=" [missing or unreadable $cli_ref_doc]"
else
  while IFS= read -r cli_ref_line || [[ -n "$cli_ref_line" ]]; do
    if [[ "$cli_ref_line" =~ $cli_ref_re_bullet ]]; then
      cli_ref_span="${BASH_REMATCH[1]}"
      cli_ref_tokens=()
      IFS=$' \t' read -r -a cli_ref_tokens <<<"$cli_ref_span" || true
      if (( ${#cli_ref_tokens[@]} > 0 )); then
        for cli_ref_tok in "${cli_ref_tokens[@]}"; do
          if [[ "$cli_ref_tok" =~ ^--[[:alnum:]][[:alnum:]-]*$ ]]; then
            cli_ref_doc_opts["$cli_ref_tok"]=1
          fi
        done
      fi
    fi
  done <"$cli_ref_doc"
fi

cli_ref_missing=()
if (( ${#cli_ref_help_opts[@]} > 0 )); then
  for cli_ref_opt in "${cli_ref_help_opts[@]}"; do
    if [[ -z "${cli_ref_doc_opts["$cli_ref_opt"]+x}" ]]; then
      cli_ref_missing+=("$cli_ref_opt")
    fi
  done
fi
if (( ${#cli_ref_missing[@]} > 0 )); then
  cli_ref_report+=" [missing from docs/cli-reference.md: ${cli_ref_missing[*]}]"
fi

if [[ -z "$cli_ref_report" ]]; then
  pass "docs/cli-reference.md has a bullet for all ${#cli_ref_help_opts[@]} install.sh --help options"
else
  fail "docs/cli-reference.md option coverage:$cli_ref_report"
fi

# The options table of docs/installation.md leads to every option, each named inside a code span.
# shellcheck disable=SC2016  # the backticks are Markdown code-span delimiters
inst_guide_opts="$(grep -o '`[^`]*`' "$REPO_ROOT/docs/installation.md" | grep -oE -- '--[[:alnum:]][[:alnum:]-]*')" || true
inst_guide_missing=()
for cli_ref_opt in "${cli_ref_help_opts[@]}" --help; do
  grep -Fxq -- "$cli_ref_opt" <<<"$inst_guide_opts" || inst_guide_missing+=("$cli_ref_opt")
done
if [[ ${#cli_ref_help_opts[@]} -gt 0 && ${#inst_guide_missing[@]} -eq 0 ]]; then
  pass "docs/installation.md names --help and all ${#cli_ref_help_opts[@]} options listed by install.sh --help"
else
  fail "docs/installation.md option coverage (options=${#cli_ref_help_opts[@]}, missing: ${inst_guide_missing[*]})"
fi

inst_aur="$(sed -n '/^## Install from the AUR/,/^## Machine login ownership/p' "$REPO_ROOT/docs/installation.md")"
inst_clone="$(sed -n '/^## Quick Install/,/^### Options/p' "$REPO_ROOT/docs/installation.md")"
if [[ "$inst_aur" == *"zsh or fish, remove conflicting start commands first. The installer adds the start block"* &&
  "$inst_clone" == *"zsh or fish, remove conflicting start commands first. The installer adds the start block"*"After the next login"* &&
  "$inst_aur$inst_clone" != *"--setup-shell auto"* ]]; then
  pass "both quick installs say that zsh or fish needs no second command"
else
  fail "quick installs must say that the installer sets up zsh or fish, without a second command"
fi

# After the restart a terminal opens in the home folder, where "bash install.sh" finds nothing.
inst_readme="$(sed -n '/^## Quick start$/,/^## Install$/p' "$REPO_ROOT/README.md")"
if [[ "$inst_clone" == *"After the next login"*$'\n'"cd ~/lightXDM "*$'\n'"bash install.sh --verify-session"* &&
  "$inst_readme" == *"--verify-session\` in the folder of your Git clone"*"--doctor\` in that folder"* ]]; then
  pass "both quick starts name the folder of the clone beside the checks after the restart"
else
  fail "quick starts need the folder of the clone beside the checks after the restart"
fi

# The usage line of --help names every long option, except the deprecated --no-polkit-rule.
usage_report=""
set +e
usage_out="$(bash "$REPO_ROOT/install.sh" --help 2>&1)"
usage_rc=$?
set -e
[[ $usage_rc -eq 0 ]] || usage_report+=" [--help rc=$usage_rc]"
usage_words="$(sed -n '/^Usage: /p' <<<"$usage_out" | LC_ALL=C tr -cs 'A-Za-z0-9-' '\n')"
mapfile -t usage_opts < <(install_option_specs | sed -nE '/^--no-polkit-rule$/d; s/^(--[^ ]+).*/\1/p')
if (( ${#usage_opts[@]} < 30 )); then
  usage_report+=" [extracted only ${#usage_opts[@]} options from parse_install_args]"
fi
for usage_opt in "${usage_opts[@]}"; do
  grep -Fxq -- "$usage_opt" <<<"$usage_words" || usage_report+=" [missing $usage_opt]"
done
if [[ -z "$usage_report" ]]; then
  pass "install.sh usage text names all ${#usage_opts[@]} long options"
else
  fail "install.sh usage text option coverage:$usage_report"
fi

# docs/installation.md's launcher table matches --help for lightxdm-update, lightxdm-uninstall, and lightxdm-autologin.
inst_tbl_doc="$REPO_ROOT/docs/installation.md"
inst_tbl_report=""
inst_tbl_bt='`'
inst_tbl_pipe_esc='\|'
inst_tbl_sep="${inst_tbl_bt} | "
if [[ ! -r "$inst_tbl_doc" ]]; then
  inst_tbl_report+=" [missing or unreadable $inst_tbl_doc]"
else
  for inst_tbl_launcher in lightxdm-update lightxdm-uninstall lightxdm-autologin; do
    set +e
    inst_tbl_help_out="$(
      cd / && HOME="$TMP_DIR/home" LIGHTXDM_DIR="$REPO_ROOT" \
        "$REPO_ROOT/bin/$inst_tbl_launcher" --help </dev/null 2>&1
    )"
    inst_tbl_help_rc=$?
    set -e
    if [[ $inst_tbl_help_rc -ne 0 ]]; then
      inst_tbl_report+=" [$inst_tbl_launcher --help rc=$inst_tbl_help_rc]"
      continue
    fi

    inst_tbl_help_opts="$(
      printf '%s\n' "$inst_tbl_help_out" |
        LC_ALL=C awk '
          match($0, /^  --[a-z][a-z-]*/) {
            opt = substr($0, 3, RLENGTH - 2)
            if (opt != "--help") print opt
          }
        ' |
        LC_ALL=C sort -u
    )"
    if [[ -z "$inst_tbl_help_opts" ]]; then
      inst_tbl_report+=" [$inst_tbl_launcher: no options parsed from --help]"
    fi

    inst_tbl_row_re="^\\| ${inst_tbl_bt}(sudo )?${inst_tbl_launcher}[ ${inst_tbl_bt}]"
    inst_tbl_rows=()
    while IFS= read -r inst_tbl_row || [[ -n "$inst_tbl_row" ]]; do
      inst_tbl_rows+=("$inst_tbl_row")
    done < <(LC_ALL=C grep -E -- "$inst_tbl_row_re" "$inst_tbl_doc" || true)

    if (( ${#inst_tbl_rows[@]} != 1 )); then
      inst_tbl_report+=" [$inst_tbl_launcher: expected 1 table row in docs/installation.md, found ${#inst_tbl_rows[@]}]"
      continue
    fi

    inst_tbl_row="${inst_tbl_rows[0]}"
    if [[ "$inst_tbl_row" != *"$inst_tbl_sep"* ]]; then
      inst_tbl_report+=" [$inst_tbl_launcher: malformed table row in docs/installation.md]"
      continue
    fi
    inst_tbl_cell="${inst_tbl_row#\| }"
    inst_tbl_cell="${inst_tbl_cell%%"${inst_tbl_sep}"*}"

    inst_tbl_doc_opts="$(
      printf '%s\n' "$inst_tbl_cell" |
        LC_ALL=C awk '{
          s = $0
          while (match(s, /--[a-z][a-z-]*/)) {
            print substr(s, RSTART, RLENGTH)
            s = substr(s, RSTART + RLENGTH)
          }
        }' |
        LC_ALL=C sort -u
    )"

    if [[ "$inst_tbl_help_opts" != "$inst_tbl_doc_opts" ]]; then
      inst_tbl_report+=" [$inst_tbl_launcher options mismatch: help=(${inst_tbl_help_opts//$'\n'/ }) doc=(${inst_tbl_doc_opts//$'\n'/ })]"
    fi

    if [[ "$inst_tbl_launcher" == "lightxdm-update" ]]; then
      inst_tbl_usage_lines=()
      while IFS= read -r inst_tbl_usage_line || [[ -n "$inst_tbl_usage_line" ]]; do
        inst_tbl_usage_lines+=("$inst_tbl_usage_line")
      done < <(printf '%s\n' "$inst_tbl_help_out" | LC_ALL=C grep -E '^Usage: ' || true)

      if (( ${#inst_tbl_usage_lines[@]} != 1 )); then
        inst_tbl_report+=" [lightxdm-update: expected 1 Usage: line in --help, found ${#inst_tbl_usage_lines[@]}]"
      else
        inst_tbl_expected_usage="${inst_tbl_usage_lines[0]#Usage: }"
        inst_tbl_expected_usage="${inst_tbl_expected_usage/" [-h|--help]"/}"
        inst_tbl_doc_usage="${inst_tbl_cell//"${inst_tbl_bt}"/}"
        inst_tbl_doc_usage="${inst_tbl_doc_usage//"${inst_tbl_pipe_esc}"/|}"
        if [[ "$inst_tbl_doc_usage" != "$inst_tbl_expected_usage" ]]; then
          inst_tbl_report+=" [lightxdm-update usage mismatch: help=($inst_tbl_expected_usage) doc=($inst_tbl_doc_usage)]"
        fi
      fi
    fi
  done
fi

if [[ -z "$inst_tbl_report" ]]; then
  pass "docs/installation.md launcher table matches --help for lightxdm-update, lightxdm-uninstall, and lightxdm-autologin"
else
  fail "docs/installation.md launcher table:$inst_tbl_report"
fi

# --- install.sh --session-journal <on|off>: standalone, combined, safety, validation, and root checks ---
session_journal_cli_case() (
  local root="$TMP_DIR/session_journal_cli"
  local home="$root/home"
  local state="$root/state"
  local etc="$root/etc"
  local bin="$root/bin"
  local sess="$root/sess"
  local sudo_log="$root/sudo.log"
  local journal_file="$home/.config/lightxdm/session-journal"
  local delay_file="$home/.config/lightxdm/autostart-delay"
  local out="" rc=0 mode="" size="" bad_val="" tmp_left=""

  rm -rf -- "$root"
  mkdir -p "$bin" "$sess/usr/share/wayland-sessions" "$sess/usr/bin"

  cat >"$bin/id" <<'EOF'
#!/usr/bin/env bash
case "${1:-}" in
  -un) printf 'testuser\n' ;;
  -nG) printf 'testuser wheel\n' ;;
  *) printf '%s\n' "${SJ_UID:-1000}" ;;
esac
EOF
  cat >"$bin/getent" <<'EOF'
#!/usr/bin/env bash
if [[ "${1:-}" == passwd ]]; then
  printf '%s:x:%s:%s::%s:/bin/bash\n' "${2:-testuser}" "${SJ_UID:-1000}" "${SJ_UID:-1000}" "${HOME:-/tmp}"
  exit 0
fi
exit 2
EOF
  cat >"$bin/sudo" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"${SJ_SUDO_LOG:?}"
while [[ $# -gt 0 ]]; do
  case "$1" in
    -v | -k | -K | -n | -S) shift ;;
    -p) shift 2 ;;
    --) shift; break ;;
    -*) shift ;;
    *) break ;;
  esac
done
[[ $# -eq 0 ]] && exit 0
"$@"
EOF
  cat >"$bin/systemctl" <<'EOF'
#!/usr/bin/env bash
case "${1:-}" in
  is-enabled)
    if [[ "${2:-}" == "getty@tty1.service" ]]; then
      printf 'enabled\n'
      exit 0
    fi
    printf 'disabled\n'
    exit 1
    ;;
  list-unit-files)
    printf 'getty@tty1.service enabled\n'
    ;;
  is-active) exit 1 ;;
  *) exit 0 ;;
esac
EOF
  printf '#!/usr/bin/env bash\nexit 1\n' >"$bin/pacman"
  printf '#!/usr/bin/env bash\nexit 0\n' >"$bin/startx"
  printf '#!/usr/bin/env bash\nexit 0\n' >"$bin/i3"
  printf '#!/usr/bin/env bash\nexit 0\n' >"$sess/usr/bin/fake-sway"
  chmod +x "$bin/"{id,getent,sudo,systemctl,pacman,startx,i3} "$sess/usr/bin/fake-sway"
  cp "$STUB_BIN/"{X,homectl,stat,setpriv} "$bin/"

  cat >"$sess/usr/share/wayland-sessions/sway.desktop" <<'EOF'
[Desktop Entry]
Name=Sway
Exec=/usr/bin/fake-sway
TryExec=/usr/bin/fake-sway
DesktopNames=sway
EOF

  local caller_uid="$((EUID == 0 ? 1000 : EUID))"
  reset_sj_fixture() {
    rm -rf -- "$home" "$state" "$etc"
    mkdir -p "$home" "$state" "$etc/pam.d" "$etc/lightxdm" "$etc/systemd/system" "$etc/getty@tty1.service.d"
    chmod 755 "$etc/lightxdm"
    printf '#%%PAM-1.0\nauth       include      system-local-login\nsession    include      system-local-login\n' >"$etc/pam.d/login"
    printf '%s\n' "$caller_uid" >"$etc/lightxdm/owner-uid"
    chmod 644 "$etc/lightxdm/owner-uid"
    : >"$sudo_log"
  }

  run_sj() {
    env -u SUDO_USER -u SUDO_UID -u DISPLAY -u WAYLAND_DISPLAY -u XDG_CONFIG_HOME -u ZDOTDIR -u GNUPGHOME -u XDG_RUNTIME_DIR \
      HOME="$home" \
      USER="testuser" \
      SJ_UID="$caller_uid" \
      SJ_SUDO_LOG="$sudo_log" \
      XDG_STATE_HOME="$state" \
      SESSION_ROOT="$sess" \
      MACHINE_OWNER_FILE="$etc/lightxdm/owner-uid" \
      LOGIN_FILE="$etc/pam.d/login" \
      GNOME_SESSION_TYPE_DEST="$etc/lightxdm/gnome-session-type.conf" \
      PAM_KEYRING_STATE="$etc/lightxdm/pam-keyring" \
      PAM_LOGIN_BASE_STATE="$etc/lightxdm/pam-login-base" \
      DM_STATE_FILE="$etc/lightxdm/disabled-display-managers" \
      DISPLAY_MANAGER_LINK="$etc/systemd/system/display-manager.service" \
      AUTOLOGIN_DROPIN_DIR="$etc/getty@tty1.service.d" \
      PATH="$bin:/usr/bin:/bin" \
      bash "$REPO_ROOT/install.sh" "$@"
  }

  # 1. Standalone --dry-run (no file or directory created, no sudo).
  reset_sj_fixture
  rc=0
  out="$(run_sj --session-journal on --dry-run 2>&1)" || rc=$?
  if [[ $rc -ne 0 || -s "$sudo_log" || -e "$home/.config" || "$out" != *"Session journal: would create $journal_file"* ]]; then
    echo "dry-run on failed: rc=$rc sudo=$(<"$sudo_log") out=[$out]"
    return 1
  fi
  rc=0
  out="$(run_sj --session-journal off --dry-run 2>&1)" || rc=$?
  if [[ $rc -ne 0 || -s "$sudo_log" || -e "$home/.config" || "$out" != *"nothing to remove"* ]]; then
    echo "dry-run off absent failed: rc=$rc out=[$out]"
    return 1
  fi

  # 2. Standalone on: creates empty 0644 regular file atomically with no temp files or sudo;
  #    overwrites an existing read-only regular file atomically with empty 0644 file.
  reset_sj_fixture
  rc=0
  out="$(run_sj --session-journal on 2>&1)" || rc=$?
  mode="$(stat -c '%a' -- "$journal_file" 2>/dev/null || true)"
  size="$(stat -c '%s' -- "$journal_file" 2>/dev/null || true)"
  tmp_left="$(find "$home/.config/lightxdm" -maxdepth 1 -name '.session-journal.*' 2>/dev/null || true)"
  if [[ $rc -ne 0 || -s "$sudo_log" || ! -f "$journal_file" || -L "$journal_file" ||
    "$mode" != "644" || "$size" != "0" || -n "$tmp_left" ]]; then
    echo "on live failed: rc=$rc mode=$mode size=$size tmp=[$tmp_left] out=[$out]"
    return 1
  fi

  printf 'stale-bytes\n' >"$journal_file"
  chmod 444 -- "$journal_file"
  rc=0
  out="$(run_sj --session-journal on 2>&1)" || rc=$?
  mode="$(stat -c '%a' -- "$journal_file" 2>/dev/null || true)"
  size="$(stat -c '%s' -- "$journal_file" 2>/dev/null || true)"
  if [[ $rc -ne 0 || -s "$sudo_log" || "$mode" != "644" || "$size" != "0" ]]; then
    echo "overwrite read-only failed: rc=$rc mode=$mode size=$size out=[$out]"
    return 1
  fi

  # 3. Standalone off: dry-run preserves file, live removes regular file, rerun is no-op,
  #    removes symlink (valid and dangling) without touching target, refuses directory/FIFO.
  rc=0
  out="$(run_sj --session-journal off --dry-run 2>&1)" || rc=$?
  if [[ $rc -ne 0 || ! -f "$journal_file" || "$out" != *"Session journal: would remove $journal_file"* ]]; then
    echo "off dry-run failed: rc=$rc out=[$out]"
    return 1
  fi
  rc=0
  out="$(run_sj --session-journal off 2>&1)" || rc=$?
  if [[ $rc -ne 0 || -s "$sudo_log" || -e "$journal_file" || -L "$journal_file" ]]; then
    echo "off live regular failed: rc=$rc out=[$out]"
    return 1
  fi
  rc=0
  out="$(run_sj --session-journal off 2>&1)" || rc=$?
  if [[ $rc -ne 0 || -s "$sudo_log" || "$out" != *"already off"* ]]; then
    echo "off live absent failed: rc=$rc out=[$out]"
    return 1
  fi

  printf 'keep-me\n' >"$root/outside_target"
  ln -s "$root/outside_target" "$journal_file"
  rc=0
  out="$(run_sj --session-journal off 2>&1)" || rc=$?
  if [[ $rc -ne 0 || -L "$journal_file" || -e "$journal_file" || "$(cat -- "$root/outside_target")" != "keep-me" ]]; then
    echo "off symlink failed: rc=$rc out=[$out]"
    return 1
  fi
  ln -s "$root/no-such-target" "$journal_file"
  rc=0
  out="$(run_sj --session-journal off 2>&1)" || rc=$?
  if [[ $rc -ne 0 || -L "$journal_file" || -e "$journal_file" ]]; then
    echo "off dangling symlink failed: rc=$rc out=[$out]"
    return 1
  fi

  mkdir -p "$journal_file"
  rc=0
  out="$(run_sj --session-journal off 2>&1)" || rc=$?
  if [[ $rc -ne 1 || ! -d "$journal_file" || "$out" != *"Refusing non-regular session journal file"* ]]; then
    echo "off dir refusal failed: rc=$rc out=[$out]"
    return 1
  fi
  rmdir "$journal_file"
  mkfifo "$journal_file"
  rc=0
  out="$(run_sj --session-journal off 2>&1)" || rc=$?
  if [[ $rc -ne 1 || ! -p "$journal_file" || "$out" != *"Refusing non-regular session journal file"* ]]; then
    echo "off fifo refusal failed: rc=$rc out=[$out]"
    return 1
  fi
  rm -f -- "$journal_file"

  # 4. Symlinked/non-directory ~/.config and ~/.config/lightxdm, symlinked/dir target on write, and read-only parent refused.
  local sym_outside="$root/sym_outside"
  mkdir -p "$sym_outside/lightxdm"
  printf 'keep-outside\n' >"$sym_outside/lightxdm/session-journal"
  printf 'keep-outside\n' >"$sym_outside/session-journal"

  reset_sj_fixture
  ln -s "$sym_outside" "$home/.config"
  for bad_val in on off; do
    rc=0
    out="$(run_sj --session-journal "$bad_val" 2>&1)" || rc=$?
    if [[ $rc -ne 1 || "$out" != *"Refusing symlinked directory for session journal"* ||
      "$(cat -- "$sym_outside/lightxdm/session-journal")" != "keep-outside" ]]; then
      echo "symlinked .config ($bad_val) failed: rc=$rc out=[$out]"
      return 1
    fi
  done
  rc=0
  out="$(run_sj --session-journal on --dry-run 2>&1)" || rc=$?
  if [[ $rc -ne 1 || "$out" != *"Refusing symlinked directory for session journal"* ]]; then
    echo "symlinked .config dry-run failed: rc=$rc out=[$out]"
    return 1
  fi

  reset_sj_fixture
  mkdir -p "$home/.config"
  ln -s "$sym_outside" "$home/.config/lightxdm"
  for bad_val in on off; do
    rc=0
    out="$(run_sj --session-journal "$bad_val" 2>&1)" || rc=$?
    if [[ $rc -ne 1 || "$out" != *"Refusing symlinked directory for session journal"* ||
      "$(cat -- "$sym_outside/session-journal")" != "keep-outside" ]]; then
      echo "symlinked .config/lightxdm ($bad_val) failed: rc=$rc out=[$out]"
      return 1
    fi
  done
  ln -sfn "$root/missing-dir" "$home/.config/lightxdm"
  rc=0
  out="$(run_sj --session-journal on 2>&1)" || rc=$?
  if [[ $rc -ne 1 || "$out" != *"Refusing symlinked directory for session journal"* ]]; then
    echo "dangling .config/lightxdm failed: rc=$rc out=[$out]"
    return 1
  fi

  reset_sj_fixture
  printf 'file-cfg\n' >"$home/.config"
  rc=0
  out="$(run_sj --session-journal on 2>&1)" || rc=$?
  if [[ $rc -ne 1 || "$out" != *"Refusing non-directory path for session journal"* || "$(cat -- "$home/.config")" != "file-cfg" ]]; then
    echo "non-dir .config failed: rc=$rc out=[$out]"
    return 1
  fi
  reset_sj_fixture
  mkdir -p "$home/.config"
  printf 'file-lxdm\n' >"$home/.config/lightxdm"
  rc=0
  out="$(run_sj --session-journal on 2>&1)" || rc=$?
  if [[ $rc -ne 1 || "$out" != *"Refusing non-directory path for session journal"* || "$(cat -- "$home/.config/lightxdm")" != "file-lxdm" ]]; then
    echo "non-dir .config/lightxdm failed: rc=$rc out=[$out]"
    return 1
  fi

  reset_sj_fixture
  mkdir -p "$home/.config/lightxdm"
  ln -s "$root/outside_target" "$journal_file"
  rc=0
  out="$(run_sj --session-journal on 2>&1)" || rc=$?
  if [[ $rc -ne 1 || ! -L "$journal_file" || "$(cat -- "$root/outside_target")" != "keep-me" ||
    "$out" != *"Refusing symlinked session journal file"* ]]; then
    echo "symlinked target write failed: rc=$rc out=[$out]"
    return 1
  fi
  rm -f -- "$journal_file"
  mkdir -p "$journal_file"
  rc=0
  out="$(run_sj --session-journal on 2>&1)" || rc=$?
  if [[ $rc -ne 1 || ! -d "$journal_file" || "$out" != *"Refusing non-regular session journal file"* ]]; then
    echo "dir target write failed: rc=$rc out=[$out]"
    return 1
  fi
  rmdir "$journal_file"
  if [[ $EUID -ne 0 ]]; then
    chmod 555 -- "$home/.config/lightxdm"
    rc=0
    out="$(run_sj --session-journal on 2>&1)" || rc=$?
    chmod 755 -- "$home/.config/lightxdm"
    if [[ $rc -ne 1 || -e "$journal_file" || "$out" != *"Cannot write directory for session journal"* ]]; then
      echo "read-only parent write failed: rc=$rc out=[$out]"
      return 1
    fi
  fi

  # 5. Missing and invalid values refused without touching existing file.
  reset_sj_fixture
  run_sj --session-journal on >/dev/null 2>&1 || { echo "seed session-journal on failed"; return 1; }
  rc=0
  out="$(run_sj --session-journal 2>&1)" || rc=$?
  if [[ $rc -ne 1 || "$out" != *"on or off"* || ! -f "$journal_file" ]]; then
    echo "missing arg failed: rc=$rc out=[$out]"
    return 1
  fi
  for bad_val in "" "--dry-run" "1" "0" "true" "false" "yes" "no" "ON" "OFF" "-x"; do
    rc=0
    out="$(run_sj --session-journal "$bad_val" 2>&1)" || rc=$?
    if [[ $rc -ne 1 || "$out" != *"on or off"* || -s "$sudo_log" || ! -f "$journal_file" ]]; then
      echo "bad value ($bad_val) failed: rc=$rc out=[$out]"
      return 1
    fi
  done

  # 6. Standalone root execution is refused without touching HOME.
  if [[ $can_unshare -eq 1 ]]; then
    reset_sj_fixture
    rc=0
    out="$(env -u SUDO_USER -u SUDO_UID HOME="$home" PATH="$bin:/usr/bin:/bin" unshare -r bash "$REPO_ROOT/install.sh" --session-journal on 2>&1)" || rc=$?
    if [[ $rc -ne 1 || -e "$journal_file" || "$out" != *"Do not run --autostart-delay, --crash-window or --session-journal standalone as root"* ]]; then
      echo "root standalone on failed: rc=$rc out=[$out]"
      return 1
    fi
    mkdir -p "$home/.config/lightxdm"
    : >"$journal_file"
    rc=0
    out="$(env -u SUDO_USER -u SUDO_UID HOME="$home" PATH="$bin:/usr/bin:/bin" unshare -r bash "$REPO_ROOT/install.sh" --session-journal off 2>&1)" || rc=$?
    if [[ $rc -ne 1 || ! -f "$journal_file" || "$out" != *"Do not run --autostart-delay, --crash-window or --session-journal standalone as root"* ]]; then
      echo "root standalone off failed: rc=$rc out=[$out]"
      return 1
    fi
  fi

  # 7. Combined install and --install-session (dry-run, live on/off, paired with --autostart-delay, and pre-sudo refusal).
  reset_sj_fixture
  rc=0
  out="$(run_sj --de i3 --no-packages --no-keyring --session-journal on --dry-run 2>&1)" || rc=$?
  if [[ $rc -ne 0 || -s "$sudo_log" || -e "$journal_file" || -e "$home/.bash_profile" ||
    "$out" != *"Desktop: i3"* || "$out" != *"Session journal: would create $journal_file"* ]]; then
    echo "combined dry-run failed: rc=$rc sudo=$(<"$sudo_log") out=[$out]"
    return 1
  fi

  rc=0
  out="$(run_sj --de i3 --no-packages --no-keyring --session-journal on 2>&1)" || rc=$?
  mode="$(stat -c '%a' -- "$journal_file" 2>/dev/null || true)"
  size="$(stat -c '%s' -- "$journal_file" 2>/dev/null || true)"
  if [[ $rc -ne 0 || ! -f "$home/.bash_profile" || ! -f "$home/.xinitrc" ||
    ! -f "$journal_file" || -L "$journal_file" || "$mode" != "644" || "$size" != "0" ]]; then
    echo "combined live on failed: rc=$rc mode=$mode size=$size out=[$out]"
    return 1
  fi

  rc=0
  out="$(run_sj --de i3 --no-packages --no-keyring --session-journal off 2>&1)" || rc=$?
  if [[ $rc -ne 0 || -e "$journal_file" || -L "$journal_file" ]]; then
    echo "combined live off failed: rc=$rc out=[$out]"
    return 1
  fi

  rc=0
  out="$(run_sj --de i3 --no-packages --no-keyring --autostart-delay 5 --session-journal on 2>&1)" || rc=$?
  if [[ $rc -ne 0 || ! -f "$delay_file" || "$(cat -- "$delay_file")" != "5" ||
    ! -f "$journal_file" || "$(stat -c '%a' -- "$journal_file")" != "644" ]]; then
    echo "combined autostart-delay + session-journal failed: rc=$rc out=[$out]"
    return 1
  fi

  reset_sj_fixture
  rc=0
  out="$(run_sj --install-session "$sess/usr/share/wayland-sessions/sway.desktop" --no-keyring --session-journal on --dry-run 2>&1)" || rc=$?
  if [[ $rc -ne 0 || -s "$sudo_log" || -e "$journal_file" || -e "$home/.wayland-session" ||
    "$out" != *"Session journal: would create $journal_file"* ]]; then
    echo "install-session dry-run failed: rc=$rc out=[$out]"
    return 1
  fi
  rc=0
  out="$(run_sj --install-session "$sess/usr/share/wayland-sessions/sway.desktop" --no-keyring --session-journal on 2>&1)" || rc=$?
  mode="$(stat -c '%a' -- "$journal_file" 2>/dev/null || true)"
  size="$(stat -c '%s' -- "$journal_file" 2>/dev/null || true)"
  if [[ $rc -ne 0 || ! -f "$home/.wayland-session" || ! -f "$journal_file" || "$mode" != "644" || "$size" != "0" ]]; then
    echo "install-session live failed: rc=$rc mode=$mode size=$size out=[$out]"
    return 1
  fi

  # Pre-sudo refusal on combined install when ~/.config/lightxdm is a symlink.
  reset_sj_fixture
  mkdir -p "$home/.config"
  ln -s "$sym_outside" "$home/.config/lightxdm"
  rc=0
  out="$(run_sj --de i3 --no-packages --no-keyring --session-journal on 2>&1)" || rc=$?
  if [[ $rc -ne 1 || -s "$sudo_log" || -e "$home/.bash_profile" || "$out" != *"Refusing symlinked directory for session journal"* ]]; then
    echo "combined symlink refusal failed: rc=$rc sudo=$(<"$sudo_log") out=[$out]"
    return 1
  fi

  # 8. --help and bash completion discover --session-journal and its on/off values dynamically.
  out="$(bash "$REPO_ROOT/install.sh" --help 2>&1)"
  if [[ "$out" != *$'\n'"  --session-journal <on|off>"* ]]; then
    echo "--help missing --session-journal line"
    return 1
  fi
  local comp_opt="" comp_vals=""
  comp_opt="$(
    export HOME="$home" LIGHTXDM_DIR="$REPO_ROOT" PATH="$REPO_ROOT/bin:$PATH"
    # shellcheck source=completions/bash/lightxdm-install disable=SC1091
    source "$REPO_ROOT/completions/bash/lightxdm-install"
    COMP_WORDS=(lightxdm-install --session-)
    COMP_CWORD=1
    _lightxdm_complete lightxdm-install
    printf '%s\n' "${COMPREPLY[*]}"
  )"
  comp_vals="$(
    export HOME="$home" LIGHTXDM_DIR="$REPO_ROOT" PATH="$REPO_ROOT/bin:$PATH"
    # shellcheck source=completions/bash/lightxdm-install disable=SC1091
    source "$REPO_ROOT/completions/bash/lightxdm-install"
    COMP_WORDS=(lightxdm-install --session-journal "")
    COMP_CWORD=2
    _lightxdm_complete lightxdm-install
    printf '%s\n' "${COMPREPLY[*]}"
  )"
  if [[ "$comp_opt" != "--session-log --session-journal" || "$comp_vals" != "on off" ]]; then
    echo "bash completion mismatch: opt=[$comp_opt] vals=[$comp_vals]"
    return 1
  fi
)
if sj_cli_out="$(session_journal_cli_case 2>&1)"; then
  pass "install.sh --session-journal creates/removes empty 0644 marker atomically, refuses unsafe dirs/values/root, and combines with install and --install-session"
else
  fail "install.sh --session-journal (output=$sj_cli_out)"
fi
rm -rf "$TMP_DIR/session_journal_cli"

# --- install.sh --crash-window <seconds|default>: standalone, combined, status/JSON, safety, validation, and root checks ---
crash_window_cli_case() (
  local root="$TMP_DIR/crash_window_cli"
  local home="$root/home"
  local state="$root/state"
  local etc="$root/etc"
  local bin="$root/bin"
  local sess="$root/sess"
  local sudo_log="$root/sudo.log"
  local window_file="$home/.config/lightxdm/crash-window"
  local delay_file="$home/.config/lightxdm/autostart-delay"
  local journal_file="$home/.config/lightxdm/session-journal"
  local out="" rc=0 mode="" val="" bad_val="" tmp_left="" now_ts="" status_txt="" status_js=""
  local caller_uid="$((EUID == 0 ? 1000 : EUID))"

  rm -rf -- "$root"
  mkdir -p "$bin" "$sess/usr/share/wayland-sessions" "$sess/usr/bin"

  cat >"$bin/id" <<'EOF'
#!/usr/bin/env bash
case "${1:-}" in
  -un) printf 'testuser\n' ;;
  -nG) printf 'testuser wheel\n' ;;
  *) printf '%s\n' "${CW_UID:-1000}" ;;
esac
EOF
  cat >"$bin/getent" <<'EOF'
#!/usr/bin/env bash
if [[ "${1:-}" == passwd ]]; then
  printf '%s:x:%s:%s::%s:/bin/bash\n' "${2:-testuser}" "${CW_UID:-1000}" "${CW_UID:-1000}" "${HOME:-/tmp}"
  exit 0
fi
exit 2
EOF
  cat >"$bin/sudo" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"${CW_SUDO_LOG:?}"
while [[ $# -gt 0 ]]; do
  case "$1" in
    -v | -k | -K | -n | -S) shift ;;
    -p) shift 2 ;;
    --) shift; break ;;
    -*) shift ;;
    *) break ;;
  esac
done
[[ $# -eq 0 ]] && exit 0
"$@"
EOF
  cat >"$bin/systemctl" <<'EOF'
#!/usr/bin/env bash
case "${1:-}" in
  is-enabled)
    if [[ "${2:-}" == "getty@tty1.service" ]]; then
      printf 'enabled\n'
      exit 0
    fi
    printf 'disabled\n'
    exit 1
    ;;
  list-unit-files) printf 'getty@tty1.service enabled\n' ;;
  is-active) exit 1 ;;
  *) exit 0 ;;
esac
EOF
  printf '#!/usr/bin/env bash\nexit 1\n' >"$bin/pacman"
  printf '#!/usr/bin/env bash\nexit 0\n' >"$bin/startx"
  printf '#!/usr/bin/env bash\nexit 0\n' >"$bin/i3"
  printf '#!/usr/bin/env bash\nexit 0\n' >"$sess/usr/bin/fake-sway"
  chmod +x "$bin/"{id,getent,sudo,systemctl,pacman,startx,i3} "$sess/usr/bin/fake-sway"
  cp "$STUB_BIN/"{X,homectl,stat,setpriv} "$bin/"

  cat >"$sess/usr/share/wayland-sessions/sway.desktop" <<'EOF'
[Desktop Entry]
Name=Sway
Exec=/usr/bin/fake-sway
TryExec=/usr/bin/fake-sway
DesktopNames=sway
EOF

  reset_cw_fixture() {
    rm -rf -- "$home" "$state" "$etc"
    mkdir -p "$home" "$state" "$etc/pam.d" "$etc/lightxdm" "$etc/systemd/system" "$etc/getty@tty1.service.d"
    chmod 755 "$etc/lightxdm"
    printf '#%%PAM-1.0\nauth       include      system-local-login\nsession    include      system-local-login\n' >"$etc/pam.d/login"
    printf '%s\n' "$caller_uid" >"$etc/lightxdm/owner-uid"
    chmod 644 "$etc/lightxdm/owner-uid"
    : >"$sudo_log"
  }

  run_cw() {
    env -u SUDO_USER -u SUDO_UID -u DISPLAY -u WAYLAND_DISPLAY -u XDG_CONFIG_HOME -u ZDOTDIR -u GNUPGHOME -u XDG_RUNTIME_DIR \
      HOME="$home" \
      USER="testuser" \
      CW_UID="$caller_uid" \
      CW_SUDO_LOG="$sudo_log" \
      XDG_STATE_HOME="$state" \
      SESSION_ROOT="$sess" \
      MACHINE_OWNER_FILE="$etc/lightxdm/owner-uid" \
      LOGIN_FILE="$etc/pam.d/login" \
      GNOME_SESSION_TYPE_DEST="$etc/lightxdm/gnome-session-type.conf" \
      PAM_KEYRING_STATE="$etc/lightxdm/pam-keyring" \
      PAM_LOGIN_BASE_STATE="$etc/lightxdm/pam-login-base" \
      DM_STATE_FILE="$etc/lightxdm/disabled-display-managers" \
      DISPLAY_MANAGER_LINK="$etc/systemd/system/display-manager.service" \
      AUTOLOGIN_DROPIN_DIR="$etc/getty@tty1.service.d" \
      PATH="$bin:/usr/bin:/bin" \
      bash "$REPO_ROOT/install.sh" "$@"
  }

  # 1. Standalone --dry-run changes nothing.
  reset_cw_fixture
  rc=0
  out="$(run_cw --crash-window 60 --dry-run 2>&1)" || rc=$?
  if [[ $rc -ne 0 || -s "$sudo_log" || -e "$home/.config" || "$out" != *"Crash window: would set 60 s in $window_file"* ]]; then
    echo "standalone dry-run 60 failed: rc=$rc sudo=$(<"$sudo_log") out=[$out]"
    return 1
  fi
  rc=0
  out="$(run_cw --crash-window default --dry-run 2>&1)" || rc=$?
  if [[ $rc -ne 0 || -s "$sudo_log" || -e "$home/.config" || "$out" != *"Crash window: default (30 s; $window_file not present; nothing to remove)"* ]]; then
    echo "standalone dry-run default absent failed: rc=$rc out=[$out]"
    return 1
  fi

  # 2. Standalone writes bounds (30, 60, 300) atomically with mode 0644, and default removes file or symlink.
  for val in 30 60 300; do
    rc=0
    out="$(run_cw --crash-window "$val" 2>&1)" || rc=$?
    mode="$(stat -c '%a' -- "$window_file" 2>/dev/null || true)"
    tmp_left="$(find "$home/.config/lightxdm" -maxdepth 1 -name '.crash-window.*' 2>/dev/null || true)"
    if [[ $rc -ne 0 || -s "$sudo_log" || ! -f "$window_file" || -L "$window_file" || "$mode" != "644" ||
      "$(cat -- "$window_file")" != "$val" || -n "$tmp_left" ]]; then
      echo "standalone write $val failed: rc=$rc mode=$mode tmp=$tmp_left out=[$out]"
      return 1
    fi
  done
  rc=0
  out="$(run_cw --crash-window default --dry-run 2>&1)" || rc=$?
  if [[ $rc -ne 0 || ! -f "$window_file" || "$(cat -- "$window_file")" != "300" || "$out" != *"Crash window: would remove $window_file"* ]]; then
    echo "standalone dry-run default present failed: rc=$rc out=[$out]"
    return 1
  fi
  rc=0
  out="$(run_cw --crash-window default 2>&1)" || rc=$?
  if [[ $rc -ne 0 || -s "$sudo_log" || -e "$window_file" || -L "$window_file" ]]; then
    echo "standalone default remove failed: rc=$rc out=[$out]"
    return 1
  fi
  rc=0
  out="$(run_cw --crash-window default 2>&1)" || rc=$?
  if [[ $rc -ne 0 || -s "$sudo_log" || "$out" != *"already default"* ]]; then
    echo "standalone default idempotent failed: rc=$rc out=[$out]"
    return 1
  fi
  printf '60\n' >"$root/outside_target"
  ln -s "$root/outside_target" "$window_file"
  rc=0
  out="$(run_cw --crash-window default 2>&1)" || rc=$?
  if [[ $rc -ne 0 || -L "$window_file" || "$(cat -- "$root/outside_target")" != "60" ]]; then
    echo "standalone default symlink remove failed: rc=$rc out=[$out]"
    return 1
  fi

  # 3. Symlinked or non-directory ~/.config / ~/.config/lightxdm and unsafe targets are refused.
  local sym_outside="$root/sym_outside"
  mkdir -p "$sym_outside/lightxdm"
  printf '90\n' >"$sym_outside/lightxdm/crash-window"
  printf '90\n' >"$sym_outside/crash-window"
  reset_cw_fixture
  ln -s "$sym_outside" "$home/.config"
  for val in 60 default; do
    rc=0
    out="$(run_cw --crash-window "$val" 2>&1)" || rc=$?
    if [[ $rc -ne 1 || "$out" != *"Refusing symlinked directory"* || "$(cat -- "$sym_outside/lightxdm/crash-window")" != "90" ]]; then
      echo "symlinked ~/.config ($val) failed: rc=$rc out=[$out]"
      return 1
    fi
  done
  rm -f -- "$home/.config"
  mkdir -p "$home/.config"
  ln -s "$sym_outside" "$home/.config/lightxdm"
  for val in 60 default; do
    rc=0
    out="$(run_cw --crash-window "$val" 2>&1)" || rc=$?
    if [[ $rc -ne 1 || "$out" != *"Refusing symlinked directory"* || "$(cat -- "$sym_outside/crash-window")" != "90" ]]; then
      echo "symlinked ~/.config/lightxdm ($val) failed: rc=$rc out=[$out]"
      return 1
    fi
  done
  rm -rf -- "$home/.config"
  : >"$home/.config"
  rc=0
  out="$(run_cw --crash-window 60 2>&1)" || rc=$?
  if [[ $rc -ne 1 || "$out" != *"Refusing non-directory path"* ]]; then
    echo "non-dir ~/.config failed: rc=$rc out=[$out]"
    return 1
  fi
  rm -f -- "$home/.config"
  mkdir -p "$home/.config"
  : >"$home/.config/lightxdm"
  rc=0
  out="$(run_cw --crash-window 60 2>&1)" || rc=$?
  if [[ $rc -ne 1 || "$out" != *"Refusing non-directory path"* ]]; then
    echo "non-dir ~/.config/lightxdm failed: rc=$rc out=[$out]"
    return 1
  fi
  rm -f -- "$home/.config/lightxdm"
  mkdir -p "$home/.config/lightxdm"
  printf 'keep-me\n' >"$root/outside_target"
  ln -s "$root/outside_target" "$window_file"
  rc=0
  out="$(run_cw --crash-window 60 2>&1)" || rc=$?
  if [[ $rc -ne 1 || ! -L "$window_file" || "$(cat -- "$root/outside_target")" != "keep-me" || "$out" != *"Refusing symlinked crash window file"* ]]; then
    echo "symlinked target write failed: rc=$rc out=[$out]"
    return 1
  fi
  rm -f -- "$window_file"
  mkdir -p "$window_file"
  for val in 60 default; do
    rc=0
    out="$(run_cw --crash-window "$val" 2>&1)" || rc=$?
    if [[ $rc -ne 1 || ! -d "$window_file" || "$out" != *"Refusing non-regular crash window file"* ]]; then
      echo "dir target ($val) failed: rc=$rc out=[$out]"
      return 1
    fi
  done
  rmdir "$window_file"
  if [[ $EUID -ne 0 ]]; then
    chmod 555 -- "$home/.config/lightxdm"
    rc=0
    out="$(run_cw --crash-window 60 2>&1)" || rc=$?
    chmod 755 -- "$home/.config/lightxdm"
    if [[ $rc -ne 1 || -e "$window_file" || "$out" != *"Cannot write directory for crash window"* ]]; then
      echo "read-only parent write failed: rc=$rc out=[$out]"
      return 1
    fi
  fi

  # 4. Missing and invalid values refused without touching existing file.
  reset_cw_fixture
  run_cw --crash-window 60 >/dev/null 2>&1 || { echo "seed crash-window 60 failed"; return 1; }
  rc=0
  out="$(run_cw --crash-window 2>&1)" || rc=$?
  if [[ $rc -ne 1 || "$out" != *"30-300 or default"* || "$(cat -- "$window_file")" != "60" ]]; then
    echo "missing arg failed: rc=$rc out=[$out]"
    return 1
  fi
  for bad_val in "" "--dry-run" "-h" "0" "29" "301" "060" "60s" "-60" "off" "DEFAULT"; do
    rc=0
    out="$(run_cw --crash-window "$bad_val" 2>&1)" || rc=$?
    if [[ $rc -ne 1 || "$out" != *"30-300 or default"* || -s "$sudo_log" || "$(cat -- "$window_file")" != "60" ]]; then
      echo "bad value ($bad_val) failed: rc=$rc out=[$out]"
      return 1
    fi
  done

  # 5. Standalone root execution is refused without touching HOME.
  if [[ $can_unshare -eq 1 ]]; then
    reset_cw_fixture
    rc=0
    out="$(env -u SUDO_USER -u SUDO_UID HOME="$home" PATH="$bin:/usr/bin:/bin" unshare -r bash "$REPO_ROOT/install.sh" --crash-window 60 2>&1)" || rc=$?
    if [[ $rc -ne 1 || -e "$window_file" || "$out" != *"Do not run --autostart-delay, --crash-window or --session-journal standalone as root"* ]]; then
      echo "root standalone 60 failed: rc=$rc out=[$out]"
      return 1
    fi
    mkdir -p "$home/.config/lightxdm"
    printf '60\n' >"$window_file"
    rc=0
    out="$(env -u SUDO_USER -u SUDO_UID HOME="$home" PATH="$bin:/usr/bin:/bin" unshare -r bash "$REPO_ROOT/install.sh" --crash-window default 2>&1)" || rc=$?
    if [[ $rc -ne 1 || ! -f "$window_file" || "$out" != *"Do not run --autostart-delay, --crash-window or --session-journal standalone as root"* ]]; then
      echo "root standalone default failed: rc=$rc out=[$out]"
      return 1
    fi
  fi

  # 6. Combined install and --install-session (dry-run, live, default, paired, and pre-sudo symlink refusal).
  reset_cw_fixture
  rc=0
  out="$(run_cw --de i3 --no-packages --no-keyring --crash-window 60 --dry-run 2>&1)" || rc=$?
  if [[ $rc -ne 0 || -s "$sudo_log" || -e "$window_file" || -e "$home/.bash_profile" ||
    "$out" != *"Desktop: i3"* || "$out" != *"Crash window: would set 60 s in $window_file"* ]]; then
    echo "combined dry-run failed: rc=$rc sudo=$(<"$sudo_log") out=[$out]"
    return 1
  fi
  mkdir -p "$home/.config/lightxdm"
  printf '90\n' >"$window_file"
  chmod 600 "$window_file"
  cp -- "$etc/pam.d/login" "$root/login.before"
  cat >"$bin/mv" <<'EOF'
#!/usr/bin/env bash
[[ "${!#}" != "$HOME/.config/lightxdm/crash-window" ]] || exit 1
exec /usr/bin/mv "$@"
EOF
  chmod +x "$bin/mv"
  rc=0
  out="$(run_cw --de i3 --no-packages --autostart-delay 5 --crash-window 60 --session-journal on 2>&1)" || rc=$?
  rm -f -- "$bin/mv"
  tmp_left="$(find "$home/.config/lightxdm" -maxdepth 1 -name '.crash-window.*')"
  if [[ $rc -ne 1 || -n "$tmp_left" || "$(stat -c %a -- "$window_file")" != 600 || -e "$journal_file" ||
    -e "$state/lightxdm/install-choices" || -e "$etc/lightxdm/pam-keyring" || -e "$etc/lightxdm/disabled-display-managers" ]] ||
    ! grep -Fxq '=> Install stopped during apply_crash_window; already done: copy_dotfiles apply_autostart_delay' <<<"$out" ||
    ! cmp -s "$window_file" - <<<90 || ! cmp -s "$delay_file" - <<<5 || ! grep -Fxq 'de=i3' "$state/lightxdm/install-pending" ||
    ! cmp -s "$home/.xinitrc" "$REPO_ROOT/dotfiles/.xinitrc-i3" || ! cmp -s "$etc/pam.d/login" "$root/login.before"; then
    echo "combined crash-window rename failure: rc=$rc tmp=$tmp_left out=[$out]"
    return 1
  fi
  reset_cw_fixture
  rc=0
  out="$(run_cw --de i3 --no-packages --no-keyring --autostart-delay 5 --crash-window 60 --session-journal on 2>&1)" || rc=$?
  if [[ $rc -ne 0 || ! -f "$home/.bash_profile" || ! -f "$home/.xinitrc" ||
    ! -f "$delay_file" || "$(cat -- "$delay_file")" != "5" ||
    ! -f "$window_file" || "$(cat -- "$window_file")" != "60" || "$(stat -c '%a' -- "$window_file")" != "644" ||
    ! -f "$journal_file" ]]; then
    echo "combined live install failed: rc=$rc out=[$out]"
    return 1
  fi

  # 7. --status and --status --json report Crash window, Reproduce arg, recent_launch_attempts_30s, launch_attempt_window_seconds, and recent_launch_attempts.
  # The launches are recorded anew before each pair of reports: a busy machine takes seconds for one, and the last launch
  # must stay within the 30 seconds.
  record_launches() {
    printf -v now_ts '%(%s)T' -1
    printf '%s\n' "$((now_ts - 32))" "$((now_ts - 31))" "$now_ts" >"$state/lightxdm/startx-attempts"
  }
  record_launches
  status_txt="$(run_cw --status 2>&1)" || { echo "status 60 text failed"; return 1; }
  status_js="$(run_cw --status --json 2>"$root/status.err")" || { echo "status 60 json failed"; return 1; }
  if [[ -s "$root/status.err" ||
    "$status_txt" != *$'\n'"Crash window: 60 s ($window_file)"$'\n'* ||
    "$status_txt" != *$'\n'"Recent TTY1 launch attempts (60s): 3"$'\n'* ||
    "$status_txt" != *$'\n'"Reproduce with: bash install.sh --de i3 --no-packages --no-keyring --password-login --autostart-delay 5 --crash-window 60 --session-journal on"$'\n'* ]] ||
    ! JSON_OUT="$status_js" PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
d = json.loads(os.environ["JSON_OUT"])
assert d["tty1"]["recent_launch_attempts_30s"] == 1, d["tty1"]
assert d["tty1"]["launch_attempt_window_seconds"] == 60, d["tty1"]
assert d["tty1"]["recent_launch_attempts"] == 3, d["tty1"]
assert d["install_choices"]["reproduce_args"] == [
    "--de", "i3", "--no-packages", "--no-keyring", "--password-login",
    "--autostart-delay", "5", "--crash-window", "60", "--session-journal", "on",
], d["install_choices"]
PY
  then
    echo "status 60 mismatch: txt=[$status_txt] json=[$status_js]"
    return 1
  fi

  # After --crash-window default: text row disappears, count reverts to 30s, Reproduce drops --crash-window.
  run_cw --crash-window default >/dev/null 2>&1 || { echo "default after status failed"; return 1; }
  record_launches
  status_txt="$(run_cw --status 2>&1)" || { echo "status default text failed"; return 1; }
  status_js="$(run_cw --status --json 2>"$root/status.err")" || { echo "status default json failed"; return 1; }
  if [[ -s "$root/status.err" || "$status_txt" == *"Crash window:"* || "$status_txt" == *"--crash-window"* ||
    "$status_txt" != *$'\n'"Recent TTY1 launch attempts (30s): 1"$'\n'* ]] ||
    ! JSON_OUT="$status_js" PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
d = json.loads(os.environ["JSON_OUT"])
assert d["tty1"]["recent_launch_attempts_30s"] == 1, d["tty1"]
assert d["tty1"]["launch_attempt_window_seconds"] == 30, d["tty1"]
assert d["tty1"]["recent_launch_attempts"] == 1, d["tty1"]
assert "--crash-window" not in d["install_choices"]["reproduce_args"], d["install_choices"]
PY
  then
    echo "status default mismatch: txt=[$status_txt] json=[$status_js]"
    return 1
  fi

  # Invalid crash-window shows ignored row and falls back to 30s without adding --crash-window to Reproduce.
  printf '29\n' >"$window_file"
  record_launches
  status_txt="$(run_cw --status 2>&1)" || { echo "status invalid text failed"; return 1; }
  status_js="$(run_cw --status --json 2>"$root/status.err")" || { echo "status invalid json failed"; return 1; }
  if [[ -s "$root/status.err" ||
    "$status_txt" != *$'\n'"Crash window: ignored ($window_file is not a regular file whose first line is 30 to 300 seconds; using 30s)"$'\n'* ||
    "$status_txt" != *$'\n'"Recent TTY1 launch attempts (30s): 1"$'\n'* ||
    "$status_txt" == *"--crash-window"* ]] ||
    ! JSON_OUT="$status_js" PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
d = json.loads(os.environ["JSON_OUT"])
assert d["tty1"]["recent_launch_attempts_30s"] == 1, d["tty1"]
assert d["tty1"]["launch_attempt_window_seconds"] == 30, d["tty1"]
assert d["tty1"]["recent_launch_attempts"] == 1, d["tty1"]
assert "--crash-window" not in d["install_choices"]["reproduce_args"], d["install_choices"]
PY
  then
    echo "status invalid mismatch: txt=[$status_txt] json=[$status_js]"
    return 1
  fi

  reset_cw_fixture
  rc=0
  out="$(run_cw --install-session "$sess/usr/share/wayland-sessions/sway.desktop" --no-keyring --crash-window 90 --dry-run 2>&1)" || rc=$?
  if [[ $rc -ne 0 || -s "$sudo_log" || -e "$window_file" || -e "$home/.wayland-session" ||
    "$out" != *"Crash window: would set 90 s in $window_file"* ]]; then
    echo "install-session dry-run failed: rc=$rc out=[$out]"
    return 1
  fi
  rc=0
  out="$(run_cw --install-session "$sess/usr/share/wayland-sessions/sway.desktop" --no-keyring --crash-window 90 2>&1)" || rc=$?
  if [[ $rc -ne 0 || ! -f "$home/.wayland-session" || ! -f "$window_file" || "$(cat -- "$window_file")" != "90" ||
    "$(stat -c '%a' -- "$window_file")" != "644" ]]; then
    echo "install-session live failed: rc=$rc out=[$out]"
    return 1
  fi

  reset_cw_fixture
  mkdir -p "$home/.config"
  ln -s "$sym_outside" "$home/.config/lightxdm"
  rc=0
  out="$(run_cw --de i3 --no-packages --no-keyring --crash-window 60 2>&1)" || rc=$?
  if [[ $rc -ne 1 || -s "$sudo_log" || -e "$home/.bash_profile" || "$out" != *"Refusing symlinked directory for crash window"* ]]; then
    echo "combined symlink refusal failed: rc=$rc sudo=$(<"$sudo_log") out=[$out]"
    return 1
  fi

  # 8. --help and bash completion discover --crash-window and complete default only.
  out="$(bash "$REPO_ROOT/install.sh" --help 2>&1)"
  if [[ "$out" != *$'\n'"  --crash-window <seconds|default>"* ]]; then
    echo "--help missing --crash-window line"
    return 1
  fi
  local comp_opt="" comp_vals=""
  comp_opt="$(
    export HOME="$home" LIGHTXDM_DIR="$REPO_ROOT" PATH="$REPO_ROOT/bin:$PATH"
    # shellcheck source=completions/bash/lightxdm-install disable=SC1091
    source "$REPO_ROOT/completions/bash/lightxdm-install"
    COMP_WORDS=(lightxdm-install --crash-)
    COMP_CWORD=1
    _lightxdm_complete lightxdm-install
    printf '%s\n' "${COMPREPLY[*]}"
  )"
  comp_vals="$(
    export HOME="$home" LIGHTXDM_DIR="$REPO_ROOT" PATH="$REPO_ROOT/bin:$PATH"
    # shellcheck source=completions/bash/lightxdm-install disable=SC1091
    source "$REPO_ROOT/completions/bash/lightxdm-install"
    COMP_WORDS=(lightxdm-install --crash-window "")
    COMP_CWORD=2
    _lightxdm_complete lightxdm-install
    printf '%s\n' "${COMPREPLY[*]}"
  )"
  if [[ "$comp_opt" != "--crash-window" || "$comp_vals" != "default" ]]; then
    echo "bash completion mismatch: opt=[$comp_opt] vals=[$comp_vals]"
    return 1
  fi
)
if cw_cli_out="$(crash_window_cli_case 2>&1)"; then
  pass "install.sh --crash-window writes/removes 0644 file atomically, refuses unsafe dirs/values/root, combines with install/--install-session, and updates --status"
else
  fail "install.sh --crash-window (output=$cw_cli_out)"
fi
rm -rf "$TMP_DIR/crash_window_cli"

# --- Table-driven exclusive-mode allowlist verdicts (every mode x every parse_install_args option) ---
exclusive_mode_verdicts_case() (
  local root="$TMP_DIR/exclusive_mode_verdicts"
  local fixture="$REPO_ROOT/tests/cases/cli-exclusive-mode-verdicts.tsv"
  local home="$root/home"
  local bin="$root/bin"
  local etc="$root/etc"
  local state="$root/state"
  local sess="$root/sess"
  local pacdb="$root/pacman_db"
  local kmod=""
  local sudo_log="$root/sudo.log"
  local cmd_log="$root/cmd.log"
  local runner="$root/runner.sh"
  local caller_uid="$((EUID == 0 ? 1000 : EUID))"
  local stub="" cmd="" runner_out="" runner_rc=0

  if [[ ! -f "$fixture" ]]; then
    echo "missing verdict fixture: $fixture"
    return 1
  fi

  kmod="$root/kernel_modules/$(uname -r)"
  rm -rf -- "$root"
  mkdir -p "$home" "$bin" "$etc/pam.d" "$etc/lightxdm" "$etc/systemd/system" "$etc/getty@tty1.service.d" \
    "$state" "$sess/usr/lib/security" "$sess/usr/bin" "$pacdb/sync" "$kmod" "$root/pam-vendor" "$root/systemd-unit-path"
  : >"$pacdb/sync/core.db"
  : >"$root/empty-cmdline"
  : >"$etc/locale.conf"
  printf 'uk\tgb\tpc105\t-\tterminate:ctrl_alt_bksp\n' >"$root/kbd-model-map"
  printf '#%%PAM-1.0\nauth       include      system-local-login\nsession    include      system-local-login\n' >"$etc/pam.d/login"
  printf '%s\n' "$caller_uid" >"$etc/lightxdm/owner-uid"
  chmod 755 "$etc/lightxdm"
  chmod 644 "$etc/lightxdm/owner-uid"
  touch "$sess/usr/lib/security/"{pam_kwallet5.so,pam_gnome_keyring.so,pam_unix.so}
  printf 'auth required pam_unix.so\n' >"$root/pam-vendor/system-local-login"

  cat >"$bin/sudo" <<'EOF'
#!/usr/bin/env bash
printf 'sudo %s\n' "$*" >>"$EXCL_MAT_SUDO_LOG"
exit 99
EOF
  cat >"$bin/pacman" <<'EOF'
#!/usr/bin/env bash
printf 'pacman %s\n' "$*" >>"$EXCL_MAT_CMD_LOG"
exit 99
EOF
  cat >"$bin/systemctl" <<'EOF'
#!/usr/bin/env bash
if [[ "${1:-}" == is-enabled && "${2:-}" == getty@tty1.service ]]; then
  echo enabled
  exit 0
fi
printf 'systemctl %s\n' "$*" >>"$EXCL_MAT_CMD_LOG"
exit 1
EOF
  cat >"$bin/id" <<'EOF'
#!/usr/bin/env bash
case "${1:-}" in
  -un) echo "testuser" ;;
  -gn) echo "users" ;;
  -nG) echo "users wheel" ;;
  *) echo "${EXCL_MAT_UID:-1000}" ;;
esac
EOF
  cat >"$bin/getent" <<'EOF'
#!/usr/bin/env bash
printf 'testuser:x:%s:1000::%s:/bin/bash\n' "${EXCL_MAT_UID:-1000}" "$HOME"
EOF
  cat >"$bin/stat" <<'EOF'
#!/usr/bin/env bash
if [[ $# -eq 4 && "$1 $2 $3" == "-c %u %a --" && ( "$4" == "${MACHINE_OWNER_FILE:-}" || "$4" == "${MACHINE_OWNER_FILE%/*}" ) ]]; then
  printf '0 '
  command -p stat -c %a -- "$4"
else
  command -p stat "$@"
fi
EOF
  for stub in busctl loginctl gpgconf gpg-connect-agent pkcheck homectl; do
    printf '#!/usr/bin/env bash\nexit 1\n' >"$bin/$stub"
  done
  for cmd in startx X startxfce4 startlxqt startlxde mate-session cinnamon-session i3 dwm; do
    printf '#!/usr/bin/env bash\nexit 0\n' >"$bin/$cmd"
  done
  chmod +x "$bin"/*

  install_option_specs |
    sed -E '/^(-h|--help)$/d; s/^--de( .*)?$/--de i3/; s/^--set-owner( .*)?$/--set-owner testuser/' >"$root/parsed-opts"

  cat >"$runner" <<'RUNNER'
set -euo pipefail
source "$REPO_ROOT/install.sh"
LC_ALL=C.UTF-8 printf -v cmd_install 'bash %q' "$REPO_ROOT/install.sh"

# 1) Verify every non-help option currently in parse_install_args is covered by the fixture.
mapfile -t parsed_opts <"$FIXTURE_TMP/parsed-opts"

# 1b) Derive guarded modes from every only_options_seen call in install.sh (skipping its definition).
declare -A parsed_opt_by_flag=()
for parsed_opt in "${parsed_opts[@]}"; do
  opt_flag="${parsed_opt%% *}"
  if [[ -z "${parsed_opt_by_flag[$opt_flag]+x}" ]]; then
    parsed_opt_by_flag["$opt_flag"]="$parsed_opt"
  fi
done
mapfile -t guarded_mode_flags < <(
  LC_ALL=C awk '
    in_heredoc {
      line = $0
      if (heredoc_tab) sub(/^\t+/, "", line)
      if (line == heredoc_end) in_heredoc = 0
      next
    }
    /^[[:space:]]*#/ { next }
    /(^|[^<])<<-?[\047"]?[A-Za-z_][A-Za-z0-9_]*[\047"]?[[:space:]]*$/ {
      s = $0
      heredoc_tab = (s ~ /<<-/)
      sub(/^.*<<-?/, "", s)
      gsub(/[\047"[:space:]]/, "", s)
      heredoc_end = s
      in_heredoc = 1
      next
    }
    /^[[:space:]]*(function[[:space:]]+)?only_options_seen[[:space:]]*\(\)/ { next }
    {
      if (match($0, /(^|[[:space:]!&|;(])only_options_seen[[:space:]]+--[A-Za-z0-9-]+([[:space:]|&;)]|$)/)) {
        s = substr($0, RSTART, RLENGTH)
        sub(/^.*only_options_seen[[:space:]]+/, "", s)
        sub(/[[:space:]|&;)]$/, "", s)
        if (!seen[s]++) print s
        # These share the block of --autostart-delay.
        if (s == "--autostart-delay") print "--crash-window\n--session-journal"
      }
    }
  ' "$REPO_ROOT/install.sh"
)
declare -a guarded_modes=()
for mode_flag in "${guarded_mode_flags[@]}"; do
  if [[ -z "${parsed_opt_by_flag[$mode_flag]+x}" ]]; then
    printf 'UNKNOWN_GUARDED_MODE: %s\n' "$mode_flag"
    exit 1
  fi
  guarded_modes+=("${parsed_opt_by_flag[$mode_flag]}")
done
if (( ${#guarded_modes[@]} == 0 )); then
  echo "EMPTY_GUARDED_MODES"
  exit 1
fi

# 2) Direct unit checks on record_seen_opt / only_options_seen and repeated allowed flags.
seen_opts=()
if ! only_options_seen --status --json; then
  echo "only_options_seen failed on empty seen_opts"
  exit 1
fi
record_seen_opt --update
record_seen_opt --update
record_seen_opt --dry-run
record_seen_opt --dry-run
if [[ ${#seen_opts[@]} -ne 2 ]]; then
  echo "record_seen_opt did not deduplicate: count=${#seen_opts[@]} (${seen_opts[*]})"
  exit 1
fi
if ! only_options_seen --update --dry-run --non-interactive; then
  echo "only_options_seen rejected allowed subset: ${seen_opts[*]}"
  exit 1
fi
record_seen_opt --synthetic-unlisted-opt
if only_options_seen --update --dry-run --non-interactive; then
  echo "only_options_seen accepted unlisted option: ${seen_opts[*]}"
  exit 1
fi
if only_options_seen --status --json; then
  echo "only_options_seen accepted unrelated options for --status: ${seen_opts[*]}"
  exit 1
fi
err_file="$FIXTURE_TMP/err"
set +e
( main --update --update --dry-run --dry-run --non-interactive --non-interactive ) </dev/null >/dev/null 2>"$err_file"
rep_rc=$?
set -e
rep_err=""
IFS= read -r rep_err <"$err_file" || true
if [[ $rep_rc -ne 1 || "$rep_err" != *"No saved install choices"* ]]; then
  echo "repeated allowed --update flags failed: rc=$rep_rc err=[$rep_err]"
  exit 1
fi

run_verdict_row() {
  local mode_str="$1" opt_str="$2" l=""
  local -a m_argv=() o_argv=() home_entries=() state_entries=()
  read -r -a m_argv <<<"$mode_str"
  read -r -a o_argv <<<"$opt_str"
  : >"$EXCL_MAT_SUDO_LOG"
  set +e
  ( main "${m_argv[@]}" "${o_argv[@]}" ) </dev/null >/dev/null 2>"$err_file"
  got_rc=$?
  set -e
  got_sudo=0
  [[ ! -s "$EXCL_MAT_SUDO_LOG" ]] || got_sudo=1
  got_msg=""
  while IFS= read -r l; do
    if [[ -z "$got_msg" ]]; then
      got_msg="$l"
      [[ "$l" == "=> --no-polkit-rule is no longer needed:"* ]] || break
    else
      got_msg="$l"
      break
    fi
  done <"$err_file"
  got_msg="${got_msg//"$cmd_install"/<CMD_INSTALL>}"
  got_msg="${got_msg//"$LOGIN_FILE"/<LOGIN_FILE>}"
  got_msg="${got_msg//"$HOME"/<HOME>}"
  got_msg="${got_msg//"$FIXTURE_TMP"/<TMP>}"
  got_msg="${got_msg//"$REPO_ROOT"/<REPO_ROOT>}"
  got_msg="${got_msg//"UID ${EXCL_MAT_UID}"/UID <UID>}"

  shopt -s dotglob nullglob
  home_entries=("$HOME"/*)
  state_entries=("$XDG_STATE_HOME"/*)
  shopt -u dotglob nullglob
  (( ${#home_entries[@]} == 0 )) || rm -rf -- "${home_entries[@]}"
  (( ${#state_entries[@]} == 0 )) || rm -rf -- "${state_entries[@]}"
}

got_rc=0
got_sudo=0
got_msg=""

if [[ "${LIGHTXDM_REGEN_VERDICTS:-0}" == "1" ]]; then
  if [[ $EUID -eq 0 ]]; then
    echo "Refusing LIGHTXDM_REGEN_VERDICTS=1 as root (verdicts must be generated as a non-root user)"
    exit 1
  fi
  header_line=""
  IFS= read -r header_line <"$EXCL_MAT_FIXTURE" || true
  if [[ "$header_line" != \#* ]]; then
    echo "missing header line in verdict fixture: $EXCL_MAT_FIXTURE"
    exit 1
  fi
  declare -a regen_modes=()
  declare -A seen_regen_modes=()
  declare -A seen_regen_mode_flags=()
  while IFS=$'\t' read -r mode_str _ || [[ -n "$mode_str" ]]; do
    [[ -z "$mode_str" || "$mode_str" == \#* ]] && continue
    if [[ -z "${seen_regen_modes[$mode_str]+x}" ]]; then
      seen_regen_modes["$mode_str"]=1
      seen_regen_mode_flags["${mode_str%% *}"]=1
      regen_modes+=("$mode_str")
    fi
  done <"$EXCL_MAT_FIXTURE"
  for guarded_mode in "${guarded_modes[@]}"; do
    guarded_flag="${guarded_mode%% *}"
    if [[ -z "${seen_regen_mode_flags[$guarded_flag]+x}" ]]; then
      seen_regen_mode_flags["$guarded_flag"]=1
      regen_modes+=("$guarded_mode")
    fi
  done
  if (( ${#regen_modes[@]} == 0 || ${#parsed_opts[@]} == 0 )); then
    printf 'EMPTY_REGEN_INPUT: modes=%d opts=%d\n' "${#regen_modes[@]}" "${#parsed_opts[@]}"
    exit 1
  fi
  tmp_fixture="$FIXTURE_TMP/verdicts.tsv.tmp"
  printf '%s\n' "$header_line" >"$tmp_fixture"
  written=0
  for mode_str in "${regen_modes[@]}"; do
    for opt_str in "${parsed_opts[@]}"; do
      run_verdict_row "$mode_str" "$opt_str"
      printf '%s\t%s\t%s\t%s\t%s\n' "$mode_str" "$opt_str" "$got_rc" "$got_sudo" "$got_msg" >>"$tmp_fixture"
      written=$((written + 1))
    done
  done
  if (( written < 700 )); then
    printf 'TOO_FEW_ROWS: written=%d\n' "$written"
    exit 1
  fi
  cat -- "$tmp_fixture" >"$EXCL_MAT_FIXTURE"
  printf 'REGENERATED=%d\n' "$written"
  exit 0
fi

# 3) Walk every saved (mode x option) verdict row and compare rc, sudo, and first refusal line.
declare -A seen_fixture_opts=()
declare -A seen_fixture_modes=()
declare -A seen_mode_texts=() seen_pairs=()
checked=0
mismatches=0
while IFS=$'\t' read -r mode_str opt_str exp_rc exp_sudo exp_msg; do
  [[ -z "$mode_str" || "$mode_str" == \#* ]] && continue
  seen_fixture_opts["$opt_str"]=1
  seen_fixture_modes["${mode_str%% *}"]=1
  seen_mode_texts["$mode_str"]=1
  pair="$mode_str"$'\t'"$opt_str"
  if [[ -n "${seen_pairs[$pair]+x}" ]]; then
    printf 'DUPLICATE_FIXTURE_PAIR: %s | %s\n' "$mode_str" "$opt_str"
    exit 1
  fi
  seen_pairs["$pair"]=1
  run_verdict_row "$mode_str" "$opt_str"

  row_ok=1
  if [[ "$got_rc" != "$exp_rc" || "$got_sudo" != "$exp_sudo" || "$got_msg" != "$exp_msg" ]]; then
    row_ok=0
    # When the test suite itself runs as root, accepted non-dry-run combos hit $EUID == 0 guards
    # after passing their allowlist; refused combos must still match byte-for-byte.
    if [[ $EUID -eq 0 && "$got_sudo" -eq 0 &&
      "$exp_msg" != *"cannot be combined"* && "$exp_msg" != *"takes only"* &&
      "$exp_msg" != *"reuses the saved choices"* && "$exp_msg" != *"requires "* &&
      "$got_msg" != *"cannot be combined"* && "$got_msg" != *"takes only"* &&
      "$got_msg" != *"reuses the saved choices"* ]]; then
      row_ok=1
    fi
  fi
  if [[ $row_ok -ne 1 ]]; then
    mismatches=$((mismatches + 1))
    if (( mismatches <= 10 )); then
      printf 'MISMATCH [%s | %s]: expected (rc=%s sudo=%s msg=%s), got (rc=%s sudo=%s msg=%s)\n' \
        "$mode_str" "$opt_str" "$exp_rc" "$exp_sudo" "$exp_msg" "$got_rc" "$got_sudo" "$got_msg"
    fi
  fi
  checked=$((checked + 1))
done <"$EXCL_MAT_FIXTURE"

for parsed_opt in "${parsed_opts[@]}"; do
  if [[ -z "${seen_fixture_opts[$parsed_opt]+x}" ]]; then
    printf 'MISSING_FIXTURE_OPT: %s\n' "$parsed_opt"
    mismatches=$((mismatches + 1))
  fi
done

for guarded_mode in "${guarded_modes[@]}"; do
  guarded_flag="${guarded_mode%% *}"
  if [[ -z "${seen_fixture_modes[$guarded_flag]+x}" ]]; then
    printf 'MISSING_FIXTURE_MODE: %s\n' "$guarded_mode"
    mismatches=$((mismatches + 1))
  fi
done

expected=$(( ${#seen_mode_texts[@]} * ${#seen_fixture_opts[@]} ))
if (( checked != expected )); then
  printf 'MISSING_FIXTURE_PAIR: checked=%d expected=%d\n' "$checked" "$expected"
  mismatches=$((mismatches + 1))
fi

if (( mismatches > 0 )); then
  printf 'TOTAL_MISMATCHES=%d CHECKED=%d\n' "$mismatches" "$checked"
  exit 1
fi
printf 'VERIFIED=%d\n' "$checked"
RUNNER

  set +e
  runner_out="$(
    env -i \
      HOME="$home" \
      USER="testuser" \
      PATH="$bin:/usr/bin:/bin" \
      EXCL_MAT_UID="$caller_uid" \
      EXCL_MAT_SUDO_LOG="$sudo_log" \
      EXCL_MAT_CMD_LOG="$cmd_log" \
      EXCL_MAT_FIXTURE="$fixture" \
      XDG_STATE_HOME="$state" \
      SESSION_ROOT="$sess" \
      PAM_VENDOR_DIR="$root/pam-vendor" \
      MACHINE_OWNER_FILE="$etc/lightxdm/owner-uid" \
      LOGIN_FILE="$etc/pam.d/login" \
      GNOME_SESSION_TYPE_DEST="$etc/lightxdm/gnome-session-type.conf" \
      PAM_KEYRING_STATE="$etc/lightxdm/pam-keyring" \
      PAM_LOGIN_BASE_STATE="$etc/lightxdm/pam-login-base" \
      DM_STATE_FILE="$etc/lightxdm/disabled-display-managers" \
      DISPLAY_MANAGER_LINK="$etc/systemd/system/display-manager.service" \
      SYSTEMD_UNIT_DIRS="$root/systemd-unit-path" \
      AUTOLOGIN_DROPIN_DIR="$etc/getty@tty1.service.d" \
      OVERRIDE_DIR="$etc/getty@tty1.service.d" \
      POLKIT_RULE="$root/49-nopasswd.rules" \
      PACMAN_DB_DIR="$pacdb" \
      PACMAN_LOG_FILE="$root/nonexistent-pacman.log" \
      KBD_MODEL_MAP="$root/kbd-model-map" \
      KBD_KEYMAPS_DIR=/nonexistent \
      VCONSOLE_CONF=/nonexistent \
      X11_KEYBOARD_CONF=/nonexistent \
      KXKB_CONF=/nonexistent \
      GSETTINGS_BIN=/nonexistent \
      LIGHT_LOCKER_BIN=/nonexistent \
      XFCE_KEYBOARD_CONF=/nonexistent \
      LXQT_KEYBOARD_CONF=/nonexistent \
      SWAY_CONF=/nonexistent \
      HYPRLAND_CONF=/nonexistent \
      LOCALE_CONF="$etc/locale.conf" \
      NVIDIA_DRM_MODESET=/nonexistent \
      SDDM_CONF_DIRS=/nonexistent \
      SDDM_CONF=/nonexistent \
      LIGHTDM_CONF_DIRS=/nonexistent \
      LIGHTDM_CONF=/nonexistent \
      GDM_CUSTOM_CONF=/nonexistent \
      LXDM_CONF=/nonexistent \
      KERNEL_MODULES_DIR="$root/kernel_modules" \
      SYSTEMD_RUN_DIR="$root/run/systemd" \
      PINENTRY_GNOME_BIN=/nonexistent \
      PINENTRY_QT_BIN=/nonexistent \
      PKCHECK_BIN=/nonexistent \
      KERNEL_CMDLINE_FILE="$root/empty-cmdline" \
      FIXTURE_TMP="$root" \
      REPO_ROOT="$REPO_ROOT" \
      LIGHTXDM_REGEN_VERDICTS="${LIGHTXDM_REGEN_VERDICTS:-0}" \
      bash "$runner" 2>&1
  )"
  runner_rc=$?
  set -e
  if [[ "${LIGHTXDM_REGEN_VERDICTS:-0}" == "1" ]]; then
    if [[ $runner_rc -ne 0 || "$runner_out" != "REGENERATED="* ]]; then
      printf '%s\n' "$runner_out"
      return 1
    fi
  elif [[ $runner_rc -ne 0 || "$runner_out" != "VERIFIED="* ]]; then
    printf '%s\n' "$runner_out"
    return 1
  fi
  printf '%s\n' "$runner_out"
)
if excl_verdict_out="$(exclusive_mode_verdicts_case 2>&1)"; then
  if [[ "${LIGHTXDM_REGEN_VERDICTS:-0}" == "1" ]]; then
    pass "install.sh exclusive-mode allowlists regenerated ${excl_verdict_out#REGENERATED=} mode x option verdict rows"
  else
    pass "install.sh exclusive-mode allowlists match all ${excl_verdict_out#VERIFIED=} pre-change mode x option verdicts and refuse unlisted options"
  fi
else
  fail "install.sh exclusive-mode allowlists (output=$excl_verdict_out)"
fi
rm -rf "$TMP_DIR/exclusive_mode_verdicts"

# --- Fail closed on unexpected run_install_mode dispatch results ---
install_mode_dispatch_guard_case() (
  local root="$TMP_DIR/install_mode_dispatch_guard"
  local home="$root/home"
  local state="$root/state"
  local config="$root/config"
  local bin="$root/bin"
  local etc="$root/etc"
  local sess="$root/sess"
  local sentinel_log="$root/sentinels.log"
  local sudo_log="$root/sudo.log"
  local out_file="$root/stdout"
  local err_file="$root/stderr"
  local runner="$root/runner.sh"
  local caller_uid="$EUID"
  local rc=0 err_text="" err_lines=0 sentinel_text="" sudo_text="" out_text=""

  rm -rf -- "$root"
  mkdir -p "$home" "$state/lightxdm" "$config" "$bin" "$etc/pam.d" "$etc/lightxdm" \
    "$etc/systemd/system" "$etc/getty@tty1.service.d" "$sess/usr/lib/security" "$sess/usr/bin" \
    "$root/pacman_db/sync" "$root/pam-vendor" "$root/systemd-unit-path"
  : >"$root/pacman_db/sync/core.db"
  : >"$root/empty-cmdline"
  printf '#%%PAM-1.0\nauth       include      system-local-login\nsession    include      system-local-login\n' >"$etc/pam.d/login"
  printf '%s\n' "$caller_uid" >"$etc/lightxdm/owner-uid"

  cat >"$bin/sudo" <<'EOF'
#!/usr/bin/env bash
printf 'sudo %s\n' "$*" >>"$DISPATCH_SUDO_LOG"
exit 99
EOF
  cat >"$bin/pacman" <<'EOF'
#!/usr/bin/env bash
printf 'pacman %s\n' "$*" >>"$DISPATCH_SENTINEL_LOG"
exit 99
EOF
  cat >"$bin/systemctl" <<'EOF'
#!/usr/bin/env bash
printf 'systemctl %s\n' "$*" >>"$DISPATCH_SENTINEL_LOG"
exit 99
EOF
  cat >"$bin/id" <<'EOF'
#!/usr/bin/env bash
case "${1:-}" in
  -un) echo "testuser" ;;
  -gn) echo "users" ;;
  -nG) echo "users wheel" ;;
  *) echo "${DISPATCH_UID:-1000}" ;;
esac
EOF
  cat >"$bin/getent" <<'EOF'
#!/usr/bin/env bash
printf 'testuser:x:%s:1000::%s:/bin/bash\n' "${DISPATCH_UID:-1000}" "$HOME"
EOF
  chmod +x "$bin/"{sudo,pacman,systemctl,id,getent}

  cat >"$runner" <<'RUNNER'
set -e
source "$REPO_ROOT/install.sh"

run_install_mode() {
  if [[ -n "${DISPATCH_MODE_RC:-}" ]]; then
    mode_rc="$DISPATCH_MODE_RC"
  fi
  if [[ "${DISPATCH_SET_MODE_CMD:-0}" == "1" ]]; then
    mode_cmd=(dispatch_mode_cmd_probe)
  fi
  return "$DISPATCH_RC"
}

dispatch_mode_cmd_probe() {
  false
  printf 'survived-errexit\n'
}

sentinel_fail() {
  printf '%s\n' "$1" >>"$DISPATCH_SENTINEL_LOG"
  return 99
}

plan_install_owner() { sentinel_fail plan_install_owner; }
claim_install_owner() { sentinel_fail claim_install_owner; }
check_root() { sentinel_fail check_root; }
authenticate_sudo() { sentinel_fail authenticate_sudo; }
preview_install() { sentinel_fail preview_install; }
preview_pam_only() { sentinel_fail preview_pam_only; }
resolve_install_desktop() { sentinel_fail resolve_install_desktop; }
apply_install() { sentinel_fail apply_install; }
print_install_summary() { sentinel_fail print_install_summary; }

main --de i3
RUNNER

  run_dispatch_case() {
    local dispatch_rc="$1"
    local dispatch_mode_rc="${2:-}"
    local dispatch_set_mode_cmd="${3:-0}"
    : >"$sentinel_log"
    : >"$sudo_log"
    : >"$out_file"
    : >"$err_file"
    rc=0
    env -i \
      HOME="$home" \
      USER="testuser" \
      PATH="$bin:/usr/bin:/bin" \
      XDG_STATE_HOME="$state" \
      XDG_CONFIG_HOME="$config" \
      LOGIN_FILE="$etc/pam.d/login" \
      MACHINE_OWNER_FILE="$etc/lightxdm/owner-uid" \
      GNOME_SESSION_TYPE_DEST="$etc/lightxdm/gnome-session-type.conf" \
      PAM_KEYRING_STATE="$etc/lightxdm/pam-keyring" \
      PAM_LOGIN_BASE_STATE="$etc/lightxdm/pam-login-base" \
      DM_STATE_FILE="$etc/lightxdm/disabled-display-managers" \
      DISPLAY_MANAGER_LINK="$etc/systemd/system/display-manager.service" \
      SYSTEMD_UNIT_DIRS="$root/systemd-unit-path" \
      AUTOLOGIN_DROPIN_DIR="$etc/getty@tty1.service.d" \
      OVERRIDE_DIR="$etc/getty@tty1.service.d" \
      POLKIT_RULE="$root/49-nopasswd.rules" \
      SESSION_ROOT="$sess" \
      PAM_VENDOR_DIR="$root/pam-vendor" \
      PACMAN_DB_DIR="$root/pacman_db" \
      PACMAN_LOG_FILE="$root/nonexistent-pacman.log" \
      KERNEL_CMDLINE_FILE="$root/empty-cmdline" \
      REPO_ROOT="$REPO_ROOT" \
      DISPATCH_UID="$caller_uid" \
      DISPATCH_SENTINEL_LOG="$sentinel_log" \
      DISPATCH_SUDO_LOG="$sudo_log" \
      DISPATCH_RC="$dispatch_rc" \
      DISPATCH_MODE_RC="$dispatch_mode_rc" \
      DISPATCH_SET_MODE_CMD="$dispatch_set_mode_cmd" \
      bash "$runner" </dev/null >"$out_file" 2>"$err_file" || rc=$?
    out_text="$(cat -- "$out_file")"
    err_text="$(cat -- "$err_file")"
    err_lines="$(wc -l <"$err_file")"
    err_lines="${err_lines//[[:space:]]/}"
    sentinel_text="$(cat -- "$sentinel_log")"
    sudo_text="$(cat -- "$sudo_log")"
  }

  # 1) Unexpected dispatch result 23 fails closed with exit 23, one diagnostic, and zero install-side calls.
  run_dispatch_case 23
  if [[ $rc -ne 23 || -n "$out_text" || $err_lines -ne 1 ||
    "$err_text" != *"ERROR: Unexpected install-mode dispatch result: 23"* ||
    -n "$sentinel_text" || -n "$sudo_text" ]]; then
    printf 'unexpected dispatch 23 failed: rc=%d lines=%d out=[%s] err=[%s] sentinels=[%s] sudo=[%s]\n' \
      "$rc" "$err_lines" "$out_text" "$err_text" "$sentinel_text" "$sudo_text"
    return 1
  fi

  # 2) Result 0 returns mode_rc cleanly, including arbitrary nonzero handled statuses (23) and 0.
  run_dispatch_case 0 23
  if [[ $rc -ne 23 || -n "$out_text" || -n "$err_text" || -n "$sentinel_text" || -n "$sudo_text" ]]; then
    printf 'handled dispatch 0 (mode_rc=23) failed: rc=%d out=[%s] err=[%s] sentinels=[%s] sudo=[%s]\n' \
      "$rc" "$out_text" "$err_text" "$sentinel_text" "$sudo_text"
    return 1
  fi
  run_dispatch_case 0 0
  if [[ $rc -ne 0 || -n "$out_text" || -n "$err_text" || -n "$sentinel_text" || -n "$sudo_text" ]]; then
    printf 'handled dispatch 0 (mode_rc=0) failed: rc=%d out=[%s] err=[%s] sentinels=[%s] sudo=[%s]\n' \
      "$rc" "$out_text" "$err_text" "$sentinel_text" "$sudo_text"
    return 1
  fi

  # 3) Result 1 continues into installation (reaching plan_install_owner sentinel without a dispatch error).
  run_dispatch_case 1
  if [[ $rc -ne 1 || "$sentinel_text" != "plan_install_owner" ||
    "$err_text" == *"Unexpected install-mode dispatch"* || -n "$sudo_text" ]]; then
    printf 'continuation dispatch 1 failed: rc=%d out=[%s] err=[%s] sentinels=[%s] sudo=[%s]\n' \
      "$rc" "$out_text" "$err_text" "$sentinel_text" "$sudo_text"
    return 1
  fi

  # 4) Result 2 keeps mode_cmd in its bare-command errexit context without reaching installation helpers.
  run_dispatch_case 2 "" 1
  if [[ $rc -ne 1 || "$out_text" == *"survived-errexit"* || -n "$err_text" ||
    -n "$sentinel_text" || -n "$sudo_text" ]]; then
    printf 'handoff dispatch 2 failed: rc=%d out=[%s] err=[%s] sentinels=[%s] sudo=[%s]\n' \
      "$rc" "$out_text" "$err_text" "$sentinel_text" "$sudo_text"
    return 1
  fi
)
if dispatch_guard_out="$(install_mode_dispatch_guard_case 2>&1)"; then
  pass "install.sh fails closed on unexpected run_install_mode dispatch results while preserving 0, 1, and 2"
else
  fail "install.sh run_install_mode dispatch guard (output=$dispatch_guard_out)"
fi
rm -rf "$TMP_DIR/install_mode_dispatch_guard"

# --- Write-error exit status for mode_cmd and JSON diagnostic modes (--status, --list-sessions, --check-keyring, --verify-session, --init-template) ---
mode_cmd_write_error_case() (
  local root="$TMP_DIR/mode_cmd_write_errors"
  local home="$root/home"
  local init_home="$root/init_home"
  local init_ok_home="$root/init_ok_home"
  local bin="$root/bin"
  local sess="$root/sess"
  local EMPTY_CMDLINE="$root/empty-cmdline"
  local tool="" tool_path="" mode_flags="" rc=0 ok_rc=0 init_ok_err="" tmpl="" ok_tmpl="" tmpl_exists=0
  local -a args=() stdout_modes=()

  rm -rf -- "$root"
  mkdir -p "$home" "$init_home" "$init_ok_home" "$bin" \
    "$sess/usr/share/xsessions" "$sess/usr/share/wayland-sessions"
  : >"$EMPTY_CMDLINE"
  printf '[Desktop Entry]\nName=Dummy\nExec=bash\n' >"$sess/usr/share/xsessions/dummy.desktop"
  printf '#%%PAM-1.0\nauth       include      system-local-login\nsession    include      system-local-login\n' >"$root/login"

  cat >"$bin/id" <<'EOF'
#!/usr/bin/env bash
case "${1:-}" in
  -un) printf 'testuser\n' ;;
  -nG) printf 'testuser wheel\n' ;;
  *) printf '1000\n' ;;
esac
EOF
  cat >"$bin/getent" <<'EOF'
#!/usr/bin/env bash
[[ "${1:-}" == passwd && "${2:-}" == testuser ]] || exit 2
printf 'testuser:x:1000:1000::%s:/bin/bash\n' "$HOME"
EOF
  for tool in bash env dirname tr readlink cat date rm mkdir grep cut mktemp chmod cp mv sha256sum awk stat sed head tail sort find wc basename; do
    if tool_path="$(PATH="/usr/bin:/bin" command -v "$tool" 2>/dev/null)"; then
      ln -sf -- "$tool_path" "$bin/$tool"
    fi
  done
  if [[ -L "$bin/id" || -L "$bin/getent" ]]; then
    echo "write-error fixture linked a host account tool"
    return 1
  fi
  rm -f -- "$bin/uwsm"
  cat >"$bin/busctl" <<'EOF'
#!/usr/bin/env bash
printf 'v b false\n'
EOF
  chmod +x "$bin/"{id,getent,busctl}

  # 1) --status --json, --list-sessions [--json], --check-keyring gnome --json and --verify-session --json
  # exit non-zero when stdout fails (/dev/full).
  stdout_modes=("--status --json" "--list-sessions" "--list-sessions --json")
  if [[ $EUID -ne 0 ]]; then
    stdout_modes+=("--check-keyring gnome --json" "--verify-session --json")
  fi
  for mode_flags in "${stdout_modes[@]}"; do
    read -r -a args <<<"$mode_flags"
    ok_rc=0
    env -i \
      HOME="$home" \
      USER="testuser" \
      PATH="$bin" \
      KERNEL_CMDLINE_FILE="$EMPTY_CMDLINE" \
      SESSION_ROOT="$sess" \
      LOGIN_FILE="$root/login" \
      GNOME_SESSION_TYPE_DEST="$root/missing-gnome.conf" \
      PAM_KEYRING_STATE="$root/missing-pam-keyring" \
      PAM_LOGIN_BASE_STATE="$root/missing-pam-login-base" \
      DM_STATE_FILE="$root/missing-dm-state" \
      AUTOLOGIN_DROPIN_DIR="$root/missing-getty.d" \
      bash "$REPO_ROOT/install.sh" "${args[@]}" </dev/null >"$root/ok.out" 2>/dev/null || ok_rc=$?
    if [[ $ok_rc -ne 0 || ! -s "$root/ok.out" ]]; then
      printf 'control failed for %s: rc=%d\n' "$mode_flags" "$ok_rc"
      return 1
    fi
    if [[ "$mode_flags" == "--status --json" ]]; then
      if ! grep -Fq '"login_shell": "/bin/bash"' "$root/ok.out" ||
        ! grep -Fq '"autostart_skipped_this_boot": false' "$root/ok.out"; then
        echo "status control did not report the fixture login shell and boot settings"
        return 1
      fi
    fi
    rc=0
    env -i \
      HOME="$home" \
      USER="testuser" \
      PATH="$bin" \
      KERNEL_CMDLINE_FILE="$EMPTY_CMDLINE" \
      SESSION_ROOT="$sess" \
      LOGIN_FILE="$root/login" \
      GNOME_SESSION_TYPE_DEST="$root/missing-gnome.conf" \
      PAM_KEYRING_STATE="$root/missing-pam-keyring" \
      PAM_LOGIN_BASE_STATE="$root/missing-pam-login-base" \
      DM_STATE_FILE="$root/missing-dm-state" \
      AUTOLOGIN_DROPIN_DIR="$root/missing-getty.d" \
      bash "$REPO_ROOT/install.sh" "${args[@]}" </dev/null >/dev/full 2>/dev/null || rc=$?
    if [[ $rc -eq 0 ]]; then
      printf '%s exited 0 with stdout on /dev/full\n' "$mode_flags"
      return 1
    fi
  done

  # 2) --init-template --de <custom id> --wayland --uwsm logs a missing-uwsm warning before writing
  # the template; with stderr on /dev/full it must exit non-zero and leave no template file.
  if [[ $EUID -ne 0 ]]; then
    ok_tmpl="$init_ok_home/.config/lightxdm/.wayland-session-customwl"
    ok_rc=0
    env -i \
      HOME="$init_ok_home" \
      USER="testuser" \
      PATH="$bin" \
      bash "$REPO_ROOT/install.sh" --init-template --de customwl --wayland --uwsm </dev/null >/dev/null 2>"$root/init_ok.err" || ok_rc=$?
    init_ok_err="$(cat -- "$root/init_ok.err" 2>/dev/null || true)"
    tmpl_exists=0
    [[ ! -f "$ok_tmpl" ]] || tmpl_exists=1
    if [[ $ok_rc -ne 0 || $tmpl_exists -ne 1 || "$init_ok_err" != *"Warning: uwsm is not on PATH"* ]]; then
      printf 'init-template control failed: rc=%d exists=%d err=[%s]\n' "$ok_rc" "$tmpl_exists" "$init_ok_err"
      return 1
    fi

    tmpl="$init_home/.config/lightxdm/.wayland-session-customwl"
    rc=0
    env -i \
      HOME="$init_home" \
      USER="testuser" \
      PATH="$bin" \
      bash "$REPO_ROOT/install.sh" --init-template --de customwl --wayland --uwsm </dev/null >/dev/null 2>/dev/full || rc=$?
    tmpl_exists=0
    if [[ -e "$tmpl" || -L "$tmpl" ]]; then
      tmpl_exists=1
    fi
    if [[ $rc -eq 0 || $tmpl_exists -ne 0 ]]; then
      printf 'init-template /dev/full failed: rc=%d exists=%d\n' "$rc" "$tmpl_exists"
      return 1
    fi
  fi
)
if [[ ! -w /dev/full ]]; then
  skip "install.sh mode_cmd write-error exit status (/dev/full unavailable)"
elif mode_cmd_err_out="$(mode_cmd_write_error_case 2>&1)"; then
  pass "install.sh --status --json, --list-sessions [--json], --check-keyring --json, --verify-session --json, and --init-template exit non-zero on write errors without partial template writes"
else
  fail "install.sh mode_cmd write-error exit status (output=$mode_cmd_err_out)"
fi
rm -rf "$TMP_DIR/mode_cmd_write_errors"

# --- --update: a stderr write error aborts before sudo -v (install_main's errexit-sensitive hand-off) ---
update_sudo_write_error_case() (
  local root="$TMP_DIR/update_sudo_write_errors"
  local state="$root/home/.local/state/lightxdm"
  local label="" before="" rc=0
  local -a labels=()

  rm -rf -- "$root"
  mkdir -p "$state" "$root/pam" "$root/bin"
  printf 'de=i3\nno_packages=1\nno_keyring=1\n' >"$state/install-choices"
  printf 'auth       include      system-local-login\n' >"$root/pam/login"
  chmod 000 "$root/pam/login"
  cat >"$root/bin/sudo" <<EOF
#!/usr/bin/env bash
printf '%s\n' "\$*" >>"$root/sudo.log"
exit 1
EOF
  chmod +x "$root/bin/sudo"

  update_run() {
    env -u SHELLOPTS -u SUDO_USER HOME="$root/home" PATH="$root/bin:$PATH" LOGIN_FILE="$root/pam/login" \
      PAM_KEYRING_STATE="$root/pam/missing-keyring" PAM_LOGIN_BASE_STATE="$root/pam/missing-login-base" \
      bash "$REPO_ROOT/install.sh" --update </dev/null >/dev/null
  }
  fixture_snapshot() {
    find "$root/home" "$root/pam" -printf "%P %m %s %T@\n" | LC_ALL=C sort
  }

  # a) Control: stderr writable, so the probe logs and calls the failing sudo -v stub.
  : >"$root/sudo.log"
  before="$(fixture_snapshot)"
  rc=0
  update_run 2>"$root/ok.err" || rc=$?
  if [[ $rc -ne 1 ]] || ! grep -qx -- '-v' "$root/sudo.log" ||
    ! grep -Fq "Requesting sudo credentials upfront (sudo -v)..." "$root/ok.err" ||
    ! grep -Fq "Failed to authenticate with sudo" "$root/ok.err"; then
    printf 'update control did not reach sudo -v: rc=%d sudo=[%s] err=[%s]\n' "$rc" "$(cat -- "$root/sudo.log")" "$(cat -- "$root/ok.err")"
    return 1
  fi
  if [[ "$(fixture_snapshot)" != "$before" ]]; then
    echo "--update changed the fixture with stderr writable"
    return 1
  fi

  # b) stderr on /dev/full and c) stderr closed: the probe's first log line fails, so sudo -v never runs.
  [[ ! -w /dev/full ]] || labels+=("on /dev/full")
  labels+=("closed")
  for label in "${labels[@]}"; do
    : >"$root/sudo.log"
    before="$(fixture_snapshot)"
    rc=0
    if [[ "$label" == closed ]]; then
      update_run 2>&- || rc=$?
    else
      update_run 2>/dev/full || rc=$?
    fi
    if [[ $rc -eq 0 ]]; then
      echo "--update exited 0 with stderr $label"
      return 1
    fi
    if [[ -s "$root/sudo.log" ]]; then
      echo "sudo -v ran with stderr $label"
      return 1
    fi
    if [[ "$(fixture_snapshot)" != "$before" ]]; then
      echo "--update changed the fixture with stderr $label"
      return 1
    fi
  done
)
if [[ $EUID -eq 0 ]]; then
  skip "install.sh --update stderr write-error before sudo -v (needs a non-root user)"
elif update_sudo_out="$(update_sudo_write_error_case 2>&1)"; then
  pass "install.sh --update aborts before sudo -v when stderr is closed or on /dev/full and changes no fixture file"
else
  fail "install.sh --update stderr write-error before sudo -v (output=$update_sudo_out)"
fi
[[ ! -e "$TMP_DIR/update_sudo_write_errors/pam/login" ]] || chmod 600 "$TMP_DIR/update_sudo_write_errors/pam/login"
rm -rf "$TMP_DIR/update_sudo_write_errors"

# --- authenticate_sudo: a stderr write error stops before sudo -v even under || (run_fix, run_login_mode) ---
auth_sudo_write_error_case() (
  local root="$TMP_DIR/auth_sudo_write_errors"
  local label="" n="" want="" rc=0
  local -a labels=()

  rm -rf -- "$root"
  mkdir -p "$root/bin"
  cat >"$root/bin/sudo" <<EOF
#!/usr/bin/env bash
printf '%s\n' "\$*" >>"$root/sudo.log"
exit 1
EOF
  chmod +x "$root/bin/sudo"

  # The call sits under || so errexit is off inside it, as in run_fix and run_login_mode; f gets the
  # script arguments so its $2 and $3 are the fixture root and the non-interactive flag.
  auth_run() {
    env -u SHELLOPTS PATH="$root/bin:$PATH" bash -c \
      'source "$1/install.sh"; f() { authenticate_sudo "$3" testuser; echo continued >>"$2/continued"; }; f "$@" || :' \
      _ "$REPO_ROOT" "$root" "$1" </dev/null >/dev/null
  }

  [[ ! -w /dev/full ]] || labels+=("on /dev/full")
  labels+=("closed")
  for n in 0 1; do
    want="-v"
    [[ $n -eq 0 ]] || want="-n -v"
    # a) Control: stderr writable, so the probe logs and calls the failing sudo -v stub.
    : >"$root/sudo.log"
    rm -f -- "$root/continued"
    rc=0
    auth_run "$n" 2>"$root/ok.err" || rc=$?
    if [[ $rc -ne 1 ]] || ! grep -qxF -- "$want" "$root/sudo.log" || [[ -e "$root/continued" ]]; then
      printf 'non_interactive=%s control did not stop at sudo %s: rc=%d sudo=[%s] err=[%s]\n' "$n" "$want" "$rc" "$(cat -- "$root/sudo.log")" "$(cat -- "$root/ok.err")"
      return 1
    fi
    # b) stderr on /dev/full and c) stderr closed: the first log line fails, so sudo -v never runs.
    for label in "${labels[@]}"; do
      : >"$root/sudo.log"
      rm -f -- "$root/continued"
      rc=0
      if [[ "$label" == closed ]]; then
        auth_run "$n" 2>&- || rc=$?
      else
        auth_run "$n" 2>/dev/full || rc=$?
      fi
      if [[ $rc -eq 0 || -s "$root/sudo.log" || -e "$root/continued" ]]; then
        printf 'non_interactive=%s stderr %s: rc=%d sudo=[%s] continued=%s\n' "$n" "$label" "$rc" "$(cat -- "$root/sudo.log")" "$([[ -e "$root/continued" ]] && echo yes || echo no)"
        return 1
      fi
    done
  done
)
if [[ $EUID -eq 0 ]]; then
  skip "authenticate_sudo stderr write-error before sudo -v (needs a non-root user)"
elif auth_sudo_out="$(auth_sudo_write_error_case 2>&1)"; then
  pass "authenticate_sudo stops before sudo -v when stderr is closed or on /dev/full, even under ||"
else
  fail "authenticate_sudo stderr write-error before sudo -v: $auth_sudo_out"
fi
rm -rf "$TMP_DIR/auth_sudo_write_errors"

# --- Uninstall preview: missing-login residual keyring warning, checked producer/comparison failures, and normal controls ---
uninstall_pam_preview_checked_plan_case() (
  local root="$TMP_DIR/uninstall_pam_preview_checked"
  local real_grep="" real_sed="" real_cat=""
  local login_state="" case_dir="" dry_out="" dry_rc=0 json_out="" json_rc=0
  local fail_kind="" fail_mode="" fail_dir="" fail_bin="" fail_expect=""
  local -a fail_args=()
  local ctrl_dir="" leg_backup=""

  rm -rf -- "$root"
  mkdir -p "$root/bin" "$root/owner"
  chmod 755 "$root/owner"
  printf '%s\n' "$((EUID == 0 ? 1000 : EUID))" >"$root/owner/owner-uid"
  chmod 644 "$root/owner/owner-uid"
  real_grep="$(PATH="/usr/bin:/bin" command -v grep)"
  real_sed="$(PATH="/usr/bin:/bin" command -v sed)"
  real_cat="$(PATH="/usr/bin:/bin" command -v cat)"

  cat >"$root/bin/sudo" <<'EOF'
#!/usr/bin/env bash
echo "sudo should not be called by --dry-run" >&2
exit 99
EOF
  chmod +x "$root/bin/sudo"

  run_preview() {
    local d="$1" extra_bin="$2" err_file="$3"
    shift 3
    env -u SUDO_USER -u SUDO_UID -u ZDOTDIR -u XDG_CONFIG_HOME -u XDG_STATE_HOME \
      HOME="$d/home" TARGET_HOME="$d/home" \
      PATH="${extra_bin:+$extra_bin:}$root/bin:$STUB_BIN:$PATH" \
      MACHINE_OWNER_FILE="$root/owner/owner-uid" \
      LOGIN_FILE="$d/login" \
      GNOME_SESSION_TYPE_DEST="$d/gnome-session-type.conf" \
      PAM_KEYRING_STATE="$d/pam-keyring" \
      PAM_LOGIN_BASE_STATE="$d/pam-login-base" \
      OVERRIDE_DIR="$d/getty.d" \
      POLKIT_RULE="$d/49-nopasswd.rules" \
      DM_STATE_FILE="$d/dm-state" \
      DISPLAY_MANAGER_LINK="$d/no-dm-link" \
      bash "$REPO_ROOT/uninstall.sh" "$@" 2>"$err_file"
  }

  # 1) Restoring a missing or dangling login from a valid backup with an independent auth rule
  #    and an original keyring rule reports residual_keyring_warning=true in --keyring-only preview.
  for login_state in missing dangling; do
    case_dir="$root/missing_kr_$login_state"
    mkdir -p "$case_dir/home" "$case_dir/getty.d"
    printf '%s\n' \
      '#%PAM-1.0' \
      'auth       include      system-local-login' \
      "$PAM_KWALLET_AUTH" \
      'session    include      system-local-login' >"$case_dir/login.lightxdm.bak"
    if [[ "$login_state" == dangling ]]; then
      ln -s "$case_dir/nonexistent_target" "$case_dir/login"
    fi
    printf 'kwallet\n' >"$case_dir/pam-keyring"

    dry_rc=0
    dry_out="$(run_preview "$case_dir" "" "$case_dir/ko.dry.err" --keyring-only --dry-run)" || dry_rc=$?
    json_rc=0
    json_out="$(run_preview "$case_dir" "" "$case_dir/ko.json.err" --keyring-only --dry-run --json)" || json_rc=$?
    if [[ $dry_rc -ne 0 || "$dry_out" != *"Would restore $case_dir/login from backup ($case_dir/login.lightxdm.bak) and remove backup."* ||
      "$dry_out" != *"Would remove $case_dir/pam-keyring."* ||
      "$(<"$case_dir/ko.dry.err")" != *"Warning: $case_dir/login would still configure PAM keyring unlock"* ]]; then
      printf 'missing-login residual prose (%s) failed: rc=%d err=[%s] out=[%s]\n' "$login_state" "$dry_rc" "$(<"$case_dir/ko.dry.err")" "$dry_out"
      return 1
    fi
    if [[ $json_rc -ne 0 || -s "$case_dir/ko.json.err" ]] ||
      ! PYTHONDONTWRITEBYTECODE=1 python3 -B -c '
import json, sys
d = json.loads(sys.argv[1])
assert d["keyring_only"] is True, d
assert d["pam"]["status"] == "restore-from-backup", d
assert d["pam"]["keep_backup"] is False, d
assert d["pam"]["residual_keyring_warning"] is True, d
assert d["pam_keyring_state"]["status"] == "remove", d
assert any("still configure PAM keyring unlock" in w for w in d["warnings"]), d["warnings"]
assert any("Would restore" in a for a in d["actions"]), d["actions"]
' "$json_out"; then
      printf 'missing-login residual json (%s) failed: rc=%d err=[%s] out=[%s]\n' "$login_state" "$json_rc" "$(<"$case_dir/ko.json.err")" "$json_out"
      return 1
    fi

    # Full uninstall preview on the same backup does not set residual_keyring_warning.
    json_rc=0
    json_out="$(run_preview "$case_dir" "" "$case_dir/full.json.err" --dry-run --json)" || json_rc=$?
    if [[ $json_rc -ne 0 || -s "$case_dir/full.json.err" ]] ||
      ! PYTHONDONTWRITEBYTECODE=1 python3 -B -c '
import json, sys
d = json.loads(sys.argv[1])
assert d["keyring_only"] is False, d
assert d["pam"]["status"] == "restore-from-backup", d
assert d["pam"]["residual_keyring_warning"] is False, d
' "$json_out"; then
      printf 'missing-login full json (%s) failed: rc=%d err=[%s] out=[%s]\n' "$login_state" "$json_rc" "$(<"$case_dir/full.json.err")" "$json_out"
      return 1
    fi
  done

  # Control: valid missing-login backup with no keyring rule produces residual_keyring_warning=false.
  case_dir="$root/missing_clean"
  mkdir -p "$case_dir/home" "$case_dir/getty.d"
  printf '%s\n' '#%PAM-1.0' 'auth       include      system-local-login' 'session    include      system-local-login' \
    >"$case_dir/login.lightxdm.bak"
  printf 'gnome\n' >"$case_dir/pam-keyring"
  json_rc=0
  json_out="$(run_preview "$case_dir" "" "$case_dir/clean.json.err" --keyring-only --dry-run --json)" || json_rc=$?
  if [[ $json_rc -ne 0 || -s "$case_dir/clean.json.err" ]] ||
    ! PYTHONDONTWRITEBYTECODE=1 python3 -B -c '
import json, sys
d = json.loads(sys.argv[1])
assert d["pam"]["status"] == "restore-from-backup", d
assert d["pam"]["residual_keyring_warning"] is False, d
assert not any("still configure PAM keyring unlock" in w for w in d["warnings"]), d["warnings"]
' "$json_out"; then
    printf 'missing-login clean json failed: rc=%d err=[%s] out=[%s]\n' "$json_rc" "$(<"$case_dir/clean.json.err")" "$json_out"
    return 1
  fi

  # 2) Failed comparison, stream producer (sed & cat), backup exact-line probe, and backup marker grep
  #    all stop cleanly via preview_pam_needs_review before emitting downstream actions.
  for fail_kind in sha256sum sed-producer cat-producer backup-grep missing-marker-grep; do
    for fail_mode in full keyring-only; do
      fail_dir="$root/fail_${fail_kind}_${fail_mode}"
      fail_bin="$fail_dir/bin"
      mkdir -p "$fail_dir/home/.local/state/lightxdm" "$fail_dir/getty.d" "$fail_bin"
      printf '%s\n' \
        '#%PAM-1.0' \
        'auth       include      system-local-login' \
        "$PAM_KWALLET_AUTH" \
        'session    include      system-local-login' >"$fail_dir/login.lightxdm.bak"
      printf 'XDG_SESSION_TYPE DEFAULT=wayland\n' >"$fail_dir/gnome-session-type.conf"
      printf 'kwallet\n' >"$fail_dir/pam-keyring"
      printf 'base-ok\n' >"$fail_dir/pam-login-base"
      # shellcheck disable=SC2016  # $TERM is literal systemd syntax
      printf '[Service]\nExecStart=\nExecStart=-/usr/bin/agetty --autologin testuser --noclear %%I $TERM\n' \
        >"$fail_dir/getty.d/lightxdm-autologin.conf"
      cp -- "$POLKIT_RULE_SRC" "$fail_dir/49-nopasswd.rules"
      printf 'sddm.service\n' >"$fail_dir/dm-state"
      cp -- "$REPO_ROOT/dotfiles/.bash_profile" "$fail_dir/home/.bash_profile"
      printf '# orig\n' >"$fail_dir/home/.bash_profile.lightxdm.bak"

      if [[ "$fail_kind" == cat-producer ]]; then
        cp -- "$fail_dir/login.lightxdm.bak" "$fail_dir/login"
      elif [[ "$fail_kind" != missing-marker-grep ]]; then
        local gblock=""
        gblock="$(gnome_session_type_block testuser)"
        printf '%s\n%s\n%s\n' \
          "$(cat -- "$fail_dir/login.lightxdm.bak")" \
          "$PAM_KWALLET_SESSION" \
          "${gblock%"$GNOME_SESSION_TYPE_DEST"}$fail_dir/gnome-session-type.conf" >"$fail_dir/login"
      fi

      case "$fail_kind" in
        sha256sum)
          cat >"$fail_bin/sha256sum" <<'EOF'
#!/usr/bin/env bash
exit 2
EOF
          chmod +x "$fail_bin/sha256sum"
          fail_expect="Cannot compare $fail_dir/login against $fail_dir/login.lightxdm.bak"
          ;;
        sed-producer)
          cat >"$fail_bin/sed" <<EOF
#!/usr/bin/env bash
for arg in "\$@"; do
  if [[ "\$arg" == "$fail_dir/login" ]]; then
    exit 1
  fi
done
exec "$real_sed" "\$@"
EOF
          chmod +x "$fail_bin/sed"
          fail_expect="Cannot read $fail_dir/login to compare against $fail_dir/login.lightxdm.bak"
          ;;
        cat-producer)
          cat >"$fail_bin/cat" <<EOF
#!/usr/bin/env bash
for arg in "\$@"; do
  if [[ "\$arg" == "$fail_dir/login" ]]; then
    exit 1
  fi
done
exec "$real_cat" "\$@"
EOF
          chmod +x "$fail_bin/cat"
          fail_expect="Cannot read $fail_dir/login to compare against $fail_dir/login.lightxdm.bak"
          ;;
        backup-grep)
          cat >"$fail_bin/grep" <<EOF
#!/usr/bin/env bash
for arg in "\$@"; do
  if [[ "\$arg" == "$fail_dir/login.lightxdm.bak" ]]; then
    exit 2
  fi
done
exec "$real_grep" "\$@"
EOF
          chmod +x "$fail_bin/grep"
          fail_expect="Cannot check $fail_dir/login.lightxdm.bak for lightXDM keyring PAM lines"
          ;;
        missing-marker-grep)
          cat >"$fail_bin/grep" <<EOF
#!/usr/bin/env bash
for arg in "\$@"; do
  if [[ "\$arg" == "$fail_dir/login.lightxdm.bak" ]]; then
    exit 2
  fi
done
exec "$real_grep" "\$@"
EOF
          chmod +x "$fail_bin/grep"
          fail_expect="Cannot check $fail_dir/login.lightxdm.bak for the GNOME PAM marker"
          ;;
      esac

      fail_args=()
      [[ "$fail_mode" == full ]] || fail_args=(--keyring-only)
      dry_rc=0
      dry_out="$(run_preview "$fail_dir" "$fail_bin" "$fail_dir/dry.err" "${fail_args[@]}" --dry-run)" || dry_rc=$?
      json_rc=0
      json_out="$(run_preview "$fail_dir" "$fail_bin" "$fail_dir/json.err" "${fail_args[@]}" --dry-run --json)" || json_rc=$?
      if [[ $dry_rc -ne 0 || "$(<"$fail_dir/dry.err")" != *"Warning: $fail_expect"*"Review"* || "$dry_out" == *"Would "* ]]; then
        printf '%s/%s dry preview failed: rc=%d err=[%s] out=[%s]\n' "$fail_kind" "$fail_mode" "$dry_rc" "$(<"$fail_dir/dry.err")" "$dry_out"
        return 1
      fi
      if [[ $json_rc -ne 0 || -s "$fail_dir/json.err" ]] ||
        ! PYTHONDONTWRITEBYTECODE=1 python3 -B -c '
import json, sys
d = json.loads(sys.argv[1])
expect = sys.argv[2]
pam = d["pam"]
assert pam["status"] == "needs-review", pam
assert pam["keep_backup"] is True, pam
assert pam["gnome_lines_to_remove"] == 0, pam
assert pam["lightxdm_lines_to_remove"] == 0, pam
assert pam["residual_keyring_warning"] is False, pam
assert d["pam_keyring_state"]["status"] == "kept", d
assert d["actions"] == [], d["actions"]
assert d["dotfiles"] == [] and d["shell_hooks"] == [], d
assert any(expect in w and "Review" in w for w in d["warnings"]), d["warnings"]
kept = "kept-keyring-only" if d["keyring_only"] else "kept"
for key in ("gnome_session_type", "pam_login_base_state", "autologin", "polkit", "display_managers", "state_files"):
    assert d[key]["status"] == kept, (key, d[key])
' "$json_out" "$fail_expect"; then
        printf '%s/%s json preview failed: rc=%d err=[%s] out=[%s]\n' "$fail_kind" "$fail_mode" "$json_rc" "$(<"$fail_dir/json.err")" "$json_out"
        return 1
      fi
    done
  done

  # 3) Normal control: legacy backup without final newline matches after keyring removal.
  ctrl_dir="$root/legacy_nonl"
  mkdir -p "$ctrl_dir/home" "$ctrl_dir/getty.d"
  leg_backup="$ctrl_dir/login.lightxde.bak.1751000000"
  printf '%s\n%s\n%s' '#%PAM-1.0' 'auth       include      system-local-login' 'session    include      system-local-login' >"$leg_backup"
  printf '%s\n%s\n%s\n' "$(cat -- "$leg_backup")" "$PAM_GNOME_KEYRING_AUTH" "$PAM_GNOME_KEYRING_SESSION" >"$ctrl_dir/login"
  printf 'gnome\n' >"$ctrl_dir/pam-keyring"
  json_rc=0
  json_out="$(run_preview "$ctrl_dir" "" "$ctrl_dir/legacy.err" --keyring-only --dry-run --json)" || json_rc=$?
  if [[ $json_rc -ne 0 || -s "$ctrl_dir/legacy.err" ]] ||
    ! PYTHONDONTWRITEBYTECODE=1 python3 -B -c '
import json, sys
d = json.loads(sys.argv[1])
assert d["pam"]["status"] == "restore-from-backup", d
assert d["pam"]["backup_file"] == sys.argv[2], d
assert d["pam"]["keep_backup"] is False, d
assert d["pam"]["lightxdm_lines_to_remove"] == 2, d
assert d["pam"]["residual_keyring_warning"] is False, d
assert d["pam_keyring_state"]["status"] == "remove", d
' "$json_out" "$leg_backup"; then
    printf 'legacy nonl control failed: rc=%d err=[%s] out=[%s]\n' "$json_rc" "$(<"$ctrl_dir/legacy.err")" "$json_out"
    return 1
  fi
)
if un_pam_prev_out="$(uninstall_pam_preview_checked_plan_case 2>&1)"; then
  pass "uninstall.sh --dry-run [--json] checks PAM probes/producers separately, stops before downstream actions, and warns on residual keyring when restoring missing login"
else
  fail "uninstall.sh PAM preview checked plan: $un_pam_prev_out"
fi
rm -rf -- "$TMP_DIR/uninstall_pam_preview_checked"

# A command started in a folder that is gone says so once, not again for every shell that it starts.
lost_folder_case() (
  local tree="$TMP_DIR/lost-tree" row="" command="" out="" want="" rc=0 argv=()
  export HOME="$TMP_DIR/lost-home" LIGHTXDM_DIR="$REPO_ROOT"
  mkdir "$HOME" "$tree"
  ln -s -- "$REPO_ROOT"/* "$tree/"
  printf '[Desktop Entry]\nType=Application\nName=lost\nExec=/usr/bin/true\n' | tee "$TMP_DIR/lost.desktop" >"$tree/lost.desktop"
  # Run the command in a folder of the program that is gone. It has to end with status $want and name the folder once.
  in_lost_folder() {
    mkdir "$tree/gone"
    rc=0
    out="$(cd "$tree/gone" && rmdir "$tree/gone" && bash "$@" 2>&1)" || rc=$?
    [[ $rc -eq $want && "$(grep -c getcwd <<<"$out")" -eq 1 && "$out" == *$'\n'* ]] || { echo "$*: rc=$rc out=$out"; exit 1; }
  }
  for row in "0 bin/lightxdm-install --status" "1 bin/lightxdm-update --no-such-option" "0 bin/lightxdm-uninstall --help" \
    "0 bin/lightxdm-autologin --help" "0 install.sh --status" "0 uninstall.sh --help" "0 enable-autologin.sh --help"; do
    read -r -a argv <<<"$row"
    want="${argv[0]}"
    in_lost_folder "$REPO_ROOT/${argv[1]}" "${argv[2]}"
    [[ "${argv[1]}" == bin/* ]] || in_lost_folder "../${argv[1]}" "${argv[2]}"
  done
  # The shells that a script starts later begin in an empty folder.
  for row in install uninstall enable-autologin; do
    mkdir "$tree/gone"
    # shellcheck disable=SC2016  # Expand the argument in the child shell.
    out="$(cd "$tree/gone" && rmdir "$tree/gone" && bash -c 'source "$1"; pwd -P; echo "$SCRIPT_DIR"' _ "../$row.sh" 2>/dev/null)"
    [[ "$out" == /var/empty$'\n'"$tree" ]] || { echo "folder of $row.sh: $out"; exit 1; }
  done
  # A name that is relative to the folder leads nowhere, and not to a file below / or beside lightXDM.
  want=1
  for row in "${TMP_DIR#/}/lost.desktop" ./lost.desktop; do
    for command in ../install.sh "$REPO_ROOT/bin/lightxdm-install"; do
      LIGHTXDM_DIR="$tree" in_lost_folder "$command" --install-session "$row" --dry-run
      [[ "$out" == *"Cannot read session entry"* ]] || { echo "relative session: $out"; exit 1; }
    done
  done
  want=127
  for row in install update uninstall autologin; do
    LIGHTXDM_DIR="${REPO_ROOT#/}" in_lost_folder "$REPO_ROOT/bin/lightxdm-$row" --status
  done
)
if output="$(lost_folder_case 2>&1)"; then
  pass "every command started in a deleted folder names it once, works and reads no other folder in its place"
else
  fail "a command in a deleted folder: $output"
fi
