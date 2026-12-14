#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2025-2026 Eser KUBALI
# SPDX-License-Identifier: GPL-3.0-or-later
# PAM keyring rules on stock and previously configured login stacks.
# shellcheck shell=bash source-path=SCRIPTDIR/../..
# shellcheck disable=SC2030,SC2031,SC2034,SC2153,SC2154

write_stock_login() {
  cat >"${1:-$LOGIN_FILE}" <<'EOF'
#%PAM-1.0

auth       requisite    pam_nologin.so
auth       include      system-local-login
account    include      system-local-login
session    include      system-local-login
password   include      system-local-login
EOF
}

# Case 6: configure_pam appends KWallet lines once on stock Arch login and is idempotent
write_stock_login
configure_pam "plasma" 2>/dev/null
first_run="$(cat "$LOGIN_FILE")"
configure_pam "plasma" 2>/dev/null
second_run="$(cat "$LOGIN_FILE")"
if [[ "$first_run" == "$second_run" ]] &&
  grep -Eq '^auth[[:space:]]+optional[[:space:]]+pam_kwallet5\.so$' "$LOGIN_FILE" &&
  grep -Eq '^session[[:space:]]+optional[[:space:]]+pam_kwallet5\.so force_run$' "$LOGIN_FILE" &&
  [[ "$(grep -c 'pam_kwallet5\.so' "$LOGIN_FILE")" -eq 2 ]] &&
  [[ "$(grep -c 'system-local-login' "$LOGIN_FILE")" -eq 4 ]] &&
  [[ ! -e "${LOGIN_FILE}.orig" && ! -e "${LOGIN_FILE}.rej" ]]; then
  pass "configure_pam configures KWallet idempotently on stock Arch login"
else
  fail "configure_pam KWallet (content=$second_run)"
fi

# Case 7: configure_pam appends GNOME Keyring lines (no auto_start on auth) idempotently
write_stock_login
configure_pam "gnome" 2>/dev/null
first_run="$(cat "$LOGIN_FILE")"
configure_pam "gnome" 2>/dev/null
second_run="$(cat "$LOGIN_FILE")"
if [[ "$first_run" == "$second_run" ]] &&
  grep -Eq '^auth[[:space:]]+optional[[:space:]]+pam_gnome_keyring\.so$' "$LOGIN_FILE" &&
  grep -Eq '^session[[:space:]]+optional[[:space:]]+pam_gnome_keyring\.so auto_start$' "$LOGIN_FILE" &&
  [[ "$(grep -c 'pam_gnome_keyring\.so' "$LOGIN_FILE")" -eq 2 ]] &&
  [[ "$(grep -c 'system-local-login' "$LOGIN_FILE")" -eq 4 ]] &&
  [[ ! -e "${LOGIN_FILE}.orig" && ! -e "${LOGIN_FILE}.rej" ]]; then
  pass "configure_pam configures GNOME Keyring idempotently on stock Arch login"
else
  fail "configure_pam GNOME Keyring (content=$second_run)"
fi

# Both KWallet rules exist, but a switch still needs the backup to identify the GNOME rules to remove.
cp -- "$LOGIN_FILE" "$TMP_DIR/pam-before-read-error"
printf '%s\n' "$PAM_KWALLET_AUTH" "$PAM_KWALLET_SESSION" >>"$TMP_DIR/pam-before-read-error"
for pam_failed_read in read_pam_backup_file check_login_pam_auth pam_lines_to_remove pam_lines_to_add legacy_pam_backup_candidate; do
  for pam_preview in 0 1; do
    pam_read_backup="${LOGIN_FILE}.lightxdm.bak"
    if [[ "$pam_failed_read" == pam_lines_to_add || "$pam_failed_read" == legacy_pam_backup_candidate ]]; then
      rm -f -- "$pam_read_backup"
      pam_read_backup="${LOGIN_FILE}.lightxde.bak.1"
      write_stock_login "$pam_read_backup"
    fi
    cp -- "$TMP_DIR/pam-before-read-error" "$LOGIN_FILE"
    printf 'gnome\n' >"$PAM_KEYRING_STATE"
    status=0
    output="$(
      # shellcheck disable=SC2317,SC2329  # configure_pam calls these readers indirectly
      if [[ "$pam_failed_read" == read_pam_backup_file ]]; then
        read_pam_backup_file() { return 1; }
      else
        read_pam_file() {
          [[ ${FUNCNAME[1]} != "$pam_failed_read" ]] || return 1
          cat -- "$1"
        }
      fi
      configure_pam plasma "$pam_preview" 2>&1
    )" || status=$?
    if [[ $status -ne 0 && -f "$pam_read_backup" && "$output" != *"already exists"* && "$output" != *"already configured"* ]] &&
      cmp -s -- "$LOGIN_FILE" "$TMP_DIR/pam-before-read-error" && cmp -s -- "$PAM_KEYRING_STATE" <(printf 'gnome\n'); then
      pass "configure_pam preserves the login stack and backend on a read error in $pam_failed_read (preview=$pam_preview)"
    else
      fail "configure_pam $pam_failed_read read error (preview=$pam_preview, status=$status, output=$output)"
    fi
  done
done
rm -f -- "${LOGIN_FILE}.lightxde.bak.1"

# Case 8: configure_pam appends GNOME Keyring lines for non-Plasma desktops
for non_plasma_de in xfce lxqt lxde mate cinnamon budgie i3 dwm; do
  write_stock_login
  configure_pam "$non_plasma_de" 2>/dev/null
  first_run="$(cat "$LOGIN_FILE")"
  configure_pam "$non_plasma_de" 2>/dev/null
  second_run="$(cat "$LOGIN_FILE")"
  if [[ "$first_run" == "$second_run" ]] &&
    grep -Eq '^auth[[:space:]]+optional[[:space:]]+pam_gnome_keyring\.so$' "$LOGIN_FILE" &&
    grep -Eq '^session[[:space:]]+optional[[:space:]]+pam_gnome_keyring\.so auto_start$' "$LOGIN_FILE" &&
    [[ "$(grep -c 'pam_gnome_keyring\.so' "$LOGIN_FILE")" -eq 2 ]] &&
    ! grep -q 'pam_kwallet5\.so' "$LOGIN_FILE"; then
    pass "configure_pam configures GNOME Keyring idempotently for $non_plasma_de"
  else
    fail "configure_pam GNOME Keyring for $non_plasma_de (content=$second_run)"
  fi
done

# Case 8b: configure_pam replaces lightXDM-added keyring lines when switching desktops and keeps pre-install backup lines
rm -f "$LOGIN_FILE" "${LOGIN_FILE}.lightxdm.bak"
write_stock_login
configure_pam "xfce" 2>/dev/null
switch_to_plasma_log="$(configure_pam "plasma" 2>&1)"
plasma_after_switch="$(cat "$LOGIN_FILE")"
configure_pam "plasma" 2>/dev/null
plasma_rerun_after_switch="$(cat "$LOGIN_FILE")"
if [[ "$plasma_after_switch" == "$plasma_rerun_after_switch" &&
  "$switch_to_plasma_log" == *"pam_gnome_keyring.so"* ]] &&
  grep -Fxq -- "$PAM_KWALLET_AUTH" "$LOGIN_FILE" &&
  grep -Fxq -- "$PAM_KWALLET_SESSION" "$LOGIN_FILE" &&
  ! grep -q 'pam_gnome_keyring\.so' "$LOGIN_FILE"; then
  pass "configure_pam xfce then plasma leaves only KWallet lines and is idempotent on rerun"
else
  fail "configure_pam xfce then plasma (content=$plasma_rerun_after_switch, log=$switch_to_plasma_log)"
fi

rm -f "$LOGIN_FILE" "${LOGIN_FILE}.lightxdm.bak"
write_stock_login
configure_pam "plasma" 2>/dev/null
switch_to_xfce_log="$(configure_pam "xfce" 2>&1)"
xfce_after_switch="$(cat "$LOGIN_FILE")"
configure_pam "xfce" 2>/dev/null
xfce_rerun_after_switch="$(cat "$LOGIN_FILE")"
if [[ "$xfce_after_switch" == "$xfce_rerun_after_switch" &&
  "$switch_to_xfce_log" == *"pam_kwallet5.so"* ]] &&
  grep -Fxq -- "$PAM_GNOME_KEYRING_AUTH" "$LOGIN_FILE" &&
  grep -Fxq -- "$PAM_GNOME_KEYRING_SESSION" "$LOGIN_FILE" &&
  ! grep -q 'pam_kwallet5\.so' "$LOGIN_FILE"; then
  pass "configure_pam plasma then xfce leaves only GNOME Keyring lines and is idempotent on rerun"
else
  fail "configure_pam plasma then xfce (content=$xfce_rerun_after_switch, log=$switch_to_xfce_log)"
fi

rm -f "$LOGIN_FILE" "${LOGIN_FILE}.lightxdm.bak"
write_stock_login
printf '%s\n' "$PAM_GNOME_KEYRING_AUTH" >>"$LOGIN_FILE"
configure_pam "xfce" 2>/dev/null
configure_pam "plasma" 2>/dev/null
preexisting_switch_content="$(cat "$LOGIN_FILE")"
if grep -Fxq -- "$PAM_GNOME_KEYRING_AUTH" "$LOGIN_FILE" &&
  ! grep -Fxq -- "$PAM_GNOME_KEYRING_SESSION" "$LOGIN_FILE" &&
  grep -Fxq -- "$PAM_KWALLET_AUTH" "$LOGIN_FILE" &&
  grep -Fxq -- "$PAM_KWALLET_SESSION" "$LOGIN_FILE"; then
  pass "configure_pam keeps a pam_gnome_keyring.so line already in the backup when switching to plasma"
else
  fail "configure_pam pre-existing pam_gnome_keyring.so on switch to plasma (content=$preexisting_switch_content)"
fi

# Case 8c: missing keyring modules warn without preventing PAM configuration
missing_module_ok=1
for keyring_de in plasma xfce custom-kwallet; do
  if [[ "$keyring_de" == plasma || "$keyring_de" == custom-kwallet ]]; then
    keyring_backend=kwallet
    keyring_module=pam_kwallet5.so
    keyring_package=kwallet-pam
    keyring_auth="$PAM_KWALLET_AUTH"
    keyring_session="$PAM_KWALLET_SESSION"
  else
    keyring_backend=gnome
    keyring_module=pam_gnome_keyring.so
    keyring_package=gnome-keyring
    keyring_auth="$PAM_GNOME_KEYRING_AUTH"
    keyring_session="$PAM_GNOME_KEYRING_SESSION"
  fi
  rm -f "$LOGIN_FILE" "${LOGIN_FILE}.lightxdm.bak"
  write_stock_login
  mv "$SESSION_ROOT/usr/lib/security/$keyring_module" "$SESSION_ROOT/usr/lib/security/$keyring_module.off"
  # The preview notes the missing module unless the same run installs the desktop packages.
  preview_missing_log="$(configure_pam "$keyring_de" 1 "$keyring_backend" 2>&1)"
  preview_pkgs_log="$(PREVIEW_INSTALLS_PACKAGES=1 configure_pam "$keyring_de" 1 "$keyring_backend" 2>&1)"
  if [[ "$preview_missing_log" != *"note: $keyring_module is not installed (/usr/lib/security/$keyring_module); install $keyring_package or the keyring will not unlock at login"* ||
    "$preview_pkgs_log" == *"is not installed"* ]]; then
    missing_module_ok=0
  fi
  missing_log="$(configure_pam "$keyring_de" 0 "$keyring_backend" 2>&1)"
  if [[ "$missing_log" != *"WARNING: $keyring_module is not installed (/usr/lib/security/$keyring_module); install $keyring_package or the keyring will not unlock at login."* ]] ||
    ! grep -Fxq -- "$keyring_auth" "$LOGIN_FILE" ||
    ! grep -Fxq -- "$keyring_session" "$LOGIN_FILE"; then
    missing_module_ok=0
  fi
  mv "$SESSION_ROOT/usr/lib/security/$keyring_module.off" "$SESSION_ROOT/usr/lib/security/$keyring_module"
  rm -f "$LOGIN_FILE" "${LOGIN_FILE}.lightxdm.bak"
  write_stock_login
  installed_log="$(configure_pam "$keyring_de" 0 "$keyring_backend" 2>&1)"
  if [[ "$installed_log" == *"is not installed"* ]]; then
    missing_module_ok=0
  fi
done
if [[ "$missing_module_ok" -eq 1 ]]; then
  pass "configure_pam warns about missing keyring modules and still configures PAM"
else
  fail "configure_pam missing keyring module warning or configuration"
fi

# Case 8d: install, --pam-only and --dry-run warn when a password-less PAM auth rule precedes the keyring line
pam_pwless_dir="$TMP_DIR/pam_passwordless"
pam_pwless_home="$pam_pwless_dir/home"
pam_pwless_state="$pam_pwless_dir/state"
pam_pwless_etc="$pam_pwless_dir/etc"
pam_pwless_vendor="$pam_pwless_dir/vendor"
pam_pwless_bin="$pam_pwless_dir/bin"
pam_pwless_sudo_log="$pam_pwless_dir/sudo.log"
mkdir -p "$pam_pwless_bin"
cat >"$pam_pwless_bin/sudo" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"${PAM_PWLESS_SUDO_LOG:-/dev/null}"
while [[ $# -gt 0 ]]; do
  case "$1" in
    -v | -k | -K | -n | -S) shift ;;
    --)
      shift
      break
      ;;
    *) break ;;
  esac
done
[[ $# -gt 0 ]] || exit 0
exec "$@"
EOF
cat >"$pam_pwless_bin/getent" <<'EOF'
#!/usr/bin/env bash
if [[ "${1:-}" == passwd ]]; then
  printf '%s:x:%s:1000::%s:/bin/bash\n' "${2:-testuser}" "$EUID" "${HOME:-/tmp}"
  exit 0
fi
exit 2
EOF
chmod +x "$pam_pwless_bin/sudo" "$pam_pwless_bin/getent"

reset_pam_pwless_fixture() {
  rm -rf "$pam_pwless_home" "$pam_pwless_state" "$pam_pwless_etc" "$pam_pwless_vendor" "$pam_pwless_sudo_log"
  mkdir -p "$pam_pwless_home" "$pam_pwless_state" "$pam_pwless_etc/pam.d" "$pam_pwless_etc/lightxdm" \
    "$pam_pwless_etc/getty@tty1.service.d" "$pam_pwless_etc/systemd/system" "$pam_pwless_vendor"
  write_stock_login "$pam_pwless_etc/pam.d/login"
}

run_pam_pwless_install() {
  env -u SUDO_USER -u DISPLAY -u WAYLAND_DISPLAY -u XDG_CONFIG_HOME -u ZDOTDIR -u GNUPGHOME -u XDG_RUNTIME_DIR \
    HOME="$pam_pwless_home" \
    USER="testuser" \
    XDG_STATE_HOME="$pam_pwless_state" \
    LOGIN_FILE="$pam_pwless_etc/pam.d/login" \
    GNOME_SESSION_TYPE_DEST="$pam_pwless_etc/lightxdm/gnome-session-type.conf" \
    PAM_KEYRING_STATE="$pam_pwless_etc/lightxdm/pam-keyring" \
    PAM_LOGIN_BASE_STATE="$pam_pwless_etc/lightxdm/pam-login-base" \
    DM_STATE_FILE="$pam_pwless_etc/lightxdm/disabled-display-managers" \
    DISPLAY_MANAGER_LINK="$pam_pwless_etc/systemd/system/display-manager.service" \
    AUTOLOGIN_DROPIN_DIR="$pam_pwless_etc/getty@tty1.service.d" \
    PAM_PWLESS_SUDO_LOG="$pam_pwless_sudo_log" \
    PATH="$pam_pwless_bin:$STUB_BIN:$PATH" \
    bash "$REPO_ROOT/install.sh" "$@"
}

# Preview (--dry-run and --pam-only --dry-run) notes a sufficient pam_fprintd.so include before the appended keyring line
reset_pam_pwless_fixture
printf '#%%PAM-1.0\nauth sufficient pam_fprintd.so\nauth required pam_unix.so\n' >"$pam_pwless_etc/pam.d/system-local-login"
pam_pwless_want_msg="$pam_pwless_etc/pam.d/system-local-login: pam_fprintd.so (sufficient) can finish TTY1 login before pam_gnome_keyring.so gets the password; type the password at TTY1 to unlock it"
pam_pwless_rc=0
pam_pwless_dry_out="$(run_pam_pwless_install --dry-run --de i3 --no-packages 2>&1)" || pam_pwless_rc=$?
pam_pwless_pam_dry_rc=0
pam_pwless_pam_dry_out="$(run_pam_pwless_install --pam-only --dry-run --de i3 2>&1)" || pam_pwless_pam_dry_rc=$?
if [[ $pam_pwless_rc -eq 0 && $pam_pwless_pam_dry_rc -eq 0 && ! -s "$pam_pwless_sudo_log" &&
  "$pam_pwless_dry_out" == *"  note: $pam_pwless_want_msg"* &&
  "$pam_pwless_pam_dry_out" == *"  note: $pam_pwless_want_msg"* ]] &&
  ! grep -q 'pam_gnome_keyring\.so' "$pam_pwless_etc/pam.d/login"; then
  pass "configure_pam preview notes sufficient pam_fprintd.so before appended keyring line"
else
  fail "configure_pam preview password-less rule (rc=$pam_pwless_rc/$pam_pwless_pam_dry_rc, dry=$pam_pwless_dry_out, pam_dry=$pam_pwless_pam_dry_out)"
fi

# Live install and --pam-only log WARNING and still append keyring lines; no-additions calls without --appended
reset_pam_pwless_fixture
printf '#%%PAM-1.0\nauth sufficient pam_fprintd.so\nauth required pam_unix.so\n' >"$pam_pwless_etc/pam.d/system-local-login"
pam_pwless_rc=0
pam_pwless_live_out="$(run_pam_pwless_install --de i3 --no-packages 2>&1)" || pam_pwless_rc=$?
pam_pwless_live_ok=0
if [[ $pam_pwless_rc -eq 0 && "$pam_pwless_live_out" == *"WARNING: $pam_pwless_want_msg."* ]] &&
  grep -Fxq -- "$PAM_GNOME_KEYRING_AUTH" "$pam_pwless_etc/pam.d/login" &&
  grep -Fxq -- "$PAM_GNOME_KEYRING_SESSION" "$pam_pwless_etc/pam.d/login"; then
  pam_pwless_live_ok=1
fi
reset_pam_pwless_fixture
printf '#%%PAM-1.0\nauth sufficient pam_fprintd.so\nauth required pam_unix.so\n' >"$pam_pwless_etc/pam.d/system-local-login"
pam_pwless_pam_rc=0
pam_pwless_pam_out="$(run_pam_pwless_install --pam-only --de i3 2>&1)" || pam_pwless_pam_rc=$?
pam_pwless_rerun_dry_rc=0
pam_pwless_rerun_dry_out="$(run_pam_pwless_install --pam-only --dry-run --de i3 2>&1)" || pam_pwless_rerun_dry_rc=$?
pam_pwless_rerun_rc=0
pam_pwless_rerun_out="$(run_pam_pwless_install --pam-only --de i3 2>&1)" || pam_pwless_rerun_rc=$?
cat >"$pam_pwless_etc/pam.d/login" <<EOF
#%PAM-1.0
auth       requisite    pam_nologin.so
$PAM_GNOME_KEYRING_AUTH
auth       include      system-local-login
session    include      system-local-login
$PAM_GNOME_KEYRING_SESSION
EOF
pam_pwless_after_dry_rc=0
pam_pwless_after_dry_out="$(run_pam_pwless_install --pam-only --dry-run --de i3 2>&1)" || pam_pwless_after_dry_rc=$?
pam_pwless_after_rc=0
pam_pwless_after_out="$(run_pam_pwless_install --pam-only --de i3 2>&1)" || pam_pwless_after_rc=$?
if [[ $pam_pwless_live_ok -eq 1 && $pam_pwless_pam_rc -eq 0 &&
  "$pam_pwless_pam_out" == *"WARNING: $pam_pwless_want_msg."* &&
  $pam_pwless_rerun_dry_rc -eq 0 && "$pam_pwless_rerun_dry_out" == *"no lines to add (already configured)"* &&
  "$pam_pwless_rerun_dry_out" == *"  note: $pam_pwless_want_msg"* &&
  $pam_pwless_rerun_rc -eq 0 && "$pam_pwless_rerun_out" == *"already exists. Skipping."* &&
  "$pam_pwless_rerun_out" == *"WARNING: $pam_pwless_want_msg."* &&
  $pam_pwless_after_dry_rc -eq 0 && "$pam_pwless_after_dry_out" != *"can finish TTY1 login before"* &&
  $pam_pwless_after_rc -eq 0 && "$pam_pwless_after_out" != *"can finish TTY1 login before"* ]]; then
  pass "configure_pam live install and --pam-only warn on sufficient pam_fprintd.so and respect existing keyring position"
else
  fail "configure_pam live password-less rule (live_ok=$pam_pwless_live_ok, pam_rc=$pam_pwless_pam_rc, rerun_dry_rc=$pam_pwless_rerun_dry_rc, rerun_rc=$pam_pwless_rerun_rc, after_dry_rc=$pam_pwless_after_dry_rc, after_rc=$pam_pwless_after_rc, live=$pam_pwless_live_out, pam=$pam_pwless_pam_out)"
fi

# An optional pam_fprintd.so rule cannot finish login alone and prints neither note nor WARNING
reset_pam_pwless_fixture
printf '#%%PAM-1.0\nauth optional pam_fprintd.so\nauth required pam_unix.so\n' >"$pam_pwless_etc/pam.d/system-local-login"
pam_pwless_opt_dry_rc=0
pam_pwless_opt_dry_out="$(run_pam_pwless_install --dry-run --de i3 --no-packages 2>&1)" || pam_pwless_opt_dry_rc=$?
pam_pwless_opt_live_rc=0
pam_pwless_opt_live_out="$(run_pam_pwless_install --de i3 --no-packages 2>&1)" || pam_pwless_opt_live_rc=$?
if [[ $pam_pwless_opt_dry_rc -eq 0 && $pam_pwless_opt_live_rc -eq 0 &&
  "$pam_pwless_opt_dry_out" != *"can finish TTY1 login before"* && "$pam_pwless_opt_dry_out" != *"pam_fprintd.so"* &&
  "$pam_pwless_opt_live_out" != *"can finish TTY1 login before"* && "$pam_pwless_opt_live_out" != *"pam_fprintd.so"* ]] &&
  grep -Fxq -- "$PAM_GNOME_KEYRING_AUTH" "$pam_pwless_etc/pam.d/login"; then
  pass "configure_pam prints no password-less warning for optional pam_fprintd.so"
else
  fail "configure_pam optional pam_fprintd.so (dry_rc=$pam_pwless_opt_dry_rc, live_rc=$pam_pwless_opt_live_rc, dry=$pam_pwless_opt_dry_out, live=$pam_pwless_opt_live_out)"
fi

# PAM_VENDOR_DIR fallback is read without sudo when the included file is absent beside LOGIN_FILE
reset_pam_pwless_fixture
printf '#%%PAM-1.0\nauth sufficient pam_fprintd.so\nauth required pam_unix.so\n' >"$pam_pwless_vendor/system-local-login"
pam_pwless_vendor_msg="$pam_pwless_vendor/system-local-login: pam_fprintd.so (sufficient) can finish TTY1 login before pam_gnome_keyring.so gets the password; type the password at TTY1 to unlock it"
pam_pwless_vend_dry_rc=0
pam_pwless_vend_dry_out="$(PAM_VENDOR_DIR="$pam_pwless_vendor" run_pam_pwless_install --dry-run --de i3 --no-packages 2>&1)" || pam_pwless_vend_dry_rc=$?
pam_pwless_vend_live_rc=0
pam_pwless_vend_live_out="$(PAM_VENDOR_DIR="$pam_pwless_vendor" run_pam_pwless_install --pam-only --de i3 2>&1)" || pam_pwless_vend_live_rc=$?
pam_pwless_nosudo_ok=1
if [[ $EUID -ne 0 ]]; then
  reset_pam_pwless_fixture
  printf '#%%PAM-1.0\nauth sufficient pam_fprintd.so\nauth required pam_unix.so\n' >"$pam_pwless_vendor/system-local-login"
  chmod 000 "$pam_pwless_vendor/system-local-login"
  pam_pwless_unr_rc=0
  pam_pwless_unr_out="$(PAM_VENDOR_DIR="$pam_pwless_vendor" run_pam_pwless_install --pam-only --de i3 2>&1)" || pam_pwless_unr_rc=$?
  chmod 644 "$pam_pwless_vendor/system-local-login"
  if [[ $pam_pwless_unr_rc -ne 0 || "$pam_pwless_unr_out" == *"can finish TTY1 login before"* ]] ||
    grep -Fq -- "$pam_pwless_vendor/system-local-login" "$pam_pwless_sudo_log"; then
    pam_pwless_nosudo_ok=0
  fi
fi
if [[ $pam_pwless_vend_dry_rc -eq 0 && $pam_pwless_vend_live_rc -eq 0 && $pam_pwless_nosudo_ok -eq 1 &&
  "$pam_pwless_vend_dry_out" == *"  note: $pam_pwless_vendor_msg"* &&
  "$pam_pwless_vend_live_out" == *"WARNING: $pam_pwless_vendor_msg."* ]]; then
  pass "configure_pam reads PAM_VENDOR_DIR fallback without sudo"
else
  fail "configure_pam PAM_VENDOR_DIR fallback (dry_rc=$pam_pwless_vend_dry_rc, live_rc=$pam_pwless_vend_live_rc, nosudo_ok=$pam_pwless_nosudo_ok, dry=$pam_pwless_vend_dry_out, live=$pam_pwless_vend_live_out)"
fi

# --no-keyring runs skip configure_pam and print no password-less warning in preview or live runs
reset_pam_pwless_fixture
printf '#%%PAM-1.0\nauth sufficient pam_fprintd.so\nauth required pam_unix.so\n' >"$pam_pwless_etc/pam.d/system-local-login"
pam_pwless_nk_dry_rc=0
pam_pwless_nk_dry_out="$(run_pam_pwless_install --dry-run --de i3 --no-packages --no-keyring 2>&1)" || pam_pwless_nk_dry_rc=$?
pam_pwless_nk_live_rc=0
pam_pwless_nk_live_out="$(run_pam_pwless_install --de i3 --no-packages --no-keyring 2>&1)" || pam_pwless_nk_live_rc=$?
pam_pwless_nk_pam_dry_rc=0
pam_pwless_nk_pam_dry_out="$(run_pam_pwless_install --pam-only --dry-run --de i3 --no-keyring 2>&1)" || pam_pwless_nk_pam_dry_rc=$?
pam_pwless_nk_pam_live_rc=0
pam_pwless_nk_pam_live_out="$(run_pam_pwless_install --pam-only --de i3 --no-keyring 2>&1)" || pam_pwless_nk_pam_live_rc=$?
if [[ $pam_pwless_nk_dry_rc -eq 0 && $pam_pwless_nk_live_rc -eq 0 &&
  $pam_pwless_nk_pam_dry_rc -eq 0 && $pam_pwless_nk_pam_live_rc -eq 0 &&
  "$pam_pwless_nk_dry_out" != *"can finish TTY1 login before"* && "$pam_pwless_nk_dry_out" != *"pam_fprintd.so"* &&
  "$pam_pwless_nk_live_out" != *"can finish TTY1 login before"* && "$pam_pwless_nk_live_out" != *"pam_fprintd.so"* &&
  "$pam_pwless_nk_pam_dry_out" != *"can finish TTY1 login before"* && "$pam_pwless_nk_pam_dry_out" != *"pam_fprintd.so"* &&
  "$pam_pwless_nk_pam_live_out" != *"can finish TTY1 login before"* && "$pam_pwless_nk_pam_live_out" != *"pam_fprintd.so"* ]] &&
  ! grep -q 'pam_gnome_keyring\.so' "$pam_pwless_etc/pam.d/login"; then
  pass "configure_pam password-less warning is omitted on --no-keyring runs"
else
  fail "configure_pam --no-keyring password-less warning (rcs=$pam_pwless_nk_dry_rc/$pam_pwless_nk_live_rc/$pam_pwless_nk_pam_dry_rc/$pam_pwless_nk_pam_live_rc)"
fi
