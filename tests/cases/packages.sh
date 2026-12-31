#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2025-2026 Eser KUBALI
# SPDX-License-Identifier: GPL-3.0-or-later
# Session prerequisites, multi-user machine login, QEMU wrapper checks, packaged launchers, and pacman hooks.
# shellcheck shell=bash source-path=SCRIPTDIR/../..
# shellcheck disable=SC2030,SC2031,SC2034,SC2153,SC2154

# main refuses to run without a login file; run alone, no earlier case file has left one.
[[ -e "$LOGIN_FILE" ]] || write_stock_login

# main --no-packages --de plasma stops in check_session_commands before copy_dotfiles when startplasma-wayland is missing
wl_incomplete_root="$TMP_DIR/wayland_check_cmd/incomplete_root"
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
if wl_sw_preview="$(HOME="$wl_sw_bundled" copy_dotfiles xfce 1 2>&1)" &&
  [[ "$wl_sw_preview" == *"Remove dotfile (own content stays in a copy): $wl_sw_bundled/.wayland-session"* &&
    ! -e "$wl_sw_bundled/.wayland-session.lightxdm.bak" && ! -e "$wl_sw_bundled/.xinitrc" ]] &&
  cmp -s "$wl_sw_bundled/.wayland-session" "$REPO_ROOT/dotfiles/.wayland-session-plasma"; then
  pass "the X11 preview does not promise a copy of an unedited Wayland launcher"
else
  fail "X11 preview for a bundled Wayland launcher (output=$wl_sw_preview)"
fi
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
for wl_foreign_kind in regular symlink backup-failure write-failure; do
  wl_sw_foreign="$wl_switch_dir/home_foreign_$wl_foreign_kind"
  mkdir -p "$wl_sw_foreign"
  if [[ "$wl_foreign_kind" != symlink ]]; then
    printf '#!/bin/bash\nexec sway\n' >"$wl_sw_foreign/.wayland-session"
    chmod 755 "$wl_sw_foreign/.wayland-session"
  else
    # Link to a temp copy, so a write through the link cannot reach the checkout and 77e's cmp sees it.
    cp "$REPO_ROOT/dotfiles/.wayland-session-plasma" "$wl_switch_dir/plasma-target"
    ln -s "$wl_switch_dir/plasma-target" "$wl_sw_foreign/.wayland-session"
  fi
  cp -L "$wl_sw_foreign/.wayland-session" "$wl_sw_foreign/wayland.expected"
  if [[ "$wl_foreign_kind" == backup-failure ]]; then
    if ! output="$(
      export HOME="$wl_sw_foreign" USER=testuser
      # shellcheck disable=SC2317,SC2329  # called by preserve_dotfile
      cp() { [[ "${!#}" != "$HOME/.wayland-session.lightxdm.bak" ]] && command cp "$@"; }
      copy_dotfiles lxqt 2>&1
    )" && [[ "$output" == *"Backing up $wl_sw_foreign/.wayland-session"* ]] &&
      cmp -s "$wl_sw_foreign/wayland.expected" "$wl_sw_foreign/.wayland-session"; then
      pass "copy_dotfiles keeps the Wayland launcher when its backup fails"
    else
      fail "failed Wayland launcher backup (output=$output)"
    fi
    continue
  fi
  if [[ "$wl_foreign_kind" == write-failure ]]; then
    wl_start="$wl_sw_foreign/.wayland-session"
    cp "$REPO_ROOT/dotfiles/.wayland-session-plasma" "$wl_start.lightxdm-new"
    status=0
    output="$(
      export HOME="$wl_sw_foreign" USER=testuser
      # shellcheck disable=SC2317,SC2329  # called by write_dotfile
      mv() { [[ "${!#}" != "$HOME/.xinitrc" ]] && command mv "$@"; }
      copy_dotfiles lxqt 2>&1
    )" || status=$?
    if [[ $status -eq 1 && "$output" == *"Could not write $wl_sw_foreign/.xinitrc"* &&
      "$(stat -c %a "$wl_start")" == 755 && ! -e "$wl_start.lightxdm.bak" && ! -e "$wl_start.lightxdm.absent" &&
      ! -e "$wl_sw_foreign/.xinitrc" && ! -e "$wl_sw_foreign/.xinitrc.lightxdm.absent" ]] &&
      cmp -s "$wl_start" "$wl_sw_foreign/wayland.expected" &&
      cmp -s "$wl_start.lightxdm-new" "$REPO_ROOT/dotfiles/.wayland-session-plasma"; then
      pass "copy_dotfiles lxqt keeps the Wayland launcher and pending update when writing .xinitrc fails"
    else
      fail "copy_dotfiles lxqt after a failed .xinitrc write (status=$status, output=$output)"
    fi
    continue
  fi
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
  # An edited copy of the current template waits for a newer one; the update offers it only beside a copy of an older one.
  second_install --update || return 1
  [[ ! -e "$machine/second/.xinitrc.lightxdm-new" ]] || return 1
  sed -i '/  \.xinitrc$/s/^[0-9a-f]\{64\}/0000000000000000000000000000000000000000000000000000000000000000/' \
    "$machine/second/.local/state/lightxdm/installed-dotfiles"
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
  # The check at the end of the update only asks systemctl.
  [[ "$(sha256sum -- "${shared[@]}")" == "$before" ]] && ! grep -qvE '^systemctl (list-unit-files|is-enabled )' "$machine/commands" || return 1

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
  [[ "$(<"$owner")" == "$second" && "$(<"$dm")" == sddm.service && -f "${owner%/*}/lock" ]] || return 1
  second_uninstall || return 1
  [[ ! -e "${owner%/*}/lock" ]] || return 1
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
if [[ -n "${PRIV_RELOCK_DELAY:-}" ]]; then
  # The next sudo call after the PAM directory check comes about 0.1 s later on a busy host.
  if [[ "$1" == readlink ]]; then sleep 0.5; else sleep "$PRIV_RELOCK_DELAY"; fi
fi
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
    "$out" != *"Equivalent command: $CMD_INSTALL --de xfce --password-login --picture arch"$'\n'* ]] ||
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
if [[ -n "${PRESUDO_FAIL_OWNER:-}" && "$1" == mv && "${!#}" == "$MACHINE_OWNER_FILE" ]]; then
  cp -- "$HOME/.local/state/lightxdm/install-pending" "$PRESUDO_FAIL_OWNER"
  exit 1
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
  local failed="$root/failed_owner"
  cp -a -- "$c" "$failed"
  rc=0
  out="$(PRESUDO_FAIL_OWNER="$failed/pending" run_case "$failed" "" "$failed/units" "" --de xfce --no-packages 2>&1)" || rc=$?
  if [[ $rc -ne 1 || -e "$failed/etc/lightxdm/owner-uid" || -e "$failed/home/.xinitrc" ||
    -e "$failed/home/.bash_profile" || -e "$failed/home/.local/state/lightxdm/install-choices" ]] ||
    compgen -G "$failed/etc/lightxdm/.owner-uid.*" >/dev/null ||
    ! grep -Fxq 'de=xfce' "$failed/pending" || ! grep -Fxq 'update=0' "$failed/pending" ||
    ! cmp -s "$failed/pending" "$failed/home/.local/state/lightxdm/install-pending" ||
    ! cmp -s "$failed/etc/pam.d/login" "$TMP_DIR/gnome-original"; then
    echo "first install with failed owner-uid rename: rc=$rc sudo=$(<"$sudo_log") out=$out"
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

  # A reinstalled system can still have the last desktop saved in the user's home.
  c="$root/old_home"
  mkdir -p "$c/etc/pam.d" "$c/home/.local/state/lightxdm"
  write_stock_login "$c/etc/pam.d/login"
  printf 'de=xfce\nno_packages=0\n' >"$c/home/.local/state/lightxdm/install-choices"
  ln -s "$dr_bin/systemctl" "$root/bin/systemctl"
  rc=0
  out="$(STUB_PACMAN_MISSING=xorg-xinit run_case "$c" "" "$c/units" "" --de xfce --dry-run 2>&1)" || rc=$?
  if [[ $rc -ne 0 || "$out" != *"would assign testuser (UID $EUID)"* || "$out" != *"; would install: xorg-xinit"$'\n'* ||
    "$out" != *"Display manager: sddm.service"* || -s "$sudo_log" || -e "$c/etc/lightxdm" ]]; then
    echo "old home --de xfce --dry-run: rc=$rc out=$out"
    return 1
  fi
  : >"$root/stub.log"
  out="$(STUB_PACMAN_MISSING=xorg-xinit run_case "$c" "" "$c/units" "" --de xfce 2>&1)" || rc=$?
  if [[ $rc -ne 0 || ! -f "$c/etc/lightxdm/owner-uid" || "$(<"$c/etc/lightxdm/owner-uid")" != "$EUID" ]] ||
    ! grep -Fxq 'pacman -S --needed --noconfirm xorg-xinit' "$root/stub.log" ||
    ! grep -Fxq "$PAM_GNOME_KEYRING_AUTH" "$c/etc/pam.d/login" ||
    ! grep -Fxq "$PAM_GNOME_KEYRING_SESSION" "$c/etc/pam.d/login" ||
    ! grep -Fxq 'systemctl disable sddm.service' "$root/stub.log" ||
    ! grep -Fxq 'sddm.service' "$c/etc/lightxdm/disabled-display-managers"; then
    echo "old home --de xfce: rc=$rc out=$out log=$(<"$root/stub.log")"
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
# Each change names the block once, going in or coming out, and the preview of the same change agrees.
gnome_switch_report=""
for gnome_switch in "gnome|Session-type file: |Configured GNOME session type in $LOGIN_FILE for gnome." \
  "xfce|  remove the lightXDM GNOME block|Removed the lightXDM GNOME block from $LOGIN_FILE; xfce does not use it."; do
  IFS='|' read -r gnome_switch_de gnome_switch_plan gnome_switch_log <<<"$gnome_switch"
  output="$(configure_gnome_session_type "$gnome_switch_de" "$gnome_user" 1 2>&1)" || gnome_switch_report+=" [$gnome_switch_de preview failed]"
  [[ "$output" == *$'\n'"$gnome_switch_plan"* ]] || gnome_switch_report+=" [$gnome_switch_de preview: $output]"
  output="$(configure_gnome_session_type "$gnome_switch_de" "$gnome_user" 2>&1)" || gnome_switch_report+=" [$gnome_switch_de failed]"
  [[ "$(grep GNOME <<<"$output")" == "=> $gnome_switch_log" ]] || gnome_switch_report+=" [$gnome_switch_de: $output]"
done
if [[ -z "$gnome_switch_report" ]]; then
  pass "a change to GNOME and away from it names the session-type block once each, as the preview does"
else
  fail "GNOME session-type block messages:$gnome_switch_report"
fi

# An inserted line inside the marked block must stop both a rewrite and removal.
configure_gnome_session_type gnome "$gnome_user" 2>/dev/null || fail "configure_gnome_session_type gnome \"$gnome_user\" returned $?"
sed -i '/^session    \[success=2 default=ignore\] pam_succeed_if\.so quiet tty notin tty1:\/dev\/tty1$/a # user comment inside the GNOME block' "$LOGIN_FILE"
gnome_preview_home="$TMP_DIR/gnome-preview-home"
mkdir -p "$gnome_preview_home"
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
  output="$(env -u SHELLOPTS -u SUDO_USER HOME="$gnome_preview_home" USER="$gnome_user" \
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
output="$(env -u SHELLOPTS -u SUDO_USER HOME="$gnome_preview_home" USER="$gnome_user" \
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

gnome_tab_rules='s/^session    include      system-local-login$/session\tinclude system-local-login\nsession optional pam_limits.so/'
sed "$gnome_tab_rules" "$TMP_DIR/gnome-original" >"$LOGIN_FILE"
sed "$gnome_tab_rules" "$TMP_DIR/gnome-expected" >"$TMP_DIR/gnome-tab-expected"
if configure_gnome_session_type gnome "$gnome_user" 2>/dev/null && cmp -s "$LOGIN_FILE" "$TMP_DIR/gnome-tab-expected"; then
  pass "GNOME inserts its PAM block before a tab-separated session include"
else
  fail "GNOME PAM block before a tab-separated session include"
fi

# Preserve whitespace and a missing final newline, including with a -session entry.
gnome_locales=(C)
! tr_locale_available || gnome_locales+=(tr_TR.UTF-8)
for gnome_locale in "${gnome_locales[@]}"; do
  printf '#%%PAM-1.0\n# ş €\n\tauth include system-local-login\n  -session include system-local-login\n%s' \
    'password include system-local-login' >"$LOGIN_FILE"
  cp "$LOGIN_FILE" "$TMP_DIR/gnome-no-newline"
  LC_ALL="$gnome_locale" configure_gnome_session_type gnome "$gnome_user" 2>/dev/null || fail "GNOME setup ($gnome_locale)"
  cp "$LOGIN_FILE" "$TMP_DIR/gnome-before-remove"
  if (
    # shellcheck disable=SC2162,SC2329  # called by the tested function, which passes its own options
    read() {
      if [[ ${FUNCNAME[1]} == configure_gnome_session_type && ${!#} == line ]]; then
        builtin read "$@" </dev/null
      else
        builtin read "$@"
      fi
    }
    LC_ALL="$gnome_locale" configure_gnome_session_type xfce "$gnome_user"
  ) >/dev/null 2>&1 || ! cmp -s "$LOGIN_FILE" "$TMP_DIR/gnome-before-remove" || [[ ! -f "$GNOME_SESSION_TYPE_DEST" ]]; then
    fail "GNOME block removal preserves login after a short read ($gnome_locale)"
  elif grep -Fxq -- "$gnome_marker" "$LOGIN_FILE" && [[ -n "$(tail -c 1 "$LOGIN_FILE")" ]] &&
    LC_ALL="$gnome_locale" configure_gnome_session_type xfce "$gnome_user" 2>/dev/null &&
    cmp -s "$LOGIN_FILE" "$TMP_DIR/gnome-no-newline"; then
    pass "GNOME handles an indented -session line and preserves every original byte without a final newline ($gnome_locale)"
  else
    fail "GNOME failed to handle -session or preserve a missing final newline ($gnome_locale)"
  fi
done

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
  attributes:cp) [[ "$1" == --attributes-only ]] || exec /usr/bin/cp "$@" ;;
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
  # A busy host makes bash lose the status of a process substitution: no edit may depend on `wait`.
  # shellcheck disable=SC2317,SC2329  # only a return to `wait "$!"` calls it
  wait() { return 127; }
  export -f wait
  export PATH="$pam_publish/bin:$PATH" PAM_FAULT="$2" PAM_TARGET="$pam_target"
  export PAM_EXPECTED="$pam_publish/expected" PAM_FAULT_PATH="$pam_publish/fault-path"
  case "$1" in
    gnome)
      configure_gnome_session_type gnome "$gnome_user" 0 0 --check &&
        configure_gnome_session_type gnome "$gnome_user"
      ;;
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

# The newline at the end of the name must survive reading the link.
pam_link="pam-publish/target dir/stack"$'\n'
pam_target="$TMP_DIR/$pam_link"
for pam_op in gnome keyring restore edited; do
  rm -f "$LOGIN_FILE" "${LOGIN_FILE}.lightxdm.bak" "$GNOME_SESSION_TYPE_DEST"
  ln -s "$pam_link" "$LOGIN_FILE"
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
      pam_faults=(stage attributes rename)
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
      ( "$pam_fault" != attributes || ( $status -eq 1 && "$output" == *"could not update $LOGIN_FILE."* ) ) &&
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
  if [[ $status -eq 0 && "$(readlink -n -- "$LOGIN_FILE" && printf .)" == "$pam_link." &&
    "$pam_owner_mode" == "$(stat -c '%u %g %a' -- "$pam_target")" ]] &&
    cmp -s "$LOGIN_FILE" "$pam_publish/expected" &&
    { [[ "$pam_op" == restore && ! -e "${LOGIN_FILE}.lightxdm.bak" ]] ||
      { [[ "$pam_op" != restore ]] && cmp -s "${LOGIN_FILE}.lightxdm.bak" "$pam_expected_backup"; }; }; then
    pass "PAM $pam_op retry publishes the expected bytes and permissions through the symlink"
  else
    fail "PAM $pam_op retry (status=$status, output=$output)"
  fi
done

# The directory check takes the status and the exact path from readlink, with a `wait` that answers 127.
pam_chk="$TMP_DIR/pam-check"
mkdir -p "$pam_chk/ro/sub"
: >"$pam_chk/ro/stack"
: >"$pam_chk/ro/sub/"$'\n'
chmod 555 "$pam_chk/ro"
# shellcheck disable=SC2317,SC2329  # only a return to `wait "$!"` calls it
pam_chk_run() (
  wait() { return 127; }
  rm -f "$LOGIN_FILE" "${LOGIN_FILE}.lightxdm.bak"
  ln -s "$1" "$LOGIN_FILE"
  check_login_pam_edit_dirs 2>&1
)
pam_chk_report=""
status=0
output="$(pam_chk_run pam-check/missing)" || status=$?
[[ $status -eq 1 ]] || pam_chk_report+=" [missing target: status=$status, output=$output]"
if [[ $EUID -ne 0 ]]; then
  status=0
  output="$(pam_chk_run pam-check/ro/stack)" || status=$?
  [[ $status -eq 1 && "$output" == *"ERROR: Cannot write to $pam_chk/ro."* ]] ||
    pam_chk_report+=" [read-only target directory: status=$status, output=$output]"
  status=0
  output="$(pam_chk_run "pam-check/ro/sub/"$'\n')" || status=$?
  [[ $status -eq 0 && -z "$output" ]] || pam_chk_report+=" [newline name: status=$status, output=$output]"
fi
chmod 755 "$pam_chk/ro"
rm -f "$LOGIN_FILE"
if [[ -z "$pam_chk_report" ]]; then
  pass "PAM directory check fails on a missing link target and checks the directory of the exact target"
else
  fail "PAM directory check through a login symlink:$pam_chk_report"
fi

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
tmp="$(command -p mktemp "$@")" || exit
# Arguments name the file beside the login file, which has to stay writable: only the staging file is closed.
[[ $# -gt 0 ]] || chmod 0400 -- "$tmp" || exit
printf '%s\n' "$tmp"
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

gnome_uninstall_preview=("${gnome_uninstall_env[@]}" bash "$REPO_ROOT/uninstall.sh" --dry-run)

# A failed save must leave the login file and its backup intact for a retry.
cp "$TMP_DIR/gnome-expected" "$LOGIN_FILE"
cp "$TMP_DIR/gnome-original" "${LOGIN_FILE}.lightxdm.bak"
cp "$REPO_ROOT/pam/gnome-session-type.conf" "$GNOME_SESSION_TYPE_DEST"
printf 'MY_SETTING DEFAULT=local\n' >>"$GNOME_SESSION_TYPE_DEST"
cp "$GNOME_SESSION_TYPE_DEST" "$TMP_DIR/gnome-uninstall-edited"
gnome_edit_copy="$GNOME_SESSION_TYPE_DEST.lightxdm-edited"
mkdir "$gnome_edit_copy"
output=""
if preview="$("${gnome_uninstall_preview[@]}" --json)" && python3 -c '
import json, sys
d = json.load(sys.stdin)
assert d["pam"]["status"] == "needs-review" and any(sys.argv[1] in w for w in d["warnings"]), d
' "$gnome_edit_copy" <<<"$preview" &&
  ! output="$("${gnome_pam_uninstall[@]}" 2>&1)" && [[ "$output" == *"$gnome_edit_copy"* && -d "$gnome_edit_copy" ]] &&
  cmp -s "$LOGIN_FILE" "$TMP_DIR/gnome-expected" && cmp -s "${LOGIN_FILE}.lightxdm.bak" "$TMP_DIR/gnome-original" &&
  cmp -s "$GNOME_SESSION_TYPE_DEST" "$TMP_DIR/gnome-uninstall-edited"; then
  pass "a directory at the GNOME copy path stops uninstall before restoring login"
else
  fail "directory at the GNOME copy path (preview=$preview, output=$output)"
fi
rmdir "$gnome_edit_copy"

printf 'Earlier edit\n' >"$gnome_edit_copy"
# shellcheck disable=SC2016  # Expand the paths in the child shell.
if preview="$("${gnome_uninstall_preview[@]}")" && [[ "$(<"$gnome_edit_copy")" == "Earlier edit" ]] &&
  ! output="$("${gnome_uninstall_env[@]}" bash -c '
    source "$1/uninstall.sh"
    save_edited_system_file() { return 1; }
    uninstall_login_pam 0 "$(login_pam_backup)"
  ' _ "$REPO_ROOT" 2>&1)" &&
  cmp -s "$LOGIN_FILE" "$TMP_DIR/gnome-expected" && cmp -s "${LOGIN_FILE}.lightxdm.bak" "$TMP_DIR/gnome-original" &&
  cmp -s "$GNOME_SESSION_TYPE_DEST" "$TMP_DIR/gnome-uninstall-edited" &&
  output="$("${gnome_pam_uninstall[@]}" 2>&1)" && cmp -s "$LOGIN_FILE" "$TMP_DIR/gnome-original" &&
  cmp -s "$gnome_edit_copy" "$TMP_DIR/gnome-uninstall-edited" && [[ "$(<"$gnome_edit_copy.~1~")" == "Earlier edit" &&
    ! -e "$GNOME_SESSION_TYPE_DEST" && ! -e "${LOGIN_FILE}.lightxdm.bak" &&
    "$preview" == *"Would save edited $GNOME_SESSION_TYPE_DEST to $gnome_edit_copy."* && "$output" == *"$gnome_edit_copy"* ]]; then
  pass "uninstall saves edited GNOME settings before restoring login"
else
  fail "uninstall saves edited GNOME settings before restoring login (preview=$preview, output=$output)"
fi
rm -f -- "$gnome_edit_copy" "$gnome_edit_copy.~1~"

cp "$TMP_DIR/gnome-uninstall-edited" "$TMP_DIR/gnome-link-target"
for gnome_kind in shipped symlink; do
  cp "$TMP_DIR/gnome-expected" "$LOGIN_FILE"
  cp "$TMP_DIR/gnome-original" "${LOGIN_FILE}.lightxdm.bak"
  if [[ "$gnome_kind" == symlink ]]; then
    ln -s "$TMP_DIR/gnome-link-target" "$GNOME_SESSION_TYPE_DEST"
  else
    cp "$REPO_ROOT/pam/gnome-session-type.conf" "$GNOME_SESSION_TYPE_DEST"
  fi
  if preview="$("${gnome_uninstall_preview[@]}")" && output="$("${gnome_pam_uninstall[@]}" 2>&1)" &&
    [[ "$preview" != *"$gnome_edit_copy"* && ! -e "$gnome_edit_copy" && ! -L "$gnome_edit_copy" &&
      ! -e "$GNOME_SESSION_TYPE_DEST" && ! -L "$GNOME_SESSION_TYPE_DEST" ]] &&
    cmp -s "$TMP_DIR/gnome-link-target" "$TMP_DIR/gnome-uninstall-edited"; then
    pass "uninstall removes GNOME settings without an edited copy ($gnome_kind)"
  else
    fail "GNOME uninstall copy ($gnome_kind, preview=$preview, output=$output)"
  fi
  rm -f -- "$gnome_edit_copy"
done

# A keyring-only restore must keep the evidence that the GNOME block predates installation.
cp "$TMP_DIR/gnome-expected" "$LOGIN_FILE"
cp "$LOGIN_FILE" "${LOGIN_FILE}.lightxdm.bak"
cp "$REPO_ROOT/pam/gnome-session-type.conf" "$GNOME_SESSION_TYPE_DEST"
printf '%s\n' "$PAM_GNOME_KEYRING_AUTH" >>"$LOGIN_FILE"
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
qemu_stale_repo="$TMP_DIR/qemu_stale/repo"
mkdir -p "$qemu_stale_repo/tests"
touch "$qemu_stale_repo/kvm"
# shellcheck disable=SC2016  # The fixture script expands its own $REPO_ROOT.
sed 's|/dev/kvm|$REPO_ROOT/kvm|g' "$REPO_ROOT/tests/qemu-arch.sh" >"$qemu_stale_repo/tests/qemu-arch.sh"
ln -s "$REPO_ROOT/install.sh" "$REPO_ROOT/lib" "$qemu_stale_repo/"
ln -s "$REPO_ROOT/tests/qemu" "$qemu_stale_repo/tests/"
qemu_stale_bin="$TMP_DIR/qemu_stale/bin"
qemu_stale_vm="$TMP_DIR/qemu_stale/vm"
mkdir -p "$qemu_stale_bin" "$qemu_stale_vm/run-plasma"
printf '%s\n' 'PASS: plasma: stale' 'DONE pass=1 fail=0' >"$qemu_stale_vm/run-plasma/result"
# The earlier run that left this result also left its lock file, so the wrapper accepts the directory.
touch "$qemu_stale_vm/.run.lock"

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
    [[ ! -e "$2" ]] || exit 1
    touch "$2"
    printf 'ssh-ed25519 stub-%s-%s\n' "$$" "$RANDOM" >"$2.pub"
    exit 0
  fi
  shift
done
exit 0
EOF
# qemu-arch.sh only looks git up here: just a +package lane runs it.
for qemu_stale_tool in python3 git; do
  cat >"$qemu_stale_bin/$qemu_stale_tool" <<'EOF'
#!/usr/bin/env bash
exit 1
EOF
done
chmod +x "$qemu_stale_bin/docker" "$qemu_stale_bin/qemu-system-x86_64" "$qemu_stale_bin/git" \
  "$qemu_stale_bin/ssh" "$qemu_stale_bin/ssh-keygen" "$qemu_stale_bin/python3"

set +e
output="$(
  export PATH="$qemu_stale_bin:$PATH" LIGHTXDM_VM_DIR="$qemu_stale_vm"
  bash "$qemu_stale_repo/tests/qemu-arch.sh" plasma 2>&1
)"
status=$?
set -e
if [[ $status -eq 1 && "$output" == *"FAIL: plasma: the VM test did not finish"* &&
  "$output" != *"PASS: plasma: stale"* ]]; then
  pass "qemu-arch.sh rejects a stale result when the VM driver exits before writing a result"
else
  fail "qemu-arch.sh stale result after early driver exit (status=$status, output=$output)"
fi

# The DONE line decides about a finished run: a FAIL line can get lost, and a run without any check proves nothing.
cat >"$qemu_stale_bin/python3" <<'EOF'
#!/usr/bin/env bash
printf '%b' "$STUB_RESULT" >"$5/run-$3/result"
EOF
for qemu_done_case in "1 PASS: plasma: stub guest\nDONE pass=1 fail=1" "1 DONE pass=0 fail=0" \
  "0 PASS: plasma: stub guest\nDONE pass=1 fail=0 kept"; do
  set +e
  output="$(
    export PATH="$qemu_stale_bin:$PATH" LIGHTXDM_VM_DIR="$qemu_stale_vm" STUB_RESULT="${qemu_done_case#* }\n"
    bash "$qemu_stale_repo/tests/qemu-arch.sh" plasma 2>&1
  )"
  status=$?
  set -e
  qemu_done_expected=""
  [[ "$qemu_done_case" == 0* ]] ||
    qemu_done_expected="FAIL: plasma: the VM test lost a FAIL line or passed no check (see $qemu_stale_vm/run-plasma/vmtest.out)"
  if [[ $status -eq ${qemu_done_case%% *} && "$(grep '^FAIL' <<<"$output")" == "$qemu_done_expected" ]]; then
    pass "qemu-arch.sh without a FAIL line judges the run by 'DONE${qemu_done_case##*DONE}'"
  else
    fail "qemu-arch.sh without a FAIL line and with 'DONE${qemu_done_case##*DONE}' (status=$status, output=$output)"
  fi
done

# A +package lane builds the package in a temporary clone that carries the staged and unstaged
# changes, hands it to the VM directory, and leaves the checkout's aur/ untouched.
if [[ -e "$REPO_ROOT/.git" ]] && git -C "$REPO_ROOT" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
  qemu_pkg="$TMP_DIR/qemu_pkg"
  mkdir -p "$qemu_pkg/bin" "$qemu_pkg/vm" "$qemu_pkg/tmp"
  git clone --quiet "$REPO_ROOT" "$qemu_pkg/repo"
  qemu_pkg_origin=https://github.com/eserlxl/lightXDM.git
  git -C "$qemu_pkg/repo" remote set-url origin "$qemu_pkg_origin"
  # shellcheck disable=SC2016  # The fixture script expands its own $REPO_ROOT.
  sed 's|/dev/kvm|$REPO_ROOT/kvm|g' "$REPO_ROOT/tests/qemu-arch.sh" >"$qemu_pkg/repo/tests/qemu-arch.sh"
  touch "$qemu_pkg/repo/kvm"
  # The two spaces at the end are a line break in Markdown, and the setting apply.whitespace below removes them.
  echo "<!-- unstaged marker -->  " >>"$qemu_pkg/repo/README.md"
  echo "staged marker" >"$qemu_pkg/repo/staged-new-file"
  git -C "$qemu_pkg/repo" add -- staged-new-file
  echo '*.md diff=stub' >"$qemu_pkg/attributes"
  cat >"$qemu_pkg/bin/git" <<EOF
#!/usr/bin/env bash
exec "$(command -v git)" -c color.ui=always -c diff.noprefix=true -c diff.external=false -c diff.context=0 -c apply.whitespace=fix \\
  -c core.attributesFile="$qemu_pkg/attributes" -c diff.stub.textconv=true -c clone.defaultRemoteName=upstream "\$@"
EOF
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
    [[ ! -e "$2" ]] || exit 1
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
[[ "$(git remote get-url origin)" == "$AURGEN_STUB_ORIGIN" ]] || exit 1
{
  echo "cwd=$PWD"
  echo "args=$*"
  cmp -s -- README.md "$AURGEN_STUB_REPO/README.md" && echo "unstaged-change-present"
  git ls-files --error-unmatch staged-new-file >/dev/null 2>&1 && echo "new-file-tracked"
} >>"$AURGEN_STUB_LOG"
mkdir -p aur && echo "stub package" >aur/lightxdm-1.0.0-1-any.pkg.tar.zst
EOF
  chmod +x "$qemu_pkg"/bin/*
  set +e
  output="$(
    export PATH="$qemu_pkg/bin:$PATH" LIGHTXDM_VM_DIR="$qemu_pkg/vm" TMPDIR="$qemu_pkg/tmp" \
      AURGEN_STUB_LOG="$qemu_pkg/aurgen.log" AURGEN_STUB_ORIGIN="$qemu_pkg_origin" AURGEN_STUB_REPO="$qemu_pkg/repo"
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
else
  skip "qemu-arch.sh +package build (not a git checkout)"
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
    if [[ "\$1" == --pull=always ]]; then
      echo "pull" >>"$qemu_rebuild_log"
    elif [[ "\$1" == -e ]]; then
      shift
      case "\${1:-}" in
        LIGHTXDM_IN_CONTAINER=*)
          qemu_container_token="\${1#LIGHTXDM_IN_CONTAINER=}"
          ;;
      esac
    elif [[ "\$1" == -v ]]; then
      shift
      echo "mount=\$1" >>"$qemu_rebuild_log"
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
    [[ ! -e "$2" ]] || exit 1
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
  # qemu-arch.sh only looks git up here: just a +package lane runs it.
  printf '%s\n' '#!/usr/bin/env bash' 'exit 1' >"$qemu_rebuild_bin/git"
  chmod +x "$qemu_rebuild_bin/docker" "$qemu_rebuild_bin/qemu-system-x86_64" "$qemu_rebuild_bin/git" \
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
  pulled_for_rebuild=0
  [[ -f "$qemu_rebuild_log" ]] && grep -Fxq "pull" "$qemu_rebuild_log" && pulled_for_rebuild=1
  rm -f "$qemu_rebuild_log"
  (
    cd "$TMP_DIR/qemu_rebuild" || exit 1
    PATH="$qemu_rebuild_bin:$PATH" LIGHTXDM_VM_DIR=relative-vm \
      bash "$qemu_fixture/tests/qemu-arch.sh" xfce >/dev/null 2>&1
  )
  local qemu_relative_status=$?
  relative_mounts_ok=0
  if [[ -f "$qemu_rebuild_log" && -f "$TMP_DIR/qemu_rebuild/relative-vm/build-image.sh" ]] &&
    grep -Fxq "run" "$qemu_rebuild_log" && grep -Fxq "token=1" "$qemu_rebuild_log" &&
    grep -Fxq "mount=$TMP_DIR/qemu_rebuild/relative-vm:/out" "$qemu_rebuild_log" &&
    grep -Fxq "mount=$TMP_DIR/qemu_rebuild/relative-vm/pkgcache:/var/cache/pacman/pkg" "$qemu_rebuild_log" &&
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
  if [[ $pulled_for_rebuild -eq 1 ]]; then
    pass "qemu-arch.sh builds the image in the current Arch container image"
  else
    fail "qemu-arch.sh builds the image without docker run --pull=always"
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

  # The stub guest writes no result for a +mode spec, so those runs exit 1: only the image is judged. The plain run
  # comes last, so that the image is current for +gpg here and for the contention row below.
  local mode_spec
  local -a mode_pkgs=()
  set +e
  for mode_spec in xfce+zsh xfce+fish xfce; do
    "${wrapper[@]}" "$mode_spec" >/dev/null 2>&1
    mode_pkgs+=(" $(<"$qemu_rebuild_vm/pkgs.txt") ")
  done
  rm -f "$qemu_rebuild_log"
  output="$("${wrapper[@]}" xfce+gpg 2>&1)"
  set -e
  if [[ "${mode_pkgs[0]}" == *" zsh "* && "${mode_pkgs[0]}" != *" fish "* &&
    "${mode_pkgs[1]}" == *" fish "* && "${mode_pkgs[1]}" != *" zsh "* &&
    "${mode_pkgs[2]}" != *" zsh "* && "${mode_pkgs[2]}" != *" fish "* ]]; then
    pass "qemu-arch.sh adds zsh or fish to the image only for +zsh or +fish"
  else
    fail "qemu-arch.sh adds zsh or fish to the image only for +zsh or +fish (zsh=${mode_pkgs[0]}, fish=${mode_pkgs[1]}, plain=${mode_pkgs[2]})"
  fi
  if [[ "$output" == *"Testing xfce+gpg "* && ! -e "$qemu_rebuild_log" ]]; then
    pass "qemu-arch.sh +gpg reuses the image of the plain desktop"
  else
    fail "qemu-arch.sh +gpg reuses the image of the plain desktop (output=$output)"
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

  # LIGHTXDM_VM_DIR rows. Every VM directory, stand-in HOME, mount-point stand-in and stub lies below
  # $qemu_vmdirs, inside this case's TMP_DIR: a wrapper without the checks writes into each directory it gets.
  local qemu_vmdirs="$TMP_DIR/qemu_rebuild/vmdirs" qemu_vm_out="" qemu_vm_status=0 qemu_vm_mode
  local qemu_vm_home="$TMP_DIR/qemu_rebuild/vmdirs/home" qemu_vm_h="$TMP_DIR/qemu_rebuild/vmdirs/home-parent/home"
  local qemu_vm_foreign="$TMP_DIR/qemu_rebuild/vmdirs/foreign" qemu_vm_sticky="$TMP_DIR/qemu_rebuild/vmdirs/sticky"
  mkdir -p "$qemu_vm_home" "$qemu_vmdirs/mountpoint-bin"
  # Own VM directories keep the image above current; as for +zsh, the exit status of a +mode run says nothing.
  mode_pkgs=()
  set +e
  for mode_spec in xfce plasma+custom plasma+uwsm; do
    PATH="$qemu_rebuild_bin:$PATH" LIGHTXDM_VM_DIR="$qemu_vmdirs/pkgs-$mode_spec" \
      bash "$qemu_fixture/tests/qemu-arch.sh" "$mode_spec" >/dev/null 2>&1
    mode_pkgs+=(" $(<"$qemu_vmdirs/pkgs-$mode_spec/pkgs.txt") ")
  done
  set -e
  if [[ "${mode_pkgs[0]}" == *" xfce4-session "* && ! "${mode_pkgs[0]}" =~ \ (openbox|labwc|uwsm)\  &&
    "${mode_pkgs[1]}" == *" openbox "* && ! "${mode_pkgs[1]}" =~ \ (labwc|uwsm)\  &&
    "${mode_pkgs[1]}" == *" xorg-server "* && "${mode_pkgs[1]}" == *" xorg-xinit "* &&
    "${mode_pkgs[1]}" == *" gnome-keyring "* && "${mode_pkgs[1]}" == *" polkit-gnome "* &&
    "${mode_pkgs[2]}" == *" labwc "* && "${mode_pkgs[2]}" == *" uwsm "* && "${mode_pkgs[2]}" == *" gnome-keyring "* &&
    "${mode_pkgs[2]}" != *" openbox "* ]]; then
    pass "qemu-arch.sh adds openbox only for +custom, labwc and uwsm only for +uwsm"
  else
    fail "qemu-arch.sh adds openbox only for +custom, labwc and uwsm only for +uwsm (plain=${mode_pkgs[0]}, custom=${mode_pkgs[1]}, uwsm=${mode_pkgs[2]})"
  fi
  # Runs the fixture wrapper: <HOME, or - to unset it> <LIGHTXDM_VM_DIR> [PATH prefix].
  qemu_vm_run() {
    local -a vm_env=(env HOME="$1")
    [[ "$1" != - ]] || vm_env=(env -u HOME)
    set +e
    qemu_vm_out="$("${vm_env[@]}" PATH="${3:-}$qemu_rebuild_bin:$PATH" LIGHTXDM_VM_DIR="$2" \
      bash "$qemu_fixture/tests/qemu-arch.sh" xfce 2>&1)"
    qemu_vm_status=$?
    set -e
  }
  qemu_vm_snapshot() {
    find "$1" -printf '%P %y %s %m\n' | LC_ALL=C sort
    find "$1" -type f -exec cksum {} + | LC_ALL=C sort
  }
  # <case> <directory whose mode ends as <mode>> <mode> <HOME or -> <LIGHTXDM_VM_DIR> [mode line the output holds;
  # without it the output holds none].
  qemu_vm_accepted() {
    local mode_ok=0
    qemu_vm_run "$4" "$5"
    qemu_vm_mode="$(stat -c %a -- "$2" 2>/dev/null || true)"
    if [[ -n "${6:-}" ]]; then
      [[ "$qemu_vm_out" != *"$6"* ]] || mode_ok=1
    else
      [[ "$qemu_vm_out" == *"made it 700"* ]] || mode_ok=1
    fi
    if [[ $qemu_vm_status -eq 0 && "$qemu_vm_mode" == "$3" && $mode_ok -eq 1 ]]; then
      pass "qemu VM directory accepted: $1"
    else
      fail "qemu VM directory accepted: $1 (status=$qemu_vm_status, mode=$qemu_vm_mode, output=$qemu_vm_out)"
    fi
  }
  # <case> <reason> <directory that must stay unchanged> <HOME> <LIGHTXDM_VM_DIR> [PATH prefix]. A .run.lock the
  # row did not create must not appear.
  qemu_vm_refused() {
    local before after had_lock=0
    [[ ! -e "$3/.run.lock" && ! -L "$3/.run.lock" ]] || had_lock=1
    before="$(qemu_vm_snapshot "$3")"
    qemu_vm_run "$4" "$5" "${6:-}"
    after="$(qemu_vm_snapshot "$3")"
    if [[ $qemu_vm_status -eq 1 && "$qemu_vm_out" == *"$2"* && "$after" == "$before" ]] &&
      [[ $had_lock -eq 1 || (! -e "$3/.run.lock" && ! -L "$3/.run.lock") ]]; then
      pass "qemu VM directory refused: $1"
    else
      fail "qemu VM directory refused: $1 (status=$qemu_vm_status, output=$qemu_vm_out)"
    fi
  }

  qemu_vm_mode="$(stat -c %a -- "$TMP_DIR/qemu_rebuild/relative-vm" 2>/dev/null || true)"
  if [[ $qemu_relative_status -eq 0 && "$qemu_vm_mode" == 700 ]]; then
    pass "qemu VM directory accepted: missing relative path"
  else
    fail "qemu VM directory accepted: missing relative path (status=$qemu_relative_status, mode=$qemu_vm_mode)"
  fi
  if [[ "$(stat -c %a -- "$qemu_rebuild_vm")" == 700 && "$(stat -c %a -- "$qemu_rebuild_vm/pkgcache")" == 777 ]]; then
    pass "qemu VM directory accepted: rebuild fixture after its runs"
  else
    fail "qemu VM directory accepted: rebuild fixture after its runs ($(stat -c '%a %n' -- "$qemu_rebuild_vm" "$qemu_rebuild_vm/pkgcache"))"
  fi
  mkdir -m 0755 "$qemu_vmdirs/parent755"
  qemu_vm_accepted "missing path below a 0755 parent" "$qemu_vmdirs/parent755/vm" 700 "$qemu_vm_home" \
    "$qemu_vmdirs/parent755/vm"
  mkdir -m 0755 "$qemu_vmdirs/empty755"
  qemu_vm_accepted "empty 0755 directory" "$qemu_vmdirs/empty755" 700 "$qemu_vm_home" "$qemu_vmdirs/empty755" \
    "was mode 755; made it 700"
  mkdir -m 0755 "$qemu_vmdirs/earlier755"
  touch "$qemu_vmdirs/earlier755/.run.lock" "$qemu_vmdirs/earlier755/root.img"
  qemu_vm_accepted "0755 directory with .run.lock and root.img" "$qemu_vmdirs/earlier755" 700 "$qemu_vm_home" \
    "$qemu_vmdirs/earlier755" "was mode 755; made it 700"
  mkdir "$qemu_vmdirs/setgid"
  chmod 2775 "$qemu_vmdirs/setgid"
  touch "$qemu_vmdirs/setgid/.run.lock"
  qemu_vm_accepted "2775 directory with .run.lock" "$qemu_vmdirs/setgid" 2700 "$qemu_vm_home" "$qemu_vmdirs/setgid" \
    "was mode 2775; made it 700"
  mkdir -m 0700 "$qemu_vmdirs/empty700"
  qemu_vm_accepted "empty 0700 directory" "$qemu_vmdirs/empty700" 700 "$qemu_vm_home" "$qemu_vmdirs/empty700"
  mkdir -m 0755 "$qemu_vmdirs/nohome755"
  qemu_vm_accepted "HOME unset with an empty 0755 directory" "$qemu_vmdirs/nohome755" 700 - \
    "$qemu_vmdirs/nohome755" "was mode 755; made it 700"
  mkdir -m 0755 "$qemu_vmdirs/linked755"
  ln -s "$qemu_vmdirs/linked755" "$qemu_vmdirs/linked755-link"
  qemu_vm_accepted "symlink to an empty 0755 directory" "$qemu_vmdirs/linked755" 700 "$qemu_vm_home" \
    "$qemu_vmdirs/linked755-link" "was mode 755; made it 700"

  # Names this harness writes, none from an earlier run of it: no .run.lock.
  mkdir -m 0700 "$qemu_vm_foreign"
  local qemu_vm_name
  for qemu_vm_name in id_vm id_vm.pub root.img BUILD_DONE image.stamp; do
    printf 'foreign %s\n' "$qemu_vm_name" >"$qemu_vm_foreign/$qemu_vm_name"
  done
  qemu_vm_refused "foreign 0700 directory with harness file names" "not empty and holds no .run.lock" \
    "$qemu_vm_foreign" "$qemu_vm_home" "$qemu_vm_foreign"
  mkdir -m 0755 "$qemu_vmdirs/unmarked"
  printf 'notes\n' >"$qemu_vmdirs/unmarked/notes.txt"
  qemu_vm_refused "unmarked 0755 directory with a file" "not empty and holds no .run.lock" \
    "$qemu_vmdirs/unmarked" "$qemu_vm_home" "$qemu_vmdirs/unmarked"
  mkdir -m 0755 "$qemu_vmdirs/locklink"
  : >"$qemu_vmdirs/locklink-target"
  ln -s "$qemu_vmdirs/locklink-target" "$qemu_vmdirs/locklink/.run.lock"
  qemu_vm_refused "0755 directory whose .run.lock is a symlink" "not empty and holds no .run.lock" \
    "$qemu_vmdirs/locklink" "$qemu_vm_home" "$qemu_vmdirs/locklink"
  printf 'plain\n' >"$qemu_vmdirs/plain-file"
  qemu_vm_refused "regular file" "not a directory you own" "$qemu_vmdirs/plain-file" "$qemu_vm_home" \
    "$qemu_vmdirs/plain-file"
  mkdir -p -- "${qemu_vm_h%/*}"
  mkdir -m 0700 -- "$qemu_vm_h"
  touch "$qemu_vm_h/.run.lock" "$qemu_vm_h/../.run.lock"
  # shellcheck disable=SC2016  # The wrapper prints the literal text $HOME.
  qemu_vm_refused "stand-in HOME" 'is $HOME or holds it' "$qemu_vm_h" "$qemu_vm_h" "$qemu_vm_h"
  # shellcheck disable=SC2016  # The wrapper prints the literal text $HOME.
  qemu_vm_refused "parent of the stand-in HOME" 'is $HOME or holds it' "${qemu_vm_h%/*}" "$qemu_vm_h" \
    "${qemu_vm_h%/*}"
  touch "$TMP_DIR/qemu_rebuild/.run.lock"
  qemu_vm_refused "parent of the fixture checkout" "holds the checkout" "$TMP_DIR/qemu_rebuild" "$qemu_vm_home" \
    "$TMP_DIR/qemu_rebuild"
  mkdir "$qemu_vm_sticky"
  chmod 1777 "$qemu_vm_sticky"
  touch "$qemu_vm_sticky/.run.lock"
  qemu_vm_refused "sticky 1777 directory" "sticky bit" "$qemu_vm_sticky" "$qemu_vm_home" "$qemu_vm_sticky"
  # A stub mountpoint reports this one fixture directory as a mount point; nothing is mounted.
  mkdir -m 0700 "$qemu_vmdirs/mounted"
  touch "$qemu_vmdirs/mounted/.run.lock"
  cat >"$qemu_vmdirs/mountpoint-bin/mountpoint" <<EOF
#!/usr/bin/env bash
[[ "\${!#}" == "$qemu_vmdirs/mounted" ]]
EOF
  chmod +x "$qemu_vmdirs/mountpoint-bin/mountpoint"
  qemu_vm_refused "stub mount point" "is a mount point" "$qemu_vmdirs/mounted" "$qemu_vm_home" \
    "$qemu_vmdirs/mounted" "$qemu_vmdirs/mountpoint-bin:"
  ln -s "$qemu_vm_foreign" "$qemu_vmdirs/foreign-link"
  qemu_vm_refused "symlink to the foreign 0700 directory" "not empty and holds no .run.lock" "$qemu_vm_foreign" \
    "$qemu_vm_home" "$qemu_vmdirs/foreign-link"
  ln -s "$qemu_vm_sticky" "$qemu_vmdirs/sticky-link"
  qemu_vm_refused "symlink to the sticky directory" "sticky bit" "$qemu_vm_sticky" "$qemu_vm_home" \
    "$qemu_vmdirs/sticky-link"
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

# An old local copy of the container image would test old packages, or fail on a key or a library it lacks.
docker_pull_dir="$TMP_DIR/docker_pull"
mkdir -p "$docker_pull_dir/bin"
cat >"$docker_pull_dir/bin/docker" <<'EOF'
#!/usr/bin/env bash
echo "docker $*" >>"$DOCKER_PULL_LOG"
EOF
chmod +x "$docker_pull_dir/bin/docker"
set +e
output="$(PATH="$docker_pull_dir/bin:$PATH" DOCKER_PULL_LOG="$docker_pull_dir/docker.log" \
  bash "$REPO_ROOT/tests/docker-arch.sh" 2>&1)"
status=$?
set -e
if [[ $status -eq 0 ]] && grep -q '^docker run --pull=always .* archlinux:latest ' "$docker_pull_dir/docker.log"; then
  pass "docker-arch.sh runs the current Arch container image"
else
  fail "docker-arch.sh container image (status=$status, docker=$(cat "$docker_pull_dir/docker.log" 2>&1), output=$output)"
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
    [[ " $* " == *" --root $dir/root "* && " $* " == *" --config $dir/pacman.conf "* &&
      " $* " == *" --cachedir $image_fixture "* ]] || return 1
    case " $* " in
      *" -Sw -- base fixture-desktop ") return 0 ;;
      *" -Sp --print-format $image_fixture/%f -- base fixture-desktop ")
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
    no-tmpfiles) [[ $status -ne 0 && ! -e "$called" && "$output" == *"cannot identify systemd's tmpfiles hook"* ]] ;;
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
for valid_spec in xfce:plasma+package xfce:plasma+lightdm xfce:plasma+autologin xfce:plasma+loginmode xfce:plasma+relogin xfce:plasma+recovery xfce:plasma+fix xfce:plasma+zsh xfce:plasma+fish xfce:plasma+gpg xfce:plasma+custom xfce:plasma+uwsm xfce:plasma+multiuser; do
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
  "lightxdm-uninstall|--help|0|Usage: bash $REPO_ROOT/uninstall.sh " \
  "lightxdm-autologin|--help|0|Usage: bash $REPO_ROOT/enable-autologin.sh "; do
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

# The installed package names its own commands in help, errors and hints; a checkout names bash and the path of the
# script. The copy stands in for the package: its two package paths point into TMP_DIR.
pkg_names_dir="$TMP_DIR/package_names"
mkdir -p "$pkg_names_dir/share" "$pkg_names_dir/bin" "$pkg_names_dir/home"
cp -R "$REPO_ROOT/install.sh" "$REPO_ROOT/uninstall.sh" "$REPO_ROOT/enable-autologin.sh" "$REPO_ROOT/lib" \
  "$REPO_ROOT/dotfiles" "$REPO_ROOT/pam" "$pkg_names_dir/share/"
cp "$REPO_ROOT"/bin/* "$pkg_names_dir/bin/"
sed -i "s#/usr/share/lightxdm\b#$pkg_names_dir/share#; s#/usr/bin/\\\$name#$pkg_names_dir/bin/\$name#" \
  "$pkg_names_dir/share/lib/common.sh"
pkg_names_report=""
pkg_names_check() { # share folder | launcher and options | status | stream that has the text | text; then VAR=value ...
  local share cmdline want_rc stream want rc=0 other=err
  IFS='|' read -r share cmdline want_rc stream want <<<"$1"
  local -a words
  read -r -a words <<<"$cmdline"
  env HOME="$pkg_names_dir/home" XDG_CONFIG_HOME="$pkg_names_dir/home/.config" XDG_STATE_HOME="$pkg_names_dir/home/.state" \
    LIGHTXDM_DIR="$share" "${@:2}" "$pkg_names_dir/bin/${words[0]}" "${words[@]:1}" \
    >"$pkg_names_dir/out" 2>"$pkg_names_dir/err" </dev/null || rc=$?
  if [[ $stream == err ]]; then
    other=out
    [[ "$(<"$pkg_names_dir/err")" == "$want" ]] || rc="$rc, wrong text"
  else
    grep -qF -- "$want" "$pkg_names_dir/out" || rc="$rc, text missing"
  fi
  if [[ "$rc" != "$want_rc" || -s "$pkg_names_dir/$other" ]]; then
    pkg_names_report+=" [$cmdline: status=$rc, out=$(head -n 3 "$pkg_names_dir/out"), err=$(head -n 3 "$pkg_names_dir/err")]"
  fi
}
for pkg_names_case in \
  "$pkg_names_dir/share|lightxdm-install --bogus|1|err|=> Unknown option: --bogus. See lightxdm-install --help" \
  "$pkg_names_dir/share|lightxdm-update --bogus|1|err|=> Unknown option: --bogus. See lightxdm-update --help" \
  "$pkg_names_dir/share|lightxdm-uninstall --bogus|1|err|=> Unknown option: --bogus. See lightxdm-uninstall --help" \
  "$pkg_names_dir/share|lightxdm-autologin --bogus|1|err|=> Unknown option: --bogus. See lightxdm-autologin --help" \
  "$pkg_names_dir/share|lightxdm-install --help|0|out|Usage: lightxdm-install [" \
  "$pkg_names_dir/share|lightxdm-uninstall --help|0|out|Usage: lightxdm-uninstall [" \
  "$pkg_names_dir/share|lightxdm-autologin --help|0|out|Usage: lightxdm-autologin <username> |" \
  "$REPO_ROOT|lightxdm-install --bogus|1|err|=> Unknown option: --bogus. See $(LC_ALL=C.UTF-8 printf 'bash %q' "$REPO_ROOT/install.sh") --help" \
  "$REPO_ROOT|lightxdm-update --bogus|1|err|=> Unknown option: --bogus. See $(LC_ALL=C.UTF-8 printf 'bash %q' "$REPO_ROOT/install.sh") --update --help"; do
  pkg_names_check "$pkg_names_case"
done
# The reports name the package's update command too.
mkdir -p "$pkg_names_dir/home/.state/lightxdm"
printf 'de=i3\nno_packages=1\n' >"$pkg_names_dir/home/.state/lightxdm/install-choices"
printf 'de=i3\nupdate=1\nstarted=1700000000\n' >"$pkg_names_dir/home/.state/lightxdm/install-pending"
printf 'gnome\n' >"$pkg_names_dir/pam-keyring"
printf '# packaged login\n' >"$pkg_names_dir/login"
printf '# login before lightXDM\n' >"$pkg_names_dir/login.lightxdm.bak"
: >"$pkg_names_dir/login.pacnew"
for pkg_names_case in \
  "--doctor|1|out|Install state: FAIL (lightxdm-update did not finish" \
  "--status|0|out|$pkg_names_dir/login looks package-replaced (run lightxdm-update)"; do
  pkg_names_check "$pkg_names_dir/share|lightxdm-install $pkg_names_case" LOGIN_FILE="$pkg_names_dir/login" \
    PAM_KEYRING_STATE="$pkg_names_dir/pam-keyring" STUB_PACMAN_OWNER=util-linux \
    STUB_PACMAN_BACKUP="$pkg_names_dir/login [unmodified]"
done
pkg_names_hint="$(
  # shellcheck source=lib/common.sh disable=SC1091
  source "$pkg_names_dir/share/lib/common.sh"
  # shellcheck disable=SC2034 # read by script_cmd
  SCRIPT_DIR="$pkg_names_dir/share"
  script_cmd install.sh --update
  printf '|'
  script_cmd install.sh
  printf '|'
  rm "$pkg_names_dir/bin/lightxdm-update"
  script_cmd install.sh --update
)" || pkg_names_report+=" [script_cmd failed]"
[[ "$pkg_names_hint" == "lightxdm-update|lightxdm-install|bash $(LC_ALL=C.UTF-8 printf %q "$pkg_names_dir/share/install.sh") --update" ]] ||
  pkg_names_report+=" [hints: $pkg_names_hint]"
unset -f pkg_names_check
rm -rf -- "$pkg_names_dir"
if [[ -z "$pkg_names_report" ]]; then
  pass "the installed package names lightxdm-* in help, errors and hints, and a checkout names its scripts"
else
  fail "names of the package's commands:$pkg_names_report"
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
    'auth       [default=ignore]   pam_gnome_keyring.so' \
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
            if [[ "$out_text" != *"Usage: bash $REPO_ROOT/uninstall.sh "* ]]; then
              report+=" [control $launcher $args_str: unexpected help]"
            fi
            ;;
          autologin-help)
            if [[ "$out_text" != *"Usage: bash $REPO_ROOT/enable-autologin.sh "* ]]; then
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
# stays read-only and independent of user home directories, and names one preview for every setup, without --no-keyring.
note_dir="$TMP_DIR/pacnew_note"
mkdir -p "$note_dir" "$note_dir/user_home/.local/state/lightxdm" "$TMP_DIR/pacnew_note_before"
printf 'de=xfce\nno_packages=1\nno_keyring=1\n' >"$note_dir/user_home/.local/state/lightxdm/install-choices"
printf 'login-body\n' >"$note_dir/login"
note_head="lightXDM: $note_dir/login.pacnew is waiting. If you take it over $note_dir/login unchanged (for example with pacdiff), run lightxdm-update as the machine login owner afterwards"
note_tail="Or preview an automatic takeover from that account with: lightxdm-install --pam-only --take-pacnew --dry-run"
note_report=""
note_disk="lightxdm-install --disk-password on as the machine login owner to let the disk passphrase open the desktop again"
for note_case in "none|||" "pacnew-only|pacnew||" "record-only||gnome|" "gnome-only|||gnome" \
  "record-and-gnome||gnome|gnome" "both-keyring|pacnew|gnome|" "both-keyring-kwallet|pacnew|kwallet|" \
  "both-gnome|pacnew||gnome" "both-all|pacnew|gnome|gnome" "disk-only||||disk" "both-disk|pacnew|||disk" \
  "both-keyring-disk|pacnew|gnome||disk"; do
  IFS='|' read -r note_name note_pacnew note_record note_gnome note_line <<<"$note_case"
  printf 'login-body\n%s' "${note_line:+-auth      [default=ignore] pam_systemd_loadkey.so$'\n'}" >"$note_dir/login"
  rm -f -- "$note_dir/login.pacnew" "$note_dir/pam-keyring" "$note_dir/gnome-session-type.conf"
  [[ -z "$note_pacnew" ]] || printf 'pacnew-body\n' >"$note_dir/login.pacnew"
  [[ -z "$note_record" ]] || printf '%s\n' "$note_record" >"$note_dir/pam-keyring"
  [[ -z "$note_gnome" ]] || printf 'XDG_SESSION_TYPE DEFAULT=wayland\n' >"$note_dir/gnome-session-type.conf"
  cp -R -- "$note_dir" "$TMP_DIR/pacnew_note_before/$note_name"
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
  if [[ $note_home_status -ne $status || "$note_home_out" != "$note_out" ]]; then
    note_report+=" [$note_name-home: status=$status/$note_home_status, out=$note_out, home_out=$note_home_out]"
  fi
  diff -r -- "$TMP_DIR/pacnew_note_before/$note_name" "$note_dir" >/dev/null || note_report+=" [$note_name-mutated]"
  case "$note_name" in
    both-keyring | both-keyring-kwallet)
      note_want="$note_head to restore your configured PAM settings (keyring unlock if enabled). $note_tail"
      ;;
    both-gnome)
      note_want="$note_head so GNOME starts on Wayland on TTY1 again. $note_tail"
      ;;
    both-all)
      note_want="$note_head to restore your configured PAM settings (keyring unlock if enabled, and GNOME Wayland startup on TTY1). $note_tail"
      ;;
    both-disk)
      note_want="${note_head%lightxdm-update*}$note_disk. $note_tail"
      ;;
    both-keyring-disk)
      note_want="$note_head to restore your configured PAM settings (keyring unlock if enabled), then $note_disk. $note_tail"
      ;;
    *) note_want="" ;;
  esac
  [[ $status -eq 0 && "$note_out" == "$note_want" && "$note_out" != *"--no-keyring"* ]] ||
    note_report+=" [$note_name: status=$status, output=$note_out]"
done
note_exec="$(sed -n 's/^Exec = //p' "$REPO_ROOT/alpm/lightxdm-login-pacnew.hook")"
if [[ "$note_exec" != "/usr/bin/sh /usr/share/lightxdm/pam/login-pacnew-note.sh" ]]; then
  note_report+=" [hook Exec: $note_exec]"
fi
if [[ -z "$note_report" ]]; then
  pass "the login.pacnew hook note prints only while a .pacnew and the keyring record, the GNOME session-type config or the disk password exist, stays read-only and home-independent, and names one takeover preview without --no-keyring"
else
  fail "login.pacnew hook note:$note_report"
fi

update_exec="$(sed -n 's/^Exec = //p' "$REPO_ROOT/alpm/zzz-lightxdm-update.hook")"
if [[ "$update_exec" == "/usr/bin/env -i PATH=/usr/local/sbin:/usr/local/bin:/usr/bin /usr/bin/bash /usr/share/lightxdm/lib/package-update.sh" ]]; then
  pass "the package update hook runs lib/package-update.sh with a clean environment"
else
  fail "package update hook Exec: $update_exec"
fi

package_update_case() (
  set -e
  # shellcheck source=tests/docker-arch.sh disable=SC1091
  source "$REPO_ROOT/tests/docker-arch.sh"
  local row="$1" dir="$TMP_DIR/package-update-$1" source_tree="$REPO_ROOT"
  local files="$dir/files" bin="$dir/bin" REPO_ROOT="$dir/package"
  local etc="$files/etc" amy="$files/amy" bob="$files/bob" templates="$REPO_ROOT/dotfiles"
  local tty="$etc/lightxdm/tty1-login" dropin="$etc/getty.d/lightxdm-autologin.conf"
  local desktop=lightxdm-gpg-agent-tty.desktop
  # These turn the start block of this version into the one of v1.7.1 and that of v1.6.2. Their checksums in
  # lib/shell-hooks.sh prove these copies.
  local block_171 block_162
  block_171="$(<"$source_tree/tests/start-block-171.sed")"
  block_162="$block_171"$'\n''/# The graphics driver can load later/,/^$/d'
  mkdir -p "$bin" "$REPO_ROOT" "$etc/lightxdm" "$etc/getty.d" "$files"/{home,runtime}
  chmod 700 "$files/runtime"
  cp -R "$source_tree"/{install.sh,enable-autologin.sh,lib,dotfiles} "$REPO_ROOT/"
  export PATH="$bin:$STUB_BIN:$PATH" HOME="$files/home" XDG_RUNTIME_DIR="$files/runtime"
  export XDG_CONFIG_HOME="$HOME/.config" XDG_STATE_HOME="$HOME/.local/state"
  local -a paths=(
    LOGIN_FILE="$etc/login" MACHINE_OWNER_FILE="$etc/lightxdm/owner-uid"
    AUTOLOGIN_DROPIN_DIR="$etc/getty.d" OVERRIDE_DIR="$etc/getty.d" POLKIT_RULE="$etc/polkit.rules"
    GNOME_SESSION_TYPE_DEST="$etc/lightxdm/gnome-session-type.conf" PAM_KEYRING_STATE="$etc/lightxdm/pam-keyring"
    PAM_LOGIN_BASE_STATE="$etc/lightxdm/pam-login-base" DM_STATE_FILE="$etc/lightxdm/disabled-display-managers"
    DISPLAY_MANAGER_LINK="$etc/display-manager.service" SYSTEMD_UNIT_DIRS="$etc/systemd" SYSTEMD_RUN_DIR="$files/run"
    SDDM_CONF_DIRS="$etc/sddm.conf.d" SDDM_CONF="$etc/sddm.conf" LIGHTDM_CONF_DIRS="$etc/lightdm.conf.d"
    LIGHTDM_CONF="$etc/lightdm.conf" GDM_CUSTOM_CONF="$etc/custom.conf" LXDM_CONF="$etc/lxdm.conf"
    LOCALE_CONF="$etc/locale.conf" VCONSOLE_CONF="$etc/vconsole.conf" SESSION_ROOT="$SESSION_ROOT"
    STUB_LOG="$files/tools.log" TMPDIR="$dir" ZSHENV_FILE="$etc/zshenv" XDG_RUNTIME_DIR="$XDG_RUNTIME_DIR"
  )
  write_stock_login "$etc/login"
  echo 2101 >"$etc/lightxdm/owner-uid"
  printf '%s\n' service:x:999:999::/:/usr/bin/nologin git:x:998:998::/:/usr/bin/git-shell >"$bin/passwd"
  cat >"$bin/getent" <<'EOF'
#!/usr/bin/env bash
[[ "$1" == passwd ]] || exit 2
# The owner is available by UID even when absent from the list.
awk -F: -v key="${2-}" 'key == "" ? $3 != 2101 : ($3 == key || $1 == key)' "${0%/*}/passwd"
EOF
  # Keep the test paths even after setpriv clears the environment. Some containers deny user namespaces.
  # shellcheck disable=SC2016  # The stand-in expands its own arguments.
  {
    echo '#!/usr/bin/env bash'
    echo 'IFS=: read -r _ _ uid gid _ home _ < <(getent passwd "$2") || exit 1'
    echo '[[ "$uid" -gt 1000 && "$4" == "$gid" && " $* " == *" HOME=$home "* ]] || exit 1'
    if command -p unshare --map-user 2101 --map-group 2101 -- true 2>/dev/null; then
      printf 'exec %q "${@:1:7}" env ' "$STUB_BIN/setpriv"
    else
      echo '[[ "$1 $3 $5 $6 $7" == "--reuid --regid --init-groups --reset-env --" ]] || exit 1'
      printf 'exec env -i '
    fi
    printf '%q ' "${paths[@]}"
    echo '"${@:8}"'
  } >"$bin/setpriv"
  chmod +x "$bin"/{getent,setpriv}

  package_home() (
    export HOME="$files/$1"
    export XDG_CONFIG_HOME="$HOME/.config" XDG_STATE_HOME="$HOME/.local/state"
    mkdir -p "$HOME"
    printf '%s:x:%s:100::%s:/bin/bash\n' "$1" "$2" "$HOME" >>"$bin/passwd"
    [[ "$1" != guest ]] || return 0
    case "$row-$1" in
      xdg-amy) export XDG_STATE_HOME="$files/state" XDG_CONFIG_HOME="$files/config" ;;
      xdg-bob) export XDG_CONFIG_HOME="$HOME" ;;
    esac
    copy_dotfiles xfce
    save_install_choices xfce 1 "" 1
    # These rows see two releases in succession.
    if [[ "$row" == custom || "$row" == notices ]]; then
      write_v110_bash_profile "$HOME/.bash_profile"
      record_dotfile "$HOME/.bash_profile"
    fi
  )

  local owner="lightXDM: no account is recorded as the machine login owner,"
  owner+=" so updates leave the shared login settings as they are."
  owner+=" Run in a terminal as the account that set lightXDM up, and answer y: lightxdm-update"
  local renewed="lightXDM: renewed the login files of amy."
  local left="stay as they are, for example because they were edited. Run as that account: lightxdm-update"
  local pending="lightXDM: some login files of"

  # Start with the entire machine before the hook, then change just the files allowed to differ.
  expect_hook() {
    local step="$1" want="$dir/want-$1" rc=0
    shift
    cp -a "$files" "$want"
    case "$step" in
      accounts | custom | deleted | failure | security | owner)
        (
          local HOME="$want/amy" XDG_STATE_HOME="$want/amy/.local/state"
          cat "$templates/.bash_profile" >"$HOME/.bash_profile"
          record_dotfile "$HOME/.bash_profile"
          if [[ "$step" == accounts ]]; then
            cat "$templates/.gpg-agent-gnome" >"$HOME/.gpg-agent-gnome"
            record_dotfile "$HOME/.gpg-agent-gnome"
            cat "$templates/.xinitrc-xfce" >"$HOME/.xinitrc"
            record_dotfile "$HOME/.xinitrc"
          fi
        )
        ;;
      xdg)
        cat "$templates/$desktop" >"$want/config/autostart/$desktop"
        local sum
        sum="$(sha256sum <"$templates/$desktop")"
        sed -i '/  .*\/autostart\//d' "$want/state/lightxdm/installed-dotfiles"
        printf '%s  %s\n' "${sum%% *}" "$files/config/autostart/$desktop" >>"$want/state/lightxdm/installed-dotfiles"
        cat "$templates/$desktop" >"$want/bob/autostart/$desktop"
        HOME="$want/bob" XDG_STATE_HOME="$want/bob/.local/state" record_dotfile "$want/bob/autostart/$desktop"
        ;;
      tty)
        sed 's/^picture=arch$/picture=tux/' "$REPO_ROOT/lib/tty1-login.sh" >"$want/etc/lightxdm/tty1-login"
        ;;&
      tty | autologin)
        tty1_prompt_dropin_text >"$want/etc/getty.d/10-lightxdm-prompt.conf"
        echo 'systemctl daemon-reload' >>"$want/tools.log"
        ;;
    esac
    if [[ "$step" == accounts || "$step" == zsh ]]; then
      { echo '# keep'; print_managed_shell_hook zsh; } >"$want/amy/.zprofile"
      print_managed_shell_hook fish >"$want/amy/.config/fish/config.fish"
    fi
    : >"$dir/expected"
    [[ $# -eq 0 ]] || printf '%s\n' "$@" >"$dir/expected"
    (cd "$want" && file_state . && find . -type d -printf '%m %p\n' | LC_ALL=C sort) >"$dir/wanted-files"
    env -i PATH="$PATH" "${paths[@]}" bash "$REPO_ROOT/lib/package-update.sh" >"$dir/output" 2>&1 </dev/null || rc=$?
    (cd "$files" && file_state . && find . -type d -printf '%m %p\n' | LC_ALL=C sort) >"$dir/actual-files"
    local report=""
    diff -u "$dir/expected" "$dir/output" || report+=" output"
    diff -u "$dir/wanted-files" "$dir/actual-files" || report+=" files"
    if [[ $rc -ne 0 || -n "$report" ]]; then
      echo "$step: status=$rc, differences:$report"
      return 1
    fi
  }

  # The installed copies are in the shipped history. Only this temporary package has the newer templates.
  case "$row" in
    accounts)
      package_home amy 2101
      package_home root 0
      package_home guest 2103
      cp "$amy/.bash_profile" "$files/guest/"
      { echo '# keep'; print_managed_shell_hook zsh | sed "$block_162"; } >"$amy/.zprofile"
      chmod 640 "$amy/.zprofile"
      mkdir "$amy/.config/fish"
      print_managed_shell_hook fish | sed "$block_171" >"$amy/.config/fish/config.fish"
      echo '# next helper' >>"$templates/.gpg-agent-gnome"
      echo '# next launcher' >>"$templates/.xinitrc-xfce"
      SCRIPT_DIR="$REPO_ROOT" package_home bob 2102
      echo '# mine' >>"$bob/.bash_profile"
      echo '# next profile' >>"$templates/.bash_profile"
      expect_hook accounts "$renewed" "$pending bob $left"
      expect_hook again "$pending bob $left"
      if [[ $EUID -eq 0 ]]; then
        # The installer refuses root. Exercise the same home step in a root-run container.
        HOME="$bob" XDG_CONFIG_HOME="$bob/.config" XDG_STATE_HOME="$bob/.local/state" \
          SCRIPT_DIR="$REPO_ROOT" UPDATE_RUN=1 copy_dotfiles xfce
      else
        setpriv --reuid 2102 --regid 100 --init-groups --reset-env -- \
          env PATH="$PATH" HOME="$bob" USER=bob XDG_CONFIG_HOME="$bob/.config" XDG_STATE_HOME="$bob/.local/state" \
          bash "$REPO_ROOT/install.sh" --update </dev/null
      fi
      cmp "$dir/want-again/bob/.bash_profile" "$bob/.bash_profile"
      cmp "$templates/.bash_profile" "$bob/.bash_profile.lightxdm-new"
      expect_hook offered
      { echo '# keep'; print_managed_shell_hook zsh | sed "$block_162"; } >"$amy/.zprofile"
      expect_hook zsh "$renewed"
      # A dismissed text is not offered again, a newer one is.
      rm -- "$bob/.bash_profile.lightxdm-new"
      expect_hook dismissed
      sed -i '/^amy:/d' "$bin/passwd"
      echo '# another release' >>"$templates/.bash_profile"
      expect_hook newer-text "$pending bob $left"
      ;;
    changed)
      # Each account has one thing that shows a user's hand, or a record that proves nothing. An older lightXDM offered
      # the current text to the account offer already, so nothing is left there.
      local account uid=2200
      for account in dangling link locator mode offer record waiting; do
        package_home "$account" $((++uid))
      done
      ln -s nowhere "$files/dangling/.bash_profile.lightxdm-new"
      ln "$files/link/.bash_profile" "$files/link/second-name"
      printf '# a note\n/elsewhere\n' >"$files/locator/.lightxdm-state-home"
      chmod 600 "$files/mode/.bash_profile"
      sed -i '/  \.bash_profile$/d' "$files/record/.local/state/lightxdm/installed-dotfiles"
      echo '# merged' >"$files/waiting/.bash_profile.lightxdm-new"
      echo '# next profile' >>"$templates/.bash_profile"
      echo '# mine' >>"$files/offer/.bash_profile"
      cp "$templates/.bash_profile" "$files/offer/.bash_profile.lightxdm-new"
      for account in block desktop emptied hook; do
        SCRIPT_DIR="$REPO_ROOT" package_home "$account" $((++uid))
      done
      print_managed_shell_hook zsh | sed "$block_162; 3i# mine" >"$files/block/.zprofile"
      cat "$templates/.xinitrc-lxqt" >"$files/desktop/.xinitrc"
      HOME="$files/desktop" XDG_STATE_HOME="$files/desktop/.local/state" record_dotfile "$files/desktop/.xinitrc"
      mkdir "$files/emptied/.config/fish"
      printf '%s\n' "$SHELL_HOOK_BEGIN" "$SHELL_HOOK_END" >"$files/emptied/.config/fish/config.fish"
      print_managed_shell_hook zsh | sed "$block_162" >"$files/hook/.zprofile"
      ln "$files/hook/.zprofile" "$files/hook/second-name"
      expect_hook changed "$pending block, dangling, desktop, emptied, hook, link, locator, mode, record, waiting $left"
      ;;
    xdg)
      package_home amy 2101
      package_home bob 2102
      echo '# next entry' >>"$templates/$desktop"
      expect_hook xdg "lightXDM: renewed the login files of amy, bob."
      ;;
    custom)
      local own="$amy/.config/lightxdm/.xinitrc-xfce"
      mkdir -p "${own%/*}"
      printf '# my template\nexec startxfce4\n' >"$own"
      package_home amy 2101
      echo '# my change' >>"$own"
      expect_hook custom "$renewed"
      rm -- "$own"
      echo '# another release' >>"$templates/.bash_profile"
      expect_hook deleted "$renewed" "$pending amy $left"
      ;;
    newer)
      package_home amy 2101
      echo '# future release' >>"$amy/.bash_profile"
      HOME="$amy" XDG_STATE_HOME="$amy/.local/state" record_dotfile "$amy/.bash_profile"
      expect_hook newer "$pending amy $left"
      ;;
    unfinished)
      package_home amy 2101
      HOME="$amy" XDG_STATE_HOME="$amy/.local/state" write_install_pending xfce
      mkdir -p "$bob/.config/lightxdm"
      echo 'exec missing-lightxdm-desktop' >"$bob/.config/lightxdm/.xinitrc-xfce"
      package_home bob 2102
      echo '# next profile' >>"$templates/.bash_profile"
      expect_hook unfinished "$pending amy, bob $left"
      ;;
    failed | output)
      package_home amy 2101
      echo '# next profile' >>"$templates/.bash_profile"
      if [[ "$row" == failed ]]; then
        # A failed rename works even when root can write a read-only folder.
        printf '#!/bin/bash\nexit 1\n' >"$bin/mv"
        chmod +x "$bin/mv"
        expect_hook rename "$pending amy $left"
        rm -- "$bin/mv"
        if [[ $EUID -ne 0 ]]; then # root writes into any folder
          chmod 500 "$amy/.local/state/lightxdm"
          expect_hook state "$pending amy $left"
          chmod 700 "$amy/.local/state/lightxdm" "$dir/want-state/amy/.local/state/lightxdm"
        fi
        cp "$templates/.xinitrc-xfce" "$dir/"
        echo 'if true; then' >>"$templates/.xinitrc-xfce"
        expect_hook syntax "$pending amy $left"
        cp "$dir/.xinitrc-xfce" "$templates/"
        printf '#!/bin/bash\nexit 1\n' >"$bin/setpriv"
        expect_hook setpriv "$pending amy $left"
      else
        cat >"$bin/setpriv" <<'EOF'
#!/usr/bin/env bash
touch "${0%/*}/called"
printf '\033[31mhome output\n'
printf '\033[31mhome error\n' >&2
exit 64
EOF
        expect_hook output
        [[ -e "$bin/called" ]] || { echo "setpriv was never called"; return 1; }
      fi
      ;;
    tty)
      local tty_failed="lightXDM: could not renew the files of the TTY1 login, so TTY1 starts as before."
      tty_failed+=" Run as the machine login owner: lightxdm-update"
      printf "ExecStart=-/usr/bin/agetty --skip-login --login-program %s -o '-- amy' --noclear\n" "$tty" >"$dropin"
      sed 's/^picture=arch$/picture=tux/' "$REPO_ROOT/lib/tty1-login.sh" >"$tty"
      chmod 755 "$tty"
      sed -i '2i# next release' "$REPO_ROOT/lib/tty1-login.sh"
      package_home amy 2101
      echo '# next profile' >>"$templates/.bash_profile"
      printf '#!/bin/bash\n[[ "$*" != *tty1-login* ]] || exit 1\nexec /usr/bin/mv "$@"\n' >"$bin/mv"
      chmod +x "$bin/mv"
      expect_hook failure "$renewed" "$tty_failed"
      rm -- "$bin/mv"
      local added="lightXDM: added $etc/getty.d/10-lightxdm-prompt.conf, so TTY1 no longer waits for other services."
      expect_hook tty "lightXDM: renewed the TTY1 start script." "$added"
      expect_hook current
      echo '# mine' >>"$tty"
      expect_hook edited
      ln -sfn /dev/null "$etc/getty.d/10-lightxdm-prompt.conf"
      expect_hook masked
      rm -- "$etc/getty.d/10-lightxdm-prompt.conf"
      # shellcheck disable=SC2016  # systemd expands $TERM.
      printf '[Service]\nExecStart=\nExecStart=-/usr/bin/agetty --autologin amy --noclear %%I $TERM\n' >"$dropin"
      expect_hook autologin "$added"
      ;;
    legacy)
      printf '[Service]\nExecStart=\nExecStart=-/usr/bin/agetty --autologin amy --noclear %%I linux\n' >"$etc/getty.d/override.conf"
      rm -- "$etc/lightxdm/owner-uid"
      expect_hook unassigned "$owner"
      echo 2101 >"$etc/lightxdm/owner-uid"
      expect_hook autologin "lightXDM: added $etc/getty.d/10-lightxdm-prompt.conf, so TTY1 no longer waits for other services."
      ;;
    notices)
      rm -- "$etc/lightxdm/owner-uid"
      expect_hook clean
      package_home amy 2104
      echo gnome >"$etc/lightxdm/pam-keyring"
      expect_hook owner "$renewed" "$owner"
      echo 'auth       optional   pam_gnome_keyring.so' >>"$etc/login"
      echo '# another release' >>"$templates/.bash_profile"
      local security="lightXDM: $etc/login has a keyring line of an older lightXDM,"
      security+=" which accepts a wrong password when no other rule decides."
      security+=" Run in a terminal as the account that set lightXDM up, and answer y if it asks: lightxdm-update"
      expect_hook security "$renewed" "$security"
      echo 2104 >"$etc/lightxdm/owner-uid"
      expect_hook recorded-owner "$security"
      ;;
  esac
)
for update_row in \
  "accounts|renews old copies and start blocks, names an edited file until --update offered the text, skips root and other homes" \
  "changed|leaves a file or start block with a user's change, or without a sound record, alone" \
  "xdg|uses the recorded state and config folders" \
  "custom|keeps the user's launcher after the template changes or disappears" \
  "newer|reports and keeps a recorded file from a newer release" \
  "unfinished|leaves a pending install and a desktop with a missing command alone" \
  "failed|reports a failed write, a broken template and a failed setpriv without claiming renewal" \
  "output|keeps account output off the terminal" \
  "tty|renews only an older TTY1 script, keeps the picture and reports a failure last" \
  "legacy|adds the prompt beside override.conf only with a recorded owner" \
  "notices|stays quiet on a clean machine and puts owner or keyring advice last"; do
  set +e
  update_report="$(package_update_case "${update_row%%|*}" 2>&1)"
  status=$?
  set -e
  if [[ $status -eq 0 ]]; then
    pass "package update ${update_row#*|}"
  else
    fail "package update ${update_row%%|*} (status=$status, output=$update_report)"
  fi
done
unset -f package_update_case

# Post-transaction login check, with a passwd entry and a non-privileged stand-in for setpriv.
login_check_case() (
  # shellcheck source=tests/docker-arch.sh disable=SC1091
  source "$REPO_ROOT/tests/docker-arch.sh"
  local group="$1" dir="$TMP_DIR/login-check-$1" out rc rule control
  local root="$dir/machine" bin="$dir/bin" home="$dir/machine/home"
  local login="$root/etc/pam.d/login" security="$root/usr/lib/security" vendor="$root/usr/lib/pam.d"
  local header='lightXDM: the next login on TTY1 would fail. Repair this before you log out or restart:'
  # What pacman names on standard input: the files of the transaction that match a target of the hook.
  local targets=$'usr/lib/libc.so.6\nusr/bin/lightxdm-test-tool\n'
  local desktop='The desktop of amy has lost a program that it starts. As that account, lightxdm-install --doctor names it.'
  local absent='needs the module pam_tally2.so, which is not installed.'
  mkdir -p "$bin" "$security" "$vendor" "$root/etc"/{lightxdm,pam.d} "$home"/{.config/lightxdm,.local/state,runtime}
  printf '2101\n' >"$root/etc/lightxdm/owner-uid"
  printf 'amy:x:2101:2102::%s:%s\n' "$home" "$root/shell" >"$root/passwd"
  printf '%s\n' "$root/shell" >"$root/etc/shells"
  touch "$root/shell" "$security"/{pam_unix.so,pam_shells.so,pam_missing_lib.so,pam_unknown_lib.so}
  chmod +x "$root/shell"
  printf 'auth required pam_unix.so\n' >"$login"
  printf 'exec lightxdm-test-desktop\n' >"$home/.xinitrc"
  # If a launcher runs a command, the unexpected write shows up in the snapshot.
  for rule in startx X lightxdm-test-desktop; do
    cat >"$bin/$rule" <<'STUB'
#!/bin/bash
touch "$HOME/ran-a-program"
STUB
    chmod +x "$bin/$rule"
  done
  # For a program the answer of the loader is a file; without one nothing can be said about the program.
  mkdir "$dir/loader"
  cat >"$bin/ldd" <<'STUB'
#!/bin/bash
if [[ "$1 $2" == '-d --' ]]; then
  [[ ! -e "${0%/*}/slow-${3##*/}" ]] || sleep 3
  exec cat -- "${0%/*}/../loader/${3##*/}"
fi
case "${2##*/}" in
  pam_missing_lib.so) printf '\tlibbefore.so => /usr/lib/libbefore.so (0x123)\n\tlibgone.so => not found\n' ;;
  pam_unknown_lib.so) echo 'not a dynamic executable' >&2; exit 1 ;;
  pam_unix.so | pam_shells.so) printf '\tlibpam.so.0 => /usr/lib/libpam.so.0 (0x123)\n' ;;
  *) touch "$HOME/ldd-inspected-an-unexpected-module"; exit 1 ;;
esac
STUB
  cat >"$bin/getent" <<'STUB'
#!/bin/bash
[[ "$*" == 'passwd 2101' && "${LOOKUP_BOUNDED:-}" == yes ]] || exit 1
cat -- "$SESSION_ROOT/passwd"
STUB
  cat >"$bin/timeout" <<'STUB'
#!/bin/bash
case "$4" in
  getent) [[ "$1 $2 $3" == '-k 1 3' ]] || exit 1; export LOOKUP_BOUNDED=yes ;;
  readlink) [[ "$1 $2 $3" == '-k 1 3' ]] || exit 1; set -- -k 1 0.3 "${@:4}" ;;
  setpriv) [[ "$1 $2 $3" == '-k 1 10' ]] || exit 1; [[ ! -e "${0%/*}/short" && ! -e "${0%/*}/short-home" ]] || set -- -k 1 1 "${@:4}" ;;
  */bash) [[ "$1 $2 $3" == '-k 1 20' ]] || exit 1; [[ ! -e "${0%/*}/short" ]] || set -- -k 1 1 "${@:4}" ;;
esac
exec /usr/bin/timeout "$@"
STUB
  cat >"$bin/setpriv" <<'STUB'
#!/bin/bash
case "$*" in
  '--reuid 2101 --regid 2102 --init-groups --reset-env -- env PATH='*) ;;
  *) exit 1 ;;
esac
[[ "$(readlink /proc/$$/fd/0)" == /dev/null && ! -t 1 && ! -t 2 ]] || exit 1
# Emit hostile text even on success. The hook only gets the exit status.
printf '\033[31mhome output\n'
printf '\033[31mhome error\n' >&2
touch "${0%/*}/called"
exec "${@:8}"
STUB
  cat >"$bin/pacman" <<'STUB'
#!/bin/bash
[[ "$1 $2" == '-Qo --' && "$LC_ALL" == C ]] || exit 1
case "$3" in
  */home/* | */link/*) touch "${0%/*}/called-for-the-home" ;;
  */kwin_wayland) echo "$3 is owned by kwin 6.8.4-3" ;;
  /usr/lib/libQt6Qml.so.6) echo "$3 is owned by qt6-declarative 6.11.1-1" ;;
  *) echo "error: No package owns $3" >&2; exit 1 ;;
esac
STUB
  chmod +x "$bin"/{getent,ldd,timeout,setpriv,pacman}
  local -a launch=(env -i HOME="$home" PATH="$bin:$STUB_BIN:/usr/bin:/bin"
    XDG_CONFIG_HOME="$home/.config" XDG_STATE_HOME="$home/.local/state" XDG_RUNTIME_DIR="$home/runtime"
    SESSION_ROOT="$root" LOGIN_FILE="$login" MACHINE_OWNER_FILE="$root/etc/lightxdm/owner-uid"
    TMPDIR="$dir" bash "$REPO_ROOT/lib/login-check.sh")

  login_check_snapshot() {
    file_state "$root"
    find "$root" -printf '%p %m %T@ %C@\n' | LC_ALL=C sort
  }

  expect_login_check() {
    local label="$1" detail="${2:-}" expected=""
    [[ -z "$detail" ]] || expected="$header"$'\n  '"$detail"
    login_check_snapshot >"$dir/before"
    rc=0
    out="$("${launch[@]}" <<<"$targets" 2>&1)" || rc=$?
    login_check_snapshot >"$dir/after"
    diff -u "$dir/before" "$dir/after" || return 1
    if [[ $rc -ne 0 || "$out" != "$expected" ]]; then
      printf '%s: status=%s, expected %q, got %q\n' "$label" "$rc" "$expected" "$out"
      return 1
    fi
  }

  case "$group" in
    controls)
      expect_login_check healthy || return 1
      for control in required requisite '[success=1 default=bad]' '[module_unknown = die default=ignore]'; do
        printf 'auth %s pam_tally2.so\n' "$control" >"$login"
        expect_login_check "$control" "$login $absent" || return 1
      done
      for control in sufficient optional '[success=1 default=ignore]' '[module_unknown=ignore default=bad]' \
        '[module_unknown=ok default=bad]' '[module_unknown=done default=bad]' '[module_unknown=1 default=bad]'; do
        printf 'auth %s pam_tally2.so\n' "$control" >"$login"
        expect_login_check "$control" || return 1
      done
      # The success of an earlier rule of the same type can end the stack or jump over the rules that follow.
      printf '%s\n' 'auth sufficient pam_unix.so' 'auth required pam_tally2.so' >"$login"
      expect_login_check after-sufficient || return 1
      printf '%s\n' 'auth [success=2 default=ignore] pam_unix.so' 'auth optional pam_unix.so' 'auth required pam_tally2.so' >"$login"
      expect_login_check jumped-over || return 1
      printf '%s\n' 'auth [default=1 success=ignore] pam_unix.so' 'auth required pam_tally2.so' >"$login"
      expect_login_check jumped-over-after-a-failure || return 1
      printf '%s\n' 'auth requisite pam_missing_lib.so' >>"$login"
      expect_login_check after-the-jump "$login needs the module pam_missing_lib.so, which needs the missing library libgone.so." || return 1
      printf '%s\n' 'auth sufficient pam_unix.so' 'account required pam_tally2.so' >"$login"
      expect_login_check other-type "$login $absent" || return 1
      printf '%s\n' '-auth required pam_tally2.so' >"$login"
      expect_login_check dash "$login $absent" || return 1
      # libpam knows the words in brackets only in small letters, and every result of a control that it cannot read is bad.
      for control in '[DEFAULT=IGNORE]' '[success=ok default]'; do
        printf 'auth %s pam_tally2.so\n' "$control" >"$login"
        expect_login_check "$control" "$login $absent" || return 1
      done
      # It reads a backslash at the end of a line as a space.
      printf '%s\n' "auth required\\" 'pam_tally2.so' >"$login"
      expect_login_check continued "$login $absent" || return 1
      printf '%s\n' 'password required pam_tally2.so' 'password include gone' "auth required /usr/lib/\$ISA/pam_tally2.so" \
        'auth required pam_unknown_lib.so' >"$login"
      expect_login_check password-and-unknown || return 1
      printf 'session required %s/pam_missing_lib.so\n' "$security" >"$login"
      expect_login_check dependency "$login needs the module $security/pam_missing_lib.so, which needs the missing library libgone.so." || return 1
      printf 'auth required pam_%s.so\n' $'\e' >"$login"
      expect_login_check escaped-module "$login needs the module \$'pam_\\E.so', which is not installed." || return 1
      ;;
    includes)
      printf 'auth required pam_tally2.so\n' >"$root/etc/pam.d/common"
      printf 'auth include common\naccount requisite pam_not_on_auth_stack.so\n' >"$root/etc/pam.d/left"
      printf 'auth substack common\n' >"$vendor/right"
      printf 'auth include left\n@include right\n' >"$login"
      expect_login_check repeated "$root/etc/pam.d/common $absent" || return 1
      printf 'auth include login\nauth required pam_unix.so\n' >"$root/etc/pam.d/common"
      printf 'account requisite pam_tally2.so\n' >>"$vendor/right"
      expect_login_check vendor "$vendor/right $absent" || return 1
      # What ends a substack ends nothing else, and a jump counts all of it as one rule.
      printf 'auth sufficient pam_unix.so\n' >"$root/etc/pam.d/part"
      printf '%s\n' 'auth substack part' 'auth required pam_tally2.so' >"$login"
      expect_login_check after-a-substack "$login $absent" || return 1
      printf '%s\n' 'auth optional pam_unix.so' 'auth required pam_tally2.so' >"$root/etc/pam.d/part"
      printf '%s\n' 'auth [success=1 default=ignore] pam_unix.so' 'auth substack part' >"$login"
      expect_login_check substack-jumped-over || return 1
      printf 'auth requisite pam_missing_lib.so\n' >>"$login"
      expect_login_check after-a-jumped-over-substack \
        "$login needs the module pam_missing_lib.so, which needs the missing library libgone.so." || return 1
      printf 'auth include missing-stack\n' >"$login"
      expect_login_check absent-include "$login includes missing-stack, which is missing." || return 1
      printf 'auth required pam_tally2.so\n' >"$home/not-a-system-stack"
      ln -s "$home/not-a-system-stack" "$root/etc/pam.d/in-home"
      printf '@include in-home\n' >"$login"
      expect_login_check home-include || return 1
      ;;
    shell)
      chmod -x "$root/shell"
      expect_login_check nonexecutable "The login shell $root/shell is missing or not executable." || return 1
      rm "$root/shell"
      expect_login_check missing "The login shell $root/shell is missing or not executable." || return 1
      touch "$root/shell"
      chmod +x "$root/shell"
      printf '/bin/sh\n' >"$root/etc/shells"
      expect_login_check unlisted-without-module || return 1
      for control in 'auth optional' 'auth sufficient' 'auth [default=ignore]' 'session required'; do
        printf 'auth required pam_unix.so\n%s pam_shells.so\n' "$control" >"$login"
        expect_login_check "unlisted-$control" || return 1
      done
      printf 'auth required pam_shells.so\n' >>"$login"
      expect_login_check unlisted "The login shell $root/shell is not listed in $root/etc/shells, which $login checks with pam_shells.so." || return 1
      printf 'amy:x:2101:2102::%s:\n' "$home" >"$root/passwd"
      expect_login_check default-shell || return 1
      ;;
    session)
      # The login may find this program on a PATH of its own, so only a transaction that took it away tells something.
      printf 'exec lightxdm-removed-program\n' >"$home/.xinitrc"
      expect_login_check own-path || return 1
      printf 'exec /opt/lightxdm-removed/start\n' >"$home/.xinitrc"
      expect_login_check full-path "$desktop" || return 1
      targets+=$'usr/bin/lightxdm-removed-program\n'
      printf 'exec lightxdm-test-desktop\n' >"$home/.xinitrc"
      expect_login_check other-program || return 1
      printf 'exec lightxdm-removed-program\n' >"$home/.xinitrc"
      expect_login_check x11 "$desktop" || return 1
      [[ -e "$bin/called" ]] || { echo "root read the files of the home itself"; return 1; }
      cp "$home/.xinitrc" "$home/.wayland-session"
      printf 'exec lightxdm-test-desktop\n' >"$home/.xinitrc"
      expect_login_check nonexecutable-wayland || return 1
      chmod +x "$home/.wayland-session"
      expect_login_check wayland "$desktop" || return 1
      touch "$home/.config/lightxdm/no-autostart"
      expect_login_check paused || return 1
      rm "$home/.config/lightxdm/no-autostart"
      # A session entry of a uwsm line, which the user can keep below the home as well.
      cp "$bin/startx" "$bin/uwsm"
      printf 'exec uwsm start -- lightxdm-removed.desktop\n' >"$home/.wayland-session"
      expect_login_check uwsm-unknown-entry || return 1
      targets+=$'usr/share/wayland-sessions/lightxdm-removed.desktop\n'
      expect_login_check uwsm-removed-entry "$desktop" || return 1
      printf 'exec uwsm start -- /usr/share/wayland-sessions/lightxdm-absent.desktop\n' >"$home/.wayland-session"
      expect_login_check uwsm-entry-with-its-path "$desktop" || return 1
      printf '\nif then\n' >>"$home/.wayland-session"
      expect_login_check syntax || return 1
      rm "$home/.wayland-session"
      chmod 000 "$home/.xinitrc"
      expect_login_check unreadable || return 1
      rm "$home/.xinitrc"
      expect_login_check absent-launcher || return 1
      ;;
    programs)
      local field missing="plasmashell needs libgone.so.5, which is not installed."
      local back=$'\nTo take the packages back to the last good login of amy, run as that account: lightxdm-install --undo-update'
      local kwin="kwin_wayland (kwin 6.8.4-3) needs Qt_6.12 of libQt6Qml.so.6, which qt6-declarative 6.11.1-1 does not have."
      mkdir -p "$root/usr/bin"
      printf '\177ELF' | tee "$root/usr/bin/startplasma-wayland" "$bin/kwin_wayland" >"$bin/plasmashell"
      chmod +x "$root/usr/bin/startplasma-wayland" "$bin"/{kwin_wayland,plasmashell}
      printf 'exec /usr/bin/startplasma-wayland\n' >"$home/.wayland-session"
      chmod +x "$home/.wayland-session"
      printf '\tlibc.so.6 => /usr/lib/libc.so.6 (0x123)\n' |
        tee "$dir/loader"/{startplasma-wayland,plasmashell} >"$dir/loader/kwin_wayland"
      expect_login_check healthy-programs || return 1
      printf "%s: /usr/lib/libQt6Qml.so.6: version \`Qt_6.12' not found (required by %s)\n" \
        "$bin/kwin_wayland" "$bin/kwin_wayland" >"$dir/loader/kwin_wayland"
      expect_login_check version "$kwin" || return 1
      printf '\tlibgone.so.5 => not found\n' >"$dir/loader/plasmashell"
      expect_login_check two-programs "$kwin"$'\n  '"$missing" || return 1
      # When the time runs out, what the child has already written counts for nothing.
      touch "$bin"/{short,slow-plasmashell}
      expect_login_check time-limit || return 1
      rm "$bin"/{short,slow-plasmashell}
      # Only a field of ordinary characters reaches the terminal.
      for field in $'lib\e[31m.so' 'lib x.so' 'lib%s.so' $'lib\r.so'; do
        printf '\t%s => not found\n' "$field" >"$dir/loader/kwin_wayland"
        expect_login_check "field ${field@Q}" "$missing" || return 1
      done
      touch "$home/.config/lightxdm/no-autostart"
      expect_login_check paused-programs || return 1
      rm "$home/.config/lightxdm/no-autostart"
      # A program that is gone keeps its own message.
      printf 'exec /opt/lightxdm-removed/start\n' >"$home/.wayland-session"
      expect_login_check gone-first "$desktop" || return 1
      # With a good login on record the last line names the way back, also when a program is gone, but not when the check
      # of the home did not end.
      mkdir -p "$home/.local/state/lightxdm"
      printf 'good 1700000100 0f7c0b3e-8a57-4d0e-9a55-0d6b3f2f0c11 plasmashell\n' >"$home/.local/state/lightxdm/logins"
      expect_login_check gone-with-good-login "$desktop$back" || return 1
      printf 'exec /usr/bin/startplasma-wayland\n' >"$home/.wayland-session"
      expect_login_check good-login "$missing$back" || return 1
      mv "$home/.local/state" "$home/own state"
      echo "$home/own state" >"$home/.lightxdm-state-home"
      expect_login_check custom-state "$missing$back" || return 1
      mv "$home/own state" "$home/.local/state"
      printf '# a note\n/elsewhere\n' >"$home/.lightxdm-state-home"
      expect_login_check damaged-state "$missing" || return 1
      rm "$home/.lightxdm-state-home"
      printf 'auth required pam_tally2.so\n' >"$login"
      touch "$bin"/{short-home,slow-plasmashell}
      expect_login_check good-login-time-limit "$login $absent" || return 1
      rm "$bin"/{short-home,slow-plasmashell}
      printf 'auth required pam_unix.so\n' >"$login"
      rm "$dir/loader/plasmashell"
      expect_login_check good-login-healthy || return 1
      printf '\tlibgone.so.5 => not found\n' >"$dir/loader/plasmashell"
      rm -r "$home/.local/state/lightxdm"
      # Root shows eight lines at most and gives pacman no path below the home, whose real path is another one here.
      ln -s home "$root/link"
      printf 'amy:x:2101:2102::%s:%s\n' "$root/link" "$root/shell" >"$root/passwd"
      # shellcheck disable=SC2016  # expands in the stand-in
      printf '#!/bin/bash\nfor i in {1..12}; do printf "%s/tool%%s\\tlibrary\\tlibgone.so.5\\t-\\t-\\n" "$i"; done\n' \
        "$root/link" >"$bin/setpriv"
      field=""
      for rule in {1..7}; do field+="${field:+, }tool$rule"; done
      expect_login_check eight-lines "$field and tool8 need libgone.so.5, which is not installed." || return 1
      [[ ! -e "$bin/called-for-the-home" ]] || { echo "root looked up a file in the home"; return 1; }
      ;;
    owner)
      targets+=$'usr/bin/lightxdm-removed-program\n'
      printf 'exec lightxdm-removed-program\n' >"$home/.xinitrc"
      printf 'amy%s:x:2101:2102::%s:%s\n' $'\e' "$home" "$root/shell" >"$root/passwd"
      expect_login_check escaped-account "${desktop/amy/\$\'amy\\E\'}" || return 1
      printf 'auth required pam_tally2.so\n' >"$login"
      printf 'amy:x:2101:2102::%s/no-home:%s\n' "$root" "$root/shell" >"$root/passwd"
      expect_login_check absent-home "$login $absent" || return 1
      # A home on a server that does not answer. A check that waits for it leaves a file.
      printf 'amy:x:2101:2102::%s:%s\n' "$home" "$root/shell" >"$root/passwd"
      printf 'exec lightxdm-test-desktop\n' >"$home/.xinitrc"
      # shellcheck disable=SC2016  # expands in the stand-in
      printf '#!/bin/bash\n[[ "${!#}" != @(%q|%q) ]] || { sleep 3; touch "$HOME/pacman-waited"; }\nexec /usr/bin/readlink "$@"\n' \
        "$home" "$root/etc/pam.d/in-home" >"$bin/readlink"
      chmod +x "$bin/readlink"
      expect_login_check silent-home "$login $absent" || return 1
      # Nor does a login file that leads into it hold pacman.
      ln -s "$home/stack" "$root/etc/pam.d/in-home"
      touch "$home/stack" "$bin/short"
      printf '%s\n' 'auth include in-home' 'auth required pam_tally2.so' >"$login"
      expect_login_check silent-link || return 1
      rm "$bin/short"
      rm "$root/passwd"
      expect_login_check absent-account || return 1
      rm "$root/etc/lightxdm/owner-uid"
      printf 'amy:x:2101:2102::%s:%s\n' "$home" "$root/shell" >"$root/passwd"
      expect_login_check absent-owner || return 1
      ;;
  esac
)
login_check_exec="$(sed -n 's/^Exec = //p' "$REPO_ROOT/alpm/zzzz-lightxdm-login-check.hook")"
if [[ "$login_check_exec" == "/usr/bin/env -i PATH=/usr/local/sbin:/usr/local/bin:/usr/bin /usr/bin/bash /usr/share/lightxdm/lib/login-check.sh" ]]; then
  pass "the TTY1 login check hook starts with a clean environment"
else
  fail "TTY1 login check hook Exec: $login_check_exec"
fi
for login_check_group in controls includes shell session programs owner; do
  if login_check_report="$(login_check_case "$login_check_group" 2>&1)"; then
    pass "TTY1 login check reports only definite failures and changes no files ($login_check_group)"
  else
    fail "TTY1 login check ($login_check_group): $login_check_report"
  fi
done

# lib/login-programs.sh with stand-ins for ldd and pacman, on a PATH without the programs of the host.
login_programs_case() (
  local dir="$TMP_DIR/login-programs" out expected row de name
  local root="$dir/machine" bin="$dir/bin" home="$dir/home"
  mkdir -p "$bin" "$root"/{usr/{bin,lib},opt} "$root/usr/share/wayland-sessions" "$home/.config/lightxdm" "$dir"/{loader,tools}
  for name in bash cat chmod env grep id mv rm sleep tee touch; do
    ln -s "$(PATH=/usr/bin:/bin type -P "$name")" "$dir/tools/$name"
  done
  for name in /usr/bin/{agetty,login,xinit,startplasma-wayland} /usr/lib/Xorg /opt/own; do
    printf '\177ELF' >"$root$name"
  done
  printf '#!/bin/sh\n' | tee "$root/usr/lib/plasma-dbus-run-session-if-needed" \
    "$root/usr/bin/"{gnome-session,startbudgielabwc} "$bin"/{startx,X,uwsm,startxfce4,startlxqt} >"$bin/startlxde"
  for name in kwin_wayland plasmashell gnome-shell labwc budgie-panel xfce4-session xfwm4 xfdesktop xfce4-panel \
    lxqt-session lxqt-panel lxsession openbox lxpanel pcmanfm mate-session marco mate-panel caja cinnamon-session cinnamon i3; do
    printf '\177ELF' >"$bin/$name"
  done
  # The answer is a file, whose lines about faults go to standard error; without one the program cannot be judged.
  cat >"$bin/ldd" <<'STUB'
#!/bin/bash
[[ "$1 $2 ${LD_LIBRARY_PATH-unset} $LC_ALL" == '-d -- unset C' ]] || exit 1
answer="${0%/*}/../loader/${3##*/}"
[[ -e "$answer" ]] || exit 1
grep -v $'^\t' "$answer" >&2
grep $'^\t' "$answer"
[[ ! -e "$answer.slow" ]] || sleep 60
exit 0
STUB
  # shellcheck disable=SC2016  # expands in the stand-in
  printf '#!/bin/bash\n[[ "$1 $2 $3 $4" == @("-k 1 5 ldd"|"-k 1 3 pacman") ]] || exit 1\nexec /usr/bin/timeout -k 1 0.3 "${@:4}"\n' >"$bin/timeout"
  printf '#!/bin/bash\necho "amy:x:1:1::/home/amy:/bin/bash"\n' >"$bin/getent"
  cat >"$bin/pacman" <<'STUB'
#!/bin/bash
case "$3" in
  */plasmashell | */libkworkspace6.so.6) echo "$3 is owned by plasma-workspace 6.8.4-1" ;;
  */libx.so.1) echo "$3 is owned by x 1-1" ;;
  *) exit 1 ;;
esac
STUB
  chmod +x "$bin"/* "$root"/usr/{bin,lib}/* "$root/opt/own"
  export HOME="$home" SESSION_ROOT="$root" PATH="$bin:$dir/tools" LD_LIBRARY_PATH="$dir/elsewhere"

  expect_programs() {
    local label="$1" want="$2"
    shift 2
    out="$(login_core_programs "$@")" || return 1
    [[ "$(printf '%s\n' "$out" | while IFS= read -r name; do [[ "$name" == /* ]] && printf '%s ' "${name##*/}"; done)" == "$want " ]] ||
      { printf '%s: expected %s, got %s\n' "$label" "$want" "$out"; return 1; }
  }
  while IFS='|' read -r de expected; do
    row="$REPO_ROOT/dotfiles/.xinitrc-$de"
    [[ -f "$row" ]] || row="$REPO_ROOT/dotfiles/.wayland-session-$de"
    expect_programs "$de" "agetty login bash $expected" "$row" || return 1
  done <<'ROWS'
plasma|startplasma-wayland kwin_wayland plasmashell
gnome|gnome-shell
budgie|labwc budgie-panel
xfce|xinit Xorg xfce4-session xfwm4 xfdesktop xfce4-panel
lxqt|xinit Xorg lxqt-session lxqt-panel
lxde|xinit Xorg lxsession openbox lxpanel pcmanfm
mate|xinit Xorg mate-session marco mate-panel caja
cinnamon|xinit Xorg cinnamon-session cinnamon
i3|xinit Xorg i3
ROWS
  local plain="agetty login bash" own="$home/.wayland-session"
  printf '[Desktop Entry]\nExec=/usr/lib/plasma-dbus-run-session-if-needed /usr/bin/startplasma-wayland\n' \
    >"$root/usr/share/wayland-sessions/plasma.desktop"
  while IFS='|' read -r row expected; do
    printf 'exec %s\n' "$row" >"$own"
    chmod +x "$own"
    expect_programs "$row" "$plain$expected" || return 1
  done <<'ROWS'
/opt/own --flag| own
uwsm start -- /opt/own --flag| own
uwsm start -F -- plasma.desktop| startplasma-wayland kwin_wayland plasmashell
startxfce4| xfce4-session xfwm4 xfdesktop xfce4-panel
/opt/not-there|
ROWS
  touch "$home/.config/lightxdm/no-autostart"
  expect_programs paused "$plain" || return 1
  rm "$own" "$home/.config/lightxdm/no-autostart"
  expect_programs no-start-file "$plain" || return 1
  HOME="$dir/no-home" expect_programs no-home "$plain" || return 1
  printf 'exec i3\n' >"$home/.xinitrc"
  expect_programs next-login "$plain xinit Xorg i3" || return 1
  printf 'exec /opt/server\n' >"$home/.xserverrc"
  expect_programs other-server "$plain xinit i3" || return 1
  # A library path of its own can be what makes a desktop open.
  { echo 'export LD_LIBRARY_PATH=/opt/desktop/lib'; cat "$REPO_ROOT/dotfiles/.wayland-session-plasma"; } >"$dir/.wayland-session-own"
  expect_programs own-libraries "$plain" "$dir/.wayland-session-own" || return 1
  echo 'export LD_PRELOAD=/opt/desktop/lib/own.so' >"$home/.bash_profile"
  expect_programs libraries-of-the-login "$plain" "$REPO_ROOT/dotfiles/.wayland-session-plasma" || return 1
  rm "$home/.bash_profile"
  mv "$bin/marco" "$dir"
  expect_programs other-window-manager "$plain xinit mate-session mate-panel caja" "$REPO_ROOT/dotfiles/.xinitrc-mate" || return 1

  # The answers of the real loader for each fault, and one of a thousand lines with the best kind of fault last.
  expect_faults() {
    local label="$1" want="${2:+$dir/bin/plasmashell$'\t'$2}" text="${3:-}"
    out="$(login_program_faults "$REPO_ROOT/dotfiles/.wayland-session-plasma")" || return 1
    [[ "$out" == "$want" ]] || { printf '%s: expected %q, got %q\n' "$label" "$want" "$out"; return 1; }
    out="$(login_program_problems "$REPO_ROOT/dotfiles/.wayland-session-plasma")" || return 1
    [[ "$out" == "$text" ]] || { printf '%s: expected %s, got %s\n' "$label" "$text" "$out"; return 1; }
  }
  local shell="$bin/plasmashell" answer="$dir/loader/plasmashell" healthy=$'\tlibx.so.1 => /usr/lib/libx.so.1 (0x123)\n'
  local symbol=$'undefined symbol: _ZN12KGlobalAccel4selfEv\t' package="plasmashell (plasma-workspace 6.8.4-1)"
  local version="$shell: /usr/lib/libx.so.1: version \`V_2' not found (required by" lost="undefined symbol: two, version V_2"
  printf '%s' "$healthy" >"$answer"
  expect_faults healthy || return 1
  printf "%s: /usr/lib/libx.so.1: weak version \`V_2' not found (required by %s)\n" "$shell" "$shell" >"$answer"
  expect_faults weak-version || return 1
  printf '%s%s(%s)\n%s\t(%s)\n' "$healthy" "$symbol" "$shell" "$lost" "$shell" >"$answer"
  expect_faults symbol $'symbol\t-\t_ZN12KGlobalAccel4selfEv\t'"$shell" \
    "$package needs the function _ZN12KGlobalAccel4selfEv, which no installed library has." || return 1
  printf '%s%s\t(/usr/lib/libkworkspace6.so.6)\n' "$healthy" "$lost" >"$answer"
  expect_faults symbol-of-a-library $'symbol\t-\ttwo\t/usr/lib/libkworkspace6.so.6' \
    "$package cannot open: libkworkspace6.so.6 (plasma-workspace 6.8.4-1) needs the function two, which no installed library has." || return 1
  # The same cause for three programs is one sentence, and a long name of a function is cut.
  printf -v row '%0300d' 0
  tee "$dir/loader"/{startplasma-wayland,kwin_wayland} >"$answer" <<<"undefined symbol: $row"$'\t(/usr/lib/libkworkspace6.so.6)'
  out="$(login_program_problems "$REPO_ROOT/dotfiles/.wayland-session-plasma")" || return 1
  [[ "$out" == "startplasma-wayland, kwin_wayland and $package cannot open: libkworkspace6.so.6 (plasma-workspace 6.8.4-1) needs the function ${row:0:80}..., which no installed library has." ]] ||
    { echo "one cause: $out"; return 1; }
  rm "$dir/loader"/{startplasma-wayland,kwin_wayland}
  printf '%s\t(%s)\n%s %s)\n%s /usr/lib/libmid.so.1)\n' "$lost" "$shell" "$version" "$shell" "${version/V_2/V_3}" >"$answer"
  expect_faults version $'version\t/usr/lib/libx.so.1\tV_2\t'"$shell" "$package needs V_2 of libx.so.1, which x 1-1 does not have." || return 1
  printf '%s /usr/lib/libmid.so.1)\n%s' "${version/libx/liby}" "$healthy" >"$answer"
  expect_faults version-for-a-library $'version\t/usr/lib/liby.so.1\tV_2\t/usr/lib/libmid.so.1' \
    "$package needs V_2 of liby.so.1, which /usr/lib/liby.so.1 does not have." || return 1
  {
    printf '%s %s)\n' "$version" "$shell"
    for row in {1..1000}; do printf '%s\t(/usr/lib/libmid.so.1)\n' "$lost"; done
    printf '\tlibgone.so.5 => not found\n\tlibgone.so.6 => not found\n'
  } >"$answer"
  expect_faults library $'library\tlibgone.so.5\t-\t'"$shell" "$package needs libgone.so.5, which is not installed." || return 1
  # A stand-in that never ends holds nothing up, and the program after it is still checked. After a second one nothing is.
  printf '\tlibgone.so.5 => not found\n' | tee "$dir/loader"/{xfce4-session,xfwm4} >"$dir/loader/xfdesktop"
  : >"$dir/loader/xfwm4.slow"
  out="$(login_program_problems "$REPO_ROOT/dotfiles/.xinitrc-xfce")" || return 1
  [[ "$out" == "xfce4-session and xfdesktop need libgone.so.5, which is not installed." ]] || { echo "never ends: $out"; return 1; }
  : >"$dir/loader/xfce4-session.slow"
  out="$(login_program_problems "$REPO_ROOT/dotfiles/.xinitrc-xfce")" || return 1
  [[ -z "$out" ]] || { echo "goes on after the second that never ends: $out"; return 1; }
  rm "$dir/loader"/*.slow

  # The real loader on a healthy program, and on a script.
  export PATH="/usr/bin:/bin" SESSION_ROOT=""
  # shellcheck disable=SC2329  # login_program_faults calls it.
  login_core_programs() { printf '%s\n' "$(type -P bash)" "$bin/startxfce4"; }
  out="$(login_program_faults)" && [[ -z "$out" ]] || { echo "real loader: $out"; return 1; }
)
if login_programs_report="$(login_programs_case 2>&1)"; then
  pass "the programs of each desktop are found, and the first cause that keeps one from opening is named"
else
  fail "the programs of the next login: $login_programs_report"
fi
unset -f login_programs_case
