#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2025-2026 Eser KUBALI
# SPDX-License-Identifier: GPL-3.0-or-later
# Session prerequisites, package and image updates, PAM state, and rollback paths.
# shellcheck shell=bash source-path=SCRIPTDIR/../..
# shellcheck disable=SC2030,SC2031,SC2034,SC2153,SC2154

# main --no-packages --de plasma stops in check_session_commands before copy_dotfiles when startplasma-wayland is missing
wl_incomplete_root="$wl_chk_dir/incomplete_root"
mkdir -p "$wl_incomplete_root/usr/lib"
printf '#!/bin/bash\nexit 0\n' >"$wl_incomplete_root/usr/lib/plasma-dbus-run-session-if-needed"
chmod 755 "$wl_incomplete_root/usr/lib/plasma-dbus-run-session-if-needed"
: >"$STUB_LOG"
set +e
wl_main_miss_out="$(SESSION_ROOT="$wl_incomplete_root" run_main_with_stubs "$sudo_pw_dir" --no-packages --de plasma 2>&1)"
wl_main_miss_st=$?
set -e
wl_main_miss_log="$(cat "$STUB_LOG")"
if [[ $wl_main_miss_st -ne 0 &&
  "$wl_main_miss_out" == *"Missing command: /usr/bin/startplasma-wayland (normally provided by plasma-workspace). Install plasma-desktop and re-run."* &&
  "$wl_main_miss_log" != *"copy_dotfiles"* ]]; then
  pass "main --no-packages --de plasma stops before copy_dotfiles when a Wayland session command is missing"
else
  fail "main plasma missing session command (status=$wl_main_miss_st, log=$wl_main_miss_log, output=$wl_main_miss_out)"
fi

# Case 77: X11 copy_dotfiles preserves ~/.wayland-session for uninstall and removes it from the startup path
wl_switch_dir="$TMP_DIR/wayland_to_x11"

# 77a: bundled lightXDM ~/.wayland-session without backup -> removed cleanly
wl_sw_bundled="$wl_switch_dir/home_bundled"
mkdir -p "$wl_sw_bundled"
(
  export HOME="$wl_sw_bundled"
  export USER="testuser"
  copy_dotfiles "plasma" 2>/dev/null
)
wl_sw_bundled_out="$(
  export HOME="$wl_sw_bundled"
  export USER="testuser"
  copy_dotfiles "xfce" 2>&1
)"
if [[ ! -e "$wl_sw_bundled/.wayland-session" && ! -L "$wl_sw_bundled/.wayland-session" &&
  -f "$wl_sw_bundled/.wayland-session.lightxdm.absent" &&
  ! -e "$wl_sw_bundled/.wayland-session.lightxdm.bak" &&
  ! -e "$wl_sw_bundled/.wayland-session.lightxdm-edited" &&
  -x "$wl_sw_bundled/.xinitrc" &&
  "$wl_sw_bundled_out" != *"WARNING:"* ]]; then
  pass "copy_dotfiles xfce removes a bundled lightXDM ~/.wayland-session and keeps its .absent marker for uninstall"
else
  fail "copy_dotfiles xfce after bundled plasma (output=$wl_sw_bundled_out)"
fi

# 77a: an X11 install into a home without ~/.wayland-session leaves no Wayland marker behind
wl_sw_plain="$wl_switch_dir/home_x11_only"
mkdir -p "$wl_sw_plain"
(
  export HOME="$wl_sw_plain"
  export USER="testuser"
  copy_dotfiles "xfce" 2>/dev/null
)
if [[ -x "$wl_sw_plain/.xinitrc" && ! -e "$wl_sw_plain/.wayland-session" &&
  ! -e "$wl_sw_plain/.wayland-session.lightxdm.absent" && ! -e "$wl_sw_plain/.wayland-session.lightxdm.bak" ]]; then
  pass "copy_dotfiles xfce in an X11-only home creates no .wayland-session marker or backup"
else
  fail "copy_dotfiles xfce X11-only home left Wayland files ($(compgen -G "$wl_sw_plain/.wayland-session*" | tr '\n' ' '))"
fi

# 77b: a user Wayland template is removed while the original backup stays intact for uninstall
wl_sw_bak="$wl_switch_dir/home_with_bak"
mkdir -p "$wl_sw_bak/.config/lightxdm"
printf '#!/bin/bash\nexec custom-user-compositor\n' >"$wl_sw_bak/.wayland-session"
chmod 755 "$wl_sw_bak/.wayland-session"
cp "$wl_sw_bak/.wayland-session" "$wl_sw_bak/wayland.expected"
printf '#!/bin/bash\n# custom plasma override\nexec /usr/lib/plasma-dbus-run-session-if-needed /usr/bin/startplasma-wayland\n' >"$wl_sw_bak/.config/lightxdm/.wayland-session-plasma"
chmod 755 "$wl_sw_bak/.config/lightxdm/.wayland-session-plasma"
(
  export HOME="$wl_sw_bak"
  export USER="testuser"
  copy_dotfiles "plasma" 2>/dev/null
)
wl_sw_bak_out="$(
  export HOME="$wl_sw_bak"
  export USER="testuser"
  copy_dotfiles "i3" 2>&1
)"
if [[ ! -e "$wl_sw_bak/.wayland-session" && ! -L "$wl_sw_bak/.wayland-session" &&
  -f "$wl_sw_bak/.wayland-session.lightxdm.bak" &&
  ! -e "$wl_sw_bak/.wayland-session.lightxdm.absent" &&
  ! -e "$wl_sw_bak/.wayland-session.lightxdm-edited" &&
  -x "$wl_sw_bak/.xinitrc" &&
  "$wl_sw_bak_out" != *"WARNING:"* ]] &&
  cmp -s "$wl_sw_bak/wayland.expected" "$wl_sw_bak/.wayland-session.lightxdm.bak"; then
  pass "copy_dotfiles i3 removes the user-template Wayland session and keeps the original backup byte-identical"
else
  fail "copy_dotfiles i3 preserves wayland backup (output=$wl_sw_bak_out)"
fi

# 77c: foreign regular files and symlinks are backed up and removed from the startup path
for wl_foreign_kind in regular symlink; do
  wl_sw_foreign="$wl_switch_dir/home_foreign_$wl_foreign_kind"
  mkdir -p "$wl_sw_foreign"
  if [[ "$wl_foreign_kind" == regular ]]; then
    printf '#!/bin/bash\nexec sway\n' >"$wl_sw_foreign/.wayland-session"
    chmod 755 "$wl_sw_foreign/.wayland-session"
  else
    # Link to a temp copy, so a write through the link cannot reach the checkout and 77e's cmp sees it.
    cp "$REPO_ROOT/dotfiles/.wayland-session-plasma" "$wl_switch_dir/plasma-target"
    ln -s "$wl_switch_dir/plasma-target" "$wl_sw_foreign/.wayland-session"
  fi
  cp -L "$wl_sw_foreign/.wayland-session" "$wl_sw_foreign/wayland.expected"
  wl_sw_foreign_out="$(
    export HOME="$wl_sw_foreign"
    export USER="testuser"
    copy_dotfiles "lxqt" 2>&1
  )"
  wl_foreign_intact=0
  if [[ "$wl_foreign_kind" == regular && -f "$wl_sw_foreign/.wayland-session.lightxdm.bak" &&
    ! -L "$wl_sw_foreign/.wayland-session.lightxdm.bak" ]] &&
    cmp -s "$wl_sw_foreign/wayland.expected" "$wl_sw_foreign/.wayland-session.lightxdm.bak"; then
    wl_foreign_intact=1
  elif [[ "$wl_foreign_kind" == symlink && -L "$wl_sw_foreign/.wayland-session.lightxdm.bak" &&
    "$(readlink "$wl_sw_foreign/.wayland-session.lightxdm.bak")" == "$wl_switch_dir/plasma-target" ]]; then
    wl_foreign_intact=1
  fi
  if [[ $wl_foreign_intact -eq 1 && -x "$wl_sw_foreign/.xinitrc" &&
    ! -e "$wl_sw_foreign/.wayland-session" && ! -L "$wl_sw_foreign/.wayland-session" &&
    ! -e "$wl_sw_foreign/.wayland-session.lightxdm.absent" &&
    ! -e "$wl_sw_foreign/.wayland-session.lightxdm-edited" &&
    "$wl_sw_foreign_out" == *"Backing up $wl_sw_foreign/.wayland-session to $wl_sw_foreign/.wayland-session.lightxdm.bak"* &&
    "$wl_sw_foreign_out" != *"WARNING:"* ]]; then
    pass "copy_dotfiles lxqt backs up foreign $wl_foreign_kind ~/.wayland-session and removes it for X11 startup"
  else
    fail "copy_dotfiles lxqt foreign $wl_foreign_kind ~/.wayland-session (intact=$wl_foreign_intact, output=$wl_sw_foreign_out)"
  fi
done

# 77d: post-install edits use preserve_dotfile's numbered save without overwriting the original backup
wl_sw_edited="$wl_switch_dir/home_edited"
mkdir -p "$wl_sw_edited"
printf '#!/bin/bash\nexec river\n' >"$wl_sw_edited/.wayland-session"
chmod 755 "$wl_sw_edited/.wayland-session"
cp "$wl_sw_edited/.wayland-session" "$wl_sw_edited/wayland.expected"
HOME="$wl_sw_edited" copy_dotfiles plasma 2>/dev/null
printf '# post-install edit\n' >>"$wl_sw_edited/.wayland-session"
cp "$wl_sw_edited/.wayland-session" "$wl_sw_edited/edited.expected"
printf '# previous saved edit\n' >"$wl_sw_edited/.wayland-session.lightxdm-edited"
wl_sw_edited_out="$(HOME="$wl_sw_edited" copy_dotfiles xfce 2>&1)"
if [[ ! -e "$wl_sw_edited/.wayland-session" && ! -L "$wl_sw_edited/.wayland-session" &&
  "$(cat "$wl_sw_edited/.wayland-session.lightxdm-edited")" == '# previous saved edit' &&
  "$wl_sw_edited_out" == *"Saving edited $wl_sw_edited/.wayland-session to $wl_sw_edited/.wayland-session.lightxdm-edited.1"* ]] &&
  cmp -s "$wl_sw_edited/wayland.expected" "$wl_sw_edited/.wayland-session.lightxdm.bak" &&
  cmp -s "$wl_sw_edited/edited.expected" "$wl_sw_edited/.wayland-session.lightxdm-edited.1"; then
  pass "copy_dotfiles xfce saves Wayland edits in .lightxdm-edited.1 and keeps the original backup intact"
else
  fail "copy_dotfiles xfce with edited Wayland session (output=$wl_sw_edited_out)"
fi

# 77e: uninstall restores the user's session byte-identically after switching to X11
if [[ $can_unshare -eq 0 ]]; then
  skip "uninstall.sh restores Wayland sessions after X11 installs (unshare -r unavailable)"
else
  for wl_roundtrip_kind in with_bak foreign_regular foreign_symlink edited; do
    wl_roundtrip_home="$wl_switch_dir/home_$wl_roundtrip_kind"
    set +e
    output="$(env TARGET_HOME="$wl_roundtrip_home" LOGIN_FILE="$wl_switch_dir/login" \
      GNOME_SESSION_TYPE_DEST="$wl_switch_dir/gnome-session-type.conf" \
      OVERRIDE_DIR="$wl_switch_dir/getty.d" \
      POLKIT_RULE="$wl_switch_dir/polkit.rules" DM_STATE_FILE="$wl_switch_dir/dm" \
      unshare -r bash "$REPO_ROOT/uninstall.sh" 2>&1)"
    status=$?
    set -e
    wl_restored_type=0
    if [[ "$wl_roundtrip_kind" == foreign_symlink ]]; then
      if [[ -L "$wl_roundtrip_home/.wayland-session" &&
        "$(readlink "$wl_roundtrip_home/.wayland-session")" == "$wl_switch_dir/plasma-target" ]]; then
        wl_restored_type=1
      fi
    elif [[ -f "$wl_roundtrip_home/.wayland-session" && ! -L "$wl_roundtrip_home/.wayland-session" ]]; then
      wl_restored_type=1
    fi
    if [[ $status -eq 0 && $wl_restored_type -eq 1 && -x "$wl_roundtrip_home/.wayland-session" &&
      ! -e "$wl_roundtrip_home/.wayland-session.lightxdm.bak" &&
      ! -L "$wl_roundtrip_home/.wayland-session.lightxdm.bak" &&
      ! -e "$wl_roundtrip_home/.wayland-session.lightxdm.absent" ]] &&
      cmp -s "$wl_roundtrip_home/wayland.expected" "$wl_roundtrip_home/.wayland-session" &&
      { [[ "$wl_roundtrip_kind" != edited ]] ||
        cmp -s "$wl_roundtrip_home/edited.expected" "$wl_roundtrip_home/.wayland-session.lightxdm-edited.1"; }; then
      pass "uninstall.sh restores the original Wayland session byte-identically after X11 ($wl_roundtrip_kind)"
    else
      fail "uninstall.sh Wayland to X11 round trip ($wl_roundtrip_kind, status=$status, output=$output)"
    fi
  done
fi

# 77f: main's X11 auto-start summary agrees with the real dotfiles installed on disk
for wl_previous_session in foreign plasma gnome budgie; do
  wl_summary_home="$wl_switch_dir/summary_$wl_previous_session"
  mkdir -p "$wl_summary_home"
  printf '#!/bin/bash\nexec custom-user-compositor\n' >"$wl_summary_home/.wayland-session"
  chmod 755 "$wl_summary_home/.wayland-session"
  cp "$wl_summary_home/.wayland-session" "$wl_summary_home/wayland.expected"
  if [[ "$wl_previous_session" != foreign ]]; then
    HOME="$wl_summary_home" copy_dotfiles "$wl_previous_session" 2>/dev/null
  fi
  set +e
  output="$(
    export HOME="$wl_summary_home" USER=testuser PATH="$bash_stub_dir:$sudo_pw_dir:$PATH"
    # shellcheck disable=SC2317,SC2329  # overrides are called indirectly through main
    configure_gnome_session_type() { :; }
    # shellcheck disable=SC2317,SC2329
    disable_display_managers() { :; }
    main --de i3 --no-packages --no-keyring --no-polkit-rule 2>&1
  )"
  status=$?
  set -e
  if [[ $status -eq 0 && "$output" == *"- i3 will auto-start on TTY1 for testuser"* &&
    "$output" == *"No need to run 'startx'."* && -x "$wl_summary_home/.xinitrc" &&
    ! -e "$wl_summary_home/.wayland-session" && ! -L "$wl_summary_home/.wayland-session" &&
    ! -x "$wl_summary_home/.wayland-session" ]] &&
    cmp -s "$wl_summary_home/wayland.expected" "$wl_summary_home/.wayland-session.lightxdm.bak"; then
    pass "main reports i3 auto-start with no Wayland session left on the startup path (after $wl_previous_session)"
  else
    fail "main X11 auto-start after $wl_previous_session (status=$status, output=$output)"
  fi
done

# Case 77g: copy_dotfiles logs when a user session template overrides the bundled one
user_tmpl_log_dir="$TMP_DIR/user_template_log"
user_tmpl_custom_home="$user_tmpl_log_dir/home_custom"
mkdir -p "$user_tmpl_custom_home/.config/lightxdm"
cp "$REPO_ROOT/dotfiles/.xinitrc-xfce" "$user_tmpl_custom_home/.config/lightxdm/.xinitrc-xfce"
echo "# user template modification" >>"$user_tmpl_custom_home/.config/lightxdm/.xinitrc-xfce"

user_tmpl_custom_out="$(
  export HOME="$user_tmpl_custom_home"
  export USER="testuser"
  copy_dotfiles "xfce" 2>&1
)"

user_tmpl_fresh_home="$user_tmpl_log_dir/home_fresh"
mkdir -p "$user_tmpl_fresh_home"
user_tmpl_fresh_out="$(
  export HOME="$user_tmpl_fresh_home"
  export USER="testuser"
  copy_dotfiles "xfce" 2>&1
)"

if [[ "$user_tmpl_custom_out" == *"Using your session template $user_tmpl_custom_home/.config/lightxdm/.xinitrc-xfce"* &&
  "$user_tmpl_fresh_out" != *"Using your session template"* ]]; then
  pass "copy_dotfiles logs when using a user session template and stays quiet for bundled templates"
else
  fail "copy_dotfiles session template logging (custom_out=$user_tmpl_custom_out, fresh_out=$user_tmpl_fresh_out)"
fi

# Case 77h: an explicit install drops the pending *.lightxdm-new of each dotfile it rewrites or removes,
# so a later --dotfile-updates accept cannot bring the old desktop's ~/.xinitrc or ~/.wayland-session back.
wl_sw_pending="$wl_switch_dir/home_pending"
mkdir -p "$wl_sw_pending"
HOME="$wl_sw_pending" copy_dotfiles xfce 2>/dev/null
HOME="$wl_sw_pending" copy_dotfiles plasma 2>/dev/null
printf '# my xinitrc edit\n' >>"$wl_sw_pending/.xinitrc"
printf '# my launcher edit\n' >>"$wl_sw_pending/.wayland-session"
cp "$wl_sw_pending/.xinitrc" "$wl_sw_pending/xinitrc.expected"
cp "$wl_sw_pending/.wayland-session" "$wl_sw_pending/wayland.expected"
install -m755 "$REPO_ROOT/dotfiles/.xinitrc-xfce" "$wl_sw_pending/.xinitrc.lightxdm-new"
install -m755 "$REPO_ROOT/dotfiles/.wayland-session-plasma" "$wl_sw_pending/.wayland-session.lightxdm-new"
set +e
wl_sw_pending_out="$(
  export HOME="$wl_sw_pending" USER=testuser PATH="$bash_stub_dir:$sudo_pw_dir:$PATH"
  # shellcheck disable=SC2317,SC2329  # overrides are called indirectly through main
  configure_gnome_session_type() { :; }
  # shellcheck disable=SC2317,SC2329
  disable_display_managers() { :; }
  main --de i3 --no-packages --no-keyring 2>&1
)"
wl_sw_pending_rc=$?
set -e
if [[ $wl_sw_pending_rc -eq 0 && ! -e "$wl_sw_pending/.xinitrc.lightxdm-new" &&
  ! -e "$wl_sw_pending/.wayland-session.lightxdm-new" && ! -e "$wl_sw_pending/.wayland-session" ]] &&
  cmp -s "$wl_sw_pending/.xinitrc" "$REPO_ROOT/dotfiles/.xinitrc-i3" &&
  cmp -s "$wl_sw_pending/xinitrc.expected" "$wl_sw_pending/.xinitrc.lightxdm-edited" &&
  cmp -s "$wl_sw_pending/wayland.expected" "$wl_sw_pending/.wayland-session.lightxdm-edited"; then
  pass "main --de i3 removes the stale .lightxdm-new of the ~/.xinitrc it rewrites and the ~/.wayland-session it removes"
else
  fail "main --de i3 over pending dotfile updates (rc=$wl_sw_pending_rc, files=$(ls -A "$wl_sw_pending"), output=$wl_sw_pending_out)"
fi

# 77h: the pending launcher goes too when the user already deleted ~/.wayland-session, and no marker appears.
wl_sw_pending_only="$wl_switch_dir/home_pending_only"
mkdir -p "$wl_sw_pending_only"
install -m755 "$REPO_ROOT/dotfiles/.wayland-session-plasma" "$wl_sw_pending_only/.wayland-session.lightxdm-new"
set +e
wl_sw_pending_only_out="$(
  export HOME="$wl_sw_pending_only" USER=testuser PATH="$bash_stub_dir:$sudo_pw_dir:$PATH"
  # shellcheck disable=SC2317,SC2329  # overrides are called indirectly through main
  configure_gnome_session_type() { :; }
  # shellcheck disable=SC2317,SC2329
  disable_display_managers() { :; }
  main --de i3 --no-packages --no-keyring 2>&1
)"
wl_sw_pending_only_rc=$?
set -e
if [[ $wl_sw_pending_only_rc -eq 0 && -x "$wl_sw_pending_only/.xinitrc" &&
  ! -e "$wl_sw_pending_only/.wayland-session.lightxdm-new" && ! -e "$wl_sw_pending_only/.wayland-session" &&
  ! -e "$wl_sw_pending_only/.wayland-session.lightxdm.absent" ]]; then
  pass "main --de i3 removes a pending ~/.wayland-session.lightxdm-new whose launcher is already gone, without a marker"
else
  fail "main --de i3 over a lone pending launcher (rc=$wl_sw_pending_only_rc, files=$(ls -A "$wl_sw_pending_only"), output=$wl_sw_pending_only_out)"
fi

# Case 78: main refuses when Wayland template is ~/.wayland-session itself, and backs up a symlink ~/.wayland-session pointing to the template
wl_self_dir="$TMP_DIR/wayland_self_guard"
wl_self_home="$wl_self_dir/home_self"
mkdir -p "$wl_self_home/.config/lightxdm"
cp "$REPO_ROOT/dotfiles/.wayland-session-plasma" "$wl_self_home/.wayland-session"
wl_self_hash="$(sha256sum < "$wl_self_home/.wayland-session")"
ln -s ../../.wayland-session "$wl_self_home/.config/lightxdm/.wayland-session-plasma"
: >"$STUB_LOG"
set +e
wl_self_out="$(HOME="$wl_self_home" run_main_with_stubs "$sudo_pw_dir" --no-packages --de plasma 2>&1)"
wl_self_st=$?
set -e
wl_self_log="$(cat "$STUB_LOG")"
if [[ $wl_self_st -eq 1 && "$wl_self_out" == *"template for plasma is ~/.wayland-session itself"* &&
  ! -L "$wl_self_home/.wayland-session" &&
  "$(sha256sum < "$wl_self_home/.wayland-session")" == "$wl_self_hash" &&
  ! -e "$wl_self_home/.wayland-session.lightxdm.bak" && ! -e "$wl_self_home/.wayland-session.lightxdm.absent" &&
  "$wl_self_log" == "sudo -v" ]]; then
  pass "main rejects a Wayland user template pointing to ~/.wayland-session itself without changing ~/.wayland-session"
else
  fail "main self-guard for ~/.wayland-session (status=$wl_self_st, log=$wl_self_log, output=$wl_self_out)"
fi

wl_self_dry_dir="$wl_self_dir/dry_run"
mkdir -p "$wl_self_dry_dir"
printf '#%%PAM-1.0\n' >"$wl_self_dry_dir/login"
mkdir -p "$wl_self_home/.local/state/lightxdm"
printf 'de=plasma\nno_packages=1\n' >"$wl_self_home/.local/state/lightxdm/install-choices"
set +e
wl_dry_out="$(
  env -u SUDO_USER HOME="$wl_self_home" USER="testuser" PATH="$STUB_BIN:$PATH" \
    LOGIN_FILE="$wl_self_dry_dir/login" bash "$REPO_ROOT/install.sh" --dry-run --no-packages --de plasma 2>&1
)"
wl_dry_st=$?
wl_upd_dry_out="$(
  env -u SUDO_USER HOME="$wl_self_home" USER="testuser" PATH="$STUB_BIN:$PATH" \
    LOGIN_FILE="$wl_self_dry_dir/login" bash "$REPO_ROOT/install.sh" --update --dry-run 2>&1
)"
wl_upd_dry_st=$?
set -e

x11_self_home="$wl_self_dir/home_x11_self"
mkdir -p "$x11_self_home/.config/lightxdm" "$x11_self_home/.local/state/lightxdm"
cp "$REPO_ROOT/dotfiles/.xinitrc-xfce" "$x11_self_home/.xinitrc"
ln -s ../../.xinitrc "$x11_self_home/.config/lightxdm/.xinitrc-xfce"
printf 'de=xfce\nno_packages=1\n' >"$x11_self_home/.local/state/lightxdm/install-choices"
set +e
x11_dry_out="$(
  env -u SUDO_USER HOME="$x11_self_home" USER="testuser" PATH="$STUB_BIN:$PATH" \
    LOGIN_FILE="$wl_self_dry_dir/login" bash "$REPO_ROOT/install.sh" --dry-run --no-packages --de xfce 2>&1
)"
x11_dry_st=$?
x11_upd_dry_out="$(
  env -u SUDO_USER HOME="$x11_self_home" USER="testuser" PATH="$STUB_BIN:$PATH" \
    LOGIN_FILE="$wl_self_dry_dir/login" bash "$REPO_ROOT/install.sh" --update --dry-run 2>&1
)"
x11_upd_dry_st=$?
set -e
rm -rf "$wl_self_home/.local"

if [[ $wl_dry_st -eq 1 && "$wl_dry_out" == *"template for plasma is ~/.wayland-session itself"* &&
  $wl_upd_dry_st -eq 1 && "$wl_upd_dry_out" == *"template for plasma is ~/.wayland-session itself"* &&
  $x11_dry_st -eq 1 && "$x11_dry_out" == *"template for xfce is ~/.xinitrc itself"* &&
  $x11_upd_dry_st -eq 1 && "$x11_upd_dry_out" == *"template for xfce is ~/.xinitrc itself"* ]]; then
  pass "install.sh --dry-run and --update --dry-run reject self-referencing Wayland and X11 session templates"
else
  fail "install.sh --dry-run self-referencing template guard (wl=$wl_dry_st:$wl_dry_out | wl_upd=$wl_upd_dry_st:$wl_upd_dry_out | x11=$x11_dry_st:$x11_dry_out | x11_upd=$x11_upd_dry_st:$x11_upd_dry_out)"
fi

wl_link_home="$wl_self_dir/home_link_to_tmpl"
mkdir -p "$wl_link_home"
ln -s "$REPO_ROOT/dotfiles/.wayland-session-plasma" "$wl_link_home/.wayland-session"
write_stock_login "$wl_self_dir/login"
set +e
wl_link_out="$(
  env -u SHELLOPTS -u SUDO_USER \
    HOME="$wl_link_home" \
    SESSION_ROOT="$SESSION_ROOT" \
    PATH="$sudo_pw_dir:$STUB_BIN:$PATH" \
    USER="testuser" \
    LOGIN_FILE="$wl_self_dir/login" \
    POLKIT_RULE_DEST="$wl_self_dir/polkit" \
    DISPLAY_MANAGER_LINK="$wl_self_dir/display-manager.service" \
    DM_STATE_FILE="$wl_self_dir/state/disabled-display-managers" \
    bash "$REPO_ROOT/install.sh" --no-packages --de plasma 2>&1
)"
wl_link_st=$?
set -e
if [[ $wl_link_st -eq 0 && -x "$wl_link_home/.wayland-session" && ! -L "$wl_link_home/.wayland-session" &&
  -L "$wl_link_home/.wayland-session.lightxdm.bak" &&
  "$(readlink "$wl_link_home/.wayland-session.lightxdm.bak")" == "$REPO_ROOT/dotfiles/.wayland-session-plasma" ]]; then
  pass "install.sh replaces ~/.wayland-session linked to the selected Wayland template and backs up the symlink"
else
  fail "install.sh ~/.wayland-session linked to selected template (status=$wl_link_st, output=$wl_link_out)"
fi

# Case 79: uninstall.sh removes lightXDM ~/.wayland-session, restores backed-up ~/.wayland-session, and keeps foreign ~/.wayland-session
if [[ $can_unshare -eq 0 ]]; then
  skip "uninstall.sh ~/.wayland-session remove/restore/keep handling (unshare -r unavailable)"
else
  wl_u_dir="$TMP_DIR/uninstall_wayland_session"
  wl_u_bundled="$wl_u_dir/home_bundled"
  wl_u_user="$wl_u_dir/home_user_override"
  wl_u_bak="$wl_u_dir/home_bak"
  wl_u_foreign="$wl_u_dir/home_foreign"
  mkdir -p "$wl_u_bundled" "$wl_u_user/.config/lightxdm" "$wl_u_bak" "$wl_u_foreign"

  # Bundled template without markers (legacy / direct copy) and with .absent marker
  cp "$REPO_ROOT/dotfiles/.wayland-session-plasma" "$wl_u_bundled/.wayland-session"
  chmod 755 "$wl_u_bundled/.wayland-session"

  # User override template with .absent marker
  printf '#!/bin/bash\n# user plasma override\nexec /usr/lib/plasma-dbus-run-session-if-needed /usr/bin/startplasma-wayland\n' >"$wl_u_user/.config/lightxdm/.wayland-session-plasma"
  chmod 755 "$wl_u_user/.config/lightxdm/.wayland-session-plasma"
  (
    export HOME="$wl_u_user"
    export USER="testuser"
    copy_dotfiles "plasma" 2>/dev/null
  )

  # Backed-up pre-existing ~/.wayland-session with a post-install edit
  printf '#!/bin/bash\nexec river\n' >"$wl_u_bak/.wayland-session"
  chmod 755 "$wl_u_bak/.wayland-session"
  (
    export HOME="$wl_u_bak"
    export USER="testuser"
    copy_dotfiles "plasma" 2>/dev/null
  )
  echo "# post-install wayland edit" >>"$wl_u_bak/.wayland-session"
  wl_u_expected_edit="$(cat "$wl_u_bak/.wayland-session")"

  # Foreign ~/.wayland-session with no backup/marker
  printf '#!/bin/bash\nexec hyprland\n' >"$wl_u_foreign/.wayland-session"
  chmod 755 "$wl_u_foreign/.wayland-session"

  set +e
  out_wlu_bundled="$(env TARGET_HOME="$wl_u_bundled" LOGIN_FILE="$wl_u_dir/l1" OVERRIDE_DIR="$wl_u_dir/getty.d" POLKIT_RULE="$wl_u_dir/p1" DM_STATE_FILE="$wl_u_dir/d1" unshare -r bash "$REPO_ROOT/uninstall.sh" 2>&1)"
  st_wlu_bundled=$?
  out_wlu_user="$(env TARGET_HOME="$wl_u_user" LOGIN_FILE="$wl_u_dir/l2" OVERRIDE_DIR="$wl_u_dir/getty.d" POLKIT_RULE="$wl_u_dir/p2" DM_STATE_FILE="$wl_u_dir/d2" unshare -r bash "$REPO_ROOT/uninstall.sh" 2>&1)"
  st_wlu_user=$?
  out_wlu_bak1="$(env TARGET_HOME="$wl_u_bak" LOGIN_FILE="$wl_u_dir/l3" OVERRIDE_DIR="$wl_u_dir/getty.d" POLKIT_RULE="$wl_u_dir/p3" DM_STATE_FILE="$wl_u_dir/d3" unshare -r bash "$REPO_ROOT/uninstall.sh" 2>&1)"
  st_wlu_bak1=$?
  out_wlu_bak2="$(env TARGET_HOME="$wl_u_bak" LOGIN_FILE="$wl_u_dir/l3" OVERRIDE_DIR="$wl_u_dir/getty.d" POLKIT_RULE="$wl_u_dir/p3" DM_STATE_FILE="$wl_u_dir/d3" unshare -r bash "$REPO_ROOT/uninstall.sh" 2>&1)"
  st_wlu_bak2=$?
  out_wlu_foreign="$(env TARGET_HOME="$wl_u_foreign" LOGIN_FILE="$wl_u_dir/l4" OVERRIDE_DIR="$wl_u_dir/getty.d" POLKIT_RULE="$wl_u_dir/p4" DM_STATE_FILE="$wl_u_dir/d4" unshare -r bash "$REPO_ROOT/uninstall.sh" 2>&1)"
  st_wlu_foreign=$?
  set -e

  if [[ $st_wlu_bundled -eq 0 && ! -e "$wl_u_bundled/.wayland-session" ]] &&
    [[ $st_wlu_user -eq 0 && ! -e "$wl_u_user/.wayland-session" && ! -e "$wl_u_user/.wayland-session.lightxdm.absent" &&
      -f "$wl_u_user/.config/lightxdm/.wayland-session-plasma" ]] &&
    [[ $st_wlu_bak1 -eq 0 && $st_wlu_bak2 -eq 0 &&
      -f "$wl_u_bak/.wayland-session" && "$(cat "$wl_u_bak/.wayland-session")" == $'#!/bin/bash\nexec river' &&
      ! -e "$wl_u_bak/.wayland-session.lightxdm.bak" &&
      -f "$wl_u_bak/.wayland-session.lightxdm-edited" && "$(cat "$wl_u_bak/.wayland-session.lightxdm-edited")" == "$wl_u_expected_edit" &&
      "$out_wlu_bak2" == *"Keeping $wl_u_bak/.wayland-session"* ]] &&
    [[ $st_wlu_foreign -eq 0 && -f "$wl_u_foreign/.wayland-session" &&
      "$(cat "$wl_u_foreign/.wayland-session")" == $'#!/bin/bash\nexec hyprland' &&
      "$out_wlu_foreign" == *"Keeping $wl_u_foreign/.wayland-session"* ]]; then
    pass "uninstall.sh removes lightXDM ~/.wayland-session, restores backed-up ~/.wayland-session (saving edits), and keeps foreign ~/.wayland-session"
  else
    fail "uninstall.sh ~/.wayland-session handling (b=$st_wlu_bundled:$out_wlu_bundled | u=$st_wlu_user:$out_wlu_user | bak1=$st_wlu_bak1:$out_wlu_bak1 | bak2=$st_wlu_bak2:$out_wlu_bak2 | f=$st_wlu_foreign:$out_wlu_foreign)"
  fi
fi

# Case 79b: uninstall.sh recognizes the GNOME and Budgie Wayland templates without special cases
if [[ $can_unshare -eq 0 ]]; then
  skip "uninstall.sh GNOME and Budgie Wayland templates (unshare -r unavailable)"
else
  for wl_uninstall_de in gnome budgie; do
    for wl_uninstall_mode in bundled installed override; do
      wl_uninstall_home="$TMP_DIR/uninstall_${wl_uninstall_de}_$wl_uninstall_mode"
      mkdir -p "$wl_uninstall_home"
      if [[ "$wl_uninstall_mode" == bundled ]]; then
        cp "$REPO_ROOT/dotfiles/.wayland-session-$wl_uninstall_de" "$wl_uninstall_home/.wayland-session"
      else
        if [[ "$wl_uninstall_mode" == override ]]; then
          mkdir -p "$wl_uninstall_home/.config/lightxdm"
          cp "$REPO_ROOT/dotfiles/.wayland-session-$wl_uninstall_de" "$wl_uninstall_home/.config/lightxdm/.wayland-session-$wl_uninstall_de"
          echo '# user session override' >>"$wl_uninstall_home/.config/lightxdm/.wayland-session-$wl_uninstall_de"
        fi
        HOME="$wl_uninstall_home" copy_dotfiles "$wl_uninstall_de" 2>/dev/null
      fi
      set +e
      output="$(env TARGET_HOME="$wl_uninstall_home" LOGIN_FILE="$TMP_DIR/wl_uninstall_login" \
        OVERRIDE_DIR="$TMP_DIR/wl_uninstall_getty.d" \
        POLKIT_RULE="$TMP_DIR/wl_uninstall_polkit" DM_STATE_FILE="$TMP_DIR/wl_uninstall_dm" \
        unshare -r bash "$REPO_ROOT/uninstall.sh" 2>&1)"
      status=$?
      set -e
      if [[ $status -eq 0 && ! -e "$wl_uninstall_home/.wayland-session" &&
        ! -e "$wl_uninstall_home/.wayland-session.lightxdm.absent" &&
        ! -e "$wl_uninstall_home/.wayland-session.lightxdm-edited" &&
        ! -e "$wl_uninstall_home/.bash_profile" && ! -e "$wl_uninstall_home/.gpg-agent-gnome" ]] &&
        { [[ "$wl_uninstall_mode" != override ]] ||
          [[ -f "$wl_uninstall_home/.config/lightxdm/.wayland-session-$wl_uninstall_de" ]]; }; then
        pass "uninstall.sh removes the $wl_uninstall_mode $wl_uninstall_de Wayland session and its installed dotfiles"
      else
        fail "uninstall.sh $wl_uninstall_de Wayland ($wl_uninstall_mode, status=$status, output=$output)"
      fi
    done
  done
fi

# GNOME needs the session type in PAM before system-local-login reaches pam_systemd.
rm -f "$LOGIN_FILE" "${LOGIN_FILE}.lightxdm.bak" "$GNOME_SESSION_TYPE_DEST"
write_stock_login
cp "$LOGIN_FILE" "$TMP_DIR/gnome-original"
gnome_marker='# lightXDM: GNOME on TTY1 needs a wayland session type (uninstall.sh removes this)'
gnome_user='Test_i.9-user'
cat >"$TMP_DIR/gnome-expected" <<EOF
#%PAM-1.0

auth       requisite    pam_nologin.so
auth       include      system-local-login
account    include      system-local-login
$gnome_marker
session    [success=2 default=ignore] pam_succeed_if.so quiet tty notin tty1:/dev/tty1
session    [success=1 default=ignore] pam_succeed_if.so quiet user != $gnome_user
session    optional   pam_env.so readenv=0 user_readenv=0 conffile=$GNOME_SESSION_TYPE_DEST
session    include      system-local-login
password   include      system-local-login
EOF
configure_gnome_session_type gnome "$gnome_user" 2>/dev/null || fail "configure_gnome_session_type gnome \"$gnome_user\" returned $?"
if cmp -s "$LOGIN_FILE" "$TMP_DIR/gnome-expected" &&
  cmp -s "${LOGIN_FILE}.lightxdm.bak" "$TMP_DIR/gnome-original" &&
  cmp -s "$GNOME_SESSION_TYPE_DEST" "$REPO_ROOT/pam/gnome-session-type.conf" &&
  [[ "$(stat -c %a "$GNOME_SESSION_TYPE_DEST")" == 644 &&
    "$(cat "$GNOME_SESSION_TYPE_DEST")" == $'# '*$'\nXDG_SESSION_TYPE DEFAULT=wayland' &&
    "$(wc -l < "$GNOME_SESSION_TYPE_DEST")" -eq 2 ]]; then
  pass "GNOME installs the exact TTY1 PAM block before the first Arch session line and its mode 644 config"
else
  fail "GNOME PAM block, config, permissions or pristine backup differ from expected"
fi

gnome_stat="$(stat -c '%y %z %i' "$LOGIN_FILE" "${LOGIN_FILE}.lightxdm.bak" "$GNOME_SESSION_TYPE_DEST" 2>&1 || true)"
configure_gnome_session_type gnome "$gnome_user" 2>/dev/null || fail "configure_gnome_session_type gnome \"$gnome_user\" returned $?"
if cmp -s "$LOGIN_FILE" "$TMP_DIR/gnome-expected" &&
  [[ "$gnome_stat" == "$(stat -c '%y %z %i' "$LOGIN_FILE" "${LOGIN_FILE}.lightxdm.bak" "$GNOME_SESSION_TYPE_DEST")" ]]; then
  pass "GNOME session-type configuration is idempotent without rewriting any files"
else
  fail "GNOME session-type configuration rewrites files on a second run"
fi

# Run the public commands as two desktop UIDs and as root on the same fixture.
machine_login_case() (
  local machine="$TMP_DIR/machine-login" first=1001 second=1002 out before file
  local owner="$machine/etc/lightxdm/owner-uid" login="$machine/etc/login" keyring="$machine/etc/lightxdm/pam-keyring"
  local base="$machine/etc/lightxdm/pam-login-base" dm="$machine/etc/lightxdm/disabled-display-managers"
  local gnome_conf="$machine/etc/lightxdm/gnome-session-type.conf" getty="$machine/getty.d"
  local fixture=(env MACHINE_OWNER_FILE="$owner" LOGIN_FILE="$login" PAM_KEYRING_STATE="$keyring" PAM_LOGIN_BASE_STATE="$base"
    DM_STATE_FILE="$dm" GNOME_SESSION_TYPE_DEST="$gnome_conf" OVERRIDE_DIR="$getty" AUTOLOGIN_DROPIN_DIR="$getty"
    POLKIT_RULE="$machine/polkit" DISPLAY_MANAGER_LINK="$machine/display-manager.service" STUB_LOG="$machine/commands")
  local shared=("$owner" "$login" "${login}.lightxdm.bak" "$keyring" "$base" "$gnome_conf" "$getty/lightxdm-autologin.conf" "$dm")
  mkdir -p "$machine"/{bin,etc,first,second}
  export PATH="$machine/bin:$sudo_pw_dir:$PATH"
  cat >"$machine/bin/getent" <<'EOF'
#!/bin/bash
case "$1:$2" in
  passwd:Test_i.9-user | passwd:1001) printf 'Test_i.9-user:x:1001:1001::%s/first:/bin/bash\n' "${0%/bin/*}" ;;
  passwd:another.user | passwd:1002) printf 'another.user:x:1002:1002::%s/second:/bin/bash\n' "${0%/bin/*}" ;;
  *) exit 2 ;;
esac
EOF
  chmod +x "$machine/bin/getent"
  cp "$TMP_DIR/gnome-original" "$login"
  first_install() { "${fixture[@]}" HOME="$machine/first" USER="$gnome_user" unshare --map-user "$first" --map-group "$first" bash "$REPO_ROOT/install.sh" "$@"; }
  second_install() { "${fixture[@]}" HOME="$machine/second" USER=another.user unshare --map-user "$second" --map-group "$second" bash "$REPO_ROOT/install.sh" "$@"; }
  second_uninstall() { "${fixture[@]}" SUDO_UID="$second" SUDO_USER=another.user unshare -r bash "$REPO_ROOT/uninstall.sh" "$@"; }

  out="$(first_install --de gnome --no-packages --dry-run)" || return 1
  [[ "$out" == *"would assign $gnome_user (UID $first)"* && ! -e "$owner" ]] || return 1
  first_install --de gnome --no-packages || return 1
  [[ "$(<"$owner")" == "$first" && "$(stat -c %a "$owner")" == 644 ]] || return 1
  "${fixture[@]}" SUDO_UID="$first" unshare -r bash "$REPO_ROOT/enable-autologin.sh" "$gnome_user" || return 1
  printf 'sddm.service\n' >"$dm"
  sha256sum <"$TMP_DIR/gnome-original" >"$base"
  before="$(sha256sum -- "${shared[@]}")" || return 1
  second_install --de xfce --no-packages || return 1
  printf '# local edit\n' >>"$machine/second/.xinitrc"
  : >"$machine/commands"
  out="$(second_install --update --dry-run 2>&1)" || return 1
  [[ "$out" == *"UID $first ($gnome_user)"* && "$out" == *"skipped for another.user (UID $second)"* &&
    "$out" != *"remove the lightXDM GNOME block"* && ! -e "$machine/second/.xinitrc.lightxdm-new" ]] || return 1
  second_install --update || return 1
  cmp -s "$machine/second/.xinitrc.lightxdm-new" "$REPO_ROOT/dotfiles/.xinitrc-xfce" || return 1
  out="$(second_install --fix --dry-run --de xfce 2>&1)" || return 1
  [[ "$out" == *"UID $first"* && "$out" != *"sudo systemctl"* && "$out" != *"PAM keyring:"* ]] || return 1
  out="$(second_uninstall --dry-run --json)" || return 1
  python3 -c 'import json,sys; d=json.load(sys.stdin); assert d["machine_owner_uid"] == 1001 and d["pam"]["status"] == d["autologin"]["status"] == d["display_managers"]["status"] == "kept"' <<<"$out" || return 1
  second_uninstall || return 1
  [[ ! -e "$machine/second/.xinitrc" && -f "$machine/second/.xinitrc.lightxdm-edited" &&
    ! -e "$machine/second/.local/state/lightxdm/install-choices" && -x "$machine/first/.wayland-session" ]] || return 1

  second_install --pam-only --de gnome && return 1
  second_install --login-mode autologin && return 1
  second_uninstall --keyring-only && return 1
  "${fixture[@]}" SUDO_UID="$second" unshare -r bash "$REPO_ROOT/enable-autologin.sh" --disable && return 1
  "${fixture[@]}" SUDO_UID="$second" unshare -r bash "$REPO_ROOT/enable-autologin.sh" another.user && return 1
  [[ "$(sha256sum -- "${shared[@]}")" == "$before" && ! -s "$machine/commands" ]] || return 1

  # An unsafe record must not authorize even the UID written in it.
  chmod 666 "$owner"
  first_install --pam-only --de xfce && return 1
  chmod 644 "$owner"
  mv "$owner" "$machine/record"
  ln -s "$machine/record" "$owner"
  first_install --pam-only --de xfce && return 1
  rm "$owner"
  printf '%s\n%s\n' "$first" "$second" >"$owner"
  first_install --pam-only --de xfce && return 1
  mv -T "$machine/record" "$owner"
  STUB_OWNER_PATH_UID="$first" first_install --pam-only --de xfce && return 1
  [[ "$(sha256sum -- "${shared[@]}")" == "$before" ]] || return 1

  # An older machine can have several users' home choices and anonymous rollback records.
  rm -- "$owner"
  second_install --de xfce --no-packages || return 1
  [[ ! -e "$owner" ]] && grep -Fq "user != $gnome_user" "$login" || return 1
  "${fixture[@]}" unshare -r bash "$REPO_ROOT/install.sh" --set-owner "$gnome_user" || return 1
  "${fixture[@]}" HOME="$machine/second" unshare --map-user "$second" --map-group "$second" bash "$REPO_ROOT/uninstall.sh" || return 1
  [[ ! -e "$machine/second/.xinitrc" ]] || return 1
  [[ "$(sha256sum -- "${shared[@]}")" == "$before" ]] || return 1

  # An administrator authorizes the replacement of the marked GNOME block.
  "${fixture[@]}" unshare -r bash "$REPO_ROOT/install.sh" --set-owner another.user || return 1
  first_install --pam-only --de xfce && return 1
  second_install --de gnome --no-packages || return 1
  [[ "$(<"$owner")" == "$second" && "$(grep -Fc "$gnome_marker" "$login")" == 1 ]] &&
    grep -Fq 'user != another.user' "$login" && ! grep -Fq "user != $gnome_user" "$login" &&
    cmp -s "${login}.lightxdm.bak" "$TMP_DIR/gnome-original" || return 1

  STUB_SYSTEMCTL_FAIL_UNIT=sddm.service second_uninstall && return 1
  [[ "$(<"$owner")" == "$second" && "$(<"$dm")" == sddm.service ]] || return 1
  second_uninstall || return 1
  for file in "${shared[@]}"; do
    [[ "$file" == "$login" || ! -e "$file" ]] || return 1
  done
  cmp "$login" "$TMP_DIR/gnome-original"
)
if [[ $can_unshare -eq 0 ]]; then
  skip "two-account machine login ownership and GNOME handover (unshare unavailable)"
elif output="$(machine_login_case 2>&1)"; then
  pass "two accounts update and uninstall their homes independently, adopt legacy state and hand over GNOME with the original rollback intact"
else
  fail "two-account machine login ownership and GNOME handover (output=$output)"
fi

# Root-only PAM, getty and Polkit paths must be probed via sudo on live first installs,
# while previews (--dry-run and --guided --dry-run) remain strictly sudo-free.
machine_login_restricted_case() (
  local root="$TMP_DIR/machine-login-restricted" sudo_log="$TMP_DIR/machine-login-restricted/sudo.log"
  local out="" c="" PRIV_RELOCK_DELAY=""
  local guided_missing="plasma-desktop gnome-shell xfce4-session lxqt-session lxde-common mate-session-manager cinnamon budgie-desktop i3-wm"
  mkdir -p "$root/bin" "$root/empty_sess"
  trap 'chmod -R u+rwx -- "$root" 2>/dev/null || true' EXIT

  cat >"$root/bin/getent" <<'EOF'
#!/usr/bin/env bash
case "${1:-}:${2:-}" in
  passwd:testuser | passwd:"$EUID") printf 'testuser:x:%s:%s::%s:/bin/bash\n' "$EUID" "$EUID" "$HOME" ;;
  *) exit 2 ;;
esac
EOF
  cat >"$root/bin/sudo" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"${PRIV_SUDO_LOG:?}"
if [[ "${1:-}" == -n ]]; then
  shift
fi
if [[ "${1:-}" == -v ]]; then
  exit 0
fi
IFS=: read -r -a priv_dirs <<<"${PRIV_DIRS:-}"
IFS=: read -r -a priv_files <<<"${PRIV_FILES:-}"
locked_dirs=()
locked_files=()
overlap_dirs=()
for d in "${priv_dirs[@]}"; do
  if [[ -n "$d" && -d "$d" && ! -L "$d" ]]; then
    if [[ "$(command -p stat -c %a -- "$d")" == 0 ]]; then
      locked_dirs+=("$d")
      chmod 700 -- "$d"
    elif [[ -n "${PRIV_RELOCK_DELAY:-}" ]]; then
      overlap_dirs+=("$d")
    fi
  fi
done
if [[ ${#overlap_dirs[@]} -gt 0 ]]; then
  sleep "$PRIV_RELOCK_DELAY"
  for d in "${overlap_dirs[@]}"; do
    for _ in {1..20}; do
      [[ -d "$d" && ! -L "$d" && "$(command -p stat -c %a -- "$d")" != 0 ]] || break
      sleep 0.02
    done
  done
  printf 'sudo stub: overlapping call while privileged dir unlocked (%s): %s\n' "${overlap_dirs[*]}" "$*" >&2
  exit 1
fi
for f in "${priv_files[@]}"; do
  if [[ -n "$f" && -f "$f" && ! -L "$f" && "$(command -p stat -c %a -- "$f")" == 0 ]]; then
    locked_files+=("$f")
    chmod 600 -- "$f"
  fi
done
"$@"
rc=$?
[[ -z "${PRIV_RELOCK_DELAY:-}" ]] || sleep "$PRIV_RELOCK_DELAY"
for f in "${locked_files[@]}"; do
  if [[ -f "$f" && ! -L "$f" ]]; then
    chmod 000 -- "$f"
  fi
done
for d in "${locked_dirs[@]}"; do
  if [[ -d "$d" && ! -L "$d" ]]; then
    chmod 000 -- "$d"
  fi
done
exit "$rc"
EOF
  chmod +x "$root/bin/getent" "$root/bin/sudo"

  run_case() {
    local dir="$1" pdirs="$2" pfiles="$3"
    shift 3
    : >"$sudo_log"
    env -u SHELLOPTS -u SUDO_USER -u SUDO_UID -u XDG_STATE_HOME -u XDG_CONFIG_HOME -u ZDOTDIR \
      -u XSESSIONS_DIR -u WAYLAND_SESSIONS_DIR -u USER_XSESSIONS_DIR -u USER_WAYLAND_SESSIONS_DIR \
      HOME="$dir/home" USER=testuser PATH="$root/bin:$STUB_BIN:$PATH" \
      PRIV_SUDO_LOG="$sudo_log" PRIV_DIRS="$pdirs" PRIV_FILES="$pfiles" \
      PRIV_RELOCK_DELAY="${PRIV_RELOCK_DELAY:-}" \
      MACHINE_OWNER_FILE="$dir/etc/lightxdm/owner-uid" \
      LOGIN_FILE="$dir/etc/pam.d/login" \
      PAM_KEYRING_STATE="$dir/etc/lightxdm/pam-keyring" \
      PAM_LOGIN_BASE_STATE="$dir/etc/lightxdm/pam-login-base" \
      DM_STATE_FILE="$dir/etc/lightxdm/disabled-display-managers" \
      GNOME_SESSION_TYPE_DEST="$dir/etc/lightxdm/gnome-session-type.conf" \
      AUTOLOGIN_DROPIN_DIR="$dir/getty.d" \
      OVERRIDE_DIR="$dir/getty.d" \
      DISPLAY_MANAGER_LINK="$dir/display-manager.service" \
      POLKIT_RULE="$dir/rules.d/49-nopasswd.rules" \
      bash "$REPO_ROOT/install.sh" "$@"
  }

  # 1. Clean machine with mode-0600 LOGIN_FILE and mode-0700 getty drop-in dir (modeled via 000):
  # --dry-run and --guided --dry-run stay sudo-free, while live first install claims ownership and configures PAM.
  c="$root/clean_file_and_getty"
  mkdir -p "$c/etc/pam.d" "$c/getty.d" "$c/home"
  cp -- "$TMP_DIR/gnome-original" "$c/etc/pam.d/login"
  chmod 000 -- "$c/etc/pam.d/login" "$c/getty.d"

  if ! out="$(run_case "$c" "$c/getty.d" "$c/etc/pam.d/login" --dry-run --de gnome --no-packages 2>&1)"; then
    echo "c1 dry-run failed: $out"
    return 1
  fi
  if [[ -s "$sudo_log" || -e "$c/etc/lightxdm" ]]; then
    echo "c1 dry-run used sudo ($(cat "$sudo_log")) or created etc/lightxdm"
    return 1
  fi
  # The preview shows the shared plan the live run makes after its sudo probe.
  local pending_note="Machine login owner: this install would assign testuser (UID $EUID) if the root-only login paths it cannot read hold no lightXDM state; the live run checks them with sudo first."
  if ! grep -Fxq -- "$pending_note" <<<"$out" || ! grep -q '^PAM keyring:' <<<"$out" ||
    [[ "$out" == *"Shared login configuration is skipped"* ]]; then
    echo "c1 dry-run did not preview the pending claim: $out"
    return 1
  fi
  local login_flag
  for login_flag in --autologin --password-login; do
    if ! out="$(run_case "$c" "$c/getty.d" "$c/etc/pam.d/login" --dry-run --de xfce --no-packages --no-keyring "$login_flag" 2>&1)"; then
      echo "c1 dry-run $login_flag failed: $out"
      return 1
    fi
    if [[ -s "$sudo_log" || -e "$c/etc/lightxdm" ]] || ! grep -Fxq -- "$pending_note" <<<"$out"; then
      echo "c1 dry-run $login_flag used sudo ($(cat "$sudo_log")), created etc/lightxdm or lost the pending claim: $out"
      return 1
    fi
  done

  if ! out="$(printf '4\n\n' | SESSION_ROOT="$root/empty_sess" STUB_PACMAN_MISSING="$guided_missing" \
    run_case "$c" "$c/getty.d" "$c/etc/pam.d/login" --guided --dry-run 2>&1)"; then
    echo "c1 guided dry-run failed: $out"
    return 1
  fi
  if [[ "$out" != *"Guided dry run complete; no changes were made."* || -s "$sudo_log" || -e "$c/etc/lightxdm" ||
    "$out" != *"Step 2 — Login and keyring unlock for xfce:"* || "$out" == *"Skipping login and keyring"* ||
    "$out" != *"Equivalent command: bash $REPO_ROOT/install.sh --de xfce --password-login"$'\n'* ]] ||
    ! grep -Fxq -- "$pending_note" <<<"$out"; then
    echo "c1 guided dry-run used sudo ($(cat "$sudo_log")) or bad output: $out"
    return 1
  fi

  if ! out="$(run_case "$c" "$c/getty.d" "$c/etc/pam.d/login" --de gnome --no-packages 2>&1)"; then
    echo "c1 live failed: $out"
    return 1
  fi
  chmod 644 -- "$c/etc/pam.d/login" "$c/etc/pam.d/login.lightxdm.bak" 2>/dev/null || true
  chmod 755 -- "$c/getty.d"
  if ! { [[ -s "$sudo_log" && -f "$c/etc/lightxdm/owner-uid" && "$(<"$c/etc/lightxdm/owner-uid")" == "$EUID" &&
    "$(command -p stat -c %a -- "$c/etc/lightxdm/owner-uid")" == 644 &&
    "$(<"$c/etc/lightxdm/pam-keyring")" == "gnome" && -f "$c/etc/lightxdm/gnome-session-type.conf" ]] &&
    grep -Fxq -- "$PAM_GNOME_KEYRING_AUTH" "$c/etc/pam.d/login" &&
    grep -Fxq -- "$PAM_GNOME_KEYRING_SESSION" "$c/etc/pam.d/login" &&
    grep -Fxq -- "$gnome_marker" "$c/etc/pam.d/login" &&
    cmp -s "$c/etc/pam.d/login.lightxdm.bak" "$TMP_DIR/gnome-original"; }; then
    echo "c1 live verification failed: $out"
    return 1
  fi

  # 2. Clean machine with unsearchable /etc/pam.d and unsearchable getty.d holding a non-legacy override.conf.
  c="$root/clean_unsearchable_dirs"
  mkdir -p "$c/etc/pam.d" "$c/getty.d" "$c/home"
  cp -- "$TMP_DIR/gnome-original" "$c/etc/pam.d/login"
  printf '[Service]\nTTYVTDisallocate=no\n' >"$c/getty.d/override.conf"
  chmod 000 -- "$c/etc/pam.d/login" "$c/getty.d/override.conf" "$c/etc/pam.d" "$c/getty.d"

  if ! out="$(run_case "$c" "$c/etc/pam.d:$c/getty.d" "$c/etc/pam.d/login:$c/getty.d/override.conf" --dry-run --de xfce --no-packages 2>&1)"; then
    echo "c2 dry-run failed: $out"
    return 1
  fi
  if [[ -s "$sudo_log" || -e "$c/etc/lightxdm" ]]; then
    echo "c2 dry-run used sudo ($(cat "$sudo_log"))"
    return 1
  fi

  if ! out="$(PRIV_RELOCK_DELAY=0.05 run_case "$c" "$c/etc/pam.d:$c/getty.d" "$c/etc/pam.d/login:$c/getty.d/override.conf" --de xfce --no-packages 2>&1)"; then
    echo "c2 live failed: $out"
    return 1
  fi
  chmod 755 -- "$c/etc/pam.d" "$c/getty.d"
  chmod 644 -- "$c/etc/pam.d/login" "$c/etc/pam.d/login.lightxdm.bak" "$c/getty.d/override.conf" 2>/dev/null || true
  if ! { [[ -s "$sudo_log" && -f "$c/etc/lightxdm/owner-uid" && "$(<"$c/etc/lightxdm/owner-uid")" == "$EUID" &&
    "$(<"$c/etc/lightxdm/pam-keyring")" == "gnome" ]] &&
    grep -Fxq -- "$PAM_GNOME_KEYRING_AUTH" "$c/etc/pam.d/login" &&
    grep -Fxq -- "$PAM_GNOME_KEYRING_SESSION" "$c/etc/pam.d/login" &&
    cmp -s "$c/etc/pam.d/login.lightxdm.bak" "$TMP_DIR/gnome-original"; }; then
    echo "c2 live verification failed: $out"
    return 1
  fi

  # 3. Clean machine with pre-existing empty /etc/lightxdm (as left by full uninstall) and restricted LOGIN_FILE/getty.d.
  c="$root/clean_existing_state_dir"
  mkdir -p "$c/etc/lightxdm" "$c/etc/pam.d" "$c/getty.d" "$c/home"
  chmod 755 -- "$c/etc/lightxdm"
  cp -- "$TMP_DIR/gnome-original" "$c/etc/pam.d/login"
  chmod 000 -- "$c/etc/pam.d/login" "$c/getty.d"

  if ! out="$(run_case "$c" "$c/getty.d" "$c/etc/pam.d/login" --de xfce --no-packages 2>&1)"; then
    echo "c3 live failed: $out"
    return 1
  fi
  chmod 755 -- "$c/getty.d"
  chmod 644 -- "$c/etc/pam.d/login" "$c/etc/pam.d/login.lightxdm.bak" 2>/dev/null || true
  if ! { [[ -s "$sudo_log" && -f "$c/etc/lightxdm/owner-uid" && "$(<"$c/etc/lightxdm/owner-uid")" == "$EUID" &&
    "$(<"$c/etc/lightxdm/pam-keyring")" == "gnome" ]] &&
    grep -Fxq -- "$PAM_GNOME_KEYRING_AUTH" "$c/etc/pam.d/login"; }; then
    echo "c3 live verification failed: $out"
    return 1
  fi

  # A sudo-free preview cannot see the root-only state in c4-c7, so it must show the
  # conditional claim, never the unconditional one a clean readable machine gets.
  local claim_note="Machine login owner: this install would assign testuser (UID $EUID)."
  pending_dry_run() {
    local label="$1" dir="$2" pdirs="$3" pfiles="$4"
    shift 4
    if ! out="$(run_case "$dir" "$pdirs" "$pfiles" --dry-run --de xfce --no-packages "$@" 2>&1)"; then
      echo "$label dry-run failed: $out"
      return 1
    fi
    if [[ -s "$sudo_log" || -e "$dir/etc/lightxdm" ]] || ! grep -Fxq -- "$pending_note" <<<"$out" ||
      grep -Fxq -- "$claim_note" <<<"$out"; then
      echo "$label dry-run used sudo ($(cat "$sudo_log")), created etc/lightxdm or did not preview the conditional claim: $out"
      return 1
    fi
  }

  # 4. Existing PAM markers in mode-0600 LOGIN_FILE still block claiming ownership.
  local marker_kind
  for marker_kind in keyring gnome; do
    c="$root/blocked_marker_${marker_kind}"
    mkdir -p "$c/etc/pam.d" "$c/getty.d" "$c/home"
    cp -- "$TMP_DIR/gnome-original" "$c/etc/pam.d/login"
    if [[ "$marker_kind" == keyring ]]; then
      printf '%s\n' "$PAM_GNOME_KEYRING_AUTH" >>"$c/etc/pam.d/login"
    else
      printf '%s\n' "$gnome_marker" >>"$c/etc/pam.d/login"
    fi
    cp -- "$c/etc/pam.d/login" "$c/login.before"
    chmod 000 -- "$c/etc/pam.d/login" "$c/getty.d"

    pending_dry_run "c4 ($marker_kind)" "$c" "$c/getty.d" "$c/etc/pam.d/login" || return 1
    if [[ "$marker_kind" == keyring ]]; then
      pending_dry_run "c4 ($marker_kind) --no-keyring --autologin" "$c" "$c/getty.d" "$c/etc/pam.d/login" \
        --no-keyring --autologin || return 1
    fi
    if ! out="$(run_case "$c" "$c/getty.d" "$c/etc/pam.d/login" --de xfce --no-packages 2>&1)"; then
      echo "c4 ($marker_kind) live failed: $out"
      return 1
    fi
    chmod 755 -- "$c/getty.d"
    chmod 644 -- "$c/etc/pam.d/login"
    if ! { [[ ! -e "$c/etc/lightxdm/owner-uid" && ! -e "$c/etc/lightxdm/pam-keyring" &&
      ! -e "$c/etc/pam.d/login.lightxdm.bak" && "$out" == *"Shared login configuration is skipped"* ]] &&
      cmp -s "$c/etc/pam.d/login" "$c/login.before"; }; then
      echo "c4 ($marker_kind) PAM marker did not block claiming ownership: $out"
      return 1
    fi
  done

  # 5. Existing .lightxdm.bak or .lightxde.bak.* inside unsearchable /etc/pam.d still blocks claiming ownership.
  local bak_kind
  for bak_kind in lightxdm.bak lightxde.bak.1751000000; do
    c="$root/blocked_${bak_kind}"
    mkdir -p "$c/etc/pam.d" "$c/getty.d" "$c/home"
    cp -- "$TMP_DIR/gnome-original" "$c/etc/pam.d/login"
    cp -- "$TMP_DIR/gnome-original" "$c/etc/pam.d/login.${bak_kind}"
    chmod 000 -- "$c/etc/pam.d/login" "$c/etc/pam.d/login.${bak_kind}" "$c/etc/pam.d"

    pending_dry_run "c5 ($bak_kind)" "$c" "$c/etc/pam.d" "$c/etc/pam.d/login:$c/etc/pam.d/login.${bak_kind}" || return 1
    if ! out="$(run_case "$c" "$c/etc/pam.d" "$c/etc/pam.d/login:$c/etc/pam.d/login.${bak_kind}" --de xfce --no-packages 2>&1)"; then
      echo "c5 ($bak_kind) live failed: $out"
      return 1
    fi
    chmod 755 -- "$c/etc/pam.d"
    chmod 644 -- "$c/etc/pam.d/login" "$c/etc/pam.d/login.${bak_kind}"
    if ! { [[ ! -e "$c/etc/lightxdm/owner-uid" && ! -e "$c/etc/lightxdm/pam-keyring" &&
      "$out" == *"Shared login configuration is skipped"* ]] &&
      cmp -s "$c/etc/pam.d/login" "$TMP_DIR/gnome-original"; }; then
      echo "c5 ($bak_kind) backup did not block claiming ownership: $out"
      return 1
    fi
  done

  # 6. Existing legacy autologin override (mode-0600 or inside mode-0700 getty.d) and drop-in block claiming ownership.
  local ov_case pdirs pfiles
  for ov_case in hidden_legacy_override mode600_legacy_override hidden_dropin; do
    c="$root/blocked_${ov_case}"
    mkdir -p "$c/etc/pam.d" "$c/getty.d" "$c/home"
    cp -- "$TMP_DIR/gnome-original" "$c/etc/pam.d/login"
    pdirs="" pfiles="$c/etc/pam.d/login"
    case "$ov_case" in
      hidden_legacy_override)
        # shellcheck disable=SC2016  # $TERM is literal systemd syntax
        printf '[Service]\nExecStart=\nExecStart=-/usr/bin/agetty --autologin testuser --noclear %%I $TERM\n' >"$c/getty.d/override.conf"
        chmod 000 -- "$c/etc/pam.d/login" "$c/getty.d/override.conf" "$c/getty.d"
        pdirs="$c/getty.d"
        pfiles="$c/etc/pam.d/login:$c/getty.d/override.conf"
        ;;
      mode600_legacy_override)
        # shellcheck disable=SC2016  # $TERM is literal systemd syntax
        printf '[Service]\nExecStart=\nExecStart=-/usr/bin/agetty --autologin testuser --noclear %%I $TERM\n' >"$c/getty.d/override.conf"
        chmod 000 -- "$c/etc/pam.d/login" "$c/getty.d/override.conf"
        pfiles="$c/etc/pam.d/login:$c/getty.d/override.conf"
        ;;
      hidden_dropin)
        # shellcheck disable=SC2016  # $TERM is literal systemd syntax
        printf '[Service]\nExecStart=\nExecStart=-/usr/bin/agetty --autologin testuser --noclear %%I $TERM\n' >"$c/getty.d/lightxdm-autologin.conf"
        chmod 000 -- "$c/etc/pam.d/login" "$c/getty.d/lightxdm-autologin.conf" "$c/getty.d"
        pdirs="$c/getty.d"
        pfiles="$c/etc/pam.d/login:$c/getty.d/lightxdm-autologin.conf"
        ;;
    esac

    pending_dry_run "c6 ($ov_case)" "$c" "$pdirs" "$pfiles" || return 1
    if ! out="$(run_case "$c" "$pdirs" "$pfiles" --de xfce --no-packages 2>&1)"; then
      echo "c6 ($ov_case) live failed: $out"
      return 1
    fi
    chmod 755 -- "$c/getty.d"
    chmod 644 -- "$c/etc/pam.d/login" "$c/getty.d"/* 2>/dev/null || true
    if ! { [[ ! -e "$c/etc/lightxdm/owner-uid" && ! -e "$c/etc/lightxdm/pam-keyring" &&
      ! -e "$c/etc/pam.d/login.lightxdm.bak" && "$out" == *"Shared login configuration is skipped"* ]] &&
      cmp -s "$c/etc/pam.d/login" "$TMP_DIR/gnome-original"; }; then
      echo "c6 ($ov_case) did not block claiming ownership: $out"
      return 1
    fi
  done

  # 7. Only the Polkit rule or its directory is restricted. A symlink to the old rule is foreign.
  local polkit_case rule
  for polkit_case in rule hidden-rule bak absent foreign symlink; do
    c="$root/polkit_$polkit_case"
    rule="$c/rules.d/49-nopasswd.rules"
    mkdir -p "$c/etc/pam.d" "$c/rules.d" "$c/home" || return 1
    cp -- "$TMP_DIR/gnome-original" "$c/etc/pam.d/login" || return 1
    case "$polkit_case" in
      rule | hidden-rule) cp -- "$POLKIT_RULE_SRC" "$rule" || return 1 ;;
      bak) ln -s -- missing.rules "${rule}.lightxdm.bak" || return 1 ;;
      absent) : >"${rule}.lightxdm.absent" || return 1 ;;
      foreign) printf '// administrator rule\n' >"$rule" || return 1 ;;
      symlink) ln -s -- "$POLKIT_RULE_SRC" "$rule" || return 1 ;;
    esac
    if [[ "$polkit_case" == foreign || "$polkit_case" == symlink ]]; then
      if ! out="$(run_case "$c" "" "" --dry-run --de xfce --no-packages 2>&1)" ||
        [[ -s "$sudo_log" ]] || ! grep -Fxq -- "$claim_note" <<<"$out"; then
        echo "c7 ($polkit_case) readable rule prevented a clean preview: $out"
        return 1
      fi
    fi
    if [[ "$polkit_case" == rule ]]; then
      pdirs="" pfiles="$rule"
      chmod 000 -- "$rule" || return 1
    else
      pdirs="$c/rules.d" pfiles=""
      chmod 000 -- "$pdirs" || return 1
    fi
    pending_dry_run "c7 ($polkit_case)" "$c" "$pdirs" "$pfiles" || return 1
    if ! out="$(run_case "$c" "$pdirs" "$pfiles" --de xfce --no-packages 2>&1)" ||
      ! grep -Fq -- "$rule" "$sudo_log"; then
      echo "c7 ($polkit_case) live Polkit probe failed: $out"
      return 1
    fi
    if [[ "$polkit_case" == foreign || "$polkit_case" == symlink ]]; then
      if [[ ! -f "$c/etc/lightxdm/owner-uid" || "$(<"$c/etc/lightxdm/owner-uid")" != "$EUID" ]]; then
        echo "c7 ($polkit_case) unrelated rule blocked ownership: $out"
        return 1
      fi
    elif [[ -e "$c/etc/lightxdm/owner-uid" || -e "$c/etc/pam.d/login.lightxdm.bak" ||
      "$out" != *"Shared login configuration is skipped"* ]] || ! cmp -s "$c/etc/pam.d/login" "$TMP_DIR/gnome-original"; then
      echo "c7 ($polkit_case) legacy Polkit state did not block ownership: $out"
      return 1
    fi
  done
)
if [[ $EUID -eq 0 ]]; then
  skip "first-install freshness with restricted PAM, getty and Polkit paths (running as root)"
elif output="$(machine_login_restricted_case 2>&1)"; then
  pass "first live install probes root-only PAM, getty and Polkit paths before claiming ownership, blocks existing state, and keeps previews sudo-free"
else
  fail "first-install freshness with restricted PAM, getty and Polkit paths (output=$output)"
fi

# Pre-sudo checks (--setup-shell validation and display-manager unit check) must stop a live
# first install before sudo is called or /etc/lightxdm is created, while keeping non-owner
# installs unblocked and allowing valid first installs to claim ownership as before.
first_install_presudo_defer_case() (
  local root="$TMP_DIR/first-install-presudo-defer"
  local sudo_log="$root/sudo.log"
  local out="" c="" rc=0 other_uid=$((EUID + 1))
  mkdir -p "$root/bin"
  trap 'chmod -R u+rwx -- "$root" 2>/dev/null || true' EXIT

  cat >"$root/bin/getent" <<'EOF'
#!/usr/bin/env bash
case "${1:-}:${2:-}" in
  passwd:testuser | passwd:"$EUID") printf 'testuser:x:%s:%s::%s:/bin/bash\n' "$EUID" "$EUID" "$HOME" ;;
  *) exit 2 ;;
esac
EOF
  cat >"$root/bin/sudo" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"${PRESUDO_SUDO_LOG:?}"
if [[ "${1:-}" == -n ]]; then
  shift
fi
if [[ "${1:-}" == -v ]]; then
  exit 0
fi
IFS=: read -r -a priv_files <<<"${PRESUDO_PRIV_FILES:-}"
locked_files=()
for f in "${priv_files[@]}"; do
  if [[ -n "$f" && -f "$f" && ! -L "$f" && "$(command -p stat -c %a -- "$f")" == 0 ]]; then
    locked_files+=("$f")
    chmod 600 -- "$f"
  fi
done
"$@"
rc=$?
for f in "${locked_files[@]}"; do
  if [[ -f "$f" && ! -L "$f" ]]; then
    chmod 000 -- "$f"
  fi
done
exit "$rc"
EOF
  chmod +x "$root/bin/getent" "$root/bin/sudo"

  run_case() {
    local dir="$1" pfiles="$2" unit_dirs="$3" dm_state="$4"
    shift 4
    : >"$sudo_log"
    env -u SHELLOPTS -u SUDO_USER -u SUDO_UID -u XDG_STATE_HOME -u XDG_CONFIG_HOME -u ZDOTDIR \
      -u XSESSIONS_DIR -u WAYLAND_SESSIONS_DIR -u USER_XSESSIONS_DIR -u USER_WAYLAND_SESSIONS_DIR \
      HOME="$dir/home" USER=testuser PATH="$root/bin:$STUB_BIN:$PATH" \
      STUB_LOG="$root/stub.log" \
      PRESUDO_SUDO_LOG="$sudo_log" PRESUDO_PRIV_FILES="$pfiles" \
      MACHINE_OWNER_FILE="$dir/etc/lightxdm/owner-uid" \
      LOGIN_FILE="$dir/etc/pam.d/login" \
      PAM_KEYRING_STATE="$dir/etc/lightxdm/pam-keyring" \
      PAM_LOGIN_BASE_STATE="$dir/etc/lightxdm/pam-login-base" \
      DM_STATE_FILE="$dir/etc/lightxdm/disabled-display-managers" \
      GNOME_SESSION_TYPE_DEST="$dir/etc/lightxdm/gnome-session-type.conf" \
      AUTOLOGIN_DROPIN_DIR="$dir/getty.d" \
      OVERRIDE_DIR="$dir/getty.d" \
      DISPLAY_MANAGER_LINK="$dir/display-manager.service" \
      SYSTEMD_UNIT_DIRS="$unit_dirs" \
      STUB_SYSTEMCTL_STATE="$dm_state" \
      POLKIT_RULE="$dir/polkit" \
      bash "$REPO_ROOT/install.sh" "$@"
  }

  # 1. Clean machine (no /etc/lightxdm): invalid --setup-shell fails with no sudo and no owner dir.
  c="$root/invalid_setup_shell"
  mkdir -p "$c/etc/pam.d" "$c/getty.d" "$c/home" "$c/units"
  cp -- "$TMP_DIR/gnome-original" "$c/etc/pam.d/login"
  rc=0
  out="$(run_case "$c" "" "$c/units" "" --de xfce --no-packages --setup-shell bogus 2>&1)" || rc=$?
  if [[ $rc -ne 1 || "$out" != *"Invalid option for --setup-shell: bogus"* ||
    -s "$sudo_log" || -e "$c/etc/lightxdm" || -n "$(ls -A "$c/home")" ]]; then
    echo "p1 invalid --setup-shell: rc=$rc sudo=$(<"$sudo_log") out=$out"
    return 1
  fi

  # 2. Clean machine (no /etc/lightxdm): runtime-masked display-manager unit fails with no sudo and no owner dir.
  c="$root/masked_dm"
  mkdir -p "$c/etc/pam.d" "$c/getty.d" "$c/home" "$c/units"
  cp -- "$TMP_DIR/gnome-original" "$c/etc/pam.d/login"
  printf '[Service]\nExecStart=/usr/bin/sddm\n[Install]\nAlias=display-manager.service\n' >"$c/units/sddm.service"
  ln -s -- "$c/units/sddm.service" "$c/display-manager.service"
  rc=0
  out="$(run_case "$c" "" "$c/units" "masked-runtime" --de xfce --no-packages 2>&1)" || rc=$?
  if [[ $rc -ne 1 || "$out" != *"masked for this boot only and starts again at the next boot"* ||
    -s "$sudo_log" || -e "$c/etc/lightxdm" || -n "$(ls -A "$c/home")" ]]; then
    echo "p2 masked DM: rc=$rc sudo=$(<"$sudo_log") out=$out"
    return 1
  fi

  # 3. Pre-existing empty /etc/lightxdm with restricted LOGIN_FILE (fresh_rc=2 path): both pre-sudo checks fail with no sudo.
  c="$root/restricted_existing_dir"
  mkdir -p "$c/etc/lightxdm" "$c/etc/pam.d" "$c/getty.d" "$c/home" "$c/units"
  chmod 755 -- "$c/etc/lightxdm"
  cp -- "$TMP_DIR/gnome-original" "$c/etc/pam.d/login"
  chmod 000 -- "$c/etc/pam.d/login"

  rc=0
  out="$(run_case "$c" "$c/etc/pam.d/login" "$c/units" "" --de xfce --no-packages --setup-shell bogus 2>&1)" || rc=$?
  if [[ $rc -ne 1 || "$out" != *"Invalid option for --setup-shell: bogus"* ||
    -s "$sudo_log" || -e "$c/etc/lightxdm/owner-uid" || -n "$(ls -A "$c/home")" ]]; then
    echo "p3a restricted invalid --setup-shell: rc=$rc sudo=$(<"$sudo_log") out=$out"
    return 1
  fi

  printf '[Service]\nExecStart=/usr/bin/sddm\n[Install]\nAlias=display-manager.service\n' >"$c/units/sddm.service"
  ln -s -- "$c/units/sddm.service" "$c/display-manager.service"
  rc=0
  out="$(run_case "$c" "$c/etc/pam.d/login" "$c/units" "masked-runtime" --de xfce --no-packages 2>&1)" || rc=$?
  if [[ $rc -ne 1 || "$out" != *"masked for this boot only and starts again at the next boot"* ||
    -s "$sudo_log" || -e "$c/etc/lightxdm/owner-uid" || -n "$(ls -A "$c/home")" ]]; then
    echo "p3b restricted masked DM: rc=$rc sudo=$(<"$sudo_log") out=$out"
    return 1
  fi

  # 4. Non-owner install skips the display-manager check and succeeds home-only without sudo.
  c="$root/non_owner_masked_dm"
  mkdir -p "$c/etc/lightxdm" "$c/etc/pam.d" "$c/getty.d" "$c/home" "$c/units"
  chmod 755 -- "$c/etc/lightxdm"
  printf '%s\n' "$other_uid" >"$c/etc/lightxdm/owner-uid"
  chmod 644 -- "$c/etc/lightxdm/owner-uid"
  cp -- "$TMP_DIR/gnome-original" "$c/etc/pam.d/login"
  printf '[Service]\nExecStart=/usr/bin/sddm\n[Install]\nAlias=display-manager.service\n' >"$c/units/sddm.service"
  ln -s -- "$c/units/sddm.service" "$c/display-manager.service"
  rc=0
  out="$(run_case "$c" "" "$c/units" "masked-runtime" --de xfce --no-packages 2>&1)" || rc=$?
  if [[ $rc -ne 0 || "$out" != *"Shared login configuration is skipped"* ||
    -s "$sudo_log" || "$(<"$c/etc/lightxdm/owner-uid")" != "$other_uid" || ! -x "$c/home/.xinitrc" ]] ||
    ! cmp -s -- "$c/etc/pam.d/login" "$TMP_DIR/gnome-original"; then
    echo "p4 non-owner masked DM: rc=$rc sudo=$(<"$sudo_log") out=$out"
    return 1
  fi

  # 5. Clean machine: --dry-run stays sudo-free and creates no owner dir, then a valid live install claims ownership.
  c="$root/valid_first_install"
  mkdir -p "$c/etc/pam.d" "$c/getty.d" "$c/home" "$c/units"
  cp -- "$TMP_DIR/gnome-original" "$c/etc/pam.d/login"
  rc=0
  out="$(run_case "$c" "" "$c/units" "" --dry-run --de xfce --no-packages 2>&1)" || rc=$?
  if [[ $rc -ne 0 || "$out" != *"would assign testuser (UID $EUID)"* || -s "$sudo_log" || -e "$c/etc/lightxdm" ]]; then
    echo "p5 dry-run: rc=$rc sudo=$(<"$sudo_log") out=$out"
    return 1
  fi
  rc=0
  out="$(run_case "$c" "" "$c/units" "" --de xfce --no-packages 2>&1)" || rc=$?
  if ! { [[ $rc -eq 0 && -s "$sudo_log" && -f "$c/etc/lightxdm/owner-uid" &&
    "$(<"$c/etc/lightxdm/owner-uid")" == "$EUID" &&
    "$(command -p stat -c %a -- "$c/etc/lightxdm/owner-uid")" == 644 &&
    "$(<"$c/etc/lightxdm/pam-keyring")" == "gnome" && -x "$c/home/.xinitrc" ]] &&
    grep -Fxq -- "$PAM_GNOME_KEYRING_AUTH" "$c/etc/pam.d/login" &&
    grep -Fxq -- "$PAM_GNOME_KEYRING_SESSION" "$c/etc/pam.d/login" &&
    cmp -s -- "$c/etc/pam.d/login.lightxdm.bak" "$TMP_DIR/gnome-original"; }; then
    echo "p5 valid first install: rc=$rc sudo=$(<"$sudo_log") out=$out"
    return 1
  fi
)
if [[ $EUID -eq 0 ]]; then
  skip "first-install ownership claim waits for pre-sudo checks (running as root)"
elif output="$(first_install_presudo_defer_case 2>&1)"; then
  pass "live first install defers sudo and /etc/lightxdm creation until pre-sudo checks pass, keeps non-owner installs unblocked, and still claims ownership on valid installs"
else
  fail "first-install ownership claim waits for pre-sudo checks (output=$output)"
fi

# Clean-machine live first installs must fail the TTY1 getty check before sudo or /etc/lightxdm
# creation, while owned-machine getty checks keep their existing call order and non-owner/valid
# installs keep behaving as before.
first_install_tty1_getty_presudo_case() (
  local root="$TMP_DIR/first-install-tty1-getty-presudo"
  local sudo_log="$root/sudo.log"
  local sysctl_log="$root/systemctl.log"
  local out="" c="" rc=0 other_uid=$((EUID + 1))
  mkdir -p "$root/bin"
  trap 'chmod -R u+rwx -- "$root" 2>/dev/null || true' EXIT

  cat >"$root/bin/getent" <<'EOF'
#!/usr/bin/env bash
case "${1:-}:${2:-}" in
  passwd:testuser | passwd:"$EUID") printf 'testuser:x:%s:%s::%s:/bin/bash\n' "$EUID" "$EUID" "$HOME" ;;
  *) exit 2 ;;
esac
EOF
  cat >"$root/bin/sudo" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"${GETTY_PRESUDO_SUDO_LOG:?}"
if [[ "${1:-}" == -n ]]; then
  shift
fi
if [[ "${1:-}" == -v ]]; then
  exit 0
fi
exec "$@"
EOF
  cat >"$root/bin/systemctl" <<'EOF'
#!/usr/bin/env bash
if [[ "${1:-}" == is-enabled && "${2:-}" == getty@tty1.service ]]; then
  printf '%s\n' "$*" >>"${GETTY_PRESUDO_SYSCTL_LOG:?}"
  printf '%s\n' "${GETTY_PRESUDO_STATE:-enabled}"
  exit "${GETTY_PRESUDO_RC:-0}"
fi
case "${1:-}" in
  list-unit-files) exit 0 ;;
  is-enabled) echo disabled; exit 1 ;;
  daemon-reload) exit 0 ;;
esac
exit 0
EOF
  chmod +x "$root/bin/getent" "$root/bin/sudo" "$root/bin/systemctl"

  run_case() {
    local dir="$1" getty_state="$2" getty_rc="$3"
    shift 3
    : >"$sudo_log"
    : >"$sysctl_log"
    env -u SHELLOPTS -u SUDO_USER -u SUDO_UID -u XDG_STATE_HOME -u XDG_CONFIG_HOME -u ZDOTDIR \
      -u XSESSIONS_DIR -u WAYLAND_SESSIONS_DIR -u USER_XSESSIONS_DIR -u USER_WAYLAND_SESSIONS_DIR \
      HOME="$dir/home" USER=testuser PATH="$root/bin:$STUB_BIN:$PATH" \
      STUB_LOG="$root/stub.log" \
      GETTY_PRESUDO_SUDO_LOG="$sudo_log" \
      GETTY_PRESUDO_SYSCTL_LOG="$sysctl_log" \
      GETTY_PRESUDO_STATE="$getty_state" \
      GETTY_PRESUDO_RC="$getty_rc" \
      MACHINE_OWNER_FILE="$dir/etc/lightxdm/owner-uid" \
      LOGIN_FILE="$dir/etc/pam.d/login" \
      PAM_KEYRING_STATE="$dir/etc/lightxdm/pam-keyring" \
      PAM_LOGIN_BASE_STATE="$dir/etc/lightxdm/pam-login-base" \
      DM_STATE_FILE="$dir/etc/lightxdm/disabled-display-managers" \
      GNOME_SESSION_TYPE_DEST="$dir/etc/lightxdm/gnome-session-type.conf" \
      AUTOLOGIN_DROPIN_DIR="$dir/getty.d" \
      OVERRIDE_DIR="$dir/getty.d" \
      DISPLAY_MANAGER_LINK="$dir/display-manager.service" \
      SYSTEMD_UNIT_DIRS="$dir/units" \
      POLKIT_RULE="$dir/polkit" \
      bash "$REPO_ROOT/install.sh" "$@"
  }

  # 1. Clean machine (no /etc/lightxdm): masked getty@tty1.service fails before sudo or owner dir creation.
  c="$root/clean_masked_getty"
  mkdir -p "$c/etc/pam.d" "$c/getty.d" "$c/home" "$c/units"
  cp -- "$TMP_DIR/gnome-original" "$c/etc/pam.d/login"
  rc=0
  out="$(run_case "$c" masked 1 --de xfce --no-packages 2>&1)" || rc=$?
  if [[ $rc -ne 1 ||
    "$out" != *"getty@tty1.service is masked; the next boot would have no TTY1 login."* ||
    "$out" != *"unmask with: sudo systemctl unmask getty@tty1.service"* ||
    "$(<"$sysctl_log")" != 'is-enabled getty@tty1.service' ||
    -s "$sudo_log" || -e "$c/etc/lightxdm" || -n "$(ls -A "$c/home")" ]]; then
    echo "g1 clean masked getty: rc=$rc sudo=$(<"$sudo_log") sysctl=$(<"$sysctl_log") out=$out"
    return 1
  fi

  # 2. Clean machine (no /etc/lightxdm): disabled getty@tty1.service fails before sudo or owner dir creation.
  c="$root/clean_disabled_getty"
  mkdir -p "$c/etc/pam.d" "$c/getty.d" "$c/home" "$c/units"
  cp -- "$TMP_DIR/gnome-original" "$c/etc/pam.d/login"
  rc=0
  out="$(run_case "$c" disabled 1 --de xfce --no-packages 2>&1)" || rc=$?
  if [[ $rc -ne 1 ||
    "$out" != *"getty@tty1.service is disabled; the next boot would have no TTY1 login."* ||
    "$out" != *"enable with: sudo systemctl enable getty@tty1.service"* ||
    "$(<"$sysctl_log")" != 'is-enabled getty@tty1.service' ||
    -s "$sudo_log" || -e "$c/etc/lightxdm" || -n "$(ls -A "$c/home")" ]]; then
    echo "g2 clean disabled getty: rc=$rc sudo=$(<"$sudo_log") sysctl=$(<"$sysctl_log") out=$out"
    return 1
  fi

  # 3. Clean machine with restricted LOGIN_FILE (fresh_rc=2 path): masked getty fails before sudo or owner dir creation.
  c="$root/restricted_masked_getty"
  mkdir -p "$c/etc/pam.d" "$c/getty.d" "$c/home" "$c/units"
  cp -- "$TMP_DIR/gnome-original" "$c/etc/pam.d/login"
  chmod 000 -- "$c/etc/pam.d/login"
  rc=0
  out="$(run_case "$c" masked 1 --de xfce --no-packages 2>&1)" || rc=$?
  if [[ $rc -ne 1 ||
    "$out" != *"getty@tty1.service is masked; the next boot would have no TTY1 login."* ||
    "$out" != *"unmask with: sudo systemctl unmask getty@tty1.service"* ||
    "$(<"$sysctl_log")" != 'is-enabled getty@tty1.service' ||
    -s "$sudo_log" || -e "$c/etc/lightxdm" || -n "$(ls -A "$c/home")" ]]; then
    echo "g3 restricted masked getty: rc=$rc sudo=$(<"$sudo_log") sysctl=$(<"$sysctl_log") out=$out"
    return 1
  fi

  # 4. Owned machine: masked getty@tty1.service still fails via the existing post-sudo check.
  c="$root/owned_masked_getty"
  mkdir -p "$c/etc/lightxdm" "$c/etc/pam.d" "$c/getty.d" "$c/home" "$c/units"
  chmod 755 -- "$c/etc/lightxdm"
  printf '%s\n' "$EUID" >"$c/etc/lightxdm/owner-uid"
  chmod 644 -- "$c/etc/lightxdm/owner-uid"
  cp -- "$TMP_DIR/gnome-original" "$c/etc/pam.d/login"
  rc=0
  out="$(run_case "$c" masked 1 --de xfce --no-packages 2>&1)" || rc=$?
  if [[ $rc -ne 1 ||
    "$out" != *"getty@tty1.service is masked; the next boot would have no TTY1 login."* ||
    "$out" != *"unmask with: sudo systemctl unmask getty@tty1.service"* ||
    "$(<"$sysctl_log")" != 'is-enabled getty@tty1.service' ||
    "$(<"$sudo_log")" != "-v" || -n "$(ls -A "$c/home")" ]]; then
    echo "g4 owned masked getty: rc=$rc sudo=$(<"$sudo_log") sysctl=$(<"$sysctl_log") out=$out"
    return 1
  fi

  # 5. Non-owner install skips the getty check and succeeds home-only without sudo.
  c="$root/non_owner_masked_getty"
  mkdir -p "$c/etc/lightxdm" "$c/etc/pam.d" "$c/getty.d" "$c/home" "$c/units"
  chmod 755 -- "$c/etc/lightxdm"
  printf '%s\n' "$other_uid" >"$c/etc/lightxdm/owner-uid"
  chmod 644 -- "$c/etc/lightxdm/owner-uid"
  cp -- "$TMP_DIR/gnome-original" "$c/etc/pam.d/login"
  rc=0
  out="$(run_case "$c" masked 1 --de xfce --no-packages 2>&1)" || rc=$?
  if [[ $rc -ne 0 || "$out" != *"Shared login configuration is skipped"* ||
    -s "$sudo_log" || -s "$sysctl_log" ||
    "$(<"$c/etc/lightxdm/owner-uid")" != "$other_uid" || ! -x "$c/home/.xinitrc" ]] ||
    ! cmp -s -- "$c/etc/pam.d/login" "$TMP_DIR/gnome-original"; then
    echo "g5 non-owner masked getty: rc=$rc sudo=$(<"$sudo_log") sysctl=$(<"$sysctl_log") out=$out"
    return 1
  fi

  # 6. Clean machine with enabled getty@tty1.service checks getty once and claims ownership as before.
  c="$root/clean_enabled_getty"
  mkdir -p "$c/etc/pam.d" "$c/getty.d" "$c/home" "$c/units"
  cp -- "$TMP_DIR/gnome-original" "$c/etc/pam.d/login"
  rc=0
  out="$(run_case "$c" enabled 0 --de xfce --no-packages 2>&1)" || rc=$?
  if ! { [[ $rc -eq 0 && -s "$sudo_log" &&
    "$(<"$sysctl_log")" == 'is-enabled getty@tty1.service' &&
    -f "$c/etc/lightxdm/owner-uid" &&
    "$(<"$c/etc/lightxdm/owner-uid")" == "$EUID" &&
    "$(command -p stat -c %a -- "$c/etc/lightxdm/owner-uid")" == 644 &&
    "$(<"$c/etc/lightxdm/pam-keyring")" == "gnome" && -x "$c/home/.xinitrc" ]] &&
    grep -Fxq -- "$PAM_GNOME_KEYRING_AUTH" "$c/etc/pam.d/login" &&
    grep -Fxq -- "$PAM_GNOME_KEYRING_SESSION" "$c/etc/pam.d/login" &&
    cmp -s -- "$c/etc/pam.d/login.lightxdm.bak" "$TMP_DIR/gnome-original"; }; then
    echo "g6 clean enabled getty: rc=$rc sudo=$(<"$sudo_log") sysctl=$(<"$sysctl_log") out=$out"
    return 1
  fi
)
if [[ $EUID -eq 0 ]]; then
  skip "first-install ownership claim checks TTY1 getty before sudo (running as root)"
elif output="$(first_install_tty1_getty_presudo_case 2>&1)"; then
  pass "live first install checks TTY1 getty before sudo or /etc/lightxdm creation, keeps owned-machine check order and non-owner installs unchanged, and claims ownership when getty is ready"
else
  fail "first-install ownership claim checks TTY1 getty before sudo (output=$output)"
fi

for gnome_bad_user in '' '-testuser' 'test user' 'test/user' 'test;user' "test\$user" 'test[user]' $'test\nuser' $'us\u00e9r'; do
  set +e
  output="$(configure_gnome_session_type gnome "$gnome_bad_user" 2>&1)"
  status=$?
  set -e
  if [[ $status -eq 1 && "$output" == *"Invalid user name:"* ]] &&
    cmp -s "$LOGIN_FILE" "$TMP_DIR/gnome-expected" &&
    cmp -s "$GNOME_SESSION_TYPE_DEST" "$REPO_ROOT/pam/gnome-session-type.conf" &&
    cmp -s "${LOGIN_FILE}.lightxdm.bak" "$TMP_DIR/gnome-original"; then
    pass "GNOME refuses invalid user name $(printf '%q' "$gnome_bad_user") without changing files"
  else
    fail "GNOME invalid user name (status=$status, output=$output)"
  fi
done

configure_gnome_session_type xfce "$gnome_user" 2>/dev/null || fail "configure_gnome_session_type xfce \"$gnome_user\" returned $?"
output="$(configure_gnome_session_type xfce "$gnome_user" 2>&1)"
if cmp -s "$LOGIN_FILE" "$TMP_DIR/gnome-original" &&
  [[ ! -e "$GNOME_SESSION_TYPE_DEST" && -z "$output" ]]; then
  pass "Switching to XFCE removes the GNOME block and config and is then a quiet no-op"
else
  fail "Switching to XFCE did not clean up GNOME session-type configuration (output=$output)"
fi

# An inserted line inside the marked block must stop both a rewrite and removal.
configure_gnome_session_type gnome "$gnome_user" 2>/dev/null || fail "configure_gnome_session_type gnome \"$gnome_user\" returned $?"
sed -i '/^session    \[success=2 default=ignore\] pam_succeed_if\.so quiet tty notin tty1:\/dev\/tty1$/a # user comment inside the GNOME block' "$LOGIN_FILE"
for gnome_edited_de in gnome xfce; do
  cp "$LOGIN_FILE" "$TMP_DIR/gnome-edited-login"
  cp "$GNOME_SESSION_TYPE_DEST" "$TMP_DIR/gnome-edited-config"
  cp "${LOGIN_FILE}.lightxdm.bak" "$TMP_DIR/gnome-edited-backup"
  set +e
  output="$(configure_gnome_session_type "$gnome_edited_de" "$gnome_user" 2>&1)"
  status=$?
  set -e
  if [[ $status -ne 0 && "$output" == *"ERROR:"* && "$output" == *"$LOGIN_FILE"* &&
    "$output" == *"remove lightXDM's GNOME lines by hand"* && "$output" == *"restore ${LOGIN_FILE}.lightxdm.bak"* ]] &&
    cmp -s "$LOGIN_FILE" "$TMP_DIR/gnome-edited-login" &&
    cmp -s "$GNOME_SESSION_TYPE_DEST" "$TMP_DIR/gnome-edited-config" &&
    cmp -s "${LOGIN_FILE}.lightxdm.bak" "$TMP_DIR/gnome-edited-backup"; then
    pass "$gnome_edited_de refuses an edited GNOME block without changing files"
  else
    fail "$gnome_edited_de edited GNOME block (status=$status, output=$output)"
  fi
  : >"$STUB_LOG"
  set +e
  output="$(env -u SHELLOPTS -u SUDO_USER HOME="$dr_preview_home" USER="$gnome_user" \
    PATH="$dr_bin:$PATH" LOGIN_FILE="$LOGIN_FILE" \
    GNOME_SESSION_TYPE_DEST="$GNOME_SESSION_TYPE_DEST" DM_STATE_FILE="$TMP_DIR/gnome-preview-dm" \
    DISPLAY_MANAGER_LINK="$TMP_DIR/gnome-preview-display-manager" \
    AUTOLOGIN_DROPIN_DIR="$TMP_DIR/gnome-preview-getty.d" \
    bash "$REPO_ROOT/install.sh" --dry-run --de "$gnome_edited_de" 2>&1)"
  status=$?
  set -e
  if [[ $status -ne 0 && "$output" == *"ERROR: Edited lightXDM GNOME block in $LOGIN_FILE; remove lightXDM's GNOME lines by hand or restore ${LOGIN_FILE}.lightxdm.bak."* ]] &&
    ! grep -q '^sudo ' "$STUB_LOG" &&
    cmp -s "$LOGIN_FILE" "$TMP_DIR/gnome-edited-login" &&
    cmp -s "$GNOME_SESSION_TYPE_DEST" "$TMP_DIR/gnome-edited-config" &&
    cmp -s "${LOGIN_FILE}.lightxdm.bak" "$TMP_DIR/gnome-edited-backup"; then
    pass "$gnome_edited_de dry-run refuses an edited GNOME block without sudo or file changes"
  else
    fail "$gnome_edited_de dry-run edited GNOME block (status=$status, output=$output)"
  fi
done
cp "$TMP_DIR/gnome-original" "$LOGIN_FILE"
rm -f "$GNOME_SESSION_TYPE_DEST"

# A missing session stack must not produce a backup, config or login edit.
rm -f "${LOGIN_FILE}.lightxdm.bak"
printf '#%%PAM-1.0\nauth include system-local-login\n' >"$LOGIN_FILE"
cp "$LOGIN_FILE" "$TMP_DIR/gnome-no-session"
set +e
output="$(configure_gnome_session_type gnome "$gnome_user" 2>&1)"
status=$?
set -e
if [[ $status -eq 1 && "$output" == *"ERROR:"* && "$output" == *"$LOGIN_FILE"* &&
  ! -e "${LOGIN_FILE}.lightxdm.bak" && ! -e "$GNOME_SESSION_TYPE_DEST" ]] &&
  cmp -s "$LOGIN_FILE" "$TMP_DIR/gnome-no-session"; then
  pass "GNOME refuses a login file without a session line and changes nothing"
else
  fail "GNOME missing session line (status=$status, output=$output)"
fi
: >"$STUB_LOG"
set +e
output="$(env -u SHELLOPTS -u SUDO_USER HOME="$dr_preview_home" USER="$gnome_user" \
  PATH="$dr_bin:$PATH" LOGIN_FILE="$LOGIN_FILE" \
  GNOME_SESSION_TYPE_DEST="$GNOME_SESSION_TYPE_DEST" DM_STATE_FILE="$TMP_DIR/gnome-no-session-dm" \
  DISPLAY_MANAGER_LINK="$TMP_DIR/gnome-no-session-display-manager" \
  AUTOLOGIN_DROPIN_DIR="$TMP_DIR/gnome-no-session-getty.d" \
  bash "$REPO_ROOT/install.sh" --dry-run --no-keyring --de gnome 2>&1)"
status=$?
set -e
if [[ $status -ne 0 && "$output" == *"ERROR: No session line in $LOGIN_FILE; lightXDM will not change it."* &&
  ! -e "${LOGIN_FILE}.lightxdm.bak" && ! -e "$GNOME_SESSION_TYPE_DEST" &&
  ! -e "$TMP_DIR/gnome-no-session-dm" && ! -e "$TMP_DIR/gnome-no-session-getty.d" ]] &&
  ! grep -q '^sudo ' "$STUB_LOG" && cmp -s "$LOGIN_FILE" "$TMP_DIR/gnome-no-session"; then
  pass "GNOME dry-run without keyring refuses a missing session line without sudo or file changes"
else
  fail "GNOME dry-run missing session line (status=$status, output=$output)"
fi

# Preserve whitespace and a missing final newline, including with a -session entry.
printf '#%%PAM-1.0\n\tauth include system-local-login\n  -session include system-local-login\npassword include system-local-login' >"$LOGIN_FILE"
cp "$LOGIN_FILE" "$TMP_DIR/gnome-no-newline"
configure_gnome_session_type gnome "$gnome_user" 2>/dev/null || fail "configure_gnome_session_type gnome \"$gnome_user\" returned $?"
if grep -Fxq -- "$gnome_marker" "$LOGIN_FILE" && [[ -n "$(tail -c 1 "$LOGIN_FILE")" ]]; then
  configure_gnome_session_type xfce "$gnome_user" 2>/dev/null || fail "configure_gnome_session_type xfce \"$gnome_user\" returned $?"
  if cmp -s "$LOGIN_FILE" "$TMP_DIR/gnome-no-newline"; then
    pass "GNOME handles an indented -session line and preserves every original byte without a final newline"
  else
    fail "GNOME changed original bytes when removing its block"
  fi
else
  fail "GNOME failed to handle -session or preserve a missing final newline"
fi

# Similar standalone module lines outside the marked block must survive a desktop switch.
rm -f "${LOGIN_FILE}.lightxdm.bak"
write_stock_login
printf '%s\n' \
  'session    [success=1 default=ignore] pam_succeed_if.so quiet user != preexisting-user' \
  'session    optional   pam_env.so readenv=0 user_readenv=0 conffile=/user/session-type.conf' >>"$LOGIN_FILE"
cp "$LOGIN_FILE" "$TMP_DIR/gnome-standalone"
configure_gnome_session_type gnome "$gnome_user" 2>/dev/null || fail "configure_gnome_session_type gnome \"$gnome_user\" returned $?"
configure_gnome_session_type xfce "$gnome_user" 2>/dev/null || fail "configure_gnome_session_type xfce \"$gnome_user\" returned $?"
if cmp -s "$LOGIN_FILE" "$TMP_DIR/gnome-standalone"; then
  pass "GNOME installation and desktop switching preserve standalone module lines outside the marked block"
else
  fail "GNOME configuration changed standalone module lines outside its block"
fi

# Interrupt the writer after it writes some bytes, or reject the rename of a complete file.
pam_publish="$TMP_DIR/pam-publish"
mkdir -p "$pam_publish/bin" "$pam_publish/target dir" "$pam_publish/home"
cat >"$pam_publish/bin/fault" <<'EOF'
#!/usr/bin/env bash
cmd="${0##*/}"
dest="${!#}"
case "$PAM_FAULT:$cmd" in
  config:install) exit 1 ;;
  stage:tee) head -c 9 | /usr/bin/tee "$@" >/dev/null || exit 1 ;;
  stage:cp)
    [[ "${@: -2:1}" == "${LOGIN_FILE}.lightxdm.bak" ]] || exec /usr/bin/cp "$@"
    head -c 9 -- "${LOGIN_FILE}.lightxdm.bak" >"$dest" || exit 1
    ;;
  rename:mv)
    [[ "$dest" == "$PAM_TARGET" ]] || exec /usr/bin/mv "$@"
    dest="${@: -2:1}"
    cmp -s -- "$dest" "$PAM_EXPECTED" || exit 1
    ;;
  *) exec "/usr/bin/$cmd" "$@" ;;
esac
printf '%s\n' "$dest" >"$PAM_FAULT_PATH"
exit 1
EOF
chmod +x "$pam_publish/bin/fault"
for pam_cmd in tee cp mv install; do ln -s fault "$pam_publish/bin/$pam_cmd"; done

run_pam_publish() (
  export PATH="$pam_publish/bin:$PATH" PAM_FAULT="$2" PAM_TARGET="$pam_target"
  export PAM_EXPECTED="$pam_publish/expected" PAM_FAULT_PATH="$pam_publish/fault-path"
  case "$1" in
    gnome) configure_gnome_session_type gnome "$gnome_user" ;;
    keyring) configure_pam xfce ;;
    *)
      if [[ $can_unshare -eq 1 || $EUID -eq 0 ]]; then
        TARGET_HOME="$pam_publish/home" OVERRIDE_DIR="$pam_publish/getty.d" \
          DM_STATE_FILE="$pam_publish/dm" POLKIT_RULE="$pam_publish/polkit" \
          "${uninstall_runner[@]}"
      else
        bash -c 'source "$1/uninstall.sh"; uninstall_login_pam 0 "${LOGIN_FILE}.lightxdm.bak"' _ "$REPO_ROOT"
      fi
      ;;
  esac
)

pam_target="$pam_publish/target dir/stack"
for pam_op in gnome keyring restore edited; do
  rm -f "$LOGIN_FILE" "${LOGIN_FILE}.lightxdm.bak" "$GNOME_SESSION_TYPE_DEST"
  ln -s "pam-publish/target dir/stack" "$LOGIN_FILE"
  cp "$TMP_DIR/gnome-original" "$pam_target"
  chmod 640 "$pam_target"
  pam_expected_backup="$TMP_DIR/gnome-original"
  cp "$pam_expected_backup" "$pam_publish/expected"
  pam_faults=(stage rename)
  case "$pam_op" in
    gnome)
      cp "$TMP_DIR/gnome-expected" "$pam_publish/expected"
      pam_faults=(config stage rename)
      ;;
    keyring)
      cp -p "$pam_target" "${LOGIN_FILE}.lightxdm.bak"
      printf '%s\n%s' "$PAM_KWALLET_AUTH" "$PAM_KWALLET_SESSION" >>"$pam_target"
      printf '%s\n' "$PAM_GNOME_KEYRING_AUTH" "$PAM_GNOME_KEYRING_SESSION" >>"$pam_publish/expected"
      ;;
    restore | edited)
      # The separator before the keyring lines was added by install. The backup lacks it.
      pam_expected_backup="$pam_publish/backup"
      head -c -1 "$TMP_DIR/gnome-original" >"$pam_expected_backup"
      cp "$pam_expected_backup" "${LOGIN_FILE}.lightxdm.bak"
      chmod 604 "${LOGIN_FILE}.lightxdm.bak"
      cp "$TMP_DIR/gnome-expected" "$pam_target"
      printf '%s\n' "$PAM_GNOME_KEYRING_AUTH" "$PAM_GNOME_KEYRING_SESSION" >>"$pam_target"
      if [[ "$pam_op" == restore ]]; then
        cp "${LOGIN_FILE}.lightxdm.bak" "$pam_publish/expected"
      else
        printf '# administrator edit' | tee -a "$pam_target" >>"$pam_publish/expected"
      fi
      ;;
  esac
  cp "$pam_target" "$pam_publish/before"
  pam_stat="$(stat -c '%i %u %g %a %y %z' -- "$LOGIN_FILE" "$pam_target")"
  pam_owner_mode="$(stat -c '%u %g %a' -- "$pam_target")"
  [[ "$pam_op" != restore ]] || pam_owner_mode="$(stat -c '%u %g %a' -- "${LOGIN_FILE}.lightxdm.bak")"
  for pam_fault in "${pam_faults[@]}"; do
    : >"$pam_publish/fault-path"
    status=0
    output="$(run_pam_publish "$pam_op" "$pam_fault" 2>&1)" || status=$?
    pam_stage="$(cat "$pam_publish/fault-path")"
    if [[ $status -ne 0 && -L "$LOGIN_FILE" &&
      "$pam_stat" == "$(stat -c '%i %u %g %a %y %z' -- "$LOGIN_FILE" "$pam_target")" ]] &&
      cmp -s "$LOGIN_FILE" "$pam_publish/before" && cmp -s "${LOGIN_FILE}.lightxdm.bak" "$pam_expected_backup" &&
      { [[ "$pam_fault" == config && ! -e "$GNOME_SESSION_TYPE_DEST" ]] ||
        [[ "${pam_stage%/*}" == "${pam_target%/*}" && ! -e "$pam_stage" ]]; }; then
      pass "PAM $pam_op keeps the login bytes, metadata and symlink on $pam_fault failure"
    else
      fail "PAM $pam_op on $pam_fault failure (status=$status, stage=$pam_stage, output=$output)"
    fi
  done
  status=0
  output="$(run_pam_publish "$pam_op" success 2>&1)" || status=$?
  if [[ $status -eq 0 && "$(readlink -- "$LOGIN_FILE")" == "pam-publish/target dir/stack" &&
    "$pam_owner_mode" == "$(stat -c '%u %g %a' -- "$pam_target")" ]] &&
    cmp -s "$LOGIN_FILE" "$pam_publish/expected" &&
    { [[ "$pam_op" == restore && ! -e "${LOGIN_FILE}.lightxdm.bak" ]] ||
      { [[ "$pam_op" != restore ]] && cmp -s "${LOGIN_FILE}.lightxdm.bak" "$pam_expected_backup"; }; }; then
    pass "PAM $pam_op retry publishes the expected bytes and permissions through the symlink"
  else
    fail "PAM $pam_op retry (status=$status, output=$output)"
  fi
done

# A staging write into $TMPDIR that fails (a full TMPDIR) stops the rewrite before publication, with
# errexit off as in the --fix and --login-mode callers; the sudo stub lifts the file-size limit, so
# only the unprivileged staging writes fail.
gnome_fsize_bin="$TMP_DIR/gnome-fsize-bin"
mkdir -p "$gnome_fsize_bin"
cat >"$gnome_fsize_bin/sudo" <<'EOF'
#!/usr/bin/env bash
ulimit -S -f "$(ulimit -H -f)"
exec "$@"
EOF
chmod +x "$gnome_fsize_bin/sudo"
for gnome_fsize_de in gnome xfce; do
  rm -f "$LOGIN_FILE" "${LOGIN_FILE}.lightxdm.bak" "$GNOME_SESSION_TYPE_DEST"
  write_stock_login
  if [[ "$gnome_fsize_de" == xfce ]]; then
    configure_gnome_session_type gnome "$gnome_user" 2>/dev/null || fail "configure_gnome_session_type gnome \"$gnome_user\" returned $?"
  fi
  cp "$LOGIN_FILE" "$TMP_DIR/gnome-fsize-login"
  set +e
  output="$(export PATH="$gnome_fsize_bin:$PATH"; ulimit -S -f 0; trap '' XFSZ; configure_gnome_session_type "$gnome_fsize_de" "$gnome_user" 2>&1)"
  status=$?
  set -e
  if [[ $status -eq 1 && "$output" != *"Configured GNOME session type"* ]] &&
    cmp -s "$LOGIN_FILE" "$TMP_DIR/gnome-fsize-login"; then
    pass "GNOME session-type rewrite for $gnome_fsize_de keeps the login file when a staging write fails"
  else
    fail "GNOME session-type rewrite for $gnome_fsize_de after a failed staging write (status=$status, login=$(wc -c <"$LOGIN_FILE") of $(wc -c <"$TMP_DIR/gnome-fsize-login") bytes, output=$output)"
  fi
done

# Opening the staging file can fail too (here mktemp hands back a file its owner cannot write): the
# loop's redirection fails before any staging write, and the rewrite must still stop
# instead of writing the empty staging file over the login file, without blaming the login file.
if [[ $EUID -eq 0 ]]; then
  skip "GNOME session-type rewrite with a staging file that cannot be opened (running as root)"
else
  gnome_open_bin="$TMP_DIR/gnome-open-bin"
  mkdir -p "$gnome_open_bin"
  cat >"$gnome_open_bin/mktemp" <<'EOF'
#!/usr/bin/env bash
tmp="$(command -p mktemp "$@")" && chmod 0400 -- "$tmp" && printf '%s\n' "$tmp"
EOF
  chmod +x "$gnome_open_bin/mktemp"
  for gnome_open_de in gnome xfce; do
    rm -f "$LOGIN_FILE" "${LOGIN_FILE}.lightxdm.bak" "$GNOME_SESSION_TYPE_DEST"
    write_stock_login
    if [[ "$gnome_open_de" == xfce ]]; then
      configure_gnome_session_type gnome "$gnome_user" 2>/dev/null || fail "configure_gnome_session_type gnome \"$gnome_user\" returned $?"
    fi
    cp "$LOGIN_FILE" "$TMP_DIR/gnome-open-login"
    set +e
    output="$(export PATH="$gnome_open_bin:$PATH"; configure_gnome_session_type "$gnome_open_de" "$gnome_user" 2>&1)"
    status=$?
    set -e
    if [[ $status -eq 1 && "$output" != *"Configured GNOME session type"* && "$output" != *"No session line"* ]] &&
      cmp -s "$LOGIN_FILE" "$TMP_DIR/gnome-open-login"; then
      pass "GNOME session-type rewrite for $gnome_open_de keeps the login file when the staging file cannot be opened"
    else
      fail "GNOME session-type rewrite for $gnome_open_de with a staging file that cannot be opened (status=$status, login=$(wc -c <"$LOGIN_FILE") of $(wc -c <"$TMP_DIR/gnome-open-login") bytes, output=$output)"
    fi
  done
fi

# Exercise the real step through main with --no-keyring; all privileged calls use stubs.
rm -f "${LOGIN_FILE}.lightxdm.bak"
write_stock_login
mkdir -p "$TMP_DIR/gnome-main-home"
set +e
# shellcheck disable=SC2317,SC2329  # overrides are called through main
output="$(
  exec 2>&1
  export HOME="$TMP_DIR/gnome-main-home" USER="$gnome_user" PATH="$sudo_pw_dir:$PATH"
  check_root() { :; }
  copy_dotfiles() { :; }
  disable_display_managers() { :; }
  main --de gnome --no-packages --no-keyring --no-polkit-rule
)"
status=$?
set -e
if [[ $status -eq 0 && "$output" == *"lightXDM install complete!"* &&
  "$output" == *"Skipping keyring PAM configuration"* && -f "$GNOME_SESSION_TYPE_DEST" ]] &&
  cmp -s "$LOGIN_FILE" "$TMP_DIR/gnome-expected"; then
  pass "main runs the real GNOME session-type step even with --no-keyring"
else
  fail "main GNOME --no-keyring (status=$status, output=$output)"
fi

# The session-type step follows keyring PAM configuration in the main step order.
: >"$STUB_LOG"
output="$(USER="$gnome_user" STUB_RECORD_GNOME_STEP=1 run_main_with_stubs "$sudo_pw_dir" --de gnome 2>&1)"
if [[ "$(cat "$STUB_LOG")" == *$'configure_pam gnome\nconfigure_gnome_session_type gnome '"$gnome_user"$'\ndisable_display_managers'* ]]; then
  pass "main runs configure_gnome_session_type as its own step immediately after configure_pam"
else
  fail "main GNOME session-type step order (log=$(cat "$STUB_LOG"), output=$output)"
fi

output_gnome="$(USER="$gnome_user" run_main_with_stubs "$sudo_pw_dir" --de gnome --no-keyring 2>&1)"
output_xfce="$(USER="$gnome_user" run_main_with_stubs "$sudo_pw_dir" --de xfce --no-keyring 2>&1)"
if [[ "$output_gnome" == *"GNOME cannot lock the screen without GDM (see $REPO_ROOT/docs/installation.md)."* &&
  "$output_xfce" != *"GNOME cannot lock the screen without GDM"* ]]; then
  pass "main warns that GNOME cannot lock the screen without GDM and omits warning for xfce"
else
  fail "main GNOME screen-lock warning (gnome output=$output_gnome, xfce output=$output_xfce)"
fi
# light-locker locks the screen only under LightDM, which the TTY1 login replaces: with it installed, the summary of an
# X11 desktop warns and names a locker that works without a display manager, with the XFCE lock command to clear;
# without it (xfce above), on a Wayland desktop (plasma) or on Cinnamon, whose cinnamon-screensaver locks, it does not.
printf '#!/bin/sh\nexit 0\n' >"$TMP_DIR/light-locker"
chmod +x "$TMP_DIR/light-locker"
output_ll_xfce="$(USER="$gnome_user" LIGHT_LOCKER_BIN="$TMP_DIR/light-locker" run_main_with_stubs "$sudo_pw_dir" --de xfce --no-keyring 2>&1)"
output_ll_plasma="$(USER="$gnome_user" LIGHT_LOCKER_BIN="$TMP_DIR/light-locker" run_main_with_stubs "$sudo_pw_dir" --de plasma --no-keyring 2>&1)"
output_ll_cinnamon_rc=0
output_ll_cinnamon="$(USER="$gnome_user" LIGHT_LOCKER_BIN="$TMP_DIR/light-locker" run_main_with_stubs "$sudo_pw_dir" --de cinnamon --no-keyring 2>&1)" ||
  output_ll_cinnamon_rc=$?
if [[ "$output_ll_xfce" == *"=> WARNING: light-locker locks the screen only under LightDM, which the TTY1 login replaces; use a locker that works without a display manager: xfce4-screensaver on XFCE (and clear an XFCE lock command that runs light-locker: xfconf-query -c xfce4-session -p /general/LockCommand -r), mate-screensaver on MATE, xscreensaver elsewhere (see $REPO_ROOT/docs/installation.md)."* &&
  "$output_xfce" == *"lightXDM install complete!"* && "$output_xfce" != *"light-locker"* &&
  "$output_ll_plasma" == *"lightXDM install complete!"* && "$output_ll_plasma" != *"light-locker"* &&
  $output_ll_cinnamon_rc -eq 0 && "$output_ll_cinnamon" == *"lightXDM install complete!"$'\n'"- cinnamon "* &&
  "$output_ll_cinnamon" != *"light-locker"* ]]; then
  pass "main warns on an X11 desktop with light-locker installed that it locks only under LightDM, and stays silent without it, on Wayland or on Cinnamon"
else
  fail "main light-locker warning (xfce output=$output_ll_xfce, xfce without it=$output_xfce, plasma output=$output_ll_plasma, cinnamon rc=$output_ll_cinnamon_rc output=$output_ll_cinnamon)"
fi

gnome_uninstall_env=(env TARGET_HOME="$TMP_DIR/gnome-main-home" LOGIN_FILE="$LOGIN_FILE"
  GNOME_SESSION_TYPE_DEST="$GNOME_SESSION_TYPE_DEST" OVERRIDE_DIR="$TMP_DIR/gnome-getty.d"
  POLKIT_RULE="$TMP_DIR/gnome-polkit" DM_STATE_FILE="$TMP_DIR/gnome-dm/state")
if [[ $can_unshare -eq 0 ]]; then
  skip "GNOME session-type uninstall modes (unshare -r unavailable)"
  # shellcheck disable=SC2016  # Expand the paths in the child shell.
  gnome_pam_uninstall=("${gnome_uninstall_env[@]}" bash -c 'source "$1/uninstall.sh"; uninstall_login_pam "$2" "${LOGIN_FILE}.lightxdm.bak"' _ "$REPO_ROOT")
  gnome_keyring_uninstall=("${gnome_pam_uninstall[@]}" 1)
  gnome_pam_uninstall+=(0)
else
  gnome_pam_uninstall=("${gnome_uninstall_env[@]}" unshare -r bash "$REPO_ROOT/uninstall.sh")
  gnome_keyring_uninstall=("${gnome_pam_uninstall[@]}" --keyring-only)
  # Add keyring lines after the block to verify --keyring-only removes only those.
  configure_pam gnome 2>/dev/null
  output="$("${gnome_keyring_uninstall[@]}" 2>&1)"
  if cmp -s "$LOGIN_FILE" "$TMP_DIR/gnome-expected" &&
    cmp -s "$GNOME_SESSION_TYPE_DEST" "$REPO_ROOT/pam/gnome-session-type.conf" &&
    [[ -f "${LOGIN_FILE}.lightxdm.bak" ]]; then
    pass "uninstall --keyring-only keeps the GNOME block, config and backup while removing keyring lines"
  else
    fail "uninstall --keyring-only changed GNOME session-type configuration (output=$output)"
  fi
  output="$("${gnome_pam_uninstall[@]}" 2>&1)"
  if cmp -s "$LOGIN_FILE" "$TMP_DIR/gnome-original" &&
    [[ ! -e "${LOGIN_FILE}.lightxdm.bak" && ! -e "$GNOME_SESSION_TYPE_DEST" ]]; then
    pass "uninstall removes the GNOME block and config and restores the login file byte-identical to its backup"
  else
    fail "uninstall GNOME restore (output=$output)"
  fi
fi

# A keyring-only restore must keep the evidence that the GNOME block predates installation.
cp "$TMP_DIR/gnome-expected" "$LOGIN_FILE"
cp "$LOGIN_FILE" "${LOGIN_FILE}.lightxdm.bak"
cp "$REPO_ROOT/pam/gnome-session-type.conf" "$GNOME_SESSION_TYPE_DEST"
printf '%s\n' "$PAM_GNOME_KEYRING_AUTH" >>"$LOGIN_FILE"
gnome_uninstall_preview=("${gnome_uninstall_env[@]}" bash "$REPO_ROOT/uninstall.sh" --dry-run)
if preview="$("${gnome_uninstall_preview[@]}" --keyring-only --json)" &&
  python3 -c '
import json, sys
pam = json.load(sys.stdin)["pam"]
assert pam["status"] == "restore-from-backup" and pam["keep_backup"], pam
' <<<"$preview" &&
  output="$("${gnome_keyring_uninstall[@]}" 2>&1)" && cmp -s "$LOGIN_FILE" "$TMP_DIR/gnome-expected" &&
  cmp -s "${LOGIN_FILE}.lightxdm.bak" "$TMP_DIR/gnome-expected"; then
  pass "keyring-only preview and uninstall retain the original GNOME block and its backup for a later full uninstall"
else
  fail "keyring-only uninstall with a backed-up GNOME block (preview=$preview, output=$output)"
fi

# The full uninstall must keep both that block and a later, independent user gate.
printf '%s\n' 'session    [success=1 default=ignore] pam_succeed_if.so quiet user != another-user' 'session    optional   pam_env.so readenv=0 user_readenv=0 conffile=/user/session-type.conf' \
  "$gnome_marker extra" 'session    [success=1 default=ignore] pam_succeed_if.so quiet user != -invalid' >>"$LOGIN_FILE"
cp "$LOGIN_FILE" "$TMP_DIR/gnome-preexisting-expected"
if output="$("${gnome_pam_uninstall[@]}" 2>&1)" &&
  cmp -s "$LOGIN_FILE" "$TMP_DIR/gnome-preexisting-expected" &&
  cmp -s "${LOGIN_FILE}.lightxdm.bak" "$TMP_DIR/gnome-expected" && [[ -f "$GNOME_SESSION_TYPE_DEST" ]]; then
  pass "uninstall preserves a backed-up GNOME block, its config and a standalone gate for another user"
else
  fail "uninstall GNOME pre-existing and standalone lines (output=$output)"
fi

# The independent rules are identical to those inside the block. One predates installation.
mapfile -t gnome_uninstall_block < <(gnome_session_type_block "$gnome_user")
cp "$TMP_DIR/gnome-original" "${LOGIN_FILE}.lightxdm.bak"
printf '%s\n' "${gnome_uninstall_block[2]}" >>"${LOGIN_FILE}.lightxdm.bak"
cp "$TMP_DIR/gnome-expected" "$LOGIN_FILE"
cp "$TMP_DIR/gnome-original" "$TMP_DIR/gnome-unmarked"
printf '%s\n' "${gnome_uninstall_block[@]:1}" >>"$LOGIN_FILE"
printf '%s\n' "${gnome_uninstall_block[@]:1}" >>"$TMP_DIR/gnome-unmarked"
for gnome_count in 4 0; do
  if preview="$("${gnome_uninstall_preview[@]}" --json)" &&
    python3 -c '
import json, sys
d = json.load(sys.stdin)
assert d["pam"]["gnome_lines_to_remove"] == int(sys.argv[1]), d["pam"]
assert d["gnome_session_type"]["status"] == "kept", d["gnome_session_type"]
' "$gnome_count" <<<"$preview" &&
    output="$("${gnome_pam_uninstall[@]}" 2>&1)" && cmp -s "$LOGIN_FILE" "$TMP_DIR/gnome-unmarked" &&
    cmp -s "$GNOME_SESSION_TYPE_DEST" "$REPO_ROOT/pam/gnome-session-type.conf"; then
    pass "GNOME uninstall previews and removes $gnome_count block lines while preserving identical standalone rules"
  else
    fail "GNOME uninstall with $gnome_count block lines (preview=$preview, output=$output)"
  fi
  rm -f -- "${LOGIN_FILE}.lightxdm.bak"
done

# Removing the whole block would also remove the last copy of a backed-up gate.
cp "$TMP_DIR/gnome-expected" "$LOGIN_FILE"
cp "$TMP_DIR/gnome-original" "${LOGIN_FILE}.lightxdm.bak"
printf '%s\n' "${gnome_uninstall_block[2]}" >>"${LOGIN_FILE}.lightxdm.bak"
if ! output="$("${gnome_pam_uninstall[@]}" 2>&1)" && [[ "$output" == *"Review the block"* ]] &&
  cmp -s "$LOGIN_FILE" "$TMP_DIR/gnome-expected" && [[ -f "$GNOME_SESSION_TYPE_DEST" ]]; then
  pass "uninstall keeps a GNOME block for review when it contains the last copy of an original PAM rule"
else
  fail "uninstall GNOME block overlapping the original PAM rules (output=$output)"
fi

# A damaged second block stops the entire PAM edit, including a valid first block.
cp "$TMP_DIR/gnome-original" "${LOGIN_FILE}.lightxdm.bak"
cp "$TMP_DIR/gnome-expected" "$LOGIN_FILE"
printf '%s\n' "$PAM_GNOME_KEYRING_AUTH" "$gnome_marker" "${gnome_uninstall_block[1]}" \
  '# administrator comment' "${gnome_uninstall_block[@]:2}" >>"$LOGIN_FILE"
cp "$LOGIN_FILE" "$TMP_DIR/gnome-uninstall-damaged"
printf 'base\n' >"$PAM_LOGIN_BASE_STATE"
if preview="$("${gnome_uninstall_preview[@]}" --json)" &&
  python3 -c '
import json, sys
d = json.load(sys.stdin)
pam = d["pam"]
assert pam["status"] == "needs-review" and pam["lightxdm_lines_to_remove"] == 0 and pam["keep_backup"], pam
assert d["gnome_session_type"]["status"] == d["pam_login_base_state"]["status"] == "kept", d
assert any("Review the block" in w for w in d["warnings"]), d["warnings"]
' <<<"$preview" &&
  ! output="$("${gnome_pam_uninstall[@]}" 2>&1)" && [[ "$output" == *"Edited lightXDM GNOME block in $LOGIN_FILE"* ]] &&
  cmp -s "$LOGIN_FILE" "$TMP_DIR/gnome-uninstall-damaged" && cmp -s "${LOGIN_FILE}.lightxdm.bak" "$TMP_DIR/gnome-original" &&
  cmp -s "$GNOME_SESSION_TYPE_DEST" "$REPO_ROOT/pam/gnome-session-type.conf" && [[ "$(<"$PAM_LOGIN_BASE_STATE")" == base ]]; then
  pass "preview and uninstall flag a damaged GNOME block before changing PAM or its supporting config"
else
  fail "uninstall damaged GNOME block (preview=$preview, output=$output)"
fi
cp "$TMP_DIR/gnome-original" "$LOGIN_FILE"
rm -f -- "${LOGIN_FILE}.lightxdm.bak" "$GNOME_SESSION_TYPE_DEST" "$PAM_LOGIN_BASE_STATE"

# An early VM driver crash must not reuse a previous run's successful result.
if [[ -r /dev/kvm && -w /dev/kvm ]]; then
  qemu_stale_bin="$TMP_DIR/qemu_stale/bin"
  qemu_stale_vm="$TMP_DIR/qemu_stale/vm"
  mkdir -p "$qemu_stale_bin" "$qemu_stale_vm/run-plasma"
  printf '%s\n' 'PASS: plasma: stale' 'DONE pass=1 fail=0' >"$qemu_stale_vm/run-plasma/result"

  cat >"$qemu_stale_bin/docker" <<'EOF'
#!/usr/bin/env bash
if [[ "$1" == info ]]; then
  exit 0
elif [[ "$1" == run ]]; then
  touch "$LIGHTXDM_VM_DIR/BUILD_DONE"
  exit 0
fi
exit 1
EOF
  for qemu_stale_tool in qemu-system-x86_64 ssh; do
    cat >"$qemu_stale_bin/$qemu_stale_tool" <<'EOF'
#!/usr/bin/env bash
exit 0
EOF
  done
  cat >"$qemu_stale_bin/ssh-keygen" <<'EOF'
#!/usr/bin/env bash
while [[ $# -gt 0 ]]; do
  if [[ "$1" == -f ]]; then
    touch "$2"
    printf 'ssh-ed25519 stub-%s-%s\n' "$$" "$RANDOM" >"$2.pub"
    exit 0
  fi
  shift
done
exit 0
EOF
  cat >"$qemu_stale_bin/python3" <<'EOF'
#!/usr/bin/env bash
exit 1
EOF
  chmod +x "$qemu_stale_bin/docker" "$qemu_stale_bin/qemu-system-x86_64" \
    "$qemu_stale_bin/ssh" "$qemu_stale_bin/ssh-keygen" "$qemu_stale_bin/python3"

  set +e
  output="$(
    export PATH="$qemu_stale_bin:$PATH" LIGHTXDM_VM_DIR="$qemu_stale_vm"
    bash "$REPO_ROOT/tests/qemu-arch.sh" plasma 2>&1
  )"
  status=$?
  set -e
  if [[ $status -eq 1 && "$output" == *"FAIL: plasma: the VM test did not finish"* &&
    "$output" != *"PASS: plasma: stale"* ]]; then
    pass "qemu-arch.sh rejects a stale result when the VM driver exits before writing a result"
  else
    fail "qemu-arch.sh stale result after early driver exit (status=$status, output=$output)"
  fi
else
  skip "qemu-arch.sh stale result after early driver exit (/dev/kvm is not accessible)"
fi
# A +package lane builds the package in a temporary clone that carries the staged and unstaged
# changes, hands it to the VM directory, and leaves the checkout's aur/ untouched.
if [[ -r /dev/kvm && -w /dev/kvm && -e "$REPO_ROOT/.git" ]] && git -C "$REPO_ROOT" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
  qemu_pkg="$TMP_DIR/qemu_pkg"
  mkdir -p "$qemu_pkg/bin" "$qemu_pkg/vm" "$qemu_pkg/tmp"
  git clone --quiet "$REPO_ROOT" "$qemu_pkg/repo"
  cp -- "$REPO_ROOT/tests/qemu-arch.sh" "$qemu_pkg/repo/tests/qemu-arch.sh"
  echo "<!-- unstaged marker -->" >>"$qemu_pkg/repo/README.md"
  echo "staged marker" >"$qemu_pkg/repo/staged-new-file"
  git -C "$qemu_pkg/repo" add -- staged-new-file
  cat >"$qemu_pkg/bin/docker" <<'EOF'
#!/usr/bin/env bash
if [[ "$1" == info ]]; then
  exit 0
elif [[ "$1" == run ]]; then
  touch "$LIGHTXDM_VM_DIR/BUILD_DONE"
  exit 0
fi
exit 1
EOF
  for qemu_pkg_tool in qemu-system-x86_64 ssh makepkg; do
    printf '%s\n' '#!/usr/bin/env bash' 'exit 0' >"$qemu_pkg/bin/$qemu_pkg_tool"
  done
  cat >"$qemu_pkg/bin/ssh-keygen" <<'EOF'
#!/usr/bin/env bash
while [[ $# -gt 0 ]]; do
  if [[ "$1" == -f ]]; then
    touch "$2"
    printf 'ssh-ed25519 stub-%s-%s\n' "$$" "$RANDOM" >"$2.pub"
    exit 0
  fi
  shift
done
exit 0
EOF
  printf '%s\n' '#!/usr/bin/env bash' 'exit 1' >"$qemu_pkg/bin/python3"
  cat >"$qemu_pkg/bin/aurgen" <<'EOF'
#!/usr/bin/env bash
{
  echo "cwd=$PWD"
  echo "args=$*"
  grep -q 'unstaged marker' README.md && echo "unstaged-change-present"
  git ls-files --error-unmatch staged-new-file >/dev/null 2>&1 && echo "new-file-tracked"
} >>"$AURGEN_STUB_LOG"
mkdir -p aur && echo "stub package" >aur/lightxdm-1.0.0-1-any.pkg.tar.zst
EOF
  chmod +x "$qemu_pkg"/bin/*
  set +e
  output="$(
    export PATH="$qemu_pkg/bin:$PATH" LIGHTXDM_VM_DIR="$qemu_pkg/vm" TMPDIR="$qemu_pkg/tmp" \
      AURGEN_STUB_LOG="$qemu_pkg/aurgen.log"
    bash "$qemu_pkg/repo/tests/qemu-arch.sh" xfce+package 2>&1
  )"
  status=$?
  set -e
  qemu_pkg_log="$(cat "$qemu_pkg/aurgen.log" 2>/dev/null || true)"
  if [[ "$output" == *"Building the lightxdm package"* &&
    "$(cat "$qemu_pkg/vm/lightxdm.pkg.tar.zst" 2>/dev/null)" == "stub package" &&
    "$qemu_pkg_log" == *"cwd=$qemu_pkg/tmp/"* && "$qemu_pkg_log" == *"args=--build-only local"* &&
    "$qemu_pkg_log" == *"unstaged-change-present"* && "$qemu_pkg_log" == *"new-file-tracked"* &&
    -z "$(git -C "$qemu_pkg/repo" status --porcelain --ignored -- aur)" && -z "$(ls -A "$qemu_pkg/tmp")" &&
    "$output" == *"FAIL: xfce+package: the VM test did not finish"* ]]; then
    pass "qemu-arch.sh +package builds the package in a temporary clone with the uncommitted changes and leaves aur/ untouched"
  else
    fail "qemu-arch.sh +package build (status=$status, aurgen=$qemu_pkg_log, output=$output)"
  fi
elif [[ -r /dev/kvm && -w /dev/kvm ]]; then
  skip "qemu-arch.sh +package build (not a git checkout)"
else
  skip "qemu-arch.sh +package build (/dev/kvm is not accessible)"
fi

# Exercise the wrapper on hosts without KVM. The copied wrapper checks a fixture device and all guests are stubs.
test_qemu_image_cache() {
  local qemu_fixture="$TMP_DIR/qemu_rebuild/repo"
  mkdir -p "$qemu_fixture/tests"
  touch "$qemu_fixture/kvm"
  # shellcheck disable=SC2016  # The fixture script expands its own $REPO_ROOT.
  sed 's|/dev/kvm|$REPO_ROOT/kvm|g' "$REPO_ROOT/tests/qemu-arch.sh" >"$qemu_fixture/tests/qemu-arch.sh"
  ln -s "$REPO_ROOT/install.sh" "$REPO_ROOT/lib" "$qemu_fixture/"
  ln -s "$REPO_ROOT/tests/qemu" "$qemu_fixture/tests/"
  qemu_rebuild_bin="$TMP_DIR/qemu_rebuild/bin"
  qemu_rebuild_vm="$TMP_DIR/qemu_rebuild/vm"
  qemu_rebuild_log="$TMP_DIR/qemu_rebuild/docker-runs.log"
  qemu_rebuild_marker="$TMP_DIR/qemu_rebuild/dockerenv"
  qemu_rebuild_mountinfo="$TMP_DIR/qemu_rebuild/mountinfo"
  mkdir -p "$qemu_rebuild_bin" "$qemu_rebuild_vm"
  : >"$qemu_rebuild_marker"
  printf '36 25 0:31 / /out rw,relatime - ext4 /dev/sda1 rw\n' >"$qemu_rebuild_mountinfo"

  cat >"$qemu_rebuild_bin/docker" <<EOF
#!/usr/bin/env bash
if [[ "\$1" == info ]]; then
  exit 0
elif [[ "\$1" == run ]]; then
  echo "run" >>"$qemu_rebuild_log"
  qemu_container_token=""
  while [[ \$# -gt 0 ]]; do
    if [[ "\$1" == -e ]]; then
      shift
      case "\${1:-}" in
        LIGHTXDM_IN_CONTAINER=*)
          qemu_container_token="\${1#LIGHTXDM_IN_CONTAINER=}"
          ;;
      esac
    elif [[ "\$1" == -v ]]; then
      shift
      case "\${1%%:*}" in
        "$TMP_DIR/qemu_rebuild/"*) ;;
        *) touch "$TMP_DIR/qemu_rebuild/invalid-mount" ;;
      esac
    fi
    shift
  done
  if [[ -n "\$qemu_container_token" ]] &&
    bash "$REPO_ROOT/tests/qemu/build-image.sh" --check-confinement \
      "\$qemu_container_token" "$qemu_rebuild_marker" "$TMP_DIR/qemu_rebuild/missing-marker" "$qemu_rebuild_mountinfo"; then
    echo "token=\$qemu_container_token" >>"$qemu_rebuild_log"
  else
    touch "$TMP_DIR/qemu_rebuild/invalid-token"
    exit 1
  fi
  for file in root.img vmlinuz initramfs.img host_key.pub; do
    echo "stub \$file" >"\$LIGHTXDM_VM_DIR/\$file"
  done
  touch "\$LIGHTXDM_VM_DIR/BUILD_DONE"
  exit 0
fi
exit 1
EOF
  for qemu_rebuild_tool in qemu-system-x86_64 ssh; do
    cat >"$qemu_rebuild_bin/$qemu_rebuild_tool" <<'EOF'
#!/usr/bin/env bash
exit 0
EOF
  done
  cat >"$qemu_rebuild_bin/ssh-keygen" <<'EOF'
#!/usr/bin/env bash
while [[ $# -gt 0 ]]; do
  if [[ "$1" == -f ]]; then
    touch "$2"
    printf 'ssh-ed25519 stub-%s-%s\n' "$$" "$RANDOM" >"$2.pub"
    exit 0
  fi
  shift
done
exit 0
EOF
  cat >"$qemu_rebuild_bin/python3" <<'EOF'
#!/usr/bin/env bash
printf 'PASS: %s: stub guest\nDONE pass=1 fail=0\n' "$3" >"$5/run-$3/result"
EOF
  chmod +x "$qemu_rebuild_bin/docker" "$qemu_rebuild_bin/qemu-system-x86_64" \
    "$qemu_rebuild_bin/ssh" "$qemu_rebuild_bin/ssh-keygen" "$qemu_rebuild_bin/python3"

  local -a wrapper=(env PATH="$qemu_rebuild_bin:$PATH" LIGHTXDM_VM_DIR="$qemu_rebuild_vm"
    bash "$qemu_fixture/tests/qemu-arch.sh")
  set +e
  "${wrapper[@]}" xfce >/dev/null 2>&1
  rm -f "$qemu_rebuild_log"
  "${wrapper[@]}" xfce >/dev/null 2>&1
  reused_without_docker=0
  [[ ! -e "$qemu_rebuild_log" ]] && reused_without_docker=1
  local file damage missed=""
  for file in root.img vmlinuz initramfs.img host_key.pub; do
    for damage in missing empty; do
      rm -f "$qemu_rebuild_log" "$qemu_rebuild_vm/$file"
      [[ "$damage" != empty ]] || : >"$qemu_rebuild_vm/$file"
      if ! "${wrapper[@]}" xfce >/dev/null 2>&1 || [[ ! -s "$qemu_rebuild_vm/$file" || ! -s "$qemu_rebuild_log" ]]; then
        missed+=" $damage $file"
      fi
    done
  done
  rm -f "$qemu_rebuild_log"
  # The image holds the old public key: a lost key pair, or a lost id_vm.pub alone, must rebuild it.
  rm -f "$qemu_rebuild_vm/id_vm" "$qemu_rebuild_vm/id_vm.pub"
  "${wrapper[@]}" xfce >/dev/null 2>&1
  rebuilt_for_lost_key=0
  [[ -f "$qemu_rebuild_log" ]] && grep -Fxq "run" "$qemu_rebuild_log" && rebuilt_for_lost_key=1
  rm -f "$qemu_rebuild_log" "$qemu_rebuild_vm/id_vm.pub"
  "${wrapper[@]}" xfce >/dev/null 2>&1
  rebuilt_for_lost_pub=0
  [[ -f "$qemu_rebuild_log" && -s "$qemu_rebuild_vm/id_vm.pub" ]] && grep -Fxq "run" "$qemu_rebuild_log" &&
    rebuilt_for_lost_pub=1
  rm -f "$qemu_rebuild_log"
  "${wrapper[@]}" --rebuild-image xfce >/dev/null 2>&1
  rebuilt_with_docker=0
  if [[ -f "$qemu_rebuild_log" && ! -e "$TMP_DIR/qemu_rebuild/invalid-token" ]] &&
    grep -Fxq "run" "$qemu_rebuild_log" && grep -Fxq "token=1" "$qemu_rebuild_log"; then
    rebuilt_with_docker=1
  fi
  rm -f "$qemu_rebuild_log"
  (
    cd "$TMP_DIR/qemu_rebuild" || exit 1
    PATH="$qemu_rebuild_bin:$PATH" LIGHTXDM_VM_DIR=relative-vm \
      bash "$qemu_fixture/tests/qemu-arch.sh" xfce >/dev/null 2>&1
  )
  relative_mounts_ok=0
  if [[ -f "$qemu_rebuild_log" && -f "$TMP_DIR/qemu_rebuild/relative-vm/build-image.sh" ]] &&
    grep -Fxq "run" "$qemu_rebuild_log" && grep -Fxq "token=1" "$qemu_rebuild_log" &&
    [[ ! -e "$TMP_DIR/qemu_rebuild/invalid-mount" && ! -e "$TMP_DIR/qemu_rebuild/invalid-token" ]]; then
    relative_mounts_ok=1
  fi
  set -e
  if [[ -z "$missed" ]]; then
    pass "qemu-arch.sh rebuilds a stamped image for each missing or empty boot file"
  else
    fail "qemu-arch.sh reused an incomplete image ($missed)"
  fi
  if [[ $reused_without_docker -eq 1 && $rebuilt_with_docker -eq 1 ]]; then
    pass "qemu-arch.sh --rebuild-image forces image rebuild while a plain run reuses it"
  else
    fail "qemu-arch.sh --rebuild-image (reused=$reused_without_docker, rebuilt=$rebuilt_with_docker)"
  fi
  if [[ $rebuilt_for_lost_key -eq 1 && $rebuilt_for_lost_pub -eq 1 ]]; then
    pass "qemu-arch.sh rebuilds the image when it regenerates the harness SSH key"
  else
    fail "qemu-arch.sh image rebuild for a new SSH key (after losing the pair=$rebuilt_for_lost_key, after losing id_vm.pub=$rebuilt_for_lost_pub)"
  fi
  if [[ $relative_mounts_ok -eq 1 ]]; then
    pass "qemu-arch.sh resolves relative VM directory mounts"
  else
    fail "qemu-arch.sh resolves relative VM directory mounts"
  fi

  # Start a second wrapper at the first one's final result read, after its VM jobs have exited.
  cat >"$qemu_rebuild_bin/grep" <<'EOF'
#!/usr/bin/env bash
if [[ -n ${COMPETING_WRAPPER:-} && ${2:-} == '^DONE' ]]; then
  COMPETING_WRAPPER= timeout 5 bash "$COMPETING_WRAPPER" --rebuild-image xfce >"$LIGHTXDM_VM_DIR/contender.out" 2>&1
  echo "$?" >"$LIGHTXDM_VM_DIR/contender.status"
fi
command -p grep "$@"
EOF
  chmod +x "$qemu_rebuild_bin/grep"
  rm -f "$qemu_rebuild_log"
  if output="$(COMPETING_WRAPPER="$qemu_fixture/tests/qemu-arch.sh" "${wrapper[@]}" xfce 2>&1)" &&
    [[ "$output" == *"PASS: xfce: stub guest"* && ! -e "$qemu_rebuild_log" &&
      "$(<"$qemu_rebuild_vm/contender.status")" == 1 ]] && grep -Fq 'VM directory is in use' "$qemu_rebuild_vm/contender.out"; then
    pass "qemu-arch.sh excludes another wrapper through result collection"
  else
    fail "qemu-arch.sh contention during result collection (output=$output)"
  fi
}
test_qemu_image_cache

# A failing docker stub and a temporary VM dir keep a missed duplicate check from reaching real VMs.
qemu_dup_bin="$TMP_DIR/qemu_dup/bin"
mkdir -p "$qemu_dup_bin"
printf '#!/usr/bin/env bash\nexit 1\n' >"$qemu_dup_bin/docker"
chmod +x "$qemu_dup_bin/docker"
set +e
output="$(PATH="$qemu_dup_bin:$PATH" LIGHTXDM_VM_DIR="$TMP_DIR/qemu_dup/vm" \
  bash "$REPO_ROOT/tests/qemu-arch.sh" xfce xfce 2>"$TMP_DIR/qemu-duplicate-stderr")"
status=$?
set -e
if [[ $status -eq 1 && -z "$output" ]] &&
  grep -Fq 'Duplicate desktop: xfce' "$TMP_DIR/qemu-duplicate-stderr"; then
  pass "qemu-arch.sh rejects duplicate desktop specs"
else
  fail "qemu-arch.sh duplicate desktop (status=$status, stdout=$output, stderr=$(cat "$TMP_DIR/qemu-duplicate-stderr"))"
fi

# Keep the checkout disposable so a missed VM-dir check cannot write into the source tree.
qemu_checkout="$TMP_DIR/qemu_dup/checkout"
mkdir -p "$qemu_checkout/tests"
cp -- "$REPO_ROOT/tests/qemu-arch.sh" "$qemu_checkout/tests/"
ln -s "$qemu_checkout" "$qemu_checkout-link"
for qemu_storage in "$qemu_checkout" "$qemu_checkout-link"; do
  if ! output="$(PATH="$qemu_dup_bin:$PATH" LIGHTXDM_VM_DIR="$qemu_storage" \
    bash "$qemu_checkout/tests/qemu-arch.sh" xfce 2>&1)" &&
    [[ "$output" == *"LIGHTXDM_VM_DIR must differ from the checkout root"* &&
      ! -e "$qemu_checkout/pkgcache" && ! -e "$qemu_checkout/id_vm" && ! -e "$qemu_checkout/pkgs.txt" ]]; then
    pass "qemu-arch.sh rejects ${qemu_storage##*/} as VM storage before writing"
  else
    fail "qemu-arch.sh checkout as VM storage ($qemu_storage, output=$output)"
  fi
done

# Missing integration prerequisites skip by default and fail in strict mode.
strict_int_dir="$TMP_DIR/strict_int"
mkdir -p "$strict_int_dir/bin"
cat >"$strict_int_dir/bin/docker" <<'EOF'
#!/usr/bin/env bash
echo "docker $*" >>"$STRICT_INT_DOCKER_LOG"
exit 1
EOF
chmod +x "$strict_int_dir/bin/docker"
strict_int_env=(env PATH="$strict_int_dir/bin:$PATH" LIGHTXDM_VM_DIR="$strict_int_dir/vm"
  STRICT_INT_DOCKER_LOG="$strict_int_dir/docker.log")

set +e
strict_default_output="$("${strict_int_env[@]}" bash "$REPO_ROOT/tests/docker-arch.sh" 2>&1)"
strict_default_status=$?
strict_flag_output="$("${strict_int_env[@]}" bash "$REPO_ROOT/tests/docker-arch.sh" --strict 2>&1)"
strict_flag_status=$?
strict_env_output="$("${strict_int_env[@]}" LIGHTXDM_STRICT_TESTS=1 bash "$REPO_ROOT/tests/docker-arch.sh" 2>&1)"
strict_env_status=$?
rm -f "$strict_int_dir/docker.log"
strict_help_output="$("${strict_int_env[@]}" bash "$REPO_ROOT/tests/docker-arch.sh" --help 2>&1)"
strict_help_status=$?
strict_help_no_docker=0
[[ ! -e "$strict_int_dir/docker.log" ]] && strict_help_no_docker=1
strict_unknown_output="$("${strict_int_env[@]}" bash "$REPO_ROOT/tests/docker-arch.sh" --bogus 2>&1)"
strict_unknown_status=$?
strict_unknown_no_docker=0
[[ ! -e "$strict_int_dir/docker.log" ]] && strict_unknown_no_docker=1
strict_qemu_output="$("${strict_int_env[@]}" bash "$REPO_ROOT/tests/qemu-arch.sh" --strict xfce 2>&1)"
strict_qemu_status=$?
set -e
if [[ $strict_default_status -eq 0 && "$strict_default_output" == *"SKIP: docker is unavailable"* &&
  $strict_flag_status -eq 1 && "$strict_flag_output" == *"SKIP: docker is unavailable"* &&
  $strict_env_status -eq 1 && "$strict_env_output" == *"SKIP: docker is unavailable"* &&
  $strict_help_status -eq 0 && "$strict_help_output" == *"Usage"* && $strict_help_no_docker -eq 1 &&
  $strict_unknown_status -eq 1 && "$strict_unknown_output" == *"Unknown argument: --bogus"* &&
  "$strict_unknown_output" == *"Usage"* && $strict_unknown_no_docker -eq 1 &&
  $strict_qemu_status -eq 1 && "$strict_qemu_output" == *"SKIP: "* &&
  "$strict_qemu_output" != *"Unknown desktop"* ]]; then
  pass "Docker and QEMU strict mode fails on skips; Docker help and unknown arguments avoid Docker"
else
  fail "Integration strict mode (default=$strict_default_status: $strict_default_output; flag=$strict_flag_status: $strict_flag_output; env=$strict_env_status: $strict_env_output; help=$strict_help_status, no Docker=$strict_help_no_docker: $strict_help_output; unknown=$strict_unknown_status, no Docker=$strict_unknown_no_docker: $strict_unknown_output; qemu=$strict_qemu_status: $strict_qemu_output)"
fi

# Inspect the hooks from the resolved packages, including a dependency and an unrelated hook
# whose trigger mentions tmpfiles. The pacstrap stub observes the masks at installation time.
image_fixture="$TMP_DIR/image_hooks"
image_members=usr/share/libalpm/hooks
mkdir -p "$image_fixture/pkg/$image_members"
write_image_hook() {
  printf '%s\n' '[Trigger]' 'Type = Path' 'Operation = Install' 'Target = usr/lib/tmpfiles.d/*.conf' \
    '[Action]' 'When = PostTransaction' '# Exec = /usr/bin/systemd-tmpfiles --create' "Exec = $2" \
    > "$image_fixture/pkg/$image_members/$1"
}
write_image_hook 72-prepare-devices.hook '/usr/share/libalpm/scripts/systemd-hook tmpfiles'
write_image_hook 81-create-runtime.hook '"/usr/bin/systemd-tmpfiles" --create'
write_image_hook 40-refresh-cache.hook '/usr/share/libalpm/scripts/systemd-hook hwdb'
printf '[Action]\n' > "$image_fixture/pkg/$image_members/99-unreadable-action.hook"
tar -cf "$image_fixture/base.pkg.tar" -C "$image_fixture/pkg" "$image_members/40-refresh-cache.hook"
tar -cf "$image_fixture/dependency.pkg.tar" -C "$image_fixture/pkg" \
  "$image_members/72-prepare-devices.hook" "$image_members/81-create-runtime.hook"
tar -cf "$image_fixture/bad.pkg.tar" -C "$image_fixture/pkg" "$image_members/99-unreadable-action.hook"

run_image_hook_fixture() (
  # shellcheck source=tests/qemu/build-image.sh disable=SC1091
  source "$REPO_ROOT/tests/qemu/build-image.sh"
  local scenario=$1 dir="$image_fixture/$1"
  mkdir -p "$dir/root/var/log"
  if [[ "$scenario" == mask-failure ]]; then
    mkdir -p "$dir/masks/81-create-runtime.hook"
  fi
  # shellcheck disable=SC2317,SC2329  # called by the sourced image builder
  pacman() {
    [[ " $* " == *" --root $dir/root "* && " $* " == *" --config $dir/pacman.conf "* ]] || return 1
    case " $* " in
      *" -Sw -- base fixture-desktop ") return 0 ;;
      *" -Sp "*" -- base fixture-desktop ")
        printf '%s\n' "$image_fixture/base.pkg.tar"
        [[ "$scenario" != no-tmpfiles ]] || return 0
        printf '%s\n' "$image_fixture/dependency.pkg.tar"
        if [[ "$scenario" == bad-action ]]; then printf '%s\n' "$image_fixture/bad.pkg.tar"; fi
        if [[ "$scenario" == missing-archive ]]; then printf '%s\n' "$image_fixture/missing.pkg.tar"; fi
        ;;
      *) return 1 ;;
    esac
  }
  # shellcheck disable=SC2317,SC2329  # called by the sourced image builder
  pacstrap() {
    : > "$dir/pacstrap-called"
    [[ "$*" == "-C $dir/pacman.conf -c -K $dir/root base fixture-desktop" &&
      "$dir/masks/72-prepare-devices.hook" -ef /dev/null &&
      "$dir/masks/81-create-runtime.hook" -ef /dev/null &&
      ! -e "$dir/masks/40-refresh-cache.hook" ]] || return 1
    local logged=40-refresh-cache.hook
    [[ "$scenario" != logged ]] || logged=72-prepare-devices.hook
    echo "[ALPM] running '$logged'..." > "$dir/root/var/log/pacman.log"
  }
  install_image_packages "$dir/root" "$dir/pacman.conf" "$image_fixture" "$dir/masks" base fixture-desktop
)

for hook_case in protected bad-action missing-archive no-tmpfiles mask-failure logged; do
  status=0
  output=$(run_image_hook_fixture "$hook_case" 2>&1) || status=$?
  called="$image_fixture/$hook_case/pacstrap-called"
  case "$hook_case" in
    protected) [[ $status -eq 0 && -f "$called" ]] ;;
    bad-action) [[ $status -ne 0 && ! -e "$called" && "$output" == *99-unreadable-action.hook* ]] ;;
    missing-archive) [[ $status -ne 0 && ! -e "$called" && "$output" == *missing.pkg.tar* ]] ;;
    no-tmpfiles) [[ $status -ne 0 && ! -e "$called" && "$output" == *tmpfiles* ]] ;;
    mask-failure) [[ $status -ne 0 && ! -e "$called" && "$output" == *81-create-runtime.hook* ]] ;;
    logged) [[ $status -ne 0 && -f "$called" && "$output" == *72-prepare-devices.hook* ]] ;;
  esac || {
    fail "build-image.sh tmpfiles hook protection ($hook_case, status=$status, output=$output)"
    continue
  }
  pass "build-image.sh tmpfiles hook protection ($hook_case)"
done

# Hermetic guest-entrypoint refusal, 3-of-3 confinement probe, and wrapper token handoff checks.
guest_conf_dir="$TMP_DIR/guest_confinement"
guest_conf_bin="$guest_conf_dir/bin"
guest_conf_wrap_bin="$guest_conf_dir/wrap_bin"
guest_conf_stub_log="$guest_conf_dir/mutating-stubs.log"
guest_conf_marker1="$guest_conf_dir/dockerenv"
guest_conf_marker2="$guest_conf_dir/containerenv"
guest_conf_missing1="$guest_conf_dir/no-marker-1"
guest_conf_missing2="$guest_conf_dir/no-marker-2"
guest_conf_marker_dir="$guest_conf_dir/marker-dir"
guest_conf_mountinfo_repo="$guest_conf_dir/mountinfo-repo"
guest_conf_mountinfo_out="$guest_conf_dir/mountinfo-out"
guest_conf_mountinfo_bad="$guest_conf_dir/mountinfo-bad"
mkdir -p "$guest_conf_bin" "$guest_conf_wrap_bin" "$guest_conf_marker_dir"
: >"$guest_conf_marker1"
: >"$guest_conf_marker2"
cat >"$guest_conf_mountinfo_repo" <<'EOF'
36 25 0:31 / / rw,relatime - overlay overlay rw
42 36 8:1 /work/lightXDM /repo ro,relatime - ext4 /dev/sda1 rw
EOF
cat >"$guest_conf_mountinfo_out" <<'EOF'
36 25 0:31 / / rw,relatime - overlay overlay rw
43 36 8:1 /cache/lightxdm-vm /out rw,relatime - ext4 /dev/sda1 rw
EOF
cat >"$guest_conf_mountinfo_bad" <<'EOF'
36 25 0:31 / / rw,relatime - overlay overlay rw
44 36 8:1 /repo /mnt/host ro,relatime - ext4 /dev/sda1 rw
45 36 8:1 /out /mnt/out rw,relatime - ext4 /dev/sda1 rw
46 36 8:1 / /repo/sub ro,relatime - ext4 /dev/sda1 rw
47 36 8:1 / /out/sub rw,relatime - ext4 /dev/sda1 rw
# 48 36 8:1 / /repo ro,relatime - ext4 /dev/sda1 rw
# 49 36 8:1 / /out rw,relatime - ext4 /dev/sda1 rw
EOF

for guest_mut_tool in pacman useradd chpasswd pacstrap arch-chroot mkfs.ext4; do
  cat >"$guest_conf_bin/$guest_mut_tool" <<EOF
#!/usr/bin/env bash
echo "$guest_mut_tool \$*" >>"$guest_conf_stub_log"
exit 0
EOF
  chmod +x "$guest_conf_bin/$guest_mut_tool"
done

guest_refusal_ok=1
guest_refusal_report=""
set +e
docker_direct_out="$(env -u LIGHTXDM_IN_CONTAINER PATH="$guest_conf_bin:$PATH" \
  bash "$REPO_ROOT/tests/docker-arch.sh" --in-container 2>"$guest_conf_dir/docker-direct.err")"
docker_direct_rc=$?
docker_direct_err="$(cat "$guest_conf_dir/docker-direct.err")"
docker_host_tok_out="$(LIGHTXDM_IN_CONTAINER=1 PATH="$guest_conf_bin:$PATH" \
  bash "$REPO_ROOT/tests/docker-arch.sh" --in-container 2>"$guest_conf_dir/docker-host-tok.err")"
docker_host_tok_rc=$?
docker_host_tok_err="$(cat "$guest_conf_dir/docker-host-tok.err")"
build_direct_out="$(env -u LIGHTXDM_IN_CONTAINER PATH="$guest_conf_bin:$PATH" \
  bash "$REPO_ROOT/tests/qemu/build-image.sh" 1000 1000 2>"$guest_conf_dir/build-direct.err")"
build_direct_rc=$?
build_direct_err="$(cat "$guest_conf_dir/build-direct.err")"
build_host_tok_out="$(LIGHTXDM_IN_CONTAINER=1 PATH="$guest_conf_bin:$PATH" \
  bash "$REPO_ROOT/tests/qemu/build-image.sh" 1000 1000 2>"$guest_conf_dir/build-host-tok.err")"
build_host_tok_rc=$?
build_host_tok_err="$(cat "$guest_conf_dir/build-host-tok.err")"
set -e

if [[ $docker_direct_rc -ne 1 || -n "$docker_direct_out" ||
  "$docker_direct_err" != *"Error: refusing --in-container execution outside the wrapper-launched container (missing or invalid LIGHTXDM_IN_CONTAINER token). Run 'bash tests/docker-arch.sh' instead."* ]]; then
  guest_refusal_ok=0
  guest_refusal_report+=" [docker-direct rc=$docker_direct_rc out=$docker_direct_out err=$docker_direct_err]"
fi
if [[ $docker_host_tok_rc -ne 1 || -n "$docker_host_tok_out" ||
  "$docker_host_tok_err" != *"Error: refusing --in-container execution"* ||
  "$docker_host_tok_err" != *"Run 'bash tests/docker-arch.sh' instead."* ]]; then
  guest_refusal_ok=0
  guest_refusal_report+=" [docker-host-tok rc=$docker_host_tok_rc out=$docker_host_tok_out err=$docker_host_tok_err]"
fi
if [[ $build_direct_rc -ne 1 || -n "$build_direct_out" ||
  "$build_direct_err" != *"Error: refusing build-image.sh execution outside the wrapper-launched container (missing or invalid LIGHTXDM_IN_CONTAINER token). Run 'bash tests/qemu-arch.sh' instead."* ]]; then
  guest_refusal_ok=0
  guest_refusal_report+=" [build-direct rc=$build_direct_rc out=$build_direct_out err=$build_direct_err]"
fi
if [[ $build_host_tok_rc -ne 1 || -n "$build_host_tok_out" ||
  "$build_host_tok_err" != *"Error: refusing build-image.sh execution"* ||
  "$build_host_tok_err" != *"Run 'bash tests/qemu-arch.sh' instead."* ]]; then
  guest_refusal_ok=0
  guest_refusal_report+=" [build-host-tok rc=$build_host_tok_rc out=$build_host_tok_out err=$build_host_tok_err]"
fi

for bad_uid_gid_case in "none" "one:1000" "three:1000:1000:1000" "alpha-uid:root:1000" \
  "alpha-gid:1000:wheel" "neg-uid:-1:1000" "empty-uid::1000" "empty-gid:1000:"; do
  case "$bad_uid_gid_case" in
    none) bad_uid_gid_args=() ;;
    one:*) bad_uid_gid_args=(1000) ;;
    three:*) bad_uid_gid_args=(1000 1000 1000) ;;
    alpha-uid:*) bad_uid_gid_args=(root 1000) ;;
    alpha-gid:*) bad_uid_gid_args=(1000 wheel) ;;
    neg-uid:*) bad_uid_gid_args=(-1 1000) ;;
    empty-uid:*) bad_uid_gid_args=("" 1000) ;;
    empty-gid:*) bad_uid_gid_args=(1000 "") ;;
  esac
  set +e
  bad_ug_out="$(LIGHTXDM_IN_CONTAINER=1 PATH="$guest_conf_bin:$PATH" \
    bash "$REPO_ROOT/tests/qemu/build-image.sh" "${bad_uid_gid_args[@]}" 2>"$guest_conf_dir/bad-ug.err")"
  bad_ug_rc=$?
  bad_ug_err="$(cat "$guest_conf_dir/bad-ug.err")"
  set -e
  if [[ $bad_ug_rc -ne 1 || -n "$bad_ug_out" ||
    "$bad_ug_err" != *"Error: refusing build-image.sh execution with missing or invalid numeric uid/gid arguments"* ]]; then
    guest_refusal_ok=0
    guest_refusal_report+=" [uid-gid($bad_uid_gid_case) rc=$bad_ug_rc out=$bad_ug_out err=$bad_ug_err]"
  fi
done

if [[ -s "$guest_conf_stub_log" || -e /out/BUILD_FAILED || -e "$guest_conf_dir/BUILD_FAILED" ]]; then
  guest_refusal_ok=0
  guest_refusal_report+=" [stubs=$(cat "$guest_conf_stub_log" 2>/dev/null || true)]"
fi
if [[ $guest_refusal_ok -eq 1 ]]; then
  pass "docker-arch.sh --in-container and qemu/build-image.sh refuse direct host execution and invalid uid/gid without invoking mutating tools"
else
  fail "guest entrypoint direct host refusal:$guest_refusal_report"
fi

guest_probe_ok=1
guest_probe_report=""
for probe_target in "docker-arch|$REPO_ROOT/tests/docker-arch.sh|/repo|$guest_conf_mountinfo_repo|$guest_conf_mountinfo_out" \
  "build-image|$REPO_ROOT/tests/qemu/build-image.sh|/out|$guest_conf_mountinfo_out|$guest_conf_mountinfo_repo"; do
  IFS='|' read -r probe_name probe_script probe_mount probe_good_mi probe_other_mi <<<"$probe_target"

  for bad_tok in "" "0" "invalid"; do
    set +e
    p_out="$(PATH="$guest_conf_bin:$PATH" bash "$probe_script" --check-confinement \
      "$bad_tok" "$guest_conf_marker1" "$guest_conf_missing2" "$probe_good_mi" 2>"$guest_conf_dir/probe.err")"
    p_rc=$?
    p_err="$(cat "$guest_conf_dir/probe.err")"
    set -e
    if [[ $p_rc -ne 1 || -n "$p_out" || "$p_err" != *"missing or invalid LIGHTXDM_IN_CONTAINER token"* ]]; then
      guest_probe_ok=0
      guest_probe_report+=" [$probe_name bad-tok($bad_tok) rc=$p_rc out=$p_out err=$p_err]"
    fi
  done

  for bad_marker_pair in "$guest_conf_missing1|$guest_conf_missing2" "$guest_conf_marker_dir|$guest_conf_missing2"; do
    IFS='|' read -r bm1 bm2 <<<"$bad_marker_pair"
    set +e
    p_out="$(PATH="$guest_conf_bin:$PATH" bash "$probe_script" --check-confinement \
      "1" "$bm1" "$bm2" "$probe_good_mi" 2>"$guest_conf_dir/probe.err")"
    p_rc=$?
    p_err="$(cat "$guest_conf_dir/probe.err")"
    set -e
    if [[ $p_rc -ne 1 || -n "$p_out" || "$p_err" != *"without a container runtime marker"* ]]; then
      guest_probe_ok=0
      guest_probe_report+=" [$probe_name bad-marker($bm1,$bm2) rc=$p_rc out=$p_out err=$p_err]"
    fi
  done

  for unreadable_mi in "$guest_conf_dir/no-such-mountinfo" "$guest_conf_marker_dir"; do
    set +e
    p_out="$(PATH="$guest_conf_bin:$PATH" bash "$probe_script" --check-confinement \
      "1" "$guest_conf_marker1" "$guest_conf_missing2" "$unreadable_mi" 2>"$guest_conf_dir/probe.err")"
    p_rc=$?
    p_err="$(cat "$guest_conf_dir/probe.err")"
    set -e
    if [[ $p_rc -ne 1 || -n "$p_out" || "$p_err" != *"without a readable mountinfo file"* ]]; then
      guest_probe_ok=0
      guest_probe_report+=" [$probe_name unreadable-mi($unreadable_mi) rc=$p_rc out=$p_out err=$p_err]"
    fi
  done

  for wrong_mi in "$guest_conf_mountinfo_bad" "$probe_other_mi"; do
    set +e
    p_out="$(PATH="$guest_conf_bin:$PATH" bash "$probe_script" --check-confinement \
      "1" "$guest_conf_marker1" "$guest_conf_missing2" "$wrong_mi" 2>"$guest_conf_dir/probe.err")"
    p_rc=$?
    p_err="$(cat "$guest_conf_dir/probe.err")"
    set -e
    if [[ $p_rc -ne 1 || -n "$p_out" || "$p_err" != *"without $probe_mount mounted in"* ]]; then
      guest_probe_ok=0
      guest_probe_report+=" [$probe_name wrong-mi($wrong_mi) rc=$p_rc out=$p_out err=$p_err]"
    fi
  done

  set +e
  p_arity_out="$(PATH="$guest_conf_bin:$PATH" bash "$probe_script" --check-confinement "1" "$guest_conf_marker1" 2>"$guest_conf_dir/probe.err")"
  p_arity_rc=$?
  p_arity_err="$(cat "$guest_conf_dir/probe.err")"
  p_comb_out="$(PATH="$guest_conf_bin:$PATH" bash "$probe_script" --in-container --check-confinement 2>"$guest_conf_dir/probe.err")"
  p_comb_rc=$?
  p_comb_err="$(cat "$guest_conf_dir/probe.err")"
  set -e
  if [[ $p_arity_rc -ne 1 || -n "$p_arity_out" || "$p_arity_err" != *"Error: --check-confinement requires 4 arguments"* ||
    $p_comb_rc -ne 1 || -n "$p_comb_out" || "$p_comb_err" != *"Error: --check-confinement cannot be combined with other arguments"* ]]; then
    guest_probe_ok=0
    guest_probe_report+=" [$probe_name cli-validation arity=$p_arity_rc comb=$p_comb_rc]"
  fi

  for good_marker_pair in "$guest_conf_marker1|$guest_conf_missing2" "$guest_conf_missing1|$guest_conf_marker2"; do
    IFS='|' read -r gm1 gm2 <<<"$good_marker_pair"
    set +e
    p_out="$(PATH="$guest_conf_bin:$PATH" bash "$probe_script" --check-confinement \
      "1" "$gm1" "$gm2" "$probe_good_mi" 2>"$guest_conf_dir/probe.err")"
    p_rc=$?
    p_err="$(cat "$guest_conf_dir/probe.err")"
    set -e
    if [[ $p_rc -ne 0 || -n "$p_out" || -n "$p_err" ]]; then
      guest_probe_ok=0
      guest_probe_report+=" [$probe_name accept($gm1,$gm2) rc=$p_rc out=$p_out err=$p_err]"
    fi
  done

  set +e
  (
    export PATH="$guest_conf_bin:$PATH"
    harness_sentinel=0
    pass() { harness_sentinel=42; }
    fail() { harness_sentinel=99; }
    # shellcheck disable=SC1090,SC1091
    source "$probe_script" || exit 10
    pass "keep"
    [[ $harness_sentinel -eq 42 ]] || exit 11
    fail "keep"
    [[ $harness_sentinel -eq 99 ]] || exit 16
    check_confinement "1" "$guest_conf_marker1" "$guest_conf_missing2" "$probe_good_mi" || exit 12
    ! check_confinement "" "$guest_conf_marker1" "$guest_conf_missing2" "$probe_good_mi" 2>/dev/null || exit 13
    ! check_confinement "1" "$guest_conf_missing1" "$guest_conf_missing2" "$probe_good_mi" 2>/dev/null || exit 14
    ! check_confinement "1" "$guest_conf_marker1" "$guest_conf_missing2" "$guest_conf_mountinfo_bad" 2>/dev/null || exit 15
  )
  subshell_rc=$?
  set -e
  if [[ $subshell_rc -ne 0 ]]; then
    guest_probe_ok=0
    guest_probe_report+=" [$probe_name subshell-source rc=$subshell_rc]"
  fi
done

if [[ -s "$guest_conf_stub_log" || -e /out/BUILD_FAILED || -e "$guest_conf_dir/BUILD_FAILED" ]]; then
  guest_probe_ok=0
  guest_probe_report+=" [stubs=$(cat "$guest_conf_stub_log" 2>/dev/null || true)]"
fi
if [[ $guest_probe_ok -eq 1 ]]; then
  pass "docker-arch.sh and qemu/build-image.sh 3-of-3 confinement checks reject each missing signal and accept matching fixtures"
else
  fail "guest entrypoint 3-of-3 confinement checks:$guest_probe_report"
fi

cat >"$guest_conf_wrap_bin/docker" <<EOF
#!/usr/bin/env bash
if [[ "\$1" == info ]]; then
  exit 0
elif [[ "\$1" == run ]]; then
  shift
  docker_token=""
  repo_mount_ok=0
  while [[ \$# -gt 0 ]]; do
    if [[ "\$1" == -e ]]; then
      shift
      case "\${1:-}" in
        LIGHTXDM_IN_CONTAINER=*)
          docker_token="\${1#LIGHTXDM_IN_CONTAINER=}"
          ;;
      esac
    elif [[ "\$1" == -v ]]; then
      shift
      if [[ "\${1:-}" == "$REPO_ROOT:/repo:ro" ]]; then
        repo_mount_ok=1
      fi
    fi
    shift
  done
  if [[ \$repo_mount_ok -eq 1 && -n "\$docker_token" ]] &&
    bash "$REPO_ROOT/tests/docker-arch.sh" --check-confinement \
      "\$docker_token" "$guest_conf_marker1" "$guest_conf_missing2" "$guest_conf_mountinfo_repo"; then
    echo "token=\$docker_token" >"$guest_conf_dir/docker-wrap.log"
    exit 0
  fi
  exit 1
fi
exit 1
EOF
chmod +x "$guest_conf_wrap_bin/docker"

set +e
docker_wrap_out="$(env -u LIGHTXDM_IN_CONTAINER PATH="$guest_conf_wrap_bin:$guest_conf_bin:$PATH" \
  bash "$REPO_ROOT/tests/docker-arch.sh" 2>&1)"
docker_wrap_rc=$?
set -e
if [[ $docker_wrap_rc -eq 0 && -z "$docker_wrap_out" && ! -s "$guest_conf_stub_log" ]] &&
  grep -Fxq "token=1" "$guest_conf_dir/docker-wrap.log" 2>/dev/null; then
  pass "docker-arch.sh passes the container confinement token accepted by its guest entrypoint to docker run"
else
  fail "docker-arch.sh wrapper token handoff (rc=$docker_wrap_rc, log=$(cat "$guest_conf_dir/docker-wrap.log" 2>/dev/null || true), out=$docker_wrap_out)"
fi

qemu_spec_ok=1
qemu_spec_report=""
for valid_spec in xfce:plasma+package xfce:plasma+lightdm xfce:plasma+autologin xfce:plasma+loginmode xfce:plasma+relogin xfce:plasma+recovery; do
  set +e
  spec_out="$("${strict_int_env[@]}" bash "$REPO_ROOT/tests/qemu-arch.sh" "$valid_spec" 2>&1)"
  spec_rc=$?
  spec_strict_out="$("${strict_int_env[@]}" bash "$REPO_ROOT/tests/qemu-arch.sh" --strict "$valid_spec" 2>&1)"
  spec_strict_rc=$?
  set -e
  if [[ $spec_rc -ne 0 || "$spec_out" != *"SKIP: "* || "$spec_out" == *"Unknown desktop"* ||
    $spec_strict_rc -ne 1 || "$spec_strict_out" != *"SKIP: "* || "$spec_strict_out" == *"Unknown desktop"* ]]; then
    qemu_spec_ok=0
    qemu_spec_report+=" [valid $valid_spec rc=$spec_rc/$spec_strict_rc out=$spec_out | $spec_strict_out]"
  fi
done
for bad_spec in "xfce:plasma+bad" "xfce:plasma+" "xfce:+package" ":plasma+package" "xfce:plasma:i3+package" "xfce+autologin+package"; do
  rm -f "$strict_int_dir/docker.log"
  set +e
  bad_spec_out="$("${strict_int_env[@]}" bash "$REPO_ROOT/tests/qemu-arch.sh" "$bad_spec" 2>&1)"
  bad_spec_rc=$?
  set -e
  if [[ $bad_spec_rc -ne 1 || "$bad_spec_out" != *"Unknown desktop: $bad_spec"* ||
    "$bad_spec_out" == *"SKIP:"* || -e "$strict_int_dir/docker.log" ]]; then
    qemu_spec_ok=0
    qemu_spec_report+=" [invalid $bad_spec rc=$bad_spec_rc out=$bad_spec_out]"
  fi
done
rm -f "$strict_int_dir/docker.log"
set +e
dup_combo_out="$("${strict_int_env[@]}" bash "$REPO_ROOT/tests/qemu-arch.sh" xfce:plasma+package xfce:plasma+package 2>&1)"
dup_combo_rc=$?
set -e
if [[ $dup_combo_rc -ne 1 || "$dup_combo_out" != *"Duplicate desktop: xfce:plasma+package"* || -e "$strict_int_dir/docker.log" ]]; then
  qemu_spec_ok=0
  qemu_spec_report+=" [dup xfce:plasma+package rc=$dup_combo_rc out=$dup_combo_out]"
fi
if [[ $qemu_spec_ok -eq 1 ]]; then
  pass "qemu-arch.sh validates <from>:<to>+<mode> specs and rejects malformed combined specs cleanly"
else
  fail "qemu-arch.sh <from>:<to>+<mode> validation:$qemu_spec_report"
fi

# The package launchers run the right script with the right option; LIGHTXDM_DIR points them here.
# An existing but empty HOME: the installer refuses a missing one before it looks for saved choices.
mkdir -p "$TMP_DIR/launcher_home"
launcher_report=""
for launcher_case in "lightxdm-install|--help|0|Usage: bash $REPO_ROOT/install.sh " \
  "lightxdm-update|--dry-run|1|No saved install choices in $TMP_DIR/launcher_home/" \
  "lightxdm-uninstall|--help|0|Usage: sudo bash $REPO_ROOT/uninstall.sh " \
  "lightxdm-autologin|--help|0|Usage: sudo bash $REPO_ROOT/enable-autologin.sh "; do
  IFS='|' read -r launcher launcher_arg launcher_status launcher_text <<<"$launcher_case"
  set +e
  launcher_out="$(cd / && HOME="$TMP_DIR/launcher_home" LIGHTXDM_DIR="$REPO_ROOT" "$REPO_ROOT/bin/$launcher" "$launcher_arg" 2>&1)"
  status=$?
  set -e
  if [[ $status -ne $launcher_status || "$launcher_out" != *"$launcher_text"* ]]; then
    launcher_report+=" [$launcher: status=$status, output=$launcher_out]"
  fi
done
# Each bin/ launcher forwards argv unchanged (spaces, empty words, no argument) and returns its script's exit status.
mkdir -p "$TMP_DIR/launcher_stub"
for launcher_stub_script in install.sh uninstall.sh enable-autologin.sh; do
  cat >"$TMP_DIR/launcher_stub/$launcher_stub_script" <<'EOF'
#!/usr/bin/env bash
printf '%s:' "${0##*/}"
if [[ $# -gt 0 ]]; then
  printf '<%s>' "$@"
fi
printf '\n'
exit 7
EOF
done
launcher_check_argv() {
  local fwd_launcher="$1" fwd_expected="$2" fwd_label="$3"
  shift 3
  local fwd_out fwd_rc
  set +e
  fwd_out="$(cd / && HOME="$TMP_DIR/launcher_home" LIGHTXDM_DIR="$TMP_DIR/launcher_stub" "$REPO_ROOT/bin/$fwd_launcher" "$@" 2>&1)"
  fwd_rc=$?
  set -e
  if [[ $fwd_rc -ne 7 || "$fwd_out" != "$fwd_expected" ]]; then
    launcher_report+=" [$fwd_launcher $fwd_label: status=$fwd_rc, output=$fwd_out]"
  fi
}
launcher_check_argv lightxdm-install 'install.sh:<a b><><--x>' 'argv' 'a b' '' '--x'
launcher_check_argv lightxdm-install 'install.sh:' 'no-args'
launcher_check_argv lightxdm-uninstall 'uninstall.sh:<a b><>' 'argv' 'a b' ''
launcher_check_argv lightxdm-autologin 'enable-autologin.sh:<a b><>' 'argv' 'a b' ''
launcher_check_argv lightxdm-update 'install.sh:<--update><--dry-run><a b><>' 'argv' --dry-run 'a b' ''
launcher_check_argv lightxdm-update 'install.sh:<--update>' 'no-args'
unset -f launcher_check_argv
rm -rf -- "$TMP_DIR/launcher_stub"
set +e
upd_help_out="$(cd / && HOME="$TMP_DIR/launcher_home" LIGHTXDM_DIR="$REPO_ROOT" "$REPO_ROOT/bin/lightxdm-update" --help 2>&1)"
upd_help_rc=$?
set -e
if [[ $upd_help_rc -ne 0 ||
  "$upd_help_out" != *"Usage: lightxdm-update [-h|--help] [--dry-run] [--non-interactive] [--dotfile-updates <diff|accept|dismiss|interactive>]"* ||
  "$upd_help_out" != *"--dotfile-updates <diff|accept|dismiss|interactive>"* ||
  "$upd_help_out" == *"--init-template"* || "$upd_help_out" == *"Usage: bash"* ]]; then
  launcher_report+=" [lightxdm-update --help: status=$upd_help_rc, output=$upd_help_out]"
fi
for upd_help_case in "-h" "--dry-run --help" "--non-interactive --help" "--update --help" \
  "--dotfile-updates accept --help" "--dry-run --dotfile-updates diff --help"; do
  read -r -a upd_help_args <<<"$upd_help_case"
  set +e
  upd_variant_out="$(cd / && HOME="$TMP_DIR/launcher_home" LIGHTXDM_DIR="$REPO_ROOT" "$REPO_ROOT/bin/lightxdm-update" "${upd_help_args[@]}" 2>&1)"
  upd_variant_rc=$?
  set -e
  if [[ $upd_variant_rc -ne 0 || "$upd_variant_out" != "$upd_help_out" ]]; then
    launcher_report+=" [lightxdm-update $upd_help_case: status=$upd_variant_rc, output=$upd_variant_out]"
  fi
done
for upd_bad_case in "--bogus --help|Unknown option: --bogus" \
  "--dotfile-updates --help|Missing argument for --dotfile-updates" \
  "--dotfile-updates bogus --help|Invalid action for --dotfile-updates: bogus" \
  "--de xfce|--update reuses the saved choices and takes only --dry-run, --non-interactive, and --dotfile-updates <diff|accept|dismiss|interactive>"; do
  IFS='|' read -r upd_bad_cmdline upd_bad_text <<<"$upd_bad_case"
  read -r -a upd_bad_args <<<"$upd_bad_cmdline"
  set +e
  upd_bad_out="$(cd / && HOME="$TMP_DIR/launcher_home" LIGHTXDM_DIR="$REPO_ROOT" "$REPO_ROOT/bin/lightxdm-update" "${upd_bad_args[@]}" 2>&1)"
  upd_bad_rc=$?
  set -e
  if [[ $upd_bad_rc -ne 1 || "$upd_bad_out" != *"$upd_bad_text"* ]]; then
    launcher_report+=" [lightxdm-update $upd_bad_cmdline: status=$upd_bad_rc, output=$upd_bad_out]"
  fi
done
set +e
upd_comp_out="$(
  export HOME="$TMP_DIR/launcher_home" LIGHTXDM_DIR="$REPO_ROOT" PATH="$REPO_ROOT/bin:$PATH"
  # shellcheck source=completions/bash/lightxdm-update disable=SC1091
  source "$REPO_ROOT/completions/bash/lightxdm-update"
  COMP_WORDS=(lightxdm-update --)
  COMP_CWORD=1
  _lightxdm_complete lightxdm-update
  printf 'OPTS:%s\n' "${COMPREPLY[*]}"
  COMP_WORDS=(lightxdm-update --dotfile-updates "")
  COMP_CWORD=2
  _lightxdm_complete lightxdm-update
  printf 'VALS:%s\n' "${COMPREPLY[*]}"
)"
upd_comp_rc=$?
set -e
if [[ $upd_comp_rc -ne 0 ||
  "$upd_comp_out" != $'OPTS:--dry-run --non-interactive --dotfile-updates --help\nVALS:diff accept dismiss interactive' ]]; then
  launcher_report+=" [lightxdm-update bash completion: status=$upd_comp_rc, output=$upd_comp_out]"
fi
if [[ -z "$launcher_report" ]]; then
  pass "the bin/ launchers run install.sh, install.sh --update, uninstall.sh and enable-autologin.sh"
else
  fail "package launchers:$launcher_report"
fi
# Packaged launcher output controls and stdout /dev/full write-error propagation for all four bin/
# --help paths (lightxdm-install, lightxdm-update including after a valid --dotfile-updates action,
# lightxdm-uninstall, lightxdm-autologin) plus lightxdm-autologin --status --json and
# lightxdm-uninstall --keyring-only --dry-run --json.
launcher_output_case() (
  local mode="$1"
  local root="$TMP_DIR/launcher_output"
  local home="$root/home"
  local xdg_config="$root/xdg/config"
  local xdg_state="$root/xdg/state"
  local xdg_data="$root/xdg/data"
  local xdg_runtime="$root/xdg/runtime"
  local bin="$root/bin"
  local etc="$root/etc"
  local owner_file="$etc/lightxdm/owner-uid"
  local login_file="$etc/pam.d/login"
  local gnome_conf="$etc/lightxdm/gnome-session-type.conf"
  local pam_keyring_state="$etc/lightxdm/pam-keyring"
  local pam_login_base="$etc/lightxdm/pam-login-base"
  local dm_state_file="$etc/lightxdm/disabled-display-managers"
  local dm_link="$etc/systemd/system/display-manager.service"
  local unit_dirs="$etc/systemd/system"
  local systemd_run_dir="$root/run/systemd"
  local polkit_rule="$etc/polkit-1/rules.d/49-nopasswd.rules"
  local getty_dir="$etc/systemd/system/getty@tty1.service.d"
  local logs="$root/logs"
  local sudo_log="$logs/sudo.log"
  local journal_log="$logs/journalctl.log"
  local stub_log="$logs/stub.log"
  local out_file="$logs/case.out"
  local err_file="$logs/case.err"
  local owner_uid=$((EUID == 0 ? 1000 : EUID))
  local before_snapshot="" after_snapshot="" update_help_ref="" report=""
  local row="" launcher="" args_str="" kind=""
  local out_text="" err_text="" rc=0
  local -a args=()

  rm -rf -- "$root" || return 1
  mkdir -p \
    "$home" \
    "$xdg_config" "$xdg_state" "$xdg_data" "$xdg_runtime" \
    "$bin" \
    "$etc/pam.d" "$etc/lightxdm" "$etc/polkit-1/rules.d" "$getty_dir" \
    "$systemd_run_dir" \
    "$logs" || return 1
  chmod 700 "$xdg_runtime" || return 1
  chmod 755 "$etc/lightxdm" || return 1
  printf '%s\n' "$owner_uid" >"$owner_file" || return 1
  chmod 644 "$owner_file" || return 1
  printf '%s\n' \
    '#%PAM-1.0' \
    'auth       include      system-local-login' \
    'session    include      system-local-login' >"${login_file}.lightxdm.bak" || return 1
  printf '%s\n' \
    '#%PAM-1.0' \
    'auth       include      system-local-login' \
    'session    include      system-local-login' \
    'auth       optional   pam_gnome_keyring.so' \
    'session    optional   pam_gnome_keyring.so auto_start' >"$login_file" || return 1
  printf 'gnome\n' >"$pam_keyring_state" || return 1
  # shellcheck disable=SC2016  # $TERM is literal systemd drop-in syntax
  printf '[Service]\nExecStart=\nExecStart=-/usr/bin/agetty --autologin testuser --noclear %%I $TERM\n' \
    >"$getty_dir/lightxdm-autologin.conf" || return 1

  cat >"$bin/sudo" <<'EOF' || return 1
#!/usr/bin/env bash
printf 'sudo %s\n' "$*" >>"${LAUNCHER_SUDO_LOG:?}"
exit 99
EOF
  cat >"$bin/getent" <<'EOF' || return 1
#!/usr/bin/env bash
if [[ "${1:-}" == passwd ]]; then
  case "${2:-}" in
    testuser | "${LAUNCHER_OWNER_UID:?}")
      printf 'testuser:x:%s:1000::%s:/bin/bash\n' "$LAUNCHER_OWNER_UID" "$HOME"
      exit 0
      ;;
  esac
fi
exit 2
EOF
  cat >"$bin/chage" <<'EOF' || return 1
#!/usr/bin/env bash
exit 1
EOF
  cat >"$bin/id" <<'EOF' || return 1
#!/usr/bin/env bash
case "${1:-}" in
  -un) printf 'testuser\n' ;;
  -gn) printf 'users\n' ;;
  -nG) printf 'users wheel\n' ;;
  *) printf '%s\n' "${LAUNCHER_OWNER_UID:?}" ;;
esac
EOF
  cat >"$bin/journalctl" <<'EOF' || return 1
#!/usr/bin/env bash
printf 'journalctl %s\n' "$*" >>"${LAUNCHER_JOURNAL_LOG:?}"
exit 99
EOF
  chmod +x "$bin/sudo" "$bin/getent" "$bin/chage" "$bin/id" "$bin/journalctl" || return 1

  snapshot_state() (
    local entry="" mode_bits=""
    cd "$root" &&
      LC_ALL=C find home xdg etc -print0 | LC_ALL=C sort -z |
      while IFS= read -r -d '' entry; do
        if [[ -L "$entry" ]]; then
          printf 'LINK %s -> %s\n' "$entry" "$(readlink -- "$entry")"
        elif [[ -f "$entry" ]]; then
          mode_bits="$(command -p stat -c '%a' -- "$entry")"
          printf 'FILE %s ' "$mode_bits"
          sha256sum -- "$entry"
        else
          mode_bits="$(command -p stat -c '%a' -- "$entry")"
          printf 'DIR %s %s\n' "$mode_bits" "$entry"
        fi
      done
  )

  run_launcher() (
    local cmd="$1"
    shift
    cd / &&
      env \
        -u SUDO_USER -u SUDO_UID -u ZDOTDIR -u GNUPGHOME -u BASH_ENV \
        HOME="$home" \
        TARGET_HOME="$home" \
        USER="testuser" \
        XDG_CONFIG_HOME="$xdg_config" \
        XDG_STATE_HOME="$xdg_state" \
        XDG_DATA_HOME="$xdg_data" \
        XDG_RUNTIME_DIR="$xdg_runtime" \
        PATH="$bin:$STUB_BIN:$PATH" \
        LIGHTXDM_DIR="$REPO_ROOT" \
        STUB_LOG="$stub_log" \
        LAUNCHER_SUDO_LOG="$sudo_log" \
        LAUNCHER_JOURNAL_LOG="$journal_log" \
        LAUNCHER_OWNER_UID="$owner_uid" \
        MACHINE_OWNER_FILE="$owner_file" \
        LOGIN_FILE="$login_file" \
        GNOME_SESSION_TYPE_DEST="$gnome_conf" \
        PAM_KEYRING_STATE="$pam_keyring_state" \
        PAM_LOGIN_BASE_STATE="$pam_login_base" \
        DM_STATE_FILE="$dm_state_file" \
        DISPLAY_MANAGER_LINK="$dm_link" \
        SYSTEMD_UNIT_DIRS="$unit_dirs" \
        SYSTEMD_RUN_DIR="$systemd_run_dir" \
        POLKIT_RULE="$polkit_rule" \
        OVERRIDE_DIR="$getty_dir" \
        AUTOLOGIN_DROPIN_DIR="$getty_dir" \
        "$REPO_ROOT/bin/$cmd" "$@" </dev/null
  )

  before_snapshot="$(snapshot_state)" || return 1
  for row in \
    "lightxdm-install|--help|install-help" \
    "lightxdm-update|--help|update-help" \
    "lightxdm-update|--dotfile-updates accept --help|update-help" \
    "lightxdm-update|--dry-run --dotfile-updates diff --help|update-help" \
    "lightxdm-uninstall|--help|uninstall-help" \
    "lightxdm-autologin|--help|autologin-help" \
    "lightxdm-autologin|--status --json|autologin-json" \
    "lightxdm-uninstall|--keyring-only --dry-run --json|uninstall-json"; do
    IFS='|' read -r launcher args_str kind <<<"$row"
    read -r -a args <<<"$args_str"
    : >"$sudo_log"
    : >"$journal_log"
    : >"$stub_log"
    : >"$out_file"
    : >"$err_file"
    rc=0

    if [[ "$mode" == controls ]]; then
      run_launcher "$launcher" "${args[@]}" >"$out_file" 2>"$err_file" || rc=$?
      out_text="$(<"$out_file")"
      err_text="$(<"$err_file")"
      if [[ $rc -ne 0 || -n "$err_text" ]]; then
        report+=" [control $launcher $args_str: rc=$rc err=$err_text out=$out_text]"
      else
        case "$kind" in
          install-help)
            if [[ "$out_text" != *"Usage: bash $REPO_ROOT/install.sh "* ]]; then
              report+=" [control $launcher $args_str: unexpected help]"
            fi
            ;;
          update-help)
            if [[ "$out_text" != *"Usage: lightxdm-update [-h|--help] [--dry-run] [--non-interactive] [--dotfile-updates <diff|accept|dismiss|interactive>]"* ||
              "$out_text" == *"Usage: bash"* ]]; then
              report+=" [control $launcher $args_str: unexpected update help]"
            elif [[ -z "$update_help_ref" ]]; then
              update_help_ref="$out_text"
            elif [[ "$out_text" != "$update_help_ref" ]]; then
              report+=" [control $launcher $args_str: diverged from lightxdm-update --help]"
            fi
            ;;
          uninstall-help)
            if [[ "$out_text" != *"Usage: sudo bash $REPO_ROOT/uninstall.sh "* ]]; then
              report+=" [control $launcher $args_str: unexpected help]"
            fi
            ;;
          autologin-help)
            if [[ "$out_text" != *"Usage: sudo bash $REPO_ROOT/enable-autologin.sh "* ]]; then
              report+=" [control $launcher $args_str: unexpected help]"
            fi
            ;;
          autologin-json)
            if command -v python3 >/dev/null 2>&1; then
              if ! PYTHONDONTWRITEBYTECODE=1 python3 -B -c '
import json, sys
d = json.loads(sys.argv[1])
getty_dir, login_file = sys.argv[2], sys.argv[3]
assert d["mode"] == "autologin-status", d
assert d["state"] == "enabled", d
assert d["user"] == "testuser", d
assert d["file"] == f"{getty_dir}/lightxdm-autologin.conf", d
assert d["override_dir"] == getty_dir, d
assert d["login_file"] == login_file, d
assert d["keyring_configured"] is True, d
assert d["dropin_files"] == [f"{getty_dir}/lightxdm-autologin.conf"], d
assert any("PAM keyring unlock is configured" in w for w in d["warnings"]), d
assert d["notes"] == [], d
' "$out_text" "$getty_dir" "$login_file"; then
                report+=" [control $launcher $args_str: invalid JSON out=$out_text]"
              fi
            elif ! grep -Fq '"mode": "autologin-status"' "$out_file" ||
              ! grep -Fq '"state": "enabled"' "$out_file" ||
              ! grep -Fq '"user": "testuser"' "$out_file" ||
              ! grep -Fq '"keyring_configured": true' "$out_file"; then
              report+=" [control $launcher $args_str: missing JSON fields out=$out_text]"
            fi
            ;;
          uninstall-json)
            if command -v python3 >/dev/null 2>&1; then
              if ! PYTHONDONTWRITEBYTECODE=1 python3 -B -c '
import json, sys
d = json.loads(sys.argv[1])
owner_uid = int(sys.argv[2])
login_file, keyring_state, getty_dir, dm_state = sys.argv[3:7]
assert d["mode"] == "uninstall-dry-run", d
assert d["keyring_only"] is True, d
assert d["machine_owner_uid"] == owner_uid, d
assert d["target_home"] is None, d
assert d["login_file"] == login_file, d
assert d["needs_root"] is False, d
assert d["pam"]["status"] == "restore-from-backup", d
assert d["pam"]["lightxdm_lines_to_remove"] == 2, d
assert d["pam"]["keep_backup"] is False, d
assert d["pam_keyring_state"] == {"path": keyring_state, "status": "remove"}, d
assert d["autologin"]["override_dir"] == getty_dir, d
assert d["autologin"]["status"] == "kept-keyring-only", d
assert d["autologin"]["recommended_command"] is None, d
assert d["display_managers"]["state_file"] == dm_state, d
assert d["display_managers"]["status"] == "kept-keyring-only", d
' "$out_text" "$owner_uid" "$login_file" "$pam_keyring_state" "$getty_dir" "$dm_state_file"; then
                report+=" [control $launcher $args_str: invalid JSON out=$out_text]"
              fi
            elif ! grep -Fq '"mode": "uninstall-dry-run"' "$out_file" ||
              ! grep -Fq '"keyring_only": true' "$out_file" ||
              ! grep -Fq '"status": "restore-from-backup"' "$out_file" ||
              ! grep -Fq '"status": "remove"' "$out_file"; then
              report+=" [control $launcher $args_str: missing JSON fields out=$out_text]"
            fi
            ;;
        esac
      fi
    else
      run_launcher "$launcher" "${args[@]}" >/dev/full 2>"$err_file" || rc=$?
      if [[ $rc -eq 0 ]]; then
        report+=" [$launcher $args_str: exited 0 with stdout on /dev/full]"
      fi
    fi

    if [[ -s "$sudo_log" || -s "$journal_log" || -s "$stub_log" ]]; then
      report+=" [$launcher $args_str ($mode): unexpected tool call sudo=$(<"$sudo_log") journal=$(<"$journal_log") stub=$(<"$stub_log")]"
    fi
    after_snapshot="$(snapshot_state)" || return 1
    if [[ "$after_snapshot" != "$before_snapshot" ]]; then
      report+=" [$launcher $args_str ($mode): modified fixture configuration]"
    fi
  done

  if [[ -n "$report" ]]; then
    printf '%s\n' "$report"
    return 1
  fi
)
if launcher_ctrl_out="$(launcher_output_case controls 2>&1)"; then
  pass "packaged launchers (lightxdm-install, lightxdm-update, lightxdm-uninstall, lightxdm-autologin) --help, --status --json, and --keyring-only --dry-run --json controls succeed without sudo or state changes"
else
  fail "packaged launcher output controls (output=$launcher_ctrl_out)"
fi
if [[ ! -w /dev/full ]]; then
  skip "packaged launcher stdout write-error checks (/dev/full unavailable)"
elif launcher_full_out="$(launcher_output_case devfull 2>&1)"; then
  pass "packaged launchers (lightxdm-install, lightxdm-update, lightxdm-uninstall, lightxdm-autologin) --help, --status --json, and --keyring-only --dry-run --json exit non-zero when stdout fails (/dev/full) without sudo or state changes"
else
  fail "packaged launcher stdout write-error checks (output=$launcher_full_out)"
fi
rm -rf -- "$TMP_DIR/launcher_output"
unset -f launcher_output_case
# The pacman hook's note prints only while a login.pacnew and lightXDM's keyring record or GNOME session-type config exist,
# stays read-only and independent of user home directories, and qualifies --no-keyring takeover when a keyring record exists.
note_dir="$TMP_DIR/pacnew_note"
mkdir -p "$note_dir" "$note_dir/user_home/.local/state/lightxdm"
printf 'de=xfce\nno_packages=1\nno_keyring=1\n' >"$note_dir/user_home/.local/state/lightxdm/install-choices"
printf 'login-body\n' >"$note_dir/login"
note_report=""
for note_case in "none|||" "pacnew-only|pacnew||" "record-only||gnome|" "gnome-only|||gnome" \
  "record-and-gnome||gnome|gnome" "both-keyring|pacnew|gnome|" "both-keyring-kwallet|pacnew|kwallet|" \
  "both-gnome|pacnew||gnome" "both-all|pacnew|gnome|gnome"; do
  IFS='|' read -r note_name note_pacnew note_record note_gnome <<<"$note_case"
  rm -f -- "$note_dir/login.pacnew" "$note_dir/pam-keyring" "$note_dir/gnome-session-type.conf"
  [[ -z "$note_pacnew" ]] || printf 'pacnew-body\n' >"$note_dir/login.pacnew"
  [[ -z "$note_record" ]] || printf '%s\n' "$note_record" >"$note_dir/pam-keyring"
  [[ -z "$note_gnome" ]] || printf 'XDG_SESSION_TYPE DEFAULT=wayland\n' >"$note_dir/gnome-session-type.conf"
  set +e
  note_out="$(env HOME="$note_dir/no-home" LOGIN_FILE="$note_dir/login" PAM_KEYRING_STATE="$note_dir/pam-keyring" \
    GNOME_SESSION_TYPE_DEST="$note_dir/gnome-session-type.conf" \
    sh "$REPO_ROOT/pam/login-pacnew-note.sh" 2>&1)"
  status=$?
  note_home_out="$(env HOME="$note_dir/user_home" LOGIN_FILE="$note_dir/login" PAM_KEYRING_STATE="$note_dir/pam-keyring" \
    GNOME_SESSION_TYPE_DEST="$note_dir/gnome-session-type.conf" \
    sh "$REPO_ROOT/pam/login-pacnew-note.sh" 2>&1)"
  note_home_status=$?
  set -e
  if [[ $note_home_status -ne $status || "$note_home_out" != "$note_out" || -e "$note_dir/no-home" ||
    "$(cat -- "$note_dir/login")" != "login-body" ]]; then
    note_report+=" [$note_name-home/ro: status=$status/$note_home_status, out=$note_out, home_out=$note_home_out]"
  fi
  if [[ -n "$note_pacnew" && "$(cat -- "$note_dir/login.pacnew")" != "pacnew-body" ]] ||
    [[ -n "$note_record" && "$(cat -- "$note_dir/pam-keyring")" != "$note_record" ]] ||
    [[ -n "$note_gnome" && "$(cat -- "$note_dir/gnome-session-type.conf")" != "XDG_SESSION_TYPE DEFAULT=wayland" ]]; then
    note_report+=" [$note_name-mutated]"
  fi
  case "$note_name" in
    both-keyring | both-keyring-kwallet)
      [[ $status -eq 0 &&
        "$note_out" == *"$note_dir/login.pacnew is waiting"*"run lightxdm-update as the machine login owner"*"restore your configured PAM settings (keyring unlock if enabled)."*"with: lightxdm-install --pam-only --take-pacnew --dry-run"* &&
        "$note_out" == *"If you selected --no-keyring (including after a reinstall), keep --no-keyring for automatic takeover so keyring setup stays off; preview with: lightxdm-install --pam-only --take-pacnew --no-keyring --dry-run" &&
        "$note_out" != *"GNOME"* && "$note_out" != *"keyring unlocks at login again."* ]] ||
        note_report+=" [$note_name: status=$status, output=$note_out]"
      ;;
    both-gnome)
      [[ $status -eq 0 &&
        "$note_out" == *"$note_dir/login.pacnew is waiting"*"run lightxdm-update as the machine login owner"*"GNOME starts on Wayland on TTY1 again."*"with: lightxdm-install --pam-only --take-pacnew --no-keyring --dry-run" &&
        "$note_out" != *"keyring unlocks at login"* &&
        "$note_out" != *"--pam-only --take-pacnew --dry-run"* ]] ||
        note_report+=" [$note_name: status=$status, output=$note_out]"
      ;;
    both-all)
      [[ $status -eq 0 &&
        "$note_out" == *"$note_dir/login.pacnew is waiting"*"run lightxdm-update as the machine login owner"*"restore your configured PAM settings (keyring unlock if enabled, and GNOME Wayland startup on TTY1)."*"with: lightxdm-install --pam-only --take-pacnew --dry-run"* &&
        "$note_out" == *"If you selected --no-keyring (including after a reinstall), keep --no-keyring for automatic takeover so keyring setup stays off and GNOME's session-type block is restored; preview with: lightxdm-install --pam-only --take-pacnew --no-keyring --dry-run" &&
        "$note_out" != *"keyring unlocks at login and GNOME starts on Wayland on TTY1 again."* ]] ||
        note_report+=" [$note_name: status=$status, output=$note_out]"
      ;;
    *)
      [[ $status -eq 0 && -z "$note_out" ]] || note_report+=" [$note_name: status=$status, output=$note_out]"
      ;;
  esac
done
note_exec="$(sed -n 's/^Exec = //p' "$REPO_ROOT/alpm/lightxdm-login-pacnew.hook")"
if [[ "$note_exec" != "/usr/bin/sh /usr/share/lightxdm/pam/login-pacnew-note.sh" ]]; then
  note_report+=" [hook Exec: $note_exec]"
fi
if [[ -z "$note_report" ]]; then
  pass "the login.pacnew hook note prints only while a .pacnew and the keyring record or GNOME session-type config exist, stays read-only and home-independent, and qualifies --no-keyring takeover"
else
  fail "login.pacnew hook note:$note_report"
fi
# Package post_upgrade guidance conditions --set-owner on an absent owner record and distinguishes deliberate transfer.
post_upgrade_notes="$(awk '/^    post_upgrade:/{in_sec=1; next} in_sec && /^    [a-z_]+:/{exit} in_sec{print}' "$REPO_ROOT/aur/aurgen.install.yaml")"
if [[ "$post_upgrade_notes" != *"before this version"* &&
  "$post_upgrade_notes" == *"no owner record"*"/etc/lightxdm/owner-uid"*"--set-owner <user>"* &&
  "$post_upgrade_notes" == *"run lightxdm-update"* &&
  "$post_upgrade_notes" == *"skip --set-owner"*"transfer ownership"* ]]; then
  pass "aur/aurgen.install.yaml post_upgrade conditions --set-owner on an absent owner record and distinguishes transfer"
else
  fail "aur/aurgen.install.yaml post_upgrade guidance: $post_upgrade_notes"
fi
# install.sh --update reruns the last finished install with its saved choices; the keyring comes from PAM.
update_home="$TMP_DIR/update_home"
update_choices="$update_home/.local/state/lightxdm/install-choices"
update_login="$TMP_DIR/update_login"
mkdir -p "$update_home"
: >"$STUB_LOG"
set +e
output="$(HOME="$update_home" run_main_with_stubs "$sudo_pw_dir" --no-packages --no-keyring --de i3 2>&1)"
status=$?
set -e
if [[ $status -eq 0 && "$(cat "$update_choices" 2>/dev/null)" == $'de=i3\nno_packages=1\nno_keyring=1' ]]; then
  pass "a finished install saves its desktop and --no-packages choice for --update"
else
  fail "install choices file (status=$status, file=$(cat "$update_choices" 2>&1), output=$output)"
fi
update_record="$TMP_DIR/update_pam_keyring"
update_base="$TMP_DIR/update_pam_login_base"
update_run() {
  env -u SHELLOPTS -u SUDO_USER HOME="$1" LOGIN_FILE="$update_login" PAM_KEYRING_STATE="$update_record" \
    PAM_LOGIN_BASE_STATE="$update_base" \
    STUB_PACMAN_OWNER="${STUB_PACMAN_OWNER:-}" STUB_PACMAN_BACKUP="${STUB_PACMAN_BACKUP:-}" \
    bash "$REPO_ROOT/install.sh" "${@:2}" 2>&1
}
update_ok=1
update_report=""
rm -f -- "$update_record"
printf '%s\n' "auth       optional   pam_gnome_keyring.so" "session    optional   pam_gnome_keyring.so auto_start" >"$update_login"
set +e
output="$(update_run "$update_home" --update --dry-run)"
status=$?
set -e
if [[ $status -ne 0 || "$output" != *"Updating with the saved choices: --de i3 --no-packages --no-keyring --dry-run"* ||
  "$output" != *"PAM keyring: skipped (--no-keyring)"* ]]; then
  update_ok=0
  update_report+=" [saved no_keyring=1 with user gnome keyring lines: status=$status, output=$output]"
fi
# Old install-choices without keyring= / no_keyring= keeps the pre-field PAM record/line fallback behaviour.
printf 'de=i3\nno_packages=1\n' >"$update_choices"
printf '%s\n' "# login stack without keyring lines" >"$update_login"
set +e
output="$(update_run "$update_home" --update --dry-run)"
status=$?
set -e
if [[ $status -ne 0 || "$output" != *"Updating with the saved choices: --de i3 --no-packages --no-keyring --dry-run"* ||
  "$output" != *"PAM keyring: skipped (--no-keyring)"* ]]; then
  update_ok=0
  update_report+=" [no keyring lines: status=$status, output=$output]"
fi
printf '%s\n' "auth       optional   pam_gnome_keyring.so" "session    optional   pam_gnome_keyring.so auto_start" >"$update_login"
set +e
output="$(update_run "$update_home" --update --dry-run)"
status=$?
set -e
if [[ $status -ne 0 || "$output" != *"Updating with the saved choices: --de i3 --no-packages --dry-run"* ||
  "$output" != *"PAM keyring: $update_login"* ]]; then
  update_ok=0
  update_report+=" [built-in with keyring lines: status=$status, output=$output]"
fi
mkdir -p "${update_choices%/*}"
printf 'de=custom\nno_packages=1\n' >"$update_choices"
printf '%s\n' "auth       optional   pam_kwallet5.so" "$PAM_KWALLET_SESSION" >"$update_login"
set +e
output="$(update_run "$update_home" --update --dry-run)"
set -e
if [[ "$output" != *"Updating with the saved choices: --de custom --no-packages --keyring kwallet --dry-run"* ]]; then
  update_ok=0
  update_report+=" [custom id with kwallet: output=$output]"
fi
mkdir -p "$TMP_DIR/update_empty_home"
set +e
output="$(update_run "$TMP_DIR/update_empty_home" --update --dry-run)"
status=$?
set -e
if [[ $status -ne 1 || "$output" != *"No saved install choices in $TMP_DIR/update_empty_home/.local/state/lightxdm/install-choices"* ]]; then
  update_ok=0
  update_report+=" [missing file: status=$status, output=$output]"
fi
set +e
output="$(update_run "$update_home" --update --de xfce)"
status=$?
set -e
if [[ $status -ne 1 || "$output" != *"--update reuses the saved choices and takes only --dry-run, --non-interactive, and --dotfile-updates <diff|accept|dismiss|interactive>"* ]]; then
  update_ok=0
  update_report+=" [extra option: status=$status, output=$output]"
fi
printf 'de=i3\nno_packages=1\n' >"$update_choices"
printf '%s\n' "$PAM_GNOME_KEYRING_AUTH" "$PAM_GNOME_KEYRING_SESSION" >"$update_login"
set +e
output="$(update_run "$update_home" --update --update --dry-run --dry-run --non-interactive --non-interactive)"
status=$?
set -e
if [[ $status -ne 0 || "$output" != *"Updating with the saved choices: --de i3 --no-packages --dry-run --non-interactive"* ]]; then
  update_ok=0
  update_report+=" [repeated allowed flags: status=$status, output=$output]"
fi
set +e
output="$(cd / && env HOME="$update_home" LIGHTXDM_DIR="$REPO_ROOT" LOGIN_FILE="$update_login" \
  PAM_KEYRING_STATE="$update_record" PAM_LOGIN_BASE_STATE="$update_base" \
  "$REPO_ROOT/bin/lightxdm-update" --update --dry-run 2>&1)"
status=$?
set -e
if [[ $status -ne 0 || "$output" != *"Updating with the saved choices: --de i3 --no-packages --dry-run"* ]]; then
  update_ok=0
  update_report+=" [lightxdm-update --update: status=$status, output=$output]"
fi
: >"$STUB_LOG"
set +e
# shellcheck disable=SC2016  # override check_root inside the isolated child
output="$(env -u SHELLOPTS -u SUDO_USER HOME="$TMP_DIR/update_root_empty_home" LOGIN_FILE="$update_login" \
  PAM_KEYRING_STATE="$update_record" PAM_LOGIN_BASE_STATE="$update_base" STUB_LOG="$STUB_LOG" \
  bash -c 'source "$1/install.sh"; shift; check_root() { echo check_root >>"$STUB_LOG"; return 91; }; main "$@"' \
  _ "$REPO_ROOT" --update 2>&1)"
status=$?
set -e
if [[ $status -ne 91 || "$(cat "$STUB_LOG")" != "check_root" || "$output" == *"No saved install choices"* ]]; then
  update_ok=0
  update_report+=" [--update check_root order: status=$status, log=$(cat "$STUB_LOG"), output=$output]"
fi
: >"$STUB_LOG"
set +e
# shellcheck disable=SC2016
output="$(env -u SHELLOPTS -u SUDO_USER HOME="$TMP_DIR/update_root_empty_home" LOGIN_FILE="$update_login" \
  PAM_KEYRING_STATE="$update_record" PAM_LOGIN_BASE_STATE="$update_base" STUB_LOG="$STUB_LOG" \
  bash -c 'source "$1/install.sh"; shift; check_root() { echo check_root >>"$STUB_LOG"; return 91; }; main "$@"' \
  _ "$REPO_ROOT" --update --de xfce 2>&1)"
status=$?
set -e
if [[ $status -ne 1 || -s "$STUB_LOG" || "$output" != *"--update reuses the saved choices and takes only --dry-run, --non-interactive, and --dotfile-updates <diff|accept|dismiss|interactive>"* ]]; then
  update_ok=0
  update_report+=" [--update incompatible option before check_root: status=$status, log=$(cat "$STUB_LOG"), output=$output]"
fi
: >"$STUB_LOG"
set +e
# shellcheck disable=SC2016
output="$(env -u SHELLOPTS -u SUDO_USER HOME="$TMP_DIR/update_root_empty_home" LOGIN_FILE="$update_login" \
  PAM_KEYRING_STATE="$update_record" PAM_LOGIN_BASE_STATE="$update_base" STUB_LOG="$STUB_LOG" \
  bash -c 'source "$1/install.sh"; shift; check_root() { echo check_root >>"$STUB_LOG"; return 91; }; main "$@"' \
  _ "$REPO_ROOT" --update --dotfile-updates interactive --non-interactive 2>&1)"
status=$?
set -e
if [[ $status -ne 1 || -s "$STUB_LOG" || "$output" != *"--dotfile-updates interactive cannot be combined with --non-interactive"* ]]; then
  update_ok=0
  update_report+=" [--update interactive+non-interactive before check_root: status=$status, log=$(cat "$STUB_LOG"), output=$output]"
fi
ln -sf "$(command -v dirname)" "$no_sudo_path/dirname"
set +e
output="$(env -u SHELLOPTS -u SUDO_USER PATH="$no_sudo_path" HOME="$TMP_DIR/update_root_empty_home" \
  LOGIN_FILE="$update_login" PAM_KEYRING_STATE="$update_record" PAM_LOGIN_BASE_STATE="$update_base" \
  bash "$REPO_ROOT/install.sh" --update 2>&1)"
status=$?
set -e
if [[ $status -ne 1 || "$output" != *"sudo is required but not installed"* || "$output" == *"No saved install choices"* ]]; then
  update_ok=0
  update_report+=" [--update without sudo: status=$status, output=$output]"
fi
if [[ $can_unshare -eq 1 ]]; then
  set +e
  output="$(HOME="$TMP_DIR/update_root_empty_home" unshare -r bash "$REPO_ROOT/install.sh" --update 2>&1)"
  status=$?
  set -e
  if [[ $status -ne 1 || "$output" != *"Do not run this script as root. Please run as a regular user."* ||
    "$output" == *"No saved install choices"* ]]; then
    update_ok=0
    update_report+=" [--update as root: status=$status, output=$output]"
  fi
fi
if [[ $update_ok -eq 1 ]]; then
  pass "install.sh --update reuses the saved choices, reads the keyring from PAM, checks non-root first, and accepts repeated allowed flags"
else
  fail "install.sh --update:$update_report"
fi
# With a keyring record, --update brings back keyring lines a .pacnew merge removed (pacman sees the
# packaged version, and it is neither lightXDM's backup of the original nor a merged version lightXDM
# already restored into) and leaves the login file alone when the user edited it or removed the lines.
update_backup="$update_login.lightxdm.bak"
record_ok=1
record_report=""
printf 'de=i3\nno_packages=1\n' >"$update_choices"
printf 'gnome\n' >"$update_record"
printf '%s\n' "# the login stack before the .pacnew merge" 'auth include system-local-login' >"$update_backup"
write_stock_login "$update_login"
set +e
output="$(STUB_PACMAN_OWNER=util-linux STUB_PACMAN_BACKUP="$update_login [unmodified]" \
  update_run "$update_home" --update --dry-run)"
status=$?
set -e
if [[ $status -ne 0 || "$output" != *"Updating with the saved choices: --de i3 --no-packages --dry-run"* ||
  "$output" != *"lightXDM's gnome keyring lines are missing from $update_login, which a .pacnew merge replaced"* ||
  "$output" != *"PAM keyring: $update_login"* ||
  "$output" != *"record: $update_base (the version the .pacnew merge brought)"* ]]; then
  record_ok=0
  record_report+=" [gnome record, merged file without lines: status=$status, output=$output]"
fi
# Removing only lightXDM's lines by hand brings back the backed-up original, or the merged version
# lightXDM recorded; pacman calls both unmodified, and both stay as the user left them.
for revert_case in original merged; do
  if [[ "$revert_case" == original ]]; then
    cp -- "$update_backup" "$update_login"
    rm -f -- "$update_base"
  else
    write_stock_login "$update_login"
    sha256sum <"$update_login" | cut -d' ' -f1 >"$update_base"
  fi
  set +e
  output="$(STUB_PACMAN_OWNER=util-linux STUB_PACMAN_BACKUP="$update_login [unmodified]" \
    update_run "$update_home" --update --dry-run)"
  status=$?
  set -e
  if [[ $status -ne 0 || "$output" != *"Updating with the saved choices: --de i3 --no-packages --no-keyring --dry-run"* ||
    "$output" != *"of lightXDM's gnome keyring lines are not in $update_login (removed or commented out), which has your own edits"* ]]; then
    record_ok=0
    record_report+=" [gnome record, lines removed by hand from the $revert_case version: status=$status, output=$output]"
  fi
done
rm -f -- "$update_base"
# Removing or commenting out only one of lightXDM's keyring lines is the user's edit too: --update adds
# neither line back, with or without the keyring record.
for partial_case in "session removed" "session commented out" "session removed, no record"; do
  printf '%s\n' "# the login stack" "$PAM_GNOME_KEYRING_AUTH" >"$update_login"
  [[ "$partial_case" != "session commented out" ]] || printf '#%s\n' "$PAM_GNOME_KEYRING_SESSION" >>"$update_login"
  [[ "$partial_case" != *"no record" ]] || rm -f -- "$update_record"
  set +e
  output="$(STUB_PACMAN_OWNER=util-linux STUB_PACMAN_BACKUP="$update_login [modified]" \
    update_run "$update_home" --update --dry-run)"
  status=$?
  set -e
  printf 'gnome\n' >"$update_record"
  if [[ $status -ne 0 || "$output" != *"Updating with the saved choices: --de i3 --no-packages --no-keyring --dry-run"* ||
    "$output" != *"of lightXDM's gnome keyring lines are not in $update_login (removed or commented out), which has your own edits"* ||
    "$output" != *"PAM keyring: skipped (--no-keyring)"* ]]; then
    record_ok=0
    record_report+=" [$partial_case: status=$status, output=$output]"
  fi
done
printf '%s\n' "# login stack the user edited by hand" >"$update_login"
set +e
output="$(STUB_PACMAN_OWNER=util-linux STUB_PACMAN_BACKUP="$update_login [modified]" \
  update_run "$update_home" --update --dry-run)"
status=$?
set -e
if [[ $status -ne 0 || "$output" != *"Updating with the saved choices: --de i3 --no-packages --no-keyring --dry-run"* ||
  "$output" != *"of lightXDM's gnome keyring lines are not in $update_login (removed or commented out), which has your own edits"* ||
  "$output" != *"$CMD_INSTALL --pam-only --de i3, or turn keyring unlock off"* ||
  "$output" != *"PAM keyring: skipped (--no-keyring)"* ]]; then
  record_ok=0
  record_report+=" [gnome record, hand-edited file without lines: status=$status, output=$output]"
fi
printf '%s\n' "$PAM_GNOME_KEYRING_AUTH" "$PAM_GNOME_KEYRING_SESSION" >"$update_login"
set +e
output="$(update_run "$update_home" --update --dry-run)"
status=$?
set -e
if [[ $status -ne 0 || "$output" == *"keyring lines are missing"* ]]; then
  record_ok=0
  record_report+=" [gnome record with its lines: status=$status, output=$output]"
fi
printf 'de=custom\nno_packages=1\n' >"$update_choices"
printf 'kwallet\n' >"$update_record"
write_stock_login "$update_login"
set +e
output="$(STUB_PACMAN_OWNER=util-linux STUB_PACMAN_BACKUP="$update_login [unmodified]" \
  update_run "$update_home" --update --dry-run)"
set -e
if [[ "$output" != *"Updating with the saved choices: --de custom --no-packages --keyring kwallet --dry-run"* ||
  "$output" != *"lightXDM's kwallet keyring lines are missing"* ]]; then
  record_ok=0
  record_report+=" [kwallet record for a custom id: output=$output]"
fi
# A --no-keyring install that later turns unlock on with --pam-only records keyring= and no_keyring=0
# in install-choices (while --pam-only --no-keyring leaves them alone), and --update still restores the
# recorded keyring lines after a .pacnew merge replaces the login file.
set +e
output="$(PATH="$sudo_pw_dir:$PATH" update_run "$update_home" --no-packages --no-keyring --de i3)"
status=$?
pam_nk_out="$(PATH="$sudo_pw_dir:$PATH" update_run "$update_home" --pam-only --no-keyring --de i3)"
pam_nk_rc=$?
set -e
if [[ $status -ne 0 || $pam_nk_rc -ne 0 ||
  "$(cat "$update_choices" 2>/dev/null)" != $'de=i3\nno_packages=1\nno_keyring=1' ]]; then
  record_ok=0
  record_report+=" [no_keyring=1 then --pam-only --no-keyring: status=$status/$pam_nk_rc, choices=$(cat "$update_choices" 2>&1), output=$pam_nk_out]"
fi
rm -f -- "$update_record" "$update_base"
printf '%s\n' "# the login stack before the .pacnew merge" 'auth include system-local-login' >"$update_login"
cp -- "$update_login" "$update_backup"
set +e
pam_out="$(PATH="$sudo_pw_dir:$PATH" update_run "$update_home" --pam-only --de i3)"
pam_rc=$?
pam_nk2_out="$(PATH="$sudo_pw_dir:$PATH" update_run "$update_home" --pam-only --no-keyring --de i3)"
pam_nk2_rc=$?
set -e
write_stock_login "$update_login"
set +e
output="$(STUB_PACMAN_OWNER=util-linux STUB_PACMAN_BACKUP="$update_login [unmodified]" \
  update_run "$update_home" --update --dry-run)"
upd_rc=$?
set -e
if [[ $status -ne 0 || $pam_rc -ne 0 || $pam_nk2_rc -ne 0 || $upd_rc -ne 0 ||
  "$(cat "$update_choices" 2>/dev/null)" != $'de=i3\nno_packages=1\nkeyring=gnome\nno_keyring=0' ||
  "$(cat "$update_record" 2>/dev/null)" != "gnome" ||
  "$output" != *"Updating with the saved choices: --de i3 --no-packages --dry-run"* ||
  "$output" != *"lightXDM's gnome keyring lines are missing from $update_login, which a .pacnew merge replaced"* ||
  "$output" != *"PAM keyring: $update_login"* ]]; then
  record_ok=0
  record_report+=" [no_keyring=1 then --pam-only then replaced login file: status=$status/$pam_rc/$pam_nk2_rc/$upd_rc, choices=$(cat "$update_choices" 2>&1), record=$(cat "$update_record" 2>&1), pam_out=$pam_out/$pam_nk2_out, output=$output]"
fi
# --update leaves out a GNOME block the user removed (from an edited file, or back to the original) and
# puts it back into a file a .pacnew merge replaced; an explicit install still adds it.
gnome_marker='# lightXDM: GNOME on TTY1 needs a wayland session type (uninstall.sh removes this)'
gnome_report=""
printf 'de=gnome\nno_packages=1\n' >"$update_choices"
rm -f -- "$update_record" "$update_base"
write_stock_login "$update_backup"
printf '%s\n' '# the login stack before lightXDM' >>"$update_backup"
for gnome_case in "modified|--update" "unmodified|--update" "revert|--update" "modified|--de"; do
  IFS='|' read -r gnome_status gnome_mode <<<"$gnome_case"
  write_stock_login "$update_login"
  if [[ "$gnome_status" == revert ]]; then
    cp -- "$update_backup" "$update_login"
    gnome_status=unmodified
  fi
  gnome_args=(--update --dry-run)
  [[ "$gnome_mode" == --update ]] || gnome_args=(--dry-run --no-packages --de gnome)
  set +e
  output="$(STUB_PACMAN_OWNER=util-linux STUB_PACMAN_BACKUP="$update_login [$gnome_status]" \
    update_run "$update_home" "${gnome_args[@]}")"
  status=$?
  set -e
  if [[ "$gnome_case" == "unmodified|--update" || "$gnome_mode" == --de ]]; then
    [[ $status -eq 0 && "$output" == *"$gnome_marker"* && "$output" != *"left alone"* ]] ||
      gnome_report+=" [$gnome_case: status=$status, output=$output]"
  else
    [[ $status -eq 0 && "$output" == *"left alone: the block is not in $update_login, which has your own edits"* &&
      "$output" == *"add only the block back with: $CMD_INSTALL --pam-only --de gnome --no-keyring"* &&
      "$output" != *"$gnome_marker"* ]] || gnome_report+=" [$gnome_case: status=$status, output=$output]"
  fi
done
rm -f -- "$update_backup"
if [[ -z "$gnome_report" ]]; then
  pass "install.sh --update leaves out a GNOME block the user removed; a merged file and an explicit install get it"
else
  fail "install.sh --update GNOME block:$gnome_report"
fi
# A user back on ly (ly@tty1 enabled, getty@tty1 disabled) can still run --update: it hands nothing
# over, so it notes the disabled getty and names ly@tty1 with its disable command; an explicit install
# still refuses the disabled getty.
ly_upd_home="$TMP_DIR/update_ly_home"
ly_upd_bin="$TMP_DIR/update_ly_bin"
mkdir -p "$ly_upd_home" "$ly_upd_bin"
cat >"$ly_upd_bin/systemctl" <<'EOF'
#!/usr/bin/env bash
case "$*" in
  'is-enabled getty@tty1.service') echo "${LY_GETTY_STATE-disabled}"; exit 1 ;;
  'is-enabled ly@tty1.service') echo enabled; exit 0 ;;
esac
echo "systemctl $*" >>"${STUB_LOG:-/dev/null}"
case "${1:-}" in
  is-enabled) echo disabled; exit 1 ;;
  list-unit-files) exit 0 ;;
esac
exit 0
EOF
chmod +x "$ly_upd_bin/systemctl"
ly_upd_report=""
printf '%s\n' '#%PAM-1.0' 'session    include      system-local-login' >"$update_login"
rm -f -- "$update_record" "$update_base"
set +e
ly_upd_out="$(PATH="$sudo_pw_dir:$PATH" update_run "$ly_upd_home" --no-packages --no-keyring --de i3)"
ly_upd_rc=$?
set -e
[[ $ly_upd_rc -eq 0 ]] || ly_upd_report+=" [install with getty enabled: status=$ly_upd_rc, output=$ly_upd_out]"
for ly_upd_mode in update dry-run; do
  ly_upd_args=(--update)
  [[ "$ly_upd_mode" == update ]] || ly_upd_args+=(--dry-run)
  : >"$STUB_LOG"
  set +e
  ly_upd_out="$(PATH="$ly_upd_bin:$sudo_pw_dir:$PATH" update_run "$ly_upd_home" "${ly_upd_args[@]}")"
  ly_upd_rc=$?
  set -e
  if [[ $ly_upd_rc -ne 0 || "$ly_upd_out" != *"Note: getty@tty1.service is disabled; --update leaves it as it is."* ||
    "$ly_upd_out" == *"next boot would have no TTY1 login"* || "$ly_upd_out" == *"systemctl enable getty@tty1.service"* ]] ||
    grep -Eq '^systemctl (disable|enable|mask|unmask) ' "$STUB_LOG"; then
    ly_upd_report+=" [$ly_upd_mode: status=$ly_upd_rc, log=$(cat "$STUB_LOG"), output=$ly_upd_out]"
  elif [[ "$ly_upd_mode" == update &&
    "$ly_upd_out" != *"ly@tty1.service is enabled, so --update leaves it alone"*"run: sudo systemctl disable ly@tty1.service"* ]]; then
    ly_upd_report+=" [update lacks the ly@tty1 note: output=$ly_upd_out]"
  elif [[ "$ly_upd_mode" == dry-run && "$ly_upd_out" != *"Display manager: ly@tty1.service (stays enabled: --update)"* ]]; then
    ly_upd_report+=" [dry-run lacks the ly@tty1 line: output=$ly_upd_out]"
  fi
done
# A getty@tty1 masked for that login is left as it is too, with no unmask advice.
for ly_upd_mode in update dry-run; do
  ly_upd_args=(--update)
  [[ "$ly_upd_mode" == update ]] || ly_upd_args+=(--dry-run)
  : >"$STUB_LOG"
  set +e
  ly_upd_out="$(LY_GETTY_STATE=masked PATH="$ly_upd_bin:$sudo_pw_dir:$PATH" update_run "$ly_upd_home" "${ly_upd_args[@]}")"
  ly_upd_rc=$?
  set -e
  if [[ $ly_upd_rc -ne 0 || "$ly_upd_out" != *"Note: getty@tty1.service is masked; --update leaves it as it is."* ||
    "$ly_upd_out" == *"next boot would have no TTY1 login"* || "$ly_upd_out" == *"systemctl unmask"* ]] ||
    grep -Eq '^systemctl (disable|enable|mask|unmask) ' "$STUB_LOG"; then
    ly_upd_report+=" [masked $ly_upd_mode: status=$ly_upd_rc, log=$(cat "$STUB_LOG"), output=$ly_upd_out]"
  fi
done
# A missing getty or a failed query is also irrelevant to an update that leaves ly in charge.
for ly_getty in not-found ''; do
  : >"$STUB_LOG"
  ly_upd_rc=0
  ly_upd_out="$(LY_GETTY_STATE="$ly_getty" PATH="$ly_upd_bin:$sudo_pw_dir:$PATH" update_run "$ly_upd_home" --update)" || ly_upd_rc=$?
  if [[ $ly_upd_rc -ne 0 || "$ly_upd_out" != *'ly@tty1.service is enabled, so --update leaves it alone'* ]] ||
    grep -Eq '^systemctl (disable|enable|mask|unmask) ' "$STUB_LOG"; then
    ly_upd_report+=" [getty ${ly_getty:-unknown}: status=$ly_upd_rc, log=$(cat "$STUB_LOG"), output=$ly_upd_out]"
  fi
done
set +e
ly_upd_out="$(PATH="$ly_upd_bin:$sudo_pw_dir:$PATH" update_run "$ly_upd_home" --dry-run --no-packages --no-keyring --de i3)"
ly_upd_rc=$?
set -e
if [[ $ly_upd_rc -ne 1 || "$ly_upd_out" != *"getty@tty1.service is disabled; the next boot would have no TTY1 login."* ||
  "$ly_upd_out" != *"sudo systemctl enable getty@tty1.service"* || "$ly_upd_out" == *"--update leaves it as it is"* ]]; then
  ly_upd_report+=" [explicit install: status=$ly_upd_rc, output=$ly_upd_out]"
fi
if [[ -z "$ly_upd_report" ]]; then
  pass "install.sh --update and --update --dry-run run with getty@tty1 disabled or masked and ly@tty1 enabled; an explicit install still refuses"
else
  fail "install.sh --update with a disabled or masked getty@tty1:$ly_upd_report"
fi
# The real run decides before configure_pam changes the file: once the keyring lines are back, pacman
# calls the file modified, yet the GNOME block must follow them; the merged version is then recorded,
# so removing lightXDM's lines by hand afterwards stays.
merge_dir="$TMP_DIR/update_merge"
mkdir -p "$merge_dir"
printf '%s\n' '#%PAM-1.0' 'auth       include      system-local-login' 'session    include      system-local-login' >"$merge_dir/stock"
printf '%s\n' '#%PAM-1.0' '# a line an older util-linux shipped' 'auth       include      system-local-login' \
  'session    include      system-local-login' >"$merge_dir/login.lightxdm.bak"
cp -- "$merge_dir/stock" "$merge_dir/login"
printf 'gnome\n' >"$merge_dir/pam-keyring"
merge_env=(LOGIN_FILE="$merge_dir/login" PAM_KEYRING_STATE="$merge_dir/pam-keyring" PAM_LOGIN_BASE_STATE="$merge_dir/pam-login-base"
  GNOME_SESSION_TYPE_DEST="$merge_dir/gnome-session-type.conf" STUB_PACMAN_OWNER=util-linux STUB_PACMAN_STOCK="$merge_dir/stock")
set +e
# shellcheck disable=SC2016  # expand inside the child shell
merge_log="$(env "${merge_env[@]}" bash -c 'source "$1/install.sh" && start_update_run &&
  configure_pam gnome && configure_gnome_session_type gnome tester' _ "$REPO_ROOT" 2>&1)"
status=$?
cp -- "$merge_dir/stock" "$merge_dir/login"
# shellcheck disable=SC2016  # expand inside the child shell
merge_again="$(env "${merge_env[@]}" bash -c 'source "$1/install.sh" && start_update_run && echo "restore=$UPDATE_RESTORE_PAM"' _ "$REPO_ROOT" 2>&1)"
set -e
merge_sum="$(sha256sum <"$merge_dir/stock")"
if [[ $status -eq 0 && "$merge_log" == *"Configured GNOME session type"* && "$merge_log" == *"Configured pam_gnome_keyring.so"* &&
  "$(cat "$merge_dir/pam-login-base" 2>/dev/null)" == "${merge_sum%% *}" && "$merge_again" == "restore=0" ]]; then
  pass "install.sh --update puts the keyring lines and the GNOME block back after a .pacnew merge and records the merged version"
else
  fail "install.sh --update merge restore (status=$status, log=$merge_log, base=$(cat "$merge_dir/pam-login-base" 2>&1), again=$merge_again)"
fi
# A changed login file pacman calls unmodified gets lightXDM's lines back unless pacman's log rules a .pacnew merge
# out: it reaches back to when lightXDM last set them (the backup's ctime, or a later pam-login-base mtime), shows no
# .pacnew since, and shows a change of the file's package (the stub's util-linux) since then that wrote the file,
# logged within a minute after the file's ctime (any such change, not only the last). That is a util-linux
# transaction that replaced a file cleaned by hand, so the removal stays. Each verb libalpm logs for such a change has
# a keep row: a reinstall rewrites an unmodified file too, so after a silent upgrade the file's ctime can match only
# the reinstall. A .pacnew logged since, no package change since (an earlier .pacnew, waiting at install time, merged
# later), package changes the file's ctime does not match (that .pacnew merged after the upgrade the hook's reminder
# followed, or a file written more than a minute before a logged upgrade) or a log that cannot tell (none, or one
# that starts later) keeps the restore.
plog_dir="$TMP_DIR/update_pacman_log"
mkdir -p "$plog_dir/home/.local/state/lightxdm"
printf 'de=i3\nno_packages=1\n' >"$plog_dir/home/.local/state/lightxdm/install-choices"
printf 'gnome\n' >"$plog_dir/pam-keyring"
printf '%s\n' '#%PAM-1.0' 'auth       include      system-local-login' 'session    include      system-local-login' >"$plog_dir/login"
cp -- "$plog_dir/login" "$plog_dir/login.stock"
plog_run() {
  env -u SHELLOPTS -u SUDO_USER HOME="$plog_dir/home" PATH="$sudo_pw_dir:$PATH" LOGIN_FILE="$plog_dir/login" \
    PAM_KEYRING_STATE="$plog_dir/pam-keyring" PAM_LOGIN_BASE_STATE="$plog_dir/pam-login-base" \
    PACMAN_LOG_FILE="$plog_dir/pacman.log" STUB_PACMAN_OWNER=util-linux STUB_PACMAN_BACKUP="$plog_dir/login [unmodified]" \
    bash "$REPO_ROOT/install.sh" "$@" 2>&1
}
# Write pacman log $1 for login file $2 and its package $3: a first line from 2000, or at time $4 when that is not
# 2000, then one line per <time>:<event> in the rest, the event being pacnew or the verb libalpm logs for a change of
# that package: upgraded, downgraded, reinstalled or installed (the upgrade that writes a .pacnew logs it first). A
# time is b or c, the ctime of $2.lightxdm.bak or of $2, plus or minus seconds (c+1), so no stamp needs the clock or
# a timestamp past 2038. The --status and --doctor rows use this and touch_past too.
write_pacman_log() {
  local b c event time
  b="$(stat -c %Z -- "$2.lightxdm.bak")" && c="$(stat -c %Z -- "$2")" && : >"$1" || return 1
  for event in "$4:start" "${@:5}"; do
    time="${event%%:*}"
    time="${time/#b/$b}"
    time="${time/#c/$c}"
    if [[ "$time" == 2000 ]]; then
      time='[2000-01-01T00:00:00+0000]'
    else
      printf -v time '[%(%FT%T%z)T]' "$((time))"
    fi
    case "${event#*:}" in
      start) printf '%s [PACMAN] Running '\''pacman -Syu'\''\n' "$time" ;;
      pacnew) printf '%s [ALPM] warning: %s installed as %s.pacnew\n' "$time" "$2" "$2" ;;
      upgraded) printf '%s [ALPM] upgraded %s (1-1 -> 2-1)\n' "$time" "$3" ;;
      downgraded) printf '%s [ALPM] downgraded %s (2-1 -> 1-1)\n' "$time" "$3" ;;
      *) printf '%s [ALPM] %s %s (2-1)\n' "$time" "${event#*:}" "$3" ;;
    esac >>"$1"
  done
}
# Touch file $1 until its ctime lies at least 2 s after time $2 (giving up after about 10 s), so a log stamp can fall
# at or after $2 and more than a second before the file's last change: a merge written after the logged upgrade.
touch_past() {
  local tries=20
  until touch -- "$1" && (( $(stat -c %Z -- "$1") >= $2 + 2 )); do
    (( --tries > 0 )) || return 1
    sleep 0.5
  done
}
plog_report=""
# <name>|<restore or keep>|<log start: 2000, a time, or nothing for no log>|<events>|<pam-login-base mtime: c plus
# seconds>|<backup mtime>|<1: the login file changes 2 s or more after the backup>. A silent upgrade logs c+1, or
# later within the minute when it must follow a pam-login-base.
for plog_case in "merge|restore|2000|b+50:pacnew b+50:upgraded|||" "silent-upgrade|keep|2000|c+1:upgraded|||" \
  "silent-upgrade-then-upgrade|keep|2000|c+1:upgraded c+120:upgraded|||" \
  "silent-upgrade-then-reinstall|keep|2000|c-2:upgraded c+1:reinstalled|||1" \
  "silent-downgrade|keep|2000|c+1:downgraded|||" "silent-install|keep|2000|c+1:installed|||" \
  "earlier-pacnew-merged|restore|2000|b-100:pacnew b-100:upgraded|||" \
  "hook-reminder|restore|2000|b-100:pacnew b-100:upgraded c-2:upgraded|||1" \
  "merged-before-upgrade|restore|2000|b-100:pacnew b-100:upgraded c+120:upgraded|||" \
  "earlier-pacnew-then-silent-upgrade|keep|2000|b-100:pacnew b-100:upgraded c+1:upgraded|||" \
  "pacnew-before-base|keep|2000|c+10:pacnew c+10:upgraded c+30:upgraded|c+20||" \
  "upgrade-before-base|restore|2000|c+1:upgraded|c+20||" \
  "old-backup-mtime|keep|2000|b-100:pacnew b-100:upgraded c+1:upgraded||2000-06-01|" \
  "log-starts-later|restore|b+1|c+1:upgraded|||" "no-log|restore|||||"; do
  IFS='|' read -r plog_name plog_expect plog_first plog_events plog_base plog_backup_mtime plog_later <<<"$plog_case"
  # The backup's ctime is now; cp -p gives a real one the original's (older) mtime.
  printf '%s\n' '#%PAM-1.0' '# the login stack before lightXDM' 'auth       include      system-local-login' \
    'session    include      system-local-login' >"$plog_dir/login.lightxdm.bak"
  [[ -z "$plog_backup_mtime" ]] || touch -d "$plog_backup_mtime" "$plog_dir/login.lightxdm.bak"
  # The login file changed after the backup was made. pacman keeps a package's mtime on the files it writes, so
  # only the ctime tells when it wrote them.
  touch -d 2000-06-01 -- "$plog_dir/login"
  if [[ -n "$plog_later" ]] && ! touch_past "$plog_dir/login" "$(stat -c %Z -- "$plog_dir/login.lightxdm.bak")"; then
    plog_report+=" [$plog_name: the login file's ctime stayed within 2 s of the backup's]"
  fi
  rm -f -- "$plog_dir/pacman.log" "$plog_dir/pam-login-base"
  if [[ -n "$plog_base" ]]; then
    # An earlier merge's version, recorded after the log's earlier events.
    printf '%064d\n' 0 >"$plog_dir/pam-login-base"
    plog_base="${plog_base/#c/$(stat -c %Z -- "$plog_dir/login")}"
    touch -d "@$((plog_base))" "$plog_dir/pam-login-base"
  fi
  read -r -a plog_event_list <<<"$plog_events"
  [[ -z "$plog_first" ]] ||
    write_pacman_log "$plog_dir/pacman.log" "$plog_dir/login" util-linux "$plog_first" "${plog_event_list[@]}"
  plog_rc=0
  plog_out="$(plog_run --update --dry-run)" || plog_rc=$?
  if [[ "$plog_expect" == restore ]]; then
    [[ $plog_rc -eq 0 && "$plog_out" == *"Updating with the saved choices: --de i3 --no-packages --dry-run"* &&
      "$plog_out" == *"lightXDM's gnome keyring lines are missing from $plog_dir/login, which a .pacnew merge replaced"* &&
      "$plog_out" == *"record: $plog_dir/pam-login-base (the version the .pacnew merge brought)"* ]] ||
      plog_report+=" [$plog_name: rc=$plog_rc, output=$plog_out]"
  else
    [[ $plog_rc -eq 0 && "$plog_out" == *"Updating with the saved choices: --de i3 --no-packages --no-keyring --dry-run"* &&
      "$plog_out" == *"of lightXDM's gnome keyring lines are not in $plog_dir/login (removed or commented out), which has your own edits"* &&
      "$plog_out" == *"PAM keyring: skipped (--no-keyring)"* && "$plog_out" != *"(the version the .pacnew merge brought)"* ]] ||
      plog_report+=" [$plog_name: rc=$plog_rc, output=$plog_out]"
  fi
done
# The real --update leaves the file as the silent upgrade left it and records nothing.
write_pacman_log "$plog_dir/pacman.log" "$plog_dir/login" util-linux 2000 c+1:upgraded
plog_rc=0
plog_out="$(plog_run --update)" || plog_rc=$?
if [[ $plog_rc -ne 0 || -e "$plog_dir/pam-login-base" || "$plog_out" != *"which has your own edits, so --update leaves it alone"* ]] ||
  ! cmp -s "$plog_dir/login" "$plog_dir/login.stock"; then
  plog_report+=" [silent upgrade, real run: rc=$plog_rc, base=$(cat "$plog_dir/pam-login-base" 2>&1), login=$(cat "$plog_dir/login"), output=$plog_out]"
fi
# Outside --update the log is not read: an explicit --pam-only after that silent upgrade puts the lines back and
# records the version they went into, so a later removal by hand is told apart by that record.
plog_rc=0
plog_out="$(plog_run --pam-only)" || plog_rc=$?
plog_sum="$(sha256sum <"$plog_dir/login.stock")"
if [[ $plog_rc -ne 0 || "$(cat "$plog_dir/pam-login-base" 2>/dev/null)" != "${plog_sum%% *}" ]] ||
  ! grep -Fxq -- "$PAM_GNOME_KEYRING_AUTH" "$plog_dir/login" || ! grep -Fxq -- "$PAM_GNOME_KEYRING_SESSION" "$plog_dir/login"; then
  plog_report+=" [silent upgrade, --pam-only: rc=$plog_rc, base=$(cat "$plog_dir/pam-login-base" 2>&1), login=$(cat "$plog_dir/login"), output=$plog_out]"
fi
if [[ -z "$plog_report" ]]; then
  pass "install.sh --update restores lightXDM's lines into a replaced login file unless pacman's log shows no .pacnew and a package change since they were set that wrote the file; --pam-only records the replaced version either way"
else
  fail "install.sh --update and pacman's log:$plog_report"
fi

# --update treats yes and unknown alike, so check the three log verdicts directly. Count date calls
# with an old .pacnew warning, a log start and 300 distinct package transaction stamps to convert.
mkdir -p "$plog_dir/bin"
cat >"$plog_dir/bin/date" <<'EOF'
#!/bin/sh
echo date >>"$0.calls"
command -p date "$@"
EOF
chmod +x "$plog_dir/bin/date"
plog_history=()
for ((plog_i=300; plog_i>0; plog_i--)); do
  plog_history+=("b-$plog_i:upgraded")
done
plog_batch_report=""
touch_past "$plog_dir/login" "$(stat -c %Z -- "$plog_dir/login.lightxdm.bak")" ||
  plog_batch_report+=" [could not separate the login and backup ctimes]"
# Expected verdict | final event | extra log line. Both ends of the file's ctime window are inclusive.
for plog_case in '2|c-2:upgraded|' '1|c-1:upgraded|' '2|c+61:upgraded|' \
  '1|c+60:upgraded|[bad] [ALPM] reinstalled another-package (2-1)' \
  '2|c+60:upgraded|[2025-02-30] [ALPM] reinstalled util-linux (2-1)' \
  '2|c+60:upgraded|[] [ALPM] reinstalled util-linux (2-1)' \
  '0|b:pacnew|[bad] [ALPM] reinstalled util-linux (2-1)'; do
  IFS='|' read -r plog_expect plog_event plog_extra <<<"$plog_case"
  write_pacman_log "$plog_dir/history.log" "$plog_dir/login" util-linux 2000 b-301:pacnew "${plog_history[@]}" "$plog_event"
  [[ -z "$plog_extra" ]] || printf '%s\n' "$plog_extra" >>"$plog_dir/history.log"
  : >"$plog_dir/bin/date.calls"
  plog_rc=0
  # shellcheck disable=SC2016  # expand inside the child shell
  env PATH="$plog_dir/bin:$PATH" PACMAN_LOG_FILE="$plog_dir/history.log" STUB_PACMAN_OWNER=util-linux \
    LOGIN_FILE="$plog_dir/login" PAM_LOGIN_BASE_STATE="$plog_dir/history-base" \
    bash -c 'source "$1/install.sh" && login_pacnew_logged 1' _ "$REPO_ROOT" || plog_rc=$?
  plog_calls="$(wc -l <"$plog_dir/bin/date.calls")"
  (( plog_rc == plog_expect && plog_calls <= 3 )) || plog_batch_report+=" [$plog_case: rc=$plog_rc, date calls=$plog_calls]"
done
if [[ -z "$plog_batch_report" ]]; then
  pass "pacman history checks keep yes, no and unknown at the time-window boundaries with at most three date calls"
else
  fail "pacman history batch conversion:$plog_batch_report"
fi
# --update refreshes only lightXDM's unchanged dotfiles: an edited file or a symlink stays (the template
# goes beside it as *.lightxdm-new), a removed one stays removed, an executable ~/.wayland-session on an
# X11 desktop stays; a copy an older lightXDM wrote (the recorded hash) is refreshed.
upd_home="$TMP_DIR/update_dotfiles_home"
mkdir -p "$upd_home"
upd_dotfiles() {
  # shellcheck disable=SC2016  # expand inside the child shell
  env HOME="$upd_home" bash -c 'source "$1/install.sh" || exit 1; [[ "$2" == install ]] || UPDATE_RUN=1
    if [[ "$2" == preview ]]; then copy_dotfiles xfce 1; else copy_dotfiles xfce; fi' _ "$REPO_ROOT" "$1" 2>&1
}
upd_report=""
upd_record="$upd_home/.local/state/lightxdm/installed-dotfiles"
upd_log="$(upd_dotfiles install)" || upd_report+=" [install: $upd_log]"
for upd_rel in .bash_profile .gpg-agent-gnome .config/autostart/lightxdm-gpg-agent-tty.desktop .xinitrc; do
  upd_sum="$(sha256sum <"$upd_home/$upd_rel")"
  grep -Fqx -- "${upd_sum%% *}  $upd_rel" "$upd_record" 2>/dev/null || upd_report+=" [install did not record $upd_rel]"
done
printf '%s\n' '# what an older lightXDM wrote' >"$upd_home/.bash_profile"
upd_old="$(sha256sum <"$upd_home/.bash_profile")"
grep -v -F -- '  .bash_profile' "$upd_record" >"$upd_record.tmp" || true
printf '%s  .bash_profile\n' "${upd_old%% *}" >>"$upd_record.tmp"
mv -- "$upd_record.tmp" "$upd_record"
printf '%s\n' 'stale' >"$upd_home/.bash_profile.lightxdm-new"
printf '%s\n' '# a line the user wrote' >>"$upd_home/.xinitrc"
cp -- "$upd_home/.xinitrc" "$TMP_DIR/update_dotfiles_xinitrc"
rm -f -- "$upd_home/.gpg-agent-gnome"
printf '%s\n' '[Desktop Entry]' >"$TMP_DIR/update_dotfiles_desktop"
ln -sf -- "$TMP_DIR/update_dotfiles_desktop" "$upd_home/.config/autostart/lightxdm-gpg-agent-tty.desktop"
printf '%s\n' '#!/bin/sh' >"$upd_home/.wayland-session"
chmod 755 "$upd_home/.wayland-session"
upd_before="$(cd "$upd_home" && find . -print0 | sort -z | xargs -0 ls -ld --time-style=+%s 2>&1 | sha256sum)"
upd_preview="$(upd_dotfiles preview)"
upd_after="$(cd "$upd_home" && find . -print0 | sort -z | xargs -0 ls -ld --time-style=+%s 2>&1 | sha256sum)"
[[ "$upd_before" == "$upd_after" ]] || upd_report+=" [preview changed the home]"
for upd_line in "Dotfile: $upd_home/.bash_profile" \
  "Dotfile: $upd_home/.xinitrc (stays: your own edits; current template to $upd_home/.xinitrc.lightxdm-new)" \
  "Dotfile: $upd_home/.gpg-agent-gnome (stays removed: --update)" \
  "Dotfile: $upd_home/.config/autostart/lightxdm-gpg-agent-tty.desktop (stays: your own edits; current template to $upd_home/.config/autostart/lightxdm-gpg-agent-tty.desktop.lightxdm-new)" \
  "Dotfile: $upd_home/.wayland-session (stays: it starts instead of startx; --update)"; do
  grep -Fqx -- "$upd_line" <<<"$upd_preview" || upd_report+=" [preview lacks: $upd_line]"
done
upd_log="$(upd_dotfiles update)" || upd_report+=" [update failed: $upd_log]"
cmp -s "$upd_home/.bash_profile" "$REPO_ROOT/dotfiles/.bash_profile" || upd_report+=" [older copy not refreshed]"
[[ ! -e "$upd_home/.bash_profile.lightxdm-new" ]] || upd_report+=" [stale .lightxdm-new kept]"
cmp -s "$upd_home/.xinitrc" "$TMP_DIR/update_dotfiles_xinitrc" || upd_report+=" [edited .xinitrc changed]"
if ! cmp -s "$upd_home/.xinitrc.lightxdm-new" "$REPO_ROOT/dotfiles/.xinitrc-xfce" ||
  [[ "$(stat -c %a "$upd_home/.xinitrc.lightxdm-new")" != 755 ]]; then
  upd_report+=" [.xinitrc.lightxdm-new missing, different or not 755]"
fi
[[ "$upd_log" == *"$upd_home/.xinitrc has your own edits, so --update leaves it alone; the current template is in $upd_home/.xinitrc.lightxdm-new (compare: diff -u"* ]] ||
  upd_report+=" [no edited-file note]"
[[ ! -e "$upd_home/.gpg-agent-gnome" && "$upd_log" == *"$upd_home/.gpg-agent-gnome is gone, so --update leaves it out; to put it back, run: install -Dm744 $REPO_ROOT/dotfiles/.gpg-agent-gnome $upd_home/.gpg-agent-gnome"* ]] ||
  upd_report+=" [removed dotfile recreated or no note]"
[[ "$(readlink "$upd_home/.config/autostart/lightxdm-gpg-agent-tty.desktop")" == "$TMP_DIR/update_dotfiles_desktop" ]] ||
  upd_report+=" [symlink replaced]"
[[ -x "$upd_home/.wayland-session" && "$upd_log" == *"$upd_home/.wayland-session is executable, so TTY1 starts it instead of startx; --update leaves it alone"* ]] ||
  upd_report+=" [executable .wayland-session moved or no note]"
if compgen -G "$upd_home/*.lightxdm-edited*" >/dev/null || compgen -G "$upd_home/.*.lightxdm-edited*" >/dev/null; then
  upd_report+=" [--update saved an edited copy]"
fi
# A dotfile this version adds for the first time (no record, no marker) is installed.
rm -f -- "$upd_home/.config/autostart/lightxdm-gpg-agent-tty.desktop"* 
grep -v -F -- 'lightxdm-gpg-agent-tty.desktop' "$upd_record" >"$upd_record.tmp" || true
mv -- "$upd_record.tmp" "$upd_record"
upd_log="$(upd_dotfiles update)" || upd_report+=" [update for a new dotfile failed: $upd_log]"
cmp -s "$upd_home/.config/autostart/lightxdm-gpg-agent-tty.desktop" "$REPO_ROOT/dotfiles/lightxdm-gpg-agent-tty.desktop" ||
  upd_report+=" [new dotfile not installed]"
# An executable directory ~/.wayland-session starts nothing (the login hooks need a regular file).
rm -f -- "$upd_home/.wayland-session"
mkdir -m 755 -- "$upd_home/.wayland-session"
upd_preview="$(upd_dotfiles preview)" || upd_report+=" [preview with a directory .wayland-session failed: $upd_preview]"
upd_log="$(upd_dotfiles update)" || upd_report+=" [update with a directory .wayland-session failed: $upd_log]"
[[ "$upd_preview $upd_log" != *"instead of startx"* ]] || upd_report+=" [directory .wayland-session called a launcher: $upd_preview $upd_log]"
rmdir -- "$upd_home/.wayland-session"
# A FIFO ~/.xinitrc is not the user's edits: no .lightxdm-new, which accept would refuse, and no diff
# command, which would block on it.
rm -f -- "$upd_home/.xinitrc" "$upd_home/.xinitrc.lightxdm-new"
mkfifo -- "$upd_home/.xinitrc"
upd_preview="$(upd_dotfiles preview)" || upd_report+=" [preview with a FIFO .xinitrc failed: $upd_preview]"
rm -f -- "$upd_home/.xinitrc"
mkfifo -- "$upd_home/.xinitrc"
upd_log="$(upd_dotfiles update)" || upd_report+=" [update with a FIFO .xinitrc failed: $upd_log]"
rm -f -- "$upd_home/.xinitrc"
grep -Fqx -- "Dotfile: $upd_home/.xinitrc (stays: not a regular file; --update)" <<<"$upd_preview" ||
  upd_report+=" [preview lacks the FIFO .xinitrc line: $upd_preview]"
[[ "$upd_log" == *"$upd_home/.xinitrc is not a regular file, so --update leaves it alone; move it aside, then run: $CMD_INSTALL --recover"* ]] ||
  upd_report+=" [no FIFO .xinitrc note: $upd_log]"
if [[ "$upd_preview $upd_log" == *"your own edits"* || "$upd_preview $upd_log" == *"diff -u"* || -e "$upd_home/.xinitrc.lightxdm-new" ]]; then
  upd_report+=" [FIFO .xinitrc called edited or given a .lightxdm-new: $upd_preview $upd_log]"
fi
# A symlink stays the user's own even when it points at a directory: the template goes beside it.
rm -f -- "$upd_home/.xinitrc" "$upd_home/.xinitrc.lightxdm-new"
mkdir -- "$TMP_DIR/update_dotfiles_dir"
ln -s -- "$TMP_DIR/update_dotfiles_dir" "$upd_home/.xinitrc"
upd_preview="$(upd_dotfiles preview)" || upd_report+=" [preview with a symlinked directory .xinitrc failed: $upd_preview]"
upd_log="$(upd_dotfiles update)" || upd_report+=" [update with a symlinked directory .xinitrc failed: $upd_log]"
grep -Fqx -- "Dotfile: $upd_home/.xinitrc (stays: your own edits; current template to $upd_home/.xinitrc.lightxdm-new)" <<<"$upd_preview" ||
  upd_report+=" [preview lacks the symlinked directory .xinitrc line: $upd_preview]"
if [[ "$(readlink "$upd_home/.xinitrc")" != "$TMP_DIR/update_dotfiles_dir" ]] ||
  ! cmp -s "$upd_home/.xinitrc.lightxdm-new" "$REPO_ROOT/dotfiles/.xinitrc-xfce"; then
  upd_report+=" [symlinked directory .xinitrc replaced or given no .lightxdm-new: $upd_log]"
fi
rm -f -- "$upd_home/.xinitrc" "$upd_home/.xinitrc.lightxdm-new"
if [[ -z "$upd_report" ]]; then
  pass "install.sh --update refreshes only unchanged lightXDM dotfiles and leaves edited, symlinked and removed ones as they are"
else
  fail "install.sh --update dotfiles:$upd_report"
fi
# A session template under ~/.config/lightxdm that changed since the last install still reaches
# ~/.xinitrc through --update, because the old copy is the one lightXDM recorded.
cus_home="$TMP_DIR/update_custom_home"
mkdir -p "$cus_home/.config/lightxdm"
printf '%s\n' '#!/bin/sh' 'exec startxfce4' >"$cus_home/.config/lightxdm/.xinitrc-xfce"
cus_report=""
# shellcheck disable=SC2016  # expand inside the child shell
cus_log="$(env HOME="$cus_home" bash -c 'source "$1/install.sh" && copy_dotfiles xfce' _ "$REPO_ROOT" 2>&1)" || cus_report+=" [install: $cus_log]"
printf '%s\n' '#!/bin/sh' '# version 2' 'exec startxfce4' >"$cus_home/.config/lightxdm/.xinitrc-xfce"
# shellcheck disable=SC2016  # expand inside the child shell
cus_log="$(env HOME="$cus_home" bash -c 'source "$1/install.sh" && UPDATE_RUN=1 && copy_dotfiles xfce' _ "$REPO_ROOT" 2>&1)" || cus_report+=" [update: $cus_log]"
cmp -s "$cus_home/.xinitrc" "$cus_home/.config/lightxdm/.xinitrc-xfce" || cus_report+=" [changed template not installed: $cus_log]"
[[ ! -e "$cus_home/.xinitrc.lightxdm-new" ]] || cus_report+=" [.lightxdm-new written]"
if [[ -z "$cus_report" ]]; then
  pass "install.sh --update installs a changed ~/.config/lightxdm template over the copy lightXDM recorded"
else
  fail "install.sh --update custom template:$cus_report"
fi

# The same Plasma launcher can be a rollback from GNOME, an unchanged install, or a legacy copy.
check_wayland_update() (
  local installed_de="$1" live_de="$2" mode="$3" expected_status="$4"
  local base_home="$TMP_DIR/update_wayland_${installed_de}_${live_de}_${mode}"
  local templates="$REPO_ROOT/dotfiles"
  local live="$templates/.wayland-session-$live_de"
  local source_sum=""
  source_sum="$(sha256sum <"$templates/.wayland-session-gnome")" || return 1
  source_sum="${source_sum%% *}"

  stage_wayland_home() {
    local home="$1" target="$1/.wayland-session" source="$1/.config/lightxdm/.wayland-session-gnome"
    rm -rf -- "$home" || return 1
    export HOME="$home"
    # The installer gives the launcher execute permission even when its source lacks it.
    install -Dm644 "$templates/.wayland-session-gnome" "$source" || return 1
    # Even the legacy case has an installed-dotfiles record for a different path.
    copy_dotfile 0 644 "$templates/.bash_profile" "$HOME/.bash_profile" || return 1
    if [[ "$installed_de" != none ]]; then
      copy_dotfile 0 755 "$templates/.wayland-session-$installed_de" "$target" || return 1
    fi
    install -m "$mode" "$live" "$target" || return 1
  }

  check_wayland_markers() {
    local target="$1"
    if [[ "$installed_de" != none ]]; then
      [[ -f "$target.lightxdm.absent" && ! -e "$target.lightxdm.bak" ]]
    else
      [[ ! -e "$target.lightxdm.absent" && ! -e "$target.lightxdm.bak" ]]
    fi
  }

  stage_wayland_home "$base_home" || return 1
  local target="$HOME/.wayland-session" source="$HOME/.config/lightxdm/.wayland-session-gnome"
  local candidate="$target.lightxdm-new" preview status_line before expected_line="Dotfile: $target"
  before="$(recorded_dotfile_sum "$target")"
  # shellcheck disable=SC2034  # read by the sourced install.sh functions
  UPDATE_RUN=1
  preview="$(copy_dotfiles gnome 1)" || return 1
  status_line="$(dotfile_status_line "$target" "$source")" || return 1
  [[ ! -e "$candidate" ]] || return 1
  copy_dotfiles gnome || return 1
  if [[ "$expected_status" == modified ]]; then
    expected_line+=" (stays: your own edits; current template to $candidate)"
    cmp -s "$live" "$target" && [[ "$(stat -c %a -- "$target")" == "$mode" ]] || return 1
    cmp -s "$source" "$candidate" && [[ -x "$candidate" ]] || return 1
    [[ "$(recorded_dotfile_sum "$target")" == "$before" ]] || return 1
  else
    cmp -s "$source" "$target" && [[ -x "$target" && ! -e "$candidate" ]] || return 1
  fi
  [[ "$status_line" == "  $target: $expected_status" ]] && grep -Fxq -- "$expected_line" <<<"$preview" || return 1

  # Verify dry-run acceptance, live acceptance, and interactive adoption (including a pre-existing edited copy).
  local action_mode accept_preview expected_adopt edited_copy prior_copy=""
  for action_mode in accept accept-numbered interactive interactive-numbered; do
    UPDATE_RUN=0
    stage_wayland_home "${base_home}_${action_mode}" || return 1
    target="$HOME/.wayland-session"
    source="$HOME/.config/lightxdm/.wayland-session-gnome"
    candidate="$target.lightxdm-new"
    before="$(recorded_dotfile_sum "$target")"
    if [[ "$expected_status" == modified ]]; then
      UPDATE_RUN=1
      copy_dotfiles gnome || return 1
      UPDATE_RUN=0
      expected_adopt="Would adopt $candidate -> $target (mode 755; preserving existing file before replacing)"
    else
      install -m 755 "$source" "$candidate" || return 1
      expected_adopt="Would adopt $candidate -> $target (mode 755) and remove $candidate"
    fi
    edited_copy="$target.lightxdm-edited"
    prior_copy=""
    if [[ "$action_mode" == *-numbered ]]; then
      prior_copy="$target.lightxdm-edited"
      printf '# prior edited launcher\n' >"$prior_copy" || return 1
      chmod 600 -- "$prior_copy" || return 1
      edited_copy="$target.lightxdm-edited.1"
    fi

    if [[ "$action_mode" == accept* ]]; then
      accept_preview="$(run_dotfile_updates accept 1)" || return 1
      grep -Fxq -- "$expected_adopt" <<<"$accept_preview" || return 1
    else
      accept_preview="$(run_dotfile_updates interactive 1 <<<"a")" || return 1
      grep -Fq -- "$expected_adopt" <<<"$accept_preview" || return 1
    fi
    cmp -s "$live" "$target" && [[ "$(stat -c %a -- "$target")" == "$mode" ]] || return 1
    cmp -s "$source" "$candidate" && [[ -x "$candidate" ]] || return 1
    [[ "$(recorded_dotfile_sum "$target")" == "$before" ]] || return 1
    [[ ! -e "$edited_copy" ]] || return 1
    check_wayland_markers "$target" || return 1

    if [[ "$action_mode" == accept* ]]; then
      run_dotfile_updates accept >/dev/null || return 1
    else
      run_dotfile_updates interactive >/dev/null <<<"a" || return 1
    fi
    cmp -s "$source" "$target" && [[ "$(stat -c %a -- "$target")" == "755" && ! -e "$candidate" ]] || return 1
    [[ "$(recorded_dotfile_sum "$target")" == "$source_sum" ]] || return 1
    check_wayland_markers "$target" || return 1
    if [[ "$expected_status" == modified ]]; then
      cmp -s "$live" "$edited_copy" && [[ "$(stat -c %a -- "$edited_copy")" == "$mode" ]] || return 1
    else
      [[ ! -e "$edited_copy" ]] || return 1
    fi
    if [[ -n "$prior_copy" ]]; then
      [[ "$(cat "$prior_copy")" == "# prior edited launcher" && "$(stat -c %a -- "$prior_copy")" == "600" ]] || return 1
    fi
  done
)
while read -r wl_case wl_installed wl_live wl_mode wl_status; do
  if wl_output="$(check_wayland_update "$wl_installed" "$wl_live" "$wl_mode" "$wl_status" 2>&1)"; then
    pass "Wayland launcher $wl_case agrees across --update, preview, --status and pending adoption"
  else
    fail "Wayland launcher $wl_case (--update, preview, --status and pending adoption): $wl_output"
  fi
done <<'EOF'
rollback gnome plasma 755 modified
disabled gnome gnome 644 modified
restored-current-template plasma gnome 755 up-to-date
recorded plasma plasma 700 matches recorded install
legacy none plasma 755 matches past lightXDM template
disabled-legacy none plasma 644 modified
EOF

# --update installs only the packages this lightXDM version adds to the saved list and leaves a listed
# package the user removed uninstalled; a group counts as installed while any member is. Without a
# saved list it installs nothing. A normal install asks pacman only for the packages nothing installed
# satisfies and saves the whole list.
pkg_home="$TMP_DIR/update_packages_home"
pkg_choices="$pkg_home/.local/state/lightxdm/install-choices"
pkg_stub_log="$TMP_DIR/update_packages_stub.log"
mkdir -p "${pkg_choices%/*}"
pkg_run() {
  : >"$pkg_stub_log"
  # shellcheck disable=SC2016  # expand inside the child shell
  env HOME="$pkg_home" STUB_LOG="$pkg_stub_log" STUB_PACMAN_MISSING="${2-gvfs-afc xfce4 gnome-keyring}" STUB_PACMAN_GROUPS="xfce4" \
    bash -c 'source "$1/install.sh" || exit 1; [[ "$2" == install ]] || UPDATE_RUN=1
      install_packages xfce && save_install_choices xfce 0 "" "" "${RECORDED_PACKAGES[@]}"' _ "$REPO_ROOT" "$1" 2>&1
}
pkg_report=""
pkg_all="$(list_packages xfce | tr '\n' ' ')"
pkg_all="${pkg_all% }"
pkg_log="$(pkg_run install)" || pkg_report+=" [install: $pkg_log]"
grep -Fqx -- "pacman -S --needed --noconfirm gvfs-afc xfce4 gnome-keyring" "$pkg_stub_log" ||
  pkg_report+=" [install did not ask for the unsatisfied packages: $(cat "$pkg_stub_log")]"
grep -Fqx -- "packages=$pkg_all" "$pkg_choices" || pkg_report+=" [install did not save the list: $(cat "$pkg_choices")]"
printf 'de=xfce\nno_packages=0\npackages=%s\n' "${pkg_all/ gnome-keyring/}" >"$pkg_choices"
pkg_log="$(pkg_run update)" || pkg_report+=" [update: $pkg_log]"
if ! grep -Fqx -- "pacman -S --needed --noconfirm gnome-keyring" "$pkg_stub_log" ||
  [[ "$(grep -c -- '-S ' "$pkg_stub_log")" != 1 ]]; then
  pkg_report+=" [update did not install only the added package: $(cat "$pkg_stub_log")]"
fi
[[ "$pkg_log" == *"Not installed, so --update leaves them out: gvfs-afc (lightXDM lists them for xfce). Install them again with: sudo pacman -S --needed gvfs-afc"* &&
  "$pkg_log" != *"xfce4 (lightXDM"* ]] || pkg_report+=" [missing-package note: $pkg_log]"
grep -Fqx -- "packages=$pkg_all" "$pkg_choices" || pkg_report+=" [update did not save the new list: $(cat "$pkg_choices")]"
# xfwm4 has a provider, xfce4-panel is new, and the user removed the previously listed xfce4-session.
printf 'de=xfce\nno_packages=0\npackages=%s\n' "${pkg_all/ xfce4 / }" >"$pkg_choices"
if pkg_log="$(STUB_PACMAN_GROUP_MEMBERS="xfce4=xfwm4,xfce4-panel,xfce4-session" pkg_run update "xfce4 xfce4-panel xfce4-session")" &&
  [[ "$(grep '^pacman -S ' "$pkg_stub_log")" == "pacman -S --needed --noconfirm xfce4-panel" ]] &&
  grep -Fqx -- "packages=$pkg_all" "$pkg_choices"; then
  pass "--update installs only the new group's unsatisfied, unrecorded member and saves the group name"
else
  fail "--update with a new xfce4 group (log=$(cat "$pkg_stub_log"), choices=$(cat "$pkg_choices"), output=$pkg_log)"
fi
# An added package an installed provider already satisfies (pacman -T leaves it out) is not installed.
printf 'de=xfce\nno_packages=0\npackages=%s\n' "${pkg_all/ gnome-keyring/}" >"$pkg_choices"
pkg_log="$(pkg_run update "gvfs-afc xfce4")" || pkg_report+=" [update with a provider: $pkg_log]"
if grep -q -- '-S ' "$pkg_stub_log" || [[ "$pkg_log" != *"No new packages for xfce."* ]]; then
  pkg_report+=" [update installed an added package a provider satisfies: log=$(cat "$pkg_stub_log"), out=$pkg_log]"
fi
printf 'de=xfce\nno_packages=0\n' >"$pkg_choices"
pkg_log="$(pkg_run update)" || pkg_report+=" [update without a list: $pkg_log]"
! grep -q -- '-S ' "$pkg_stub_log" || pkg_report+=" [update without a saved list installed: $(cat "$pkg_stub_log")]"
[[ "$pkg_log" == *"Not installed, so --update leaves them out: gvfs-afc"* ]] || pkg_report+=" [no note without a list: $pkg_log]"
printf 'de=xfce\nno_packages=0\npackages=%s\n' "${pkg_all/ gnome-keyring/}" >"$pkg_choices"
printf '%s\n' "$PAM_GNOME_KEYRING_AUTH" "$PAM_GNOME_KEYRING_SESSION" >"$update_login"
set +e
pkg_preview="$(env -u SHELLOPTS -u SUDO_USER HOME="$pkg_home" STUB_PACMAN_MISSING="gvfs-afc xfce4 gnome-keyring" STUB_PACMAN_GROUPS="xfce4" \
  LOGIN_FILE="$update_login" PAM_KEYRING_STATE="$update_record" PAM_LOGIN_BASE_STATE="$update_base" \
  bash "$REPO_ROOT/install.sh" --update --dry-run 2>&1)"
status=$?
pkg_provider_preview="$(env -u SHELLOPTS -u SUDO_USER HOME="$pkg_home" STUB_PACMAN_MISSING="gvfs-afc xfce4" STUB_PACMAN_GROUPS="xfce4" \
  LOGIN_FILE="$update_login" PAM_KEYRING_STATE="$update_record" PAM_LOGIN_BASE_STATE="$update_base" \
  bash "$REPO_ROOT/install.sh" --update --dry-run 2>&1)"
pkg_provider_status=$?
set -e
if [[ $status -ne 0 || "$pkg_preview" != *$'Packages (--update installs only the ones this lightXDM version adds):\n'* ||
  "$pkg_preview" != *"  install: gnome-keyring"* || "$pkg_preview" != *"  left out, not installed: gvfs-afc"* ||
  "$pkg_preview" == *"  install: xfce4-session"* ]]; then
  pkg_report+=" [preview: status=$status, output=$pkg_preview]"
fi
if [[ $pkg_provider_status -ne 0 || "$pkg_provider_preview" != *"  left out, not installed: gvfs-afc"* ||
  "$pkg_provider_preview" == *"  install: gnome-keyring"* ]]; then
  pkg_report+=" [preview with a provider: status=$pkg_provider_status, output=$pkg_provider_preview]"
fi
# A temporary --no-keyring on --update (for example when PAM has hand edits) keeps a previously saved
# keyring package in packages= so a later --update after PAM restore does not reinstall a removed one.
printf 'de=xfce\nno_packages=0\npackages=%s\n' "$pkg_all" >"$pkg_choices"
: >"$pkg_stub_log"
# shellcheck disable=SC2016
pkg_nk_log="$(env HOME="$pkg_home" STUB_LOG="$pkg_stub_log" STUB_PACMAN_MISSING="gnome-keyring" \
  bash -c 'source "$1/install.sh" && UPDATE_RUN=1 && install_packages xfce --no-keyring &&
    save_install_choices xfce 0 "" "" "${RECORDED_PACKAGES[@]}"' _ "$REPO_ROOT" 2>&1)" ||
  pkg_report+=" [--no-keyring update failed: $pkg_nk_log]"
grep -Fq -- ' gnome-keyring' "$pkg_choices" ||
  pkg_report+=" [--no-keyring update dropped saved gnome-keyring: $(cat "$pkg_choices")]"
: >"$pkg_stub_log"
# shellcheck disable=SC2016
pkg_restore_log="$(env HOME="$pkg_home" STUB_LOG="$pkg_stub_log" STUB_PACMAN_MISSING="gnome-keyring" \
  bash -c 'source "$1/install.sh" && UPDATE_RUN=1 && install_packages xfce &&
    save_install_choices xfce 0 "" "" "${RECORDED_PACKAGES[@]}"' _ "$REPO_ROOT" 2>&1)" ||
  pkg_report+=" [restored PAM update failed: $pkg_restore_log]"
if grep -q -- '-S ' "$pkg_stub_log" ||
  [[ "$pkg_restore_log" != *"Not installed, so --update leaves them out: gnome-keyring"* ]]; then
  pkg_report+=" [restored PAM update reinstalled removed gnome-keyring: log=$(cat "$pkg_stub_log"), out=$pkg_restore_log]"
fi
# An install that originally chose --no-keyring keeps gnome-keyring out of packages= on --update --no-keyring.
printf 'de=xfce\nno_packages=0\npackages=%s\n' "${pkg_all/ gnome-keyring/}" >"$pkg_choices"
# shellcheck disable=SC2016
env HOME="$pkg_home" STUB_LOG="$pkg_stub_log" \
  bash -c 'source "$1/install.sh" && UPDATE_RUN=1 && install_packages xfce --no-keyring &&
    save_install_choices xfce 0 "" "" "${RECORDED_PACKAGES[@]}"' _ "$REPO_ROOT" >/dev/null 2>&1 ||
  pkg_report+=" [orig --no-keyring update failed]"
! grep -Fq -- 'gnome-keyring' "$pkg_choices" ||
  pkg_report+=" [orig --no-keyring added gnome-keyring: $(cat "$pkg_choices")]"
# A --no-keyring install whose login file has user-added pam_gnome_keyring lines keeps --no-keyring on
# live --update, installs no keyring package, and writes no pam-keyring record.
nk_upd_dir="$TMP_DIR/update_no_keyring_user_pam"
nk_upd_home="$nk_upd_dir/home"
nk_upd_choices="$nk_upd_home/.local/state/lightxdm/install-choices"
nk_upd_login="$nk_upd_dir/login"
nk_upd_record="$nk_upd_dir/pam-keyring"
nk_upd_log="$nk_upd_dir/stub.log"
mkdir -p "$nk_upd_home" "$nk_upd_dir/bin"
cp "$tty1_bin/getent" "$nk_upd_dir/bin/"
printf '%s\n' '#%PAM-1.0' 'auth       include      system-local-login' 'session    include      system-local-login' >"$nk_upd_login"
nk_upd_run() {
  : >"$nk_upd_log"
  # shellcheck disable=SC2016
  env -u SHELLOPTS -u SUDO_USER HOME="$nk_upd_home" USER=tester PATH="$nk_upd_dir/bin:$sudo_pw_dir:$STUB_BIN:$PATH" STUB_LOG="$nk_upd_log" \
    LOGIN_FILE="$nk_upd_login" PAM_KEYRING_STATE="$nk_upd_record" PAM_LOGIN_BASE_STATE="$nk_upd_dir/pam-login-base" \
    GNOME_SESSION_TYPE_DEST="$nk_upd_dir/gnome-session-type.conf" DM_STATE_FILE="$nk_upd_dir/dm-state" \
    DISPLAY_MANAGER_LINK="$nk_upd_dir/display-manager.service" AUTOLOGIN_DROPIN_DIR="$nk_upd_dir/getty.d" \
    bash -c 'source "$1/install.sh"; shift; check_root() { :; }; enable_autologin() { echo "enable_autologin $1" >>"$STUB_LOG"; }; main "$@"' _ "$REPO_ROOT" "$@" 2>&1
}
nk_inst_out="$(nk_upd_run --no-keyring --de xfce)" || pkg_report+=" [nk install failed: $nk_inst_out]"
if ! grep -Fxq -- 'no_keyring=1' "$nk_upd_choices" || grep -q -- '^keyring=' "$nk_upd_choices" ||
  grep -Fq -- 'gnome-keyring' "$nk_upd_choices" || [[ -e "$nk_upd_record" ]]; then
  pkg_report+=" [nk install choices/record: choices=$(cat "$nk_upd_choices" 2>&1) rec_exists=$([[ -e "$nk_upd_record" ]] && echo 1 || echo 0)]"
fi
printf '%s\n' "$PAM_GNOME_KEYRING_AUTH" "$PAM_GNOME_KEYRING_SESSION" >>"$nk_upd_login"
nk_upd_out="$(nk_upd_run --update)" || pkg_report+=" [nk update failed: $nk_upd_out]"
if [[ "$nk_upd_out" != *"Updating with the saved choices: --de xfce --no-keyring"* ]] ||
  grep -Fq -- 'gnome-keyring' "$nk_upd_log" ||
  grep -Fq -- 'gnome-keyring' "$nk_upd_choices" ||
  ! grep -Fxq -- 'no_keyring=1' "$nk_upd_choices" ||
  [[ -e "$nk_upd_record" ]]; then
  pkg_report+=" [nk update with user pam_gnome_keyring: out=$nk_upd_out log=$(cat "$nk_upd_log") choices=$(cat "$nk_upd_choices" 2>&1)]"
fi
# A keyring install followed by an explicit --no-keyring --autologin reinstall leaves the old pam-keyring
# record in place, yet --update still passes --no-keyring, installs no keyring package, and restores no
# keyring lines after a .pacnew merge replaces the login file.
printf '%s\n' '#%PAM-1.0' 'auth       include      system-local-login' 'session    include      system-local-login' >"$nk_upd_login"
rm -f -- "$nk_upd_login.lightxdm.bak" "$nk_upd_record" "$nk_upd_dir/pam-login-base"
nk_kr_out="$(nk_upd_run --de xfce)" || pkg_report+=" [kr install before autologin reinstall failed: $nk_kr_out]"
nk_reinst_out="$(nk_upd_run --no-keyring --autologin --de xfce)" || pkg_report+=" [nk autologin reinstall failed: $nk_reinst_out]"
if [[ "$(cat "$nk_upd_record" 2>/dev/null)" != "gnome" ]] ||
  ! grep -Fxq -- 'no_keyring=1' "$nk_upd_choices" ||
  grep -q -- '^keyring=' "$nk_upd_choices" ||
  grep -Fq -- 'gnome-keyring' "$nk_upd_choices" ||
  ! grep -Fxq -- 'enable_autologin tester' "$nk_upd_log"; then
  pkg_report+=" [nk autologin reinstall state: rec=$(cat "$nk_upd_record" 2>&1) choices=$(cat "$nk_upd_choices" 2>&1) log=$(cat "$nk_upd_log")]"
fi
printf '%s\n' '#%PAM-1.0' '# stock login stack after a .pacnew merge' 'auth       include      system-local-login' 'session    include      system-local-login' >"$nk_upd_login"
nk_reinst_upd_out="$(STUB_PACMAN_OWNER=util-linux STUB_PACMAN_BACKUP="$nk_upd_login [unmodified]" \
  STUB_PACMAN_MISSING="gnome-keyring" nk_upd_run --update)" || pkg_report+=" [nk autologin update failed: $nk_reinst_upd_out]"
if [[ "$nk_reinst_upd_out" != *"Updating with the saved choices: --de xfce --no-keyring"* ]] ||
  grep -Fq -- 'gnome-keyring' "$nk_upd_log" ||
  grep -Fq -- 'gnome-keyring' "$nk_upd_choices" ||
  ! grep -Fxq -- 'no_keyring=1' "$nk_upd_choices" ||
  grep -Fq -- 'pam_gnome_keyring.so' "$nk_upd_login"; then
  pkg_report+=" [nk autologin update with old record: out=$nk_reinst_upd_out log=$(cat "$nk_upd_log") choices=$(cat "$nk_upd_choices" 2>&1) login=$(cat "$nk_upd_login")]"
fi
# --pam-only and --login-mode rewrite install-choices through update_install_choices_keyring, which keeps
# packages=: without it --update would treat a packaged install as one from before the list.
printf 'de=xfce\nno_packages=0\npackages=xfce4 gnome-keyring\n' >"$pkg_choices"
# shellcheck disable=SC2016
pkg_kr_log="$(env HOME="$pkg_home" bash -c 'source "$1/install.sh" && update_install_choices_keyring gnome 1 ""' _ "$REPO_ROOT" 2>&1)" ||
  pkg_report+=" [keyring rewrite failed: $pkg_kr_log]"
[[ "$(cat "$pkg_choices")" == $'de=xfce\nno_packages=0\npackages=xfce4 gnome-keyring\nkeyring=gnome\nno_keyring=1' ]] ||
  pkg_report+=" [keyring rewrite lost packages=: $(cat "$pkg_choices")]"
# saved_install_args reads an unterminated final line and honors a later no_packages=0 override.
printf 'de=i3\nno_packages=1' >"$pkg_choices"
# shellcheck disable=SC2016
pkg_saved_unterm="$(env HOME="$pkg_home" LOGIN_FILE="$update_login" PAM_KEYRING_STATE="$update_record" \
  bash -c 'source "$1/install.sh" && saved_install_args' _ "$REPO_ROOT" 2>&1)" ||
  pkg_report+=" [unterminated install-choices failed: $pkg_saved_unterm]"
grep -Fxq -- '--no-packages' <<<"$pkg_saved_unterm" ||
  pkg_report+=" [unterminated no_packages=1 ignored: $pkg_saved_unterm]"
printf 'no_packages=1\nde=i3\nno_packages=0' >"$pkg_choices"
# shellcheck disable=SC2016
pkg_saved_override="$(env HOME="$pkg_home" LOGIN_FILE="$update_login" PAM_KEYRING_STATE="$update_record" \
  bash -c 'source "$1/install.sh" && saved_install_args' _ "$REPO_ROOT" 2>&1)" ||
  pkg_report+=" [no_packages=0 override failed: $pkg_saved_override]"
if ! grep -Fxq -- 'i3' <<<"$pkg_saved_override" || grep -Fxq -- '--no-packages' <<<"$pkg_saved_override"; then
  pkg_report+=" [no_packages=0 override ignored: $pkg_saved_override]"
fi
if [[ -z "$pkg_report" ]]; then
  pass "install.sh --update installs only packages a newer lightXDM adds, preserves saved keyring package choices, and reads unterminated install-choices lines"
else
  fail "install.sh --update packages:$pkg_report"
fi

# install_packages on pacman failure logs the -Syu hint when the sync database is stale, and omits it when fresh
pkg_fail_stale_db="$TMP_DIR/pacman_db_stale_hint"
mkdir -p "$pkg_fail_stale_db/sync"
touch -d "8 days ago" "$pkg_fail_stale_db/sync/core.db"

set +e
# shellcheck disable=SC2016
pkg_fail_stale_out="$(env HOME="$TMP_DIR/home" PATH="$STUB_BIN:$PATH" STUB_PACMAN_EXIT=1 STUB_PACMAN_MISSING=xfce4 PACMAN_DB_DIR="$pkg_fail_stale_db" \
  bash -c 'source "$1/install.sh" && install_packages xfce' _ "$REPO_ROOT" 2>&1)"
pkg_fail_stale_status=$?
set -e
if [[ $pkg_fail_stale_status -ne 0 && "$pkg_fail_stale_out" == *"sync database is older than 7 days — run sudo pacman -Syu, then re-run"* ]]; then
  pass "install_packages logs stale sync database hint when pacman fails on stale database"
else
  fail "install_packages stale sync database hint (status=$pkg_fail_stale_status, output=$pkg_fail_stale_out)"
fi

set +e
# shellcheck disable=SC2016
pkg_fail_fresh_out="$(env HOME="$TMP_DIR/home" PATH="$STUB_BIN:$PATH" STUB_PACMAN_EXIT=1 STUB_PACMAN_MISSING=xfce4 PACMAN_DB_DIR="$PACMAN_DB_DIR" \
  bash -c 'source "$1/install.sh" && install_packages xfce' _ "$REPO_ROOT" 2>&1)"
pkg_fail_fresh_status=$?
set -e
if [[ $pkg_fail_fresh_status -ne 0 && "$pkg_fail_fresh_out" != *"sync database is older than 7 days — run sudo pacman -Syu, then re-run"* ]]; then
  pass "install_packages omits stale sync database hint when pacman fails on fresh database"
else
  fail "install_packages fresh sync database hint (status=$pkg_fail_fresh_status, output=$pkg_fail_fresh_out)"
fi

# A listed package an installed provider satisfies (budgie-desktop-git provides and conflicts with
# budgie-desktop) stays out of pacman -S --noconfirm, which would fail on the conflict; the saved list keeps it.
prov_dir="$TMP_DIR/install_provider"
mkdir -p "$prov_dir/home" "$prov_dir/bin"
cat >"$prov_dir/bin/sudo" <<'EOF'
#!/usr/bin/env bash
[[ "${1:-}" != -n ]] || shift
[[ "${1:-}" != -v ]] || exit 0
exec "$@"
EOF
chmod +x "$prov_dir/bin/sudo"
printf '%s\n' '#%PAM-1.0' 'auth       include      system-local-login' 'session    include      system-local-login' >"$prov_dir/login"
prov_pkgs="$(list_packages budgie | tr '\n' ' ')"
prov_pkgs="${prov_pkgs% }"
: >"$prov_dir/stub.log"
set +e
prov_out="$(env -u SHELLOPTS -u SUDO_USER HOME="$prov_dir/home" USER=tester PATH="$prov_dir/bin:$STUB_BIN:$PATH" \
  STUB_LOG="$prov_dir/stub.log" STUB_PACMAN_MISSING="${prov_pkgs/budgie-desktop /}" LOGIN_FILE="$prov_dir/login" \
  PAM_KEYRING_STATE="$prov_dir/pam-keyring" PAM_LOGIN_BASE_STATE="$prov_dir/pam-login-base" \
  GNOME_SESSION_TYPE_DEST="$prov_dir/gnome-session-type.conf" DM_STATE_FILE="$prov_dir/dm-state" \
  DISPLAY_MANAGER_LINK="$prov_dir/display-manager.service" AUTOLOGIN_DROPIN_DIR="$prov_dir/getty.d" \
  bash "$REPO_ROOT/install.sh" --de budgie --non-interactive 2>&1)"
prov_status=$?
prov_install="$(grep -- '^pacman -S ' "$prov_dir/stub.log")"
set -e
if [[ $prov_status -eq 0 && "$prov_install" == "pacman -S --needed --noconfirm ${prov_pkgs/budgie-desktop /}" ]] &&
  grep -Fxq -- "packages=$prov_pkgs" "$prov_dir/home/.local/state/lightxdm/install-choices"; then
  pass "install.sh --de budgie --non-interactive leaves a package an installed provider satisfies out of pacman -S and saves the whole list"
else
  fail "install.sh --de budgie with a budgie-desktop provider (status=$prov_status, log=$(cat "$prov_dir/stub.log"), output=$prov_out)"
fi

# A non-empty regular display-manager.service is a unit of its own that graphical.target starts next to TTY1, and no
# display manager can be disabled to stop it: the install and --fix stop with the move-aside remedy before sudo and
# any change, and so do their --dry-run previews; --update, which disables no display manager, still runs. A link there
# that systemd starts at boot to a unit that is not enabled as a display manager (systemctl is-enabled reports it
# indirect) stops them the same way, naming the target; a link to a stock display manager masked for this boot only
# stops them with the unmask --runtime remedy instead of the move.
dmu_dir="$TMP_DIR/install_dm_unit_file"
dmu_link="$dmu_dir/display-manager.service"
mkdir -p "$dmu_dir/home" "$dmu_dir/bin"
cat >"$dmu_dir/bin/sudo" <<'EOF'
#!/usr/bin/env bash
echo "sudo $*" >>"$STUB_LOG"
[[ "${1:-}" != -n ]] || shift
[[ "${1:-}" != -v ]] || exit 0
exec "$@"
EOF
chmod +x "$dmu_dir/bin/sudo"
printf '%s\n' '#%PAM-1.0' 'auth       include      system-local-login' 'session    include      system-local-login' >"$dmu_dir/login"
cp -- "$dmu_dir/login" "$dmu_dir/login.orig"
dmu_pkgs="$(list_packages xfce | tr '\n' ' ')"
printf -v dmu_remedy 'sudo mv -T --backup=numbered -- %q %q && sudo systemctl daemon-reload' "$dmu_link" "$dmu_link.lightxdm-moved"
dmu_run() {
  : >"$dmu_dir/stub.log"
  env -u SHELLOPTS -u SUDO_USER HOME="$dmu_dir/home" USER=tester PATH="$dmu_dir/bin:$STUB_BIN:$PATH" \
    STUB_LOG="$dmu_dir/stub.log" STUB_PACMAN_MISSING="$dmu_pkgs" LOGIN_FILE="$dmu_dir/login" \
    PAM_KEYRING_STATE="$dmu_dir/pam-keyring" PAM_LOGIN_BASE_STATE="$dmu_dir/pam-login-base" \
    GNOME_SESSION_TYPE_DEST="$dmu_dir/gnome-session-type.conf" DM_STATE_FILE="$dmu_dir/dm-state" \
    DISPLAY_MANAGER_LINK="$dmu_link" AUTOLOGIN_DROPIN_DIR="$dmu_dir/getty.d" \
    bash "$REPO_ROOT/install.sh" "$@" 2>&1
}
dmu_report=""
printf '[Service]\nExecStart=/usr/bin/true\n' >"$dmu_link"
for dmu_args in "--de xfce --non-interactive" "--fix --non-interactive --de xfce"; do
  read -r -a dmu_argv <<<"$dmu_args"
  set +e
  dmu_out="$(dmu_run "${dmu_argv[@]}")"
  dmu_status=$?
  set -e
  if [[ $dmu_status -ne 1 || "$dmu_out" != *"$dmu_remedy"* || -n "$(ls -A "$dmu_dir/home")" || -e "$dmu_dir/dm-state" ]] ||
    ! cmp -s -- "$dmu_dir/login" "$dmu_dir/login.orig" || grep -qE '^(sudo |pacman -S |systemctl disable)' "$dmu_dir/stub.log"; then
    dmu_report+=" [$dmu_args: status=$dmu_status, home=$(ls -A "$dmu_dir/home"), log=$(cat "$dmu_dir/stub.log"), output=$dmu_out]"
  fi
done
# Following that remedy never overwrites a unit moved aside earlier: with one already at .lightxdm-moved, the printed
# remedy (run only when it is exactly the expected command; sudo is stubbed) keeps it as .lightxdm-moved.~1~. The unit
# file is written again for the rows below.
printf '[Service]\nExecStart=/usr/bin/kiosk\n' >"$dmu_link.lightxdm-moved"
dmu_fix="${dmu_out##*move it aside with: }"
set +e
[[ "$dmu_fix" == "$dmu_remedy" ]] && env PATH="$dmu_dir/bin:$STUB_BIN:$PATH" STUB_LOG="$dmu_dir/stub.log" bash -c "$dmu_fix"
dmu_status=$?
set -e
if [[ $dmu_status -ne 0 || -e "$dmu_link" || "$(cat -- "$dmu_link.lightxdm-moved")" != *"/usr/bin/true"* ||
  "$(cat -- "$dmu_link.lightxdm-moved.~1~" 2>/dev/null)" != *"/usr/bin/kiosk"* ]]; then
  dmu_report+=" [move-aside remedy over an earlier one: fix=$dmu_fix, status=$dmu_status, files=$(ls -A "$dmu_dir")]"
fi
rm -f -- "$dmu_link.lightxdm-moved" "$dmu_link.lightxdm-moved.~1~"
printf '[Service]\nExecStart=/usr/bin/true\n' >"$dmu_link"
for dmu_args in "--dry-run --de xfce" "--fix --dry-run --de xfce"; do
  read -r -a dmu_argv <<<"$dmu_args"
  set +e
  dmu_out="$(dmu_run "${dmu_argv[@]}")"
  dmu_status=$?
  set -e
  [[ $dmu_status -eq 1 && "$dmu_out" == *"$dmu_remedy"* ]] || dmu_report+=" [$dmu_args: status=$dmu_status, output=$dmu_out]"
done
# The link case, live and previewed: the same stop before any change, naming the target.
printf '[Service]\nExecStart=/usr/bin/true\n' >"$dmu_dir/kiosk.service"
rm -f -- "$dmu_link"
ln -s -- "$dmu_dir/kiosk.service" "$dmu_link"
for dmu_args in "--de xfce --non-interactive" "--fix --non-interactive --de xfce" "--dry-run --de xfce" "--fix --dry-run --de xfce"; do
  read -r -a dmu_argv <<<"$dmu_args"
  set +e
  dmu_out="$(STUB_SYSTEMCTL_STATE=indirect dmu_run "${dmu_argv[@]}")"
  dmu_status=$?
  set -e
  if [[ $dmu_status -ne 1 || "$dmu_out" != *"$dmu_link links to $dmu_dir/kiosk.service, which is not enabled as a display manager"* ||
    "$dmu_out" != *"$dmu_remedy"* || -n "$(ls -A "$dmu_dir/home")" || -e "$dmu_dir/dm-state" ]] ||
    ! cmp -s -- "$dmu_dir/login" "$dmu_dir/login.orig" || grep -qE '^(sudo |pacman -S |systemctl disable)' "$dmu_dir/stub.log"; then
    dmu_report+=" [link $dmu_args: status=$dmu_status, home=$(ls -A "$dmu_dir/home"), log=$(cat "$dmu_dir/stub.log"), output=$dmu_out]"
  fi
done
# A link to sddm.service in the unit path, masked for this boot only: its file declares the alias, so the unmask makes
# it an enabled unit the install disables and uninstall restores; the stop names that and no move.
mkdir -p "$dmu_dir/units"
printf '[Service]\nExecStart=/usr/bin/sddm\n[Install]\nAlias=display-manager.service\n' >"$dmu_dir/units/sddm.service"
ln -sfn -- "$dmu_dir/units/sddm.service" "$dmu_link"
for dmu_args in "--de xfce --non-interactive" "--fix --non-interactive --de xfce" "--dry-run --de xfce" "--fix --dry-run --de xfce"; do
  read -r -a dmu_argv <<<"$dmu_args"
  set +e
  dmu_out="$(SYSTEMD_UNIT_DIRS="$dmu_dir/units" STUB_SYSTEMCTL_STATE=masked-runtime dmu_run "${dmu_argv[@]}")"
  dmu_status=$?
  set -e
  if [[ $dmu_status -ne 1 || "$dmu_out" != *"$dmu_link links to sddm.service, which is masked for this boot only and starts again at the next boot"* ||
    "$dmu_out" != *"unmask it with: sudo systemctl unmask --runtime sddm.service (or reboot without systemd.mask=sddm.service)"* ||
    "$dmu_out" == *"$dmu_remedy"* || -n "$(ls -A "$dmu_dir/home")" || -e "$dmu_dir/dm-state" ]] ||
    ! cmp -s -- "$dmu_dir/login" "$dmu_dir/login.orig" || grep -qE '^(sudo |pacman -S |systemctl disable)' "$dmu_dir/stub.log"; then
    dmu_report+=" [masked-runtime $dmu_args: status=$dmu_status, home=$(ls -A "$dmu_dir/home"), log=$(cat "$dmu_dir/stub.log"), output=$dmu_out]"
  fi
done
# A link that disabling sddm.service would delete for good stops them the same way, with the move and its own reason,
# while that unit is enabled, next to the stock units/sddm.service: (a) a link out of the unit path to a copy named
# sddm.service; (e) a link to etc/sddm.service, a linked unit file whose target is itself a link (opt/sddm.service ->
# opt-1.2/sddm.service), which systemctl link refuses to put back; (f) a link straight to that target. A linked unit file
# systemctl link can put back (systemctl link, or systemctl enable /path) is theirs to disable and link back, so
# uninstall.sh's enable finds it: (b) a link to etc/sddm.service linking to the file opt/sddm.service, and (c) a link
# straight to that file; (d), (b) masked for this boot only, stops them with the unmask, which makes it (b). Live runs
# start from a clean home, login file and records; the stub reports ly@tty1.service enabled too.
dmu_reset() {
  rm -rf -- "${dmu_dir:?}/home" "$dmu_dir/dm-state" "$dmu_dir/pam-keyring" "$dmu_dir/pam-login-base" \
    "$dmu_dir/gnome-session-type.conf" "$dmu_dir/getty.d" "$dmu_dir/login.lightxdm.bak"
  mkdir -- "$dmu_dir/home"
  cp -- "$dmu_dir/login.orig" "$dmu_dir/login"
}
# Each run's disable of sddm.service and its link-back, in order, as the systemctl stub logs them.
dmu_relinks() {
  grep -E '^systemctl (disable sddm\.service|link )' "$dmu_dir/stub.log" || true
}
mkdir -p "$dmu_dir/etc" "$dmu_dir/opt" "$dmu_dir/opt-1.2"
printf '[Service]\nExecStart=/usr/bin/sddm --patched\n[Install]\nAlias=display-manager.service\n' >"$dmu_dir/opt-1.2/sddm.service"
for dmu_row in a:enabled b:enabled c:enabled d:masked-runtime e:enabled f:enabled; do
  IFS=: read -r dmu_layout dmu_state <<<"$dmu_row"
  rm -f -- "$dmu_dir/etc/sddm.service" "$dmu_dir/opt/sddm.service"
  if [[ "$dmu_layout" == [ef] ]]; then
    ln -s -- "$dmu_dir/opt-1.2/sddm.service" "$dmu_dir/opt/sddm.service"
  else
    cp -- "$dmu_dir/opt-1.2/sddm.service" "$dmu_dir/opt/sddm.service"
  fi
  [[ "$dmu_layout" == a ]] || ln -s -- "$dmu_dir/opt/sddm.service" "$dmu_dir/etc/sddm.service"
  if [[ "$dmu_layout" == [bde] ]]; then
    ln -sfn -- "$dmu_dir/etc/sddm.service" "$dmu_link"
  else
    ln -sfn -- "$dmu_dir/opt/sddm.service" "$dmu_link"
  fi
  dmu_what="$dmu_link links to $dmu_dir/opt/sddm.service"
  [[ "$dmu_layout" != e ]] ||
    dmu_what="$dmu_link links to sddm.service, whose unit file $dmu_dir/etc/sddm.service links to $dmu_dir/opt/sddm.service"
  dmu_what+=", a unit file outside systemd's unit directories that graphical.target starts at boot next to TTY1; disabling sddm.service would delete that link, and uninstall.sh could not link it back."
  for dmu_args in "--de xfce --non-interactive" "--fix --non-interactive --de xfce" "--dry-run --de xfce" "--fix --dry-run --de xfce"; do
    read -r -a dmu_argv <<<"$dmu_args"
    dmu_reset
    set +e
    dmu_out="$(SYSTEMD_UNIT_DIRS="$dmu_dir/etc:$dmu_dir/units" STUB_SYSTEMCTL_STATE="$dmu_state" dmu_run "${dmu_argv[@]}")"
    dmu_status=$?
    set -e
    case "$dmu_layout:$dmu_args" in
      [bc]:*--dry-run*)
        [[ $dmu_status -eq 0 && -z "$(dmu_relinks)" &&
          "$dmu_out" == *"Display manager: sddm.service (its linked unit file is linked back after the disable: sudo systemctl link -- $dmu_dir/opt/sddm.service)"* ]]
        ;;
      [bc]:*)
        # The live --fix ends with --doctor, which still sees the stub's units enabled: its status is not the point.
        [[ ( $dmu_status -eq 0 || "$dmu_args" == --fix* ) && "$(dmu_relinks)" == "systemctl disable sddm.service"$'\n'"systemctl link -- $dmu_dir/opt/sddm.service" ]]
        ;;
      d:*)
        [[ $dmu_status -eq 1 && "$dmu_out" == *"$dmu_link links to sddm.service, which is masked for this boot only and starts again at the next boot"* &&
          "$dmu_out" == *"unmask it with: sudo systemctl unmask --runtime sddm.service (or reboot without systemd.mask=sddm.service)"* &&
          "$dmu_out" != *"$dmu_remedy"* && -z "$(ls -A "$dmu_dir/home")" && ! -e "$dmu_dir/dm-state" ]] &&
          cmp -s -- "$dmu_dir/login" "$dmu_dir/login.orig" && ! grep -qE '^(sudo |pacman -S |systemctl disable)' "$dmu_dir/stub.log"
        ;;
      *)
        [[ $dmu_status -eq 1 && "$dmu_out" == *"$dmu_what"* && "$dmu_out" == *"$dmu_remedy"* && "$dmu_out" != *"unmask it with"* &&
          -z "$(ls -A "$dmu_dir/home")" && ! -e "$dmu_dir/dm-state" ]] &&
          cmp -s -- "$dmu_dir/login" "$dmu_dir/login.orig" && ! grep -qE '^(sudo |pacman -S |systemctl disable)' "$dmu_dir/stub.log"
        ;;
    esac || dmu_report+=" [$dmu_row $dmu_args: status=$dmu_status, home=$(ls -A "$dmu_dir/home"), log=$(cat "$dmu_dir/stub.log"), output=$dmu_out]"
  done
done
# A linked unit file named display-manager.service itself (systemctl enable /path/display-manager.service links the
# first unit directory's etc/display-manager.service to it, and systemd reports display-manager.service enabled) stops
# them the same way, with the move and its own reason: graphical.target wants that name, so linked back after the
# disable it would start again. Neither the disable nor a link-back runs. The block's own link lies outside the unit
# path, where such a link stops them already, so this row uses etc/display-manager.service and restores the block's
# link and remedy after it.
dmu_link_default="$dmu_link" dmu_remedy_default="$dmu_remedy"
dmu_link="$dmu_dir/etc/display-manager.service"
printf -v dmu_remedy 'sudo mv -T --backup=numbered -- %q %q && sudo systemctl daemon-reload' "$dmu_link" "$dmu_link.lightxdm-moved"
printf '[Service]\nExecStart=/usr/bin/kiosk\n[Install]\nWantedBy=graphical.target\n' >"$dmu_dir/opt/display-manager.service"
ln -s -- "$dmu_dir/opt/display-manager.service" "$dmu_link"
dmu_what="$dmu_link links to $dmu_dir/opt/display-manager.service, a unit file outside systemd's unit directories that graphical.target starts at boot next to TTY1; disabling display-manager.service cannot hand the display over: graphical.target wants that name, so linked back it would start again."
for dmu_args in "--de xfce --non-interactive" "--fix --non-interactive --de xfce" "--dry-run --de xfce" "--fix --dry-run --de xfce"; do
  read -r -a dmu_argv <<<"$dmu_args"
  dmu_reset
  set +e
  dmu_out="$(SYSTEMD_UNIT_DIRS="$dmu_dir/etc:$dmu_dir/units" STUB_SYSTEMCTL_STATE=enabled dmu_run "${dmu_argv[@]}")"
  dmu_status=$?
  set -e
  if [[ $dmu_status -ne 1 || "$dmu_out" != *"$dmu_what"* || "$dmu_out" != *"$dmu_remedy"* || -n "$(ls -A "$dmu_dir/home")" ||
    -e "$dmu_dir/dm-state" ]] || ! cmp -s -- "$dmu_dir/login" "$dmu_dir/login.orig" ||
    grep -qE '^(sudo |pacman -S |systemctl (disable|link))' "$dmu_dir/stub.log"; then
    dmu_report+=" [display-manager.service linked unit file $dmu_args: status=$dmu_status, log=$(cat "$dmu_dir/stub.log"), output=$dmu_out]"
  fi
done
rm -f -- "$dmu_link" "$dmu_dir/opt/display-manager.service"
dmu_link="$dmu_link_default" dmu_remedy="$dmu_remedy_default"
# With no display-manager.service, the install and --fix still disable an enabled sddm.service listed among the unit
# files and link its linked unit file back, with a WantedBy=graphical.target [Install] section this time:
# (wanted) etc/sddm.service links to opt/sddm.service; it links there by (relative) ../opt/sddm.service or (dir-link)
# etc/custom/sddm.service, custom linking to opt, linked back by that target as systemd reads it, as systemctl link
# refuses a path under the unit path (the stub too); (in-path) it links by ../units/sddm.service to the stock unit,
# which is no linked unit file: no link-back. (refused) A failed link-back stops the install with the target on record.
# (chained) A link whose target is itself a link survives both the preview and the refused install.
# (lower) A linked unit file only in the
# second unit directory, run/sddm.service (linked there by hand, enabled by a hand-made .wants link), outlives the
# disable, which deletes only links in the first: no link-back, and (lower-chained) no loss when its target is itself a
# link.
rm -f -- "$dmu_link"
mkdir -p "$dmu_dir/run" "$dmu_dir/etc/graphical.target.wants"
printf '[Service]\nExecStart=/usr/bin/sddm --patched\n[Install]\nWantedBy=graphical.target\n' >"$dmu_dir/opt-1.2/sddm.service"
cat >"$dmu_dir/bin/systemctl" <<EOF
#!/usr/bin/env bash
[[ "\${1:-}" != list-unit-files ]] || echo 'sddm.service enabled'
$(printf '%q' "$STUB_BIN/systemctl") "\$@" || exit \$?
unit_dir="\${SYSTEMD_UNIT_DIRS%%:*}"
case "\$1:\${2:-}" in
  disable:sddm.service)
    cp -- "\$DM_STATE_FILE" "\$unit_dir/record-at-disable" && rm -f -- "\$unit_dir/\$2" ;;
  link:--) ln -s -- "\$3" "\$unit_dir/\${3##*/}" ;;
  enable:sddm.service)
    [[ -s "\$unit_dir/\$2" ]] && ln -sf -- "\$unit_dir/\$2" "\$unit_dir/graphical.target.wants/\$2" ;;
esac
EOF
chmod +x "$dmu_dir/bin/systemctl"
for dmu_layout in wanted relative dir-link in-path lower lower-chained chained refused; do
  rm -f -- "$dmu_dir/etc/sddm.service" "$dmu_dir/opt/sddm.service" "$dmu_dir/etc/custom" "$dmu_dir/run/sddm.service" "$dmu_dir/etc/record-at-disable" \
    "$dmu_dir/etc/graphical.target.wants/sddm.service"
  if [[ "$dmu_layout" == *chained ]]; then
    ln -s -- "$dmu_dir/opt-1.2/sddm.service" "$dmu_dir/opt/sddm.service"
  else
    cp -- "$dmu_dir/opt-1.2/sddm.service" "$dmu_dir/opt/sddm.service"
  fi
  dmu_target="$dmu_dir/opt/sddm.service"
  case "$dmu_layout" in
    relative) ln -s -- ../opt/sddm.service "$dmu_dir/etc/sddm.service" ;;
    refused)
      mkdir -p -- "$dmu_dir/external units"
      dmu_target="$dmu_dir/external units/sddm.service"
      cp -- "$dmu_dir/opt/sddm.service" "$dmu_target"
      ln -s -- "$dmu_target" "$dmu_dir/etc/sddm.service"
      ;;
    dir-link) ln -s -- "$dmu_dir/opt" "$dmu_dir/etc/custom" && ln -s -- "$dmu_dir/etc/custom/sddm.service" "$dmu_dir/etc/sddm.service" ;;
    in-path) ln -s -- ../units/sddm.service "$dmu_dir/etc/sddm.service" ;;
    lower*)
      ln -s -- "$dmu_dir/opt/sddm.service" "$dmu_dir/run/sddm.service" &&
        ln -s -- ../../run/sddm.service "$dmu_dir/etc/graphical.target.wants/sddm.service"
      ;;
    *) ln -s -- "$dmu_dir/opt/sddm.service" "$dmu_dir/etc/sddm.service" ;;
  esac
  for dmu_args in "--dry-run --de xfce" "--de xfce --non-interactive"; do
    read -r -a dmu_argv <<<"$dmu_args"
    dmu_reset
    dmu_fail_link=0
    if [[ "$dmu_layout" == refused ]]; then
      dmu_fail_link=1
      printf '%s\n' greetd.service sddm.service >"$dmu_dir/dm-state"
    fi
    set +e
    dmu_out="$(SYSTEMD_UNIT_DIRS="$dmu_dir/etc:$dmu_dir/run:$dmu_dir/units" STUB_SYSTEMCTL_STATE=enabled \
      STUB_SYSTEMCTL_FAIL_LINK="$dmu_fail_link" dmu_run "${dmu_argv[@]}")"
    dmu_status=$?
    set -e
    dmu_want_status=0
    dmu_record="sddm.service"$'\t'"$dmu_target"
    if [[ "$dmu_layout" == chained ]]; then
      dmu_want_status=1 dmu_want_log=""
      dmu_want_out="systemctl link cannot restore"
      [[ "$(readlink -- "$dmu_dir/etc/sddm.service")" == "$dmu_target" && ! -e "$dmu_dir/dm-state" &&
        ! -e "$dmu_dir/etc/record-at-disable" ]] || dmu_report+=" [chained link or state changed]"
    elif [[ "$dmu_args" == --dry-run* ]]; then
      dmu_want_log=""
      case "$dmu_layout" in
        in-path | lower*) dmu_want_out=$'Display manager: sddm.service\n' ;;
        *) printf -v dmu_want_out 'Display manager: sddm.service (its linked unit file is linked back after the disable: sudo systemctl link -- %q)' "$dmu_target" ;;
      esac
    else
      dmu_want_log="systemctl disable sddm.service"$'\n'"systemctl link -- $dmu_target" dmu_want_out="Disabled display manager(s): sddm"
      case "$dmu_layout" in
        in-path | lower*) dmu_want_log="systemctl disable sddm.service" dmu_record="sddm.service" ;;
        refused)
          dmu_want_status=1 dmu_want_out="Could not link $dmu_target back for sddm.service"
          [[ ! -L "$dmu_dir/etc/sddm.service" && "$(cat -- "$dmu_dir/dm-state")" == "greetd.service"$'\n'"$dmu_record" ]] ||
            dmu_report+=" [failed relink lost or duplicated the rollback record]"
          ;;
      esac
      grep -Fxq -- "$dmu_record" "$dmu_dir/etc/record-at-disable" && grep -Fxq -- "$dmu_record" "$dmu_dir/dm-state" ||
        dmu_report+=" [$dmu_layout: missing record before or after disable]"
    fi
    if [[ $dmu_status -ne $dmu_want_status || "$(dmu_relinks)" != "$dmu_want_log" || "$dmu_out" != *"$dmu_want_out"* ]] ||
      [[ "$dmu_layout" != refused && "$dmu_layout" != chained && "$dmu_out" == *WARNING* ]]; then
      dmu_report+=" [$dmu_layout $dmu_args: status=$dmu_status, log=$(cat "$dmu_dir/stub.log"), output=$dmu_out]"
    fi
  done
done
# Roll back the refused relink above. A missing link takes precedence over both "not-found" and the stock unit
# in the lower directory. A successful name-only entry must not clear the linked entry that still needs retry.
if [[ $EUID -ne 0 && $can_unshare -eq 0 ]]; then
  skip "uninstall.sh retries a failed display-manager relink (unshare -r unavailable)"
else
  dmu_root=()
  [[ $EUID -eq 0 ]] || dmu_root=(unshare -r)
  printf '1000\n' >"$dmu_dir/owner-uid"
  dmu_rollback() {
    : >"$dmu_dir/stub.log"
    env -u SUDO_USER PATH="$dmu_dir/bin:$STUB_BIN:$PATH" HOME="$dmu_dir/home" TARGET_HOME="$dmu_dir/home" \
      MACHINE_OWNER_FILE="$dmu_dir/owner-uid" LOGIN_FILE="$dmu_dir/login" OVERRIDE_DIR="$dmu_dir/getty.d" \
      PAM_KEYRING_STATE="$dmu_dir/pam-keyring" PAM_LOGIN_BASE_STATE="$dmu_dir/pam-login-base" \
      GNOME_SESSION_TYPE_DEST="$dmu_dir/gnome-session-type.conf" POLKIT_RULE="$dmu_dir/polkit" \
      DM_STATE_FILE="${DMU_STATE_FILE:-$dmu_dir/dm-state}" DISPLAY_MANAGER_LINK="$dmu_link" SYSTEMD_UNIT_DIRS="$dmu_dir/etc:$dmu_dir/units" \
      STUB_LOG="$dmu_dir/stub.log" STUB_SYSTEMCTL_STATE=not-found "${dmu_root[@]}" bash "$REPO_ROOT/uninstall.sh" "$@" 2>&1
  }
  dmu_retry_report=""
  dmu_out="$(STUB_SYSTEMCTL_STATE=not-found dmu_run --status)" || dmu_retry_report+=" [status failed: $dmu_out]"
  [[ "$dmu_out" == *"Disabled display managers: greetd.service (not-found) sddm.service (not-found)"* ]] ||
    dmu_retry_report+=" [status of mixed records: $dmu_out]"
  dmu_out="$(dmu_rollback --dry-run)" || dmu_retry_report+=" [preview failed: $dmu_out]"
  [[ "$dmu_out" == *"Would link sddm.service to $dmu_target before re-enabling it."* &&
    "$dmu_out" == *"Would re-enable display manager: sddm.service"* && ! -L "$dmu_dir/etc/sddm.service" ]] ||
    dmu_retry_report+=" [preview of missing link: $dmu_out]"
  dmu_rc=0
  dmu_out="$(STUB_SYSTEMCTL_FAIL_LINK=1 dmu_rollback)" || dmu_rc=$?
  [[ $dmu_rc -eq 1 && "$(cat -- "$dmu_dir/dm-state")" == "$dmu_record" && ! -L "$dmu_dir/etc/sddm.service" ]] &&
    grep -Fxq -- 'systemctl enable greetd.service' "$dmu_dir/stub.log" &&
    ! grep -Fxq -- 'systemctl enable sddm.service' "$dmu_dir/stub.log" || dmu_retry_report+=" [failed link: $dmu_out]"

  # Replay validates the recorded path again, even if the unit name also exists in the vendor directory.
  ln -s -- "$dmu_dir/units" "$dmu_dir/vendor"
  mkdir -p "$dmu_dir/chained" "$dmu_dir/empty"
  : >"$dmu_dir/empty/sddm.service"
  ln -s -- "$dmu_target" "$dmu_dir/chained/sddm.service"
  for dmu_invalid in '' 'relative/sddm.service' "$dmu_dir/kiosk.service" "$dmu_dir/vendor/sddm.service" \
    "$dmu_dir/chained/sddm.service" "$dmu_dir/empty/sddm.service" "$dmu_dir/missing/sddm.service"; do
    printf 'sddm.service\t%s\n' "$dmu_invalid" >"$dmu_dir/invalid-record"
    dmu_rc=0
    dmu_out="$(DMU_STATE_FILE="$dmu_dir/invalid-record" dmu_rollback)" || dmu_rc=$?
    [[ $dmu_rc -eq 1 && "$(cat -- "$dmu_dir/invalid-record")" == "sddm.service"$'\t'"$dmu_invalid" ]] &&
      ! grep -Eq '^systemctl (link|enable) ' "$dmu_dir/stub.log" || dmu_retry_report+=" [accepted $dmu_invalid: $dmu_out]"
  done
  dmu_rc=0
  dmu_out="$(STUB_SYSTEMCTL_FAIL_UNIT=sddm.service dmu_rollback)" || dmu_rc=$?
  [[ $dmu_rc -eq 1 && "$(cat -- "$dmu_dir/dm-state")" == "$dmu_record" &&
    "$(readlink -- "$dmu_dir/etc/sddm.service")" == "$dmu_target" &&
    "$(grep -E '^systemctl (link|enable) ' "$dmu_dir/stub.log")" == "systemctl link -- $dmu_target"$'\n'"systemctl enable sddm.service" ]] ||
    dmu_retry_report+=" [failed enable after linking: $dmu_out]"
  dmu_out="$(dmu_rollback)" || dmu_retry_report+=" [retry failed: $dmu_out]"
  [[ ! -e "$dmu_dir/dm-state" && ! -e "$dmu_dir/owner-uid" &&
    "$dmu_dir/etc/graphical.target.wants/sddm.service" -ef "$dmu_target" ]] || dmu_retry_report+=" [retry did not finish: $dmu_out]"
  if [[ -z "$dmu_retry_report" ]]; then
    pass "uninstall.sh validates and restores the recorded display-manager link and retains failed links and enables for retry"
  else
    fail "linked display manager rollback:$dmu_retry_report"
  fi
fi
# Defensive: a linked unit file whose target is named otherwise cannot be linked back by that name, so linked_unit_file
# returns 2 for it; systemd 262 reports such a file 'alias', so no enabled unit has one.
printf '[Service]\nExecStart=/usr/bin/sddm --patched\n' >"$dmu_dir/opt/kiosk.service"
ln -sfn -- "$dmu_dir/opt/kiosk.service" "$dmu_dir/etc/sddm.service"
dmu_rc=0 dmu_renamed_link="" dmu_renamed_target=""
SYSTEMD_UNIT_DIRS="$dmu_dir/etc:$dmu_dir/run:$dmu_dir/units" linked_unit_file sddm.service dmu_renamed_link dmu_renamed_target ||
  dmu_rc=$?
[[ $dmu_rc -eq 2 && "$dmu_renamed_link" == "$dmu_dir/etc/sddm.service" && "$dmu_renamed_target" == "$dmu_dir/opt/kiosk.service" ]] ||
  dmu_report+=" [renamed linked unit file: rc=$dmu_rc, link=$dmu_renamed_link, target=$dmu_renamed_target]"
rm -f -- "$dmu_dir/etc/sddm.service"
# An instance of a linked template (systemctl enable /path/ly@.service, then systemctl enable ly@tty1.service, which
# links etc/ly@tty1.service to that file too) has no linked unit file of its own: its disable keeps etc/ly@.service,
# which uninstall.sh's enable reuses, so --dry-run names no loss for it.
cp -- "$dmu_dir/opt-1.2/sddm.service" "$dmu_dir/opt/ly@.service"
ln -s -- "$dmu_dir/opt/ly@.service" "$dmu_dir/etc/ly@.service"
ln -s -- "$dmu_dir/opt/ly@.service" "$dmu_dir/etc/ly@tty1.service"
dmu_reset
set +e
dmu_out="$(SYSTEMD_UNIT_DIRS="$dmu_dir/etc:$dmu_dir/units" STUB_SYSTEMCTL_STATE=enabled dmu_run --dry-run --de xfce)"
dmu_status=$?
set -e
[[ $dmu_status -eq 0 && "$dmu_out" == *$'Display manager: ly@tty1.service\n'* ]] ||
  dmu_report+=" [linked template instance --dry-run: status=$dmu_status, output=$dmu_out]"
rm -rf -- "${dmu_dir:?}/etc" "${dmu_dir:?}/run" "${dmu_dir:?}/opt" "${dmu_dir:?}/opt-1.2" "$dmu_dir/bin/systemctl"
dmu_reset
# The unit appears after a clean install: --update and its --dry-run go on as before.
dmu_out="$(dmu_run --de xfce --non-interactive)" || dmu_report+=" [clean install failed: $dmu_out]"
printf '[Service]\nExecStart=/usr/bin/true\n' >"$dmu_link"
for dmu_args in "--update --dry-run" "--update --non-interactive"; do
  read -r -a dmu_argv <<<"$dmu_args"
  set +e
  dmu_out="$(dmu_run "${dmu_argv[@]}")"
  dmu_status=$?
  set -e
  [[ $dmu_status -eq 0 && "$dmu_out" != *"$dmu_remedy"* ]] || dmu_report+=" [$dmu_args: status=$dmu_status, output=$dmu_out]"
done
# A link out of the unit path to a copy of the enabled sddm.service, next to the stock units/sddm.service, appears after
# the install: --update names the move that keeps it, not the disable that would delete it for good, and keeps the plain
# disable for ly@tty1.service, which that link does not hold.
mkdir -p "$dmu_dir/opt"
printf '[Service]\nExecStart=/usr/bin/sddm --patched\n[Install]\nAlias=display-manager.service\n' >"$dmu_dir/opt/sddm.service"
ln -sfn -- "$dmu_dir/opt/sddm.service" "$dmu_link"
set +e
dmu_out="$(SYSTEMD_UNIT_DIRS="$dmu_dir/etc:$dmu_dir/units" STUB_SYSTEMCTL_STATE=enabled dmu_run --update --non-interactive)"
dmu_status=$?
set -e
dmu_sddm_line="$(grep -F '=> sddm.service is enabled, so --update leaves it alone' <<<"$dmu_out" || true)"
dmu_ly_line="$(grep -F '=> ly@tty1.service is enabled, so --update leaves it alone' <<<"$dmu_out" || true)"
if [[ $dmu_status -ne 0 || "$dmu_sddm_line" != *"move display-manager.service aside (disabling sddm.service would delete its link for good): $dmu_remedy" ||
  "$dmu_sddm_line" == *"run: sudo systemctl disable sddm.service"* || "$dmu_ly_line" != *"run: sudo systemctl disable ly@tty1.service" ]]; then
  dmu_report+=" [--update with a link out of the unit path to a copy: status=$dmu_status, output=$dmu_out]"
fi
# So does it when sddm.service's own file is a linked unit file systemctl link can put back (etc/sddm.service links to
# opt-1.2/sddm.service): the link to the copy is still deleted for good.
mkdir -p "$dmu_dir/etc" "$dmu_dir/opt-1.2"
cp -- "$dmu_dir/opt/sddm.service" "$dmu_dir/opt-1.2/sddm.service"
ln -s -- "$dmu_dir/opt-1.2/sddm.service" "$dmu_dir/etc/sddm.service"
set +e
dmu_out="$(SYSTEMD_UNIT_DIRS="$dmu_dir/etc:$dmu_dir/units" STUB_SYSTEMCTL_STATE=enabled dmu_run --update --non-interactive)"
dmu_status=$?
set -e
dmu_sddm_line="$(grep -F '=> sddm.service is enabled, so --update leaves it alone' <<<"$dmu_out" || true)"
[[ $dmu_status -eq 0 && "$dmu_sddm_line" == *"move display-manager.service aside (disabling sddm.service would delete its link for good): $dmu_remedy" ]] ||
  dmu_report+=" [--update with a link out of the unit path to a copy, sddm.service linked: status=$dmu_status, output=$dmu_out]"
rm -f -- "$dmu_dir/etc/sddm.service" "$dmu_dir/opt-1.2/sddm.service"
# A linked unit file named display-manager.service itself, enabled after the install (etc/display-manager.service, as
# above): --update names the move, not the disable and link-back that would start it again, and gives that reason, not
# a link deleted for good: systemctl link can put this one back.
dmu_link="$dmu_dir/etc/display-manager.service"
printf -v dmu_remedy 'sudo mv -T --backup=numbered -- %q %q && sudo systemctl daemon-reload' "$dmu_link" "$dmu_link.lightxdm-moved"
mkdir -p "$dmu_dir/etc"
printf '[Service]\nExecStart=/usr/bin/kiosk\n[Install]\nWantedBy=graphical.target\n' >"$dmu_dir/opt/display-manager.service"
ln -s -- "$dmu_dir/opt/display-manager.service" "$dmu_link"
set +e
dmu_out="$(SYSTEMD_UNIT_DIRS="$dmu_dir/etc:$dmu_dir/units" STUB_SYSTEMCTL_STATE=enabled dmu_run --update --non-interactive)"
dmu_status=$?
set -e
dmu_dm_line="$(grep -F '=> display-manager.service is enabled, so --update leaves it alone' <<<"$dmu_out" || true)"
if [[ $dmu_status -ne 0 ||
  "$dmu_dm_line" != *"move display-manager.service aside (graphical.target starts it by that name, so a disable and link-back would start it again): $dmu_remedy" ||
  "$dmu_dm_line" == *"systemctl link"* || "$dmu_dm_line" == *"for good"* ]]; then
  dmu_report+=" [--update with a linked unit file named display-manager.service: status=$dmu_status, output=$dmu_out]"
fi
# With its target itself a link (opt/display-manager.service -> opt-1.2/display-manager.service), which systemctl link
# cannot put back, the disable would delete that link for good: --update gives that reason.
mkdir -p "$dmu_dir/opt-1.2"
mv -- "$dmu_dir/opt/display-manager.service" "$dmu_dir/opt-1.2/display-manager.service"
ln -s -- "$dmu_dir/opt-1.2/display-manager.service" "$dmu_dir/opt/display-manager.service"
set +e
dmu_out="$(SYSTEMD_UNIT_DIRS="$dmu_dir/etc:$dmu_dir/units" STUB_SYSTEMCTL_STATE=enabled dmu_run --update --non-interactive)"
dmu_status=$?
set -e
dmu_dm_line="$(grep -F '=> display-manager.service is enabled, so --update leaves it alone' <<<"$dmu_out" || true)"
if [[ $dmu_status -ne 0 ||
  "$dmu_dm_line" != *"move display-manager.service aside (disabling display-manager.service would delete its link for good): $dmu_remedy" ]]; then
  dmu_report+=" [--update with a chained linked unit file named display-manager.service: status=$dmu_status, output=$dmu_out]"
fi
dmu_link="$dmu_link_default" dmu_remedy="$dmu_remedy_default"
rm -rf -- "${dmu_dir:?}/opt" "${dmu_dir:?}/opt-1.2" "${dmu_dir:?}/etc"
if [[ -z "$dmu_report" ]]; then
  pass "install.sh stops the install, --dry-run and --fix before any change while display-manager.service is a unit file of its own, a link systemd starts at boot to a unit not enabled as a display manager (unmask for a stock one masked for this boot only), a link uninstall.sh could not link back or a linked unit file named display-manager.service, links a disabled display manager's linked unit file in the first unit directory back, keeps a unit moved aside earlier when the move-aside remedy runs, and --update still runs, naming the move that keeps such a link"
else
  fail "install.sh with a regular or linked display-manager.service:$dmu_report"
fi

# A group in the list (i3) is resolved to its members before that check, so a member an installed provider
# satisfies (i3lock-color provides and conflicts with i3lock) stays out of pacman -S too; with every member
# satisfied or up to date no pacman -S runs, and a failed resolution or a failed deptest of the members keeps
# the group name. The saved list keeps the group either way.
grp_home="$TMP_DIR/install_group_home"
grp_log="$TMP_DIR/install_group_stub.log"
grp_choices="$grp_home/.local/state/lightxdm/install-choices"
grp_members="i3=i3-wm,i3blocks,i3lock,i3status"
grp_pkgs="$(list_packages i3 | tr '\n' ' ')"
grp_pkgs="${grp_pkgs% }"
mkdir -p "$grp_home"
grp_report=""
# grp_check <label> <names pacman -T leaves unsatisfied> <group map> <-Sp exit> <expected pacman -S line, empty for none>
#   [name whose pacman -T query fails]
grp_check() {
  local out
  : >"$grp_log"
  rm -f -- "$grp_choices"
  # shellcheck disable=SC2016  # expand inside the child shell
  out="$(env HOME="$grp_home" STUB_LOG="$grp_log" STUB_PACMAN_MISSING="$2" STUB_PACMAN_GROUP_MEMBERS="$3" STUB_PACMAN_SP_EXIT="$4" \
    STUB_PACMAN_T_FAIL_ON="${6:-}" \
    bash -c 'source "$1/install.sh" && install_packages i3 && save_install_choices i3 0 "" "" "${RECORDED_PACKAGES[@]}"' _ "$REPO_ROOT" 2>&1)" ||
    grp_report+=" [$1: run failed: $out]"
  [[ "$(grep -- '^pacman -S ' "$grp_log")" == "$5" ]] || grp_report+=" [$1: pacman -S: $(cat "$grp_log")]"
  grep -Fqx -- "packages=$grp_pkgs" "$grp_choices" || grp_report+=" [$1: saved list: $(cat "$grp_choices" 2>&1)]"
}
grp_check provider "i3 i3-wm i3blocks i3status" "$grp_members" 0 "pacman -S --needed --noconfirm i3-wm i3blocks i3status"
grep -Fqx -- "pacman -Sp -dd --needed --noconfirm --print-format %n -- i3" "$grp_log" ||
  grp_report+=" [resolution query: $(cat "$grp_log")]"
grp_check satisfied "i3" "$grp_members" 0 ""
# Nothing left to install must reach the deptest as no names, not one empty name pacman cannot satisfy.
grp_check up-to-date "i3" "i3=" 0 ""
grp_check failed-resolution "i3 i3-wm i3blocks i3status" "$grp_members" 1 "pacman -S --needed --noconfirm i3"
# The list's own deptest never names i3-wm, so only the members' deptest fails here.
grp_check failed-deptest "i3 i3-wm i3blocks i3status" "$grp_members" 0 "pacman -S --needed --noconfirm i3" i3-wm
if [[ -z "$grp_report" ]]; then
  pass "install_packages resolves a group to its members, so a member an installed provider satisfies stays out of pacman -S"
else
  fail "install_packages with a group:$grp_report"
fi

# --pam-only sets up only lightXDM's lines in the login file (and GNOME's session-type file): no
# packages, dotfiles, display managers or saved choices change, and its preview shows only that.
po_dir="$TMP_DIR/pam_only"
po_home="$po_dir/home"
mkdir -p "$po_home"
printf '%s\n' '#%PAM-1.0' 'auth       include      system-local-login' 'session    include      system-local-login' >"$po_dir/login"
po_run() {
  : >"$po_dir/stub.log"
  # shellcheck disable=SC2016  # expand inside the child shell
  env -u XDG_STATE_HOME HOME="$po_home" PATH="$dr_bin:$STUB_BIN:$PATH" STUB_LOG="$po_dir/stub.log" LOGIN_FILE="$po_dir/login" \
    PAM_KEYRING_STATE="$po_dir/pam-keyring" PAM_LOGIN_BASE_STATE="$po_dir/pam-login-base" \
    GNOME_SESSION_TYPE_DEST="$po_dir/gnome-session-type.conf" DM_STATE_FILE="$po_dir/dm-state" \
    DISPLAY_MANAGER_LINK="$po_dir/display-manager.service" AUTOLOGIN_DROPIN_DIR="$po_dir/getty.d" \
    bash -c 'source "$1/install.sh"; shift; check_root() { :; }; main "$@"' _ "$REPO_ROOT" "$@" 2>&1
}
po_report=""
po_out="$(po_run --dry-run --pam-only --de gnome --no-keyring)" || po_report+=" [dry-run failed: $po_out]"
if [[ "$po_out" != *"Desktop: gnome (--pam-only: no packages, dotfiles or display managers; saved choices record the keyring only for the saved desktop)"* ||
  "$po_out" != *"PAM keyring: skipped (--no-keyring)"* || "$po_out" != *"$gnome_marker"* || "$po_out" == *"Dotfile"* ||
  "$po_out" == *"Packages"* || "$po_out" == *"Display manager"* || "$po_out" == *"Install choices"* ]]; then
  po_report+=" [dry-run output: $po_out]"
fi
po_out="$(po_run --pam-only --de gnome)" || po_report+=" [run failed: $po_out]"
if ! grep -Fxq -- "$PAM_GNOME_KEYRING_AUTH" "$po_dir/login" || ! grep -Fxq -- "$gnome_marker" "$po_dir/login" ||
  [[ ! -f "$po_dir/gnome-session-type.conf" ]]; then
  po_report+=" [login: $(cat "$po_dir/login")]"
fi
[[ -z "$(ls -A "$po_home")" ]] || po_report+=" [home changed: $(ls -A "$po_home")]"
# -T too: install_packages runs pacman -S only for what pacman -T reports missing, and po_run's stub reports nothing missing.
! grep -qE '^pacman -[ST]|systemctl (disable|list-unit-files)' "$po_dir/stub.log" ||
  po_report+=" [packages or display managers touched: $(cat "$po_dir/stub.log")]"
[[ "$po_out" == *"Done (--pam-only)"* ]] || po_report+=" [no done line: $po_out]"
set +e
po_out="$(po_run --pam-only --no-keyring --autologin --de xfce)"
status=$?
set -e
[[ $status -eq 1 && "$po_out" == *"--pam-only changes only $po_dir/login and cannot be combined with --autologin"* ]] ||
  po_report+=" [with --autologin: status=$status, output=$po_out]"
set +e
po_out="$(po_run --pam-only)"
status=$?
set -e
[[ $status -eq 1 && ! -s "$po_dir/stub.log" && "$po_out" == *"No saved install choices"* ]] ||
  po_report+=" [without --de and no saved choices: status=$status, log=$(cat "$po_dir/stub.log"), output=$po_out]"
if [[ -z "$po_report" ]]; then
  pass "install.sh --pam-only adds only lightXDM's PAM lines and GNOME block, and previews only that"
else
  fail "install.sh --pam-only:$po_report"
fi

# --pam-only defaults to saved install-choices when --de is omitted, preserves a custom desktop's
# recorded kwallet backend when --keyring is omitted, and leaves install-choices untouched (with a note)
# when --de targets a different desktop than the saved one.
po_saved_dir="$TMP_DIR/pam_only_saved"
po_saved_home="$po_saved_dir/home"
mkdir -p "$po_saved_home/.local/state/lightxdm" "$po_saved_home/.config/lightxdm"
po_saved_choices="$po_saved_home/.local/state/lightxdm/install-choices"
po_saved_stock="$po_saved_dir/stock"
printf '%s\n' '#%PAM-1.0' 'auth       include      system-local-login' 'session    include      system-local-login' >"$po_saved_stock"
po_saved_run() {
  : >"$po_saved_dir/stub.log"
  # shellcheck disable=SC2016  # expand inside the child shell
  env -u XDG_STATE_HOME HOME="$po_saved_home" PATH="$dr_bin:$STUB_BIN:$PATH" STUB_LOG="$po_saved_dir/stub.log" \
    LOGIN_FILE="$po_saved_dir/login" PAM_KEYRING_STATE="$po_saved_dir/pam-keyring" \
    PAM_LOGIN_BASE_STATE="$po_saved_dir/pam-login-base" GNOME_SESSION_TYPE_DEST="$po_saved_dir/gnome-session-type.conf" \
    DM_STATE_FILE="$po_saved_dir/dm-state" DISPLAY_MANAGER_LINK="$po_saved_dir/display-manager.service" \
    AUTOLOGIN_DROPIN_DIR="$po_saved_dir/getty.d" \
    bash -c 'source "$1/install.sh"; shift; check_root() { :; }; main "$@"' _ "$REPO_ROOT" "$@" 2>&1
}
po_saved_report=""
# 1) Built-in saved desktop (plasma): --pam-only without --de previews and applies kwallet and updates install-choices.
cp -- "$po_saved_stock" "$po_saved_dir/login"
rm -f -- "$po_saved_dir/pam-keyring" "$po_saved_dir/pam-login-base" "$po_saved_dir/gnome-session-type.conf"
printf 'de=plasma\nno_packages=1\nno_keyring=1\n' >"$po_saved_choices"
po_saved_out="$(po_saved_run --dry-run --pam-only)" || po_saved_report+=" [plasma dry-run failed: $po_saved_out]"
if [[ "$po_saved_out" != *"Desktop: plasma (--pam-only:"* || "$po_saved_out" != *"pam_kwallet5.so"* ||
  -e "$po_saved_dir/pam-keyring" || "$(cat "$po_saved_choices")" != $'de=plasma\nno_packages=1\nno_keyring=1' ]]; then
  po_saved_report+=" [plasma dry-run: out=$po_saved_out choices=$(cat "$po_saved_choices" 2>&1)]"
fi
po_saved_out="$(po_saved_run --pam-only)" || po_saved_report+=" [plasma live failed: $po_saved_out]"
if ! grep -Fxq -- "$PAM_KWALLET_AUTH" "$po_saved_dir/login" ||
  ! grep -Fxq -- "$PAM_KWALLET_SESSION" "$po_saved_dir/login" ||
  grep -Fq 'pam_gnome_keyring.so' "$po_saved_dir/login" ||
  [[ "$(cat "$po_saved_dir/pam-keyring" 2>/dev/null || true)" != "kwallet" ||
    "$(cat "$po_saved_choices" 2>/dev/null || true)" != $'de=plasma\nno_packages=1\nkeyring=kwallet\nno_keyring=0' ]]; then
  po_saved_report+=" [plasma live: login=$(cat "$po_saved_dir/login") rec=$(cat "$po_saved_dir/pam-keyring" 2>&1) choices=$(cat "$po_saved_choices" 2>&1) out=$po_saved_out]"
fi
# 2) Custom kwallet desktop: --pam-only without --de/--keyring and --pam-only --de sway without --keyring keep pam_kwallet5.so.
printf '#!/bin/bash\nexec sway\n' >"$po_saved_home/.config/lightxdm/.wayland-session-sway"
cp -- "$po_saved_stock" "$po_saved_dir/login"
rm -f -- "$po_saved_dir/pam-keyring" "$po_saved_dir/pam-login-base"
printf 'de=sway\nno_packages=1\nkeyring=kwallet\nno_keyring=1\n' >"$po_saved_choices"
po_saved_out="$(po_saved_run --dry-run --pam-only)" || po_saved_report+=" [custom dry-run failed: $po_saved_out]"
if [[ "$po_saved_out" != *"Desktop: sway (--pam-only:"* || "$po_saved_out" != *"pam_kwallet5.so"* ||
  "$po_saved_out" == *"pam_gnome_keyring.so"* ]]; then
  po_saved_report+=" [custom dry-run: out=$po_saved_out]"
fi
po_saved_out="$(po_saved_run --pam-only)" || po_saved_report+=" [custom live no-de failed: $po_saved_out]"
if ! grep -Fxq -- "$PAM_KWALLET_AUTH" "$po_saved_dir/login" ||
  ! grep -Fxq -- "$PAM_KWALLET_SESSION" "$po_saved_dir/login" ||
  grep -Fq 'pam_gnome_keyring.so' "$po_saved_dir/login" ||
  [[ "$(cat "$po_saved_dir/pam-keyring" 2>/dev/null || true)" != "kwallet" ||
    "$(cat "$po_saved_choices" 2>/dev/null || true)" != $'de=sway\nno_packages=1\nkeyring=kwallet\nno_keyring=0' ]]; then
  po_saved_report+=" [custom live no-de: login=$(cat "$po_saved_dir/login") rec=$(cat "$po_saved_dir/pam-keyring" 2>&1) choices=$(cat "$po_saved_choices" 2>&1) out=$po_saved_out]"
fi
# Custom desktop with legacy install-choices (no keyring=) and kwallet in pam-keyring keeps pam_kwallet5.so via --de sway.
cp -- "$po_saved_stock" "$po_saved_dir/login"
printf 'kwallet\n' >"$po_saved_dir/pam-keyring"
printf 'de=sway\nno_packages=1\n' >"$po_saved_choices"
po_saved_out="$(po_saved_run --pam-only --de sway)" || po_saved_report+=" [custom legacy --de sway failed: $po_saved_out]"
if ! grep -Fxq -- "$PAM_KWALLET_AUTH" "$po_saved_dir/login" ||
  ! grep -Fxq -- "$PAM_KWALLET_SESSION" "$po_saved_dir/login" ||
  grep -Fq 'pam_gnome_keyring.so' "$po_saved_dir/login" ||
  [[ "$(cat "$po_saved_dir/pam-keyring" 2>/dev/null || true)" != "kwallet" ||
    "$(cat "$po_saved_choices" 2>/dev/null || true)" != $'de=sway\nno_packages=1\nkeyring=kwallet\nno_keyring=0' ]]; then
  po_saved_report+=" [custom legacy --de sway: login=$(cat "$po_saved_dir/login") rec=$(cat "$po_saved_dir/pam-keyring" 2>&1) choices=$(cat "$po_saved_choices" 2>&1) out=$po_saved_out]"
fi
# 3) --pam-only targeting another desktop than install-choices leaves install-choices unchanged with a note.
cp -- "$po_saved_stock" "$po_saved_dir/login"
rm -f -- "$po_saved_dir/pam-keyring"
printf 'de=i3\nno_packages=1\nkeyring=gnome\nno_keyring=0\n' >"$po_saved_choices"
po_saved_out="$(po_saved_run --pam-only --de plasma)" || po_saved_report+=" [other-de failed: $po_saved_out]"
if ! grep -Fxq -- "$PAM_KWALLET_AUTH" "$po_saved_dir/login" ||
  [[ "$(cat "$po_saved_dir/pam-keyring" 2>/dev/null || true)" != "kwallet" ||
    "$(cat "$po_saved_choices" 2>/dev/null || true)" != $'de=i3\nno_packages=1\nkeyring=gnome\nno_keyring=0' ||
    "$po_saved_out" != *"leaving saved install choices"* ||
    "$po_saved_out" != *"de=i3"* || "$po_saved_out" != *"targeted plasma"* ]]; then
  po_saved_report+=" [other-de: login=$(cat "$po_saved_dir/login") rec=$(cat "$po_saved_dir/pam-keyring" 2>&1) choices=$(cat "$po_saved_choices" 2>&1) out=$po_saved_out]"
fi
# 4) Clobber sequence: a saved custom kwallet desktop keeps kwallet after --pam-only for another desktop rewrote pam-keyring to gnome.
cp -- "$po_saved_stock" "$po_saved_dir/login"
printf 'kwallet\n' >"$po_saved_dir/pam-keyring"
printf 'de=sway\nno_packages=1\nkeyring=kwallet\nno_keyring=0\n' >"$po_saved_choices"
po_saved_out="$(po_saved_run --pam-only --de i3)" || po_saved_report+=" [clobber step1 --de i3 failed: $po_saved_out]"
if [[ "$(cat "$po_saved_dir/pam-keyring" 2>/dev/null || true)" != "gnome" ||
  "$(cat "$po_saved_choices" 2>/dev/null || true)" != $'de=sway\nno_packages=1\nkeyring=kwallet\nno_keyring=0' ]]; then
  po_saved_report+=" [clobber step1 state: rec=$(cat "$po_saved_dir/pam-keyring" 2>&1) choices=$(cat "$po_saved_choices" 2>&1)]"
fi
po_saved_out="$(po_saved_run --dry-run --pam-only)" || po_saved_report+=" [clobber dry-run failed: $po_saved_out]"
if [[ "$po_saved_out" != *"Desktop: sway (--pam-only:"* || "$po_saved_out" != *"pam_kwallet5.so"* ||
  "$po_saved_out" == *"add:"*"pam_gnome_keyring.so"* ]]; then
  po_saved_report+=" [clobber dry-run: out=$po_saved_out]"
fi
po_saved_out="$(po_saved_run --pam-only)" || po_saved_report+=" [clobber step2 --pam-only failed: $po_saved_out]"
if ! grep -Fxq -- "$PAM_KWALLET_AUTH" "$po_saved_dir/login" ||
  ! grep -Fxq -- "$PAM_KWALLET_SESSION" "$po_saved_dir/login" ||
  grep -Fq 'pam_gnome_keyring.so' "$po_saved_dir/login" ||
  [[ "$(cat "$po_saved_dir/pam-keyring" 2>/dev/null || true)" != "kwallet" ||
    "$(cat "$po_saved_choices" 2>/dev/null || true)" != $'de=sway\nno_packages=1\nkeyring=kwallet\nno_keyring=0' ]]; then
  po_saved_report+=" [clobber step2: login=$(cat "$po_saved_dir/login") rec=$(cat "$po_saved_dir/pam-keyring" 2>&1) choices=$(cat "$po_saved_choices" 2>&1) out=$po_saved_out]"
fi
# 5) Foreign kwallet record: an unsaved custom desktop and a saved custom no_keyring=1 desktop both default to gnome instead of inheriting kwallet.
printf '#!/bin/bash\nexec river\n' >"$po_saved_home/.config/lightxdm/.wayland-session-river"
cp -- "$po_saved_stock" "$po_saved_dir/login"
printf '%s\n%s\n' "$PAM_KWALLET_AUTH" "$PAM_KWALLET_SESSION" >>"$po_saved_dir/login"
printf 'kwallet\n' >"$po_saved_dir/pam-keyring"
printf 'de=sway\nno_packages=1\nkeyring=kwallet\nno_keyring=0\n' >"$po_saved_choices"
po_saved_out="$(po_saved_run --pam-only --de river)" || po_saved_report+=" [unsaved custom river failed: $po_saved_out]"
if ! grep -Fxq -- "$PAM_GNOME_KEYRING_AUTH" "$po_saved_dir/login" ||
  ! grep -Fxq -- "$PAM_GNOME_KEYRING_SESSION" "$po_saved_dir/login" ||
  grep -Fq 'pam_kwallet5.so' "$po_saved_dir/login" ||
  [[ "$(cat "$po_saved_dir/pam-keyring" 2>/dev/null || true)" != "gnome" ||
    "$(cat "$po_saved_choices" 2>/dev/null || true)" != $'de=sway\nno_packages=1\nkeyring=kwallet\nno_keyring=0' ||
    "$po_saved_out" != *"leaving saved install choices"* ]]; then
  po_saved_report+=" [unsaved custom river: login=$(cat "$po_saved_dir/login") rec=$(cat "$po_saved_dir/pam-keyring" 2>&1) choices=$(cat "$po_saved_choices" 2>&1) out=$po_saved_out]"
fi
cp -- "$po_saved_stock" "$po_saved_dir/login"
printf '%s\n%s\n' "$PAM_KWALLET_AUTH" "$PAM_KWALLET_SESSION" >>"$po_saved_dir/login"
printf 'kwallet\n' >"$po_saved_dir/pam-keyring"
printf 'de=sway\nno_packages=1\nno_keyring=1\n' >"$po_saved_choices"
po_saved_out="$(po_saved_run --pam-only)" || po_saved_report+=" [saved no_keyring=1 foreign kwallet failed: $po_saved_out]"
if ! grep -Fxq -- "$PAM_GNOME_KEYRING_AUTH" "$po_saved_dir/login" ||
  ! grep -Fxq -- "$PAM_GNOME_KEYRING_SESSION" "$po_saved_dir/login" ||
  grep -Fq 'pam_kwallet5.so' "$po_saved_dir/login" ||
  [[ "$(cat "$po_saved_dir/pam-keyring" 2>/dev/null || true)" != "gnome" ||
    "$(cat "$po_saved_choices" 2>/dev/null || true)" != $'de=sway\nno_packages=1\nkeyring=gnome\nno_keyring=0' ]]; then
  po_saved_report+=" [saved no_keyring=1 foreign kwallet: login=$(cat "$po_saved_dir/login") rec=$(cat "$po_saved_dir/pam-keyring" 2>&1) choices=$(cat "$po_saved_choices" 2>&1) out=$po_saved_out]"
fi
# 6) The saved custom desktop's template is gone (~/.xinitrc keeps working): --pam-only without --de, and
# with --de naming it as lightXDM's own hints do, still adds the keyring lines.
rm -f -- "$po_saved_home/.config/lightxdm/.wayland-session-sway"
for po_saved_de_args in "" "--de sway"; do
  cp -- "$po_saved_stock" "$po_saved_dir/login"
  rm -f -- "$po_saved_dir/pam-keyring"
  printf 'de=sway\nno_packages=1\n' >"$po_saved_choices"
  read -r -a po_saved_argv <<<"$po_saved_de_args"
  po_saved_out="$(po_saved_run --pam-only "${po_saved_argv[@]}")" ||
    po_saved_report+=" [no template ${po_saved_de_args:-without --de} failed: $po_saved_out]"
  if ! grep -Fxq -- "$PAM_GNOME_KEYRING_AUTH" "$po_saved_dir/login" ||
    ! grep -Fxq -- "$PAM_GNOME_KEYRING_SESSION" "$po_saved_dir/login" ||
    [[ "$po_saved_out" == *"Unsupported desktop environment"* ]]; then
    po_saved_report+=" [no template ${po_saved_de_args:-without --de}: login=$(cat "$po_saved_dir/login") out=$po_saved_out]"
  fi
done
if [[ -z "$po_saved_report" ]]; then
  pass "install.sh --pam-only defaults to saved desktop/keyring, keeps custom kwallet, and preserves install-choices for other desktops"
else
  fail "install.sh --pam-only saved desktop/keyring:$po_saved_report"
fi
# --pam-only (the command --update suggests) puts lightXDM's lines back into a login file a .pacnew
# merge replaced outside --update; it records the merged version too, so removing the lines by hand
# afterwards is not taken for another merge and the next --update leaves them out.
pr_dir="$TMP_DIR/pam_only_merge_restore"
pr_home="$pr_dir/home"
mkdir -p "$pr_home/.local/state/lightxdm"
printf '%s\n' '#%PAM-1.0' 'auth       include      system-local-login' 'session    include      system-local-login' >"$pr_dir/stock"
printf '%s\n' '#%PAM-1.0' '# a line an older util-linux shipped' 'auth       include      system-local-login' \
  'session    include      system-local-login' >"$pr_dir/login.lightxdm.bak"
cp -- "$pr_dir/stock" "$pr_dir/login"
printf 'gnome\n' >"$pr_dir/pam-keyring"
printf 'de=gnome\nno_packages=1\n' >"$pr_home/.local/state/lightxdm/install-choices"
pr_run() {
  # shellcheck disable=SC2016  # expand inside the child shell
  env -u SHELLOPTS -u SUDO_USER HOME="$pr_home" USER=tester PATH="$sudo_pw_dir:$STUB_BIN:$PATH" STUB_LOG="$pr_dir/stub.log" \
    LOGIN_FILE="$pr_dir/login" PAM_KEYRING_STATE="$pr_dir/pam-keyring" PAM_LOGIN_BASE_STATE="$pr_dir/pam-login-base" \
    GNOME_SESSION_TYPE_DEST="$pr_dir/gnome-session-type.conf" DM_STATE_FILE="$pr_dir/dm-state" \
    DISPLAY_MANAGER_LINK="$pr_dir/display-manager.service" AUTOLOGIN_DROPIN_DIR="$pr_dir/getty.d" \
    STUB_PACMAN_OWNER=util-linux STUB_PACMAN_STOCK="$pr_dir/stock" \
    bash -c 'source "$1/install.sh"; shift; check_root() { :; }; main "$@"' _ "$REPO_ROOT" "$@" 2>&1
}
pr_report=""
pr_sum="$(sha256sum <"$pr_dir/stock")"
# With the keyring the keyring step puts the lines in first; with --no-keyring only the GNOME block goes in.
for pr_case in keyring no-keyring; do
  pr_args=(--pam-only --de gnome)
  [[ "$pr_case" == keyring ]] || pr_args+=(--no-keyring)
  cp -- "$pr_dir/stock" "$pr_dir/login"
  rm -f -- "$pr_dir/pam-login-base" "$pr_dir/gnome-session-type.conf"
  : >"$pr_dir/stub.log"
  pr_out="$(pr_run --dry-run "${pr_args[@]}")" || pr_report+=" [$pr_case dry-run failed: $pr_out]"
  if [[ -e "$pr_dir/pam-login-base" ]] || grep -Eq '^(sudo |pacman )' "$pr_dir/stub.log" 2>/dev/null ||
    ! cmp -s "$pr_dir/login" "$pr_dir/stock"; then
    pr_report+=" [$pr_case dry-run: $pr_out]"
  fi
  pr_out="$(pr_run "${pr_args[@]}")" || pr_report+=" [$pr_case --pam-only failed: $pr_out]"
  if ! grep -Fxq -- "$gnome_marker" "$pr_dir/login" ||
    { [[ "$pr_case" == keyring ]] && ! grep -Fxq -- "$PAM_GNOME_KEYRING_AUTH" "$pr_dir/login"; } ||
    [[ "$(cat "$pr_dir/pam-login-base" 2>/dev/null)" != "${pr_sum%% *}" ]]; then
    pr_report+=" [$pr_case --pam-only restore: base=$(cat "$pr_dir/pam-login-base" 2>&1), login=$(cat "$pr_dir/login"), output=$pr_out]"
  fi
  # Removing lightXDM's lines by hand brings back the merged version, which pacman calls unmodified.
  cp -- "$pr_dir/stock" "$pr_dir/login"
  pr_out="$(pr_run --update)" || pr_report+=" [$pr_case --update failed: $pr_out]"
  if ! cmp -s "$pr_dir/login" "$pr_dir/stock" ||
    [[ "$pr_out" != *"Updating with the saved choices: --de gnome --no-packages --no-keyring"* ||
      "$pr_out" != *"which has your own edits, so --update leaves it alone"* ]]; then
    pr_report+=" [$pr_case --update after the hand removal: login=$(cat "$pr_dir/login"), output=$pr_out]"
  fi
done
if [[ -z "$pr_report" ]]; then
  pass "install.sh --pam-only records the merged version it restores lightXDM's lines into, so a later hand removal survives --update"
else
  fail "install.sh --pam-only after a .pacnew merge:$pr_report"
fi
# An update leaves a GNOME block the user edited (a line commented out) as it is and goes on; an
# explicit install still refuses to touch it.
ged_dir="$TMP_DIR/update_gnome_edited"
mkdir -p "$ged_dir"
write_stock_login "$ged_dir/login"
ged_env=(LOGIN_FILE="$ged_dir/login" GNOME_SESSION_TYPE_DEST="$ged_dir/gnome-session-type.conf")
ged_report=""
# shellcheck disable=SC2016  # expand inside the child shell
env "${ged_env[@]}" bash -c 'source "$1/install.sh" && configure_gnome_session_type gnome tester' _ "$REPO_ROOT" >/dev/null 2>&1 ||
  ged_report+=" [setup failed]"
sed -i '/pam_succeed_if\.so quiet tty/s/^/#/' "$ged_dir/login"
cp -- "$ged_dir/login" "$ged_dir/login.edited"
set +e
# shellcheck disable=SC2016  # expand inside the child shell
ged_preview="$(env "${ged_env[@]}" bash -c 'source "$1/install.sh" && UPDATE_RUN=1 && configure_gnome_session_type gnome tester 1 0' _ "$REPO_ROOT" 2>&1)"
ged_preview_status=$?
# shellcheck disable=SC2016  # expand inside the child shell
ged_log="$(env "${ged_env[@]}" bash -c 'source "$1/install.sh" && UPDATE_RUN=1 && configure_gnome_session_type gnome tester' _ "$REPO_ROOT" 2>&1)"
ged_status=$?
# shellcheck disable=SC2016  # expand inside the child shell
ged_refuse="$(env "${ged_env[@]}" bash -c 'source "$1/install.sh" && configure_gnome_session_type gnome tester' _ "$REPO_ROOT" 2>&1)"
ged_refuse_status=$?
set -e
[[ $ged_preview_status -eq 0 && "$ged_preview" == *"left alone: lightXDM's block has your own edits (--update)"* ]] ||
  ged_report+=" [preview: status=$ged_preview_status, $ged_preview]"
[[ $ged_status -eq 0 && "$ged_log" == *"GNOME session-type block in $ged_dir/login has your own edits, so --update leaves it alone"* ]] ||
  ged_report+=" [update: status=$ged_status, $ged_log]"
[[ $ged_refuse_status -ne 0 && "$ged_refuse" == *"Edited lightXDM GNOME block"* ]] || ged_report+=" [install: status=$ged_refuse_status, $ged_refuse]"
cmp -s "$ged_dir/login" "$ged_dir/login.edited" || ged_report+=" [edited block changed: $(cat "$ged_dir/login")]"
if [[ -z "$ged_report" ]]; then
  pass "install.sh --update leaves a GNOME block the user edited as it is; an explicit install still refuses"
else
  fail "install.sh --update edited GNOME block:$ged_report"
fi
# --update refreshes an older form of the backend's own keyring line but keeps the other backend's
# lines, which only the user can have added (an explicit install removes them on a desktop switch).
ob_dir="$TMP_DIR/update_other_backend"
mkdir -p "$ob_dir"
write_stock_login "$ob_dir/login.lightxdm.bak"
cp "$ob_dir/login.lightxdm.bak" "$ob_dir/login"
printf '%s\n' "$PAM_KWALLET_AUTH" "$PAM_KWALLET_SESSION" \
  'auth       optional   pam_gnome_keyring.so auto_start' "$PAM_GNOME_KEYRING_SESSION" >>"$ob_dir/login"
ob_report=""
for ob_mode in update install; do
  cp -- "$ob_dir/login" "$ob_dir/login.$ob_mode"
  cp -- "$ob_dir/login.lightxdm.bak" "$ob_dir/login.$ob_mode.lightxdm.bak"
  # shellcheck disable=SC2016  # expand inside the child shell
  ob_log="$(env LOGIN_FILE="$ob_dir/login.$ob_mode" PAM_KEYRING_STATE="$ob_dir/pam-keyring.$ob_mode" \
    bash -c 'source "$1/install.sh" && { [[ "$2" != update ]] || UPDATE_RUN=1; } && configure_pam xfce' _ "$REPO_ROOT" "$ob_mode" 2>&1)" ||
    ob_report+=" [$ob_mode failed: $ob_log]"
  grep -Fxq -- "$PAM_GNOME_KEYRING_AUTH" "$ob_dir/login.$ob_mode" &&
    ! grep -Fxq -- 'auth       optional   pam_gnome_keyring.so auto_start' "$ob_dir/login.$ob_mode" ||
    ob_report+=" [$ob_mode did not refresh the older gnome auth line: $(cat "$ob_dir/login.$ob_mode")]"
done
grep -Fxq -- "$PAM_KWALLET_AUTH" "$ob_dir/login.update" && grep -Fxq -- "$PAM_KWALLET_SESSION" "$ob_dir/login.update" ||
  ob_report+=" [--update removed the other backend's lines: $(cat "$ob_dir/login.update")]"
! grep -q 'pam_kwallet5' "$ob_dir/login.install" || ob_report+=" [an explicit install kept the other backend's lines]"
if [[ -z "$ob_report" ]]; then
  pass "--update keeps the other keyring backend's lines and refreshes only the backend's older line; an install removes them"
else
  fail "--update other keyring backend:$ob_report"
fi
if [[ $record_ok -eq 1 ]]; then
  pass "install.sh --update restores recorded keyring lines only into a login file a .pacnew merge replaced"
else
  fail "install.sh --update keyring record:$record_report"
fi
unset -f update_run
if [[ $can_unshare -eq 0 ]]; then
  skip "uninstall.sh removes the saved install choices (unshare -r unavailable)"
else
  choices_home="$TMP_DIR/choices_home"
  mkdir -p "$choices_home/.local/state/lightxdm"
  printf 'de=i3\nno_packages=0\n' >"$choices_home/.local/state/lightxdm/install-choices"
  printf '%s  .xinitrc\n' 0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef \
    >"$choices_home/.local/state/lightxdm/installed-dotfiles"
  printf '%s\n' '# a user edit' >"$choices_home/.xinitrc"
  printf '%s\n' '# the template --update left beside it' >"$choices_home/.xinitrc.lightxdm-new"
  set +e
  output="$(env TARGET_HOME="$choices_home" LOGIN_FILE="$TMP_DIR/choices_login" DM_STATE_FILE="$TMP_DIR/choices_dm" \
    GNOME_SESSION_TYPE_DEST="$TMP_DIR/choices_gnome-session-type.conf" OVERRIDE_DIR="$TMP_DIR/choices_getty.d" \
    POLKIT_RULE="$TMP_DIR/choices_49-nopasswd.rules" unshare -r bash "$REPO_ROOT/uninstall.sh" 2>&1)"
  status=$?
  set -e
  if [[ $status -eq 0 && ! -e "$choices_home/.local/state/lightxdm" && ! -e "$choices_home/.xinitrc.lightxdm-new" &&
    "$(cat "$choices_home/.xinitrc" 2>/dev/null)" == '# a user edit' ]]; then
    pass "uninstall.sh removes the saved install choices, the dotfile record, *.lightxdm-new and the emptied state directory"
  else
    fail "uninstall.sh saved install choices (status=$status, output=$output)"
  fi
  # Both uninstall modes drop the keyring record together with the keyring lines; the merged-version
  # record goes only with a full uninstall, since --keyring-only keeps GNOME's block.
  record_uninstall_report=""
  for record_mode in full --keyring-only; do
    record_file="$TMP_DIR/record_uninstall/pam-keyring"
    base_file="$TMP_DIR/record_uninstall/pam-login-base"
    mkdir -p "${record_file%/*}" "$TMP_DIR/record_uninstall/home"
    printf 'gnome\n' >"$record_file"
    printf '%s\n' 0123abcd >"$base_file"
    record_args=()
    [[ "$record_mode" == full ]] || record_args=("$record_mode")
    set +e
    output="$(env TARGET_HOME="$TMP_DIR/record_uninstall/home" LOGIN_FILE="$TMP_DIR/record_uninstall/login" \
      DM_STATE_FILE="$TMP_DIR/record_uninstall/dm" PAM_KEYRING_STATE="$record_file" PAM_LOGIN_BASE_STATE="$base_file" \
      GNOME_SESSION_TYPE_DEST="$TMP_DIR/record_uninstall/gnome-session-type.conf" \
      OVERRIDE_DIR="$TMP_DIR/record_uninstall/getty.d" POLKIT_RULE="$TMP_DIR/record_uninstall/49-nopasswd.rules" \
      unshare -r bash "$REPO_ROOT/uninstall.sh" "${record_args[@]}" 2>&1)"
    status=$?
    set -e
    if [[ $status -ne 0 || -e "$record_file" ]] ||
      { [[ "$record_mode" == full ]] && [[ -e "$base_file" ]]; } ||
      { [[ "$record_mode" != full ]] && [[ ! -e "$base_file" ]]; }; then
      record_uninstall_report+=" [$record_mode: status=$status, base=$([[ -e "$base_file" ]] && echo kept || echo removed), output=$output]"
    fi
    rm -f -- "$base_file"
  done
  if [[ -z "$record_uninstall_report" ]]; then
    pass "uninstall.sh removes the keyring and merged-version records; --keyring-only removes only the keyring record"
  else
    fail "uninstall.sh keyring record:$record_uninstall_report"
  fi
fi
# configure_pam records the backend it set up, and its preview names the record.
record_dir="$TMP_DIR/record_configure"
mkdir -p "$record_dir"
printf '%s\n' '#%PAM-1.0' 'auth       include      system-local-login' 'account    include      system-local-login' \
  'session    include      system-local-login' 'password   include      system-local-login' >"$record_dir/login"
# shellcheck disable=SC2016  # expand inside the child shell
record_out="$(env LOGIN_FILE="$record_dir/login" PAM_KEYRING_STATE="$record_dir/lightxdm/pam-keyring" bash -c '
  source "$1/install.sh" && configure_pam xfce 1 && configure_pam xfce >/dev/null 2>&1 &&
    echo "after xfce: $(cat "$PAM_KEYRING_STATE")" && configure_pam plasma >/dev/null 2>&1 &&
    echo "after plasma: $(cat "$PAM_KEYRING_STATE")"' bash "$REPO_ROOT" 2>&1)"
if [[ "$record_out" == *"  record: $record_dir/lightxdm/pam-keyring (gnome)"* &&
  "$record_out" == *"after xfce: gnome"* && "$record_out" == *"after plasma: kwallet"* ]]; then
  pass "configure_pam records the keyring backend it set up (gnome, then kwallet) and the preview names the record"
else
  fail "configure_pam keyring record (output=$record_out)"
fi
# Strict root umask, pre-planted symlinks, and unreadable state files keep /etc/lightxdm searchable and
# PAM records mode 0644 regular files without crashing unprivileged --update.
strict_dir="$TMP_DIR/strict_umask_state"
mkdir -p "$strict_dir/home/.local/state/lightxdm"
printf 'de=gnome\nno_packages=1\n' >"$strict_dir/home/.local/state/lightxdm/install-choices"
printf '%s\n' '#%PAM-1.0' 'auth       include      system-local-login' 'session    include      system-local-login' >"$strict_dir/login"
strict_report=""
# shellcheck disable=SC2016  # expand inside the child shell
strict_out="$(env HOME="$strict_dir/home" LOGIN_FILE="$strict_dir/login" \
  PAM_KEYRING_STATE="$strict_dir/etc-a/pam-keyring" \
  PAM_LOGIN_BASE_STATE="$strict_dir/etc-a/pam-login-base" \
  GNOME_SESSION_TYPE_DEST="$strict_dir/etc-a/gnome-session-type.conf" \
  DM_STATE_FILE="$strict_dir/etc-dm/disabled-display-managers" \
  DISPLAY_MANAGER_LINK="$strict_dir/display-manager.service" \
  bash -c 'umask 077 && source "$1/install.sh" && UPDATE_RESTORE_PAM=1 && UPDATE_LOGIN_SUM=deadbeef &&
    disable_display_managers && configure_pam gnome && configure_gnome_session_type gnome tester' _ "$REPO_ROOT" 2>&1)" ||
  strict_report+=" [umask 077 run failed: $strict_out]"
for strict_sub in "$strict_dir/etc-a" "$strict_dir/etc-dm"; do
  [[ "$(stat -c %a "$strict_sub" 2>/dev/null)" == 755 ]] ||
    strict_report+=" [dir $strict_sub mode=$(stat -c %a "$strict_sub" 2>&1)]"
done
for strict_file in "$strict_dir/etc-a/pam-keyring" "$strict_dir/etc-a/pam-login-base" "$strict_dir/etc-a/gnome-session-type.conf"; do
  [[ -f "$strict_file" && ! -L "$strict_file" && "$(stat -c %a "$strict_file" 2>/dev/null)" == 644 ]] ||
    strict_report+=" [file $strict_file mode=$(stat -c '%a %F' "$strict_file" 2>&1)]"
done
printf 'victim\n' >"$strict_dir/victim"
ln -sf -- "$strict_dir/victim" "$strict_dir/etc-a/pam-keyring"
ln -sf -- "$strict_dir/victim" "$strict_dir/etc-a/pam-login-base"
ln -sf -- "$strict_dir/victim" "$strict_dir/etc-a/gnome-session-type.conf"
chmod 600 "$strict_dir/etc-a"
# shellcheck disable=SC2016
strict_link_out="$(env HOME="$strict_dir/home" LOGIN_FILE="$strict_dir/login" \
  PAM_KEYRING_STATE="$strict_dir/etc-a/pam-keyring" \
  PAM_LOGIN_BASE_STATE="$strict_dir/etc-a/pam-login-base" \
  GNOME_SESSION_TYPE_DEST="$strict_dir/etc-a/gnome-session-type.conf" \
  bash -c 'umask 077 && source "$1/install.sh" && UPDATE_RESTORE_PAM=1 && UPDATE_LOGIN_SUM=cafebabe &&
    configure_pam plasma && record_login_base && configure_gnome_session_type gnome tester' _ "$REPO_ROOT" 2>&1)" ||
  strict_report+=" [symlink/0600 dir repair failed: $strict_link_out]"
chmod 755 "$strict_dir/etc-a" 2>/dev/null || true
[[ "$(cat "$strict_dir/victim")" == "victim" ]] || strict_report+=" [symlink target modified: $(cat "$strict_dir/victim")]"
for strict_file in "$strict_dir/etc-a/pam-keyring" "$strict_dir/etc-a/pam-login-base" "$strict_dir/etc-a/gnome-session-type.conf"; do
  [[ -f "$strict_file" && ! -L "$strict_file" && "$(stat -c %a "$strict_file" 2>/dev/null)" == 644 ]] ||
    strict_report+=" [repaired $strict_file mode=$(stat -c '%a %F' "$strict_file" 2>&1)]"
done
chmod 000 "$strict_dir/etc-a/pam-keyring"
if [[ ! -r "$strict_dir/etc-a/pam-keyring" ]]; then
  set +e
  strict_unreadable="$(env -u SHELLOPTS -u SUDO_USER HOME="$strict_dir/home" LOGIN_FILE="$strict_dir/login" \
    PAM_KEYRING_STATE="$strict_dir/etc-a/pam-keyring" \
    PAM_LOGIN_BASE_STATE="$strict_dir/etc-a/pam-login-base" \
    GNOME_SESSION_TYPE_DEST="$strict_dir/etc-a/gnome-session-type.conf" \
    bash "$REPO_ROOT/install.sh" --update --dry-run 2>&1)"
  status=$?
  set -e
  [[ $status -eq 0 && "$strict_unreadable" == *"Updating with the saved choices:"* ]] ||
    strict_report+=" [unreadable pam-keyring crashed --update: status=$status, out=$strict_unreadable]"
fi
chmod 644 "$strict_dir/etc-a/pam-keyring"
if [[ -z "$strict_report" ]]; then
  pass "install.sh keeps PAM state files mode 0644 regular files under umask 077, replaces symlinks, and tolerates unreadable pam-keyring"
else
  fail "strict umask PAM state:$strict_report"
fi
# Dotfiles equal to older lightXDM templates (pinned in a temporary copy's list, no git) count as lightXDM's own
if [[ ! -f "$REPO_ROOT/dotfiles/template-history.sha256" ]]; then
  fail "dotfiles/template-history.sha256 is missing"
else
  past_dir="$TMP_DIR/past_templates"
  past_repo="$past_dir/repo"
  rm -rf "$past_dir"
  mkdir -p "$past_repo"
  cp -- "$REPO_ROOT/install.sh" "$REPO_ROOT/uninstall.sh" "$REPO_ROOT/enable-autologin.sh" "$past_repo/"
  cp -R -- "$REPO_ROOT/dotfiles" "$REPO_ROOT/polkit" "$REPO_ROOT/lib" "$past_repo/"
  # An older ~/.bash_profile template and the removed separate kwallet helper exist only in the list
  { cat "$past_repo/dotfiles/.bash_profile"; echo "# older lightXDM template line"; } >"$past_dir/old_bash_profile"
  { echo "#!/bin/bash"; echo "# old kwallet header"; tail -n +3 "$past_repo/dotfiles/.gpg-agent-gnome"; } >"$past_dir/old_gpg_agent_kwallet"
  for past_entry in "old_bash_profile dotfiles/.bash_profile" "old_gpg_agent_kwallet dotfiles/.gpg-agent-*"; do
    read -r past_file past_spec <<<"$past_entry"
    past_hash="$(sha256sum <"$past_dir/$past_file")"
    printf '%s  %s\n' "${past_hash%% *}" "$past_spec" >>"$past_repo/dotfiles/template-history.sha256"
  done

  # Only the package fixture pins old_bash_profile, and only for .bash_profile.
  past_home="$past_dir/"$'home "ü"\\\tuser'
  mkdir -p "$past_home/getty.d" "$past_dir/unsafe"
  chmod 700 "$past_dir"
  chmod g+w "$past_dir/unsafe"
  ln -s -- "$past_home" "$past_dir/home"
  ln -s -- "$past_home" "$past_dir/unsafe/home"
  cp -- "$past_dir/old_bash_profile" "$past_home/.bash_profile"
  cp -- "$past_dir/old_bash_profile" "$past_home/.xinitrc"
  touch "$past_home/getty.d/one.conf" "$past_home/getty.d/two.conf"
  if (cd "$past_dir" && env HOME="$past_dir/home" TARGET_HOME="$past_dir/home" LIGHTXDM_TRUSTED_ROOT="$past_dir" \
    LIGHTXDM_DIR="$past_repo" OVERRIDE_DIR="$past_home/getty.d" AUTOLOGIN_DROPIN_DIR="$past_home/getty.d" \
    MACHINE_OWNER_FILE="$past_dir/state/owner-uid" LOGIN_FILE="$past_dir/login" python3 - "$REPO_ROOT" "$past_home" <<'PY'
import json, os, subprocess, sys
from pathlib import Path

repo, home = map(Path, sys.argv[1:])
unsafe = str(Path.cwd() / "unsafe/home")

def report(entry, *args):
    return json.loads(subprocess.check_output([*entry, *args, "--json"]))

checkout = [["bash", repo / script] for script in ("install.sh", "uninstall.sh", "enable-autologin.sh")]
package = [[repo / "bin" / launcher] for launcher in ("lightxdm-install", "lightxdm-uninstall", "lightxdm-autologin")]
for (install, uninstall, autologin), state, action in (
    (checkout, "modified", "keep"),
    (package, "matches-past-template", "remove"),
):
    status = report(install, "--status")
    states = {item["path"]: item["state"] for item in status["dotfiles"]}
    assert states[str(home / ".bash_profile")] == state and states[str(home / ".xinitrc")] == "modified", states
    assert report(install, "--list-sessions")["warnings"] == []
    plan = report(uninstall, "--dry-run")
    actions = {item["path"]: item["action"] for item in plan["dotfiles"]}
    assert actions[str(home / ".bash_profile")] == action and actions[str(home / ".xinitrc")] == "keep", actions
    assert plan["target_home"] == str(home) and isinstance(plan["actions"], list), plan
    auto = report(autologin, "--status")
    assert auto["dropin_files"] == [str(home / "getty.d" / name) for name in ("one.conf", "two.conf")], auto
    assert auto["user"] is None and auto["warnings"] == [], auto

    for entry, args in ((install, ["--de", "i3", "--dry-run"]), (uninstall, ["--dry-run"])):
        refused = subprocess.run([*entry, *args], env=dict(os.environ, HOME=unsafe, TARGET_HOME=unsafe),
                                 capture_output=True, text=True)
        assert refused.returncode == 1 and f"{Path(unsafe).parent} is writable by group or others" in refused.stderr, refused
PY
  ); then
    pass "checkout scripts and package launchers verify home links, use their own template history and emit JSON arrays"
  else
    fail "home trust, template history or JSON output through checkout scripts and package launchers"
  fi

  # Case A: install neither backs up nor saves as edited an unedited older template
  past_install_ok=1
  for past_marker in "" .lightxdm.absent; do
    past_home="$past_dir/install_home${past_marker}"
    mkdir -p "$past_home"
    cp -- "$past_dir/old_bash_profile" "$past_home/.bash_profile"
    [[ -z "$past_marker" ]] || : >"$past_home/.bash_profile$past_marker"
    (
      export HOME="$past_home"
      # shellcheck disable=SC2034  # copy_dotfiles uses SCRIPT_DIR from the sourced installer
      SCRIPT_DIR="$past_repo"
      copy_dotfiles "plasma" 2>/dev/null
    )
    if [[ -e "$past_home/.bash_profile.lightxdm.bak" ]] || compgen -G "$past_home/.bash_profile.lightxdm-edited*" >/dev/null ||
      ! cmp -s "$past_home/.bash_profile" "$past_repo/dotfiles/.bash_profile"; then
      past_install_ok=0
    fi
  done
  if [[ $past_install_ok -eq 1 ]]; then
    pass "copy_dotfiles replaces an unedited older lightXDM ~/.bash_profile without a backup or an edited copy"
  else
    fail "copy_dotfiles older lightXDM template ($(ls -A "$past_dir"/install_home*))"
  fi

  if [[ $can_unshare -eq 0 ]]; then
    skip "uninstall.sh removes dotfiles and backups from older lightXDM templates (unshare -r unavailable)"
  else
    past_uninstall() {
      env TARGET_HOME="$1" LOGIN_FILE="$past_dir/login" DM_STATE_FILE="$past_dir/dm-state" \
        GNOME_SESSION_TYPE_DEST="$past_dir/gnome-session-type.conf" OVERRIDE_DIR="$past_dir/getty.d" \
        POLKIT_RULE="$past_dir/49-nopasswd.rules" \
        unshare -r bash "$past_repo/uninstall.sh" 2>&1
    }

    # Case B: a marker-less older template is removed
    past_home="$past_dir/home_b"
    mkdir -p "$past_home"
    cp -- "$past_dir/old_bash_profile" "$past_home/.bash_profile"
    set +e
    output="$(past_uninstall "$past_home")"
    status=$?
    set -e
    if [[ $status -eq 0 && ! -e "$past_home/.bash_profile" && "$output" == *"Removing $past_home/.bash_profile..."* ]] &&
      ! compgen -G "$past_home/.bash_profile.*" >/dev/null; then
      pass "uninstall.sh removes a marker-less ~/.bash_profile from an older lightXDM template"
    else
      fail "uninstall.sh older template removal (status=$status, output=$output)"
    fi

    # Case C: a backup equal to an older template is not restored
    past_home="$past_dir/home_c"
    mkdir -p "$past_home"
    cp -- "$past_repo/dotfiles/.bash_profile" "$past_home/.bash_profile"
    cp -- "$past_dir/old_bash_profile" "$past_home/.bash_profile.lightxdm.bak"
    set +e
    output="$(past_uninstall "$past_home")"
    status=$?
    set -e
    if [[ $status -eq 0 && ! -e "$past_home/.bash_profile" && ! -e "$past_home/.bash_profile.lightxdm.bak" &&
      "$output" != *"Restoring"* && "$output" == *"Removing $past_home/.bash_profile..."* ]] &&
      ! compgen -G "$past_home/.bash_profile.*" >/dev/null; then
      pass "uninstall.sh removes a ~/.bash_profile.lightxdm.bak from an older lightXDM template instead of restoring it"
    else
      fail "uninstall.sh older template backup (status=$status, output=$output)"
    fi

    # Case D: an edited older template is still kept
    past_home="$past_dir/home_d"
    mkdir -p "$past_home"
    cp -- "$past_dir/old_bash_profile" "$past_home/.bash_profile"
    echo "# user customization" >>"$past_home/.bash_profile"
    cp -- "$past_home/.bash_profile" "$past_dir/edited_bash_profile"
    set +e
    output="$(past_uninstall "$past_home")"
    status=$?
    set -e
    if [[ $status -eq 0 && "$output" == *"Keeping $past_home/.bash_profile (not an unmodified lightXDM template)."* ]] &&
      cmp -s "$past_home/.bash_profile" "$past_dir/edited_bash_profile"; then
      pass "uninstall.sh keeps an edited ~/.bash_profile from an older lightXDM template"
    else
      fail "uninstall.sh edited older template (status=$status, output=$output)"
    fi

    # Case E: an installed copy of the removed separate kwallet helper is still recognized
    past_home="$past_dir/home_e"
    mkdir -p "$past_home"
    cp -- "$past_dir/old_gpg_agent_kwallet" "$past_home/.gpg-agent-kwallet"
    set +e
    output="$(past_uninstall "$past_home")"
    status=$?
    set -e
    if [[ $status -eq 0 && ! -e "$past_home/.gpg-agent-kwallet" && "$output" == *"Removing $past_home/.gpg-agent-kwallet..."* ]]; then
      pass "uninstall.sh removes a marker-less ~/.gpg-agent-kwallet from the removed separate kwallet helper"
    else
      fail "uninstall.sh removed kwallet helper (status=$status, output=$output)"
    fi
    unset -f past_uninstall
  fi
  rm -rf "$past_dir"
fi

# Recorded installed-dotfiles hashes: editing or deleting ~/.config/lightxdm templates does not
# archive lightXDM's unedited dotfiles, while pre-existing ~/.wayland-session is still backed up.
rec_dir="$TMP_DIR/recorded_dotfiles_case"
mkdir -p "$rec_dir"

# Write as the desktop user, then preview and run home cleanup from a different directory and login environment.
for state_case in relative remembered supplied; do
  if (
    state_fixture="$rec_dir/state_$state_case"
    export HOME="$state_fixture/home" TARGET_HOME="$state_fixture/home" MACHINE_OWNER_FILE="$state_fixture/no-owner"
    export ZDOTDIR="$HOME/custom zsh" XDG_STATE_HOME="$state_fixture/custom state"
    state="$XDG_STATE_HOME/lightxdm"
    if [[ "$state_case" == relative ]]; then
      XDG_STATE_HOME=relative
      state="$HOME/.local/state/lightxdm"
    fi
    mkdir -p "$ZDOTDIR" "$state_fixture/write" "$state_fixture/read" "$state_fixture/caller"
    cd "$state_fixture/write" || exit 1
    printf '# installed custom launcher\n' >"$HOME/.xinitrc"
    : >"$HOME/.xinitrc.lightxdm.absent"
    printf '# keep my profile\n' >"$ZDOTDIR/.zprofile"
    save_install_choices i3 1 && record_dotfile "$HOME/.xinitrc" && apply_shell_hook zsh >/dev/null || exit 1
    [[ ! -e relative && -f "$state/installed-dotfiles" && -f "$state/installed-shell-hooks" ]] || exit 1
    printf '1\n' >"$state/startx-attempts"
    cd "$state_fixture/read" || exit 1
    read_install_choices && [[ "$SAVED_CHOICES_DE" == i3 ]] || exit 1
    case "$state_case" in
      remembered)
        mkdir "$state/unrelated"
        printf 'keep\n' >"$state/unrelated/file"
        unset XDG_STATE_HOME
        ;;
      supplied) rm -f -- "$HOME/.lightxdm-state-home" ;; # Installations predating the locator.
    esac
    unset ZDOTDIR
    HOME="$state_fixture/caller" bash "$REPO_ROOT/uninstall.sh" --dry-run --json >"$state_fixture/preview" || exit 1
    python3 - "$state_fixture/preview" "$state" <<'PY' || exit 1
import json, sys
with open(sys.argv[1]) as stream:
    plan = json.load(stream)
state = plan["state_files"]
assert state["dir"] == sys.argv[2], state
removed = {f["path"] for f in state["files"] if f["status"] == "remove"}
for name in ("installed-dotfiles", "install-choices", "startx-attempts", "installed-shell-hooks"):
    assert f"{sys.argv[2]}/{name}" in removed, removed
PY
    [[ -f "$state/startx-attempts" && -f "$HOME/.xinitrc" ]] || exit 1
    # shellcheck disable=SC2016  # The child shell runs the same target-user cleanup as the live uninstall.
    HOME="$state_fixture/caller" bash -ec 'source "$1/uninstall.sh"; target_uid=$EUID; target_gid=$(id -g); uninstall_home' \
      _ "$REPO_ROOT" >/dev/null || exit 1
    [[ ! -e "$HOME/.xinitrc" && ! -e "$HOME/.xinitrc.lightxdm-edited" && ! -e "$HOME/.lightxdm-state-home" &&
      "$(<"$HOME/custom zsh/.zprofile")" == '# keep my profile' && ! -e relative ]] || exit 1
    if [[ "$state_case" == remembered ]]; then
      [[ "$(<"$state/unrelated/file")" == keep && ! -e "$state/installed-dotfiles" && ! -e "$state/install-choices" &&
        ! -e "$state/startx-attempts" && ! -e "$state/installed-shell-hooks" ]]
    else
      [[ ! -e "$state" ]]
    fi
  ); then
    pass "install and uninstall resolve $state_case user state across working directories"
  else
    fail "install and uninstall with $state_case user state"
  fi
done

rec_home1="$rec_dir/home_reinstall"
mkdir -p "$rec_home1/.config/lightxdm"
printf '#!/bin/sh\nexec dwm # v1\n' >"$rec_home1/.config/lightxdm/.xinitrc-dwm"
(
  export HOME="$rec_home1"
  export USER="testuser"
  unset XDG_STATE_HOME
  copy_dotfiles dwm >/dev/null
)
printf '#!/bin/sh\nexec dwm # v2\n' >"$rec_home1/.config/lightxdm/.xinitrc-dwm"
rec_v2_hash="$(sha256sum < "$rec_home1/.config/lightxdm/.xinitrc-dwm")"
(
  export HOME="$rec_home1"
  export USER="testuser"
  unset XDG_STATE_HOME
  copy_dotfiles dwm >/dev/null
)
rm -f "$rec_home1/.config/lightxdm/.xinitrc-dwm"
(
  export HOME="$rec_home1"
  export USER="testuser"
  unset XDG_STATE_HOME
  copy_dotfiles xfce >/dev/null
)
if [[ -f "$rec_home1/.xinitrc" && ! -e "$rec_home1/.xinitrc.lightxdm-edited" ]] &&
  ! compgen -G "$rec_home1/.xinitrc.lightxdm-edited*" >/dev/null &&
  [[ "$rec_v2_hash" != "$(sha256sum < "$REPO_ROOT/dotfiles/.xinitrc-xfce")" ]] &&
  cmp -s "$rec_home1/.xinitrc" "$REPO_ROOT/dotfiles/.xinitrc-xfce"; then
  pass "copy_dotfiles replaces unedited custom-template ~/.xinitrc after template edit or deletion without .lightxdm-edited"
else
  fail "copy_dotfiles recorded custom-template reinstall ($(ls -A "$rec_home1"))"
fi

rec_home2="$rec_dir/home_wl_backup"
mkdir -p "$rec_home2/.config/lightxdm"
printf '#!/bin/sh\nexec sway\n' >"$rec_home2/.wayland-session"
chmod +x "$rec_home2/.wayland-session"
rec_wl_hash="$(sha256sum < "$rec_home2/.wayland-session")"
cp "$rec_home2/.wayland-session" "$rec_home2/.config/lightxdm/.wayland-session-sway"
(
  export HOME="$rec_home2"
  export USER="testuser"
  unset XDG_STATE_HOME
  copy_dotfiles xfce >/dev/null
)
if [[ ! -e "$rec_home2/.wayland-session" && -f "$rec_home2/.wayland-session.lightxdm.bak" ]] &&
  [[ "$(sha256sum < "$rec_home2/.wayland-session.lightxdm.bak")" == "$rec_wl_hash" ]] &&
  ! compgen -G "$rec_home2/.wayland-session.lightxdm-edited*" >/dev/null; then
  pass "copy_dotfiles X11 install backs up pre-existing ~/.wayland-session even when copied into ~/.config/lightxdm"
else
  fail "copy_dotfiles X11 pre-existing ~/.wayland-session backup ($(ls -A "$rec_home2"))"
fi

rec_home3="$rec_dir/home_wl_switch"
mkdir -p "$rec_home3/.config/lightxdm"
printf '#!/bin/sh\nexec sway # v1\n' >"$rec_home3/.config/lightxdm/.wayland-session-sway"
(
  export HOME="$rec_home3"
  export USER="testuser"
  unset XDG_STATE_HOME
  copy_dotfiles sway >/dev/null
)
rm -f "$rec_home3/.config/lightxdm/.wayland-session-sway"
(
  export HOME="$rec_home3"
  export USER="testuser"
  unset XDG_STATE_HOME
  copy_dotfiles xfce >/dev/null
)
if [[ ! -e "$rec_home3/.wayland-session" && -f "$rec_home3/.wayland-session.lightxdm.absent" ]] &&
  ! compgen -G "$rec_home3/.wayland-session.lightxdm-edited*" >/dev/null; then
  pass "copy_dotfiles X11 switch removes lightXDM-installed ~/.wayland-session after user template deletion without .lightxdm-edited"
else
  fail "copy_dotfiles Wayland-to-X11 switch after template deletion ($(ls -A "$rec_home3"))"
fi

rec_sym_home="$rec_dir/home_symlink"
mkdir -p "$rec_sym_home/.local/state/lightxdm"
printf 'untouched\n' >"$rec_dir/symlink_target"
ln -s "$rec_dir/symlink_target" "$rec_sym_home/.local/state/lightxdm/installed-dotfiles"
printf '#!/bin/sh\nexec startxfce4\n' >"$rec_sym_home/.xinitrc"
(
  export HOME="$rec_sym_home"
  unset XDG_STATE_HOME
  record_dotfile "$rec_sym_home/.xinitrc"
)
if [[ ! -L "$rec_sym_home/.local/state/lightxdm/installed-dotfiles" &&
  "$(cat "$rec_dir/symlink_target")" == "untouched" ]]; then
  pass "record_dotfile replaces a symlink at installed-dotfiles without writing through it"
else
  fail "record_dotfile symlink guard (target=$(cat "$rec_dir/symlink_target"))"
fi

# A writable directory permits replacing even a mode-000 record. Also exercise a reader that fails mid-file.
for rec_error in unreadable partial; do
  if [[ "$rec_error" == unreadable && $EUID -eq 0 ]]; then
    skip "permission-denied reads of dotfile and shell hook records (running as root)"
    continue
  fi
  rec_home="$rec_dir/read_$rec_error"
  rec_dots="$rec_home/state/lightxdm/installed-dotfiles"
  rec_hooks="$rec_home/state/lightxdm/installed-shell-hooks"
  mkdir -p -- "$rec_home"
  status=0
  output="$(
    exec 2>&1
    export HOME="$rec_home" XDG_STATE_HOME="$rec_home/state" ZDOTDIR="$rec_home/zsh"
    for entry in first second; do
      printf 'saved\n' >"$HOME/.$entry"
      record_dotfile "$HOME/.$entry" || exit 1
      record_shell_hook "$entry/.zprofile" || exit 1
    done
    if [[ "$rec_error" == unreadable ]]; then
      chmod 000 -- "$rec_dots" "$rec_hooks" || exit 1
    else
      # shellcheck disable=SC2317,SC2329  # called by the record readers
      cat() {
        if [[ "${!#}" == "$rec_dots" || "${!#}" == "$rec_hooks" ]]; then
          head -n 1 -- "${!#}"
          return 1
        fi
        command cat "$@"
      }
    fi
    copy_dotfile 0 644 "$REPO_ROOT/dotfiles/.bash_profile" "$HOME/.bash_profile" || exit 1
    apply_shell_hook zsh || exit 1
    ! record_dotfile "$HOME/.bash_profile" 2>/dev/null && ! record_shell_hook first/.zprofile 2>/dev/null
  )" || status=$?
  rec_sum="$(printf 'saved\n' | sha256sum)"
  if chmod u+r -- "$rec_dots" "$rec_hooks" && [[ $status -eq 0 &&
    "$output" == *"WARNING: Could not record $rec_home/.bash_profile in $rec_dots"* &&
    "$output" == *"WARNING: Could not save custom shell hook path in $rec_hooks"* ]] &&
    cmp -s -- "$rec_dots" <(printf '%s  .first\n%s  .second\n' "${rec_sum%% *}" "${rec_sum%% *}") &&
    cmp -s -- "$rec_hooks" <(printf 'first/.zprofile\nsecond/.zprofile\n'); then
    pass "dotfile and shell hook recording preserves both prior entries and warns on read failure ($rec_error)"
  else
    fail "dotfile and shell hook recording on read failure ($rec_error, status=$status, output=$output)"
  fi
done

# A HOME with a trailing slash records the same keys as a plain HOME, so later lookups still match.
rec_slash_report=""
for rec_slash_case in "/h/ /h//.xinitrc .xinitrc" "/ //.xinitrc .xinitrc" "/h /h/.xinitrc .xinitrc" "/h/ /other/.xinitrc /other/.xinitrc"; do
  read -r rec_slash_h rec_slash_t rec_slash_want <<<"$rec_slash_case"
  rec_slash_got="$(HOME="$rec_slash_h" _home_relpath "$rec_slash_t")"
  [[ "$rec_slash_got" == "$rec_slash_want" ]] || rec_slash_report+=" [HOME=$rec_slash_h $rec_slash_t -> $rec_slash_got]"
done
mkdir -p "$rec_dir/home_slash_plain" "$rec_dir/home_slash"
for rec_slash_h in "$rec_dir/home_slash_plain" "$rec_dir/home_slash/"; do
  (
    export HOME="$rec_slash_h"
    export USER="testuser"
    unset XDG_STATE_HOME
    copy_dotfiles i3 >/dev/null 2>&1 || true
  )
done
rec_slash_file="$rec_dir/home_slash/.local/state/lightxdm/installed-dotfiles"
rec_slash_sum="$(sha256sum <"$REPO_ROOT/dotfiles/.bash_profile")"
grep -Fqx -- "${rec_slash_sum%% *}  .bash_profile" "$rec_slash_file" || rec_slash_report+=" [no '<sum>  .bash_profile' line]"
cmp -s "$rec_dir/home_slash_plain/.local/state/lightxdm/installed-dotfiles" "$rec_slash_file" ||
  rec_slash_report+=" [keys differ from a plain HOME: $(cat "$rec_slash_file" 2>&1 || true)]"
if [[ -z "$rec_slash_report" ]]; then
  pass "_home_relpath and record_dotfile give a trailing-slash HOME the same dotfile keys as a plain HOME"
else
  fail "trailing-slash HOME dotfile record keys:$rec_slash_report"
fi

if [[ $can_unshare -eq 0 ]]; then
  skip "uninstall.sh honors recorded installed-dotfiles hashes only when markers exist (unshare -r unavailable)"
else
  rec_u_home="$rec_dir/home_uninstall_marked"
  mkdir -p "$rec_u_home/.config/lightxdm"
  printf '#!/bin/sh\nexec dwm # v1\n' >"$rec_u_home/.config/lightxdm/.xinitrc-dwm"
  (
    export HOME="$rec_u_home"
    export USER="testuser"
    unset XDG_STATE_HOME
    copy_dotfiles dwm >/dev/null
  )
  printf '#!/bin/sh\nexec dwm # v2\n' >"$rec_u_home/.config/lightxdm/.xinitrc-dwm"
  set +e
  rec_u_out="$(
    env TARGET_HOME="$rec_u_home" LOGIN_FILE="$rec_dir/u_login" DM_STATE_FILE="$rec_dir/u_dm" \
      GNOME_SESSION_TYPE_DEST="$rec_dir/u_gnome" OVERRIDE_DIR="$rec_dir/getty.d" \
      POLKIT_RULE="$rec_dir/u_polkit" \
      unshare -r bash "$REPO_ROOT/uninstall.sh" 2>&1
  )"
  rec_u_status=$?
  set -e

  rec_nm_home="$rec_dir/home_uninstall_nomarker"
  mkdir -p "$rec_nm_home/.local/state/lightxdm"
  printf '#!/bin/sh\nexec dwm # user\n' >"$rec_nm_home/.xinitrc"
  rec_nm_hash="$(sha256sum < "$rec_nm_home/.xinitrc")"
  printf '%s  .xinitrc\n' "${rec_nm_hash%% *}" >"$rec_nm_home/.local/state/lightxdm/installed-dotfiles"
  set +e
  rec_nm_out="$(
    env TARGET_HOME="$rec_nm_home" LOGIN_FILE="$rec_dir/u_nm_login" DM_STATE_FILE="$rec_dir/u_nm_dm" \
      GNOME_SESSION_TYPE_DEST="$rec_dir/u_nm_gnome" OVERRIDE_DIR="$rec_dir/getty.d" \
      POLKIT_RULE="$rec_dir/u_nm_polkit" \
      unshare -r bash "$REPO_ROOT/uninstall.sh" 2>&1
  )"
  rec_nm_status=$?
  set -e

  if [[ $rec_u_status -eq 0 && ! -e "$rec_u_home/.xinitrc" && ! -e "$rec_u_home/.xinitrc.lightxdm.absent" ]] &&
    ! compgen -G "$rec_u_home/.xinitrc.lightxdm-edited*" >/dev/null &&
    [[ $rec_nm_status -eq 0 && -f "$rec_nm_home/.xinitrc" && "$rec_nm_out" == *"Keeping $rec_nm_home/.xinitrc"* ]]; then
    pass "uninstall.sh honors recorded installed-dotfiles hashes with markers and keeps markerless dotfiles"
  else
    fail "uninstall.sh recorded installed-dotfiles hashes (marked=$rec_u_status:$rec_u_out | nomarker=$rec_nm_status:$rec_nm_out)"
  fi
fi

# DM_STATE_FILE and install-choices resist symlinks, strict umask 077, and missing trailing newlines.
dm_safe_dir="$TMP_DIR/dm_choices_safety"
mkdir -p "$dm_safe_dir/bin" "$dm_safe_dir/target_dir"
cat >"$dm_safe_dir/bin/systemctl" <<'EOF'
#!/usr/bin/env bash
case "${1:-}" in
  list-unit-files)
    [[ "${STUB_NONE_ENABLED:-0}" == 1 ]] || printf '%s\n' "sddm.service enabled" "lightdm.service enabled"
    ;;
  is-enabled)
    if [[ "${STUB_NONE_ENABLED:-0}" != 1 && ( "${3:-${2:-}}" == sddm.service || "${3:-${2:-}}" == lightdm.service ) ]]; then
      echo enabled
      exit 0
    fi
    echo disabled
    exit 1
    ;;
  is-active)
    [[ "${3:-}" == victim.service ]]
    ;;
  disable) exit 0 ;;
  *) exit 1 ;;
esac
EOF
chmod +x "$dm_safe_dir/bin/systemctl"
printf 'victim.service\n' >"$dm_safe_dir/victim_file"
mkdir -p "$dm_safe_dir/state1" "$dm_safe_dir/state2" "$dm_safe_dir/state3" "$dm_safe_dir/state4"
ln -s "$dm_safe_dir/victim_file" "$dm_safe_dir/state1/disabled-display-managers"
ln -s "$dm_safe_dir/target_dir" "$dm_safe_dir/state2/disabled-display-managers"
printf 'gdm.service' >"$dm_safe_dir/state3/disabled-display-managers"
chmod 600 "$dm_safe_dir/state3/disabled-display-managers"
ln -s "$dm_safe_dir/victim_file" "$dm_safe_dir/state4/disabled-display-managers"
dm_safe_report=""
# shellcheck disable=SC2016
env PATH="$dm_safe_dir/bin:$STUB_BIN:$PATH" DM_STATE_FILE="$dm_safe_dir/state1/disabled-display-managers" \
  DISPLAY_MANAGER_LINK="$dm_safe_dir/no-link" bash -c 'umask 077 && source "$1/install.sh" && disable_display_managers' \
  _ "$REPO_ROOT" >/dev/null 2>&1 || dm_safe_report+=" [state1 run failed]"
# shellcheck disable=SC2016
env PATH="$dm_safe_dir/bin:$STUB_BIN:$PATH" DM_STATE_FILE="$dm_safe_dir/state2/disabled-display-managers" \
  DISPLAY_MANAGER_LINK="$dm_safe_dir/no-link" bash -c 'umask 077 && source "$1/install.sh" && disable_display_managers' \
  _ "$REPO_ROOT" >/dev/null 2>&1 || dm_safe_report+=" [state2 run failed]"
# shellcheck disable=SC2016
env PATH="$dm_safe_dir/bin:$STUB_BIN:$PATH" DM_STATE_FILE="$dm_safe_dir/state3/disabled-display-managers" \
  DISPLAY_MANAGER_LINK="$dm_safe_dir/no-link" bash -c 'umask 077 && source "$1/install.sh" && disable_display_managers' \
  _ "$REPO_ROOT" >/dev/null 2>&1 || dm_safe_report+=" [state3 run failed]"
# shellcheck disable=SC2016
dm_sym_idle="$(env PATH="$dm_safe_dir/bin:$STUB_BIN:$PATH" STUB_NONE_ENABLED=1 \
  DM_STATE_FILE="$dm_safe_dir/state4/disabled-display-managers" DISPLAY_MANAGER_LINK="$dm_safe_dir/no-link" \
  bash -c 'source "$1/install.sh" && display_manager_disabled=0 && disable_display_managers >/dev/null 2>&1 &&
    printf "%s" "$display_manager_disabled"' _ "$REPO_ROOT")" || dm_safe_report+=" [state4 idle failed]"
[[ "$(cat "$dm_safe_dir/victim_file")" == "victim.service" ]] || dm_safe_report+=" [victim_file modified]"
[[ -z "$(ls -A "$dm_safe_dir/target_dir")" ]] || dm_safe_report+=" [target_dir populated]"
for dm_check_state in "$dm_safe_dir/state1/disabled-display-managers" "$dm_safe_dir/state2/disabled-display-managers" "$dm_safe_dir/state3/disabled-display-managers"; do
  [[ -f "$dm_check_state" && ! -L "$dm_check_state" && "$(stat -c %a "$dm_check_state" 2>/dev/null)" == 644 ]] ||
    dm_safe_report+=" [$dm_check_state not 0644 regular]"
done
[[ "$(cat "$dm_safe_dir/state1/disabled-display-managers")" == $'sddm.service\nlightdm.service' ]] ||
  dm_safe_report+=" [state1 content=$(cat "$dm_safe_dir/state1/disabled-display-managers")]"
[[ "$(cat "$dm_safe_dir/state3/disabled-display-managers")" == $'gdm.service\nsddm.service\nlightdm.service' ]] ||
  dm_safe_report+=" [state3 missing-newline content=$(cat "$dm_safe_dir/state3/disabled-display-managers")]"
[[ "$dm_sym_idle" == 0 ]] || dm_safe_report+=" [symlink DM_STATE_FILE read as active: $dm_sym_idle]"
if [[ -z "$dm_safe_report" ]]; then
  pass "disable_display_managers keeps 0644 regular DM_STATE_FILE under umask 077, replaces symlinks, and separates unterminated lines"
else
  fail "DM_STATE_FILE safety:$dm_safe_report"
fi

choices_safe_dir="$TMP_DIR/choices_symlink_safety"
mkdir -p "$choices_safe_dir/home1/.local/state/lightxdm" "$choices_safe_dir/home2/.local/state" "$choices_safe_dir/real_state"
printf 'de=gnome\nno_packages=1\npackages=keepme\n' >"$choices_safe_dir/victim_choices"
ln -s "$choices_safe_dir/victim_choices" "$choices_safe_dir/home1/.local/state/lightxdm/install-choices"
ln -s "$choices_safe_dir/real_state" "$choices_safe_dir/home2/.local/state/lightxdm"
printf 'de=plasma\nno_packages=1\npackages=oldpkg\n' >"$choices_safe_dir/real_state/install-choices"
choices_safe_report=""
set +e
# shellcheck disable=SC2016
choices_sym_read="$(env HOME="$choices_safe_dir/home1" LOGIN_FILE="$choices_safe_dir/no_login" PAM_KEYRING_STATE="$choices_safe_dir/no_kr" \
  bash -c 'source "$1/install.sh" && saved_install_args' _ "$REPO_ROOT" 2>&1)"
choices_sym_rc=$?
# shellcheck disable=SC2016
choices_dir_read="$(env HOME="$choices_safe_dir/home2" LOGIN_FILE="$choices_safe_dir/no_login" PAM_KEYRING_STATE="$choices_safe_dir/no_kr" \
  bash -c 'source "$1/install.sh" && saved_install_args' _ "$REPO_ROOT" 2>&1)"
choices_dir_rc=$?
set -e
[[ $choices_sym_rc -eq 1 && "$choices_sym_read" == *"No saved install choices"* ]] ||
  choices_safe_report+=" [symlink install-choices was read: rc=$choices_sym_rc out=$choices_sym_read]"
# A symlinked state dir is named with its remedy, not taken for a missing record (which asks for an install).
[[ $choices_dir_rc -eq 1 && "$choices_dir_read" == "=> $choices_safe_dir/home2/.local/state/lightxdm is a symlink; lightXDM keeps its state only in real directories — make it a real directory, then re-run." ]] ||
  choices_safe_report+=" [symlink state dir was read or not named: rc=$choices_dir_rc out=$choices_dir_read]"
# shellcheck disable=SC2016
choices_pkg_plan="$(env HOME="$choices_safe_dir/home1" STUB_PACMAN_MISSING="newpkg" \
  bash -c 'source "$1/install.sh" && update_package_plan newpkg' _ "$REPO_ROOT" 2>&1)"
[[ "$choices_pkg_plan" == "missing newpkg" ]] || choices_safe_report+=" [update_package_plan read symlink: $choices_pkg_plan]"
# shellcheck disable=SC2016
env HOME="$choices_safe_dir/home1" bash -c 'source "$1/install.sh" && save_install_choices i3 0 "" "" i3 xterm' _ "$REPO_ROOT" >/dev/null 2>&1
[[ -f "$choices_safe_dir/home1/.local/state/lightxdm/install-choices" &&
  ! -L "$choices_safe_dir/home1/.local/state/lightxdm/install-choices" ]] ||
  choices_safe_report+=" [install-choices symlink not replaced]"
[[ "$(cat "$choices_safe_dir/victim_choices")" == $'de=gnome\nno_packages=1\npackages=keepme' ]] ||
  choices_safe_report+=" [victim_choices modified: $(cat "$choices_safe_dir/victim_choices")]"
choices_dir_save_rc=0
# shellcheck disable=SC2016
choices_dir_warn="$(env HOME="$choices_safe_dir/home2" bash -c 'source "$1/install.sh" && save_install_choices i3 1' _ "$REPO_ROOT" 2>&1)" || choices_dir_save_rc=$?
[[ $choices_dir_save_rc -ne 0 && "$choices_dir_warn" == *"Could not save the install choices"* &&
  "$(cat "$choices_safe_dir/real_state/install-choices")" == $'de=plasma\nno_packages=1\npackages=oldpkg' ]] ||
  choices_safe_report+=" [symlink dir write was not refused: $choices_dir_warn]"
mkdir -p "$choices_safe_dir/home3/.local_target/state/lightxdm" "$choices_safe_dir/home3_cfg_target/autostart" \
  "$choices_safe_dir/xdg_target/lightxdm" "$choices_safe_dir/home4"
ln -s "$choices_safe_dir/home3/.local_target" "$choices_safe_dir/home3/.local"
ln -s "$choices_safe_dir/home3_cfg_target" "$choices_safe_dir/home3/.config"
ln -s "$choices_safe_dir/xdg_target" "$choices_safe_dir/home4_xdg_sym"
printf 'de=plasma\nno_packages=1\npackages=oldpkg\n' >"$choices_safe_dir/home3/.local_target/state/lightxdm/install-choices"
printf '%s  .xinitrc\n' "$(sha256sum <"$REPO_ROOT/dotfiles/.xinitrc-i3" | awk '{print $1}')" >"$choices_safe_dir/home3/.local_target/state/lightxdm/installed-dotfiles"
printf '#!/bin/sh\nexec i3\n' >"$choices_safe_dir/home3/.xinitrc"
set +e
# shellcheck disable=SC2016
choices_anc_read="$(env -u XDG_STATE_HOME HOME="$choices_safe_dir/home3" LOGIN_FILE="$choices_safe_dir/no_login" PAM_KEYRING_STATE="$choices_safe_dir/no_kr" \
  bash -c 'source "$1/install.sh" && saved_install_args' _ "$REPO_ROOT" 2>&1)"
choices_anc_rc=$?
# shellcheck disable=SC2016
choices_anc_warn="$(env -u XDG_STATE_HOME HOME="$choices_safe_dir/home3" bash -c 'source "$1/install.sh" && save_install_choices i3 1' _ "$REPO_ROOT" 2>&1)"
choices_anc_save_rc=$?
dot_anc_rc=0
# shellcheck disable=SC2016
env -u XDG_STATE_HOME HOME="$choices_safe_dir/home3" bash -c 'source "$1/install.sh" && record_dotfile "$HOME/.xinitrc"' _ "$REPO_ROOT" >/dev/null 2>&1 || dot_anc_rc=$?
# shellcheck disable=SC2016
xdg_sym_warn="$(env HOME="$choices_safe_dir/home4" XDG_STATE_HOME="$choices_safe_dir/home4_xdg_sym" \
  bash -c 'source "$1/install.sh" && save_install_choices i3 1' _ "$REPO_ROOT" 2>&1)"
xdg_sym_save_rc=$?
# shellcheck disable=SC2016
cfg_copy_warn="$(env -u XDG_STATE_HOME HOME="$choices_safe_dir/home3" \
  bash -c 'source "$1/install.sh" && copy_dotfile 0 644 "$1/dotfiles/lightxdm-gpg-agent-tty.desktop" "$HOME/.config/autostart/lightxdm-gpg-agent-tty.desktop"' _ "$REPO_ROOT" 2>&1)"
# shellcheck disable=SC2016
cfg_upd_warn="$(env -u XDG_STATE_HOME HOME="$choices_safe_dir/home3" \
  bash -c 'source "$1/install.sh" && UPDATE_RUN=1 copy_dotfile 0 644 "$1/dotfiles/lightxdm-gpg-agent-tty.desktop" "$HOME/.config/autostart/lightxdm-gpg-agent-tty.desktop"' _ "$REPO_ROOT" 2>&1)"
set -e
[[ $choices_anc_rc -eq 1 && "$choices_anc_read" == "=> $choices_safe_dir/home3/.local is a symlink; lightXDM keeps its state only in real directories — make it a real directory, then re-run." ]] ||
  choices_safe_report+=" [symlink ~/.local install-choices was read or not named: rc=$choices_anc_rc out=$choices_anc_read]"
[[ $choices_anc_save_rc -ne 0 && "$choices_anc_warn" == *"Could not save the install choices"* &&
  "$(cat "$choices_safe_dir/home3/.local_target/state/lightxdm/install-choices")" == $'de=plasma\nno_packages=1\npackages=oldpkg' ]] ||
  choices_safe_report+=" [symlink ~/.local write not refused: $choices_anc_warn]"
[[ $dot_anc_rc -ne 0 ]] || choices_safe_report+=" [record_dotfile followed symlink ~/.local]"
[[ $xdg_sym_save_rc -ne 0 && "$xdg_sym_warn" == *"Could not save the install choices"* && ! -e "$choices_safe_dir/xdg_target/lightxdm/install-choices" ]] ||
  choices_safe_report+=" [symlink XDG_STATE_HOME write not refused: $xdg_sym_warn]"
[[ "$cfg_copy_warn" == *"Refusing to modify"* && "$cfg_upd_warn" == *"Refusing to modify"* &&
  ! -e "$choices_safe_dir/home3_cfg_target/autostart/lightxdm-gpg-agent-tty.desktop" &&
  ! -e "$choices_safe_dir/home3_cfg_target/autostart/lightxdm-gpg-agent-tty.desktop.lightxdm.absent" &&
  ! -e "$choices_safe_dir/home3_cfg_target/autostart/lightxdm-gpg-agent-tty.desktop.lightxdm-new" ]] ||
  choices_safe_report+=" [copy/update_dotfile wrote through symlinked ~/.config: copy=$cfg_copy_warn upd=$cfg_upd_warn]"
if [[ -z "$choices_safe_report" ]]; then
  pass "save_install_choices and --update helpers refuse symlinked state dirs and replace symlinked install-choices"
else
  fail "install-choices symlink safety:$choices_safe_report"
fi

if [[ $can_unshare -eq 0 ]]; then
  skip "uninstall.sh unlinks a symlinked DM_STATE_FILE without enabling units from its target (unshare -r unavailable)"
else
  dm_u_sym_dir="$TMP_DIR/dm_uninstall_symlink"
  mkdir -p "$dm_u_sym_dir/home"
  printf 'sddm.service\n' >"$dm_u_sym_dir/victim"
  ln -s "$dm_u_sym_dir/victim" "$dm_u_sym_dir/dm-state"
  : >"$STUB_LOG"
  set +e
  dm_u_sym_out="$(env TARGET_HOME="$dm_u_sym_dir/home" LOGIN_FILE="$dm_u_sym_dir/login" \
    DM_STATE_FILE="$dm_u_sym_dir/dm-state" GNOME_SESSION_TYPE_DEST="$dm_u_sym_dir/gnome.conf" \
    OVERRIDE_DIR="$dm_u_sym_dir/getty.d" POLKIT_RULE="$dm_u_sym_dir/polkit" \
    unshare -r bash "$REPO_ROOT/uninstall.sh" 2>&1)"
  dm_u_sym_rc=$?
  set -e
  if [[ $dm_u_sym_rc -eq 0 && ! -e "$dm_u_sym_dir/dm-state" && ! -L "$dm_u_sym_dir/dm-state" &&
    "$(cat "$dm_u_sym_dir/victim")" == "sddm.service" ]] &&
    ! grep -Fq 'systemctl enable sddm.service' "$STUB_LOG"; then
    pass "uninstall.sh unlinks a symlinked DM_STATE_FILE without enabling units from its target"
  else
    fail "uninstall.sh symlinked DM_STATE_FILE (rc=$dm_u_sym_rc, log=$(cat "$STUB_LOG"), out=$dm_u_sym_out)"
  fi
fi

# Directory symlinks and PAM/Polkit backup symlinks never redirect file writes or overwrite /etc/pam.d/login.
dir_sym_case="$TMP_DIR/dir_and_pam_bak_symlinks"
mkdir -p "$dir_sym_case/vdir_pam" "$dir_sym_case/vdir_home" "$dir_sym_case/etc" "$dir_sym_case/home"
printf '%s\n' '#%PAM-1.0' 'auth       include      system-local-login' 'session    include      system-local-login' >"$dir_sym_case/login1"
cp -- "$dir_sym_case/login1" "$dir_sym_case/login2"
ln -s "$dir_sym_case/missing_pam_victim" "$dir_sym_case/login1.lightxdm.bak"
ln -s "$dir_sym_case/missing_gnome_victim" "$dir_sym_case/login2.lightxdm.bak"
ln -s "$dir_sym_case/vdir_pam" "$dir_sym_case/etc/pam-keyring"
ln -s "$dir_sym_case/vdir_pam" "$dir_sym_case/etc/pam-login-base"
ln -s "$dir_sym_case/vdir_pam" "$dir_sym_case/etc/gnome-session-type.conf"
ln -s "$dir_sym_case/vdir_home" "$dir_sym_case/home/.bash_profile"
dir_sym_report=""
# shellcheck disable=SC2016
env HOME="$dir_sym_case/home" LOGIN_FILE="$dir_sym_case/login1" \
  PAM_KEYRING_STATE="$dir_sym_case/etc/pam-keyring" \
  PAM_LOGIN_BASE_STATE="$dir_sym_case/etc/pam-login-base" \
  bash -c 'source "$1/install.sh" && UPDATE_RESTORE_PAM=1 && UPDATE_LOGIN_SUM=deadbeef &&
    configure_pam xfce && copy_dotfiles i3' _ "$REPO_ROOT" >/dev/null 2>&1 ||
  dir_sym_report+=" [configure_pam/copy_dotfiles dir-symlink run failed]"
# shellcheck disable=SC2016
env HOME="$dir_sym_case/home" LOGIN_FILE="$dir_sym_case/login2" \
  GNOME_SESSION_TYPE_DEST="$dir_sym_case/etc/gnome-session-type.conf" \
  bash -c 'source "$1/install.sh" && configure_gnome_session_type gnome tester' _ "$REPO_ROOT" >/dev/null 2>&1 ||
  dir_sym_report+=" [configure_gnome_session_type dangling-bak/dir-symlink run failed]"
printf '# user custom profile\n' >"$dir_sym_case/home/.bash_profile"
ln -s "$dir_sym_case/vdir_home" "$dir_sym_case/home/.bash_profile.lightxdm-new"
# shellcheck disable=SC2016
env HOME="$dir_sym_case/home" bash -c 'source "$1/install.sh" && UPDATE_RUN=1 && copy_dotfiles i3' \
  _ "$REPO_ROOT" >/dev/null 2>&1 || dir_sym_report+=" [update_dotfile .lightxdm-new dir-symlink run failed]"
[[ ! -e "$dir_sym_case/missing_pam_victim" && ! -e "$dir_sym_case/missing_gnome_victim" ]] ||
  dir_sym_report+=" [dangling .lightxdm.bak target created]"
[[ -f "$dir_sym_case/login1.lightxdm.bak" && ! -L "$dir_sym_case/login1.lightxdm.bak" &&
  -f "$dir_sym_case/login2.lightxdm.bak" && ! -L "$dir_sym_case/login2.lightxdm.bak" ]] ||
  dir_sym_report+=" [.lightxdm.bak not replaced with regular file]"
[[ -z "$(ls -A "$dir_sym_case/vdir_pam")" && -z "$(ls -A "$dir_sym_case/vdir_home")" ]] ||
  dir_sym_report+=" [directory symlink target received files]"
for dir_sym_replaced in "$dir_sym_case/etc/pam-keyring" "$dir_sym_case/etc/pam-login-base" \
  "$dir_sym_case/etc/gnome-session-type.conf" "$dir_sym_case/home/.bash_profile.lightxdm-new"; do
  [[ -f "$dir_sym_replaced" && ! -L "$dir_sym_replaced" ]] ||
    dir_sym_report+=" [$dir_sym_replaced not regular file]"
done
printf '%s\n' '#%PAM-1.0' 'auth       optional   pam_kwallet5.so' >"$dir_sym_case/login3"
printf 'foreign\n' >"$dir_sym_case/foreign_bak"
ln -s "$dir_sym_case/foreign_bak" "$dir_sym_case/login3.lightxde.bak.1751000000"
# shellcheck disable=SC2016
legacy_sym_cand="$(env LOGIN_FILE="$dir_sym_case/login3" bash -c 'source "$1/install.sh" && legacy_pam_backup_candidate' _ "$REPO_ROOT")"
[[ -z "$legacy_sym_cand" ]] || dir_sym_report+=" [legacy_pam_backup_candidate accepted symlink: $legacy_sym_cand]"
if [[ -z "$dir_sym_report" ]]; then
  pass "install.sh replaces directory symlinks via install -T and refuses symlinked PAM backups"
else
  fail "directory and PAM-backup symlink safety:$dir_sym_report"
fi

# Symlinked /etc/lightxdm parent directories are refused across all install.sh state/config write helpers.
state_dir_sym_case="$TMP_DIR/state_dir_symlink"
mkdir -p "$state_dir_sym_case/target" "$state_dir_sym_case/etc" "$state_dir_sym_case/bin" "$state_dir_sym_case/getty.d"
chmod 700 "$state_dir_sym_case/target"
ln -s "$state_dir_sym_case/target" "$state_dir_sym_case/etc/lightxdm"
printf '%s\n' '#%PAM-1.0' 'auth       include      system-local-login' 'session    include      system-local-login' >"$state_dir_sym_case/login"
cp -- "$state_dir_sym_case/login" "$state_dir_sym_case/login.orig"
cat >"$state_dir_sym_case/bin/systemctl" <<'EOF'
#!/usr/bin/env bash
case "${1:-}" in
  list-unit-files) printf 'sddm.service enabled\n' ;;
  is-enabled) [[ "${2:-}" == "sddm.service" ]] && { echo enabled; exit 0; }; echo disabled; exit 1 ;;
  disable) echo "unexpected disable $*" >>"${STATE_DIR_SYM_LOG:?}"; exit 1 ;;
esac
EOF
cat >"$state_dir_sym_case/bin/sudo" <<'EOF'
#!/usr/bin/env bash
printf 'sudo %s\n' "$*" >>"${STATE_DIR_SYM_LOG:?}"
if [[ -n "${LOCKED_ETC_DIR:-}" && -d "$LOCKED_ETC_DIR" ]]; then
  chmod 700 -- "$LOCKED_ETC_DIR"
fi
"$@"
rc=$?
if [[ -n "${LOCKED_ETC_DIR:-}" && -d "$LOCKED_ETC_DIR" ]]; then
  chmod 600 -- "$LOCKED_ETC_DIR"
fi
exit "$rc"
EOF
chmod +x "$state_dir_sym_case/bin/systemctl" "$state_dir_sym_case/bin/sudo"

state_dir_sym_report=""
state_sym_log="$state_dir_sym_case/ops.log"
: >"$state_sym_log"
set +e
# shellcheck disable=SC2016
out_pam_dir_sym="$(env PATH="$state_dir_sym_case/bin:$STUB_BIN:$PATH" STATE_DIR_SYM_LOG="$state_sym_log" \
  LOGIN_FILE="$state_dir_sym_case/login" \
  PAM_KEYRING_STATE="$state_dir_sym_case/etc/lightxdm/pam-keyring" \
  PAM_LOGIN_BASE_STATE="$state_dir_sym_case/etc/lightxdm/pam-login-base" \
  AUTOLOGIN_DROPIN_DIR="$state_dir_sym_case/getty.d" \
  bash -c 'source "$1/install.sh" && configure_pam xfce' _ "$REPO_ROOT" 2>&1)"
rc_pam_dir_sym=$?
# shellcheck disable=SC2016
out_gnome_dir_sym="$(env PATH="$state_dir_sym_case/bin:$STUB_BIN:$PATH" STATE_DIR_SYM_LOG="$state_sym_log" \
  LOGIN_FILE="$state_dir_sym_case/login" \
  GNOME_SESSION_TYPE_DEST="$state_dir_sym_case/etc/lightxdm/gnome-session-type.conf" \
  PAM_LOGIN_BASE_STATE="$state_dir_sym_case/etc/lightxdm/pam-login-base" \
  bash -c 'source "$1/install.sh" && configure_gnome_session_type gnome tester' _ "$REPO_ROOT" 2>&1)"
rc_gnome_dir_sym=$?
# shellcheck disable=SC2016
out_base_dir_sym="$(env PATH="$state_dir_sym_case/bin:$STUB_BIN:$PATH" STATE_DIR_SYM_LOG="$state_sym_log" \
  PAM_LOGIN_BASE_STATE="$state_dir_sym_case/etc/lightxdm/pam-login-base" \
  bash -c 'source "$1/install.sh" && UPDATE_RESTORE_PAM=1 && UPDATE_LOGIN_SUM=deadbeef && record_login_base' _ "$REPO_ROOT" 2>&1)"
rc_base_dir_sym=$?
# shellcheck disable=SC2016
out_dm_dir_sym="$(env PATH="$state_dir_sym_case/bin:$STUB_BIN:$PATH" STATE_DIR_SYM_LOG="$state_sym_log" \
  DM_STATE_FILE="$state_dir_sym_case/etc/lightxdm/disabled-display-managers" \
  DISPLAY_MANAGER_LINK="$state_dir_sym_case/no-dm-link" \
  bash -c 'source "$1/install.sh" && disable_display_managers 0' _ "$REPO_ROOT" 2>&1)"
rc_dm_dir_sym=$?
# shellcheck disable=SC2016
out_rec_dir_sym="$(env PATH="$state_dir_sym_case/bin:$STUB_BIN:$PATH" STATE_DIR_SYM_LOG="$state_sym_log" \
  DM_STATE_FILE="$state_dir_sym_case/etc/lightxdm/disabled-display-managers" \
  bash -c 'source "$1/install.sh" && record_and_disable_unit sddm.service 0' _ "$REPO_ROOT" 2>&1)"
rc_rec_dir_sym=$?
set -e

printf 'keep\n' >"$state_dir_sym_case/target/gnome-session-type.conf"
set +e
# shellcheck disable=SC2016
out_gnome_rm_sym="$(env PATH="$state_dir_sym_case/bin:$STUB_BIN:$PATH" STATE_DIR_SYM_LOG="$state_sym_log" \
  LOGIN_FILE="$state_dir_sym_case/login" \
  GNOME_SESSION_TYPE_DEST="$state_dir_sym_case/etc/lightxdm/gnome-session-type.conf" \
  bash -c 'source "$1/install.sh" && configure_gnome_session_type xfce tester' _ "$REPO_ROOT" 2>&1)"
rc_gnome_rm_sym=$?
set -e
[[ -f "$state_dir_sym_case/target/gnome-session-type.conf" &&
  "$(cat "$state_dir_sym_case/target/gnome-session-type.conf")" == "keep" ]] ||
  state_dir_sym_report+=" [non-gnome rm deleted through symlink dir]"
rm -f -- "$state_dir_sym_case/target/gnome-session-type.conf"

if [[ $rc_pam_dir_sym -eq 0 || "$out_pam_dir_sym" != *"is a symlink"* ]]; then
  state_dir_sym_report+=" [configure_pam allowed symlink dir: rc=$rc_pam_dir_sym out=$out_pam_dir_sym]"
fi
if [[ $rc_gnome_dir_sym -eq 0 || "$out_gnome_dir_sym" != *"is a symlink"* ]]; then
  state_dir_sym_report+=" [configure_gnome_session_type allowed symlink dir: rc=$rc_gnome_dir_sym out=$out_gnome_dir_sym]"
fi
if [[ $rc_base_dir_sym -eq 0 || "$out_base_dir_sym" != *"is a symlink"* ]]; then
  state_dir_sym_report+=" [record_login_base allowed symlink dir: rc=$rc_base_dir_sym out=$out_base_dir_sym]"
fi
if [[ $rc_dm_dir_sym -eq 0 || "$out_dm_dir_sym" != *"is a symlink"* ]]; then
  state_dir_sym_report+=" [disable_display_managers allowed symlink dir: rc=$rc_dm_dir_sym out=$out_dm_dir_sym]"
fi
if [[ $rc_rec_dir_sym -eq 0 || "$out_rec_dir_sym" != *"is a symlink"* ]]; then
  state_dir_sym_report+=" [record_and_disable_unit allowed symlink dir: rc=$rc_rec_dir_sym out=$out_rec_dir_sym]"
fi
if [[ $rc_gnome_rm_sym -eq 0 || "$out_gnome_rm_sym" != *"is a symlink"* ]]; then
  state_dir_sym_report+=" [configure_gnome_session_type non-gnome rm allowed symlink dir: rc=$rc_gnome_rm_sym out=$out_gnome_rm_sym]"
fi
cmp -s "$state_dir_sym_case/login" "$state_dir_sym_case/login.orig" &&
  [[ ! -e "$state_dir_sym_case/login.lightxdm.bak" ]] ||
  state_dir_sym_report+=" [LOGIN_FILE or backup modified on symlinked state dir]"
[[ "$(stat -c %a -- "$state_dir_sym_case/target")" == 700 && -z "$(ls -A "$state_dir_sym_case/target")" ]] ||
  state_dir_sym_report+=" [symlink target modified or chmodded]"
[[ ! -s "$state_sym_log" ]] ||
  state_dir_sym_report+=" [unexpected sudo/systemctl ops: $(cat "$state_sym_log")]"

# Unsearchable parent directory also checks symlink via sudo test -L cleanly.
mkdir -p "$state_dir_sym_case/locked_etc"
ln -s "$state_dir_sym_case/target" "$state_dir_sym_case/locked_etc/lightxdm"
chmod 600 "$state_dir_sym_case/locked_etc"
set +e
# shellcheck disable=SC2016
out_locked_sym="$(env PATH="$state_dir_sym_case/bin:$STUB_BIN:$PATH" STATE_DIR_SYM_LOG="$state_sym_log" \
  LOCKED_ETC_DIR="$state_dir_sym_case/locked_etc" \
  PAM_LOGIN_BASE_STATE="$state_dir_sym_case/locked_etc/lightxdm/pam-login-base" \
  bash -c 'source "$1/install.sh" && UPDATE_RESTORE_PAM=1 && UPDATE_LOGIN_SUM=deadbeef && record_login_base' _ "$REPO_ROOT" 2>&1)"
rc_locked_sym=$?
set -e
chmod 755 "$state_dir_sym_case/locked_etc"
if [[ $rc_locked_sym -eq 0 || "$out_locked_sym" != *"is a symlink"* || -n "$(ls -A "$state_dir_sym_case/target")" ]]; then
  state_dir_sym_report+=" [locked parent dir allowed symlink: rc=$rc_locked_sym out=$out_locked_sym]"
fi

if [[ -z "$state_dir_sym_report" ]]; then
  pass "install.sh write helpers refuse symlinked /etc/lightxdm parent directories without chmodding or writing targets"
else
  fail "symlinked state parent dir check:$state_dir_sym_report"
fi

# Put one configured record at a time behind a directory link. Include a nested
# display-manager record so checking only its immediate directory cannot pass.
uninstall_state_dir_case() (
  local run="$1" dir="$TMP_DIR/uninstall-state-$1" mode setting out before
  local link="$dir/linked" target="$dir/target" uid=$((EUID == 0 ? 1000 : EUID))
  local runner=() flags=() args settings
  case "$run" in
    live) runner=(unshare -r); uid=1000 ;;
    text) flags=(--dry-run) ;;
    json) flags=(--dry-run --json) ;;
  esac
  mkdir -p "$dir/home" "$dir/state" "$target/services"
  ln -s "$target" "$link"
  printf '%s\n' "$uid" >"$dir/state/owner-uid"
  cp "$dir/state/owner-uid" "$target/owner-uid"
  printf '#%%PAM-1.0\n' >"$dir/login.lightxdm.bak"
  cp "$dir/login.lightxdm.bak" "$dir/login"
  printf '%s\n' "$PAM_GNOME_KEYRING_AUTH" >>"$dir/login"
  printf 'gnome\n' >"$target/pam-keyring"
  printf 'base\n' >"$target/pam-login-base"
  printf 'XDG_SESSION_TYPE DEFAULT=wayland\n' >"$target/gnome.conf"
  printf 'sddm.service\n' >"$target/services/disabled-display-managers"
  local files=("$dir/login" "$dir/login.lightxdm.bak" "$dir/state/owner-uid" "$target/owner-uid"
    "$target/pam-keyring" "$target/pam-login-base" "$target/gnome.conf" "$target/services/disabled-display-managers")
  before="$(sha256sum -- "${files[@]}")" || return 1
  local fixture=(env HOME="$dir/home" TARGET_HOME="$dir/home" MACHINE_OWNER_FILE="$dir/state/owner-uid"
    LOGIN_FILE="$dir/login" PAM_KEYRING_STATE="$dir/state/pam-keyring" PAM_LOGIN_BASE_STATE="$dir/state/pam-login-base"
    GNOME_SESSION_TYPE_DEST="$dir/state/gnome.conf" DM_STATE_FILE="$dir/state/disabled-display-managers"
    OVERRIDE_DIR="$dir/getty.d" POLKIT_RULE="$dir/polkit" DISPLAY_MANAGER_LINK="$dir/display-manager.service" STUB_LOG="$dir/ops")
  for mode in full keyring-only; do
    args=("${flags[@]}")
    settings=("PAM_KEYRING_STATE=$link/pam-keyring" "MACHINE_OWNER_FILE=$link/owner-uid")
    if [[ "$mode" == full ]]; then
      settings+=("DM_STATE_FILE=$link/services/disabled-display-managers" "GNOME_SESSION_TYPE_DEST=$link/gnome.conf"
        "PAM_LOGIN_BASE_STATE=$link/pam-login-base")
    else
      args+=(--keyring-only)
    fi
    for setting in "${settings[@]}"; do
      if out="$("${fixture[@]}" "$setting" "${runner[@]}" bash "$REPO_ROOT/uninstall.sh" "${args[@]}" 2>&1)" ||
        [[ "$out" != *"$link is a symlink"* || "$out" == *"sddm.service"* || -s "$dir/ops" ||
          "$(sha256sum -- "${files[@]}" 2>/dev/null)" != "$before" ]]; then
        echo "$mode with $setting: $out"
        return 1
      fi
    done
  done
  # A separately configured display-manager record does not participate in keyring-only removal.
  "${fixture[@]}" "DM_STATE_FILE=$link/services/disabled-display-managers" "${runner[@]}" bash "$REPO_ROOT/uninstall.sh" --keyring-only "${flags[@]}" &&
    [[ "$(<"$target/services/disabled-display-managers")" == sddm.service && ! -s "$dir/ops" ]]
)
for uninstall_state_run in text json live; do
  if [[ "$uninstall_state_run" == live && $can_unshare -eq 0 ]]; then
    skip "live uninstall with linked system state directories (unshare -r unavailable)"
  elif output="$(uninstall_state_dir_case "$uninstall_state_run" 2>&1)"; then
    pass "uninstall refuses linked system state directories before PAM and service rollback ($uninstall_state_run)"
  else
    fail "uninstall with linked system state directories ($uninstall_state_run, output=$output)"
  fi
done

if [[ $can_unshare -eq 0 ]]; then
  skip "uninstall.sh ignores symlinked PAM backups and restores Polkit backup with mv -T (unshare -r unavailable)"
else
  u_sym_bak="$TMP_DIR/uninstall_pam_polkit_sym"
  u_sym_real_mv="$(command -v mv)"
  mkdir -p "$u_sym_bak/home" "$u_sym_bak/vdir" "$u_sym_bak/shim"
  printf '%s\n' '#%PAM-1.0' 'auth       include      system-local-login' >"$u_sym_bak/login"
  printf 'poison\n' >"$u_sym_bak/poison"
  ln -s "$u_sym_bak/poison" "$u_sym_bak/login.lightxdm.bak"
  ln -s "$u_sym_bak/poison" "$u_sym_bak/login.lightxde.bak.1751000000"
  printf '// original polkit\n' >"$u_sym_bak/polkit.rules.lightxdm.bak"
  cp -- "$REPO_ROOT/polkit/49-nopasswd.rules" "$u_sym_bak/polkit.rules"
  cat >"$u_sym_bak/shim/mv" <<SHIM
#!/bin/bash
last="\${!#}"
if [[ "\$last" == "$u_sym_bak/polkit.rules" ]]; then
  rm -f -- "\$last"
  ln -s "$u_sym_bak/vdir" "\$last"
fi
exec "$u_sym_real_mv" "\$@"
SHIM
  chmod +x "$u_sym_bak/shim/mv"
  set +e
  u_sym_out="$(env PATH="$u_sym_bak/shim:$PATH" TARGET_HOME="$u_sym_bak/home" LOGIN_FILE="$u_sym_bak/login" \
    DM_STATE_FILE="$u_sym_bak/dm" GNOME_SESSION_TYPE_DEST="$u_sym_bak/gnome.conf" \
    PAM_KEYRING_STATE="$u_sym_bak/pam-keyring" PAM_LOGIN_BASE_STATE="$u_sym_bak/pam-login-base" \
    OVERRIDE_DIR="$u_sym_bak/getty.d" POLKIT_RULE="$u_sym_bak/polkit.rules" \
    unshare -r bash "$REPO_ROOT/uninstall.sh" 2>&1)"
  u_sym_rc=$?
  set -e
  if [[ $u_sym_rc -eq 0 && "$(cat "$u_sym_bak/login")" != "poison" &&
    -z "$(ls -A "$u_sym_bak/vdir")" && -f "$u_sym_bak/polkit.rules" && ! -L "$u_sym_bak/polkit.rules" &&
    "$(cat "$u_sym_bak/polkit.rules")" == "// original polkit" ]]; then
    pass "uninstall.sh ignores symlinked PAM backups and restores Polkit backup with mv -T"
  else
    fail "uninstall.sh PAM/Polkit symlink safety (rc=$u_sym_rc, login=$(cat "$u_sym_bak/login"), out=$u_sym_out)"
  fi
fi

# PAM backup permission preservation under strict root umask and unreadable PAM/backup handling.
pam_perm_case="$TMP_DIR/pam_perm_case"
mkdir -p "$pam_perm_case/bin" "$pam_perm_case/etc" "$pam_perm_case/home/.local/state/lightxdm" "$pam_perm_case/getty.d"
cat >"$pam_perm_case/bin/sudo" <<'EOF'
#!/usr/bin/env bash
umask 077
declare -A saved_modes=()
if [[ -n "${PAM_PRIV_DIR:-}" && -d "$PAM_PRIV_DIR" ]]; then
  for f in "$PAM_PRIV_DIR"/*; do
    if [[ -f "$f" && ! -L "$f" ]]; then
      saved_modes["$f"]="$(stat -c %a -- "$f")"
      chmod u+rw -- "$f"
    fi
  done
fi
"$@"
rc=$?
for f in "${!saved_modes[@]}"; do
  if [[ -f "$f" && ! -L "$f" && "${saved_modes[$f]}" == 0 ]]; then
    chmod 000 -- "$f"
  fi
done
exit "$rc"
EOF
cat >"$pam_perm_case/bin/getent" <<'EOF'
#!/usr/bin/env bash
if [[ "${1:-}" == passwd && -n "${2:-}" ]]; then
  printf '%s:x:1000:1000::/home/%s:/bin/bash\n' "$2" "$2"
  exit 0
fi
exit 2
EOF
chmod +x "$pam_perm_case/bin/sudo" "$pam_perm_case/bin/getent"
pam_perm_report=""

# 1. cp -p preserves 0644 on PAM backups under root umask 077 (both configure_pam and configure_gnome_session_type).
printf '%s\n' '#%PAM-1.0' 'auth       include      system-local-login' 'session    include      system-local-login' >"$pam_perm_case/etc/login_pam"
chmod 644 "$pam_perm_case/etc/login_pam"
# shellcheck disable=SC2016
env PATH="$pam_perm_case/bin:$STUB_BIN:$PATH" LOGIN_FILE="$pam_perm_case/etc/login_pam" \
  PAM_KEYRING_STATE="$pam_perm_case/etc/pam-keyring" PAM_LOGIN_BASE_STATE="$pam_perm_case/etc/pam-base" \
  AUTOLOGIN_DROPIN_DIR="$pam_perm_case/getty.d" \
  bash -c 'source "$1/install.sh" && configure_pam xfce' _ "$REPO_ROOT" >/dev/null 2>&1 ||
  pam_perm_report+=" [configure_pam under umask 077 failed]"
[[ "$(stat -c %a -- "$pam_perm_case/etc/login_pam.lightxdm.bak" 2>/dev/null)" == 644 ]] ||
  pam_perm_report+=" [configure_pam backup mode=$(stat -c %a -- "$pam_perm_case/etc/login_pam.lightxdm.bak" 2>/dev/null)]"

printf '%s\n' '#%PAM-1.0' 'auth       include      system-local-login' 'session    include      system-local-login' >"$pam_perm_case/etc/login_gnome"
chmod 644 "$pam_perm_case/etc/login_gnome"
# shellcheck disable=SC2016
env PATH="$pam_perm_case/bin:$STUB_BIN:$PATH" LOGIN_FILE="$pam_perm_case/etc/login_gnome" \
  GNOME_SESSION_TYPE_DEST="$pam_perm_case/etc/gnome-session-type.conf" PAM_LOGIN_BASE_STATE="$pam_perm_case/etc/pam-base" \
  bash -c 'source "$1/install.sh" && configure_gnome_session_type gnome tester' _ "$REPO_ROOT" >/dev/null 2>&1 ||
  pam_perm_report+=" [configure_gnome_session_type under umask 077 failed]"
[[ "$(stat -c %a -- "$pam_perm_case/etc/login_gnome.lightxdm.bak" 2>/dev/null)" == 644 ]] ||
  pam_perm_report+=" [configure_gnome_session_type backup mode=$(stat -c %a -- "$pam_perm_case/etc/login_gnome.lightxdm.bak" 2>/dev/null)]"

if [[ $can_unshare -eq 1 ]]; then
  rm -f -- "$pam_perm_case/etc/login_pam"
  # shellcheck disable=SC2016
  unshare -r bash -c 'umask 077 && TARGET_HOME="$1/home" LOGIN_FILE="$1/etc/login_pam" DM_STATE_FILE="$1/etc/dm" GNOME_SESSION_TYPE_DEST="$1/etc/gnome.conf" OVERRIDE_DIR="$1/getty.d" POLKIT_RULE="$1/etc/polkit.rules" bash "$2/uninstall.sh" --keyring-only' _ "$pam_perm_case" "$REPO_ROOT" >/dev/null 2>&1 ||
    pam_perm_report+=" [uninstall.sh restore under umask 077 failed]"
  [[ "$(stat -c %a -- "$pam_perm_case/etc/login_pam" 2>/dev/null)" == 644 ]] ||
    pam_perm_report+=" [uninstall.sh restored login mode=$(stat -c %a -- "$pam_perm_case/etc/login_pam" 2>/dev/null)]"
fi

if [[ $EUID -ne 0 ]]; then
  # 2. Unreadable backup does not delete pre-install keyring lines on desktop switch, and unreadable legacy backup previews unknown.
  mkdir -p "$pam_perm_case/priv"
  write_stock_login "$pam_perm_case/priv/login.lightxdm.bak"
  printf '%s\n' "$PAM_GNOME_KEYRING_AUTH" >>"$pam_perm_case/priv/login.lightxdm.bak"
  cp "$pam_perm_case/priv/login.lightxdm.bak" "$pam_perm_case/priv/login"
  printf '%s\n' "$PAM_GNOME_KEYRING_SESSION" >>"$pam_perm_case/priv/login"
  chmod 000 "$pam_perm_case/priv/login.lightxdm.bak"
  # shellcheck disable=SC2016
  env PAM_PRIV_DIR="$pam_perm_case/priv" PATH="$pam_perm_case/bin:$STUB_BIN:$PATH" LOGIN_FILE="$pam_perm_case/priv/login" \
    PAM_KEYRING_STATE="$pam_perm_case/etc/pam-keyring" PAM_LOGIN_BASE_STATE="$pam_perm_case/etc/pam-base" \
    AUTOLOGIN_DROPIN_DIR="$pam_perm_case/getty.d" \
    bash -c 'source "$1/install.sh" && check_install_login_paths plasma 0 "" tester && configure_pam plasma' _ "$REPO_ROOT" >/dev/null 2>&1 ||
    pam_perm_report+=" [configure_pam switch with 000 backup failed]"
  if ! grep -Fxq 'auth       optional   pam_gnome_keyring.so' "$pam_perm_case/priv/login" ||
    grep -Fxq 'session    optional   pam_gnome_keyring.so auto_start' "$pam_perm_case/priv/login"; then
    pam_perm_report+=" [unreadable backup lost pre-install line or kept lightXDM line: $(cat "$pam_perm_case/priv/login")]"
  fi
  chmod 644 "$pam_perm_case/priv/login.lightxdm.bak"

  mkdir -p "$pam_perm_case/leg"
  write_stock_login "$pam_perm_case/leg/login.lightxde.bak.1751000000"
  cp "$pam_perm_case/leg/login.lightxde.bak.1751000000" "$pam_perm_case/leg/login"
  printf '%s\n' "$PAM_GNOME_KEYRING_AUTH" "$PAM_KWALLET_AUTH" "$PAM_KWALLET_SESSION" >>"$pam_perm_case/leg/login"
  chmod 000 "$pam_perm_case/leg/login.lightxde.bak.1751000000"
  # shellcheck disable=SC2016
  leg_prev_out="$(env LOGIN_FILE="$pam_perm_case/leg/login" PAM_KEYRING_STATE="$pam_perm_case/etc/pam-keyring" \
    bash -c 'source "$1/install.sh" && configure_pam plasma 1' _ "$REPO_ROOT" 2>&1)"
  chmod 644 "$pam_perm_case/leg/login.lightxde.bak.1751000000"
  if [[ "$leg_prev_out" != *'  removals: unknown (needs root)'* || "$leg_prev_out" != *'  additions: unknown (needs root)'* ||
    "$leg_prev_out" == *'already configured'* || "$leg_prev_out" == *'Permission denied'* ]]; then
    pam_perm_report+=" [unreadable legacy backup preview: $leg_prev_out]"
  fi

  # 3. Real configure_pam and configure_gnome_session_type work on an unreadable (000) LOGIN_FILE via sudo.
  mkdir -p "$pam_perm_case/priv_login"
  printf '%s\n' '#%PAM-1.0' 'auth       include      system-local-login' 'session    include      system-local-login' >"$pam_perm_case/priv_login/login"
  chmod 000 "$pam_perm_case/priv_login/login"
  # shellcheck disable=SC2016
  priv_real_out="$(env PAM_PRIV_DIR="$pam_perm_case/priv_login" PATH="$pam_perm_case/bin:$STUB_BIN:$PATH" \
    LOGIN_FILE="$pam_perm_case/priv_login/login" GNOME_SESSION_TYPE_DEST="$pam_perm_case/etc/gnome-session-type.conf" \
    PAM_KEYRING_STATE="$pam_perm_case/etc/pam-keyring" PAM_LOGIN_BASE_STATE="$pam_perm_case/etc/pam-base" \
    AUTOLOGIN_DROPIN_DIR="$pam_perm_case/getty.d" \
    bash -c 'source "$1/install.sh" && check_install_login_paths gnome 0 "" tester && configure_pam gnome && configure_gnome_session_type gnome tester' _ "$REPO_ROOT" 2>&1)" ||
    pam_perm_report+=" [real PAM helpers on 000 login failed: $priv_real_out]"
  chmod 644 "$pam_perm_case/priv_login/login" "$pam_perm_case/priv_login/login.lightxdm.bak" 2>/dev/null || true
  if [[ "$priv_real_out" == *'Permission denied'* ]] ||
    ! grep -Fxq 'auth       optional   pam_gnome_keyring.so' "$pam_perm_case/priv_login/login" ||
    ! grep -Fxq '# lightXDM: GNOME on TTY1 needs a wayland session type (uninstall.sh removes this)' "$pam_perm_case/priv_login/login"; then
    pam_perm_report+=" [real PAM helpers on 000 login content/stderr: $priv_real_out]"
  fi

  # 4. --update --dry-run with unreadable LOGIN_FILE reports unknown without Permission denied or false hand-edit notices.
  printf 'de=gnome\nno_packages=1\n' >"$pam_perm_case/home/.local/state/lightxdm/install-choices"
  printf 'gnome\n' >"$pam_perm_case/etc/pam-keyring"
  chmod 000 "$pam_perm_case/priv_login/login"
  : >"$STUB_LOG"
  set +e
  upd_unread_out="$(env HOME="$pam_perm_case/home" USER=tester PATH="$dr_bin:$PATH" \
    LOGIN_FILE="$pam_perm_case/priv_login/login" PAM_KEYRING_STATE="$pam_perm_case/etc/pam-keyring" \
    PAM_LOGIN_BASE_STATE="$pam_perm_case/etc/pam-base" DM_STATE_FILE="$pam_perm_case/etc/dm" \
    DISPLAY_MANAGER_LINK="$pam_perm_case/etc/display-manager.service" \
    GNOME_SESSION_TYPE_DEST="$pam_perm_case/etc/gnome-session-type.conf" \
    bash "$REPO_ROOT/install.sh" --update --dry-run 2>&1)"
  upd_unread_rc=$?
  set -e
  if [[ $upd_unread_rc -ne 0 || "$upd_unread_out" != *$'PAM keyring: '"$pam_perm_case/priv_login/login"$'\n  unknown (needs root)'* ||
    "$upd_unread_out" != *$'GNOME session type: '"$pam_perm_case/priv_login/login"$'\n  existing block: unknown (needs root)'* ||
    "$upd_unread_out" == *'Permission denied'* || "$upd_unread_out" == *'has your own edits'* ]] ||
    grep -q '^sudo ' "$STUB_LOG"; then
    pam_perm_report+=" [--update --dry-run unreadable login: rc=$upd_unread_rc, out=$upd_unread_out]"
  fi

  # 5. enable-autologin.sh --status with unreadable LOGIN_FILE prints Note: cannot read without Permission denied.
  # shellcheck disable=SC2016
  printf '[Service]\nExecStart=\nExecStart=-/usr/bin/agetty --autologin tester --noclear %%I $TERM\n' >"$pam_perm_case/getty.d/lightxdm-autologin.conf"
  set +e
  al_unread_out="$(env PATH="$pam_perm_case/bin:$PATH" OVERRIDE_DIR="$pam_perm_case/getty.d" LOGIN_FILE="$pam_perm_case/priv_login/login" \
    bash "$REPO_ROOT/enable-autologin.sh" --status 2>&1)"
  al_unread_rc=$?
  set -e
  chmod 644 "$pam_perm_case/priv_login/login"
  if [[ $al_unread_rc -ne 0 || "$al_unread_out" != *"enabled for tester"* ||
    "$al_unread_out" != *"Note: cannot read $pam_perm_case/priv_login/login; run --status with sudo for an exact result."* ||
    "$al_unread_out" == *'Permission denied'* || "$al_unread_out" == *"autologin account"* ]]; then
    pam_perm_report+=" [enable-autologin --status unreadable login: rc=$al_unread_rc, out=$al_unread_out]"
  fi
fi

if [[ -z "$pam_perm_report" ]]; then
  pass "PAM helpers preserve backup permissions under strict umask and handle unreadable PAM or backup files cleanly"
else
  fail "PAM backup permissions and unreadable file handling:$pam_perm_report"
fi

# saved_install_args without pam-keyring detects removed/commented auth lines and ignores foreign backends on built-in desktops.
norec_case="$TMP_DIR/saved_args_norec"
mkdir -p "$norec_case/home/.local/state/lightxdm" "$norec_case/home/.config/lightxdm"
printf '#!/bin/sh\nexec dwm\n' >"$norec_case/home/.config/lightxdm/.xinitrc-custom"
norec_login="$norec_case/login"
norec_missing_rec="$norec_case/no-pam-keyring"
norec_base="$norec_case/no-pam-base"
norec_report=""

norec_run() {
  env -u SHELLOPTS -u SUDO_USER HOME="$norec_case/home" LOGIN_FILE="$norec_login" \
    PAM_KEYRING_STATE="$norec_missing_rec" PAM_LOGIN_BASE_STATE="$norec_base" \
    bash "$REPO_ROOT/install.sh" --update --dry-run 2>&1
}

# 1. Auth removed or commented out while session remains (without pam-keyring) warns and passes --no-keyring.
printf 'de=i3\nno_packages=1\n' >"$norec_case/home/.local/state/lightxdm/install-choices"
for auth_edit in removed commented; do
  printf '%s\n' '#%PAM-1.0' >"$norec_login"
  [[ "$auth_edit" != commented ]] || printf '#%s\n' "$PAM_GNOME_KEYRING_AUTH" >>"$norec_login"
  printf '%s\n' "$PAM_GNOME_KEYRING_SESSION" >>"$norec_login"
  set +e
  norec_out="$(norec_run)"
  norec_rc=$?
  set -e
  if [[ $norec_rc -ne 0 || "$norec_out" != *"Updating with the saved choices: --de i3 --no-packages --no-keyring --dry-run"* ||
    "$norec_out" != *"of lightXDM's gnome keyring lines are not in $norec_login (removed or commented out), which has your own edits"* ]]; then
    norec_report+=" [i3 auth $auth_edit no record: rc=$norec_rc, out=$norec_out]"
  fi
done

# 2. Plasma without pam-keyring is not shadowed by foreign pam_gnome_keyring.so lines when kwallet was edited or omitted.
printf 'de=plasma\nno_packages=1\n' >"$norec_case/home/.local/state/lightxdm/install-choices"
printf '%s\n' '#%PAM-1.0' "$PAM_GNOME_KEYRING_AUTH" "$PAM_GNOME_KEYRING_SESSION" "$PAM_KWALLET_AUTH" >"$norec_login"
set +e
norec_out="$(norec_run)"
norec_rc=$?
set -e
if [[ $norec_rc -ne 0 || "$norec_out" != *"Updating with the saved choices: --de plasma --no-packages --no-keyring --dry-run"* ||
  "$norec_out" != *"of lightXDM's kwallet keyring lines are not in $norec_login (removed or commented out), which has your own edits"* ]]; then
  norec_report+=" [plasma partial kwallet with foreign gnome: rc=$norec_rc, out=$norec_out]"
fi

printf '%s\n' '#%PAM-1.0' "$PAM_GNOME_KEYRING_AUTH" "$PAM_GNOME_KEYRING_SESSION" >"$norec_login"
printf '%s\n' 'auth optional pam_kwallet5.so.disabled' >>"$norec_login"
set +e
norec_out="$(norec_run)"
norec_rc=$?
set -e
if [[ $norec_rc -ne 0 || "$norec_out" != *"Updating with the saved choices: --de plasma --no-packages --no-keyring --dry-run"* ||
  "$norec_out" == *"has your own edits"* ]]; then
  norec_report+=" [plasma no kwallet with foreign gnome: rc=$norec_rc, out=$norec_out]"
fi

# 3. xfce without pam-keyring ignores foreign pam_kwallet5.so lines instead of enabling gnome keyring.
printf 'de=xfce\nno_packages=1\n' >"$norec_case/home/.local/state/lightxdm/install-choices"
printf '%s\n' '#%PAM-1.0' "$PAM_KWALLET_AUTH" "$PAM_KWALLET_SESSION" >"$norec_login"
set +e
norec_out="$(norec_run)"
norec_rc=$?
set -e
if [[ $norec_rc -ne 0 || "$norec_out" != *"Updating with the saved choices: --de xfce --no-packages --no-keyring --dry-run"* ||
  "$norec_out" == *"has your own edits"* ]]; then
  norec_report+=" [xfce no gnome with foreign kwallet: rc=$norec_rc, out=$norec_out]"
fi

# 4. Built-in plasma ignores mismatched pam-keyring=gnome, detects canonical partial kwallet, and custom --keyring stays intact.
printf 'de=plasma\nno_packages=1\n' >"$norec_case/home/.local/state/lightxdm/install-choices"
printf 'gnome\n' >"$norec_case/mismatch-pam-keyring"
printf '%s\n' '#%PAM-1.0' "$PAM_GNOME_KEYRING_AUTH" "$PAM_GNOME_KEYRING_SESSION" >"$norec_login"
set +e
norec_out="$(env -u SHELLOPTS -u SUDO_USER HOME="$norec_case/home" LOGIN_FILE="$norec_login" \
  PAM_KEYRING_STATE="$norec_case/mismatch-pam-keyring" PAM_LOGIN_BASE_STATE="$norec_base" \
  bash "$REPO_ROOT/install.sh" --update --dry-run 2>&1)"
norec_rc=$?
set -e
if [[ $norec_rc -ne 0 || "$norec_out" != *"Updating with the saved choices: --de plasma --no-packages --no-keyring --dry-run"* ||
  "$norec_out" != *"ignoring mismatched keyring record"* ||
  "$norec_out" == *"gnome keyring lines are not in"* ]]; then
  norec_report+=" [plasma mismatch gnome record with foreign lines: rc=$norec_rc, out=$norec_out]"
fi

printf '%s\n' '#%PAM-1.0' "$PAM_KWALLET_AUTH" >"$norec_login"
set +e
norec_out="$(env -u SHELLOPTS -u SUDO_USER HOME="$norec_case/home" LOGIN_FILE="$norec_login" \
  PAM_KEYRING_STATE="$norec_case/mismatch-pam-keyring" PAM_LOGIN_BASE_STATE="$norec_base" \
  bash "$REPO_ROOT/install.sh" --update --dry-run 2>&1)"
norec_rc=$?
set -e
if [[ $norec_rc -ne 0 || "$norec_out" != *"Updating with the saved choices: --de plasma --no-packages --no-keyring --dry-run"* ||
  "$norec_out" != *"lightXDM's kwallet keyring lines are not in"* ||
  "$norec_out" != *"--pam-only --de plasma"* ]]; then
  norec_report+=" [plasma mismatch gnome record with partial kwallet: rc=$norec_rc, out=$norec_out]"
fi

printf 'de=custom\nno_packages=1\n' >"$norec_case/home/.local/state/lightxdm/install-choices"
printf 'kwallet\n' >"$norec_case/mismatch-pam-keyring"
printf '%s\n' '#%PAM-1.0' "$PAM_KWALLET_AUTH" "$PAM_KWALLET_SESSION" >"$norec_login"
set +e
norec_out="$(env -u SHELLOPTS -u SUDO_USER HOME="$norec_case/home" LOGIN_FILE="$norec_login" \
  PAM_KEYRING_STATE="$norec_case/mismatch-pam-keyring" PAM_LOGIN_BASE_STATE="$norec_base" \
  bash "$REPO_ROOT/install.sh" --update --dry-run 2>&1)"
norec_rc=$?
set -e
if [[ $norec_rc -ne 0 || "$norec_out" != *"Updating with the saved choices: --de custom --no-packages --keyring kwallet --dry-run"* ]]; then
  norec_report+=" [custom preserves kwallet on --update: rc=$norec_rc, out=$norec_out]"
fi

if [[ -z "$norec_report" ]]; then
  pass "saved_install_args without pam-keyring detects auth-line edits and scopes built-in desktops to their own backend"
else
  fail "saved_install_args without pam-keyring:$norec_report"
fi

# install.sh --update handles unreadable PAM, backup, and state files across real and --dry-run paths.
upd_priv_report=""
if [[ $EUID -ne 0 ]]; then
  upd_priv="$TMP_DIR/upd_priv"
  mkdir -p "$upd_priv/bin" "$upd_priv/root/pam.d" "$upd_priv/root/state" "$upd_priv/home/.local/state/lightxdm" "$upd_priv/home/.config/lightxdm" "$upd_priv/getty.d"
  printf '#!/bin/sh\nexec dwm\n' >"$upd_priv/home/.config/lightxdm/.xinitrc-custom"
  chmod 755 "$upd_priv/home/.config/lightxdm/.xinitrc-custom"
  cat >"$upd_priv/bin/sudo" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"${UPD_PRIV_SUDO_LOG:-/dev/null}"
if [[ "${1:-}" == -n ]]; then
  shift
fi
if [[ "${1:-}" == -v ]]; then
  exit 0
fi
declare -A dir_modes=() file_modes=() file_inodes=()
if [[ -n "${UPD_PRIV_ROOT:-}" && -d "$UPD_PRIV_ROOT" ]]; then
  exec 9>"$UPD_PRIV_ROOT/.stub.lock"
  flock 9
  for d in "$UPD_PRIV_ROOT"/*; do
    if [[ -d "$d" && ! -L "$d" && "$(stat -c %a -- "$d")" == 600 ]]; then
      dir_modes["$d"]=600
      chmod 700 -- "$d"
    fi
  done
  for f in "$UPD_PRIV_ROOT"/*/*; do
    if [[ -f "$f" && ! -L "$f" && "$(stat -c %a -- "$f")" == 0 ]]; then
      file_modes["$f"]=0
      file_inodes["$f"]="$(stat -c %i -- "$f")"
      chmod 600 -- "$f"
    fi
  done
fi
"$@" 9>&-
rc=$?
for f in "${!file_modes[@]}"; do
  if [[ -f "$f" && ! -L "$f" &&
    "$(stat -c %i -- "$f")" == "${file_inodes[$f]}" &&
    "$(stat -c %a -- "$f")" == 600 ]]; then
    chmod 000 -- "$f"
  fi
done
for d in "${!dir_modes[@]}"; do
  if [[ -d "$d" && ! -L "$d" && "$(stat -c %a -- "$d")" == 700 ]]; then
    chmod 600 -- "$d"
  fi
done
exit "$rc"
EOF
  chmod +x "$upd_priv/bin/sudo"

  upd_priv_login="$upd_priv/root/pam.d/login"
  upd_priv_kr="$upd_priv/root/state/pam-keyring"
  upd_priv_base="$upd_priv/root/state/pam-login-base"
  upd_priv_gnome="$upd_priv/root/state/gnome-session-type.conf"
  upd_priv_dm="$upd_priv/root/state/disabled-display-managers"
  upd_priv_sudo_log="$upd_priv/sudo.log"

  upd_priv_run() {
    : >"$STUB_LOG"
    : >"$upd_priv_sudo_log"
    env -u SHELLOPTS -u SUDO_USER HOME="$1" USER=tester PATH="$upd_priv/bin:$STUB_BIN:$PATH" \
      UPD_PRIV_ROOT="$upd_priv/root" UPD_PRIV_SUDO_LOG="$upd_priv_sudo_log" \
      LOGIN_FILE="$upd_priv_login" PAM_KEYRING_STATE="$upd_priv_kr" PAM_LOGIN_BASE_STATE="$upd_priv_base" \
      GNOME_SESSION_TYPE_DEST="$upd_priv_gnome" DM_STATE_FILE="$upd_priv_dm" \
      DISPLAY_MANAGER_LINK="$upd_priv/display-manager.service" AUTOLOGIN_DROPIN_DIR="$upd_priv/getty.d" \
      STUB_PACMAN_OWNER="${STUB_PACMAN_OWNER:-}" STUB_PACMAN_STOCK="${STUB_PACMAN_STOCK:-}" \
      bash "$REPO_ROOT/install.sh" "${@:2}" 2>&1
  }

  # 1. Missing install-choices fails before prompting for sudo even when LOGIN_FILE is 000.
  printf '%s\n' '#%PAM-1.0' 'auth       include      system-local-login' 'session    include      system-local-login' >"$upd_priv_login"
  chmod 000 "$upd_priv_login"
  mkdir -p "$upd_priv/empty_home"
  set +e
  up_out="$(upd_priv_run "$upd_priv/empty_home" --update)"
  up_rc=$?
  set -e
  if [[ $up_rc -ne 1 || "$up_out" != *"No saved install choices"* || -s "$upd_priv_sudo_log" ]]; then
    upd_priv_report+=" [empty home used sudo: rc=$up_rc, sudo=$(cat "$upd_priv_sudo_log"), out=$up_out]"
  fi

  # 2. --no-keyring XFCE install with 000 LOGIN_FILE preserves --no-keyring on both --dry-run and real --update --non-interactive.
  xfce_nk_pkgs="$(list_packages xfce --no-keyring | tr '\n' ' ')"
  xfce_nk_pkgs="${xfce_nk_pkgs% }"
  printf 'de=xfce\nno_packages=0\npackages=%s\n' "$xfce_nk_pkgs" >"$upd_priv/home/.local/state/lightxdm/install-choices"
  rm -f -- "$upd_priv_kr" "$upd_priv_base" "$upd_priv_gnome"
  set +e
  up_dry="$(upd_priv_run "$upd_priv/home" --update --dry-run)"
  up_dry_rc=$?
  set -e
  if [[ $up_dry_rc -ne 0 || "$up_dry" != *"Updating with the saved choices: --de xfce --no-keyring --dry-run"* ||
    "$up_dry" != *"PAM keyring: skipped (--no-keyring)"* || "$up_dry" == *"gnome-keyring"* || -s "$upd_priv_sudo_log" ]]; then
    upd_priv_report+=" [--no-keyring dry-run: rc=$up_dry_rc, sudo=$(cat "$upd_priv_sudo_log"), out=$up_dry]"
  fi
  set +e
  up_real="$(upd_priv_run "$upd_priv/home" --update --non-interactive)"
  up_real_rc=$?
  set -e
  if [[ $up_real_rc -ne 0 || "$up_real" != *"Updating with the saved choices: --de xfce --no-keyring --non-interactive"* ||
    "$up_real" != *"- Keyring setup skipped"* || "$up_real" == *"Auto-unlock is set"* ]] ||
    grep -q -- 'gnome-keyring' "$STUB_LOG" ||
    grep -q -- 'gnome-keyring' "$upd_priv/home/.local/state/lightxdm/install-choices" ||
    grep -Evq -- '^-n( |$)' "$upd_priv_sudo_log" ||
    [[ "$(grep -c -- '^-n -v$' "$upd_priv_sudo_log")" != 1 ]]; then
    upd_priv_report+=" [--no-keyring real: rc=$up_real_rc, stub=$(cat "$STUB_LOG"), sudo=$(cat "$upd_priv_sudo_log"), out=$up_real]"
  fi

  # 3. Custom desktop with 000 pam-keyring inside a 0600 state directory and 000 LOGIN_FILE keeps --keyring kwallet.
  printf 'de=custom\nno_packages=1\n' >"$upd_priv/home/.local/state/lightxdm/install-choices"
  chmod 644 "$upd_priv_login" 2>/dev/null || true
  printf '%s\n' '#%PAM-1.0' 'auth       include      system-local-login' "$PAM_GNOME_KEYRING_AUTH" "$PAM_KWALLET_AUTH" 'session    include      system-local-login' "$PAM_GNOME_KEYRING_SESSION" "$PAM_KWALLET_SESSION" >"$upd_priv_login"
  printf 'kwallet\n' >"$upd_priv_kr"
  chmod 000 "$upd_priv_login" "$upd_priv_kr"
  chmod 600 "$upd_priv/root/state"
  set +e
  up_custom="$(upd_priv_run "$upd_priv/home" --update)"
  up_custom_rc=$?
  set -e
  chmod 755 "$upd_priv/root/state" 2>/dev/null || true
  chmod 644 "$upd_priv_login" "$upd_priv_login.lightxdm.bak" 2>/dev/null || true
  if [[ $up_custom_rc -ne 0 || "$up_custom" != *"Updating with the saved choices: --de custom --no-packages --keyring kwallet"* ]] ||
    ! grep -Fxq "$PAM_KWALLET_AUTH" "$upd_priv_login" ||
    [[ "$(stat -c %a -- "$upd_priv_kr" 2>/dev/null)" != 644 ]]; then
    upd_priv_report+=" [custom kwallet 000 state: rc=$up_custom_rc, out=$up_custom]"
  fi
  chmod 644 "$upd_priv_kr" 2>/dev/null || true

  # 4. .pacnew merge with 000 LOGIN_FILE and 000 backup restores keyring + GNOME block once and records pam-login-base.
  printf 'de=gnome\nno_packages=1\n' >"$upd_priv/home/.local/state/lightxdm/install-choices"
  printf 'gnome\n' >"$upd_priv_kr"
  rm -f -- "$upd_priv_base" "$upd_priv_gnome"
  printf '%s\n' '#%PAM-1.0' '# older packaged login' 'auth       include      system-local-login' 'session    include      system-local-login' >"$upd_priv_login.lightxdm.bak"
  printf '%s\n' '#%PAM-1.0' 'auth       include      system-local-login' 'session    include      system-local-login' >"$upd_priv/stock_login"
  cp -- "$upd_priv/stock_login" "$upd_priv_login"
  chmod 000 "$upd_priv_login" "$upd_priv_login.lightxdm.bak"
  set +e
  up_merge="$(STUB_PACMAN_OWNER=util-linux STUB_PACMAN_STOCK="$upd_priv/stock_login" upd_priv_run "$upd_priv/home" --update)"
  up_merge_rc=$?
  set -e
  chmod 644 "$upd_priv_login" "$upd_priv_login.lightxdm.bak" 2>/dev/null || true
  stock_sum="$(sha256sum <"$upd_priv/stock_login")"
  if [[ $up_merge_rc -ne 0 || "$up_merge" != *"which a .pacnew merge replaced"* ||
    "$(cat "$upd_priv_base" 2>/dev/null)" != "${stock_sum%% *}" ]] ||
    ! grep -Fxq "$PAM_GNOME_KEYRING_AUTH" "$upd_priv_login" ||
    ! grep -Fxq '# lightXDM: GNOME on TTY1 needs a wayland session type (uninstall.sh removes this)' "$upd_priv_login"; then
    upd_priv_report+=" [000 pacnew merge restore: rc=$up_merge_rc, base=$(cat "$upd_priv_base" 2>&1), out=$up_merge]"
  fi
  cp -- "$upd_priv/stock_login" "$upd_priv_login"
  chmod 000 "$upd_priv_login" "$upd_priv_login.lightxdm.bak" "$upd_priv_base"
  set +e
  up_again="$(STUB_PACMAN_OWNER=util-linux STUB_PACMAN_STOCK="$upd_priv/stock_login" upd_priv_run "$upd_priv/home" --update)"
  up_again_rc=$?
  set -e
  chmod 644 "$upd_priv_login" "$upd_priv_login.lightxdm.bak" "$upd_priv_base" 2>/dev/null || true
  if [[ $up_again_rc -ne 0 || "$up_again" != *"which has your own edits, so --update leaves it alone"* ]] ||
    grep -Fxq "$PAM_GNOME_KEYRING_AUTH" "$upd_priv_login" ||
    grep -Fxq '# lightXDM: GNOME on TTY1 needs a wayland session type (uninstall.sh removes this)' "$upd_priv_login"; then
    upd_priv_report+=" [000 pacnew second removal not kept: rc=$up_again_rc, out=$up_again]"
  fi

  # 5. login_file_replaced_by_package waits synchronously for sudo pacman -Qii and keeps return codes.
  mkdir -p "$upd_priv/sync_bin"
  cat >"$upd_priv/sync_bin/sudo" <<'EOF'
#!/usr/bin/env bash
"$UPD_PRIV_REAL_SUDO" "$@"
rc=$?
if [[ " $* " == *" -Qii "* ]]; then
  sleep 0.1
  : >"$UPD_PRIV_QII_DONE"
fi
exit "$rc"
EOF
  chmod +x "$upd_priv/sync_bin/sudo"
  rm -f -- "$upd_priv_base" "$upd_priv/qii_done"
  cp -- "$upd_priv/stock_login" "$upd_priv_login"
  chmod 000 "$upd_priv_login" "$upd_priv_login.lightxdm.bak"
  set +e
  up_sync_out="$(env -u SHELLOPTS -u STUB_PACMAN_BACKUP -u STUB_PACMAN_EXIT \
    PATH="$upd_priv/sync_bin:$STUB_BIN:$PATH" \
    UPD_PRIV_ROOT="$upd_priv/root" UPD_PRIV_SUDO_LOG="$upd_priv_sudo_log" \
    UPD_PRIV_REAL_SUDO="$upd_priv/bin/sudo" UPD_PRIV_QII_DONE="$upd_priv/qii_done" \
    LOGIN_FILE="$upd_priv_login" PAM_LOGIN_BASE_STATE="$upd_priv_base" \
    STUB_PACMAN_OWNER=util-linux STUB_PACMAN_STOCK="$upd_priv/stock_login" \
    bash -c '
      # shellcheck disable=SC1091
      source "$1/install.sh"
      set +e
      login_file_replaced_by_package 0
      rc=$?
      [[ -f "$UPD_PRIV_QII_DONE" ]] && done=yes || done=no
      printf "rc=%d done=%s\n" "$rc" "$done"
    ' _ "$REPO_ROOT" 2>&1)"
  set -e
  if [[ "$up_sync_out" != "rc=0 done=yes" ]]; then
    upd_priv_report+=" [sync sudo pacman -Qii: out=$up_sync_out]"
  fi
  set +e
  : >"$upd_priv_sudo_log"
  up_rc_out="$(env -u SHELLOPTS -u STUB_PACMAN_BACKUP -u STUB_PACMAN_STOCK -u STUB_PACMAN_EXIT \
    PATH="$upd_priv/bin:$STUB_BIN:$PATH" \
    UPD_PRIV_ROOT="$upd_priv/root" UPD_PRIV_SUDO_LOG="$upd_priv_sudo_log" \
    LOGIN_FILE="$upd_priv_login" PAM_LOGIN_BASE_STATE="$upd_priv_base" \
    STUB_PACMAN_OWNER=util-linux \
    bash -c '
      # shellcheck disable=SC1091
      source "$1/install.sh"
      set +e
      STUB_PACMAN_STOCK="$2" login_file_replaced_by_package 1; p_rc=$?
      p_sudo=$([[ -s "$UPD_PRIV_SUDO_LOG" ]] && echo yes || echo no)
      STUB_PACMAN_BACKUP="$LOGIN_FILE [modified]" login_file_replaced_by_package 0; m_rc=$?
      STUB_PACMAN_EXIT=1 login_file_replaced_by_package 0; e_rc=$?
      chmod 644 "$LOGIN_FILE" "$LOGIN_FILE.lightxdm.bak"
      STUB_PACMAN_STOCK="$2" login_file_replaced_by_package 1; rr_rc=$?
      STUB_PACMAN_BACKUP="$LOGIN_FILE [modified]" login_file_replaced_by_package 1; rm_rc=$?
      STUB_PACMAN_EXIT=1 login_file_replaced_by_package 1; re_rc=$?
      printf "p=%d:%s m=%d e=%d rr=%d rm=%d re=%d\n" "$p_rc" "$p_sudo" "$m_rc" "$e_rc" "$rr_rc" "$rm_rc" "$re_rc"
    ' _ "$REPO_ROOT" "$upd_priv/stock_login" 2>&1)"
  set -e
  chmod 644 "$upd_priv_login" "$upd_priv_login.lightxdm.bak" 2>/dev/null || true
  if [[ "$up_rc_out" != "p=1:no m=1 e=1 rr=0 rm=1 re=1" ]]; then
    upd_priv_report+=" [login_file_replaced_by_package rc: out=$up_rc_out]"
  fi
fi

if [[ -z "$upd_priv_report" ]]; then
  pass "install.sh --update handles unreadable PAM, backup, and state files across real and --dry-run runs"
else
  fail "install.sh --update unreadable PAM/state:$upd_priv_report"
fi

# Uninstall symlink traversal guards for $TARGET_HOME and intermediate home directories.
uninst_sym="$TMP_DIR/uninstall_symlink_homes"
rm -rf "$uninst_sym"
mkdir -p "$uninst_sym/real_home" "$uninst_sym/outside_local" "$uninst_sym/outside_state" \
  "$uninst_sym/outside_lxdm_state" "$uninst_sym/outside_cfg" "$uninst_sym/outside_autostart" \
  "$uninst_sym/outside_lxdm_cfg"
ln -s "$uninst_sym/real_home" "$uninst_sym/link_home"

uninst_sym_report=""
uninst_helper_out=""
set +e
uninst_helper_out="$(
  REPO_ROOT="$REPO_ROOT" UNINST_SYM="$uninst_sym" bash -c '
    set -e
    # shellcheck disable=SC1091
    source "$REPO_ROOT/uninstall.sh"

    expect_rc() {
      local want="$1" label="$2" got=0
      shift 2
      "$@" || got=$?
      if [[ "$got" -ne "$want" ]]; then
        printf "HELPER_ERR:%s:want=%s:got=%s\n" "$label" "$want" "$got"
      fi
    }

    TARGET_HOME="$UNINST_SYM/link_home"
    expect_rc 2 "link_home" target_home_is_safe
    TARGET_HOME="$UNINST_SYM/link_home/"
    expect_rc 2 "link_home_slash" target_home_is_safe
    expect_rc 2 "link_home_dir" home_dir_is_safe ".config/autostart"
    TARGET_HOME="$UNINST_SYM/real_home/"
    expect_rc 0 "real_home_slash" target_home_is_safe

    # Symlinked .local
    ln -s "$UNINST_SYM/outside_local" "$UNINST_SYM/real_home/.local"
    expect_rc 2 "sym_.local" home_dir_is_safe ".local/state/lightxdm"
    rm -f "$UNINST_SYM/real_home/.local"

    # Symlinked .local/state
    mkdir -p "$UNINST_SYM/real_home/.local"
    ln -s "$UNINST_SYM/outside_state" "$UNINST_SYM/real_home/.local/state"
    expect_rc 2 "sym_.local_state" home_dir_is_safe ".local/state/lightxdm"
    rm -f "$UNINST_SYM/real_home/.local/state"

    # Symlinked .local/state/lightxdm
    mkdir -p "$UNINST_SYM/real_home/.local/state"
    ln -s "$UNINST_SYM/outside_lxdm_state" "$UNINST_SYM/real_home/.local/state/lightxdm"
    expect_rc 2 "sym_.local_state_lightxdm" home_dir_is_safe ".local/state/lightxdm"

    # recorded_dotfile_sum and cleanup_home_state_dir refuse symlinked .local/state/lightxdm
    printf "# user xinitrc\n" >"$UNINST_SYM/real_home/.xinitrc"
    xinit_sum="$(sha256sum <"$UNINST_SYM/real_home/.xinitrc")"
    printf "%s  .xinitrc\n" "${xinit_sum%% *}" >"$UNINST_SYM/outside_lxdm_state/installed-dotfiles"
    printf "100\n" >"$UNINST_SYM/outside_lxdm_state/startx-attempts"
    printf "de=xfce\nno_packages=1\n" >"$UNINST_SYM/outside_lxdm_state/install-choices"
    got_sum="$(recorded_dotfile_sum ".xinitrc")"
    [[ -z "$got_sum" ]] || printf "HELPER_ERR:recorded_sum_leaked:%s\n" "$got_sum"
    cleanup_home_state_dir
    for keep in installed-dotfiles startx-attempts install-choices; do
      [[ -f "$UNINST_SYM/outside_lxdm_state/$keep" ]] || printf "HELPER_ERR:state_deleted:%s\n" "$keep"
    done
    rm -rf "$UNINST_SYM/real_home/.local"

    # Symlinked .config and .config/autostart refuse dotfile matching/removal
    ln -s "$UNINST_SYM/outside_cfg" "$UNINST_SYM/real_home/.config"
    expect_rc 2 "sym_.config_parent" home_parent_is_safe ".config/autostart/lightxdm-gpg-agent-tty.desktop"
    expect_rc 2 "sym_.config_lxdm" home_dir_is_safe ".config/lightxdm"
    rm -f "$UNINST_SYM/real_home/.config"

    mkdir -p "$UNINST_SYM/real_home/.config"
    ln -s "$UNINST_SYM/outside_autostart" "$UNINST_SYM/real_home/.config/autostart"
    ln -s "$UNINST_SYM/outside_lxdm_cfg" "$UNINST_SYM/real_home/.config/lightxdm"
    expect_rc 2 "sym_.config_autostart" home_parent_is_safe ".config/autostart/lightxdm-gpg-agent-tty.desktop"
    expect_rc 2 "sym_.config_lightxdm" home_dir_is_safe ".config/lightxdm"

    cp "$REPO_ROOT/dotfiles/lightxdm-gpg-agent-tty.desktop" "$UNINST_SYM/outside_autostart/lightxdm-gpg-agent-tty.desktop"
    printf "new\n" >"$UNINST_SYM/outside_autostart/lightxdm-gpg-agent-tty.desktop.lightxdm-new"
    printf "bak\n" >"$UNINST_SYM/outside_autostart/lightxdm-gpg-agent-tty.desktop.lightxdm.bak"
    : >"$UNINST_SYM/outside_autostart/lightxdm-gpg-agent-tty.desktop.lightxdm.absent"
    printf "# evil custom match\n" >"$UNINST_SYM/real_home/.xinitrc"
    cp "$UNINST_SYM/real_home/.xinitrc" "$UNINST_SYM/outside_lxdm_cfg/.xinitrc-evil"
    : >"$UNINST_SYM/real_home/.xinitrc.lightxdm.absent"

    expect_rc 1 "matches_via_sym_autostart" matches_lightxdm_template ".config/autostart/lightxdm-gpg-agent-tty.desktop"
    expect_rc 1 "matches_via_sym_lxdm_cfg" matches_lightxdm_template ".xinitrc"

    cleanup_home_dotfiles
    for keep in \
      lightxdm-gpg-agent-tty.desktop \
      lightxdm-gpg-agent-tty.desktop.lightxdm-new \
      lightxdm-gpg-agent-tty.desktop.lightxdm.bak \
      lightxdm-gpg-agent-tty.desktop.lightxdm.absent; do
      [[ -f "$UNINST_SYM/outside_autostart/$keep" ]] || printf "HELPER_ERR:autostart_deleted:%s\n" "$keep"
    done
    [[ -f "$UNINST_SYM/real_home/.xinitrc.lightxdm-edited" ]] || printf "HELPER_ERR:xinitrc_not_preserved\n"
  ' 2>&1
)"
uninst_helper_rc=$?
set -e
if [[ $uninst_helper_rc -ne 0 || "$uninst_helper_out" == *"HELPER_ERR:"* ||
  "$uninst_helper_out" != *"Warning: Refusing symlinked directory along $uninst_sym/real_home/.local/state/lightxdm."* ||
  "$uninst_helper_out" != *"Warning: Refusing symlinked directory along $uninst_sym/real_home/.config/autostart/lightxdm-gpg-agent-tty.desktop."* ]]; then
  uninst_sym_report+=" [helper: rc=$uninst_helper_rc, out=$uninst_helper_out]"
fi

if [[ -z "$uninst_sym_report" ]]; then
  pass "uninstall.sh home symlink traversal helpers refuse symlinked \$TARGET_HOME and intermediate dirs"
else
  fail "uninstall.sh symlink helper guards:$uninst_sym_report"
fi

has_home_correction_advice() {
  [[ "$1" == *"Correct the account's home directory"* && "$1" != *"usermod -d "* && "$1" != *"TARGET_HOME="* ]]
}

if [[ $can_unshare -eq 0 ]]; then
  skip "uninstall.sh follows a TARGET_HOME symlink only root controls and refuses others and symlinked intermediate home dirs end-to-end (unshare -r unavailable)"
else
  uninst_e2e_report=""
  uninst_root="$uninst_sym/e2e_root"
  mkdir -p "$uninst_root/pam.d" "$uninst_root/state" "$uninst_root/getty.d" "$uninst_root/polkit" \
    "$uninst_root/home" "$uninst_root/outside_cfg" "$uninst_root/outside_state"
  ln -s "$uninst_root/home" "$uninst_root/home_link"
  printf '%s\n' '#%PAM-1.0' >"$uninst_root/pam.d/login"
  printf 'custom\n' >"$uninst_root/pam.d/login.lightxdm.bak"
  printf 'hello\n' >"$uninst_root/home/keep"
  # The seam makes $uninst_root stand in for /; a group-writable one is not root's alone.
  chmod 755 "$uninst_root"
  chmod g+w "$uninst_root"
  set +e
  e2e_out="$(
    env PATH="$STUB_BIN:$PATH" \
      LIGHTXDM_TRUSTED_ROOT="$uninst_root" \
      TARGET_HOME="$uninst_root/home_link/" \
      LOGIN_FILE="$uninst_root/pam.d/login" \
      GNOME_SESSION_TYPE_DEST="$uninst_root/state/gnome-session-type.conf" \
      DM_STATE_FILE="$uninst_root/state/disabled-display-managers" \
      PAM_KEYRING_STATE="$uninst_root/state/pam-keyring" \
      PAM_LOGIN_BASE_STATE="$uninst_root/state/pam-login-base" \
      POLKIT_RULE="$uninst_root/polkit/49-nopasswd.rules" \
      OVERRIDE_DIR="$uninst_root/getty.d" \
      unshare -r bash "$REPO_ROOT/uninstall.sh" 2>&1
  )"
  e2e_rc=$?
  set -e
  chmod g-w "$uninst_root"
  uninst_root_real="$(readlink -f "$uninst_root")"
  if [[ $e2e_rc -ne 1 || ! -f "$uninst_root/pam.d/login.lightxdm.bak" ||
    "$e2e_out" != *"Error: Refusing symlinked target home directory: $uninst_root/home_link is a symlink to $uninst_root_real/home, and $uninst_root_real is writable by group or others;"* ]] ||
    ! has_home_correction_advice "$e2e_out"; then
    uninst_e2e_report+=" [symlink TARGET_HOME: rc=$e2e_rc, out=$e2e_out]"
  fi

  mkdir -p "$uninst_root/home/.config" "$uninst_root/home/.local"
  ln -s "$uninst_root/outside_cfg" "$uninst_root/home/.config/autostart"
  ln -s "$uninst_root/outside_state" "$uninst_root/home/.local/state"
  cp "$REPO_ROOT/dotfiles/lightxdm-gpg-agent-tty.desktop" "$uninst_root/outside_cfg/lightxdm-gpg-agent-tty.desktop"
  printf 'keep\n' >"$uninst_root/outside_state/startx-attempts"
  cp "$REPO_ROOT/dotfiles/.bash_profile" "$uninst_root/home/.bash_profile"
  : >"$uninst_root/home/.bash_profile.lightxdm.absent"
  set +e
  e2e_out2="$(
    env PATH="$STUB_BIN:$PATH" \
      TARGET_HOME="$uninst_root/home" \
      LOGIN_FILE="$uninst_root/pam.d/login" \
      GNOME_SESSION_TYPE_DEST="$uninst_root/state/gnome-session-type.conf" \
      DM_STATE_FILE="$uninst_root/state/disabled-display-managers" \
      PAM_KEYRING_STATE="$uninst_root/state/pam-keyring" \
      PAM_LOGIN_BASE_STATE="$uninst_root/state/pam-login-base" \
      POLKIT_RULE="$uninst_root/polkit/49-nopasswd.rules" \
      OVERRIDE_DIR="$uninst_root/getty.d" \
      unshare -r bash "$REPO_ROOT/uninstall.sh" 2>&1
  )"
  e2e_rc2=$?
  set -e
  if [[ $e2e_rc2 -ne 0 || -e "$uninst_root/home/.bash_profile" ||
    ! -f "$uninst_root/outside_cfg/lightxdm-gpg-agent-tty.desktop" ||
    ! -f "$uninst_root/outside_state/startx-attempts" ]]; then
    uninst_e2e_report+=" [symlink intermediate dirs: rc=$e2e_rc2, out=$e2e_out2]"
  fi

  # A home symlink only root controls is followed: the files go from the real directory, the link stays.
  uninst_link="$uninst_sym/e2e_link"
  mkdir -p "$uninst_link/home" "$uninst_link/data/u" "$uninst_link/bin"
  chmod 755 "$uninst_link" "$uninst_link/home" "$uninst_link/data"
  ln -s "$uninst_link/data/u" "$uninst_link/home/u"
  uninst_link_real="$(readlink -f "$uninst_link/data/u")"
  cp "$REPO_ROOT/dotfiles/.bash_profile" "$uninst_link/data/u/.bash_profile"
  : >"$uninst_link/data/u/.bash_profile.lightxdm.absent"
  set +e
  e2e_out3="$(
    env PATH="$STUB_BIN:$PATH" \
      LIGHTXDM_TRUSTED_ROOT="$uninst_link" \
      TARGET_HOME="$uninst_link/home/u" \
      LOGIN_FILE="$uninst_root/pam.d/login" \
      GNOME_SESSION_TYPE_DEST="$uninst_root/state/gnome-session-type.conf" \
      DM_STATE_FILE="$uninst_root/state/disabled-display-managers" \
      PAM_KEYRING_STATE="$uninst_root/state/pam-keyring" \
      PAM_LOGIN_BASE_STATE="$uninst_root/state/pam-login-base" \
      POLKIT_RULE="$uninst_root/polkit/49-nopasswd.rules" \
      OVERRIDE_DIR="$uninst_root/getty.d" \
      unshare -r bash "$REPO_ROOT/uninstall.sh" 2>&1
  )"
  e2e_rc3=$?
  set -e
  if [[ $e2e_rc3 -ne 0 || -e "$uninst_link/data/u/.bash_profile" || ! -L "$uninst_link/home/u" ||
    "$(readlink -f "$uninst_link/home/u")" != "$uninst_link_real" ]]; then
    uninst_e2e_report+=" [trusted home symlink: rc=$e2e_rc3, out=$e2e_out3]"
  fi

  # Through sudo, the link must lead to a directory the user owns (here uid 4242; root owns it).
  cp "$REPO_ROOT/dotfiles/.bash_profile" "$uninst_link/data/u/.bash_profile"
  : >"$uninst_link/data/u/.bash_profile.lightxdm.absent"
  cat >"$uninst_link/bin/getent" <<EOF
#!/usr/bin/env bash
[[ "\${1:-}" == passwd && "\${2:-}" == testuser ]] || exit 2
printf 'testuser:x:4242:4242::%s:/bin/bash\n' "$uninst_link/home/u"
EOF
  chmod +x "$uninst_link/bin/getent"
  set +e
  e2e_out4="$(
    env -u TARGET_HOME PATH="$uninst_link/bin:$STUB_BIN:$PATH" \
      SUDO_USER=testuser \
      LIGHTXDM_TRUSTED_ROOT="$uninst_link" \
      LOGIN_FILE="$uninst_root/pam.d/login" \
      GNOME_SESSION_TYPE_DEST="$uninst_root/state/gnome-session-type.conf" \
      DM_STATE_FILE="$uninst_root/state/disabled-display-managers" \
      PAM_KEYRING_STATE="$uninst_root/state/pam-keyring" \
      PAM_LOGIN_BASE_STATE="$uninst_root/state/pam-login-base" \
      POLKIT_RULE="$uninst_root/polkit/49-nopasswd.rules" \
      OVERRIDE_DIR="$uninst_root/getty.d" \
      unshare -r bash "$REPO_ROOT/uninstall.sh" 2>&1
  )"
  e2e_rc4=$?
  set -e
  if [[ $e2e_rc4 -ne 1 || ! -f "$uninst_link/data/u/.bash_profile" || ! -f "$uninst_link/data/u/.bash_profile.lightxdm.absent" ||
    "$e2e_out4" != *", and $uninst_link_real is owned by uid 0, not uid 4242;"* ]] ||
    ! has_home_correction_advice "$e2e_out4"; then
    uninst_e2e_report+=" [sudo user does not own the real home: rc=$e2e_rc4, out=$e2e_out4]"
  fi

  if [[ -z "$uninst_e2e_report" ]]; then
    pass "uninstall.sh follows a TARGET_HOME symlink only root controls and refuses others and symlinked intermediate home dirs end-to-end"
  else
    fail "uninstall.sh symlink traversal end-to-end:$uninst_e2e_report"
  fi
fi

# Atomic state-file and autologin drop-in writes preserve prior files on failure and keep mode 0644 under umask 077.
atomic_dir="$TMP_DIR/atomic_state_writes"
rm -rf "$atomic_dir"
mkdir -p "$atomic_dir/home/.local/state/lightxdm" "$atomic_dir/fail_bin"
cat >"$atomic_dir/fail_bin/mv" <<'EOF'
#!/usr/bin/env bash
exit 1
EOF
chmod +x "$atomic_dir/fail_bin/mv"

atomic_helper_report=""
printf 'saved_entry\n' >"$atomic_dir/home/.local/state/lightxdm/installed-dotfiles"
printf 'de=gnome\nno_packages=1\n' >"$atomic_dir/home/.local/state/lightxdm/install-choices"
printf '# sample dotfile\n' >"$atomic_dir/home/.bash_profile"

set +e
atomic_fail_out="$(
  HOME="$atomic_dir/home" \
  PATH="$atomic_dir/fail_bin:$PATH" \
  REPO_ROOT="$REPO_ROOT" \
  bash -c '
    # shellcheck disable=SC1091
    source "$REPO_ROOT/install.sh"
    set +e
    rd_rc=0
    record_dotfile "$HOME/.bash_profile" || rd_rc=$?
    sc_rc=0
    save_install_choices xfce 0 "" "" xfwm4 || sc_rc=$?
    printf "rd=%s sc=%s\n" "$rd_rc" "$sc_rc"
  ' 2>&1
)"
atomic_fail_rc=$?
set -e
leftover_temps="$(find "$atomic_dir/home/.local/state/lightxdm" -maxdepth 1 -name '.*' | tr '\n' ' ')"
if [[ $atomic_fail_rc -ne 0 || "$atomic_fail_out" != *"rd=1 sc=1"* ||
  "$atomic_fail_out" != *"Could not save the install choices"* ||
  "$(cat "$atomic_dir/home/.local/state/lightxdm/installed-dotfiles")" != "saved_entry" ||
  "$(cat "$atomic_dir/home/.local/state/lightxdm/install-choices")" != $'de=gnome\nno_packages=1' ||
  -n "$leftover_temps" ]]; then
  atomic_helper_report+=" [mv-fail preservation: rc=$atomic_fail_rc, temps=$leftover_temps, out=$atomic_fail_out]"
fi

# Under umask 077, both helpers write 0644 files and replace symlinks without writing through targets.
printf 'victim-dotfiles\n' >"$atomic_dir/victim_df"
printf 'victim-choices\n' >"$atomic_dir/victim_ic"
ln -sf "$atomic_dir/victim_df" "$atomic_dir/home/.local/state/lightxdm/installed-dotfiles"
ln -sf "$atomic_dir/victim_ic" "$atomic_dir/home/.local/state/lightxdm/install-choices"
set +e
atomic_ok_out="$(
  HOME="$atomic_dir/home" \
  REPO_ROOT="$REPO_ROOT" \
  bash -c '
    umask 077
    set -e
    # shellcheck disable=SC1091
    source "$REPO_ROOT/install.sh"
    record_dotfile "$HOME/.bash_profile"
    save_install_choices plasma 1
  ' 2>&1
)"
atomic_ok_rc=$?
set -e
df_path="$atomic_dir/home/.local/state/lightxdm/installed-dotfiles"
ic_path="$atomic_dir/home/.local/state/lightxdm/install-choices"
if [[ $atomic_ok_rc -ne 0 || -L "$df_path" || -L "$ic_path" ||
  "$(stat -c %a -- "$df_path")" != "644" || "$(stat -c %a -- "$ic_path")" != "644" ||
  "$(cat "$atomic_dir/victim_df")" != "victim-dotfiles" ||
  "$(cat "$atomic_dir/victim_ic")" != "victim-choices" ]]; then
  atomic_helper_report+=" [umask077/symlink: rc=$atomic_ok_rc, df_mode=$(stat -c %a -- "$df_path" 2>/dev/null), ic_mode=$(stat -c %a -- "$ic_path" 2>/dev/null), out=$atomic_ok_out]"
fi

if [[ -z "$atomic_helper_report" ]]; then
  pass "install.sh record_dotfile and save_install_choices write atomically, preserve files on failure, and keep mode 0644"
else
  fail "install.sh atomic state writes:$atomic_helper_report"
fi

mkdir -p "$atomic_dir/priv/bin"
cat >"$atomic_dir/priv/bin/systemctl" <<'EOF'
#!/usr/bin/env bash
case "${1:-}" in
  enable)
    if [[ "${2:-}" == "sddm.service" || "${2:-}" == "lightdm.service" ]]; then
      exit 1
    fi
    exit 0
    ;;
  is-enabled)
    if [[ "${2:-}" == "getty@tty1.service" ]]; then
      echo "enabled"
      exit 0
    fi
    echo "disabled"
    exit 0
    ;;
  daemon-reload)
    exit 0
    ;;
esac
exit 0
EOF
cat >"$atomic_dir/priv/bin/getent" <<'EOF'
#!/usr/bin/env bash
if [[ "${1:-}" == "passwd" && ( "${2:-}" == "testuser" || "${2:-}" == 1000 ) ]]; then
  printf 'testuser:x:1000:1000::/home/testuser:/bin/bash\n'
  exit 0
fi
command -p getent "$@"
EOF
chmod +x "$atomic_dir/priv/bin/systemctl" "$atomic_dir/priv/bin/getent"

check_enable_autologin_atomic() {
  local label="$1" work_dir="$2"
  shift 2
  local auto_fail_out="" auto_fail_rc=0 auto_temps="" auto_ok_out="" auto_ok_rc=0
  atomic_autologin_report=""
  rm -rf "$work_dir"
  mkdir -p "$work_dir/getty.d" "$work_dir/pam.d"
  printf '%s\n' '#%PAM-1.0' >"$work_dir/pam.d/login"
  printf 'existing-dropin\n' >"$work_dir/getty.d/lightxdm-autologin.conf"
  # shellcheck disable=SC2016  # systemd expands $TERM.
  printf '%s\n' '[Service]' 'ExecStart=' 'ExecStart=-/usr/bin/agetty --autologin olduser --noclear %I $TERM' >"$work_dir/legacy"
  cp "$work_dir/legacy" "$work_dir/getty.d/override.conf"
  set +e
  auto_fail_out="$(
    env PATH="$atomic_dir/fail_bin:$atomic_dir/priv/bin:$PATH" \
      OVERRIDE_DIR="$work_dir/getty.d" \
      LOGIN_FILE="$work_dir/pam.d/login" \
      USER=testuser \
      "$@" testuser 2>&1
  )"
  auto_fail_rc=$?
  set -e
  auto_temps="$(find "$work_dir/getty.d" -maxdepth 1 -name '.lightxdm-autologin.conf.*' | tr '\n' ' ')"
  if [[ $auto_fail_rc -ne 1 || "$auto_fail_out" == *"Usage:"* || "$auto_fail_out" == *"does not exist"* ||
    "$(cat "$work_dir/getty.d/lightxdm-autologin.conf")" != "existing-dropin" ||
    -n "$auto_temps" ]] || ! cmp -s "$work_dir/legacy" "$work_dir/getty.d/override.conf"; then
    atomic_autologin_report+=" [$label mv-fail: rc=$auto_fail_rc, temps=$auto_temps, out=$auto_fail_out]"
  fi

  printf 'victim-autologin\n' >"$work_dir/victim_autologin"
  ln -sf "$work_dir/victim_autologin" "$work_dir/getty.d/lightxdm-autologin.conf"
  set +e
  auto_ok_out="$(
    umask 077
    env PATH="$atomic_dir/priv/bin:$PATH" \
      OVERRIDE_DIR="$work_dir/getty.d" \
      LOGIN_FILE="$work_dir/pam.d/login" \
      USER=testuser \
      "$@" testuser 2>&1
  )"
  auto_ok_rc=$?
  set -e
  if [[ $auto_ok_rc -ne 0 || -L "$work_dir/getty.d/lightxdm-autologin.conf" ||
    "$(stat -c %a -- "$work_dir/getty.d/lightxdm-autologin.conf")" != "644" ||
    "$(cat "$work_dir/victim_autologin")" != "victim-autologin" ]] ||
    ! grep -Fq -- "--autologin testuser --noclear %I \$TERM" "$work_dir/getty.d/lightxdm-autologin.conf"; then
    atomic_autologin_report+=" [$label symlink/umask077: rc=$auto_ok_rc, out=$auto_ok_out]"
  fi
}

if [[ $can_unshare -eq 0 ]]; then
  skip "uninstall.sh and enable-autologin.sh atomic state/drop-in writes under failure and umask 077 (unshare -r unavailable)"
else
  atomic_priv_report=""
  mkdir -p "$atomic_dir/priv/pam.d" "$atomic_dir/priv/state" "$atomic_dir/priv/polkit" "$atomic_dir/priv/home"
  printf '%s\n' '#%PAM-1.0' >"$atomic_dir/priv/pam.d/login"
  printf 'user\n' >"$atomic_dir/priv/home/.keep"

  # 1) uninstall.sh DM_STATE_FILE preserves prior file on atomic mv failure and cleans temp file.
  printf 'lightdm.service\nsddm.service\n' >"$atomic_dir/priv/state/disabled-display-managers"
  set +e
  uninst_dm_fail="$(
    env PATH="$atomic_dir/fail_bin:$atomic_dir/priv/bin:$PATH" \
      TARGET_HOME="$atomic_dir/priv/home" \
      LOGIN_FILE="$atomic_dir/priv/pam.d/login" \
      GNOME_SESSION_TYPE_DEST="$atomic_dir/priv/state/gnome-session-type.conf" \
      DM_STATE_FILE="$atomic_dir/priv/state/disabled-display-managers" \
      PAM_KEYRING_STATE="$atomic_dir/priv/state/pam-keyring" \
      PAM_LOGIN_BASE_STATE="$atomic_dir/priv/state/pam-login-base" \
      POLKIT_RULE="$atomic_dir/priv/polkit/49-nopasswd.rules" \
      OVERRIDE_DIR="$atomic_dir/priv/getty.d" \
      unshare -r bash "$REPO_ROOT/uninstall.sh" 2>&1
  )"
  uninst_dm_fail_rc=$?
  set -e
  dm_temps="$(find "$atomic_dir/priv/state" -maxdepth 1 -name '.disabled-display-managers.*' | tr '\n' ' ')"
  if [[ $uninst_dm_fail_rc -ne 1 || "$uninst_dm_fail" != *"Warning: Could not update"* ||
    "$(cat "$atomic_dir/priv/state/disabled-display-managers")" != $'lightdm.service\nsddm.service' ||
    -n "$dm_temps" ]]; then
    atomic_priv_report+=" [uninstall DM_STATE_FILE fail: rc=$uninst_dm_fail_rc, temps=$dm_temps, out=$uninst_dm_fail]"
  fi

  # 2) uninstall.sh DM_STATE_FILE rewrite after every unit failed is atomic, keeps record order, and is mode 0644 under umask 077.
  set +e
  uninst_dm_ok="$(
    umask 077
    env PATH="$atomic_dir/priv/bin:$PATH" \
      TARGET_HOME="$atomic_dir/priv/home" \
      LOGIN_FILE="$atomic_dir/priv/pam.d/login" \
      GNOME_SESSION_TYPE_DEST="$atomic_dir/priv/state/gnome-session-type.conf" \
      DM_STATE_FILE="$atomic_dir/priv/state/disabled-display-managers" \
      PAM_KEYRING_STATE="$atomic_dir/priv/state/pam-keyring" \
      PAM_LOGIN_BASE_STATE="$atomic_dir/priv/state/pam-login-base" \
      POLKIT_RULE="$atomic_dir/priv/polkit/49-nopasswd.rules" \
      OVERRIDE_DIR="$atomic_dir/priv/getty.d" \
      unshare -r bash "$REPO_ROOT/uninstall.sh" 2>&1
  )"
  uninst_dm_ok_rc=$?
  set -e
  if [[ $uninst_dm_ok_rc -ne 1 ||
    "$(cat "$atomic_dir/priv/state/disabled-display-managers")" != $'lightdm.service\nsddm.service' ||
    "$(stat -c %a -- "$atomic_dir/priv/state/disabled-display-managers")" != "644" ]]; then
    atomic_priv_report+=" [uninstall DM_STATE_FILE umask077: rc=$uninst_dm_ok_rc, mode=$(stat -c %a -- "$atomic_dir/priv/state/disabled-display-managers" 2>/dev/null), out=$uninst_dm_ok]"
  fi

  # 3) enable-autologin.sh OVERRIDE_FILE preserves existing drop-in on mv failure and replaces symlink cleanly as 0644 under umask 077.
  check_enable_autologin_atomic autologin "$atomic_dir/priv_auto" unshare -r bash "$REPO_ROOT/enable-autologin.sh"
  atomic_priv_report+="$atomic_autologin_report"

  if [[ -z "$atomic_priv_report" ]]; then
    pass "uninstall.sh and enable-autologin.sh write DM state and autologin drop-in atomically as 0644"
  else
    fail "uninstall.sh/enable-autologin.sh atomic writes:$atomic_priv_report"
  fi
fi

# Non-unshare simulated-root check so enable-autologin.sh atomic mv-failure and 0644 symlink replacement always execute.
check_enable_autologin_atomic sim_autologin "$atomic_dir/sim_auto" bash "$sim_autologin"
if [[ -z "$atomic_autologin_report" ]]; then
  pass "enable-autologin.sh writes autologin drop-in atomically as 0644 under simulated root"
else
  fail "enable-autologin.sh simulated-root atomic writes:$atomic_autologin_report"
fi

# Simulated-root regression tests for enable-autologin.sh OVERRIDE_DIR/OVERRIDE_FILE path guards.
auto_guard_dir="$TMP_DIR/autologin_path_guards"
rm -rf "$auto_guard_dir"
mkdir -p "$auto_guard_dir/target_dir" "$auto_guard_dir/pam.d"
printf '%s\n' '#%PAM-1.0' >"$auto_guard_dir/pam.d/login"
printf 'keep-dropin\n' >"$auto_guard_dir/target_dir/lightxdm-autologin.conf"
# shellcheck disable=SC2016  # $TERM is literal systemd syntax
printf '%s\n' '[Service]' 'ExecStart=' 'ExecStart=-/usr/bin/agetty --autologin testuser --noclear %I $TERM' >"$auto_guard_dir/target_dir/override.conf"
chmod 700 "$auto_guard_dir/target_dir"
ln -s "$auto_guard_dir/target_dir" "$auto_guard_dir/sym_dir"
auto_guard_report=""

set +e
ag_sym_en_out="$(env PATH="$atomic_dir/priv/bin:$PATH" OVERRIDE_DIR="$auto_guard_dir/sym_dir/" LOGIN_FILE="$auto_guard_dir/pam.d/login" \
  bash "$sim_autologin" testuser 2>&1)"
ag_sym_en_rc=$?
set -e
if [[ $ag_sym_en_rc -ne 1 || "$(stat -c %a -- "$auto_guard_dir/target_dir")" != "700" ||
  "$(cat "$auto_guard_dir/target_dir/lightxdm-autologin.conf")" != "keep-dropin" ||
  ! -f "$auto_guard_dir/target_dir/override.conf" || "$ag_sym_en_out" != *"must be a directory"* ]]; then
  auto_guard_report+=" [symdir-enable: rc=$ag_sym_en_rc, mode=$(stat -c %a -- "$auto_guard_dir/target_dir"), out=$ag_sym_en_out]"
fi

set +e
ag_sym_dis_out="$(env PATH="$atomic_dir/priv/bin:$PATH" OVERRIDE_DIR="$auto_guard_dir/sym_dir" LOGIN_FILE="$auto_guard_dir/pam.d/login" \
  bash "$sim_autologin" --disable 2>&1)"
ag_sym_dis_rc=$?
set -e
chmod 755 "$auto_guard_dir/target_dir"
if [[ $ag_sym_dis_rc -ne 1 || "$(cat "$auto_guard_dir/target_dir/lightxdm-autologin.conf")" != "keep-dropin" ||
  ! -f "$auto_guard_dir/target_dir/override.conf" || "$ag_sym_dis_out" != *"must be a directory"* ]]; then
  auto_guard_report+=" [symdir-disable: rc=$ag_sym_dis_rc, out=$ag_sym_dis_out]"
fi

printf 'not-a-dir\n' >"$auto_guard_dir/file_dir"
set +e
ag_file_dir_out="$(env PATH="$atomic_dir/priv/bin:$PATH" OVERRIDE_DIR="$auto_guard_dir/file_dir" LOGIN_FILE="$auto_guard_dir/pam.d/login" \
  bash "$sim_autologin" testuser 2>&1)"
ag_file_dir_rc=$?
set -e
if [[ $ag_file_dir_rc -ne 1 || "$(cat "$auto_guard_dir/file_dir")" != "not-a-dir" ||
  "$ag_file_dir_out" != *"must be a directory"* ]]; then
  auto_guard_report+=" [nondir-enable: rc=$ag_file_dir_rc, out=$ag_file_dir_out]"
fi

mkdir -p "$auto_guard_dir/real_dir/lightxdm-autologin.conf"
# shellcheck disable=SC2016  # $TERM is literal systemd syntax
printf '%s\n' '[Service]' 'ExecStart=' 'ExecStart=-/usr/bin/agetty --autologin testuser --noclear %I $TERM' >"$auto_guard_dir/real_dir/override.conf"
set +e
ag_dropdir_en_out="$(env PATH="$atomic_dir/priv/bin:$PATH" OVERRIDE_DIR="$auto_guard_dir/real_dir" LOGIN_FILE="$auto_guard_dir/pam.d/login" \
  bash "$sim_autologin" testuser 2>&1)"
ag_dropdir_en_rc=$?
ag_dropdir_dis_out="$(env PATH="$atomic_dir/priv/bin:$PATH" OVERRIDE_DIR="$auto_guard_dir/real_dir" LOGIN_FILE="$auto_guard_dir/pam.d/login" \
  bash "$sim_autologin" --disable 2>&1)"
ag_dropdir_dis_rc=$?
set -e
if [[ $ag_dropdir_en_rc -ne 1 || ! -d "$auto_guard_dir/real_dir/lightxdm-autologin.conf" ||
  ! -f "$auto_guard_dir/real_dir/override.conf" || "$ag_dropdir_en_out" != *"is a directory"* ||
  $ag_dropdir_dis_rc -ne 1 || "$ag_dropdir_dis_out" != *"is a directory"* ]]; then
  auto_guard_report+=" [dropdir: en_rc=$ag_dropdir_en_rc dis_rc=$ag_dropdir_dis_rc en_out=$ag_dropdir_en_out dis_out=$ag_dropdir_dis_out]"
fi

rmdir "$auto_guard_dir/real_dir/lightxdm-autologin.conf"
rm -f "$auto_guard_dir/real_dir/override.conf"
mkdir -p "$auto_guard_dir/real_dir/override.conf"
set +e
ag_legdir_en_out="$(env PATH="$atomic_dir/priv/bin:$PATH" OVERRIDE_DIR="$auto_guard_dir/real_dir" LOGIN_FILE="$auto_guard_dir/pam.d/login" \
  bash "$sim_autologin" testuser 2>&1)"
ag_legdir_en_rc=$?
ag_absent_dis_out="$(env PATH="$atomic_dir/priv/bin:$PATH" OVERRIDE_DIR="$auto_guard_dir/absent_dir" LOGIN_FILE="$auto_guard_dir/pam.d/login" \
  bash "$sim_autologin" --disable 2>&1)"
ag_absent_dis_rc=$?
set -e
if [[ $ag_legdir_en_rc -ne 1 || ! -d "$auto_guard_dir/real_dir/override.conf" ||
  -e "$auto_guard_dir/real_dir/lightxdm-autologin.conf" || "$ag_legdir_en_out" != *"is a directory"* ||
  $ag_absent_dis_rc -ne 0 ]]; then
  auto_guard_report+=" [legdir/absent: leg_rc=$ag_legdir_en_rc dis_rc=$ag_absent_dis_rc leg_out=$ag_legdir_en_out dis_out=$ag_absent_dis_out]"
fi

if [[ -z "$auto_guard_report" ]]; then
  pass "enable-autologin.sh refuses symlinked OVERRIDE_DIR and directory drop-in paths safely"
else
  fail "enable-autologin.sh path guards:$auto_guard_report"
fi

# Standalone CLI tests for install.sh --set-owner (arguments, accounts, non-root refusal, --dry-run, and idempotency).
set_owner_cli_case() (
  local root="$TMP_DIR/set_owner_cli" bin="$TMP_DIR/set_owner_cli/bin"
  local sudo_log="$TMP_DIR/set_owner_cli/sudo.log"
  local out_f="$TMP_DIR/set_owner_cli/stdout" err_f="$TMP_DIR/set_owner_cli/stderr"
  local out="" err="" rc=0 owner="" dir="" bad_arg="" bad_acct="" corrupt_val=""
  local old_umask="" before_inode="" after_inode="" temps=""
  local owner_def="" sim_file="" lib_file=""
  local -a root_runner=() extra_argv=()
  # The sim branch below patches $EUID only in these files. set_machine_owner holds the two
  # comparisons --set-owner reaches, so its file must be one of them on every host, or the sim's
  # root-mode cases take the non-root branch and fail only where the sim runs.
  local -a sim_patched=(install.sh lib/owner.sh)
  rm -rf -- "$root"
  mkdir -p "$bin" "$root/home"
  trap 'chmod -R u+rwx -- "$root" 2>/dev/null || true' EXIT

  owner_def="$(cd "$REPO_ROOT" && grep -l -- '^set_machine_owner() {' install.sh lib/*.sh)" || true
  if [[ -z "$owner_def" || "$owner_def" == *$'\n'* ]]; then
    echo "set_machine_owner() must be defined in exactly one of install.sh, lib/*.sh (found: '$owner_def')"
    return 1
  fi
  for sim_file in "${sim_patched[@]}" ""; do
    [[ "$sim_file" == "$owner_def" ]] && break
  done
  if [[ -z "$sim_file" ]]; then
    echo "set_machine_owner() is defined in $owner_def, which the sim does not patch (${sim_patched[*]})"
    return 1
  fi

  cat >"$bin/getent" <<'EOF'
#!/usr/bin/env bash
case "${1:-}:${2:-}" in
  passwd:root | passwd:0) printf 'root:x:0:0:root:/root:/bin/bash\n' ;;
  passwd:toor) printf 'toor:x:0:0:root:/root:/bin/bash\n' ;;
  passwd:alice | passwd:1001) printf 'alice:x:1001:1001::/home/alice:/bin/bash\n' ;;
  passwd:bob | passwd:1002) printf 'bob:x:1002:1002::/home/bob:/bin/bash\n' ;;
  passwd:nssfail) exit 3 ;;
  *) exit 2 ;;
esac
EOF
  cat >"$bin/sudo" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"${SET_OWNER_SUDO_LOG:?}"
exit 99
EOF
  chmod +x "$bin/getent" "$bin/sudo"

  if [[ $EUID -eq 0 ]]; then
    root_runner=(bash "$REPO_ROOT/install.sh")
  elif [[ $can_unshare -eq 1 ]]; then
    root_runner=(unshare -r bash "$REPO_ROOT/install.sh")
  else
    mkdir -p "$root/sim/lib"
    for sim_file in "${sim_patched[@]}"; do
      # shellcheck disable=SC2016  # literal bash text matched in sed
      sed -e 's/\$EUID -eq 0/\$EUID -ge 0/g' -e 's/\$EUID -ne 0/\$EUID -lt 0/g' \
        "$REPO_ROOT/$sim_file" >"$root/sim/$sim_file"
    done
    for lib_file in "$REPO_ROOT"/lib/*.sh; do
      [[ -e "$root/sim/lib/${lib_file##*/}" ]] || ln -s "$lib_file" "$root/sim/lib/${lib_file##*/}"
    done
    root_runner=(bash "$root/sim/install.sh")
  fi

  run_set_owner() {
    local mode="$1" owner_file="$2"
    shift 2
    : >"$sudo_log"
    : >"$out_f"
    : >"$err_f"
    rc=0
    if [[ "$mode" == root ]]; then
      env -u SHELLOPTS -u SUDO_USER -u SUDO_UID HOME="$root/home" USER=alice \
        PATH="$bin:$STUB_BIN:$PATH" MACHINE_OWNER_FILE="$owner_file" SET_OWNER_SUDO_LOG="$sudo_log" \
        "${root_runner[@]}" "$@" >"$out_f" 2>"$err_f" || rc=$?
    else
      env -u SHELLOPTS -u SUDO_USER -u SUDO_UID HOME="$root/home" USER=alice \
        PATH="$bin:$STUB_BIN:$PATH" MACHINE_OWNER_FILE="$owner_file" SET_OWNER_SUDO_LOG="$sudo_log" \
        bash "$REPO_ROOT/install.sh" "$@" >"$out_f" 2>"$err_f" || rc=$?
    fi
    out="$(<"$out_f")"
    err="$(<"$err_f")"
  }

  # 1. Missing, empty, dash-prefixed, and extra arguments.
  owner="$root/args/etc/lightxdm/owner-uid"
  run_set_owner user "$owner" --set-owner
  if [[ $rc -ne 1 || -n "$out" || "$err" != *"--set-owner requires an account name."* || -e "$root/args" || -s "$sudo_log" ]]; then
    echo "missing arg: rc=$rc out=$out err=$err"
    return 1
  fi
  for bad_arg in "" --dry-run -alice; do
    run_set_owner user "$owner" --set-owner "$bad_arg"
    if [[ $rc -ne 1 || -n "$out" || "$err" != *"--set-owner requires an account name."* || -e "$root/args" || -s "$sudo_log" ]]; then
      echo "bad arg '$bad_arg': rc=$rc out=$out err=$err"
      return 1
    fi
  done
  for bad_arg in "--status" "--no-packages" "--de xfce" "--dry-run --dry-run" "--set-owner bob"; do
    read -r -a extra_argv <<<"$bad_arg"
    run_set_owner user "$owner" --set-owner alice "${extra_argv[@]}"
    if [[ $rc -ne 1 || -n "$out" || "$err" != *"--set-owner takes only the account name and optional --dry-run."* || -e "$root/args" || -s "$sudo_log" ]]; then
      echo "extra flag '$bad_arg': rc=$rc out=$out err=$err"
      return 1
    fi
  done
  run_set_owner user "$owner" --set-owner alice extra
  if [[ $rc -ne 1 || -n "$out" || "$err" != *"Unknown option: extra"* || -e "$root/args" || -s "$sudo_log" ]]; then
    echo "extra positional: rc=$rc out=$out err=$err"
    return 1
  fi

  # 2. Unknown, root (UID 0), numeric-UID accounts, and non-2 getent failures (both --dry-run and live).
  owner="$root/accounts/etc/lightxdm/owner-uid"
  for bad_acct in nonexistent root toor 1001; do
    run_set_owner user "$owner" --set-owner "$bad_acct" --dry-run
    if [[ $rc -ne 1 || -n "$out" || "$err" != *"Choose an existing non-root account for --set-owner."* || -e "$root/accounts" || -s "$sudo_log" ]]; then
      echo "dry-run bad account '$bad_acct': rc=$rc out=$out err=$err"
      return 1
    fi
    run_set_owner root "$owner" --set-owner "$bad_acct"
    if [[ $rc -ne 1 || -n "$out" || "$err" != *"Choose an existing non-root account for --set-owner."* || -e "$root/accounts" || -s "$sudo_log" ]]; then
      echo "live bad account '$bad_acct': rc=$rc out=$out err=$err"
      return 1
    fi
  done
  run_set_owner user "$owner" --set-owner nssfail --dry-run
  if [[ $rc -ne 1 || -n "$out" ||
    "$err" != *"Could not verify account 'nssfail' for --set-owner (getent exited 3)."* ||
    "$err" == *"Choose an existing non-root account"* || -e "$root/accounts" || -s "$sudo_log" ]]; then
    echo "dry-run getent failure 'nssfail': rc=$rc out=$out err=$err"
    return 1
  fi
  run_set_owner root "$owner" --set-owner nssfail
  if [[ $rc -ne 1 || -n "$out" ||
    "$err" != *"Could not verify account 'nssfail' for --set-owner (getent exited 3)."* ||
    "$err" == *"Choose an existing non-root account"* || -e "$root/accounts" || -s "$sudo_log" ]]; then
    echo "live getent failure 'nssfail': rc=$rc out=$out err=$err"
    return 1
  fi

  # 3. --dry-run previews: absent, existing readable, unreadable, corrupt, and unsafe owner-uid.
  owner="$root/preview_absent/etc/lightxdm/owner-uid"
  mkdir -p "$root/preview_absent/etc"
  run_set_owner user "$owner" --set-owner alice --dry-run
  if [[ $rc -ne 0 || "$out" != "Would assign machine login configuration to alice (UID 1001)." ||
    "$err" != *"Machine login owner: unassigned."* || -e "$root/preview_absent/etc/lightxdm" || -s "$sudo_log" ]]; then
    echo "preview absent dir: rc=$rc out=$out err=$err"
    return 1
  fi
  mkdir -p "${owner%/*}"
  chmod 755 "${owner%/*}"
  run_set_owner user "$owner" --dry-run --set-owner alice
  if [[ $rc -ne 0 || "$out" != "Would assign machine login configuration to alice (UID 1001)." ||
    "$err" != *"Machine login owner: unassigned."* || -e "$owner" || -s "$sudo_log" ]]; then
    echo "preview empty dir: rc=$rc out=$out err=$err"
    return 1
  fi

  owner="$root/preview_existing/etc/lightxdm/owner-uid"
  mkdir -p "${owner%/*}"
  chmod 755 "${owner%/*}"
  printf '1001\n' >"$owner"
  chmod 644 "$owner"
  run_set_owner user "$owner" --set-owner bob --dry-run
  if [[ $rc -ne 0 || "$out" != "Would assign machine login configuration to bob (UID 1002)." ||
    "$err" != *"Machine login owner: UID 1001 (alice)."* || "$(<"$owner")" != "1001" || -s "$sudo_log" ]]; then
    echo "preview existing readable: rc=$rc out=$out err=$err"
    return 1
  fi
  printf '1999\n' >"$owner"
  run_set_owner user "$owner" --set-owner bob --dry-run
  if [[ $rc -ne 0 || "$out" != "Would assign machine login configuration to bob (UID 1002)." ||
    "$err" != *"Machine login owner: UID 1999."* || "$err" == *"1999 ("* || -s "$sudo_log" ]]; then
    echo "preview existing unmapped UID: rc=$rc out=$out err=$err"
    return 1
  fi

  if [[ $EUID -ne 0 ]]; then
    owner="$root/preview_unreadable/etc/lightxdm/owner-uid"
    dir="${owner%/*}"
    mkdir -p "$dir"
    chmod 755 "$dir"
    printf '1001\n' >"$owner"
    chmod 000 "$owner"
    run_set_owner user "$owner" --set-owner bob --dry-run
    if [[ $rc -ne 1 || -n "$out" || "$err" != *"Machine login owner: unknown (needs root to inspect $owner)."* ||
      "$err" == *"Permission denied"* || -s "$sudo_log" ]]; then
      echo "preview unreadable file: rc=$rc out=$out err=$err"
      return 1
    fi
    chmod 644 "$owner"
    chmod 000 "$dir"
    run_set_owner user "$owner" --set-owner bob --dry-run
    chmod 755 "$dir"
    if [[ $rc -ne 1 || -n "$out" || "$err" != *"Machine login owner: unknown (needs root to inspect $owner)."* ||
      "$err" == *"Permission denied"* || -s "$sudo_log" ]]; then
      echo "preview unreadable dir: rc=$rc out=$out err=$err"
      return 1
    fi
    rm -rf -- "$dir"
    chmod 000 "$root/preview_unreadable/etc"
    run_set_owner user "$owner" --set-owner bob --dry-run
    chmod 755 "$root/preview_unreadable/etc"
    if [[ $rc -ne 1 || -n "$out" || "$err" != *"Machine login owner: unknown (needs root to inspect $owner)."* ||
      "$err" == *"Permission denied"* || -s "$sudo_log" ]]; then
      echo "preview unsearchable parent dir: rc=$rc out=$out err=$err"
      return 1
    fi
  fi

  owner="$root/preview_corrupt/etc/lightxdm/owner-uid"
  mkdir -p "${owner%/*}"
  chmod 755 "${owner%/*}"
  for corrupt_val in "not-a-uid" "0" $'1001\n1002' ""; do
    if [[ -n "$corrupt_val" ]]; then
      printf '%s\n' "$corrupt_val" >"$owner"
    else
      : >"$owner"
    fi
    chmod 644 "$owner"
    run_set_owner user "$owner" --set-owner bob --dry-run
    if [[ $rc -ne 1 || -n "$out" || "$err" != *"Cannot read a single non-root UID from $owner."* || -s "$sudo_log" ]]; then
      echo "preview corrupt '$corrupt_val': rc=$rc out=$out err=$err"
      return 1
    fi
  done

  owner="$root/preview_unsafe/etc/lightxdm/owner-uid"
  mkdir -p "${owner%/*}"
  chmod 755 "${owner%/*}"
  printf '1001\n' >"$root/preview_unsafe/target"
  ln -s "$root/preview_unsafe/target" "$owner"
  run_set_owner user "$owner" --set-owner bob --dry-run
  if [[ $rc -ne 1 || -n "$out" || "$err" != *"Unsafe machine login owner record $owner."* || -s "$sudo_log" ]]; then
    echo "preview symlink record: rc=$rc out=$out err=$err"
    return 1
  fi
  rm -f "$owner"
  printf '1001\n' >"$owner"
  chmod 666 "$owner"
  run_set_owner user "$owner" --set-owner bob --dry-run
  if [[ $rc -ne 1 || -n "$out" || "$err" != *"Unsafe machine login owner record $owner."* || -s "$sudo_log" ]]; then
    echo "preview world-writable record: rc=$rc out=$out err=$err"
    return 1
  fi
  chmod 644 "$owner"
  STUB_OWNER_PATH_UID=1001 run_set_owner user "$owner" --set-owner bob --dry-run
  if [[ $rc -ne 1 || -n "$out" || "$err" != *"Unsafe machine login owner directory ${owner%/*}."* || -s "$sudo_log" ]]; then
    echo "preview non-root owner dir: rc=$rc out=$out err=$err"
    return 1
  fi

  # 4. Non-root live refusal prints the sudo hint without modifying state.
  if [[ $EUID -ne 0 ]]; then
    owner="$root/nonroot_absent/etc/lightxdm/owner-uid"
    mkdir -p "$root/nonroot_absent/etc"
    run_set_owner user "$owner" --set-owner alice
    if [[ $rc -ne 1 || -n "$out" ||
      "$err" != *"Machine login owner: unassigned."* ||
      "$err" != *"Run sudo $CMD_INSTALL --set-owner alice to assign the machine login configuration."* ||
      -e "$root/nonroot_absent/etc/lightxdm" || -s "$sudo_log" ]]; then
      echo "non-root absent: rc=$rc out=$out err=$err"
      return 1
    fi

    owner="$root/nonroot_existing/etc/lightxdm/owner-uid"
    mkdir -p "${owner%/*}"
    chmod 755 "${owner%/*}"
    printf '1001\n' >"$owner"
    chmod 644 "$owner"
    run_set_owner user "$owner" --set-owner bob
    if [[ $rc -ne 1 || -n "$out" ||
      "$err" != *"Machine login owner: UID 1001 (alice)."* ||
      "$err" != *"Run sudo $CMD_INSTALL --set-owner bob to assign the machine login configuration."* ||
      "$(<"$owner")" != "1001" || -s "$sudo_log" ]]; then
      echo "non-root existing: rc=$rc out=$out err=$err"
      return 1
    fi
  fi

  # 5. Root initial assignment, idempotent reassignment (inode preserved), transfer, and corrupt refusal.
  owner="$root/live/etc/lightxdm/owner-uid"
  dir="${owner%/*}"
  mkdir -p "$root/live/etc"
  old_umask="$(umask)"
  umask 077
  run_set_owner root "$owner" --set-owner alice
  umask "$old_umask"
  temps="$(find "$dir" -maxdepth 1 -name '.owner-uid.*' 2>/dev/null | tr '\n' ' ')"
  if [[ $rc -ne 0 || -n "$out" || ! -f "$owner" || -L "$owner" ||
    "$(<"$owner")" != "1001" ||
    "$(command -p stat -c %a -- "$dir")" != "755" ||
    "$(command -p stat -c %a -- "$owner")" != "644" ||
    "$err" != *"Machine login owner: unassigned."* ||
    "$err" != *"Machine login owner: UID 1001."* ||
    -n "$temps" || -s "$sudo_log" ]]; then
    echo "live initial assign: rc=$rc out=$out err=$err temps=$temps"
    return 1
  fi

  before_inode="$(command -p stat -c %i -- "$owner")"
  run_set_owner root "$owner" --set-owner alice
  after_inode="$(command -p stat -c %i -- "$owner")"
  temps="$(find "$dir" -maxdepth 1 -name '.owner-uid.*' 2>/dev/null | tr '\n' ' ')"
  if [[ $rc -ne 0 || -n "$out" || "$after_inode" != "$before_inode" ||
    "$(<"$owner")" != "1001" || "$(command -p stat -c %a -- "$owner")" != "644" ||
    "$err" != *"Machine login owner: UID 1001 (alice)."* ||
    "$err" != *"Machine login owner: UID 1001."* ||
    -n "$temps" || -s "$sudo_log" ]]; then
    echo "live idempotent alice: rc=$rc inodes=$before_inode/$after_inode out=$out err=$err temps=$temps"
    return 1
  fi

  run_set_owner root "$owner" --set-owner bob
  after_inode="$(command -p stat -c %i -- "$owner")"
  temps="$(find "$dir" -maxdepth 1 -name '.owner-uid.*' 2>/dev/null | tr '\n' ' ')"
  if [[ $rc -ne 0 || -n "$out" || "$after_inode" == "$before_inode" ||
    "$(<"$owner")" != "1002" || "$(command -p stat -c %a -- "$owner")" != "644" ||
    "$err" != *"Machine login owner: UID 1001 (alice)."* ||
    "$err" != *"Machine login owner: UID 1002."* ||
    -n "$temps" || -s "$sudo_log" ]]; then
    echo "live transfer to bob: rc=$rc inodes=$before_inode/$after_inode out=$out err=$err temps=$temps"
    return 1
  fi

  before_inode="$after_inode"
  run_set_owner root "$owner" --set-owner bob
  after_inode="$(command -p stat -c %i -- "$owner")"
  if [[ $rc -ne 0 || -n "$out" || "$after_inode" != "$before_inode" ||
    "$(<"$owner")" != "1002" ||
    "$err" != *"Machine login owner: UID 1002 (bob)."* ||
    "$err" != *"Machine login owner: UID 1002."* || -s "$sudo_log" ]]; then
    echo "live idempotent bob: rc=$rc inodes=$before_inode/$after_inode out=$out err=$err"
    return 1
  fi

  owner="$root/live_corrupt/etc/lightxdm/owner-uid"
  mkdir -p "${owner%/*}"
  chmod 755 "${owner%/*}"
  printf 'corrupt\n' >"$owner"
  chmod 644 "$owner"
  run_set_owner root "$owner" --set-owner alice
  if [[ $rc -ne 1 || -n "$out" ||
    "$err" != *"Cannot read a single non-root UID from $owner."* ||
    "$(<"$owner")" != "corrupt" || -s "$sudo_log" ]]; then
    echo "live corrupt refusal: rc=$rc out=$out err=$err"
    return 1
  fi

  mkdir -p "$root/live_sym/etc" "$root/live_sym/target"
  ln -s "$root/live_sym/target" "$root/live_sym/etc/lightxdm"
  owner="$root/live_sym/etc/lightxdm/owner-uid"
  run_set_owner root "$owner" --set-owner alice
  if [[ $rc -ne 1 || -n "$out" ||
    "$err" != *"Cannot lock the machine login configuration in ${owner%/*}."* ||
    -e "$root/live_sym/target/owner-uid" || -s "$sudo_log" ]]; then
    echo "live symlink dir refusal: rc=$rc out=$out err=$err"
    return 1
  fi
)
if output="$(set_owner_cli_case 2>&1)"; then
  pass "install.sh --set-owner validates args/accounts, refuses non-root with sudo hint, previews owner-uid states, and reassigns idempotently"
else
  fail "install.sh --set-owner standalone CLI checks (output=$output)"
fi

# Non-owner install.sh --autologin and --password-login are refused both before preview/sudo
# (plan_install_owner) and after a deferred claim_install_owner probe finds hidden legacy state.
non_owner_install_login_case() (
  local root="$TMP_DIR/non_owner_install_login"
  local bin="$root/bin" sudo_log="$root/sudo.log" out_f="$root/stdout" err_f="$root/stderr"
  local actor_uid="$((EUID == 0 ? 1002 : EUID))" other_uid=""
  local out="" err="" rc=0 c="" before="" login_before="" flag_set="" want_err=""
  local -a argv=()
  other_uid="$((actor_uid + 1))"

  rm -rf -- "$root"
  mkdir -p "$bin" || return 1
  trap 'chmod -R u+rwx -- "$root" 2>/dev/null || true' EXIT

  cat >"$bin/getent" <<'EOF' || return 1
#!/usr/bin/env bash
case "${1:-}:${2:-}" in
  passwd:testuser | passwd:"$NOIL_ACTOR_UID") printf 'testuser:x:%s:%s::%s:/bin/bash\n' "$NOIL_ACTOR_UID" "$NOIL_ACTOR_UID" "$HOME" ;;
  passwd:owneruser | passwd:"$NOIL_OTHER_UID") printf 'owneruser:x:%s:%s::/home/owneruser:/bin/bash\n' "$NOIL_OTHER_UID" "$NOIL_OTHER_UID" ;;
  *) exit 2 ;;
esac
EOF
  cat >"$bin/sudo" <<'EOF' || return 1
#!/usr/bin/env bash
printf '%s\n' "$*" >>"${NOIL_SUDO_LOG:?}"
if [[ "${1:-}" == -n ]]; then
  shift
fi
if [[ "${1:-}" == -v ]]; then
  exit 0
fi
IFS=: read -r -a priv_files <<<"${NOIL_PRIV_FILES:-}"
locked_files=()
for f in "${priv_files[@]}"; do
  if [[ -n "$f" && -f "$f" && ! -L "$f" && "$(command -p stat -c %a -- "$f")" == 0 ]]; then
    locked_files+=("$f")
    chmod 600 -- "$f"
  fi
done
"$@"
rc=$?
for f in "${locked_files[@]}"; do
  if [[ -f "$f" && ! -L "$f" ]]; then
    chmod 000 -- "$f"
  fi
done
exit "$rc"
EOF
  chmod +x "$bin/getent" "$bin/sudo" || return 1

  run_noil() {
    local dir="$1" pfiles="$2"
    shift 2
    # env stops parsing options at the first NAME=value, so every -u goes before any assignment.
    local -a unset_env=(-u SUDO_UID -u SUDO_USER) set_env=()
    if [[ $EUID -eq 0 ]]; then
      unset_env=()
      set_env=(SUDO_UID="$actor_uid" SUDO_USER=testuser)
    fi
    : >"$sudo_log"
    : >"$out_f"
    : >"$err_f"
    rc=0
    env -u SHELLOPTS "${unset_env[@]}" -u XDG_STATE_HOME -u XDG_CONFIG_HOME -u ZDOTDIR "${set_env[@]}" \
      HOME="$dir/home" USER=testuser PATH="$bin:$STUB_BIN:$PATH" \
      NOIL_ACTOR_UID="$actor_uid" NOIL_OTHER_UID="$other_uid" \
      NOIL_SUDO_LOG="$sudo_log" NOIL_PRIV_FILES="$pfiles" \
      MACHINE_OWNER_FILE="$dir/etc/lightxdm/owner-uid" \
      LOGIN_FILE="$dir/etc/pam.d/login" \
      PAM_KEYRING_STATE="$dir/etc/lightxdm/pam-keyring" \
      PAM_LOGIN_BASE_STATE="$dir/etc/lightxdm/pam-login-base" \
      DM_STATE_FILE="$dir/etc/lightxdm/disabled-display-managers" \
      GNOME_SESSION_TYPE_DEST="$dir/etc/lightxdm/gnome-session-type.conf" \
      AUTOLOGIN_DROPIN_DIR="$dir/getty.d" \
      OVERRIDE_DIR="$dir/getty.d" \
      DISPLAY_MANAGER_LINK="$dir/display-manager.service" \
      POLKIT_RULE="$dir/polkit" \
      SYSTEMD_RUN_DIR="$dir/no-systemd" \
      bash "$REPO_ROOT/install.sh" "$@" >"$out_f" 2>"$err_f" || rc=$?
    out="$(<"$out_f")"
    err="$(<"$err_f")"
  }

  # 1. Machine owned by another user: both --dry-run and live --autologin / --password-login stop at plan check without sudo or writes.
  c="$root/owned_by_other"
  mkdir -p "$c/etc/lightxdm" "$c/etc/pam.d" "$c/getty.d" "$c/home" || return 1
  chmod 755 -- "$c/etc/lightxdm" || return 1
  printf '%s\n' "$other_uid" >"$c/etc/lightxdm/owner-uid" || return 1
  chmod 644 -- "$c/etc/lightxdm/owner-uid" || return 1
  printf '%s\n' '#%PAM-1.0' 'auth       include      system-local-login' 'session    include      system-local-login' \
    >"$c/etc/pam.d/login" || return 1
  cat >"$c/getty.d/lightxdm-autologin.conf" <<'EOF' || return 1
[Service]
ExecStart=
ExecStart=-/usr/bin/agetty --autologin owneruser --noclear %I $TERM
EOF
  printf 'unchanged\n' >"$c/home/sentinel" || return 1
  before="$(sha256sum -- "$c/etc/lightxdm/owner-uid" "$c/etc/pam.d/login" "$c/getty.d/lightxdm-autologin.conf" "$c/home/sentinel")" || return 1
  want_err="=> Machine login owner: UID $other_uid (owneruser). Shared login configuration is skipped for testuser (UID $actor_uid). The requested login change requires the machine login owner."

  for flag_set in \
    "--dry-run --de xfce --no-packages --no-keyring --autologin" \
    "--de xfce --no-packages --no-keyring --autologin" \
    "--dry-run --de xfce --no-packages --password-login" \
    "--de xfce --no-packages --password-login"; do
    read -r -a argv <<<"$flag_set"
    run_noil "$c" "" "${argv[@]}"
    if [[ $rc -ne 1 || -n "$out" || "$err" != "$want_err" || -s "$sudo_log" ||
      -e "$c/home/.bash_profile" || -e "$c/home/.xinitrc" || -e "$c/home/.local" ]] ||
      [[ "$(sha256sum -- "$c/etc/lightxdm/owner-uid" "$c/etc/pam.d/login" "$c/getty.d/lightxdm-autologin.conf" "$c/home/sentinel" 2>/dev/null)" != "$before" ]]; then
      echo "owned_by_other ($flag_set): rc=$rc out=$out err=$err sudo=$(<"$sudo_log")"
      return 1
    fi
  done

  # 2. Each readable legacy artifact alone requires explicit adoption before either login change.
  local legacy_case artifact
  for legacy_case in pam-backup polkit-rule polkit-bak polkit-absent; do
    c="$root/unowned_$legacy_case"
    mkdir -p "$c/etc/lightxdm" "$c/etc/pam.d" "$c/getty.d" "$c/home" || return 1
    chmod 755 -- "$c/etc/lightxdm" || return 1
    write_stock_login "$c/etc/pam.d/login" || return 1
    case "$legacy_case" in
      pam-backup)
        artifact="$c/etc/pam.d/login.lightxdm.bak"
        cp -- "$c/etc/pam.d/login" "$artifact" || return 1
        ;;
      polkit-rule)
        artifact="$c/polkit"
        cp -- "$POLKIT_RULE_SRC" "$artifact" || return 1
        ;;
      polkit-bak | polkit-absent)
        artifact="$c/polkit.lightxdm.${legacy_case#polkit-}"
        : >"$artifact" || return 1
        ;;
    esac
    printf 'unchanged\n' >"$c/home/sentinel" || return 1
    before="$(sha256sum -- "$c/etc/pam.d/login" "$artifact" "$c/home/sentinel")" || return 1

    for flag_set in \
      "--dry-run --de xfce --no-packages --no-keyring --autologin" \
      "--de xfce --no-packages --password-login"; do
      read -r -a argv <<<"$flag_set"
      run_noil "$c" "" "${argv[@]}"
      if [[ $rc -ne 1 || -n "$out" ||
        "$err" != *"Machine login owner: unassigned."* || "$err" != *"--set-owner <user>"* ||
        "$err" != *"Shared login configuration is skipped for testuser (UID $actor_uid). The requested login change requires the machine login owner."* ||
        -s "$sudo_log" || -e "$c/etc/lightxdm/owner-uid" || -e "$c/home/.xinitrc" || -e "$c/home/.local" ]] ||
        [[ "$(sha256sum -- "$c/etc/pam.d/login" "$artifact" "$c/home/sentinel" 2>/dev/null)" != "$before" ]]; then
        echo "$legacy_case ($flag_set): rc=$rc out=$out err=$err sudo=$(<"$sudo_log")"
        return 1
      fi
    done
  done

  # 3. Deferred claim_install_owner failure: root-only (mode-000) LOGIN_FILE hides a legacy managed
  # PAM line until sudo runs, so the post-claim guard must still refuse --autologin and --password-login.
  if [[ $EUID -ne 0 ]]; then
    c="$root/deferred_unowned"
    mkdir -p "$c/etc/lightxdm" "$c/etc/pam.d" "$c/getty.d" "$c/home" || return 1
    chmod 755 -- "$c/etc/lightxdm" || return 1
    printf '%s\n' '#%PAM-1.0' 'auth       include      system-local-login' \
      'auth       optional   pam_gnome_keyring.so' 'session    include      system-local-login' \
      >"$c/etc/pam.d/login" || return 1
    login_before="$(sha256sum -- "$c/etc/pam.d/login")" || return 1
    chmod 000 -- "$c/etc/pam.d/login" || return 1
    printf 'unchanged\n' >"$c/home/sentinel" || return 1

    for flag_set in \
      "--de xfce --no-packages --no-keyring --autologin" \
      "--de xfce --no-packages --password-login"; do
      read -r -a argv <<<"$flag_set"
      run_noil "$c" "$c/etc/pam.d/login" "${argv[@]}"
      if [[ $rc -ne 1 || -n "$out" || ! -s "$sudo_log" ||
        "$err" != *"Machine login owner: unassigned."* ||
        "$err" != *"Shared login configuration is skipped for testuser (UID $actor_uid). The requested login change requires the machine login owner."* ||
        -e "$c/etc/lightxdm/owner-uid" || -e "$c/getty.d/lightxdm-autologin.conf" ||
        -e "$c/home/.bash_profile" || -e "$c/home/.xinitrc" || -e "$c/home/.local" ||
        "$(<"$c/home/sentinel")" != unchanged ]]; then
        chmod 644 -- "$c/etc/pam.d/login"
        echo "deferred_unowned ($flag_set): rc=$rc out=$out err=$err sudo=$(<"$sudo_log")"
        return 1
      fi
    done
    chmod 644 -- "$c/etc/pam.d/login" || return 1
    if [[ "$(sha256sum -- "$c/etc/pam.d/login" 2>/dev/null)" != "$login_before" ]]; then
      echo "deferred_unowned: LOGIN_FILE changed"
      return 1
    fi
  fi
)
if output="$(non_owner_install_login_case 2>&1)"; then
  pass "install.sh refuses --autologin and --password-login for non-owners before preview/sudo and after deferred claim failure without modifying files"
else
  fail "install.sh non-owner --autologin / --password-login guard (output=$output)"
fi

# Built-in --pam-only --de <id> --no-keyring does not require HOME or install-choices,
# whereas omitting --no-keyring or targeting a custom desktop still refuses unset/missing HOME.
pam_only_no_keyring_home_case() (
  local root="$TMP_DIR/pam_only_no_keyring_home"
  local bin="$root/bin" owner_dir="$root/etc/lightxdm" owner_file="$root/etc/lightxdm/owner-uid"
  local login_file="$root/etc/pam.d/login" gnome_conf="$root/etc/lightxdm/gnome-session-type.conf"
  local missing_home="$root/missing_home" sym_target="$root/sym_state_target" sym_state="$root/sym_state"
  local sudo_log="$root/sudo.log" out_f="$root/stdout" err_f="$root/stderr"
  local actor_uid="$((EUID == 0 ? 1000 : EUID))"
  local out="" err="" rc=0 home_mode="" de="" want_home=""

  rm -rf -- "$root"
  mkdir -p "$bin" "$owner_dir" "$root/etc/pam.d" "$sym_target" || return 1
  chmod 755 -- "$owner_dir" || return 1
  printf '%s\n' "$actor_uid" >"$owner_file" || return 1
  chmod 644 -- "$owner_file" || return 1
  ln -s "$sym_target" "$sym_state" || return 1

  cat >"$root/stock_login" <<'EOF' || return 1
#%PAM-1.0

auth       requisite    pam_nologin.so
auth       include      system-local-login
account    include      system-local-login
session    include      system-local-login
password   include      system-local-login
EOF
  cp -- "$root/stock_login" "$login_file" || return 1

  cat >"$bin/sudo" <<'EOF' || return 1
#!/usr/bin/env bash
printf '%s\n' "$*" >>"${PONK_SUDO_LOG:?}"
if [[ "${1:-}" == -n ]]; then
  shift
fi
if [[ "${1:-}" == -v ]]; then
  exit 0
fi
exec "$@"
EOF
  chmod +x "$bin/sudo" || return 1

  run_ponk() {
    local mode="$1"
    shift
    # env stops parsing options at the first NAME=value, so every -u goes before any assignment.
    local -a unset_env=(-u SUDO_UID -u SUDO_USER) set_env=()
    if [[ $EUID -eq 0 ]]; then
      unset_env=()
      set_env=(SUDO_UID="$actor_uid" SUDO_USER=testuser)
    fi
    case "$mode" in
      unset) unset_env+=(-u HOME -u XDG_STATE_HOME) ;;
      missing) unset_env+=(-u XDG_STATE_HOME) set_env+=(HOME="$missing_home") ;;
      unset-sym-xdg) unset_env+=(-u HOME) set_env+=(XDG_STATE_HOME="$sym_state") ;;
    esac
    : >"$sudo_log"
    : >"$out_f"
    : >"$err_f"
    rc=0
    env -u SHELLOPTS "${unset_env[@]}" -u XDG_CONFIG_HOME -u ZDOTDIR "${set_env[@]}" \
      USER=testuser PATH="$bin:$STUB_BIN:$PATH" \
      PONK_SUDO_LOG="$sudo_log" \
      MACHINE_OWNER_FILE="$owner_file" \
      LOGIN_FILE="$login_file" \
      PAM_KEYRING_STATE="$owner_dir/pam-keyring" \
      PAM_LOGIN_BASE_STATE="$owner_dir/pam-login-base" \
      DM_STATE_FILE="$owner_dir/disabled-display-managers" \
      GNOME_SESSION_TYPE_DEST="$gnome_conf" \
      AUTOLOGIN_DROPIN_DIR="$root/getty.d" \
      OVERRIDE_DIR="$root/getty.d" \
      DISPLAY_MANAGER_LINK="$root/display-manager.service" \
      POLKIT_RULE="$root/polkit" \
      bash "$REPO_ROOT/install.sh" "$@" >"$out_f" 2>"$err_f" || rc=$?
    out="$(<"$out_f")"
    err="$(<"$err_f")"
  }

  # 1. Built-in --pam-only --de <id> --no-keyring --dry-run succeeds with unset HOME, missing HOME,
  # and unset HOME + symlinked XDG_STATE_HOME without invoking sudo or creating any directory.
  for de in gnome xfce; do
    for home_mode in unset missing unset-sym-xdg; do
      run_ponk "$home_mode" --pam-only --de "$de" --no-keyring --dry-run
      if [[ $rc -ne 0 || -n "$err" || -s "$sudo_log" ||
        "$out" != *"Desktop: $de (--pam-only:"* ||
        "$out" != *"PAM keyring: skipped (--no-keyring)"* ||
        ( "$de" == gnome && "$out" != *"# lightXDM: GNOME on TTY1 needs a wayland session type"* ) ||
        ( "$de" == xfce && "$out" != *"no GNOME configuration to remove"* ) ||
        -e "$missing_home" || -e "$sym_target/lightxdm" ]] ||
        ! cmp -s -- "$login_file" "$root/stock_login"; then
        echo "dry-run $de ($home_mode): rc=$rc out=$out err=$err sudo=$(<"$sudo_log")"
        return 1
      fi
    done
  done

  # 2. Live built-in --pam-only --de <id> --no-keyring applies and removes GNOME PAM with unset/missing HOME.
  if [[ $EUID -ne 0 ]]; then
    run_ponk unset --pam-only --de gnome --no-keyring
    if [[ $rc -ne 0 || -n "$out" || ! -s "$sudo_log" ||
      "$err" != *"Skipping keyring PAM configuration (--no-keyring)."* ||
      "$err" != *"Configured GNOME session type in $login_file for gnome."* ||
      "$err" != *"Done (--pam-only):"* || "$err" == *"Refusing unsafe home directory"* ||
      ! -f "$gnome_conf" || -e "$missing_home" ]] ||
      ! grep -Fq -- '# lightXDM: GNOME on TTY1 needs a wayland session type' "$login_file" ||
      grep -Eq 'pam_(gnome_keyring|kwallet5)\.so' "$login_file" ||
      ! cmp -s -- "${login_file}.lightxdm.bak" "$root/stock_login"; then
      echo "live gnome unset HOME: rc=$rc out=$out err=$err"
      return 1
    fi

    run_ponk missing --pam-only --de xfce --no-keyring
    if [[ $rc -ne 0 || -n "$out" || ! -s "$sudo_log" ||
      "$err" != *"Skipping keyring PAM configuration (--no-keyring)."* ||
      "$err" != *"Done (--pam-only):"* || "$err" == *"Refusing unsafe home directory"* ||
      -e "$gnome_conf" || -e "$missing_home" ]] ||
      grep -Fq -- '# lightXDM: GNOME on TTY1 needs a wayland session type' "$login_file"; then
      echo "live xfce missing HOME: rc=$rc out=$out err=$err"
      return 1
    fi

    cp -- "$root/stock_login" "$login_file" || return 1
    rm -f -- "${login_file}.lightxdm.bak" "$gnome_conf"
  fi

  # 3. Controls: omitting --no-keyring or targeting a custom DE still refuses unset/missing HOME.
  for home_mode in unset missing; do
    want_home="<unset>"
    [[ "$home_mode" == unset ]] || want_home="$missing_home"

    run_ponk "$home_mode" --pam-only --de gnome --dry-run
    if [[ $rc -ne 1 || -n "$out" || "$err" != "=> Refusing unsafe home directory: $want_home" ||
      -s "$sudo_log" || -e "$missing_home" ]] ||
      ! cmp -s -- "$login_file" "$root/stock_login"; then
      echo "control keyring enabled ($home_mode): rc=$rc out=$out err=$err"
      return 1
    fi

    run_ponk "$home_mode" --pam-only --de sway --no-keyring --dry-run
    if [[ $rc -ne 1 || -n "$out" || "$err" != "=> Refusing unsafe home directory: $want_home" ||
      -s "$sudo_log" || -e "$missing_home" ]] ||
      ! cmp -s -- "$login_file" "$root/stock_login"; then
      echo "control custom DE ($home_mode): rc=$rc out=$out err=$err"
      return 1
    fi
  done
)
if output="$(pam_only_no_keyring_home_case 2>&1)"; then
  pass "install.sh --pam-only --de <builtin> --no-keyring works with unset or missing HOME while keyring/custom-DE runs still refuse it"
else
  fail "install.sh --pam-only --no-keyring with unset/missing HOME (output=$output)"
fi

# --update refuses while install-pending (update=0) names a different desktop than install-choices,
# without invoking sudo or touching dotfiles; same desktop, update=1, and symlinks are not refused,
# and a successful install.sh --de <saved> clears the marker so --update and --doctor pass again.
update_install_pending_case() (
  local root="$TMP_DIR/update_install_pending"
  local home="$root/home" state="$root/state" bin="$root/bin" etc="$root/etc"
  local sudo_log="$root/sudo.log" owner_file="$etc/lightxdm/owner-uid" dry_owner_file="$etc/lightxdm/self-owner-uid"
  local choices="$state/lightxdm/install-choices" pending="$state/lightxdm/install-pending"
  local rc out xinit_before want_refusal
  mkdir -p "$home" "$state/lightxdm" "$bin" "$etc/pam.d" "$etc/lightxdm" "$root/dm" "$root/getty.d"
  chmod 755 "$etc/lightxdm"
  cat >"$bin/sudo" <<EOF
#!/usr/bin/env bash
echo "sudo \$*" >>"$sudo_log"
exec "\$@"
EOF
  cat >"$bin/getent" <<'EOF'
#!/usr/bin/env bash
printf '%s:x:1000:1000::%s:/bin/bash\n' "${2:-testuser}" "$HOME"
EOF
  printf '#!/usr/bin/env bash\nexit 0\n' >"$bin/startx"
  printf '#!/usr/bin/env bash\nexit 0\n' >"$bin/startxfce4"
  printf '#!/usr/bin/env bash\nexit 0\n' >"$bin/xfce4-session"
  printf '#!/usr/bin/env bash\nexit 0\n' >"$bin/i3"
  printf '#!/usr/bin/env bash\nexit 0\n' >"$bin/sway"
  chmod +x "$bin"/{sudo,getent,startx,startxfce4,xfce4-session,i3,sway}
  printf '#%%PAM-1.0\nauth include system-local-login\nsession include system-local-login\n' >"$etc/pam.d/login"
  printf '%s\n' "$((EUID + 2000))" >"$owner_file"
  printf '%s\n' "$((EUID == 0 ? 1000 : EUID))" >"$dry_owner_file"
  chmod 644 "$dry_owner_file"

  printf 'de=xfce\nno_packages=1\nno_keyring=1\n' >"$choices"
  cp "$REPO_ROOT/dotfiles/.xinitrc-i3" "$home/.xinitrc"
  cp "$REPO_ROOT/dotfiles/.bash_profile" "$home/.bash_profile"
  chmod 755 "$home/.xinitrc"
  xinit_before="$(sha256sum <"$home/.xinitrc")"

  run_uip() {
    : >"$sudo_log"
    rc=0
    out="$(
      env -u SHELLOPTS -u SUDO_USER -u SUDO_UID -u XDG_CONFIG_HOME -u ZDOTDIR -u XDG_RUNTIME_DIR \
        HOME="$home" XDG_STATE_HOME="$state" USER=testuser PATH="$bin:$STUB_BIN:$PATH" \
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

  check_keep_dry_run() {
    local label="$1" refusal="$2" saved_de="$3" expect_no_pkg="$4" expect_no_kr="$5" expect_pam="${6:-}"
    local prefix=", or keep de=${saved_de}: " keep_cmd="" keep_flags="" dry_out="" dry_rc=0
    local -a keep_argv=() actor_env=(-u SUDO_USER -u SUDO_UID)
    if [[ $EUID -eq 0 ]]; then
      actor_env=(SUDO_USER=testuser SUDO_UID=1000)
    fi
    if [[ "$refusal" != *"$prefix"* ]]; then
      echo "$label: missing keep prefix in refusal: $refusal"
      return 1
    fi
    keep_cmd="${refusal#*"$prefix"}"
    if [[ "$keep_cmd" != "$CMD_INSTALL "* ]]; then
      echo "$label: unexpected keep command: $keep_cmd"
      return 1
    fi
    keep_flags="${keep_cmd#"$CMD_INSTALL "}"
    read -r -a keep_argv <<<"$keep_flags"
    : >"$sudo_log"
    dry_out="$(
      env -u SHELLOPTS -u XDG_CONFIG_HOME -u ZDOTDIR -u XDG_RUNTIME_DIR "${actor_env[@]}" \
        HOME="$home" XDG_STATE_HOME="$state" USER=testuser PATH="$bin:$STUB_BIN:$PATH" \
        MACHINE_OWNER_FILE="$dry_owner_file" \
        LOGIN_FILE="$etc/pam.d/login" \
        PAM_KEYRING_STATE="$etc/lightxdm/pam-keyring" \
        PAM_LOGIN_BASE_STATE="$etc/lightxdm/pam-login-base" \
        GNOME_SESSION_TYPE_DEST="$etc/lightxdm/gnome-session-type.conf" \
        DM_STATE_FILE="$etc/lightxdm/disabled-display-managers" \
        DISPLAY_MANAGER_LINK="$root/dm/display-manager.service" \
        AUTOLOGIN_DROPIN_DIR="$root/getty.d" \
        bash "$REPO_ROOT/install.sh" "${keep_argv[@]}" --dry-run 2>&1
    )" || dry_rc=$?
    if [[ $dry_rc -ne 0 || -s "$sudo_log" ||
      "$(sha256sum <"$home/.xinitrc")" != "$xinit_before" || ! -f "$pending" ]]; then
      echo "$label: keep --dry-run failed (rc=$dry_rc, sudo=$(cat "$sudo_log"), out=$dry_out)"
      return 1
    fi
    if [[ $expect_no_pkg -eq 1 ]]; then
      if [[ "$dry_out" != *"Packages: skipped (--no-packages)"* ]]; then
        echo "$label: expected skipped packages preview (out=$dry_out)"
        return 1
      fi
    elif [[ "$dry_out" == *"Packages: skipped (--no-packages)"* || "$dry_out" != *$'\n'"Packages:"$'\n'* ]]; then
      echo "$label: expected package installation preview (out=$dry_out)"
      return 1
    fi
    if [[ $expect_no_kr -eq 1 ]]; then
      if [[ "$dry_out" != *"PAM keyring: skipped (--no-keyring)"* ]]; then
        echo "$label: expected skipped keyring preview (out=$dry_out)"
        return 1
      fi
    else
      if [[ "$dry_out" == *"PAM keyring: skipped (--no-keyring)"* ]]; then
        echo "$label: unexpected skipped keyring preview (out=$dry_out)"
        return 1
      fi
      if [[ -n "$expect_pam" && "$dry_out" != *"$expect_pam"* ]]; then
        echo "$label: expected $expect_pam in preview (out=$dry_out)"
        return 1
      fi
    fi
  }

  # 1. Pending de=i3 (update=0) vs saved de=xfce (no_packages=1, no_keyring=1): --update and --update --dry-run refuse naming both remedies without sudo or dotfile edits, and keep keeps both saved flags.
  want_refusal="=> An install for de=i3 did not finish (saved install choices are still for de=xfce); refusing --update so it does not overwrite it. Finish it: $CMD_INSTALL --de i3, or keep de=xfce: $CMD_INSTALL --de xfce --no-packages --no-keyring"
  printf 'de=i3\nupdate=0\nstarted=1700000000\n' >"$pending"
  local flag_set
  for flag_set in "--update" "--update --dry-run"; do
    local -a argv=()
    read -r -a argv <<<"$flag_set"
    if [[ $EUID -eq 0 && "$flag_set" == "--update" ]]; then
      continue
    fi
    run_uip "${argv[@]}"
    if [[ $rc -ne 1 || -s "$sudo_log" || "$out" != "$want_refusal" ||
      "$(sha256sum <"$home/.xinitrc")" != "$xinit_before" || ! -f "$pending" ]]; then
      echo "expected refusal for '$flag_set' (rc=$rc, sudo=$(cat "$sudo_log"), out=$out)"
      return 1
    fi
  done
  check_keep_dry_run "xfce-no-pkg-no-kr" "$out" xfce 1 1 || return 1

  # 1b. With no install-choices, --update keeps the missing-choices error unchanged.
  mv -- "$choices" "$root/choices.saved"
  run_uip --update --dry-run
  mv -- "$root/choices.saved" "$choices"
  if [[ $rc -ne 1 || -s "$sudo_log" ||
    "$out" != "=> No saved install choices in $choices; run $CMD_INSTALL with your options first." ]]; then
    echo "no-choices refusal changed (rc=$rc, sudo=$(cat "$sudo_log"), out=$out)"
    return 1
  fi

  # 1c. Pending custom de=sway (update=0) vs saved de=xfce (no_packages=1, no_keyring=1): finish keeps install_de_command for sway, keep preserves xfce's saved flags.
  want_refusal="=> An install for de=sway did not finish (saved install choices are still for de=xfce); refusing --update so it does not overwrite it. Finish it: $CMD_INSTALL --no-packages --de sway, or keep de=xfce: $CMD_INSTALL --de xfce --no-packages --no-keyring"
  printf 'de=sway\nupdate=0\nstarted=1700000000\n' >"$pending"
  for flag_set in "--update" "--update --dry-run"; do
    local -a argv=()
    read -r -a argv <<<"$flag_set"
    if [[ $EUID -eq 0 && "$flag_set" == "--update" ]]; then
      continue
    fi
    run_uip "${argv[@]}"
    if [[ $rc -ne 1 || -s "$sudo_log" || "$out" != "$want_refusal" ||
      "$(sha256sum <"$home/.xinitrc")" != "$xinit_before" || ! -f "$pending" ]]; then
      echo "expected custom-pending refusal for '$flag_set' (rc=$rc, sudo=$(cat "$sudo_log"), out=$out)"
      return 1
    fi
  done

  # 1d. Saved custom de=sway (no_packages=1, no_keyring=1) vs built-in pending de=i3 (update=0): keep preserves sway's saved flags in saved_install_args order.
  mkdir -p "$home/.config/lightxdm"
  printf '#!/usr/bin/env bash\nexec sway\n' >"$home/.config/lightxdm/.wayland-session-sway"
  printf 'de=sway\nno_packages=1\nno_keyring=1\n' >"$choices"
  printf 'de=i3\nupdate=0\nstarted=1700000000\n' >"$pending"
  want_refusal="=> An install for de=i3 did not finish (saved install choices are still for de=sway); refusing --update so it does not overwrite it. Finish it: $CMD_INSTALL --de i3, or keep de=sway: $CMD_INSTALL --de sway --no-packages --no-keyring"
  for flag_set in "--update" "--update --dry-run"; do
    local -a argv=()
    read -r -a argv <<<"$flag_set"
    if [[ $EUID -eq 0 && "$flag_set" == "--update" ]]; then
      continue
    fi
    run_uip "${argv[@]}"
    if [[ $rc -ne 1 || -s "$sudo_log" || "$out" != "$want_refusal" ||
      "$(sha256sum <"$home/.xinitrc")" != "$xinit_before" || ! -f "$pending" ]]; then
      echo "expected custom-saved refusal for '$flag_set' (rc=$rc, sudo=$(cat "$sudo_log"), out=$out)"
      return 1
    fi
  done
  check_keep_dry_run "sway-no-pkg-no-kr" "$out" sway 1 1 || return 1

  # 1e. Saved built-in de=xfce with no flags keeps the exact unchanged string and previews packages + PAM keyring.
  printf 'de=xfce\n' >"$choices"
  printf 'de=i3\nupdate=0\nstarted=1700000000\n' >"$pending"
  want_refusal="=> An install for de=i3 did not finish (saved install choices are still for de=xfce); refusing --update so it does not overwrite it. Finish it: $CMD_INSTALL --de i3, or keep de=xfce: $CMD_INSTALL --de xfce"
  for flag_set in "--update" "--update --dry-run"; do
    local -a argv=()
    read -r -a argv <<<"$flag_set"
    if [[ $EUID -eq 0 && "$flag_set" == "--update" ]]; then
      continue
    fi
    run_uip "${argv[@]}"
    if [[ $rc -ne 1 || -s "$sudo_log" || "$out" != "$want_refusal" ||
      "$(sha256sum <"$home/.xinitrc")" != "$xinit_before" || ! -f "$pending" ]]; then
      echo "expected no-flags refusal for '$flag_set' (rc=$rc, sudo=$(cat "$sudo_log"), out=$out)"
      return 1
    fi
  done
  check_keep_dry_run "xfce-no-flags" "$out" xfce 0 0 pam_gnome_keyring.so || return 1

  # 1f. Saved custom de=sway with keyring=kwallet (with or without explicit no_packages=1) adds --no-packages and keeps --keyring kwallet.
  local sway_choices=""
  for sway_choices in $'de=sway\nkeyring=kwallet\n' $'de=sway\nno_packages=1\nkeyring=kwallet\n'; do
    printf '%s' "$sway_choices" >"$choices"
    printf 'de=i3\nupdate=0\nstarted=1700000000\n' >"$pending"
    want_refusal="=> An install for de=i3 did not finish (saved install choices are still for de=sway); refusing --update so it does not overwrite it. Finish it: $CMD_INSTALL --de i3, or keep de=sway: $CMD_INSTALL --de sway --no-packages --keyring kwallet"
    for flag_set in "--update" "--update --dry-run"; do
      local -a argv=()
      read -r -a argv <<<"$flag_set"
      if [[ $EUID -eq 0 && "$flag_set" == "--update" ]]; then
        continue
      fi
      run_uip "${argv[@]}"
      if [[ $rc -ne 1 || -s "$sudo_log" || "$out" != "$want_refusal" ||
        "$(sha256sum <"$home/.xinitrc")" != "$xinit_before" || ! -f "$pending" ]]; then
        echo "expected custom-kwallet refusal for '$flag_set' (rc=$rc, sudo=$(cat "$sudo_log"), out=$out)"
        return 1
      fi
    done
    check_keep_dry_run "sway-kwallet" "$out" sway 1 0 pam_kwallet5.so || return 1
  done
  rm -f -- "$home/.config/lightxdm/.wayland-session-sway"
  printf 'de=xfce\nno_packages=1\nno_keyring=1\n' >"$choices"

  # 2. Pending update=1 (even with another de) and symlinked marker are not refused by --update.
  printf 'de=i3\nupdate=1\nstarted=1700000001\n' >"$pending"
  run_uip --update --dry-run
  if [[ $rc -ne 0 || -s "$sudo_log" ]]; then
    echo "update=1 pending marker was unexpectedly refused (rc=$rc, out=$out)"
    return 1
  fi

  printf 'de=i3\nupdate=0\nstarted=1700000002\n' >"$root/outside_pending"
  rm -f -- "$pending"
  ln -s "$root/outside_pending" "$pending"
  run_uip --update --dry-run
  if [[ $rc -ne 0 || -s "$sudo_log" ]]; then
    echo "symlinked pending marker was unexpectedly refused (rc=$rc, out=$out)"
    return 1
  fi
  rm -f -- "$pending"

  # 3. Pending same desktop (de=xfce, update=0) and unfinished update (de=xfce, update=1) are allowed and cleared on live --update.
  cp "$REPO_ROOT/dotfiles/.xinitrc-xfce" "$home/.xinitrc"
  chmod 755 "$home/.xinitrc"
  local upd_flag
  for upd_flag in 0 1; do
    printf 'de=xfce\nupdate=%s\nstarted=1700000003\n' "$upd_flag" >"$pending"
    run_uip --update --dry-run
    if [[ $rc -ne 0 || -s "$sudo_log" ]]; then
      echo "same-de update=$upd_flag dry-run failed (rc=$rc, out=$out)"
      return 1
    fi
    if [[ $EUID -ne 0 ]]; then
      run_uip --update
      if [[ $rc -ne 0 || -e "$pending" ]]; then
        echo "same-de update=$upd_flag live --update failed or left marker (rc=$rc, out=$out)"
        return 1
      fi
    fi
  done

  # 4. With pending de=i3 vs saved de=xfce, a successful install.sh --de xfce clears the marker
  # so --update and --doctor pass again.
  if [[ $EUID -ne 0 ]]; then
    printf 'de=xfce\nno_packages=1\nno_keyring=1\n' >"$choices"
    cp "$REPO_ROOT/dotfiles/.xinitrc-i3" "$home/.xinitrc"
    chmod 755 "$home/.xinitrc"
    printf 'de=i3\nupdate=0\nstarted=1700000004\n' >"$pending"
    run_uip --de xfce
    if [[ $rc -ne 0 || -s "$sudo_log" || -e "$pending" ]] ||
      ! grep -Fxq 'de=xfce' "$choices"; then
      echo "install.sh --de xfce did not clear pending marker (rc=$rc, sudo=$(cat "$sudo_log"), out=$out)"
      return 1
    fi
    run_uip --update --dry-run
    if [[ $rc -ne 0 || -s "$sudo_log" ]]; then
      echo "--update --dry-run failed after --de xfce cleared marker (rc=$rc, out=$out)"
      return 1
    fi
    run_uip --update
    if [[ $rc -ne 0 || -s "$sudo_log" || -e "$pending" ]]; then
      echo "--update failed after --de xfce cleared marker (rc=$rc, out=$out)"
      return 1
    fi
    run_uip --doctor
    if [[ $rc -ne 0 || -s "$sudo_log" || "$out" == *"Install state:"* || "$out" != *"Doctor: PASS"* ]]; then
      echo "--doctor failed after --de xfce cleared marker (rc=$rc, out=$out)"
      return 1
    fi
  fi

  # 5. Running the named custom-id command (--no-packages --de sway) is not refused with
  # "Custom sessions need --no-packages" and clears the pending marker on a live run.
  mkdir -p "$home/.config/lightxdm"
  printf '#!/usr/bin/env bash\nexec sway\n' >"$home/.config/lightxdm/.wayland-session-sway"
  printf 'de=xfce\nno_packages=1\nno_keyring=1\n' >"$choices"
  printf 'de=sway\nupdate=0\nstarted=1700000005\n' >"$pending"
  run_uip --no-packages --de sway --dry-run
  if [[ $rc -ne 0 || -s "$sudo_log" || "$out" == *"Custom sessions need --no-packages"* ]]; then
    echo "--no-packages --de sway --dry-run failed (rc=$rc, sudo=$(cat "$sudo_log"), out=$out)"
    return 1
  fi
  if [[ $EUID -ne 0 ]]; then
    run_uip --no-packages --de sway
    if [[ $rc -ne 0 || -s "$sudo_log" || -e "$pending" || "$out" == *"Custom sessions need --no-packages"* ]] ||
      ! grep -Fxq 'de=sway' "$choices"; then
      echo "--no-packages --de sway did not clear pending marker (rc=$rc, sudo=$(cat "$sudo_log"), out=$out)"
      return 1
    fi
    run_uip --update --dry-run
    if [[ $rc -ne 0 || -s "$sudo_log" ]]; then
      echo "--update --dry-run failed after --no-packages --de sway cleared marker (rc=$rc, out=$out)"
      return 1
    fi
    run_uip --update
    if [[ $rc -ne 0 || -s "$sudo_log" || -e "$pending" ]]; then
      echo "--update failed after --no-packages --de sway cleared marker (rc=$rc, out=$out)"
      return 1
    fi
    run_uip --doctor
    if [[ $rc -ne 0 || -s "$sudo_log" || "$out" == *"Install state:"* || "$out" != *"Doctor: PASS"* ]]; then
      echo "--doctor failed after --no-packages --de sway cleared marker (rc=$rc, out=$out)"
      return 1
    fi
  fi
)
if uip_out="$(update_install_pending_case 2>&1)"; then
  pass "install.sh --update refuses a pending different desktop naming both remedies without sudo or dotfile changes, allows same-desktop/update=1 markers, and passes with --doctor after install.sh --de <saved> clears the marker"
else
  fail "install.sh --update install-pending: $uip_out"
fi
rm -rf "$TMP_DIR/update_install_pending"

# Shared-login --update summaries reflect the retained TTY1 launcher when the managed Bash hook is in use,
# keep explicit X11 installs moving ~/.wayland-session aside, ignore executable directories as launchers,
# preserve home-only/ambiguous/paused/non-bash/custom-hook wording, and report the update phase before
# pending-file review (--dotfile-updates).
update_launcher_summary_case() (
  local root="$TMP_DIR/update_launcher_summary"
  local base_bin="$root/base_bin" startx_bin="$root/startx_bin" etc="$root/etc"
  local dm_dir="$root/dm" getty_dir="$root/getty.d" owner_file="$etc/lightxdm/owner-uid"
  local other_owner_file="$etc/lightxdm/other-owner-uid"
  local tool="" tool_path="" rc=0 out=""
  mkdir -p "$base_bin" "$startx_bin" "$etc/pam.d" "$etc/lightxdm" "$dm_dir" "$getty_dir"
  chmod 755 "$etc/lightxdm"

  for tool in awk basename bash cat chmod chown cp cut date diff dirname env find flock grep head \
    install ln mkdir mktemp mv readlink realpath rm sed sha256sum sort tail touch tr uname wc; do
    tool_path="$(command -v "$tool" 2>/dev/null || true)"
    [[ -n "$tool_path" ]] || continue
    ln -sf -- "$tool_path" "$base_bin/$tool"
  done
  cp -- "$STUB_BIN/stat" "$base_bin/stat"

  cat >"$base_bin/sudo" <<'EOF'
#!/usr/bin/env bash
while [[ $# -gt 0 ]]; do
  case "$1" in
    -v | -n) shift ;;
    *) break ;;
  esac
done
[[ $# -gt 0 ]] || exit 0
exec "$@"
EOF
  cat >"$base_bin/getent" <<'EOF'
#!/usr/bin/env bash
printf '%s:x:1000:1000::%s:%s\n' "${2:-testuser}" "$HOME" "${STUB_LOGIN_SHELL:-/bin/bash}"
EOF
  cat >"$base_bin/id" <<'EOF'
#!/usr/bin/env bash
case "${1:-}" in
  -un) echo "${USER:-testuser}" ;;
  -gn) echo "users" ;;
  -nG) echo "users wheel" ;;
  *) echo "1000" ;;
esac
EOF
  cat >"$base_bin/chage" <<'EOF'
#!/usr/bin/env bash
echo "Account expires : never"
EOF
  cat >"$base_bin/pacman" <<'EOF'
#!/usr/bin/env bash
case "${1:-}" in
  -T) exit 0 ;;
  -Qqo | -Qii) exit 1 ;;
esac
exit 0
EOF
  cat >"$base_bin/systemctl" <<'EOF'
#!/usr/bin/env bash
if [[ "${1:-}" == is-enabled && "${2:-}" == getty@tty1.service ]]; then
  echo enabled
  exit 0
fi
if [[ "${1:-}" == is-enabled ]]; then
  echo disabled
  exit 1
fi
exit 0
EOF
  cat >"$base_bin/journalctl" <<'EOF'
#!/usr/bin/env bash
exit 0
EOF
  cat >"$base_bin/homectl" <<'EOF'
#!/usr/bin/env bash
exit 1
EOF
  printf '#!/usr/bin/env bash\nexit 0\n' >"$base_bin/i3"
  printf '#!/usr/bin/env bash\nexit 0\n' >"$base_bin/startxfce4"
  printf '#!/usr/bin/env bash\nexit 0\n' >"$startx_bin/startx"
  chmod +x "$base_bin"/{sudo,getent,id,chage,pacman,systemctl,journalctl,homectl,i3,startxfce4} "$startx_bin/startx"

  printf '#%%PAM-1.0\nauth include system-local-login\nsession include system-local-login\n' >"$etc/pam.d/login"
  printf '%s\n' "$EUID" >"$owner_file"
  printf '%s\n' "$((EUID + 2000))" >"$other_owner_file"
  chmod 644 "$owner_file" "$other_owner_file"

  run_uls() {
    local h="$1" xdg_cfg="$2" state="$3" run_path="$4" own="$5" login_sh="$6"
    shift 6
    rc=0
    out="$(
      env -u SHELLOPTS -u SUDO_USER -u SUDO_UID -u ZDOTDIR -u XDG_RUNTIME_DIR -u XDG_DATA_HOME \
        HOME="$h" XDG_CONFIG_HOME="$xdg_cfg" XDG_STATE_HOME="$state" USER=testuser \
        PATH="$run_path" STUB_LOGIN_SHELL="$login_sh" \
        SESSION_ROOT="$SESSION_ROOT" \
        MACHINE_OWNER_FILE="$own" \
        LOGIN_FILE="$etc/pam.d/login" \
        PAM_KEYRING_STATE="$etc/lightxdm/pam-keyring" \
        PAM_LOGIN_BASE_STATE="$etc/lightxdm/pam-login-base" \
        GNOME_SESSION_TYPE_DEST="$etc/lightxdm/gnome-session-type.conf" \
        DM_STATE_FILE="$etc/lightxdm/disabled-display-managers" \
        DISPLAY_MANAGER_LINK="$dm_dir/display-manager.service" \
        AUTOLOGIN_DROPIN_DIR="$getty_dir" \
        OVERRIDE_DIR="$getty_dir" \
        bash "$REPO_ROOT/install.sh" "$@" </dev/null 2>&1
    )" || rc=$?
  }

  local with_startx="$startx_bin:$base_bin"

  # 1. Shadowed X11 update retains executable ~/.wayland-session and never promises i3 auto-start.
  local h="$root/shadow_x11"
  mkdir -p "$h" "$h/.config" "$h/.local/state"
  run_uls "$h" "$h/.config" "$h/.local/state" "$with_startx" "$owner_file" /bin/bash \
    --de i3 --no-packages --no-keyring
  [[ $rc -eq 0 ]] || { echo "shadow_x11 seed failed (rc=$rc, out=$out)"; return 1; }
  printf '#!/bin/bash\nexec custom-wayland\n' >"$h/.wayland-session"
  chmod 755 "$h/.wayland-session"
  cp -- "$h/.wayland-session" "$root/shadow_wl.expected"
  run_uls "$h" "$h/.config" "$h/.local/state" "$with_startx" "$owner_file" /bin/bash --update
  if [[ $rc -ne 0 || ! -f "$h/.wayland-session" || ! -x "$h/.wayland-session" ]] ||
    ! cmp -s "$root/shadow_wl.expected" "$h/.wayland-session" ||
    [[ "$out" == *"will auto-start on TTY1"* ||
      "$out" == *"start automatically on TTY1"* ||
      "$out" == *"No need to run 'startx'."* ||
      "$out" != *"TTY1 will keep starting ~/.wayland-session instead of startx"* ||
      "$out" != *"Remove ~/.wayland-session, or make it non-executable (chmod -x ~/.wayland-session), to start i3 on TTY1"* ]]; then
    echo "shadow_x11 update summary mismatch (rc=$rc, out=$out)"
    return 1
  fi

  # 1b. Lines the user added before and after the shipped ~/.bash_profile keep the prediction.
  local he="$root/shadow_x11_edited"
  mkdir -p "$he" "$he/.config" "$he/.local/state"
  run_uls "$he" "$he/.config" "$he/.local/state" "$with_startx" "$owner_file" /bin/bash \
    --de i3 --no-packages --no-keyring
  [[ $rc -eq 0 ]] || { echo "shadow_x11_edited seed failed (rc=$rc, out=$out)"; return 1; }
  # shellcheck disable=SC2016  # a literal line the user added
  local path_line='export PATH="$HOME/bin:$PATH"'
  { printf '# user line before\n'; cat -- "$he/.bash_profile"; printf '%s\n' "$path_line"; } >"$he/.bash_profile.tmp"
  mv -- "$he/.bash_profile.tmp" "$he/.bash_profile"
  printf '#!/bin/bash\nexec custom-wayland\n' >"$he/.wayland-session"
  chmod 755 "$he/.wayland-session"
  run_uls "$he" "$he/.config" "$he/.local/state" "$with_startx" "$owner_file" /bin/bash --update
  if [[ $rc -ne 0 || "$out" == *"will auto-start on TTY1"* ||
    "$out" != *"TTY1 will keep starting ~/.wayland-session instead of startx"* ]] ||
    ! grep -qxF -- "$path_line" "$he/.bash_profile"; then
    echo "shadow_x11_edited update summary mismatch (rc=$rc, out=$out)"
    return 1
  fi

  # 2. Explicit X11 installation still moves the executable ~/.wayland-session aside and promises i3 auto-start.
  run_uls "$h" "$h/.config" "$h/.local/state" "$with_startx" "$owner_file" /bin/bash \
    --de i3 --no-packages --no-keyring
  if [[ $rc -ne 0 || -e "$h/.wayland-session" || -L "$h/.wayland-session" ]] ||
    ! cmp -s "$root/shadow_wl.expected" "$h/.wayland-session.lightxdm.bak" ||
    [[ "$out" != *"- i3 will auto-start on TTY1 for testuser"* ||
      "$out" != *"No need to run 'startx'."* ]]; then
    echo "explicit X11 install after shadowed Wayland failed (rc=$rc, out=$out)"
    return 1
  fi

  # 3. Healthy X11 update retains its existing wording.
  run_uls "$h" "$h/.config" "$h/.local/state" "$with_startx" "$owner_file" /bin/bash --update
  if [[ $rc -ne 0 || "$out" != *"- i3 will auto-start on TTY1 for testuser"* ||
    "$out" != *"No need to run 'startx'."* ]]; then
    echo "healthy X11 update summary changed (rc=$rc, out=$out)"
    return 1
  fi

  # 4. Executable directory at ~/.wayland-session does not count on an X11 update.
  mkdir -m 755 -- "$h/.wayland-session"
  run_uls "$h" "$h/.config" "$h/.local/state" "$with_startx" "$owner_file" /bin/bash --update
  if [[ $rc -ne 0 || ! -d "$h/.wayland-session" ||
    "$out" != *"- i3 will auto-start on TTY1 for testuser"* ||
    "$out" != *"No need to run 'startx'."* ||
    "$out" == *"instead of startx"* ]]; then
    echo "executable directory on X11 update misreported (rc=$rc, out=$out)"
    return 1
  fi
  rmdir -- "$h/.wayland-session"

  # 5. Disabled Wayland launcher with startx reports startx fallback and no unconditional Wayland promise.
  local w="$root/wayland_upd"
  mkdir -p "$w" "$w/.config" "$w/.local/state"
  run_uls "$w" "$w/.config" "$w/.local/state" "$with_startx" "$owner_file" /bin/bash \
    --de plasma --no-packages --no-keyring
  [[ $rc -eq 0 ]] || { echo "wayland_upd seed failed (rc=$rc, out=$out)"; return 1; }
  # Healthy Wayland update first retains existing wording.
  run_uls "$w" "$w/.config" "$w/.local/state" "$with_startx" "$owner_file" /bin/bash --update
  if [[ $rc -ne 0 || "$out" != *"- plasma will auto-start on TTY1 for testuser"* ||
    "$out" != *"your desktop environment will start automatically on TTY1."* ||
    "$out" == *"No need to run 'startx'."* ]]; then
    echo "healthy Wayland update summary changed (rc=$rc, out=$out)"
    return 1
  fi
  chmod -x -- "$w/.wayland-session"
  run_uls "$w" "$w/.config" "$w/.local/state" "$with_startx" "$owner_file" /bin/bash --update
  if [[ $rc -ne 0 || -x "$w/.wayland-session" || ! -f "$w/.wayland-session.lightxdm-new" ||
    "$out" == *"- plasma will auto-start on TTY1"* ||
    "$out" == *"start automatically on TTY1"* ||
    "$out" != *"TTY1 will fall back to startx instead of ~/.wayland-session because ~/.wayland-session is not executable"* ||
    "$out" != *"chmod +x ~/.wayland-session"* ]]; then
    echo "disabled Wayland update with startx mismatch (rc=$rc, out=$out)"
    return 1
  fi

  # 6. Disabled Wayland launcher without startx reports absence of a launcher (never startx fallback).
  run_uls "$w" "$w/.config" "$w/.local/state" "$base_bin" "$owner_file" /bin/bash --update
  if [[ $rc -ne 0 || -x "$w/.wayland-session" ||
    "$out" == *"- plasma will auto-start on TTY1"* ||
    "$out" == *"start automatically on TTY1"* ||
    "$out" == *"fall back to startx"* ||
    "$out" != *"No TTY1 desktop launcher is available (~/.wayland-session is not executable and startx is not on PATH"* ||
    "$out" != *"chmod +x ~/.wayland-session"* ]]; then
    echo "disabled Wayland update without startx mismatch (rc=$rc, out=$out)"
    return 1
  fi

  # 7. Executable directory at ~/.wayland-session does not count on a Wayland update either.
  local wdir="$root/wayland_dir"
  mkdir -p "$wdir" "$wdir/.config" "$wdir/.local/state"
  run_uls "$wdir" "$wdir/.config" "$wdir/.local/state" "$base_bin" "$owner_file" /bin/bash \
    --de plasma --no-packages --no-keyring
  [[ $rc -eq 0 ]] || { echo "wayland_dir seed failed (rc=$rc, out=$out)"; return 1; }
  rm -f -- "$wdir/.wayland-session"
  mkdir -m 755 -- "$wdir/.wayland-session"
  run_uls "$wdir" "$wdir/.config" "$wdir/.local/state" "$base_bin" "$owner_file" /bin/bash --update
  if [[ $rc -ne 0 || ! -d "$wdir/.wayland-session" ||
    "$out" == *"- plasma will auto-start on TTY1"* ||
    "$out" == *"start automatically on TTY1"* ||
    "$out" != *"No TTY1 desktop launcher is available (~/.wayland-session is not a regular file"* ||
    "$out" != *"Move ~/.wayland-session aside, then run"* ]]; then
    echo "executable directory on Wayland update misreported (rc=$rc, out=$out)"
    return 1
  fi

  # 7b. Removed Wayland launcher stays removed on --update and receives no unconditional Wayland promise.
  local wrm="$root/wayland_removed"
  mkdir -p "$wrm" "$wrm/.config" "$wrm/.local/state"
  run_uls "$wrm" "$wrm/.config" "$wrm/.local/state" "$with_startx" "$owner_file" /bin/bash \
    --de plasma --no-packages --no-keyring
  [[ $rc -eq 0 ]] || { echo "wayland_removed seed failed (rc=$rc, out=$out)"; return 1; }
  rm -f -- "$wrm/.wayland-session"
  run_uls "$wrm" "$wrm/.config" "$wrm/.local/state" "$with_startx" "$owner_file" /bin/bash --update
  if [[ $rc -ne 0 || -e "$wrm/.wayland-session" ||
    "$out" == *"- plasma will auto-start on TTY1"* ||
    "$out" == *"start automatically on TTY1"* ||
    "$out" != *"TTY1 will fall back to startx instead of ~/.wayland-session because ~/.wayland-session is missing (--update leaves it out)"* ||
    "$out" != *"Restore ~/.wayland-session with"* ]]; then
    echo "removed Wayland launcher update misreported (rc=$rc, out=$out)"
    return 1
  fi

  # 8. Update summary reports the update phase before pending-file review (--update --dotfile-updates accept).
  run_uls "$w" "$w/.config" "$w/.local/state" "$base_bin" "$owner_file" /bin/bash \
    --update --dotfile-updates accept
  local summary_pos="${out%%Adopted *}"
  if [[ $rc -ne 0 || ! -x "$w/.wayland-session" || -e "$w/.wayland-session.lightxdm-new" ||
    "$out" != *"Adopted $w/.wayland-session.lightxdm-new -> $w/.wayland-session (mode 755)."* ||
    "$summary_pos" != *"No TTY1 desktop launcher is available"* ||
    "$summary_pos" == *"- plasma will auto-start on TTY1"* ]]; then
    echo "update + --dotfile-updates accept order/summary mismatch (rc=$rc, out=$out)"
    return 1
  fi

  # 9. Home-only, paused, ambiguous-hook, and non-bash missing-hook stay ahead of launcher mismatch.
  printf '#!/bin/bash\nexec custom-wayland\n' >"$h/.wayland-session"
  chmod 755 "$h/.wayland-session"
  run_uls "$h" "$h/.config" "$h/.local/state" "$with_startx" "$other_owner_file" /bin/bash --update
  if [[ $rc -ne 0 || "$out" != *"Configured the i3 home files for testuser."* ||
    "$out" == *"lightXDM install complete!"* ]]; then
    echo "home-only shadowed X11 update changed (rc=$rc, out=$out)"
    return 1
  fi

  mkdir -p "$h/.config/lightxdm"
  : >"$h/.config/lightxdm/no-autostart"
  run_uls "$h" "$h/.config" "$h/.local/state" "$with_startx" "$owner_file" /bin/bash --update
  rm -f -- "$h/.config/lightxdm/no-autostart"
  if [[ $rc -ne 0 || "$out" != *"Desktop auto-start on TTY1 stays paused because ~/.config/lightxdm/no-autostart exists"* ||
    "$out" == *"TTY1 will keep starting ~/.wayland-session"* ]]; then
    echo "paused shadowed X11 update changed (rc=$rc, out=$out)"
    return 1
  fi

  run_uls "$h" "$h/.config" "$h/.local/state" "$with_startx" "$owner_file" /bin/zsh --update
  if [[ $rc -ne 0 || "$out" != *"- i3 is configured in ~/.xinitrc for testuser (auto-start requires ~/.zprofile)"* ||
    "$out" == *"TTY1 will keep starting ~/.wayland-session"* ]]; then
    echo "non-bash missing-hook shadowed X11 update changed (rc=$rc, out=$out)"
    return 1
  fi

  local hamb="$root/shadow_ambig"
  mkdir -p "$hamb" "$hamb/.config" "$hamb/.local/state"
  run_uls "$hamb" "$hamb/.config" "$hamb/.local/state" "$with_startx" "$owner_file" /bin/bash \
    --de i3 --no-packages --no-keyring
  [[ $rc -eq 0 ]] || { echo "shadow_ambig seed failed (rc=$rc, out=$out)"; return 1; }
  printf 'eval "startx"\n' >"$hamb/.bash_profile"
  printf '#!/bin/bash\nexec custom-wayland\n' >"$hamb/.wayland-session"
  chmod 755 "$hamb/.wayland-session"
  run_uls "$hamb" "$hamb/.config" "$hamb/.local/state" "$with_startx" "$owner_file" /bin/bash --update
  if [[ $rc -ne 0 || "$out" != *"ambiguous TTY1 trigger"* ||
    "$out" == *"TTY1 will keep starting ~/.wayland-session"* ]]; then
    echo "ambiguous-hook shadowed X11 update changed (rc=$rc, out=$out)"
    return 1
  fi

  # 10. Scope: custom Bash hook and zsh hook keep today's wording even when ~/.wayland-session is executable.
  local hcust="$root/shadow_custom_bash"
  mkdir -p "$hcust" "$hcust/.config" "$hcust/.local/state"
  run_uls "$hcust" "$hcust/.config" "$hcust/.local/state" "$with_startx" "$owner_file" /bin/bash \
    --de i3 --no-packages --no-keyring
  [[ $rc -eq 0 ]] || { echo "shadow_custom_bash seed failed (rc=$rc, out=$out)"; return 1; }
  cat >"$hcust/.bash_profile" <<'EOF'
[[ -z ${DISPLAY:-} && $(tty) == /dev/tty1 ]] && exec startx
EOF
  printf '#!/bin/bash\nexec custom-wayland\n' >"$hcust/.wayland-session"
  chmod 755 "$hcust/.wayland-session"
  run_uls "$hcust" "$hcust/.config" "$hcust/.local/state" "$with_startx" "$owner_file" /bin/bash --update
  if [[ $rc -ne 0 || "$out" != *"- i3 will auto-start on TTY1 for testuser"* ||
    "$out" != *"No need to run 'startx'."* ||
    "$out" == *"TTY1 will keep starting ~/.wayland-session"* ]]; then
    echo "custom Bash hook shadowed X11 update changed (rc=$rc, out=$out)"
    return 1
  fi

  local hzsh="$root/shadow_zsh"
  mkdir -p "$hzsh" "$hzsh/.config" "$hzsh/.local/state"
  run_uls "$hzsh" "$hzsh/.config" "$hzsh/.local/state" "$with_startx" "$owner_file" /bin/zsh \
    --de i3 --no-packages --no-keyring
  [[ $rc -eq 0 ]] || { echo "shadow_zsh seed failed (rc=$rc, out=$out)"; return 1; }
  cat >"$hzsh/.zprofile" <<'EOF'
[[ -z ${DISPLAY:-} && ${XDG_VTNR:-} -eq 1 ]] && exec startx
EOF
  printf '#!/bin/bash\nexec custom-wayland\n' >"$hzsh/.wayland-session"
  chmod 755 "$hzsh/.wayland-session"
  run_uls "$hzsh" "$hzsh/.config" "$hzsh/.local/state" "$with_startx" "$owner_file" /bin/zsh --update
  if [[ $rc -ne 0 || "$out" != *"- i3 will auto-start on TTY1 for testuser"* ||
    "$out" != *"No need to run 'startx'."* ||
    "$out" == *"TTY1 will keep starting ~/.wayland-session"* ]]; then
    echo "zsh custom hook shadowed X11 update changed (rc=$rc, out=$out)"
    return 1
  fi

  local hzsh_m="$root/shadow_zsh_managed"
  mkdir -p "$hzsh_m" "$hzsh_m/.config" "$hzsh_m/.local/state"
  run_uls "$hzsh_m" "$hzsh_m/.config" "$hzsh_m/.local/state" "$with_startx" "$owner_file" /bin/zsh \
    --de i3 --no-packages --no-keyring --setup-shell zsh
  [[ $rc -eq 0 ]] || { echo "shadow_zsh_managed seed failed (rc=$rc, out=$out)"; return 1; }
  printf '#!/bin/bash\nexec custom-wayland\n' >"$hzsh_m/.wayland-session"
  chmod 755 "$hzsh_m/.wayland-session"
  run_uls "$hzsh_m" "$hzsh_m/.config" "$hzsh_m/.local/state" "$with_startx" "$owner_file" /bin/zsh --update
  if [[ $rc -ne 0 || "$out" != *"- i3 will auto-start on TTY1 for testuser"* ||
    "$out" != *"No need to run 'startx'."* ||
    "$out" == *"TTY1 will keep starting ~/.wayland-session"* ]]; then
    echo "zsh managed hook shadowed X11 update changed (rc=$rc, out=$out)"
    return 1
  fi
)
if [[ $EUID -eq 0 ]]; then
  skip "install.sh --update summary reflects retained TTY1 launcher (running as root)"
elif uls_out="$(update_launcher_summary_case 2>&1)"; then
  pass "install.sh --update summary reflects retained TTY1 launcher, disabled Wayland fallback/absence, directory exclusion, precedence, and Bash-hook scope"
else
  fail "install.sh --update launcher summary: $uls_out"
fi
rm -rf "$TMP_DIR/update_launcher_summary"
