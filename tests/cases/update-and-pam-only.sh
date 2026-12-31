#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2025-2026 Eser KUBALI
# SPDX-License-Identifier: GPL-3.0-or-later
# install.sh --update, pacman-log .pacnew heuristics, package and display-manager updates, and --pam-only (sourced right after packages.sh).
# shellcheck shell=bash source-path=SCRIPTDIR/../..
# shellcheck disable=SC2030,SC2031,SC2034,SC2153,SC2154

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
printf '%s\n' "auth       [default=ignore]   pam_gnome_keyring.so" "session    optional   pam_gnome_keyring.so auto_start" >"$update_login"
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
printf '%s\n' "auth       [default=ignore]   pam_gnome_keyring.so" "session    optional   pam_gnome_keyring.so auto_start" >"$update_login"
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
printf '%s\n' "auth       [default=ignore]   pam_kwallet5.so" "$PAM_KWALLET_SESSION" >"$update_login"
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
  "$output" != *"PAM keyring: skipped (--no-keyring)"* || "$output" == *"remove record"* ]]; then
  record_ok=0
  record_report+=" [gnome record, hand-edited file without lines: status=$status, output=$output]"
fi
# The saved choice still has keyring unlock on, so a real --update keeps the record: --doctor names the missing lines.
set +e
output="$(STUB_PACMAN_OWNER=util-linux STUB_PACMAN_BACKUP="$update_login [modified]" PATH="$sudo_pw_dir:$PATH" \
  update_run "$update_home" --update)"
status=$?
doctor_out="$(update_run "$update_home" --doctor)"
record_now="$(cat "$update_record" 2>&1)"
set -e
if [[ $status -ne 0 || "$output" != *"--de i3 --no-packages --no-keyring"* || "$output" == *"keyring record"* ||
  "$record_now" != gnome ||
  "$doctor_out" != *"PAM keyring: FAIL (recorded gnome keyring lines missing from $update_login"* ]]; then
  record_ok=0
  record_report+=" [--update over a hand-edited file without lines: status=$status, record=$record_now, output=$output, doctor=$doctor_out]"
fi
printf '%s\n' "$PAM_GNOME_KEYRING_AUTH" "$PAM_GNOME_KEYRING_SESSION" >"$update_login"
set +e
output="$(update_run "$update_home" --update --dry-run)"
status=$?
set -e
if [[ $status -ne 0 || "$output" == *"keyring lines are missing"* ||
  "$output" != *"Updating with the saved choices: --de i3 --no-packages --dry-run"* ]]; then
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
  # The --doctor rows at the end of an update do name the remedy.
  ly_upd_out="${ly_upd_out%%$'\n=> Checking the setup ('*}"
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
  ly_upd_out="${ly_upd_out%%$'\n=> Checking the setup ('*}"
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

# --undo-update with stand-ins for pacman, pacman-conf and sudo. pacman answers from the files installed, listed and
# architectures, and a successful -U writes the new versions into installed. The good login is at 09:12 UTC.
undo_update_case() (
  local row="$1" dir="$TMP_DIR/undo-update-$1" out rc want good calls name line sim
  local bin="$dir/bin" logins="$dir/home/.local/state/lightxdm/logins" log="$dir/pacman.log"
  local archive=https://archive.archlinux.org/packages
  mkdir -p "$bin" "${logins%/*}" "$dir/cache one" "$dir/cache-two"
  cat >"$bin/pacman" <<'EOF'
#!/usr/bin/env bash
dir="${0%/bin/*}"
[[ ! -e "$dir/fail$1" ]] || exit 1
case "$1" in
  -Q) cat "$dir/installed" ;;
  -Sl) cat "$dir/listed" ;;
  -Qi | -Si)
    for name in "${@:3}"; do
      if [[ "$1" == -Qi ]]; then grep -q "^$name " "$dir/installed"; else grep -q " $name " "$dir/listed"; fi || continue
      arch="$(sed -n "s/^$name //p" "$dir/architectures")"
      printf 'Name            : %s\nDescription     : Name of\nArchitecture    : %s\n\n' "$name" "${arch:-x86_64}"
    done
    ;;
  -Qql)
    [[ " $* " != *" linux "* ]] || printf '/usr/lib/modules/6.17.1-arch1-1/%s\n' '' vmlinuz kernel/
    [[ " $* " != *" nvidia "* ]] || cat "$dir/files"
    ;;
  -U)
    [[ ! -e "$dir/stops" ]] || sed -i 's/^linux .*/linux 6.17.1.arch1-1/' "$dir/installed"
    [[ ! -e "$dir/stops" && ! -e "$dir/refused" ]] || exit 1
    for file in "${@:3}"; do
      file="${file##*/}" file="${file%.pkg.tar.*}" file="${file%-*}" name="${file%-*-*}"
      sed -i "/^$name /d" "$dir/installed"
      echo "$name ${file#"$name"-}" >>"$dir/installed"
    done
    ;;
  *) exit 1 ;;
esac
EOF
  cat >"$bin/pacman-conf" <<'EOF'
#!/usr/bin/env bash
dir="${0%/bin/*}"
case "$1" in
  LogFile) echo "$dir/pacman.log" ;;
  CacheDir) printf '%s\n' "$dir/cache one/" "$dir/cache-two/" ;;
esac
EOF
  cat >"$bin/sudo" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$@" >>"${0%/bin/*}/sudo.calls"
[[ "$1" == -v ]] || exec "$@"
EOF
  # Every program opens, until the row says otherwise.
  cat >"$bin/ldd" <<'EOF'
#!/usr/bin/env bash
[[ ! -e "${0%/bin/*}/broken-${3##*/}" ]] || printf '\tlibgone.so.5 => not found\n'
EOF
  mkdir -p "$dir/machine/usr/bin"
  : >"$dir/machine/usr/bin/login"
  chmod +x "$bin"/* "$dir/machine/usr/bin/login"
  unset PACMAN_LOG_FILE
  export SESSION_ROOT="$dir/machine"
  export HOME="$dir/home" TZ=UTC PATH="$bin:$PATH"
  undo() {
    rc=0
    : >"$dir/sudo.calls"
    out="$(env -u SHELLOPTS bash "$REPO_ROOT/install.sh" --undo-update "$@" 2>&1)" || rc=$?
    calls="$(<"$dir/sudo.calls")"
  }
  # expect <label> <exit status> <output> [<arguments of sudo, one per line>]
  expect() {
    [[ $rc -eq $2 && "$out" == "$3" && "$calls" == "${4:-}" ]] || {
      printf '%s: rc=%s\n[%s]\nwanted rc=%s\n[%s]\nsudo: [%s]\n' "$1" "$rc" "$out" "$2" "$3" "$calls"
      exit 1
    }
  }
  good="$(date -d '2026-12-30 09:12' +%s)"
  printf 'good %s 0f7c0b3e-8a57-4d0e-9a55-0d6b3f2f0c11 plasmashell\nstart 1 x\n' "$good" >"$logins"
  # The second line has no real date, but it is too old to matter. The next two are at and before 09:12 UTC, the two
  # after them later, although one names an earlier hour and the other the day before.
  cat >"$log" <<'EOF'
[2020-01-02 10:11] [ALPM] upgraded linux (5.4-1 -> 5.5-1)
[2020-02-30 10:11] [ALPM] upgraded linux (5.5-1 -> 5.6-1)
[2026-12-30T12:12:00+0300] [ALPM] upgraded qt6-base (6.10.0-1 -> 6.11.1-1)
[2026-12-30T10:00:00+0100] [ALPM] upgraded zlib (1.3-1 -> 1.4-1)
[2026-12-30T05:00:00-0500] [ALPM] upgraded qt6-base (6.11.1-1 -> 6.11.2-1)
[2026-12-29T22:00:00-1200] [ALPM] upgraded mesa (1:24.1-1 -> 1:24.2-1)
[2026-12-30T13:14:05+0300] [ALPM] transaction started
[2026-12-30T13:14:05+0300] [ALPM] upgraded linux (6.17.1.arch1-1 -> 6.17.2.arch1-1)
[2026-12-30T13:14:05+0300] [ALPM] upgraded qt6-base (6.11.2-1 -> 6.12.0-1)
[2026-12-30T13:14:05+0300] [ALPM] upgraded nano (8.0-1 -> 8.1-1)
[2026-12-30T13:14:05+0300] [ALPM] removed foo (1.4-2)
[2026-12-30T13:14:05+0300] [ALPM] installed bar (2.0-1)
[2026-12-30T13:14:05+0300] [ALPM] installed baz (3.0-1)
[2026-12-30T13:14:05+0300] [ALPM] upgraded yay (12.5.1-1 -> 12.5.2-1)
[2026-12-30T13:14:05+0300] [ALPM] removed paru (2.0-1)
[2026-12-30T13:14:05+0300] [ALPM] reinstalled tar (1.35-2)
[2026-12-30T13:14:05+0300] [ALPM] reinstalled sed (4.9-3)
[2026-12-30T13:14:05+0300] [ALPM] upgraded ../evil (1-1 -> 2-1)
[2026-12-30T13:14:05+0300] [ALPM] upgraded -rf (1-1 -> 2-1)
[2026-12-30T13:14:05+0300] [ALPM] upgraded .odd (1-1 -> 2-1)
[2026-12-30T13:14:05+0300] [ALPM] upgraded zlib (1$(id)-1 -> 1.4-1)
[2026-12-30T13:14:05+0300] [ALPM-SCRIPTLET] upgraded zlib (1.2-1 -> 1.4-1)
[2026-12-30T14:00:00+0300] [ALPM] upgraded tar (1.35-2 -> 1.35-3)
[2026-12-30T14:00:00+0300] [ALPM] downgraded nano (8.1-1 -> 8.0-1)
[2026-12-30T14:00:00+0300] [ALPM] removed baz (3.0-1)
EOF
  printf '%s\n' 'bar 2.0-1' 'linux 6.17.2.arch1-1' 'mesa 1:24.2-1' 'nano 8.0-1' 'qt6-base 6.12.0-1' 'sed 4.9-3' \
    'tar 1.35-3' 'yay 12.5.2-1' 'zlib 1.4-1' '-rf 2-1' '.odd 2-1' >"$dir/installed"
  printf '%s x [installed]\n' 'core linux' 'core nano' 'core sed' 'core tar' 'core zlib' 'extra bar' 'extra baz' 'extra foo' \
    'extra mesa' 'extra qt6-base' 'other foo' 'other tar' >"$dir/listed"
  printf '%s any\n' foo tar >"$dir/architectures"
  # Of qt6-base only a signature and a stopped download are there.
  : >"$dir/cache-two/linux-6.17.1.arch1-1-x86_64.pkg.tar.zst"
  : >"$dir/cache-two/linux-6.17.1.arch1-1-x86_64.pkg.tar.zst.sig"
  : >"$dir/cache one/foo-1.4-2-any.pkg.tar.xz"
  : >"$dir/cache one/qt6-base-6.11.1-1-x86_64.pkg.tar.zst.sig"
  : >"$dir/cache-two/qt6-base-6.11.1-1-x86_64.pkg.tar.zst.part"

  local list="Last good login on TTY1: 2026-12-30 09:12
Packages that changed since then and would go back: 5
  linux 6.17.2.arch1-1 -> 6.17.1.arch1-1
  mesa 1:24.2-1 -> 1:24.1-1
  qt6-base 6.12.0-1 -> 6.11.1-1
  tar 1.35-3 -> 1.35-2
  foo (removed) -> 1.4-2"
  local stay="Installed since then, stay: bar 2.0-1
Not from a repository, stay as they are: paru removed (was 2.0-1), yay 12.5.2-1 (was 12.5.1-1)"
  local preview="$list
From the package cache: 2, from the Arch Linux Archive (archive.archlinux.org): 3
$stay
The next full update (pacman -Syu) brings the newer versions again."
  local asks="$preview"$'\n''=> Requesting sudo credentials upfront (sudo -v)...'
  local transaction="-v
pacman
-U
--
$dir/cache-two/linux-6.17.1.arch1-1-x86_64.pkg.tar.zst
$archive/m/mesa/mesa-1:24.1-1-x86_64.pkg.tar.zst
$archive/q/qt6-base/qt6-base-6.11.1-1-x86_64.pkg.tar.zst
$archive/t/tar/tar-1.35-2-any.pkg.tar.zst
$dir/cache one/foo-1.4-2-any.pkg.tar.xz"
  local no_record="=> No good login is recorded yet, so there is no state to go back to; lightXDM records one at each login on TTY1 that becomes a working desktop."

  case "$row" in
    changes)
      calls="" rc=0
      out="$(package_changes_since "$good" 2>&1)" || rc=$?
      printf -v want '%s\t%s\t%s\t%s\n' bar - 2.0-1 repo foo 1.4-2 - repo linux 6.17.1.arch1-1 6.17.2.arch1-1 repo \
        mesa 1:24.1-1 1:24.2-1 repo paru 2.0-1 - foreign qt6-base 6.11.1-1 6.12.0-1 repo tar 1.35-2 1.35-3 repo \
        yay 12.5.1-1 12.5.2-1 foreign
      expect changes 0 "${want%$'\n'}"
      # Old stamps have no offset and no seconds. A long log in front of the lines that count.
      { awk 'BEGIN { for (i = 0; i < 100000; i++) print "[2020-01-02 09:00] [ALPM] upgraded linux (5.4-" i " -> 5.5-1)" }'
        printf '[2020-01-0%s [ALPM] upgraded %s -> 9-1)\n' '2 10:11]' 'zlib (1.2-1' '2 10:13]' 'zlib (1.3-1'; } >"$log"
      out="$(package_changes_since "$(date -d '2020-01-02 10:12' +%s)" 2>&1)" || rc=$?
      expect old-stamps 0 $'zlib\t1.3-1\t1.4-1\trepo'
      ;;
    transaction)
      undo --dry-run
      expect preview 0 "$preview"
      # pacman refuses, or stops after one package.
      cp "$dir/installed" "$dir/installed.before"
      : >"$dir/refused"
      undo
      expect refused 1 "$asks"$'\n''=> pacman did not finish, and nothing was changed.' "$transaction"
      rm "$dir/refused"
      : >"$dir/stops"
      undo
      expect stopped 1 "$asks"$'\n'"=> pacman stopped before the end, and some packages changed; see what is left with: $CMD_INSTALL --undo-update --dry-run" "$transaction"
      rm "$dir/stops"
      cp "$dir/installed.before" "$dir/installed"
      # All packages are back, and a program still cannot open.
      : >"$dir/broken-login"
      undo
      expect "still broken" 1 "$asks"$'\n''Restart the computer to load the restored kernel or modules.
=> The packages are back, but programs of the next login on TTY1 still cannot open:
  login needs libgone.so.5, which is not installed.
These changed too and are from no repository, so they stayed: paru removed (was 2.0-1), yay 12.5.2-1 (was 12.5.1-1)' "$transaction"
      rm "$dir/broken-login"
      cp "$dir/installed.before" "$dir/installed"
      undo
      expect live 0 "$asks"$'\n''Restart the computer to load the restored kernel or modules.' "$transaction"
      undo
      expect repeated 0 "Last good login on TTY1: 2026-12-30 09:12
Packages that changed since then and would go back: 0
$stay"
      # Mesa alone needs no restart.
      sed -i 's/^mesa .*/mesa 1:24.2-1/' "$dir/installed"
      undo
      [[ $rc -eq 0 && "$out" != *Restart* && "$calls" == $'-v\npacman\n-U\n--\n'"$archive/m/mesa/mesa-1:24.1-1-x86_64.pkg.tar.zst" ]] ||
        { printf 'no kernel: rc=%s [%s] [%s]\n' "$rc" "$out" "$calls"; exit 1; }
      # A package that has left the repositories goes back from the cache, and so does one that had another architecture.
      sed -i 's/^mesa .*/mesa 1:24.2-1/' "$dir/installed"
      : >"$dir/cache-two/paru-2.0-1-x86_64.pkg.tar.zst"
      : >"$dir/cache one/mesa-1:24.1-1-any.pkg.tar.zst"
      undo
      [[ $rc -eq 0 && "$out" == *"stay as they are: yay 12.5.2-1 (was 12.5.1-1)"* && "$calls" == $'-v\npacman\n-U\n--\n'"$dir/cache one/mesa-1:24.1-1-any.pkg.tar.zst
$dir/cache-two/paru-2.0-1-x86_64.pkg.tar.zst" ]] ||
        { printf 'only in the cache: rc=%s [%s] [%s]\n' "$rc" "$out" "$calls"; exit 1; }
      ;;
    paused)
      mkdir -p "$HOME/.config/lightxdm"
      : >"$HOME/.config/lightxdm/no-autostart"
      printf 'exec startplasma-wayland\n' >"$HOME/.wayland-session"
      : >"$bin/plasmashell"
      chmod +x "$HOME/.wayland-session" "$bin/plasmashell"
      : >"$dir/broken-plasmashell"
      undo
      [[ $rc -eq 1 && "$out" == *"plasmashell needs libgone.so.5, which is not installed."* &&
        -e "$HOME/.config/lightxdm/no-autostart" ]] || { printf 'paused: rc=%s [%s]\n' "$rc" "$out"; exit 1; }
      ;;
    modules)
      printf '%s\n' '[2026-12-29 12:00] [ALPM] transaction completed' '[2026-12-30 10:00] [ALPM] upgraded nvidia (1-1 -> 2-1)' >"$log"
      echo 'extra nvidia x' >"$dir/listed"
      local modules=/usr/lib/modules/6.17.1-arch1-1 missed=()
      for line in "$modules/build/include/linux/module.h" "$modules"/extramodules/nvidia.ko{,.zst,.xz,.gz} /usr/src/nvidia-1/dkms.conf; do
        echo 'nvidia 2-1' >"$dir/installed"
        echo "$line" >"$dir/files"
        undo
        want="Restart the computer to load the restored kernel or modules."
        [[ "$line" != *.h ]] || want="${asks##*$'\n'}"
        [[ $rc -eq 0 && "${out##*$'\n'}" == "$want" ]] || missed+=("$line: rc=$rc [${out##*$'\n'}]")
      done
      (( ${#missed[@]} == 0 )) || { printf '%s\n' "${missed[@]}"; exit 1; }
      ;;
    refusals)
      # The first repository of qt6-base is not one of Arch, foo has lost its file and its description.
      sed -i '1i other qt6-base x' "$dir/listed"
      rm "$dir/cache one/foo-1.4-2-any.pkg.tar.xz"
      : >"$dir/fail-Si"
      want="$list"$'\n'"=> Nothing was changed, because these old versions are neither in the package cache nor in the Arch Linux Archive: qt6-base 6.11.1-1, foo 1.4-2. Put their package files into $dir/cache one/ and try again."
      for name in --dry-run ""; do
        undo ${name:+"$name"}
        expect "missing $name" 1 "$want"
      done
      for name in -Q -Sl; do
        : >"$dir/fail$name"
        undo
        expect "pacman $name" 1 "=> Cannot tell what changed since the last good login: a time in $log or an answer of pacman cannot be read; see what these print: pacman -Q, pacman -Sl"
        rm "$dir/fail$name"
      done
      # A log that was rotated after the login does not tell what changed.
      want="=> Cannot tell what changed since the last good login on TTY1 (2026-12-30 09:12): $log begins later. Its older lines may be in another file beside it."
      sed -i '/^\[2026-12-30T13/,$!d' "$log"
      undo
      expect "log begins later" 1 "$want"
      : >"$log"
      undo
      expect "empty log" 1 "$want"
      want="=> Cannot read pacman's log $log, which tells what changed; if the file is there, make it readable and try again: sudo chmod a+r -- $log"
      chmod 000 "$log"
      undo
      # Root reads every file.
      [[ $EUID -eq 0 ]] || expect "unreadable log" 1 "$want"
      rm "$log"
      mkfifo "$log"
      out="$(timeout 20 bash "$REPO_ROOT/install.sh" --undo-update 2>&1)" || rc=$?
      expect "log is a pipe" 1 "$want"
      rm "$log"
      printf '[2026-12-30T12:11:59+0300] [ALPM] upgraded linux (1-1 -> 6.17.2.arch1-1)\n' >"$log"
      undo
      expect nothing 0 "Nothing to take back: every package has its version of the last good login on TTY1 (2026-12-30 09:12)."
      mv "$logins" "$dir/record"
      undo
      expect "no record" 1 "$no_record"
      ln -s "$dir/record" "$logins"
      undo
      expect "linked record" 1 "$no_record"
      rm "$logins"
      for line in "good 17671x x" "good -5 x" "good 176716152000 x" "good" "start $good x" ""; do
        printf '%s\n' "$line" >"$logins"
        undo
        expect "record $line" 1 "$no_record"
      done
      # As root, with a record that would do.
      sim="$dir/sim"
      mkdir "$sim"
      ln -s "$REPO_ROOT/lib" "$REPO_ROOT/dotfiles" "$sim/"
      # shellcheck disable=SC2016  # the text of the script
      sed 's/\$EUID -eq 0/0 -eq 0/' "$REPO_ROOT/install.sh" >"$sim/install.sh"
      cp "$dir/record" "$logins"
      for name in --dry-run ""; do
        rc=0
        out="$(bash "$sim/install.sh" --undo-update ${name:+"$name"} 2>&1)" || rc=$?
        expect "root $name" 1 "=> Do not run --undo-update as root or with sudo; run it as the user who logs in."
      done
      ;;
  esac
)
for undo_row in \
  "changes|finds the first change of each package after the good login, whatever the offset, style and length of the log" \
  "transaction|takes all packages back in one pacman -U from the cache or the archive, and says what pacman left when it fails and what still cannot open" \
  "paused|names a broken desktop program while automatic startup stays paused" \
  "modules|asks for a restart for a kernel module or DKMS sources and leaves headers alone" \
  "refusals|refuses without a record, a log, an old version or as root, and asks for no password then or when nothing changed"; do
  if undo_report="$(undo_update_case "${undo_row%%|*}" 2>&1)"; then
    pass "--undo-update ${undo_row#*|}"
  else
    fail "--undo-update ${undo_row%%|*}: $undo_report"
  fi
done
unset -f undo_update_case
# A repeat update only writes a genuinely newer template. Track inode and ctime to catch same-text rewrites.
repeat_update_case() (
  local dir="$TMP_DIR/repeat-update" step out preview record before snapshot template_sum
  local -a files=(.bash_profile .gpg-agent-gnome .config/autostart/lightxdm-gpg-agent-tty.desktop .xinitrc)
  export HOME="$dir/home" XDG_CONFIG_HOME="$dir/home/.config" XDG_STATE_HOME="$dir/home/.local/state"
  export XDG_RUNTIME_DIR="$dir/runtime" LIGHTXDM_DIR="$dir/package"
  mkdir -p "$HOME" "$LIGHTXDM_DIR"
  mkdir -m 700 "$XDG_RUNTIME_DIR"
  cp -R "$REPO_ROOT"/{install.sh,enable-autologin.sh,lib,dotfiles,pam} "$LIGHTXDM_DIR/"
  local -a run=(env PATH="$sudo_pw_dir:$PATH" LOGIN_FILE="$dir/login" PAM_KEYRING_STATE="$dir/pam-keyring"
    PAM_LOGIN_BASE_STATE="$dir/pam-login-base" GNOME_SESSION_TYPE_DEST="$dir/gnome-session-type.conf")
  write_stock_login "$dir/login"
  out="$("${run[@]}" bash "$LIGHTXDM_DIR/install.sh" --de xfce --no-keyring 2>&1)" || { echo "$out"; return 1; }
  [[ "$out" == *"lightXDM install complete!"*"Reboot or log out to test"* ]] || { echo "$out"; return 1; }
  cd "$HOME" || return 1
  record="$XDG_STATE_HOME/lightxdm/installed-dotfiles"
  printf '# my edit\n' >>.xinitrc
  cp .xinitrc "$dir/edited"
  before="$(stat -c '%i %z' -- "${files[@]}" "$record")"
  # Each update names a light-locker again, because it locks nothing here.
  printf '#!/bin/sh\nexit 0\n' >"$dir/light-locker"
  chmod +x "$dir/light-locker"
  out="$(LIGHT_LOCKER_BIN="$dir/light-locker" "${run[@]}" "$REPO_ROOT/bin/lightxdm-update" 2>&1 </dev/null)" || { echo "$out"; return 1; }
  [[ "$out" == *"Nothing changed."$'\n'"=> WARNING: light-locker locks the screen only under LightDM"* ]] || { echo "light-locker: $out"; return 1; }
  preview="$("${run[@]}" "$REPO_ROOT/bin/lightxdm-update" --dry-run 2>&1)" || { echo "$preview"; return 1; }
  for step in 1 2 3; do
    if [[ $step -eq 2 ]]; then
      printf '# newer launcher\n' >>"$LIGHTXDM_DIR/dotfiles/.xinitrc-xfce"
      template_sum="$(sha256sum <"$LIGHTXDM_DIR/dotfiles/.xinitrc-xfce")" || return 1
      printf '%s  dotfiles/.xinitrc*\n' "${template_sum%% *}" >>"$LIGHTXDM_DIR/dotfiles/template-history.sha256"
      # For the changed update, simulate a package absent from the older release's list.
      sed -i 's/ gvfs-afc / /' "$XDG_STATE_HOME/lightxdm/install-choices"
    elif [[ $step -eq 3 && -f .xinitrc.lightxdm-new ]]; then
      bash "$LIGHTXDM_DIR/install.sh" --dotfile-updates dismiss || return 1
    fi
    local missing=""
    [[ $step -ne 2 ]] || missing=gvfs-afc
    out="$(STUB_PACMAN_MISSING="$missing" "${run[@]}" "$REPO_ROOT/bin/lightxdm-update" 2>&1 </dev/null)" || { echo "$out"; return 1; }
    snapshot="$(stat -c '%i %z' -- "${files[@]}" "$record")"
    if ! cmp -s .xinitrc "$dir/edited" || [[ "${snapshot%$'\n'*}" != "${before%$'\n'*}" ||
      "$out" == *"install complete!"* || "$out" == *"Reboot or log out to test"* || "$out" != *"Checking the setup ("*"Doctor: "* ]]; then
      printf 'update %s changed a home file or printed the wrong summary\n%s\n%s\n%s\n' "$step" "$before" "$snapshot" "$out"
      return 1
    fi
    if [[ $step -eq 2 ]]; then
      template_sum="$(sha256sum <.xinitrc.lightxdm-new)" || return 1
      cmp -s .xinitrc.lightxdm-new "$LIGHTXDM_DIR/dotfiles/.xinitrc-xfce" &&
        grep -Fxq "${template_sum%% *}  .xinitrc.lightxdm-new" "$record" &&
        [[ "$snapshot" != "$before" &&
          "$out" == *"- Installed packages: gvfs-afc"*"- Wrote the current template beside your own edits: $HOME/.xinitrc.lightxdm-new"*"Pending dotfile updates"* ]] ||
        { echo "new template: $out"; return 1; }
    else
      [[ "$snapshot" == "$before" && ! -e .xinitrc.lightxdm-new && ! -e .xinitrc.lightxdm-new.lightxdm-edited &&
        "$out" == *"Nothing changed."*"Checking the setup ("* && "$out" != *"Pending dotfile updates"* ]] ||
        { echo "update $step: $out"; return 1; }
    fi
    before="$snapshot"
  done
  [[ "$preview" == *"stays: your own edits; no newer template"* && "$preview" == *".bash_profile (up to date)"* ]] ||
    { echo "$preview"; return 1; }
)
if repeat_report="$(repeat_update_case 2>&1)"; then
  pass "lightxdm-update offers a template once, leaves current files and their hashes alone, and runs doctor after its summary"
else
  fail "repeat lightxdm-update: $repeat_report"
fi

# An active lightXDM rule is enough to rule out a packaged replacement without asking pacman.
pam_probe_dir="$TMP_DIR/update-pam-probe"
mkdir -p "$pam_probe_dir"
write_stock_login "$pam_probe_dir/login.lightxdm.bak"
cp "$pam_probe_dir/login.lightxdm.bak" "$pam_probe_dir/login"
printf '%s\n' "$PAM_GNOME_KEYRING_AUTH" >>"$pam_probe_dir/login"
# shellcheck disable=SC2016  # Expand in the test shell.
if pam_probe_out="$(
  env LOGIN_FILE="$pam_probe_dir/login" PAM_LOGIN_BASE_STATE="$pam_probe_dir/pam-login-base" \
    STUB_LOG="$pam_probe_dir/pacman.log" STUB_PACMAN_OWNER=util-linux STUB_PACMAN_BACKUP="$pam_probe_dir/login [modified]" \
    bash -c 'source "$1/install.sh"; ! login_file_replaced_by_package 1' _ "$REPO_ROOT"
)" && [[ ! -s "$pam_probe_dir/pacman.log" ]]; then
  pass "PAM replacement detection skips pacman while a lightXDM rule is present"
else
  fail "PAM replacement with an active lightXDM rule: $pam_probe_out $(cat "$pam_probe_dir/pacman.log" 2>/dev/null)"
fi

# --update refreshes only lightXDM's unchanged dotfiles: an edited file or a symlink stays (the template
# goes beside it as *.lightxdm-new only when newer), a removed one stays removed, an executable ~/.wayland-session on an
# X11 desktop stays; a copy an older lightXDM wrote (the recorded hash) is refreshed.
upd_home="$TMP_DIR/update_dotfiles_home"
mkdir -p "$upd_home"
upd_dotfiles() {
  # shellcheck disable=SC2016  # expand inside the child shell
  env HOME="$upd_home" bash -c 'source "$1/install.sh" || exit 1; [[ "$2" == install* ]] || UPDATE_RUN=1
    if [[ "$2" == *preview ]]; then copy_dotfiles xfce 1; else copy_dotfiles xfce; fi' _ "$REPO_ROOT" "$1" 2>&1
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
printf '%s  .bash_profile' "${upd_old%% *}" >>"$upd_record.tmp"
mv -- "$upd_record.tmp" "$upd_record"
cp -- "$REPO_ROOT/dotfiles/.bash_profile" "$upd_home/.bash_profile.lightxdm-new"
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
upd_checkout="$TMP_DIR/İndirilenler"
ln -s -- "$REPO_ROOT" "$upd_checkout"
for upd_line in "Dotfile: $upd_home/.bash_profile" \
  "Dotfile: $upd_home/.xinitrc (stays: your own edits; no newer template)" \
  "Dotfile: $upd_home/.gpg-agent-gnome (stays removed: --update)" \
  "Dotfile: $upd_home/.config/autostart/lightxdm-gpg-agent-tty.desktop (stays: your own edits; no newer template)" \
  "Dotfile: $upd_home/.wayland-session (stays: it starts instead of startx; --update)"; do
  grep -Fqx -- "$upd_line" <<<"$upd_preview" || upd_report+=" [preview lacks: $upd_line]"
done
upd_log="$(LC_ALL=C REPO_ROOT="$upd_checkout" upd_dotfiles update)" || upd_report+=" [update failed: $upd_log]"
cmp -s "$upd_home/.bash_profile" "$REPO_ROOT/dotfiles/.bash_profile" ||
  upd_report+=" [older .bash_profile not refreshed with no final newline in the record]"
[[ ! -e "$upd_home/.bash_profile.lightxdm-new" ]] || upd_report+=" [stale .lightxdm-new kept]"
cmp -s "$upd_home/.xinitrc" "$TMP_DIR/update_dotfiles_xinitrc" || upd_report+=" [edited .xinitrc changed]"
[[ ! -e "$upd_home/.xinitrc.lightxdm-new" && ! -e "$upd_home/.config/autostart/lightxdm-gpg-agent-tty.desktop.lightxdm-new" ]] ||
  upd_report+=" [unchanged templates offered]"
[[ ! -e "$upd_home/.gpg-agent-gnome" && "$upd_log" == *"$upd_home/.gpg-agent-gnome is gone, so --update leaves it out; to put it back, run: install -Dm744 $upd_checkout/dotfiles/.gpg-agent-gnome $upd_home/.gpg-agent-gnome"* ]] ||
  upd_report+=" [removed dotfile recreated or no note]"
[[ "$(readlink "$upd_home/.config/autostart/lightxdm-gpg-agent-tty.desktop")" == "$TMP_DIR/update_dotfiles_desktop" ]] ||
  upd_report+=" [symlink replaced]"
[[ -x "$upd_home/.wayland-session" && "$upd_log" == *"$upd_home/.wayland-session is executable, so TTY1 starts it instead of startx; --update leaves it alone"* ]] ||
  upd_report+=" [executable .wayland-session moved or no note]"
if compgen -G "$upd_home/*.lightxdm-edited*" >/dev/null || compgen -G "$upd_home/.*.lightxdm-edited*" >/dev/null; then
  upd_report+=" [--update saved an edited copy]"
fi
# A new dotfile is installed, but a removed profile from before the hash record stays removed.
rm -f -- "$upd_home/.bash_profile" "$upd_home/.bash_profile.lightxdm.absent"
printf '# original profile\n' >"$upd_home/.bash_profile.lightxdm.bak"
rm -f -- "$upd_home/.config/autostart/lightxdm-gpg-agent-tty.desktop"* 
grep -v -F -e 'lightxdm-gpg-agent-tty.desktop' -e '  .bash_profile' "$upd_record" >"$upd_record.tmp" || true
mv -- "$upd_record.tmp" "$upd_record"
upd_log="$(upd_dotfiles update)" || upd_report+=" [update for a new dotfile failed: $upd_log]"
[[ ! -e "$upd_home/.bash_profile" && "$(<"$upd_home/.bash_profile.lightxdm.bak")" == "# original profile" ]] ||
  upd_report+=" [removed .bash_profile with only its original backup recreated or backup changed]"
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
# A symlink stays the user's own even when it points at a directory: a newer template goes beside it.
rm -f -- "$upd_home/.xinitrc" "$upd_home/.xinitrc.lightxdm-new"
mkdir -- "$TMP_DIR/update_dotfiles_dir"
ln -s -- "$TMP_DIR/update_dotfiles_dir" "$upd_home/.xinitrc"
sed -i '/  \.xinitrc$/d' "$upd_record"
upd_preview="$(upd_dotfiles preview)" || upd_report+=" [preview with a symlinked directory .xinitrc failed: $upd_preview]"
upd_log="$(upd_dotfiles update)" || upd_report+=" [update with a symlinked directory .xinitrc failed: $upd_log]"
grep -Fqx -- "Dotfile: $upd_home/.xinitrc (stays: your own edits; current template to $upd_home/.xinitrc.lightxdm-new)" <<<"$upd_preview" ||
  upd_report+=" [preview lacks the symlinked directory .xinitrc line: $upd_preview]"
if [[ "$(readlink "$upd_home/.xinitrc")" != "$TMP_DIR/update_dotfiles_dir" ]] ||
  ! cmp -s "$upd_home/.xinitrc.lightxdm-new" "$REPO_ROOT/dotfiles/.xinitrc-xfce"; then
  upd_report+=" [symlinked directory .xinitrc replaced or given no .lightxdm-new: $upd_log]"
fi
rm -f -- "$upd_home/.xinitrc" "$upd_home/.xinitrc.lightxdm-new"
# A link to a FIFO is treated in the same way, and nothing opens the FIFO.
mkfifo -- "$TMP_DIR/update_dotfiles_fifo"
ln -s -- "$TMP_DIR/update_dotfiles_fifo" "$upd_home/.xinitrc"
sed -i '/  \.xinitrc\(\.lightxdm-new\)\?$/d' "$upd_record"
export -f upd_dotfiles
for upd_action in preview update; do
  upd_log="$(REPO_ROOT="$REPO_ROOT" upd_home="$upd_home" timeout 20 bash -c 'upd_dotfiles "$1"' _ "$upd_action" 2>&1)" ||
    upd_report+=" [$upd_action with a .xinitrc linked to a FIFO: rc=$? $upd_log]"
done
export -fn upd_dotfiles
[[ -L "$upd_home/.xinitrc" ]] && cmp -s "$upd_home/.xinitrc.lightxdm-new" "$REPO_ROOT/dotfiles/.xinitrc-xfce" ||
  upd_report+=" [.xinitrc linked to a FIFO: $upd_log]"
rm -f -- "$upd_home/.xinitrc" "$upd_home/.xinitrc.lightxdm-new"
# A waiting copy beside a current file goes, and the preview says so.
cp -- "$REPO_ROOT/dotfiles/.xinitrc-xfce" "$upd_home/.xinitrc.lightxdm-new"
install -m 755 -- "$REPO_ROOT/dotfiles/.xinitrc-xfce" "$upd_home/.xinitrc"
upd_preview="$(upd_dotfiles preview)" || upd_report+=" [preview with a needless waiting copy failed: $upd_preview]"
[[ "$upd_preview" == *"Dotfile: $upd_home/.xinitrc (up to date)"$'\n'"Remove pending update: $upd_home/.xinitrc.lightxdm-new"* &&
  -e "$upd_home/.xinitrc.lightxdm-new" ]] || upd_report+=" [preview hides the end of a needless waiting copy: $upd_preview]"
upd_log="$(upd_dotfiles update)" || upd_report+=" [update with a needless waiting copy failed: $upd_log]"
[[ ! -e "$upd_home/.xinitrc.lightxdm-new" ]] || upd_report+=" [needless waiting copy left: $upd_log]"
rm -f -- "$upd_home/.xinitrc"
# A link to a file with the current text, as a dotfile manager leaves it, has nothing to merge, so a waiting copy goes.
cp -- "$REPO_ROOT/dotfiles/.xinitrc-xfce" "$TMP_DIR/update_dotfiles_adopted"
cp -- "$REPO_ROOT/dotfiles/.xinitrc-xfce" "$upd_home/.xinitrc.lightxdm-new"
ln -s -- "$TMP_DIR/update_dotfiles_adopted" "$upd_home/.xinitrc"
upd_preview="$(upd_dotfiles preview)" || upd_report+=" [preview with an adopted .xinitrc failed: $upd_preview]"
upd_log="$(upd_dotfiles update)" || upd_report+=" [update with an adopted .xinitrc failed: $upd_log]"
[[ "$upd_preview" == *"Dotfile: $upd_home/.xinitrc (stays: a link to a file with the current text; --update)"$'\n'"Remove pending update: $upd_home/.xinitrc.lightxdm-new"* ]] ||
  upd_report+=" [preview lacks the adopted .xinitrc lines: $upd_preview]"
[[ -L "$upd_home/.xinitrc" && ! -e "$upd_home/.xinitrc.lightxdm-new" && "$upd_log" != *"$upd_home/.xinitrc has your own edits"* ]] ||
  upd_report+=" [adopted .xinitrc replaced or left with a .lightxdm-new: $upd_log]"
# The waiting copy stays when it is the file behind the link.
mv -- "$TMP_DIR/update_dotfiles_adopted" "$upd_home/.xinitrc.lightxdm-new"
ln -sfn -- .xinitrc.lightxdm-new "$upd_home/.xinitrc"
upd_log="$(upd_dotfiles update)" || upd_report+=" [update with a .xinitrc linked to its waiting copy failed: $upd_log]"
cmp -s "$upd_home/.xinitrc" "$REPO_ROOT/dotfiles/.xinitrc-xfce" || upd_report+=" [the waiting copy behind a linked .xinitrc removed: $upd_log]"
rm -f -- "$upd_home/.xinitrc" "$upd_home/.xinitrc.lightxdm-new"
if [[ -z "$upd_report" ]]; then
  pass "install.sh --update refreshes only unchanged lightXDM dotfiles and leaves edited, symlinked and removed ones as they are"
else
  fail "install.sh --update dotfiles:$upd_report"
fi
# People merge own lines into a waiting *.lightxdm-new as into a .pacnew: --update and an install save such a file before
# they replace or drop it. One that holds a lightXDM script or a session template of the user goes without a copy.
upd_home="$TMP_DIR/update_waiting_home"
upd_new="$upd_home/.bash_profile.lightxdm-new"
upd_report=""
mkdir -p "$upd_home/.config/lightxdm"
printf '%s\n' '#!/bin/sh' 'exec my-session' >"$upd_home/.config/lightxdm/.xinitrc-mine"
upd_state() { (cd "$upd_home" && find . -print0 | sort -z | xargs -0 ls -ld --time-style=+%s 2>&1); }
upd_log="$(upd_dotfiles install)" || upd_report+=" [install: $upd_log]"
printf '# my edit\n' >>"$upd_home/.bash_profile"
# Use a newer template so the update has a reason to replace the waiting merge.
upd_waiting_tree="$TMP_DIR/update_waiting_tree"
mkdir -p "$upd_waiting_tree"
cp -R "$REPO_ROOT"/{install.sh,lib,dotfiles} "$upd_waiting_tree/"
upd_n=0
for upd_copy in "$upd_new".lightxdm-edited{,.1,.2,.3}; do
  # The third copy is made beside an unchanged ~/.bash_profile, the fourth by an install.
  [[ $upd_n -ne 2 ]] || cp -- "$REPO_ROOT/dotfiles/.bash_profile" "$upd_home/.bash_profile"
  upd_action=update upd_dry=preview
  [[ $upd_n -ne 3 ]] || upd_action=install upd_dry=install-preview
  printf '# my merge %s\n' "$upd_n" >"$upd_new"
  if [[ $upd_n -lt 2 ]]; then
    printf '# revision %s\n' "$upd_n" >>"$upd_waiting_tree/dotfiles/.bash_profile"
    upd_tree="$upd_waiting_tree"
  else
    upd_tree="$REPO_ROOT"
  fi
  upd_before="$(upd_state)"
  upd_preview="$(REPO_ROOT="$upd_tree" upd_dotfiles "$upd_dry")" || upd_report+=" [$upd_dry $upd_n failed: $upd_preview]"
  [[ "$upd_before" == "$(upd_state)" ]] || upd_report+=" [$upd_dry $upd_n changed the home]"
  grep -Fqx -- "Save edited $upd_new to $upd_copy" <<<"$upd_preview" || upd_report+=" [$upd_dry $upd_n names no copy: $upd_preview]"
  upd_log="$(REPO_ROOT="$upd_tree" upd_dotfiles "$upd_action")" || upd_report+=" [$upd_action $upd_n failed: $upd_log]"
  [[ "$upd_log" == *"Saving edited $upd_new to $upd_copy"* && "$(cat "$upd_copy" 2>&1)" == "# my merge $upd_n" ]] ||
    upd_report+=" [$upd_action $upd_n lost the merge: $upd_log]"
  if [[ $upd_n -lt 2 ]]; then
    cmp -s "$upd_new" "$upd_tree/dotfiles/.bash_profile" || upd_report+=" [update $upd_n left another waiting file]"
  elif [[ -e "$upd_new" ]]; then
    upd_report+=" [$upd_action $upd_n kept the waiting file]"
  fi
  upd_n=$((upd_n + 1))
done
# A copy that cannot be written leaves the waiting file: --update fails (the third run beside an edited ~/.bash_profile),
# an install warns and goes on.
printf '# my merge\n' >"$upd_new"
for upd_want in "update 1" "install 0" "update 1 edited"; do
  upd_action="${upd_want%% *}" upd_rc=0
  upd_tree="$REPO_ROOT"
  if [[ "$upd_want" == *edited ]]; then
    printf '# my edit\n' >>"$upd_home/.bash_profile"
    printf '# another revision\n' >>"$upd_waiting_tree/dotfiles/.bash_profile"
    upd_tree="$upd_waiting_tree"
  fi
  # shellcheck disable=SC2317,SC2329  # the child shell of upd_dotfiles calls it
  upd_log="$(cp() { return 1; }; export -f cp; REPO_ROOT="$upd_tree" upd_dotfiles "$upd_action")" || upd_rc=$?
  [[ "$upd_want" == "$upd_action $upd_rc"* ]] || upd_report+=" [unsaved $upd_want rc=$upd_rc: $upd_log]"
  [[ "$upd_log" == *"WARNING: could not save your own text in $upd_new;"* && "$(cat "$upd_new" 2>&1)" == '# my merge' ]] ||
    upd_report+=" [unsaved $upd_want: $upd_log]"
done
# Neither can a waiting file that cannot be read, and there the preview ends like the update. Root reads every file.
if [[ $EUID -ne 0 ]]; then
  cp -- "$REPO_ROOT/dotfiles/.bash_profile" "$upd_home/.bash_profile"
  chmod 000 "$upd_new"
  for upd_action in preview update; do
    upd_rc=0
    upd_log="$(upd_dotfiles "$upd_action")" || upd_rc=$?
    [[ $upd_rc -eq 1 && "$upd_log" == *"WARNING: could not save your own text in $upd_new;"* && -s "$upd_new" ]] ||
      upd_report+=" [$upd_action with an unreadable waiting file: rc=$upd_rc $upd_log]"
  done
fi
rm -f -- "$upd_new"
# Another desktop's script stands in for an older version: both are only in dotfiles/template-history.sha256. An empty
# file (/dev/null) has no text to save.
for upd_known in "$REPO_ROOT/dotfiles/.xinitrc-xfce" "$REPO_ROOT/dotfiles/.xinitrc-i3" "$upd_home/.config/lightxdm/.xinitrc-mine" /dev/null; do
  for upd_action in preview update install-preview install; do
    printf '# my edit\n' >>"$upd_home/.xinitrc"
    cp -- "$upd_known" "$upd_home/.xinitrc.lightxdm-new"
    upd_log="$(upd_dotfiles "$upd_action")" || upd_report+=" [$upd_action over ${upd_known##*/} failed: $upd_log]"
    [[ "$upd_log" != *" edited $upd_home/.xinitrc.lightxdm-new "* && ! -e "$upd_home/.xinitrc.lightxdm-new.lightxdm-edited" ]] ||
      upd_report+=" [$upd_action saved ${upd_known##*/}: $upd_log]"
  done
done
# A link is replaced as before; the file it names stays.
printf '# elsewhere\n' >"$TMP_DIR/update_waiting_target"
ln -sf -- "$TMP_DIR/update_waiting_target" "$upd_new"
printf '# my edit\n' >>"$upd_home/.bash_profile"
upd_log="$(REPO_ROOT="$upd_waiting_tree" upd_dotfiles update)" || upd_report+=" [update over a link failed: $upd_log]"
[[ ! -L "$upd_new" && ! -e "$upd_new.lightxdm-edited.4" && ! -L "$upd_new.lightxdm-edited.4" &&
  "$(cat "$TMP_DIR/update_waiting_target")" == '# elsewhere' ]] || upd_report+=" [link in place of the waiting file: $upd_log]"
if [[ -z "$upd_report" ]]; then
  pass "install.sh --update and an install save the user's own text in a waiting *.lightxdm-new before they replace or drop it"
else
  fail "own text in a waiting *.lightxdm-new:$upd_report"
fi
# An accepted waiting file with the user's own merged lines is an edited file to every later command, whether installed-dotfiles
# had a line for it or not: --update leaves it, an install and --recover save it first, and the uninstall keeps its lines.
upd_accept() {
  if [[ "$1" == adopt ]]; then
    HOME="$upd_home" bash "$REPO_ROOT/install.sh" --dotfile-updates interactive 2>&1 <<<a
  else
    HOME="$upd_home" bash "$REPO_ROOT/install.sh" --dotfile-updates accept 2>&1
  fi
}
upd_merge_case() {
  local accept="$1" earlier="$2" next="$3" merged="$TMP_DIR/update_merged_profile" log record before copy
  upd_home="$TMP_DIR/update_merge_${accept}_${earlier}_$next"
  local target="$upd_home/.bash_profile"
  record="$upd_home/.local/state/lightxdm/installed-dotfiles"
  mkdir -p "$upd_home"
  log="$(upd_dotfiles install)" || { echo "install: $log"; return 1; }
  printf '# my edit\n' >>"$target"
  cp -- "$REPO_ROOT/dotfiles/.bash_profile" "$target.lightxdm-new"
  HOME="$upd_home" XDG_STATE_HOME="$upd_home/.local/state" record_dotfile "$target.lightxdm-new" || return 1
  [[ "$earlier" == recorded ]] || sed -i '/  \.bash_profile$/d' "$record"
  before="$(cat "$record")"
  [[ "$earlier $before" == recorded*"  .bash_profile"* || "$earlier $before" == unrecorded*"  .xinitrc"* ]] ||
    { echo "record before: $before"; return 1; }
  printf '# my merge\n' >>"$target.lightxdm-new"
  cp -- "$target.lightxdm-new" "$merged"
  # Links to the file or to the waiting one show the merged text, but they are no templates that hold it.
  mkdir -p "$upd_home/.config/lightxdm"
  ln -s ../../.bash_profile "$upd_home/.config/lightxdm/.xinitrc-linked"
  ln -s ../../.bash_profile.lightxdm-new "$upd_home/.config/lightxdm/.xinitrc-waiting"
  log="$(upd_accept "$accept")" || { echo "$accept: $log"; return 1; }
  if ! cmp -s "$target" "$merged" || [[ -e "$target.lightxdm-new" || "$(cat "$record")" != "$before" ]]; then
    echo "after $accept: record=[$(cat "$record")] before=[$before] log=[$log]"
    return 1
  fi
  copy="$target.lightxdm-edited.1"
  # shellcheck disable=SC2016  # expand inside the child shell
  case "$next" in
    update) log="$(upd_dotfiles update)" ;;
    install) log="$(upd_dotfiles install)" ;;
    recover) log="$(HOME="$upd_home" bash "$REPO_ROOT/install.sh" --recover --de xfce 2>&1)" ;;
    uninstall) log="$(TARGET_HOME="$upd_home" bash -c 'source "$1/uninstall.sh" && cleanup_home_dotfiles 0 --with-state' _ "$REPO_ROOT" 2>&1)" ;;
  esac || { echo "$next: $log"; return 1; }
  case "$next" in
    update) cmp -s "$target" "$merged" && [[ ! -e "$target.lightxdm-new" && ! -e "$copy" ]] ;;
    uninstall) grep -rqFx '# my merge' "$upd_home" ;;
    *) cmp -s "$target" "$REPO_ROOT/dotfiles/.bash_profile" && cmp -s "$copy" "$merged" ;;
  esac || { echo "$next lost or moved the merged file: $(ls -A "$upd_home") log=[$log]"; return 1; }
}
upd_report=""
while read -r upd_how upd_earlier upd_next; do
  upd_log="$(upd_merge_case "$upd_how" "$upd_earlier" "$upd_next" 2>&1)" || upd_report+=" [$upd_how $upd_earlier $upd_next: $upd_log]"
done <<'EOF'
accept recorded update
accept recorded install
accept recorded recover
accept recorded uninstall
accept unrecorded update
accept unrecorded install
accept unrecorded recover
accept unrecorded uninstall
adopt recorded update
EOF
if [[ -z "$upd_report" ]]; then
  pass "an accepted *.lightxdm-new with the user's own merged lines stays the user's file for --update, an install, --recover and the uninstall"
else
  fail "own lines in an accepted *.lightxdm-new:$upd_report"
fi
# An unchanged waiting file is lightXDM's own again once accepted, so the next --update replaces it without a copy. Another
# desktop's script stands in for an older version, as above.
upd_report=""
upd_n=0
for upd_known in "$REPO_ROOT/dotfiles/.xinitrc-xfce" "$REPO_ROOT/dotfiles/.xinitrc-i3" own-template; do
  upd_n=$((upd_n + 1))
  upd_home="$TMP_DIR/update_accept_known_$upd_n"
  mkdir -p "$upd_home/.config/lightxdm"
  if [[ "$upd_known" == own-template ]]; then
    upd_known="$upd_home/.config/lightxdm/.xinitrc-mine"
    printf '%s\n' '#!/bin/sh' 'exec i3' >"$upd_known"
  fi
  upd_log="$(upd_dotfiles install)" || upd_report+=" [install: $upd_log]"
  printf '# my edit\n' >>"$upd_home/.xinitrc"
  cp -- "$upd_known" "$upd_home/.xinitrc.lightxdm-new"
  upd_log="$(upd_accept accept)" || upd_report+=" [accept ${upd_known##*/}: $upd_log]"
  upd_sum="$(sha256sum <"$upd_known")"
  cmp -s "$upd_home/.xinitrc" "$upd_known" &&
    grep -Fqx -- "${upd_sum%% *}  .xinitrc" "$upd_home/.local/state/lightxdm/installed-dotfiles" ||
    upd_report+=" [${upd_known##*/} not adopted or not recorded: $upd_log]"
  upd_log="$(upd_dotfiles update)" || upd_report+=" [update after ${upd_known##*/}: $upd_log]"
  cmp -s "$upd_home/.xinitrc" "$REPO_ROOT/dotfiles/.xinitrc-xfce" && [[ ! -e "$upd_home/.xinitrc.lightxdm-new" &&
    -e "$upd_home/.xinitrc.lightxdm-edited" && ! -e "$upd_home/.xinitrc.lightxdm-edited.1" ]] ||
    upd_report+=" [${upd_known##*/} not replaced by the next --update: $upd_log]"
done
if [[ -z "$upd_report" ]]; then
  pass "an accepted unchanged *.lightxdm-new (current, older or the user's own template) is recorded and the next --update replaces it"
else
  fail "accepted unchanged *.lightxdm-new:$upd_report"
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
    if [[ "$before" == "$source_sum" ]]; then
      expected_line+=" (stays: your own edits; no newer template)"
      [[ ! -e "$candidate" ]] || return 1
    else
      expected_line+=" (stays: your own edits; current template to $candidate)"
      cmp -s "$source" "$candidate" && [[ -x "$candidate" ]] || return 1
    fi
    cmp -s "$live" "$target" && [[ "$(stat -c %a -- "$target")" == "$mode" ]] || return 1
    [[ "$(recorded_dotfile_sum "$target")" == "$before" ]] || return 1
  else
    [[ "$expected_status" != up-to-date ]] || expected_line+=" (up to date)"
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
      if [[ "$before" == "$source_sum" ]]; then
        install -m 755 "$source" "$candidate" || return 1
      else
        UPDATE_RUN=1
        copy_dotfiles gnome || return 1
        UPDATE_RUN=0
      fi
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
# The X11 twin of the legacy case: ~/.xinitrc is an i3 launcher from before the record, the saved desktop is Xfce.
check_legacy_xinitrc() (
  export HOME="$TMP_DIR/update_legacy_xinitrc"
  local target="$HOME/.xinitrc" source="$REPO_ROOT/dotfiles/.xinitrc-xfce" status_line preview
  install -Dm755 "$REPO_ROOT/dotfiles/.xinitrc-i3" "$target" || return 1
  # shellcheck disable=SC2034  # read by the sourced install.sh functions
  UPDATE_RUN=1
  status_line="$(dotfile_status_line "$target" "$source")" && preview="$(copy_dotfiles xfce 1)" &&
    cmp -s "$REPO_ROOT/dotfiles/.xinitrc-i3" "$target" && copy_dotfiles xfce || return 1
  printf '%s\n' "$status_line" "$preview"
  [[ "$status_line" == "  $target: matches past lightXDM template" ]] && grep -Fxq -- "Dotfile: $target" <<<"$preview" &&
    cmp -s "$source" "$target" && [[ ! -e "$target.lightxdm-new" ]]
)
if xi_output="$(check_legacy_xinitrc 2>&1)"; then
  pass "an unrecorded X11 launcher from an older lightXDM is recognised by --status, --update and its preview"
else
  fail "unrecorded X11 launcher from an older lightXDM (--status, --update and its preview): $xi_output"
fi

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
      pacman() { [[ "$1" != -[SD] ]] && command pacman "$@"; }  # -S and -D need root, so they must run through sudo
      install_packages xfce && save_install_choices xfce 0 "" "" "${RECORDED_PACKAGES[@]}"' _ "$REPO_ROOT" "$1" 2>&1
}
pkg_report=""
pkg_all="$(list_packages xfce | tr '\n' ' ')"
pkg_all="${pkg_all% }"
pkg_log="$(pkg_run install)" || pkg_report+=" [install: $pkg_log]"
grep -Fqx -- "pacman -S --needed --noconfirm gvfs-afc xfce4 gnome-keyring" "$pkg_stub_log" ||
  pkg_report+=" [install did not ask for the unsatisfied packages: $(cat "$pkg_stub_log")]"
grep -Fqx -- "packages=$pkg_all" "$pkg_choices" || pkg_report+=" [install did not save the list: $(cat "$pkg_choices" 2>&1 || :)]"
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
# A keyring install followed by an explicit --no-keyring --autologin reinstall leaves the keyring lines and their
# record in place, which enable-autologin.sh alone names. After a .pacnew merge replaces the login file, --update still
# passes --no-keyring, installs no keyring package, restores no keyring lines and drops the record of the lines.
printf '%s\n' '#%PAM-1.0' 'auth       include      system-local-login' 'session    include      system-local-login' >"$nk_upd_login"
rm -f -- "$nk_upd_login.lightxdm.bak" "$nk_upd_record" "$nk_upd_dir/pam-login-base"
nk_kr_out="$(nk_upd_run --de xfce)" || pkg_report+=" [kr install before autologin reinstall failed: $nk_kr_out]"
nk_reinst_out="$(nk_upd_run --no-keyring --autologin --de xfce)" || pkg_report+=" [nk autologin reinstall failed: $nk_reinst_out]"
if [[ "$(cat "$nk_upd_record" 2>/dev/null)" != "gnome" ]] ||
  ! grep -Fxq -- 'no_keyring=1' "$nk_upd_choices" ||
  grep -q -- '^keyring=' "$nk_upd_choices" ||
  grep -Fq -- 'gnome-keyring' "$nk_upd_choices" ||
  [[ "$nk_reinst_out" != *"Skipping keyring PAM configuration (--no-keyring)."* || "$nk_reinst_out" == *"stay active"* ]] ||
  ! grep -Fxq -- 'enable_autologin tester' "$nk_upd_log"; then
  pkg_report+=" [nk autologin reinstall state: out=$nk_reinst_out rec=$(cat "$nk_upd_record" 2>&1) choices=$(cat "$nk_upd_choices" 2>&1) log=$(cat "$nk_upd_log")]"
fi
printf '%s\n' '#%PAM-1.0' '# stock login stack after a .pacnew merge' 'auth       include      system-local-login' 'session    include      system-local-login' >"$nk_upd_login"
nk_reinst_upd_out="$(STUB_PACMAN_OWNER=util-linux STUB_PACMAN_BACKUP="$nk_upd_login [unmodified]" \
  STUB_PACMAN_MISSING="gnome-keyring" nk_upd_run --update)" || pkg_report+=" [nk autologin update failed: $nk_reinst_upd_out]"
if [[ "$nk_reinst_upd_out" != *"Updating with the saved choices: --de xfce --no-keyring"* || -e "$nk_upd_record" ||
  $'\n'"$nk_reinst_upd_out"$'\n' != *$'\n'"=> Removed the keyring record $nk_upd_record: $nk_upd_login has no keyring lines."$'\n'* ]] ||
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

# SDDM, LightDM and LXDM bring the X server as a dependency. An install and an update mark it by its installed name, so
# that it stays when such a display manager goes, and continue when that fails. A preview only announces it. An X server
# that the user installed stays as it is.
pkg_x_report=""
printf 'de=xfce\nno_packages=0\npackages=%s\n' "$pkg_all" >"$pkg_choices"
pkg_log="$(pkg_run install "")" || pkg_x_report+=" [install: $pkg_log]"
! grep -q '^pacman -D' "$pkg_stub_log" || pkg_x_report+=" [marked an X server the user installed: $(cat "$pkg_stub_log")]"
pkg_log="$(STUB_PACMAN_X_DEPENDENCY=xorg-server pkg_run install "")" || pkg_x_report+=" [install: $pkg_log]"
grep -Fqx -- "pacman -D --asexplicit -- xorg-server" "$pkg_stub_log" ||
  pkg_x_report+=" [install did not mark it: log=$(cat "$pkg_stub_log"), out=$pkg_log]"
pkg_log="$(STUB_PACMAN_X_DEPENDENCY=xlibre-xserver STUB_PACMAN_EXIT=1 pkg_run update "")" ||
  pkg_x_report+=" [update stopped when it could not mark it: $pkg_log]"
if ! grep -Fqx -- "pacman -D --asexplicit -- xlibre-xserver" "$pkg_stub_log" ||
  [[ "$pkg_log" != *"WARNING: Could not mark xlibre-xserver."*"sudo pacman -D --asexplicit xlibre-xserver"* ]]; then
  pkg_x_report+=" [update that cannot mark it: log=$(cat "$pkg_stub_log"), out=$pkg_log]"
fi
: >"$pkg_stub_log"
pkg_log="$(env -u SHELLOPTS -u SUDO_USER HOME="$pkg_home" STUB_LOG="$pkg_stub_log" STUB_PACMAN_X_DEPENDENCY=xorg-server \
  LOGIN_FILE="$update_login" PAM_KEYRING_STATE="$update_record" PAM_LOGIN_BASE_STATE="$update_base" \
  bash "$REPO_ROOT/install.sh" --update --dry-run 2>&1)" || pkg_x_report+=" [preview failed: $pkg_log]"
if [[ "$pkg_log" != *"Would mark xorg-server as explicitly installed"* ]] || grep -q '^pacman -D' "$pkg_stub_log"; then
  pkg_x_report+=" [preview: log=$(cat "$pkg_stub_log"), out=$pkg_log]"
fi
if [[ -z "$pkg_x_report" ]]; then
  pass "an install and an update keep the X server that only a display manager brought"
else
  fail "X server that only a display manager brought:$pkg_x_report"
fi

# install_packages on pacman failure logs the -Syu hint when the sync database is stale, and omits it when fresh
pkg_fail_stale_db="$TMP_DIR/pacman_db_stale_hint"
mkdir -p "$pkg_fail_stale_db/sync"
touch -d "8 days ago" "$pkg_fail_stale_db/sync/core.db"

printf 'de=xfce\nno_packages=0\npackages=%s\n' "${pkg_all/ gnome-keyring/}" >"$pkg_choices"
cp -- "$pkg_choices" "$pkg_home/choices.before"
pkg_fail_status=0
pkg_log="$(STUB_PACMAN_EXIT=23 PACMAN_DB_DIR="$pkg_fail_stale_db" pkg_run update)" || pkg_fail_status=$?
if [[ $pkg_fail_status -eq 23 && "$pkg_log" == *"sync database is older than 7 days — run sudo pacman -Syu, then re-run"* &&
  "$(grep '^pacman -S ' "$pkg_stub_log")" == "pacman -S --needed --noconfirm gnome-keyring" ]] &&
  cmp -s "$pkg_home/choices.before" "$pkg_choices"; then
  pass "--update returns pacman's failure and keeps the saved list for retry with a stale sync database"
else
  fail "--update stale database failure (status=$pkg_fail_status, log=$(cat "$pkg_stub_log"), output=$pkg_log)"
fi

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
# A record from an earlier handover names a linked unit file that is gone, and the packaged unit is enabled in its place:
# the next handover records the bare name at the end, and the uninstall enables the unit by it.
stale_dm_target_case() (
  local dir="$TMP_DIR/stale-dm-target" out dm_env rc=0
  mkdir -p "$dir/bin" "$dir/etc" "$dir/units" || return 1
  write_stock_login "$dir/login"
  printf '[Service]\nExecStart=/usr/bin/sddm\n' >"$dir/units/sddm.service"
  printf '%s\n' "sddm.service"$'\t'"$dir/gone/sddm.service" greetd.service >"$dir/dm-state"
  printf 'enabled\n' >"$dir/unit-state"
  printf '#!/usr/bin/env bash\nexec "$@"\n' >"$dir/bin/sudo"
  cat >"$dir/bin/systemctl" <<'EOF'
#!/usr/bin/env bash
state="${DM_STATE_FILE%/*}/unit-state"
case "$1:${2:-}" in
  is-enabled:sddm.service) cat -- "$state" ;;
  disable:sddm.service)
    [[ "${FAIL_DISABLE:-0}" == 0 ]] || exit 1
    echo disabled >"$state" ;;
  enable:sddm.service) echo enabled >"$state" ;;
esac
EOF
  chmod +x "$dir/bin/sudo" "$dir/bin/systemctl"
  dm_env=(PATH="$dir/bin:$PATH" LOGIN_FILE="$dir/login" DM_STATE_FILE="$dir/dm-state" SYSTEMD_UNIT_DIRS="$dir/etc:$dir/units"
    DISPLAY_MANAGER_LINK="$dir/etc/display-manager.service")
  # shellcheck disable=SC2016 # inner shell expands variables
  out="$(env "${dm_env[@]}" bash -c 'source "$1/install.sh" && record_and_disable_unit sddm.service 0' _ "$REPO_ROOT" 2>&1)" ||
    { echo "handover failed: $out"; return 1; }
  if [[ "$(<"$dir/dm-state")" != $'greetd.service\nsddm.service' || "$(<"$dir/unit-state")" != disabled ]]; then
    echo "record after the handover: [$(<"$dir/dm-state")] unit=$(<"$dir/unit-state") output=$out"
    return 1
  fi
  # shellcheck disable=SC2016 # inner shell expands variables
  out="$(env "${dm_env[@]}" bash -c 'source "$1/uninstall.sh" && re_enabled=() failed=() && read_dm_records &&
    reenable_recorded_display_managers; echo "failed=${failed[*]}"' _ "$REPO_ROOT" 2>&1)" || true
  if [[ "$(<"$dir/unit-state")" != enabled || "$out" != *"failed=" ]]; then
    echo "uninstall left sddm.service $(<"$dir/unit-state"): $out"
    return 1
  fi
  # shellcheck disable=SC2016 # inner shell expands variables
  out="$(env "${dm_env[@]}" FAIL_DISABLE=1 bash -c 'source "$1/install.sh"
    record_and_disable_unit sddm.service 0 || exit $?' _ "$REPO_ROOT" 2>&1)" || rc=$?
  if [[ $rc -eq 0 || "$(<"$dir/unit-state")" != enabled ]] || ! cmp -s "$dir/dm-state" - <<<sddm.service; then
    echo "failed SDDM disable: rc=$rc out=$out"
    return 1
  fi
)
if output="$(stale_dm_target_case 2>&1)"; then
  pass "a new handover replaces a recorded link target that is gone by the unit's name, and uninstall enables it again"
else
  fail "a new handover with a recorded link target that is gone: $output"
fi
rm -rf -- "$TMP_DIR/stale-dm-target"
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
  # The --doctor rows at the end of an update do name the remedy.
  dmu_out="${dmu_out%%$'\n=> Checking the setup ('*}"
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
po_conf="$po_dir/gnome-session-type.conf"
po_src="$REPO_ROOT/pam/gnome-session-type.conf"
po_env=(HOME="$po_home" STUB_LOG="$po_dir/stub.log" LOGIN_FILE="$po_dir/login"
  PAM_KEYRING_STATE="$po_dir/pam-keyring" PAM_LOGIN_BASE_STATE="$po_dir/pam-login-base"
  GNOME_SESSION_TYPE_DEST="$po_conf" DM_STATE_FILE="$po_dir/dm-state"
  DISPLAY_MANAGER_LINK="$po_dir/display-manager.service" AUTOLOGIN_DROPIN_DIR="$po_dir/getty.d" OVERRIDE_DIR="$po_dir/getty.d")
mkdir -p "$po_home" "$po_dir/bin"
cat >"$po_dir/bin/cp" <<'EOF'
#!/usr/bin/env bash
command -p cp "$@" || exit 1
if [[ "${!#}" == "${PO_FAIL_COPY:-none}"* ]]; then
  truncate -s "$(( $(stat -c %s -- "${!#}") / 2 ))" -- "${!#}"
  exit 1
fi
EOF
chmod +x "$po_dir/bin/cp"
printf '%s\n' '#%PAM-1.0' 'auth       include      system-local-login' 'session    include      system-local-login' >"$po_dir/login"
po_run() {
  : >"$po_dir/stub.log"
  # shellcheck disable=SC2016  # expand inside the child shell
  env -u XDG_STATE_HOME "${po_env[@]}" PATH="$po_dir/bin:${PO_TOOLS:-$dr_bin}:$STUB_BIN:$PATH" \
    bash -c 'source "$1/install.sh"; shift; check_root() { :; }; main "$@"' _ "$REPO_ROOT" "$@" 2>&1
}
po_report=""
po_out="$(po_run --help)" && [[ "$po_out" == *"remove /etc/lightxdm/pam-keyring"* ]] ||
  po_report+=" [--help omits removal of the keyring record]"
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

mkdir -p "$po_home/.local/state/lightxdm"
printf 'de=gnome\nno_packages=1\n' >"$po_home/.local/state/lightxdm/install-choices"
printf 'MY_SETTING DEFAULT=local\n' >>"$po_conf"
chmod 640 -- "$po_conf"
touch -d @1000000000 -- "$po_conf"
cp -p -- "$po_conf" "$po_dir/edited"
for po_flag in --dry-run ""; do
  po_out="$(po_run --update ${po_flag:+"$po_flag"})" || po_report+=" [--update $po_flag failed: $po_out]"
  cmp -s -- "$po_conf" "$po_dir/edited" || po_report+=" [edited GNOME settings changed ${po_flag:-live}]"
  [[ "$(grep -Fc -- "$po_conf has your own edits, so --update leaves it alone" <<<"$po_out")" -eq 1 &&
    "$po_out" != *"Session-type file: $po_conf (from "* && ! -e "$po_conf.lightxdm-edited" ]] ||
    po_report+=" [edited GNOME settings during --update ${po_flag:-live}]"
done
po_out="$(po_run --pam-only --de gnome --no-keyring --dry-run)" || po_report+=" [--pam-only preview failed: $po_out]"
[[ "$po_out" == *"Session-type file: $po_conf (from $po_src)"$'\n'"  Save edited $po_conf to $po_conf.lightxdm-edited"* &&
  ! -e "$po_conf.lightxdm-edited" ]] && cmp -s -- "$po_conf" "$po_dir/edited" ||
  po_report+=" [--pam-only did not preview saving edited GNOME settings]"
po_configure() {
  # shellcheck disable=SC2016  # expand inside the child shell
  env "${po_env[@]}" bash -c 'source "$1/install.sh"; SCRIPT_DIR="$2"; configure_gnome_session_type gnome "$USER" 0 1 "$3"' \
    _ "$REPO_ROOT" "$1" "$2" 2>&1
}
po_out="$(po_configure "$REPO_ROOT" --check)" && [[ "$po_out" != *"Saving edited"* && ! -e "$po_conf.lightxdm-edited" ]] &&
  cmp -s -- "$po_conf" "$po_dir/edited" || po_report+=" [--check changed edited GNOME settings: $po_out]"
printf 'Earlier edit\n' >"$po_conf.lightxdm-edited"
po_draft="$po_conf.lightxdm-edited.new"
printf 'draft\n' >"$po_draft"
po_rc=0
po_out="$(PO_FAIL_COPY="$po_conf.lightxdm-edited" po_run --pam-only --de gnome --no-keyring)" || po_rc=$?
[[ $po_rc -eq 1 && "$(<"$po_conf.lightxdm-edited")" == "Earlier edit" ]] &&
  cmp -s -- "$po_conf" "$po_dir/edited" || po_report+=" [partial GNOME copy or lost edit after a failed save: rc=$po_rc, $po_out]"
[[ "$(compgen -G "$po_conf.lightxdm-edited.*")" == "$po_draft" && "$(<"$po_draft")" == draft ]] ||
  po_report+=" [failed save lost the GNOME draft or left a temporary copy]"
rm -f -- "$po_conf.lightxdm-edited"
printf 'draft\n' >"$po_draft"
cp -p -- "$po_dir/edited" "$po_conf"
po_out="$(po_run --pam-only --de gnome --no-keyring)" && cmp -s -- "$po_src" "$po_conf" ||
  po_report+=" [--pam-only did not restore GNOME settings: $po_out]"
[[ "$(compgen -G "$po_conf.lightxdm-edited.*")" == "$po_draft" && "$(<"$po_draft")" == draft ]] ||
  po_report+=" [--pam-only lost the GNOME draft or left a temporary copy]"
[[ "$po_out" == *"Saving edited $po_conf to $po_conf.lightxdm-edited"* ]] &&
  cmp -s -- "$po_dir/edited" "$po_conf.lightxdm-edited" &&
  [[ "$(stat -c '%a %Y' -- "$po_conf.lightxdm-edited")" == "640 1000000000" ]] ||
  po_report+=" [--pam-only did not save edited GNOME settings]"
cp -p -- "$po_dir/edited" "$po_conf"
po_out="$(po_run --pam-only --de gnome --no-keyring)" && cmp -s -- "$po_src" "$po_conf" &&
  [[ "$po_out" == *"Saving edited $po_conf to $po_conf.lightxdm-edited"* && ! -e "$po_conf.lightxdm-edited.~1~" ]] &&
  cmp -s -- "$po_dir/edited" "$po_conf.lightxdm-edited" || po_report+=" [retry saved the same GNOME settings twice]"
for po_case in missing mode unreadable link; do
  case "$po_case" in
    missing) rm -- "$po_conf" ;;
    mode) chmod 600 "$po_conf" ;;
    unreadable) chmod 000 "$po_conf" ;;
    link) ln -sf -- "$po_dir/edited" "$po_conf" ;;
  esac
  po_out="$(po_run --update)" && cmp -s -- "$po_src" "$po_conf" &&
    [[ ! -L "$po_conf" && "$(stat -c %a -- "$po_conf")" == 644 ]] || po_report+=" [GNOME settings $po_case: $po_out]"
done

# A .pacnew merge can leave the settings file in place while taking out the PAM block.
cp -- "$po_dir/login.lightxdm.bak" "$po_dir/login"
printf 'GDK_BACKEND DEFAULT=wayland\n' >>"$po_conf"
cp -- "$po_conf" "$po_dir/edited-again"
po_out="$(PO_TOOLS="$sudo_pw_dir" po_run --fix --de gnome)" &&
  cmp -s -- "$po_src" "$po_conf" && grep -Fxq -- "$gnome_marker" "$po_dir/login" &&
  [[ "$po_out" == *"Saving edited $po_conf to $po_conf.lightxdm-edited"* ]] &&
  cmp -s -- "$po_dir/edited-again" "$po_conf.lightxdm-edited" &&
  cmp -s -- "$po_dir/edited" "$po_conf.lightxdm-edited.~1~" ||
  po_report+=" [--fix did not keep both edited GNOME settings: $po_out]"

# A version in the template history is shipped text even when it differs from the current file.
po_history="$po_dir/history"
mkdir -p "$po_history/dotfiles"
ln -s -- "$REPO_ROOT/pam" "$po_history/pam"
sed '1c# Earlier GNOME settings' "$po_src" >"$po_conf"
po_sum="$(sha256sum <"$po_conf")"
printf '%s  pam/gnome-session-type.conf\n' "${po_sum%% *}" >"$po_history/dotfiles/template-history.sha256"
po_out="$(po_configure "$po_history" apply)" && cmp -s -- "$po_src" "$po_conf" &&
  [[ "$po_out" != *"Saving edited"* && ! -e "$po_conf.lightxdm-edited.~2~" ]] &&
  cmp -s -- "$po_dir/edited-again" "$po_conf.lightxdm-edited" ||
  po_report+=" [older shipped GNOME settings were treated as an edit: $po_out]"

if [[ $EUID -ne 0 && $can_unshare -eq 0 ]]; then
  skip "uninstall keeps saved GNOME settings (unshare -r unavailable)"
else
  po_root=()
  [[ $EUID -eq 0 ]] || po_root=(unshare -r)
  printf '1000\n' >"$po_dir/owner-uid"
  po_out="$(env "${po_env[@]}" PATH="$STUB_BIN:$PATH" MACHINE_OWNER_FILE="$po_dir/owner-uid" TARGET_HOME="$po_home" \
    "${po_root[@]}" bash "$REPO_ROOT/uninstall.sh" 2>&1)" &&
    [[ "$po_out" == *"Uninstall complete."* && ! -e "$po_conf" ]] &&
    cmp -s -- "$po_dir/edited-again" "$po_conf.lightxdm-edited" &&
    cmp -s -- "$po_dir/edited" "$po_conf.lightxdm-edited.~1~" ||
    po_report+=" [uninstall did not finish with both GNOME settings copies kept: $po_out]"
fi
if [[ -z "$po_report" ]]; then
  pass "install.sh --pam-only saves edited GNOME settings before replacing them, and --update keeps them in place"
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
# The saved i3 install removes GNOME's settings even if a merge already removed the PAM block.
po_saved_conf="$po_saved_dir/gnome-session-type.conf"
po_saved_out="$(po_saved_run --pam-only --de gnome --no-keyring)" || po_saved_report+=" [GNOME setup: $po_saved_out]"
for po_block in present absent; do
  po_found=absent
  if grep -Fxq -- "$gnome_marker" "$po_saved_dir/login"; then
    po_found=present
  fi
  [[ "$po_found" == "$po_block" ]] || po_saved_report+=" [GNOME block $po_found, expected $po_block]"
  printf 'MY_SETTING DEFAULT=%s\n' "$po_block" >>"$po_saved_conf"
  cp -- "$po_saved_conf" "$po_saved_dir/edit"
  po_saved_out="$(po_saved_run --update --dry-run)" && cmp -s -- "$po_saved_conf" "$po_saved_dir/edit" &&
    [[ "$po_saved_out" == *"Save edited $po_saved_conf to $po_saved_conf.lightxdm-edited"* &&
      "$po_saved_out" == *"  remove $po_saved_conf"* ]] || po_saved_report+=" [GNOME removal preview, block $po_block]"
  po_saved_out="$(po_saved_run --update)" && [[ ! -e "$po_saved_conf" &&
    "$po_saved_out" == *"Saving edited $po_saved_conf to $po_saved_conf.lightxdm-edited"* ]] &&
    cmp -s -- "$po_saved_conf.lightxdm-edited" "$po_saved_dir/edit" ||
    po_saved_report+=" [--update lost edited GNOME settings, block $po_block]"
done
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
