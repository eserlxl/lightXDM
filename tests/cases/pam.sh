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
